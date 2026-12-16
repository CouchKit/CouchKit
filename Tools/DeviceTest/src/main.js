// DeviceTest: runs one deterministic Three.js scene per launch, in one of four modes, for the Apple TV device
// test kit (scripts/device-test). The host (`DeviceTestHost`) is the tvOS app or ref/host.html.
//   caps    no scene: report the context's version strings, limits, extensions and a memory snapshot
//           (scripts/device-test/report-issue)
//   golden  render a few frames, read the frame back, save it (compared with the browser reference)
//   screen  keep drawing with the HUD composited while the runner takes a screenshot
//   perf    draw for `seconds`; report frame-interval percentiles, dropped frames and render CPU time
//   soak    draw for `seconds`; sample the memory footprint and report its slope after warmup
//   padload perf while synthetic phones (scripts/device-test/pad-load.mjs) stream input: waits for `padSeats`
//           phones, polls getGamepads() every frame like a game, counts the button-0 taps it sees, and adds
//           CouchKit.padStats() to the report
import * as THREE from 'three';
import manifest from '../scenes.json';
import { scenes } from './scenes/index.js';

const host = globalThis.DeviceTestHost;
let gl = CouchKit.gl;
const hud = CouchKit.canvas.getContext('2d');
const SCREEN_HOLD_SECONDS = 8;

const nextFrame = () => new Promise((resolve) => requestAnimationFrame(resolve));
// The TV runtime has no setTimeout (by design: timing comes from requestAnimationFrame), so the deadline is
// checked once per frame.
const withTimeout = (promise, ms, what) => new Promise((resolve, reject) => {
  let settled = false;
  promise.then((v) => { settled = true; resolve(v); }, (e) => { settled = true; reject(e); });
  const deadline = performance.now() + ms;
  const tick = () => {
    if (settled) return;
    if (performance.now() > deadline) reject(new Error(`${what} timed out after ${ms} ms`));
    else requestAnimationFrame(tick);
  };
  requestAnimationFrame(tick);
});

// Collects every pending GL error as "0x502@readback": the code and the phase that raised it. Under traceGL the
// entry also names the call that raised it, and repeats in a row are counted: "0x502@soak drawBuffers(Array) ×120".
function drainErrors(into, phase) {
  for (let n = 0; n < 256; n++) {
    let e = traced && traced.length ? traced.shift() : null;
    if (!e) {
      const code = traced ? rawGetError() : gl.getError();
      if (code === 0) return;
      e = { code, call: null, count: 1 };
    }
    into.push('0x' + e.code.toString(16) + '@' + phase + (e.call ? ' ' + e.call : '') + (e.count > 1 ? ' ×' + e.count : ''));
  }
  into.push('more errors@' + phase);
}

// Setup and the first frames of every run check getError after each GL call and queue each error with the call
// that raised it; golden and screen runs (a few frames) stay traced to the end. Perf and soak runs stop full
// tracing once timing starts, so both arms of an A/B pay the same small cost; from then on only the calls named in
// scenes.json knownGLErrors are checked, so a known error is still attributed (and doesn't fail the run) while any
// other error is reported without a call. The context's getError and drainErrors both take from the one queue.
let traced = null, tracing = false, rawGetError = null;
const knownCalls = new Set((manifest.knownGLErrors || []).map((k) => k.call));
function enqueue(code, call) {
  const last = traced[traced.length - 1];
  if (last && last.code === code && last.call === call) last.count++;
  else traced.push({ code, call, count: 1 });
}
function collect(call) {
  for (let code = rawGetError(), n = 0; code !== 0 && n < 8; code = rawGetError(), n++) enqueue(code, call);
}
function nextError() {
  const head = traced && traced[0];
  if (!head) return traced ? rawGetError() : gl.getError();
  if (--head.count === 0) traced.shift();
  return head.code;
}
const describe = (v) => (v === null || typeof v !== 'object' ? String(v)
  : ArrayBuffer.isView(v) ? `${v.constructor.name}(${v.length})` : (v.constructor && v.constructor.name) || 'object');
function traceGL() {
  const t = gl;
  rawGetError = () => t.getError();
  traced = [];
  tracing = true;
  collect('(before trace)');
  const wrapped = new Map();
  // The proxy's own target is an empty stand-in, so the context's read-only properties don't bind the proxy's
  // invariants; every read and write goes to the real context.
  gl = new Proxy(Object.create(Object.getPrototypeOf(t)), {
    get(_, key) {
      const value = Reflect.get(t, key, t);
      if (typeof value !== 'function' || key === 'constructor') return value;
      if (key === 'getError') return nextError;
      if (!wrapped.has(key)) {
        const known = knownCalls.has(key);
        wrapped.set(key, (...args) => {
          if (!tracing && !known) return value.apply(t, args);
          if (!tracing) collect(null);  // errors from untraced calls before this one stay unattributed
          const result = value.apply(t, args);
          collect(`${String(key)}(${args.map(describe).join(',').slice(0, 120)})`);
          return result;
        });
      }
      return wrapped.get(key);
    },
    set(_, key, value) { return Reflect.set(t, key, value, t); },
    has(_, key) { return key in t; },
  });
}

export function percentiles(values) {
  const s = Float64Array.from(values).sort();
  const at = (p) => (s.length ? Math.round(s[Math.min(s.length - 1, Math.floor(s.length * p))] * 100) / 100 : null);
  return { p50: at(0.5), p95: at(0.95), p99: at(0.99), max: s.length ? Math.round(s[s.length - 1] * 100) / 100 : null };
}

// Least-squares slope of [t seconds, MB] samples, in MB per minute.
export function slopePerMinute(samples) {
  const n = samples.length;
  if (n < 3) return null;
  const mx = samples.reduce((a, [t]) => a + t, 0) / n, my = samples.reduce((a, [, v]) => a + v, 0) / n;
  const sxx = samples.reduce((a, [t]) => a + (t - mx) ** 2, 0);
  const sxy = samples.reduce((a, [t, v]) => a + (t - mx) * (v - my), 0);
  return sxx > 0 ? Math.round((sxy / sxx) * 60 * 1000) / 1000 : null;
}

// Draws until `seconds` have passed, calling `each(t, dt)` after every frame.
async function drive(scene, startFrame, seconds, each) {
  const t0 = performance.now();
  let frame = startFrame, last = t0;
  for (;;) {
    await nextFrame();
    const now = performance.now();
    const r0 = performance.now();
    scene.render(frame++);
    each((now - t0) / 1000, now - last, performance.now() - r0);
    last = now;
    if (now - t0 >= seconds * 1000) return frame;
  }
}

async function perf(scene, cfg, startFrame) {
  const warmup = cfg.warmupSeconds ?? 3, intervals = [], renderMs = [];
  const frames = await drive(scene, startFrame, warmup + cfg.seconds, (t, dt, r) => {
    if (t < warmup) return;
    intervals.push(dt);
    renderMs.push(r);
  });
  const period = 1000 / 60, totalMs = intervals.reduce((a, b) => a + b, 0);
  const dropped = intervals.reduce((a, dt) => a + Math.max(0, Math.round(dt / period) - 1), 0);
  return {
    seconds: cfg.seconds, frames: frames - startFrame, frameMs: percentiles(intervals),
    droppedPerMin: totalMs > 0 ? Math.round((dropped / totalMs) * 60000 * 10) / 10 : null,
    renderCpuMs: percentiles(renderMs),
    couchPerf: typeof CouchKit.perf === 'function' ? CouchKit.perf() : null,
  };
}

// Waits (up to `ms`) until `seats` phones are seated, so the timed window runs under the full load. Polls the pads
// meanwhile, so taps sent while the other phones join are counted too.
async function waitForPhones(seats, ms, poll) {
  const deadline = performance.now() + ms;
  while (CouchKit.padStats().length < seats) {
    if (performance.now() > deadline) throw new Error(`only ${CouchKit.padStats().length} of ${seats} phones joined within ${ms / 1000} s`);
    await nextFrame();
    poll();
  }
}

async function padload(scene, cfg, startFrame) {
  if (host.log) host.log('DT pad waiting ' + (host.padSeats || 0));
  const prev = [];
  const tapsSeenById = {};
  let tapsSeen = 0, polls = 0;
  const poll = () => {
    const pads = navigator.getGamepads();
    for (let i = 0; i < pads.length; i++) {
      const p = pads[i];
      const phone = !!(p && p.connected && String(p.id).startsWith('Phone'));
      const down = phone && !!(p.buttons[0] && p.buttons[0].pressed);
      if (down && !prev[i]) {
        tapsSeen++;
        tapsSeenById[p.id] = (tapsSeenById[p.id] || 0) + 1;
      }
      prev[i] = down;
    }
    polls++;
  };
  await waitForPhones(host.padSeats || 1, 30000, poll);
  const sceneWithInput = { render: (i) => { poll(); scene.render(i); } };
  const result = await perf(sceneWithInput, cfg, startFrame);
  const stats = CouchKit.padStats();
  // Tells pad-load to stop before the app exits, so its sockets close cleanly instead of counting as drops.
  for (const seat of stats) CouchKit.sendToPad(seat.slot, { couchkitPadLoad: 'done', tapsSeen });
  return { ...result, pad: { seatsExpected: host.padSeats || 0, noDelay: !!host.noDelay, tapsSeen, tapsSeenById, polls, stats } };
}

async function soak(scene, cfg, startFrame) {
  if (typeof CouchKit.memoryInfo !== 'function') return { skipped: 'no CouchKit.memoryInfo on this host' };
  const memory = [], chunks = [];
  let nextSample = 0, chunk = [];
  const sample = (t) => {
    if (typeof CouchKit.collectGarbage === 'function') CouchKit.collectGarbage();
    const m = CouchKit.memoryInfo();
    if (m) memory.push([Math.round(t), Math.round(m.footprint / 10485.76) / 100]);
  };
  sample(0);
  nextSample = cfg.sampleSeconds;
  const frames = await drive(scene, startFrame, cfg.seconds, (t, dt) => {
    chunk.push(dt);
    // A liveness line every 5 minutes (frames are still coming, and how evenly) for long soaks.
    if (chunk.length >= 18000 || t >= cfg.seconds) {
      chunks.push({ t: Math.round(t), frames: chunk.length, frameMs: percentiles(chunk) });
      host.log && host.log('DT alive ' + JSON.stringify(chunks[chunks.length - 1]));
      chunk = [];
    }
    if (t >= nextSample) { sample(t); nextSample += cfg.sampleSeconds; }
  });
  sample(cfg.seconds);
  const steady = memory.filter(([t]) => t >= cfg.warmupSeconds);
  return {
    seconds: cfg.seconds, frames: frames - startFrame, memory, chunks, slopeMBPerMin: slopePerMinute(steady),
    startMB: memory[0]?.[1] ?? null, warmMB: steady[0]?.[1] ?? null, endMB: memory[memory.length - 1]?.[1] ?? null,
  };
}

// Limits worth knowing when a scene misbehaves on one model. WebGL 2-only names are skipped on a WebGL 1 context.
const CAP_PARAMS = [
  'VERSION', 'SHADING_LANGUAGE_VERSION', 'VENDOR', 'RENDERER',
  'MAX_TEXTURE_SIZE', 'MAX_CUBE_MAP_TEXTURE_SIZE', 'MAX_RENDERBUFFER_SIZE', 'MAX_VIEWPORT_DIMS',
  'MAX_VERTEX_ATTRIBS', 'MAX_VERTEX_UNIFORM_VECTORS', 'MAX_FRAGMENT_UNIFORM_VECTORS', 'MAX_VARYING_VECTORS',
  'MAX_TEXTURE_IMAGE_UNITS', 'MAX_VERTEX_TEXTURE_IMAGE_UNITS', 'MAX_COMBINED_TEXTURE_IMAGE_UNITS',
  'ALIASED_LINE_WIDTH_RANGE', 'ALIASED_POINT_SIZE_RANGE', 'SAMPLES',
  'MAX_3D_TEXTURE_SIZE', 'MAX_ARRAY_TEXTURE_LAYERS', 'MAX_DRAW_BUFFERS', 'MAX_COLOR_ATTACHMENTS', 'MAX_SAMPLES',
  'MAX_UNIFORM_BUFFER_BINDINGS', 'MAX_UNIFORM_BLOCK_SIZE', 'MAX_VERTEX_UNIFORM_BLOCKS', 'MAX_FRAGMENT_UNIFORM_BLOCKS',
  'MAX_COMBINED_UNIFORM_BLOCKS', 'UNIFORM_BUFFER_OFFSET_ALIGNMENT', 'MAX_VARYING_COMPONENTS',
  'MAX_VERTEX_OUTPUT_COMPONENTS', 'MAX_FRAGMENT_INPUT_COMPONENTS', 'MAX_TEXTURE_LOD_BIAS', 'MAX_ELEMENT_INDEX',
  'MAX_ELEMENTS_VERTICES', 'MAX_ELEMENTS_INDICES', 'MAX_SERVER_WAIT_TIMEOUT',
];

function caps(ctx) {
  const params = {}, unsupported = [];
  const drain = () => { for (let n = 0; n < 16 && ctx.getError() !== 0; n++); };
  const plain = (v) => (ArrayBuffer.isView(v) ? Array.from(v) : typeof v === 'bigint' ? Number(v) : v);
  for (const name of CAP_PARAMS) {
    const pname = ctx[name];
    if (typeof pname !== 'number') continue;
    try {
      drain();
      const value = ctx.getParameter(pname);
      if (ctx.getError() !== 0 || value === null || value === undefined) unsupported.push(name);
      else params[name] = plain(value);
    } catch (e) {
      unsupported.push(name);
    }
  }
  const dbg = ctx.getExtension && ctx.getExtension('WEBGL_debug_renderer_info');
  if (dbg) {
    params.UNMASKED_VENDOR_WEBGL = ctx.getParameter(dbg.UNMASKED_VENDOR_WEBGL);
    params.UNMASKED_RENDERER_WEBGL = ctx.getParameter(dbg.UNMASKED_RENDERER_WEBGL);
  }
  drain();
  return {
    webgl2: typeof ctx.texImage3D === 'function',
    params, unsupported,
    extensions: (ctx.getSupportedExtensions && ctx.getSupportedExtensions()) || [],
    contextAttributes: (ctx.getContextAttributes && ctx.getContextAttributes()) || null,
    memory: typeof CouchKit.memoryInfo === 'function' ? CouchKit.memoryInfo() : null,
  };
}

async function run() {
  const name = host.scene, mode = host.mode || 'golden';
  const golden = manifest.golden.find((s) => s.name === name);
  const impl = scenes[name];
  const report = { scene: name, mode, run: host.run || null, ok: false, model: host.model || null, glErrors: [], shaderErrors: [], warnings: [] };
  if (mode === 'caps') {
    try {
      if (!gl) throw new Error('no WebGL context on this host');
      Object.assign(report, { caps: caps(gl), ok: true });
    } catch (e) {
      report.error = (String(e) + '\n' + ((e && e.stack) || '')).slice(0, 800);
    }
    host.report(JSON.stringify(report));
    host.done();
    return;
  }
  try {
    if (!impl) throw new Error(`unknown scene "${name}"`);
    traceGL();
    const width = gl.drawingBufferWidth, height = gl.drawingBufferHeight;
    Object.assign(report, { width, height });
    const renderer = new THREE.WebGLRenderer({ canvas: gl.canvas, context: gl, antialias: false });
    renderer.debug.onShaderError = (_gl, _program, vs, fs) => {
      for (const sh of [vs, fs]) {
        const log = gl.getShaderInfoLog(sh);
        if (log) report.shaderErrors.push(log.slice(0, 400));
      }
    };
    renderer.setPixelRatio(1);
    renderer.setSize(width, height, false);
    drainErrors(report.glErrors, 'init');

    const scene = await withTimeout(Promise.resolve(impl.setup({ THREE, renderer, gl, hud, width, height, warn: (w) => report.warnings.push(w) })), 10000, 'setup');
    const frames = impl.frames || 3;
    for (let i = 0; i < frames; i++) {
      await nextFrame();
      scene.render(i);
      drainErrors(report.glErrors, 'frame' + i);
    }
    const seconds = host.seconds > 0 ? host.seconds : null;
    if (mode === 'perf' || mode === 'soak' || mode === 'padload') tracing = false;
    if (mode === 'golden') {
      if (!golden || golden.capture !== 'gl') throw new Error(`"${name}" is not a gl golden scene`);
      const pixels = new Uint8Array(width * height * 4);
      renderer.setRenderTarget(null);
      gl.bindFramebuffer(gl.FRAMEBUFFER, null);
      drainErrors(report.glErrors, 'bind');
      gl.readPixels(0, 0, width, height, gl.RGBA, gl.UNSIGNED_BYTE, pixels);
      drainErrors(report.glErrors, 'readback');
      host.savePixels(name, width, height, pixels);
    } else if (mode === 'screen') {
      host.ready();
      await drive(scene, frames, SCREEN_HOLD_SECONDS, () => {});
    } else if (mode === 'perf') {
      Object.assign(report, await perf(scene, { ...manifest.perf.defaults, ...(seconds ? { seconds } : {}) }, frames));
    } else if (mode === 'padload') {
      Object.assign(report, await padload(scene, { ...manifest.perf.defaults, ...(seconds ? { seconds } : {}) }, frames));
    } else if (mode === 'soak') {
      Object.assign(report, await soak(scene, { ...manifest.soak, ...(seconds ? { seconds } : {}) }, frames));
    } else {
      throw new Error(`unknown mode "${mode}"`);
    }
    drainErrors(report.glErrors, mode);
    report.info = { programs: (renderer.info.programs || []).length, calls: renderer.info.render.calls, triangles: renderer.info.render.triangles };
    report.ok = report.glErrors.length === 0 && report.shaderErrors.length === 0;
  } catch (e) {
    // JavaScriptCore's stack has no message line.
    report.error = (String(e) + '\n' + ((e && e.stack) || '')).slice(0, 800);
  }
  host.report(JSON.stringify(report));
  host.done();
}

run();
