import assert from 'node:assert/strict';
import test from 'node:test';
import { DEFAULTS, LEVELS, createGovernor, gpuTier } from '../src/quality.js';

const FRAME_60 = 1000 / 60;
const MISS_DT = 1000 / 30; // 33.33 ms (> 25 ms deadline at 60 fps)

function makeSim(opts = {}) {
  const applied = [];
  const logs = [];
  const transitions = [];
  let now = 0;

  const governor = createGovernor({
    tier: 'modern',
    canSetFrameRate: true,
    apply(level) {
      applied.push(level.name);
      return level.fps;
    },
    log(msg) {
      logs.push(msg);
    },
    ...opts,
  });

  let seenHistory = governor.history.length;

  function step(dt) {
    now += dt;
    governor.frame(now, dt);
    while (seenHistory < governor.history.length) {
      const prev = governor.history[seenHistory - 1].level;
      const entry = governor.history[seenHistory];
      const prevIdx = LEVELS.findIndex((l) => l.name === prev);
      const nextIdx = LEVELS.findIndex((l) => l.name === entry.level);
      transitions.push({
        at: now,
        from: prev,
        to: entry.level,
        direction: nextIdx > prevIdx ? 'down' : 'up',
        reason: entry.reason,
      });
      seenHistory++;
    }
  }

  function runFrames(count, dt = FRAME_60) {
    for (let i = 0; i < count; i++) step(dt);
  }

  function runMs(ms, dt = FRAME_60) {
    const end = now + ms;
    while (now + 1e-6 < end) step(dt);
  }

  // Runs `ms` where every `everyN`-th frame is `missDt` and all others are `FRAME_60`.
  function runMissRateMs(ms, everyN, missDt = MISS_DT) {
    const end = now + ms;
    let i = 0;
    while (now + 1e-6 < end) {
      i++;
      step(i % everyN === 0 ? missDt : FRAME_60);
    }
  }

  return {
    governor,
    applied,
    logs,
    transitions,
    get now() { return now; },
    step,
    runFrames,
    runMs,
    runMissRateMs,
  };
}

test('gpuTier classifies AppleTV5,* as a8 and newer models as modern', () => {
  assert.equal(gpuTier('AppleTV5,3'), 'a8');
  assert.equal(gpuTier('AppleTV11,1'), 'modern');
  assert.equal(gpuTier('AppleTV14,1'), 'modern');
  assert.equal(gpuTier(null), 'modern');
});

test('ignores isolated 300 ms stall and <= 200 ms multi-frame bursts without stepping down', () => {
  const sim = makeSim();
  // Warmup + first clean window.
  sim.runMs(3500);
  // Single 300 ms stall (screenshot capture / GC pause).
  sim.step(300);
  sim.runMs(4000);
  assert.equal(sim.governor.level.name, 'full');
  assert.equal(sim.transitions.length, 0);

  // Repeat isolated 300 ms stalls once per 2 s window across several windows.
  for (let w = 0; w < 4; w++) {
    sim.runMs(1000);
    sim.step(300);
    sim.runMs(1000);
  }
  assert.equal(sim.governor.level.name, 'full');
  assert.equal(sim.transitions.length, 0);

  // Multi-frame burst confined to exactly 200 ms (6 frames * 33.333 ms).
  sim.runMs(500);
  sim.runFrames(6, 200 / 6);
  sim.runMs(2000);
  // Another burst (7 frames * 28 ms = 196 ms) in the next window.
  sim.runFrames(7, 28);
  sim.runMs(2500);
  assert.equal(sim.governor.level.name, 'full');
  assert.equal(sim.transitions.length, 0);

  // A <= 200 ms burst straddling a 2000 ms window boundary.
  const simBoundary = makeSim();
  simBoundary.runMs(4900); // 100 ms before the 5000 ms window close
  simBoundary.runFrames(6, 200 / 6); // 4900..5100 ms across the boundary
  simBoundary.runMs(4000);
  assert.equal(simBoundary.governor.level.name, 'full');
  assert.equal(simBoundary.transitions.length, 0);

  // A <= 200 ms burst plus a single stray miss later in the same window.
  const simStray = makeSim();
  simStray.runMs(3500);
  simStray.runFrames(7, 28); // 196 ms burst
  simStray.runMs(800);
  simStray.step(MISS_DT); // 1 stray miss
  simStray.runMs(1000);
  simStray.runFrames(7, 28); // repeat in next window
  simStray.runMs(800);
  simStray.step(MISS_DT);
  simStray.runMs(1000);
  assert.equal(simStray.governor.level.name, 'full');
  assert.equal(simStray.transitions.length, 0);
});

test('steps down reliably on sustained 5% misses and never drops below 60 fps in auto mode', () => {
  const sim = makeSim({ tier: 'modern', canSetFrameRate: true });
  // 5% misses: 1 missed frame every 20 frames.
  sim.runMissRateMs(8000, 20);
  assert.equal(sim.governor.level.name, 'hd-60');
  assert.equal(sim.transitions.length, 1);
  assert.equal(sim.transitions[0].direction, 'down');

  // Continue sustained 5% misses -> steps down to hd-60-lite, then holds the 60 fps floor.
  sim.runMissRateMs(8000, 20);
  assert.equal(sim.governor.level.name, 'hd-60-lite');

  // Even 30 s of 100% missed frames must NEVER step into hd-30 in auto mode.
  sim.runMs(30_000, MISS_DT);
  assert.equal(sim.governor.level.name, 'hd-60-lite');
  assert.equal(sim.governor.level.fps, 60);
  assert.ok(sim.governor.history.every((h) => h.fps >= 60));

  // A8 starts at hd-60, steps down to hd-60-lite on sustained 5% misses, and never enters hd-30.
  const simA8 = makeSim({ tier: 'a8', canSetFrameRate: true });
  assert.equal(simA8.governor.level.name, 'hd-60');
  simA8.runMissRateMs(20_000, 20);
  assert.equal(simA8.governor.level.name, 'hd-60-lite');
  assert.ok(simA8.governor.history.every((h) => h.fps >= 60));

  // Uninterrupted 30 fps (33.33 ms) frames step down cleanly from full and hd-60 to hd-60-lite,
  // stopping at the 60 fps auto floor without ever entering hd-30.
  const simModern30 = makeSim({ tier: 'modern', canSetFrameRate: true });
  assert.equal(simModern30.governor.level.name, 'full');
  simModern30.runMs(20_000, MISS_DT);
  assert.equal(simModern30.governor.level.name, 'hd-60-lite');
  assert.deepEqual(
    simModern30.transitions.map((t) => `${t.from}->${t.to}`),
    ['full->hd-60', 'hd-60->hd-60-lite'],
  );
  assert.ok(simModern30.governor.history.every((h) => h.fps >= 60));

  const simA830 = makeSim({ tier: 'a8', canSetFrameRate: true });
  assert.equal(simA830.governor.level.name, 'hd-60');
  simA830.runMs(20_000, MISS_DT);
  assert.equal(simA830.governor.level.name, 'hd-60-lite');
  assert.deepEqual(
    simA830.transitions.map((t) => `${t.from}->${t.to}`),
    ['hd-60->hd-60-lite'],
  );
  assert.ok(simA830.governor.history.every((h) => h.fps >= 60));
});

test('steps back up after holding < 0.5% misses for >= 10 s, and respects tier ceiling', () => {
  const sim = makeSim({ tier: 'modern' });
  sim.runMissRateMs(8000, 20);
  assert.equal(sim.governor.level.name, 'hd-60');

  // 9 s clean is not enough yet.
  sim.runMs(9000);
  assert.equal(sim.governor.level.name, 'hd-60');

  // Reaching 10 s clean probes one level up back to full.
  sim.runMs(1500);
  assert.equal(sim.governor.level.name, 'full');
  assert.equal(sim.transitions[1].direction, 'up');

  // < 0.5% misses (e.g. 1 isolated 300 ms stall + 1 stray miss in 10 s ≈ 0.34%) still steps back up.
  const simLowNoise = makeSim({ tier: 'modern' });
  simLowNoise.runMissRateMs(8000, 20);
  assert.equal(simLowNoise.governor.level.name, 'hd-60');
  simLowNoise.runMs(3000);
  simLowNoise.step(300);
  simLowNoise.runMs(3000);
  simLowNoise.step(MISS_DT);
  simLowNoise.runMs(5000);
  assert.equal(simLowNoise.governor.level.name, 'full');

  // 1% misses (>= 0.5%, < 3%) neither steps up nor steps down.
  const simMarginal = makeSim({ tier: 'modern' });
  simMarginal.runMissRateMs(8000, 20);
  assert.equal(simMarginal.governor.level.name, 'hd-60');
  simMarginal.runMissRateMs(25_000, 100);
  assert.equal(simMarginal.governor.level.name, 'hd-60');

  // Multi-level monotonic recovery climbs hd-60-lite -> hd-60 -> full smoothly.
  const simMulti = makeSim({ tier: 'modern' });
  simMulti.runMissRateMs(16_000, 20);
  assert.equal(simMulti.governor.level.name, 'hd-60-lite');
  simMulti.runMs(10_500);
  assert.equal(simMulti.governor.level.name, 'hd-60');
  simMulti.runMs(10_500);
  assert.equal(simMulti.governor.level.name, 'full');

  // A8 stays at its hd-60 ceiling when clean, and recovers hd-60-lite -> hd-60 after a drop.
  const simA8 = makeSim({ tier: 'a8' });
  simA8.runMs(30_000);
  assert.equal(simA8.governor.level.name, 'hd-60');
  simA8.runMissRateMs(8000, 20);
  assert.equal(simA8.governor.level.name, 'hd-60-lite');
  simA8.runMs(10_500);
  assert.equal(simA8.governor.level.name, 'hd-60');
  simA8.runMs(30_000);
  assert.equal(simA8.governor.level.name, 'hd-60');

  // A single huge background pause cannot masquerade as 10 s of clean frames.
  const simSleep = makeSim({ tier: 'modern' });
  simSleep.runMissRateMs(8000, 20);
  assert.equal(simSleep.governor.level.name, 'hd-60');
  simSleep.runFrames(10, FRAME_60);
  simSleep.step(12_000);
  assert.equal(simSleep.governor.level.name, 'hd-60');

  // 8 s clean -> 2 s background pause -> 1 s clean must NOT promote after 1 s awake;
  // clean recovery must hold a full fresh 10 s after resuming.
  const simGap = makeSim({ tier: 'modern' });
  simGap.runMissRateMs(8000, 20);
  assert.equal(simGap.governor.level.name, 'hd-60');
  simGap.runMs(8000);
  assert.equal(simGap.governor.level.name, 'hd-60');
  simGap.step(2000);
  simGap.runMs(1000);
  assert.equal(simGap.governor.level.name, 'hd-60');
  simGap.runMs(8000); // 9 s total after resuming: still not enough
  assert.equal(simGap.governor.level.name, 'hd-60');
  simGap.runMs(1500); // > 10 s clean after resuming: now steps up
  assert.equal(simGap.governor.level.name, 'full');
});

test('failed upward probe doubles backoff, enforces <= 1 oscillation/min, and resets backoff when stable', () => {
  const sim = makeSim({ tier: 'modern' });
  assert.equal(sim.governor.upHoldMs, DEFAULTS.upHoldMs);

  // Step down full -> hd-60, hold cleanly 10 s -> probe up to full.
  sim.runMissRateMs(8000, 20);
  assert.equal(sim.governor.level.name, 'hd-60');
  sim.runMs(10_500);
  assert.equal(sim.governor.level.name, 'full');

  // Misses immediately return on full -> probe fails, drops back to hd-60, doubles upHoldMs.
  sim.runMissRateMs(8000, 20);
  assert.equal(sim.governor.level.name, 'hd-60');
  assert.equal(sim.governor.upHoldMs, DEFAULTS.upHoldMs * 2);

  // Let the 60 s oscillation cooldown expire under 2.5% misses (below 3% step-down, above 0.5% step-up),
  // then verify the doubled 20 s hold time itself prevents stepping up after 15 s clean (where a 10 s
  // window would be 0% missed, but the 20 s window still exceeds 0.5%).
  sim.runMissRateMs(62_000, 40);
  assert.equal(sim.governor.level.name, 'hd-60');
  sim.runMs(15_000);
  assert.equal(sim.governor.level.name, 'hd-60');
  sim.runMs(6000); // now > 20 s clean
  assert.equal(sim.governor.level.name, 'full');

  // Now hold full cleanly past probeConfirmMs (10 s) -> backoff resets back to 10 s!
  sim.runMs(10_500);
  assert.equal(sim.governor.level.name, 'full');
  assert.equal(sim.governor.upHoldMs, DEFAULTS.upHoldMs);

  // Also verify exact doubled hold timing directly from the step-down timestamp (cooldown disabled).
  const simBackoff = makeSim({ tier: 'modern', oscillationCooldownMs: 0 });
  const runUntilLevel = (target, everyN, maxMs = 15_000) => {
    const end = simBackoff.now + maxMs;
    let i = 0;
    while (simBackoff.governor.level.name !== target && simBackoff.now < end) {
      i++;
      simBackoff.step(everyN > 0 && i % everyN === 0 ? MISS_DT : FRAME_60);
    }
    assert.equal(simBackoff.governor.level.name, target);
  };
  runUntilLevel('hd-60', 20);
  const down1At = simBackoff.now;
  simBackoff.runMs(9000);
  assert.equal(simBackoff.governor.level.name, 'hd-60');
  runUntilLevel('full', 0, 2000);
  assert.ok(simBackoff.now - down1At >= 10_000 - 1e-3);

  runUntilLevel('hd-60', 20);
  const down2At = simBackoff.now;
  assert.equal(simBackoff.governor.upHoldMs, 20_000);
  simBackoff.runMs(19_000);
  assert.equal(simBackoff.governor.level.name, 'hd-60');
  runUntilLevel('full', 0, 2000);
  assert.ok(simBackoff.now - down2At >= 20_000 - 1e-3);
});

test('adversarial alternating load caps backoff and never oscillates more than once per minute', () => {
  const sim = makeSim({ tier: 'modern', canSetFrameRate: true });

  // Simulate 10 full minutes where `full` always misses 5% and `hd-60` always runs cleanly.
  let frameIndex = 0;
  const totalMs = 600_000;
  while (sim.now < totalMs) {
    frameIndex++;
    const isFull = sim.governor.level.name === 'full';
    const dt = isFull && frameIndex % 20 === 0 ? MISS_DT : FRAME_60;
    sim.step(dt);
  }

  // Auto mode never dropped below 60 fps.
  assert.ok(sim.governor.history.every((h) => h.fps >= 60));

  // Backoff reached the cap (10s -> 20s -> 40s -> 80s -> 160s).
  assert.equal(sim.governor.upHoldMs, DEFAULTS.maxUpHoldMs);

  // Every completed upward->downward oscillation cycle must occur at most once in any 60 s window.
  const upTimes = sim.transitions.filter((t) => t.direction === 'up').map((t) => t.at);
  assert.ok(upTimes.length >= 3, `expected at least 3 probes in 10 min, got ${upTimes.length}`);
  for (let i = 1; i < upTimes.length; i++) {
    const gap = upTimes[i] - upTimes[i - 1];
    assert.ok(gap >= 60_000 - 1e-3, `probes too close: ${gap.toFixed(1)} ms at index ${i}`);
  }

  // Sliding 60-second window check on oscillation reversals (down -> up -> down or up -> down -> up).
  const oscTimes = [];
  for (let i = 2; i < sim.transitions.length; i++) {
    const a = sim.transitions[i - 2].direction;
    const b = sim.transitions[i - 1].direction;
    const c = sim.transitions[i].direction;
    if (a === 'down' && b === 'up' && c === 'down') {
      oscTimes.push(sim.transitions[i].at);
    }
  }
  assert.ok(oscTimes.length >= 3, `expected at least 3 oscillation cycles, got ${oscTimes.length}`);
  for (let i = 0; i < oscTimes.length; i++) {
    const inMinute = oscTimes.filter((t) => t >= oscTimes[i] && t < oscTimes[i] + 60_000);
    assert.ok(inMinute.length <= 1, `more than 1 oscillation in 60 s window starting at ${oscTimes[i]} ms`);
  }
});

test('pinned mode reaches sub-60 levels explicitly and disables adaptive transitions', () => {
  const applied = [];
  const gov = createGovernor({
    tier: 'a8',
    pinned: 'hd-30',
    canSetFrameRate: true,
    apply(level) {
      applied.push(level);
      return level.fps;
    },
  });

  assert.equal(gov.adaptive, false);
  assert.equal(gov.level.name, 'hd-30');
  assert.equal(gov.level.fps, 30);
  assert.deepEqual(applied.map((l) => l.name), ['hd-30']);

  // Neither misses nor long clean runs change a pinned level.
  let now = 0;
  for (let i = 0; i < 1200; i++) {
    now += 1000 / 30;
    gov.frame(now, 1000 / 30);
  }
  assert.equal(gov.level.name, 'hd-30');
  assert.equal(gov.history.length, 1);
});

test('ignores invalid frame inputs, duplicate timestamps, and rebases cooldowns on clock rollback', () => {
  const sim = makeSim({ tier: 'modern' });
  sim.governor.frame(NaN, 16.67);
  sim.governor.frame(100, -5);
  sim.governor.frame(Infinity, 16.67);
  sim.runMs(5000);
  // Simulate a backwards timestamp jump, then resume sustained misses.
  sim.governor.frame(1000, FRAME_60);
  assert.equal(sim.governor.level.name, 'full');
  sim.runMissRateMs(8000, 20);
  assert.equal(sim.governor.level.name, 'hd-60');

  // Repeated duplicate nowMs calls (dt === 0 or same timestamp) cannot dilute a sustained 5% miss window.
  const simDup = makeSim({ tier: 'modern' });
  let dupNow = 0;
  let frameIdx = 0;
  while (dupNow < 8000) {
    frameIdx++;
    const dt = frameIdx % 20 === 0 ? MISS_DT : FRAME_60;
    dupNow += dt;
    simDup.governor.frame(dupNow, dt);
    // Spam duplicate calls at the same timestamp with dt === 0 and non-zero dt.
    for (let d = 0; d < 5; d++) {
      simDup.governor.frame(dupNow, 0);
      simDup.governor.frame(dupNow, FRAME_60);
    }
  }
  assert.equal(simDup.governor.level.name, 'hd-60');

  // Clock rollback from 3_600_000 ms to 0 ms after a failed probe preserves remaining cooldown
  // and recovers cleanly once the remaining cooldown elapses.
  const gov = createGovernor({ tier: 'modern' });
  let now = 3_550_000;
  const advance = (ms, everyN = 0) => {
    const end = now + ms;
    let i = 0;
    while (now + 1e-6 < end) {
      i++;
      const dt = everyN > 0 && i % everyN === 0 ? MISS_DT : FRAME_60;
      now += dt;
      gov.frame(now, dt);
    }
  };
  // Step down full -> hd-60, clean 10.5 s -> probe up to full, misses return -> probe fails.
  advance(8000, 20);
  assert.equal(gov.level.name, 'hd-60');
  advance(10_500);
  assert.equal(gov.level.name, 'full');
  advance(8000, 20);
  assert.equal(gov.level.name, 'hd-60');
  assert.equal(gov.upHoldMs, DEFAULTS.upHoldMs * 2);

  // Advance cleanly to 3_600_000 ms (partial cooldown elapsed; ~23.5 s of 60 s).
  const elapsedBeforeRollback = 3_600_000 - now;
  assert.ok(elapsedBeforeRollback > 10_000 && elapsedBeforeRollback < 45_000);
  advance(elapsedBeforeRollback);
  assert.equal(gov.level.name, 'hd-60');

  // Roll clock back from 3_600_000 ms to 0 ms.
  now = 0;
  gov.frame(now, FRAME_60);
  assert.equal(gov.level.name, 'hd-60');

  // Must still respect the remaining cooldown (60_000 - elapsedBeforeRollback).
  const remainingCooldown = DEFAULTS.oscillationCooldownMs - elapsedBeforeRollback;
  advance(remainingCooldown - 3000);
  assert.equal(gov.level.name, 'hd-60');

  // Once the remaining cooldown elapses (and >= 20 s clean after rollback), recovers to full.
  advance(5000);
  assert.equal(gov.level.name, 'full');
});
