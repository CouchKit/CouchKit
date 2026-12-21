/// <reference path="../../Sources/CouchKit/Resources/couchkit.d.ts" />
export {};

// CouchShowcase: CouchKit feature showcase and real-hardware stress lab.
// Four pages: Canvas2D gallery, controllers + live pad layouts, audio/foley/haptics, and a
// hardware stress lab (BunnyMark, pure RGB bars, Siri Remote counters, perf HUD).
// Pure Canvas2D + CouchKit.* APIs, zero external assets.

// ------------------------------------------------------------------ types
interface Rect {
  readonly x: number;
  readonly y: number;
  readonly w: number;
  readonly h: number;
}

interface Point {
  x: number;
  y: number;
}

type InputStyle = CouchPadStyle | 'kbd';
type FocusZone = 'tabs' | 'content';

type InputAction =
  | 'left'
  | 'right'
  | 'up'
  | 'down'
  | 'select'
  | 'back'
  | 'alt'
  | 'reset'
  | 'music'
  | 'page0'
  | 'page1'
  | 'page2'
  | 'page3'
  | 'pagePrev'
  | 'pageNext';

interface ShowcasePageInfo {
  readonly short: string;
  readonly title: string;
}

interface ShowcaseState {
  page: number;
  zone: FocusZone;
  t: number;
  style: InputStyle;
  focus: [number, number, number, number];
  pageFlash: number;
}

interface PaletteDef {
  readonly name: string;
  readonly stops: readonly [string, string, string];
}

interface DashDef {
  readonly name: string;
  readonly seg: number[];
}

interface ShadowTintDef {
  readonly name: string;
  readonly color: string;
}

interface BlendPanelDef {
  readonly op: GlobalCompositeOperation;
  readonly paper: string;
  readonly set: 'rgb' | 'cmy';
}

interface PatternTileDef {
  readonly name: string;
  readonly size: number;
  readonly paint: (g: CanvasRenderingContext2D) => void;
}

interface HitDotState {
  x: number;
  y: number;
  vx: number;
  vy: number;
  manual: number;
  trail: number[];
}

interface GalleryState {
  palette: number;
  dash: number;
  shadow: number;
  blendAnim: boolean;
  pattern: number;
  steer: boolean;
  frost: boolean;
  snapIndex: number;
  snapAge: number;
  dot: HitDotState;
  grads: CanvasGradient[];
  patterns: (CanvasPattern | null)[];
  star: Path2D;
  starCenter: Point;
  inside: boolean;
}

interface GalleryCard {
  readonly title: string;
  readonly api: string;
  readonly hint: string;
  readonly label: () => string;
  readonly act: () => void;
  readonly draw: (a: Rect, t: number) => void;
  readonly chrome?: (g: CanvasRenderingContext2D, a: Rect) => void;
}

interface SpriteCache {
  wheel: HTMLCanvasElement;
  dot: HTMLCanvasElement;
  dotHot: HTMLCanvasElement;
  rgb: HTMLCanvasElement[];
  cmy: HTMLCanvasElement[];
  blobs: HTMLCanvasElement[];
  leds: HTMLCanvasElement;
  scope: HTMLCanvasElement;
  bunnies: HTMLCanvasElement[];
  glowLayers: HTMLCanvasElement[];
}

type SnapshotImage = HTMLImageElement | CouchImage;

interface SnapshotEntry {
  readonly url: string;
  readonly img: SnapshotImage | null;
  readonly bytes: number;
}

interface SnapshotState {
  cache: (SnapshotEntry | undefined)[];
  src: HTMLCanvasElement | null;
  current: SnapshotEntry | null;
  bytes: number;
}

interface FrostState {
  small: HTMLCanvasElement | null;
  scene: HTMLCanvasElement | null;
  backdrop: HTMLCanvasElement | null;
  readonly scale: number;
  panel: Rect;
}

interface PadPreset {
  readonly phase: string;
  readonly name: string;
  readonly detail: string;
  readonly orientation: CouchPadOrientation;
  readonly widgets: CouchPadWidget[];
}

interface PadLogEntry {
  readonly slot: number;
  readonly text: string;
  readonly at: number;
}

interface PadsState {
  active: number;
  log: PadLogEntry[];
  qr: HTMLCanvasElement | null;
  url: string;
  urlPoll: number;
  appliedAt: number;
}

interface PadActionMessage {
  a?: unknown;
  choice?: unknown;
}

interface BadgeStyleRow {
  readonly style: CouchPadStyle;
  readonly name: string;
  readonly buttons: readonly CouchPadButton[];
}

type HapticPresetName = 'light' | 'medium' | 'heavy' | 'success' | 'error';
type SoundItemKind = 'foley' | 'music' | 'duck' | 'synth' | 'haptic';

interface SoundItemDef {
  readonly label: string;
  readonly api: string;
  readonly run: () => void;
  readonly kind: SoundItemKind;
}

interface SoundItem extends SoundItemDef {
  col: number;
  row: number;
  flash: number;
}

interface SoundColumn {
  readonly title: string;
  readonly sub: string;
  readonly color: string;
  readonly items: SoundItem[];
}

interface HapticRing {
  readonly at: number;
  readonly s: number;
  readonly kind: HapticPresetName;
}

interface AudioState {
  music: boolean;
  duckAt: number;
  rings: HapticRing[];
  meter: number[];
}

type LabModeId = 'cached' | 'heavy' | 'swarm' | 'overdraw';

interface LabModeDef {
  readonly id: LabModeId;
  readonly label: string;
  readonly unit: string;
  readonly steps: readonly number[];
  readonly desc: string;
  readonly color: string;
}

interface RgbBarDef {
  readonly label: string;
  readonly color: string;
}

interface SiriKeyDef {
  readonly b: number;
  readonly label: string;
}

interface LabAxesState {
  x: number;
  y: number;
  id: string;
  trail: number[];
}

interface LabState {
  mode: number;
  step: number;
  heavy: boolean;
  readonly x: Float32Array;
  readonly y: Float32Array;
  readonly vx: Float32Array;
  readonly vy: Float32Array;
  readonly c: Uint8Array;
  readonly counts: Record<number, number>;
  readonly flash: Record<number, number>;
  readonly axes: LabAxesState;
  readonly frameMs: Float32Array;
  readonly workMs: Float32Array;
  head: number;
  fpsEma: number;
  lastWork: number;
}

interface PerfSnapshot {
  readonly p: CouchPerfMetrics;
  readonly native: boolean;
}

interface PageHint {
  readonly pad: CouchPadButton | null;
  readonly key: string;
  readonly text: string;
}

interface ChromeCache {
  canvases: (HTMLCanvasElement | undefined)[];
  styles: (InputStyle | undefined)[];
  dirty: boolean;
}

type PageChromeFn = (g: CanvasRenderingContext2D) => void;
type PageInputFn = (a: InputAction, source?: InputStyle) => void;
type PageUpdateFn = (dt: number, list: (Gamepad | null)[]) => void;
type PageDrawFn = (t: number, list: (Gamepad | null)[]) => void;

interface ShowcaseDebugAPI {
  setPage(p: number): void;
  readonly page: number;
  act(a: InputAction): void;
  readonly lab: LabState;
  readonly gal: GalleryState;
}

// ------------------------------------------------------------------ canvas boot
function get2d(c: HTMLCanvasElement): CanvasRenderingContext2D {
  const g = c.getContext('2d');
  if (!g) throw new Error('2D canvas context unavailable');
  return g;
}

const canvas = CouchKit.canvas;
const ctx = get2d(canvas);
const W = 1280;
const H = 720;
const TAU = Math.PI * 2;
ctx.imageSmoothingEnabled = true;

// ------------------------------------------------------------------ palette & type
const C = {
  ink: '#06080d',
  panel: '#0e1420',
  well: '#090d16',
  text: '#eef2f8',
  dim: '#8d97ab',
  faint: '#566078',
  line: 'rgba(255,255,255,0.08)',
  mint: '#7cf0c8',
  gold: '#ffcf5a',
  pink: '#ff6fa8',
  blue: '#5cb8ff',
  violet: '#a98bff',
  red: '#ff5d5d',
  green: '#58e07c',
} as const;

const SANS = 'Helvetica Neue, sans-serif';
const MONO = 'Menlo, monospace';
const font = (px: number, bold?: boolean, mono?: boolean): string =>
  (bold ? 'bold ' : '') + px + 'px ' + (mono ? MONO : SANS);

// ------------------------------------------------------------------ helpers
const clamp = (v: number, a: number, b: number): number => (v < a ? a : v > b ? b : v);
const lerp = (a: number, b: number, p: number): number => a + (b - a) * p;
const smooth = (p: number): number => p * p * (3 - 2 * p);
let seed = 20261205;
const rnd = (): number => {
  seed = (Math.imul(seed, 1664525) + 1013904223) >>> 0;
  return seed / 4294967296;
};

function makeCanvas(
  w: number,
  h: number,
  draw?: (g: CanvasRenderingContext2D, c: HTMLCanvasElement) => void,
): HTMLCanvasElement {
  const c = document.createElement('canvas');
  c.width = w;
  c.height = h;
  const g = get2d(c);
  g.imageSmoothingEnabled = true;
  if (draw) draw(g, c);
  return c;
}

function freeCanvas(c: HTMLCanvasElement | null | undefined): void {
  if (!c) return;
  c.width = 0;
  c.height = 0;
}

function rr(
  g: CanvasRenderingContext2D,
  x: number,
  y: number,
  w: number,
  h: number,
  r: number | number[],
): void {
  g.beginPath();
  g.roundRect(x, y, w, h, r);
}

function starPath(
  p: CanvasRenderingContext2D | Path2D,
  cx: number,
  cy: number,
  outer: number,
  inner: number,
  points: number,
  rot: number,
): void {
  for (let i = 0; i < points * 2; i++) {
    const r = i % 2 === 0 ? outer : inner;
    const a = rot + (i * Math.PI) / points;
    const x = cx + Math.cos(a) * r;
    const y = cy + Math.sin(a) * r;
    if (i === 0) p.moveTo(x, y);
    else p.lineTo(x, y);
  }
  p.closePath();
}

function panel(
  g: CanvasRenderingContext2D,
  x: number,
  y: number,
  w: number,
  h: number,
  title?: string | null,
  sub?: string | null,
): void {
  g.save();
  g.shadowColor = 'rgba(0,0,0,0.6)';
  g.shadowBlur = 22;
  g.shadowOffsetY = 8;
  rr(g, x, y, w, h, 14);
  g.fillStyle = C.panel;
  g.fill();
  g.restore();
  const sheen = g.createLinearGradient(0, y, 0, y + h);
  sheen.addColorStop(0, 'rgba(255,255,255,0.05)');
  sheen.addColorStop(0.35, 'rgba(255,255,255,0)');
  rr(g, x, y, w, h, 14);
  g.fillStyle = sheen;
  g.fill();
  rr(g, x + 0.5, y + 0.5, w - 1, h - 1, 14);
  g.strokeStyle = 'rgba(255,255,255,0.08)';
  g.lineWidth = 1;
  g.stroke();
  if (title) {
    g.fillStyle = C.text;
    g.font = font(15, true);
    g.textAlign = 'left';
    g.textBaseline = 'alphabetic';
    g.fillText(title, x + 16, y + 28);
  }
  if (sub) {
    g.fillStyle = C.faint;
    g.font = font(11, false, true);
    g.fillText(sub, x + 16, y + 46, w - 32);
  }
}

function well(
  g: CanvasRenderingContext2D,
  x: number,
  y: number,
  w: number,
  h: number,
  r?: number,
  fill?: string,
): void {
  rr(g, x, y, w, h, r || 10);
  g.fillStyle = fill || C.well;
  g.fill();
  rr(g, x + 0.5, y + 0.5, w - 1, h - 1, r || 10);
  g.strokeStyle = 'rgba(255,255,255,0.05)';
  g.lineWidth = 1;
  g.stroke();
}

function keycap(g: CanvasRenderingContext2D, x: number, y: number, label: string): number {
  g.font = font(11, true);
  const w = Math.max(22, g.measureText(label).width + 12);
  rr(g, x, y - 10, w, 20, 5);
  g.fillStyle = '#1c2434';
  g.fill();
  g.strokeStyle = 'rgba(255,255,255,0.2)';
  g.lineWidth = 1;
  g.stroke();
  g.fillStyle = C.text;
  g.textAlign = 'center';
  g.textBaseline = 'middle';
  g.fillText(label, x + w / 2, y + 1);
  g.textAlign = 'left';
  g.textBaseline = 'alphabetic';
  return w;
}

function glowSprite(r: number, color: string): HTMLCanvasElement {
  return makeCanvas(r * 2, r * 2, (g) => {
    const gr = g.createRadialGradient(r, r, 0, r, r, r);
    gr.addColorStop(0, color);
    gr.addColorStop(0.55, color);
    gr.addColorStop(1, 'rgba(0,0,0,0)');
    g.fillStyle = gr;
    g.fillRect(0, 0, r * 2, r * 2);
  });
}

function softDisc(r: number, color: string): HTMLCanvasElement {
  return makeCanvas(r * 2 + 4, r * 2 + 4, (g) => {
    const c = r + 2;
    const gr = g.createRadialGradient(c, c, 0, c, c, r);
    gr.addColorStop(0, color);
    gr.addColorStop(0.78, color);
    gr.addColorStop(1, 'rgba(0,0,0,0)');
    g.fillStyle = gr;
    g.beginPath();
    g.arc(c, c, r, 0, TAU);
    g.fill();
  });
}

// ------------------------------------------------------------------ pages & layout
const PAGES: readonly ShowcasePageInfo[] = [
  { short: 'GALLERY', title: 'Canvas2D Gallery' },
  { short: 'PADS', title: 'Controllers & Pad Layouts' },
  { short: 'AUDIO', title: 'Audio & Foley Soundboard' },
  { short: 'STRESS', title: 'Real-Hardware Stress Lab' },
];
const TAB = { x: 470, y: 20, w: 128, h: 36, gap: 10 } as const;
const CONTENT_Y = 84;

const state: ShowcaseState = {
  page: 0,
  zone: 'tabs',
  t: 0,
  style: 'kbd',
  focus: [0, 0, 0, 1],
  pageFlash: 0,
};

function setZone(z: FocusZone): void {
  if (z === state.zone) return;
  state.zone = z;
  gal.steer = false;
  CouchKit.setMenuExitsApp(z === 'tabs');
  CouchKit.playFoley('uiTick');
}

// ------------------------------------------------------------------ input
const ACTIONS: Readonly<Record<string, InputAction>> = {
  ArrowLeft: 'left',
  ArrowRight: 'right',
  ArrowUp: 'up',
  ArrowDown: 'down',
  KeyA: 'left',
  KeyD: 'right',
  KeyW: 'up',
  KeyS: 'down',
  Enter: 'select',
  Space: 'select',
  KeyZ: 'select',
  Escape: 'back',
  Backspace: 'back',
  KeyX: 'back',
  KeyH: 'alt',
  KeyC: 'alt',
  KeyR: 'reset',
  KeyV: 'reset',
  KeyM: 'music',
  Digit1: 'page0',
  Digit2: 'page1',
  Digit3: 'page2',
  Digit4: 'page3',
};

window.addEventListener('keydown', (e: KeyboardEvent) => {
  if (!e || !e.code) return;
  const a = ACTIONS[e.code];
  if (!a) return;
  e.preventDefault?.();
  setStyle('kbd');
  act(a, 'kbd');
});

const prevButtons: boolean[][] = [];
const KEYBOARD_PAD = 'Mac Keyboard';

function pollPads(): (Gamepad | null)[] {
  const pads = navigator.getGamepads();
  for (let s = 0; s < pads.length; s++) {
    const gp = pads[s];
    if (!prevButtons[s]) prevButtons[s] = new Array<boolean>(17).fill(false);
    const prev = prevButtons[s];
    if (!gp || !gp.connected) {
      prev.fill(false);
      continue;
    }
    const isKeyboard = gp.id === KEYBOARD_PAD;
    for (let b = 0; b < 17; b++) {
      const down = !!(gp.buttons[b] && gp.buttons[b].pressed);
      if (down && !prev[b]) onPadButton(gp, b, isKeyboard);
      prev[b] = down;
    }
  }
  return pads;
}

const PAD_BUTTON_ACTIONS: Readonly<Record<number, InputAction>> = {
  12: 'up',
  13: 'down',
  14: 'left',
  15: 'right',
  0: 'select',
  1: 'back',
  2: 'alt',
  3: 'reset',
  4: 'pagePrev',
  5: 'pageNext',
  9: 'back',
};

function onPadButton(gp: Gamepad, b: number, isKeyboard: boolean): void {
  if (isKeyboard || gp.remote) return;
  siriCount(b);
  setStyle(gp.style || 'xbox');
  const a = PAD_BUTTON_ACTIONS[b];
  if (a) act(a, gp.style);
}

function setStyle(s: InputStyle): void {
  if (s === state.style) return;
  state.style = s;
  chrome.dirty = true;
}

function setPage(p: number): void {
  const n = PAGES.length;
  const next = ((p % n) + n) % n;
  if (next === state.page) return;
  state.page = next;
  state.pageFlash = 1;
  gal.steer = false;
  CouchKit.setMenuExitsApp(state.zone === 'tabs');
  CouchKit.playFoley('uiTick');
}

function act(a: InputAction, source?: InputStyle): void {
  if (a === 'page0' || a === 'page1' || a === 'page2' || a === 'page3') {
    setPage(+a.slice(4));
    return;
  }
  if (a === 'pagePrev') {
    setPage(state.page - 1);
    return;
  }
  if (a === 'pageNext') {
    setPage(state.page + 1);
    return;
  }
  if (a === 'music') {
    toggleMusic();
    return;
  }
  if (state.zone === 'tabs') {
    if (a === 'left') setPage(state.page - 1);
    else if (a === 'right') setPage(state.page + 1);
    else if (a === 'down' || a === 'select') setZone('content');
    return;
  }
  if (state.page === 0 && gal.steer && a !== 'select' && a !== 'back') return;
  if (a === 'back') {
    if (state.page === 0 && gal.steer) {
      gal.steer = false;
      CouchKit.playFoley('uiTick');
      return;
    }
    setZone('tabs');
    return;
  }
  PAGE_INPUT[state.page](a, source);
}

function moveFocus(count: number, dir: number): void {
  const p = state.page;
  state.focus[p] = (state.focus[p] + dir + count) % count;
  CouchKit.playFoley('uiTick');
}

// ------------------------------------------------------------------ page 1: gallery
const GRID = { x: 24, y: CONTENT_Y, w: 296, h: 288, gx: 312, gy: 304 } as const;
const DEMO = { ox: 12, oy: 58, w: 272, h: 192 } as const;

const PALETTES: readonly PaletteDef[] = [
  { name: 'aurora', stops: ['#7cf0c8', '#5cb8ff', '#a98bff'] },
  { name: 'sunset', stops: ['#ffcf5a', '#ff6fa8', '#a98bff'] },
  { name: 'ember', stops: ['#ff5d5d', '#ffa84a', '#ffe9a8'] },
];

const DASHES: readonly DashDef[] = [
  { name: '10 / 7', seg: [10, 7] },
  { name: 'dots', seg: [2, 6] },
  { name: 'dash-dot', seg: [16, 5, 3, 5] },
];

const SHADOW_TINTS: readonly ShadowTintDef[] = [
  { name: 'ink', color: 'rgba(0,0,0,0.75)' },
  { name: 'mint glow', color: 'rgba(124,240,200,0.8)' },
  { name: 'pink glow', color: 'rgba(255,111,168,0.85)' },
];

const BLEND_PANELS: readonly BlendPanelDef[] = [
  { op: 'lighter', paper: '#04060a', set: 'rgb' },
  { op: 'multiply', paper: '#f3efe4', set: 'cmy' },
  { op: 'screen', paper: '#04060a', set: 'rgb' },
];

const SNAP_HUES: readonly number[] = [168, 205, 262, 320, 18, 45, 96, 140];

const gal: GalleryState = {
  palette: 0,
  dash: 0,
  shadow: 0,
  blendAnim: true,
  pattern: 0,
  steer: false,
  frost: true,
  snapIndex: 0,
  snapAge: 9,
  dot: { x: 0, y: 0, vx: 0, vy: 0, manual: 0, trail: [] },
  grads: [],
  patterns: [],
  star: new Path2D(),
  starCenter: { x: 0, y: 0 },
  inside: false,
};

const GALLERY: readonly GalleryCard[] = [
  {
    title: 'Bezier & Quadratic Curves',
    api: 'bezierCurveTo  quadraticCurveTo  gradient stroke',
    hint: 'cycle palette',
    label: () => PALETTES[gal.palette].name,
    act: () => {
      gal.palette = (gal.palette + 1) % PALETTES.length;
    },
    draw: drawBezierDemo,
  },
  {
    title: 'Marching Ants',
    api: 'setLineDash  lineDashOffset  roundRect',
    hint: 'cycle dash',
    label: () => DASHES[gal.dash].name,
    act: () => {
      gal.dash = (gal.dash + 1) % DASHES.length;
    },
    draw: drawAntsDemo,
  },
  {
    title: 'Shadows & hsl() Wheel',
    api: 'shadowBlur  shadowOffsetY  hsl()',
    hint: 'cycle shadow',
    label: () => SHADOW_TINTS[gal.shadow].name,
    act: () => {
      gal.shadow = (gal.shadow + 1) % SHADOW_TINTS.length;
    },
    draw: drawShadowDemo,
    chrome: chromeShadowDemo,
  },
  {
    title: 'Blend Modes Venn',
    api: 'globalCompositeOperation',
    hint: 'toggle drift',
    label: () => (gal.blendAnim ? 'drifting' : 'locked'),
    act: () => {
      gal.blendAnim = !gal.blendAnim;
    },
    draw: drawBlendDemo,
    chrome: chromeBlendDemo,
  },
  {
    title: 'createPattern Swatch',
    api: "createPattern(tile, 'repeat')",
    hint: 'cycle tile',
    label: () => PATTERN_TILES[gal.pattern].name,
    act: () => {
      gal.pattern = (gal.pattern + 1) % PATTERN_TILES.length;
    },
    draw: drawPatternDemo,
  },
  {
    title: 'isPointInPath Hit-Test',
    api: 'Path2D  isPointInPath(path, x, y)',
    hint: 'steer with stick',
    label: () => (gal.steer ? 'STEERING' : gal.inside ? 'inside' : 'outside'),
    act: () => {
      gal.steer = !gal.steer;
      CouchKit.setMenuExitsApp(state.zone === 'tabs' && !gal.steer);
    },
    draw: drawHitDemo,
  },
  {
    title: 'toDataURL Snapshot Stamp',
    api: 'toDataURL()  CouchKit.loadImage()',
    hint: 'new snapshot',
    label: () => snapLabel(),
    act: () => {
      gal.snapIndex = (gal.snapIndex + 1) % SNAP_HUES.length;
      captureSnapshot();
    },
    draw: drawSnapDemo,
    chrome: chromeSnapDemo,
  },
  {
    title: 'Frosted Blur Card',
    api: "ctx.filter = 'blur(6px)'  + fallback",
    hint: 'toggle frost',
    label: () => (!gal.frost ? 'off' : nativeFilter ? 'native filter' : 'downsample'),
    act: () => {
      gal.frost = !gal.frost;
    },
    draw: drawFrostDemo,
    chrome: chromeFrostDemo,
  },
];

function cardRect(i: number): Rect {
  const col = i % 4;
  const row = (i / 4) | 0;
  return { x: GRID.x + col * GRID.gx, y: GRID.y + row * GRID.gy, w: GRID.w, h: GRID.h };
}

function demoRect(i: number): Rect {
  const r = cardRect(i);
  return { x: r.x + DEMO.ox, y: r.y + DEMO.oy, w: DEMO.w, h: DEMO.h };
}

const sprites = {} as SpriteCache;

function initGallery(): void {
  for (const p of PALETTES) {
    const gr = ctx.createLinearGradient(0, 0, DEMO.w, 0);
    gr.addColorStop(0, p.stops[0]);
    gr.addColorStop(0.5, p.stops[1]);
    gr.addColorStop(1, p.stops[2]);
    gal.grads.push(gr);
  }
  for (const tile of PATTERN_TILES) {
    const c = makeCanvas(tile.size, tile.size, tile.paint);
    gal.patterns.push(ctx.createPattern(c, 'repeat'));
    freeCanvas(c);
  }
  const d = demoRect(5);
  gal.starCenter = { x: d.x + d.w / 2, y: d.y + d.h / 2 + 4 };
  gal.star = new Path2D();
  starPath(gal.star, gal.starCenter.x, gal.starCenter.y, 78, 32, 5, -Math.PI / 2);
  gal.dot.x = gal.starCenter.x;
  gal.dot.y = gal.starCenter.y;
  sprites.wheel = makeCanvas(152, 152, paintWheel);
  sprites.dot = glowSprite(14, 'rgba(124,240,200,0.95)');
  sprites.dotHot = glowSprite(14, 'rgba(255,207,90,1)');
  sprites.rgb = ['rgba(255,40,40,1)', 'rgba(40,255,70,1)', 'rgba(50,90,255,1)'].map((c) => softDisc(30, c));
  sprites.cmy = ['rgba(0,200,235,1)', 'rgba(240,40,170,1)', 'rgba(255,225,0,1)'].map((c) => softDisc(30, c));
  sprites.blobs = ['#ff6fa8', '#5cb8ff', '#ffcf5a', '#7cf0c8'].map((c) => glowSprite(46, c));
  initFrost();
  captureSnapshot();
}

function drawBezierDemo(a: Rect, t: number): void {
  const grad = gal.grads[gal.palette];
  ctx.save();
  ctx.translate(a.x, a.y);
  ctx.lineCap = 'round';
  ctx.strokeStyle = grad;
  const mid = 74;
  for (let k = 0; k < 6; k++) {
    const ph = t * 1.4 + k * 0.42;
    const amp = 46 + k * 4;
    ctx.globalAlpha = 0.28 + k * 0.13;
    ctx.lineWidth = 1.5 + k * 0.9;
    ctx.beginPath();
    ctx.moveTo(10, mid + Math.sin(ph) * 18);
    ctx.bezierCurveTo(
      80,
      mid - amp * Math.sin(ph + 0.9),
      190,
      mid + amp * Math.cos(ph * 0.8),
      a.w - 10,
      mid + Math.sin(ph + 2) * 18,
    );
    ctx.stroke();
  }
  ctx.globalAlpha = 1;
  const qy = 112 + Math.sin(t * 1.1) * 52;
  const qx = a.w / 2 + Math.cos(t * 0.7) * 70;
  ctx.setLineDash([3, 4]);
  ctx.lineWidth = 1;
  ctx.strokeStyle = 'rgba(255,255,255,0.35)';
  ctx.beginPath();
  ctx.moveTo(20, a.h - 18);
  ctx.lineTo(qx, qy);
  ctx.lineTo(a.w - 20, a.h - 18);
  ctx.stroke();
  ctx.setLineDash([]);
  ctx.lineWidth = 2.5;
  ctx.strokeStyle = C.text;
  ctx.beginPath();
  ctx.moveTo(20, a.h - 18);
  ctx.quadraticCurveTo(qx, qy, a.w - 20, a.h - 18);
  ctx.stroke();
  ctx.fillStyle = PALETTES[gal.palette].stops[0];
  ctx.beginPath();
  ctx.arc(qx, qy, 4.5, 0, TAU);
  ctx.fill();
  ctx.fillStyle = C.text;
  ctx.fillRect(16, a.h - 22, 8, 8);
  ctx.fillRect(a.w - 24, a.h - 22, 8, 8);
  ctx.restore();
}

function drawAntsDemo(a: Rect, t: number): void {
  const dash = DASHES[gal.dash].seg;
  ctx.save();
  ctx.translate(a.x, a.y);
  const breathe = Math.sin(t * 1.3) * 10;
  const shapes = (): void => {
    ctx.beginPath();
    ctx.roundRect(16, 18, 116 + breathe, 72, 14);
    ctx.moveTo(232, 54);
    ctx.arc(196, 54, 36, 0, TAU);
    starPath(ctx, 70, 146, 34, 15, 5, -Math.PI / 2 + t * 0.4);
    ctx.roundRect(140, 112, 116, 64, [24, 6, 24, 6]);
  };
  shapes();
  ctx.fillStyle = 'rgba(92,184,255,0.10)';
  ctx.fill();
  ctx.lineWidth = 2;
  ctx.strokeStyle = 'rgba(0,0,0,0.9)';
  ctx.stroke();
  ctx.setLineDash(dash);
  ctx.lineDashOffset = -t * 34;
  ctx.strokeStyle = C.text;
  ctx.stroke();
  ctx.restore();
}

function paintWheel(g: CanvasRenderingContext2D): void {
  const cx = 76;
  const cy = 76;
  const step = TAU / 24;
  for (let i = 0; i < 24; i++) {
    const a0 = i * step - Math.PI / 2;
    g.beginPath();
    g.moveTo(cx, cy);
    g.arc(cx, cy, 74, a0, a0 + step + 0.01);
    g.closePath();
    g.fillStyle = 'hsl(' + i * 15 + ', 88%, 58%)';
    g.fill();
    g.beginPath();
    g.moveTo(cx, cy);
    g.arc(cx, cy, 50, a0, a0 + step + 0.01);
    g.closePath();
    g.fillStyle = 'hsl(' + i * 15 + ' 90% 76%)';
    g.fill();
  }
  g.beginPath();
  g.arc(cx, cy, 26, 0, TAU);
  g.fillStyle = C.well;
  g.fill();
  g.strokeStyle = 'rgba(255,255,255,0.5)';
  g.lineWidth = 2;
  g.beginPath();
  g.arc(cx, cy, 74, 0, TAU);
  g.stroke();
}

function chromeShadowDemo(g: CanvasRenderingContext2D, a: Rect): void {
  g.save();
  g.shadowColor = 'rgba(0,0,0,0.8)';
  g.shadowBlur = 26;
  g.shadowOffsetY = 10;
  g.beginPath();
  g.arc(a.x + 88, a.y + 96, 72, 0, TAU);
  g.fillStyle = C.well;
  g.fill();
  g.restore();
}

function drawShadowDemo(a: Rect, t: number): void {
  ctx.save();
  ctx.translate(a.x + 88, a.y + 96);
  ctx.rotate(t * 0.35);
  ctx.drawImage(sprites.wheel, -76, -76);
  ctx.restore();
  const tint = SHADOW_TINTS[gal.shadow].color;
  for (let k = 0; k < 2; k++) {
    const lift = (Math.sin(t * 1.6 + k * 2.1) + 1) / 2;
    const x = a.x + 180;
    const y = a.y + 22 + k * 86 - lift * 10;
    const hue = ((t * 40 + k * 140) % 360) | 0;
    ctx.save();
    ctx.shadowColor = tint;
    ctx.shadowBlur = 6 + lift * 22;
    ctx.shadowOffsetY = 3 + lift * 9;
    rr(ctx, x, y, 80, 54, 10);
    ctx.fillStyle = 'hsl(' + hue + ', 80%, 60%)';
    ctx.fill();
    ctx.restore();
    ctx.fillStyle = 'rgba(0,0,0,0.75)';
    ctx.font = font(10, true, true);
    ctx.fillText('hsl(' + hue + ')', x + 8, y + 46);
  }
}

function blendPanelRect(a: Rect, i: number): Rect {
  return { x: a.x + i * 92, y: a.y, w: 88, h: 164 };
}

function chromeBlendDemo(g: CanvasRenderingContext2D, a: Rect): void {
  for (let i = 0; i < BLEND_PANELS.length; i++) {
    const p = blendPanelRect(a, i);
    well(g, p.x, p.y, p.w, p.h, 10, BLEND_PANELS[i].paper);
    g.fillStyle = C.dim;
    g.font = font(11, true, true);
    g.textAlign = 'center';
    g.fillText(BLEND_PANELS[i].op, p.x + p.w / 2, p.y + p.h + 18);
    g.textAlign = 'left';
  }
}

function drawBlendDemo(a: Rect, t: number): void {
  const spread = gal.blendAnim ? 16 + Math.sin(t * 1.2) * 7 : 16;
  const spin = gal.blendAnim ? t * 0.6 : 0;
  for (let i = 0; i < BLEND_PANELS.length; i++) {
    const p = blendPanelRect(a, i);
    const discs = BLEND_PANELS[i].set === 'rgb' ? sprites.rgb : sprites.cmy;
    const cx = p.x + p.w / 2;
    const cy = p.y + p.h / 2;
    ctx.globalCompositeOperation = BLEND_PANELS[i].op;
    for (let k = 0; k < 3; k++) {
      const ang = spin + (k * TAU) / 3 - Math.PI / 2;
      const d = discs[k];
      ctx.drawImage(
        d,
        Math.round(cx + Math.cos(ang) * spread - d.width / 2),
        Math.round(cy + Math.sin(ang) * spread - d.height / 2),
      );
    }
  }
  ctx.globalCompositeOperation = 'source-over';
}

const PATTERN_TILES: readonly PatternTileDef[] = [
  {
    name: 'felt',
    size: 24,
    paint: (g) => {
      g.fillStyle = '#0f6b48';
      g.fillRect(0, 0, 24, 24);
      const r = (() => {
        let s = 77;
        return (): number => {
          s = (Math.imul(s, 1103515245) + 12345) >>> 0;
          return s / 4294967296;
        };
      })();
      for (let i = 0; i < 60; i++) {
        g.fillStyle = r() < 0.5 ? 'rgba(255,255,255,0.10)' : 'rgba(0,0,0,0.22)';
        g.fillRect((r() * 24) | 0, (r() * 24) | 0, 1, 1);
      }
      g.fillStyle = 'rgba(255,255,255,0.06)';
      g.fillRect(0, 0, 24, 1);
    },
  },
  {
    name: 'checker',
    size: 24,
    paint: (g) => {
      g.fillStyle = '#1b2233';
      g.fillRect(0, 0, 24, 24);
      g.fillStyle = '#ffcf5a';
      g.fillRect(0, 0, 12, 12);
      g.fillRect(12, 12, 12, 12);
    },
  },
  {
    name: 'stripes',
    size: 16,
    paint: (g) => {
      g.fillStyle = '#2a1840';
      g.fillRect(0, 0, 16, 16);
      g.strokeStyle = '#ff6fa8';
      g.lineWidth = 4;
      g.beginPath();
      g.moveTo(-4, 4);
      g.lineTo(4, -4);
      g.moveTo(-4, 20);
      g.lineTo(20, -4);
      g.moveTo(12, 20);
      g.lineTo(20, 12);
      g.stroke();
    },
  },
];

function drawPatternDemo(a: Rect, t: number): void {
  const tile = PATTERN_TILES[gal.pattern];
  const pat = gal.patterns[gal.pattern];
  const ox = (t * 14) % tile.size;
  const oy = (t * 7) % tile.size;
  ctx.save();
  if (pat && typeof pat.setTransform === 'function' && typeof DOMMatrix === 'function') {
    pat.setTransform(new DOMMatrix().translate(a.x + ox, a.y + oy).rotate(Math.sin(t * 0.45) * 6));
    ctx.beginPath();
    ctx.roundRect(a.x + 14, a.y + 12, a.w - 28, a.h - 24, 26);
  } else {
    ctx.translate(a.x + ox, a.y + oy);
    ctx.beginPath();
    ctx.roundRect(14 - ox, 12 - oy, a.w - 28, a.h - 24, 26);
  }
  if (pat) {
    ctx.fillStyle = pat;
    ctx.fill();
  }
  ctx.lineWidth = 3;
  ctx.strokeStyle = 'rgba(255,255,255,0.18)';
  ctx.stroke();
  ctx.restore();
  ctx.save();
  ctx.shadowColor = 'rgba(0,0,0,0.6)';
  ctx.shadowBlur = 12;
  ctx.shadowOffsetY = 4;
  ctx.beginPath();
  ctx.arc(a.x + a.w / 2, a.y + a.h / 2, 30, 0, TAU);
  ctx.fillStyle = '#f4f1e6';
  ctx.fill();
  ctx.restore();
  ctx.fillStyle = '#1b2233';
  ctx.font = font(12, true, true);
  ctx.textAlign = 'center';
  ctx.textBaseline = 'middle';
  ctx.fillText(tile.size + 'px', a.x + a.w / 2, a.y + a.h / 2 + 1);
  ctx.textAlign = 'left';
  ctx.textBaseline = 'alphabetic';
}

function strongestStick(
  list: (Gamepad | null)[],
  includeKeyboard: boolean,
): { x: number; y: number; m: number } {
  let bx = 0;
  let by = 0;
  let best = 0;
  for (let s = 0; s < list.length; s++) {
    const gp = list[s];
    if (!gp || !gp.connected) continue;
    if (gp.id === KEYBOARD_PAD && !includeKeyboard) continue;
    for (let k = 0; k < 4; k += 2) {
      const x = gp.axes[k] || 0;
      const y = gp.axes[k + 1] || 0;
      const m = x * x + y * y;
      if (m > best) {
        best = m;
        bx = x;
        by = y;
      }
    }
  }
  return { x: bx, y: by, m: Math.sqrt(best) };
}

function updateHitDot(dt: number, list: (Gamepad | null)[]): void {
  const d = gal.dot;
  const a = demoRect(5);
  const stick = strongestStick(list, gal.steer);
  if (stick.m > 0.15) {
    d.manual = 1.6;
    d.vx = lerp(d.vx, stick.x * 260, 0.25);
    d.vy = lerp(d.vy, stick.y * 260, 0.25);
  } else if (d.manual > 0 && !gal.steer) {
    d.manual -= dt;
    d.vx *= 0.85;
    d.vy *= 0.85;
  } else if (gal.steer) {
    d.vx *= 0.8;
    d.vy *= 0.8;
  }
  if (d.manual > 0 || gal.steer) {
    d.x = clamp(d.x + d.vx * dt, a.x + 8, a.x + a.w - 8);
    d.y = clamp(d.y + d.vy * dt, a.y + 8, a.y + a.h - 8);
  } else {
    const tx = gal.starCenter.x + Math.sin(state.t * 0.9) * 112;
    const ty = gal.starCenter.y + Math.sin(state.t * 1.7) * 74;
    d.x = lerp(d.x, tx, 0.12);
    d.y = lerp(d.y, ty, 0.12);
  }
  d.trail.push(d.x, d.y);
  if (d.trail.length > 28) d.trail.splice(0, 2);
  gal.inside = ctx.isPointInPath(gal.star, d.x, d.y);
}

function drawHitDemo(a: Rect): void {
  const inside = gal.inside;
  ctx.fillStyle = inside ? 'rgba(255,207,90,0.9)' : 'rgba(92,184,255,0.16)';
  ctx.fill(gal.star);
  ctx.lineWidth = 2;
  ctx.strokeStyle = inside ? '#fff3c4' : 'rgba(92,184,255,0.7)';
  ctx.stroke(gal.star);
  const tr = gal.dot.trail;
  for (let i = 0; i < tr.length; i += 2) {
    const k = i / tr.length;
    ctx.fillStyle = 'rgba(124,240,200,' + (k * 0.5).toFixed(2) + ')';
    ctx.fillRect(Math.round(tr[i]) - 2, Math.round(tr[i + 1]) - 2, 4, 4);
  }
  const s = inside ? sprites.dotHot : sprites.dot;
  ctx.drawImage(s, Math.round(gal.dot.x) - 14, Math.round(gal.dot.y) - 14);
  ctx.font = font(11, true, true);
  ctx.fillStyle = inside ? C.gold : C.dim;
  ctx.fillText(inside ? 'INSIDE  true' : 'OUTSIDE  false', a.x + 8, a.y + 16);
  if (gal.steer) {
    ctx.fillStyle = C.mint;
    ctx.textAlign = 'right';
    ctx.fillText('STEER', a.x + a.w - 8, a.y + 16);
    ctx.textAlign = 'left';
  }
}

const snap: SnapshotState = { cache: [], src: null, current: null, bytes: 0 };

function paintBadge(g: CanvasRenderingContext2D, hue: number): void {
  g.clearRect(0, 0, 96, 96);
  const gr = g.createRadialGradient(36, 30, 6, 48, 48, 46);
  gr.addColorStop(0, 'hsl(' + hue + ', 95%, 75%)');
  gr.addColorStop(1, 'hsl(' + hue + ', 70%, 32%)');
  g.beginPath();
  g.arc(48, 48, 44, 0, TAU);
  g.fillStyle = gr;
  g.fill();
  g.lineWidth = 3;
  g.strokeStyle = 'rgba(255,255,255,0.85)';
  g.stroke();
  g.setLineDash([4, 4]);
  g.lineWidth = 1.5;
  g.beginPath();
  g.arc(48, 48, 37, 0, TAU);
  g.stroke();
  g.setLineDash([]);
  g.beginPath();
  starPath(g, 48, 40, 15, 6.5, 5, -Math.PI / 2);
  g.fillStyle = '#ffffff';
  g.fill();
  g.fillStyle = 'rgba(0,0,0,0.7)';
  g.font = font(12, true);
  g.textAlign = 'center';
  g.fillText('COUCH', 48, 70);
  g.textAlign = 'left';
}

function captureSnapshot(): void {
  const i = gal.snapIndex;
  if (!snap.src) snap.src = makeCanvas(96, 96);
  paintBadge(get2d(snap.src), SNAP_HUES[i]);
  let entry = snap.cache[i];
  if (!entry) {
    const url = snap.src.toDataURL('image/png');
    let img: SnapshotImage | null = null;
    if (url && url.length > 6) {
      if (typeof Image === 'function') {
        img = new Image();
        img.src = url;
      } else {
        img = CouchKit.loadImage(url);
      }
    }
    entry = { url, img, bytes: Math.round(((url || '').length - 22) * 0.75) };
    snap.cache[i] = entry;
  }
  snap.current = entry;
  gal.snapAge = 0;
}

function snapLabel(): string {
  const s = snap.current;
  if (!s) return 'unavailable';
  if (!s.img) return 'decode failed';
  return (s.bytes / 1024).toFixed(1) + ' KB png';
}

function chromeSnapDemo(g: CanvasRenderingContext2D, a: Rect): void {
  g.fillStyle = C.faint;
  g.font = font(10, true, true);
  g.fillText('SOURCE CANVAS', a.x + 6, a.y + 14);
  g.textAlign = 'right';
  g.fillText(typeof Image === 'function' ? 'DECODED new Image()' : 'DECODED CouchImage', a.x + a.w - 6, a.y + 14);
  g.textAlign = 'left';
  g.strokeStyle = 'rgba(255,255,255,0.3)';
  g.lineWidth = 2;
  g.beginPath();
  g.moveTo(a.x + 110, a.y + 82);
  g.lineTo(a.x + 138, a.y + 82);
  g.moveTo(a.x + 132, a.y + 76);
  g.lineTo(a.x + 138, a.y + 82);
  g.lineTo(a.x + 132, a.y + 88);
  g.stroke();
}

function drawSnapDemo(a: Rect, t: number): void {
  if (snap.src) ctx.drawImage(snap.src, a.x + 8, a.y + 34);
  const s = snap.current;
  gal.snapAge += 1 / 60;
  if (!s || !s.img) {
    ctx.fillStyle = C.red;
    ctx.font = font(12, true);
    ctx.fillText('loadImage unavailable', a.x + 150, a.y + 86);
    return;
  }
  const k = clamp(gal.snapAge / 0.35, 0, 1);
  const scale = lerp(1.5, 1, smooth(k));
  ctx.save();
  ctx.globalAlpha = k;
  ctx.translate(a.x + 208, a.y + 82);
  ctx.rotate(Math.sin(t * 1.2) * 0.12 - 0.08);
  ctx.scale(scale, scale);
  if ('_id' in s.img) {
    ctx.drawImage(s.img, -48, -48, 96, 96);
  } else {
    ctx.drawImage(s.img, -48, -48, 96, 96);
  }
  ctx.restore();
  ctx.font = font(10, false, true);
  ctx.fillStyle = C.dim;
  ctx.fillText(
    s.img.width + 'x' + s.img.height + '  ' + s.url.slice(0, 22) + '...',
    a.x + 6,
    a.y + a.h - 6,
    a.w - 12,
  );
}

let nativeFilter = false;
const frost: FrostState = {
  small: null,
  scene: null,
  backdrop: null,
  scale: 6,
  panel: { x: 70, y: 18, w: 184, h: 112 },
};

function probeFilter(): boolean {
  try {
    const c = makeCanvas(9, 9);
    const g = get2d(c);
    g.filter = 'blur(2px)';
    g.fillStyle = '#ffffff';
    g.fillRect(4, 4, 1, 1);
    const px = g.getImageData(1, 4, 1, 1).data;
    freeCanvas(c);
    return px[3] > 0;
  } catch {
    return false;
  }
}

function initFrost(): void {
  nativeFilter = probeFilter();
  frost.small = makeCanvas(Math.ceil(DEMO.w / frost.scale), Math.ceil(DEMO.h / frost.scale));
  if (nativeFilter) frost.scene = makeCanvas(DEMO.w, DEMO.h);
  frost.panel = { x: 70, y: 18, w: 184, h: 112 };
}

function paintFrostBackdrop(
  g: CanvasRenderingContext2D,
  x: number,
  y: number,
  w: number,
  h: number,
): void {
  g.save();
  g.translate(x, y);
  g.fillStyle = '#0b1020';
  g.fillRect(0, 0, w, h);
  g.strokeStyle = 'rgba(255,255,255,0.10)';
  g.lineWidth = 1;
  for (let i = -h; i < w; i += 14) {
    g.beginPath();
    g.moveTo(i, h);
    g.lineTo(i + h, 0);
    g.stroke();
  }
  g.fillStyle = 'rgba(255,255,255,0.85)';
  g.font = font(36, true);
  g.fillText('FROST', 16, 58);
  g.fillStyle = 'rgba(255,255,255,0.45)';
  g.font = font(12, false, true);
  g.fillText('blur(6px)  backdrop', 18, h - 18);
  g.restore();
}

function chromeFrostDemo(g: CanvasRenderingContext2D, a: Rect): void {
  g.save();
  rr(g, a.x, a.y, a.w, a.h, 10);
  g.clip();
  paintFrostBackdrop(g, a.x, a.y, a.w, a.h);
  g.restore();
  if (!frost.backdrop && frost.small) {
    frost.backdrop = makeCanvas(frost.small.width, frost.small.height, (sg) => {
      sg.scale(1 / frost.scale, 1 / frost.scale);
      paintFrostBackdrop(sg, 0, 0, DEMO.w, DEMO.h);
    });
  }
}

function frostBlobs(g: CanvasRenderingContext2D, t: number, ox: number, oy: number, s: number): void {
  const b = sprites.blobs;
  for (let i = 0; i < b.length; i++) {
    const x = 136 + Math.sin(t * (0.6 + i * 0.17) + i * 1.7) * 100;
    const y = 96 + Math.cos(t * (0.5 + i * 0.21) + i) * 60;
    const r = b[i].width;
    g.drawImage(b[i], ox + (x - r / 2) * s, oy + (y - r / 2) * s, r * s, r * s);
  }
}

function drawFrostDemo(a: Rect, t: number): void {
  frostBlobs(ctx, t, a.x, a.y, 1);
  if (!gal.frost) return;
  const p = frost.panel;
  ctx.save();
  rr(ctx, a.x + p.x, a.y + p.y, p.w, p.h, 16);
  ctx.clip();
  if (nativeFilter && frost.scene) {
    const sg = get2d(frost.scene);
    paintFrostBackdrop(sg, 0, 0, DEMO.w, DEMO.h);
    frostBlobs(sg, t, 0, 0, 1);
    ctx.filter = 'blur(6px)';
    ctx.drawImage(frost.scene, a.x, a.y);
    ctx.filter = 'none';
  } else if (frost.small && frost.backdrop) {
    const sg = get2d(frost.small);
    const s = 1 / frost.scale;
    sg.drawImage(frost.backdrop, 0, 0);
    frostBlobs(sg, t, 0, 0, s);
    ctx.drawImage(frost.small, a.x, a.y, frost.small.width * frost.scale, frost.small.height * frost.scale);
  }
  ctx.fillStyle = 'rgba(255,255,255,0.14)';
  ctx.fillRect(a.x + p.x, a.y + p.y, p.w, p.h);
  ctx.restore();
  rr(ctx, a.x + p.x + 0.5, a.y + p.y + 0.5, p.w - 1, p.h - 1, 16);
  ctx.strokeStyle = 'rgba(255,255,255,0.45)';
  ctx.lineWidth = 1;
  ctx.stroke();
  ctx.save();
  ctx.fillStyle = '#ffffff';
  ctx.font = font(13, true);
  ctx.letterSpacing = '2.5px';
  ctx.fillText('FROSTED GLASS', a.x + p.x + 14, a.y + p.y + 28);
  ctx.letterSpacing = '0px';
  ctx.fillStyle = 'rgba(255,255,255,0.82)';
  ctx.font = 'italic 12px Helvetica, Arial, sans-serif';
  ctx.fillText('italic + letterSpacing', a.x + p.x + 14, a.y + p.y + 52);
  ctx.fillStyle = 'rgba(255,255,255,0.72)';
  ctx.font = font(11, false, true);
  ctx.fillText(
    nativeFilter ? 'native ctx.filter' : 'filter stored; 1/6 resample',
    a.x + p.x + 14,
    a.y + p.y + p.h - 14,
    p.w - 24,
  );
  ctx.restore();
}

function chromeGallery(g: CanvasRenderingContext2D): void {
  const actLabel = state.style === 'kbd' ? 'ENTER' : state.style === 'siri' ? 'SELECT' : 'A';
  for (let i = 0; i < GALLERY.length; i++) {
    const c = cardRect(i);
    const card = GALLERY[i];
    panel(g, c.x, c.y, c.w, c.h, card.title, card.api);
    const d = demoRect(i);
    if (!card.chrome || i === 2 || i === 6) well(g, d.x, d.y, d.w, d.h, 10);
    if (card.chrome) card.chrome(g, d);
    g.fillStyle = C.faint;
    g.font = font(11, true);
    g.fillText(actLabel, c.x + 16, c.y + c.h - 14);
    g.fillStyle = C.dim;
    g.font = font(11, false);
    g.fillText(card.hint, c.x + 16 + g.measureText(actLabel).width + 8, c.y + c.h - 14);
  }
}

function updateGallery(dt: number, list: (Gamepad | null)[]): void {
  updateHitDot(dt, list);
}

function drawGallery(t: number): void {
  for (let i = 0; i < GALLERY.length; i++) GALLERY[i].draw(demoRect(i), t);
  ctx.font = font(11, true, true);
  ctx.textAlign = 'right';
  for (let i = 0; i < GALLERY.length; i++) {
    const c = cardRect(i);
    ctx.fillStyle = i === state.focus[0] ? C.mint : C.faint;
    ctx.fillText(GALLERY[i].label(), c.x + c.w - 16, c.y + c.h - 14);
  }
  ctx.textAlign = 'left';
  if (state.zone === 'content') focusRing(cardRect(state.focus[0]), 14);
}

function focusRing(r: Rect, radius: number): void {
  const pulse = 0.55 + Math.sin(state.t * 4) * 0.25;
  rr(ctx, r.x - 3, r.y - 3, r.w + 6, r.h + 6, radius + 3);
  ctx.lineWidth = 2;
  ctx.strokeStyle = 'rgba(124,240,200,' + pulse.toFixed(2) + ')';
  ctx.stroke();
}

function inputGallery(a: InputAction): void {
  const f = state.focus[0];
  const col = f % 4;
  const row = (f / 4) | 0;
  if (a === 'left') {
    state.focus[0] = row * 4 + ((col + 3) % 4);
    CouchKit.playFoley('uiTick');
  } else if (a === 'right') {
    state.focus[0] = row * 4 + ((col + 1) % 4);
    CouchKit.playFoley('uiTick');
  } else if (a === 'up') {
    if (row === 0) {
      setZone('tabs');
      return;
    }
    state.focus[0] = col;
    CouchKit.playFoley('uiTick');
  } else if (a === 'down') {
    if (row === 0) {
      state.focus[0] = 4 + col;
      CouchKit.playFoley('uiTick');
    }
  } else if (a === 'select') {
    GALLERY[state.focus[0]].act();
    CouchKit.playFoley('confirm');
  }
}

// ------------------------------------------------------------------ page 2: pads
const TAB_WIDGET: CouchPadButtonsWidget = {
  type: 'buttons',
  id: 'tabs',
  zone: 'center',
  layout: 'row',
  items: PAGES.map(
    (p, i): CouchPadButtonItem => ({
      id: 'tab' + i,
      label: String(i + 1),
      sublabel: p.short,
      color: 'dark',
      action: 'tab' + i,
    }),
  ),
};

const withTabs = (widgets: CouchPadWidget[]): CouchPadWidget[] => [TAB_WIDGET, ...widgets];

const PRESETS: readonly PadPreset[] = [
  {
    phase: 'stick',
    name: 'Floating Stick + Buttons',
    detail: 'joystick dynamic  +  2x2 buttons',
    orientation: 'auto',
    widgets: [
      { type: 'joystick', zone: 'left', mode: 'dynamic', deadzone: 0.12, shoulder: { label: 'LB', bit: 4 } },
      {
        type: 'buttons',
        zone: 'right',
        layout: 'grid-2x2',
        items: [
          { label: 'Y', bit: 3, color: 'gold' },
          { label: 'B', bit: 1, color: 'red' },
          { label: 'X', bit: 2, color: 'blue' },
          { label: 'A', bit: 0, color: 'green' },
        ],
      },
    ],
  },
  {
    phase: 'drive',
    name: 'Brake / Tilt / Gas',
    detail: 'landscape  tilt + LT/RT pedals',
    orientation: 'landscape',
    widgets: [
      { type: 'button', zone: 'left', id: 'brake', label: 'BRAKE', color: 'red', bit: 6 },
      { type: 'tilt', zone: 'center', maxAngle: 35, deadzone: 4, recenterButton: true, fallback: 'drag' },
      { type: 'button', zone: 'right', id: 'gas', label: 'GAS', color: 'green', bit: 7 },
    ],
  },
  {
    phase: 'twin',
    name: 'Twin-Stick',
    detail: 'left + right joystick  L1 / R1',
    orientation: 'landscape',
    widgets: [
      { type: 'joystick', zone: 'left', axis: 'left', mode: 'dynamic', shoulder: { label: 'L1', bit: 4 } },
      { type: 'joystick', zone: 'right', axis: 'right', mode: 'dynamic', shoulder: { label: 'R1', bit: 5 } },
    ],
  },
  {
    phase: 'cards',
    name: 'Card Betting Bar',
    detail: 'cardTray + bettingBar  hold-to-raise',
    orientation: 'portrait',
    widgets: [
      { type: 'cardTray', id: 'hand', zone: 'center', cards: ['AS', 'KH'], peek: true, badge: 'BTN' },
      {
        type: 'bettingBar',
        id: 'bet',
        zone: 'center',
        value: 40,
        step: 10,
        min: 20,
        max: 500,
        pot: 120,
        presets: ['MIN', '½ POT', 'POT', 'ALL-IN'],
        actions: [
          { id: 'fold', label: 'FOLD', color: 'dark', action: 'fold' },
          { id: 'call', label: 'CALL', color: 'blue', action: 'call' },
          { id: 'raise', label: 'RAISE', color: 'gold', action: 'raise', holdMs: 600 },
        ],
      },
    ],
  },
  {
    phase: 'trivia',
    name: 'Party Trivia / Buzzer',
    detail: 'choices + buzzer  lockout',
    orientation: 'portrait',
    widgets: [
      {
        type: 'choices',
        id: 'q',
        zone: 'center',
        prompt: 'Which call draws the join QR?',
        choices: ['drawQR', 'padUrl', 'loadImage', 'perf'],
      },
      { type: 'buzzer', id: 'buzzer', zone: 'center', label: 'BUZZ', color: 'red', lockoutMs: 1200 },
    ],
  },
];

const pads: PadsState = {
  active: 0,
  log: [],
  qr: null,
  url: '',
  urlPoll: 0,
  appliedAt: -9,
};

function installPadLayout(): void {
  const phases: NonNullable<CouchPadLayoutSpec['phases']> = {};
  for (const p of PRESETS) {
    phases[p.phase] = { orientation: p.orientation, widgets: withTabs(p.widgets) };
  }
  const spec: CouchPadLayoutSpec = {
    title: 'CouchKit Showcase',
    orientation: 'auto',
    initialPhase: PRESETS[0].phase,
    phases,
  };
  CouchKit.setPadLayout(JSON.stringify(spec));
}

function applyPreset(i: number): void {
  pads.active = i;
  pads.appliedAt = state.t;
  CouchKit.sendToPad(-1, { couchLayout: PRESETS[i].phase });
  logPad(-1, 'TV  couchLayout: ' + PRESETS[i].phase);
  CouchKit.playFoley('confirm');
  CouchKit.haptic('light');
}

function logPad(slot: number, text: string): void {
  pads.log.unshift({ slot, text, at: state.t });
  if (pads.log.length > 7) pads.log.length = 7;
}

CouchKit.onPadMessage((slot: number, msg: PadActionMessage | null, raw: string) => {
  logPad(slot, 'P' + (slot + 1) + '  ' + String(raw).slice(0, 52));
  if (!msg || typeof msg.a !== 'string') return;
  const a = msg.a;
  if (a.length === 4 && a.slice(0, 3) === 'tab') {
    setPage(+a[3]);
    return;
  }
  if (a === 'buzz') {
    CouchKit.playFoley('buzzer');
    CouchKit.haptic('heavy');
  } else if (a === 'answer') {
    CouchKit.playFoley(msg.choice === 0 || msg.choice === 'drawQR' ? 'confirm' : 'error');
  } else if (a === 'raise' || a === 'call') {
    CouchKit.playFoley('chipClink');
  } else if (a === 'fold' || a === 'peek') {
    CouchKit.playFoley('cardSlide');
  }
});

function refreshQR(): void {
  const url = CouchKit.padUrl() || '';
  if (url === pads.url && pads.qr) return;
  pads.url = url;
  if (!pads.qr) pads.qr = makeCanvas(176, 176);
  const g = get2d(pads.qr);
  g.fillStyle = '#ffffff';
  rr(g, 0, 0, 176, 176, 12);
  g.fill();
  if (url && CouchKit.drawQR(g, url, 10, 10, 156, '#0b0f18', '#ffffff')) return;
  g.fillStyle = '#e8ebf2';
  g.fillRect(10, 10, 156, 156);
  g.fillStyle = '#5a6478';
  g.font = font(13, true);
  g.textAlign = 'center';
  g.fillText(url ? 'QR unsupported' : 'pad server', 88, 84);
  g.fillText(url ? '' : 'offline', 88, 102);
  g.textAlign = 'left';
}

const PAD_PANEL: Rect = { x: 440, y: CONTENT_Y, w: 816, h: 380 };
const PAD_STATS_BAR: Rect = { x: PAD_PANEL.x + 12, y: PAD_PANEL.y + 346, w: PAD_PANEL.w - 24, h: 24 };
const LOG_PANEL: Rect = { x: 440, y: 480, w: 488, h: 196 };
const BADGE_PANEL: Rect = { x: 944, y: 480, w: 312, h: 196 };
const JOIN_PANEL: Rect = { x: 24, y: CONTENT_Y, w: 400, h: 288 };
const PRESET_PANEL: Rect = { x: 24, y: 388, w: 400, h: 288 };
const BTN_LABELS: readonly string[] = [
  'A', 'B', 'X', 'Y', 'LB', 'RB', 'LT', 'RT', 'SL', 'ST', 'L3', 'R3', '▲', '▼', '◀', '▶', 'H',
];
const BADGE_STYLES: readonly BadgeStyleRow[] = [
  { style: 'ps', name: 'ps', buttons: ['A', 'B', 'X', 'Y'] },
  { style: 'xbox', name: 'xbox', buttons: ['A', 'B', 'X', 'Y'] },
  { style: 'nintendo', name: 'nintendo', buttons: ['A', 'B', 'X', 'Y'] },
  { style: 'siri', name: 'siri', buttons: ['A', 'X', 'MENU'] },
];
const LED = { w: 20, h: 22, gap: 3 } as const;

function presetRow(i: number): Rect {
  return { x: PRESET_PANEL.x + 12, y: PRESET_PANEL.y + 56 + i * 44, w: PRESET_PANEL.w - 24, h: 40 };
}

function padRow(i: number): Rect {
  return { x: PAD_PANEL.x + 12, y: PAD_PANEL.y + 56 + i * 72, w: PAD_PANEL.w - 24, h: 68 };
}

function initPads(): void {
  sprites.leds = makeCanvas(17 * (LED.w + LED.gap), LED.h, (g) => {
    for (let b = 0; b < 17; b++) {
      const x = b * (LED.w + LED.gap);
      rr(g, x, 0, LED.w, LED.h, 5);
      g.fillStyle = '#151c2b';
      g.fill();
      g.strokeStyle = 'rgba(255,255,255,0.08)';
      g.lineWidth = 1;
      g.stroke();
      g.fillStyle = C.dim;
      g.font = font(BTN_LABELS[b].length > 1 ? 8 : 10, true);
      g.textAlign = 'center';
      g.textBaseline = 'middle';
      g.fillText(BTN_LABELS[b], x + LED.w / 2, LED.h / 2 + 1);
    }
  });
  sprites.scope = makeCanvas(60, 60, (g) => {
    g.beginPath();
    g.arc(30, 30, 28, 0, TAU);
    g.fillStyle = '#0a0f19';
    g.fill();
    g.strokeStyle = 'rgba(255,255,255,0.18)';
    g.lineWidth = 1;
    g.stroke();
    g.beginPath();
    g.arc(30, 30, 14, 0, TAU);
    g.moveTo(2, 30);
    g.lineTo(58, 30);
    g.moveTo(30, 2);
    g.lineTo(30, 58);
    g.strokeStyle = 'rgba(255,255,255,0.07)';
    g.stroke();
  });
  installPadLayout();
  refreshQR();
}

function chromePads(g: CanvasRenderingContext2D): void {
  panel(
    g,
    JOIN_PANEL.x,
    JOIN_PANEL.y,
    JOIN_PANEL.w,
    JOIN_PANEL.h,
    'Join with a phone or iPad',
    'CouchKit.drawQR(ctx, CouchKit.padUrl(), ...)',
  );
  const tx = JOIN_PANEL.x + 212;
  g.fillStyle = C.text;
  g.font = font(14, true);
  g.fillText('Scan, no app install', tx, JOIN_PANEL.y + 84);
  g.fillStyle = C.dim;
  g.font = font(12, false);
  const lines = [
    'Phones become gamepads',
    'with live widget layouts.',
    '',
    'Switch every connected pad',
    'below with sendToPad(-1).',
  ];
  for (let i = 0; i < lines.length; i++) g.fillText(lines[i], tx, JOIN_PANEL.y + 108 + i * 18);

  panel(
    g,
    PRESET_PANEL.x,
    PRESET_PANEL.y,
    PRESET_PANEL.w,
    PRESET_PANEL.h,
    'setPadLayout presets',
    'sendToPad(-1, { couchLayout: phase })',
  );
  for (let i = 0; i < PRESETS.length; i++) {
    const r = presetRow(i);
    well(g, r.x, r.y, r.w, r.h, 8);
    g.fillStyle = C.faint;
    g.font = font(13, true, true);
    g.fillText(String(i + 1), r.x + 12, r.y + 25);
    g.fillStyle = C.text;
    g.font = font(14, true);
    g.fillText(PRESETS[i].name, r.x + 34, r.y + 18);
    g.fillStyle = C.dim;
    g.font = font(11, false, true);
    g.fillText(PRESETS[i].detail, r.x + 34, r.y + 33);
  }

  panel(
    g,
    PAD_PANEL.x,
    PAD_PANEL.y,
    PAD_PANEL.w,
    PAD_PANEL.h,
    'Connected pads',
    'navigator.getGamepads()  gamepadFamily()  gp.family  padStats()',
  );
  g.fillStyle = C.faint;
  g.font = font(10, true, true);
  g.fillText('mx / my', PAD_PANEL.x + 264, PAD_PANEL.y + 28);
  g.fillText('rx / ry', PAD_PANEL.x + 332, PAD_PANEL.y + 28);
  g.fillText('buttons 0..16', PAD_PANEL.x + 392, PAD_PANEL.y + 28);
  for (let i = 0; i < 4; i++) {
    const r = padRow(i);
    well(g, r.x, r.y, r.w, r.h, 10);
  }
  well(g, PAD_STATS_BAR.x, PAD_STATS_BAR.y, PAD_STATS_BAR.w, PAD_STATS_BAR.h, 6);

  panel(
    g,
    LOG_PANEL.x,
    LOG_PANEL.y,
    LOG_PANEL.w,
    LOG_PANEL.h,
    'onPadMessage log',
    'CouchKit.onPadMessage((slot, data, raw) => ...)',
  );
  well(g, LOG_PANEL.x + 12, LOG_PANEL.y + 56, LOG_PANEL.w - 24, LOG_PANEL.h - 68, 8);

  panel(
    g,
    BADGE_PANEL.x,
    BADGE_PANEL.y,
    BADGE_PANEL.w,
    BADGE_PANEL.h,
    'drawPadBadge styles',
    'CouchKit.drawPadBadge(ctx, x, y, r, btn, style)',
  );
  for (let i = 0; i < BADGE_STYLES.length; i++) {
    const b = BADGE_STYLES[i];
    const y = BADGE_PANEL.y + 76 + i * 30;
    g.fillStyle = C.dim;
    g.font = font(12, true, true);
    g.fillText(b.name, BADGE_PANEL.x + 20, y + 4);
    for (let k = 0; k < b.buttons.length; k++) {
      CouchKit.drawPadBadge(g, BADGE_PANEL.x + 130 + k * 40, y, 12, b.buttons[k], b.style);
    }
  }
}

function updatePads(dt: number): void {
  pads.urlPoll -= dt;
  if (pads.urlPoll <= 0) {
    pads.urlPoll = 1;
    refreshQR();
  }
}

function drawScope(x: number, y: number, ax: number, ay: number, color: string): void {
  ctx.drawImage(sprites.scope, x, y);
  const px = x + 30 + clamp(ax, -1, 1) * 26;
  const py = y + 30 + clamp(ay, -1, 1) * 26;
  ctx.strokeStyle = color;
  ctx.lineWidth = 2;
  ctx.beginPath();
  ctx.moveTo(x + 30, y + 30);
  ctx.lineTo(px, py);
  ctx.stroke();
  ctx.fillStyle = color;
  ctx.fillRect(Math.round(px) - 3, Math.round(py) - 3, 6, 6);
}

function fmtStatMs(v: number | undefined): string {
  return typeof v === 'number' && Number.isFinite(v) ? v.toFixed(0) + 'ms' : '—';
}

function fmtOptNum(v: number | undefined, digits: number): string {
  return typeof v === 'number' && Number.isFinite(v) ? v.toFixed(digits) : '—';
}

function drawPads(t: number, list: (Gamepad | null)[]): void {
  if (pads.qr) ctx.drawImage(pads.qr, JOIN_PANEL.x + 16, JOIN_PANEL.y + 60);
  ctx.fillStyle = pads.url ? C.mint : C.faint;
  ctx.font = font(13, true, true);
  ctx.fillText(
    pads.url || 'padUrl() is empty (headless / no server)',
    JOIN_PANEL.x + 16,
    JOIN_PANEL.y + 262,
    JOIN_PANEL.w - 32,
  );

  for (let i = 0; i < PRESETS.length; i++) {
    const r = presetRow(i);
    if (i === pads.active) {
      ctx.fillStyle = C.mint;
      ctx.font = font(11, true);
      ctx.textAlign = 'right';
      ctx.fillText('LIVE', r.x + r.w - 12, r.y + 25);
      ctx.textAlign = 'left';
      ctx.fillRect(r.x, r.y + 8, 3, r.h - 16);
    }
  }
  const fr = presetRow(state.focus[1]);
  if (state.zone === 'content') focusRing(fr, 8);
  const flash = clamp(1 - (t - pads.appliedAt) / 0.5, 0, 1);
  if (flash > 0) {
    const ar = presetRow(pads.active);
    ctx.fillStyle = 'rgba(124,240,200,' + (flash * 0.25).toFixed(2) + ')';
    ctx.fillRect(ar.x, ar.y, ar.w, ar.h);
  }

  const seatStats = typeof CouchKit.padStats === 'function' ? CouchKit.padStats() : [];
  const statsBySlot = new Map<number, CouchPadSeatStats>();
  for (let i = 0; i < seatStats.length; i++) statsBySlot.set(seatStats[i].slot, seatStats[i]);

  ctx.fillStyle = C.dim;
  ctx.font = font(10, true, true);
  ctx.textAlign = 'right';
  ctx.fillText('family(0): ' + CouchKit.gamepadFamily(0), PAD_PANEL.x + PAD_PANEL.w - 16, PAD_PANEL.y + 28);
  ctx.textAlign = 'left';

  let shown = 0;
  for (let s = 0; s < list.length && shown < 4; s++) {
    const gp = list[s];
    if (!gp || !gp.connected) continue;
    drawPadRow(padRow(shown), gp, s, gp.remote ? statsBySlot.get(gp.index) : undefined);
    shown++;
  }
  ctx.font = font(12, false);
  ctx.fillStyle = C.faint;
  for (let i = shown; i < 4; i++) {
    const r = padRow(i);
    ctx.fillText(
      i === 0 ? 'No controllers yet: scan the QR, pair a DualSense / Xbox, or wake the Siri Remote.' : 'open seat',
      r.x + 16,
      r.y + 38,
    );
  }

  const barY = PAD_STATS_BAR.y + 16;
  ctx.font = font(11, true, true);
  ctx.fillStyle = seatStats.length ? C.mint : C.faint;
  ctx.fillText('padStats()', PAD_STATS_BAR.x + 12, barY);
  ctx.font = font(11, false, true);
  if (!seatStats.length) {
    ctx.fillStyle = C.faint;
    ctx.fillText('No phone seats', PAD_STATS_BAR.x + 96, barY, PAD_STATS_BAR.w - 108);
  } else {
    const maxShown = 3;
    const parts = seatStats
      .slice(0, maxShown)
      .map(
        (s) =>
          'P' +
          (s.slot + 1) +
          ' rtt ' +
          fmtStatMs(s.rttP95Ms) +
          ' jit ' +
          fmtStatMs(s.transitJitterP95Ms) +
          ' latch ' +
          s.tapsLatched,
      );
    if (seatStats.length > maxShown) {
      parts.push('+' + (seatStats.length - maxShown) + ' more');
    }
    const summary = parts.join('   ');
    ctx.fillStyle = C.text;
    ctx.fillText(summary, PAD_STATS_BAR.x + 96, barY, PAD_STATS_BAR.w - 108);
  }

  ctx.font = font(12, false, true);
  for (let i = 0; i < pads.log.length; i++) {
    const e = pads.log[i];
    const age = t - e.at;
    ctx.fillStyle = age < 0.6 ? C.mint : i === 0 ? C.text : C.dim;
    ctx.fillText(e.text, LOG_PANEL.x + 24, LOG_PANEL.y + 78 + i * 16, LOG_PANEL.w - 48);
  }
  if (!pads.log.length) {
    ctx.fillStyle = C.faint;
    ctx.fillText('waiting for phone actions (tabs, FOLD, BUZZ, ...)', LOG_PANEL.x + 24, LOG_PANEL.y + 78);
  }

  for (let i = 0; i < BADGE_STYLES.length; i++) {
    if (BADGE_STYLES[i].style !== state.style) continue;
    const y = BADGE_PANEL.y + 76 + i * 30;
    rr(ctx, BADGE_PANEL.x + 12, y - 13, BADGE_PANEL.w - 24, 26, 6);
    ctx.strokeStyle = 'rgba(124,240,200,0.6)';
    ctx.lineWidth = 1;
    ctx.stroke();
  }
}

function drawPadRow(r: Rect, gp: Gamepad, listSlot: number, seatStats?: CouchPadSeatStats): void {
  const style: CouchPadStyle = gp.style || 'xbox';
  const apiFamily: CouchControllerFamily = CouchKit.gamepadFamily(listSlot);
  const family: CouchControllerFamily = gp.family || apiFamily;
  CouchKit.drawPadBadge(ctx, r.x + 30, r.y + 34, 15, 'A', style);
  ctx.fillStyle = C.text;
  ctx.font = font(14, true);
  ctx.fillText(gp.id || 'Controller', r.x + 58, r.y + 22, 180);
  ctx.fillStyle = C.dim;
  ctx.font = font(11, false, true);
  const kind = gp.remote ? 'phone' : gp.isMicroGamepad ? 'micro' : 'extended';
  ctx.fillText('#' + gp.index + '  ' + family + '  ' + kind, r.x + 58, r.y + 40, 180);
  ctx.fillText(style + '  ' + gp.axes[0].toFixed(2) + ' ' + gp.axes[1].toFixed(2), r.x + 58, r.y + 56, 180);
  drawScope(r.x + 246, r.y + 4, gp.axes[0], gp.axes[1], C.mint);
  drawScope(r.x + 314, r.y + 4, gp.axes[2], gp.axes[3], C.pink);
  const lx = r.x + 380;
  const ly = r.y + 14;
  ctx.drawImage(sprites.leds, lx, ly);
  ctx.fillStyle = 'rgba(124,240,200,0.6)';
  for (let b = 0; b < 17; b++) {
    if (gp.buttons[b] && gp.buttons[b].pressed) {
      ctx.fillRect(lx + b * (LED.w + LED.gap), ly, LED.w, LED.h);
    }
  }
  ctx.font = font(11, false, true);
  if (seatStats) {
    ctx.fillStyle = C.mint;
    ctx.fillText(
      'phone  rtt p95 ' +
        fmtStatMs(seatStats.rttP95Ms) +
        '  jit p95 ' +
        fmtStatMs(seatStats.transitJitterP95Ms) +
        '  latched ' +
        seatStats.tapsLatched,
      lx,
      r.y + 56,
      396,
    );
  } else {
    ctx.fillStyle = C.faint;
    ctx.fillText('gamepadFamily(' + listSlot + '): ' + apiFamily + '  style: ' + style, lx, r.y + 56, 396);
  }
}

function inputPads(a: InputAction): void {
  if (a === 'up') {
    if (state.focus[1] === 0) {
      setZone('tabs');
      return;
    }
    moveFocus(PRESETS.length, -1);
  } else if (a === 'down') {
    if (state.focus[1] < PRESETS.length - 1) moveFocus(PRESETS.length, 1);
  } else if (a === 'select') {
    applyPreset(state.focus[1]);
  }
}

// ------------------------------------------------------------------ page 3: audio
const HAPTIC_STRENGTH: Readonly<Record<HapticPresetName, number>> = {
  light: 0.35,
  medium: 0.6,
  heavy: 1,
  success: 0.8,
  error: 0.9,
};
const DUCK = { factor: 0.3, ms: 600 } as const;
const DUCK_ATTACK = clamp(DUCK.ms * 0.2, 20, 150);
const DUCK_RELEASE = clamp(DUCK.ms * 0.35, 30, 400);
const DUCK_HOLD = Math.max(0, DUCK.ms - DUCK_ATTACK - DUCK_RELEASE);

const FOLEY_PRESETS: readonly CouchFoleyPreset[] = [
  'uiTick',
  'confirm',
  'error',
  'cardSlide',
  'chipClink',
  'buzzer',
  'fanfare',
];
const HAPTIC_PRESETS: readonly HapticPresetName[] = ['light', 'medium', 'heavy', 'success', 'error'];

function makeSoundItem(def: SoundItemDef, col: number, row: number): SoundItem {
  return { ...def, col, row, flash: 0 };
}

const SOUND_COLUMNS: readonly SoundColumn[] = [
  {
    title: 'Foley presets',
    sub: 'CouchKit.playFoley(name)',
    color: C.mint,
    items: FOLEY_PRESETS.map((n, ri) =>
      makeSoundItem(
        {
          label: n,
          api: "playFoley('" + n + "')",
          run: () => CouchKit.playFoley(n),
          kind: 'foley',
        },
        0,
        ri,
      ),
    ),
  },
  {
    title: 'Music & synth',
    sub: 'playMusic  duckMusic  playTone  playNoise',
    color: C.gold,
    items: (
      [
        { label: 'Jazz loop', api: "playMusic('jazz')  stopMusic()", run: () => toggleMusic(), kind: 'music' },
        {
          label: 'Duck music',
          api: 'duckMusic(' + DUCK.factor + ', ' + DUCK.ms + ')',
          run: () => triggerDuck(),
          kind: 'duck',
        },
        {
          label: 'Tone sweep',
          api: 'playTone(220, 420, 3, 0.2, 1760)',
          run: () => CouchKit.playTone(220, 420, 3, 0.2, 1760),
          kind: 'synth',
        },
        {
          label: 'Snare',
          api: 'playNoise(140, 0.35) + playTone',
          run: () => {
            CouchKit.playNoise(140, 0.35, 0);
            CouchKit.playTone(190, 70, 2, 0.22, 110);
          },
          kind: 'synth',
        },
        {
          label: 'Whoosh',
          api: 'playNoise(460, 0.28, 1200)',
          run: () => CouchKit.playNoise(460, 0.28, 1200),
          kind: 'synth',
        },
      ] satisfies SoundItemDef[]
    ).map((def, ri) => makeSoundItem(def, 1, ri)),
  },
  {
    title: 'Haptics',
    sub: 'CouchKit.haptic(kind)',
    color: C.pink,
    items: HAPTIC_PRESETS.map((k, ri) =>
      makeSoundItem(
        {
          label: k,
          api: "haptic('" + k + "')",
          run: () => {
            CouchKit.haptic(k);
            hapticRing(k);
          },
          kind: 'haptic',
        },
        2,
        ri,
      ),
    ),
  },
];

const SOUND_ITEMS: SoundItem[] = SOUND_COLUMNS.flatMap((col) => col.items);

const audio: AudioState = {
  music: false,
  duckAt: -99,
  rings: [],
  meter: new Array<number>(7).fill(0),
};
const SND_COL = { x: 24, w: 400, gx: 416, rowY: CONTENT_Y + 56, rowH: 46 } as const;

function soundRow(it: SoundItem): Rect {
  return { x: SND_COL.x + it.col * SND_COL.gx + 12, y: SND_COL.rowY + it.row * SND_COL.rowH, w: SND_COL.w - 24, h: 40 };
}

function toggleMusic(): void {
  audio.music = !audio.music;
  if (audio.music) CouchKit.playMusic('jazz', 0.5);
  else CouchKit.stopMusic();
}

function triggerDuck(): void {
  CouchKit.duckMusic(DUCK.factor, DUCK.ms);
  audio.duckAt = state.t;
}

function duckGain(ms: number): number {
  if (ms < 0 || ms > DUCK.ms) return 1;
  const low = DUCK.factor;
  if (ms < DUCK_ATTACK) return lerp(1, low, smooth(ms / DUCK_ATTACK));
  if (ms < DUCK_ATTACK + DUCK_HOLD) return low;
  return lerp(low, 1, smooth((ms - DUCK_ATTACK - DUCK_HOLD) / DUCK_RELEASE));
}

function hapticRing(kind: HapticPresetName): void {
  audio.rings.push({ at: state.t, s: HAPTIC_STRENGTH[kind] || 0.5, kind });
  if (audio.rings.length > 8) audio.rings.shift();
}

const DUCK_BOX: Rect = { x: SND_COL.x + SND_COL.gx + 12, y: 392, w: SND_COL.w - 24, h: 272 };
const METER_BOX: Rect = { x: SND_COL.x + 12, y: 470, w: SND_COL.w - 24, h: 194 };
const RING_BOX: Rect = { x: SND_COL.x + 2 * SND_COL.gx + 12, y: 392, w: SND_COL.w - 24, h: 272 };

function duckPoint(ms: number, gain: number): Point {
  const gx = DUCK_BOX.x + 16;
  const gw = DUCK_BOX.w - 32;
  const gy = DUCK_BOX.y + 46;
  const gh = DUCK_BOX.h - 110;
  return { x: gx + (ms / (DUCK.ms + 200)) * gw, y: gy + (1 - gain) * gh };
}

function chromeAudio(g: CanvasRenderingContext2D): void {
  SOUND_COLUMNS.forEach((col, ci) => {
    const x = SND_COL.x + ci * SND_COL.gx;
    panel(g, x, CONTENT_Y, SND_COL.w, 592, col.title, col.sub);
  });
  for (const it of SOUND_ITEMS) {
    const r = soundRow(it);
    well(g, r.x, r.y, r.w, r.h, 8);
    g.beginPath();
    g.arc(r.x + 20, r.y + 20, 6, 0, TAU);
    g.fillStyle = SOUND_COLUMNS[it.col].color;
    g.fill();
    g.fillStyle = C.text;
    g.font = font(14, true);
    g.fillText(it.label, r.x + 38, r.y + 25);
    g.fillStyle = C.faint;
    g.font = font(10, false, true);
    g.textAlign = 'right';
    g.fillText(it.api, r.x + r.w - 12, r.y + 25, 220);
    g.textAlign = 'left';
  }
  well(g, METER_BOX.x, METER_BOX.y, METER_BOX.w, METER_BOX.h, 10);
  g.fillStyle = C.dim;
  g.font = font(11, true);
  g.fillText('TRIGGER ACTIVITY (visual only)', METER_BOX.x + 14, METER_BOX.y + 22);
  g.font = font(9, true, true);
  g.fillStyle = C.faint;
  for (let i = 0; i < 7; i++) {
    g.save();
    g.translate(METER_BOX.x + 30 + i * 49, METER_BOX.y + METER_BOX.h - 10);
    g.textAlign = 'center';
    g.fillText(SOUND_COLUMNS[0].items[i].label.slice(0, 6), 0, 0);
    g.restore();
  }

  well(g, DUCK_BOX.x, DUCK_BOX.y, DUCK_BOX.w, DUCK_BOX.h, 10);
  g.fillStyle = C.dim;
  g.font = font(11, true);
  g.fillText(
    'DUCK ENVELOPE  attack ' + DUCK_ATTACK + 'ms  hold ' + DUCK_HOLD + 'ms  release ' + DUCK_RELEASE + 'ms',
    DUCK_BOX.x + 14,
    DUCK_BOX.y + 22,
    DUCK_BOX.w - 28,
  );
  const top = duckPoint(0, 1);
  const bot = duckPoint(0, DUCK.factor);
  g.strokeStyle = 'rgba(255,255,255,0.08)';
  g.lineWidth = 1;
  g.setLineDash([4, 4]);
  g.beginPath();
  g.moveTo(top.x, top.y);
  g.lineTo(DUCK_BOX.x + DUCK_BOX.w - 16, top.y);
  g.moveTo(bot.x, bot.y);
  g.lineTo(DUCK_BOX.x + DUCK_BOX.w - 16, bot.y);
  g.stroke();
  g.setLineDash([]);
  g.fillStyle = C.faint;
  g.font = font(10, false, true);
  g.fillText('1.0x', DUCK_BOX.x + DUCK_BOX.w - 44, top.y - 4);
  g.fillText(DUCK.factor.toFixed(1) + 'x', DUCK_BOX.x + DUCK_BOX.w - 44, bot.y - 4);
  g.beginPath();
  for (let ms = 0; ms <= DUCK.ms + 200; ms += 10) {
    const p = duckPoint(ms, duckGain(ms - 100));
    if (ms === 0) g.moveTo(p.x, p.y);
    else g.lineTo(p.x, p.y);
  }
  g.strokeStyle = C.gold;
  g.lineWidth = 2;
  g.stroke();

  well(g, RING_BOX.x, RING_BOX.y, RING_BOX.w, RING_BOX.h, 10);
  g.fillStyle = C.dim;
  g.font = font(11, true);
  g.fillText('PULSE VISUALIZER  controllers + phones', RING_BOX.x + 14, RING_BOX.y + 22);
  const cx = RING_BOX.x + RING_BOX.w / 2;
  const cy = RING_BOX.y + RING_BOX.h / 2 + 10;
  g.strokeStyle = 'rgba(255,255,255,0.06)';
  for (let k = 1; k <= 4; k++) {
    g.beginPath();
    g.arc(cx, cy, k * 26, 0, TAU);
    g.stroke();
  }
}

function updateAudio(dt: number): void {
  for (const it of SOUND_ITEMS) it.flash = Math.max(0, it.flash - dt * 2.2);
  for (let i = 0; i < 7; i++) audio.meter[i] = Math.max(0, audio.meter[i] - dt * 0.9);
}

function drawAudio(t: number): void {
  for (const it of SOUND_ITEMS) {
    if (it.flash <= 0) continue;
    const r = soundRow(it);
    ctx.fillStyle = 'rgba(255,255,255,' + (it.flash * 0.18).toFixed(3) + ')';
    ctx.fillRect(r.x, r.y, r.w, r.h);
  }
  const jazz = SOUND_ITEMS.find((i) => i.kind === 'music');
  if (jazz) {
    const jr = soundRow(jazz);
    rr(ctx, jr.x + 116, jr.y + 11, 44, 18, 9);
    ctx.fillStyle = audio.music ? C.gold : '#273046';
    ctx.fill();
    ctx.fillStyle = audio.music ? '#1a1300' : C.dim;
    ctx.font = font(10, true);
    ctx.textAlign = 'center';
    ctx.fillText(audio.music ? 'ON' : 'OFF', jr.x + 138, jr.y + 24);
    ctx.textAlign = 'left';
  }
  if (state.zone === 'content') focusRing(soundRow(SOUND_ITEMS[state.focus[2]]), 8);

  const bw = 30;
  for (let i = 0; i < 7; i++) {
    const v = audio.meter[i];
    const idle = 0.04 + 0.03 * Math.sin(t * 3 + i);
    const h = Math.round((v + idle) * (METER_BOX.h - 60));
    const x = METER_BOX.x + 15 + i * 49;
    const y = METER_BOX.y + METER_BOX.h - 24 - h;
    ctx.fillStyle = v > 0.05 ? C.mint : '#1f3a36';
    ctx.fillRect(x, y, bw, h);
  }

  const ms = (t - audio.duckAt) * 1000;
  const g = duckGain(ms);
  const p = duckPoint(clamp(ms + 100, 0, DUCK.ms + 200), g);
  if (ms <= DUCK.ms + 100) {
    ctx.strokeStyle = 'rgba(255,207,90,0.5)';
    ctx.lineWidth = 1;
    ctx.beginPath();
    ctx.moveTo(p.x, DUCK_BOX.y + 40);
    ctx.lineTo(p.x, DUCK_BOX.y + DUCK_BOX.h - 60);
    ctx.stroke();
    ctx.fillStyle = C.gold;
    ctx.fillRect(Math.round(p.x) - 4, Math.round(p.y) - 4, 8, 8);
  }
  const barX = DUCK_BOX.x + 16;
  const barY = DUCK_BOX.y + DUCK_BOX.h - 40;
  const barW = DUCK_BOX.w - 120;
  ctx.fillStyle = '#1b2232';
  ctx.fillRect(barX, barY, barW, 16);
  ctx.fillStyle = audio.music ? C.gold : '#6b5a2a';
  ctx.fillRect(barX, barY, Math.round(barW * g), 16);
  ctx.fillStyle = C.text;
  ctx.font = font(12, true, true);
  ctx.fillText('gain ' + g.toFixed(2) + 'x', barX + barW + 12, barY + 13);
  if (!audio.music) {
    ctx.fillStyle = C.faint;
    ctx.font = font(10, false);
    ctx.fillText('start the jazz loop to hear the dip', barX, barY - 8);
  }

  const cx = RING_BOX.x + RING_BOX.w / 2;
  const cy = RING_BOX.y + RING_BOX.h / 2 + 10;
  let live = 0;
  for (const ring of audio.rings) {
    const age = t - ring.at;
    if (age > 1.2) continue;
    live++;
    const k = age / 1.2;
    ctx.beginPath();
    ctx.arc(cx, cy, 14 + k * 110 * ring.s, 0, TAU);
    ctx.lineWidth = 2 + ring.s * 6 * (1 - k);
    ctx.strokeStyle =
      (ring.kind === 'error'
        ? 'rgba(255,93,93,'
        : ring.kind === 'success'
          ? 'rgba(88,224,124,'
          : 'rgba(255,111,168,') +
      (1 - k).toFixed(2) +
      ')';
    ctx.stroke();
  }
  ctx.beginPath();
  ctx.arc(cx, cy, 10 + (live ? 3 : 0), 0, TAU);
  ctx.fillStyle = live ? C.pink : '#3a2433';
  ctx.fill();
}

function inputAudio(a: InputAction): void {
  const cur = SOUND_ITEMS[state.focus[2]];
  const colItems = SOUND_COLUMNS[cur.col].items;
  if (a === 'up') {
    if (cur.row === 0) {
      setZone('tabs');
      return;
    }
    state.focus[2] = SOUND_ITEMS.indexOf(colItems[cur.row - 1]);
    CouchKit.playFoley('uiTick');
  } else if (a === 'down') {
    if (cur.row < colItems.length - 1) {
      state.focus[2] = SOUND_ITEMS.indexOf(colItems[cur.row + 1]);
      CouchKit.playFoley('uiTick');
    }
  } else if (a === 'left' || a === 'right') {
    const nextCol = (cur.col + (a === 'right' ? 1 : SOUND_COLUMNS.length - 1)) % SOUND_COLUMNS.length;
    const targetCol = SOUND_COLUMNS[nextCol].items;
    const targetRow = Math.min(cur.row, targetCol.length - 1);
    state.focus[2] = SOUND_ITEMS.indexOf(targetCol[targetRow]);
    CouchKit.playFoley('uiTick');
  } else if (a === 'select') {
    const it = SOUND_ITEMS[state.focus[2]];
    it.run();
    it.flash = 1;
    if (it.kind === 'foley') audio.meter[it.row] = 1;
  }
}

// ------------------------------------------------------------------ page 4: stress lab
const LAB_MODES: readonly LabModeDef[] = [
  {
    id: 'cached',
    label: 'CACHED',
    unit: 'sprites',
    steps: [50, 200, 500, 1000, 2000],
    desc: 'CACHED: integer drawImage blits (fast path)',
    color: C.mint,
  },
  {
    id: 'heavy',
    label: 'HEAVY',
    unit: 'bunnies',
    steps: [50, 200, 500, 1000, 2000],
    desc: 'HEAVY: live bezier + shadowBlur + lighter',
    color: C.pink,
  },
  {
    id: 'swarm',
    label: 'SWARM #1',
    unit: 'bullets',
    steps: [500, 1000, 1500, 2500, 4000],
    desc: 'SWARM (#1 bridge): 1 JS->Swift draw call per bullet',
    color: C.gold,
  },
  {
    id: 'overdraw',
    label: 'OVERDRAW #2',
    unit: 'layers',
    steps: [2, 4, 8, 14, 22],
    desc: 'OVERDRAW (#2 GPU): rotated alpha layers + lighter + blur',
    color: C.blue,
  },
];
const BUNNY_MAX = 4000;
const ARENA: Rect = { x: 24, y: CONTENT_Y, w: 840, h: 592 };
const FIELD: Rect = { x: ARENA.x + 12, y: ARENA.y + 56, w: ARENA.w - 24, h: ARENA.h - 68 };
const PERF_PANEL: Rect = { x: 880, y: CONTENT_Y, w: 376, h: 266 };
const RGB_PANEL: Rect = { x: 880, y: 360, w: 376, h: 100 };
const SIRI_PANEL: Rect = { x: 880, y: 472, w: 376, h: 204 };
const RGB_BARS: readonly RgbBarDef[] = [
  { label: 'R', color: '#FF0000' },
  { label: 'G', color: '#00FF00' },
  { label: 'B', color: '#0000FF' },
  { label: 'W', color: '#FFFFFF' },
  { label: 'K', color: '#000000' },
];
const SIRI_KEYS: readonly SiriKeyDef[] = [
  { b: 12, label: 'UP' },
  { b: 13, label: 'DOWN' },
  { b: 14, label: 'LEFT' },
  { b: 15, label: 'RIGHT' },
  { b: 0, label: 'SELECT' },
];
const BUNNY_COLORS: readonly string[] = ['#7cf0c8', '#ffcf5a', '#ff6fa8', '#5cb8ff'];
const SPRITE = 24;

const lab: LabState = {
  mode: 0,
  step: 0,
  get heavy(): boolean {
    return this.mode === 1;
  },
  set heavy(v: boolean) {
    this.mode = v ? 1 : 0;
  },
  x: new Float32Array(BUNNY_MAX),
  y: new Float32Array(BUNNY_MAX),
  vx: new Float32Array(BUNNY_MAX),
  vy: new Float32Array(BUNNY_MAX),
  c: new Uint8Array(BUNNY_MAX),
  counts: {},
  flash: {},
  axes: { x: 0, y: 0, id: '', trail: [] },
  frameMs: new Float32Array(60),
  workMs: new Float32Array(60),
  head: 0,
  fpsEma: 60,
  lastWork: 0,
};
SIRI_KEYS.forEach((k) => {
  lab.counts[k.b] = 0;
  lab.flash[k.b] = 0;
});

function siriCount(b: number): void {
  if (lab.counts[b] === undefined) return;
  lab.counts[b]++;
  lab.flash[b] = 1;
}

function initLab(): void {
  for (let i = 0; i < BUNNY_MAX; i++) {
    lab.x[i] = rnd() * (FIELD.w - SPRITE);
    lab.y[i] = rnd() * (FIELD.h * 0.5);
    lab.vx[i] = (rnd() - 0.5) * 360;
    lab.vy[i] = (rnd() - 0.5) * 200;
    lab.c[i] = i % BUNNY_COLORS.length;
  }
  sprites.bunnies = BUNNY_COLORS.map((col) => makeCanvas(SPRITE, SPRITE, (g) => paintBunny(g, col)));
  sprites.glowLayers = BUNNY_COLORS.map((col) =>
    makeCanvas(360, 360, (g) => {
      const gr = g.createRadialGradient(180, 180, 14, 180, 180, 172);
      gr.addColorStop(0, col);
      gr.addColorStop(0.45, col + '66');
      gr.addColorStop(1, 'rgba(0,0,0,0)');
      g.fillStyle = gr;
      g.fillRect(0, 0, 360, 360);
      g.strokeStyle = col;
      g.globalAlpha = 0.55;
      g.lineWidth = 3;
      rr(g, 36, 36, 288, 288, 48);
      g.stroke();
    }),
  );
}

function bunnyShape(g: CanvasRenderingContext2D, ox: number, oy: number): void {
  g.moveTo(ox + 12, oy + 23);
  g.bezierCurveTo(ox + 3, oy + 23, ox + 2, oy + 13, ox + 7, oy + 10);
  g.bezierCurveTo(ox + 5, oy + 1, ox + 9, oy + 0, ox + 10, oy + 8);
  g.bezierCurveTo(ox + 11, oy + 0, ox + 16, oy + 0, ox + 15, oy + 9);
  g.bezierCurveTo(ox + 22, oy + 12, ox + 21, oy + 23, ox + 12, oy + 23);
}

function paintBunny(g: CanvasRenderingContext2D, col: string): void {
  const gr = g.createLinearGradient(0, 0, 0, SPRITE);
  gr.addColorStop(0, '#ffffff');
  gr.addColorStop(0.45, col);
  gr.addColorStop(1, col);
  g.beginPath();
  bunnyShape(g, 0, 0);
  g.fillStyle = gr;
  g.fill();
  g.strokeStyle = 'rgba(0,0,0,0.45)';
  g.lineWidth = 1;
  g.stroke();
  g.fillStyle = '#0b0f18';
  g.fillRect(9, 14, 2, 2);
  g.fillRect(14, 14, 2, 2);
}

function updateLab(dt: number, list: (Gamepad | null)[]): void {
  const mode = LAB_MODES[lab.mode];
  const n = mode.steps[lab.step];
  if (lab.mode === 0 || lab.mode === 1) {
    const maxX = FIELD.w - SPRITE;
    const maxY = FIELD.h - SPRITE;
    const grav = 900 * dt;
    for (let i = 0; i < n; i++) {
      let vy = lab.vy[i] + grav;
      let x = lab.x[i] + lab.vx[i] * dt;
      let y = lab.y[i] + vy * dt;
      if (x < 0) {
        x = 0;
        lab.vx[i] = -lab.vx[i];
      } else if (x > maxX) {
        x = maxX;
        lab.vx[i] = -lab.vx[i];
      }
      if (y > maxY) {
        y = maxY;
        vy = -vy * 0.85;
        if (rnd() < 0.5) vy -= 120 + rnd() * 520;
      } else if (y < 0) {
        y = 0;
        vy = 0;
      }
      lab.x[i] = x;
      lab.y[i] = y;
      lab.vy[i] = vy;
    }
  } else if (lab.mode === 2) {
    const maxX = FIELD.w - 6;
    const maxY = FIELD.h - 6;
    for (let i = 0; i < n; i++) {
      let x = lab.x[i] + lab.vx[i] * dt;
      let y = lab.y[i] + lab.vy[i] * dt;
      if (x < 0) {
        x = 0;
        lab.vx[i] = Math.abs(lab.vx[i]);
      } else if (x > maxX) {
        x = maxX;
        lab.vx[i] = -Math.abs(lab.vx[i]);
      }
      if (y < 0) {
        y = 0;
        lab.vy[i] = Math.abs(lab.vy[i]);
      } else if (y > maxY) {
        y = maxY;
        lab.vy[i] = -Math.abs(lab.vy[i]);
      }
      lab.x[i] = x;
      lab.y[i] = y;
    }
  }
  for (const k of SIRI_KEYS) lab.flash[k.b] = Math.max(0, lab.flash[k.b] - dt * 3);

  let src: Gamepad | null = null;
  for (let s = 0; s < list.length; s++) {
    const gp = list[s];
    if (gp && gp.connected && gp.isMicroGamepad) {
      src = gp;
      break;
    }
  }
  if (!src) {
    for (let s = 0; s < list.length; s++) {
      const gp = list[s];
      if (gp && gp.connected) {
        src = gp;
        break;
      }
    }
  }
  const ax = lab.axes;
  ax.id = src ? (src.id || 'pad') + (src.isMicroGamepad ? '' : '  (no Siri Remote)') : 'no pad connected';
  ax.x = src ? src.axes[0] : 0;
  ax.y = src ? src.axes[1] : 0;
  ax.trail.push(ax.x, ax.y);
  if (ax.trail.length > 40) ax.trail.splice(0, 2);
}

function chromeLab(g: CanvasRenderingContext2D): void {
  panel(g, ARENA.x, ARENA.y, ARENA.w, ARENA.h, 'Hardware Stress Arena', 'CACHED  HEAVY  SWARM (#1 bridge)  OVERDRAW (#2 GPU)');
  well(g, FIELD.x, FIELD.y, FIELD.w, FIELD.h, 10, '#070a12');
  g.save();
  rr(g, FIELD.x, FIELD.y, FIELD.w, FIELD.h, 10);
  g.clip();
  g.strokeStyle = 'rgba(255,255,255,0.035)';
  g.lineWidth = 1;
  g.beginPath();
  for (let x = FIELD.x + 0.5; x < FIELD.x + FIELD.w; x += 32) {
    g.moveTo(x, FIELD.y);
    g.lineTo(x, FIELD.y + FIELD.h);
  }
  for (let y = FIELD.y + 0.5; y < FIELD.y + FIELD.h; y += 32) {
    g.moveTo(FIELD.x, y);
    g.lineTo(FIELD.x + FIELD.w, y);
  }
  g.stroke();
  g.restore();

  panel(
    g,
    PERF_PANEL.x,
    PERF_PANEL.y,
    PERF_PANEL.w,
    PERF_PANEL.h,
    'CouchKit.perf()',
    'frame, Metal Canvas2D & canvas telemetry',
  );
  panel(g, RGB_PANEL.x, RGB_PANEL.y, RGB_PANEL.w, RGB_PANEL.h, 'IOSurface pure RGB bars', null);
  g.font = font(11, true, true);
  g.textAlign = 'center';
  for (let i = 0; i < RGB_BARS.length; i++) {
    const bx = RGB_PANEL.x + 16 + i * 70;
    g.fillStyle = C.text;
    g.fillText(RGB_BARS[i].label, bx + 30, RGB_PANEL.y + 88);
  }
  g.textAlign = 'left';
  g.fillStyle = C.faint;
  g.font = font(10, false, true);
  g.textAlign = 'right';
  g.fillText('#FF0000 #00FF00 #0000FF', RGB_PANEL.x + RGB_PANEL.w - 16, RGB_PANEL.y + 28);
  g.textAlign = 'left';

  panel(
    g,
    SIRI_PANEL.x,
    SIRI_PANEL.y,
    SIRI_PANEL.w,
    SIRI_PANEL.h,
    'Siri Remote event counter',
    'buttons[12..15] pulses  buttons[0]  axes[0..1]',
  );
  g.font = font(10, true);
  for (let i = 0; i < SIRI_KEYS.length; i++) {
    const r = siriCell(i);
    well(g, r.x, r.y, r.w, r.h, 8);
    g.fillStyle = C.faint;
    g.textAlign = 'center';
    g.fillText(SIRI_KEYS[i].label, r.x + r.w / 2, r.y + 16);
    g.textAlign = 'left';
  }
  const t = siriTouch();
  well(g, t.x, t.y, t.w, t.h, 10);
  g.strokeStyle = 'rgba(255,255,255,0.08)';
  g.beginPath();
  g.moveTo(t.x + t.w / 2, t.y + 6);
  g.lineTo(t.x + t.w / 2, t.y + t.h - 6);
  g.moveTo(t.x + 6, t.y + t.h / 2);
  g.lineTo(t.x + t.w - 6, t.y + t.h / 2);
  g.stroke();
}

function siriCell(i: number): Rect {
  return { x: SIRI_PANEL.x + 16 + i * 52, y: SIRI_PANEL.y + 60, w: 48, h: 52 };
}

function siriTouch(): Rect {
  return { x: SIRI_PANEL.x + 282, y: SIRI_PANEL.y + 60, w: 80, h: 80 };
}

function drawBunnies(n: number, t: number): void {
  const ox = FIELD.x;
  const oy = FIELD.y;
  if (lab.mode === 0) {
    const spr = sprites.bunnies;
    for (let i = 0; i < n; i++) ctx.drawImage(spr[lab.c[i]], (ox + lab.x[i]) | 0, (oy + lab.y[i]) | 0);
    return;
  }
  if (lab.mode === 1) {
    ctx.save();
    ctx.globalCompositeOperation = 'lighter';
    ctx.shadowBlur = 8;
    for (let c = 0; c < BUNNY_COLORS.length; c++) {
      ctx.fillStyle = BUNNY_COLORS[c];
      ctx.shadowColor = BUNNY_COLORS[c];
      ctx.beginPath();
      for (let i = c; i < n; i += BUNNY_COLORS.length) bunnyShape(ctx, ox + lab.x[i], oy + lab.y[i]);
      ctx.fill();
    }
    ctx.restore();
    return;
  }
  if (lab.mode === 2) {
    // #1 Bridge Ceiling: one JS->Swift draw call per bullet (grouped by color to measure call dispatch overhead).
    for (let c = 0; c < BUNNY_COLORS.length; c++) {
      ctx.fillStyle = BUNNY_COLORS[c];
      for (let i = c; i < n; i += BUNNY_COLORS.length) {
        ctx.fillRect((ox + lab.x[i]) | 0, (oy + lab.y[i]) | 0, 5, 5);
      }
    }
    return;
  }
  // #2 Fill-Rate / GPU Ceiling: rotated translucent sprites + additive lighter glow + optional blur filter.
  ctx.save();
  rr(ctx, FIELD.x, FIELD.y, FIELD.w, FIELD.h, 10);
  ctx.clip();
  ctx.globalCompositeOperation = 'lighter';
  ctx.globalAlpha = 0.52;
  const cx = FIELD.x + FIELD.w * 0.5;
  const cy = FIELD.y + FIELD.h * 0.5;
  for (let i = 0; i < n; i++) {
    const ang = t * (0.45 + (i % 5) * 0.14) * (i % 2 ? 1 : -1) + i * 0.62;
    const rad = 40 + (i % 4) * 58;
    const px = cx + Math.cos(ang * 0.9) * rad;
    const py = cy + Math.sin(ang * 1.1) * (rad * 0.55);
    const sc = 0.85 + 0.35 * Math.sin(t * 1.3 + i);
    ctx.save();
    ctx.translate(px, py);
    ctx.rotate(ang);
    ctx.scale(sc, sc);
    if (nativeFilter && lab.step === 4 && i === n - 1) ctx.filter = 'blur(4px)';
    ctx.drawImage(sprites.glowLayers[i % sprites.glowLayers.length], -180, -180);
    ctx.restore();
  }
  ctx.restore();
}

function perfSnapshot(): PerfSnapshot {
  const p = CouchKit.perf();
  if (p) return { p, native: true };
  const n = lab.frameMs.length;
  let sum = 0;
  let max = 0;
  let wsum = 0;
  for (let i = 0; i < n; i++) {
    sum += lab.frameMs[i];
    wsum += lab.workMs[i];
    if (lab.workMs[i] > max) max = lab.workMs[i];
  }
  return {
    native: false,
    p: { fps: sum > 0 ? 1000 / (sum / n) : 0, avgTickMs: wsum / n, maxTickMs: max, avgPresentMs: 0, hitches: 0 },
  };
}

function drawLab(t: number): void {
  const mode = LAB_MODES[lab.mode];
  const n = mode.steps[lab.step];
  drawBunnies(n, t);

  ctx.font = font(13, true, true);
  ctx.fillStyle = C.text;
  ctx.textAlign = 'right';
  ctx.fillText(n + ' ' + mode.unit, ARENA.x + ARENA.w - 16, ARENA.y + 28);
  ctx.fillStyle = mode.color;
  ctx.font = font(11, true);
  ctx.fillText(mode.desc, ARENA.x + ARENA.w - 16, ARENA.y + 46);
  ctx.textAlign = 'left';
  for (let i = 0; i < mode.steps.length; i++) {
    const x = ARENA.x + 360 + i * 40;
    ctx.fillStyle = i === lab.step ? mode.color : i < lab.step ? 'rgba(124,240,200,0.35)' : '#222b3d';
    ctx.fillRect(x, ARENA.y + 22, 34, 6);
  }

  const snapP = perfSnapshot();
  const p = snapP.p;
  const hasMetalTelemetry =
    p.metalCanvasActive !== undefined ||
    p.metalRoutedDraws !== undefined ||
    p.metalFallbacks !== undefined ||
    p.metalReadbacks !== undefined ||
    p.metalTextureMB !== undefined;
  const rendererLabel = !snapP.native
    ? 'Browser / CPU'
    : !hasMetalTelemetry
      ? 'CPU'
      : p.metalCanvasActive
        ? 'Metal ON'
        : 'Metal OFF';
  const rows: readonly (readonly [string, string, string?])[] = [
    ['fps', fmtOptNum(p.fps, 1)],
    ['avgTickMs', fmtOptNum(p.avgTickMs, 2), p.avgTickMs > 12 ? C.red : undefined],
    ['maxTickMs', fmtOptNum(p.maxTickMs, 2)],
    ['avgRasterMs', fmtOptNum(p.avgRasterMs, 2)],
    ['avgPresentMs', fmtOptNum(p.avgPresentMs, 2)],
    ['hitches', String(p.hitches)],
    ['renderer', rendererLabel, p.metalCanvasActive ? C.mint : C.dim],
    ['metalTexMB', fmtOptNum(p.metalTextureMB, 1)],
    ['metalRouted', fmtOptNum(p.metalRoutedDraws, 0)],
    ['metalFallbacks', fmtOptNum(p.metalFallbacks, 0)],
    [
      'metalReadbacks',
      fmtOptNum(p.metalReadbacks, 0),
      typeof p.metalReadbacks === 'number' && p.metalReadbacks > 0 ? C.gold : undefined,
    ],
    ['canvasMB', fmtOptNum(p.totalCanvasMB, 1)],
    ['offscreen', fmtOptNum(p.offscreenCount, 0) + ' / ' + fmtOptNum(p.peakOffscreenCount, 0)],
    ['source', snapP.native ? 'native' : 'JS fallback'],
  ];
  ctx.font = font(11, false, true);
  for (let i = 0; i < rows.length; i++) {
    const col = i % 2;
    const row = (i / 2) | 0;
    const x = PERF_PANEL.x + 16 + col * 178;
    const y = PERF_PANEL.y + 66 + row * 18;
    ctx.fillStyle = C.faint;
    ctx.fillText(rows[i][0], x, y);
    ctx.fillStyle = rows[i][2] || C.text;
    ctx.textAlign = 'right';
    ctx.fillText(rows[i][1], x + 164, y);
    ctx.textAlign = 'left';
  }
  drawSparkline(PERF_PANEL.x + 16, PERF_PANEL.y + 186, PERF_PANEL.w - 32, 68);

  for (let i = 0; i < RGB_BARS.length; i++) {
    ctx.fillStyle = RGB_BARS[i].color;
    ctx.fillRect(RGB_PANEL.x + 16 + i * 70, RGB_PANEL.y + 36, 60, 36);
  }
  ctx.strokeStyle = 'rgba(255,255,255,0.25)';
  ctx.lineWidth = 1;
  ctx.strokeRect(RGB_PANEL.x + 16 + 4 * 70 + 0.5, RGB_PANEL.y + 36.5, 59, 35);

  ctx.font = font(18, true, true);
  ctx.textAlign = 'center';
  for (let i = 0; i < SIRI_KEYS.length; i++) {
    const k = SIRI_KEYS[i];
    const r = siriCell(i);
    const f = lab.flash[k.b];
    if (f > 0) {
      ctx.fillStyle = 'rgba(124,240,200,' + (f * 0.35).toFixed(2) + ')';
      ctx.fillRect(r.x, r.y, r.w, r.h);
    }
    ctx.fillStyle = f > 0 ? C.mint : C.text;
    ctx.fillText(String(lab.counts[k.b]), r.x + r.w / 2, r.y + 40);
  }
  ctx.textAlign = 'left';
  const ax = lab.axes;
  const tp = siriTouch();
  for (let i = 0; i < ax.trail.length; i += 2) {
    ctx.fillStyle = 'rgba(92,184,255,' + ((i / ax.trail.length) * 0.6).toFixed(2) + ')';
    ctx.fillRect(
      Math.round(tp.x + 40 + clamp(ax.trail[i], -1, 1) * 34) - 1,
      Math.round(tp.y + 40 + clamp(ax.trail[i + 1], -1, 1) * 34) - 1,
      3,
      3,
    );
  }
  ctx.fillStyle = C.blue;
  ctx.fillRect(
    Math.round(tp.x + 40 + clamp(ax.x, -1, 1) * 34) - 4,
    Math.round(tp.y + 40 + clamp(ax.y, -1, 1) * 34) - 4,
    8,
    8,
  );
  ctx.font = font(11, false, true);
  ctx.fillStyle = C.text;
  ctx.fillText(
    'axes[0] ' + (ax.x >= 0 ? ' ' : '') + ax.x.toFixed(3) + '   axes[1] ' + (ax.y >= 0 ? ' ' : '') + ax.y.toFixed(3),
    SIRI_PANEL.x + 16,
    SIRI_PANEL.y + 136,
  );
  ctx.fillStyle = C.faint;
  ctx.fillText(ax.id, SIRI_PANEL.x + 16, SIRI_PANEL.y + 156, 256);
  ctx.fillText('ring press = pulse, swipe = relative', SIRI_PANEL.x + 16, SIRI_PANEL.y + 176, 256);
  ctx.fillText('pad ◀ ▶ only count here; MENU / B exits', SIRI_PANEL.x + 16, SIRI_PANEL.y + 192, 256);
}

function drawSparkline(x: number, y: number, w: number, h: number): void {
  ctx.fillStyle = '#0a0f19';
  ctx.fillRect(x, y, w, h);
  const maxMs = 40;
  const budgetY = Math.round(y + h - (16.67 / maxMs) * h) + 0.5;
  ctx.strokeStyle = 'rgba(255,207,90,0.45)';
  ctx.lineWidth = 1;
  ctx.setLineDash([4, 3]);
  ctx.beginPath();
  ctx.moveTo(x, budgetY);
  ctx.lineTo(x + w, budgetY);
  ctx.stroke();
  ctx.setLineDash([]);
  const n = lab.frameMs.length;
  const series: readonly (readonly [Float32Array, string])[] = [
    [lab.frameMs, C.blue],
    [lab.workMs, C.mint],
  ];
  for (const [arr, color] of series) {
    ctx.beginPath();
    for (let i = 0; i < n; i++) {
      const v = arr[(lab.head + i) % n];
      const px = x + (i / (n - 1)) * w;
      const py = y + h - clamp(v / maxMs, 0, 1) * h;
      if (i === 0) ctx.moveTo(px, py);
      else ctx.lineTo(px, py);
    }
    ctx.strokeStyle = color;
    ctx.lineWidth = 1.5;
    ctx.stroke();
  }
  ctx.font = font(9, true, true);
  ctx.fillStyle = C.blue;
  ctx.fillText('frame interval', x + 6, y + 12);
  ctx.fillStyle = C.mint;
  ctx.fillText('JS work', x + 96, y + 12);
  ctx.fillStyle = C.gold;
  ctx.fillText('16.7 ms', x + w - 46, budgetY - 4);
}

function inputLab(a: InputAction): void {
  const stepsLen = LAB_MODES[lab.mode].steps.length;
  if (a === 'up') lab.step = Math.min(stepsLen - 1, lab.step + 1);
  else if (a === 'down') lab.step = Math.max(0, lab.step - 1);
  else if (a === 'left') lab.mode = (lab.mode + LAB_MODES.length - 1) % LAB_MODES.length;
  else if (a === 'right') lab.mode = (lab.mode + 1) % LAB_MODES.length;
  else if (a === 'select') lab.step = (lab.step + 1) % stepsLen;
  else if (a === 'alt') lab.mode = (lab.mode + 1) % LAB_MODES.length;
  else if (a === 'reset') SIRI_KEYS.forEach((k) => { lab.counts[k.b] = 0; });
  else return;
  CouchKit.playFoley(a === 'alt' || a === 'left' || a === 'right' ? 'confirm' : 'uiTick');
}

// ------------------------------------------------------------------ chrome (cached page backgrounds)
const PAGE_CHROME: readonly PageChromeFn[] = [chromeGallery, chromePads, chromeAudio, chromeLab];
const PAGE_INPUT: readonly PageInputFn[] = [inputGallery, inputPads, inputAudio, inputLab];
const PAGE_HINTS: readonly (readonly PageHint[])[] = [
  [{ pad: 'A', key: 'ENTER', text: 'toggle card' }],
  [{ pad: 'A', key: 'ENTER', text: 'apply layout' }],
  [
    { pad: 'A', key: 'ENTER', text: 'trigger' },
    { pad: null, key: 'M', text: 'music' },
  ],
  [
    { pad: 'A', key: 'ENTER', text: 'cycle load' },
    { pad: 'X', key: 'H', text: 'cycle mode' },
    { pad: 'Y', key: 'R', text: 'reset counts' },
    { pad: 'B', key: 'ESC', text: 'back' },
  ],
];
const chrome: ChromeCache = { canvases: [], styles: [], dirty: false };

function drawHeader(g: CanvasRenderingContext2D, page: number): void {
  // Couch Pad sofa + gamepad brand mark (96×96 viewBox scaled to 42×42 at (24, 17))
  g.save();
  g.translate(24, 17);
  g.scale(42 / 96, 42 / 96);
  rr(g, 0, 0, 96, 96, 22);
  g.fillStyle = '#0b1020';
  g.fill();
  rr(g, 1, 1, 94, 94, 21);
  g.strokeStyle = 'rgba(124,240,200,0.22)';
  g.lineWidth = 1.5;
  g.stroke();
  rr(g, 20, 24, 56, 35, 11);
  g.fillStyle = C.mint;
  g.fill();
  rr(g, 23, 53, 50, 16, 5);
  g.fillStyle = '#46cfa2';
  g.fill();
  rr(g, 25, 68, 5, 6, 1.5);
  g.fill();
  rr(g, 66, 68, 5, 6, 1.5);
  g.fill();
  g.fillStyle = C.mint;
  g.strokeStyle = '#0b1020';
  g.lineWidth = 2.5;
  rr(g, 10, 41, 17, 30, 8.5);
  g.fill();
  g.stroke();
  rr(g, 69, 41, 17, 30, 8.5);
  g.fill();
  g.stroke();
  g.fillStyle = '#0b1020';
  rr(g, 30.5, 37, 15, 5, 1.5);
  g.fill();
  rr(g, 35.5, 32, 5, 15, 1.5);
  g.fill();
  g.beginPath();
  g.arc(57, 43, 3.6, 0, Math.PI * 2);
  g.fill();
  g.beginPath();
  g.arc(65.5, 36, 3.6, 0, Math.PI * 2);
  g.fill();
  g.restore();
  g.fillStyle = C.text;
  g.font = font(20, true);
  g.fillText('CouchKit', 76, 38);
  g.fillStyle = C.dim;
  g.font = font(12, false);
  g.fillText('Showcase & Stress Lab', 76, 55);

  g.fillStyle = C.faint;
  g.font = font(14, true);
  g.textAlign = 'center';
  g.fillText('◀', TAB.x - 16, TAB.y + 23);
  g.fillText('▶', TAB.x + 4 * (TAB.w + TAB.gap) + 6, TAB.y + 23);
  for (let i = 0; i < PAGES.length; i++) {
    const x = TAB.x + i * (TAB.w + TAB.gap);
    rr(g, x, TAB.y, TAB.w, TAB.h, 18);
    if (i === page) {
      const gr = g.createLinearGradient(x, 0, x + TAB.w, 0);
      gr.addColorStop(0, C.mint);
      gr.addColorStop(1, '#8fd8ff');
      g.fillStyle = gr;
      g.fill();
      g.fillStyle = '#04110c';
    } else {
      g.fillStyle = 'rgba(255,255,255,0.04)';
      g.fill();
      g.strokeStyle = 'rgba(255,255,255,0.12)';
      g.lineWidth = 1;
      g.stroke();
      g.fillStyle = C.dim;
    }
    g.font = font(13, true);
    g.fillText(i + 1 + '  ' + PAGES[i].short, x + TAB.w / 2, TAB.y + 23);
  }
  g.textAlign = 'left';
}

function drawFooter(g: CanvasRenderingContext2D, page: number, style: InputStyle): void {
  const y = 700;
  let x = 24;
  g.font = font(12, false);
  const kbd = style === 'kbd';
  const item = (pad: CouchPadButton | null, key: string, text: string): void => {
    if (style === 'siri' && pad === 'Y') return;
    if (style === 'kbd' || !pad) {
      x += keycap(g, x, y, key) + 6;
    } else {
      const badge: CouchPadButton = style === 'siri' && pad === 'B' ? 'MENU' : pad;
      CouchKit.drawPadBadge(g, x + 10, y, 10, badge, style);
      x += 26;
    }
    g.fillStyle = C.dim;
    g.font = font(12, false);
    g.textBaseline = 'middle';
    g.fillText(text, x, y + 1);
    g.textBaseline = 'alphabetic';
    x += g.measureText(text).width + 22;
  };
  item(null, '◀ ▶', 'page');
  item(null, '▲ ▼', page === 3 ? 'sprite count' : 'select');
  for (const h of PAGE_HINTS[page]) item(h.pad, h.key, h.text);
  if (kbd) item(null, '1-4', 'jump');
  g.fillStyle = C.faint;
  g.font = font(11, false, true);
  g.textAlign = 'right';
  g.textBaseline = 'middle';
  g.fillText(PAGES[page].title + '  |  input: ' + (kbd ? 'keyboard' : style), W - 24, y + 1);
  g.textAlign = 'left';
  g.textBaseline = 'alphabetic';
}

function paintChrome(g: CanvasRenderingContext2D, page: number, style: InputStyle): void {
  const bg = g.createLinearGradient(0, 0, 0, H);
  bg.addColorStop(0, '#0b101b');
  bg.addColorStop(1, '#05070b');
  g.fillStyle = bg;
  g.fillRect(0, 0, W, H);
  const glow = g.createRadialGradient(W * 0.55, -120, 40, W * 0.55, -120, 820);
  glow.addColorStop(0, 'rgba(124,240,200,0.10)');
  glow.addColorStop(1, 'rgba(124,240,200,0)');
  g.fillStyle = glow;
  g.fillRect(0, 0, W, H);
  g.fillStyle = 'rgba(255,255,255,0.06)';
  g.fillRect(24, 72, W - 48, 1);
  drawHeader(g, page);
  drawFooter(g, page, style);
  PAGE_CHROME[page](g);
}

function chromeFor(page: number): HTMLCanvasElement {
  if (chrome.dirty) {
    chrome.dirty = false;
    chrome.styles = [];
  }
  let c = chrome.canvases[page];
  if (!c) c = chrome.canvases[page] = makeCanvas(W, H);
  if (chrome.styles[page] !== state.style) {
    chrome.styles[page] = state.style;
    const g = get2d(c);
    g.save();
    paintChrome(g, page, state.style);
    g.restore();
  }
  return c;
}

// ------------------------------------------------------------------ live header widgets
function drawFpsChip(): void {
  const p = CouchKit.perf();
  const fps = p ? p.fps : lab.fpsEma;
  const x = 1104;
  const y = 20;
  rr(ctx, x, y, 152, 36, 18);
  ctx.fillStyle = 'rgba(255,255,255,0.04)';
  ctx.fill();
  ctx.fillStyle = fps >= 55 ? C.green : fps >= 40 ? C.gold : C.red;
  ctx.fillRect(x + 16, y + 15, 7, 7);
  ctx.fillStyle = C.text;
  ctx.font = font(13, true, true);
  ctx.fillText(fps.toFixed(0) + ' fps', x + 32, y + 23);
  ctx.fillStyle = C.faint;
  ctx.font = font(10, false, true);
  ctx.fillText(p ? 'perf()' : 'rAF', x + 100, y + 23);
}

// ------------------------------------------------------------------ frame loop
const PAGE_UPDATE: readonly PageUpdateFn[] = [updateGallery, updatePads, updateAudio, updateLab];
const PAGE_DRAW: readonly PageDrawFn[] = [drawGallery, drawPads, drawAudio, drawLab];
let lastTs = 0;

function frame(ts: number): void {
  const start = performance.now();
  const rawMs = lastTs ? ts - lastTs : 16.67;
  lastTs = ts;
  const dt = clamp(rawMs / 1000, 0, 0.05);
  state.t += dt;
  lab.fpsEma = lerp(lab.fpsEma, rawMs > 0 ? 1000 / rawMs : 60, 0.08);

  const list = pollPads();
  const page = state.page;
  PAGE_UPDATE[page](dt, list);

  ctx.fillStyle = C.ink;
  ctx.fillRect(0, 0, W, H);
  ctx.drawImage(chromeFor(page), 0, 0);
  PAGE_DRAW[page](state.t, list);
  if (state.zone === 'tabs') {
    focusRing({ x: TAB.x + page * (TAB.w + TAB.gap), y: TAB.y, w: TAB.w, h: TAB.h }, 18);
  }
  drawFpsChip();
  if (state.pageFlash > 0) {
    state.pageFlash = Math.max(0, state.pageFlash - dt * 4);
    ctx.fillStyle = 'rgba(124,240,200,' + (state.pageFlash * 0.08).toFixed(3) + ')';
    ctx.fillRect(0, CONTENT_Y - 8, W, H - CONTENT_Y - 24);
  }

  lab.frameMs[lab.head] = rawMs;
  lab.workMs[lab.head] = lab.lastWork;
  lab.head = (lab.head + 1) % lab.frameMs.length;
  lab.lastWork = performance.now() - start;
  requestAnimationFrame(frame);
}

// ------------------------------------------------------------------ boot
initGallery();
initPads();
initLab();
CouchKit.setMenuExitsApp(true);

const showcaseApi: ShowcaseDebugAPI = {
  setPage(p: number): void {
    setPage(p);
  },
  get page(): number {
    return state.page;
  },
  act(a: InputAction): void {
    act(a, 'kbd');
  },
  lab,
  gal,
};
(globalThis as unknown as { showcase?: ShowcaseDebugAPI }).showcase = showcaseApi;
if (typeof window !== 'undefined' && (window as unknown) !== (globalThis as unknown)) {
  (window as unknown as { showcase?: ShowcaseDebugAPI }).showcase = showcaseApi;
}

requestAnimationFrame(frame);
