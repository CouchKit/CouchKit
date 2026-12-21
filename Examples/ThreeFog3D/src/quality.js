// Per-device quality: a starting level from the GPU tier (Apple TV HD is A8; everything newer counts as 4K-class),
// then a frame-time governor that ignores isolated stalls, steps down on sustained misses, and probes back up with
// hysteresis and backoff. Auto mode stays at or above 60 fps; sub-60 levels require explicit pinning.

// Ordered best first. `fps` is the frame rate the level targets; `steps` is the fog raymarch step count.
export const LEVELS = [
  { name: 'full', fps: 60, steps: 20 },
  { name: 'hd-60', fps: 60, steps: 12 },
  { name: 'hd-60-lite', fps: 60, steps: 8 },
  { name: 'hd-30', fps: 30, steps: 16 },
];

export function gpuTier(model) {
  return String(model || '').startsWith('AppleTV5,') ? 'a8' : 'modern';
}

export const DEFAULTS = {
  warmupMs: 3000,
  windowMs: 2000,
  missRatio: 0.03,
  strikes: 2,
  burstSpanMs: 200,
  maxMissesPerCluster: 2,
  upMissRatio: 0.005,
  upHoldMs: 10_000,
  maxUpHoldMs: 160_000,
  probeConfirmMs: 10_000,
  oscillationCooldownMs: 60_000,
  cleanBucketMs: 1000,
  autoMinFps: 60,
};

const EPS = 1e-6;

// `pinned` (a level name) turns the governor off and allows explicit sub-60 levels such as `hd-30`.
// `apply(level)` must make the level take effect and return the frame rate it applied.
export function createGovernor({
  tier = 'modern',
  pinned = null,
  canSetFrameRate = true,
  apply = (level) => level.fps,
  log = () => {},
  warmupMs = DEFAULTS.warmupMs,
  windowMs = DEFAULTS.windowMs,
  missRatio = DEFAULTS.missRatio,
  strikes: strikesNeeded = DEFAULTS.strikes,
  burstSpanMs = DEFAULTS.burstSpanMs,
  maxMissesPerCluster = DEFAULTS.maxMissesPerCluster,
  upMissRatio = DEFAULTS.upMissRatio,
  upHoldMs = DEFAULTS.upHoldMs,
  maxUpHoldMs = DEFAULTS.maxUpHoldMs,
  probeConfirmMs = DEFAULTS.probeConfirmMs,
  oscillationCooldownMs = DEFAULTS.oscillationCooldownMs,
  cleanBucketMs = DEFAULTS.cleanBucketMs,
  autoMinFps = DEFAULTS.autoMinFps,
} = {}) {
  const startName = pinned || (tier === 'a8' ? 'hd-60' : 'full');
  const startIndex = Math.max(0, LEVELS.findIndex((l) => l.name === startName));
  let index = startIndex;
  const adaptive = !pinned;
  const history = [];

  const canStepDown = () => {
    const next = index + 1;
    if (next >= LEVELS.length) return false;
    return LEVELS[next].fps >= autoMinFps && (canSetFrameRate || LEVELS[next].fps >= 60);
  };
  const canStepUp = () => index > startIndex;

  let t0 = null;
  let lastNow = null;
  let appliedFps = 60;

  // Step-down window state (active after warmup).
  let downWindowStart = null;
  let downFrames = 0;
  let downMisses = 0;
  let clusterStart = null;
  let clusterCount = 0;
  let clusterMisses = 0;
  let effectiveMisses = 0;
  let strikes = 0;

  // Step-up hysteresis, backoff, and oscillation-rate-limit state.
  let currentUpHoldMs = upHoldMs;
  let probingUp = false;
  let lastStepUpAt = null;
  let lastOscillationAt = null;
  const cleanBuckets = [];
  let cleanBucketStart = null;
  let cleanBucketFrames = 0;
  let cleanBucketMisses = 0;

  const resetDownWindow = (start = null) => {
    downWindowStart = start;
    downFrames = 0;
    downMisses = 0;
    clusterStart = null;
    clusterCount = 0;
    clusterMisses = 0;
    effectiveMisses = 0;
  };

  const resetCleanTracking = (start = null) => {
    cleanBuckets.length = 0;
    cleanBucketStart = start;
    cleanBucketFrames = 0;
    cleanBucketMisses = 0;
  };

  const set = (i, reason, now = null) => {
    index = i;
    const level = LEVELS[index];
    const fps = apply(level);
    appliedFps = fps > 0 ? fps : 60;
    history.push({ level: level.name, fps, reason });
    log('ThreeFog3D quality ' + JSON.stringify({ tier, ...level, appliedFps: fps, reason }));
    t0 = now;
    strikes = 0;
    resetDownWindow(null);
    resetCleanTracking(now);
  };

  const trailingClean = (requiredMs) => {
    let durationMs = 0;
    let frames = 0;
    let misses = 0;
    for (let i = cleanBuckets.length - 1; i >= 0; i--) {
      const b = cleanBuckets[i];
      durationMs += b.durationMs;
      frames += b.frames;
      misses += b.misses;
      if (durationMs >= requiredMs - EPS) break;
    }
    if (durationMs < requiredMs - EPS) return null;
    const minFrames = Math.floor((requiredMs / 1000) * appliedFps * 0.8);
    if (frames < minFrames) return null;
    const ratio = misses / Math.max(1, frames);
    return ratio < upMissRatio ? { durationMs, frames, misses, ratio } : null;
  };

  set(index, adaptive ? 'tier ' + tier : 'pinned');

  return {
    get level() { return LEVELS[index]; },
    get adaptive() { return adaptive; },
    get history() { return history; },
    get upHoldMs() { return currentUpHoldMs; },
    // `dt` is the interval since the previous frame, in ms.
    frame(now, dt) {
      if (!adaptive) return;
      if (!Number.isFinite(now) || !Number.isFinite(dt) || dt <= 0) return;
      if (!canStepDown() && !canStepUp() && !probingUp) return;

      if (lastNow !== null && now === lastNow) return;

      if (t0 === null) t0 = now;
      if (now < t0 || (lastNow !== null && now < lastNow)) {
        const refNow = lastNow !== null ? Math.max(lastNow, t0) : t0;
        const rebase = (ts) => (ts === null ? null : now - Math.max(0, refNow - ts));
        lastStepUpAt = rebase(lastStepUpAt);
        lastOscillationAt = rebase(lastOscillationAt);
        t0 = now;
        lastNow = now;
        strikes = 0;
        resetDownWindow(null);
        resetCleanTracking(now);
        return;
      }
      lastNow = now;

      const period = 1000 / appliedFps;
      const missed = dt > period * 1.5;

      // 1. Evaluate sustained misses for step-down (only after warmup).
      if (canStepDown() && now - t0 >= warmupMs - EPS) {
        if (downWindowStart === null) {
          resetDownWindow(now);
        } else {
          downFrames++;
          if (missed) {
            downMisses++;
            const missStart = now - dt;
            if (clusterStart === null || now - clusterStart > burstSpanMs + EPS) {
              clusterStart = missStart;
              clusterCount++;
              clusterMisses = 1;
            } else {
              clusterMisses++;
            }
            if (clusterMisses <= maxMissesPerCluster) effectiveMisses++;
          }

          if (now - downWindowStart >= windowMs - EPS) {
            const effectiveRatio = effectiveMisses / Math.max(1, downFrames);
            const rawRatio = downMisses / Math.max(1, downFrames);
            // Ignore isolated stalls or single-span <= burstSpanMs bursts; require misses across >= 2 spans.
            const sustainedBad = clusterCount >= 2 && effectiveRatio > missRatio;
            strikes = sustainedBad ? strikes + 1 : 0;
            resetDownWindow(now);

            if (strikes >= strikesNeeded) {
              const wasProbe = probingUp;
              if (wasProbe) {
                probingUp = false;
                currentUpHoldMs = Math.min(maxUpHoldMs, currentUpHoldMs * 2);
                lastOscillationAt = now;
              } else if (lastStepUpAt !== null && now - lastStepUpAt < oscillationCooldownMs - EPS) {
                lastOscillationAt = now;
              }
              const prefix = wasProbe ? 'probe failed: ' : '';
              set(index + 1, `${prefix}missed ${Math.round(rawRatio * 100)}% of ${appliedFps} fps frames`, now);
              return;
            }
          }
        }
      }

      // 2. Track clean running windows for probe confirmation and upward hysteresis.
      if (!canStepUp() && !probingUp) return;
      if (dt >= cleanBucketMs - EPS) {
        resetCleanTracking(now);
        return;
      }
      if (cleanBucketStart === null) cleanBucketStart = now - dt;
      cleanBucketFrames++;
      if (missed) cleanBucketMisses++;

      if (now - cleanBucketStart < cleanBucketMs - EPS) return;

      const bucketDuration = now - cleanBucketStart;
      const bucket = { durationMs: bucketDuration, frames: cleanBucketFrames, misses: cleanBucketMisses };
      cleanBuckets.push(bucket);
      cleanBucketStart = now;
      cleanBucketFrames = 0;
      cleanBucketMisses = 0;

      const retainMs = Math.max(maxUpHoldMs, probeConfirmMs) + cleanBucketMs;
      let totalRetained = cleanBuckets.reduce((sum, b) => sum + b.durationMs, 0);
      while (cleanBuckets.length > 1 && totalRetained - cleanBuckets[0].durationMs >= retainMs) {
        totalRetained -= cleanBuckets.shift().durationMs;
      }

      const recentSpike = bucket.misses / Math.max(1, bucket.frames) >= missRatio;
      if (strikes > 0 || recentSpike) return;

      if (probingUp && trailingClean(probeConfirmMs)) {
        probingUp = false;
        currentUpHoldMs = upHoldMs;
      }

      if (!canStepUp()) return;
      if (lastOscillationAt !== null && now - lastOscillationAt < oscillationCooldownMs - EPS) return;

      const clean = trailingClean(currentUpHoldMs);
      if (clean) {
        probingUp = true;
        lastStepUpAt = now;
        set(index - 1, `clean ${Math.round(clean.durationMs / 1000)}s (${(clean.ratio * 100).toFixed(2)}% missed)`, now);
      }
    },
  };
}
