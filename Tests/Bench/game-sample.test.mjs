import assert from 'node:assert/strict';
import './game-sample.js';

let time = 0;
const trace = globalThis.createGameSample('profile', () => time);
const ctx = { scale: 2, draw: trace.trace('draw', function (x) { time += 3; return x * this.scale; }) };
for (let i = 0; i < 3; i++) {
  trace.frame();
  assert.equal(ctx.draw(i), i * 2);
}
assert.deepEqual(trace.result().calls.draw, { count: 3, cpuMs: 9 });
assert.equal(trace.result().p95, undefined);

const clean = globalThis.createGameSample('clean', () => time);
assert.throws(() => clean.result());
for (let i = 0; i <= 40; i++) {
  time += i === 40 ? 32 : 16;
  clean.frame();
}
assert.deepEqual(clean.result(), { run: 'clean', profiled: false, frames: 40, p95: 16, max: 32 });
