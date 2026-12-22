#if os(macOS)
import Foundation
import XCTest
@testable import CouchKit

final class CouchKitHarnessCLITests: XCTestCase {
    private struct ProcessResult {
        let status: Int32
        let stdout: String
        let stderr: String
    }

    private struct CheckTSReport: Decodable {
        let file: String
        let ok: Bool
        let error: String?
    }

    private struct ProbeReport: Decodable {
        let name: String
        let warmupFrames: Int
        let measuredFrames: Int
        let avgMs: Double
        let avgTickMs: Double
        let avgRasterMs: Double?
        let avgPresentMs: Double
        let avgSurfaceWaitMs: Double?
        let surfaceWaitCount: Int?
        let surfaceFallbackCount: Int?
        let maxMs: Double
        let budgetAvgMs: Double?
        let budgetMaxMs: Double?
        let passed: Bool
        let frameHash: String
        let snapshotPath: String?
        let error: String?
    }

    private struct HarnessReport: Decodable {
        let bundle: String
        let shim: String
        let passed: Bool
        let exceptions: [String]
        let layoutErrors: [String]?
        let probes: [ProbeReport]
    }

    private var tempDirs: [URL] = []

    override func tearDownWithError() throws {
        for dir in tempDirs {
            try? FileManager.default.removeItem(at: dir)
        }
        tempDirs.removeAll()
    }

    private func makeTempDir(_ label: String = #function) throws -> URL {
        let sanitized = label.replacingOccurrences(of: "[^A-Za-z0-9_-]", with: "_", options: .regularExpression)
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("ck-harness-tests-\(sanitized)-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        tempDirs.append(dir)
        return dir
    }

    private func productsDirectory() -> URL {
        #if os(macOS)
        for bundle in Bundle.allBundles where bundle.bundlePath.hasSuffix(".xctest") {
            return bundle.bundleURL.deletingLastPathComponent()
        }
        #endif
        return Bundle(for: Self.self).bundleURL.deletingLastPathComponent()
    }

    private func harnessBinaryURL() throws -> URL {
        let url = productsDirectory().appendingPathComponent("couchkit-harness")
        XCTAssertTrue(
            FileManager.default.isExecutableFile(atPath: url.path),
            "Expected built couchkit-harness binary at \(url.path)"
        )
        return url
    }

    private func repoRootURL() -> URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
    }

    private func runProcess(
        executableURL: URL,
        arguments: [String],
        environment: [String: String]? = nil,
        currentDirectoryURL: URL? = nil
    ) throws -> ProcessResult {
        let proc = Process()
        proc.executableURL = executableURL
        proc.arguments = arguments
        if let env = environment {
            proc.environment = env
        }
        if let cwd = currentDirectoryURL {
            proc.currentDirectoryURL = cwd
        }
        let outPipe = Pipe()
        let errPipe = Pipe()
        proc.standardOutput = outPipe
        proc.standardError = errPipe
        try proc.run()

        // Drain stdout and stderr concurrently to avoid pipe buffer deadlocks.
        var outData = Data()
        var errData = Data()
        let group = DispatchGroup()
        group.enter()
        DispatchQueue.global(qos: .userInitiated).async {
            outData = outPipe.fileHandleForReading.readDataToEndOfFile()
            group.leave()
        }
        group.enter()
        DispatchQueue.global(qos: .userInitiated).async {
            errData = errPipe.fileHandleForReading.readDataToEndOfFile()
            group.leave()
        }
        proc.waitUntilExit()
        group.wait()

        return ProcessResult(
            status: proc.terminationStatus,
            stdout: String(decoding: outData, as: UTF8.self),
            stderr: String(decoding: errData, as: UTF8.self)
        )
    }

    private func runHarness(_ arguments: [String]) throws -> ProcessResult {
        try runProcess(executableURL: harnessBinaryURL(), arguments: arguments)
    }

    private func minimalDrawingTS(busyWaitMs: Double = 0, extraBody: String = "") -> String {
        """
        interface FrameState {
          tick: number;
        }
        const canvas = document.getElementById('game')!;
        const ctx = canvas.getContext('2d')!;
        const state: FrameState = { tick: 0 };
        \(extraBody)
        function loop(): void {
          state.tick += 1;
          \(busyWaitMs > 0 ? "const until = performance.now() + \(busyWaitMs); while (performance.now() < until) {}" : "")
          ctx.fillStyle = '#1d4ed8';
          ctx.fillRect(40, 40, 240, 140);
          requestAnimationFrame(loop);
        }
        requestAnimationFrame(loop);
        """
    }

    func testHelpAndUnknownFlagAndMissingBundleExitCodes() throws {
        let help = try runHarness(["--help"])
        XCTAssertEqual(help.status, 0)
        XCTAssertTrue(help.stderr.contains("couchkit-harness --bundle"))
        XCTAssertTrue(help.stderr.contains("--print-types"))

        let shortHelp = try runHarness(["-h"])
        XCTAssertEqual(shortHelp.status, 0)

        let unknown = try runHarness(["--definitely-unknown-flag"])
        XCTAssertEqual(unknown.status, 2)
        XCTAssertTrue(unknown.stderr.contains("unknown option"))

        let missing = try runHarness(["--bundle", "/nonexistent/couchkit-missing-game.ts"])
        XCTAssertEqual(missing.status, 2)
        XCTAssertTrue(missing.stderr.contains("bundle not found"))
    }

    func testPrintTypesTVPhoneAndInvalidTarget() throws {
        let expectedTV = try XCTUnwrap(CouchKitResources.loadBundledTypes())
        let expectedPhone = try XCTUnwrap(CouchKitResources.loadBundledPhoneTypes())

        let defaultTypes = try runHarness(["--print-types"])
        XCTAssertEqual(defaultTypes.status, 0)
        XCTAssertEqual(defaultTypes.stdout, expectedTV)

        let tvTypes = try runHarness(["--print-types", "tv"])
        XCTAssertEqual(tvTypes.status, 0)
        XCTAssertEqual(tvTypes.stdout, expectedTV)

        let phoneTypes = try runHarness(["--print-types", "phone"])
        XCTAssertEqual(phoneTypes.status, 0)
        XCTAssertEqual(phoneTypes.stdout, expectedPhone)

        let invalid = try runHarness(["--print-types", "gamepad-bogus"])
        XCTAssertEqual(invalid.status, 2)
        XCTAssertTrue(invalid.stderr.contains("unknown --print-types target"))
    }

    func testCheckTSValidInvalidAndMissingWithJSON() throws {
        let dir = try makeTempDir()
        let validURL = dir.appendingPathComponent("valid.ts")
        let invalidURL = dir.appendingPathComponent("invalid.ts")
        try "const score: number = 42;\nfunction double(n: number): number { return n * 2; }\n".write(
            to: validURL, atomically: true, encoding: .utf8
        )
        try "enum Color { Red = 1, Blue = 2 }\nconst c: Color = Color.Red;\n".write(
            to: invalidURL, atomically: true, encoding: .utf8
        )

        let okPlain = try runHarness(["--check-ts", validURL.path])
        XCTAssertEqual(okPlain.status, 0)
        XCTAssertTrue(okPlain.stdout.contains("check-ts"))

        let okJSON = try runHarness(["--check-ts", validURL.path, "--json"])
        XCTAssertEqual(okJSON.status, 0)
        let okReport = try JSONDecoder().decode(CheckTSReport.self, from: Data(okJSON.stdout.utf8))
        XCTAssertTrue(okReport.ok)
        XCTAssertNil(okReport.error)

        let failPlain = try runHarness(["--check-ts", invalidURL.path])
        XCTAssertEqual(failPlain.status, 1)
        XCTAssertFalse(failPlain.stderr.isEmpty)

        let failJSON = try runHarness(["--check-ts", invalidURL.path, "--json"])
        XCTAssertEqual(failJSON.status, 1)
        let failReport = try JSONDecoder().decode(CheckTSReport.self, from: Data(failJSON.stdout.utf8))
        XCTAssertFalse(failReport.ok)
        XCTAssertNotNil(failReport.error)

        let missingJSON = try runHarness(["--check-ts", dir.appendingPathComponent("missing.ts").path, "--json"])
        XCTAssertEqual(missingJSON.status, 2)
        let missingReport = try JSONDecoder().decode(CheckTSReport.self, from: Data(missingJSON.stdout.utf8))
        XCTAssertFalse(missingReport.ok)
        XCTAssertTrue(missingReport.error?.contains("file not found") == true)
    }

    func testStripTSStdoutOutFileAndErrorExitCode() throws {
        let dir = try makeTempDir()
        let validURL = dir.appendingPathComponent("valid.ts")
        let invalidURL = dir.appendingPathComponent("invalid.ts")
        let outURL = dir.appendingPathComponent("nested/stripped.js")
        try "type Pair = { a: number; b: number };\nconst p: Pair = { a: 1, b: 2 };\n".write(
            to: validURL, atomically: true, encoding: .utf8
        )
        try "namespace Foo { export const x = 1; }\n".write(
            to: invalidURL, atomically: true, encoding: .utf8
        )

        let toStdout = try runHarness(["--strip-ts", validURL.path])
        XCTAssertEqual(toStdout.status, 0)
        XCTAssertTrue(toStdout.stdout.contains("const p"))
        XCTAssertFalse(toStdout.stdout.contains("type Pair"))

        let toFile = try runHarness(["--strip-ts", validURL.path, "--out", outURL.path])
        XCTAssertEqual(toFile.status, 0)
        let written = try String(contentsOf: outURL, encoding: .utf8)
        XCTAssertEqual(written, toStdout.stdout)

        let failed = try runHarness(["--strip-ts", invalidURL.path])
        XCTAssertEqual(failed.status, 1)
    }

    func testJSONSchemaIncludesAvgTickAndPresentMsAndSnapshot() throws {
        let dir = try makeTempDir()
        let gameURL = dir.appendingPathComponent("game.ts")
        let outDir = dir.appendingPathComponent("snaps")
        try minimalDrawingTS().write(to: gameURL, atomically: true, encoding: .utf8)

        let res = try runHarness([
            "--bundle", gameURL.path,
            "--out-dir", outDir.path,
            "--frames", "2",
            "--measure", "5",
            "--budget-avg", "500",
            "--budget-max", "500",
            "--json",
        ])
        XCTAssertEqual(res.status, 0, "stderr: \(res.stderr)")

        let rawJSON = try XCTUnwrap(
            JSONSerialization.jsonObject(with: Data(res.stdout.utf8)) as? [String: Any]
        )
        let rawProbes = try XCTUnwrap(rawJSON["probes"] as? [[String: Any]])
        XCTAssertEqual(rawProbes.count, 1)
        XCTAssertNotNil(rawProbes[0]["avgTickMs"], "JSON probe must include avgTickMs")
        XCTAssertNotNil(rawProbes[0]["avgPresentMs"], "JSON probe must include avgPresentMs")

        let report = try JSONDecoder().decode(HarnessReport.self, from: Data(res.stdout.utf8))
        XCTAssertTrue(report.passed)
        XCTAssertTrue(report.exceptions.isEmpty)
        XCTAssertEqual(report.probes.count, 1)
        let probe = report.probes[0]
        XCTAssertEqual(probe.name, "default")
        XCTAssertEqual(probe.warmupFrames, 2)
        XCTAssertEqual(probe.measuredFrames, 5)
        XCTAssertGreaterThanOrEqual(probe.avgMs, 0)
        XCTAssertGreaterThanOrEqual(probe.avgTickMs, 0)
        XCTAssertGreaterThanOrEqual(probe.avgPresentMs, 0)
        XCTAssertGreaterThanOrEqual(probe.maxMs, 0)
        XCTAssertEqual(probe.frameHash.count, 16)
        let snapPath = try XCTUnwrap(probe.snapshotPath)
        XCTAssertTrue(FileManager.default.fileExists(atPath: snapPath))
        let pngData = try Data(contentsOf: URL(fileURLWithPath: snapPath))
        XCTAssertTrue(pngData.starts(with: [0x89, 0x50, 0x4E, 0x47]), "Snapshot should be a valid PNG")
    }

    func testBudgetAndRuntimeAndBlankExitCodes() throws {
        let dir = try makeTempDir()

        // Budget avg failure -> exit 11
        let slowURL = dir.appendingPathComponent("slow.ts")
        try minimalDrawingTS(busyWaitMs: 0, extraBody: """
            function spin(): void {
              let x = 0;
              for (let i = 0; i < 40000; i++) x += Math.sin(i);
              (globalThis as any).__sink = x;
            }
            """)
            .replacingOccurrences(of: "state.tick += 1;", with: "state.tick += 1; spin();")
            .write(to: slowURL, atomically: true, encoding: .utf8)

        let avgFail = try runHarness([
            "--bundle", slowURL.path,
            "--frames", "1",
            "--measure", "3",
            "--budget-avg", "0.0001",
            "--json",
        ])
        XCTAssertEqual(avgFail.status, 11, "Expected exit 11 on avg budget failure, got \(avgFail.status): \(avgFail.stdout)")
        let avgReport = try JSONDecoder().decode(HarnessReport.self, from: Data(avgFail.stdout.utf8))
        XCTAssertFalse(avgReport.passed)
        XCTAssertTrue(avgReport.probes.first?.error?.contains("Avg frame time") == true)

        // Budget max failure (no avg budget) -> exit 12
        let maxFail = try runHarness([
            "--bundle", slowURL.path,
            "--frames", "1",
            "--measure", "3",
            "--budget-max", "0.0001",
            "--json",
        ])
        XCTAssertEqual(maxFail.status, 12, "Expected exit 12 on max budget failure, got \(maxFail.status): \(maxFail.stdout)")
        let maxReport = try JSONDecoder().decode(HarnessReport.self, from: Data(maxFail.stdout.utf8))
        XCTAssertFalse(maxReport.passed)
        XCTAssertTrue(maxReport.probes.first?.error?.contains("Max frame time") == true)

        // Blank frame failure -> exit 10
        let blankURL = dir.appendingPathComponent("blank.ts")
        try "requestAnimationFrame(function loop() { requestAnimationFrame(loop); });\n".write(
            to: blankURL, atomically: true, encoding: .utf8
        )
        let blankFail = try runHarness(["--bundle", blankURL.path, "--frames", "1", "--measure", "2", "--json"])
        XCTAssertEqual(blankFail.status, 10)

        // Non-erasable TS syntax failure on --bundle -> exit 1
        let badTSURL = dir.appendingPathComponent("bad.ts")
        try "enum Bad { A }\n".write(to: badTSURL, atomically: true, encoding: .utf8)
        let badTS = try runHarness(["--bundle", badTSURL.path, "--json"])
        XCTAssertEqual(badTS.status, 1)
        let badTSReport = try JSONDecoder().decode(HarnessReport.self, from: Data(badTS.stdout.utf8))
        XCTAssertFalse(badTSReport.passed)
        XCTAssertFalse(badTSReport.exceptions.isEmpty)
    }

    func testMusicUnloadAndGuardedOccupantBridgeStubs() throws {
        let dir = try makeTempDir()
        let gameURL = dir.appendingPathComponent("bridge.ts")
        let probesURL = dir.appendingPathComponent("probes.json")

        let gameSrc = minimalDrawingTS(extraBody: """
            const g: any = globalThis;
            const bridgeChecks = {
              musicPlayDefined: typeof g.__CK_AUDIO_MUSIC_PLAY === 'function',
              musicStopDefined: typeof g.__CK_AUDIO_MUSIC_STOP === 'function',
              oldMusicPlayAbsent: typeof g.__CK_AUDIO_PLAY_MUSIC === 'undefined',
              oldMusicStopAbsent: typeof g.__CK_AUDIO_STOP_MUSIC === 'undefined',
              audioUnloadDefined: typeof g.__CK_AUDIO_UNLOAD === 'function',
              audioUnloadAllDefined: typeof g.__CK_AUDIO_UNLOAD_ALL === 'function',
              voiceToneDefined: typeof g.__CK_AUDIO_VOICE_TONE === 'function',
              voiceNoiseDefined: typeof g.__CK_AUDIO_VOICE_NOISE === 'function',
              audioTimeDefined: typeof g.__CK_AUDIO_TIME === 'function',
              audioEpochDefined: typeof g.__CK_AUDIO_EPOCH === 'function',
              cancelVoicesDefined: typeof g.__CK_AUDIO_CANCEL_VOICES === 'function',
              audioTimeValue: CouchKit.audioTime(),
              audioEpochValue: CouchKit.audioEpoch(),
              padSendToDefined: typeof g.__CK_PAD_SEND_TO === 'function',
              padOccupantDefined: typeof g.__CK_PAD_OCCUPANT === 'function',
            };
            CouchKit.playMusic('jazz', 0.4);
            CouchKit.stopMusic();
            CouchKit.playTone(440, 120, 0, 0.2, 0, { at: 0, attack: 6, release: 35, decay: 2, bus: 'music' });
            CouchKit.playNoise(80, 0.1, 1200, { at: 0, attack: 10, bus: 'sfx' });
            CouchKit.cancelVoices('music');
            CouchKit.cancelVoices();
            g.__CK_AUDIO_UNLOAD(['click', 'deal']);
            g.__CK_AUDIO_UNLOAD_ALL();

            const occ0 = CouchKit.padOccupant(0);
            const occ1Before = CouchKit.padOccupant(1);
            const occNeg = CouchKit.padOccupant(-1);
            const send0Good = CouchKit.sendToPad(0, { hand: ['AS'] }, { occupant: occ0 });
            const send0Wrong = CouchKit.sendToPad(0, { hand: ['AS'] }, { occupant: occ0 + 99 });
            const send0Zero = CouchKit.sendToPad(0, { hand: ['AS'] }, { occupant: 0 });
            const send1Disconnected = CouchKit.sendToPad(1, { hand: ['KH'] }, { occupant: 1 });

            CouchKitHarness.setPadButton(1, 0, 1);
            const occ1After = CouchKit.padOccupant(1);
            const send1Good = CouchKit.sendToPad(1, { hand: ['KH'] }, { occupant: occ1After });
            const send1Stale = CouchKit.sendToPad(1, { hand: ['KH'] }, { occupant: occ0 });

            g.__bridgeReport = {
              ...bridgeChecks,
              occ0,
              occ1Before,
              occNeg,
              send0Good,
              send0Wrong,
              send0Zero,
              send1Disconnected,
              occ1After,
              send1Good,
              send1Stale,
            };
            """)
        try gameSrc.write(to: gameURL, atomically: true, encoding: .utf8)

        let probesJSON = """
        [
          {
            "name": "bridge-stubs",
            "warmup": 1,
            "measure": 2,
            "assert": "const r = globalThis.__bridgeReport; r.musicPlayDefined && r.musicStopDefined && r.oldMusicPlayAbsent && r.oldMusicStopAbsent && r.audioUnloadDefined && r.audioUnloadAllDefined && r.voiceToneDefined && r.voiceNoiseDefined && r.audioTimeDefined && r.audioEpochDefined && r.cancelVoicesDefined && r.audioTimeValue === -1 && r.audioEpochValue === 0 && r.padSendToDefined && r.padOccupantDefined && r.occ0 > 0 && r.occ1Before === 0 && r.occNeg === 0 && r.send0Good === true && r.send0Wrong === false && r.send0Zero === false && r.send1Disconnected === false && r.occ1After > 0 && r.occ1After !== r.occ0 && r.send1Good === true && r.send1Stale === false"
          }
        ]
        """
        try probesJSON.write(to: probesURL, atomically: true, encoding: .utf8)

        let res = try runHarness([
            "--bundle", gameURL.path,
            "--probes", probesURL.path,
            "--json",
        ])
        XCTAssertEqual(res.status, 0, "stderr: \(res.stderr)\nstdout: \(res.stdout)")
        let report = try JSONDecoder().decode(HarnessReport.self, from: Data(res.stdout.utf8))
        XCTAssertTrue(report.passed, "Probe errors: \(report.probes.compactMap(\.error))")
        XCTAssertTrue(report.exceptions.isEmpty)
    }

    func testScriptModeExercisesGuardedSendToPadAndBudget() throws {
        let dir = try makeTempDir()
        let gameURL = dir.appendingPathComponent("game.ts")
        let scriptURL = dir.appendingPathComponent("probe.ts")
        try minimalDrawingTS().write(to: gameURL, atomically: true, encoding: .utf8)

        let probeScript = """
        CouchKitHarness.step(2);
        CouchKitHarness.setPadButton(2, 0, 1);
        const occ: number = CouchKit.padOccupant(2);
        if (occ <= 0) throw new Error('expected positive occupant for connected seat 2');
        if (!CouchKit.sendToPad(2, { secret: 'AS' }, { occupant: occ })) {
          throw new Error('guarded sendToPad should succeed for active occupant');
        }
        if (CouchKit.sendToPad(2, { secret: 'AS' }, { occupant: occ + 1 })) {
          throw new Error('guarded sendToPad must reject mismatched occupant');
        }
        const ok: boolean = CouchKitHarness.budget('script-probe', 3, 500, 500);
        if (!ok) throw new Error('budget probe unexpectedly failed');
        """
        try probeScript.write(to: scriptURL, atomically: true, encoding: .utf8)

        let res = try runHarness([
            "--bundle", gameURL.path,
            "--script", scriptURL.path,
            "--json",
        ])
        XCTAssertEqual(res.status, 0, "stderr: \(res.stderr)\nstdout: \(res.stdout)")
        let report = try JSONDecoder().decode(HarnessReport.self, from: Data(res.stdout.utf8))
        XCTAssertTrue(report.passed)
        XCTAssertTrue(report.exceptions.isEmpty)
        XCTAssertEqual(report.probes.map(\.name), ["script-probe"])
    }

    func testSiriFlagAndPadMetaAndAxisParityInHarness() throws {
        let dir = try makeTempDir()
        let gameURL = dir.appendingPathComponent("siri-game.ts")
        let scriptURL = dir.appendingPathComponent("siri-probe.ts")
        try minimalDrawingTS().write(to: gameURL, atomically: true, encoding: .utf8)

        let probeScript = """
        const p0 = navigator.getGamepads()[0];
        if (!p0 || !p0.connected) throw new Error('expected connected slot 0');
        if (!p0.isMicroGamepad || p0.style !== 'siri' || p0.index !== 0 || p0.remote !== false) {
          throw new Error('expected --siri slot 0 metadata, got ' + JSON.stringify({
            id: p0.id, index: p0.index, remote: p0.remote, isMicroGamepad: p0.isMicroGamepad, style: p0.style
          }));
        }

        // Verify continuous touchpad axes alongside discrete buttons.
        CouchKitHarness.setPadAxis(0, 0, -0.65);
        CouchKitHarness.setPadAxis(0, 1, 0.35);
        CouchKitHarness.setPadButton(0, 15, 1);
        const moved = navigator.getGamepads()[0]!;
        if (Math.abs(moved.axes[0] - (-0.65)) > 1e-6 || Math.abs(moved.axes[1] - 0.35) > 1e-6 || !moved.buttons[15].pressed) {
          throw new Error('expected continuous axes and discrete button pulse on Siri Remote');
        }

        // Verify CouchKit.createLobby default Siri Remote support vs ignoreMicroGamepads opt-out.
        const defaultLobby = CouchKit.createLobby({ title: 'Default', maxPlayers: 4 });
        defaultLobby.open();
        defaultLobby.update();
        if (defaultLobby.state.humanCount !== 1 || !defaultLobby.state.canStart) {
          throw new Error('default lobby must accept Siri Remote');
        }
        const mfiLobby = CouchKit.createLobby({ title: 'MFi Only', maxPlayers: 4, ignoreMicroGamepads: true });
        mfiLobby.open();
        mfiLobby.update();
        if (mfiLobby.state.humanCount !== 0 || mfiLobby.state.canStart) {
          throw new Error('ignoreMicroGamepads lobby must exclude Siri Remote');
        }

        // Verify dynamic setPadMeta switches slot 1 to a DualSense and unblocks MFi lobby.
        CouchKitHarness.setPadMeta(1, { connected: true, index: 4, id: 'DualSense', remote: false, isMicroGamepad: false, style: 'ps' });
        mfiLobby.update();
        if (mfiLobby.state.humanCount !== 1 || mfiLobby.state.seats[0].slot !== 4) {
          throw new Error('MFi lobby must accept DualSense after setPadMeta');
        }
        const ok = CouchKitHarness.budget('siri-parity', 3, 500, 500);
        if (!ok) throw new Error('budget failed');
        """
        try probeScript.write(to: scriptURL, atomically: true, encoding: .utf8)

        let res = try runHarness([
            "--bundle", gameURL.path,
            "--script", scriptURL.path,
            "--siri",
            "--json",
        ])
        XCTAssertEqual(res.status, 0, "stderr: \(res.stderr)\nstdout: \(res.stdout)")
        let report = try JSONDecoder().decode(HarnessReport.self, from: Data(res.stdout.utf8))
        XCTAssertTrue(report.passed, "Probe errors: \(report.probes.compactMap(\.error))")
        XCTAssertTrue(report.exceptions.isEmpty)
        XCTAssertEqual(report.probes.map(\.name), ["siri-parity"])
    }

    func testBundleGameScriptFailsWithoutHarnessInsteadOfShippingTypeScript() throws {
        let dir = try makeTempDir()
        let scriptsDir = dir.appendingPathComponent("scripts", isDirectory: true)
        let outDir = dir.appendingPathComponent("out", isDirectory: true)
        try FileManager.default.createDirectory(at: scriptsDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)

        // Copy bundle-game-script.sh into an isolated root with no built couchkit-harness.
        let script = scriptsDir.appendingPathComponent("bundle-game-script.sh")
        try FileManager.default.copyItem(at: repoRootURL().appendingPathComponent("scripts/bundle-game-script.sh"), to: script)

        let source = dir.appendingPathComponent("game.ts")
        try "const version: number = 2;\n".write(to: source, atomically: true, encoding: .utf8)
        let output = outDir.appendingPathComponent("game.js")
        try "const version = 1; // stale incremental artifact\n".write(to: output, atomically: true, encoding: .utf8)

        let result = try runProcess(
            executableURL: URL(fileURLWithPath: "/bin/bash"),
            arguments: [script.path, source.path, output.path],
            environment: ["PATH": "/usr/bin:/bin"]
        )
        XCTAssertEqual(result.status, 1)
        XCTAssertTrue(result.stderr.hasPrefix("\(source.path):1:1: error: "), result.stderr)
        XCTAssertTrue(result.stderr.contains("CouchKitTypeScriptPlugin"), result.stderr)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: outDir.path), [])
    }

    func testBundleGameScriptRejectsSameSourceAndDestinationWithoutTouchingIt() throws {
        let dir = try makeTempDir()
        let script = repoRootURL().appendingPathComponent("scripts/bundle-game-script.sh")
        let contents = "const version: number = 2;\n"
        let source = dir.appendingPathComponent("game.ts")
        try contents.write(to: source, atomically: true, encoding: .utf8)
        let symlink = dir.appendingPathComponent("symlink.js")
        try FileManager.default.createSymbolicLink(at: symlink, withDestinationURL: source)
        let hardLink = dir.appendingPathComponent("hardlink.js")
        try FileManager.default.linkItem(at: source, to: hardLink)
        try FileManager.default.createDirectory(at: dir.appendingPathComponent("sub"), withIntermediateDirectories: true)

        for destination in [source.path, "\(dir.path)/sub/../game.ts", "game.ts", symlink.path, hardLink.path] {
            let result = try runProcess(
                executableURL: URL(fileURLWithPath: "/bin/bash"),
                arguments: [script.path, source.path, destination],
                environment: ["PATH": "/usr/bin:/bin"],
                currentDirectoryURL: dir
            )
            XCTAssertEqual(result.status, 1, destination)
            XCTAssertTrue(result.stderr.contains("same file"), "\(destination): \(result.stderr)")
            XCTAssertEqual(try String(contentsOf: source, encoding: .utf8), contents, destination)
            XCTAssertTrue(FileManager.default.fileExists(atPath: symlink.path))
            XCTAssertTrue(FileManager.default.fileExists(atPath: hardLink.path))
        }
    }

    func testDeployTemplateInstallsOnlyAppsWithTheGeneratedGameScript() throws {
        /// Runs deploy-tvos.sh with stub `swift`, `xcodebuild` and `xcrun`; the stub build bundles `files`.
        func deploy(_ game: String, bundling files: [String: String]) throws -> (result: ProcessResult, installed: Bool) {
            let dir = try makeTempDir("deploy")
            let bin = dir.appendingPathComponent("bin")
            let fixture = dir.appendingPathComponent("fixture")
            let installed = dir.appendingPathComponent("installed")
            for (path, contents) in files {
                let url = fixture.appendingPathComponent(path)
                try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                try contents.write(to: url, atomically: true, encoding: .utf8)
            }
            try FileManager.default.createDirectory(at: bin, withIntermediateDirectories: true)
            let stubs = [
                "swift": "exit 0",
                "xcodebuild": "app=\"$DERIVED_DATA/Build/Products/Release-appletvos/$SCHEME.app\"; mkdir -p \"$app\" && cp -R \"$FIXTURE/.\" \"$app/\"",
                "xcrun": "touch \"$INSTALLED\"",
            ]
            for (name, body) in stubs {
                let url = bin.appendingPathComponent(name)
                try "#!/bin/bash\n\(body)\n".write(to: url, atomically: true, encoding: .utf8)
                try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
            }
            let result = try runProcess(
                executableURL: URL(fileURLWithPath: "/bin/bash"),
                arguments: [repoRootURL().appendingPathComponent("Templates/DownstreamGame/deploy-tvos.sh").path],
                environment: [
                    "PATH": "\(bin.path):/usr/bin:/bin",
                    "GAME_BUNDLE": game, "PROJECT": "App.xcodeproj", "SCHEME": "App", "DEVICE_ID": "stub",
                    "DERIVED_DATA": dir.appendingPathComponent("dd").path,
                    "FIXTURE": fixture.path, "INSTALLED": installed.path,
                ],
                currentDirectoryURL: dir
            )
            return (result, FileManager.default.fileExists(atPath: installed.path))
        }

        // CouchKit's own resource bundle always ships its shims and declaration files.
        let runtime = ["CouchKit_CouchKit.bundle/couchkit-shim.js": "1", "CouchKit_CouchKit.bundle/couchkit.d.ts": "1"]
        func app(_ files: [String: String]) -> [String: String] { runtime.merging(files) { $1 } }

        for (game, files) in [
            ("src/game.ts", ["game.js": "1"]),
            ("game.mts", ["Scripts/game.js": "1"]),
            ("game.ts", ["MyGame_MyGame.bundle/game.js": "1"]),
            ("dist/game.js", ["game.js": "1"]),
        ] {
            let run = try deploy(game, bundling: app(files))
            XCTAssertEqual(run.result.status, 0, "\(game) \(files): \(run.result.stderr)")
            XCTAssertTrue(run.installed, "\(game) \(files)")
        }
        for (game, files, message) in [
            ("game.ts", [:], "game.js"),
            ("game.ts", ["other.js": "1"], "game.js"),
            ("game.ts", ["game.js": ""], "game.js"),
            ("game.ts", ["game.js": "1", "game.ts": "1"], "EXCLUDED_SOURCE_FILE_NAMES"),
            ("game.mts", ["game.js": "1", "Scripts/game.mts": "1"], "EXCLUDED_SOURCE_FILE_NAMES"),
            ("game.cts", ["game.js": "1", "game.cts": "1"], "EXCLUDED_SOURCE_FILE_NAMES"),
        ] as [(String, [String: String], String)] {
            let run = try deploy(game, bundling: app(files))
            XCTAssertEqual(run.result.status, 1, "\(game) \(files)")
            XCTAssertTrue(run.result.stderr.contains(message), run.result.stderr)
            XCTAssertFalse(run.installed, "\(game) \(files)")
        }
    }

    func testSetFrameRateUpdatesHarnessStepIntervalAcross30And60And0() throws {
        let dir = try makeTempDir()
        let gameURL = dir.appendingPathComponent("fps-game.ts")
        let scriptURL = dir.appendingPathComponent("fps-probe.ts")

        let gameSrc = """
        const canvas = document.getElementById('game')!;
        const ctx = canvas.getContext('2d')!;
        const deltas: number[] = [];
        let prevNow: number | null = null;
        (globalThis as any).__deltas = deltas;

        function loop(now: number): void {
          if (prevNow !== null) {
            deltas.push(now - prevNow);
          }
          prevNow = now;
          ctx.fillStyle = '#0f766e';
          ctx.fillRect(20, 20, 300, 180);
          requestAnimationFrame(loop);
        }
        requestAnimationFrame(loop);
        """
        try gameSrc.write(to: gameURL, atomically: true, encoding: .utf8)

        let probeSrc = """
        const recordedDeltas: number[] = (globalThis as any).__deltas;
        function approx(actual: number, expected: number, label: string): void {
          if (typeof actual !== 'number' || !Number.isFinite(actual) || Math.abs(actual - expected) > 0.05) {
            throw new Error(label + ': expected ~' + expected.toFixed(2) + 'ms, got ' + String(actual));
          }
        }

        if (CouchKit.perf()?.fps !== 60) throw new Error('expected default 60 fps');
        // Default startup rate: 60 fps (~16.67 ms)
        CouchKitHarness.step(2); // frame 1 primes prevNow, frame 2 records first delta
        if (recordedDeltas.length !== 1) throw new Error('expected 1 delta at default 60fps, got ' + recordedDeltas.length);
        approx(recordedDeltas[0], 1000 / 60, 'default 60fps');

        // Switch to 30 fps (~33.33 ms)
        CouchKit.setFrameRate(30);
        CouchKitHarness.step(1);
        approx(recordedDeltas[1], 1000 / 30, 'setFrameRate(30)');
        if (CouchKit.perf()?.fps !== 30) throw new Error('expected perf().fps === 30');

        // Switch to 60 fps (~16.67 ms)
        CouchKit.setFrameRate(60);
        CouchKitHarness.step(1);
        approx(recordedDeltas[2], 1000 / 60, 'setFrameRate(60)');
        if (CouchKit.perf()?.fps !== 60) throw new Error('expected perf().fps === 60');

        // Snap check: 24 snaps to 20 fps (50 ms), requests above 60 cap at 60, and 0 resets (~16.67 ms)
        if (CouchKit.setFrameRate(24) !== 20) throw new Error('expected setFrameRate(24) to return 20');
        CouchKitHarness.step(1);
        if (CouchKit.perf()?.fps !== 20) throw new Error('expected snapped target of 20 fps');
        approx(recordedDeltas[3], 1000 / 20, 'setFrameRate(24) snapped to 20');
        if (CouchKit.setFrameRate(500) !== 60) throw new Error('expected setFrameRate(500) to cap at 60');
        if (CouchKit.setFrameRate(-1) !== null) throw new Error('expected setFrameRate(-1) to be refused');
        if (CouchKit.perf()?.fps !== 60) throw new Error('a refused request must not change the rate');

        // Reset from 30: the next frame must step at 60 again.
        if (CouchKit.setFrameRate(30) !== 30) throw new Error('expected setFrameRate(30) to return 30');
        CouchKitHarness.step(1);
        approx(recordedDeltas[4], 1000 / 30, 'setFrameRate(30) before reset');
        if (CouchKit.setFrameRate(0) !== 60) throw new Error('expected setFrameRate(0) to return 60');
        CouchKitHarness.step(1);
        approx(recordedDeltas[5], 1000 / 60, 'setFrameRate(0) restores 60fps from 30');
        if (CouchKit.perf()?.fps !== 60) throw new Error('expected perf().fps === 60 after setFrameRate(0)');

        // Verify measureProbe / budget also honors active setFrameRate(30)
        CouchKit.setFrameRate(30);
        const beforeBudgetLen = recordedDeltas.length;
        const ok = CouchKitHarness.budget('fps-30-budget', 3, 500, 500);
        if (!ok) throw new Error('budget probe failed');
        if (recordedDeltas.length !== beforeBudgetLen + 3) throw new Error('expected 3 measured deltas');
        for (let i = beforeBudgetLen; i < recordedDeltas.length; i++) {
          approx(recordedDeltas[i], 1000 / 30, 'budget frame at 30fps');
        }
        """
        try probeSrc.write(to: scriptURL, atomically: true, encoding: .utf8)

        let res = try runHarness([
            "--bundle", gameURL.path,
            "--script", scriptURL.path,
            "--json",
        ])
        XCTAssertEqual(res.status, 0, "stderr: \(res.stderr)\nstdout: \(res.stdout)")
        let report = try JSONDecoder().decode(HarnessReport.self, from: Data(res.stdout.utf8))
        XCTAssertTrue(report.passed, "Probe errors: \(report.probes.compactMap(\.error))")
        XCTAssertTrue(report.exceptions.isEmpty)
        XCTAssertEqual(report.probes.map(\.name), ["fps-30-budget"])
    }

    func testPerfAveragesResetOnFirstTickOfEachProbe() throws {
        let dir = try makeTempDir()
        let game = dir.appendingPathComponent("reset.js")
        let probes = dir.appendingPathComponent("probes.json")
        try """
        const g = CouchKit.canvas.getContext('2d');
        g.fillStyle = '#22aa66';
        globalThis.readings = [];
        function loop() {
          const p = CouchKit.perf();
          readings.push([p.avgRasterMs, p.avgSurfaceWaitMs]);
          g.fillRect(0, 0, 1280, 720);
          requestAnimationFrame(loop);
        }
        requestAnimationFrame(loop);
        """.write(to: game, atomically: true, encoding: .utf8)
        try """
        [
          {
            "name": "first", "warmup": 0, "measure": 2,
            "assert": "readings[0][0] === 0 && readings[0][1] === 0 && CouchKit.perf().avgRasterMs > 0"
          },
          {
            "name": "second", "warmup": 0, "measure": 2,
            "assert": "readings[2][0] === 0 && readings[2][1] === 0 && readings[3][0] > 0"
          }
        ]
        """.write(to: probes, atomically: true, encoding: .utf8)
        let result = try runHarness(["--bundle", game.path, "--probes", probes.path, "--iosurface", "--json"])
        XCTAssertEqual(result.status, 0, result.stderr + result.stdout)
        let report = try JSONDecoder().decode(HarnessReport.self, from: Data(result.stdout.utf8))
        XCTAssertTrue(report.passed)
        XCTAssertEqual(report.probes.map(\.name), ["first", "second"])
    }

    func testNestedBudgetIsRejectedAndPreservesOuterPerf() throws {
        let dir = try makeTempDir()
        let game = dir.appendingPathComponent("nested.js")
        let probes = dir.appendingPathComponent("probes.json")
        try """
        const g = CouchKit.canvas.getContext('2d');
        g.fillStyle = '#22aa66';
        globalThis.readings = [];
        function loop() {
          const before = CouchKit.perf().avgRasterMs;
          if (readings.length === 1) {
            globalThis.inner = CouchKitHarness.budget('inner', 1, 0, 0);
          }
          readings.push([before, CouchKit.perf().avgRasterMs]);
          g.fillRect(0, 0, 1280, 720);
          requestAnimationFrame(loop);
        }
        requestAnimationFrame(loop);
        """.write(to: game, atomically: true, encoding: .utf8)
        try """
        [{
          "name": "outer", "warmup": 0, "measure": 3,
          "assert": "inner === false && readings.length === 3 && readings[1][0] > 0 && readings[1][0] === readings[1][1] && readings[2][0] > 0"
        }]
        """.write(to: probes, atomically: true, encoding: .utf8)
        let result = try runHarness(["--bundle", game.path, "--probes", probes.path, "--json"])
        XCTAssertEqual(result.status, 0, result.stderr + result.stdout)
        let report = try JSONDecoder().decode(HarnessReport.self, from: Data(result.stdout.utf8))
        XCTAssertTrue(report.passed)
        XCTAssertEqual(report.probes.map(\.name), ["outer"])
    }

    func testJSONAndPerfExposeRasterAndIOSurfaceTelemetryWithBackwardsCompatibility() throws {
        let dir = try makeTempDir()
        let gameURL = dir.appendingPathComponent("telemetry-game.ts")
        let probesURL = dir.appendingPathComponent("telemetry-probes.json")

        let gameSrc = """
        const canvas = document.getElementById('game')!;
        const ctx = canvas.getContext('2d')!;
        const sprite = document.createElement('canvas');
        sprite.width = 64;
        sprite.height = 64;
        const sctx = sprite.getContext('2d')!;
        sctx.fillStyle = '#38bdf8';
        sctx.fillRect(0, 0, 64, 64);

        let forceUnbalancedSave = false;
        (globalThis as any).__setForceSave = (v: boolean): void => { forceUnbalancedSave = v; };

        function loop(now: number): void {
          if (forceUnbalancedSave) ctx.save();
          ctx.clearRect(0, 0, 1280, 720);
          ctx.fillStyle = '#0f172a';
          ctx.fillRect(0, 0, 1280, 720);
          ctx.beginPath();
          ctx.roundRect(60, 60, 520, 280, 20);
          ctx.arc(900, 360, 140, 0, Math.PI * 2);
          ctx.fillStyle = '#1d4ed8';
          ctx.fill();
          ctx.strokeStyle = '#f8fafc';
          ctx.lineWidth = 4;
          ctx.stroke();
          ctx.font = '700 40px sans-serif';
          ctx.fillStyle = '#ffffff';
          ctx.fillText('Frame ' + Math.floor(now), 96, 140);
          ctx.drawImage(sprite, 96, 180, 96, 96);
          requestAnimationFrame(loop);
        }
        requestAnimationFrame(loop);
        """
        try gameSrc.write(to: gameURL, atomically: true, encoding: .utf8)

        let probesJSON = """
        [
          {
            "name": "clean-surface",
            "warmup": 2,
            "measure": 5,
            "budgetAvg": 500,
            "budgetMax": 500,
            "assert": "(() => { const p = CouchKit.perf(); return !!p && typeof p.avgRasterMs === 'number' && p.avgRasterMs > 0 && typeof p.avgSurfaceWaitMs === 'number' && p.avgSurfaceWaitMs >= 0 && p.surfaceWaitCount === 0 && p.surfaceFallbackCount === 0; })()"
          },
          {
            "name": "fallback-save",
            "eval": "globalThis.__setForceSave(true)",
            "warmup": 0,
            "measure": 3,
            "budgetAvg": 500,
            "budgetMax": 500,
            "assert": "(() => { const p = CouchKit.perf(); return !!p && (p.avgRasterMs ?? 0) > 0 && (p.surfaceFallbackCount ?? 0) === 3; })()"
          }
        ]
        """
        try probesJSON.write(to: probesURL, atomically: true, encoding: .utf8)

        let surfaceRes = try runHarness([
            "--bundle", gameURL.path,
            "--probes", probesURL.path,
            "--iosurface",
            "--json",
        ])
        XCTAssertEqual(surfaceRes.status, 0, "stderr: \(surfaceRes.stderr)\nstdout: \(surfaceRes.stdout)")

        let rawJSON = try XCTUnwrap(
            JSONSerialization.jsonObject(with: Data(surfaceRes.stdout.utf8)) as? [String: Any]
        )
        for rootKey in ["bundle", "shim", "passed", "exceptions", "probes"] {
            XCTAssertNotNil(rawJSON[rootKey], "Missing existing root JSON key \(rootKey)")
        }
        let rawProbes = try XCTUnwrap(rawJSON["probes"] as? [[String: Any]])
        XCTAssertEqual(rawProbes.count, 2)
        for probeKey in [
            "name", "warmupFrames", "measuredFrames", "avgMs", "avgTickMs", "avgPresentMs",
            "maxMs", "budgetAvgMs", "budgetMaxMs", "passed", "frameHash",
            "avgRasterMs", "avgSurfaceWaitMs", "surfaceWaitCount", "surfaceFallbackCount",
        ] {
            XCTAssertNotNil(rawProbes[0][probeKey], "Missing expected probe JSON key \(probeKey)")
        }

        let surfaceReport = try JSONDecoder().decode(HarnessReport.self, from: Data(surfaceRes.stdout.utf8))
        XCTAssertTrue(surfaceReport.passed, "Probe errors: \(surfaceReport.probes.compactMap(\.error))")
        let cleanProbe = surfaceReport.probes[0]
        XCTAssertGreaterThan(try XCTUnwrap(cleanProbe.avgRasterMs), 0)
        XCTAssertGreaterThan(try XCTUnwrap(cleanProbe.avgSurfaceWaitMs), 0)
        XCTAssertEqual(cleanProbe.surfaceWaitCount, 0)
        XCTAssertEqual(cleanProbe.surfaceFallbackCount, 0)

        let fallbackProbe = surfaceReport.probes[1]
        XCTAssertGreaterThan(try XCTUnwrap(fallbackProbe.avgRasterMs), 0)
        XCTAssertEqual(fallbackProbe.surfaceWaitCount, 0)
        XCTAssertEqual(fallbackProbe.surfaceFallbackCount, 3)

        // Default plain-memory run reports real avgRasterMs > 0 and 0 IOSurface metrics.
        let heapRes = try runHarness([
            "--bundle", gameURL.path,
            "--frames", "2",
            "--measure", "4",
            "--json",
        ])
        XCTAssertEqual(heapRes.status, 0, "stderr: \(heapRes.stderr)")
        let heapReport = try JSONDecoder().decode(HarnessReport.self, from: Data(heapRes.stdout.utf8))
        XCTAssertTrue(heapReport.passed)
        let heapProbe = try XCTUnwrap(heapReport.probes.first)
        XCTAssertGreaterThan(try XCTUnwrap(heapProbe.avgRasterMs), 0)
        XCTAssertEqual(heapProbe.avgSurfaceWaitMs, 0)
        XCTAssertEqual(heapProbe.surfaceWaitCount, 0)
        XCTAssertEqual(heapProbe.surfaceFallbackCount, 0)

        // PutImageData-only scene reports avgRasterMs > 0, and a mid-tick perf() call after drawing
        // reflects only completed frames (not inflated by the in-flight frame's raster work).
        let putGameURL = dir.appendingPathComponent("put-imagedata-game.ts")
        try """
        const canvas = document.getElementById('game')!;
        const ctx = canvas.getContext('2d')!;
        const img = ctx.createImageData(256, 256);
        img.data.fill(255);
        let tickIdx = 0;
        const midTickReadings: Array<{ tick: number; before: number; after: number }> = [];
        (globalThis as any).__midTickReadings = midTickReadings;

        function loop(): void {
          tickIdx++;
          const before = CouchKit.perf()?.avgRasterMs ?? -1;
          // Heavy putImageData work inside tick 2 (after 1 completed frame) must not inflate mid-tick avgRasterMs.
          const reps = tickIdx === 2 ? 12 : 1;
          for (let r = 0; r < reps; r++) {
            ctx.putImageData(img, 0, 0);
          }
          const after = CouchKit.perf()?.avgRasterMs ?? -1;
          midTickReadings.push({ tick: tickIdx, before, after });
          requestAnimationFrame(loop);
        }
        requestAnimationFrame(loop);
        """.write(to: putGameURL, atomically: true, encoding: .utf8)

        let putProbesURL = dir.appendingPathComponent("put-probes.json")
        try """
        [
          {
            "name": "put-imagedata-only",
            "warmup": 0,
            "measure": 3,
            "budgetAvg": 500,
            "budgetMax": 500,
            "assert": "(() => { const r = globalThis.__midTickReadings; return r.length === 3 && r[0].before === 0 && r[0].after === 0 && r[1].before > 0 && r[1].after === r[1].before && (CouchKit.perf()?.avgRasterMs ?? 0) > 0; })()"
          }
        ]
        """.write(to: putProbesURL, atomically: true, encoding: .utf8)

        let putRes = try runHarness([
            "--bundle", putGameURL.path,
            "--probes", putProbesURL.path,
            "--json",
        ])
        XCTAssertEqual(putRes.status, 0, "stderr: \(putRes.stderr)\nstdout: \(putRes.stdout)")
        let putReport = try JSONDecoder().decode(HarnessReport.self, from: Data(putRes.stdout.utf8))
        XCTAssertTrue(putReport.passed, "Probe errors: \(putReport.probes.compactMap(\.error))")
        let putProbe = try XCTUnwrap(putReport.probes.first)
        XCTAssertGreaterThan(try XCTUnwrap(putProbe.avgRasterMs), 0)
    }

    func testSecureOnlyWidgetUnderLanFailsHarnessWithClearMessageAndErrorScreenshot() throws {
        let dir = try makeTempDir()
        let gameURL = dir.appendingPathComponent("tilt-lan.ts")
        let outDir = dir.appendingPathComponent("snaps")
        let gameSrc = minimalDrawingTS(extraBody: """
            CouchKit.setPadLayout({
              title: 'Tilt Racer',
              orientation: 'landscape',
              widgets: [
                { type: 'button', zone: 'left', label: 'BRAKE', color: 'red', bit: 6 },
                { type: 'tilt', id: 'steer', zone: 'center', maxAngle: 35, recenterButton: true },
                { type: 'button', zone: 'right', label: 'GAS', color: 'green', bit: 7 },
              ],
            });
            """)
        try gameSrc.write(to: gameURL, atomically: true, encoding: .utf8)

        let res = try runHarness([
            "--bundle", gameURL.path,
            "--out-dir", outDir.path,
            "--frames", "2",
            "--measure", "2",
            "--json",
        ])
        XCTAssertEqual(res.status, 10, "Expected exit 10 when secure-only widget is used under lan; stderr: \(res.stderr)")
        XCTAssertTrue(res.stderr.contains("tilt"), "stderr should name offending widget: \(res.stderr)")
        XCTAssertTrue(res.stderr.contains("secureContext"), "stderr should name missing capability: \(res.stderr)")

        let report = try JSONDecoder().decode(HarnessReport.self, from: Data(res.stdout.utf8))
        XCTAssertFalse(report.passed)
        XCTAssertTrue(report.exceptions.isEmpty)
        let layoutErrors = try XCTUnwrap(report.layoutErrors)
        XCTAssertEqual(layoutErrors.count, 1)
        XCTAssertTrue(layoutErrors[0].contains("tilt"))
        XCTAssertTrue(layoutErrors[0].contains("secureContext"))
        XCTAssertTrue(layoutErrors[0].contains("lan"))
        XCTAssertTrue(layoutErrors[0].contains("CouchKit.configure"))

        let probe = try XCTUnwrap(report.probes.first)
        XCTAssertFalse(probe.passed)
        XCTAssertTrue(probe.error?.contains("secureContext") == true)
        let snapPath = try XCTUnwrap(probe.snapshotPath)
        XCTAssertTrue(FileManager.default.fileExists(atPath: snapPath), "TV developer error screenshot must be saved")
        let pngData = try Data(contentsOf: URL(fileURLWithPath: snapPath))
        XCTAssertTrue(pngData.starts(with: [0x89, 0x50, 0x4E, 0x47]), "Snapshot should be a valid PNG")
    }

    func testSecureTransportAndExplicitFallbackPassHarnessAndInvalidConfigFails() throws {
        let dir = try makeTempDir()

        // 1. Opt-in relay transport (explicit relay.url) passes with tilt
        let relayURL = dir.appendingPathComponent("relay-ok.ts")
        try minimalDrawingTS(extraBody: """
            const cfg = CouchKit.configure({ transport: 'relay', relay: { url: 'https://relay.example.com' } });
            if (!cfg.secureContext || !cfg.relay || !cfg.relay.url.startsWith('https://')) {
              throw new Error('expected explicit https relay config');
            }
            CouchKit.setPadLayout({
              center: { type: 'tilt', id: 'steer' },
            });
            """).write(to: relayURL, atomically: true, encoding: .utf8)
        let relayRes = try runHarness(["--bundle", relayURL.path, "--frames", "1", "--measure", "2", "--json"])
        XCTAssertEqual(relayRes.status, 0, "stderr: \(relayRes.stderr)\nstdout: \(relayRes.stdout)")
        let relayReport = try JSONDecoder().decode(HarnessReport.self, from: Data(relayRes.stdout.utf8))
        XCTAssertTrue(relayReport.passed)
        XCTAssertEqual(relayReport.layoutErrors ?? [], [])

        // 2. Opt-in localTls transport passes with custom secureContext widget
        let tlsURL = dir.appendingPathComponent("tls-ok.ts")
        try minimalDrawingTS(extraBody: """
            const cfg = CouchKit.configure({ transport: 'localTls' });
            if (cfg.transport !== 'localTls' || !cfg.secureContext || cfg.relay !== null) {
              throw new Error('expected localTls resolved config');
            }
            CouchKit.setPadLayout({
              center: { type: 'button', label: 'SWING', action: 'swing', requires: ['secureContext'] },
            });
            """).write(to: tlsURL, atomically: true, encoding: .utf8)
        let tlsRes = try runHarness(["--bundle", tlsURL.path, "--frames", "1", "--measure", "2", "--json"])
        XCTAssertEqual(tlsRes.status, 0, "stderr: \(tlsRes.stderr)\nstdout: \(tlsRes.stdout)")

        // 3. Explicit fallback on LAN passes without requiring a secure transport
        let fallbackURL = dir.appendingPathComponent("lan-fallback-ok.ts")
        try minimalDrawingTS(extraBody: """
            CouchKit.setPadLayout({
              widgets: [
                { type: 'tilt', zone: 'center', fallback: 'drag' },
                { type: 'button', zone: 'right', label: 'SWING', action: 'swing', requires: ['secureContext'], fallback: 'flick' },
              ],
            });
            """).write(to: fallbackURL, atomically: true, encoding: .utf8)
        let fbRes = try runHarness(["--bundle", fallbackURL.path, "--frames", "1", "--measure", "2", "--json"])
        XCTAssertEqual(fbRes.status, 0, "stderr: \(fbRes.stderr)\nstdout: \(fbRes.stdout)")

        // 4. Invalid transport config throws at boundary -> exit 1
        let badCfgURL = dir.appendingPathComponent("bad-config.ts")
        try minimalDrawingTS(extraBody: """
            CouchKit.configure({ transport: 'bogus' as any });
            """).write(to: badCfgURL, atomically: true, encoding: .utf8)
        let badRes = try runHarness(["--bundle", badCfgURL.path, "--frames", "1", "--measure", "1", "--json"])
        XCTAssertEqual(badRes.status, 1)
        let badReport = try JSONDecoder().decode(HarnessReport.self, from: Data(badRes.stdout.utf8))
        XCTAssertFalse(badReport.passed)
        XCTAssertTrue(badReport.exceptions.contains { $0.contains("Unknown pad transport") })
    }

    func testInlineCouchLayoutErrorsStayScopedPerSeatAndRespectGuardedSends() throws {
        let dir = try makeTempDir()

        // Case 1: Broadcast tilt + seat 1 button override must STILL fail (other seats still have tilt)
        let broadcastThenSeatURL = dir.appendingPathComponent("broadcast-then-seat.ts")
        try minimalDrawingTS(extraBody: """
            CouchKit.sendToPad(-1, { couchLayout: { center: { type: 'tilt', id: 'allTilt' } } });
            CouchKit.sendToPad(1, { couchLayout: { center: { type: 'button', label: 'OK', bit: 0 } } });
            """).write(to: broadcastThenSeatURL, atomically: true, encoding: .utf8)
        let r1 = try runHarness(["--bundle", broadcastThenSeatURL.path, "--frames", "1", "--measure", "1", "--json"])
        XCTAssertEqual(r1.status, 10, "Per-seat valid override must not hide broadcast tilt error")

        // Case 2: Seat 1 tilt + seat 2 button must STILL fail (seat 1 still has tilt)
        let seat1ThenSeat2URL = dir.appendingPathComponent("seat1-then-seat2.ts")
        try minimalDrawingTS(extraBody: """
            CouchKit.sendToPad(1, { couchLayout: { center: { type: 'tilt', id: 's1Tilt' } } });
            CouchKit.sendToPad(2, { couchLayout: { center: { type: 'button', label: 'OK', bit: 0 } } });
            """).write(to: seat1ThenSeat2URL, atomically: true, encoding: .utf8)
        let r2 = try runHarness(["--bundle", seat1ThenSeat2URL.path, "--frames", "1", "--measure", "1", "--json"])
        XCTAssertEqual(r2.status, 10, "Seat 2 valid layout must not clear seat 1 tilt error")

        // Case 3: Seat 1 tilt cleared by switching seat 1 to a valid named phase must PASS
        let namedPhaseClearURL = dir.appendingPathComponent("named-phase-clear.ts")
        try minimalDrawingTS(extraBody: """
            CouchKit.setPadLayout({
              initialPhase: 'play',
              phases: {
                play: { center: { type: 'button', label: 'GO', bit: 0 } },
              },
            });
            CouchKit.sendToPad(1, { couchLayout: { center: { type: 'tilt', id: 's1Tilt' } } });
            CouchKit.sendToPad(1, { couchLayout: 'play' });
            """).write(to: namedPhaseClearURL, atomically: true, encoding: .utf8)
        let r3 = try runHarness(["--bundle", namedPhaseClearURL.path, "--frames", "1", "--measure", "1", "--json"])
        XCTAssertEqual(r3.status, 0, "Switching seat 1 back to named phase should clear its inline error; stderr: \(r3.stderr)")

        // Case 4: Guarded sendToPad with stale occupant (returns false) must NOT raise a layout error
        let staleGuardedURL = dir.appendingPathComponent("stale-guarded.ts")
        try minimalDrawingTS(extraBody: """
            const ok = CouchKit.sendToPad(0, { couchLayout: { center: { type: 'tilt' } } }, { occupant: 9999 });
            if (ok !== false) throw new Error('expected stale guarded sendToPad to return false');
            """).write(to: staleGuardedURL, atomically: true, encoding: .utf8)
        let r4 = try runHarness(["--bundle", staleGuardedURL.path, "--frames", "1", "--measure", "1", "--json"])
        XCTAssertEqual(r4.status, 0, "Dropped guarded sendToPad must not trigger a layout error; stderr: \(r4.stderr)")

        // Case 5: Unknown phase name (and Object.prototype keys like 'constructor') MUST NOT clear inline errors
        let unknownPhaseURL = dir.appendingPathComponent("unknown-phase-keeps-error.ts")
        try minimalDrawingTS(extraBody: """
            CouchKit.setPadLayout({
              initialPhase: 'play',
              phases: {
                play: { center: { type: 'button', label: 'GO', bit: 0 } },
              },
            });
            CouchKit.sendToPad(-1, { couchLayout: { center: { type: 'tilt', id: 'allTilt' } } });
            CouchKit.sendToPad(-1, { couchLayout: 'doesNotExist' });
            CouchKit.sendToPad(-1, { couchLayout: 'constructor' });
            """).write(to: unknownPhaseURL, atomically: true, encoding: .utf8)
        let r5 = try runHarness(["--bundle", unknownPhaseURL.path, "--frames", "1", "--measure", "1", "--json"])
        XCTAssertEqual(r5.status, 10, "Unknown phase string must not clear broadcast inline tilt error")

        // Case 6: Per-seat unknown phase string MUST NOT clear seat 1 inline tilt error
        let seatUnknownPhaseURL = dir.appendingPathComponent("seat-unknown-phase.ts")
        try minimalDrawingTS(extraBody: """
            CouchKit.sendToPad(1, { couchLayout: { center: { type: 'tilt', id: 's1Tilt' } } });
            CouchKit.sendToPad(1, { couchLayout: 'nonexistent' });
            """).write(to: seatUnknownPhaseURL, atomically: true, encoding: .utf8)
        let r6 = try runHarness(["--bundle", seatUnknownPhaseURL.path, "--frames", "1", "--measure", "1", "--json"])
        XCTAssertEqual(r6.status, 10, "Unknown phase string without declared phases must not clear seat inline error")
    }

    func testDeveloperOverlaySurvivesPersistentClipClearsCleanlyAndPreservesOpenPath() throws {
        let dir = try makeTempDir()

        // Case 1: Persistent 16x16 clip + static frame (no rAF) still captures the full unclipped overlay PNG
        let clippedURL = dir.appendingPathComponent("clipped.ts")
        let clippedOut = dir.appendingPathComponent("clipped-out")
        try """
        const canvas = document.getElementById('game') as HTMLCanvasElement;
        const ctx = canvas.getContext('2d')!;
        ctx.save();
        ctx.beginPath();
        ctx.rect(0, 0, 16, 16);
        ctx.clip();
        ctx.fillStyle = '#0e1726';
        ctx.fillRect(0, 0, 1280, 720);
        CouchKit.setPadLayout({
          center: { type: 'tilt', id: 'steer', label: 'Steer' },
        });
        """.write(to: clippedURL, atomically: true, encoding: .utf8)

        let clipRes = try runHarness([
            "--bundle", clippedURL.path,
            "--out-dir", clippedOut.path,
            "--frames", "2",
            "--measure", "2",
            "--json",
        ])
        XCTAssertEqual(clipRes.status, 10)
        let clipReport = try JSONDecoder().decode(HarnessReport.self, from: Data(clipRes.stdout.utf8))
        XCTAssertEqual(clipReport.probes.count, 1)
        XCTAssertNotEqual(clipReport.probes[0].frameHash, "0000000000000000")
        XCTAssertFalse(clipReport.probes[0].error?.contains("blank") ?? false, "Overlay should render non-blank even with 16x16 clip")
        let clipSnap = try XCTUnwrap(clipReport.probes[0].snapshotPath)
        XCTAssertTrue(FileManager.default.fileExists(atPath: clipSnap))

        // Case 2: Baseline clean canvas (with open path preserved across setPadLayout) vs restored after invalid layout
        let baselineURL = dir.appendingPathComponent("baseline.ts")
        let restoredURL = dir.appendingPathComponent("restored.ts")
        try """
        const canvas = document.getElementById('game') as HTMLCanvasElement;
        const ctx = canvas.getContext('2d')!;
        ctx.fillStyle = '#102040';
        ctx.fillRect(0, 0, 1280, 720);
        ctx.beginPath();
        ctx.rect(200, 150, 320, 180);
        CouchKit.setPadLayout({ center: { type: 'button', label: 'OK', bit: 0 } });
        ctx.fillStyle = '#38bdf8';
        ctx.fill();
        """.write(to: baselineURL, atomically: true, encoding: .utf8)

        try """
        const canvas = document.getElementById('game') as HTMLCanvasElement;
        const ctx = canvas.getContext('2d')!;
        ctx.fillStyle = '#102040';
        ctx.fillRect(0, 0, 1280, 720);
        ctx.beginPath();
        ctx.rect(200, 150, 320, 180);
        CouchKit.setPadLayout({ center: { type: 'tilt', id: 'steer' } });
        ctx.fillStyle = '#38bdf8';
        ctx.fill();
        let frame = 0;
        function tick(): void {
          frame++;
          if (frame === 1) {
            // Clear invalid layout without repainting the game canvas
            CouchKit.setPadLayout({ center: { type: 'button', label: 'OK', bit: 0 } });
          }
          requestAnimationFrame(tick);
        }
        requestAnimationFrame(tick);
        """.write(to: restoredURL, atomically: true, encoding: .utf8)

        let baseRes = try runHarness(["--bundle", baselineURL.path, "--frames", "2", "--measure", "2", "--json"])
        let restRes = try runHarness(["--bundle", restoredURL.path, "--frames", "2", "--measure", "2", "--json"])
        XCTAssertEqual(baseRes.status, 0, "stderr: \(baseRes.stderr)")
        XCTAssertEqual(restRes.status, 0, "stderr: \(restRes.stderr)")
        let baseReport = try JSONDecoder().decode(HarnessReport.self, from: Data(baseRes.stdout.utf8))
        let restReport = try JSONDecoder().decode(HarnessReport.self, from: Data(restRes.stdout.utf8))
        XCTAssertEqual(
            restReport.probes[0].frameHash,
            baseReport.probes[0].frameHash,
            "Clearing the invalid layout must restore the exact underlying game canvas pixels and preserve the open path"
        )
    }
}
#endif
