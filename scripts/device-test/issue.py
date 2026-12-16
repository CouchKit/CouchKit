#!/usr/bin/env python3
"""Apple TV issue-report bundles: the `kind: "issue-report"` member of the couchkit-device-test/1 schema.

  issue.py build <stage> --out DIR --requested TV --kind devicetest|game --bundle-id ID ... [--include-raw-crash]
      Reads what scripts/device-test/report-issue collected in <stage> (a private temp dir) and writes DIR/bundle.json,
      DIR/summary.md and DIR/couchkit-issue-<time>.zip. Exit 1, writing nothing, if a captured value still looks
      private after scrubbing.
  issue.py validate <bundle.json>
      Checks a bundle against the schema and the privacy rules. Exit 1 with the problems listed.
  issue.py pick-crashes <crash-list.json> <executable>
      Prints the crash logs worth copying from a devicectl systemCrashLogs listing, newest first.
  issue.py app-executable <apps.json> <bundle-id>
      Prints the installed app's executable name from a devicectl `device info apps` listing, if it names one.

Privacy is by not collecting first: the TV's name is never written, crash logs become an allowlisted summary, the
bundle id keeps only its last segment, and the screenshot is re-encoded to pixels only. The text scrub (Scrubber) is
the second layer, for what a console line or an opted-in raw crash log can still carry. Only captured values are
scrubbed and checked; schema keys and the fixed vocabulary this file writes never are.

Stdlib only (macOS /usr/bin/python3, 3.9+).
"""
import argparse
import hashlib
import json
import os
import re
import struct
import sys
import time
import urllib.parse
import zipfile
import zlib

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from report import CHIPS, KIND_ISSUE, SCHEMA, load  # noqa: E402

CONSOLE_TAIL_LINES = 500
CONSOLE_LINE_MAX = 2000
CRASH_FRAMES = 12
MAX_CRASHES = 2

NOT_HEX_BEFORE, NOT_HEX_AFTER = r"(?<![0-9A-Fa-f])", r"(?![0-9A-Fa-f])"
NOT_ALNUM_BEFORE, NOT_ALNUM_AFTER = r"(?<![A-Za-z0-9])", r"(?![A-Za-z0-9])"
HEX = "[0-9A-Fa-f]"
# Embedded forms count: `run_<UDID>.log`, `serial_<serial>`. Hex runs are delimited by non-hex characters, not \b.
RE_UDID_NEW = re.compile(NOT_HEX_BEFORE + HEX + "{8}-" + HEX + "{16}" + NOT_HEX_AFTER)
RE_UDID_OLD = re.compile(NOT_HEX_BEFORE + HEX + "{40}" + NOT_HEX_AFTER)
RE_UUID = re.compile(NOT_HEX_BEFORE + HEX + "{8}-" + HEX + "{4}-" + HEX + "{4}-" + HEX + "{4}-" + HEX + "{12}" + NOT_HEX_AFTER)
RE_HEX_ECID = re.compile(r"0[xX]" + HEX + "{10,16}" + NOT_HEX_AFTER)
RE_ECID_KEYED = re.compile(r"(?i)((?:ecid|unique[ _-]?chip[ _-]?id)[\"'\s:=_-]*)(?:0x)?[0-9a-f]{6,}" + NOT_HEX_AFTER)
RE_SERIAL = re.compile(r"(?i)(serial(?:[ _-]?(?:number|no))?[\"'\s:=_-]*)(?-i:[A-Z0-9]{8,14})" + NOT_ALNUM_AFTER)
RE_HOME = re.compile(r"(?<![\w.~])/(?:Users|home)/(?!Shared\b)[^/\s\"'<>:\\]+")
RE_HOME_ESCAPED = re.compile(r"\\/(?:Users|home)\\/(?!Shared\b)[^/\s\"'<>:\\]+")
RE_SIGNING = re.compile(r"\b(?:Apple Development|Apple Distribution|iPhone Developer|iPhone Distribution|"
                        r"Developer ID Application|Mac Developer|Apple Worldwide Developer Relations)\b[^\n\"]*")
RE_TEAM_KEYED = re.compile(r"(?i)((?:development_team|codesigningteamid|teamidentifier|team[ _-]?id(?:entifier)?|"
                           r"com\.apple\.developer\.team-identifier|application-identifier|team)[\"'\s:=>]*(?:<string>)?)"
                           r"(?-i:[A-Z0-9]{10})" + NOT_ALNUM_AFTER)
RE_TEAM_APPID = re.compile(NOT_ALNUM_BEFORE + r"(?=[A-Z0-9]*[A-Z])[A-Z0-9]{10}\.(?=(?:[a-z][\w-]*\.[\w.-]+|\[bundle-prefix\]))")
RE_TOKEN_SHAPES = re.compile(r"(?:gh[pousr]_[A-Za-z0-9]{20,}|github_pat_\w{20,}|sk-[A-Za-z0-9_-]{20,}|AKIA[0-9A-Z]{16}|"
                             r"xox[abprs]-[A-Za-z0-9-]{10,}|eyJ[\w-]{10,}\.[\w-]{10,}\.[\w-]{10,})")
# After Bearer or capitalized Token, any value; after Digest with key=value params, the rest of the line;
# after lowercase basic/digest/token, an encoded-looking value (so "basic setup" and "the token expired" stay).
RE_SCHEME = re.compile(
    r"(?i:\b(bearer)(\s+)(?!\[redacted\])[^\s\"',;]+)|"
    r"\b(Token)(\s+)(?!\[redacted\])[^\s\"',;]+|"
    r"(?i:\b(digest)(\s+)(?!\[redacted\])(?=[^\n]*=)[^\n]+)|"
    r"(?i:\b(basic|digest|token)(\s+)(?!\[redacted\])(?=[^\s\"',;]*[\d=+/]|(?-i:[^\s\"',;][^\s\"',;]*[A-Z]))[^\s\"',;]{6,})"
)
RE_MAC = re.compile(r"(?<![0-9A-Fa-f:])(?:[0-9A-Fa-f]{2}:){5}[0-9A-Fa-f]{2}(?![0-9A-Fa-f:])")
RE_EMAIL = re.compile(r"[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}")
RE_IPV4 = re.compile(r"(?<![\d.])(?!127\.)(?!0\.0\.0\.0)(?:25[0-5]|2[0-4]\d|1?\d?\d)(?:\.(?:25[0-5]|2[0-4]\d|1?\d?\d)){3}(?![\d.])")
RE_IPV6 = re.compile(r"(?i)\b(?:fe80::[0-9a-f:%\w]+|(?:[0-9a-f]{1,4}:){7}[0-9a-f]{1,4})\b")

# A credential key, as a bare word or quoted: anything containing one of these words, then `=` or `:`.
CRED_WORDS = r"token|secret|password|passwd|pwd|auth|session|cookie|api[_-]?key|access|refresh|credential|private[_-]?key"
RE_CRED_KEY = re.compile(r"(?i)([\"']?)([A-Za-z0-9_.-]*(?:" + CRED_WORDS + r")[A-Za-z0-9_.-]*)\1(\s*[:=]\s*)")
RE_CRED_FIELD = re.compile(r"(?i)" + CRED_WORDS)
LINE_KEYS = re.compile(r"(?i)^(?:proxy-)?authorization$|^(?:set-)?cookie$")
UNQUOTED_END = re.compile(r"[\n&,;}\]\"']")

GENERIC_NAMES = {"apple tv", "appletv", "apple-tv", "tv"}
PUBLIC_BUNDLE_SEGMENTS = {"com", "org", "net", "io", "dev", "app", "co", "uk", "de", "github", "example", "couchkit"}

# The privacy rules, in the order they are applied. Each has a test in test_issue.py.
RULES = ["credential", "known-identifier", "device-name", "bundle-prefix", "home-path", "signing-identity", "team-id",
         "ecid", "serial", "udid", "uuid", "mac", "email", "ip"]


def redact_credentials(s, count=None):
    """Replaces the whole value after a credential key: to the closing quote when quoted, else to the end of the line
    for Authorization and Cookie headers, else to the next delimiter. Then values after Bearer, Basic, Digest, Token."""
    out, i = [], 0
    for m in RE_CRED_KEY.finditer(s):
        if m.start() < i:
            continue
        start = m.end()
        if start < len(s) and s[start] in "\"'":
            q = s[start]
            end = start + 1
            while end < len(s) and s[end] != q and s[end] != "\n":
                end += 2 if s[end] == "\\" else 1
            vstart, vend = start + 1, min(end, len(s))
        elif LINE_KEYS.match(m.group(2)):
            vstart, vend = start, s.find("\n", start) if "\n" in s[start:] else len(s)
        else:
            search_from = start + len("[redacted]") if s.startswith("[redacted]", start) else start
            e = UNQUOTED_END.search(s, search_from)
            vstart, vend = start, e.start() if e else len(s)
        value = s[vstart:vend]
        if not value.strip() or value.strip() == "[redacted]":
            continue
        out.append(s[i:vstart] + "[redacted]")
        i = vend
        if count is not None:
            count[0] += 1
    s = "".join(out) + s[i:]
    def _scheme_repl(m):
        for idx in (1, 3, 5, 7):
            if m.group(idx) is not None:
                return m.group(idx) + m.group(idx + 1) + "[redacted]"
        return m.group(0)
    s, n = RE_SCHEME.subn(_scheme_repl, s)
    s, n2 = RE_TOKEN_SHAPES.subn("[redacted]", s)
    if count is not None:
        count[0] += n + n2
    return s


def credential_leaks(s):
    return redact_credentials(s) != s


class Scrubber:
    """The second privacy layer for captured text. `substrings` are machine identifiers (UDID, ECID, serial, CoreDevice
    id, host names from devicectl) replaced wherever they occur; `tokens` are words (user and host names, the full
    name, the team ID, the TV's name) replaced as whole alphanumeric tokens. Each maps value → label, or None for a
    salted hash. Values shorter than 2 characters are skipped and listed in `skipped`. `allow` lists public strings
    that look like identifiers (the CouchKit commit)."""

    def __init__(self, salt, substrings=None, tokens=None, names=(), model_label="Apple TV", home=None, allow=(),
                 bundle_prefix=None):
        self.salt = salt
        self.model_label = model_label
        self.allow = {a for a in allow if a}
        self.hits = {r: 0 for r in RULES}
        self.skipped = []
        self.produced = []
        self.home = home.rstrip("/") if home and home not in ("/", "") else None
        self.subs = sorted(((str(k), v) for k, v in (substrings or {}).items() if k and len(str(k)) >= 4),
                           key=lambda kv: len(kv[0]), reverse=True)
        toks = {}
        for k, v in (tokens or {}).items():
            self._add_token(toks, k, v, "identifier")
        for n in names:
            if n and n.lower() not in GENERIC_NAMES and n.lower() != model_label.lower():
                for variant in (n, n.replace(" ", "-"), n.replace(" ", "_"), n.replace(" ", ""), n.replace("'", "")):
                    self._add_token(toks, variant, ("name", model_label), "device name")
        self.bundle_prefix = bundle_prefix
        if bundle_prefix:
            self.subs.insert(0, (bundle_prefix, ("bundle-prefix", "[bundle-prefix]")))
            for seg in bundle_prefix.split("."):
                if seg.lower() not in PUBLIC_BUNDLE_SEGMENTS:
                    self._add_token(toks, seg, ("bundle-prefix", "[bundle-prefix]"), "bundle id segment")
        self.tokens = sorted(toks.items(), key=lambda kv: len(kv[0]), reverse=True)
        self._tok_re = [(re.compile(NOT_ALNUM_BEFORE + re.escape(k) + NOT_ALNUM_AFTER, 0 if len(k) == 1 else re.I), v)
                        for k, v in self.tokens]
        self._sub_re = [(re.compile(re.escape(k), re.I), v) for k, v in self.subs]

    def _add_token(self, toks, value, label, what):
        value = str(value or "").strip()
        if not value:
            return
        toks.setdefault(value, label)

    def hash_id(self, value, prefix="udid"):
        return f"{prefix}-" + hashlib.sha256((self.salt + ":" + value.upper()).encode()).hexdigest()[:8]

    def _apply(self, rule, pattern, repl, s):
        out, n = pattern.subn(repl, s)
        self.hits[rule] += n
        return out

    def _labelled(self, rule_default, label, literal):
        rule, text = (label if isinstance(label, tuple) else (rule_default, label))
        return rule, text if text is not None else self.hash_id(literal)

    def _hashing(self, prefix):
        def repl(m):
            v = m.group(0)
            if v in self.allow:
                return v
            self.hits["udid" if prefix == "udid" else "uuid"] += 1
            return self.hash_id(v, prefix)
        return repl

    def text(self, s):
        """Scrubbed `s`. Every result is remembered in `produced`, which is what the final leak check reads."""
        if not isinstance(s, str) or not s:
            return s
        n = [0]
        s = redact_credentials(s, n)
        self.hits["credential"] += n[0]
        # Scrub team-id prefixes before bundle-prefix substitution so `<TEAM>.<bundle-prefix>.app` still matches.
        s = self._apply("team-id", RE_TEAM_APPID, "[team-id].", s)
        for (literal, label), (pat, _) in zip(self.subs, self._sub_re):
            if literal in self.allow:
                continue
            rule, repl = self._labelled("known-identifier", label, literal)
            s = self._apply(rule, pat, repl.replace("\\", "\\\\"), s)
        for (literal, label), (pat, _) in zip(self.tokens, self._tok_re):
            rule, repl = self._labelled("known-identifier", label, literal)
            s = self._apply("device-name" if rule == "name" else rule, pat, repl.replace("\\", "\\\\"), s)
        if self.home:
            s = self._apply("home-path", re.compile(re.escape(self.home) + r"(?![\w.-])"), "~", s)
            s = self._apply("home-path", re.compile(re.escape(self.home.replace("/", "\\/")) + r"(?![\w.-])"), "~", s)
        s = self._apply("home-path", RE_HOME, "~", s)
        s = self._apply("home-path", RE_HOME_ESCAPED, "~", s)
        s = self._apply("signing-identity", RE_SIGNING, "[signing identity]", s)
        s = self._apply("team-id", RE_TEAM_KEYED, r"\1[team-id]", s)
        s = self._apply("team-id", RE_TEAM_APPID, "[team-id].", s)
        s = self._apply("ecid", RE_ECID_KEYED, r"\1[redacted]", s)
        s = self._apply("ecid", RE_HEX_ECID, "[redacted]", s)
        s = self._apply("serial", RE_SERIAL, r"\1[redacted]", s)
        s = RE_UDID_NEW.sub(self._hashing("udid"), s)
        s = RE_UDID_OLD.sub(self._hashing("udid"), s)
        s = RE_UUID.sub(self._hashing("uuid"), s)
        s = self._apply("mac", RE_MAC, "[mac]", s)
        s = self._apply("email", RE_EMAIL, "[email]", s)
        s = self._apply("ip", RE_IPV4, "[ip]", s)
        s = self._apply("ip", RE_IPV6, "[ip]", s)
        self.produced.append(s)
        return s

    def obj(self, o, drop=None, scrub_cred_keys=False):
        """Scrubs string values only; keys are kept as they are, except keys matching `drop`, which are removed."""
        if isinstance(o, dict):
            out = {}
            for k, v in o.items():
                if drop and drop.search(str(k)):
                    continue
                if scrub_cred_keys and isinstance(k, str) and RE_CRED_FIELD.search(k):
                    if v is not None and v != "" and v != [] and v != {}:
                        self.hits["credential"] += 1
                        out[k] = "[redacted]"
                        self.produced.append("[redacted]")
                        continue
                out[k] = self.obj(v, drop, scrub_cred_keys=scrub_cred_keys)
            return out
        if isinstance(o, list):
            return [self.obj(v, drop, scrub_cred_keys=scrub_cred_keys) for v in o]
        return self.text(o) if isinstance(o, str) else o

    def leaks(self, text):
        """What still looks private in captured `text`: a known identifier, or anything a pattern rule matches."""
        found = set(pattern_leaks(text, self.allow))
        for (literal, _), (pat, _) in zip(self.subs, self._sub_re):
            if literal not in self.allow and pat.search(text):
                found.add("known identifier")
        for (literal, label), (pat, _) in zip(self.tokens, self._tok_re):
            if pat.search(text):
                found.add("device name" if isinstance(label, tuple) and label[0] == "name" else "known identifier")
        return sorted(found)


def pattern_leaks(text, allow=()):
    found = []
    if credential_leaks(text):
        found.append("credential")
    for name, pat in (("home path", RE_HOME), ("home path", RE_HOME_ESCAPED), ("signing identity", RE_SIGNING),
                      ("ECID", RE_HEX_ECID)):
        if pat.search(text):
            found.append(name)
    for name, pat in (("team id", RE_TEAM_KEYED), ("ECID", RE_ECID_KEYED), ("serial", RE_SERIAL)):
        if any("[" not in m.group(0) for m in pat.finditer(text)):
            found.append(name)
    for pat in (RE_UDID_NEW, RE_UDID_OLD, RE_UUID):
        if any(m.group(0) not in allow for m in pat.finditer(text)):
            found.append("raw UDID/UUID")
            break
    return sorted(set(found))


def device_identifiers(details):
    """Machine identifiers from devicectl's `device info details` (substring rule), and the TV's name, which is used
    only to scrub console lines and is never written."""
    subs, names = {}, set()
    result = (details or {}).get("result") or {}
    hw, dp, cp = (result.get(k) or {} for k in ("hardwareProperties", "deviceProperties", "connectionProperties"))
    for v in (result.get("identifier"), hw.get("udid")):
        if isinstance(v, str) and v:
            subs[v] = None
    ecid = hw.get("ecid")
    if isinstance(ecid, int):
        for form in (str(ecid), format(ecid, "x"), format(ecid, "016x")):
            subs[form] = ("ecid", "[redacted]")
    if isinstance(hw.get("serialNumber"), str):
        subs[hw["serialNumber"]] = ("serial", "[redacted]")
    hosts = []
    for k in ("potentialHostnames", "localHostnames", "hostname", "dnsName"):
        v = cp.get(k)
        hosts += v if isinstance(v, list) else [v] if isinstance(v, str) else []
    for h in hosts:
        if h:
            subs[h] = ("known-identifier", "[host]")
            if h.endswith(".local"):
                names.add(h[:-6])
    if isinstance(cp.get("tunnelIPAddress"), str):
        subs[cp["tunnelIPAddress"]] = ("ip", "[ip]")
    if isinstance(dp.get("name"), str):
        names.add(dp["name"])
    return subs, names


def xcconfig_secrets(path):
    """DEVELOPMENT_TEAM and a non-default BUNDLE_ID_PREFIX from a Local.xcconfig, as {value: label}. Never printed."""
    out = {}
    try:
        text = read(path)
    except OSError:
        return out
    for key, label in (("DEVELOPMENT_TEAM", ("team-id", "[team-id]")), ("BUNDLE_ID_PREFIX", ("bundle-prefix", "[bundle-prefix]"))):
        for m in re.finditer(rf"^\s*{key}\s*=\s*([^\s/]+)", text, re.M):
            v = m.group(1).strip()
            if v and v not in ("YOURTEAMID", "io.github.couchkit", "com.example.yourname"):
                out[v] = label
    return out


def host_identifiers():
    """This Mac's user name, full name and host names, as {value: label}. Tests inject their own instead."""
    import getpass
    import pwd
    import socket
    out = {}
    try:
        user = getpass.getuser()
        out[user] = ("known-identifier", "[user]")
        full = pwd.getpwnam(user).pw_gecos.split(",")[0].strip()
        if full:
            out[full] = ("known-identifier", "[user]")
            out[full.replace(" ", "")] = ("known-identifier", "[user]")
    except (KeyError, OSError):
        pass
    host = socket.gethostname()
    if host and host != "localhost":
        out[host] = ("known-identifier", "[host]")
        out[host.split(".")[0]] = ("known-identifier", "[host]")
    return {k: v for k, v in out.items() if k.lower() not in ("root", "runner")}


def read(path, mode="r"):
    with open(path, mode, **({} if "b" in mode else {"errors": "replace"})) as f:
        return f.read()


def crash_time(name):
    m = re.search(r"(\d{4}-\d{2}-\d{2}-\d{6})", name)
    return m.group(1) if m else ""


def walk_dicts(o):
    if isinstance(o, dict):
        yield o
        for v in o.values():
            yield from walk_dicts(v)
    elif isinstance(o, list):
        for v in o:
            yield from walk_dicts(v)


def pick_crashes(listing, executable):
    """Crash logs in a devicectl systemCrashLogs listing for `executable`, newest first, plus the newest jetsam event."""
    names = set()
    for d in walk_dicts(listing):
        for k in ("relativePath", "name", "path", "url"):
            v = d.get(k)
            if isinstance(v, str) and v.endswith(".ips"):
                names.add(v.split("file://")[-1].lstrip("/") if k == "url" else v)
    exe = executable.lower()
    newest = lambda ns: sorted(ns, key=lambda n: crash_time(os.path.basename(n)), reverse=True)
    exe_pat = re.compile(rf"^{re.escape(exe)}(?:-\d{{4}}-\d{{2}}-\d{{2}}|\.)", re.I) if exe else None
    ours = newest(n for n in names if exe_pat and exe_pat.match(os.path.basename(n)))
    jetsam = newest(n for n in names if os.path.basename(n).startswith("JetsamEvent"))
    return ours[:MAX_CRASHES] + jetsam[:1]


def app_record(apps, bundle_id):
    return next((d for d in walk_dicts(apps) if d.get("bundleIdentifier") == bundle_id), {})


def app_executable(apps, bundle_id):
    rec = app_record(apps, bundle_id)
    for k in ("CFBundleExecutable", "executableName", "bundleExecutable", "executable"):
        if isinstance(rec.get(k), str) and rec[k]:
            return rec[k]
    url = rec.get("url") or rec.get("path") or ""
    m = re.search(r"([^/]+)\.app/?$", str(url))
    return urllib.parse.unquote(m.group(1)) if m else ""


def split_ips(text):
    head, _, rest = text.partition("\n")
    try:
        header = json.loads(head)
    except ValueError:
        header = None
    try:
        body = json.loads(rest)
    except ValueError:
        body = None
    return header, body


def image_name(images, idx):
    if not (isinstance(idx, int) and 0 <= idx < len(images)):
        return "?"
    img = images[idx] or {}
    return img.get("name") or os.path.basename(str(img.get("path") or "")) or "?"


def summarize_ips(text, executable, bundle_id=None):
    """The allowlisted summary of an .ips crash log: no paths, image UUIDs, team IDs or device identifiers. None when
    the file isn't JSON, belongs to another app, or is a jetsam event that doesn't name `executable`."""
    header, body = split_ips(text)
    if not isinstance(header, dict) or not isinstance(body, dict):
        return None
    common = {"timestamp": header.get("timestamp") or body.get("captureTime"), "osVersion": header.get("os_version"),
              "appVersion": header.get("app_version"), "appBuild": header.get("build_version")}
    if header.get("bug_type") == "298" or "largestProcess" in body:
        procs = [p for p in body.get("processes", []) if str(p.get("name", "")).lower() == (executable or "").lower()]
        if not procs:
            return None
        p = procs[0]
        return {"type": "jetsam", **common, "reason": p.get("reason"), "rpages": p.get("rpages"),
                "largestProcess": body.get("largestProcess") == p.get("name")}
    # Verify the crash belongs to the target app before including its summary or raw log.
    crash_bundle = header.get("bundleID") or (body.get("coalitionName") if isinstance(body.get("coalitionName"), str) and "." in body.get("coalitionName") else None)
    if bundle_id and isinstance(crash_bundle, str) and crash_bundle.lower() != bundle_id.lower():
        return None
    crash_name = header.get("app_name") or body.get("procName")
    if executable and isinstance(crash_name, str) and crash_name.lower() != executable.lower():
        return None
    exc, term = body.get("exception") or {}, body.get("termination") or {}
    images, threads = body.get("usedImages") or [], body.get("threads") or []
    fault = body.get("faultingThread")
    thread = threads[fault] if isinstance(fault, int) and 0 <= fault < len(threads) else next(
        (t for t in threads if isinstance(t, dict) and t.get("triggered")), None)
    frames = []
    for f in (thread or {}).get("frames", [])[:CRASH_FRAMES]:
        image = image_name(images, f.get("imageIndex"))
        frame = f"{image} +{f.get('imageOffset', '?')}"
        if f.get("symbol"):
            frame += f" {f['symbol']}+{f.get('symbolLocation', 0)}"
        frames.append(frame)
    return {"type": "crash", **common, "exceptionType": exc.get("type"), "signal": exc.get("signal"),
            "codes": exc.get("codes"), "subtype": exc.get("subtype"),
            "termination": {k: term.get(k) for k in ("namespace", "code", "indicator") if term.get(k) is not None} or None,
            "faultingThread": fault if isinstance(fault, int) else None, "frames": frames}


RAW_CRASH_DROP = re.compile(r"(?i)uuid|udid|ecid|serial|team|crashreporterkey|identifierforvendor|sleepwake|codesign|"
                            r"incident|beta_identifier|roots_installed|bootsessionuuid")


def scrub_raw_ips(text, sc):
    """An opted-in raw crash log, decoded and scrubbed value by value (so escaped paths are seen as paths), with
    identifier keys dropped and credential fields redacted. None when it isn't JSON."""
    header, body = split_ips(text)
    if header is None or body is None:
        return None
    return (json.dumps(sc.obj(header, RAW_CRASH_DROP, scrub_cred_keys=True)) + "\n"
            + json.dumps(sc.obj(body, RAW_CRASH_DROP, scrub_cred_keys=True), indent=1) + "\n")


def console_stats(lines):
    hitches = [float(m.group(1)) for l in lines for m in [re.search(r"Hitch: ([\d.]+)ms", l)] if m]
    return {
        "jsExceptions": sum("JS Exception]" in l for l in lines),
        "errors": sum(bool(re.search(r"\bERROR\b", l)) for l in lines),
        "hitches": {"count": len(hitches), "maxMs": max(hitches) if hitches else None},
        "debugBuildWarning": any("WARNING: Debug (-Onone) build" in l for l in lines),
    }


PNG_SIG = b"\x89PNG\r\n\x1a\n"


def png_chunk(kind, data):
    return struct.pack(">I", len(data)) + kind + data + struct.pack(">I", zlib.crc32(kind + data) & 0xFFFFFFFF)


def sanitize_png(data):
    """The image as a new PNG of only IHDR, PLTE (palette images), one re-compressed IDAT and IEND: no ICC profile,
    text, EXIF, time or other metadata. None when `data` isn't a well-formed PNG."""
    if not data.startswith(PNG_SIG):
        return None
    i, ihdr, plte, idat, ended = 8, None, None, [], False
    while i + 12 <= len(data):
        length, kind = struct.unpack(">I4s", data[i:i + 8])
        end = i + 8 + length
        if end + 4 > len(data):
            return None
        body = data[i + 8:end]
        crc = struct.unpack(">I", data[end:end + 4])[0]
        if crc != zlib.crc32(kind + body) & 0xFFFFFFFF:
            return None
        if kind == b"IHDR":
            ihdr = body
        elif kind == b"PLTE":
            plte = body
        elif kind == b"IDAT":
            idat.append(body)
        elif kind == b"IEND":
            ended = True
            break
        i += 12 + length
    if not (ihdr and len(ihdr) == 13 and idat and ended):
        return None
    try:
        pixels = zlib.decompress(b"".join(idat))
    except zlib.error:
        return None
    color = ihdr[9]
    out = PNG_SIG + png_chunk(b"IHDR", ihdr)
    if color == 3:
        if not plte:
            return None
        out += png_chunk(b"PLTE", plte)
    return out + png_chunk(b"IDAT", zlib.compress(pixels, 9)) + png_chunk(b"IEND", b"")


def model_label_of(device):
    model = device.get("model")
    return device.get("marketingName") or (CHIPS[model].split("(")[-1].rstrip(")") if model in CHIPS else None) or "Apple TV"


def bundle_parts(bundle_id):
    parts = (bundle_id or "").split(".")
    return (".".join(parts[:-1]) or None), parts[-1]


def build(a, host_ids=None):
    stage = a.stage
    unavailable = []

    def missing(field, why, detail=None):
        unavailable.append({"field": field, "why": why, **({"detail": detail} if detail else {})})

    notes = os.path.join(stage, "notes.txt")
    for line in (read(notes).splitlines() if os.path.exists(notes) else []):
        field, _, why = line.partition("\t")
        if field:
            missing(field, why)
    details = load(os.path.join(stage, "details.json"), {}) or {}
    result = details.get("result") or {}
    hw, dp = result.get("hardwareProperties") or {}, result.get("deviceProperties") or {}
    model, marketing = hw.get("productType"), hw.get("marketingName")
    label = model_label_of({"model": model, "marketingName": marketing})

    subs, names = device_identifiers(details)
    requested = a.requested or ""
    if RE_UDID_NEW.fullmatch(requested) or RE_UDID_OLD.fullmatch(requested) or RE_UUID.fullmatch(requested):
        subs.setdefault(requested, None)
    elif requested and not requested.startswith("any-"):
        names.add(requested)
    tokens = {}
    for k, v in (xcconfig_secrets(a.local_xcconfig) if a.local_xcconfig else {}).items():
        (subs if "." in k else tokens)[k] = v
    for k, v in (host_identifiers() if host_ids is None else host_ids).items():
        tokens.setdefault(k, v)
    prefix, last = bundle_parts(a.bundle_id)
    salt = a.salt or os.urandom(8).hex()
    allow = [a.commit] if a.commit else []
    sc = Scrubber(salt, subs, tokens, names, label, os.path.expanduser("~"), allow, prefix)

    # Device: model, chip and OS only, plus a salted hash of the UDID. The name is never written.
    udid = hw.get("udid")
    device = {"id": sc.hash_id(udid) if udid else None, "model": sc.text(model), "marketingName": sc.text(marketing),
              "chip": sc.text(CHIPS.get(model, model)), "os": sc.text(dp.get("osVersionNumber")),
              "osBuild": sc.text(dp.get("osBuildUpdate"))}
    if not model:
        missing("device", "devicectl returned no device details")

    console, tail, raw_lines = None, [], []
    cpath = os.path.join(stage, "console.log")
    if os.path.exists(cpath):
        raw_lines = read(cpath).splitlines()
        tail = [sc.text(l[:CONSOLE_LINE_MAX]) for l in raw_lines[-CONSOLE_TAIL_LINES:]]
        console = {"file": "console.log", "lines": len(tail), "capturedLines": len(raw_lines), **console_stats(raw_lines)}
    elif not any(u["field"] == "console" for u in unavailable):
        missing("console", "no console capture")

    # Build configuration: only affirmative evidence; otherwise unknown.
    configuration, config_source = a.configuration or "unknown", a.configuration_source or "no evidence either way"
    if console and console["debugBuildWarning"]:
        configuration, config_source = "Debug", "console: the runtime's Debug-build warning"

    rec = app_record(load(os.path.join(stage, "apps.json"), {}) or {}, a.bundle_id)
    executable = (read(os.path.join(stage, "executable")).strip() if os.path.exists(os.path.join(stage, "executable")) else "") or a.executable or ""
    app = {"bundleId": ("[bundle-prefix]." if prefix else "") + sc.text(last), "kind": a.kind,
           "version": sc.text(rec.get("version") or a.app_version), "build": sc.text(rec.get("bundleVersion") or a.app_build),
           "configuration": configuration, "configurationSource": config_source}

    perf = memory = webgl = None
    if a.kind == "devicetest":
        p = load(os.path.join(stage, "perf.json"))
        if p and "frameMs" in p:
            perf = sc.obj({"source": "DeviceTest perf mode", "scene": a.scene,
                           **{k: p.get(k) for k in ("seconds", "frames", "frameMs", "droppedPerMin", "renderCpuMs", "couchPerf")}})
        else:
            missing("perf", "no perf report from DeviceTest", sc.text(((p or {}).get("error") or "")[:200]))
        s = load(os.path.join(stage, "soak.json"))
        if s and s.get("memory"):
            mb = [v for _, v in s["memory"]]
            memory = {"source": "DeviceTest soak mode", "scene": a.scene, "seconds": s.get("seconds"), "startMB": s.get("startMB"),
                      "footprintMB": s.get("endMB"), "peakMB": max(mb), "samples": len(mb)}
        else:
            missing("memory", "no soak report from DeviceTest", sc.text(((s or {}).get("error") or (s or {}).get("skipped") or "")[:200]))
        c = load(os.path.join(stage, "caps.json"))
        if c and isinstance(c.get("caps"), dict):
            m = c["caps"].get("memory") or {}
            webgl = sc.obj({k: v for k, v in c["caps"].items() if k != "memory"})
            if memory is not None and isinstance(m.get("available"), (int, float)) and m["available"] >= 0:
                memory["availableMB"] = round(m["available"] / 1048576, 1)
        else:
            missing("webgl", "no caps report from DeviceTest", sc.text(((c or {}).get("error") or "")[:200]))
    else:
        hit = (console or {}).get("hitches") or {}
        if console:
            perf = {"source": "console hitch lines (frames over 50 ms)", "hitches": hit.get("count"), "maxHitchMs": hit.get("maxMs")}
        missing("perf.frameMs", "frame-time percentiles need the DeviceTest host; a game reports only hitches over 50 ms in its console")
        missing("memory", "devicectl reports no per-process memory; only the DeviceTest host samples its footprint")
        missing("webgl", "the WebGL caps dump runs in the DeviceTest host only")

    crashes, raw_crashes = [], []
    cdir = os.path.join(stage, "crash")
    for name in sorted(os.listdir(cdir)) if os.path.isdir(cdir) else []:
        text = read(os.path.join(cdir, name))
        summary = summarize_ips(text, executable, a.bundle_id)
        if summary is None:
            if split_ips(text)[1] is None:
                missing("crashes", "a crash log was not JSON and was left out")
            continue
        crashes.append(sc.obj(summary))
        if a.include_raw_crash:
            raw = scrub_raw_ips(text, sc)
            if raw:
                raw_crashes.append((f"crash-{len(crashes)}.ips", raw))
    crashes.sort(key=lambda c: str(c.get("timestamp") or ""), reverse=True)

    png = None
    shot = os.path.join(stage, "screenshot.png")
    if os.path.exists(shot) and os.path.getsize(shot) > 0:
        png = sanitize_png(read(shot, "rb"))
        if png is None:
            missing("screenshot", "the capture was not a PNG and was left out")

    bundle = {
        "schema": SCHEMA, "kind": KIND_ISSUE, "created": time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime()),
        "head": a.commit,
        "couchkit": {"version": sc.text(a.version), "describe": sc.text(a.describe), "commit": a.commit,
                     "dirty": a.dirty == "1", "source": "the CouchKit checkout that ran report-issue"},
        "device": device, "app": app, "perf": perf, "memory": memory, "webgl": webgl, "console": console,
        "crashes": crashes, "screenshot": "screenshot.png" if png else None,
        "capture": {"seconds": a.seconds, "launched": a.launched == "1", "rawCrashLogs": bool(raw_crashes)},
        "unavailable": unavailable,
        "privacy": {"scrubbed": True, "rules": RULES, "redactions": {k: v for k, v in sc.hits.items() if v},
                    "skipped": sc.skipped},
    }

    problems = validate(bundle)
    for value in sc.produced:
        found = sc.leaks(value)
        if found:
            problems.append(f"a captured value still looks private after scrubbing ({', '.join(found)})")
            break
    if problems:
        print("issue report not written:\n- " + "\n- ".join(problems), file=sys.stderr)
        return 1

    files = {"bundle.json": json.dumps(bundle, indent=2) + "\n", "summary.md": summary_md(bundle)}
    if console:
        files["console.log"] = "\n".join(tail) + "\n"
    if webgl:
        files["webgl-caps.json"] = json.dumps(webgl, indent=2) + "\n"
    files.update(raw_crashes)
    os.makedirs(a.out, exist_ok=True)
    for n, t in files.items():
        with open(os.path.join(a.out, n), "w") as f:
            f.write(t)
    if png:
        with open(os.path.join(a.out, "screenshot.png"), "wb") as f:
            f.write(png)
    zpath = os.path.join(a.out, f"couchkit-issue-{time.strftime('%Y%m%d-%H%M%S')}.zip")
    with zipfile.ZipFile(zpath, "w", zipfile.ZIP_DEFLATED) as z:
        for n, t in files.items():
            z.writestr(n, t)
        if png:
            z.writestr("screenshot.png", png)
    print(json.dumps({"out": a.out, "zip": zpath, "rawCrashLogs": len(raw_crashes), "skipped": sc.skipped}))
    return 0


def fmt(v, unit=""):
    return "—" if v is None else f"{v}{unit}"


def summary_md(b):
    dv, app, ck = b["device"], b["app"], b["couchkit"]
    out = ["### Apple TV diagnostics", "",
           f"Generated by `scripts/device-test/report-issue` ({b['schema']}, {b['kind']}) on {b['created']}.", "",
           "| | |", "|---|---|",
           f"| CouchKit | {fmt(ck.get('version'))} · `{fmt(ck.get('describe'))}`{' (dirty)' if ck.get('dirty') else ''} |",
           f"| Apple TV | {fmt(dv.get('marketingName'))} · {fmt(dv.get('chip'))} · `{fmt(dv.get('model'))}` |",
           f"| tvOS | {fmt(dv.get('os'))} ({fmt(dv.get('osBuild'))}) |",
           f"| App | `{fmt(app.get('bundleId'))}` {fmt(app.get('version'))} ({fmt(app.get('build'))}) · {app.get('configuration')} ({app.get('configurationSource')}) |"]
    p = b.get("perf") or {}
    if p.get("frameMs"):
        f = p["frameMs"]
        out.append(f"| Frame time ({p.get('scene')}, {p.get('seconds')} s) | p50 {fmt(f.get('p50'))} · p95 {fmt(f.get('p95'))} · "
                   f"p99 {fmt(f.get('p99'))} ms · {fmt(p.get('droppedPerMin'))} dropped/min |")
    elif p:
        out.append(f"| Hitches (> 50 ms) | {fmt(p.get('hitches'))}, worst {fmt(p.get('maxHitchMs'), ' ms')} |")
    m = b.get("memory")
    if m:
        out.append(f"| Memory footprint | {fmt(m.get('startMB'))} → {fmt(m.get('footprintMB'))} MB (peak {fmt(m.get('peakMB'))}, "
                   f"{fmt(m.get('availableMB'))} MB available) |")
    w = b.get("webgl")
    if w:
        prm = w.get("params") or {}
        out.append(f"| WebGL | {'WebGL 2' if w.get('webgl2') else 'WebGL 1'} · {fmt(prm.get('RENDERER'))} · max texture "
                   f"{fmt(prm.get('MAX_TEXTURE_SIZE'))} · {len(w.get('extensions') or [])} extensions |")
    c = b.get("console")
    if c:
        out.append(f"| Console | last {c['lines']} of {c['capturedLines']} lines · {c['jsExceptions']} JS exceptions · "
                   f"{c['errors']} errors · {c['hitches']['count']} hitches |")
    out.append(f"| Crash logs | {len(b.get('crashes') or [])} |")
    for cr in b.get("crashes") or []:
        out += ["", f"**{cr.get('type')}** at {fmt(cr.get('timestamp'))} · app {fmt(cr.get('appVersion'))} ({fmt(cr.get('appBuild'))}) · {fmt(cr.get('osVersion'))}"]
        if cr.get("type") == "jetsam":
            out.append(f"reason {fmt(cr.get('reason'))}, {fmt(cr.get('rpages'))} resident pages, largest process: {cr.get('largestProcess')}")
        else:
            t = cr.get("termination") or {}
            out.append(f"{fmt(cr.get('exceptionType'))} {fmt(cr.get('signal'))} · {fmt(t.get('namespace'))} {fmt(t.get('indicator'))} · "
                       f"thread {fmt(cr.get('faultingThread'))}")
            if cr.get("frames"):
                # Indented, not fenced, so the summary still renders if it's pasted inside a fence.
                out += [""] + ["    " + f for f in cr["frames"]]
    if b.get("unavailable"):
        out += ["", "<details><summary>Not collected</summary>", ""]
        out += [f"- {u['field']}: {u['why']}" + (f" ({u['detail']})" if u.get("detail") else "") for u in b["unavailable"]]
        out += ["", "</details>"]
    red = b["privacy"].get("redactions") or {}
    out += ["", "Scrubbed before writing: " + (", ".join(f"{k} ×{v}" for k, v in red.items()) or "nothing matched")
            + ". Attach the zip after reviewing it.", ""]
    return "\n".join(out)


REQUIRED = {"schema": str, "kind": str, "created": str, "couchkit": dict, "device": dict, "app": dict, "crashes": list,
            "unavailable": list, "privacy": dict}
# Values this file writes itself: schema vocabulary, not captured data, so the privacy scan skips them.
FIXED_PATHS = {("schema",), ("kind",), ("created",), ("head",), ("couchkit", "commit"), ("couchkit", "source"),
               ("couchkit", "dirty"), ("privacy",), ("app", "kind"),
               ("app", "configuration"), ("app", "configurationSource"), ("unavailable", "field"), ("unavailable", "why"),
               ("perf", "source"), ("memory", "source"), ("console", "file"), ("screenshot",), ("device", "id")}


def captured_values(o, path=()):
    """Every captured string value in a bundle, with its path; fixed vocabulary is skipped."""
    if any(path[:len(f)] == f for f in FIXED_PATHS):
        return
    if isinstance(o, dict):
        for k, v in o.items():
            yield from captured_values(v, path + (k,))
    elif isinstance(o, list):
        for v in o:
            yield from captured_values(v, path)
    elif isinstance(o, str):
        yield path, o


def validate(b, allow=None):
    """Schema and privacy problems in an issue-report bundle (an empty list when it is valid)."""
    problems = []
    if not isinstance(b, dict):
        return ["not a JSON object"]
    if b.get("schema") != SCHEMA:
        problems.append(f"schema is {b.get('schema')!r}, not {SCHEMA}")
    if b.get("kind") != KIND_ISSUE:
        problems.append(f"kind is {b.get('kind')!r}, not {KIND_ISSUE}")
    for k, t in REQUIRED.items():
        if not isinstance(b.get(k), t):
            problems.append(f"{k}: missing or not a {t.__name__}")
    for k in ("perf", "memory", "webgl", "console"):
        if b.get(k) is not None and not isinstance(b[k], dict):
            problems.append(f"{k}: not an object or null")
    dv = b.get("device") if isinstance(b.get("device"), dict) else {}
    app = b.get("app") if isinstance(b.get("app"), dict) else {}
    priv = b.get("privacy") if isinstance(b.get("privacy"), dict) else {}
    ck = b.get("couchkit") if isinstance(b.get("couchkit"), dict) else {}
    for k in ("model", "chip", "os"):
        if k not in dv:
            problems.append(f"device.{k}: missing")
    for k in ("name", "tv"):
        if k in dv:
            problems.append(f"device.{k}: the TV's name is never written")
    if dv.get("id") is not None and not re.fullmatch(r"udid-[0-9a-f]{8}", str(dv["id"])):
        problems.append("device.id: not a salted short hash")
    if app.get("kind") not in ("devicetest", "game"):
        problems.append("app.kind: not devicetest or game")
    if app.get("configuration") not in ("Release", "Debug", "unknown"):
        problems.append("app.configuration: not Release, Debug or unknown")
    if "." in str(app.get("bundleId", "")) and not str(app.get("bundleId")).startswith("[bundle-prefix]."):
        problems.append("app.bundleId: the prefix must be replaced")
    if priv.get("scrubbed") is not True:
        problems.append("privacy.scrubbed is not true")
    for u in (b.get("unavailable") if isinstance(b.get("unavailable"), list) else []):
        if not (isinstance(u, dict) and u.get("field") and "why" in u):
            problems.append("unavailable: entries need field and why")
            break
    commit = ck.get("commit")
    allow = allow or ([commit] if commit else [])
    for path, v in captured_values(b):
        found = pattern_leaks(v, allow)
        if found:
            problems.append(f"{'.'.join(map(str, path))}: looks private ({', '.join(found)})")
    return problems


def main():
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    sub = p.add_subparsers(dest="cmd", required=True)
    b = sub.add_parser("build")
    b.add_argument("stage")
    b.add_argument("--out", required=True)
    b.add_argument("--requested", required=True)
    b.add_argument("--kind", required=True, choices=["devicetest", "game"])
    b.add_argument("--bundle-id", required=True)
    b.add_argument("--executable", default="")
    b.add_argument("--scene")
    b.add_argument("--configuration", choices=["Release", "Debug", "unknown"], default="unknown")
    b.add_argument("--configuration-source")
    b.add_argument("--app-version")
    b.add_argument("--app-build")
    b.add_argument("--version")
    b.add_argument("--describe")
    b.add_argument("--commit")
    b.add_argument("--dirty", default="0")
    b.add_argument("--seconds", type=int, default=0)
    b.add_argument("--launched", default="0")
    b.add_argument("--local-xcconfig")
    b.add_argument("--include-raw-crash", action="store_true")
    b.add_argument("--salt")
    v = sub.add_parser("validate")
    v.add_argument("bundle")
    c = sub.add_parser("pick-crashes")
    c.add_argument("listing")
    c.add_argument("executable")
    e = sub.add_parser("app-executable")
    e.add_argument("apps")
    e.add_argument("bundle_id")
    a = p.parse_args()
    if a.cmd == "build":
        sys.exit(build(a))
    if a.cmd == "pick-crashes":
        for n in pick_crashes(load(a.listing, {}), a.executable):
            print(n)
        sys.exit(0)
    if a.cmd == "app-executable":
        print(app_executable(load(a.apps, {}) or {}, a.bundle_id))
        sys.exit(0)
    problems = validate(load(a.bundle))
    if problems:
        print(f"{a.bundle}:\n- " + "\n- ".join(problems))
        sys.exit(1)
    print(f"{a.bundle}: valid {SCHEMA} {KIND_ISSUE} bundle")


if __name__ == "__main__":
    main()
