import Foundation
import JavaScriptCore
import XCTest
@testable import CouchKit
#if os(macOS)
@testable import CouchKitPreview
#endif

final class CouchControllerFamilyTests: XCTestCase {
    private struct ClassificationVector {
        let label: String
        let id: String
        let isMicroGamepad: Bool
        let isRemote: Bool
        let expected: CouchControllerFamily
    }

    private static let sharedVectors: [ClassificationVector] = [
        ClassificationVector(
            label: "Compact comma fields",
            id: "Vendor: 054c,Product: 0ce6",
            isMicroGamepad: false,
            isRemote: false,
            expected: .dualsense
        ),
        ClassificationVector(
            label: "Compact semicolon fields",
            id: "Vendor: 054c;Product: 0df2",
            isMicroGamepad: false,
            isRemote: false,
            expected: .dualsense
        ),
        ClassificationVector(
            label: "Malformed compact PID",
            id: "Vendor: 054c,Product: 0ce6z",
            isMicroGamepad: false,
            isRemote: false,
            expected: .dualshock
        ),
        ClassificationVector(
            label: "Malformed compact VID",
            id: "Vendor: 054cz;Product: 0df2",
            isMicroGamepad: false,
            isRemote: false,
            expected: .generic
        ),
        ClassificationVector(
            label: "Embedded PS5",
            id: "FPS500 USB Gamepad",
            isMicroGamepad: false,
            isRemote: false,
            expected: .generic
        ),
        ClassificationVector(
            label: "Embedded PS4",
            id: "FPS400 USB Gamepad",
            isMicroGamepad: false,
            isRemote: false,
            expected: .generic
        ),
        ClassificationVector(
            label: "Siri prefix",
            id: "Sirius USB Controller",
            isMicroGamepad: false,
            isRemote: false,
            expected: .generic
        ),
        ClassificationVector(
            label: "Registered PS5",
            id: "PlayStation®5 Wireless Controller",
            isMicroGamepad: false,
            isRemote: false,
            expected: .dualsense
        ),
        ClassificationVector(
            label: "Spaced registered PS5",
            id: "PlayStation (R) 5 Controller",
            isMicroGamepad: false,
            isRemote: false,
            expected: .dualsense
        ),
        ClassificationVector(
            label: "Compact PS5",
            id: "PlayStation5 Controller",
            isMicroGamepad: false,
            isRemote: false,
            expected: .dualsense
        ),
        ClassificationVector(
            label: "Delimited PS3",
            id: "USB-PS3 Pad",
            isMicroGamepad: false,
            isRemote: false,
            expected: .dualshock
        ),
        // 1. DualSense (including precedence over Sony / PlayStation / 054c)
        ClassificationVector(
            label: "DualSense standard name",
            id: "DualSense Wireless Controller",
            isMicroGamepad: false,
            isRemote: false,
            expected: .dualsense
        ),
        ClassificationVector(
            label: "DualSense Chromium VID/PID with Sony vendor string",
            id: "Sony Interactive Entertainment Wireless Controller (STANDARD GAMEPAD Vendor: 054c Product: 0ce6)",
            isMicroGamepad: false,
            isRemote: false,
            expected: .dualsense
        ),
        ClassificationVector(
            label: "DualSense Edge Chromium VID/PID without DualSense word",
            id: "Sony Interactive Entertainment Wireless Controller (STANDARD GAMEPAD Vendor: 054c Product: 0df2)",
            isMicroGamepad: false,
            isRemote: false,
            expected: .dualsense
        ),
        ClassificationVector(
            label: "DualSense Firefox VID-PID",
            id: "054c-0ce6-Wireless Controller",
            isMicroGamepad: false,
            isRemote: false,
            expected: .dualsense
        ),
        ClassificationVector(
            label: "DualSense Firefox unpadded VID-PID",
            id: "54c-df2-Wireless Controller",
            isMicroGamepad: false,
            isRemote: false,
            expected: .dualsense
        ),
        ClassificationVector(
            label: "PS5 controller label",
            id: "PlayStation 5 PS5 Controller",
            isMicroGamepad: false,
            isRemote: false,
            expected: .dualsense
        ),

        // 2. DualShock
        ClassificationVector(
            label: "Micro gamepad takes precedence over vendor string",
            id: "Sony TV Micro Remote",
            isMicroGamepad: true,
            isRemote: false,
            expected: .siriRemote
        ),
        ClassificationVector(
            label: "DualShock 4 standard name",
            id: "DUALSHOCK 4 Wireless Controller Extended Gamepad",
            isMicroGamepad: false,
            isRemote: false,
            expected: .dualshock
        ),
        ClassificationVector(
            label: "DualShock 4 v1 Chromium VID/PID",
            id: "Wireless Controller (STANDARD GAMEPAD Vendor: 054c Product: 05c4)",
            isMicroGamepad: false,
            isRemote: false,
            expected: .dualshock
        ),
        ClassificationVector(
            label: "DualShock 4 v2 Chromium VID/PID",
            id: "Sony Computer Entertainment Wireless Controller (STANDARD GAMEPAD Vendor: 054c Product: 09cc)",
            isMicroGamepad: false,
            isRemote: false,
            expected: .dualshock
        ),
        ClassificationVector(
            label: "DualShock 4 Firefox unpadded VID-PID",
            id: "54c-9cc-Wireless Controller",
            isMicroGamepad: false,
            isRemote: false,
            expected: .dualshock
        ),
        ClassificationVector(
            label: "Generic PlayStation / Sony fallback after DualSense check",
            id: "Sony PLAYSTATION(R)3 Controller",
            isMicroGamepad: false,
            isRemote: false,
            expected: .dualshock
        ),

        // 3. Xbox
        ClassificationVector(
            label: "Xbox Wireless Controller",
            id: "Xbox Wireless Controller Extended Gamepad",
            isMicroGamepad: false,
            isRemote: false,
            expected: .xbox
        ),
        ClassificationVector(
            label: "Xbox Microsoft VID 045e",
            id: "Microsoft Controller (STANDARD GAMEPAD Vendor: 045e Product: 0b13)",
            isMicroGamepad: false,
            isRemote: false,
            expected: .xbox
        ),
        ClassificationVector(
            label: "Xbox Windows XInput",
            id: "XInput STANDARD GAMEPAD",
            isMicroGamepad: false,
            isRemote: false,
            expected: .xbox
        ),
        ClassificationVector(
            label: "Xbox Firefox unpadded VID",
            id: "45e-2ea-Microsoft X-Box One S pad",
            isMicroGamepad: false,
            isRemote: false,
            expected: .xbox
        ),

        // 4. Nintendo Switch
        ClassificationVector(
            label: "Switch Pro Controller Chromium VID 057e",
            id: "Pro Controller (STANDARD GAMEPAD Vendor: 057e Product: 2009)",
            isMicroGamepad: false,
            isRemote: false,
            expected: .switch
        ),
        ClassificationVector(
            label: "Nintendo Joy-Con L/R",
            id: "Nintendo Switch Joy-Con (L/R)",
            isMicroGamepad: false,
            isRemote: false,
            expected: .switch
        ),
        ClassificationVector(
            label: "Switch Firefox VID 057e without Nintendo name",
            id: "057e-2006-Wireless Gamepad",
            isMicroGamepad: false,
            isRemote: false,
            expected: .switch
        ),

        // 5. Siri Remote
        ClassificationVector(
            label: "Siri Remote by name",
            id: "Siri Remote (2nd generation)",
            isMicroGamepad: false,
            isRemote: false,
            expected: .siriRemote
        ),
        ClassificationVector(
            label: "Apple TV Remote by name",
            id: "Apple TV Remote",
            isMicroGamepad: false,
            isRemote: false,
            expected: .siriRemote
        ),
        ClassificationVector(
            label: "MicroGamepad flag with generic tvOS fallback id",
            id: "tvOS Controller 0",
            isMicroGamepad: true,
            isRemote: false,
            expected: .siriRemote
        ),

        // 6. Keyboard
        ClassificationVector(
            label: "Mac Keyboard virtual pad",
            id: "Mac Keyboard",
            isMicroGamepad: false,
            isRemote: false,
            expected: .keyboard
        ),
        ClassificationVector(
            label: "Generic Keyboard",
            id: "Virtual Keyboard",
            isMicroGamepad: false,
            isRemote: false,
            expected: .keyboard
        ),

        // 7. Generic / Unknown / Wi-Fi Phone
        ClassificationVector(
            label: "SteelSeries Nimbus+ MFi controller",
            id: "SteelSeries Nimbus+ (MFi)",
            isMicroGamepad: false,
            isRemote: false,
            expected: .generic
        ),
        ClassificationVector(
            label: "8BitDo Pro 2 must not false-match Pro Controller",
            id: "8BitDo Pro 2",
            isMicroGamepad: false,
            isRemote: false,
            expected: .generic
        ),
        ClassificationVector(
            label: "Unknown USB HID gamepad",
            id: "USB Gamepad (Vendor: 0079 Product: 0006)",
            isMicroGamepad: false,
            isRemote: false,
            expected: .generic
        ),
        ClassificationVector(
            label: "Non-Sony vendor with DualSense PID must stay generic",
            id: "Generic Pad (STANDARD GAMEPAD Vendor: 0079 Product: 0ce6)",
            isMicroGamepad: false,
            isRemote: false,
            expected: .generic
        ),
        ClassificationVector(
            label: "Non-Microsoft vendor with Xbox VID digits in Product field must stay generic",
            id: "Generic Pad (STANDARD GAMEPAD Vendor: 0079 Product: 045e)",
            isMicroGamepad: false,
            isRemote: false,
            expected: .generic
        ),
        ClassificationVector(
            label: "Non-Sony hyphenated VID with DualSense PID must stay generic",
            id: "0079-0ce6-Generic Pad",
            isMicroGamepad: false,
            isRemote: false,
            expected: .generic
        ),
        ClassificationVector(
            label: "Non-Microsoft hyphenated VID with Xbox VID digits in PID must stay generic",
            id: "0079-045e-Generic Pad",
            isMicroGamepad: false,
            isRemote: false,
            expected: .generic
        ),
        ClassificationVector(
            label: "Malformed labeled Vendor hex with trailing non-hex letter must stay generic",
            id: "Generic Pad (Vendor: 045eg Product: 028e)",
            isMicroGamepad: false,
            isRemote: false,
            expected: .generic
        ),
        ClassificationVector(
            label: "Malformed labeled Product hex with trailing non-hex letter falls back to Sony dualshock, not dualsense",
            id: "Generic Pad (Vendor: 054c Product: 0ce6z)",
            isMicroGamepad: false,
            isRemote: false,
            expected: .dualshock
        ),
        ClassificationVector(
            label: "Newline whitespace after Vendor: matches identically across Swift and JS",
            id: "Wireless Controller (Vendor:\n054c Product: 0ce6)",
            isMicroGamepad: false,
            isRemote: false,
            expected: .dualsense
        ),
        ClassificationVector(
            label: "Empty id fallback",
            id: "",
            isMicroGamepad: false,
            isRemote: false,
            expected: .generic
        ),
        ClassificationVector(
            label: "Wi-Fi phone pad always reports generic even if player nickname names a console",
            id: "Phone (DualSense PS5 Xbox Switch)",
            isMicroGamepad: false,
            isRemote: true,
            expected: .generic
        ),
    ]

    private func requireSendable<T: Sendable>(_: T.Type) {}

    func testCanonicalCasesAndSendableConformance() {
        requireSendable(CouchControllerFamily.self)
        requireSendable(CouchControllerFamily.HardwareProfile.self)
        XCTAssertEqual(
            CouchControllerFamily.allCases.map(\.rawValue),
            ["dualsense", "dualshock", "xbox", "switch", "siri_remote", "keyboard", "generic"]
        )
    }

    func testSwiftClassifierCoversAllSevenFamiliesPrecedenceAndTypedProfiles() {
        for v in Self.sharedVectors {
            let actual = CouchControllerFamily.classify(
                id: v.id,
                isMicroGamepad: v.isMicroGamepad,
                isRemote: v.isRemote
            )
            XCTAssertEqual(actual, v.expected, "Vector failed: \(v.label) (\(v.id))")
        }

        // Typed GCController profile hints take precedence over ambiguous or missing vendor/product strings.
        XCTAssertEqual(
            CouchControllerFamily.classify(vendorName: "Wireless Controller", productCategory: "Extended", profile: .dualsense),
            .dualsense
        )
        XCTAssertEqual(
            CouchControllerFamily.classify(vendorName: "Wireless Controller", productCategory: "Extended", profile: .dualshock),
            .dualshock
        )
        XCTAssertEqual(
            CouchControllerFamily.classify(vendorName: nil, productCategory: "MFi", profile: .xbox),
            .xbox
        )
        // Remote and micro-gamepad flags remain authoritative even if a profile hint is also supplied.
        XCTAssertEqual(
            CouchControllerFamily.classify(vendorName: "Xbox", profile: .xbox, isMicroGamepad: true, isRemote: false),
            .siriRemote
        )
        XCTAssertEqual(
            CouchControllerFamily.classify(vendorName: "DualSense", profile: .dualsense, isMicroGamepad: false, isRemote: true),
            .generic
        )

        // Separate vendorName + productCategory classification (matching tvOS GCController fields).
        XCTAssertEqual(
            CouchControllerFamily.classify(vendorName: "Joy-Con (L)", productCategory: "Nintendo Switch Joy-Con"),
            .switch
        )
        XCTAssertEqual(
            CouchControllerFamily.classify(vendorName: nil, productCategory: "Siri Remote"),
            .siriRemote
        )
        XCTAssertEqual(
            CouchControllerFamily.classify(vendorName: "GCKeyboard", productCategory: "Keyboard"),
            .keyboard
        )
        XCTAssertEqual(
            CouchControllerFamily.classify(vendorName: "Phone (Xbox)", productCategory: "Phone", profile: .xbox, isRemote: true),
            .generic
        )
    }

    func testJSShimGamepadFamilyPropertyFallbackAndHelper() throws {
        let ctx = JSContext()!
        var jsExceptions: [String] = []
        ctx.exceptionHandler = { _, exc in
            jsExceptions.append(exc?.toString() ?? "unknown")
        }
        let engine = CouchCanvasEngine()
        engine.install(into: ctx)
        let shim = try XCTUnwrap(CouchKitResources.loadBundledShim())
        ctx.evaluateScript(shim)
        XCTAssertTrue(jsExceptions.isEmpty, "Shim evaluation failed: \(jsExceptions)")

        var metaVersion = 1
        var connectedMask = [true, true, true, false]
        var currentMeta: [[String: Any]] = [
            ["id": "DualSense", "mapping": "standard", "remote": false, "isMicroGamepad": false, "style": "ps", "family": "dualsense"],
            ["id": "Pro Controller (Vendor: 057e Product: 2009)", "mapping": "standard", "remote": false, "isMicroGamepad": false, "style": "nintendo", "family": "invalid_bogus"],
            ["id": "Phone (Xbox)", "mapping": "standard", "remote": true, "isMicroGamepad": false, "style": "phone"],
            ["id": "", "mapping": "standard", "remote": false, "isMicroGamepad": false, "style": "xbox", "family": "xbox"],
        ]

        let pollFn: @convention(block) (JSValue) -> Int = { arrVal in
            guard let ctxRef = ctx.jsGlobalContextRef,
                  let objRef = JSValueToObject(ctxRef, arrVal.jsValueRef, nil),
                  let rawPtr = JSObjectGetTypedArrayBytesPtr(ctxRef, objRef, nil) else { return 0 }
            let byteOff = JSObjectGetTypedArrayByteOffset(ctxRef, objRef, nil)
            let dst = rawPtr.advanced(by: byteOff).assumingMemoryBound(to: Double.self)
            for i in 0..<(4 * 23) { dst[i] = 0.0 }
            for slot in 0..<4 where connectedMask[slot] {
                dst[slot * 23] = 1.0
                dst[slot * 23 + 1] = Double(slot)
            }
            return metaVersion
        }
        let metaFn: @convention(block) () -> [[String: Any]] = { currentMeta }
        ctx.setObject(pollFn, forKeyedSubscript: "__CK_POLL_PADS" as NSString)
        ctx.setObject(metaFn, forKeyedSubscript: "__CK_GET_PAD_META" as NSString)

        let initial = withExtendedLifetime(engine) {
            ctx.evaluateScript("""
            const pads = navigator.getGamepads();
            [
              pads[0].family,
              pads[0].style,
              pads[1].family,
              pads[1].style,
              pads[2].family,
              pads[2].style,
              pads[3] === null ? 'null' : pads[3].family,
              CouchKit.gamepadFamily(),
              CouchKit.gamepadFamily(undefined),
              CouchKit.gamepadFamily(null),
              CouchKit.gamepadFamily(0),
              CouchKit.gamepadFamily(1),
              CouchKit.gamepadFamily(2),
              CouchKit.gamepadFamily(3),
              CouchKit.gamepadFamily(-1),
              CouchKit.gamepadFamily(99),
              CouchKit.gamepadFamily(1.5),
              CouchKit.gamepadFamily(NaN),
              CouchKit.gamepadFamily('0'),
            ];
            """)?.toArray() as? [String]
        }
        XCTAssertEqual(initial, [
            "dualsense", "ps",
            "switch", "nintendo",
            "generic", "phone",
            "null",
            "dualsense",
            "dualsense",
            "dualsense",
            "dualsense",
            "switch",
            "generic",
            "generic",
            "generic",
            "generic",
            "generic",
            "generic",
            "generic",
        ])

        // Conflicting explicit family in shim metadata must never override remote or isMicroGamepad flags.
        currentMeta[0] = [
            "id": "Phone (Xbox)",
            "mapping": "standard",
            "remote": true,
            "isMicroGamepad": false,
            "style": "phone",
            "family": "xbox",
        ]
        currentMeta[1] = [
            "id": "Xbox Remote",
            "mapping": "standard",
            "remote": false,
            "isMicroGamepad": true,
            "style": "siri",
            "family": "xbox",
        ]
        metaVersion += 1
        XCTAssertEqual(ctx.evaluateScript("navigator.getGamepads()[0].family")?.toString(), "generic")
        XCTAssertEqual(ctx.evaluateScript("CouchKit.gamepadFamily(0)")?.toString(), "generic")
        XCTAssertEqual(ctx.evaluateScript("navigator.getGamepads()[1].family")?.toString(), "siri_remote")
        XCTAssertEqual(ctx.evaluateScript("CouchKit.gamepadFamily(1)")?.toString(), "siri_remote")

        // Prototype-property names in meta.family must never bypass VALID_FAMILIES validation.
        currentMeta[0] = [
            "id": "Sony Interactive Entertainment Wireless Controller (Vendor: 054c Product: 0ce6)",
            "mapping": "standard",
            "remote": false,
            "isMicroGamepad": false,
            "style": "ps",
            "family": "toString",
        ]
        metaVersion += 1
        XCTAssertEqual(ctx.evaluateScript("CouchKit.gamepadFamily(0)")?.toString(), "dualsense")

        // Verify all shared vectors through couchkit-shim.js fallback classification when meta.family is omitted.
        for v in Self.sharedVectors {
            currentMeta[0] = [
                "id": v.id,
                "mapping": "standard",
                "remote": v.isRemote,
                "isMicroGamepad": v.isMicroGamepad,
                "style": v.isRemote ? "phone" : (v.isMicroGamepad ? "siri" : "xbox"),
            ]
            metaVersion += 1
            let gpFamily = ctx.evaluateScript("navigator.getGamepads()[0].family")?.toString()
            let apiFamily = ctx.evaluateScript("CouchKit.gamepadFamily(0)")?.toString()
            XCTAssertEqual(gpFamily, v.expected.rawValue, "Shim gp.family failed for \(v.label)")
            XCTAssertEqual(apiFamily, v.expected.rawValue, "Shim CouchKit.gamepadFamily(0) failed for \(v.label)")
        }

        // Disconnecting slot 0 resets cached gamepad family and reports 'generic'.
        _ = ctx.evaluateScript("globalThis.__cachedPad0 = navigator.getGamepads()[0];")
        connectedMask[0] = false
        metaVersion += 1
        let afterDisconnect = ctx.evaluateScript("""
            [CouchKit.gamepadFamily(0), globalThis.__cachedPad0.connected ? 'connected' : 'disconnected', globalThis.__cachedPad0.family];
        """)?.toArray() as? [String]
        XCTAssertEqual(afterDisconnect, ["generic", "disconnected", "generic"])
        XCTAssertTrue(jsExceptions.isEmpty, "Unexpected JS exceptions: \(jsExceptions)")
    }

    #if os(macOS)
    func testPreviewHostEmitsKeyboardSiriRemoteAndGenericFamilies() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("ck-family-preview-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let scriptURL = dir.appendingPathComponent("game.ts")
        try """
        const ctx = document.getElementById('game')!.getContext('2d')!;
        requestAnimationFrame(function loop() {
          const gp = navigator.getGamepads()[0];
          (globalThis as any).__familyInfo = [
            gp ? gp.family : 'none',
            gp ? gp.style : 'none',
            CouchKit.gamepadFamily(),
            CouchKit.gamepadFamily(1),
          ];
          ctx.fillStyle = '#0f172a';
          ctx.fillRect(0, 0, 1280, 720);
          requestAnimationFrame(loop);
        });
        """.write(to: scriptURL, atomically: true, encoding: .utf8)

        let kbdHost = try PreviewHost(
            scriptPath: scriptURL.path,
            title: "Family Keyboard Preview",
            port: 0,
            maxSeats: 4,
            headless: true,
            simulateSiriRemote: false
        )
        _ = kbdHost.tick(nowMs: 16.0)
        XCTAssertEqual(
            kbdHost.jsCtx.evaluateScript("globalThis.__familyInfo")?.toArray() as? [String],
            ["keyboard", "xbox", "keyboard", "generic"]
        )

        let siriHost = try PreviewHost(
            scriptPath: scriptURL.path,
            title: "Family Siri Preview",
            port: 0,
            maxSeats: 4,
            headless: true,
            simulateSiriRemote: true
        )
        _ = siriHost.tick(nowMs: 16.0)
        XCTAssertEqual(
            siriHost.jsCtx.evaluateScript("globalThis.__familyInfo")?.toArray() as? [String],
            ["siri_remote", "siri", "siri_remote", "generic"]
        )
    }

    func testHarnessCLIEmitsGenericDefaultSiriRemoteFlagAndSetPadMetaFamilies() throws {
        var harnessBin: URL?
        for bundle in Bundle.allBundles where bundle.bundlePath.hasSuffix(".xctest") {
            let candidate = bundle.bundleURL.deletingLastPathComponent().appendingPathComponent("couchkit-harness")
            if FileManager.default.isExecutableFile(atPath: candidate.path) {
                harnessBin = candidate
                break
            }
        }
        let binary = try XCTUnwrap(harnessBin, "Expected built couchkit-harness binary next to xctest bundle")

        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("ck-family-harness-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let gameURL = dir.appendingPathComponent("game.ts")
        try """
        const ctx = document.getElementById('game')!.getContext('2d')!;
        requestAnimationFrame(function loop() {
          ctx.fillStyle = '#1e293b';
          ctx.fillRect(0, 0, 1280, 720);
          requestAnimationFrame(loop);
        });
        """.write(to: gameURL, atomically: true, encoding: .utf8)

        let defaultScriptURL = dir.appendingPathComponent("probe-default.ts")
        try """
        const p0 = navigator.getGamepads()[0]!;
        if (p0.family !== 'dualsense' || CouchKit.gamepadFamily() !== 'dualsense') {
          throw new Error('expected default harness slot 0 family === dualsense, got ' + p0.family);
        }
        if (p0.style !== 'ps') {
          throw new Error('expected default harness slot 0 style === ps preserved, got ' + p0.style);
        }
        CouchKitHarness.setPadMeta(1, { connected: true, index: 5, id: 'Xbox Wireless Controller', remote: false, isMicroGamepad: false, style: 'xbox' });
        if (CouchKit.gamepadFamily(1) !== 'xbox') {
          throw new Error('expected setPadMeta id reclassification to xbox, got ' + CouchKit.gamepadFamily(1));
        }
        CouchKitHarness.setPadMeta(2, { connected: true, index: 6, id: 'Custom Pad', remote: false, isMicroGamepad: false, family: 'switch' });
        if (CouchKit.gamepadFamily(2) !== 'switch') {
          throw new Error('expected explicit setPadMeta family switch, got ' + CouchKit.gamepadFamily(2));
        }
        CouchKitHarness.setPadMeta(3, { connected: true, index: 3, id: 'Phone (Xbox)', remote: true, isMicroGamepad: false, style: 'phone', family: 'xbox' });
        if (CouchKit.gamepadFamily(3) !== 'generic') {
          throw new Error('expected remote:true to override explicit family xbox, got ' + CouchKit.gamepadFamily(3));
        }
        CouchKitHarness.setPadMeta(3, { connected: true, index: 3, id: 'Xbox Remote', remote: false, isMicroGamepad: true, style: 'siri', family: 'xbox' });
        if (CouchKit.gamepadFamily(3) !== 'siri_remote') {
          throw new Error('expected isMicroGamepad:true to override explicit family xbox, got ' + CouchKit.gamepadFamily(3));
        }
        if (!CouchKitHarness.budget('family-default', 2, 500, 500)) {
          throw new Error('budget failed');
        }
        """.write(to: defaultScriptURL, atomically: true, encoding: .utf8)

        let siriScriptURL = dir.appendingPathComponent("probe-siri.ts")
        try """
        const p0 = navigator.getGamepads()[0]!;
        if (p0.family !== 'siri_remote' || CouchKit.gamepadFamily() !== 'siri_remote') {
          throw new Error('expected --siri harness slot 0 family === siri_remote, got ' + p0.family);
        }
        if (!CouchKitHarness.budget('family-siri', 2, 500, 500)) {
          throw new Error('budget failed');
        }
        """.write(to: siriScriptURL, atomically: true, encoding: .utf8)

        for args in [
            ["--bundle", gameURL.path, "--script", defaultScriptURL.path, "--json"],
            ["--bundle", gameURL.path, "--script", siriScriptURL.path, "--siri", "--json"],
        ] {
            let proc = Process()
            proc.executableURL = binary
            proc.arguments = args
            let outPipe = Pipe()
            let errPipe = Pipe()
            proc.standardOutput = outPipe
            proc.standardError = errPipe
            try proc.run()
            let outData = outPipe.fileHandleForReading.readDataToEndOfFile()
            let errData = errPipe.fileHandleForReading.readDataToEndOfFile()
            proc.waitUntilExit()
            XCTAssertEqual(
                proc.terminationStatus,
                0,
                "Harness failed for \(args):\nstdout: \(String(decoding: outData, as: UTF8.self))\nstderr: \(String(decoding: errData, as: UTF8.self))"
            )
        }
    }

    func testWebPlayHTMLClassifierMatchesAllSevenFamiliesInNode() throws {
        guard let node = Self.nodeExecutable() else {
            throw XCTSkip("node is not installed; web-play.html parity check skipped")
        }
        let repoRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let webPlayURL = repoRoot.appendingPathComponent("Examples/web-play.html")
        let html = try String(contentsOf: webPlayURL, encoding: .utf8)
        let scriptStart = try XCTUnwrap(html.range(of: "<script>")).upperBound
        let scriptEnd = try XCTUnwrap(html.range(of: "</script>", range: scriptStart..<html.endIndex)).lowerBound
        let webPlayScript = String(html[scriptStart..<scriptEnd])

        let vectorsJSON: [[String: Any]] = Self.sharedVectors.map { v in
            [
                "label": v.label,
                "id": v.id,
                "isMicroGamepad": v.isMicroGamepad,
                "isRemote": v.isRemote,
                "expected": v.expected.rawValue,
            ]
        }
        let vectorsData = try JSONSerialization.data(withJSONObject: vectorsJSON, options: [])

        let probe = #"""
        'use strict';
        const fs = require('fs');
        const vm = require('vm');
        const assert = require('assert');

        const webPlaySrc = fs.readFileSync(process.argv[2], 'utf8');
        const vectors = JSON.parse(fs.readFileSync(process.argv[3], 'utf8'));

        let mockRawPads = [];
        let receiveMessage;
        const mkEl = (id) => ({
          id,
          className: '',
          textContent: '',
          style: {},
          classList: {
            add() {},
            remove() {},
            toggle() {},
          },
          setAttribute() {},
          appendChild() {},
          contains: () => false,
          focus() {},
          addEventListener() {},
          removeEventListener() {},
          getBoundingClientRect: () => ({ left: 0, top: 0, width: 1280, height: 720 }),
          getContext: () => ({
            save() {}, restore() {}, beginPath() {}, arc() {}, fill() {}, stroke() {},
            fillRect() {}, clearRect() {}, fillText() {}, moveTo() {}, lineTo() {},
            arcTo() {}, closePath() {}, strokeRect() {}, clip() {}, drawImage() {},
          }),
        });

        const els = Object.create(null);
        ['tabs', 'hint', 'game', 'muteBtn', 'errorCard', 'errorTitle', 'errorBody'].forEach((id) => {
          els[id] = mkEl(id);
        });

        class FakeImage {
          constructor() { this.complete = false; this.naturalWidth = 0; }
          set src(_) { if (this.onerror) this.onerror(); }
        }

        const navigatorObj = {
          getGamepads() {
            return mockRawPads;
          },
        };

        const ctx = {
          window: null,
          location: { search: '?game=CouchPoker', origin: 'http://localhost' },
          navigator: navigatorObj,
          performance: { now: () => 0 },
          document: {
            title: '',
            hidden: false,
            body: mkEl('body'),
            getElementById: (id) => els[id] || mkEl(id),
            createElement: (tag) => mkEl(tag),
            addEventListener() {},
            removeEventListener() {},
          },
          URLSearchParams,
          Image: FakeImage,
          Event: class { constructor(type) { this.type = type; } },
          Promise,
          Map,
          Set,
          Float32Array,
          Uint8Array,
          Array,
          Object,
          Number,
          String,
          Boolean,
          Math,
          JSON,
          console,
          setTimeout: () => 1,
          clearTimeout() {},
          setInterval: () => 1,
          clearInterval() {},
          addEventListener(type, listener) {
            if (type === 'message') receiveMessage = listener;
          },
          removeEventListener() {},
          dispatchEvent() {},
        };
        ctx.window = ctx;
        ctx.window.parent = ctx;

        vm.runInNewContext(webPlaySrc, ctx);

        // 1. With no physical gamepads connected, web-play synthesizes the Mac Keyboard virtual pad at slot 0.
        mockRawPads = [];
        const defaultPads = ctx.navigator.getGamepads();
        assert.strictEqual(defaultPads.length, 1);
        assert.strictEqual(defaultPads[0].id, 'Mac Keyboard');
        assert.strictEqual(defaultPads[0].family, 'keyboard');
        assert.strictEqual(ctx.CouchKit.gamepadFamily(), 'keyboard');
        assert.strictEqual(ctx.CouchKit.gamepadFamily(0), 'keyboard');
        assert.strictEqual(ctx.CouchKit.gamepadFamily(1), 'generic');
        assert.strictEqual(ctx.CouchKit.gamepadFamily(-1), 'generic');
        assert.strictEqual(ctx.CouchKit.gamepadFamily(NaN), 'generic');
        assert.strictEqual(ctx.CouchKit.gamepadFamily(1.5), 'generic');
        assert.strictEqual(ctx.CouchKit.gamepadFamily('0'), 'generic');

        // 2. Every shared test vector must classify identically in web-play.html (both mutable and frozen Gamepad objects).
        const seenFamilies = new Set(['keyboard']);
        for (const v of vectors) {
          const mutablePad = {
            index: 0,
            id: v.id,
            connected: true,
            mapping: 'standard',
            remote: v.isRemote,
            isMicroGamepad: v.isMicroGamepad,
            axes: [0, 0, 0, 0],
            buttons: [],
          };
          const frozenPad = Object.freeze({
            index: 1,
            id: v.id,
            connected: true,
            mapping: 'standard',
            remote: v.isRemote,
            isMicroGamepad: v.isMicroGamepad,
            axes: [0, 0, 0, 0],
            buttons: [],
          });
          mockRawPads = [mutablePad, frozenPad];
          const out = ctx.navigator.getGamepads();
          assert.strictEqual(out.length, 2);
          assert.strictEqual(out[0].family, v.expected, 'mutable pad gp.family mismatch for ' + v.label + ' (' + v.id + ')');
          assert.strictEqual(out[1].family, v.expected, 'frozen pad gp.family mismatch for ' + v.label + ' (' + v.id + ')');
          assert.strictEqual(ctx.CouchKit.gamepadFamily(0), v.expected, 'gamepadFamily(0) mismatch for ' + v.label);
          assert.strictEqual(ctx.CouchKit.gamepadFamily(1), v.expected, 'gamepadFamily(1) mismatch for ' + v.label);
          seenFamilies.add(out[0].family);
        }

        // 3. Conflicting explicit family and reused browser Gamepad object flag flips.
        const conflictingPhone = {
          index: 0,
          id: 'Xbox Wireless Controller',
          connected: true,
          mapping: 'standard',
          remote: true,
          isMicroGamepad: false,
          family: 'xbox',
          axes: [0, 0, 0, 0],
          buttons: [],
        };
        const reusedPad = {
          index: 1,
          id: 'Xbox Wireless Controller',
          connected: true,
          mapping: 'standard',
          remote: false,
          isMicroGamepad: false,
          axes: [0, 0, 0, 0],
          buttons: [],
        };
        mockRawPads = [conflictingPhone, reusedPad];
        let flipOut = ctx.navigator.getGamepads();
        assert.strictEqual(flipOut[0].family, 'generic', 'remote:true must override explicit family');
        assert.strictEqual(flipOut[1].family, 'xbox', 'initial reusedPad should classify as xbox');

        reusedPad.remote = true;
        flipOut = ctx.navigator.getGamepads();
        assert.strictEqual(flipOut[1].family, 'generic', 'reusedPad flipping remote=true must become generic');
        assert.strictEqual(ctx.CouchKit.gamepadFamily(1), 'generic');

        reusedPad.remote = false;
        reusedPad.isMicroGamepad = true;
        flipOut = ctx.navigator.getGamepads();
        assert.strictEqual(flipOut[1].family, 'siri_remote', 'reusedPad flipping isMicroGamepad=true must become siri_remote');
        assert.strictEqual(ctx.CouchKit.gamepadFamily(1), 'siri_remote');

        reusedPad.isMicroGamepad = false;
        flipOut = ctx.navigator.getGamepads();
        assert.strictEqual(flipOut[1].family, 'xbox', 'reusedPad clearing flags must reclassify to xbox');
        assert.strictEqual(ctx.CouchKit.gamepadFamily(1), 'xbox');

        // Explicit family on a pad whose ID cannot infer that family must survive temporary remote/micro toggles.
        const customExplicitPad = {
          index: 2,
          id: 'Custom Pad',
          connected: true,
          mapping: 'standard',
          remote: false,
          isMicroGamepad: false,
          family: 'switch',
          axes: [0, 0, 0, 0],
          buttons: [],
        };
        mockRawPads = [customExplicitPad];
        flipOut = ctx.navigator.getGamepads();
        assert.strictEqual(flipOut[0].family, 'switch', 'initial explicit family must be preserved');
        assert.strictEqual(ctx.CouchKit.gamepadFamily(0), 'switch');

        customExplicitPad.remote = true;
        flipOut = ctx.navigator.getGamepads();
        assert.strictEqual(flipOut[0].family, 'generic', 'remote=true must temporarily override explicit switch');

        customExplicitPad.remote = false;
        flipOut = ctx.navigator.getGamepads();
        assert.strictEqual(flipOut[0].family, 'switch', 'clearing remote=false must restore explicit switch');
        assert.strictEqual(ctx.CouchKit.gamepadFamily(0), 'switch');

        customExplicitPad.isMicroGamepad = true;
        flipOut = ctx.navigator.getGamepads();
        assert.strictEqual(flipOut[0].family, 'siri_remote', 'isMicroGamepad=true must temporarily override explicit switch');

        customExplicitPad.isMicroGamepad = false;
        flipOut = ctx.navigator.getGamepads();
        assert.strictEqual(flipOut[0].family, 'switch', 'clearing isMicroGamepad=false must restore explicit switch');
        assert.strictEqual(ctx.CouchKit.gamepadFamily(0), 'switch');

        ctx.parent = { postMessage() {} };
        const send = (type, extra = {}) => receiveMessage({
          origin: ctx.location.origin, source: ctx.parent, data: { type, ...extra },
        });
        reusedPad.isMicroGamepad = true;
        mockRawPads = [customExplicitPad, reusedPad];
        send('couchkit-companion-attach');
        assert.strictEqual(ctx.CouchKit.gamepadFamily(0), 'switch');
        assert.strictEqual(ctx.CouchKit.gamepadFamily(1), 'siri_remote');
        send('couchkit-pad-open', { connId: 'phone' });
        send('couchkit-pad-frame', { connId: 'phone', raw: JSON.stringify({ t: 'hi', n: 'Xbox' }) });
        const mixed = ctx.navigator.getGamepads();
        assert.strictEqual(mixed[0].family, 'generic');
        assert.strictEqual(mixed[1].index, 4);
        assert.strictEqual(ctx.CouchKit.gamepadFamily(1), 'switch');
        assert.strictEqual(ctx.CouchKit.gamepadFamily(4), 'generic');
        assert.strictEqual(mixed[2].isMicroGamepad, true);
        reusedPad.isMicroGamepad = false;
        assert.strictEqual(ctx.CouchKit.gamepadFamily(2), 'xbox');
        customExplicitPad.remote = true;
        customExplicitPad.isMicroGamepad = true;
        assert.strictEqual(ctx.navigator.getGamepads()[1].remote, true);
        assert.strictEqual(ctx.CouchKit.gamepadFamily(1), 'generic');
        customExplicitPad.remote = false;
        assert.strictEqual(ctx.CouchKit.gamepadFamily(1), 'siri_remote');
        send('couchkit-companion-detach');
        assert.strictEqual(ctx.CouchKit.gamepadFamily(0), 'siri_remote');
        customExplicitPad.isMicroGamepad = false;
        assert.strictEqual(ctx.CouchKit.gamepadFamily(0), 'switch');

        // A sealed pad with a writable family property must preserve the explicit family
        // across remote / isMicroGamepad toggles; defineProperty bookkeeping on the object
        // would be rejected by Object.seal() and lose the explicit family.
        const sealedPad = Object.seal({
          connected: true,
          index: 3,
          id: 'Custom Pad',
          family: 'switch',
          remote: false,
          isMicroGamepad: false,
        });
        mockRawPads = [sealedPad];
        flipOut = ctx.navigator.getGamepads();
        assert.strictEqual(flipOut[0].family, 'switch', 'sealed pad must keep explicit switch family');
        assert.strictEqual(ctx.CouchKit.gamepadFamily(0), 'switch');

        sealedPad.remote = true;
        flipOut = ctx.navigator.getGamepads();
        assert.strictEqual(flipOut[0].family, 'generic', 'sealed pad remote=true must temporarily override explicit switch');

        sealedPad.remote = false;
        flipOut = ctx.navigator.getGamepads();
        assert.strictEqual(flipOut[0].family, 'switch', 'sealed pad clearing remote=false must restore explicit switch');
        assert.strictEqual(ctx.CouchKit.gamepadFamily(0), 'switch');

        sealedPad.isMicroGamepad = true;
        flipOut = ctx.navigator.getGamepads();
        assert.strictEqual(flipOut[0].family, 'siri_remote', 'sealed pad isMicroGamepad=true must temporarily override explicit switch');

        sealedPad.isMicroGamepad = false;
        flipOut = ctx.navigator.getGamepads();
        assert.strictEqual(flipOut[0].family, 'switch', 'sealed pad clearing isMicroGamepad=false must restore explicit switch');
        assert.strictEqual(ctx.CouchKit.gamepadFamily(0), 'switch');

        // 4. Verify all 7 canonical families were exercised and matched.
        const canonical = ['dualsense', 'dualshock', 'xbox', 'switch', 'siri_remote', 'keyboard', 'generic'];
        for (const fam of canonical) {
          assert.ok(seenFamilies.has(fam), 'missing canonical family coverage in web-play.html parity test: ' + fam);
        }
        """#

        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("ck-webplay-family-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let scriptURL = dir.appendingPathComponent("web-play-inline.js")
        let vectorsURL = dir.appendingPathComponent("vectors.json")
        let probeURL = dir.appendingPathComponent("probe.js")
        try webPlayScript.write(to: scriptURL, atomically: true, encoding: .utf8)
        try vectorsData.write(to: vectorsURL, options: .atomic)
        try probe.write(to: probeURL, atomically: true, encoding: .utf8)

        let proc = Process()
        proc.executableURL = node
        proc.arguments = [probeURL.path, scriptURL.path, vectorsURL.path]
        let pipe = Pipe()
        proc.standardOutput = pipe
        proc.standardError = pipe
        try proc.run()
        let output = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        proc.waitUntilExit()
        XCTAssertEqual(proc.terminationStatus, 0, "web-play.html family parity probe failed:\n\(output)")
    }

    private static func nodeExecutable() -> URL? {
        let fm = FileManager.default
        let home = fm.homeDirectoryForCurrentUser.path
        var dirs = (ProcessInfo.processInfo.environment["PATH"] ?? "").split(separator: ":").map(String.init)
        dirs += ["/opt/homebrew/bin", "/usr/local/bin", "/usr/bin", "\(home)/.volta/bin", "\(home)/.local/share/mise/shims"]
        for versionsRoot in ["\(home)/.local/share/mise/installs/node", "\(home)/.nvm/versions/node"] {
            let versions = ((try? fm.contentsOfDirectory(atPath: versionsRoot)) ?? []).sorted().reversed()
            dirs += versions.map { "\(versionsRoot)/\($0)/bin" }
        }
        for dir in dirs {
            let candidate = URL(fileURLWithPath: dir).appendingPathComponent("node")
            if fm.isExecutableFile(atPath: candidate.path) { return candidate }
        }
        return nil
    }
    #endif
}
