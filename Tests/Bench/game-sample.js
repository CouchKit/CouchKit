// Include in a diagnostic game bundle only. Start after warmup, once per launch.
globalThis.createGameSample = function (run, now = () => performance.now()) {
  const calls = Object.create(null), intervals = [];
  let frames = 0, last;
  return {
    trace(name, method) {
      const row = calls[name] ??= { count: 0, cpuMs: 0 };
      return function (...args) {
        row.count++;
        const start = now();
        try { return method.apply(this, args); }
        finally { row.cpuMs += now() - start; }
      };
    },
    frame() {
      const time = now();
      if (last !== undefined) intervals.push(time - last);
      last = time;
      frames++;
    },
    result() {
      if (frames < 2) throw Error('need frame intervals');
      if (Object.keys(calls).length) return { run, frames, calls };
      const sorted = intervals.slice().sort((a, b) => a - b);
      return { run, frames: sorted.length, profiled: false,
        p95: sorted[Math.floor(sorted.length * 0.95)], max: sorted[sorted.length - 1] };
    },
  };
};
