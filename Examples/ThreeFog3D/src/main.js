// ThreeFog3D: a Three.js r187 WebGLRenderer on CouchKit3D, drifting down a pillared hall through
// volumetric fog stored in a Data3DTexture. It exercises the WebGL calls added for issue #7:
// getShaderPrecisionFormat (renderer init), getActiveAttrib / getActiveUniform (program reflection),
// and texStorage3D / texSubImage3D (the Data3DTexture upload; `soak` mode repeats it every frame).
import * as THREE from 'three';
import { runSmoke, frameStats, percentiles } from './smoke.js';
import { LEVELS, gpuTier, createGovernor } from './quality.js';

const W = 1280, H = 720;
const hud = CouchKit.canvas.getContext('2d');
const host = globalThis.ThreeFogHost || null;
const nativeGL = CouchKit.gl;
const log = typeof globalThis.__CK_LOG === 'function' ? globalThis.__CK_LOG : (m) => console.log(m);

const TRACKED = ['getShaderPrecisionFormat', 'getActiveAttrib', 'getActiveUniform', 'texStorage3D', 'texSubImage3D', 'texImage3D'];
const calls = Object.fromEntries(TRACKED.map((n) => [n, 0]));
const glErrors = {};

if (!nativeGL) {
  hud.fillStyle = '#0d1117';
  hud.fillRect(0, 0, W, H);
  hud.fillStyle = '#e6edf3';
  hud.font = '28px sans-serif';
  hud.fillText('ThreeFog3D needs CouchKit3D (WebGL2) on Apple TV.', 80, 360);
} else if (host && host.scene === 'smoke') {
  runSmoke(nativeGL, host, log);
} else {
  start(nativeGL);
}

function start(gl) {
  // Count the calls Three makes, while every call still runs on the real context.
  const counted = Object.create(gl);
  // Browsers' WebGL methods require the real context as `this`, so forward every method and getter, not just the tracked ones.
  for (let o = gl; o && o !== Object.prototype; o = Object.getPrototypeOf(o)) {
    for (const name of Object.getOwnPropertyNames(o)) {
      if (name === 'constructor' || Object.prototype.hasOwnProperty.call(counted, name)) continue;
      const desc = Object.getOwnPropertyDescriptor(o, name);
      if (!desc) continue;
      if (typeof desc.value === 'function') Object.defineProperty(counted, name, { value: desc.value.bind(gl), configurable: true });
      else if (desc.get) Object.defineProperty(counted, name, { get: () => gl[name], configurable: true });
    }
  }
  for (const name of TRACKED) {
    const fn = gl[name];
    if (typeof fn !== 'function') continue;
    Object.defineProperty(counted, name, { value(...args) { calls[name]++; return fn.apply(gl, args); }, configurable: true });
  }

  const renderer = new THREE.WebGLRenderer({ canvas: gl.canvas, context: counted, antialias: false });
  const bufferW = gl.drawingBufferWidth, bufferH = gl.drawingBufferHeight;
  renderer.setPixelRatio(1);
  renderer.setSize(bufferW, bufferH, false);
  renderer.setClearColor(0x0b0f14, 1);

  const precision = readPrecision(counted);
  const probes = probeParameters(gl);
  log('ThreeFog3D probes ' + JSON.stringify(probes));
  const tier = gpuTier(host && host.model);
  // `-tf_fog_steps N` pins the step count (0 = no fog) for cost measurements; `-tf_quality <level>` pins a level.
  const stepsPinned = !!(host && host.fogStepsSet && Number.isInteger(host.fogSteps) && host.fogSteps >= 0);
  const pinnedLevel = host && LEVELS.some((l) => l.name === host.quality) ? host.quality : null;
  const MAX_STEPS = Math.max(...LEVELS.map((l) => l.steps), stepsPinned ? host.fogSteps : 0);
  let fogSteps = stepsPinned ? host.fogSteps : 0;

  // Fog density: a static 64³ R8 volume of tileable value noise, built and uploaded once; the shader scrolls
  // through it over time, the way a game would use a baked fog volume.
  const N = 64;
  const voxels = new Uint8Array(N * N * N);
  const fogTexture = new THREE.Data3DTexture(voxels, N, N, N);
  fogTexture.format = THREE.RedFormat;
  fogTexture.type = THREE.UnsignedByteType;
  fogTexture.minFilter = fogTexture.magFilter = THREE.LinearFilter;
  fogTexture.wrapS = fogTexture.wrapT = fogTexture.wrapR = THREE.RepeatWrapping;
  fogTexture.unpackAlignment = 1;
  const tv = performance.now();
  fillFog(voxels, N, makeNoise(N), 0);
  const variantMs = performance.now() - tv;
  fogTexture.needsUpdate = true;

  const fogUniforms = {
    fogVolume: { value: fogTexture },
    fogTime: { value: 0 },
    fogSteps: { value: 1 },
    lanternPos: { value: [new THREE.Vector3(), new THREE.Vector3()] },
    lanternColor: { value: [new THREE.Color(1.6, 0.85, 0.35), new THREE.Color(0.3, 0.9, 1.1)] },
  };
  // Fixed frames compare against a browser reference, so they always use the full level. Perf runs
  // (-tf_seconds) and soaks hold their starting level unless -tf_quality says otherwise.
  const measuring = !!(host && (host.fixed || host.soak || host.seconds > 0));
  const governor = createGovernor({
    tier,
    canSetFrameRate: typeof CouchKit.setFrameRate === 'function',
    pinned: host && host.fixed ? 'full' : pinnedLevel || (measuring ? (tier === 'a8' ? 'hd-60' : 'full') : null),
    log,
    apply(level) {
      fogSteps = stepsPinned ? host.fogSteps : level.steps;
      fogUniforms.fogSteps.value = Math.max(1, fogSteps);
      if (typeof CouchKit.setFrameRate !== 'function') return 60;
      return CouchKit.setFrameRate(level.fps) ?? 60;
    },
  });
  const withFog = (material) => {
    material.onBeforeCompile = (shader) => {
      Object.assign(shader.uniforms, fogUniforms);
      shader.vertexShader = 'varying vec3 vFogWorld;\n' + shader.vertexShader.replace(
        '#include <project_vertex>',
        `#include <project_vertex>
        {
          vec4 fogWorld = vec4(transformed, 1.0);
          #ifdef USE_INSTANCING
            fogWorld = instanceMatrix * fogWorld;
          #endif
          vFogWorld = (modelMatrix * fogWorld).xyz;
        }`);
      shader.fragmentShader = fogChunk(stepsPinned && fogSteps === 0 ? 0 : MAX_STEPS) + shader.fragmentShader.replace(
        '#include <fog_fragment>', 'gl_FragColor = applyVolumeFog(gl_FragColor);');
    };
    return material;
  };

  const scene = new THREE.Scene();
  const camera = new THREE.PerspectiveCamera(62, bufferW / bufferH, 0.1, 200);

  const HALL = 160, PERIOD = 4, LOOP = 80;
  const floor = new THREE.Mesh(new THREE.PlaneGeometry(14, HALL + 40), withFog(new THREE.MeshLambertMaterial({ color: 0x3b3a40 })));
  floor.rotation.x = -Math.PI / 2;
  floor.position.z = -HALL / 2;
  scene.add(floor);

  const columns = HALL / PERIOD;
  const pillars = new THREE.InstancedMesh(new THREE.BoxGeometry(0.8, 5.5, 0.8), withFog(new THREE.MeshLambertMaterial({ color: 0x77716a })), columns * 2);
  const beams = new THREE.InstancedMesh(new THREE.BoxGeometry(7, 0.5, 0.8), withFog(new THREE.MeshLambertMaterial({ color: 0x5e5852 })), columns);
  const m = new THREE.Matrix4();
  for (let i = 0; i < columns; i++) {
    const z = 2 - i * PERIOD;
    pillars.setMatrixAt(i * 2, m.makeTranslation(-3.1, 2.75, z));
    pillars.setMatrixAt(i * 2 + 1, m.makeTranslation(3.1, 2.75, z));
    beams.setMatrixAt(i, m.makeTranslation(0, 5.75, z));
  }
  scene.add(pillars, beams);

  const sky = new THREE.Mesh(new THREE.SphereGeometry(60, 24, 12), withFog(new THREE.MeshBasicMaterial({ color: 0x0b0f14, side: THREE.BackSide })));
  scene.add(sky);

  const lanterns = fogUniforms.lanternColor.value.map((color) => {
    const light = new THREE.PointLight(color.clone().multiplyScalar(0.6), 9, 0, 1.5);
    const bulb = new THREE.Mesh(new THREE.SphereGeometry(0.12, 12, 8), withFog(new THREE.MeshBasicMaterial({ color: color.clone() })));
    light.add(bulb);
    scene.add(light);
    return light;
  });
  scene.add(new THREE.AmbientLight(0x8a94a8, 1.1));

  // Frame loop, stats, HUD.
  const t0 = performance.now();
  let last = t0, frames = 0, windowFrames = 0, windowStart = t0, fps = 0, fpsMin = Infinity, fpsMax = 0;
  const frameMs = [];
  let renderMsSum = 0, p95 = 0, renderMs = 0, lastHud = 0, lastReport = 0, lastLog = 0;
  const perfWindow = { start: 5, end: 5 + (host && host.seconds > 0 ? host.seconds : 30), intervals: [], renderMs: [], done: false };
  let uploadBench = null;
  // `soak` mode keeps the issue #7 entry points busy so a leak in any of them shows in the footprint: one fog
  // slice re-uploaded every frame, the program/precision queries every second, memory logged every 10 s.
  const soak = !!(host && host.soak) && !(host && host.fixed);
  const soakChurn = soak && !(host && host.soakNoChurn), soakGC = !!(host && host.soakGC);
  const memory = [];
  let soakSlice = 0, lastSoakQuery = 0, lastMemory = -10, soakCalls = 0;
  const fpsSamples = [];
  let programStats = null;
  const captures = host && host.captureMode && !host.fixed ? [6, 12] : [];
  // `fixed` mode renders one deterministic frame (t = 6 s, no HUD) and saves it with
  // readPixels, plus a readback of the 3D texture, so a device frame can be diffed against a browser one.
  const fixed = !!(host && host.fixed);
  let fixedDone = false;

  function frame(now) {
    const t = fixed ? 6 : (now - t0) / 1000;
    const dt = now - last;
    last = now;
    if (frames++ > 0) { frameMs.push(dt); if (!fixed) governor.frame(now, dt); }
    windowFrames++;

    const z = -((t * 1.7) % LOOP);
    camera.position.set(Math.sin(t * 0.35) * 0.9, 1.7 + Math.sin(t * 0.9) * 0.12, z);
    camera.lookAt(Math.sin(t * 0.35 + 0.6) * 0.6, 1.6, z - 6);
    lanterns[0].position.set(Math.sin(t * 0.8) * 2.2, 1.2 + Math.sin(t * 1.3) * 0.5, z - 5 - Math.sin(t * 0.4) * 2);
    lanterns[1].position.set(Math.cos(t * 0.6) * 2.4, 2.4 + Math.cos(t * 1.1) * 0.6, z - 10 - Math.cos(t * 0.5) * 3);
    fogUniforms.lanternPos.value[0].copy(lanterns[0].position);
    fogUniforms.lanternPos.value[1].copy(lanterns[1].position);
    fogUniforms.fogTime.value = t;
    sky.position.copy(camera.position);


    const r0 = performance.now();
    renderer.render(scene, camera);
    renderMs = performance.now() - r0;
    renderMsSum += renderMs;
    const soakTex = soakChurn && frames > 3 ? renderer.properties.get(fogTexture).__webglTexture : null;
    if (soakTex) {
      gl.bindTexture(gl.TEXTURE_3D, soakTex);
      gl.pixelStorei(gl.UNPACK_ALIGNMENT, 1);
      gl.texSubImage3D(gl.TEXTURE_3D, 0, 0, 0, soakSlice, N, N, 1, gl.RED, gl.UNSIGNED_BYTE, voxels, soakSlice * N * N);
      soakSlice = (soakSlice + 1) % N;
      soakCalls++;
      if (now - lastSoakQuery >= 1000) {
        lastSoakQuery = now;
        for (const p of renderer.info.programs || []) {
          const na = gl.getProgramParameter(p.program, gl.ACTIVE_ATTRIBUTES), nu = gl.getProgramParameter(p.program, gl.ACTIVE_UNIFORMS);
          for (let i = 0; i < na; i++) gl.getActiveAttrib(p.program, i);
          for (let i = 0; i < nu; i++) gl.getActiveUniform(p.program, i);
          soakCalls += na + nu;
        }
        gl.getShaderPrecisionFormat(gl.FRAGMENT_SHADER, gl.HIGH_FLOAT);
        gl.getShaderPrecisionFormat(gl.VERTEX_SHADER, gl.MEDIUM_INT);
        soakCalls += 2;
      }
      renderer.resetState();
    }
    if (soak && t - lastMemory >= 10 && typeof CouchKit.memoryInfo === 'function') {
      lastMemory = t;
      if (soakGC && typeof CouchKit.collectGarbage === 'function') CouchKit.collectGarbage();
      const m = CouchKit.memoryInfo();
      if (m) {
        memory.push([Math.round(t), Math.round(m.footprint / 10485.76) / 100]);
        log('ThreeFog3D mem ' + JSON.stringify({ t: Math.round(t), footprintMB: memory[memory.length - 1][1], soakCalls, glErrors }));
        if (host) host.report(JSON.stringify({ scene: 'soak', model: host.model, memory, soakCalls, glErrors }));
      }
    }
    if (!fixed && !soak && frames === 3 && !uploadBench) uploadBench = benchUpload(gl, renderer, fogTexture, voxels, N, glErrors);
    if (!fixed && !soak && !perfWindow.done && t >= perfWindow.start && frames > 1) {
      perfWindow.intervals.push(dt);
      perfWindow.renderMs.push(renderMs);
      if (t >= perfWindow.end) {
        perfWindow.done = true;
        const ck = typeof CouchKit.perf === 'function' ? CouchKit.perf() : null;
        const result = { scene: 'fog', model: host ? host.model : 'browser', buffer: [bufferW, bufferH], fogSteps, fogSize: N, tier, quality: governor.level.name, qualityHistory: governor.history,
          seconds: perfWindow.end - perfWindow.start, ...frameStats(perfWindow.intervals, 1000 / governor.history[governor.history.length - 1].fps), renderCpuMs: percentiles(perfWindow.renderMs),
          couchPerf: ck, uploadBench, fogBuildMs: Math.round(variantMs), glErrors };
        log('ThreeFog3D perf ' + JSON.stringify(result));
        if (host) host.report(JSON.stringify(result));
      }
    }

    if (!programStats) programStats = readPrograms(renderer, gl);
    if (frames % 30 === 0) {
      for (let e = gl.getError(); e !== gl.NO_ERROR; e = gl.getError()) glErrors[e] = (glErrors[e] || 0) + 1;
    }

    if (now - windowStart >= 1000) {
      fps = windowFrames * 1000 / (now - windowStart);
      windowFrames = 0;
      fpsSamples.push({ t: Math.round(t), fps: Math.round(fps * 10) / 10 });
      if (t > 3) { fpsMin = Math.min(fpsMin, fps); fpsMax = Math.max(fpsMax, fps); }
      windowStart = now;
      if (frameMs.length > 240) frameMs.splice(0, frameMs.length - 240);
      const sorted = frameMs.slice(-120).sort((a, b) => a - b);
      p95 = sorted.length ? sorted[Math.floor(sorted.length * 0.95)] : 0;
    }
    if (fixed) {
      if (!fixedDone && frames === 30) {
        fixedDone = true;
        const texture = probeTexture(renderer, fogTexture, voxels, N);
        renderer.render(scene, camera);
        const pixels = new Uint8Array(bufferW * bufferH * 4);
        gl.readPixels(0, 0, bufferW, bufferH, gl.RGBA, gl.UNSIGNED_BYTE, pixels);
        host.savePixels('fixed', bufferW, bufferH, pixels);
        const result = { scene: 'fixed', model: host.model, buffer: [bufferW, bufferH], fogSteps, texture,
          threePrecision: renderer.capabilities.precision, precision, glErrors, probes };
        log('ThreeFog3D fixed ' + JSON.stringify(result));
        host.report(JSON.stringify(result));
      }
      requestAnimationFrame(frame);
      return;
    }
    if (now - lastHud >= 500) { lastHud = now; drawHud(); }
    if (host && !soak && perfWindow.done === false && now - lastReport >= 2000) { lastReport = now; host.report(JSON.stringify(stats(t))); }
    if (now - lastLog >= 5000) { lastLog = now; log('stats ' + JSON.stringify(stats(t, true))); }
    if (captures.length && t >= captures[0]) host.capture('frame-' + captures.shift() + 's');
    requestAnimationFrame(frame);
  }

  function stats(t, brief) {
    const steady = fpsSamples.filter((s) => s.t > 3);
    const avg = steady.length ? steady.reduce((a, s) => a + s.fps, 0) / steady.length : fps;
    const out = {
      model: host ? host.model : 'unknown', renderScale: host ? host.renderScale : 1, buffer: [bufferW, bufferH],
      fogSteps, tier, quality: governor.level.name, qualityHistory: governor.history, t: Math.round(t), fps: Math.round(fps * 10) / 10, fpsAvg: Math.round(avg * 10) / 10,
      fpsMin: isFinite(fpsMin) ? Math.round(fpsMin * 10) / 10 : null, p95FrameMs: Math.round(p95 * 10) / 10,
      renderCpuMs: Math.round(renderMsSum / Math.max(1, frames) * 100) / 100, fogBuildMs: Math.round(variantMs), calls, glErrors,
      threePrecision: renderer.capabilities.precision, precision, programs: programStats, probes,
    };
    if (!brief) out.fpsSamples = fpsSamples.map(({ t: st, fps: f }) => [st, f]);
    return out;
  }

  function drawHud() {
    hud.clearRect(0, 0, W, H);
    const x = 28, lh = 21;
    let y = 30;
    hud.fillStyle = 'rgba(8,12,18,0.72)';
    hud.fillRect(16, 12, 780, 304);
    hud.fillStyle = '#f0e6d2';
    hud.font = 'bold 20px sans-serif';
    hud.fillText('ThreeFog3D · Three.js r' + THREE.REVISION + ' on CouchKit3D', x, (y += 6));
    hud.font = '15px monospace';
    hud.fillStyle = '#c9d1d9';
    const line = (s, color) => { if (color) hud.fillStyle = color; hud.fillText(s, x, (y += lh)); hud.fillStyle = '#c9d1d9'; };
    const q = governor.level, target = governor.history[governor.history.length - 1].fps;
    line('quality ' + q.name + (governor.adaptive ? ' (auto)' : ' (pinned)') + '  ' + target + ' fps target  fog ' + fogSteps + ' steps · ' + N + '³  scale ' + (host ? host.renderScale : 1) + ' (' + bufferW + '×' + bufferH + ')', '#f0e6d2');
    line((host ? host.model : '?') + '  GPU tier ' + tier + (governor.history.length > 1 ? '  stepped down: ' + governor.history.slice(1).map((h) => h.level).join(' → ') : ''));
    line('fps ' + fps.toFixed(1) + '  p95 ' + p95.toFixed(1) + ' ms  render cpu ' + renderMs.toFixed(1) + ' ms', fps >= target * 0.92 ? '#7ee787' : fps >= target * 0.75 ? '#e3b341' : '#ff7b72');
    line('getShaderPrecisionFormat  three: ' + renderer.capabilities.precision);
    for (const shader of ['VERTEX', 'FRAGMENT']) {
      const p = precision[shader];
      line(' ' + shader.padEnd(8) + ' HIGH_FLOAT ' + fmt(p.HIGH_FLOAT) + ' MEDIUM_FLOAT ' + fmt(p.MEDIUM_FLOAT));
      line(' ' + ''.padEnd(8) + ' HIGH_INT   ' + fmt(p.HIGH_INT) + ' LOW_FLOAT    ' + fmt(p.LOW_FLOAT));
    }
    if (programStats) {
      line('programs ' + programStats.count + '  attribs ' + programStats.attributes + '  uniforms ' + programStats.uniforms + ' (GL active ' + programStats.activeUniforms + ')');
    }
    line('calls  precision ' + calls.getShaderPrecisionFormat + '  activeAttrib ' + calls.getActiveAttrib + '  activeUniform ' + calls.getActiveUniform);
    line('       texStorage3D ' + calls.texStorage3D + '  texSubImage3D ' + calls.texSubImage3D + '  texImage3D ' + calls.texImage3D + '  (fog uploads ' + (calls.texSubImage3D + calls.texImage3D) + ')');
    const errs = Object.entries(glErrors).map(([code, n]) => '0x' + Number(code).toString(16) + '×' + n).join(' ');
    line('GL errors: ' + (errs || 'none'), errs ? '#ff7b72' : '#7ee787');
    line('expect: soft blue-grey fog, smooth (no blocks), thicker near the floor; amber + cyan glow at the lanterns', '#f0e6d2');
  }

  drawHud();
  requestAnimationFrame(frame);
}

// Upload cost through CouchKit3D on its own: the batch is flushed first (getError), then a full-volume and an
// 8-slice texSubImage3D are timed, each followed by getError so the call has returned from native.
function benchUpload(gl, renderer, texture, voxels, N, glErrors) {
  const glTex = renderer.properties.get(texture).__webglTexture;
  if (!glTex) return null;
  gl.bindTexture(gl.TEXTURE_3D, glTex);
  gl.pixelStorei(gl.UNPACK_ALIGNMENT, 1);
  // getError flushes the batch; anything it returns is kept, not dropped.
  const sync = () => { for (let e = gl.getError(); e !== gl.NO_ERROR; e = gl.getError()) glErrors[e] = (glErrors[e] || 0) + 1; };
  const time = (count, depth) => {
    sync();
    const t0 = performance.now();
    for (let i = 0; i < count; i++) gl.texSubImage3D(gl.TEXTURE_3D, 0, 0, 0, 0, N, N, depth, gl.RED, gl.UNSIGNED_BYTE, voxels);
    sync();
    return (performance.now() - t0) / count;
  };
  time(2, N);
  const fullMs = time(10, N), slabMs = time(20, 8);
  renderer.resetState();
  return { fullVolumeBytes: N * N * N, fullMs: Math.round(fullMs * 1000) / 1000,
    fullMBps: fullMs > 0 ? Math.round(N * N * N / 1048.576 / fullMs) : null, slab8Ms: Math.round(slabMs * 1000) / 1000 };
}

// Reads the 3D texture back through the GPU: texelFetch must equal the uploaded bytes exactly; a LINEAR sample
// halfway between texels (in x, and in z across the RepeatWrapping seam) must be their average. Catches a wrong
// slice order or row layout, NEAREST filtering, and a missing TEXTURE_WRAP_R.
function probeTexture(renderer, texture, expected, N) {
  const target = new THREE.WebGLRenderTarget(N, N * N, { type: THREE.UnsignedByteType, format: THREE.RGBAFormat,
    minFilter: THREE.NearestFilter, magFilter: THREE.NearestFilter, depthBuffer: false });
  const material = new THREE.RawShaderMaterial({
    glslVersion: THREE.GLSL3,
    uniforms: { vol: { value: texture } },
    vertexShader: 'in vec3 position; void main() { gl_Position = vec4(position.xy, 0.0, 1.0); }',
    fragmentShader: `precision highp float; precision highp sampler3D;
      uniform sampler3D vol; out vec4 o;
      void main() {
        ivec2 pc = ivec2(gl_FragCoord.xy);
        const float N = ${N}.0;
        vec3 c = vec3(float(pc.x), float(pc.y % ${N}), float(pc.y / ${N}));
        o = vec4(texelFetch(vol, ivec3(c), 0).r, texture(vol, (c + vec3(1.0, 0.5, 0.5)) / N).r,
                 texture(vol, (c + vec3(0.5, 0.5, 1.0)) / N).r, 1.0);
      }`,
  });
  const quad = new THREE.Mesh(new THREE.PlaneGeometry(2, 2), material);
  quad.frustumCulled = false;
  const probeScene = new THREE.Scene();
  probeScene.add(quad);
  renderer.setRenderTarget(target);
  renderer.render(probeScene, new THREE.Camera());
  const out = new Uint8Array(N * N * N * 4);
  renderer.readRenderTargetPixels(target, 0, 0, N, N * N, out);
  renderer.setRenderTarget(null);
  const v = (x, y, z) => expected[((z + N) % N) * N * N + y * N + ((x + N) % N)];
  let exactBad = 0, linearXMax = 0, linearZMax = 0, firstBad = null;
  for (let z = 0; z < N; z++) for (let y = 0; y < N; y++) for (let x = 0; x < N; x++) {
    const i = ((z * N + y) * N + x) * 4;
    if (out[i] !== v(x, y, z)) { exactBad++; if (!firstBad) firstBad = { x, y, z, got: out[i], want: v(x, y, z) }; }
    linearXMax = Math.max(linearXMax, Math.abs(out[i + 1] - (v(x, y, z) + v(x + 1, y, z)) / 2));
    linearZMax = Math.max(linearZMax, Math.abs(out[i + 2] - (v(x, y, z) + v(x, y, z + 1)) / 2));
  }
  target.dispose();
  material.dispose();
  return { voxels: N * N * N, exactMismatches: exactBad, firstBad, linearXMaxErr: linearXMax, linearZWrapMaxErr: linearZMax };
}

// Parameters CouchKit3D's getParameter is known to mishandle on WebGL 2; logged so device runs can confirm.
function probeParameters(gl) {
  while (gl.getError() !== gl.NO_ERROR) { /* drain */ }
  const out = {};
  for (const [name, pname] of [['MAX_SAMPLES', 0x8D57], ['MAX_3D_TEXTURE_SIZE', 0x8073], ['MAX_ARRAY_TEXTURE_LAYERS', 0x88FF]]) {
    let value;
    try { value = gl.getParameter(pname); } catch (e) { value = 'threw ' + e; }
    out[name] = { value: value === undefined ? 'undefined' : value, error: gl.getError() };
  }
  return out;
}

function readPrecision(gl) {
  const out = {};
  for (const shader of ['VERTEX', 'FRAGMENT']) {
    out[shader] = {};
    for (const p of ['LOW_FLOAT', 'MEDIUM_FLOAT', 'HIGH_FLOAT', 'LOW_INT', 'MEDIUM_INT', 'HIGH_INT']) {
      const f = gl.getShaderPrecisionFormat(gl[shader + '_SHADER'], gl[p]);
      out[shader][p] = f ? [f.rangeMin, f.rangeMax, f.precision] : null;
    }
  }
  return out;
}

function fmt(v) { return v ? '[' + v.join(',') + ']' : 'null'; }

// Attribute and uniform counts Three discovered through getActiveAttrib / getActiveUniform.
function readPrograms(renderer, gl) {
  const programs = renderer.info.programs || [];
  if (!programs.length) return null;
  let attributes = 0, uniforms = 0, activeAttributes = 0, activeUniforms = 0;
  for (const p of programs) {
    attributes += Object.keys(p.getAttributes()).length;
    uniforms += p.getUniforms().seq.length;
    activeAttributes += gl.getProgramParameter(p.program, gl.ACTIVE_ATTRIBUTES);
    activeUniforms += gl.getProgramParameter(p.program, gl.ACTIVE_UNIFORMS);
  }
  return { count: programs.length, attributes, uniforms, activeAttributes, activeUniforms };
}

// Tileable value noise on an n³ grid: two octaves over periodic lattices.
function makeNoise(n) {
  let seed = 1337;
  const rand = () => ((seed = (seed * 1664525 + 1013904223) >>> 0) / 4294967296);
  const lattices = [8, 16].map((size) => ({ size, cell: n / size, v: Float32Array.from({ length: size * size * size }, rand) }));
  return lattices;
}

function fillFog(out, n, lattices, phase) {
  out.fill(0);
  const acc = new Float32Array(n * n * n);
  let amp = 0.65;
  for (const { size, cell, v } of lattices) {
    const axis = (shift) => {
      const i0 = new Int32Array(n), i1 = new Int32Array(n), w = new Float32Array(n);
      for (let k = 0; k < n; k++) {
        const f = k / cell + shift, f0 = Math.floor(f), t = f - f0;
        i0[k] = ((f0 % size) + size) % size;
        i1[k] = (i0[k] + 1) % size;
        w[k] = t * t * (3 - 2 * t);
      }
      return { i0, i1, w };
    };
    const ax = axis(phase * 0.5), ay = axis(phase * 0.2), az = axis(0);
    const s2 = size * size;
    let i = 0;
    for (let z = 0; z < n; z++) {
      const za = az.i0[z] * s2, zb = az.i1[z] * s2, tz = az.w[z];
      for (let y = 0; y < n; y++) {
        const ya = ay.i0[y] * size, yb = ay.i1[y] * size, ty = ay.w[y];
        const r00 = za + ya, r10 = za + yb, r01 = zb + ya, r11 = zb + yb;
        for (let x = 0; x < n; x++, i++) {
          const xa = ax.i0[x], xb = ax.i1[x], tx = ax.w[x];
          const c00 = v[r00 + xa] + (v[r00 + xb] - v[r00 + xa]) * tx;
          const c10 = v[r10 + xa] + (v[r10 + xb] - v[r10 + xa]) * tx;
          const c01 = v[r01 + xa] + (v[r01 + xb] - v[r01 + xa]) * tx;
          const c11 = v[r11 + xa] + (v[r11 + xb] - v[r11 + xa]) * tx;
          const c0 = c00 + (c10 - c00) * ty, c1 = c01 + (c11 - c01) * ty;
          acc[i] += amp * (c0 + (c1 - c0) * tz);
        }
      }
    }
    amp = 0.35;
  }
  for (let i = 0; i < acc.length; i++) out[i] = Math.min(255, Math.round(acc[i] * 255));
}

function fogChunk(steps) {
  if (steps <= 0) return 'uniform highp sampler3D fogVolume; uniform float fogTime; uniform int fogSteps; uniform vec3 lanternPos[2]; uniform vec3 lanternColor[2]; varying vec3 vFogWorld;\nvec4 applyVolumeFog(vec4 color) { return color; }\n';
  return `
uniform highp sampler3D fogVolume;
uniform float fogTime;
uniform int fogSteps;
uniform vec3 lanternPos[2];
uniform vec3 lanternColor[2];
varying vec3 vFogWorld;
vec4 applyVolumeFog(vec4 color) {
  const float RANGE = 16.0;
  vec3 seg = vFogWorld - cameraPosition;
  float dist = length(seg);
  vec3 rd = seg / max(dist, 1e-4);
  float dt = min(dist, RANGE) / float(fogSteps);
  float jitter = fract(sin(dot(gl_FragCoord.xy, vec2(12.9898, 78.233))) * 43758.5453);
  float trans = 1.0;
  vec3 acc = vec3(0.0);
  for (int i = 0; i < ${steps}; i++) {
    if (i >= fogSteps) break;
    vec3 p = cameraPosition + rd * (dt * (float(i) + jitter));
    float n = texture(fogVolume, p * 0.125 + vec3(fogTime * 0.013, 0.0, fogTime * 0.021)).r;
    float dens = smoothstep(0.42, 0.74, n) * exp(-max(p.y, 0.0) * 0.45) * 0.85 + 0.008;
    vec3 light = vec3(0.07, 0.08, 0.1);
    for (int k = 0; k < 2; k++) { vec3 d = lanternPos[k] - p; light += lanternColor[k] * 0.55 / (1.0 + dot(d, d) * 1.4); }
    float a = 1.0 - exp(-dens * dt);
    acc += trans * a * light;
    trans *= 1.0 - a;
    if (trans < 0.02) break;
  }
  float haze = 1.0 - exp(-max(dist - RANGE, 0.0) * 0.06);
  vec3 col = color.rgb * trans + acc;
  col = mix(col, vec3(0.05, 0.06, 0.08), haze * trans);
  return vec4(col, color.a);
}
`;
}
