// Per-device quality: a starting level from the GPU tier (Apple TV HD is A8; everything newer counts as 4K-class),
// then a governor that steps down while frames miss their deadline and settles at a steady 30 fps when 60 is out
// of reach. It only steps down, so it never oscillates.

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

const WARMUP_MS = 3000, WINDOW_MS = 2000, MISS_RATIO = 0.03, STRIKES = 2;

// `pinned` (a level name) turns the governor off. `apply(level)` must make the level take effect and return the
// frame rate it applied. Without `canSetFrameRate` the levels below 60 fps are out of reach: the host would stay
// at 60 fps while the level's extra steps made frames slower.
export function createGovernor({ tier, pinned, canSetFrameRate = true, apply, log }) {
  const startName = pinned || (tier === 'a8' ? 'hd-60' : 'full');
  let index = Math.max(0, LEVELS.findIndex((l) => l.name === startName));
  const reachable = (i) => i < LEVELS.length && (canSetFrameRate || LEVELS[i].fps >= 60);
  const adaptive = !pinned;
  const history = [];
  let windowStart = null, frames = 0, misses = 0, strikes = 0, t0 = null, appliedFps = 60;

  const set = (i, reason) => {
    index = i;
    const level = LEVELS[index];
    const fps = apply(level);
    appliedFps = fps > 0 ? fps : 60;
    history.push({ level: level.name, fps, reason });
    log('ThreeFog3D quality ' + JSON.stringify({ tier, ...level, appliedFps: fps, reason }));
  };
  set(index, adaptive ? 'tier ' + tier : 'pinned');

  return {
    get level() { return LEVELS[index]; },
    get adaptive() { return adaptive; },
    get history() { return history; },
    // `dt` is the interval since the previous frame, in ms.
    frame(now, dt) {
      if (!adaptive || !reachable(index + 1)) return;
      if (t0 === null) t0 = now;
      if (now - t0 < WARMUP_MS) return;
      if (windowStart === null) { windowStart = now; frames = misses = 0; return; }
      const period = 1000 / appliedFps;
      frames++;
      if (dt > period * 1.5) misses++;
      if (now - windowStart < WINDOW_MS) return;
      const ratio = misses / Math.max(1, frames);
      strikes = ratio > MISS_RATIO ? strikes + 1 : 0;
      windowStart = now;
      frames = misses = 0;
      if (strikes >= STRIKES) {
        strikes = 0;
        t0 = now;  // let the new level warm up, then judge it on fresh windows
        windowStart = null;
        set(index + 1, `missed ${Math.round(ratio * 100)}% of ${appliedFps} fps frames`);
      }
    },
  };
}
