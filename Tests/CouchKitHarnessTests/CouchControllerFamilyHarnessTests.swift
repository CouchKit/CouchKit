#if os(macOS)
import Foundation
import XCTest
@testable import CouchKit

final class CouchControllerFamilyHarnessTests: XCTestCase {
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
}
#endif
