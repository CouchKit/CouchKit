// Tsumiki: a couch-ready modern block stacker for Apple TV, built on CouchKit.
// Guideline handling: SRS rotation with full wall kicks, 7-bag, hold, 5-piece preview, ghost,
// 500 ms lock delay with a move-reset cap, DAS/ARR, T-spins, back-to-back and combos.
// Modes: Relax (no speedup), Marathon (150 lines, speeding up), Sprint 40L, Ultra 2m, and a two-board Versus with garbage and a CPU rival.
// Classic: a frame-accurate strict classic ruleset (60 Hz gravity table, rotation with no kicks, 16/6 DAS with
// wall charge, 1-reroll randomizer, ARE and line-clear delay, 40/100/300/1200 scoring, Lv 29 killscreen).
// Boots into CouchKit.createLobby; phones get a declarative controller via CouchKit.setPadLayout.
// Canvas2D on the CouchKit shim only: no DOM, no external dependencies.
(function () {
  'use strict';

  const canvas = CouchKit.canvas;
  const ctx = canvas.getContext('2d');
  const W = 1280;
  const H = 720;

  // ---------- Rules ----------
  const COLS = 10;
  const VIS = 20;
  const HIDDEN = 2;
  const ROWS = VIS + HIDDEN;
  const LOCK_DELAY = 500;
  const LOCK_RESETS = 15;
  const DAS_MS = 133;
  const ARR_MS = 30;
  const SOFT_MAX_MS = 32;
  const CLEAR_MS = 320;
  const QUEUE_SHOWN = 5;
  const SPRINT_LINES = 40;
  const MARATHON_LINES = 150;
  const ULTRA_MS = 120000;
  const MAX_GARBAGE_PER_LOCK = 8;
  const COUNTDOWN_MS = 1300;
  const VERSUS_RAMP_MS = 40000;

  // ---------- Input tuning ----------
  // W3C standard gamepad indices (CouchInputManager): 0 A/Cross, 1 B/Circle, 2 X/Square, 3 Y/Triangle,
  // 4 L1, 5 R1, 6 L2, 7 R2, 8 Select/Share, 9 Start/Menu, 10 L3, 11 R3, 12-15 D-pad up/down/left/right.
  // Physical L3 / R3 (stick clicks) toggle Focus mode; a phone pad's R3 stays its DROP button.
  const BTN = { A: 0, B: 1, X: 2, Y: 3, L1: 4, R1: 5, L2: 6, R2: 7, SELECT: 8, START: 9, L3: 10, R3: 11, UP: 12, DOWN: 13, LEFT: 14, RIGHT: 15 };
  const PAD_CW = [BTN.A];
  const PAD_CCW = [BTN.B, BTN.X];
  const PAD_HOLD = [BTN.Y, BTN.L1, BTN.R1, BTN.L2, BTN.R2];
  const STICK = {
    hOn: 0.5, hOff: 0.35,          // horizontal engage / release (hysteresis kills threshold chatter)
    softOn: 0.55, softOff: 0.4,    // soft drop engage / release
    hardY: -0.82, hardX: 0.30,     // strict vertical cone for a stick hard drop
    rearmY: -0.45,                 // stick must come back below this before another stick hard drop
    slideLockMs: 140,              // no stick or phone d-pad hard drop this soon after a horizontal slide
  };
  const SIRI_DROP_COOLDOWN_MS = 280; // one long swipe can emit repeat pulses; never let it slam two pieces
  const SIRI_SOFT_MS = 240;          // Classic: a swipe down holds soft drop this long

  const MODE = { RELAX: 'Relax', MARATHON: 'Marathon', SPRINT: 'Sprint 40L', ULTRA: 'Ultra 2m', VERSUS: 'Versus', CLASSIC: 'Classic' };
  const MODE_OPTIONS = [MODE.RELAX, MODE.MARATHON, MODE.SPRINT, MODE.ULTRA, MODE.VERSUS, MODE.CLASSIC];
  const RIVAL = { EASY: 'CPU Easy', NORMAL: 'CPU Normal', HARD: 'CPU Hard', COUCH: '2P Couch' };
  const RIVAL_OPTIONS = [RIVAL.EASY, RIVAL.NORMAL, RIVAL.HARD, RIVAL.COUCH];
  const RIVAL_TIER = { 'CPU Easy': 'Easy', 'CPU Normal': 'Normal', 'CPU Hard': 'Hard' };
  // One list serves both rulesets: Modern starts at 1 (a '0' pick snaps to 1), Classic uses 0-19.
  const LEVEL_OPTIONS = ['0', '1', '5', '9', '10', '15', '18', '19'];
  const MODERN_MAX_START = 19;
  const GHOST_OPTIONS = ['On', 'Off'];
  const MUSIC = { AUTO: 'Auto', RETRO: 'Retro', MODERN: 'Modern', OFF: 'Off' };
  const MUSIC_OPTIONS = [MUSIC.AUTO, MUSIC.RETRO, MUSIC.MODERN, MUSIC.OFF];
  const MODE_BLURB = {
    'Relax': 'No ramp, no finish line. The speed stays where you set it.',
    'Marathon': 'Clear 150 lines. The drop speeds up every 10.',
    'Sprint 40L': 'Clear 40 lines as fast as you can.',
    'Ultra 2m': 'Score as much as you can in two minutes.',
    'Versus': 'Clears send garbage. Last stack standing wins.',
    'Classic': 'Strict classic rules. No hold, hard drop, ghost or wall kicks.',
  };

  // ---------- Classic (60 frames per second) ----------
  const CLASSIC_FRAME_MS = 1000 / 60;
  const CLASSIC_MAX_CATCHUP = 6;
  // Frames per row by level; Lv 29 and up drop one row every frame.
  const CLASSIC_GRAVITY = [48, 43, 38, 33, 28, 23, 18, 13, 8, 6, 5, 5, 5, 4, 4, 4, 3, 3, 3, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2];
  const CLASSIC_KILLSCREEN = 29;
  const CLASSIC_DAS = 16;
  const CLASSIC_DAS_REPEAT = 6;
  const CLASSIC_SOFT_FRAMES = 2;
  const CLASSIC_CLEAR_FRAMES = 20;
  const CLASSIC_ARE_BASE = 10;
  const CLASSIC_LINE_SCORE = [0, 40, 100, 300, 1200];
  const CLASSIC_ORDER = ['T', 'J', 'Z', 'O', 'S', 'L', 'I'];
  const CLASSIC_SPAWN_X = 5;
  const CLASSIC_MAX_START = 19;
  const CPU_TUNING = {
    Easy: { label: 'CPU EASY', think: 420, step: 150, error: 0.22, soft: true },
    Normal: { label: 'CPU NORMAL', think: 200, step: 78, error: 0.06, soft: false },
    Hard: { label: 'CPU HARD', think: 70, step: 36, error: 0, soft: false },
  };

  const LINE_SCORE = [0, 100, 300, 500, 800];
  const TSPIN_SCORE = [400, 800, 1200, 1600];
  const MINI_SCORE = [100, 200, 400];
  const PC_SCORE = [0, 800, 1200, 1800, 2000];
  const LINE_ATTACK = [0, 0, 1, 2, 4];
  const TSPIN_ATTACK = [0, 2, 4, 6];
  const MINI_ATTACK = [0, 0, 1];
  const COMBO_ATTACK = [0, 0, 1, 1, 1, 2, 2, 3, 3, 4, 4, 4, 5];
  const CLEAR_NAMES = ['', 'SINGLE', 'DOUBLE', 'TRIPLE', 'QUAD'];

  const BEST_KEYS = {
    'Marathon': 'tsumiki.best.marathon',
    'Sprint 40L': 'tsumiki.best.sprint',
    'Ultra 2m': 'tsumiki.best.ultra',
    'Classic': 'tsumiki.best.classic',
  };
  // Saves written before the rename; read once and copied forward so bests and prefs survive.
  const LEGACY_KEYS = {
    'tsumiki.best.marathon': ['couchblocks.best.marathon', 'couchblocks.highscore'],
    'tsumiki.best.sprint': ['couchblocks.best.sprint'],
    'tsumiki.best.ultra': ['couchblocks.best.ultra'],
    'tsumiki.best.classic': ['couchblocks.best.classic'],
    'tsumiki.focus': ['couchblocks.focus'],
    'tsumiki.music': ['couchblocks.music'],
  };

  // ---------- Pieces (SRS) ----------
  const TYPES = ['I', 'J', 'L', 'O', 'S', 'T', 'Z'];
  const TYPE_CI = { I: 1, J: 2, L: 3, O: 4, S: 5, T: 6, Z: 7 };
  const GARBAGE = 8;

  // Cell offsets per rotation state (0 spawn, 1 R, 2 180, 3 L); y grows downward.
  const SHAPES = {
    I: [[[0, 1], [1, 1], [2, 1], [3, 1]], [[2, 0], [2, 1], [2, 2], [2, 3]], [[0, 2], [1, 2], [2, 2], [3, 2]], [[1, 0], [1, 1], [1, 2], [1, 3]]],
    J: [[[0, 0], [0, 1], [1, 1], [2, 1]], [[1, 0], [2, 0], [1, 1], [1, 2]], [[0, 1], [1, 1], [2, 1], [2, 2]], [[1, 0], [1, 1], [1, 2], [0, 2]]],
    L: [[[2, 0], [0, 1], [1, 1], [2, 1]], [[1, 0], [1, 1], [1, 2], [2, 2]], [[0, 1], [1, 1], [2, 1], [0, 2]], [[0, 0], [1, 0], [1, 1], [1, 2]]],
    O: [[[1, 0], [2, 0], [1, 1], [2, 1]], [[1, 0], [2, 0], [1, 1], [2, 1]], [[1, 0], [2, 0], [1, 1], [2, 1]], [[1, 0], [2, 0], [1, 1], [2, 1]]],
    S: [[[1, 0], [2, 0], [0, 1], [1, 1]], [[1, 0], [1, 1], [2, 1], [2, 2]], [[1, 1], [2, 1], [0, 2], [1, 2]], [[0, 0], [0, 1], [1, 1], [1, 2]]],
    T: [[[1, 0], [0, 1], [1, 1], [2, 1]], [[1, 0], [1, 1], [2, 1], [1, 2]], [[0, 1], [1, 1], [2, 1], [1, 2]], [[1, 0], [0, 1], [1, 1], [1, 2]]],
    Z: [[[0, 0], [1, 0], [1, 1], [2, 1]], [[2, 0], [1, 1], [2, 1], [1, 2]], [[0, 1], [1, 1], [1, 2], [2, 2]], [[1, 0], [0, 1], [1, 1], [0, 2]]],
  };
  const SPAWN_X = 3;

  // SRS kick tests in canvas coordinates (y down), keyed "from" + "to".
  const KICKS_JLSTZ = {
    '01': [[0, 0], [-1, 0], [-1, -1], [0, 2], [-1, 2]],
    '10': [[0, 0], [1, 0], [1, 1], [0, -2], [1, -2]],
    '12': [[0, 0], [1, 0], [1, 1], [0, -2], [1, -2]],
    '21': [[0, 0], [-1, 0], [-1, -1], [0, 2], [-1, 2]],
    '23': [[0, 0], [1, 0], [1, -1], [0, 2], [1, 2]],
    '32': [[0, 0], [-1, 0], [-1, 1], [0, -2], [-1, -2]],
    '30': [[0, 0], [-1, 0], [-1, 1], [0, -2], [-1, -2]],
    '03': [[0, 0], [1, 0], [1, -1], [0, 2], [1, 2]],
  };
  const KICKS_I = {
    '01': [[0, 0], [-2, 0], [1, 0], [-2, 1], [1, -2]],
    '10': [[0, 0], [2, 0], [-1, 0], [2, -1], [-1, 2]],
    '12': [[0, 0], [-1, 0], [2, 0], [-1, -2], [2, 1]],
    '21': [[0, 0], [1, 0], [-2, 0], [1, 2], [-2, -1]],
    '23': [[0, 0], [2, 0], [-1, 0], [2, -1], [-1, 2]],
    '32': [[0, 0], [-2, 0], [1, 0], [-2, 1], [1, -2]],
    '30': [[0, 0], [1, 0], [-2, 0], [1, 2], [-2, -1]],
    '03': [[0, 0], [-1, 0], [2, 0], [-1, -2], [2, 1]],
  };
  const NO_KICK = [[0, 0]];
  // T-spin corners around the T center: TL, TR, BR, BL; front pair per rotation state.
  const T_CORNERS = [[-1, -1], [1, -1], [1, 1], [-1, 1]];
  const T_FRONT = [[0, 1], [1, 2], [2, 3], [3, 0]];

  // Classic rotation: offsets around the pivot, listed in clockwise order (A steps +1, B steps -1).
  // Classic spawn states: T/J/L point down (flat side up), I/S/Z flat, O fixed. No kicks exist.
  const CLASSIC_ROT = {
    T: [[[-1, 0], [0, 0], [1, 0], [0, -1]], [[0, -1], [0, 0], [1, 0], [0, 1]], [[-1, 0], [0, 0], [1, 0], [0, 1]], [[0, -1], [-1, 0], [0, 0], [0, 1]]],
    J: [[[0, -1], [0, 0], [-1, 1], [0, 1]], [[-1, -1], [-1, 0], [0, 0], [1, 0]], [[0, -1], [1, -1], [0, 0], [0, 1]], [[-1, 0], [0, 0], [1, 0], [1, 1]]],
    L: [[[0, -1], [0, 0], [0, 1], [1, 1]], [[-1, 0], [0, 0], [1, 0], [-1, 1]], [[-1, -1], [0, -1], [0, 0], [0, 1]], [[1, -1], [-1, 0], [0, 0], [1, 0]]],
    O: [[[-1, 0], [0, 0], [-1, 1], [0, 1]]],
    S: [[[0, 0], [1, 0], [-1, 1], [0, 1]], [[0, -1], [0, 0], [1, 0], [1, 1]]],
    Z: [[[-1, 0], [0, 0], [0, 1], [1, 1]], [[1, -1], [0, 0], [1, 0], [0, 1]]],
    I: [[[-2, 0], [-1, 0], [0, 0], [1, 0]], [[0, -2], [0, -1], [0, 0], [0, 1]]],
  };
  const CLASSIC_ROT_SPAWN = { T: 2, J: 3, L: 1, O: 0, S: 0, Z: 0, I: 0 };

  function boundsOf(cells) {
    let minX = 9, maxX = -9, minY = 9, maxY = -9;
    for (const c of cells) {
      minX = Math.min(minX, c[0]); maxX = Math.max(maxX, c[0]);
      minY = Math.min(minY, c[1]); maxY = Math.max(maxY, c[1]);
    }
    return { minX: minX, minY: minY, w: maxX - minX + 1, h: maxY - minY + 1 };
  }
  const BOUNDS = {};
  const CLASSIC_ROT_BOUNDS = {};
  for (const t of TYPES) {
    BOUNDS[t] = boundsOf(SHAPES[t][0]);
    CLASSIC_ROT_BOUNDS[t] = boundsOf(CLASSIC_ROT[t][CLASSIC_ROT_SPAWN[t]]);
  }

  // ---------- Palette: night ground, bone ink, seven matte piece hues ----------
  const INK = '#efe4cc';
  const INK_DIM = 'rgba(239,228,204,0.56)';
  const INK_FAINT = 'rgba(239,228,204,0.32)';
  const GROUND_INK = '#120f15';
  const PIECE = { I: '#ff6f4f', O: '#8b6cf6', T: '#ffc94a', S: '#5bc0ff', Z: '#5fdcaa', J: '#ff8fbf', L: '#efe4cc' };
  const CORAL = PIECE.I, GOLD = PIECE.T, MINT = PIECE.Z;
  const GARBAGE_STRING = '#8a8094';
  const CELL_COLOR = [null, PIECE.I, PIECE.J, PIECE.L, PIECE.O, PIECE.S, PIECE.T, PIECE.Z, '#4b4453'];
  const CELL_MARK = [null, 'line', 'cornerL', 'cornerR', 'ring', 'slash', 'dot', 'back', 'garbage'];
  const PIXEL_MARK = {
    line: [[2, 3], [3, 3], [4, 3]],
    cornerL: [[2, 2], [3, 2], [4, 2], [2, 3], [2, 4]],
    cornerR: [[2, 2], [3, 2], [4, 2], [4, 3], [4, 4]],
    ring: [[2, 2], [3, 2], [4, 2], [2, 3], [4, 3], [2, 4], [3, 4], [4, 4]],
    slash: [[4, 2], [3, 3], [2, 4]],
    dot: [[3, 3]],
    back: [[2, 2], [3, 3], [4, 4]],
    garbage: [[1, 4], [2, 3], [3, 4], [4, 3], [5, 4]],
  };
  // Classic recolors per level from brand pairs [primary, secondary]; I/O/T wear a bone mark on the primary.
  const CLASSIC_PAL = [['#5bc0ff', '#ff6f4f'], ['#5fdcaa', '#8b6cf6'], ['#ffc94a', '#ff8fbf'], ['#ff6f4f', '#efe4cc'], ['#8b6cf6', '#5fdcaa'], ['#ff8fbf', '#5bc0ff']];
  const CLASSIC_GROUP = [3, 0, 2, 1, 0, 2, 0, 1, 3]; // by cell index: 0 primary + bone mark, 1 primary, 2 secondary, 3 garbage
  // One ground everywhere, the logo's night: the title, every mode and every card sit on it.
  const NIGHT = '#1b1d2e';
  const MODE_INK = { 'Relax': PIECE.Z, 'Marathon': PIECE.T, 'Sprint 40L': PIECE.S, 'Ultra 2m': PIECE.I, 'Versus': PIECE.J, 'Classic': PIECE.L };
  const MODE_NAME = { 'Relax': 'Relax', 'Marathon': 'Marathon', 'Sprint 40L': 'Sprint', 'Ultra 2m': 'Ultra', 'Versus': 'Versus', 'Classic': 'Classic' };

  // ---------- Typography (CoreText system designs) ----------
  // Rounded = SF Pro Rounded for titles, callouts and big Modern numbers; UI = SF Pro for labels and body;
  // Mono = SF Mono for Classic digits. Every numeric face sets tabular-nums so live counters never jitter.
  const FAMILY = {
    round: 'ui-rounded, system-ui, sans-serif',
    ui: 'system-ui, sans-serif',
    mono: 'ui-monospace, monospace',
  };
  function face(weight, size, family, tabular) {
    return weight + ' ' + size + 'px ' + (tabular ? 'tabular-nums ' : '') + family;
  }
  const FACE = {
    display: function (s) { return face(900, s, FAMILY.round, true); },
    stat: function (s) { return face(800, s, FAMILY.round, true); },
    digits: function (s) { return face(700, s, FAMILY.mono, true); },
    mono: function (s) { return face(500, s, FAMILY.mono, true); },
    label: function (s) { return face(600, s, FAMILY.ui, false); },
    strong: function (s) { return face(700, s, FAMILY.ui, true); },
    body: function (s) { return face(500, s, FAMILY.ui, true); },
  };
  // ---------- Focus mode ----------
  const FOCUS_KEY = 'tsumiki.focus';
  const MUSIC_KEY = 'tsumiki.music';
  const HINTS_KEY = 'tsumiki.hints';
  const HUD = { FULL: 'Full', FOCUS: 'Focus' };
  const HUD_OPTIONS = [HUD.FULL, HUD.FOCUS];

  // ---------- Helpers ----------
  function mulberry32(seed) {
    let a = seed | 0;
    return function () {
      a = (a + 0x6d2b79f5) | 0;
      let t = Math.imul(a ^ (a >>> 15), 1 | a);
      t = (t + Math.imul(t ^ (t >>> 7), 61 | t)) ^ t;
      return ((t ^ (t >>> 14)) >>> 0) / 4294967296;
    };
  }
  function clamp(v, lo, hi) { return v < lo ? lo : v > hi ? hi : v; }
  function easeOut(k) { const q = 1 - clamp(k, 0, 1); return 1 - q * q * q; }
  function fmtInt(n) {
    const s = String(Math.max(0, Math.floor(n)));
    let out = '';
    for (let i = 0; i < s.length; i++) {
      if (i > 0 && (s.length - i) % 3 === 0) out += ',';
      out += s.charAt(i);
    }
    return out;
  }
  function pad2(n) { return n < 10 ? '0' + n : String(n); }
  function fmtTime(ms, centis) {
    const t = Math.max(0, ms);
    const m = Math.floor(t / 60000);
    const s = Math.floor((t % 60000) / 1000);
    if (!centis) return m + ':' + pad2(s);
    return m + ':' + pad2(s) + '.' + pad2(Math.floor((t % 1000) / 10));
  }
  function hexRgb(hex) {
    const v = parseInt(hex.slice(1), 16);
    return [(v >> 16) & 255, (v >> 8) & 255, v & 255];
  }
  function rgba(hex, a) {
    const c = hexRgb(hex);
    return 'rgba(' + c[0] + ',' + c[1] + ',' + c[2] + ',' + a + ')';
  }
  function mix(h1, h2, k) {
    const a = hexRgb(h1), b = hexRgb(h2);
    const c = [0, 1, 2].map(function (i) { return Math.round(a[i] + (b[i] - a[i]) * k); });
    return '#' + ((1 << 24) + (c[0] << 16) + (c[1] << 8) + c[2]).toString(16).slice(1);
  }
  function makeCanvas(w, h) {
    const c = document.createElement('canvas');
    c.width = w;
    c.height = h;
    return c;
  }
  function freeCanvas(c) {
    if (c) { c.width = 0; c.height = 0; }
  }
  function rr(g, x, y, w, h, r) {
    g.beginPath();
    g.roundRect(x, y, w, h, r);
  }
  const store = {
    get(k) {
      try {
        const v = localStorage.getItem(k);
        if (v != null) return String(v);
        const olds = LEGACY_KEYS[k] || [];
        if (k.indexOf('tsumiki.best.') === 0) {
          // A best migrates as the highest positive legacy value; zeros and junk never win.
          let top = 0;
          for (const old of olds) { const n = parseInt(localStorage.getItem(old) || '', 10); if (n > top) top = n; }
          if (top <= 0) return null;
          localStorage.setItem(k, String(top));
          return String(top);
        }
        for (const old of olds) {
          const lv = localStorage.getItem(old);
          if (lv != null) { localStorage.setItem(k, lv); return String(lv); }
        }
        return null;
      } catch (e) { return null; }
    },
    set(k, v) { try { localStorage.setItem(k, String(v)); } catch (e) { /* storage is best-effort */ } },
  };
  function hasCK(name) { return typeof CouchKit !== 'undefined' && typeof CouchKit[name] === 'function'; }

  // ---------- Audio: the well is an instrument ----------
  // Every sound is a mixed voice (playTone/playNoise with options), so chords overlap instead of queueing,
  // and music notes land on exact CouchKit.audioTime() frames. Rows are strings, columns are notes of a
  // pentatonic scale, clears strum the chord and advance the progression, and the stack's height layer
  // (heightState) thickens the bed; High suspends the harmony and coming back down resolves it.
  const timers = [];
  function later(ms, fn) { timers.push({ t: ms, fn: fn }); }
  function runTimers(dt) {
    for (let i = timers.length - 1; i >= 0; i--) {
      const tm = timers[i];
      tm.t -= dt;
      if (tm.t <= 0) {
        timers.splice(i, 1);
        try { tm.fn(); } catch (e) { /* audio is best-effort */ }
      }
    }
  }
  const audioStats = { voices: 0, music: 0, dangerCues: 0, layerChanges: 0, locks: 0, strums: 0, resolves: 0, modulations: 0 };
  const VOICE_OPTS = { at: 0, attack: -1, release: -1, decay: 0, bus: 'sfx' };
  let hasVoice = null;
  let hasClock = null;
  const synth = {
    // at: absolute audioTime seconds (0 = now). attack/release in ms (-1 = engine default). decay per second.
    tone(f, ms, wave, vol, end, at, attack, release, decay, bus) {
      if (hasVoice === null) hasVoice = hasCK('playTone');
      if (!hasVoice || !(vol > 0)) return;
      VOICE_OPTS.at = at || 0;
      VOICE_OPTS.attack = attack == null ? -1 : attack;
      VOICE_OPTS.release = release == null ? -1 : release;
      VOICE_OPTS.decay = decay || 0;
      VOICE_OPTS.bus = bus === 1 ? 'music' : 'sfx';
      audioStats.voices++;
      if (bus === 1) audioStats.music++;
      CouchKit.playTone(f, ms, wave, vol, end || 0, VOICE_OPTS);
    },
    noise(ms, vol, cut, at, attack, bus) {
      if (hasVoice === null) hasVoice = hasCK('playTone');
      if (!hasVoice || !hasCK('playNoise') || !(vol > 0)) return;
      VOICE_OPTS.at = at || 0;
      VOICE_OPTS.attack = attack == null ? -1 : attack;
      VOICE_OPTS.release = -1;
      VOICE_OPTS.decay = 0;
      VOICE_OPTS.bus = bus === 1 ? 'music' : 'sfx';
      audioStats.voices++;
      if (bus === 1) audioStats.music++;
      CouchKit.playNoise(ms, vol, cut || 0, VOICE_OPTS);
    },
    foley(name) { if (hasCK('playFoley')) CouchKit.playFoley(name); },
    arp(notes, gap, ms, wave, vol) {
      const t0 = audioSoon(0);
      for (let i = 0; i < notes.length; i++) synth.tone(notes[i], ms, wave, vol, 0, t0 ? t0 + i * gap / 1000 : 0);
    },
  };
  // Raw engine clock, or -1 without one. A clock that is still 0 has not rendered yet, so callers play "now".
  function audioClock() {
    if (hasClock === null) hasClock = hasCK('audioTime');
    return hasClock ? CouchKit.audioTime() : -1;
  }
  // Absolute audioTime `sec` from now, or 0 (play now) when no clock is running.
  function audioSoon(sec) {
    const a = audioClock();
    return a > 0 ? a + 0.004 + sec : 0;
  }

  const THEME = { RETRO: 'retro', MODERN: 'modern' };
  let musicPref = MUSIC.AUTO;
  function autoTheme() { return match && match.classic ? THEME.RETRO : THEME.MODERN; }
  function sfxTheme() {
    if (musicPref === MUSIC.RETRO) return THEME.RETRO;
    if (musicPref === MUSIC.MODERN) return THEME.MODERN;
    return autoTheme();
  }
  function musicTheme() { return musicPref === MUSIC.OFF ? null : sfxTheme(); }
  function midiHz(m) { return 440 * Math.pow(2, (m - 69) / 12); }
  // Music voices are authored at SFX loudness; the music bus defaults to 0.4, so they are trimmed up to match.
  const MUSIC_TRIM = 2.5;
  // WebAudio-style square/saw voices are hot next to sines; scale them like the prototype did.
  const HOT = 0.4;

  // ---------- Harmony: clears advance it, danger suspends it ----------
  // Chord tones are semitones above the key's D (midi 50). sus voicings replace the 3rd while the stack is High.
  const PROG = [
    { bass: 0, tones: [12, 16, 19, 23, 26], sus: [12, 17, 19, 24, 26] },  // maj9 / sus4
    { bass: 9, tones: [9, 12, 16, 19, 23], sus: [9, 14, 16, 19, 23] },    // m9 / m11
    { bass: 5, tones: [5, 9, 12, 16, 19], sus: [5, 7, 12, 16, 19] },      // maj9 / sus2
    { bass: 7, tones: [7, 11, 14, 16, 21], sus: [7, 12, 14, 16, 21] },    // 6/9 / sus4
  ];
  const KEYS = [0, 5, -2, 3, -4, 1, -1, 4];
  const PENT = [0, 2, 4, 7, 9];
  const hm = { key: 0, ci: 0, sus: false };
  function chordTones() { const c = PROG[hm.ci]; return hm.sus ? c.sus : c.tones; }
  function chordRoot() { return 50 + hm.key + PROG[hm.ci].bass; }
  function colNote(c) { const k = clamp(c, 0, COLS - 1); return 62 + hm.key + 12 * Math.floor(k / 5) + PENT[k % 5]; }
  function advanceChord() { hm.ci = (hm.ci + 1) % PROG.length; mus.chordDirty = true; }

  // ---------- Sound effects ----------
  function pieceCol(p) {
    const a = p && p.active;
    if (!a) return 4;
    const cells = cellsOf(p, a.type, a.rot);
    let sx = 0;
    for (let i = 0; i < cells.length; i++) sx += cells[i][0];
    return Math.round(a.x + sx / cells.length);
  }
  function cellsCol(cells) {
    let sx = 0;
    for (let i = 0; i < cells.length; i++) sx += cells[i][0];
    return Math.round(sx / cells.length);
  }
  // Versus keeps two boards apart: the second seat plays an octave up on a triangle at half level.
  function seatVoice(p) { return p && p.idx === 1 ? 1 : 0; }
  function gentle() { return !!(match && match.mode === MODE.RELAX); }
  const STRUM_COUNT = [0, 3, 5, 7, 11];
  const strumPool = new Array(15).fill(0);

  const sfx = {
    move(p) {
      const m = colNote(pieceCol(p)) + 12 + 12 * seatVoice(p);
      if (sfxTheme() === THEME.RETRO) synth.tone(midiHz(m - 12), 16, 1, 0.05 * HOT);
      else synth.tone(midiHz(m), 28, 0, 0.026, 0, 0, 3, 12, 30);
    },
    rotate(dir, p) {
      const m = colNote(pieceCol(p)) + 19 + 12 * seatVoice(p);
      if (sfxTheme() === THEME.RETRO) { synth.tone(midiHz(m - 12), 30, 1, 0.05 * HOT, midiHz(m - 7)); return; }
      synth.tone(midiHz(m), 55, 2, 0.032, midiHz(m + (dir > 0 ? 2 : -2)));
      synth.noise(14, 0.012, 7000);
    },
    hard() { synth.tone(118, 140, 0, gentle() ? 0.1 : 0.15, 46); },
    hold() { synth.foley('cardSlide'); const r = sfxTheme() === THEME.RETRO; synth.tone(midiHz(74 + hm.key), 70, r ? 1 : 2, r ? 0.045 * HOT : 0.045); synth.tone(midiHz(69 + hm.key), 110, r ? 1 : 2, r ? 0.045 * HOT : 0.045, 0, audioSoon(0.07)); },
    // A lock plucks the note of its column; the string rings with an exponential decay.
    lock(p, cells) {
      audioStats.locks++;
      const seat = seatVoice(p);
      const vf = (seat ? 0.5 : 1) * (gentle() ? 0.8 : 1);
      const f = midiHz(colNote(cellsCol(cells)) + 12 * seat);
      if (sfxTheme() === THEME.RETRO) { synth.tone(f / 2, 90, 1, 0.07 * HOT * vf); synth.noise(40, 0.07 * vf, 1400); return; }
      synth.tone(f, 950, seat ? 2 : 0, 0.085 * vf, 0, 0, 4, 120, gentle() ? 3.2 : 4.5);
      synth.tone(f * 3, 90, 0, 0.012 * vf, 0, 0, 2, 40, 20);
      synth.noise(26, 0.045 * vf, 820);
    },
    // A clear strums chord tones across the cleared strings when the visual pluck lands, then moves the progression on.
    clear(n, combo, spin, p) {
      audioStats.strums++;
      const retro = sfxTheme() === THEME.RETRO;
      const seat = seatVoice(p);
      const vf = (seat ? 0.5 : 1) * (gentle() ? 0.8 : 1);
      const delay = (p && p.classic ? CLASSIC_CLEAR_FRAMES * CLASSIC_FRAME_MS : CLEAR_MS) * 0.34 / 1000;
      const t0 = audioSoon(delay);
      const at = function (ms) { return t0 ? t0 + ms / 1000 : 0; };
      const tones = chordTones();
      const base = 50 + hm.key + 12 * seat;
      let k = 0;
      for (let o = 0; o < 3; o++) for (let i = 0; i < tones.length; i++) strumPool[k++] = base + tones[i] + 12 * o;
      const count = seat ? Math.min(STRUM_COUNT[n], 5) : STRUM_COUNT[n];
      const start = clamp(Math.max(0, combo) * 2, 0, k - count);
      const gap = n >= 4 ? 24 : 30;
      for (let i = 0; i < count; i++) {
        const m = strumPool[start + i];
        if (retro) { synth.tone(midiHz(m), 160, 1, 0.05 * HOT * vf, 0, at(i * gap * 1.4)); continue; }
        synth.tone(midiHz(m), 1500, 0, 0.06 * vf, 0, at(i * gap), 3, 200, 2.6);
        synth.tone(midiHz(m + 12), 380, 2, 0.012 * vf, 0, at(i * gap), 3, 120, 6);
      }
      synth.noise(30, 0.03 * vf, 6200, at(0));
      if (spin) synth.arp([midiHz(colNote(7) + 24), midiHz(colNote(9) + 24)], 38, 70, retro ? 1 : 0, retro ? 0.05 * HOT : 0.04);
      if (n >= 4 && !seat) {
        const root = chordRoot();
        if (retro) synth.tone(midiHz(root - 12), 500, 1, 0.08 * HOT, 0, at(300));
        else {
          if (hasCK('duckMusic')) CouchKit.duckMusic(0.45, 1100);
          synth.tone(midiHz(root - 12), 2000, 0, 0.2 * vf, 0, at(0), 8, 600, 1.2);
          synth.tone(midiHz(root - 24), 900, 0, 0.16 * vf, midiHz(root - 25), at(0), 8, 300, 2);
          synth.noise(900, 0.022 * vf, 9500, at(100), 260);
          for (let i = 0; i < tones.length; i++) synth.tone(midiHz(50 + hm.key + tones[i] + 12), 2000, 2, 0.02 * vf, 0, at(330), 250, 900, 0.6);
        }
      }
      if (!seat) advanceChord();
    },
    // The rival CPU in Versus: one quiet note an octave up instead of a full strum.
    rivalClear(n) { synth.tone(midiHz(colNote(5 + n) + 24), 220, 2, 0.03, 0, audioSoon(0.11), 3, 120, 8); },
    b2b() { synth.tone(midiHz(colNote(9) + 24), 130, 0, 0.06, 0, audioSoon(0.17)); },
    perfect() { const t0 = audioSoon(0.2), tones = chordTones(); for (let i = 0; i < tones.length; i++) synth.tone(midiHz(50 + hm.key + tones[i] + 24), 900, 0, 0.04, 0, t0 ? t0 + i * 0.055 : 0, 4, 300, 3); },
    // Marathon and Classic levels lift the key; the strings ripple up the scale.
    levelUp(p) {
      if (p && p.idx === 0 && match && (match.mode === MODE.MARATHON || match.classic)) hm.key = KEYS[Math.max(0, p.level - p.startLevel) % KEYS.length];
      const retro = sfxTheme() === THEME.RETRO, t0 = audioSoon(0);
      for (let i = 0; i < 6; i++) synth.tone(midiHz(colNote(i * 2) + 12), retro ? 90 : 500, retro ? 1 : 2, retro ? 0.045 * HOT : 0.04, 0, t0 ? t0 + i * 0.055 : 0, 3, 150, 4);
    },
    garbage() { synth.tone(midiHz(38), 300, 2, 0.08, midiHz(36)); synth.noise(170, 0.09, 420); },
    send() { synth.tone(520, 320, 2, 0.035, 1900); },
    topOut() {
      const retro = sfxTheme() === THEME.RETRO, t0 = audioSoon(0);
      for (let i = 0; i < 12; i++) { const m = 83 + hm.key - i * 2.5; synth.tone(midiHz(m), 700, retro ? 1 : 0, retro ? 0.05 * HOT : 0.045, midiHz(m) * 0.62, t0 ? t0 + i * 0.048 : 0, 4, 200, 3); }
    },
    count(go) { const m = (go ? 74 : 62) + hm.key; synth.tone(midiHz(m), go ? 1100 : 500, 0, 0.09, 0, 0, 4, go ? 500 : 200, go ? 2 : 4); },
    // Heartbeat: the danger cue. Low sine thumps on the music clock, so it stays in time with the bed.
    danger(at, second, soft) {
      audioStats.dangerCues++;
      const v = soft ? 0.45 : 1;
      synth.tone(second ? 52 : 62, 150, 0, (second ? 0.13 : 0.18) * v, 38, at);
    },
    resolve(depth, at) {
      audioStats.resolves++;
      const c = PROG[hm.ci].tones, n = 3 + depth * 2;
      for (let i = 0; i < n; i++) {
        const t = c[i % c.length] + 12 * Math.floor(i / c.length);
        synth.tone(midiHz(50 + hm.key + t + 12), 1600, 0, (0.04 + 0.012 * depth) * MUSIC_TRIM, 0, at ? at + i * 0.045 : 0, 4, 500, 2, 1);
      }
      if (depth >= 2) synth.tone(midiHz(38 + hm.key + PROG[hm.ci].bass), 1800, 0, 0.12 * MUSIC_TRIM, 0, at, 20, 700, 1, 1);
    },
    ui() { synth.foley('uiTick'); },
    confirm() { synth.foley('confirm'); },
    win() { const t0 = audioSoon(0); const s = [0, 4, 7, 12, 16, 19, 24]; for (let i = 0; i < s.length; i++) synth.tone(midiHz(62 + hm.key + s[i]), 1600, 0, 0.06, 0, t0 ? t0 + i * 0.07 : 0, 4, 500, 2); },
  };

  // ---------- Music clock ----------
  // Musical time T runs on the engine's audio clock when one is rendering (T = audioTime + off, with off
  // fixed whenever the source changes so T never jumps back), else on frame dt. Steps are eighth notes
  // scheduled LOOKAHEAD ahead at exact audio frames; visuals read musicClock, derived from the same T.
  const LOOKAHEAD = 0.12;
  const STEP_RING = 8; // holds a few sounded steps so an A/V offset can still find them
  // A/V offset: beat-synced visuals trail musicClock by this much, so a device test can match a TV's HDMI and
  // display latency. 0 by default; a stored value (ms, 0-250) overrides it.
  const AV_OFFSET_MS = 0;
  const AV_OFFSET_KEY = 'tsumiki.avOffsetMs';
  let avOffsetMs = AV_OFFSET_MS;
  function loadAvOffset() {
    const v = parseFloat(store.get(AV_OFFSET_KEY));
    avOffsetMs = isFinite(v) ? clamp(v, 0, 250) : AV_OFFSET_MS;
  }
  const mclock = { t: 0, off: 0, audio: false, lastA: -1, staleMs: 0, epoch: null };
  const musicClock = { t: 0, bpm: 0, source: 'frame', step: -1, beat: -1, beatPhase: 0, bar: -1, barPhase: 0, beatsPerBar: 4 };
  const stepT = new Float64Array(STEP_RING), stepD = new Float64Array(STEP_RING), stepN = new Int32Array(STEP_RING), stepAccent = new Float64Array(STEP_RING);
  const mus = { theme: null, step: 0, nextT: -1, head: 0, count: 0, cur: -1, vis: -1, layer: 0, peak: 0, chordDirty: false, padAt: -1, ticks: 0, lastChange: null };

  // Forget the audio anchor: the next live audioTime() sample re-anchors musical time (mclock.t never runs back).
  function unanchorClock() {
    mclock.audio = false;
    mclock.lastA = -1;
    mclock.staleMs = 0;
  }
  // CouchKit.audioEpoch (when present) bumps on pause, resume or an engine restart: re-anchor and drop the steps
  // scheduled against the old timeline so the next one is placed fresh.
  function checkAudioEpoch() {
    if (!hasCK('audioEpoch')) return;
    const e = CouchKit.audioEpoch();
    if (e === mclock.epoch) return;
    if (mclock.epoch !== null) {
      unanchorClock();
      mus.count = 0; mus.cur = -1; mus.nextT = -1;
    }
    mclock.epoch = e;
  }
  function advanceClock(dt) {
    checkAudioEpoch();
    const a = audioClock();
    if (a > 0 && a !== mclock.lastA) { mclock.lastA = a; mclock.staleMs = 0; } else mclock.staleMs += dt;
    const live = a > 0 && mclock.staleMs < 250;
    let next = mclock.t + dt / 1000;
    if (live) {
      if (!mclock.audio) { mclock.audio = true; mclock.off = next - a; }
      const target = a + mclock.off;
      if (Math.abs(target - next) > 0.08) next = target;
      else next += (target - next) * 0.2;
    } else mclock.audio = false;
    if (next > mclock.t) mclock.t = next;
    musicClock.t = mclock.t;
    musicClock.source = mclock.audio ? 'audio' : 'frame';
  }
  // Audio-clock time for musical time T; 0 (= now) when the clock is frame-driven.
  function atT(T) { return mclock.audio ? T - mclock.off : 0; }

  // Leaving or restarting a match: fade out the match's music voices (pad tails would ring into the title) and
  // drop the clock anchor. Without cancelVoices the tails are short enough to accept.
  function stopMatchMusic() {
    if (typeof CouchKit !== 'undefined' && typeof CouchKit.cancelVoices === 'function') {
      try { CouchKit.cancelVoices('music'); } catch (e) { /* best-effort */ }
    }
    unanchorClock();
    resetMusic();
  }
  function resetMusic() {
    mus.theme = null; mus.step = 0; mus.nextT = -1; mus.head = 0; mus.count = 0; mus.cur = -1;
    mus.vis = -1;
    mus.layer = 0; mus.peak = 0; mus.chordDirty = false; mus.padAt = -1; mus.lastChange = null;
    hm.key = 0; hm.ci = 0; hm.sus = false;
    musicClock.step = -1; musicClock.beat = -1; musicClock.bar = -1; musicClock.beatPhase = 0; musicClock.barPhase = 0;
  }

  // ---------- Song: tempo and texture per mode ----------
  const SONG = {
    'Relax': { bpm: 70, kick: false, hat: 0, thin: false },
    'Marathon': { bpm: 92, kick: true, hat: 1, thin: false },
    'Sprint 40L': { bpm: 132, kick: true, hat: 1, thin: true },
    'Ultra 2m': { bpm: 124, kick: true, hat: 2, thin: false },
    'Versus': { bpm: 112, kick: true, hat: 1, thin: true },
    'Classic': { bpm: 150, kick: false, hat: 1, thin: false },
  };
  const ARP = [0, 2, 4, 1, 3, 2, 4, 1];
  const CHIP_ARP = [0, 2, 1, 3, 4, 3, 2, 1];
  function songBpm(sp) {
    let bpm = sp.bpm;
    const p0 = players[0];
    if (match && match.mode === MODE.MARATHON && p0) bpm = Math.min(140, bpm + Math.max(0, p0.level - 1) * 4);
    if (match && match.mode === MODE.ULTRA && p0 && ULTRA_MS - p0.time < 10000) bpm += 16;
    if (!gentle()) bpm += [0, 0, 3, 4][mus.layer];
    return bpm;
  }

  // Height layers switch on half-bar lines. Rising past Mid suspends the chord; falling back below High resolves
  // it, and a full recovery from Critical to Low lifts the key a whole step.
  function applyLayer(T) {
    const nl = heightState.layer, ol = mus.layer;
    if (nl === ol) return;
    mus.layer = nl;
    audioStats.layerChanges++;
    mus.lastChange = { from: ol, to: nl, step: mus.step };
    hm.sus = nl >= 2;
    mus.chordDirty = true;
    if (nl > mus.peak) mus.peak = nl;
    if (nl < ol) {
      const depth = mus.peak - nl;
      const modulate = mus.peak === 3 && nl === 0;
      if (modulate) { hm.key = hm.key + 2 > 6 ? hm.key - 10 : hm.key + 2; audioStats.modulations++; }
      if ((ol >= 2 && nl < 2) || modulate) {
        if (musicTheme()) sfx.resolve(depth, atT(T));
        recoveryRipple(depth, T);
      }
    }
    if (nl === 0) mus.peak = 0;
  }

  // The resolve's visual twin: a soft mint ripple climbing the strings from the floor, landing on the same
  // half-bar line as the chord (plus the A/V offset). Plays with music Off too.
  function recoveryRipple(depth, T) {
    const d = clamp(depth, 1, 3);
    const wait = Math.max(0, (T - mclock.t) * 1000) + avOffsetMs;
    later(wait, function () { if (phase === 'play') rippleStrings(1.2 + d * 0.9, MINT, 360 + d * 80, 26 - d * 4); });
  }

  function padEvery(stepS) {
    let best = 2;
    for (let k = 4; k <= 8; k *= 2) if (Math.abs(k * stepS - 1.5) < Math.abs(best * stepS - 1.5)) best = k;
    return best;
  }

  function playStep(n, sp, stepS, T) {
    const b8 = n & 7;
    if ((b8 & 3) === 0) applyLayer(T);
    const L = mus.layer, soft = gentle(), at = atT(T), ms = stepS * 1000;
    const p0 = players[0];
    const inDanger = p0 && p0.alive && !p0.cpu && L >= 2;
    let accent = 0;
    if (inDanger && (b8 === 0 || b8 === 1 || (L === 3 && (b8 === 4 || b8 === 5)))) {
      sfx.danger(at, (b8 & 1) === 1, soft);
      if ((b8 & 1) === 0) accent = 1;
    }
    const rival = match && match.versus ? heightState.rivalLayer : -1;
    if (rival >= 2 && (b8 === 6 || b8 === 7)) synth.tone(b8 === 7 ? 50 : 58, 150, 0, b8 === 7 ? 0.05 : 0.07, 36, at);
    const theme = musicTheme();
    mus.theme = theme;
    if (!theme) return accent;
    const tones = chordTones(), root = chordRoot(), key = 50 + hm.key;
    const tr = MUSIC_TRIM * (soft ? 0.8 : 1) * (match && match.versus ? 0.8 : 1);

    if (theme === THEME.RETRO) {
      synth.tone(midiHz(L >= 2 ? key - 12 : root - 12 + (n & 1 ? 12 : 0)), ms * 0.8, 1, 0.06 * HOT * tr, 0, at, 2, 15, 0, 1);
      if (L < 3) {
        synth.tone(midiHz(key + tones[CHIP_ARP[b8]] + 12), ms * 0.55, 1, 0.022 * HOT * tr, 0, at, 2, 15, 0, 1);
        if (L >= 1) synth.tone(midiHz(key + tones[CHIP_ARP[(b8 + 4) & 7]] + 24), ms * 0.4, 1, 0.014 * HOT * tr, 0, at ? at + stepS / 2 : 0, 2, 15, 0, 1);
      }
      if (!accent && (b8 & 3) === 0) { synth.noise(40, 0.06 * tr, 900, at, 0, 1); accent = 0.7; }
      if ((b8 & 1) === 1 && L < 3) synth.noise(14, 0.018 * tr, 9000, at, 0, 1);
      return accent;
    }

    // Bass: a held root when calm, a 3-3-2 figure at Mid, a pulsing pedal when the stack is High.
    if (L >= 2 && !soft) { if ((b8 & 1) === 0) synth.tone(midiHz(key - 12), ms * 1.6, 0, 0.085 * tr, 0, at, 12, 80, 0, 1); }
    else if (L >= 1) { if (b8 === 0 || b8 === 3 || b8 === 6) synth.tone(midiHz(root - 12 + (b8 === 3 ? 7 : b8 === 6 ? 12 : 0)), ms * (b8 === 0 ? 3 : 2.4), 0, 0.085 * tr, 0, at, 15, 150, 0, 1); }
    else if (b8 === 0) synth.tone(midiHz(root - 12), Math.min(2000, ms * 6), 0, 0.09 * tr, 0, at, 25, 600, 0, 1);

    // Pad: overlapping swells re-voiced every ~1.5 s, or on the next beat after the chord changes.
    const every = padEvery(stepS);
    if (n % every === 0 || (mus.chordDirty && (b8 & 1) === 0)) {
      mus.chordDirty = false;
      const dur = Math.min(2000, every * ms * 1.35);
      const vol = (L === 0 ? 0.013 : 0.014) * tr;
      if (L === 0) {
        synth.tone(midiHz(key + tones[0] - 12), dur, 2, vol, 0, at, dur * 0.35, dur * 0.45, 0, 1);
        synth.tone(midiHz(key + tones[2]), dur, 2, vol, 0, at, dur * 0.35, dur * 0.45, 0, 1);
        synth.tone(midiHz(key + tones[4] + 12), dur, 2, vol, 0, at, dur * 0.35, dur * 0.45, 0, 1);
        synth.tone(midiHz(key + tones[1] + 12), dur, 2, vol, 0, at, dur * 0.35, dur * 0.45, 0, 1);
      } else if (L === 3) {
        synth.tone(midiHz(key + tones[0]), dur, 2, vol, 0, at, dur * 0.35, dur * 0.45, 0, 1);
        synth.tone(midiHz(key + tones[1]), dur, 2, vol, 0, at, dur * 0.35, dur * 0.45, 0, 1);
      } else {
        for (let i = 0; i < tones.length; i++) synth.tone(midiHz(key + tones[i]), dur, 2, vol, 0, at, dur * 0.35, dur * 0.45, 0, 1);
      }
    }
    // Sparkle: a near-empty well lets high pentatonic notes drift in.
    if (L === 0 && heightState.h < 0.08 && (b8 === 0 || b8 === 5)) {
      synth.tone(midiHz(74 + hm.key + PENT[(n * 7) % 5] + 12), 1400, 0, 0.008 * tr, 0, at ? at + 0.04 : 0, 30, 500, 2, 1);
    }
    // Arp: Mid and High pick chord tones on eighths (every other eighth when the mode is thin).
    if ((L === 1 || L === 2) && !(sp.thin && (b8 & 1))) {
      synth.tone(midiHz(key + tones[ARP[b8]] + 12), ms * 1.4, 0, (L === 2 ? 0.013 : 0.016) * tr, 0, at, 4, 120, 3, 1);
    }
    // Critical: a quiet suspended tone shivers on every eighth over the heartbeat.
    if (L === 3 && !soft) synth.tone(midiHz(key + tones[1] + 24), ms * 0.9, 0, 0.006 * tr, 0, at, 6, 60, 2, 1);
    if (sp.kick && !accent && (b8 & 3) === 0 && L < 3) { synth.tone(124, 150, 0, 0.1 * tr, 44, at, 2, 60, 0, 1); accent = 1; }
    if (soft && b8 === 0) accent = Math.max(accent, 0.4);
    if (L < 3) {
      if (sp.hat === 1 && (b8 & 1) === 1) synth.noise(24, 0.015 * tr, 8500, at, 0, 1);
      if (sp.hat === 2) synth.noise(b8 & 1 ? 22 : 14, (b8 & 1 ? 0.019 : 0.01) * tr, 9000, at, 0, 1);
    }
    return accent;
  }

  // Schedules every step due within LOOKAHEAD and moves the beat readout to the step now sounding.
  // Runs every play frame even with music Off, so the danger cue and beat clock keep time.
  function tickMusic(dt) {
    advanceClock(dt);
    if (!match) return;
    const sp = SONG[match.mode] || SONG['Marathon'];
    const bpm = songBpm(sp);
    const stepS = 60 / bpm / 2;
    if (mus.nextT < 0 || mus.nextT < mclock.t - 0.05) mus.nextT = mclock.t + 0.03;
    let guard = 0;
    // With a live audio clock steps go out LOOKAHEAD early at exact frames; on the frame clock they play
    // immediately, so they are submitted only once due.
    const ahead = mclock.audio ? LOOKAHEAD : 0;
    while (mus.nextT <= mclock.t + ahead && guard++ < 4) {
      const accent = playStep(mus.step, sp, stepS, mus.nextT);
      const i = mus.head;
      stepT[i] = mus.nextT; stepD[i] = stepS; stepN[i] = mus.step; stepAccent[i] = accent;
      mus.head = (i + 1) % STEP_RING;
      if (mus.count < STEP_RING) mus.count++;
      mus.nextT += stepS;
      mus.step++;
      mus.ticks++;
    }
    musicClock.bpm = bpm;
    let cur = mus.cur;
    for (let k = mus.count; k > 0; k--) {
      const i = (mus.head - k + STEP_RING) % STEP_RING;
      if (stepT[i] <= mclock.t && (cur < 0 || stepN[i] > stepN[cur])) cur = i;
      if (stepN[i] > mus.vis && stepT[i] + avOffsetMs / 1000 <= mclock.t) {
        mus.vis = stepN[i];
        if (stepAccent[i] > heightState.beat) heightState.beat = stepAccent[i];
      }
    }
    mus.cur = cur;
    if (cur < 0) return;
    const n = stepN[cur];
    const frac = clamp((mclock.t - stepT[cur]) / stepD[cur], 0, 0.9999);
    musicClock.step = n;
    musicClock.beat = n >> 1;
    musicClock.beatPhase = ((n & 1) + frac) / 2;
    musicClock.bar = n >> 3;
    musicClock.barPhase = ((n & 7) + frac) / 8;
  }

  function loadMusic() {
    const v = store.get(MUSIC_KEY);
    musicPref = MUSIC_OPTIONS.indexOf(v) >= 0 ? v : MUSIC.AUTO;
  }
  function setMusic(v) {
    if (MUSIC_OPTIONS.indexOf(v) < 0 || v === musicPref) return;
    musicPref = v;
    store.set(MUSIC_KEY, v);
  }
  function cycleMusic(dir) {
    const i = MUSIC_OPTIONS.indexOf(musicPref);
    setMusic(MUSIC_OPTIONS[(i + dir + MUSIC_OPTIONS.length) % MUSIC_OPTIONS.length]);
    previewMusic();
  }
  // A one-shot rolled chord so a change made in Pause is heard right away.
  function previewMusic() {
    const theme = musicTheme();
    if (!theme) return;
    const t0 = audioSoon(0), tones = chordTones(), key = 50 + hm.key, retro = theme === THEME.RETRO;
    synth.tone(midiHz(chordRoot() - 12), retro ? 160 : 900, retro ? 1 : 0, (retro ? 0.11 * HOT : 0.09) * MUSIC_TRIM, 0, t0, 10, 300, 2, 1);
    for (let i = 0; i < 4; i++) synth.tone(midiHz(key + tones[i] + 12), retro ? 140 : 900, retro ? 1 : 0, (retro ? 0.065 * HOT : 0.03) * MUSIC_TRIM, 0, t0 ? t0 + i * 0.04 : 0, 6, 300, 2, 1);
  }

  function haptic(kind) { if (hasCK('haptic')) CouchKit.haptic(kind); }

  // ---------- Cached sprites ----------
  const spriteCache = Object.create(null);
  function cached(key, w, h, paint) {
    let c = spriteCache[key];
    if (!c) {
      c = makeCanvas(Math.max(1, w), Math.max(1, h));
      paint(c.getContext('2d'), c.width, c.height);
      spriteCache[key] = c;
    }
    return c;
  }
  // Matte cell: flat piece hue, a soft top light, and the piece's shape mark (mirror pairs share a mirrored mark).
  function paintMatte(g, s, ci) {
    g.imageSmoothingEnabled = true;
    const col = CELL_COLOR[ci] || CELL_COLOR[GARBAGE];
    const i = Math.max(1, Math.round(s * 0.04)), r = s * 0.17;
    rr(g, i, i, s - 2 * i, s - 2 * i, r);
    g.fillStyle = col;
    g.fill();
    g.save();
    rr(g, i, i, s - 2 * i, s - 2 * i, r);
    g.clip();
    const gr = g.createLinearGradient(0, 0, 0, s);
    gr.addColorStop(0, 'rgba(255,255,255,0.20)');
    gr.addColorStop(0.32, 'rgba(255,255,255,0)');
    gr.addColorStop(0.62, 'rgba(0,0,0,0)');
    gr.addColorStop(1, 'rgba(30,12,30,0.20)');
    g.fillStyle = gr;
    g.fillRect(0, 0, s, s);
    g.fillStyle = 'rgba(255,255,255,0.38)';
    g.fillRect(0, i, s, Math.max(1, s * 0.06));
    g.restore();
    const m = CELL_MARK[ci] || 'garbage';
    const q = function (v) { return v * s; };
    g.strokeStyle = g.fillStyle = 'rgba(26,16,30,0.30)';
    g.lineWidth = Math.max(1.5, s * 0.075);
    g.lineCap = 'round';
    g.lineJoin = 'round';
    g.beginPath();
    if (m === 'line') { g.moveTo(q(0.3), q(0.5)); g.lineTo(q(0.7), q(0.5)); g.stroke(); }
    else if (m === 'ring') { g.arc(q(0.5), q(0.5), q(0.15), 0, Math.PI * 2); g.stroke(); }
    else if (m === 'dot') { g.arc(q(0.5), q(0.5), q(0.095), 0, Math.PI * 2); g.fill(); }
    else if (m === 'slash') { g.moveTo(q(0.35), q(0.65)); g.lineTo(q(0.65), q(0.35)); g.stroke(); }
    else if (m === 'back') { g.moveTo(q(0.35), q(0.35)); g.lineTo(q(0.65), q(0.65)); g.stroke(); }
    else if (m === 'cornerL') { g.moveTo(q(0.34), q(0.64)); g.lineTo(q(0.34), q(0.36)); g.lineTo(q(0.62), q(0.36)); g.stroke(); }
    else if (m === 'cornerR') { g.moveTo(q(0.66), q(0.64)); g.lineTo(q(0.66), q(0.36)); g.lineTo(q(0.38), q(0.36)); g.stroke(); }
    else {
      g.strokeStyle = 'rgba(239,228,204,0.12)';
      g.moveTo(q(0.25), q(0.55));
      g.quadraticCurveTo(q(0.38), q(0.4), q(0.5), q(0.55));
      g.quadraticCurveTo(q(0.62), q(0.7), q(0.75), q(0.55));
      g.stroke();
    }
  }
  function paintGhostCell(g, s, ci) {
    g.imageSmoothingEnabled = true;
    const col = CELL_COLOR[ci];
    const i = Math.max(1, s * 0.08);
    rr(g, i, i, s - 2 * i, s - 2 * i, s * 0.16);
    g.fillStyle = rgba(col, 0.16);
    g.fill();
    g.strokeStyle = rgba(col, 0.8);
    g.lineWidth = Math.max(2, s * 0.07);
    g.stroke();
  }
  // Classic pixel cell on an 8x8 grid: a 7x7 flat tile in the level's brand pair, a lit top row, a shaded
  // bottom row, and the same shape mark drawn in pixels.
  function paintPixel(g, s, ci, pal) {
    g.imageSmoothingEnabled = false;
    const px = function (i) { return Math.round((i * s) / 8); };
    const grp = CLASSIC_GROUP[ci] === undefined ? 3 : CLASSIC_GROUP[ci];
    const fill = grp === 3 ? CELL_COLOR[GARBAGE] : grp === 2 ? pal[1] : pal[0];
    g.fillStyle = fill;
    g.fillRect(0, 0, px(7), px(7));
    g.fillStyle = mix(fill, '#ffffff', 0.3);
    g.fillRect(0, 0, px(7), px(1));
    g.fillStyle = mix(fill, GROUND_INK, 0.32);
    g.fillRect(0, px(6), px(7), px(7) - px(6));
    const dots = PIXEL_MARK[CELL_MARK[ci] || 'garbage'];
    g.fillStyle = grp === 0 ? INK : grp === 3 ? 'rgba(239,228,204,0.16)' : 'rgba(26,16,30,0.42)';
    for (let k = 0; k < dots.length; k++) {
      const x = dots[k][0], y = dots[k][1];
      g.fillRect(px(x), px(y), px(x + 1) - px(x), px(y + 1) - px(y));
    }
  }
  function matteSprite(ci, s) {
    return cached('m' + ci + '_' + s, s, s, function (g) { paintMatte(g, s, ci); });
  }
  function ghostCellSprite(ci, s) {
    return cached('g' + ci + '_' + s, s, s, function (g) { paintGhostCell(g, s, ci); });
  }
  function classicPal(level) { return CLASSIC_PAL[((level % CLASSIC_PAL.length) + CLASSIC_PAL.length) % CLASSIC_PAL.length]; }
  function pixelSprite(ci, s, level) {
    const pi = ((level % CLASSIC_PAL.length) + CLASSIC_PAL.length) % CLASSIC_PAL.length;
    return cached('px' + pi + '_' + ci + '_' + s, s, s, function (g) { paintPixel(g, s, ci, CLASSIC_PAL[pi]); });
  }
  // A bone-white cell face for lock flashes, the clear sweep and the lock-delay pulse.
  function flashSprite(s, pixel) {
    return cached('f' + (pixel ? 'p' : 'm') + s, s, s, function (g) {
      g.fillStyle = '#fff8ea';
      if (pixel) { g.fillRect(0, 0, Math.round(s * 7 / 8), Math.round(s * 7 / 8)); return; }
      g.imageSmoothingEnabled = true;
      rr(g, 1, 1, s - 2, s - 2, s * 0.17);
      g.fill();
    });
  }
  function cellSprite(p, ci, s) {
    return p.classic ? pixelSprite(ci, s, p.level) : matteSprite(ci, s);
  }
  function drawPreview(g, p, type, cx, cy, s, alpha) {
    const bd = p.classic ? CLASSIC_ROT_BOUNDS[type] : BOUNDS[type];
    const cells = p.classic ? CLASSIC_ROT[type][CLASSIC_ROT_SPAWN[type]] : SHAPES[type][0];
    const ox = Math.round(cx - (bd.w * s) / 2 - bd.minX * s);
    const oy = Math.round(cy - (bd.h * s) / 2 - bd.minY * s);
    const spr = cellSprite(p, TYPE_CI[type], s);
    if (alpha < 1) g.globalAlpha = alpha;
    for (let i = 0; i < 4; i++) g.drawImage(spr, ox + cells[i][0] * s, oy + cells[i][1] * s);
    if (alpha < 1) g.globalAlpha = 1;
  }

  // ---------- Layouts ----------
  // A well (origin + cell), its string span [xa, xb], and the HUD columns hanging off its rails: lx is
  // right-aligned, rx left-aligned. String r sits at rowY(L, r); HUD labels and values ride those strings.
  const SOLO = { cell: 29, wx: 495, wy: 70, span: [320, 960], lx: 457, rx: 823, qr: 96 };
  const CLASSIC = Object.assign({}, SOLO);
  const FOCUS_SOLO = { cell: 32, wx: 480, wy: 40, focus: true, span: [330, 950], lx: 440, rx: 840, qr: 72 };
  const FOCUS_CLASSIC = Object.assign({}, FOCUS_SOLO);
  // Versus: one set of strings spans both wells.
  function duoLayout(side) {
    const wx = side === 0 ? 244 : 776;
    return { cell: 26, wx: wx, wy: 104, span: [120, 1160], lx: wx - 30, rx: wx + 290, meterX: wx - 12, qr: 72 };
  }
  function rowY(L, r) { return L.wy + (r - HIDDEN + 0.5) * L.cell; }

  // ---------- Input ----------
  const keyHeld = Object.create(null);
  const keyEdges = [];
  const KEY_PLAY_EDGE = {
    ArrowUp: 'cw', KeyX: 'cw', Enter: 'cw',
    KeyZ: 'ccw', ControlLeft: 'ccw', ControlRight: 'ccw',
    KeyC: 'hold', ShiftLeft: 'hold', ShiftRight: 'hold',
    Space: 'hard',
  };
  const KEY_NAV = {
    ArrowUp: 'up', KeyW: 'up', ArrowDown: 'down', KeyS: 'down',
    ArrowLeft: 'left', KeyA: 'left', ArrowRight: 'right', KeyD: 'right',
    Enter: 'select', Space: 'select', Escape: 'back', Backspace: 'back',
  };
  const KEY_GAME = Object.assign(Object.create(null), KEY_PLAY_EDGE, KEY_NAV, { KeyP: 'pause', KeyF: 'focus' });
  function isControlFocused() {
    if (typeof document === 'undefined') return false;
    const active = document.activeElement;
    return !!(active && active !== canvas && active !== document.body && active !== document.documentElement);
  }
  function clearHeldKeys() {
    for (const k in keyHeld) keyHeld[k] = false;
    keyEdges.length = 0;
  }
  window.addEventListener('keydown', function (e) {
    if (!e || !e.code || !KEY_GAME[e.code]) return;
    if (e.metaKey || e.altKey) return;
    if (e.ctrlKey && e.code !== 'ControlLeft' && e.code !== 'ControlRight') return;
    if (isControlFocused()) return;
    if (e.preventDefault) e.preventDefault();
    if (e.repeat || keyHeld[e.code]) return;
    keyHeld[e.code] = true;
    keyEdges.push(e.code);
    inputKind = 'key';
  });
  window.addEventListener('keyup', function (e) {
    if (!e || !e.code) return;
    keyHeld[e.code] = false;
  });
  window.addEventListener('blur', clearHeldKeys);
  if (canvas && typeof canvas.addEventListener === 'function') {
    canvas.addEventListener('blur', clearHeldKeys);
  }
  if (typeof document !== 'undefined' && typeof document.addEventListener === 'function') {
    document.addEventListener('visibilitychange', function () {
      if (document.hidden) clearHeldKeys();
    });
  }
  const nav = { up: false, down: false, left: false, right: false, select: false, back: false, pause: false, focus: false };
  const padPrev = Object.create(null);
  const padState = Object.create(null);
  let lastPads = [];
  function padStateFor(id) {
    return padState[id] || (padState[id] = { navX: 0, navY: 0, h: 0, soft: false, armed: true, lastHorizAt: -1e9, siriDropAt: -1e9, siriSoftUntil: -1e9 });
  }
  function anyEdge(edge, list) {
    for (let i = 0; i < list.length; i++) if (edge(list[i])) return true;
    return false;
  }

  function newCtl() {
    return { left: false, right: false, soft: false, cw: false, ccw: false, hold: false, hard: false, tapL: false, tapR: false, moveKind: '', rotKind: '', holdKind: '', dropKind: '' };
  }
  function ctlBits(c) {
    return (c.left ? 1 : 0) | (c.right ? 2 : 0) | (c.soft ? 4 : 0) | (c.cw ? 8 : 0) | (c.ccw ? 16 : 0) | (c.hold ? 32 : 0) | (c.hard ? 64 : 0) | (c.tapL ? 128 : 0) | (c.tapR ? 256 : 0);
  }
  function resetCtl(c) {
    c.left = c.right = c.soft = c.cw = c.ccw = c.hold = c.hard = c.tapL = c.tapR = false;
    c.moveKind = c.rotKind = c.holdKind = c.dropKind = '';
  }
  // Credits each action a source newly set this frame to that source's controller kind (first source wins).
  const CTL_MOVE = 1 | 2 | 128 | 256, CTL_ROT = 8 | 16, CTL_HOLD = 32, CTL_DROP = 64;
  function tagCtl(c, before, kind) {
    const added = ctlBits(c) & ~before;
    if (added & CTL_MOVE && !c.moveKind) c.moveKind = kind;
    if (added & CTL_ROT && !c.rotKind) c.rotKind = kind;
    if (added & CTL_HOLD && !c.holdKind) c.holdKind = kind;
    if (added & CTL_DROP && !c.dropKind) c.dropKind = kind;
  }

  // ---------- State ----------
  let phase = 'lobby'; // lobby | countdown | play | paused | over
  let lobby = null;
  let lobbyFocus = 'start'; // 'start' or a visible setting key
  let focusMode = false;
  let match = null;
  let players = [];
  let bg = null;
  let bgKey = '';
  let padUrlText = '';
  let clock = 0;
  let frameNo = 0;
  let lastNow = -1;
  const bests = { 'Marathon': 0, 'Sprint 40L': 0, 'Ultra 2m': 0, 'Classic': 0 };

  // ---------- Strings: one per row, plucked by locks, rung by clears ----------
  const strings = [];
  for (let r = 0; r < ROWS; r++) strings.push({ a: 0, age: 1e5, tau: 300, col: null, k: 1, jit: 0, pulse: null });
  const stringFx = { sag: 0, sagT: -1 };
  function pluck(r, a, col, tau, k, jit) {
    const s = strings[r];
    if (!s || r < HIDDEN) return;
    if (a < s.a * Math.exp(-s.age / s.tau) * 0.8) return;
    s.a = a; s.age = 0; s.tau = tau || 320; s.col = col || null; s.k = k || 1; s.jit = jit || 0;
  }
  function rippleStrings(amp, col, tau, gap) {
    for (let r = ROWS - 1; r >= HIDDEN; r--) {
      const row = r;
      later((ROWS - 1 - r) * gap, function () { pluck(row, amp, col, tau); });
    }
  }
  function resetStrings() {
    for (const s of strings) { s.a = 0; s.age = 1e5; s.pulse = null; }
    stringFx.sag = 0;
    stringFx.sagT = -1;
    freeCanvas(sagLayer);
    sagLayer = null;
  }

  // ---------- Height signal ----------
  // rawHeight = 72% tallest column + 28% average, out of 18 rows, smoothed; layers switch with hysteresis.
  // heightState mirrors the first board each frame so audio can follow the stack without reading the grid.
  const LAYER_NAMES = ['Low', 'Mid', 'High', 'Critical'];
  const LAYER_UP = [0.30, 0.60, 0.80];
  const LAYER_DOWN = [0.22, 0.45, 0.70];
  const LAYER_DANGER = [0, 0.1, 0.55, 1];
  const heightState = { raw: 0, h: 0, layer: 0, name: 'Low', peak: 0, danger: 0, changedAt: 0, rivalLayer: -1, beat: 0 };
  function rawHeight(p) {
    let mx = 0, sum = 0;
    for (let c = 0; c < COLS; c++) {
      let h = 0;
      for (let r = HIDDEN; r < ROWS; r++) if (p.grid[r][c] !== 0) { h = ROWS - r; break; }
      if (h > mx) mx = h;
      sum += h;
    }
    return clamp((0.72 * mx + 0.28 * sum / COLS) / 18, 0, 1);
  }
  // The entry zone is the top rows where a spawning piece appears. Any stack cell there means the next piece may not fit.
  const WARN_ROWS = 5;
  function entryBlocked(p) {
    for (let r = HIDDEN; r < HIDDEN + WARN_ROWS; r++) {
      const row = p.grid[r];
      for (let c = 0; c < COLS; c++) if (row[c] !== 0) return true;
    }
    return false;
  }
  function stepLayer(cur, h) {
    let L = cur;
    while (L < 3 && h >= LAYER_UP[L]) L++;
    while (L > 0 && h < LAYER_DOWN[L - 1]) L--;
    return L;
  }
  function tickHeight(dt) {
    const gentle = match && match.mode === MODE.RELAX ? 0.6 : 1;
    for (const p of players) {
      const hs = p.hs;
      if (p.alive && !p.done) {
        hs.raw = rawHeight(p);
        hs.h += (hs.raw - hs.h) * Math.min(1, dt / 380);
        hs.layer = stepLayer(hs.layer, hs.h);
      }
      if (p.alive && !p.done) hs.blocked = entryBlocked(p);
      hs.warn = hs.blocked ? Math.min(1, hs.warn + dt / 90) : Math.max(0, hs.warn - dt / 420);
      const tv = p.alive ? LAYER_DANGER[hs.layer] * gentle : 0;
      hs.danger += (tv - hs.danger) * Math.min(1, dt / 260);
    }
    const p0 = players[0];
    if (!p0) return;
    const hs = p0.hs;
    if (hs.layer !== heightState.layer) heightState.changedAt = clock;
    heightState.raw = hs.raw;
    heightState.h = hs.h;
    heightState.layer = hs.layer;
    heightState.name = LAYER_NAMES[hs.layer];
    heightState.danger = hs.danger;
    if (hs.layer > heightState.peak) heightState.peak = hs.layer;
    if (hs.layer === 0) heightState.peak = 0;
    heightState.rivalLayer = players[1] ? players[1].hs.layer : -1;
    heightState.beat *= Math.exp(-dt / 110);
  }
  function resetPresentation() {
    resetStrings();
    resetHeight();
    freeCanvas(overLayer);
    overLayer = null;
    overFor = null;
    freeFreeze();
  }
  function resetHeight() {
    Object.assign(heightState, { raw: 0, h: 0, layer: 0, name: 'Low', peak: 0, danger: 0, changedAt: 0, rivalLayer: -1, beat: 0 });
  }

  function loadFocus() { focusMode = store.get(FOCUS_KEY) === '1'; }

  // First-round hints: the left margin names each action for the controller in the player's hands and retires
  // a row once that action has been performed. Pause shows every row again.
  const HINT_ACTIONS = ['move', 'rot', 'hold', 'drop'];
  const HINT_TEXT = {
    pad: { move: ['Move', 'D-pad or left stick'], rot: ['Rotate', 'A  or  B'], hold: ['Hold', 'Y or a bumper'], drop: ['Drop', 'D-pad up'] },
    siri: { move: ['Move', 'Swipe left or right'], rot: ['Rotate', 'Click'], hold: ['Hold', 'Swipe up'], drop: ['Drop', 'Swipe down'] },
    phone: { move: ['Move', 'Phone D-pad'], rot: ['Rotate', 'Rotate buttons'], hold: ['Hold', 'HOLD button'], drop: ['Drop', 'DROP button'] },
    key: { move: ['Move', 'Left and right arrows'], rot: ['Rotate', 'Up arrow or X'], hold: ['Hold', 'C or Shift'], drop: ['Drop', 'Space'] },
  };
  let inputKind = 'pad';
  const VIRTUAL_KEYBOARD_PAD = 'Mac Keyboard';
  // Seed the hint set from the seat that starts the match: a phone Start arrives as a lobby message, not a button.
  function kindForSlot(slot) {
    for (let i = 0; i < lastPads.length; i++) {
      const gp = lastPads[i];
      if (!gp || !gp.connected || gp.index !== slot) continue;
      if (gp.remote) return 'phone';
      if (gp.id === VIRTUAL_KEYBOARD_PAD) return 'key';
      return gp.isMicroGamepad || gp.style === 'siri' ? 'siri' : 'pad';
    }
    return '';
  }
  function seedInputKind(humans) {
    let first = '';
    for (const s of humans) {
      const k = kindForSlot(s.slot);
      if (!k) continue;
      if (k === inputKind) return;
      if (!first || (first === 'siri' && k !== 'siri')) first = k;
    }
    if (first) inputKind = first;
  }
  const hintDone = {};
  function loadHints() {
    try {
      const o = JSON.parse(store.get(HINTS_KEY) || '{}');
      for (const k in HINT_TEXT) { const d = o && o[k]; hintDone[k] = {}; for (const a of HINT_ACTIONS) if (d && d[a]) hintDone[k][a] = -1e9; }
    } catch (e) { for (const k in HINT_TEXT) hintDone[k] = {}; }
  }
  // Called where an action actually takes effect, with the controller kind that issued it.
  function noteHint(p, action, kind) {
    if (p.idx !== 0 || p.cpu || !match || match.versus || p.classic) return;
    const k = kind || inputKind, d = hintDone[k] || (hintDone[k] = {});
    if (d[action] !== undefined) return;
    d[action] = clock;
    const o = {};
    for (const k in hintDone) { o[k] = {}; for (const a of HINT_ACTIONS) if (hintDone[k][a] !== undefined) o[k][a] = 1; }
    store.set(HINTS_KEY, JSON.stringify(o));
  }
  function renderHints() {
    if (!match || match.versus || match.classic || (phase !== 'play' && phase !== 'countdown' && phase !== 'paused')) return;
    const p = players[0];
    if (!p || p.L.focus) return;
    const d = hintDone[inputKind] || {}, txt = HINT_TEXT[inputKind], all = phase === 'paused';
    let y = 176, shown = 0;
    ctx.textAlign = 'left';
    ctx.textBaseline = 'alphabetic';
    for (const a of HINT_ACTIONS) {
      const at = d[a];
      const fade = all || at === undefined ? 1 : 1 - clamp((clock - at - 500) / 700, 0, 1);
      if (fade <= 0.01) continue;
      if (!shown) { ctx.globalAlpha = 1; ctx.font = FACE.label(18); ctx.fillStyle = INK_DIM; ctx.fillText('Controls', 48, y - 34); }
      ctx.globalAlpha = fade;
      ctx.font = FACE.display(26);
      ctx.fillStyle = at !== undefined ? MINT : INK;
      ctx.fillText((at !== undefined && !all ? '\u2713 ' : '') + txt[a][0], 48, y);
      ctx.font = FACE.body(18);
      ctx.fillStyle = INK_DIM;
      ctx.fillText(txt[a][1], 48, y + 24);
      y += 64;
      shown++;
    }
    ctx.globalAlpha = 1;
  }
  function loadBests() {
    for (const m in BEST_KEYS) {
      const v = parseInt(store.get(BEST_KEYS[m]) || '0', 10);
      bests[m] = v > 0 ? v : 0;
    }
  }

  // ---------- Player ----------
  function emptyRow() { return new Array(COLS).fill(0); }
  function emptyGrid() {
    const g = [];
    for (let r = 0; r < ROWS; r++) g.push(emptyRow());
    return g;
  }
  function makePlayer(idx, opts) {
    const cell = opts.layout.cell;
    return {
      idx: idx,
      name: opts.name,
      color: opts.color,
      slot: opts.slot,
      cpu: opts.cpu || null,
      L: opts.layout,
      grid: emptyGrid(),
      rng: mulberry32(opts.seed),
      bag: [],
      queue: [],
      active: null,
      hold: null,
      holdUsed: false,
      score: 0,
      shownScore: 0,
      lines: 0,
      startLevel: opts.level,
      level: opts.level,
      combo: -1,
      b2b: -1,
      time: 0,
      alive: true,
      done: false,
      lockT: 0,
      lockResets: 0,
      lowestY: 0,
      gAcc: 0,
      lastRot: false,
      lastKick: -1,
      dasDir: 0,
      dasT: 0,
      arrAcc: 0,
      lastDir: 0,
      heldL: false,
      heldR: false,
      clearFx: null,
      lockFlash: null,
      trails: [],
      callouts: [],
      shakeT: 0,
      shakeDur: 1,
      shakeMag: 0,
      shakeDown: true,
      incoming: [],
      sent: 0,
      deadT: 0,
      queueAnim: 0,
      holdAnim: 0,
      stats: { pieces: 0, quads: 0, tspins: 0, maxCombo: 0, pcs: 0 },
      stackCanvas: makeCanvas(COLS * cell, VIS * cell),
      stackDirty: true,
      hs: { raw: 0, h: 0, layer: 0, danger: 0, warn: 0, blocked: false },
      drop: new Array(ROWS).fill(0),
      dropOn: false,
      sway: 0,
      bloom: 0,
      echo: null,
      meterPop: 0,
      lastHard: false,
      ai: null,
      ctl: newCtl(),
      irs: 0,
      ihs: false,
      irsKind: '',
      ihsKind: '',
      moveSfxAt: -1000,
      result: '',
      classic: !!opts.classic,
      classicState: opts.classic ? newClassicState() : null,
    };
  }

  // Frame counters for the Classic engine; every timing here is an integer count of 60 Hz frames.
  function newClassicState() {
    return {
      acc: 0,           // ms banked toward the next 60 Hz frame
      frames: 0,
      state: 'are',     // fall | are | clear
      t: 0,             // frames left in ARE or the line-clear wipe
      areAfter: 0,      // ARE to run once the wipe ends
      fall: 0,          // fallTimer
      soft: 0,          // autorepeatY (0 idle, 1-2 soft-dropping)
      das: 0,           // autorepeatX; 16 = fully charged
      prevL: false, prevR: false, prevD: false,
      prev: -1,         // last randomizer index for the reroll rule
      drought: 0,
      quadLines: 0,
      softRows: 0,
      lastAre: 0,
      counts: { T: 0, J: 0, Z: 0, O: 0, S: 0, L: 0, I: 0 },
    };
  }

  function cellsOf(p, type, rot) {
    return p.classic ? CLASSIC_ROT[type][rot] : SHAPES[type][rot];
  }

  function collides(p, type, rot, x, y) {
    const cells = cellsOf(p, type, rot);
    const g = p.grid;
    for (let i = 0; i < 4; i++) {
      const gx = x + cells[i][0];
      const gy = y + cells[i][1];
      if (gx < 0 || gx >= COLS || gy >= ROWS) return true;
      if (gy >= 0 && g[gy][gx] !== 0) return true;
    }
    return false;
  }
  function grounded(p) {
    const a = p.active;
    return !!a && collides(p, a.type, a.rot, a.x, a.y + 1);
  }
  function ghostY(p) {
    const a = p.active;
    let y = a.y;
    while (!collides(p, a.type, a.rot, a.x, y + 1)) y++;
    return y;
  }
  function occupied(p, x, y) {
    if (x < 0 || x >= COLS || y >= ROWS) return true;
    if (y < 0) return false;
    return p.grid[y][x] !== 0;
  }
  // Classic randomizer: roll 0-7; on 7 or a repeat of the previous roll, reroll once in 0-6 (repeats still slip through).
  function classicRoll(p) {
    let i = Math.floor(p.rng() * 8);
    if (i === 7 || i === p.classicState.prev) i = Math.floor(p.rng() * 7);
    p.classicState.prev = i;
    return CLASSIC_ORDER[i];
  }
  function refillQueue(p) {
    if (p.classic) {
      while (p.queue.length < 2) p.queue.push(classicRoll(p));
      return;
    }
    while (p.queue.length < QUEUE_SHOWN + 1) {
      if (p.bag.length === 0) {
        p.bag = TYPES.slice();
        for (let i = p.bag.length - 1; i > 0; i--) {
          const j = Math.floor(p.rng() * (i + 1));
          const t = p.bag[i]; p.bag[i] = p.bag[j]; p.bag[j] = t;
        }
      }
      p.queue.push(p.bag.pop());
    }
  }
  function gravityMs(level) {
    const l = Math.min(level, 20) - 1;
    return Math.max(1, 1000 * Math.pow(0.8 - l * 0.007, l));
  }

  function spawn(p, fromHold) {
    if (p.classic) { classicSpawn(p); return; }
    refillQueue(p);
    const type = fromHold || p.queue.shift();
    if (!fromHold) p.queueAnim = 1;
    refillQueue(p);
    p.active = { type: type, rot: 0, x: SPAWN_X, y: 0 };
    p.lockT = 0;
    p.lockResets = 0;
    p.gAcc = 0;
    p.lastRot = false;
    p.lastKick = -1;
    if (collides(p, type, 0, SPAWN_X, 0)) {
      topOut(p);
      return;
    }
    if (!collides(p, type, 0, SPAWN_X, 1)) p.active.y = 1;
    p.lowestY = p.active.y;
    if (!p.cpu && p.hs.layer === 3) { pluck(HIDDEN, 1.6, CORAL, 300, 1, 1); pluck(HIDDEN + 1, 1.2, CORAL, 300, 1, 1); }
    if (!fromHold) p.holdUsed = false;
    if (p.cpu) planCPU(p);
    else if (!fromHold) applyBufferedInput(p);
  }

  // IRS / IHS: rotate or hold pressed while no piece was in play (line clear, countdown) fires on spawn.
  function bufferInput(p, c) {
    if (p.cpu || p.classic) return;
    if (c.hold) { p.ihs = true; p.ihsKind = c.holdKind; }
    if (c.cw) { p.irs = 1; p.irsKind = c.rotKind; }
    if (c.ccw) { p.irs = -1; p.irsKind = c.rotKind; }
  }
  function applyBufferedInput(p) {
    if (p.ihs) { p.ihs = false; if (doHold(p)) noteHint(p, 'hold', p.ihsKind); }
    if (p.irs && p.active) { const dir = p.irs; p.irs = 0; if (tryRotate(p, dir)) noteHint(p, 'rot', p.irsKind); }
  }

  function lockReset(p, wasGrounded) {
    if (wasGrounded && p.lockResets < LOCK_RESETS) {
      p.lockT = 0;
      p.lockResets++;
    }
  }
  function noteLowest(p) {
    if (p.active.y > p.lowestY) {
      p.lowestY = p.active.y;
      p.lockResets = 0;
      p.lockT = 0;
    }
  }

  function tryMove(p, dx) {
    const a = p.active;
    if (!a || collides(p, a.type, a.rot, a.x + dx, a.y)) return false;
    const wasGrounded = grounded(p);
    a.x += dx;
    p.lastRot = false;
    lockReset(p, wasGrounded);
    if (clock - p.moveSfxAt > 40) { p.moveSfxAt = clock; if (!p.cpu) sfx.move(p); }
    if (!p.cpu) noteHint(p, 'move', p.ctl.moveKind);
    return true;
  }

  function tryRotate(p, dir) {
    const a = p.active;
    if (!a) return false;
    if (a.type === 'O') { if (!p.cpu) sfx.rotate(dir, p); return true; }
    const from = a.rot;
    const to = (from + dir + 4) % 4;
    const kicks = (a.type === 'I' ? KICKS_I : KICKS_JLSTZ)['' + from + to] || NO_KICK;
    const wasGrounded = grounded(p);
    for (let i = 0; i < kicks.length; i++) {
      const nx = a.x + kicks[i][0];
      const ny = a.y + kicks[i][1];
      if (!collides(p, a.type, to, nx, ny)) {
        a.rot = to;
        a.x = nx;
        a.y = ny;
        p.lastRot = true;
        p.lastKick = i;
        lockReset(p, wasGrounded);
        noteLowest(p);
        if (!p.cpu) sfx.rotate(dir, p);
        return true;
      }
    }
    return false;
  }

  function doHold(p) {
    if (!p.active || p.holdUsed) return false;
    const cur = p.active.type;
    const prev = p.hold;
    p.hold = cur;
    p.holdAnim = 1;
    spawn(p, prev || null);
    p.holdUsed = true;
    if (!p.cpu) { sfx.hold(); }
    return true;
  }

  function tSpinKind(p) {
    const a = p.active;
    if (a.type !== 'T' || !p.lastRot) return 0;
    const cx = a.x + 1, cy = a.y + 1;
    const filled = [];
    let count = 0;
    for (let i = 0; i < 4; i++) {
      const f = occupied(p, cx + T_CORNERS[i][0], cy + T_CORNERS[i][1]);
      filled.push(f);
      if (f) count++;
    }
    if (count < 3) return 0;
    const fr = T_FRONT[a.rot];
    if ((filled[fr[0]] && filled[fr[1]]) || p.lastKick === 4) return 2;
    return 1;
  }

  function hardDrop(p) {
    const a = p.active;
    if (!a) return;
    const y0 = a.y;
    const y1 = ghostY(p);
    const dist = y1 - y0;
    if (dist > 0) p.lastRot = false;
    a.y = y1;
    p.score += dist * 2;
    const cols = Object.create(null);
    const cells = SHAPES[a.type][a.rot];
    for (let i = 0; i < 4; i++) {
      const gx = a.x + cells[i][0];
      const top = y0 + cells[i][1];
      if (cols[gx] === undefined || top < cols[gx]) cols[gx] = top;
    }
    if (dist > 1) {
      for (const k in cols) {
        const gx = +k;
        p.trails.push({ x: gx, top: cols[k], bottom: cols[k] + dist, ci: TYPE_CI[a.type], t: 0, dur: 220 });
      }
    }
    kick(p, dist > 2 ? 4 : 2, 140, true);
    if (!p.cpu) { sfx.hard(); haptic('medium'); }
    p.lastHard = true;
    lockPiece(p);
  }

  function lockPiece(p) {
    const a = p.active;
    const spin = tSpinKind(p);
    const cells = SHAPES[a.type][a.rot];
    const ci = TYPE_CI[a.type];
    let allHidden = true;
    const flash = [];
    for (let i = 0; i < 4; i++) {
      const gx = a.x + cells[i][0];
      const gy = a.y + cells[i][1];
      if (gy >= 0 && gy < ROWS) p.grid[gy][gx] = ci;
      if (gy >= HIDDEN) allHidden = false;
      flash.push([gx, gy]);
    }
    p.lockFlash = { cells: flash, t: 0, dur: 160 };
    p.active = null;
    p.stackDirty = true;
    p.stats.pieces++;
    pluckLock(p, flash, ci, p.lastHard);
    p.lastHard = false;
    if (!p.cpu) sfx.lock(p, flash);
    if (allHidden) { topOut(p); return; }

    const full = [];
    for (let r = 0; r < ROWS; r++) {
      if (p.grid[r].indexOf(0) === -1) full.push(r);
    }
    const n = full.length;
    if (spin) p.stats.tspins++;
    if (n === 0) {
      p.combo = -1;
      if (spin) awardSpinZero(p, spin);
      applyGarbage(p);
      if (p.alive) spawn(p);
      return;
    }
    awardClear(p, n, spin, full);
  }

  function shownLines(p) { return p.lines + (p.clearFx ? p.clearFx.rows.length : 0); }

  function awardSpinZero(p, spin) {
    const pts = (spin === 2 ? TSPIN_SCORE[0] : MINI_SCORE[0]) * p.level;
    p.score += pts;
    p.callouts.length = 0;
    addCallout(p, spin === 2 ? 'T-spin' : 'Mini T-spin', '', 4, 24);
    synth.arp([1568, 2093], 40, 70, 1, 0.05);
  }

  function awardClear(p, n, spin, rows) {
    let base, name, difficult;
    if (spin === 2) {
      base = TSPIN_SCORE[n]; name = 'T-SPIN ' + CLEAR_NAMES[n]; difficult = true;
    } else if (spin === 1) {
      base = MINI_SCORE[Math.min(n, 2)]; name = 'MINI T-SPIN ' + CLEAR_NAMES[n]; difficult = true;
    } else {
      base = LINE_SCORE[n]; name = CLEAR_NAMES[n]; difficult = n === 4;
    }
    let pts = base * p.level;
    let b2bBonus = false;
    if (difficult) {
      if (p.b2b >= 0) { pts = Math.floor(pts * 1.5); b2bBonus = true; }
      p.b2b++;
    } else {
      p.b2b = -1;
    }
    p.combo++;
    if (p.combo > 0) pts += 50 * p.combo * p.level;
    p.stats.maxCombo = Math.max(p.stats.maxCombo, p.combo);
    if (n === 4) p.stats.quads++;

    let remaining = 0;
    for (let r = 0; r < ROWS; r++) {
      if (rows.indexOf(r) !== -1) continue;
      for (let c = 0; c < COLS; c++) if (p.grid[r][c] !== 0) remaining++;
    }
    const perfect = remaining === 0;
    if (perfect) {
      pts += (n === 4 && b2bBonus ? 3200 : PC_SCORE[n]) * p.level;
      p.stats.pcs++;
    }
    p.score += pts;

    // One callout at the cleared rows: the clear's name, then the bonuses on a gold line.
    p.callouts.length = 0;
    const title = spin === 2 ? 'T-spin ' + CALLOUT_COUNT[n] : spin === 1 ? 'Mini T-spin' : CALLOUT_NAME[n] || 'Single';
    const bonus = ['+' + fmtInt(pts), perfect ? 'All clear' : '', b2bBonus ? 'Back to back' : '', p.combo > 0 ? 'Combo ' + (p.combo + 1) : ''].filter(Boolean).join('   ');
    addCallout(p, title, bonus, Math.min.apply(null, rows), n === 4 || spin === 2 ? 46 : n === 1 ? 26 : 30);

    // Versus garbage: cancel incoming first, then send the rest.
    if (match && match.versus) {
      let atk = spin === 2 ? TSPIN_ATTACK[n] : spin === 1 ? MINI_ATTACK[Math.min(n, 2)] : LINE_ATTACK[n];
      if (b2bBonus) atk += 1;
      atk += COMBO_ATTACK[Math.min(p.combo, COMBO_ATTACK.length - 1)];
      if (perfect) atk += 10;
      while (atk > 0 && p.incoming.length) {
        const g = p.incoming[0];
        const use = Math.min(atk, g.n);
        g.n -= use;
        atk -= use;
        if (g.n <= 0) p.incoming.shift();
      }
      if (atk > 0) sendGarbage(p, atk, rows);
    }

    const snap = rows.map(function (r) { return p.grid[r].slice(); });
    p.clearFx = { rows: rows, cells: snap, t: 0, dur: CLEAR_MS, ox: landingColumn(p) };
    p.stackDirty = true;
    ringClear(p, rows, CLEAR_MS);
    if (!p.cpu || (match && !match.versus)) {
      sfx.clear(n, Math.max(0, p.combo), !!spin, p);
      if (b2bBonus) sfx.b2b();
      if (perfect) sfx.perfect();
      haptic(n >= 4 ? 'heavy' : 'success');
    } else {
      sfx.rivalClear(n);
    }
  }

  function finishClear(p) {
    const rows = p.clearFx.rows.slice().sort(function (a, b) { return b - a; });
    noteDrop(p, rows);
    for (let i = 0; i < rows.length; i++) p.grid.splice(rows[i], 1);
    while (p.grid.length < ROWS) p.grid.unshift(emptyRow());
    const n = rows.length;
    p.clearFx = null;
    p.stackDirty = true;
    p.lines += n;
    if (match.mode === MODE.MARATHON) {
      const lv = p.startLevel + Math.floor(p.lines / 10);
      if (lv > p.level) {
        p.level = lv;
        addCallout(p, 'Level ' + lv, '', levelCalloutRow(rows[rows.length - 1], 6), 26);
        rippleStrings(2.2, GOLD, 320, 16);
        sfx.levelUp(p);
      }
    }
    if (match.mode === MODE.SPRINT && p.lines >= SPRINT_LINES) { finishRun(p, 'clear'); return; }
    if (match.mode === MODE.MARATHON && p.lines >= MARATHON_LINES) { finishRun(p, 'clear'); return; }
    spawn(p);
  }

  function sendGarbage(p, n, rows) {
    const opp = players.find(function (q) { return q !== p && q.alive; });
    if (!opp) return;
    p.sent += n;
    opp.incoming.push({ n: n, col: Math.floor(Math.random() * COLS) });
    sendPulse(p, opp, rows || []);
    sfx.send();
  }

  function applyGarbage(p) {
    let budget = MAX_GARBAGE_PER_LOCK;
    let added = 0;
    let overflow = false;
    while (budget > 0 && p.incoming.length) {
      const g = p.incoming[0];
      const take = Math.min(budget, g.n);
      for (let k = 0; k < take; k++) {
        const top = p.grid.shift();
        if (top.some(function (v) { return v !== 0; })) overflow = true;
        const row = new Array(COLS).fill(GARBAGE);
        row[g.col] = 0;
        p.grid.push(row);
      }
      budget -= take;
      added += take;
      g.n -= take;
      if (g.n <= 0) p.incoming.shift();
    }
    if (added > 0) {
      p.stackDirty = true;
      for (let r = 0; r < ROWS; r++) p.drop[r] -= added;
      p.dropOn = true;
      for (let k = 0; k < added; k++) pluck(ROWS - 1 - k, 3.4, GARBAGE_STRING, 520, 1, 1);
      kick(p, 3, 160, true);
      if (!p.cpu || !match.versus) sfx.garbage();
      haptic('impact');
    }
    if (overflow) topOut(p);
  }

  function topOut(p) {
    if (!p.alive) return;
    p.alive = false;
    p.active = null;
    p.deadT = 0;
    p.result = 'TOPPED OUT';
    p.hs.blocked = true;
    p.hs.warn = 1;
    if (match && !match.versus) stringFx.sagT = 0;
    sfx.topOut();
    haptic('error');
    if (!match) return;
    if (match.versus) {
      const alive = players.filter(function (q) { return q.alive; });
      if (alive.length <= 1) {
        match.winner = alive.length ? alive[0] : null;
        if (match.winner) match.winner.result = 'WINNER';
        endMatch(1200);
      }
    } else {
      endMatch(1300);
    }
  }

  function finishRun(p, why) {
    p.done = true;
    p.active = null;
    p.result = why === 'time' ? 'TIME UP' : 'COMPLETE';
    sfx.win();
    haptic('success');
    rippleStrings(2.6, MINT, 420, 22);
    endMatch(900);
  }

  function endMatch(delay) {
    if (match.ending > 0 || phase === 'over') return;
    match.ending = delay;
    const p = players[0];
    match.newBest = false;
    if (!match.versus && BEST_KEYS[match.mode]) {
      const key = BEST_KEYS[match.mode];
      if (match.mode === MODE.SPRINT) {
        if (p.done && (bests[match.mode] === 0 || p.time < bests[match.mode])) {
          bests[match.mode] = Math.round(p.time);
          match.newBest = true;
        }
      } else if (p.score > 0 && p.score > bests[match.mode]) {
        bests[match.mode] = p.score;
        match.newBest = true;
      }
      if (match.newBest) store.set(key, bests[match.mode]);
    }
  }

  // ---------- Classic engine ----------
  // Runs on whole 60 Hz frames in strict classic order: shift, rotate, drop. Inputs pressed during ARE or the
  // line-clear wipe are dropped (no IRS, no buffered taps).
  function classicGravity(level) { return level >= CLASSIC_KILLSCREEN ? 1 : CLASSIC_GRAVITY[Math.max(0, level)]; }
  function classicFirstTransition(start) { return Math.min(start * 10 + 10, Math.max(100, start * 10 - 50)); }
  function classicLevelFor(start, lines) {
    const first = classicFirstTransition(start);
    return lines < first ? start : start + 1 + Math.floor((lines - first) / 10);
  }
  // ARE: 10 frames when the piece locks in the bottom two rows, +2 frames per 4 rows higher (max 18).
  function classicAre(pivotY) {
    const fromBottom = Math.max(0, ROWS - 1 - pivotY);
    return CLASSIC_ARE_BASE + 2 * Math.min(4, Math.floor((fromBottom + 2) / 4));
  }

  function classicSpawn(p) {
    const n = p.classicState;
    refillQueue(p);
    const type = p.queue.shift();
    refillQueue(p);
    p.queueAnim = 1;
    p.active = { type: type, rot: CLASSIC_ROT_SPAWN[type], x: CLASSIC_SPAWN_X, y: HIDDEN };
    p.lockT = 0;
    n.state = 'fall';
    n.t = 0;
    n.fall = 0;
    n.soft = 0;
    n.counts[type]++;
    n.drought = type === 'I' ? 0 : n.drought + 1;
    if (collides(p, type, p.active.rot, p.active.x, p.active.y)) topOut(p);
  }

  function updateClassic(p, dt) {
    const n = p.classicState, c = p.ctl;
    // Latch edges until the next whole frame so a 120 Hz display never drops a tap or rotate.
    if (c.cw) n.qCW = true;
    if (c.ccw) n.qCCW = true;
    if (c.tapL) n.qL = true;
    if (c.tapR) n.qR = true;
    n.acc += dt;
    let ticks = 0;
    while (n.acc >= CLASSIC_FRAME_MS - 0.5 && ticks < CLASSIC_MAX_CATCHUP) {
      n.acc -= CLASSIC_FRAME_MS;
      ticks++;
      classicFrame(p, c);
      if (!p.alive || p.done) break;
    }
    n.acc = clamp(n.acc, -CLASSIC_FRAME_MS, CLASSIC_FRAME_MS);
  }

  function classicFrame(p, c) {
    const n = p.classicState;
    n.frames++;
    const L = c.left || !!n.qL, R = c.right || !!n.qR, D = c.soft;
    const newH = (L && !n.prevL) || (R && !n.prevR);
    const newD = D && !n.prevD;
    const cw = !!n.qCW, ccw = !!n.qCCW;
    n.prevL = L; n.prevR = R; n.prevD = D;
    n.qL = n.qR = n.qCW = n.qCCW = false;
    if (n.state === 'clear') {
      if (p.clearFx) { p.clearFx.f++; p.clearFx.t = p.clearFx.f * CLASSIC_FRAME_MS; }
      if (--n.t <= 0) classicFinishClear(p);
      return;
    }
    if (n.state === 'are') {
      if (--n.t <= 0) classicSpawn(p);
      return;
    }
    if (!p.active) return;
    n.fall++;
    classicShift(p, L, R, D, newH);
    if (cw) classicRotate(p, 1);
    else if (ccw) classicRotate(p, -1);
    classicDrop(p, L || R, D, newD);
  }

  // DAS: a fresh press shifts at once and zeroes the counter; holding counts to 16, shifts, then falls
  // back to 10 (one shift per 6 frames). A blocked shift pins the counter at 16, so the charge carries
  // through ARE into the next piece (wall charge). No shifting while Down is held.
  function classicShift(p, L, R, D, isNew) {
    const n = p.classicState;
    if (D) return;
    if (isNew) n.das = 0;
    else {
      if (!L && !R) return;
      n.das++;
      if (n.das < CLASSIC_DAS) return;
      n.das = CLASSIC_DAS - CLASSIC_DAS_REPEAT;
    }
    const dir = R ? 1 : L ? -1 : 0;
    if (!dir) return;
    const a = p.active;
    if (collides(p, a.type, a.rot, a.x + dir, a.y)) { n.das = CLASSIC_DAS; return; }
    a.x += dir;
    if (clock - p.moveSfxAt > 40) { p.moveSfxAt = clock; sfx.move(p); }
  }

  // Classic rotation: the target state either fits in place or the rotation is refused. No kicks.
  function classicRotate(p, dir) {
    const a = p.active;
    const states = CLASSIC_ROT[a.type].length;
    if (states === 1) return false;
    const to = (a.rot + dir + states) % states;
    if (collides(p, a.type, to, a.x, a.y)) return false;
    a.rot = to;
    sfx.rotate(dir, p);
    return true;
  }

  // Soft drop starts only on a fresh Down with no Left/Right held, then drops a row every 2 frames.
  function classicDrop(p, horiz, D, newD) {
    const n = p.classicState;
    if (n.soft === 0) {
      if (newD && !horiz) n.soft = 1;
    } else if (D && !horiz) {
      n.soft++;
      if (n.soft > CLASSIC_SOFT_FRAMES) { n.soft = 1; classicStep(p, true); return; }
    } else {
      n.soft = 0;
    }
    if (n.fall >= classicGravity(p.level)) classicStep(p, false);
  }

  // Zero lock delay: the drop that finds the floor locks the piece on that same frame.
  function classicStep(p, soft) {
    const n = p.classicState, a = p.active;
    n.fall = 0;
    if (collides(p, a.type, a.rot, a.x, a.y + 1)) { classicLock(p); return; }
    a.y++;
    if (soft) { p.score += 1; n.softRows++; }
  }

  function classicLock(p) {
    const n = p.classicState, a = p.active;
    const cells = CLASSIC_ROT[a.type][a.rot];
    const ci = TYPE_CI[a.type];
    let above = false;
    const flash = [];
    for (let i = 0; i < 4; i++) {
      const gx = a.x + cells[i][0];
      const gy = a.y + cells[i][1];
      if (gy >= 0 && gy < ROWS) p.grid[gy][gx] = ci;
      if (gy < HIDDEN) above = true;
      flash.push([gx, gy]);
    }
    p.lockFlash = { cells: flash, t: 0, dur: 90 };
    p.active = null;
    p.stackDirty = true;
    p.stats.pieces++;
    pluckLock(p, flash, ci, false);
    sfx.lock(p, flash);
    if (above) { topOut(p); return; }
    const are = classicAre(a.y);
    n.lastAre = are;
    const full = [];
    for (let r = 0; r < ROWS; r++) if (p.grid[r].indexOf(0) === -1) full.push(r);
    if (!full.length) {
      n.state = 'are';
      n.t = are;
      return;
    }
    p.clearFx = { rows: full, cells: full.map(function (r) { return p.grid[r].slice(); }), t: 0, dur: CLASSIC_CLEAR_FRAMES * CLASSIC_FRAME_MS, f: 0, n: full.length, classic: true, ox: landingColumn(p) };
    ringClear(p, full, CLASSIC_CLEAR_FRAMES * CLASSIC_FRAME_MS);
    n.state = 'clear';
    n.t = CLASSIC_CLEAR_FRAMES;
    n.areAfter = are;
    sfx.clear(full.length, 0, false, p);
    haptic(full.length >= 4 ? 'heavy' : 'success');
  }

  // Lines, level and score post when the wipe finishes, using the level after the transition (strict classic rules).
  function classicFinishClear(p) {
    const n = p.classicState;
    const rows = p.clearFx.rows.slice().sort(function (a, b) { return b - a; });
    for (let i = 0; i < rows.length; i++) p.grid.splice(rows[i], 1);
    while (p.grid.length < ROWS) p.grid.unshift(emptyRow());
    const cnt = rows.length;
    p.clearFx = null;
    p.stackDirty = true;
    p.lines += cnt;
    const lv = Math.max(p.level, classicLevelFor(p.startLevel, p.lines));
    const leveled = lv > p.level;
    p.level = lv;
    const pts = CLASSIC_LINE_SCORE[cnt] * (p.level + 1);
    p.score += pts;
    if (cnt === 4) { p.stats.quads++; n.quadLines += 4; }
    p.callouts.length = 0;
    const clearRow = rows[rows.length - 1];
    if (CLEAR_NAMES[cnt]) addCallout(p, CLEAR_NAMES[cnt], '+' + pts, clearRow, cnt === 4 ? 46 : cnt === 1 ? 26 : 30);
    if (leveled) {
      addCallout(p, p.level >= CLASSIC_KILLSCREEN ? 'KILLSCREEN' : 'LEVEL ' + p.level, '', levelCalloutRow(clearRow, 8), 26, p.level >= CLASSIC_KILLSCREEN ? CORAL : null);
      rippleStrings(2.2, classicPal(p.level)[0], 320, 16);
      sfx.levelUp(p);
    }
    n.state = 'are';
    n.t = n.areAfter;
  }

  // ---------- CPU rival ----------
  function evalBoard(p, type, rot, x, y) {
    const g = p.grid;
    const cells = SHAPES[type][rot];
    for (let i = 0; i < 4; i++) {
      const gy = y + cells[i][1];
      if (gy >= 0) g[gy][x + cells[i][0]] = 9;
    }
    let lines = 0;
    const full = [];
    for (let r = 0; r < ROWS; r++) {
      const f = g[r].indexOf(0) === -1;
      full.push(f);
      if (f) lines++;
    }
    let agg = 0, holes = 0, bump = 0, prevH = -1, wells = 0;
    for (let c = 0; c < COLS; c++) {
      let h = 0, seen = false, shift = 0;
      for (let r = 0; r < ROWS; r++) {
        if (full[r]) { shift++; continue; }
        if (g[r][c] !== 0) {
          if (!seen) { seen = true; h = ROWS - r - (lines - shift); }
        } else if (seen) holes++;
      }
      agg += h;
      if (prevH >= 0) bump += Math.abs(h - prevH);
      prevH = h;
      if (h > 14) wells += h - 14;
    }
    for (let i = 0; i < 4; i++) {
      const gy = y + cells[i][1];
      if (gy >= 0) g[gy][x + cells[i][0]] = 0;
    }
    return -0.51 * agg + 0.76 * lines - 0.36 * holes * 2.2 - 0.18 * bump - 0.6 * wells;
  }
  function planCPU(p) {
    const a = p.active;
    if (!a) return;
    const opts = [];
    const rots = a.type === 'O' ? 1 : 4;
    for (let rot = 0; rot < rots; rot++) {
      for (let x = -2; x < COLS; x++) {
        if (collides(p, a.type, rot, x, a.y)) continue;
        let y = a.y;
        while (!collides(p, a.type, rot, x, y + 1)) y++;
        opts.push({ rot: rot, x: x, s: evalBoard(p, a.type, rot, x, y) });
      }
    }
    if (!opts.length) { p.ai = null; return; }
    opts.sort(function (m, n) { return n.s - m.s; });
    let pick = opts[0];
    if (p.cpu.error > 0 && Math.random() < p.cpu.error) pick = opts[Math.min(opts.length - 1, 1 + Math.floor(Math.random() * 5))];
    p.ai = { rot: pick.rot, x: pick.x, t: p.cpu.think, tries: 0 };
  }
  function cpuThink(p, dt) {
    const ai = p.ai, a = p.active, c = p.ctl;
    if (!ai || !a) return;
    ai.t -= dt;
    if (ai.t > 0) return;
    ai.t = p.cpu.step;
    ai.tries++;
    if (ai.tries > 14) { c.hard = true; return; }
    if (a.rot !== ai.rot) {
      if ((ai.rot - a.rot + 4) % 4 === 3) c.ccw = true; else c.cw = true;
      return;
    }
    if (a.x < ai.x) { c.tapR = true; return; }
    if (a.x > ai.x) { c.tapL = true; return; }
    if (p.cpu.soft && ai.tries < 12 && !grounded(p)) { c.soft = true; ai.t = 16; return; }
    c.hard = true;
  }

  // ---------- FX ----------
  const CALLOUT_NAME = ['', '', 'Double', 'Triple', 'Quad'];
  const CALLOUT_COUNT = ['', 'single', 'double', 'triple'];
  function kick(p, mag, dur, down) {
    if (mag < p.shakeMag * (p.shakeT / p.shakeDur)) return;
    p.shakeMag = mag;
    p.shakeDur = dur;
    p.shakeT = dur;
    p.shakeDown = down;
  }
  // `row` anchors the callout to the cleared rows; `size` is the headline size before the rival's 0.75 scale.
  // A level announcement that lands on a clear callout (heading on its row, points one row below) moves
  // three rows above it, or below it when the clear sits too near the top.
  function levelCalloutRow(clearRow, row) {
    const r = clamp(clearRow, 4, 19);
    if (row < r - 2 || row > r + 3) return row;
    return r - 3 >= 4 ? r - 3 : r + 3;
  }
  function addCallout(p, text, sub, row, size, color) {
    p.callouts.push({ text: text, sub: sub, row: row, size: size, color: color || null, t: 0, dur: 1300 });
    if (p.callouts.length > 3) p.callouts.shift();
  }
  // Column the clear sweep starts from: the middle of the piece that just landed.
  function landingColumn(p) {
    const f = p.lockFlash;
    if (!f || !f.cells.length) return COLS / 2;
    let sx = 0;
    for (const c of f.cells) sx += c[0];
    return sx / f.cells.length + 0.5;
  }
  function pluckLock(p, cells, ci, hard) {
    const done = Object.create(null);
    for (const c of cells) {
      if (done[c[1]]) continue;
      done[c[1]] = true;
      pluck(c[1], hard ? 2.6 : 1.5, CELL_COLOR[ci], 260);
    }
  }
  // Sweep, squash into a bright string, ring. A Quad adds rising echoes, a bloom and a short sideways sway.
  function ringClear(p, rows, dur) {
    const n = rows.length;
    const top = Math.min.apply(null, rows);
    later(dur * 0.34, function () {
      for (const r of rows) pluck(r, n >= 4 ? 10 : 4.5 + n, n >= 4 ? '#fff1d6' : '#f5ead6', n >= 4 ? 700 : 440, 1);
    });
    if (n >= 4) {
      p.sway = p.classic ? 3 : 7;
      p.bloom = 1;
      if (!p.classic) p.echo = { row: top, t: 0 };
    }
  }
  // Remember how far each surviving row falls so the stack settles instead of snapping.
  function noteDrop(p, rowsDesc) {
    if (p.classic) return;
    const d = p.drop;
    let r = ROWS - 1;
    for (let old = ROWS - 1; old >= 0; old--) {
      if (rowsDesc.indexOf(old) !== -1) continue;
      let below = 0;
      for (const c of rowsDesc) if (c > old) below++;
      d[r--] = below;
    }
    while (r >= 0) d[r--] = 0;
    p.dropOn = true;
  }
  // A Versus attack runs along the cleared rows' strings into the rival's well; its meter pops on arrival.
  function sendPulse(p, opp, rows) {
    const a = p.L, b = opp.L;
    const x0 = a.wx + (COLS * a.cell) / 2, x1 = b.wx + (COLS * b.cell) / 2;
    const col = p.idx === 0 ? PIECE.J : PIECE.S;
    for (const r of rows) if (r >= HIDDEN) strings[r].pulse = { x0: x0, x1: x1, t: 0, dur: 420, col: col };
    later(420, function () { opp.meterPop = 1; });
  }
  function updateFx(dt) {
    for (const p of players) {
      if (p.shakeT > 0) p.shakeT = Math.max(0, p.shakeT - dt);
      p.sway *= Math.exp(-dt / 130);
      p.bloom *= Math.exp(-dt / 380);
      p.meterPop *= Math.exp(-dt / 300);
      if (p.echo) { p.echo.t += dt; if (p.echo.t > 800) p.echo = null; }
      if (p.dropOn) {
        const k = Math.exp(-dt / 48);
        let any = false;
        for (let r = 0; r < ROWS; r++) {
          if (!p.drop[r]) continue;
          p.drop[r] *= k;
          if (Math.abs(p.drop[r]) < 0.01) p.drop[r] = 0; else any = true;
        }
        p.dropOn = any;
      }
      if (p.lockFlash) { p.lockFlash.t += dt; if (p.lockFlash.t >= p.lockFlash.dur) p.lockFlash = null; }
      for (let i = p.trails.length - 1; i >= 0; i--) {
        p.trails[i].t += dt;
        if (p.trails[i].t >= p.trails[i].dur) p.trails.splice(i, 1);
      }
      for (let i = p.callouts.length - 1; i >= 0; i--) {
        p.callouts[i].t += dt;
        if (p.callouts[i].t >= p.callouts[i].dur) p.callouts.splice(i, 1);
      }
      if (!p.alive) p.deadT += dt;
      if (p.queueAnim > 0) p.queueAnim = Math.max(0, p.queueAnim - dt / 140);
      if (p.holdAnim > 0) p.holdAnim = Math.max(0, p.holdAnim - dt / 180);
      const diff = p.score - p.shownScore;
      p.shownScore = diff > 0 ? p.shownScore + Math.max(1, Math.ceil(diff * Math.min(1, dt / 90))) : p.score;
    }
    for (const s of strings) {
      s.age += dt;
      if (s.pulse) { s.pulse.t += dt; if (s.pulse.t > s.pulse.dur + 200) s.pulse = null; }
    }
    if (stringFx.sagT >= 0) { stringFx.sagT += dt; stringFx.sag = easeOut(stringFx.sagT / 900); }
    if (bgFade > 0) bgFade = Math.max(0, bgFade - dt / 700);
    tickHeight(dt);
  }

  // ---------- Match flow ----------
  function startMatch(cfg, roster) {
    stopMatchMusic();
    for (const p of players) freeCanvas(p.stackCanvas);
    const mode = MODE_OPTIONS.indexOf(cfg.mode) >= 0 ? cfg.mode : MODE.MARATHON;
    const versus = mode === MODE.VERSUS;
    const classic = mode === MODE.CLASSIC;
    const level = classic ? clamp(parseInt(cfg.level, 10) || 0, 0, CLASSIC_MAX_START) : clamp(parseInt(cfg.level, 10) || 1, 1, MODERN_MAX_START);
    const humans = (roster || []).filter(function (s) { return s && s.kind === 'human'; });
    seedInputKind(humans);
    const seed = (Math.random() * 0x7fffffff) | 0;
    const nameOf = function (s, i) { return ((s && s.name) || ('PLAYER ' + (i + 1))).toUpperCase().slice(0, 14); };
    const colorOf = function (s, i) { return (s && typeof s.color === 'string' && s.color.charAt(0) === '#') ? s.color : (i === 0 ? '#5ce1ff' : '#ff7396'); };
    players = [];
    if (!versus) {
      players.push(makePlayer(0, { name: nameOf(humans[0], 0), color: colorOf(humans[0], 0), slot: -1, layout: soloLayout(classic), seed: seed, level: level, classic: classic }));
    } else {
      const rival = RIVAL_OPTIONS.indexOf(cfg.rival) >= 0 ? cfg.rival : RIVAL.NORMAL;
      const twoHumans = rival === RIVAL.COUCH && humans.length >= 2;
      const p1 = makePlayer(0, {
        name: nameOf(humans[0], 0), color: colorOf(humans[0], 0),
        slot: twoHumans ? humans[0].slot : -1, layout: duoLayout(0), seed: seed, level: level,
      });
      let p2;
      if (twoHumans) {
        p2 = makePlayer(1, { name: nameOf(humans[1], 1), color: colorOf(humans[1], 1), slot: humans[1].slot, layout: duoLayout(1), seed: seed, level: level });
      } else {
        const tier = RIVAL_TIER[rival] || 'Normal';
        p2 = makePlayer(1, { name: CPU_TUNING[tier].label, color: '#ff7396', slot: -9, cpu: CPU_TUNING[tier], layout: duoLayout(1), seed: seed, level: level });
      }
      players.push(p1, p2);
    }
    match = {
      cfg: { mode: mode, level: String(level), ghost: cfg.ghost, rival: cfg.rival, hud: cfg.hud },
      roster: roster || [],
      mode: mode,
      versus: versus,
      classic: classic,
      ghost: !classic && cfg.ghost !== 'Off',
      countdown: COUNTDOWN_MS,
      countStage: -1,
      ending: 0,
      overT: 0,
      winner: null,
      menuSel: 0,
      newBest: false,
    };
    for (const p of players) refillQueue(p);
    timers.length = 0;
    resetPresentation();
    phase = 'countdown';
    ensureBackground(true);
    if (lobby && hasCK('sendToPad')) CouchKit.sendToPad(-1, { couchLayout: classic ? 'classic' : 'play' });
  }

  function soloLayout(classic) {
    if (focusMode) return classic ? FOCUS_CLASSIC : FOCUS_SOLO;
    return classic ? CLASSIC : SOLO;
  }
  // Swaps every solo board onto the current HUD layout mid-game; a new cell size re-allocates the cached stack.
  function applyLayouts() {
    if (!match || match.versus) return;
    for (const p of players) {
      const L = soloLayout(p.classic);
      if (L.cell !== p.L.cell) {
        freeCanvas(p.stackCanvas);
        p.stackCanvas = makeCanvas(COLS * L.cell, VIS * L.cell);
      }
      p.L = L;
      p.stackDirty = true;
    }
  }
  function setFocus(on) {
    on = !!on;
    if (on === focusMode) return;
    focusMode = on;
    store.set(FOCUS_KEY, on ? '1' : '0');
    if (match) {
      applyLayouts();
      ensureBackground(true);
    }
  }
  // The lobby row and the stored preference agree whenever the lobby is on screen.
  function syncFocusFromLobby() {
    const st = lobby && lobby.state;
    const hud = st && st.settings ? st.settings.hud : null;
    if (hud === HUD.FOCUS || hud === HUD.FULL) setFocus(hud === HUD.FOCUS);
  }
  function syncMusicFromLobby() {
    const st = lobby && lobby.state;
    if (st && st.settings) setMusic(st.settings.music);
  }
  function syncLobbyFromMusic() {
    if (!lobby || typeof lobby.setSetting !== 'function') return;
    const st = lobby.state;
    if (!st || !st.settings || st.settings.music !== musicPref) lobby.setSetting('music', musicPref);
  }
  function syncLobbyFromFocus() {
    if (!lobby || typeof lobby.setSetting !== 'function') return;
    const want = focusMode ? HUD.FOCUS : HUD.FULL;
    const st = lobby.state;
    if (!st || !st.settings || st.settings.hud !== want) lobby.setSetting('hud', want);
  }

  function rematch() {
    startMatch(match.cfg, match.roster);
    sfx.confirm();
  }

  function backToLobby() {
    for (const p of players) freeCanvas(p.stackCanvas);
    players = [];
    match = null;
    stopMatchMusic();
    timers.length = 0;
    resetPresentation();
    if (!lobby) { startMatch({ mode: MODE.MARATHON, level: '1', ghost: 'On' }, []); return; }
    if (hasCK('sendToPad')) CouchKit.sendToPad(-1, { couchLayout: 'lobby' });
    phase = 'lobby';
    lobbyFocus = 'start';
    syncLobbyFromFocus();
    syncLobbyFromMusic();
    lobby.open();
  }

  function updateCountdown(dt) {
    match.countdown -= dt;
    const stage = match.countdown > 500 ? 0 : 1;
    if (stage !== match.countStage) {
      match.countStage = stage;
      if (stage === 0) { pluck(HIDDEN + 1, 3, GOLD, 420); pluck(HIDDEN + 3, 3, GOLD, 420); }
      else pluck(HIDDEN, 5, GOLD, 420);
      sfx.count(stage === 1);
    }
    for (const p of players) bufferInput(p, p.ctl);
    if (match.countdown <= 0) {
      phase = 'play';
      for (const p of players) spawn(p);
    }
  }

  function updatePlayer(p, dt) {
    if (!p.alive || p.done) return;
    p.time += dt;
    if (p.classic) { updateClassic(p, dt); return; }
    if (match.mode === MODE.ULTRA && p.time >= ULTRA_MS) {
      p.time = ULTRA_MS;
      if (p.clearFx) finishClearNoSpawn(p);
      finishRun(p, 'time');
      return;
    }
    if (match.versus) p.level = Math.min(20, p.startLevel + Math.floor(p.time / VERSUS_RAMP_MS));
    if (p.clearFx) {
      bufferInput(p, p.ctl);
      p.clearFx.t += dt;
      if (p.clearFx.t >= p.clearFx.dur) finishClear(p);
      return;
    }
    if (!p.active) return;
    if (p.cpu) cpuThink(p, dt);
    const c = p.ctl;
    if (c.hold && doHold(p)) noteHint(p, 'hold', c.holdKind);
    if (!p.active) return;
    if (c.cw && tryRotate(p, 1)) noteHint(p, 'rot', c.rotKind);
    if (c.ccw && tryRotate(p, -1)) noteHint(p, 'rot', c.rotKind);
    handleDAS(p, c, dt);
    if (c.hard) { noteHint(p, 'drop', c.dropKind); hardDrop(p); return; }
    applyGravity(p, c.soft, dt);
  }

  function finishClearNoSpawn(p) {
    const rows = p.clearFx.rows.slice().sort(function (a, b) { return b - a; });
    for (let i = 0; i < rows.length; i++) p.grid.splice(rows[i], 1);
    while (p.grid.length < ROWS) p.grid.unshift(emptyRow());
    p.lines += rows.length;
    p.clearFx = null;
    p.stackDirty = true;
  }

  function handleDAS(p, c, dt) {
    if (c.left && !p.heldL) p.lastDir = -1;
    if (c.right && !p.heldR) p.lastDir = 1;
    p.heldL = c.left;
    p.heldR = c.right;
    const dir = c.left && c.right ? p.lastDir : c.left ? -1 : c.right ? 1 : 0;
    if (dir !== p.dasDir) {
      p.dasDir = dir;
      p.dasT = 0;
      p.arrAcc = 0;
      if (dir !== 0) tryMove(p, dir);
    } else if (dir !== 0) {
      const before = p.dasT;
      p.dasT += dt;
      if (p.dasT >= DAS_MS) {
        p.arrAcc += before < DAS_MS ? p.dasT - DAS_MS + ARR_MS : dt;
        let guard = 0;
        while (p.arrAcc >= ARR_MS && guard < 10) {
          guard++;
          p.arrAcc -= ARR_MS;
          if (!tryMove(p, dir)) { p.arrAcc = 0; break; }
        }
      }
    }
    if (c.tapL) tryMove(p, -1);
    if (c.tapR) tryMove(p, 1);
  }

  function applyGravity(p, soft, dt) {
    const a = p.active;
    const g = gravityMs(p.level);
    const interval = soft ? Math.min(g, Math.max(1, Math.min(g / 20, SOFT_MAX_MS))) : g;
    // Gravity time banked at normal speed must not cash out as a burst of soft-drop rows on press.
    if (p.gAcc > interval) p.gAcc = interval;
    p.gAcc += dt;
    let guard = 0;
    while (p.gAcc >= interval && guard < 40) {
      guard++;
      if (collides(p, a.type, a.rot, a.x, a.y + 1)) { p.gAcc = 0; break; }
      a.y++;
      p.gAcc -= interval;
      p.lastRot = false;
      if (soft) p.score += 1;
      noteLowest(p);
    }
    if (grounded(p)) {
      p.lockT += dt;
      if (p.lockT >= LOCK_DELAY || p.lockResets >= LOCK_RESETS) lockPiece(p);
    }
  }

  // ---------- Input polling ----------
  function playerForPad(gp) {
    for (const p of players) {
      if (p.cpu) continue;
      if (p.slot === -1 || p.slot === gp.index) return p;
    }
    return null;
  }

  let anyButtonEdge = false; // any key or controller button went down this frame (wakes the idle title)
  let lastInputSiri = false;
  function pollInput() {
    anyButtonEdge = keyEdges.length > 0;
    if (keyEdges.length > 0) lastInputSiri = false;
    for (const k in nav) nav[k] = false;
    for (const p of players) resetCtl(p.ctl);
    const kb = players.length && !players[0].cpu ? players[0].ctl : null;

    while (keyEdges.length) {
      const code = keyEdges.shift();
      const n = KEY_NAV[code];
      if (n && !(code === 'Space' && phase !== 'lobby')) nav[n] = true;
      if (code === 'Escape' || code === 'KeyP') nav.pause = true;
      if (code === 'KeyF') nav.focus = true;
      if (kb && KEY_PLAY_EDGE[code]) kb[KEY_PLAY_EDGE[code]] = true;
    }
    if (kb) {
      if (keyHeld.ArrowLeft || keyHeld.KeyA) kb.left = true;
      if (keyHeld.ArrowRight || keyHeld.KeyD) kb.right = true;
      if (keyHeld.ArrowDown || keyHeld.KeyS) kb.soft = true;
      tagCtl(kb, 0, 'key');
    }

    const pads = typeof navigator !== 'undefined' && navigator.getGamepads ? navigator.getGamepads() : [];
    lastPads = pads;
    const inMatch = phase === 'play' || phase === 'countdown';
    for (let i = 0; i < pads.length; i++) {
      const gp = pads[i];
      if (!gp || !gp.connected) continue;
      // The macOS preview mirrors its keyboard as a virtual local pad. It still drives menus (Space, Z and X
      // select or back out there, as on any pad), but the key events above already drive play and attribution.
      const mirror = !gp.remote && gp.id === VIRTUAL_KEYBOARD_PAD;
      const id = gp.index;
      const prev = padPrev[id] || (padPrev[id] = new Array(17).fill(false));
      const st = padStateFor(id);
      const b = gp.buttons;
      const down = function (k) { return !!(b[k] && b[k].pressed); };
      const edge = function (k) { return down(k) && !prev[k]; };
      const micro = !!gp.isMicroGamepad || gp.style === 'siri';
      const phone = !!gp.remote;
      const kind = phone ? 'phone' : micro ? 'siri' : 'pad';
      const lobbyNav = !phone || phase !== 'lobby';

      if (lobbyNav) {
        if (edge(BTN.UP)) nav.up = true;
        if (edge(BTN.DOWN)) nav.down = true;
        if (edge(BTN.LEFT)) nav.left = true;
        if (edge(BTN.RIGHT)) nav.right = true;
        if (edge(BTN.A)) nav.select = true;
        if (edge(BTN.B)) nav.back = true;
      }
      if (edge(BTN.START) || (!micro && edge(BTN.SELECT))) nav.pause = true;
      if (!micro && !phone && (edge(BTN.L3) || edge(BTN.R3))) nav.focus = true;

      // Left stick: hysteresis per axis so a stick resting near a threshold never chatters into extra moves.
      let ax = 0, ay = 0;
      if (!micro && gp.axes) {
        ax = gp.axes[0] || 0;
        ay = gp.axes[1] || 0;
        const nx = ax < -0.6 ? -1 : ax > 0.6 ? 1 : 0;
        const ny = ay < -0.6 ? -1 : ay > 0.6 ? 1 : 0;
        if (lobbyNav && nx !== st.navX && nx !== 0) { if (nx < 0) nav.left = true; else nav.right = true; }
        if (lobbyNav && ny !== st.navY && ny !== 0) { if (ny < 0) nav.up = true; else nav.down = true; }
        st.navX = nx;
        st.navY = ny;
        const mag = Math.abs(ax), hWas = st.h, softWas = st.soft;
        if (st.h !== 0 && (mag < STICK.hOff || Math.sign(ax) !== st.h)) st.h = 0;
        if (st.h === 0 && mag > STICK.hOn) st.h = ax < 0 ? -1 : 1;
        st.soft = st.soft ? ay > STICK.softOff : ay > STICK.softOn;
        // Attribution follows the same engage thresholds as stick movement and soft drop.
        if (!mirror && ((st.h !== 0 && st.h !== hWas) || (st.soft && !softWas))) inputKind = kind;
      } else {
        st.h = 0;
        st.soft = false;
      }

      const p = inMatch && !mirror ? playerForPad(gp) : null;
      if (p) {
        const c = p.ctl, bitsBefore = ctlBits(c);
        if (micro) {
          // Siri Remote: swipes pulse the D-pad bits once per step; click = CW, Play/Pause = CCW.
          if (edge(BTN.LEFT)) c.tapL = true;
          if (edge(BTN.RIGHT)) c.tapR = true;
          if (p.classic) {
            // No hard drop in Classic: each swipe down opens a short soft-drop hold (a fresh Down every swipe).
            if (edge(BTN.DOWN)) st.siriSoftUntil = clock + SIRI_SOFT_MS;
            if (clock < st.siriSoftUntil) c.soft = true;
          } else if (edge(BTN.DOWN) && clock - st.siriDropAt >= SIRI_DROP_COOLDOWN_MS) { c.hard = true; st.siriDropAt = clock; }
          if (edge(BTN.UP)) c.hold = true;
          if (edge(BTN.A)) c.cw = true;
          if (edge(BTN.X)) c.ccw = true;
        } else {
          const padL = down(BTN.LEFT), padR = down(BTN.RIGHT);
          if (padL || st.h < 0) c.left = true;
          if (padR || st.h > 0) c.right = true;
          if (down(BTN.DOWN) || st.soft) c.soft = true;
          const sliding = padL || padR || st.h !== 0;
          if (sliding) st.lastHorizAt = clock;
          const slideLocked = sliding || clock - st.lastHorizAt < STICK.slideLockMs;
          // Physical D-pad up is a deliberate digital press: instant, edge-only. A phone's 8-way touch pad
          // drifts under a sliding thumb, so it gets the same slide lockout as the analog stick.
          if (edge(BTN.UP) && !(phone && slideLocked)) c.hard = true;
          if (phone && edge(BTN.R3)) c.hard = true;
          const inCone = ay < STICK.hardY && Math.abs(ax) < STICK.hardX;
          if (st.armed && inCone) {
            st.armed = false;
            if (!slideLocked) { c.hard = true; inputKind = kind; }
          } else if (!st.armed && ay > STICK.rearmY) st.armed = true;
          if (anyEdge(edge, PAD_CW)) c.cw = true;
          if (anyEdge(edge, PAD_CCW)) c.ccw = true;
          if (anyEdge(edge, PAD_HOLD)) c.hold = true;
        }
        tagCtl(c, bitsBefore, kind);
      }
      for (let k = 0; k < 17; k++) {
        if (down(k) && !prev[k]) {
          anyButtonEdge = true;
          if (!phone) lastInputSiri = micro;
          if (!mirror) inputKind = kind;
        }
        prev[k] = down(k);
      }
    }
  }

  // ---------- Lobby ----------
  // Only the rows that matter for the chosen mode are navigable: rival in Versus, ghost outside Classic.
  const LOBBY_ROW_ORDER = ['mode', 'rival', 'level', 'ghost', 'hud', 'music'];
  function lobbyRows(mode) {
    return LOBBY_ROW_ORDER.filter(function (key) {
      if (key === 'rival') return mode === MODE.VERSUS;
      if (key === 'ghost') return mode !== MODE.CLASSIC;
      return true;
    });
  }
  function lobbyMode() {
    const st = lobby && lobby.state;
    return (st && st.settings && st.settings.mode) || MODE.MARATHON;
  }
  // A row hidden by a mode change (phone host or TV) hands focus to the next visible row below it.
  function fixLobbyFocus() {
    if (lobbyFocus === 'start') return;
    const rows = lobbyRows(lobbyMode());
    if (rows.indexOf(lobbyFocus) >= 0) return;
    const at = LOBBY_ROW_ORDER.indexOf(lobbyFocus);
    lobbyFocus = 'start';
    for (let i = at + 1; i < LOBBY_ROW_ORDER.length; i++) {
      if (rows.indexOf(LOBBY_ROW_ORDER[i]) >= 0) { lobbyFocus = LOBBY_ROW_ORDER[i]; break; }
    }
  }
  function lobbyStart() {
    const st = lobby.state;
    if (st && (st.canStart || st.humanCount === 0)) {
      // A keyboard-only host (macOS preview, harness) has no pad seats, so it starts solo directly.
      sfx.confirm();
      lobby.start();
      return;
    }
    synth.foley('error');
  }
  function lobbyAction(action) {
    if (!lobby) return;
    fixLobbyFocus();
    const rows = lobbyRows(lobbyMode());
    const at = lobbyFocus === 'start' ? rows.length : rows.indexOf(lobbyFocus);
    if (action === 'up' || action === 'down') {
      const next = clamp(at + (action === 'up' ? -1 : 1), 0, rows.length);
      if (next !== at) { lobbyFocus = next === rows.length ? 'start' : rows[next]; sfx.ui(); }
    } else if (action === 'left' || action === 'right') {
      if (lobbyFocus !== 'start') { lobby.cycleSetting(lobbyFocus, action === 'left' ? -1 : 1); sfx.ui(); }
    } else if (action === 'select') {
      if (lobbyFocus === 'start') lobbyStart();
      else { lobby.cycleSetting(lobbyFocus, 1); sfx.ui(); }
    }
  }

  // An idle Siri Remote auto-readies its seat; it only counts as an active player when it is the sole controller.
  function isSiriSlot(slot) {
    for (let i = 0; i < lastPads.length; i++) {
      const gp = lastPads[i];
      if (gp && gp.connected && gp.index === slot) return !!gp.isMicroGamepad || gp.style === 'siri';
    }
    return false;
  }
  function activeReadyHumans(st) {
    let ready = 0, active = 0;
    for (const seat of st.seats || []) {
      if (seat.kind !== 'human' || !seat.ready) continue;
      ready++;
      if (!isSiriSlot(seat.slot)) active++;
    }
    return active || ready;
  }
  let lastActiveHumans = -1;
  function syncRivalDefault() {
    const st = lobby && lobby.state;
    if (!st || !st.seats || typeof lobby.setSetting !== 'function') return;
    const n = activeReadyHumans(st);
    if (n === lastActiveHumans) return;
    lastActiveHumans = n;
    const cur = st.settings && st.settings.rival;
    if (n >= 2 && cur !== RIVAL.COUCH) lobby.setSetting('rival', RIVAL.COUCH);
    else if (n < 2 && cur === RIVAL.COUCH) lobby.setSetting('rival', RIVAL.NORMAL);
  }

  // Start level shares one option list: Classic defaults to 0, Modern never sits on 0 (it snaps to 1,
  // or wraps to the top when stepping left from 1).
  let lastLobbyMode = '';
  let lastLobbyLevel = '';
  function syncLevelForMode() {
    const st = lobby && lobby.state;
    if (!st || !st.settings || typeof lobby.setSetting !== 'function') return;
    const mode = st.settings.mode, level = st.settings.level;
    if (mode !== lastLobbyMode && lastLobbyMode !== '') {
      if (mode === MODE.CLASSIC && level === '1') lobby.setSetting('level', '0');
      else if (mode !== MODE.CLASSIC && level === '0') lobby.setSetting('level', '1');
    } else if (mode !== MODE.CLASSIC && level === '0') {
      lobby.setSetting('level', lastLobbyLevel === '1' ? LEVEL_OPTIONS[LEVEL_OPTIONS.length - 1] : '1');
    }
    lastLobbyMode = mode;
    lastLobbyLevel = lobby.state.settings.level;
  }

  function openLobby() {
    if (!hasCK('createLobby')) {
      startMatch({ mode: MODE.MARATHON, level: '1', ghost: 'On', rival: RIVAL.NORMAL }, []);
      return;
    }
    lobby = CouchKit.createLobby({
      title: 'Tsumiki',
      subtitle: 'Scan to join on your phone, or grab any controller',
      minPlayers: 1,
      maxPlayers: 2,
      fillBots: false,
      manageMenuExit: true,
      playPhase: 'play',
      settings: [
        { key: 'mode', label: 'Mode', options: MODE_OPTIONS.slice(), value: MODE.MARATHON },
        { key: 'rival', label: 'Versus rival', options: RIVAL_OPTIONS.slice(), value: RIVAL.NORMAL },
        { key: 'level', label: 'Start level', options: LEVEL_OPTIONS.slice(), value: '1' },
        { key: 'ghost', label: 'Ghost piece', options: GHOST_OPTIONS.slice(), value: 'On' },
        { key: 'hud', label: 'HUD', options: HUD_OPTIONS.slice(), value: focusMode ? HUD.FOCUS : HUD.FULL },
        { key: 'music', label: 'Music', options: MUSIC_OPTIONS.slice(), value: musicPref },
      ],
      onStart: function (roster, settings) { syncFocusFromLobby(); syncMusicFromLobby(); startMatch(settings || {}, roster || []); },
    });
    phase = 'lobby';
    lobbyFocus = 'start';
    lobby.open();
  }

  // Phone pad: 8-way D-pad so down+left/right soft-drops and tucks in one thumb; its up arm hard-drops only
  // outside the slide lockout. The big DROP button rides its own bit (R3) so it is never confused with d-pad up.
  const PLAY_WIDGETS = [
    { type: 'button', zone: 'center', id: 'pause', label: 'PAUSE', color: 'dark', bit: BTN.START, size: 'sm' },
    { type: 'dpad', zone: 'left', mode: '8way', deadzone: 0.22 },
    { type: 'buttons', zone: 'right', layout: 'grid-2x2', items: [
      { id: 'hold', label: 'HOLD', bit: BTN.L1, color: 'gold', haptic: 'light' },
      { id: 'drop', label: 'DROP', sublabel: 'HARD', bit: BTN.R3, color: 'red', haptic: 'heavy' },
      { id: 'ccw', label: '↺', sublabel: 'CCW', bit: BTN.B, color: 'blue', haptic: 'light' },
      { id: 'cw', label: '↻', sublabel: 'CW', bit: BTN.A, color: 'green', haptic: 'light' },
    ] },
  ];
  // Classic pad: a 4-way D-pad (classic soft drop needs a pure Down) and B / A, nothing else to mis-hit.
  const CLASSIC_WIDGETS = [
    { type: 'button', zone: 'center', id: 'pause', label: 'PAUSE', color: 'dark', bit: BTN.START, size: 'sm' },
    { type: 'dpad', zone: 'left', deadzone: 0.22 },
    { type: 'buttons', zone: 'right', layout: 'row', items: [
      { id: 'ccw', label: 'B', sublabel: 'CCW', bit: BTN.B, color: 'red', haptic: 'light' },
      { id: 'cw', label: 'A', sublabel: 'CW', bit: BTN.A, color: 'red', haptic: 'light' },
    ] },
  ];
  function installPadLayout() {
    if (!hasCK('setPadLayout')) return;
    CouchKit.setPadLayout({
      title: 'TSUMIKI',
      orientation: 'auto',
      initialPhase: 'lobby',
      widgets: PLAY_WIDGETS,
      phases: {
        lobby: { widgets: [{ type: 'lobby', zone: 'center', id: 'lobby', title: 'TSUMIKI', subtitle: 'Pick a name and color, then READY' }] },
        play: { widgets: PLAY_WIDGETS },
        classic: { widgets: CLASSIC_WIDGETS },
      },
    });
  }

  // ---------- Static background ----------
  // One opaque bitmap per (HUD, mode, ground, phone URL, roster): ground, warm glow, wells, floor lines, the
  // HUD labels that ride the strings, the wordmark and the join QR. A ground change crossfades from the old one.
  let bgOld = null;
  let bgFade = 0;
  const MODE_PIECE = { 'Relax': 7, 'Marathon': 6, 'Sprint 40L': 5, 'Ultra 2m': 1, 'Versus': 2, 'Classic': 3 };

  function zeroPad(n, width) {
    let s = String(Math.max(0, Math.floor(n)));
    while (s.length < width) s = '0' + s;
    return s;
  }
  function quadRate(p) { return p.lines > 0 ? p.classicState.quadLines / p.lines : 0; }
  function pps(p) { return (p.time > 1000 ? p.stats.pieces / (p.time / 1000) : 0).toFixed(2); }

  // HUD entries per mode: [label, value, size, color]. Full shows every entry; Focus keeps the first per side.
  function soloStats(p) {
    if (p.classic) {
      return {
        left: [['LEVEL', zeroPad(p.level, 2), 0, p.level >= CLASSIC_KILLSCREEN ? CORAL : null], ['LINES', zeroPad(p.lines, 3)]],
        right: [['SCORE', zeroPad(p.shownScore, 6)], ['TOP', zeroPad(Math.max(bests[MODE.CLASSIC] || 0, p.score), 6), 0, INK_DIM]],
        upper: [['QUAD RATE', Math.round(quadRate(p) * 100) + '%'], ['DROUGHT', String(p.classicState.drought), 0, p.classicState.drought >= 13 ? CORAL : null]],
      };
    }
    const m = match.mode;
    if (m === MODE.RELAX) return { left: [['Lines', String(shownLines(p))], ['Level', String(p.level)]], right: [['Score', fmtInt(p.shownScore)], ['Time', fmtTime(p.time, false)]] };
    if (m === MODE.SPRINT) {
      return { left: [['Lines left', String(Math.max(0, SPRINT_LINES - shownLines(p)))], ['Pieces/sec', pps(p), 26]], right: [['Time', fmtTime(p.time, true), 40]] };
    }
    if (m === MODE.ULTRA) {
      const left = ULTRA_MS - p.time;
      const low = left < 10000 && p.alive && !p.done;
      return {
        left: p.L.focus ? [['Score', fmtInt(p.shownScore)]] : [['Lines', String(shownLines(p))], ['Pieces', String(p.stats.pieces)]],
        right: [['Time left', fmtTime(left, true), 34, low ? mix(INK, CORAL, 0.5 + 0.5 * Math.sin(clock / 90)) : null], ['Score', fmtInt(p.shownScore)]],
      };
    }
    return { left: [['Lines', shownLines(p) + '/' + MARATHON_LINES], ['Level', String(p.level)]], right: [['Score', fmtInt(p.shownScore)], ['Time', fmtTime(p.time, false)]] };
  }
  // Places each entry on a string row: the label rides row r, the value rides r + 2.
  function soloSlots(p, L) {
    const st = soloStats(p), out = [], focus = !!L.focus;
    function side(list, x, align, firstRow) {
      const use = focus ? list.slice(0, 1) : list;
      for (let i = 0; i < use.length; i++) {
        const e = use[i];
        out.push({ label: e[0], value: e[1], x: x, r: focus ? 18 : firstRow + i * 4, align: align, size: e[2] || 0, color: e[3] || null });
      }
    }
    side(st.left, L.lx, 'right', 14);
    side(st.right, L.rx, 'left', 14);
    if (st.upper && !focus) side(st.upper, L.lx, 'right', 2);
    out.rightCount = focus ? 1 : st.right.length;
    return out;
  }
  function bestNote(p) {
    if (p.classic || !BEST_KEYS[match.mode]) return null;
    if (match.newBest) return ['New best', GOLD];
    const best = bests[match.mode] || 0;
    if (!best) return null;
    if (match.mode === MODE.SPRINT) return ['Best ' + fmtTime(best, true), INK_DIM];
    if (p.score > best) return ['New best', GOLD];
    return ['Best ' + fmtInt(best), INK_DIM];
  }

  function hudLabel(g, str, x, y, align, classic) {
    g.font = classic ? FACE.mono(18) : FACE.body(18);
    g.letterSpacing = classic ? '1px' : '0px';
    g.fillStyle = INK_DIM;
    g.textAlign = align;
    g.textBaseline = 'alphabetic';
    g.fillText(str, x, Math.round(y - 7));
    g.letterSpacing = '0px';
  }
  function hudValue(str, x, y, align, size, color, classic) {
    ctx.font = classic ? FACE.digits(size || 30) : FACE.stat(size || 34);
    ctx.fillStyle = color || INK;
    ctx.textAlign = align;
    ctx.textBaseline = 'alphabetic';
    ctx.fillText(str, x, Math.round(y - 6));
  }
  function paintWellBed(g, L, classic) {
    const w = COLS * L.cell, h = VIS * L.cell;
    if (classic) {
      g.fillStyle = '#000000';
      g.fillRect(L.wx, L.wy, w, h);
    } else {
      g.fillStyle = 'rgba(8,5,12,0.42)';
      rr(g, L.wx - 2, L.wy - 2, w + 4, h + 4, 8);
      g.fill();
    }
    g.fillStyle = 'rgba(239,228,204,0.42)';
    g.fillRect(L.wx - 6, L.wy + h + 3, w + 12, 2);
  }
  // Full HUD corner: the lockup at its minimum size (about 42 px tall). The mode name sits beneath it on a solo
  // board; in Versus the left Hold label owns that line, so it sits beside the lockup.
  function paintCorner(g) {
    const w = drawLogo(g, 48, 70, 40, LOGO.ink);
    g.textAlign = 'left';
    g.textBaseline = 'alphabetic';
    g.font = FACE.label(18);
    g.fillStyle = MODE_INK[match.mode];
    if (match.versus) g.fillText(MODE_NAME[match.mode], 48 + Math.ceil(w) + 18, 70);
    else g.fillText(MODE_NAME[match.mode], 49, 104);
    g.font = FACE.body(18);
    g.fillStyle = INK_FAINT;
    g.fillText('Press Menu to pause', 48, H - 30);
  }
  // Join QR in the bottom-right corner: dark modules on bone so it reads on the dark ground.
  function paintQR(g, s, label) {
    if (!padUrlText || !hasCK('drawQR')) return;
    const x = W - 48 - s, y = H - 40 - s;
    g.fillStyle = INK;
    rr(g, x - 6, y - 6, s + 12, s + 12, 8);
    g.fill();
    let drew = false;
    try { drew = !!CouchKit.drawQR(g, padUrlText, x, y, s, GROUND_INK, INK); } catch (e) { drew = false; }
    if (!drew || !label) return;
    g.font = FACE.body(18);
    g.fillStyle = INK_DIM;
    g.textAlign = 'right';
    g.textBaseline = 'middle';
    g.fillText('Scan to join', x - 18, y + s / 2);
  }
  function paintSoloBackground(g) {
    const p = players[0], L = p.L, classic = p.classic, focus = !!L.focus;
    const Y = function (r) { return rowY(L, r); };
    paintWellBed(g, L, classic);
    if (!classic) hudLabel(g, 'Hold', L.lx, Y(2), 'right', false);
    hudLabel(g, classic ? 'NEXT' : 'Next', L.rx, Y(2), 'left', classic);
    const slots = soloSlots(p, L);
    for (const sl of slots) hudLabel(g, sl.label, sl.x, Y(sl.r), sl.align, classic);
    if (!focus) paintCorner(g);
    paintQR(g, L.qr, !focus);
  }
  function paintDuoBackground(g) {
    for (const p of players) {
      const L = p.L, Y = function (r) { return rowY(L, r); };
      paintWellBed(g, L, false);
      g.fillStyle = 'rgba(239,228,204,0.06)';
      g.fillRect(L.meterX, L.wy, 5, VIS * L.cell);
      if (!p.cpu) hudLabel(g, 'Hold', L.lx, Y(2), 'right', false);
      hudLabel(g, 'Next', L.rx, Y(2), 'left', false);
      if (!focusMode) {
        const x = p.idx === 0 ? L.lx : L.rx, al = p.idx === 0 ? 'right' : 'left';
        hudLabel(g, 'Score', x, Y(14), al, false);
        hudLabel(g, 'Lines', x, Y(18), al, false);
      }
      const cx = L.wx + (COLS * L.cell) / 2, by = L.wy + VIS * L.cell;
      g.font = FACE.stat(22);
      g.textAlign = 'center';
      g.textBaseline = 'alphabetic';
      const nw = Math.min(200, g.measureText(p.name).width);
      g.fillStyle = INK;
      g.fillText(p.name, cx + 9, by + 38, 200);
      g.fillStyle = p.color;
      g.beginPath();
      g.arc(cx - nw / 2 - 4, by + 31, 5, 0, Math.PI * 2);
      g.fill();
    }
    if (!focusMode) paintCorner(g);
    paintQR(g, players[0].L.qr, !focusMode);
  }
  function ensureBackground(force) {
    if (!match) return;
    const key = (focusMode ? 'focus|' : 'full|') + match.mode + '|' + padUrlText + '|' +
      players.map(function (p) { return p.name + (p.cpu ? '*' : '') + p.color; }).join('|');
    if (!force && key === bgKey && bg) return;
    if (!bg) bg = makeCanvas(W, H);
    if (!force && bgKey) {
      if (!bgOld) bgOld = makeCanvas(W, H);
      const t = bgOld; bgOld = bg; bg = t;
      bgFade = 1;
    } else bgFade = 0;
    const g = bg.getContext('2d');
    g.setTransform(1, 0, 0, 1, 0, 0);
    g.imageSmoothingEnabled = true;
    g.fontVariantNumeric = 'tabular-nums';
    g.fillStyle = NIGHT;
    g.fillRect(0, 0, W, H);
    if (match.versus) paintDuoBackground(g); else paintSoloBackground(g);
    bgKey = key;
  }

  // ---------- Live layers ----------
  // Coral danger wash fading down from y: stepped solid bands stay on the fillRect fast path.
  function wash(x, y, w, h, a, bands) {
    const bh = Math.ceil(h / bands);
    for (let i = 0; i < bands; i++) {
      const al = a * (1 - (i + 0.5) / bands);
      if (al < 0.004) break;
      ctx.fillStyle = rgba(CORAL, al.toFixed(3));
      ctx.fillRect(x, y + i * bh, w, Math.min(bh, h - i * bh));
    }
  }
  function bloomSprite(w, h) {
    return cached('bloom' + w + 'x' + h, w, h, function (g) {
      const r = g.createRadialGradient(w / 2, h * 0.8, 0, w / 2, h * 0.8, h * 0.8);
      r.addColorStop(0, 'rgba(255,220,170,0.26)');
      r.addColorStop(1, 'rgba(255,220,170,0)');
      g.fillStyle = r;
      g.fillRect(0, 0, w, h);
    });
  }
  // A horizontal line that fades out at both ends; straight strings and card rules are blits of these.
  function fadeBar(col, w, a, h) {
    const q = Math.round(a * 100);
    return cached('bar' + col + w + '_' + q + '_' + (h || 1), w, h || 1, function (g, cw, ch) {
      const gr = g.createLinearGradient(0, 0, cw, 0);
      gr.addColorStop(0, rgba(col, 0));
      gr.addColorStop(0.1, rgba(col, q / 100));
      gr.addColorStop(0.9, rgba(col, q / 100));
      gr.addColorStop(1, rgba(col, 0));
      g.fillStyle = gr;
      g.fillRect(0, 0, cw, ch);
    });
  }
  function pulseTail(col, dir) {
    return cached('tail' + col + dir, 170, 5, function (g) {
      const gr = g.createLinearGradient(0, 0, 170, 0);
      gr.addColorStop(dir > 0 ? 0 : 1, rgba(col, 0));
      gr.addColorStop(dir > 0 ? 1 : 0, rgba(col, 0.95));
      g.fillStyle = gr;
      g.fillRect(0, 0, 170, 5);
    });
  }
  function pulseOrb(col) {
    return cached('orb' + col, 22, 22, function (g) {
      g.imageSmoothingEnabled = true;
      g.fillStyle = rgba(col, 0.35);
      g.beginPath();
      g.arc(11, 11, 11, 0, Math.PI * 2);
      g.fill();
      g.fillStyle = 'rgba(255,255,255,0.95)';
      g.beginPath();
      g.arc(11, 11, 5, 0, Math.PI * 2);
      g.fill();
    });
  }

  function renderStack(p) {
    const cell = p.L.cell;
    const g = p.stackCanvas.getContext('2d');
    g.clearRect(0, 0, COLS * cell, VIS * cell);
    const hide = p.clearFx ? p.clearFx.rows : null;
    for (let r = HIDDEN; r < ROWS; r++) {
      if (hide && hide.indexOf(r) !== -1) continue;
      const row = p.grid[r];
      const y = (r - HIDDEN) * cell;
      for (let c = 0; c < COLS; c++) {
        if (row[c] !== 0) g.drawImage(cellSprite(p, row[c], cell), c * cell, y);
      }
    }
    p.stackDirty = false;
  }

  function boardOffset(p) {
    let x = 0, y = 0;
    if (p.sway > 0.3) x = Math.round(p.sway * Math.sin(clock * 0.09));
    if (p.shakeT > 0) { const k = p.shakeT / p.shakeDur; y = Math.round(p.shakeMag * k * k); }
    return [x, y];
  }

  // Well furniture that moves: bloom, the coral danger wash, rails that warm with danger, and the "free string"
  // on the left rail (the empty space above the stack, shortening as it climbs).
  // Coral ceiling: a solid line under the entry rows, the spawn columns tinted, and a plain-language cue.
  // It rides on cell occupancy rather than smoothed height, so a fast stack cannot outrun it.
  function renderEntryWarning(p, x, y, w, cell, k) {
    const pulse = 0.75 + 0.25 * Math.sin(clock / 140);
    const zh = WARN_ROWS * cell, sx = x + SPAWN_X * cell;
    ctx.globalAlpha = Math.min(1, k) * 0.2 * pulse;
    ctx.fillStyle = CORAL;
    ctx.fillRect(sx, y, 4 * cell, zh);
    ctx.globalAlpha = Math.min(1, k) * 0.9;
    ctx.fillRect(x, y + zh - 1, w, 3);
    ctx.globalAlpha = Math.min(1, k) * pulse;
    ctx.textAlign = 'center';
    ctx.textBaseline = 'alphabetic';
    ctx.font = p.classic ? FACE.mono(18) : FACE.label(22);
    ctx.lineJoin = 'round';
    ctx.lineWidth = 6;
    ctx.strokeStyle = rgba(NIGHT, 0.9);
    const msg = p.alive ? 'Keep the top clear' : 'Blocked at the top';
    ctx.strokeText(msg, x + w / 2, y - 12, w - 8);
    ctx.fillStyle = CORAL;
    ctx.fillText(msg, x + w / 2, y - 12, w - 8);
    ctx.globalAlpha = 1;
  }

  function renderWellLive(p) {
    const L = p.L, cell = L.cell, w = COLS * cell, h = VIS * cell;
    const off = boardOffset(p), x = L.wx + off[0], y = L.wy + off[1];
    const hs = p.hs;
    if (p.bloom > 0.01) {
      ctx.globalAlpha = Math.min(1, p.bloom);
      ctx.drawImage(bloomSprite(w, h), x, y);
    }
    ctx.globalAlpha = 1;
    if (hs.danger > 0.02) wash(x, y, w, Math.round(h * 0.45), Math.min(0.3, 0.16 * hs.danger), 10);
    ctx.fillStyle = hs.danger > 0.3 ? rgba(mix(INK, CORAL, Math.min(1, hs.danger)), 0.3) : 'rgba(239,228,204,0.14)';
    ctx.fillRect(x - 3, y, 1, h);
    ctx.fillRect(x + w + 2, y, 1, h);
    if (p.L !== TITLE_L && hs.warn > 0.02) renderEntryWarning(p, x, y, w, cell, hs.warn);
    if (p.cpu || !p.alive) return;
    let top = ROWS;
    for (let r = HIDDEN; r < ROWS; r++) if (p.grid[r].some(function (v) { return v !== 0; })) { top = r; break; }
    const yb = y + (top - HIDDEN) * cell, len = yb - y;
    if (len <= 4) return;
    const crit = hs.layer === 3;
    const fr = 0.012 + (1 - len / h) * 0.03;
    const amp = 0.8 + heightState.beat * 1.5 + (crit ? 1.2 * Math.abs(Math.sin(clock * 0.0346)) : 0);
    const wob = Math.sin(clock * fr * 6) * amp;
    ctx.imageSmoothingEnabled = true;
    ctx.beginPath();
    for (let i = 0; i <= 24; i++) {
      const u = i / 24;
      const xx = x - 3 + Math.sin(Math.PI * u) * wob, yy = y + u * len;
      if (i) ctx.lineTo(xx, yy); else ctx.moveTo(xx, yy);
    }
    const hot = hs.layer >= 2;
    ctx.strokeStyle = hot ? rgba(CORAL, 0.75) : 'rgba(239,228,204,0.6)';
    ctx.lineWidth = 1.5;
    ctx.stroke();
    ctx.fillStyle = hot ? CORAL : INK;
    ctx.beginPath();
    ctx.arc(x - 3, yb, 2.5, 0, Math.PI * 2);
    ctx.fill();
    ctx.imageSmoothingEnabled = false;
  }

  // Straight strings are blits of one cached bar; only a vibrating string becomes a polyline, stroked solid in
  // the middle with dimmer end runs (a gradient stroke costs twice as much on the CPU rasterizer).
  const STRING_DIM = [1, 0.92, 0.82, 0.66];
  const strPts = new Float32Array(41);
  let sagLayer = null;
  function strokeRun(g, xa, step, i0, i1, color) {
    g.beginPath();
    g.moveTo(xa + i0 * step, strPts[i0]);
    for (let i = i0 + 1; i <= i1; i++) g.lineTo(xa + i * step, strPts[i]);
    g.strokeStyle = color;
    g.stroke();
  }
  function strokeString(g, xa, len, N, col, al, lw) {
    const e = N / 10, step = len / N;
    g.lineWidth = lw;
    strokeRun(g, xa, step, e, N - e, rgba(col, al.toFixed(3)));
    const dim = rgba(col, (al * 0.4).toFixed(3));
    strokeRun(g, xa, step, 0, e, dim);
    strokeRun(g, xa, step, N - e, N, dim);
  }
  // After a top-out the strings settle into a static sag; draw it once and blit it under the result card.
  function sagSprite(L, a0, classic) {
    if (sagLayer) return sagLayer;
    const xa = L.span[0], len = L.span[1] - xa, top = L.wy - 10;
    sagLayer = makeCanvas(len, VIS * L.cell + 60);
    const g = sagLayer.getContext('2d');
    g.imageSmoothingEnabled = true;
    g.lineCap = 'round';
    g.translate(-xa, -top);
    for (let r = HIDDEN; r < ROWS; r++) {
      const vr = r - HIDDEN, y0 = rowY(L, r), sag = 0.35 + 0.65 * vr / 19;
      for (let i = 0; i <= 40; i++) {
        const y = y0 + sag * 34 * Math.sin(Math.PI * i / 40);
        strPts[i] = classic ? Math.round(y / 3) * 3 : y;
      }
      strokeString(g, xa, len, 40, INK, a0, 1);
    }
    return sagLayer;
  }
  // Critical tremor on a resting string is tiny (under 2px), so it is quantized and drawn from cached sprites.
  const TREM_STEPS = 10;
  function tremSprite(len, tq, pq, a0, classic) {
    return cached('trem' + len + '|' + tq + '|' + pq + '|' + a0.toFixed(3) + (classic ? 'c' : ''), len, 10, function (g) {
      g.imageSmoothingEnabled = true;
      g.lineCap = 'round';
      g.lineJoin = 'round';
      const amp = tq / 4, ph = pq / TREM_STEPS * Math.PI * 2;
      for (let i = 0; i <= 20; i++) {
        const u = i / 20, y = 5 + amp * Math.sin(u * 37 + ph) * Math.sin(Math.PI * u);
        strPts[i] = classic ? Math.round(y / 3) * 3 + 2 : y;
      }
      strokeString(g, 0, len, 20, INK, a0, 1);
    });
  }
  function renderStrings() {
    const L = players[0].L, xa = L.span[0], xb = L.span[1], len = xb - xa;
    const classic = match.classic, inPlay = phase === 'play';
    let dz = 0;
    if (inPlay) for (const p of players) if (!p.cpu && p.hs.danger > dz) dz = p.hs.danger;
    const layer = heightState.layer;
    const a0 = (classic ? 0.08 : 0.15) * (inPlay ? STRING_DIM[layer] : 1) * (L.focus ? 0.85 : 1);
    const bar = fadeBar(INK, len, a0, 1);
    const barA = 0.7 + heightState.beat * 0.3;
    const crit = layer === 3 ? 0.55 + 0.45 * Math.sin(clock * 0.0346) : 1;
    if (stringFx.sagT > 950 && !dz) {
      let quiet = true;
      for (let r = HIDDEN; r < ROWS && quiet; r++) {
        const s = strings[r];
        if (s.pulse || s.a * Math.exp(-s.age / s.tau) >= 0.3) quiet = false;
      }
      if (quiet) { ctx.globalAlpha = 1; ctx.drawImage(sagSprite(L, a0, classic), xa, L.wy - 10); return; }
    }
    let smooth = false;
    for (let r = HIDDEN; r < ROWS; r++) {
      const s = strings[r], y0 = rowY(L, r), vr = r - HIDDEN;
      const amp = s.a * Math.exp(-s.age / s.tau);
      const trem = dz > 0.05 && vr < 6 ? dz * (6 - vr) / 6 * 1.5 * crit : 0;
      const sag = stringFx.sag * (0.35 + 0.65 * vr / 19);
      if (amp < 0.3 && trem < 0.15 && sag < 0.01) {
        ctx.globalAlpha = barA;
        ctx.drawImage(bar, xa, Math.round(y0 - 0.5));
        continue;
      }
      if (amp < 0.3 && sag < 0.01) {
        const ph = ((clock * 0.035 + r * 1.7) / (Math.PI * 2)) % 1;
        ctx.globalAlpha = barA;
        ctx.drawImage(tremSprite(len, Math.max(1, Math.round(trem * 4)), Math.floor(ph * TREM_STEPS), a0, classic), xa, Math.round(y0) - 5);
        continue;
      }
      if (!smooth) { smooth = true; ctx.imageSmoothingEnabled = true; ctx.lineCap = 'round'; ctx.lineJoin = 'round'; }
      const lit = Math.round(clamp(amp / 6, 0, 1) * 8) / 8;
      const cw = Math.cos(s.age * 0.06);
      const N = amp > 2 || s.jit || sag > 0.05 ? 40 : 20;
      for (let i = 0; i <= N; i++) {
        const u = i / N, env = Math.sin(Math.PI * u);
        let y = y0 + amp * Math.sin(Math.PI * u * s.k) * cw + sag * 34 * env;
        if (s.jit) y += amp * 0.35 * Math.sin(u * 60 + s.age * 0.09) * env;
        if (trem) y += trem * Math.sin(u * 37 + clock * 0.035 + r * 1.7) * env;
        strPts[i] = classic ? Math.round(y / 3) * 3 : y;
      }
      const col = s.col && lit > 0 ? mix(INK, s.col, Math.min(1, lit * 1.4)) : INK;
      const al = Math.min(1, a0 + lit * 0.85);
      ctx.globalAlpha = 1;
      strokeString(ctx, xa, len, N, col, al, 1 + lit * 2.2);
    }
    if (smooth) ctx.imageSmoothingEnabled = false;
    for (let r = HIDDEN; r < ROWS; r++) {
      const pl = strings[r].pulse;
      if (!pl) continue;
      const k = easeOut(pl.t / pl.dur), x = pl.x0 + (pl.x1 - pl.x0) * k, y = rowY(L, r);
      const dir = pl.x1 > pl.x0 ? 1 : -1;
      ctx.globalAlpha = clamp(pl.t > pl.dur ? 1 - (pl.t - pl.dur) / 200 : 1, 0, 1);
      ctx.drawImage(pulseTail(pl.col, dir), Math.round(dir > 0 ? x - 170 : x), Math.round(y - 2.5));
      ctx.drawImage(pulseOrb(pl.col), Math.round(x - 11), Math.round(y - 11));
    }
    ctx.globalAlpha = 1;
  }

  function renderBoard(p) {
    const L = p.L, cell = L.cell;
    const off = boardOffset(p);
    const ox = L.wx + off[0], oy = L.wy + off[1];
    const bw = COLS * cell, bh = VIS * cell;
    if (p.stackDirty) renderStack(p);

    if (p.dropOn) {
      // Settling or rising rows stay inside the well (a big garbage rise starts them below the floor).
      ctx.save();
      ctx.beginPath();
      ctx.rect(ox, oy, bw, bh);
      ctx.clip();
      for (let r = HIDDEN; r < ROWS; r++) {
        if (!p.grid[r].some(function (v) { return v !== 0; })) continue;
        const sy = (r - HIDDEN) * cell;
        ctx.drawImage(p.stackCanvas, 0, sy, bw, cell, ox, Math.round(oy + (r - HIDDEN - p.drop[r]) * cell), bw, cell);
      }
      ctx.restore();
    } else ctx.drawImage(p.stackCanvas, ox, oy);

    const fx = p.clearFx;
    if (fx && fx.classic) {
      // Classic clear: a center-out wipe, two columns every 4 frames; a quad strobes the cleared rows.
      const gone = Math.min(5, Math.floor(fx.f / 4) + 1);
      const strobe = fx.n >= 4 && Math.floor(fx.f / 3) % 2 === 0;
      for (let i = 0; i < fx.rows.length; i++) {
        const r = fx.rows[i];
        if (r < HIDDEN) continue;
        const y = oy + (r - HIDDEN) * cell;
        for (let c = 0; c < COLS; c++) {
          if (c >= 5 - gone && c < 5 + gone) continue;
          const ci = fx.cells[i][c];
          if (ci) ctx.drawImage(cellSprite(p, ci, cell), ox + c * cell, y);
        }
        if (strobe) {
          ctx.globalAlpha = 0.35;
          ctx.fillStyle = '#ffffff';
          ctx.fillRect(ox, y, bw, cell);
          ctx.globalAlpha = 1;
        }
      }
    } else if (fx) {
      // Sweep out from the landing column, then squash each row into a bright string.
      const k = fx.t / fx.dur;
      const sweep = clamp(k / 0.34, 0, 1), squash = clamp((k - 0.34) / 0.3, 0, 1);
      const fl = flashSprite(cell, false);
      for (let i = 0; i < fx.rows.length; i++) {
        const r = fx.rows[i];
        if (r < HIDDEN) continue;
        const y = oy + (r - HIDDEN) * cell;
        if (squash <= 0) {
          for (let c = 0; c < COLS; c++) {
            const ci = fx.cells[i][c];
            if (ci) ctx.drawImage(matteSprite(ci, cell), ox + c * cell, y);
            const lit = clamp((sweep - Math.abs(c + 0.5 - fx.ox) / 10 * 1.6) * 3, 0, 1);
            if (lit > 0) { ctx.globalAlpha = lit * 0.85; ctx.drawImage(fl, ox + c * cell, y); ctx.globalAlpha = 1; }
          }
        } else {
          const hh = Math.max(2, Math.round((cell - 2) + (2 - (cell - 2)) * easeOut(squash)));
          ctx.globalAlpha = 1 - squash * 0.4;
          ctx.fillStyle = '#fff6e4';
          ctx.fillRect(ox, Math.round(y + cell / 2 - hh / 2), bw, hh);
          ctx.globalAlpha = 1;
        }
      }
    }

    for (const tr of p.trails) {
      const k = tr.t / tr.dur;
      const top = Math.max(HIDDEN, tr.top), bottom = tr.bottom;
      if (bottom <= top) continue;
      const x = ox + tr.x * cell + Math.round(cell * 0.18);
      const y0 = oy + (top - HIDDEN) * cell;
      const hgt = (bottom - top) * cell;
      ctx.fillStyle = CELL_COLOR[tr.ci];
      for (let band = 0; band < 3; band++) {
        const f = band / 3;
        ctx.globalAlpha = 0.08 * (1 - k);
        ctx.fillRect(x, Math.round(y0 + hgt * f), Math.round(cell * 0.64), Math.round(hgt * (1 - f)));
      }
      ctx.globalAlpha = 1;
    }

    const a = p.active;
    if (a && p.alive) {
      const cells = cellsOf(p, a.type, a.rot);
      const ci = TYPE_CI[a.type];
      if (match.ghost) {
        const gy = ghostY(p);
        if (gy > a.y) {
          const gs = ghostCellSprite(ci, cell);
          for (let i = 0; i < 4; i++) {
            const yy = gy + cells[i][1];
            if (yy < HIDDEN) continue;
            ctx.drawImage(gs, ox + (a.x + cells[i][0]) * cell, oy + (yy - HIDDEN) * cell);
          }
        }
      }
      const spr = cellSprite(p, ci, cell);
      for (let i = 0; i < 4; i++) {
        const yy = a.y + cells[i][1];
        if (yy < HIDDEN) continue;
        ctx.drawImage(spr, ox + (a.x + cells[i][0]) * cell, oy + (yy - HIDDEN) * cell);
      }
      if (!p.classic && p.lockT > 0 && grounded(p)) {
        ctx.globalAlpha = clamp((p.lockT / LOCK_DELAY) * 0.35, 0, 0.35);
        const fl = flashSprite(cell, false);
        for (let i = 0; i < 4; i++) {
          const yy = a.y + cells[i][1];
          if (yy < HIDDEN) continue;
          ctx.drawImage(fl, ox + (a.x + cells[i][0]) * cell, oy + (yy - HIDDEN) * cell);
        }
        ctx.globalAlpha = 1;
      }
    }

    // Critical: outline where the next piece will spawn.
    if (p.hs.layer === 3 && p.alive && p.queue.length) {
      const t = p.queue[0];
      const cells = p.classic ? CLASSIC_ROT[t][CLASSIC_ROT_SPAWN[t]] : SHAPES[t][0];
      const sx = p.classic ? CLASSIC_SPAWN_X : SPAWN_X, sy = p.classic ? HIDDEN : 1;
      ctx.strokeStyle = rgba(CORAL, (0.45 + 0.35 * Math.sin(clock / 110)).toFixed(3));
      ctx.lineWidth = 2;
      for (let i = 0; i < 4; i++) {
        const yy = sy + cells[i][1];
        if (yy < HIDDEN) continue;
        ctx.strokeRect(ox + (sx + cells[i][0]) * cell + 3, oy + (yy - HIDDEN) * cell + 3, cell - 6, cell - 6);
      }
    }

    if (p.lockFlash) {
      ctx.globalAlpha = 0.5 * (1 - p.lockFlash.t / p.lockFlash.dur);
      const fl = flashSprite(cell, p.classic);
      for (const c of p.lockFlash.cells) {
        if (c[1] < HIDDEN) continue;
        const fy = oy + (c[1] - HIDDEN - (p.drop[c[1]] || 0)) * cell;
        if (fy + cell > oy + bh + 0.5) continue; // still below the floor during a garbage rise
        ctx.drawImage(fl, ox + c[0] * cell, fy);
      }
      ctx.globalAlpha = 1;
    }

    if (p.echo) {
      const k = p.echo.t / 800, row = p.echo.row;
      ctx.fillStyle = '#fff0d6';
      for (let i = 0; i < 4; i++) {
        const kk = clamp(k * 1.4 - i * 0.12, 0, 1);
        if (kk <= 0 || kk >= 1) continue;
        const y = rowY(L, row) + off[1] - kk * (row - HIDDEN) * cell * 0.95;
        ctx.globalAlpha = (1 - kk) * 0.55;
        ctx.fillRect(ox - 14, Math.round(y - 1), bw + 28, 2);
      }
      ctx.globalAlpha = 1;
    }

    if (!p.alive) {
      const n = Math.min(VIS, Math.ceil(clamp(p.deadT / 900, 0, 1) * 1.2 * VIS));
      if (n > 0) {
        ctx.fillStyle = rgba(NIGHT, 0.55);
        ctx.fillRect(L.wx, L.wy, bw, n * cell);
      }
    }
  }

  function renderCallouts(p) {
    const L = p.L, cx = L.wx + (COLS * L.cell) / 2, maxW = COLS * L.cell - 8;
    const rival = match.versus && p.idx === 1;
    ctx.textAlign = 'center';
    ctx.textBaseline = 'alphabetic';
    ctx.lineJoin = 'round';
    ctx.lineWidth = 6;
    ctx.strokeStyle = rgba(NIGHT, 0.85);
    for (const co of p.callouts) {
      const k = co.t / co.dur;
      const a = co.t < 120 ? co.t / 120 : 1 - clamp((co.t - 800) / 500, 0, 1);
      const y = Math.round(rowY(L, clamp(co.row, 4, 19)) - 8 - easeOut(k) * 16);
      const size = Math.round(rival ? co.size * 0.75 : co.size);
      ctx.globalAlpha = clamp(a, 0, 1);
      ctx.font = p.classic ? FACE.digits(Math.max(22, Math.round(size * 0.8))) : FACE.display(size);
      ctx.strokeText(co.text, cx, y, maxW);
      ctx.fillStyle = co.color || INK;
      ctx.fillText(co.text, cx, y, maxW);
      if (co.sub) {
        ctx.font = FACE.label(22);
        ctx.strokeText(co.sub, cx, y + 28, maxW);
        ctx.fillStyle = GOLD;
        ctx.fillText(co.sub, cx, y + 28, maxW);
      }
    }
    ctx.globalAlpha = 1;
  }

  function renderHold(p, cx, cy, s) {
    if (!p.hold) return;
    const alpha = p.holdUsed ? 0.35 : 1;
    const pop = 1 - p.holdAnim * 0.25;
    if (pop === 1) { drawPreview(ctx, p, p.hold, cx, cy, s, alpha); return; }
    ctx.save();
    ctx.translate(Math.round(cx), Math.round(cy));
    ctx.scale(pop, pop);
    drawPreview(ctx, p, p.hold, 0, 0, s, alpha);
    ctx.restore();
  }
  // First preview at full size on row ~4, the rest smaller, sliding up one slot as a piece spawns.
  function renderQueue(p, cx, L, firstS, restS, step, count) {
    const c = L.cell, spacing = step * c;
    const slide = p.queueAnim * spacing;
    for (let i = 0; i < count; i++) {
      const t = p.queue[i];
      if (!t) continue;
      const last = i === count - 1;
      const y = i === 0 ? rowY(L, 4) - c * 0.2 : rowY(L, 6.3 + (i - 1) * step);
      const alpha = (i === 0 ? 1 : 0.8) * (last ? 1 - p.queueAnim : 1);
      if (alpha <= 0.02) continue;
      drawPreview(ctx, p, t, cx, Math.round(y + (last ? 0 : slide)), i === 0 ? firstS : restS, alpha);
    }
  }

  function renderSoloHud(p) {
    const L = p.L, c = L.cell, classic = p.classic;
    if (classic) {
      const ns = Math.round(c * 0.85);
      if (p.queue.length) {
        const pop = p.queueAnim > 0 ? 1 - p.queueAnim * 0.18 : 1;
        ctx.save();
        ctx.translate(L.rx + 2 * ns, Math.round(rowY(L, 5)));
        if (pop !== 1) ctx.scale(pop, pop);
        drawPreview(ctx, p, p.queue[0], 0, 0, ns, 1);
        ctx.restore();
      }
    } else {
      const hs = Math.round(c * 0.8), rs = Math.round(c * 0.55);
      renderHold(p, L.lx - 2 * hs, rowY(L, 4) - c * 0.2, hs);
      renderQueue(p, L.rx + 2 * hs, L, hs, rs, 2.05, QUEUE_SHOWN);
    }
    const slots = soloSlots(p, L);
    for (const sl of slots) hudValue(sl.value, sl.x, rowY(L, sl.r + 2), sl.align, sl.size, sl.color, classic);
    if (L.focus) return;
    const nb = bestNote(p);
    if (nb) {
      ctx.font = FACE.body(18);
      ctx.fillStyle = nb[1];
      ctx.textAlign = 'left';
      ctx.fillText(nb[0], L.rx, Math.round(rowY(L, 16 + (slots.rightCount - 1) * 4 + 1.5) - 6));
    }
  }

  function renderDuoHud(p) {
    const L = p.L, c = L.cell;
    const hs = Math.round(c * 0.75), rs = Math.round(c * 0.55);
    if (!p.cpu) renderHold(p, L.lx - 2 * hs, rowY(L, 4) - c * 0.2, hs);
    renderQueue(p, L.rx + 2 * hs, L, hs, rs, 2.2, 4);
    if (!focusMode) {
      const x = p.idx === 0 ? L.lx : L.rx, al = p.idx === 0 ? 'right' : 'left';
      hudValue(fmtInt(p.shownScore), x, rowY(L, 16), al, 28);
      hudValue(String(shownLines(p)), x, rowY(L, 20), al, 28);
    }
    const cx = L.wx + (COLS * c) / 2, by = L.wy + VIS * c;
    ctx.font = FACE.body(18);
    ctx.fillStyle = INK_DIM;
    ctx.textAlign = 'center';
    ctx.fillText(p.sent + ' sent', cx, by + 62);
    let pending = 0;
    for (const g of p.incoming) pending += g.n;
    if (pending > 0) {
      const h = Math.min(VIS, pending) * c;
      const mw = 5 + Math.round(p.meterPop * 6);
      ctx.globalAlpha = 0.75 + 0.25 * Math.sin(clock / 90);
      ctx.fillStyle = pending >= 4 ? CORAL : GOLD;
      ctx.fillRect(L.wx - 7 - mw, L.wy + VIS * c - h, mw, h);
      ctx.globalAlpha = 1;
    }
  }
  function renderDuoCenter() {
    const p = players[0];
    ctx.textAlign = 'center';
    ctx.font = FACE.stat(26);
    ctx.fillStyle = INK;
    ctx.fillText(fmtTime(p.time, false), 640, 56);
    ctx.font = FACE.body(18);
    ctx.fillStyle = INK_DIM;
    ctx.fillText('Speed ' + p.level, 640, 82);
  }

  function outlinedText(str, x, y, font, color, alpha) {
    ctx.globalAlpha = alpha;
    ctx.font = font;
    ctx.textAlign = 'center';
    ctx.textBaseline = 'alphabetic';
    ctx.lineJoin = 'round';
    ctx.lineWidth = 6;
    ctx.strokeStyle = rgba(NIGHT, 0.85);
    ctx.strokeText(str, x, y);
    ctx.fillStyle = color;
    ctx.fillText(str, x, y);
    ctx.globalAlpha = 1;
  }
  function renderCountdown() {
    const go = match.countdown <= 500;
    const local = go ? 500 - match.countdown : COUNTDOWN_MS - match.countdown;
    for (const p of players) {
      const L = p.L, cx = L.wx + (COLS * L.cell) / 2, cy = Math.round(rowY(L, 11));
      const big = L.cell >= 29 ? 1 : 0.8;
      if (!go) {
        outlinedText(p.classic ? 'READY' : 'Ready', cx, cy, p.classic ? FACE.digits(Math.round(30 * big)) : FACE.stat(Math.round(34 * big)), INK_DIM, clamp(local / 200, 0, 1));
      } else {
        const pop = 1 + 0.25 * (1 - easeOut(local / 180));
        ctx.save();
        ctx.translate(cx, cy);
        ctx.scale(pop, pop);
        outlinedText(p.classic ? 'GO' : 'Go', 0, 0, p.classic ? FACE.digits(Math.round(40 * big)) : FACE.display(Math.round(46 * big)), GOLD, 1);
        ctx.restore();
      }
    }
  }

  const PAUSE_ITEMS = ['RESUME', 'FOCUS', 'MUSIC', 'RESTART', 'LOBBY'];
  function pauseLabel(item) {
    if (item === 'FOCUS') return 'Focus mode: ' + (focusMode ? 'On' : 'Off');
    if (item === 'MUSIC') return 'Music: ' + musicPref;
    return item.charAt(0) + item.slice(1).toLowerCase();
  }
  const OVER_ITEMS = ['REMATCH', 'LOBBY'];

  // A menu item sits on its own string; the focused one is lit in the mode's color with a cell marker.
  function menuItem(label, cx, y, w, on) {
    const col = MODE_INK[match.mode];
    ctx.drawImage(on ? fadeBar(col, w, 0.7, 2) : fadeBar(INK, w, 0.12, 1), Math.round(cx - w / 2), Math.round(y + 12));
    ctx.font = on ? FACE.stat(28) : FACE.stat(24);
    ctx.textAlign = 'center';
    ctx.textBaseline = 'alphabetic';
    ctx.fillStyle = on ? INK : 'rgba(239,228,204,0.5)';
    ctx.fillText(label, cx, y);
    if (!on) return;
    const tw = ctx.measureText(label).width;
    ctx.drawImage(matteSprite(MODE_PIECE[match.mode], 18), Math.round(cx - tw / 2 - 32), Math.round(y - 19));
  }
  function renderPauseCard() {
    ctx.fillStyle = rgba(NIGHT, 0.84);
    ctx.fillRect(0, 0, W, H);
    ctx.textAlign = 'center';
    ctx.textBaseline = 'alphabetic';
    ctx.font = FACE.display(48);
    ctx.fillStyle = INK;
    ctx.fillText('Paused', 640, 186);
    ctx.font = FACE.label(18);
    ctx.fillStyle = MODE_INK[match.mode];
    ctx.fillText(MODE_NAME[match.mode], 640, 222);
    ctx.font = FACE.body(18);
    ctx.fillStyle = INK_FAINT;
    ctx.fillText(lastInputSiri ? 'Toggle Focus above, or press Menu to resume' : 'Press F or click a stick to toggle Focus', 640, 650);
  }
  function renderPauseMenu() {
    for (let i = 0; i < PAUSE_ITEMS.length; i++) menuItem(pauseLabel(PAUSE_ITEMS[i]), 640, 292 + i * 64, 360, match.menuSel === i);
  }

  // Result band: a strip of ground across the strings, ruled top and bottom by two bright strings. The card's
  // content is static once a match ends, so it is painted once into `overLayer` and blitted with the rise.
  let overLayer = null;
  let overFor = null;
  function overMenu(cx, y, gap) {
    for (let i = 0; i < OVER_ITEMS.length; i++) {
      const label = OVER_ITEMS[i].charAt(0) + OVER_ITEMS[i].slice(1).toLowerCase();
      menuItem(label, cx + (i === 0 ? -gap : gap), y, 180, match.menuSel === i);
    }
  }
  function overGeom() {
    if (match.versus) {
      const L = players[0].L;
      return { xa: L.span[0] + 140, xb: L.span[1] - 140, y1: 250, y2: 556, top: 140 };
    }
    const L = players[0].L;
    return { xa: Math.min(L.span[0], 330), xb: Math.max(L.span[1], 950), y1: 196, y2: 524, top: 186 };
  }
  function paintBand(g, G, top) {
    g.fillStyle = NIGHT;
    g.fillRect(G.xa, G.y1 - top, G.xb - G.xa, G.y2 - G.y1);
    const rule = fadeBar(INK, G.xb - G.xa, 0.5, 2);
    g.drawImage(rule, G.xa, G.y1 - top - 1);
    g.drawImage(rule, G.xa, G.y2 - top - 1);
    g.textAlign = 'center';
    g.textBaseline = 'alphabetic';
  }
  function paintOverSolo(g, G) {
    const p = players[0], m = match.mode, top = G.top, cx = 640, y1 = G.y1 - top, w = G.xb - G.xa - 40;
    paintBand(g, G, top);
    let label, big, stats;
    if (m === MODE.SPRINT) {
      label = p.done ? SPRINT_LINES + ' lines' : 'Topped out';
      big = p.done ? fmtTime(p.time, true) : shownLines(p) + ' / ' + SPRINT_LINES;
      stats = [p.stats.pieces + ' pieces', pps(p) + ' pieces/sec', 'Score ' + fmtInt(p.score)];
    } else if (m === MODE.ULTRA) {
      label = p.done ? 'Time' : 'Topped out';
      big = fmtInt(p.score);
      stats = [shownLines(p) + ' lines', pps(p) + ' pieces/sec', p.stats.quads + ' quads'];
    } else if (m === MODE.RELAX) {
      label = 'Session';
      big = shownLines(p) + ' lines';
      stats = ['Score ' + fmtInt(p.score), fmtTime(p.time, false), 'Level ' + p.level];
    } else if (p.classic) {
      label = p.level >= CLASSIC_KILLSCREEN ? 'KILLSCREEN' : 'GAME OVER';
      big = zeroPad(p.score, 6);
      stats = ['LEVEL ' + zeroPad(p.startLevel, 2) + ' TO ' + zeroPad(p.level, 2), 'LINES ' + zeroPad(p.lines, 3), 'QUAD RATE ' + Math.round(quadRate(p) * 100) + '%'];
    } else {
      label = p.done ? MARATHON_LINES + ' lines' : 'Topped out';
      big = fmtInt(p.score);
      stats = ['Level ' + p.level, shownLines(p) + ' lines', fmtTime(p.time, false)];
    }
    g.font = p.classic ? FACE.mono(20) : FACE.label(20);
    g.fillStyle = p.done ? GOLD : INK_DIM;
    g.fillText(label, cx, y1 + 44);
    g.font = p.classic ? FACE.digits(52) : FACE.display(58);
    g.fillStyle = INK;
    g.fillText(big, cx, y1 + 112, w);
    if (BEST_KEYS[m]) {
      const best = bests[m] || 0, fresh = match.newBest;
      const str = fresh ? (p.classic ? 'NEW BEST' : 'New best') : best ? (p.classic ? 'BEST ' + zeroPad(best, 6) : 'Best ' + (m === MODE.SPRINT ? fmtTime(best, true) : fmtInt(best))) : '';
      if (str) {
        g.font = fresh ? FACE.stat(22) : FACE.body(18);
        g.fillStyle = fresh ? GOLD : INK_DIM;
        g.fillText(str, cx, y1 + 150);
      }
    }
    g.font = p.classic ? FACE.mono(18) : FACE.body(18);
    g.fillStyle = INK_DIM;
    g.fillText(stats.join('     '), cx, y1 + 196, w);
  }
  function duoStat(p, key) { return key === 'pieces' ? p.stats.pieces : key === 'lines' ? shownLines(p) : p[key]; }
  function paintOverDuo(g, G) {
    const top = G.top, cx = 640, y1 = G.y1 - top;
    for (const p of players) {
      const L = p.L, win = match.winner === p;
      g.font = FACE.display(win ? 40 : 30);
      g.textAlign = 'center';
      g.textBaseline = 'alphabetic';
      g.lineJoin = 'round';
      g.lineWidth = 6;
      g.strokeStyle = rgba(NIGHT, 0.85);
      const x = L.wx + (COLS * L.cell) / 2, y = Math.round(rowY(L, 5)) - top;
      g.strokeText(win ? 'Winner' : 'Topped out', x, y);
      g.fillStyle = win ? GOLD : INK_DIM;
      g.fillText(win ? 'Winner' : 'Topped out', x, y);
    }
    paintBand(g, G, top);
    g.font = FACE.display(30);
    g.fillStyle = GOLD;
    g.fillText(match.winner ? match.winner.name + ' wins' : 'Draw', cx, y1 + 46, 560);
    const A = players[0], B = players[1], colX = [cx - 170, cx + 170];
    g.font = FACE.label(18);
    g.fillStyle = A.color;
    g.fillText(A.name, colX[0], y1 + 86, 220);
    g.fillStyle = B.color;
    g.fillText(B.name, colX[1], y1 + 86, 220);
    const rows = [['Score', 'score'], ['Lines', 'lines'], ['Sent', 'sent'], ['Pieces', 'pieces']];
    for (let i = 0; i < rows.length; i++) {
      const ry = y1 + 124 + i * 32;
      const va = duoStat(A, rows[i][1]);
      const vb = duoStat(B, rows[i][1]);
      g.font = FACE.stat(22);
      g.fillStyle = va >= vb ? INK : INK_DIM;
      g.fillText(fmtInt(va), colX[0], ry);
      g.fillStyle = vb >= va ? INK : INK_DIM;
      g.fillText(fmtInt(vb), colX[1], ry);
      g.font = FACE.body(18);
      g.fillStyle = INK_DIM;
      g.fillText(rows[i][0], cx, ry);
    }
  }
  function renderOverCard() {
    const G = overGeom();
    if (overFor !== match || !overLayer) {
      freeCanvas(overLayer);
      overLayer = makeCanvas(W, G.y2 - G.top + 4);
      const g = overLayer.getContext('2d');
      g.imageSmoothingEnabled = true;
      g.fontVariantNumeric = 'tabular-nums';
      if (match.versus) paintOverDuo(g, G); else paintOverSolo(g, G);
      overFor = match;
    }
    const a = easeOut(match.overT / 400);
    ctx.fillStyle = rgba(NIGHT, (0.45 * a).toFixed(3));
    ctx.fillRect(0, 0, W, H);
    ctx.globalAlpha = a;
    ctx.drawImage(overLayer, 0, G.top + overRise());
    ctx.globalAlpha = 1;
  }
  function overRise() {
    return Math.round((1 - easeOut(match.overT / 380)) * 24);
  }
  function renderOverMenu() {
    const G = overGeom(), rise = overRise();
    ctx.globalAlpha = easeOut(match.overT / 400);
    overMenu(640, G.y2 + rise - (match.versus ? 44 : 48), match.versus ? 110 : 120);
    ctx.globalAlpha = 1;
  }

  // Pause and results freeze everything behind the menu, so the settled frame is captured once and the menu is
  // the only thing drawn live on top of it.
  let freezeSnap = null;
  let freezeKey = '';
  function freezeId() {
    if (phase === 'paused') return 'paused|' + focusMode + '|' + bgKey;
    if (phase === 'over' && match.overT > 1000) return 'over|' + focusMode + '|' + bgKey;
    return '';
  }
  function freeFreeze() {
    freeCanvas(freezeSnap);
    freezeSnap = null;
    freezeKey = '';
  }

  function renderScene() {
    ensureBackground(false);
    ctx.drawImage(bg, 0, 0);
    if (bgFade > 0 && bgOld) {
      ctx.globalAlpha = bgFade;
      ctx.drawImage(bgOld, 0, 0);
      ctx.globalAlpha = 1;
    }
    if (!match.classic && phase === 'play' && heightState.danger > 0.02) wash(0, 0, W, H / 2, 0.10 * heightState.danger, 12);
    for (const p of players) renderWellLive(p);
    renderStrings();
    for (const p of players) renderBoard(p);
    if (match.versus) {
      for (const p of players) renderDuoHud(p);
      if (!focusMode) renderDuoCenter();
    } else {
      renderSoloHud(players[0]);
    }
    for (const p of players) renderCallouts(p);
    if (phase === 'countdown') renderCountdown();
    else if (phase === 'paused') renderPauseCard();
    else if (phase === 'over') renderOverCard();
  }
  function renderMatch() {
    const id = freezeId();
    if (id && id === freezeKey && freezeSnap) {
      ctx.drawImage(freezeSnap, 0, 0);
    } else {
      renderScene();
      if (id && canvas.width === W && canvas.height === H) {
        if (!freezeSnap) freezeSnap = makeCanvas(W, H);
        freezeSnap.getContext('2d').drawImage(canvas, 0, 0);
        freezeKey = id;
      } else if (!id && freezeKey) {
        freezeKey = '';
      }
    }
    renderHints();
    if (phase === 'paused') renderPauseMenu();
    else if (phase === 'over') renderOverMenu();
  }

  // ---------- Title & lobby ----------
  // CouchKit.createLobby owns seats, READY state, settings and phone sync; this is only its TV face.
  // The title is the instrument at rest: a CPU plays a well by itself, its strings run under the whole screen,
  // and every menu row sits on one of them. Static layers: the ground (night, well bed, logo, tagline, QR) and
  // the menu (redrawn when the lobby signature changes). Per frame: the strings, the attract well and two blits.
  // After a long idle the menu fades away and only the logo and the playing well remain.
  const LOGO = {
    // The signed-off lockup: 積 at 90% of cap height beside "Tsumiki", Zen Kaku Gothic New Regular as outlines.
    // Cap height 100, baseline y = 0, y down, nonzero fill (brand/tsumiki-logo.json).
    mark: 'M36.19 -83.54L35.54 -83.28L34.88 -83.03L34.22 -82.78L33.56 -82.54L32.89 -82.31L32.23 -82.07L31.56 -81.86L30.89 -81.63L30.22 -81.43L29.56 -81.22L28.88 -81.01L28.22 -80.83L27.54 -80.63L26.87 -80.44L26.19 -80.26L25.52 -80.09L24.85 -79.92L24.18 -79.75L23.5 -79.59L22.83 -79.42L22.15 -79.27L21.48 -79.12L20.79 -78.97L20.12 -78.82L19.45 -78.68L18.77 -78.54L18.1 -78.4L17.42 -78.27L16.75 -78.14L16.07 -78L15.4 -77.87L14.72 -77.75L14.05 -77.63L13.37 -77.51L12.7 -77.39L12.03 -77.26L11.36 -77.15L10.68 -77.03L10.02 -76.92L9.34 -76.81L8.68 -76.69L8 -76.58L7.34 -76.47L6.67 -76.35L6.01 -76.23L5.34 -76.12L4.68 -76.01L3.7 -81.73L4.37 -81.86L5.03 -81.97L5.7 -82.08L6.37 -82.19L7.04 -82.31L7.7 -82.42L8.37 -82.53L9.03 -82.64L9.7 -82.76L10.36 -82.88L11.02 -82.99L11.69 -83.1L12.35 -83.22L13.01 -83.35L13.66 -83.47L14.33 -83.59L14.98 -83.71L15.64 -83.84L16.3 -83.97L16.95 -84.1L17.61 -84.23L18.25 -84.37L18.91 -84.5L19.56 -84.64L20.2 -84.79L20.85 -84.93L21.5 -85.08L22.14 -85.23L22.79 -85.39L23.43 -85.55L24.06 -85.72L24.7 -85.88L25.34 -86.05L25.98 -86.22L26.6 -86.4L27.23 -86.59L27.87 -86.78L28.49 -86.97L29.12 -87.17L29.73 -87.37L30.36 -87.58L30.98 -87.79L31.59 -88L32.21 -88.23L32.82 -88.46L33.43 -88.7L34.05 -88.94ZM3.88 -63.92L33.59 -63.92L33.59 -58.11L3.88 -58.11ZM18.64 -82.05L24.45 -82.05L24.45 -4.74L18.64 -4.74ZM24.13 -60.25L23.86 -59.39L23.57 -58.54L23.28 -57.68L22.99 -56.83L22.69 -55.97L22.38 -55.12L22.07 -54.27L21.75 -53.42L21.42 -52.57L21.09 -51.73L20.76 -50.89L20.42 -50.04L20.07 -49.2L19.73 -48.36L19.37 -47.52L19 -46.69L18.63 -45.86L18.25 -45.03L17.88 -44.2L17.49 -43.38L17.09 -42.55L16.7 -41.74L16.29 -40.92L15.87 -40.11L15.46 -39.3L15.03 -38.49L14.6 -37.69L14.16 -36.88L13.72 -36.09L13.27 -35.29L12.81 -34.5L12.34 -33.72L11.87 -32.94L11.4 -32.16L10.91 -31.38L10.42 -30.62L9.92 -29.85L9.42 -29.08L8.9 -28.32L8.39 -27.57L7.85 -26.82L7.32 -26.07L6.78 -25.33L6.23 -24.6L5.68 -23.87L5.12 -23.14L4.55 -22.43L0 -26.03L0.54 -26.73L1.07 -27.41L1.59 -28.09L2.11 -28.79L2.61 -29.48L3.12 -30.18L3.62 -30.89L4.1 -31.6L4.59 -32.31L5.06 -33.03L5.54 -33.75L6 -34.49L6.46 -35.22L6.91 -35.96L7.36 -36.7L7.8 -37.44L8.23 -38.19L8.66 -38.94L9.08 -39.7L9.49 -40.46L9.91 -41.21L10.31 -41.98L10.7 -42.75L11.1 -43.53L11.48 -44.31L11.86 -45.08L12.24 -45.87L12.61 -46.66L12.97 -47.45L13.34 -48.23L13.68 -49.03L14.03 -49.83L14.38 -50.62L14.71 -51.43L15.04 -52.23L15.37 -53.04L15.69 -53.85L16.01 -54.66L16.32 -55.47L16.61 -56.28L16.91 -57.11L17.21 -57.92L17.5 -58.74L17.79 -59.56L18.07 -60.39L18.34 -61.21L18.61 -62.05ZM23.81 -52.82L24.1 -52.51L24.39 -52.2L24.69 -51.89L24.98 -51.58L25.27 -51.27L25.57 -50.96L25.87 -50.65L26.17 -50.34L26.47 -50.03L26.76 -49.73L27.07 -49.42L27.37 -49.11L27.67 -48.8L27.97 -48.5L28.27 -48.19L28.57 -47.88L28.88 -47.57L29.18 -47.26L29.48 -46.95L29.79 -46.64L30.09 -46.32L30.4 -46.01L30.7 -45.7L31 -45.38L31.31 -45.07L31.61 -44.76L31.91 -44.44L32.22 -44.12L32.52 -43.8L32.82 -43.48L33.12 -43.16L33.42 -42.84L33.72 -42.52L34.02 -42.2L34.32 -41.87L34.62 -41.54L34.92 -41.21L35.21 -40.89L35.51 -40.55L35.8 -40.22L36.1 -39.88L36.39 -39.55L36.68 -39.21L36.97 -38.87L37.26 -38.53L37.54 -38.19L37.82 -37.85L33.34 -34.15L33.07 -34.48L32.81 -34.79L32.54 -35.11L32.26 -35.43L31.99 -35.75L31.72 -36.06L31.44 -36.38L31.16 -36.7L30.88 -37.01L30.6 -37.33L30.32 -37.63L30.03 -37.94L29.74 -38.26L29.46 -38.57L29.17 -38.88L28.88 -39.19L28.59 -39.5L28.3 -39.81L28 -40.12L27.71 -40.43L27.42 -40.74L27.12 -41.05L26.82 -41.35L26.52 -41.65L26.23 -41.96L25.93 -42.27L25.63 -42.58L25.33 -42.89L25.03 -43.2L24.72 -43.51L24.42 -43.82L24.12 -44.13L23.82 -44.44L23.51 -44.75L23.21 -45.06L22.91 -45.37L22.6 -45.67L22.3 -45.98L21.99 -46.3L21.69 -46.61L21.39 -46.93L21.08 -47.24L20.79 -47.56L20.49 -47.88L20.19 -48.2L19.88 -48.51L19.58 -48.82ZM37.33 -87.39L85.31 -87.39L85.31 -81.58L37.33 -81.58ZM39.96 -76.34L82.6 -76.34L82.6 -70.53L39.96 -70.53ZM57.72 -90L63.53 -90L63.53 -62.37L57.72 -62.37ZM36.58 -65.28L88.03 -65.28L88.03 -59.47L36.58 -59.47ZM39.72 -54.6L45.53 -54.6L45.53 -15.61L39.72 -15.61ZM39.72 -54.6L83.49 -54.6L83.49 -48.79L39.72 -48.79ZM77.68 -54.6L83.49 -54.6L83.49 -15.61L77.68 -15.61ZM42.63 -43.54L80.58 -43.54L80.58 -37.73L42.63 -37.73ZM42.63 -32.48L80.58 -32.48L80.58 -26.67L42.63 -26.67ZM39.72 -21.42L83.49 -21.42L83.49 -15.61L39.72 -15.61ZM56.1 -12.4L55.65 -12.02L55.2 -11.65L54.74 -11.27L54.27 -10.91L53.8 -10.54L53.33 -10.19L52.85 -9.84L52.38 -9.5L51.89 -9.16L51.4 -8.84L50.91 -8.52L50.42 -8.2L49.93 -7.89L49.43 -7.59L48.93 -7.29L48.43 -6.99L47.92 -6.71L47.42 -6.42L46.9 -6.15L46.4 -5.88L45.88 -5.6L45.37 -5.34L44.85 -5.09L44.33 -4.83L43.81 -4.58L43.29 -4.34L42.77 -4.1L42.24 -3.86L41.72 -3.63L41.2 -3.4L40.66 -3.18L40.14 -2.95L39.61 -2.74L39.08 -2.52L38.55 -2.31L38.03 -2.1L37.49 -1.89L36.96 -1.7L36.43 -1.5L35.9 -1.3L35.38 -1.11L34.84 -0.92L34.32 -0.73L33.78 -0.54L33.26 -0.36L32.73 -0.18L32.21 0L30.33 -5.5L30.85 -5.67L31.36 -5.85L31.87 -6.03L32.38 -6.2L32.88 -6.38L33.4 -6.57L33.9 -6.76L34.41 -6.94L34.91 -7.13L35.41 -7.32L35.92 -7.52L36.42 -7.71L36.91 -7.91L37.41 -8.12L37.91 -8.31L38.4 -8.52L38.89 -8.73L39.38 -8.95L39.86 -9.16L40.35 -9.38L40.84 -9.61L41.32 -9.83L41.8 -10.06L42.27 -10.29L42.74 -10.52L43.21 -10.77L43.68 -11.01L44.15 -11.26L44.61 -11.51L45.07 -11.77L45.52 -12.02L45.97 -12.29L46.42 -12.56L46.86 -12.83L47.31 -13.11L47.75 -13.39L48.18 -13.67L48.61 -13.96L49.04 -14.26L49.46 -14.56L49.88 -14.86L50.29 -15.17L50.71 -15.49L51.11 -15.81L51.51 -16.14L51.92 -16.47L52.32 -16.82ZM69.93 -16.62L70.35 -16.4L70.77 -16.17L71.19 -15.95L71.61 -15.72L72.03 -15.49L72.45 -15.26L72.87 -15.02L73.28 -14.8L73.69 -14.56L74.12 -14.33L74.53 -14.09L74.94 -13.85L75.35 -13.62L75.77 -13.37L76.19 -13.14L76.59 -12.89L77 -12.65L77.41 -12.42L77.83 -12.17L78.24 -11.93L78.64 -11.69L79.05 -11.43L79.46 -11.19L79.86 -10.95L80.27 -10.69L80.68 -10.45L81.08 -10.2L81.48 -9.94L81.89 -9.69L82.3 -9.45L82.7 -9.19L83.09 -8.94L83.5 -8.69L83.9 -8.42L84.3 -8.17L84.7 -7.92L85.1 -7.67L85.5 -7.4L85.9 -7.15L86.3 -6.89L86.69 -6.63L87.09 -6.37L87.49 -6.11L87.88 -5.86L88.28 -5.59L88.67 -5.33L89.06 -5.07L85.86 -0.22L85.47 -0.49L85.08 -0.74L84.7 -1L84.3 -1.26L83.91 -1.51L83.52 -1.76L83.13 -2.01L82.74 -2.27L82.35 -2.52L81.96 -2.77L81.57 -3.03L81.17 -3.28L80.79 -3.52L80.39 -3.78L80 -4.02L79.61 -4.27L79.21 -4.52L78.82 -4.76L78.43 -5L78.02 -5.25L77.63 -5.49L77.24 -5.74L76.84 -5.98L76.45 -6.22L76.05 -6.47L75.65 -6.7L75.25 -6.94L74.86 -7.18L74.45 -7.41L74.06 -7.65L73.66 -7.88L73.25 -8.12L72.86 -8.35L72.46 -8.58L72.05 -8.81L71.65 -9.04L71.25 -9.27L70.85 -9.49L70.44 -9.72L70.04 -9.95L69.64 -10.17L69.23 -10.39L68.83 -10.62L68.42 -10.83L68.02 -11.06L67.61 -11.27L67.2 -11.49Z',
    word: 'M192.55 0L183.52 0L183.52 -91.72L150.66 -91.72L150.66 -100L225.41 -100L225.41 -91.72L192.55 -91.72L192.55 0ZM236.36 1.57L236.36 1.57Q227.26 1.57 219.8 -1.98Q212.4 -5.54 207.82 -12.11L207.82 -12.11L214.11 -17.45Q217.54 -12.11 223.42 -9.31Q229.38 -6.43 236.63 -6.43L236.63 -6.43Q243.68 -6.43 248.61 -9.51Q253.54 -12.59 253.54 -19.16L253.54 -19.16Q253.54 -24.98 248.82 -27.31Q244.09 -29.57 234.37 -31.55L234.37 -31.55Q228.35 -32.85 223.01 -34.7Q217.67 -36.55 214.39 -40.38Q211.1 -44.15 211.1 -50.86L211.1 -50.86Q211.1 -57.02 214.46 -61.33Q217.81 -65.57 223.35 -67.9Q228.97 -70.16 235.26 -70.16L235.26 -70.16Q252.1 -70.16 259.97 -58.18L259.97 -58.18L254.09 -52.84Q248.27 -62.15 235.4 -62.15L235.4 -62.15Q227.94 -62.15 223.97 -58.93Q219.93 -55.72 219.93 -50.99L219.93 -50.99Q219.93 -45.72 224.31 -43.53Q228.69 -41.27 237.8 -39.29L237.8 -39.29Q244.23 -37.85 249.91 -35.73Q255.52 -33.61 258.95 -29.71Q262.37 -25.87 262.37 -19.03L262.37 -19.03Q262.37 -9.86 255.32 -4.18Q248.27 1.57 236.36 1.57ZM302.14 1.57L302.14 1.57Q291.25 1.57 284.55 -5.41Q277.84 -12.46 277.84 -25.46L277.84 -25.46L277.84 -68.45L286.39 -68.45L286.39 -26.56Q286.39 -16.56 291.18 -11.57Q295.98 -6.57 303.51 -6.57L303.51 -6.57Q312.27 -6.57 317.67 -11.98Q323.08 -17.45 323.08 -25.33L323.08 -25.33L323.08 -68.45L331.84 -68.45L331.84 -0.14L323.7 -0.14L323.42 -9.72Q320.41 -5 314.8 -1.71Q309.25 1.57 302.14 1.57ZM364.42 0L355.66 0L355.66 -68.45L363.81 -68.45L364.22 -57.7Q366.54 -63.04 371.81 -66.6Q377.08 -70.16 383.79 -70.16L383.79 -70.16Q392.14 -70.16 397.48 -66.32Q402.82 -62.42 404.67 -55.58L404.67 -55.58Q407.13 -61.88 412.4 -66.05Q417.67 -70.16 425.96 -70.16L425.96 -70.16Q436.56 -70.16 442.52 -63.52Q448.54 -56.88 448.54 -43.6L448.54 -43.6L448.54 0L439.85 0L439.85 -42.3Q439.85 -53.18 435.67 -57.56Q431.57 -62.01 424.52 -62.01L424.52 -62.01Q419.11 -62.01 415.07 -59.21Q410.97 -56.47 408.78 -51.95Q406.52 -47.43 406.52 -42.16L406.52 -42.16L406.52 0L397.82 0L397.82 -42.3Q397.82 -53.18 393.58 -57.56Q389.41 -62.01 382.42 -62.01L382.42 -62.01Q376.95 -62.01 372.91 -59.14Q368.8 -56.33 366.61 -51.81Q364.42 -47.3 364.42 -42.3L364.42 -42.3L364.42 0ZM480.99 0L472.43 0L472.43 -68.45L480.99 -68.45L480.99 0ZM476.67 -83.3L476.67 -83.3Q474 -83.3 471.95 -85.22Q469.97 -87.13 469.97 -89.87L469.97 -89.87Q469.97 -92.74 471.95 -94.59Q474 -96.44 476.67 -96.44L476.67 -96.44Q479.41 -96.44 481.26 -94.59Q483.11 -92.74 483.11 -89.87L483.11 -89.87Q483.11 -87.13 481.26 -85.22Q479.41 -83.3 476.67 -83.3ZM513.57 0L504.81 0L504.81 -103.15L513.57 -103.15L513.57 -40.45L544.85 -68.45L556.82 -68.45L521.37 -37.44L558.26 0L546.97 0L513.57 -34.43L513.57 0ZM581.74 0L573.18 0L573.18 -68.45L581.74 -68.45L581.74 0ZM577.43 -83.3L577.43 -83.3Q574.76 -83.3 572.7 -85.22Q570.72 -87.13 570.72 -89.87L570.72 -89.87Q570.72 -92.74 572.7 -94.59Q574.76 -96.44 577.43 -96.44L577.43 -96.44Q580.16 -96.44 582.01 -94.59Q583.86 -92.74 583.86 -89.87L583.86 -89.87Q583.86 -87.13 582.01 -85.22Q580.16 -83.3 577.43 -83.3Z',
    ascent: 103.15,
    descent: 1.57,
    width: 583.86,
    ink: '#f4ecdc',
    night: NIGHT,
  };
  let logoPaths = null;
  function logoSprite(cap, color) {
    const s = cap / 100, pad = 2, top = Math.ceil(LOGO.ascent * s) + pad;
    const c = cached('logo' + cap + color, Math.ceil(LOGO.width * s) + pad * 2, top + Math.ceil(LOGO.descent * s) + pad, function (g) {
      if (!logoPaths) logoPaths = [new Path2D(LOGO.mark), new Path2D(LOGO.word)];
      g.imageSmoothingEnabled = true;
      g.fillStyle = color;
      g.translate(pad, top);
      g.scale(s, s);
      g.fill(logoPaths[0]);
      g.fill(logoPaths[1]);
    });
    return { c: c, pad: pad, top: top, w: LOGO.width * s };
  }
  // Blits the cached lockup with its baseline on `baseline` and its origin on whole pixels; returns the ink width.
  // Keep cap >= 38 (about 40 px of lockup): below that the top strokes of 積 start to merge.
  function drawLogo(g, x, baseline, cap, color) {
    const L = logoSprite(cap, color || LOGO.ink);
    g.drawImage(L.c, Math.round(x) - L.pad, Math.round(baseline) - L.top);
    return L.w;
  }

  // The attract well is a real board on its own layout; the menu rides strings 0..19 of the same well.
  const TITLE_L = { cell: 26, wx: 716, wy: 130, span: [96, 1012], lx: 0, rx: 0, qr: 0 };
  const TT = { x: 96, vx: 384, logoBase: 92, logoCap: 56, qr: 112, menuW: 700, idleMs: 30000 };
  const TITLE_SLOT = { tagline: 0, modes: 2, blurb: 3, best: 4, settings: 6, seats: 12, start: 15 };
  const LOBBY_ROW_LABEL = { mode: 'Mode', rival: 'Versus rival', level: 'Start level', ghost: 'Ghost piece', hud: 'HUD', music: 'Music' };
  const MODE_NO_BEST = { 'Relax': 'Relax keeps no score. Just play.', 'Versus': 'No record kept. Bragging rights only.' };
  function trow(k) { return Math.round(rowY(TITLE_L, HIDDEN + k)); }
  let titleGround = null;
  let titleIdle = null;
  let titleGroundKey = null;
  let titleMenu = null;
  let titleSig = '';
  let titleHits = { modes: [], rows: [], start: null };

  function canvasPoint(e) {
    if (!canvas || typeof canvas.getBoundingClientRect !== 'function') return null;
    const rect = canvas.getBoundingClientRect();
    if (!rect.width || !rect.height) return null;
    return {
      x: ((e.clientX - rect.left) / rect.width) * W,
      y: ((e.clientY - rect.top) / rect.height) * H,
    };
  }
  function hitRect(pt, r) {
    return !!(r && pt.x >= r.x && pt.x <= r.x + r.w && pt.y >= r.y && pt.y <= r.y + r.h);
  }
  function clearCanvasCursor() {
    if (canvas && canvas.style && canvas.style.cursor === 'pointer') canvas.style.cursor = '';
  }
  if (canvas && typeof canvas.addEventListener === 'function' && typeof canvas.getBoundingClientRect === 'function') {
    canvas.addEventListener('pointermove', function (e) {
      if (phase !== 'lobby' || !lobby || !lobby.state) { clearCanvasCursor(); return; }
      const pt = canvasPoint(e);
      if (!pt) { clearCanvasCursor(); return; }
      const st = lobby.state;
      const canClickStart = !!(st.canStart || st.humanCount === 0);
      const over =
        (canClickStart && hitRect(pt, titleHits.start)) ||
        titleHits.modes.some(function (m) { return hitRect(pt, m); }) ||
        titleHits.rows.some(function (r) { return hitRect(pt, r); });
      if (canvas.style) canvas.style.cursor = over ? 'pointer' : '';
    });
    canvas.addEventListener('pointerdown', function (e) {
      if (typeof canvas.focus === 'function') canvas.focus();
      if (phase !== 'lobby' || !lobby || !lobby.state) return;
      if (attract.idle > 0.3) {
        attract.lastInput = clock;
        return;
      }
      const pt = canvasPoint(e);
      if (!pt) return;
      attract.lastInput = clock;
      if (hitRect(pt, titleHits.start)) {
        lobbyFocus = 'start';
        clearCanvasCursor();
        lobbyStart();
        return;
      }
      for (let i = 0; i < titleHits.modes.length; i++) {
        const m = titleHits.modes[i];
        if (hitRect(pt, m)) {
          lobbyFocus = 'mode';
          if (typeof lobby.setSetting === 'function') lobby.setSetting('mode', m.mode);
          fixLobbyFocus();
          sfx.ui();
          return;
        }
      }
      for (let i = 0; i < titleHits.rows.length; i++) {
        const r = titleHits.rows[i];
        if (hitRect(pt, r)) {
          lobbyFocus = r.key;
          lobby.cycleSetting(r.key, pt.x < r.midX ? -1 : 1);
          sfx.ui();
          return;
        }
      }
    });
  }

  function fmtBest(mode) {
    const v = bests[mode];
    if (!v) return '';
    return mode === MODE.SPRINT ? fmtTime(v, true) : mode === MODE.CLASSIC ? zeroPad(v, 6) : fmtInt(v);
  }
  // Text standing on a string: the baseline sits 7 px above the line, like the in-game HUD labels.
  function tText(g, str, x, y, font, color, align, maxW) {
    g.font = font;
    g.fillStyle = color;
    g.textAlign = align || 'left';
    g.textBaseline = 'alphabetic';
    if (maxW) g.fillText(str, x, y - 7, maxW); else g.fillText(str, x, y - 7);
    const w = g.measureText(str).width;
    return maxW ? Math.min(w, maxW) : w;
  }
  function tChevron(g, x, y, dir, color) {
    g.strokeStyle = color;
    g.lineWidth = 2;
    g.lineCap = 'round';
    g.lineJoin = 'round';
    g.beginPath();
    g.moveTo(x - dir * 3, y - 6);
    g.lineTo(x + dir * 3, y);
    g.lineTo(x - dir * 3, y + 6);
    g.stroke();
    g.lineCap = 'butt';
    g.lineJoin = 'miter';
  }
  // The focused row lights a short run of its string, the way a placed piece lights its row.
  function tLit(g, x, y, w, color) {
    g.fillStyle = color;
    g.fillRect(Math.round(x), y - 1, Math.round(w), 2);
  }

  function ensureTitleGround() {
    if (titleGround && titleGroundKey === padUrlText) return titleGround;
    if (!titleGround) titleGround = makeCanvas(W, H);
    const g = titleGround.getContext('2d');
    g.setTransform(1, 0, 0, 1, 0, 0);
    g.fillStyle = LOGO.night;
    g.fillRect(0, 0, W, H);
    paintWellBed(g, TITLE_L, false);
    drawLogo(g, TT.x, TT.logoBase, TT.logoCap);
    tText(g, 'Good vibes, clean lines.', TT.x, trow(TITLE_SLOT.tagline), FACE.body(20), INK_DIM);
    paintTitleQR(g);
    // The idle ground: the same ground plus the wake hint. It is also the veil faded over the menu.
    if (!titleIdle) titleIdle = makeCanvas(W, H);
    const v = titleIdle.getContext('2d');
    v.drawImage(titleGround, 0, 0);
    tText(v, 'Press any button to play', TT.x, H - 24, FACE.body(18), INK_DIM);
    titleGroundKey = padUrlText;
    return titleGround;
  }
  // Join QR bottom-right, level with the well floor; same bone plate as the in-game corner QR.
  function paintTitleQR(g) {
    if (!padUrlText || !hasCK('drawQR')) return;
    const s = TT.qr, x = W - 96 - s, y = TITLE_L.wy + VIS * TITLE_L.cell - s;
    g.fillStyle = INK;
    rr(g, x - 6, y - 6, s + 12, s + 12, 8);
    g.fill();
    let drew = false;
    try { drew = !!CouchKit.drawQR(g, padUrlText, x, y, s, GROUND_INK, INK); } catch (e) { drew = false; }
    if (!drew) return;
    g.textAlign = 'center';
    g.textBaseline = 'alphabetic';
    g.font = FACE.body(18);
    g.fillStyle = INK_DIM;
    g.fillText('Scan to join', x + s / 2, y - 22);
    g.font = FACE.mono(13);
    g.fillStyle = INK_FAINT;
    g.fillText(padUrlText.replace(/^https?:\/\//, ''), x + s / 2, y + s + 30, 2 * (W - 48 - x - s / 2));
  }

  function titleSignature(st, rows) {
    let seats = '';
    for (const s of st.seats) seats += s.kind + s.slot + s.name + s.color + (s.ready ? 1 : 0) + (s.remote ? 1 : 0) + ',';
    return [lobbyFocus, rows.join(','), JSON.stringify(st.settings), seats, st.canStart ? 1 : 0, st.humanCount, st.readyCount,
      padUrlText ? 1 : 0, bests[MODE.MARATHON], bests[MODE.SPRINT], bests[MODE.ULTRA], bests[MODE.CLASSIC]].join('|');
  }

  function drawTitleModes(g, mode, ink, hits) {
    const x = TT.x, y = trow(TITLE_SLOT.modes), focus = lobbyFocus === 'mode';
    let mx = x;
    g.font = FACE.label(20);
    for (const m of MODE_OPTIONS) {
      const name = MODE_NAME[m], sel = m === mode;
      const w = tText(g, name, mx, y, FACE.label(20), sel ? ink : focus ? INK_DIM : INK_FAINT);
      if (sel) tLit(g, mx, y, w, focus ? ink : rgba(ink, 0.55));
      hits.modes.push({ mode: m, x: mx - 8, y: y - 28, w: w + 16, h: 32 });
      mx += w + 24;
    }
    if (focus) {
      tChevron(g, x - 22, y - 13, -1, ink);
      tChevron(g, mx - 6, y - 13, 1, ink);
    }
    tText(g, MODE_BLURB[mode] || '', x, trow(TITLE_SLOT.blurb), FACE.body(18), INK_DIM, 'left', 560);
    const by = trow(TITLE_SLOT.best);
    if (MODE_NO_BEST[mode]) { tText(g, MODE_NO_BEST[mode], x, by, FACE.body(18), INK_FAINT); return; }
    const lw = tText(g, 'Best', x, by, FACE.body(18), INK_FAINT);
    const v = fmtBest(mode);
    if (v) tText(g, v, x + lw + 10, by, mode === MODE.CLASSIC ? FACE.digits(18) : FACE.stat(19), INK);
    else tText(g, 'not set yet', x + lw + 8, by, FACE.body(18), INK_FAINT);
  }

  function drawTitleSettings(g, st, rows, ink, hits) {
    const x = TT.x, vx = TT.vx;
    const keys = rows.slice(1);
    for (let k = 0; k < keys.length; k++) {
      const key = keys[k], y = trow(TITLE_SLOT.settings + k), focus = lobbyFocus === key;
      tText(g, LOBBY_ROW_LABEL[key], x, y, FACE.body(18), focus ? INK : INK_DIM);
      const vw = tText(g, st.settings[key] || '', vx, y, FACE.strong(18), focus ? ink : INK, 'center', 130);
      hits.rows.push({ key: key, x: x - 8, y: y - 28, w: vx + 100 - (x - 8), h: 32, midX: vx });
      if (focus) {
        tLit(g, vx - vw / 2, y, vw, ink);
        tChevron(g, vx - 82, y - 13, -1, ink);
        tChevron(g, vx + 82, y - 13, 1, ink);
      }
    }
  }

  function drawTitleSeats(g, st, mode) {
    const x = TT.x, vx = TT.vx;
    const cpuSeat = mode === MODE.VERSUS && st.settings.rival !== RIVAL.COUCH;
    for (let k = 0; k < 2; k++) {
      const seat = st.seats[k], y = trow(TITLE_SLOT.seats + k), cy = y - 13;
      const human = seat && seat.kind === 'human';
      const cpu = !human && k === 1 && cpuSeat;
      const solo = !human && k === 0 && st.humanCount === 0;
      let dot = null, name, status, statusCol = INK_FAINT, nameCol = INK;
      if (human) {
        dot = seat.color || INK;
        name = seat.name || 'Player ' + (k + 1);
        status = seat.ready ? 'Ready' : 'Not ready';
        statusCol = seat.ready ? MINT : GOLD;
      } else if (cpu) {
        dot = PIECE.J;
        name = st.settings.rival;
        status = 'Rival';
        statusCol = INK_DIM;
      } else if (solo) {
        dot = INK;
        name = 'Keyboard';
        status = 'Enter plays solo';
      } else {
        name = 'Open seat';
        nameCol = INK_FAINT;
        status = padUrlText ? 'Scan or plug in' : 'Plug in a controller';
      }
      g.beginPath();
      g.arc(x + 5, cy, dot ? 5 : 4.25, 0, Math.PI * 2);
      if (dot) { g.fillStyle = dot; g.fill(); } else { g.strokeStyle = INK_FAINT; g.lineWidth = 1.5; g.stroke(); }
      tText(g, name, x + 22, y, human || cpu ? FACE.strong(18) : FACE.body(18), nameCol, 'left', vx - 80 - x - 22);
      tText(g, status, vx, y, FACE.body(18), statusCol, 'center', 150);
      if (human) tText(g, seat.remote ? 'Phone' : 'TV', vx + 92, y, FACE.body(16), INK_FAINT);
    }
  }

  function drawTitleStart(g, st, mode, ink, hits) {
    const x = TT.x, y = trow(TITLE_SLOT.start), focus = lobbyFocus === 'start';
    const waiting = st.humanCount > 0 && !st.canStart;
    const label = waiting ? 'Waiting for players to ready up' : 'Start ' + MODE_NAME[mode];
    const w = tText(g, label, x, y, waiting ? FACE.body(20) : FACE.stat(26), waiting ? INK_DIM : focus ? ink : INK);
    hits.start = { x: x - 26, y: y - 34, w: Math.max(w + 42, 220), h: 42 };
    if (focus) {
      tLit(g, x, y, w, waiting ? INK_FAINT : ink);
      tChevron(g, x - 22, y - 16, 1, waiting ? INK_FAINT : ink);
    }
    tText(g, '↑↓  choose      ←→  change      A  start', x, H - 24, FACE.body(16), INK_FAINT);
  }

  function drawTitleMenu(st, rows, mode) {
    if (!titleMenu) titleMenu = makeCanvas(TT.menuW, H);
    const g = titleMenu.getContext('2d');
    g.clearRect(0, 0, TT.menuW, H);
    g.fontVariantNumeric = 'tabular-nums';
    const ink = MODE_INK[mode] || INK;
    const hits = { modes: [], rows: [], start: null };
    drawTitleModes(g, mode, ink, hits);
    drawTitleSettings(g, st, rows, ink, hits);
    drawTitleSeats(g, st, mode);
    drawTitleStart(g, st, mode, ink, hits);
    titleHits = hits;
  }
  // ---------- Attract ----------
  // A calm CPU on a Relax board (no speedup, no records). It runs on the real engine with the match globals
  // swapped in, so every Layer 1 effect (plucks, sweeps, rings) plays on the title strings, but silently.
  const ATTRACT_CPU = { label: '', think: 240, step: 80, error: 0, soft: false };
  const attract = { match: null, players: [], seed: 0x7a6b1, idle: 0, lastInput: 0, lastTick: -1e9 };
  const heightSave = {};
  // True while the attract board runs. Audio that hooks string plucks or clears should stay silent then.
  let attractQuiet = false;
  const QUIET_FN = function () {};
  function withAttract(fn) {
    const m = match, ps = players;
    match = attract.match;
    players = attract.players;
    try { fn(attract.players[0]); } finally { match = m; players = ps; }
  }
  function quietly(fn) {
    const saved = [];
    for (const o of [sfx, synth]) {
      for (const k in o) if (typeof o[k] === 'function') { saved.push(o, k, o[k]); o[k] = QUIET_FN; }
    }
    const hap = hasCK('haptic') ? CouchKit.haptic : null;
    if (hap) CouchKit.haptic = QUIET_FN;
    attractQuiet = true;
    try { fn(); } finally {
      for (let i = 0; i < saved.length; i += 3) saved[i][saved[i + 1]] = saved[i + 2];
      if (hap) CouchKit.haptic = hap;
      attractQuiet = false;
    }
  }
  function newAttract() {
    for (const q of attract.players) freeCanvas(q.stackCanvas);
    const p = makePlayer(0, { name: '', color: INK, slot: -9, cpu: ATTRACT_CPU, layout: TITLE_L, seed: attract.seed++, level: 1, classic: false });
    attract.players = [p];
    attract.match = {
      cfg: {}, roster: [], mode: MODE.RELAX, versus: false, classic: false, ghost: false, countdown: 0, countStage: 1,
      ending: 0, overT: 0, winner: null, menuSel: 0, newBest: false,
    };
    withAttract(function () { quietly(function () { refillQueue(p); spawn(p); }); });
  }
  function tickAttract(dt) {
    if (clock - attract.lastTick > 500) attract.lastInput = clock; // just (re)entered the lobby
    attract.lastTick = clock;
    if (!attract.match) newAttract();
    // A stack that climbs past Mid (or tops out) starts over with a soft ripple instead of a game-over sag.
    const p0 = attract.players[0];
    if (!p0.alive || p0.hs.layer >= 2) {
      resetStrings();
      rippleStrings(1.6, PIECE.S, 360, 18);
      newAttract();
    }
    Object.assign(heightSave, heightState);
    withAttract(function (p) {
      quietly(function () {
        resetCtl(p.ctl);
        updatePlayer(p, dt);
        updateFx(dt);
      });
    });
    Object.assign(heightState, heightSave);
    const target = clock - attract.lastInput > TT.idleMs ? 1 : 0;
    attract.idle = target ? Math.min(1, attract.idle + dt / 1200) : Math.max(0, attract.idle - dt / 180);
  }
  // Any lobby input marks activity; an input that arrives while the menu is faded only wakes it.
  function wakeTitle() {
    if (!anyButtonEdge && !(nav.up || nav.down || nav.left || nav.right || nav.select || nav.back || nav.focus || nav.pause)) return false;
    const asleep = attract.idle > 0.3;
    attract.lastInput = clock;
    return asleep;
  }
  function renderAttract() {
    if (!attract.match) return;
    withAttract(function (p) {
      renderWellLive(p);
      renderStrings();
      renderBoard(p);
    });
  }

  function renderLobby() {
    const st = lobby.state;
    if (!st || !st.settings || !st.seats) return;
    const mode = st.settings.mode || MODE.MARATHON;
    const rows = lobbyRows(mode);
    const ground = ensureTitleGround();
    const sig = titleSignature(st, rows);
    if (sig !== titleSig) {
      if (titleSig) attract.lastInput = clock;
      titleSig = sig;
      drawTitleMenu(st, rows, mode);
    }
    // The menu fades under a veil cut from the opaque idle ground: a translucent blit of a transparent text
    // layer darkens its antialiased edges on the CouchKit rasterizer, an opaque one does not.
    if (attract.idle >= 1) ctx.drawImage(titleIdle, 0, 0);
    else {
      ctx.drawImage(ground, 0, 0);
      ctx.drawImage(titleMenu, 0, 0);
      if (attract.idle > 0) {
        ctx.globalAlpha = attract.idle;
        ctx.drawImage(titleIdle, 0, 0, TT.menuW, H, 0, 0, TT.menuW, H);
        ctx.globalAlpha = 1;
      }
    }
    renderAttract();
    ctx.globalAlpha = 1;
  }

  // ---------- Main loop ----------
  function update(dt) {
    clock += dt;
    frameNo++;
    runTimers(dt);
    pollInput();

    if (frameNo % 120 === 1) {
      const url = hasCK('padUrl') ? (CouchKit.padUrl() || '') : '';
      if (url !== padUrlText) padUrlText = url;
    }

    if (phase === 'lobby') {
      if (lobby) {
        try { lobby.update(lastPads); } catch (e) { /* lobby update is best-effort */ }
        syncRivalDefault();
        syncLevelForMode();
        const woke = wakeTitle();
        if (nav.focus && !woke) { lobby.setSetting('hud', focusMode ? HUD.FULL : HUD.FOCUS); sfx.ui(); }
        syncFocusFromLobby();
        syncMusicFromLobby();
        fixLobbyFocus();
        if (!woke) {
          if (nav.up) lobbyAction('up');
          if (nav.down) lobbyAction('down');
          if (nav.left) lobbyAction('left');
          if (nav.right) lobbyAction('right');
          if (nav.select) lobbyAction('select');
        }
      }
      if (phase === 'lobby') tickAttract(dt);
      return;
    }
    if (!match) return;
    updateFx(dt);
    if (nav.focus && phase !== 'over') { setFocus(!focusMode); sfx.ui(); }

    if (phase === 'countdown') {
      if (nav.pause) { phase = 'paused'; match.menuSel = 0; match.resumeTo = 'countdown'; sfx.ui(); return; }
      updateCountdown(dt);
      return;
    }
    if (phase === 'play') {
      if (match.ending > 0) {
        match.ending -= dt;
        if (match.ending <= 0) { phase = 'over'; match.overT = 0; match.menuSel = 0; }
        return;
      }
      if (nav.pause) { phase = 'paused'; match.menuSel = 0; match.resumeTo = 'play'; sfx.ui(); haptic('light'); return; }
      for (const p of players) updatePlayer(p, dt);
      if (phase === 'play' && match && match.ending <= 0) tickMusic(dt);
      return;
    }
    if (phase === 'paused') {
      if (nav.up) { match.menuSel = (match.menuSel + PAUSE_ITEMS.length - 1) % PAUSE_ITEMS.length; sfx.ui(); }
      if (nav.down) { match.menuSel = (match.menuSel + 1) % PAUSE_ITEMS.length; sfx.ui(); }
      if (nav.back || nav.pause) { phase = match.resumeTo || 'play'; sfx.ui(); return; }
      const onFocus = PAUSE_ITEMS[match.menuSel] === 'FOCUS';
      if (onFocus && (nav.left || nav.right)) { setFocus(!focusMode); sfx.ui(); }
      const onMusic = PAUSE_ITEMS[match.menuSel] === 'MUSIC';
      if (onMusic && (nav.left || nav.right)) cycleMusic(nav.left ? -1 : 1);
      if (nav.select) {
        const item = PAUSE_ITEMS[match.menuSel];
        if (item === 'RESUME') { phase = match.resumeTo || 'play'; sfx.confirm(); }
        else if (item === 'FOCUS') { setFocus(!focusMode); sfx.confirm(); }
        else if (item === 'MUSIC') cycleMusic(1);
        else if (item === 'RESTART') rematch();
        else { sfx.confirm(); backToLobby(); }
      }
      return;
    }
    if (phase === 'over') {
      match.overT += dt;
      if (match.overT < 900) return;
      if (nav.left || nav.up) { match.menuSel = 0; sfx.ui(); }
      if (nav.right || nav.down) { match.menuSel = 1; sfx.ui(); }
      if (nav.back || nav.pause) { sfx.confirm(); backToLobby(); return; }
      if (nav.select) {
        if (OVER_ITEMS[match.menuSel] === 'REMATCH') rematch();
        else { sfx.confirm(); backToLobby(); }
      }
    }
  }

  function render() {
    if (phase === 'lobby' && lobby) renderLobby();
    else if (match) renderMatch();
    else {
      ctx.fillStyle = '#05060f';
      ctx.fillRect(0, 0, W, H);
    }
  }

  function frame(nowMs) {
    const now = typeof nowMs === 'number' ? nowMs : 0;
    if (lastNow < 0) lastNow = now;
    let dt = now - lastNow;
    lastNow = now;
    if (dt < 0) dt = 0;
    if (dt > 100) dt = 100;
    update(dt);
    render();
    requestAnimationFrame(frame);
  }

  // ---------- Boot ----------
  // State probe for input assertions, defined only under the headless couchkit-harness (never on device).
  if (typeof CouchKitHarness !== 'undefined') {
    globalThis.__tsumikiProbe = {
      stageRows: function (rows) {
        const p = players[0];
        if (!p) return;
        for (const r in rows) {
          const str = rows[r];
          for (let c = 0; c < COLS; c++) {
            const ch = str.charAt(c);
            p.grid[+r][c] = ch === '#' ? GARBAGE : (TYPE_CI[ch] || 0);
          }
        }
        p.stackDirty = true;
      },
      row: function (i, r) {
        const p = players[i];
        return p ? p.grid[r].map(function (v) { return v ? '#' : '.'; }).join('') : '';
      },
      phase: function () { return phase; },
      height: function () { return Object.assign({ players: players.map(function (p) { return { h: p.hs.h, layer: p.hs.layer, danger: p.hs.danger }; }) }, heightState); },
      focus: function () { return { on: focusMode, stored: store.get(FOCUS_KEY), cell: players[0] ? players[0].L.cell : 0, lobbyHud: lobby && lobby.state && lobby.state.settings ? lobby.state.settings.hud : '' }; },
      pauseSel: function () { return match ? PAUSE_ITEMS[match.menuSel] : ''; },
      music: function () { return { pref: musicPref, theme: mus.theme, sfx: match ? sfxTheme() : '', step: mus.step, ticks: mus.ticks, stored: store.get(MUSIC_KEY), layer: mus.layer, peak: mus.peak, key: hm.key, chord: hm.ci, sus: hm.sus, lastChange: mus.lastChange, stats: Object.assign({}, audioStats), clock: Object.assign({}, musicClock) }; },
      rival: function () { return lobby && lobby.state && lobby.state.settings ? lobby.state.settings.rival : ''; },
      settings: function () { return lobby && lobby.state && lobby.state.settings ? Object.assign({}, lobby.state.settings) : null; },
      lobbySet: function (k, v) { if (lobby && typeof lobby.setSetting === 'function') lobby.setSetting(k, v); },
      lobbyFocus: function () { return lobbyFocus; },
      lobbyRows: function () { return lobby ? lobbyRows(lobbyMode()) : []; },
      match: function () { return match ? { mode: match.mode, classic: !!match.classic, ghost: !!match.ghost } : null; },
      players: function () {
        return players.map(function (p) {
          const a = p.active;
          return {
            name: p.name, cpu: !!p.cpu, slot: p.slot, alive: p.alive, pieces: p.stats.pieces, hold: p.hold,
            active: a ? { type: a.type, rot: a.rot, x: a.x, y: a.y, minCol: a.x + Math.min.apply(null, cellsOf(p, a.type, a.rot).map(function (c) { return c[0]; })) } : null,
            clearing: !!p.clearFx, score: p.score, lines: p.lines, level: p.level, startLevel: p.startLevel,
            queue: p.queue.slice(), classic: p.classic,
          };
        });
      },
      classicState: function () {
        const p = players[0];
        if (!p || !p.classicState) return null;
        const n = p.classicState;
        return { state: n.state, t: n.t, das: n.das, fall: n.fall, soft: n.soft, frames: n.frames, lastAre: n.lastAre, drought: n.drought, quadLines: n.quadLines };
      },
      setLines: function (n) { if (players[0]) players[0].lines = n; },
      setLevel: function (lv) {
        const p = players[0];
        if (!p) return;
        p.level = lv;
        p.stackDirty = true;
      },
      setActive: function (type, rot, x, y) {
        const p = players[0];
        if (!p || !p.active) return;
        p.active.type = type; p.active.rot = rot; p.active.x = x; p.active.y = y;
        if (p.classicState) p.classicState.fall = 0;
      },
      clearGrid: function () {
        const p = players[0];
        if (!p) return;
        p.grid = emptyGrid();
        p.stackDirty = true;
      },
      rules: {
        gravity: function (lv) { return classicGravity(lv); },
        levelFor: function (start, lines) { return classicLevelFor(start, lines); },
        firstTransition: function (start) { return classicFirstTransition(start); },
        are: function (pivotY) { return classicAre(pivotY); },
        palette: function (lv) { return classicPal(lv).slice(); },
        lineScore: CLASSIC_LINE_SCORE.slice(),
        spriteKeys: function () { return Object.keys(spriteCache).filter(function (k) { return k.slice(0, 2) === 'px'; }); },
        roll: function (n, seed) {
          const fake = { rng: mulberry32(seed), classicState: { prev: -1 } };
          const out = [];
          for (let i = 0; i < n; i++) out.push(classicRoll(fake));
          return out;
        },
      },
    };
  }
  loadBests();
  loadFocus();
  loadHints();
  loadMusic();
  loadAvOffset();
  ctx.fontVariantNumeric = 'tabular-nums';
  padUrlText = hasCK('padUrl') ? (CouchKit.padUrl() || '') : '';
  installPadLayout();
  openLobby();
  requestAnimationFrame(frame);
})();
