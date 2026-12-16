// DeviceTest: runs one deterministic Three.js scene per launch, in one of four modes, for the Apple TV device
// test kit (scripts/device-test). The host (`DeviceTestHost`) is the tvOS app or ref/host.html.
//   golden  render a few frames, read the frame back, save it (compared with the browser reference)
//   screen  keep drawing with the HUD composited while the runner takes a screenshot
//   perf    draw for `seconds`; report frame-interval percentiles, dropped frames and render CPU time
//   soak    draw for `seconds`; sample the memory footprint and report its slope after warmup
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

// Collects pending GL errors as "0x502@readback": the code and the phase that raised it. Under traceGL the entry
// also names the call that raised it: "0x502@frame0 bindFramebuffer(36160,null)".
function drainErrors(into, phase) {
  for (let i = 0; i < 16; i++) {
    const e = gl.getError();
    if (e === gl.NO_ERROR) return;
    const call = tracedCalls.get(e);
    into.push('0x' + e.toString(16) + '@' + phase + (call ? ' ' + call.shift() : ''));
    if (call && !call.length) tracedCalls.delete(e);
  }
}

// Golden and screen runs are a few frames, so they check getError after every GL call and remember which call
// raised each error. getError keeps its meaning: it still returns those errors, in order.
const tracedCalls = new Map();
const describe = (v) => (v === null || typeof v !== 'object' ? String(v)
  : ArrayBuffer.isView(v) ? `${v.constructor.name}(${v.length})` : (v.constructor && v.constructor.name) || 'object');
function traceGL() {
  const target = gl;
  const getError = () => target.getError();
  const pending = [];
  const wrapped = new Map();
  // The proxy's own target is an empty stand-in, so the context's read-only properties don't bind the proxy's
  // invariants; every read and write goes to the real context.
  const t = target;
  gl = new Proxy(Object.create(Object.getPrototypeOf(target)), {
    get(_, key) {
      const value = Reflect.get(t, key, t);
      if (typeof value !== 'function' || key === 'constructor') return value;
      if (key === 'getError') return () => (pending.length ? pending.shift() : getError());
      if (!wrapped.has(key)) {
        wrapped.set(key, (...args) => {
          const result = value.apply(t, args);
          for (let e = getError(), n = 0; e !== 0 && n < 4; e = getError(), n++) {
            pending.push(e);
            if (!tracedCalls.has(e)) tracedCalls.set(e, []);
            tracedCalls.get(e).push(`${String(key)}(${args.map(describe).join(',').slice(0, 120)})`);
          }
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

async function run() {
  const name = host.scene, mode = host.mode || 'golden';
  const golden = manifest.golden.find((s) => s.name === name);
  const impl = scenes[name];
  const report = { scene: name, mode, ok: false, model: host.model || null, glErrors: [], shaderErrors: [], warnings: [] };
  try {
    if (!impl) throw new Error(`unknown scene "${name}"`);
    if (mode === 'golden' || mode === 'screen') traceGL();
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
