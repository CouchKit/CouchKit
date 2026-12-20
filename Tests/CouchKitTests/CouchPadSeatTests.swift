import XCTest
import JavaScriptCore
@testable import CouchKit

/// Seat reservation, occupant ids, and guarded sends: `CouchPadServer` over loopback sockets, plus the
/// `CouchKit.sendToPad` / `padreplaced` handling in couchkit-shim.js.
final class CouchPadSeatTests: XCTestCase {
    private var server: CouchPadServer!
    private var session: URLSession!
    private var port: UInt16 = 0
    private var events: [CouchPadEvent] = []
    private var sockets: [URLSessionWebSocketTask] = []
    private var jsExceptions: [String] = []
    private var engine: CouchCanvasEngine?

    override func tearDown() {
        engine = nil
        sockets.forEach { $0.cancel(with: .normalClosure, reason: nil) }
        sockets = []
        server?.stop()
        server = nil
        session = nil
        events = []
    }

    // MARK: - Reservation

    func testReservedSeatIsNotGivenToADifferentToken() throws {
        try startServer()
        let ann = try join(token: "tokAAAAAAAA")
        let bo = try join(token: "tokBBBBBBBB")
        XCTAssertEqual([ann.slot, bo.slot], [0, 1])

        leave(bo)
        let cy = try join(token: "tokCCCCCCCC")
        XCTAssertEqual(cy.slot, 2, "Bo's seat must stay reserved while another seat is free")
        XCTAssertEqual(server.occupant(ofSlot: 1), 0)
    }

    func testSameTokenGetsItsSeatAndOccupantBack() throws {
        try startServer()
        let ann = try join(token: "tokAAAAAAAA")
        let bo = try join(token: "tokBBBBBBBB")
        let boOccupant = server.occupant(ofSlot: 1)
        XCTAssertGreaterThan(boOccupant, 0)
        XCTAssertNotEqual(boOccupant, server.occupant(ofSlot: 0))

        leave(bo)
        leave(ann)
        let back = try join(token: "tokBBBBBBBB")
        XCTAssertEqual(back.slot, 1)
        XCTAssertEqual(server.occupant(ofSlot: 1), boOccupant)

        waitUntil { self.seatEvents(slot: 1).count == 3 }
        XCTAssertEqual(seatEvents(slot: 1), [
            .connect(slot: 1, occupant: boOccupant, previousOccupant: 0),
            .disconnect(slot: 1, occupant: boOccupant, reserved: true),
            .connect(slot: 1, occupant: boOccupant, previousOccupant: boOccupant),
        ])
    }

    func testTokenlessConnectionNeverInheritsAReservedSeat() throws {
        try startServer()
        let ann = try join(token: "tokAAAAAAAA")
        XCTAssertEqual(ann.slot, 0)
        leave(ann)

        // An upgraded socket that has not said `hi` holds no seat at all.
        let silent = try openSocket()
        try send(silent, ["t": "ping"])
        XCTAssertEqual(try receiveJSON(silent)["t"] as? String, "pong")
        XCTAssertTrue(server.activePads().isEmpty)
        try send(silent, ["t": "m", "a": "peek"])

        let anon = try join(token: nil)
        XCTAssertEqual(anon.slot, 1)
        XCTAssertEqual(try join(token: nil).slot, 2)
        XCTAssertEqual(server.occupant(ofSlot: 0), 0)
        XCTAssertFalse(events.contains { if case .message = $0 { return true } else { return false } })
    }

    func testFullWhileTheOnlyFreeSeatIsHeldForItsPhone() throws {
        try startServer(seats: 2, hold: 600)
        _ = try join(token: "tokAAAAAAAA")
        let bo = try join(token: "tokBBBBBBBB")
        leave(bo)

        let cy = try openSocket()
        try send(cy, ["t": "hi", "n": "Cy", "tok": "tokCCCCCCCC"])
        XCTAssertEqual(try receiveJSON(cy)["t"] as? String, "full")
        XCTAssertEqual(server.occupant(ofSlot: 1), 0)

        XCTAssertEqual(try join(token: "tokBBBBBBBB").slot, 1)
    }

    func testLongestIdleReservationIsReleasedOnceTheHoldHasPassed() throws {
        try startServer(seats: 2, hold: 0)
        _ = try join(token: "tokAAAAAAAA")
        let bo = try join(token: "tokBBBBBBBB")
        let boOccupant = server.occupant(ofSlot: 1)
        leave(bo)

        let cy = try join(token: "tokCCCCCCCC")
        XCTAssertEqual(cy.slot, 1)
        let cyOccupant = server.occupant(ofSlot: 1)
        XCTAssertNotEqual(cyOccupant, boOccupant)
        waitUntil { self.seatEvents(slot: 1).count == 3 }
        XCTAssertEqual(seatEvents(slot: 1).last, .connect(slot: 1, occupant: cyOccupant, previousOccupant: boOccupant))

        // Bo's claim is gone: coming back now is a new join, and the table is full.
        let late = try openSocket()
        try send(late, ["t": "hi", "n": "Bo", "tok": "tokBBBBBBBB"])
        XCTAssertEqual(try receiveJSON(late)["t"] as? String, "full")
        XCTAssertEqual(server.occupant(ofSlot: 1), cyOccupant)
    }

    func testNewerConnectionWithTheSameTokenTakesOverItsSeat() throws {
        try startServer()
        _ = try join(token: "tokAAAAAAAA")
        let occupant = server.occupant(ofSlot: 0)

        let newer = try join(token: "tokAAAAAAAA")
        XCTAssertEqual(newer.slot, 0)
        waitUntil { self.seatEvents(slot: 0).count == 3 }
        XCTAssertEqual(seatEvents(slot: 0), [
            .connect(slot: 0, occupant: occupant, previousOccupant: 0),
            .disconnect(slot: 0, occupant: occupant, reserved: true),
            .connect(slot: 0, occupant: occupant, previousOccupant: occupant),
        ])

        // The abandoned socket closing must not empty the seat its successor now holds.
        waitUntil(timeout: 0.3) { false }
        XCTAssertEqual(server.activePads().count, 1)
        XCTAssertTrue(server.sendCustom(slot: 0, jsonPayload: #"{"hand":"ann"}"#, occupant: occupant))
        XCTAssertEqual((try receiveJSON(newer.task)["d"] as? [String: Any])?["hand"] as? String, "ann")
    }

    func testReservedSeatsShareCapacityWithHardwarePads() throws {
        try startServer(seats: 3, hold: 600)
        server.setExtendedPadCount(1)
        let ann = try join(token: "tokAAAAAAAA")
        let bo = try join(token: "tokBBBBBBBB")
        XCTAssertEqual([ann.slot, bo.slot], [1, 2])
        leave(bo)

        // Seat 0 is empty, but one hardware pad leaves room for two phones and Bo still holds a place.
        let cy = try openSocket()
        try send(cy, ["t": "hi", "n": "Cy", "tok": "tokCCCCCCCC"])
        XCTAssertEqual(try receiveJSON(cy)["t"] as? String, "full")
        XCTAssertEqual(try join(token: "tokBBBBBBBB").slot, 2)
    }

    func testClaimOpenSeatReturnsReleasedSlotWithHardwarePads() throws {
        try startServer(seats: 3, hold: 0)
        server.setExtendedPadCount(1)
        let ann = try join(token: "tokAAAAAAAA")
        let bo = try join(token: "tokBBBBBBBB")
        XCTAssertEqual([ann.slot, bo.slot], [1, 2])
        let boOccupant = server.occupant(ofSlot: 2)
        leave(bo)

        // Slot 0 is unheld (reserved capacity for the hardware pad) and slot 2's reservation is releasable.
        // Cy must take the released slot 2, not the unheld slot 0.
        let cy = try join(token: "tokCCCCCCCC")
        XCTAssertEqual(cy.slot, 2)
        let cyOccupant = server.occupant(ofSlot: 2)
        XCTAssertGreaterThan(cyOccupant, boOccupant)
        XCTAssertEqual(server.occupant(ofSlot: 0), 0)
        waitUntil { self.seatEvents(slot: 2).count == 3 }
        XCTAssertEqual(seatEvents(slot: 2).last, .connect(slot: 2, occupant: cyOccupant, previousOccupant: boOccupant))

        // Bo's reservation is gone and the table is full.
        let late = try openSocket()
        try send(late, ["t": "hi", "n": "Bo", "tok": "tokBBBBBBBB"])
        XCTAssertEqual(try receiveJSON(late)["t"] as? String, "full")
        XCTAssertTrue(receiveClosed(late), "server must close socket after full")
    }

    func testFullClosesSocketAndReconnectSeatsWhenSeatOpens() throws {
        try startServer(seats: 1, hold: 0)
        let ann = try join(token: "tokAAAAAAAA")

        let cy = try openSocket()
        try send(cy, ["t": "hi", "n": "Cy", "tok": "tokCCCCCCCC"])
        XCTAssertEqual(try receiveJSON(cy)["t"] as? String, "full")
        XCTAssertTrue(receiveClosed(cy), "server must close the socket after replying full")

        leave(ann)
        let seated = try join(token: "tokCCCCCCCC")
        XCTAssertEqual(seated.slot, 0)
        XCTAssertGreaterThan(server.occupant(ofSlot: 0), 0)
    }

    #if os(macOS)
    func testDefaultPadPagePersistsTokenHandlesStorageErrorsAndTabClaim() throws {
        guard let node = Self.nodeExecutable() else {
            throw XCTSkip("node is not installed; default-pad page check skipped")
        }
        let html = CouchPadServer.renderMobilePadHTML(config: CouchPadConfig())
        let scriptStart = try XCTUnwrap(html.range(of: "<script>")).upperBound
        let scriptEnd = try XCTUnwrap(html.range(of: "</script>", range: scriptStart..<html.endIndex)).lowerBound
        let padScript = String(html[scriptStart..<scriptEnd])
        let probe = #"""
        'use strict';
        const fs = require('fs');
        const vm = require('vm');
        const assert = require('assert');
        const padSrc = fs.readFileSync(process.argv[2], 'utf8');

        function runPage(opts = {}) {
          const store = opts.store || {};
          const sstore = opts.sstore || {};
          const channels = opts.channels || [];
          let t = 0, seq = 0, timers = [], sockets = [];
          const clock = {
            now: () => t,
            setTimeout(fn, ms) { const id = ++seq; timers.push({ id, at: t + Math.max(0, ms || 0), fn }); return id; },
            clearTimeout(id) { timers = timers.filter((x) => x.id !== id); },
            setInterval() { return ++seq; },
            advance(ms) {
              const end = t + ms;
              for (;;) {
                timers.sort((a, b) => a.at - b.at || a.id - b.id);
                const next = timers[0];
                if (!next || next.at > end) break;
                t = next.at;
                timers.shift();
                next.fn();
              }
              t = end;
            }
          };
          const els = {};
          const mkEl = (id) => ({
            id, className: '', textContent: '', offsetWidth: 100,
            style: { transform: '' },
            classList: { add() {}, remove() {} },
            addEventListener() {},
            getBoundingClientRect() { return { left: 0, top: 0, width: 100, height: 100 }; },
            setPointerCapture() {}
          });
          ['dot', 'slot', 'status', 'bar', 'stick', 'knob'].forEach((id) => { els[id] = mkEl(id); });
          class FakeWS {
            constructor(url) { this.url = url; this.readyState = 0; this.sent = []; sockets.push(this); }
            send(d) { this.sent.push(JSON.parse(d)); }
            close() { if (this.readyState === 3) return; this.readyState = 3; if (this.onclose) this.onclose(); }
            open() { this.readyState = 1; if (this.onopen) this.onopen(); }
            recv(o) { if (this.onmessage) this.onmessage({ data: JSON.stringify(o) }); }
          }
          class FakeBC {
            constructor(name) { this.name = name; channels.push(this); }
            postMessage(data) {
              channels.forEach((ch) => { if (ch !== this && ch.name === this.name && ch.onmessage) ch.onmessage({ data }); });
            }
          }
          let randSeed = opts.seed || 3;
          const throwingStorage = {
            getItem() { throw new Error('denied'); },
            setItem() { throw new Error('quota'); }
          };
          const ctx = {
            window: null,
            document: {
              visibilityState: 'visible',
              documentElement: { style: { setProperty() {} } },
              getElementById: (id) => els[id] || mkEl(id),
              querySelectorAll: () => [],
              addEventListener() {}
            },
            location: { protocol: 'http:', host: 'tv.local:7742' },
            navigator: { vibrate: () => true },
            crypto: { getRandomValues: (b) => { for (let i = 0; i < b.length; i++) b[i] = ((i * 17 + randSeed++) & 255); return b; } },
            localStorage: opts.throwStorage ? throwingStorage : { getItem: (k) => (k in store ? store[k] : null), setItem: (k, v) => { store[k] = String(v); } },
            sessionStorage: opts.throwStorage ? throwingStorage : { getItem: (k) => (k in sstore ? sstore[k] : null), setItem: (k, v) => { sstore[k] = String(v); } },
            BroadcastChannel: FakeBC,
            performance: { now: clock.now },
            WebSocket: FakeWS,
            setTimeout: clock.setTimeout,
            clearTimeout: clock.clearTimeout,
            setInterval: clock.setInterval,
            addEventListener() {},
            Uint8Array, Array, Map, JSON, Math, Number, String, parseInt, NaN
          };
          ctx.window = ctx;
          vm.runInNewContext(padSrc, ctx);
          return { clock, sockets, els, store };
        }

        // 1. Replaces invalid stored token, persists valid 32-char hex token, keeps it on full+reconnect and reload.
        const sharedStore = { couchkit_tok_v1: 'bad!' };
        const channels = [];
        const p1 = runPage({ store: sharedStore, channels, seed: 5 });
        p1.sockets[0].open();
        const hi1 = p1.sockets[0].sent[0];
        assert.strictEqual(hi1.t, 'hi');
        assert.ok(/^[0-9a-f]{32}$/.test(hi1.tok), 'replaces invalid stored token: ' + hi1.tok);
        assert.strictEqual(sharedStore.couchkit_tok_v1, hi1.tok, 'persisted in localStorage');
        p1.sockets[0].recv({ t: 'full' });
        p1.sockets[0].close();
        assert.strictEqual(p1.els.status.textContent, 'LOBBY FULL (4/4)');
        p1.clock.advance(1200);
        assert.strictEqual(p1.sockets.length, 2);
        p1.sockets[1].open();
        assert.strictEqual(p1.sockets[1].sent[0].tok, hi1.tok, 'same token after reconnect');

        // 2. Second tab sharing localStorage claims the token and supersedes tab 1 without ping-pong.
        const p2 = runPage({ store: sharedStore, channels, seed: 99 });
        p2.sockets[0].open();
        assert.strictEqual(p2.sockets[0].sent[0].tok, hi1.tok, 'same token after reload/second tab');
        p1.clock.advance(5000);
        assert.strictEqual(p1.sockets.length, 2, 'superseded tab must not reconnect and fight for the seat');

        // 3. Throwing localStorage/sessionStorage (private mode) falls back to in-memory token across reconnects.
        const priv = runPage({ throwStorage: true, seed: 42 });
        priv.sockets[0].open();
        const privTok = priv.sockets[0].sent[0].tok;
        assert.ok(/^[0-9a-f]{32}$/.test(privTok), 'valid in-memory token when storage throws');
        priv.sockets[0].close();
        priv.clock.advance(1200);
        priv.sockets[1].open();
        assert.strictEqual(priv.sockets[1].sent[0].tok, privTok, 'keeps in-memory token across reconnect');
        """#
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("CouchPadDefaultTest-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let scriptURL = dir.appendingPathComponent("default-pad.js")
        let probeURL = dir.appendingPathComponent("probe.js")
        try padScript.write(to: scriptURL, atomically: true, encoding: .utf8)
        try probe.write(to: probeURL, atomically: true, encoding: .utf8)
        let proc = Process()
        proc.executableURL = node
        proc.arguments = [probeURL.path, scriptURL.path]
        let pipe = Pipe()
        proc.standardOutput = pipe
        proc.standardError = pipe
        try proc.run()
        let output = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        proc.waitUntilExit()
        XCTAssertEqual(proc.terminationStatus, 0, "default pad probe failed:\n\(output)")
    }
    #endif

    func testDefaultPadGeneratesPersistedTokenAndKeepsSeatAndNameAcrossReconnect() throws {
        let html = CouchPadServer.renderMobilePadHTML(config: CouchPadConfig())
        XCTAssertTrue(html.contains("couchkit_tok_v1"))
        XCTAssertTrue(html.contains("t: 'hi', n: 'Phone', tok"))
        let token = "9f2c4e0b7a1d4c3e8b6a5f0e1d2c3b4a"

        // End-to-end: default pad with its persisted token keeps seat 1, occupant, name, and lobby READY across reconnect.
        try startServer(seats: 4, hold: 600, recordEvents: false)
        let ctx = try makeShimContext()
        CouchJSBridge.installPadSend(into: ctx, server: server)
        CouchJSBridge.routePadEvents(from: server) { ctx }
        js(ctx, """
        var replaced = 0;
        addEventListener('padreplaced', function () { replaced++; });
        var lobby = CouchKit.createLobby({ title: 't', maxPlayers: 4 });
        lobby.open();
        """)

        let first = try join(token: "tokFirstPhone111")
        let defaultPad = try join(token: token)
        XCTAssertEqual([first.slot, defaultPad.slot], [0, 1])
        let occ = server.occupant(ofSlot: 1)
        waitUntil { self.js(ctx, "CouchKit.padOccupant(1)").toInt32() == Int32(occ) }
        js(ctx, """
        lobby.update([
          { connected: true, index: 0, id: 'P0', remote: true },
          { connected: true, index: 1, id: 'Phone', remote: true }
        ]);
        """)
        try send(defaultPad.task, ["t": "m", "couchLobby": "ready", "name": "Sam", "ready": true])
        waitUntil { self.js(ctx, "lobby.state.seats[1].name === 'Sam' && lobby.state.seats[1].ready").toBool() }

        // Both phones drop (so seat 0 is free ahead of seat 1), then default pad reconnects with its token.
        leave(first)
        leave(defaultPad)
        js(ctx, "lobby.update([]);")

        let reconnected = try join(token: token)
        XCTAssertEqual(reconnected.slot, 1, "default pad must reclaim seat 1, not seat 0")
        XCTAssertEqual(server.occupant(ofSlot: 1), occ)
        waitUntil { self.js(ctx, "CouchKit.padOccupant(1)").toInt32() == Int32(occ) }
        js(ctx, "lobby.update([null, { connected: true, index: 1, id: 'Phone', remote: true }]);")
        XCTAssertEqual(js(ctx, "replaced").toInt32(), 0, "default pad reconnect must not fire padreplaced")
        XCTAssertEqual(js(ctx, "lobby.state.seats[0].slot").toInt32(), 1)
        XCTAssertEqual(js(ctx, "lobby.state.seats[0].name").toString(), "Sam")
        XCTAssertTrue(js(ctx, "lobby.state.seats[0].ready").toBool())
        XCTAssertEqual(js(ctx, "lobby.state.seats[0].occupant").toInt32(), Int32(occ))
    }

    func testStopDropsEveryPhoneAndReservation() throws {
        try startServer()
        _ = try join(token: "tokAAAAAAAA")
        let annOccupant = server.occupant(ofSlot: 0)

        server.stop()
        waitUntil { self.seatEvents(slot: 0).count == 2 }
        XCTAssertEqual(seatEvents(slot: 0).last, .disconnect(slot: 0, occupant: annOccupant, reserved: false))

        server.start()
        waitUntil { self.server.boundHTTPPort != 0 }
        port = server.boundHTTPPort
        try XCTSkipIf(port == 0, "HTTP listener did not restart")
        let cy = try join(token: "tokCCCCCCCC")
        XCTAssertEqual(cy.slot, 0, "Ann's seat is no longer held after a stop")
        let cyOccupant = server.occupant(ofSlot: 0)
        waitUntil { self.seatEvents(slot: 0).count == 3 }
        XCTAssertEqual(seatEvents(slot: 0).last, .connect(slot: 0, occupant: cyOccupant, previousOccupant: annOccupant))
    }

    // MARK: - Guarded sends

    func testGuardedSendIsDroppedForANewOccupant() throws {
        try startServer(seats: 1, hold: 0)
        let ann = try join(token: "tokAAAAAAAA")
        let annOccupant = server.occupant(ofSlot: 0)
        XCTAssertTrue(server.sendCustom(slot: 0, jsonPayload: #"{"hand":"ann"}"#, occupant: annOccupant))
        XCTAssertEqual((try receiveJSON(ann.task)["d"] as? [String: Any])?["hand"] as? String, "ann")

        leave(ann)
        XCTAssertFalse(server.sendCustom(slot: 0, jsonPayload: #"{"hand":"ann"}"#, occupant: annOccupant))

        let cy = try join(token: "tokCCCCCCCC")
        let cyOccupant = server.occupant(ofSlot: 0)
        XCTAssertNotEqual(cyOccupant, annOccupant)
        XCTAssertFalse(server.sendCustom(slot: 0, jsonPayload: #"{"hand":"ann"}"#, occupant: annOccupant))
        XCTAssertFalse(server.sendCustom(slot: 0, jsonPayload: #"{"hand":"ann"}"#, occupant: 0))
        XCTAssertFalse(server.sendCustom(slot: -1, jsonPayload: #"{"hand":"ann"}"#, occupant: cyOccupant))
        XCTAssertTrue(server.sendCustom(slot: 0, jsonPayload: #"{"hand":"cy"}"#, occupant: cyOccupant))
        // The first frame Cy ever receives is its own hand: nothing addressed to Ann got through.
        XCTAssertEqual((try receiveJSON(cy.task)["d"] as? [String: Any])?["hand"] as? String, "cy")
    }

    func testGameIsToldWhenTheOccupantChangesAndItsGuardedSendIsDropped() throws {
        try startServer(seats: 1, hold: 0, recordEvents: false)
        let ctx = try makeShimContext()
        CouchJSBridge.installPadSend(into: ctx, server: server)
        CouchJSBridge.routePadEvents(from: server) { ctx }
        js(ctx, """
        var seatLog = [], messages = [];
        ['padconnect', 'paddisconnect', 'padreplaced'].forEach(function (type) {
          addEventListener(type, function (e) { seatLog.push(e); });
        });
        CouchKit.onPadMessage(function (slot, data, raw, occupant) { messages.push({ slot: slot, occupant: occupant, a: data.a }); });
        """)

        let ann = try join(token: "tokAAAAAAAA")
        let annOccupant = server.occupant(ofSlot: 0)
        try send(ann.task, ["t": "m", "a": "claim"])
        waitUntil { self.js(ctx, "messages.length").toInt32() == 1 }
        XCTAssertEqual(js(ctx, "seatLog.length").toInt32(), 1)
        XCTAssertTrue(js(ctx, "seatLog[0].type === 'padconnect' && seatLog[0].slot === 0 && seatLog[0].occupant === \(annOccupant)").toBool())
        XCTAssertTrue(js(ctx, "seatLog[0].previousOccupant === 0 && seatLog[0].replaced === false").toBool())
        XCTAssertEqual(js(ctx, "messages[0].occupant").toInt32(), Int32(annOccupant))
        XCTAssertEqual(js(ctx, "CouchKit.padOccupant(0)").toInt32(), Int32(annOccupant))

        XCTAssertTrue(js(ctx, "var dealtTo = messages[0].occupant; CouchKit.sendToPad(0, { hand: 'ann' }, { occupant: dealtTo })").toBool())
        XCTAssertEqual((try receiveJSON(ann.task)["d"] as? [String: Any])?["hand"] as? String, "ann")

        leave(ann)
        let cy = try join(token: "tokCCCCCCCC")
        let cyOccupant = server.occupant(ofSlot: 0)
        waitUntil { self.js(ctx, "seatLog.length").toInt32() == 4 }
        XCTAssertEqual(js(ctx, "seatLog.map(function (e) { return e.type; }).join(',')").toString(),
                       "padconnect,paddisconnect,padreplaced,padconnect")
        XCTAssertTrue(js(ctx, "seatLog[1].reserved === true && seatLog[1].occupant === dealtTo").toBool())
        XCTAssertTrue(js(ctx, "seatLog[2].slot === 0 && seatLog[2].previousOccupant === dealtTo && seatLog[2].occupant === \(cyOccupant)").toBool())
        XCTAssertTrue(js(ctx, "seatLog[3].replaced === true && seatLog[3].occupant === \(cyOccupant)").toBool())

        XCTAssertFalse(js(ctx, "CouchKit.sendToPad(0, { hand: 'ann' }, { occupant: dealtTo })").toBool())
        XCTAssertTrue(js(ctx, "CouchKit.sendToPad(0, { hand: 'cy' }, { occupant: seatLog[3].occupant })").toBool())
        XCTAssertEqual((try receiveJSON(cy.task)["d"] as? [String: Any])?["hand"] as? String, "cy")
    }

    func testSeatEventsMapToShimEvents() {
        let first = CouchJSBridge.shimEvents(for: .connect(slot: 2, occupant: 5, previousOccupant: 0))
        XCTAssertEqual(first.map(\.name), ["padconnect"])
        XCTAssertEqual(first[0].payload["replaced"] as? Bool, false)

        let resumed = CouchJSBridge.shimEvents(for: .connect(slot: 2, occupant: 5, previousOccupant: 5))
        XCTAssertEqual(resumed.map(\.name), ["padconnect"])

        let replaced = CouchJSBridge.shimEvents(for: .connect(slot: 2, occupant: 6, previousOccupant: 5))
        XCTAssertEqual(replaced.map(\.name), ["padreplaced", "padconnect"])
        XCTAssertEqual(replaced[0].payload["type"] as? String, "padreplaced")
        XCTAssertEqual(replaced[0].payload["previousOccupant"] as? Int, 5)
        XCTAssertEqual(replaced[1].payload["replaced"] as? Bool, true)

        let dropped = CouchJSBridge.shimEvents(for: .disconnect(slot: 1, occupant: 4, reserved: true))
        XCTAssertEqual(dropped.map(\.name), ["paddisconnect"])
        XCTAssertEqual(dropped[0].payload["reserved"] as? Bool, true)

        let message = CouchJSBridge.shimEvents(for: .message(slot: 1, occupant: 4, raw: "{}"))
        XCTAssertEqual(message.map(\.name), ["padmessage"])
        XCTAssertEqual(message[0].payload["occupant"] as? Int, 4)
    }

    // MARK: - Shim

    func testSendToPadWithoutASeatSendsNothing() throws {
        let ctx = try makeShimContext()
        var sends: [Int] = []
        let sendFn: @convention(block) (Int, String) -> Void = { slot, _ in sends.append(slot) }
        ctx.setObject(sendFn, forKeyedSubscript: "__CK_PAD_SEND" as NSString)

        let results = js(ctx, """
        [null, undefined, NaN, 'north', '', {}, true].map(function (slot) { return CouchKit.sendToPad(slot, { hand: 1 }); }).join(',')
        """).toString()
        XCTAssertEqual(results, "false,false,false,false,false,false,false")
        XCTAssertEqual(sends, [])

        js(ctx, "CouchKit.sendToPad(0, {}); CouchKit.sendToPad(2, {}); CouchKit.sendToPad('3', {}); CouchKit.sendToPad(1.9, {}); CouchKit.sendToPad(-1, {});")
        XCTAssertEqual(sends, [0, 2, 3, 1, -1])
    }

    func testGuardedSendGoesThroughTheHostGuardAndFailsClosedWithoutIt() throws {
        let ctx = try makeShimContext()
        var plain: [Int] = []
        var guarded: [[Int]] = []
        let sendFn: @convention(block) (Int, String) -> Void = { slot, _ in plain.append(slot) }
        ctx.setObject(sendFn, forKeyedSubscript: "__CK_PAD_SEND" as NSString)

        XCTAssertFalse(js(ctx, "CouchKit.sendToPad(1, { hand: 1 }, { occupant: 7 })").toBool())
        XCTAssertEqual(js(ctx, "CouchKit.padOccupant(1)").toInt32(), 0)

        let sendToFn: @convention(block) (Int, String, Int) -> Bool = { slot, _, occupant in
            guarded.append([slot, occupant])
            return occupant == 7
        }
        ctx.setObject(sendToFn, forKeyedSubscript: "__CK_PAD_SEND_TO" as NSString)
        XCTAssertTrue(js(ctx, "CouchKit.sendToPad(1, { hand: 1 }, { occupant: 7 })").toBool())
        XCTAssertFalse(js(ctx, "CouchKit.sendToPad(1, { hand: 1 }, { occupant: 8 })").toBool())
        XCTAssertEqual(guarded, [[1, 7], [1, 8]])

        // A guard that names nobody, or a broadcast, never reaches the host.
        XCTAssertFalse(js(ctx, "CouchKit.sendToPad(1, { hand: 1 }, { occupant: undefined })").toBool())
        XCTAssertFalse(js(ctx, "CouchKit.sendToPad(1, { hand: 1 }, { occupant: 0 })").toBool())
        XCTAssertFalse(js(ctx, "CouchKit.sendToPad(-1, { hand: 1 }, { occupant: 7 })").toBool())
        XCTAssertEqual(guarded.count, 2)
        XCTAssertEqual(plain, [])
    }

    func testReplacedSeatDropsThePreviousPlayersProfileAndReadyState() throws {
        let ctx = try makeShimContext()
        js(ctx, """
        var lobby = CouchKit.createLobby({ title: 't', maxPlayers: 4 });
        var pads = [null, null, { connected: true, index: 2, id: 'P', remote: true }];
        lobby.open();
        lobby.update(pads);
        __CK_DISPATCH('padmessage', { type: 'padmessage', slot: 2, raw: JSON.stringify({ type: 'couchkit:profile', name: 'Ann', color: '#5ce1ff' }) });
        __CK_DISPATCH('padmessage', { type: 'padmessage', slot: 2, raw: JSON.stringify({ couchLobby: 'ready', name: 'Ann', ready: true }) });
        """)
        XCTAssertEqual(js(ctx, "CouchKit.getPadProfile(2).name").toString(), "Ann")
        XCTAssertTrue(js(ctx, "lobby.state.seats[0].ready && lobby.state.canStart").toBool())

        js(ctx, """
        __CK_DISPATCH('padreplaced', { type: 'padreplaced', slot: 2, occupant: 9, previousOccupant: 4 });
        lobby.update(pads);
        """)
        XCTAssertTrue(js(ctx, "CouchKit.getPadProfile(2) === null").toBool())
        XCTAssertEqual(js(ctx, "lobby.state.seats[0].name").toString(), "Player 1")
        XCTAssertFalse(js(ctx, "lobby.state.seats[0].ready").toBool())
        XCTAssertFalse(js(ctx, "lobby.state.canStart").toBool())
        XCTAssertTrue(js(ctx, "lobby.state.seats[0].remote").toBool())
        XCTAssertEqual(js(ctx, "lobby.state.seats[0].occupant").toInt32(), 9)
    }

    func testLobbyOccupantBindingDoesNotRaceAheadOfPadReplaced() throws {
        let ctx = try makeShimContext()
        var liveOccupant = 1
        let occupantFn: @convention(block) (Int) -> Int = { slot in
            slot == 2 ? liveOccupant : 0
        }
        let sendToFn: @convention(block) (Int, String, Int) -> Bool = { slot, _, occupant in
            slot == 2 && occupant == liveOccupant
        }
        ctx.setObject(occupantFn, forKeyedSubscript: "__CK_PAD_OCCUPANT" as NSString)
        ctx.setObject(sendToFn, forKeyedSubscript: "__CK_PAD_SEND_TO" as NSString)

        js(ctx, """
        var startedRoster = null;
        var pads = [null, null, { connected: true, index: 2, id: 'P', remote: true }];
        var lobby = CouchKit.createLobby({
          title: 't', maxPlayers: 4, fillBots: false,
          settings: [{ key: 'mode', label: 'Mode', options: ['A', 'B'] }],
          onStart: function (r) { startedRoster = r; }
        });
        var watcher = CouchKit.createLobby({ title: 'w', maxPlayers: 4, fillBots: false });
        lobby.open();
        watcher.open();
        __CK_DISPATCH('padconnect', { type: 'padconnect', slot: 2, occupant: 1, previousOccupant: 0, replaced: false });
        lobby.update(pads);
        watcher.update(pads);
        __CK_DISPATCH('padmessage', { type: 'padmessage', slot: 2, occupant: 1, raw: JSON.stringify({ type: 'couchkit:profile', name: 'Ann', color: '#5ce1ff' }) });
        __CK_DISPATCH('padmessage', { type: 'padmessage', slot: 2, occupant: 1, raw: JSON.stringify({ couchLobby: 'ready', name: 'Ann', ready: true }) });
        """)
        XCTAssertEqual(js(ctx, "lobby.state.seats[0].occupant").toInt32(), 1)
        XCTAssertEqual(js(ctx, "lobby.state.seats[0].name").toString(), "Ann")
        XCTAssertTrue(js(ctx, "lobby.state.seats[0].ready").toBool())

        // Simulate seat replacement on the pad server queue BEFORE `padreplaced` is delivered on main queue:
        // synchronous __CK_PAD_OCCUPANT(2) already returns Cy (2).
        liveOccupant = 2
        js(ctx, """
        lobby.update(pads);
        lobby.setSetting('mode', 'B');
        watcher.update(pads);
        // Even a freshly opened lobby must pair Ann's pending profile with occupant 1, not Cy (2).
        var lateLobby = CouchKit.createLobby({ title: 'late', maxPlayers: 4, fillBots: false });
        lateLobby.open();
        lateLobby.update(pads);
        """)
        XCTAssertEqual(js(ctx, "lobby.state.seats[0].occupant").toInt32(), 1, "rebuildSeats must not bind Ann's READY seat to Cy")
        XCTAssertEqual(js(ctx, "lateLobby.state.seats[0].occupant").toInt32(), 1, "new lobby must bind from ordered event stream")

        // Starting during the race window hands the game Ann's occupant (1), so guarded sends fail closed against Cy (2).
        js(ctx, "lobby.start();")
        XCTAssertEqual(js(ctx, "startedRoster[0].occupant").toInt32(), 1)
        XCTAssertFalse(js(ctx, "CouchKit.sendToPad(2, { hand: 'ann' }, { occupant: startedRoster[0].occupant })").toBool())

        // Once padreplaced + padconnect arrive, the still-open lobby resets to unready and binds Cy (2).
        js(ctx, """
        __CK_DISPATCH('padreplaced', { type: 'padreplaced', slot: 2, occupant: 2, previousOccupant: 1 });
        __CK_DISPATCH('padconnect', { type: 'padconnect', slot: 2, occupant: 2, previousOccupant: 1, replaced: true });
        watcher.update(pads);
        """)
        XCTAssertEqual(js(ctx, "watcher.state.seats[0].occupant").toInt32(), 2)
        XCTAssertEqual(js(ctx, "watcher.state.seats[0].name").toString(), "Player 1")
        XCTAssertFalse(js(ctx, "watcher.state.seats[0].ready").toBool())

        // A stale message from occupant 1 cannot overwrite Cy's seat or trigger host start.
        js(ctx, """
        __CK_DISPATCH('padmessage', { type: 'padmessage', slot: 2, occupant: 1, raw: JSON.stringify({ couchLobby: 'ready', name: 'Ann', ready: true }) });
        """)
        XCTAssertEqual(js(ctx, "watcher.state.seats[0].name").toString(), "Player 1")
        XCTAssertFalse(js(ctx, "watcher.state.seats[0].ready").toBool())

        // Cy's own ready message binds cleanly and guarded send succeeds.
        js(ctx, """
        __CK_DISPATCH('padmessage', { type: 'padmessage', slot: 2, occupant: 2, raw: JSON.stringify({ couchLobby: 'ready', name: 'Cy', ready: true }) });
        """)
        XCTAssertEqual(js(ctx, "watcher.state.seats[0].name").toString(), "Cy")
        XCTAssertTrue(js(ctx, "watcher.state.seats[0].ready").toBool())
        XCTAssertEqual(js(ctx, "watcher.state.seats[0].occupant").toInt32(), 2)
        XCTAssertTrue(js(ctx, "CouchKit.sendToPad(2, { hand: 'cy' }, { occupant: watcher.state.seats[0].occupant })").toBool())
    }

    func testClosedLobbyKeepsProfileFromPhoneJoiningBeforeOpen() throws {
        let ctx = try makeShimContext()
        js(ctx, """
        var lobby = CouchKit.createLobby({ title: 't', maxPlayers: 4 });
        var pads = [null, null, { connected: true, index: 2, id: 'P', remote: true }];
        __CK_DISPATCH('padconnect', { type: 'padconnect', slot: 2, occupant: 4, previousOccupant: 0, replaced: false });
        __CK_DISPATCH('padmessage', { type: 'padmessage', slot: 2, occupant: 4, raw: JSON.stringify({ type: 'couchkit:profile', name: 'Ann', color: '#5ce1ff' }) });
        lobby.open();
        lobby.update(pads);
        """)
        XCTAssertEqual(js(ctx, "lobby.state.seats[0].name").toString(), "Ann")
        XCTAssertEqual(js(ctx, "lobby.state.seats[0].color").toString(), "#5ce1ff")
        XCTAssertEqual(js(ctx, "lobby.state.seats[0].occupant").toInt32(), 4)
    }

    func testDisconnectedSeatDoesNotLeakPreviousProfileBeforePadReplaced() throws {
        let ctx = try makeShimContext()
        js(ctx, """
        var pads = [null, null, { connected: true, index: 2, id: 'P', remote: true }];
        __CK_DISPATCH('padconnect', { type: 'padconnect', slot: 2, occupant: 4, previousOccupant: 0, replaced: false });
        __CK_DISPATCH('padmessage', { type: 'padmessage', slot: 2, occupant: 4, raw: JSON.stringify({ type: 'couchkit:profile', name: 'Ann', color: '#5ce1ff' }) });
        __CK_DISPATCH('paddisconnect', { type: 'paddisconnect', slot: 2, occupant: 4, reserved: true });
        // New lobby opens when getGamepads() already shows the replacement phone before padreplaced arrives.
        var lobby = CouchKit.createLobby({ title: 't', maxPlayers: 4 });
        lobby.open();
        lobby.update(pads);
        """)
        XCTAssertEqual(js(ctx, "lobby.state.seats[0].occupant").toInt32(), 0)
        XCTAssertEqual(js(ctx, "lobby.state.seats[0].name").toString(), "Player 1", "must not show Ann's profile on an occupant-0 seat")
    }

    // MARK: - Framing

    func testFrameEncoderPicksTheLengthFormForThePayloadSize() {
        let cases: [(size: Int, header: [UInt8])] = [
            (0, [0x81, 0]),
            (125, [0x81, 125]),
            (126, [0x81, 126, 0x00, 0x7E]),
            (65_535, [0x81, 126, 0xFF, 0xFF]),
            (65_536, [0x81, 127, 0, 0, 0, 0, 0, 0x01, 0x00, 0x00]),
            (70_000, [0x81, 127, 0, 0, 0, 0, 0, 0x01, 0x11, 0x70]),
        ]
        for (size, header) in cases {
            let payload = Data((0..<size).map { UInt8(truncatingIfNeeded: $0) })
            let frame = CouchPadServer.encodeWSFrame(opcode: 0x1, payload: payload)
            XCTAssertEqual(Array(frame.prefix(header.count)), header, "header for \(size) bytes")
            XCTAssertEqual(frame.count, header.count + size)
            XCTAssertEqual(frame.suffix(size), payload)
        }
    }

    func testFrameOver64KiBReachesAWebSocketClientIntact() throws {
        try startServer()
        let ann = try join(token: "tokAAAAAAAA")
        let big = String(repeating: "x", count: 69_000) + "END"
        server.sendCustom(slot: 0, jsonPayload: "\"\(big)\"")
        let frame = try receiveJSON(ann.task)
        XCTAssertEqual(frame["t"] as? String, "m")
        XCTAssertEqual(frame["d"] as? String, big)

        // The connection is still in sync after the large frame.
        try send(ann.task, ["t": "ping"])
        XCTAssertEqual(try receiveJSON(ann.task)["t"] as? String, "pong")
    }

    // MARK: - Helpers

    private func startServer(seats: Int = 4, hold: TimeInterval = 600, recordEvents: Bool = true) throws {
        let config = CouchPadConfig(
            queueLabel: "couchkit.tests.pad-seats",
            httpPort: UInt16.random(in: 41000...48999),
            maxSeats: seats,
            seatHoldSeconds: hold
        )
        server = CouchPadServer(config: config)
        if recordEvents {
            server.onEvent = { [weak self] event in self?.events.append(event) }
        }
        server.start()
        waitUntil { self.server.boundHTTPPort != 0 }
        port = server.boundHTTPPort
        try XCTSkipIf(port == 0, "HTTP listener never became ready")
        let sessionConfig = URLSessionConfiguration.ephemeral
        sessionConfig.httpMaximumConnectionsPerHost = 32
        session = URLSession(configuration: sessionConfig)
    }

    private func seatEvents(slot: Int) -> [CouchPadEvent] {
        events.filter {
            switch $0 {
            case let .connect(s, _, _), let .disconnect(s, _, _): return s == slot
            case .message: return false
            }
        }
    }

    private func waitUntil(timeout: TimeInterval = 5, _ condition: () -> Bool) {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition() && Date() < deadline {
            RunLoop.current.run(until: Date().addingTimeInterval(0.002))
        }
    }

    private func openSocket() throws -> URLSessionWebSocketTask {
        let task = session.webSocketTask(with: try XCTUnwrap(URL(string: "ws://127.0.0.1:\(port)/ws")))
        task.resume()
        sockets.append(task)
        return task
    }

    /// Opens a socket, says `hi`, and returns the 0-based seat from the `ok` reply.
    private func join(token: String?, file: StaticString = #filePath, line: UInt = #line) throws -> (task: URLSessionWebSocketTask, slot: Int) {
        let task = try openSocket()
        var hello: [String: Any] = ["t": "hi", "n": "Phone"]
        if let token = token { hello["tok"] = token }
        try send(task, hello)
        let reply = try receiveJSON(task)
        XCTAssertEqual(reply["t"] as? String, "ok", file: file, line: line)
        return (task, ((reply["slot"] as? Int) ?? 0) - 1)
    }

    private func leave(_ phone: (task: URLSessionWebSocketTask, slot: Int)) {
        phone.task.cancel(with: .normalClosure, reason: nil)
        waitUntil { self.server.occupant(ofSlot: phone.slot) == 0 }
        XCTAssertEqual(server.occupant(ofSlot: phone.slot), 0)
    }

    private func send(_ task: URLSessionWebSocketTask, _ obj: [String: Any]) throws {
        let text = String(decoding: try JSONSerialization.data(withJSONObject: obj), as: UTF8.self)
        let sent = expectation(description: "ws send")
        task.send(.string(text)) { _ in sent.fulfill() }
        wait(for: [sent], timeout: 5)
    }

    private func receiveJSON(_ task: URLSessionWebSocketTask) throws -> [String: Any] {
        let got = expectation(description: "ws receive")
        var text = ""
        task.receive { result in
            if case .success(.string(let s)) = result { text = s }
            got.fulfill()
        }
        wait(for: [got], timeout: 5)
        return (try JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any]) ?? [:]
    }

    private func receiveClosed(_ task: URLSessionWebSocketTask) -> Bool {
        let got = expectation(description: "ws close")
        var closed = false
        task.receive { result in
            if case .failure = result { closed = true }
            got.fulfill()
        }
        wait(for: [got], timeout: 5)
        return closed
    }

    #if os(macOS)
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

    private func makeShimContext() throws -> JSContext {
        let ctx = JSContext()!
        jsExceptions = []
        ctx.exceptionHandler = { [weak self] _, exc in
            self?.jsExceptions.append(exc?.toString() ?? "unknown")
        }
        let engine = CouchCanvasEngine()
        engine.install(into: ctx)
        self.engine = engine
        ctx.evaluateScript(try XCTUnwrap(CouchKitResources.loadBundledShim()))
        XCTAssertEqual(jsExceptions, [], "Shim evaluation raised exceptions")
        return ctx
    }

    @discardableResult
    private func js(_ ctx: JSContext, _ script: String, file: StaticString = #filePath, line: UInt = #line) -> JSValue {
        let before = jsExceptions.count
        let value = ctx.evaluateScript(script)!
        if jsExceptions.count > before {
            XCTFail("JS exception: \(jsExceptions[before...].joined(separator: "; "))", file: file, line: line)
            jsExceptions.removeSubrange(before...)
        }
        return value
    }
}
