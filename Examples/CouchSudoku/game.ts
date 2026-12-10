/// <reference path="../../Sources/CouchKit/Resources/couchkit.d.ts" />
export {};

// CouchSudoku: a calm, shared Sudoku for Apple TV. Solo on the remote, or up to four phones on one board.

// ---------------------------------------------------------------------------
// Domain types
// ---------------------------------------------------------------------------
type Difficulty = (typeof DIFFICULTIES)[number];
type OnOff = (typeof ON_OFF)[number];
type LogicLevel = 'naked' | 'singles';
type FontWeight = keyof typeof WEIGHT;
type GameMode = 'lobby' | 'play';
type InputKind = 'keys' | 'pad' | 'remote' | 'phone';
type Direction = 'up' | 'down' | 'left' | 'right';
type LobbyAction = Direction | 'select' | 'back';
type LobbySettingKey = 'puzzle' | 'diff' | 'check' | 'autoClean';
type PauseActionId = 'resume' | 'hint' | 'undo' | 'redo' | 'new' | 'restart' | 'lobby';
type DigitAction = 'd1' | 'd2' | 'd3' | 'd4' | 'd5' | 'd6' | 'd7' | 'd8' | 'd9';
type NoteDigitAction = 'n1' | 'n2' | 'n3' | 'n4' | 'n5' | 'n6' | 'n7' | 'n8' | 'n9';
type GameAction =
  | Direction
  | 'prevDigit'
  | 'nextDigit'
  | 'a'
  | 'b'
  | 'notes'
  | 'erase'
  | 'hint'
  | 'undo'
  | 'redo'
  | 'menu'
  | 'again'
  | 'lobby'
  | DigitAction
  | NoteDigitAction;

type ChimeKind =
  | 'tick'
  | 'menu'
  | 'place'
  | 'pencil'
  | 'erase'
  | 'thud'
  | 'nope'
  | 'notes'
  | 'undo'
  | 'redo'
  | 'hint'
  | 'join'
  | 'start'
  | 'sparkle'
  | 'victory';

type RGB = [number, number, number];
type LegendEntry = readonly [key: string, label: string];

interface DifficultyRules {
  readonly clues: number;
  readonly logic: LogicLevel | null;
  readonly avoid: LogicLevel | null;
  readonly singlesPass: boolean;
  readonly attempts: number;
}

interface PauseItem {
  readonly id: PauseActionId;
  readonly label: string;
}

interface SolveResult {
  count: number;
  grid: number[] | null;
}

interface HiddenSingleResult {
  i: number;
  d: number;
  unit: number;
}

interface GeneratedPuzzle {
  diff: Difficulty;
  solution: number[];
  puzzle: number[];
  clues: number;
}

interface CarvingJob {
  diff: Difficulty;
  rules: DifficultyRules;
  attempt: number;
  stage: 0 | 1 | 2;
  sol: number[] | null;
  puz: number[] | null;
  order: number[] | null;
  k: number;
  clues: number;
  result: GeneratedPuzzle | null;
}

interface SavedGame {
  v?: number;
  diff: Difficulty;
  sol: number[];
  giv: unknown[];
  vals: number[];
  notes: number[];
  mistakes: number;
  hints: number;
  elapsed: number;
}

type BestTimes = Partial<Record<Difficulty, number>>;

interface Prefs {
  diff: Difficulty;
  check: OnOff;
  autoClean: OnOff;
}

interface CellEdit {
  i: number;
  v: number;
  n: number;
}

interface UndoEntry {
  i: number;
  pv: number;
  pn: number;
  v: number;
  n: number;
}

interface BloomFx {
  kind: 'bloom';
  i: number;
  color: string;
  t: number;
  dur: number;
}

interface SweepFx {
  kind: 'sweep';
  cells: number[];
  from: number;
  t: number;
  dur: number;
}

type BoardFx = BloomFx | SweepFx;

interface HintFx {
  i: number;
  cells: number[] | null;
  t: number;
  dur: number;
}

interface HintStep {
  i: number;
  d: number;
  unit: number;
  title: string;
  body: string;
}

interface BoardMessage {
  title: string;
  body: string;
}

interface DigitPicker {
  sel: number;
}

interface PlayerIdentity {
  order: number;
  color: string;
  name: string;
}

interface Player {
  pad: number;
  remote: boolean;
  name: string;
  color: string;
  seat: number;
  tint: string;
  band: string;
  r: number;
  c: number;
  dx: number;
  dy: number;
  notes: boolean;
  picker: DigitPicker | null;
  last: number;
  scan: boolean;
  placed: number;
  away: boolean;
  phoneSig: string;
}

interface GameState {
  mode: GameMode;
  diff: Difficulty;
  check: boolean;
  autoClean: boolean;
  sol: number[];
  giv: boolean[];
  vals: number[];
  notes: number[];
  undo: UndoEntry[][];
  redo: UndoEntry[][];
  ver: number;
  counts: number[];
  mistakes: number;
  hints: number;
  elapsed: number;
  composing: boolean;
  solved: boolean;
  victoryT: number;
  rippleFrom: number;
  newBest: boolean;
  prevBest: number;
  paused: boolean;
  pauseSel: number;
  msg: BoardMessage | null;
  msgId: number;
  msgFlash: number;
  fx: BoardFx[];
  hintFx: HintFx | null;
  lastInput: InputKind;
  saveDirty: boolean;
  saveT: number;
}

interface ScheduledSfx {
  at: number;
  fn: () => void;
}

interface OffscreenLayer {
  c: HTMLCanvasElement;
  g: CanvasRenderingContext2D;
}

interface PadRepeatState {
  dir: Direction | null;
  stick: boolean;
  t: number;
}

interface PadDirResult {
  dir: Direction;
  stick: boolean;
}

// ---------------------------------------------------------------------------
// Canvas setup
// ---------------------------------------------------------------------------
const W = 1280;
const H = 720;
const canvas = CouchKit.canvas;
canvas.width = W;
canvas.height = H;
const maybeCtx = canvas.getContext('2d');
if (!maybeCtx) throw new Error('CouchSudoku: 2D canvas context unavailable');
const ctx: CanvasRenderingContext2D = maybeCtx;

// ---------------------------------------------------------------------------
// Data: difficulty rules, palette, type, layout, sound
// ---------------------------------------------------------------------------
const DIFFICULTIES = ['Easy', 'Medium', 'Hard', 'Expert'] as const;
// clues: carve target. logic: puzzle must stay solvable with that technique set.
// avoid: retry (bounded) when the finished puzzle is solvable with that easier set.
const DIFF_RULES: Record<Difficulty, DifficultyRules> = {
  Easy: { clues: 38, logic: 'naked', avoid: null, singlesPass: false, attempts: 1 },
  Medium: { clues: 31, logic: 'singles', avoid: 'naked', singlesPass: false, attempts: 2 },
  Hard: { clues: 25, logic: null, avoid: 'singles', singlesPass: false, attempts: 2 },
  Expert: { clues: 22, logic: null, avoid: 'singles', singlesPass: true, attempts: 3 },
};
const ON_OFF = ['On', 'Off'] as const;
const KEYS = { save: 'couchsudoku_game_v2', best: 'couchsudoku_best_v2', prefs: 'couchsudoku_prefs_v2' } as const;

function isDifficulty(v: unknown): v is Difficulty {
  return typeof v === 'string' && (DIFFICULTIES as readonly string[]).includes(v);
}
function isOnOff(v: unknown): v is OnOff {
  return typeof v === 'string' && (ON_OFF as readonly string[]).includes(v);
}

const C = {
  paperA: '#f5efe4', paperB: '#ebe2d2', card: '#fbf8f2', cardEdge: 'rgba(74,58,40,0.13)',
  board: '#fffdf9', ink: '#1f2a33', inkSoft: '#46515b', dim: '#857e72', faint: '#bdb4a6',
  entry: '#2b5c8e', note: '#76818b', wrong: '#bf422d', accent: '#c1622f', sage: '#4f8462',
  band: 'rgba(198,146,76,0.13)', same: 'rgba(43,92,142,0.15)', wrongFill: 'rgba(191,66,45,0.13)',
  hair: 'rgba(31,42,51,0.17)', box: '#27323b', rule: 'rgba(74,58,40,0.16)',
} as const;
const HOST_COLOR = '#c1622f';
const SEAT_FALLBACK = ['#f5d365', '#5ce1ff', '#6ef57a', '#ff7396'] as const;

// Type: New York (ui-serif) for ceremonial headings, SF Pro (system-ui) for digits and UI.
const WEIGHT = { reg: 400, med: 500, demi: 600, bold: 700, heavy: 800 } as const;
const F = (w: FontWeight, px: number): string => WEIGHT[w] + ' ' + px + 'px system-ui, sans-serif';
const FS = (w: FontWeight, px: number): string => WEIGHT[w] + ' ' + px + 'px ui-serif, serif';
const TRACK = '1.8px';

const CELL = 70;
const BOARD = CELL * 9;
const BX = 58;
const BY = 45;
const NOTE = 23;
const PX = 744;
const PY = BY;
const PW = 478;
const PH = BOARD;

// Controller feel: delayed auto-shift then steady repeat, stick deadzone with release hysteresis,
// and axis stickiness so a drifting thumb keeps its axis until the other clearly dominates.
const NAV = { das: 0.17, arr: 0.065, deadzone: 0.45, release: 0.36, sticky: 1.6 } as const;

const PENTA = [523.25, 587.33, 659.25, 783.99, 880, 1046.5, 1174.66, 1318.51, 1567.98] as const;

const LEGENDS: Record<InputKind, readonly LegendEntry[]> = {
  keys: [['1 to 9', 'Place'], ['Shift + digit', 'Note'], ['N', 'Pen or notes'], ['Backspace', 'Erase'], ['Z   Y', 'Undo   Redo'], ['H   Esc', 'Hint   Pause']],
  pad: [['A', 'Pick digit'], ['X', 'Pen or notes'], ['B', 'Erase'], ['Y   Menu', 'Hint   Pause'], ['L1   R1', 'Undo   Redo'], ['L2   R2', 'Cycle digit']],
  remote: [['Swipe', 'Move'], ['Select', 'Pick digit'], ['Play', 'Pen or notes'], ['Menu', 'Hint, undo, more']],
  phone: [['D-pad', 'Move'], ['1 to 9', 'Place'], ['Notes', 'Pencil marks'], ['Hint', 'Smart step']],
};
const PAUSE_ITEMS: readonly PauseItem[] = [
  { id: 'resume', label: 'Resume' }, { id: 'hint', label: 'Smart hint' }, { id: 'undo', label: 'Undo' },
  { id: 'redo', label: 'Redo' }, { id: 'new', label: 'New puzzle' }, { id: 'restart', label: 'Restart this puzzle' },
  { id: 'lobby', label: 'Back to lobby' },
];
const LOBBY_LABELS: Record<LobbySettingKey, string> = {
  puzzle: 'Puzzle',
  diff: 'Difficulty',
  check: 'Mistake check',
  autoClean: 'Auto-clean notes',
};

// ---------------------------------------------------------------------------
// Sudoku engine: bitmask MRV solver, uniqueness counter, logic grader, hints
// ---------------------------------------------------------------------------
const ROW = new Uint8Array(81);
const COL = new Uint8Array(81);
const BOXI = new Uint8Array(81);
for (let i = 0; i < 81; i++) {
  ROW[i] = (i / 9) | 0;
  COL[i] = i % 9;
  BOXI[i] = ((ROW[i] / 3) | 0) * 3 + ((COL[i] / 3) | 0);
}
const UNITS: number[][] = [];
for (let u = 0; u < 9; u++) {
  const r: number[] = [];
  const c: number[] = [];
  const b: number[] = [];
  for (let k = 0; k < 9; k++) {
    r.push(u * 9 + k);
    c.push(k * 9 + u);
    b.push((((u / 3) | 0) * 3 + ((k / 3) | 0)) * 9 + (u % 3) * 3 + (k % 3));
  }
  UNITS[u] = r;
  UNITS[9 + u] = c;
  UNITS[18 + u] = b;
}
const PEERS: Int8Array[] = [];
for (let i = 0; i < 81; i++) {
  const s: number[] = [];
  for (let j = 0; j < 81; j++) {
    if (j !== i && (ROW[j] === ROW[i] || COL[j] === COL[i] || BOXI[j] === BOXI[i])) s.push(j);
  }
  PEERS.push(Int8Array.from(s));
}
const BITS = new Uint8Array(512);
for (let m = 1; m < 512; m++) BITS[m] = BITS[m >> 1] + (m & 1);
const DIGIT = new Uint8Array(512);
for (let d = 1; d <= 9; d++) DIGIT[1 << (d - 1)] = d;

function shuffle<T>(a: T[]): T[] {
  for (let i = a.length - 1; i > 0; i--) {
    const j = (Math.random() * (i + 1)) | 0;
    const t = a[i];
    a[i] = a[j];
    a[j] = t;
  }
  return a;
}

function candidates(vals: readonly number[], i: number): number {
  let used = 0;
  const p = PEERS[i];
  for (let k = 0; k < 20; k++) {
    const v = vals[p[k]];
    if (v) used |= 1 << (v - 1);
  }
  return ~used & 511;
}

// Counts solutions up to `limit`; with `randomize` it returns a random completed grid.
function solve(grid: readonly number[], limit: number, randomize: boolean): SolveResult {
  const g = grid.slice();
  const rm = new Int32Array(9);
  const cm = new Int32Array(9);
  const bm = new Int32Array(9);
  for (let i = 0; i < 81; i++) {
    const v = g[i];
    if (!v) continue;
    const bit = 1 << (v - 1);
    if ((rm[ROW[i]] | cm[COL[i]] | bm[BOXI[i]]) & bit) return { count: 0, grid: null };
    rm[ROW[i]] |= bit;
    cm[COL[i]] |= bit;
    bm[BOXI[i]] |= bit;
  }
  let count = 0;
  let first: number[] | null = null;
  const order = [0, 1, 2, 3, 4, 5, 6, 7, 8];
  function rec(): boolean {
    let best = -1;
    let bestM = 0;
    let bestN = 10;
    for (let i = 0; i < 81; i++) {
      if (g[i]) continue;
      const m = ~(rm[ROW[i]] | cm[COL[i]] | bm[BOXI[i]]) & 511;
      const n = BITS[m];
      if (n < bestN) {
        bestN = n;
        best = i;
        bestM = m;
        if (n < 2) break;
      }
    }
    if (best < 0) {
      count++;
      if (!first) first = g.slice();
      return count >= limit;
    }
    if (bestN === 0) return false;
    const r = ROW[best];
    const c = COL[best];
    const b = BOXI[best];
    if (randomize) shuffle(order);
    for (let k = 0; k < 9; k++) {
      const bit = 1 << order[k];
      if (!(bestM & bit)) continue;
      g[best] = order[k] + 1;
      rm[r] |= bit;
      cm[c] |= bit;
      bm[b] |= bit;
      if (rec()) return true;
      rm[r] ^= bit;
      cm[c] ^= bit;
      bm[b] ^= bit;
    }
    g[best] = 0;
    return false;
  }
  rec();
  return { count, grid: first };
}

function hiddenSingle(g: readonly number[]): HiddenSingleResult | null {
  for (let u = 0; u < 27; u++) {
    const cells = UNITS[u];
    const masks: number[] = [];
    let present = 0;
    for (let k = 0; k < 9; k++) {
      const i = cells[k];
      if (g[i]) {
        present |= 1 << (g[i] - 1);
        masks.push(0);
      } else {
        masks.push(candidates(g, i));
      }
    }
    for (let d = 0; d < 9; d++) {
      const bit = 1 << d;
      if (present & bit) continue;
      let at = -1;
      let n = 0;
      for (let k = 0; k < 9; k++) {
        if (masks[k] & bit) {
          n++;
          at = cells[k];
        }
      }
      if (n === 1) return { i: at, d: d + 1, unit: u };
    }
  }
  return null;
}

// level 'naked': naked singles only. level 'singles': naked + hidden singles.
function logicSolvable(puz: readonly number[], level: LogicLevel): boolean {
  const g = puz.slice();
  let filled = 0;
  for (let i = 0; i < 81; i++) if (g[i]) filled++;
  while (filled < 81) {
    let progress = false;
    for (let i = 0; i < 81; i++) {
      if (g[i]) continue;
      const m = candidates(g, i);
      if (!m) return false;
      if (BITS[m] === 1) {
        g[i] = DIGIT[m];
        filled++;
        progress = true;
      }
    }
    if (!progress && level === 'singles') {
      const h = hiddenSingle(g);
      if (h) {
        g[h.i] = h.d;
        filled++;
        progress = true;
      }
    }
    if (!progress) return false;
  }
  return true;
}

// Incremental generator so carving never stalls a frame: a few uniqueness checks per tick.
function makeJob(diff: Difficulty): CarvingJob {
  return { diff, rules: DIFF_RULES[diff], attempt: 0, stage: 0, sol: null, puz: null, order: null, k: 0, clues: 81, result: null };
}

function stepJob(j: CarvingJob, maxChecks: number, msBudget: number): GeneratedPuzzle | null {
  const t0 = performance.now();
  const rules = j.rules;
  let checks = 0;
  while (!j.result && checks < maxChecks && performance.now() - t0 < msBudget) {
    if (j.stage === 0) {
      const solved = solve(new Array<number>(81).fill(0), 1, true).grid;
      if (!solved) break;
      j.sol = solved;
      j.puz = solved.slice();
      j.order = shuffle(Array.from({ length: 41 }, (_, i) => i));
      j.k = 0;
      j.clues = 81;
      j.stage = 1;
      checks++;
      continue;
    }
    if (!j.puz || !j.order || !j.sol) break;
    const puz = j.puz;
    const done = j.k >= j.order.length || j.clues <= rules.clues;
    if (done && j.stage === 1 && rules.singlesPass && j.clues > rules.clues) {
      j.order = shuffle(Array.from({ length: 81 }, (_, i) => i).filter((i) => puz[i]));
      j.k = 0;
      j.stage = 2;
      continue;
    }
    if (done) {
      j.attempt++;
      const tooEasy = rules.avoid !== null && logicSolvable(puz, rules.avoid);
      if (tooEasy && j.attempt < rules.attempts) {
        j.stage = 0;
        continue;
      }
      j.result = { diff: j.diff, solution: j.sol, puzzle: puz.slice(), clues: j.clues };
      break;
    }
    const a = j.order[j.k++];
    const b = j.stage === 1 ? 80 - a : a;
    if (!puz[a]) continue;
    const va = puz[a];
    const vb = puz[b];
    puz[a] = 0;
    puz[b] = 0;
    checks++;
    let ok = solve(puz, 2, false).count === 1;
    if (ok && rules.logic) ok = logicSolvable(puz, rules.logic);
    if (ok) j.clues -= a === b ? 1 : 2;
    else {
      puz[a] = va;
      puz[b] = vb;
    }
  }
  return j.result;
}

const ready: Partial<Record<Difficulty, GeneratedPuzzle | null>> = Object.create(null);
let job: CarvingJob | null = null;
function pregen(diff: Difficulty, maxChecks: number, msBudget: number): GeneratedPuzzle | null {
  const existing = ready[diff];
  if (existing) return existing;
  if (!job || job.diff !== diff) job = makeJob(diff);
  const res = stepJob(job, maxChecks, msBudget);
  if (res) {
    ready[diff] = res;
    job = null;
  }
  return ready[diff] ?? null;
}
function takePuzzle(diff: Difficulty): GeneratedPuzzle | null {
  const p = ready[diff] ?? null;
  ready[diff] = null;
  return p;
}

// ---------------------------------------------------------------------------
// Storage
// ---------------------------------------------------------------------------
function readJSON(key: string): unknown {
  try {
    const raw = localStorage.getItem(key);
    return raw ? JSON.parse(raw) : null;
  } catch {
    return null;
  }
}
function writeJSON(key: string, val: unknown): void {
  try {
    localStorage.setItem(key, JSON.stringify(val));
  } catch {
    /* storage is best-effort */
  }
}
function removeKey(key: string): void {
  try {
    localStorage.removeItem(key);
  } catch {
    /* storage is best-effort */
  }
}
function isRecord(v: unknown): v is Record<string, unknown> {
  return typeof v === 'object' && v !== null;
}
function isGrid(a: unknown, lo: number): a is number[] {
  return Array.isArray(a) && a.length === 81 && a.every((v) => typeof v === 'number' && (v | 0) === v && v >= lo && v <= 9);
}
function parseSave(raw: unknown): SavedGame | null {
  if (!isRecord(raw)) return null;
  if (!isDifficulty(raw.diff) || !isGrid(raw.sol, 1) || !isGrid(raw.vals, 0)) return null;
  if (!Array.isArray(raw.giv) || raw.giv.length !== 81 || !Array.isArray(raw.notes) || raw.notes.length !== 81) return null;
  const elapsedRaw = Number(raw.elapsed);
  return {
    v: typeof raw.v === 'number' ? raw.v : undefined,
    diff: raw.diff,
    sol: raw.sol,
    giv: raw.giv,
    vals: raw.vals,
    notes: raw.notes.map((n) => (typeof n === 'number' ? n : 0)),
    mistakes: typeof raw.mistakes === 'number' ? raw.mistakes | 0 : 0,
    hints: typeof raw.hints === 'number' ? raw.hints | 0 : 0,
    elapsed: Number.isFinite(elapsedRaw) ? elapsedRaw : 0,
  };
}

const best: BestTimes = {};
const rawBest = readJSON(KEYS.best);
if (isRecord(rawBest)) {
  for (const d of DIFFICULTIES) {
    const v = rawBest[d];
    if (typeof v === 'number' && Number.isFinite(v)) best[d] = v;
  }
}

const rawPrefs = readJSON(KEYS.prefs);
const prefs: Prefs = {
  diff: isRecord(rawPrefs) && isDifficulty(rawPrefs.diff) ? rawPrefs.diff : 'Medium',
  check: isRecord(rawPrefs) && isOnOff(rawPrefs.check) ? rawPrefs.check : 'On',
  autoClean: isRecord(rawPrefs) && isOnOff(rawPrefs.autoClean) ? rawPrefs.autoClean : 'On',
};

// ---------------------------------------------------------------------------
// Game state
// ---------------------------------------------------------------------------
const S: GameState = {
  mode: 'lobby',
  diff: prefs.diff,
  check: prefs.check === 'On',
  autoClean: prefs.autoClean === 'On',
  sol: new Array<number>(81).fill(0),
  giv: new Array<boolean>(81).fill(false),
  vals: new Array<number>(81).fill(0),
  notes: new Array<number>(81).fill(0),
  undo: [],
  redo: [],
  ver: 0,
  counts: new Array<number>(10).fill(0),
  mistakes: 0,
  hints: 0,
  elapsed: 0,
  composing: false,
  solved: false,
  victoryT: 0,
  rippleFrom: 40,
  newBest: false,
  prevBest: 0,
  paused: false,
  pauseSel: 0,
  msg: null,
  msgId: 0,
  msgFlash: 0,
  fx: [],
  hintFx: null,
  lastInput: 'keys',
  saveDirty: false,
  saveT: 0,
};
let players: Player[] = [];

function colorOf(seatColor: string | null | undefined, idx: number): string {
  return deepen(seatColor || SEAT_FALLBACK[idx % SEAT_FALLBACK.length]);
}

// Pad index -> first-seen order, name and ink color, kept across lobby round trips so a seat never
// swaps colors, names or badge numbers between puzzles. A phone's own chosen name and color win.
const identity: Record<number, PlayerIdentity | undefined> = Object.create(null);
let identitySeq = 0;
const GENERIC_NAME = /^Player \d+$/;
function identityFor(slot: number, seatColor: string | null | undefined, seatIndex: number, seatName: string | null | undefined): PlayerIdentity {
  const prof = slot >= 0 ? CouchKit.getPadProfile(slot) : null;
  const chosen = prof && prof.color;
  let id = identity[slot];
  if (!id) {
    id = identity[slot] = { order: identitySeq++, color: colorOf(chosen || seatColor, seatIndex), name: '' };
  } else if (chosen) {
    id.color = colorOf(chosen, seatIndex);
  }
  const named = (prof && prof.name) || (seatName && !GENERIC_NAME.test(seatName) ? seatName : '');
  id.name = named || 'Player ' + (id.order + 1);
  return id;
}

function makePlayer(pad: number, remote: boolean, name: string, color: string): Player {
  const spots: readonly (readonly [number, number])[] = [[4, 4], [4, 1], [4, 7], [1, 4]];
  const s = spots[players.length % spots.length];
  return {
    pad,
    remote: !!remote,
    name: name || 'Player ' + (players.length + 1),
    color,
    seat: players.length + 1,
    tint: withAlpha(color, 0.16),
    band: withAlpha(color, 0.09),
    r: s[0],
    c: s[1],
    dx: s[1],
    dy: s[0],
    notes: false,
    picker: null,
    last: 5,
    scan: false,
    placed: 0,
    away: false,
    phoneSig: '',
  };
}

function phonePhase(name: string): void {
  for (const p of players) {
    if (!p.remote) continue;
    p.phoneSig = '';
    try {
      CouchKit.sendToPad(p.pad, { couchLayout: name });
    } catch {
      /* best-effort */
    }
  }
}

function playerForPad(index: number, remote: boolean): Player | null {
  for (let i = 0; i < players.length; i++) if (players[i].pad === index) return players[i];
  if (S.mode !== 'play') return null;
  const prof = CouchKit.getPadProfile(index);
  const id = identityFor(index, null, players.length, prof && prof.name);
  const p = makePlayer(index, remote, id.name, id.color);
  players.push(p);
  if (remote) {
    try {
      CouchKit.sendToPad(index, { couchLayout: S.solved ? 'done' : 'play' });
    } catch {
      /* best-effort */
    }
  }
  say(p.name + ' joined', 'A new cursor is on the board. Everyone shares one puzzle.');
  chime('join');
  return p;
}

function cellOf(p: Player): number {
  return p.r * 9 + p.c;
}

function recount(): void {
  const n = S.counts;
  n.fill(0);
  for (let i = 0; i < 81; i++) if (S.vals[i]) n[S.vals[i]]++;
}

function touch(): void {
  S.ver++;
  recount();
  S.saveDirty = true;
}

function freshBoard(puz: GeneratedPuzzle): void {
  S.sol = puz.solution.slice();
  S.vals = puz.puzzle.slice();
  S.giv = S.vals.map((v) => v !== 0);
  S.notes = new Array<number>(81).fill(0);
  S.undo = [];
  S.redo = [];
  S.mistakes = 0;
  S.hints = 0;
  S.elapsed = 0;
  S.solved = false;
  S.victoryT = 0;
  S.newBest = false;
  S.fx = [];
  S.hintFx = null;
  for (const p of players) {
    p.picker = null;
    p.notes = false;
    p.scan = false;
    p.placed = 0;
  }
  phonePhase('play');
  touch();
  say('A fresh ' + S.diff.toLowerCase() + ' puzzle', puz.clues + ' clues, exactly one solution. Take your time.');
}

function startPuzzle(): void {
  S.paused = false;
  const puz = takePuzzle(S.diff);
  if (puz) {
    S.composing = false;
    freshBoard(puz);
    chime('start');
  } else {
    S.composing = true;
    S.vals = new Array<number>(81).fill(0);
    S.giv = new Array<boolean>(81).fill(false);
    S.notes = new Array<number>(81).fill(0);
    touch();
  }
  buildGameBackground();
}

function restartPuzzle(): void {
  for (let i = 0; i < 81; i++) if (!S.giv[i]) S.vals[i] = 0;
  S.notes = new Array<number>(81).fill(0);
  S.undo = [];
  S.redo = [];
  S.mistakes = 0;
  S.hints = 0;
  S.elapsed = 0;
  S.solved = false;
  S.fx = [];
  S.hintFx = null;
  for (const p of players) p.placed = 0;
  touch();
  say('Fresh start', 'Same puzzle, clean slate.');
  chime('start');
}

function saveGame(): void {
  if (S.composing || S.mode !== 'play') return;
  if (S.solved) {
    removeKey(KEYS.save);
    return;
  }
  writeJSON(KEYS.save, {
    v: 2,
    diff: S.diff,
    sol: S.sol,
    giv: S.giv.map((g) => (g ? 1 : 0)),
    vals: S.vals,
    notes: S.notes,
    mistakes: S.mistakes,
    hints: S.hints,
    elapsed: Math.round(S.elapsed),
  });
}

function resumeSave(s: SavedGame): void {
  S.diff = s.diff;
  S.sol = s.sol.slice();
  S.giv = s.giv.map((g) => !!g);
  S.vals = s.vals.map((v, i) => (S.giv[i] ? S.sol[i] : v));
  S.notes = s.notes.map((n) => (n | 0) & 511);
  S.undo = [];
  S.redo = [];
  S.mistakes = s.mistakes | 0;
  S.hints = s.hints | 0;
  S.elapsed = +s.elapsed || 0;
  S.solved = false;
  S.composing = false;
  S.paused = false;
  S.fx = [];
  S.hintFx = null;
  touch();
  buildGameBackground();
  say('Welcome back', 'Your ' + S.diff.toLowerCase() + ' puzzle is right where you left it.');
  chime('start');
}

// ---------------------------------------------------------------------------
// Moves (all edits go through commit so undo/redo always work)
// ---------------------------------------------------------------------------
function commit(edits: readonly CellEdit[]): boolean {
  const rec: UndoEntry[] = [];
  for (const e of edits) {
    if (S.vals[e.i] === e.v && S.notes[e.i] === e.n) continue;
    rec.push({ i: e.i, pv: S.vals[e.i], pn: S.notes[e.i], v: e.v, n: e.n });
    S.vals[e.i] = e.v;
    S.notes[e.i] = e.n;
  }
  if (!rec.length) return false;
  S.undo.push(rec);
  if (S.undo.length > 500) S.undo.shift();
  S.redo.length = 0;
  touch();
  return true;
}

function peerCleanEdits(i: number, d: number, edits: CellEdit[]): void {
  const bit = 1 << (d - 1);
  const p = PEERS[i];
  for (let k = 0; k < 20; k++) {
    const j = p[k];
    if (S.notes[j] & bit) edits.push({ i: j, v: S.vals[j], n: S.notes[j] & ~bit });
  }
}

function placeDigit(p: Player, d: number): void {
  if (!canEdit()) return;
  const i = cellOf(p);
  p.last = d;
  p.scan = false;
  if (S.giv[i]) {
    chime('nope');
    return;
  }
  if (p.notes) {
    if (S.vals[i]) {
      chime('nope');
      return;
    }
    commit([{ i, v: 0, n: S.notes[i] ^ (1 << (d - 1)) }]);
    chime('pencil');
    return;
  }
  if (S.vals[i] === d) {
    erase(p);
    return;
  }
  const edits: CellEdit[] = [{ i, v: d, n: 0 }];
  if (S.autoClean) peerCleanEdits(i, d, edits);
  commit(edits);
  const right = d === S.sol[i];
  if (!right) {
    S.mistakes++;
    if (S.check) {
      addBloomFx(i, C.wrong, 0.5);
      chime('thud');
      CouchKit.haptic('error');
    } else {
      addBloomFx(i, p.color, 0.45);
      chime('place', d);
    }
    return;
  }
  p.placed++;
  addBloomFx(i, p.color, 0.45);
  chime('place', d);
  CouchKit.haptic('light');
  celebrateUnits(i);
  checkSolved(i);
}

function erase(p: Player): void {
  if (!canEdit()) return;
  const i = cellOf(p);
  if (S.giv[i]) {
    chime('nope');
    return;
  }
  if (commit([{ i, v: 0, n: 0 }])) chime('erase');
}

function undoRedo(dir: -1 | 1): void {
  if (!canEdit()) return;
  const from = dir < 0 ? S.undo : S.redo;
  const to = dir < 0 ? S.redo : S.undo;
  const rec = from.pop();
  if (!rec) {
    chime('nope');
    return;
  }
  for (const e of rec) {
    S.vals[e.i] = dir < 0 ? e.pv : e.v;
    S.notes[e.i] = dir < 0 ? e.pn : e.n;
  }
  to.push(rec);
  touch();
  const focus = rec[0].i;
  addBloomFx(focus, C.entry, 0.35);
  chime(dir < 0 ? 'undo' : 'redo');
  checkSolved(focus);
}

function celebrateUnits(i: number): void {
  const units = [ROW[i], 9 + COL[i], 18 + BOXI[i]];
  let any = false;
  for (const u of units) {
    const cells = UNITS[u];
    let full = true;
    for (let k = 0; k < 9; k++) {
      if (S.vals[cells[k]] !== S.sol[cells[k]]) {
        full = false;
        break;
      }
    }
    if (full) {
      S.fx.push({ kind: 'sweep', cells, from: i, t: 0, dur: 0.9 });
      any = true;
    }
  }
  if (any) chime('sparkle');
}

function checkSolved(lastIdx: number): void {
  let filled = 0;
  let right = 0;
  for (let i = 0; i < 81; i++) {
    if (S.vals[i]) filled++;
    if (S.vals[i] === S.sol[i]) right++;
  }
  if (right === 81) {
    S.solved = true;
    S.victoryT = 0;
    S.rippleFrom = lastIdx;
    for (const p of players) p.picker = null;
    // Only unassisted solves can set or beat a best time.
    const prev = best[S.diff] || 0;
    S.prevBest = prev;
    S.newBest = S.hints === 0 && (!prev || S.elapsed < prev);
    if (S.newBest) {
      best[S.diff] = Math.round(S.elapsed);
      writeJSON(KEYS.best, best);
    }
    removeKey(KEYS.save);
    phonePhase('done');
    chime('victory');
    CouchKit.haptic('success');
  } else if (filled === 81) {
    say('Almost there', 'Every cell is filled, but something is off. A hint will point at it.');
  }
}

function canEdit(): boolean {
  return S.mode === 'play' && !S.composing && !S.solved && !S.paused;
}

const unitName = (u: number): string => (u < 9 ? 'row ' + (u + 1) : u < 18 ? 'column ' + (u - 8) : 'box ' + (u - 17));
const article = (d: number): string => (d === 8 ? 'an 8' : 'a ' + d);
const where = (i: number): string => 'row ' + (ROW[i] + 1) + ', column ' + (COL[i] + 1);
const dist = (a: number, b: number): number => Math.abs(ROW[a] - ROW[b]) + Math.abs(COL[a] - COL[b]);

function smartHint(p: Player): void {
  if (!canEdit()) return;
  const from = cellOf(p);
  let wrong = -1;
  for (let i = 0; i < 81; i++) {
    if (!S.giv[i] && S.vals[i] && S.vals[i] !== S.sol[i] && (wrong < 0 || dist(i, from) < dist(wrong, from))) wrong = i;
  }
  let step: HintStep | null = null;
  if (wrong >= 0) {
    step = {
      i: wrong,
      d: 0,
      unit: -1,
      title: 'Not quite',
      body: 'The ' + S.vals[wrong] + ' in ' + where(wrong) + ' does not fit the solution, so it has been cleared.',
    };
  } else {
    let nk = -1;
    let nkD = 0;
    for (let i = 0; i < 81; i++) {
      if (S.vals[i]) continue;
      const m = candidates(S.vals, i);
      if (BITS[m] === 1 && (nk < 0 || dist(i, from) < dist(nk, from))) {
        nk = i;
        nkD = DIGIT[m];
      }
    }
    if (nk >= 0) {
      step = {
        i: nk,
        d: nkD,
        unit: -1,
        title: 'Naked single',
        body: 'Only ' + nkD + ' fits in ' + where(nk) + '. Its row, column and box already hold every other digit.',
      };
    } else {
      const hs = hiddenSingle(S.vals);
      if (hs) {
        step = {
          i: hs.i,
          d: hs.d,
          unit: hs.unit,
          title: 'Hidden single',
          body: 'In ' + unitName(hs.unit) + ', this is the only cell that can hold ' + article(hs.d) + '.',
        };
      } else {
        let pick = -1;
        let pickN = 10;
        for (let i = 0; i < 81; i++) {
          if (S.vals[i]) continue;
          const n = BITS[candidates(S.vals, i)];
          if (n < pickN || (n === pickN && dist(i, from) < dist(pick, from))) {
            pick = i;
            pickN = n;
          }
        }
        if (pick < 0) return;
        step = {
          i: pick,
          d: S.sol[pick],
          unit: -1,
          title: 'Revealed',
          body: 'No single step stands out, so here is ' + article(S.sol[pick]) + ' in ' + where(pick) + '.',
        };
      }
    }
  }
  S.hints++;
  p.r = ROW[step.i];
  p.c = COL[step.i];
  p.picker = null;
  const edits: CellEdit[] = [{ i: step.i, v: step.d, n: 0 }];
  if (step.d && S.autoClean) peerCleanEdits(step.i, step.d, edits);
  commit(edits);
  S.hintFx = { i: step.i, cells: step.unit >= 0 ? UNITS[step.unit] : null, t: 0, dur: 2.4 };
  say(step.title, step.body);
  chime('hint');
  CouchKit.haptic('medium');
  if (step.d) {
    celebrateUnits(step.i);
    checkSolved(step.i);
  }
}

function addBloomFx(i: number, color: string, dur: number): void {
  S.fx.push({ kind: 'bloom', i, color, t: 0, dur });
}

function say(title: string, body: string): void {
  S.msg = { title, body };
  S.msgId++;
  S.msgFlash = 1;
}

// ---------------------------------------------------------------------------
// Sound: warm marimba and bell voices layered from CouchKit.playTone, plus foley
// ---------------------------------------------------------------------------
const sfxQueue: ScheduledSfx[] = [];
let sfxClock = 0;
const later = (ms: number, fn: () => void): void => {
  sfxQueue.push({ at: sfxClock + ms / 1000, fn });
};
const tone = (f: number, ms: number, wave: CouchWave, vol: number, end?: number): void =>
  CouchKit.playTone(f, ms, wave, vol, end || 0);
function marimba(f: number, vol: number): void {
  tone(f, 240, 0, vol);
  tone(f * 4, 70, 0, vol * 0.2);
  tone(f * 2, 110, 2, vol * 0.12);
}
function bell(f: number, vol: number): void {
  tone(f, 520, 0, vol);
  tone(f * 2.76, 260, 0, vol * 0.22);
  tone(f * 5.4, 140, 0, vol * 0.08);
}
function chime(kind: ChimeKind, d?: number | boolean): void {
  switch (kind) {
    case 'tick':
      tone(1480, 14, 0, 0.03);
      break;
    case 'menu':
      CouchKit.playFoley('uiTick');
      break;
    case 'place':
      marimba(PENTA[((typeof d === 'number' && d) || 5) - 1], 0.15);
      break;
    case 'pencil':
      CouchKit.playNoise(22, 0.045, 3200);
      tone(2100, 10, 0, 0.018);
      break;
    case 'erase':
      CouchKit.playNoise(46, 0.05, 1100);
      break;
    case 'thud':
      tone(150, 130, 0, 0.2, 88);
      CouchKit.playNoise(55, 0.05, 420);
      break;
    case 'nope':
      tone(330, 40, 0, 0.06, 280);
      break;
    case 'notes':
      tone(d ? 990 : 740, 36, 0, 0.07);
      break;
    case 'undo':
      tone(760, 50, 0, 0.07, 560);
      break;
    case 'redo':
      tone(560, 50, 0, 0.07, 760);
      break;
    case 'hint':
      bell(880, 0.1);
      later(90, () => bell(1318.51, 0.08));
      break;
    case 'join':
      bell(659.25, 0.08);
      later(110, () => bell(987.77, 0.07));
      break;
    case 'start':
      CouchKit.playFoley('confirm');
      later(60, () => marimba(523.25, 0.1));
      later(170, () => marimba(783.99, 0.1));
      break;
    case 'sparkle':
      [1046.5, 1318.51, 1567.98, 2093].forEach((f, k) => later(k * 55, () => bell(f, 0.055)));
      break;
    case 'victory': {
      const arp = [523.25, 659.25, 783.99, 1046.5, 1318.51, 1567.98, 2093];
      arp.forEach((f, k) => later(k * 105, () => bell(f, 0.09)));
      later(arp.length * 105 + 60, () => {
        marimba(523.25, 0.12);
        marimba(659.25, 0.1);
        marimba(783.99, 0.1);
      });
      break;
    }
    default:
      break;
  }
}
function sfxTick(dt: number): void {
  sfxClock += dt;
  for (let k = sfxQueue.length - 1; k >= 0; k--) {
    if (sfxQueue[k].at <= sfxClock) {
      const q = sfxQueue[k];
      sfxQueue.splice(k, 1);
      q.fn();
    }
  }
}

// ---------------------------------------------------------------------------
// Color helpers
// ---------------------------------------------------------------------------
function parseColor(s: string): RGB | null {
  if (typeof s !== 'string') return null;
  let m = /^#([0-9a-f]{3})$/i.exec(s.trim());
  if (m) {
    const h = m[1];
    return [parseInt(h[0] + h[0], 16), parseInt(h[1] + h[1], 16), parseInt(h[2] + h[2], 16)];
  }
  m = /^#([0-9a-f]{6})/i.exec(s.trim());
  if (m) {
    const h = m[1];
    return [parseInt(h.slice(0, 2), 16), parseInt(h.slice(2, 4), 16), parseInt(h.slice(4, 6), 16)];
  }
  m = /^rgba?\(\s*(\d+)[\s,]+(\d+)[\s,]+(\d+)/i.exec(s.trim());
  if (m) return [+m[1], +m[2], +m[3]];
  return null;
}
const hex = (rgb: RGB): string =>
  '#' + rgb.map((v) => Math.max(0, Math.min(255, Math.round(v))).toString(16).padStart(2, '0')).join('');
// Pull bright phone colors down to ink-safe tones that still read as "their" color on paper.
function deepen(s: string): string {
  const rgb = parseColor(s);
  if (!rgb) return HOST_COLOR;
  const r = rgb[0] / 255;
  const g = rgb[1] / 255;
  const b = rgb[2] / 255;
  const mx = Math.max(r, g, b);
  const mn = Math.min(r, g, b);
  let h = 0;
  let sat = 0;
  const l = (mx + mn) / 2;
  if (mx !== mn) {
    const d = mx - mn;
    sat = l > 0.5 ? d / (2 - mx - mn) : d / (mx + mn);
    h = mx === r ? (g - b) / d + (g < b ? 6 : 0) : mx === g ? (b - r) / d + 2 : (r - g) / d + 4;
    h /= 6;
  }
  const L = Math.min(l, 0.41);
  const Sa = Math.min(Math.max(sat, 0.35), 0.68);
  const q = L < 0.5 ? L * (1 + Sa) : L + Sa - L * Sa;
  const p = 2 * L - q;
  const f = (t: number): number => {
    t = (t + 1) % 1;
    if (t < 1 / 6) return p + (q - p) * 6 * t;
    if (t < 1 / 2) return q;
    if (t < 2 / 3) return p + (q - p) * (2 / 3 - t) * 6;
    return p;
  };
  return hex([f(h + 1 / 3) * 255, f(h) * 255, f(h - 1 / 3) * 255]);
}
function withAlpha(s: string, a: number): string {
  const rgb: RGB = parseColor(s) || [193, 98, 47];
  return 'rgba(' + rgb[0] + ',' + rgb[1] + ',' + rgb[2] + ',' + a + ')';
}

// ---------------------------------------------------------------------------
// Canvas helpers and cached layers
// ---------------------------------------------------------------------------
function makeCanvas(w: number, h: number): OffscreenLayer {
  const c = document.createElement('canvas');
  c.width = w;
  c.height = h;
  const g = c.getContext('2d');
  if (!g) throw new Error('CouchSudoku: offscreen 2D context unavailable');
  return { c, g };
}
function rr(g: CanvasRenderingContext2D, x: number, y: number, w: number, h: number, r: number): void {
  g.beginPath();
  g.roundRect(x, y, w, h, r);
}
function text(
  g: CanvasRenderingContext2D,
  s: string,
  x: number,
  y: number,
  font: string,
  color: string,
  align?: CanvasTextAlign,
  base?: CanvasTextBaseline,
): void {
  g.font = font;
  g.fillStyle = color;
  g.textAlign = align || 'left';
  g.textBaseline = base || 'alphabetic';
  g.fillText(s, x, y);
}
// Live numbers use tabular figures so clocks and counters never shift width.
function num(
  g: CanvasRenderingContext2D,
  s: string,
  x: number,
  y: number,
  font: string,
  color: string,
  align?: CanvasTextAlign,
  base?: CanvasTextBaseline,
): void {
  g.fontVariantNumeric = 'tabular-nums';
  text(g, s, x, y, font, color, align, base);
  g.fontVariantNumeric = 'normal';
}
function tracked(
  g: CanvasRenderingContext2D,
  s: string,
  x: number,
  y: number,
  font: string,
  color: string,
  align?: CanvasTextAlign,
): void {
  g.letterSpacing = TRACK;
  text(g, s, x, y, font, color, align);
  g.letterSpacing = '0px';
}
function eyebrow(
  g: CanvasRenderingContext2D,
  s: string,
  x: number,
  y: number,
  color?: string,
  align?: CanvasTextAlign,
): void {
  tracked(g, s, x, y, F('demi', 13), color || C.dim, align);
}
function fitText(
  g: CanvasRenderingContext2D,
  s: string,
  x: number,
  y: number,
  font: string,
  color: string,
  maxW: number,
  align?: CanvasTextAlign,
): void {
  g.font = font;
  const w = g.measureText(s).width;
  if (w <= maxW) {
    text(g, s, x, y, font, color, align);
    return;
  }
  g.save();
  g.translate(x, y);
  g.scale(maxW / w, 1);
  text(g, s, 0, 0, font, color, align);
  g.restore();
}
function wrap(g: CanvasRenderingContext2D, s: string, font: string, maxW: number): string[] {
  g.font = font;
  const words = s.split(' ');
  const lines: string[] = [];
  let line = '';
  for (const w of words) {
    const t = line ? line + ' ' + w : w;
    if (g.measureText(t).width > maxW && line) {
      lines.push(line);
      line = w;
    } else {
      line = t;
    }
  }
  if (line) lines.push(line);
  return lines;
}
function fmtTime(ms: number): string {
  const s = Math.floor(ms / 1000);
  const h = Math.floor(s / 3600);
  const m = Math.floor((s % 3600) / 60);
  const sec = s % 60;
  const two = (n: number): string => (n < 10 ? '0' : '') + n;
  return (h ? h + ':' : '') + two(m) + ':' + two(sec);
}
function checkMark(g: CanvasRenderingContext2D, x: number, y: number, s: number, color: string): void {
  g.strokeStyle = color;
  g.lineWidth = 2.4;
  g.lineCap = 'round';
  g.lineJoin = 'round';
  g.beginPath();
  g.moveTo(x - s, y);
  g.lineTo(x - s * 0.3, y + s * 0.7);
  g.lineTo(x + s, y - s * 0.7);
  g.stroke();
}
function chevron(g: CanvasRenderingContext2D, x: number, y: number, dir: -1 | 1, color: string): void {
  g.strokeStyle = color;
  g.lineWidth = 2.5;
  g.lineCap = 'round';
  g.lineJoin = 'round';
  g.beginPath();
  g.moveTo(x - dir * 4, y - 7);
  g.lineTo(x + dir * 4, y);
  g.lineTo(x - dir * 4, y + 7);
  g.stroke();
}

const paper = makeCanvas(W, H);
(function paintPaper(): void {
  const g = paper.g;
  const grad = g.createLinearGradient(0, 0, W * 0.4, H);
  grad.addColorStop(0, C.paperA);
  grad.addColorStop(1, C.paperB);
  g.fillStyle = grad;
  g.fillRect(0, 0, W, H);
  const sun = g.createRadialGradient(180, -60, 40, 180, -60, 900);
  sun.addColorStop(0, 'rgba(255,246,224,0.75)');
  sun.addColorStop(1, 'rgba(255,246,224,0)');
  g.fillStyle = sun;
  g.fillRect(0, 0, W, H);
  let seed = 7;
  const rand = (): number => (seed = (seed * 16807) % 2147483647) / 2147483647;
  for (let k = 0; k < 2600; k++) {
    g.fillStyle = rand() < 0.5 ? 'rgba(90,70,40,0.035)' : 'rgba(255,255,255,0.18)';
    g.fillRect(rand() * W, rand() * H, 1 + rand() * 1.4, 1 + rand() * 1.4);
  }
})();

function softShadow(g: CanvasRenderingContext2D, x: number, y: number, w: number, h: number, r: number, strength: number): void {
  for (let k = 4; k >= 1; k--) {
    g.fillStyle = 'rgba(70,52,28,' + 0.022 * strength + ')';
    rr(g, x - k * 2, y - k * 2 + k * 2.2, w + k * 4, h + k * 4, r + k * 2);
    g.fill();
  }
}

const qrCache: Record<string, HTMLCanvasElement | null | undefined> = Object.create(null);
function qrImage(size: number): HTMLCanvasElement | null {
  const url = CouchKit.padUrl();
  if (!url) return null;
  const key = size + '|' + url;
  const cached = qrCache[key];
  if (cached !== undefined) return cached;
  const q = makeCanvas(size, size);
  const img = CouchKit.drawQR(q.g, url, 0, 0, size, C.ink, '#fffdf9') ? q.c : null;
  qrCache[key] = img;
  return img;
}

// Glyph atlas: rows 0-2 big digits (given, entry, wrong), then pencil-mark rows (normal, focus).
const atlas = makeCanvas(CELL * 9, CELL * 3 + NOTE * 2);
(function buildAtlas(): void {
  const g = atlas.g;
  g.textAlign = 'center';
  g.textBaseline = 'middle';
  g.fontVariantNumeric = 'tabular-nums';
  const big: readonly (readonly [string, string])[] = [
    [F('bold', 42), C.ink],
    [F('med', 42), C.entry],
    [F('med', 42), C.wrong],
  ];
  big.forEach((st, row) => {
    g.font = st[0];
    g.fillStyle = st[1];
    for (let d = 1; d <= 9; d++) g.fillText(String(d), (d - 1) * CELL + CELL / 2, row * CELL + CELL / 2 + 2);
  });
  const small: readonly (readonly [string, string])[] = [
    [F('demi', 16), C.note],
    [F('bold', 17), C.entry],
  ];
  small.forEach((st, row) => {
    g.font = st[0];
    g.fillStyle = st[1];
    for (let d = 1; d <= 9; d++) g.fillText(String(d), (d - 1) * NOTE + NOTE / 2, CELL * 3 + row * NOTE + NOTE / 2 + 1);
  });
  g.fontVariantNumeric = 'normal';
})();

const gridLayer = makeCanvas(BOARD + 8, BOARD + 8);
(function buildGrid(): void {
  const g = gridLayer.g;
  const o = 4;
  g.fillStyle = C.hair;
  for (let k = 1; k < 9; k++) {
    if (k % 3 === 0) continue;
    g.fillRect(o + k * CELL - 0.5, o, 1, BOARD);
    g.fillRect(o, o + k * CELL - 0.5, BOARD, 1);
  }
  g.fillStyle = C.box;
  for (let k = 3; k < 9; k += 3) {
    g.fillRect(o + k * CELL - 1.25, o, 2.5, BOARD);
    g.fillRect(o, o + k * CELL - 1.25, BOARD, 2.5);
  }
  g.lineWidth = 3.5;
  g.strokeStyle = C.box;
  g.strokeRect(o, o, BOARD, BOARD);
})();

const digitLayer = makeCanvas(BOARD, BOARD);
let digitSig = '';
function refreshDigits(focusMask: number): void {
  const sig = S.ver + '|' + focusMask + '|' + S.check;
  if (sig === digitSig) return;
  digitSig = sig;
  const g = digitLayer.g;
  g.clearRect(0, 0, BOARD, BOARD);
  for (let i = 0; i < 81; i++) {
    const x = COL[i] * CELL;
    const y = ROW[i] * CELL;
    const v = S.vals[i];
    if (v) {
      const row = S.giv[i] ? 0 : S.check && v !== S.sol[i] ? 2 : 1;
      g.drawImage(atlas.c, (v - 1) * CELL, row * CELL, CELL, CELL, x, y, CELL, CELL);
    } else if (S.notes[i]) {
      const m = S.notes[i];
      for (let d = 1; d <= 9; d++) {
        const bit = 1 << (d - 1);
        if (!(m & bit)) continue;
        const row = focusMask & bit ? 1 : 0;
        g.drawImage(
          atlas.c,
          (d - 1) * NOTE,
          CELL * 3 + row * NOTE,
          NOTE,
          NOTE,
          x + 1 + ((d - 1) % 3) * NOTE,
          y + 1 + (((d - 1) / 3) | 0) * NOTE,
          NOTE,
          NOTE,
        );
      }
    }
  }
}

// Static game backdrop: paper, board shadow and sheet, panel furniture.
const gameBg = makeCanvas(W, H);
function buildGameBackground(): void {
  const g = gameBg.g;
  g.drawImage(paper.c, 0, 0);
  softShadow(g, BX, BY, BOARD, BOARD, 4, 1.4);
  g.fillStyle = C.board;
  g.fillRect(BX, BY, BOARD, BOARD);
  g.fillStyle = C.rule;
  g.fillRect(PX, PY + 120, PW, 1);
  g.fillRect(PX, PY + 552, PW, 1);
}
buildGameBackground();

// ---------------------------------------------------------------------------
// Lobby (CouchKit.createLobby state machine + phone widget; paper-themed TV view)
// ---------------------------------------------------------------------------
let lobby: CouchLobby | null = null;
let lobbySel = 0;
let lobbyKeys: LobbySettingKey[] = [];
let savedGame: SavedGame | null = null;
const lobbyOpen = (): boolean => !!(lobby && lobby.state && lobby.state.open);

function openLobby(): void {
  if (lobby) {
    try {
      lobby.destroy();
    } catch {
      /* already gone */
    }
  }
  if (S.mode === 'play') saveGame();
  savedGame = parseSave(readJSON(KEYS.save));
  S.mode = 'lobby';
  S.paused = false;
  const settings: (CouchLobbySetting & { key: LobbySettingKey })[] = [
    { key: 'diff', label: 'Difficulty', options: [...DIFFICULTIES], value: S.diff },
    { key: 'check', label: 'Mistake check', options: [...ON_OFF], value: S.check ? 'On' : 'Off' },
    { key: 'autoClean', label: 'Auto-clean notes', options: [...ON_OFF], value: S.autoClean ? 'On' : 'Off' },
  ];
  if (savedGame) settings.unshift({ key: 'puzzle', label: 'Puzzle', options: ['Resume', 'New'], value: 'Resume' });
  lobbyKeys = settings.map((s) => s.key);
  try {
    CouchKit.sendToPad(-1, { couchLayout: 'lobby' });
  } catch {
    /* best-effort */
  }
  lobby = CouchKit.createLobby({
    title: 'Couch Sudoku',
    subtitle: 'Solo on the remote, or scan to join with your own cursor',
    minPlayers: 1,
    maxPlayers: 4,
    fillBots: false,
    manageMenuExit: true,
    playPhase: 'play',
    settings,
    onStart: startFromLobby,
  });
  lobby.open();
  lobbySel = lobbyKeys.length;
  lobbyLayerSig = '';
}

function startFromLobby(roster: CouchLobbySeat[], cfg: { [key: string]: string }): void {
  if (isDifficulty(cfg.diff)) S.diff = cfg.diff;
  S.check = cfg.check !== 'Off';
  S.autoClean = cfg.autoClean !== 'Off';
  writeJSON(KEYS.prefs, { diff: S.diff, check: S.check ? 'On' : 'Off', autoClean: S.autoClean ? 'On' : 'Off' });
  players = [];
  const humans = roster
    .filter((seat) => seat.kind === 'human')
    .map((seat, k) => ({ seat, id: identityFor(seat.slot, seat.color, seat.index ?? k, seat.name) }))
    .sort((a, b) => a.id.order - b.id.order);
  for (const h of humans) players.push(makePlayer(h.seat.slot, h.seat.remote, h.id.name, h.id.color));
  if (!players.length) players.push(makePlayer(-1, false, 'You', HOST_COLOR));
  S.mode = 'play';
  const resume = cfg.puzzle === 'Resume' && savedGame;
  if (resume) resumeSave(resume);
  else startPuzzle();
  savedGame = null;
}

function lobbyInput(action: LobbyAction): void {
  if (!lobby || !lobby.state.open) return;
  const last = lobbyKeys.length;
  if (action === 'up' || action === 'down') {
    lobbySel = Math.max(0, Math.min(last, lobbySel + (action === 'up' ? -1 : 1)));
    lobby.handleInput(action);
  } else if (action === 'left' || action === 'right') {
    lobby.handleInput(action);
  } else if (action === 'select') {
    if (lobbySel === last) {
      chime('start');
      lobby.start();
    } else {
      lobby.handleInput('right');
    }
  }
}

const lobbyLayer = makeCanvas(W, H);
let lobbyLayerSig = '';
function lobbySignature(st: CouchLobbyState): string {
  const diffSetting = st.settings.diff;
  const isReady = isDifficulty(diffSetting) && ready[diffSetting] ? 1 : 0;
  return [
    lobbySel,
    JSON.stringify(st.settings),
    st.seats.map((s) => s.kind + s.slot + s.name + s.color + s.ready + s.remote).join(','),
    isReady,
  ].join('|');
}

function drawLobbyLayer(st: CouchLobbyState): void {
  const g = lobbyLayer.g;
  g.drawImage(paper.c, 0, 0);

  eyebrow(g, 'COUCH SUDOKU', 76, 92, C.accent);
  text(g, 'Sudoku', 70, 180, FS('bold', 92), C.ink);
  const sub = wrap(g, 'A calm, shared puzzle. Solo on the remote, or scan in for your own cursor on the same board.', F('reg', 21), 520);
  sub.forEach((ln, k) => text(g, ln, 76, 224 + k * 30, F('reg', 21), C.inkSoft));

  // Settings card
  const sx = 72;
  const sy = 300;
  const sw = 560;
  const rows = lobbyKeys.length;
  const rowH = rows > 3 ? 58 : 66;
  const cardH = rows * rowH + 132;
  softShadow(g, sx, sy, sw, cardH, 18, 1);
  g.fillStyle = C.card;
  rr(g, sx, sy, sw, cardH, 18);
  g.fill();
  g.strokeStyle = C.cardEdge;
  g.lineWidth = 1;
  g.stroke();
  const resuming = st.settings.puzzle === 'Resume';
  lobbyKeys.forEach((key, k) => {
    const y = sy + 16 + k * rowH;
    const sel = lobbySel === k;
    const dimmed = resuming && key === 'diff';
    if (sel) {
      g.fillStyle = 'rgba(193,98,47,0.09)';
      rr(g, sx + 12, y, sw - 24, rowH - 8, 12);
      g.fill();
      g.fillStyle = C.accent;
      rr(g, sx + 12, y + 10, 4, rowH - 28, 2);
      g.fill();
    }
    const mid = y + (rowH - 8) / 2;
    const label = LOBBY_LABELS[key];
    text(g, label, sx + 34, mid + 7, F('demi', 21), dimmed ? C.faint : C.ink);
    let val = st.settings[key] ?? '';
    if (key === 'puzzle') val = val === 'Resume' ? 'Resume' : 'New puzzle';
    const vx = sx + sw - 140;
    fitText(g, val, vx, mid + 7, F('demi', 21), dimmed ? C.faint : sel ? C.accent : C.inkSoft, 190, 'center');
    if (key === 'puzzle' && savedGame) {
      num(g, 'Saved ' + savedGame.diff.toLowerCase() + ' puzzle at ' + fmtTime(savedGame.elapsed), sx + 34, mid + 27, F('med', 13), C.dim);
    }
    chevron(g, vx - 112, mid, -1, sel ? C.accent : C.faint);
    chevron(g, vx + 112, mid, 1, sel ? C.accent : C.faint);
    if (key === 'diff' && !dimmed) {
      const diffVal = st.settings.diff;
      const b = isDifficulty(diffVal) ? best[diffVal] : undefined;
      num(g, b ? 'Best ' + fmtTime(b) : 'No best time yet', sx + 34, mid + 27, F('med', 13), C.dim);
    }
  });
  const by = sy + 16 + rows * rowH + 8;
  const bh = 70;
  const startSel = lobbySel === rows;
  g.fillStyle = startSel ? C.accent : C.ink;
  rr(g, sx + 18, by, sw - 36, bh, 16);
  g.fill();
  const humans = st.humanCount;
  const cta = humans > 1 ? 'Start co-op for ' + humans : resuming ? 'Resume puzzle' : 'Start puzzle';
  text(g, cta, sx + sw / 2, by + 44, F('demi', 26), '#fffaf2', 'center');
  const caption = humans > 1 ? humans + ' players share one board.' : 'Friends can scan in anytime, even mid-puzzle.';
  text(g, caption, sx + sw / 2, by + bh + 26, F('med', 15), C.dim, 'center');

  // Join card
  const jx = 688;
  const jy = 70;
  const jw = 520;
  const jh = 262;
  softShadow(g, jx, jy, jw, jh, 18, 1);
  g.fillStyle = C.card;
  rr(g, jx, jy, jw, jh, 18);
  g.fill();
  g.strokeStyle = C.cardEdge;
  g.lineWidth = 1;
  g.stroke();
  const qr = qrImage(196);
  const url = CouchKit.padUrl();
  if (qr) {
    g.fillStyle = '#fffdf9';
    rr(g, jx + 26, jy + 26, 210, 210, 12);
    g.fill();
    g.strokeStyle = C.cardEdge;
    g.stroke();
    g.drawImage(qr, jx + 33, jy + 33, 196, 196);
  } else {
    g.fillStyle = '#f6efe4';
    rr(g, jx + 26, jy + 26, 210, 210, 12);
    g.fill();
    g.strokeStyle = C.cardEdge;
    g.stroke();
    text(g, url ? 'QR UNAVAILABLE' : 'PAD SERVER OFF', jx + 131, jy + 126, F('demi', 13), C.dim, 'center');
    text(g, 'LOCAL PLAY', jx + 131, jy + 148, F('med', 12), C.dim, 'center');
  }
  const tx = jx + 262;
  if (url) {
    eyebrow(g, 'JOIN ON YOUR PHONE', tx, jy + 54, C.accent);
    wrap(g, 'Scan the code to get your own cursor and number pad.', F('demi', 20), 232).forEach((ln, k) =>
      text(g, ln, tx, jy + 92 + k * 28, F('demi', 20), C.ink),
    );
    fitText(g, url.replace(/^https?:\/\//, ''), tx, jy + 196, F('med', 15), C.entry, 232);
    text(g, 'Up to four players, one shared board.', tx, jy + 222, F('med', 14), C.dim);
  } else {
    eyebrow(g, 'SINGLE-SCREEN MODE', tx, jy + 54, C.accent);
    wrap(g, 'Play solo with your remote, gamepad, or keyboard.', F('demi', 20), 232).forEach((ln, k) =>
      text(g, ln, tx, jy + 92 + k * 28, F('demi', 20), C.ink),
    );
    text(g, 'Phone cursors start with the local pad server.', tx, jy + 222, F('med', 13.5), C.dim);
  }

  // Players card
  const px = 688;
  const py = 356;
  const pw = 520;
  const ph = 290;
  softShadow(g, px, py, pw, ph, 18, 1);
  g.fillStyle = C.card;
  rr(g, px, py, pw, ph, 18);
  g.fill();
  g.strokeStyle = C.cardEdge;
  g.lineWidth = 1;
  g.stroke();
  eyebrow(g, 'AT THE TABLE', px + 28, py + 40, C.dim);
  num(g, humans ? humans + ' of 4' : 'Solo', px + pw - 28, py + 40, F('demi', 14), C.dim, 'right');
  // Humans first in stable first-seen order (matches in-game badge numbers), then open seats.
  const seated = st.seats
    .map((seat, k) => ({ seat, id: seat.kind === 'human' ? identityFor(seat.slot, seat.color, k, seat.name) : null, k }))
    .sort((a, b) => (a.id ? a.id.order : 1e9 + a.k) - (b.id ? b.id.order : 1e9 + b.k));
  seated.forEach((entry, k) => {
    const seat = entry.seat;
    const id = entry.id;
    const y = py + 62 + k * 54;
    const open = id === null;
    const isTvSolo = open && k === 0 && humans === 0;
    g.fillStyle = open && !isTvSolo ? 'rgba(74,58,40,0.04)' : 'rgba(255,255,255,0.7)';
    rr(g, px + 20, y, pw - 40, 46, 12);
    g.fill();
    const col = isTvSolo ? HOST_COLOR : id ? id.color : C.faint;
    g.fillStyle = col;
    g.beginPath();
    g.arc(px + 46, y + 23, 9, 0, Math.PI * 2);
    g.fill();
    if (!id && !isTvSolo) {
      text(g, 'Open seat', px + 68, y + 30, F('med', 18), C.faint);
    } else {
      fitText(g, isTvSolo || !id ? 'You' : id.name, px + 68, y + 30, F('demi', 19), C.ink, 250);
      const tag = isTvSolo ? 'TV REMOTE' : seat.remote ? (seat.ready ? 'PHONE  READY' : 'PHONE') : 'CONTROLLER';
      tracked(g, tag, px + pw - 40, y + 29, F('demi', 12), seat.ready || isTvSolo ? C.sage : C.dim, 'right');
    }
  });

  text(g, 'Up and Down to choose     Left and Right to change     Select to begin', W / 2, 694, F('med', 15), C.dim, 'center');
}

function renderLobby(now: number): void {
  if (!lobby) return;
  const st = lobby.state;
  const sig = lobbySignature(st);
  if (sig !== lobbyLayerSig) {
    lobbyLayerSig = sig;
    drawLobbyLayer(st);
  }
  ctx.drawImage(lobbyLayer.c, 0, 0);
  if (lobbySel === lobbyKeys.length) {
    const rows = lobbyKeys.length;
    const rowH = rows > 3 ? 58 : 66;
    const by = 300 + 16 + rows * rowH + 8;
    const pulse = 0.5 + 0.5 * Math.sin(now / 520);
    ctx.strokeStyle = withAlpha(C.accent, 0.18 + 0.22 * pulse);
    ctx.lineWidth = 3;
    rr(ctx, 72 + 18 - 5, by - 5, 560 - 36 + 10, 80, 20);
    ctx.stroke();
  }
}

// ---------------------------------------------------------------------------
// Game rendering
// ---------------------------------------------------------------------------
const panelLayer = makeCanvas(PW, PH);
let panelSig = '';

function focusDigit(p: Player): number {
  if (p.picker) return p.picker.sel < 9 ? p.picker.sel + 1 : 0;
  return S.vals[cellOf(p)] || (p.scan ? p.last : 0);
}

function activePlayers(): Player[] {
  const out: Player[] = [];
  for (const p of players) if (!p.away) out.push(p);
  return out;
}

function drawPanel(host: Player | undefined, legend: InputKind): void {
  const g = panelLayer.g;
  g.clearRect(0, 0, PW, PH);
  // Header
  eyebrow(g, 'COUCH SUDOKU', 0, 17, C.accent);
  const pillW = 104;
  g.fillStyle = C.ink;
  rr(g, PW - pillW, 0, pillW, 24, 12);
  g.fill();
  tracked(g, S.diff.toUpperCase(), PW - pillW / 2 + 1, 17, F('demi', 12), '#fffaf2', 'center');
  const t = fmtTime(S.elapsed);
  num(g, t, -2, 96, F('demi', t.length > 5 ? 42 : 60), C.ink);
  const diffBest = best[S.diff];
  const stats: readonly (readonly [string, string, string, number, CanvasTextAlign])[] = [
    ['MISTAKES', String(S.mistakes), S.mistakes && S.check ? C.wrong : C.ink, 200, 'left'],
    ['HINTS', String(S.hints), C.ink, 316, 'left'],
    ['BEST', diffBest ? fmtTime(diffBest) : '--', C.ink, PW, 'right'],
  ];
  stats.forEach((s) => {
    eyebrow(g, s[0], s[3], 58, C.dim, s[4]);
    num(g, s[1], s[3], 94, F('demi', 28), s[2], s[4]);
  });

  // Remaining digits
  eyebrow(g, 'REMAINING', 0, 152, C.dim);
  const fd = host ? focusDigit(host) : 0;
  const tw = 46;
  const gap = (PW - tw * 9) / 8;
  for (let d = 1; d <= 9; d++) {
    const tx = (d - 1) * (tw + gap);
    const ty = 166;
    const rem = Math.max(0, 9 - S.counts[d]);
    const done = rem === 0;
    const focus = fd === d;
    g.fillStyle = focus ? 'rgba(43,92,142,0.12)' : done ? 'rgba(74,58,40,0.03)' : C.card;
    rr(g, tx, ty, tw, 76, 11);
    g.fill();
    g.strokeStyle = focus ? C.entry : C.cardEdge;
    g.lineWidth = focus ? 2 : 1;
    g.stroke();
    num(g, String(d), tx + tw / 2, ty + 42, F('bold', 30), done ? C.faint : focus ? C.entry : C.ink, 'center');
    if (done) checkMark(g, tx + tw / 2, ty + 59, 6, C.sage);
    else num(g, String(rem), tx + tw / 2, ty + 65, F('demi', 14), focus ? C.entry : C.dim, 'center');
  }

  // Pen / notes segmented control for the host cursor
  const hostNotes = host ? host.notes : false;
  const sy = 262;
  g.fillStyle = 'rgba(74,58,40,0.07)';
  rr(g, 0, sy, 232, 44, 22);
  g.fill();
  g.fillStyle = C.card;
  rr(g, hostNotes ? 116 : 4, sy + 4, 112, 36, 18);
  g.fill();
  g.strokeStyle = C.cardEdge;
  g.lineWidth = 1;
  g.stroke();
  text(g, 'Pen', 60, sy + 28, F('demi', 17), hostNotes ? C.dim : C.ink, 'center');
  text(g, 'Notes', 172, sy + 28, F('demi', 17), hostNotes ? C.entry : C.dim, 'center');
  text(g, 'Mistake check ' + (S.check ? 'on' : 'off'), PW, sy + 18, F('med', 14), C.dim, 'right');
  text(g, 'Auto-clean notes ' + (S.autoClean ? 'on' : 'off'), PW, sy + 38, F('med', 14), C.dim, 'right');

  // Message card
  const my = 322;
  const mh = 96;
  g.fillStyle = C.card;
  rr(g, 0, my, PW, mh, 14);
  g.fill();
  g.strokeStyle = C.cardEdge;
  g.lineWidth = 1;
  g.stroke();
  g.fillStyle = S.msg ? C.accent : C.faint;
  rr(g, 0, my + 16, 4, mh - 32, 2);
  g.fill();
  const m = S.msg || { title: 'Fill every row, column and box', body: 'Each takes the digits 1 to 9 exactly once.' };
  fitText(g, m.title, 22, my + 35, FS('bold', 21), C.ink, PW - 44);
  wrap(g, m.body, F('reg', 16), PW - 44)
    .slice(0, 2)
    .forEach((ln, k) => text(g, ln, 22, my + 58 + k * 22, F('reg', 16), C.inkSoft));

  // Players and late-join QR
  const ty0 = 446;
  eyebrow(g, 'AT THE TABLE', 0, ty0, C.dim);
  const qr = qrImage(92);
  const listW = qr ? PW - 120 : PW;
  const shown = players.slice(0, 4);
  shown.forEach((p, k) => {
    const y = ty0 + 12 + k * 22;
    g.fillStyle = p.away ? C.faint : p.color;
    g.beginPath();
    g.arc(8, y + 8, 6, 0, Math.PI * 2);
    g.fill();
    fitText(g, p.name, 22, y + 14, F('demi', 16), p.away ? C.faint : C.ink, listW - 110);
    num(g, p.away ? 'away' : p.placed + ' placed', listW, y + 14, F('med', 14), C.dim, 'right');
  });
  if (shown.length === 1 && qr) text(g, 'Scan the code to add a friend mid-puzzle.', 22, ty0 + 56, F('med', 14), C.dim);
  if (qr) {
    g.fillStyle = '#fffdf9';
    rr(g, PW - 100, ty0 - 16, 100, 100, 10);
    g.fill();
    g.strokeStyle = C.cardEdge;
    g.stroke();
    g.drawImage(qr, PW - 96, ty0 - 12, 92, 92);
  }

  // Controls legend
  const ly = 581;
  const items = LEGENDS[legend] || LEGENDS.keys;
  items.forEach((it, k) => {
    const col = k % 2;
    const row = (k / 2) | 0;
    const x0 = col * 244;
    const y0 = ly + row * 23;
    g.font = F('demi', 14);
    const kw = g.measureText(it[0]).width + 14;
    g.fillStyle = 'rgba(74,58,40,0.08)';
    rr(g, x0, y0 - 14, kw, 20, 6);
    g.fill();
    text(g, it[0], x0 + 7, y0 + 1, F('demi', 14), C.inkSoft);
    text(g, it[1], x0 + kw + 8, y0 + 1, F('med', 14), C.dim);
  });
}

function cellFill(i: number, color: string): void {
  ctx.fillStyle = color;
  ctx.fillRect(BX + COL[i] * CELL, BY + ROW[i] * CELL, CELL, CELL);
}

function drawHighlights(actList: readonly Player[]): void {
  const solo = actList.length <= 1;
  for (const p of actList) {
    const r = p.r;
    const c = p.c;
    const b = BOXI[cellOf(p)];
    ctx.fillStyle = solo ? C.band : p.band;
    ctx.fillRect(BX, BY + r * CELL, BOARD, CELL);
    for (let rr2 = 0; rr2 < 9; rr2++) if (rr2 !== r) ctx.fillRect(BX + c * CELL, BY + rr2 * CELL, CELL, CELL);
    const br = ((b / 3) | 0) * 3;
    const bc = (b % 3) * 3;
    for (let k = 0; k < 9; k++) {
      const cr = br + ((k / 3) | 0);
      const cc = bc + (k % 3);
      if (cr !== r && cc !== c) ctx.fillRect(BX + cc * CELL, BY + cr * CELL, CELL, CELL);
    }
  }
  for (const p of actList) {
    const d = focusDigit(p);
    if (!d) continue;
    for (let i = 0; i < 81; i++) if (S.vals[i] === d) cellFill(i, solo ? C.same : withAlpha(p.color, 0.13));
  }
  if (S.check) for (let i = 0; i < 81; i++) if (S.vals[i] && !S.giv[i] && S.vals[i] !== S.sol[i]) cellFill(i, C.wrongFill);
  for (const p of actList) cellFill(cellOf(p), p.tint);
  if (S.hintFx) {
    const h = S.hintFx;
    const k = 1 - h.t / h.dur;
    if (h.cells) for (const i of h.cells) cellFill(i, 'rgba(79,132,98,' + 0.14 * k + ')');
    cellFill(h.i, 'rgba(79,132,98,' + 0.3 * k + ')');
  }
  for (const f of S.fx) {
    if (f.kind !== 'sweep') continue;
    const front = (f.t / f.dur) * 11;
    for (const i of f.cells) {
      const w = Math.max(0, 1 - Math.abs(front - dist(i, f.from)) / 2.2);
      if (w > 0) cellFill(i, 'rgba(214,170,74,' + 0.32 * w + ')');
    }
  }
  if (S.solved) {
    const front = S.victoryT * 13;
    for (let i = 0; i < 81; i++) {
      const dd = Math.hypot(ROW[i] - ROW[S.rippleFrom], COL[i] - COL[S.rippleFrom]);
      const w = Math.max(0, 1 - Math.abs(front - dd) / 2.4);
      const settle = Math.min(1, Math.max(0, (front - dd) / 6));
      const a = 0.34 * w + 0.07 * settle;
      if (a > 0.004) cellFill(i, 'rgba(79,132,98,' + a + ')');
    }
  }
}

function drawCursors(actList: readonly Player[]): void {
  const coop = actList.length > 1;
  const stack: Record<number, number | undefined> = Object.create(null);
  for (const p of actList) {
    const seat = p.seat;
    const key = p.r * 9 + p.c;
    const n = (stack[key] = (stack[key] || 0) + 1);
    const inset = 3 + (n - 1) * 5;
    const x = BX + p.dx * CELL;
    const y = BY + p.dy * CELL;
    ctx.lineWidth = 4;
    ctx.strokeStyle = p.color;
    rr(ctx, x + inset, y + inset, CELL - inset * 2, CELL - inset * 2, 7);
    ctx.stroke();
    ctx.lineWidth = 1;
    ctx.strokeStyle = 'rgba(255,253,249,0.9)';
    rr(ctx, x + inset + 2.5, y + inset + 2.5, CELL - inset * 2 - 5, CELL - inset * 2 - 5, 5);
    ctx.stroke();
    if (p.notes) {
      ctx.fillStyle = p.color;
      rr(ctx, x + CELL - inset - 20, y + CELL - inset - 13, 18, 11, 3);
      ctx.fill();
      text(ctx, 'N', x + CELL - inset - 11, y + CELL - inset - 4, F('bold', 9), '#fffaf2', 'center');
    }
    if (coop) {
      ctx.fillStyle = p.color;
      ctx.beginPath();
      ctx.arc(x + 2, y + 2, 10, 0, Math.PI * 2);
      ctx.fill();
      ctx.strokeStyle = '#fffdf9';
      ctx.lineWidth = 2;
      ctx.stroke();
      text(ctx, String(seat), x + 2, y + 7, F('bold', 12), '#fffaf2', 'center');
    }
  }
}

function drawPicker(p: Player): void {
  const pk = p.picker;
  if (!pk) return;
  const key = 54;
  const gap = 6;
  const pad = 12;
  const head = 26;
  const w = pad * 2 + key * 3 + gap * 2;
  const h = head + pad * 2 + key * 3 + gap * 3 + 40;
  const cx = BX + p.c * CELL;
  const cy = BY + p.r * CELL;
  let x = p.c < 5 ? cx + CELL + 12 : cx - 12 - w;
  let y = cy + CELL / 2 - h / 2;
  y = Math.max(BY - 6, Math.min(BY + BOARD + 6 - h, y));
  x = Math.max(12, x);
  softShadow(ctx, x, y, w, h, 16, 2.2);
  ctx.fillStyle = C.card;
  rr(ctx, x, y, w, h, 16);
  ctx.fill();
  ctx.strokeStyle = p.color;
  ctx.lineWidth = 2;
  ctx.stroke();
  tracked(ctx, p.notes ? 'NOTES' : 'PEN', x + pad + 2, y + 24, F('demi', 12), p.color);
  text(ctx, p.name, x + w - pad, y + 24, F('med', 12), C.dim, 'right');
  const i = cellOf(p);
  for (let d = 1; d <= 9; d++) {
    const kx = x + pad + ((d - 1) % 3) * (key + gap);
    const ky = y + head + pad + (((d - 1) / 3) | 0) * (key + gap);
    const sel = pk.sel === d - 1;
    const done = S.counts[d] >= 9;
    ctx.fillStyle = sel ? p.color : 'rgba(74,58,40,0.06)';
    rr(ctx, kx, ky, key, key, 11);
    ctx.fill();
    text(ctx, String(d), kx + key / 2, ky + key / 2 + 10, F('demi', 28), sel ? '#fffaf2' : done ? C.faint : C.ink, 'center');
    if (p.notes && S.notes[i] & (1 << (d - 1))) {
      ctx.fillStyle = sel ? '#fffaf2' : p.color;
      ctx.beginPath();
      ctx.arc(kx + key - 9, ky + 9, 4, 0, Math.PI * 2);
      ctx.fill();
    }
  }
  const ey = y + head + pad + 3 * (key + gap);
  const esel = pk.sel === 9;
  ctx.fillStyle = esel ? C.wrong : 'rgba(74,58,40,0.06)';
  rr(ctx, x + pad, ey, w - pad * 2, 34, 10);
  ctx.fill();
  text(ctx, 'Erase', x + w / 2, ey + 23, F('demi', 16), esel ? '#fffaf2' : C.inkSoft, 'center');
}

function drawFx(): void {
  for (const f of S.fx) {
    if (f.kind !== 'bloom') continue;
    const k = f.t / f.dur;
    const x = BX + COL[f.i] * CELL + CELL / 2;
    const y = BY + ROW[f.i] * CELL + CELL / 2;
    ctx.strokeStyle = withAlpha(f.color, 0.55 * (1 - k));
    ctx.lineWidth = 3 * (1 - k) + 1;
    ctx.beginPath();
    ctx.arc(x, y, 18 + k * 26, 0, Math.PI * 2);
    ctx.stroke();
  }
}

function drawPause(): void {
  ctx.fillStyle = 'rgba(245,239,228,0.84)';
  ctx.fillRect(0, 0, W, H);
  const w = 440;
  const h = 124 + PAUSE_ITEMS.length * 52;
  const x = (W - w) / 2;
  const y = (H - h) / 2;
  softShadow(ctx, x, y, w, h, 20, 2);
  ctx.fillStyle = C.card;
  rr(ctx, x, y, w, h, 20);
  ctx.fill();
  ctx.strokeStyle = C.cardEdge;
  ctx.lineWidth = 1;
  ctx.stroke();
  text(ctx, 'Paused', x + 36, y + 60, FS('bold', 36), C.ink);
  num(ctx, fmtTime(S.elapsed), x + w - 36, y + 58, F('demi', 20), C.dim, 'right');
  PAUSE_ITEMS.forEach((it, k) => {
    const iy = y + 84 + k * 52;
    const sel = S.pauseSel === k;
    if (sel) {
      ctx.fillStyle = 'rgba(193,98,47,0.1)';
      rr(ctx, x + 18, iy, w - 36, 44, 12);
      ctx.fill();
      ctx.fillStyle = C.accent;
      rr(ctx, x + 18, iy + 10, 4, 24, 2);
      ctx.fill();
    }
    text(ctx, it.label, x + 40, iy + 29, F('demi', 20), sel ? C.accent : C.ink);
  });
}

function victoryCopy(): { title: string; line: string } {
  const prev = S.prevBest;
  if (S.newBest) {
    return {
      title: 'A new best time',
      line: prev ? 'Previous best ' + fmtTime(prev) + '. Unassisted and quicker.' : 'Your first unassisted ' + S.diff.toLowerCase() + ' solve.',
    };
  }
  if (S.hints === 0) {
    return {
      title: 'Beautifully done',
      line: prev ? 'Solved cleanly. Your best stays at ' + fmtTime(prev) + '.' : 'Solved cleanly.',
    };
  }
  const n = S.hints === 1 ? 'one hint' : S.hints + ' hints';
  return { title: 'Puzzle solved', line: 'Solved with ' + n + '. Solve without hints to set a best time.' };
}

function drawVictory(): void {
  const k = Math.min(1, Math.max(0, (S.victoryT - 1.1) / 0.5));
  if (k <= 0) return;
  ctx.globalAlpha = k;
  ctx.fillStyle = 'rgba(245,239,228,0.72)';
  ctx.fillRect(0, 0, W, H);
  const w = 640;
  const h = 372;
  const x = (W - w) / 2;
  const y = (H - h) / 2 + (1 - k) * 18;
  softShadow(ctx, x, y, w, h, 22, 2.4);
  ctx.fillStyle = C.card;
  rr(ctx, x, y, w, h, 22);
  ctx.fill();
  ctx.strokeStyle = C.cardEdge;
  ctx.lineWidth = 1;
  ctx.stroke();
  const copy = victoryCopy();
  eyebrow(ctx, 'SOLVED  ' + S.diff.toUpperCase(), x + w / 2, y + 50, S.hints ? C.dim : C.sage, 'center');
  text(ctx, copy.title, x + w / 2, y + 106, FS('bold', 46), C.ink, 'center');
  fitText(ctx, copy.line, x + w / 2, y + 138, F('med', 17), C.inkSoft, w - 80, 'center');
  const diffBest = best[S.diff];
  const stats: readonly (readonly [string, string])[] = [
    ['TIME', fmtTime(S.elapsed)],
    ['MISTAKES', String(S.mistakes)],
    ['HINTS', String(S.hints)],
    ['BEST', diffBest ? fmtTime(diffBest) : '--'],
  ];
  stats.forEach((s, i) => {
    const sx = x + 86 + i * 156;
    eyebrow(ctx, s[0], sx, y + 188, C.dim, 'center');
    const col = (i === 0 || i === 3) && S.newBest ? C.sage : C.ink;
    num(ctx, s[1], sx, y + 224, F('demi', 30), col, 'center');
  });
  const bw = 250;
  const bh = 56;
  const b1 = x + w / 2 - bw - 10;
  const b2 = x + w / 2 + 10;
  const byy = y + h - 104;
  ctx.fillStyle = C.ink;
  rr(ctx, b1, byy, bw, bh, 14);
  ctx.fill();
  text(ctx, 'New puzzle', b1 + bw / 2, byy + 36, F('demi', 21), '#fffaf2', 'center');
  ctx.fillStyle = 'rgba(74,58,40,0.08)';
  rr(ctx, b2, byy, bw, bh, 14);
  ctx.fill();
  text(ctx, 'Back to lobby', b2 + bw / 2, byy + 36, F('demi', 21), C.ink, 'center');
  const hint: readonly [string, string] =
    S.lastInput === 'keys'
      ? ['Enter', 'Esc']
      : S.lastInput === 'remote'
        ? ['Select', 'Menu']
        : S.lastInput === 'phone'
          ? ['Tap on your phone', 'Tap on your phone']
          : ['A', 'B'];
  text(ctx, hint[0], b1 + bw / 2, byy + bh + 24, F('demi', 13), C.dim, 'center');
  text(ctx, hint[1], b2 + bw / 2, byy + bh + 24, F('demi', 13), C.dim, 'center');
  ctx.globalAlpha = 1;
}

function renderGame(now: number): void {
  ctx.drawImage(gameBg.c, 0, 0);
  const actList = activePlayers();
  const host: Player | undefined = players[0];
  let focusMask = 0;
  for (const p of actList) {
    const d = focusDigit(p);
    if (d) focusMask |= 1 << (d - 1);
  }
  if (!S.composing) drawHighlights(actList);
  ctx.drawImage(gridLayer.c, BX - 4, BY - 4);
  if (S.composing) {
    const a = 0.5 + 0.4 * Math.sin(now / 300);
    text(ctx, 'Composing a fresh puzzle', BX + BOARD / 2, BY + BOARD / 2, FS('demi', 30), withAlpha(C.inkSoft, a), 'center');
    text(ctx, 'Exactly one solution, checked as it is carved.', BX + BOARD / 2, BY + BOARD / 2 + 34, F('med', 16), C.dim, 'center');
  } else {
    refreshDigits(focusMask);
    ctx.drawImage(digitLayer.c, BX, BY);
    if (!S.solved) drawCursors(actList);
    drawFx();
    if (!S.solved && !S.paused) for (const p of actList) if (p.picker) drawPicker(p);
  }
  const legend: InputKind = S.lastInput === 'phone' && host && !host.remote ? 'keys' : S.lastInput;
  const sig = [
    Math.floor(S.elapsed / 1000),
    S.mistakes,
    S.hints,
    S.ver,
    host ? focusDigit(host) : 0,
    host && host.notes,
    S.msgId,
    players.map((p) => p.name + p.placed + p.away).join(','),
    legend,
    S.diff,
    S.check,
    S.autoClean,
  ].join('|');
  if (sig !== panelSig) {
    panelSig = sig;
    drawPanel(host, legend);
  }
  ctx.drawImage(panelLayer.c, PX, PY);
  if (S.msgFlash > 0) {
    ctx.fillStyle = withAlpha(C.card, S.msgFlash * 0.9);
    ctx.fillRect(PX + 8, PY + 330, PW - 16, 82);
  }
  if (S.paused) drawPause();
  if (S.solved) drawVictory();
}

// ---------------------------------------------------------------------------
// Update
// ---------------------------------------------------------------------------
function updateGame(dt: number): void {
  if (S.composing) {
    const puz = pregen(S.diff, 40, 10);
    if (puz) {
      takePuzzle(S.diff);
      S.composing = false;
      freshBoard(puz);
      chime('start');
    }
    return;
  }
  if (!S.paused && !S.solved) S.elapsed += dt * 1000;
  if (S.solved) S.victoryT += dt;
  const ease = 1 - Math.exp(-dt * 24);
  for (const p of players) {
    if (Math.abs(p.c - p.dx) > 2 || Math.abs(p.r - p.dy) > 2) {
      p.dx = p.c;
      p.dy = p.r;
    }
    p.dx += (p.c - p.dx) * ease;
    p.dy += (p.r - p.dy) * ease;
  }
  for (let k = S.fx.length - 1; k >= 0; k--) {
    S.fx[k].t += dt;
    if (S.fx[k].t >= S.fx[k].dur) S.fx.splice(k, 1);
  }
  if (S.hintFx) {
    S.hintFx.t += dt;
    if (S.hintFx.t >= S.hintFx.dur) S.hintFx = null;
  }
  if (S.msgFlash > 0) S.msgFlash = Math.max(0, S.msgFlash - dt * 4);
  pregen(S.diff, 2, 1.5);
  S.saveT -= dt;
  if (S.saveDirty && S.saveT <= 0) {
    S.saveDirty = false;
    S.saveT = 1;
    saveGame();
  }
  for (const p of players) syncPhone(p);
}

function syncPhone(p: Player): void {
  if (!p.remote || p.away) return;
  const sig = S.counts.join(',') + (p.notes ? 'n' : 'p');
  if (sig === p.phoneSig) return;
  p.phoneSig = sig;
  const patch: Record<string, Record<string, unknown>> = {
    notes: { sublabel: p.notes ? 'ON' : 'OFF', color: p.notes ? 'gold' : 'dark' },
  };
  for (let d = 1; d <= 9; d++) {
    const rem = Math.max(0, 9 - S.counts[d]);
    patch['d' + d] = { sublabel: rem ? rem + ' left' : 'done' };
  }
  try {
    CouchKit.sendToPad(p.pad, { couchPatch: patch });
  } catch {
    /* best-effort */
  }
}

// ---------------------------------------------------------------------------
// Input
// ---------------------------------------------------------------------------
// Fresh presses wrap around the board; held auto-repeat stops cleanly at the edge.
function move(p: Player, dr: number, dc: number, repeat: boolean): void {
  if (p.picker) {
    if (repeat) return;
    const pk = p.picker;
    if (pk.sel === 9) {
      if (dr < 0) pk.sel = 7;
      else if (dr > 0) pk.sel = 1;
    } else {
      let r = (pk.sel / 3) | 0;
      let c = pk.sel % 3;
      if (dc) c = (c + dc + 3) % 3;
      if (dr) {
        r += dr;
        if (r > 2 || r < 0) {
          pk.sel = 9;
          chime('tick');
          return;
        }
      }
      pk.sel = r * 3 + c;
    }
    chime('tick');
    return;
  }
  const r = p.r + dr;
  const c = p.c + dc;
  if (repeat && (r < 0 || r > 8 || c < 0 || c > 8)) return;
  p.r = (r + 9) % 9;
  p.c = (c + 9) % 9;
  chime('tick');
}

// Picker opens on the cell's value, else the digit you were working with (if still open and not
// ruled out by your notes), else your first note, else the center 5, else the first open digit.
function pickerDefault(p: Player, i: number): number {
  if (S.vals[i]) return S.vals[i];
  if (p.notes) return p.last;
  const notes = S.notes[i];
  const open = (d: number): boolean => S.counts[d] < 9;
  if (open(p.last) && (!notes || !!(notes & (1 << (p.last - 1))))) return p.last;
  for (let d = 1; d <= 9; d++) if (notes & (1 << (d - 1)) && open(d)) return d;
  if (open(5)) return 5;
  for (let d = 1; d <= 9; d++) if (open(d)) return d;
  return 5;
}

// L2 / R2: step through digits in the open picker, or pick a digit to scan the board for.
function cycleDigit(p: Player, dir: -1 | 1): void {
  if (p.picker) {
    const from = p.picker.sel === 9 ? (dir > 0 ? -1 : 9) : p.picker.sel;
    p.picker.sel = (from + dir + 9) % 9;
    chime('tick');
    return;
  }
  if (!canEdit()) return;
  let d = p.scan || !S.vals[cellOf(p)] ? p.last : S.vals[cellOf(p)];
  for (let k = 0; k < 9; k++) {
    d = ((d - 1 + dir + 9) % 9) + 1;
    if (S.counts[d] < 9) break;
  }
  p.last = d;
  p.scan = true;
  chime('tick');
}

function pressA(p: Player): void {
  if (p.picker) {
    const sel = p.picker.sel;
    if (sel === 9) {
      p.picker = null;
      erase(p);
      return;
    }
    placeDigit(p, sel + 1);
    if (!p.notes) p.picker = null;
    return;
  }
  if (!canEdit()) return;
  const i = cellOf(p);
  if (S.giv[i]) {
    chime('nope');
    return;
  }
  p.picker = { sel: pickerDefault(p, i) - 1 };
  chime('menu');
}

function pressB(p: Player): void {
  if (p.picker) {
    p.picker = null;
    chime('menu');
    return;
  }
  const i = cellOf(p);
  if (p.scan && !S.vals[i] && !S.notes[i]) {
    p.scan = false;
    chime('menu');
    return;
  }
  erase(p);
}

function toggleNotes(p: Player): void {
  if (!canEdit()) return;
  p.notes = !p.notes;
  chime('notes', p.notes);
}

function openPause(): void {
  if (S.mode !== 'play' || S.solved || S.composing) return;
  S.paused = true;
  S.pauseSel = 0;
  for (const p of players) p.picker = null;
  chime('menu');
}

function pauseAction(id: PauseActionId, p: Player): void {
  S.paused = false;
  chime('menu');
  if (id === 'hint') smartHint(p);
  else if (id === 'undo') undoRedo(-1);
  else if (id === 'redo') undoRedo(1);
  else if (id === 'new') {
    removeKey(KEYS.save);
    startPuzzle();
  } else if (id === 'restart') restartPuzzle();
  else if (id === 'lobby') openLobby();
}

function victoryAction(newPuzzle: boolean): void {
  if (S.victoryT < 1.2) return;
  if (newPuzzle) startPuzzle();
  else openLobby();
}

// One action vocabulary for keyboard, controllers and phones.
function act(p: Player | null | undefined, a: GameAction, repeat = false): void {
  if (S.mode !== 'play' || !p) return;
  if (S.solved) {
    if (repeat) return;
    if (a === 'a' || a === 'again') victoryAction(true);
    else if (a === 'b' || a === 'menu' || a === 'lobby') victoryAction(false);
    return;
  }
  if (S.paused) {
    if (repeat && a !== 'up' && a !== 'down') return;
    if (a === 'up' || a === 'down') {
      S.pauseSel = (S.pauseSel + (a === 'up' ? -1 : 1) + PAUSE_ITEMS.length) % PAUSE_ITEMS.length;
      chime('menu');
    } else if (a === 'a') {
      pauseAction(PAUSE_ITEMS[S.pauseSel].id, p);
    } else if (a === 'b' || a === 'menu') {
      S.paused = false;
      chime('menu');
    }
    return;
  }
  if (S.composing) return;
  switch (a) {
    case 'up':
      move(p, -1, 0, repeat);
      break;
    case 'down':
      move(p, 1, 0, repeat);
      break;
    case 'left':
      move(p, 0, -1, repeat);
      break;
    case 'right':
      move(p, 0, 1, repeat);
      break;
    case 'prevDigit':
      cycleDigit(p, -1);
      break;
    case 'nextDigit':
      cycleDigit(p, 1);
      break;
    case 'a':
      pressA(p);
      break;
    case 'b':
      pressB(p);
      break;
    case 'notes':
      toggleNotes(p);
      break;
    case 'erase':
      p.picker = null;
      erase(p);
      break;
    case 'hint':
      smartHint(p);
      break;
    case 'undo':
      undoRedo(-1);
      break;
    case 'redo':
      undoRedo(1);
      break;
    case 'menu':
      if (p.picker) {
        p.picker = null;
        chime('menu');
      } else {
        openPause();
      }
      break;
    default:
      if (/^d[1-9]$/.test(a)) {
        p.picker = null;
        placeDigit(p, +a.charAt(1));
      } else if (/^n[1-9]$/.test(a)) {
        const was = p.notes;
        p.notes = true;
        p.picker = null;
        placeDigit(p, +a.charAt(1));
        p.notes = was;
      }
      break;
  }
}

const KEY_DIRS: Record<string, Direction | undefined> = {
  ArrowUp: 'up',
  ArrowDown: 'down',
  ArrowLeft: 'left',
  ArrowRight: 'right',
  KeyW: 'up',
  KeyS: 'down',
  KeyA: 'left',
  KeyD: 'right',
};
addEventListener('keydown', (e: KeyboardEvent) => {
  const code = e.code || e.key || '';
  if (S.mode === 'lobby') {
    const d = KEY_DIRS[code];
    if (d) lobbyInput(d);
    else if (code === 'Enter' || code === 'Space' || code === 'NumpadEnter') lobbyInput('select');
    return;
  }
  S.lastInput = 'keys';
  const p = players[0];
  if (!p) return;
  const dir = KEY_DIRS[code];
  if (dir) {
    act(p, dir, !!e.repeat);
    return;
  }
  const dm = /^(?:Digit|Numpad)([0-9])$/.exec(code);
  if (dm) {
    const d = +dm[1];
    if (d === 0) act(p, 'erase');
    else act(p, ((e.shiftKey ? 'n' : 'd') + d) as DigitAction | NoteDigitAction);
    return;
  }
  switch (code) {
    case 'Enter':
    case 'Space':
    case 'NumpadEnter':
      act(p, 'a');
      break;
    case 'Escape':
      act(p, S.paused || S.solved || p.picker ? 'b' : 'menu');
      break;
    case 'Backspace':
    case 'Delete':
      act(p, 'erase');
      break;
    case 'KeyN':
      act(p, 'notes');
      break;
    case 'KeyH':
      act(p, 'hint');
      break;
    case 'KeyZ':
      act(p, e.shiftKey ? 'redo' : 'undo');
      break;
    case 'KeyY':
      act(p, 'redo');
      break;
    case 'KeyP':
      act(p, 'menu');
      break;
    case 'BracketLeft':
      act(p, 'prevDigit');
      break;
    case 'BracketRight':
      act(p, 'nextDigit');
      break;
    default:
      break;
  }
});

// Browser pointer support for the paper lobby and 9x9 board (skipped on tvOS JSC where canvas has no DOM events).
if (typeof canvas.addEventListener === 'function' && typeof canvas.getBoundingClientRect === 'function') {
  const LOBBY_SX = 72;
  const LOBBY_SY = 300;
  const LOBBY_SW = 560;
  const LOBBY_BH = 70;
  const LOBBY_VX = LOBBY_SX + LOBBY_SW - 140;

  const canvasPoint = (e: PointerEvent): { x: number; y: number } | null => {
    const rect = canvas.getBoundingClientRect();
    if (!rect.width || !rect.height) return null;
    return {
      x: ((e.clientX - rect.left) / rect.width) * W,
      y: ((e.clientY - rect.top) / rect.height) * H,
    };
  };

  const lobbyHit = (pt: { x: number; y: number }): { kind: 'start' } | { kind: 'row'; index: number } | null => {
    const rows = lobbyKeys.length;
    const rowH = rows > 3 ? 58 : 66;
    const by = LOBBY_SY + 16 + rows * rowH + 8;
    if (pt.x >= LOBBY_SX + 18 && pt.x <= LOBBY_SX + LOBBY_SW - 18 && pt.y >= by && pt.y <= by + LOBBY_BH) {
      return { kind: 'start' };
    }
    if (pt.x >= LOBBY_SX + 12 && pt.x <= LOBBY_SX + LOBBY_SW - 12) {
      for (let k = 0; k < rows; k++) {
        const y = LOBBY_SY + 16 + k * rowH;
        if (pt.y >= y && pt.y <= y + rowH - 8) return { kind: 'row', index: k };
      }
    }
    return null;
  };

  const setCursor = (value: string): void => {
    if (canvas.style) canvas.style.cursor = value;
  };

  canvas.addEventListener('pointermove', (e: PointerEvent) => {
    const pt = canvasPoint(e);
    if (!pt) return;
    if (S.mode === 'lobby' && lobbyOpen()) {
      setCursor(lobbyHit(pt) ? 'pointer' : '');
      return;
    }
    if (S.mode === 'play' && !S.paused && !S.solved && !S.composing) {
      const overBoard = pt.x >= BX && pt.x < BX + BOARD && pt.y >= BY && pt.y < BY + BOARD;
      setCursor(overBoard ? 'pointer' : '');
      return;
    }
    setCursor('');
  });

  canvas.addEventListener('pointerdown', (e: PointerEvent) => {
    const pt = canvasPoint(e);
    if (!pt) return;
    if (S.mode === 'lobby' && lobby && lobbyOpen()) {
      const hit = lobbyHit(pt);
      if (!hit) return;
      if (hit.kind === 'start') {
        while (lobbySel < lobbyKeys.length) lobbyInput('down');
        setCursor('');
        lobbyInput('select');
      } else {
        while (lobbySel < hit.index) lobbyInput('down');
        while (lobbySel > hit.index) lobbyInput('up');
        lobbyInput(pt.x < LOBBY_VX ? 'left' : 'right');
        chime('tick');
      }
      return;
    }
    if (S.mode === 'play' && !S.paused && !S.solved && !S.composing) {
      if (pt.x >= BX && pt.x < BX + BOARD && pt.y >= BY && pt.y < BY + BOARD) {
        const p = players[0];
        if (!p) return;
        const c = Math.floor((pt.x - BX) / CELL);
        const r = Math.floor((pt.y - BY) / CELL);
        if (r >= 0 && r < 9 && c >= 0 && c < 9) {
          S.lastInput = 'keys';
          p.picker = null;
          p.r = r;
          p.c = c;
          chime('tick');
        }
      }
    }
  });
}

const PHONE_ACTIONS: ReadonlySet<string> = new Set(['notes', 'erase', 'undo', 'redo', 'hint', 'again', 'lobby']);
function isPhoneAction(a: string): a is GameAction {
  return PHONE_ACTIONS.has(a) || /^d[1-9]$/.test(a);
}

CouchKit.onPadMessage((slot: number, data: unknown) => {
  if (!isRecord(data) || typeof data.a !== 'string' || data.couchLobby != null) return;
  if (S.mode !== 'play') return;
  const p = playerForPad(slot, true);
  if (!p) return;
  p.away = false;
  S.lastInput = 'phone';
  const a = data.a;
  if (isPhoneAction(a)) act(p, a);
});

const padPrev: Record<number, boolean[] | undefined> = Object.create(null);
const padRep: Record<number, PadRepeatState | undefined> = Object.create(null);
// W3C standard mapping: 0 A, 1 B, 2 X, 3 Y, 4 L1, 5 R1, 6 L2, 7 R2, 8 View, 9 Menu. Siri Remote: 0 Select, 2 Play, 9 Menu.
const BUTTON_ACTIONS: Partial<Record<number, GameAction>> = {
  0: 'a',
  1: 'b',
  2: 'notes',
  3: 'hint',
  4: 'undo',
  5: 'redo',
  6: 'prevDigit',
  7: 'nextDigit',
  8: 'menu',
  9: 'menu',
};
const AXIS_OF: Record<Direction, 'x' | 'y'> = { left: 'x', right: 'x', up: 'y', down: 'y' };

function padDir(gp: CouchGamepad, rep: PadRepeatState): PadDirResult | null {
  const b = gp.buttons;
  if (b[12] && b[12].pressed) return { dir: 'up', stick: false };
  if (b[13] && b[13].pressed) return { dir: 'down', stick: false };
  if (b[14] && b[14].pressed) return { dir: 'left', stick: false };
  if (b[15] && b[15].pressed) return { dir: 'right', stick: false };
  if (gp.isMicroGamepad) return null;
  const ax = gp.axes[0] || 0;
  const ay = gp.axes[1] || 0;
  const mx = Math.abs(ax);
  const my = Math.abs(ay);
  const heldAxis = rep.stick && rep.dir ? AXIS_OF[rep.dir] : null;
  if (Math.max(mx, my) < (heldAxis ? NAV.release : NAV.deadzone)) return null;
  let horiz = mx > my;
  if (heldAxis === 'x' && mx >= NAV.release && my < mx * NAV.sticky) horiz = true;
  else if (heldAxis === 'y' && my >= NAV.release && mx < my * NAV.sticky) horiz = false;
  return { dir: horiz ? (ax > 0 ? 'right' : 'left') : ay > 0 ? 'down' : 'up', stick: true };
}

function pollPads(dt: number): (Gamepad | null)[] {
  const pads = typeof navigator !== 'undefined' && navigator.getGamepads ? navigator.getGamepads() : [];
  const seen: Record<number, boolean | undefined> = Object.create(null);
  for (let s = 0; s < pads.length; s++) {
    const gp = pads[s];
    if (!gp || !gp.connected) continue;
    seen[gp.index] = true;
    const prev = padPrev[gp.index] || (padPrev[gp.index] = new Array<boolean>(17).fill(false));
    const rep = padRep[gp.index] || (padRep[gp.index] = { dir: null, stick: false, t: 0 });
    const got = padDir(gp, rep);
    const dir = got ? got.dir : null;
    let emit: Direction | null = null;
    let repeat = false;
    if (gp.isMicroGamepad) {
      // Siri Remote D-pad bits are already one-frame swipe or click pulses: every pulse is one step.
      emit = dir;
      rep.dir = dir;
      rep.stick = false;
    } else if (dir !== rep.dir) {
      rep.dir = dir;
      rep.stick = !!(got && got.stick);
      rep.t = -NAV.das;
      emit = dir;
    } else if (dir) {
      rep.t += dt;
      if (rep.t >= 0) {
        rep.t = Math.min(rep.t, NAV.arr) - NAV.arr;
        emit = dir;
        repeat = true;
      }
    }
    const edges: number[] = [];
    for (let b = 0; b < 17; b++) {
      const on = !!(gp.buttons[b] && gp.buttons[b].pressed);
      if (on && !prev[b] && b < 12) edges.push(b);
      prev[b] = on;
    }
    if (S.mode === 'lobby') {
      if (emit && !repeat) lobbyInput(emit);
      if (edges.indexOf(0) >= 0) lobbyInput('select');
      continue;
    }
    const p = playerForPad(gp.index, gp.remote);
    if (!p) continue;
    p.away = false;
    if (!emit && !edges.length) continue;
    S.lastInput = gp.remote ? 'phone' : gp.isMicroGamepad ? 'remote' : 'pad';
    if (emit) act(p, emit, repeat);
    for (const b of edges) {
      const buttonAct = BUTTON_ACTIONS[b];
      if (buttonAct) act(p, buttonAct);
    }
  }
  if (S.mode === 'play') for (const p of players) if (p.pad >= 0) p.away = !seen[p.pad];
  return pads;
}

// ---------------------------------------------------------------------------
// Phone controller layout
// ---------------------------------------------------------------------------
const digitItem = (d: number): CouchPadButtonItem => ({
  id: 'd' + d,
  label: String(d),
  sublabel: '',
  action: 'd' + d,
  color: 'dark',
});
const PAD_SPEC = {
  title: 'Couch Sudoku',
  orientation: 'portrait',
  initialPhase: 'lobby',
  phases: {
    lobby: {
      center: {
        type: 'lobby',
        id: 'lobby',
        title: 'Couch Sudoku',
        subtitle: 'One shared board, your own cursor',
        namePlaceholder: 'Your name',
      },
    },
    play: {
      center: [
        { type: 'buttons', id: 'row1', layout: 'row', items: [1, 2, 3].map(digitItem) },
        { type: 'buttons', id: 'row2', layout: 'row', items: [4, 5, 6].map(digitItem) },
        { type: 'buttons', id: 'row3', layout: 'row', items: [7, 8, 9].map(digitItem) },
      ],
      left: { type: 'dpad', id: 'dpad' },
      right: {
        type: 'buttons',
        id: 'tools',
        layout: 'grid-2x2',
        items: [
          { id: 'notes', label: 'Notes', sublabel: 'OFF', action: 'notes', color: 'dark' },
          { id: 'erase', label: 'Erase', action: 'erase', color: 'red' },
          { id: 'undo', label: 'Undo', action: 'undo', color: 'blue' },
          { id: 'hint', label: 'Hint', action: 'hint', color: 'green' },
        ],
      },
    },
    done: {
      center: [
        { type: 'text', id: 'doneText', size: 'lg', text: 'Puzzle solved' },
        {
          type: 'buttons',
          id: 'doneActions',
          layout: 'stack',
          items: [
            { id: 'again', label: 'New puzzle', action: 'again', color: 'green' },
            { id: 'toLobby', label: 'Back to lobby', action: 'lobby', color: 'dark' },
          ],
        },
      ],
    },
  },
} satisfies CouchPadLayoutSpec;
CouchKit.setPadLayout(PAD_SPEC);

// ---------------------------------------------------------------------------
// Main loop
// ---------------------------------------------------------------------------
openLobby();
let lastMs = 0;
function frame(now: number): void {
  const dt = lastMs > 0 ? Math.min(0.1, Math.max(0, (now - lastMs) / 1000)) : 1 / 60;
  lastMs = now;
  sfxTick(dt);
  const pads = pollPads(dt);
  if (S.mode === 'lobby' && lobby && lobbyOpen()) {
    try {
      lobby.update(pads);
    } catch {
      /* lobby sync is best-effort */
    }
    const st = lobby.state;
    const want = st.settings.puzzle === 'Resume' ? null : st.settings.diff;
    if (isDifficulty(want)) pregen(want, 4, 3);
    renderLobby(now);
  } else {
    updateGame(dt);
    renderGame(now);
  }
  requestAnimationFrame(frame);
}
requestAnimationFrame(frame);
