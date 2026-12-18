// Timing is manual. CI uses --check for deterministic bridge parity. From the repository root run node [--jitless] Tests/Bench/canvas-hotpath.mjs (README.md says which mode gates).
import { execFileSync } from 'node:child_process';
import { mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { compileFunction } from 'node:vm';
import { performance } from 'node:perf_hooks';

const shim = 'Sources/CouchKit/Resources/couchkit-shim.js';
const dir = mkdtempSync(join(tmpdir(), 'canvas-hotpath-'));
const main = join(dir, 'main.js');
const check = process.argv.includes('--check');
const iterations = check ? 32 : 300_000, runs = check ? 2 : 12;

function load(file) {
  // Keep the checksum in the small integer range throughout warmup and timing.
  let sum = 0;
  const host = {
    __CK_C_CREATE: () => 1,
    __CK_C_RESIZE() {},
    __CK_C_LOAD_IMAGE: (() => { let n = 1; return () => [++n, 32, 32]; })(),
    __CK_C_DRAW_IMG(id, src, sx, sy, sw, sh, dx, dy, dw, dh) {
      sum = (sum + id + src + sx + sy + sw + sh + dx + dy + dw + dh) & 0x3fffffff;
    },
    __CK_C_PATH_BATCH(q, n) { sum = (sum + n + q[n - 1]) & 0x3fffffff; },
    __CK_C_STROKE(id) { sum = (sum + id) & 0x3fffffff; },
    // No-op stash bridges, so stroke(path) measures the shim's own Path2D cost.
    __CK_C_PATH_STASH() {},
    __CK_C_PATH_UNSTASH() {},
    __CK_C_CLEAR_RECT(id, x, y, w, h) { sum = (sum + id + x + y + w + h) & 0x3fffffff; },
    __CK_C_FILL_RECT(id, x, y, w, h) { sum = (sum + id + x + y + w + h) & 0x3fffffff; },
    __CK_C_SET_FILL(id, r, g, b, a) { sum = (sum + id + r + g + b + a) & 0x3fffffff; },
    __CK_C_SET_STROKE(id, r, g, b, a) { sum = (sum + id + r + g + b + a) & 0x3fffffff; },
  };
  // Use ordinary objects for both globals to avoid Node VM global proxy overhead.
  new Function('globalThis', readFileSync(file, 'utf8'))(host);
  // `new Image()` loads through the global CouchKit, so point it at this host while its elements load.
  globalThis.CouchKit = host.CouchKit;
  const element = (url) => { const img = new host.Image(); img.src = url; return img; };
  const triangle = new host.Path2D();
  triangle.moveTo(0, 0);
  triangle.lineTo(8, 0);
  triangle.lineTo(4, 8);
  triangle.closePath();
  return {
    sprite: [host.CouchKit.loadImage('a'), host.CouchKit.loadImage('b'), element('c'), element('d')],
    path: triangle,
    ctx: host.CouchKit.canvas.getContext('2d'),
    checksum: () => sum,
  };
}

function median(values) {
  values.sort((a, b) => a - b);
  return (values[runs / 2 - 1] + values[runs / 2]) / 2;
}

try {
  const baseline = process.env.CK_BENCH_BASE_SHIM;
  writeFileSync(main, baseline ? readFileSync(baseline) : check ? readFileSync(shim)
    : execFileSync('git', ['show', 'origin/main:' + shim]));
  console.log('baseline:', baseline || (check ? 'self (smoke only)' : 'origin/main'));
  const hosts = [load(main), load(shim)];
  if (!check) console.log(process.version, process.execArgv, iterations, 'iterations,', runs, 'runs, median ms');
  if (!check) console.log('operation | main | branch | delta');
  for (const [name, body] of [
    ['lineTo', 'c.lineTo(i, i)'],
    ['moveTo+lineTo+stroke', 'c.moveTo(i, 0); c.lineTo(i, i); c.stroke()'],
    ['clearRect (full frame)', 'c.clearRect(0, 0, 1280, 720)'],
    ['fillRect', 'c.fillRect(i, 1, 2, 3)'],
    ['drawImage (sprite)', 'c.drawImage(sprite[0], i, 1, 32, 32)'],
    ['drawImage (atlas)', 'c.drawImage(sprite[0], 0, 0, 16, 16, i, 1, 32, 32)'],
    ['drawImage (alternating sprites)', 'c.drawImage(sprite[i & 1], i, 1, 32, 32)'],
    ['drawImage (alternating atlases)', 'c.drawImage(sprite[i & 1], 0, 0, 16, 16, i, 1, 32, 32)'],
    ['drawImage (Image sprite)', 'c.drawImage(sprite[2], i, 1, 32, 32)'],
    ['drawImage (Image atlas)', 'c.drawImage(sprite[2], 0, 0, 16, 16, i, 1, 32, 32)'],
    ['drawImage (alternating Image sprites)', 'c.drawImage(sprite[2 + (i & 1)], i, 1, 32, 32)'],
    ['drawImage (alternating Image atlases)', 'c.drawImage(sprite[2 + (i & 1)], 0, 0, 16, 16, i, 1, 32, 32)'],
    ['stroke(reused Path2D)', 'c.stroke(path)'],
    ['cached fillStyle', "c.fillStyle = '#123456'"],
    ['alternating fillStyle', "c.fillStyle = i & 1 ? '#123456' : '#abcdef'"],
    ['cached strokeStyle', "c.strokeStyle = '#123456'"],
  ]) {
    const samples = [[], []];
    const loops = hosts.map(({ctx, sprite, path}) => {
      // Compile independently so the two context classes do not share inline caches.
      const loop = compileFunction('for (let i = 0; i < n; i++) { ' + body + ' }', ['c', 'n', 'sprite', 'path']);
      return () => loop(ctx, iterations, sprite, path);
    });
    for (let run = -4; run < runs; run++) {
      for (const index of [run & 1, 1 - (run & 1)]) {
        const start = performance.now();
        loops[index]();
        if (run >= 0) samples[index].push(performance.now() - start);
      }
    }
    for (const {ctx} of hosts) ctx.stroke();
    if (hosts[0].checksum() !== hosts[1].checksum()) throw Error(name + ' bridge mismatch');
    if (check) { console.log(name, 'OK'); continue; }
    const [base, branch] = samples.map(median);
    console.log([name, base.toFixed(3), branch.toFixed(3), ((branch / base - 1) * 100).toFixed(2) + '%'].join(' | '));
  }
} finally {
  rmSync(main, { force: true });
  rmSync(dir, { recursive: true });
}
