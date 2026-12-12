/// <reference path="../../Sources/CouchKit/Resources/couchkit.d.ts" />
export {};

// ---------------------------------------------------------------- Types & Interfaces

type Suit = 0 | 1 | 2 | 3;
type GameId = 'holdem' | 'blackjack' | 'rummy';
type GameName = "Texas Hold'em" | 'Blackjack' | 'Gin Rummy';
type BotSkill = 'Off' | 'Relaxed' | 'Club' | 'Shark';
type ActiveBotSkill = 'Relaxed' | 'Club' | 'Shark';
type ThemeName = 'Monte Carlo' | 'Home Game' | 'Midnight Velvet' | 'Sunlit Parlor';
type MoodName = 'Clean' | 'Warm Dust' | 'Smoky Lounge' | 'High Roller';
type ChipColor = 'red' | 'green' | 'gold';
type FontWeight = 'm' | 'd' | 'b';
type HoldemAction = 'fold' | 'call' | 'raise';
type TellAction = HoldemAction | 'check';
type PillKind = 'brass' | 'dark' | 'dim';
type TagKind = 'brass' | 'red' | 'dark' | 'dim' | 'green';
type NavCmd = 'menu' | 'back' | 'select' | 'flip' | 'up' | 'down' | 'left' | 'right';
type BjPhase = 'idle' | 'deal' | 'play' | 'dealer' | 'done';
type BjAction = 'hit' | 'stand' | 'double' | 'split';
type BjResult = '' | 'win' | 'blackjack' | 'push' | 'lose' | 'bust';
type RmPhase = 'idle' | 'draw' | 'discard' | 'done';
type RmGroupKind = 'RUN' | 'SET' | 'LAID OFF' | 'DEADWOOD' | 'HAND';
type HairStyle = 'swept' | 'cap' | 'wavy' | 'silver' | 'bob';
type MoodId = 'idle' | 'confident' | 'nervous' | 'thinking' | 'win' | 'shock';
type ThinkBucket = 'monster' | 'bluff' | 'weak' | 'medium';
type GazeTarget = '' | 'pot' | 'dart' | 'cards' | 'opponent';
type QuipKind =
  | 'call'
  | 'facing'
  | 'raise'
  | 'bigRaise'
  | 'fold'
  | 'win'
  | 'hit'
  | 'stand'
  | 'double'
  | 'split'
  | 'blackjack'
  | 'bust'
  | 'lose'
  | 'push'
  | 'take'
  | 'knock'
  | 'gin'
  | 'undercut'
  | 'stock';

type Point2 = readonly [number, number];
type ColorStop = readonly [number, string];
type PadCardTuple = [string, Suit];

interface Card {
  suit: Suit;
  value: number;
}

const HAND_RANK = {
  HIGH_CARD: 0,
  PAIR: 1,
  TWO_PAIR: 2,
  THREE_OF_A_KIND: 3,
  STRAIGHT: 4,
  FLUSH: 5,
  FULL_HOUSE: 6,
  FOUR_OF_A_KIND: 7,
  STRAIGHT_FLUSH: 8,
  ROYAL_FLUSH: 9,
} as const;

type HandRankValue = (typeof HAND_RANK)[keyof typeof HAND_RANK];

interface HandEvalBase {
  rank: HandRankValue;
  name: string;
  values: number[];
}

interface EvaluatedHand extends HandEvalBase {
  cards: Card[];
}

interface GameMeta {
  readonly id: GameId;
  readonly name: GameName;
  readonly label: string;
  readonly room: ThemeName;
}

type SetupRowKey = 'game' | 'stack' | 'blinds' | 'skill' | 'timer' | 'theme' | 'mood' | 'music' | 'sfx';

interface SetupRow {
  readonly key: SetupRowKey;
  readonly label: string;
  readonly options: readonly unknown[];
  readonly showIndex: (idx: number) => string;
  pick: number;
  readonly live?: boolean;
}

interface TableConfig {
  picks: number[];
  game: GameName;
  stack: number;
  blinds: readonly [number, number];
  skill: BotSkill;
  timer: number;
  theme: ThemeName;
  mood: MoodName;
  music: number;
  sfx: number;
  sb: number;
  bb: number;
}

interface SkillParams {
  readonly noise: number;
  readonly bluff: number;
  readonly raise: number;
  readonly play: number;
  readonly fold: number;
  readonly odds: number;
  readonly size: number;
}

interface BotProfile {
  readonly raise: number;
  readonly bluff: number;
  readonly fold: number;
  readonly play: number;
  readonly size: number;
}

interface Seat {
  readonly i: number;
  name: string;
  alias: string;
  stack: number;
  slot: number | null;
  occ: CouchPadOccupant;
  tok: string | null;
  seen: number;
  left: number;
  cards: Card[];
  fold: boolean;
  foldAt: number;
  total: number;
  wager: number;
  last: number | null;
  badge: string;
  betAt: number;
  flipAt: number;
  peeking: boolean;
  peekAt: number;
  tellRoll: number;
  bjBet: number;
}

interface ActionLimits {
  min: number;
  max: number;
  call: number;
  raise: boolean;
}

interface PotSweep {
  x: number;
  y: number;
  amount: number;
  col: ChipColor;
  n: number;
  t0: number;
}

interface EquityState {
  prev: (number | null)[] | null;
  cur: (number | null)[] | null;
  at: number;
}

interface CapsuleShape {
  cx: number;
  cy: number;
  hw: number;
  hh: number;
  rx: number;
}

interface ThemeDef {
  readonly wall: readonly ColorStop[];
  readonly panel: readonly [string, string, string, string];
  readonly edge: string;
  readonly molding: readonly [string, string, string];
  readonly floor: readonly [string, string];
  readonly roomGlow: string;
  readonly rail: readonly ColorStop[];
  readonly railBase: readonly [string, string];
  readonly railTex: 'leather' | 'worn' | 'wood';
  readonly railGlow: string;
  readonly collar: readonly ColorStop[];
  readonly grain: readonly [string, string];
  readonly felt: readonly [string, string, string, string];
  readonly twill: boolean;
  readonly feltNoise: number;
  readonly feltLight: string;
  readonly velvet?: boolean;
  readonly inlay: readonly [string, string];
  readonly ink: string;
  readonly lamp: 'brass' | 'tiffany' | 'silver';
  readonly lampDim?: boolean;
  readonly window?: boolean;
  readonly edgeTone: readonly [string, string];
}

interface TableFlipState {
  from: HTMLCanvasElement;
  fromName: ThemeName;
  to: HTMLCanvasElement;
  toName: ThemeName;
  game: GameId;
  t0: number;
  swapped: boolean;
}

interface HoldemSeatLayout {
  readonly x: number;
  readonly y: number;
  readonly cx: number;
  readonly cy: number;
  readonly rot: readonly [number, number];
  readonly puck: Point2;
  readonly bet: Point2;
  readonly tag: 1 | -1;
}

interface BjSeatLayout {
  readonly x: number;
  readonly y: number;
  readonly cx: number;
  readonly cy: number;
  readonly bet: Point2;
  readonly tag: 1 | -1;
  readonly rest?: Point2;
}

interface RmSeatLayout {
  readonly x: number;
  readonly y: number;
  readonly tag: 1 | -1;
}

type AnySeatLayout = HoldemSeatLayout | BjSeatLayout | RmSeatLayout;

interface ThinkStyle {
  readonly mood: MoodId;
  readonly gaze: GazeTarget;
  readonly riffle?: 'fast' | 'slow';
  readonly peek?: number;
  readonly still?: boolean;
}

interface CharacterDef {
  readonly name: string;
  readonly style: HairStyle;
  readonly skin: readonly [string, string, string];
  readonly hair: readonly [string, string, string];
  readonly brow: string;
  readonly eye: string;
  readonly bg: readonly [string, string];
  readonly jacket: string;
  readonly shirt: string;
  readonly collarHi: string;
  readonly lip: string;
  readonly browTilt: readonly [number, number];
  readonly browY: number;
  readonly mouthBias: number;
  readonly rest: Point2;
  readonly chips: readonly [ChipColor, ChipColor];
  readonly idleRiffle: readonly [number, number];
  readonly peekOdds: number;
  readonly cap?: readonly [string, string, string];
  readonly glasses?: boolean;
  readonly tie?: string;
  readonly mustache?: boolean;
  readonly lashes?: boolean;
  readonly earring?: boolean;
  readonly think: Record<ThinkBucket, ThinkStyle>;
  readonly quips: Partial<Record<QuipKind, readonly string[]>>;
  readonly bj?: Partial<Record<QuipKind, readonly string[]>>;
  readonly rm?: Partial<Record<QuipKind, readonly string[]>>;
}

interface GlanceState {
  x: number;
  y: number;
  at: number;
  until: number;
}

interface RiffleState {
  t0: number;
  dur: number;
  reps: number;
  sounded: boolean;
  loud: number;
}

interface PeekTellState {
  t0: number;
  card?: number;
  sounded?: boolean;
}

interface QuipState {
  text: string;
  t0: number;
}

interface PlaqueBox {
  x: number;
  y: number;
  w: number;
  h: number;
  tag: 1 | -1;
}

interface TellState {
  look: [number, number];
  tgt: [number, number];
  micro: [number, number];
  microAt: number;
  dart: [number, number];
  dartAt: number;
  glance: GlanceState | null;
  blinkAt: number;
  mood: MoodId;
  moodUntil: number;
  base: MoodId;
  ex: number[];
  riffle: RiffleState | null;
  nextRiffle: number;
  peek: PeekTellState | null;
  protector: number;
  protAt: number;
  quip: QuipState | null;
  quipReady: number;
  still: boolean;
  gaze: GazeTarget;
  real: '' | ThinkBucket;
  shown: '' | ThinkBucket;
  mx: number;
  my: number;
  cv: HTMLCanvasElement | null;
  key: string;
  box: PlaqueBox | null;
}

type SeatPill =
  | readonly [string, PillKind]
  | { readonly eq: number; readonly lead: boolean; readonly label: string };

interface SeatView {
  active: boolean;
  won: boolean;
  dim: boolean;
  prog: number;
  sub: string;
  pill: SeatPill | null;
}

interface EndBarItem {
  id: number;
  label: string;
  primary?: boolean;
}

interface ActionBarItem {
  id: number;
  label: string;
  kind: 'fold' | 'call' | 'raise';
  dis?: boolean;
}

interface QuickLayout {
  chips: { g: GameMeta; w: number }[];
  room: string;
  roomW: number;
  head: number;
  head2: number;
  w: number;
}

interface CardMotionOpts {
  ms?: number;
  arc?: number;
  face?: boolean;
  flipAt?: number;
  lift?: number;
  glow?: number;
  dim?: number;
  rim?: number;
}

interface CardTrackPos {
  x: number;
  y: number;
  at: number;
}

interface ChipFlight {
  x0: number;
  y0: number;
  x1: number;
  y1: number;
  col: ChipColor;
  n: number;
  t0: number;
  ms: number;
  fade?: boolean;
}

interface BjCardEntry {
  card: Card;
  at: number;
  up?: boolean;
}

interface BjHandState {
  cards: BjCardEntry[];
  bet: number;
  split: boolean;
  splitAces: boolean;
  done: boolean;
  doubled: boolean;
  result: BjResult;
  paid: number;
  betAt: number;
  chipsUntil: number;
  winAt: number;
  winUntil: number;
}

interface BjSpotState {
  hands: BjHandState[];
  active: number;
  net: number;
}

interface BjOptions {
  hit: boolean;
  stand: boolean;
  double: boolean;
  split: boolean;
}

interface BjState {
  phase: BjPhase;
  shoe: Card[];
  hand: number;
  dealer: BjCardEntry[];
  holeAt: number;
  natural: boolean;
  spots: (BjSpotState | null)[];
  turn: number;
  due: number;
  turnAt: number;
  dealAt: number;
  finishAt: number;
  sweeps: ChipFlight[];
  endFocus: number;
  shuffledAt: number;
}

interface RmGroup {
  start: number;
  len: number;
  kind: RmGroupKind;
  list?: number;
}

interface RmSolution {
  cards: Card[];
  deadwood: number;
  melds: Card[][];
  dead: Card[];
  laid?: Card[];
}

interface RmLayoffResult {
  deadwood: number;
  melds: Card[][];
  laid: Card[];
  dead: Card[];
}

interface RmArranged {
  order: Card[];
  groups: RmGroup[];
  deadwood: number;
}

type RmResult =
  | { kind: 'draw' }
  | {
      kind: 'gin' | 'undercut' | 'knock';
      knocker: number;
      defender: number;
      winner: number;
      points: number;
      k: RmSolution;
      d: RmLayoffResult;
    };

interface RmFlyOrigin {
  from: Point2;
  at: number;
}

interface RmState {
  phase: RmPhase;
  players: number[] | null;
  hand: number;
  hands: Record<number, Card[]>;
  stock: Card[];
  discard: Card[];
  turn: number;
  dealer: number;
  due: number;
  turnAt: number;
  dealAt: number;
  finishAt: number;
  taken: Card | null;
  cursor: number;
  focus: number;
  barFocus: number;
  score: Record<number, number>;
  result: RmResult | null;
  fly: Map<Card, RmFlyOrigin>;
  matchOver: boolean;
  cache: Map<string, RmSolution>;
  drawn: Card | null;
  oppIdx: number;
}

interface AvatarInfo {
  img: CouchImage | null;
  emoji: string;
  accent: string;
  kind: 'img' | 'emoji' | 'bot' | 'mono';
  mono: string;
  suit: Suit;
  key: string;
}

interface SetupState {
  open: boolean;
  t0: number;
  pausedAt: number;
  row: number;
  btn: number;
  picks: number[];
  cv: HTMLCanvasElement | null;
  key: string;
  frozen: HTMLCanvasElement | null;
  frozenKey: string;
}

interface PadIncomingMessage {
  type?: string;
  a?: string;
  tok?: string;
  n?: string;
  on?: boolean;
  amount?: number | string;
  src?: string;
  k?: string;
}

interface CouchKitWithSelftest extends CouchKitAPI {
  __selftest?: boolean;
}

(() => {
  'use strict';

  function get2d(cv: HTMLCanvasElement): CanvasRenderingContext2D {
    const g = cv.getContext('2d');
    if (!g) throw new Error('2D rendering context unavailable');
    return g;
  }

  const ctx = get2d(CouchKit.canvas);
  const clamp = (value: number, low: number, high: number): number => Math.max(low, Math.min(high, value));

  class HandEvaluator {
    static _cnt = new Int8Array(15);
    static _sm = new Int32Array(4);
    static _sn = new Int8Array(4);

    // Returns { rank, name, values, cards } for the best 5-card hand
    static evaluate(cards: Card[]): EvaluatedHand | null {
      if (cards.length < 5) return null;
      const combos = HandEvaluator._combinations(cards, 5);
      let best: EvaluatedHand | null = null;
      for (const combo of combos) {
        const result = HandEvaluator._evalFive(combo);
        if (!best || HandEvaluator.compare(result, best) > 0) {
          best = { ...result, cards: combo };
        }
      }
      return best;
    }

    // The exact 5 card objects forming the best hand; ties between equal combos favor `prefer` (hole cards).
    static winningFive(cards: Card[], prefer: Card[] = []): Card[] {
      const best = HandEvaluator.evaluate(cards);
      if (!best) return [];
      let pick = best.cards;
      let used = -1;
      for (const combo of HandEvaluator._combinations(cards, 5)) {
        if (HandEvaluator.compare(HandEvaluator._evalFive(combo), best) !== 0) continue;
        const n = combo.filter(c => prefer.includes(c)).length;
        if (n > used) {
          pick = combo;
          used = n;
        }
      }
      return pick;
    }

    // Fast integer score for 5–7 cards, ordered exactly like compare(evaluate(a), evaluate(b)).
    static score(cards: Card[]): number {
      const cnt = HandEvaluator._cnt.fill(0);
      const suitMask = HandEvaluator._sm.fill(0);
      const suitN = HandEvaluator._sn.fill(0);
      let mask = 0;
      for (const c of cards) {
        cnt[c.value]++;
        suitMask[c.suit] |= 1 << c.value;
        suitN[c.suit]++;
        mask |= 1 << c.value;
      }
      const high = (m: number): number => {
        if (m & (1 << 14)) m |= 2;
        for (let h = 14; h >= 5; h--) if (((m >> (h - 4)) & 31) === 31) return h;
        return 0;
      };
      const pack = (rank: number, ks: number[]): number => {
        let s = rank;
        for (let k = 0; k < 5; k++) s = s * 16 + (ks[k] || 0);
        return s;
      };
      let flush = -1;
      for (let s = 0; s < 4; s++) if (suitN[s] >= 5) flush = s;
      if (flush >= 0) {
        const sf = high(suitMask[flush]);
        if (sf) return pack(sf === 14 ? HAND_RANK.ROYAL_FLUSH : HAND_RANK.STRAIGHT_FLUSH, [sf]);
      }
      let quad = 0;
      const trips: number[] = [];
      const pairs: number[] = [];
      const singles: number[] = [];
      for (let v = 14; v >= 2; v--) {
        if (cnt[v] === 4) quad = v;
        else if (cnt[v] === 3) trips.push(v);
        else if (cnt[v] === 2) pairs.push(v);
        else if (cnt[v] === 1) singles.push(v);
      }
      if (quad) {
        let k = 0;
        for (let v = 14; v >= 2; v--) {
          if (v !== quad && cnt[v]) {
            k = v;
            break;
          }
        }
        return pack(HAND_RANK.FOUR_OF_A_KIND, [quad, k]);
      }
      if (trips.length && (trips.length > 1 || pairs.length)) {
        return pack(HAND_RANK.FULL_HOUSE, [trips[0], Math.max(trips[1] || 0, pairs[0] || 0)]);
      }
      if (flush >= 0) {
        const ks: number[] = [];
        for (let v = 14; v >= 2 && ks.length < 5; v--) if (suitMask[flush] & (1 << v)) ks.push(v);
        return pack(HAND_RANK.FLUSH, ks);
      }
      const st = high(mask);
      if (st) return pack(HAND_RANK.STRAIGHT, [st]);
      if (trips.length) return pack(HAND_RANK.THREE_OF_A_KIND, [trips[0], ...singles.slice(0, 2)]);
      if (pairs.length >= 2) {
        const kick = Math.max(pairs[2] || 0, singles[0] || 0);
        return pack(HAND_RANK.TWO_PAIR, [pairs[0], pairs[1], kick]);
      }
      if (pairs.length) return pack(HAND_RANK.PAIR, [pairs[0], ...singles.slice(0, 3)]);
      return pack(HAND_RANK.HIGH_CARD, singles.slice(0, 5));
    }

    // Win/tie equity share per player (sums to 1). Exact when the runout space is small, sampled otherwise.
    static equity(hands: Card[][], board: Card[]): number[] {
      const known = new Set(hands.flat().concat(board).map(c => c.suit * 16 + c.value));
      const unseen: Card[] = [];
      for (let s = 0; s < 4; s++) {
        for (let v = 2; v <= 14; v++) {
          if (!known.has(s * 16 + v)) unseen.push({ suit: s as Suit, value: v });
        }
      }
      const need = 5 - board.length;
      const share = hands.map(() => 0);
      const full = board.slice();
      const seven = hands.map(h => h.concat(full));
      const settle = (): void => {
        let best = -1;
        let tied = 0;
        const sc = seven.map(cs => HandEvaluator.score(cs));
        for (const s of sc) {
          if (s > best) {
            best = s;
            tied = 1;
          } else if (s === best) {
            tied++;
          }
        }
        for (let k = 0; k < sc.length; k++) if (sc[k] === best) share[k] += 1 / tied;
      };
      const place = (run: Card[]): void => {
        for (const cs of seven) for (let j = 0; j < need; j++) cs[7 - need + j] = run[j];
      };
      let trials = 0;
      if (need === 0) {
        settle();
        trials = 1;
      } else if (need === 1) {
        for (const a of unseen) {
          place([a]);
          settle();
          trials++;
        }
      } else if (need === 2) {
        for (let a = 0; a < unseen.length; a++) {
          for (let b = a + 1; b < unseen.length; b++) {
            place([unseen[a], unseen[b]]);
            settle();
            trials++;
          }
        }
      } else {
        const clock = (): number => (typeof performance !== 'undefined' && performance.now ? performance.now() : Date.now());
        const t0 = clock();
        const run: Card[] = [];
        const pool = unseen.slice();
        while (trials < 40 || (trials < 1500 && clock() - t0 < 5)) {
          for (let j = 0; j < need; j++) {
            const k = j + Math.floor(Math.random() * (pool.length - j));
            [pool[j], pool[k]] = [pool[k], pool[j]];
            run[j] = pool[j];
          }
          place(run);
          settle();
          trials++;
        }
      }
      return share.map(s => s / trials);
    }

    // Compare two hand results: >0 if a wins, <0 if b wins, 0 if tie
    static compare(a: HandEvalBase, b: HandEvalBase): number {
      if (a.rank !== b.rank) return a.rank - b.rank;
      for (let i = 0; i < a.values.length; i++) {
        if (a.values[i] !== b.values[i]) return a.values[i] - b.values[i];
      }
      return 0;
    }

    // Evaluate exactly 5 cards
    static _evalFive(cards: Card[]): HandEvalBase {
      const sorted = [...cards].sort((a, b) => b.value - a.value);
      const values = sorted.map(c => c.value);
      const suits = sorted.map(c => c.suit);

      const isFlush = suits.every(s => s === suits[0]);

      // Check straight (including A-2-3-4-5 wheel)
      let isStraight = false;
      let straightHigh = 0;
      if (values[0] - values[4] === 4 && new Set(values).size === 5) {
        isStraight = true;
        straightHigh = values[0];
      } else if (values[0] === 14 && values[1] === 5 && values[2] === 4 && values[3] === 3 && values[4] === 2) {
        isStraight = true;
        straightHigh = 5; // wheel
      }

      // Count ranks
      const counts: Record<number, number> = {};
      for (const v of values) counts[v] = (counts[v] || 0) + 1;
      const groups = Object.entries(counts)
        .map(([v, cnt]) => ({ value: parseInt(v, 10), count: cnt }))
        .sort((a, b) => b.count - a.count || b.value - a.value);

      if (isStraight && isFlush) {
        if (straightHigh === 14) {
          return { rank: HAND_RANK.ROYAL_FLUSH, name: 'Royal Flush', values: [14] };
        }
        return { rank: HAND_RANK.STRAIGHT_FLUSH, name: 'Straight Flush', values: [straightHigh] };
      }

      if (groups[0].count === 4) {
        return {
          rank: HAND_RANK.FOUR_OF_A_KIND,
          name: 'Four of a Kind',
          values: [groups[0].value, groups[1].value],
        };
      }

      if (groups[0].count === 3 && groups[1].count === 2) {
        return {
          rank: HAND_RANK.FULL_HOUSE,
          name: 'Full House',
          values: [groups[0].value, groups[1].value],
        };
      }

      if (isFlush) {
        return { rank: HAND_RANK.FLUSH, name: 'Flush', values };
      }

      if (isStraight) {
        return { rank: HAND_RANK.STRAIGHT, name: 'Straight', values: [straightHigh] };
      }

      if (groups[0].count === 3) {
        const kickers = groups.slice(1).map(g => g.value);
        return {
          rank: HAND_RANK.THREE_OF_A_KIND,
          name: 'Three of a Kind',
          values: [groups[0].value, ...kickers],
        };
      }

      if (groups[0].count === 2 && groups[1].count === 2) {
        const pairs = [groups[0].value, groups[1].value].sort((a, b) => b - a);
        return {
          rank: HAND_RANK.TWO_PAIR,
          name: 'Two Pair',
          values: [...pairs, groups[2].value],
        };
      }

      if (groups[0].count === 2) {
        const kickers = groups.slice(1).map(g => g.value);
        return {
          rank: HAND_RANK.PAIR,
          name: 'Pair',
          values: [groups[0].value, ...kickers],
        };
      }

      return { rank: HAND_RANK.HIGH_CARD, name: 'High Card', values };
    }

    // Generate all C(n,k) combinations
    static _combinations<T>(arr: readonly T[], k: number): T[][] {
      const result: T[][] = [];
      const combo: T[] = [];
      function recurse(start: number): void {
        if (combo.length === k) {
          result.push([...combo]);
          return;
        }
        for (let i = start; i < arr.length; i++) {
          combo.push(arr[i]);
          recurse(i + 1);
          combo.pop();
        }
      }
      recurse(0);
      return result;
    }

    // Quick hand strength estimate (0-1) for AI decisions
    // Uses hole cards + community cards available
    static handStrength(holeCards: Card[], communityCards: Card[]): number {
      const allCards = [...holeCards, ...communityCards];
      if (allCards.length < 2) return 0;

      // Pre-flop: estimate from hole cards only
      if (communityCards.length === 0) {
        return HandEvaluator._preFlopStrength(holeCards);
      }

      // Post-flop: evaluate actual hand
      if (allCards.length >= 5) {
        const result = HandEvaluator.evaluate(allCards);
        if (!result) return 0;
        // Map hand rank to 0-1 scale
        return 0.1 + (result.rank / HAND_RANK.ROYAL_FLUSH) * 0.85 + (result.values[0] / 14) * 0.05;
      }

      return HandEvaluator._preFlopStrength(holeCards) * 0.8;
    }

    static _preFlopStrength(holeCards: Card[]): number {
      const [a, b] = holeCards;
      const high = Math.max(a.value, b.value);
      const low = Math.min(a.value, b.value);
      const paired = a.value === b.value;
      const suited = a.suit === b.suit;
      const gap = high - low;

      let strength = 0;

      if (paired) {
        strength = 0.5 + (high / 14) * 0.45; // Pairs: 0.5-0.95
      } else {
        strength = ((high + low) / 28) * 0.55; // Base from card values
        if (suited) strength += 0.06;
        if (gap <= 2) strength += 0.04;
        if (gap >= 5) strength -= 0.05;
      }

      return clamp(strength, 0, 1);
    }
  }

  const ranks = ['', '', '2', '3', '4', '5', '6', '7', '8', '9', '10', 'J', 'Q', 'K', 'A'] as const;
  const words = ['', '', 'Two', 'Three', 'Four', 'Five', 'Six', 'Seven', 'Eight', 'Nine', 'Ten', 'Jack', 'Queen', 'King', 'Ace'] as const;

  function describe(cards: Card[]): string {
    if (!cards.length) return '';
    const result = HandEvaluator.evaluate(cards);
    const value = result ? result.values[0] : Math.max(...cards.map(card => card.value));
    const word = words[value];
    const plural = value === 6 ? 'Sixes' : word + 's';
    const rank = result ? result.rank : cards.length >= 2 ? Number(cards[0].value === cards[1].value) : 0;
    if (rank === 0) return word + ' high';
    if (rank === 1) return 'Pair of ' + plural;
    if (result && (rank === 4 || rank === 5 || rank === 8)) return result.name + ', ' + word + ' high';
    return result ? result.name : word + ' high';
  }

  const money = (n: number): string => '$' + String(n).replace(/\B(?=(\d{3})+(?!\d))/g, ',');
  const cast = ['Host', 'Fox', 'Alex', 'Maya', 'Sterling', 'Cleo'] as const;
  const GAMES: readonly GameMeta[] = [
    { id: 'holdem', name: "Texas Hold'em", label: "TEXAS HOLD'EM", room: 'Monte Carlo' },
    { id: 'blackjack', name: 'Blackjack', label: 'BLACKJACK', room: 'Midnight Velvet' },
    { id: 'rummy', name: 'Gin Rummy', label: 'GIN RUMMY', room: 'Sunlit Parlor' },
  ];
  const gameByName = (name: string): GameMeta => GAMES.find(g => g.name === name) || GAMES[0];
  const gameById = (id: GameId): GameMeta => GAMES.find(g => g.id === id) || GAMES[0];

  const GAME_OPTIONS: readonly GameName[] = GAMES.map(g => g.name);
  const STACK_OPTIONS: readonly number[] = [500, 1000, 2500];
  const BLIND_OPTIONS: readonly (readonly [number, number])[] = [[5, 10], [10, 20], [25, 50]];
  const SKILL_OPTIONS: readonly BotSkill[] = ['Off', 'Relaxed', 'Club', 'Shark'];
  const TIMER_OPTIONS: readonly number[] = [0, 30, 60];
  const ROOM_OPTIONS: readonly ThemeName[] = ['Monte Carlo', 'Home Game', 'Midnight Velvet', 'Sunlit Parlor'];
  const MOOD_OPTIONS: readonly MoodName[] = ['Clean', 'Warm Dust', 'Smoky Lounge', 'High Roller'];
  const MUSIC_OPTIONS: readonly number[] = [0, 0.22, 0.45, 0.75];
  const SFX_OPTIONS: readonly number[] = [0, 0.35, 0.7, 1.0];

  function setupRow<T>(
    key: SetupRowKey,
    label: string,
    options: readonly T[],
    show: (v: T) => string,
    pick: number,
    live?: boolean,
  ): SetupRow {
    return { key, label, options, showIndex: idx => show(options[idx]), pick, live };
  }

  const SETUP_ROWS: readonly SetupRow[] = [
    setupRow('game', 'GAME', GAME_OPTIONS, v => v, 0, true),
    setupRow('stack', 'STARTING STACK', STACK_OPTIONS, v => money(v), 1),
    setupRow('blinds', 'BLINDS', BLIND_OPTIONS, v => money(v[0]) + ' / ' + money(v[1]), 1),
    setupRow('skill', 'BOTS', SKILL_OPTIONS, v => (v === 'Off' ? 'Off (Humans)' : v), 2),
    setupRow('timer', 'TURN TIMER', TIMER_OPTIONS, v => (v ? v + 's' : 'Off'), 0),
    setupRow('theme', 'TABLE', ROOM_OPTIONS, v => v, 0, true),
    setupRow('mood', 'ATMOSPHERE', MOOD_OPTIONS, v => v, 2, true),
    setupRow('music', 'JAZZ MUSIC', MUSIC_OPTIONS, v => (v === 0 ? 'Off' : v <= 0.25 ? 'Low' : v <= 0.5 ? 'Med' : 'High'), 1, true),
    setupRow('sfx', 'SOUND FX', SFX_OPTIONS, v => (v === 0 ? 'Off' : v <= 0.4 ? 'Low' : v <= 0.75 ? 'Med' : 'High'), 2, true),
  ];

  const LIVE_PREFS_KEY = 'couchpoker_mood_v1';
  (function restoreLivePrefs() {
    try {
      const raw = localStorage.getItem(LIVE_PREFS_KEY);
      if (!raw) return;
      const p = JSON.parse(raw) as Record<string, unknown>;
      for (const r of SETUP_ROWS) {
        const val = p[r.key];
        if (r.live && typeof val === 'number' && Number.isInteger(val) && val >= 0 && val < r.options.length) {
          r.pick = val;
        }
      }
    } catch (_) {
      // Ignore storage errors on restricted hosts.
    }
  })();

  const SKILLS: Record<ActiveBotSkill, SkillParams> = {
    Relaxed: { noise: 0.2, bluff: 0.6, raise: 0.7, play: 0.75, fold: 0.7, odds: 0.95, size: 0.75 },
    Club: { noise: 0, bluff: 1, raise: 1, play: 1, fold: 1, odds: 0.65, size: 1 },
    Shark: { noise: 0, bluff: 1.3, raise: 1.15, play: 1.15, fold: 1.2, odds: 0.5, size: 1.15 },
  };
  const skillParams = (skill: BotSkill): SkillParams => SKILLS[skill === 'Off' ? 'Club' : skill];

  const rowIndex = (key: SetupRowKey): number => SETUP_ROWS.findIndex(r => r.key === key);

  const tableFrom = (picks: readonly number[]): TableConfig => {
    const blinds = BLIND_OPTIONS[picks[2]] || BLIND_OPTIONS[1];
    return {
      picks: picks.slice(),
      game: GAME_OPTIONS[picks[0]] || GAME_OPTIONS[0],
      stack: STACK_OPTIONS[picks[1]] ?? STACK_OPTIONS[1],
      blinds,
      skill: SKILL_OPTIONS[picks[3]] || SKILL_OPTIONS[2],
      timer: TIMER_OPTIONS[picks[4]] ?? TIMER_OPTIONS[0],
      theme: ROOM_OPTIONS[picks[5]] || ROOM_OPTIONS[0],
      mood: MOOD_OPTIONS[picks[6]] || MOOD_OPTIONS[2],
      music: MUSIC_OPTIONS[picks[7]] ?? MUSIC_OPTIONS[1],
      sfx: SFX_OPTIONS[picks[8]] ?? SFX_OPTIONS[2],
      sb: blinds[0],
      bb: blinds[1],
    };
  };

  let table: TableConfig = tableFrom(SETUP_ROWS.map(r => r.pick));
  let game: GameId = gameByName(table.game).id;
  let gameTarget: GameId = game;
  let roomPinned = false;
  let lastMusic: number | null = null;

  function applyLivePrefs(picks: readonly number[]): void {
    const t = tableFrom(picks);
    const saved: Partial<Record<SetupRowKey, number>> = {};
    table.game = t.game;
    table.theme = t.theme;
    table.mood = t.mood;
    table.music = t.music;
    table.sfx = t.sfx;
    SETUP_ROWS.forEach((r, k) => {
      if (!r.live) return;
      table.picks[k] = picks[k];
      saved[r.key] = picks[k];
    });
    try {
      localStorage.setItem(LIVE_PREFS_KEY, JSON.stringify(saved));
    } catch (_) {
      // Ignore storage errors on restricted hosts.
    }
    setTableTheme(t.theme, true, gameByName(t.game).id);
    if (typeof CouchKit.setSfxVolume === 'function') CouchKit.setSfxVolume(t.sfx);
    if (t.music === lastMusic) return;
    lastMusic = t.music;
    if (typeof CouchKit.setMusicVolume === 'function') CouchKit.setMusicVolume(t.music);
    if (t.music > 0 && typeof CouchKit.playMusic === 'function') CouchKit.playMusic('jazz', t.music);
    else if (t.music <= 0 && typeof CouchKit.stopMusic === 'function') CouchKit.stopMusic();
  }

  // Picking a game also lands on its signature room unless the player has chosen a room by hand.
  function chooseGame(id: GameId, picks: readonly number[] = table.picks): number[] {
    const g = gameById(id);
    const nextPicks = picks.slice();
    nextPicks[rowIndex('game')] = GAMES.indexOf(g);
    if (!roomPinned) nextPicks[rowIndex('theme')] = ROOM_OPTIONS.indexOf(g.room);
    return nextPicks;
  }

  function chooseRoom(name: ThemeName, picks: readonly number[] = table.picks): number[] {
    const nextPicks = picks.slice();
    nextPicks[rowIndex('theme')] = Math.max(0, ROOM_OPTIONS.indexOf(name));
    roomPinned = true;
    return nextPicks;
  }

  const profiles: readonly BotProfile[] = [
    { raise: 0.5, bluff: 0.15, fold: 0.15, play: 0.2, size: 0.8 },
    { raise: 0.2, bluff: 0.02, fold: 0.4, play: 0.45, size: 0.4 },
    { raise: 0.45, bluff: 0.4, fold: 0.1, play: 0.15, size: 0.85 },
    { raise: 0.55, bluff: 0.1, fold: 0.35, play: 0.4, size: 0.7 },
    { raise: 0.25, bluff: 0.08, fold: 0.3, play: 0.35, size: 0.33 },
  ];

  const seats: Seat[] = cast.map((name, i) => ({
    i,
    name,
    alias: '',
    stack: table.stack,
    slot: null,
    occ: 0,
    tok: null,
    seen: 0,
    left: 0,
    cards: [],
    fold: false,
    foldAt: -1e5,
    total: 0,
    wager: 0,
    last: null,
    badge: '',
    betAt: 0,
    flipAt: -1e5,
    peeking: false,
    peekAt: -1e5,
    tellRoll: NaN,
    bjBet: 20,
  }));

  let SB = table.sb;
  let BB = table.bb;
  let showcase = false;
  const streets = ['PRE-FLOP', 'FLOP', 'TURN', 'RIVER', 'SHOWDOWN'] as const;
  const HUMAN_ORDER = [0, 5, 1, 4, 2, 3] as const;
  const DROP_MS = 6500;
  const GRACE_MS = 20000;
  const AUTO_DEAL_MS = 9000;
  let deck: Card[] = [];
  let board: Card[] = [];
  let boardAt: number[] = [];
  let hand = 0;
  let dealer = 2;
  let small = 0;
  let big = 0;
  let street = 0;
  let actor = -1;
  let bet = 0;
  let raiseStep = BB;
  let now = 0;
  let due = 0;
  let turnAt = 0;
  let changed = 0;
  let sizing = 20;
  let tvFocus = 1;
  let peek = true;
  let banner = '';
  let detail = '';
  let showdown = false;
  let dealT0 = 0;
  let finishAt = 0;
  let dealAt = Infinity;
  let awards: number[] = Array(6).fill(0);
  const SWEEP_MS = 320;
  const RUNOUT_MS = 1150;
  const SHOW_MS = 2500;
  const SUITS = ['♠', '♦', '♥', '♣'] as const;
  let potSweeps: PotSweep[] = [];
  let potLandAt = -1e5;
  let runout = false;
  let equity: EquityState = { prev: null, cur: null, at: 0 };
  let spot: Set<Card> | null = null;
  let revealed = false;
  let endFocus = 0;

  const connected = (): boolean => seats.some(p => p.slot !== null);
  const pot = (): number => seats.reduce((sum, p) => sum + p.total, 0);
  const live = (): Seat[] => seats.filter(p => !p.fold);
  const mobile = (p: Seat): boolean => p.slot !== null;
  const localSeat = (p: Seat): boolean => p.i === 0 && !connected();
  const botsEnabled = (): boolean => table.skill !== 'Off';
  const activeSeat = (p: Seat): boolean => botsEnabled() || mobile(p) || localSeat(p);
  const botSeat = (p: Seat): boolean => botsEnabled() && !mobile(p) && !localSeat(p);
  const away = (p: Seat): boolean => !mobile(p) && !!p.tok && Date.now() - p.left < GRACE_MS;

  // Who sits at the current game's table: Hold'em seats everyone, Blackjack seats the Host, three regulars and
  // phones, and Gin Rummy is a heads-up match between seat 0 and Maya (or the second phone).
  const BJ_REGULARS: readonly number[] = [0, 1, 3, 4];
  function seated(p: Seat): boolean {
    if (game === 'blackjack') return BJ_REGULARS.includes(p.i) ? activeSeat(p) : p.i === 5 && mobile(p);
    if (game === 'rummy') return rm.players ? rm.players.includes(p.i) : rmPlayers().includes(p.i);
    return activeSeat(p);
  }

  const sfx = {
    gap(ms: number): void {
      CouchKit.playTone(100, ms, 0, 0);
    },
    heart(): void {
      CouchKit.playTone(72, 70, 0, 0.14, 58);
      sfx.gap(120);
      CouchKit.playTone(66, 110, 0, 0.11, 52);
    },
    swish(n: number): void {
      for (let k = 0; k < n; k++) {
        CouchKit.playNoise(46, 0.085, 1400);
        if (k < n - 1) sfx.gap(22);
      }
    },
    clink(n: number): void {
      for (let k = 0; k < n; k++) {
        CouchKit.playTone(1750 + Math.random() * 600, 20, 2, 0.05, 1350);
        CouchKit.playNoise(14, 0.045, 3600);
        if (k < n - 1) sfx.gap(26 + Math.random() * 20);
      }
    },
    check(): void {
      CouchKit.playNoise(14, 0.12, 650);
      CouchKit.playTone(150, 22, 0, 0.07, 95);
      sfx.gap(80);
      CouchKit.playNoise(14, 0.1, 650);
      CouchKit.playTone(140, 22, 0, 0.06, 90);
    },
    fold(): void {
      CouchKit.playNoise(120, 0.065, 950);
      CouchKit.playNoise(70, 0.03, 480);
    },
    chime(): void {
      CouchKit.playTone(880, 60, 0, 0.045);
      CouchKit.playTone(1318, 140, 0, 0.04, 1310);
    },
    win(): void {
      for (const f of [523, 659, 784]) CouchKit.playTone(f, 80, 2, 0.075);
      CouchKit.playTone(1047, 300, 0, 0.07, 1040);
      sfx.clink(3);
    },
    riffle(loud = 1, spacing = 90): void {
      for (let k = 0; k < 3; k++) {
        CouchKit.playTone(2200 + Math.random() * 500, 12, 2, 0.03 * loud, 1650);
        CouchKit.playNoise(10, 0.05 * loud, 4400);
        if (k < 2) sfx.gap(Math.max(30, spacing - 22));
      }
    },
    flick(): void {
      CouchKit.playNoise(28, 0.04, 2400);
    },
    riffleSwish(): void {
      CouchKit.playNoise(60, 0.05, 1800);
      sfx.gap(26);
      CouchKit.playNoise(42, 0.035, 2600);
    },
  };

  function next(from: number, predicate: (p: Seat) => boolean): number {
    for (let j = 1; j <= 6; j++) {
      const p = seats[(from + j) % 6];
      if (predicate(p)) return p.i;
    }
    return -1;
  }

  function pay(p: Seat, amount: number): void {
    const chips = Math.min(amount, p.stack);
    p.stack -= chips;
    p.total += chips;
    p.wager += chips;
    if (chips) p.betAt = now;
    changed = now;
  }

  function start(): void {
    const seatedList = seats.filter(activeSeat);
    if (seatedList.length < 2) {
      board = [];
      boardAt = [];
      potSweeps = [];
      potLandAt = -1e5;
      runout = false;
      equity = { prev: null, cur: null, at: 0 };
      spot = null;
      revealed = false;
      endFocus = 0;
      awards = Array(6).fill(0);
      for (const p of seats) {
        if (!p.stack) p.stack = table.stack;
        p.cards = [];
        p.fold = true;
        p.total = 0;
        p.wager = 0;
        p.last = null;
        p.badge = '';
        p.betAt = -1e5;
        p.flipAt = -1e5;
      }
      street = 4;
      actor = -1;
      bet = 0;
      showdown = false;
      banner = 'WAITING FOR PLAYERS';
      detail = 'Scan QR on another phone to deal';
      finishAt = now;
      dealAt = Infinity;
      tellHand();
      sync();
      return;
    }
    hand++;
    dealer = next(dealer, activeSeat);
    const headsUp = seatedList.length === 2;
    small = headsUp ? dealer : next(dealer, activeSeat);
    big = next(small, activeSeat);
    deck = [];
    for (let suit = 0; suit < 4; suit++) {
      for (let value = 2; value <= 14; value++) deck.push({ suit: suit as Suit, value });
    }
    for (let j = 51; j > 0; j--) {
      const k = Math.floor(Math.random() * (j + 1));
      [deck[j], deck[k]] = [deck[k], deck[j]];
    }
    const take = (s: Suit, v: number): Card => deck.splice(deck.findIndex(card => card.suit === s && card.value === v), 1)[0];
    const show = showcase && hand === 1;
    board = show ? [take(1, 13), take(3, 8), take(0, 4)] : [];
    boardAt = board.map(() => -1e5);
    dealT0 = show ? -1e5 : now;
    for (const p of seats) {
      if (!p.stack) p.stack = table.stack; // Cash-table rebuy between hands.
      const inHand = activeSeat(p);
      p.cards = inHand ? (show && !p.i ? [take(2, 13), take(0, 14)] : [deck.pop()!, deck.pop()!]) : [];
      p.fold = !inHand;
      p.foldAt = -1e5;
      p.total = 0;
      p.wager = 0;
      p.last = null;
      p.badge = '';
      p.betAt = -1e5;
      p.flipAt = -1e5;
    }
    awards = Array(6).fill(0);
    potSweeps = [];
    potLandAt = -1e5;
    runout = false;
    equity = { prev: null, cur: null, at: 0 };
    spot = null;
    revealed = false;
    endFocus = 0;
    street = show ? 1 : 0;
    bet = street ? 0 : BB;
    raiseStep = BB;
    if (street) {
      for (const p of seatedList) {
        pay(p, BB * 2);
        p.wager = 0;
      }
      for (const i of [4, 5]) {
        seats[i].last = 0;
        seats[i].badge = 'CHECK';
      }
    } else {
      pay(seats[small], SB);
      seats[small].badge = 'SB ' + money(SB);
      pay(seats[big], BB);
      seats[big].badge = 'BB ' + money(BB);
      sfx.clink(2);
    }
    showdown = false;
    banner = '';
    detail = '';
    finishAt = 0;
    dealAt = Infinity;
    tellHand();
    const firstActor = street ? 0 : headsUp ? small : next(big, activeSeat);
    turn(firstActor, street ? 0 : 950);
    if (!show) sfx.swish(3);
  }

  function newTable(): void {
    table = tableFrom(setup.picks);
    SB = table.sb;
    BB = table.bb;
    showcase = false;
    hand = 0;
    dealer = Math.floor(Math.random() * 6);
    bjAbort();
    bj.hand = 0;
    bj.shoe = [];
    rm.hand = 0;
    rm.matchOver = true;
    for (const p of seats) p.stack = table.stack;
    startGame();
  }

  function startGame(): void {
    if (game === 'blackjack') bjStart();
    else if (game === 'rummy') rmStart();
    else start();
  }

  // Leaving Hold'em mid-hand returns every contribution to its owner.
  function holdemAbort(): void {
    for (const p of seats) {
      if (street < 4) p.stack += p.total;
      p.total = 0;
      p.wager = 0;
      p.cards = [];
      p.fold = true;
      p.badge = '';
    }
    street = 4;
    actor = -1;
    showdown = false;
    runout = false;
    awards = Array(6).fill(0);
    potSweeps = [];
    board = [];
    boardAt = [];
    dealAt = Infinity;
    spot = null;
  }

  function activateGame(id: GameId): void {
    if (id === game) return;
    if (game === 'holdem') holdemAbort();
    else if (game === 'blackjack') bjAbort();
    game = id;
    gameTarget = id;
    holdAct.active = false;
    holdAct.fired = false;
    holdAct.id = -1;
    tvFocus = id === 'holdem' ? 1 : 0;
    banner = '';
    detail = '';
    rm.focus = 0;
    for (const p of seats) {
      p.badge = '';
      p.peeking = false;
    }
    startGame();
  }

  function limits(p: Seat): ActionLimits {
    const max = p.wager + p.stack;
    return {
      min: Math.min(max, bet + raiseStep),
      max,
      call: Math.min(p.stack, Math.max(0, bet - p.wager)),
      raise:
        max > bet &&
        (p.last === null || bet - p.last >= raiseStep) &&
        seats.some(q => q !== p && !q.fold && q.stack > 0),
    };
  }

  function turn(i: number, extra = 0): void {
    const p = i < 0 ? null : seats[i];
    actor = i;
    turnAt = now;
    due = now + extra + (p && botSeat(p) ? 650 + Math.random() * 650 : 650);
    sizing = p ? limits(p).min : 0;
    if (p && localSeat(p)) tvFocus = 1;
    if (p && !botSeat(p)) sfx.chime();
    if (p && botSeat(p)) tellThink(p);
    sync();
  }

  const chipCol = (a: number): ChipColor => (a >= 500 ? 'gold' : a >= 100 ? 'green' : 'red');
  const betChips = (a: number): number => clamp(Math.round(Math.sqrt(a) * 0.8), 1, 10);
  const cardName = (k: Card): string => ranks[k.value] + SUITS[k.suit];

  function sweepBets(): boolean {
    let any = false;
    for (const p of seats) {
      if (p.wager > 0) {
        const [x, y] = LAYOUT[p.i].bet;
        potSweeps.push({ x, y, amount: p.wager, col: chipCol(p.wager), n: betChips(p.wager), t0: now });
        any = true;
      }
    }
    if (any) {
      sfx.clink(1);
      potLandAt = now + SWEEP_MS;
    }
    return any;
  }

  function flip(list: Seat[]): void {
    for (const p of list) if (!(localSeat(p) && peek)) p.flipAt = now;
  }

  function percents(shares: number[]): number[] {
    const raw = shares.map(v => v * 100);
    const out = raw.map(Math.floor);
    let left = 100 - out.reduce((a, b) => a + b, 0);
    raw
      .map((v, k): [number, number] => [v - out[k], k])
      .sort((a, b) => b[0] - a[0])
      .forEach(([, k]) => {
        if (left > 0) {
          out[k]++;
          left--;
        }
      });
    return out;
  }

  function updateEquity(): void {
    const hands = live();
    const pct = percents(HandEvaluator.equity(hands.map(p => p.cards), board));
    const cur: (number | null)[] = Array(6).fill(null);
    hands.forEach((p, k) => {
      cur[p.i] = pct[k];
    });
    equity = { prev: equity.cur || cur, cur, at: board.length ? boardAt[boardAt.length - 1] + 280 : now };
  }

  function equityNow(i: number): number | null {
    const a = now >= equity.at ? equity.cur : equity.prev;
    return a ? a[i] : null;
  }

  function soloWinner(): Seat | null {
    if (street !== 4 || showdown) return null;
    const w = seats.filter(p => awards[p.i] > 0);
    return w.length === 1 ? w[0] : null;
  }

  const canShow = (p: Seat): boolean => !revealed && soloWinner() === p;

  function showCards(p: Seat): boolean {
    if (!canShow(p)) return false;
    revealed = true;
    endFocus = 0;
    p.flipAt = now;
    blip(1180);
    detail = 'Shows ' + p.cards.map(cardName).join(' ') + ',  ' + describe(p.cards.concat(board));
    if (dealAt - now < SHOW_MS) dealAt += SHOW_MS;
    sync();
    return true;
  }

  function finish(): void {
    sweepBets();
    const active = live();
    showdown = active.length > 1;
    street = 4;
    const scores = seats.map(p => (showdown && !p.fold ? HandEvaluator.evaluate(p.cards.concat(board)) : null));
    let prev = 0;
    awards = Array(6).fill(0);
    for (const level of [...new Set(seats.map(p => p.total))].sort((a, b) => a - b)) {
      const paid = seats.filter(p => p.total >= level);
      const pool = (level - prev) * paid.length;
      prev = level;
      let eligible = paid.filter(p => !p.fold);
      if (!pool) continue;
      if (active.length === 1) eligible = active;
      const best = eligible.reduce((a, b) => {
        const sa = scores[a.i];
        const sb = scores[b.i];
        return sa && sb && HandEvaluator.compare(sb, sa) > 0 ? b : a;
      });
      const bestScore = scores[best.i];
      const winners = eligible
        .filter(p => {
          if (p === best) return true;
          const sp = scores[p.i];
          return !!sp && !!bestScore && HandEvaluator.compare(sp, bestScore) === 0;
        })
        .sort((a, b) => ((a.i - dealer + 5) % 6) - ((b.i - dealer + 5) % 6));
      winners.forEach((p, j) => {
        awards[p.i] += Math.floor(pool / winners.length) + (j < pool % winners.length ? 1 : 0);
      });
    }
    const winners = seats.filter(p => awards[p.i]);
    for (const p of winners) p.stack += awards[p.i];
    banner =
      winners.length === 1
        ? winners[0].name + ' wins ' + money(pot())
        : winners.map(p => p.name).join(' + ') + ' split';
    detail = showdown
      ? winners.length === 1
        ? describe(winners[0].cards.concat(board))
        : winners.map(p => p.name + ' ' + money(awards[p.i])).join('   ')
      : 'All opponents folded';
    spot = null;
    revealed = false;
    endFocus = 0;
    if (showdown) {
      const best = active.reduce((a, b) => {
        const sa = scores[a.i];
        const sb = scores[b.i];
        return sa && sb && HandEvaluator.compare(sb, sa) > 0 ? b : a;
      });
      const bestScore = scores[best.i];
      const top = active.filter(p => {
        const sp = scores[p.i];
        return !!sp && !!bestScore && HandEvaluator.compare(sp, bestScore) === 0;
      });
      spot = new Set(top.flatMap(p => HandEvaluator.winningFive(p.cards.concat(board), p.cards)));
      if (!runout) flip(active);
    }
    finishAt = now;
    dealAt = now + AUTO_DEAL_MS;
    tellFinish(scores);
    sfx.win();
    CouchKit.haptic('success');
    turn(-1);
  }

  function advance(from: number): void {
    if (live().length === 1) return finish();
    const able = live().filter(p => p.stack > 0);
    const i = next(from, p => able.includes(p) && (p.wager < bet || (able.length > 1 && p.last === null)));
    if (i >= 0) return turn(i);
    if (street === 3) return finish();
    const delay = sweepBets() ? SWEEP_MS : 0;
    for (const p of seats) {
      p.wager = 0;
      p.last = null;
      if (!p.fold) p.badge = p.stack ? '' : 'ALL-IN';
    }
    bet = 0;
    raiseStep = BB;
    if (!runout && able.length <= 1) {
      // All-in runout: table the hands, show equity, then deal each street on a slow beat.
      runout = true;
      flip(live());
      updateEquity();
      sfx.heart();
      return turn(-1, RUNOUT_MS);
    }
    street++;
    deck.pop();
    const count = street === 1 ? 3 : 1;
    for (let j = 0; j < count; j++) {
      board.push(deck.pop()!);
      boardAt.push(now + delay + j * 135);
    }
    if (delay) sfx.gap(delay - 70);
    sfx.swish(count);
    if (runout) updateEquity();
    turn(able.length > 1 ? next(dealer, p => able.includes(p)) : -1, runout ? RUNOUT_MS : 480 + delay);
  }

  function act(action: string | undefined, amount?: number): void {
    if (actor < 0 || street === 4) return;
    const p = seats[actor];
    const l = limits(p);
    const potBefore = pot();
    const betBefore = bet;
    if (action === 'fold') {
      p.fold = true;
      p.foldAt = now;
      p.badge = 'FOLD';
      sfx.fold();
    } else if (action === 'call') {
      pay(p, l.call);
      p.badge = l.call ? 'CALL ' + money(l.call) : 'CHECK';
      if (l.call) sfx.clink(2);
      else sfx.check();
    } else if (action === 'raise' && l.raise && typeof amount === 'number' && Number.isFinite(amount)) {
      const total = clamp(Math.floor(amount), l.min, l.max);
      pay(p, total - p.wager);
      raiseStep = Math.max(raiseStep, total - bet);
      bet = total;
      p.badge = 'RAISE ' + money(total);
      sfx.clink(4);
    } else {
      return;
    }
    p.last = bet;
    if (!p.stack) p.badge = 'ALL-IN';
    if (mobile(p) || !p.i) CouchKit.haptic('light');
    tellAct(p, action === 'call' && !l.call ? 'check' : (action as TellAction), bet - betBefore, potBefore);
    advance(p.i);
  }

  const bluffOdds = (p: Seat): number => profiles[Math.max(0, p.i - 1)].bluff * 0.44 * skillParams(table.skill).bluff;

  function bot(p: Seat): void {
    const profile = profiles[Math.max(0, p.i - 1)];
    const sk = skillParams(table.skill);
    const l = limits(p);
    const strength = clamp(HandEvaluator.handStrength(p.cards, board) + (Math.random() * 2 - 1) * sk.noise, 0, 1);
    const roll = Number.isFinite(p.tellRoll) ? p.tellRoll : Math.random();
    p.tellRoll = NaN;
    const bluff = roll < bluffOdds(p);
    if (l.raise && ((strength > 0.45 && Math.random() < profile.raise * sk.raise) || bluff)) {
      act('raise', bet + Math.max(raiseStep, Math.round((pot() * profile.size * sk.size) / 10) * 10));
    } else if (
      l.call &&
      strength < (street ? profile.fold * sk.fold : profile.play * sk.play) &&
      l.call / (pot() + l.call) > strength * sk.odds
    ) {
      act('fold');
    } else {
      act('call');
    }
  }

  // ---------------------------------------------------------------- Rendering
  const W = 1280;
  const H = 720;
  const TAU = 2 * Math.PI;
  let c: CanvasRenderingContext2D = ctx;
  const IVORY = '#f1e8d6';
  const BRASS = '#d6b16a';
  const INK = '#1d1813';
  const FONTS: Record<FontWeight, string> = {
    m: '500 #px AvenirNext-Medium',
    d: '600 #px AvenirNext-DemiBold',
    b: '700 #px AvenirNext-Bold',
  };
  const font = (size: number, w?: FontWeight): string =>
    FONTS[w || 'd'].replace('#', String(size)) + ', "Avenir Next", "Helvetica Neue", sans-serif';
  const lerp = (a: number, b: number, t: number): number => a + (b - a) * t;
  const easeOut = (t: number): number => 1 - Math.pow(1 - clamp(t, 0, 1), 3);

  function withCtx(target: CanvasRenderingContext2D, fn: () => void): void {
    const saved = c;
    c = target;
    try {
      fn();
    } finally {
      c = saved;
    }
  }

  function canvas(w: number, h: number): HTMLCanvasElement {
    const cv = document.createElement('canvas');
    cv.width = w;
    cv.height = h;
    const g = get2d(cv);
    g.imageSmoothingEnabled = true;
    g.clearRect(0, 0, w, h);
    return cv;
  }

  function text(s: string, x: number, y: number, size: number, color: string, align: CanvasTextAlign = 'center', w: FontWeight = 'd'): void {
    c.font = font(size, w);
    c.fillStyle = color;
    c.textAlign = align;
    c.textBaseline = 'middle';
    c.fillText(s, x, y);
  }

  function measure(s: string, size: number, w: FontWeight = 'd'): number {
    c.font = font(size, w);
    return c.measureText(s).width;
  }

  function spaced(
    s: string,
    x: number,
    y: number,
    size: number,
    color: string,
    gap: number,
    align: CanvasTextAlign = 'center',
    w: FontWeight = 'd',
  ): number {
    c.font = font(size, w);
    const chars = [...s];
    const widths = chars.map(ch => c.measureText(ch).width);
    const total = widths.reduce((a, b) => a + b, 0) + gap * (chars.length - 1);
    let cx = align === 'center' ? x - total / 2 : align === 'right' ? x - total : x;
    c.fillStyle = color;
    c.textAlign = 'left';
    c.textBaseline = 'middle';
    chars.forEach((ch, k) => {
      c.fillText(ch, cx, y);
      cx += widths[k] + gap;
    });
    return total;
  }

  function lin(x0: number, y0: number, x1: number, y1: number, stops: readonly ColorStop[]): CanvasGradient {
    const g = c.createLinearGradient(x0, y0, x1, y1);
    for (const [o, col] of stops) g.addColorStop(o, col);
    return g;
  }

  function rad(x0: number, y0: number, r0: number, x1: number, y1: number, r1: number, stops: readonly ColorStop[]): CanvasGradient {
    const g = c.createRadialGradient(x0, y0, r0, x1, y1, r1);
    for (const [o, col] of stops) g.addColorStop(o, col);
    return g;
  }

  function rr(x: number, y: number, w: number, h: number, r: number): void {
    c.beginPath();
    c.roundRect(x, y, w, h, Math.min(r, w / 2, h / 2));
  }

  function fillRR(x: number, y: number, w: number, h: number, r: number, style: string | CanvasGradient): void {
    rr(x, y, w, h, r);
    c.fillStyle = style;
    c.fill();
  }

  function strokeRR(x: number, y: number, w: number, h: number, r: number, color: string, lw = 1): void {
    rr(x, y, w, h, r);
    c.strokeStyle = color;
    c.lineWidth = lw;
    c.stroke();
  }

  function disc(x: number, y: number, rx: number, ry: number, style: string | CanvasGradient): void {
    c.beginPath();
    c.ellipse(x, y, rx, ry, 0, 0, TAU);
    c.fillStyle = style;
    c.fill();
  }

  function ring(x: number, y: number, rx: number, ry: number, color: string, lw = 1): void {
    c.beginPath();
    c.ellipse(x, y, rx, ry, 0, 0, TAU);
    c.strokeStyle = color;
    c.lineWidth = lw;
    c.stroke();
  }

  function line(x: number, y: number, x2: number, y2: number, color: string, w = 1): void {
    c.beginPath();
    c.moveTo(x, y);
    c.lineTo(x2, y2);
    c.strokeStyle = color;
    c.lineWidth = w;
    c.stroke();
  }

  function polyPath(pts: readonly Point2[], close = true): void {
    c.beginPath();
    c.moveTo(pts[0][0], pts[0][1]);
    for (let k = 1; k < pts.length; k++) c.lineTo(pts[k][0], pts[k][1]);
    if (close) c.closePath();
  }

  function fillPoly(pts: readonly Point2[], style: string | CanvasGradient): void {
    polyPath(pts);
    c.fillStyle = style;
    c.fill();
  }

  function strokePoly(pts: readonly Point2[], color: string, w: number, close = true): void {
    polyPath(pts, close);
    c.strokeStyle = color;
    c.lineWidth = w;
    c.stroke();
  }

  const hexRGB = (h: string): [number, number, number] => {
    const n = parseInt(h.slice(1), 16);
    return [(n >> 16) & 255, (n >> 8) & 255, n & 255];
  };

  function mix(a: string, b: string, t: number): string {
    const A = hexRGB(a);
    const B = hexRGB(b);
    return 'rgb(' + A.map((v, k) => Math.round(v + (B[k] - v) * t)).join(',') + ')';
  }

  function ramp(stops: readonly ColorStop[], t: number): string {
    for (let k = 1; k < stops.length; k++) {
      if (t <= stops[k][0]) {
        const [o0, c0] = stops[k - 1];
        const [o1, c1] = stops[k];
        return mix(c0, c1, (t - o0) / (o1 - o0 || 1));
      }
    }
    return stops[stops.length - 1][1];
  }

  // Table outline: a capsule with elliptical end caps, sampled as a polyline so it can be lerped for perspective.
  const RAIL: CapsuleShape = { cx: 640, cy: 398, hw: 584, hh: 246, rx: 268 };
  const COLLAR: CapsuleShape = { cx: 640, cy: 373, hw: 503, hh: 190, rx: 226 };
  const FELT: CapsuleShape = { cx: 640, cy: 372, hw: 489, hh: 177, rx: 214 };
  const LINE: CapsuleShape = { cx: 640, cy: 374, hw: 388, hh: 114, rx: 120 };

  function shapeLerp(a: CapsuleShape, b: CapsuleShape, t: number): CapsuleShape {
    return {
      cx: lerp(a.cx, b.cx, t),
      cy: lerp(a.cy, b.cy, t),
      hw: lerp(a.hw, b.hw, t),
      hh: lerp(a.hh, b.hh, t),
      rx: lerp(a.rx, b.rx, t),
    };
  }

  function shapeInset(s: CapsuleShape, d: number): CapsuleShape {
    return { cx: s.cx, cy: s.cy, hw: s.hw - d, hh: s.hh - d, rx: Math.max(1, s.rx - d) };
  }

  function shapePts(s: CapsuleShape, n = 56): [number, number][] {
    const pts: [number, number][] = [];
    const xr = s.cx + s.hw - s.rx;
    const xl = s.cx - s.hw + s.rx;
    for (let k = 0; k <= n; k++) {
      const a = -Math.PI / 2 + (Math.PI * k) / n;
      pts.push([xr + s.rx * Math.cos(a), s.cy + s.hh * Math.sin(a)]);
    }
    for (let k = 0; k <= n; k++) {
      const a = Math.PI / 2 + (Math.PI * k) / n;
      pts.push([xl + s.rx * Math.cos(a), s.cy + s.hh * Math.sin(a)]);
    }
    return pts;
  }

  function fillShape(s: CapsuleShape, style: string | CanvasGradient): void {
    fillPoly(shapePts(s), style);
  }

  function clipShape(s: CapsuleShape): void {
    polyPath(shapePts(s));
    c.clip();
  }

  function tangent(cx: number, cy: number, r: number, px: number, py: number, left: boolean): Point2 {
    const d = Math.hypot(px - cx, py - cy);
    const th = Math.atan2(py - cy, px - cx);
    const a = Math.acos(Math.min(1, r / d));
    const p1: Point2 = [cx + r * Math.cos(th + a), cy + r * Math.sin(th + a)];
    const p2: Point2 = [cx + r * Math.cos(th - a), cy + r * Math.sin(th - a)];
    return (p1[0] < p2[0]) === left ? p1 : p2;
  }

  function suit(s: Suit, x: number, y: number, r: number, col: string): void {
    const circ = (dx: number, dy: number, rr0: number): void => {
      c.beginPath();
      c.arc(x + dx * r, y + dy * r, rr0 * r, 0, TAU);
      c.fillStyle = col;
      c.fill();
    };
    const lobes = (ly: number, lr: number, ty: number): void => {
      const L: Point2 = [x - 0.5 * r, y + ly * r];
      const R: Point2 = [x + 0.5 * r, y + ly * r];
      const tip: Point2 = [x, y + ty * r];
      circ(-0.5, ly, lr);
      circ(0.5, ly, lr);
      fillPoly(
        [tip, tangent(L[0], L[1], lr * r, tip[0], tip[1], true), L, R, tangent(R[0], R[1], lr * r, tip[0], tip[1], false)],
        col,
      );
    };
    const stem = (): void => fillPoly([[x, y + 0.02 * r], [x + 0.42 * r, y + r], [x - 0.42 * r, y + r]], col);
    if (s === 1) {
      fillPoly(
        [[0, -1], [0.3, -0.5], [0.68, 0], [0.3, 0.5], [0, 1], [-0.3, 0.5], [-0.68, 0], [-0.3, -0.5]].map(
          ([a, b]): Point2 => [x + a * r, y + b * r],
        ),
        col,
      );
      return;
    }
    if (s === 2) {
      lobes(-0.4, 0.52, 0.98);
      return;
    }
    if (s === 0) {
      lobes(0.2, 0.5, -1);
      stem();
      return;
    }
    circ(0, -0.5, 0.43);
    circ(-0.5, 0.12, 0.43);
    circ(0.5, 0.12, 0.43);
    circ(0, 0, 0.3);
    stem();
  }

  const suitColor = (s: Suit): string => (s === 1 || s === 2 ? '#c41f2b' : '#17140f');

  function cardFace(x: number, y: number, w: number, h: number, card: Card): void {
    const r = w * 0.09;
    fillRR(x + 1, y + 3, w, h, r, 'rgba(0,0,0,.32)');
    fillRR(x, y, w, h, r, lin(x, y, x, y + h, [[0, '#fffcf4'], [1, '#ede3cf']]));
    strokeRR(x + 0.5, y + 0.5, w - 1, h - 1, r, 'rgba(120,96,60,.4)', 1);
    const col = suitColor(card.suit);
    const rk = ranks[card.value];
    const size = w * (rk === '10' ? 0.27 : 0.32);
    const corner = (): void => {
      text(rk, x + w * 0.19, y + h * 0.15, size, col, 'center', 'b');
      suit(card.suit, x + w * 0.19, y + h * 0.3, w * 0.085, col);
    };
    corner();
    suit(card.suit, x + w * 0.52, y + h * 0.55, w * 0.21, col);
    c.save();
    c.translate(2 * x + w, 2 * y + h);
    c.rotate(Math.PI);
    corner();
    c.restore();
  }

  function makeBack(w: number, h: number): HTMLCanvasElement {
    const cv = canvas(w, h);
    withCtx(get2d(cv), () => {
      const r = w * 0.1;
      const ix = w * 0.075;
      const iw = w - 2 * ix;
      const ih = h - 2 * ix;
      fillRR(0, 0, w, h, r, lin(0, 0, 0, h, [[0, '#f6efdf'], [1, '#e6dcc6']]));
      fillRR(ix, ix, iw, ih, r * 0.6, lin(0, ix, 0, ix + ih, [[0, '#24375f'], [1, '#162447']]));
      c.save();
      rr(ix, ix, iw, ih, r * 0.6);
      c.clip();
      for (let d = -ih; d < iw + ih; d += 3.4) {
        line(ix + d, ix, ix + d + ih, ix + ih, 'rgba(214,180,108,.28)', 0.7);
        line(ix + d, ix + ih, ix + d + ih, ix, 'rgba(214,180,108,.28)', 0.7);
      }
      const cx = w / 2;
      const cy = h / 2;
      const dw = iw * 0.22;
      const dh = ih * 0.19;
      fillPoly([[cx, cy - dh - 3], [cx + dw + 3, cy], [cx, cy + dh + 3], [cx - dw - 3, cy]], '#182a52');
      fillPoly(
        [[cx, cy - dh], [cx + dw, cy], [cx, cy + dh], [cx - dw, cy]],
        lin(cx - dw, cy - dh, cx + dw, cy + dh, [[0, '#30508f'], [1, '#1c3364']]),
      );
      strokePoly([[cx, cy - dh], [cx + dw, cy], [cx, cy + dh], [cx - dw, cy]], '#d6b46c', 1.1);
      c.restore();
      strokeRR(ix + 2, ix + 2, iw - 4, ih - 4, r * 0.45, 'rgba(220,186,112,.85)', 1);
    });
    return cv;
  }

  function dashedRR(x: number, y: number, w: number, h: number, r: number, color: string): void {
    const seg = (x0: number, y0: number, x1: number, y1: number): void => {
      const len = Math.hypot(x1 - x0, y1 - y0);
      const n = Math.max(1, Math.floor(len / 9));
      for (let k = 0; k < n; k++) {
        const t0 = k / n;
        const t1 = (k + 0.55) / n;
        line(lerp(x0, x1, t0), lerp(y0, y1, t0), lerp(x0, x1, t1), lerp(y0, y1, t1), color, 1.2);
      }
    };
    seg(x + r, y, x + w - r, y);
    seg(x + w, y + r, x + w, y + h - r);
    seg(x + w - r, y + h, x + r, y + h);
    seg(x, y + h - r, x, y + r);
    for (const [cx, cy, a] of [
      [x + r, y + r, Math.PI],
      [x + w - r, y + r, -Math.PI / 2],
      [x + w - r, y + h - r, 0],
      [x + r, y + h - r, Math.PI / 2],
    ]) {
      c.beginPath();
      c.arc(cx, cy, r, a + 0.25, a + Math.PI / 2 - 0.25);
      c.strokeStyle = color;
      c.lineWidth = 1.2;
      c.stroke();
    }
  }

  const CHIP: Record<ChipColor, readonly [string, string, string]> = {
    red: ['#b4262f', '#6e1118', '#e2585c'],
    green: ['#1d7b4b', '#0d4428', '#3fae70'],
    gold: ['#d9aa3f', '#87641b', '#f6d77a'],
  };

  function chipStack(x: number, y: number, color: ChipColor, n: number, r = 19): void {
    if (n <= 0) return;
    const ry = r * 0.4;
    const th = r * 0.23;
    const [base, dark, light] = CHIP[color];
    for (let j = 0; j < n; j++) {
      const cy = y - j * th;
      disc(x, cy, r, ry, dark);
      c.fillStyle = dark;
      c.fillRect(x - r, cy - th, 2 * r, th);
      disc(x, cy - th, r, ry, base);
      c.fillStyle = '#f0e4c8';
      for (const a of [0.42, 1.25, 1.9, 2.72]) {
        const sx = x - r * Math.cos(a);
        const sw = Math.max(1, r * 0.3 * Math.sin(a));
        c.fillRect(sx - sw / 2, cy - th + ry * Math.sin(a), sw, th * 0.92);
      }
    }
    const ty = y - n * th;
    disc(x, ty, r, ry, base);
    for (let k = 0; k < 6; k++) {
      const a = (k / 6) * TAU + 0.3;
      disc(x + r * 0.8 * Math.cos(a), ty + ry * 0.8 * Math.sin(a), r * 0.13, ry * 0.2, '#f3e8cf');
    }
    ring(x, ty, r * 0.6, ry * 0.6, 'rgba(255,240,210,.55)', 1);
    disc(x, ty, r * 0.48, ry * 0.48, light);
    disc(x - r * 0.1, ty - ry * 0.12, r * 0.3, ry * 0.26, 'rgba(255,255,255,.18)');
  }

  // ---------------------------------------------------------------- Static backdrop (rendered once)
  function noiseTile(size: number, amp: number, twill: boolean, seed: number): HTMLCanvasElement {
    const cv = canvas(size, size);
    const g = get2d(cv);
    const img = g.createImageData(size, size);
    const d = img.data;
    let s = seed >>> 0;
    const rnd = (): number => ((s = (Math.imul(s, 1664525) + 1013904223) >>> 0) / 4294967296);
    for (let y = 0; y < size; y++) {
      for (let x = 0; x < size; x++) {
        let v = (rnd() - 0.5) * 2;
        if (twill) v = v * 0.65 + ((x + 2 * y) % 6 < 3 ? 0.32 : -0.32);
        const k = (y * size + x) * 4;
        const on = v > 0 ? 255 : 0;
        d[k] = d[k + 1] = d[k + 2] = on;
        d[k + 3] = Math.min(255, Math.abs(v) * amp);
      }
    }
    g.putImageData(img, 0, 0);
    return cv;
  }

  function tile(cv: HTMLCanvasElement, alpha: number): void {
    c.globalAlpha = alpha;
    for (let y = 0; y < H; y += cv.height) {
      for (let x = 0; x < W; x += cv.width) c.drawImage(cv, x, y);
    }
    c.globalAlpha = 1;
  }

  // Table rooms: palettes and lighting are data; one painter renders any of them.
  const THEMES: Record<ThemeName, ThemeDef> = {
    'Monte Carlo': {
      wall: [[0, '#10161f'], [0.5, '#0c1118'], [1, '#07090d']],
      panel: ['#141b26', '#0f151e', '#0c1119', '#111822'],
      edge: '150,170,210',
      molding: ['#1c2430', '#131922', '#07090d'],
      floor: ['#120f0f', '#060505'],
      roomGlow: '255,196,120',
      rail: [
        [0, '#100a07'],
        [0.06, '#22150e'],
        [0.18, '#432b1e'],
        [0.3, '#6c4831'],
        [0.4, '#5e3f2b'],
        [0.6, '#3c271a'],
        [0.8, '#2a1b12'],
        [0.94, '#1a110b'],
        [1, '#0e0805'],
      ],
      railBase: ['#24150e', '#080504'],
      railTex: 'leather',
      railGlow: '255,205,150',
      collar: [[0, '#250f07'], [0.2, '#62290f'], [0.5, '#8e4522'], [0.78, '#5f2610'], [1, '#200b04']],
      grain: ['rgba(25,8,2,.28)', 'rgba(214,130,74,.12)'],
      felt: ['#2f7f55', '#256d48', '#1a5538', '#103b27'],
      twill: true,
      feltNoise: 30,
      feltLight: '255,226,170',
      inlay: ['#b8924f', 'rgba(250,224,160,.45)'],
      ink: '196,224,204',
      lamp: 'brass',
      edgeTone: ['#3a1a0c', '#d6b16a'],
    },
    'Home Game': {
      wall: [[0, '#1d150f'], [0.5, '#160f0a'], [1, '#0a0705']],
      panel: ['#2a1d14', '#20160f', '#1a120c', '#22170f'],
      edge: '235,190,140',
      molding: ['#33241a', '#22170f', '#0a0705'],
      floor: ['#17100b', '#070504'],
      roomGlow: '255,180,96',
      rail: [
        [0, '#160b04'],
        [0.06, '#38200d'],
        [0.18, '#6c3d18'],
        [0.3, '#a4652e'],
        [0.4, '#8e5526'],
        [0.6, '#613717'],
        [0.8, '#42240e'],
        [0.94, '#261407'],
        [1, '#140a04'],
      ],
      railBase: ['#2e1a0c', '#0a0503'],
      railTex: 'worn',
      railGlow: '255,196,130',
      collar: [[0, '#2a0e06'], [0.2, '#6c2615'], [0.5, '#9a452b'], [0.78, '#652210'], [1, '#240a04']],
      grain: ['rgba(30,6,2,.3)', 'rgba(232,140,96,.13)'],
      felt: ['#4f8a41', '#407636', '#305d29', '#1d3b19'],
      twill: false,
      feltNoise: 38,
      feltLight: '255,214,140',
      inlay: ['#a8823f', 'rgba(246,214,150,.4)'],
      ink: '220,232,196',
      lamp: 'tiffany',
      edgeTone: ['#4a1c0e', '#c99a52'],
    },
    'Midnight Velvet': {
      wall: [[0, '#0c0b12'], [0.5, '#08080d'], [1, '#040406']],
      panel: ['#14131c', '#0e0e15', '#09090f', '#0e0e16'],
      edge: '176,176,226',
      molding: ['#1b1a24', '#111118', '#040406'],
      floor: ['#0d0a0d', '#040304'],
      roomGlow: '214,206,255',
      rail: [
        [0, '#050506'],
        [0.06, '#111114'],
        [0.18, '#22232a'],
        [0.3, '#3b3d46'],
        [0.4, '#32343c'],
        [0.6, '#212228'],
        [0.8, '#16161a'],
        [0.94, '#0c0c0e'],
        [1, '#050506'],
      ],
      railBase: ['#16161b', '#030304'],
      railTex: 'leather',
      railGlow: '210,214,240',
      collar: [[0, '#050404'], [0.2, '#191513'], [0.5, '#2e2724'], [0.78, '#181412'], [1, '#060505']],
      grain: ['rgba(0,0,0,.35)', 'rgba(190,170,160,.07)'],
      felt: ['#87263a', '#6c1b2d', '#4f1220', '#2c0911'],
      twill: false,
      feltNoise: 24,
      feltLight: '226,232,255',
      velvet: true,
      inlay: ['#b9bfc8', 'rgba(244,248,255,.55)'],
      ink: '244,212,214',
      lamp: 'silver',
      edgeTone: ['#0c0c10', '#c8ccd4'],
    },
    'Sunlit Parlor': {
      wall: [[0, '#2b2c27'], [0.5, '#22231f'], [1, '#121210']],
      panel: ['#35362f', '#2c2d27', '#262722', '#2e2f29'],
      edge: '255,240,210',
      molding: ['#3b3b33', '#2a2a25', '#121210'],
      floor: ['#211a12', '#0b0907'],
      roomGlow: '255,226,170',
      rail: [
        [0, '#1a0f05'],
        [0.06, '#3e260e'],
        [0.18, '#7c5122'],
        [0.3, '#b88340'],
        [0.4, '#a37035'],
        [0.6, '#744b21'],
        [0.8, '#4c3015'],
        [0.94, '#2c1b0b'],
        [1, '#180e05'],
      ],
      railBase: ['#3a250f', '#0c0704'],
      railTex: 'wood',
      railGlow: '255,226,170',
      collar: [[0, '#1c1006'], [0.2, '#4f3214'], [0.5, '#76501f'], [0.78, '#4a2f12'], [1, '#1a0f05']],
      grain: ['rgba(40,20,4,.3)', 'rgba(255,214,140,.14)'],
      felt: ['#56789a', '#476885', '#36536d', '#22374b'],
      twill: true,
      feltNoise: 34,
      feltLight: '255,236,200',
      inlay: ['#d2a957', 'rgba(255,236,180,.55)'],
      ink: '214,228,244',
      lamp: 'brass',
      lampDim: true,
      window: true,
      edgeTone: ['#4a2f12', '#e2bb68'],
    },
  };

  const THEME_NAMES: readonly ThemeName[] = ROOM_OPTIONS;
  const themeOf = (name: string): ThemeDef => THEMES[name as ThemeName] || THEMES['Monte Carlo'];
  let theme: ThemeDef = themeOf(table.theme);

  function panel(x: number, y: number, w: number, h: number, th: ThemeDef): void {
    const [o0, o1, i0, i1] = th.panel;
    const e = th.edge;
    c.fillStyle = lin(0, y, 0, y + h, [[0, o0], [1, o1]]);
    c.fillRect(x, y, w, h);
    line(x, y + 0.5, x + w, y + 0.5, 'rgba(' + e + ',.12)');
    line(x + 0.5, y, x + 0.5, y + h, 'rgba(' + e + ',.08)');
    line(x, y + h - 0.5, x + w, y + h - 0.5, 'rgba(0,0,0,.55)');
    line(x + w - 0.5, y, x + w - 0.5, y + h, 'rgba(0,0,0,.45)');
    const i = 12;
    c.fillStyle = lin(0, y + i, 0, y + h - i, [[0, i0], [1, i1]]);
    c.fillRect(x + i, y + i, w - 2 * i, h - 2 * i);
    line(x + i, y + i + 0.5, x + w - i, y + i + 0.5, 'rgba(0,0,0,.6)');
    line(x + i + 0.5, y + i, x + i + 0.5, y + h - i, 'rgba(0,0,0,.45)');
    line(x + i, y + h - i - 0.5, x + w - i, y + h - i - 0.5, 'rgba(' + e + ',.1)');
    line(x + w - i - 0.5, y + i, x + w - i - 0.5, y + h - i, 'rgba(' + e + ',.07)');
  }

  function lampShade(stops: readonly ColorStop[]): Point2[] {
    const prof: [number, number][] = [];
    const N = 24;
    for (let k = 0; k <= N; k++) {
      const t = k / N;
      prof.push([15 + 71 * Math.pow(t, 0.62), 46 + 62 * t]);
    }
    const pts: Point2[] = [...prof.map(([hw, y]): Point2 => [640 + hw, y]), ...prof.slice().reverse().map(([hw, y]): Point2 => [640 - hw, y])];
    fillPoly(pts, lin(552, 0, 728, 0, stops));
    return pts;
  }

  function lampGlow(rgbIn: string, rgbOut: string, a: number): void {
    c.save();
    c.globalCompositeOperation = 'lighter';
    c.translate(640, 128);
    c.scale(1, 0.42);
    c.fillStyle = rad(0, 0, 0, 0, 0, 260, [
      [0, 'rgba(' + rgbIn + ',' + (0.35 * a).toFixed(3) + ')'],
      [0.4, 'rgba(' + rgbOut + ',' + (0.12 * a).toFixed(3) + ')'],
      [1, 'rgba(0,0,0,0)'],
    ]);
    c.fillRect(-300, -300, 600, 600);
    c.restore();
  }

  function lamp(th: ThemeDef): void {
    line(640, 0, 640, 38, '#2b2722', 2.2);
    if (th.lamp === 'tiffany') {
      fillRR(632, 30, 16, 12, 4, lin(632, 0, 648, 0, [[0, '#1a1209'], [0.45, '#7a5a2e'], [1, '#140e07']]));
      const pts = lampShade([[0, '#2a1606'], [1, '#2a1606']]);
      c.save();
      polyPath(pts);
      c.clip();
      const glass = ['#d98a2a', '#7c9a3a', '#e2a640', '#a8361f', '#e2a640', '#7c9a3a'];
      for (let k = 0; k < 12; k++) {
        const a0 = Math.PI * (k / 12);
        const a1 = Math.PI * ((k + 1) / 12);
        fillPoly([[640, 28], [640 - Math.cos(a0) * 120, 128], [640 - Math.cos(a1) * 120, 128]], glass[k % 6]);
      }
      c.fillStyle = lin(0, 46, 0, 108, [
        [0, 'rgba(255,214,140,.15)'],
        [0.6, 'rgba(255,170,60,.28)'],
        [1, 'rgba(255,210,120,.42)'],
      ]);
      c.fillRect(540, 40, 200, 80);
      for (let k = 0; k <= 12; k++) {
        const a = (Math.PI * k) / 12;
        line(640, 28, 640 - Math.cos(a) * 120, 128, 'rgba(30,16,6,.85)', 1.3);
      }
      for (const yy of [64, 86]) {
        const hw = 15 + 71 * Math.pow((yy - 46) / 62, 0.62);
        line(640 - hw, yy, 640 + hw, yy, 'rgba(30,16,6,.85)', 1.4);
      }
      c.restore();
      strokePoly(pts, '#2a1606', 1.6);
      disc(640, 108, 86, 11, '#3a2210');
      disc(640, 109, 81, 8, rad(640, 109, 0, 640, 109, 82, [[0, '#fff1c8'], [0.5, '#f2b65a'], [1, '#8a4a14']]));
      ring(640, 108, 86, 11, 'rgba(200,140,70,.6)', 1.4);
      lampGlow('255,190,100', '255,150,60', 1.1);
      return;
    }
    if (th.lamp === 'silver') {
      fillRR(633, 30, 14, 16, 3, lin(633, 0, 647, 0, [[0, '#0d0d10'], [0.4, '#8a8f98'], [1, '#0b0b0d']]));
      fillPoly(
        [[626, 46], [654, 46], [704, 104], [576, 104]],
        lin(576, 0, 704, 0, [[0, '#060608'], [0.3, '#2a2c33'], [0.45, '#5c606a'], [0.6, '#22242a'], [1, '#060607']]),
      );
      disc(640, 104, 64, 9, '#141418');
      disc(640, 105, 59, 6.5, rad(640, 105, 0, 640, 105, 60, [[0, '#ffffff'], [0.5, '#dfe6ff'], [1, '#8890b0']]));
      ring(640, 104, 64, 9, 'rgba(220,226,240,.75)', 1.3);
      lampGlow('222,230,255', '255,214,170', 0.9);
      return;
    }
    fillRR(630, 32, 20, 14, 4, lin(630, 0, 650, 0, [[0, '#1a1712'], [0.4, '#6a5a46'], [1, '#15120e']]));
    const pts = lampShade([
      [0, '#0c0a08'],
      [0.22, '#3f362c'],
      [0.36, '#7a6851'],
      [0.5, '#3a3128'],
      [0.8, '#1a1612'],
      [1, '#0b0a08'],
    ]);
    fillPoly(pts, lin(0, 46, 0, 108, [[0, 'rgba(255,230,190,.10)'], [1, 'rgba(0,0,0,0)']]));
    disc(640, 108, 86, 12, '#2a2219');
    disc(640, 109, 81, 9, rad(640, 109, 0, 640, 109, 82, [[0, '#fff6dc'], [0.45, '#f6d590'], [1, '#a8732e']]));
    ring(640, 108, 86, 12, 'rgba(214,180,120,.55)', 1.4);
    lampGlow('255,214,150', '255,190,120', th.lampDim ? 0.55 : 1);
  }

  const WINDOW = { x: 236, y: 14, w: 176, h: 92 } as const;

  function windowPane(): void {
    const { x, y, w, h } = WINDOW;
    fillRR(x - 6, y - 5, w + 12, h + 10, 3, lin(0, y, 0, y + h, [[0, '#5a4a34'], [1, '#3a2e20']]));
    fillRR(x, y, w, h, 2, lin(x, y, x + w, y + h, [[0, '#fff8e6'], [0.55, '#f6e2b4'], [1, '#e8c98a']]));
    c.fillStyle = 'rgba(120,150,170,.18)';
    c.fillRect(x, y + h * 0.62, w, h * 0.38);
    for (const k of [1, 2]) {
      c.fillStyle = '#4a3a26';
      c.fillRect(x + (w * k) / 3 - 2, y, 4, h);
    }
    c.fillStyle = '#4a3a26';
    c.fillRect(x, y + h * 0.5 - 2, w, 4);
    c.save();
    c.globalCompositeOperation = 'lighter';
    c.fillStyle = rad(x + w / 2, y + h / 2, 10, x + w / 2, y + h / 2, 190, [
      [0, 'rgba(255,236,190,.22)'],
      [1, 'rgba(0,0,0,0)'],
    ]);
    c.fillRect(x - 200, 0, w + 400, h + 220);
    c.restore();
  }

  function windowBeams(): void {
    c.save();
    c.globalCompositeOperation = 'lighter';
    const { x, y, w, h } = WINDOW;
    for (let k = 0; k < 3; k++) {
      const x0 = x + (k * w) / 3 + 4;
      const x1 = x0 + w / 3 - 8;
      const sx = 520;
      const sy = 560;
      const g = c.createLinearGradient(x0, y + h, x0 + sx * 0.7, y + h + sy);
      g.addColorStop(0, 'rgba(255,232,176,.16)');
      g.addColorStop(0.55, 'rgba(255,220,150,.09)');
      g.addColorStop(1, 'rgba(255,210,140,0)');
      fillPoly([[x0, y + h], [x1, y + h], [x1 + sx, y + h + sy], [x0 + sx - 40, y + h + sy]], g);
    }
    c.restore();
  }

  function paintRoom(th: ThemeDef): void {
    c.fillStyle = lin(0, 0, 0, H, th.wall);
    c.fillRect(0, 0, W, H);
    for (let x = -52; x < W; x += 212) panel(x, 8, 196, 84, th);
    const [m0, m1, m2] = th.molding;
    c.fillStyle = lin(0, 98, 0, 114, [[0, m0], [0.4, m1], [1, m2]]);
    c.fillRect(0, 98, W, 16);
    line(0, 98.5, W, 98.5, 'rgba(' + th.edge + ',.14)');
    for (let x = -52; x < W; x += 212) panel(x, 124, 196, 268, th);
    c.fillStyle = lin(0, 400, 0, H, [[0, th.floor[0]], [1, th.floor[1]]]);
    c.fillRect(0, 400, W, H - 400);
    line(0, 400.5, W, 400.5, 'rgba(0,0,0,.8)', 2);
    for (let k = -16; k <= 16; k++) {
      const xb = 640 + k * 96;
      const t = (400 - H) / (150 - H);
      line(lerp(xb, 640, t), 400, xb, H, 'rgba(255,230,200,.035)', 1);
    }
    if (th.window) windowPane();
    c.save();
    c.globalCompositeOperation = 'lighter';
    c.fillStyle = rad(640, 130, 0, 640, 130, 560, [
      [0, 'rgba(' + th.roomGlow + ',.16)'],
      [0.5, 'rgba(' + th.roomGlow + ',.05)'],
      [1, 'rgba(0,0,0,0)'],
    ]);
    c.fillRect(0, 0, W, H);
    c.restore();
  }

  const RAIL_BASE: CapsuleShape = { cx: 640, cy: 416, hw: 580, hh: 246, rx: 266 };

  function paintTable(th: ThemeDef): void {
    for (let k = 0; k < 12; k++) {
      fillShape({ cx: 640, cy: 420 + k, hw: 596 + k * 5, hh: 254 + k * 3.5, rx: 276 + k * 3 }, 'rgba(0,0,0,.07)');
    }
    fillShape(RAIL_BASE, lin(0, 500, 0, 664, [[0, th.railBase[0]], [1, th.railBase[1]]]));
    for (let k = 0; k <= 30; k++) {
      const t = k / 30;
      fillShape(shapeLerp(RAIL, COLLAR, t), ramp(th.rail, t));
    }
    c.save();
    clipShape(RAIL);
    let seed = 31;
    const rnd = (): number => ((seed = (Math.imul(seed, 1664525) + 1013904223) >>> 0) / 4294967296);
    if (th.railTex === 'wood') {
      for (let k = 0; k < 70; k++) {
        strokePoly(
          shapePts(shapeLerp(RAIL, COLLAR, 0.03 + rnd() * 0.94), 48),
          k % 2 ? 'rgba(40,20,4,.3)' : 'rgba(255,214,140,.13)',
          0.8,
        );
      }
      tile(noiseTile(240, 14, false, 11), 0.4);
    } else {
      tile(noiseTile(240, 26, false, 7), 0.55);
      if (th.railTex === 'worn') {
        for (let k = 0; k < 26; k++) {
          const a = rnd() * TAU;
          const s = shapeLerp(RAIL, COLLAR, 0.2 + rnd() * 0.4);
          const x = s.cx + Math.cos(a) * (s.hw - 20);
          const y = s.cy + Math.sin(a) * s.hh;
          disc(x, y, 10 + rnd() * 22, 4 + rnd() * 8, 'rgba(255,214,160,' + (0.025 + rnd() * 0.035).toFixed(3) + ')');
        }
      }
    }
    c.globalCompositeOperation = 'lighter';
    c.fillStyle = rad(640, 190, 0, 640, 190, 600, [
      [0, 'rgba(' + th.railGlow + ',.2)'],
      [0.6, 'rgba(' + th.railGlow + ',.04)'],
      [1, 'rgba(0,0,0,0)'],
    ]);
    c.fillRect(0, 0, W, H);
    c.globalCompositeOperation = 'source-over';
    c.fillStyle = lin(0, 470, 0, 650, [[0, 'rgba(0,0,0,0)'], [1, 'rgba(0,0,0,.3)']]);
    c.fillRect(0, 470, W, 200);
    c.restore();

    for (let k = 0; k <= 10; k++) {
      const t = k / 10;
      fillShape(shapeLerp(COLLAR, FELT, t), ramp(th.collar, t));
    }
    c.save();
    clipShape(COLLAR);
    seed = 99;
    for (let k = 0; k < 46; k++) {
      strokePoly(shapePts(shapeLerp(COLLAR, FELT, 0.08 + rnd() * 0.84), 40), th.grain[k % 2], 0.7);
    }
    c.globalCompositeOperation = 'lighter';
    c.fillStyle = rad(640, 210, 0, 640, 210, 520, [[0, 'rgba(' + th.railGlow + ',.14)'], [1, 'rgba(0,0,0,0)']]);
    c.fillRect(0, 0, W, H);
    c.restore();

    const [f0, f1, f2, f3] = th.felt;
    fillShape(FELT, rad(640, 300, 0, 640, 330, 600, [[0, f0], [0.34, f1], [0.7, f2], [1, f3]]));
    c.save();
    clipShape(FELT);
    tile(noiseTile(240, th.feltNoise, th.twill, 4242), 0.75);
    c.globalCompositeOperation = 'lighter';
    if (th.velvet) {
      c.fillStyle = rad(560, 250, 0, 600, 300, 520, [
        [0, 'rgba(255,170,190,.09)'],
        [0.5, 'rgba(255,140,170,.03)'],
        [1, 'rgba(0,0,0,0)'],
      ]);
      c.fillRect(0, 0, W, H);
      c.fillStyle = rad(640, 330, 0, 640, 330, 300, [
        [0, 'rgba(' + th.feltLight + ',.12)'],
        [0.7, 'rgba(' + th.feltLight + ',.04)'],
        [1, 'rgba(0,0,0,0)'],
      ]);
      c.fillRect(0, 0, W, H);
    } else {
      c.fillStyle = rad(640, 290, 0, 640, 300, 420, [
        [0, 'rgba(' + th.feltLight + ',.1)'],
        [0.6, 'rgba(' + th.feltLight + ',.03)'],
        [1, 'rgba(0,0,0,0)'],
      ]);
      c.fillRect(0, 0, W, H);
    }
    c.restore();
    for (let k = 0; k < 12; k++) {
      strokePoly(shapePts(shapeInset(FELT, k * 1.4)), 'rgba(0,0,0,' + (0.34 * Math.pow(1 - k / 12, 2)).toFixed(3) + ')', 1.6);
    }

    const top = LINE.cy - LINE.hh;
    const run: Point2[] = [[640 + 168, top], ...shapePts(LINE, 64), [640 - 168, top]];
    strokePoly(run.map(([x, y]): Point2 => [x, y + 1.4]), 'rgba(0,0,0,.35)', 2.2, false);
    strokePoly(run, th.inlay[0], 1.8, false);
    strokePoly(run.map(([x, y]): Point2 => [x, y - 0.4]), th.inlay[1], 0.6, false);
  }

  function paintOverlay(th: ThemeDef): void {
    if (th.window) windowBeams();
    c.fillStyle = rad(640, 360, 360, 640, 360, 900, [[0, 'rgba(0,0,0,0)'], [1, 'rgba(2,3,6,.6)']]);
    c.fillRect(0, 0, W, H);
    lamp(th);
  }

  function buildBackdrop(th: ThemeDef): HTMLCanvasElement {
    const cv = canvas(W, H);
    withCtx(get2d(cv), () => {
      paintRoom(th);
      paintTable(th);
      paintOverlay(th);
    });
    return cv;
  }

  // ---------------------------------------------------------------- Table flip: the tabletop turns over on its long axis to reveal the next room.
  const FLIP_MS = 650;
  const FLIP_Y = 355;
  const bgCache = new Map<ThemeName, HTMLCanvasElement>();
  let bgName: ThemeName = table.theme;
  let tableFlip: TableFlipState | null = null;
  let flipRooms: [HTMLCanvasElement, HTMLCanvasElement] | null = null;

  function backdropFor(name: ThemeName): HTMLCanvasElement {
    let cv = bgCache.get(name);
    if (!cv) {
      cv = buildBackdrop(themeOf(name));
      bgCache.set(name, cv);
    }
    return cv;
  }

  function paintFlipRoom(cv: HTMLCanvasElement, name: ThemeName): void {
    const g = get2d(cv);
    g.clearRect(0, 0, W, H);
    withCtx(g, () => {
      const th = themeOf(name);
      paintRoom(th);
      paintOverlay(th);
    });
  }

  // Flips the tabletop to a room and/or game; the game itself swaps at the edge-on midpoint.
  function setTableTheme(name: ThemeName, animate: boolean, gid: GameId = gameTarget): void {
    const resolvedName: ThemeName = THEMES[name] ? name : THEME_NAMES[0];
    if (!bg || !animate) {
      bgName = resolvedName;
      theme = themeOf(resolvedName);
      if (bg) bg = backdropFor(resolvedName);
      tableFlip = null;
      gameTarget = gid;
      if (gid !== game) activateGame(gid);
      return;
    }
    if (resolvedName === bgName && gid === gameTarget) return;
    if (!flipRooms) flipRooms = [canvas(W, H), canvas(W, H)];
    const retarget = !!tableFlip && !tableFlip.swapped;
    const toCanvas = backdropFor(resolvedName);
    if (!retarget) {
      const fromName: ThemeName = tableFlip ? tableFlip.toName : bgName;
      paintFlipRoom(flipRooms[0], fromName);
      tableFlip = {
        from: tableFlip ? tableFlip.to : bg,
        fromName,
        to: toCanvas,
        toName: resolvedName,
        game: gid,
        t0: now,
        swapped: false,
      };
      sfx.riffle(0.8, 70);
    } else if (tableFlip) {
      tableFlip.to = toCanvas;
      tableFlip.toName = resolvedName;
      tableFlip.game = gid;
    }
    paintFlipRoom(flipRooms[1], resolvedName);
    bgName = resolvedName;
    gameTarget = gid;
  }

  function flipProgress(): number {
    return tableFlip ? clamp((now - tableFlip.t0) / FLIP_MS, 0, 1) : 1;
  }

  function flipScale(t: number): number {
    return t < 0.5 ? 1 - Math.pow(t * 2, 3) : easeOut((t - 0.5) * 2);
  }

  function updateFlip(): void {
    if (!tableFlip) return;
    const t = flipProgress();
    if (t >= 0.5 && !tableFlip.swapped) {
      tableFlip.swapped = true;
      theme = themeOf(tableFlip.toName);
      CouchKit.playTone(95, 70, 0, 0.14, 52);
      CouchKit.playNoise(55, 0.08, 420);
      if (tableFlip.game && tableFlip.game !== game) activateGame(tableFlip.game);
    }
    if (t >= 1) {
      bg = tableFlip.to;
      theme = themeOf(tableFlip.toName);
      tableFlip = null;
      sfx.riffleSwish();
    }
  }

  function tablePath(): void {
    c.beginPath();
    for (const s of [RAIL, RAIL_BASE]) {
      const pts = shapePts(s, 48);
      c.moveTo(pts[0][0], pts[0][1]);
      for (let k = 1; k < pts.length; k++) c.lineTo(pts[k][0], pts[k][1]);
      c.closePath();
    }
  }

  function flipTransform(s: number): void {
    c.translate(0, FLIP_Y);
    c.scale(1, Math.max(0.002, s));
    c.translate(0, -FLIP_Y);
  }

  function drawFlipBackdrop(): void {
    const f = tableFlip;
    if (!f || !flipRooms) return;
    const t = flipProgress();
    const s = flipScale(t);
    const src = t < 0.5 ? f.from : f.to;
    const mixT = t < 0.15 ? 0 : t > 0.85 ? 1 : (t - 0.15) / 0.7;
    c.drawImage(flipRooms[0], 0, 0);
    if (mixT > 0) {
      c.globalAlpha = mixT * mixT * (3 - 2 * mixT);
      c.drawImage(flipRooms[1], 0, 0);
      c.globalAlpha = 1;
    }
    c.fillStyle = 'rgba(3,2,2,' + (0.46 * Math.sin(t * Math.PI)).toFixed(3) + ')';
    c.fillRect(0, 0, W, H);
    c.save();
    flipTransform(Math.max(s, 0.04));
    fillShape({ cx: 640, cy: 432, hw: 610, hh: 268, rx: 286 }, 'rgba(0,0,0,' + (0.28 * (1 - s) + 0.12).toFixed(3) + ')');
    c.restore();
    c.save();
    flipTransform(s);
    tablePath();
    c.clip();
    c.drawImage(src, 0, 0);
    const shade = (1 - s) * 0.72;
    if (shade > 0.004) {
      c.fillStyle = 'rgba(0,0,0,' + shade.toFixed(3) + ')';
      c.fillRect(0, 0, W, H);
    }
    if (t >= 0.5) {
      c.fillStyle = 'rgba(255,232,190,' + (0.1 * (1 - s)).toFixed(3) + ')';
      c.fillRect(0, 0, W, H);
    }
    c.restore();
    const edge = clamp(1 - s / 0.22, 0, 1);
    if (edge > 0) {
      const th = t < 0.5 ? themeOf(f.fromName) : themeOf(f.toName);
      const hh = 2 + 4 * edge;
      c.globalAlpha = edge;
      fillRR(
        58,
        FLIP_Y - hh,
        1164,
        hh * 2,
        hh,
        lin(0, FLIP_Y - hh, 0, FLIP_Y + hh, [[0, th.edgeTone[0]], [0.5, th.edgeTone[1]], [1, th.edgeTone[0]]]),
      );
      c.globalAlpha = 1;
    }
    const flash = clamp(1 - Math.abs(t - 0.5) / 0.07, 0, 1);
    if (flash > 0) {
      line(70, FLIP_Y, 1210, FLIP_Y, 'rgba(255,240,200,' + (0.95 * flash).toFixed(3) + ')', 1.4);
      c.save();
      c.globalCompositeOperation = 'lighter';
      c.fillStyle = lin(0, FLIP_Y - 14, 0, FLIP_Y + 14, [
        [0, 'rgba(255,220,160,0)'],
        [0.5, 'rgba(255,220,160,' + (0.22 * flash).toFixed(3) + ')'],
        [1, 'rgba(255,220,160,0)'],
      ]);
      c.fillRect(60, FLIP_Y - 14, 1160, 28);
      c.restore();
    }
  }

  // ---------------------------------------------------------------- Dynamic layer (vector art rasterized once into cached sprites)
  const CW = 56;
  const CH = 76;
  const BOARD = { x: 433, y: 334, w: 74, h: 100, gap: 10 } as const;
  const DECK: Point2 = [640, 236];
  const LAYOUT: readonly HoldemSeatLayout[] = [
    { x: 358, y: 606, cx: 380, cy: 526, rot: [-0.09, 0.07], puck: [470, 552], bet: [404, 456], tag: 1 },
    { x: 110, y: 361, cx: 292, cy: 370, rot: [-0.06, 0.1], puck: [300, 300], bet: [358, 430], tag: 1 },
    { x: 342, y: 143, cx: 372, cy: 232, rot: [-0.1, 0.06], puck: [452, 214], bet: [452, 298], tag: -1 },
    { x: 942, y: 143, cx: 922, cy: 232, rot: [-0.06, 0.1], puck: [1004, 256], bet: [828, 298], tag: -1 },
    { x: 1170, y: 361, cx: 988, cy: 370, rot: [-0.1, 0.06], puck: [982, 300], bet: [922, 430], tag: 1 },
    { x: 921, y: 606, cx: 912, cy: 524, rot: [-0.07, 0.09], puck: [810, 552], bet: [868, 456], tag: 1 },
  ];
  // Blackjack: the dealer and shoe sit at the top; players ring the lower rail (seat 3 Maya moves to the
  // bottom-right chair and seat 5 opens at the top-left for a phone).
  const BJ_LAYOUT: readonly (BjSeatLayout | null)[] = [
    { x: 358, y: 606, cx: 454, cy: 452, bet: [476, 550], tag: 1 },
    { x: 110, y: 361, cx: 282, cy: 378, bet: [304, 490], tag: 1, rest: [214, 444] },
    null,
    { x: 921, y: 606, cx: 792, cy: 452, bet: [770, 550], tag: 1, rest: [1000, 548] },
    { x: 1170, y: 361, cx: 900, cy: 382, bet: [928, 492], tag: 1, rest: [1056, 450] },
    { x: 342, y: 143, cx: 392, cy: 246, bet: [312, 300], tag: -1 },
  ];
  // Gin Rummy: heads-up, seat 0 at the bottom-left rail and the opponent (seat 3 or 5) at top-centre.
  const RM_LAYOUT: readonly (RmSeatLayout | null)[] = [
    { x: 206, y: 612, tag: 1 },
    null,
    null,
    { x: 640, y: 146, tag: -1 },
    null,
    { x: 640, y: 146, tag: -1 },
  ];
  const LAY = (): readonly (AnySeatLayout | null)[] =>
    game === 'blackjack' ? BJ_LAYOUT : game === 'rummy' ? RM_LAYOUT : LAYOUT;
  const seatXY = (i: number): [number, number] => {
    const L = LAY()[i] || LAYOUT[i];
    return [L.x, L.y];
  };

  let bg: HTMLCanvasElement | null = null;
  let backSprite: HTMLCanvasElement | null = null;
  let qrCanvas: HTMLCanvasElement | null = null;
  let qrKey = '';
  let padUrl = '';
  let joinUrl = '';
  let nextUrlCheck = 0;

  const sprites = new Map<string, HTMLCanvasElement>();
  const SPRITE_LIMIT = 360;

  function sprite(key: string, w: number, h: number, paint: () => void): HTMLCanvasElement {
    let cv = sprites.get(key);
    if (cv) {
      sprites.delete(key);
      sprites.set(key, cv);
      return cv;
    }
    cv = canvas(Math.ceil(w), Math.ceil(h));
    withCtx(get2d(cv), paint);
    sprites.set(key, cv);
    if (sprites.size > SPRITE_LIMIT) {
      const oldest = sprites.entries().next().value;
      if (oldest) {
        const [oldKey, old] = oldest;
        sprites.delete(oldKey);
        old.width = 0;
        old.height = 0;
      }
    }
    return cv;
  }

  function blit(cv: HTMLCanvasElement, x: number, y: number): void {
    c.imageSmoothingEnabled = false;
    c.drawImage(cv, Math.round(x), Math.round(y));
    c.imageSmoothingEnabled = true;
  }

  const cardKey = (card: Card): string => card.suit + ':' + card.value;
  const cardSprite = (card: Card, w: number, h: number): HTMLCanvasElement =>
    sprite('card' + w + ':' + cardKey(card), w + 4, h + 6, () => cardFace(2, 1, w, h, card));

  function chipSprite(col: ChipColor, n: number, r: number): { cv: HTMLCanvasElement; ox: number; oy: number } {
    const th = r * 0.23;
    const ry = r * 0.4;
    const h = Math.ceil(n * th + 2 * ry + 5);
    return {
      cv: sprite('chip' + col + n + ':' + r, 2 * r + 4, h, () => chipStack(r + 2, h - ry - 2, col, n, r)),
      ox: r + 2,
      oy: h - ry - 2,
    };
  }

  function drawChips(x: number, y: number, col: ChipColor, n: number, r: number): void {
    if (n <= 0) return;
    const s = chipSprite(col, n, r);
    blit(s.cv, x - s.ox, y - s.oy);
  }

  // ---------------------------------------------------------------- Bot characters: Art-Deco portraits, gaze, expressions and table tells
  // The CouchKit canvas has no curve primitives, so curves are flattened into short line runs.
  let penX = 0;
  let penY = 0;
  function mv(x: number, y: number): void {
    c.moveTo(x, y);
    penX = x;
    penY = y;
  }
  function ln(x: number, y: number): void {
    c.lineTo(x, y);
    penX = x;
    penY = y;
  }
  function qd(cx: number, cy: number, x: number, y: number, n = 8): void {
    for (let k = 1; k <= n; k++) {
      const t = k / n;
      const u = 1 - t;
      c.lineTo(u * u * penX + 2 * u * t * cx + t * t * x, u * u * penY + 2 * u * t * cy + t * t * y);
    }
    penX = x;
    penY = y;
  }
  function bz(ax: number, ay: number, bx: number, by: number, x: number, y: number, n = 10): void {
    for (let k = 1; k <= n; k++) {
      const t = k / n;
      const u = 1 - t;
      const w0 = u * u * u;
      const w1 = 3 * u * u * t;
      const w2 = 3 * u * t * t;
      const w3 = t * t * t;
      c.lineTo(w0 * penX + w1 * ax + w2 * bx + w3 * x, w0 * penY + w1 * ay + w2 * by + w3 * y);
    }
    penX = x;
    penY = y;
  }

  const PR = 44;
  const PSIZE = 104;
  const PHALF = 52;
  const MED_R = 42;
  const CHARACTERS: readonly (CharacterDef | null)[] = [
    null,
    {
      name: 'Fox',
      style: 'swept',
      skin: ['#f3cba8', '#e3ae86', '#b9805a'],
      hair: ['#d27a3e', '#a3461d', '#6e2a10'],
      brow: '#5e2410',
      eye: '#c98a1c',
      bg: ['#40281a', '#110906'],
      jacket: '#24201c',
      shirt: '#3e3530',
      collarHi: '#57493f',
      lip: '#a0564a',
      browTilt: [0.025, -0.04],
      browY: -0.215,
      mouthBias: 0,
      rest: [226, 432],
      chips: ['red', 'gold'],
      idleRiffle: [14000, 26000],
      peekOdds: 0.12,
      think: {
        monster: { mood: 'confident', gaze: 'pot' },
        bluff: { mood: 'nervous', gaze: 'dart', riffle: 'fast' },
        weak: { mood: 'thinking', gaze: 'cards' },
        medium: { mood: 'idle', gaze: 'cards' },
      },
      quips: {
        call: ['Slow down there.'],
        facing: ['Slow down there.'],
        raise: ['Your move.'],
        bigRaise: ['Let’s see it, then.'],
        fold: ['Fine, fine.'],
        win: ['Patience pays.'],
      },
      bj: {
        hit: ['Hit me.'],
        stand: ['I’m good.'],
        double: ['Double it. Live a little.'],
        split: ['Split ’em.'],
        blackjack: ['Blackjack, baby.'],
        bust: ['Ugh. One too many.'],
        win: ['Patience pays.'],
        lose: ['Fine, fine.'],
        push: ['Call it even.'],
      },
      rm: {
        take: ['Mine now.'],
        knock: ['Knock knock.'],
        gin: ['Gin. Read it and weep.'],
        undercut: ['Gotcha.'],
        win: ['Patience pays.'],
        lose: ['Fine, fine.'],
        stock: ['Deck’s thin.'],
      },
    },
    {
      name: 'Alex',
      style: 'cap',
      skin: ['#d79e72', '#c38a5e', '#94603c'],
      hair: ['#4a3020', '#3a2616', '#24170c'],
      brow: '#2a1a0e',
      eye: '#5a3a1e',
      bg: ['#22344d', '#0a0f18'],
      jacket: '#40618f',
      shirt: '#ece6da',
      collarHi: '#7f9cc6',
      lip: '#7a3c2c',
      browTilt: [0, 0],
      browY: -0.19,
      mouthBias: 0.03,
      cap: ['#d2954a', '#a8692c', '#7a4718'],
      rest: [300, 252],
      chips: ['green', 'red'],
      idleRiffle: [14000, 26000],
      peekOdds: 0.18,
      think: {
        monster: { mood: 'confident', gaze: 'cards', peek: 0.7 },
        bluff: { mood: 'confident', gaze: 'dart', riffle: 'slow' },
        weak: { mood: 'nervous', gaze: 'cards' },
        medium: { mood: 'idle', gaze: 'cards', peek: 0.3 },
      },
      quips: {
        call: ['Worth a look.'],
        raise: ['Why not?'],
        bigRaise: ['Go big or go home.'],
        fold: ['I’m out.'],
        win: ['Lucky me.'],
      },
    },
    {
      name: 'Maya',
      style: 'wavy',
      skin: ['#b98058', '#a26d48', '#77492c'],
      hair: ['#4a3426', '#1f1612', '#120c09'],
      brow: '#1a110c',
      eye: '#3a2414',
      bg: ['#173a37', '#071311'],
      jacket: '#1d6f6a',
      shirt: '#2b8e87',
      collarHi: '#4fb3aa',
      lip: '#8a3f36',
      browTilt: [0.005, -0.01],
      browY: -0.215,
      mouthBias: 0,
      rest: [968, 300],
      chips: ['gold', 'green'],
      idleRiffle: [22000, 40000],
      peekOdds: 0.2,
      glasses: true,
      think: {
        monster: { mood: 'thinking', gaze: 'pot' },
        bluff: { mood: 'nervous', gaze: 'opponent' },
        weak: { mood: 'thinking', gaze: 'cards' },
        medium: { mood: 'thinking', gaze: 'pot', peek: 0.2 },
      },
      quips: {
        call: ['Price is right.'],
        raise: ['The math likes it.'],
        bigRaise: ['Numbers don’t lie.'],
        fold: ['Bad odds.'],
        win: ['Called it.'],
      },
      bj: {
        hit: ['Odds say hit.'],
        stand: ['Standing on the math.'],
        double: ['Textbook double.'],
        split: ['Always split those.'],
        blackjack: ['Three to two, thanks.'],
        bust: ['Variance.'],
        win: ['Expected value.'],
        lose: ['Bad odds.'],
        push: ['Zero sum.'],
      },
      rm: {
        take: ['I’ll take that.'],
        knock: ['Knocking. Count ’em.'],
        gin: ['Gin. Zero deadwood.'],
        undercut: ['Undercut. Sorry.'],
        win: ['Called it.'],
        lose: ['Well played.'],
        stock: ['Stock’s running low.'],
      },
    },
    {
      name: 'Sterling',
      style: 'silver',
      skin: ['#f1cdb0', '#e2b494', '#b88466'],
      hair: ['#f0f2f5', '#bcc1c9', '#868c96'],
      brow: '#9aa0a8',
      eye: '#4f7fa8',
      bg: ['#2b3644', '#0d1219'],
      jacket: '#1b1e25',
      shirt: '#ecebe6',
      collarHi: '#3a404c',
      tie: '#6e1f2b',
      lip: '#a0625a',
      browTilt: [0, -0.01],
      browY: -0.215,
      mouthBias: 0,
      mustache: true,
      rest: [1054, 432],
      chips: ['gold', 'red'],
      idleRiffle: [22000, 40000],
      peekOdds: 0.08,
      think: {
        monster: { mood: 'confident', gaze: 'opponent', still: true },
        bluff: { mood: 'thinking', gaze: 'cards', riffle: 'slow' },
        weak: { mood: 'idle', gaze: 'cards' },
        medium: { mood: 'idle', gaze: 'opponent' },
      },
      quips: {
        call: ['I’ll see that.'],
        facing: ['I’ll see that.'],
        raise: ['Shall we?'],
        bigRaise: ['Let’s be serious.'],
        fold: ['Respectfully, no.'],
        win: ['Much obliged.'],
      },
      bj: {
        hit: ['Another, please.'],
        stand: ['I’ll stand.'],
        double: ['Let’s be serious.'],
        split: ['Two hands, then.'],
        blackjack: ['Much obliged.'],
        bust: ['Regrettable.'],
        win: ['Splendid.'],
        lose: ['Respectfully, ouch.'],
        push: ['A gentleman’s draw.'],
      },
      rm: {
        take: ['Kind of you.'],
        knock: ['I believe I’ll knock.'],
        gin: ['Gin, I’m afraid.'],
        undercut: ['Undercut, old sport.'],
        win: ['Much obliged.'],
        lose: ['Well played.'],
        stock: ['Nearly through the deck.'],
      },
    },
    {
      name: 'Cleo',
      style: 'bob',
      skin: ['#e2ab84', '#d09670', '#9e6646'],
      hair: ['#3e2c34', '#1a1214', '#0b0708'],
      brow: '#140c0e',
      eye: '#2a1810',
      bg: ['#42182a', '#12070b'],
      jacket: '#6a1828',
      shirt: '#8e2438',
      collarHi: '#b23a52',
      lip: '#b3172d',
      browTilt: [0.01, -0.025],
      browY: -0.215,
      mouthBias: 0.01,
      lashes: true,
      earring: true,
      rest: [972, 505],
      chips: ['red', 'green'],
      idleRiffle: [22000, 40000],
      peekOdds: 0.1,
      think: {
        monster: { mood: 'idle', gaze: 'cards' },
        bluff: { mood: 'confident', gaze: 'opponent' },
        weak: { mood: 'nervous', gaze: 'dart' },
        medium: { mood: 'confident', gaze: 'opponent', riffle: 'slow' },
      },
      quips: {
        call: ['Mm. Go on.'],
        raise: ['Feeling lucky?'],
        bigRaise: ['Let’s make it interesting.'],
        fold: ['Not tonight.'],
        win: ['Sweet dreams.'],
      },
    },
  ];

  // [browL inner, browL outer, browR inner, browR outer, mouth curve, mouth half-width, mouth open, smirk, squint]
  const EXPR: Record<MoodId, readonly number[]> = {
    idle: [0, 0, 0, 0, 0.03, 0.115, 0, 0, 0],
    confident: [0.015, -0.01, -0.01, -0.035, 0.045, 0.12, 0, 0.05, 0.18],
    nervous: [-0.055, 0.01, -0.055, 0.01, -0.02, 0.09, 0, 0, 0],
    thinking: [0.025, 0.015, -0.065, -0.075, 0, 0.075, 0, -0.025, 0.12],
    win: [-0.03, -0.025, -0.03, -0.025, 0.1, 0.145, 0.04, 0, 0.32],
    shock: [-0.085, -0.075, -0.085, -0.075, 0, 0.055, 0.075, 0, -0.1],
  };

  const REVERSE: Record<ThinkBucket, ThinkBucket> = {
    monster: 'bluff',
    bluff: 'monster',
    weak: 'monster',
    medium: 'medium',
  };

  const QUIP_ODDS: Record<QuipKind, number> = {
    raise: 0.4,
    bigRaise: 0.6,
    call: 0.22,
    facing: 0.35,
    fold: 0.2,
    win: 0.5,
    hit: 0.16,
    stand: 0.18,
    double: 0.6,
    split: 0.65,
    blackjack: 0.85,
    bust: 0.55,
    lose: 0.25,
    push: 0.3,
    take: 0.45,
    knock: 0.95,
    gin: 1,
    undercut: 1,
    stock: 0.5,
  };

  const QUIP_MS = 2400;
  const PEEK_MS = 650;
  let quipGate = 0;
  let riffleGate = 0;
  let lastTellT = 0;
  let seenBoard = 0;

  const tells: TellState[] = seats.map(p => ({
    look: [0, 0],
    tgt: [0, 0],
    micro: [0, 0],
    microAt: 0,
    dart: [0, 0],
    dartAt: 0,
    glance: null,
    blinkAt: 1200 + Math.random() * 3500,
    mood: 'idle',
    moodUntil: 0,
    base: 'idle',
    ex: EXPR.idle.slice(),
    riffle: null,
    nextRiffle: 6000 + Math.random() * 16000,
    peek: null,
    protector: -1,
    protAt: 0,
    quip: null,
    quipReady: 0,
    still: false,
    gaze: '',
    real: '',
    shown: '',
    mx: LAYOUT[p.i].x,
    my: LAYOUT[p.i].y,
    cv: null,
    key: '',
    box: null,
  }));

  const charOf = (p: Seat): CharacterDef | null => CHARACTERS[p.i] || null;
  const hasPortrait = (p: Seat): boolean => !!charOf(p) && botSeat(p) && seated(p);
  const pick = <T,>(list: readonly T[]): T => list[Math.floor(Math.random() * list.length)];

  function setMood(t: TellState, mood: MoodId, ms: number): void {
    t.mood = mood;
    t.moodUntil = now + ms;
  }

  function glanceAll(x: number, y: number, ms: number, except: number, spread = 220): void {
    for (const p of seats) {
      if (!hasPortrait(p) || p.i === except) continue;
      const at = now + 60 + Math.random() * spread;
      tells[p.i].glance = { x, y, at, until: at + ms };
    }
  }

  function startRiffle(t: TellState, dur: number, reps: number, loud: number, delay = 0): void {
    if (game === 'rummy') return;
    if (t.riffle && now < t.riffle.t0 + t.riffle.dur * t.riffle.reps) return;
    t.riffle = { t0: now + delay, dur, reps, sounded: false, loud };
    riffleGate = now + 2500;
  }

  function tellQuip(p: Seat, kind: QuipKind | null | undefined): void {
    if (!kind) return;
    const ch = charOf(p);
    const t = tells[p.i];
    const set = ch && (game === 'blackjack' ? ch.bj : game === 'rummy' ? ch.rm : ch.quips);
    const lines = set && (set[kind] || (kind === 'facing' ? set.call : undefined));
    if (!lines || !hasPortrait(p) || now < quipGate || now < t.quipReady || Math.random() > (QUIP_ODDS[kind] || 0)) return;
    t.quip = { text: pick(lines), t0: now };
    t.quipReady = now + 18000;
    quipGate = now + 5200;
  }

  function readHand(p: Seat): { strong: boolean; weak: boolean } {
    const s = HandEvaluator.handStrength(p.cards, board);
    const pre = !board.length;
    return { strong: pre ? s >= 0.64 : s >= 0.285, weak: pre ? s < 0.36 : s < 0.16 };
  }

  function tellHand(): void {
    seenBoard = board.length;
    for (const t of tells) {
      t.protector = -1;
      t.peek = null;
      t.still = false;
      t.gaze = '';
      t.real = '';
      t.shown = '';
      t.glance = null;
      t.base = 'idle';
      setMood(t, 'idle', 0);
    }
    for (const p of seats) p.peeking = false;
  }

  function tellThink(p: Seat): void {
    const ch = charOf(p);
    const t = tells[p.i];
    p.tellRoll = Math.random();
    if (!ch || !p.cards.length) return;
    const r = readHand(p);
    const bluff = !r.strong && p.tellRoll < bluffOdds(p);
    const realBucket: ThinkBucket = r.strong ? 'monster' : bluff ? 'bluff' : r.weak ? 'weak' : 'medium';
    t.real = realBucket;
    const shownBucket: ThinkBucket = Math.random() < 0.75 ? realBucket : REVERSE[realBucket];
    t.shown = shownBucket;
    const style = ch.think[shownBucket];
    setMood(t, style.mood, 6000);
    t.base = style.mood === 'nervous' ? 'idle' : style.mood;
    t.still = !!style.still;
    t.gaze = style.gaze;
    t.glance = null;
    if (style.riffle && !t.still) {
      startRiffle(t, style.riffle === 'fast' ? 380 : 560, style.riffle === 'fast' ? 2 : 1, 1, 140);
    }
    if (style.peek && Math.random() < style.peek) t.peek = { t0: now + 260 };
  }

  function tellAct(p: Seat, action: TellAction, raiseBy: number, potBefore: number): void {
    const L = LAYOUT[p.i];
    const bigRaise = action === 'raise' && (raiseBy >= potBefore * 0.75 || !p.stack);
    if (hasPortrait(p)) {
      const t = tells[p.i];
      t.gaze = '';
      if (action === 'raise') setMood(t, t.shown === 'bluff' && t.real !== 'bluff' ? 'nervous' : 'confident', 1600);
      else if (action === 'fold') {
        t.base = 'idle';
        setMood(t, 'idle', 0);
        t.still = false;
      } else setMood(t, t.base, 0);
      if ((action === 'raise' || action === 'call') && t.protector !== hand) {
        const honest = Math.random() < 0.75;
        const strong = t.real === 'monster';
        if (honest ? strong : !strong && action === 'raise') {
          t.protector = hand;
          t.protAt = now;
        }
      }
      const facing =
        action === 'call' &&
        seats.some(q => q !== p && !q.fold && q.last === bet && /^(RAISE|ALL-IN)/.test(q.badge));
      const quipKind: QuipKind | null =
        action === 'raise'
          ? bigRaise
            ? 'bigRaise'
            : 'raise'
          : facing
            ? 'facing'
            : action === 'check'
              ? null
              : action;
      tellQuip(p, quipKind);
    }
    if (action === 'raise') {
      glanceAll(L.x, L.y, 1100, p.i);
      if (bigRaise) {
        for (const q of seats) {
          if (q === p || q.fold || !hasPortrait(q)) continue;
          const t = tells[q.i];
          const r = readHand(q);
          const honest = Math.random() < 0.75;
          if ((honest ? !r.strong : r.strong) && Math.random() < 0.55) {
            setMood(t, Math.random() < 0.6 ? 'shock' : 'nervous', 1300);
          }
        }
      }
    } else if (action === 'call' && raiseBy === 0 && bet > BB * 4) {
      glanceAll(L.x, L.y, 700, p.i, 160);
    }
  }

  function tellFinish(scores: (EvaluatedHand | null)[]): void {
    const winners = seats.filter(p => awards[p.i] > 0);
    for (const p of seats) {
      if (!hasPortrait(p)) continue;
      const t = tells[p.i];
      t.still = false;
      t.gaze = '';
      const sc = scores[p.i];
      if (awards[p.i] > 0) {
        t.base = 'win';
        setMood(t, 'win', AUTO_DEAL_MS);
      } else if (showdown && !p.fold && sc && sc.rank >= HAND_RANK.TWO_PAIR) {
        t.base = 'idle';
        setMood(t, 'shock', 1700);
      } else {
        t.base = 'idle';
        setMood(t, 'idle', 0);
      }
    }
    if (winners.length) {
      const w = LAYOUT[winners[0].i];
      glanceAll(w.x, w.y, 1600, winners[0].i, 300);
      if (winners.length === 1) tellQuip(winners[0], 'win');
    }
  }

  function setPeeking(p: Seat, on: boolean): void {
    const ok = on && p.cards.length === 2 && !p.fold && street < 4;
    if (ok === p.peeking) return;
    p.peeking = ok;
    p.peekAt = now;
    if (ok) sfx.flick();
  }

  function boardLanded(j: number): void {
    const [x, y] = [BOARD.x + j * (BOARD.w + BOARD.gap) + BOARD.w / 2, BOARD.y + BOARD.h / 2];
    glanceAll(x, y, 850, -1, 240);
    if (j !== 2 && j < 3) return;
    const flop = board.slice(0, j + 1);
    const suits = [0, 0, 0, 0];
    flop.forEach(k => suits[k.suit]++);
    const vals = flop.map(k => k.value).sort((a, b) => a - b);
    const span = vals[vals.length - 1] - vals[0];
    const wet = Math.max(...suits) >= (j === 2 ? 2 : 3) || (j === 2 && span <= 4);
    for (const p of seats) {
      if (!hasPortrait(p) || p.fold) continue;
      const ch = charOf(p);
      if (!ch) continue;
      const t = tells[p.i];
      const odds = ch.name === 'Alex' && j === 2 && wet ? 0.8 : ch.peekOdds;
      if (!t.peek && Math.random() < odds) t.peek = { t0: now + 320 + Math.random() * 420 };
    }
  }

  function roundLive(): boolean {
    if (game === 'blackjack') return bj.phase === 'deal' || bj.phase === 'play' || bj.phase === 'dealer';
    if (game === 'rummy') return rm.phase === 'draw' || rm.phase === 'discard';
    return street < 4;
  }

  function actorSeat(): number {
    if (game === 'blackjack') return bj.phase === 'play' ? bj.turn : -1;
    if (game === 'rummy') return roundLive() ? rm.turn : -1;
    return actor;
  }

  const sittingOut = (p: Seat): boolean => (game === 'holdem' ? p.fold : game === 'blackjack' ? !bj.spots[p.i] : false);

  function turnGaze(t: TellState, own: Point2, potPos: Point2, opp: Point2): Point2 {
    if (t.gaze === 'dart') {
      if (now >= t.dartAt) {
        t.dart = [(Math.random() < 0.5 ? -1 : 1) * (260 + Math.random() * 160), Math.random() * 60 - 20];
        t.dartAt = now + 240 + Math.random() * 260;
      }
      return [t.mx + t.dart[0], t.my + t.dart[1]];
    }
    return t.gaze === 'opponent' ? opp : t.gaze === 'pot' ? potPos : own;
  }

  function holdemGaze(p: Seat, t: TellState, L: HoldemSeatLayout): Point2 {
    if (p.i === actor && street < 4 && !p.fold) {
      const oi = seats[0].fold ? next(p.i, q => !q.fold && q !== p) : 0;
      const o = LAYOUT[Math.max(0, oi)];
      return turnGaze(t, [L.cx, L.cy + 20], [640, 240], [o.x, o.y]);
    }
    if (street === 4) {
      const w = seats.find(q => awards[q.i] > 0);
      if (w) return [LAYOUT[w.i].x, LAYOUT[w.i].y];
    } else if (actor >= 0 && actor !== p.i) {
      return [LAYOUT[actor].x, LAYOUT[actor].y];
    }
    return [640, 250];
  }

  function bjGaze(p: Seat, t: TellState): Point2 {
    const own = bjHandXY(p.i);
    const dealerPos: Point2 = [DEALER_XY[0] + 20, DEALER_XY[1]];
    if (bj.phase === 'play' && bj.turn === p.i) return turnGaze(t, own, dealerPos, dealerPos);
    if (bj.phase === 'play' && bj.turn >= 0) return bjHandXY(bj.turn);
    if (bj.phase === 'deal') return SHOE;
    if (bj.phase === 'dealer') return dealerPos;
    return bj.spots[p.i] ? own : dealerPos;
  }

  function rmGaze(p: Seat, t: TellState): Point2 {
    const pile: Point2 = [RM.discard[0], RM.discard[1]];
    const fan: Point2 = [640, RM.oppY];
    const hostPos: Point2 = [640, RM.hostY];
    if (!roundLive()) return hostPos;
    if (rm.turn === p.i) return rm.phase === 'draw' ? turnGaze(t, pile, pile, hostPos) : turnGaze(t, fan, pile, hostPos);
    return rm.phase === 'draw' ? pile : hostPos;
  }

  function updateTells(): void {
    const dt = clamp(now - lastTellT, 0, 80);
    lastTellT = now;
    if (game === 'holdem') {
      while (seenBoard < board.length && now >= boardAt[seenBoard]) boardLanded(seenBoard++);
      if (seenBoard > board.length) seenBoard = board.length;
    }
    const kLook = 1 - Math.exp(-dt / 42);
    const kEx = 1 - Math.exp(-dt / 90);
    const isLive = roundLive();
    const turnSeat = actorSeat();
    for (const p of seats) {
      if (!hasPortrait(p)) continue;
      const t = tells[p.i];
      const ch = charOf(p)!;
      const out = sittingOut(p);
      if (now >= t.moodUntil && t.mood !== t.base) t.mood = t.base;
      const g = t.glance;
      let [tx, ty]: [number, number] =
        g && now >= g.at && now < g.until
          ? [g.x, g.y]
          : game === 'blackjack'
            ? [...bjGaze(p, t)]
            : game === 'rummy'
              ? [...rmGaze(p, t)]
              : [...holdemGaze(p, t, LAYOUT[p.i])];
      if (!t.still) {
        if (now >= t.microAt) {
          t.micro = [Math.random() * 60 - 30, Math.random() * 36 - 18];
          t.microAt = now + 900 + Math.random() * 2400;
        }
        if (t.mood === 'nervous' && now >= t.dartAt && !(p.i === turnSeat && t.gaze === 'dart')) {
          t.dart = [Math.random() * 180 - 90, Math.random() * 80 - 40];
          t.dartAt = now + 200 + Math.random() * 320;
        }
        tx += t.micro[0] + (t.mood === 'nervous' ? t.dart[0] : 0);
        ty += t.micro[1] + (t.mood === 'nervous' ? t.dart[1] : 0);
      }
      if (game === 'holdem' && p.fold && street < 4 && !(g && now < g.until)) ty += 60;
      const dx = tx - t.mx;
      const dy = ty - t.my;
      const d = Math.hypot(dx, dy) || 1;
      const m = Math.min(1, d / 150);
      t.tgt = [(dx / d) * m, (dy / d) * m];
      t.look[0] += (t.tgt[0] - t.look[0]) * kLook;
      t.look[1] += (t.tgt[1] - t.look[1]) * kLook;
      const target = EXPR[t.mood] || EXPR.idle;
      for (let k = 0; k < target.length; k++) t.ex[k] += (target[k] - t.ex[k]) * kEx;
      if (now > t.blinkAt + 110) t.blinkAt = now + (Math.random() < 0.12 ? 160 : 2800 + Math.random() * 3200);
      if (isLive && !t.still && p.i !== turnSeat && now >= t.nextRiffle) {
        if (now >= riffleGate && !out) startRiffle(t, 560, 1, 0.5);
        else if (game === 'rummy' && !t.peek && Math.random() < 0.5) {
          t.peek = { t0: now + 200, card: Math.floor(Math.random() * 10) };
        }
        const [lo, hi] = ch.idleRiffle;
        t.nextRiffle = now + lo + Math.random() * (hi - lo);
      }
      const rf = t.riffle;
      if (rf && !rf.sounded && now >= rf.t0) {
        rf.sounded = true;
        sfx.riffle(rf.loud, rf.dur * 0.2);
      }
      if (rf && now >= rf.t0 + rf.dur * rf.reps) t.riffle = null;
      if (t.peek && !t.peek.sounded && now >= t.peek.t0) {
        t.peek.sounded = true;
        sfx.flick();
      }
      if (t.peek && now >= t.peek.t0 + PEEK_MS) t.peek = null;
    }
  }

  // A portrait's mood for a moment, used by Blackjack and Gin Rummy events.
  function tellMood(p: Seat, mood: MoodId, ms: number, quip?: QuipKind | null): void {
    if (!hasPortrait(p)) return;
    const t = tells[p.i];
    if (ms >= AUTO_DEAL_MS) t.base = mood === 'win' ? 'win' : 'idle';
    setMood(t, mood, ms);
    if (quip) tellQuip(p, quip);
  }

  function tellReset(): void {
    tellHand();
    for (const t of tells) {
      t.mood = 'idle';
      t.base = 'idle';
      t.quip = null;
    }
  }

  // Portrait painting, in medallion units (radius 1).
  function headPath(): void {
    c.beginPath();
    c.ellipse(0, -0.04, 0.42, 0.5, 0, 0, TAU);
  }

  const HAIR_BACK: Partial<Record<HairStyle, (ch: CharacterDef) => void>> = {
    bob(ch) {
      c.beginPath();
      mv(-0.56, 0.34);
      ln(-0.6, -0.1);
      bz(-0.6, -0.66, 0.6, -0.66, 0.6, -0.1);
      ln(0.56, 0.34);
      qd(0.5, 0.4, 0.4, 0.36);
      ln(-0.4, 0.36);
      qd(-0.5, 0.4, -0.56, 0.34);
      c.closePath();
      c.fillStyle = ch.hair[1];
      c.fill();
    },
    wavy(ch) {
      const blobs: readonly [number, number, number][] = [
        [-0.52, -0.28, 0.22],
        [-0.58, 0.02, 0.22],
        [-0.58, 0.32, 0.21],
        [-0.52, 0.6, 0.2],
        [-0.3, -0.55, 0.24],
        [0, -0.63, 0.25],
        [0.3, -0.55, 0.24],
        [0.52, -0.28, 0.22],
        [0.58, 0.02, 0.22],
        [0.58, 0.32, 0.21],
        [0.52, 0.6, 0.2],
      ];
      disc(0, -0.05, 0.56, 0.62, ch.hair[1]);
      for (const [x, y, r] of blobs) disc(x, y, r, r, ch.hair[1]);
      for (const [x, y, r] of blobs) {
        if (Math.abs(x) > 0.5) {
          c.beginPath();
          c.arc(x - Math.sign(x) * 0.04, y - 0.03, r * 0.7, Math.PI * 1.1, Math.PI * 1.6);
          c.strokeStyle = 'rgba(120,86,62,.45)';
          c.lineWidth = 0.035;
          c.stroke();
        }
      }
    },
  };

  const HAIR_FRONT: Record<HairStyle, (ch: CharacterDef) => void> = {
    silver(ch) {
      c.beginPath();
      mv(-0.44, -0.04);
      bz(-0.5, -0.5, -0.24, -0.68, -0.02, -0.66);
      bz(0.3, -0.68, 0.52, -0.5, 0.45, -0.1);
      ln(0.41, -0.22);
      bz(0.3, -0.36, 0.05, -0.4, -0.15, -0.37);
      bz(-0.3, -0.32, -0.37, -0.24, -0.44, -0.04);
      c.closePath();
      c.fillStyle = lin(-0.4, -0.66, 0.4, -0.1, [[0, ch.hair[0]], [0.55, ch.hair[1]], [1, ch.hair[2]]]);
      c.fill();
      c.lineCap = 'round';
      const highlights: readonly [number, number, string][] = [
        [-0.3, 0.2, 'rgba(255,255,255,.55)'],
        [-0.18, 0.3, 'rgba(110,116,126,.6)'],
        [-0.05, 0.38, 'rgba(255,255,255,.4)'],
      ];
      for (const [a, b, col] of highlights) {
        c.beginPath();
        mv(-0.15 + a * 0.3, -0.4);
        qd(a + 0.1, -0.62 + b * 0.1, b + 0.08, -0.5 + b * 0.25);
        c.strokeStyle = col;
        c.lineWidth = 0.035;
        c.stroke();
      }
      c.lineCap = 'butt';
      for (const s of [-1, 1]) fillPoly([[s * 0.43, -0.12], [s * 0.39, -0.2], [s * 0.37, 0.02], [s * 0.41, 0.06]], ch.hair[1]);
    },
    bob(ch) {
      c.beginPath();
      mv(-0.56, 0.34);
      ln(-0.6, -0.1);
      bz(-0.6, -0.66, 0.6, -0.66, 0.6, -0.1);
      ln(0.56, 0.34);
      ln(0.4, 0.34);
      ln(0.36, -0.06);
      bz(0.36, -0.24, 0.2, -0.33, 0.02, -0.31);
      bz(-0.16, -0.29, -0.3, -0.24, -0.36, -0.14);
      ln(-0.37, 0.34);
      c.closePath();
      c.fillStyle = lin(-0.5, -0.6, 0.5, 0.3, [[0, ch.hair[0]], [0.45, ch.hair[1]], [1, ch.hair[2]]]);
      c.fill();
      c.beginPath();
      c.arc(-0.05, -0.08, 0.5, Math.PI * 1.12, Math.PI * 1.5);
      c.strokeStyle = 'rgba(255,220,230,.22)';
      c.lineWidth = 0.05;
      c.stroke();
      line(0.36, -0.06, 0.4, 0.34, 'rgba(0,0,0,.35)', 0.03);
    },
    swept(ch) {
      c.beginPath();
      mv(-0.44, -0.02);
      bz(-0.52, -0.46, -0.26, -0.68, 0.04, -0.66);
      bz(0.3, -0.68, 0.54, -0.62, 0.66, -0.5);
      bz(0.52, -0.46, 0.5, -0.36, 0.45, -0.08);
      ln(0.41, -0.2);
      bz(0.3, -0.32, 0.06, -0.36, -0.14, -0.31);
      bz(-0.3, -0.27, -0.37, -0.2, -0.44, -0.02);
      c.closePath();
      c.fillStyle = lin(-0.4, -0.66, 0.5, -0.2, [[0, ch.hair[0]], [0.6, ch.hair[1]], [1, ch.hair[2]]]);
      c.fill();
      c.lineCap = 'round';
      for (const k of [0, 1, 2]) {
        c.beginPath();
        mv(-0.3 + k * 0.14, -0.36 + k * 0.01);
        qd(0 + k * 0.12, -0.6, 0.46 + k * 0.05, -0.52 + k * 0.04);
        c.strokeStyle = k === 1 ? 'rgba(90,30,8,.55)' : 'rgba(255,190,130,.4)';
        c.lineWidth = 0.035;
        c.stroke();
      }
      c.lineCap = 'butt';
      for (const s of [-1, 1]) fillPoly([[s * 0.43, -0.1], [s * 0.39, -0.18], [s * 0.38, 0.06], [s * 0.42, 0.08]], ch.hair[1]);
    },
    wavy(ch) {
      c.beginPath();
      mv(-0.45, 0.02);
      bz(-0.52, -0.5, -0.2, -0.68, 0.04, -0.64);
      bz(0.36, -0.62, 0.52, -0.42, 0.45, 0.02);
      ln(0.39, -0.16);
      bz(0.32, -0.3, 0.14, -0.3, 0.04, -0.37);
      bz(-0.08, -0.28, -0.3, -0.3, -0.39, -0.14);
      c.closePath();
      c.fillStyle = lin(-0.4, -0.6, 0.4, 0, [[0, ch.hair[0]], [0.5, ch.hair[1]], [1, ch.hair[2]]]);
      c.fill();
      c.lineCap = 'round';
      for (const s of [-1, 1]) {
        c.beginPath();
        mv(s * 0.06, -0.56);
        bz(s * 0.2, -0.5, s * 0.24, -0.42, s * 0.36, -0.36);
        c.strokeStyle = 'rgba(150,110,80,.45)';
        c.lineWidth = 0.035;
        c.stroke();
      }
      c.lineCap = 'butt';
    },
    cap(ch) {
      for (const s of [-1, 1]) fillPoly([[s * 0.44, -0.26], [s * 0.38, -0.26], [s * 0.37, 0.02], [s * 0.43, 0.04]], ch.hair[1]);
      if (!ch.cap) return;
      const [hi, base, dark] = ch.cap;
      c.beginPath();
      mv(-0.47, -0.27);
      bz(-0.5, -0.7, -0.2, -0.78, 0.04, -0.78);
      bz(0.32, -0.78, 0.52, -0.66, 0.47, -0.27);
      c.closePath();
      c.fillStyle = lin(-0.4, -0.78, 0.4, -0.27, [[0, hi], [0.6, base], [1, dark]]);
      c.fill();
      c.lineCap = 'round';
      c.beginPath();
      mv(0.02, -0.77);
      qd(-0.06, -0.5, -0.04, -0.29);
      c.strokeStyle = 'rgba(60,30,8,.5)';
      c.lineWidth = 0.03;
      c.stroke();
      c.beginPath();
      mv(0.06, -0.77);
      qd(0.26, -0.5, 0.3, -0.29);
      c.stroke();
      c.lineCap = 'butt';
      disc(0.04, -0.77, 0.045, 0.03, dark);
      line(-0.47, -0.29, 0.47, -0.29, dark, 0.05);
      c.beginPath();
      mv(-0.5, -0.28);
      bz(-0.3, -0.18, 0.3, -0.17, 0.58, -0.26);
      bz(0.42, -0.34, -0.3, -0.36, -0.5, -0.28);
      c.closePath();
      c.fillStyle = lin(0, -0.36, 0, -0.18, [[0, base], [1, dark]]);
      c.fill();
    },
  };

  function shoulders(ch: CharacterDef): void {
    c.beginPath();
    mv(-1.1, 1.1);
    ln(-1.0, 0.86);
    bz(-0.92, 0.6, -0.62, 0.52, -0.3, 0.5);
    ln(0.3, 0.5);
    bz(0.62, 0.52, 0.92, 0.6, 1.0, 0.86);
    ln(1.1, 1.1);
    c.closePath();
    c.fillStyle = lin(-1, 0.5, 1, 1, [[0, mix(ch.jacket, '#ffffff', 0.12)], [0.5, ch.jacket], [1, mix(ch.jacket, '#000000', 0.35)]]);
    c.fill();
    const st = ch.style;
    if (st === 'silver' && ch.tie) {
      fillPoly([[-0.24, 0.5], [0.24, 0.5], [0, 0.96]], ch.shirt);
      fillPoly([[-0.06, 0.53], [0.06, 0.53], [0.04, 0.62], [-0.04, 0.62]], mix(ch.tie, '#000000', 0.15));
      fillPoly([[-0.04, 0.62], [0.04, 0.62], [0.07, 0.94], [0, 1.02], [-0.07, 0.94]], ch.tie);
      for (const s of [-1, 1]) {
        fillPoly([[s * 0.24, 0.49], [s * 0.05, 0.52], [s * 0.15, 0.68]], '#ffffff');
        strokePoly([[s * 0.3, 0.5], [s * 0.13, 0.74], [s * 0.04, 1.02]], ch.collarHi, 0.05, false);
      }
    } else if (st === 'bob') {
      fillPoly([[-0.2, 0.48], [0.2, 0.48], [0, 0.82]], ch.skin[1]);
      for (const s of [-1, 1]) strokePoly([[s * 0.22, 0.48], [s * 0.01, 0.84]], ch.collarHi, 0.07, false);
      disc(0, 0.74, 0.035, 0.035, '#e6c060');
    } else if (st === 'swept') {
      fillPoly([[-0.26, 0.5], [0.26, 0.5], [0, 0.9]], ch.shirt);
      fillPoly([[-0.13, 0.48], [0.13, 0.48], [0, 0.72]], ch.skin[1]);
      for (const s of [-1, 1]) fillPoly([[s * 0.27, 0.49], [s * 0.12, 0.5], [s * 0.08, 0.62], [s * 0.22, 0.66]], ch.collarHi);
    } else if (st === 'wavy') {
      fillPoly([[-0.12, 0.5], [0.12, 0.5], [0, 0.66]], ch.skin[1]);
      for (const s of [-1, 1]) {
        c.beginPath();
        c.ellipse(s * 0.15, 0.57, 0.14, 0.08, s * 0.3, 0, TAU);
        c.fillStyle = ch.shirt;
        c.fill();
        c.strokeStyle = ch.collarHi;
        c.lineWidth = 0.03;
        c.stroke();
      }
    } else if (st === 'cap') {
      fillPoly([[-0.28, 0.5], [0.28, 0.5], [0.12, 1.05], [-0.12, 1.05]], ch.shirt);
      c.beginPath();
      c.ellipse(0, 0.5, 0.17, 0.07, 0, 0, Math.PI);
      c.strokeStyle = '#cfc7b8';
      c.lineWidth = 0.04;
      c.stroke();
      for (const s of [-1, 1]) {
        strokePoly([[s * 0.3, 0.5], [s * 0.16, 1.05]], ch.collarHi, 0.04, false);
        strokePoly([[s * 0.62, 0.62], [s * 0.7, 1.0]], 'rgba(170,196,230,.45)', 0.03, false);
      }
    }
  }

  function paintPortraitBase(ch: CharacterDef): void {
    disc(0, 0.07, 1.04, 1.04, 'rgba(0,0,0,.45)');
    c.save();
    c.beginPath();
    c.arc(0, 0, 0.95, 0, TAU);
    c.clip();
    c.fillStyle = rad(-0.3, -0.45, 0.05, 0, 0, 1, [[0, ch.bg[0]], [1, ch.bg[1]]]);
    c.fillRect(-1, -1, 2, 2);
    for (let k = 0; k < 20; k++) {
      const a = (k / 20) * TAU;
      fillPoly(
        [
          [0, -0.1],
          [Math.cos(a - 0.06) * 1.3, -0.1 + Math.sin(a - 0.06) * 1.3],
          [Math.cos(a + 0.06) * 1.3, -0.1 + Math.sin(a + 0.06) * 1.3],
        ],
        'rgba(255,222,160,.055)',
      );
    }
    ring(0, 0, 0.8, 0.8, 'rgba(214,177,106,.14)', 0.03);
    faceSpace();
    const hairBack = HAIR_BACK[ch.style];
    if (hairBack) hairBack(ch);
    shoulders(ch);
    c.fillStyle = lin(0, 0.2, 0, 0.62, [[0, ch.skin[2]], [0.5, ch.skin[1]], [1, ch.skin[1]]]);
    c.fillRect(-0.15, 0.2, 0.3, 0.36);
    for (const s of [-1, 1]) disc(s * 0.41, -0.02, 0.075, 0.11, ch.skin[1]);
    headPath();
    c.fillStyle = lin(-0.42, 0, 0.42, 0, [[0, ch.skin[0]], [0.55, ch.skin[1]], [1, ch.skin[2]]]);
    c.fill();
    c.save();
    headPath();
    c.clip();
    c.fillStyle = 'rgba(0,0,0,.12)';
    c.beginPath();
    c.ellipse(0, 0.5, 0.5, 0.12, 0, 0, TAU);
    c.fill();
    c.restore();
    c.lineCap = 'round';
    c.lineJoin = 'round';
    strokePoly([[0.0, -0.03], [0.045, 0.11], [-0.015, 0.135]], ch.skin[2], 0.045, false);
    c.lineCap = 'butt';
    c.lineJoin = 'miter';
    if (ch.style !== 'silver') for (const s of [-1, 1]) disc(s * 0.22, 0.12, 0.07, 0.04, 'rgba(220,90,80,.12)');
    HAIR_FRONT[ch.style](ch);
    if (ch.earring) {
      line(-0.39, 0.3, -0.39, 0.36, '#c9a24a', 0.025);
      disc(-0.39, 0.4, 0.045, 0.055, rad(-0.4, 0.39, 0, -0.39, 0.4, 0.06, [[0, '#fff1b8'], [1, '#b8892c']]));
    }
    c.restore();
    ring(0, 0, 0.97, 0.97, '#7a5a26', 0.13);
    ring(0, 0, 0.97, 0.97, BRASS, 0.07);
    ring(0, 0, 1.02, 1.02, 'rgba(255,236,190,.35)', 0.025);
  }

  function portraitBase(ch: CharacterDef): HTMLCanvasElement {
    return sprite('portrait:' + ch.name, PSIZE, PSIZE, () => {
      c.translate(PHALF, PHALF);
      c.scale(PR, PR);
      paintPortraitBase(ch);
    });
  }

  function paintEye(ch: CharacterDef, ex: number, ey: number, side: number, lx: number, ly: number, lid: number): void {
    c.save();
    c.beginPath();
    c.ellipse(ex, ey, 0.11, 0.068, 0, 0, TAU);
    c.fillStyle = '#f6f0e6';
    c.fill();
    c.clip();
    const ix = ex + lx * 0.045;
    const iy = ey + ly * 0.03;
    disc(ix, iy, 0.066, 0.066, ch.eye);
    disc(ix, iy, 0.033, 0.033, '#0b0807');
    disc(ix - 0.022, iy - 0.024, 0.017, 0.017, 'rgba(255,255,255,.92)');
    const lidY = ey - 0.068 + 0.136 * lid;
    if (lid > 0.02) {
      c.beginPath();
      mv(ex - 0.13, ey - 0.1);
      ln(ex + 0.13, ey - 0.1);
      ln(ex + 0.115, ey);
      qd(ex, 2 * lidY - ey, ex - 0.115, ey);
      c.closePath();
      c.fillStyle = ch.skin[1];
      c.fill();
    }
    c.restore();
    c.beginPath();
    mv(ex - 0.118, ey + 0.004);
    qd(ex, 2 * lidY - ey, ex + 0.118, ey + 0.004);
    if (ch.lashes) ln(ex + side * 0.16, ey - 0.04);
    c.strokeStyle = '#24150f';
    c.lineWidth = ch.lashes ? 0.05 : 0.042;
    c.lineCap = 'round';
    c.stroke();
    c.lineCap = 'butt';
  }

  const faceSpace = (): void => {
    c.translate(0, 0.07);
    c.scale(1.13, 1.13);
  };

  function paintFeatures(ch: CharacterDef, t: TellState, blink: number): void {
    faceSpace();
    const e = t.ex;
    const [tiltIn, tiltOut] = ch.browTilt;
    const by = ch.browY;
    const lid = clamp(Math.max(blink, e[8]), 0, 1);
    for (const s of [-1, 1]) paintEye(ch, s * 0.17, -0.07, s, t.look[0], t.look[1], lid);
    c.lineCap = 'round';
    for (const s of [-1, 1]) {
      const iy = by + (s < 0 ? e[0] : e[2]) + tiltIn;
      const oy = by + (s < 0 ? e[1] : e[3]) + tiltOut;
      c.beginPath();
      mv(s * 0.07, iy);
      qd(s * 0.18, (iy + oy) / 2 - (ch.lashes ? 0.04 : 0.028), s * 0.28, oy);
      c.strokeStyle = ch.brow;
      c.lineWidth = ch.style === 'silver' ? 0.075 : ch.lashes ? 0.045 : 0.062;
      c.stroke();
    }
    const curve = e[4] + ch.mouthBias;
    const hw = e[5];
    const open = e[6];
    const smirk = e[7];
    const y = 0.255;
    if (open > 0.012) {
      c.beginPath();
      mv(-hw, y);
      qd(0, y + curve * 1.2 - open * 0.5, hw, y - smirk);
      qd(0, y + curve * 2 + open * 1.7, -hw, y);
      c.closePath();
      c.fillStyle = '#3e1614';
      c.fill();
      if (curve > 0.05) {
        c.save();
        c.clip();
        c.fillStyle = '#f4efe6';
        c.fillRect(-hw, y - 0.05, hw * 2, 0.05 + open * 0.45);
        c.restore();
      }
      if (ch.lashes) {
        c.strokeStyle = ch.lip;
        c.lineWidth = 0.035;
        c.stroke();
      }
    } else if (ch.lashes) {
      c.beginPath();
      mv(-hw, y);
      qd(-hw * 0.4, y - 0.05 + curve * 0.6, 0, y - 0.03 + curve * 0.8);
      qd(hw * 0.4, y - 0.05 + curve * 0.6, hw, y - smirk);
      qd(0, y + 0.075 + curve * 2, -hw, y);
      c.closePath();
      c.fillStyle = ch.lip;
      c.fill();
      c.beginPath();
      mv(-hw, y);
      qd(0, y + curve * 2, hw, y - smirk);
      c.strokeStyle = 'rgba(60,8,14,.7)';
      c.lineWidth = 0.025;
      c.stroke();
    } else {
      c.beginPath();
      mv(-hw, y);
      qd(0, y + curve * 2, hw, y - smirk);
      c.strokeStyle = ch.lip;
      c.lineWidth = 0.05;
      c.stroke();
    }
    if (ch.mustache) {
      c.beginPath();
      mv(0, 0.165);
      bz(0.08, 0.135, 0.18, 0.16, 0.21, 0.25);
      bz(0.13, 0.225, 0.07, 0.215, 0, 0.215);
      bz(-0.07, 0.215, -0.13, 0.225, -0.21, 0.25);
      bz(-0.18, 0.16, -0.08, 0.135, 0, 0.165);
      c.closePath();
      c.fillStyle = lin(0, 0.14, 0, 0.25, [[0, ch.hair[0]], [1, ch.hair[2]]]);
      c.fill();
    }
    if (ch.glasses) {
      for (const s of [-1, 1]) {
        c.beginPath();
        c.arc(s * 0.17, -0.07, 0.135, 0, TAU);
        c.fillStyle = 'rgba(220,240,255,.07)';
        c.fill();
        c.strokeStyle = BRASS;
        c.lineWidth = 0.05;
        c.stroke();
      }
      c.beginPath();
      mv(-0.04, -0.09);
      qd(0, -0.12, 0.04, -0.09);
      c.stroke();
      for (const s of [-1, 1]) line(s * 0.305, -0.08, s * 0.41, -0.1, BRASS, 0.04);
    }
    c.lineCap = 'butt';
    if (ch.earring) {
      const gl = (Math.sin(now / 700 + 1.3) + 1) / 2;
      if (gl > 0.86) {
        c.save();
        c.globalAlpha *= (gl - 0.86) / 0.14;
        line(-0.45, 0.35, -0.33, 0.45, '#fffbe8', 0.025);
        line(-0.45, 0.45, -0.33, 0.35, '#fffbe8', 0.025);
        c.restore();
      }
    }
  }

  function drawPortrait(p: Seat, mx: number, my: number, won: boolean): void {
    const ch = charOf(p)!;
    const t = tells[p.i];
    t.mx = mx;
    t.my = my;
    const bk = now >= t.blinkAt && now < t.blinkAt + 110 ? Math.sin(((now - t.blinkAt) / 110) * Math.PI) : 0;
    const q = (v: number): number => Math.round(v * 400);
    const glint = ch.earring ? Math.round(clamp(((Math.sin(now / 700 + 1.3) + 1) / 2 - 0.86) / 0.14, 0, 1) * 8) : 0;
    const key = t.ex.map(q).join(',') + '|' + q(t.look[0]) + ',' + q(t.look[1]) + '|' + Math.round(bk * 20) + '|' + glint;
    if (!t.cv) t.cv = canvas(PSIZE, PSIZE);
    if (key !== t.key) {
      t.key = key;
      const g = get2d(t.cv);
      g.clearRect(0, 0, PSIZE, PSIZE);
      withCtx(g, () => {
        c.drawImage(portraitBase(ch), 0, 0);
        c.save();
        c.translate(PHALF, PHALF);
        c.scale(PR, PR);
        paintFeatures(ch, t, bk);
        c.restore();
      });
    }
    if (won) {
      const a = 0.45 + 0.25 * Math.sin(now / 220);
      ring(mx, my, PR + 3, PR + 3, 'rgba(246,206,120,' + (a * 0.35).toFixed(3) + ')', 5);
      ring(mx, my, PR + 2, PR + 2, 'rgba(255,226,160,' + a.toFixed(3) + ')', 1.6);
    }
    blit(t.cv, mx - PHALF, my - PHALF);
  }

  // Physical tells on the felt: resting chip pairs, riffles, card protectors and re-peeks.
  function miniStack(x: number, y: number, col: ChipColor, n: number, r: number): void {
    const ry = r * 0.4;
    const th = r * 0.23;
    const [base, dark, light] = CHIP[col];
    for (let j = 0; j < n; j++) {
      const cy = y - j * th;
      disc(x, cy, r, ry, dark);
      c.fillStyle = dark;
      c.fillRect(x - r, cy - th, 2 * r, th);
      disc(x, cy - th, r, ry, base);
    }
    disc(x, y - n * th, r * 0.5, ry * 0.5, light);
  }

  function zipStack(x: number, y: number, colA: ChipColor, colB: ChipColor, n: number, r: number, jit: number): void {
    const ry = r * 0.4;
    const th = r * 0.23;
    for (let j = 0; j < n; j++) {
      const [base, dark] = CHIP[j % 2 ? colB : colA];
      const cx = x + (j % 2 ? jit : -jit);
      const cy = y - j * th;
      disc(cx, cy, r, ry, dark);
      c.fillStyle = dark;
      c.fillRect(cx - r, cy - th, 2 * r, th);
      disc(cx, cy - th, r, ry, base);
    }
  }

  const REST_R = 8;
  const REST_GAP = 9;
  function drawRests(): void {
    for (const p of seats) {
      if (!hasPortrait(p)) continue;
      const ch = charOf(p)!;
      const t = tells[p.i];
      const L = LAY()[p.i];
      const restPos = L && 'rest' in L && L.rest ? L.rest : ch.rest;
      const [x, y] = restPos;
      const [a, b] = ch.chips;
      const rf = t.riffle;
      c.globalAlpha = sittingOut(p) ? 0.7 : 1;
      if (!rf || now < rf.t0) {
        drawChips(x - REST_GAP, y, a, 4, REST_R);
        drawChips(x + REST_GAP, y, b, 4, REST_R);
        c.globalAlpha = 1;
        continue;
      }
      const u = ((now - rf.t0) / rf.dur) % 1;
      if (u < 0.25) {
        const e = easeOut(u / 0.25);
        miniStack(x - REST_GAP - 3 * e, y, a, 4, REST_R);
        miniStack(x + REST_GAP + 3 * e, y - 4 * e, b, 4, REST_R);
      } else if (u < 0.42) {
        const e = (u - 0.25) / 0.17;
        miniStack(lerp(x - REST_GAP - 3, x - 4, e), y, a, 4, REST_R);
        miniStack(lerp(x + REST_GAP + 3, x + 4, e), y - 4 * (1 - e), b, 4, REST_R);
      } else if (u < 0.75) {
        zipStack(x, y, a, b, 8, REST_R, 3 * (1 - (u - 0.42) / 0.33));
      } else {
        const e = easeOut((u - 0.75) / 0.25);
        miniStack(lerp(x - 2, x - REST_GAP, e), y, a, 4, REST_R);
        miniStack(lerp(x + 2, x + REST_GAP, e), y, b, 4, REST_R);
      }
      c.globalAlpha = 1;
    }
  }

  function protectorSprite(): HTMLCanvasElement {
    return sprite('protector', 26, 26, () => {
      disc(13, 14.5, 10.5, 10.5, 'rgba(0,0,0,.4)');
      disc(13, 13, 10.5, 10.5, rad(10, 9, 1, 13, 13, 11, [[0, '#fff1c0'], [0.55, '#d9b066'], [1, '#8a6426']]));
      ring(13, 13, 8.2, 8.2, 'rgba(90,62,20,.7)', 1);
      ring(13, 13, 10, 10, 'rgba(255,240,200,.5)', 0.8);
      suit(0, 13, 12.5, 4.2, 'rgba(92,62,20,.85)');
    });
  }

  function cardLift(p: Seat, j: number, faceUp: boolean): number {
    if (faceUp || j !== 1) return 0;
    if (hasPortrait(p)) {
      const pk = tells[p.i].peek;
      if (!pk || now < pk.t0) return 0;
      const u = (now - pk.t0) / PEEK_MS;
      return u < 0.22 ? easeOut(u / 0.22) : u > 0.78 ? 1 - easeOut((u - 0.78) / 0.22) : 1;
    }
    const u = clamp((now - p.peekAt) / 160, 0, 1);
    return p.peeking ? easeOut(u) : 1 - easeOut(u);
  }

  interface PotStack {
    x: number;
    y: number;
    col: ChipColor;
    n: number;
  }

  interface PotFlightStack extends PotStack {
    a: number;
  }

  function potStacks(amount: number): PotStack[] {
    if (amount <= 0) return [];
    const n = clamp(Math.round(Math.sqrt(amount) * 2), 3, 48);
    const spots: readonly [number, number, ChipColor, number][] = [
      [592, 242, 'red', 0.24],
      [638, 237, 'green', 0.2],
      [684, 240, 'gold', 0.18],
      [615, 266, 'red', 0.2],
      [661, 264, 'gold', 0.18],
    ];
    return spots.map(([x, y, col, w], k) => ({ x, y, col, n: Math.max(k < 3 ? 1 : 0, Math.round(n * w)) })).filter(s => s.n);
  }

  const POT_FLY_DELAY = 450;
  const POT_FLY_MS = 480;
  const POT_FADE_MS = 240;

  function potFlight(): PotFlightStack[] | null {
    if (street !== 4) return null;
    const winners = seats.filter(p => awards[p.i]);
    const u = (now - finishAt - POT_FLY_DELAY) / POT_FLY_MS;
    if (!winners.length || u <= 0) return null;
    const t = easeOut(u);
    const a = 1 - clamp(((u - 1) * POT_FLY_MS) / POT_FADE_MS, 0, 1);
    if (a <= 0) return [];
    return potStacks(pot()).map((s, k) => {
      const L = LAYOUT[winners[k % winners.length].i];
      return {
        ...s,
        a,
        x: lerp(s.x, L.x + (k % 2 ? 18 : -18), t),
        y: lerp(s.y, L.y - 4, t),
        n: Math.max(1, Math.round(lerp(s.n, s.n * 0.5, t))),
      };
    });
  }

  function drawPotFlight(): void {
    const fly = potFlight();
    if (!fly) return;
    for (const s of fly.sort((a, b) => a.y - b.y)) {
      c.globalAlpha = s.a;
      drawChips(s.x, s.y, s.col, s.n, 20);
    }
    c.globalAlpha = 1;
  }

  function drawPot(): void {
    const amount = pot();
    const land = now >= potLandAt ? 1 - (now - potLandAt) / 280 : 0;
    const bump = Math.max(0, 1 - (now - changed) / 280, land) * 3;
    const flying = !!potFlight();
    if (!flying) potStacks(amount).sort((a, b) => a.y - b.y).forEach(s => drawChips(s.x, s.y - bump, s.col, s.n, 20));
    const label = 'POT   ' + money(amount);
    const w = Math.ceil(measure(label, 19, 'd') + 44);
    if (!flying) {
      blit(
        sprite('pot' + label, w + 2, 40, () => {
          fillRR(1, 4, w, 34, 17, 'rgba(0,0,0,.35)');
          fillRR(1, 1, w, 34, 17, lin(0, 1, 0, 35, [[0, '#fffaf0'], [1, '#e9dfc9']]));
          strokeRR(1.5, 1.5, w - 1, 33, 16.5, 'rgba(110,90,60,.45)');
          text(label, 1 + w / 2, 18.5, 19, INK, 'center', 'd');
        }),
        640 - w / 2 - 1,
        271,
      );
    }
    const st = street === 4 ? (showdown ? 'SHOWDOWN' : 'HAND OVER') : streets[street] + (runout ? '    ALL-IN' : '');
    const ink = theme.ink;
    blit(
      sprite('street' + st + ink, 400, 20, () => {
        const sw = spaced(
          st,
          200,
          10,
          12,
          runout && street < 4 ? 'rgba(242,214,144,.85)' : 'rgba(' + ink + ',.7)',
          2.4,
          'center',
          'd',
        );
        line(200 - sw / 2 - 74, 10, 200 - sw / 2 - 14, 10, 'rgba(' + ink + ',.28)');
        line(200 + sw / 2 + 14, 10, 200 + sw / 2 + 74, 10, 'rgba(' + ink + ',.28)');
      }),
      440,
      308,
    );
  }

  const SPOT_RGB = '246,204,112';
  function spotlight(): number {
    return street === 4 && showdown && spot ? easeOut((now - finishAt - 120) / 340) : 0;
  }

  function rim(x: number, y: number, w: number, h: number, a: number): void {
    const r = w * 0.09;
    c.globalAlpha = a;
    strokeRR(x - 2.5, y - 2.5, w + 5, h + 5, r + 2.5, '#c99a45', 2.4);
    strokeRR(x - 0.5, y - 0.5, w + 1, h + 1, r + 0.5, 'rgba(255,238,190,.9)', 1.2);
    c.globalAlpha = 1;
  }

  function drawBoard(): void {
    const { x: bx, y: by, w, h, gap } = BOARD;
    const sp = spotlight();
    const slot = sprite('slot' + theme.ink, w + 2, h + 2, () => {
      fillRR(1, 1, w, h, 7, 'rgba(0,0,0,.13)');
      dashedRR(1.5, 1.5, w - 1, h - 1, 7, 'rgba(' + theme.ink + ',.3)');
    });
    for (let j = 0; j < 5; j++) {
      const x = bx + j * (w + gap);
      if (j < board.length && now >= boardAt[j]) {
        const u = clamp((now - boardAt[j]) / 430, 0, 1);
        const t = 1 - Math.pow(1 - u, 4);
        const hot = sp > 0 && !!spot && spot.has(board[j]);
        const arc = Math.sin(u * Math.PI);
        const cx = lerp(DECK[0], x + w / 2, t);
        const cy = lerp(DECK[1], by + h / 2, t) - arc * 32 - (hot ? 7.5 * sp : 0);
        const flipT = clamp((u - 0.34) / 0.56, 0, 1);
        const flipSc = u < 1 ? Math.max(0.06, Math.abs(Math.cos(flipT * Math.PI))) : 1;
        const showFace = u >= 1 || flipT >= 0.5;
        const sc = 1 + arc * 0.08;
        const rot = (1 - t) * -0.22;
        c.save();
        c.translate(cx, cy);
        if (u < 1) {
          c.save();
          c.translate(arc * 6, arc * 18 + 4);
          c.rotate(rot);
          c.scale(sc * flipSc, sc);
          fillRR(-w / 2, -h / 2, w, h, w * 0.09, 'rgba(0,0,0,' + (0.28 * arc).toFixed(3) + ')');
          c.restore();
        }
        if (hot) {
          fillRR(-w / 2 + 1, -h / 2 + 7.5 * sp + 3, w, h, w * 0.09, 'rgba(0,0,0,' + (0.24 * sp).toFixed(3) + ')');
          c.globalAlpha = sp;
          c.drawImage(glowSprite(w, h, SPOT_RGB, 0.3), -w / 2 - 22, -h / 2 - 22);
          c.globalAlpha = 1;
        }
        c.rotate(rot);
        c.scale(sc * flipSc, sc);
        if (showFace) c.drawImage(cardSprite(board[j], w, h), -w / 2 - 2, -h / 2 - 1);
        else if (backSprite) c.drawImage(backSprite, -w / 2, -h / 2, w, h);
        if (sp > 0 && !hot) fillRR(-w / 2, -h / 2, w, h, w * 0.09, 'rgba(12,9,7,' + (0.36 * sp).toFixed(3) + ')');
        if (hot) rim(-w / 2, -h / 2, w, h, sp);
        c.restore();
      } else {
        blit(slot, x - 1, by - 1);
      }
    }
  }

  function seatCards(p: Seat): void {
    if (!p.cards.length || !backSprite) return;
    const L = LAYOUT[p.i];
    const order = (p.i - dealer + 5) % 6;
    const sp = spotlight();
    if (p.fold) {
      const fu = (now - p.foldAt) / 340;
      if (fu < 0 || fu >= 1) return;
      const ft = 1 - Math.pow(1 - fu, 3);
      const a = 1 - fu * fu;
      for (let j = 0; j < 2; j++) {
        const tx = L.cx + (j ? 16 : -16);
        const mx = lerp(tx, 640, 0.42 * ft);
        const my = lerp(L.cy, 355, 0.42 * ft) - Math.sin(fu * Math.PI) * 12;
        c.save();
        c.globalAlpha = a;
        c.translate(mx, my);
        c.rotate(L.rot[j] + (j ? 0.26 : -0.22) * ft);
        c.scale(1 - 0.14 * ft, 1 - 0.14 * ft);
        c.drawImage(backSprite, -CW / 2, -CH / 2);
        c.restore();
      }
      c.globalAlpha = 1;
      return;
    }
    const up = (showdown && street === 4) || runout || (revealed && soloWinner() === p) || (localSeat(p) && peek);
    const fk = clamp((now - p.flipAt) / 280, 0, 1);
    const flipping = up && fk < 1;
    const face = up && (!flipping || fk >= 0.5);
    for (let j = 0; j < 2; j++) {
      const appear = dealT0 + (j * 6 + order) * 90;
      if (now < appear) continue;
      const u = clamp((now - appear) / 400, 0, 1);
      const t = 1 - Math.pow(1 - u, 4);
      const arc = Math.sin(u * Math.PI);
      const tx = L.cx + (j ? 16 : -16);
      const hot = sp > 0 && !!spot && spot.has(p.cards[j]);
      const cx = lerp(DECK[0], tx, t);
      const cy = lerp(DECK[1], L.cy, t) - arc * 28;
      const sc = 1 + arc * 0.07;
      const rot = lerp(-0.32, L.rot[j], t);
      c.save();
      c.translate(cx, cy);
      if (u < 1) {
        c.save();
        c.translate(arc * 5, arc * 15 + 4);
        c.rotate(rot);
        c.scale(sc, sc);
        fillRR(-CW / 2, -CH / 2, CW, CH, CW * 0.09, 'rgba(0,0,0,' + (0.26 * arc).toFixed(3) + ')');
        c.restore();
      }
      c.rotate(rot);
      c.scale(sc, sc);
      const lift = u >= 1 ? cardLift(p, j, up) : 0;
      if (lift > 0) {
        rr(-CW / 2 + 2 + 3 * lift, -CH / 2 + 4, CW, CH, CW * 0.09);
        c.fillStyle = 'rgba(0,0,0,' + (0.3 * lift).toFixed(3) + ')';
        c.fill();
        c.translate(-CW / 2, CH / 2);
        c.rotate(-0.14 * lift);
        c.translate(CW / 2, -CH / 2 - 5 * lift);
      }
      if (flipping) {
        c.translate(0, -Math.sin(fk * Math.PI) * 9);
        c.scale(Math.max(0.06, Math.abs(Math.cos(fk * Math.PI))), 1);
      }
      if (hot) {
        c.translate(0, -7.5 * sp);
        c.globalAlpha = sp;
        c.drawImage(glowSprite(CW, CH, SPOT_RGB, 0.3), -CW / 2 - 22, -CH / 2 - 22);
        c.globalAlpha = 1;
      }
      if (face) c.drawImage(cardSprite(p.cards[j], CW, CH), -CW / 2 - 2, -CH / 2 - 1);
      else c.drawImage(backSprite, -CW / 2, -CH / 2);
      if (sp > 0 && !hot) fillRR(-CW / 2, -CH / 2, CW, CH, CW * 0.09, 'rgba(12,9,7,' + (0.36 * sp).toFixed(3) + ')');
      if (hot) rim(-CW / 2, -CH / 2, CW, CH, sp);
      c.restore();
    }
    const tl = tells[p.i];
    if (!up && hasPortrait(p) && tl.protector === hand && now >= dealT0 + 900) {
      const k = easeOut((now - tl.protAt) / 300);
      const [rx, ry] = charOf(p)!.rest;
      const px = L.cx + (640 - L.cx) * 0.08;
      const py = L.cy + (372 - L.cy) * 0.08 + 12;
      blit(protectorSprite(), lerp(rx, px, k) - 13, lerp(ry - 8, py, k) - Math.sin(k * Math.PI) * 10 - 13);
    }
  }

  function drawQuips(): void {
    for (const p of seats) {
      const t = tells[p.i];
      const q = t.quip;
      if (!q) continue;
      const u = (now - q.t0) / QUIP_MS;
      if (u >= 1 || !hasPortrait(p)) {
        t.quip = null;
        continue;
      }
      if (!t.box) continue;
      const fin = Math.min(1, u / 0.08);
      const a = fin * (1 - clamp((u - 0.75) / 0.25, 0, 1));
      const b = t.box;
      const label = '\u201C' + q.text + '\u201D';
      const w = Math.ceil(measure(label, 14, 'm') + 30);
      const h = 26;
      const y = b.tag > 0 ? b.y + b.h + 42 : b.y + b.h + 14;
      const x = clamp(b.x + b.w / 2, 14 + w / 2, W - 14 - w / 2);
      c.globalAlpha = a;
      blit(
        sprite('quip' + label, w + 2, h + 2, () => {
          fillRR(1, 1, w, h, 13, 'rgba(14,11,9,.62)');
          strokeRR(1.5, 1.5, w - 1, h - 1, 12.5, 'rgba(214,177,106,.3)');
          text(label, 1 + w / 2, 1 + h / 2 + 0.5, 14, 'rgba(246,238,222,.94)', 'center', 'm');
        }),
        x - w / 2 - 1,
        y - h / 2 - 1 + (1 - fin) * 4,
      );
      c.globalAlpha = 1;
    }
  }

  function drawBets(): void {
    for (const p of seats) {
      if (!p.wager || street === 4) continue;
      const [x, y] = LAYOUT[p.i].bet;
      const drop = Math.max(0, 1 - (now - p.betAt) / 220) * 10;
      drawChips(x, y - drop, chipCol(p.wager), betChips(p.wager), 14);
      const label = money(p.wager);
      const w = Math.ceil(measure(label, 13, 'd') + 16);
      blit(
        sprite('bet' + label, w, 19, () => {
          fillRR(0, 0, w, 19, 9.5, 'rgba(10,16,12,.6)');
          text(label, w / 2, 10, 13, IVORY, 'center', 'd');
        }),
        x - w / 2,
        y + 9,
      );
    }
    potSweeps = potSweeps.filter(s => now < s.t0 + SWEEP_MS);
    for (const s of potSweeps) {
      const u = clamp((now - s.t0) / SWEEP_MS, 0, 1);
      const e = u < 0.5 ? 4 * u * u * u : 1 - Math.pow(-2 * u + 2, 3) / 2;
      c.globalAlpha = 1 - clamp((u - 0.72) / 0.28, 0, 1);
      drawChips(lerp(s.x, 640, e), lerp(s.y, 224, e) - Math.sin(u * Math.PI) * 16, s.col, s.n, 14);
    }
    c.globalAlpha = 1;
  }

  function glowSprite(w: number, h: number, rgb: string, strength: number): HTMLCanvasElement {
    const q = Math.round(strength * 100);
    return sprite('glow' + w + 'x' + h + rgb + q, w + 44, h + 44, () => {
      for (let k = 8; k >= 1; k--) {
        fillRR(
          22 - k * 2.4,
          22 - k * 2.4,
          w + k * 4.8,
          h + k * 4.8,
          12 + k * 2.4,
          'rgba(' + rgb + ',' + ((q / 100) * (1 - k / 9)).toFixed(3) + ')',
        );
      }
    });
  }

  function pill(label: string, x: number, y: number, kind: PillKind): void {
    const w = Math.ceil(Math.max(84, measure(label, 12, 'b') + label.length * 1.6 + 26));
    const h = 24;
    blit(
      sprite('pill' + kind + label, w + 2, h + 4, () => {
        if (kind === 'brass') {
          fillRR(1, 3, w, h, 12, 'rgba(0,0,0,.4)');
          fillRR(1, 1, w, h, 12, lin(0, 1, 0, 1 + h, [[0, '#f7e5ac'], [0.5, '#d8b266'], [1, '#a67b37']]));
          strokeRR(1.5, 1.5, w - 1, h - 1, 11.5, '#6c4f22');
          spaced(label, 1 + w / 2, 1 + h / 2 + 0.5, 12, '#2a1b0a', 1.6, 'center', 'b');
        } else {
          fillRR(1, 1, w, h, 12, 'rgba(20,15,12,.86)');
          strokeRR(1.5, 1.5, w - 1, h - 1, 11.5, 'rgba(214,177,106,.42)');
          spaced(label, 1 + w / 2, 1 + h / 2 + 0.5, 12, kind === 'dim' ? 'rgba(241,232,214,.55)' : IVORY, 1.6, 'center', 'b');
        }
      }),
      x - w / 2 - 1,
      y - h / 2 - 1,
    );
  }

  function equityPill(pct: number, x: number, y: number, lead: boolean, label: string): void {
    const bigTxt = pct + '%';
    const lw = Math.ceil(measure(label, 10, 'b') + label.length * 1.4);
    const bw = Math.ceil(measure(bigTxt, 16, 'b') + 22);
    const w = lw + bw + 22;
    const h = 28;
    blit(
      sprite('eq' + bigTxt + lead + label, w + 2, h + 4, () => {
        fillRR(1, 3, w, h, 14, 'rgba(0,0,0,.42)');
        fillRR(1, 1, w, h, 14, 'rgba(20,15,12,.9)');
        strokeRR(1.5, 1.5, w - 1, h - 1, 13.5, 'rgba(214,177,106,.55)');
        spaced(label, 1 + 12 + lw / 2, 1 + h / 2 + 0.5, 10, 'rgba(241,232,214,.66)', 1.4, 'center', 'b');
        const bx = 1 + w - bw - 3;
        if (lead) {
          fillRR(bx, 4, bw, h - 6, 11, lin(0, 4, 0, h - 2, [[0, '#f7e5ac'], [0.5, '#d8b266'], [1, '#a67b37']]));
          strokeRR(bx + 0.5, 4.5, bw - 1, h - 7, 10.5, '#6c4f22');
        } else {
          strokeRR(bx + 0.5, 4.5, bw - 1, h - 7, 10.5, 'rgba(214,177,106,.4)');
        }
        text(bigTxt, bx + bw / 2, 1 + h / 2 + 1, 16, lead ? '#2a1b0a' : pct ? '#f2d690' : 'rgba(241,232,214,.45)', 'center', 'b');
      }),
      x - w / 2 - 1,
      y - h / 2 - 1,
    );
  }

  // Per-game plaque state: highlight, progress bar, the line under the name and the pill below the plaque.
  function holdemSeatView(p: Seat): SeatView {
    const active = p.i === actor && street < 4;
    const won = street === 4 && awards[p.i] > 0;
    const limit = table.timer * 1000;
    const prog = botSeat(p) ? clamp((now - turnAt) / Math.max(1, due - turnAt), 0, 1) : limit ? 1 - clamp((now - turnAt) / limit, 0, 1) : 1;
    let seatPill: SeatPill | null = null;
    const eqVal = equityNow(p.i);
    if (active && !botSeat(p)) seatPill = ['YOUR TURN', 'brass'];
    else if (won) seatPill = ['WINS ' + money(awards[p.i]), 'brass'];
    else if (runout && street < 4 && !p.fold && eqVal !== null) {
      const lead = eqVal === Math.max(...live().map(q => equityNow(q.i) || 0));
      seatPill = { eq: eqVal, lead, label: p.stack ? 'EQUITY' : 'ALL-IN' };
    } else if (street === 4 && showdown && !p.fold) seatPill = [describe(p.cards.concat(board)).toUpperCase(), 'dark'];
    else if (away(p) && street < 4) seatPill = ['RECONNECTING', 'dim'];
    else if (p.badge && !active) seatPill = [p.badge, p.fold ? 'dim' : 'dark'];
    return { active, won, dim: p.fold, prog, sub: money(p.stack), pill: seatPill };
  }

  function turnProgress(p: Seat, t0: number, dueAt: number): number {
    const limit = table.timer * 1000;
    return botSeat(p) ? clamp((now - t0) / Math.max(1, dueAt - t0), 0, 1) : limit ? 1 - clamp((now - t0) / limit, 0, 1) : 1;
  }

  function plaque(p: Seat): void {
    const L = LAY()[p.i];
    if (!L) return;
    if (!seated(p)) {
      if (game === 'rummy') return;
      const w = 164;
      const h = 44;
      const x = Math.round(clamp(L.x - w / 2, 14, W - 14 - w));
      const y = Math.round(L.y - h / 2);
      c.globalAlpha = 0.42;
      blit(
        sprite('openseat', w + 4, h + 6, () => {
          fillRR(2, 1, w, h, 12, 'rgba(24,19,16,.78)');
          strokeRR(2.5, 1.5, w - 1, h - 1, 12, 'rgba(214,177,106,.22)');
          spaced('OPEN SEAT', 2 + w / 2, 1 + h / 2 + 1, 11.5, 'rgba(241,232,214,.6)', 2, 'center', 'b');
        }),
        x - 2,
        y - 1,
      );
      c.globalAlpha = 1;
      return;
    }
    const v = game === 'blackjack' ? bjSeatView(p) : game === 'rummy' ? rmSeatView(p) : holdemSeatView(p);
    const { active, won } = v;
    const sub = v.sub;
    const av = avatarFor(p);
    const portrait = hasPortrait(p);
    const nameW = measure(p.name, 21, 'd');
    const subW = measure(sub, 18, 'd');
    const w = Math.ceil(Math.max(190, 66 + Math.max(nameW, subW) + 22));
    const h = active ? 66 : 56;
    const x = Math.round(clamp(L.x - w / 2, 40, W - 14 - w));
    const y = Math.round(L.y - h / 2);
    const cx = x + w / 2 + 16;
    const mx = x + 14;
    const my = y + h / 2;
    c.globalAlpha = v.dim ? 0.58 : 1;
    if (active) blit(glowSprite(w, h, '232,184,96', 0.14), x - 22, y - 22);
    if (won) blit(glowSprite(w, h, '246,206,120', 0.12 + (0.05 * Math.round(Math.sin(now / 180) * 3)) / 3), x - 22, y - 22);
    const lit = active || won;
    blit(
      sprite('plaque3:' + p.name + '|' + sub + '|' + w + '|' + h + '|' + lit, w + 4, h + 7, () => {
        fillRR(2, 5, w, h, 13, 'rgba(0,0,0,.45)');
        fillRR(2, 1, w, h, 13, lin(0, 1, 0, 1 + h, [[0, 'rgba(66,54,46,.95)'], [1, 'rgba(29,23,20,.95)']]));
        if (lit) {
          strokeRR(2.5, 1.5, w - 1, h - 1, 13, '#b08540', 2.6);
          strokeRR(3.5, 2.5, w - 3, h - 3, 12, '#f2d690', 1);
        } else {
          strokeRR(2.5, 1.5, w - 1, h - 1, 13, 'rgba(255,236,206,.17)');
        }
        line(44, 3, w - 12, 3, 'rgba(255,240,220,.1)');
        text(p.name, 66, active ? 19 : 20, 21, '#f0e7d7', 'left', 'd');
        text(sub, 66, 41, 18, '#e6cc8e', 'left', 'd');
      }),
      x - 2,
      y - 1,
    );
    if (active) {
      const bx = x + 64;
      const bw = w - 78;
      const by = y + h - 12;
      const prog = v.prog;
      fillRR(bx, by, bw, 4.5, 2.25, 'rgba(0,0,0,.5)');
      if (prog > 0) {
        fillRR(bx, by, Math.max(4.5, bw * prog), 4.5, 2.25, lin(bx, 0, bx + bw, 0, [[0, '#9c7434'], [0.7, '#e9cd88'], [1, '#fbefc4']]));
      }
    }
    if (portrait) drawPortrait(p, mx, my, won);
    else medallion(mx, my, MED_R, av);
    tells[p.i].box = { x, y, w, h, tag: L.tag };
    c.globalAlpha = 1;
    const ty = L.tag > 0 ? y + h + 20 : y - 20;
    const pl = v.pill;
    if (!pl) return;
    if ('eq' in pl) equityPill(pl.eq, cx, ty, pl.lead, pl.label);
    else pill(pl[0], cx, ty, pl[1]);
  }

  function drawPuck(): void {
    const p = seats[dealer];
    if (!p || !activeSeat(p)) return;
    const [dx, dy] = LAYOUT[p.i].puck;
    blit(
      sprite('puck', 40, 42, () => {
        disc(21, 23, 17, 17, 'rgba(0,0,0,.4)');
        disc(20, 20, 17, 17, rad(15, 14, 1, 20, 20, 18, [[0, '#fffdf6'], [0.7, '#efe6d2'], [1, '#cbbd9f']]));
        ring(20, 20, 13, 13, 'rgba(120,100,70,.35)');
        text('D', 20, 21, 17, INK, 'center', 'b');
      }),
      dx - 20,
      dy - 20,
    );
  }

  function drawBanner(): void {
    if (!banner) return;
    const w = Math.ceil(clamp(Math.max(measure(banner, 22, 'd'), measure(detail, 15, 'm')) + 64, 300, 520));
    const h = 58;
    const by = game === 'blackjack' ? 318 : game === 'rummy' ? (rm.phase === 'done' ? 300 : 420) : 443;
    blit(
      sprite('banner' + banner + '|' + detail, w + 4, h + 7, () => {
        fillRR(2, 5, w, h, 14, 'rgba(0,0,0,.45)');
        fillRR(2, 1, w, h, 14, lin(0, 1, 0, 1 + h, [[0, 'rgba(58,46,38,.97)'], [1, 'rgba(27,21,18,.97)']]));
        strokeRR(2.5, 1.5, w - 1, h - 1, 14, '#b08540', 2);
        text(banner, 2 + w / 2, 22, 22, '#f2d690', 'center', 'd');
        text(detail, 2 + w / 2, 44, 15, IVORY, 'center', 'm');
      }),
      640 - w / 2 - 2,
      by,
    );
  }

  function drawQR(): void {
    const open = 4 - seats.filter(mobile).length;
    if (!padUrl || open <= 0) return;
    const key = padUrl + '|' + open;
    if (key !== qrKey) {
      qrKey = key;
      if (qrCanvas) get2d(qrCanvas).clearRect(0, 0, 156, 196);
      else qrCanvas = canvas(156, 196);
      withCtx(get2d(qrCanvas), () => {
        fillRR(0, 0, 156, 196, 14, lin(0, 0, 0, 196, [[0, 'rgba(58,47,40,.94)'], [1, 'rgba(24,19,16,.94)']]));
        strokeRR(0.5, 0.5, 155, 195, 13.5, 'rgba(214,177,106,.55)');
        spaced('SCAN TO SIT', 78, 19, 11, BRASS, 2, 'center', 'b');
        fillRR(20, 32, 116, 116, 8, IVORY);
        if (!CouchKit.drawQR(c, padUrl, 22, 34, 112, '#17120e', IVORY)) text('QR', 78, 90, 20, INK);
        text(open + (open > 1 ? ' SEATS OPEN' : ' SEAT OPEN'), 78, 165, 12, IVORY, 'center', 'b');
        let u = joinUrl;
        while (u.length > 8 && measure(u, 10.5, 'm') > 140) u = u.slice(0, -1);
        text(u, 78, 182, 10.5, 'rgba(196,224,204,.7)', 'center', 'm');
      });
    }
    if (qrCanvas) blit(qrCanvas, 24, 20);
  }

  function drawInfo(): void {
    const n = String(game === 'blackjack' ? bj.hand : game === 'rummy' ? rm.hand : hand).padStart(3, '0');
    const sub =
      game === 'blackjack'
        ? 'HAND ' + n + '     BETS $10 TO $250'
        : game === 'rummy'
          ? 'HAND ' + n + '     MATCH TO ' + RM.target
          : 'HAND ' + n + '     BLINDS ' + money(SB) + '/' + money(BB);
    blit(
      sprite('info' + sub + '|' + quick.open, 360, 84, () => {
        spaced('CARD NIGHT', 356, 14, 13, 'rgba(214,177,106,.85)', 4, 'right', 'b');
        spaced(sub, 356, 34, 11, 'rgba(241,232,214,.42)', 1.4, 'right', 'd');
        spaced('MENU     TABLE SETUP', 356, 55, 9.5, 'rgba(214,177,106,.42)', 2, 'right', 'b');
        spaced('PLAY/PAUSE     FLIP TABLE', 356, 72, 9.5, quick.open ? 'rgba(242,214,144,.9)' : 'rgba(214,177,106,.42)', 2, 'right', 'b');
      }),
      1252 - 356,
      16,
    );
  }

  // ---------------------------------------------------------------- Quick Table-Flip bar: a slim pill at the very top
  const quick = { open: false, t0: -1e5 };

  function toggleQuick(on = !quick.open): void {
    if (on === quick.open) return;
    quick.open = on;
    quick.t0 = now;
    holdAct.active = false;
    holdAct.fired = false;
    blip(on ? 1180 : 660);
  }

  function quickInput(cmd: NavCmd): void {
    if (cmd === 'left' || cmd === 'right') {
      const k = GAMES.findIndex(g => g.id === gameTarget);
      const g = GAMES[(k + (cmd === 'right' ? 1 : -1) + GAMES.length) % GAMES.length];
      applyLivePrefs(chooseGame(g.id));
      blip(1320);
    } else if (cmd === 'up' || cmd === 'down') {
      const k = Math.max(0, THEME_NAMES.indexOf(bgName));
      const name = THEME_NAMES[(k + (cmd === 'down' ? 1 : -1) + THEME_NAMES.length) % THEME_NAMES.length];
      applyLivePrefs(chooseRoom(name));
      blip(1320);
    } else {
      toggleQuick(false);
    }
  }

  function quickLayout(): QuickLayout {
    const chips = GAMES.map(g => ({ g, w: Math.ceil(measure(g.label, 11.5, 'b') + g.label.length * 1.5 + 26) }));
    const room = bgName.toUpperCase();
    const roomW = Math.max(...THEME_NAMES.map(n => Math.ceil(measure(n.toUpperCase(), 11.5, 'b') + n.length * 1.5 + 8)));
    const head = Math.ceil(measure('GAME', 9, 'b') + 12);
    const head2 = Math.ceil(measure('ROOM', 9, 'b') + 12);
    const w = 18 + head + 14 + chips.reduce((a, k) => a + k.w + 6, 0) + 14 + 26 + head2 + 14 + 4 * 34 + 10 + roomW + 18 + 16;
    return { chips, room, roomW, head, head2, w };
  }

  function paintQuick(L: QuickLayout): void {
    const { w } = L;
    const h = 44;
    fillRR(2, 5, w, h, 22, 'rgba(0,0,0,.45)');
    fillRR(2, 2, w, h, 22, lin(0, 2, 0, 2 + h, [[0, 'rgba(58,46,38,.96)'], [1, 'rgba(24,19,16,.96)']]));
    strokeRR(2.5, 2.5, w - 1, h - 1, 21.5, '#b08540', 1.6);
    strokeRR(5.5, 5.5, w - 7, h - 7, 18.5, 'rgba(242,214,144,.18)', 1);
    const cy = 2 + h / 2;
    let x = 2 + 18;
    spaced('GAME', x, cy, 9, 'rgba(214,177,106,.75)', 2, 'left', 'b');
    x += L.head;
    chevron(x + 2, cy, -1, 'rgba(233,205,136,.9)');
    x += 14;
    for (const k of L.chips) {
      const on = k.g.id === gameTarget;
      if (on) {
        fillRR(x, cy - 13, k.w, 26, 13, lin(0, cy - 13, 0, cy + 13, [[0, '#f7e5ac'], [0.5, '#d8b266'], [1, '#a67b37']]));
        strokeRR(x + 0.5, cy - 12.5, k.w - 1, 25, 12.5, '#6c4f22');
      }
      spaced(k.g.label, x + k.w / 2, cy + 0.5, 11.5, on ? '#2a1b0a' : 'rgba(241,232,214,.62)', 1.5, 'center', 'b');
      x += k.w + 6;
    }
    chevron(x + 4, cy, 1, 'rgba(233,205,136,.9)');
    x += 14;
    line(x + 12, cy - 12, x + 12, cy + 12, 'rgba(214,177,106,.35)');
    x += 26;
    spaced('ROOM', x, cy, 9, 'rgba(214,177,106,.75)', 2, 'left', 'b');
    x += L.head2;
    c.lineCap = 'round';
    c.lineJoin = 'round';
    strokePoly([[x + 2, cy - 1], [x + 7, cy - 7], [x + 12, cy - 1]], 'rgba(233,205,136,.9)', 2, false);
    strokePoly([[x + 2, cy + 3], [x + 7, cy + 9], [x + 12, cy + 3]], 'rgba(233,205,136,.9)', 2, false);
    c.lineCap = 'butt';
    c.lineJoin = 'miter';
    x += 18;
    for (const name of THEME_NAMES) {
      const th = themeOf(name);
      const on = name === bgName;
      const sx = x + 15;
      if (on) ring(sx, cy, 17, 12, '#f2d690', 1.6);
      disc(sx, cy + 1, 13, 8.5, 'rgba(0,0,0,.4)');
      disc(sx, cy, 13, 8.5, ramp(th.rail, 0.3));
      disc(sx, cy, 9.5, 5.8, ramp(th.collar, 0.5));
      disc(sx, cy, 8.2, 5, th.felt[1]);
      ring(sx, cy, 5, 2.8, th.inlay[0], 0.8);
      x += 34;
    }
    x += 6;
    spaced(L.room, x, cy + 0.5, 11.5, '#f2d690', 1.5, 'left', 'b');
  }

  const QUICK_RIGHT = 1032;
  function drawQuick(): void {
    const age = now - quick.t0;
    const a = quick.open ? easeOut(age / 180) : 1 - easeOut(age / 160);
    if (a <= 0.002) return;
    const L = quickLayout();
    const cv = sprite('quick' + gameTarget + '|' + bgName, L.w + 4, 50, () => paintQuick(L));
    c.globalAlpha = a;
    const bx = Math.min(640 - L.w / 2, QUICK_RIGHT - L.w);
    blit(cv, bx - 2, 14 - 2 - (1 - a) * 10);
    if (quick.open) spaced('◀ ▶ GAME        ▲ ▼ ROOM        SELECT  DONE', bx + L.w / 2, 72, 9.5, 'rgba(241,232,214,.55)', 1.6, 'center', 'b');
    c.globalAlpha = 1;
  }

  // Bottom bars shared by every game: a between-hands bar (single click) and the in-turn Hold-to-Confirm bar.
  function endBar(items: EndBarItem[], focus: number, by: number, hint: string): void {
    const gap = 12;
    const h = 38;
    const solo = items.length === 1;
    const widths = items.map(it =>
      Math.ceil(Math.max(it.primary ? 220 : 150, measure(it.label, 13, 'b') + it.label.length * 1.4 + (it.primary ? 44 : 40))),
    );
    let bx = Math.round(640 - (widths.reduce((a, b) => a + b, 0) + gap * (items.length - 1)) / 2);
    items.forEach((it, k) => {
      const w = widths[k];
      const foc = focus === it.id;
      if (foc) strokeRR(bx - 3, by - 3, w + 6, h + 6, 22, 'rgba(255,252,244,.92)', 2.2);
      fillRR(bx, by + 2, w, h, 19, 'rgba(0,0,0,.4)');
      if (!it.primary) {
        fillRR(bx, by, w, h, 19, lin(0, by, 0, by + h, foc ? [[0, '#4a3a2e'], [1, '#2a201a']] : [[0, '#2e2420'], [1, '#1a1411']]));
        strokeRR(bx + 0.5, by + 0.5, w - 1, h - 1, 18.5, foc ? '#e9cd88' : 'rgba(214,177,106,.55)', 1.5);
        spaced(it.label, bx + w / 2, by + h / 2 + 0.5, 13, foc ? '#f7e3a6' : 'rgba(242,214,144,.8)', 1.4, 'center', 'b');
      } else {
        fillRR(
          bx,
          by,
          w,
          h,
          19,
          lin(
            0,
            by,
            0,
            by + h,
            foc || solo
              ? [[0, '#f7e5ac'], [0.5, '#d8b266'], [1, '#a67b37']]
              : [[0, '#d9c48e'], [0.5, '#b8975a'], [1, '#8a6a34']],
          ),
        );
        strokeRR(bx + 0.5, by + 0.5, w - 1, h - 1, 18.5, '#6c4f22');
        spaced(it.label, bx + w / 2, by + h / 2 + 0.5, 13, '#2a1b0a', 1.4, 'center', 'b');
      }
      bx += w + gap;
    });
    if (hint) spaced(hint, 640, by + h + 17, 9.5, 'rgba(241,232,214,.46)', 1.5, 'center', 'b');
  }

  function actionBar(items: ActionBarItem[], focus: number, holdP: number, hint: string, ringOn = true): void {
    const gap = 10;
    const h = 40;
    const widths = items.map(it => {
      const foc = focus === it.id;
      return Math.ceil(Math.max(foc ? 124 : 96, measure(it.label, 12.5, 'b') + it.label.length * 1.2 + (foc ? 50 : 28)));
    });
    const totalW = widths.reduce((a, b) => a + b, 0) + gap * (items.length - 1);
    let x = Math.round(640 - totalW / 2);
    const y = 634;
    for (let k = 0; k < items.length; k++) {
      const it = items[k];
      const w = widths[k];
      const foc = focus === it.id;
      const hp = foc ? holdP : 0;
      c.save();
      if (hp > 0) {
        const sc = 1 + 0.032 * hp;
        c.translate(x + w / 2, y + h / 2);
        c.scale(sc, sc);
        c.translate(-(x + w / 2), -(y + h / 2));
      }
      if (foc) strokeRR(x - 3, y - 3, w + 6, h + 6, 23, hp > 0 ? 'rgba(255,244,206,.98)' : 'rgba(255,252,244,.9)', hp > 0 ? 2.8 : 2.2);
      fillRR(x, y + 2, w, h, 20, 'rgba(0,0,0,.42)');
      const ringCol = it.kind === 'raise' ? '#2a1b0a' : it.kind === 'call' ? '#9bf0c9' : '#f5aba3';
      const trackCol = it.kind === 'raise' ? 'rgba(42,27,10,.26)' : 'rgba(255,255,255,.22)';
      const textCx = foc && ringOn ? x + 28 + (w - 28) / 2 : x + w / 2;
      if (it.kind === 'raise') {
        fillRR(
          x,
          y,
          w,
          h,
          20,
          lin(0, y, 0, y + h, foc ? [[0, '#fbebb8'], [0.5, '#e0bc70'], [1, '#ad823b']] : [[0, '#c8ae74'], [1, '#846632']]),
        );
        strokeRR(x + 0.5, y + 0.5, w - 1, h - 1, 19.5, '#6c4f22');
        spaced(it.label, textCx, y + h / 2 + 0.5, 12.5, '#2a1b0a', 1.2, 'center', 'b');
      } else if (it.kind === 'call') {
        fillRR(x, y, w, h, 20, lin(0, y, 0, y + h, foc ? [[0, '#2c6e52'], [1, '#184432']] : [[0, '#214d3a'], [1, '#143225']]));
        strokeRR(x + 0.5, y + 0.5, w - 1, h - 1, 19.5, foc ? '#8bd9b5' : 'rgba(139,217,181,.38)');
        spaced(it.label, textCx, y + h / 2 + 0.5, 12.5, it.dis ? 'rgba(244,247,242,.45)' : '#f4f7f2', 1.2, 'center', 'b');
      } else {
        fillRR(x, y, w, h, 20, lin(0, y, 0, y + h, foc ? [[0, '#4f2c28'], [1, '#311a18']] : [[0, '#362321'], [1, '#221514']]));
        strokeRR(x + 0.5, y + 0.5, w - 1, h - 1, 19.5, foc ? '#e08b82' : 'rgba(224,139,130,.32)');
        spaced(it.label, textCx, y + h / 2 + 0.5, 12.5, '#f7e6e4', 1.2, 'center', 'b');
      }
      if (foc && ringOn) {
        const rx = x + 20;
        const ry = y + h / 2;
        const rr0 = 8.5;
        if (hp > 0) {
          c.save();
          rr(x, y, w, h, 20);
          c.clip();
          c.fillStyle = it.kind === 'raise' ? 'rgba(255,250,224,.28)' : 'rgba(255,255,255,.16)';
          c.fillRect(x, y, w * hp, h);
          c.restore();
        }
        c.beginPath();
        c.arc(rx, ry, rr0, 0, TAU);
        c.strokeStyle = trackCol;
        c.lineWidth = 2.4;
        c.stroke();
        if (hp > 0) {
          c.beginPath();
          c.arc(rx, ry, rr0, -Math.PI / 2, -Math.PI / 2 + TAU * hp);
          c.strokeStyle = ringCol;
          c.lineWidth = 2.8;
          c.lineCap = 'round';
          c.stroke();
          c.lineCap = 'butt';
        }
        disc(rx, ry, hp > 0 ? 2.6 + hp * 1.4 : 2.2, hp > 0 ? 2.6 + hp * 1.4 : 2.2, ringCol);
      }
      c.restore();
      x += w + gap;
    }
    spaced(hint, 640, y + h + 18, 9.5, 'rgba(241,232,214,.5)', 1.5, 'center', 'b');
  }

  const holdProgress = (id: number): number => (holdAct.active && holdAct.id === id ? clamp((now - holdAct.start) / HOLD_MS, 0, 1) : 0);

  function dealLabel(at: number): string {
    const secs = Math.max(0, Math.ceil((at - now) / 1000));
    return 'DEAL NEXT HAND' + (Number.isFinite(secs) && secs > 0 ? '  (' + secs + 'S)' : '');
  }

  function holdemControls(): void {
    if (street === 4) {
      const show = localSeat(seats[0]) && canShow(seats[0]);
      if (!show) endFocus = 0;
      const items: EndBarItem[] = [{ id: 0, label: dealLabel(dealAt), primary: true }];
      if (show) items.push({ id: 1, label: 'SHOW CARDS' });
      endBar(items, endFocus, 516, show ? '◀ ▶ CHOOSE        SELECT' : '');
      return;
    }
    if (actor !== 0 || !localSeat(seats[0]) || street >= 4) return;
    const p = seats[0];
    const l = limits(p);
    const items: ActionBarItem[] = [
      { id: 0, label: 'FOLD', kind: 'fold' },
      { id: 1, label: l.call ? 'CALL ' + money(l.call) : 'CHECK', kind: 'call' },
    ];
    if (l.raise) items.push({ id: 2, label: (sizing >= l.max ? 'ALL-IN ' : 'RAISE ') + money(sizing), kind: 'raise' });
    if (!items.some(it => it.id === tvFocus)) tvFocus = 1;
    const hint =
      tvFocus === 2 && l.raise
        ? '◀ ▶ CHOOSE        ▲ ▼ AMOUNT        HOLD SELECT TO CONFIRM'
        : '◀ ▶ CHOOSE        HOLD SELECT TO CONFIRM';
    actionBar(items, tvFocus, holdProgress(tvFocus), hint);
  }

  function bjControls(): void {
    const me = seats[0];
    if (!localSeat(me)) return;
    if (bj.phase === 'done') {
      endBar(
        [{ id: 0, label: 'BET ' + money(me.bjBet) }, { id: 1, label: dealLabel(bj.dealAt), primary: true }],
        bj.endFocus,
        634,
        bj.endFocus === 0 ? '◀ ▶ CHOOSE        ▲ ▼ BET SIZE        SELECT' : '◀ ▶ CHOOSE        SELECT',
      );
      return;
    }
    const o = bjOptions(0);
    if (!o || !bjReady(0)) return;
    const items: ActionBarItem[] = [
      { id: 0, label: 'HIT', kind: 'call' },
      { id: 1, label: 'STAND', kind: 'fold' },
    ];
    if (o.double) items.push({ id: 2, label: 'DOUBLE', kind: 'raise' });
    if (o.split) items.push({ id: 3, label: 'SPLIT', kind: 'raise' });
    if (!items.some(it => it.id === tvFocus)) tvFocus = 0;
    actionBar(items, tvFocus, holdProgress(tvFocus), '◀ ▶ CHOOSE        HOLD SELECT TO CONFIRM');
  }

  function rmControls(): void {
    if (!rmHostLocal()) return;
    if (rm.phase === 'done') {
      endBar([{ id: 0, label: dealLabel(rm.dealAt), primary: true }], 0, 634, '');
      return;
    }
    if (rm.turn !== 0 || now < rm.due) return;
    if (rm.phase === 'draw') {
      const top = rm.discard[rm.discard.length - 1];
      const items: ActionBarItem[] = [{ id: 0, label: 'DRAW STOCK', kind: 'call' }];
      if (top) items.push({ id: 1, label: 'TAKE DISCARD  ' + cardName(top), kind: 'raise' });
      rm.focus = clamp(rm.focus, 0, items.length - 1);
      actionBar(items, rm.focus, 0, '◀ ▶ CHOOSE        SELECT', false);
      return;
    }
    if (rm.phase !== 'discard') return;
    const card = rmHostCursorCard();
    if (!card) return;
    const dw = rmKnockValue(card);
    const canKnock = dw >= 0 && dw <= RM.knock;
    if (!canKnock) rm.barFocus = 0;
    const items: ActionBarItem[] = [
      { id: 0, label: card === rm.taken ? 'JUST TAKEN' : 'DISCARD  ' + cardName(card), kind: 'call', dis: card === rm.taken },
    ];
    if (canKnock) items.push({ id: 1, label: dw === 0 ? 'GIN!' : 'KNOCK  ' + dw, kind: 'raise' });
    actionBar(
      items,
      rm.barFocus,
      0,
      canKnock ? '◀ ▶ CARD        ▲ KNOCK   ▼ DISCARD        SELECT' : '◀ ▶ CARD        SELECT TO DISCARD',
      false,
    );
  }

  function drawLocalControls(): void {
    if (quick.open) return;
    if (game === 'blackjack') return bjControls();
    if (game === 'rummy') return rmControls();
    holdemControls();
  }

  let smokePuff: HTMLCanvasElement | null = null;
  let dustMote: HTMLCanvasElement | null = null;
  const SMOKE_WISPS = Array.from({ length: 7 }, (_, i) => ({
    seed: i * 1.37 + 0.4,
    x: 240 + i * 135,
    y: 120 + (i % 3) * 95,
    r: 130 + (i % 3) * 42,
    speed: 0.00014 + (i % 4) * 0.000045,
    drift: 36 + (i % 3) * 18,
    alpha: 0.042 + (i % 3) * 0.014,
  }));
  const DUST_MOTES = Array.from({ length: 20 }, (_, i) => ({
    x: 420 + ((i * 73) % 440),
    y: 70 + ((i * 97) % 360),
    r: 2.2 + (i % 3) * 1.4,
    phase: i * 0.83,
    vx: (i % 2 ? 1 : -1) * (0.005 + (i % 5) * 0.0018),
    vy: -0.004 - (i % 4) * 0.0015,
  }));

  // Fetched through the sprite cache every frame so the LRU never evicts (and zero-sizes) a sprite still in use.
  function ensureMoodSprites(): void {
    smokePuff = sprite('smokePuff', 180, 180, () => {
      disc(
        90,
        90,
        88,
        88,
        rad(82, 82, 6, 90, 90, 88, [
          [0, 'rgba(222,226,232,.55)'],
          [0.42, 'rgba(204,210,218,.24)'],
          [1, 'rgba(180,190,200,0)'],
        ]),
      );
    });
    dustMote = sprite('dustMote', 16, 16, () => {
      disc(
        8,
        8,
        7,
        7,
        rad(8, 8, 0.5, 8, 8, 7, [
          [0, 'rgba(255,238,192,.9)'],
          [0.5, 'rgba(232,196,120,.32)'],
          [1, 'rgba(232,196,120,0)'],
        ]),
      );
    });
  }

  function drawAtmosphere(): void {
    const mood = table.mood;
    if (!mood || mood === 'Clean') return;
    ensureMoodSprites();
    if (mood === 'Warm Dust' || mood === 'Smoky Lounge') {
      const flick = 0.032 + 0.018 * Math.sin(now * 0.0021) + 0.01 * Math.sin(now * 0.0053);
      c.save();
      c.fillStyle = rad(640, 118, 20, 640, 290, 440, [
        [0, 'rgba(255,216,138,' + flick.toFixed(3) + ')'],
        [1, 'rgba(255,216,138,0)'],
      ]);
      c.fillRect(180, 0, 920, 620);
      c.restore();
    }
    if (mood === 'Warm Dust' && dustMote) {
      for (const m of DUST_MOTES) {
        const t = now * 0.6;
        const px = 410 + ((m.x - 410 + t * m.vx + 460) % 460);
        const py = 60 + ((m.y - 60 + t * m.vy + 420) % 420);
        const tw = 0.25 + 0.55 * (0.5 + 0.5 * Math.sin(now * 0.0018 + m.phase));
        const cone = 1 - clamp(Math.abs(px - 640) / 260, 0, 1);
        c.globalAlpha = tw * cone * 0.65;
        c.drawImage(dustMote, px - m.r * 2, py - m.r * 2, m.r * 4, m.r * 4);
      }
      c.globalAlpha = 1;
    } else if (mood === 'Smoky Lounge' && smokePuff) {
      for (const w of SMOKE_WISPS) {
        const ph = now * w.speed + w.seed;
        const px = w.x + Math.sin(ph) * w.drift + Math.cos(ph * 0.6) * 22;
        const py = w.y + Math.cos(ph * 0.75) * 26;
        const sx = w.r * (1.35 + 0.22 * Math.sin(ph * 0.9));
        const sy = w.r * (0.72 + 0.14 * Math.cos(ph * 1.1));
        c.globalAlpha = w.alpha * (0.75 + 0.25 * Math.sin(ph * 1.3));
        c.drawImage(smokePuff, px - sx, py - sy, sx * 2, sy * 2);
      }
      c.globalAlpha = 1;
    } else if (mood === 'High Roller') {
      const drama = (game === 'holdem' ? runout || street === 4 : !roundLive()) ? 0.42 : 0.26;
      c.save();
      c.fillStyle = rad(640, 340, 210, 640, 340, 740, [
        [0, 'rgba(0,0,0,0)'],
        [0.65, 'rgba(6,8,12,' + (drama * 0.45).toFixed(3) + ')'],
        [1, 'rgba(3,4,7,' + drama.toFixed(3) + ')'],
      ]);
      c.fillRect(0, 0, W, H);
      c.restore();
    }
  }

  function drawTable(): void {
    if (!bg) {
      bg = backdropFor(bgName || table.theme);
      backSprite = makeBack(CW, CH);
    }
    const flipping = !!tableFlip;
    if (flipping) {
      drawFlipBackdrop();
      c.save();
      flipTransform(flipScale(flipProgress()));
    } else {
      blit(bg, 0, 0);
    }
    if (game === 'blackjack') drawBJ();
    else if (game === 'rummy') drawRummy();
    else {
      drawPot();
      drawBoard();
      drawBets();
      drawRests();
      seats.forEach(seatCards);
      drawPotFlight();
      drawPuck();
    }
    if (flipping) c.restore();
    seats.forEach(plaque);
    drawQuips();
    drawBanner();
    drawAtmosphere();
    drawLocalControls();
    drawQR();
    drawInfo();
    drawQuick();
  }

  function draw(): void {
    c = ctx;
    if (lobby && lobby.state && lobby.state.open) {
      lobby.draw(c, LOBBY_THEME);
      return;
    }
    if (!setup.open) return drawTable();
    const a = easeOut((now - setup.t0) / 200);
    if (a < 1 || tableFlip) {
      drawTable();
      return drawSetup(a);
    }
    // The table is paused under Setup: compose one frame, refreshed twice a second for live avatar updates.
    const key = setupKey() + '|' + Math.floor(now / 500);
    if (key !== setup.frozenKey) {
      setup.frozenKey = key;
      if (!setup.frozen) setup.frozen = canvas(W, H);
      withCtx(get2d(setup.frozen), () => {
        drawTable();
        drawSetup(1);
      });
    }
    if (setup.frozen) blit(setup.frozen, 0, 0);
  }

  // ---------------------------------------------------------------- Shared card motion for Blackjack and Gin Rummy
  let frameDt = 16;
  const backs = new Map<string, HTMLCanvasElement>();
  const cardTrack = new WeakMap<object, CardTrackPos>();

  function backFor(w: number, h: number): HTMLCanvasElement {
    if (w === CW && h === CH && backSprite) return backSprite;
    const k = w + 'x' + h;
    let cv = backs.get(k);
    if (!cv) {
      cv = makeBack(w, h);
      backs.set(k, cv);
    }
    return cv;
  }

  function shuffle<T>(a: T[]): T[] {
    for (let j = a.length - 1; j > 0; j--) {
      const k = Math.floor(Math.random() * (j + 1));
      [a[j], a[k]] = [a[k], a[j]];
    }
    return a;
  }

  function freshDeck(): Card[] {
    const d: Card[] = [];
    for (let s = 0; s < 4; s++) {
      for (let v = 2; v <= 14; v++) d.push({ suit: s as Suit, value: v });
    }
    return shuffle(d);
  }

  // One card on the felt: it flies from `from` along a parabolic arc, then glides whenever its slot moves.
  // o.face: final face; o.flipAt: hold face-down until then and turn over in place; o.lift/o.rim/o.dim: emphasis.
  function dealtCard(
    key: object,
    at: number,
    from: Point2,
    tx: number,
    ty: number,
    rot: number,
    w: number,
    h: number,
    card: Card,
    o: CardMotionOpts = {},
  ): CardTrackPos | null {
    if (now < at) return null;
    const u = clamp((now - at) / (o.ms || 400), 0, 1);
    const t = 1 - Math.pow(1 - u, 4);
    const arc = Math.sin(u * Math.PI);
    let st = cardTrack.get(key);
    if (!st || st.at !== at) {
      st = { x: u >= 1 ? tx : from[0], y: u >= 1 ? ty : from[1], at };
      cardTrack.set(key, st);
    }
    if (u < 1) {
      st.x = lerp(from[0], tx, t);
      st.y = lerp(from[1], ty, t) - arc * (o.arc || 30);
    } else {
      const k = 1 - Math.exp(-frameDt / 70);
      st.x += (tx - st.x) * k;
      st.y += (ty - st.y) * k;
      if (Math.abs(tx - st.x) < 0.4) st.x = tx;
      if (Math.abs(ty - st.y) < 0.4) st.y = ty;
    }
    let sx = 1;
    let face = !!o.face;
    let hop = 0;
    if (o.flipAt !== undefined) {
      const fk = clamp((now - o.flipAt) / 320, 0, 1);
      face = face && fk >= 0.5;
      if (fk > 0 && fk < 1) {
        sx = Math.max(0.06, Math.abs(Math.cos(fk * Math.PI)));
        hop = Math.sin(fk * Math.PI) * 12;
      }
    } else if (face && u < 1) {
      const ft = clamp((u - 0.3) / 0.55, 0, 1);
      sx = Math.max(0.06, Math.abs(Math.cos(ft * Math.PI)));
      face = ft >= 0.5;
    }
    const sc = 1 + arc * 0.07;
    const r = u < 1 ? lerp(-0.3, rot, t) : rot;
    const lift = (o.lift || 0) + hop;
    c.save();
    c.translate(st.x, st.y);
    if (u < 1 || hop > 0) {
      c.save();
      c.translate(arc * 5 + hop * 0.3, arc * 15 + 4 + hop * 0.4);
      c.rotate(r);
      c.scale(sc * sx, sc);
      fillRR(-w / 2, -h / 2, w, h, w * 0.09, 'rgba(0,0,0,' + (0.26 * Math.max(arc, hop / 12)).toFixed(3) + ')');
      c.restore();
    }
    if (o.lift) {
      rr(-w / 2 + 3, -h / 2 + 5, w, h, w * 0.09);
      c.fillStyle = 'rgba(0,0,0,.3)';
      c.fill();
    }
    c.translate(0, -lift);
    c.rotate(r);
    c.scale(sc * sx, sc);
    if (o.glow) {
      c.globalAlpha = o.glow;
      c.drawImage(glowSprite(w, h, SPOT_RGB, 0.3), -w / 2 - 22, -h / 2 - 22);
      c.globalAlpha = 1;
    }
    if (face) c.drawImage(cardSprite(card, w, h), -w / 2 - 2, -h / 2 - 1);
    else c.drawImage(backFor(w, h), -w / 2, -h / 2);
    if (o.dim) fillRR(-w / 2, -h / 2, w, h, w * 0.09, 'rgba(12,9,7,' + o.dim.toFixed(3) + ')');
    if (o.rim) rim(-w / 2, -h / 2, w, h, o.rim);
    c.restore();
    return st;
  }

  function tag(label: string, x: number, y: number, kind: TagKind): number {
    const w = Math.ceil(measure(label, 12, 'b') + label.length * 1.4 + 22);
    const h = 24;
    const fills: Record<TagKind, readonly ColorStop[]> = {
      brass: [[0, '#f7e5ac'], [0.5, '#d8b266'], [1, '#a67b37']],
      red: [[0, '#7a2a26'], [1, '#4a1513']],
      dark: [[0, 'rgba(32,25,21,.96)'], [1, 'rgba(18,14,12,.96)']],
      dim: [[0, 'rgba(32,25,21,.96)'], [1, 'rgba(18,14,12,.96)']],
      green: [[0, '#2c6e52'], [1, '#184432']],
    };
    const ink: Record<TagKind, string> = {
      brass: '#2a1b0a',
      red: '#ffe2dc',
      dark: IVORY,
      dim: 'rgba(241,232,214,.55)',
      green: '#f4f7f2',
    };
    blit(
      sprite('tag' + kind + label, w + 2, h + 4, () => {
        fillRR(1, 3, w, h, 12, 'rgba(0,0,0,.42)');
        fillRR(1, 1, w, h, 12, lin(0, 1, 0, 1 + h, fills[kind] || fills.dark));
        strokeRR(
          1.5,
          1.5,
          w - 1,
          h - 1,
          11.5,
          kind === 'brass' ? '#6c4f22' : kind === 'red' ? '#d0675c' : kind === 'green' ? '#8bd9b5' : 'rgba(214,177,106,.45)',
        );
        spaced(label, 1 + w / 2, 1 + h / 2 + 0.5, 12, ink[kind] || IVORY, 1.4, 'center', 'b');
      }),
      x - w / 2 - 1,
      y - h / 2 - 1,
    );
    return w;
  }

  function chipFlights(list: ChipFlight[]): void {
    for (let k = list.length - 1; k >= 0; k--) {
      const s = list[k];
      const u = (now - s.t0) / s.ms;
      if (u >= 1) {
        list.splice(k, 1);
        continue;
      }
      if (u < 0) continue;
      const e = u < 0.5 ? 4 * u * u * u : 1 - Math.pow(-2 * u + 2, 3) / 2;
      c.globalAlpha = s.fade ? 1 - clamp((u - 0.72) / 0.28, 0, 1) : 1;
      drawChips(lerp(s.x0, s.x1, e), lerp(s.y0, s.y1, e) - Math.sin(u * Math.PI) * 18, s.col, s.n, 14);
    }
    c.globalAlpha = 1;
  }

  // ---------------------------------------------------------------- Blackjack
  const BJ_BETS: readonly number[] = [10, 20, 50, 100, 250];
  const BJ_CUT = 78;
  const BJ_GAP = 240;
  const BJ_STEP_MS = 640;
  const BJ_ORDER: readonly number[] = [4, 3, 0, 1, 5];
  const SHOE: Point2 = [978, 262];
  const DEALER_XY: Point2 = [640, 226];
  const BJ_DX = 18;
  const BJ_DY = -11;
  const BJ_SPLIT = 116;
  const DEALER_TRAY: Point2 = [640, 168];
  const BJ_BOT_BETS: Record<number, readonly number[]> = { 1: [50, 100], 3: [20, 50], 4: [100, 250] };
  const bj: BjState = {
    phase: 'idle',
    shoe: [],
    hand: 0,
    dealer: [],
    holeAt: Infinity,
    natural: false,
    spots: Array(6).fill(null),
    turn: -1,
    due: 0,
    turnAt: 0,
    dealAt: Infinity,
    finishAt: 0,
    sweeps: [],
    endFocus: 1,
    shuffledAt: -1e5,
  };

  const bjVal = (card: Card): number => (card.value === 14 ? 11 : Math.min(10, card.value));

  function bjTotal(cards: Card[]): { total: number; soft: boolean } {
    let t = 0;
    let aces = 0;
    for (const k of cards) {
      t += bjVal(k);
      if (k.value === 14) aces++;
    }
    while (t > 21 && aces) {
      t -= 10;
      aces--;
    }
    return { total: t, soft: aces > 0 };
  }

  const handCards = (h: BjHandState): Card[] => h.cards.map(e => e.card);
  const isNatural = (h: BjHandState): boolean => !h.split && h.cards.length === 2 && bjTotal(handCards(h)).total === 21;
  const dealerCards = (): Card[] => bj.dealer.map(e => e.card);
  const bjHand = (betAmt: number, split: boolean): BjHandState => ({
    cards: [],
    bet: betAmt,
    split,
    splitAces: false,
    done: false,
    doubled: false,
    result: '',
    paid: 0,
    betAt: now,
    chipsUntil: Infinity,
    winAt: Infinity,
    winUntil: Infinity,
  });
  const bjPlayers = (): Seat[] => BJ_ORDER.map(i => seats[i]).filter(seated);

  function bjLabel(h: BjHandState): string {
    const v = bjTotal(handCards(h));
    if (isNatural(h)) return 'BLACKJACK';
    if (v.total > 21) return 'BUST';
    return (v.soft && v.total < 21 ? 'SOFT ' : '') + v.total;
  }

  function bjBuildShoe(): void {
    bj.shoe = [];
    for (let d = 0; d < 6; d++) {
      for (let s = 0; s < 4; s++) {
        for (let v = 2; v <= 14; v++) bj.shoe.push({ suit: s as Suit, value: v });
      }
    }
    shuffle(bj.shoe);
    bj.shuffledAt = now;
  }

  function bjDraw(): Card {
    if (!bj.shoe.length) bjBuildShoe();
    return bj.shoe.pop()!;
  }

  function bjBotBet(p: Seat): number {
    const b = pick(BJ_BOT_BETS[p.i] || [20, 50]);
    return b * 4 <= p.stack ? b : BJ_BETS[0];
  }

  function bjStart(): void {
    bj.sweeps = [];
    bj.dealer = [];
    bj.holeAt = Infinity;
    bj.natural = false;
    bj.turn = -1;
    banner = '';
    detail = '';
    bj.spots = Array(6).fill(null);
    holdAct.active = false;
    tellReset();
    const players = bjPlayers();
    if (!players.length) {
      bj.phase = 'idle';
      bj.dealAt = Infinity;
      banner = 'WAITING FOR PLAYERS';
      detail = 'Scan QR on a phone to take a seat';
      sync();
      return;
    }
    bj.hand++;
    if (bj.shoe.length < BJ_CUT) bjBuildShoe();
    for (const p of players) {
      if (p.stack < BJ_BETS[0]) p.stack = table.stack;
      const b = Math.min(botSeat(p) ? bjBotBet(p) : p.bjBet, p.stack);
      p.stack -= b;
      p.badge = '';
      p.betAt = now;
      bj.spots[p.i] = { hands: [bjHand(b, false)], active: 0, net: 0 };
    }
    let t = now + 350;
    for (let r = 0; r < 2; r++) {
      for (const p of players) {
        bj.spots[p.i]!.hands[0].cards.push({ card: bjDraw(), at: t });
        t += BJ_GAP;
      }
      bj.dealer.push({ card: bjDraw(), at: t, up: r === 0 });
      t += BJ_GAP;
    }
    bj.phase = 'deal';
    bj.due = t + 420;
    bj.dealAt = Infinity;
    changed = now;
    sfx.clink(2);
    sfx.swish(3);
    sync();
  }

  function bjAfterDeal(): void {
    if (bjTotal(dealerCards()).total === 21) {
      bj.natural = true;
      bj.phase = 'dealer';
      bj.turn = -1;
      bj.holeAt = now + 150;
      bj.due = now + 1000;
      sfx.heart();
      sync();
      return;
    }
    for (const p of seats) {
      const s = bj.spots[p.i];
      if (s && isNatural(s.hands[0])) {
        s.hands[0].done = true;
        tellMood(p, 'win', 2200, 'blackjack');
      }
    }
    bj.phase = 'play';
    bj.turn = -1;
    bjAdvance();
  }

  function bjAdvance(): void {
    const ord = BJ_ORDER.filter(i => bj.spots[i]);
    for (let k = bj.turn < 0 ? 0 : Math.max(0, ord.indexOf(bj.turn)); k < ord.length; k++) {
      const s = bj.spots[ord[k]]!;
      const h = s.hands.findIndex(x => !x.done);
      if (h >= 0) return bjTurn(ord[k], h);
    }
    bjDealerStart();
  }

  function bjLanded(s: BjSpotState): number {
    return Math.max(0, ...s.hands.flatMap(h => h.cards).map(e => e.at + 400 - now));
  }

  function bjTurn(i: number, h: number): void {
    const p = seats[i];
    const s = bj.spots[i]!;
    s.active = h;
    bj.turn = i;
    bj.turnAt = now;
    bj.due = now + bjLanded(s) + (botSeat(p) ? 700 + Math.random() * 700 : 0);
    if (i === 0 && localSeat(p)) tvFocus = 0;
    holdAct.active = false;
    if (botSeat(p)) bjThink(p);
    else sfx.chime();
    sync();
  }

  function bjOptions(i: number): BjOptions | null {
    const s = bj.spots[i];
    const p = seats[i];
    if (bj.phase !== 'play' || bj.turn !== i || !s) return null;
    const h = s.hands[s.active];
    if (!h || h.done) return null;
    const cs = handCards(h);
    const v = bjTotal(cs);
    return {
      hit: v.total < 21,
      stand: true,
      double: cs.length === 2 && p.stack >= h.bet,
      split: s.hands.length === 1 && cs.length === 2 && bjVal(cs[0]) === bjVal(cs[1]) && p.stack >= h.bet,
    };
  }

  const bjReady = (i: number): boolean => bj.phase === 'play' && bj.turn === i && now >= bj.due - 1 && !!bjOptions(i);

  function bjAct(i: number, action: BjAction): boolean {
    const o = bjOptions(i);
    if (!o || !o[action]) return false;
    const p = seats[i];
    const s = bj.spots[i]!;
    const h = s.hands[s.active];
    if (action === 'hit') {
      h.cards.push({ card: bjDraw(), at: now });
      sfx.swish(1);
    } else if (action === 'stand') {
      h.done = true;
      sfx.check();
    } else if (action === 'double') {
      p.stack -= h.bet;
      h.bet *= 2;
      h.doubled = true;
      h.betAt = now;
      changed = now;
      h.cards.push({ card: bjDraw(), at: now + 140 });
      h.done = true;
      sfx.clink(3);
      sfx.swish(1);
    } else if (action === 'split') {
      p.stack -= h.bet;
      changed = now;
      const [a, b] = h.cards;
      const aces = a.card.value === 14;
      const h1 = bjHand(h.bet, true);
      const h2 = bjHand(h.bet, true);
      h1.cards = [a, { card: bjDraw(), at: now + 300 }];
      h2.cards = [b, { card: bjDraw(), at: now + 560 }];
      h1.splitAces = h2.splitAces = aces;
      if (aces) h1.done = h2.done = true;
      s.hands = [h1, h2];
      s.active = 0;
      sfx.clink(3);
    }
    for (const x of s.hands) if (!x.done && bjTotal(handCards(x)).total >= 21) x.done = true;
    const cur = s.hands[s.active];
    if (bjTotal(handCards(cur)).total > 21) tellMood(p, 'shock', 1500, 'bust');
    else if (hasPortrait(p)) {
      setMood(tells[p.i], action === 'double' || action === 'split' ? 'confident' : tells[p.i].base, 1200);
      tellQuip(p, action);
    }
    if (action === 'double' || action === 'split') {
      const [x, y] = seatXY(i);
      glanceAll(x, y, 900, i);
    }
    bj.turnAt = now;
    const finished = s.hands.every(x => x.done) || cur.done;
    bj.due = now + bjLanded(s) + (finished ? 420 : botSeat(p) ? 560 + Math.random() * 520 : 0);
    if (mobile(p) || !p.i) CouchKit.haptic('light');
    holdAct.active = false;
    sync();
    return true;
  }

  function bjStrategy(cs: Card[], up: Card, o: BjOptions): BjAction {
    const u = bjVal(up);
    const v = bjTotal(cs);
    const t = v.total;
    if (o.split) {
      const r = bjVal(cs[0]);
      if (r === 11 || r === 8) return 'split';
      if ((r === 2 || r === 3 || r === 7) && u <= 7) return 'split';
      if (r === 6 && u <= 6) return 'split';
      if (r === 9 && u <= 9 && u !== 7) return 'split';
      if (r === 4 && (u === 5 || u === 6)) return 'split';
    }
    if (o.double) {
      if (!v.soft && t === 11) return 'double';
      if (!v.soft && t === 10 && u <= 9) return 'double';
      if (!v.soft && t === 9 && u >= 3 && u <= 6) return 'double';
      if (v.soft && t >= 13 && t <= 18 && u >= 5 && u <= 6) return 'double';
      if (v.soft && t >= 17 && t <= 18 && u >= 3 && u <= 6) return 'double';
    }
    if (v.soft) return t >= 19 || (t === 18 && u <= 8) ? 'stand' : 'hit';
    if (t >= 17) return 'stand';
    if (t >= 13) return u <= 6 ? 'stand' : 'hit';
    if (t === 12) return u >= 4 && u <= 6 ? 'stand' : 'hit';
    return 'hit';
  }

  function bjBot(p: Seat): void {
    const s = bj.spots[p.i];
    const o = bjOptions(p.i);
    if (!s || !o) return;
    const cs = handCards(s.hands[s.active]);
    const sk = skillParams(table.skill);
    let a = bjStrategy(cs, bj.dealer[0].card, o);
    if (sk.noise && Math.random() < sk.noise * 0.6) a = Math.random() < 0.5 ? 'hit' : 'stand';
    if (!o[a]) a = o.hit && bjTotal(cs).total < 12 ? 'hit' : 'stand';
    bjAct(p.i, a);
  }

  function bjThink(p: Seat): void {
    if (!hasPortrait(p)) return;
    const t = tells[p.i];
    const s = bj.spots[p.i];
    if (!s) return;
    const v = bjTotal(handCards(s.hands[s.active])).total;
    const u = bjVal(bj.dealer[0].card);
    const stiff = v >= 12 && v <= 16 && u >= 7;
    const strong = v >= 19 || v === 10 || v === 11;
    const mood: MoodId = strong ? 'confident' : stiff ? 'nervous' : 'thinking';
    setMood(t, mood, 4000);
    t.base = mood === 'nervous' ? 'idle' : mood;
    t.gaze = strong ? 'pot' : stiff && Math.random() < 0.5 ? 'dart' : 'cards';
    t.still = false;
    t.glance = null;
    if (stiff && Math.random() < 0.5) startRiffle(t, 380, 2, 1, 140);
  }

  function bjDealerStart(): void {
    bj.phase = 'dealer';
    bj.turn = -1;
    bj.holeAt = now + 250;
    bj.due = now + 950;
    sfx.flick();
    glanceAll(DEALER_XY[0], DEALER_XY[1], 1200, -1, 200);
    sync();
  }

  function bjDealerStep(): void {
    const v = bjTotal(dealerCards());
    const anyLive = !bj.natural && bj.spots.some(s => s && s.hands.some(h => !isNatural(h) && bjTotal(handCards(h)).total <= 21));
    if (anyLive && v.total < 17) {
      bj.dealer.push({ card: bjDraw(), at: now, up: true });
      bj.due = now + BJ_STEP_MS + 260;
      sfx.swish(1);
      glanceAll(DEALER_XY[0] + 40, DEALER_XY[1], 700, -1, 160);
      return;
    }
    bjSettle();
  }

  function bjSettle(): void {
    const dn = bj.natural;
    const dt = bjTotal(dealerCards()).total;
    let anyWin = false;
    for (const p of seats) {
      const s = bj.spots[p.i];
      if (!s) continue;
      let net = 0;
      s.hands.forEach((h, k) => {
        const v = bjTotal(handCards(h)).total;
        const nat = isNatural(h);
        let res: BjResult = 'lose';
        let payout = 0;
        if (v > 21) res = 'bust';
        else if (nat && !dn) {
          res = 'blackjack';
          payout = h.bet + Math.floor((h.bet * 3) / 2);
        } else if (dn) {
          if (nat) {
            res = 'push';
            payout = h.bet;
          }
        } else if (dt > 21 || v > dt) {
          res = 'win';
          payout = h.bet * 2;
        } else if (v === dt) {
          res = 'push';
          payout = h.bet;
        }
        h.result = res;
        h.paid = payout;
        p.stack += payout;
        net += payout - h.bet;
        const [bx, by] = bjBetXY(p.i, k, s.hands.length);
        const [px, py] = seatXY(p.i);
        const col = chipCol(h.bet);
        const n = betChips(h.bet);
        const d = k * 140;
        if (!payout) {
          h.chipsUntil = now + 260 + d;
          bj.sweeps.push({ x0: bx, y0: by, x1: DEALER_TRAY[0], y1: DEALER_TRAY[1], col, n, t0: now + 260 + d, ms: 460, fade: true });
          return;
        }
        const won = payout - h.bet;
        h.chipsUntil = now + 1000 + d;
        if (won > 0) {
          h.winAt = now + 260 + d + 460;
          h.winUntil = now + 1060 + d;
          bj.sweeps.push({ x0: DEALER_TRAY[0], y0: DEALER_TRAY[1], x1: bx + 20, y1: by, col: chipCol(won), n: betChips(won), t0: now + 260 + d, ms: 460 });
          bj.sweeps.push({ x0: bx + 20, y0: by, x1: px + 18, y1: py - 4, col: chipCol(won), n: betChips(won), t0: now + 1060 + d, ms: 440, fade: true });
        }
        bj.sweeps.push({ x0: bx, y0: by, x1: px - 18, y1: py - 4, col, n, t0: now + 1000 + d, ms: 440, fade: true });
      });
      s.net = net;
      if (net > 0) {
        anyWin = true;
        tellMood(p, 'win', AUTO_DEAL_MS, s.hands.some(h => h.result === 'blackjack') ? null : 'win');
      } else if (net < 0) {
        tellMood(p, s.hands.some(h => h.result === 'bust') ? 'nervous' : 'idle', 1700, 'lose');
      } else {
        tellMood(p, 'idle', 0, 'push');
      }
    }
    bj.phase = 'done';
    bj.finishAt = now;
    bj.dealAt = now + AUTO_DEAL_MS;
    bj.endFocus = 1;
    banner = dn ? 'DEALER BLACKJACK' : dt > 21 ? 'DEALER BUSTS WITH ' + dt : 'DEALER STANDS ON ' + dt;
    const me = seats.find(p => bj.spots[p.i] && !botSeat(p)) || seats.find(p => bj.spots[p.i]);
    detail = me ? bjNetText(me) : '';
    if (anyWin) sfx.win();
    else sfx.chime();
    CouchKit.haptic('success');
    sync();
  }

  function bjNetText(p: Seat): string {
    const s = bj.spots[p.i];
    const n = s ? s.net : 0;
    return p.name + (n > 0 ? ' wins ' + money(n) : n < 0 ? ' loses ' + money(-n) : ' pushes');
  }

  function bjTick(): void {
    if (bj.phase === 'deal') {
      if (now >= bj.due) bjAfterDeal();
    } else if (bj.phase === 'play') {
      const s = bj.spots[bj.turn];
      const p = seats[bj.turn];
      if (!s || !p) return bjAdvance();
      const h = s.hands[s.active];
      if (!h || h.done) {
        if (now >= bj.due) bjAdvance();
        return;
      }
      if (now < bj.due) return;
      if (botSeat(p) && !away(p)) bjBot(p);
      else if (!activeSeat(p)) bjAct(p.i, 'stand');
      else if (table.timer && now - bj.turnAt >= table.timer * 1000) bjAct(p.i, 'stand');
    } else if (bj.phase === 'dealer') {
      if (now >= bj.due) bjDealerStep();
    } else if (bj.phase === 'done' && now >= bj.dealAt) {
      bjStart();
    }
  }

  // Hands returned to the stack if the table flips away mid-round.
  function bjAbort(): void {
    if (bj.phase === 'done' || bj.phase === 'idle') return;
    for (const p of seats) {
      const s = bj.spots[p.i];
      if (s) for (const h of s.hands) p.stack += h.bet;
    }
    bj.spots = Array(6).fill(null);
    bj.phase = 'idle';
  }

  function bjSeatView(p: Seat): SeatView {
    const s = bj.spots[p.i];
    const active = bj.phase === 'play' && bj.turn === p.i;
    const done = bj.phase === 'done';
    const won = done && !!s && s.net > 0;
    let seatPill: SeatPill | null = null;
    if (active && !botSeat(p) && !localSeat(p)) seatPill = ['YOUR TURN', 'brass'];
    else if (done && s) seatPill = s.net > 0 ? ['WINS ' + money(s.net), 'brass'] : s.net < 0 ? ['LOSES ' + money(-s.net), 'dim'] : ['PUSH', 'dark'];
    else if (away(p) && !done) seatPill = ['RECONNECTING', 'dim'];
    else if (!s && bj.phase !== 'idle') seatPill = ['NEXT HAND', 'dim'];
    return { active, won, dim: !s && bj.phase !== 'idle', prog: turnProgress(p, bj.turnAt, bj.due), sub: money(p.stack), pill: seatPill };
  }

  function bjHandAnchor(i: number, k: number, n: number): [number, number] {
    const L = BJ_LAYOUT[i]!;
    return [L.cx + (n > 1 ? (k - 0.5) * BJ_SPLIT : 0), L.cy];
  }

  function bjCardXY(i: number, k: number, n: number, j: number): [number, number] {
    const [x, y] = bjHandAnchor(i, k, n);
    return [x + j * BJ_DX, y + j * BJ_DY];
  }

  function bjBetXY(i: number, k: number, n: number): [number, number] {
    const [x, y] = BJ_LAYOUT[i]!.bet;
    return [x + (n > 1 ? (k - 0.5) * 46 : 0), y];
  }

  function bjHandXY(i: number): [number, number] {
    const s = bj.spots[i];
    const L = BJ_LAYOUT[i];
    if (!s || !L) return L ? [L.cx, L.cy] : [640, 300];
    const h = s.hands[s.active];
    return bjCardXY(i, s.active, s.hands.length, Math.max(0, h.cards.length - 1) / 2);
  }

  function dealerCardXY(j: number, n: number): [number, number] {
    return [DEALER_XY[0] - (n - 1) * 20 + j * 40, DEALER_XY[1]];
  }

  // Felt markings: curved brass-ink rules, bet circles and the shoe.
  function arcText(s: string, R: number, cy: number, size: number, color: string, gap: number): void {
    c.font = font(size, 'b');
    const chars = [...s];
    const widths = chars.map(ch => c.measureText(ch).width);
    const total = widths.reduce((a, b) => a + b, 0) + gap * (chars.length - 1);
    let a = -total / 2 / R;
    chars.forEach((ch, k) => {
      const mid = a + widths[k] / 2 / R;
      c.save();
      c.translate(640 + R * Math.sin(mid), cy + R * Math.cos(mid));
      c.rotate(-mid);
      c.fillStyle = color;
      c.textAlign = 'center';
      c.textBaseline = 'middle';
      c.fillText(ch, 0, 0);
      c.restore();
      a += (widths[k] + gap) / R;
    });
  }

  const BJ_ARC_CY = -190;
  function bjFelt(): void {
    const ink = theme.ink;
    blit(
      sprite('bjfelt' + ink + theme.inlay[0], W, 200, () => {
        c.translate(0, -250);
        for (const [R, a0] of [[500, 0.36], [564, 0.33]]) {
          c.beginPath();
          c.arc(640, BJ_ARC_CY, R, Math.PI / 2 - a0, Math.PI / 2 + a0);
          c.strokeStyle = theme.inlay[0];
          c.globalAlpha = 0.55;
          c.lineWidth = 1.6;
          c.stroke();
          c.globalAlpha = 1;
        }
        arcText('BLACKJACK PAYS 3 TO 2', 522, BJ_ARC_CY, 17, 'rgba(' + ink + ',.62)', 3.2);
        arcText('DEALER STANDS ON ALL 17S', 545, BJ_ARC_CY, 11, 'rgba(' + ink + ',.5)', 2.6);
        for (const sg of [-1, 1]) {
          suit(sg < 0 ? 0 : 2, 640 + sg * 533 * Math.sin(0.34), BJ_ARC_CY + 533 * Math.cos(0.34), 5, 'rgba(' + ink + ',.42)');
        }
      }),
      0,
      250,
    );
    for (const i of BJ_ORDER) {
      const L = BJ_LAYOUT[i];
      if (!L) continue;
      blit(
        sprite('bjring' + ink, 48, 30, () => {
          ring(24, 15, 21, 12, 'rgba(' + ink + ',.34)', 1.4);
          ring(24, 15, 16, 8.5, 'rgba(' + ink + ',.14)', 1);
        }),
        L.bet[0] - 24,
        L.bet[1] - 15,
      );
    }
  }

  function drawShoe(): void {
    const [x, y] = SHOE;
    const left = bj.shoe.length / (52 * 6);
    blit(
      sprite('shoe', 132, 84, () => {
        fillPoly([[14, 64], [118, 64], [126, 72], [22, 74]], 'rgba(0,0,0,.4)');
        fillPoly([[10, 22], [104, 14], [122, 22], [122, 62], [18, 70], [10, 62]], lin(0, 14, 0, 70, [[0, '#2b2d34'], [0.5, '#17181d'], [1, '#0b0b0e']]));
        fillPoly([[10, 22], [104, 14], [122, 22], [28, 30]], lin(10, 14, 122, 30, [[0, '#4a4d58'], [1, '#26282f']]));
        strokePoly([[10, 22], [28, 30], [28, 70]], 'rgba(214,177,106,.55)', 1.2, false);
        fillPoly([[12, 30], [26, 36], [26, 62], [12, 58]], lin(0, 30, 0, 62, [[0, '#d8b266'], [1, '#8a6426']]));
        c.save();
        c.translate(19, 47);
        c.rotate(-0.08);
        c.drawImage(backFor(22, 30), -11, -15);
        c.restore();
        line(30, 66, 120, 58, 'rgba(255,240,210,.12)');
        spaced('SHOE', 76, 46, 9, 'rgba(214,177,106,.75)', 2.4, 'center', 'b');
      }),
      x - 66,
      y - 42,
    );
    fillRR(x - 30, y + 26, 60, 4, 2, 'rgba(0,0,0,.5)');
    fillRR(x - 30, y + 26, Math.max(3, 60 * left), 4, 2, lin(x - 30, 0, x + 30, 0, [[0, '#9c7434'], [1, '#f2d690']]));
  }

  function drawBJDealer(): void {
    const n = bj.dealer.length;
    const isRevealed = now >= bj.holeAt + 160;
    bj.dealer.forEach((e, j) => {
      const [x, y] = dealerCardXY(j, n);
      dealtCard(e, e.at, SHOE, x, y, j % 2 ? 0.03 : -0.02, CW, CH, e.card, e.up ? { face: true } : { face: true, flipAt: bj.holeAt });
    });
    if (!n || now < bj.dealer[0].at + 400) return;
    const cards = isRevealed ? dealerCards() : [bj.dealer[0].card];
    const v = bjTotal(cards);
    const label = isRevealed
      ? bj.natural
        ? 'BLACKJACK'
        : v.total > 21
          ? 'BUST'
          : (v.soft && v.total < 21 ? 'SOFT ' : '') + v.total
      : 'SHOWS ' + (cards[0].value === 14 ? 'ACE' : v.total);
    tag(label, DEALER_XY[0], DEALER_XY[1] + 60, label === 'BUST' ? 'red' : label === 'BLACKJACK' ? 'brass' : 'dark');
    pill('DEALER', DEALER_XY[0], DEALER_XY[1] - 58, 'dark');
  }

  const BJ_RESULT_TEXT: Record<BjResult, string> = {
    '': '',
    win: 'WIN',
    blackjack: 'PAID 3 TO 2',
    push: 'PUSH',
    lose: 'LOSE',
    bust: '',
  };

  function drawBJSpot(i: number): void {
    const s = bj.spots[i];
    if (!s) return;
    const n = s.hands.length;
    const done = bj.phase === 'done';
    s.hands.forEach((h, k) => {
      const [bx, by] = bjBetXY(i, k, n);
      const drop = Math.max(0, 1 - (now - h.betAt) / 220) * 10;
      if (now < h.chipsUntil) {
        drawChips(bx, by - drop, chipCol(h.bet), betChips(h.bet), 14);
        const label = money(h.bet);
        const w = Math.ceil(measure(label, 13, 'd') + 16);
        blit(
          sprite('bet' + label, w, 19, () => {
            fillRR(0, 0, w, 19, 9.5, 'rgba(10,16,12,.6)');
            text(label, w / 2, 10, 13, IVORY, 'center', 'd');
          }),
          bx - w / 2,
          by + 9,
        );
      }
      if (now >= h.winAt && now < h.winUntil) drawChips(bx + 20, by, chipCol(h.paid - h.bet), betChips(h.paid - h.bet), 14);
      const active = bj.phase === 'play' && bj.turn === i && s.active === k && !h.done;
      const pulse = active ? 0.7 + 0.3 * Math.sin(now / 240) : 0;
      h.cards.forEach((e, j) => {
        const [x, y] = bjCardXY(i, k, n, j);
        dealtCard(e, e.at, SHOE, x, y, j % 2 ? 0.05 : -0.04, CW, CH, e.card, {
          face: true,
          rim: pulse,
          dim: done && (h.result === 'lose' || h.result === 'bust') && now > bj.finishAt + 300 ? 0.3 : 0,
        });
      });
      if (h.cards.length < 2 || now < h.cards[1].at + 400) return;
      const [ax, ay] = bjHandAnchor(i, k, n);
      const label = bjLabel(h);
      const res = done ? BJ_RESULT_TEXT[h.result] : '';
      const text_ = res ? (label === 'BLACKJACK' && h.result === 'blackjack' ? label : label + '   ' + res) : label;
      const kind: TagKind =
        label === 'BUST'
          ? 'red'
          : h.result === 'blackjack' || label === 'BLACKJACK'
            ? 'brass'
            : done && h.result === 'win'
              ? 'green'
              : done && h.result === 'lose'
                ? 'dim'
                : 'dark';
      tag(text_, ax + (h.cards.length > 2 ? 14 : 8), ay + 50, kind);
    });
  }

  function drawBJ(): void {
    bjFelt();
    drawShoe();
    drawBJDealer();
    for (const i of BJ_ORDER) drawBJSpot(i);
    chipFlights(bj.sweeps);
    drawRests();
  }

  // ---------------------------------------------------------------- Gin Rummy
  const RM = { cw: 62, ch: 86, stock: [566, 352] as Point2, discard: [716, 352] as Point2, hostY: 522, oppY: 238, knock: 10, target: 100 };
  const rm: RmState = {
    phase: 'idle',
    players: null,
    hand: 0,
    hands: {},
    stock: [],
    discard: [],
    turn: -1,
    dealer: -1,
    due: 0,
    turnAt: 0,
    dealAt: Infinity,
    finishAt: 0,
    taken: null,
    cursor: 0,
    focus: 0,
    barFocus: 0,
    score: {},
    result: null,
    fly: new Map(),
    matchOver: false,
    cache: new Map(),
    drawn: null,
    oppIdx: 0,
  };
  const RM_BOTS: readonly number[] = [3, 1, 4, 5, 2];
  const rmRank = (k: Card): number => (k.value === 14 ? 1 : k.value);
  const rmPts = (k: Card): number => Math.min(10, rmRank(k));
  const rmCmp = (a: Card, b: Card): number => rmRank(a) - rmRank(b) || a.suit - b.suit;
  const rmOther = (i: number): number => (rm.players![0] === i ? rm.players![1] : rm.players![0]);

  function rmPlayers(): number[] {
    const opp = mobile(seats[5]) ? 5 : RM_BOTS[rm.oppIdx % RM_BOTS.length];
    return [0, opp].filter(i => activeSeat(seats[i]));
  }

  // Every legal meld (sets of 3-4, same-suit runs of 3+) as index lists into `cards`.
  function rmMelds(cards: Card[]): number[][] {
    const out: number[][] = [];
    const byRank: Record<number, number[]> = {};
    cards.forEach((k, i) => {
      const r = rmRank(k);
      (byRank[r] = byRank[r] || []).push(i);
    });
    for (const r in byRank) {
      const g = byRank[r];
      if (g.length < 3) continue;
      out.push(g.slice());
      if (g.length === 4) {
        for (let skip = 0; skip < 4; skip++) out.push(g.filter((_, k) => k !== skip));
      }
    }
    for (let s = 0; s < 4; s++) {
      const at: number[] = Array(15).fill(-1);
      cards.forEach((k, i) => {
        if (k.suit === s) at[rmRank(k)] = i;
      });
      for (let a = 1; a <= 11; a++) {
        if (at[a] < 0 || at[a + 1] < 0) continue;
        for (let b = a + 2; b <= 13 && at[b] >= 0; b++) {
          const run: number[] = [];
          for (let r = a; r <= b; r++) run.push(at[r]);
          out.push(run);
        }
      }
    }
    return out;
  }

  // Exact minimum-deadwood arrangement: memoised search over the bitmask of unassigned cards.
  function rmSolve(cards: Card[]): RmSolution {
    const key = cards.map(cardKey).sort().join(',');
    const hit = rm.cache.get(key);
    if (hit && hit.cards.length === cards.length && hit.cards.every(k => cards.includes(k))) return hit;
    const cand = rmMelds(cards).map(m => ({ m, mask: m.reduce((a, i) => a | (1 << i), 0) }));
    const pts = cards.map(rmPts);
    const memo = new Map<number, { v: number; choice: number }>();
    const low = (m: number): number => 31 - Math.clz32(m & -m);
    const f = (avail: number): number => {
      if (!avail) return 0;
      const got = memo.get(avail);
      if (got) return got.v;
      const i = low(avail);
      let v = pts[i] + f(avail & ~(1 << i));
      let choice = -1;
      for (let k = 0; k < cand.length; k++) {
        const cm = cand[k].mask;
        if (cm & (1 << i) && (cm & avail) === cm) {
          const w = f(avail & ~cm);
          if (w < v) {
            v = w;
            choice = k;
          }
        }
      }
      memo.set(avail, { v, choice });
      return v;
    };
    const full = cards.length ? (1 << cards.length) - 1 : 0;
    const deadwood = f(full);
    const melds: Card[][] = [];
    const dead: Card[] = [];
    for (let avail = full; avail; ) {
      const entry = memo.get(avail)!;
      const i = low(avail);
      if (entry.choice < 0) {
        dead.push(cards[i]);
        avail &= ~(1 << i);
      } else {
        melds.push(cand[entry.choice].m.map(j => cards[j]));
        avail &= ~cand[entry.choice].mask;
      }
    }
    const out: RmSolution = { cards: cards.slice(), deadwood, melds, dead };
    if (rm.cache.size > 600) rm.cache.clear();
    rm.cache.set(key, out);
    return out;
  }

  const isRun = (m: Card[]): boolean => m.length > 1 && m[0].suit === m[1].suit && rmRank(m[0]) !== rmRank(m[1]);

  // Defender's best result against fixed knocker melds: every own-meld combination, then maximal layoffs
  // (run extensions preferred over a set's fourth card, since only runs can keep growing).
  function rmLayoff(kMelds: Card[][], cards: Card[]): RmLayoffResult {
    const cand = rmMelds(cards).map(m => ({ m, mask: m.reduce((a, i) => a | (1 << i), 0) }));
    let best: RmLayoffResult | null = null;
    type ExtMeld = { run: true; suit: Suit; lo: number; hi: number } | { run: false; rank: number; size: number };
    const tryRest = (used: number[][], avail: number): void => {
      const ext: ExtMeld[] = kMelds.map(m =>
        isRun(m)
          ? { run: true, suit: m[0].suit, lo: Math.min(...m.map(rmRank)), hi: Math.max(...m.map(rmRank)) }
          : { run: false, rank: rmRank(m[0]), size: m.length },
      );
      const rest = cards.filter((_, i) => avail & (1 << i));
      const laid: Card[] = [];
      let moved = true;
      while (moved) {
        moved = false;
        for (let i = 0; i < rest.length; i++) {
          const k = rest[i];
          const r = rmRank(k);
          const e =
            ext.find(x => x.run && x.suit === k.suit && (r === x.lo - 1 || r === x.hi + 1)) ||
            ext.find(x => !x.run && x.rank === r && x.size < 4);
          if (!e) continue;
          if (e.run) {
            if (r === e.lo - 1) e.lo = r;
            else e.hi = r;
          } else {
            e.size++;
          }
          laid.push(k);
          rest.splice(i, 1);
          i--;
          moved = true;
        }
      }
      const dw = rest.reduce((a, k) => a + rmPts(k), 0);
      if (!best || dw < best.deadwood) best = { deadwood: dw, melds: used.map(m => m.map(j => cards[j])), laid, dead: rest };
    };
    const dfs = (start: number, avail: number, used: number[][]): void => {
      tryRest(used, avail);
      for (let k = start; k < cand.length; k++) {
        if ((cand[k].mask & avail) === cand[k].mask) dfs(k + 1, avail & ~cand[k].mask, used.concat([cand[k].m]));
      }
    };
    dfs(0, cards.length ? (1 << cards.length) - 1 : 0, []);
    return best || { deadwood: 0, melds: [], laid: [], dead: [] };
  }

  // Display order: melds (each sorted) by lowest rank, then deadwood by rank.
  function rmArrange(cards: Card[], extra?: RmSolution | RmLayoffResult): RmArranged {
    const sol = extra || rmSolve(cards);
    const groups: RmGroup[] = [];
    const order: Card[] = [];
    const add = (list: Card[], kind: RmGroupKind): void => {
      if (!list.length) return;
      groups.push({ start: order.length, len: list.length, kind });
      order.push(...list);
    };
    sol.melds
      .map(m => m.slice().sort(rmCmp))
      .sort((a, b) => rmCmp(a[0], b[0]))
      .forEach(m => add(m, isRun(m) ? 'RUN' : 'SET'));
    if ('laid' in sol && sol.laid) add(sol.laid.slice().sort(rmCmp), 'LAID OFF');
    add(sol.dead.slice().sort(rmCmp), 'DEADWOOD');
    return { order, groups, deadwood: sol.deadwood };
  }

  function rmSynergy(card: Card, rest: Card[]): number {
    const r = rmRank(card);
    let s = 0;
    for (const o of rest) {
      if (o === card) continue;
      const or = rmRank(o);
      if (or === r) s += 3;
      else if (o.suit === card.suit) {
        const d = Math.abs(or - r);
        if (d === 1) s += 3;
        else if (d === 2) s += 1.5;
      }
    }
    return s;
  }

  function rmBestDiscard(handCardsList: Card[], forbid: Card | null): { card: Card; deadwood: number; score: number } | null {
    let best: { card: Card; deadwood: number; score: number } | null = null;
    for (const k of handCardsList) {
      if (k === forbid) continue;
      const rem = handCardsList.filter(x => x !== k);
      const sol = rmSolve(rem);
      const d = sol.deadwood;
      const syn = rmSynergy(k, sol.dead);
      // Prefer lowest deadwood; break ties by shedding high deadwood with least pair/connector synergy.
      const score = d * 100 + syn * 6 - rmPts(k) * 2;
      if (!best || score < best.score) best = { card: k, deadwood: d, score };
    }
    return best;
  }

  const rmHostLocal = (): boolean => !!rm.players && rm.players[0] === 0 && localSeat(seats[0]);

  function rmStart(): void {
    if (rm.matchOver && !mobile(seats[5])) rm.oppIdx = (rm.oppIdx + 1) % RM_BOTS.length;
    const pl = rmPlayers();
    rm.result = null;
    rm.taken = null;
    rm.drawn = null;
    rm.cache.clear();
    rm.fly = new Map();
    holdAct.active = false;
    tellReset();
    if (pl.length < 2) {
      rm.players = null;
      rm.phase = 'idle';
      rm.dealAt = Infinity;
      rm.turn = -1;
      banner = 'WAITING FOR PLAYERS';
      detail = 'Join on a phone or turn bots on for Gin';
      sync();
      return;
    }
    if (rm.matchOver || !rm.players || rm.players.join() !== pl.join()) {
      rm.score = { [pl[0]]: 0, [pl[1]]: 0 };
      rm.matchOver = false;
    }
    rm.players = pl;
    rm.hand++;
    rm.dealer = rm.dealer === pl[0] ? pl[1] : pl[0];
    const first = rmOther(rm.dealer);
    const d = freshDeck();
    rm.hands = { [pl[0]]: [], [pl[1]]: [] };
    let t = now + 300;
    for (let k = 0; k < 10; k++) {
      for (const i of [first, rm.dealer]) {
        const card = d.pop()!;
        rm.hands[i].push(card);
        rm.fly.set(card, { from: RM.stock, at: t });
        t += 70;
      }
    }
    rm.stock = d;
    const up = rm.stock.pop()!;
    rm.discard = [up];
    rm.fly.set(up, { from: RM.stock, at: t + 80 });
    rm.turn = first;
    rm.phase = 'draw';
    rm.turnAt = t + 500;
    rm.dealAt = Infinity;
    rm.cursor = 0;
    rm.barFocus = 0;
    tvFocus = 0;
    rm.due = t + 500 + (botSeat(seats[first]) ? 800 + Math.random() * 600 : 0);
    banner = '';
    detail = '';
    sfx.swish(3);
    rmThink();
    sync();
  }

  function rmThink(): void {
    const p = seats[rm.turn];
    if (!p || !hasPortrait(p)) return;
    const t = tells[p.i];
    const d = rmSolve(rm.hands[p.i]).deadwood;
    const mood: MoodId = d <= 10 ? 'confident' : d >= 40 ? 'nervous' : 'thinking';
    setMood(t, mood, 3000);
    t.base = mood === 'nervous' ? 'idle' : mood;
    t.gaze = rm.phase === 'draw' ? 'pot' : 'cards';
    t.glance = null;
    if (d <= 14 && Math.random() < 0.4) t.peek = { t0: now + 300, card: Math.floor(Math.random() * rm.hands[p.i].length) };
  }

  function rmDraw(seat: number, src: 'stock' | 'discard'): boolean {
    if (rm.phase !== 'draw' || rm.turn !== seat) return false;
    let card: Card;
    if (src === 'discard') {
      if (!rm.discard.length) return false;
      card = rm.discard.pop()!;
      rm.taken = card;
      rm.fly.set(card, { from: RM.discard, at: now });
      const p = seats[seat];
      if (hasPortrait(p)) tellQuip(p, 'take');
      glanceAll(RM.discard[0], RM.discard[1], 700, seat, 160);
    } else {
      if (!rm.stock.length) return false;
      card = rm.stock.pop()!;
      rm.taken = null;
      rm.fly.set(card, { from: RM.stock, at: now });
    }
    rm.hands[seat].push(card);
    rm.drawn = card;
    rm.phase = 'discard';
    rm.turnAt = now;
    rm.barFocus = 0;
    rm.due = now + 460 + (botSeat(seats[seat]) ? 650 + Math.random() * 700 : 0);
    if (seat === 0 && rmHostLocal()) {
      const best = rmBestDiscard(rm.hands[0], rm.taken);
      const view = rmArrange(rm.hands[0]);
      rm.cursor = Math.max(0, view.order.indexOf(best ? best.card : card));
    }
    sfx.flick();
    rmThink();
    holdAct.active = false;
    sync();
    return true;
  }

  function rmDiscard(seat: number, card: Card, knock: boolean): boolean {
    if (rm.phase !== 'discard' || rm.turn !== seat) return false;
    const h = rm.hands[seat];
    const k = h.indexOf(card);
    if (k < 0 || card === rm.taken) return false;
    if (knock && rmSolve(h.filter(x => x !== card)).deadwood > RM.knock) return false;
    const st = cardTrack.get(card);
    h.splice(k, 1);
    rm.fly.set(card, { from: st ? [st.x, st.y] : [640, RM.hostY], at: now });
    rm.discard.push(card);
    rm.taken = null;
    rm.drawn = null;
    sfx.fold();
    if (mobile(seats[seat]) || seat === 0) CouchKit.haptic('light');
    if (knock) {
      rmKnock(seat);
      return true;
    }
    if (rm.stock.length <= 2) {
      rmVoid('STOCK EXHAUSTED', 'Hand is a draw with no score');
      return true;
    }
    rm.turn = rmOther(seat);
    rm.phase = 'draw';
    rm.turnAt = now;
    rm.cursor = Math.min(rm.cursor, 9);
    tvFocus = 0;
    rm.due = now + 520 + (botSeat(seats[rm.turn]) ? 750 + Math.random() * 700 : 0);
    if (rm.stock.length <= 8 && rm.players) {
      const p = seats.find(q => rm.players!.includes(q.i) && hasPortrait(q));
      if (p) tellQuip(p, 'stock');
    }
    rmThink();
    sync();
    return true;
  }

  function rmVoid(title: string, why: string): void {
    rm.phase = 'done';
    rm.result = { kind: 'draw' };
    rm.dealAt = now + AUTO_DEAL_MS;
    rm.turn = -1;
    banner = title;
    detail = why;
    sfx.chime();
    sync();
  }

  function rmKnock(seat: number): void {
    const other = rmOther(seat);
    const ks = rmSolve(rm.hands[seat]);
    const gin = ks.deadwood === 0;
    const ds: RmLayoffResult = gin ? { ...rmSolve(rm.hands[other]), laid: [] } : rmLayoff(ks.melds, rm.hands[other]);
    let winner: number;
    let points: number;
    let kind: 'gin' | 'undercut' | 'knock';
    if (gin) {
      winner = seat;
      points = ds.deadwood + 25;
      kind = 'gin';
    } else if (ds.deadwood <= ks.deadwood) {
      winner = other;
      points = ks.deadwood - ds.deadwood + 25;
      kind = 'undercut';
    } else {
      winner = seat;
      points = ds.deadwood - ks.deadwood;
      kind = 'knock';
    }
    rm.score[winner] = (rm.score[winner] || 0) + points;
    rm.result = { knocker: seat, defender: other, kind, winner, points, k: ks, d: ds };
    rm.phase = 'done';
    rm.turn = -1;
    rm.dealAt = now + AUTO_DEAL_MS + 2500;
    rm.finishAt = now;
    const K = seats[seat];
    const Wn = seats[winner];
    banner = kind === 'gin' ? K.name + ' GOES GIN' : kind === 'undercut' ? Wn.name + ' UNDERCUTS' : K.name + ' KNOCKS';
    detail =
      Wn.name +
      ' scores ' +
      points +
      (kind === 'gin' ? ' with the Gin bonus' : kind === 'undercut' ? ' with the undercut bonus' : '') +
      '   deadwood ' +
      ks.deadwood +
      ' vs ' +
      ds.deadwood;
    if (rm.players && rm.score[winner] >= RM.target) {
      rm.matchOver = true;
      banner = Wn.name + ' WINS THE MATCH';
      detail = 'Final score ' + rm.score[rm.players[0]] + ' to ' + rm.score[rm.players[1]];
    }
    if (rm.players) {
      for (const i of rm.players) {
        const p = seats[i];
        if (i === winner) tellMood(p, 'win', AUTO_DEAL_MS, kind === 'knock' ? 'knock' : kind);
        else tellMood(p, kind === 'knock' ? 'nervous' : 'shock', 1800, 'lose');
      }
    }
    glanceAll(RM.discard[0], RM.discard[1], 900, -1, 200);
    sfx.win();
    CouchKit.haptic('success');
    sync();
  }

  function rmBot(p: Seat): void {
    const seat = p.i;
    const h = rm.hands[seat];
    if (rm.phase === 'draw') {
      const top = rm.discard[rm.discard.length - 1];
      let take = false;
      if (top) {
        const cur = rmSolve(h).deadwood;
        const more = h.concat([top]);
        const best = rmBestDiscard(more, top);
        take = !!best && best.deadwood < cur && rmSolve(more.filter(k => k !== best.card)).melds.some(m => m.includes(top));
      }
      rmDraw(seat, take && rm.stock.length ? 'discard' : rm.stock.length ? 'stock' : 'discard');
      return;
    }
    const best = rmBestDiscard(h, rm.taken);
    if (!best) return;
    const knockThresholds: Record<BotSkill, number> = { Off: 9, Relaxed: 6, Club: 9, Shark: 10 };
    const knockAt = knockThresholds[table.skill];
    const knock = best.deadwood === 0 || (best.deadwood <= knockAt && (best.deadwood <= 4 || rm.stock.length < 22 || table.skill === 'Shark'));
    rmDiscard(seat, best.card, knock);
  }

  function rmHostCursorCard(): Card | null {
    const view = rmArrange(rm.hands[0]);
    if (!view.order.length) return null;
    rm.cursor = clamp(rm.cursor, 0, view.order.length - 1);
    return view.order[rm.cursor];
  }

  function rmKnockValue(card: Card | null): number {
    if (!card || card === rm.taken) return -1;
    return rmSolve(rm.hands[0].filter(k => k !== card)).deadwood;
  }

  function rmTick(): void {
    if (rm.phase === 'done') {
      if (now >= rm.dealAt) rmStart();
      return;
    }
    if (rm.phase === 'idle') {
      if (rmPlayers().length === 2 && now >= (rm.dealAt === Infinity ? 0 : rm.dealAt)) rmStart();
      return;
    }
    const p = seats[rm.turn];
    if (!p || !rm.players) return;
    if (!rm.players.every(i => activeSeat(seats[i]))) {
      rmVoid('PLAYER LEFT', 'Shuffling up a new hand');
      rm.dealAt = now + 2500;
      return;
    }
    if (now < rm.due) return;
    if (botSeat(p) && !away(p)) rmBot(p);
    else if (table.timer && now - rm.turnAt >= table.timer * 1000) {
      if (rm.phase === 'draw') rmDraw(p.i, rm.stock.length ? 'stock' : 'discard');
      else {
        const b = rmBestDiscard(rm.hands[p.i], rm.taken);
        if (b) rmDiscard(p.i, b.card, false);
      }
    }
  }

  function rmSeatView(p: Seat): SeatView {
    const active = roundLive() && rm.turn === p.i;
    const r = rm.result;
    const done = rm.phase === 'done';
    const won = done && !!r && r.kind !== 'draw' && r.winner === p.i;
    let seatPill: SeatPill | null = null;
    if (active && !botSeat(p) && !localSeat(p)) seatPill = ['YOUR TURN', 'brass'];
    else if (won && r) {
      seatPill = [(r.kind === 'gin' ? 'GIN  ' : r.kind === 'undercut' ? 'UNDERCUT  ' : '') + '+' + r.points, 'brass'];
    } else if (done && r && r.kind !== 'draw') seatPill = [r.knocker === p.i ? 'KNOCKED' : 'DEFENDED', 'dim'];
    else if (away(p) && !done) seatPill = ['RECONNECTING', 'dim'];
    return { active, won, dim: false, prog: turnProgress(p, rm.turnAt, rm.due), sub: 'MATCH ' + (rm.score[p.i] || 0) + ' / ' + RM.target, pill: seatPill };
  }

  // Rummy tabletop: stock and discard in the centre, the opponent's fan up top and seat 0's rack at the bottom.
  interface RmSlots {
    pos: Map<Card, [number, number, number]>;
    w: number;
    h: number;
  }

  function rmSlots(top: boolean, view: RmArranged, spread: boolean): RmSlots {
    const n = view.order.length;
    const w = top && !spread ? CW : RM.cw;
    const pitch = top && !spread ? 24 : clamp(Math.floor((spread ? 600 : 560) / Math.max(1, n - 1)), 30, 52);
    const gap = top && !spread ? 0 : 14;
    const gaps = top && !spread ? 0 : view.groups.length - 1;
    const total = (n - 1) * pitch + gaps * gap;
    const out = new Map<Card, [number, number, number]>();
    const y = top ? RM.oppY : RM.hostY;
    let x = 640 - total / 2;
    let g = 0;
    view.order.forEach((k, j) => {
      while (g < view.groups.length - 1 && j >= view.groups[g].start + view.groups[g].len) {
        g++;
        x += gap;
      }
      out.set(k, [x, y, j]);
      x += pitch;
    });
    return { pos: out, w, h: w === CW ? CH : RM.ch };
  }

  function rmBrackets(view: RmArranged, slots: RmSlots, y: number, ink: string): void {
    for (const g of view.groups) {
      const a = slots.pos.get(view.order[g.start]);
      const b = slots.pos.get(view.order[g.start + g.len - 1]);
      if (!a || !b) continue;
      const x0 = a[0] - slots.w / 2 + 4;
      const x1 = b[0] + slots.w / 2 - 4;
      const dead = g.kind === 'DEADWOOD';
      const laid = g.kind === 'LAID OFF';
      const col = dead ? 'rgba(241,232,214,.4)' : laid ? 'rgba(139,217,181,.75)' : theme.inlay[0];
      line(x0, y, x1, y, col, dead ? 1.2 : 2);
      line(x0, y - 5, x0, y, col, dead ? 1.2 : 2);
      line(x1, y - 5, x1, y, col, dead ? 1.2 : 2);
      const label = dead ? 'DEADWOOD ' + (g.list ?? 0) : g.kind;
      spaced(
        label,
        (x0 + x1) / 2,
        y + 11,
        9,
        dead ? 'rgba(241,232,214,.55)' : laid ? 'rgba(170,236,204,.9)' : 'rgba(' + ink + ',.85)',
        1.6,
        'center',
        'b',
      );
    }
  }

  function rmView(seat: number): RmArranged {
    const done = rm.phase === 'done' && !!rm.result && rm.result.kind !== 'draw';
    const view =
      done && rm.result && rm.result.kind !== 'draw'
        ? rmArrange(rm.hands[seat], seat === rm.result.knocker ? rm.result.k : rm.result.d)
        : rmArrange(rm.hands[seat]);
    for (const g of view.groups) {
      if (g.kind === 'DEADWOOD') g.list = view.order.slice(g.start, g.start + g.len).reduce((a, k) => a + rmPts(k), 0);
    }
    return view;
  }

  function drawRummyPiles(): void {
    const [sx, sy] = RM.stock;
    const [dx, dy] = RM.discard;
    const n = rm.stock.length;
    const hostDraw = rm.phase === 'draw' && rm.turn === 0 && rmHostLocal() && !quick.open;
    const glowS = hostDraw && rm.focus === 0 ? 0.8 + 0.2 * Math.sin(now / 200) : 0;
    const glowD = hostDraw && rm.focus === 1 ? 0.8 + 0.2 * Math.sin(now / 200) : 0;
    if (glowS) {
      c.globalAlpha = glowS;
      c.drawImage(glowSprite(RM.cw, RM.ch, SPOT_RGB, 0.32), sx - RM.cw / 2 - 22, sy - RM.ch / 2 - 22);
      c.globalAlpha = 1;
    }
    const layers = Math.min(7, Math.ceil(n / 5));
    for (let k = 0; k < layers; k++) {
      const ox = -k * 0.7;
      const oy = -k * 1.1;
      fillRR(sx - RM.cw / 2 + ox + 1, sy - RM.ch / 2 + oy + 3, RM.cw, RM.ch, RM.cw * 0.09, 'rgba(0,0,0,.28)');
      c.drawImage(backFor(RM.cw, RM.ch), sx - RM.cw / 2 + ox, sy - RM.ch / 2 + oy);
    }
    if (!n) {
      blit(
        sprite('slot' + theme.ink + 'rm', RM.cw + 2, RM.ch + 2, () =>
          dashedRR(1.5, 1.5, RM.cw - 1, RM.ch - 1, 7, 'rgba(' + theme.ink + ',.3)'),
        ),
        sx - RM.cw / 2 - 1,
        sy - RM.ch / 2 - 1,
      );
    }
    tag('STOCK  ' + n, sx, sy + RM.ch / 2 + 18, 'dark');
    if (glowD && rm.discard.length) {
      c.globalAlpha = glowD;
      c.drawImage(glowSprite(RM.cw, RM.ch, SPOT_RGB, 0.32), dx - RM.cw / 2 - 22, dy - RM.ch / 2 - 22);
      c.globalAlpha = 1;
    }
    if (!rm.discard.length) {
      blit(
        sprite('slot' + theme.ink + 'rm', RM.cw + 2, RM.ch + 2, () =>
          dashedRR(1.5, 1.5, RM.cw - 1, RM.ch - 1, 7, 'rgba(' + theme.ink + ',.3)'),
        ),
        dx - RM.cw / 2 - 1,
        dy - RM.ch / 2 - 1,
      );
    }
    const pile = rm.discard.slice(-3);
    pile.forEach((card, j) => {
      const f = rm.fly.get(card) || { from: RM.discard, at: -1e5 };
      const wob = (((card.suit * 13 + card.value) % 7) - 3) * 0.035;
      dealtCard(card, f.at, f.from, dx + (j - pile.length + 1) * 1.5, dy + (j - pile.length + 1) * 0.8, wob, RM.cw, RM.ch, card, { face: true });
    });
    tag('DISCARD', dx, dy + RM.ch / 2 + 18, 'dark');
  }

  function drawRummyHand(seat: number, top: boolean): void {
    const hCards = rm.hands[seat];
    if (!hCards) return;
    const done = rm.phase === 'done' && !!rm.result && rm.result.kind !== 'draw';
    const faceUp = done || (!top && rmHostLocal());
    const view: RmArranged = faceUp
      ? rmView(seat)
      : { order: hCards.slice(), groups: [{ start: 0, len: hCards.length, kind: 'HAND' }], deadwood: 0 };
    const slots = rmSlots(top, view, top && done);
    const { w, h } = slots;
    const hostTurn = !top && rmHostLocal() && rm.turn === 0 && rm.phase === 'discard' && !quick.open;
    const cursorCard = hostTurn ? view.order[clamp(rm.cursor, 0, view.order.length - 1)] : null;
    const pk = top && hasPortrait(seats[seat]) ? tells[seat].peek : null;
    const laid = done && rm.result && rm.result.kind !== 'draw' && seat === rm.result.defender ? new Set(rm.result.d.laid || []) : null;
    view.order.forEach((card, j) => {
      const pos = slots.pos.get(card);
      if (!pos) return;
      const [x, y] = pos;
      const f = rm.fly.get(card) || { from: RM.stock, at: -1e5 };
      let lift = 0;
      let rot = top && !done ? (j - (view.order.length - 1) / 2) * 0.012 : 0;
      if (card === cursorCard) lift = 18 + 2 * Math.sin(now / 220);
      if (pk && now >= pk.t0 && pk.card !== undefined && j === pk.card % view.order.length) {
        const u = (now - pk.t0) / PEEK_MS;
        lift = 12 * (u < 0.22 ? easeOut(u / 0.22) : u > 0.78 ? 1 - easeOut((u - 0.78) / 0.22) : 1);
        rot -= 0.08;
      }
      if (card === rm.drawn && !top && faceUp && card !== cursorCard && now < f.at + 1400) {
        lift = Math.max(lift, 8 * (1 - clamp((now - f.at - 600) / 800, 0, 1)));
      }
      dealtCard(card, f.at, f.from, x, top ? y + lift * 0.4 : y, rot, w, h, card, {
        face: faceUp,
        lift: top ? 0 : lift,
        rim: card === cursorCard ? 1 : laid && laid.has(card) ? 0.8 : 0,
        dim: card === cursorCard && card === rm.taken ? 0.35 : 0,
      });
      if (hostTurn && card === cursorCard) {
        const py = y - h / 2 - lift - 16;
        if (card === rm.taken) tag('JUST TAKEN', x, py, 'dark');
        else {
          const dw = rmKnockValue(card);
          if (dw === 0) tag('GIN!', x, py, 'brass');
          else if (dw > 0 && dw <= RM.knock) tag('DEADWOOD ' + dw + '   CAN KNOCK', x, py, 'green');
        }
      }
    });
    if (faceUp) rmBrackets(view, slots, (top ? RM.oppY : RM.hostY) + h / 2 + 12, theme.ink);
    if (faceUp && (done || !top)) {
      const dw = view.groups.filter(g => g.kind === 'DEADWOOD').reduce((a, g) => a + (g.list || 0), 0);
      const x = top ? 1020 : 1040;
      const y = top ? RM.oppY : RM.hostY;
      tag((dw === 0 && view.order.length >= 10 ? 'GIN  ' : '') + 'DEADWOOD  ' + dw, x, y, dw === 0 ? 'brass' : dw <= RM.knock ? 'green' : 'dark');
    }
  }

  function drawRummy(): void {
    if (!rm.players) return;
    drawRummyPiles();
    drawRummyHand(rm.players[1], true);
    drawRummyHand(rm.players[0], false);
  }

  // ---------------------------------------------------------------- Avatars
  const SEAT_ACCENT: readonly string[] = ['#d6b16a', '#9fbfae', '#c89a92', '#9fb2d2', '#cdb084', '#b3a5cf'];
  const BOT_SUIT: readonly Suit[] = [0, 3, 1, 2, 0, 1];
  const hasFn = (name: keyof CouchKitAPI): boolean => typeof CouchKit[name] === 'function';
  const validColor = (v: unknown): string => (typeof v === 'string' && /^#[0-9a-f]{6}$/i.test(v) ? v : '');
  const imgIds = new WeakMap<CouchImage, string>();
  let host: CouchHostProfile | null = null;
  let imgSeq = 0;

  function imgKey(img: CouchImage): string {
    if (img._id) return 'i' + img._id;
    let k = imgIds.get(img);
    if (!k) {
      k = 'w' + ++imgSeq;
      imgIds.set(img, k);
    }
    return k;
  }

  function baseName(i: number): string {
    return i === 0 ? cleanName(host && host.name) || 'Host' : cast[i];
  }

  function refreshHost(): void {
    let h: CouchHostProfile | null = null;
    try {
      h = hasFn('hostProfile') ? CouchKit.hostProfile() : null;
    } catch (_) {
      h = null;
    }
    host = h && h.name ? h : null;
    if (!mobile(seats[0])) seats[0].name = baseName(0);
  }

  function profileFor(p: Seat): CouchPadProfile | CouchHostProfile | null {
    if (mobile(p) && p.slot !== null) return hasFn('getPadProfile') ? CouchKit.getPadProfile(p.slot) : null;
    return p.i === 0 ? host : null;
  }

  function avatarFor(p: Seat): AvatarInfo {
    const pr = profileFor(p);
    const img = pr && pr.avatarImage && pr.avatarImage.width ? pr.avatarImage : null;
    const emoji = !img && pr && 'emoji' in pr && typeof pr.emoji === 'string' ? pr.emoji : '';
    const accent = validColor(pr && 'color' in pr ? pr.color : '') || SEAT_ACCENT[p.i];
    const kind: AvatarInfo['kind'] = img ? 'img' : emoji ? 'emoji' : botSeat(p) ? 'bot' : 'mono';
    const mono = ([...String(p.name || '?').trim()][0] || '?').toUpperCase();
    return { img, emoji, accent, kind, mono, suit: BOT_SUIT[p.i], key: kind + ':' + (img ? imgKey(img) : emoji || mono) + accent };
  }

  function medallion(cx: number, cy: number, r: number, av: AvatarInfo): void {
    disc(cx, cy + 1.5, r + 1, r + 1, 'rgba(0,0,0,.45)');
    disc(cx, cy, r, r, rad(cx - r * 0.3, cy - r * 0.45, 1, cx, cy, r, [[0, '#3d3029'], [1, '#120d0b']]));
    if (av.img) {
      const iw = av.img.width;
      const ih = av.img.height;
      const s = Math.min(iw, ih);
      c.save();
      c.beginPath();
      c.arc(cx, cy, r - 1, 0, TAU);
      c.clip();
      c.drawImage(av.img, (iw - s) / 2, (ih - s) / 2, s, s, cx - r + 1, cy - r + 1, 2 * r - 2, 2 * r - 2);
      c.fillStyle = lin(0, cy - r, 0, cy + r, [
        [0, 'rgba(255,240,215,.16)'],
        [0.45, 'rgba(255,240,215,0)'],
        [1, 'rgba(0,0,0,.2)'],
      ]);
      c.fillRect(cx - r, cy - r, 2 * r, 2 * r);
      c.restore();
    } else if (av.emoji) text(av.emoji, cx, cy + 1, Math.round(r * 1.12), IVORY, 'center', 'm');
    else if (av.kind === 'bot') suit(av.suit, cx, cy + (av.suit === 0 || av.suit === 3 ? -1 : 0), r * 0.44, av.accent);
    else text(av.mono, cx, cy + 1, Math.round(r * 1.08), av.accent, 'center', 'b');
    ring(cx, cy, r, r, av.accent, 1.6);
    ring(cx, cy, r - 1.6, r - 1.6, 'rgba(0,0,0,.5)', 1);
  }

  // ---------------------------------------------------------------- Table setup
  const SW = 620;
  const SH = 680;
  const ROW_PITCH = 48;
  const setup: SetupState = {
    open: false,
    t0: 0,
    pausedAt: 0,
    row: SETUP_ROWS.length,
    btn: 0,
    picks: table.picks.slice(),
    cv: null,
    key: '',
    frozen: null,
    frozenKey: '',
  };
  const setupKey = (): string => setup.picks.join(',') + '|' + table.picks.join(',') + '|' + setup.row + '|' + setup.btn;
  const KEY_CMD: Record<string, NavCmd> = {
    Escape: 'menu',
    KeyM: 'menu',
    ContextMenu: 'menu',
    ArrowUp: 'up',
    ArrowDown: 'down',
    ArrowLeft: 'left',
    ArrowRight: 'right',
    Enter: 'select',
    Space: 'select',
    Backspace: 'back',
  };
  const PAD_CMD: readonly (readonly [number, NavCmd])[] = [
    [9, 'menu'],
    [1, 'back'],
    [0, 'select'],
    [2, 'flip'],
    [12, 'up'],
    [13, 'down'],
    [14, 'left'],
    [15, 'right'],
  ];
  const HOLD_MS = 750;
  const holdAct = { active: false, id: -1, start: 0, fired: false };
  const padHeld: Record<number, boolean> = {};
  const keyCmdAt: Partial<Record<NavCmd, number>> = {};

  function blip(f: number): void {
    CouchKit.playTone(f, 18, 0, 0.035);
  }

  function openSetup(): void {
    setup.open = true;
    setup.t0 = now;
    setup.pausedAt = now;
    setup.picks = table.picks.slice();
    setup.row = SETUP_ROWS.length;
    setup.btn = 0;
    if (hasFn('setMenuExitsApp')) CouchKit.setMenuExitsApp(true);
    sfx.chime();
    sync();
  }

  function closeSetup(deal: boolean): void {
    setup.open = false;
    setup.frozenKey = '';
    if (hasFn('setMenuExitsApp')) CouchKit.setMenuExitsApp(false);
    const d = now - setup.pausedAt;
    due += d;
    turnAt += d;
    dealAt += d;
    bj.due += d;
    bj.turnAt += d;
    bj.dealAt += d;
    rm.due += d;
    rm.turnAt += d;
    rm.dealAt += d;
    if (deal) newTable();
    else {
      blip(660);
      sync();
    }
  }

  function setupInput(cmd: NavCmd): void {
    const n = SETUP_ROWS.length;
    if (cmd === 'menu' || cmd === 'back') return closeSetup(false);
    if (cmd === 'up' || cmd === 'down') {
      const r = clamp(setup.row + (cmd === 'up' ? -1 : 1), 0, n);
      if (r !== setup.row) {
        setup.row = r;
        blip(990);
      }
      return;
    }
    if (setup.row === n) {
      if (cmd === 'left' || cmd === 'right') {
        setup.btn = cmd === 'left' ? 0 : 1;
        blip(990);
      } else if (cmd === 'select') closeSetup(setup.btn === 1);
      return;
    }
    const k = setup.row;
    const len = SETUP_ROWS[k].options.length;
    setup.picks[k] = (setup.picks[k] + (cmd === 'left' ? -1 : 1) + len) % len;
    if (SETUP_ROWS[k].key === 'game') setup.picks = chooseGame(gameByName(String(SETUP_ROWS[k].options[setup.picks[k]])).id, setup.picks);
    if (SETUP_ROWS[k].key === 'theme') roomPinned = true;
    if (SETUP_ROWS[k].live) applyLivePrefs(setup.picks);
    blip(1320);
  }

  function command(cmd: NavCmd, fromPad: boolean): void {
    const t = Date.now();
    if (fromPad) {
      if (t - (keyCmdAt[cmd] || 0) < 250) return;
    } else {
      keyCmdAt[cmd] = t;
    }
    if (lobby && lobby.state && lobby.state.open) {
      if (cmd === 'up' || cmd === 'down' || cmd === 'left' || cmd === 'right' || cmd === 'select') lobby.handleInput(cmd);
      return;
    }
    if (cmd === 'flip') {
      if (!setup.open) toggleQuick();
      return;
    }
    if (quick.open) {
      quickInput(cmd);
      return;
    }
    if (setup.open) {
      setupInput(cmd);
      return;
    }
    if (cmd === 'menu') {
      openSetup();
      return;
    }
    if (game === 'blackjack') {
      bjCommand(cmd, fromPad);
      return;
    }
    if (game === 'rummy') {
      rmCommand(cmd);
      return;
    }
    if (street === 4) {
      const show = localSeat(seats[0]) && canShow(seats[0]);
      if (show && (cmd === 'left' || cmd === 'right')) {
        endFocus = endFocus ? 0 : 1;
        blip(990);
      } else if (cmd === 'select') {
        if (show && endFocus === 1) showCards(seats[0]);
        else start();
      }
      return;
    }
    if (actor === 0 && localSeat(seats[0]) && street < 4) {
      const l = limits(seats[0]);
      const ids = l.raise ? [0, 1, 2] : [0, 1];
      if (cmd === 'left' || cmd === 'right') {
        const idx = Math.max(0, ids.indexOf(tvFocus));
        const nextId = ids[clamp(idx + (cmd === 'right' ? 1 : -1), 0, ids.length - 1)];
        if (nextId !== tvFocus) {
          tvFocus = nextId;
          holdAct.active = false;
          blip(990);
        }
      } else if ((cmd === 'up' || cmd === 'down') && l.raise && tvFocus === 2) {
        const nextSz = clamp(sizing + (cmd === 'up' ? BB : -BB), l.min, l.max);
        if (nextSz !== sizing) {
          sizing = nextSz;
          holdAct.active = false;
          blip(1320);
        }
      }
    }
  }

  function bjCommand(cmd: NavCmd, fromPad: boolean): void {
    const me = seats[0];
    if (bj.phase === 'done') {
      if (!localSeat(me)) bj.endFocus = 1;
      if ((cmd === 'left' || cmd === 'right') && localSeat(me)) {
        const f = cmd === 'left' ? 0 : 1;
        if (f !== bj.endFocus) {
          bj.endFocus = f;
          blip(990);
        }
      } else if ((cmd === 'up' || cmd === 'down') && bj.endFocus === 0) {
        const k = Math.max(0, BJ_BETS.indexOf(me.bjBet));
        const b = BJ_BETS[clamp(k + (cmd === 'up' ? 1 : -1), 0, BJ_BETS.length - 1)];
        if (b !== me.bjBet) {
          me.bjBet = b;
          blip(1320);
          bj.dealAt = Math.max(bj.dealAt, now + 3500);
        }
      } else if (cmd === 'select') {
        if (bj.endFocus === 1) bjStart();
        else {
          bj.endFocus = 1;
          blip(990);
        }
      }
      return;
    }
    if (!localSeat(me) || !bjReady(0)) return;
    const o = bjOptions(0);
    if (!o) return;
    const ids = [0, 1].concat(o.double ? [2] : [], o.split ? [3] : []);
    if (cmd === 'left' || cmd === 'right') {
      const idx = Math.max(0, ids.indexOf(tvFocus));
      const nextId = ids[clamp(idx + (cmd === 'right' ? 1 : -1), 0, ids.length - 1)];
      if (nextId !== tvFocus) {
        tvFocus = nextId;
        holdAct.active = false;
        blip(990);
      }
    } else if (cmd === 'select' && !fromPad) {
      bjFire(tvFocus);
    }
  }

  const BJ_ACTS: readonly BjAction[] = ['hit', 'stand', 'double', 'split'];
  function bjFire(id: number): void {
    const action = BJ_ACTS[id];
    if (action) bjAct(0, action);
  }

  function rmCommand(cmd: NavCmd): void {
    if (rm.phase === 'done') {
      if (cmd === 'select') rmStart();
      return;
    }
    if (!rmHostLocal() || rm.turn !== 0 || now < rm.due) return;
    if (rm.phase === 'draw') {
      const n = rm.discard.length ? 2 : 1;
      if (cmd === 'left' || cmd === 'right') {
        const f = clamp(rm.focus + (cmd === 'right' ? 1 : -1), 0, n - 1);
        if (f !== rm.focus) {
          rm.focus = f;
          blip(990);
        }
      } else if (cmd === 'select') rmDraw(0, rm.focus === 1 && n === 2 ? 'discard' : 'stock');
    } else if (rm.phase === 'discard') {
      const n = rm.hands[0].length;
      if (cmd === 'left' || cmd === 'right') {
        const k = clamp(rm.cursor + (cmd === 'right' ? 1 : -1), 0, n - 1);
        if (k !== rm.cursor) {
          rm.cursor = k;
          rm.barFocus = 0;
          blip(990);
        }
      } else if (cmd === 'up' || cmd === 'down') {
        const dw = rmKnockValue(rmHostCursorCard());
        if (dw >= 0 && dw <= RM.knock) {
          const f = cmd === 'up' ? 1 : 0;
          if (f !== rm.barFocus) {
            rm.barFocus = f;
            blip(1320);
          }
        }
      } else if (cmd === 'select') {
        const card = rmHostCursorCard();
        if (!card) return;
        if (card === rm.taken) {
          if (hasFn('playFoley')) CouchKit.playFoley('error');
          else blip(330);
          return;
        }
        rmDiscard(0, card, rm.barFocus === 1);
      }
    }
  }

  function hostHoldable(): boolean {
    if (game === 'blackjack') return localSeat(seats[0]) && bjReady(0);
    if (game === 'rummy') return false;
    return actor === 0 && localSeat(seats[0]) && street < 4;
  }

  function hostFire(id: number): void {
    if (game === 'blackjack') return bjFire(id);
    const l = limits(seats[0]);
    if (id === 0) act('fold');
    else if (id === 1) act('call');
    else if (id === 2 && l.raise) act('raise', sizing);
  }

  function pollPads(): void {
    let pads: (Gamepad | null)[] | null = null;
    try {
      pads = navigator.getGamepads ? navigator.getGamepads() : null;
    } catch (_) {
      pads = null;
    }
    let selectDown = false;
    for (const [b, cmd] of PAD_CMD) {
      let down = false;
      if (pads) {
        for (const gp of pads) if (gp && gp.connected && gp.buttons[b] && gp.buttons[b].pressed) down = true;
      }
      if (b === 0) selectDown = down;
      if (down && !padHeld[b]) command(cmd, true);
      padHeld[b] = down;
    }
    const canHold = !(lobby && lobby.state && lobby.state.open) && !setup.open && !quick.open && hostHoldable();
    if (canHold) {
      if (selectDown) {
        if (!holdAct.active && !holdAct.fired) {
          holdAct.active = true;
          holdAct.id = tvFocus;
          holdAct.start = now;
          blip(760);
        } else if (holdAct.active && holdAct.id === tvFocus && now - holdAct.start >= HOLD_MS) {
          const chosen = holdAct.id;
          holdAct.active = false;
          holdAct.fired = true;
          hostFire(chosen);
        }
      } else {
        if (holdAct.active) blip(520);
        holdAct.active = false;
        holdAct.fired = false;
        holdAct.id = -1;
      }
    } else if (!selectDown) {
      holdAct.active = false;
      holdAct.fired = false;
      holdAct.id = -1;
    } else {
      holdAct.active = false;
    }
  }

  function chevron(x: number, y: number, dir: number, col: string): void {
    c.lineCap = 'round';
    c.lineJoin = 'round';
    strokePoly([[x - dir * 4, y - 7], [x + dir * 3, y], [x - dir * 4, y + 7]], col, 2.2, false);
    c.lineCap = 'butt';
    c.lineJoin = 'miter';
  }

  function paintSetup(): void {
    const X = 20;
    const Y = 20;
    const n = SETUP_ROWS.length;
    const mid = X + SW / 2;
    for (let k = 4; k >= 1; k--) {
      fillRR(X - k * 3, Y - k * 3 + 10, SW + k * 6, SH + k * 6, 22 + k * 3, 'rgba(0,0,0,' + (0.14 * (1 - k / 5)).toFixed(3) + ')');
    }
    fillRR(
      X,
      Y,
      SW,
      SH,
      22,
      lin(0, Y, 0, Y + SH, [
        [0, 'rgba(64,52,44,.97)'],
        [0.55, 'rgba(36,29,25,.97)'],
        [1, 'rgba(23,18,15,.98)'],
      ]),
    );
    strokeRR(X + 1, Y + 1, SW - 2, SH - 2, 21, '#b08540', 2);
    strokeRR(X + 6, Y + 6, SW - 12, SH - 12, 17, 'rgba(242,214,144,.24)', 1);
    line(X + 30, Y + 3.5, X + SW - 30, Y + 3.5, 'rgba(255,240,220,.12)');
    ([0, 2, 1, 3] as const).forEach((st, k) => suit(st, mid + (k - 1.5) * 22, Y + 38, 5.5, 'rgba(214,177,106,.7)'));
    spaced('CARD NIGHT', mid, Y + 76, 34, '#f2d690', 8, 'center', 'b');
    spaced(
      gameByName(String(SETUP_ROWS[rowIndex('game')].options[setup.picks[rowIndex('game')]])).label + '   PRIVATE PHONE DECK',
      mid,
      Y + 108,
      11.5,
      'rgba(241,232,214,.62)',
      2.4,
      'center',
      'd',
    );
    line(X + 70, Y + 134.5, mid - 16, Y + 134.5, 'rgba(214,177,106,.32)');
    line(mid + 16, Y + 134.5, X + SW - 70, Y + 134.5, 'rgba(214,177,106,.32)');
    suit(1, mid, Y + 134.5, 5, BRASS);
    SETUP_ROWS.forEach((r, k) => {
      const ry = Y + 144 + k * ROW_PITCH;
      const sel = setup.row === k;
      const picked = setup.picks[k];
      const vx = X + SW - 156;
      fillRR(X + 32, ry, SW - 64, 42, 12, sel ? 'rgba(214,177,106,.14)' : 'rgba(0,0,0,.22)');
      strokeRR(X + 32.5, ry + 0.5, SW - 65, 41, 12, sel ? '#c9a35a' : 'rgba(255,236,206,.08)', sel ? 1.5 : 1);
      spaced(r.label, X + 58, ry + 21, 11.5, sel ? '#f2d690' : 'rgba(214,177,106,.7)', 2.0, 'left', 'b');
      if (!r.live && picked !== table.picks[k]) disc(X + 46, ry + 21, 2.6, 2.6, '#f2d690');
      if (r.key === 'theme') {
        const th = themeOf(String(r.options[picked]));
        const sx = X + 150;
        const sy = ry + 21;
        disc(sx, sy + 1.5, 17, 11, 'rgba(0,0,0,.4)');
        disc(sx, sy, 17, 11, ramp(th.rail, 0.3));
        disc(sx, sy, 12.5, 7.5, ramp(th.collar, 0.5));
        disc(sx, sy, 11, 6.5, th.felt[1]);
        ring(sx, sy, 7, 4, th.inlay[0], 1);
      }
      if (r.key === 'game') ([0, 2, 1, 3] as const).forEach((st, j) => suit(st, X + 140 + j * 12, ry + 21, 4, 'rgba(214,177,106,.55)'));
      text(r.showIndex(picked), vx, ry + 18, 19, sel ? '#fbf3e2' : IVORY, 'center', 'd');
      const chev = sel ? '#e9cd88' : 'rgba(214,177,106,.3)';
      chevron(vx - 96, ry + 21, -1, chev);
      chevron(vx + 96, ry + 21, 1, chev);
      r.options.forEach((_, j) => disc(vx + (j - (r.options.length - 1) / 2) * 11, ry + 34, 2.0, 2.0, j === picked ? BRASS : 'rgba(241,232,214,.2)'));
    });
    const ay = Y + 144 + n * ROW_PITCH + 8;
    const bw = (SW - 64 - 14) / 2;
    const setupBtns: readonly [string, 'dark' | 'brass'][] = [
      ['RESUME TABLE', 'dark'],
      ['DEAL NEW TABLE', 'brass'],
    ];
    setupBtns.forEach(([label, kind], j) => {
      const bx = X + 32 + j * (bw + 14);
      const focus = setup.row === n && setup.btn === j;
      if (focus) strokeRR(bx - 4, ay - 4, bw + 8, 60, 30, 'rgba(242,214,144,.85)', 2);
      if (kind === 'brass') {
        fillRR(bx, ay + 3, bw, 52, 26, 'rgba(0,0,0,.4)');
        fillRR(
          bx,
          ay,
          bw,
          52,
          26,
          lin(
            0,
            ay,
            0,
            ay + 52,
            focus ? [[0, '#fbebb8'], [0.5, '#e0bc70'], [1, '#ad823b']] : [[0, '#d9c48e'], [0.5, '#b8975a'], [1, '#8a6a34']],
          ),
        );
        strokeRR(bx + 0.5, ay + 0.5, bw - 1, 51, 25.5, '#6c4f22');
        spaced(label, bx + bw / 2, ay + 27, 14, '#2a1b0a', 2, 'center', 'b');
      } else {
        fillRR(bx, ay, bw, 52, 26, focus ? 'rgba(46,36,30,.95)' : 'rgba(20,15,12,.86)');
        strokeRR(bx + 0.5, ay + 0.5, bw - 1, 51, 25.5, focus ? '#d6b16a' : 'rgba(214,177,106,.42)', 1.5);
        spaced(label, bx + bw / 2, ay + 27, 14, focus ? '#fbf3e2' : 'rgba(241,232,214,.72)', 2, 'center', 'b');
      }
    });
    spaced('UP / DOWN  CHOOSE        LEFT / RIGHT  ADJUST        MENU  HOME SCREEN', mid, Y + SH - 22, 9.5, 'rgba(241,232,214,.38)', 1.6, 'center', 'b');
  }

  function drawSetup(a: number): void {
    const key = setupKey();
    if (key !== setup.key) {
      setup.key = key;
      if (setup.cv) get2d(setup.cv).clearRect(0, 0, SW + 40, SH + 40);
      else setup.cv = canvas(SW + 40, SH + 40);
      withCtx(get2d(setup.cv), paintSetup);
    }
    c.fillStyle = 'rgba(9,7,6,' + (0.64 * a).toFixed(3) + ')';
    c.fillRect(0, 0, W, H);
    c.globalAlpha = a;
    if (setup.cv) blit(setup.cv, 640 - (SW + 40) / 2, 360 - (SH + 40) / 2 + (1 - a) * 14);
    c.globalAlpha = 1;
  }

  // ---------------------------------------------------------------- Phones
  const padCard = (k: Card): PadCardTuple => [ranks[k.value], k.suit];
  // Hands are private: each send names the occupant the seat was bound to, so a phone that took over the slot gets nothing.
  const padSend = (p: Seat, m: unknown): boolean => (p.slot === null ? false : CouchKit.sendToPad(p.slot, m, { occupant: p.occ }));

  function bjSend(p: Seat): void {
    const s = bj.spots[p.i];
    const hole = bj.phase === 'dealer' || bj.phase === 'done';
    const isTurn = bj.phase === 'play' && bj.turn === p.i;
    const dv = bjTotal(hole ? dealerCards() : dealerCards().slice(0, 1));
    const nat = bj.natural && hole;
    padSend(p, {
      g: 'blackjack',
      seat: p.i,
      name: p.name,
      stack: p.stack,
      hand: bj.hand,
      phase: bj.phase,
      turn: isTurn,
      done: bj.phase === 'done',
      bet: p.bjBet,
      bets: BJ_BETS,
      net: s ? s.net : 0,
      dealer: {
        cards: bj.dealer.map((e, j) => (j === 1 && !hole ? null : padCard(e.card))),
        label: !bj.dealer.length
          ? ''
          : nat
            ? 'BLACKJACK'
            : dv.total > 21
              ? 'BUST'
              : (dv.soft && dv.total < 21 ? 'SOFT ' : '') + dv.total,
      },
      hands: s
        ? s.hands.map((h, k) => ({
            cards: h.cards.map(e => padCard(e.card)),
            label: bjLabel(h),
            bet: h.bet,
            result: h.result,
            active: isTurn && s.active === k,
          }))
        : [],
      can: isTurn ? bjOptions(p.i) || {} : {},
      status: setup.open
        ? 'Table paused while the host is in setup'
        : banner
          ? banner + (detail ? '. ' + detail : '')
          : isTurn
            ? 'Your turn'
            : bj.phase === 'deal'
              ? 'Dealing…'
              : bj.phase === 'dealer'
                ? 'Dealer plays'
                : !s
                  ? 'You join next hand'
                  : bj.turn >= 0
                    ? seats[bj.turn].name + ' to act'
                    : '',
    });
  }

  function rmSend(p: Seat): void {
    const inHand = !!rm.players && rm.players.includes(p.i) && !!rm.hands[p.i];
    const view = inHand ? rmView(p.i) : null;
    const isTurn = roundLive() && rm.turn === p.i;
    const opp = inHand ? seats[rmOther(p.i)] : null;
    const top = rm.discard[rm.discard.length - 1];
    const grp: number[] = [];
    if (view) {
      view.groups.forEach((g, gi) => {
        for (let j = 0; j < g.len; j++) grp[g.start + j] = g.kind === 'DEADWOOD' ? -1 : gi;
      });
    }
    let sug = -1;
    let ko: number[] = [];
    if (view && isTurn && rm.phase === 'discard') {
      ko = view.order.map(k => (k === rm.taken ? -1 : rmSolve(rm.hands[p.i].filter(x => x !== k)).deadwood));
      const b = rmBestDiscard(rm.hands[p.i], rm.taken);
      sug = b ? view.order.indexOf(b.card) : -1;
    }
    padSend(p, {
      g: 'rummy',
      seat: p.i,
      name: p.name,
      stack: p.stack,
      hand: rm.hand,
      phase: rm.phase,
      turn: isTurn,
      done: rm.phase === 'done',
      cards: view ? view.order.map((k, j) => [ranks[k.value], k.suit, grp[j], cardKey(k)]) : [],
      dead: view ? view.deadwood : 0,
      ko,
      sug,
      knock: RM.knock,
      taken: rm.taken ? cardKey(rm.taken) : '',
      top: top ? padCard(top) : null,
      stock: rm.stock.length,
      score: rm.score[p.i] || 0,
      target: RM.target,
      opp: opp ? { name: opp.name, n: rm.hands[opp.i].length, score: rm.score[opp.i] || 0 } : null,
      status: setup.open
        ? 'Table paused while the host is in setup'
        : banner
          ? banner + (detail ? '. ' + detail : '')
          : !inHand
            ? 'Watching this hand'
            : isTurn
              ? rm.phase === 'draw'
                ? 'Your turn: draw a card'
                : 'Tap a card to discard'
              : opp
                ? opp.name + ' is thinking'
                : '',
    });
  }

  function send(p: Seat): void {
    if (game === 'blackjack') return bjSend(p);
    if (game === 'rummy') return rmSend(p);
    const l = limits(p);
    padSend(p, {
      g: 'holdem',
      seat: p.i,
      name: p.name,
      stack: p.stack,
      pot: pot(),
      call: l.call,
      min: l.min,
      max: l.max,
      bet,
      canRaise: l.raise,
      turn: actor === p.i,
      done: street === 4,
      canShow: canShow(p),
      street: streets[street],
      hand,
      fold: p.fold,
      cards: p.cards.map(card => [ranks[card.value], card.suit]),
      best: describe(p.cards.concat(board)),
      status: setup.open
        ? 'Table paused while the host is in setup'
        : banner || (actor === p.i ? 'Your turn' : p.fold ? 'You folded' : actor < 0 ? 'Dealing…' : seats[actor].name + ' to act'),
    });
  }

  function sync(): void {
    seats.filter(mobile).forEach(send);
  }

  function release(p: Seat): void {
    p.slot = null;
    p.occ = 0;
    p.peeking = false;
    p.name = baseName(p.i);
    p.left = Date.now();
  }

  const cleanName = (n: unknown): string => (typeof n === 'string' ? n.replace(/[\u0000-\u001f<>]/g, '').trim().slice(0, 12) : '');

  function claim(slot: number, tok: string, occ: CouchPadOccupant): Seat | null {
    const order = HUMAN_ORDER.map(i => seats[i]);
    const p =
      (tok && seats.find(s => s.tok === tok)) ||
      order.find(s => !mobile(s) && !s.tok) ||
      order.find(s => !mobile(s) && !away(s));
    if (!p) return null;
    const q = seats.find(s => s.slot === slot);
    if (q && q !== p) release(q);
    if (!tok || p.tok !== tok) p.alias = '';
    const pr = hasFn('getPadProfile') ? CouchKit.getPadProfile(slot) : null;
    p.name = cleanName(pr && pr.name) || p.alias || 'Player ' + (p.i + 1);
    p.slot = slot;
    p.occ = occ;
    p.tok = tok || null;
    peek = false;
    if (banner === 'WAITING FOR PLAYERS') {
      if (game === 'blackjack') bjStart();
      else if (game === 'rummy') {
        if (rmPlayers().length === 2) rmStart();
      } else if (seats.filter(activeSeat).length >= 2) start();
    }
    return p;
  }

  function isBjAction(a: unknown): a is BjAction {
    return typeof a === 'string' && (BJ_ACTS as readonly string[]).includes(a);
  }

  function onPad(slot: number, rawMsg: unknown, _raw: string, occupant: CouchPadOccupant): void {
    if (!rawMsg || typeof rawMsg !== 'object' || !Number.isInteger(slot) || slot < 0 || slot > 3) return;
    const msg = rawMsg as PadIncomingMessage;
    if (msg.type === 'couchkit:profile') return;
    const tok = typeof msg.tok === 'string' ? msg.tok.slice(0, 64) : '';
    const occ = occupant > 0 ? occupant : 0;
    let p = seats.find(s => s.slot === slot) || null;
    let joined = false;
    // A seat answers only to the occupant it was bound to and, once it has a token, only to that token.
    if (p && p.occ !== occ) {
      release(p);
      p = null;
    }
    if (p && p.tok && p.tok !== tok) {
      if (!tok) return;
      release(p);
      p = null;
    }
    if (!p) {
      if (msg.a !== 'sync') return;
      p = claim(slot, tok, occ);
      joined = true;
      if (!p) return;
    }
    p.seen = Date.now();
    const name = cleanName(msg.n);
    if (name) {
      p.name = name;
      p.alias = name;
    }
    if (msg.a === 'sync') {
      if (joined) sync();
      else send(p);
      return;
    }
    if (msg.a === 'peek') {
      setPeeking(p, msg.on === true);
      return;
    }
    if (setup.open || (lobby && lobby.state && lobby.state.open)) return;
    if (game === 'blackjack') {
      if (msg.a === 'bet' && BJ_BETS.includes(Number(msg.amount))) {
        p.bjBet = Number(msg.amount);
        send(p);
      } else if (msg.a === 'next' && bj.phase === 'done') bjStart();
      else if (isBjAction(msg.a) && bjReady(p.i)) bjAct(p.i, msg.a);
      return;
    }
    if (game === 'rummy') {
      if (msg.a === 'next' && rm.phase === 'done') rmStart();
      else if (msg.a === 'draw') rmDraw(p.i, msg.src === 'discard' ? 'discard' : 'stock');
      else if ((msg.a === 'discard' || msg.a === 'knock') && typeof msg.k === 'string') {
        const card = (rm.hands[p.i] || []).find(k => cardKey(k) === msg.k);
        if (card) rmDiscard(p.i, card, msg.a === 'knock');
      }
      return;
    }
    if (msg.a === 'show') showCards(p);
    else if (msg.a === 'next' && street === 4) start();
    else if (actor === p.i) act(msg.a, Number(msg.amount));
  }

  CouchKit.onPadMessage(onPad);

  // The slot's phone dropped, or a different phone now holds it: the seat lets go and is reclaimed by token.
  function padGone(ev: { readonly slot: number }): void {
    const p = seats.find(s => s.slot === ev.slot);
    if (p) {
      release(p);
      sync();
    }
  }
  window.addEventListener('paddisconnect', padGone);
  window.addEventListener('padreplaced', padGone);
  if (hasFn('onPadProfile')) {
    CouchKit.onPadProfile((slot, prof) => {
      const p = seats.find(s => s.slot === slot);
      const name = cleanName(prof && prof.name);
      if (p && name) {
        p.name = name;
        p.alias = name;
        send(p);
      }
    });
  }
CouchKit.setPadHTML(`<!doctype html><html lang="en"><head><meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1,maximum-scale=1,user-scalable=no,viewport-fit=cover">
<meta name="theme-color" content="#14181d"><meta name="apple-mobile-web-app-capable" content="yes">
<title>Card Night</title><style>
*{box-sizing:border-box;-webkit-tap-highlight-color:transparent}
html,body{height:100%;margin:0;overscroll-behavior:none;touch-action:none;-webkit-user-select:none;user-select:none;-webkit-touch-callout:none;-webkit-text-size-adjust:100%}
body{position:fixed;inset:0;overflow:hidden;color:#efe6d4;background:#13171c radial-gradient(130% 70% at 50% 40%,#183428 0,#141c1d 52%,#101317 100%);font:600 16px/1.2 -apple-system,BlinkMacSystemFont,"SF Pro Text","Avenir Next",Roboto,system-ui,sans-serif}
button{font:inherit;cursor:pointer}
#app{position:relative;height:100%;max-width:480px;margin:0 auto;display:flex;flex-direction:column;padding:max(14px,env(safe-area-inset-top)) 16px 0}
.top{display:flex;gap:12px}
.pill{flex:1 1 0;min-width:0;height:48px;border-radius:24px;display:flex;align-items:center;justify-content:center;padding:0 16px;white-space:nowrap;font-size:19px}
#me{border:0;color:#f3e9d6;background:linear-gradient(#372b25,#1c1512);box-shadow:inset 0 0 0 1.5px #8e7347,inset 0 2px 0 rgba(255,236,200,.13),0 4px 10px rgba(0,0,0,.45)}
#nm{overflow:hidden;text-overflow:ellipsis}#me i{flex:none;width:1.5px;height:20px;margin:0 .5em;border-radius:1px;background:rgba(214,177,106,.5)}
#me{padding:0 12px 0 9px;font-size:17px}
.av{flex:none;width:32px;height:32px;margin-right:9px;border-radius:50%;display:flex;align-items:center;justify-content:center;font-size:18px;font-weight:700;line-height:1;color:var(--ac,#d6b16a);background:radial-gradient(circle at 35% 30%,#3d3029,#120d0b) center/cover no-repeat;box-shadow:0 0 0 1.5px var(--ac,#d6b16a),0 2px 6px rgba(0,0,0,.5)}
.av.ph{background-size:cover;background-position:center}
.sheet{position:absolute;left:12px;right:12px;top:calc(max(14px,env(safe-area-inset-top)) + 60px);z-index:5;padding:18px 16px 16px;border-radius:24px;background:linear-gradient(rgba(62,50,42,.96),rgba(23,18,15,.97));-webkit-backdrop-filter:blur(16px);backdrop-filter:blur(16px);box-shadow:inset 0 0 0 1.5px #a5844c,inset 0 0 0 6px rgba(0,0,0,.12),0 20px 44px rgba(0,0,0,.65);animation:sh .2s cubic-bezier(.3,.7,.2,1)}
.sheet[hidden]{display:none}
@keyframes sh{from{opacity:0;transform:translateY(-10px) scale(.98)}}
.sheet h2{margin:0 0 14px;font-size:12px;font-weight:700;letter-spacing:.26em;color:#d6b16a;text-align:center}
.prow{display:flex;gap:14px;align-items:center}
#bigav{width:64px;height:64px;margin:0;font-size:34px}
#pname{flex:1;min-width:0;height:50px;border:0;border-radius:16px;padding:0 16px;font:600 18px -apple-system,system-ui,sans-serif;color:#f3e9d6;background:#120e0c;box-shadow:inset 0 0 0 1.5px rgba(214,177,106,.42),inset 0 2px 6px rgba(0,0,0,.6);outline:none;-webkit-user-select:text;user-select:text}
#pname:focus{box-shadow:inset 0 0 0 1.5px #e3c47c,inset 0 2px 6px rgba(0,0,0,.6),0 0 14px rgba(236,196,112,.25)}
#pname::placeholder{color:rgba(239,230,212,.35)}
.emo{display:grid;grid-template-columns:repeat(5,1fr);gap:8px;margin:14px 0 12px}
.emo button{height:46px;border:0;border-radius:14px;font-size:24px;background:linear-gradient(#2e2521,#18120f);box-shadow:inset 0 0 0 1px rgba(214,177,106,.28)}
.emo button.on{background:linear-gradient(#4b3a2c,#241a14);box-shadow:inset 0 0 0 2px #e3c47c,0 0 14px rgba(236,196,112,.35)}
.sw{display:flex;gap:12px;justify-content:center;margin:0 0 16px}
.sw button{width:28px;height:28px;border:0;border-radius:50%;background:var(--c);box-shadow:inset 0 0 0 2px rgba(0,0,0,.3)}
.sw button.on{box-shadow:0 0 0 2px #1a1411,0 0 0 3.5px var(--c)}
.pacts{display:grid;grid-template-columns:1fr 1fr;gap:10px}
.pacts button{height:50px;border:0;border-radius:25px;font-size:15px;font-weight:700;letter-spacing:.08em;color:#ece5d6;background:linear-gradient(#2e333b,#1b1f25);box-shadow:inset 0 0 0 1.5px #8f7549,0 3px 8px rgba(0,0,0,.4)}
.pacts #pdone{color:#2a1c0a;background:linear-gradient(#f7e5ab,#d9b367 50%,#ad823b);box-shadow:inset 0 2px 0 rgba(255,255,255,.5),0 3px 8px rgba(0,0,0,.4)}
#pclear{display:block;margin:12px auto 0;border:0;background:none;color:rgba(233,212,162,.62);font-size:13px;letter-spacing:.06em}
#pclear[hidden]{display:none}
#turn{flex:none;min-width:140px;padding:0 12px;color:#8f8b82;font-size:15px;letter-spacing:.09em;background:linear-gradient(#272b31,#1a1d22);box-shadow:inset 0 0 0 1px rgba(214,184,120,.3)}
#turn.on{color:#2a1c0a;font-size:19px;letter-spacing:.04em;background:linear-gradient(#f8e6ab,#ddb768 48%,#b78a43);box-shadow:inset 0 0 0 1.5px #7a5a28,inset 0 2px 0 rgba(255,255,255,.55),0 0 22px rgba(236,196,112,.5);animation:glow 1.6s ease-in-out infinite}
@media (max-width:359px){#turn{min-width:0}}
@keyframes glow{50%{box-shadow:inset 0 0 0 1.5px #7a5a28,inset 0 2px 0 rgba(255,255,255,.55),0 0 36px rgba(236,196,112,.85)}}
#potbar{margin-top:12px;height:42px;border-radius:21px;display:flex;align-items:center;justify-content:center;font-size:17px;letter-spacing:.04em;color:#dfe3d6;background:linear-gradient(rgba(98,134,130,.4),rgba(34,54,56,.58));box-shadow:inset 0 0 0 1.5px rgba(206,176,112,.58),inset 0 2px 0 rgba(255,255,255,.13),0 4px 12px rgba(0,0,0,.35)}
.tray{position:relative;flex:1 1 auto;min-height:220px;margin:16px 0 28px;border-radius:24px;background:linear-gradient(150deg,#ecd492,#86683a 22%,#dcbe78 48%,#77592b 74%,#e4c886);box-shadow:0 14px 30px rgba(0,0,0,.55),inset 0 1px 0 rgba(255,255,255,.4)}
.leather{position:absolute;inset:5px;border-radius:20px;background:radial-gradient(120% 90% at 30% 8%,#4b3327,#2b1c15 58%,#1b120d);box-shadow:inset 0 2px 1px rgba(255,220,180,.13),inset 0 -3px 8px rgba(0,0,0,.6)}
.leather:before{content:"";position:absolute;inset:7px;border-radius:15px;border:1.5px dashed rgba(224,194,142,.4)}
.felt{position:absolute;inset:16px;border-radius:12px;overflow:hidden;background:radial-gradient(90% 78% at 50% 40%,#236240,#153f2c 62%,#0c2a1e);box-shadow:inset 0 12px 28px rgba(0,0,0,.65),inset 0 0 0 1.5px rgba(0,0,0,.6)}
.felt:after{content:"";position:absolute;inset:0;opacity:.3;background-image:url("data:image/svg+xml;utf8,<svg xmlns='http://www.w3.org/2000/svg' width='140' height='140'><filter id='n'><feTurbulence type='fractalNoise' baseFrequency='.95' numOctaves='2' stitchTiles='stitch'/><feColorMatrix values='0 0 0 0 1 0 0 0 0 1 0 0 0 0 1 0 0 0 .55 0'/></filter><rect width='140' height='140' filter='url(%23n)'/></svg>"),repeating-linear-gradient(60deg,rgba(0,0,0,.18) 0 1px,transparent 1px 3px)}
.cards{position:absolute;inset:0;perspective:1000px;z-index:1}
.card{position:absolute;left:50%;top:50%;width:calc(var(--ch,220px)*.714);height:var(--ch,220px);transition:transform .25s cubic-bezier(.3,.7,.2,1)}
.c0{transform:translate(-88%,-51%) rotate(-7deg)}.c1{transform:translate(-12%,-48%) rotate(6deg)}
.held .c0{transform:translate(-90%,-53%) rotate(-8deg)}.held .c1{transform:translate(-10%,-50%) rotate(7deg)}
.flip{position:absolute;inset:0;transform-style:preserve-3d;-webkit-transform-style:preserve-3d;transition:transform .2s cubic-bezier(.3,.7,.2,1)}
.held .flip{transform:rotateY(180deg)}
.back,.face{position:absolute;inset:0;border-radius:calc(var(--ch,220px)*.055);backface-visibility:hidden;-webkit-backface-visibility:hidden;box-shadow:0 12px 24px rgba(0,0,0,.5),0 2px 4px rgba(0,0,0,.35)}
.back{background:linear-gradient(#f6efdf,#e4dac4)}
.back i{position:absolute;inset:calc(var(--ch,220px)*.032);border-radius:calc(var(--ch,220px)*.035);overflow:hidden;background:repeating-linear-gradient(45deg,rgba(214,180,108,.27) 0 1px,transparent 1px 5px),repeating-linear-gradient(-45deg,rgba(214,180,108,.27) 0 1px,transparent 1px 5px),linear-gradient(#24375f,#162447);box-shadow:inset 0 0 0 2px #c9a55c,inset 0 0 0 5px #1b294e,inset 0 0 0 6px rgba(201,165,92,.65)}
.back i:after{content:"";position:absolute;left:50%;top:50%;width:26%;height:19%;transform:translate(-50%,-50%) rotate(45deg) skew(12deg,12deg);border:2px solid #cfad66;background:linear-gradient(135deg,#30508f,#1c3364);box-shadow:0 0 0 4px rgba(24,40,80,.9),0 0 0 5.5px rgba(212,178,106,.55)}
.face{transform:rotateY(180deg);background:linear-gradient(#fffdf7,#f0e8d7);overflow:hidden}
.ix{position:absolute;left:7%;top:5%;width:24%;display:flex;flex-direction:column;align-items:center}
.ix b{font:700 calc(var(--ch,220px)*.17)/1 -apple-system,"SF Pro Display","Avenir Next",Roboto,system-ui,sans-serif;letter-spacing:-.05em}
.ix svg{width:62%;margin-top:6%}.ix.r{left:auto;top:auto;right:7%;bottom:5%;transform:rotate(180deg)}
.pip{position:absolute;left:50%;top:53%;width:40%;transform:translate(-50%,-50%)}
svg{display:block;fill:currentColor}.red{color:#b3182a}.blk{color:#17140f}
.cap{position:absolute;left:50%;bottom:-18px;transform:translateX(-50%);z-index:2;height:36px;padding:0 20px;border-radius:18px;display:flex;align-items:center;white-space:nowrap;font-size:14px;letter-spacing:.08em;color:#e9d4a2;background:linear-gradient(#2e2521,#18120f);box-shadow:inset 0 0 0 1.5px #a5844c,0 6px 14px rgba(0,0,0,.5)}
#status{text-align:center;font-size:14px;font-weight:500;color:#a7b2ac;min-height:18px;margin:-8px 0 12px;white-space:nowrap;overflow:hidden;text-overflow:ellipsis}
.deck{margin:0 -16px;padding:18px 16px max(18px,env(safe-area-inset-bottom));border-radius:28px 28px 0 0;background:linear-gradient(#282d35,#1a1e24 40%,#15181d);box-shadow:inset 0 1.5px 0 rgba(234,206,140,.62),0 -12px 30px rgba(0,0,0,.45)}
.pills{display:grid;grid-template-columns:repeat(4,1fr);gap:10px}
.pills button{height:50px;border:0;border-radius:25px;font-size:17px;color:#ece5d6;background:linear-gradient(#2e333b,#1b1f25);box-shadow:inset 0 0 0 1.5px #8f7549,inset 0 2px 0 rgba(255,255,255,.07),0 3px 8px rgba(0,0,0,.4)}
.slide{display:flex;align-items:center;gap:12px;margin:14px 0}
.track{position:relative;flex:1;height:52px;border-radius:26px;background:linear-gradient(#111317,#1c1f24);box-shadow:inset 0 2px 6px rgba(0,0,0,.75),inset 0 0 0 1px rgba(255,255,255,.05)}
.rail{position:absolute;left:24px;right:24px;top:50%;height:8px;margin-top:-4px;border-radius:4px;background:#0b0c0f;box-shadow:inset 0 1px 2px rgba(0,0,0,.85)}
.fill{position:absolute;left:0;top:0;bottom:0;width:var(--p,0%);border-radius:4px;background:linear-gradient(90deg,#86672f,#e6cd8a 65%,#f7e8b8)}
.knob{position:absolute;top:50%;left:var(--p,0%);width:46px;height:46px;margin:-23px 0 0 -23px;border-radius:50%;background:repeating-conic-gradient(#f2d996 0 5deg,#987436 5deg 10deg);box-shadow:0 0 0 1px #5a431c,0 5px 12px rgba(0,0,0,.6)}
.knob:after{content:"";position:absolute;inset:8px;border-radius:50%;background:radial-gradient(circle at 38% 32%,#fff3cc,#d8b468 52%,#94702f);box-shadow:inset 0 1px 1px rgba(255,255,255,.6),0 1px 3px rgba(0,0,0,.45)}
#amt{min-width:98px;height:44px;border-radius:22px;display:flex;align-items:center;justify-content:center;padding:0 14px;color:#2a1c0a;font-size:20px;background:linear-gradient(#f6e3a8,#d8b266 50%,#b2873f);box-shadow:inset 0 0 0 1.5px #7a5a28,inset 0 2px 0 rgba(255,255,255,.5),0 3px 10px rgba(0,0,0,.4)}
.acts{display:grid;grid-template-columns:repeat(3,1fr);gap:12px}
.acts button,#next{height:76px;border:0;border-radius:28px;font-size:21px;font-weight:800;line-height:1.08;letter-spacing:.03em;color:#fff;transition:transform .08s,filter .08s}
.acts small{display:block;font-size:21px;font-weight:800;letter-spacing:0}
#fold{background:linear-gradient(#c4323e,#8d1722 60%,#741019);box-shadow:inset 0 2px 0 rgba(255,255,255,.22),inset 0 -3px 0 rgba(0,0,0,.25),0 6px 14px rgba(0,0,0,.45)}
#call{background:linear-gradient(#6a88b2,#49658d 60%,#3b5477);box-shadow:inset 0 2px 0 rgba(255,255,255,.22),inset 0 -3px 0 rgba(0,0,0,.22),0 6px 14px rgba(0,0,0,.45)}
#raise,#next{color:#2a1c0a;background:linear-gradient(#f7e5ab,#d9b367 50%,#ad823b);box-shadow:inset 0 2px 0 rgba(255,255,255,.5),inset 0 -3px 0 rgba(0,0,0,.18),0 6px 14px rgba(0,0,0,.45)}
#next{flex:1.5 1 0;min-width:0;font-size:20px;letter-spacing:.08em}
.endrow{display:none;gap:12px}.done .acts{display:none}.done .endrow{display:flex}
#show{display:none;flex:1 1 0;min-width:0;height:76px;border:0;border-radius:28px;font-size:18px;font-weight:800;letter-spacing:.08em;color:#f2d690;background:linear-gradient(#3a2d25,#1d1612);box-shadow:inset 0 0 0 1.5px #c9a35a,inset 0 2px 0 rgba(255,236,200,.14),0 0 18px rgba(236,196,112,.28),0 6px 14px rgba(0,0,0,.45);transition:transform .08s,filter .08s}
.canshow #show{display:block}
button:active:not(:disabled){transform:translateY(2px) scale(.98);filter:brightness(1.08)}
button:disabled,.track.dis{opacity:.36;filter:saturate(.55)}
.gv{display:none;flex:1 1 auto;flex-direction:column;min-height:0}
.g-blackjack #bjv,.g-rummy #rmv{display:flex}
.g-blackjack .hv,.g-rummy .hv{display:none!important}
.mc{position:relative;flex:none;width:calc(var(--ch)*.714);height:var(--ch);border-radius:calc(var(--ch)*.07);background:linear-gradient(#fffdf7,#f0e8d7);box-shadow:0 6px 14px rgba(0,0,0,.45),0 1px 2px rgba(0,0,0,.3);overflow:hidden}
.mc.bk{background:linear-gradient(#f6efdf,#e4dac4)}
.mc.bk i{position:absolute;inset:7%;border-radius:6%;background:repeating-linear-gradient(45deg,rgba(214,180,108,.27) 0 1px,transparent 1px 5px),repeating-linear-gradient(-45deg,rgba(214,180,108,.27) 0 1px,transparent 1px 5px),linear-gradient(#24375f,#162447);box-shadow:inset 0 0 0 2px #c9a55c}
.gfelt{position:relative;margin:14px 0 0;padding:14px 14px 16px;border-radius:22px;background:radial-gradient(90% 80% at 50% 30%,#236240,#153f2c 62%,#0c2a1e);box-shadow:inset 0 0 0 4px #5a3b22,inset 0 0 0 6px #b08540,inset 0 12px 26px rgba(0,0,0,.55),0 10px 24px rgba(0,0,0,.45)}
.lbl{display:flex;justify-content:space-between;align-items:center;margin:2px 4px 8px;font-size:12px;font-weight:700;letter-spacing:.2em;color:rgba(242,214,144,.82)}
.lbl b{font-size:15px;letter-spacing:.06em;color:#f3e9d6}
.crow{display:flex;justify-content:center;min-height:var(--ch);--ch:92px;margin-bottom:12px}
.crow .mc+.mc{margin-left:calc(var(--ch)*-.36)}
.hands{display:flex;gap:12px;justify-content:center;--ch:104px}
.hand{display:flex;flex-direction:column;align-items:center;padding:6px 8px 8px;border-radius:16px}
.hand.on{box-shadow:inset 0 0 0 2px #e3c47c,0 0 18px rgba(236,196,112,.35)}
.hand .row{display:flex}.hand .row .mc+.mc{margin-left:calc(var(--ch)*-.42)}
.ht{margin-top:8px;padding:4px 12px;border-radius:12px;font-size:13px;font-weight:700;letter-spacing:.08em;color:#f3e9d6;background:rgba(14,11,9,.72);box-shadow:inset 0 0 0 1px rgba(214,177,106,.45)}
.empty{padding:30px 0;color:rgba(239,230,212,.6);font-size:15px}
.st{text-align:center;font-size:14px;font-weight:500;color:#a7b2ac;min-height:18px;margin:12px 0;white-space:nowrap;overflow:hidden;text-overflow:ellipsis}
.acts4{display:grid;grid-template-columns:repeat(4,1fr);gap:10px}
.acts2{display:grid;grid-template-columns:1fr 1fr;gap:12px}
.acts4 button,.acts2 button,.nextb{height:72px;border:0;border-radius:26px;font-size:17px;font-weight:800;letter-spacing:.05em;color:#fff;background:linear-gradient(#6a88b2,#49658d 60%,#3b5477);box-shadow:inset 0 2px 0 rgba(255,255,255,.22),inset 0 -3px 0 rgba(0,0,0,.22),0 6px 14px rgba(0,0,0,.45);transition:transform .08s,filter .08s}
.acts4 .gold,.acts2 .gold,.nextb{color:#2a1c0a;background:linear-gradient(#f7e5ab,#d9b367 50%,#ad823b)}
.acts4 .red{background:linear-gradient(#c4323e,#8d1722 60%,#741019)}
.acts4 .grn,.acts2 .grn{background:linear-gradient(#2f8a62,#1d5e42 60%,#164a34)}
.nextb{display:none;width:100%;margin-top:12px}
.betrow{display:none;grid-template-columns:repeat(5,1fr);gap:8px}
.betrow button{height:52px;border:0;border-radius:26px;font-size:15px;font-weight:800;color:#ece5d6;background:radial-gradient(circle at 50% 40%,#3a2d25,#1d1612);box-shadow:inset 0 0 0 2px rgba(214,177,106,.45),0 3px 8px rgba(0,0,0,.4)}
.betrow button.on{color:#2a1c0a;background:linear-gradient(#f7e5ab,#d9b367 50%,#ad823b);box-shadow:inset 0 0 0 2px #7a5a28,0 0 14px rgba(236,196,112,.45)}
#bjv.done .acts4{display:none}#bjv.done .betrow{display:grid}#bjv.done .nextb{display:block}
.rtop{display:flex;align-items:center;justify-content:space-between;gap:12px;margin:14px 2px 0}
.opp{min-width:0;flex:1;padding:10px 14px;border-radius:16px;background:rgba(14,11,9,.6);box-shadow:inset 0 0 0 1px rgba(214,177,106,.35);font-size:14px;color:#efe6d4;white-space:nowrap;overflow:hidden;text-overflow:ellipsis}
.opp b{display:block;font-size:12px;letter-spacing:.14em;color:rgba(242,214,144,.82);margin-top:3px}
.piles{display:flex;gap:10px;align-items:center;--ch:70px}
.stk{display:flex;flex-direction:column;align-items:center;font-size:11px;font-weight:700;letter-spacing:.12em;color:rgba(242,214,144,.82)}
.stk .mc{margin-bottom:4px}
.dwb{align-self:center;margin:12px 0 6px;padding:6px 16px;border-radius:14px;font-size:14px;font-weight:800;letter-spacing:.12em;color:#f3e9d6;background:rgba(14,11,9,.72);box-shadow:inset 0 0 0 1.5px rgba(214,177,106,.5)}
.dwb.ok{color:#2a1c0a;background:linear-gradient(#f7e5ab,#d9b367 50%,#ad823b)}
.rack{position:relative;height:150px;margin:8px 0 0;--ch:108px}
.rack .mc{position:absolute;top:26px;transition:transform .16s cubic-bezier(.3,.7,.2,1)}
.rack .mc.m{box-shadow:0 6px 14px rgba(0,0,0,.45),inset 0 -5px 0 #c9a35a}
.rack .mc.m2{box-shadow:0 6px 14px rgba(0,0,0,.45),inset 0 -5px 0 #8bd9b5}
.rack .mc.sel{transform:translateY(-24px);box-shadow:0 0 0 3px #f2d690,0 14px 24px rgba(0,0,0,.55)}
#rmv.done .acts2{display:none}#rmv.done .nextb{display:block}
@media (max-height:700px){.pill{height:42px;font-size:17px}#turn.on{font-size:17px}#potbar{height:36px;margin-top:10px;font-size:15px}.tray{margin:12px 0 26px}.pills button{height:42px;font-size:15px}.slide{margin:10px 0}.track{height:46px}.acts button,#next,#show{height:62px;font-size:18px}#show{font-size:16px}.acts small{font-size:18px}.deck{padding-top:14px}}
</style></head><body>
<main id="app">
<div class="top"><button id="me" class="pill" aria-label="Player profile" aria-expanded="false"><span id="av" class="av"></span><span id="nm">Connecting</span><i></i><span id="stk">$0</span></button><div id="turn" class="pill">WAITING</div></div>
<section id="sheet" class="sheet" hidden aria-label="Player profile">
<h2>PLAYER PROFILE</h2>
<div class="prow"><span id="bigav" class="av"></span><input id="pname" maxlength="12" placeholder="Your name" autocomplete="nickname" enterkeyhint="done" spellcheck="false"></div>
<div id="emo" class="emo"></div><div id="sw" class="sw"></div>
<div class="pacts"><button id="pphoto">PHOTO / SELFIE</button><button id="pdone">DONE</button></div>
<button id="pclear" hidden>Remove photo</button>
<input id="pfile" type="file" accept="image/*" capture="user" hidden>
</section>
<div id="potbar" class="hv">POT $0  TO CALL $0</div>
<section id="tray" class="tray hv" aria-label="Hold to peek at your cards"><div class="leather"></div><div id="felt" class="felt"></div>
<div class="cards" style="inset:21px"><div class="card c0"><div class="flip"><div class="back"><i></i></div><div class="face" id="f0"></div></div></div><div class="card c1"><div class="flip"><div class="back"><i></i></div><div class="face" id="f1"></div></div></div></div>
<div id="cap" class="cap">HOLD TO PEEK</div></section>
<div id="status" class="hv" role="status">Connecting…</div>
<section class="deck hv">
<div id="pills" class="pills"><button disabled>MIN</button><button disabled>1/2 POT</button><button disabled>POT</button><button disabled>ALL-IN</button></div>
<div class="slide"><div id="track" class="track dis" role="slider" aria-label="Raise amount" tabindex="0"><div id="rail" class="rail"><div class="fill"></div><div class="knob"></div></div></div><div id="amt">$0</div></div>
<div class="acts"><button id="fold" disabled>FOLD</button><button id="call" disabled>CHECK</button><button id="raise" disabled>RAISE<small>$0</small></button></div>
<div class="endrow"><button id="show">SHOW CARDS</button><button id="next">DEAL NEXT HAND</button></div>
</section>
<section id="bjv" class="gv" aria-label="Blackjack">
<div class="gfelt"><div class="lbl">DEALER<b id="bjdl"></b></div><div id="bjd" class="crow"></div>
<div class="lbl">YOUR HAND<b id="bjbet"></b></div><div id="bjh" class="hands"></div></div>
<div id="bjst" class="st" role="status">Connecting…</div>
<section class="deck"><div class="acts4"><button id="bjhit" class="grn" disabled>HIT</button><button id="bjstand" class="red" disabled>STAND</button><button id="bjdouble" class="gold" disabled>DOUBLE</button><button id="bjsplit" class="gold" disabled>SPLIT</button></div>
<div id="bjbets" class="betrow"></div><button id="bjnext" class="nextb">DEAL NEXT HAND</button></section>
</section>
<section id="rmv" class="gv" aria-label="Gin Rummy">
<div class="rtop"><div class="opp"><span id="rmopp">Opponent</span><b id="rmos">MATCH 0</b></div>
<div class="piles"><div class="stk"><div class="mc bk"><i></i></div><span id="rmstock">STOCK 0</span></div><div class="stk" id="rmtop"></div></div></div>
<div id="rmdw" class="dwb">DEADWOOD 0</div>
<div id="rmrack" class="rack"></div>
<div id="rmst" class="st" role="status">Connecting…</div>
<section class="deck"><div class="acts2" id="rmdraw"><button id="rmstk" class="grn" disabled>DRAW STOCK</button><button id="rmdis" class="gold" disabled>TAKE DISCARD</button></div>
<div class="acts2" id="rmplay" style="display:none"><button id="rmthrow" class="grn" disabled>DISCARD</button><button id="rmknock" class="gold" disabled>KNOCK</button></div>
<button id="rmnext" class="nextb">DEAL NEXT HAND</button></section>
</section></main>
<script>
var P=['<path d="M12 1.6C9.2 5.6 3 9.3 3 14a4.6 4.6 0 0 0 7.7 3.4c-.3 1.9-1 3.4-2.4 4.9h7.4c-1.4-1.5-2.1-3-2.4-4.9A4.6 4.6 0 0 0 21 14c0-4.7-6.2-8.4-9-12.4z"/>',
'<path d="M12 1.2Q15.6 7 20.8 12 15.6 17 12 22.8 8.4 17 3.2 12 8.4 7 12 1.2z"/>',
'<path d="M12 21.8C6.9 17.5 2.4 13.8 2.4 8.9 2.4 5.8 4.7 3.4 7.6 3.4c1.9 0 3.5 1 4.4 2.7.9-1.7 2.5-2.7 4.4-2.7 2.9 0 5.2 2.4 5.2 5.5 0 4.9-4.5 8.6-9.6 12.9z"/>',
'<path d="M12 1.8a4.7 4.7 0 0 0-4.3 6.6A4.7 4.7 0 1 0 10.7 17c-.3 2-1 3.5-2.4 5h7.4c-1.4-1.5-2.1-3-2.4-5a4.7 4.7 0 1 0 3-8.6A4.7 4.7 0 0 0 12 1.8z"/>'];
function svg(s){return '<svg viewBox="0 0 24 24" aria-hidden="true">'+P[s]+'</svg>'}
function $(id){return document.getElementById(id)}
function cash(n){return '$'+Number(n||0).toLocaleString('en-US')}
function load(k){try{return localStorage.getItem(k)}catch(e){return null}}
function store(k,v){try{if(v)localStorage.setItem(k,v);else localStorage.removeItem(k)}catch(e){}}
function rid(){var a=new Uint8Array(12),i;try{crypto.getRandomValues(a)}catch(e){for(i=0;i<12;i++)a[i]=Math.random()*256}
 return Array.prototype.map.call(a,function(b){return (b+256).toString(16).slice(1)}).join('')}
var tok=load('couchpoker_tok')||rid();store('couchpoker_tok',tok);
var PKEY='couchkit_profile_v1',EMO=['🦊','🦁','👑','🎩','💎','🃏','🔥','🌙','🐻','🦉'],
 COLS=['#d6b16a','#9fbfae','#c89a92','#9fb2d2','#e0a35f','#b3a5cf'];
function readProf(){try{var o=JSON.parse(load(PKEY)||'{}');return o&&typeof o==='object'?o:{}}catch(e){return {}}}
var prof=(function(o){return {name:String(o.name||load('couchpoker_name')||'').slice(0,12),
 emoji:typeof o.emoji==='string'?o.emoji:'',color:COLS.indexOf(o.color)>=0?o.color:'',
 photo:typeof o.photo==='string'&&o.photo.indexOf('data:image/')===0?o.photo:''}})(readProf());
var nick=prof.name,ws=null,state=null,held=false,value=0,dragging=false,wasTurn=false,faces='';
var tray=$('tray'),track=$('track'),pills=[].slice.call($('pills').children);
function buzz(p){try{if(navigator.vibrate)navigator.vibrate(p)}catch(e){}}
function send(a,amount,x){if(!ws||ws.readyState!==1)return;var m={t:'m',a:a,amount:amount,tok:tok,n:nick},k;if(x)for(k in x)m[k]=x[k];ws.send(JSON.stringify(m))}
function fit(){var f=$('felt').getBoundingClientRect(),h=Math.min(f.height*.82,f.width*.52/.714);
 document.documentElement.style.setProperty('--ch',Math.max(110,Math.round(h))+'px')}
function face(c){var r=c[0],s=c[1],k=(s===1||s===2)?'red':'blk';
 return '<div class="ix '+k+'"><b>'+r+'</b>'+svg(s)+'</div><div class="pip '+k+'">'+svg(s)+'</div><div class="ix r '+k+'"><b>'+r+'</b>'+svg(s)+'</div>'}
function caption(){$('cap').textContent=held?String(state.best||'').toUpperCase():(state&&state.fold?'FOLDED\u2003HOLD TO PEEK':'HOLD TO PEEK')}
function reveal(on){var was=held;held=!!(on&&state&&state.cards&&state.cards.length===2);tray.classList.toggle('held',held);caption();
 if(held!==was&&ws&&ws.readyState===1)ws.send(JSON.stringify({t:'m',a:'peek',on:held,tok:tok,n:nick}))}
tray.addEventListener('pointerdown',function(e){e.preventDefault();try{tray.setPointerCapture(e.pointerId)}catch(_){}reveal(true);if(held)buzz(8)});
['pointerup','pointercancel','lostpointercapture'].forEach(function(t){tray.addEventListener(t,function(){reveal(false)})});
addEventListener('blur',function(){reveal(false)});
addEventListener('resize',fit);
document.addEventListener('contextmenu',function(e){e.preventDefault()});
document.addEventListener('visibilitychange',function(){if(document.hidden)reveal(false);else if(!ws||ws.readyState>1)connect()});
function labels(){var s=state;if(!s)return;
 $('call').innerHTML=s.call?((s.call>=s.stack?'ALL-IN':'CALL')+'<small>'+cash(s.call)+'</small>'):'CHECK';
 $('raise').innerHTML=(value>=s.max?'ALL-IN':(s.bet?'RAISE':'BET'))+'<small>'+cash(value)+'</small>'}
function setValue(v){var s=state;if(!s)return;var lo=s.min,hi=Math.max(s.min,s.max);
 value=Math.round(Math.min(hi,Math.max(lo,v)));var p=hi>lo?(value-lo)/(hi-lo)*100:100;
 track.style.setProperty('--p',p+'%');track.setAttribute('aria-valuenow',value);$('amt').textContent=cash(value);labels()}
function fromX(x){var r=$('rail').getBoundingClientRect(),t=Math.min(1,Math.max(0,(x-r.left)/r.width)),s=state;
 setValue(t>.985?s.max:s.min+Math.round((s.max-s.min)*t/10)*10)}
track.addEventListener('pointerdown',function(e){if(track.classList.contains('dis')||!state)return;e.preventDefault();
 try{track.setPointerCapture(e.pointerId)}catch(_){}dragging=true;fromX(e.clientX)});
track.addEventListener('pointermove',function(e){if(dragging)fromX(e.clientX)});
['pointerup','pointercancel'].forEach(function(t){track.addEventListener(t,function(){dragging=false})});
track.addEventListener('keydown',function(e){if(!state||track.classList.contains('dis'))return;
 if(e.key==='ArrowRight'||e.key==='ArrowUp')setValue(value+10);if(e.key==='ArrowLeft'||e.key==='ArrowDown')setValue(value-10)});
pills.forEach(function(b,i){b.onclick=function(){var s=state;if(!s)return;buzz(6);
 setValue([s.min,s.bet+Math.round((s.pot+s.call)/2),s.bet+s.pot+s.call,s.max][i])}});
$('fold').onclick=function(){buzz(12);send('fold')};
$('call').onclick=function(){buzz(12);send('call')};
$('raise').onclick=function(){buzz([10,30,10]);send('raise',value)};
$('next').onclick=function(){buzz(10);send('next')};
$('show').onclick=function(){buzz([8,30,8]);send('show')};
['hit','stand','double','split'].forEach(function(a){$('bj'+a).onclick=function(){buzz(12);send(a)}});
$('bjbets').addEventListener('click',function(e){var b=e.target&&e.target.getAttribute('data-b');if(b){buzz(6);send('bet',Number(b))}});
$('bjnext').onclick=function(){buzz(10);send('next')};
$('rmnext').onclick=function(){buzz(10);send('next')};
$('rmstk').onclick=function(){buzz(12);send('draw',0,{src:'stock'})};
$('rmdis').onclick=function(){buzz(12);send('draw',0,{src:'discard'})};
$('rmrack').addEventListener('pointerdown',function(e){var el=e.target&&e.target.closest?e.target.closest('.mc'):null;if(!el||!state||state.g!=='rummy')return;
 rsel=Number(el.getAttribute('data-i'));buzz(6);rmRack()});
function rmCard(){return state&&state.g==='rummy'&&rsel>=0&&state.cards[rsel]?state.cards[rsel][3]:''}
$('rmthrow').onclick=function(){var k=rmCard();if(k){buzz(12);send('discard',0,{k:k})}};
$('rmknock').onclick=function(){var k=rmCard();if(k){buzz([10,30,10]);send('knock',0,{k:k})}};
addEventListener('resize',rmRack);
function sendProfile(){if(ws&&ws.readyState===1)ws.send(JSON.stringify({t:'m',type:'couchkit:profile',
 name:nick,emoji:prof.emoji,photo:prof.photo||null,color:prof.color,tok:tok}))}
function saveProf(){var o=readProf();o.name=nick;o.emoji=prof.emoji;o.photo=prof.photo;o.color=prof.color;
 try{localStorage.setItem(PKEY,JSON.stringify(o))}catch(e){}store('couchpoker_name',nick)}
function paintAv(el){var ac=prof.color||'#d6b16a';el.style.setProperty('--ac',ac);el.classList.toggle('ph',!!prof.photo);
 el.style.backgroundImage=prof.photo?'url('+prof.photo+')':'';
 el.textContent=prof.photo?'':(prof.emoji||(nick||(state&&state.name)||'?').charAt(0).toUpperCase())}
function paintProf(){paintAv($('av'));paintAv($('bigav'));$('pclear').hidden=!prof.photo;
 [].forEach.call($('emo').children,function(b){b.classList.toggle('on',!prof.photo&&b.textContent===prof.emoji)});
 [].forEach.call($('sw').children,function(b){b.classList.toggle('on',b.dataset.c===(prof.color||COLS[0]))})}
var profT=0;function commit(now){saveProf();paintProf();clearTimeout(profT);
 profT=setTimeout(function(){sendProfile();send('sync')},now?0:350)}
EMO.forEach(function(e){var b=document.createElement('button');b.textContent=e;b.onclick=function(){buzz(6);
 prof.emoji=prof.emoji===e&&!prof.photo?'':e;prof.photo='';commit(true)};$('emo').appendChild(b)});
COLS.forEach(function(col){var b=document.createElement('button');b.dataset.c=col;b.style.setProperty('--c',col);
 b.setAttribute('aria-label','Accent color');b.onclick=function(){buzz(6);prof.color=col;commit(true)};$('sw').appendChild(b)});
function sheet(on){$('sheet').hidden=!on;$('me').setAttribute('aria-expanded',on?'true':'false');
 if(on){$('pname').value=nick;paintProf()}else $('pname').blur()}
$('me').onclick=function(){buzz(6);sheet($('sheet').hidden)};
$('pdone').onclick=function(){buzz(8);commit(true);sheet(false)};
$('pname').addEventListener('input',function(){nick=$('pname').value.trim().slice(0,12);commit(false)});
$('pname').addEventListener('keydown',function(e){if(e.key==='Enter')$('pname').blur()});
$('pphoto').onclick=function(){$('pfile').value='';$('pfile').click()};
$('pclear').onclick=function(){buzz(6);prof.photo='';commit(true)};
function shrink(src,sx,sy,s,d){var cv=document.createElement('canvas');cv.width=cv.height=d;var g=cv.getContext('2d');
 g.imageSmoothingEnabled=true;g.imageSmoothingQuality='high';g.drawImage(src,sx,sy,s,s,0,0,d,d);return cv}
$('pfile').addEventListener('change',function(){var f=this.files&&this.files[0];if(!f)return;
 var url=URL.createObjectURL(f),img=new Image();
 img.onload=function(){var w=img.naturalWidth,h=img.naturalHeight,s=Math.min(w,h),src=img,sx=(w-s)/2,sy=(h-s)/2;
  URL.revokeObjectURL(url);if(!s)return;
  if(s>256){src=shrink(img,sx,sy,s,256);sx=sy=0;s=256}
  try{prof.photo=shrink(src,sx,sy,s,64).toDataURL('image/jpeg',.72)}catch(e){return}
  prof.emoji='';buzz([8,40,8]);commit(true)};
 img.onerror=function(){URL.revokeObjectURL(url)};img.src=url});
function lock(){pills.concat([$('fold'),$('call'),$('raise')]).forEach(function(b){b.disabled=true});track.classList.add('dis')}
var G='holdem',SYM=['\u2660','\u2666','\u2665','\u2663'],RES={win:'WIN',blackjack:'PAID 3:2',push:'PUSH',lose:'LOSE',bust:''},rsel=-1,rkey='';
function mc(c){return c?'<div class="mc">'+face(c)+'</div>':'<div class="mc bk"><i></i></div>'}
function setGame(g){if(g===G)return;G=g;var a=$('app');a.classList.remove('g-blackjack','g-rummy');if(g!=='holdem')a.classList.add('g-'+g);reveal(false)}
function head(s,label){$('nm').textContent=s.name;$('stk').textContent=s.g==='rummy'?(s.score+' PTS'):cash(s.stack);
 if(!nick&&!prof.photo&&!prof.emoji)paintAv($('av'));var t=$('turn');t.className='pill'+(s.turn?' on':'');t.textContent=s.turn?'YOUR TURN':label;
 if(s.turn&&!wasTurn)buzz([16,70,16]);wasTurn=s.turn}
function paintBJ(s){head(s,s.done?'HAND OVER':s.phase==='dealer'?'DEALER':'BLACKJACK');
 $('bjd').innerHTML=s.dealer.cards.map(mc).join('');$('bjdl').textContent=s.dealer.label;
 $('bjbet').textContent=s.hands.length?cash(s.hands.reduce(function(a,h){return a+h.bet},0)):'BET '+cash(s.bet);
 $('bjh').innerHTML=s.hands.length?s.hands.map(function(h){return '<div class="hand'+(h.active?' on':'')+'"><div class="row">'+h.cards.map(mc).join('')+'</div><div class="ht">'+h.label+(s.done&&RES[h.result]?'\u2003'+RES[h.result]:'')+'</div></div>'}).join(''):'<div class="empty">You join the next hand</div>';
 var c=s.can||{};$('bjhit').disabled=!c.hit;$('bjstand').disabled=!c.stand;$('bjdouble').disabled=!c.double;$('bjsplit').disabled=!c.split;
 $('bjbets').innerHTML=s.bets.map(function(b){return '<button data-b="'+b+'"'+(b===s.bet?' class="on"':'')+'>'+cash(b)+'</button>'}).join('');
 $('bjv').classList.toggle('done',!!s.done);$('bjst').textContent=s.status}
function rmRack(){var s=state,r=$('rmrack');if(!s||s.g!=='rummy')return;var n=s.cards.length,w=r.clientWidth||340,cw=108*.714,step=n>1?Math.min(cw*.62,(w-cw)/(n-1)):0,x0=(w-(cw+step*(n-1)))/2;
 r.innerHTML=s.cards.map(function(c,i){var cls='mc'+(c[2]>=0?(c[2]%2?' m2':' m'):'')+(i===rsel?' sel':'');return '<div class="'+cls+'" data-i="'+i+'" style="left:'+(x0+i*step)+'px;z-index:'+(i+1)+'">'+face(c)+'</div>'}).join('');
 var play=s.turn&&s.phase==='discard',ko=play&&rsel>=0?s.ko[rsel]:-1;
 $('rmthrow').disabled=!(play&&ko>=0);$('rmthrow').textContent=play&&rsel>=0&&ko<0?'JUST TAKEN':'DISCARD';
 $('rmknock').disabled=!(play&&ko>=0&&ko<=s.knock);$('rmknock').textContent=ko===0?'GIN!':(ko>0&&ko<=s.knock?'KNOCK '+ko:'KNOCK')}
function paintRM(s){var k=s.hand+'|'+s.phase+'|'+s.turn+'|'+s.cards.length;
 head(s,s.done?'HAND OVER':'GIN RUMMY');
 if(k!==rkey){rkey=k;rsel=s.turn&&s.phase==='discard'?s.sug:-1}
 if(rsel>=s.cards.length)rsel=-1;
 $('rmopp').textContent=s.opp?s.opp.name+'\u2003'+s.opp.n+' CARDS':'Waiting for an opponent';$('rmos').textContent='MATCH '+s.score+' TO '+(s.opp?s.opp.score:0)+'\u2003FIRST TO '+s.target;
 $('rmstock').textContent='STOCK '+s.stock;$('rmtop').innerHTML=s.top?mc(s.top)+'<span>DISCARD</span>':'';
 var d=$('rmdw');d.textContent=(s.cards.length?'DEADWOOD '+s.dead:'');d.className='dwb'+(s.cards.length&&s.dead<=s.knock?' ok':'');d.style.visibility=s.cards.length?'':'hidden';
 var draw=s.turn&&s.phase==='draw';$('rmstk').disabled=!draw||!s.stock;$('rmdis').disabled=!draw||!s.top;
 $('rmdis').textContent=s.top?'TAKE '+s.top[0]+SYM[s.top[1]]:'TAKE DISCARD';
 $('rmdraw').style.display=s.phase==='discard'&&s.turn?'none':'';$('rmplay').style.display=s.phase==='discard'&&s.turn?'':'none';
 $('rmv').classList.toggle('done',!!s.done);$('rmst').textContent=s.status;rmRack()}
function paint(s){setGame(s.g||'holdem');if(G!=='holdem'){state=s;return G==='blackjack'?paintBJ(s):paintRM(s)}
 var reset=!state||state.hand!==s.hand||state.min!==s.min||state.turn!==s.turn,
 fresh=!state||state.hand!==s.hand,key=JSON.stringify(s.cards);state=s;
 $('nm').textContent=s.name;$('stk').textContent=cash(s.stack);if(!nick&&!prof.photo&&!prof.emoji)paintAv($('av'));
 var t=$('turn');t.className='pill'+(s.turn?' on':'');t.textContent=s.turn?'YOUR TURN':(s.done?'SHOWDOWN':s.street);
 $('potbar').textContent='POT '+cash(s.pot)+'\u2003\u2003TO CALL '+cash(s.call);
 if(key!==faces&&s.cards.length===2){faces=key;$('f0').innerHTML=face(s.cards[0]);$('f1').innerHTML=face(s.cards[1])}
 $('status').textContent=s.status;
 var act=s.turn&&!s.done,raise=act&&s.canRaise;
 $('fold').disabled=$('call').disabled=!act;$('raise').disabled=!raise;
 pills.forEach(function(b){b.disabled=!raise});track.classList.toggle('dis',!raise);
 track.setAttribute('aria-valuemin',s.min);track.setAttribute('aria-valuemax',s.max);
 $('app').classList.toggle('done',!!s.done);$('app').classList.toggle('canshow',!!(s.done&&s.canShow));
 setValue(reset?s.min:value);reveal(held&&!fresh);
 if(s.turn&&!wasTurn)buzz([16,70,16]);wasTurn=s.turn}
var wasFull=false,retryMs=1000;
function connect(){if(ws&&ws.readyState<2)return;
 var sock=new WebSocket((location.protocol==='https:'?'wss://':'ws://')+location.host+'/ws'),gotFull=false;ws=sock;
 sock.onopen=function(){if(ws===sock)sock.send(JSON.stringify({t:'hi',n:nick||'Player',tok:tok}))};
 sock.onmessage=function(e){if(ws!==sock)return;var m;try{m=JSON.parse(e.data)}catch(_){return}
  if(m.t==='ok'){wasFull=false;retryMs=1000;sendProfile();send('sync')}else if(m.t==='m'&&m.d)paint(m.d);
  else if(m.t==='full'){gotFull=true;wasFull=true;$('status').textContent='All four phone seats are taken'}
  else if(m.t==='h')buzz(m.ms||12)};
 sock.onclose=function(){if(ws!==sock)return;if(!gotFull)wasFull=false;state=null;wasTurn=false;reveal(false);lock();$('app').classList.remove('done');
  $('app').classList.remove('canshow');$('turn').className='pill';$('turn').textContent=wasFull?'FULL':'OFFLINE';
  $('status').textContent=wasFull?'All four phone seats are taken':'Reconnecting…';
  var d=wasFull?Math.min(3000,Math.round(retryMs*1.5)):1000;retryMs=wasFull?d:1000;setTimeout(connect,d)}}
fit();lock();paintProf();connect();setInterval(function(){send('sync')},1600);
</script></body></html>`);

  const KEY_BJ: Record<string, BjAction> = { KeyH: 'hit', KeyS: 'stand', KeyD: 'double', KeyP: 'split' };
  window.addEventListener('keydown', e => {
    if (e.code === 'Tab' || e.code === 'KeyG') {
      if (e.preventDefault) e.preventDefault();
      if (!e.repeat) command('flip', false);
      return;
    }
    const cmd: NavCmd | '' = KEY_CMD[e.code] || (e.key === 'Escape' ? 'menu' : '');
    if (lobby && lobby.state && lobby.state.open) {
      if (cmd && !e.repeat) command(cmd, false);
      return;
    }
    if (setup.open || quick.open) {
      if (cmd && (!e.repeat || /up|down|left|right/.test(cmd))) command(cmd, false);
      return;
    }
    if (cmd === 'menu') {
      if (!e.repeat) command(cmd, false);
      return;
    }
    if (connected() || e.repeat) return;
    if (game === 'blackjack') {
      const bjAction = KEY_BJ[e.code];
      if (bjAction && bjReady(0)) bjAct(0, bjAction);
      else if (cmd) command(cmd, false);
      return;
    }
    if (game === 'rummy') {
      if (cmd) command(cmd, false);
      return;
    }
    if (street === 4 && (cmd === 'select' || cmd === 'left' || cmd === 'right')) {
      command(cmd, false);
      return;
    }
    if (e.code === 'KeyP') {
      peek = !peek;
      return;
    }
    if (actor !== 0) return;
    const l = limits(seats[0]);
    if (e.code === 'ArrowUp' || e.code === 'ArrowDown') sizing = clamp(sizing + (e.code === 'ArrowUp' ? 10 : -10), l.min, l.max);
    else if (e.code === 'KeyF') act('fold');
    else if (e.code === 'KeyC' || e.code === 'Space') act('call');
    else if (e.code === 'KeyR') act('raise', sizing);
  });

  function frame(t: number): void {
    frameDt = clamp(t - now, 0, 100);
    now = t;
    if (now >= nextUrlCheck) {
      padUrl = CouchKit.padUrl() || '';
      joinUrl = padUrl.replace(/^https?:\/\//, '').replace(/\/$/, '');
      nextUrlCheck = now + 5000;
      refreshHost();
    }
    pollPads();
    const clock = Date.now();
    let dropped = false;
    for (const p of seats) {
      if (mobile(p) && clock - p.seen > DROP_MS) {
        release(p);
        dropped = true;
      }
    }
    if (dropped) sync();
    if (lobby && lobby.state && lobby.state.open) {
      lobby.update();
      draw();
      requestAnimationFrame(frame);
      return;
    }
    updateFlip();
    if (!setup.open) {
      if (game === 'blackjack') bjTick();
      else if (game === 'rummy') rmTick();
      else if (street < 4 && now >= due) {
        const p = actor < 0 ? null : seats[actor];
        if (!p) advance(dealer);
        else if (botSeat(p) && !away(p)) bot(p);
        else if (table.timer && now - turnAt >= table.timer * 1000) act(limits(p).call ? 'fold' : 'call');
      } else if (street === 4 && now >= dealAt) {
        start();
      }
      updateTells();
    }
    draw();
    requestAnimationFrame(frame);
  }

  // ---------------------------------------------------------------- Pre-game lobby
  // Boot straight into CouchKit.createLobby so the table stays empty until someone
  // presses START. Humans who scan in during the lobby claim Card Night seats via
  // the existing onPadMessage flow; once the match begins the lobby stays closed
  // and that same QR flow handles late joiners mid-session.
  const LOBBY_THEME: CouchLobbyTheme = { bg: '#081812', panel: '#0f271e', accent: '#e2be6d', text: '#f5efe2', dim: '#9cb5aa' };
  const LOBBY_GAMES: string[] = ["Texas Hold'em", 'Blackjack', 'Gin Rummy'];
  const LOBBY_THEMES: string[] = ['Monte Carlo', 'Home Game', 'Midnight Velvet', 'Sunlit Parlor'];
  const LOBBY_BOTS: string[] = ['Off', 'Relaxed', 'Club', 'Shark'];
  const lobby = CouchKit.createLobby({
    title: 'Card Night',
    subtitle: "Texas Hold'em, Blackjack & Gin Rummy — scan QR on your phone or play solo",
    minPlayers: 1,
    maxPlayers: 6,
    fillBots: true,
    manageMenuExit: true,
    settings: [
      { key: 'game', label: 'GAME', options: LOBBY_GAMES, value: LOBBY_GAMES.indexOf(table.game) >= 0 ? table.game : LOBBY_GAMES[0] },
      { key: 'theme', label: 'TABLE', options: LOBBY_THEMES, value: LOBBY_THEMES.indexOf(table.theme) >= 0 ? table.theme : LOBBY_THEMES[0] },
      { key: 'bots', label: 'BOTS', options: LOBBY_BOTS, value: LOBBY_BOTS.indexOf(table.skill) >= 0 ? table.skill : LOBBY_BOTS[2] },
    ],
    onStart(roster, cfg) {
      void roster;
      const picks = setup.picks.slice();
      const gi = LOBBY_GAMES.indexOf(cfg.game);
      if (gi >= 0) picks[rowIndex('game')] = gi;
      const ti = LOBBY_THEMES.indexOf(cfg.theme);
      if (ti >= 0) {
        picks[rowIndex('theme')] = ti;
        roomPinned = true;
      }
      const bi = LOBBY_BOTS.indexOf(cfg.bots);
      if (bi >= 0) picks[rowIndex('skill')] = bi;
      setup.picks = picks;
      const gameId = gameByName(cfg.game).id;
      game = gameId;
      gameTarget = gameId;
      applyLivePrefs(picks);
      newTable();
    },
  });
  if (hasFn('setMenuExitsApp')) CouchKit.setMenuExitsApp(false);
  applyLivePrefs(table.picks);
  refreshHost();

  // ---------------------------------------------------------------- Self-test (CouchKit.__selftest)
  // Phone seats and private hands, run against a stand-in pad server that delivers a guarded send
  // only while the named occupant still holds the slot.
  function runSelfTest(): void {
    interface CapturedSend {
      slot: number;
      m: { cards?: PadCardTuple[] };
      to: number;
    }
    const results: string[] = [];
    const got: CapturedSend[] = [];
    const holder = [0, 0, 0, 0];
    const realSend = CouchKit.sendToPad;
    let failures = 0;
    const ok = (name: string, cond: boolean, extra?: string): void => {
      results.push((cond ? 'PASS' : 'FAIL') + ' ' + name + (extra ? ' - ' + extra : ''));
      if (!cond) failures++;
    };
    const snap = { seats: seats.map(p => ({ ...p })), game, street, actor, banner, detail, peek };
    const say = (slot: number, m: PadIncomingMessage): void => onPad(slot, m, '', holder[slot]);
    const faces = (p: Seat): string => JSON.stringify(p.cards.map(padCard));
    const dealt = (to: number): CapturedSend[] => got.filter(x => x.to === to && !!x.m.cards && x.m.cards.length > 0);
    const sees = (to: number, p: Seat): boolean => dealt(to).some(x => JSON.stringify(x.m.cards) === faces(p));
    CouchKit.sendToPad = (slot, m, opts) => {
      if (opts && 'occupant' in opts && !(typeof opts.occupant === 'number' && opts.occupant > 0 && holder[slot] === opts.occupant)) {
        return false;
      }
      got.push({ slot, m: (m && typeof m === 'object' ? m : {}) as { cards?: PadCardTuple[] }, to: holder[slot] });
      return true;
    };
    try {
      game = 'holdem';
      street = 0;
      actor = -1;
      banner = '';
      detail = '';
      seats.forEach((p, i) => {
        p.slot = null;
        p.occ = 0;
        p.tok = null;
        p.fold = false;
        p.cards = [
          { suit: (i % 4) as Suit, value: 2 + i },
          { suit: ((i + 1) % 4) as Suit, value: 8 + i },
        ];
      });
      const tokA = 'a'.repeat(24);
      const tokC = 'c'.repeat(24);
      holder[1] = 11;
      say(1, { a: 'sync', tok: tokA });
      const A = seats.find(p => p.tok === tokA);
      const mine = A ? faces(A) : '';
      ok('A phone claims a seat and receives its own hole cards', !!A && A.slot === 1 && A.occ === 11 && dealt(11).length === 1 && sees(11, A));

      if (!A) throw new Error('Seat A not claimed');
      got.length = 0;
      actor = A.i;
      say(1, { a: 'sync' });
      say(1, { a: 'fold' });
      ok('A sync or action without the seat token is refused', !got.length && A.slot === 1 && !A.fold);
      say(1, { a: 'sync', tok: tokC });
      const C = seats.find(p => p.tok === tokC);
      ok(
        'A different token on the slot gets its own seat, never the bound one',
        A.slot === null && !!C && C !== A && C.slot === 1 && !sees(11, A) && sees(11, C),
      );

      if (!C) throw new Error('Seat C not claimed');
      release(C);
      C.tok = null;
      got.length = 0;
      say(1, { a: 'sync', tok: tokA });
      padGone({ slot: 1 });
      const dropped = A.slot === null && A.occ === 0 && A.tok === tokA;
      got.length = 0;
      say(1, { a: 'sync', tok: tokA });
      ok('Token reconnect restores the same hand', dropped && A.slot === 1 && A.occ === 11 && faces(A) === mine && sees(11, A));

      got.length = 0;
      holder[1] = 12;
      send(A);
      sync();
      ok('A stale binding sends nothing to the phone that now holds the slot', !got.length);
      say(1, { a: 'fold' });
      say(1, { a: 'sync' });
      const B = seats.find(p => p.slot === 1);
      ok(
        'Stranger on a reused slot is a new player without the previous hand',
        A.slot === null && !A.fold && !!B && B !== A && B.occ === 12 && dealt(12).length > 0 && !sees(12, A),
      );

      got.length = 0;
      holder[3] = 31;
      say(3, { a: 'sync', tok: tokA });
      ok('The token reclaims the seat from another slot', A.slot === 3 && A.occ === 31 && faces(A) === mine && sees(31, A) && !sees(12, A));
      padGone({ slot: 3 });
      holder[3] = 32;
      got.length = 0;
      sync();
      say(3, { a: 'fold' });
      say(3, { a: 'peek', on: true });
      ok(
        'A replaced seat lets go before the new phone can read or play it',
        A.slot === null && !A.fold && !A.peeking && !dealt(32).length,
      );

      seats.forEach((p, i) => {
        release(p);
        p.tok = String.fromCharCode(100 + i).repeat(24);
      });
      got.length = 0;
      holder[2] = 41;
      say(2, { a: 'sync' });
      holder[0] = 42;
      say(0, { a: 'sync', tok: 'n'.repeat(24) });
      ok(
        'While every free seat is held for its away phone, a newcomer waits instead of taking one',
        seats.every(p => p.slot === null) && !got.length,
      );
      const lapsed = seats[HUMAN_ORDER[0]];
      lapsed.left = Date.now() - GRACE_MS - 1;
      say(2, { a: 'sync' });
      ok('A newcomer is seated once a hold lapses', lapsed.slot === 2 && lapsed.occ === 41);
    } catch (e) {
      results.push('FAIL selftest exception - ' + (e instanceof Error ? e.message : String(e)));
      failures++;
    } finally {
      CouchKit.sendToPad = realSend;
      seats.forEach((p, i) => Object.assign(p, snap.seats[i]));
      ({ game, street, actor, banner, detail, peek } = snap);
    }
    for (const lineOut of results) console.log('[selftest] ' + lineOut);
    console.log('[selftest] ' + (failures ? 'FAILED (' + failures + ')' : 'OK') + ', ' + results.length + ' checks');
  }

  if ((CouchKit as CouchKitWithSelftest).__selftest === true) runSelfTest();
  lobby.open();
  requestAnimationFrame(frame);
})();
