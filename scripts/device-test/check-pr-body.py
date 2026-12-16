#!/usr/bin/env python3
"""Checks that a PR body carries a well-formed "## Device tests" section (scripts/device-test/report output).

  check-pr-body.py < body.md

It verifies the section is there, names at least one Apple TV with a model, every TV passed, and has the gate
table. It does not re-run anything: device results come from contributors' and maintainers' TVs.
A PR that changes no runtime code can say "Device tests: not applicable — <reason>" instead (HTML comments, such
as the template's instructions, are ignored, and the reason can't be the "<reason>" placeholder).
"""
import re
import sys

body = sys.stdin.read().replace("\r\n", "\n").replace("\r", "\n")
body = re.sub(r"<!--.*?-->", "", body, flags=re.S)
na = re.search(r"^Device tests: not applicable\b[ \t]*(?:[-–—:][ \t]*)?(.*)$", body, re.M | re.I)
if na:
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
    tvs = re.findall(r"^\| ([^|\n]+) \| ([^|\n]+) \| ([^|\n]+) \| (PASS|FAIL) \|$", sec, re.M)
    if not tvs:
        problems.append("the TV table has no rows (| TV | model | tvOS | result |)")
    if not re.search(r"^\| gate \|", sec, re.M):
        problems.append("no gate table (| gate | <TV> … |)")
    if not re.search(r"^Tier: (smoke|merge|soak)", sec, re.M):
        problems.append('no "Tier:" line')
    for name, model, _, result in tvs:
        if model.strip() in ("?", ""):
            problems.append(f"TV {name.strip()} has no model")
        if result == "FAIL":
            problems.append(f"TV {name.strip()} reports FAIL: fix the failing gate, or list it in scenes.json with its issue")
    for line in re.findall(r"^- (.*): FAIL\b.*$", sec, re.M):
        problems.append(f"host check failed: {line.strip()}")
    for line in re.findall(r"^\*\*Run problem:\*\* (.*)$", sec, re.M):
        problems.append(f"run problem: {line.strip()}")
    if tvs:
        print("Device tests: " + ", ".join(f"{n.strip()} ({m.strip()}) {r}" for n, m, _, r in tvs))
if problems:
    print("Device test report check failed:\n- " + "\n- ".join(problems))
    sys.exit(1)
