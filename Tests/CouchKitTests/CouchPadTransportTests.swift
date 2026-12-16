import XCTest
import CoreGraphics
import JavaScriptCore
@testable import CouchKit

private final class MockSecureTransportBackend: CouchPadTransportBackend, @unchecked Sendable {
    let providesSecureContext: Bool
    let url: String

    init(providesSecureContext: Bool, url: String) {
        self.providesSecureContext = providesSecureContext
        self.url = url
    }

    func joinURL() -> String { url }
}

final class CouchPadTransportTests: XCTestCase {
    private func pixelRGBA(_ image: CGImage, x: Int, y: Int) -> [Int] {
        var rgba = [UInt8](repeating: 0, count: 4)
        let cs = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: &rgba,
            width: 1,
            height: 1,
            bitsPerComponent: 8,
            bytesPerRow: 4,
            space: cs,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return [0, 0, 0, 0]
        }
        ctx.draw(image, in: CGRect(x: -x, y: -(image.height - 1 - y), width: image.width, height: image.height))
        return rgba.map(Int.init)
    }

    private func countRedAccentPixels(_ image: CGImage, x: Int = 640) -> Int {
        let w = image.width, h = image.height
        guard x >= 0, x < w, h > 0 else { return 0 }
        var buf = [UInt8](repeating: 0, count: w * h * 4)
        let cs = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: &buf,
            width: w,
            height: h,
            bitsPerComponent: 8,
            bytesPerRow: w * 4,
            space: cs,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return 0
        }
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        var count = 0
        for y in 0..<h {
            let o = (y * w + x) * 4
            if buf[o] > 220 && buf[o + 1] < 110 && buf[o + 3] == 255 {
                count += 1
            }
        }
        return count
    }

    // MARK: - Strong boundary parsing

    func testParseValidTransports() throws {
        XCTAssertEqual(try CouchPadTransport.parse(json: "{}"), .lan)
        XCTAssertEqual(try CouchPadTransport.parse(json: #"{"transport":"lan"}"#), .lan)
        XCTAssertEqual(try CouchPadTransport.parse(json: #"{"transport":"localTls"}"#), .localTls)

        // There is no hosted default relay: 'relay' without relay.url must fail loudly.
        XCTAssertThrowsError(try CouchPadTransport.parse(json: #"{"transport":"relay"}"#)) { err in
            XCTAssertEqual(err as? CouchPadTransportError, .missingRelayURL)
        }
        XCTAssertThrowsError(try CouchPadTransport.parse(json: #"{"transport":"relay","relay":{}}"#)) { err in
            XCTAssertEqual(err as? CouchPadTransportError, .missingRelayURL)
        }
        XCTAssertThrowsError(try CouchPadTransport.parse(json: #"{"transport":"relay","relay":{"url":null}}"#)) { err in
            XCTAssertEqual(err as? CouchPadTransportError, .missingRelayURL)
        }

        let customRelay = try CouchPadTransport.parse(
            json: #"{"transport":"relay","relay":{"url":"https://relay.example.com:8443"}}"#
        )
        XCTAssertEqual(customRelay.kindName, "relay")
        XCTAssertEqual(customRelay.relayConfig?.url.absoluteString, "https://relay.example.com:8443")
        XCTAssertTrue(customRelay.providesSecureContext)

        XCTAssertFalse(CouchPadTransport.lan.providesSecureContext)
        XCTAssertTrue(CouchPadTransport.localTls.providesSecureContext)
    }

    func testParseRejectsInvalidTransportsAndRelayURLsIncludingBadPorts() {
        XCTAssertThrowsError(try CouchPadTransport.parse(json: "[]")) { err in
            XCTAssertEqual(err as? CouchPadTransportError, .invalidConfig("Configuration must be an object."))
        }
        XCTAssertThrowsError(try CouchPadTransport.parse(json: #"{"transport":"https"}"#)) { err in
            XCTAssertEqual(err as? CouchPadTransportError, .unknownTransport("https"))
        }
        XCTAssertThrowsError(try CouchPadTransport.parse(json: #"{"transport":"LAN"}"#)) { err in
            XCTAssertEqual(err as? CouchPadTransportError, .unknownTransport("LAN"))
        }
        XCTAssertThrowsError(try CouchPadTransport.parse(json: #"{"transport":123}"#)) { err in
            XCTAssertTrue(err is CouchPadTransportError)
        }
        XCTAssertThrowsError(try CouchPadTransport.parse(json: #"{"transport":"lan","relay":{"url":"https://relay.example.com"}}"#)) { err in
            XCTAssertEqual(err as? CouchPadTransportError, .unexpectedRelayConfig(transport: "lan"))
        }
        XCTAssertThrowsError(try CouchPadTransport.parse(json: #"{"transport":"localTls","relay":{}}"#)) { err in
            XCTAssertEqual(err as? CouchPadTransportError, .unexpectedRelayConfig(transport: "localTls"))
        }
        for badURL in [
            "http://relay.example.com",
            "ws://relay.example.com",
            "https://",
            "https://example.com:0",
            "https://example.com:65536",
            "https://example.com:999999",
            "https://user:pass@relay.example.com",
            "https://relay.example.com?token=1",
            "https://relay.example.com#frag",
            "not-a-url",
            "",
        ] {
            XCTAssertThrowsError(
                try CouchPadTransport.parse(json: #"{"transport":"relay","relay":{"url":"\#(badURL)"}}"#),
                "Expected invalidRelayURL for \(badURL)"
            ) { err in
                XCTAssertEqual(err as? CouchPadTransportError, .invalidRelayURL(badURL))
            }
        }
    }

    func testServerTransportDoesNotAdvertiseHTTPForUnbackedSecureTransport() throws {
        let server = CouchPadServer(config: CouchPadConfig(httpPort: 0))
        server.start()
        defer { server.stop() }

        let deadline = Date().addingTimeInterval(2.0)
        while server.boundHTTPPort == 0 && Date() < deadline {
            RunLoop.current.run(until: Date().addingTimeInterval(0.01))
        }
        XCTAssertGreaterThan(server.boundHTTPPort, 0)
        XCTAssertEqual(server.transport, .lan)
        XCTAssertFalse(server.providesActiveSecureContext)
        // LAN mode advertises http:// (or empty if no non-loopback IPv4 exists)
        if !server.joinURL().isEmpty {
            XCTAssertTrue(server.joinURL().hasPrefix("http://"))
        }

        // Switching to relay or localTls without an attached backend must NOT advertise http://
        _ = try server.configure(json: #"{"transport":"relay","relay":{"url":"https://custom.relay.test"}}"#)
        XCTAssertEqual(server.transport.relayConfig?.url.absoluteString, "https://custom.relay.test")
        XCTAssertFalse(server.providesActiveSecureContext)
        XCTAssertEqual(server.joinURL(), "")

        _ = try server.configure(json: #"{"transport":"localTls"}"#)
        XCTAssertFalse(server.providesActiveSecureContext)
        XCTAssertEqual(server.joinURL(), "")

        // Attaching an active secure transport backend enables HTTPS joinURL and active secureContext
        let backend = MockSecureTransportBackend(providesSecureContext: true, url: "https://custom.relay.test/r/abc123")
        server.setTransportBackend(backend)
        _ = try server.configure(json: #"{"transport":"relay","relay":{"url":"https://custom.relay.test"}}"#)
        XCTAssertTrue(server.providesActiveSecureContext)
        XCTAssertEqual(server.joinURL(), "https://custom.relay.test/r/abc123")

        // Failed configure must not mutate existing transport
        XCTAssertThrowsError(try server.configure(json: #"{"transport":"bogus"}"#))
        XCTAssertEqual(server.transport.relayConfig?.url.absoluteString, "https://custom.relay.test")
    }

    // MARK: - Layout capability validator

    func testValidatorFlagsSecureWidgetsUnderLanAcrossZonesOrientationsAndPhases() throws {
        let relay = CouchPadTransport.relay(try CouchPadRelayConfig(urlString: "https://relay.example.com"))
        let layout = #"""
        {
          "center": { "type": "tilt", "id": "mainTilt" },
          "landscape": {
            "widgets": [{ "type": "swing", "id": "bowl" }]
          },
          "phases": {
            "aim": {
              "right": { "type": "button", "label": "THROW", "requires": ["secureContext"] }
            }
          }
        }
        """#

        let lanIssues = CouchPadLayoutValidator.validate(layoutJSON: layout, transport: .lan)
        XCTAssertEqual(lanIssues.count, 3)
        XCTAssertEqual(lanIssues.map(\.widgetType), ["tilt", "swing", "button"])
        XCTAssertEqual(lanIssues.map(\.location), ["center", "landscape.widgets[0]", "phases.aim.right"])
        XCTAssertTrue(lanIssues.allSatisfy { $0.missingCapability == .secureContext })
        XCTAssertTrue(lanIssues.allSatisfy { $0.transport == "lan" })
        XCTAssertTrue(lanIssues[0].message.contains("tilt"))
        XCTAssertTrue(lanIssues[0].fixHint.contains("CouchKit.configure"))
        XCTAssertTrue(lanIssues[0].fixHint.contains("fallback: 'drag'"))
        XCTAssertTrue(lanIssues[1].fixHint.contains("fallback: 'flick'"))

        XCTAssertTrue(CouchPadLayoutValidator.validate(layoutJSON: layout, transport: relay).isEmpty)
        XCTAssertTrue(CouchPadLayoutValidator.validate(layoutJSON: layout, transport: .localTls).isEmpty)

        // When activeSecureContext is false on a live host with relay configured, validator surfaces missing backend
        let unbackedIssues = CouchPadLayoutValidator.validate(layoutJSON: layout, transport: relay, activeSecureContext: false)
        XCTAssertEqual(unbackedIssues.count, 3)
        XCTAssertTrue(unbackedIssues[0].message.contains("no active secure transport backend"))
    }

    func testValidatorExactNormalizationMatchesJSAndRejectsUnicodeWhitespaceDrift() {
        let withFallbacks = #"""
        {
          "widgets": [
            { "type": "tilt", "fallback": "drag" },
            { "type": "swing", "fallback": "flick" },
            { "type": "customMotion", "requires": ["secureContext"], "fallback": "flick" }
          ]
        }
        """#
        XCTAssertTrue(CouchPadLayoutValidator.validate(layoutJSON: withFallbacks, transport: .lan).isEmpty)

        // NEL (\u0085), trailing/leading spaces on fallback, or invalid fallback must NOT silently pass
        let driftCases = #"""
        {
          "widgets": [
            { "type": "tilt", "fallback": "\u0085drag" },
            { "type": "tilt", "fallback": " drag " },
            { "type": "tilt", "fallback": "bogus" },
            { "type": "swing", "fallback": "   " },
            { "type": "swing", "fallback": " flick " }
          ]
        }
        """#
        XCTAssertEqual(CouchPadLayoutValidator.validate(layoutJSON: driftCases, transport: .lan).count, 5)

        // Strict exact capability name: 'secureContext\n' is ignored identically across Swift and JS
        let newlineReq = #"{"widgets":[{"type":"button","label":"GO","requires":["secureContext\n"]}]}"#
        XCTAssertTrue(CouchPadLayoutValidator.validate(layoutJSON: newlineReq, transport: .lan).isEmpty)
    }

    // MARK: - TV Runtime Shim: dedicated overlay layer, clip/path isolation, standalone prototype safety

    func testOverlayDoesNotMutateGamePixelsClipOrCurrentPathAndRestoresCleanly() throws {
        let ctx = JSContext()!
        var exceptions: [String] = []
        var logs: [String] = []
        var activeTransport: CouchPadTransport = .lan
        var reportedIssues: [CouchPadLayoutIssue] = []

        ctx.exceptionHandler = { _, exc in
            exceptions.append(exc?.toString() ?? "unknown")
        }
        let engine = CouchCanvasEngine(prefersIOSurface: false)
        engine.install(into: ctx)
        CouchJSBridge.installLog(into: ctx) { logs.append($0) }
        CouchJSBridge.installTransportConfig(
            into: ctx,
            get: { activeTransport },
            set: { activeTransport = $0 }
        )
        CouchJSBridge.installLayoutValidator(
            into: ctx,
            transport: { activeTransport },
            onIssues: { _, issues in reportedIssues = issues }
        )

        let shim = try XCTUnwrap(CouchKitResources.loadBundledShim())
        ctx.evaluateScript(shim)
        XCTAssertTrue(exceptions.isEmpty, "Shim load errors: \(exceptions)")

        // 1. Game draws green static background, sets a persistent 16x16 clip, AND starts building a path.
        ctx.evaluateScript("""
        const g = CouchKit.canvas.getContext('2d');
        g.fillStyle = '#00aa55';
        g.fillRect(0, 0, 1280, 720);

        // Persistent 16x16 clip on the game's canvas context
        g.beginPath();
        g.rect(0, 0, 16, 16);
        g.clip();

        // Start a path that setPadLayout must NOT clobber
        g.beginPath();
        g.rect(2, 2, 10, 10);

        // Trigger TV developer error overlay while clipped & mid-path
        CouchKit.setPadLayout({
          title: 'Tilt Racer',
          center: { type: 'tilt', id: 'wheel' }
        });

        // Finish filling the game's original path — proves setPadLayout did not call beginPath() on mainCanvas!
        g.fillStyle = '#0044ff';
        g.fill();
        """)
        XCTAssertTrue(exceptions.isEmpty, "Unexpected JS exceptions: \(exceptions)")
        XCTAssertEqual(reportedIssues.count, 1)

        // Verify console.error was logged
        XCTAssertTrue(
            logs.contains { $0.contains("ERROR:") && $0.contains("tilt") && $0.contains("secureContext") },
            "Expected loud console.error log, got: \(logs)"
        )

        // Verify game's own path was intact (blue pixel at (6, 6) inside mainCanvas)
        let blueOnGame = ctx.evaluateScript("Array.from(CouchKit.canvas.getContext('2d').getImageData(6, 6, 1, 1).data)")?.toArray() as? [Int]
        XCTAssertEqual(blueOnGame, [0, 0x44, 0xff, 255], "setPadLayout must not clobber game's current path")

        // Verify presented TV frame renders the full UNCLIPPED developer error card (despite game's 16x16 clip!)
        let errorFrame = try XCTUnwrap(engine.presentMainImage(), "Expected composited developer error frame")
        XCTAssertGreaterThanOrEqual(countRedAccentPixels(errorFrame, x: 640), 5, "Unclipped crimson accent bar must render on presented TV frame")
        let dimmedCorner = pixelRGBA(errorFrame, x: 20, y: 20)
        XCTAssertLessThan(dimmedCorner[1], 45, "Backdrop scrim should dim green background outside 16x16 clip")

        // 2. Replace invalid layout with valid button layout WITHOUT game repainting mainCanvas.
        // The old developer error must completely disappear and restore the untouched green pixels!
        ctx.evaluateScript("""
        CouchKit.setPadLayout({
          center: { type: 'button', label: 'GO', bit: 0 }
        });
        """)
        XCTAssertTrue(reportedIssues.isEmpty)
        let restoredFrame = try XCTUnwrap(engine.presentMainImage(), "Clearing overlay must present restored game frame")
        XCTAssertEqual(countRedAccentPixels(restoredFrame, x: 640), 0, "Cleared developer error must not linger in pixels")
        let restoredCenter = pixelRGBA(restoredFrame, x: 640, y: 360)
        XCTAssertLessThan(restoredCenter[0], 20)
        XCTAssertGreaterThan(restoredCenter[1], 150, "Original untouched green game pixels must be restored cleanly")
    }

    private func documentation(_ path: String) throws -> String {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        return try String(contentsOf: root.appendingPathComponent(path), encoding: .utf8)
    }

    func testDocumentedRelayCallsProvideValidURLs() throws {
        let call = try NSRegularExpression(pattern: #"CouchKit\.configure\(\s*\{[^)]*\}\s*\)"#)
        let ctx = try XCTUnwrap(JSContext())
        for path in ["SECURITY.md", "docs/guide/secure-transports.md"] {
            let source = try documentation(path)
            let examples = call.matches(in: source, range: NSRange(source.startIndex..., in: source))
                .map { (source as NSString).substring(with: $0.range) }
                .filter { $0.contains("relay") }
            XCTAssertFalse(examples.isEmpty, path)
            for example in examples {
                let json = try XCTUnwrap(ctx.evaluateScript(example.replacingOccurrences(
                    of: "CouchKit.configure", with: "JSON.stringify"
                ))?.toString())
                guard case .relay = try CouchPadTransport.parse(json: json) else {
                    return XCTFail(example)
                }
            }
        }
    }

    func testGuideRequiresRegistrationForCustomMotionWidgets() throws {
        let guide = try documentation("docs/guide/secure-transports.md")
        XCTAssertTrue(guide.contains("custom widgets `swing` and `motion`"))
        let registration = try XCTUnwrap(guide.range(of: "CouchPhone.defineWidget('swing'"))
        let mount = try XCTUnwrap(guide.range(of: "CouchPhone.mount('#app'"))
        XCTAssertTrue(guide.contains("Registration replaces the predeclared requirements"))
        XCTAssertLessThan(registration.lowerBound, mount.lowerBound)
        let requirements = try XCTUnwrap(guide.range(of: "{ requires: ['secureContext'] }", range: registration.upperBound..<guide.endIndex))
        XCTAssertLessThan(requirements.lowerBound, mount.lowerBound)
    }

    func testNativeValidationTracksReadinessReversalsBeforeNextTick() throws {
        let shim = try XCTUnwrap(CouchKitResources.loadBundledShim())
        for install in [
            "CouchKit.setPadLayout(layout)",
            "CouchKit.sendToPad(-1, { couchLayout: layout })",
            "CouchKit.sendToPad(1, { couchLayout: layout })"
        ] {
            for initial in [true, false] {
                var ready = initial
                let ctx = try XCTUnwrap(JSContext())
                let engine = CouchCanvasEngine(prefersIOSurface: false)
                engine.install(into: ctx)
                ctx.exceptionHandler = { _, error in XCTFail(error?.toString() ?? "JS error") }
                CouchJSBridge.installTransportConfig(
                    into: ctx, get: { .localTls }, set: { _ in }, providesSecureContext: { ready }
                )
                CouchJSBridge.installLayoutValidator(
                    into: ctx, transport: { .localTls }, providesSecureContext: { ready }
                )
                ctx.evaluateScript("function __CK_PAD_SEND() {} var layout = { center: { type: 'tilt' } };")
                ctx.evaluateScript(shim)
                ready = !initial
                ctx.evaluateScript(install)
                XCTAssertEqual(engine.hasDevOverlay, !ready, install)
                ready = initial
                ctx.evaluateScript("__CK_TICK(16)")
                XCTAssertEqual(engine.hasDevOverlay, !ready, install)
            }
        }
    }

    func testBackendReadinessRevalidatesRetainedLayoutsOnTick() throws {
        let shim = try XCTUnwrap(CouchKitResources.loadBundledShim())
        for install in [
            "CouchKit.setPadLayout(layout)",
            "CouchKit.sendToPad(-1, { couchLayout: layout })",
            "CouchKit.sendToPad(1, { couchLayout: layout })"
        ] {
            let ctx = try XCTUnwrap(JSContext())
            let engine = CouchCanvasEngine(prefersIOSurface: false)
            engine.install(into: ctx)
            ctx.exceptionHandler = { _, error in XCTFail(error?.toString() ?? "JS error") }
            ctx.evaluateScript("""
            var ready = false;
            function __CK_GET_CONFIG() { return {transport: 'localTls', secureContext: ready}; }
            function __CK_PAD_SEND() {}
            var layout = { center: { type: 'tilt' } };
            """)
            ctx.evaluateScript(shim)
            ctx.evaluateScript(install)
            XCTAssertTrue(engine.hasDevOverlay, install)
            ctx.evaluateScript("ready = true; __CK_TICK(16)")
            XCTAssertFalse(engine.hasDevOverlay, install)
            ctx.evaluateScript("ready = false; __CK_TICK(32)")
            XCTAssertTrue(engine.hasDevOverlay, install)
        }
    }

    func testStandaloneJSValidatorHandlesPrototypeKeysAndRejectsBadPorts() throws {
        // Bare JSContext without __CK_CONFIGURE or __CK_VALIDATE_LAYOUT tests the standalone JS fallback path.
        let ctx = JSContext()!
        var exceptions: [String] = []
        var logs: [String] = []
        ctx.exceptionHandler = { _, exc in
            exceptions.append(exc?.toString() ?? "unknown")
        }
        let engine = CouchCanvasEngine(prefersIOSurface: false)
        engine.install(into: ctx)
        CouchJSBridge.installLog(into: ctx) { logs.append($0) }
        let shim = try XCTUnwrap(CouchKitResources.loadBundledShim())
        ctx.evaluateScript(shim)
        XCTAssertTrue(exceptions.isEmpty)

        let res = withExtendedLifetime(engine) {
            ctx.evaluateScript("""
            // Widget type 'constructor' must NOT crash on Object.prototype lookup
            CouchKit.setPadLayout({
              widgets: [
                { type: 'constructor', requires: ['secureContext'] },
                { type: 'tilt', fallback: '\\u0085drag' },
                { type: 'button', label: 'OK', requires: ['secureContext\\n'] }
              ]
            });

            let portErr = '';
            try {
              CouchKit.configure({ transport: 'relay', relay: { url: 'https://example.com:65536' } });
            } catch (e) {
              portErr = String(e.message || e);
            }
            ({ portErr });
            """)?.toDictionary()
        }

        XCTAssertTrue(exceptions.isEmpty, "Standalone validator threw on prototype key: \(exceptions)")
        let portErr = try XCTUnwrap(res?["portErr"] as? String)
        XCTAssertTrue(portErr.contains("https://"), "Expected port validation error, got: \(portErr)")
        // Both 'constructor' (requires: ['secureContext']) and 'tilt' (NEL fallback) should log errors;
        // 'secureContext\n' should NOT trigger an error.
        let errorLogs = logs.filter { $0.contains("ERROR:") }
        XCTAssertEqual(errorLogs.count, 2, "Expected 2 errors (constructor + NEL tilt), got: \(errorLogs)")
        XCTAssertTrue(errorLogs.contains { $0.contains("\"constructor\"") })
        XCTAssertTrue(errorLogs.contains { $0.contains("\"tilt\"") })
    }

    func testRelayURLValidationMatchesBetweenSwiftAndJSForTrailingColonAndMalformedPorts() throws {
        let invalidURLs = [
            "https://example.test:",
            "https://example.test:/relay",
            "https://[::1]:",
            "https://example.test:0",
            "https://example.test:65536",
            "https://example.test:99999999999999999999",
            "https://example.test?",
            "https://example.test#",
            "https://user:pass@example.test",
            "http://example.test",
        ]
        let validURLs = [
            "https://relay.example.com",
            "https://example.test:443",
            "https://example.test:8443/v1/relay",
            "https://[::1]:8443/relay",
        ]

        // Swift boundary check
        for bad in invalidURLs {
            XCTAssertThrowsError(try CouchPadRelayConfig(urlString: bad), "Swift should reject invalid relay URL: \(bad)")
            XCTAssertThrowsError(
                try CouchPadTransport.parse(json: "{\"transport\":\"relay\",\"relay\":{\"url\":\"\(bad)\"}}"),
                "Swift transport parse should reject: \(bad)"
            )
        }
        for good in validURLs {
            XCTAssertNoThrow(try CouchPadRelayConfig(urlString: good), "Swift should accept valid relay URL: \(good)")
        }

        // Standalone JS shim check (no native __CK_CONFIGURE)
        let shimURL = try XCTUnwrap(Bundle.module.url(forResource: "couchkit-shim", withExtension: "js"))
        let shimSrc = try String(contentsOf: shimURL, encoding: .utf8)
        let ctx = JSContext()!
        let engine = CouchCanvasEngine(prefersIOSurface: false)
        engine.install(into: ctx)
        ctx.evaluateScript(shimSrc, withSourceURL: shimURL)

        for bad in invalidURLs {
            let escaped = bad.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
            let rejected = ctx.evaluateScript("""
            (function() {
              try { CouchKit.configure({ transport: 'relay', relay: { url: "\(escaped)" } }); return false; }
              catch (e) { return true; }
            })()
            """)?.toBool()
            XCTAssertEqual(rejected, true, "Standalone JS should reject invalid relay URL: \(bad)")
        }
        for good in validURLs {
            let escaped = good.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
            let accepted = ctx.evaluateScript("""
            (function() {
              try { CouchKit.configure({ transport: 'relay', relay: { url: "\(escaped)" } }); return true; }
              catch (e) { return false; }
            })()
            """)?.toBool()
            XCTAssertEqual(accepted, true, "Standalone JS should accept valid relay URL: \(good)")
        }
    }

    func testRelayTransportWithoutExplicitURLFailsLoudlyInSwiftAndJS() throws {
        // CouchKit has no hosted default relay; an implicit default host could be registered by anyone.
        let missing = [
            #"{"transport":"relay"}"#,
            #"{"transport":"relay","relay":{}}"#,
            #"{"transport":"relay","relay":{"url":null}}"#,
        ]
        for json in missing {
            XCTAssertThrowsError(try CouchPadTransport.parse(json: json), json) { err in
                XCTAssertEqual(err as? CouchPadTransportError, .missingRelayURL)
                XCTAssertTrue(err.localizedDescription.contains("requires relay.url"))
            }
        }

        let shimURL = try XCTUnwrap(Bundle.module.url(forResource: "couchkit-shim", withExtension: "js"))
        let shimSrc = try String(contentsOf: shimURL, encoding: .utf8)
        let ctx = JSContext()!
        let engine = CouchCanvasEngine(prefersIOSurface: false)
        engine.install(into: ctx)
        ctx.evaluateScript(shimSrc, withSourceURL: shimURL)

        for literal in ["{ transport: 'relay' }", "{ transport: 'relay', relay: {} }", "{ transport: 'relay', relay: { url: null } }"] {
            let message = ctx.evaluateScript("""
            (function() {
              try { CouchKit.configure(\(literal)); return ''; }
              catch (e) { return String(e && e.message); }
            })()
            """)?.toString() ?? ""
            XCTAssertTrue(message.contains("requires relay.url"), "Standalone JS must reject \(literal) loudly, got: \(message)")
        }
        let transport = ctx.evaluateScript("CouchKit.config().transport")?.toString()
        XCTAssertEqual(transport, "lan", "A rejected relay config must not change the active transport")
    }

    func testDevOverlayYieldsMainOverlayFrameAsNilSo3DPresentationDoesNotStall() throws {
        let shimURL = try XCTUnwrap(Bundle.module.url(forResource: "couchkit-shim", withExtension: "js"))
        let shimSrc = try String(contentsOf: shimURL, encoding: .utf8)
        let ctx = JSContext()!
        let engine = CouchCanvasEngine(prefersIOSurface: false)
        engine.install(into: ctx)
        ctx.evaluateScript(shimSrc, withSourceURL: shimURL)

        // Draw a baseline frame so mainCanvas exists and has pixels
        ctx.evaluateScript("""
        const c = document.getElementById('game').getContext('2d');
        c.fillStyle = '#112233';
        c.fillRect(0, 0, 1280, 720);
        """)
        XCTAssertFalse(engine.hasDevOverlay)

        var bodyCalls = 0
        let normalResult = engine.withMainOverlayFrame { _ in
            bodyCalls += 1
            return true
        }
        XCTAssertEqual(normalResult, true)
        XCTAssertEqual(bodyCalls, 1)

        // Trigger TV developer error overlay (tilt under lan)
        ctx.evaluateScript("CouchKit.setPadLayout({ center: { type: 'tilt', id: 'steer' } });")
        XCTAssertTrue(engine.hasDevOverlay)

        // With dev overlay active, withMainOverlayFrame must return nil WITHOUT calling body
        // so CouchGameViewController falls through to surface.present() + presentMainDrawable().
        bodyCalls = 0
        let blockedResult = engine.withMainOverlayFrame { _ in
            bodyCalls += 1
            return true
        }
        XCTAssertNil(blockedResult, "withMainOverlayFrame must return nil when dev overlay is active")
        XCTAssertEqual(bodyCalls, 0)
        XCTAssertNotNil(engine.presentMainDrawable(), "2D layer must still receive the composited developer overlay")

        // Clearing the error restores 3D overlay compositing cleanly
        ctx.evaluateScript("CouchKit.setPadLayout({ center: { type: 'button', label: 'OK', bit: 0 } });")
        XCTAssertFalse(engine.hasDevOverlay)
        bodyCalls = 0
        let restoredResult = engine.withMainOverlayFrame { _ in
            bodyCalls += 1
            return true
        }
        XCTAssertEqual(restoredResult, true)
        XCTAssertEqual(bodyCalls, 1)
    }
}
