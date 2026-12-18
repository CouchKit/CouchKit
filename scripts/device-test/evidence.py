"""Offline checks shared by DeviceTest report generation and release review."""
import json
import math
from pathlib import Path
import re
import statistics
import subprocess

ROOT = Path(__file__).resolve().parents[2]
MANIFEST = json.loads((ROOT / "Tools/DeviceTest/scenes.json").read_text())
PAD_POLICY = json.loads(Path(__file__).with_name("pad-load.json").read_text())
GENERATOR = PAD_POLICY["generator"]
MIN_ACTIVITY = PAD_POLICY["minActivityFraction"]
MODELS = {"AppleTV5,3", "AppleTV6,2"}
HOST_TARGETS = {"CouchKit", "CouchKit3D"}
NUM = r"[0-9]{1,12}(?:\.[0-9]{1,20})?(?:[eE][+-]?[0-9]{1,2})?"


def require(condition, message):
    if not condition:
        raise ValueError(message)


def number(x):
    return type(x) in (int, float) and math.isfinite(x) and x >= 0


def count(value, minimum=1):
    return type(value) is int and value >= minimum


def valid_run(run, mode, scene, seconds):
    return (isinstance(run, dict) and run.get("ok") is True and not run.get("error")
            and run.get("mode") == mode and run.get("scene") == scene and run.get("seconds") == seconds
            and count(run.get("frames"), seconds) and isinstance(run.get("run"), str) and bool(run["run"].strip()))


def interval_bounds_us(n, times):
    """Inclusive lower and exclusive upper elapsed time for n sorted DeviceTest intervals."""
    if not count(n):
        return None
    start = floor_us = earliest = latest = 0
    for key, fraction in (("p50", 0.5), ("p95", 0.95), ("p99", 0.99), ("max", 1)):
        ms = times.get(key)
        if not number(ms) or ms == 0 or round(ms * 100) / 100 != ms:
            return None
        # main.js rounds to hundredths of a millisecond and indexes from zero.
        value = round(ms * 100) * 10
        stop = min(n, math.floor(n * fraction) + 1)
        if value - 5 < floor_us or (stop == start and value - 5 != floor_us):
            return None
        if stop > start:
            latest += (stop - start) * (value + 5)
            earliest += (stop - start - 1) * floor_us + value - 5
            floor_us = value - 5
            start = stop
    return earliest, latest


def feasible_perf(frames, times, seconds):
    warmup = MANIFEST["perf"]["defaults"].get("warmupSeconds", 3)
    # drive() counts warmup frames. perf() includes the interval crossing warmup.
    # If any were excluded, frames - 1 maximizes the possible timed duration.
    if warmup and frames > 1:
        bounds = interval_bounds_us(frames - 1, times)
        if bounds and bounds[1] > seconds * 1_000_000:
            return True
    # With no exclusions the first interval crosses warmup and the full window must fit.
    bounds = interval_bounds_us(frames, times)
    return (bounds is not None and times["max"] + 0.005 > warmup * 1000
            and bounds[1] > (seconds + warmup) * 1_000_000)


def valid_perf(run, scene, seconds, mode="perf"):
    return (valid_run(run, mode, scene, seconds)
            and feasible_perf(run["frames"], run.get("frameMs") or {}, seconds)
            and number(run.get("droppedPerMin")) and number((run.get("renderCpuMs") or {}).get("p50"))
            and number((run.get("couchPerf") or {}).get("avgTickMs")))


def measurement(run):
    keys = ("ok", "run", "mode", "scene", "seconds", "frames", "frameMs", "droppedPerMin", "renderCpuMs", "couchPerf")
    return {k: run.get(k) for k in keys}


def arm_summary(runs):
    def med(read):
        return round(statistics.median(read(x) for x in runs), 2)
    return {"runs": runs, "rounds": len(runs),
            **{key: med(lambda x: x["frameMs"][key]) for key in ("p50", "p95", "p99")},
            "max": max(x["frameMs"]["max"] for x in runs),
            "droppedPerMin": med(lambda x: x["droppedPerMin"]),
            "renderCpuP50": med(lambda x: x["renderCpuMs"]["p50"]),
            "jsTickMs": med(lambda x: x["couchPerf"]["avgTickMs"])}


def distinct_launches(runs, used):
    tokens = {r["run"] for r in runs}
    if len(tokens) != len(runs) or not used.isdisjoint(tokens):
        return False
    used.update(tokens)
    return True


def feasible_chunks(chunks, frames, seconds):
    previous = 0
    earliest = latest = 0
    for chunk in chunks:
        end = chunk.get("t")
        bounds = interval_bounds_us(chunk.get("frames"), chunk.get("frameMs") or {})
        if not bounds or not count(end, previous):
            return False
        # Cumulative chunk timestamps are rounded to whole seconds.
        earliest = max(earliest + bounds[0], end * 1_000_000 - 500_000)
        latest = min(latest + bounds[1], end * 1_000_000 + 500_000)
        if latest <= earliest:
            return False
        previous = end
    return latest > seconds * 1_000_000 and sum(c["frames"] for c in chunks) == frames


def valid_soak(run, cfg, tier):
    seconds = cfg["seconds" if tier == "merge" else "longSeconds"]
    if not valid_run(run, "soak", cfg["scene"], seconds):
        return False
    if not feasible_chunks(run.get("chunks") or [], run["frames"], seconds):
        return False
    memory = run.get("memory") or []
    if not memory or any(not (count(t, 0) and number(mb) and mb > 0) for t, mb in memory):
        return False
    steady = [(t, mb) for t, mb in memory if t >= cfg["warmupSeconds"]]
    if (memory[0][0] != 0 or memory[-1][0] != seconds or len({t for t, _ in steady}) < 3
            or any(a[0] > b[0] for a, b in zip(memory, memory[1:]))
            or (run.get("startMB"), run.get("warmMB"), run.get("endMB")) != (memory[0][1], steady[0][1], memory[-1][1])):
        return False
    # Same least-squares fit and Math.round as Tools/DeviceTest/src/main.js, including its final extra sample.
    mean_t = math.fsum(t for t, _ in steady) / len(steady)
    mean_mb = math.fsum(mb for _, mb in steady) / len(steady)
    sxx = math.fsum((t - mean_t) ** 2 for t, _ in steady)
    sxy = math.fsum((t - mean_t) * (mb - mean_mb) for t, mb in steady)
    slope = math.floor((sxy / sxx) * 60 * 1000 + 0.5) / 1000
    return (type(run.get("slopeMBPerMin")) in (int, float) and run["slopeMBPerMin"] == slope
            and slope <= cfg["maxSlopeMBPerMin"])


def min_taps(cfg):
    return math.ceil(cfg["seconds"] * 1000 / GENERATOR["tapEveryMs"] * MIN_ACTIVITY)


def validate_pad(load, cfg, smoke_p95):
    n = cfg["seats"]
    require(valid_perf(load, cfg["scene"], cfg["seconds"], "padload") and number(smoke_p95)
            and load["smokeP95"] == smoke_p95 and load["frameMs"]["p95"] <= smoke_p95 + cfg["maxP95OverSmokeMs"],
            "invalid pad timing or p95 regression")
    # tv-session gives the generator a 60 s timeout margin. The TV ends it after the measured window.
    require(load.get("generatorConfig") == dict(GENERATOR, seats=n, seconds=cfg["seconds"] + 60),
            "unexpected generator configuration")
    rtt = load.get("rttMs") or {}
    require(count(rtt.get("count")) and number(rtt.get("p95")) and number(load.get("sampleAgeP95Ms")),
            "missing measured RTT or sample age")
    min_rate = GENERATOR["hz"] * MIN_ACTIVITY
    min_samples = math.ceil(min_rate * cfg["seconds"])
    stats, seats, seen = load["stats"], load["generatorSeats"], load["tapsSeenById"]
    require(load["seats"] == n and load["noDelay"] is cfg["noDelay"] and count(load["drops"], 0)
            and load["drops"] == 0 and len(stats) == len(seats) == len(seen) == n,
            "missing pad seats, wrong settings or socket drops")
    require({s["seat"] for s in seats} == set(range(n)) and len({s["slot"] for s in seats}) == n,
            "duplicate or invalid generator seats")
    # The wire handshake numbers slots from 1. CouchKit.padStats() exposes zero-based slots.
    by_slot = {s["slot"] + 1: s for s in stats if count(s.get("slot"), 0)}
    for seat in seats:
        i = seat["seat"]
        stat = by_slot.get(seat["slot"])
        received = seen.get(f"Phone (Load{i + 1})")
        require(count(i, 0) and count(seat["slot"]) and stat and count(stat.get("samples"), min_samples)
                and number(stat.get("samplesPerSecond")) and stat["samplesPerSecond"] >= min_rate
                and count(seat["samplesSent"]) and stat["samples"] <= seat["samplesSent"]
                and count(seat["drops"], 0) and seat["drops"] == 0 and count(seat["tapsSent"], min_taps(cfg))
                and seat["tapsSent"] <= seat["samplesSent"] and count(received) and received <= stat["samples"]
                and 0 <= seat["tapsSent"] - received <= cfg["maxTapsLostPerSeat"],
                f"seat {i}: missing samples, socket drop or mismatched taps")
    for key in ("tapsSent", "samplesSent"):
        require(count(load[key]) and load[key] == sum(s[key] for s in seats), f"inconsistent total {key}")
    rate = math.fsum(s["samplesPerSecond"] for s in stats)
    require(count(load["tapsSeen"]) and load["tapsSeen"] == sum(seen.values())
            and math.isclose(load["samplesPerSecond"], rate, rel_tol=1e-14, abs_tol=1e-12), "inconsistent TV totals")


def valid_host(host):
    leaks = host.get("leaks") or []
    return (host.get("ok") is True and (host.get("sanitizers") or {}).get("ok") is True
            and len(leaks) == len(HOST_TARGETS) and {x.get("package") for x in leaks} == HOST_TARGETS
            and all(x.get("ok") is True for x in leaks))


def expected_gates(tier, manifest=MANIFEST):
    if tier == "soak":
        return {"memory soak"}
    names = {"golden " + g["name"] for g in manifest["golden"]}
    names.add("smoke " + manifest["perf"]["smoke"]["scene"])
    if tier == "merge":
        names.update("perf A/B " + scene for scene in manifest["perf"]["ab"]["scenes"])
        names.add("memory soak")
    return names


def blocker(scene, tv):
    expect = scene.get("expect", {})
    entry = expect.get(tv, expect.get("tvos", {}))
    return entry.get("blockedBy") if entry.get("status") == "fail" else None


# Match only the first line emitted by JavaScriptCore, independent of the variable stack trace.
SETUP_ERRORS = {
    ("gltf-textured", "#27"): {"ReferenceError: Can't find variable: TextDecoder",
                                "ReferenceError: TextDecoder is not defined"},
}


def valid_golden(scene, status, detail, tv="tvos"):
    known = blocker(scene, tv)
    if status == "pass":
        if known:
            return False
    elif status in ("xfail", "xpass") and known:
        issue = known.split(":")[0]
        detail, sep, note = detail.partition(" · known: ")
        if not sep or note not in (issue, known):
            return False
        if status == "xfail":
            prefix = "PSNR — dB, —% off · "
            return detail.startswith(prefix) and detail[len(prefix):] in SETUP_ERRORS.get((scene["name"], issue), ())
    else:
        return False
    metrics = re.fullmatch(rf"PSNR ({NUM}) dB, ({NUM})% off(?: · known GL errors .+)?", detail)
    limit = scene["tolerance"]
    return bool(metrics and number(float(metrics[1])) and float(metrics[1]) >= limit["psnrMin"]
                and number(float(metrics[2])) and float(metrics[2]) <= limit["maxBadPct"])


def signed_build(path, sha):
    subprocess.run(["codesign", "--verify", "--strict", path], check=True)
    info = subprocess.check_output(["codesign", "-dv", "--verbose=4", path], stderr=subprocess.STDOUT, text=True)
    match = re.search(r"^CDHash=([a-f0-9]{40})$", info, re.M)
    require(match and "Signature=adhoc" not in info and "Authority=" in info, "expected signed device app")
    return {"sha": sha, "configuration": "Release", "cdhash": match[1]}


def validate_build(build, sha):
    require(build["sha"] == sha and build["configuration"] == "Release"
            and re.fullmatch("[0-9a-f]{40}", build["cdhash"]), f"missing signed Release identity for {sha}")


def validate_bundle(b, release):
    tier = b["tier"]
    require(tier in ("smoke", "merge", "soak"), "invalid tier")
    require(re.fullmatch("[a-f0-9]{40}", b["head"]), "expected full head SHA")
    gates = {g["gate"]: g for g in b["gates"]}
    require(len(gates) == len(b["gates"]) and expected_gates(tier) <= gates.keys(),
            "missing or duplicate device gates")
    golden = {"golden " + g["name"]: g for g in MANIFEST["golden"]}
    for name, gate in gates.items():
        if name in golden:
            tv = b["device"]["tv"]
            require(gate.get("evidence") and gate.get("known") == blocker(golden[name], tv)
                    and valid_golden(golden[name], gate["status"], gate["detail"], tv),
                    f"{name}: invalid comparison or expected failure")
        else:
            require(gate["status"] == "pass", f"{name}: {gate['status']}")
    require(b["ok"] is True, "device reported failure")
    if tier != "soak":
        smoke = b["perf"]["smoke"]
        cfg = MANIFEST["perf"]["smoke"]
        require(valid_perf(smoke, cfg["scene"], cfg["seconds"])
                and smoke["frameMs"]["p95"] <= cfg["p95MaxMs"].get(b["device"]["model"], cfg["p95MaxMs"]["default"]),
                "invalid smoke metrics")
        pad = MANIFEST["padLoad"]
        pad_name = f"pad load {pad['scene']} ({pad['seats']} phones)"
        if release or pad_name in gates or "padLoad" in b["perf"]:
            require(pad_name in gates, "missing pad gate")
            validate_pad(b["perf"]["padLoad"], pad, smoke["frameMs"]["p95"])
    if tier in ("merge", "soak"):
        require(valid_soak(b["soak"], MANIFEST["soak"], tier), "invalid memory soak")
    if tier == "merge":
        require(re.fullmatch("[a-f0-9]{40}", b["base"]), "expected full base SHA")
        used = {smoke["run"]}
        ab = MANIFEST["perf"]["ab"]
        for scene in ab["scenes"]:
            arms = b["perf"]["ab"][scene]
            for key in ("base", "head"):
                x = arms[key]
                runs = x["runs"]
                require(len(runs) == ab["rounds"] and all(valid_perf(r, scene, ab["seconds"]) for r in runs)
                        and distinct_launches(runs, used) and x == arm_summary(runs),
                        f"{scene} {key}: incomplete A/B metrics")
            require(arms["head"]["p95"] <= arms["base"]["p95"] * (1 + ab["maxP95RegressionPct"] / 100),
                    f"{scene}: p95 regression")
    if release:
        require(tier == "merge", "release needs merge tier with pad load")
        require(b["device"].get("os") and b.get("clean") is True, "missing tvOS or dirty build")
        for key in ("base", "head"):
            validate_build(b["builds"][key], b[key])


def validate_rendering(data, base, head):
    require(data["base"] == base and data["head"] == head, "stale rendering evidence")
    require(data["apis"] and data["games"], "list affected APIs and games")
    limit = 1 + MANIFEST["perf"]["ab"]["maxP95RegressionPct"] / 100
    for api, row in data["apis"].items():
        require(api.strip() and row["fixture"].strip() and row["benchmark"].strip() and row["parity"] is True,
                f"{api}: need fixture, benchmark and parity")
        require(number(row["headMs"]) and row["headMs"] > 0, f"{api}: invalid benchmark")
        if row.get("new") is True:
            require("baseMs" not in row, f"{api}: unexpected baseline for new operation")
        else:
            require(number(row["baseMs"]) and 0 < row["headMs"] <= row["baseMs"] * limit,
                    f"{api}: benchmark regression")
    for game, devices in data["games"].items():
        require(game.strip() and MODELS <= devices.keys(), f"{game}: need A8 and A10X")
        for model, arms in devices.items():
            tokens = set()
            for key, sha in (("base", base), ("head", head)):
                arm = arms[key]
                validate_build(arm["build"], sha)
                clean, profile = arm["clean"], arm["profile"]
                tokens.update((clean["run"], profile["run"]))
                require(clean["run"].strip() and profile["run"].strip() and clean["run"] != profile["run"]
                        and clean["profiled"] is False, f"{game} {model}: separate clean and profiled runs")
                require(number(clean["p95"]) and number(clean["max"]) and 0 < clean["p95"] <= clean["max"],
                        f"{game} {model}: invalid clean frames")
                require(type(profile["frames"]) is int and profile["frames"] > 0
                        and type(clean["frames"]) is int and clean["frames"] > 0, "missing frame counts")
                require(profile["calls"], f"{game} {model}: empty profile")
                for call, sample in profile["calls"].items():
                    require(call.strip() and type(sample["count"]) is int and sample["count"] > 0
                            and number(sample["cpuMs"]), f"{game} {model}: invalid hot call")
            require(len(tokens) == 4, f"{game} {model}: reused game run")
            require(arms["head"]["clean"]["p95"] <= arms["base"]["clean"]["p95"] * limit,
                    f"{game} {model}: clean p95 regression")
