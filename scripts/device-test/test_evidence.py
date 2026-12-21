"""Synthetic DeviceTest runs. No hardware, signing, network or timing assertions."""
import copy
import json
import math
import os
import re
from pathlib import Path
import subprocess
import sys
import tempfile
from types import SimpleNamespace
import unittest
from unittest import mock

import evidence
import report

HERE = Path(__file__).resolve().parent
HEAD, BASE = "a" * 40, "b" * 40
MANIFEST = evidence.MANIFEST


def save(path, obj):
    path.write_text(json.dumps(obj))
    return path


def build(sha):
    return {"sha": sha, "configuration": "Release", "cdhash": "c" * 40 if sha == HEAD else "d" * 40}


def rendering():
    def arm(sha):
        return {"build": build(sha),
                "profile": {"run": "instrumented-" + sha, "frames": 100, "calls": {"clearRect": {"count": 100, "cpuMs": 1}}},
                "clean": {"run": "baseline-" + sha, "frames": 100, "profiled": False, "p95": 16, "max": 23}}
    return {"base": BASE, "head": HEAD,
            "apis": {"clearRect": {"fixture": "testWholeCanvasClearAfterALayerSwapDamagesTheFrontCopy",
                                   "benchmark": "clearRect (full frame)", "baseMs": 10, "headMs": 10.2, "parity": True}},
            "games": {"fixture-game": {model: {"base": arm(BASE), "head": arm(HEAD)} for model in evidence.MODELS}}}


class Evidence(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.run_dir = Path(tmp.name)
        save(self.run_dir / "host.json", {"ok": True, "sanitizers": {"ok": True},
                                          "leaks": [{"ok": True, "package": name} for name in ("CouchKit", "CouchKit3D")]})

    def device(self, model, tier="merge", missing=None, lost=False, mutate=None, manifest=MANIFEST):
        d = self.run_dir / model
        d.mkdir(exist_ok=True)
        save(d / "device.json", {"model": model, "name": "Test", "os": "18"})
        rows = []
        for idx, scene in enumerate(manifest["golden"]):
            name = scene["name"]
            raw = {"scene": name, "run": "fixture", "ok": True}
            row = {"scene": name, "device": model, "verdict": "pass", "metrics": {"psnr": 60, "badPct": 0}}
            if "expect" in scene:
                raw = {"error": "no report"} if lost else dict(raw, ok=False, error="ReferenceError: Can't find variable: TextDecoder")
                row.update(verdict="xfail", metrics=None, note=raw["error"] + " · known: " + evidence.blocker(scene, model))
            elif lost and idx == 0:
                raw = {"error": "no report"}
                row.update(verdict="fail", metrics=None, note="no report")
            save(d / (name + ".json"), raw)
            rows.append(row)

        def sample(scene, seconds, mode="perf"):
            return dict(scene=scene, ok=True, mode=mode, run="fixture", frames=(seconds + MANIFEST["perf"]["defaults"]["warmupSeconds"]) * 60,
                        seconds=seconds,
                        frameMs=dict(p50=16, p95=17, p99=18, max=22), droppedPerMin=0,
                        renderCpuMs={"p50": 1}, couchPerf={"avgTickMs": 2})

        smoke = MANIFEST["perf"]["smoke"]
        save(d / ("perf-smoke-" + smoke["scene"] + ".json"), sample(smoke["scene"], smoke["seconds"]))
        cfg = MANIFEST["padLoad"]
        n = cfg["seats"]
        pad = dict(tapsSeen=120 * n, noDelay=cfg["noDelay"], seatsExpected=n,
                   tapsSeenById={f"Phone (Load{i+1})": 120 for i in range(n)},
                   stats=[dict(slot=i, samples=2000, samplesPerSecond=68, sampleAgeP95Ms=12) for i in range(n)])
        gen = dict(config=dict(seats=n, hz=60, seconds=cfg["seconds"] + 60, tapEveryMs=250, tapMs=6, pingMs=250),
                   totals=dict(tapsSent=120 * n, samplesSent=2010 * n, drops=0, rttMs=dict(p95=5, count=480)),
                   seats=[dict(seat=i, slot=n - i, samplesSent=2010, tapsSent=120, drops=0) for i in range(n)])
        save(d / "padload-gate.json", dict(sample(cfg["scene"], cfg["seconds"], "padload"), generator=gen, pad=pad))
        ab = MANIFEST["perf"]["ab"]
        for scene in ab["scenes"]:
            for index in range(1, ab["rounds"] + 1):
                for arm in ("base", "head"):
                    row = sample(scene, ab["seconds"])
                    row["run"] = f"{scene}-{arm}-{index}"
                    if missing:
                        del row[missing]
                    save(d / f"perf-{arm}-{index}-{scene}.json", row)
        cfg = MANIFEST["soak"]
        seconds = cfg["seconds"]
        save(d / "soak-merge.json", dict(scene=cfg["scene"], mode="soak", run="fixture", ok=True,
                                         seconds=seconds, frames=60 * seconds, slopeMBPerMin=0,
                                         memory=[[t, 50] for t in range(0, seconds + 1, cfg["sampleSeconds"])],
                                         chunks=[dict(t=seconds, frames=seconds * 60, frameMs=dict(p50=16.67, p95=17, p99=18, max=22))],
                                         startMB=50, warmMB=50, endMB=50))
        if mutate:
            mutate(d, rows)
        args = SimpleNamespace(tier=tier, head=HEAD, base=BASE if tier == "merge" else None, require_pad_load=True,
                               clean=True, builds={"head": build(HEAD), "base": build(BASE)})
        return report.build_tv(self.run_dir, model, args, manifest, rows)

    def check(self, script, *args, body="", ok=False, paths=None):
        env = dict(os.environ, PR_HEAD=HEAD)
        env.pop("PR_PATHS", None)
        if paths is not None:
            file = self.run_dir / "paths"
            file.write_bytes(paths)
            env["PR_PATHS"] = str(file)
        result = subprocess.run([sys.executable, HERE / script, *args], input=body, text=True,
                                env=env, capture_output=True)
        self.assertNotIn("Traceback", result.stderr)
        self.assertEqual(result.returncode, 0 if ok else 1, result.stderr + result.stdout)

    def test_smoke_body(self):
        body = report.section([self.device("AppleTV5,3", "smoke")], None)
        self.check("check-pr-body.py", body=body, ok=True)
        self.check("check-pr-body.py", body="Device tests: not applicable — prose change only", paths=b"Sources/README.md\0", ok=True)
        for bad in (body.replace(HEAD, BASE), body.replace("**PASS**", "**FAIL**", 1),
                    body.replace("**PASS** PSNR 60 dB, 0% off", "**XFAIL** PSNR — dB, —% off · no report", 1),
                    body.split("| gate |")[0] + "| gate | Test |\n|---|---|"):
            self.check("check-pr-body.py", body=bad)

    def test_merge_body(self):
        body = report.section([self.device(model) for model in evidence.MODELS], None)
        self.check("check-pr-body.py", body=body, ok=True)
        self.check("check-pr-body.py", body=body + body.replace("**PASS**", "**FAIL**"))

    def test_two_tv_cli_replay(self):
        rows = []
        for model in evidence.MODELS:
            self.device(model, mutate=lambda d, golden: rows.extend(golden))
        save(self.run_dir / "summary.json", rows)
        host = json.loads((self.run_dir / "host.json").read_text())
        (self.run_dir / "host").mkdir()
        memory = save(self.run_dir / "host/memory.json", host)
        args = ("build", self.run_dir, "--tier", "merge", "--head", HEAD, "--base", BASE, "--manifest",
                evidence.ROOT / "Tools/DeviceTest/scenes.json", "--require-pad-load", "--require-host", "--expect-tvs", "2")
        self.check("report.py", *args, ok=True)
        self.check("report.py", "merge", *self.run_dir.glob("*/bundle.json"), ok=True)
        body = (self.run_dir / "report.md").read_text()
        self.check("check-pr-body.py", body=body, ok=True)
        self.check("check-pr-body.py", body=body.replace("CouchKit3D, macOS", "CouchKit, macOS"))
        host["leaks"][1] = host["leaks"][0]
        save(memory, host)
        self.check("report.py", *args)

    def test_absent_metrics_and_missing_launch_fail_closed(self):
        for key in ("droppedPerMin", "renderCpuMs", "couchPerf", "frameMs"):
            with self.subTest(key=key):
                self.assertFalse(self.device("AppleTV5,3", missing=key)["ok"])
        self.assertFalse(self.device("AppleTV5,3", lost=True)["ok"])

    def test_merge_and_release(self):
        first = self.device("AppleTV5,3")
        second = self.device("AppleTV6,2")
        a = save(self.run_dir / "AppleTV5,3/bundle.json", first)
        b = save(self.run_dir / "AppleTV6,2/bundle.json", second)
        data = save(self.run_dir / "rendering.json", rendering())
        flags = ["--release", "--head", HEAD, "--base", BASE, "--rendering", data]
        self.check("report.py", "merge", a, b, *flags, ok=True)
        self.check("report.py", "merge", a, a, *flags)
        self.check("report.py", "merge", a, ok=True)
        for update in (dict(head="e" * 40), dict(tier="smoke"), dict(base="e" * 40), dict(gates=[])):
            save(b, dict(first, **update))
            self.check("report.py", "merge", a, b)
        save(b, dict(second, clean=False))
        self.check("report.py", "merge", a, b, *flags)
        second["perf"]["ab"][MANIFEST["perf"]["ab"]["scenes"][0]]["head"]["p95"] = 18
        save(b, second)
        self.check("report.py", "merge", a, b, *flags)

    def test_xfail_requires_issue_and_signature(self):
        xfail_manifest = copy.deepcopy(MANIFEST)
        scene = next(s for s in xfail_manifest["golden"] if s["name"] == "gltf-textured")
        scene["expect"] = {"tvos": {"status": "fail", "blockedBy": "#27: fixture xfail"}}

        def change(d, rows):
            path = d / "gltf-textured.json"
            row = next(row for row in rows if row["scene"] == "gltf-textured")
            save(path, dict(json.loads(path.read_text()), error=reason))
            row["note"] = reason + " · known: " + issue

        with mock.patch.object(evidence, "MANIFEST", xfail_manifest):
            self.assertTrue(self.device("AppleTV5,3", manifest=xfail_manifest)["ok"])
            self.assertFalse(self.device("AppleTV5,3", lost=True, manifest=xfail_manifest)["ok"])
            for reason, issue in (("fatal: unrelated crash", "#27"), ("ReferenceError: Can't find variable: TextDecoder", "#999")):
                with self.subTest(reason=reason, issue=issue):
                    self.assertFalse(self.device("AppleTV5,3", mutate=change, manifest=xfail_manifest)["ok"])

    def test_run_metadata(self):
        def change(d, rows):
            path = d / file
            save(path, dict(json.loads(path.read_text()), **bad))
        for file in ("perf-smoke-fog3d.json", "perf-base-1-fog3d.json", "padload-gate.json", "soak-merge.json"):
            for bad in (dict(ok=False), dict(scene="other"), dict(seconds=0), dict(seconds=1),
                        dict(frames=0), dict(frames=1), dict(mode="other")):
                with self.subTest(file=file, bad=bad):
                    self.assertFalse(self.device("AppleTV5,3", mutate=change)["ok"])

    def test_seat_activity(self):
        def change(d, rows):
            path = d / "padload-gate.json"
            data = json.loads(path.read_text())
            damage(data)
            save(path, data)
        for damage in (lambda x: x["pad"].pop("tapsSeenById"),
                       lambda x: x["pad"]["stats"][0].clear(),
                       lambda x: x["pad"]["stats"][0].update(samples=0),
                       lambda x: x["pad"]["stats"][0].update(samples=1),
                       lambda x: x["pad"]["stats"][0].update(samplesPerSecond=0),
                       lambda x: x["generator"]["seats"][0].update(samplesSent=0),
                       lambda x: x["generator"]["seats"][0].update(seat=1),
                       lambda x: x["generator"]["seats"][0].update(slot=1),
                       lambda x: x["generator"]["seats"].pop(),
                       lambda x: x["generator"]["totals"].update(samplesSent=1),
                       lambda x: x["pad"]["tapsSeenById"].update({"Phone (Load1)": 119})):
            with self.subTest(line=damage.__code__.co_firstlineno):
                self.assertFalse(self.device("AppleTV5,3", mutate=change)["ok"])

    def test_empty_and_mislabelled_pr_cells(self):
        body = report.section([self.device("AppleTV5,3", "smoke")], None)
        for bad in (body.replace("**PASS** PSNR 60 dB, 0% off", "**XFAIL** crash · known: #27", 1),
                    body.replace("**PASS** PSNR 60 dB, 0% off", "**XFAIL** PSNR — dB, —% off · ReferenceError: Can't find variable: TextDecoder · known: #999", 1),
                    re.sub(r"\*\*PASS\*\* [^|]+", "**PASS** no measurements ", body),
                    body.replace("p95 17 ms (budget 18.5), 0 dropped/min", "p95 — ms")):
            self.assertNotEqual(body, bad)
            with self.subTest(body=bad[:120]):
                self.check("check-pr-body.py", body=bad)

    def test_na_requires_trusted_doc_paths(self):
        for paths in (None, b"", b"Sources/README.md\0Sources/file.swift\0", b"Packages/old.swift\0docs/new.md\0"):
            with self.subTest(paths=paths):
                self.check("check-pr-body.py", body="Device tests: not applicable — prose change only", paths=paths)

    def test_duplicate_host_target(self):
        for model in evidence.MODELS:
            self.device(model)
        host = self.run_dir / "host.json"
        data = json.loads(host.read_text())
        data["leaks"][1] = data["leaks"][0]
        save(host, data)
        self.check("report.py", "merge", *self.run_dir.glob("*/bundle.json"), "--release", "--head", HEAD, "--base", BASE)

    def test_merge_revalidates_evidence(self):
        for damage in (lambda b: b["perf"]["smoke"].update(ok=False),
                       lambda b: b["perf"]["padLoad"].update(frames=0),
                       lambda b: b["soak"].update(scene="other"),
                       lambda b: b["perf"]["ab"]["fog3d"]["base"].update(runs=[]),
                       lambda b: b["perf"]["ab"]["fog3d"]["head"].setdefault("runs", [{}])[0].update(seconds=1),
                       lambda b: b["perf"]["padLoad"].update(stats=[]),
                       lambda b: next(g for g in b["gates"] if g["gate"].startswith("golden ")).update(status="xfail", detail="crash · known: #999")):
            b = self.device("AppleTV5,3")
            damage(b)
            with self.subTest(line=damage.__code__.co_firstlineno):
                self.check("report.py", "merge", save(self.run_dir / "AppleTV5,3/bundle.json", b))

    def test_pad_roundoff_and_reordered_stats(self):
        b = self.device("AppleTV5,3")
        load = b["perf"]["padLoad"]
        load["stats"].reverse()
        load["samplesPerSecond"] = math.nextafter(load["samplesPerSecond"], math.inf)
        self.check("report.py", "merge", save(self.run_dir / "roundoff.json", b), ok=True)
        load["samplesPerSecond"] += 0.00001
        with self.assertRaises(ValueError):
            evidence.validate_bundle(b, True)

    def test_pad_generator_and_rtt(self):
        def change(d, rows):
            path = d / "padload-gate.json"
            raw = json.loads(path.read_text())
            damage(raw)
            save(path, raw)
        for damage in (lambda x: x["generator"].pop("config"),
                       lambda x: x["generator"]["config"].update(hz=1),
                       lambda x: x["generator"]["config"].update(seats=1),
                       lambda x: x["generator"]["config"].update(seconds=1),
                       lambda x: x["generator"]["config"].update(tapEveryMs=30000),
                       lambda x: x["generator"]["config"].update(tapMs=200),
                       lambda x: x["generator"]["config"].update(pingMs=5000),
                       lambda x: x["generator"]["totals"].pop("rttMs"),
                       lambda x: x["generator"]["totals"]["rttMs"].update(count=0),
                       lambda x: x["pad"]["stats"][0].update(samplesPerSecond=1.03),
                       lambda x: x["pad"]["stats"][0].update(samples=130)):
            with self.subTest(line=damage.__code__.co_firstlineno):
                self.assertFalse(self.device("AppleTV5,3", mutate=change)["ok"])

    def test_too_few_taps(self):
        def change(d, rows):
            path = d / "padload-gate.json"
            raw = json.loads(path.read_text())
            raw["generator"]["seats"][0]["tapsSent"] = 1
            raw["generator"]["totals"]["tapsSent"] -= 119
            raw["pad"]["tapsSeen"] -= 119
            raw["pad"]["tapsSeenById"]["Phone (Load1)"] = 1
            save(path, raw)
        self.assertFalse(self.device("AppleTV5,3", mutate=change)["ok"])

    def test_pr_pad_baseline_and_activity(self):
        body = report.section([self.device("AppleTV5,3", "smoke")], None)
        for bad in (body.replace("480/480", "1/1"), body.replace("17 ms (smoke 17)", "50 ms (smoke 50)"),
                    body.replace("17 ms (smoke 17)", "17 ms (smoke 17.2)"), body.replace("RTT p95 5 ms", "RTT p95 None ms")):
            self.assertNotEqual(bad, body)
            with self.subTest(cell=next(x for x in bad.splitlines() if x.startswith("| pad load"))):
                self.check("check-pr-body.py", body=bad)

    def test_distinct_ab_launches(self):
        def change(d, rows):
            source = d / "perf-base-1-fog3d.json"
            (d / dest).write_bytes(source.read_bytes())
        for dest in ("perf-base-2-fog3d.json", "perf-head-1-fog3d.json"):
            with self.subTest(dest=dest):
                self.assertFalse(self.device("AppleTV5,3", mutate=change)["ok"])
        b = self.device("AppleTV5,3")
        arms = b["perf"]["ab"]["fog3d"]
        arms["head"]["runs"][0]["run"] = arms["base"]["runs"][0]["run"]
        with self.assertRaises(ValueError):
            evidence.validate_bundle(b, True)

    def test_perf_interval_capacity(self):
        def valid(frames, seconds, times):
            run = dict(run="test", mode="perf", scene="fog3d", ok=True, frames=frames, seconds=seconds,
                       frameMs=dict(zip(("p50", "p95", "p99", "max"), times)),
                       droppedPerMin=0, renderCpuMs={"p50": 1}, couchPerf={"avgTickMs": 2})
            return evidence.valid_perf(run, "fog3d", seconds)

        # One excluded warmup interval leaves at most 200 timed intervals. The zero-based
        # ranks are 100, 190, 198 and 199. Only the last interval can exceed p99.
        for maximum, possible in ((693.99, False), (694, False), (694.01, True)):
            with self.subTest(maximum=maximum):
                self.assertEqual(valid(201, 1, (1, 2, 3, maximum)), possible)
        # The 0.005 ms rounding allowance matters, and no fixed warmup FPS is assumed.
        self.assertTrue(valid(3600, 60, (16.67,) * 4))
        self.assertFalse(valid(3599, 60, (16.67,) * 4))
        # The first interval itself can cross warmup and be timed.
        self.assertTrue(valid(1, 1, (4000,) * 4))
        self.assertFalse(valid(1, 1, (3999,) * 4))
        # At 100 measured samples p99 and max name the same value.
        self.assertTrue(valid(101, 1, (10, 11, 12, 12)))
        self.assertFalse(valid(101, 1, (10, 11, 12, 13)))

    def test_short_perf_window_rejected_at_build_and_merge(self):
        def change(d, rows):
            path = d / "perf-head-2-instancing.json"
            save(path, dict(json.loads(path.read_text()), frames=frames,
                            frameMs=dict(p50=16.68, p95=16.87, p99=17.15, max=47.13)))

        frames = 1400
        with self.subTest(stage="build"):
            self.assertFalse(self.device("AppleTV6,2", mutate=change)["ok"])
        frames = 3774
        b = self.device("AppleTV6,2", mutate=change)
        self.assertTrue(b["ok"])
        self.device("AppleTV5,3")
        files = list(self.run_dir.glob("*/bundle.json"))
        for flags in ((), ("--release", "--head", HEAD, "--base", BASE)):
            self.check("report.py", "merge", *files, *flags, ok=True)
        # Corrupt a passing bundle without changing its gate statuses or A/B medians.
        b["perf"]["ab"]["instancing"]["head"]["runs"][1]["frames"] = 1400
        save(self.run_dir / "AppleTV6,2/bundle.json", b)
        for flags in ((), ("--release", "--head", HEAD, "--base", BASE)):
            with self.subTest(stage=flags or "merge"):
                self.check("report.py", "merge", *files, *flags)

    def test_smoke_and_pad_require_enough_timed_intervals(self):
        def change(d, rows):
            path = d / filename
            save(path, dict(json.loads(path.read_text()), frames=1400))
        for filename in ("perf-smoke-fog3d.json", "padload-gate.json"):
            with self.subTest(filename=filename):
                self.assertFalse(self.device("AppleTV5,3", "smoke", mutate=change)["ok"])

    def test_soak_duration_and_slope(self):
        def change(d, rows):
            path = d / "soak-merge.json"
            data = json.loads(path.read_text())
            if scenario == "impossible":
                data["frames"] = data["chunks"][0]["frames"] = data["seconds"]
            elif scenario == "too long":
                data["frames"] = data["chunks"][0]["frames"] = data["seconds"] * 200
            elif scenario == "forged":
                data["memory"] = [[t, 40 + t] for t, _ in data["memory"]]
                data.update(startMB=40, warmMB=100, endMB=370)
            else:
                data["slopeMBPerMin"] = 0.08
            save(path, data)
        for scenario in ("impossible", "too long", "forged", "misreported"):
            with self.subTest(scenario=scenario):
                self.assertFalse(self.device("AppleTV5,3", mutate=change)["ok"])
        b = self.device("AppleTV5,3")
        soak = b["soak"]
        soak["memory"][0][1] = soak["startMB"] = 400
        soak["memory"].append(soak["memory"][-1])
        evidence.validate_bundle(b, True)
        soak["memory"][-2][1] = 600
        with self.assertRaises(ValueError):
            evidence.validate_bundle(b, True)

    def test_merge_rechecks_pad_policy(self):
        for damage in (lambda p: p.pop("generatorConfig", None),
                       lambda p: p.pop("rttMs"),
                       lambda p: p["stats"][0].update(samples=130)):
            b = self.device("AppleTV5,3")
            damage(b["perf"]["padLoad"])
            with self.subTest(line=damage.__code__.co_firstlineno):
                self.check("report.py", "merge", save(self.run_dir / "changed.json", b))

    def test_bad_rendering(self):
        for key in ("profiled", "run", "count", "cpuMs", "max", "p95", "configuration", "cdhash", "parity", "headMs"):
            data = rendering()
            arm = data["games"]["fixture-game"]["AppleTV5,3"]["head"]
            for group in (arm["clean"], arm["profile"]["calls"]["clearRect"], arm["build"], data["apis"]["clearRect"]):
                if key in group:
                    group[key] = {"profiled": True, "run": "instrumented-" + HEAD, "frames": 100, "count": 0, "cpuMs": float("nan"),
                                  "max": 15, "p95": 17, "configuration": "Debug", "cdhash": "",
                                  "parity": False, "headMs": 10.21}[key]
            with self.subTest(key=key), self.assertRaises(ValueError):
                evidence.validate_rendering(data, BASE, HEAD)
