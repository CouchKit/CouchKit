/// <reference path="../../Sources/CouchKit/Resources/couchkit.d.ts" />
export {};

// CouchLanes — bowling physics prototype (simulation + debug view + tuning harness).
//   swift run couchkit-preview Examples/CouchLanes/game.ts --watch
//   swift run -c release couchkit-harness --bundle Examples/CouchLanes/game.ts --probes Examples/CouchLanes/probes.json
//
// Coordinates are top-down, in metres: y runs from the foul line (0) toward the pins,
// x is lateral with +x to the bowler's right. Board 20 is the lane centre and board 1
// the right edge (right-handed numbering). Positive spin hooks left, toward the 1-3 pocket.

// ============================================================================
// Tuning: every physical and gameplay constant lives here.
// ============================================================================

const TUNING = {
  gravity: 9.81,
  lane: {
    headPinY: 18.288,
    halfWidth: 0.52705,
    gutterWidth: 0.2355,
    boardWidth: 0.02703,
    pinSpacing: 0.3048,
    pitY: 19.156,
    kickbackStartY: 17.7,
    arrowsY: 4.57,
  },
  ball: {
    radius: 0.1085,
    // Solid-sphere-like inertia factor (I = k·m·R²). Real cores sit near 0.38–0.42.
    inertiaK: 0.4,
    refMassKg: 6.8,
    // Angle between the spin axis and the direction of travel; 0 = pure forward roll.
    axisRotation: 0.8,
    // Lighter balls bite a little earlier: μ_eff = μ · (ref / m)^exponent.
    massHookExponent: 0.25,
    rollingResistance: 0.01,
    rollSlipEps: 0.015,
    // A sliding ball counts as hooking once friction bends its path this hard (m/s² sideways).
    hookLatAccel: 0.3,
    stopSpeed: 0.08,
    // A stopped ball only rolls again if a hit leaves it faster than this.
    wakeSpeed: 0.12,
    // Cosmetic roll-off speed once the ball is in the channel (its exit is recorded before this).
    gutterRollSpeed: 1,
  },
  oil: {
    length: 12.19,
    ramp: 1.6,
    muCentre: 0.018,
    muEdge: 0.05,
    // Oil is heavier in the middle (a "house" shape): μ blends to muEdge beyond this |x|.
    centreHalfWidth: 0.2,
    muDry: 0.19,
    muDeck: 0.2,
  },
  pin: {
    massKg: 1.53,
    radius: 0.0605,
    capsuleRadius: 0.052,
    // Plan-view segment length of a lying pin (total length minus the two end radii).
    lyingSegment: 0.27,
    // Rocking model: tilt about the base edge; past criticalTilt the pin topples.
    criticalTilt: 0.19,
    rockStiffness: 45,
    rockRestitution: 0.45,
    rockDamping: 1.2,
    // Tilt rate (rad/s) per N·s of horizontal impulse at belly height.
    tiltGain: 2.3,
    wobbleVisibleTilt: 0.01,
    settleTilt: 0.004,
    settleTiltRate: 0.06,
    maxFallRate: 16,
    baseFriction: 0.35,
    slideFriction: 0.3,
    rollFriction: 0.06,
    yawDamping: 1.4,
    // A pin that is still upright but slid this far off its spot counts as down.
    slideDownDist: 0.2,
    settleSpeed: 0.03,
    gutterRestSpeed: 0.8,
    // Seeded per-rack variation: spotting tolerance (m) and restitution spread.
    spotJitter: 0.002,
    restitutionJitter: 0.04,
  },
  contact: {
    ballPin: 0.66,
    pinPin: 0.5,
    wall: 0.35,
    friction: 0.15,
    correction: 0.8,
    slop: 0.0005,
    // Resting contacts shallower than this don't wake sleeping pins.
    wakePenetration: 0.002,
    iterations: 2,
  },
  sim: {
    frameHz: 60,
    substeps: 4,
    // After first contact the shot ends once everything sleeps, or at this pin-action deadline.
    pinActionTime: 12,
    // Safety stop for any shot, counted from release.
    hardTimeLimit: 40,
    maxCatchUpFrames: 3,
    trailEvery: 4,
    trailMax: 480,
    // Entry is sampled here (before any pin contact) and projected to the head-pin line.
    entrySampleY: 17.9,
  },
  // Launch limits shared by the parser, the aim solver and the UI controls.
  limits: {
    speed: { min: 3, max: 11, fallback: 8 },
    aim: { min: -0.08, max: 0.08, fallback: 0 },
    startX: { min: -0.5, max: 0.5, fallback: 0 },
    spin: { min: -8, max: 8, fallback: 0 },
    massKg: { min: 2.72, max: 7.26, fallback: 6.35 },
  },
  suite: {
    runs: 20,
    maxRuns: 500,
    // Sim substeps between time-budget checks while the suite runs inside the frame loop.
    sliceSteps: 120,
    // ≈ 1 board standard deviation at the head pin: a consistent league bowler.
    aimSigma: 0.0008,
    speedSigma: 0.08,
    spinSigma: 0.12,
    startXSigma: 0.01,
  },
} as const;

// ============================================================================
// Types
// ============================================================================

/** The swing a player (or the phone widget, later) produces. */
interface ThrowInput {
  /** Release speed, m/s (≈ 5–10). */
  speed: number;
  /** Launch angle in radians; positive heads toward +x (the bowler's right). */
  aim: number;
  /** Lateral release position, metres from the lane centre (+x right). */
  startX: number;
  /** Signed rev rate in revolutions per second (5 rps = 300 rpm). Positive hooks left. */
  spin: number;
  /** Ball mass, 2.72–7.26 kg (6–16 lb). */
  massKg: number;
}

/** Untrusted throw data (a phone payload, a probe, the suite); parseThrow turns it into a ThrowInput. */
type RawThrow = Readonly<Partial<Record<keyof ThrowInput, unknown>>>;

const THROW_KEYS: ReadonlyArray<keyof ThrowInput> = ['speed', 'aim', 'startX', 'spin', 'massKg'];

type BallPhase = 'ready' | 'skid' | 'hook' | 'roll' | 'gutter' | 'pit' | 'stopped';

/** Trail samples store the phase as a number: [x, y, code, …]. */
const PHASE_CODE: Readonly<Record<BallPhase, number>> = { ready: 0, skid: 1, hook: 2, roll: 3, gutter: 4, pit: 5, stopped: 6 };
type PinState = 'standing' | 'wobbling' | 'fallen';

interface Body {
  x: number;
  y: number;
  vx: number;
  vy: number;
  w: number;
  invMass: number;
  invInertia: number;
  axisX: number;
  axisY: number;
  halfLen: number;
  radius: number;
  /** d(halfLen)/dt while a pin topples: the head sweeps outward from the base. */
  sweep: number;
}

interface Ball extends Body {
  massKg: number;
  spin: number;
  wx: number;
  wy: number;
  phase: BallPhase;
}

interface Pin extends Body {
  readonly num: number;
  spotX: number;
  spotY: number;
  state: PinState;
  tiltX: number;
  tiltY: number;
  tiltVX: number;
  tiltVY: number;
  fallAngle: number;
  fallRate: number;
  restScale: number;
  awake: boolean;
  inPit: boolean;
  inGutter: boolean;
  maxTilt: number;
}

interface PathTrack {
  hookStartY: number;
  rollStartY: number;
  breakpointX: number;
  breakpointY: number;
  maxOutX: number;
  entryX: number;
  entryAngle: number;
  entrySpeed: number;
  entryPhase: BallPhase;
  firstContactT: number;
  firstContactX: number;
  firstContactY: number;
  preVX: number;
  preVY: number;
  exitX: number;
  exitY: number;
  exitVX: number;
  exitVY: number;
  exited: boolean;
  exitedByStop: boolean;
  gutterY: number;
  gutterAfterContact: boolean;
}

interface SimState {
  readonly seed: number;
  t: number;
  steps: number;
  ball: Ball;
  pins: Pin[];
  input: ThrowInput | null;
  trail: number[];
  track: PathTrack;
  done: boolean;
  /** The shot hit the pin-action deadline or the hard limit with something still moving. */
  timedOut: boolean;
  /** Optional debug log of significant contacts: [t, a, b, impulse] with 0 = ball, -1 = wall. */
  log: number[][] | null;
}

interface BallSummary {
  startX: number;
  /** Went into the channel before touching a pin. */
  gutterMiss: boolean;
  /** Touched pins first, then dropped into the channel. */
  gutterAfterContact: boolean;
  hookStartY: number | null;
  rollStartY: number | null;
  breakpointBoard: number | null;
  breakpointY: number | null;
  entryBoard: number | null;
  entryX: number | null;
  entryAngleDeg: number | null;
  entrySpeed: number | null;
  entryPhase: BallPhase | null;
  firstContactY: number | null;
  deflectionDeg: number | null;
  deflectionM: number | null;
}

interface ShotResult {
  pinsDown: number[];
  pinsStanding: number[];
  count: number;
  strike: boolean;
  split: boolean;
  leave: string;
  wobbled: number[];
  ball: BallSummary;
  frames: number;
  simTime: number;
  timedOut: boolean;
}

// ============================================================================
// Simulation (pure: no canvas, no CouchKit calls)
// ============================================================================

function mulberry32(seed: number): () => number {
  let a = seed >>> 0 || 0x9e3779b9;
  return () => {
    a = (a + 0x6d2b79f5) >>> 0;
    let t = a;
    t = Math.imul(t ^ (t >>> 15), t | 1);
    t ^= t + Math.imul(t ^ (t >>> 7), t | 61);
    return ((t ^ (t >>> 14)) >>> 0) / 4294967296;
  };
}

function gauss(rand: () => number): number {
  const u = Math.max(1e-9, rand());
  const v = rand();
  return Math.sqrt(-2 * Math.log(u)) * Math.cos(2 * Math.PI * v);
}

const clamp = (v: number, lo: number, hi: number): number => (v < lo ? lo : v > hi ? hi : v);
const boardOf = (x: number): number => 20 - x / TUNING.lane.boardWidth;

/** Pin spots in pin-number order (1 = head pin). */
const PIN_SPOTS: ReadonlyArray<readonly [number, number]> = (() => {
  const s = TUNING.lane.pinSpacing;
  const row = s * Math.sin(Math.PI / 3);
  const y0 = TUNING.lane.headPinY;
  const rows: number[][] = [[0], [-0.5, 0.5], [-1, 0, 1], [-1.5, -0.5, 0.5, 1.5]];
  const out: Array<readonly [number, number]> = [];
  rows.forEach((r, ri) => r.forEach((c) => out.push([c * s, y0 + ri * row] as const)));
  return out;
})();

/** Triangle neighbours (one spacing apart), used for split detection. */
const PIN_NEIGHBOURS: ReadonlyArray<ReadonlyArray<number>> = PIN_SPOTS.map(([ax, ay], i) =>
  PIN_SPOTS.flatMap(([bx, by], j) =>
    j !== i && Math.hypot(ax - bx, ay - by) < TUNING.lane.pinSpacing * 1.05 ? [j + 1] : [],
  ),
);

function laneMu(x: number, y: number): number {
  const oil = TUNING.oil;
  if (y >= TUNING.lane.headPinY - 0.4) return oil.muDeck;
  const edgeT = clamp((Math.abs(x) - oil.centreHalfWidth) / (TUNING.lane.halfWidth - oil.centreHalfWidth), 0, 1);
  const muOil = oil.muCentre + (oil.muEdge - oil.muCentre) * edgeT;
  const rampT = clamp((y - (oil.length - oil.ramp * 0.5)) / oil.ramp, 0, 1);
  return muOil + (oil.muDry - muOil) * rampT;
}

function makeBall(): Ball {
  return {
    x: 0, y: 0, vx: 0, vy: 0, w: 0,
    invMass: 1 / TUNING.ball.refMassKg, invInertia: 0,
    axisX: 1, axisY: 0, halfLen: 0, radius: TUNING.ball.radius, sweep: 0,
    massKg: TUNING.ball.refMassKg, spin: 0, wx: 0, wy: 0, phase: 'ready',
  };
}

function makeTrack(): PathTrack {
  return {
    hookStartY: NaN, rollStartY: NaN, breakpointX: NaN, breakpointY: NaN, maxOutX: NaN,
    entryX: NaN, entryAngle: NaN, entrySpeed: NaN, entryPhase: 'ready',
    firstContactT: NaN, firstContactX: NaN, firstContactY: NaN, preVX: 0, preVY: 0,
    exitX: NaN, exitY: NaN, exitVX: 0, exitVY: 0, exited: false, exitedByStop: false,
    gutterY: NaN, gutterAfterContact: false,
  };
}

function rackPins(seed: number): Pin[] {
  const rand = mulberry32(seed * 7919 + 17);
  const p = TUNING.pin;
  return PIN_SPOTS.map(([sx, sy], i) => {
    const jx = (rand() * 2 - 1) * p.spotJitter;
    const jy = (rand() * 2 - 1) * p.spotJitter;
    const restScale = 1 + (rand() * 2 - 1) * p.restitutionJitter;
    return {
      num: i + 1,
      spotX: sx + jx, spotY: sy + jy,
      x: sx + jx, y: sy + jy, vx: 0, vy: 0, w: 0,
      invMass: 1 / p.massKg, invInertia: 0,
      axisX: 1, axisY: 0, halfLen: 0, radius: p.radius, sweep: 0,
      state: 'standing' as PinState,
      tiltX: 0, tiltY: 0, tiltVX: 0, tiltVY: 0, fallAngle: 0, fallRate: 0,
      restScale, awake: false, inPit: false, inGutter: false, maxTilt: 0,
    };
  });
}

function createSim(seed: number = 1): SimState {
  return { seed, t: 0, steps: 0, ball: makeBall(), pins: rackPins(seed), input: null, trail: [], track: makeTrack(), done: false, timedOut: false, log: null };
}

/** The single launch boundary: missing or NaN fields fall back, the rest (including ±Infinity) clamp to TUNING.limits. */
function parseThrow(raw: RawThrow): ThrowInput {
  const src: RawThrow = typeof raw === 'object' && raw !== null ? raw : {};
  const out: ThrowInput = { speed: 0, aim: 0, startX: 0, spin: 0, massKg: 0 };
  for (const key of THROW_KEYS) {
    const lim = TUNING.limits[key];
    const v = src[key];
    out[key] = typeof v === 'number' && !Number.isNaN(v) ? clamp(v, lim.min, lim.max) : lim.fallback;
  }
  return out;
}

function launchBall(ball: Ball, raw: RawThrow): ThrowInput {
  const b = TUNING.ball;
  const input = parseThrow(raw);
  const omega = input.spin * 2 * Math.PI;
  ball.massKg = input.massKg;
  ball.invMass = 1 / input.massKg;
  ball.spin = input.spin;
  ball.x = input.startX;
  ball.y = 0;
  ball.vx = input.speed * Math.sin(input.aim);
  ball.vy = input.speed * Math.cos(input.aim);
  // Spin axis in the lane frame: a forward-roll share plus side rotation.
  ball.wx = -Math.abs(omega) * Math.cos(b.axisRotation);
  ball.wy = -omega * Math.sin(b.axisRotation);
  ball.phase = 'skid';
  return input;
}

function launch(sim: SimState, raw: RawThrow): void {
  sim.t = 0;
  sim.steps = 0;
  sim.done = false;
  sim.timedOut = false;
  sim.trail.length = 0;
  sim.track = makeTrack();
  sim.ball = makeBall();
  sim.input = launchBall(sim.ball, raw);
  sim.trail.push(sim.ball.x, sim.ball.y, PHASE_CODE.skid);
}

/** Lane friction on the ball: slip at the contact patch drives skid → hook → roll. */
function integrateBall(ball: Ball, dt: number): void {
  const B = TUNING.ball;
  const L = TUNING.lane;
  const g = TUNING.gravity;
  if (ball.phase === 'pit' || ball.phase === 'ready') return;
  if (ball.phase === 'stopped') {
    ball.vx = ball.vy = ball.wx = ball.wy = 0;
    return;
  }
  if (ball.phase === 'gutter') {
    ball.vx = 0;
    ball.vy = Math.max(ball.vy, B.gutterRollSpeed);
    ball.x = Math.sign(ball.x) * (L.halfWidth + L.gutterWidth * 0.5);
    ball.y += ball.vy * dt;
    if (ball.y > L.pitY) ball.phase = 'pit';
    return;
  }
  const R = B.radius;
  const k = B.inertiaK;
  const mu = laneMu(ball.x, ball.y) * Math.pow(B.refMassKg / ball.massKg, B.massHookExponent);
  const sx = ball.vx - R * ball.wy;
  const sy = ball.vy + R * ball.wx;
  const slip = Math.hypot(sx, sy);
  const a = mu * g;
  const slipDrop = a * dt * (1 + 1 / k);
  if (slip > B.rollSlipEps && slip > slipDrop) {
    const ax = (-a * sx) / slip;
    const ay = (-a * sy) / slip;
    const sp = Math.hypot(ball.vx, ball.vy);
    const latAcc = sp > 1e-6 ? Math.abs(ay * ball.vx - ax * ball.vy) / sp : 0;
    ball.vx += ax * dt;
    ball.vy += ay * dt;
    ball.wx += (ay / (k * R)) * dt;
    ball.wy += (-ax / (k * R)) * dt;
    ball.phase = latAcc > B.hookLatAccel ? 'hook' : 'skid';
  } else {
    if (slip > 0) {
      const f = 1 / (1 + 1 / k);
      ball.vx -= sx * f;
      ball.vy -= sy * f;
    }
    const sp = Math.hypot(ball.vx, ball.vy);
    if (sp > 1e-6) {
      const ns = Math.max(0, sp - B.rollingResistance * g * dt);
      ball.vx *= ns / sp;
      ball.vy *= ns / sp;
    }
    ball.wx = -ball.vy / R;
    ball.wy = ball.vx / R;
    ball.phase = 'roll';
  }
  ball.x += ball.vx * dt;
  ball.y += ball.vy * dt;
  if (Math.abs(ball.x) > L.halfWidth && ball.y < L.pitY) {
    ball.phase = 'gutter';
  } else if (ball.y > L.pitY) {
    ball.phase = 'pit';
  } else if (Math.hypot(ball.vx, ball.vy) < B.stopSpeed) {
    ball.phase = 'stopped';
  }
}

function updatePinShape(pin: Pin): void {
  const P = TUNING.pin;
  if (pin.state !== 'fallen') {
    pin.halfLen = 0;
    pin.sweep = 0;
    pin.radius = P.radius;
    pin.invInertia = 0;
    return;
  }
  const s = Math.sin(pin.fallAngle);
  const full = P.lyingSegment * 0.5;
  pin.halfLen = full * s;
  pin.sweep = pin.fallAngle < Math.PI / 2 ? full * Math.cos(pin.fallAngle) * pin.fallRate : 0;
  pin.radius = P.radius + (P.capsuleRadius - P.radius) * s;
  const len = 2 * (pin.halfLen + pin.radius);
  pin.invInertia = 1 / (P.massKg * Math.max(0.004, (len * len) / 12));
}

function topple(pin: Pin): void {
  const tilt = Math.hypot(pin.tiltX, pin.tiltY);
  const dx = tilt > 1e-9 ? pin.tiltX / tilt : 0;
  const dy = tilt > 1e-9 ? pin.tiltY / tilt : 1;
  pin.state = 'fallen';
  pin.axisX = dx;
  pin.axisY = dy;
  pin.fallAngle = TUNING.pin.criticalTilt;
  pin.fallRate = clamp(Math.max(0.5, pin.tiltVX * dx + pin.tiltVY * dy), 0, TUNING.pin.maxFallRate);
  pin.tiltX = pin.tiltY = pin.tiltVX = pin.tiltVY = 0;
  updatePinShape(pin);
}

/** Upright rocking about the base rim; returns true while the pin still moves. */
function integrateTilt(pin: Pin, dt: number): void {
  const P = TUNING.pin;
  const tilt = Math.hypot(pin.tiltX, pin.tiltY);
  if (tilt > 1e-9) {
    const acc = -P.rockStiffness * Math.sin(Math.max(0, P.criticalTilt - tilt));
    pin.tiltVX += (acc * pin.tiltX) / tilt * dt;
    pin.tiltVY += (acc * pin.tiltY) / tilt * dt;
  }
  const damp = Math.max(0, 1 - P.rockDamping * dt);
  pin.tiltVX *= damp;
  pin.tiltVY *= damp;
  const ox = pin.tiltX;
  const oy = pin.tiltY;
  pin.tiltX += pin.tiltVX * dt;
  pin.tiltY += pin.tiltVY * dt;
  if (ox * pin.tiltX + oy * pin.tiltY < 0) {
    // The base slaps down on the opposite rim: lose energy, keep rocking the other way.
    pin.tiltVX *= P.rockRestitution;
    pin.tiltVY *= P.rockRestitution;
  }
  const nt = Math.hypot(pin.tiltX, pin.tiltY);
  if (nt > pin.maxTilt) pin.maxTilt = nt;
  if (nt >= P.criticalTilt) {
    topple(pin);
    return;
  }
  if (nt < P.settleTilt && Math.hypot(pin.tiltVX, pin.tiltVY) < P.settleTiltRate) {
    pin.tiltX = pin.tiltY = pin.tiltVX = pin.tiltVY = 0;
    pin.state = 'standing';
  } else if (nt > P.wobbleVisibleTilt) {
    pin.state = 'wobbling';
  }
}

function integratePin(pin: Pin, dt: number): void {
  const P = TUNING.pin;
  const L = TUNING.lane;
  const g = TUNING.gravity;
  if (!pin.awake || pin.inPit) return;
  if (pin.state !== 'fallen') integrateTilt(pin, dt);
  let lying = false;
  if (pin.state === 'fallen') {
    if (pin.fallAngle < Math.PI / 2) {
      const acc = P.rockStiffness * Math.sin(pin.fallAngle - P.criticalTilt + 0.05);
      pin.fallRate = Math.min(P.maxFallRate, pin.fallRate + acc * dt);
      const prevHalf = pin.halfLen;
      pin.fallAngle = Math.min(Math.PI / 2, pin.fallAngle + pin.fallRate * dt);
      updatePinShape(pin);
      // The base stays put while the head swings out, so the centre shifts.
      pin.x += pin.axisX * (pin.halfLen - prevHalf);
      pin.y += pin.axisY * (pin.halfLen - prevHalf);
    } else {
      lying = true;
      pin.sweep = 0;
    }
    pin.w *= Math.max(0, 1 - P.yawDamping * dt);
  }
  const speed = Math.hypot(pin.vx, pin.vy);
  if (speed > 1e-6) {
    if (lying) {
      // A lying pin rolls sideways easily but scrapes when it slides along its length.
      const va = pin.vx * pin.axisX + pin.vy * pin.axisY;
      const vlx = pin.vx - va * pin.axisX;
      const vly = pin.vy - va * pin.axisY;
      const vl = Math.hypot(vlx, vly);
      const na = Math.sign(va) * Math.max(0, Math.abs(va) - P.slideFriction * g * dt);
      const nl = Math.max(0, vl - P.rollFriction * g * dt);
      const sl = vl > 1e-9 ? nl / vl : 0;
      pin.vx = na * pin.axisX + vlx * sl;
      pin.vy = na * pin.axisY + vly * sl;
    } else {
      const ns = Math.max(0, speed - P.baseFriction * g * dt);
      pin.vx *= ns / speed;
      pin.vy *= ns / speed;
    }
  }
  pin.x += pin.vx * dt;
  pin.y += pin.vy * dt;
  if (pin.state === 'fallen') {
    const th = Math.atan2(pin.axisY, pin.axisX) + pin.w * dt;
    pin.axisX = Math.cos(th);
    pin.axisY = Math.sin(th);
  }
  if (pin.y > L.pitY + pin.radius) {
    pin.inPit = true;
    pin.awake = false;
    if (pin.state !== 'fallen') {
      pin.tiltY = 1;
      topple(pin);
    }
    return;
  }
  if (Math.abs(pin.x) > L.halfWidth + 0.02) {
    if (pin.state !== 'fallen') {
      pin.tiltX = Math.sign(pin.x);
      pin.tiltVX = Math.sign(pin.x) * 2;
      topple(pin);
    }
    if (Math.hypot(pin.vx, pin.vy) < P.gutterRestSpeed) {
      pin.inGutter = true;
      pin.awake = false;
      pin.fallAngle = Math.PI / 2;
      updatePinShape(pin);
      return;
    }
  }
  const resting = Math.hypot(pin.vx, pin.vy) < P.settleSpeed && Math.abs(pin.w) < 0.1;
  if (resting && pin.state === 'standing' && pin.tiltX === 0 && pin.tiltY === 0) pin.awake = false;
  if (resting && pin.state === 'fallen' && pin.fallAngle >= Math.PI / 2) pin.awake = false;
}

// Scratch outputs for the segment–segment closest-point query.
const SEG = { s: 0, t: 0, c1x: 0, c1y: 0, c2x: 0, c2y: 0 };

function closestSegSeg(
  p1x: number, p1y: number, q1x: number, q1y: number,
  p2x: number, p2y: number, q2x: number, q2y: number,
): void {
  const d1x = q1x - p1x, d1y = q1y - p1y;
  const d2x = q2x - p2x, d2y = q2y - p2y;
  const rx = p1x - p2x, ry = p1y - p2y;
  const a = d1x * d1x + d1y * d1y;
  const e = d2x * d2x + d2y * d2y;
  const f = d2x * rx + d2y * ry;
  let s = 0;
  let t = 0;
  const eps = 1e-12;
  if (a <= eps && e <= eps) {
    s = 0;
    t = 0;
  } else if (a <= eps) {
    t = clamp(f / e, 0, 1);
  } else {
    const c = d1x * rx + d1y * ry;
    if (e <= eps) {
      s = clamp(-c / a, 0, 1);
    } else {
      const b = d1x * d2x + d1y * d2y;
      const denom = a * e - b * b;
      s = denom > eps ? clamp((b * f - c * e) / denom, 0, 1) : 0;
      t = (b * s + f) / e;
      if (t < 0) {
        t = 0;
        s = clamp(-c / a, 0, 1);
      } else if (t > 1) {
        t = 1;
        s = clamp((b - c) / a, 0, 1);
      }
    }
  }
  SEG.s = s;
  SEG.t = t;
  SEG.c1x = p1x + d1x * s;
  SEG.c1y = p1y + d1y * s;
  SEG.c2x = p2x + d2x * t;
  SEG.c2y = p2y + d2y * t;
}

function isPin(b: Body): b is Pin {
  return (b as Pin).num !== undefined;
}

function isBall(b: Body): b is Ball {
  return (b as Ball).phase !== undefined;
}

function pointVelX(b: Body, py: number, u: number): number {
  return b.vx - b.w * (py - b.y) + b.axisX * b.sweep * (1 + u);
}

function pointVelY(b: Body, px: number, u: number): number {
  return b.vy + b.w * (px - b.x) + b.axisY * b.sweep * (1 + u);
}

function receiveImpulse(b: Body, jx: number, jy: number, px: number, py: number, u: number): void {
  b.vx += jx * b.invMass;
  b.vy += jy * b.invMass;
  b.w += b.invInertia * ((px - b.x) * jy - (py - b.y) * jx);
  if (isBall(b) && b.phase === 'stopped') {
    if (Math.hypot(b.vx, b.vy) > TUNING.ball.wakeSpeed) b.phase = 'roll';
    else b.vx = b.vy = 0;
  }
  if (isPin(b)) {
    b.awake = true;
    if (b.state === 'fallen' && b.sweep !== 0) {
      // A toppling head that strikes something gives up its swing (no free energy).
      const along = (jx * b.axisX + jy * b.axisY) * TUNING.pin.tiltGain * 0.5 * (1 + u);
      b.fallRate = clamp(b.fallRate + along, 0, TUNING.pin.maxFallRate);
    } else if (b.state !== 'fallen') {
      const k = TUNING.pin.tiltGain;
      b.tiltVX += jx * k;
      b.tiltVY += jy * k;
      if (b.tiltX === 0 && b.tiltY === 0) {
        // Seed a direction so the rocking model has an axis to work with.
        b.tiltX = jx * 1e-6;
        b.tiltY = jy * 1e-6;
      }
    }
  }
}

/** Resolves a capsule–capsule contact; returns the normal impulse (0 if none). */
function collide(a: Body, b: Body, restitution: number): number {
  closestSegSeg(
    a.x - a.axisX * a.halfLen, a.y - a.axisY * a.halfLen, a.x + a.axisX * a.halfLen, a.y + a.axisY * a.halfLen,
    b.x - b.axisX * b.halfLen, b.y - b.axisY * b.halfLen, b.x + b.axisX * b.halfLen, b.y + b.axisY * b.halfLen,
  );
  let nx = SEG.c2x - SEG.c1x;
  let ny = SEG.c2y - SEG.c1y;
  const rs = a.radius + b.radius;
  const d2 = nx * nx + ny * ny;
  if (d2 >= rs * rs) return 0;
  let d = Math.sqrt(d2);
  if (d < 1e-9) {
    nx = b.x - a.x;
    ny = b.y - a.y;
    d = Math.hypot(nx, ny);
    if (d < 1e-9) {
      nx = 0;
      ny = 1;
      d = 1;
    }
    nx /= d;
    ny /= d;
    d = 0;
  } else {
    nx /= d;
    ny /= d;
  }
  const C = TUNING.contact;
  const pen = rs - d;
  const px = (SEG.c1x + nx * a.radius + SEG.c2x - nx * b.radius) * 0.5;
  const py = (SEG.c1y + ny * a.radius + SEG.c2y - ny * b.radius) * 0.5;
  const ua = SEG.s * 2 - 1;
  const ub = SEG.t * 2 - 1;
  const rvx = pointVelX(b, py, ub) - pointVelX(a, py, ua);
  const rvy = pointVelY(b, px, ub) - pointVelY(a, px, ua);
  const vn = rvx * nx + rvy * ny;
  const sumInv = a.invMass + b.invMass;
  if (sumInv <= 0) return 0;
  // Positional correction, split by inverse mass.
  const corr = (Math.max(0, pen - C.slop) * C.correction) / sumInv;
  a.x -= nx * corr * a.invMass;
  a.y -= ny * corr * a.invMass;
  b.x += nx * corr * b.invMass;
  b.y += ny * corr * b.invMass;
  if (vn >= 0) {
    if (pen > C.wakePenetration) {
      if (isPin(a)) a.awake = true;
      if (isPin(b)) b.awake = true;
    }
    return 0;
  }
  const rax = px - a.x, ray = py - a.y;
  const rbx = px - b.x, rby = py - b.y;
  const raN = rax * ny - ray * nx;
  const rbN = rbx * ny - rby * nx;
  const kn = sumInv + a.invInertia * raN * raN + b.invInertia * rbN * rbN;
  const j = (-(1 + restitution) * vn) / kn;
  const tx = -ny, ty = nx;
  const vt = rvx * tx + rvy * ty;
  const raT = rax * ty - ray * tx;
  const rbT = rbx * ty - rby * tx;
  const kt = sumInv + a.invInertia * raT * raT + b.invInertia * rbT * rbT;
  const jt = clamp(-vt / kt, -C.friction * j, C.friction * j);
  const jx = nx * j + tx * jt;
  const jy = ny * j + ty * jt;
  receiveImpulse(a, -jx, -jy, px, py, ua);
  receiveImpulse(b, jx, jy, px, py, ub);
  return j;
}

function collideWalls(pin: Pin): void {
  const L = TUNING.lane;
  const wallX = L.halfWidth + L.gutterWidth;
  if (pin.y < L.kickbackStartY) return;
  for (let end = -1; end <= 1; end += 2) {
    const ex = pin.x + pin.axisX * pin.halfLen * end;
    const ey = pin.y + pin.axisY * pin.halfLen * end;
    const side = ex > 0 ? 1 : -1;
    const pen = Math.abs(ex) + pin.radius - wallX;
    if (pen <= 0) continue;
    const nx = -side;
    pin.x += nx * pen;
    const px = ex + side * pin.radius;
    const vn = pointVelX(pin, ey, end) * nx;
    if (vn >= 0) continue;
    const rN = (px - pin.x) * 0 - (ey - pin.y) * nx;
    const j = (-(1 + TUNING.contact.wall) * vn) / (pin.invMass + pin.invInertia * rN * rN);
    receiveImpulse(pin, nx * j, 0, px, ey, end);
  }
}

function logContact(sim: SimState, a: Body, b: Body | null, j: number): void {
  if (!sim.log || j < 0.05 || sim.log.length > 400) return;
  const id = (x: Body | null): number => (x === null ? -1 : isPin(x) ? x.num : 0);
  sim.log.push([Math.round(sim.t * 1000) / 1000, id(a), id(b), Math.round(j * 100) / 100]);
}

function solveContacts(sim: SimState): void {
  const ball = sim.ball;
  const pins = sim.pins;
  const C = TUNING.contact;
  const ballLive = ball.phase !== 'gutter' && ball.phase !== 'pit' && ball.phase !== 'ready' && ball.y > TUNING.lane.headPinY - 0.5;
  for (let it = 0; it < C.iterations; it++) {
    if (ballLive) {
      for (let i = 0; i < pins.length; i++) {
        const p = pins[i];
        if (p.inPit || p.inGutter) continue;
        const preVX = ball.vx, preVY = ball.vy;
        const j = collide(ball, p, C.ballPin * p.restScale);
        logContact(sim, ball, p, j);
        if (j > 0 && Number.isNaN(sim.track.firstContactY)) {
          sim.track.firstContactT = sim.t;
          sim.track.firstContactX = ball.x;
          sim.track.firstContactY = ball.y;
          sim.track.preVX = preVX;
          sim.track.preVY = preVY;
        }
      }
    }
    for (let i = 0; i < pins.length; i++) {
      const a = pins[i];
      if (a.inPit || a.inGutter) continue;
      for (let k = i + 1; k < pins.length; k++) {
        const b = pins[k];
        if (b.inPit || b.inGutter || (!a.awake && !b.awake)) continue;
        logContact(sim, a, b, collide(a, b, C.pinPin * 0.5 * (a.restScale + b.restScale)));
      }
      if (a.awake) collideWalls(a);
    }
  }
}

function recordTrack(sim: SimState, prevVX: number, prevY: number): void {
  const b = sim.ball;
  const tr = sim.track;
  const hookDir = b.spin >= 0 ? -1 : 1;
  const preContact = Number.isNaN(tr.firstContactY);
  if (preContact) {
    if (b.phase === 'hook' && Number.isNaN(tr.hookStartY)) tr.hookStartY = b.y;
    if (b.phase === 'roll' && Number.isNaN(tr.rollStartY)) tr.rollStartY = b.y;
    if (b.spin !== 0 && Number.isNaN(tr.breakpointY) && prevVX * hookDir < 0 && b.vx * hookDir >= 0) {
      tr.breakpointX = b.x;
      tr.breakpointY = b.y;
    }
  }
  if (b.phase === 'gutter' && Number.isNaN(tr.gutterY)) {
    tr.gutterY = b.y;
    tr.gutterAfterContact = !preContact;
  }
  if (Number.isNaN(tr.entryX) && b.phase !== 'gutter' && prevY < TUNING.sim.entrySampleY && b.y >= TUNING.sim.entrySampleY) {
    tr.entryX = b.x + (b.vx / Math.max(1e-6, b.vy)) * (TUNING.lane.headPinY - b.y);
    tr.entryAngle = Math.atan2(b.vx, b.vy);
    tr.entrySpeed = Math.hypot(b.vx, b.vy);
    tr.entryPhase = b.phase;
  }
  if (tr.exitedByStop && b.phase !== 'stopped') tr.exited = tr.exitedByStop = false;
  if (!tr.exited && !preContact && (b.phase === 'pit' || b.phase === 'gutter' || b.phase === 'stopped' || b.y > TUNING.lane.pitY - 0.05)) {
    tr.exited = true;
    tr.exitedByStop = b.phase === 'stopped';
    tr.exitX = b.x;
    tr.exitY = b.y;
    tr.exitVX = b.vx;
    tr.exitVY = b.vy;
  }
}

function settled(sim: SimState): boolean {
  const ph = sim.ball.phase;
  if (ph !== 'pit' && ph !== 'stopped' && !(ph === 'gutter' && sim.ball.y > TUNING.lane.pitY)) return false;
  for (const p of sim.pins) if (p.awake && !p.inPit) return false;
  return true;
}

function stepSim(sim: SimState, dt: number): void {
  if (sim.done || !sim.input) return;
  const b = sim.ball;
  const prevVX = b.vx;
  const prevY = b.y;
  integrateBall(b, dt);
  for (const p of sim.pins) integratePin(p, dt);
  solveContacts(sim);
  recordTrack(sim, prevVX, prevY);
  sim.t += dt;
  sim.steps++;
  if (sim.steps % TUNING.sim.trailEvery === 0 && b.phase !== 'pit' && sim.trail.length < TUNING.sim.trailMax * 3) {
    sim.trail.push(b.x, b.y, PHASE_CODE[b.phase]);
  }
  if (settled(sim)) {
    sim.done = true;
    return;
  }
  const S = TUNING.sim;
  const contactT = sim.track.firstContactT;
  if (sim.t >= S.hardTimeLimit || (!Number.isNaN(contactT) && sim.t - contactT >= S.pinActionTime)) {
    sim.done = true;
    sim.timedOut = true;
  }
}

/** Advance one display frame (1/frameHz) using fixed substeps. */
function stepFrame(sim: SimState): void {
  const n = TUNING.sim.substeps;
  const dt = 1 / (TUNING.sim.frameHz * n);
  for (let i = 0; i < n; i++) stepSim(sim, dt);
}

function pinIsDown(p: Pin): boolean {
  if (p.state === 'fallen' || p.inPit || p.inGutter) return true;
  return Math.hypot(p.x - p.spotX, p.y - p.spotY) > TUNING.pin.slideDownDist || Math.abs(p.x) > TUNING.lane.halfWidth;
}

function isSplit(standing: number[]): boolean {
  if (standing.length < 2 || standing.includes(1)) return false;
  const left = new Set(standing);
  const seen = new Set<number>([standing[0]]);
  const queue = [standing[0]];
  while (queue.length) {
    const n = queue.pop() as number;
    for (const m of PIN_NEIGHBOURS[n - 1]) {
      if (left.has(m) && !seen.has(m)) {
        seen.add(m);
        queue.push(m);
      }
    }
  }
  return seen.size < standing.length;
}

const numOrNull = (v: number, digits: number = 3): number | null =>
  Number.isNaN(v) ? null : Math.round(v * 10 ** digits) / 10 ** digits;

function shotResult(sim: SimState): ShotResult {
  const down = sim.pins.filter(pinIsDown).map((p) => p.num);
  const standing = sim.pins.filter((p) => !pinIsDown(p)).map((p) => p.num);
  const wobbled = sim.pins.filter((p) => !pinIsDown(p) && p.maxTilt > TUNING.pin.wobbleVisibleTilt).map((p) => p.num);
  const tr = sim.track;
  let deflectionDeg = NaN;
  let deflectionM = NaN;
  if (!Number.isNaN(tr.firstContactY) && tr.exited) {
    const a0 = Math.atan2(tr.preVX, tr.preVY);
    const a1 = Math.atan2(tr.exitVX, tr.exitVY);
    deflectionDeg = Math.abs(a1 - a0) * (180 / Math.PI);
    // Lateral gap between where the ball left the deck and where its pre-impact line pointed.
    const projX = tr.firstContactX + (tr.preVX / Math.max(1e-6, tr.preVY)) * (tr.exitY - tr.firstContactY);
    deflectionM = Math.abs(tr.exitX - projX);
  }
  const input = sim.input;
  return {
    pinsDown: down,
    pinsStanding: standing,
    count: down.length,
    strike: down.length === 10,
    split: isSplit(standing),
    leave: standing.length ? standing.join('-') : 'X',
    wobbled,
    ball: {
      startX: input ? input.startX : 0,
      gutterMiss: !Number.isNaN(tr.gutterY) && !tr.gutterAfterContact,
      gutterAfterContact: tr.gutterAfterContact,
      hookStartY: numOrNull(tr.hookStartY, 2),
      rollStartY: numOrNull(tr.rollStartY, 2),
      breakpointBoard: numOrNull(boardOf(tr.breakpointX), 1),
      breakpointY: numOrNull(tr.breakpointY, 2),
      entryBoard: numOrNull(boardOf(tr.entryX), 1),
      entryX: numOrNull(tr.entryX, 3),
      entryAngleDeg: numOrNull(-tr.entryAngle * (180 / Math.PI), 2),
      entrySpeed: numOrNull(tr.entrySpeed, 2),
      entryPhase: Number.isNaN(tr.entryX) ? null : tr.entryPhase,
      firstContactY: numOrNull(tr.firstContactY, 3),
      deflectionDeg: numOrNull(deflectionDeg, 2),
      deflectionM: numOrNull(deflectionM, 3),
    },
    frames: Math.ceil(sim.t * TUNING.sim.frameHz - 1e-6),
    simTime: Math.round(sim.t * 1000) / 1000,
    timedOut: sim.timedOut,
  };
}

/** Public simulation API (pure; safe to drive headlessly). */
const LanesSim = {
  create: createSim,
  rack(sim: SimState): void {
    sim.pins = rackPins(sim.seed);
    sim.ball = makeBall();
    sim.input = null;
    sim.trail.length = 0;
    sim.track = makeTrack();
    sim.t = 0;
    sim.steps = 0;
    sim.done = false;
    sim.timedOut = false;
  },
  launch,
  step: stepSim,
  stepFrame,
  isDone: (sim: SimState): boolean => sim.done,
  result: shotResult,
  pinIsDown,
  boardOf,
} as const;

// ============================================================================
// Headless runner, aim solver, presets and tuning suite
// ============================================================================

function runShot(input: RawThrow, seed: number = 1): ShotResult {
  const sim = LanesSim.create(seed);
  LanesSim.launch(sim, input);
  const n = TUNING.sim.substeps;
  const dt = 1 / (TUNING.sim.frameHz * n);
  while (!sim.done) LanesSim.step(sim, dt);
  return LanesSim.result(sim);
}

/** Ball-only flight: lateral position where the ball reaches y (gutter → ±1). */
function ballXAt(input: RawThrow, y: number): number {
  const ball = makeBall();
  launchBall(ball, input);
  const dt = 1 / (TUNING.sim.frameHz * TUNING.sim.substeps);
  for (let i = 0; i < 20000 && ball.y < y; i++) {
    integrateBall(ball, dt);
    if (ball.phase === 'gutter') return Math.sign(ball.x);
    if (ball.phase === 'stopped') return ball.x;
  }
  return ball.x;
}

/** Bisects the launch angle so the ball's centre crosses the head-pin line at targetX (pins ignored). */
function solveAim(input: Omit<ThrowInput, 'aim'>, targetX: number): number {
  let lo: number = TUNING.limits.aim.min;
  let hi: number = TUNING.limits.aim.max;
  const y = TUNING.lane.headPinY;
  for (let i = 0; i < 40; i++) {
    const mid = (lo + hi) * 0.5;
    if (ballXAt({ ...input, aim: mid }, y) < targetX) lo = mid;
    else hi = mid;
  }
  return (lo + hi) * 0.5;
}

interface PresetSpec {
  readonly id: string;
  readonly label: string;
  readonly speed: number;
  readonly startX: number;
  readonly spin: number;
  readonly massKg: number;
  /** Solve the aim to reach this x at the head pin, or use a fixed aim. */
  readonly targetX?: number;
  readonly aim?: number;
  /** Jittered runs in the suite; mass comparisons need more to rise above pin-action noise. */
  readonly suiteRuns?: number;
}

const LB = 0.45359237;

const PRESETS: ReadonlyArray<PresetSpec> = [
  { id: 'pocket', label: 'Pocket hook', speed: 8.0, startX: 0.16, spin: 5.0, massKg: 14 * LB, targetX: 0.068 },
  { id: 'headOn', label: 'Straight head-on', speed: 8.4, startX: 0.0, spin: 0, massKg: 14 * LB, targetX: 0.0 },
  { id: 'light', label: 'Light pocket', speed: 8.0, startX: 0.16, spin: 5.0, massKg: 14 * LB, targetX: 0.105 },
  { id: 'high', label: 'High pocket', speed: 8.0, startX: 0.16, spin: 5.0, massKg: 14 * LB, targetX: 0.02 },
  { id: 'brooklyn', label: 'Brooklyn', speed: 8.0, startX: 0.16, spin: 5.0, massKg: 14 * LB, targetX: -0.068 },
  { id: 'gutter', label: 'Gutter ball', speed: 7.5, startX: 0.3, spin: 0, massKg: 12 * LB, aim: 0.03 },
  { id: 'wobble', label: 'Slow wobble', speed: 3.2, startX: 0.12, spin: 1.0, massKg: 6 * LB, targetX: 0.125 },
  { id: 'light10', label: 'Pocket 10 lb', speed: 8.0, startX: 0.16, spin: 5.0, massKg: 10 * LB, targetX: 0.068, suiteRuns: 100 },
  { id: 'heavy15', label: 'Pocket 15 lb', speed: 8.0, startX: 0.16, spin: 5.0, massKg: 15 * LB, targetX: 0.068, suiteRuns: 100 },
];

const presetCache = new Map<string, ThrowInput>();

function presetInput(id: string): ThrowInput {
  const cached = presetCache.get(id);
  if (cached) return { ...cached };
  const spec = presetSpec(id);
  const base = { speed: spec.speed, startX: spec.startX, spin: spec.spin, massKg: spec.massKg };
  const aim = spec.targetX !== undefined ? solveAim(base, spec.targetX) : (spec.aim ?? 0);
  const input: ThrowInput = { ...base, aim };
  presetCache.set(id, input);
  return { ...input };
}

function jitterInput(input: ThrowInput, rand: () => number): ThrowInput {
  const S = TUNING.suite;
  return {
    speed: input.speed + gauss(rand) * S.speedSigma,
    aim: input.aim + gauss(rand) * S.aimSigma,
    startX: input.startX + gauss(rand) * S.startXSigma,
    spin: input.spin === 0 ? 0 : input.spin + gauss(rand) * S.spinSigma,
    massKg: input.massKg,
  };
}

interface SuiteRow {
  id: string;
  label: string;
  runs: number;
  strikeRate: number;
  meanPins: number;
  splitRate: number;
  gutterRate: number;
  timeouts: number;
  topLeaves: string;
  wobbledPerShot: number;
  meanEntryBoard: number | null;
  meanEntryAngleDeg: number | null;
  meanDeflectionDeg: number | null;
  meanDeflectionM: number | null;
  nominal: { leave: string; count: number };
}

function mean(xs: Array<number | null>): number | null {
  const v = xs.filter((x): x is number => x !== null);
  return v.length ? Math.round((v.reduce((a, b) => a + b, 0) / v.length) * 1000) / 1000 : null;
}

/** Suite run counts are untrusted too: NaN falls back, everything else floors and clamps to [1, maxRuns]. */
function parseRuns(v: unknown, fallback: number): number {
  return typeof v === 'number' && !Number.isNaN(v) ? clamp(Math.floor(v), 1, TUNING.suite.maxRuns) : fallback;
}

function presetSpec(id: string): PresetSpec {
  const spec = PRESETS.find((p) => p.id === id);
  if (!spec) throw new Error('unknown preset ' + id);
  return spec;
}

/** One preset's jittered runs plus a nominal shot, steppable in slices so the view never stalls. */
interface RowJob {
  readonly spec: PresetSpec;
  readonly runs: number;
  readonly key: string;
  base: ThrowInput | null;
  rand: () => number;
  results: ShotResult[];
  shot: SimState | null;
}

const suiteCache = new Map<string, SuiteRow>();

function rowJob(spec: PresetSpec, runsOverride?: unknown): RowJob {
  const runs = parseRuns(runsOverride, spec.suiteRuns ?? TUNING.suite.runs);
  const id = spec.id;
  return {
    spec,
    runs,
    key: id + ':' + runs,
    base: null,
    rand: mulberry32(0xc0ffee ^ id.length * 131 ^ id.charCodeAt(0) * 7),
    results: [],
    shot: null,
  };
}

function finishRow(job: RowJob): SuiteRow {
  const runs = job.runs;
  const results = job.results.slice(0, runs);
  const nominal = job.results[runs];
  const leaves = new Map<string, number>();
  for (const r of results) leaves.set(r.leave, (leaves.get(r.leave) ?? 0) + 1);
  const top = [...leaves.entries()].sort((a, b) => b[1] - a[1]).slice(0, 3).map(([k, v]) => `${k}×${v}`).join(' ');
  return {
    id: job.spec.id,
    label: job.spec.label,
    runs,
    strikeRate: results.filter((r) => r.strike).length / runs,
    meanPins: mean(results.map((r) => r.count)) ?? 0,
    splitRate: results.filter((r) => r.split).length / runs,
    gutterRate: results.filter((r) => r.ball.gutterMiss).length / runs,
    timeouts: job.results.filter((r) => r.timedOut).length,
    topLeaves: top,
    wobbledPerShot: mean(results.map((r) => r.wobbled.length)) ?? 0,
    meanEntryBoard: mean(results.map((r) => r.ball.entryBoard)),
    meanEntryAngleDeg: mean(results.map((r) => r.ball.entryAngleDeg)),
    meanDeflectionDeg: mean(results.map((r) => r.ball.deflectionDeg)),
    meanDeflectionM: mean(results.map((r) => r.ball.deflectionM)),
    nominal: { leave: nominal.leave, count: nominal.count },
  };
}

/** Advances a row while hasTime() allows; returns the finished (and cached) row, or null if out of time. */
function advanceRow(job: RowJob, hasTime: () => boolean): SuiteRow | null {
  const cached = suiteCache.get(job.key);
  if (cached) return cached;
  const dt = 1 / (TUNING.sim.frameHz * TUNING.sim.substeps);
  while (hasTime()) {
    if (!job.base) {
      job.base = presetInput(job.spec.id);
      continue;
    }
    if (!job.shot) {
      const i = job.results.length;
      job.shot = createSim(i < job.runs ? i + 1 : 1);
      launch(job.shot, i < job.runs ? jitterInput(job.base, job.rand) : job.base);
    }
    const shot = job.shot;
    for (let k = 0; k < TUNING.suite.sliceSteps && !shot.done; k++) stepSim(shot, dt);
    if (!shot.done) continue;
    job.results.push(shotResult(shot));
    job.shot = null;
    if (job.results.length > job.runs) {
      const row = finishRow(job);
      Object.freeze(row.nominal);
      suiteCache.set(job.key, Object.freeze(row));
      return row;
    }
  }
  return null;
}

const always = (): boolean => true;

function suiteRow(id: string, runsOverride?: unknown): SuiteRow {
  return advanceRow(rowJob(presetSpec(id), runsOverride), always) as SuiteRow;
}

/** Every preset's row, computed slice by slice; rows already in the cache are reused. */
interface SuiteJob {
  readonly runsOverride: unknown;
  rows: SuiteRow[];
  current: RowJob | null;
  shotsTotal: number;
  done: boolean;
}

function suiteJob(runsOverride?: unknown): SuiteJob {
  const shotsTotal = PRESETS.reduce((n, p) => n + rowJob(p, runsOverride).runs + 1, 0);
  return { runsOverride, rows: [], current: null, shotsTotal, done: false };
}

function suiteShotsDone(job: SuiteJob): number {
  return job.rows.reduce((n, r) => n + r.runs + 1, 0) + (job.current ? job.current.results.length : 0);
}

function advanceSuite(job: SuiteJob, hasTime: () => boolean): boolean {
  while (!job.done && hasTime()) {
    if (!job.current) job.current = rowJob(PRESETS[job.rows.length], job.runsOverride);
    const row = advanceRow(job.current, hasTime);
    if (!row) break;
    job.rows.push(row);
    job.current = null;
    job.done = job.rows.length === PRESETS.length;
  }
  return job.done;
}

/** Synchronous suite for headless use. */
function suite(runsOverride?: unknown): SuiteRow[] {
  const job = suiteJob(runsOverride);
  advanceSuite(job, always);
  return job.rows;
}

// ============================================================================
// Debug view (host): top-down lane overview, zoomed pin deck, readouts, input
// ============================================================================

const VIEW = {
  w: 1280,
  h: 720,
  overview: { x: 40, y: 58, w: 1200, laneFrom: -0.3, laneTo: 19.5, lateralScale: 100 },
  deck: { x: 40, y: 236, w: 480, h: 464, xMin: -0.8, yTop: 19.3, scale: 300 },
  panel: { x: 560, y: 236 },
  // Wall-clock slice per frame for the on-screen tuning suite.
  suiteBudgetMs: 6,
  demoLeadIn: 0.5,
  demoHold: 2.2,
  repeatDelay: 0.32,
  repeatRate: 0.06,
} as const;

const COLORS = {
  bg: '#0d1117',
  panel: '#151b24',
  ink: '#e8edf4',
  dim: '#8b97a8',
  accent: '#7cf0c8',
  lane: '#7a5f3f',
  laneDeck: '#86694a',
  gutter: '#1c222b',
  pit: '#05070a',
  oil: 'rgba(90,170,255,0.22)',
  oilCore: 'rgba(90,170,255,0.18)',
  foul: '#ff6b6b',
  kickback: '#c7ccd6',
  ball: '#5aa9ff',
  pinStanding: '#f5f2ea',
  pinWobble: '#ffc14d',
  pinFalling: '#ff8a6b',
  pinFallen: '#d0574a',
  pinGutter: '#6e4a44',
  phase: ['#8b97a8', '#5aa9ff', '#ffb347', '#7cf0c8', '#ff6b6b', '#333', '#333'],
} as const;

const SANS = 'Helvetica Neue, sans-serif';
const MONO = 'Menlo, monospace';
const font = (px: number, bold: boolean = false, mono: boolean = false): string =>
  (bold ? 'bold ' : '') + px + 'px ' + (mono ? MONO : SANS);

type ParamKey = 'speed' | 'aim' | 'startX' | 'spin' | 'massKg';

interface ParamRow {
  readonly key: ParamKey;
  readonly label: string;
  readonly step: number;
  readonly min: number;
  readonly max: number;
}

const PARAM_ROWS: ReadonlyArray<ParamRow> = [
  { key: 'speed', label: 'Speed', step: 0.1, ...TUNING.limits.speed },
  { key: 'aim', label: 'Aim', step: 0.0005, ...TUNING.limits.aim },
  { key: 'startX', label: 'Start', step: TUNING.lane.boardWidth, ...TUNING.limits.startX },
  { key: 'spin', label: 'Spin', step: 0.25, ...TUNING.limits.spin },
  { key: 'massKg', label: 'Mass', step: LB, ...TUNING.limits.massKg },
];

type ViewMode = 'demo' | 'manual';

interface ViewState {
  sim: SimState;
  mode: ViewMode;
  presetIndex: number;
  params: ThrowInput;
  predictedBoard: number;
  selected: number;
  timer: number;
  launched: boolean;
  shots: number;
  last: ShotResult | null;
  lastResultLabel: string;
  lastLabel: string;
  /** The tuning suite table, when open; it fills in over several frames. */
  suite: SuiteJob | null;
}

const view: ViewState = {
  sim: LanesSim.create(1),
  mode: 'demo',
  presetIndex: 0,
  params: presetInput(PRESETS[0].id),
  predictedBoard: 0,
  selected: 0,
  timer: 0,
  launched: false,
  shots: 0,
  last: null,
  lastResultLabel: '',
  lastLabel: PRESETS[0].label,
  suite: null,
};

function refreshPrediction(): void {
  const x = ballXAt(view.params, TUNING.lane.headPinY);
  view.predictedBoard = Math.abs(x) >= 1 ? NaN : boardOf(x);
}

function rerack(seed?: number): void {
  view.shots++;
  view.sim = LanesSim.create(seed ?? view.shots);
  view.launched = false;
  view.timer = 0;
}

function fire(input: ThrowInput, label: string, seed?: number): void {
  rerack(seed);
  LanesSim.launch(view.sim, input);
  view.launched = true;
  view.lastLabel = label;
}

function loadPreset(index: number): void {
  view.presetIndex = ((index % PRESETS.length) + PRESETS.length) % PRESETS.length;
  const spec = PRESETS[view.presetIndex];
  view.params = presetInput(spec.id);
  view.lastLabel = spec.label;
  refreshPrediction();
}

/** Fires a preset in the live view on a fixed rack seed (deterministic harness frames). */
function playPreset(id: string, seed: number = 1): void {
  const index = PRESETS.findIndex((p) => p.id === id);
  if (index < 0) throw new Error('unknown preset ' + id);
  setMode('manual');
  view.suite = null;
  loadPreset(index);
  fire(view.params, PRESETS[index].label, seed);
}

function setMode(mode: ViewMode): void {
  view.mode = mode;
  view.timer = 0;
}

function adjustParam(dir: 1 | -1): void {
  const row = PARAM_ROWS[view.selected];
  view.params[row.key] = clamp(view.params[row.key] + dir * row.step, row.min, row.max);
  view.lastLabel = 'Custom';
  refreshPrediction();
}

function updateDemo(dt: number): void {
  if (view.mode !== 'demo') return;
  view.timer += dt;
  if (!view.launched) {
    if (view.timer >= VIEW.demoLeadIn) fire(view.params, PRESETS[view.presetIndex].label);
    return;
  }
  if (view.sim.done && view.timer >= VIEW.demoHold) {
    loadPreset(view.presetIndex + 1);
    rerack();
  }
}

// performance.now() is the host's frame clock (frozen within a harness frame); Date.now() is real elapsed time.
function advanceSuiteView(): void {
  const job = view.suite;
  if (!job || job.done) return;
  const deadline = Date.now() + VIEW.suiteBudgetMs;
  advanceSuite(job, () => Date.now() < deadline);
}

function frameUpdate(dt: number): void {
  const wasDone = view.sim.done;
  if (view.launched) LanesSim.stepFrame(view.sim);
  if (view.launched && view.sim.done && !wasDone) {
    view.last = LanesSim.result(view.sim);
    view.lastResultLabel = view.lastLabel;
    view.timer = 0;
  }
  updateDemo(dt);
}

// ---------------------------------------------------------------- input

type Action = 'up' | 'down' | 'left' | 'right' | 'throw' | 'preset' | 'demo' | 'rerack' | 'suite';

function handleAction(action: Action): void {
  if (action === 'demo') {
    setMode(view.mode === 'demo' ? 'manual' : 'demo');
    return;
  }
  if (view.mode === 'demo') setMode('manual');
  switch (action) {
    case 'up':
      view.selected = (view.selected + PARAM_ROWS.length - 1) % PARAM_ROWS.length;
      break;
    case 'down':
      view.selected = (view.selected + 1) % PARAM_ROWS.length;
      break;
    case 'left':
      adjustParam(-1);
      break;
    case 'right':
      adjustParam(1);
      break;
    case 'throw':
      view.suite = null;
      fire(view.params, view.lastLabel);
      break;
    case 'preset':
      loadPreset(view.presetIndex + 1);
      rerack();
      break;
    case 'rerack':
      rerack();
      break;
    case 'suite':
      view.suite = view.suite ? null : suiteJob();
      break;
  }
}

const KEY_ACTIONS: Readonly<Record<string, Action>> = {
  ArrowUp: 'up',
  ArrowDown: 'down',
  ArrowLeft: 'left',
  ArrowRight: 'right',
  Enter: 'throw',
  Space: 'throw',
  KeyP: 'preset',
  KeyD: 'demo',
  KeyR: 'rerack',
  Escape: 'rerack',
  KeyS: 'suite',
};

window.addEventListener('keydown', (e: KeyboardEvent) => {
  const action = KEY_ACTIONS[e.code];
  if (action) handleAction(action);
});

// Standard-mapping button index → action. Left/right auto-repeat while held.
const PAD_ACTIONS: ReadonlyArray<readonly [number, Action]> = [
  [12, 'up'], [13, 'down'], [14, 'left'], [15, 'right'],
  [0, 'throw'], [2, 'preset'], [3, 'demo'], [1, 'rerack'], [4, 'suite'],
];
const padHeld = new Map<string, number>();

function pollPads(dt: number): void {
  const pads = navigator.getGamepads();
  for (const gp of pads) {
    if (!gp || !gp.connected || gp.id === 'Mac Keyboard') continue;
    for (const [btn, action] of PAD_ACTIONS) {
      const key = gp.index + ':' + btn;
      const down = Boolean(gp.buttons[btn]?.pressed);
      const held = padHeld.get(key);
      if (!down) {
        padHeld.delete(key);
        continue;
      }
      if (held === undefined) {
        padHeld.set(key, 0);
        handleAction(action);
      } else if (action === 'left' || action === 'right') {
        const t = held + dt;
        padHeld.set(key, t);
        if (t > VIEW.repeatDelay && Math.floor((t - VIEW.repeatDelay) / VIEW.repeatRate) !== Math.floor((held - VIEW.repeatDelay) / VIEW.repeatRate)) {
          handleAction(action);
        }
      }
    }
  }
}

// ---------------------------------------------------------------- drawing

const ctx = CouchKit.canvas.getContext('2d')!;

const ovX = (laneY: number): number =>
  VIEW.overview.x + ((laneY - VIEW.overview.laneFrom) / (VIEW.overview.laneTo - VIEW.overview.laneFrom)) * VIEW.overview.w;
const ovMid = VIEW.overview.y + (TUNING.lane.halfWidth + TUNING.lane.gutterWidth) * VIEW.overview.lateralScale;
const ovY = (laneX: number): number => ovMid + laneX * VIEW.overview.lateralScale;
const dkX = (laneX: number): number => VIEW.deck.x + (laneX - VIEW.deck.xMin) * VIEW.deck.scale;
const dkY = (laneY: number): number => VIEW.deck.y + (VIEW.deck.yTop - laneY) * VIEW.deck.scale;

function drawOverview(sim: SimState): void {
  const L = TUNING.lane;
  const O = VIEW.overview;
  const outer = L.halfWidth + L.gutterWidth;
  const top = ovY(-outer);
  const h = outer * 2 * O.lateralScale;
  ctx.fillStyle = COLORS.gutter;
  ctx.fillRect(O.x, top, O.w, h);
  ctx.fillStyle = COLORS.lane;
  ctx.fillRect(ovX(0), ovY(-L.halfWidth), ovX(L.pitY) - ovX(0), L.halfWidth * 2 * O.lateralScale);
  ctx.fillStyle = COLORS.pit;
  ctx.fillRect(ovX(L.pitY), top, O.x + O.w - ovX(L.pitY), h);
  // Oil: full-width film plus the heavier centre band, with a soft ramp at the end.
  const oilEnd = ovX(TUNING.oil.length);
  const rampW = (TUNING.oil.ramp * 0.5 * O.w) / (O.laneTo - O.laneFrom);
  ctx.fillStyle = COLORS.oil;
  ctx.fillRect(ovX(0), ovY(-L.halfWidth), oilEnd - ovX(0) - rampW, L.halfWidth * 2 * O.lateralScale);
  ctx.fillRect(oilEnd - rampW, ovY(-L.halfWidth), rampW * 2, L.halfWidth * 2 * O.lateralScale);
  ctx.fillStyle = COLORS.oilCore;
  ctx.fillRect(ovX(0), ovY(-TUNING.oil.centreHalfWidth), oilEnd - ovX(0) - rampW, TUNING.oil.centreHalfWidth * 2 * O.lateralScale);
  ctx.fillStyle = COLORS.foul;
  ctx.fillRect(ovX(0) - 1, top, 2, h);
  // Arrows every five boards.
  ctx.fillStyle = 'rgba(255,255,255,0.55)';
  for (let bd = 5; bd <= 35; bd += 5) ctx.fillRect(ovX(L.arrowsY) - 3, ovY((20 - bd) * L.boardWidth) - 1, 6, 2);
  ctx.fillStyle = COLORS.dim;
  ctx.font = font(12);
  ctx.textAlign = 'left';
  ctx.fillText('FOUL', ovX(0) + 4, top - 6);
  ctx.fillText('OIL ' + TUNING.oil.length.toFixed(1) + ' m', oilEnd - 60, top - 6);
  ctx.fillText('PINS', ovX(L.headPinY) - 14, top - 6);
  ctx.textAlign = 'right';
  ctx.fillText('top-down · lateral ×' + ((O.lateralScale * (O.laneTo - O.laneFrom)) / O.w).toFixed(2), O.x + O.w, top + h + 16);
  drawTrail(sim, ovX, ovY, true, 2);
  for (const p of sim.pins) {
    if (p.inPit) continue;
    ctx.fillStyle = pinColor(p);
    ctx.fillRect(ovX(p.y) - 2, ovY(p.x) - 2, 4, 4);
  }
  const b = sim.ball;
  if (b.phase !== 'ready' && b.phase !== 'pit') {
    ctx.fillStyle = COLORS.ball;
    ctx.beginPath();
    ctx.arc(ovX(b.y), ovY(b.x), 6, 0, Math.PI * 2);
    ctx.fill();
  }
}

function drawTrail(
  sim: SimState,
  mx: (a: number) => number,
  my: (a: number) => number,
  swap: boolean,
  width: number,
): void {
  const tr = sim.trail;
  if (tr.length < 6) return;
  ctx.lineWidth = width;
  for (let code = 1; code <= 4; code++) {
    ctx.strokeStyle = COLORS.phase[code];
    ctx.beginPath();
    let pen = false;
    for (let i = 3; i < tr.length; i += 3) {
      if (tr[i + 2] !== code) {
        pen = false;
        continue;
      }
      const ax = swap ? mx(tr[i - 2]) : mx(tr[i - 3]);
      const ay = swap ? my(tr[i - 3]) : my(tr[i - 2]);
      const bx = swap ? mx(tr[i + 1]) : mx(tr[i]);
      const by = swap ? my(tr[i]) : my(tr[i + 1]);
      if (!pen) ctx.moveTo(ax, ay);
      ctx.lineTo(bx, by);
      pen = true;
    }
    ctx.stroke();
  }
}

function pinColor(p: Pin): string {
  if (p.inGutter) return COLORS.pinGutter;
  if (p.state === 'fallen') return p.fallAngle < Math.PI / 2 ? COLORS.pinFalling : COLORS.pinFallen;
  return p.state === 'wobbling' ? COLORS.pinWobble : COLORS.pinStanding;
}

function drawDeck(sim: SimState): void {
  const L = TUNING.lane;
  const D = VIEW.deck;
  const yBottom = D.yTop - D.h / D.scale;
  ctx.save();
  ctx.beginPath();
  ctx.rect(D.x, D.y, D.w, D.h);
  ctx.clip();
  ctx.fillStyle = COLORS.gutter;
  ctx.fillRect(D.x, D.y, D.w, D.h);
  ctx.fillStyle = COLORS.laneDeck;
  ctx.fillRect(dkX(-L.halfWidth), dkY(L.pitY), L.halfWidth * 2 * D.scale, (L.pitY - yBottom) * D.scale);
  ctx.fillStyle = COLORS.pit;
  ctx.fillRect(D.x, D.y, D.w, dkY(L.pitY) - D.y);
  ctx.fillStyle = COLORS.kickback;
  const wall = L.halfWidth + L.gutterWidth;
  ctx.fillRect(dkX(-wall) - 6, dkY(L.pitY), 6, (L.pitY - L.kickbackStartY) * D.scale);
  ctx.fillRect(dkX(wall), dkY(L.pitY), 6, (L.pitY - L.kickbackStartY) * D.scale);
  ctx.strokeStyle = 'rgba(0,0,0,0.35)';
  ctx.lineWidth = 1;
  for (const p of sim.pins) {
    ctx.beginPath();
    ctx.arc(dkX(p.spotX), dkY(p.spotY), 7, 0, Math.PI * 2);
    ctx.stroke();
  }
  drawTrail(sim, dkX, dkY, false, 3);
  for (const p of sim.pins) if (!p.inPit) drawPin(p);
  const b = sim.ball;
  if (b.phase !== 'ready' && b.phase !== 'pit' && b.y > yBottom - 0.2) {
    ctx.fillStyle = COLORS.ball;
    ctx.beginPath();
    ctx.arc(dkX(b.x), dkY(b.y), b.radius * D.scale, 0, Math.PI * 2);
    ctx.fill();
    ctx.strokeStyle = '#d8ecff';
    ctx.lineWidth = 2;
    ctx.beginPath();
    ctx.moveTo(dkX(b.x), dkY(b.y));
    ctx.lineTo(dkX(b.x + b.vx * 0.04), dkY(b.y + b.vy * 0.04));
    ctx.stroke();
  }
  ctx.restore();
}

function drawPin(p: Pin): void {
  const D = VIEW.deck;
  const color = pinColor(p);
  if (p.state === 'fallen') {
    const hx = p.axisX * p.halfLen;
    const hy = p.axisY * p.halfLen;
    ctx.strokeStyle = color;
    ctx.lineCap = 'round';
    ctx.lineWidth = p.radius * 2 * D.scale;
    ctx.beginPath();
    ctx.moveTo(dkX(p.x - hx), dkY(p.y - hy));
    ctx.lineTo(dkX(p.x + hx) + 0.01, dkY(p.y + hy));
    ctx.stroke();
    ctx.lineCap = 'butt';
    return;
  }
  const cx = dkX(p.x);
  const cy = dkY(p.y);
  ctx.fillStyle = color;
  ctx.beginPath();
  ctx.arc(cx, cy, p.radius * D.scale, 0, Math.PI * 2);
  ctx.fill();
  if (p.state === 'wobbling') {
    // Show where the pin's head leans: tilt × pin height, exaggerated ×3.
    ctx.fillStyle = '#fff3d1';
    ctx.beginPath();
    ctx.arc(cx + p.tiltX * 0.38 * 3 * D.scale, cy - p.tiltY * 0.38 * 3 * D.scale, 6, 0, Math.PI * 2);
    ctx.fill();
  }
  ctx.fillStyle = '#20242c';
  ctx.font = font(13, true);
  ctx.textAlign = 'center';
  ctx.fillText(String(p.num), cx, cy + 5);
}

const fmt = (v: number | null, d: number = 2): string => (v === null || Number.isNaN(v) ? '—' : v.toFixed(d));
const signed = (v: number, d: number = 2): string => (v >= 0 ? '+' : '') + v.toFixed(d);

function drawParams(x: number, y: number): void {
  const p = view.params;
  const values: Record<ParamKey, string> = {
    speed: p.speed.toFixed(1) + ' m/s  (' + (p.speed * 2.23694).toFixed(1) + ' mph)',
    aim: signed((p.aim * 180) / Math.PI, 2) + '°  → board ' + fmt(view.predictedBoard, 1),
    startX: 'board ' + boardOf(p.startX).toFixed(0) + '  (' + signed(p.startX, 3) + ' m)',
    spin: signed(p.spin, 2) + ' rps  (' + Math.round(p.spin * 60) + ' rpm)',
    massKg: (p.massKg / LB).toFixed(0) + ' lb  (' + p.massKg.toFixed(2) + ' kg)',
  };
  ctx.fillStyle = COLORS.dim;
  ctx.font = font(13, true);
  ctx.textAlign = 'left';
  ctx.fillText('THROW · ' + view.lastLabel.toUpperCase(), x, y);
  PARAM_ROWS.forEach((row, i) => {
    const ry = y + 26 + i * 26;
    if (view.mode === 'manual' && i === view.selected) {
      ctx.fillStyle = 'rgba(124,240,200,0.14)';
      ctx.fillRect(x - 8, ry - 18, 330, 24);
    }
    ctx.fillStyle = COLORS.dim;
    ctx.font = font(15);
    ctx.fillText(row.label, x, ry);
    ctx.fillStyle = COLORS.ink;
    ctx.font = font(15, false, true);
    ctx.fillText(values[row.key], x + 64, ry);
  });
}

function drawLive(sim: SimState, x: number, y: number): void {
  const b = sim.ball;
  const slip = Math.hypot(b.vx - b.radius * b.wy, b.vy + b.radius * b.wx);
  const down = sim.pins.filter(pinIsDown).length;
  const lines = [
    'phase   ' + (view.launched ? b.phase : 'ready'),
    'speed   ' + Math.hypot(b.vx, b.vy).toFixed(2) + ' m/s   slip ' + slip.toFixed(2),
    'pos     ' + b.y.toFixed(2) + ' m   board ' + boardOf(b.x).toFixed(1),
    'time    ' + sim.t.toFixed(2) + ' s   pins down ' + down,
  ];
  ctx.fillStyle = COLORS.dim;
  ctx.font = font(13, true);
  ctx.textAlign = 'left';
  ctx.fillText('LIVE', x, y);
  ctx.fillStyle = COLORS.ink;
  ctx.font = font(14, false, true);
  lines.forEach((line, i) => ctx.fillText(line, x, y + 24 + i * 22));
}

function drawResult(x: number, y: number): void {
  ctx.fillStyle = COLORS.dim;
  ctx.font = font(13, true);
  ctx.textAlign = 'left';
  ctx.fillText('LAST RESULT' + (view.last ? ' · ' + view.lastResultLabel.toUpperCase() : ''), x, y);
  const r = view.last;
  if (!r) {
    ctx.fillStyle = COLORS.dim;
    ctx.font = font(14);
    ctx.fillText('No shot yet.', x, y + 26);
    return;
  }
  const standing = new Set(r.pinsStanding);
  const s = 26;
  PIN_SPOTS.forEach(([px, py], i) => {
    const cx = x + 60 + (px / TUNING.lane.pinSpacing) * s;
    const cy = y + 100 - ((py - TUNING.lane.headPinY) / TUNING.lane.pinSpacing) * s;
    ctx.fillStyle = standing.has(i + 1) ? COLORS.pinStanding : '#2c3440';
    ctx.beginPath();
    ctx.arc(cx, cy, 9, 0, Math.PI * 2);
    ctx.fill();
  });
  ctx.fillStyle = r.strike ? COLORS.accent : COLORS.ink;
  ctx.font = font(22, true);
  ctx.fillText(r.strike ? 'STRIKE' : r.count + ' down' + (r.split ? ' · split' : ''), x + 140, y + 44);
  ctx.font = font(13, false, true);
  ctx.fillStyle = COLORS.ink;
  const bs = r.ball;
  const lines = [
    'leave  ' + r.leave,
    'entry  bd ' + fmt(bs.entryBoard, 1) + '  ' + fmt(bs.entryAngleDeg, 1) + '°',
    'hook   ' + fmt(bs.hookStartY, 1) + ' m  roll ' + fmt(bs.rollStartY, 1) + ' m',
    'defl   ' + fmt(bs.deflectionDeg, 1) + '°  ' + fmt(bs.deflectionM, 3) + ' m',
  ];
  lines.forEach((line, i) => ctx.fillText(line, x + 140, y + 70 + i * 20));
}

function drawSuite(job: SuiteJob, x: number, y: number): void {
  const rows = job.rows;
  ctx.fillStyle = COLORS.panel;
  ctx.fillRect(x - 12, y - 24, 692, 470);
  ctx.fillStyle = COLORS.accent;
  ctx.font = font(15, true);
  ctx.textAlign = 'left';
  ctx.fillText('TUNING SUITE · jittered runs per preset (≈1 board SD)', x, y);
  const cols = [0, 150, 200, 262, 320, 380, 450];
  const head = ['preset', 'runs', 'strike', 'pins', 'split', 'defl m', 'top leaves'];
  ctx.fillStyle = COLORS.dim;
  ctx.font = font(13, true);
  head.forEach((h, i) => ctx.fillText(h, x + cols[i], y + 30));
  ctx.font = font(13, false, true);
  rows.forEach((r, ri) => {
    const ry = y + 56 + ri * 24;
    const cells = [
      r.label,
      String(r.runs),
      Math.round(r.strikeRate * 100) + '%',
      r.meanPins.toFixed(1),
      Math.round(r.splitRate * 100) + '%',
      fmt(r.meanDeflectionM, 3),
      r.topLeaves.slice(0, 26),
    ];
    ctx.fillStyle = COLORS.ink;
    cells.forEach((c, i) => ctx.fillText(c, x + cols[i], ry));
  });
  const doneShots = suiteShotsDone(job);
  const timeouts = rows.reduce((n, r) => n + r.timeouts, 0);
  const py = y + 56 + PRESETS.length * 24;
  ctx.fillStyle = COLORS.dim;
  ctx.font = font(13);
  ctx.fillText(
    (job.done ? 'done · ' : 'running · ') + doneShots + ' / ' + job.shotsTotal + ' shots · ' + timeouts + ' timed out',
    x,
    py,
  );
  ctx.fillStyle = '#2c3440';
  ctx.fillRect(x, py + 10, 660, 6);
  ctx.fillStyle = COLORS.accent;
  ctx.fillRect(x, py + 10, (660 * doneShots) / Math.max(1, job.shotsTotal), 6);
}

function draw(): void {
  const sim = view.sim;
  ctx.fillStyle = COLORS.bg;
  ctx.fillRect(0, 0, VIEW.w, VIEW.h);
  ctx.fillStyle = COLORS.ink;
  ctx.font = font(20, true);
  ctx.textAlign = 'left';
  ctx.fillText('CouchLanes · physics lab', 40, 32);
  ctx.textAlign = 'right';
  ctx.font = font(14, true);
  ctx.fillStyle = view.mode === 'demo' ? COLORS.accent : COLORS.pinWobble;
  ctx.fillText(view.mode === 'demo' ? 'AUTO DEMO · Y / D to take over' : 'MANUAL', 1240, 32);
  drawOverview(sim);
  drawDeck(sim);
  const P = VIEW.panel;
  if (view.suite) {
    drawSuite(view.suite, P.x + 12, P.y + 20);
    return;
  }
  drawParams(P.x + 4, P.y + 16);
  drawLive(sim, P.x + 4, P.y + 196);
  drawResult(P.x + 360, P.y + 16);
  ctx.fillStyle = COLORS.dim;
  ctx.font = font(13);
  ctx.textAlign = 'left';
  ctx.fillText('↑↓ select · ←→ adjust · A/Enter throw · X/P preset · Y/D demo · B/R rerack · LB/S suite', P.x + 4, 690);
  ctx.fillText('trail: skid', P.x + 364, P.y + 216);
  ctx.fillStyle = COLORS.phase[2];
  ctx.fillText('hook', P.x + 436, P.y + 216);
  ctx.fillStyle = COLORS.phase[3];
  ctx.fillText('roll', P.x + 474, P.y + 216);
  ctx.fillStyle = COLORS.phase[1];
  ctx.fillRect(P.x + 352, P.y + 208, 8, 8);
}

// ---------------------------------------------------------------- frame loop

let lastMs = 0;
let frameAcc = 0;

/** Fixed-step sim at frameHz whatever the display rate, with bounded catch-up after a hitch. */
function tick(nowMs: number): void {
  const step = 1 / TUNING.sim.frameHz;
  const dt = lastMs ? clamp((nowMs - lastMs) / 1000, 0, 0.1) : step;
  lastMs = nowMs;
  pollPads(dt);
  frameAcc += dt;
  let n = 0;
  // The tolerance absorbs float drift so a 60 Hz host steps exactly once per frame.
  while (frameAcc >= step * 0.999 && n < TUNING.sim.maxCatchUpFrames) {
    frameUpdate(step);
    frameAcc -= step;
    n++;
  }
  if (frameAcc >= step) frameAcc %= step;
  advanceSuiteView();
  draw();
  requestAnimationFrame(tick);
}

refreshPrediction();
requestAnimationFrame(tick);

// ============================================================================
// Debug / test hook
// ============================================================================

const lanesDebug = {
  sim: LanesSim,
  tuning: TUNING,
  presets: PRESETS,
  preset: presetInput,
  runShot,
  parseThrow,
  parseRuns,
  solveAim,
  suite,
  suiteRow,
  view: {
    state: view,
    play: playPreset,
    demo(on: boolean): void {
      setMode(on ? 'demo' : 'manual');
    },
    clearSuiteCache(): void {
      suiteCache.clear();
    },
    showSuite(runs?: number): void {
      view.suite = suiteJob(runs);
    },
  },
};
(globalThis as unknown as { __lanes: typeof lanesDebug }).__lanes = lanesDebug;
