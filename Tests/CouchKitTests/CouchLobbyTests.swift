import XCTest
import JavaScriptCore
@testable import CouchKit

/// Covers `CouchKit.createLobby(opts)` in couchkit-shim.js plus the matching `'lobby'` phone widget
/// in couchkit-phone.js. The TV side is exercised through a real JSC context with the Canvas2D engine
/// installed (so `lobby.draw` writes into a real IOSurface); the phone widget is checked for its
/// bundled source and, on macOS, run through a Node DOM-mock harness that matches `CouchPhoneUITests`.
final class CouchLobbyTests: XCTestCase {
    private var ctx: JSContext!
    private var engine: CouchCanvasEngine!
    private var exceptions: [String] = []
    private var sends: [(slot: Int, json: String)] = []
    private var menuExits: [Bool] = []
    private var foley: [String] = []

    override func setUpWithError() throws {
        ctx = JSContext()!
        exceptions = []
        sends = []
        menuExits = []
        foley = []
        ctx.exceptionHandler = { [weak self] _, exc in
            self?.exceptions.append(exc?.toString() ?? "unknown")
        }
        engine = CouchCanvasEngine(prefersIOSurface: true)
        engine.install(into: ctx)

        let padSendFn: @convention(block) (Int, String) -> Void = { [weak self] slot, raw in
            self?.sends.append((slot, raw))
        }
        ctx.setObject(padSendFn, forKeyedSubscript: "__CK_PAD_SEND" as NSString)

        let menuExitFn: @convention(block) (Bool) -> Void = { [weak self] on in
            self?.menuExits.append(on)
        }
        ctx.setObject(menuExitFn, forKeyedSubscript: "__CK_SET_MENU_EXITS" as NSString)

        let foleyFn: @convention(block) (String) -> Void = { [weak self] name in
            self?.foley.append(name)
        }
        ctx.setObject(foleyFn, forKeyedSubscript: "__CK_PLAY_FOLEY" as NSString)

        let padUrlFn: @convention(block) () -> String = { "http://10.0.0.5:7742/pad" }
        ctx.setObject(padUrlFn, forKeyedSubscript: "__CK_PAD_URL" as NSString)

        ctx.evaluateScript(try XCTUnwrap(CouchKitResources.loadBundledShim()))
        XCTAssertEqual(exceptions, [], "Shim evaluation raised exceptions")
    }

    override func tearDown() {
        ctx = nil
        engine = nil
    }

    @discardableResult
    private func js(_ script: String, file: StaticString = #filePath, line: UInt = #line) -> JSValue {
        let before = exceptions.count
        let v = ctx.evaluateScript(script)!
        if exceptions.count > before {
            XCTFail("JS exception: \(exceptions[before...].joined(separator: "; "))", file: file, line: line)
            exceptions.removeSubrange(before...)
        }
        return v
    }

    // MARK: - createLobby

    func testInitialStateMatchesOptions() {
        js("""
        var L = CouchKit.createLobby({
          title: 'Card Night',
          subtitle: 'For 2 to 4 players',
          minPlayers: 2,
          maxPlayers: 4,
          settings: [{ key: 'mode', label: 'Mode', options: ['Easy', 'Hard'] }]
        });
        """)
        XCTAssertEqual(js("L.state.title").toString(), "Card Night")
        XCTAssertEqual(js("L.state.subtitle").toString(), "For 2 to 4 players")
        XCTAssertFalse(js("L.state.open").toBool())
        XCTAssertFalse(js("L.state.canStart").toBool())
        XCTAssertEqual(js("L.state.humanCount").toInt32(), 0)
        XCTAssertEqual(js("L.state.seats.length").toInt32(), 4)
        XCTAssertEqual(js("L.state.seats[0].kind").toString(), "open")
        XCTAssertEqual(js("L.state.settings.mode").toString(), "Easy")
    }

    func testOpenSetsMenuExitAndMarksOpen() {
        js("var L = CouchKit.createLobby({ title: 't' }); L.open();")
        XCTAssertTrue(js("L.state.open").toBool())
        XCTAssertEqual(menuExits, [true])
    }

    func testCloseLeavesLobbyWithoutStarting() {
        js("""
        var fired = 0;
        var L = CouchKit.createLobby({ title: 't', onStart: function() { fired++; } });
        L.open();
        L.close();
        """)
        XCTAssertFalse(js("L.state.open").toBool())
        XCTAssertEqual(js("fired").toInt32(), 0)
        XCTAssertEqual(menuExits, [true, false], "close must restore setMenuExitsApp(false)")
    }

    func testDefaultLobbyAcceptsSiriRemoteSelectCyclesSettingsAndStarts() {
        js("""
        var started = null;
        var L = CouchKit.createLobby({
          title: 'Party',
          maxPlayers: 4,
          minPlayers: 1,
          settings: [{ key: 'mode', label: 'Mode', options: ['Easy', 'Hard'] }],
          onStart: function(roster, settings) { started = { roster: roster, settings: settings }; }
        });
        L.open();
        L.update([
          { connected: true, index: 0, id: 'Siri Remote', remote: false, isMicroGamepad: true, style: 'siri', axes: [0,0,0,0], buttons: [] }
        ]);
        """)
        XCTAssertEqual(js("L.state.humanCount").toInt32(), 1)
        XCTAssertEqual(js("L.state.readyCount").toInt32(), 1)
        XCTAssertTrue(js("L.state.canStart").toBool())
        XCTAssertFalse(js("L.state.seats[0].remote").toBool())
        XCTAssertEqual(js("L.state.seats[0].slot").toInt32(), 0)

        // Focus moves up to the setting row; Select cycles it, Down returns to START, Select launches match.
        js("""
        L.handleInput('up');
        L.handleInput('select');
        L.handleInput('down');
        L.handleInput('select');
        """)
        XCTAssertEqual(js("started.settings.mode").toString(), "Hard")
        XCTAssertEqual(js("started.roster.length").toInt32(), 4)
        XCTAssertEqual(js("started.roster[0].kind").toString(), "human")
        XCTAssertEqual(js("started.roster[0].slot").toInt32(), 0)
    }

    func testSiriRemoteToPhoneSeatHandoffDoesNotLeakReadyOrProfile() {
        js("""
        var L = CouchKit.createLobby({ title: 'Card Night', maxPlayers: 4, minPlayers: 1 });
        L.open();
        // 1. Siri Remote alone at index 0.
        L.update([
          { connected: true, index: 0, id: 'Siri Remote', remote: false, isMicroGamepad: true, style: 'siri', axes: [0,0,0,0], buttons: [] }
        ]);
        """)
        XCTAssertEqual(js("L.state.humanCount").toInt32(), 1)
        XCTAssertTrue(js("L.state.seats[0].ready").toBool())
        XCTAssertFalse(js("L.state.seats[0].remote").toBool())

        // 2. Phone joins server slot 0 (index 0) and Siri Remote shifts to index 1.
        js("""
        __CK_DISPATCH('padconnect', { type: 'padconnect', slot: 0, occupant: 1, previousOccupant: 0, replaced: false });
        L.update([
          { connected: true, index: 0, id: 'Phone (Ann)', remote: true, isMicroGamepad: false, style: 'phone', axes: [0,0,0,0], buttons: [] },
          { connected: true, index: 1, id: 'Siri Remote', remote: false, isMicroGamepad: true, style: 'siri', axes: [0,0,0,0], buttons: [] }
        ]);
        """)
        XCTAssertEqual(js("L.state.humanCount").toInt32(), 2)
        XCTAssertTrue(js("L.state.seats[0].remote").toBool(), "phone must take seat 0 as remote")
        XCTAssertFalse(js("L.state.seats[0].ready").toBool(), "joining phone must not inherit Siri Remote ready:true")
        XCTAssertEqual(js("L.state.seats[0].occupant").toInt32(), 1)
        XCTAssertFalse(js("L.state.seats[1].remote").toBool())
        XCTAssertTrue(js("L.state.seats[1].ready").toBool())
        XCTAssertEqual(js("L.state.seats[1].occupant").toInt32(), 0)

        // 3. Phone sets profile + READY, then drops so Siri Remote moves back into index 0.
        js("""
        __CK_DISPATCH('padmessage', { type: 'padmessage', slot: 0, occupant: 1, raw: JSON.stringify({ type: 'couchkit:profile', name: 'Ann', color: '#5ce1ff' }) });
        __CK_DISPATCH('padmessage', { type: 'padmessage', slot: 0, occupant: 1, raw: JSON.stringify({ couchLobby: 'ready', name: 'Ann', color: '#5ce1ff', ready: true }) });
        __CK_DISPATCH('paddisconnect', { type: 'paddisconnect', slot: 0, occupant: 1, reserved: true });
        L.update([
          { connected: true, index: 0, id: 'Siri Remote', remote: false, isMicroGamepad: true, style: 'siri', axes: [0,0,0,0], buttons: [] }
        ]);
        """)
        XCTAssertEqual(js("L.state.humanCount").toInt32(), 1)
        XCTAssertFalse(js("L.state.seats[0].remote").toBool(), "Siri Remote must not inherit phone remote:true")
        XCTAssertEqual(js("L.state.seats[0].name").toString(), "Player 1", "Siri Remote must not inherit Ann's phone name")
        XCTAssertEqual(js("L.state.seats[0].occupant").toInt32(), 0)
        XCTAssertTrue(js("L.state.seats[0].ready").toBool())

        // 4. Phone reconnects on slot 0 -> Ann's profile and READY state are preserved.
        js("""
        __CK_DISPATCH('padconnect', { type: 'padconnect', slot: 0, occupant: 1, previousOccupant: 1, replaced: false });
        L.update([
          { connected: true, index: 0, id: 'Phone (Ann)', remote: true, isMicroGamepad: false, style: 'phone', axes: [0,0,0,0], buttons: [] },
          { connected: true, index: 1, id: 'Siri Remote', remote: false, isMicroGamepad: true, style: 'siri', axes: [0,0,0,0], buttons: [] }
        ]);
        """)
        XCTAssertEqual(js("L.state.seats[0].name").toString(), "Ann")
        XCTAssertEqual(js("L.state.seats[0].color").toString(), "#5ce1ff")
        XCTAssertTrue(js("L.state.seats[0].ready").toBool())
        XCTAssertEqual(js("L.state.seats[0].occupant").toInt32(), 1)
    }

    func testIgnoreMicroGamepadsKeepsDualSenseAsPlayerOne() {
        js("""
        var L = CouchKit.createLobby({ title: 'FPS', maxPlayers: 4, ignoreMicroGamepads: true });
        L.open();
        L.update([
          { connected: true, index: 0, id: 'Siri Remote', remote: false, isMicroGamepad: true, style: 'siri', axes: [0,0,0,0], buttons: [] },
          { connected: true, index: 1, id: 'DualSense', remote: false, isMicroGamepad: false, style: 'ps', axes: [0,0,0,0], buttons: [] }
        ]);
        """)
        XCTAssertEqual(js("L.state.humanCount").toInt32(), 1)
        XCTAssertEqual(js("L.state.seats[0].kind").toString(), "human")
        XCTAssertEqual(js("L.state.seats[0].slot").toInt32(), 1)
        XCTAssertEqual(js("L.state.seats[1].kind").toString(), "open")
    }

    func testSettingsCycling() {
        js("""
        var changes = [];
        var L = CouchKit.createLobby({
          title: 't',
          settings: [{ key: 'mode', label: 'Mode', options: ['Easy', 'Normal', 'Hard'], value: 'Normal' }],
          onChange: function(s) { changes.push(s.settings.mode); }
        });
        L.open();
        L.cycleSetting('mode', 1);
        L.cycleSetting('mode', 1);
        L.cycleSetting('mode', -1);
        L.setSetting('mode', 'Easy');
        L.setSetting('mode', 'Insane');
        """)
        XCTAssertEqual(js("L.state.settings.mode").toString(), "Easy")
        // Normal -> Hard (+1) -> Easy (+1, wraps) -> Hard (-1, wraps) -> Easy (set) -> Easy (invalid set ignored).
        XCTAssertEqual(js("changes.join(',')").toString(), "Normal,Hard,Easy,Hard,Easy")
    }

    func testPadMessageReadyPopulatesSeatAndEnablesStart() {
        js("""
        var L = CouchKit.createLobby({ title: 't', maxPlayers: 4, minPlayers: 1 });
        L.open();
        L.update([null, null, { connected: true, index: 2, id: 'P', remote: true }]);
        __CK_DISPATCH('padmessage', { type: 'padmessage', slot: 2, raw: JSON.stringify({
          couchLobby: 'ready', name: 'Jay', color: '#5ce1ff', ready: true
        })});
        """)
        XCTAssertEqual(js("L.state.humanCount").toInt32(), 1)
        XCTAssertEqual(js("L.state.readyCount").toInt32(), 1)
        XCTAssertTrue(js("L.state.canStart").toBool())
        let seatIdx = js("L.state.seats.findIndex(function(s){return s.kind==='human';})").toInt32()
        XCTAssertGreaterThanOrEqual(seatIdx, 0)
        XCTAssertEqual(js("L.state.seats[\(seatIdx)].name").toString(), "Jay")
        XCTAssertEqual(js("L.state.seats[\(seatIdx)].color").toString(), "#5ce1ff")
        XCTAssertTrue(js("L.state.seats[\(seatIdx)].ready").toBool())
        XCTAssertEqual(js("L.state.seats[\(seatIdx)].slot").toInt32(), 2)
    }

    func testPadMessageNameAndColorUpdates() {
        js("""
        var L = CouchKit.createLobby({ title: 't' });
        L.open();
        L.update([{ connected: true, index: 0, id: 'P', remote: true }]);
        __CK_DISPATCH('padmessage', { type: 'padmessage', slot: 0, raw: JSON.stringify({ couchLobby: 'name', name: 'Nora' })});
        __CK_DISPATCH('padmessage', { type: 'padmessage', slot: 0, raw: JSON.stringify({ couchLobby: 'color', color: '#ff7396' })});
        """)
        XCTAssertEqual(js("L.state.seats[0].name").toString(), "Nora")
        XCTAssertEqual(js("L.state.seats[0].color").toString(), "#ff7396")
        XCTAssertFalse(js("L.state.seats[0].ready").toBool())
    }

    func testStartBuildsHumanPlusBotRosterAndClearsMenuExit() {
        js("""
        var fired = null;
        var L = CouchKit.createLobby({
          title: 't', maxPlayers: 4, minPlayers: 1, fillBots: true,
          botNames: ['Ada', 'Milo', 'Nora'],
          onStart: function(roster, settings) { fired = { roster: roster, settings: settings }; }
        });
        L.open();
        L.update([null, null, { connected: true, index: 2, id: 'P', remote: true }]);
        __CK_DISPATCH('padmessage', { type: 'padmessage', slot: 2, raw: JSON.stringify({
          couchLobby: 'ready', name: 'Jay', color: '#5ce1ff', ready: true
        })});
        L.start();
        """)
        XCTAssertEqual(js("fired.roster.length").toInt32(), 4)
        XCTAssertEqual(js("fired.roster.filter(function(r){return r.kind==='human';}).length").toInt32(), 1)
        XCTAssertEqual(js("fired.roster.filter(function(r){return r.kind==='bot';}).length").toInt32(), 3)
        XCTAssertEqual(js("fired.roster[0].name").toString(), "Jay")
        XCTAssertEqual(js("fired.roster.map(function(r){return r.kind;}).join(',')").toString(), "human,bot,bot,bot")
        XCTAssertTrue(menuExits.contains(true), "open should set menu-exit true")
        XCTAssertTrue(menuExits.contains(false), "start should clear menu-exit")
        XCTAssertFalse(js("L.state.open").toBool())
    }

    func testFillBotsDisabledLeavesRosterHumanOnly() {
        js("""
        var fired = null;
        var L = CouchKit.createLobby({
          title: 't', maxPlayers: 4, fillBots: false,
          onStart: function(roster) { fired = roster; }
        });
        L.open();
        L.update([{ connected: true, index: 0, id: 'P', remote: true }]);
        __CK_DISPATCH('padmessage', { type: 'padmessage', slot: 0, raw: JSON.stringify({ couchLobby: 'ready', name: 'X', color: '#f00', ready: true })});
        L.start();
        """)
        XCTAssertEqual(js("fired.length").toInt32(), 1)
        XCTAssertEqual(js("fired[0].kind").toString(), "human")
    }

    func testStartPhaseIsBroadcastWhenConfigured() {
        js("""
        var L = CouchKit.createLobby({ title: 't', playPhase: 'play' });
        L.open();
        L.update([{ connected: true, index: 0, id: 'P', remote: true }]);
        __CK_DISPATCH('padmessage', { type: 'padmessage', slot: 0, raw: JSON.stringify({ couchLobby: 'ready', ready: true })});
        L.start();
        """)
        let didBroadcastPlay = sends.contains { $0.slot == -1 && $0.json.contains("\"couchLayout\":\"play\"") }
        XCTAssertTrue(didBroadcastPlay, "expected broadcast of couchLayout:'play', got: \(sends.map { $0.json })")
    }

    func testBroadcastSendsPerSlotSnapshotsWithIsHost() {
        js("""
        var L = CouchKit.createLobby({ title: 't', maxPlayers: 4 });
        L.open();
        L.update([
          { connected: true, index: 0, id: 'A', remote: true },
          { connected: true, index: 1, id: 'B', remote: true }
        ]);
        """)
        let perSlot = Dictionary(grouping: sends, by: { $0.slot })
        XCTAssertNotNil(perSlot[0])
        XCTAssertNotNil(perSlot[1])
        guard let host = perSlot[0]?.last, let guest = perSlot[1]?.last else {
            return XCTFail("missing per-slot snapshots: \(sends)")
        }
        XCTAssertTrue(host.json.contains("\"isHost\":true"), "slot 0 should be host, got: \(host.json)")
        XCTAssertTrue(guest.json.contains("\"isHost\":false"), "slot 1 should not be host, got: \(guest.json)")
        XCTAssertTrue(host.json.contains("\"mySeat\":0"))
    }

    func testHandleInputNavigatesAndPlaysFoley() {
        js("""
        var L = CouchKit.createLobby({
          title: 't', maxPlayers: 4, minPlayers: 1,
          settings: [
            { key: 'mode', label: 'Mode', options: ['Easy', 'Hard'] },
            { key: 'rounds', label: 'Rounds', options: ['3', '5', '7'] }
          ]
        });
        L.open();
        L.handleInput('up');
        L.handleInput('up');
        L.handleInput('left');
        L.handleInput('down');
        L.handleInput('right');
        """)
        XCTAssertEqual(js("L.state.settings.mode").toString(), "Hard")
        XCTAssertEqual(js("L.state.settings.rounds").toString(), "5")
        XCTAssertTrue(foley.contains("uiTick"), "expected uiTick foley on navigation; got \(foley)")
    }

    func testHandleInputSelectStartsWhenReadyAndPlaysConfirmFoley() {
        js("""
        var fired = false;
        var L = CouchKit.createLobby({
          title: 't', maxPlayers: 2, minPlayers: 1,
          onStart: function() { fired = true; }
        });
        L.open();
        L.update([{ connected: true, index: 0, id: 'A', remote: true }]);
        __CK_DISPATCH('padmessage', { type: 'padmessage', slot: 0, raw: JSON.stringify({ couchLobby: 'ready', ready: true })});
        L.handleInput('select');
        """)
        XCTAssertTrue(js("fired").toBool())
        XCTAssertTrue(foley.contains("confirm"), "expected confirm foley on start; got \(foley)")
    }

    func testHandleInputBackCloses() {
        js("var L = CouchKit.createLobby({ title: 't' }); L.open(); L.handleInput('back');")
        XCTAssertFalse(js("L.state.open").toBool())
    }

    func testHostStartMessageFromPadStartsOnlyFromHostSlot() {
        js("""
        var fired = 0;
        var L = CouchKit.createLobby({
          title: 't', maxPlayers: 4, minPlayers: 1, onStart: function() { fired++; }
        });
        L.open();
        L.update([
          { connected: true, index: 0, id: 'A', remote: true },
          { connected: true, index: 1, id: 'B', remote: true }
        ]);
        __CK_DISPATCH('padmessage', { type: 'padmessage', slot: 0, raw: JSON.stringify({ couchLobby: 'ready', ready: true })});
        __CK_DISPATCH('padmessage', { type: 'padmessage', slot: 1, raw: JSON.stringify({ couchLobby: 'ready', ready: true })});
        __CK_DISPATCH('padmessage', { type: 'padmessage', slot: 1, raw: JSON.stringify({ couchLobby: 'start' })});
        """)
        XCTAssertEqual(js("fired").toInt32(), 0, "non-host 'start' must be ignored")
        js("__CK_DISPATCH('padmessage', { type: 'padmessage', slot: 0, raw: JSON.stringify({ couchLobby: 'start' })});")
        XCTAssertEqual(js("fired").toInt32(), 1, "host 'start' must fire onStart")
    }

    func testReconnectPreservesNameColorAndReady() {
        js("""
        var L = CouchKit.createLobby({ title: 't', maxPlayers: 2, minPlayers: 1 });
        L.open();
        L.update([{ connected: true, index: 0, id: 'A', remote: true }]);
        __CK_DISPATCH('padmessage', { type: 'padmessage', slot: 0, raw: JSON.stringify({ couchLobby: 'ready', name: 'Ada', color: '#f5d365', ready: true })});
        // Pad disconnects
        L.update([]);
        // And reconnects — info is restored from infoByPad.
        L.update([{ connected: true, index: 0, id: 'A', remote: true }]);
        """)
        XCTAssertEqual(js("L.state.seats[0].name").toString(), "Ada")
        XCTAssertEqual(js("L.state.seats[0].color").toString(), "#f5d365")
        XCTAssertTrue(js("L.state.seats[0].ready").toBool())
    }

    func testDrawRendersNonBlankPixelsWithoutExceptions() {
        js("""
        var cv = document.createElement('canvas');
        cv.width = 1280; cv.height = 720;
        var g = cv.getContext('2d');
        var L = CouchKit.createLobby({
          title: 'Card Night',
          subtitle: 'Scan to join',
          maxPlayers: 4,
          minPlayers: 2,
          settings: [{ key: 'mode', label: 'Mode', options: ['Easy', 'Hard'] }]
        });
        L.open();
        L.update([{ connected: true, index: 0, id: 'A', remote: true }]);
        __CK_DISPATCH('padmessage', { type: 'padmessage', slot: 0, raw: JSON.stringify({ couchLobby: 'ready', name: 'Ada', color: '#5ce1ff', ready: true })});
        L.draw(g);
        """)
        XCTAssertEqual(exceptions, [], "draw must not throw")
        // Background filled.
        XCTAssertEqual(js("g.getImageData(0, 0, 1, 1).data[3]").toInt32(), 255)
        // At least one pixel in each column differs from the raw background color.
        let leftDiff = js("""
        (function(){
          var bg = g.getImageData(0, 0, 1, 1).data;
          for (var x = 60; x < 620; x += 16) {
            for (var y = 56; y < 700; y += 16) {
              var d = g.getImageData(x, y, 1, 1).data;
              if (d[0] !== bg[0] || d[1] !== bg[1] || d[2] !== bg[2]) return true;
            }
          }
          return false;
        })()
        """).toBool()
        let rightDiff = js("""
        (function(){
          var bg = g.getImageData(0, 0, 1, 1).data;
          for (var x = 680; x < 1220; x += 16) {
            for (var y = 180; y < 700; y += 16) {
              var d = g.getImageData(x, y, 1, 1).data;
              if (d[0] !== bg[0] || d[1] !== bg[1] || d[2] !== bg[2]) return true;
            }
          }
          return false;
        })()
        """).toBool()
        XCTAssertTrue(leftDiff, "left column should contain non-background pixels")
        XCTAssertTrue(rightDiff, "right column should contain non-background pixels")
    }

    func testDrawWithThemeAcceptsOverrides() {
        js("""
        var cv = document.createElement('canvas');
        cv.width = 1280; cv.height = 720;
        var g = cv.getContext('2d');
        var L = CouchKit.createLobby({ title: 't' });
        L.open();
        L.draw(g, { bg: '#ff00ff', panel: '#111111', accent: '#ffffff', text: '#ffffff', dim: '#aaaaaa' });
        """)
        XCTAssertEqual(exceptions, [], "draw with theme must not throw")
        let samplePx = js("Array.from(g.getImageData(0, 0, 1, 1).data)").toArray() as? [Int] ?? []
        XCTAssertEqual(samplePx, [255, 0, 255, 255], "custom bg should paint")
    }

    func testTextDoesNotUseMiddleDotSeparators() throws {
        let source = try XCTUnwrap(CouchKitResources.loadBundledShim())
        let lobbyRange = try XCTUnwrap(source.range(of: "createLobby(opts) {"))
        let lobbyBody = source[lobbyRange.lowerBound...]
        XCTAssertFalse(lobbyBody.contains("\u{00B7}"), "lobby UI text must not use middle-dot separators")
    }

    func testDestroyStopsFurtherMutations() {
        js("""
        var L = CouchKit.createLobby({ title: 't' });
        L.open();
        L.destroy();
        __CK_DISPATCH('padmessage', { type: 'padmessage', slot: 0, raw: JSON.stringify({ couchLobby: 'ready', name: 'X', ready: true })});
        """)
        XCTAssertEqual(js("L.state.humanCount").toInt32(), 0, "listener must bail after destroy")
        XCTAssertEqual(menuExits, [true, false], "destroy while open must restore setMenuExitsApp(false)")
    }

    func testSetPadHTMLAutoReadiesPhoneAcrossConnectReconnectAndOccupantResets() {
        js("""
        CouchKit.setPadHTML('<!doctype html><html><body>Custom Pad</body></html>');
        var started = null;
        var L = CouchKit.createLobby({
          title: 'Card Night',
          maxPlayers: 4,
          minPlayers: 1,
          onStart: function(roster) { started = roster; }
        });
        L.open();
        var siri = { connected: true, index: 0, id: 'Siri Remote', remote: false, isMicroGamepad: true, style: 'siri', axes: [0,0,0,0], buttons: [] };
        var siriShifted = { connected: true, index: 1, id: 'Siri Remote', remote: false, isMicroGamepad: true, style: 'siri', axes: [0,0,0,0], buttons: [] };
        var phone0 = { connected: true, index: 0, id: 'Phone', remote: true, isMicroGamepad: false, style: 'phone', axes: [0,0,0,0], buttons: [] };
        L.update([siri]);
        """)
        XCTAssertTrue(js("L.state.canStart").toBool())

        // Phone joins slot 0 (occupant 1) — must auto-ready in setPadHTML mode so START stays enabled.
        js("""
        __CK_DISPATCH('padconnect', { type: 'padconnect', slot: 0, occupant: 1, previousOccupant: 0, replaced: false });
        L.update([phone0, siriShifted]);
        """)
        XCTAssertEqual(js("L.state.humanCount").toInt32(), 2)
        XCTAssertEqual(js("L.state.readyCount").toInt32(), 2)
        XCTAssertTrue(js("L.state.seats[0].remote").toBool())
        XCTAssertTrue(js("L.state.seats[0].ready").toBool())
        XCTAssertEqual(js("L.state.seats[0].occupant").toInt32(), 1)
        XCTAssertTrue(js("L.state.canStart").toBool(), "setPadHTML phone must not lock out START")

        // Profile push updates name/color without clearing ready.
        js("""
        __CK_DISPATCH('padmessage', { type: 'padmessage', slot: 0, occupant: 1, raw: JSON.stringify({ type: 'couchkit:profile', name: 'Ann', color: '#5ce1ff' }) });
        """)
        XCTAssertEqual(js("L.state.seats[0].name").toString(), "Ann")
        XCTAssertTrue(js("L.state.seats[0].ready").toBool())
        XCTAssertTrue(js("L.state.canStart").toBool())

        // Disconnect and same-occupant reconnect preserves profile and ready state.
        js("""
        __CK_DISPATCH('paddisconnect', { type: 'paddisconnect', slot: 0, occupant: 1, reserved: true });
        L.update([siri]);
        """)
        XCTAssertEqual(js("L.state.humanCount").toInt32(), 1)
        XCTAssertTrue(js("L.state.canStart").toBool())

        js("""
        __CK_DISPATCH('padconnect', { type: 'padconnect', slot: 0, occupant: 1, previousOccupant: 1, replaced: false });
        L.update([phone0, siriShifted]);
        """)
        XCTAssertEqual(js("L.state.seats[0].name").toString(), "Ann")
        XCTAssertTrue(js("L.state.seats[0].ready").toBool())
        XCTAssertTrue(js("L.state.canStart").toBool())

        // Replacement phone (padreplaced + padconnect, occupant 2) clears old profile but stays ready.
        js("""
        __CK_DISPATCH('padreplaced', { type: 'padreplaced', slot: 0, occupant: 2, previousOccupant: 1 });
        __CK_DISPATCH('padconnect', { type: 'padconnect', slot: 0, occupant: 2, previousOccupant: 1, replaced: true });
        L.update([phone0, siriShifted]);
        """)
        XCTAssertEqual(js("L.state.seats[0].name").toString(), "Player 1", "replacement phone must not inherit previous player name")
        XCTAssertEqual(js("L.state.seats[0].occupant").toInt32(), 2)
        XCTAssertTrue(js("L.state.seats[0].ready").toBool())
        XCTAssertTrue(js("L.state.canStart").toBool())

        // Direct new-occupant padconnect without padreplaced (occupant 3) stays ready.
        js("""
        __CK_DISPATCH('paddisconnect', { type: 'paddisconnect', slot: 0, occupant: 2, reserved: false });
        L.update([siri]);
        __CK_DISPATCH('padconnect', { type: 'padconnect', slot: 0, occupant: 3, previousOccupant: 0, replaced: false });
        L.update([phone0, siriShifted]);
        """)
        XCTAssertEqual(js("L.state.seats[0].occupant").toInt32(), 3)
        XCTAssertTrue(js("L.state.seats[0].ready").toBool())
        XCTAssertTrue(js("L.state.canStart").toBool())

        // Occupant advance via padmessage (occupant 4) stays ready.
        js("""
        __CK_DISPATCH('padmessage', { type: 'padmessage', slot: 0, occupant: 4, raw: JSON.stringify({ couchLobby: 'name', name: 'Kai' }) });
        """)
        XCTAssertEqual(js("L.state.seats[0].occupant").toInt32(), 4)
        XCTAssertEqual(js("L.state.seats[0].name").toString(), "Kai")
        XCTAssertTrue(js("L.state.seats[0].ready").toBool())
        XCTAssertTrue(js("L.state.canStart").toBool())

        // Occupant advance via profile push (occupant 5) stays ready.
        js("""
        __CK_DISPATCH('padmessage', { type: 'padmessage', slot: 0, occupant: 5, raw: JSON.stringify({ type: 'couchkit:profile', name: 'Bo', color: '#f5d365' }) });
        """)
        XCTAssertEqual(js("L.state.seats[0].occupant").toInt32(), 5)
        XCTAssertEqual(js("L.state.seats[0].name").toString(), "Bo")
        XCTAssertTrue(js("L.state.seats[0].ready").toBool())
        XCTAssertTrue(js("L.state.canStart").toBool())

        // TV Select starts the match immediately.
        js("L.handleInput('select');")
        XCTAssertEqual(js("started.length").toInt32(), 4)
        XCTAssertEqual(js("started[0].kind").toString(), "human")
        XCTAssertEqual(js("started[0].occupant").toInt32(), 5)
        XCTAssertEqual(js("started[1].kind").toString(), "human")
    }

    func testSetPadHTMLAfterLobbyOpenAutoReadiesAlreadyConnectedPhone() {
        js("""
        var changes = [];
        var L = CouchKit.createLobby({
          title: 'CouchWords',
          maxPlayers: 4,
          minPlayers: 1,
          onChange: function(st) { changes.push(st.canStart); }
        });
        L.open();
        L.update([{ connected: true, index: 0, id: 'Phone 0', remote: true }]);
        """)
        XCTAssertFalse(js("L.state.seats[0].ready").toBool(), "before setPadHTML, default mode still waits for ready")
        XCTAssertFalse(js("L.state.canStart").toBool())

        // Mirrors CouchWords boot order: openLobby() runs before CouchKit.setPadHTML(...).
        js("CouchKit.setPadHTML('<!doctype html><html></html>');")
        XCTAssertTrue(js("L.state.seats[0].ready").toBool())
        XCTAssertTrue(js("L.state.canStart").toBool())
        XCTAssertEqual(js("changes[changes.length - 1]").toBool(), true)

        // Subsequent phone joins also start ready.
        js("""
        L.update([
          { connected: true, index: 0, id: 'Phone 0', remote: true },
          { connected: true, index: 1, id: 'Phone 1', remote: true }
        ]);
        """)
        XCTAssertEqual(js("L.state.humanCount").toInt32(), 2)
        XCTAssertEqual(js("L.state.readyCount").toInt32(), 2)
        XCTAssertTrue(js("L.state.canStart").toBool())
    }

    func testSetPadLayoutLobbyStillWaitsForExplicitReadyMessage() {
        js("""
        CouchKit.setPadLayout({
          title: 'Sudoku',
          initialPhase: 'lobby',
          phases: { lobby: { widgets: [{ type: 'lobby', id: 'lobby' }] } }
        });
        var started = 0;
        var L = CouchKit.createLobby({
          title: 'Sudoku',
          maxPlayers: 4,
          minPlayers: 1,
          onStart: function() { started++; }
        });
        L.open();
        __CK_DISPATCH('padconnect', { type: 'padconnect', slot: 0, occupant: 1, previousOccupant: 0, replaced: false });
        L.update([{ connected: true, index: 0, id: 'Phone', remote: true }]);
        L.handleInput('select');
        """)
        XCTAssertEqual(js("started").toInt32(), 0, "setPadLayout phone must not allow START before couchLobby:ready")
        XCTAssertFalse(js("L.state.seats[0].ready").toBool())
        XCTAssertFalse(js("L.state.canStart").toBool())

        js("""
        __CK_DISPATCH('padmessage', { type: 'padmessage', slot: 0, occupant: 1, raw: JSON.stringify({ couchLobby: 'ready', name: 'Ann', ready: true }) });
        """)
        XCTAssertTrue(js("L.state.seats[0].ready").toBool())
        XCTAssertTrue(js("L.state.canStart").toBool())

        // Replacement phone resets back to unready in setPadLayout mode.
        js("""
        __CK_DISPATCH('padreplaced', { type: 'padreplaced', slot: 0, occupant: 2, previousOccupant: 1 });
        __CK_DISPATCH('padconnect', { type: 'padconnect', slot: 0, occupant: 2, previousOccupant: 1, replaced: true });
        L.update([{ connected: true, index: 0, id: 'Phone', remote: true }]);
        """)
        XCTAssertFalse(js("L.state.seats[0].ready").toBool())
        XCTAssertFalse(js("L.state.canStart").toBool())

        // Switching from setPadHTML back to setPadLayout reverts non-explicit remote seats to unready.
        js("""
        CouchKit.setPadHTML('<html></html>');
        """)
        XCTAssertTrue(js("L.state.seats[0].ready").toBool())
        XCTAssertTrue(js("L.state.canStart").toBool())
        js("""
        CouchKit.setPadLayout({ title: 'Sudoku', phases: { lobby: { widgets: [{ type: 'lobby', id: 'lobby' }] } } });
        """)
        XCTAssertFalse(js("L.state.seats[0].ready").toBool())
        XCTAssertFalse(js("L.state.canStart").toBool())
    }

    func testAutoReadyPhonesOptionAndExplicitReadyToggle() {
        js("""
        CouchKit.setPadHTML('<html></html>');
        var gated = CouchKit.createLobby({ title: 'Gated HTML', maxPlayers: 2, autoReadyPhones: false });
        gated.open();
        __CK_DISPATCH('padconnect', { type: 'padconnect', slot: 0, occupant: 1, previousOccupant: 0, replaced: false });
        gated.update([{ connected: true, index: 0, id: 'Phone', remote: true }]);
        """)
        XCTAssertFalse(js("gated.state.seats[0].ready").toBool(), "autoReadyPhones:false must gate even in setPadHTML mode")
        XCTAssertFalse(js("gated.state.canStart").toBool())

        // In default setPadHTML auto-ready mode, an explicit couchLobby:ready=false is honored until occupant replacement.
        js("""
        var htmlLobby = CouchKit.createLobby({ title: 'Auto HTML', maxPlayers: 2 });
        htmlLobby.open();
        htmlLobby.update([{ connected: true, index: 0, id: 'Phone', remote: true }]);
        __CK_DISPATCH('padmessage', { type: 'padmessage', slot: 0, occupant: 1, raw: JSON.stringify({ couchLobby: 'ready', ready: false }) });
        CouchKit.setPadHTML('<html><body>updated</body></html>');
        """)
        XCTAssertFalse(js("htmlLobby.state.seats[0].ready").toBool(), "explicit ready:false must be preserved")
        XCTAssertFalse(js("htmlLobby.state.canStart").toBool())

        js("""
        __CK_DISPATCH('padreplaced', { type: 'padreplaced', slot: 0, occupant: 2, previousOccupant: 1 });
        __CK_DISPATCH('padconnect', { type: 'padconnect', slot: 0, occupant: 2, previousOccupant: 1, replaced: true });
        htmlLobby.update([{ connected: true, index: 0, id: 'Phone', remote: true }]);
        """)
        XCTAssertTrue(js("htmlLobby.state.seats[0].ready").toBool(), "new occupant in setPadHTML mode should auto-ready")
        XCTAssertTrue(js("htmlLobby.state.canStart").toBool())

        // autoReadyPhones:true overrides setPadLayout mode.
        js("""
        CouchKit.setPadLayout({ title: 'No Lobby Widget', widgets: [{ type: 'button', label: 'A', bit: 0 }] });
        var autoLayout = CouchKit.createLobby({ title: 'Auto Layout', maxPlayers: 2, autoReadyPhones: true });
        autoLayout.open();
        autoLayout.update([{ connected: true, index: 0, id: 'Phone', remote: true }]);
        """)
        XCTAssertTrue(js("autoLayout.state.seats[0].ready").toBool(), "autoReadyPhones:true must auto-ready even in setPadLayout mode")
        XCTAssertTrue(js("autoLayout.state.canStart").toBool())

        // Destroyed lobbies must ignore subsequent pad-mode switches (padModeListeners cleaned up).
        js("""
        CouchKit.setPadHTML('<html></html>');
        htmlLobby.destroy();
        CouchKit.setPadLayout({ title: 'After Destroy', phases: { lobby: { widgets: [{ type: 'lobby', id: 'lobby' }] } } });
        gated.destroy();
        autoLayout.destroy();
        """)
        XCTAssertTrue(js("htmlLobby.state.seats[0].ready").toBool(), "destroyed lobby must ignore subsequent setPadLayout switches")
    }

    func testBroadcastSkipsCouchPatchLobbyInSetPadHTMLMode() {
        js("""
        CouchKit.setPadHTML('<!doctype html><html><body>Custom Pad</body></html>');
        var L = CouchKit.createLobby({ title: 'Card Night', maxPlayers: 2, minPlayers: 1 });
        L.open();
        __CK_DISPATCH('padconnect', { type: 'padconnect', slot: 0, occupant: 1, previousOccupant: 0, replaced: false });
        L.update([{ connected: true, index: 0, id: 'Phone', remote: true }]);
        __CK_DISPATCH('padmessage', { type: 'padmessage', slot: 0, occupant: 1, raw: JSON.stringify({ couchLobby: 'ready', name: 'Ann', ready: true }) });
        """)
        // Custom setPadHTML pages pass every { t:'m', d } frame into their own renderer and
        // throw on couchPatch.lobby, so no couchPatch frame may reach them while html mode is up.
        let patches = sends.filter { $0.json.contains("couchPatch") }
        XCTAssertTrue(patches.isEmpty, "setPadHTML mode must not send couchPatch frames, got: \(patches.map { $0.json })")
        // Auto-ready and the explicit ready message still drive the lobby headlessly.
        XCTAssertTrue(js("L.state.seats[0].ready").toBool())
        XCTAssertTrue(js("L.state.canStart").toBool())
        XCTAssertEqual(js("L.state.seats[0].name").toString(), "Ann")
    }

    func testSetPadHTMLToWidgetSwitchResendsSnapshotWithSeatsUnchanged() {
        js("""
        CouchKit.setPadHTML('<!doctype html><html><body>Custom Pad</body></html>');
        var L = CouchKit.createLobby({ title: 'Card Night', maxPlayers: 2, minPlayers: 1 });
        L.open();
        __CK_DISPATCH('padconnect', { type: 'padconnect', slot: 0, occupant: 1, previousOccupant: 0, replaced: false });
        L.update([{ connected: true, index: 0, id: 'Phone', remote: true }]);
        __CK_DISPATCH('padmessage', { type: 'padmessage', slot: 0, occupant: 1, raw: JSON.stringify({ couchLobby: 'ready', name: 'Ann', ready: true }) });
        """)
        XCTAssertEqual(sends.count, 0, "html mode suppresses lobby frames before the switch")
        // Switching to a mounted widget layout re-broadcasts the current snapshot once even
        // though the seat signature is unchanged (the explicit ready flag stays fixed).
        js("CouchKit.setPadLayout({ title: 'Card Night', phases: { lobby: { widgets: [{ type: 'lobby', id: 'lobby' }] } } });")
        XCTAssertEqual(sends.count, 1, "widget switch must resend exactly one snapshot, got: \(sends.map { $0.json })")
        XCTAssertEqual(sends[0].slot, 0)
        XCTAssertTrue(sends[0].json.contains("\"couchPatch\":{\"lobby\":"))
        XCTAssertTrue(sends[0].json.contains("\"isHost\":true"))
        XCTAssertTrue(sends[0].json.contains("\"canStart\":true"))
        XCTAssertTrue(sends[0].json.contains("\"mySeat\":0"))
        XCTAssertTrue(sends[0].json.contains("\"ready\":true"))
        XCTAssertTrue(js("L.state.seats[0].ready").toBool(), "explicit ready must survive the switch")
        XCTAssertTrue(js("L.state.canStart").toBool())
    }

    // MARK: - Phone widget source

    func testPhoneLobbyWidgetIsRegistered() throws {
        let url = try XCTUnwrap(Bundle.module.url(forResource: "couchkit-phone", withExtension: "js"))
        let source = try String(contentsOf: url, encoding: .utf8)
        XCTAssertTrue(source.contains("widgetTypes.lobby = function"), "lobby widget must be registered")
        for needle in ["couchLobby", "couchkit_lobby_prefs_v1", "cpu-lobby-w", "cpu-lobby-ready",
                       "cpu-lobby-start", "cpu-lobby-sw", "setClass(startBtn, 'cpu-none', !(isHost && canStart))",
                       "nameInput.setAttribute('type', 'text')"] {
            XCTAssertTrue(source.contains(needle), "couchkit-phone.js is missing \(needle)")
        }
    }

    #if os(macOS)
    func testPhoneLobbyWidgetInNodeDOMMock() throws {
        guard let node = Self.nodeExecutable() else { throw XCTSkip("node is not installed; DOM-mock harness skipped") }
        let phoneURL = try XCTUnwrap(Bundle.module.url(forResource: "couchkit-phone", withExtension: "js"))
        let phoneSrc = try String(contentsOf: phoneURL, encoding: .utf8)
        let scriptURL = try writeTemp("couchkit-phone.js", phoneSrc)
        let harnessURL = try writeTemp("lobby-harness.js", Self.harnessSource)
        let result = try Self.run(node.path, [harnessURL.path, scriptURL.path])
        XCTAssertEqual(result.status, 0, "lobby DOM-mock harness failed:\n\(result.output)")
        XCTAssertTrue(result.output.contains("ALL PASS"), result.output)
    }

    private func writeTemp(_ name: String, _ contents: String) throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("CouchLobbyTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent(name)
        try contents.write(to: url, atomically: true, encoding: .utf8)
        return url
    }

    private static func run(_ executable: String, _ arguments: [String]) throws -> (status: Int32, output: String) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        try process.run()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return (process.terminationStatus, String(decoding: data, as: UTF8.self))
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

    // Minimal harness matching CouchPhoneUITests' style, scoped to the lobby widget.
    private static let harnessSource = #"""
'use strict';
const fs = require('fs');
const vm = require('vm');
const assert = require('assert');

const SRC = fs.readFileSync(process.argv[2], 'utf8');

class ClassList {
  constructor(el) { this.el = el; }
  _get() { return (this.el._cls || '').split(/\s+/).filter(Boolean); }
  _set(a) { this.el._cls = a.join(' '); }
  add(...c) { const a = this._get(); c.forEach((x) => { if (!a.includes(x)) a.push(x); }); this._set(a); }
  remove(...c) { this._set(this._get().filter((x) => !c.includes(x))); }
  contains(c) { return this._get().includes(c); }
  toggle(c, on) { const want = on === undefined ? !this.contains(c) : !!on; if (want) this.add(c); else this.remove(c); return want; }
}
class Style {
  setProperty(k, v) { this[k] = String(v); }
  removeProperty(k) { delete this[k]; }
}
class Node {
  constructor(doc, tag, ns) {
    this.ownerDocument = doc;
    this.tagName = String(tag).toUpperCase();
    this.namespaceURI = ns || null;
    this.childNodes = [];
    this.parentNode = null;
    this.attributes = {};
    this.style = new Style();
    this.classList = new ClassList(this);
    this._cls = '';
    this._text = '';
    this._listeners = {};
    this._rect = null;
    this.value = '';
    this.captured = new Set();
  }
  get className() { return this._cls; }
  set className(v) { this._cls = String(v); }
  get id() { return this.attributes.id || ''; }
  set id(v) { this.attributes.id = String(v); }
  get firstChild() { return this.childNodes[0] || null; }
  get textContent() { return this._text + this.childNodes.map((c) => c.textContent).join(''); }
  set textContent(v) { this.childNodes.forEach((c) => { c.parentNode = null; }); this.childNodes = []; this._text = String(v); }
  get offsetWidth() { return 100; }
  appendChild(c) { if (c.parentNode) c.parentNode.removeChild(c); c.parentNode = this; this.childNodes.push(c); return c; }
  insertBefore(c, ref) {
    if (!ref) return this.appendChild(c);
    if (c.parentNode) c.parentNode.removeChild(c);
    const i = this.childNodes.indexOf(ref);
    c.parentNode = this; this.childNodes.splice(i < 0 ? this.childNodes.length : i, 0, c); return c;
  }
  removeChild(c) { const i = this.childNodes.indexOf(c); if (i < 0) throw new Error('not a child'); this.childNodes.splice(i, 1); c.parentNode = null; return c; }
  setAttribute(k, v) { if (k === 'class') this._cls = String(v); else this.attributes[k] = String(v); }
  getAttribute(k) { return k === 'class' ? this._cls : (k in this.attributes ? this.attributes[k] : null); }
  removeAttribute(k) { delete this.attributes[k]; }
  addEventListener(t, fn) { (this._listeners[t] = this._listeners[t] || []).push(fn); }
  removeEventListener(t, fn) { const l = this._listeners[t] || []; const i = l.indexOf(fn); if (i >= 0) l.splice(i, 1); }
  dispatchEvent(ev) {
    ev.target = ev.target || this;
    let n = this;
    while (n && !ev._stop) { (n._listeners[ev.type] || []).slice().forEach((fn) => fn.call(n, ev)); n = n.parentNode; }
    return !ev.defaultPrevented;
  }
  getBoundingClientRect() { return this._rect || { left: 0, top: 0, width: 200, height: 200, right: 200, bottom: 200 }; }
  setPointerCapture(id) { this.captured.add(id); }
  releasePointerCapture(id) { this.captured.delete(id); }
  focus() {}
  blur() { this.blurred = true; }
  walk(fn, out = []) { if (fn(this)) out.push(this); this.childNodes.forEach((c) => c.walk(fn, out)); return out; }
}

function makeEnv(opts = {}) {
  let t = 1000, seq = 0, timers = [];
  const clock = {
    now: () => t,
    setTimeout(fn, ms) { const id = ++seq; timers.push({ id, at: t + Math.max(0, ms || 0), fn, every: 0 }); return id; },
    setInterval(fn, ms) { const id = ++seq; timers.push({ id, at: t + Math.max(1, ms || 0), fn, every: Math.max(1, ms || 0) }); return id; },
    clear(id) { timers = timers.filter((x) => x.id !== id); },
    advance(ms) {
      const end = t + ms;
      for (;;) {
        timers.sort((a, b) => a.at - b.at || a.id - b.id);
        const next = timers[0];
        if (!next || next.at > end) break;
        t = next.at;
        if (next.every) next.at += next.every; else timers.shift();
        next.fn();
      }
      t = end;
    }
  };
  const doc = { visibilityState: 'visible', _listeners: {} };
  const mk = (tag, ns) => new Node(doc, tag, ns);
  doc.documentElement = mk('html');
  doc.head = mk('head');
  doc.body = mk('body');
  doc.documentElement.appendChild(doc.head);
  doc.documentElement.appendChild(doc.body);
  doc.createElement = (tag) => mk(tag);
  doc.createElementNS = (ns, tag) => mk(tag, ns);
  doc.getElementById = (id) => doc.documentElement.walk((n) => n.id === id)[0] || null;
  doc.querySelector = (sel) => (sel[0] === '#' ? doc.getElementById(sel.slice(1)) : null);
  doc.addEventListener = (tp, fn) => { (doc._listeners[tp] = doc._listeners[tp] || []).push(fn); };
  doc.removeEventListener = () => {};

  const sockets = [];
  class FakeWebSocket {
    constructor(url) { this.url = url; this.readyState = 0; this.sent = []; sockets.push(this); }
    send(data) { this.sent.push(JSON.parse(data)); }
    close() { this.readyState = 3; }
    open() { this.readyState = 1; if (this.onopen) this.onopen(); }
    recv(obj) { if (this.onmessage) this.onmessage({ data: JSON.stringify(obj) }); }
  }
  const store = {}, warnings = [];
  const win = {
    innerWidth: opts.width || 844,
    innerHeight: opts.height || 390,
    _listeners: {},
    addEventListener(tp, fn) { (this._listeners[tp] = this._listeners[tp] || []).push(fn); },
    removeEventListener(tp, fn) { const l = this._listeners[tp] || []; const i = l.indexOf(fn); if (i >= 0) l.splice(i, 1); },
    fire(tp, ev = {}) { (this._listeners[tp] || []).slice().forEach((fn) => fn(Object.assign({ type: tp }, ev))); },
    document: doc,
    location: { protocol: 'http:', host: 'tv.local:8080' },
    navigator: { vibrate: () => true },
    localStorage: { getItem: (k) => (k in store ? store[k] : null), setItem: (k, v) => { store[k] = String(v); }, removeItem: (k) => { delete store[k]; } },
    sessionStorage: { getItem: () => null, setItem: () => {}, removeItem: () => {} },
    performance: { now: clock.now },
    setTimeout: clock.setTimeout,
    clearTimeout: clock.clear,
    setInterval: clock.setInterval,
    clearInterval: clock.clear,
    requestAnimationFrame: (fn) => clock.setTimeout(() => fn(clock.now()), 16),
    WebSocket: FakeWebSocket,
    screen: { orientation: { angle: 0 } },
    crypto: require('crypto').webcrypto,
    console: { log: console.log, error: console.error, warn: (...a) => { warnings.push(a.join(' ')); } },
    Math, JSON, Promise, Object, Array, String, Number, Date, Uint8Array, Error, TypeError, isFinite, parseFloat, parseInt
  };
  win.window = win;
  vm.createContext(win);
  vm.runInContext(SRC, win, { filename: 'couchkit-phone.js' });
  return { win, doc, clock, sockets, store, warnings, CouchPhone: win.CouchPhone };
}

let pid = 100;
function ptr(node, type, x, y, id) {
  const ev = { type, pointerId: id, clientX: x, clientY: y, cancelable: true, defaultPrevented: false, preventDefault() { this.defaultPrevented = true; }, stopPropagation() { this._stop = true; } };
  node.dispatchEvent(ev);
  return ev;
}
function tapEl(node, id = ++pid) { ptr(node, 'pointerdown', 10, 10, id); ptr(node, 'pointerup', 10, 10, id); }
function click(node) { node.dispatchEvent({ type: 'click', preventDefault() {}, stopPropagation() {} }); }
const byClass = (root, cls) => root.walk((n) => n.classList.contains(cls));
const one = (root, cls) => { const r = byClass(root, cls); assert.ok(r.length, 'missing .' + cls); return r[0]; };
const widget = (root, id) => root.walk((n) => n.getAttribute('data-cpu-id') === id)[0] || null;
const customs = (ws) => ws.sent.filter((m) => m.t === 'm' && m.couchLobby !== undefined);

function seated(env, index) {
  const ws = env.sockets[index === undefined ? env.sockets.length - 1 : index];
  ws.open();
  ws.recv({ t: 'ok', slot: 1 });
  env.clock.advance(200);
  ws.sent.length = 0;
  return ws;
}

const results = [];
async function test(name, fn) {
  try { await fn(); results.push({ name, ok: true }); }
  catch (e) { results.push({ name, ok: false, error: e && e.stack ? e.stack : String(e) }); }
}

(async () => {
  await test('lobby widget renders name input, swatches, READY, and status', () => {
    const env = makeEnv();
    const ui = env.CouchPhone.mount(env.doc.body, {
      center: { type: 'lobby', id: 'lobby', title: 'Card Night', subtitle: 'Scan to join' }
    });
    seated(env);
    const w = widget(ui.el, 'lobby');
    assert.ok(w, 'widget mounted');
    assert.strictEqual(one(w, 'cpu-lobby-title').textContent, 'Card Night');
    const input = byClass(w, 'cpu-lobby-name')[0];
    assert.strictEqual(input.tagName, 'INPUT');
    const swatches = byClass(w, 'cpu-lobby-sw');
    assert.strictEqual(swatches.length, 6, 'six color swatches');
    assert.ok(swatches[0].classList.contains('cpu-lobby-sw-on'), 'first swatch selected by default');
    const ready = one(w, 'cpu-lobby-ready');
    assert.ok(ready);
    const start = one(w, 'cpu-lobby-start');
    assert.ok(start.classList.contains('cpu-none'), 'start hidden by default');
  });

  await test('READY toggle sends couchLobby:ready and reflects state', () => {
    const env = makeEnv();
    const ui = env.CouchPhone.mount(env.doc.body, { center: { type: 'lobby', id: 'lobby' } });
    const ws = seated(env);
    const w = widget(ui.el, 'lobby');
    const ready = one(w, 'cpu-lobby-ready');
    ptr(ready, 'pointerdown', 0, 0, 1);
    ptr(ready, 'pointerup', 0, 0, 1);
    const msgs = customs(ws).filter((m) => m.couchLobby === 'ready');
    assert.strictEqual(msgs.length, 1, 'one ready message');
    assert.strictEqual(msgs[0].ready, true);
    assert.ok(ready.classList.contains('cpu-confirmed'));
    assert.ok(one(w, 'cpu-label').textContent.indexOf('READY') === 0);
    ptr(ready, 'pointerdown', 0, 0, 2);
    ptr(ready, 'pointerup', 0, 0, 2);
    const toggled = customs(ws).filter((m) => m.couchLobby === 'ready');
    assert.strictEqual(toggled[1].ready, false);
    assert.ok(!ready.classList.contains('cpu-confirmed'));
  });

  await test('color swatch tap sends couchLobby:color and persists', () => {
    const env = makeEnv();
    const ui = env.CouchPhone.mount(env.doc.body, { center: { type: 'lobby', id: 'lobby' } });
    const ws = seated(env);
    const w = widget(ui.el, 'lobby');
    const swatches = byClass(w, 'cpu-lobby-sw');
    click(swatches[2]);
    const color = swatches[2].getAttribute('data-color');
    const colorMsg = customs(ws).filter((m) => m.couchLobby === 'color')[0];
    assert.ok(colorMsg, 'color message sent');
    assert.strictEqual(colorMsg.color, color);
    assert.ok(swatches[2].classList.contains('cpu-lobby-sw-on'));
    assert.ok(!swatches[0].classList.contains('cpu-lobby-sw-on'));
    const stored = JSON.parse(env.store['couchkit_lobby_prefs_v1']);
    assert.strictEqual(stored.color, color, 'color persisted');
  });

  await test('TV patch reveals host START and host tap sends couchLobby:start', () => {
    const env = makeEnv();
    const ui = env.CouchPhone.mount(env.doc.body, { center: { type: 'lobby', id: 'lobby' } });
    const ws = seated(env);
    ws.recv({ t: 'm', d: { couchPatch: { lobby: { isHost: true, canStart: true, humanCount: 2, readyCount: 2 } } } });
    const w = widget(ui.el, 'lobby');
    const start = one(w, 'cpu-lobby-start');
    assert.ok(!start.classList.contains('cpu-none'), 'host start visible');
    ptr(start, 'pointerdown', 0, 0, 3);
    ptr(start, 'pointerup', 0, 0, 3);
    const startMsg = customs(ws).find((m) => m.couchLobby === 'start');
    assert.ok(startMsg, 'start message sent');
    // Non-host should not see the button.
    ws.recv({ t: 'm', d: { couchPatch: { lobby: { isHost: false, canStart: true, humanCount: 2, readyCount: 1 } } } });
    assert.ok(start.classList.contains('cpu-none'), 'start hidden for non-host');
  });

  await test('status line reflects players and host/waiting', () => {
    const env = makeEnv();
    const ui = env.CouchPhone.mount(env.doc.body, { center: { type: 'lobby', id: 'lobby' } });
    seated(env);
    const w = widget(ui.el, 'lobby');
    const status = one(w, 'cpu-lobby-status');
    assert.ok(status, 'status line present');
    const ws = env.sockets[0];
    ws.recv({ t: 'm', d: { couchPatch: { lobby: { isHost: false, canStart: false, humanCount: 2, readyCount: 1 } } } });
    assert.ok(status.textContent.indexOf('2 players') === 0, 'status plural: ' + status.textContent);
    assert.ok(/waiting for host/.test(status.textContent));
    ws.recv({ t: 'm', d: { couchPatch: { lobby: { isHost: true, canStart: true, humanCount: 1, readyCount: 1 } } } });
    assert.ok(/1 player/.test(status.textContent), 'status singular: ' + status.textContent);
    assert.ok(/ready to start/.test(status.textContent));
  });

  const failed = results.filter((r) => !r.ok);
  for (const r of results) console.log((r.ok ? 'PASS ' : 'FAIL ') + r.name + (r.ok ? '' : '\n' + r.error));
  console.log(failed.length ? `FAILED ${failed.length}/${results.length}` : `ALL PASS ${results.length}`);
  process.exit(failed.length ? 1 : 0);
})();
"""#
    #endif
}
