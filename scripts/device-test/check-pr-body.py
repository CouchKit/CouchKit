#!/usr/bin/env python3
"""Checks that a PR body carries a well-formed "## Device tests" section (scripts/device-test/report output).

  check-pr-body.py < body.md

It verifies the section is there, names at least one Apple TV with a model, every TV passed, and has the gate
table. It does not re-run anything: device results come from contributors' and maintainers' TVs.
A Markdown-only PR can say "Device tests: not applicable — <reason>" instead (HTML comments, such
as the template's instructions, are ignored, and the reason can't be the "<reason>" placeholder).
"""
import os
from pathlib import Path
import re
import sys

from evidence import HOST_TARGETS, MANIFEST, NUM, expected_gates, min_taps, valid_golden

GOLDEN = {"golden " + g["name"]: g for g in MANIFEST["golden"]}


def docs_only():
    try:
        paths = Path(os.environ["PR_PATHS"]).read_bytes().split(b"\0")
    except (KeyError, OSError):
        return False
    return len(paths) > 1 and not paths[-1] and all(p.lower().endswith(b".md") for p in paths[:-1])


def measured_cell(name, cell, smoke_cell):
    tag, _, detail = cell.partition(" ")
    if name in GOLDEN:
        status = {"**PASS**": "pass", "**XPASS**": "xpass", "**XFAIL**": "xfail"}.get(tag)
        return valid_golden(GOLDEN[name], status, detail)
    if tag != "**PASS**":
        return False
    if name.startswith("smoke "):
        m = re.fullmatch(rf"p95 ({NUM}) ms \(budget ({NUM})\), {NUM} dropped/min", detail)
        budgets = MANIFEST["perf"]["smoke"]["p95MaxMs"]
        return m and 0 < float(m[1]) <= float(m[2]) and float(m[2]) in budgets.values()
    if name.startswith("perf A/B "):
        m = re.fullmatch(rf"p95 ({NUM}) → ({NUM}) ms \([+-]{NUM}%, max \+{NUM}%\)", detail)
        return m and 0 < float(m[2]) <= float(m[1]) * (1 + MANIFEST["perf"]["ab"]["maxP95RegressionPct"] / 100)
    if name.startswith("pad load "):
        cfg = MANIFEST["padLoad"]
        baseline = re.match(rf"\*\*PASS\*\* p95 ({NUM}) ms ", smoke_cell)
        m = re.fullmatch(rf"p95 ({NUM}) ms \(smoke ({NUM})\), taps ([0-9]{{1,12}})/([0-9]{{1,12}}), sample age p95 {NUM} ms, RTT p95 {NUM} ms", detail)
        return (m and baseline and float(m[2]) == float(baseline[1])
                and 0 < float(m[1]) <= float(m[2]) + cfg["maxP95OverSmokeMs"]
                and int(m[4]) >= min_taps(cfg) * cfg["seats"]
                and int(m[3]) > 0 and 0 <= int(m[4]) - int(m[3]) <= cfg["maxTapsLostPerSeat"] * cfg["seats"])
    if name == "memory soak":
        cfg = MANIFEST["soak"]
        m = re.fullmatch(rf"slope (-?{NUM}) MB/min \(max {NUM}\), {NUM} → {NUM} \(warm\) → {NUM} MB over ([0-9]{{1,12}}) s", detail)
        return m and float(m[1]) <= cfg["maxSlopeMBPerMin"] and int(m[2]) == cfg["seconds"]
    return False


body = sys.stdin.read().replace("\r\n", "\n").replace("\r", "\n")
body = re.sub(r"<!--.*?-->", "", body, flags=re.S)
na = re.search(r"^Device tests: not applicable\b[ \t]*(?:[-–—:][ \t]*)?(.*)$", body, re.M | re.I)
if na and not re.search(r"^\| (?:TV|gate) \|", body, re.M):
    if not docs_only():
        sys.exit("Device tests: exemption requires a trusted Markdown-only change list")
    reason = na.group(1).strip()
    if len(reason) >= 10 and "reason>" not in reason.lower():
        print("Device tests marked not applicable: " + reason)
        sys.exit(0)
    print('Device test report check failed:\n- "Device tests: not applicable" needs a real reason (10+ characters)')
    sys.exit(1)
# The template's own heading may sit above the pasted report, so the section with a TV table wins.
sections = re.findall(r"^## Device tests\s*$(.*?)(?=^## (?!#)|\Z)", body, re.M | re.S)
sections.sort(key=lambda sec: "| TV | model |" not in sec)
problems = []
if not sections:
    problems.append('no "## Device tests" section (paste report.md from scripts/device-test/run-all, or write '
                    '"Device tests: not applicable — <reason>")')
else:
    sec = sections[0]
    if body.count("| TV | model | tvOS | result |") != 1 or len(re.findall(r"^\| gate \|", body, re.M)) != 1:
        problems.append("paste one combined report with one TV and gate table")
    if re.search(r"^\|.*\*\*FAIL\*\*", sec, re.M):
        problems.append("explicit device gate failure")
    tvs = re.findall(r"^\| ([^|\n]+) \| ([^|\n]+) \| ([^|\n]+) \| (PASS|FAIL) \|$", sec, re.M)
    if not tvs:
        problems.append("the TV table has no rows (| TV | model | tvOS | result |)")
    tier = re.search(r"^Tier: (smoke|merge) · head ([a-f0-9]{40})(?: · base ([a-f0-9]{40}))?[ \t]*$", sec, re.M)
    if not tier or (tier[1] == "merge") != bool(tier[3]):
        problems.append("expected smoke or merge report with full commit IDs")
    elif os.environ.get("PR_HEAD") and tier[2] != os.environ["PR_HEAD"]:
        problems.append("stale report: rerun at the current PR head")
    table = re.search(r"^\| gate \|.*\n(?:\|.*\n?)+", sec, re.M)
    if not table:
        problems.append("missing gate table")
    else:
        rows = table[0].splitlines()
        if len(rows) < 2 or not re.fullmatch(r"\|(?:-+\|)+", rows[1]):
            problems.append("missing gate table separator")
        gates = {}
        for row in rows[2:]:
            name, *cells = (cell.strip() for cell in row.strip("|").split("|"))
            if name in gates or len(cells) != len(tvs):
                problems.append(f"duplicate or incomplete gate: {name}")
            gates[name] = cells
        smoke = gates.get("smoke " + MANIFEST["perf"]["smoke"]["scene"], [])
        for name, cells in gates.items():
            for i, cell in enumerate(cells):
                if not measured_cell(name, cell, smoke[i] if i < len(smoke) else ""):
                    problems.append(f"failed or missing gate result: {name}")
        if tier and expected_gates(tier[1]) - gates.keys():
            problems.append("missing gates: " + ", ".join(sorted(expected_gates(tier[1]) - gates.keys())))
    for name, model, _, result in tvs:
        if model.strip() in ("?", ""):
            problems.append(f"TV {name.strip()} has no model")
        if result == "FAIL":
            problems.append(f"TV {name.strip()} reports FAIL: fix the failing gate, or list it in scenes.json with its issue")
    leaks = re.findall(r"^- leaks --atExit \(([^,]+), macOS\): PASS,", sec, re.M)
    if ("- ASan + UBSan" in sec or "- leaks --atExit" in sec) and (
            len(leaks) != len(HOST_TARGETS) or set(leaks) != HOST_TARGETS):
        problems.append("expected one passing leak result per host target")
    for line in re.findall(r"^- (.*): FAIL\b.*$", sec, re.M):
        problems.append(f"host check failed: {line.strip()}")
    for line in re.findall(r"^\*\*Run problem:\*\* (.*)$", sec, re.M):
        problems.append(f"run problem: {line.strip()}")
    if tvs:
        print("Device tests: " + ", ".join(f"{n.strip()} ({m.strip()}) {r}" for n, m, _, r in tvs))
if problems:
    print("Device test report check failed:\n- " + "\n- ".join(problems))
    sys.exit(1)
