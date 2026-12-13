import XCTest
import JavaScriptCore
@testable import CouchKit

final class CouchPadTransportTests: XCTestCase {
    // MARK: - Strong boundary parsing

    func testParseValidTransports() throws {
        XCTAssertEqual(try CouchPadTransport.parse(json: "{}"), .lan)
        XCTAssertEqual(try CouchPadTransport.parse(json: #"{"transport":"lan"}"#), .lan)
        XCTAssertEqual(try CouchPadTransport.parse(json: #"{"transport":"localTls"}"#), .localTls)

        let defaultRelay = try CouchPadTransport.parse(json: #"{"transport":"relay"}"#)
        XCTAssertEqual(defaultRelay, .relay(.official))
        XCTAssertEqual(defaultRelay.relayConfig?.url, CouchPadRelayConfig.defaultURL)
        XCTAssertTrue(defaultRelay.providesSecureContext)

        let emptyRelayObj = try CouchPadTransport.parse(json: #"{"transport":"relay","relay":{}}"#)
        XCTAssertEqual(emptyRelayObj, .relay(.official))

        let customRelay = try CouchPadTransport.parse(
            json: #"{"transport":"relay","relay":{"url":"https://relay.example.com:8443"}}"#
        )
        XCTAssertEqual(customRelay.kindName, "relay")
        XCTAssertEqual(customRelay.relayConfig?.url.absoluteString, "https://relay.example.com:8443")
        XCTAssertTrue(customRelay.providesSecureContext)

        XCTAssertFalse(CouchPadTransport.lan.providesSecureContext)
        XCTAssertTrue(CouchPadTransport.localTls.providesSecureContext)
    }

    func testParseRejectsInvalidTransportsAndRelayURLs() {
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

    func testServerTransportDefaultsToLanAndUpdatesSafely() throws {
        let server = CouchPadServer(config: .default)
        XCTAssertEqual(server.transport, .lan)

        let configured = try server.configure(json: #"{"transport":"relay","relay":{"url":"https://custom.relay.test"}}"#)
        XCTAssertEqual(configured.kindName, "relay")
        XCTAssertEqual(server.transport.relayConfig?.url.absoluteString, "https://custom.relay.test")

        XCTAssertThrowsError(try server.configure(json: #"{"transport":"bogus"}"#))
        // Failed configure must not mutate existing transport
        XCTAssertEqual(server.transport.relayConfig?.url.absoluteString, "https://custom.relay.test")
    }

    // MARK: - Layout capability validator

    func testValidatorFlagsSecureWidgetsUnderLanAcrossZonesOrientationsAndPhases() {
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

        XCTAssertTrue(CouchPadLayoutValidator.validate(layoutJSON: layout, transport: .relay()).isEmpty)
        XCTAssertTrue(CouchPadLayoutValidator.validate(layoutJSON: layout, transport: .localTls).isEmpty)
    }

    func testValidatorHonorsExplicitFallbacksAndRejectsBogusTiltFallback() {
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

        let badFallbacks = #"""
        {
          "widgets": [
            { "type": "tilt", "fallback": "bogus" },
            { "type": "swing", "fallback": "   " }
          ]
        }
        """#
        let issues = CouchPadLayoutValidator.validate(layoutJSON: badFallbacks, transport: .lan)
        XCTAssertEqual(issues.count, 2)
    }

    // MARK: - TV Runtime Shim: configure, console error, and on-screen developer overlay

    func testShimConfigureLogsAndDrawsTVDeveloperErrorOverlayUntilFixed() throws {
        let ctx = JSContext()!
        var exceptions: [String] = []
        var logs: [String] = []
        var activeTransport: CouchPadTransport = .lan
        var reportedIssues: [CouchPadLayoutIssue] = []

        ctx.exceptionHandler = { _, exc in
            exceptions.append(exc?.toString() ?? "unknown")
        }
        let engine = CouchCanvasEngine()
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

        let result = withExtendedLifetime(engine) {
            ctx.evaluateScript("""
            const defaultCfg = CouchKit.config();
            const g = CouchKit.canvas.getContext('2d');
            g.fillStyle = '#00aa55';
            g.fillRect(0, 0, 1280, 720);

            // Setting a secure-only layout under default 'lan' triggers console.error + on-screen overlay.
            CouchKit.setPadLayout({
              title: 'Tilt Racer',
              center: { type: 'tilt', id: 'wheel' }
            });
            // Even if the game draws its own green frame on rAF, __CK_TICK repaints the developer error on top.
            requestAnimationFrame(() => {
              g.fillStyle = '#00aa55';
              g.fillRect(0, 0, 1280, 720);
            });
            __CK_TICK(16);

            // Scan center column for the crimson top accent bar (#ff4d5e) and sample dimmed corner backdrop.
            const col = g.getImageData(640, 0, 1, 720).data;
            let redAccentRows = 0;
            for (let y = 0; y < 720; y++) {
              const o = y * 4;
              if (col[o] > 220 && col[o + 1] < 110 && col[o + 3] === 255) redAccentRows++;
            }
            const backdropPx = Array.from(g.getImageData(20, 20, 1, 1).data);

            // Opting into relay transport clears the developer error on the next frame.
            const relayCfg = CouchKit.configure({ transport: 'relay' });
            requestAnimationFrame(() => {
              g.fillStyle = '#00aa55';
              g.fillRect(0, 0, 1280, 720);
            });
            __CK_TICK(32);
            const clearedPx = Array.from(g.getImageData(640, 360, 1, 1).data);

            // Invalid config throws at the boundary.
            let badErr = '';
            try {
              CouchKit.configure({ transport: 'relay', relay: { url: 'http://insecure.example' } });
            } catch (e) {
              badErr = String(e.message || e);
            }

            ({
              defaultTransport: defaultCfg.transport,
              defaultSecure: defaultCfg.secureContext,
              relayTransport: relayCfg.transport,
              relaySecure: relayCfg.secureContext,
              relayUrl: relayCfg.relay && relayCfg.relay.url,
              redAccentRows,
              backdropPx,
              clearedPx,
              badErr,
            });
            """)?.toDictionary()
        }

        XCTAssertTrue(exceptions.isEmpty, "Unexpected JS exceptions: \(exceptions)")
        let dict = try XCTUnwrap(result)
        XCTAssertEqual(dict["defaultTransport"] as? String, "lan")
        XCTAssertEqual(dict["defaultSecure"] as? Bool, false)
        XCTAssertEqual(dict["relayTransport"] as? String, "relay")
        XCTAssertEqual(dict["relaySecure"] as? Bool, true)
        XCTAssertEqual(dict["relayUrl"] as? String, CouchPadRelayConfig.defaultURL.absoluteString)
        XCTAssertEqual(activeTransport, .relay(.official))
        XCTAssertTrue(reportedIssues.isEmpty, "Issues should clear once relay transport is configured")

        // Verify console.error was logged when tilt was set under 'lan'
        XCTAssertTrue(
            logs.contains { $0.contains("ERROR:") && $0.contains("tilt") && $0.contains("secureContext") },
            "Expected loud console.error log, got: \(logs)"
        )

        // Verify crimson accent bar (#ff4d5e) rendered on top of green background
        let redAccentRows = try XCTUnwrap(dict["redAccentRows"] as? Int)
        XCTAssertGreaterThanOrEqual(redAccentRows, 5, "Developer error accent bar should render crimson pixels")

        // Verify dark scrim dimmed the outer corner
        let backdrop = try XCTUnwrap(dict["backdropPx"] as? [Int])
        XCTAssertLessThan(backdrop[1], 45, "Scrim should dim green background, got \(backdrop)")

        // Verify overlay disappeared after opting into relay transport
        let cleared = try XCTUnwrap(dict["clearedPx"] as? [Int])
        XCTAssertLessThan(cleared[0], 20)
        XCTAssertGreaterThan(cleared[1], 150, "Game green should show cleanly once error clears, got \(cleared)")

        // Verify boundary rejection error message
        let badErr = try XCTUnwrap(dict["badErr"] as? String)
        XCTAssertTrue(badErr.contains("https://"), "Expected https:// hint in error, got: \(badErr)")
    }
}
