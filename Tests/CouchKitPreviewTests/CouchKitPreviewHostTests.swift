#if os(macOS)
import Foundation
import XCTest
@testable import CouchKit
@testable import CouchKitPreview

final class CouchKitPreviewHostTests: XCTestCase {
    func testPreviewHostSetFrameRateClampsUpdatesCallbackAndResetsOnReload() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("ck-preview-fps-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let scriptURL = dir.appendingPathComponent("game.ts")
        try """
        CouchKit.setFrameRate(30);
        const ctx = document.getElementById('game')!.getContext('2d')!;
        (globalThis as any).__clockSamples = [] as Array<[number, number]>;
        requestAnimationFrame(function loop(now: number) {
          (globalThis as any).__clockSamples.push([now, performance.now()]);
          ctx.fillStyle = '#0f172a';
          ctx.fillRect(0, 0, 1280, 720);
          requestAnimationFrame(loop);
        });
        """.write(to: scriptURL, atomically: true, encoding: .utf8)

        let host = try PreviewHost(
            scriptPath: scriptURL.path,
            title: "FPS Test",
            port: 0,
            maxSeats: 4,
            headless: true
        )
        XCTAssertEqual(host.targetFramesPerSecond, 30)
        XCTAssertEqual(host.tickIntervalSeconds, 1.0 / 30.0, accuracy: 1e-9)

        // Headless performance.now() must track the simulated rAF timestamp across frames.
        let stepMs = host.tickIntervalSeconds * 1000.0
        _ = host.tick(nowMs: 0.0)
        _ = host.tick(nowMs: stepMs)
        let samples = host.jsCtx.evaluateScript("globalThis.__clockSamples")?.toArray() as? [[Double]]
        XCTAssertEqual(samples?.count, 2)
        if let samples = samples, samples.count == 2 {
            XCTAssertEqual(samples[0][0], 0.0, accuracy: 1e-6)
            XCTAssertEqual(samples[0][1], 0.0, accuracy: 1e-6)
            XCTAssertEqual(samples[1][0], 1000.0 / 30.0, accuracy: 1e-6)
            XCTAssertEqual(samples[1][1], 1000.0 / 30.0, accuracy: 1e-6)
        }

        var observedRates: [Int] = []
        host.onFrameRateChange = { fps in observedRates.append(fps) }

        XCTAssertEqual(host.jsCtx.evaluateScript("CouchKit.setFrameRate(60)")?.toInt32(), 60)
        XCTAssertEqual(host.targetFramesPerSecond, 60)
        XCTAssertEqual(host.tickIntervalSeconds, 1.0 / 60.0, accuracy: 1e-9)

        XCTAssertEqual(host.jsCtx.evaluateScript("CouchKit.setFrameRate(240)")?.toInt32(), 60)
        XCTAssertEqual(host.targetFramesPerSecond, 60, "requests above the display rate cap at 60 in preview")

        XCTAssertEqual(host.jsCtx.evaluateScript("CouchKit.setFrameRate(24)")?.toInt32(), 20)
        XCTAssertEqual(host.targetFramesPerSecond, 20, "24 snaps to the nearest even divisor, 20")
        XCTAssertEqual(host.tickIntervalSeconds, 1.0 / 20.0, accuracy: 1e-9)

        XCTAssertEqual(host.jsCtx.evaluateScript("CouchKit.setFrameRate(0)")?.toInt32(), 60)
        XCTAssertEqual(host.targetFramesPerSecond, 60, "0 restores the 60 fps default from 20")
        XCTAssertEqual(host.tickIntervalSeconds, 1.0 / 60.0, accuracy: 1e-9)

        XCTAssertEqual(host.jsCtx.evaluateScript("CouchKit.setFrameRate(24)")?.toInt32(), 20)
        XCTAssertEqual(host.jsCtx.evaluateScript("CouchKit.setFrameRate(-5) === null")?.toBool(), true)
        XCTAssertEqual(host.targetFramesPerSecond, 20, "a refused request leaves the rate unchanged")
        XCTAssertEqual(observedRates, [60, 20, 60, 20])

        // Failed reload calling setFrameRate before throwing must not leak into live host.
        try """
        CouchKit.setFrameRate(15);
        throw new Error('broken reload');
        """.write(to: scriptURL, atomically: true, encoding: .utf8)
        XCTAssertFalse(host.reload())
        XCTAssertEqual(host.targetFramesPerSecond, 20)

        // Clean reload without setFrameRate resets back to 60 fps default.
        try """
        const ctx = document.getElementById('game')!.getContext('2d')!;
        ctx.fillStyle = '#1e293b';
        ctx.fillRect(0, 0, 1280, 720);
        """.write(to: scriptURL, atomically: true, encoding: .utf8)
        XCTAssertTrue(host.reload())
        XCTAssertEqual(host.targetFramesPerSecond, 60)
    }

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
}
#endif
