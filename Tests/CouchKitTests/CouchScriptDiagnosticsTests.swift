import CoreGraphics
import JavaScriptCore
import XCTest
@testable import CouchKit

/// What a script author sees while debugging: `console`, timers, errors for missing browser APIs, the script error
/// overlay, and the image downscale warning.
final class CouchScriptDiagnosticsTests: XCTestCase {
    private final class Host {
        let ctx = JSContext()!
        let engine = CouchCanvasEngine(prefersIOSurface: false)
        var nowMs = 0.0
        var logs: [String] = []
        var errors: [CouchScriptError] = []

        init(showsOverlay: Bool = false, prelude: String = "") throws {
            CouchJSBridge.installExceptionHandler(into: ctx, showsOverlay: showsOverlay) { [weak self] in
                self?.errors.append($0)
            }
            CouchJSBridge.installNow(into: ctx) { [weak self] in self?.nowMs ?? 0 }
            CouchJSBridge.installLog(into: ctx) { [weak self] in self?.logs.append($0) }
            engine.install(into: ctx)
            ctx.evaluateScript(prelude)
            ctx.evaluateScript(try XCTUnwrap(CouchKitResources.loadBundledShim()), withSourceURL: CouchKitResources.bundledShimURL)
            XCTAssertEqual(errors, [])
        }

        @discardableResult
        func run(_ source: String) -> JSValue {
            ctx.evaluateScript(source, withSourceURL: URL(fileURLWithPath: "/games/my game.js"))
        }

        func tick(at ms: Double) {
            nowMs = ms
            ctx.objectForKeyedSubscript("__CK_TICK").call(withArguments: [ms])
        }

        func dispatch(_ event: String, at ms: Double) {
            nowMs = ms
            ctx.objectForKeyedSubscript("__CK_DISPATCH").call(withArguments: [event])
        }
    }

    // MARK: - console

    func testConsoleForwardsToHostLogWithReadableValues() throws {
        let host = try Host()
        host.run("""
        console.log('score', 3, { a: [1, { b: null }] }, undefined, null, true);
        console.info('info');
        console.warn('careful');
        console.error('broken');
        """)
        XCTAssertEqual(host.logs, [
            #"score 3 {"a":[1,{"b":null}]} undefined null true"#,
            "info",
            "WARN: careful",
            "ERROR: broken",
        ])
        XCTAssertEqual(host.errors, [])
    }

    func testConsoleFormatsValuesThatJSONCannot() throws {
        let host = try Host()
        host.run("""
        const loop = { name: 'loop', big: 5n, f() {} };
        loop.self = loop;
        const shared = { id: 1 };
        console.log(loop);
        console.log([shared, shared]);
        console.log({ get bad() { throw new Error('getter'); } });
        console.log(Object.create(null), Symbol('s'), { e: new TypeError('nested') });
        console.error(new TypeError('boom'));
        """)
        XCTAssertEqual(host.errors, [])
        XCTAssertEqual(host.logs.count, 5)
        XCTAssertEqual(host.logs[0], #"{"name":"loop","big":"5n","f":"[Function f]","self":"[Circular]"}"#)
        XCTAssertEqual(host.logs[1], #"[{"id":1},{"id":1}]"#)
        XCTAssertEqual(host.logs[2], "[object Object]")
        XCTAssertEqual(host.logs[3], #"{} Symbol(s) {"e":"TypeError: nested"}"#)
        XCTAssertTrue(host.logs[4].hasPrefix("ERROR: TypeError: boom\n"), host.logs[4])
        XCTAssertTrue(host.logs[4].contains("my%20game.js:"), "an error prints its stack: \(host.logs[4])")
    }

    func testConsoleBoundsDenselyLinkedObjects() throws {
        let host = try Host()
        host.run("""
        const all = Array.from({ length: 16 }, (_, id) => ({ id }));
        for (const p of all) p.rivals = all.filter((q) => q !== p);
        console.log(all);
        """)
        XCTAssertEqual(host.errors, [])
        let line = try XCTUnwrap(host.logs.first)
        XCTAssertTrue(line.contains("[Truncated]"))
        XCTAssertLessThan(line.utf8.count, 200_000)
    }

    func testConsoleStillCallsTheNativeMethod() throws {
        let host = try Host(prelude: "var native = []; console.log = function (...a) { native.push(this === console, a.length); };")
        host.run("console.log('a', {})")
        XCTAssertEqual(host.run("JSON.stringify(native)").toString(), "[true,2]")
        XCTAssertEqual(host.logs, ["a {}"])
    }

    // MARK: - Timers

    func testTimersRunInDueOrderBeforeFrameCallbacks() throws {
        let host = try Host()
        host.run("""
        var out = [];
        requestAnimationFrame(() => out.push('frame'));
        setTimeout((a, b) => out.push('late' + a + b), 12, 1, 2);
        setTimeout(() => { out.push('early'); setTimeout(() => out.push('nested'), 0); clearTimeout(cancelled); }, 5);
        setTimeout(() => out.push('zero'));
        const cancelled = setTimeout(() => out.push('cancelled'), 13);
        setTimeout(() => out.push('future'), 100);
        clearTimeout(undefined);
        """)
        host.tick(at: 16)
        XCTAssertEqual(host.run("out.join()").toString(), "zero,early,late12,frame")
        host.tick(at: 32)
        XCTAssertEqual(host.run("out.join()").toString(), "zero,early,late12,frame,nested")
        host.tick(at: 99)
        host.tick(at: 100)
        XCTAssertEqual(host.run("out[out.length - 1]").toString(), "future")
        XCTAssertEqual(host.errors, [])
    }

    func testIntervalKeepsPhaseSkipsMissedRunsAndClearsItself() throws {
        let host = try Host()
        host.run("var runs = []; const id = setInterval(() => { runs.push(performance.now()); if (runs.length === 4) clearInterval(id); }, 25);")
        for ms in [10.0, 30, 45, 55, 500, 510, 530, 600] { host.tick(at: ms) }
        XCTAssertEqual(host.run("runs.join()").toString(), "30,55,500,530")
        XCTAssertEqual(host.errors, [])
    }

    func testThrowingTimerDoesNotStopOtherTimersOrTheFrameLoop() throws {
        let host = try Host()
        host.run("""
        var out = [];
        setInterval(() => { out.push('i'); throw new Error('interval'); }, 10);
        setTimeout(() => { throw new Error('second'); }, 10);
        setTimeout(() => out.push('t'), 10);
        requestAnimationFrame(function f() { out.push('f'); requestAnimationFrame(f); });
        """)
        host.tick(at: 16)
        host.tick(at: 32)
        XCTAssertEqual(host.run("out.join('')").toString(), "itfif")
        XCTAssertEqual(host.errors.map(\.message), ["Error: interval", "Error: interval"])
        XCTAssertEqual(host.errors.first?.location?.file, "my game.js")
        XCTAssertEqual(host.errors.first?.location?.line, 2)
        XCTAssertEqual(host.logs.count, 1)
        XCTAssertTrue(host.logs[0].hasPrefix("ERROR: Uncaught Error: second"), host.logs[0])
    }

    func testTimersPauseWhileTheAppIsHidden() throws {
        let host = try Host()
        host.run("var out = []; setTimeout(() => out.push('done'), 100); addEventListener('pagehide', () => setTimeout(() => out.push('hidden'), 10));")
        host.tick(at: 40)
        host.dispatch("pageshow", at: 45) // tvOS also sends this at launch.
        host.dispatch("pagehide", at: 50)
        host.dispatch("pageshow", at: 60_050)
        host.tick(at: 60_055)
        XCTAssertEqual(host.run("out.join()").toString(), "")
        host.tick(at: 60_099)
        XCTAssertEqual(host.run("out.join()").toString(), "hidden")
        host.tick(at: 60_100)
        XCTAssertEqual(host.run("out.join()").toString(), "hidden,done")
    }

    func testTimersRejectNonFunctionsAndKeepHostTimers() throws {
        let host = try Host()
        host.run("setTimeout('code', 10)")
        XCTAssertEqual(host.errors.map(\.message), ["TypeError: setTimeout: the first argument must be a function."])
        let custom = try Host(prelude: "var setTimeout = function () { return 'host'; };")
        XCTAssertEqual(custom.run("setTimeout(() => {}, 1)").toString(), "host")
    }

    // MARK: - Missing browser APIs

    func testMissingBrowserAPIsThrowErrorsNamingTheReplacement() throws {
        let host = try Host()
        let replacements = [
            "Audio": "CouchKit.playSound(name)",
            "AudioContext": "CouchKit.playTone()",
            "WebSocket": "CouchKit.sendToPad()",
            "XMLHttpRequest": "CouchKit.loadText(name)",
        ]
        for (name, replacement) in replacements {
            host.errors = []
            host.run("\n  new \(name)('x');")
            let error = try XCTUnwrap(host.errors.first, name)
            XCTAssertTrue(error.message.contains("\(name) isn't available on Apple TV."), error.message)
            XCTAssertTrue(error.message.contains(replacement), error.message)
            XCTAssertEqual(error.location?.file, "my game.js", "points at the script, not the shim")
            XCTAssertEqual(error.location?.line, 2)
        }
        let custom = try Host(prelude: "var WebSocket = function () { this.host = true; };")
        XCTAssertTrue(custom.run("new WebSocket('ws://x').host").toBool())
    }

    // MARK: - Script errors

    func testScriptErrorDescribesThrownValuesAndSyntaxErrors() throws {
        let host = try Host()
        host.run("function f() {\n  null.x;\n}\nf();")
        XCTAssertEqual(host.errors[0].location?.description, "my game.js:2:7")
        XCTAssertTrue(host.errors[0].description.hasSuffix(" (my game.js:2:7)"), host.errors[0].description)
        host.run("throw 'plain'")
        XCTAssertEqual(host.errors[1], CouchScriptError(message: "plain"))
        XCTAssertEqual(host.errors[1].description, "plain")
        host.run("let ok = 1;\nfoo(1;")
        XCTAssertTrue(host.errors[2].message.hasPrefix("SyntaxError: "), host.errors[2].message)
        XCTAssertEqual(host.errors[2].location?.file, "my game.js")
        XCTAssertEqual(host.errors[2].location?.line, 2)
    }

    func testScriptErrorOverlayFollowsTheHostFlag() throws {
        let crash = """
        const g = CouchKit.canvas.getContext('2d');
        g.fillStyle = '#00ff00';
        g.fillRect(0, 0, 1280, 720);
        requestAnimationFrame(() => { throw new Error('crash ' + 'long message '.repeat(200)); });
        """
        let hidden = try Host()
        hidden.run(crash)
        hidden.tick(at: 16)
        XCTAssertEqual(hidden.errors.count, 1)
        XCTAssertFalse(hidden.engine.hasDevOverlay)

        let shown = try Host(showsOverlay: true)
        shown.run(crash)
        XCTAssertFalse(shown.engine.hasDevOverlay)
        shown.tick(at: 16)
        XCTAssertEqual(shown.errors.count, 1)
        XCTAssertTrue(shown.engine.hasDevOverlay)
        let image = try XCTUnwrap(shown.engine.presentMainImage())
        let corner = try pixel(image, x: 10, y: 10)
        XCTAssertLessThan(corner[1], 60, "the backdrop dims the game")
        XCTAssertGreaterThan(redRows(image, x: 640), 4, "the card's accent bar is drawn")

        // Later errors, and a valid pad layout, leave the first error on screen.
        shown.run("throw new Error('later')")
        shown.run("CouchKit.setPadLayout({ widgets: [{ type: 'button', label: 'A', bit: 0 }] })")
        shown.tick(at: 32)
        XCTAssertTrue(shown.engine.hasDevOverlay)
        XCTAssertEqual(shown.errors.count, 2)
        XCTAssertEqual(
            shown.run("Array.from(g.getImageData(10, 10, 1, 1).data).join()").toString(), "0,255,0,255",
            "the overlay does not touch the game's canvas"
        )
    }

    func testShowScriptErrorBeforeTheShimLoadsIsIgnored() {
        let ctx = JSContext()!
        var errors = 0
        CouchJSBridge.installExceptionHandler(into: ctx, showsOverlay: true) { _ in errors += 1 }
        ctx.evaluateScript("throw new Error('early')")
        XCTAssertEqual(errors, 1)
    }

    func testScriptLoadFailureShowsOverlayEvenWhenShowsScriptErrorsIsOff() throws {
        func makeBundle(files: [String: Data]) throws -> Bundle {
            let root = FileManager.default.temporaryDirectory
                .appendingPathComponent("couchkit-load-\(UUID().uuidString).bundle")
            addTeardownBlock { try? FileManager.default.removeItem(at: root) }
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            for (name, data) in files {
                try data.write(to: root.appendingPathComponent(name))
            }
            return try XCTUnwrap(Bundle(url: root))
        }

        func installScriptErrorSpy(in host: Host) {
            host.run("""
            var __recordedScriptErrors = [];
            const __origScriptError = globalThis.__CK_SCRIPT_ERROR;
            globalThis.__CK_SCRIPT_ERROR = function (message, location) {
                __recordedScriptErrors.push({ message, location });
                return __origScriptError(message, location);
            };
            """)
        }

        // Missing resource with showsOverlay off still calls __CK_SCRIPT_ERROR and draws the overlay.
        let missingHost = try Host(showsOverlay: false)
        installScriptErrorSpy(in: missingHost)
        let emptyBundle = try makeBundle(files: [:])
        var missingLogs: [String] = []
        XCTAssertFalse(CouchScriptResource.evaluate("missing-game", in: emptyBundle, into: missingHost.ctx) {
            missingLogs.append($0)
        })
        XCTAssertEqual(missingLogs.count, 1)
        XCTAssertTrue(missingLogs[0].contains("Failed to find missing-game (.js) in \(emptyBundle.bundleURL.lastPathComponent)"), missingLogs[0])
        XCTAssertEqual(missingHost.run("__recordedScriptErrors.length").toInt32(), 1)
        XCTAssertEqual(missingHost.run("__recordedScriptErrors[0].message").toString(), missingLogs[0])
        XCTAssertEqual(missingHost.run("__recordedScriptErrors[0].location").toString(), "")
        XCTAssertTrue(missingHost.engine.hasDevOverlay)
        let missingImage = try XCTUnwrap(missingHost.engine.presentMainImage())
        XCTAssertGreaterThan(redRows(missingImage, x: 640), 4, "script load failure draws the error card")

        // Unstripped TypeScript with showsOverlay off still calls __CK_SCRIPT_ERROR with folder-reference guidance.
        let tsHost = try Host(showsOverlay: false)
        installScriptErrorSpy(in: tsHost)
        let tsBundle = try makeBundle(files: ["game.ts": Data("const x: number = 1;\n".utf8)])
        var tsLogs: [String] = []
        XCTAssertFalse(CouchScriptResource.evaluate("game", in: tsBundle, into: tsHost.ctx) {
            tsLogs.append($0)
        })
        XCTAssertEqual(tsLogs.count, 1)
        XCTAssertTrue(tsLogs[0].contains("game.ts was bundled as TypeScript source."), tsLogs[0])
        XCTAssertTrue(tsLogs[0].contains("Add CouchKitTypeScriptPlugin"), tsLogs[0])
        XCTAssertTrue(tsLogs[0].contains("folder reference or a copied directory"), tsLogs[0])
        XCTAssertEqual(tsHost.run("__recordedScriptErrors.length").toInt32(), 1)
        XCTAssertEqual(tsHost.run("__recordedScriptErrors[0].message").toString(), tsLogs[0])
        XCTAssertTrue(tsHost.engine.hasDevOverlay)

        // Unreadable JavaScript file with showsOverlay off also calls __CK_SCRIPT_ERROR.
        let unreadableHost = try Host(showsOverlay: false)
        installScriptErrorSpy(in: unreadableHost)
        let unreadableBundle = try makeBundle(files: ["broken.js": Data([0xFF, 0xFE, 0x80])])
        var unreadableLogs: [String] = []
        XCTAssertFalse(CouchScriptResource.evaluate("broken", in: unreadableBundle, into: unreadableHost.ctx) {
            unreadableLogs.append($0)
        })
        XCTAssertEqual(unreadableLogs.count, 1)
        XCTAssertTrue(unreadableLogs[0].hasPrefix("Failed to read broken.js: "), unreadableLogs[0])
        XCTAssertEqual(unreadableHost.run("__recordedScriptErrors.length").toInt32(), 1)
        XCTAssertEqual(unreadableHost.run("__recordedScriptErrors[0].message").toString(), unreadableLogs[0])
        XCTAssertTrue(unreadableHost.engine.hasDevOverlay)

        // Valid JavaScript evaluates cleanly without triggering the overlay.
        let okHost = try Host(showsOverlay: false)
        installScriptErrorSpy(in: okHost)
        let okBundle = try makeBundle(files: ["game.js": Data("var __loadedOk = 42;\n".utf8)])
        var okLogs: [String] = []
        XCTAssertTrue(CouchScriptResource.evaluate("game", in: okBundle, into: okHost.ctx) {
            okLogs.append($0)
        })
        XCTAssertEqual(okLogs, [])
        XCTAssertEqual(okHost.run("__loadedOk").toInt32(), 42)
        XCTAssertEqual(okHost.run("__recordedScriptErrors.length").toInt32(), 0)
        XCTAssertFalse(okHost.engine.hasDevOverlay)

        // Parse error during initial script evaluation (e.g. ES2022 static block syntax error) still
        // shows the error overlay even when showsOverlay is false (Release default).
        let parseHost = try Host(showsOverlay: false)
        installScriptErrorSpy(in: parseHost)
        let parseBundle = try makeBundle(files: ["game.js": Data("class A { static {\n".utf8)])
        var parseLogs: [String] = []
        XCTAssertFalse(CouchScriptResource.evaluate("game", in: parseBundle, into: parseHost.ctx) {
            parseLogs.append($0)
        })
        XCTAssertEqual(parseLogs, [], "installed exceptionHandler already reports the parse error")
        XCTAssertEqual(parseHost.errors.count, 1)
        XCTAssertTrue(parseHost.errors[0].message.hasPrefix("SyntaxError:"), parseHost.errors[0].message)
        XCTAssertEqual(parseHost.run("__recordedScriptErrors.length").toInt32(), 1)
        XCTAssertTrue(parseHost.engine.hasDevOverlay)
        let parseImage = try XCTUnwrap(parseHost.engine.presentMainImage())
        XCTAssertGreaterThan(redRows(parseImage, x: 640), 4, "parse failure draws the error card")

        // Top-level runtime throw during initial script evaluation also shows the overlay when showsOverlay is false.
        let bootThrowHost = try Host(showsOverlay: false)
        installScriptErrorSpy(in: bootThrowHost)
        let bootThrowBundle = try makeBundle(files: ["game.js": Data("throw new Error('boot boom');\n".utf8)])
        XCTAssertFalse(CouchScriptResource.evaluate("game", in: bootThrowBundle, into: bootThrowHost.ctx) { _ in })
        XCTAssertEqual(bootThrowHost.errors.count, 1)
        XCTAssertEqual(bootThrowHost.run("__recordedScriptErrors.length").toInt32(), 1)
        XCTAssertTrue(bootThrowHost.engine.hasDevOverlay)

        // Later runtime exceptions after initial script evaluation stay gated by showsOverlay.
        let runtimeHost = try Host(showsOverlay: false)
        installScriptErrorSpy(in: runtimeHost)
        let runtimeBundle = try makeBundle(files: [
            "game.js": Data("requestAnimationFrame(() => { throw new Error('late boom'); });\n".utf8),
        ])
        XCTAssertTrue(CouchScriptResource.evaluate("game", in: runtimeBundle, into: runtimeHost.ctx) { _ in })
        XCTAssertFalse(runtimeHost.engine.hasDevOverlay)
        runtimeHost.tick(at: 16)
        XCTAssertEqual(runtimeHost.errors.count, 1)
        XCTAssertEqual(runtimeHost.errors[0].message, "Error: late boom")
        XCTAssertEqual(runtimeHost.run("__recordedScriptErrors.length").toInt32(), 0)
        XCTAssertFalse(runtimeHost.engine.hasDevOverlay)
    }

    #if os(tvOS)
    func testCanvasConfigScriptDefaults() {
        XCTAssertEqual(CouchCanvasConfig.default.scriptResource, "game")
        #if DEBUG
        XCTAssertTrue(CouchCanvasConfig.default.showsScriptErrors)
        #else
        XCTAssertFalse(CouchCanvasConfig.default.showsScriptErrors)
        #endif
    }
    #endif

    // MARK: - Image downscale warning

    func testDownscaledDataImageLogsOneWarning() throws {
        let host = try Host()
        host.run("""
        function png(w, h) { const c = document.createElement('canvas'); c.width = w; c.height = h; c.getContext('2d').fillRect(0, 0, w, h); return c.toDataURL(); }
        const small = new Image(); small.src = png(512, 16);
        """)
        XCTAssertEqual(host.logs, [])
        host.run("const url = png(1024, 256); const sheet = new Image(); sheet.src = url; CouchKit.loadImage(url);")
        XCTAssertEqual(host.run("[sheet.width, sheet.height].join('x')").toString(), "512x128")
        XCTAssertEqual(host.logs.count, 1, "a cached image does not warn again")
        XCTAssertTrue(host.logs[0].hasPrefix("WARN: [CouchKit] A 1024x256 data: image was downscaled to 512x128"), host.logs[0])

        // The route the warning recommends keeps the full size.
        host.run("var full; fetch(url).then((r) => r.blob()).then((b) => createImageBitmap(b)).then((b) => { full = b; });")
        XCTAssertEqual(host.run("[full.width, full.height].join('x')").toString(), "1024x256")
        XCTAssertEqual(host.logs.count, 1)
        XCTAssertEqual(host.errors, [])
    }

    // MARK: - configureContext boot hook

    func testConfigureContextRunsAfterShimAndBeforeGameScript() throws {
        let ctx = try XCTUnwrap(JSContext())
        let engine = CouchCanvasEngine(prefersIOSurface: false)
        var errors: [CouchScriptError] = []
        CouchJSBridge.installExceptionHandler(into: ctx, showsOverlay: false) { errors.append($0) }
        CouchJSBridge.installNow(into: ctx) { 0 }
        CouchJSBridge.installLog(into: ctx) { _ in }
        engine.install(into: ctx)

        let shimSource = try XCTUnwrap(CouchKitResources.loadBundledShim())
        var shimPresentInHook = false
        var receivedPings: [String] = []

        CouchJSBridge.bootContext(
            ctx,
            shimSource: shimSource,
            shimURL: CouchKitResources.bundledShimURL,
            configureContext: { jsCtx in
                shimPresentInHook = !(jsCtx.objectForKeyedSubscript("CouchKit")?.isUndefined ?? true)
                let ping: @convention(block) (String) -> String = { payload in
                    receivedPings.append(payload)
                    return "pong:\(payload)"
                }
                jsCtx.setObject(ping, forKeyedSubscript: "__native_ping" as NSString)
            }
        ) {
            ctx.evaluateScript("var pingResult = __native_ping('tvos');", withSourceURL: URL(fileURLWithPath: "/games/hook.js"))
        }

        XCTAssertTrue(shimPresentInHook, "configureContext must run after the CouchKit shim is evaluated")
        XCTAssertEqual(receivedPings, ["tvos"])
        XCTAssertEqual(ctx.objectForKeyedSubscript("pingResult")?.toString(), "pong:tvos")
        XCTAssertEqual(errors, [])
    }

    // MARK: - Pixels

    private func pixel(_ image: CGImage, x: Int, y: Int) throws -> [UInt8] {
        let data = try XCTUnwrap(image.dataProvider?.data as Data?)
        let offset = y * image.bytesPerRow + x * 4
        return Array(data[offset..<offset + 4])
    }

    private func redRows(_ image: CGImage, x: Int) -> Int {
        (0..<image.height).filter { y in
            guard let p = try? pixel(image, x: x, y: y) else { return false }
            return p[0] > 200 && p[1] < 120 && p[2] < 140
        }.count
    }
}
