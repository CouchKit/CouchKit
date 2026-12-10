/// <reference path="../../Sources/CouchKit/Resources/couchkit.d.ts" />
export {};

// CouchWords — living-room crossword-style word game for Apple TV / CouchKit.
// TV draws the board (Classic 15x15 or a sparse, scrolling Infinite grid) plus a
// focusable studio rail; phones get a private rack plus a live drag-and-drop board.

type PremiumType = 'TW' | 'DW' | 'TL' | 'DL';
type PocketType = PremiumType | 'STAR' | '';
type Direction = 0 | 1;
type GamePhase = 'play' | 'over';
type RulesMode = 'Casual' | 'Tabletop' | 'Strict';
type LookupOption = 'On' | 'Off';
type BoardMode = 'Full 100' | 'Quick 60' | 'Infinite 250' | 'Infinite 500' | 'Endless';
type TimerOption = 'Off' | '60s' | '90s' | '2m';
type SkillOption = 'Off' | 'Easy' | 'Club' | 'Master';
type TvRackOption = 'Auto' | 'On' | 'Off';
type ScreensaverOption = 'Off' | '3m' | '5m' | '10m';
type FontWeight = 'light' | 'regular' | 'medium' | 'demi' | 'bold';
type FocusArea = 'board' | 'rail' | 'pan' | 'rack';
type EdgeSide = 'up' | 'down' | 'left' | 'right';
type SeatActionId = 'addbot' | 'rejoin' | 'away' | 'bot' | 'kick' | 'close';
type PillKind = 'last' | 'live' | 'bad';
type FinalViewTarget = number | 'board' | 'results';
type PadDirection = 'up' | 'down' | 'left' | 'right';

type ColorStop = readonly [number, string];
type Point2D = readonly [number, number];
type ToneTuple =
  | readonly [number, number, CouchWave, number]
  | readonly [number, number, CouchWave, number, number];
type NoiseTuple = readonly [number, number, number];

interface SoundDef {
  readonly tones?: readonly ToneTuple[];
  readonly noise?: NoiseTuple;
  readonly climb?: number;
  readonly repeatMs?: number;
}

interface ErrorSoundDef extends SoundDef {
  readonly noise: NoiseTuple;
}

interface SoundMap {
  readonly move: SoundDef;
  readonly dir: SoundDef;
  readonly anchor: SoundDef;
  readonly place: SoundDef;
  readonly recall: SoundDef;
  readonly score: SoundDef;
  readonly bingo: SoundDef;
  readonly error: ErrorSoundDef;
  readonly pass: SoundDef;
  readonly join: SoundDef;
  readonly shuffle: SoundDef;
  readonly over: SoundDef;
  readonly new: SoundDef;
  readonly focus: SoundDef;
}

type SoundName = keyof SoundMap;

interface AvatarPalette {
  readonly name: string;
  readonly base: string;
  readonly light: string;
  readonly dark: string;
  readonly tint: string;
}

interface ModeInfo {
  readonly label: string;
  readonly bag: number;
  readonly infinite: boolean;
  readonly goal: number;
}

interface GameSettings {
  rules: RulesMode;
  lookup: LookupOption;
  mode: BoardMode;
  skill: SkillOption;
  timer: TimerOption;
  tvRack: TvRackOption;
  screensaver: ScreensaverOption;
}

type SettingKey = keyof GameSettings;

interface Rect {
  x: number;
  y: number;
  w: number;
  h: number;
}

interface CellRect {
  x: number;
  y: number;
  s: number;
}

interface CellCoord {
  r: number;
  c: number;
}

interface GridBox {
  r0: number;
  r1: number;
  c0: number;
  c1: number;
}

interface RackTile {
  l: string;
  v: number;
  blank: boolean;
}

interface TileGlyph {
  l: string;
  v: number;
  blank?: boolean;
}

interface BoardTile {
  l: string;
  v: number;
  blank: boolean;
  r: number;
  c: number;
}

interface PlacedTile {
  r: number;
  c: number;
  l: string;
  v: number;
  blank?: boolean;
  isNew: boolean;
}

interface CommittedTile extends PlacedTile {
  blank: boolean;
  rackTile: RackTile;
}

interface PendingTile extends CommittedTile {
  placedAt: number;
}

interface BotPlacement extends PlacedTile {
  blank: boolean;
  ri: number;
}

interface EvalCell {
  r: number;
  c: number;
  l: string;
  v: number;
  isNew: boolean;
}

interface ScoredWord {
  text: string;
  score: number;
  multiplier: number;
  wm: number;
  tags: string[];
  cells?: EvalCell[];
}

interface EvalResult {
  valid: boolean;
  reason: string;
  total: number;
  count: number;
  main: string;
  words: ScoredWord[];
  crosses: ScoredWord[];
  cells?: EvalCell[];
}

interface Anchor {
  r: number;
  c: number;
  n?: number;
}

interface BoardRun {
  word: string;
  row: number;
  col: number;
  horizontal: boolean;
}

interface BotMove {
  tiles: BotPlacement[];
  total: number;
  dir: Direction;
  word?: string;
}

interface BotCandidate extends BotMove {
  word: string;
}

interface LastWordSummary {
  text: string;
  score: number;
}

interface Player {
  name: string;
  isBot: boolean;
  away: boolean;
  wasHuman?: boolean;
  slot: number | null;
  occupant: CouchPadOccupant;
  phone: boolean;
  token?: string;
  emoji?: string;
  avatarImage?: CouchImage | null;
  score: number;
  rack: RackTile[];
  hue: number;
  lastWord: LastWordSummary | null;
  lastCells: string[];
  lastAt: number;
}

interface LastPlay {
  by: string;
  text: string;
  score: number;
}

interface CalloutSegment {
  t: string;
  c: string;
  tag?: boolean;
  bold?: boolean;
}

interface CalloutState {
  at: number;
  cells: CellCoord[];
  segs: CalloutSegment[];
}

interface ActiveCallout {
  cells: readonly CellCoord[];
  segs: CalloutSegment[];
  alpha: number;
  live?: boolean;
}

interface CelebrationState {
  at: number;
  cells: EvalCell[];
  receipt: string;
  bingo: boolean;
}

interface DisputedPlay {
  round: number;
  time: number;
  player: Player;
  tiles: CommittedTile[];
  drawn: RackTile[];
  words: ScoredWord[];
  score: number;
  recentCells: Set<string>;
  lastPlay: LastPlay | null;
  history: LastPlay[];
  log: string[];
  awardCount: number;
  prevWord: { word: LastWordSummary | null; cells: string[]; at: number };
  effect: CelebrationState;
}

interface Award {
  player: Player;
  word: string;
  score: number;
  crosses: number;
  cells: EvalCell[];
  bingo: boolean;
}

interface Highlight {
  title: string;
  move: Award;
}

interface FocusState {
  area: FocusArea;
  rail: number;
  rackIdx?: number;
}

type OverlayState =
  | { kind: 'qr' }
  | { kind: 'seat'; seat: number; row: number };

interface SeatAction {
  id: SeatActionId;
  label: string;
  on: boolean;
}

interface CameraState {
  ox: number;
  oy: number;
  tx: number;
  ty: number;
  zoom: number;
}

interface SaverTarget extends CellCoord {
  zoom: number;
}

interface SaverState {
  on: boolean;
  k: number;
  stops: CellCoord[];
  idx: number;
  stopAt: number;
  from: CellCoord | null;
  focus: CellCoord | null;
  target: SaverTarget | null;
  seenSeq: number;
  zoom: number;
  fromZoom: number;
  whisperAt: number;
  corner: number;
}

interface OffscreenCanvasPair {
  c: HTMLCanvasElement;
  g: CanvasRenderingContext2D;
}

interface MeasuredText {
  widths: number[];
  sum: number;
}

interface TokenStorage {
  get(key: string): string | null | undefined;
  set(key: string, value: string): void;
}

type PadProfilePatch = Partial<Pick<CouchPadProfile, 'name' | 'emoji' | 'avatarImage'>>;

type BoardCellTuple = [number, number, string, number, 0 | 1, 0 | 1, number | null];

interface PadBounds {
  minR: number;
  maxR: number;
  minC: number;
  maxC: number;
}

interface IncomingPadMessage {
  t?: string;
  token?: string;
  a?: string;
  name?: string;
  w?: string;
  on?: boolean;
  key?: string;
  value?: unknown;
  view?: FinalViewTarget;
  round?: number;
  d?: PadDirection;
  i?: number;
  id?: number;
  letter?: string;
  r?: unknown;
  c?: unknown;
  indices?: unknown;
}

interface CouchKitDebugHooks {
  __scene?: string;
  __selftest?: boolean;
}

type SeedWordSpec = readonly [string, string, number, number, boolean, number];

(function () {
  'use strict';

  const canvas = CouchKit.canvas;
  canvas.width = 1280;
  canvas.height = 720;
  const screenCtx = canvas.getContext('2d')!;
  let ctx: CanvasRenderingContext2D = screenCtx; // briefly retargeted to an offscreen layer while the rail cross-fades

  const W = 1280;
  const H = 720;
  const N = 15;
  const CELL = 40;
  const SEATS = 4;
  const CHALLENGE_SECONDS = 10;
  const CALLOUT_MS = 3000;
  const DRAFT_SOLID_MS = 2200, DRAFT_FADE_MS = 300;

  // ---- Layout (1280x720, equal top/bottom walnut margins) ----
  const FRAME_X = 576, FRAME_Y = 36, FRAME_SIZE = 648, BEZEL = 20, BED = 4;
  const BOARD_X = FRAME_X + BEZEL + BED, BOARD_Y = FRAME_Y + BEZEL + BED;
  const SPAN = N * CELL;
  const BOARD_CX = FRAME_X + FRAME_SIZE / 2;
  const VIEW = { x: 568, y: 30, w: 680, h: 660 };
  const RAIL = { x: 60, w: 484, top: FRAME_Y, bottom: FRAME_Y + FRAME_SIZE };
  // The active seat's plaque grows while the others stay compact; heights ease between
  // targets so the stack keeps a constant total and stays centred between status and join cards.
  const STATUS_H = 56, PLAQUE_ACTIVE_H = 90, PLAQUE_H = 62, PLAQUE_GAP = 12, JOIN_H = 176;
  const JOIN_Y = RAIL.bottom - JOIN_H;
  const PLAQUE_MID = (RAIL.top + STATUS_H + JOIN_Y) / 2;
  const plaqueH: number[] = [PLAQUE_ACTIVE_H, PLAQUE_H, PLAQUE_H, PLAQUE_H];
  function plaqueTargets(): number[] {
    const active = phase === 'play' && cur < SEATS ? cur : -1;
    return plaqueH.map((_, i) => i === active ? PLAQUE_ACTIVE_H : PLAQUE_H);
  }
  function easePlaques(dt: number, snapNow = false): void {
    const target = plaqueTargets(), a = snapNow ? 1 : Math.min(1, dt * 11);
    for (let i = 0; i < SEATS; i++) {
      plaqueH[i] += (target[i] - plaqueH[i]) * a;
      if (Math.abs(target[i] - plaqueH[i]) < 0.05) plaqueH[i] = target[i];
    }
  }
  function plaqueRect(i: number): Rect {
    const total = plaqueH.reduce((a, b) => a + b, 0) + PLAQUE_GAP * (SEATS - 1);
    let y = PLAQUE_MID - total / 2;
    for (let k = 0; k < i; k++) y += plaqueH[k] + PLAQUE_GAP;
    return { x: RAIL.x, y: Math.round(y * 2) / 2, w: RAIL.w, h: plaqueH[i] };
  }
  const JOIN_RECT: Rect = { x: RAIL.x, y: JOIN_Y, w: RAIL.w, h: JOIN_H };

  // ---- Official premium-square layout (classic English board) ----
  const TW = new Set<string>(['0,0', '0,7', '0,14', '7,0', '7,14', '14,0', '14,7', '14,14']);
  const DW = new Set<string>(['1,1', '2,2', '3,3', '4,4', '1,13', '2,12', '3,11', '4,10',
    '10,4', '10,10', '11,3', '11,11', '12,2', '12,12', '13,1', '13,13', '7,7']);
  const TL = new Set<string>(['1,5', '1,9', '5,1', '5,5', '5,9', '5,13', '9,1', '9,5', '9,9', '9,13', '13,5', '13,9']);
  const DL = new Set<string>(['0,3', '0,11', '2,6', '2,8', '3,0', '3,7', '3,14', '6,2', '6,6', '6,8', '6,12',
    '7,3', '7,11', '8,2', '8,6', '8,8', '8,12', '11,0', '11,7', '11,14', '12,6', '12,8', '14,3', '14,11']);

  function classicPremium(r: number, c: number): PremiumType | null {
    const k = r + ',' + c;
    if (TW.has(k)) return 'TW';
    if (DW.has(k)) return 'DW';
    if (TL.has(k)) return 'TL';
    if (DL.has(k)) return 'DL';
    return null;
  }
  const mod = (v: number, m: number): number => ((v % m) + m) % m;
  // Infinite grid: the classic layout tiles seamlessly with period 14 (row/col 14
  // mirror row/col 0), centred so (0,0) is the star.
  function premium(r: number, c: number): PremiumType | null {
    if (!infinite()) return r >= 0 && r < N && c >= 0 && c < N ? classicPremium(r, c) : null;
    return classicPremium(mod(r + 7, 14), mod(c + 7, 14));
  }

  const AVATARS: readonly AvatarPalette[] = [
    { name: 'amber', base: '#c3914a', light: '#e2b878', dark: '#7e5826', tint: '#f0c27a' },
    { name: 'terracotta', base: '#b2634a', light: '#d68c70', dark: '#6e3624', tint: '#ec9878' },
    { name: 'sage', base: '#7c9166', light: '#a3b88a', dark: '#46573a', tint: '#a8c88c' },
    { name: 'slate', base: '#5f7488', light: '#8aa0b4', dark: '#34434f', tint: '#92b4d4' },
  ];

  const THEMES = {
    classic: {
      title: 'Classic Deluxe',
      premiums: { TW: '#b42b3c', DW: '#e9a59c', TL: '#255b8f', DL: '#7fb0d8' },
      premiumInk: { TW: '#fff1e8', DW: '#7c2922', TL: '#eef5ff', DL: '#f8fbff' },
      crystal: '#addef5',
      qr: ['#2a1b10', '#f1e3c4'] as readonly [string, string],
      tv: {
        tableTop: '#1b120d', tableBottom: '#0d0806', tableGrain: '#4a3020', tableGrainDark: '#050302',
        lamp: 'rgba(255,174,96,.20)', lampMid: 'rgba(255,150,80,.07)', lampEdge: 'rgba(255,150,80,0)',
        vignette: 'rgba(4,2,1,.72)', castShadow: '#070302', clear: 'rgba(0,0,0,0)',
        walnutLight: '#7a4f31', walnut: '#5f3c25', walnutDark: '#432817', walnutGrain: '#1f120a', walnutSheen: '#9a6c45',
        mitre: '#1a0e08', frameHighlight: 'rgba(255,214,160,.22)',
        brass: '#d8b36a', brassLight: '#f3dc9f', brassDark: '#8c6a34', brassGlow: 'rgba(216,179,106,.22)',
        bedLight: '#f2e8d2', bed: '#e7dabd', bedEdge: '#d6c6a4',
        pocket: '#f4ecda', pocketDeep: '#e9dec6', pocketShadow: 'rgba(118,88,54,.30)', pocketLip: 'rgba(255,252,243,.92)',
        star: '#cfa552', starLight: '#f4dc98', starDark: '#7d5a22',
        mapleLight: '#efd5a4', mapleDark: '#d6ab72', tileLip: '#b8874f', tileSide: '#875b30',
        tileHi: 'rgba(255,255,255,.7)', tileEdge: 'rgba(255,246,226,.55)', tileGrain: '#8a5a2a', tileShadow: '#1a0d05',
        glyph: '#2a170b', blank: '#2b557a', tentative: '#f0c56c', halo: 'rgba(255,196,96,.32)',
        cursor: '#ecc97c', cursorInner: 'rgba(255,240,205,.55)', cursorGlow: 'rgba(240,196,110,.32)',
        trail: 'rgba(216,170,90,.16)', recentGlow: 'rgba(255,210,120,.12)',
        gold: '#f2cf7f', shimmer: '#ffe2a2', ink: '#f3eadb', quiet: '#a8998a', caption: '#cbbda8', hint: '#8f8070',
        title: '#efe3cc', title2: '#d9b26b',
        plaque: 'rgba(30,21,15,.78)', plaqueActive: 'rgba(52,37,26,.96)', plaqueSheen: 'rgba(255,236,210,.05)',
        plaqueEdge: 'rgba(255,236,205,.08)', plaqueEdgeActive: 'rgba(234,210,160,.46)', plaqueInk: '#9a8c7e',
        plaqueOpen: 'rgba(24,17,12,.46)', plaqueLip: 'rgba(255,242,220,.09)', waitInk: '#ddd2bf', subInk: '#bfae95',
        champagne: '#ead2a0', champagneDark: '#a88a55', trackRecess: 'rgba(0,0,0,.42)', trackLip: 'rgba(255,240,220,.07)',
        keycap: 'rgba(255,240,220,.22)',
        focusRing: '#f7eedc', barTrack: 'rgba(255,240,220,.08)', invalid: '#e6a493',
        pillDark: 'rgba(12,8,5,.50)', pillDarkEdge: 'rgba(255,236,205,.07)', pillDarkInk: '#e5d3b0',
        tagBot: 'rgba(255,240,220,.15)', tagBotInk: '#d9cbb5', tagAway: '#e6d1a1', tagAwayInk: '#2a1c10',
        cardLight: '#f6ead0', cardDark: '#e9d9b6', cardEdge: 'rgba(140,106,52,.35)',
        scrim: 'rgba(8,5,3,.74)', modal: 'rgba(22,15,11,.95)', popover: '#1b130e', modalSheen: 'rgba(255,232,200,.07)',
        modalGlow: 'rgba(216,170,100,.10)', modalEdge: '#c8a462', hairline: 'rgba(200,164,98,.18)',
        footerBand: 'rgba(0,0,0,.24)', focusBand: 'rgba(216,179,106,.10)',
        pillTrack: 'rgba(255,240,220,.07)', pillEdge: 'rgba(255,240,220,.05)', pillInk: '#e9dfcc', pillActiveInk: '#24170d',
        goldA: '#f1d79e', goldB: '#c9a35e', goldC: '#e0c080', goldHi: '#fff4d6',
        emerald: '#127242', emeraldLight: '#1c9a5c', emeraldHi: '#bff5d6', emeraldInk: '#f2fff7', emeraldHint: 'rgba(242,255,247,.6)',
        cancel: 'rgba(255,240,220,.08)', cancelInk: '#8e8174',
        toast: 'rgba(26,17,12,.94)', toastEdge: '#c8a462', toastInk: '#f3e7c9',
        callout: 'rgba(24,16,10,.93)', calloutEdge: 'rgba(216,179,106,.55)',
        chevron: 'rgba(240,226,198,.70)', chevronShadow: 'rgba(8,5,3,.55)',
        mini: 'rgba(26,18,12,.74)', miniEdge: 'rgba(216,179,106,.30)', miniDot: '#e3c08a',
      },
      phone: {
        felt: '#1a120d', ink: '#f1e7d6', divider: '#6e5235', muted: '#b9a995', gold: '#e2c07e',
        trackEdge: '#5e4632', trackShadow: '#0d0806', track: '#2a1c14', trackDot: '#4d3a2b', trackInk: '#ecdfc9',
        buttonInk: '#efe4d1', button: '#33241a', buttonEdge: '#6b513b', toolbar: '#261a12', toolbarInk: '#e2c07e',
        rackGrain: '#cc997018', rackTop: '#6a4630', rackMiddle: '#3c281b', rackLip: '#87603f', rackBottom: '#4f3524',
        rackEdge: '#9a7553', rackFoot: '#76513a', rackLight: '#b98f66', rackShadow: '#0d0806',
        tileEdge: '#fff4dc', tileLip: '#b8874f', tileSide: '#875b30', tileGrain: '#a8783f18',
        mapleLight: '#efd5a4', mapleDark: '#d6ab72', tileLight: '#fffc', tileInset: '#ae865c77', tileShadow: '#1a0d05',
        glyph: '#21140b', selection: '#e2b85f', blank: '#2b557a', preview: '#271b13', previewEdge: '#c8a462',
        error: '#c9806d', hint: '#e9cd8c', play: '#178a52', playEdge: '#6fd9a2', playInk: '#f2fff7', playGlow: '#3fd38c35',
        swap: '#d1b278', swapEdge: '#e6cc97', swapInk: '#24170d', scrim: 'rgba(8,5,3,.86)',
        pickerGold: '#e2b85f', picker: '#2a1c12', pickerEdge: '#5b4126', pickerInk: '#f3e7c9', cancelInk: '#c9b585',
        espresso: '#140d09', walnut: '#3a271b', walnutLight: '#5a3d29', walnutEdge: '#7a5638',
        brass: '#d8b36a', brassLight: '#f3dc9f', brassDark: '#8c6a34', brassGlow: 'rgba(232,190,104,.42)', brassInk: '#24170d',
        tileA: '#f6e7c6', tileB: '#e5c68b', tileC: '#d2a862', felt2: '#22170f', feltDot: 'rgba(255,226,180,.06)',
        good: '#9fd8a8', warn: '#f0b38a', faint: '#8a7a68',
      },
      sounds: {
        move: { tones: [[430,28,0,.05]] }, dir: { tones: [[560,40,2,.08]] },
        anchor: { tones: [[700,55,0,.1,940]] },
        place: { noise: [22,.15,950], tones: [[410,48,2,.15,170]], climb: 1.04 },
        recall: { noise: [24,.09,500], tones: [[310,38,2,.1,140]] },
        score: { noise: [28,.1,800], tones: [[523,75,2,.15],[659,95,2,.12]] },
        bingo: { tones: [[523,180,2,.14],[659,230,2,.13],[784,300,2,.12],[1046,360,2,.09]] },
        error: { noise: [36,.22,650], tones: [[155,48,2,.1,92]], repeatMs: 85 },
        pass: { tones: [[350,90,0,.1,240]] }, join: { tones: [[600,70,0,.14],[800,110,0,.14]] },
        shuffle: { noise: [90,.13,500] }, over: { tones: [[392,300,2,.18,196]] },
        new: { tones: [[480,70,2,.14]] }, focus: { tones: [[620,22,0,.04]] },
      } satisfies SoundMap
    }
  };
  const activeTheme = THEMES.classic;
  const palette = activeTheme.tv;

  // ---- Board modes ----
  const MODES: Record<BoardMode, ModeInfo> = {
    'Full 100': { label: 'CLASSIC', bag: 100, infinite: false, goal: 0 },
    'Quick 60': { label: 'QUICK', bag: 60, infinite: false, goal: 0 },
    'Infinite 250': { label: 'INFINITE', bag: 100, infinite: true, goal: 250 },
    'Infinite 500': { label: 'INFINITE', bag: 100, infinite: true, goal: 500 },
    'Endless': { label: 'INFINITE', bag: 100, infinite: true, goal: 0 },
  };
  const options: {
    readonly rules: readonly RulesMode[];
    readonly lookup: readonly LookupOption[];
    readonly mode: readonly BoardMode[];
    readonly timer: readonly TimerOption[];
    readonly skill: readonly SkillOption[];
    readonly tvRack: readonly TvRackOption[];
    readonly screensaver: readonly ScreensaverOption[];
  } = {
    rules: ['Casual','Tabletop','Strict'], lookup: ['On','Off'], mode: Object.keys(MODES) as BoardMode[],
    timer: ['Off','60s','90s','2m'], skill: ['Off','Easy','Club','Master'],
    tvRack: ['Auto','On','Off'], screensaver: ['Off','3m','5m','10m']
  };
  const SETTING_KEYS: readonly SettingKey[] = ['rules', 'lookup', 'mode', 'timer', 'skill', 'tvRack', 'screensaver'];
  const optionDisplay: { readonly skill: Record<string, string> } = { skill: { Off: 'Humans only' } };
  let settings: GameSettings = { rules:'Casual', lookup:'On', mode:'Full 100', skill:'Club', timer:'Off', tvRack:'Auto', screensaver:'5m' };
  const botsOn = (): boolean => settings.skill !== 'Off';
  const botSkill = (): SkillOption => botsOn() ? settings.skill : 'Easy';
  const BOT_NAMES: readonly string[] = ['Ada', 'Milo', 'Nora', 'Juno', 'Otis', 'Wren'];
  const SAVER_MS: Record<ScreensaverOption, number> = { Off: 0, '3m': 180000, '5m': 300000, '10m': 600000 };
  const modeInfo = (): ModeInfo => MODES[settings.mode] || MODES['Full 100'];
  function infinite(): boolean { return modeInfo().infinite; }
  const center = (): CellCoord => infinite() ? { r: 0, c: 0 } : { r: 7, c: 7 };
  const REFILL_BELOW = 14;

  let draft: GameSettings | null = null, settingRow = 0, setupBtn: 0 | 1 = 1, remaining = 0, disputed: DisputedPlay | null = null;
  let lastInput: 'keys' | 'siri' | 'pad' = 'keys';
  let overFocus: 0 | 1 = 0, challengeFocus: 0 | 1 = 1;
  let shakeAt = -1000, knockAt: number | null = null, awards: Award[] = [];
  let challengeRound = 0;
  let finalBoard = false, spotlight: Set<string> | null = null, settlement: number[] = [];
  const TIMER_SECONDS: Record<TimerOption, number> = { Off: 0, '60s': 60, '90s': 90, '2m': 120 };
  const seconds = (): number => TIMER_SECONDS[settings.timer];
  const canLookup = (): boolean => settings.rules !== 'Strict' && settings.lookup === 'On' &&
    !(settings.rules==='Tabletop' && (pending.length || disputed));
  function lookup(word: string): boolean {
    return canLookup() && typeof word === 'string' && word.length <= N && !!DICT && DICT.has(word.trim().toUpperCase());
  }

  // ---- Tile distribution & values (standard 100-tile English set) ----
  const DIST: Record<string, number> = {
    A: 9, B: 2, C: 2, D: 4, E: 12, F: 2, G: 3, H: 2, I: 9, J: 1,
    K: 1, L: 4, M: 2, N: 6, O: 8, P: 2, Q: 1, R: 6, S: 4, T: 6,
    U: 4, V: 2, W: 2, X: 1, Y: 2, Z: 1,
  };
  const VAL: Record<string, number> = {
    A: 1, B: 3, C: 3, D: 2, E: 1, F: 4, G: 2, H: 4, I: 1, J: 8,
    K: 5, L: 1, M: 3, N: 1, O: 1, P: 3, Q: 10, R: 1, S: 1, T: 1,
    U: 1, V: 4, W: 4, X: 8, Y: 4, Z: 10,
  };

  // ---- State ----
  let board = new Map<string, BoardTile>();  // "r,c" -> {l, v, blank, r, c} locked tiles (sparse in both modes)
  let boardVersion = 0;
  let recentCells = new Set<string>();
  let frameTime = 0;
  let celebration: CelebrationState | null = null;
  let callout: CalloutState | null = null;     // {at, cells, segs} post-commit floating score
  let draftCalloutAt = 0, draftSig = '';  // live draft callout shows for DRAFT_SOLID_MS + DRAFT_FADE_MS after each edit
  let lastActivityAt = 0; // last remote / keyboard / phone input (frameTime ms) for the screensaver
  // Ambient screensaver: k blends 0..1 (rail fade, zoom); stops are word clusters the camera tours.
  const saver: SaverState = { on: false, k: 0, stops: [], idx: 0, stopAt: 0, from: null, focus: null, target: null, seenSeq: 0, zoom: 1.55, fromZoom: 1, whisperAt: 0, corner: 0 };
  let lockedCount = 0;
  let pending: PendingTile[] = [];       // tiles placed this turn: {r, c, l, v, blank, isNew, rackTile}
  let players: Player[] = [];       // {name, isBot, away, slot, score, rack, hue, lastWord, lastCells, lastAt}
  let cur = 0;
  let dir: Direction = 0;            // 0 = ACROSS, 1 = DOWN
  let cursor: CellCoord = { r: 7, c: 7 };
  let bag: RackTile[] = [];
  let phase: GamePhase = 'play';     // 'play' | 'over'
  let passes = 0;
  let botTimer: number | null = null;    // seconds until the bot acts (null = idle)
  let playSeq = 0;
  const kicked = new Set<string>();
  const tileIds = new WeakMap<RackTile, number>();
  let nextTileId = 1;
  let recentPlays: LastPlay[] = [];
  let lastPlay: LastPlay | null = null;    // {by, text, score}
  let log: string[] = [];
  let toastMsg = '';
  let toastT = 0;
  let padUrlText = '';
  // TV focus: board cursor, studio rail (0-3 seats, 4 = join card) or infinite pan.
  let focus: FocusState = { area: 'board', rail: 0 };
  let overlay: OverlayState | null = null;     // {kind:'qr'} | {kind:'seat', seat, row}
  // CouchKit pre-game lobby: holds state.open=true while the roster/settings card is up.
  let lobby: CouchLobby | null = null;
  const cam: CameraState = { ox: 0, oy: 0, tx: 0, ty: 0, zoom: 1 };
  const ZOOMS: readonly number[] = [1, 0.8, 1.25];

  // ---- Dictionary (words.txt loaded at runtime; permissive if unavailable) ----
  let DICT: Set<string> | null = null;
  (function loadDict() {
    try {
      if (typeof CouchKit.loadText !== 'function') return;
      const txt = CouchKit.loadText('words.txt');
      if (typeof txt !== 'string' || !txt.length) return;
      const s = new Set<string>();
      const lines = txt.split('\n');
      for (let i = 0; i < lines.length; i++) {
        const w = lines[i].trim();
        if (w.length >= 2) s.add(w.toUpperCase());
      }
      if (s.size) DICT = s;
    } catch (_e) { DICT = null; }
  })();

  function clamp(v: number, lo: number, hi: number): number { return v < lo ? lo : v > hi ? hi : v; }
  function idx(r: number, c: number): string { return r + ',' + c; }
  function inside(r: number, c: number): boolean { return infinite() || (r >= 0 && r < N && c >= 0 && c < N); }
  function at(r: number, c: number): BoardTile | null { return board.get(idx(r, c)) || null; }
  function setCell(r: number, c: number, t: TileGlyph): void { board.set(idx(r, c), { l: t.l, v: t.v, blank: !!t.blank, r, c }); boardVersion++; }
  function touchBoard(): void { boardVersion++; }

  let bboxCache: { v: number; box: GridBox | null } = { v: -1, box: null };
  function tilesBox(): GridBox | null {
    if (bboxCache.v !== boardVersion) {
      let box: GridBox | null = null;
      for (const t of board.values()) {
        if (!box) box = { r0: t.r, r1: t.r, c0: t.c, c1: t.c };
        else { box.r0 = Math.min(box.r0, t.r); box.r1 = Math.max(box.r1, t.r); box.c0 = Math.min(box.c0, t.c); box.c1 = Math.max(box.c1, t.c); }
      }
      bboxCache = { v: boardVersion, box };
    }
    return bboxCache.box;
  }
  function growBox(box: GridBox | null, r: number, c: number): GridBox {
    if (!box) return { r0: r, r1: r, c0: c, c1: c };
    return { r0: Math.min(box.r0, r), r1: Math.max(box.r1, r), c0: Math.min(box.c0, c), c1: Math.max(box.c1, c) };
  }
  // Region the cursor (and AI search) may roam: whole board in Classic; tiles ±7 in Infinite.
  function cursorBounds(): GridBox {
    if (!infinite()) return { r0: 0, r1: N - 1, c0: 0, c1: N - 1 };
    let box = tilesBox();
    for (const t of pending) box = growBox(box, t.r, t.c);
    if (!box) { const C = center(); box = { r0: C.r, r1: C.r, c0: C.c, c1: C.c }; }
    return { r0: box.r0 - 7, r1: box.r1 + 7, c0: box.c0 - 7, c1: box.c1 + 7 };
  }

  function shuffle<T>(arr: T[]): T[] {
    for (let i = arr.length - 1; i > 0; i--) {
      const j = (Math.random() * (i + 1)) | 0;
      const t = arr[i]; arr[i] = arr[j]; arr[j] = t;
    }
    return arr;
  }

  function buildBag(): RackTile[] {
    const b: RackTile[] = [];
    for (const l in DIST) for (let i = 0; i < DIST[l]; i++) b.push({ l, v: VAL[l], blank: false });
    b.push({ l: '?', v: 0, blank: true }, { l: '?', v: 0, blank: true });
    return b;
  }
  // Infinite modes keep an endless balanced bag: a fresh 100-tile set whenever it dips below 14.
  function topUpBag(): void {
    if (infinite() && bag.length < REFILL_BELOW) bag.push(...shuffle(buildBag()));
  }
  const bagLabel = (): string => infinite() ? '∞' : String(bag.length);

  function mkRack(letters: readonly string[]): RackTile[] {
    return letters.map(l => ({ l, v: VAL[l], blank: false }));
  }
  function freeHue(): number {
    for (let h = 0; h < AVATARS.length; h++) if (!players.some(p => p.hue === h)) return h;
    return players.length % AVATARS.length;
  }
  function mkPlayer(name: string, isBot: boolean, score: number, rack: RackTile[], hue?: number): Player {
    return { name, isBot, away: false, slot: null, occupant: 0, phone: false, score, rack, hue: hue === undefined ? freeHue() : hue,
      lastWord: null, lastCells: [], lastAt: 0 };
  }
  const botControlled = (p: Player | undefined | null): boolean => !!p && (p.isBot || p.away);

  function removeOne(b: RackTile[], l: string): void {
    for (let i = 0; i < b.length; i++) if (l === '?' ? b[i].blank : !b[i].blank && b[i].l === l) { b.splice(i, 1); return; }
  }

  function resetView(): void {
    focus = { area: 'board', rail: 0 };
    overlay = null;
    cam.zoom = 1;
    frameTarget();
    cam.ox = cam.tx; cam.oy = cam.ty;
  }

  // Seed the attract-mode table: four seats mid-game, Host drafting COUCHES live.
  function placeWords(words: readonly SeedWordSpec[], used: string[]): Record<string, string[]> {
    const cells: Record<string, string[]> = {};
    for (const [name, word, r, c, horizontal, blankAt] of words) {
      cells[name] = [];
      for (let i = 0; i < word.length; i++) {
        const rr = horizontal ? r : r + i, cc = horizontal ? c + i : c;
        cells[name].push(idx(rr, cc));
        if (at(rr, cc)) continue;
        const blank = i === blankAt;
        setCell(rr, cc, { l: word[i], v: blank ? 0 : VAL[word[i]], blank });
        lockedCount++;
        used.push(blank ? '?' : word[i]);
      }
    }
    return cells;
  }
  function seatDemo(
    scores: readonly number[],
    words: readonly (readonly [string, number] | null)[],
    cells: Record<string, string[]>,
  ): void {
    players.forEach((p, i) => {
      p.score = scores[i];
      const w = words[i];
      if (!w) return;
      p.lastWord = { text: w[0], score: w[1] };
      p.lastCells = cells[w[0]] || [];
      p.lastAt = ++playSeq;
    });
  }
  function finishSeedBag(used: readonly string[]): void {
    bag = buildBag();
    for (const l of used) removeOne(bag, l);
    for (const p of players) for (const t of p.rack) removeOne(bag, t.blank ? '?' : t.l);
    for (const t of pending) removeOne(bag, t.blank ? '?' : t.l);
    shuffle(bag);
  }
  function seed(): void {
    settings.mode = 'Full 100';
    board = new Map(); lockedCount = 0; touchBoard();
    const used: string[] = [];
    const cells = placeWords([
      ['TABLE', 'TABLE', 6, 7, false, -1], ['QUARTZ', 'QUARTZ', 6, 3, true, -1], ['JAZZ', 'JAZZ', 3, 8, false, 2],
    ], used);
    players = [
      mkPlayer('Host', false, 0, mkRack(['R']), 0),
      mkPlayer('Ada', false, 0, mkRack(['E', 'I', 'D', 'N', 'O', 'L', 'A']), 1),
      mkPlayer('Milo', true, 0, mkRack(['B', 'E', 'I', 'L', 'N', 'O', 'T']), 2),
      mkPlayer('Nora', false, 0, mkRack(['A', 'E', 'G', 'I', 'N', 'R', 'S']), 3),
    ];
    players[3].away = true;
    seatDemo([128, 94, 61, 48], [null, ['QUARTZ', 54], ['JAZZ', 31], ['TABLE', 18]], cells);
    pending = [];
    const seedPending: readonly (readonly [number, string])[] = [[2, 'C'], [3, 'O'], [4, 'U'], [5, 'C'], [6, 'H'], [8, 'S']];
    for (const [c, l] of seedPending) {
      const rackTile: RackTile = { l, v: VAL[l], blank: false };
      pending.push({ r: 10, c, l, v: VAL[l], blank: false, isNew: true, rackTile, placedAt: -1000 });
    }
    finishSeedBag(used);
    cur = 0; dir = 0; cursor = { r: 10, c: 9 };
    phase = 'play'; passes = 0; botTimer = null; callout = null;
    recentCells = new Set();
    lastPlay = { by: 'Nora', text: 'TABLE', score: 18 };
    recentPlays = [lastPlay];
    log = ['Nora played TABLE (+18)'];
    resetView();
  }
  // Normal boot: one human Host seat plus three bots, so a single phone can play solo and later phones replace bots.
  function bootMatch(): void {
    settings.mode = 'Full 100';
    players = [mkPlayer('Host', false, 0, [], 0)];
    if (botsOn()) players.push(mkPlayer('Ada', true, 0, [], 1), mkPlayer('Milo', true, 0, [], 2), mkPlayer('Nora', true, 0, [], 3));
    newGame();
  }

  // Walnut & cream palette shared by the TV lobby and the match itself.
  const LOBBY_THEME: CouchLobbyTheme = { bg: '#140d09', panel: '#231710', accent: '#e4be73', text: '#f8f1e4', dim: '#b8a58d' };
  const lobbyActive = (): boolean => !!(lobby && lobby.state && lobby.state.open);

  function isOneOf<T extends string>(list: readonly T[], value: unknown): value is T {
    return typeof value === 'string' && (list as readonly string[]).includes(value);
  }

  // Build the real match from the lobby's final roster + chosen settings, then deal tiles.
  // Human seats keep their phone slot so mid-game sync still finds them; bots fill the rest
  // unless Bots: Off. This replaces bootMatch() for the normal boot path.
  function startMatch(roster: CouchLobbySeat[], cfg: Record<string, string>): void {
    if (cfg && typeof cfg === 'object') {
      if (isOneOf(options.rules, cfg.rules)) settings.rules = cfg.rules;
      if (isOneOf(options.lookup, cfg.lookup)) settings.lookup = cfg.lookup;
      if (isOneOf(options.mode, cfg.mode)) settings.mode = cfg.mode;
      if (isOneOf(options.skill, cfg.skill)) settings.skill = cfg.skill;
      if (isOneOf(options.tvRack, cfg.tvRack)) settings.tvRack = cfg.tvRack;
      if (settings.rules === 'Strict') settings.lookup = 'Off';
      else if (settings.rules === 'Casual') settings.lookup = 'On';
    }
    const want = Array.isArray(roster) ? roster.slice().sort((a, b) => a.index - b.index) : [];
    const list: Player[] = [];
    for (const s of want) {
      if (!s) continue;
      if (s.kind === 'human') {
        const name = (typeof s.name === 'string' && s.name.trim()) || ('Player ' + (list.length + 1));
        const p = mkPlayer(name.slice(0, 16), false, 0, [], list.length);
        if (s.remote && typeof s.slot === 'number' && s.slot >= 0) bindPad(p, s.slot, s.occupant > 0 ? s.occupant : 0);
        list.push(p);
      } else if (s.kind === 'bot' && botsOn()) {
        const name = (typeof s.name === 'string' && s.name.trim()) || BOT_NAMES[list.length % BOT_NAMES.length];
        list.push(mkPlayer(name.slice(0, 16), true, 0, [], list.length));
      }
    }
    if (!list.length) list.push(mkPlayer('Host', false, 0, [], 0));
    players = list;
    newGame();
    applyHostProfile();
    syncMenuExit();
    syncAllPads();
  }

  function openLobby(): void {
    if (!CouchKit || typeof CouchKit.createLobby !== 'function') { bootMatch(); return; }
    if (lobby) { try { lobby.destroy(); } catch (_e) { /* ignore */ } lobby = null; }
    draft = null; overlay = null; disputed = null;
    players = []; pending = []; board = new Map(); touchBoard(); lockedCount = 0;
    recentCells = new Set(); recentPlays = []; lastPlay = null; log = [];
    callout = null; celebration = null; finalBoard = false; spotlight = null;
    paintBackdrop();
    lobby = CouchKit.createLobby({
      title: 'CouchWords',
      subtitle: 'Scan QR on your phone or play solo with the Siri Remote',
      minPlayers: 1,
      maxPlayers: 4,
      fillBots: true,
      botNames: BOT_NAMES.slice(),
      manageMenuExit: true,
      settings: [
        { key: 'rules', label: 'Rules', options: options.rules.slice(), value: settings.rules },
        { key: 'lookup', label: 'Word check', options: options.lookup.slice(), value: settings.lookup },
        { key: 'mode', label: 'Board', options: options.mode.slice(), value: settings.mode },
        { key: 'skill', label: 'Bots', options: options.skill.slice(), value: settings.skill },
        { key: 'tvRack', label: 'Solo TV rack', options: options.tvRack.slice(), value: settings.tvRack },
      ],
      onStart: startMatch,
    });
    lobby.open();
  }
  function seedInfinite(): void {
    settings.mode = 'Infinite 500';
    board = new Map(); lockedCount = 0; touchBoard();
    const used: string[] = [];
    const cells = placeWords([
      ['EXQUISITE', 'EXQUISITE', 0, -4, true, -1], ['QUARTZ', 'QUARTZ', 0, -2, false, -1],
      ['JAZZ', 'JAZZ', 5, -4, true, 3], ['VORTEX', 'VORTEX', -4, 4, false, 5],
      ['JOKERS', 'JOKERS', 5, -4, false, -1], ['SOLAR', 'SOLAR', 10, -4, true, -1],
    ], used);
    players = [
      mkPlayer('Host', false, 0, mkRack(['R', 'E', 'A', 'D', 'I', 'N', 'G']), 0),
      mkPlayer('Ada', false, 0, mkRack(['E', 'I', 'D', 'N', 'O', 'L', 'A']), 1),
      mkPlayer('Milo', true, 0, mkRack(['B', 'E', 'I', 'L', 'N', 'O', 'T']), 2),
      mkPlayer('Nora', false, 0, mkRack(['A', 'E', 'G', 'I', 'N', 'R', 'S']), 3),
    ];
    players[3].away = true;
    seatDemo([312, 284, 198, 164], [['EXQUISITE', 68], ['QUARTZ', 54], ['VORTEX', 38], ['JAZZ', 31]], cells);
    pending = [];
    bag = shuffle(buildBag()); topUpBag();
    cur = 0; dir = 0; cursor = { r: -1, c: 1 };
    phase = 'play'; passes = 0; botTimer = null; callout = null;
    recentCells = new Set(); awards = []; disputed = null;
    lastPlay = { by: 'Nora', text: 'JAZZ', score: 31 };
    recentPlays = [lastPlay]; log = ['Nora played JAZZ (+31)'];
    paintBackdrop();
    resetView();
  }

  function newGame(): void {
    if (!botsOn()) players = players.filter((p, i) => i === 0 || !p.isBot);
    recentCells = new Set();
    board = new Map(); touchBoard();
    lockedCount = 0;
    pending = [];
    bag = shuffle(buildBag()).slice(0, modeInfo().bag);
    finalBoard = false; spotlight = null; settlement = [];
    disputed = null; awards = []; remaining = seconds();
    for (const p of players) {
      p.rack = [];
      p.score = 0;
      p.lastWord = null; p.lastCells = []; p.lastAt = 0;
      for (let i = 0; i < 7 && bag.length; i++) p.rack.push(bag.shift()!);
      topUpBag();
    }
    cur = 0; dir = 0; cursor = center();
    phase = 'play'; passes = 0; botTimer = null;
    celebration = null; callout = null; lastPlay = null; recentPlays = []; log = [];
    paintBackdrop();
    resetView();
    if (botControlled(players[cur])) botTimer = 1.15;
    toast(infinite() ? 'Infinite grid. First word covers the star' : 'New game. First word covers the center star');
    sfx('new');
    syncAllPads();
  }

  // ---- Rules: validation & scoring ----
  function scoreCells(cells: readonly EvalCell[]): ScoredWord {
    let sum = 0, wm = 1, letterMultiplier = 1;
    const tags: string[] = [];
    for (const t of cells) {
      let lv = t.v;
      if (t.isNew) {
        const p = premium(t.r, t.c);
        if (p === 'TL' || p === 'DL') {
          const factor = p === 'TL' ? 3 : 2;
          lv *= factor; letterMultiplier = Math.max(letterMultiplier, factor);
        }
        else if (p === 'TW') wm *= 3; else if (p === 'DW') wm *= 2;
        const tag = p === 'TW' ? '3W' : p === 'DW' ? '2W' : p;
        if (tag && !tags.includes(tag)) tags.push(tag);
      }
      sum += lv;
    }
    return {text:cells.map(t=>t.l).join(''), score:sum*wm, multiplier:Math.max(wm,letterMultiplier), wm, tags};
  }

  // hint: 0=across 1=down (used to orient a single-tile placement)
  function evaluate(list: readonly PlacedTile[], hint: Direction, collectCells = false, checkWords = true): EvalResult {
    const res: EvalResult = { valid: false, reason: '', total: 0, count: list.length, main: '', words: [], crosses: [] };
    if (!list.length) { res.reason = 'Place tiles to form a word'; return res; }
    const r0 = list[0].r, c0 = list[0].c;
    let horiz: boolean, vert: boolean;
    if (list.length === 1) { horiz = hint !== 1; vert = !horiz; }
    else {
      horiz = list.every(t => t.r === r0);
      vert = list.every(t => t.c === c0);
    }
    if (!horiz && !vert) { res.reason = 'Tiles must line up in a straight line'; return res; }
    const pset = new Set<string>();
    for (const t of list) pset.add(idx(t.r, t.c));
    const occ = (r: number, c: number): boolean => inside(r, c) && (!!at(r, c) || pset.has(idx(r, c)));
    const sorted = list.slice().sort((a, b) => horiz ? a.c - b.c : a.r - b.r);
    const f = sorted[0], l = sorted[sorted.length - 1];
    const step = horiz ? { dr: 0, dc: 1 } : { dr: 1, dc: 0 };
    for (let r = f.r, c = f.c; ; r += step.dr, c += step.dc) {
      if (!occ(r, c)) { res.reason = 'Fill every square - no gaps in the word'; return res; }
      if (r === l.r && c === l.c) break;
    }
    if (!lockedCount) {
      const C = center();
      if (list.length < 2) { res.reason = 'First word needs 2+ tiles'; return res; }
      if (!pset.has(idx(C.r, C.c))) { res.reason = 'First word must cover the center star'; return res; }
    } else {
      let conn = false;
      for (const t of list) {
        if (at(t.r - 1, t.c) || at(t.r + 1, t.c) || at(t.r, t.c - 1) || at(t.r, t.c + 1)) { conn = true; break; }
      }
      if (!conn) { res.reason = 'Word must connect to the board'; return res; }
    }
    const pendMap = new Map<string, PlacedTile>();
    for (const t of list) pendMap.set(idx(t.r, t.c), t);
    const cellAt = (r: number, c: number): BoardTile | PlacedTile => (at(r, c) || pendMap.get(idx(r, c)))!;
    let sr = f.r, sc = f.c;
    while (occ(sr - step.dr, sc - step.dc)) { sr -= step.dr; sc -= step.dc; }
    const main: EvalCell[] = [];
    for (let r = sr, c = sc; occ(r, c); r += step.dr, c += step.dc) {
      const cell = cellAt(r, c);
      main.push({ r, c, l: cell.l, v: cell.v, isNew: pset.has(idx(r, c)) });
    }
    if (collectCells) res.cells = main;
    const mainWord = scoreCells(main);
    res.main = mainWord.text;
    if (collectCells) mainWord.cells = main;
    const mainScore = mainWord.score;
    res.words.push(mainWord);
    const pd = horiz ? { dr: 1, dc: 0 } : { dr: 0, dc: 1 };
    let total = mainScore;
    for (const t of list) {
      let ar = t.r, ac = t.c;
      while (occ(ar - pd.dr, ac - pd.dc)) { ar -= pd.dr; ac -= pd.dc; }
      const run: EvalCell[] = [];
      for (let r = ar, c = ac; occ(r, c); r += pd.dr, c += pd.dc) {
        const cell = cellAt(r, c);
        run.push({ r, c, l: cell.l, v: cell.v, isNew: pset.has(idx(r, c)) });
      }
      if (run.length >= 2) {
        if (collectCells) res.cells = (res.cells || []).concat(run);
        const cross = scoreCells(run);
        if (collectCells) cross.cells = run;
        total += cross.score;
        res.crosses.push(cross); res.words.push(cross);
      }
    }
    if (main.length === 1) {
      total -= mainScore; res.words.shift();
      if (!res.words.length) { res.reason = 'Form a word of at least two letters'; return res; }
      res.main = res.words[0].text; res.crosses.shift();
    }
    if (checkWords && DICT) {
      for (let i = 0; i < res.words.length; i++) {
        const w = res.words[i].text;
        if (w.length >= 2 && !DICT.has(w)) {
          res.valid = false;
          res.reason = 'Invalid word: ' + w;
          return res;
        }
      }
    }
    if (list.length === 7) total += 50; // bingo
    res.total = total;
    res.valid = true;
    res.reason = '';
    return res;
  }

  // Empty squares touching a tile, most-connected first (works on the sparse grid).
  function findAnchors(): Anchor[] {
    if (!lockedCount) return [center()];
    const C = center(), seen = new Set<string>(), out: (Anchor & { n: number })[] = [];
    for (const t of board.values()) {
      for (const [r, c] of [[t.r - 1, t.c], [t.r + 1, t.c], [t.r, t.c - 1], [t.r, t.c + 1]]) {
        const k = idx(r, c);
        if (seen.has(k) || !inside(r, c) || board.has(k)) continue;
        seen.add(k);
        let n = 0;
        if (at(r - 1, c)) n++;
        if (at(r + 1, c)) n++;
        if (at(r, c - 1)) n++;
        if (at(r, c + 1)) n++;
        out.push({ r, c, n });
      }
    }
    out.sort((a, b) => b.n - a.n ||
      (Math.abs(a.r - C.r) + Math.abs(a.c - C.c)) - (Math.abs(b.r - C.r) + Math.abs(b.c - C.c)) ||
      a.r - b.r || a.c - b.c);
    return out;
  }

  // On-board callout segments: word, small premium tags, score ("COUCHES [2W] +28") or itemised cross-words.
  function describe(ev: EvalResult, count: number): CalloutSegment[] {
    if (!ev.valid) return [{ t: ev.reason || ev.main, c: palette.invalid }];
    const segs: CalloutSegment[] = [];
    if (ev.words.length === 1) {
      const w = ev.words[0];
      segs.push({ t: w.text, c: palette.ink });
      for (const tag of w.tags) segs.push({ t: tag, c: palette.caption, tag: true });
    } else segs.push({ t: ev.words.map(w => w.text + ' ' + w.score).join(' + '), c: palette.ink });
    if (count === 7) segs.push({ t: 'BINGO', c: palette.gold, tag: true });
    segs.push({ t: '+' + ev.total, c: palette.gold, bold: true });
    return segs;
  }

  // ---- Turn actions ----
  function toast(s: string): void { toastMsg = s; toastT = 1.9; }

  function moveCursor(dr: number, dc: number): void {
    const b = cursorBounds();
    cursor = { r: clamp(cursor.r + dr, b.r0, b.r1), c: clamp(cursor.c + dc, b.c0, b.c1) };
    sfx('move');
    syncAllPads();
  }

  function nextAnchor(): void {
    if (phase !== 'play') return;
    const anchors = findAnchors();
    if (!anchors.length) { toast('No anchors left'); return; }
    const current = anchors.findIndex(a => a.r === cursor.r && a.c === cursor.c);
    const target = anchors[(current + 1) % anchors.length];
    cursor = { r: target.r, c: target.c };
    sfx('anchor');
    syncAllPads();
  }

  // First empty square from the cursor along the current direction (null when the line is full).
  function openSquare(): CellCoord | null {
    const pset = new Set<string>();
    for (const t of pending) pset.add(idx(t.r, t.c));
    const dr = dir === 1 ? 1 : 0, dc = dir === 0 ? 1 : 0;
    let r = cursor.r, c = cursor.c;
    while (inside(r, c) && (at(r, c) || pset.has(idx(r, c)))) { r += dr; c += dc; }
    return inside(r, c) ? { r, c } : null;
  }

  const pendingAt = (r: number, c: number): PendingTile | null => pending.find(t => t.r === r && t.c === c) || null;
  const squareFree = (r: number, c: number): boolean => inside(r, c) && !at(r, c) && !pendingAt(r, c);
  // Phone board coordinates: integers on the board (any integer in Infinite, within a sane range).
  const boardCoord = (v: unknown): v is number => typeof v === 'number' && Number.isInteger(v) && Math.abs(v) <= 100000;

  // Move a rack tile onto (r, c) as a staged tile; caller guarantees the square is free.
  function markDraft(): void { draftCalloutAt = frameTime; }
  function stageTile(rack: RackTile[], index: number, r: number, c: number, override: string | null | undefined): void {
    const tile = rack[index];
    rack.splice(index, 1);
    pending.push({
      r, c,
      l: override || tile.l,
      v: override ? 0 : tile.v,
      blank: tile.blank,
      isNew: true,
      rackTile: tile,
      placedAt: frameTime,
    });
    markDraft();
    sfx('place');
    haptic('light');
  }
  const blankReady = (tile: RackTile | undefined, override: string | null | undefined): boolean =>
    !!tile && !(tile.blank && !/^[A-Z]$/.test(override || ''));

  // Place a rack tile at the first empty square along the cursor direction.
  function placeFromRack(rack: RackTile[], index: number, override: string | null): boolean {
    const tile = rack[index];
    if (!blankReady(tile, override)) return false;
    const dr = dir === 1 ? 1 : 0, dc = dir === 0 ? 1 : 0;
    const spot = openSquare();
    if (!spot) { toast('No room that way'); sfx('error'); return false; }
    const { r, c } = spot;
    stageTile(rack, index, r, c, override);
    const b = cursorBounds();
    cursor = { r: clamp(r + dr, b.r0, b.r1), c: clamp(c + dc, b.c0, b.c1) };
    return true;
  }

  // Drag-and-drop from the phone board: drop a rack tile straight onto (r, c).
  function placeAt(rack: RackTile[], index: number, r: unknown, c: unknown, override?: string | null): boolean {
    const tile = rack[index];
    if (!blankReady(tile, override) || !boardCoord(r) || !boardCoord(c) || !squareFree(r, c)) return false;
    stageTile(rack, index, r, c, override);
    cursor = { r, c };
    return true;
  }

  // Slide an already-staged tile to another free square without recalling it.
  function movePending(id: unknown, r: unknown, c: unknown): boolean {
    if (typeof id !== 'number') return false;
    const t = pending.find(p => tileIds.get(p.rackTile) === id);
    if (!t || !boardCoord(r) || !boardCoord(c)) return false;
    if (t.r === r && t.c === c) return true;
    if (!squareFree(r, c)) return false;
    t.r = r; t.c = c; t.placedAt = frameTime;
    markDraft();
    cursor = { r, c };
    sfx('place');
    haptic('light');
    return true;
  }

  function placeByKey(letter: string): void {
    if (phase !== 'play' || botControlled(players[cur])) return;
    const rack = players[cur].rack;
    let i = -1, useBlank = false;
    for (let k = 0; k < rack.length; k++) if (!rack[k].blank && rack[k].l === letter) { i = k; break; }
    if (i < 0) for (let k = 0; k < rack.length; k++) if (rack[k].blank) { i = k; useBlank = true; break; }
    if (i < 0) { toast('No ' + letter + ' in your rack'); sfx('error'); return; }
    if (placeFromRack(rack, i, useBlank ? letter : null)) syncAllPads();
  }

  function undoTile(id?: number): void {
    if (phase !== 'play' || botControlled(players[cur]) || !pending.length) return;
    const i = id === undefined ? pending.length-1 : pending.findIndex(t=>tileIds.get(t.rackTile)===id);
    if (i<0) return;
    const t = pending.splice(i,1)[0];
    players[cur].rack.push(t.rackTile);
    markDraft();
    cursor = { r: t.r, c: t.c };
    sfx('recall');
    syncAllPads();
  }

  function recallPending(): void {
    if (!pending.length) return;
    players[cur].rack.push(...pending.map(t => t.rackTile));
    pending = [];
  }

  function playWord(): void {
    if (phase !== 'play' || botControlled(players[cur])) return;
    const ev = evaluate(pending, dir, true, settings.rules !== 'Tabletop');
    if (!ev.valid) { shakeAt = frameTime; toast(ev.reason); sfx('error'); haptic('error'); return; }
    if (!acceptLast()) commitPlay(ev, pending);
  }

  const reachedGoal = (p: Player): boolean => !!modeInfo().goal && p.score >= modeInfo().goal;

  function commitPlay(ev: EvalResult, tiles: readonly CommittedTile[]): void {
    const p = players[cur];
    const drawn = bag.splice(0, tiles.length);
    topUpBag();
    const mainCells: readonly EvalCell[] = (ev.words[0] && ev.words[0].cells) || tiles;
    const bingo = tiles.length === 7;
    const receipt = ev.words.map(w => w.text+' '+w.score).join(' + ') + (bingo?' + 50 bingo':'')+' = +'+ev.total;
    const effect: CelebrationState = {
      at: frameTime,
      cells: Array.from(new Map((ev.cells || []).map(t => [idx(t.r, t.c), t])).values())
        .sort((a, b) => a.c - b.c || a.r - b.r),
      receipt,
      bingo,
    };
    disputed = settings.rules === 'Tabletop' ? {
      round:++challengeRound,time:CHALLENGE_SECONDS, player:p, tiles:tiles.slice(), drawn, words:ev.words, score:ev.total, recentCells,
      lastPlay, history:recentPlays.slice(), log:log.slice(), awardCount:awards.length,
      prevWord:{ word:p.lastWord, cells:p.lastCells, at:p.lastAt }, effect,
    } : null;
    if (disputed) challengeFocus = 1;
    for (const t of tiles) setCell(t.r, t.c, t);
    recentCells = new Set(tiles.map(t => idx(t.r, t.c)));
    lockedCount += tiles.length;
    p.score += ev.total;
    p.lastWord = { text: ev.main, score: ev.total };
    p.lastCells = mainCells.map(t => idx(t.r, t.c));
    p.lastAt = ++playSeq;
    const text = ev.main + (ev.crosses.length ? ' + ' + ev.crosses.map(w => w.text).join(', ') : '');
    lastPlay = { by: p.name, text, score: ev.total };
    callout = { at: frameTime, cells: mainCells.map(t => ({ r: t.r, c: t.c })), segs: describe(ev, tiles.length) };
    celebration = disputed ? null : effect;
    awards.push({player:p, word:ev.main, score:ev.total, crosses:ev.crosses.length,
      cells:ev.words[0]?.cells || mainCells.slice(), bingo});
    recentPlays.unshift(lastPlay);
    recentPlays.length = Math.min(4, recentPlays.length);
    log.unshift(p.name + ' played ' + text + ' (+' + ev.total + ')');
    if (log.length > 5) log.length = 5;

    pending = [];
    passes = 0;
    p.rack.push(...drawn);
    if (!disputed) { sfx(bingo?'bingo':'score'); haptic(bingo?'heavy':'success'); }
    if (!disputed && ((!p.rack.length && !bag.length) || reachedGoal(p))) endGame();
    else nextTurn(0);
    if (phase === 'play') toast(p.name + '  ' + ev.main + ' +' + ev.total);
    syncAllPads();
  }

  function acceptLast(): boolean {
    const last = disputed;
    disputed = null;
    if (!last) return false;
    celebration = {...last.effect, at:frameTime};
    sfx(celebration.bingo?'bingo':'score'); haptic('success');
    if (!reachedGoal(last.player) && (last.player.rack.length || bag.length)) return false;
    recallPending();
    endGame(); return true;
  }

  function challenge(seat: Player): void {
    const last = disputed;
    if (!last || seat === last.player || !DICT) return;
    if (last.words.every(w=>DICT!.has(w.text))) {
      seat.score -= 5;
      toast('Challenge failed, '+seat.name+' loses 5');
      acceptLast();
    } else {
      disputed = null;
      recallPending();
      for (const t of last.tiles) board.delete(idx(t.r,t.c));
      touchBoard();
      lockedCount -= last.tiles.length;
      last.player.rack = last.player.rack.filter(t=>!last.drawn.includes(t));
      bag.unshift(...last.drawn);
      last.player.rack.push(...last.tiles.map(t=>t.rackTile));
      last.player.score -= last.score;
      last.player.lastWord = last.prevWord.word; last.player.lastCells = last.prevWord.cells; last.player.lastAt = last.prevWord.at;
      awards.length=last.awardCount; celebration=null; callout=null; lastPlay=last.lastPlay;
      recentCells=last.recentCells; recentPlays=last.history; log=last.log;
      toast('Challenge upheld, '+last.player.name+' forfeits the turn');
    }
    syncAllPads();
  }

  function tickTimer(dt: number): void {
    if (!seconds() || phase !== 'play' || draft || disputed) return;
    const before = Math.ceil(remaining);
    remaining = Math.max(0,remaining-dt);
    if (remaining === 0) {
      const ev=evaluate(pending,dir,true,settings.rules!=='Tabletop');
      if (ev.valid) { if (!acceptLast()) commitPlay(ev,pending); }
      else doPass();
    } else if (Math.ceil(remaining)!==before && players[cur].slot!==null) {
      CouchKit.sendToPad(players[cur].slot!,{t:'clock',remaining:Math.ceil(remaining)});
    }
  }

  function doPass(): void {
    if (phase !== 'play') return;
    if (acceptLast()) return;
    recallPending();
    passes++;
    log.unshift(players[cur].name + ' passed');
    if (log.length > 5) log.length = 5;
    toast(players[cur].name + ' passed');
    sfx('pass');
    if (passes >= 2 * players.length) { endGame(); return; } // every seat passed twice in a row
    nextTurn(0);
    syncAllPads();
  }

  // Tile exchange: swap 1..7 rack tiles for fresh ones (bag must hold 7+,
  // nothing may be pending on the board). Exchanged tiles return to the bag.
  function doSwap(seat: Player, indices: unknown): void {
    if (phase !== 'play' || players[cur] !== seat) return;
    if (pending.length) return;
    if (bag.length < 7) { toast('Need 7+ tiles in the bag to swap'); sfx('error'); return; }
    const rack = seat.rack;
    if (!Array.isArray(indices) || !indices.length || indices.length > 7 || indices.length > rack.length) {
      sfx('error'); return;
    }
    const seen = new Set<number>();
    const validIndices: number[] = [];
    for (const i of indices) {
      if (typeof i !== 'number' || !Number.isInteger(i) || i < 0 || i >= rack.length || seen.has(i)) {
        sfx('error'); return;
      }
      seen.add(i);
      validIndices.push(i);
    }
    if (acceptLast()) return;
    const back: RackTile[] = [];
    const sorted = validIndices.sort((a, b) => b - a);
    for (const i of sorted) back.push(rack.splice(i, 1)[0]);
    for (let i = 0; i < back.length && bag.length; i++) rack.push(bag.shift()!);
    for (const t of back) bag.push(t);
    shuffle(bag);
    topUpBag();
    log.unshift(seat.name + ' swapped ' + back.length + ' tiles');
    if (log.length > 5) log.length = 5;
    toast(seat.name + ' swapped ' + back.length + ' tiles');
    sfx('shuffle');
    nextTurn(0);
    syncAllPads();
  }

  function nextTurn(auto: number): void {
    remaining = seconds();
    cur = (cur + 1) % players.length;
    if (phase !== 'play') return;
    if (players[cur].rack.length === 0) {
      if (bag.length === 0 || auto >= players.length) { endGame(); return; }
      log.unshift(players[cur].name + ' has no tiles - turn passes');
      if (log.length > 5) log.length = 5;
      nextTurn(auto + 1);
      return;
    }
    botTimer = botControlled(players[cur]) ? 1.15 : null;
    syncAllPads();
  }

  function endGame(): void {
    phase = 'over';
    overFocus = 0;
    botTimer = null;
    settlement = players.map(p=>p.score);
    // Official endgame adjustment (Classic only): subtract unplayed tiles; play-out collects the rest.
    if (!infinite()) {
      let outIdx = -1;
      for (let i = 0; i < players.length; i++) if (players[i].rack.length === 0) { outIdx = i; break; }
      const rem = players.map(p => p.rack.reduce((s, t) => s + t.v, 0));
      for (let i = 0; i < players.length; i++) players[i].score -= rem[i];
      if (outIdx >= 0) {
        let others = 0;
        for (let i = 0; i < players.length; i++) if (i !== outIdx) others += rem[i];
        players[outIdx].score += others;
      }
    }
    let best = 0;
    for (let i = 1; i < players.length; i++) if (players[i].score > players[best].score) best = i;
    const tied = players.length > 1 && players.some((p, i) => i !== best && p.score === players[best].score);
    toast(players.length === 1 ? 'Final score ' + players[0].score : tied ? 'Draw game' : players[best].name + ' wins!');
    sfx('over');
    haptic('success');
    syncAllPads();
  }

  // ---- Seats: sit out, rejoin, bot hand-off, resign/kick ----
  const openSeats = (): number => SEATS - players.filter(p => !p.isBot && !p.away).length;

  function controlChanged(p: Player): void {
    if (phase !== 'play' || players[cur] !== p) return;
    if (botControlled(p)) { recallPending(); if (botTimer === null) botTimer = 1.15; }
    else botTimer = null;
  }
  function setAway(p: Player | undefined, on: boolean): void {
    if (!p || !!p.away === !!on) return;
    p.away = !!on;
    controlChanged(p);
    toast(p.name + (on ? ' is sitting out, a bot plays on' : ' rejoined'));
    sfx(on ? 'pass' : 'join');
    syncAllPads();
  }
  function rejoinSeat(p: Player | undefined): void {
    if (!p) return;
    const was = botControlled(p);
    p.away = false; p.isBot = false;
    controlChanged(p);
    if (was) { toast(p.name + ' rejoined the table'); sfx('join'); }
    syncAllPads();
  }
  function switchToBot(p: Player | undefined): void {
    if (!p || p.isBot) return;
    p.isBot = true; p.away = false; p.wasHuman = true;
    controlChanged(p);
    toast(p.name + ' handed the seat to a bot');
    syncAllPads();
  }
  // Humans-only tables may shrink to a solo seat; with bots on a match keeps two seats.
  const minSeats = (): number => botsOn() ? 2 : 1;
  function dropSeat(p: Player): boolean {
    const i = players.indexOf(p);
    if (i < 0) return false;
    if (phase === 'play' && players[cur] === p) recallPending();
    bag.push(...p.rack); p.rack = []; shuffle(bag);
    players.splice(i, 1);
    if (i < cur) cur--;
    else if (i === cur) {
      cur = cur % players.length; remaining = seconds();
      botTimer = phase === 'play' && botControlled(players[cur]) ? 1.15 : null;
    }
    touchBoard();
    return true;
  }
  function kickSeat(p: Player | undefined): void {
    if (!p || players.indexOf(p) < 0) return;
    if (players.length <= minSeats()) { toast(botsOn() ? 'A match needs two seats' : 'The table needs one seat'); sfx('error'); return; }
    if (disputed) acceptLast();
    if (p.slot !== null) { try { CouchKit.sendToPad(p.slot, { t: 'sync', full: true }); } catch (_e) { /* ignore */ } }
    if (p.token) kicked.add(p.token);
    dropSeat(p);
    log.unshift(p.name + ' left the table');
    if (log.length > 5) log.length = 5;
    toast(p.name + ' left the table');
    syncAllPads();
  }
  function seatBot(deal: boolean): Player {
    const p = mkPlayer(BOT_NAMES.find(n => !players.some(q => q.name === n)) || 'Bot', true, 0, []);
    if (deal) { for (let i = 0; i < 7 && bag.length; i++) p.rack.push(bag.shift()!); topUpBag(); }
    players.push(p);
    return p;
  }
  function addBot(): void {
    if (players.length >= SEATS || phase !== 'play') return;
    const p = seatBot(true);
    toast(p.name + ' (bot) took a seat');
    syncAllPads();
  }
  // Bots: Off clears every bot seat (the Host seat always stays); turning bots back on refills open seats.
  function applyBotSeats(deal: boolean): void {
    if (disputed) acceptLast();
    if (!botsOn()) {
      for (const p of players.slice()) if (p.isBot && players.indexOf(p) > 0) dropSeat(p);
    } else while (players.length < SEATS) seatBot(deal && phase === 'play');
    if (phase === 'play') botTimer = botControlled(players[cur]) ? (botTimer === null ? 1.15 : botTimer) : null;
    focus.rail = Math.min(focus.rail, SEATS);
  }
  function seatActions(i: number): SeatAction[] {
    const p = players[i];
    if (!p) return [{ id: 'addbot', label: 'Add Bot to Seat', on: phase === 'play' }, { id: 'close', label: 'Cancel', on: true }];
    const acts: SeatAction[] = [];
    if (botControlled(p)) acts.push({ id: 'rejoin', label: p.away || p.wasHuman ? 'Rejoin Seat' : 'Seat a Human', on: true });
    else acts.push({ id: 'away', label: 'Sit Out (Bot Plays)', on: true });
    if (!p.isBot) acts.push({ id: 'bot', label: 'Switch to Bot', on: true });
    acts.push({ id: 'kick', label: p.isBot && !p.wasHuman ? 'Remove Bot' : 'Resign / Kick', on: players.length > minSeats() });
    acts.push({ id: 'close', label: 'Cancel', on: true });
    return acts;
  }
  function seatAction(i: number, id: SeatActionId): void {
    const p = players[i];
    if (id === 'addbot') addBot();
    else if (id === 'rejoin') rejoinSeat(p);
    else if (id === 'away') setAway(p, true);
    else if (id === 'bot') switchToBot(p);
    else if (id === 'kick') { kickSeat(p); focus.rail = Math.min(focus.rail, SEATS); }
  }

  // ---- Dictionary-backed AI bot (anchor/rack word finder) ----
  const SCRATCH = new Uint8Array(26);
  const TOUCHED = new Int16Array(26);

  function buildFreq(rack: readonly RackTile[]): number[] {
    const f = new Array<number>(27).fill(0); // 0..25 letters, 26 = blanks
    for (const t of rack) f[t.blank ? 26 : t.l.charCodeAt(0) - 65]++;
    return f;
  }

  function canForm(word: string, freq: readonly number[]): boolean {
    let blanks = freq[26];
    let tn = 0;
    for (let i = 0; i < word.length; i++) {
      const ch = word.charCodeAt(i) - 65;
      if (ch < 0 || ch > 25) return false;
      if (SCRATCH[ch] === 0) TOUCHED[tn++] = ch;
      SCRATCH[ch]++;
    }
    let ok = true;
    for (let j = 0; j < tn; j++) {
      const ch = TOUCHED[j];
      const rem = SCRATCH[ch] - freq[ch];
      if (rem > 0) {
        if (blanks >= rem) blanks -= rem; else { ok = false; break; }
      }
    }
    for (let j = 0; j < tn; j++) SCRATCH[TOUCHED[j]] = 0;
    return ok;
  }

  // Build placements for `word` at (sr,sc). Cells already holding the correct
  // board letter are reused for free; rack tiles (or blanks) cover the rest.
  // mustBeEmpty: reject any occupied cell (prefix/suffix extensions).
  function botPlacements(
    word: string,
    sr: number,
    sc: number,
    horizontal: boolean,
    rack: readonly RackTile[],
    mustBeEmpty: boolean,
  ): BotPlacement[] | null {
    const out: BotPlacement[] = [];
    const used = new Array<boolean>(rack.length).fill(false);
    for (let i = 0; i < word.length; i++) {
      const r = horizontal ? sr : sr + i;
      const c = horizontal ? sc + i : sc;
      if (!inside(r, c)) return null;
      const cell = at(r, c);
      const ch = word[i];
      if (cell) {
        if (mustBeEmpty || cell.l !== ch) return null;
        continue;
      }
      let ri = -1;
      for (let k = 0; k < rack.length; k++) if (!used[k] && !rack[k].blank && rack[k].l === ch) { ri = k; break; }
      if (ri < 0) for (let k = 0; k < rack.length; k++) if (!used[k] && rack[k].blank) { ri = k; break; }
      if (ri < 0) return null;
      used[ri] = true;
      out.push({ r, c, l: ch, v: rack[ri].blank ? 0 : rack[ri].v, blank: rack[ri].blank, isNew: true, ri });
    }
    return out;
  }

  // Maximal runs of 2+ letters (rows then columns) over the occupied bounding box.
  function boardRuns(): BoardRun[] {
    const runs: BoardRun[] = [];
    const box = tilesBox();
    if (!box) return runs;
    for (let r = box.r0; r <= box.r1; r++) {
      let start = -1, word = '';
      for (let c = box.c0; c <= box.c1 + 1; c++) {
        const t = at(r, c);
        if (t) { if (start === -1) start = c; word += t.l; }
        else { if (word.length > 1) runs.push({ word, row: r, col: start, horizontal: true }); start = -1; word = ''; }
      }
    }
    for (let c = box.c0; c <= box.c1; c++) {
      let start = -1, word = '';
      for (let r = box.r0; r <= box.r1 + 1; r++) {
        const t = at(r, c);
        if (t) { if (start === -1) start = r; word += t.l; }
        else { if (word.length > 1) runs.push({ word, row: start, col: c, horizontal: false }); start = -1; word = ''; }
      }
    }
    return runs;
  }

  // Unique ordered sequences of n rack letters (blanks skipped).
  function rackSeqs(rack: readonly RackTile[], n: number): string[] {
    const out: string[] = [];
    const seen = new Set<string>();
    const used = new Array<boolean>(rack.length).fill(false);
    const curSeq: string[] = [];
    (function rec() {
      if (curSeq.length === n) {
        const s = curSeq.join('');
        if (!seen.has(s)) { seen.add(s); out.push(s); }
        return;
      }
      for (let i = 0; i < rack.length; i++) {
        if (used[i] || rack[i].blank) continue;
        used[i] = true; curSeq.push(rack[i].l);
        rec();
        curSeq.pop(); used[i] = false;
      }
    })();
    return out;
  }

  // Build the prefix index only for Master. Each start must reach an anchor
  // with its rack, and every perpendicular word must pass before branching.
  let dictionaryPrefixes: Set<string> | null = null;
  function masterMove(rack: readonly RackTile[]): BotMove | null {
    if (!DICT) return null;
    const dict: Set<string> = DICT;
    if (!dictionaryPrefixes) {
      dictionaryPrefixes = new Set<string>();
      for (const w of dict) for (let n = 1; n < w.length; n++) dictionaryPrefixes.add(w.slice(0, n));
    }
    const prefixes = dictionaryPrefixes;
    const anchors = new Set<string>(findAnchors().map(t => idx(t.r, t.c)));
    const box = cursorBounds();
    let best: BotMove | null = null;
    for (const direction of [0, 1] as const) {
      const dr = direction, dc = 1 - direction;
      const within = (r: number, c: number): boolean => r >= box.r0 && r <= box.r1 && c >= box.c0 && c <= box.c1 && inside(r, c);
      const occupied = (r: number, c: number): BoardTile | null => at(r, c);
      const crosses = new Map<string, boolean>();
      function allowed(r: number, c: number, letter: string): boolean {
        const key = idx(r, c) + ':' + letter;
        if (!crosses.has(key)) {
          let prefix = '', suffix = '';
          for (let y = r - dc, x = c - dr; ; y -= dc, x -= dr) {
            const cell = occupied(y, x);
            if (!cell) break;
            prefix = cell.l + prefix;
          }
          for (let y = r + dc, x = c + dr; ; y += dc, x += dr) {
            const cell = occupied(y, x);
            if (!cell) break;
            suffix += cell.l;
          }
          crosses.set(key, (!prefix && !suffix) || dict.has(prefix + letter + suffix));
        }
        return crosses.get(key)!;
      }
      const tiles: BotPlacement[] = [];
      function extend(r: number, c: number, word: string, used: number, joined: boolean): void {
        const cell = occupied(r, c);
        if (!cell && joined && tiles.length && dict.has(word)) {
          const ev = evaluate(tiles, direction);
          if (ev.valid && (!best || ev.total > best.total)) best = { tiles: tiles.slice(), dir: direction, total: ev.total };
        }
        if (word && !prefixes.has(word)) return;
        if (cell) { extend(r + dr, c + dc, word + cell.l, used, joined); return; }
        if (!within(r, c)) return;
        const seen = new Set<string>();
        for (let ri = 0; ri < rack.length; ri++) {
          const tile = rack[ri];
          if ((used & (1 << ri)) || seen.has(tile.l)) continue;
          seen.add(tile.l);
          for (const l of tile.blank ? 'ABCDEFGHIJKLMNOPQRSTUVWXYZ' : tile.l) {
            const next = word + l;
            if ((!dict.has(next) && !prefixes.has(next)) || !allowed(r, c, l)) continue;
            tiles.push({ r, c, l, v: tile.v, blank: tile.blank, isNew: true, ri });
            extend(r + dr, c + dc, next, used | (1 << ri), joined || anchors.has(idx(r, c)));
            tiles.pop();
          }
        }
      }
      for (let r = box.r0; r <= box.r1; r++) for (let c = box.c0; c <= box.c1; c++) {
        if (!within(r, c) || occupied(r - dr, c - dc)) continue;
        let needed = 0;
        for (let y = r, x = c; within(y, x); y += dr, x += dc) {
          if (!occupied(y, x) && ++needed > rack.length) break;
          if (anchors.has(idx(y, x))) { extend(r, c, '', 0, false); break; }
        }
      }
    }
    return best;
  }

  function findBotMove(p: Player): BotMove | null {
    const dict = DICT;
    if (!dict) return null;
    const rack = p.rack;
    if (botSkill() === 'Master') return masterMove(rack);
    const isFirst = lockedCount === 0;
    const freq = buildFreq(rack);
    const candidates: BotCandidate[] = [];
    const deadline = Date.now() + 85;
    let attempts = 0;

    function tryPlacements(pl: BotPlacement[] | null, horizontal: boolean): void {
      if (!pl || !pl.length || ++attempts > 40000) return;
      const moveDir: Direction = horizontal ? 0 : 1;
      const ev = evaluate(pl, moveDir);
      if (!ev.valid) return;
      candidates.push({ word: ev.main, tiles: pl, total: ev.total, dir: moveDir });
    }

    const anchors = findAnchors().slice(0, 28);

    // Phase 1: words formable purely from the rack, laid across anchors.
    let wordsSeen = 0;
    for (const w of dict) {
      if (w.length < 2 || w.length > 7) continue;
      if (!canForm(w, freq)) continue;
      if (++wordsSeen > 500) break;
      for (const a of anchors) {
        for (let h = 0; h < 2; h++) {
          const horizontal = h === 0;
          for (let off = 0; off < w.length; off++) {
            const sr = horizontal ? a.r : a.r - off;
            const sc = horizontal ? a.c - off : a.c;
            const pl = botPlacements(w, sr, sc, horizontal, rack, false);
            if (pl) tryPlacements(pl, horizontal);
          }
        }
      }
      if (Date.now() > deadline) break;
    }

    // Phase 2: extend existing board words with 1-4 letter prefix/suffixes.
    if (!isFirst && Date.now() <= deadline) {
      for (const run of boardRuns()) {
        for (let n = 1; n <= Math.min(4, rack.length); n++) {
          for (const seq of rackSeqs(rack, n)) {
            if (dict.has(seq + run.word)) {
              const sr = run.horizontal ? run.row : run.row - n;
              const sc = run.horizontal ? run.col - n : run.col;
              tryPlacements(botPlacements(seq, sr, sc, run.horizontal, rack, true), run.horizontal);
            }
            if (dict.has(run.word + seq)) {
              const sr = run.horizontal ? run.row : run.row + run.word.length;
              const sc = run.horizontal ? run.col + run.word.length : run.col;
              tryPlacements(botPlacements(seq, sr, sc, run.horizontal, rack, true), run.horizontal);
            }
          }
        }
      }
    }

    return chooseMove(candidates, botSkill());
  }

  const COMMON_SHORT = new Set<string>(('AM AN AS AT BE BY DO GO HE IF IN IS IT ME MY NO OF ON OR SO TO UP US WE '+
    'AND ANT ANY ARE ARM ART ASK ATE BAD BAG BAN BAR BAT BAY BED BEE BET BIG BIN BIT BOW BOX BOY BUS BUT BUY '+
    'CAN CAP CAR CAT COP COT COW CRY CUP CUT DAY DEN DID DIG DIM DIP DOG DOT DRY DUE DUG EAR EAT EEL EGG END '+
    'ERA EYE FAN FAR FAT FED FEE FEW FIG FIN FIR FIT FIX FLY FOG FOR FOX FRY FUN FUR GAP GAS GET GUM GUT GUY '+
    'HAD HAM HAS HAT HAY HEN HER HID HIM HIP HIS HIT HOG HOP HOT HOW HUG HUM HUT ICE INK ITS JAM JAR JAW JET '+
    'JOB JOG JOY KEY KID KIT LAB LAD LAG LAP LAW LAY LED LEG LET LID LIE LIP LIT LOG LOT LOW MAD MAN MAP MAT '+
    'MAY MEN MET MIX MOB MOP MUD MUG NAP NET NEW NOD NOR NOT NOW NUN NUT OAK OAR OAT ODD OFF OIL OLD ONE '+
    'OUR OUT OWE OWL OWN PAD PAL PAN PAT PAW PAY PEA PEG PEN PEP PER PET PIE PIG PIN PIT POD POP POT PUB PUG '+
    'PUN PUP PUT RAG RAM RAN RAP RAT RAW RAY RED RID RIG RIM RIP ROB ROD ROT ROW RUB RUG RUN RUT SAD SAG SAP '+
    'SAT SAW SAY SEA SEE SET SEW SHE SHY SIN SIP SIR SIT SIX SKI SKY SLY SOB SOD SON SOW SOY SPA SPY SUB SUM '+
    'SUN TAB TAD TAG TAN TAP TAR TAX TEA TEN THE TIE TIN TIP TOE TON TOO TOP TOW TOY TRY TUB TUG TWO USE '+
    'VAN VAT VET VOW WAG WAR WAS WAX WAY WEB WED WET WHO WHY WIG WIN WIT WOE WON WOO WOW WRY YAM YAP YAW '+
    'YEA YES YET YOU ZIP ZOO BALL BIRD BOAT BOOK CARD CLUB COAT COLD COME DARK DOOR DOWN EACH FISH FOOD '+
    'FOOT GAME GOOD HAND HEAD HEAR HELP HERE HOME HOPE IDEA KEEP KIND KNOW LAND LAST LEFT LIFE LIKE LINE '+
    'LONG LOOK MADE MAKE MANY MIND MORE MOST MOVE MUCH MUST NAME NEAR NEED NEXT ONCE ONLY OPEN OVER PART '+
    'PLAY RAIN READ REAL REST ROAD ROCK ROOM SAME SEAT SHIP SHOW SIDE SOME SONG SOON STAR STAY STEP STOP '+
    'SUCH TAKE TALK TEAM TELL THAN THAT THEM THEN THEY THIS TILE TIME TREE TURN WALK WANT WARM WEEK WELL '+
    'WENT WERE WEST WHAT WHEN WILL WIND WISH WITH WOOD WORD WORK YEAR YOUR').split(' '));
  function chooseMove<T extends { word: string; total: number }>(candidates: T[], skill: SkillOption): T | null {
    if (!candidates.length) return null;
    let pool = candidates;
    if (skill === 'Easy') {
      const short = pool.filter(m => m.word.length <= 4 && !/[JQXZ]/.test(m.word));
      const familiar = short.filter(m => COMMON_SHORT.has(m.word));
      if (familiar.length) pool = familiar;
      else if (short.length) pool = short;
    }
    pool.sort((a, b) => a.total - b.total);
    if (skill === 'Master') return pool[pool.length - 1];
    const [low, high] = skill === 'Club' ? [0.60, 0.80] : [0.25, 0.45];
    const lo = Math.floor((pool.length - 1) * low), hi = Math.floor((pool.length - 1) * high);
    const pick = lo + Math.floor(Math.random() * (hi - lo + 1));
    return pool[clamp(pick, 0, pool.length - 1)];
  }

  // Permissive fallback bot (dictionary unavailable): greedy structural extension.
  function greedyBotMove(p: Player): BotMove | null {
    if (!p.rack.length) return null;
    const anchors = findAnchors().slice(0, 20);
    if (!anchors.length) return null;
    let best: BotMove | null = null;
    for (const a of anchors) {
      for (const d of [0, 1] as const) {
        const used: number[] = [];
        const tiles: BotPlacement[] = [];
        let r = a.r, c = a.c;
        let lastTotal = 0;
        // Humble bot: at most 3 tiles, and never chases premium squares.
        while (tiles.length < 3) {
          if (!inside(r, c) || at(r, c)) break;
          if (premium(r, c)) break;
          let stepBest: { i: number; total: number } | null = null;
          for (let i = 0; i < p.rack.length; i++) {
            if (used.indexOf(i) >= 0) continue;
            const tile = p.rack[i];
            const cand: PlacedTile[] = [...tiles, { r, c, l: tile.l, v: tile.v, blank: tile.blank, isNew: true }];
            const ev = evaluate(cand, d);
            if (!ev.valid) continue;
            if (!stepBest || ev.total > stepBest.total) stepBest = { i, total: ev.total };
          }
          if (!stepBest || stepBest.total <= lastTotal) break;
          used.push(stepBest.i);
          const tile = p.rack[stepBest.i];
          tiles.push({ r, c, l: tile.l, v: tile.v, blank: tile.blank, isNew: true, ri: stepBest.i });
          lastTotal = stepBest.total;
          if (d === 0) c++; else r++;
        }
        if (tiles.length) {
          const ev = evaluate(tiles, d);
          if (ev.valid && (!best || ev.total > best.total ||
              (ev.total === best.total && best.tiles.length > tiles.length))) {
            best = { tiles, total: ev.total, dir: d };
          }
        }
      }
    }
    return best;
  }

  function botMove(): void {
    if (phase !== 'play') { botTimer = null; return; }
    const p = players[cur];
    if (!botControlled(p)) { botTimer = null; return; }
    if (!p.rack.length) { botTimer = null; doPass(); return; }
    if (disputed && DICT && disputed.words.some(w => !DICT!.has(w.text))) challenge(p);
    if (acceptLast()) return;
    recallPending();
    const best = DICT ? findBotMove(p) : greedyBotMove(p);
    botTimer = null;
    if (best && best.tiles.length) {
      const committed: CommittedTile[] = best.tiles.map(t => ({ ...t, rackTile: p.rack[t.ri] }));
      const idxs = best.tiles.map(t => t.ri).sort((a, b) => b - a);
      for (const i of idxs) p.rack.splice(i, 1);
      const last = committed[committed.length - 1];
      cursor = { r: last.r, c: last.c };
      dir = best.dir;
      const ev = evaluate(committed, best.dir, true);
      if (ev.valid) commitPlay(ev, committed);
      else doPass();
    } else if (bag.length >= 7 && !pending.length) {
      doSwap(p, p.rack.map((_, i) => i)); // stuck rack (e.g. no vowels): trade it in rather than stall the table
    } else {
      doPass();
    }
  }

  // ---- Phone pads (private rack + live drag-and-drop board) ----
  function syncAllPads(): void {
    for (const p of players) if (p.slot !== null) syncPad(p);
  }
  // A phone seat is addressed by slot + occupant (one phone's hold on that slot). Racks are sent guarded by
  // the occupant, so a phone that later holds the slot gets nothing. `phone` stays set once a phone has held
  // the seat: its rack never returns to the TV or to the open-seat pool, only its token reclaims it.
  function bindPad(p: Player, slot: number, occupant: CouchPadOccupant): void {
    for (const q of players) if (q !== p && (q.slot === slot || (occupant > 0 && q.occupant === occupant))) unbindPad(q);
    p.slot = slot; p.occupant = occupant; p.phone = true;
  }
  // hold: the pad server keeps the slot for this phone, so the same occupant may come back to it.
  function unbindPad(p: Player, hold?: boolean): void {
    p.slot = null;
    if (!hold) p.occupant = 0;
  }

  function tileId(t: RackTile): number {
    if (!tileIds.has(t)) tileIds.set(t, nextTileId++);
    return tileIds.get(t)!;
  }
  const cursorLabel = (): string => infinite() ? '(' + cursor.c + ', ' + (-cursor.r) + ')' : String.fromCharCode(65 + cursor.r) + (cursor.c + 1);

  // Live board for the phone: [r, c, letter, value, blank, isNew, rackTileId|null].
  function boardCells(): BoardCellTuple[] {
    const cells: BoardCellTuple[] = [];
    for (const t of board.values()) cells.push([t.r, t.c, t.l, t.v, t.blank ? 1 : 0, 0, null]);
    for (const t of pending) cells.push([t.r, t.c, t.l, t.v, t.blank ? 1 : 0, 1, tileId(t.rackTile)]);
    return cells;
  }
  // Region the phone board renders: Classic 15x15, or the Infinite cluster padded by 5 (at least 15x15 around the origin).
  function padBounds(): PadBounds {
    if (!infinite()) return { minR: 0, maxR: N - 1, minC: 0, maxC: N - 1 };
    let box: GridBox = { r0: -7, r1: 7, c0: -7, c1: 7 };
    const t0 = tilesBox();
    if (t0) box = { r0: Math.min(box.r0, t0.r0 - 5), r1: Math.max(box.r1, t0.r1 + 5), c0: Math.min(box.c0, t0.c0 - 5), c1: Math.max(box.c1, t0.c1 + 5) };
    for (const t of pending) box = { r0: Math.min(box.r0, t.r - 5), r1: Math.max(box.r1, t.r + 5), c0: Math.min(box.c0, t.c - 5), c1: Math.max(box.c1, t.c + 5) };
    return { minR: box.r0, maxR: box.r1, minC: box.c0, maxC: box.c1 };
  }

  function syncPad(p: Player): void {
    if (p.slot === null) return;
    try {
      const ev = evaluate(pending, dir, true, settings.rules === 'Casual');
      CouchKit.sendToPad(p.slot, {
        t: 'sync',
        full: false, host:p===players[0], name:p.name, mode:settings.mode, lookup:canLookup(), setup:draft,
        round:disputed?.round, tabletop:settings.rules==='Tabletop', challenge:disputed && disputed.player!==p ? disputed.words[0].text : '',
        canAccept:!!disputed && p===players[cur], finalBoard, highlights:phase==='over'?highlights().map(h=>h.title+'\u2002'+h.move.word):[], remaining:Math.ceil(remaining), placed:pending.length,
        yourTurn: !draft && !disputed && phase === 'play' && players[cur] === p && !botControlled(p),
        away: !!p.away, bot: !!p.isBot,
        dir: dir === 0 ? 'ACROSS' : 'DOWN',
        cursor: { r: cursor.r, c: cursor.c }, cursorLabel: cursorLabel(),
        cursorStar: cursor.r === center().r && cursor.c === center().c, cursorOpen: !!openSquare(), firstMove: !lockedCount,
        infinite: infinite(), bounds: padBounds(), boardCells: boardCells(),
        rack: p.rack.map(t=>({id:tileId(t),l:t.l,v:t.v,b:t.blank?1:0})),
        score: p.score,
        bag: bag.length, bagLabel: bagLabel(), goal: modeInfo().goal,
        turnName: players[cur].name,
        phase,
        preview: { letters:(ev.words[0]?.cells || pending).map(cell=>{
          const pt = cell.isNew ? pending.find(t=>t.r===cell.r && t.c===cell.c) : undefined;
          return { l:cell.l, id:pt ? tileId(pt.rackTile) : null };
        }), valid: ev.valid, score: ev.total, reason: ev.reason, words: ev.words.map(w => w.text) },
        swapOk: phase === 'play' && bag.length >= 7 && pending.length === 0,
        lastPlay,
        players: players.map((q, i) => ({ name: q.name, score: q.score, turn: i === cur, bot: q.isBot, away: !!q.away, phone: q.slot !== null })),
      }, { occupant: p.occupant });
    } catch (_e) { /* pad delivery is best-effort */ }
  }

  function padHint(slot: number, text: string): void {
    try { CouchKit.sendToPad(slot, { t: 'hint', text }); } catch (_e) { /* best-effort */ }
  }
  function applyPadProfile(p: Player | undefined, prof: PadProfilePatch | null | undefined): void {
    if (!p || !prof) return;
    if (prof.name) p.name = prof.name.slice(0, 16);
    if (prof.emoji !== undefined) p.emoji = prof.emoji;
    if (prof.avatarImage !== undefined) p.avatarImage = prof.avatarImage;
  }

  function assignSeat(slot: number, occupant: CouchPadOccupant): Player | null {
    if (!players[0].phone && !botControlled(players[0])) { bindPad(players[0], slot, occupant); return players[0]; }
    for (let i = 0; i < players.length; i++) {
      const p = players[i];
      if (p.isBot && !p.phone && !p.wasHuman) {
        p.isBot = false;
        bindPad(p, slot, occupant);
        p.name = 'Player ' + (i + 1);
        if (players[cur] === p) botTimer = null;
        return p;
      }
    }
    for (let i = 1; i < players.length; i++) {
      const p = players[i];
      if (!botControlled(p) && !p.phone) { bindPad(p, slot, occupant); return p; }
    }
    if (phase==='play' && players.length < SEATS) {
      const p = mkPlayer('Player ' + (players.length + 1), false, 0, []);
      bindPad(p, slot, occupant);
      for (let i = 0; i < 7 && bag.length; i++) p.rack.push(bag.shift()!);
      topUpBag();
      players.push(p);
      return p;
    }
    return null; // table full - spectating
  }

  const settingLabels: Record<SettingKey, string> = {rules:'Rules',lookup:'Word Check',mode:'Board',timer:'Turn timer',skill:'Bots',tvRack:'Solo TV rack',screensaver:'Screensaver'};
  // The on-TV wooden rack lights up either on request or automatically when Seat 0 is a
  // human playing without a phone - so one person vs. bots can sit on the couch and still
  // see (and reach) their own tiles. Pads override Auto so multi-phone tables stay private.
  function tvRackActive(): boolean {
    if (settings.tvRack === 'On') return true;
    if (settings.tvRack === 'Off') return false;
    const p = players[0];
    return !!p && !p.isBot && !p.away && !p.phone && phase === 'play';
  }
  const hasCK = (n: keyof CouchKitAPI): boolean => typeof CouchKit[n] === 'function';
  function syncMenuExit(): void { if (hasCK('setMenuExitsApp')) CouchKit.setMenuExitsApp(!!draft); }
  function openSetup(): void {
    draft = draft ? null : {...settings};
    settingRow = 0; setupBtn = 1; syncAllPads(); syncMenuExit();
  }
  function isSettingKey(key: string): key is SettingKey {
    return Object.prototype.hasOwnProperty.call(options, key);
  }
  function selectSetting(key: string | undefined, value: unknown): void {
    if (!draft || typeof key !== 'string' || !isSettingKey(key) || typeof value !== 'string') return;
    const allowed: readonly string[] = options[key];
    if (!allowed.includes(value)) return;
    if (key === 'lookup' && draft.rules === 'Strict') return;
    (draft as unknown as Record<SettingKey, string>)[key] = value;
    if (key === 'rules') draft.lookup = value === 'Casual' ? 'On' : 'Off';
    syncAllPads();
  }
  function applySetup(): void {
    if (!draft) return;
    const restart = draft.mode!==settings.mode;
    const resetClock = draft.timer!==settings.timer;
    const reseat = (draft.skill==='Off')!==(settings.skill==='Off');
    if (disputed && draft.rules!==settings.rules) acceptLast();
    settings=draft; draft=null;
    if (reseat) applyBotSeats(!restart);
    lastActivityAt = frameTime;
    if (restart) newGame();
    else { if (resetClock) remaining=seconds(); syncAllPads(); }
    syncMenuExit();
  }

  function sessionToken(storage: TokenStorage, randomBytes: () => Uint8Array): string {
    const key='couchwords_tok', saved=storage.get(key);
    if (saved && /^[a-f0-9]{32}$/.test(saved)) return saved;
    const token=Array.from(randomBytes(),n=>n.toString(16).padStart(2,'0')).join('');
    storage.set(key,token); return token;
  }
  function hello(name: string, tok: string): { t: string; n: string; tok: string } { return {t:'hi',n:name,tok}; }

  function handlePad(slot: number, msg: IncomingPadMessage | null, _raw?: string, occupant?: CouchPadOccupant): void {
    try {
      if (!msg || msg.t !== 'm') return;
      // While the pre-game lobby owns seat assignment, CouchKit's own lobby pad listener
      // handles joins/ready. Our game-side protocol only resumes once onStart has fired.
      if (lobbyActive()) return;
      if (msg.a !== 'ping') noteActivity();
      const token = typeof msg.token==='string' && /^[a-f0-9]{32}$/.test(msg.token) ? msg.token : null;
      if (token && kicked.has(token)) { try { CouchKit.sendToPad(slot, { t: 'sync', full: true }); } catch (_e) { /* ignore */ } return; }
      const occ: CouchPadOccupant = typeof occupant === 'number' && occupant > 0 ? occupant : 0;
      let held: Player | null = players.find(p => p.slot === slot) || null;
      if (held && held.occupant !== occ) { unbindPad(held); held = null; } // a different phone holds this slot now
      // A seat is reclaimed by its token; one seated without a token yet (lobby roster) stays with its occupant.
      let seat: Player | null = (token && players.find(p => p.token === token)) || (held && !held.token ? held : null);
      if (held && held !== seat) {
        if (!token) return; // no token: never the seated player, and nothing private goes back
        unbindPad(held);
      }
      if (seat && seat !== held) bindPad(seat, slot, occ);
      if (!seat) {
        seat = assignSeat(slot, occ);
        if (!seat) {
          try { CouchKit.sendToPad(slot, { t: 'sync', full: true }); } catch (_e) { /* ignore */ }
          return;
        }
        if (typeof CouchKit.getPadProfile === 'function') applyPadProfile(seat, CouchKit.getPadProfile(slot));
        sfx('join');
        haptic('medium');
        toast(seat.name + ' joined from a phone');
        syncAllPads();
      }
      if (token) seat.token=token;
      if (msg.a==='ping') return;
      if (msg.a==='name' && typeof msg.name==='string') {
        seat.name=msg.name.trim().slice(0,16)||seat.name; syncAllPads(); return;
      }
      if (msg.a==='lookup') {
        if (settings.lookup !== 'On') return; // lookup disallowed by rules: silently drop
        if (!DICT || !canLookup()) return;    // dictionary missing or temporarily unavailable (Tabletop pending)
        const word = typeof msg.w==='string' ? msg.w.trim().toUpperCase().replace(/[^A-Z]/g,'') : '';
        if (!word || word.length > N) return;
        const ok = lookup(word);
        let pts = 0; for (let k=0;k<word.length;k++) pts += VAL[word[k]] || 0;
        CouchKit.sendToPad(slot, { t:'lookup', w: word, ok, pts: ok ? pts : 0 }, { occupant: seat.occupant });
        return;
      }
      if (msg.a==='away') { if (msg.on) setAway(seat, true); else rejoinSeat(seat); return; }
      if (seat===players[0]) {
        if (msg.a==='setup') { openSetup(); return; }
        if (msg.a==='setting') { selectSetting(msg.key,msg.value); return; }
        if (msg.a==='apply') { applySetup(); return; }
      }
      if (msg.a==='rematch' && phase==='over') { draft=null; newGame(); return; }
      if (draft) { syncPad(seat); return; }
      if (phase==='over' && msg.a==='finalView') { setFinalView(msg.view); return; }
      if (msg.a==='accept' && disputed && msg.round===disputed.round && seat===players[cur]) { acceptLast(); syncAllPads(); return; }
      if (msg.a==='challenge') { if (disputed && msg.round===disputed.round) challenge(seat); return; }
      if (msg.a === 'sync') { syncPad(seat); return; }
      if (disputed || phase !== 'play' || players[cur] !== seat || botControlled(seat)) { syncPad(seat); return; }
      if (msg.a === 'move') {
        if (msg.d === 'up') moveCursor(-1, 0);
        else if (msg.d === 'down') moveCursor(1, 0);
        else if (msg.d === 'left') moveCursor(0, -1);
        else if (msg.d === 'right') moveCursor(0, 1);
      } else if (msg.a === 'dir') {
        dir = dir === 0 ? 1 : 0; sfx('dir'); syncAllPads();
      } else if (msg.a === 'anchor') {
        nextAnchor();
      } else if (msg.a === 'place') {
        let i = (msg.i ?? 0) | 0;
        let stale = false;
        if (typeof msg.id === 'number') {
          i = seat.rack.findIndex(t => tileIds.get(t) === msg.id);
          if (i < 0) stale = true; // tile already placed (double tap) - ignore rather than place the wrong one
        }
        if (!stale) {
          const letter = i >= 0 && i < seat.rack.length && seat.rack[i].blank &&
            typeof msg.letter === 'string' && msg.letter.length === 1
            ? msg.letter.toUpperCase() : '';
          const over = letter >= 'A' && letter <= 'Z' ? letter : null;
          if (i >= 0 && i < seat.rack.length && !(seat.rack[i].blank && !over) && !placeFromRack(seat.rack, i, over))
            padHint(slot, 'Move cursor to an empty square');
          syncAllPads();
        }
      } else if (msg.a === 'placeAt') {
        let i = (msg.i ?? 0) | 0;
        let validIdx = true;
        if (typeof msg.id === 'number') {
          i = seat.rack.findIndex(t => tileIds.get(t) === msg.id);
          if (i < 0) validIdx = false; // stale drop of a tile that already left the rack
        }
        if (validIdx && i >= 0 && i < seat.rack.length) {
          const L = typeof msg.letter === 'string' ? msg.letter.toUpperCase() : '';
          const over = seat.rack[i].blank && /^[A-Z]$/.test(L) ? L : null;
          if (!placeAt(seat.rack, i, msg.r, msg.c, over)) {
            if (boardCoord(msg.r) && boardCoord(msg.c) && !squareFree(msg.r, msg.c)) padHint(slot, 'That square is taken');
            syncPad(seat);
          }
        }
      } else if (msg.a === 'movePending') {
        if (!movePending(msg.id, msg.r, msg.c)) syncPad(seat);
      } else if (msg.a === 'cursor') {
        if (boardCoord(msg.r) && boardCoord(msg.c) && inside(msg.r, msg.c)) {
          const b = cursorBounds();
          cursor = { r: clamp(msg.r, b.r0, b.r1), c: clamp(msg.c, b.c0, b.c1) };
          sfx('move');
        }
      } else if (msg.a === 'undo') {
        undoTile(msg.id);
      } else if (msg.a === 'recallAll') {
        if (pending.length) {
          const first = pending.slice().sort((a, b) => a.r - b.r || a.c - b.c)[0];
          recallPending();
          cursor = { r: first.r, c: first.c };
          sfx('recall');
        }
      } else if (msg.a === 'swap') {
        doSwap(seat, msg.indices);
      } else if (msg.a === 'shuffle') {
        const rk = seat.rack;
        for (let i = rk.length - 1; i > 0; i--) {
          const j = (Math.random() * (i + 1)) | 0;
          const t = rk[i]; rk[i] = rk[j]; rk[j] = t;
        }
        sfx('shuffle');
        syncAllPads();
      } else if (msg.a === 'pass') {
        doPass();
      } else if (msg.a === 'play') {
        playWord();
      }
      syncAllPads();
    } catch (_e) { /* never let a bad phone message throw */ }
  }
  CouchKit.onPadMessage(handlePad);
  // Seat occupancy from the pad server: a dropped phone's seat lets go of its slot at once, the same phone
  // coming back is rebound and resynced, and any other phone on that slot starts as a new one.
  function onPadDisconnect(ev: Pick<CouchPadDisconnectEvent, 'slot' | 'occupant' | 'reserved'>): void {
    for (const p of players) if (p.slot === ev.slot) unbindPad(p, ev.reserved === true && p.occupant === ev.occupant);
  }
  function onPadReplaced(ev: Pick<CouchPadReplacedEvent, 'slot' | 'occupant' | 'previousOccupant'>): void {
    for (const p of players) if (p.slot === ev.slot || (ev.previousOccupant > 0 && p.occupant === ev.previousOccupant)) unbindPad(p);
  }
  function onPadConnect(ev: Pick<CouchPadConnectEvent, 'slot' | 'occupant' | 'previousOccupant' | 'replaced'>): void {
    if (ev.replaced || !(ev.occupant > 0)) return;
    const p = players.find(q => q.slot === null && q.occupant === ev.occupant);
    if (p) { bindPad(p, ev.slot, ev.occupant); syncPad(p); }
  }
  if (typeof addEventListener === 'function') {
    addEventListener('paddisconnect', onPadDisconnect);
    addEventListener('padreplaced', onPadReplaced);
    addEventListener('padconnect', onPadConnect);
  }
  function applyHostProfile(): void {
    if (typeof CouchKit.hostProfile !== 'function') return;
    const hp = CouchKit.hostProfile();
    if (!hp || !players[0] || players[0].phone || players[0].isBot) return;
    if (hp.name && players[0].name === 'Host') players[0].name = hp.name.slice(0, 16);
    if (hp.avatarImage) players[0].avatarImage = hp.avatarImage;
  }
  applyHostProfile();
  if (typeof addEventListener === 'function') addEventListener('hostprofile', applyHostProfile);
  function onPadProfileUpdate(slot: number, prof: PadProfilePatch | null): void {
    if (!prof) return;
    const p = players.find(x => x.slot === slot);
    if (!p) return;
    applyPadProfile(p, prof);
    syncAllPads();
  }
  if (typeof CouchKit.onPadProfile === 'function') CouchKit.onPadProfile(onPadProfileUpdate);

  // ---- TV input: keyboard (Mac preview) + Siri Remote / gamepad, one focus model ----
  function enterRail(): void {
    focus = { area: 'rail', rail: clamp(cur, 0, SEATS - 1) };
    sfx('focus');
  }
  function enterRack(rackIdx?: number): void {
    const rack = players[0] ? players[0].rack : [];
    const first = Math.min(Math.max(0, rackIdx == null ? 0 : rackIdx), TV_RACK_SLOTS + TV_RACK_CHIPS.length - 1);
    focus = { area: 'rack', rail: SEATS, rackIdx: first };
    if (rack.length === 0 && first < TV_RACK_SLOTS) focus.rackIdx = TV_RACK_SLOTS + 3;
    sfx('focus');
  }
  function rackFireTile(i: number): void {
    const seat = players[0];
    if (!seat || phase !== 'play' || botControlled(seat) || players[cur] !== seat || disputed || draft) { sfx('error'); return; }
    const tile = seat.rack[i];
    if (!tile) { sfx('error'); return; }
    if (tile.blank) { toast('Blank tiles need a phone to pick a letter'); sfx('error'); return; }
    if (placeFromRack(seat.rack, i, null)) {
      focus.rackIdx = Math.min(i, Math.max(0, seat.rack.length - 1));
      syncAllPads();
    }
  }
  function rackFireChip(i: number): void {
    if (!tvRackChipEnabled(i)) { sfx('error'); return; }
    const seat = players[0];
    if (!seat) { sfx('error'); return; }
    if (i === 0) {
      dir = dir === 0 ? 1 : 0; sfx('dir'); haptic('light'); syncAllPads();
    } else if (i === 1) {
      const rk = seat.rack;
      for (let j = rk.length - 1; j > 0; j--) {
        const k = (Math.random() * (j + 1)) | 0;
        const t = rk[j]; rk[j] = rk[k]; rk[k] = t;
      }
      sfx('shuffle'); syncAllPads();
    } else if (i === 2) {
      if (pending.length > 0) {
        undoTile();
        if (pending.length === 0) focus.rackIdx = seat.rack.length > 0 ? 0 : TV_RACK_SLOTS + 3;
      } else {
        const indices = seat.rack.map((_, slotIdx) => slotIdx);
        doSwap(seat, indices);
      }
    } else if (i === 3) {
      doPass();
    }
  }
  function rackKey(k: string): void {
    const TOTAL = TV_RACK_SLOTS + TV_RACK_CHIPS.length;
    if (focus.rackIdx == null) focus.rackIdx = 0;
    if (k === 'ArrowLeft') { focus.rackIdx = clamp(focus.rackIdx - 1, 0, TOTAL - 1); sfx('focus'); return; }
    if (k === 'ArrowRight') { focus.rackIdx = clamp(focus.rackIdx + 1, 0, TOTAL - 1); sfx('focus'); return; }
    if (k === 'ArrowUp') { focus.area = 'rail'; focus.rail = clamp(cur, 0, SEATS - 1); sfx('focus'); return; }
    if (k === 'ArrowDown') { sfx('error'); return; }
    if (k === 'Escape') { focus.area = 'board'; sfx('focus'); return; }
    if (k === 'Backspace') { undoTile(); return; }
    if (k === 'Space') { dir = dir === 0 ? 1 : 0; sfx('dir'); haptic('light'); syncAllPads(); return; }
    if (k === 'Enter') {
      if (focus.rackIdx < TV_RACK_SLOTS) rackFireTile(focus.rackIdx);
      else rackFireChip(focus.rackIdx - TV_RACK_SLOTS);
    }
  }
  function toggleQR(): void {
    overlay = overlay && overlay.kind === 'qr' ? null : { kind: 'qr' };
    sfx('focus');
  }
  function overlayKey(k: string): void {
    if (!overlay) return;
    if (overlay.kind === 'qr') {
      if (k === 'Enter' || k === 'Escape' || k === 'PlayPause') overlay = null;
      return;
    }
    const acts = seatActions(overlay.seat);
    if (k === 'ArrowDown' || k === 'ArrowUp') {
      overlay.row = (overlay.row + (k === 'ArrowDown' ? 1 : acts.length - 1)) % acts.length;
      sfx('focus');
    } else if (k === 'Escape' || k === 'ArrowLeft') overlay = null;
    else if (k === 'Enter') {
      const act = acts[overlay.row];
      if (!act.on) { sfx('error'); return; }
      const seat = overlay.seat;
      overlay = null;
      seatAction(seat, act.id);
    }
  }
  function railKey(k: string): void {
    if (k === 'ArrowUp' || k === 'ArrowDown') {
      focus.rail = clamp(focus.rail + (k === 'ArrowDown' ? 1 : -1), 0, SEATS);
      sfx('focus');
    } else if (k === 'ArrowRight' || k === 'Escape') { focus.area = 'board'; sfx('focus'); }
    else if (k === 'Enter') {
      if (focus.rail === SEATS) { if (tvRackActive()) enterRack(); else toggleQR(); }
      else { overlay = { kind: 'seat', seat: focus.rail, row: 0 }; sfx('focus'); }
    }
  }
  function panKey(k: string): void {
    if (k === 'ArrowUp') panBy(-1, 0);
    else if (k === 'ArrowDown') panBy(1, 0);
    else if (k === 'ArrowLeft') panBy(0, -1);
    else if (k === 'ArrowRight') panBy(0, 1);
    else if (k === 'Enter') cycleZoom();
    else if (k === 'Escape') { focus.area = 'board'; cam.zoom = 1; sfx('focus'); }
  }
  // Map TV / keyboard / Siri Remote keys onto the lobby's navigation actions.
  // 'back' is intentionally unmapped: lobby.close() would leave the TV with no game to
  // render until onStart fires. The app exits via the Menu button (manageMenuExit: true).
  function lobbyKey(k: string): void {
    if (!lobby) return;
    if (k === 'ArrowUp') lobby.handleInput('up');
    else if (k === 'ArrowDown') lobby.handleInput('down');
    else if (k === 'ArrowLeft') lobby.handleInput('left');
    else if (k === 'ArrowRight') lobby.handleInput('right');
    else if (k === 'Enter' || k === 'Space' || k === 'PlayPause') lobby.handleInput('select');
  }
  function handleKey(k: string, shift = false): void {
    if (!k) return;
    if (lobbyActive()) { lobbyKey(k); return; }
    if (noteActivity()) return; // the first press only wakes the screensaver
    if (draft) {
      const rows = SETTING_KEYS.length + 1;
      if (k==='ArrowDown' || k==='ArrowUp') { settingRow=(settingRow+(k==='ArrowDown'?1:rows-1))%rows; sfx('focus'); }
      if (k==='ArrowRight' || k==='ArrowLeft') {
        if (settingRow === SETTING_KEYS.length) {
          setupBtn = k === 'ArrowLeft' ? 0 : 1;
          sfx('focus');
        } else {
          const key=SETTING_KEYS[settingRow], values: readonly string[]=options[key];
          selectSetting(key,values[(values.indexOf(draft[key])+(k==='ArrowRight'?1:values.length-1))%values.length]);
        }
      }
      if (k==='Enter') { if (settingRow === SETTING_KEYS.length && setupBtn === 0) openSetup(); else applySetup(); }
      if (k==='Escape') openSetup();
      return;
    }
    if (overlay) { overlayKey(k); return; }
    if (disputed) {
      if (k==='KeyC' || k==='PlayPause') { challenge(players[cur]); return; }
      if (k==='ArrowLeft') { challengeFocus = 0; sfx('focus'); return; }
      if (k==='ArrowRight') { challengeFocus = 1; sfx('focus'); return; }
      if (k==='Enter') {
        if (challengeFocus === 0) challenge(players[cur]);
        else { acceptLast(); syncAllPads(); }
        return;
      }
      if (k==='Escape') { openSetup(); return; }
      return;
    }
    if (phase === 'over') {
      if (k==='KeyR' && !finalBoard) { newGame(); return; }
      if (k==='PlayPause') { newGame(); return; }
      if (k==='Escape') { if (finalBoard) setFinalView('results'); else openSetup(); return; }
      if (!finalBoard && (k==='ArrowLeft' || k==='ArrowRight')) {
        overFocus = k === 'ArrowLeft' ? 0 : 1;
        sfx('focus');
        return;
      }
      if (k==='Enter' || k==='Space') {
        if (finalBoard) setFinalView('results');
        else if (overFocus === 1) newGame();
        else setFinalView('board');
        return;
      }
      if (/^Digit[1-3]$/.test(k)) setFinalView(Number(k.slice(-1))-1);
      return;
    }
    if (k === 'PlayPause') {
      if (phase === 'play' && pending.length && !botControlled(players[cur])) { playWord(); return; }
      toggleQR(); return;
    }
    if (k === 'KeyQ' && !shift) { toggleQR(); return; }
    if (k === 'KeyS' && !shift) { openSetup(); return; }
    if (focus.area === 'rail') { railKey(k); return; }
    if (focus.area === 'pan') { panKey(k); return; }
    if (focus.area === 'rack') {
      if (!tvRackActive()) { focus = { area: 'board', rail: focus.rail || 0 }; sfx('focus'); return; }
      rackKey(k); return;
    }
    if (k === 'Escape') {
      if (pending.length > 0 && tvRackActive()) enterRack(TV_RACK_SLOTS + 2);
      else openSetup();
      return;
    }
    if (k === 'ArrowLeft' && cursor.c <= cursorBounds().c0) {
      if (tvRackActive()) { enterRack(); return; }
      if (!pending.length) { enterRail(); return; }
    }
    if (k === 'ArrowDown' && tvRackActive() && cursor.r >= cursorBounds().r1) {
      enterRack(); return;
    }
    if (k === 'ArrowUp') moveCursor(-1, 0);
    else if (k === 'ArrowDown') moveCursor(1, 0);
    else if (k === 'ArrowLeft') moveCursor(0, -1);
    else if (k === 'ArrowRight') moveCursor(0, 1);
    else if (k === 'Space') { dir = dir === 0 ? 1 : 0; sfx('dir'); haptic('light'); syncAllPads(); }
    else if (k === 'Enter') {
      if (infinite() && !pending.length) { focus.area = 'pan'; sfx('focus'); }
      else if (!pending.length && tvRackActive()) enterRack();
      else playWord();
    }
    else if (k === 'Backspace') undoTile();
    else if (k.length === 4 && k.slice(0, 3) === 'Key') placeByKey(k.slice(3));
  }

  window.addEventListener('keydown', function (e: KeyboardEvent) {
    try {
      if (!e || !e.code) return;
      if (e.preventDefault) e.preventDefault();
      lastInput = 'keys';
      handleKey(e.code, !!e.shiftKey);
    } catch (_err) { /* input never throws */ }
  });

  // Siri Remote / extended gamepads arrive as non-remote pads; phones use pad messages.
  // Filter synthetic 'Mac Keyboard' pad so keyboard events and physical pads both work without duplicating input.
  // Siri Remote maps: 0 Select -> Enter, 2 Play/Pause -> PlayPause, 9 Menu -> Escape.
  const SIRI_KEYS: Record<number, string> = { 12: 'ArrowUp', 13: 'ArrowDown', 14: 'ArrowLeft', 15: 'ArrowRight',
    0: 'Enter', 2: 'PlayPause', 9: 'Escape' };
  const PAD_KEYS: Record<number, string> = { 12: 'ArrowUp', 13: 'ArrowDown', 14: 'ArrowLeft', 15: 'ArrowRight',
    0: 'Enter', 1: 'Escape', 2: 'Space', 3: 'Backspace', 9: 'PlayPause' };
  const SIRI_BUTTONS: readonly number[] = Object.keys(SIRI_KEYS).map(Number);
  const PAD_BUTTONS: readonly number[] = Object.keys(PAD_KEYS).map(Number);
  const padHeld = new Set<string>();
  function pollRemote(): void {
    if (typeof navigator === 'undefined' || !navigator.getGamepads) return;
    const pressed = new Map<string, { key: string; input: 'siri' | 'pad' }>();
    for (const gp of navigator.getGamepads()) {
      if (!gp || !gp.connected || gp.remote || gp.id === 'Mac Keyboard') continue;
      const isSiri = !!gp.isMicroGamepad || gp.style === 'siri';
      const keys = isSiri ? SIRI_KEYS : PAD_KEYS;
      const buttons = isSiri ? SIRI_BUTTONS : PAD_BUTTONS;
      for (const b of buttons) {
        if (gp.buttons[b] && gp.buttons[b].pressed) {
          pressed.set(gp.index + ':' + b, { key: keys[b], input: isSiri ? 'siri' : 'pad' });
        }
      }
    }
    for (const [id, ev] of pressed) {
      if (!padHeld.has(id)) {
        lastInput = ev.input;
        handleKey(ev.key, false);
      }
    }
    padHeld.clear();
    for (const id of pressed.keys()) padHeld.add(id);
  }

  // ---- Audio & haptics ----
  function sfx(name: SoundName): void {
    const sound: SoundDef = activeTheme.sounds[name];
    if (!sound) return;
    if (sound.noise) CouchKit.playNoise(...sound.noise);
    const pitch = Math.pow(sound.climb || 1, Math.max(0, pending.length - 1));
    for (const tone of sound.tones || []) {
      const [hz, ms, wave, volume, end] = tone;
      CouchKit.playTone(hz * pitch, ms, wave, volume, (end || hz) * pitch);
    }
    if (sound.repeatMs) knockAt = frameTime + sound.repeatMs;
  }

  function haptic(kind: CouchHapticKind): void {
    try { CouchKit.haptic(kind); } catch (_e) { /* optional */ }
  }

  // ---- Infinite camera: auto-frame active tiles, settle on whole cells ----
  const cellPx = (): number => Math.round(CELL * cam.zoom);
  function frameTarget(): void {
    if (!infinite()) return;
    const s = cellPx(), cols = VIEW.w / s, rows = VIEW.h / s, margin = 2;
    let box = tilesBox();
    for (const t of pending) box = growBox(box, t.r, t.c);
    if (phase === 'play') box = growBox(box, cursor.r, cursor.c);
    if (!box) { const C = center(); box = { r0: C.r, r1: C.r, c0: C.c, c1: C.c }; }
    const fit = (lo: number, hi: number, span: number, focusAt: number): number => {
      let t = Math.round((lo + hi + 1) / 2 - span / 2);
      if (hi - lo + 1 + 2 * margin > span) t = clamp(t, Math.ceil(focusAt + 1 + margin - span), Math.floor(focusAt - margin));
      return t;
    };
    cam.tx = fit(box.c0, box.c1, cols, cursor.c);
    cam.ty = fit(box.r0, box.r1, rows, cursor.r);
  }
  function panLimits(): { x0: number; x1: number; y0: number; y1: number } {
    const s = cellPx(), cols = VIEW.w / s, rows = VIEW.h / s;
    const box = tilesBox() || { r0: 0, r1: 0, c0: 0, c1: 0 };
    return { x0: Math.floor(box.c0 - 3 - cols / 2), x1: Math.ceil(box.c1 + 4 - cols / 2),
      y0: Math.floor(box.r0 - 3 - rows / 2), y1: Math.ceil(box.r1 + 4 - rows / 2) };
  }
  function panBy(dr: number, dc: number): void {
    const lim = panLimits();
    const tx = clamp(cam.tx + dc, lim.x0, lim.x1), ty = clamp(cam.ty + dr, lim.y0, lim.y1);
    if (tx === cam.tx && ty === cam.ty) { sfx('error'); return; }
    cam.tx = tx; cam.ty = ty; sfx('move');
  }
  function cycleZoom(): void {
    const before = cellPx(), cx = cam.tx + VIEW.w / before / 2, cy = cam.ty + VIEW.h / before / 2;
    const ocx = cam.ox + VIEW.w / before / 2, ocy = cam.oy + VIEW.h / before / 2;
    cam.zoom = ZOOMS[(ZOOMS.indexOf(cam.zoom) + 1) % ZOOMS.length];
    const s = cellPx();
    const lim = panLimits();
    cam.tx = clamp(Math.round(cx - VIEW.w / s / 2), lim.x0, lim.x1);
    cam.ty = clamp(Math.round(cy - VIEW.h / s / 2), lim.y0, lim.y1);
    cam.ox = ocx - VIEW.w / s / 2; cam.oy = ocy - VIEW.h / s / 2;
    sfx('dir');
  }
  function updateCamera(dt: number): void {
    if (!infinite()) return;
    if (saver.k > 0 && saver.focus) {
      const s = cellPx();
      cam.tx = saver.focus.c - VIEW.w / s / 2; cam.ty = saver.focus.r - VIEW.h / s / 2;
    } else if (focus.area !== 'pan') frameTarget();
    const a = Math.min(1, dt * 9);
    cam.ox += (cam.tx - cam.ox) * a;
    cam.oy += (cam.ty - cam.oy) * a;
    if (Math.abs(cam.tx - cam.ox) < 0.01) cam.ox = cam.tx;
    if (Math.abs(cam.ty - cam.oy) < 0.01) cam.oy = cam.ty;
  }
  // ---- Ambient screensaver: the rail fades, the camera tours word clusters, any input glides back ----
  const SAVER_IN = 0.6, SAVER_OUT = 0.3, SAVER_GLIDE = 2600, SAVER_DWELL = 8000, WHISPER_MS = 60000;
  const saverAllowed = (): boolean => !!SAVER_MS[settings.screensaver] && phase === 'play' && !overlay && !draft && !disputed;
  const easeInOut = (u: number): number => u < 0.5 ? 4 * u * u * u : 1 - Math.pow(-2 * u + 2, 3) / 2;
  const saverBlend = (): number => easeInOut(saver.k);
  // Returns true when the input woke a running screensaver (remote presses are then swallowed).
  function noteActivity(): boolean {
    lastActivityAt = frameTime;
    if (!saver.on) return false;
    saver.on = false;
    return true;
  }
  const runCenter = (run: BoardRun): CellCoord => ({ r: run.row + (run.horizontal ? 0.5 : run.word.length / 2), c: run.col + (run.horizontal ? run.word.length / 2 : 0.5) });
  function cellsCenter(keys: readonly string[]): CellCoord | null {
    let r = 0, c = 0, n = 0;
    for (const k of keys) { const t = board.get(k); if (t) { r += t.r; c += t.c; n++; } }
    return n ? { r: r / n + 0.5, c: c / n + 0.5 } : null;
  }
  function latestWordCenter(): CellCoord | null {
    let best: Player | null = null;
    for (const p of players) if (p.lastCells && p.lastCells.length && (!best || p.lastAt > best.lastAt)) best = p;
    return best ? cellsCenter(best.lastCells) : null;
  }
  // Word clusters as a nearest-neighbour tour that starts from the most recent play.
  function saverStops(): CellCoord[] {
    const pts = boardRuns().map(runCenter);
    if (!pts.length) { const C = center(); return [{ r: C.r + 0.5, c: C.c + 0.5 }]; }
    const start = latestWordCenter() || pts[0], out: CellCoord[] = [];
    let at0 = start;
    while (pts.length && out.length < 24) {
      let bi = 0, bd = Infinity;
      pts.forEach((q, i) => { const d = (q.r - at0.r) ** 2 + (q.c - at0.c) ** 2; if (d < bd) { bd = d; bi = i; } });
      at0 = pts.splice(bi, 1)[0]; out.push(at0);
    }
    return out;
  }
  const stopZoom = (i: number): number => 1.45 + 0.2 * ((i * 0.618 + 0.3) % 1);
  function startSaver(now: number, instant = false): void {
    if (focus.area === 'pan') { focus.area = 'board'; cam.zoom = 1; }
    if (focus.area === 'rail') focus.area = 'board';
    saver.on = true; saver.stops = saverStops(); saver.idx = 0; saver.seenSeq = playSeq;
    const first = saver.stops[0];
    saver.target = { r: first.r, c: first.c, zoom: stopZoom(0) };
    saver.from = { r: first.r, c: first.c }; saver.focus = { r: first.r, c: first.c };
    saver.fromZoom = saver.zoom = saver.target.zoom;
    saver.stopAt = now - SAVER_GLIDE; saver.whisperAt = now;
    if (instant) saver.k = 1;
  }
  function advanceSaver(now: number): void {
    if (!saver.focus || !saver.from || !saver.target) return;
    if (now - saver.stopAt >= SAVER_GLIDE + SAVER_DWELL) {
      let next: CellCoord | null = null;
      if (playSeq !== saver.seenSeq) { saver.seenSeq = playSeq; next = latestWordCenter(); }
      if (!next) { saver.stops = saverStops(); saver.idx = (saver.idx + 1) % saver.stops.length; next = saver.stops[saver.idx]; }
      saver.from = { r: saver.focus.r, c: saver.focus.c }; saver.fromZoom = saver.zoom;
      saver.target = { r: next.r, c: next.c, zoom: stopZoom(saver.idx + playSeq) };
      saver.stopAt = now;
    }
    const e = easeInOut(clamp((now - saver.stopAt) / SAVER_GLIDE, 0, 1));
    saver.focus = { r: saver.from.r + (saver.target.r - saver.from.r) * e, c: saver.from.c + (saver.target.c - saver.from.c) * e };
    saver.zoom = saver.fromZoom + (saver.target.zoom - saver.fromZoom) * e;
  }
  function tickSaver(now: number, dt: number): void {
    const idle = SAVER_MS[settings.screensaver];
    if (!saver.on && idle && saverAllowed() && now - lastActivityAt >= idle) startSaver(now);
    else if (saver.on && !saverAllowed()) saver.on = false;
    saver.k = saver.on ? Math.min(1, saver.k + dt / SAVER_IN) : Math.max(0, saver.k - dt / SAVER_OUT);
    if (saver.on) advanceSaver(now);
  }
  // World point under the tour focus, with a slow breathing drift while it lingers.
  function saverTransform(g: CanvasRenderingContext2D, e: number, now: number): void {
    const o = cellRect(0, 0), f = saver.focus || { r: center().r + 0.5, c: center().c + 0.5 };
    const fx = o.x + f.c * o.s + Math.sin(now / 5300) * 7, fy = o.y + f.r * o.s + Math.cos(now / 6700) * 5;
    const z = 1 + (saver.zoom * (1 + 0.012 * Math.sin(now / 4100)) - 1) * e;
    const cx = fx + (W / 2 - fx) * e, cy = fy + (H / 2 + 8 - fy) * e;
    g.translate(cx, cy); g.scale(z, z); g.translate(-fx, -fy);
  }
  function drawSaverAmbience(now: number, e: number): void {
    const lx = W / 2 + Math.sin(now / 9000) * 140, ly = H * 0.42 + Math.cos(now / 7300) * 46;
    ctx.globalAlpha = e;
    ctx.globalCompositeOperation = 'lighter';
    paint(ctx, radial(ctx, lx, ly, 560, [[0, 'rgba(255,184,112,.11)'], [0.55, 'rgba(255,160,90,.04)'], [1, 'rgba(255,150,80,0)']]), 0, 0, W, H);
    ctx.globalCompositeOperation = 'source-over';
    paint(ctx, radial(ctx, W / 2, H / 2, 820, [[0, 'rgba(4,2,1,0)'], [0.55, 'rgba(4,2,1,0)'], [1, 'rgba(4,2,1,.62)']]), 0, 0, W, H);
    const t = now - saver.whisperAt, corner = Math.floor(t / WHISPER_MS) % 4, u = t % WHISPER_MS;
    const fade = Math.min(1, u / 1400, (WHISPER_MS - u) / 1400);
    const p = players[cur];
    if (p && saver.on) {
      const spots: readonly (readonly [number, number, CanvasTextAlign])[] = [
        [64, 54, 'left'], [W - 64, 54, 'right'], [W - 64, H - 50, 'right'], [64, H - 50, 'left'],
      ];
      const spot = spots[corner];
      const name = p.name + (/s$/i.test(p.name) ? '\u2019' : '\u2019s') + ' turn';
      const fnt = font('medium', 17), tw = trackedWidth(name, fnt, 0.6), px = spot[2] === 'right' ? spot[0] - tw - 16 : spot[0] - 16;
      ctx.globalAlpha = e * fade;
      fillRR(ctx, px, spot[1] - 16, tw + 32, 32, 16, 'rgba(12,8,5,.42)');
      tracked(ctx, name, spot[0], spot[1] + 0.5, fnt, 'rgba(236,222,196,.5)', 0.6, spot[2]);
    }
    ctx.globalAlpha = 1;
  }

  function cellRect(r: number, c: number): CellRect {
    if (!infinite()) return { x: BOARD_X + c * CELL, y: BOARD_Y + r * CELL, s: CELL };
    const s = cellPx();
    return { x: VIEW.x + (c - cam.ox) * s, y: VIEW.y + (r - cam.oy) * s, s };
  }
  // True when a cell sits fully inside the un-feathered part of the infinite viewport.
  function inClearView(q: CellRect): boolean {
    const f = 1.5 * q.s * 0.6;
    return q.x >= VIEW.x + f && q.y >= VIEW.y + f && q.x + q.s <= VIEW.x + VIEW.w - f && q.y + q.s <= VIEW.y + VIEW.h - f;
  }
  const boardArea = (): Rect => infinite() ? { x: VIEW.x, y: VIEW.y, w: VIEW.w, h: VIEW.h } : { x: BOARD_X, y: BOARD_Y, w: SPAN, h: SPAN };

  // ---- Rendering ----
  // Static layers (tabletop, Classic board, pockets, tiles, QR) are cached canvases.
  // The engine has no shadowBlur/bezier/letterSpacing, so soft shadows are stacked
  // layers, curves are sampled, and tracking is per-glyph.
  const FACE: Record<FontWeight, string> = { light:'AvenirNext-UltraLight', regular:'AvenirNext-Regular', medium:'AvenirNext-Medium', demi:'AvenirNext-DemiBold', bold:'AvenirNext-Bold' };
  const font = (weight: FontWeight, px: number): string => px + 'px ' + FACE[weight] + ', sans-serif';
  const ink = palette.ink, brass = palette.brass;

  function rng(seedVal: number): () => number { let s = seedVal >>> 0 || 1; return () => (s = (s * 1664525 + 1013904223) >>> 0) / 4294967296; }
  function shade(hex: string, amt: number): string {
    const n = parseInt(hex.slice(1), 16), target = amt < 0 ? 0 : 255, p = Math.abs(amt);
    const ch = (s: number): number => Math.round(((n >> s) & 255) + (target - ((n >> s) & 255)) * p);
    return 'rgb(' + ch(16) + ',' + ch(8) + ',' + ch(0) + ')';
  }
  function gradient(g: CanvasRenderingContext2D, x0: number, y0: number, x1: number, y1: number, stops: readonly ColorStop[]): CanvasGradient {
    const gr = g.createLinearGradient(x0, y0, x1, y1);
    for (const [o, c] of stops) gr.addColorStop(o, c);
    return gr;
  }
  function radial(g: CanvasRenderingContext2D, x: number, y: number, r: number, stops: readonly ColorStop[]): CanvasGradient {
    const gr = g.createRadialGradient(x, y, 0, x, y, r);
    for (const [o, c] of stops) gr.addColorStop(o, c);
    return gr;
  }
  function paint(g: CanvasRenderingContext2D, style: string | CanvasGradient, x: number, y: number, w: number, h: number): void { g.fillStyle = style; g.beginPath(); g.rect(x, y, w, h); g.fill(); }
  function rr(g: CanvasRenderingContext2D, x: number, y: number, w: number, h: number, r: number): void { g.beginPath(); g.roundRect(x, y, w, h, Math.max(0, Math.min(r, w / 2, h / 2))); }
  function fillRR(g: CanvasRenderingContext2D, x: number, y: number, w: number, h: number, r: number, fill: string | CanvasGradient): void { rr(g, x, y, w, h, r); g.fillStyle = fill; g.fill(); }
  function strokeRR(g: CanvasRenderingContext2D, x: number, y: number, w: number, h: number, r: number, color: string, lw = 1): void { rr(g, x, y, w, h, r); g.strokeStyle = color; g.lineWidth = lw; g.stroke(); }
  function poly(g: CanvasRenderingContext2D, pts: readonly Point2D[]): void { g.beginPath(); g.moveTo(pts[0][0], pts[0][1]); for (let i = 1; i < pts.length; i++) g.lineTo(pts[i][0], pts[i][1]); g.closePath(); }
  function circle(g: CanvasRenderingContext2D, x: number, y: number, r: number, fill: string): void { g.beginPath(); g.arc(x, y, r, 0, Math.PI * 2); g.fillStyle = fill; g.fill(); }
  function softShadow(g: CanvasRenderingContext2D, x: number, y: number, w: number, h: number, r: number, spread: number, alpha: number, layers = 6): void {
    for (let i = layers; i >= 1; i--) {
      const s = spread * i / layers;
      g.globalAlpha = alpha / layers;
      fillRR(g, x - s, y - s, w + 2 * s, h + 2 * s, r + s, palette.castShadow);
    }
    g.globalAlpha = 1;
  }
  function starPath(g: CanvasRenderingContext2D, cx: number, cy: number, spikes: number, outer: number, inner: number): void {
    g.beginPath();
    for (let i = 0; i < spikes * 2; i++) {
      const a = -Math.PI / 2 + i * Math.PI / spikes, r = i % 2 ? inner : outer;
      if (i) g.lineTo(cx + Math.cos(a) * r, cy + Math.sin(a) * r); else g.moveTo(cx + Math.cos(a) * r, cy + Math.sin(a) * r);
    }
    g.closePath();
  }

  const glyphWidths = new Map<string, MeasuredText>();
  function measured(g: CanvasRenderingContext2D, fnt: string, text: string | number): MeasuredText {
    const key = fnt + '|' + text;
    if (!glyphWidths.has(key)) {
      g.font = fnt;
      const widths = Array.from(String(text)).map(ch => g.measureText(ch).width);
      if (glyphWidths.size > 600) glyphWidths.clear();
      glyphWidths.set(key, { widths, sum: widths.reduce((a, b) => a + b, 0) });
    }
    return glyphWidths.get(key)!;
  }
  function tracked(
    g: CanvasRenderingContext2D,
    text: string | number,
    x: number,
    y: number,
    fnt: string,
    color: string,
    spacing: number,
    align: CanvasTextAlign = 'left',
    span = 0,
  ): number {
    const chars = Array.from(String(text)), m = measured(g, fnt, text);
    if (span && chars.length > 1) spacing = (span - m.sum) / (chars.length - 1);
    const total = m.sum + spacing * (chars.length - 1);
    let cx = align === 'center' ? x - total / 2 : align === 'right' ? x - total : x;
    g.font = fnt; g.fillStyle = color; g.textAlign = 'left'; g.textBaseline = 'middle';
    chars.forEach((ch, i) => { g.fillText(ch, cx, y); cx += m.widths[i] + spacing; });
    return total;
  }
  const trackedWidth = (text: string | number, fnt: string, spacing: number): number => { const m = measured(ctx, fnt, text); return m.sum + spacing * Math.max(0, Array.from(String(text)).length - 1); };
  function textWidth(text: string | number, fnt: string): number { ctx.font = fnt; return ctx.measureText(String(text)).width; }

  function label(text: string | number, x: number, y: number, fnt: string, color: string, align: CanvasTextAlign = 'left'): void {
    ctx.font = fnt;
    ctx.fillStyle = color;
    ctx.textAlign = align;
    ctx.textBaseline = 'middle';
    ctx.fillText(String(text), x, y);
  }
  function fitted(text: string | number, x: number, y: number, fnt: string, color: string, width: number, align: CanvasTextAlign = 'left'): void {
    ctx.save(); ctx.font=fnt; ctx.translate(x,y);
    ctx.scale(Math.min(1,width/Math.max(1,ctx.measureText(String(text)).width)),1);
    label(text,0,0,fnt,color,align); ctx.restore();
  }
  function canvasOf(w: number, h: number): OffscreenCanvasPair {
    const c = document.createElement('canvas'); c.width = w; c.height = h;
    const g = c.getContext('2d')!; g.imageSmoothingEnabled = true;
    return { c, g };
  }

  // ---- Tabletop ----
  function paintTable(g: CanvasRenderingContext2D): void {
    paint(g, gradient(g, 0, 0, 0, H, [[0, palette.tableTop], [1, palette.tableBottom]]), 0, 0, W, H);
    const rand = rng(7);
    for (let band = 0; band < 9; band++) {
      const y = rand() * H, wide = 18 + rand() * 46;
      g.globalAlpha = 0.035 + rand() * 0.04;
      g.fillStyle = rand() > 0.5 ? palette.tableGrain : palette.tableGrainDark;
      g.fillRect(0, y, W, wide);
    }
    for (let y = -6; y < H + 6; y += 2 + rand() * 4.5) {
      const amp = 1 + rand() * 2.6, freq = 0.002 + rand() * 0.004, phaseVal = rand() * 7, drift = (rand() - 0.5) * 8;
      g.globalAlpha = 0.04 + rand() * 0.13;
      g.strokeStyle = rand() > 0.42 ? palette.tableGrain : palette.tableGrainDark;
      g.lineWidth = 0.5 + rand() * 1.6;
      g.beginPath();
      for (let x = -8; x <= W + 8; x += 16) {
        const gy = y + Math.sin(x * freq + phaseVal) * amp + Math.sin(x * freq * 3.1 + phaseVal * 2) * amp * 0.3 + drift * x / W;
        if (x < 0) g.moveTo(x, gy); else g.lineTo(x, gy);
      }
      g.stroke();
    }
    for (let i = 0; i < 14; i++) {
      const x = rand() * W, y = rand() * H, len = 30 + rand() * 90;
      g.globalAlpha = 0.12 + rand() * 0.12;
      g.strokeStyle = palette.tableGrainDark;
      g.lineWidth = 0.6;
      g.beginPath(); g.moveTo(x, y); g.lineTo(x + len, y + (rand() - 0.5) * 2); g.stroke();
    }
    g.globalAlpha = 1;
    paint(g, radial(g, 820, 300, 820, [[0, palette.lamp], [0.5, palette.lampMid], [1, palette.lampEdge]]), 0, 0, W, H);
    paint(g, radial(g, 680, 340, 920, [[0, palette.lampEdge], [0.45, palette.lampEdge], [1, palette.vignette]]), 0, 0, W, H);
  }

  // ---- Recessed parchment pockets (cached per type & size; no gridlines) ----
  const pocketSprites = new Map<string, HTMLCanvasElement>();
  function paintPocket(g: CanvasRenderingContext2D, s: number, type: PocketType): void {
    const k = s / CELL;
    fillRR(g, 2 * k, 2.8 * k, s - 4 * k, s - 4 * k, 4.5 * k, palette.pocketLip);
    fillRR(g, 2 * k, 2 * k, s - 4 * k, s - 4.6 * k, 4.5 * k, palette.pocketShadow);
    fillRR(g, 2.5 * k, 3 * k, s - 5 * k, s - 5.6 * k, 4 * k, gradient(g, 0, 3 * k, 0, s - 3 * k, [[0, palette.pocketDeep], [0.35, palette.pocket], [1, palette.pocket]]));
    if (type === 'STAR') {
      const cx = s / 2, cy = s / 2 + 0.4 * k;
      g.globalAlpha = 0.5; g.fillStyle = palette.starDark; starPath(g, cx + 0.6 * k, cy + 0.9 * k, 5, 13 * k, 5.4 * k); g.fill();
      g.globalAlpha = 1;
      g.fillStyle = gradient(g, 0, cy - 13 * k, 0, cy + 12 * k, [[0, palette.starLight], [0.55, palette.star], [1, palette.starDark]]);
      starPath(g, cx, cy, 5, 13 * k, 5.4 * k); g.fill();
      g.globalAlpha = 0.6; g.fillStyle = palette.starLight; starPath(g, cx, cy - 0.9 * k, 5, 4.8 * k, 2 * k); g.fill();
      g.globalAlpha = 1;
      return;
    }
    if (!type) return;
    const hue = activeTheme.premiums[type];
    fillRR(g, 3.2 * k, 3.6 * k, s - 6.4 * k, s - 7 * k, 4 * k, gradient(g, 0, 3.6 * k, 0, s - 3.4 * k, [[0, shade(hue, 0.08)], [0.55, hue], [1, shade(hue, -0.1)]]));
    g.globalAlpha = 0.45; fillRR(g, 3.2 * k, 3.6 * k, s - 6.4 * k, 1.3 * k, 0.6 * k, shade(hue, -0.4)); g.globalAlpha = 1;
    g.globalAlpha = 0.35; strokeRR(g, 3.7 * k, 4.1 * k, s - 7.4 * k, s - 8 * k, 3.5 * k, 'rgba(255,250,240,.6)', 0.8); g.globalAlpha = 1;
    tracked(g, type, s / 2, s / 2 + 0.6 * k, font('demi', Math.round(12.5 * k * 2) / 2), activeTheme.premiumInk[type], 0.5 * k, 'center');
  }
  function pocketSprite(type: PocketType, s: number): HTMLCanvasElement {
    const key = (type || '_') + '@' + s;
    let sp = pocketSprites.get(key);
    if (!sp) {
      const made = canvasOf(s, s);
      paintPocket(made.g, s, type);
      sp = made.c;
      pocketSprites.set(key, sp);
    }
    return sp;
  }
  function pocketType(r: number, c: number): PocketType {
    const C = center();
    return r === C.r && c === C.c ? 'STAR' : premium(r, c) || '';
  }

  // ---- Heirloom Classic board: thin walnut bezel, brass corner inlays ----
  function paintBoard(g: CanvasRenderingContext2D): void {
    const ox = FRAME_X, oy = FRAME_Y, os = FRAME_SIZE;
    const ix = ox + BEZEL, iy = oy + BEZEL, is = os - 2 * BEZEL;
    softShadow(g, ox - 4, oy + 10, os + 8, os + 4, 14, 30, 0.55, 9);
    softShadow(g, ox, oy + 3, os, os, 6, 6, 0.6, 4);
    const pieces: readonly { pts: readonly Point2D[]; grain: 'h' | 'v'; tone: string; seed: number }[] = [
      { pts: [[ox, oy], [ox + os, oy], [ix + is, iy], [ix, iy]], grain: 'h', tone: palette.walnutLight, seed: 3 },
      { pts: [[ox, oy + os], [ix, iy + is], [ix + is, iy + is], [ox + os, oy + os]], grain: 'h', tone: palette.walnutDark, seed: 5 },
      { pts: [[ox, oy], [ix, iy], [ix, iy + is], [ox, oy + os]], grain: 'v', tone: palette.walnut, seed: 11 },
      { pts: [[ox + os, oy], [ox + os, oy + os], [ix + is, iy + is], [ix + is, iy]], grain: 'v', tone: palette.walnut, seed: 17 },
    ];
    for (const piece of pieces) {
      const horizontal = piece.grain === 'h';
      poly(g, piece.pts);
      g.fillStyle = horizontal
        ? gradient(g, 0, piece.pts[0][1], 0, piece.pts[2][1], [[0, shade(piece.tone, 0.12)], [0.5, piece.tone], [1, shade(piece.tone, -0.25)]])
        : gradient(g, piece.pts[0][0], 0, piece.pts[2][0], 0, [[0, shade(piece.tone, 0.08)], [0.5, piece.tone], [1, shade(piece.tone, -0.22)]]);
      g.fill();
      g.save(); poly(g, piece.pts); g.clip();
      const rand = rng(piece.seed);
      for (let k = 0; k < 2 + BEZEL / 1.4; k++) {
        const off = rand() * BEZEL, amp = 0.4 + rand() * 1.2, phaseVal = rand() * 6;
        g.globalAlpha = 0.18 + rand() * 0.3;
        g.strokeStyle = rand() > 0.35 ? palette.walnutGrain : palette.walnutSheen;
        g.lineWidth = 0.5 + rand() * 1.1;
        g.beginPath();
        for (let t = 0; t <= os; t += 12) {
          const wob = Math.sin(t * 0.021 + phaseVal) * amp + Math.sin(t * 0.07 + phaseVal) * amp * 0.35;
          const a: Point2D = horizontal ? [ox + t, (piece.pts[0][1] === oy ? oy : oy + os - BEZEL) + off + wob]
                               : [(piece.pts[0][0] === ox && piece.pts[1][0] === ix ? ox : ox + os - BEZEL) + off + wob, oy + t];
          if (t) g.lineTo(a[0], a[1]); else g.moveTo(a[0], a[1]);
        }
        g.stroke();
      }
      g.globalAlpha = 1;
      g.restore();
    }
    g.lineWidth = 1;
    for (const [sx, sy] of [[0, 0], [1, 0], [0, 1], [1, 1]]) {
      const ax = ox + sx * os, ay = oy + sy * os, bx = ix + sx * is, by = iy + sy * is;
      g.strokeStyle = palette.mitre; g.beginPath(); g.moveTo(ax, ay); g.lineTo(bx, by); g.stroke();
    }
    g.strokeStyle = palette.frameHighlight; g.lineWidth = 1;
    g.beginPath(); g.moveTo(ox + 1, oy + os - 1); g.lineTo(ox + 1, oy + 1); g.lineTo(ox + os - 1, oy + 1); g.stroke();
    strokeRR(g, ox + 0.5, oy + 0.5, os - 1, os - 1, 3, palette.mitre, 1);
    // Brass corner inlays.
    const inlayStrokes: readonly (readonly [string, number, number])[] = [
      [palette.walnutGrain, 1, 2.6], [palette.brassDark, 0.4, 2.4], [palette.brass, 0, 1.6],
    ];
    for (const [sx, sy] of [[0, 0], [1, 0], [0, 1], [1, 1]]) {
      const cx = sx ? ox + os - 6 : ox + 6, cy = sy ? oy + os - 6 : oy + 6, dx = sx ? -1 : 1, dy = sy ? -1 : 1, arm = 30;
      for (const [color, off, lw] of inlayStrokes) {
        g.strokeStyle = color; g.lineWidth = lw; g.lineCap = 'round';
        g.beginPath(); g.moveTo(cx + dx * arm + off, cy + off); g.lineTo(cx + off, cy + off); g.lineTo(cx + off, cy + dy * arm + off); g.stroke();
      }
      g.lineCap = 'butt';
    }
    // Recessed bed.
    g.fillStyle = palette.mitre; g.fillRect(ix - 0.5, iy - 0.5, is + 1, is + 1);
    paint(g, radial(g, BOARD_X + SPAN / 2, BOARD_Y + SPAN * 0.42, SPAN * 0.8, [[0, palette.bedLight], [0.6, palette.bed], [1, palette.bedEdge]]), ix + 1, iy + 1, is - 2, is - 2);
    paint(g, gradient(g, 0, iy + 1, 0, iy + 7, [[0, palette.pocketShadow], [1, palette.clear]]), ix + 1, iy + 1, is - 2, 6);
    paint(g, gradient(g, ix + 1, 0, ix + 6, 0, [[0, palette.pocketShadow], [1, palette.clear]]), ix + 1, iy + 1, 5, is - 2);
    for (let r = 0; r < N; r++) for (let c = 0; c < N; c++) g.drawImage(pocketSprite(pocketType(r, c), CELL), BOARD_X + c * CELL, BOARD_Y + r * CELL);
  }

  const backdrop = canvasOf(W, H);
  let tableLayer: OffscreenCanvasPair | null = null; // bare tabletop under the zoomed screensaver board (painted on first use)
  function paintBackdrop(): void {
    const g = backdrop.g;
    g.clearRect(0, 0, W, H);
    paintTable(g);
    if (!infinite()) paintBoard(g);
    layerKey = '';
  }
  let railLayer: OffscreenCanvasPair | null = null;

  // ---- Machined maple tiles (cached sprites, painted on a 42px master) ----
  const TILE_BASE = 42, PAD = 5;
  const tileSprites = new Map<string, HTMLCanvasElement>();
  function paintTile(g: CanvasRenderingContext2D, t: TileGlyph | null): void {
    const rand = rng(t ? t.l.charCodeAt(0) * 31 + (t.blank ? 7 : 0) : 99);
    g.globalAlpha = 0.18; fillRR(g, 2.5, 5, 39, 38, 6, palette.tileShadow);
    g.globalAlpha = 0.3; fillRR(g, 1.6, 3.6, 39.5, 38, 5.5, palette.tileShadow);
    g.globalAlpha = 1;
    fillRR(g, 1, 2.6, 40, 38.4, 5, palette.tileSide);
    fillRR(g, 1, 1.4, 40, 37.6, 5, gradient(g, 0, 30, 0, 39, [[0, palette.tileLip], [1, palette.tileSide]]));
    fillRR(g, 1, 1, 40, 35.8, 4.6, gradient(g, 0, 1, 0, 37, [[0, palette.mapleLight], [1, palette.mapleDark]]));
    g.save(); rr(g, 1.5, 1.5, 39, 34.8, 4.2); g.clip();
    g.strokeStyle = palette.tileGrain; g.lineWidth = 0.6;
    for (let i = 0; i < 7; i++) {
      const gy = 2 + i * 5.5 + rand() * 4, amp = 0.8 + rand() * 1.4, freq = 0.08 + rand() * 0.12, phaseVal = rand() * 6;
      g.globalAlpha = 0.06 + rand() * 0.08;
      g.beginPath();
      for (let x = 0; x <= 42; x += 3) { const y = gy + Math.sin(x * freq + phaseVal) * amp; if (x) g.lineTo(x, y); else g.moveTo(x, y); }
      g.stroke();
    }
    g.globalAlpha = 0.32; paint(g, radial(g, 12, 6, 34, [[0, palette.tileHi], [1, palette.clear]]), 0, 0, 42, 38);
    g.globalAlpha = 1;
    g.restore();
    g.globalAlpha = 0.85; fillRR(g, 4, 1.7, 34, 1, 0.5, palette.tileHi); g.globalAlpha = 1;
    strokeRR(g, 1.5, 1.5, 39, 34.8, 4.2, palette.tileEdge, 0.7);
    if (!t) return;
    tracked(g, t.l, t.blank ? 21 : 19.6, 18.8, font('demi', 25), t.blank ? palette.blank : palette.glyph, 0, 'center');
    if (!t.blank) tracked(g, t.v, 37, 29.6, font('demi', 9), palette.glyph, 0, 'right');
  }
  function sprite(t: TileGlyph | null, size: number): HTMLCanvasElement {
    const key = (t ? t.l + t.v + (t.blank ? '*' : '') : '_') + '@' + Math.round(size * 2) / 2;
    let card = tileSprites.get(key);
    if (!card) {
      const k = size / TILE_BASE;
      const side = Math.ceil((TILE_BASE + 2 * PAD) * k);
      const made = canvasOf(side, side);
      made.g.scale(k, k); made.g.translate(PAD, PAD);
      paintTile(made.g, t);
      if (tileSprites.size > 200) tileSprites.clear();
      tileSprites.set(key, made.c);
      card = made.c;
    }
    return card;
  }
  function tileOn(g: CanvasRenderingContext2D, x: number, y: number, size: number, t: TileGlyph | null): void {
    const k = size / TILE_BASE;
    g.drawImage(sprite(t, size), x - PAD * k, y - PAD * k);
  }
  function tile(x: number, y: number, size: number, t: TileGlyph | null, edge: string | null, scale = 1): void {
    const lifted = edge === palette.tentative, k = size / TILE_BASE, card = sprite(t, size);
    if (scale === 1 && !lifted) { ctx.drawImage(card, Math.round(x - PAD * k), Math.round(y - PAD * k)); return; }
    ctx.save();
    ctx.translate(x + size / 2, y + size / 2); ctx.scale(scale, scale); ctx.translate(-size / 2, -size / 2);
    if (lifted) {
      for (let i = 3; i >= 1; i--) { ctx.globalAlpha = 0.2; fillRR(ctx, -i * 2, -i * 2, size + i * 4, size + i * 4, 6 + i * 2, palette.halo); }
      ctx.globalAlpha = 1;
    }
    ctx.drawImage(card, -PAD * k, -PAD * k - (lifted ? 2 : 0));
    if (lifted) strokeRR(ctx, 0.5, -1.5, size - 1, size * 0.87, 5 * k, palette.tentative, 1.6);
    ctx.restore();
  }

  // Each seat's most recent word carries a quiet accent underline on the board.
  let ownerCache: { v: string; map: Map<string, Player> } = { v: '', map: new Map() };
  function owners(): Map<string, Player> {
    const v = boardVersion + ':' + playSeq;
    if (ownerCache.v !== v) {
      const map = new Map<string, Player>();
      players.slice().sort((a, b) => a.lastAt - b.lastAt).forEach(p => { for (const k of p.lastCells || []) if (board.has(k)) map.set(k, p); });
      ownerCache = { v, map };
    }
    return ownerCache.map;
  }
  function decorateTile(g: CanvasRenderingContext2D, x: number, y: number, s: number, k: string): void {
    const p = owners().get(k);
    if (p) {
      g.globalAlpha = 0.9;
      fillRR(g, x + s * 0.22, y + s * 0.77, s * 0.56, Math.max(2, s * 0.055), 1.2, AVATARS[p.hue].tint);
      g.globalAlpha = 1;
    }
    if ((spotlight || recentCells).has(k)) {
      strokeRR(g, x + 0.5, y + 0.5, s - 1, s * 0.92, 6, palette.recentGlow, 3);
      g.globalAlpha = 0.75; strokeRR(g, x + 1.5, y + 1.5, s - 3, s * 0.92 - 2, 5, palette.gold, 1.1); g.globalAlpha = 1;
    }
  }

  // ---- Infinite grid layer: parchment floating on walnut, feathered over ~1.5 cells ----
  const gridLayer = canvasOf(VIEW.w, VIEW.h);
  let layerKey = '';
  function paintGridLayer(): void {
    const g = gridLayer.g, s = cellPx();
    g.globalCompositeOperation = 'source-over';
    g.clearRect(0, 0, VIEW.w, VIEW.h);
    paint(g, radial(g, VIEW.w / 2, VIEW.h * 0.45, VIEW.w * 0.75, [[0, palette.bedLight], [0.65, palette.bed], [1, palette.bedEdge]]), 0, 0, VIEW.w, VIEW.h);
    const c0 = Math.floor(cam.ox), c1 = Math.ceil(cam.ox + VIEW.w / s), r0 = Math.floor(cam.oy), r1 = Math.ceil(cam.oy + VIEW.h / s);
    for (let r = r0; r <= r1; r++) for (let c = c0; c <= c1; c++) {
      g.drawImage(pocketSprite(pocketType(r, c), s), (c - cam.ox) * s, (r - cam.oy) * s);
    }
    for (const t of board.values()) {
      if (t.r < r0 - 1 || t.r > r1 || t.c < c0 - 1 || t.c > c1) continue;
      const x = (t.c - cam.ox) * s, y = (t.r - cam.oy) * s;
      tileOn(g, x, y, s, t);
      decorateTile(g, x, y, s, idx(t.r, t.c));
    }
    const f = Math.round(1.5 * s);
    g.globalCompositeOperation = 'destination-out';
    const fade: readonly ColorStop[] = [[0, 'rgba(0,0,0,1)'], [0.2, 'rgba(0,0,0,.9)'], [0.45, 'rgba(0,0,0,.58)'], [0.7, 'rgba(0,0,0,.24)'], [1, 'rgba(0,0,0,0)']];
    paint(g, gradient(g, 0, 0, f, 0, fade), 0, 0, f, VIEW.h);
    paint(g, gradient(g, VIEW.w, 0, VIEW.w - f, 0, fade), VIEW.w - f, 0, f, VIEW.h);
    paint(g, gradient(g, 0, 0, 0, f, fade), 0, 0, VIEW.w, f);
    paint(g, gradient(g, 0, VIEW.h, 0, VIEW.h - f, fade), 0, VIEW.h - f, VIEW.w, f);
    g.globalCompositeOperation = 'source-over';
  }
  function drawInfiniteGrid(): void {
    const key = cam.ox.toFixed(3) + ',' + cam.oy.toFixed(3) + ',' + cellPx() + ',' + boardVersion + ',' + playSeq + ',' +
      (spotlight ? spotlight.size : 0) + ',' + recentCells.size;
    if (key !== layerKey) { paintGridLayer(); layerKey = key; }
    ctx.drawImage(gridLayer.c, VIEW.x, VIEW.y);
  }

  // ---- Live board layer (both modes) ----
  function drawLive(now: number): void {
    const playing = phase === 'play';
    const inf = infinite();
    if (inf) { ctx.save(); ctx.beginPath(); ctx.rect(VIEW.x, VIEW.y, VIEW.w, VIEW.h); ctx.clip(); }
    const showCursor = playing && focus.area !== 'pan' && saver.k === 0;
    if (showCursor && focus.area === 'board') {
      const pset = new Set(pending.map(t => idx(t.r, t.c))), b = cursorBounds();
      const dr = dir ? 1 : 0, dc = dir ? 0 : 1;
      for (let i = 1, r = cursor.r + dr, c = cursor.c + dc; i <= (inf ? 7 : N) && r <= b.r1 && c <= b.c1 && inside(r, c); i++, r += dr, c += dc) {
        if (at(r, c) || pset.has(idx(r, c))) continue;
        const q = cellRect(r, c);
        if (inf && !inClearView(q)) break;
        fillRR(ctx, q.x + 3, q.y + 3, q.s - 6, q.s - 6, 4, palette.trail);
      }
    }
    if (!inf) for (const t of board.values()) {
      const q = cellRect(t.r, t.c);
      tile(q.x, q.y, CELL, t, null);
      decorateTile(ctx, q.x, q.y, CELL, idx(t.r, t.c));
    }
    for (const t of pending) {
      const age = clamp((now-t.placedAt)/120, 0, 1), q = cellRect(t.r, t.c);
      const shake = now-shakeAt<240 ? 3*Math.sin((now-shakeAt)/18)*(1-(now-shakeAt)/240) : 0;
      tile(q.x + shake, q.y, q.s, t, palette.tentative, 1-0.16*(1-age)+0.11*Math.sin(age*Math.PI));
    }
    if (showCursor) {
      const q = cellRect(cursor.r, cursor.c), cx = q.x, cy = q.y, s = q.s;
      ctx.globalAlpha = focus.area === 'board' ? 0.7 + 0.3 * Math.sin(now / 380) : 0.25;
      strokeRR(ctx, cx - 1, cy - 1, s + 2, s + 2, 8, palette.cursorGlow, 6);
      ctx.globalAlpha = focus.area === 'board' ? 1 : 0.4;
      strokeRR(ctx, cx + 1.5, cy + 1.5, s - 3, s - 3, 6, palette.cursor, 2.4);
      strokeRR(ctx, cx + 4, cy + 4, s - 8, s - 8, 4, palette.cursorInner, 0.8);
      ctx.fillStyle = palette.cursor;
      const ax = dir ? cx + s / 2 : cx + s - 8, ay = dir ? cy + s - 8 : cy + s / 2;
      poly(ctx, dir ? [[ax - 4, ay - 2.5], [ax + 4, ay - 2.5], [ax, ay + 2.5]] : [[ax - 2.5, ay - 4], [ax - 2.5, ay + 4], [ax + 2.5, ay]]);
      ctx.fill();
      ctx.globalAlpha = 1;
    }
    if (inf) ctx.restore();
  }

  // ---- Quiet infinite edge cues + minimap ----
  const EDGE_SIDES: readonly EdgeSide[] = ['up', 'down', 'left', 'right'];
  function edgeCounts(): Record<EdgeSide, number> {
    const s = cellPx(), f = 1.5 * s * 0.75, out: Record<EdgeSide, number> = { up: 0, down: 0, left: 0, right: 0 };
    for (const run of boardRuns()) {
      const hit: Record<EdgeSide, boolean> = { up: false, down: false, left: false, right: false };
      for (let i = 0; i < run.word.length; i++) {
        const r = run.horizontal ? run.row : run.row + i, c = run.horizontal ? run.col + i : run.col;
        const q = cellRect(r, c), mx = q.x + s / 2, my = q.y + s / 2;
        if (my < VIEW.y + f) hit.up = true;
        if (my > VIEW.y + VIEW.h - f) hit.down = true;
        if (mx < VIEW.x + f) hit.left = true;
        if (mx > VIEW.x + VIEW.w - f) hit.right = true;
      }
      for (const k of EDGE_SIDES) if (hit[k]) out[k]++;
    }
    return out;
  }
  function chevron(x: number, y: number, side: EdgeSide, n: number, align: CanvasTextAlign): void {
    const fnt = font('demi', 15), num = String(n), tw = textWidth(num, fnt), tri = 9, gap = 6;
    const total = tri + gap + tw;
    const left = align === 'right' ? x - total : align === 'left' ? x : x - total / 2;
    const layers: readonly (readonly [string, number])[] = [[palette.chevronShadow, 1.2], [palette.chevron, 0]];
    for (const [color, d] of layers) {
      const tx = left + tri / 2 + d, ty = y + d;
      ctx.fillStyle = color;
      if (side === 'up') poly(ctx, [[tx - 5, ty + 3.5], [tx + 5, ty + 3.5], [tx, ty - 4.5]]);
      else if (side === 'down') poly(ctx, [[tx - 5, ty - 3.5], [tx + 5, ty - 3.5], [tx, ty + 4.5]]);
      else if (side === 'left') poly(ctx, [[tx + 3.5, ty - 5], [tx + 3.5, ty + 5], [tx - 4.5, ty]]);
      else poly(ctx, [[tx - 3.5, ty - 5], [tx - 3.5, ty + 5], [tx + 4.5, ty]]);
      ctx.fill();
      label(num, left + tri + gap + d, ty + 0.5, fnt, color);
    }
  }
  function drawEdgeCues(): void {
    const n = edgeCounts(), cx = VIEW.x + VIEW.w / 2, cy = VIEW.y + VIEW.h / 2;
    if (n.up) chevron(cx, VIEW.y + 12, 'up', n.up, 'center');
    if (n.down) chevron(cx, VIEW.y + VIEW.h - 12, 'down', n.down, 'center');
    if (n.left) chevron(VIEW.x + 8, cy, 'left', n.left, 'left');
    if (n.right) chevron(VIEW.x + VIEW.w - 8, cy, 'right', n.right, 'right');
  }
  function drawMinimap(): void {
    const w = 112, h = 72, x = VIEW.x + VIEW.w - w - 6, y = VIEW.y + VIEW.h - h - 6, s = cellPx();
    const vc0 = cam.ox, vr0 = cam.oy, vc1 = cam.ox + VIEW.w / s, vr1 = cam.oy + VIEW.h / s;
    const box = tilesBox() || { r0: 0, r1: 0, c0: 0, c1: 0 };
    const c0 = Math.min(box.c0, vc0) - 1, c1 = Math.max(box.c1 + 1, vc1) + 1, r0 = Math.min(box.r0, vr0) - 1, r1 = Math.max(box.r1 + 1, vr1) + 1;
    const k = Math.min((w - 16) / (c1 - c0), (h - 14) / (r1 - r0));
    const mx = x + (w - (c1 - c0) * k) / 2, my = y + (h - (r1 - r0) * k) / 2;
    softShadow(ctx, x, y + 3, w, h, 10, 6, 0.35, 3);
    fillRR(ctx, x, y, w, h, 10, palette.mini);
    fillRR(ctx, x + 1, y + 1, w - 2, h * 0.45, 9, gradient(ctx, 0, y, 0, y + h * 0.45, [[0, palette.plaqueSheen], [1, palette.clear]]));
    strokeRR(ctx, x + 0.5, y + 0.5, w - 1, h - 1, 10, palette.miniEdge, 1);
    const dot = Math.max(1.6, Math.min(3, k * 0.75));
    for (const t of board.values()) circle(ctx, mx + (t.c - c0 + 0.5) * k, my + (t.r - r0 + 0.5) * k, dot, palette.miniDot);
    strokeRR(ctx, mx + (vc0 - c0) * k + 0.5, my + (vr0 - r0) * k + 0.5, (vc1 - vc0) * k, (vr1 - vr0) * k, 2, brass, 1.1);
  }

  // ---- On-board floating score callout ----
  // The live draft callout appears after every place / move / undo, holds, then fades so it never hides the squares.
  function activeCallout(now: number): ActiveCallout | null {
    if (pending.length && phase === 'play' && !botControlled(players[cur])) {
      const sig = pending.map(t => t.r + ',' + t.c + t.l).join('|');
      if (sig !== draftSig) { draftSig = sig; draftCalloutAt = now; }
      const ms = now - draftCalloutAt;
      if (ms >= DRAFT_SOLID_MS + DRAFT_FADE_MS) return null;
      const ev = evaluate(pending, dir, true, settings.rules === 'Casual');
      const cells: readonly CellCoord[] = ev.valid && ev.words[0].cells ? ev.words[0].cells : pending;
      return { cells, segs: describe(ev, pending.length), alpha: clamp(Math.min(ms / 140, (DRAFT_SOLID_MS + DRAFT_FADE_MS - ms) / DRAFT_FADE_MS), 0, 1), live: true };
    }
    draftSig = '';
    if (!callout) return null;
    const ms = now - callout.at;
    if (ms >= CALLOUT_MS) { callout = null; return null; }
    return { cells: callout.cells, segs: callout.segs, alpha: Math.min(1, ms / 160, (CALLOUT_MS - ms) / 400) };
  }
  function drawCallout(now: number): void {
    const co = activeCallout(now);
    if (!co || !co.cells.length) return;
    const area = boardArea();
    let x0 = Infinity, y0 = Infinity, x1 = -Infinity, y1 = -Infinity;
    for (const t of co.cells) { const q = cellRect(t.r, t.c); x0 = Math.min(x0, q.x); y0 = Math.min(y0, q.y); x1 = Math.max(x1, q.x + q.s); y1 = Math.max(y1, q.y + q.s); }
    const fonts = co.segs.map(sg => font(sg.bold ? 'bold' : 'demi', sg.bold ? 15 : sg.tag ? 10 : 13));
    const GAP = 9;
    const widths = co.segs.map((sg, i) => (sg.tag ? trackedWidth(sg.t, fonts[i], 1.2) + 12 : textWidth(sg.t, fonts[i])) + (i ? GAP : 0));
    const w = Math.min(380, widths.reduce((a, b) => a + b, 0) + 28), h = 30;
    const horizontal = co.cells.every(t => t.r === co.cells[0].r);
    const s = cellRect(0, 0).s;
    const cursorAfter = co.live && (horizontal ? cursor.r === co.cells[0].r && Math.abs(cellRect(cursor.r, cursor.c).x - x1) < 2
      : cursor.c === co.cells[0].c && Math.abs(cellRect(cursor.r, cursor.c).y - y1) < 2);
    let x: number, y: number, pointer: 'left' | 'down' | 'up';
    if (horizontal) {
      x = x1 + 8 + (cursorAfter ? s : 0); y = (y0 + y1) / 2 - h / 2 - 2; pointer = 'left';
      if (x + w > area.x + area.w - 6) { x = clamp(x0, area.x + 6, area.x + area.w - w - 6); y = y0 - h - 8; pointer = 'down'; }
      if (y < area.y + 4) { y = y1 + 6; pointer = 'up'; }
    } else {
      x = (x0 + x1) / 2 - w / 2; y = y1 + 6 + (cursorAfter ? s : 0); pointer = 'up';
      if (y + h > area.y + area.h - 4) { x = x1 + 8; y = clamp((y0 + y1) / 2 - h / 2, area.y + 4, area.y + area.h - h - 4); pointer = 'left'; }
    }
    x = clamp(x, area.x + 4, area.x + area.w - w - 4); y = clamp(y, area.y + 4, area.y + area.h - h - 4);
    ctx.globalAlpha = co.alpha;
    softShadow(ctx, x, y + 3, w, h, 9, 6, 0.4, 3);
    fillRR(ctx, x, y, w, h, 8, palette.callout);
    ctx.fillStyle = palette.callout;
    if (pointer === 'left') poly(ctx, [[x + 0.5, y + h / 2 - 5], [x + 0.5, y + h / 2 + 5], [x - 5, y + h / 2]]);
    else if (pointer === 'down') poly(ctx, [[x + 18, y + h - 0.5], [x + 28, y + h - 0.5], [x + 23, y + h + 5]]);
    else poly(ctx, [[x + w / 2 - 5, y + 0.5], [x + w / 2 + 5, y + 0.5], [x + w / 2, y - 5]]);
    ctx.fill();
    strokeRR(ctx, x + 0.5, y + 0.5, w - 1, h - 1, 8, co.live ? palette.brass : palette.calloutEdge, 1);
    let tx = x + 14;
    const scale = Math.min(1, (w - 28) / Math.max(1, widths.reduce((a, b) => a + b, 0)));
    co.segs.forEach((sg, i) => {
      ctx.save(); ctx.translate(tx + (i ? GAP * scale : 0), y + h / 2 + 0.5); ctx.scale(scale, 1);
      if (sg.tag) {
        const tw = widths[i] - (i ? GAP : 0);
        strokeRR(ctx, 0.5, -8.5, tw - 1, 17, 4, sg.c === palette.gold ? palette.calloutEdge : palette.keycap, 1);
        tracked(ctx, sg.t, 6, 0.5, fonts[i], sg.c, 1.2);
      } else label(sg.t, 0, 0, fonts[i], sg.c);
      ctx.restore(); tx += widths[i] * scale;
    });
    ctx.globalAlpha = 1;
  }

  // ---- Studio rail ----
  function railCard(x: number, y: number, w: number, h: number, r: number, active: boolean, focused: boolean, open = false): number {
    if (focused) {
      softShadow(ctx, x, y + 7, w, h, r, 12, 0.6, 5);
      y -= 2;
    } else if (active) softShadow(ctx, x, y + 6, w, h, r, 14, 0.5, 6);
    else softShadow(ctx, x, y + 4, w, h, r, 7, open ? 0.18 : 0.34, 4);
    fillRR(ctx, x, y, w, h, r, active ? palette.plaqueActive : open ? palette.plaqueOpen : palette.plaque);
    fillRR(ctx, x + 1, y + 1, w - 2, Math.min(h * 0.5, 40), r - 1, gradient(ctx, 0, y, 0, y + Math.min(h * 0.5, 40), [[0, palette.plaqueSheen], [1, palette.clear]]));
    if (active) { ctx.fillStyle = palette.plaqueLip; ctx.fillRect(x + r, y + 1, w - 2 * r, 1); }
    strokeRR(ctx, x + 0.5, y + 0.5, w - 1, h - 1, r, active ? palette.plaqueEdgeActive : palette.plaqueEdge, 1);
    if (focused) {
      strokeRR(ctx, x - 3.5, y - 3.5, w + 7, h + 7, r + 3.5, palette.focusRing, 2.2);
      ctx.globalAlpha = 0.25; strokeRR(ctx, x - 6.5, y - 6.5, w + 13, h + 13, r + 6.5, palette.focusRing, 2); ctx.globalAlpha = 1;
    }
    return y;
  }
  function statusStrip(): void {
    const x = RAIL.x, y = RAIL.top, w = RAIL.w, h = STATUS_H;
    railCard(x, y, w, h, 12, false, false);
    const mi = modeInfo(), panning = focus.area === 'pan';
    const right = panning ? 'ZOOM ' + cam.zoom.toFixed(2).replace(/0$/, '') + '×'
      : mi.infinite ? (mi.goal ? 'GOAL ' + mi.goal : 'ENDLESS') : bag.length + (bag.length === 1 ? ' TILE' : ' TILES');
    tracked(ctx, mi.label, x + 24, y + h / 2 + 1, font('demi', 15), palette.title, 2.6);
    tracked(ctx, right, x + w - 24, y + h / 2 + 1, font('demi', 14), panning ? palette.title2 : palette.caption, 1.8, 'right');
  }
  function tagPill(text: string, x: number, y: number, away: boolean): number {
    const fnt = font('demi', 10), tw = trackedWidth(text, fnt, 1.4), w = tw + 12;
    fillRR(ctx, x, y - 9, w, 18, 4, away ? palette.tagAway : palette.tagBot);
    tracked(ctx, text, x + 6, y + 0.5, fnt, away ? palette.tagAwayInk : palette.tagBotInk, 1.4);
    return w;
  }
  function keycap(text: string, x: number, y: number, color: string, align: CanvasTextAlign = 'left'): number {
    const fnt = font('demi', 10), tw = trackedWidth(text, fnt, 1.2), w = tw + 12;
    const left = align === 'right' ? x - w : align === 'center' ? x - w / 2 : x;
    strokeRR(ctx, left + 0.5, y - 8.5, w - 1, 17, 4, color, 1);
    tracked(ctx, text, left + 6, y + 0.5, fnt, color, 1.2);
    return w;
  }
  function avatar(cx: number, cy: number, r: number, p: Player | undefined | null, hue: number): void {
    const a = AVATARS[hue % AVATARS.length];
    if (!p) {
      ctx.strokeStyle = 'rgba(240,226,198,.32)'; ctx.lineWidth = 1.5;
      for (let i = 0; i < 16; i += 2) { ctx.beginPath(); ctx.arc(cx, cy, r - 1, i * Math.PI / 8, (i + 1) * Math.PI / 8); ctx.stroke(); }
      ctx.fillStyle = 'rgba(240,226,198,.45)'; ctx.fillRect(cx - 7, cy - 1, 14, 2); ctx.fillRect(cx - 1, cy - 7, 2, 14);
      return;
    }
    ctx.globalAlpha = p.away ? 0.5 : 1;
    circle(ctx, cx, cy + 1.5, r + 1, 'rgba(0,0,0,.35)');
    circle(ctx, cx, cy, r, a.dark);
    ctx.beginPath(); ctx.arc(cx, cy, r - 1.6, 0, Math.PI * 2);
    ctx.fillStyle = gradient(ctx, 0, cy - r, 0, cy + r, [[0, a.light], [0.55, a.base], [1, shade(a.base, -0.18)]]); ctx.fill();
    ctx.strokeStyle = 'rgba(255,248,232,.28)'; ctx.lineWidth = 1; ctx.beginPath(); ctx.arc(cx, cy, r - 2.4, 0, Math.PI * 2); ctx.stroke();
    const ivory = '#fbf3e3';
    if (p.isBot) {
      const hw = r * 0.62, hh = r * 0.46;
      ctx.strokeStyle = ivory; ctx.lineWidth = 1.6;
      ctx.beginPath(); ctx.moveTo(cx, cy - hh - 1); ctx.lineTo(cx, cy - hh - r * 0.26); ctx.stroke();
      circle(ctx, cx, cy - hh - r * 0.3, 2, ivory);
      fillRR(ctx, cx - hw, cy - hh + 1, hw * 2, hh * 1.8, 4, ivory);
      circle(ctx, cx - hw * 0.42, cy - hh * 0.05 + 1, r * 0.11, a.dark);
      circle(ctx, cx + hw * 0.42, cy - hh * 0.05 + 1, r * 0.11, a.dark);
      fillRR(ctx, cx - hw * 0.4, cy + hh * 0.48, hw * 0.8, 1.8, 0.9, a.dark);
    } else if (p.avatarImage && p.avatarImage._id) {
      const ir = r - 1.8;
      ctx.save();
      ctx.beginPath(); ctx.arc(cx, cy, ir, 0, Math.PI * 2); ctx.clip();
      ctx.drawImage(p.avatarImage, cx - ir, cy - ir, ir * 2, ir * 2);
      ctx.restore();
      ctx.strokeStyle = 'rgba(255,248,232,.35)'; ctx.lineWidth = 1.2;
      ctx.beginPath(); ctx.arc(cx, cy, ir, 0, Math.PI * 2); ctx.stroke();
    } else if (p.emoji) {
      label(p.emoji, cx, cy + 1, font('demi', Math.round(r * 1.05)), ivory, 'center');
    } else {
      label((p.name.trim()[0] || '?').toUpperCase(), cx, cy + 1, font('demi', Math.round(r * 0.95)), ivory, 'center');
    }
    ctx.globalAlpha = 1;
    if (p.away) {
      const bx = cx + r * 0.72, by = cy + r * 0.66, br = r * 0.42;
      circle(ctx, bx, by, br + 1.5, '#1d140e');
      circle(ctx, bx, by, br, '#3b2c20');
      circle(ctx, bx - br * 0.12, by, br * 0.62, '#efe0bf');
      circle(ctx, bx + br * 0.18, by - br * 0.2, br * 0.56, '#3b2c20');
    }
  }
  function wordPill(text: string, xRight: number, cy: number, kind: PillKind, h = 30): void {
    const fnt = font('demi', h >= 30 ? 14 : 13), tw = trackedWidth(text, fnt, 0.6), w = Math.min(176, tw + 26), x = xRight - w;
    if (kind === 'live') {
      fillRR(ctx, x, cy - h / 2, w, h, h / 2, gradient(ctx, 0, cy - h / 2, 0, cy + h / 2, [[0, palette.goldA], [0.5, palette.goldC], [1, palette.goldB]]));
      ctx.globalAlpha = 0.6; fillRR(ctx, x + h / 2, cy - h / 2 + 1.5, w - h, 1, 0.5, palette.goldHi); ctx.globalAlpha = 1;
    } else {
      fillRR(ctx, x, cy - h / 2, w, h, h / 2, palette.pillDark);
      strokeRR(ctx, x + 0.5, cy - h / 2 + 0.5, w - 1, h - 1, h / 2, palette.pillDarkEdge, 1);
    }
    const color = kind === 'live' ? palette.pillActiveInk : kind === 'bad' ? palette.invalid : palette.pillDarkInk;
    ctx.save(); ctx.translate(x + w / 2, cy + 0.5); ctx.scale(Math.min(1, (w - 22) / Math.max(1, tw)), 1);
    tracked(ctx, text, 0, 0, fnt, color, 0.6, 'center'); ctx.restore();
  }
  // Thin recessed progress track (goal or turn clock): dark groove, faint lower lip, champagne fill.
  function recessedTrack(x: number, y: number, w: number, frac: number, alpha: number, bright: boolean): void {
    fillRR(ctx, x, y, w, 2, 1, palette.trackRecess);
    ctx.fillStyle = palette.trackLip; ctx.fillRect(x + 1, y + 2, w - 2, 1);
    if (frac <= 0) return;
    ctx.globalAlpha = alpha;
    fillRR(ctx, x, y, Math.max(2, w * clamp(frac, 0, 1)), 2, 1, bright
      ? gradient(ctx, x, 0, x + w, 0, [[0, palette.champagneDark], [1, palette.champagne]]) : palette.caption);
    ctx.globalAlpha = 1;
  }
  function seatSubline(p: Player): string {
    if (disputed && disputed.player === p) return 'Awaiting challenge';
    if (botControlled(p)) return p.away ? 'Bot is playing for you' : 'Thinking…';
    return pending.length ? 'Placing…' : 'Your turn';
  }
  function plaque(i: number): void {
    const p = players[i], R = plaqueRect(i);
    const active = !!p && i === cur && phase === 'play';
    const grow = clamp((R.h - PLAQUE_H) / (PLAQUE_ACTIVE_H - PLAQUE_H), 0, 1);
    const focused = focus.area === 'rail' && focus.rail === i;
    const y = railCard(R.x, R.y, R.w, R.h, 12, active, focused, !p), x = R.x, w = R.w, h = R.h;
    const goal = modeInfo().goal, clock = active && seconds() > 0;
    const bars = (goal ? 1 : 0) + (clock ? 1 : 0);
    const cy = y + h / 2 - bars * 2.5 * (active ? 1 : 0.6);
    const ar = 19 + 5 * grow, ax = x + 20 + ar;
    if (!p) {
      ctx.globalAlpha = 0.8; avatar(ax, cy, ar, null, i); ctx.globalAlpha = 1;
      tracked(ctx, 'OPEN SEAT', ax + ar + 16, cy - 8, font('demi', 16), palette.plaqueInk, 2);
      tracked(ctx, 'SCAN THE QR TO JOIN', ax + ar + 16, cy + 11, font('demi', 10), palette.hint, 1.6);
      return;
    }
    avatar(ax, cy, ar, p, p.hue);
    const nameX = ax + ar + 16, scoreRight = x + 304;
    const nameFont = font('demi', Math.round(18 + 3 * grow)), scoreFont = font('bold', Math.round(26 + 8 * grow));
    const tag = p.isBot ? 'BOT' : p.away ? 'AWAY' : '';
    const tagW = tag ? trackedWidth(tag, font('demi', 10), 1.4) + 12 : 0;
    const scoreW = textWidth(p.score, scoreFont);
    const nameMax = scoreRight - scoreW - 18 - nameX - (tag ? tagW + 8 : 0);
    const nameText = p.name.toUpperCase(), fullW = trackedWidth(nameText, nameFont, 0.9);
    const nameW = Math.min(nameMax, fullW), nameY = cy + 1 - 11 * grow;
    ctx.save(); ctx.translate(nameX, nameY); ctx.scale(Math.min(1, nameMax / Math.max(1, fullW)), 1);
    tracked(ctx, nameText, 0, 0, nameFont, active ? palette.ink : palette.waitInk, 0.9); ctx.restore();
    if (tag) tagPill(tag, nameX + nameW + 8, nameY, !!p.away && !p.isBot);
    if (active && grow > 0.02) {
      ctx.globalAlpha = grow;
      const sub = seatSubline(p), subW = tracked(ctx, sub, nameX, cy + 14, font('medium', 13), palette.subInk, 0.5);
      if (clock) tracked(ctx, Math.ceil(remaining) + 's', nameX + subW + 12, cy + 14, font('demi', 13), palette.champagne, 0.6);
      ctx.globalAlpha = 1;
    }
    ctx.globalAlpha = p.away ? 0.42 : 1;
    label(p.score, scoreRight, cy + 1, scoreFont, active ? palette.ink : palette.waitInk, 'right');
    ctx.globalAlpha = 1;
    // Right-side pill: live draft / challenge / thinking / last word.
    let text = '';
    let kind: PillKind = 'last';
    if (active && pending.length && !botControlled(p)) {
      const ev = evaluate(pending, dir, false, settings.rules === 'Casual');
      text = ev.valid ? ev.main + ' +' + ev.total : (ev.main || 'DRAFT') + ' ?';
      kind = ev.valid ? 'live' : 'bad';
    } else if (active && disputed && disputed.player === p) { text = disputed.words[0].text + ' +' + disputed.score; kind = 'live'; }
    else if (p.lastWord) text = p.lastWord.text + ' +' + p.lastWord.score;
    if (text) wordPill(text, x + w - 16, cy + 1, kind, active ? 30 : 26);
    const barX = x + 20, barW = w - 40;
    let barY = y + h - 8;
    if (clock) {
      recessedTrack(barX, barY, barW, remaining / seconds(), grow, true);
      barY -= 7;
    }
    if (goal) recessedTrack(barX, barY, barW, p.score / goal, active ? 0.85 : 0.45, false);
  }

  const qrCards = new Map<number, HTMLCanvasElement>();
  function qrCard(size: number): HTMLCanvasElement | null {
    const url = CouchKit.padUrl() || '';
    if (url !== padUrlText) { padUrlText = url; qrCards.clear(); }
    if (!url) return null;
    if (!qrCards.has(size)) {
      const made = canvasOf(size, size);
      made.g.fillStyle = activeTheme.qr[1]; made.g.fillRect(0, 0, size, size);
      if (!CouchKit.drawQR(made.g, url, 0, 0, size, ...activeTheme.qr)) return null;
      qrCards.set(size, made.c);
    }
    return qrCards.get(size) || null;
  }
  function qrTile(x: number, y: number, box: number, inset: number): void {
    softShadow(ctx, x, y + 3, box, box, 10, 6, 0.4, 3);
    fillRR(ctx, x, y, box, box, 10, gradient(ctx, 0, y, 0, y + box, [[0, palette.cardLight], [1, palette.cardDark]]));
    strokeRR(ctx, x + 0.5, y + 0.5, box - 1, box - 1, 10, palette.cardEdge, 1);
    const card = qrCard(box - 2 * inset);
    if (card) ctx.drawImage(card, x + inset, y + inset);
    else {
      ctx.globalAlpha = 0.5;
      for (const [dx, dy] of [[0, 0], [1, 0], [0, 1]]) {
        const s = (box - 2 * inset) * 0.3, qx = x + inset + dx * (box - 2 * inset - s), qy = y + inset + dy * (box - 2 * inset - s);
        strokeRR(ctx, qx + 2, qy + 2, s - 4, s - 4, 3, activeTheme.qr[0], 3);
        fillRR(ctx, qx + s * 0.3, qy + s * 0.3, s * 0.4, s * 0.4, 2, activeTheme.qr[0]);
      }
      ctx.globalAlpha = 1;
      tracked(ctx, 'STARTING', x + box / 2, y + box / 2 + 2, font('demi', 10), activeTheme.qr[0], 1.6, 'center');
    }
  }
  function joinCard(): void {
    const R = JOIN_RECT, focused = focus.area === 'rail' && focus.rail === SEATS;
    const y = railCard(R.x, R.y, R.w, R.h, 14, false, focused);
    const box = R.h - 28;
    qrTile(R.x + 14, y + 14, box, 10);
    const tx = R.x + box + 40, open = openSeats();
    tracked(ctx, 'JOIN ON PHONE', tx, y + 50, font('demi', 22), palette.title, 1.2);
    label(open ? open + ' OF ' + SEATS + ' SEATS OPEN' : 'TABLE FULL', tx, y + 86, font('regular', 20), palette.caption);
    tracked(ctx, 'CLICK FOR BIG QR', tx, y + 120, font('demi', 12), palette.hint, 1.6);
    if (padUrlText) fitted(padUrlText.replace(/^https?:\/\//, ''), tx, y + 146, font('medium', 12), palette.hint, R.x + R.w - tx - 16);
  }
  const TV_RACK_SLOTS = 7;
  const TV_RACK_CHIPS: readonly string[] = ['DIR', 'SHUFFLE', 'SWAP', 'PASS'];
  function tvRackChipLabel(i: number): string {
    if (i === 0) return dir === 0 ? '→' : '↓';
    if (i === 2) return pending.length > 0 ? 'UNDO' : 'SWAP';
    return TV_RACK_CHIPS[i];
  }
  function tvRackChipEnabled(i: number): boolean {
    if (i === 0) return phase === 'play';
    if (i === 1) return !!(players[0] && players[0].rack.length > 1);
    if (i === 2) return pending.length > 0 || !!(players[0] && phase === 'play' && bag.length >= 7 && players[0].rack.length > 0);
    if (i === 3) return phase === 'play' && !disputed;
    return false;
  }
  function tvRackLayout(): {
    R: Rect; trayX: number; trayW: number; trayY: number; trayH: number;
    tileSize: number; tilesStartX: number; tileY: number; chipY: number; chipH: number; trayGap: number;
  } {
    const R = JOIN_RECT;
    const trayPad = 14, trayGap = 6;
    const trayX = R.x + trayPad, trayW = R.w - 2 * trayPad;
    const chipH = 24, titleH = 26;
    const trayY = R.y + titleH + 10;
    const trayH = R.h - titleH - 10 - chipH - 14;
    const tileSize = Math.floor((trayW - 24 - trayGap * (TV_RACK_SLOTS - 1)) / TV_RACK_SLOTS);
    const tilesTotal = tileSize * TV_RACK_SLOTS + trayGap * (TV_RACK_SLOTS - 1);
    const tilesStartX = trayX + (trayW - tilesTotal) / 2;
    const tileY = trayY + (trayH - tileSize) / 2;
    const chipY = R.y + R.h - chipH - 10;
    return { R, trayX, trayW, trayY, trayH, tileSize, tilesStartX, tileY, chipY, chipH, trayGap };
  }
  function paintTvRackTray(g: CanvasRenderingContext2D, x: number, y: number, w: number, h: number): void {
    softShadow(g, x, y + 3, w, h, 10, 8, 0.4, 4);
    fillRR(g, x, y, w, h, 10, gradient(g, 0, y, 0, y + h, [[0, palette.walnutLight], [0.5, palette.walnut], [1, palette.walnutDark]]));
    g.globalAlpha = 0.28;
    fillRR(g, x + 10, y + 2, w - 20, 1, 0.5, palette.walnutSheen);
    g.globalAlpha = 0.5;
    fillRR(g, x + 8, y + h - 4, w - 16, 2, 1, palette.walnutGrain);
    g.globalAlpha = 1;
    strokeRR(g, x + 0.5, y + 0.5, w - 1, h - 1, 10, 'rgba(0,0,0,.35)', 1);
  }
  function drawTvRack(): void {
    const L = tvRackLayout(), R = L.R;
    const focused = focus.area === 'rack' || (focus.area === 'rail' && focus.rail === SEATS);
    const y = railCard(R.x, R.y, R.w, R.h, 14, false, focused);
    const seat = players[0];
    tracked(ctx, 'YOUR RACK', R.x + 20, y + 24, font('demi', 13), palette.title2, 2.4);
    const bagText = infinite() ? 'BAG ∞' : 'BAG ' + bag.length;
    tracked(ctx, bagText, R.x + R.w - 20, y + 24, font('demi', 11), palette.hint, 1.6, 'right');
    paintTvRackTray(ctx, L.trayX, L.trayY, L.trayW, L.trayH);
    const rack = seat ? seat.rack : [];
    for (let i = 0; i < TV_RACK_SLOTS; i++) {
      const tx = L.tilesStartX + i * (L.tileSize + L.trayGap);
      const t = rack[i];
      if (t) tile(tx, L.tileY, L.tileSize, t, null);
      else {
        ctx.globalAlpha = 0.28;
        fillRR(ctx, tx, L.tileY, L.tileSize, L.tileSize * 0.88, 5, palette.walnutGrain);
        ctx.globalAlpha = 1;
      }
      if (focus.area === 'rack' && focus.rackIdx === i) {
        strokeRR(ctx, tx - 3.5, L.tileY - 3.5, L.tileSize + 7, L.tileSize + 7, 8, palette.focusRing, 2.2);
        ctx.globalAlpha = 0.28;
        strokeRR(ctx, tx - 6.5, L.tileY - 6.5, L.tileSize + 13, L.tileSize + 13, 10, palette.focusRing, 2);
        ctx.globalAlpha = 1;
      }
    }
    const chipFnt = font('demi', 11);
    let chipX = R.x + 14;
    for (let i = 0; i < TV_RACK_CHIPS.length; i++) {
      const text = tvRackChipLabel(i);
      const tw = trackedWidth(text, chipFnt, 1.4);
      const cw = tw + 18;
      const on = focus.area === 'rack' && focus.rackIdx === TV_RACK_SLOTS + i;
      const enabled = tvRackChipEnabled(i);
      ctx.globalAlpha = enabled ? 1 : 0.45;
      fillRR(ctx, chipX, L.chipY, cw, L.chipH, 11, on ? palette.focusBand : palette.pillDark);
      strokeRR(ctx, chipX + 0.5, L.chipY + 0.5, cw - 1, L.chipH - 1, 11, on ? palette.focusRing : palette.pillDarkEdge, on ? 1.4 : 1);
      tracked(ctx, text, chipX + 9, L.chipY + L.chipH / 2 + 0.5, chipFnt, on ? palette.ink : palette.pillDarkInk, 1.4);
      ctx.globalAlpha = 1;
      chipX += cw + 6;
    }
    const canSubmit = pending.length && phase === 'play' && !botControlled(seat);
    const hintText = canSubmit ? 'SUBMIT' : 'JOIN QR';
    const hw = tracked(ctx, hintText, R.x + R.w - 14, L.chipY + L.chipH / 2 + 0.5, font('demi', 10), palette.hint, 1.4, 'right');
    keycap('PLAY', R.x + R.w - 14 - hw - 10, L.chipY + L.chipH / 2 + 0.5, palette.keycap, 'right');
  }
  function drawChallenge(): void {
    if (!disputed) return;
    const R = JOIN_RECT, x = R.x, y = R.y, w = R.w, h = R.h;
    softShadow(ctx, x, y + 6, w, h, 14, 12, 0.5, 5);
    fillRR(ctx, x, y, w, h, 14, palette.modal);
    fillRR(ctx, x + 1, y + 1, w - 2, h * 0.5, 13, gradient(ctx, 0, y, 0, y + h * 0.5, [[0, palette.modalSheen], [1, palette.clear]]));
    strokeRR(ctx, x + 0.5, y + 0.5, w - 1, h - 1, 14, palette.modalEdge, 1);
    tracked(ctx, 'TABLETOP CHALLENGE', x + 24, y + 28, font('demi', 12), brass, 2.2);
    tracked(ctx, Math.ceil(disputed.time) + 's', x + w - 24, y + 28, font('demi', 13), palette.caption, 1, 'right');
    fitted(disputed.words.map(t => t.text).join(' + '), x + 24, y + 66, font('medium', 30), ink, w - 150);
    label('+' + disputed.score, x + w - 24, y + 66, font('demi', 24), palette.gold, 'right');
    fillRR(ctx, x + 24, y + 96, w - 48, 3, 1.5, palette.barTrack);
    fillRR(ctx, x + 24, y + 96, (w - 48) * clamp(disputed.time / CHALLENGE_SECONDS, 0, 1), 3, 1.5, brass);
    const half = (w - 60) / 2;
    const chKey =
      lastInput === 'keys'
        ? challengeFocus === 0
          ? 'ENTER'
          : 'C'
        : lastInput === 'siri'
          ? challengeFocus === 0
            ? 'SELECT'
            : 'PLAY'
          : challengeFocus === 0
            ? 'A'
            : '';
    const okKey = challengeFocus === 1 ? (lastInput === 'keys' ? 'ENTER' : lastInput === 'siri' ? 'SELECT' : 'A') : '';
    fillRR(ctx, x + 24, y + 118, half, 38, 19, palette.cancel);
    if (challengeFocus === 0) strokeRR(ctx, x + 22, y + 116, half + 4, 42, 21, palette.focusRing, 2);
    tracked(ctx, 'CHALLENGE', x + 24 + half / 2 - (chKey ? 14 : 0), y + 137.5, font('demi', 13), palette.pillInk, 1.2, 'center');
    if (chKey) keycap(chKey, x + 24 + half - 16, y + 137, palette.keycap, 'right');
    fillRR(ctx, x + 36 + half, y + 118, half, 38, 19, gradient(ctx, 0, y + 118, 0, y + 156, [[0, palette.emeraldLight], [1, palette.emerald]]));
    if (challengeFocus === 1) strokeRR(ctx, x + 34 + half, y + 116, half + 4, 42, 21, palette.focusRing, 2);
    tracked(ctx, 'ACCEPT', x + 36 + half * 1.5 - (okKey ? 22 : 0), y + 137.5, font('demi', 13), palette.emeraldInk, 1.2, 'center');
    if (okKey) keycap(okKey, x + 36 + half * 2 - 16, y + 137, palette.emeraldHint, 'right');
  }
  function drawRail(): void {
    statusStrip();
    for (let i = 0; i < SEATS; i++) plaque(i);
    if (disputed) drawChallenge();
    else if (phase === 'over' && finalBoard) {
      const R = JOIN_RECT;
      railCard(R.x, R.y, R.w, R.h, 14, false, false);
      tracked(ctx, 'FINAL BOARD', R.x + R.w / 2, R.y + 62, font('demi', 22), palette.title, 2, 'center');
      const backKey = lastInput === 'siri' ? 'SELECT' : lastInput === 'pad' ? 'A' : 'ENTER';
      const capW = trackedWidth(backKey, font('demi', 10), 1.2) + 12;
      const kw = trackedWidth('BACK TO RESULTS', font('demi', 13), 1.6), cx0 = R.x + R.w / 2 - (kw + capW + 10) / 2;
      keycap(backKey, cx0, R.y + 104, palette.hint);
      tracked(ctx, 'BACK TO RESULTS', cx0 + capW + 10, R.y + 104.5, font('demi', 13), palette.hint, 1.6);
    } else if (tvRackActive()) drawTvRack();
    else joinCard();
  }

  function drawToast(): void {
    if (toastT <= 0 || !toastMsg) return;
    ctx.globalAlpha = Math.min(1, toastT / 0.4);
    pill(toastMsg, 4, font('demi', 13), palette.toastInk, 560, BOARD_CX, 28);
    ctx.globalAlpha = 1;
  }
  function pill(text: string, y: number, fnt: string, color: string, maxWidth = 640, cx = W / 2, h = 30): void {
    ctx.font = fnt;
    const measure = ctx.measureText(text).width, w = Math.min(maxWidth, measure + 40), x = cx - w / 2;
    softShadow(ctx, x, y + 3, w, h, h / 2, 6, 0.45, 3);
    fillRR(ctx, x, y, w, h, h / 2, palette.toast);
    strokeRR(ctx, x + 0.5, y + 0.5, w - 1, h - 1, h / 2 - 0.5, palette.toastEdge, 1);
    ctx.save(); ctx.translate(cx, y + h / 2 + 0.5); ctx.scale(Math.min(1, (w - 28) / Math.max(1, measure)), 1);
    label(text, 0, 0, fnt, color, 'center'); ctx.restore();
  }

  // ---- Luxury espresso & brass modal craft ----
  function modal(x: number, y: number, w: number, h: number, footer: number, scrim = true): void {
    if (scrim) { ctx.fillStyle = palette.scrim; ctx.fillRect(0, 0, W, H); }
    softShadow(ctx, x, y + 16, w, h, 24, 30, 0.6, 8);
    fillRR(ctx, x, y, w, h, 24, palette.modal);
    ctx.fillStyle = radial(ctx, x + w / 2, y + 70, w * 0.55, [[0, palette.modalGlow], [1, palette.clear]]);
    rr(ctx, x, y, w, h, 24); ctx.fill();
    fillRR(ctx, x + 1, y + 1, w - 2, 120, 23, gradient(ctx, 0, y, 0, y + 120, [[0, palette.modalSheen], [1, palette.clear]]));
    if (footer) {
      ctx.save(); rr(ctx, x, y, w, h, 24); ctx.clip();
      ctx.fillStyle = palette.footerBand; ctx.fillRect(x, y + h - footer, w, footer);
      ctx.restore();
      ctx.fillStyle = palette.hairline; ctx.fillRect(x + 1, y + h - footer, w - 2, 1);
    }
    strokeRR(ctx, x + 0.5, y + 0.5, w - 1, h - 1, 24, palette.modalEdge, 1.2);
    strokeRR(ctx, x + 4.5, y + 4.5, w - 9, h - 9, 20, palette.hairline, 1);
  }
  function crest(cx: number, y: number, size: number, word = 'COUCH'): number {
    const gap = Math.round(size * 0.1), total = word.length * size + (word.length - 1) * gap;
    for (let i = 0; i < word.length; i++) tile(cx - total / 2 + i * (size + gap), y, size, {l:word[i], v:VAL[word[i]]}, null);
    return total;
  }
  function button(x: number, y: number, w: number, h: number, text: string, primary: boolean, hint?: string): void {
    if (primary) {
      softShadow(ctx, x, y + 3, w, h, h / 2, 6, 0.45, 3);
      fillRR(ctx, x, y, w, h, h / 2, gradient(ctx, 0, y, 0, y + h, [[0, palette.emeraldLight], [1, palette.emerald]]));
      ctx.globalAlpha = 0.5; fillRR(ctx, x + h / 2, y + 1.5, w - h, 1, 0.5, palette.emeraldHi); ctx.globalAlpha = 1;
    } else fillRR(ctx, x, y, w, h, h / 2, palette.cancel);
    tracked(ctx, text, x + w / 2 - (hint ? 18 : 0), y + h / 2 + 1, font('demi', 17), primary ? palette.emeraldInk : palette.cancelInk, 1.6, 'center');
    if (hint) tracked(ctx, hint, x + w - 22, y + h / 2 + 1, font('demi', 11), primary ? palette.emeraldHint : palette.hint, 1, 'right');
  }
  function segmented(
    x: number,
    y: number,
    w: number,
    h: number,
    values: readonly string[],
    active: string,
    display?: (v: string) => string,
    disabled = false,
  ): void {
    fillRR(ctx, x, y, w, h, h / 2, palette.pillTrack);
    strokeRR(ctx, x + 0.5, y + 0.5, w - 1, h - 1, h / 2, palette.pillEdge, 1);
    const seg = w / values.length;
    if (disabled) ctx.globalAlpha = 0.4;
    values.forEach((v, i) => {
      const on = v === active, sx = x + i * seg;
      if (on) {
        fillRR(ctx, sx + 2, y + 2, seg - 4, h - 4, (h - 4) / 2, gradient(ctx, sx, 0, sx + seg, 0, [[0, palette.goldA], [0.45, palette.goldB], [0.8, palette.goldC], [1, palette.goldA]]));
        ctx.globalAlpha = (disabled ? 0.4 : 1) * 0.55; fillRR(ctx, sx + 14, y + 3, seg - 28, 1, 0.5, palette.goldHi); ctx.globalAlpha = disabled ? 0.4 : 1;
      }
      fitted(display ? display(v) : v, sx + seg / 2, y + h / 2 + 1, font('medium', values.length > 4 ? 16 : 19), on ? palette.pillActiveInk : palette.pillInk, seg - 14, 'center');
    });
    ctx.globalAlpha = 1;
  }
  function closeHint(x: number, y: number, text = 'Menu'): void {
    label(text, x - 20, y, font('medium', 16), palette.hint, 'right');
    ctx.strokeStyle = palette.hint; ctx.lineWidth = 1.4;
    ctx.beginPath(); ctx.moveTo(x - 12, y - 6); ctx.lineTo(x, y + 6); ctx.moveTo(x, y - 6); ctx.lineTo(x - 12, y + 6); ctx.stroke();
  }

  const settingDisplay: Partial<Record<SettingKey, (v: string) => string>> = { skill: v => optionDisplay.skill[v] || v };
  function drawSetup(): void {
    if (!draft) return;
    const x = 200, y = 40, w = 880, h = 640, footer = 82;
    modal(x, y, w, h, footer);
    if (lastInput === 'keys') closeHint(x + w - 34, y + 36, 'Esc');
    label('↑ ↓   ← →', x + 34, y + 36, font('medium', 15), palette.hint);
    crest(640, y + 30, 40);
    tracked(ctx, 'WORDS', 640, y + 96, font('demi', 21), palette.title, 0, 'center', 5 * 40 + 4 * 4);
    tracked(ctx, 'HOST SETUP', 640, y + 124, font('demi', 12), palette.title2, 3, 'center');
    ctx.fillStyle = palette.hairline; ctx.fillRect(x + 48, y + 146, w - 96, 1);
    SETTING_KEYS.forEach((key, i) => {
      const cy = y + 192 + i * 52, focused = i === settingRow;
      if (i) { ctx.fillStyle = palette.hairline; ctx.fillRect(x + 48, cy - 26, w - 96, 1); }
      if (focused) {
        fillRR(ctx, x + 32, cy - 23, w - 64, 46, 14, palette.focusBand);
        fillRR(ctx, x + 32, cy - 13, 3, 26, 1.5, brass);
      }
      tracked(ctx, settingLabels[key].toUpperCase(), x + 50, cy + 1, font('demi', 17), focused ? palette.title : palette.title2, 1.3);
      segmented(x + 230, cy - 18, w - 280, 36, options[key], draft![key], settingDisplay[key], key === 'lookup' && draft!.rules === 'Strict');
    });
    const restart = draft.mode !== settings.mode;
    const note = restart ? 'NEW BOARD MODE DEALS A FRESH MATCH' : draft.skill === 'Off' && settings.skill !== 'Off' ? 'BOT SEATS OPEN UP FOR PHONES'
      : draft.skill !== 'Off' && settings.skill === 'Off' ? 'BOTS FILL THE OPEN SEATS' : 'CHANGES APPLY TO THE CURRENT MATCH';
    tracked(ctx, note, 640, y + h - footer - 18, font('demi', 10), note === 'CHANGES APPLY TO THE CURRENT MATCH' ? palette.hint : brass, 1.8, 'center');
    const hintText = 'HOME SCREEN', hintFnt = font('demi', 10);
    const hintTW = trackedWidth(hintText, hintFnt, 1.5);
    const capW = trackedWidth('MENU', font('demi', 10), 1.2) + 12;
    const hintTotal = capW + 10 + hintTW;
    const hintLeft = 640 - hintTotal / 2;
    keycap('MENU', hintLeft + capW, y + h - 10, palette.keycap, 'right');
    tracked(ctx, hintText, hintLeft + capW + 10, y + h - 10, hintFnt, palette.hint, 1.5);
    button(x + 50, y + h - 71, 340, 44, 'CANCEL', false);
    if (settingRow === SETTING_KEYS.length && setupBtn === 0) strokeRR(ctx, x + 47, y + h - 74, 346, 50, 25, palette.focusRing, 2.2);
    button(x + w - 390, y + h - 71, 340, 44, 'START MATCH', true);
    if (settingRow === SETTING_KEYS.length && setupBtn === 1) strokeRR(ctx, x + w - 393, y + h - 74, 346, 50, 25, palette.focusRing, 2.2);
  }

  function drawGameOver(): void {
    const x = 190, y = 62, w = 900, h = 596, footer = 82;
    modal(x, y, w, h, footer);
    const ranked=players.slice().sort((a,b)=>b.score-a.score);
    const margin=ranked.length>1 ? ranked[0].score-ranked[1].score : 0;
    crest(640, y + 30, 30);
    tracked(ctx, 'MATCH FINALE', 640, y + 84, font('demi', 13), palette.title2, 3, 'center');
    fitted(ranked.length===1 ? ranked[0].name+' scored '+ranked[0].score : margin?ranked[0].name+' wins by '+margin:'Draw game', 640, y + 122, font('medium', 36), ink, w - 120, 'center');
    ctx.fillStyle = palette.hairline; ctx.fillRect(x + 48, y + 156, w - 96, 1); ctx.fillRect(x + 452, y + 180, 1, h - footer - 204);
    tracked(ctx, 'FINAL STANDINGS', x + 52, y + 190, font('demi', 13), palette.title2, 2.4);
    ranked.forEach((p,i)=>{
      const ry = y + 236 + 56 * i, before=settlement[players.indexOf(p)], delta=p.score-before;
      if (!i) {
        fillRR(ctx, x + 40, ry - 22, 378, 44, 12, palette.focusBand);
        fillRR(ctx, x + 40, ry - 12, 3, 24, 1.5, brass);
      }
      avatar(x + 68, ry + 1, 14, p, p.hue);
      fitted(p.name, x + 92, ry + 1, font(i ? 'regular' : 'medium', 22), i ? palette.plaqueInk : ink, 150);
      label(delta?before+(delta>0?' + ':' − ')+Math.abs(delta)+' = '+p.score:p.score, x + 406, ry + 1, font(i ? 'regular' : 'demi', 19), i ? palette.plaqueInk : ink, 'right');
    });
    tracked(ctx, 'HIGHLIGHTS', x + 492, y + 190, font('demi', 13), palette.title2, 2.4);
    highlights().forEach(({title,move},i)=>{
      const hy = y + 228 + i * 92;
      fillRR(ctx, x + 492, hy - 11, 22, 22, 6, palette.cancel);
      label(i + 1, x + 503, hy + 0.5, font('demi', 13), brass, 'center');
      label(title, x + 524, hy + 1, font('demi', 17), ink);
      label('+'+move.score, x + w - 52, hy + 1, font('demi', 18), brass, 'right');
      const size=Math.min(32,(w - 544)/move.word.length);
      for (let j=0;j<move.word.length;j++) tile(x + 494 + j*size, hy + 20, size, {l:move.word[j],v:move.cells[j].v}, null);
    });
    const selHint = lastInput === 'siri' ? 'SELECT' : lastInput === 'pad' ? 'A' : undefined;
    button(x + 50, y + h - 63, 380, 46, 'VIEW FINAL BOARD', false, overFocus === 0 ? (selHint || 'ENTER') : (lastInput === 'keys' ? '←' : undefined));
    if (overFocus === 0) strokeRR(ctx, x + 47, y + h - 66, 386, 52, 26, palette.focusRing, 2.2);
    button(x + w - 430, y + h - 63, 380, 46, 'REMATCH', true, overFocus === 1 ? (selHint || 'ENTER / R') : (lastInput === 'keys' ? 'R' : undefined));
    if (overFocus === 1) strokeRR(ctx, x + w - 433, y + h - 66, 386, 52, 26, palette.focusRing, 2.2);
  }

  function seatStatus(p: Player | undefined): string {
    if (!p) return 'OPEN';
    if (p.away) return 'SITTING OUT, BOT PLAYS';
    if (p.isBot) return p.wasHuman ? 'BOT HOLDS THE SEAT' : 'BOT, OPEN TO A PHONE';
    return p.phone ? 'ON PHONE' : 'ON TV';
  }
  function drawBigQR(): void {
    const x = 230, y = 104, w = 820, h = 512;
    modal(x, y, w, h, 64);
    tracked(ctx, 'JOIN COUCHWORDS', 640, y + 46, font('demi', 22), palette.title2, 3, 'center');
    const box = 316;
    qrTile(x + 48, y + 92, box, 16);
    fitted(padUrlText ? padUrlText.replace(/^https?:\/\//, '') : 'Starting the phone server…', x + 48 + box / 2, y + 92 + box + 26, font('medium', 17), palette.caption, box + 20, 'center');
    const sx = x + 410;
    tracked(ctx, openSeats() + ' OF ' + SEATS + ' SEATS OPEN', sx, y + 104, font('demi', 13), palette.title2, 2.4);
    for (let i = 0; i < SEATS; i++) {
      const p = players[i], ry = y + 148 + i * 66;
      if (i) { ctx.fillStyle = palette.hairline; ctx.fillRect(sx, ry - 33, w - (sx - x) - 48, 1); }
      avatar(sx + 22, ry, 20, p, p ? p.hue : i);
      tracked(ctx, p ? p.name.toUpperCase() : 'OPEN SEAT', sx + 56, ry - 8, font('demi', 18), p ? palette.ink : palette.plaqueInk, 1);
      tracked(ctx, seatStatus(p), sx + 56, ry + 14, font('demi', 11), p && !botControlled(p) ? palette.caption : palette.hint, 1.4);
      if (p) label(p.score, x + w - 52, ry + 1, font('bold', 22), p.away ? palette.quiet : palette.ink, 'right');
    }
    tracked(ctx, 'SCAN WITH A PHONE ON THE SAME WI-FI', x + 48, y + h - 32, font('demi', 11), palette.hint, 1.6);
    const cw = tracked(ctx, 'CLOSE', x + w - 48, y + h - 32, font('demi', 12), palette.caption, 1.6, 'right');
    keycap('MENU', x + w - 48 - cw - 10, y + h - 32.5, palette.keycap, 'right');
  }
  function drawSeatPopover(): void {
    if (!overlay || overlay.kind !== 'seat') return;
    const i = overlay.seat, p = players[i], acts = seatActions(i), R = plaqueRect(i);
    const w = 290, rowH = 42, h = 66 + acts.length * rowH + 10;
    const x = R.x + R.w + 16, y = clamp(R.y + R.h / 2 - 40, RAIL.top, RAIL.bottom - h);
    softShadow(ctx, x, y + 10, w, h, 16, 18, 0.6, 6);
    fillRR(ctx, x, y, w, h, 16, palette.popover);
    fillRR(ctx, x + 1, y + 1, w - 2, 60, 15, gradient(ctx, 0, y, 0, y + 60, [[0, palette.modalSheen], [1, palette.clear]]));
    ctx.fillStyle = palette.popover;
    const py = R.y + R.h / 2;
    poly(ctx, [[x + 0.5, py - 9], [x + 0.5, py + 9], [x - 9, py]]); ctx.fill();
    strokeRR(ctx, x + 0.5, y + 0.5, w - 1, h - 1, 16, palette.modalEdge, 1);
    avatar(x + 32, y + 34, 16, p, p ? p.hue : i);
    fitted(p ? p.name.toUpperCase() : 'OPEN SEAT', x + 58, y + 27, font('demi', 17), palette.ink, w - 76);
    tracked(ctx, seatStatus(p), x + 58, y + 46, font('demi', 10), palette.hint, 1.4);
    ctx.fillStyle = palette.hairline; ctx.fillRect(x + 16, y + 64, w - 32, 1);
    const activeRow = overlay.row;
    acts.forEach((a, j) => {
      const ry = y + 70 + j * rowH, on = j === activeRow;
      if (on) {
        fillRR(ctx, x + 10, ry, w - 20, rowH - 4, 10, palette.focusBand);
        strokeRR(ctx, x + 10.5, ry + 0.5, w - 21, rowH - 5, 10, palette.focusRing, 1.4);
      }
      ctx.globalAlpha = a.on ? 1 : 0.35;
      tracked(ctx, a.label.toUpperCase(), x + 26, ry + rowH / 2 - 1, font('demi', 14), a.id === 'kick' ? palette.invalid : on ? palette.ink : palette.caption, 1.2);
      ctx.globalAlpha = 1;
    });
  }

  function highlights(): Highlight[] {
    const result: Highlight[] = [], used = new Set<Award>();
    const criteria: readonly (readonly [string, (m: Award) => number])[] = [
      ['Word of the Night', m => m.score],
      ['7-Tile Bingo', m => m.bingo ? m.score : 0],
      ['Best Cross-Play', m => m.crosses ? m.crosses * 1000 + m.score : 0],
      ['Longest Word', m => m.word.length],
    ];
    for (const [title, rank] of criteria) {
      const move = awards.reduce<Award | null>((best, m) => rank(m) > 0 && (!best || rank(m) > rank(best) ||
        (rank(m) === rank(best) && used.has(best) && !used.has(m))) ? m : best, null);
      if (move && !used.has(move)) { result.push({ title, move }); used.add(move); }
      if (result.length === 3) break;
    }
    if (result.length < 2) {
      const runnerUp = awards.reduce<Award | null>((best, m) => !used.has(m) && (!best || m.score > best.score) ? m : best, null);
      if (runnerUp) result.push({ title: 'Runner-up Play', move: runnerUp });
    }
    return result;
  }

  function setFinalView(view: unknown): void {
    const selected = typeof view === 'number' && Number.isInteger(view) ? highlights()[view] : undefined;
    if (!selected && view !== 'board' && view !== 'results') return;
    finalBoard = view !== 'results';
    spotlight = selected ? new Set(selected.move.cells.map(t => idx(t.r, t.c))) : null;
    if (selected && infinite()) { cursor = { r: selected.move.cells[0].r, c: selected.move.cells[0].c }; }
    touchBoard();
    syncAllPads();
  }

  function drawCascade(now: number): void {
    const fx = celebration;
    if (!fx) return;
    const ms = now - fx.at;
    if (ms >= 2000) { celebration = null; return; }
    const area = boardArea();
    ctx.save();
    if (infinite()) { ctx.beginPath(); ctx.rect(area.x, area.y, area.w, area.h); ctx.clip(); }
    fx.cells.forEach((t, i) => {
      const pulse = (ms - i * 420 / Math.max(1, fx.cells.length - 1)) / 230;
      if (pulse < 0 || pulse > 1) return;
      const p = t.isNew ? premium(t.r, t.c) : null, q = cellRect(t.r, t.c);
      ctx.globalAlpha = Math.sin(Math.PI * pulse);
      ctx.strokeStyle = p && p.endsWith('L') ? activeTheme.crystal : palette.shimmer;
      ctx.lineWidth = p ? 4 : 2;
      ctx.beginPath(); ctx.roundRect(q.x + 1, q.y + 1, q.s - 2, q.s - 2, 6); ctx.stroke();
    });
    if (fx.bingo && ms < 950) {
      const x = area.x + (area.w + 100) * ms / 950 - 100;
      ctx.globalAlpha = .32 * Math.sin(Math.PI * ms / 950);
      const foil = ctx.createLinearGradient(x, 0, x + 100, 0);
      foil.addColorStop(0, palette.clear); foil.addColorStop(.5, brass); foil.addColorStop(1, palette.clear);
      ctx.fillStyle = foil; ctx.fillRect(Math.max(x, area.x), area.y, Math.max(0, Math.min(x + 100, area.x + area.w) - Math.max(x, area.x)), area.h);
    }
    ctx.restore();
    ctx.globalAlpha = 1;
  }

  function drawSaverBoard(now: number, e: number): void {
    if (infinite()) ctx.drawImage(backdrop.c, 0, 0);
    else {
      if (!tableLayer) { tableLayer = canvasOf(W, H); paintTable(tableLayer.g); }
      ctx.drawImage(tableLayer.c, 0, 0);
    }
    ctx.save();
    saverTransform(ctx, e, now);
    if (infinite()) drawInfiniteGrid();
    else {
      softShadow(ctx, FRAME_X - 4, FRAME_Y + 10, FRAME_SIZE + 8, FRAME_SIZE + 4, 14, 30, 0.55, 9);
      ctx.save(); ctx.beginPath(); ctx.rect(FRAME_X, FRAME_Y, FRAME_SIZE, FRAME_SIZE); ctx.clip();
      ctx.drawImage(backdrop.c, 0, 0); ctx.restore();
    }
    drawLive(now);
    if (celebration) drawCascade(now);
    ctx.restore();
    drawSaverAmbience(now, e);
  }
  // The rail cross-fades through an offscreen layer because its painters reset globalAlpha.
  function drawRailFaded(alpha: number): void {
    if (alpha >= 0.999) { drawRail(); return; }
    if (alpha <= 0.001) return;
    if (!railLayer) railLayer = canvasOf(W, H);
    railLayer.g.clearRect(0, 0, RAIL.x + RAIL.w + 24, H);
    ctx = railLayer.g;
    try { drawRail(); } finally { ctx = screenCtx; }
    ctx.globalAlpha = alpha;
    ctx.drawImage(railLayer.c, 0, 0, RAIL.x + RAIL.w + 24, H, 0, 0, RAIL.x + RAIL.w + 24, H);
    ctx.globalAlpha = 1;
  }
  function render(now: number): void {
    ctx.imageSmoothingEnabled = true;
    const e = saverBlend();
    if (e > 0) drawSaverBoard(now, e);
    else {
      ctx.drawImage(backdrop.c, 0, 0);
      if (infinite()) drawInfiniteGrid();
      drawLive(now);
      if (infinite()) { drawEdgeCues(); drawMinimap(); }
      if (celebration) drawCascade(now);
      drawCallout(now);
    }
    drawRailFaded(1 - e);
    if (phase === 'over' && !finalBoard) drawGameOver();
    if (!disputed && phase==='play' && e === 0) drawToast();
    if (overlay && overlay.kind === 'qr') drawBigQR();
    else if (overlay && overlay.kind === 'seat') drawSeatPopover();
    if (draft) drawSetup();
  }

  // ---- Gated self-test (automated verification only; inert during normal play) ----
  function runSelfTest(): boolean {
    const results: string[] = [];
    let failures = 0;
    const clonePlayer = (p: Player): Player => ({ ...p, rack: p.rack.slice(), lastCells: (p.lastCells || []).slice() });
    function ok(name: string, cond: unknown, extra?: string): void {
      results.push((cond ? 'PASS' : 'FAIL') + ' ' + name + (extra ? ' - ' + extra : ''));
      if (!cond) failures++;
    }
    const snap = {
      settings: { ...settings }, awards: awards.slice(), celebration, callout,
      board: new Map(board), lockedCount, pending: pending.slice(), cur, dir,
      cursor: { r: cursor.r, c: cursor.c }, bag: bag.slice(), phase, passes,
      recentCells: new Set(recentCells), botTimer, lastPlay, recentPlays: recentPlays.slice(), toastMsg, toastT, log: log.slice(),
      players: players.map(clonePlayer), playSeq,
    };
    function restore(): void {
      settings = { ...snap.settings }; awards = snap.awards.slice(); disputed = null; remaining = seconds(); draft = null;
      celebration = snap.celebration; callout = snap.callout; finalBoard = false; spotlight = null;
      board = new Map(snap.board); lockedCount = snap.lockedCount; pending = snap.pending.slice(); touchBoard();
      cur = snap.cur; dir = snap.dir; cursor = { ...snap.cursor }; bag = snap.bag.slice();
      phase = snap.phase; passes = snap.passes; botTimer = snap.botTimer;
      recentCells = new Set(snap.recentCells); lastPlay = snap.lastPlay; log = snap.log.slice();
      recentPlays = snap.recentPlays.slice(); toastMsg = snap.toastMsg; toastT = snap.toastT;
      players = snap.players.map(clonePlayer); playSeq = snap.playSeq; kicked.clear();
      saver.on = false; saver.k = 0; lastActivityAt = 0; draftSig = ''; draftCalloutAt = 0;
      paintBackdrop(); resetView(); easePlaques(0, true);
    }
    const lay = (word: string, r: number, c: number, horizontal: boolean): PendingTile[] => mkRack(word.split('')).map((t, i) =>
      ({ ...t, r: horizontal ? r : r + i, c: horizontal ? c + i : c, isNew: true, rackTile: t, placedAt: -1000 }));
    try {
      ok('dictionary loaded', !!DICT, DICT ? DICT.size + ' words' : 'permissive fallback');
      // 1) dictionary validation: AT accepted, XQ rejected (empty board, first move)
      board = new Map(); lockedCount = 0; pending = []; touchBoard();
      players.forEach(p => { p.score = 0; });
      pending.push(
        { r: 7, c: 7, l: 'A', v: 1, blank: false, isNew: true, rackTile: { l: 'A', v: 1, blank: false }, placedAt: -1000 },
        { r: 7, c: 8, l: 'T', v: 1, blank: false, isNew: true, rackTile: { l: 'T', v: 1, blank: false }, placedAt: -1000 },
      );
      const evGood = evaluate(pending, 0);
      ok('valid word accepted (AT)', evGood.valid && evGood.main === 'AT', evGood.reason);
      pending[0].l = 'X'; pending[0].v = 8;
      pending[1].l = 'Q'; pending[1].v = 10;
      const evBad = evaluate(pending, 0);
      ok('Casual Word Check XI',lookup('xi') && !lookup('XQ'));
      settings.rules='Strict';
      ok('Strict checks on play and disables lookup',!lookup('XI') && !evaluate(pending,0,true).valid);
      settings.rules='Tabletop';
      pending.forEach(t=>t.rackTile={l:t.l,v:t.v,blank:false});
      const savedBag=bag.length;
      commitPlay(evaluate(pending,0,true,false),pending);
      settings.timer='60s'; remaining=44; tickTimer(3);
      ok('Challenge window freezes the clock and defers the cascade',remaining===44 && celebration===null && !!disputed && disputed.score>0);
      challenge(players[1]);
      ok('Tabletop successful challenge rolls back score, board and draw',cur===1 && !lockedCount && players[0].score===0 && bag.length===savedBag && players[0].rack.some(t=>t.l==='X'));
      cur=0;
      const good=lay('AT',7,7,true);
      commitPlay(evaluate(good,0,true,false),good);
      const before=players[1].score;challenge(players[1]);
      ok('Tabletop failed challenge costs five',players[1].score===before-5 && lockedCount===2);
      settings.rules='Casual'; settings.timer='60s'; cur=0;
      remaining=.01;tickTimer(.02);
      ok('Timer passes an empty turn',cur===1 && remaining===60);
      cur=0; cursor={r:7,c:9}; players[0].rack.unshift(...mkRack(['E']));
      placeFromRack(players[0].rack,0,null);remaining=.01;tickTimer(.02);
      ok('Timer commits valid ATE',cur===1 && !!lastPlay && lastPlay.text==='ATE');
      settings.timer='Off';restore();
      settings.mode='Quick 60'; newGame();
      ok('Quick deals from sixty tiles',bag.length+players.reduce((n,p)=>n+p.rack.length,0)===60);
      const bingoTiles=lay('READING',7,4,true);
      const bingo=evaluate(bingoTiles,0,true);
      ok('Bingo receipt includes fifty',bingo.valid && bingo.total===bingo.words[0].score+50);
      commitPlay(bingo,bingoTiles);
      ok('Bingo starts cascade and records award',!!celebration && celebration.cells.length===7 && celebration.bingo && awards.some(a=>a.bingo));
      ok('Committed play raises an on-board score callout',!!callout && callout.cells.length===7 && callout.segs.some(s=>/BINGO/.test(s.t)));
      ok('Highlights select each move only once',highlights().length===1 && highlights()[0].move.bingo);
      setFinalView(0);
      ok('Selected highlight spotlights the word',finalBoard && !!spotlight && spotlight.size===7);
      setFinalView('results');
      restore();
      const choices=Array.from({length:101},(_,total)=>({total,word:'AT'}));
      const easy=chooseMove(choices,'Easy')!.total,club=chooseMove(choices,'Club')!.total;
      ok('AI skill percentiles',easy>=25 && easy<=45 && club>=60 && club<=80 && chooseMove(choices,'Master')!.total===100);
      const memory=new Map<string, string>(),storage: TokenStorage={get:k=>memory.get(k),set:(k,v)=>{memory.set(k,v);}};
      const token=sessionToken(storage,()=>new Uint8Array(16).fill(27));
      const reused=sessionToken(storage,()=>{throw Error('unexpected second token')});
      ok('Reconnect hello reuses stored identity',reused===token && hello('Test',reused).tok===memory.get('couchwords_tok'));
      settings.skill='Master';
      const expert=findBotMove(players[1]);
      ok('Master finds a legal scored play',!!expert && evaluate(expert.tiles,expert.dir).total===expert.total);
      settings.skill='Club';
      ok('invalid word rejected (XQ)', !evBad.valid && evBad.reason === 'Invalid word: XQ', evBad.reason);
      const draftEv = evaluate(snap.pending, 0, true);
      ok('Seeded live draft scores COUCHES on a 2W', draftEv.valid && draftEv.main === 'COUCHES' && draftEv.words[0].wm === 2 &&
        describe(draftEv, 6).some(s => s.tag && s.t === '2W'), draftEv.main + ' +' + draftEv.total);
      recallPending();
      // 2) blank tile placement with a chosen letter
      players[0].rack.unshift({ l: '?', v: 0, blank: true });
      cursor = { r: 7, c: 9 }; dir = 0;
      const placedBlank = placeFromRack(players[0].rack, 0, 'E');
      ok('blank places with letter', placedBlank && pending.length === 1 &&
         pending[0].l === 'E' && pending[0].blank === true && pending[0].v === 0,
         pending.length ? pending[0].l : 'none');
      pending = []; players[0].rack.shift();
      // 3) tile exchange
      const rackBefore = players[0].rack.length, bagBefore = bag.length;
      doSwap(players[0], [0, 2]);
      ok('tile exchange', players[0].rack.length === rackBefore && bag.length === bagBefore &&
         log.length && log[0].indexOf('swapped') >= 0, log[0] || 'no log');
      restore();
      // 4) dictionary-backed AI bot: real word, mid-score pick, fast
      cur = players.findIndex(p => p.isBot); pending = [];
      const t0 = Date.now();
      botMove();
      const botMs = Date.now() - t0;
      const played = log.length && log[0].indexOf('played') >= 0;
      let wordOk = false;
      if (played) {
        const mtext = log[0].replace(/^.* played /, '').replace(/ \(\+\d+\)$/, '');
        wordOk = !DICT || DICT.has(mtext.split(' + ')[0]);
      }
      ok('AI bot plays dictionary word', played && wordOk, (log[0] || 'nothing') + ' in ' + botMs + 'ms');
      ok('AI bot under 150ms', botMs < 150, botMs + 'ms');
      restore();

      // 5) Infinite grid: periodic premiums, origin star, sparse far-flung placement & scoring
      settings.mode = 'Infinite 500'; newGame();
      ok('Infinite premium tiling repeats around the origin star', infinite() && premium(0, 0) === 'DW' && premium(7, 7) === 'TW' &&
        premium(-7, 7) === 'TW' && premium(14, 0) === 'DW' && premium(-1, -1) === 'DL' && pocketType(0, 0) === 'STAR');
      const origin = lay('AT', 0, 0, true), offStar = lay('AT', 7, 7, true);
      const evOrigin = evaluate(origin, 0, true);
      ok('Infinite first word must cover the origin star', evOrigin.valid && evOrigin.total === 4 && !evaluate(offStar, 0).valid, evOrigin.reason || String(evOrigin.total));
      cur = 0; commitPlay(evOrigin, origin);
      const farCells: readonly (readonly [string, number])[] = [['A', 60], ['T', 61]];
      for (const [l, c] of farCells) setCell(-40, c, { l, v: VAL[l], blank: false });
      lockedCount += 2;
      const far = evaluate(lay('E', -40, 62, true), 0, true);
      ok('Sparse grid scores far negative coordinates with periodic premiums', far.valid && far.main === 'ATE' && far.total === 5, far.reason || far.main + ' ' + far.total);
      cursor = { r: -40, c: 62 }; dir = 0; cur = 0;
      players[0].rack.unshift(...mkRack(['S']));
      ok('Rack placement works off the classic 15x15', placeFromRack(players[0].rack, 0, null) && pending[0].r === -40 && pending[0].c === 62);
      ok('Cursor roams the sparse neighbourhood', cursorBounds().c1 >= 69 && cursorBounds().r0 <= -47);
      recallPending();
      // 6) Infinite bag auto-refill
      bag = bag.slice(0, 14);
      const tilesRefill = lay('E', 0, 2, true), evRefill = evaluate(tilesRefill, 0, true);
      cur = 0;
      commitPlay(evRefill, tilesRefill);
      ok('Infinite bag auto-refills when it dips below 14', evRefill.valid && evRefill.main === 'ATE' && bag.length === 13 + 100 && bagLabel() === '∞', bag.length + ' tiles');
      settings.mode = 'Full 100'; bag = bag.slice(0, 5); topUpBag();
      ok('Classic bag never refills', bag.length === 5);
      // 7) AI on a sparse, far-flung grid (anchors around placed tiles only)
      settings.mode = 'Endless'; newGame();
      board = new Map(); lockedCount = 0; touchBoard();
      'QUARTZ'.split('').forEach((l, i) => setCell(-25, 33 + i, { l, v: VAL[l], blank: false }));
      lockedCount = 6;
      const botSeat = players.find(p => p.isBot) || players[1];
      botSeat.rack = mkRack('EASTRON'.split(''));
      settings.skill = 'Club';
      const ta = Date.now(), mv = findBotMove(botSeat), aiMs = Date.now() - ta;
      ok('AI finds a legal move on a sparse far-flung grid', !!mv && evaluate(mv.tiles, mv.dir).valid &&
        mv.tiles.every(t => t.r < 0 || t.c > 14), mv ? evaluate(mv.tiles, mv.dir, true).main + ' in ' + aiMs + 'ms' : 'none');
      settings.skill = 'Master';
      const mm = findBotMove(botSeat);
      ok('Master searches sparse anchors', !!mm && evaluate(mm.tiles, mm.dir).total === mm.total && mm.total >= (mv ? mv.total : 0), mm ? evaluate(mm.tiles, mm.dir, true).main + ' +' + mm.total : 'none');
      settings.skill = 'Club';
      cur = players.indexOf(botSeat); botTimer = 1;
      botMove();
      ok('Bot commits a full turn on the infinite grid', lockedCount > 6 && log[0].indexOf('played') >= 0, log[0]);
      // 8) Goal mode ends the match
      settings.mode = 'Infinite 250'; newGame();
      cur = 0; players[0].score = 245;
      const goalTiles = lay('JO', 0, 0, true);
      commitPlay(evaluate(goalTiles, 0, true), goalTiles);
      ok('Goal mode ends when a seat reaches the goal', phase === 'over' && players[0].score >= 250, players[0].score + ' pts');
      restore();

      // 9) Seats: Sit Out / Rejoin / Switch to Bot / Kick (TV + phone pad)
      recallPending(); cur = 0;
      const host = players[0];
      setAway(host, true);
      ok('Sit Out hands the turn to the bot', host.away && botControlled(host) && botTimer !== null && openSeats() === 3);
      rejoinSeat(host);
      ok('Rejoin returns control to the human', !host.away && !botControlled(host) && botTimer === null);
      const phoneTok = 'ab'.repeat(16);
      handlePad(2, { t: 'm', token: phoneTok, a: 'ping' });
      const phoneSeat = players.find(p => p.token === phoneTok);
      handlePad(2, { t: 'm', token: phoneTok, a: 'away', on: true });
      const awayOk = !!phoneSeat && phoneSeat.away;
      handlePad(2, { t: 'm', token: phoneTok, a: 'away', on: false });
      ok('Phone pad can Sit Out and Rejoin', awayOk && !!phoneSeat && !phoneSeat.away, phoneSeat ? phoneSeat.name : 'unseated');
      switchToBot(players[1]);
      const botOk = players[1].isBot && players[1].wasHuman && seatActions(1)[0].label === 'Rejoin Seat';
      rejoinSeat(players[1]);
      ok('Switch to Bot then Rejoin', botOk && !players[1].isBot);
      const n = players.length; cur = 3;
      kickSeat(players[3]);
      ok('Resign / Kick removes the seat and keeps the turn valid', players.length === n - 1 && cur < players.length && seatActions(3)[0].id === 'addbot');
      restore();

      // 10) Focusable rail, Big QR, seat popover, infinite pan/zoom
      const getOverlay = (): OverlayState | null => overlay;
      const savedRack = settings.tvRack; settings.tvRack = 'Off';
      recallPending(); cursor = { r: 5, c: 0 }; focus = { area: 'board', rail: 0 }; overlay = null; cur = 0;
      handleKey('ArrowLeft');
      const inRail = focus.area === 'rail' && focus.rail === 0;
      for (let i = 0; i < 4; i++) handleKey('ArrowDown');
      handleKey('ArrowDown');
      const atJoin = focus.rail === SEATS;
      handleKey('Enter');
      const ov1 = getOverlay();
      const qrOpen = ov1 && ov1.kind === 'qr';
      handleKey('Escape');
      ok('Left from column 0 enters the rail; Down reaches the join card; Select opens Big QR', inRail && atJoin && qrOpen && !getOverlay());
      handleKey('ArrowUp'); handleKey('Enter');
      const ov2 = getOverlay();
      const seatOpen = ov2 && ov2.kind === 'seat' && ov2.seat === 3;
      handleKey('ArrowDown'); handleKey('ArrowDown'); handleKey('ArrowDown');
      handleKey('Escape'); handleKey('ArrowRight');
      ok('Select on a plaque opens the seat popover; Right returns to the board', seatOpen && !getOverlay() && focus.area === 'board');
      handleKey('PlayPause');
      const ov3 = getOverlay();
      const ppOpen = ov3 && ov3.kind === 'qr'; handleKey('Enter');
      pending = [{ r: 5, c: 1, l: 'A', v: 1, blank: false, isNew: true, rackTile: { l: 'A', v: 1, blank: false }, placedAt: -1000 }];
      handleKey('ArrowLeft');
      ok('Play/Pause toggles Big QR; placing tiles keeps focus on the board', ppOpen && !getOverlay() && focus.area === 'board');
      pending = [];
      settings.mode = 'Endless'; newGame();
      handleKey('Enter');
      const panning = focus.area === 'pan';
      const tx0 = cam.tx; handleKey('ArrowRight');
      handleKey('Enter');
      const zoomed = cam.zoom === 0.8 && cellPx() >= 28;
      handleKey('Enter');
      const zoomIn = cam.zoom === 1.25;
      for (let i = 0; i < 30; i++) handleKey('ArrowRight');
      const lim = panLimits();
      handleKey('Escape');
      ok('Select on the infinite board enters Pan; zoom cycles 1.0/0.8/1.25; pan clamps; Menu exits', panning && cam.tx !== tx0 &&
        zoomed && zoomIn && focus.area === 'board' && cam.zoom === 1 && lim.x1 < tx0 + 30);
      settings.tvRack = savedRack;
      // 10b) Solo TV rack: Auto activates when seat 0 has no phone; Enter on rail SEATS enters rack;
      // Left/Right nav wraps through tiles + chips; Backspace undoes; Play/Pause submits a word.
      restore();
      bootMatch(); settings.tvRack = 'Auto';
      const soloActive = tvRackActive();
      focus = { area: 'rail', rail: SEATS }; overlay = null; cur = 0;
      handleKey('Enter');
      const rackOpen = focus.area === 'rack' && focus.rackIdx === 0;
      handleKey('ArrowRight'); handleKey('ArrowRight');
      const rackNav = focus.rackIdx === 2;
      const soloHost = players[0]; soloHost.rack = mkRack(['A','T','E','S','N','R','I']);
      cursor = { r: 7, c: 7 }; dir = 0; pending = [];
      enterRack(); focus.rackIdx = 0;
      handleKey('Enter');
      const placedA = pending.length === 1 && pending[0].l === 'A' && pending[0].r === 7 && pending[0].c === 7;
      handleKey('Backspace');
      const undone = pending.length === 0 && soloHost.rack.length === 7;
      pending = [{ r:7, c:7, l:'A', v:1, blank:false, isNew:true, rackTile:{ l:'A', v:1, blank:false }, placedAt:-1000 },
                 { r:7, c:8, l:'T', v:1, blank:false, isNew:true, rackTile:{ l:'T', v:1, blank:false }, placedAt:-1000 }];
      focus = { area: 'board', rail: SEATS };
      handleKey('PlayPause');
      const submitted = lockedCount >= 2 && pending.length === 0;
      ok('Solo TV rack: Auto arms with no phone, Enter enters rack, L/R navigates, Backspace undoes, Play/Pause submits',
         soloActive && rackOpen && rackNav && placedA && undone && submitted);
      restore();

      // 11) Real match boot + phone pad: seat claim, tap-to-place, occupied cursor, recallAll, profiles
      const sent: { slot: number; m: any }[] = [], realSend = CouchKit.sendToPad, realHost = CouchKit.hostProfile;
      CouchKit.sendToPad = (slot, m) => { sent.push({ slot, m }); return true; };
      try {
        bootMatch();
        ok('Boot deals a real match: Host human + three bots, full racks, cursor on the star',
          players.length === 4 && !players[0].isBot && players.slice(1).every(p => p.isBot) &&
          players.every(p => p.rack.length === 7) && !lockedCount && !pending.length && cur === 0 &&
          cursor.r === center().r && cursor.c === center().c && phase === 'play');
        players[0].rack = mkRack('COUCHES'.split(''));
        const tokA = 'cd'.repeat(16), tokB = 'ef'.repeat(16);
        handlePad(5, { t: 'm', token: tokA, a: 'sync' });
        const synced = sent.filter(x => x.slot === 5 && x.m.t === 'sync').pop();
        ok('First phone claims Host seat and receives a 7-tile rack', players[0].slot === 5 && players[0].token === tokA &&
          !!synced && synced.m.yourTurn && synced.m.rack.length === 7 && synced.m.cursorStar && synced.m.cursorOpen);
        handlePad(5, { t: 'm', token: tokA, a: 'place', i: 0 });
        ok('Phone tap places a tile at an empty cursor', pending.length === 1 && pending[0].r === 7 && pending[0].c === 7 &&
          players[0].rack.length === 6 && cursor.c === 8);
        setCell(7, 8, { l: 'A', v: 1, blank: false });
        const pickId = tileIds.get(players[0].rack[3]), pickTile = players[0].rack[3];
        handlePad(5, { t: 'm', token: tokA, a: 'place', i: 0, id: pickId });
        handlePad(5, { t: 'm', token: tokA, a: 'place', i: 0, id: pickId });
        ok('Placement by tile id ignores a stale double tap', pending.length === 2 && pending[1].rackTile === pickTile);
        ok('Occupied cursor auto-advances to the next empty square', pending.length === 2 && pending[1].r === 7 && pending[1].c === 9);
        board.delete(idx(7, 8)); touchBoard();
        handlePad(5, { t: 'm', token: tokA, a: 'recallAll' });
        ok('recallAll returns every staged tile to the rack', !pending.length && players[0].rack.length === 7 &&
          cursor.r === 7 && cursor.c === 7);
        setCell(7, 14, { l: 'A', v: 1, blank: false });
        cursor = { r: 7, c: 14 }; dir = 0; sent.length = 0;
        handlePad(5, { t: 'm', token: tokA, a: 'place', i: 0 });
        ok('Full line sends an inline phone hint instead of failing silently', !pending.length && players[0].rack.length === 7 &&
          sent.some(x => x.slot === 5 && x.m.t === 'hint' && /empty square/.test(x.m.text)) &&
          sent.some(x => x.slot === 5 && x.m.t === 'sync' && x.m.cursorOpen === false));
        board.delete(idx(7, 14)); touchBoard(); cursor = center();
        onPadProfileUpdate(5, { name: 'Zed', emoji: '🦊', avatarImage: null });
        CouchKit.hostProfile = () => ({ name: 'GameCenter', photo: '', avatarImage: null });
        applyHostProfile();
        ok('onPadProfile matches the seat by slot; host profile never overrides a phone seat',
          players[0].name === 'Zed' && players[0].emoji === '🦊' && players.slice(1).every(p => !p.emoji));
        handlePad(5, { t: 'm', token: tokA, a: 'pass' });
        ok('Solo phone: passing hands the turn to a bot that plays automatically', cur === 1 && botControlled(players[1]) && botTimer !== null);
        const stuckRack = mkRack('BCDFGHJ'.split('')), bagBeforeSwap = bag.length;
        players[1].rack = stuckRack.slice();
        botMove();
        ok('A bot with no legal opening swaps its rack instead of ending the match',
          phase === 'play' && cur === 2 && passes === 1 && players[1].rack.length === 7 && bag.length === bagBeforeSwap &&
          !players[1].rack.every(t => stuckRack.includes(t)) && /swapped 7/.test(log[0]));
        cur = 1; players[1].rack = mkRack('BCDFGHJ'.split('')); bag = bag.slice(0, 5);
        botMove();
        ok('Two passes no longer end a four-seat match', phase === 'play' && passes === 2 && cur === 2);
        cur = 1; botTimer = null;
        handlePad(6, { t: 'm', token: tokB, a: 'sync' });
        ok('Second phone replaces the first bot seat', players[1].slot === 6 && !players[1].isBot && players[1].token === tokB &&
          botTimer === null && players[2].isBot && players[3].isBot);
      } finally {
        CouchKit.sendToPad = realSend; CouchKit.hostProfile = realHost;
      }
      restore();

      // 12) Drag-and-drop phone board: live boardCells/bounds, placeAt, movePending, cursor taps (Classic + Infinite)
      const sent2: { slot: number; m: any }[] = [], realSend2 = CouchKit.sendToPad;
      CouchKit.sendToPad = (slot, m) => { sent2.push({ slot, m }); return true; };
      try {
        bootMatch();
        players[0].rack = mkRack('COUCHES'.split(''));
        const tokD = '12'.repeat(16), pm = (m: Partial<IncomingPadMessage>) => handlePad(7, Object.assign({ t: 'm', token: tokD }, m));
        const lastSync = (): any => (sent2.filter(x => x.slot === 7 && x.m.t === 'sync').pop() || { m: {} }).m;
        pm({ a: 'sync' });
        let m = lastSync();
        ok('Phone sync carries Classic bounds and an empty live board', m.infinite === false && m.bounds.minR === 0 && m.bounds.maxR === 14 &&
          m.bounds.minC === 0 && m.bounds.maxC === 14 && Array.isArray(m.boardCells) && m.boardCells.length === 0);
        const rackIds: number[] = m.rack.map((t: { id: number }) => t.id), idC = rackIds[0];
        pm({ a: 'placeAt', r: 7, c: 7, id: idC });
        ok('placeAt drops the dragged rack tile on H8 and moves the TV cursor there', pending.length === 1 && pending[0].r === 7 &&
          pending[0].c === 7 && pending[0].l === 'C' && players[0].rack.length === 6 && cursor.r === 7 && cursor.c === 7);
        m = lastSync();
        ok('boardCells mirrors a staged tile with its rack id', m.boardCells.length === 1 && m.boardCells[0].join() === [7, 7, 'C', 3, 0, 1, idC].join());
        sent2.length = 0;
        pm({ a: 'placeAt', r: 7, c: 7, id: rackIds[1] });
        pm({ a: 'placeAt', r: 15, c: 3, id: rackIds[1] });
        pm({ a: 'placeAt', r: 'x', c: 3, id: rackIds[1] });
        pm({ a: 'placeAt', r: 2, c: 2, id: 99999 });
        ok('placeAt ignores occupied, off-board, malformed and stale drops but still syncs the phone', pending.length === 1 &&
          players[0].rack.length === 6 && sent2.some(x => x.slot === 7 && x.m.t === 'sync') &&
          sent2.some(x => x.slot === 7 && x.m.t === 'hint' && /taken/.test(x.m.text)));
        pm({ a: 'placeAt', r: 7, c: 8, i: 0 });
        ok('placeAt falls back to the rack index when no id is sent', pending.length === 2 && pending[1].r === 7 && pending[1].c === 8 && pending[1].l === 'O');
        pm({ a: 'movePending', id: idC, r: 9, c: 4 });
        const slid = pending.length === 2 && pending[0].r === 9 && pending[0].c === 4 && cursor.r === 9 && cursor.c === 4 && players[0].rack.length === 5;
        pm({ a: 'movePending', id: idC, r: 7, c: 8 });
        pm({ a: 'movePending', id: 4242, r: 1, c: 1 });
        ok('movePending slides a staged tile to a free square and refuses occupied squares or unknown ids', slid && pending[0].r === 9 && pending[0].c === 4);
        pm({ a: 'movePending', id: idC, r: 7, c: 7 });
        rackIds.slice(2).forEach((id, k) => pm({ a: 'placeAt', r: 7, c: 9 + k, id }));
        m = lastSync();
        ok('Live preview follows dragged tiles (COUCHES)', m.preview.valid && m.preview.words[0] === 'COUCHES' && m.boardCells.length === 7 &&
          m.boardCells.every((cl: BoardCellTuple) => cl[5] === 1 && typeof cl[6] === 'number'));
        pm({ a: 'play' });
        m = lastSync();
        ok('PLAY after drag-and-drop commits and scores on the TV', lockedCount === 7 && players[0].score > 50 && lastPlay && lastPlay.text === 'COUCHES' &&
          m.boardCells.length === 7 && m.boardCells.every((cl: BoardCellTuple) => cl[5] === 0 && cl[6] === null));
        cur = 0; botTimer = null;
        players[0].rack.unshift({ l: '?', v: 0, blank: true });
        pm({ a: 'sync' });
        const blankId: number = lastSync().rack[0].id;
        pm({ a: 'placeAt', r: 8, c: 7, id: blankId });
        const noLetter = !pending.length;
        pm({ a: 'placeAt', r: 8, c: 7, id: blankId, letter: 'z' });
        ok('Blank drops need a letter and stage as a zero-point tile', noLetter && pending.length === 1 && pending[0].l === 'Z' && pending[0].v === 0 &&
          pending[0].blank && lastSync().boardCells.some((cl: BoardCellTuple) => cl[0] === 8 && cl[1] === 7 && cl[4] === 1 && cl[5] === 1));
        pm({ a: 'undo', id: blankId });
        pm({ a: 'cursor', r: 3, c: 11 });
        const aimed = cursor.r === 3 && cursor.c === 11;
        pm({ a: 'cursor', r: 20, c: 1 });
        ok('Tapping a phone square aims the TV cursor (and rejects off-board taps)', aimed && cursor.r === 3 && cursor.c === 11);
        for (let r = 0; r < N; r++) for (let c = 0; c < N; c++) if (board.size < 100 && (r * 7 + c) % 2 === 0 && !at(r, c)) setCell(r, c, { l: 'Q', v: 10, blank: false });
        pm({ a: 'sync' });
        const bytes = JSON.stringify({ t: 'm', d: lastSync() }).length;
        ok('Full 100-tile Classic board syncs in under 4 KB', board.size === 100 && bytes < 4096, board.size + ' tiles, ' + bytes + ' bytes');

        settings.mode = 'Endless'; newGame(); cur = 0; botTimer = null;
        players[0].rack = mkRack('ATESIRN'.split(''));
        pm({ a: 'sync' });
        m = lastSync();
        ok('Infinite sync starts with a 15x15 window around the origin', m.infinite === true && m.bounds.minR === -7 && m.bounds.maxR === 7 &&
          m.bounds.minC === -7 && m.bounds.maxC === 7 && m.boardCells.length === 0);
        const ids: number[] = m.rack.map((t: { id: number }) => t.id);
        pm({ a: 'placeAt', r: 0, c: 0, id: ids[0] });
        pm({ a: 'placeAt', r: 0, c: 1, id: ids[1] });
        pm({ a: 'placeAt', r: -30, c: 41, id: ids[2] });
        m = lastSync();
        ok('Infinite placeAt accepts any integer square and the TV cursor follows', pending.length === 3 && pending[2].r === -30 && pending[2].c === 41 &&
          cursor.r === -30 && cursor.c === 41 && m.bounds.minR === -35 && m.bounds.maxC === 46 && m.bounds.maxR === 7 && m.bounds.minC === -7);
        pm({ a: 'movePending', id: ids[2], r: 0, c: 2 });
        m = lastSync();
        ok('Infinite movePending pulls a stray tile home and bounds shrink back', pending[2].r === 0 && pending[2].c === 2 && m.bounds.minR === -7 &&
          m.bounds.maxC === 7 && m.preview.valid && m.preview.words[0] === 'ATE');
        pm({ a: 'play' });
        m = lastSync();
        ok('Infinite drag-and-drop play locks tiles into boardCells with padded bounds', lockedCount === 3 && m.boardCells.length === 3 &&
          m.boardCells.every((cl: BoardCellTuple) => cl[5] === 0) && m.bounds.minR === -7 && m.bounds.maxC === 7);
      } finally {
        CouchKit.sendToPad = realSend2;
      }
      restore();

      // 13) Bots: Off (humans only), auto-fading draft callout, ambient screensaver
      const sent3: { slot: number; m: any }[] = [], realSend3 = CouchKit.sendToPad;
      CouchKit.sendToPad = (slot, m) => { sent3.push({ slot, m }); return true; };
      try {
        bootMatch();
        openSetup(); selectSetting('skill', 'Off'); applySetup();
        ok('Bots: Off clears every bot seat and leaves the Host seat to play', players.length === 1 && !players[0].isBot &&
          cur === 0 && botTimer === null && openSeats() === 3 && phase === 'play' && !players[1] && seatActions(1)[0].id === 'addbot');
        const tokH = '34'.repeat(16), tokI = '56'.repeat(16);
        handlePad(8, { t: 'm', token: tokH, a: 'sync' });
        handlePad(9, { t: 'm', token: tokI, a: 'sync' });
        ok('Phones join straight into open human seats with full racks', players.length === 2 && players[0].slot === 8 &&
          players[1].slot === 9 && !players[1].isBot && players[1].rack.length === 7 && openSeats() === 2);
        handlePad(8, { t: 'm', token: tokH, a: 'pass' });
        ok('Humans-only turns rotate between phones with no bot timer', cur === 1 && botTimer === null && players.every(p => !botControlled(p)));
        openSetup(); selectSetting('skill', 'Club'); applySetup();
        ok('Turning bots back on refills open seats (Ada, Milo) with dealt racks', players.length === 4 && players[2].name === 'Ada' &&
          players[3].name === 'Milo' && players.slice(2).every(p => p.isBot && p.rack.length === 7) && players[1].slot === 9);
        settings.skill = 'Off'; bootMatch();
        ok('A new match with Bots: Off deals a humans-only table', players.length === 1 && players[0].rack.length === 7 && bag.length === 93);
        players.push(mkPlayer('Ada', true, 0, []));
        newGame();
        ok('Rematch with Bots: Off drops stray bot seats', players.length === 1 && cur === 0);
        players[0].score = 40; endGame();
        let soloOk = true;
        try { drawGameOver(); } catch (_e) { soloOk = false; }
        ok('Solo humans-only finale settles and renders', phase === 'over' && soloOk && /Final score/.test(toastMsg));
        settings.skill = 'Club'; bootMatch(); cur = 0; botTimer = null;
        players[0].rack = mkRack('COUCHES'.split(''));
        frameTime = 5000;
        placeAt(players[0].rack, 0, 7, 7); placeAt(players[0].rack, 0, 7, 8);
        activeCallout(5000);
        const shown = activeCallout(5200), fading = activeCallout(7350), gone = activeCallout(7520);
        ok('Draft callout holds, fades and hides 2.5s after the last edit', !!shown && shown.alpha === 1 && !!fading &&
          fading.alpha > 0 && fading.alpha < 1 && gone === null, fading ? fading.alpha.toFixed(2) : 'none');
        frameTime = 9000; undoTile();
        activeCallout(9000);
        const back = activeCallout(9200);
        ok('Undoing a tile brings the draft callout back', !!back && back.alpha === 1 && pending.length === 1);
        recallPending(); pending = [];
        const playTiles = lay('AT', 7, 7, true);
        frameTime = 10000; commitPlay(evaluate(playTiles, 0, true), playTiles);
        ok('Post-play callout still fades out after about 3 seconds', !!activeCallout(12800) && activeCallout(13010) === null);
        cur = 0; botTimer = null; overlay = null; draft = null; settings.screensaver = '3m';
        lastActivityAt = 20000; frameTime = 20000;
        tickSaver(20000 + 179000, 0.016);
        const early = saver.on;
        tickSaver(20000 + 181000, 0.016);
        const entered = saver.on && saver.stops.length >= 1;
        for (let i = 1; i <= 40; i++) tickSaver(201000 + i * 16, 0.016);
        const full = saver.k === 1, zoom = saver.zoom >= 1.45 && saver.zoom <= 1.65;
        frameTime = 202000; const before = { ...cursor };
        handleKey('ArrowUp');
        ok('Screensaver starts after the idle window, zooms in and the first remote press only wakes it', !early && entered && full && zoom &&
          !saver.on && cursor.r === before.r && cursor.c === before.c);
        for (let i = 1; i <= 20; i++) tickSaver(202000 + i * 16, 0.016);
        ok('Waking glides back to gameplay in about 0.3s', saver.k === 0);
        setCell(2, 2, { l: 'Q', v: 10, blank: false }); setCell(2, 3, { l: 'I', v: 1, blank: false });
        startSaver(300000, true);
        const firstTarget = { ...saver.target! };
        tickSaver(300000 + SAVER_GLIDE + SAVER_DWELL + 10, 0.016);
        tickSaver(300000 + SAVER_GLIDE + SAVER_DWELL + 10 + SAVER_GLIDE, 0.016);
        ok('Tour glides on to the next word cluster after lingering', saver.on && !!saver.target && !!saver.focus &&
          (saver.target.r !== firstTarget.r || saver.target.c !== firstTarget.c) &&
          Math.abs(saver.focus.r - saver.target.r) < 0.01);
        frameTime = 310000;
        handlePad(10, { t: 'm', token: '78'.repeat(16), a: 'ping' });
        const pingKeeps = saver.on;
        handlePad(10, { t: 'm', token: '78'.repeat(16), a: 'sync' });
        ok('Phone input (not keep-alive pings) wakes the screensaver', pingKeeps && !saver.on && lastActivityAt === 310000);
        settings.screensaver = 'Off'; lastActivityAt = 1; tickSaver(900000, 0.016);
        const offOk = !saver.on;
        settings.screensaver = '5m'; overlay = { kind: 'qr' }; tickSaver(900000, 0.016);
        const modalOk = !saver.on; overlay = null;
        ok('Screensaver respects Off and never covers an open modal', offOk && modalOk);
      } finally {
        CouchKit.sendToPad = realSend3;
      }
      restore();

      // 14) Seat occupancy: a rack reaches only the phone it was dealt to. The stand-in pad server
      // delivers a guarded send only while the named occupant still holds the slot.
      const got: { slot: number; m: any; to: number }[] = [];
      const holder: Record<number, number> = {};
      const realSend4 = CouchKit.sendToPad;
      CouchKit.sendToPad = (slot, m, opts) => {
        if (opts && 'occupant' in opts && !(typeof opts.occupant === 'number' && opts.occupant > 0 && holder[slot] === opts.occupant)) return false;
        got.push({ slot, m, to: holder[slot] || 0 }); return true;
      };
      try {
        bootMatch(); settings.tvRack = 'Auto';
        const tokA = 'a1'.repeat(16), tokB = 'b2'.repeat(16), tokZ = 'c3'.repeat(16);
        const say = (slot: number, m: Partial<IncomingPadMessage>): void =>
          handlePad(slot, Object.assign({ t: 'm' }, m) as IncomingPadMessage, '', holder[slot] || 0);
        const racks = (to: number): number[][] =>
          got.filter(x => x.to === to && x.m.t === 'sync' && x.m.rack).map(x => (x.m.rack as { id: number }[]).map(t => t.id));
        const owns = (p: Player) => {
          const ids = new Set(p.rack.map(tileId));
          return (rack: number[]): boolean => rack.length === ids.size && rack.every(id => ids.has(id));
        };
        const leaks = (to: number, p: Player): boolean => {
          const ids = new Set(p.rack.map(tileId));
          return racks(to).some(rack => rack.some(id => ids.has(id)));
        };
        holder[1] = 11; say(1, { token: tokA, a: 'sync' });
        const A = players[0], hand = A.rack.slice();
        ok('A phone seat is bound to its occupant and receives its rack', A.slot === 1 && A.occupant === 11 && A.token === tokA && A.phone &&
          racks(11).length > 0 && racks(11).every(owns(A)));

        got.length = 0;
        say(1, { a: 'sync' }); say(1, { a: 'pass' });
        ok('Tokenless sync and moves are refused on a token seat', !got.length && cur === 0 && A.slot === 1);

        onPadDisconnect({ slot: 1, occupant: 11, reserved: true });
        syncAllPads();
        const cleared = A.slot === null && !got.length && !tvRackActive() && seatStatus(A) === 'ON PHONE';
        say(1, { token: tokA, a: 'sync' });
        ok('Disconnect clears the slot binding; token reconnect restores the same rack', cleared && A.slot === 1 && A.occupant === 11 &&
          A.rack.length === 7 && A.rack.every((t, i) => t === hand[i]) && racks(11).length === 1 && racks(11).every(owns(A)));

        got.length = 0; holder[1] = 12;
        syncAllPads();
        ok('A stale binding sends nothing to the phone that now holds the slot', !got.length);
        say(1, { a: 'pass' }); say(1, { a: 'sync' });
        const B = players.find(p => p.slot === 1);
        ok('Stranger on a reused slot joins as a new player without the previous rack', A.slot === null && A.occupant === 0 && cur === 0 &&
          !!B && B !== A && B.occupant === 12 && racks(12).length > 0 && racks(12).every(owns(B)) && !leaks(12, A));

        got.length = 0; holder[3] = 31; say(3, { token: tokA, a: 'sync' });
        ok('The token reclaims the seat from another slot', A.slot === 3 && A.occupant === 31 && racks(31).length > 0 &&
          racks(31).every(owns(A)) && !leaks(12, A) && A.rack.every((t, i) => t === hand[i]));

        onPadReplaced({ slot: 3, occupant: 32, previousOccupant: 31 }); holder[3] = 32; got.length = 0;
        syncAllPads(); say(3, { a: 'pass' }); say(3, { token: tokB, a: 'sync' });
        const C = players.find(p => p.token === tokB);
        ok('A replaced seat lets go before the new phone can read or play it', A.slot === null && A.token === tokA && cur === 0 &&
          !!C && C !== A && C.slot === 3 && !leaks(32, A) && racks(32).every(owns(C)) && !tvRackActive());

        startMatch([
          { index: 0, kind: 'human', name: 'Zoe', color: '#e4be73', avatar: null, ready: true, remote: true, slot: 2, occupant: 21 },
          { index: 1, kind: 'bot', name: 'Ada', color: '#8ac6d1', avatar: null, ready: true, remote: false, slot: -1, occupant: 0 },
        ], {});
        const Z = players[0];
        holder[2] = 21; got.length = 0; syncAllPads();
        const seated = Z.slot === 2 && Z.occupant === 21 && Z.phone && !Z.token && racks(21).length === 1 && racks(21).every(owns(Z));
        onPadDisconnect({ slot: 2, occupant: 21, reserved: true });
        const held = Z.slot === null && Z.occupant === 21;
        got.length = 0; onPadConnect({ slot: 2, occupant: 21, previousOccupant: 21, replaced: false });
        const back = Z.slot === 2 && racks(21).length === 1 && racks(21).every(owns(Z));
        say(2, { token: tokZ, a: 'ping' });
        ok('A lobby seat follows its occupant through a reconnect and adopts its first token', seated && held && back && Z.token === tokZ);

        onPadDisconnect({ slot: 2, occupant: 21, reserved: false }); holder[2] = 22; got.length = 0;
        onPadConnect({ slot: 2, occupant: 22, previousOccupant: 21, replaced: false });
        say(2, { a: 'sync' });
        ok('A lobby seat is never handed to another occupant', Z.slot === null && Z.occupant === 0 && !leaks(22, Z) &&
          players.find(p => p.slot === 2) !== Z && !tvRackActive());
      } finally {
        CouchKit.sendToPad = realSend4;
      }
    } catch (e) {
      const err = e as { message?: string; stack?: string } | null;
      results.push('FAIL selftest exception - ' + (err && err.message) + (err && err.stack ? ' @ ' + String(err.stack).split('\n')[0] : ''));
      failures++;
    }
    restore();
    for (const line of results) console.log('[selftest] ' + line);
    console.log('[selftest] ' + (failures ? 'FAILED (' + failures + ')' : 'OK') + ', ' + results.length + ' checks');
    return failures === 0;
  }

  // Gated verification scenes (CouchKit.__scene): stage a state through the real input paths.
  function applyScene(name: string): void {
    if (name === 'infinite') seedInfinite();
    else if (name === 'qr') handleKey('PlayPause');
    else if (name === 'seat') { focus = { area: 'rail', rail: 3 }; handleKey('Enter'); }
    else if (name === 'callout') { playWord(); toastT = 0; }
    else if (name === 'pan') { seedInfinite(); handleKey('Enter'); handleKey('Enter'); handleKey('Enter'); handleKey('ArrowDown'); handleKey('ArrowDown'); handleKey('ArrowLeft'); }
    else if (name === 'setup') { openSetup(); settingRow = 2; selectSetting('mode', 'Infinite 500'); }
    else if (name === 'setup-bots') { openSetup(); settingRow = 4; selectSetting('skill', 'Off'); }
    else if (name === 'humans') {
      bootMatch(); openSetup(); selectSetting('skill', 'Off'); applySetup();
      handlePad(3, { t: 'm', token: '77'.repeat(16), a: 'sync' });
      handlePad(4, { t: 'm', token: '88'.repeat(16), a: 'sync' });
      toastT = 0;
    }
    else if (name === 'timer') { settings.timer = '60s'; remaining = 42; }
    else if (name === 'draft-faded') { activeCallout(frameTime); draftCalloutAt = -1e6; }
    else if (name === 'screensaver') { recallPending(); settings.screensaver = '3m'; startSaver(frameTime, true); }
    else if (name === 'screensaver-infinite') { seedInfinite(); settings.screensaver = '3m'; startSaver(frameTime, true); }
    else if (name === 'infinite-draft') {
      seedInfinite(); cursor = { r: 1, c: 1 }; dir = 1;
      for (const l of 'NARE') placeByKey(l);
    }
  }

  // ---- Main loop ----
  // Self-tests and verification scenes run against the seeded classic tableau; normal boot opens the lobby.
  const debugHooks = CouchKit as CouchKitAPI & CouchKitDebugHooks;
  const bootScene = typeof debugHooks.__scene === 'string' ? debugHooks.__scene : null;
  padUrlText = CouchKit.padUrl() || '';
  if (debugHooks.__selftest === true || bootScene) { seed(); paintBackdrop(); }
  if (debugHooks.__selftest === true) {
    try { runSelfTest(); } catch (e) { console.log('[selftest] FAIL exception - ' + (e instanceof Error ? e.message : String(e))); }
  }
  if (bootScene) {
    try { applyScene(bootScene); } catch (e) { console.log('[scene] FAIL ' + (e instanceof Error ? e.message : String(e))); }
  } else if (debugHooks.__selftest === true) {
    bootMatch();
  } else {
    openLobby();
  }
  applyHostProfile();
  syncMenuExit();

  CouchKit.setPadHTML(`<!doctype html><html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1,maximum-scale=1,minimum-scale=1,viewport-fit=cover,user-scalable=no"><meta name="theme-color" content="#140d09"><meta name="apple-mobile-web-app-capable" content="yes"><title>Couch Words</title>
<style>
:root{${Object.entries(activeTheme.phone).map(([key,value]) => "--"+key+":"+value).join(";")}}
*{box-sizing:border-box;-webkit-tap-highlight-color:transparent}
html,body{height:100%;margin:0;overflow:hidden;overscroll-behavior:none;position:fixed;inset:0;width:100%}
body{background:radial-gradient(130% 60% at 50% -12%,var(--walnut) 0%,var(--felt) 58%,var(--espresso) 100%) fixed;color:var(--ink);font:500 15px/1.25 -apple-system,BlinkMacSystemFont,"SF Pro Text",system-ui,sans-serif;-webkit-user-select:none;user-select:none;-webkit-touch-callout:none;touch-action:none;-webkit-text-size-adjust:100%}
#app{height:100vh;height:100dvh;display:flex;flex-direction:column;gap:6px;padding:max(8px,env(safe-area-inset-top)) max(12px,env(safe-area-inset-right)) max(10px,env(safe-area-inset-bottom)) max(12px,env(safe-area-inset-left))}
button{font:inherit;color:inherit;touch-action:manipulation;cursor:pointer;-webkit-appearance:none;appearance:none;margin:0}
button:disabled{cursor:default}
[hidden]{display:none!important}
svg{width:20px;height:20px;fill:none;stroke:currentColor;stroke-width:2.2;stroke-linecap:round;stroke-linejoin:round;flex:none;pointer-events:none}
header{display:flex;align-items:center;gap:6px;min-height:48px;flex:none}
.me{display:flex;align-items:center;gap:7px;min-width:0;flex:0 1 auto;max-width:44%;height:38px;padding:0 11px 0 3px;border-radius:999px;background:linear-gradient(180deg,var(--walnutLight),var(--walnut));border:1px solid var(--walnutEdge);box-shadow:inset 0 1px 0 rgba(255,230,190,.14),0 2px 6px rgba(0,0,0,.35)}
.me:active{transform:scale(.97)}
.av{width:30px;height:30px;border-radius:50%;display:grid;place-items:center;flex:none;overflow:hidden;background:radial-gradient(circle at 35% 30%,var(--brassLight),var(--brass) 55%,var(--brassDark));color:var(--brassInk);font:800 14px/1 system-ui;box-shadow:0 0 0 2px rgba(20,13,9,.65)}
.av img{width:100%;height:100%;object-fit:cover;display:block}
.av.emoji{font-size:18px;background:var(--espresso);box-shadow:0 0 0 1.5px var(--brass)}
.av.big{width:72px;height:72px;font-size:30px}.av.big.emoji{font-size:40px}
#name{font-weight:700;font-size:14px;white-space:nowrap;overflow:hidden;text-overflow:ellipsis}
.turn{height:28px;display:inline-flex;align-items:center;padding:0 11px;border-radius:999px;font:800 11px/1 system-ui;letter-spacing:.08em;white-space:nowrap;min-width:0;overflow:hidden;text-overflow:ellipsis;background:rgba(255,236,205,.07);color:var(--muted);border:1px solid rgba(255,236,205,.12)}
.turn.mine{background:linear-gradient(180deg,var(--brassLight),var(--brass));color:var(--brassInk);border-color:var(--brassLight);animation:glow 2.4s ease-in-out infinite}
.turn.away{background:#FEF3C7;color:#78350F;border-color:#D97706}
.turn.alert{background:#FDE8E8;color:#8B1A1A;border-color:#DC2626}
@keyframes glow{0%,100%{box-shadow:0 0 8px var(--brassGlow)}50%{box-shadow:0 0 20px var(--brassGlow)}}
.turn.mine.nudge{animation:nudge 1.2s cubic-bezier(.22,1,.36,1)}
@keyframes nudge{0%{box-shadow:0 0 0 0 rgba(243,220,159,.7);transform:scale(1)}30%{box-shadow:0 0 0 6px rgba(243,220,159,.16),0 0 26px var(--brassGlow);transform:scale(1.06)}100%{box-shadow:0 0 0 12px rgba(243,220,159,0),0 0 8px var(--brassGlow);transform:scale(1)}}
.hright{display:flex;align-items:center;gap:8px;margin-left:auto;flex:none}
.icon{width:44px;height:44px;display:grid;place-items:center;flex:none;padding:0;border-radius:12px;background:#EFE7DC;border:1.5px solid #B8A48C;color:#2B1E12}
.icon svg{width:22px;height:22px;stroke-width:2.4}
.icon:active{background:#DDD1BD;border-color:#8A7659;transform:scale(.94)}
.icon:focus-visible{outline:3px solid #8B6A2E;outline-offset:2px}
#meta{display:flex;align-items:center;gap:8px;min-height:30px;flex:none;font-size:12px;color:var(--ink)}
.pts{display:inline-flex;align-items:center;height:26px;padding:0 10px;border-radius:999px;background:#EFE7DC;border:1px solid #C8B8A2;color:#2B1E12;font:800 12px/1 system-ui;letter-spacing:.06em;white-space:nowrap;font-variant-numeric:tabular-nums;flex:none}
.bag{display:inline-flex;align-items:center;gap:5px;height:26px;padding:0 10px 0 8px;border-radius:999px;background:#EFE7DC;border:1px solid #C8B8A2;font:800 12px/1 system-ui;color:#2B1E12;font-variant-numeric:tabular-nums;flex:none}
.bag svg{width:14px;height:14px;color:#8B6A2E;stroke-width:2.4}
#metaText{flex:1;min-width:0;white-space:nowrap;overflow:hidden;text-overflow:ellipsis}
.mini{height:26px;padding:0 10px;border-radius:999px;flex:none;font:700 11px/1 system-ui;letter-spacing:.04em;background:#EFE7DC;border:1px solid #B8A48C;color:#2B1E12}
.mini.back{background:var(--brass);color:var(--brassInk);border-color:var(--brassLight)}
#lookupDlg{color:#2B1E12;background:#FBF7EF;border:1.5px solid #B8A48C;border-radius:16px;width:min(92vw,400px);padding:18px}
#lookupDlg::backdrop{background:rgba(8,5,3,.72)}
#lookupDlg h2{margin:0 0 12px;font:800 13px system-ui;letter-spacing:.16em;text-transform:uppercase;color:#2B1E12}
#lookupForm{display:flex;gap:8px;align-items:stretch}
#lookupInput{flex:1;min-width:0;font:700 18px/1.2 system-ui;color:#2B1E12;background:#FFFFFF;border:1.5px solid #B8A48C;border-radius:10px;padding:10px 12px;text-transform:uppercase;letter-spacing:.08em}
#lookupInput:focus{outline:2px solid #2B1E12;outline-offset:1px;border-color:#2B1E12}
#lookupCheck{height:46px;padding:0 18px;border-radius:10px;border:1.5px solid #2A1C10;background:#3B2818;color:#FFFFFF;font:800 14px system-ui;letter-spacing:.06em;cursor:pointer}
#lookupCheck:active{transform:scale(.97);background:#2A1C10}
#lookupResult{margin-top:12px;padding:10px 14px;border-radius:10px;font:800 13px/1.3 system-ui;letter-spacing:.04em}
#lookupResult:empty{display:none}
#lookupResult.good{background:#DCFCE7;border:1.5px solid #16A34A;color:#14532D}
#lookupResult.bad{background:#FDE8E8;border:1.5px solid #DC2626;color:#8B1A1A}
#lookupHistory{list-style:none;padding:0;margin:12px 0 0;max-height:34vh;overflow:auto}
#lookupHistory:empty{display:none}
#lookupHistory li{padding:8px 12px;border-radius:9px;margin-bottom:5px;font:700 12px/1.3 system-ui;letter-spacing:.03em;border:1.5px solid transparent}
#lookupHistory li.good{background:#DCFCE7;border-color:#16A34A;color:#14532D}
#lookupHistory li.bad{background:#FDE8E8;border-color:#DC2626;color:#8B1A1A}
#lookupDlg .dbtns button{min-height:44px;border-radius:12px;border:1.5px solid #B8A48C;background:#EFE7DC;color:#2B1E12;font:700 14px system-ui}
#lookupDlg .dbtns button.primary{background:#3B2818;color:#FFFFFF;border-color:#2A1C10}
#banner{flex:none;border-radius:14px;padding:9px 11px;display:flex;flex-direction:column;gap:7px;background:linear-gradient(180deg,rgba(216,179,106,.17),rgba(216,179,106,.05));border:1px solid rgba(216,179,106,.45)}
#bannerText{font-weight:700;font-size:14px}
#standings{display:flex;gap:6px}
#standings:empty,#highlights:empty{display:none}
.st{flex:1;min-width:0;border-radius:10px;padding:6px 4px;text-align:center;background:rgba(0,0,0,.25);font-size:11px;color:var(--muted);white-space:nowrap;overflow:hidden;text-overflow:ellipsis}
.st b{display:block;font:800 16px system-ui;color:var(--ink)}
.st.lead{outline:1.5px solid var(--brass)}.st.lead b{color:var(--brassLight)}
#highlights{display:flex;gap:6px;overflow-x:auto;scrollbar-width:none}
#highlights button{flex:none;min-height:34px;padding:0 10px;border-radius:999px;border:1px solid var(--walnutEdge);background:var(--walnut);font:700 12px system-ui}
.brow{display:flex;gap:8px}
.brow:not(:has(>:not([hidden]))){display:none}
.brow button{flex:1;min-height:40px;border-radius:11px;border:1px solid var(--walnutEdge);background:var(--walnut);font:700 13px system-ui;letter-spacing:.04em;padding:0 10px}
.brow button.primary{background:linear-gradient(180deg,var(--brassLight),var(--brass));color:var(--brassInk);border-color:var(--brassLight);box-shadow:0 0 12px var(--brassGlow)}
#stage{position:relative;flex:1 1 0;min-height:0;max-height:calc(100vw + 56px);margin-top:auto;touch-action:none;overscroll-behavior:none}
#board{position:absolute;left:0;top:0;width:100%;height:100%;display:block;touch-action:none}
#zoom{position:absolute;display:flex;gap:4px;padding:4px;border-radius:999px;background:rgba(36,24,14,.92);border:1px solid rgba(255,255,255,.22);-webkit-backdrop-filter:blur(6px);backdrop-filter:blur(6px);opacity:1;transition:opacity .15s;box-shadow:0 3px 10px rgba(0,0,0,.4)}
#zoom button{width:40px;height:36px;padding:0;border:0;border-radius:999px;background:rgba(255,248,238,.1);color:#FFF8EE;font:800 18px/1 system-ui}
#zoom button#zfit{width:auto;padding:0 12px;border-radius:999px;font:800 11px/1 system-ui;letter-spacing:.1em}
#zoom button:disabled{opacity:.4}
#zoom button:active:not(:disabled){background:rgba(255,248,238,.28)}
body.dragging #zoom{opacity:0;pointer-events:none}
#tip{position:fixed;left:0;top:0;z-index:31;pointer-events:none;padding:4px 9px;border-radius:999px;white-space:nowrap;background:rgba(20,13,9,.9);border:1px solid var(--brass);color:var(--brassLight);font:800 12px/1 system-ui;letter-spacing:.05em;box-shadow:0 4px 12px rgba(0,0,0,.5),0 0 10px var(--brassGlow)}
#strip{flex:none;min-height:34px;display:flex;align-items:center;justify-content:center;padding:6px 14px;border-radius:999px;background:#EFE7DC;border:1.5px solid #C8B8A2;color:#2B1E12;transition:border-color .2s,background .2s,color .2s;min-width:0}
#badge{min-width:0;font:700 12.5px/1.25 system-ui;letter-spacing:.03em;color:inherit;white-space:nowrap;overflow:hidden;text-overflow:ellipsis;text-align:center}
#strip.good{background:#DCFCE7;border-color:#16A34A;color:#14532D}
#strip.good #badge{color:inherit;font-weight:800;letter-spacing:.06em}
#strip.bad{background:#FDE8E8;border-color:#DC2626;color:#8B1A1A}
#strip.bad #badge{color:inherit;font-weight:800;letter-spacing:.04em}
#strip.warn{background:#FEF3C7;border-color:#D97706;color:#78350F}
#strip.warn #badge{color:inherit;font-weight:700}
#strip.shake{animation:shake .3s}
@keyframes shake{25%{transform:translateX(-4px)}75%{transform:translateX(4px)}}
#rack{flex:none;display:grid;grid-template-columns:repeat(7,minmax(0,1fr));gap:5px;padding:8px 6px 7px;border-radius:12px;touch-action:none;background:repeating-linear-gradient(2deg,transparent 0 5px,var(--rackGrain) 6px,transparent 7px),linear-gradient(var(--rackTop),var(--rackMiddle) 64%,var(--rackLip) 85%,var(--rackBottom));border:1px solid var(--rackEdge);border-bottom:7px solid var(--rackFoot);box-shadow:inset 0 -3px 1px var(--rackLight),0 6px 12px var(--rackShadow)}
.tile{position:relative;min-width:0;height:var(--tileH,52px);padding:0;border-radius:7px;touch-action:none;border:1px solid rgba(255,248,230,.75);border-bottom:4px solid var(--tileSide);color:var(--glyph);font:800 calc(var(--tileH,52px)*.52)/1 "Helvetica Neue",Helvetica,system-ui;background:repeating-linear-gradient(3deg,transparent 0 7px,var(--tileGrain) 8px,transparent 9px),linear-gradient(180deg,var(--tileA),var(--tileB) 62%,var(--tileC));box-shadow:inset 1px 1px 0 var(--tileLight),inset -1px -1px 0 var(--tileInset),0 3px 5px var(--tileShadow);transition:transform .14s ease,opacity .16s ease,box-shadow .12s ease}
.tile span{display:block;transform:translateY(-1px);pointer-events:none}
.tile em{position:absolute;right:4px;bottom:2px;font:800 10px/1 system-ui;font-style:normal;pointer-events:none}
.tile.press{transform:translateY(-3px) scale(.95);box-shadow:inset 1px 1px 0 var(--tileLight),0 1px 2px var(--tileShadow)}
.tile.tap{animation:tap .2s ease-out}
@keyframes tap{50%{filter:brightness(1.18)}}
.tile.reorder{transition:box-shadow .16s ease;z-index:3;outline:2px solid var(--brass);outline-offset:1px;box-shadow:inset 1px 1px 0 var(--tileLight),0 14px 20px rgba(0,0,0,.5),0 0 14px var(--brassGlow);will-change:transform}
.tile.slide{transition:transform 160ms cubic-bezier(0.22,1,0.36,1)}
.tile.settle{z-index:3;transition:transform 260ms cubic-bezier(.34,1.36,.64,1),box-shadow .22s ease}
.tile.lifted{opacity:.22;transform:scale(.88)}
.tile.sel{transform:translateY(-6px);outline:3px solid var(--brass);outline-offset:1px}
.tile.sent{opacity:.22;transform:translateY(-16px) scale(.88)}
.tile.blank{color:var(--blank)}
.tile.blank::after{content:"";position:absolute;inset:5px 5px 4px;border:1.5px dashed var(--brassDark);border-radius:4px;pointer-events:none}
.tile.off{filter:saturate(.8) brightness(.88)}
.tile.shuf{animation:shuf .28s ease}
@keyframes shuf{40%{transform:translateY(-8px) rotate(-4deg)}}
.tile.ghost{position:fixed;left:0;top:0;z-index:30;pointer-events:none;display:grid;place-items:center;transition:none;outline:2px solid var(--brassLight);outline-offset:1px;box-shadow:inset 1px 1px 0 var(--tileLight),0 16px 24px rgba(0,0,0,.55),0 0 18px var(--brassGlow);will-change:transform;opacity:.9}
.tile.ghost.home{transition:transform .18s ease-out,opacity .18s ease-out;opacity:.4}
#rackempty{grid-column:1/-1;align-self:center;text-align:center;color:var(--muted);font-size:13px;height:var(--tileH,52px);display:grid;place-items:center}
#play{flex:none;min-height:50px;border-radius:14px;font:800 16px/1 system-ui;letter-spacing:.1em;border:1.5px solid #B8A99A;background:#D6CEC3;color:#5C4E40;transition:transform .08s,background .15s,color .15s,border-color .15s}
#play.ready{background:#D6CEC3;color:#5C4E40;border-color:#B8A99A}
#play.on{background:linear-gradient(180deg,#4B3620,#3B2818 60%,#2A1C10);color:#FFFFFF;border-color:#2A1C10;box-shadow:0 2px 10px rgba(0,0,0,.35),inset 0 1px 0 rgba(255,255,255,.1)}
#play:disabled{background:#D6CEC3;color:#5C4E40;border-color:#B8A99A;opacity:1}
#play:active:not(:disabled){transform:scale(.985)}
#play:focus-visible{outline:3px solid #8B6A2E;outline-offset:2px}
footer{flex:none;display:grid;grid-template-columns:repeat(5,minmax(0,1fr));gap:6px}
footer button{min-height:46px;padding:0;border-radius:12px;display:flex;flex-direction:column;align-items:center;justify-content:center;gap:3px;background:#3B2818;border:1.5px solid #2A1C10;color:#FFFFFF;font:700 10px/1 system-ui;letter-spacing:.08em}
footer button svg{width:18px;height:18px;color:#FFFFFF;stroke-width:2.4}
footer button:active:not(:disabled){transform:scale(.95);background:#2A1C10}
footer button:disabled{background:#E4DCD1;color:#6B5B4D;border-color:#C6B9A8;opacity:1}
footer button:disabled svg{color:#8A7764}
footer button:focus-visible{outline:3px solid #8B6A2E;outline-offset:2px}
#swapfoot{grid-template-columns:2fr 1fr}
#swapfoot button{font-size:13px;flex-direction:row}
#confirmswap{background:linear-gradient(180deg,var(--brassLight),var(--brass));color:var(--brassInk);border-color:var(--brassLight)}
#spectate{flex:1;display:none;flex-direction:column;align-items:center;justify-content:center;text-align:center;gap:8px;color:var(--muted)}
#spectate b{font:800 20px system-ui;color:var(--ink)}
body.spectate #spectate{display:flex}
body.spectate #stage,body.spectate #strip,body.spectate #rack,body.spectate #play,body.spectate footer,body.spectate #meta{display:none!important}
body{--tileH:52px}
body.large{--tileH:60px}
@media (min-height:780px){body{--tileH:58px}body.large{--tileH:64px}#play{min-height:54px}footer button{min-height:50px}#strip{height:28px}#app{gap:8px}}
@media (max-height:700px){body{--tileH:46px}body.large{--tileH:52px}#play{min-height:44px}footer button{min-height:41px}#app{gap:5px}}
dialog{color:var(--ink);background:linear-gradient(180deg,var(--walnut),var(--felt));border:1px solid var(--brass);border-radius:18px;width:min(92vw,380px);padding:18px;box-shadow:0 24px 60px rgba(0,0,0,.65)}
dialog::backdrop{background:var(--scrim)}
dialog h2{margin:0 0 12px;font:800 13px system-ui;letter-spacing:.16em;text-transform:uppercase;color:var(--brassLight)}
dialog label.row{display:flex;justify-content:space-between;align-items:center;gap:10px;margin:8px 0;font-size:14px}
dialog select,dialog input[type=text]{font:600 16px system-ui;color:var(--ink);background:var(--espresso);border:1px solid var(--walnutEdge);border-radius:10px;padding:8px 10px;min-width:0}
dialog select{max-width:62%}
.dbtns{display:flex;gap:8px;margin-top:14px}
.dbtns button,.dbtn{flex:1;min-height:44px;border-radius:12px;border:1px solid var(--walnutEdge);background:var(--walnut);font:700 14px system-ui}
.dbtns button.primary{background:linear-gradient(180deg,var(--brassLight),var(--brass));color:var(--brassInk);border-color:var(--brassLight)}
#lengthHint{font-size:12px;color:var(--warn);min-height:1em;margin:8px 0 0}
.profhead{display:flex;align-items:center;gap:14px;margin-bottom:6px}
.profhead input{flex:1;width:100%}
#profEmojis{display:grid;grid-template-columns:repeat(5,1fr);gap:6px;margin:12px 0}
#profEmojis button{height:44px;border-radius:12px;border:1px solid var(--walnutEdge);background:var(--espresso);font-size:22px;padding:0}
#profEmojis button.on{border-color:var(--brass);background:rgba(216,179,106,.22);box-shadow:0 0 10px var(--brassGlow)}
.photorow{display:flex;gap:8px}
.photorow label{flex:1;display:flex;align-items:center;justify-content:center;gap:6px;min-height:44px;border:1px solid var(--brass);border-radius:12px;color:var(--brassLight);font:700 14px system-ui;cursor:pointer}
.photorow button{flex:0 0 auto;padding:0 16px;min-height:44px;border-radius:12px;border:1px solid var(--walnutEdge);background:var(--espresso);font-weight:700}
.toggle{display:flex;align-items:center;justify-content:space-between;margin-top:12px;font-size:14px}
.toggle input{width:22px;height:22px;accent-color:var(--brass)}
#picker{position:fixed;inset:0;background:var(--scrim);display:none;flex-direction:column;align-items:center;justify-content:center;gap:14px;z-index:40;padding:16px}
#picktitle{color:var(--brassLight);font:800 13px system-ui;letter-spacing:.14em}
#pickgrid{display:grid;grid-template-columns:repeat(7,1fr);gap:7px;width:min(92vw,420px)}
#pickgrid button{min-height:46px;border-radius:7px;border:0;border-bottom:3px solid var(--tileSide);color:var(--glyph);font:800 19px "Helvetica Neue",system-ui;background:linear-gradient(180deg,var(--tileA),var(--tileB) 62%,var(--tileC))}
#pickcancel{min-height:46px;width:min(92vw,420px);border-radius:12px;background:var(--walnut);border:1px solid var(--walnutEdge);color:var(--ink);font-weight:700}
</style></head><body>
<div id="app">
<header>
<button id="me" class="me" aria-label="Edit profile"><span id="avatar" class="av">?</span><span id="name">Player</span></button>
<span id="turn" class="turn" aria-live="polite">CONNECTING</span>
<div class="hright"><button id="search" class="icon" data-icon="search" hidden aria-label="Word Lookup"></button><button id="setup" class="icon" data-icon="gear" hidden aria-label="Game Settings"></button></div>
</header>
<div id="meta"><span id="score" class="pts" aria-label="Your score">0 PTS</span><span class="bag" data-icon="bag" aria-label="Tiles in bag"><b id="bag">100</b></span><span id="metaText">Joining table…</span><button id="away" class="mini" hidden>Sit out</button></div>
<section id="banner" hidden><div id="bannerText"></div><div id="standings"></div><div id="highlights"></div><div class="brow"><button id="challenge" class="primary" hidden>Challenge</button><button id="accept" hidden>Accept play</button><button id="view" hidden>View final board</button><button id="rematch" class="primary" hidden>Rematch</button></div></section>
<section id="stage" aria-label="Board: drag tiles here, tap a square to aim, pinch to zoom"><canvas id="board"></canvas>
<div id="zoom"><button id="zout" aria-label="Zoom out">−</button><button id="zin" aria-label="Zoom in">+</button><button id="zfit" aria-label="Fit board">FIT</button></div>
</section>
<section id="strip" role="status" aria-live="polite" aria-atomic="true"><span id="badge">Joining table…</span></section>
<div id="rack" aria-label="Your rack"></div>
<button id="play" disabled>PLAY WORD</button>
<footer id="foot"><button id="undo" data-icon="undo" disabled>UNDO</button><button id="recall" data-icon="recall" disabled>RECALL</button><button id="shuffle" data-icon="shuffle" disabled>SHUFFLE</button><button id="swap" data-icon="swap" disabled>SWAP</button><button id="pass" data-icon="pass" disabled>PASS</button></footer>
<footer id="swapfoot" hidden><button id="confirmswap">CONFIRM SWAP</button><button id="cancelswap">CANCEL</button></footer>
<div id="spectate"><b>Table full</b><span>Up to 4 players. Enjoy the game on the TV.</span></div>
</div>
<div id="ghost" class="tile ghost" hidden><span></span><em></em></div>
<div id="tip" hidden></div>
<dialog id="settings"><h2>Host setup</h2><div id="fields"></div><p id="lengthHint"></p><div class="dbtns"><button id="cancelsetup" type="button">Cancel</button><button id="apply" type="button" class="primary">Apply</button></div></dialog>
<dialog id="profDlg"><h2>Player profile</h2><div class="profhead"><span id="profAv" class="av big">?</span><input id="profName" type="text" maxlength="16" placeholder="Your name" aria-label="Name"></div><div id="profEmojis"></div><div class="photorow"><label>📷 Selfie / Photo<input id="profFile" type="file" accept="image/*" capture="user" hidden></label><button id="profClear" type="button">Clear</button></div><label class="toggle">Large tiles<input id="profLarge" type="checkbox"></label><div class="dbtns"><button id="profCancel" type="button">Cancel</button><button id="profSave" type="button" class="primary">Save</button></div></dialog>
<div id="picker"><div id="picktitle">CHOOSE A LETTER FOR THE BLANK</div><div id="pickgrid"></div><button id="pickcancel">Cancel</button></div>
<dialog id="lookupDlg" aria-label="Word Lookup"><h2>Word Lookup</h2><form id="lookupForm" novalidate><input id="lookupInput" type="text" maxlength="15" autocomplete="off" autocapitalize="characters" autocorrect="off" spellcheck="false" inputmode="text" aria-label="Word to check" placeholder="Type a word"><button id="lookupCheck" type="submit">Check</button></form><div id="lookupResult" role="status" aria-live="polite" aria-atomic="true"></div><ol id="lookupHistory" aria-label="Recent lookups"></ol><div class="dbtns"><button id="lookupClose" type="button" class="primary">Done</button></div></dialog>
<script>
const el=id=>document.getElementById(id);
(function(){const s=e=>{const t=e&&e.target&&e.target.tagName;if(t==='INPUT'||t==='TEXTAREA'||t==='SELECT')return;if(e&&e.preventDefault)e.preventDefault();};['gesturestart','gesturechange','gestureend','dblclick'].forEach(ev=>document.addEventListener(ev,s,{passive:false}));document.addEventListener('contextmenu',s);})();
const ICON={undo:'<path d="M9 14L4 9l5-5"/><path d="M4 9h10a6 6 0 010 12h-3"/>',recall:'<path d="M12 3v10"/><path d="M7 9l5 5 5-5"/><path d="M4 17v3h16v-3"/>',
shuffle:'<path d="M16 3h5v5"/><path d="M4 20L21 3"/><path d="M21 16v5h-5"/><path d="M15 15l6 6"/><path d="M4 4l5 5"/>',
swap:'<path d="M7 4L3 8l4 4"/><path d="M3 8h14"/><path d="M17 20l4-4-4-4"/><path d="M21 16H7"/>',pass:'<path d="M5 5l9 7-9 7z"/><path d="M18 5v14"/>',
search:'<circle cx="11" cy="11" r="6"/><path d="M20 20l-4.5-4.5"/>',bag:'<path d="M6 8h12l-1 12H7z"/><path d="M9 8a3 3 0 016 0"/>',
gear:'<path d="M4 6h9M17 6h3M4 12h3M11 12h9M4 18h11M19 18h1"/><circle cx="15" cy="6" r="2"/><circle cx="9" cy="12" r="2"/><circle cx="17" cy="18" r="2"/>'};
document.querySelectorAll('[data-icon]').forEach(n=>n.insertAdjacentHTML('afterbegin','<svg viewBox="0 0 24 24" aria-hidden="true">'+ICON[n.dataset.icon]+'</svg>'));
let ws,ready=false,swapMode=false,lastD=null,order=[],rackDirty=false,lastTapAt=0,hint=null,hintTimer=0,picking=null;
let lookupAllowed=false,lookupHist=[];
const swapSel=new Set();
function read(key){try{return localStorage.getItem(key)}catch(e){return null}}
function save(key,value){try{localStorage.setItem(key,value)}catch(e){}}
function buzz(p){try{if(navigator.vibrate)navigator.vibrate(p)}catch(e){}}
function restart(node,cls){if(!node)return;node.classList.remove(cls);void node.offsetWidth;node.classList.add(cls)}
const sessionToken=${sessionToken.toString()};
const tok=sessionToken({get:read,set:save},()=>crypto.getRandomValues(new Uint8Array(16)));
let profile=(()=>{try{return JSON.parse(read('couchkit_profile_v1')||'{}')||{}}catch(e){return {}}})();
let playerName=profile.name||read('couchwords_name')||'';
const PROF_EMOJIS=['🦊','🦁','👑','🎩','💎','🃏','🔥','🌙','🐻','🦉'];
function paintAvatar(node,p,name){
  node.replaceChildren();node.classList.remove('emoji');
  if(p.photo){const im=new Image();im.alt='';im.src=p.photo;node.append(im)}
  else if(p.emoji){node.classList.add('emoji');node.textContent=p.emoji}
  else node.textContent=((name||'').trim().charAt(0)||'?').toUpperCase();
}
function saveProfile(){save('couchkit_profile_v1',JSON.stringify(profile));if(profile.name)save('couchwords_name',profile.name)}
function sendProfile(){if(ready&&ws.readyState===1)ws.send(JSON.stringify({t:'m',token:tok,type:'couchkit:profile',name:profile.name||playerName||'',emoji:profile.emoji||'',photo:profile.photo||''}))}
let pdraft=null;
function paintProfile(){
  paintAvatar(el('profAv'),pdraft,el('profName').value||el('name').textContent);
  const box=el('profEmojis');box.replaceChildren();
  PROF_EMOJIS.forEach(em=>{const b=document.createElement('button');b.type='button';b.textContent=em;b.className=pdraft.emoji===em?'on':'';
    b.onclick=()=>{pdraft.emoji=pdraft.emoji===em?'':em;pdraft.photo='';paintProfile()};box.append(b)});
}
function openProfile(){
  pdraft={emoji:profile.emoji||'',photo:profile.photo||''};
  el('profName').value=profile.name||playerName||(lastD&&lastD.name)||'';
  el('profLarge').checked=document.body.classList.contains('large');
  paintProfile();
  if(!el('profDlg').open)el('profDlg').showModal();
}
el('profName').oninput=()=>paintAvatar(el('profAv'),pdraft,el('profName').value);
el('profFile').onchange=e=>{const f=e.target.files&&e.target.files[0];if(!f)return;const r=new FileReader();r.onload=()=>{const im=new Image();im.onload=()=>{const cv=document.createElement('canvas');cv.width=96;cv.height=96;const g=cv.getContext('2d');const s=Math.min(im.width,im.height);g.drawImage(im,(im.width-s)/2,(im.height-s)/2,s,s,0,0,96,96);pdraft.photo=cv.toDataURL('image/jpeg',0.74);pdraft.emoji='';paintProfile()};im.src=r.result};r.readAsDataURL(f);e.target.value=''};
el('profClear').onclick=()=>{pdraft.photo='';pdraft.emoji='';paintProfile()};
el('profCancel').onclick=()=>el('profDlg').close();
el('profLarge').onchange=()=>setType(el('profLarge').checked);
el('profSave').onclick=()=>{
  const n=el('profName').value.trim().slice(0,16);
  if(n){playerName=n;profile.name=n;send({a:'name',name:n})}
  profile.emoji=pdraft.emoji;profile.photo=pdraft.photo;
  saveProfile();sendProfile();paintAvatar(el('avatar'),profile,n||el('name').textContent);el('profDlg').close();
};
const hello=${hello.toString()};
const choices=${JSON.stringify(options)}, labels=${JSON.stringify(settingLabels)}, displays=${JSON.stringify(optionDisplay)};
Object.entries(choices).forEach(([key,values])=>{
  const row=document.createElement('label'), select=document.createElement('select');
  row.className='row';row.append(document.createTextNode(labels[key]));select.id='opt-'+key;
  values.forEach(value=>select.add(new Option((displays[key]||{})[value]||value,value)));
  select.onchange=()=>send({a:'setting',key,value:select.value});
  row.append(select);el('fields').append(row);
});
function setType(on){document.body.classList.toggle('large',on);save('couchwords_large',on?'1':'0');requestAnimationFrame(measure)}
paintAvatar(el('avatar'),profile,playerName);
if(playerName)el('name').textContent=playerName;
el('me').onclick=openProfile;
el('search').onclick=()=>openLookup();
function openLookup(){
  if(!lookupAllowed)return;
  const r=el('lookupResult');r.textContent='';r.className='';
  el('lookupInput').value='';paintLookupHistory();
  if(!el('lookupDlg').open)el('lookupDlg').showModal();
  setTimeout(()=>{try{el('lookupInput').focus()}catch(e){}},30);
}
function paintLookupHistory(){
  const ol=el('lookupHistory');ol.replaceChildren();
  for(const h of lookupHist){
    const li=document.createElement('li');li.className=h.ok?'good':'bad';
    li.textContent=(h.ok?'VALID — ':'NOT IN DICTIONARY — ')+h.w+(h.ok&&h.pts?' ('+h.pts+' base pts)':'');
    ol.append(li);
  }
}
el('lookupForm').onsubmit=e=>{
  e.preventDefault();if(!lookupAllowed)return;
  const w=el('lookupInput').value.trim().toUpperCase().replace(/[^A-Z]/g,'');
  if(!w)return;
  send({a:'lookup',w});
};
el('lookupInput').addEventListener('input',()=>{const n=el('lookupInput'),v=n.value.toUpperCase().replace(/[^A-Z]/g,'');if(v!==n.value)n.value=v});
el('lookupClose').onclick=()=>el('lookupDlg').close();
el('lookupDlg').addEventListener('close',()=>{el('lookupResult').textContent='';el('lookupResult').className=''});
el('setup').onclick=el('cancelsetup').onclick=()=>send({a:'setup'});
el('settings').oncancel=e=>{e.preventDefault();send({a:'setup'})};
el('apply').onclick=()=>send({a:'apply'});
el('accept').onclick=()=>send({a:'accept',round:lastD.round});
el('view').onclick=()=>send({a:'finalView',view:lastD.finalBoard?'results':'board'});
el('rematch').onclick=()=>send({a:'rematch'});
el('challenge').onclick=()=>send({a:'challenge',round:lastD.round});
el('away').onclick=()=>{if(lastD)send({a:'away',on:!(lastD.away||lastD.bot)})};
function send(a){if(ready&&ws&&ws.readyState===1)ws.send(JSON.stringify(Object.assign({t:'m',token:tok},a)))}
function setSwap(on){if(swapMode===on)return;swapMode=on;swapSel.clear();el('foot').hidden=on;el('swapfoot').hidden=!on;if(lastD)render(lastD)}
function showPicker(id,target){picking={id,target:target||null};el('picker').style.display='flex'}
function hidePicker(){const was=!!picking;el('picker').style.display='none';picking=null;if(was&&!drag)renderRack()}
function showHint(text){hint={text,until:Date.now()+2600};clearTimeout(hintTimer);hintTimer=setTimeout(()=>{hint=null;paintStrip()},2650);restart(el('strip'),'shake');buzz([10,40,10]);paintStrip()}
let wasFull=false,retryMs=1000;
function connect(){
const sock=new WebSocket((location.protocol==='https:'?'wss://':'ws://')+location.host+'/ws');let gotFull=false;ws=sock;
sock.onopen=()=>{if(ws===sock)sock.send(JSON.stringify(hello(playerName||'Player',tok)))};
sock.onclose=()=>{if(ws!==sock)return;if(!gotFull)wasFull=false;ready=false;setTurn(wasFull?'TABLE FULL':'RECONNECTING','away');const d=wasFull?Math.min(3000,Math.round(retryMs*1.5)):1000;retryMs=wasFull?d:1000;setTimeout(connect,d)};
sock.onmessage=e=>{if(ws!==sock)return;let m;try{m=JSON.parse(e.data)}catch(x){return}
if(m.t==='ok'){wasFull=false;retryMs=1000;ready=true;setTurn('JOINING','');send({a:'sync'});if(playerName)send({a:'name',name:playerName});if(profile.name||profile.emoji||profile.photo)sendProfile()}
else if(m.t==='full'){gotFull=true;wasFull=true;setTurn('TABLE FULL','away')}
else if(m.t==='m'&&m.d){const d=m.d;
  if(d.t==='lookup'){
    const w=String(d.w||'').toUpperCase(),ok=!!d.ok,pts=Number(d.pts||0);
    if(w){
      const r=el('lookupResult');
      r.className=ok?'good':'bad';
      r.textContent=ok?('VALID — '+w+(pts?' ('+pts+' base pts)':'')):'NOT IN DICTIONARY — '+w;
      lookupHist=lookupHist.filter(h=>h.w!==w);
      lookupHist.unshift({w,ok,pts});
      if(lookupHist.length>8)lookupHist.length=8;
      paintLookupHistory();
      buzz(ok?6:[10,30,10]);
    }
  }
  else if(d.t==='clock'){if(lastD){lastD.remaining=d.remaining;paintTurn(lastD)}}
  else if(d.t==='hint')showHint(d.text);
  else render(d)}}}
function setTurn(text,cls){const t=el('turn'),keep=t.classList.contains('nudge');t.textContent=text;t.className='turn'+(cls?' '+cls:'')+(keep?' nudge':'')}
function possessive(n){n=String(n||'').toUpperCase();return n+(/S$/.test(n)?"'":"'S")}
function paintTurn(d){
  if(d.phase==='over')setTurn('FINAL','');
  else if(d.away)setTurn('SITTING OUT','away');
  else if(d.bot)setTurn('BOT PLAYING','away');
  else if(d.challenge)setTurn('CHALLENGE?','alert');
  else if(d.canAccept)setTurn('ACCEPT?','alert');
  else if(d.yourTurn)setTurn('YOUR TURN'+(d.remaining?' '+d.remaining+'s':''),'mine');
  else setTurn(possessive(d.turnName)+' TURN','');
}
function friendly(reason){return /center star/.test(reason||'')?'Cover the ★ to start':reason||''}
const canAct=()=>!!(lastD&&lastD.yourTurn&&!swapMode&&!lastD.full);
const waitText=()=>!lastD?'Joining…':lastD.phase==='over'?'Game over':(lastD.away||lastD.bot)?'Rejoin to take your seat back':'Wait for your turn';

// ---- Board model: live cells from the TV plus optimistic drops awaiting confirmation ----
const PREM=${JSON.stringify({ TW: [...TW], DW: [...DW], TL: [...TL], DL: [...DL] })};
const BC=${JSON.stringify({ prem: activeTheme.premiums, premInk: activeTheme.premiumInk, bed: palette.bedEdge, pocket: palette.pocket,
  pocketShade: palette.pocketShadow, walnutLight: palette.walnutLight, walnut: palette.walnut, walnutDark: palette.walnutDark,
  frameHi: palette.frameHighlight, brass: palette.brass, brassLight: palette.brassLight, brassDark: palette.brassDark,
  star: palette.star, starLight: palette.starLight, starDark: palette.starDark, glyph: activeTheme.phone.glyph, blank: activeTheme.phone.blank,
  tileA: activeTheme.phone.tileA, tileB: activeTheme.phone.tileB, tileC: activeTheme.phone.tileC, tileSide: activeTheme.phone.tileSide,
  brassInk: activeTheme.phone.brassInk })};
const PMAP={};for(const k in PREM)for(const s of PREM[k])PMAP[s]=k;
const md=(v,m)=>((v%m)+m)%m;
const K=(r,c)=>r+','+c;
const clamp=(v,a,b)=>v<a?a:v>b?b:v;
const isInf=()=>!!(lastD&&lastD.infinite);
function premAt(r,c){return (isInf()?PMAP[md(r+7,14)+','+md(c+7,14)]:PMAP[K(r,c)])||''}
function isStar(r,c){return isInf()?r===0&&c===0:r===7&&c===7}
function sqLabel(r,c){const p=isStar(r,c)?'★':premAt(r,c);const base=isInf()?'('+c+', '+(-r)+')':String.fromCharCode(65+r)+(c+1);return base+(p?(p==='★'?' ★':' '+p):'')}
let B={minR:0,maxR:14,minC:0,maxC:14},cells=new Map(),opt=[];
const pops=new Map();
function stagedById(id){for(const t of cells.values())if(t.n&&t.id===id)return t;return null}
function rebuild(){
  cells=new Map();
  for(const a of (lastD&&lastD.boardCells)||[])cells.set(K(a[0],a[1]),{r:a[0],c:a[1],l:a[2],v:a[3],b:a[4],n:a[5],id:a[6]});
  const now=Date.now(),inRack=new Set(((lastD&&lastD.rack)||[]).map(t=>t.id));
  opt=opt.filter(o=>{
    if(now-o.at>1600||!lastD||!lastD.yourTurn)return false;
    const on=stagedById(o.id);
    if(o.k==='place'){if(on||!inRack.has(o.id)||cells.has(K(o.r,o.c)))return false;cells.set(K(o.r,o.c),{r:o.r,c:o.c,l:o.l,v:o.v,b:o.b,n:1,id:o.id});return true}
    if(o.k==='move'){if(!on||(on.r===o.r&&on.c===o.c)||cells.has(K(o.r,o.c)))return false;cells.delete(K(on.r,on.c));on.r=o.r;on.c=o.c;cells.set(K(o.r,o.c),on);return true}
    if(o.k==='recall'){if(!on)return false;cells.delete(K(on.r,on.c));return true}
    return false;
  });
  dirty=true;
}
function rackView(){
  if(!lastD)return [];
  const gone=new Set(opt.filter(o=>o.k==='place').map(o=>o.id)),list=lastD.rack.filter(t=>!gone.has(t.id));
  for(const o of opt)if(o.k==='recall'&&!list.some(t=>t.id===o.id))list.push(o.tile);
  return list;
}
const rackTile=id=>rackView().find(t=>t.id===id)||null;
function commitPlace(id,at,letter){
  const t=rackTile(id);if(!t||!canAct())return;
  opt.push({k:'place',id,r:at.r,c:at.c,l:letter||t.l,v:letter?0:t.v,b:t.b,at:Date.now()});
  rebuild();renderRack();pops.set(K(at.r,at.c),performance.now());buzz(10);
  const msg={a:'placeAt',r:at.r,c:at.c,id,i:indexFor(id)};if(letter)msg.letter=letter;send(msg);
}
function moveTile(t,r,c){opt.push({k:'move',id:t.id,r,c,at:Date.now()});rebuild();pops.set(K(r,c),performance.now());buzz(8);send({a:'movePending',id:t.id,r,c})}
function recallTile(t){opt.push({k:'recall',id:t.id,tile:{id:t.id,l:t.b?'?':t.l,v:t.v,b:t.b},at:Date.now()});rebuild();renderRack();buzz(6);send({a:'undo',id:t.id});paintStrip()}

// ---- Board view: fit/zoom/pan in cell units, crisp at devicePixelRatio ----
const stage=el('stage'),cv=el('board'),ctx=cv.getContext('2d'),zoomBox=el('zoom');
const FRAME=.34;
const view={z:1,cc:7.5,cr:7.5};
let vw=1,vh=1,dpr=1,cs0=20,dirty=true,anim=null;
const colsN=()=>B.maxC-B.minC+1,rowsN=()=>B.maxR-B.minR+1;
const zMax=()=>Math.max(2.6,42/cs0);
const cellPx=()=>cs0*view.z;
const X=c=>vw/2+(c-view.cc)*cellPx(),Y=r=>vh/2+(r-view.cr)*cellPx();
const snap=v=>Math.round(v*dpr)/dpr;
function clampView(){
  const s=cellPx(),axis=(lo,hi,span,cur)=>{const half=span/2/s,a=lo-FRAME+half,b=hi+1+FRAME-half;return a>=b?(lo+hi+1)/2:clamp(cur,a,b)};
  view.cc=axis(B.minC,B.maxC,vw,view.cc);view.cr=axis(B.minR,B.maxR,vh,view.cr);
}
function refit(){cs0=Math.max(3,Math.min(vw/(colsN()+2*FRAME),vh/(rowsN()+2*FRAME)));view.z=clamp(view.z,1,zMax());clampView();dirty=true}
function measure(){
  const r=stage.getBoundingClientRect();
  vw=Math.max(1,r.width);vh=Math.max(1,r.height);dpr=Math.min(3,window.devicePixelRatio||1);
  cv.width=Math.round(vw*dpr);cv.height=Math.round(vh*dpr);refit();
}
function pannable(){const s=cellPx();return (colsN()+2*FRAME)*s>vw+.5||(rowsN()+2*FRAME)*s>vh+.5}
function cellAt(x,y){const s=cellPx(),c=Math.floor(view.cc+(x-vw/2)/s),r=Math.floor(view.cr+(y-vh/2)/s);return r>=B.minR&&r<=B.maxR&&c>=B.minC&&c<=B.maxC?{r,c}:null}
function local(x,y){const b=cv.getBoundingClientRect();return {x:x-b.left,y:y-b.top}}
function zoomTo(z,px,py){
  if(px===undefined){px=vw/2;py=vh/2}
  const from={z:view.z,cc:view.cc,cr:view.cr},s0=cellPx(),bc=view.cc+(px-vw/2)/s0,br=view.cr+(py-vh/2)/s0;
  view.z=clamp(z,1,zMax());const s1=cellPx();view.cc=bc-(px-vw/2)/s1;view.cr=br-(py-vh/2)/s1;clampView();
  const to={z:view.z,cc:view.cc,cr:view.cr};Object.assign(view,from);
  anim={from,to,t0:performance.now(),dur:200};buzz(4);
}
function stepAnim(now){const k=Math.min(1,(now-anim.t0)/anim.dur),e=1-Math.pow(1-k,3),a=anim;
  view.z=a.from.z+(a.to.z-a.from.z)*e;view.cc=a.from.cc+(a.to.cc-a.from.cc)*e;view.cr=a.from.cr+(a.to.cr-a.from.cr)*e;if(k>=1)anim=null}
el('zin').onclick=()=>zoomTo(view.z*1.6);
el('zout').onclick=()=>zoomTo(view.z/1.6);
el('zfit').onclick=()=>zoomTo(1);
let zoomKey='';
function placeZoom(){
  const s=cellPx(),fw=(colsN()+2*FRAME)*s,fh=(rowsN()+2*FRAME)*s;
  const right=Math.max(4,(vw-fw)/2+4),below=(vh-fh)/2>=52;
  const top=below?Math.min(vh-48,vh/2+fh/2+6):vh-50;
  const key=Math.round(right)+'|'+Math.round(top)+'|'+view.z.toFixed(2);
  if(key===zoomKey)return;zoomKey=key;
  zoomBox.style.right=Math.round(right)+'px';zoomBox.style.top=Math.round(top)+'px';
  el('zin').disabled=view.z>=zMax()-.01;el('zout').disabled=el('zfit').disabled=view.z<=1.01;
}
function rr(x,y,w,h,r){ctx.beginPath();if(ctx.roundRect)ctx.roundRect(x,y,w,h,Math.max(0,Math.min(r,w/2,h/2)));else ctx.rect(x,y,w,h)}
function starPath(cx,cy,o,i){ctx.beginPath();for(let k=0;k<10;k++){const a=-Math.PI/2+k*Math.PI/5,rad=k%2?i:o;ctx.lineTo(cx+Math.cos(a)*rad,cy+Math.sin(a)*rad)}ctx.closePath()}
function cellBox(r,c){const x0=snap(X(c)),y0=snap(Y(r));return {x:x0,y:y0,w:snap(X(c+1))-x0,h:snap(Y(r+1))-y0}}
function drawTile(t,now){
  const q=cellBox(t.r,t.c),k=K(t.r,t.c);let sc=1;const pt=pops.get(k);
  if(pt!==undefined){const u=(now-pt)/240;if(u>=1)pops.delete(k);else sc=1+.22*(1-u)*(1-u)}
  const ins=Math.max(.75,q.w*.05),tw=(q.w-2*ins)*sc,th=(q.h-2*ins)*sc,tx=q.x+q.w/2-tw/2,ty=q.y+q.h/2-th/2,rad=Math.max(1.5,tw*.15),lip=Math.max(1.2,th*.09);
  ctx.fillStyle='rgba(26,13,5,.42)';rr(tx,ty+Math.max(.8,th*.06),tw,th,rad);ctx.fill();
  ctx.fillStyle=BC.tileSide;rr(tx,ty,tw,th,rad);ctx.fill();
  const g=ctx.createLinearGradient(0,ty,0,ty+th);g.addColorStop(0,BC.tileA);g.addColorStop(.62,BC.tileB);g.addColorStop(1,BC.tileC);
  ctx.fillStyle=g;rr(tx,ty,tw,th-lip,rad);ctx.fill();
  ctx.strokeStyle='rgba(255,252,238,.65)';ctx.lineWidth=1;ctx.beginPath();ctx.moveTo(tx+rad,ty+.5);ctx.lineTo(tx+tw-rad,ty+.5);ctx.stroke();
  if(t.n){ctx.save();ctx.shadowColor='rgba(243,205,120,.85)';ctx.shadowBlur=Math.max(4,q.w*.35);ctx.strokeStyle=BC.brass;ctx.lineWidth=Math.max(1.6,q.w*.085);rr(tx+.6,ty+.6,tw-1.2,th-1.2,rad);ctx.stroke();ctx.restore()}
  ctx.fillStyle=t.b?BC.blank:BC.glyph;ctx.textAlign='center';ctx.textBaseline='middle';
  ctx.font='800 '+(th*.6).toFixed(1)+'px "Helvetica Neue",Helvetica,Arial,sans-serif';ctx.fillText(t.l,tx+tw*(t.b||th<16?.5:.46),ty+(th-lip)*.54);
  if(!t.b&&th>=16){ctx.font='800 '+Math.max(5.5,th*.24).toFixed(1)+'px system-ui,sans-serif';ctx.textAlign='right';ctx.textBaseline='alphabetic';ctx.fillText(String(t.v),tx+tw-th*.07,ty+th-lip-th*.06)}
}
function ring(r,c,color,width,glow,fill){
  const q=cellBox(r,c);ctx.save();ctx.shadowColor=glow;ctx.shadowBlur=Math.max(8,q.w*.6);
  if(fill){ctx.fillStyle=fill;rr(q.x,q.y,q.w,q.h,Math.max(2,q.w*.16));ctx.fill()}
  ctx.strokeStyle=color;ctx.lineWidth=width;rr(q.x+width/2-1,q.y+width/2-1,q.w-width+2,q.h-width+2,Math.max(2,q.w*.16));ctx.stroke();ctx.restore();
}
function draw(now){
  ctx.setTransform(dpr,0,0,dpr,0,0);ctx.clearRect(0,0,vw,vh);
  if(!lastD||lastD.full)return;
  const s=cellPx(),fx=X(B.minC)-FRAME*s,fy=Y(B.minR)-FRAME*s,fw=(colsN()+2*FRAME)*s,fh=(rowsN()+2*FRAME)*s,fr=Math.min(14,s*.45);
  ctx.save();ctx.shadowColor='rgba(0,0,0,.6)';ctx.shadowBlur=16;ctx.shadowOffsetY=5;
  const fg=ctx.createLinearGradient(fx,fy,fx+fw*.3,fy+fh);fg.addColorStop(0,BC.walnutLight);fg.addColorStop(.55,BC.walnut);fg.addColorStop(1,BC.walnutDark);
  ctx.fillStyle=fg;rr(fx,fy,fw,fh,fr);ctx.fill();ctx.restore();
  ctx.strokeStyle=BC.frameHi;ctx.lineWidth=1;rr(fx+.5,fy+.5,fw-1,fh-1,fr);ctx.stroke();
  const bx=snap(X(B.minC)),by=snap(Y(B.minR)),bw=snap(X(B.maxC+1))-bx,bh=snap(Y(B.maxR+1))-by;
  ctx.fillStyle=BC.brassDark;ctx.fillRect(bx-1.5,by-1.5,bw+3,bh+3);
  ctx.fillStyle=BC.bed;ctx.fillRect(bx,by,bw,bh);
  const c0=Math.max(B.minC,Math.floor(view.cc-vw/2/s)),c1=Math.min(B.maxC,Math.floor(view.cc+vw/2/s)),r0=Math.max(B.minR,Math.floor(view.cr-vh/2/s)),r1=Math.min(B.maxR,Math.floor(view.cr+vh/2/s));
  const gap=Math.max(.8,s*.05),lab=s>=13,fs=Math.max(6,Math.min(13,s*.31)).toFixed(1),hide=drag&&drag.hideKey;
  ctx.textAlign='center';ctx.textBaseline='middle';
  for(let r=r0;r<=r1;r++)for(let c=c0;c<=c1;c++){
    const q=cellBox(r,c),p=premAt(r,c),star=isStar(r,c),occ=cells.has(K(r,c))&&K(r,c)!==hide;
    const x=q.x+gap/2,y=q.y+gap/2,w=q.w-gap,h=q.h-gap,rad=Math.max(1,s*.1);
    ctx.fillStyle=p?BC.prem[p]:BC.pocket;rr(x,y,w,h,rad);ctx.fill();
    if(occ)continue;
    ctx.fillStyle=BC.pocketShade;ctx.fillRect(x+rad,y,w-2*rad,Math.max(.6,s*.04));
    if(star){const g=ctx.createLinearGradient(0,y,0,y+h);g.addColorStop(0,BC.starLight);g.addColorStop(1,BC.star);starPath(x+w/2,y+h/2,w*.36,w*.16);ctx.fillStyle=g;ctx.fill();ctx.strokeStyle=BC.starDark;ctx.lineWidth=Math.max(.6,s*.03);ctx.stroke()}
    else if(p&&lab){ctx.fillStyle=BC.premInk[p];ctx.font='800 '+fs+'px system-ui,sans-serif';ctx.fillText(p,x+w/2,y+h/2+.5)}
  }
  if(hide){const q=cellBox(drag.from.r,drag.from.c);ctx.setLineDash([3,3]);ctx.strokeStyle=BC.brassDark;ctx.lineWidth=1.2;rr(q.x+2,q.y+2,q.w-4,q.h-4,Math.max(1.5,s*.12));ctx.stroke();ctx.setLineDash([])}
  for(const t of cells.values())if(t.r>=r0&&t.r<=r1&&t.c>=c0&&t.c<=c1&&K(t.r,t.c)!==hide)drawTile(t,now);
  const cur=lastD.cursor;
  if(canAct()&&!drag&&cur&&cur.r>=B.minR&&cur.r<=B.maxR&&cur.c>=B.minC&&cur.c<=B.maxC){
    const pulse=.55+.45*Math.sin(now/240);
    ring(cur.r,cur.c,'rgba(236,201,124,'+(.55+.45*pulse).toFixed(2)+')',Math.max(2,s*.1),'rgba(240,196,110,'+(.35+.4*pulse).toFixed(2)+')',cells.has(K(cur.r,cur.c))?null:'rgba(255,236,190,'+(.18+.14*pulse).toFixed(2)+')');
    const q=cellBox(cur.r,cur.c),br=Math.max(6.5,s*.24),bxc=q.x+q.w-br*.35,byc=q.y+br*.35;
    ctx.beginPath();ctx.arc(bxc,byc,br,0,Math.PI*2);ctx.fillStyle=BC.brass;ctx.fill();ctx.strokeStyle='rgba(20,13,9,.7)';ctx.lineWidth=1;ctx.stroke();
    ctx.fillStyle=BC.brassInk;ctx.font='900 '+(br*1.3).toFixed(1)+'px system-ui,sans-serif';ctx.textAlign='center';ctx.textBaseline='middle';ctx.fillText(lastD.dir==='DOWN'?'↓':'→',bxc,byc+.5);
  }
  if(drag&&drag.target)ring(drag.target.r,drag.target.c,BC.brassLight,Math.max(2.5,s*.13),'rgba(255,205,110,.95)','rgba(243,220,159,.38)');
  placeZoom();
}
let lastFrame=0;
function loop(now){
  requestAnimationFrame(loop);
  const dt=Math.min(.05,Math.max(0,(now-(lastFrame||now))/1000));lastFrame=now;
  if(anim){stepAnim(now);dirty=true}
  if(drag)autoPan(dt);
  if(pops.size||(canAct()&&!document.hidden))dirty=true;
  if(!dirty)return;dirty=false;draw(now);
}
if(window.ResizeObserver)new ResizeObserver(measure).observe(stage);
addEventListener('resize',measure);
document.addEventListener('gesturestart',e=>e.preventDefault());
document.addEventListener('touchmove',e=>{if(!e.target.closest('dialog,#highlights'))e.preventDefault()},{passive:false});

// ---- Drag & drop: ghost tile floats above the finger; the square under the ghost glows ----
const ghost=el('ghost'),tip=el('tip'),rack=el('rack');
let drag=null;
function ghostCenter(){return {x:drag.x,y:drag.y-52-drag.gs/2}}
function startDrag(o,x,y){
  const t=o.src==='rack'?rackTile(o.id):o.tile;if(!t)return false;
  drag=Object.assign(o,{x,y,target:null,overRack:false,entered:false,l:o.src==='rack'&&t.b?'?':t.l,v:t.v,b:t.b});
  if(o.src==='board'){drag.hideKey=K(t.r,t.c);drag.from={r:t.r,c:t.c}}
  if(o.node)o.node.classList.add('lifted');
  drag.gs=Math.round(clamp(cellPx()*1.45,46,66));
  ghost.style.width=ghost.style.height=drag.gs+'px';ghost.style.fontSize=Math.round(drag.gs*.56)+'px';
  ghost.className='tile ghost'+(drag.b?' blank':'');ghost.firstChild.textContent=drag.l;ghost.lastChild.textContent=drag.b?'':String(drag.v);
  ghost.hidden=false;document.body.classList.add('dragging');buzz(6);moveDrag(x,y);return true;
}
function moveDrag(x,y){
  drag.x=x;drag.y=y;const gc=ghostCenter();
  ghost.style.transform='translate3d('+(gc.x-drag.gs/2).toFixed(1)+'px,'+(gc.y-drag.gs/2).toFixed(1)+'px,0) scale(1.06)';
  retarget();
}
function retarget(){
  const gc=ghostCenter(),p=local(gc.x,gc.y),rb=rack.getBoundingClientRect(),E=34;
  drag.overRack=drag.src==='board'&&drag.y>=rb.top-8;
  const inStage=p.x>=0&&p.y>=0&&p.x<=vw&&p.y<=vh;
  if(inStage&&p.x>E&&p.y>E&&p.x<vw-E&&p.y<vh-E)drag.entered=true;
  let hit=!drag.overRack&&inStage?cellAt(p.x,p.y):null;
  if(hit){const k=K(hit.r,hit.c);if(cells.has(k)&&k!==drag.hideKey)hit=null}
  const prev=drag.target;drag.target=hit;
  if(hit&&(!prev||prev.r!==hit.r||prev.c!==hit.c))buzz(3);
  const label=drag.overRack?'Back to rack':hit?sqLabel(hit.r,hit.c):'';
  if(label){tip.textContent=label;tip.hidden=false;tip.style.transform='translate3d('+gc.x.toFixed(1)+'px,'+(gc.y-drag.gs/2-10).toFixed(1)+'px,0) translate(-50%,-100%)'}else tip.hidden=true;
  dirty=true;
}
function autoPan(dt){
  if(!drag.entered||!pannable())return;
  const gc=ghostCenter(),p=local(gc.x,gc.y),E=34;
  if(p.x<0||p.y<0||p.x>vw||p.y>vh)return;
  const vx=p.x<E?-(E-p.x)/E:p.x>vw-E?(p.x-vw+E)/E:0,vy=p.y<E?-(E-p.y)/E:p.y>vh-E?(p.y-vh+E)/E:0;
  if(!vx&&!vy)return;
  const cc=view.cc,cr=view.cr;view.cc+=vx*7*dt;view.cr+=vy*7*dt;clampView();
  if(cc!==view.cc||cr!==view.cr){anim=null;retarget()}
}
function endDrag(cancel){
  const d=drag;drag=null;tip.hidden=true;document.body.classList.remove('dragging');dirty=true;
  if(!d)return;
  let home=!!d.node;
  if(!cancel&&canAct()){
    if(d.src==='rack'&&d.target){
      const t=rackTile(d.id);
      if(t&&t.b){ghost.hidden=true;showPicker(d.id,d.target);return}
      ghost.hidden=true;commitPlace(d.id,d.target,null);return;
    }
    if(d.src==='board'){
      const t=stagedById(d.id);ghost.hidden=true;
      if(t&&d.overRack)recallTile(t);
      else if(t&&d.target&&(d.target.r!==t.r||d.target.c!==t.c))moveTile(t,d.target.r,d.target.c);
      return;
    }
  }
  if(d.src==='board'){ghost.hidden=true;return}
  if(home){
    const b=d.node.getBoundingClientRect();ghost.classList.add('home');
    ghost.style.transform='translate3d('+(b.left+b.width/2-d.gs/2).toFixed(1)+'px,'+(b.top+b.height/2-d.gs/2).toFixed(1)+'px,0) scale(.85)';
    setTimeout(()=>{if(!drag){ghost.hidden=true;ghost.classList.remove('home')}if(d.node)d.node.classList.remove('lifted')},180);
  }else ghost.hidden=true;
}

// ---- Board gestures: tap to aim / recall, drag staged tiles, 1-finger pan, 2-finger pinch ----
const ptrs=new Map();let bg=null;
function pinchState(){const [a,b]=[...ptrs.values()];return {mid:{x:(a.x+b.x)/2,y:(a.y+b.y)/2},d:Math.hypot(a.x-b.x,a.y-b.y)||1}}
cv.addEventListener('pointerdown',e=>{
  if(!lastD||lastD.full||(e.pointerType==='mouse'&&e.button!==0))return;
  try{cv.setPointerCapture(e.pointerId)}catch(x){}
  ptrs.set(e.pointerId,local(e.clientX,e.clientY));anim=null;
  if(ptrs.size===2){
    if(drag&&drag.src==='board')endDrag(true);
    const ps=pinchState(),s=cellPx();
    bg={mode:'pinch',d0:ps.d,z0:view.z,bc:view.cc+(ps.mid.x-vw/2)/s,br:view.cr+(ps.mid.y-vh/2)/s};return;
  }
  if(ptrs.size>2||drag)return;
  const p=ptrs.get(e.pointerId),hit=cellAt(p.x,p.y),t=hit&&cells.get(K(hit.r,hit.c));
  bg={mode:'press',pointer:e.pointerId,x:p.x,y:p.y,hit,tile:t&&t.n&&canAct()?t:null,cc:view.cc,cr:view.cr};
});
cv.addEventListener('pointermove',e=>{
  if(!ptrs.has(e.pointerId))return;
  const p=local(e.clientX,e.clientY);ptrs.set(e.pointerId,p);
  if(!bg)return;
  if(bg.mode==='pinch'){
    if(ptrs.size<2)return;const ps=pinchState();
    view.z=clamp(bg.z0*ps.d/bg.d0,1,zMax());const s=cellPx();view.cc=bg.bc-(ps.mid.x-vw/2)/s;view.cr=bg.br-(ps.mid.y-vh/2)/s;clampView();dirty=true;return;
  }
  if(bg.pointer!==e.pointerId)return;
  const dx=p.x-bg.x,dy=p.y-bg.y;
  if(bg.mode==='press'){
    if(Math.hypot(dx,dy)<8)return;
    if(bg.tile&&startDrag({src:'board',id:bg.tile.id,tile:bg.tile},e.clientX,e.clientY))bg.mode='tile';
    else if(pannable())bg.mode='pan';
    else{bg.mode='none';return}
  }
  if(bg.mode==='tile'){if(drag)moveDrag(e.clientX,e.clientY);return}
  if(bg.mode==='pan'){const s=cellPx();view.cc=bg.cc-dx/s;view.cr=bg.cr-dy/s;clampView();dirty=true}
});
function endBoard(e,cancel){
  if(!ptrs.has(e.pointerId))return;
  ptrs.delete(e.pointerId);try{cv.releasePointerCapture(e.pointerId)}catch(x){}
  if(!bg)return;
  if(bg.mode==='pinch'||bg.mode==='idle'){bg=ptrs.size?{mode:'idle'}:null;return}
  if(bg.pointer!==e.pointerId)return;
  const b=bg;bg=null;
  if(b.mode==='tile'){endDrag(cancel);return}
  if(b.mode==='press'&&!cancel)tapCell(b.hit);
}
cv.addEventListener('pointerup',e=>endBoard(e,false));
cv.addEventListener('pointercancel',e=>endBoard(e,true));
function tapCell(hit){
  if(!hit||!lastD)return;
  if(!canAct()){if(!swapMode)showHint(waitText());return}
  const t=cells.get(K(hit.r,hit.c));
  if(t){if(t.n)recallTile(t);return}
  const cur=lastD.cursor;
  if(cur&&cur.r===hit.r&&cur.c===hit.c){lastD.dir=lastD.dir==='DOWN'?'ACROSS':'DOWN';send({a:'dir'});buzz(5)}
  else{lastD.cursor={r:hit.r,c:hit.c};send({a:'cursor',r:hit.r,c:hit.c});buzz(4)}
  dirty=true;paintStrip();
}

function render(d){
lastD=d;
document.body.classList.toggle('spectate',!!d.full);
if(d.full){['setup','search','away','banner'].forEach(id=>el(id).hidden=true);if(drag)endDrag(true);hidePicker();setSwap(false);if(el('lookupDlg').open)el('lookupDlg').close();setTurn('SPECTATING','away');dirty=true;return}
el('setup').hidden=!d.host;el('name').textContent=d.name;
if(!profile.photo&&!profile.emoji)paintAvatar(el('avatar'),profile,d.name);
lookupAllowed=d.lookup===true;
el('search').hidden=!lookupAllowed;
if(!lookupAllowed&&el('lookupDlg').open)el('lookupDlg').close();
if(!d.yourTurn||!d.swapOk)setSwap(false);
paintTurn(d);
const turnNow=!!d.yourTurn;if(turnNow&&!wasTurn)nudge();wasTurn=turnNow;
el('score').textContent=d.score+(d.goal?'/'+d.goal:'')+' PTS';
el('bag').textContent=String(d.bagLabel||d.bag);
paintBanner(d);
el('metaText').textContent=d.lastPlay?d.lastPlay.by+' '+d.lastPlay.text+' +'+d.lastPlay.score:'';
const away=el('away');away.hidden=d.phase==='over';away.textContent=(d.away||d.bot)?'Rejoin seat':'Sit out';away.className='mini'+((d.away||d.bot)?' back':'');
const nb=d.bounds||{minR:0,maxR:14,minC:0,maxC:14};
if(nb.minR!==B.minR||nb.maxR!==B.maxR||nb.minC!==B.minC||nb.maxC!==B.maxC){B={minR:nb.minR,maxR:nb.maxR,minC:nb.minC,maxC:nb.maxC};refit()}
if(!d.yourTurn&&drag)endDrag(true);
rebuild();
if(picking&&(!d.yourTurn||!rackTile(picking.id)))hidePicker();
if(drag||(rg&&rg.mode==='reorder')||settling)rackDirty=true;else renderRack();
paintStrip();
const pv=d.preview,valid=!!(pv&&pv.valid&&d.placed);
const play=el('play');
play.textContent=valid?'PLAY WORD +'+pv.score:'PLAY WORD';
play.className=d.yourTurn&&d.placed&&valid?'on':'';
play.disabled=!(d.yourTurn&&d.placed&&valid)||swapMode;
play.setAttribute('aria-label',valid?('Play word for '+pv.score+' points'):(d.placed?'Play word, invalid':'Play word, place tiles first'));
el('undo').disabled=el('recall').disabled=!d.yourTurn||!d.placed||swapMode;
el('pass').disabled=!d.yourTurn||swapMode;
el('swap').disabled=!(d.yourTurn&&d.swapOk)||swapMode;
el('shuffle').disabled=d.rack.length<2||swapMode;
if(d.host&&d.setup){
  for(const key of Object.keys(choices))el('opt-'+key).value=d.setup[key];
  el('opt-lookup').disabled=d.setup.rules==='Strict';
  el('lengthHint').textContent=d.setup.mode!==d.mode?'Applying this board mode starts a new game.':'';
  if(!el('settings').open)el('settings').showModal();
}else if(el('settings').open)el('settings').close();
dirty=true;
}
function paintBanner(d){
  const over=d.phase==='over';
  el('challenge').hidden=!d.challenge;el('challenge').textContent='Challenge '+(d.challenge||'');
  el('accept').hidden=!d.canAccept;
  el('view').hidden=!over;el('view').textContent=d.finalBoard?'Back to results':'View final board';
  el('rematch').hidden=!over||d.finalBoard;
  el('bannerText').textContent=over?'Final scores':d.challenge?d.challenge+' is on the board. Challenge it?':d.canAccept?'Opponents may challenge. Accept to keep playing.':'';
  const st=el('standings');st.replaceChildren();
  if(over&&!d.finalBoard){const top=Math.max(...d.players.map(p=>p.score));
    d.players.slice().sort((a,b)=>b.score-a.score).forEach(p=>{const c=document.createElement('div');c.className='st'+(p.score===top?' lead':'');const b=document.createElement('b');b.textContent=p.score;c.append(b,document.createTextNode(p.name));st.append(c)})}
  const hl=el('highlights');hl.replaceChildren();
  if(over&&!d.finalBoard)(d.highlights||[]).forEach((title,i)=>{const b=document.createElement('button');b.textContent=title;b.onclick=()=>send({a:'finalView',view:i});hl.append(b)});
  const was=el('banner').hidden;el('banner').hidden=!(over||d.challenge||d.canAccept);
  if(was!==el('banner').hidden)requestAnimationFrame(measure);
}
function paintStrip(){
  const d=lastD,strip=el('strip'),badge=el('badge');
  const set=(text,cls)=>{badge.textContent=text;strip.classList.remove('good','bad','warn');if(cls)strip.classList.add(cls)};
  if(!d||d.full)return set('');
  if(hint&&hint.until>Date.now())return set(hint.text,'warn');
  if(swapMode)return set(swapSel.size?swapSel.size+(swapSel.size===1?' tile':' tiles')+' marked for swap':'Tap tiles to mark for swap');
  const pv=d.preview;
  if(pv&&d.placed){
    if(pv.valid)return set((pv.words.length?pv.words.join(' + '):'')+' +'+pv.score,'good');
    return set(friendly(pv.reason),/^Invalid/.test(pv.reason||'')?'bad':'warn');
  }
  if(d.phase==='over')return set('Game over, rematch from the banner');
  if(!d.yourTurn)return set((d.away||d.bot)?'Rejoin to take your seat back':'Waiting for '+d.turnName+'…');
  if(d.firstMove)return set('Drag a tile onto ★ to start');
  set('Drag tiles onto the board, or tap a square to aim');
}
function renderRack(){
  rackDirty=false;
  const d=lastD;rack.replaceChildren();
  if(!d||d.full)return;
  const list=rackView(),ids=list.map(t=>t.id);
  order=order.filter(id=>ids.includes(id));
  for(const id of ids)if(!order.includes(id))order.push(id);
  for(const id of order){
    const t=list[ids.indexOf(id)],b=document.createElement('button');
    b.type='button';b.dataset.id=id;
    b.className='tile'+(t.b?' blank':'')+(swapSel.has(id)?' sel':'')+(d.yourTurn?'':' off')+(picking&&picking.id===id&&picking.target?' lifted':'');
    b.setAttribute('aria-label',t.b?'Blank tile':t.l+', '+t.v+' points');
    const s=document.createElement('span');s.textContent=t.b?'?':t.l;b.append(s);
    if(!t.b){const em=document.createElement('em');em.textContent=t.v;b.append(em)}
    rack.append(b);
  }
  if(!order.length){const s=document.createElement('span');s.id='rackempty';s.textContent=d.placed?'All tiles on the board':d.yourTurn?'No tiles left, tap Pass':'Rack empty';rack.append(s)}
}
function indexFor(id){return lastD?lastD.rack.findIndex(t=>t.id===id):-1}
function tileEl(id){return rack.querySelector('.tile[data-id="'+id+'"]')}
function tapTile(id){
  if(!lastD)return;
  const i=indexFor(id);
  if(i<0)return;
  const node=tileEl(id);
  if(!lastD.yourTurn){showHint(waitText());return}
  if(swapMode){if(swapSel.has(id))swapSel.delete(id);else swapSel.add(id);if(node)node.classList.toggle('sel',swapSel.has(id));buzz(6);paintStrip();return}
  if(lastD.rack[i].b){buzz(8);showPicker(id,null);return}
  if(node){restart(node,'tap');node.classList.add('sent')}
  buzz(8);
  send({a:'place',i,id});
}
// Rack gestures: tap = drop at the aimed square; drag up = carry to the board; drag sideways = reorder.
let rg=null;
rack.addEventListener('pointerdown',e=>{
  if(rg||drag||(e.pointerType==='mouse'&&e.button!==0))return;
  const t=e.target.closest('.tile');if(!t)return;
  rg={id:Number(t.dataset.id),pointer:e.pointerId,x:e.clientX,y:e.clientY,mode:'press',node:t};
  t.classList.add('press');
  try{rack.setPointerCapture(e.pointerId)}catch(x){}
});
function liftToBoard(e){
  rg.node.classList.remove('press','dragging');
  if(startDrag({src:'rack',id:rg.id,node:rg.node},e.clientX,e.clientY))rg.mode='board';else rg.mode='dead';
}
rack.addEventListener('pointermove',e=>{
  if(!rg||rg.pointer!==e.pointerId)return;
  const dx=e.clientX-rg.x,dy=e.clientY-rg.y;
  if(rg.mode==='press'){
    if(dy<-10&&-dy>Math.abs(dx)*.8&&!swapMode){
      if(canAct()){liftToBoard(e);return}
      rg.mode='dead';rg.node.classList.remove('press');showHint(waitText());return;
    }
    if(Math.abs(dx)<=12||swapMode)return;
    beginReorder();
  }
  if(rg.mode==='board'){if(drag)moveDrag(e.clientX,e.clientY);return}
  if(rg.mode!=='reorder')return;
  if(dy<-40&&canAct()){clearReorder(rg);liftToBoard(e);return}
  moveReorder(dx,dy);
});
// Smooth reorder: the lifted tile tracks the finger while neighbours slide into their new slots; release settles with FLIP.
let settling=0;
function beginReorder(){
  const nodes=Array.from(rack.querySelectorAll('.tile')),centers=nodes.map(n=>{const b=n.getBoundingClientRect();return b.left+b.width/2});
  Object.assign(rg,{mode:'reorder',nodes,centers,from:nodes.indexOf(rg.node),dx:0,dy:0,
    pitch:nodes.length>1?(centers[nodes.length-1]-centers[0])/(nodes.length-1):1});
  rg.slot=rg.from;
  rg.node.classList.remove('press');rg.node.classList.add('reorder');
  for(const n of nodes)if(n!==rg.node)n.classList.add('slide');
  buzz(5);
}
function moveReorder(dx,dy){
  const g=rg;g.dx=dx;g.dy=clamp(dy,-40,10);
  const cx=g.centers[g.from]+dx;let slot=g.from,best=Infinity;
  g.centers.forEach((c,i)=>{const d=Math.abs(cx-c);if(d<best){best=d;slot=i}});
  g.node.style.transform='translate3d('+dx.toFixed(1)+'px,'+g.dy.toFixed(1)+'px,0) scale(1.08)';
  if(slot===g.slot)return;
  g.slot=slot;
  g.nodes.forEach((n,i)=>{if(n===g.node)return;const s=g.from<slot&&i>g.from&&i<=slot?-g.pitch:slot<g.from&&i>=slot&&i<g.from?g.pitch:0;n.style.transform=s?'translate3d('+s.toFixed(1)+'px,0,0)':''});
  buzz(4);
}
function clearReorder(g){
  for(const n of g.nodes){n.classList.remove('slide','reorder');n.style.transform=''}
  g.mode='press';
}
function finishReorder(g,cancel){
  const slot=cancel?g.from:g.slot,moved=slot!==g.from;
  settling++;
  if(moved){
    order.splice(order.indexOf(g.id),1);order.splice(slot,0,g.id);
    for(const n of g.nodes){n.style.transition='none';n.style.transform='';n.classList.remove('slide')}
    for(const id of order){const n=tileEl(id);if(n)rack.append(n)}
  }else for(const n of g.nodes)if(n!==g.node)n.style.transform='';
  g.node.style.transition='none';g.node.classList.remove('reorder');g.node.classList.add('settle');
  g.node.style.transform='translate3d('+(g.dx-(slot-g.from)*g.pitch).toFixed(1)+'px,'+g.dy.toFixed(1)+'px,0) scale(1.08)';
  void rack.offsetWidth;
  for(const n of g.nodes)n.style.transition='';
  g.node.style.transform='';
  setTimeout(()=>{settling--;g.node.classList.remove('settle');for(const n of g.nodes)n.classList.remove('slide');if(!settling&&rackDirty&&!drag&&!rg&&!picking)renderRack()},280);
}
function endRackGesture(e,cancel){
  if(!rg||rg.pointer!==e.pointerId)return;
  const g=rg;rg=null;
  g.node.classList.remove('press');
  try{rack.releasePointerCapture(e.pointerId)}catch(x){}
  if(g.mode==='board')endDrag(cancel);
  else if(g.mode==='reorder'){finishReorder(g,cancel);return}
  else if(!cancel&&g.mode==='press'){lastTapAt=Date.now();tapTile(g.id)}
  if(rackDirty&&!drag&&!picking&&!settling)renderRack();
}
rack.addEventListener('pointerup',e=>endRackGesture(e,false));
rack.addEventListener('pointercancel',e=>endRackGesture(e,true));
rack.addEventListener('click',e=>{
  if(Date.now()-lastTapAt<600)return;
  const t=e.target.closest('.tile');if(t)tapTile(Number(t.dataset.id));
});
el('undo').onclick=()=>{buzz(6);send({a:'undo'})};
el('recall').onclick=()=>{buzz(8);send({a:'recallAll'})};
el('shuffle').onclick=()=>{
  for(let i=order.length-1;i>0;i--){const j=Math.floor(Math.random()*(i+1));[order[i],order[j]]=[order[j],order[i]]}
  renderRack();rack.querySelectorAll('.tile').forEach((n,i)=>{n.style.animationDelay=(i*22)+'ms';restart(n,'shuf')});buzz(8);
};
el('swap').onclick=()=>setSwap(true);
el('pass').onclick=()=>send({a:'pass'});
el('play').onclick=()=>{buzz(12);send({a:'play'})};
el('confirmswap').onclick=()=>{if(swapSel.size)send({a:'swap',indices:Array.from(swapSel,indexFor).filter(i=>i>=0).sort((a,b)=>a-b)});setSwap(false)};
el('cancelswap').onclick=()=>setSwap(false);
const pg=el('pickgrid');for(let i=0;i<26;i++){const L=String.fromCharCode(65+i);const b=document.createElement('button');b.textContent=L;b.onclick=()=>{
  const p=picking;picking=null;el('picker').style.display='none';
  if(!p||!lastD||!lastD.yourTurn){renderRack();return}
  if(p.target)commitPlace(p.id,p.target,L);
  else{const k=indexFor(p.id);if(k>=0){buzz(8);send({a:'place',i:k,id:p.id,letter:L})}renderRack()}
};pg.append(b)}
el('pickcancel').onclick=hidePicker;
// ---- Turn nudge: haptic, a soft synthesized wood-tap double chime and a pill glow when your turn starts, then every 8s while idle ----
const NUDGE_MS=8000;let audio=null,nudgeAt=0,touchAt=0,wasTurn=false,nudges=0,chimes=0;
function unlockAudio(){
  try{const AC=window.AudioContext||window.webkitAudioContext;if(!AC)return;if(!audio)audio=new AC();if(audio.state==='suspended')audio.resume();
    if(!audio.primed){const b=audio.createBuffer(1,1,22050),src=audio.createBufferSource();src.buffer=b;src.connect(audio.destination);src.start(0);audio.primed=true}}catch(e){}
}
['pointerdown','touchend','keydown'].forEach(type=>addEventListener(type,()=>{touchAt=Date.now();unlockAudio()},{capture:true,passive:true}));
function woodTap(t,f,peak){
  const body=audio.createOscillator(),knock=audio.createOscillator(),g=audio.createGain(),kg=audio.createGain(),lp=audio.createBiquadFilter();
  body.type='triangle';body.frequency.setValueAtTime(f,t);body.frequency.exponentialRampToValueAtTime(f*.985,t+.14);
  knock.type='sine';knock.frequency.setValueAtTime(f*2.76,t);
  g.gain.setValueAtTime(.0001,t);g.gain.exponentialRampToValueAtTime(peak,t+.004);g.gain.exponentialRampToValueAtTime(.0001,t+.24);
  kg.gain.setValueAtTime(.0001,t);kg.gain.exponentialRampToValueAtTime(peak*.32,t+.002);kg.gain.exponentialRampToValueAtTime(.0001,t+.05);
  lp.type='lowpass';lp.frequency.value=3400;
  body.connect(g);knock.connect(kg);g.connect(lp);kg.connect(lp);lp.connect(audio.destination);
  body.start(t);knock.start(t);body.stop(t+.26);knock.stop(t+.07);
}
function chime(){try{if(!audio||audio.state!=='running')return;const t=audio.currentTime+.01;woodTap(t,784,.16);woodTap(t+.13,1046,.11);chimes++}catch(e){}}
function nudge(){nudgeAt=Date.now();nudges++;buzz([18,60,18]);chime();restart(el('turn'),'nudge')}
el('turn').addEventListener('animationend',e=>{if(e.animationName==='nudge')el('turn').classList.remove('nudge')});
const idleOnTurn=()=>!!(lastD&&lastD.yourTurn&&!lastD.placed&&!drag&&!(rg&&rg.mode!=='press')&&!picking&&!swapMode&&!document.hidden&&!el('settings').open&&!el('profDlg').open);
setInterval(()=>{if(idleOnTurn()&&Date.now()-Math.max(nudgeAt,touchAt)>=NUDGE_MS)nudge()},500);
window.__pad={cell:(r,c)=>{const b=cv.getBoundingClientRect();return {x:b.left+X(c+.5),y:b.top+Y(r+.5)}},
  view:()=>({z:view.z,cc:view.cc,cr:view.cr,cell:cellPx(),vw,vh}),cells:()=>Array.from(cells.values()),dragging:()=>!!drag,target:()=>drag&&drag.target,
  nudges:()=>nudges,chimes:()=>chimes,audio:()=>audio?audio.state:'none',reorder:()=>rg&&rg.mode==='reorder'?{slot:rg.slot,from:rg.from,transforms:rg.nodes.map(n=>n.style.transform)}:null,
  finger:(r,c)=>{const b=cv.getBoundingClientRect(),gs=Math.round(clamp(cellPx()*1.45,46,66));return {x:b.left+X(c+.5),y:b.top+Y(r+.5)+52+gs/2}}};
setType(read('couchwords_large')==='1');
measure();requestAnimationFrame(loop);
setInterval(()=>send({a:'ping'}),2500);
connect();
</script></body></html>`);

  let lastMs = 0;
  function frame(nowMs: number): void {
    const elapsed=lastMs ? Math.max(0,(nowMs-lastMs)/1000) : 1/60;
    const dt = lastMs > 0 ? Math.min(0.1, Math.max(0, (nowMs - lastMs) / 1000)) : 1 / 60;
    lastMs = nowMs; frameTime = nowMs;
    pollRemote();
    if (lobbyActive() && lobby) {
      const pads = typeof navigator !== 'undefined' && typeof navigator.getGamepads === 'function'
        ? navigator.getGamepads() : [];
      try { lobby.update(pads); } catch (_e) { /* lobby update is best-effort */ }
      if (lobbyActive()) {
        screenCtx.save();
        screenCtx.setTransform(1, 0, 0, 1, 0, 0);
        try { lobby.draw(screenCtx, LOBBY_THEME); } catch (_e) { /* lobby draw is best-effort */ }
        screenCtx.restore();
        requestAnimationFrame(frame);
        return;
      }
    }
    if (toastT > 0) toastT = Math.max(0, toastT - dt);
    if (knockAt!==null && frameTime>=knockAt) {
      knockAt=null; CouchKit.playNoise(...activeTheme.sounds.error.noise);
    }
    if (!draft && disputed) {
      disputed.time -= elapsed;
      if (disputed.time<=0) {
        if (botControlled(players[cur]) && DICT && disputed.words.some(w=>!DICT!.has(w.text))) challenge(players[cur]);
        else { acceptLast(); syncAllPads(); }
      }
    } else tickTimer(elapsed);
    if (!draft && !disputed && botTimer !== null && phase === 'play') {
      botTimer -= dt;
      if (botTimer <= 0) botMove();
    }
    if (!lastActivityAt) lastActivityAt = nowMs;
    tickSaver(nowMs, dt);
    easePlaques(dt);
    updateCamera(dt);
    render(nowMs);
    requestAnimationFrame(frame);
  }
  requestAnimationFrame(frame);
})();
