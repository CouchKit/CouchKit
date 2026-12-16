// Perf smoke: raw WebGL using only calls CouchKit3D has had since before #7, so the same scene runs
// on main and on a PR branch. Each frame does a texture upload, a getParameter and 400 small draws
// (bindBuffer, vertexAttribPointer, uniform4f, uniform2f, drawArrays). It reports rAF frame-time
// percentiles, dropped frames per minute, the CPU time of the GL block, and per-call micro-benchmarks.
const VSYNC = 1000 / 60;

export function runSmoke(gl, host, log) {
  const W = gl.drawingBufferWidth, H = gl.drawingBufferHeight;
  const warmupMs = 10000, measureMs = (host && host.seconds > 0 ? host.seconds : 60) * 1000;
  const program = link(gl,
    'attribute vec2 p; uniform vec2 off; varying vec2 uv; void main(){ uv = p * 0.5 + 0.5; gl_Position = vec4(p * 0.04 + off, 0.0, 1.0); }',
    'precision mediump float; varying vec2 uv; uniform vec4 tint; uniform sampler2D tex; void main(){ gl_FragColor = texture2D(tex, uv) * tint; }');
  gl.useProgram(program);
  const loc = { p: gl.getAttribLocation(program, 'p'), off: gl.getUniformLocation(program, 'off'),
    tint: gl.getUniformLocation(program, 'tint'), tex: gl.getUniformLocation(program, 'tex') };
  const buffers = [0, 1, 2, 3].map((k) => {
    const b = gl.createBuffer();
    const s = 1 - k * 0.15;
    gl.bindBuffer(gl.ARRAY_BUFFER, b);
    gl.bufferData(gl.ARRAY_BUFFER, new Float32Array([-s, -s, s, -s, -s, s, s, s]), gl.STATIC_DRAW);
    return b;
  });
  gl.enableVertexAttribArray(loc.p);
  // Bind a source before any draw: CouchKit3D (as of #8) does not reject a draw from an enabled attribute
  // with no buffer, and the native driver then reads address 0.
  gl.vertexAttribPointer(loc.p, 2, gl.FLOAT, false, 0, 0);
  const tex = gl.createTexture();
  gl.bindTexture(gl.TEXTURE_2D, tex);
  gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_MIN_FILTER, gl.LINEAR);
  gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_WRAP_S, gl.CLAMP_TO_EDGE);
  gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_WRAP_T, gl.CLAMP_TO_EDGE);
  gl.texImage2D(gl.TEXTURE_2D, 0, gl.RGBA, 128, 128, 0, gl.RGBA, gl.UNSIGNED_BYTE, null);
  gl.uniform1i(loc.tex, 0);
  const frames = [0, 1, 2, 3].map((k) => {
    const px = new Uint8Array(128 * 128 * 4);
    for (let i = 0; i < 128 * 128; i++) {
      const x = i & 127, y = i >> 7;
      px[i * 4] = (x * 2 + k * 60) & 255; px[i * 4 + 1] = (y * 2) & 255; px[i * 4 + 2] = ((x ^ y) + k * 40) & 255; px[i * 4 + 3] = 255;
    }
    return px;
  });
  const QUADS = 400;
  const offsets = new Float32Array(QUADS * 2), tints = new Float32Array(QUADS * 4);
  for (let i = 0; i < QUADS; i++) {
    offsets[i * 2] = ((i % 25) / 12.5) - 0.96; offsets[i * 2 + 1] = (Math.floor(i / 25) / 8) - 0.94;
    tints[i * 4] = 0.5 + (i % 7) / 14; tints[i * 4 + 1] = 0.5 + (i % 5) / 10; tints[i * 4 + 2] = 0.6 + (i % 3) / 8; tints[i * 4 + 3] = 1;
  }

  const bench = microBench(gl, loc, buffers, frames[0]);
  log('ThreeFog3D smoke bench ' + JSON.stringify(bench));

  const intervals = [], glMs = [];
  let start = -1, last = -1, n = 0, done = false, glErrors = 0;
  function frame(now) {
    if (start < 0) start = now;
    const t = now - start;
    if (t >= warmupMs && last >= 0 && !done) intervals.push(now - last);
    last = now;
    const g0 = performance.now();
    gl.viewport(0, 0, W, H);
    gl.clearColor(0.04, 0.05, 0.07, 1);
    gl.clear(gl.COLOR_BUFFER_BIT);
    gl.bindTexture(gl.TEXTURE_2D, tex);
    gl.texSubImage2D(gl.TEXTURE_2D, 0, 0, 0, 128, 128, gl.RGBA, gl.UNSIGNED_BYTE, frames[(n >> 3) & 3]);
    gl.getParameter(gl.VIEWPORT);
    const wobble = Math.sin(t / 700) * 0.02;
    for (let i = 0; i < QUADS; i++) {
      gl.bindBuffer(gl.ARRAY_BUFFER, buffers[i & 3]);
      gl.vertexAttribPointer(loc.p, 2, gl.FLOAT, false, 0, 0);
      gl.uniform4f(loc.tint, tints[i * 4], tints[i * 4 + 1], tints[i * 4 + 2], 1);
      gl.uniform2f(loc.off, offsets[i * 2] + wobble, offsets[i * 2 + 1]);
      gl.drawArrays(gl.TRIANGLE_STRIP, 0, 4);
    }
    if (t >= warmupMs && !done) glMs.push(performance.now() - g0);
    n++;
    if ((n & 255) === 0 && gl.getError() !== gl.NO_ERROR) glErrors++;
    if (!done && t >= warmupMs + measureMs) {
      done = true;
      const result = { scene: 'smoke', model: host ? host.model : 'unknown', buffer: [W, H], quads: QUADS,
        measuredSeconds: measureMs / 1000, ...frameStats(intervals), glBlockMs: percentiles(glMs), glErrorSamples: glErrors, bench };
      log('ThreeFog3D smoke result ' + JSON.stringify(result));
      if (host) host.report(JSON.stringify(result));
    }
    requestAnimationFrame(frame);
  }
  requestAnimationFrame(frame);
}

// `period` is the frame period the loop targets: 1000/60 ms, or 1000/30 when the host runs at 30 fps.
export function frameStats(intervals, period = VSYNC) {
  const totalMs = intervals.reduce((a, b) => a + b, 0);
  let dropped = 0;
  for (const dt of intervals) dropped += Math.max(0, Math.round(dt / period) - 1);
  return { frames: intervals.length, frameMs: percentiles(intervals), droppedPerMin: round(dropped / (totalMs / 60000), 2) };
}

export function percentiles(values) {
  const s = Float64Array.from(values).sort();
  const at = (q) => (s.length ? round(s[Math.min(s.length - 1, Math.floor(q * s.length))], 3) : null);
  return { p50: at(0.5), p95: at(0.95), p99: at(0.99), max: s.length ? round(s[s.length - 1], 3) : null,
    mean: s.length ? round(values.reduce((a, b) => a + b, 0) / s.length, 3) : null };
}

// Microseconds per call, median of 5 runs. getError() at the end drains any batched calls.
function microBench(gl, loc, buffers, pixels) {
  const cases = {
    bindBuffer: [20000, (i) => gl.bindBuffer(gl.ARRAY_BUFFER, buffers[i & 1])],
    uniform4f: [20000, (i) => gl.uniform4f(loc.tint, 1, i & 1, 1, 1)],
    getParameterViewport: [5000, () => gl.getParameter(gl.VIEWPORT)],
    texSubImage2D64: [500, () => gl.texSubImage2D(gl.TEXTURE_2D, 0, 0, 0, 64, 64, gl.RGBA, gl.UNSIGNED_BYTE, pixels)],
    drawArrays: [5000, () => gl.drawArrays(gl.TRIANGLE_STRIP, 0, 4)],
  };
  const out = {};
  for (const [name, [count, fn]] of Object.entries(cases)) {
    const runs = [];
    for (let r = 0; r < 5; r++) {
      const t0 = performance.now();
      for (let i = 0; i < count; i++) fn(i);
      gl.getError();
      runs.push((performance.now() - t0) * 1000 / count);
    }
    runs.sort((a, b) => a - b);
    out[name] = round(runs[2], 3);
  }
  return out;
}

function link(gl, vs, fs) {
  const p = gl.createProgram();
  for (const [type, src] of [[gl.VERTEX_SHADER, vs], [gl.FRAGMENT_SHADER, fs]]) {
    const s = gl.createShader(type);
    gl.shaderSource(s, src);
    gl.compileShader(s);
    gl.attachShader(p, s);
  }
  gl.bindAttribLocation(p, 0, 'p');
  gl.linkProgram(p);
  return p;
}

function round(v, d) { const k = 10 ** d; return Math.round(v * k) / k; }
