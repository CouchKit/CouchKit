#!/usr/bin/env python3
"""Tests for issue.py (report-issue's privacy layers, bundle and schema), report.py's bundle kinds, and the GitHub
issue forms. No device needed: `scripts/device-test/report-issue --self-test`, or
`python3 -m unittest discover -s scripts/device-test -p 'test_*.py'`. Stdlib only; the issue-form check parses YAML
with Ruby or the repo's js-yaml and is skipped when neither is available.

The Build tests run issue.build on a fake stage with injected user and host fixtures, then read every file back from
the zip and the output folder and assert that each secret's actual representation is absent."""
import contextlib
import io
import json
import os
import re
import shutil
import struct
import subprocess
import sys
import tempfile
import types
import unittest
import zipfile
import zlib

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(os.path.dirname(HERE))
sys.path.insert(0, HERE)
import issue  # noqa: E402
import report  # noqa: E402

# Made-up identifiers in the shapes devicectl, consoles and crash logs use.
UDID_NEW = "00008110-001A2B3C4D5E801E"
UDID_OLD = "a1b2c3d4e5f60718293a4b5c6d7e8f9012345678"
COREDEVICE = "6F1C2B3A-1111-4C2D-9E8F-0123456789AB"
ECID = 1234567890123456
ECID_HEX = "0x462d53c8abac0"
SERIAL = "C02XK1ZZJG5H"
TEAM = "AB12CD34EF"
COMMIT = "d863466aa0b1c2d3e4f5a6b7c8d9e0f1a2b3c4d5"
HOST_IDS = {"adalove": ("known-identifier", "[user]"), "Ada Lovelace": ("known-identifier", "[user]"),
            "AdaLovelace": ("known-identifier", "[user]"), "adas-mbp.local": ("known-identifier", "[host]"),
            "adas-mbp": ("known-identifier", "[host]")}


def details(name="Lounge"):
    return {"result": {
        "identifier": COREDEVICE,
        "hardwareProperties": {"udid": UDID_NEW, "ecid": ECID, "serialNumber": SERIAL, "productType": "AppleTV14,1",
                               "marketingName": "Apple TV 4K (3rd generation)", "cpuType": {"name": "arm64e"}},
        "deviceProperties": {"name": name, "osVersionNumber": "18.2", "osBuildUpdate": "22K154"},
        "connectionProperties": {"potentialHostnames": [name.replace(" ", "-") + ".local", UDID_NEW + ".coredevice.local"]},
    }}


def chunk(kind, data):
    return struct.pack(">I", len(data)) + kind + data + struct.pack(">I", zlib.crc32(kind + data) & 0xFFFFFFFF)


def png(*extra):
    ihdr = struct.pack(">IIBBBBB", 1, 1, 8, 2, 0, 0, 0)
    return (b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", ihdr) + b"".join(chunk(k, d) for k, d in extra)
            + chunk(b"IDAT", zlib.compress(b"\0\x10\x20\x30")) + chunk(b"IEND", b""))


def png_chunks(data):
    i, kinds = 8, []
    while i + 8 <= len(data):
        length, kind = struct.unpack(">I4s", data[i:i + 8])
        kinds.append(kind)
        i += 12 + length
    return kinds


def ips(header, body):
    return json.dumps(header) + "\n" + json.dumps(body, indent=1)


CRASH_BODY = {
    "exception": {"type": "EXC_BAD_ACCESS", "signal": "SIGSEGV", "codes": "0x0000000000000001, 0x0000000000000000"},
    "termination": {"namespace": "SIGNAL", "indicator": "Segmentation fault: 11"},
    "faultingThread": 0,
    "threads": [{"frames": [{"imageIndex": 0, "imageOffset": 4242, "symbol": "CouchCanvasEngine.present()", "symbolLocation": 40},
                            {"imageIndex": 1, "imageOffset": 1234}]}],
    "usedImages": [{"name": "Poker", "uuid": "11111111-2222-3333-4444-555555555555",
                    "path": "\\/private\\/var\\/containers\\/Bundle\\/Application\\/" + COREDEVICE + "\\/Poker.app\\/Poker"},
                   {"name": "JavaScriptCore"}],
    "codeSigningTeamID": "ABCDEFGHIJ", "crashReporterKey": UDID_OLD,
    "procPath": "/private/var/containers/Bundle/Application/" + COREDEVICE + "/Poker.app/Poker",
    "projectPath": "/Users/demo/project", "note": "built in \\/Users\\/demo\\/project",
}
CRASH_HEADER = {"app_name": "Poker", "timestamp": "2026-12-16 11:58:01.00 -0800", "bug_type": "309", "app_version": "1.2",
                "build_version": "5", "os_version": "Apple TVOS 18.2 (22K154)", "incident_id": COREDEVICE}


class Fixture(unittest.TestCase):
    """A fake report-issue stage for a game on a TV called `tv_name`."""
    tv_name = "Lounge"
    bundle_id = "com.alexsmith.poker"

    def setUp(self):
        self.d = tempfile.mkdtemp()
        self.stage = os.path.join(self.d, "stage")
        self.out = os.path.join(self.d, "out")
        os.makedirs(os.path.join(self.stage, "crash"))
        self.write("details.json", json.dumps(details(self.tv_name)))
        self.write("device.json", json.dumps({"requested": self.tv_name, "name": self.tv_name, "model": "AppleTV14,1"}))
        self.write("apps.json", json.dumps({"result": {"apps": [{"bundleIdentifier": self.bundle_id, "name": "Poker",
                                                                 "version": "1.2", "bundleVersion": "5"}]}}))
        self.console = []

    def tearDown(self):
        shutil.rmtree(self.d)

    def write(self, name, data):
        mode = "wb" if isinstance(data, bytes) else "w"
        with open(os.path.join(self.stage, name), mode) as f:
            f.write(data)

    def build(self, host_ids=HOST_IDS, **kw):
        if self.console:
            self.write("console.log", "\n".join(self.console) + "\n")
        args = dict(stage=self.stage, out=self.out, requested=self.tv_name, kind="game", bundle_id=self.bundle_id,
                    executable="Poker", scene=None, configuration="unknown", configuration_source=None, app_version=None,
                    app_build=None, version="0.4.0", describe="0.4.0-1-gd863466", commit=COMMIT, dirty="0", seconds=30,
                    launched="1", local_xcconfig=None, include_raw_crash=False, salt="fixed")
        args.update(kw)
        err = io.StringIO()
        with contextlib.redirect_stdout(io.StringIO()), contextlib.redirect_stderr(err):
            rc = issue.build(types.SimpleNamespace(**args), host_ids=host_ids)
        self.assertEqual(rc, 0, err.getvalue())
        return json.loads(self.read_back()["bundle.json"])

    def read_back(self):
        """Every output file: the zip's members and the loose files, as text (latin-1 for the PNG)."""
        files = {}
        zips = [n for n in os.listdir(self.out) if n.endswith(".zip")]
        self.assertEqual(len(zips), 1)
        with zipfile.ZipFile(os.path.join(self.out, zips[0])) as z:
            for n in z.namelist():
                files[n] = z.read(n).decode("latin-1")
        for n in os.listdir(self.out):
            if not n.endswith(".zip"):
                with open(os.path.join(self.out, n), "rb") as f:
                    files["out/" + n] = f.read().decode("latin-1")
        return files

    def assert_absent(self, *secrets, token=False):
        """No output file contains any secret (case-insensitive; whole alphanumeric tokens when `token`)."""
        for name, text in self.read_back().items():
            for s in secrets:
                pat = (r"(?<![A-Za-z0-9])" + re.escape(s) + r"(?![A-Za-z0-9])") if token else re.escape(s)
                self.assertIsNone(re.search(pat, text, re.I), f"{s!r} in {name}")


class F1Credentials(Fixture):
    def test_whole_credential_values_are_removed(self):
        self.console = [
            "[Poker] Authorization: Bearer abc123",
            "[Poker] proxy Authorization: Basic dXNlcjpwYXNz",
            "[Poker] Cookie: sid=s3ss10nvalue; theme=dark; uid=u55er",
            "[Poker] Set-Cookie: refresh=r3fr3sh; Path=/; HttpOnly",
            "[Poker] relay GET /join?seat=2&accessToken=demo98765432&x=1",
            '[Poker] login {"user": "p1", "password": "correct horse battery"}',
            "[Poker] password=correct horse battery staple",
            "[Poker] header bearer tok3n9",
            "[Poker] api_key: AIzaFakeKey1234567",
            "[Poker] Token abcdefgh",
            '[Poker] Digest username="alice", realm="tv", response="secretDigestVal"',
        ]
        b = self.build()
        self.assertGreater(b["privacy"]["redactions"]["credential"], 0)
        self.assert_absent("abc123", "dXNlcjpwYXNz", "s3ss10nvalue", "u55er", "r3fr3sh", "demo98765432",
                           "correct horse", "battery", "tok3n9", "AIzaFakeKey", "abcdefgh", "secretDigestVal")
        for line in self.console:
            once = issue.redact_credentials(line)
            self.assertEqual(issue.redact_credentials(once), once, f"not idempotent on: {line!r}")
            self.assertFalse(issue.credential_leaks(once), f"still flagged as leak: {once!r}")

    def test_ordinary_words_survive(self):
        for text in ("basic setup", "key=ArrowUp pressed", "the token expired"):
            self.assertEqual(issue.redact_credentials(text), text)


class F2EmbeddedIdentifiers(Fixture):
    def test_embedded_forms(self):
        self.console = [f"[Poker] wrote run_{UDID_NEW}.log", f"[Poker] id serial_{SERIAL}", f"[Poker] chip {ECID_HEX}",
                        f"[Poker] chip ECID:{ECID}", "[Poker] opened Lounge_2026.log", f"[Poker] legacy {UDID_OLD}x",
                        f"[Poker] dev{COREDEVICE}"]
        self.build()
        self.assert_absent(UDID_NEW, SERIAL, ECID_HEX, ECID_HEX[2:], str(ECID), UDID_OLD, COREDEVICE)
        self.assert_absent("Lounge", token=False)

    def test_hash_is_salted_and_stable(self):
        a, b = issue.Scrubber("a"), issue.Scrubber("b")
        self.assertEqual(a.text(UDID_NEW), a.text(UDID_NEW))
        self.assertNotEqual(a.text(UDID_NEW), b.text(UDID_NEW))
        self.assertRegex(a.text(UDID_NEW), r"^udid-[0-9a-f]{8}$")
        self.assertEqual(issue.Scrubber("a", allow=[COMMIT]).text(COMMIT), COMMIT)


class F3CrashLogs(Fixture):
    def setUp(self):
        super().setUp()
        self.write("crash/Poker-2026-12-16-115801.ips", ips(CRASH_HEADER, CRASH_BODY))

    def test_summary_only_by_default(self):
        b = self.build()
        files = self.read_back()
        self.assertFalse([n for n in files if n.endswith(".ips")], "no raw crash log without --include-raw-crash")
        c = b["crashes"][0]
        self.assertEqual((c["exceptionType"], c["signal"], c["faultingThread"]), ("EXC_BAD_ACCESS", "SIGSEGV", 0))
        self.assertEqual(c["frames"][0], "Poker +4242 CouchCanvasEngine.present()+40")
        self.assertEqual((c["appVersion"], c["appBuild"]), ("1.2", "5"))
        self.assertEqual(set(c), {"type", "timestamp", "osVersion", "appVersion", "appBuild", "exceptionType", "signal",
                                  "codes", "subtype", "termination", "faultingThread", "frames"})
        self.assert_absent("ABCDEFGHIJ", "/Users/demo", "\\/Users\\/demo", "11111111-2222", COREDEVICE, UDID_OLD)

    def test_raw_opt_in_is_scrubbed_structurally(self):
        body = {**CRASH_BODY, "password": "rawIpsPassword99", "auth": "rawIpsAuth77",
                "nested": {"api_key": ["rawIpsApiKey88", "rawIpsApiKey89"]}}
        self.write("crash/Poker-2026-12-16-115801.ips", ips(CRASH_HEADER, body))
        self.build(include_raw_crash=True)
        files = self.read_back()
        self.assertIn("crash-1.ips", files)
        self.assertIn("EXC_BAD_ACCESS", files["crash-1.ips"])
        self.assert_absent("ABCDEFGHIJ", "demo", "11111111-2222", COREDEVICE, UDID_OLD,
                           "rawIpsPassword99", "rawIpsAuth77", "rawIpsApiKey88", "rawIpsApiKey89")

    def test_unrelated_app_crash_is_excluded(self):
        other_hdr = {**CRASH_HEADER, "app_name": "Poker-Plus", "bundleID": "com.other.pokerplus"}
        other_body = {**CRASH_BODY, "procName": "Poker-Plus"}
        self.write("crash/Poker-Plus-2026-12-16-120000.ips", ips(other_hdr, other_body))
        b = self.build(include_raw_crash=True)
        self.assertEqual(len(b["crashes"]), 1)
        self.assert_absent("Poker-Plus")

    def test_alphabetic_team_id_in_text(self):
        s = issue.Scrubber("s")
        self.assertNotIn("ABCDEFGHIJ", s.text('"codeSigningTeamID":"ABCDEFGHIJ"'))
        self.assertNotIn("demo", s.text('"path":"\\/Users\\/demo\\/project"'))


class F4ShortAndPrefixNames(Fixture):
    tv_name = "Q"
    bundle_id = "com.alexsmith.mygame"

    def test_one_character_tv_name(self):
        self.console = ["[Poker] ready", "[Poker] log=Q"]
        b = self.build()
        self.assertNotIn("name", b["device"])
        self.assert_absent("Q", token=True)
        shutil.rmtree(self.out)
        self.tv_name = "A"
        self.write("details.json", json.dumps(details("A")))
        self.console = ["[Poker] log=A"]
        b2 = self.build()
        self.assertNotIn("name", b2["device"])
        self.assertIn("log=Apple TV", self.read_back()["console.log"])
        self.assertIsNone(re.search(r"(?<![A-Za-z0-9])A(?![A-Za-z0-9])", self.read_back()["console.log"]))

    def test_team_id_before_bundle_prefix_and_checkout_metadata(self):
        self.console = ["[Poker] id AB12CD34EF.com.alexsmith.mygame", "[Poker] alpha ABCDEFGHIJ.com.alexsmith.mygame"]
        self.build(describe="0.4.0-adas-mbp", version="0.4.0-adalove")
        self.assert_absent("AB12CD34EF", "ABCDEFGHIJ", "alexsmith", "adas-mbp", "adalove")

    def test_two_character_user_and_host(self):
        self.console = ["[Poker] built by al on pc", "[Poker] all is well"]
        self.build(host_ids={"al": ("known-identifier", "[user]"), "pc": ("known-identifier", "[host]")})
        self.assert_absent("al", "pc", token=True)
        self.assertIn("all is well", self.read_back()["console.log"])

    def test_private_bundle_prefix(self):
        self.console = ["[Poker] Launched com.alexsmith.mygame", "[Poker] save /var/mobile/alexsmith/x"]
        b = self.build(host_ids={"Alex Smith": ("known-identifier", "[user]"), "AlexSmith": ("known-identifier", "[user]")})
        self.assertEqual(b["app"]["bundleId"], "[bundle-prefix].mygame")
        self.assert_absent("alexsmith", "Alex Smith")

    def test_mac_user_and_host_names(self):
        self.console = ["[Poker] built by adalove on adas-mbp.local", "[Poker] owner Ada Lovelace", "[Poker] host adas-mbp"]
        b = self.build()
        self.assert_absent("adalove", "adas-mbp", "Ada Lovelace", "Lovelace")
        self.assertGreater(b["privacy"]["redactions"]["known-identifier"], 0)


class F5Screenshot(Fixture):
    def test_png_reencoded_without_metadata(self):
        self.write("screenshot.png", png((b"iCCP", b"Lounge\0\0" + zlib.compress(b"profile")), (b"tEXt", b"Comment\0Lounge"),
                                         (b"eXIf", b"MM\0*Lounge"), (b"tIME", b"\x07\xea\x0c\x10\x0c\0\0")))
        b = self.build()
        shot = self.read_back()["screenshot.png"].encode("latin-1")
        self.assertEqual(png_chunks(shot), [b"IHDR", b"IDAT", b"IEND"])
        self.assertEqual(zlib.decompress(issue.sanitize_png(shot)[33 + 8:-12]), b"\0\x10\x20\x30")
        self.assertEqual(b["screenshot"], "screenshot.png")
        self.assert_absent("Lounge")

    def test_non_png_dropped(self):
        self.write("screenshot.png", b"\xff\xd8\xff\xe0JFIF Lounge")
        b = self.build()
        self.assertIsNone(b["screenshot"])
        self.assertNotIn("screenshot.png", self.read_back())
        self.assertIn("screenshot", [u["field"] for u in b["unavailable"]])

    def test_corrupt_png_dropped(self):
        base = png()
        for cut in (1, 2, 3, 6):
            self.assertIsNone(issue.sanitize_png(base[:-cut]), f"truncated by {cut} bytes")
        self.write("screenshot.png", base[:-1])
        b = self.build()
        self.assertIsNone(b["screenshot"])
        self.assertNotIn("screenshot.png", self.read_back())
        self.assertIn("screenshot", [u["field"] for u in b["unavailable"]])


class F6SchemaSafeNames(Fixture):
    def check(self, name):
        self.tv_name = name
        self.setUp_name(name)
        self.console = [f"[Poker] pad server on {name}", "[Poker] field of view 70, home screen"]
        self.write("notes.txt", "screenshot\tskipped (--no-screenshot)\n")
        b = self.build()
        self.assertEqual(issue.validate(b), [])
        self.assertEqual(b["unavailable"][0]["field"], "screenshot")
        self.assertIn("home-path", b["privacy"]["rules"])
        self.assertIn("field", b["unavailable"][0])

    def setUp_name(self, name):
        self.write("details.json", json.dumps(details(name)))

    def test_tv_named_home(self):
        self.check("Home")

    def test_tv_named_field(self):
        self.check("Field")

    def test_tv_named_like_schema_values(self):
        for name in ("kind", "game", "Release", "why"):
            with self.subTest(name=name):
                self.check(name)
                shutil.rmtree(self.out)


class Configuration(Fixture):
    def test_unknown_without_evidence(self):
        self.console = ["[Poker] ready"]
        self.assertEqual(self.build()["app"]["configuration"], "unknown")

    def test_debug_from_runtime_warning(self):
        self.console = ["[Poker] WARNING: Debug (-Onone) build — use Release (-O) for 60fps tvOS testing"]
        self.assertEqual(self.build()["app"]["configuration"], "Debug")

    def test_executable_from_installed_app(self):
        apps = {"result": {"apps": [{"bundleIdentifier": "com.example.game", "CFBundleExecutable": "PokerNight"},
                                    {"bundleIdentifier": "com.example.other", "url": "file:///x/Card%20Game.app/"}]}}
        self.assertEqual(issue.app_executable(apps, "com.example.game"), "PokerNight")
        self.assertEqual(issue.app_executable(apps, "com.example.other"), "Card Game")
        self.assertEqual(issue.app_executable(apps, "com.example.none"), "")

    def test_staged_executable_is_used_for_crashes(self):
        self.write("executable", "PokerNight\n")
        jet = ips({"bug_type": "298", "timestamp": "t"}, {"largestProcess": "PokerNight",
                                                          "processes": [{"name": "PokerNight", "reason": "per-process-limit"}]})
        self.write("crash/JetsamEvent-2026-12-16-120000.ips", jet)
        self.assertEqual(self.build()["crashes"][0]["reason"], "per-process-limit")


class DeviceTestBundle(Fixture):
    bundle_id = "io.github.couchkit.devicetest"

    def test_devicetest(self):
        for name, data in {"perf.json": {"seconds": 30, "frames": 1800, "frameMs": {"p50": 16.67, "p95": 17.2, "p99": 18.9},
                                         "droppedPerMin": 1.2, "renderCpuMs": {"p50": 4.1}},
                           "soak.json": {"seconds": 20, "memory": [[0, 120.5], [10, 121.0], [20, 121.4]], "startMB": 120.5, "endMB": 121.4},
                           "caps.json": {"caps": {"webgl2": True, "params": {"RENDERER": "Apple A15 GPU", "MAX_TEXTURE_SIZE": 16384},
                                                  "extensions": ["EXT_color_buffer_float"],
                                                  "memory": {"footprint": 1, "resident": 1, "available": 524288000}}}}.items():
            self.write(name, json.dumps(data))
        b = self.build(kind="devicetest", executable="DeviceTest", scene="fog3d", configuration="Release",
                       configuration_source="built Release by report-issue")
        self.assertEqual(issue.validate(b), [])
        self.assertEqual(b["perf"]["frameMs"]["p95"], 17.2)
        self.assertEqual((b["memory"]["peakMB"], b["memory"]["availableMB"]), (121.4, 500.0))
        self.assertEqual(b["webgl"]["params"]["MAX_TEXTURE_SIZE"], 16384)
        self.assertEqual(b["app"]["bundleId"], "[bundle-prefix].devicetest")
        files = self.read_back()
        self.assertIn("webgl-caps.json", files)
        self.assertIn("p95 17.2", files["summary.md"])

    def test_refuses_to_write_a_leak(self):
        self.console = [f"[Poker] {UDID_NEW}"]
        orig = issue.Scrubber.text

        def lazy(sc, s):
            sc.produced.append(s)
            return s
        issue.Scrubber.text = lazy
        try:
            with contextlib.redirect_stdout(io.StringIO()), contextlib.redirect_stderr(io.StringIO()):
                self.write("console.log", "\n".join(self.console))
                rc = issue.build(types.SimpleNamespace(
                    stage=self.stage, out=self.out, requested="Lounge", kind="game", bundle_id=self.bundle_id, executable="",
                    scene=None, configuration="unknown", configuration_source=None, app_version=None, app_build=None,
                    version="0", describe="0", commit=COMMIT, dirty="0", seconds=1, launched="1", local_xcconfig=None,
                    include_raw_crash=False, salt="s"), host_ids={})
        finally:
            issue.Scrubber.text = orig
        self.assertEqual(rc, 1)
        self.assertFalse(os.path.exists(self.out))


class Rules(unittest.TestCase):
    def test_home_signing_team_network(self):
        s = issue.Scrubber("s", home="/Users/ada", tokens={TEAM: ("team-id", "[team-id]")})
        self.assertEqual(s.text("/Users/ada/Code/g.ts:1 and /home/carol/y"), "~/Code/g.ts:1 and ~/y")
        self.assertEqual(s.text("/Users/Shared/x"), "/Users/Shared/x")
        out = s.text(f'"Apple Development: Ada Lovelace ({TEAM})" DEVELOPMENT_TEAM = {TEAM}')
        self.assertNotIn(TEAM, out)
        self.assertNotIn("Lovelace", out)
        self.assertEqual(s.text("application-identifier ZZ99YY88XX.io.example.game"), "application-identifier [team-id].io.example.game")
        self.assertEqual(s.text("mac a4:83:e7:01:02:03 ip 192.168.1.23 lo 127.0.0.1"), "mac [mac] ip [ip] lo 127.0.0.1")
        self.assertEqual(s.text("mail ada@example.com"), "mail [email]")
        self.assertEqual(s.text("tvOS 18.2 build 22K154"), "tvOS 18.2 build 22K154")

    def test_obj_keeps_keys(self):
        s = issue.Scrubber("s", tokens={"field": ("known-identifier", "[x]")})
        self.assertEqual(s.obj({"field": "field", "n": 1}), {"field": "[x]", "n": 1})

    def test_xcconfig_secrets(self):
        d = tempfile.mkdtemp()
        try:
            p = os.path.join(d, "Local.xcconfig")
            with open(p, "w") as f:
                f.write(f"DEVELOPMENT_TEAM = {TEAM}\nBUNDLE_ID_PREFIX = com.adalovelace\n")
            self.assertEqual(set(issue.xcconfig_secrets(p)), {TEAM, "com.adalovelace"})
            with open(p, "w") as f:
                f.write("DEVELOPMENT_TEAM = YOURTEAMID\n// BUNDLE_ID_PREFIX = com.example.yourname\n")
            self.assertEqual(issue.xcconfig_secrets(p), {})
        finally:
            shutil.rmtree(d)


def sample_bundle():
    return {
        "schema": report.SCHEMA, "kind": report.KIND_ISSUE, "created": "2026-12-16T12:00:00Z", "head": COMMIT,
        "couchkit": {"version": "0.4.0", "describe": "0.4.0-1-gd863466", "commit": COMMIT, "dirty": False},
        "device": {"id": "udid-0123abcd", "model": "AppleTV14,1", "marketingName": "Apple TV 4K (3rd generation)",
                   "chip": "A15 (Apple TV 4K 3rd gen)", "os": "18.2", "osBuild": "22K154"},
        "app": {"bundleId": "[bundle-prefix].devicetest", "kind": "devicetest", "configuration": "Release",
                "configurationSource": "built Release by report-issue"},
        "perf": {"frameMs": {"p50": 16.7, "p95": 17.1, "p99": 18.0}, "droppedPerMin": 0.5}, "memory": None, "webgl": None,
        "console": None, "crashes": [], "screenshot": None, "unavailable": [{"field": "memory", "why": "test"}],
        "privacy": {"scrubbed": True, "rules": issue.RULES, "redactions": {}, "skipped": []},
    }


class Schema(unittest.TestCase):
    def test_sample_bundle_is_valid(self):
        self.assertEqual(issue.validate(sample_bundle()), [])

    def test_problems_are_reported(self):
        b = sample_bundle()
        b.update(kind="test-run", privacy={"scrubbed": False})
        b["device"].update(id=UDID_NEW, name="Lounge")
        b["app"].update(configuration="Profile", bundleId="com.alexsmith.game")
        b["perf"]["note"] = f"seen on {UDID_NEW}"
        del b["crashes"]
        problems = " | ".join(issue.validate(b))
        for want in ("kind is", "crashes", "device.id", "device.name", "app.configuration", "app.bundleId",
                     "privacy.scrubbed", "perf.note: looks private"):
            self.assertIn(want, problems)
        b2 = sample_bundle()
        b2["privacy"] = {"scrubbed": "false"}
        b2["device"] = "not-a-dict"
        problems2 = " | ".join(issue.validate(b2))
        self.assertIn("privacy.scrubbed is not true", problems2)
        self.assertIn("device: missing or not a dict", problems2)

    def test_report_kinds(self):
        self.assertEqual(report.bundle_kind({"schema": report.SCHEMA}), report.KIND_TEST_RUN)
        self.assertEqual(report.bundle_kind(sample_bundle()), report.KIND_ISSUE)

    def test_merge_rejects_issue_bundles(self):
        d = tempfile.mkdtemp()
        try:
            p = os.path.join(d, "bundle.json")
            with open(p, "w") as f:
                json.dump(sample_bundle(), f)
            r = subprocess.run([sys.executable, os.path.join(HERE, "report.py"), "merge", p], capture_output=True, text=True)
            self.assertNotEqual(r.returncode, 0)
            self.assertIn("issue-report bundle has no gates", r.stderr)
        finally:
            shutil.rmtree(d)


class Crashes(unittest.TestCase):
    def test_pick_newest_for_executable(self):
        listing = {"result": {"files": [{"relativePath": n} for n in (
            "Poker-2026-12-15-101010.ips", "Poker-2026-12-16-115801.ips", "Other-2026-12-16-120000.ips",
            "Poker-Plus-2026-12-16-120000.ips",
            "JetsamEvent-2026-12-16-120500.ips", "Poker-2026-12-01-000000.ips")]}}
        self.assertEqual(issue.pick_crashes(listing, "Poker"),
                         ["Poker-2026-12-16-115801.ips", "Poker-2026-12-15-101010.ips", "JetsamEvent-2026-12-16-120500.ips"])

    def test_jetsam_only_when_it_names_the_app(self):
        jet = ips({"bug_type": "298", "timestamp": "t"}, {"largestProcess": "Poker", "processes": [{"name": "Poker", "reason": "x", "rpages": 9}]})
        self.assertEqual(issue.summarize_ips(jet, "Poker")["reason"], "x")
        self.assertIsNone(issue.summarize_ips(jet, "DeviceTest"))
        self.assertIsNone(issue.summarize_ips("not json", "Poker"))


def load_yaml(path):
    """Parsed YAML through Ruby (macOS, GitHub runners) or the repo's js-yaml; None when neither is available."""
    ruby = shutil.which("ruby")
    if ruby:
        r = subprocess.run([ruby, "-ryaml", "-rjson", "-e", "puts JSON.generate(YAML.safe_load(File.read(ARGV[0])))", path],
                           capture_output=True, text=True)
        if r.returncode == 0:
            return json.loads(r.stdout)
        raise AssertionError(f"{path}: {r.stderr.strip()}")
    node = shutil.which("node")
    if node and os.path.isdir(os.path.join(ROOT, "node_modules", "js-yaml")):
        r = subprocess.run([node, "-e", "const y=require('js-yaml'),fs=require('fs');"
                            "process.stdout.write(JSON.stringify(y.load(fs.readFileSync(process.argv[1],'utf8'))))", path],
                           capture_output=True, text=True, cwd=ROOT)
        if r.returncode == 0:
            return json.loads(r.stdout)
        raise AssertionError(f"{path}: {r.stderr.strip()}")
    return None


class IssueForms(unittest.TestCase):
    """The structure GitHub's issue-form schema requires (docs.github.com, "Syntax for issue forms")."""
    DIR = os.path.join(ROOT, ".github", "ISSUE_TEMPLATE")

    def test_forms(self):
        forms = sorted(n for n in os.listdir(self.DIR) if n.endswith((".yml", ".yaml")) and n != "config.yml")
        self.assertIn("apple-tv-issue.yml", forms)
        for name in forms:
            form = load_yaml(os.path.join(self.DIR, name))
            if form is None:
                self.skipTest("no YAML parser (ruby or node_modules/js-yaml)")
            with self.subTest(form=name):
                self.check_form(form)

    def check_form(self, form):
        for k in ("name", "description", "body"):
            self.assertIn(k, form)
        self.assertIsInstance(form["body"], list)
        ids, labels = set(), set()
        self.assertTrue(any(e.get("type") != "markdown" for e in form["body"]), "needs a non-markdown field")
        for e in form["body"]:
            t, attrs = e.get("type"), e.get("attributes") or {}
            self.assertIn(t, ("markdown", "textarea", "input", "dropdown", "checkboxes"))
            self.assertTrue(set(e) <= {"type", "id", "attributes", "validations"}, e)
            if t == "markdown":
                self.assertIsInstance(attrs.get("value"), str)
                self.assertNotIn("id", e)
                continue
            self.assertTrue(attrs.get("label"), e)
            self.assertNotIn(attrs["label"], labels)
            labels.add(attrs["label"])
            if "id" in e:
                self.assertRegex(e["id"], r"^[A-Za-z0-9_-]+$")
                self.assertNotIn(e["id"], ids)
                ids.add(e["id"])
            if "render" in attrs:
                self.assertEqual(t, "textarea")
            if t in ("dropdown", "checkboxes"):
                self.assertTrue(attrs.get("options"))
            if "validations" in e:
                self.assertIsInstance(e["validations"].get("required"), bool)

    def test_config(self):
        cfg = load_yaml(os.path.join(self.DIR, "config.yml"))
        if cfg is None:
            self.skipTest("no YAML parser")
        self.assertIsInstance(cfg.get("blank_issues_enabled"), bool)
        for link in cfg.get("contact_links", []):
            self.assertEqual(set(link), {"name", "url", "about"})


if __name__ == "__main__":
    unittest.main()
