#!/usr/bin/env python3
"""Device test report bundles.

  report.py build <run-dir> --tier T --head SHA [--base SHA] --manifest scenes.json [--expect-tvs N] [--require-host]
      Reads what run-all left in <run-dir>, writes <run-dir>/<tv>/bundle.json + summary.md for each TV, and
      <run-dir>/report.md (the PR section). Exit 1 when a gate fails, fewer than N TVs reported, or (with
      --require-host) the host memory checks left no result.
  report.py merge <bundle.json>... [--out report.md]
      Combines bundles from several TVs or machines into one PR section.

A bundle's `kind` says what made it: "test-run" (run-all; bundles written before `kind` existed are test runs) or
"issue-report" (report-issue, see issue.py). Both share SCHEMA, `device` and `head`; only test runs have gates.

Stdlib only (macOS /usr/bin/python3).
"""
import argparse
import json
import os
import statistics
import sys

SCHEMA = "couchkit-device-test/1"
KIND_TEST_RUN, KIND_ISSUE = "test-run", "issue-report"
# Apple TV product types → chip, newest last. Unknown models report their product type.
CHIPS = {"AppleTV5,3": "A8 (Apple TV HD)", "AppleTV6,2": "A10X (Apple TV 4K)", "AppleTV11,1": "A12 (Apple TV 4K 2nd gen)",
         "AppleTV14,1": "A15 (Apple TV 4K 3rd gen)"}


def bundle_kind(bundle):
    return bundle.get("kind", KIND_TEST_RUN)


def load(path, default=None):
    try:
        with open(path) as f:
            return json.load(f)
    except (OSError, ValueError):
        return default


KNOWN_GL = []  # manifest knownGLErrors: {code, call, blockedBy}


def known_gl(entry):
    """The knownGLErrors entry an error like "0x502@frame0 drawBuffers(Array)" matches, if any."""
    code, _, rest = str(entry).partition("@")
    call = rest.split(" ", 1)[1].split("(", 1)[0] if " " in rest else None
    return next((k for k in KNOWN_GL if k["code"] == code and k["call"] == call), None)


def errors_of(report):
    """Errors that fail a gate: JS errors, shader errors and GL errors not listed in knownGLErrors."""
    if report is None:
        return ["no report"]
    out = []
    if report.get("error"):
        out.append(report["error"].split("\n")[0][:160])
    out += [str(e) for e in report.get("glErrors", []) if not known_gl(e)]
    out += ["shader: " + s.split("\n")[0][:120] for s in report.get("shaderErrors", [])]
    return out


def gate(name, ok, detail, known=None):
    status = "pass" if ok else ("xfail" if known else "fail")
    return {"gate": name, "status": status, "detail": detail + (f" · known: {known}" if known and not ok else "")}


def build_tv(run, tv, args, manifest, golden_summary):
    d = os.path.join(run, tv)
    device = load(os.path.join(d, "device.json"), {})
    model = device.get("model") or "?"
    gates, perf = [], {}

    # Golden: verdicts from golden-compare (pass / fail / xfail / xpass), plus any scene that never reported.
    for g in (manifest["golden"] if args.tier != "soak" else []):
        row = next((r for r in golden_summary if r["scene"] == g["name"] and r["device"] == tv), None)
        if row is None:
            gates.append(gate("golden " + g["name"], False, "not compared (no browser reference or no golden-compare result)"))
            continue
        m = row.get("metrics") or {}
        detail = f"PSNR {m.get('psnr', '—')} dB, {m.get('badPct', '—')}% off" + (f" · {row['note']}" if row.get("note") else "")
        status = row["verdict"]
        gates.append({"gate": "golden " + g["name"], "status": status, "detail": detail})

    # Smoke perf: frame-time p95 against the budget, no GL/JS errors.
    smoke_cfg = manifest["perf"]["smoke"]
    smoke = load(os.path.join(d, f"perf-smoke-{smoke_cfg['scene']}.json"))
    if args.tier != "soak":
        budget = smoke_cfg["p95MaxMs"].get(model, smoke_cfg["p95MaxMs"]["default"])
        if smoke and "frameMs" in smoke:
            p95 = smoke["frameMs"]["p95"]
            errs = errors_of(smoke)
            perf["smoke"] = {"scene": smoke_cfg["scene"], **{k: smoke.get(k) for k in ("frameMs", "droppedPerMin", "renderCpuMs", "couchPerf")}}
            gates.append(gate("smoke " + smoke_cfg["scene"], p95 is not None and p95 <= budget and not errs,
                              f"p95 {p95} ms (budget {budget}), {smoke.get('droppedPerMin')} dropped/min" + (f" · {errs[0]}" if errs else "")))
        else:
            gates.append(gate("smoke " + smoke_cfg["scene"], False, "; ".join(errors_of(smoke))))

    # Pad load: the smoke scene again under synthetic phones. Frame p95 within maxP95OverSmokeMs of the smoke run,
    # every short tap seen (minus at most maxTapsLostPerSeat in flight when the run ended), no dropped sockets.
    pad_cfg = manifest.get("padLoad")
    padload = load(os.path.join(d, "padload-gate.json")) if pad_cfg and args.require_pad_load else None
    if pad_cfg and args.require_pad_load:
        name = f"pad load {pad_cfg['scene']} ({pad_cfg['seats']} phones)"
        errs = errors_of(padload)
        gen = (padload or {}).get("generator") or {}
        totals = gen.get("totals") or {}
        pad = (padload or {}).get("pad") or {}
        p95 = ((padload or {}).get("frameMs") or {}).get("p95")
        smoke_p95 = ((smoke or {}).get("frameMs") or {}).get("p95")
        if gen.get("error"):
            errs.append("generator: " + str(gen["error"])[:160])
        taps_sent = totals.get("tapsSent")
        taps_seen = pad.get("tapsSeen")
        stats = pad.get("stats") or []
        worst = lambda k: max((x[k] for x in stats if x.get(k) is not None), default=None)
        perf["padLoad"] = {
            "seats": pad_cfg["seats"], "noDelay": pad.get("noDelay"), "frameMs": (padload or {}).get("frameMs"), "smokeP95": smoke_p95,
            "tapsSent": taps_sent, "tapsSeen": taps_seen, "drops": totals.get("drops"),
            "rttMs": totals.get("rttMs"), "rttOverFrame": totals.get("rttOverFrame"),
            "sampleAgeP95Ms": worst("sampleAgeP95Ms"), "transitJitterP95Ms": worst("transitJitterP95Ms"),
            "transitJitterMaxMs": worst("transitJitterMaxMs"), "samplesPerSecond": sum(x.get("samplesPerSecond") or 0 for x in stats),
        }
        problems = list(errs)
        if p95 is None or smoke_p95 is None:
            problems.append("no frame timing" if p95 is None else "no smoke run to compare with")
        elif p95 > smoke_p95 + pad_cfg["maxP95OverSmokeMs"]:
            problems.append(f"p95 {p95} ms > smoke {smoke_p95} + {pad_cfg['maxP95OverSmokeMs']} ms")
        if taps_sent is None or taps_sent <= 0:
            problems.append("no taps sent")
        elif taps_seen is None:
            problems.append("no taps counted by TV")
        elif taps_seen > taps_sent:
            problems.append(f"saw {taps_seen} taps > {taps_sent} sent (duplicate count)")
        else:
            lost = taps_sent - taps_seen
            if lost > pad_cfg["maxTapsLostPerSeat"] * pad_cfg["seats"]:
                problems.append(f"{lost} of {taps_sent} taps never reached the game")
        taps_by_id = pad.get("tapsSeenById")
        gen_seats = gen.get("seats") or []
        if isinstance(taps_by_id, dict) and gen_seats:
            for s in gen_seats:
                s_idx = s.get("seat")
                s_sent = s.get("tapsSent")
                s_id = f"Phone (Load{s_idx + 1})" if isinstance(s_idx, int) else None
                s_seen = taps_by_id.get(s_id, 0) if s_id else None
                if s_sent is None or s_sent <= 0:
                    problems.append(f"seat {s_idx}: no taps sent")
                elif s_seen is None:
                    problems.append(f"seat {s_idx}: missing tap count")
                elif s_seen > s_sent:
                    problems.append(f"seat {s_idx}: saw {s_seen} taps > {s_sent} sent")
                elif s_sent - s_seen > pad_cfg["maxTapsLostPerSeat"]:
                    problems.append(f"seat {s_idx}: {s_sent - s_seen} of {s_sent} taps lost")
        if len(stats) < pad_cfg["seats"]:
            problems.append(f"only {len(stats)}/{pad_cfg['seats']} seats reported stats")
        if totals.get("drops"):
            problems.append(f"{totals['drops']} sockets dropped")
        age_p95 = perf["padLoad"]["sampleAgeP95Ms"]
        age_str = f"{round(age_p95, 1)} ms" if age_p95 is not None else "—"
        detail = (f"p95 {p95} ms (smoke {smoke_p95}), taps {taps_seen}/{taps_sent}, "
                  f"sample age p95 {age_str}, "
                  f"RTT p95 {(totals.get('rttMs') or {}).get('p95')} ms")
        gates.append(gate(name, not problems, detail + (f" · {problems[0]}" if problems else "")))

    # Perf A/B: median over rounds of each arm's p95, head within +maxP95RegressionPct of base.
    if args.tier == "merge":
        ab = manifest["perf"]["ab"]
        for scene in ab["scenes"]:
            arms = {}
            problems = []
            for arm in ("base", "head"):
                runs = [load(os.path.join(d, f"perf-{arm}-{r}-{scene}.json")) for r in range(1, ab["rounds"] + 1)]
                for r, x in enumerate(runs, 1):
                    errs = errors_of(x)
                    if errs:
                        problems.append(f"{arm}-{r}: {errs[0]}")
                    elif not ((x.get("frameMs") or {}).get("p95")):
                        problems.append(f"{arm}-{r}: no frame timing")
                if problems:
                    continue
                med = lambda f: round(statistics.median(f(x) for x in runs), 2)
                arms[arm] = {
                    "rounds": len(runs),
                    "p50": med(lambda x: x["frameMs"]["p50"]),
                    "p95": med(lambda x: x["frameMs"]["p95"]),
                    "p99": med(lambda x: x["frameMs"]["p99"]),
                    "droppedPerMin": med(lambda x: x.get("droppedPerMin") or 0),
                    "renderCpuP50": med(lambda x: (x.get("renderCpuMs") or {}).get("p50") or 0),
                    "jsTickMs": med(lambda x: (x.get("couchPerf") or {}).get("avgTickMs") or 0),
                }
            perf.setdefault("ab", {})[scene] = arms
            if problems or len(arms) != 2:
                gates.append(gate("perf A/B " + scene, False, "; ".join(problems) or "missing arm(s)"))
            else:
                delta = (arms["head"]["p95"] / arms["base"]["p95"] - 1) * 100
                arms["p95DeltaPct"] = round(delta, 2)
                gates.append(gate("perf A/B " + scene, delta <= ab["maxP95RegressionPct"],
                                  f"p95 {arms['base']['p95']} → {arms['head']['p95']} ms ({delta:+.2f}%, max +{ab['maxP95RegressionPct']}%)"))

    # Memory soak on the TV.
    soak_cfg = manifest["soak"]
    soak_tag = {"merge": "merge", "soak": "long"}.get(args.tier)
    soak = None
    if soak_tag:
        soak = load(os.path.join(d, f"soak-{soak_tag}.json"))
        slope = soak.get("slopeMBPerMin") if soak else None
        errs = errors_of(soak)
        gates.append(gate("memory soak", slope is not None and slope <= soak_cfg["maxSlopeMBPerMin"] and not errs,
                          (f"slope {slope} MB/min (max {soak_cfg['maxSlopeMBPerMin']}), {soak.get('startMB')} → {soak.get('warmMB')} (warm) → "
                           f"{soak.get('endMB')} MB over {soak.get('seconds')} s" if soak else "") + (f" · {errs[0]}" if errs else "")))

    bundle = {"schema": SCHEMA, "kind": KIND_TEST_RUN, "tier": args.tier, "head": args.head, "base": args.base, "device": {**device, "chip": CHIPS.get(model, model), "tv": tv},
              "gates": gates, "perf": perf, "soak": {k: soak.get(k) for k in ("memory", "chunks", "slopeMBPerMin", "startMB", "warmMB", "endMB")} if soak else None,
              "ok": all(g["status"] in ("pass", "xfail", "xpass") for g in gates)}
    with open(os.path.join(d, "bundle.json"), "w") as f:
        json.dump(bundle, f, indent=2)
    with open(os.path.join(d, "summary.md"), "w") as f:
        f.write(section([bundle], None))
    return bundle


def section(bundles, host):
    """The PR body section: model coverage, one gate table, perf and memory tables."""
    out = ["## Device tests", ""]
    tiers = sorted({b["tier"] for b in bundles})
    heads = sorted({b["head"][:9] for b in bundles if b.get("head")})
    out.append(f"Tier: {', '.join(tiers)} · head {', '.join(heads)}" + (f" · base {bundles[0]['base'][:9]}" if bundles and bundles[0].get("base") else ""))
    out += ["", "| TV | model | tvOS | result |", "|---|---|---|---|"]
    for b in bundles:
        dv = b["device"]
        out.append(f"| {dv.get('name') or dv.get('tv')} | {dv.get('chip')} | {dv.get('os') or '?'} | {'PASS' if b['ok'] else 'FAIL'} |")
    out += ["", "| gate | " + " | ".join(b["device"].get("name") or b["device"]["tv"] for b in bundles) + " |",
            "|---|" + "---|" * len(bundles)]
    names = []
    for b in bundles:
        for g in b["gates"]:
            if g["gate"] not in names:
                names.append(g["gate"])
    for n in names:
        cells = []
        for b in bundles:
            g = next((g for g in b["gates"] if g["gate"] == n), None)
            cells.append(f"**{g['status'].upper()}** {g['detail']}" if g else "—")
        out.append(f"| {n} | " + " | ".join(cells) + " |")
    ab_rows = [(b, s, a) for b in bundles for s, a in ((b.get("perf") or {}).get("ab") or {}).items() if "base" in a and "head" in a]
    if ab_rows:
        out += ["", "### Performance", "", "| TV | scene | arm | p50 | p95 | p99 | dropped/min | render CPU p50 | JS tick avg |", "|---|---|---|---|---|---|---|---|---|"]
        for b, s, a in ab_rows:
            for arm in ("base", "head"):
                x = a[arm]
                out.append(f"| {b['device'].get('name') or b['device']['tv']} | {s} | {arm} | {x['p50']} | {x['p95']} | {x['p99']} | {x['droppedPerMin']} | {x['renderCpuP50']} | {x['jsTickMs']} |")
            out.append(f"| | | Δ p95 | | {a['p95DeltaPct']:+.2f}% | | | | |")
    pads = [b for b in bundles if (b.get("perf") or {}).get("padLoad")]
    if pads:
        out += ["", "### Phone input", "",
                "| TV | phones | noDelay | frame p95 (smoke) | taps seen | samples/s | sample age p95 | arrival jitter p95 / max | RTT p50 / p95 / max | RTT > 1 frame |",
                "|---|---|---|---|---|---|---|---|---|---|"]
        r1 = lambda v: "—" if v is None else round(v, 1)
        for b in pads:
            x = b["perf"]["padLoad"]
            rtt = x.get("rttMs") or {}
            out.append(f"| {b['device'].get('name') or b['device']['tv']} | {x['seats']} | {'on' if x.get('noDelay') else 'off'} | "
                       f"{(x.get('frameMs') or {}).get('p95')} ({x.get('smokeP95')}) ms | {x.get('tapsSeen')}/{x.get('tapsSent')} | "
                       f"{r1(x.get('samplesPerSecond'))} | {r1(x.get('sampleAgeP95Ms'))} ms | {r1(x.get('transitJitterP95Ms'))} / {r1(x.get('transitJitterMaxMs'))} ms | "
                       f"{rtt.get('p50')} / {rtt.get('p95')} / {rtt.get('max')} ms | {x.get('rttOverFrame')} |")
    soaks = [b for b in bundles if b.get("soak")]
    if soaks or host:
        out += ["", "### Memory", ""]
        if host:
            san, leaks = host.get("sanitizers", {}), host.get("leaks", [])
            out.append(f"- ASan + UBSan (CouchKit3D, tvOS simulator): {'PASS' if san.get('ok') else 'FAIL'}, {san.get('tests')} tests, "
                       f"{san.get('asanErrors')} ASan / {san.get('ubsanErrors')} UBSan reports")
            for l in leaks:
                out.append(f"- leaks --atExit ({l['package']}, macOS): {'PASS' if l.get('ok') else 'FAIL'}, "
                           + (l.get("error") or f"{l.get('leaks')} leaks / {l.get('bytes')} bytes, {l.get('couchKitStackLines')} stack lines in CouchKit code"))
        for b in soaks:
            s = b["soak"]
            out.append(f"- TV soak, {b['device'].get('name') or b['device']['tv']}: slope {s.get('slopeMBPerMin')} MB/min, "
                       f"{s.get('startMB')} → {s.get('warmMB')} (warm) → {s.get('endMB')} MB")
    out.append("")
    return "\n".join(out)


def cmd_build(a):
    manifest = load(a.manifest)
    KNOWN_GL[:] = manifest.get("knownGLErrors") or []
    golden_summary = load(os.path.join(a.run, "summary.json"), [])
    tvs = sorted(n for n in os.listdir(a.run) if os.path.isfile(os.path.join(a.run, n, "device.json")))
    bundles = [build_tv(a.run, tv, a, manifest, golden_summary) for tv in tvs]
    host = load(os.path.join(a.run, "host", "memory.json"))
    problems = []
    if a.expect_tvs and len(bundles) < a.expect_tvs:
        problems.append(f"{a.expect_tvs - len(bundles)} of {a.expect_tvs} TV sessions left no results (see the run log)")
    if a.require_host and host is None:
        problems.append("the host memory checks left no result (see host.log)")
    text = section(bundles, host)
    if problems:
        text += "\n" + "\n".join("**Run problem:** " + p for p in problems) + "\n"
    with open(os.path.join(a.run, "report.md"), "w") as f:
        f.write(text)
    if host:
        with open(os.path.join(a.run, "host.json"), "w") as f:
            json.dump(host, f, indent=2)
    print(text)
    print(f"report: {os.path.join(a.run, 'report.md')}")
    return 0 if bundles and not problems and all(b["ok"] for b in bundles) and (host is None or host.get("ok")) else 1


def cmd_merge(a):
    bundles, host = [], None
    for p in a.bundles:
        b = load(p)
        if not b or b.get("schema") != SCHEMA:
            sys.exit(f"{p}: not a {SCHEMA} bundle")
        if bundle_kind(b) != KIND_TEST_RUN:
            sys.exit(f"{p}: a {bundle_kind(b)} bundle has no gates to merge (attach it to the issue instead)")
        bundles.append(b)
        host = host or load(os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(p))), "host.json"))
    text = section(bundles, host)
    if a.out:
        with open(a.out, "w") as f:
            f.write(text)
    print(text)
    return 0 if all(b["ok"] for b in bundles) and (host is None or host.get("ok")) else 1


def main():
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    sub = p.add_subparsers(dest="cmd", required=True)
    b = sub.add_parser("build")
    b.add_argument("run")
    b.add_argument("--tier", required=True, choices=["smoke", "merge", "soak"])
    b.add_argument("--head", required=True)
    b.add_argument("--base")
    b.add_argument("--manifest", required=True)
    b.add_argument("--expect-tvs", type=int, default=0)
    b.add_argument("--require-host", action="store_true")
    b.add_argument("--require-pad-load", action="store_true")
    m = sub.add_parser("merge")
    m.add_argument("bundles", nargs="+")
    m.add_argument("--out")
    a = p.parse_args()
    sys.exit(cmd_build(a) if a.cmd == "build" else cmd_merge(a))


if __name__ == "__main__":
    main()
