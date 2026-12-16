import XCTest
@testable import CouchKit

/// Covers `CouchPhone.mount(root, spec)` in couchkit-phone.js: static contract checks, plus a Node-driven
/// DOM-mock harness (fake DOM, WebSocket, timers, DeviceOrientationEvent) that exercises the live engine.
final class CouchPhoneUITests: XCTestCase {
    private func bundledSource() throws -> String {
        let url = try XCTUnwrap(Bundle.module.url(forResource: "couchkit-phone", withExtension: "js"))
        return try String(contentsOf: url, encoding: .utf8)
    }

    func testExistingPhoneAPIsArePreserved() throws {
        let source = try bundledSource()
        for name in ["loadProfile", "saveProfile", "compressAvatar", "haptic", "unlockAudio", "setSoundMode",
                     "requestWakeLock", "releaseWakeLock", "connect"] {
            XCTAssertTrue(source.contains("\(name): \(name)"), "window.CouchPhone must still export \(name)")
        }
    }

    func testMountContractIsPresent() throws {
        let source = try bundledSource()
        let required = [
            "mount: mount",
            "defineWidget: defineWidget",
            "'couchphone-ui-css'",
            "'couchkit_grip_v1'",
            "touch-action:none",
            "overscroll-behavior:none",
            "-webkit-user-select:none",
            "env(safe-area-inset-top",
            "@media (min-width:600px)",
            "max-width:520px",
            "ROTATE DEVICE TO ",
            "couchLayout",
            "couchPatch",
            "DeviceOrientationEvent",
            "requestPermission",
            "t: 's', mx: s.mx, my: s.my, rx: s.rx, ry: s.ry, b: s.b",
        ]
        for needle in required {
            XCTAssertTrue(source.contains(needle), "couchkit-phone.js is missing \(needle)")
        }
        for widget in ["joystick", "tilt", "button", "buttons", "dpad", "cardTray", "bettingBar", "choices", "buzzer", "prompt"] {
            XCTAssertTrue(source.contains("widgetTypes.\(widget) = function"), "missing widget type \(widget)")
        }
    }

    #if os(macOS)
    func testPhoneSDKParsesUnderNode() throws {
        let node = try XCTUnwrap(Self.nodeExecutable(), "node not found").path
        let script = try writeTemp("couchkit-phone.js", try bundledSource())
        let result = try Self.run(node, ["--check", script.path])
        XCTAssertEqual(result.status, 0, result.output)
    }

    func testMountEngineInNodeDOMMock() throws {
        guard let node = Self.nodeExecutable() else { throw XCTSkip("node is not installed; DOM-mock harness skipped") }
        let script = try writeTemp("couchkit-phone.js", try bundledSource())
        let harness = try writeTemp("couchphone-ui-harness.js", Self.harnessSource)
        let shim = try XCTUnwrap(CouchKitResources.bundledShimURL)
        let result = try Self.run(node.path, [harness.path, script.path, shim.path])
        XCTAssertEqual(result.status, 0, "DOM-mock harness failed:\n\(result.output)")
        XCTAssertTrue(result.output.contains("ALL PASS"), result.output)
        let passed = result.output.split(separator: "\n").filter { $0.hasPrefix("PASS ") }
        for scenario in ["mount injects CSS", "joystick", "twin-stick", "tilt:", "hold-to-confirm", "bettingBar stepper",
                         "locked orientation", "auto orientation", "couchLayout", "button haptic:false", "ping latency"] {
            XCTAssertTrue(passed.contains { $0.contains(scenario) }, "harness did not pass a \(scenario) scenario")
        }
    }

    private func writeTemp(_ name: String, _ contents: String) throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("CouchPhoneUITests-\(UUID().uuidString)")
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

    /// Xcode/SwiftPM test runs often have a trimmed PATH, so also probe common Node install locations.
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

    // Self-contained Node harness: argv[2] and argv[3] are the phone SDK and TV shim paths.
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
    this.checked = false;
    this.clicks = 0;
    this.captured = new Set();
  }
  get className() { return this._cls; }
  set className(v) { this._cls = String(v); }
  get id() { return this.attributes.id || ''; }
  set id(v) { this.attributes.id = String(v); }
  get firstChild() { return this.childNodes[0] || null; }
  get children() { return this.childNodes; }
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
  click() {
    this.clicks++;
    this.dispatchEvent({ type: 'click', cancelable: true, defaultPrevented: false, preventDefault() { this.defaultPrevented = true; }, stopPropagation() { this._stop = true; } });
    if (this.tagName === 'LABEL' && this.htmlFor && this.ownerDocument) {
      const target = this.ownerDocument.getElementById(this.htmlFor);
      if (target) { target.checked = !target.checked; target.clicks++; }
    }
  }
  walk(fn, out = []) { if (fn(this)) out.push(this); this.childNodes.forEach((c) => c.walk(fn, out)); return out; }
}

function makeEnv(opts = {}) {
  let t = 1000;
  let timers = [];
  let seq = 0;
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
  doc.createElement = (tag) => {
    const n = mk(tag);
    if (opts.nativeSwitch && String(tag).toUpperCase() === 'INPUT') n.switch = false;
    return n;
  };
  doc.createElementNS = (ns, tag) => mk(tag, ns);
  doc.getElementById = (id) => doc.documentElement.walk((n) => n.id === id)[0] || null;
  doc.querySelector = (sel) => (sel[0] === '#' ? doc.getElementById(sel.slice(1)) : null);
  doc.addEventListener = (tp, fn) => { (doc._listeners[tp] = doc._listeners[tp] || []).push(fn); };
  doc.removeEventListener = (tp, fn) => { const l = doc._listeners[tp] || []; const i = l.indexOf(fn); if (i >= 0) l.splice(i, 1); };
  doc.fireCapture = (tp, ev = {}) => { (doc._listeners[tp] || []).slice().forEach((fn) => fn(Object.assign({ type: tp }, ev))); };

  const sockets = [];
  class FakeWebSocket {
    constructor(url) { this.url = url; this.readyState = 0; this.sent = []; sockets.push(this); }
    send(data) { this.sent.push(JSON.parse(data)); }
    close() { this.readyState = 3; }
    open() { this.readyState = 1; if (this.onopen) this.onopen(); }
    recv(obj) { if (this.onmessage) this.onmessage({ data: JSON.stringify(obj) }); }
  }

  const store = {};
  const vibes = [];
  const tones = [];
  const warnings = [];
  const errors = [];
  const nav = opts.noVibrate
    ? { userAgent: opts.userAgent || '', maxTouchPoints: opts.maxTouchPoints || 0 }
    : { vibrate: (p) => { vibes.push(p); return true; }, userAgent: opts.userAgent || '' };
  if (opts.userActivation) nav.userActivation = opts.userActivation;
  class FakeAudioContext {
    constructor() { this.state = 'running'; this.currentTime = 0; this.destination = {}; }
    resume() { this.state = 'running'; return Promise.resolve(); }
    createBuffer() { return {}; }
    createBufferSource() { return { connect() {}, start() {} }; }
    createGain() { return { gain: { setValueAtTime() {}, exponentialRampToValueAtTime() {} }, connect() {} }; }
    createOscillator() {
      const osc = { type: 'sine', freq: 0, frequency: { setValueAtTime(f) { osc.freq = f; }, exponentialRampToValueAtTime() {} }, connect() {}, start() { tones.push(osc.freq); }, stop() {} };
      return osc;
    }
  }
  const win = {
    innerWidth: opts.width || 844,
    innerHeight: opts.height || 390,
    _listeners: {},
    addEventListener(tp, fn) { (this._listeners[tp] = this._listeners[tp] || []).push(fn); },
    removeEventListener(tp, fn) { const l = this._listeners[tp] || []; const i = l.indexOf(fn); if (i >= 0) l.splice(i, 1); },
    fire(tp, ev = {}) { (this._listeners[tp] || []).slice().forEach((fn) => fn(Object.assign({ type: tp }, ev))); },
    document: doc,
    location: { protocol: opts.protocol || (opts.isSecureContext ? 'https:' : 'http:'), host: 'tv.local:8080' },
    isSecureContext: opts.isSecureContext !== undefined ? !!opts.isSecureContext : false,
    navigator: nav,
    AudioContext: FakeAudioContext,
    localStorage: { getItem: (k) => (k in store ? store[k] : null), setItem: (k, v) => { store[k] = String(v); }, removeItem: (k) => { delete store[k]; } },
    sessionStorage: { getItem: () => null, setItem: () => {}, removeItem: () => {} },
    performance: { now: clock.now },
    setTimeout: clock.setTimeout,
    clearTimeout: clock.clear,
    setInterval: clock.setInterval,
    clearInterval: clock.clear,
    requestAnimationFrame: (fn) => clock.setTimeout(() => fn(clock.now()), 16),
    WebSocket: FakeWebSocket,
    screen: { width: opts.screenW || 390, height: opts.screenH || 844, orientation: { angle: 0 } },
    crypto: require('crypto').webcrypto,
    console: { log: console.log, error: (...a) => { errors.push(a.join(' ')); }, warn: (...a) => { warnings.push(a.join(' ')); } },
    Math, JSON, Promise, Object, Array, String, Number, Date, Uint8Array, Error, TypeError, isFinite, parseFloat, parseInt
  };
  if (opts.tiltPermission) {
    win.DeviceOrientationEvent = { requestPermission: () => Promise.resolve(opts.tiltPermission) };
  }
  win.window = win;
  vm.createContext(win);
  vm.runInContext(SRC, win, { filename: 'couchkit-phone.js' });
  return { win, doc, clock, sockets, store, vibes, tones, warnings, errors, CouchPhone: win.CouchPhone };
}

// ---- helpers ----
let pid = 100;
function ptr(node, type, x, y, id) {
  if (node && node.ownerDocument && node.ownerDocument.fireCapture) node.ownerDocument.fireCapture(type, { target: node });
  const ev = { type, pointerId: id, clientX: x, clientY: y, cancelable: true, defaultPrevented: false, preventDefault() { this.defaultPrevented = true; }, stopPropagation() { this._stop = true; } };
  node.dispatchEvent(ev);
  return ev;
}
function tapEl(node, id = ++pid) { ptr(node, 'pointerdown', 10, 10, id); ptr(node, 'pointerup', 10, 10, id); }
function click(node) { node.dispatchEvent({ type: 'click', preventDefault() {}, stopPropagation() {} }); }
const byClass = (root, cls) => root.walk((n) => n.classList.contains(cls));
const one = (root, cls) => { const r = byClass(root, cls); assert.ok(r.length, 'missing .' + cls); return r[0]; };
const widget = (root, id) => root.walk((n) => n.getAttribute('data-cpu-id') === id)[0] || null;
const states = (ws) => ws.sent.filter((m) => m.t === 's');
const lastState = (ws) => { const s = states(ws); return s[s.length - 1]; };
const actions = (ws, a) => ws.sent.filter((m) => m.t === 'm' && (a === undefined || m.a === a));
const near = (a, b, msg) => assert.ok(Math.abs(a - b) < 0.002, `${msg}: expected ${b}, got ${a}`);
const flushMicro = () => new Promise((r) => setImmediate(r));

function seated(env, index) {
  const ws = env.sockets[index === undefined ? env.sockets.length - 1 : index];
  ws.open();
  ws.recv({ t: 'ok', slot: 2 });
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
  await test('existing CouchPhone APIs preserved + mount exported', () => {
    const { CouchPhone } = makeEnv();
    ['loadProfile', 'saveProfile', 'compressAvatar', 'haptic', 'unlockAudio', 'setSoundMode', 'requestWakeLock', 'releaseWakeLock', 'connect', 'mount', 'defineWidget']
      .forEach((k) => assert.strictEqual(typeof CouchPhone[k], 'function', k));
  });

  await test('mount injects CSS once, builds chrome, single socket', () => {
    const env = makeEnv();
    const ui = env.CouchPhone.mount(env.doc.body, { title: 'Arena', left: { type: 'joystick' } });
    const css = env.doc.getElementById('couchphone-ui-css');
    assert.ok(css && css.parentNode === env.doc.head, 'style in head');
    for (const needle of ['touch-action:none', 'overscroll-behavior:none', '-webkit-user-select:none', 'env(safe-area-inset-top', '@media (min-width:600px)', 'max-width:520px'])
      assert.ok(css.textContent.includes(needle), 'css has ' + needle);
    const ui2 = env.CouchPhone.mount(env.doc.body, { center: { type: 'text', text: 'x' } });
    assert.strictEqual(env.doc.head.walk((n) => n.id === 'couchphone-ui-css').length, 1, 'css injected once');
    assert.ok(ui.el.classList.contains('cpu-root') && ui.el.classList.contains('cpu-landscape'));
    assert.strictEqual(one(ui.el, 'cpu-title').textContent, 'Arena');
    assert.ok(env.doc.documentElement.classList.contains('cpu-lock'));
    ui2.destroy();
    assert.strictEqual(env.sockets.length, 2);
    const ws = seated(env, 0);
    assert.strictEqual(one(ui.el, 'cpu-seat').textContent, 'P2');
    assert.ok(one(ui.el, 'cpu-dot').classList.contains('cpu-on'));
    ui.destroy();
    assert.ok(!ui.el.parentNode, 'root removed');
    assert.ok(ws.sent.some((m) => m.t === 'bye'), 'socket closed with bye');
  });

  await test('joystick: dynamic origin, deadzone, clamp, spring-back, edge haptic, 60 Hz coalescing', () => {
    const env = makeEnv();
    const ui = env.CouchPhone.mount(env.doc.body, { left: { type: 'joystick', id: 'move' } });
    const ws = seated(env);
    const area = one(widget(ui.el, 'move'), 'cpu-stick');
    area._rect = { left: 0, top: 0, width: 300, height: 300 };
    const knob = one(area, 'cpu-stick-knob');
    // radius = clamp(300*0.3, 44, 96) = 90; dynamic origin at the touch point
    ptr(area, 'pointerdown', 100, 100, 1);
    assert.ok(area.captured.has(1), 'pointer captured');
    assert.strictEqual(one(area, 'cpu-stick-base').style.left, '100px');
    ptr(area, 'pointermove', 105, 100, 1); // inside deadzone
    assert.deepStrictEqual([ui.state().mx, ui.state().my], [0, 0]);
    ptr(area, 'pointermove', 160, 100, 1); // 60/90 = .667 -> (.667-.12)/.88
    near(ui.state().mx, 0.621, 'rescaled deadzone');
    const vibBefore = env.vibes.length;
    ptr(area, 'pointermove', 100, -500, 1); // far past the edge -> clamped to unit circle
    assert.strictEqual(ui.state().my, -1);
    assert.strictEqual(ui.state().mx, 0);
    assert.strictEqual(knob.style.transform, 'translate3d(0.0px,-90.0px,0)');
    assert.ok(env.vibes.length > vibBefore, 'edge haptic tick');
    env.clock.advance(40); // let the previous 16 ms throttle window lapse
    const before = states(ws).length;
    ptr(area, 'pointermove', 130, 100, 1);
    ptr(area, 'pointermove', 140, 100, 1);
    ptr(area, 'pointermove', 150, 100, 1);
    assert.strictEqual(states(ws).length, before + 1, 'first move sends immediately, rest coalesce');
    env.clock.advance(16);
    assert.strictEqual(states(ws).length, before + 2, 'coalesced frame flushed within 16ms');
    near(lastState(ws).mx, (50 / 90 - 0.12) / 0.88, 'latest value sent');
    env.clock.advance(100);
    assert.strictEqual(states(ws).length, before + 2, 'no resend without change');
    ptr(area, 'pointerup', 150, 100, 1);
    assert.strictEqual(knob.style.transform, 'translate3d(0px,0px,0)', 'knob springs back');
    env.clock.advance(16);
    assert.deepStrictEqual([lastState(ws).mx, lastState(ws).my], [0, 0]);
    assert.strictEqual(lastState(ws).n, 'Player');
  });

  await test('twin-stick: independent pointer IDs drive mx/my and rx/ry simultaneously', () => {
    const env = makeEnv();
    const ui = env.CouchPhone.mount(env.doc.body, {
      left: { type: 'joystick', id: 'move', axis: 'left' },
      right: { type: 'joystick', id: 'aim', axis: 'right', mode: 'static', shoulder: { label: 'R1', bit: 5 } }
    });
    const ws = seated(env);
    const move = one(widget(ui.el, 'move'), 'cpu-stick');
    const aim = one(widget(ui.el, 'aim'), 'cpu-stick');
    move._rect = { left: 0, top: 0, width: 300, height: 300 };
    aim._rect = { left: 500, top: 0, width: 300, height: 300 };
    ptr(move, 'pointerdown', 100, 100, 1);
    ptr(aim, 'pointerdown', 650, 150, 2); // static: origin = center (650,150)
    ptr(move, 'pointermove', 100, 400, 1);
    ptr(aim, 'pointermove', 900, 150, 2);
    ptr(move, 'pointermove', 400, 100, 2); // foreign pointer on the left stick is ignored
    let s = ui.state();
    assert.deepStrictEqual([s.mx, s.my, s.rx, s.ry], [0, 1, 1, 0]);
    ptr(move, 'pointerup', 100, 400, 1);
    s = ui.state();
    assert.deepStrictEqual([s.mx, s.my, s.rx, s.ry], [0, 0, 1, 0], 'releasing left keeps right');
    const shoulder = widget(ui.el, 'aim/shoulder');
    assert.ok(shoulder && shoulder.classList.contains('cpu-btn-sm'), 'shoulder button rendered');
    const n = states(ws).length;
    ptr(shoulder, 'pointerdown', 0, 0, 3);
    assert.strictEqual(states(ws).length, n + 1, 'button edge sends immediately');
    assert.strictEqual(lastState(ws).b, 1 << 5);
    assert.strictEqual(lastState(ws).rx, 1);
    ptr(shoulder, 'pointerup', 0, 0, 3);
    assert.strictEqual(lastState(ws).b, 0);
  });

  await test('tilt: iOS permission prompt, landscape-aware mapping, deadzone, recenter, gauge', async () => {
    const env = makeEnv({ isSecureContext: true, tiltPermission: 'granted', width: 390, height: 844 });
    const ui = env.CouchPhone.mount(env.doc.body, { center: { type: 'tilt', id: 'wheel', axis: 'right', recenterButton: true } });
    const ws = seated(env);
    const w = widget(ui.el, 'wheel');
    const perm = one(w, 'cpu-perm');
    assert.ok(!perm.classList.contains('cpu-none'), 'permission button shown');
    env.win.fire('deviceorientation', { beta: 0, gamma: 30 });
    assert.strictEqual(ui.state().rx, 0, 'no listening before permission');
    click(perm);
    await flushMicro();
    assert.ok(perm.classList.contains('cpu-none'), 'permission button hidden after grant');
    env.win.fire('deviceorientation', { beta: 0, gamma: 20 }); // portrait: gamma steers
    near(ui.state().rx, (20 - 4) / 31, 'portrait gamma mapping');
    assert.strictEqual(one(w, 'cpu-gauge-fill').style.width, '25.8%');
    assert.strictEqual(one(w, 'cpu-gauge-fill').style.left, '50.0%');
    env.win.fire('deviceorientation', { beta: 0, gamma: 3 });
    assert.strictEqual(ui.state().rx, 0, 'inside deadzone');
    env.win.fire('deviceorientation', { beta: 0, gamma: -90 });
    assert.strictEqual(ui.state().rx, -1, 'clamped at maxAngle');
    assert.strictEqual(one(w, 'cpu-gauge-fill').style.left, '0.0%');
    env.win.screen.orientation.angle = 90; // landscape: beta steers
    env.win.fire('deviceorientation', { beta: 12, gamma: 70 });
    near(ui.state().rx, (12 - 4) / 31, 'landscape-left beta mapping');
    env.win.screen.orientation.angle = 270;
    env.win.fire('deviceorientation', { beta: 12, gamma: 70 });
    near(ui.state().rx, -(12 - 4) / 31, 'landscape-right inverted beta');
    const rec = one(ui.el, 'cpu-recenter');
    assert.ok(!rec.classList.contains('cpu-none'), 'RECENTER chip visible');
    click(rec);
    assert.strictEqual(ui.state().rx, 0, 'recentered to current pose');
    env.win.fire('deviceorientation', { beta: 0, gamma: 70 }); // angle 270 => raw = -beta = 0; offset = -12 -> +12
    near(ui.state().rx, (12 - 4) / 31, 'relative to calibrated center');
    assert.strictEqual(ui.recenter(), true);
    assert.strictEqual(ui.state().rx, 0);
    env.clock.advance(20);
    assert.strictEqual(lastState(ws).rx, 0);
    ui.destroy();
    assert.strictEqual((env.win._listeners.deviceorientation || []).length, 0, 'listener removed');
  });

  await test('tilt: denied permission shows note and never steers', async () => {
    const env = makeEnv({ isSecureContext: true, tiltPermission: 'denied' });
    const ui = env.CouchPhone.mount(env.doc.body, { center: { type: 'tilt', id: 't' } });
    click(one(ui.el, 'cpu-perm'));
    await flushMicro();
    const note = one(ui.el, 'cpu-tilt-note');
    assert.ok(!note.classList.contains('cpu-none') && /DENIED/.test(note.textContent));
    env.win.fire('deviceorientation', { beta: 0, gamma: 30 });
    assert.strictEqual(ui.state().mx, 0);
  });

  await test('hold-to-confirm ring: early release cancels, full hold fires once', () => {
    const env = makeEnv();
    const ui = env.CouchPhone.mount(env.doc.body, {
      right: { type: 'buttons', id: 'acts', layout: 'stack', items: [
        { id: 'fold', label: 'FOLD', color: 'red', action: 'fold', holdMs: 600 },
        { id: 'jump', label: 'A', sublabel: 'JUMP', color: 'green', bit: 0 }
      ] }
    });
    const ws = seated(env);
    const [foldBtn, jumpBtn] = byClass(ui.el, 'cpu-btn');
    const fill = one(foldBtn, 'cpu-ring-fill');
    const C = (2 * Math.PI * 44).toFixed(2);
    assert.strictEqual(fill.style.strokeDashoffset, C, 'ring starts empty');
    ptr(foldBtn, 'pointerdown', 0, 0, 7);
    assert.ok(foldBtn.classList.contains('cpu-holding'));
    assert.strictEqual(fill.style.strokeDashoffset, '0.00', 'ring animating to full');
    assert.strictEqual(fill.style.transition, 'stroke-dashoffset 600ms linear');
    env.clock.advance(300);
    ptr(foldBtn, 'pointerup', 0, 0, 7);
    assert.strictEqual(fill.style.strokeDashoffset, C, 'ring rewinds on early release');
    env.clock.advance(1000);
    assert.strictEqual(actions(ws, 'fold').length, 0, 'early release sends nothing');
    ptr(foldBtn, 'pointerdown', 0, 0, 8);
    env.clock.advance(599);
    assert.strictEqual(actions(ws, 'fold').length, 0);
    env.clock.advance(2);
    assert.strictEqual(actions(ws, 'fold').length, 1, 'fires at holdMs');
    assert.ok(actions(ws, 'fold')[0].tok, 'action tagged with seat token');
    assert.ok(foldBtn.classList.contains('cpu-confirmed'));
    env.clock.advance(500);
    ptr(foldBtn, 'pointerup', 0, 0, 8);
    assert.strictEqual(actions(ws, 'fold').length, 1, 'fires once');
    // bit button: immediate edge, independent pointer
    ptr(jumpBtn, 'pointerdown', 0, 0, 9);
    assert.strictEqual(lastState(ws).b, 1);
    ptr(jumpBtn, 'pointerup', 0, 0, 9);
    assert.strictEqual(lastState(ws).b, 0);
    assert.strictEqual(one(jumpBtn, 'cpu-sub').textContent, 'JUMP');
    ui.patch({ fold: { disabled: true, label: 'WAIT' } });
    assert.ok(foldBtn.classList.contains('cpu-disabled'));
    assert.strictEqual(one(foldBtn, 'cpu-label').textContent, 'WAIT');
    ptr(foldBtn, 'pointerdown', 0, 0, 10);
    env.clock.advance(700);
    assert.strictEqual(actions(ws, 'fold').length, 1, 'disabled button ignored');
  });

  await test('bettingBar stepper: step/clamp, presets, raise injects amt, live patch', () => {
    const env = makeEnv({ width: 390, height: 844 });
    const ui = env.CouchPhone.mount(env.doc.body, { center: { type: 'bettingBar', id: 'bet', value: 20, step: 10, min: 10, max: 200, pot: 120,
      presets: ['MIN', '½ POT', 'POT', 'ALL-IN'],
      actions: [{ label: 'CALL', action: 'call', color: 'blue' }, { id: 'raise', label: 'RAISE', action: 'raise', color: 'gold', holdMs: 400 }] } });
    const ws = seated(env);
    const w = widget(ui.el, 'bet');
    const amt = one(w, 'cpu-amt');
    const plus = one(w, 'cpu-step-plus'), minus = one(w, 'cpu-step-minus');
    assert.strictEqual(amt.textContent, '20');
    tapEl(plus);
    assert.strictEqual(amt.textContent, '30');
    tapEl(minus); tapEl(minus); tapEl(minus);
    assert.strictEqual(amt.textContent, '10', 'clamped at min');
    const presets = byClass(one(w, 'cpu-presets'), 'cpu-btn');
    assert.deepStrictEqual(presets.map((p) => one(p, 'cpu-label').textContent), ['MIN', '½ POT', 'POT', 'ALL-IN']);
    tapEl(presets[2]); assert.strictEqual(amt.textContent, '120');
    tapEl(presets[3]); assert.strictEqual(amt.textContent, '200');
    tapEl(plus); assert.strictEqual(amt.textContent, '200', 'clamped at max');
    tapEl(presets[1]); assert.strictEqual(amt.textContent, '60');
    // auto-repeat while holding +
    ptr(plus, 'pointerdown', 0, 0, 40);
    env.clock.advance(420 + 90 * 2);
    ptr(plus, 'pointerup', 0, 0, 40);
    assert.strictEqual(amt.textContent, '100', '1 tap + 3 repeats');
    const [callBtn, raiseBtn] = byClass(one(w, 'cpu-actions'), 'cpu-btn');
    tapEl(callBtn);
    assert.deepStrictEqual(actions(ws, 'call').map((m) => m.amt), [undefined], 'call has no amt');
    ptr(raiseBtn, 'pointerdown', 0, 0, 41);
    env.clock.advance(450);
    ptr(raiseBtn, 'pointerup', 0, 0, 41);
    assert.strictEqual(actions(ws, 'raise').length, 1);
    assert.strictEqual(actions(ws, 'raise')[0].amt, 100, 'raise carries amt');
    ui.patch({ bet: { max: 80, pot: null }, raise: { label: 'ALL IN' } });
    assert.strictEqual(amt.textContent, '80', 'value re-clamped to new max');
    assert.ok(presets[2].classList.contains('cpu-disabled'), 'POT preset disabled without pot');
    assert.strictEqual(one(raiseBtn, 'cpu-label').textContent, 'ALL IN');
    ui.patch({ bet: { value: 50 } });
    assert.strictEqual(amt.textContent, '50');
    // reflow keeps the stepper value
    env.win.innerWidth = 844; env.win.innerHeight = 390; env.win.fire('resize');
    assert.ok(ui.el.classList.contains('cpu-landscape'));
    assert.strictEqual(one(widget(ui.el, 'bet'), 'cpu-amt').textContent, '50', 'value survives reflow');
  });

  await test('locked orientation shows rotate overlay and blocks input', () => {
    const env = makeEnv({ width: 390, height: 844 });
    const ui = env.CouchPhone.mount(env.doc.body, { orientation: 'landscape', title: 'Tilt Racing', right: { type: 'button', id: 'gas', bit: 0, label: 'GAS' } });
    const ws = seated(env);
    assert.ok(ui.el.classList.contains('cpu-rotate-on'), 'overlay visible in portrait');
    assert.ok(ui.el.classList.contains('cpu-landscape'), 'layout stays landscape');
    assert.strictEqual(one(ui.el, 'cpu-rotate-text').textContent, 'ROTATE DEVICE TO LANDSCAPE');
    assert.ok(one(ui.el, 'cpu-grip').classList.contains('cpu-none'), 'no grip toggle when locked');
    const gas = widget(ui.el, 'gas');
    ptr(gas, 'pointerdown', 0, 0, 1);
    assert.ok(!states(ws).some((s) => s.b), 'input blocked under overlay');
    env.win.innerWidth = 844; env.win.innerHeight = 390; env.win.fire('resize');
    assert.ok(!ui.el.classList.contains('cpu-rotate-on'), 'overlay hidden when rotated');
    assert.strictEqual(widget(ui.el, 'gas'), gas, 'no rebuild needed');
    ptr(gas, 'pointerdown', 0, 0, 2);
    assert.strictEqual(lastState(ws).b, 1);
    env.win.innerWidth = 390; env.win.innerHeight = 844; env.win.fire('orientationchange');
    assert.ok(ui.el.classList.contains('cpu-rotate-on'));
    assert.strictEqual(lastState(ws).b, 0, 'held button released when overlay appears');
    const env2 = makeEnv({ width: 844, height: 390 });
    const ui2 = env2.CouchPhone.mount(env2.doc.body, { orientation: 'portrait', center: { type: 'text', text: 'x' } });
    assert.ok(ui2.el.classList.contains('cpu-rotate-on'));
    assert.ok(ui2.el.classList.contains('cpu-rotate-to-portrait'));
    assert.strictEqual(one(ui2.el, 'cpu-rotate-text').textContent, 'ROTATE DEVICE TO PORTRAIT');
  });

  await test('auto orientation reflows, honors portrait override, grip toggle persists', () => {
    const env = makeEnv({ width: 844, height: 390 });
    const spec = {
      left: { type: 'joystick', id: 'move' },
      center: { type: 'text', id: 'status', text: 'READY' },
      right: { type: 'dpad', id: 'pad' },
      portrait: { center: [{ type: 'text', id: 'status', text: 'READY' }, { type: 'text', id: 'portrait-only', text: 'P' }] }
    };
    const ui = env.CouchPhone.mount(env.doc.body, spec);
    assert.strictEqual(ui.orientation(), 'landscape');
    const stage = one(ui.el, 'cpu-stage');
    assert.deepStrictEqual(stage.childNodes.map((z) => z.className), ['cpu-zone cpu-left', 'cpu-zone cpu-center', 'cpu-zone cpu-right']);
    assert.strictEqual(widget(ui.el, 'portrait-only'), null);
    ui.patch({ status: 'GO!' });
    env.win.innerWidth = 390; env.win.innerHeight = 844; env.win.fire('resize');
    assert.strictEqual(ui.orientation(), 'portrait');
    assert.ok(ui.el.classList.contains('cpu-portrait'));
    assert.ok(one(ui.el, 'cpu-stage').classList.contains('cpu-morph'));
    assert.deepStrictEqual(stage.childNodes.map((z) => z.className), ['cpu-zone cpu-center', 'cpu-thumbs']);
    assert.ok(widget(ui.el, 'portrait-only'), 'portrait override applied');
    assert.strictEqual(widget(ui.el, 'status').textContent, 'GO!', 'patch survives reflow');
    const grip = one(ui.el, 'cpu-grip');
    assert.ok(!grip.classList.contains('cpu-none'));
    assert.strictEqual(grip.textContent, 'AUTO');
    click(grip);
    assert.strictEqual(grip.textContent, 'PORTRAIT');
    assert.strictEqual(env.store.couchkit_grip_v1, 'portrait');
    env.win.innerWidth = 844; env.win.innerHeight = 390; env.win.fire('resize');
    assert.strictEqual(ui.orientation(), 'portrait', 'grip pins portrait in landscape viewport');
    click(grip);
    assert.strictEqual(grip.textContent, 'LANDSCAPE');
    assert.strictEqual(ui.orientation(), 'landscape');
    click(grip);
    assert.strictEqual(env.store.couchkit_grip_v1, 'auto');
    const env2 = makeEnv({ width: 844, height: 390 });
    env2.store.couchkit_grip_v1 = 'portrait';
    const ui2 = env2.CouchPhone.mount(env2.doc.body, spec);
    assert.strictEqual(ui2.orientation(), 'portrait', 'persisted grip restored');
  });

  await test('dpad: 4-way slide tracking and 8-way diagonals on bits 12..15', () => {
    const env = makeEnv();
    const ui = env.CouchPhone.mount(env.doc.body, { left: { type: 'dpad', id: 'd4' }, right: { type: 'dpad', id: 'd8', ways: 8 } });
    const ws = seated(env);
    const d4 = widget(ui.el, 'd4'), d8 = widget(ui.el, 'd8');
    d4._rect = { left: 0, top: 0, width: 200, height: 200 };
    d8._rect = { left: 300, top: 0, width: 200, height: 200 };
    ptr(d4, 'pointerdown', 100, 10, 1);
    assert.strictEqual(lastState(ws).b, 1 << 12, 'up');
    ptr(d4, 'pointermove', 190, 100, 1);
    assert.strictEqual(lastState(ws).b, 1 << 15, 'slide to right');
    ptr(d4, 'pointermove', 100, 105, 1);
    assert.strictEqual(lastState(ws).b, 0, 'center deadzone');
    ptr(d4, 'pointermove', 10, 120, 1);
    assert.strictEqual(lastState(ws).b, 1 << 14, 'left');
    ptr(d8, 'pointerdown', 480, 180, 2); // down-right diagonal
    assert.strictEqual(lastState(ws).b, (1 << 14) | (1 << 13) | (1 << 15), 'both pads merged');
    ptr(d4, 'pointerup', 0, 0, 1);
    assert.strictEqual(lastState(ws).b, (1 << 13) | (1 << 15));
    ptr(d8, 'pointermove', 320, 20, 2);
    assert.strictEqual(lastState(ws).b, (1 << 12) | (1 << 14), 'up-left');
    ptr(d8, 'pointercancel', 0, 0, 2);
    assert.strictEqual(lastState(ws).b, 0);
  });

  await test('phases + live couchLayout/couchPatch morph without reconnecting', () => {
    const env = makeEnv({ width: 390, height: 844 });
    const phasesSeen = [];
    const ui = env.CouchPhone.mount(env.doc.body, {
      title: 'Couch Poker',
      onPhase: (name) => phasesSeen.push(name),
      phases: {
        lobby: { center: { type: 'buzzer', id: 'buzz', label: 'READY', lockoutMs: 1500 } },
        betting: { title: 'Your Turn', center: [
          { type: 'cardTray', id: 'hand', peek: true, cards: ['AS', 'KH'], badge: '2 CARDS' },
          { type: 'bettingBar', id: 'bet', value: 20, step: 10, min: 10, max: 500, actions: [{ label: 'RAISE', action: 'raise' }] }
        ] }
      },
      initialPhase: 'lobby'
    });
    const ws = seated(env);
    assert.strictEqual(ui.phase(), 'lobby');
    assert.ok(widget(ui.el, 'buzz'));
    const buzzBtn = one(ui.el, 'cpu-buzzer');
    ptr(buzzBtn, 'pointerdown', 0, 0, 1); ptr(buzzBtn, 'pointerup', 0, 0, 1);
    assert.strictEqual(actions(ws, 'buzz').length, 1);
    ptr(buzzBtn, 'pointerdown', 0, 0, 2); ptr(buzzBtn, 'pointerup', 0, 0, 2);
    assert.strictEqual(actions(ws, 'buzz').length, 1, 'lockout blocks second buzz');
    assert.ok(widget(ui.el, 'buzz').classList.contains('cpu-locked'));
    env.clock.advance(1500);
    ptr(buzzBtn, 'pointerdown', 0, 0, 3); ptr(buzzBtn, 'pointerup', 0, 0, 3);
    assert.strictEqual(actions(ws, 'buzz').length, 2, 'buzz allowed after lockout');

    ws.recv({ t: 'm', d: { couchLayout: 'betting' } });
    assert.strictEqual(ui.phase(), 'betting');
    assert.strictEqual(widget(ui.el, 'buzz'), null, 'old phase torn down');
    const hand = widget(ui.el, 'hand');
    assert.ok(hand && widget(ui.el, 'bet'));
    assert.strictEqual(one(ui.el, 'cpu-title').textContent, 'Your Turn');
    assert.strictEqual(env.sockets.length, 1, 'no reconnect');
    assert.ok(hand.classList.contains('cpu-hidden'), 'cards hidden until peek');
    assert.strictEqual(one(hand, 'cpu-peek').textContent, 'HOLD TO PEEK');
    const zone = one(hand, 'cpu-peekzone');
    ptr(zone, 'pointerdown', 0, 0, 4);
    assert.ok(!hand.classList.contains('cpu-hidden'));
    ptr(zone, 'pointerup', 0, 0, 4);
    assert.deepStrictEqual(actions(ws, 'peek').map((m) => m.on), [true, false]);
    ws.recv({ t: 'm', d: { couchPatch: { hand: { badge: 'YOUR TURN', cards: ['QS', '10D', '?'] }, bet: { value: 120 }, title: 'Pot 300' } } });
    assert.strictEqual(one(hand, 'cpu-badge').textContent, 'YOUR TURN');
    const cards = byClass(hand, 'cpu-card');
    assert.deepStrictEqual(cards.map((c) => c.textContent), ['Q♠', '10♦', '']);
    assert.ok(cards[1].classList.contains('cpu-card-red') && cards[2].classList.contains('cpu-card-back'));
    assert.strictEqual(one(widget(ui.el, 'bet'), 'cpu-amt').textContent, '120');
    assert.strictEqual(one(ui.el, 'cpu-title').textContent, 'Pot 300');

    // button held across a morph is released on the TV side
    ws.recv({ t: 'm', d: { couchLayout: { name: 'action', right: { type: 'button', id: 'fire', bit: 2, label: 'FIRE' } } } });
    assert.strictEqual(ui.phase(), 'action');
    ptr(widget(ui.el, 'fire'), 'pointerdown', 0, 0, 5);
    assert.strictEqual(lastState(ws).b, 4);
    ws.recv({ t: 'm', d: { couchLayout: { center: { type: 'choices', id: 'q', prompt: '2 + 2 = ?', choices: ['3', '4', { label: 'Fish', value: 'fish' }] } } } });
    assert.strictEqual(lastState(ws).b, 0, 'held bit released on morph');
    assert.strictEqual(one(ui.el, 'cpu-title').textContent, 'Couch Poker', 'base title restored');
    const q = widget(ui.el, 'q');
    assert.strictEqual(one(q, 'cpu-prompt-card').textContent, '2 + 2 = ?');
    const choiceBtns = byClass(q, 'cpu-btn');
    assert.strictEqual(choiceBtns.length, 3);
    tapEl(choiceBtns[1]);
    assert.deepStrictEqual(actions(ws, 'answer').map((m) => m.choice), [1]);
    assert.ok(choiceBtns[1].classList.contains('cpu-picked'));
    assert.ok(choiceBtns[0].classList.contains('cpu-disabled') && choiceBtns[2].classList.contains('cpu-disabled'));
    tapEl(choiceBtns[0]);
    assert.strictEqual(actions(ws, 'answer').length, 1, 'locked after answering');
    ui.patch({ q: { prompt: 'Next?', choices: ['A', 'B'] } });
    const nextBtns = byClass(widget(ui.el, 'q'), 'cpu-btn');
    assert.ok(!nextBtns[0].classList.contains('cpu-disabled'), 'new question unlocks');
    tapEl(nextBtns[0]);
    assert.deepStrictEqual(actions(ws, 'answer').map((m) => m.choice), [1, 0]);
    assert.strictEqual(ui.setPhase('lobby'), true);
    assert.ok(widget(ui.el, 'buzz'));
    assert.strictEqual(ui.setPhase('nope'), false);
    assert.ok(env.warnings.some((w) => w.includes('unknown phase "nope"')), 'unknown phase warns');
    assert.deepStrictEqual(phasesSeen, ['betting', 'action', null, 'lobby']);
    assert.strictEqual(env.sockets.length, 1, 'still one socket after all morphs');
  });

  await test('lobby widget without cfg.id still receives couchPatch.lobby', () => {
    const env = makeEnv();
    const ui = env.CouchPhone.mount(env.doc.body, { center: { type: 'lobby', title: 'TSUMIKI' } });
    const ws = seated(env);
    const w = widget(ui.el, 'lobby');
    assert.ok(w, 'unnamed lobby widget mounts under the default "lobby" id');
    ws.recv({ t: 'm', d: { couchPatch: { lobby: { isHost: true, canStart: true, humanCount: 2, readyCount: 2 } } } });
    const start = one(w, 'cpu-lobby-start');
    assert.ok(!start.classList.contains('cpu-none'), 'host START visible via default id');
    const status = one(w, 'cpu-lobby-status');
    assert.ok(status.textContent.indexOf('2 players') === 0, 'status patched via default id: ' + status.textContent);
  });

  await test('prompt widget sends trimmed text and clears', () => {
    const env = makeEnv({ width: 390, height: 844 });
    const ui = env.CouchPhone.mount(env.doc.body, { center: { type: 'prompt', id: 'p', label: 'YOUR ANSWER', maxLength: 10 } });
    const ws = seated(env);
    const input = byClass(ui.el, 'cpu-input')[0];
    assert.strictEqual(input.tagName, 'INPUT');
    const send = one(widget(ui.el, 'p'), 'cpu-btn');
    tapEl(send);
    assert.strictEqual(actions(ws, 'prompt').length, 0, 'empty ignored');
    input.value = '  hello world, long  ';
    tapEl(send);
    assert.deepStrictEqual(actions(ws, 'prompt').map((m) => m.text), ['hello worl']);
    assert.strictEqual(input.value, '');
    input.value = 'enter';
    input.dispatchEvent({ type: 'keydown', key: 'Enter', preventDefault() {} });
    assert.deepStrictEqual(actions(ws, 'prompt').map((m) => m.text), ['hello worl', 'enter']);
  });

  await test('defineWidget plugs custom widgets into the state loop', () => {
    const env = makeEnv();
    env.CouchPhone.defineWidget('pedal', (cfg, ctx) => {
      const el = env.doc.createElement('div');
      el.addEventListener('pointerdown', () => ctx.setAxes('left', 0, -1));
      return { el };
    });
    const ui = env.CouchPhone.mount(env.doc.body, { right: { type: 'pedal', id: 'gas' } });
    const ws = seated(env);
    ptr(widget(ui.el, 'gas'), 'pointerdown', 0, 0, 1);
    assert.strictEqual(lastState(ws).my, -1);
  });

  await test('iPhone <input switch> Taptic tick fires on user gesture; async server pulse uses Web Audio + visual flash', async () => {
    const activation = { isActive: false };
    const env = makeEnv({
      noVibrate: true,
      nativeSwitch: true,
      userAgent: 'Mozilla/5.0 (iPhone; CPU iPhone OS 18_4 like Mac OS X) AppleWebKit/605.1.15',
      userActivation: activation,
      width: 390,
      height: 844
    });
    await env.CouchPhone.unlockAudio();
    const ui = env.CouchPhone.mount(env.doc.body, { center: { type: 'buzzer', id: 'bz' } });
    const ws = seated(env);

    // 1. Local tap during user gesture -> clicks hidden switch label, skips fallback tone
    activation.isActive = true;
    tapEl(one(widget(ui.el, 'bz'), 'cpu-buzzer'));
    activation.isActive = false;
    const sw = env.doc.getElementById('ck-ios-haptic-switch');
    assert.ok(sw, 'mounted hidden switch input');
    assert.strictEqual(sw.clicks, 1, 'toggled iOS switch once on tap');
    assert.strictEqual(env.tones.length, 0, 'real Taptic tick suppresses fallback audio click');
    assert.ok(!ui.el.classList.contains('cpu-haptic-flash'), 'no fallback flash when Taptic fired');

    // 2. Unsolicited WebSocket haptic pulse from TV -> no active gesture, falls back to Web Audio + visual flash
    env.clock.advance(500);
    ws.recv({ t: 'h', ms: 40 });
    assert.strictEqual(sw.clicks, 1, 'server pulse does not fake switch click outside user gesture');
    assert.strictEqual(env.tones.length, 1, 'server pulse plays Web Audio fallback thud');
    assert.ok(ui.el.classList.contains('cpu-haptic-flash'), 'server pulse shows subtle visual border flash');
    env.clock.advance(120);
    assert.ok(!ui.el.classList.contains('cpu-haptic-flash'), 'visual flash clears after 110ms');
  });

  await test('desktop Safari with native switch uses Web Audio fallback (no Taptic Engine on Mac)', async () => {
    const env = makeEnv({
      noVibrate: true,
      nativeSwitch: true,
      userAgent: 'Mozilla/5.0 (Macintosh; Intel Mac OS X 14_5) AppleWebKit/605.1.15',
      userActivation: { isActive: true }
    });
    await env.CouchPhone.unlockAudio();
    const vibrated = env.CouchPhone.haptic('tap');
    assert.strictEqual(vibrated, false);
    assert.strictEqual(env.doc.getElementById('ck-ios-haptic-switch'), null);
    assert.strictEqual(env.tones.length, 1);
  });

  await test('hidden background tab yields seat instead of ping-pong reconnecting, then revives on visible', () => {
    const env = makeEnv();
    const conn = env.CouchPhone.connect();
    assert.strictEqual(env.sockets.length, 1);
    const ws1 = env.sockets[0];
    ws1.open();
    ws1.recv({ t: 'ok', slot: 1 });
    env.clock.advance(200);
    assert.strictEqual(conn.state().status, 'seated');

    // Simulate user scanning QR code again into a new foreground tab (marking this old tab hidden and closing ws1)
    env.doc.visibilityState = 'hidden';
    if (ws1.onclose) ws1.onclose();
    env.clock.advance(5000);
    assert.strictEqual(env.sockets.length, 1, 'hidden tab must not reconnect and steal seat from foreground tab');

    // Returning to this tab revives the connection immediately
    env.doc.visibilityState = 'visible';
    env.doc.fireCapture('visibilitychange');
    assert.strictEqual(env.sockets.length, 2, 'visible tab reconnects cleanly');
    conn.close();
  });

  await test('full + server close preserves full status and reconnects with backoff until seated', () => {
    const env = makeEnv();
    const states = [];
    let fullCount = 0, seatedSlot = 0;
    const conn = env.CouchPhone.connect({
      minDelay: 800,
      maxDelay: 3000,
      onState: (st) => states.push(st),
      onFull: () => { fullCount++; },
      onSeat: (s) => { seatedSlot = s; }
    });
    const ws1 = env.sockets[0];
    ws1.open();
    ws1.recv({ t: 'full' });
    if (ws1.onclose) ws1.onclose();
    assert.strictEqual(conn.state().status, 'full', 'status stays full across server close');
    assert.strictEqual(fullCount, 1);

    // Backoff step 1 (800ms): still full
    env.clock.advance(799);
    assert.strictEqual(env.sockets.length, 1);
    env.clock.advance(1);
    assert.strictEqual(env.sockets.length, 2);
    assert.strictEqual(conn.state().status, 'full', 'status stays full while retrying');
    const ws2 = env.sockets[1];
    ws2.open();
    ws2.recv({ t: 'full' });
    if (ws2.onclose) ws2.onclose();
    assert.strictEqual(fullCount, 2);
    assert.strictEqual(conn.state().status, 'full');

    // Backoff step 2 (round(800 * 1.6) = 1280ms): seat opens
    env.clock.advance(1279);
    assert.strictEqual(env.sockets.length, 2);
    env.clock.advance(1);
    assert.strictEqual(env.sockets.length, 3);
    const ws3 = env.sockets[2];
    ws3.open();
    ws3.recv({ t: 'ok', slot: 2 });
    env.clock.advance(200);
    assert.strictEqual(conn.state().status, 'seated');
    assert.strictEqual(seatedSlot, 2);
    assert.ok(!states.includes('reconnecting'), 'full retry must not flicker through reconnecting');
    conn.close();
  });

  await test('button haptic:false suppresses haptics on tap, holdMs, buzzer, and joystick shoulder', () => {
    const env = makeEnv();
    const ui = env.CouchPhone.mount(env.doc.body, {
      left: {
        type: 'joystick',
        id: 'stick',
        mode: 'static',
        deadzone: 1.5,
        shoulder: {
          label: 'BOOST',
          sublabel: 'SILENT',
          color: 'gold',
          action: 'boost',
          payload: { tier: 2 },
          haptic: false
        }
      },
      center: {
        type: 'buzzer',
        id: 'bz',
        label: 'BUZZ',
        sublabel: 'HOLD',
        payload: { round: 3 },
        haptic: false,
        holdMs: 300,
        lockoutMs: 500
      },
      right: {
        type: 'buttons',
        id: 'acts',
        items: [
          { id: 'muted', label: 'MUTE', action: 'muteAct', haptic: false },
          { id: 'def', label: 'DEF', action: 'defAct' },
          { id: 'num', label: 'NUM', action: 'numAct', haptic: 25 },
          { id: 'holdMuted', label: 'HOLD', action: 'holdAct', holdMs: 250, haptic: false }
        ]
      }
    });
    const ws = seated(env);

    // 1. Tap button with haptic: false suppresses vibration while still firing action
    const [mutedBtn, defBtn, numBtn, holdMutedBtn] = byClass(widget(ui.el, 'acts'), 'cpu-btn');
    const v0 = env.vibes.length;
    tapEl(mutedBtn);
    assert.strictEqual(actions(ws, 'muteAct').length, 1, 'muted button still sends action');
    assert.strictEqual(env.vibes.length, v0, 'haptic:false suppresses ctx.haptic on tap');

    // Default button fires light haptic; numeric haptic fires exact ms
    tapEl(defBtn);
    assert.strictEqual(env.vibes.length, v0 + 1, 'default button triggers haptic');
    tapEl(numBtn);
    assert.strictEqual(env.vibes.length, v0 + 2, 'numeric haptic triggers vibration');
    assert.strictEqual(env.vibes[env.vibes.length - 1], 25);

    // Live patch toggling haptic false <-> kind works dynamically
    const vPatch = env.vibes.length;
    ui.patch({ def: { haptic: false }, muted: { haptic: 'heavy' } });
    tapEl(defBtn);
    assert.strictEqual(env.vibes.length, vPatch, 'patching haptic:false mutes button');
    tapEl(mutedBtn);
    assert.strictEqual(env.vibes.length, vPatch + 1, 'patching haptic kind re-enables button');

    // 2. holdMs button with haptic: false suppresses both hold-start and confirm haptics
    const vHold = env.vibes.length;
    ptr(holdMutedBtn, 'pointerdown', 0, 0, 20);
    assert.strictEqual(env.vibes.length, vHold, 'haptic:false suppresses hold-start haptic');
    env.clock.advance(250);
    assert.strictEqual(actions(ws, 'holdAct').length, 1, 'hold button confirms after holdMs');
    assert.strictEqual(env.vibes.length, vHold, 'haptic:false suppresses confirm haptic');
    ptr(holdMutedBtn, 'pointerup', 0, 0, 20);

    // 3. Buzzer supports sublabel, payload, haptic:false (overrides default heavy), holdMs, disabled
    const bzWrap = widget(ui.el, 'bz');
    const bzBtn = one(bzWrap, 'cpu-buzzer');
    assert.strictEqual(one(bzBtn, 'cpu-sub').textContent, 'HOLD', 'buzzer renders sublabel');
    const vBuzz = env.vibes.length;
    ptr(bzBtn, 'pointerdown', 0, 0, 21);
    env.clock.advance(300);
    ptr(bzBtn, 'pointerup', 0, 0, 21);
    assert.strictEqual(actions(ws, 'buzz').length, 1, 'buzzer fires after holdMs');
    assert.strictEqual(actions(ws, 'buzz')[0].round, 3, 'buzzer merges payload');
    assert.strictEqual(env.vibes.length, vBuzz, 'buzzer haptic:false overrides heavy default');
    env.clock.advance(500);
    ui.patch({ bz: { disabled: true } });
    assert.ok(bzBtn.classList.contains('cpu-disabled'), 'buzzer honors disabled');
    ptr(bzBtn, 'pointerdown', 0, 0, 22);
    env.clock.advance(400);
    ptr(bzBtn, 'pointerup', 0, 0, 22);
    assert.strictEqual(actions(ws, 'buzz').length, 1, 'disabled buzzer ignores press');

    // 4. Joystick shoulder accepts full CouchPadButtonItem + deadzone clamps to 0.9
    const sh = widget(ui.el, 'stick/shoulder');
    assert.strictEqual(one(sh, 'cpu-sub').textContent, 'SILENT', 'shoulder renders sublabel');
    assert.ok(sh.classList.contains('cpu-c-gold'), 'shoulder honors color');
    const vSh = env.vibes.length;
    tapEl(sh);
    assert.strictEqual(actions(ws, 'boost').length, 1, 'shoulder fires action');
    assert.strictEqual(actions(ws, 'boost')[0].tier, 2, 'shoulder merges payload');
    assert.strictEqual(env.vibes.length, vSh, 'shoulder haptic:false suppresses haptic');

    const area = one(widget(ui.el, 'stick'), 'cpu-stick');
    area._rect = { left: 0, top: 0, width: 300, height: 300 }; // static center (150,150), radius 90
    ptr(area, 'pointerdown', 150, 150, 23);
    ptr(area, 'pointermove', 150 + 76.5, 150, 23); // mag 0.85 <= clamped 0.9 deadzone
    assert.strictEqual(ui.state().mx, 0, 'inside clamped 0.9 deadzone');
    ptr(area, 'pointermove', 150 + 90, 150, 23); // mag 1.0 -> (1 - 0.9) / (1 - 0.9) = 1
    near(ui.state().mx, 1, 'deadzone clamps to 0.9 so full deflection still reaches 1');
    ptr(area, 'pointerup', 150 + 90, 150, 23);
  });

  await test('capabilities: tilt fails loudly on HTTP without fallback and opts into drag with fallback:"drag"', () => {
    // 1. Plain HTTP without fallback -> loud missing-capability card, no silent drag wheel
    const envHttp = makeEnv({ isSecureContext: false });
    assert.strictEqual(envHttp.CouchPhone.isSecureContext(), false);
    assert.deepStrictEqual(Array.from(envHttp.CouchPhone.widgetRequirements('tilt')), ['secureContext']);
    const uiErr = envHttp.CouchPhone.mount(envHttp.doc.body, { center: { type: 'tilt', id: 'steer' } });
    const errEl = one(widget(uiErr.el, 'steer'), 'cpu-cap-error');
    assert.strictEqual(errEl.getAttribute('role'), 'alert');
    assert.strictEqual(errEl.getAttribute('data-cpu-error'), 'missing-capability');
    assert.strictEqual(errEl.getAttribute('data-cpu-missing'), 'secureContext');
    assert.ok(errEl.textContent.includes('tilt') && errEl.textContent.includes('HTTPS'), 'phone error states what is missing');
    assert.strictEqual(byClass(uiErr.el, 'cpu-wheel').length, 0, 'must not silently degrade to wheel');
    const logged = envHttp.errors.find(m => m.includes('tilt') && m.includes('secureContext'));
    assert.ok(logged, 'console.error logged');
    const shim = fs.readFileSync(process.argv[3], 'utf8');
    for (const message of [logged, one(errEl, 'cpu-cap-hint').textContent]) {
      const call = message.match(/CouchKit\.configure\([^)]+\)/);
      assert.ok(call, message);
      const tv = vm.createContext({ __CK_C_CREATE: () => 1, __CK_C_RESIZE() {} });
      vm.runInContext(shim, tv);
      const config = vm.runInContext(call[0], tv);
      assert.strictEqual(config.transport, 'relay');
      assert.strictEqual(config.relay.url, 'https://your-relay.example');
    }
    uiErr.destroy();

    // 2. Plain HTTP with explicit fallback: 'drag' -> drag wheel works
    const envFallback = makeEnv({ isSecureContext: false });
    const uiDrag = envFallback.CouchPhone.mount(envFallback.doc.body, { center: { type: 'tilt', id: 'steer', fallback: 'drag' } });
    assert.strictEqual(byClass(uiDrag.el, 'cpu-cap-error').length, 0, 'no error card with explicit fallback');
    const wheel = one(widget(uiDrag.el, 'steer'), 'cpu-wheel');
    const note = one(widget(uiDrag.el, 'steer'), 'cpu-tilt-note');
    assert.ok(!note.classList.contains('cpu-none') && note.textContent.includes('DRAG WHEEL'));
    const wEl = widget(uiDrag.el, 'steer');
    ptr(wEl, 'pointerdown', 100, 100, 31);
    ptr(wEl, 'pointermove', 210, 100, 31);
    assert.ok(uiDrag.state().mx > 0.5, 'explicit drag fallback steers on pointer drag');
    ptr(wEl, 'pointerup', 210, 100, 31);
    assert.strictEqual(uiDrag.state().mx, 0);
    assert.ok(wheel);
    uiDrag.destroy();
  });

  await test('capabilities: defineWidget meta.requires and per-widget requires gate HTTP unless fallback is set', () => {
    const envHttp = makeEnv({ isSecureContext: false });
    let mountedFallbacks = [];
    envHttp.CouchPhone.defineWidget('swing', (cfg) => {
      mountedFallbacks.push(cfg.fallback || null);
      const el = envHttp.doc.createElement('div');
      el.className = 'custom-swing';
      el.textContent = cfg.fallback ? 'FLICK' : 'SWING';
      return { el };
    }, { requires: ['secureContext'] });
    assert.deepStrictEqual(Array.from(envHttp.CouchPhone.widgetRequirements('swing')), ['secureContext']);

    // Without fallback -> fails loudly, factory not invoked
    const ui1 = envHttp.CouchPhone.mount(envHttp.doc.body, { center: { type: 'swing', id: 'sw1' } });
    assert.strictEqual(mountedFallbacks.length, 0, 'factory must not run when secureContext is missing without fallback');
    const err1 = one(widget(ui1.el, 'sw1'), 'cpu-cap-error');
    assert.ok(err1.textContent.includes('swing') && err1.textContent.includes("fallback: 'flick'"));
    ui1.destroy();

    // With explicit fallback: 'flick' -> factory runs
    const ui2 = envHttp.CouchPhone.mount(envHttp.doc.body, { center: { type: 'swing', id: 'sw2', fallback: 'flick' } });
    assert.deepStrictEqual(mountedFallbacks, ['flick']);
    assert.strictEqual(byClass(ui2.el, 'cpu-cap-error').length, 0);
    ui2.destroy();

    // Per-widget requires: ['secureContext'] on built-in button -> fails loudly on HTTP
    const ui3 = envHttp.CouchPhone.mount(envHttp.doc.body, { center: { type: 'button', id: 'secBtn', label: 'GO', action: 'go', requires: ['secureContext'] } });
    assert.strictEqual(byClass(widget(ui3.el, 'secBtn'), 'cpu-cap-error').length, 1);
    ui3.destroy();

    // Built-in secure widget names ('swing', 'motion') still render alert cards on HTTP even before defineWidget
    const envRaw = makeEnv({ isSecureContext: false });
    const uiRaw = envRaw.CouchPhone.mount(envRaw.doc.body, {
      widgets: [
        { type: 'swing', id: 'rawSwing' },
        { type: 'motion', id: 'rawMotion' },
        { type: 'tilt', id: 'nelTilt', fallback: '\u0085drag' },
        { type: 'button', id: 'nlReq', label: 'OK', action: 'ok', requires: ['secureContext\n'] }
      ]
    });
    assert.strictEqual(byClass(widget(uiRaw.el, 'rawSwing'), 'cpu-cap-error').length, 1, 'unregistered swing still shows secureContext alert on HTTP');
    assert.strictEqual(byClass(widget(uiRaw.el, 'rawMotion'), 'cpu-cap-error').length, 1, 'unregistered motion still shows secureContext alert on HTTP');
    assert.strictEqual(byClass(widget(uiRaw.el, 'nelTilt'), 'cpu-cap-error').length, 1, 'NEL-prefixed fallback is rejected consistently with Swift');
    assert.strictEqual(byClass(widget(uiRaw.el, 'nlReq'), 'cpu-cap-error').length, 0, 'non-exact secureContext\\n requirement is ignored consistently with Swift');
    uiRaw.destroy();

    // Under secure context -> factory runs without fallback
    const envHttps = makeEnv({ isSecureContext: true });
    assert.strictEqual(envHttps.CouchPhone.isSecureContext(), true);
    let ranSecure = false;
    envHttps.CouchPhone.defineWidget('swing', () => {
      ranSecure = true;
      const el = envHttps.doc.createElement('div');
      el.className = 'custom-swing';
      return { el };
    }, { requires: ['secureContext'] });
    const ui4 = envHttps.CouchPhone.mount(envHttps.doc.body, { center: { type: 'swing', id: 'sw4' } });
    assert.strictEqual(ranSecure, true);
    assert.strictEqual(byClass(ui4.el, 'cpu-cap-error').length, 0);
    ui4.destroy();
  });

  await test('ping latency: stamped pings, pong round trip, reported back, shown in the top bar; samples stamped', () => {
    const env = makeEnv();
    const ui = env.CouchPhone.mount(env.doc.body, { center: { type: 'text', text: 'x' } });
    const ws = seated(env);
    const rtt = one(ui.el, 'cpu-rtt');
    assert.ok(rtt.classList.contains('cpu-none'), 'hidden before a round trip');
    assert.strictEqual(ui.conn.latency().rttMs, null);
    env.clock.advance(1500);
    const pings = ws.sent.filter((m) => m.t === 'ping');
    assert.ok(pings.length >= 1, 'pinged');
    const p = pings[pings.length - 1];
    assert.ok(Number.isInteger(p.q) && p.q > 0, 'sequence number');
    assert.ok(p.c <= env.clock.now() && p.c > env.clock.now() - 1500, 'send stamp');
    assert.strictEqual(p.r, undefined, 'no rtt to report yet');
    env.clock.advance(30);
    const expected = env.clock.now() - p.c;
    ws.recv({ t: 'pong', q: p.q, c: p.c });
    const l = ui.conn.latency();
    assert.strictEqual(l.rttMs, expected);
    assert.strictEqual(l.rttP95Ms, expected);
    assert.strictEqual(l.count, 1);
    assert.strictEqual(rtt.textContent, Math.round(expected) + ' ms');
    assert.ok(!rtt.classList.contains('cpu-none'), 'shown after a round trip');
    ws.recv({ t: 'pong' });
    ws.recv({ t: 'pong', q: p.q + 5, c: 0 });
    ws.recv({ t: 'pong', q: p.q, c: p.c });
    ws.recv({ t: 'pong', q: 0, c: p.c });
    ws.recv({ t: 'pong', q: -1, c: p.c });
    ws.recv({ t: 'pong', q: p.q + 0.5, c: p.c });
    assert.strictEqual(ui.conn.latency().count, 1, 'bare, future, duplicate, non-positive, and float pongs are not timed');
    ws.sent.length = 0;
    env.clock.advance(1500);
    const next = ws.sent.filter((m) => m.t === 'ping').pop();
    assert.strictEqual(next.q, p.q + 1);
    assert.strictEqual(next.r, expected, 'reports the last round trip');
    ws.sent.length = 0;
    ui.conn.send({ t: 's', mx: 0, my: 0, rx: 0, ry: 0, b: 1 });
    const sample = ws.sent.filter((m) => m.t === 's').pop();
    assert.strictEqual(sample.c, env.clock.now(), 'sample carries its send time');
    // Reconnect resets latency state, and pongs while unseated (open/full) do not reveal rttEl.
    if (ws.onclose) ws.onclose();
    assert.strictEqual(ui.conn.latency().rttMs, null, 'disconnect clears RTT');
    assert.ok(rtt.classList.contains('cpu-none'), 'hidden on disconnect');
    env.clock.advance(1000);
    const ws2 = env.sockets[env.sockets.length - 1];
    ws2.open();
    env.clock.advance(1500);
    const p2 = ws2.sent.filter((m) => m.t === 'ping').pop();
    assert.strictEqual(p2.q, 1, 'sequence resets on reconnect');
    assert.strictEqual(p2.r, undefined, 'no stale RTT carried over across reconnect');
    env.clock.advance(20);
    ws2.recv({ t: 'pong', q: p2.q, c: p2.c });
    assert.ok(rtt.classList.contains('cpu-none'), 'RTT stays hidden while open/unseated');
    ws2.recv({ t: 'full' });
    env.clock.advance(1500);
    const p3 = ws2.sent.filter((m) => m.t === 'ping').pop();
    env.clock.advance(20);
    ws2.recv({ t: 'pong', q: p3.q, c: p3.c });
    assert.ok(rtt.classList.contains('cpu-none'), 'RTT stays hidden while full');
    assert.ok(ui.conn.latency().count >= 1, 'latency recorded before explicit close');
    ui.conn.close();
    assert.strictEqual(ui.conn.latency().rttMs, null, 'explicit close clears RTT');
    assert.strictEqual(ui.conn.latency().count, 0, 'explicit close clears RTT history');
    ui.destroy();
  });

  const failed = results.filter((r) => !r.ok);
  for (const r of results) console.log((r.ok ? 'PASS ' : 'FAIL ') + r.name + (r.ok ? '' : '\n' + r.error));
  console.log(failed.length ? `FAILED ${failed.length}/${results.length}` : `ALL PASS ${results.length}`);
  process.exit(failed.length ? 1 : 0);
})();
"""#
    #endif
}
