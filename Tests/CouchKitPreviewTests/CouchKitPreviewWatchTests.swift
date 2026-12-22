import XCTest
@testable import CouchKit
#if os(macOS)
@testable import CouchKitPreview
#endif

final class CouchKitPreviewWatchTests: XCTestCase {
    private func bundledDeclarations() throws -> String {
        let url = try XCTUnwrap(
            Bundle.module.url(forResource: "couchkit.d", withExtension: "ts"),
            "couchkit.d.ts is not bundled in CouchKit's resource bundle"
        )
        let shimDir = try XCTUnwrap(CouchKitResources.bundledShimURL).deletingLastPathComponent()
        XCTAssertEqual(url.deletingLastPathComponent().standardizedFileURL, shimDir.standardizedFileURL)
        return try String(contentsOf: url, encoding: .utf8)
    }

    /// Top-level member names of the `global.CouchKit = { ... }` literal in the shim.
    private func shimCouchKitMembers() throws -> [String] {
        let shim = try XCTUnwrap(CouchKitResources.loadBundledShim())
        let start = try XCTUnwrap(shim.range(of: "global.CouchKit = {"), "CouchKit namespace not found in shim")
        let end = try XCTUnwrap(shim.range(of: "\n  };", range: start.upperBound..<shim.endIndex))
        let body = String(shim[start.upperBound..<end.lowerBound])
        let regex = try NSRegularExpression(pattern: #"^    (?:(?:get|set)\s+)?([A-Za-z_$][\w$]*)\s*(?:[(:]|,\s*$)"#, options: .anchorsMatchLines)
        let range = NSRange(body.startIndex..., in: body)
        return regex.matches(in: body, range: range).compactMap { m in
            Range(m.range(at: 1), in: body).map { String(body[$0]) }
        }
    }

    private func block(named header: String, in source: String) throws -> String {
        let start = try XCTUnwrap(source.range(of: header + " {"), "\(header) not declared")
        let end = try XCTUnwrap(source.range(of: "\n}", range: start.upperBound..<source.endIndex))
        return String(source[start.upperBound..<end.lowerBound])
    }

    private func declares(_ member: String, in block: String) -> Bool {
        let escaped = NSRegularExpression.escapedPattern(for: member)
        return block.range(of: #"(?m)^\s*(readonly\s+)?"# + escaped + #"\??\s*[(:]"#, options: .regularExpression) != nil
    }

    func testDeclarationsAreBundled() throws {
        let dts = try bundledDeclarations()
        XCTAssertTrue(dts.contains("declare var CouchKit: CouchKitAPI;"))
    }

    func testDeclaresEveryShimCouchKitMember() throws {
        let members = try shimCouchKitMembers()
        XCTAssertGreaterThan(members.count, 20, "Shim parse looks wrong: \(members)")
        for expected in ["canvas", "playTone", "padUrl", "perf", "drawPadBadge", "loadText"] {
            XCTAssertTrue(members.contains(expected), "Shim parse missed \(expected)")
        }

        let api = try block(named: "interface CouchKitAPI", in: try bundledDeclarations())
        let missing = members.filter { !declares($0, in: api) }
        XCTAssertTrue(missing.isEmpty, "couchkit.d.ts is missing CouchKit members: \(missing)")
    }

    func testDeclaresGamepadAndEventAugmentations() throws {
        let dts = try bundledDeclarations()
        XCTAssertTrue(dts.contains("type CouchPadStyle = 'ps' | 'xbox' | 'nintendo' | 'siri' | 'phone';"))
        XCTAssertTrue(dts.contains("type CouchControllerFamily = 'dualsense' | 'dualshock' | 'xbox' | 'switch' | 'siri_remote' | 'keyboard' | 'generic';"))

        let extras = try block(named: "interface CouchGamepadExtras", in: dts)
        for member in ["isMicroGamepad", "style", "family", "remote"] {
            XCTAssertTrue(declares(member, in: extras), "Gamepad extras missing \(member)")
        }
        XCTAssertTrue(dts.contains("interface Gamepad extends CouchGamepadExtras {}"))

        let perf = try block(named: "interface CouchPerfMetrics", in: dts)
        for member in ["fps", "avgTickMs", "maxTickMs", "avgPresentMs", "hitches"] {
            XCTAssertTrue(declares(member, in: perf), "CouchPerfMetrics missing \(member)")
        }

        let profile = try block(named: "interface CouchPadProfile", in: dts)
        for member in ["slot", "name", "emoji", "color", "photo", "avatarImage"] {
            XCTAssertTrue(declares(member, in: profile), "CouchPadProfile missing \(member)")
        }

        let windowEvents = try block(named: "interface WindowEventMap", in: dts)
        XCTAssertTrue(declares("padmessage", in: windowEvents))
    }

    func testDeclaresAlignedPadWidgetTypes() throws {
        let dts = try bundledDeclarations()

        let buzzer = try block(named: "interface CouchPadBuzzerWidget extends CouchPadWidgetBase", in: dts)
        for member in ["type", "label", "sublabel", "color", "bit", "action", "payload", "haptic", "disabled", "holdMs", "lockoutMs"] {
            XCTAssertTrue(declares(member, in: buzzer), "CouchPadBuzzerWidget missing \(member)")
        }

        let joystick = try block(named: "interface CouchPadJoystickWidget extends CouchPadWidgetBase", in: dts)
        XCTAssertTrue(joystick.contains("shoulder?: CouchPadButtonItem;"), "CouchPadJoystickWidget.shoulder should accept CouchPadButtonItem")
        XCTAssertTrue(joystick.contains("0–0.9"), "CouchPadJoystickWidget.deadzone should document 0–0.9 clamp")
        XCTAssertFalse(joystick.contains("0–1"), "CouchPadJoystickWidget.deadzone should not document 0–1")
    }

    #if os(macOS)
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
            .appendingPathComponent("ck-preview-tests-\(sanitized)-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        tempDirs.append(dir)
        return dir
    }

    private func productsDirectory() -> URL {
        for bundle in Bundle.allBundles where bundle.bundlePath.hasSuffix(".xctest") {
            return bundle.bundleURL.deletingLastPathComponent()
        }
        return Bundle(for: Self.self).bundleURL.deletingLastPathComponent()
    }

    private func runPreviewBinary(_ arguments: [String]) throws -> (status: Int32, stdout: String, stderr: String) {
        let bin = productsDirectory().appendingPathComponent("couchkit-preview")
        XCTAssertTrue(
            FileManager.default.isExecutableFile(atPath: bin.path),
            "Expected built couchkit-preview binary at \(bin.path)"
        )
        let proc = Process()
        proc.executableURL = bin
        proc.arguments = arguments
        let outPipe = Pipe()
        let errPipe = Pipe()
        proc.standardOutput = outPipe
        proc.standardError = errPipe
        try proc.run()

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

        return (
            proc.terminationStatus,
            String(decoding: outData, as: UTF8.self),
            String(decoding: errData, as: UTF8.self)
        )
    }

    func testPreviewCLIFlagParsing() {
        XCTAssertTrue(PreviewCLI.usageText.contains("<path-to-game.ts|game.js>"))
        XCTAssertFalse(PreviewCLI.usageText.contains("<path-to-game.js>"))

        XCTAssertEqual(PreviewCLI.parse(["--help"]), .help)
        XCTAssertEqual(PreviewCLI.parse(["-h"]), .help)
        XCTAssertEqual(PreviewCLI.parse(["game.ts", "--help"]), .help)

        XCTAssertEqual(
            PreviewCLI.parse([
                "Examples/CouchPoker/game.ts",
                "--watch",
                "--headless",
                "--frames", "15",
                "--out=/tmp/out.png",
                "--port=8888",
                "--max-seats", "12",
                "--title", "Poker Night",
            ]),
            .run(PreviewCLIOptions(
                scriptPath: "Examples/CouchPoker/game.ts",
                headless: true,
                watch: true,
                frames: 15,
                outPath: "/tmp/out.png",
                port: 8888,
                title: "Poker Night",
                maxSeats: 12
            ))
        )

        // Clamping bounds for --frames and --max-seats
        XCTAssertEqual(
            PreviewCLI.parse(["game.ts", "--frames", "0", "--max-seats", "99", "--siri"]),
            .run(PreviewCLIOptions(
                scriptPath: "game.ts",
                simulateSiriRemote: true,
                frames: 1,
                maxSeats: CouchPadConfig.clampSeats(99)
            ))
        )

        // Unknown flags, missing/invalid values, extra positional args, missing script
        if case let .error(msg) = PreviewCLI.parse(["--unknown-flag"]) {
            XCTAssertTrue(msg.contains("unknown option"))
        } else {
            XCTFail("Expected error for unknown flag")
        }

        if case let .error(msg) = PreviewCLI.parse(["-z"]) {
            XCTAssertTrue(msg.contains("unknown option"))
        } else {
            XCTFail("Expected error for unknown short flag")
        }

        if case let .error(msg) = PreviewCLI.parse(["game.ts", "--port"]) {
            XCTAssertTrue(msg.contains("missing value"))
        } else {
            XCTFail("Expected error for missing --port value")
        }

        if case let .error(msg) = PreviewCLI.parse(["game.ts", "--frames", "not-a-number"]) {
            XCTAssertTrue(msg.contains("invalid integer"))
        } else {
            XCTFail("Expected error for invalid --frames")
        }

        if case let .error(msg) = PreviewCLI.parse(["a.ts", "b.ts"]) {
            XCTAssertTrue(msg.contains("unexpected argument"))
        } else {
            XCTFail("Expected error for extra positional argument")
        }

        if case .error = PreviewCLI.parse([]) {
            // Expected missing script error
        } else {
            XCTFail("Expected error when script path is omitted")
        }
    }

    func testReloadRollbackPreservesContextPadHTMLStorageAndMusic() throws {
        let dir = try makeTempDir()
        let scriptURL = dir.appendingPathComponent("game.ts")

        let v1 = """
        const ver: number = 1;
        (globalThis as any).__ver = ver;
        localStorage.setItem('checkpoint', 'v1');
        CouchKit.setPadHTML('<div id="pad">V1-LIVE-PAD</div>');
        const ctx = document.getElementById('game')!.getContext('2d')!;
        requestAnimationFrame(function loop() {
          ctx.fillStyle = '#0f766e';
          ctx.fillRect(0, 0, 1280, 720);
          requestAnimationFrame(loop);
        });
        """
        try v1.write(to: scriptURL, atomically: true, encoding: .utf8)

        var stopMusicCount = 0
        var padHTMLAtStopMusic: String? = nil
        // Weak: the host owns this closure, so a strong reference would leak both (leaks --atExit gate).
        weak var hostRef: PreviewHost?

        let host = try PreviewHost(
            scriptPath: scriptURL.path,
            title: "Rollback Test",
            port: 0,
            maxSeats: 4,
            headless: true,
            onStopMusic: {
                stopMusicCount += 1
                if let data = hostRef?.remoteServer.currentPadHTML() {
                    padHTMLAtStopMusic = String(decoding: data, as: UTF8.self)
                }
            }
        )
        hostRef = host

        XCTAssertEqual(stopMusicCount, 0)
        XCTAssertEqual(host.jsCtx.objectForKeyedSubscript("__ver")?.toInt32(), 1)
        XCTAssertEqual(host.jsCtx.evaluateScript("localStorage.getItem('checkpoint')")?.toString(), "v1")
        XCTAssertEqual(String(decoding: host.remoteServer.currentPadHTML(), as: UTF8.self), "<div id=\"pad\">V1-LIVE-PAD</div>")

        // Broken reload 1: mutates pad HTML, pad layout, and storage before throwing at runtime.
        let brokenRuntime = """
        CouchKit.setPadHTML('<div id="pad">BROKEN-V2-PAD</div>');
        CouchKit.setPadLayout({ title: 'Broken V2 Layout', controls: [] });
        localStorage.setItem('checkpoint', 'corrupted-v2');
        throw new Error('broken reload runtime');
        """
        try brokenRuntime.write(to: scriptURL, atomically: true, encoding: .utf8)
        XCTAssertFalse(host.reload(), "Reload must fail when staged script throws")

        // Previous game, live phone pad HTML, storage, and music must remain completely untouched.
        XCTAssertEqual(stopMusicCount, 0, "stopMusic must not be called when reload fails")
        XCTAssertEqual(host.jsCtx.objectForKeyedSubscript("__ver")?.toInt32(), 1)
        XCTAssertEqual(host.jsCtx.evaluateScript("localStorage.getItem('checkpoint')")?.toString(), "v1")
        XCTAssertEqual(String(decoding: host.remoteServer.currentPadHTML(), as: UTF8.self), "<div id=\"pad\">V1-LIVE-PAD</div>")

        // Broken reload 2: non-erasable TypeScript syntax error.
        try "enum Disallowed { A = 1 }\n".write(to: scriptURL, atomically: true, encoding: .utf8)
        XCTAssertFalse(host.reload(), "Reload must fail on non-erasable TS")
        XCTAssertEqual(stopMusicCount, 0)
        XCTAssertEqual(host.jsCtx.objectForKeyedSubscript("__ver")?.toInt32(), 1)
        XCTAssertEqual(String(decoding: host.remoteServer.currentPadHTML(), as: UTF8.self), "<div id=\"pad\">V1-LIVE-PAD</div>")

        // Valid reload 3: switches to declarative pad layout and updates state.
        let v3 = """
        const ver: number = 3;
        (globalThis as any).__ver = ver;
        localStorage.setItem('checkpoint', 'v3');
        CouchKit.setPadLayout({ title: 'V3-CLEAN-LAYOUT', controls: [] });
        """
        try v3.write(to: scriptURL, atomically: true, encoding: .utf8)
        XCTAssertTrue(host.reload(), "Reload must succeed when staged script evaluates cleanly")

        XCTAssertEqual(stopMusicCount, 1, "stopMusic must be called once when clean reload commits")
        XCTAssertEqual(padHTMLAtStopMusic, "<div id=\"pad\">V1-LIVE-PAD</div>", "Old pad HTML must not be replaced before stopMusic/commit")
        XCTAssertEqual(host.jsCtx.objectForKeyedSubscript("__ver")?.toInt32(), 3)
        XCTAssertEqual(host.jsCtx.evaluateScript("localStorage.getItem('checkpoint')")?.toString(), "v3")
        let updatedPadHTML = String(decoding: host.remoteServer.currentPadHTML(), as: UTF8.self)
        XCTAssertTrue(updatedPadHTML.contains("V3-CLEAN-LAYOUT"), "Expected committed layout in pad HTML: \(updatedPadHTML)")
    }

    func testScriptWatcherFiresOnInPlaceWriteAndAtomicRename() throws {
        let dir = try makeTempDir()
        let scriptURL = dir.appendingPathComponent("watched.ts")
        try "const n: number = 1;\n".write(to: scriptURL, atomically: true, encoding: .utf8)

        let inPlaceExp = expectation(description: "Watcher fires on in-place write")
        let atomicExp = expectation(description: "Watcher fires on atomic rename")
        var sawInPlace = false
        var sawAtomic = false

        let watcher = ScriptWatcher(
            path: scriptURL.path,
            debounce: .milliseconds(40),
            pollInterval: .milliseconds(80)
        ) {
            let contents = (try? String(contentsOf: scriptURL, encoding: .utf8)) ?? ""
            if !sawInPlace && contents.contains("= 2;") {
                sawInPlace = true
                inPlaceExp.fulfill()
            } else if sawInPlace && !sawAtomic && contents.contains("= 3;") {
                sawAtomic = true
                atomicExp.fulfill()
            }
        }
        watcher.start()
        defer { watcher.stop() }

        // In-place write
        let handle = try FileHandle(forWritingTo: scriptURL)
        try handle.truncate(atOffset: 0)
        try handle.write(contentsOf: Data("const n: number = 2;\n".utf8))
        try handle.close()
        wait(for: [inPlaceExp], timeout: 3.0)

        // Atomic write (replaces inode like Vim/VS Code/Xcode)
        try "const n: number = 3; // longer atomic update\n".write(
            to: scriptURL, atomically: true, encoding: .utf8
        )
        wait(for: [atomicExp], timeout: 3.0)
    }

    func testPreviewBinaryHelpUnknownFlagAndHeadlessTS() throws {
        let help = try runPreviewBinary(["--help"])
        XCTAssertEqual(help.status, 0)
        XCTAssertTrue(help.stdout.contains("<path-to-game.ts|game.js>"))
        XCTAssertTrue(help.stdout.contains("--watch"))

        let shortHelp = try runPreviewBinary(["-h"])
        XCTAssertEqual(shortHelp.status, 0)

        let unknown = try runPreviewBinary(["--definitely-unknown"])
        XCTAssertEqual(unknown.status, 1)
        XCTAssertTrue(unknown.stderr.contains("unknown option"))
        XCTAssertTrue(unknown.stderr.contains("<path-to-game.ts|game.js>"))

        let missing = try runPreviewBinary([])
        XCTAssertEqual(missing.status, 1)
        XCTAssertTrue(missing.stderr.contains("<path-to-game.ts|game.js>"))

        let dir = try makeTempDir()
        let gameURL = dir.appendingPathComponent("game.ts")
        let outPNG = dir.appendingPathComponent("preview.png")
        try """
        const color: string = '#2563eb';
        const ctx = document.getElementById('game')!.getContext('2d')!;
        requestAnimationFrame(function loop() {
          ctx.fillStyle = color;
          ctx.fillRect(0, 0, 1280, 720);
          requestAnimationFrame(loop);
        });
        """.write(to: gameURL, atomically: true, encoding: .utf8)

        let headlessRun = try runPreviewBinary([
            gameURL.path,
            "--headless",
            "--frames", "3",
            "--out", outPNG.path,
        ])
        XCTAssertEqual(headlessRun.status, 0, "stderr: \(headlessRun.stderr)")
        XCTAssertTrue(FileManager.default.fileExists(atPath: outPNG.path))
        let pngData = try Data(contentsOf: outPNG)
        XCTAssertTrue(pngData.starts(with: [0x89, 0x50, 0x4E, 0x47]))
    }

    func testPreviewBinaryPrintsConsoleOutputToStdout() throws {
        let gameURL = try makeTempDir().appendingPathComponent("game.ts")
        try """
        const hero: { x: number; self?: unknown } = { x: 4 };
        hero.self = hero;
        console.log('hero', hero);
        console.error('bad');
        setTimeout(() => console.info('later'), 50);
        """.write(to: gameURL, atomically: true, encoding: .utf8)

        let run = try runPreviewBinary([gameURL.path, "--headless", "--frames", "10"])
        XCTAssertEqual(run.status, 0, run.stderr)
        XCTAssertTrue(run.stdout.contains(#"[JS] hero {"x":4,"self":"[Circular]"}"# + "\n"), run.stdout)
        XCTAssertTrue(run.stdout.contains("[JS] ERROR: bad\n"), run.stdout)
        XCTAssertTrue(run.stdout.contains("[JS] later\n"), run.stdout)
    }

    func testPreviewShowsFrameLoopExceptionOnScreenUntilReload() throws {
        let gameURL = try makeTempDir().appendingPathComponent("game.ts")
        try "requestAnimationFrame(() => {\n  throw new Error('frame');\n});\n".write(to: gameURL, atomically: true, encoding: .utf8)
        let host = try PreviewHost(scriptPath: gameURL.path, title: "Errors", port: 0, maxSeats: 4, headless: true)
        XCTAssertFalse(host.canvasEngine.hasDevOverlay)
        _ = host.tick(nowMs: 0)
        XCTAssertTrue(host.canvasEngine.hasDevOverlay)

        try "console.log('fixed');\n".write(to: gameURL, atomically: true, encoding: .utf8)
        XCTAssertTrue(host.reload())
        _ = host.tick(nowMs: 16)
        XCTAssertFalse(host.canvasEngine.hasDevOverlay)
    }

    func testPreviewHostSiriModeExposesMetadataMenuExitAndSiriButtonSubset() throws {
        let dir = try makeTempDir()
        let scriptURL = dir.appendingPathComponent("siri.ts")
        try """
        CouchKit.setMenuExitsApp(true);
        const ctx = document.getElementById('game')!.getContext('2d')!;
        requestAnimationFrame(function loop() {
          const gp = navigator.getGamepads()[0];
          const gp2 = navigator.getGamepads()[0];
          (globalThis as any).__snap = gp ? {
            id: gp.id,
            index: gp.index,
            remote: gp.remote,
            isMicroGamepad: gp.isMicroGamepad,
            style: gp.style,
            a: gp.buttons[0].pressed,
            b: gp.buttons[1].pressed,
            x: gp.buttons[2].pressed,
            y: gp.buttons[3].pressed,
            menu: gp.buttons[9].pressed,
            right: gp.buttons[15].pressed,
            rightSecond: gp2 ? gp2.buttons[15].pressed : false,
            ax: gp.axes[0]
          } : null;
          ctx.fillStyle = '#111827';
          ctx.fillRect(0, 0, 1280, 720);
          requestAnimationFrame(loop);
        });
        """.write(to: scriptURL, atomically: true, encoding: .utf8)

        let host = try PreviewHost(
            scriptPath: scriptURL.path,
            title: "Siri Preview",
            port: 0,
            maxSeats: 4,
            headless: true,
            simulateSiriRemote: true
        )
        XCTAssertTrue(host.menuExitsApp, "__CK_SET_MENU_EXITS should update PreviewHost.menuExitsApp")
        host.dispatchKey(type: "keydown", key: "Enter", code: "Enter")
        host.dispatchKey(type: "keydown", key: "x", code: "KeyX") // B: ignored in --siri mode
        host.dispatchKey(type: "keydown", key: "c", code: "KeyC") // Play/Pause (X)
        host.dispatchKey(type: "keydown", key: "v", code: "KeyV") // Y: ignored in --siri mode
        host.dispatchKey(type: "keydown", key: "Escape", code: "Escape") // Menu
        host.dispatchKey(type: "keydown", key: "ArrowRight", code: "ArrowRight")
        _ = host.tick(nowMs: 16.0)

        let snap = host.jsCtx.objectForKeyedSubscript("__snap")
        XCTAssertEqual(snap?.objectForKeyedSubscript("id")?.toString(), "Siri Remote")
        XCTAssertEqual(snap?.objectForKeyedSubscript("index")?.toInt32(), 0)
        XCTAssertEqual(snap?.objectForKeyedSubscript("remote")?.toBool(), false)
        XCTAssertEqual(snap?.objectForKeyedSubscript("isMicroGamepad")?.toBool(), true)
        XCTAssertEqual(snap?.objectForKeyedSubscript("style")?.toString(), "siri")
        XCTAssertEqual(snap?.objectForKeyedSubscript("a")?.toBool(), true)
        XCTAssertEqual(snap?.objectForKeyedSubscript("b")?.toBool(), false, "B is absent on Siri Remote")
        XCTAssertEqual(snap?.objectForKeyedSubscript("x")?.toBool(), true)
        XCTAssertEqual(snap?.objectForKeyedSubscript("y")?.toBool(), false, "Y is absent on Siri Remote")
        XCTAssertEqual(snap?.objectForKeyedSubscript("menu")?.toBool(), true)
        XCTAssertEqual(snap?.objectForKeyedSubscript("right")?.toBool(), true, "fresh arrow keydown pulses buttons[15] for 1 frame")
        XCTAssertEqual(snap?.objectForKeyedSubscript("rightSecond")?.toBool(), true, "second getGamepads() in same frame preserves the 1-frame pulse")
        XCTAssertEqual(snap?.objectForKeyedSubscript("ax")?.toDouble(), 1.0)

        // While ArrowRight stays held, frame 2 keeps continuous axes[0] == 1.0 while the 1-frame D-pad pulse clears,
        // matching tvOS Siri Remote discrete clickpad-ring behavior.
        _ = host.tick(nowMs: 32.0)
        let snap2 = host.jsCtx.objectForKeyedSubscript("__snap")
        XCTAssertEqual(snap2?.objectForKeyedSubscript("right")?.toBool(), false, "held arrow must not keep Siri D-pad button pressed past 1 frame")
        XCTAssertEqual(snap2?.objectForKeyedSubscript("ax")?.toDouble(), 1.0, "continuous touchpad axis remains active while held")
    }

    func testReloadCachesStagedPadURLAndRollsBackOnFailure() throws {
        final class Backend: CouchPadTransportBackend, @unchecked Sendable {
            let providesSecureContext = true
            func joinURL() -> String { "https://relay.example.com/r/test" }
        }
        let script = try makeTempDir().appendingPathComponent("game.ts")
        let snapshot = "globalThis.__join = CouchKit.config().transport + ' ' + CouchKit.padUrl();"
        try snapshot.write(to: script, atomically: true, encoding: .utf8)
        let host = try PreviewHost(scriptPath: script.path, title: "Reload", port: 0, maxSeats: 4, headless: true)
        guard CouchPadServer.localIPv4Address() != nil else { throw XCTSkip("No LAN IPv4 address") }
        host.remoteServer.start()
        defer { host.remoteServer.stop() }
        let deadline = Date().addingTimeInterval(5)
        while host.remoteServer.boundHTTPPort == 0 && Date() < deadline {
            Thread.sleep(forTimeInterval: 0.01)
        }
        let lan = host.remoteServer.joinURL()
        XCTAssertTrue(lan.hasPrefix("http://"), lan)
        let backend = Backend()
        host.remoteServer.setTransportBackend(backend)
        let relay = "CouchKit.configure({transport:'relay', relay:{url:'https://relay.example.com'}});"
        try (relay + snapshot).write(to: script, atomically: true, encoding: .utf8)
        XCTAssertTrue(host.reload())
        XCTAssertEqual(host.jsCtx.evaluateScript("__join")?.toString(), "relay " + backend.joinURL())

        try (snapshot + "throw new Error('rollback');").write(to: script, atomically: true, encoding: .utf8)
        XCTAssertFalse(host.reload())
        XCTAssertEqual(host.remoteServer.joinURL(), backend.joinURL())
        XCTAssertEqual(host.jsCtx.evaluateScript("__join")?.toString(), "relay " + backend.joinURL())

        try snapshot.write(to: script, atomically: true, encoding: .utf8)
        XCTAssertTrue(host.reload())
        XCTAssertEqual(host.jsCtx.evaluateScript("__join")?.toString(), "lan " + lan)
    }

    func testReloadRevalidatesRetainedLayoutWhenNewScriptResetsTransportToLan() throws {
        final class TestSecureBackend: CouchPadTransportBackend, @unchecked Sendable {
            let providesSecureContext = true
            func joinURL() -> String { "https://relay.example.com/r/test" }
        }

        let dir = try makeTempDir()
        let scriptURL = dir.appendingPathComponent("game.ts")
        try """
        CouchKit.configure({ transport: 'relay', relay: { url: 'https://relay.example.com' } });
        CouchKit.setPadLayout({ center: { type: 'tilt', id: 'steer' } });
        const ctx = document.getElementById('game')!.getContext('2d')!;
        ctx.fillStyle = '#00aa55';
        ctx.fillRect(0, 0, 1280, 720);
        """.write(to: scriptURL, atomically: true, encoding: .utf8)

        let host = try PreviewHost(
            scriptPath: scriptURL.path,
            title: "Transport Reload",
            port: 0,
            maxSeats: 4,
            headless: true
        )
        // Attach a live secure backend and reload once so initial tilt layout is cleanly valid
        host.remoteServer.setTransportBackend(TestSecureBackend())
        XCTAssertTrue(host.reload())
        XCTAssertEqual(host.remoteServer.transport, .relay(try CouchPadRelayConfig(urlString: "https://relay.example.com")))
        XCTAssertEqual(host.canvasEngine.devOverlayCanvasId, 0, "Valid relay + backend should have no dev error overlay")

        // Now reload a script that omits configure() (resetting to .lan) AND omits setPadLayout()
        // so the server retains the previous tilt pad page. PreviewHost must re-validate and show the TV overlay.
        try """
        const ctx = document.getElementById('game')!.getContext('2d')!;
        ctx.fillStyle = '#00aa55';
        ctx.fillRect(0, 0, 1280, 720);
        """.write(to: scriptURL, atomically: true, encoding: .utf8)

        XCTAssertTrue(host.reload())
        XCTAssertEqual(host.remoteServer.transport, .lan)
        XCTAssertGreaterThan(host.canvasEngine.devOverlayCanvasId, 0, "Retained tilt layout must trigger TV developer error after reload resets transport to lan")
    }

    func testReloadRetainedLayoutSyncPreservesInlineLayoutErrorSentDuringBoot() throws {
        let dir = try makeTempDir()
        let scriptURL = dir.appendingPathComponent("game.ts")
        // Initial script sets a valid LAN button layout
        try """
        CouchKit.setPadLayout({
          initialPhase: 'play',
          phases: {
            play: { center: { type: 'button', label: 'OK', bit: 0 } },
          },
        });
        const ctx = document.getElementById('game')!.getContext('2d')!;
        ctx.fillStyle = '#00aa55';
        ctx.fillRect(0, 0, 1280, 720);
        """.write(to: scriptURL, atomically: true, encoding: .utf8)

        let host = try PreviewHost(
            scriptPath: scriptURL.path,
            title: "Retained Sync Inline",
            port: 0,
            maxSeats: 4,
            headless: true
        )
        XCTAssertFalse(host.canvasEngine.hasDevOverlay)

        // Reload omits setPadLayout/setPadHTML (retaining the valid button layout) AND sends an invalid
        // inline tilt layout during boot. Syncing the retained base layout must NOT wipe the inline error.
        try """
        CouchKit.sendToPad(-1, { couchLayout: { center: { type: 'tilt', id: 'bootTilt' } } });
        const ctx = document.getElementById('game')!.getContext('2d')!;
        ctx.fillStyle = '#00aa55';
        ctx.fillRect(0, 0, 1280, 720);
        """.write(to: scriptURL, atomically: true, encoding: .utf8)

        XCTAssertTrue(host.reload())
        XCTAssertTrue(host.canvasEngine.hasDevOverlay, "Retained layout sync must preserve inline tilt error sent during boot")
        XCTAssertGreaterThan(host.canvasEngine.devOverlayCanvasId, 0)
    }
    #endif
}
