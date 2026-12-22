// CouchKit default DOM, Canvas2D, Gamepad, Storage, Audio & Haptics shim for JavaScriptCore.
(function (global) {
  'use strict';

  const __now = typeof global.__CK_NOW === 'function' ? global.__CK_NOW : () => Date.now();
  const __log = typeof global.__CK_LOG === 'function' ? global.__CK_LOG : () => {};

  // ---- Console & Performance ----
  // JavaScriptCore's own console only reaches Safari's Web Inspector, so each method also forwards to the host log.
  // A logged object graph is cut off here: shared references would otherwise repeat without limit.
  const MAX_LOGGED_OBJECTS = 1000;

  function logReplacer() {
    const ancestors = [];
    let remaining = MAX_LOGGED_OBJECTS;
    return function (key, value) {
      if (typeof value === 'bigint') return value + 'n';
      if (typeof value === 'function') return '[Function ' + (value.name || 'anonymous') + ']';
      if (typeof value !== 'object' || value === null) return value;
      while (ancestors.length && ancestors[ancestors.length - 1] !== this) ancestors.pop();
      if (ancestors.indexOf(value) >= 0) return '[Circular]';
      if (--remaining < 0) return '[Truncated]';
      if (value instanceof Error) return String(value);
      ancestors.push(value);
      return value;
    };
  }

  function formatLogValue(value) {
    try {
      if (typeof value === 'function') return '[Function ' + (value.name || 'anonymous') + ']';
      if (typeof value !== 'object' || value === null) return String(value);
      if (value instanceof Error) return String(value) + (value.stack ? '\n' + value.stack : '');
      return JSON.stringify(value, logReplacer()) || Object.prototype.toString.call(value);
    } catch (_) {
      return Object.prototype.toString.call(value);
    }
  }

  const logConsole = global.console || (global.console = {});
  [['log', ''], ['info', ''], ['warn', 'WARN: '], ['error', 'ERROR: ']].forEach(([method, prefix]) => {
    const native = typeof logConsole[method] === 'function' ? logConsole[method] : null;
    logConsole[method] = function (...args) {
      if (native) native.apply(logConsole, args);
      __log(prefix + args.map(formatLogValue).join(' '));
    };
  });
  if (!global.performance) {
    global.performance = { now: () => __now() };
  }

  // BEGIN CouchKit shared Canvas2D
  function createCanvasRuntime(callbacks, host, Queue) {
    'use strict';
    // ---- Color Parser ----
    // CSS Color 4 subset: hex (#rgb, #rgba, #rrggbb, #rrggbbaa), rgb()/rgba() and hsl()/hsla() in comma or space
    // syntax (with optional "/ alpha" and percentages), the 148 CSS named colors, and "transparent".
    // Returns [r, g, b, a] (0-255) or null for an unparseable string (Canvas2D ignores such assignments).
    const NAMED_COLORS = Object.create(null);
    (
      'aliceblue:f0f8ff antiquewhite:faebd7 aqua:00ffff aquamarine:7fffd4 azure:f0ffff beige:f5f5dc ' +
      'bisque:ffe4c4 black:000000 blanchedalmond:ffebcd blue:0000ff blueviolet:8a2be2 brown:a52a2a ' +
      'burlywood:deb887 cadetblue:5f9ea0 chartreuse:7fff00 chocolate:d2691e coral:ff7f50 ' +
      'cornflowerblue:6495ed cornsilk:fff8dc crimson:dc143c cyan:00ffff darkblue:00008b darkcyan:008b8b ' +
      'darkgoldenrod:b8860b darkgray:a9a9a9 darkgreen:006400 darkgrey:a9a9a9 darkkhaki:bdb76b ' +
      'darkmagenta:8b008b darkolivegreen:556b2f darkorange:ff8c00 darkorchid:9932cc darkred:8b0000 ' +
      'darksalmon:e9967a darkseagreen:8fbc8f darkslateblue:483d8b darkslategray:2f4f4f darkslategrey:2f4f4f ' +
      'darkturquoise:00ced1 darkviolet:9400d3 deeppink:ff1493 deepskyblue:00bfff dimgray:696969 ' +
      'dimgrey:696969 dodgerblue:1e90ff firebrick:b22222 floralwhite:fffaf0 forestgreen:228b22 ' +
      'fuchsia:ff00ff gainsboro:dcdcdc ghostwhite:f8f8ff gold:ffd700 goldenrod:daa520 gray:808080 ' +
      'green:008000 greenyellow:adff2f grey:808080 honeydew:f0fff0 hotpink:ff69b4 indianred:cd5c5c ' +
      'indigo:4b0082 ivory:fffff0 khaki:f0e68c lavender:e6e6fa lavenderblush:fff0f5 lawngreen:7cfc00 ' +
      'lemonchiffon:fffacd lightblue:add8e6 lightcoral:f08080 lightcyan:e0ffff lightgoldenrodyellow:fafad2 ' +
      'lightgray:d3d3d3 lightgreen:90ee90 lightgrey:d3d3d3 lightpink:ffb6c1 lightsalmon:ffa07a ' +
      'lightseagreen:20b2aa lightskyblue:87cefa lightslategray:778899 lightslategrey:778899 ' +
      'lightsteelblue:b0c4de lightyellow:ffffe0 lime:00ff00 limegreen:32cd32 linen:faf0e6 magenta:ff00ff ' +
      'maroon:800000 mediumaquamarine:66cdaa mediumblue:0000cd mediumorchid:ba55d3 mediumpurple:9370db ' +
      'mediumseagreen:3cb371 mediumslateblue:7b68ee mediumspringgreen:00fa9a mediumturquoise:48d1cc ' +
      'mediumvioletred:c71585 midnightblue:191970 mintcream:f5fffa mistyrose:ffe4e1 moccasin:ffe4b5 ' +
      'navajowhite:ffdead navy:000080 oldlace:fdf5e6 olive:808000 olivedrab:6b8e23 orange:ffa500 ' +
      'orangered:ff4500 orchid:da70d6 palegoldenrod:eee8aa palegreen:98fb98 paleturquoise:afeeee ' +
      'palevioletred:db7093 papayawhip:ffefd5 peachpuff:ffdab9 peru:cd853f pink:ffc0cb plum:dda0dd ' +
      'powderblue:b0e0e6 purple:800080 rebeccapurple:663399 red:ff0000 rosybrown:bc8f8f royalblue:4169e1 ' +
      'saddlebrown:8b4513 salmon:fa8072 sandybrown:f4a460 seagreen:2e8b57 seashell:fff5ee sienna:a0522d ' +
      'silver:c0c0c0 skyblue:87ceeb slateblue:6a5acd slategray:708090 slategrey:708090 snow:fffafa ' +
      'springgreen:00ff7f steelblue:4682b4 tan:d2b48c teal:008080 thistle:d8bfd8 tomato:ff6347 ' +
      'turquoise:40e0d0 violet:ee82ee wheat:f5deb3 white:ffffff whitesmoke:f5f5f5 yellow:ffff00 ' +
      'yellowgreen:9acd32 ' +
      ''
    ).trim().split(' ').forEach((pair) => {
      const i = pair.indexOf(':');
      const h = parseInt(pair.slice(i + 1), 16);
      NAMED_COLORS[pair.slice(0, i)] = [(h >> 16) & 255, (h >> 8) & 255, h & 255, 255];
    });
    NAMED_COLORS.transparent = [0, 0, 0, 0];
    NAMED_COLORS.currentcolor = [0, 0, 0, 255];

    // At most 128 KiB of UTF-16 keys, plus the fixed-size color values.
    const MAX_COLOR_CACHE_ENTRIES = 512;
    const MAX_COLOR_KEY_BYTES = 256;
    const colorCache = Object.create(null);
    let colorCacheSize = 0;
    const HEX_RE = /^[0-9a-f]+$/;
    const clamp01 = (v) => (v < 0 ? 0 : v > 1 ? 1 : v);

    // One CSS <number> | <percentage> | none component; `pctScale` maps 100% to the component's range.
    function cssNumber(tok, pctScale) {
      if (tok === 'none') return 0;
      if (!/^[-+]?(?:[0-9]*\.)?[0-9]+(?:e[-+]?[0-9]+)?%?$/.test(tok)) return NaN;
      const n = parseFloat(tok);
      if (!tok.endsWith('%')) return n;
      return Number.isFinite(n) ? (n / 100) * pctScale : NaN;
    }

    function cssHue(tok) {
      if (tok === 'none') return 0;
      const m = tok.match(/^([-+]?(?:[0-9]*\.)?[0-9]+(?:e[-+]?[0-9]+)?)(deg|rad|grad|turn)?$/);
      if (!m) return NaN;
      const n = parseFloat(m[1]);
      switch (m[2]) {
        case 'rad': return n * 180 / Math.PI;
        case 'grad': return n * 0.9;
        case 'turn': return n * 360;
        default: return n;
      }
    }

    function splitColorArgs(body) {
      let main = body, alpha = null;
      if (body.indexOf(',') >= 0) {
        const parts = body.split(',').map((p) => p.trim());
        if (parts.includes('none')) return null;
        if (parts.length === 4) alpha = parts.pop();
        return parts.length === 3 && parts.every((p) => p.length) ? { parts, alpha } : null;
      }
      const slash = body.indexOf('/');
      if (slash >= 0) {
        main = body.slice(0, slash);
        alpha = body.slice(slash + 1).trim();
        if (!alpha) return null;
      }
      const parts = main.trim().split(/\s+/);
      return parts.length === 3 ? { parts, alpha } : null;
    }

    function hslToRgb(h, s, l) {
      h = ((h % 360) + 360) % 360;
      s = clamp01(s);
      l = clamp01(l);
      const k = (n) => (n + h / 30) % 12;
      const a = s * Math.min(l, 1 - l);
      const f = (n) => l - a * Math.max(-1, Math.min(k(n) - 3, 9 - k(n), 1));
      return [f(0) * 255, f(8) * 255, f(4) * 255];
    }

    function parseColorUncached(s) {
      const named = NAMED_COLORS[s];
      if (named) return named;
      if (s[0] === '#') {
        const hex = s.slice(1);
        if (!HEX_RE.test(hex)) return null;
        if (hex.length === 3 || hex.length === 4) {
          const d = (i) => parseInt(hex[i] + hex[i], 16);
          return [d(0), d(1), d(2), hex.length === 4 ? d(3) : 255];
        }
        if (hex.length === 6 || hex.length === 8) {
          const d = (i) => parseInt(hex.slice(i, i + 2), 16);
          return [d(0), d(2), d(4), hex.length === 8 ? d(6) : 255];
        }
        return null;
      }
      const fn = s.match(/^(rgba?|hsla?)\(\s*(.*?)\s*\)$/);
      if (!fn) return null;
      const args = splitColorArgs(fn[2]);
      if (!args) return null;
      let a = 1;
      if (args.alpha !== null) {
        a = cssNumber(args.alpha, 1);
        if (Number.isNaN(a)) return null;
      }
      let rgb;
      if (fn[1][0] === 'r') {
        // Legacy commas require uniform RGB units. Alpha is independent.
        if (fn[2].includes(',') && args.parts.some(p => p.endsWith('%') !== args.parts[0].endsWith('%'))) return null;
        rgb = args.parts.map((p) => cssNumber(p, 255));
      } else {
        const h = cssHue(args.parts[0]);
        const sat = cssNumber(args.parts[1], 1);
        const lig = cssNumber(args.parts[2], 1);
        // Modern syntax allows bare numbers on the 0-100 scale for saturation / lightness.
        const scale = (tok, v) => (tok.endsWith('%') || tok === 'none' ? v : v / 100);
        rgb = hslToRgb(h, scale(args.parts[1], sat), scale(args.parts[2], lig));
        if (Number.isNaN(h) || Number.isNaN(sat) || Number.isNaN(lig)) return null;
      }
      if (rgb.some(Number.isNaN)) return null;
      const c8 = (v) => Math.round(v < 0 ? 0 : v > 255 ? 255 : v);
      return [c8(rgb[0]), c8(rgb[1]), c8(rgb[2]), Math.round(clamp01(a) * 255)];
    }

    function parseColor(str, cacheResult = true) {
      if (typeof str !== 'string') return null;
      if (str.length * 2 > MAX_COLOR_KEY_BYTES) return parseColorUncached(str.trim().toLowerCase());
      const cached = colorCache[str];
      if (cached !== undefined) return cached;
      const res = parseColorUncached(str.trim().toLowerCase());
      if (res && cacheResult && colorCacheSize < MAX_COLOR_CACHE_ENTRIES) {
        colorCache[str] = res;
        colorCacheSize++;
      }
      return res;
    }

    // Canvas2D color serialization: "#rrggbb" when opaque, otherwise "rgba(r, g, b, a)".
    function serializeColor(c) {
      if (c[3] === 255) {
        return '#' + ((1 << 24) | (c[0] << 16) | (c[1] << 8) | c[2]).toString(16).slice(1);
      }
      let a = Math.round((c[3] / 255) * 100) / 100;
      if (Math.round(a * 255) !== c[3]) a = Math.round((c[3] / 255) * 1000) / 1000;
      return 'rgba(' + c[0] + ', ' + c[1] + ', ' + c[2] + ', ' + a + ')';
    }

    const SYSTEM_FONTS = { caption: 1, icon: 1, menu: 1, 'message-box': 1, 'small-caption': 1, 'status-bar': 1 };
    const FONT_STRETCH = {
      'ultra-condensed': 1, 'extra-condensed': 1, condensed: 1, 'semi-condensed': 1,
      'semi-expanded': 1, expanded: 1, 'extra-expanded': 1, 'ultra-expanded': 1,
    };
    const FONT_SIZE_UNIT_PX = { px: 1, pt: 4 / 3, em: 16, rem: 16, '%': 0.16 };
    const FONT_SIZE_RE = /^([+-]?(?:\d+(?:\.\d+)?|\.\d+)(?:e[+-]?\d+)?)(px|pt|em|rem|%)$/i;
    const FONT_WEIGHT_NUM_RE = /^(?:\d+(?:\.\d+)?|\.\d+)(?:e[+-]?\d+)?$/i;
    const FONT_ANGLE_RE = /^[+-]?(?:\d+(?:\.\d+)?|\.\d+)(?:e[+-]?\d+)?(?:deg|rad|grad|turn)$/i;
    const FONT_LINE_HEIGHT_RE = /^([+-]?(?:\d+(?:\.\d+)?|\.\d+)(?:e[+-]?\d+)?)(px|pt|em|rem|%)?$/i;
    const CSS_WIDE_FONT_KEYWORDS = {
      initial: 1, inherit: 1, unset: 1, revert: 1, 'revert-layer': 1, default: 1,
    };
    const isCssWs = (c) => c === 32 || c === 9 || c === 10 || c === 13 || c === 12;
    const isCssHex = (c) =>
      (c >= 48 && c <= 57) || (c >= 65 && c <= 70) || (c >= 97 && c <= 102);
    const isCssIdentStart = (c) =>
      (c >= 65 && c <= 90) || (c >= 97 && c <= 122) || c === 95 || c >= 128;
    const isCssIdentChar = (c) =>
      isCssIdentStart(c) || (c >= 48 && c <= 57) || c === 45;

    function readCssEscape(str, start, len) {
      if (start + 1 >= len) return null;
      const esc = str.charCodeAt(start + 1);
      if (esc === 10 || esc === 13 || esc === 12) return null;
      if (isCssHex(esc)) {
        let j = start + 1;
        const hexEnd = Math.min(len, j + 6);
        let cp = 0;
        while (j < hexEnd && isCssHex(str.charCodeAt(j))) {
          const h = str.charCodeAt(j);
          cp = (cp << 4) | (h <= 57 ? h - 48 : (h <= 70 ? h - 55 : h - 87));
          j++;
        }
        if (j < len && isCssWs(str.charCodeAt(j))) {
          if (str.charCodeAt(j) === 13 && j + 1 < len && str.charCodeAt(j + 1) === 10) j += 2;
          else j += 1;
        }
        const ch = (cp === 0 || (cp >= 0xD800 && cp <= 0xDFFF) || cp > 0x10FFFF)
          ? '\uFFFD'
          : String.fromCodePoint(cp);
        return { next: j, ch };
      }
      const cp = str.codePointAt(start + 1);
      return { next: start + 1 + (cp > 0xFFFF ? 2 : 1), ch: String.fromCodePoint(cp) };
    }

    function readCssIdent(str, start, len) {
      let i = start;
      if (i >= len) return null;
      let out = '';
      const c0 = str.charCodeAt(i);
      if (c0 === 45) { // '-'
        out += '-';
        i++;
        if (i >= len) return null;
        const c1 = str.charCodeAt(i);
        if (c1 === 45) {
          out += '-';
          i++;
        } else if (c1 === 92) { // '\'
          const esc = readCssEscape(str, i, len);
          if (!esc) return null;
          out += esc.ch;
          i = esc.next;
        } else if (isCssIdentStart(c1)) {
          out += str[i];
          i++;
        } else {
          return null;
        }
      } else if (c0 === 92) { // '\'
        const esc = readCssEscape(str, i, len);
        if (!esc) return null;
        out += esc.ch;
        i = esc.next;
      } else if (isCssIdentStart(c0)) {
        out += str[i];
        i++;
      } else {
        return null;
      }
      while (i < len) {
        const c = str.charCodeAt(i);
        if (isCssIdentChar(c)) {
          out += str[i];
          i++;
        } else if (c === 92) {
          const esc = readCssEscape(str, i, len);
          if (!esc) return null;
          out += esc.ch;
          i = esc.next;
        } else {
          break;
        }
      }
      return { end: i, value: out };
    }

    function isValidLineHeight(tok) {
      if (!tok) return false;
      if (tok.toLowerCase() === 'normal') return true;
      const m = FONT_LINE_HEIGHT_RE.exec(tok);
      if (!m) return false;
      const n = parseFloat(m[1]);
      return Number.isFinite(n) && n >= 0;
    }

    function isValidFontFamily(family) {
      if (!family) return false;
      let i = 0;
      const len = family.length;
      while (i < len) {
        while (i < len && isCssWs(family.charCodeAt(i))) i++;
        if (i >= len || family[i] === ',') return false;
        const ch = family[i];
        if (ch === '"' || ch === "'") {
          const quote = ch;
          i++;
          const start = i;
          while (i < len && family[i] !== quote) {
            const code = family.charCodeAt(i);
            if (code === 10 || code === 13 || code === 12) return false;
            if (code === 92) {
              if (i + 1 >= len) return false;
              i += 2;
              continue;
            }
            i++;
          }
          if (i >= len || i === start) return false;
          i++;
          while (i < len && isCssWs(family.charCodeAt(i))) i++;
          if (i < len && family[i] !== ',') return false;
        } else {
          let wordCount = 0;
          while (i < len && family[i] !== ',') {
            const ident = readCssIdent(family, i, len);
            if (!ident) return false;
            const word = ident.value.toLowerCase();
            if (Object.prototype.hasOwnProperty.call(CSS_WIDE_FONT_KEYWORDS, word)) return false;
            wordCount++;
            i = ident.end;
            const wsStart = i;
            while (i < len && isCssWs(family.charCodeAt(i))) i++;
            if (i < len && family[i] !== ',' && i === wsStart) return false;
          }
          if (wordCount === 0) return false;
        }
        if (i < len && family[i] === ',') {
          i++;
          if (i >= len) return false;
        }
      }
      return true;
    }

    function parseFont(fontStr) {
      const s = String(fontStr || '').trim();
      if (!s) return null;
      const lower = s.toLowerCase();
      if (Object.prototype.hasOwnProperty.call(SYSTEM_FONTS, lower)) {
        return { family: 'sans-serif', size: 16, weight: 400, italic: false, tabular: false };
      }
      let weight = 400;
      let italic = false;
      let tabular = false;
      let seenStyle = false;
      let seenVariant = false;
      let seenWeight = false;
      let seenStretch = false;
      let normalCount = 0;

      const len = s.length;
      let i = 0;
      const skipWs = () => { while (i < len && isCssWs(s.charCodeAt(i))) i++; };
      const readToken = () => {
        skipWs();
        const start = i;
        while (i < len && !isCssWs(s.charCodeAt(i))) i++;
        return s.slice(start, i);
      };

      let size = NaN;
      while (i < len) {
        const tok = readToken();
        if (!tok) return null;

        const slashIdx = tok.indexOf('/');
        const sizeCandidate = slashIdx === -1 ? tok : tok.slice(0, slashIdx);
        const sizeMatch = FONT_SIZE_RE.exec(sizeCandidate);
        if (sizeMatch) {
          const raw = parseFloat(sizeMatch[1]);
          const mult = FONT_SIZE_UNIT_PX[sizeMatch[2].toLowerCase()];
          const px = raw * mult;
          if (!Number.isFinite(raw) || !(raw > 0) || !Number.isFinite(px) || !(px > 0)) return null;
          size = px;
          if (slashIdx !== -1) {
            const lhPart = tok.slice(slashIdx + 1);
            const lh = lhPart || readToken();
            if (!isValidLineHeight(lh)) return null;
          } else {
            skipWs();
            if (i < len && s[i] === '/') {
              i++;
              const lh = readToken();
              if (!isValidLineHeight(lh)) return null;
            }
          }
          break;
        }
        if (slashIdx !== -1) return null;

        const tokLow = tok.toLowerCase();
        if (tokLow === 'normal') {
          normalCount++;
        } else if (tokLow === 'italic' || tokLow === 'oblique') {
          if (seenStyle) return null;
          seenStyle = true;
          italic = true;
          if (tokLow === 'oblique') {
            const saved = i;
            const maybeAngle = readToken();
            if (!(FONT_ANGLE_RE.test(maybeAngle) && Number.isFinite(parseFloat(maybeAngle)))) {
              i = saved;
            }
          }
        } else if (tokLow === 'small-caps') {
          if (seenVariant) return null;
          seenVariant = true;
        } else if (tokLow === 'tabular-nums') {
          if (tabular) return null;
          tabular = true;
        } else if (tokLow === 'bold' || tokLow === 'bolder') {
          if (seenWeight) return null;
          seenWeight = true;
          weight = 700;
        } else if (tokLow === 'lighter') {
          if (seenWeight) return null;
          seenWeight = true;
          weight = 300;
        } else if (FONT_WEIGHT_NUM_RE.test(tok)) {
          if (seenWeight) return null;
          const w = parseFloat(tok);
          if (!Number.isFinite(w) || w < 1 || w > 1000) return null;
          seenWeight = true;
          weight = Math.round(w);
        } else if (Object.prototype.hasOwnProperty.call(FONT_STRETCH, tokLow)) {
          if (seenStretch) return null;
          seenStretch = true;
        } else {
          return null;
        }

        const usedSlots = (seenStyle ? 1 : 0) + (seenVariant ? 1 : 0) + (seenWeight ? 1 : 0) + (seenStretch ? 1 : 0);
        if (usedSlots + normalCount > 4) return null;
      }

      if (!(size > 0) || !Number.isFinite(size)) return null;
      skipWs();
      const family = s.slice(i).trim();
      if (!isValidFontFamily(family)) return null;
      return { family, size, weight, italic, tabular };
    }

    // CSS <length> parser for ctx.letterSpacing: accepts a bare 0 or a number followed by `px`.
    // Returns the value in pixels, or NaN for anything else (invalid values leave the current spacing).
    function parseLetterSpacing(v) {
      const s = String(v).trim().toLowerCase();
      if (s === '0' || s === '' || s === 'normal') return 0;
      const m = /^([-+]?(?:[0-9]*\.)?[0-9]+(?:e[-+]?[0-9]+)?)px$/.exec(s);
      return m ? parseFloat(m[1]) : NaN;
    }

    function domError(name, message) {
      if (typeof host.DOMException === 'function') return new host.DOMException(message, name);
      const e = new Error(message);
      e.name = name;
      return e;
    }

    const finite = (...v) => v.every(Number.isFinite);

    // While a context records, its arguments must already be primitives of the expected type, so no user code
    // (valueOf, toString, getters or Proxy traps) runs between beginDrawList() and endDrawList(). Spec letters:
    // n number, N number or undefined, s string, S string, undefined or null, B boolean or undefined, . unchecked.
    const RECORDED_KINDS = { n: 'a number', N: 'a number', s: 'a string', S: 'a string', b: 'a boolean', B: 'a boolean' };
    function checkRecorded(command, spec) {
      for (let i = 0; i < spec.length; i++) {
        const k = spec[i], v = arguments[i + 2], t = typeof v;
        if (k === '.' || (k === 'n' ? t === 'number' : k === 'N' ? t === 'number' || v === undefined :
          k === 's' ? t === 'string' : k === 'S' ? t === 'string' || v == null :
          k === 'b' ? t === 'boolean' : t === 'boolean' || v === undefined)) continue;
        throw new TypeError(command + ': argument ' + (i + 1) + ' must be ' + RECORDED_KINDS[k] + ' while recording a draw list');
      }
    }
    const SET_LINE_DASH_RECORDING = 'setLineDash: not allowed while recording a draw list; set the dash on the context that plays the list';
    const ROUND_RECT_RADII = 'roundRect: radii must be one number while recording a draw list';
    function rejectRecordedValue(name, kind) {
      throw new TypeError(name + ': value must be ' + kind + ' while recording a draw list');
    }

    // ---- Argument conversion ----
    // Out of line so primitive arguments stay on the inlined fast path. A conversion may run user code, which
    // may itself draw, begin or end a recording; every call converts all its arguments before it sends or
    // records anything, and decides between live and recorded from the state after conversion.
    function toNumber(v) { return +v; }
    function toInt(v) { return v | 0; }
    function toText(v) { return String(v); }
    const BEGIN_IN_PATH = 'beginDrawList: not allowed while this context is drawing a Path2D';

    // ---- Gradients & Patterns ----
    // Runtime gradients and patterns: recognized during recording without running Proxy traps.
    const paintObjects = new WeakSet();
    class CanvasGradientShim {
      constructor(type, params) {
        paintObjects.add(this);
        this._type = type;
        this._params = params;
        this._stops = [];
        this._ver = 0;
      }
      addColorStop(offset, color) {
        const o = (typeof offset === 'number' ? offset : toNumber(offset));
        color = (typeof color === 'string' ? color : toText(color));
        if (!(o >= 0 && o <= 1)) throw domError('IndexSizeError', 'addColorStop: offset must be in [0, 1]');
        const c = parseColor(color);
        if (!c) throw domError('SyntaxError', 'addColorStop: invalid color ' + color);
        this._stops.push(o, c[0], c[1], c[2], c[3]);
        this._ver++;
      }
    }

    const PATTERN_REPETITION = { repeat: 0, 'repeat-x': 1, 'repeat-y': 2, 'no-repeat': 3, '': 0 };
    const patternRegistry = typeof host.FinalizationRegistry === 'function'
      ? new host.FinalizationRegistry((pid) => { if (bridge.__CK_C_RELEASE_PATTERN) bridge.__CK_C_RELEASE_PATTERN(pid); })
      : null;

    const MAX_DRAW_LIST_PAYLOAD = 512 * 1024;
    const MAX_DRAW_LIST_COMMANDS = 8192;
    const MAX_DRAW_LIST_PATH_WORDS = 65536;
    const MAX_ACTIVE_RECORDINGS = 16;
    const MAX_LIVE_DRAW_LISTS = 64;

    // Rebuild UTF-16 units so even a short slice cannot pin its parent in a snapshot.
    function copyDrawListString(s) {
      let copy = '';
      const units = [];
      for (let i = 0; i < s.length; i++) {
        units.push(s.charCodeAt(i));
        if (units.length === 4096) {
          copy += String.fromCharCode(...units);
          units.length = 0;
        }
      }
      return copy + String.fromCharCode(...units);
    }

    const drawListRegistry = typeof host.FinalizationRegistry === 'function'
      ? new host.FinalizationRegistry((lid) => { if (bridge.__CK_C_DRAW_LIST_RELEASE) bridge.__CK_C_DRAW_LIST_RELEASE(lid); })
      : null;
    const drawListWarned = Object.create(null);
    function warnDrawListUnsupported(feature) {
      if (drawListWarned[feature]) return;
      drawListWarned[feature] = true;
      if (host.console && typeof host.console.warn === 'function') {
        host.console.warn('[CouchKit] DrawList v1 ignores ' + feature + ' during beginDrawList()..endDrawList()');
      }
    }

    // A list handle's state lives here, keyed by the handle the runtime made. Every entry point looks the
    // handle up without reading its properties, so copies and Proxies are rejected without running a trap.
    const drawLists = new WeakMap();
    function listState(handle, command) {
      const state = drawLists.get(handle);
      if (state === undefined) throw new TypeError(command + ': ' + NOT_A_DRAW_LIST);
      return state;
    }
    const NOT_A_DRAW_LIST = 'argument must be a CouchDrawList returned by endDrawList()';
    // Only endDrawList() holds the token, so `new list.constructor(...)` cannot mint a handle.
    const LIST_TOKEN = Object.freeze({});
    class CouchDrawListShim {
      constructor(token, lid, commandCount) {
        if (token !== LIST_TOKEN) throw new TypeError('Illegal constructor');
        drawLists.set(this, { id: lid, commandCount: commandCount | 0, disposed: false });
        if (drawListRegistry) drawListRegistry.register(this, lid, this);
      }
      get commandCount() { return listState(this, 'commandCount').commandCount; }
      get disposed() { return listState(this, 'disposed').disposed; }
      dispose() {
        const state = listState(this, 'dispose');
        if (state.disposed) return;
        state.disposed = true;
        if (drawListRegistry) drawListRegistry.unregister(this);
        if (bridge.__CK_C_DRAW_LIST_RELEASE) bridge.__CK_C_DRAW_LIST_RELEASE(state.id);
      }
    }

    class CanvasPatternShim {
      constructor(pid) {
        paintObjects.add(this);
        this._pid = pid;
        // The pattern's local transform ([a, b, c, d, e, f]). Identity by default; _syncPaint re-sends it
        // alongside the native paint whenever `_ver` has changed since the last sync.
        this._tx = IDENTITY_2D.slice();
        this._ver = 0;
        if (patternRegistry) patternRegistry.register(this, pid);
      }
      // setTransform(matrix?): accepts a DOMMatrix / DOMMatrixReadOnly / {a, b, c, d, e, f}. A missing or
      // non-finite matrix resets to identity, as in browsers.
      setTransform(m) {
        let next;
        if (m === undefined || m === null) {
          next = IDENTITY_2D.slice();
        } else if (typeof m === 'object') {
          next = matrixArgs(m);
          if (!finite(...next)) next = IDENTITY_2D.slice();
        } else {
          return;
        }
        const cur = this._tx;
        if (cur[0] === next[0] && cur[1] === next[1] && cur[2] === next[2] &&
            cur[3] === next[3] && cur[4] === next[4] && cur[5] === next[5]) return;
        this._tx = next;
        this._ver++;
      }
    }

    // ---- DOMMatrix / DOMMatrixReadOnly (2D) ----
    // Matrices are stored as [a, b, c, d, e, f]; 3D components read back as identity. A 2D matrix maps
    // (x, y) to (a*x + c*y + e, b*x + d*y + f), and m.multiply(n) applies n first.
    const RAD_PER_DEG = Math.PI / 180;
    const IDENTITY_2D = [1, 0, 0, 1, 0, 0];

    function matrixArgs(m) {
      const pick = (k, alt, dflt) => (m[k] !== undefined ? +m[k] : m[alt] !== undefined ? +m[alt] : dflt);
      return [pick('a', 'm11', 1), pick('b', 'm12', 0), pick('c', 'm21', 0), pick('d', 'm22', 1), pick('e', 'm41', 0), pick('f', 'm42', 0)];
    }

    function mul2d(m, n) {
      return [
        m[0] * n[0] + m[2] * n[1], m[1] * n[0] + m[3] * n[1],
        m[0] * n[2] + m[2] * n[3], m[1] * n[2] + m[3] * n[3],
        m[0] * n[4] + m[2] * n[5] + m[4], m[1] * n[4] + m[3] * n[5] + m[5],
      ];
    }

    function invert2d(m) {
      const det = m[0] * m[3] - m[1] * m[2];
      if (det === 0 || !Number.isFinite(det)) return [NaN, NaN, NaN, NaN, NaN, NaN];
      return [m[3] / det, -m[1] / det, -m[2] / det, m[0] / det, (m[2] * m[5] - m[3] * m[4]) / det, (m[1] * m[4] - m[0] * m[5]) / det];
    }

    // CSS <transform-list> subset accepted by the DOMMatrix string constructor and setMatrixValue().
    function cssLengthPx(tok) {
      const m = /^([-+]?(?:[0-9]*\.)?[0-9]+(?:e[-+]?[0-9]+)?)(px)?$/.exec(tok);
      return m ? parseFloat(m[1]) : NaN;
    }
    function cssAngleRad(tok) {
      const deg = cssHue(tok);
      return deg * RAD_PER_DEG;
    }
    function parseTransformList(str) {
      const s = String(str).trim().toLowerCase();
      if (s === '' || s === 'none') return IDENTITY_2D.slice();
      const re = /\s*([a-z0-9]+)\(\s*([^()]*?)\s*\)\s*/y;
      let m = IDENTITY_2D.slice();
      let pos = 0;
      while (pos < s.length) {
        re.lastIndex = pos;
        const fn = re.exec(s);
        if (!fn) throw domError('SyntaxError', 'DOMMatrix: invalid transform list ' + str);
        pos = re.lastIndex;
        const args = fn[2] === '' ? [] : fn[2].split(/\s*,\s*|\s+/);
        const n = (i, f, dflt) => (args[i] === undefined ? dflt : f(args[i]));
        let t;
        switch (fn[1]) {
          case 'matrix': t = args.length === 6 ? args.map(Number) : null; break;
          case 'translate': t = [1, 0, 0, 1, n(0, cssLengthPx), n(1, cssLengthPx, 0)]; break;
          case 'translatex': t = [1, 0, 0, 1, n(0, cssLengthPx), 0]; break;
          case 'translatey': t = [1, 0, 0, 1, 0, n(0, cssLengthPx)]; break;
          case 'scale': { const x = n(0, Number); t = [x, 0, 0, n(1, Number, x), 0, 0]; break; }
          case 'scalex': t = [n(0, Number), 0, 0, 1, 0, 0]; break;
          case 'scaley': t = [1, 0, 0, n(0, Number), 0, 0]; break;
          case 'rotate': { const r = n(0, cssAngleRad); t = [Math.cos(r), Math.sin(r), -Math.sin(r), Math.cos(r), 0, 0]; break; }
          case 'skew': t = [1, Math.tan(n(1, cssAngleRad, 0)), Math.tan(n(0, cssAngleRad)), 1, 0, 0]; break;
          case 'skewx': t = [1, 0, Math.tan(n(0, cssAngleRad)), 1, 0, 0]; break;
          case 'skewy': t = [1, Math.tan(n(0, cssAngleRad)), 0, 1, 0, 0]; break;
          default: t = null;
        }
        if (!t || args.length === 0 || !finite(...t)) throw domError('SyntaxError', 'DOMMatrix: invalid transform list ' + str);
        m = mul2d(m, t);
      }
      return m;
    }

    function matrixInit(init) {
      if (init === undefined) return IDENTITY_2D.slice();
      if (typeof init === 'string') return parseTransformList(init);
      if (init !== null && typeof init === 'object') {
        if (Array.isArray(init) || ArrayBuffer.isView(init)) {
          const v = Array.from(init, Number);
          if (v.length === 6) return v;
          if (v.length === 16) return [v[0], v[1], v[4], v[5], v[12], v[13]];
          throw new TypeError('DOMMatrix: sequence must have 6 or 16 elements');
        }
        return matrixArgs(init);
      }
      throw new TypeError('DOMMatrix: unsupported initializer');
    }

    class DOMMatrixReadOnlyShim {
      constructor(init) { this._m = matrixInit(init); }
      static fromMatrix(other) { return new this(other === undefined ? undefined : matrixArgs(other)); }
      static fromFloat32Array(arr) { return new this(Array.from(arr)); }
      static fromFloat64Array(arr) { return new this(Array.from(arr)); }

      get a() { return this._m[0]; }
      get b() { return this._m[1]; }
      get c() { return this._m[2]; }
      get d() { return this._m[3]; }
      get e() { return this._m[4]; }
      get f() { return this._m[5]; }
      get m11() { return this._m[0]; }
      get m12() { return this._m[1]; }
      get m21() { return this._m[2]; }
      get m22() { return this._m[3]; }
      get m41() { return this._m[4]; }
      get m42() { return this._m[5]; }
      get m13() { return 0; }
      get m14() { return 0; }
      get m23() { return 0; }
      get m24() { return 0; }
      get m31() { return 0; }
      get m32() { return 0; }
      get m33() { return 1; }
      get m34() { return 0; }
      get m43() { return 0; }
      get m44() { return 1; }
      get is2D() { return true; }
      get isIdentity() {
        const m = this._m;
        return m[0] === 1 && m[1] === 0 && m[2] === 0 && m[3] === 1 && m[4] === 0 && m[5] === 0;
      }

      translate(tx, ty) { return new DOMMatrixShim(this._m).translateSelf(tx, ty); }
      scale(sx, sy, sz, ox, oy) { return new DOMMatrixShim(this._m).scaleSelf(sx, sy, sz, ox, oy); }
      scaleNonUniform(sx, sy) { return new DOMMatrixShim(this._m).scaleSelf(sx === undefined ? 1 : sx, sy === undefined ? 1 : sy); }
      rotate(rx, ry, rz) { return new DOMMatrixShim(this._m).rotateSelf(rx, ry, rz); }
      rotateFromVector(x, y) { return new DOMMatrixShim(this._m).rotateFromVectorSelf(x, y); }
      skewX(sx) { return new DOMMatrixShim(this._m).skewXSelf(sx); }
      skewY(sy) { return new DOMMatrixShim(this._m).skewYSelf(sy); }
      multiply(other) { return new DOMMatrixShim(this._m).multiplySelf(other); }
      flipX() { return new DOMMatrixShim(mul2d(this._m, [-1, 0, 0, 1, 0, 0])); }
      flipY() { return new DOMMatrixShim(mul2d(this._m, [1, 0, 0, -1, 0, 0])); }
      inverse() { return new DOMMatrixShim(this._m).invertSelf(); }
      transformPoint(p) {
        const m = this._m;
        const x = p && p.x !== undefined ? +p.x : 0;
        const y = p && p.y !== undefined ? +p.y : 0;
        const z = p && p.z !== undefined ? +p.z : 0;
        const w = p && p.w !== undefined ? +p.w : 1;
        return { x: m[0] * x + m[2] * y + m[4] * w, y: m[1] * x + m[3] * y + m[5] * w, z, w };
      }
      toFloat32Array() { return Float32Array.from(this._column16()); }
      toFloat64Array() { return Float64Array.from(this._column16()); }
      _column16() {
        const m = this._m;
        return [m[0], m[1], 0, 0, m[2], m[3], 0, 0, 0, 0, 1, 0, m[4], m[5], 0, 1];
      }
      toString() { return 'matrix(' + this._m.join(', ') + ')'; }
      toJSON() {
        const o = { is2D: true, isIdentity: this.isIdentity };
        ['a', 'b', 'c', 'd', 'e', 'f', 'm11', 'm12', 'm13', 'm14', 'm21', 'm22', 'm23', 'm24', 'm31', 'm32', 'm33', 'm34', 'm41', 'm42', 'm43', 'm44']
          .forEach((k) => { o[k] = this[k]; });
        return o;
      }
    }

    class DOMMatrixShim extends DOMMatrixReadOnlyShim {
      translateSelf(tx, ty) {
        this._m = mul2d(this._m, [1, 0, 0, 1, +tx || 0, +ty || 0]);
        return this;
      }
      scaleSelf(sx, sy, sz, ox, oy) {
        const x = sx === undefined ? 1 : +sx;
        const y = sy === undefined ? x : +sy;
        const tx = +ox || 0, ty = +oy || 0;
        this._m = mul2d(mul2d(mul2d(this._m, [1, 0, 0, 1, tx, ty]), [x, 0, 0, y, 0, 0]), [1, 0, 0, 1, -tx, -ty]);
        return this;
      }
      // Angles in degrees. With one argument it is the Z rotation (the only one a 2D matrix can hold).
      rotateSelf(rx, ry, rz) {
        const deg = ry === undefined && rz === undefined ? +rx || 0 : +rz || 0;
        const r = deg * RAD_PER_DEG, cs = Math.cos(r), sn = Math.sin(r);
        this._m = mul2d(this._m, [cs, sn, -sn, cs, 0, 0]);
        return this;
      }
      rotateFromVectorSelf(x, y) {
        const r = Math.atan2(+y || 0, +x || 0);
        this._m = mul2d(this._m, [Math.cos(r), Math.sin(r), -Math.sin(r), Math.cos(r), 0, 0]);
        return this;
      }
      skewXSelf(sx) {
        this._m = mul2d(this._m, [1, 0, Math.tan((+sx || 0) * RAD_PER_DEG), 1, 0, 0]);
        return this;
      }
      skewYSelf(sy) {
        this._m = mul2d(this._m, [1, Math.tan((+sy || 0) * RAD_PER_DEG), 0, 1, 0, 0]);
        return this;
      }
      multiplySelf(other) {
        this._m = mul2d(this._m, other === undefined ? IDENTITY_2D : matrixArgs(other));
        return this;
      }
      preMultiplySelf(other) {
        this._m = mul2d(other === undefined ? IDENTITY_2D : matrixArgs(other), this._m);
        return this;
      }
      invertSelf() {
        this._m = invert2d(this._m);
        return this;
      }
      setMatrixValue(str) {
        this._m = parseTransformList(str);
        return this;
      }
    }
    ['a', 'b', 'c', 'd', 'e', 'f'].forEach((k, i) => {
      const set = function (v) { this._m[i] = +v; };
      Object.defineProperty(DOMMatrixShim.prototype, k, { get() { return this._m[i]; }, set, configurable: true });
      Object.defineProperty(DOMMatrixShim.prototype, ['m11', 'm12', 'm21', 'm22', 'm41', 'm42'][i],
        { get() { return this._m[i]; }, set, configurable: true });
    });

    // ---- Path2D ----
    // Recorded path commands replayed into the context's native path at fill/stroke/clip time, so they pick up
    // the current transform exactly as Canvas2D specifies. `new Path2D(svgPathData)` parses SVG path strings.
    function roundRectRadii(radii) {
      let list = radii === undefined ? [0] : (typeof radii === 'object' && radii !== null && typeof radii[Symbol.iterator] === 'function') ? Array.from(radii) : [radii];
      if (list.length < 1 || list.length > 4) throw new RangeError('roundRect: radii must have 1 to 4 entries');
      list = list.map((r) => (r !== null && typeof r === 'object' ? +r.x : +r));
      return list;
    }

    // A Path2D's operations live only here, keyed by the Path2D the runtime made, so copies, addPath, drawing
    // and recording read runtime-owned arrays and never a property of a user object. Any other object, including
    // a Proxy or Object.create() of a Path2D, has no operations of its own.
    const pathOps = new WeakMap();
    // Live drawing and path building accept what main accepted: any object that is an instanceof Path2D uses
    // the operations of the Path2D its PATH_SELF property names, so a Proxy or Object.create() of a Path2D
    // draws like the original. Recording never uses this lookup.
    const PATH_SELF = Symbol('Path2D');
    function livePathOps(a) {
      const ops = pathOps.get(a);
      if (ops !== undefined) return ops;
      if (a === null || (typeof a !== 'object' && typeof a !== 'function') || !(a instanceof Path2DShim)) return undefined;
      const own = pathOps.get(a[PATH_SELF]);
      if (own === undefined) throw new TypeError('Path2D: the object has no path data');
      return own;
    }
    class Path2DShim {
      constructor(src) {
        const from = livePathOps(src);
        pathOps.set(this, from ? from.slice() : []);
        Object.defineProperty(this, PATH_SELF, { value: this });
        if (typeof src === 'string') parseSvgPath(this, src);
      }
      addPath(path, m) {
        const other = livePathOps(path);
        if (!other) throw new TypeError('Path2D.addPath: argument is not a Path2D');
        const ops = livePathOps(this);
        if (!ops) throw new TypeError('Path2D.addPath: receiver is not a Path2D');
        if (m && typeof m === 'object') {
          const args = matrixArgs(m);
          if (!finite(...args)) return;
          ops.push(['addPath', args, other.slice()]);
        } else {
          for (let i = 0, n = other.length; i < n; i++) ops.push(other[i]);
        }
      }
    }
    // A Path2D keeps each call's arguments as given and the context converts them when the path is used, as
    // on main. While recording, every argument of the path must already be a primitive of the expected type,
    // the same rule the context's own methods apply.
    const PATH2D_RECORDED = { moveTo: 'nn', lineTo: 'nn', closePath: '', quadraticCurveTo: 'nnnn',
      bezierCurveTo: 'nnnnnn', arcTo: 'nnnnn', arc: 'nnnnnB', ellipse: 'nnnnnnNB', rect: 'nnnn', roundRect: 'nnnn' };
    Object.keys(PATH2D_RECORDED).forEach((name) => {
      Path2DShim.prototype[name] = function (...args) {
        if ((name === 'arc' || name === 'arcTo') && negative(args[name === 'arc' ? 2 : 4])) {
          throw domError('IndexSizeError', name + ': negative radius');
        }
        if (name === 'ellipse' && (negative(args[2]) || negative(args[3]))) throw domError('IndexSizeError', 'ellipse: negative radius');
        const ops = livePathOps(this);
        if (!ops) throw new TypeError('Path2D.' + name + ': receiver is not a Path2D');
        ops.push([name, args]);
      };
    });
    const negative = v => (typeof v === 'number' ? v : toNumber(v)) < 0;
    function checkRecordedPath(ctx, command, ops) {
      for (let i = 0; i < ops.length; i++) {
        const op = ops[i], name = op[0], a = op[1];
        if (name === 'addPath') {
          checkRecordedPath(ctx, command, op[2]);
          continue;
        }
        checkRecorded(command + ': Path2D ' + name, PATH2D_RECORDED[name], a[0], a[1], a[2], a[3], a[4], a[5], a[6], a[7]);
        if (name === 'roundRect' && a[4] !== undefined) {
          if (typeof a[4] !== 'number') throw new TypeError(ROUND_RECT_RADII);
          if (a[4] < 0) throw new RangeError('roundRect: negative radius');
        }
      }
    }

    // ---- SVG path data ----
    // Full SVG path grammar: M L H V C S Q T A Z in absolute and relative forms, implicit command repetition
    // (extra moveto pairs become linetos), compact numbers ("1.5.5", "1e-3") and packed arc flags ("a1 1 0 01 5 5").
    // Parsing stops at the first error and keeps the segments before it, as SVG specifies.
    const SVG_ARG_COUNT = { m: 2, l: 2, h: 1, v: 1, c: 6, s: 4, q: 4, t: 2, a: 7, z: 0 };
    const SVG_NUMBER_RE = /[-+]?(?:[0-9]+\.?[0-9]*|\.[0-9]+)(?:[eE][-+]?[0-9]+)?/y;

    // Endpoint-to-center arc conversion (SVG 2 implementation notes, B.2.4), emitted as one ellipse() segment.
    function svgArc(path, x1, y1, rx, ry, rotDeg, large, sweep, x2, y2) {
      if (x1 === x2 && y1 === y2) return;
      rx = Math.abs(rx);
      ry = Math.abs(ry);
      if (rx === 0 || ry === 0) { path.lineTo(x2, y2); return; }
      const phi = (rotDeg % 360) * RAD_PER_DEG, cs = Math.cos(phi), sn = Math.sin(phi);
      const hx = (x1 - x2) / 2, hy = (y1 - y2) / 2;
      const x1p = cs * hx + sn * hy, y1p = -sn * hx + cs * hy;
      const lambda = (x1p * x1p) / (rx * rx) + (y1p * y1p) / (ry * ry);
      if (lambda > 1) { const k = Math.sqrt(lambda); rx *= k; ry *= k; }
      const rx2 = rx * rx, ry2 = ry * ry;
      const den = rx2 * y1p * y1p + ry2 * x1p * x1p;
      let coef = Math.sqrt(Math.max(0, (rx2 * ry2 - den) / den));
      if (large === sweep) coef = -coef;
      const cxp = (coef * rx * y1p) / ry, cyp = (-coef * ry * x1p) / rx;
      const cx = cs * cxp - sn * cyp + (x1 + x2) / 2, cy = sn * cxp + cs * cyp + (y1 + y2) / 2;
      const ux = (x1p - cxp) / rx, uy = (y1p - cyp) / ry;
      const vx = (-x1p - cxp) / rx, vy = (-y1p - cyp) / ry;
      const start = Math.atan2(uy, ux);
      let delta = Math.atan2(ux * vy - uy * vx, ux * vx + uy * vy);
      if (!sweep && delta > 0) delta -= 2 * Math.PI;
      else if (sweep && delta < 0) delta += 2 * Math.PI;
      path.ellipse(cx, cy, rx, ry, phi, start, start + delta, !sweep);
    }

    function parseSvgPath(path, d) {
      const n = d.length;
      let i = 0;
      const isWsp = (ch) => ch === ' ' || ch === '\t' || ch === '\n' || ch === '\r' || ch === '\f';
      const skipWsp = () => { while (i < n && isWsp(d[i])) i++; };
      const number = () => {
        SVG_NUMBER_RE.lastIndex = i;
        const m = SVG_NUMBER_RE.exec(d);
        if (!m) return NaN;
        i = SVG_NUMBER_RE.lastIndex;
        return parseFloat(m[0]);
      };
      const flag = () => {
        const ch = d[i];
        if (ch !== '0' && ch !== '1') return NaN;
        i++;
        return ch === '1';
      };
      // Current point, subpath start, and the last cubic / quadratic control points (for S / T reflection).
      let x = 0, y = 0, sx = 0, sy = 0, cx2 = 0, cy2 = 0, qx = 0, qy = 0;
      let cmd = '', prev = '';
      const args = [0, 0, 0, 0, 0, 0, 0];
      for (;;) {
        skipWsp();
        if (i >= n) return;
        const ch = d[i];
        if ((ch >= 'a' && ch <= 'z') || (ch >= 'A' && ch <= 'Z')) {
          const lc = ch.toLowerCase();
          if (SVG_ARG_COUNT[lc] === undefined || (cmd === '' && lc !== 'm')) return;
          cmd = ch;
          i++;
        } else if (cmd === '' || cmd === 'z' || cmd === 'Z') {
          return;
        }
        const lc = cmd.toLowerCase();
        const rel = cmd === lc;
        const count = SVG_ARG_COUNT[lc];
        for (let k = 0; k < count; k++) {
          skipWsp();
          if (k > 0 && d[i] === ',') { i++; skipWsp(); }
          const v = lc === 'a' && (k === 3 || k === 4) ? flag() : number();
          if (typeof v === 'number' && Number.isNaN(v)) return;
          args[k] = v;
        }
        const ox = rel ? x : 0, oy = rel ? y : 0;
        switch (lc) {
          case 'm':
            x = sx = args[0] + ox; y = sy = args[1] + oy;
            path.moveTo(x, y);
            cmd = rel ? 'l' : 'L';
            break;
          case 'l':
            x = args[0] + ox; y = args[1] + oy;
            path.lineTo(x, y);
            break;
          case 'h':
            x = args[0] + ox;
            path.lineTo(x, y);
            break;
          case 'v':
            y = args[0] + oy;
            path.lineTo(x, y);
            break;
          case 'c':
            cx2 = args[2] + ox; cy2 = args[3] + oy;
            path.bezierCurveTo(args[0] + ox, args[1] + oy, cx2, cy2, x = args[4] + ox, y = args[5] + oy);
            break;
          case 's': {
            const r = prev === 'c' || prev === 's';
            const c1x = r ? 2 * x - cx2 : x, c1y = r ? 2 * y - cy2 : y;
            cx2 = args[0] + ox; cy2 = args[1] + oy;
            path.bezierCurveTo(c1x, c1y, cx2, cy2, x = args[2] + ox, y = args[3] + oy);
            break;
          }
          case 'q':
            qx = args[0] + ox; qy = args[1] + oy;
            path.quadraticCurveTo(qx, qy, x = args[2] + ox, y = args[3] + oy);
            break;
          case 't': {
            const r = prev === 'q' || prev === 't';
            qx = r ? 2 * x - qx : x; qy = r ? 2 * y - qy : y;
            path.quadraticCurveTo(qx, qy, x = args[0] + ox, y = args[1] + oy);
            break;
          }
          case 'a': {
            const x2 = args[5] + ox, y2 = args[6] + oy;
            svgArc(path, x, y, args[0], args[1], args[2], args[3], args[4], x2, y2);
            x = x2; y = y2;
            break;
          }
          default: // 'z'
            path.closePath();
            x = sx; y = sy;
        }
        prev = lc;
        skipWsp();
        if (d[i] === ',' && lc !== 'z') i++;
      }
    }

    const COMPOSITE_OPS = Object.create(null);
    [
      'source-over', 'lighter', 'destination-out', 'source-in', 'source-out', 'source-atop', 'destination-over',
      'destination-in', 'destination-atop', 'copy', 'xor', 'multiply', 'screen', 'overlay', 'darken', 'lighten',
      'color-dodge', 'color-burn', 'hard-light', 'soft-light', 'difference', 'exclusion', 'hue', 'saturation',
      'color', 'luminosity',
    ].forEach((name, i) => { COMPOSITE_OPS[name] = i; });
    const LINE_CAPS = { butt: 0, round: 1, square: 2 };
    const LINE_JOINS = { miter: 0, round: 1, bevel: 2 };
    const TEXT_ALIGNS = { start: 0, left: 0, center: 1, right: 2, end: 2 };
    const TEXT_BASELINES = { alphabetic: 0, top: 1, hanging: 1, middle: 2, bottom: 3, ideographic: 3 };

    // ---- CSS filter lists (ctx.filter) ----
    // Encodes a <filter-value-list> as [opcode, amount]* pairs for __CK_C_SET_FILTER, with amounts validated and
    // clamped (blur in px, hue-rotate in radians). Identity functions are dropped, so 'none', 'blur(0)' or
    // 'brightness(1)' encode as [] and leave the native filter off. Returns null for an invalid or unsupported list.
    const FILTER_OPCODES = Object.create(null);
    ['blur', 'brightness', 'contrast', 'grayscale', 'saturate', 'sepia', 'hue-rotate', 'invert', 'opacity']
      .forEach((name, i) => { FILTER_OPCODES[name] = i; });
    const FILTER_DEFAULT = [0, 1, 1, 1, 1, 1, 0, 1, 1];
    const FILTER_IDENTITY = [0, 1, 1, 0, 1, 0, 0, 0, 1];
    const FILTER_CLAMPED = [false, false, false, true, false, true, false, true, true];
    const FILTER_FN_RE = /\s*([a-z-]+)\(\s*([^()]*?)\s*\)\s*/y;
    const filterCache = Object.create(null);
    let filterCacheSize = 0;

    function parseFilterUncached(s) {
      if (s === 'none') return [];
      if (s === '') return null;
      const out = [];
      let pos = 0;
      while (pos < s.length) {
        FILTER_FN_RE.lastIndex = pos;
        const m = FILTER_FN_RE.exec(s);
        if (!m) return null;
        pos = FILTER_FN_RE.lastIndex;
        const op = FILTER_OPCODES[m[1]];
        if (op === undefined) return null;
        const arg = m[2];
        let v;
        if (arg === '') v = FILTER_DEFAULT[op];
        else if (op === 0) v = arg === '0' ? 0 : /px$/.test(arg) ? cssLengthPx(arg) : NaN;
        else if (op === 6) v = arg === '0' || /[a-z]$/.test(arg) ? cssHue(arg) * RAD_PER_DEG : NaN;
        else v = cssNumber(arg, 1);
        if (!Number.isFinite(v) || (op !== 6 && v < 0)) return null;
        if (FILTER_CLAMPED[op] && v > 1) v = 1;
        if (v !== FILTER_IDENTITY[op]) out.push(op, v);
      }
      return out;
    }

    function parseFilter(str) {
      const cached = filterCache[str];
      if (cached !== undefined) return cached || null;
      const res = parseFilterUncached(str.trim().toLowerCase());
      if (filterCacheSize < 128) {
        filterCache[str] = res || false;
        filterCacheSize++;
      }
      return res;
    }

    // ---- TextMetrics ----
    // `width` is measured eagerly (hot path); glyph-bounds metrics are computed on first access with the
    // font / textAlign / textBaseline that were current when measureText() was called.
    const TEXT_METRIC_INDEX = {
      actualBoundingBoxLeft: 1, actualBoundingBoxRight: 2, actualBoundingBoxAscent: 3, actualBoundingBoxDescent: 4,
      fontBoundingBoxAscent: 5, fontBoundingBoxDescent: 6, emHeightAscent: 5, emHeightDescent: 6,
    };
    class TextMetricsShim {
      constructor(ctx, text, width) {
        this.width = width;
        this._ctx = ctx;
        this._text = text;
        this._font = ctx._font;
        this._align = ctx._textAlign;
        this._baseline = ctx._textBaseline;
        this._m = null;
      }
      _metrics() {
        if (this._m) return this._m;
        const ctx = this._ctx;
        if (!bridge.__CK_C_MEASURE_TEXT_EX) {
          this._m = [this.width, 0, this.width, 0, 0, 0, 0];
        } else if (ctx._font === this._font && ctx._textAlign === this._align && ctx._textBaseline === this._baseline) {
          this._m = bridge.__CK_C_MEASURE_TEXT_EX(ctx._id, this._text);
        } else {
          ctx.save();
          ctx.font = this._font;
          ctx.textAlign = this._align;
          ctx.textBaseline = this._baseline;
          this._m = bridge.__CK_C_MEASURE_TEXT_EX(ctx._id, this._text);
          ctx.restore();
        }
        return this._m;
      }
      get alphabeticBaseline() { return 0; }
      get hangingBaseline() { return 0; }
      get ideographicBaseline() { return 0; }
    }
    Object.keys(TEXT_METRIC_INDEX).forEach((name) => {
      Object.defineProperty(TextMetricsShim.prototype, name, {
        get() { return this._metrics()[TEXT_METRIC_INDEX[name]]; },
      });
    });

    // ---- Path command queue ----
    // Path building is most of a HUD's native calls, and every JS-to-native call is costly under JavaScriptCore's
    // interpreter (tvOS has no JIT). Path calls queue here as [opcode, canvasId, args...] and cross in one
    // __CK_C_PATH_BATCH call. Every other native canvas function flushes the queue first, so native calls still
    // run in program order. Opcodes and arities must match pathBatchFn in CouchCanvasBridge.swift.
    // Opt-in draw batching (the host sets __CK_C_DRAW_BATCH): fillRect, drawImage, fillStyle and globalAlpha
    // calls queue behind the path ops, so a run of them crosses once. Same flush rule as paths: any other native
    // call, a recording, or a host read of canvas pixels (__CK_FLUSH_DRAWS) runs the queue first.
    // With __CK_C_DRAW_STATE_BATCH, live save/restore, transforms, composite and smoothing also queue.
    // Convert arguments before reserving words: getters can draw, throw or start a recording.
    const PATH_OPS = { begin: 1, moveTo: 2, lineTo: 3, close: 4, quadTo: 5, bezierTo: 6, arcTo: 7, rect: 8,
      arc: 9, ellipse: 10, roundRect: 11, roundRect4: 12, fillRect: 13, drawImage: 14, fillStyle: 15, alpha: 16,
      save: 17, restore: 18, translate: 19, scale: 20, rotate: 21, transform: 22, setTransform: 23, composite: 24, smooth: 25 };
    const PATH_SIZES = [0, 2, 4, 4, 2, 6, 8, 7, 6, 8, 10, 7, 10, 6, 12, 6, 3, 2, 2, 4, 4, 3, 8, 8, 3, 3];
    const PQ_CAP = 8192;
    const PQ = new Queue(PQ_CAP);
    let pqLen = 0;
    const pathBatchNative = callbacks.__CK_C_PATH_BATCH;
    const drawBatching = !!pathBatchNative && callbacks.__CK_C_DRAW_BATCH === true;
    const stateBatching = drawBatching && callbacks.__CK_C_DRAW_STATE_BATCH === true;
    let shimStateSkips = 0;
    host.__CK_SHIM_STATS = () => shimStateSkips;
    function pqFlush() {
      if (pqLen === 0) return;
      const n = pqLen;
      pqLen = 0;
      pathBatchNative(PQ, n);
    }
    function pqReserve(op, id) {
      const n = PATH_SIZES[op];
      if (pqLen + n > PQ_CAP) pqFlush();
      const at = pqLen;
      pqLen = at + n;
      PQ[at] = op;
      PQ[at + 1] = id;
      return at;
    }
    function queueMatrix(op, id, a, b, c, d, e, f) {
      const q = pqReserve(op, id);
      PQ[q + 2] = a; PQ[q + 3] = b; PQ[q + 4] = c; PQ[q + 5] = d; PQ[q + 6] = e; PQ[q + 7] = f;
    }
    const bridge = Object.create(null);
    for (const name of Object.getOwnPropertyNames(callbacks)) {
      if (!name.startsWith('__CK_C_')) continue;
      const native = callbacks[name];
      if (typeof native !== 'function') continue;
      if (!pathBatchNative || name === '__CK_C_PATH_BATCH' ||
          name === '__CK_C_DRAW_LIST_RELEASE' || name === '__CK_C_RELEASE_PATTERN' ||
          name === '__CK_C_GEN') {
        bridge[name] = native;
        continue;
      }
      bridge[name] = function (a, b, c, d, e, f, g, h, i, j, k) {
        if (pqLen !== 0) pqFlush();
        return native(a, b, c, d, e, f, g, h, i, j, k);
      };
    }

    // Hot methods flush inline and call the original bridge at its actual arity.
    const setFill = callbacks.__CK_C_SET_FILL, setStroke = callbacks.__CK_C_SET_STROKE;
    const fillRectNative = callbacks.__CK_C_FILL_RECT, strokeRectNative = callbacks.__CK_C_STROKE_RECT;
    const strokeNative = callbacks.__CK_C_STROKE, fillNative = callbacks.__CK_C_FILL;

    const drawImageNative = callbacks.__CK_C_DRAW_IMG;
    function queueImage(dst, id, sx, sy, sw, sh, dx, dy, dw, dh, sizing) {
      const q = pqReserve(PATH_OPS.drawImage, dst);
      PQ[q + 2] = id; PQ[q + 3] = sx; PQ[q + 4] = sy; PQ[q + 5] = sw; PQ[q + 6] = sh;
      PQ[q + 7] = dx; PQ[q + 8] = dy; PQ[q + 9] = dw; PQ[q + 10] = dh; PQ[q + 11] = sizing;
    }
    // A generation belongs to a particular backing store. Only the runtime can bind
    // a handle to it. Revocation also covers aliases and frozen public handles.
    // Recording and replay look sources up here only: a WeakMap lookup runs no user code.
    const sources = new WeakMap();
    // Live drawImage fast path. Canvases, their contexts and loaded images carry a frozen record under this
    // symbol. A record counts only on its owner, so copies, inherited lookups and Proxies fall back to the
    // WeakMap, which holds runtime handles only. Records hold a slot, never an ID, and the runtime alone
    // writes slotIds.
    const SOURCE = Symbol('CouchKit source');
    const slotIds = [0];
    const freeSlots = [];
    const slotRegistry = typeof host.FinalizationRegistry === 'function'
      ? new host.FinalizationRegistry((slot) => { slotIds[slot] = 0; freeSlots.push(slot); })
      : null;
    function newSourceSlot(owner) {
      const slot = freeSlots.length ? freeSlots.pop() : slotIds.length;
      slotIds[slot] = 0;
      if (slotRegistry) slotRegistry.register(owner, slot);
      return slot;
    }
    // `size` supplies live width and height for implicit drawImage sizes.
    function markSource(owner, slot, size) {
      Object.defineProperty(owner, SOURCE, { value: Object.freeze({ owner, slot, size }) });
    }
    // An image element has its own slot, which shows the loaded image it currently displays. Eviction clears the
    // slot of every element still showing that image; an element that was collected is skipped, because its slot
    // may already belong to another source.
    const elementImages = new WeakMap();
    const weakRef = typeof host.WeakRef === 'function' ? (o) => new host.WeakRef(o) : (o) => ({ deref: () => o });
    function bindElementSource(element) {
      markSource(element, newSourceSlot(element), element);
    }
    function linkElementSource(element, image) {
      const slot = element[SOURCE].slot;
      const previous = elementImages.get(element);
      if (previous) previous.elements.delete(slot);
      const entry = image ? sources.get(image) : undefined;
      if (entry && entry.elements && entry.id) {
        entry.elements.set(slot, weakRef(element));
        elementImages.set(element, entry);
        slotIds[slot] = entry.id;
      } else {
        elementImages.delete(element);
        slotIds[slot] = 0;
      }
    }
    // An ImageBitmap shares the source of the canvas that holds its pixels. The caller keeps that canvas
    // alive for as long as the bitmap, so the slot cannot be recycled; emptying the canvas revokes both.
    function bindBitmapSource(bitmap, canvas) {
      markSource(bitmap, canvas[SOURCE].slot, bitmap);
      const token = sources.get(canvas);
      if (token) sources.set(bitmap, token);
    }

    // ---- CanvasRenderingContext2D ----
    class Canvas2DShim {
      constructor(canvas, id) {
        this.canvas = canvas;
        this._id = id;
        this._stack = [];
        this._depth = 0;
        this._recordingDrawList = false;
        // Nonzero while a Path2D is being drawn live: its stashed path must be unstashed live.
        this._pathDepth = 0;
        this._preRecordSnap = null;
        this._preRecordStack = null;
        this._preRecordDepth = 0;
        this._initState();
      }

      // Resizing a canvas resets its context state (the native side resets its GState and aborts any
      // active draw-list recorder inside __CK_C_RESIZE).
      _resetForResize() {
        this._recordingDrawList = false;
        this._preRecordSnap = null;
        this._preRecordStack = null;
        this._preRecordDepth = 0;
        this._depth = 0;
        this._stack.length = 0;
        this._initState();
      }

      _initState() {
        this._fillSolid = this._strokeSolid = '#000000';
        this._fillStyle = '#000000';
        this._fillVer = -1;
        this._strokeStyle = '#000000';
        this._strokeVer = -1;
        this._lineWidth = 1;
        this._globalAlpha = 1;
        this._globalCompositeOperation = 'source-over';
        this._imageSmoothingEnabled = false;
        this._imageSmoothingQuality = 'low';
        this._font = '16px sans-serif';
        this._textAlign = 'start';
        this._textBaseline = 'alphabetic';
        this._lineCap = 'butt';
        this._lineJoin = 'miter';
        this._miterLimit = 10;
        this._lineDash = [];
        this._lineDashOffset = 0;
        this._shadowBlur = 0;
        this._shadowColor = 'rgba(0, 0, 0, 0)';
        this._shadowOffsetX = 0;
        this._shadowOffsetY = 0;
        this._direction = 'inherit';
        this._filter = 'none';
        this._letterSpacing = '0px';
        this._fontVariantNumeric = 'normal';
      }

      // fillStyle / strokeStyle: colors go straight to native; gradients and patterns become native paint state,
      // re-sent lazily if a gradient gained color stops after assignment.
      _setPaint(v, isStroke) {
        if (!(v instanceof CanvasGradientShim || v instanceof CanvasPatternShim)) return;
        // instanceof can run a Proxy trap that begins a recording; recording takes no gradient or pattern.
        if (this._recordingDrawList) {
          warnDrawListUnsupported('gradients and patterns');
          return;
        }
        // Swift keeps the last solid channels when installing a gradient or pattern.
        if (isStroke) {
          if (typeof this._strokeStyle === 'string') this._strokeSolid = this.strokeStyle;
          this._strokeStyle = v;
        } else {
          if (typeof this._fillStyle === 'string') this._fillSolid = this.fillStyle;
          this._fillStyle = v;
        }
        this._syncPaint(isStroke);
      }

      _rejectPaint(name, v) {
        if (!paintObjects.has(v)) rejectRecordedValue(name, 'a color string, CanvasGradient or CanvasPattern');
        warnDrawListUnsupported('gradients and patterns');
      }

      _syncPaint(isStroke) {
        const v = isStroke ? this._strokeStyle : this._fillStyle;
        if (v instanceof CanvasGradientShim) {
          bridge.__CK_C_SET_PAINT_GRADIENT(this._id, isStroke, v._type === 'radial' ? 1 : 0, v._params, v._stops);
        } else if (v instanceof CanvasPatternShim) {
          bridge.__CK_C_SET_PAINT_PATTERN(this._id, isStroke, v._pid, v._tx);
        } else {
          return;
        }
        if (isStroke) this._strokeVer = v._ver; else this._fillVer = v._ver;
      }

      _prepFill() {
        const v = this._fillStyle;
        if (typeof v !== 'string' && v._ver !== this._fillVer) this._syncPaint(false);
      }

      _prepStroke() {
        const v = this._strokeStyle;
        if (typeof v !== 'string' && v._ver !== this._strokeVer) this._syncPaint(true);
      }

      get fillStyle() { const v = this._fillStyle; return typeof v === 'string' ? serializeColor(parseColor(v, !this._recordingDrawList)) : v; }
      set fillStyle(v) {
        if (!this._id) return;
        if (typeof v !== 'string') {
          if (this._recordingDrawList) return this._rejectPaint('fillStyle', v);
          return this._setPaint(v, false);
        }
        const recording = this._recordingDrawList;
        if (!recording && host.__CK_SHIM_FAST === true && v === this._fillStyle) {
          shimStateSkips++;
          return;
        }
        if (recording && this._payloadLeft < 0) return;
        const c = parseColor(v, !recording);
        if (!c) return;
        if (recording) {
          if (!this._canRecord()) return;
          v = this._payloadString(v);
          if (v === null) return;
        }
        this._fillStyle = v;
        this._fillVer = -1;
        if (drawBatching && !recording) {
          if (pqLen + 6 > PQ_CAP) pqFlush();
          const q = pqLen;
          pqLen = q + 6;
          PQ[q] = 15; PQ[q + 1] = this._id;
          PQ[q + 2] = c[0]; PQ[q + 3] = c[1]; PQ[q + 4] = c[2]; PQ[q + 5] = c[3];
          return;
        }
        if (pqLen !== 0) pqFlush();
        setFill(this._id, c[0], c[1], c[2], c[3]);
      }

      get strokeStyle() { const v = this._strokeStyle; return typeof v === 'string' ? serializeColor(parseColor(v, !this._recordingDrawList)) : v; }
      set strokeStyle(v) {
        if (!this._id) return;
        if (typeof v !== 'string') {
          if (this._recordingDrawList) return this._rejectPaint('strokeStyle', v);
          return this._setPaint(v, true);
        }
        const recording = this._recordingDrawList;
        if (recording && this._payloadLeft < 0) return;
        const c = parseColor(v, !recording);
        if (!c) return;
        if (recording) {
          if (!this._canRecord()) return;
          v = this._payloadString(v);
          if (v === null) return;
        }
        this._strokeStyle = v;
        this._strokeVer = -1;
        if (pqLen !== 0) pqFlush();
        setStroke(this._id, c[0], c[1], c[2], c[3]);
      }

      get lineWidth() { return this._lineWidth; }
      set lineWidth(v) {
        if (this._recordingDrawList && typeof v !== 'number') rejectRecordedValue('lineWidth', 'a number');
        const n = (typeof v === 'number' ? v : toNumber(v));
        if (!this._id) return;
        if (!(n > 0) || n === Infinity) return;
        if (this._recordingDrawList && !this._canRecord()) return;
        this._lineWidth = n;
        bridge.__CK_C_SET_LW(this._id, n);
      }

      get globalAlpha() { return this._globalAlpha; }
      set globalAlpha(v) {
        if (this._recordingDrawList && typeof v !== 'number') rejectRecordedValue('globalAlpha', 'a number');
        const n = (typeof v === 'number' ? v : toNumber(v));
        if (!this._id) return;
        if (!(n >= 0 && n <= 1)) return;
        if (this._recordingDrawList && !this._canRecord()) return;
        if (!this._recordingDrawList && host.__CK_SHIM_FAST === true && n === this._globalAlpha) {
          shimStateSkips++;
          return;
        }
        this._globalAlpha = n;
        if (drawBatching && !this._recordingDrawList) {
          if (pqLen + 3 > PQ_CAP) pqFlush();
          const q = pqLen;
          pqLen = q + 3;
          PQ[q] = 16; PQ[q + 1] = this._id; PQ[q + 2] = n;
          return;
        }
        bridge.__CK_C_SET_ALPHA(this._id, n);
      }

      get globalCompositeOperation() { return this._globalCompositeOperation; }
      set globalCompositeOperation(v) {
        if (this._recordingDrawList && typeof v !== 'string') rejectRecordedValue('globalCompositeOperation', 'a string');
        v = (typeof v === 'string' ? v : toText(v));
        if (!this._id) return;
        if (!this._recordingDrawList && host.__CK_SHIM_FAST === true && v === this._globalCompositeOperation) {
          shimStateSkips++;
          return;
        }
        const op = COMPOSITE_OPS[v];
        if (op === undefined) return;
        if (this._recordingDrawList && !this._canRecord()) return;
        this._globalCompositeOperation = this._snapshotString(v);
        if (stateBatching && !this._recordingDrawList) PQ[pqReserve(PATH_OPS.composite, this._id) + 2] = op;
        else bridge.__CK_C_SET_COMP(this._id, op);
      }

      get imageSmoothingEnabled() { return this._imageSmoothingEnabled; }
      set imageSmoothingEnabled(v) {
        if (this._recordingDrawList && typeof v !== 'boolean') rejectRecordedValue('imageSmoothingEnabled', 'a boolean');
        if (this._recordingDrawList && !this._canRecord()) return;
        const b = !!v;
        if (!this._recordingDrawList && host.__CK_SHIM_FAST === true && b === this._imageSmoothingEnabled) {
          shimStateSkips++;
          return;
        }
        this._imageSmoothingEnabled = b;
        if (stateBatching && !this._recordingDrawList) PQ[pqReserve(PATH_OPS.smooth, this._id) + 2] = b ? 1 : 0;
        else bridge.__CK_C_SET_SMOOTH(this._id, b);
      }

      get imageSmoothingQuality() { return this._imageSmoothingQuality; }
      set imageSmoothingQuality(v) {
        if (this._recordingDrawList && typeof v !== 'string') rejectRecordedValue('imageSmoothingQuality', 'a string');
        if (v === 'low' || v === 'medium' || v === 'high') this._imageSmoothingQuality = this._snapshotString(v); }

      get font() { return this._font; }
      set font(v) {
        if (this._recordingDrawList && typeof v !== 'string') rejectRecordedValue('font', 'a string');
        let font = (typeof v === 'string' ? v : toText(v));
        if (!this._id) return;
        const f = parseFont(font);
        if (!f) return;
        if (this._recordingDrawList) {
          if (!this._canRecord()) return;
          if (!this._reservePayload(f.family.length * 2)) return;
          // Bound uncharged shorthand in snapshots even for arbitrarily padded inputs.
          if (font.length > f.family.length + 64) {
            font = (f.italic ? 'italic ' : '') + (f.tabular ? 'tabular-nums ' : '') +
              f.weight + ' ' + f.size + 'px ' + f.family;
          }
          font = copyDrawListString(font);
        }
        this._font = font;
        if (bridge.__CK_C_SET_FONT) bridge.__CK_C_SET_FONT(this._id, f.family, f.size, f.weight, f.italic);
        if (bridge.__CK_C_SET_TABULAR_NUMS) {
          bridge.__CK_C_SET_TABULAR_NUMS(this._id, f.tabular || this._fontVariantNumeric === 'tabular-nums', true);
        }
      }

      get fontVariantNumeric() { return this._fontVariantNumeric; }
      set fontVariantNumeric(v) {
        if (this._recordingDrawList && typeof v !== 'string') rejectRecordedValue('fontVariantNumeric', 'a string');
        const s = (v ? (typeof v === 'string' ? v : toText(v)) : '').trim().toLowerCase();
        if (!this._id) return;
        if (s !== 'normal' && s !== 'tabular-nums') return;
        if (this._recordingDrawList && !this._canRecord()) return;
        this._fontVariantNumeric = this._snapshotString(s);
        if (bridge.__CK_C_SET_TABULAR_NUMS) {
          const f = parseFont(this._font);
          bridge.__CK_C_SET_TABULAR_NUMS(this._id, !!(f && f.tabular) || s === 'tabular-nums');
        }
      }

      get textAlign() { return this._textAlign; }
      set textAlign(v) {
        if (this._recordingDrawList && typeof v !== 'string') rejectRecordedValue('textAlign', 'a string');
        if (!this._id) return;
        const m = TEXT_ALIGNS[v];
        if (m === undefined || !Object.prototype.hasOwnProperty.call(TEXT_ALIGNS, v)) return;
        if (this._recordingDrawList) {
          // A conversion above began a recording: the value must already have been a string.
          if (typeof v !== 'string') rejectRecordedValue('textAlign', 'a string');
          if (!this._canRecord()) return;
          v = this._snapshotString(v);
        }
        this._textAlign = v;
        if (bridge.__CK_C_SET_TEXT_ALIGN) bridge.__CK_C_SET_TEXT_ALIGN(this._id, m);
      }

      get textBaseline() { return this._textBaseline; }
      set textBaseline(v) {
        if (this._recordingDrawList && typeof v !== 'string') rejectRecordedValue('textBaseline', 'a string');
        if (!this._id) return;
        const m = TEXT_BASELINES[v];
        if (m === undefined || !Object.prototype.hasOwnProperty.call(TEXT_BASELINES, v)) return;
        if (this._recordingDrawList) {
          // A conversion above began a recording: the value must already have been a string.
          if (typeof v !== 'string') rejectRecordedValue('textBaseline', 'a string');
          if (!this._canRecord()) return;
          v = this._snapshotString(v);
        }
        this._textBaseline = v;
        if (bridge.__CK_C_SET_TEXT_BASELINE) bridge.__CK_C_SET_TEXT_BASELINE(this._id, m);
      }

      get lineCap() { return this._lineCap; }
      set lineCap(v) {
        if (this._recordingDrawList && typeof v !== 'string') rejectRecordedValue('lineCap', 'a string');
        if (!this._id) return;
        const m = LINE_CAPS[v];
        if (m === undefined || !Object.prototype.hasOwnProperty.call(LINE_CAPS, v)) return;
        if (this._recordingDrawList) {
          // A conversion above began a recording: the value must already have been a string.
          if (typeof v !== 'string') rejectRecordedValue('lineCap', 'a string');
          if (!this._canRecord()) return;
          v = this._snapshotString(v);
        }
        this._lineCap = v;
        if (bridge.__CK_C_SET_LINE_CAP) bridge.__CK_C_SET_LINE_CAP(this._id, m);
      }

      get lineJoin() { return this._lineJoin; }
      set lineJoin(v) {
        if (this._recordingDrawList && typeof v !== 'string') rejectRecordedValue('lineJoin', 'a string');
        if (!this._id) return;
        const m = LINE_JOINS[v];
        if (m === undefined || !Object.prototype.hasOwnProperty.call(LINE_JOINS, v)) return;
        if (this._recordingDrawList) {
          // A conversion above began a recording: the value must already have been a string.
          if (typeof v !== 'string') rejectRecordedValue('lineJoin', 'a string');
          if (!this._canRecord()) return;
          v = this._snapshotString(v);
        }
        this._lineJoin = v;
        if (bridge.__CK_C_SET_LINE_JOIN) bridge.__CK_C_SET_LINE_JOIN(this._id, m);
      }

      get miterLimit() { return this._miterLimit; }
      set miterLimit(v) {
        if (this._recordingDrawList && typeof v !== 'number') rejectRecordedValue('miterLimit', 'a number');
        const n = (typeof v === 'number' ? v : toNumber(v));
        if (!this._id) return;
        if (!(n > 0) || n === Infinity) return;
        if (this._recordingDrawList && !this._canRecord()) return;
        this._miterLimit = n;
        bridge.__CK_C_SET_MITER(this._id, n);
      }

      _canRecord(cmds = 1, words = 0) {
        return typeof bridge.__CK_C_DRAW_LIST_CAN_RECORD !== 'function' || !!bridge.__CK_C_DRAW_LIST_CAN_RECORD(this._id, cmds, words);
      }

      _snapshotString(str) {
        return this._recordingDrawList ? copyDrawListString(str) : str;
      }

      _payloadString(str) {
        return this._reservePayload(str.length * 2) ? copyDrawListString(str) : null;
      }

      // Charge before crossing the bridge, including strings retained in JS save snapshots.
      _reservePayload(bytes) {
        if (bytes <= this._payloadLeft) {
          this._payloadLeft -= bytes;
          return true;
        }
        if (this._payloadLeft >= 0) bridge.__CK_C_DRAW_LIST_OVERFLOW(this._id);
        this._payloadLeft = -1;
        return false;
      }

      // A list replays with the dash pattern of the context that plays it, so dashes cannot be recorded.
      setLineDash(segments) {
        if (this._recordingDrawList) throw new TypeError(SET_LINE_DASH_RECORDING);
        if (segments == null || typeof segments[Symbol.iterator] !== 'function') {
          throw new TypeError('setLineDash: argument must be an iterable of numbers');
        }
        const values = [];
        for (const value of segments) values.push(Number(value));
        if (this._recordingDrawList) throw new TypeError(SET_LINE_DASH_RECORDING);
        const list = [];
        let valid = true;
        for (let i = 0; i < values.length; i++) {
          const n = values[i];
          if (!(n >= 0) || !Number.isFinite(n)) valid = false;
          if (valid) list.push(n);
        }
        if (!valid || !this._id) return;
        const even = list.length % 2 ? list.concat(list) : list;
        if (even.length > 65536) return;
        this._lineDash = even;
        bridge.__CK_C_SET_DASH(this._id, this._lineDash);
      }
      getLineDash() { return this._lineDash.slice(); }

      get lineDashOffset() { return this._lineDashOffset; }
      set lineDashOffset(v) {
        if (this._recordingDrawList && typeof v !== 'number') rejectRecordedValue('lineDashOffset', 'a number');
        const n = (typeof v === 'number' ? v : toNumber(v));
        if (!this._id) return;
        if (!Number.isFinite(n)) return;
        if (this._recordingDrawList && !this._canRecord()) return;
        this._lineDashOffset = n;
        bridge.__CK_C_SET_DASH_OFFSET(this._id, n);
      }

      _syncShadow() {
        const c = parseColor(this._shadowColor) || [0, 0, 0, 0];
        bridge.__CK_C_SET_SHADOW(this._id, this._shadowBlur, this._shadowOffsetX, this._shadowOffsetY, c[0], c[1], c[2], c[3]);
      }

      get shadowBlur() { return this._shadowBlur; }
      set shadowBlur(v) {
        if (this._recordingDrawList && typeof v !== 'number') rejectRecordedValue('shadowBlur', 'a number');
        const n = (typeof v === 'number' ? v : toNumber(v));
        if (!this._id) return;
        if (this._recordingDrawList) { warnDrawListUnsupported('shadows'); return; }
        if (!(n >= 0) || n === Infinity) return;
        this._shadowBlur = n;
        this._syncShadow();
      }

      get shadowColor() { return serializeColor(parseColor(this._shadowColor) || [0, 0, 0, 0]); }
      set shadowColor(v) {
        if (this._recordingDrawList) {
          if (typeof v !== 'string') rejectRecordedValue('shadowColor', 'a string');
          warnDrawListUnsupported('shadows');
          return;
        }
        if (typeof v !== 'string' || !parseColor(v)) return;
        this._shadowColor = v;
        this._syncShadow();
      }

      get shadowOffsetX() { return this._shadowOffsetX; }
      set shadowOffsetX(v) {
        if (this._recordingDrawList && typeof v !== 'number') rejectRecordedValue('shadowOffsetX', 'a number');
        const n = (typeof v === 'number' ? v : toNumber(v));
        if (!this._id) return;
        if (this._recordingDrawList) { warnDrawListUnsupported('shadows'); return; }
        if (!Number.isFinite(n)) return;
        this._shadowOffsetX = n;
        this._syncShadow();
      }

      get shadowOffsetY() { return this._shadowOffsetY; }
      set shadowOffsetY(v) {
        if (this._recordingDrawList && typeof v !== 'number') rejectRecordedValue('shadowOffsetY', 'a number');
        const n = (typeof v === 'number' ? v : toNumber(v));
        if (!this._id) return;
        if (this._recordingDrawList) { warnDrawListUnsupported('shadows'); return; }
        if (!Number.isFinite(n)) return;
        this._shadowOffsetY = n;
        this._syncShadow();
      }

      // Reads back exactly as assigned; unparseable or unsupported filter lists are ignored.
      get filter() { return this._filter; }
      set filter(v) {
        if (this._recordingDrawList && typeof v !== 'string') rejectRecordedValue('filter', 'a string');
        const s = (typeof v === 'string' ? v : toText(v));
        if (!this._id) return;
        if (this._recordingDrawList) {
          if (s.trim().toLowerCase() !== 'none') warnDrawListUnsupported('filter');
          return;
        }
        if (s === this._filter) return;
        const encoded = parseFilter(s);
        if (!encoded) return;
        this._filter = s;
        if (bridge.__CK_C_SET_FILTER) bridge.__CK_C_SET_FILTER(this._id, encoded);
      }

      // Stored for API compatibility; not rendered.
      get direction() { return this._direction; }
      set direction(v) {
        if (this._recordingDrawList && typeof v !== 'string') rejectRecordedValue('direction', 'a string');
        if (v === 'ltr' || v === 'rtl' || v === 'inherit') this._direction = this._snapshotString(v); }
      // Accepts a CSS length (bare 0 or `<n>px`); invalid values leave the current spacing unchanged.
      get letterSpacing() { return this._letterSpacing; }
      set letterSpacing(v) {
        if (this._recordingDrawList && typeof v !== 'string') rejectRecordedValue('letterSpacing', 'a string');
        const px = parseLetterSpacing((typeof v === 'string' ? v : toText(v)));
        if (!this._id) return;
        if (!Number.isFinite(px)) return;
        if (this._recordingDrawList && !this._canRecord()) return;
        this._letterSpacing = px === 0 ? '0px' : px + 'px';
        if (bridge.__CK_C_SET_LETTER_SPACING) bridge.__CK_C_SET_LETTER_SPACING(this._id, px);
      }

      _writeStateTo(snap) {
        snap._fillSolid = this._fillSolid;
        snap._strokeSolid = this._strokeSolid;
        snap._fillStyle = this._fillStyle;
        snap._fillVer = this._fillVer;
        snap._strokeStyle = this._strokeStyle;
        snap._strokeVer = this._strokeVer;
        snap._lineWidth = this._lineWidth;
        snap._globalAlpha = this._globalAlpha;
        snap._globalCompositeOperation = this._globalCompositeOperation;
        snap._imageSmoothingEnabled = this._imageSmoothingEnabled;
        snap._imageSmoothingQuality = this._imageSmoothingQuality;
        snap._font = this._font;
        snap._textAlign = this._textAlign;
        snap._textBaseline = this._textBaseline;
        snap._lineCap = this._lineCap;
        snap._lineJoin = this._lineJoin;
        snap._miterLimit = this._miterLimit;
        snap._lineDash = this._lineDash;
        snap._lineDashOffset = this._lineDashOffset;
        snap._shadowBlur = this._shadowBlur;
        snap._shadowColor = this._shadowColor;
        snap._shadowOffsetX = this._shadowOffsetX;
        snap._shadowOffsetY = this._shadowOffsetY;
        snap._direction = this._direction;
        snap._filter = this._filter;
        snap._letterSpacing = this._letterSpacing;
        snap._fontVariantNumeric = this._fontVariantNumeric;
      }

      _readStateFrom(snap) {
        this._fillSolid = snap._fillSolid;
        this._strokeSolid = snap._strokeSolid;
        this._fillStyle = snap._fillStyle;
        this._fillVer = snap._fillVer;
        this._strokeStyle = snap._strokeStyle;
        this._strokeVer = snap._strokeVer;
        this._lineWidth = snap._lineWidth;
        this._globalAlpha = snap._globalAlpha;
        this._globalCompositeOperation = snap._globalCompositeOperation;
        this._imageSmoothingEnabled = snap._imageSmoothingEnabled;
        this._imageSmoothingQuality = snap._imageSmoothingQuality;
        this._font = snap._font;
        this._textAlign = snap._textAlign;
        this._textBaseline = snap._textBaseline;
        this._lineCap = snap._lineCap;
        this._lineJoin = snap._lineJoin;
        this._miterLimit = snap._miterLimit;
        this._lineDash = snap._lineDash;
        this._lineDashOffset = snap._lineDashOffset;
        this._shadowBlur = snap._shadowBlur;
        this._shadowColor = snap._shadowColor;
        this._shadowOffsetX = snap._shadowOffsetX;
        this._shadowOffsetY = snap._shadowOffsetY;
        this._direction = snap._direction;
        this._filter = snap._filter;
        this._letterSpacing = snap._letterSpacing;
        this._fontVariantNumeric = snap._fontVariantNumeric;
      }

      // Snapshots every JS-side state property (unrolled for monomorphic access); the native side keeps a
      // parallel GState stack.
      save() {
        // Only retain snapshots for saves accepted by the bounded native recorder.
        if (this._recordingDrawList) {
          if (this._depth >= MAX_DRAW_LIST_COMMANDS) return;
          if (!bridge.__CK_C_DRAW_LIST_SAVE(this._id)) return;
        }
        let snap = this._stack[this._depth];
        if (!snap) {
          snap = {};
          this._stack[this._depth] = snap;
        }
        this._writeStateTo(snap);
        this._depth++;
        if (!this._recordingDrawList) {
          if (stateBatching) pqReserve(PATH_OPS.save, this._id);
          else bridge.__CK_C_SAVE(this._id);
        }
      }
      restore() {
        if (this._recordingDrawList && !this._canRecord(1, 0)) return;
        if (this._depth === 0) {
          // Still forward during draw-list recording so the list can balance or safely ignore it at replay.
          if (this._recordingDrawList) bridge.__CK_C_RESTORE(this._id);
          return;
        }
        this._depth--;
        const snap = this._stack[this._depth];
        this._readStateFrom(snap);
        snap._fillStyle = snap._strokeStyle = null;
        if (stateBatching && !this._recordingDrawList) pqReserve(PATH_OPS.restore, this._id);
        else bridge.__CK_C_RESTORE(this._id);
      }
      // __CK_C_RESTORE restores font + letter-spacing on the native side alongside the rest of the GState.
      reset() {
        if (this._recordingDrawList) {
          warnDrawListUnsupported('reset()');
          return;
        }
        this._depth = 0;
        this._stack.length = 0;
        this._initState();
        if (bridge.__CK_C_RESET) bridge.__CK_C_RESET(this._id);
      }

      _restoreAfterDrawList() {
        this._recordingDrawList = false;
        if (this._preRecordSnap) {
          this._readStateFrom(this._preRecordSnap);
          this._preRecordSnap = null;
        }
        if (this._preRecordStack) {
          this._stack = this._preRecordStack;
          this._depth = this._preRecordDepth;
          this._preRecordStack = null;
          this._preRecordDepth = 0;
        }
      }

      beginDrawList() {
        if (this._recordingDrawList) {
          throw new Error('beginDrawList: already recording on this context');
        }
        if (this._pathDepth !== 0) throw new TypeError(BEGIN_IN_PATH);
        if (typeof bridge.__CK_C_DRAW_LIST_BEGIN !== 'function') return;
        if (!this._id && this.canvas && !this.canvas._isMain && typeof bridge.__CK_C_CREATE === 'function') {
          const freshId = bridge.__CK_C_CREATE(0);
          canvasIds.set(this.canvas, freshId);
          this._id = freshId;
        }
        const snap = {};
        this._writeStateTo(snap);
        this._preRecordSnap = snap;
        this._preRecordStack = this._stack;
        this._preRecordDepth = this._depth;
        this._stack = [];
        this._depth = 0;
        if (typeof this._fillStyle !== 'string') { this._fillStyle = '#000000'; this._fillVer = -1; }
        if (typeof this._strokeStyle !== 'string') { this._strokeStyle = '#000000'; this._strokeVer = -1; }
        this._shadowBlur = 0;
        this._shadowColor = 'rgba(0, 0, 0, 0)';
        this._shadowOffsetX = 0;
        this._shadowOffsetY = 0;
        this._filter = 'none';
        if (!bridge.__CK_C_DRAW_LIST_BEGIN(this._id, this)) {
          this._restoreAfterDrawList();
          throw new Error('beginDrawList: this canvas cannot record (it is already recording, or ' +
            MAX_ACTIVE_RECORDINGS + ' recordings are open)');
        }
        this._payloadLeft = MAX_DRAW_LIST_PAYLOAD;
        this._recordingDrawList = true;
      }

      endDrawList() {
        if (!this._recordingDrawList) return null;
        let meta = null;
        try {
          if (typeof bridge.__CK_C_DRAW_LIST_END === 'function') {
            meta = bridge.__CK_C_DRAW_LIST_END(this._id);
          }
        } finally {
          this._restoreAfterDrawList();
        }
        if (!meta || !(meta[0] > 0) || !(meta[1] > 0)) return null;
        return new CouchDrawListShim(LIST_TOKEN, meta[0], meta[1]);
      }

      drawList(list, dx, dy) {
        const state = listState(list, 'drawList');
        if (this._recordingDrawList) {
          warnDrawListUnsupported('nested drawList()');
          return;
        }
        const ox = dx === undefined ? 0 : (typeof dx === 'number' ? dx : toNumber(dx));
        const oy = dy === undefined ? 0 : (typeof dy === 'number' ? dy : toNumber(dy));
        if (this._recordingDrawList) {
          warnDrawListUnsupported('nested drawList()');
          return;
        }
        if (!this._id || state.disposed || typeof bridge.__CK_C_DRAW_LIST_PLAY !== 'function') return;
        if (!Number.isFinite(ox) || !Number.isFinite(oy)) return;
        bridge.__CK_C_DRAW_LIST_PLAY(this._id, state.id, ox, oy);
      }
      getContextAttributes() {
        return { alpha: true, colorSpace: 'srgb', desynchronized: false, willReadFrequently: false };
      }

      translate(x, y) {
        if (this._recordingDrawList) checkRecorded('translate', 'nn', x, y);
        x = (typeof x === 'number' ? x : toNumber(x)); y = (typeof y === 'number' ? y : toNumber(y));
        if (!this._id) return;
        if (stateBatching && !this._recordingDrawList) {
          const q = pqReserve(PATH_OPS.translate, this._id);
          PQ[q + 2] = x || 0; PQ[q + 3] = y || 0;
        } else bridge.__CK_C_TRANSLATE(this._id, x || 0, y || 0);
      }
      scale(x, y) {
        if (this._recordingDrawList) checkRecorded('scale', 'nn', x, y);
        x = (typeof x === 'number' ? x : toNumber(x)); y = (typeof y === 'number' ? y : toNumber(y));
        if (!this._id) return;
        if (stateBatching && !this._recordingDrawList) {
          const q = pqReserve(PATH_OPS.scale, this._id);
          PQ[q + 2] = x; PQ[q + 3] = y;
        } else bridge.__CK_C_SCALE(this._id, x, y);
      }
      rotate(a) {
        if (this._recordingDrawList) checkRecorded('rotate', 'n', a);
        a = (typeof a === 'number' ? a : toNumber(a));
        if (!this._id) return;
        if (stateBatching && !this._recordingDrawList) PQ[pqReserve(PATH_OPS.rotate, this._id) + 2] = a || 0;
        else bridge.__CK_C_ROTATE(this._id, a || 0);
      }
      transform(a, b, c, d, e, f) {
        if (this._recordingDrawList) checkRecorded('transform', 'nnnnnn', a, b, c, d, e, f);
        a = (typeof a === 'number' ? a : toNumber(a)); b = (typeof b === 'number' ? b : toNumber(b)); c = (typeof c === 'number' ? c : toNumber(c)); d = (typeof d === 'number' ? d : toNumber(d)); e = (typeof e === 'number' ? e : toNumber(e)); f = (typeof f === 'number' ? f : toNumber(f));
        if (!finite(a, b, c, d, e, f)) return;
        if (!this._id) return;
        if (stateBatching && !this._recordingDrawList) queueMatrix(PATH_OPS.transform, this._id, a, b, c, d, e, f);
        else bridge.__CK_C_TRANSFORM(this._id, a, b, c, d, e, f);
      }
      setTransform(a, b, c, d, e, f) {
        if (this._recordingDrawList && a != null) checkRecorded('setTransform', 'nnnnnn', a, b, c, d, e, f);
        let m;
        if (arguments.length === 0 || a === undefined || a === null) m = [1, 0, 0, 1, 0, 0];
        else if (typeof a === 'object') m = matrixArgs(a);
        else m = [(typeof a === 'number' ? a : toNumber(a)), (typeof b === 'number' ? b : toNumber(b)), (typeof c === 'number' ? c : toNumber(c)), (typeof d === 'number' ? d : toNumber(d)), (typeof e === 'number' ? e : toNumber(e)), (typeof f === 'number' ? f : toNumber(f))];
        if (!finite(...m)) return;
        if (!this._id) return;
        if (stateBatching && !this._recordingDrawList) queueMatrix(PATH_OPS.setTransform, this._id, m[0], m[1], m[2], m[3], m[4], m[5]);
        else bridge.__CK_C_SET_TRANSFORM(this._id, m[0], m[1], m[2], m[3], m[4], m[5]);
      }
      resetTransform() {
        if (!this._id) return;
        if (stateBatching && !this._recordingDrawList) queueMatrix(PATH_OPS.setTransform, this._id, 1, 0, 0, 1, 0, 0);
        else bridge.__CK_C_SET_TRANSFORM(this._id, 1, 0, 0, 1, 0, 0);
      }
      getTransform() { return new DOMMatrixShim(bridge.__CK_C_GET_TRANSFORM(this._id)); }

      createRadialGradient(x0, y0, r0, x1, y1, r1) {
        if (this._recordingDrawList) checkRecorded('createRadialGradient', 'nnnnnn', x0, y0, r0, x1, y1, r1);
        const p = [(typeof x0 === 'number' ? x0 : toNumber(x0)), (typeof y0 === 'number' ? y0 : toNumber(y0)), (typeof r0 === 'number' ? r0 : toNumber(r0)), (typeof x1 === 'number' ? x1 : toNumber(x1)), (typeof y1 === 'number' ? y1 : toNumber(y1)), (typeof r1 === 'number' ? r1 : toNumber(r1))];
        if (!finite(...p)) throw new TypeError('createRadialGradient: non-finite argument');
        if (p[2] < 0 || p[5] < 0) throw domError('IndexSizeError', 'createRadialGradient: negative radius');
        return new CanvasGradientShim('radial', p);
      }
      createLinearGradient(x0, y0, x1, y1) {
        if (this._recordingDrawList) checkRecorded('createLinearGradient', 'nnnn', x0, y0, x1, y1);
        const p = [(typeof x0 === 'number' ? x0 : toNumber(x0)), (typeof y0 === 'number' ? y0 : toNumber(y0)), (typeof x1 === 'number' ? x1 : toNumber(x1)), (typeof y1 === 'number' ? y1 : toNumber(y1))];
        if (!finite(...p)) throw new TypeError('createLinearGradient: non-finite argument');
        return new CanvasGradientShim('linear', p);
      }
      createPattern(image, repetition) {
        const recording = this._recordingDrawList;
        if (recording) checkRecorded('createPattern', '.S', image, repetition);
        const key = repetition === null || repetition === undefined ? '' : (typeof repetition === 'string' ? repetition : toText(repetition));
        if (!Object.prototype.hasOwnProperty.call(PATTERN_REPETITION, key)) {
          throw domError('SyntaxError', 'createPattern: invalid repetition ' + key);
        }
        const rep = PATTERN_REPETITION[key];
        const token = sources.get(image);
        if (!token || !bridge.__CK_C_CREATE_PATTERN) return null;
        if (!recording) {
          const src = token.canvas || image;
          if (!(src.width > 0 && src.height > 0)) return null;
        }
        const id = token.id;
        if (!id || !this._id || sources.get(image) !== token) return null;
        const pid = bridge.__CK_C_CREATE_PATTERN(id, rep, this._id);
        return pid ? new CanvasPatternShim(pid) : null;
      }

      clearRect(x, y, w, h) {
        if (this._recordingDrawList) checkRecorded('clearRect', 'nnnn', x, y, w, h);
        x = (typeof x === 'number' ? x : toNumber(x)); y = (typeof y === 'number' ? y : toNumber(y)); w = (typeof w === 'number' ? w : toNumber(w)); h = (typeof h === 'number' ? h : toNumber(h));
        if (this._id) bridge.__CK_C_CLEAR_RECT(this._id, x || 0, y || 0, w || 0, h || 0);
      }
      fillRect(x, y, w, h) {
        if (drawBatching && !this._recordingDrawList && typeof this._fillStyle === 'string' &&
            typeof x === 'number' && typeof y === 'number' && typeof w === 'number' && typeof h === 'number') {
          const id = this._id;
          if (!id) return;
          if (pqLen + 6 > PQ_CAP) pqFlush();
          const q = pqLen;
          pqLen = q + 6;
          PQ[q] = 13; PQ[q + 1] = id;
          PQ[q + 2] = x || 0; PQ[q + 3] = y || 0; PQ[q + 4] = w || 0; PQ[q + 5] = h || 0;
          return;
        }
        if (this._recordingDrawList) {
          checkRecorded('fillRect', 'nnnn', x, y, w, h);
          if (!this._id) return;
          if (typeof this._fillStyle !== 'string') this._prepFill();
          if (pqLen !== 0) pqFlush();
          fillRectNative(this._id, x || 0, y || 0, w || 0, h || 0);
          return;
        }
        if (this._id && typeof this._fillStyle !== 'string') this._prepFill();
        const nx = (typeof x === 'number' ? x : toNumber(x)) || 0, ny = (typeof y === 'number' ? y : toNumber(y)) || 0, nw = (typeof w === 'number' ? w : toNumber(w)) || 0, nh = (typeof h === 'number' ? h : toNumber(h)) || 0;
        if (!this._id) return;
        if (drawBatching) {
          const q = pqReserve(PATH_OPS.fillRect, this._id);
          PQ[q + 2] = nx; PQ[q + 3] = ny; PQ[q + 4] = nw; PQ[q + 5] = nh;
          return;
        }
        if (pqLen !== 0) pqFlush();
        fillRectNative(this._id, nx, ny, nw, nh);
      }
      strokeRect(x, y, w, h) {
        if (this._recordingDrawList) {
          checkRecorded('strokeRect', 'nnnn', x, y, w, h);
          if (!this._id) return;
          if (typeof this._strokeStyle !== 'string') this._prepStroke();
          if (pqLen !== 0) pqFlush();
          strokeRectNative(this._id, x || 0, y || 0, w || 0, h || 0);
          return;
        }
        if (this._id && typeof this._strokeStyle !== 'string') this._prepStroke();
        const nx = (typeof x === 'number' ? x : toNumber(x)) || 0, ny = (typeof y === 'number' ? y : toNumber(y)) || 0, nw = (typeof w === 'number' ? w : toNumber(w)) || 0, nh = (typeof h === 'number' ? h : toNumber(h)) || 0;
        if (!this._id) return;
        if (pqLen !== 0) pqFlush();
        strokeRectNative(this._id, nx, ny, nw, nh);
      }

      beginPath() {
        if (!this._id) return;
        pqReserve(PATH_OPS.begin, this._id);
      }
      moveTo(x, y) {
        if (this._recordingDrawList) checkRecorded('moveTo', 'nn', x, y);
        const nx = (typeof x === 'number' ? x : toNumber(x)), ny = (typeof y === 'number' ? y : toNumber(y));
        if (!this._id) return;
        if (pqLen > PQ_CAP - 4) pqFlush();
        const q = pqLen;
        pqLen = q + 4;
        PQ[q] = PATH_OPS.moveTo; PQ[q + 1] = this._id;
        PQ[q + 2] = nx; PQ[q + 3] = ny;
      }
      lineTo(x, y) {
        if (this._recordingDrawList) checkRecorded('lineTo', 'nn', x, y);
        const nx = (typeof x === 'number' ? x : toNumber(x)), ny = (typeof y === 'number' ? y : toNumber(y));
        if (!this._id) return;
        if (pqLen > PQ_CAP - 4) pqFlush();
        const q = pqLen;
        pqLen = q + 4;
        PQ[q] = PATH_OPS.lineTo; PQ[q + 1] = this._id;
        PQ[q + 2] = nx; PQ[q + 3] = ny;
      }
      closePath() {
        if (!this._id) return;
        pqReserve(PATH_OPS.close, this._id);
      }
      quadraticCurveTo(cpx, cpy, x, y) {
        if (this._recordingDrawList) checkRecorded('quadraticCurveTo', 'nnnn', cpx, cpy, x, y);
        const ncpx = (typeof cpx === 'number' ? cpx : toNumber(cpx)), ncpy = (typeof cpy === 'number' ? cpy : toNumber(cpy)), nx = (typeof x === 'number' ? x : toNumber(x)), ny = (typeof y === 'number' ? y : toNumber(y));
        if (!this._id) return;
        const q = pqReserve(PATH_OPS.quadTo, this._id);
        PQ[q + 2] = ncpx; PQ[q + 3] = ncpy; PQ[q + 4] = nx; PQ[q + 5] = ny;
      }
      bezierCurveTo(cp1x, cp1y, cp2x, cp2y, x, y) {
        if (this._recordingDrawList) checkRecorded('bezierCurveTo', 'nnnnnn', cp1x, cp1y, cp2x, cp2y, x, y);
        const n1x = (typeof cp1x === 'number' ? cp1x : toNumber(cp1x)), n1y = (typeof cp1y === 'number' ? cp1y : toNumber(cp1y)), n2x = (typeof cp2x === 'number' ? cp2x : toNumber(cp2x)), n2y = (typeof cp2y === 'number' ? cp2y : toNumber(cp2y)), nx = (typeof x === 'number' ? x : toNumber(x)), ny = (typeof y === 'number' ? y : toNumber(y));
        if (!this._id) return;
        const q = pqReserve(PATH_OPS.bezierTo, this._id);
        PQ[q + 2] = n1x; PQ[q + 3] = n1y;
        PQ[q + 4] = n2x; PQ[q + 5] = n2y; PQ[q + 6] = nx; PQ[q + 7] = ny;
      }
      arcTo(x1, y1, x2, y2, r) {
        if (this._recordingDrawList) checkRecorded('arcTo', 'nnnnn', x1, y1, x2, y2, r);
        if ((typeof r === 'number' ? r : toNumber(r)) < 0) throw domError('IndexSizeError', 'arcTo: negative radius');
        const nx1 = (typeof x1 === 'number' ? x1 : toNumber(x1)), ny1 = (typeof y1 === 'number' ? y1 : toNumber(y1)), nx2 = (typeof x2 === 'number' ? x2 : toNumber(x2)), ny2 = (typeof y2 === 'number' ? y2 : toNumber(y2)), nr = (typeof r === 'number' ? r : toNumber(r));
        if (!this._id) return;
        const q = pqReserve(PATH_OPS.arcTo, this._id);
        PQ[q + 2] = nx1; PQ[q + 3] = ny1;
        PQ[q + 4] = nx2; PQ[q + 5] = ny2; PQ[q + 6] = nr;
      }
      rect(x, y, w, h) {
        if (this._recordingDrawList) checkRecorded('rect', 'nnnn', x, y, w, h);
        const nx = (typeof x === 'number' ? x : toNumber(x)), ny = (typeof y === 'number' ? y : toNumber(y)), nw = (typeof w === 'number' ? w : toNumber(w)), nh = (typeof h === 'number' ? h : toNumber(h));
        if (!this._id) return;
        const q = pqReserve(PATH_OPS.rect, this._id);
        PQ[q + 2] = nx; PQ[q + 3] = ny; PQ[q + 4] = nw; PQ[q + 5] = nh;
      }
      roundRect(x, y, w, h, radii) {
        let list;
        if (this._recordingDrawList) {
          checkRecorded('roundRect', 'nnnn', x, y, w, h);
          if (radii !== undefined && typeof radii !== 'number') throw new TypeError(ROUND_RECT_RADII);
          list = [radii === undefined ? 0 : radii];
        } else {
          list = typeof radii === 'number' ? [radii] : radii === undefined ? [0] : roundRectRadii(radii);
        }
        if (!finite((typeof x === 'number' ? x : toNumber(x)), (typeof y === 'number' ? y : toNumber(y)),
          (typeof w === 'number' ? w : toNumber(w)), (typeof h === 'number' ? h : toNumber(h)), ...list)) return;
        if (list.some((r) => r < 0)) throw new RangeError('roundRect: negative radius');
        const nx = (typeof x === 'number' ? x : toNumber(x)), ny = (typeof y === 'number' ? y : toNumber(y)), nw = (typeof w === 'number' ? w : toNumber(w)), nh = (typeof h === 'number' ? h : toNumber(h));
        if (!this._id) return;
        if (list.length === 1) {
          const q = pqReserve(PATH_OPS.roundRect, this._id);
          PQ[q + 2] = nx; PQ[q + 3] = ny;
          PQ[q + 4] = nw; PQ[q + 5] = nh; PQ[q + 6] = list[0];
          return;
        }
        const [a, b, c, d] = list;
        // Expansion: [tl/br, tr/bl], [tl, tr/bl, br], [tl, tr, br, bl].
        const corners = list.length === 2 ? [a, b, a, b] : list.length === 3 ? [a, b, c, b] : [a, b, c, d];
        const q = pqReserve(PATH_OPS.roundRect4, this._id);
        PQ[q + 2] = nx; PQ[q + 3] = ny; PQ[q + 4] = nw; PQ[q + 5] = nh;
        PQ[q + 6] = corners[0]; PQ[q + 7] = corners[1]; PQ[q + 8] = corners[2]; PQ[q + 9] = corners[3];
      }
      arc(cx, cy, r, sa, ea, ccw) {
        if (this._recordingDrawList) checkRecorded('arc', 'nnnnnB', cx, cy, r, sa, ea, ccw);
        if ((typeof r === 'number' ? r : toNumber(r)) < 0) throw domError('IndexSizeError', 'arc: negative radius');
        const ncx = (typeof cx === 'number' ? cx : toNumber(cx)) || 0, ncy = (typeof cy === 'number' ? cy : toNumber(cy)) || 0, nr = (typeof r === 'number' ? r : toNumber(r)), nsa = (typeof sa === 'number' ? sa : toNumber(sa)) || 0, nea = (typeof ea === 'number' ? ea : toNumber(ea)) || 0;
        if (!this._id) return;
        const q = pqReserve(PATH_OPS.arc, this._id);
        PQ[q + 2] = ncx; PQ[q + 3] = ncy; PQ[q + 4] = nr || 0;
        PQ[q + 5] = nsa; PQ[q + 6] = nea; PQ[q + 7] = ccw ? 1 : 0;
      }
      ellipse(cx, cy, rx, ry, rot, sa, ea, ccw) {
        if (this._recordingDrawList) checkRecorded('ellipse', 'nnnnnnNB', cx, cy, rx, ry, rot, sa, ea, ccw);
        if ((typeof rx === 'number' ? rx : toNumber(rx)) < 0 || (typeof ry === 'number' ? ry : toNumber(ry)) < 0) {
          throw domError('IndexSizeError', 'ellipse: negative radius');
        }
        const ncx = (typeof cx === 'number' ? cx : toNumber(cx)), ncy = (typeof cy === 'number' ? cy : toNumber(cy)), nrx = (typeof rx === 'number' ? rx : toNumber(rx)), nry = (typeof ry === 'number' ? ry : toNumber(ry));
        const nrot = (typeof rot === 'number' ? rot : toNumber(rot)) || 0, nsa = (typeof sa === 'number' ? sa : toNumber(sa)) || 0, nea = ea === undefined ? Math.PI * 2 : (typeof ea === 'number' ? ea : toNumber(ea));
        if (!this._id) return;
        const q = pqReserve(PATH_OPS.ellipse, this._id);
        PQ[q + 2] = ncx; PQ[q + 3] = ncy; PQ[q + 4] = nrx; PQ[q + 5] = nry;
        PQ[q + 6] = nrot; PQ[q + 7] = nsa; PQ[q + 8] = nea; PQ[q + 9] = ccw ? 1 : 0;
      }

      // Runs `draw` against `ops` (a Path2D's commands) without disturbing the current path, or directly when
      // no path is given. A live path converts its arguments as it is replayed, as on main.
      _withPath(ops, draw) {
        if (!ops) { draw(); return; }
        bridge.__CK_C_PATH_STASH(this._id);
        this._pathDepth++;
        try {
          replayPath(this, ops);
          draw();
        } finally {
          this._pathDepth--;
          bridge.__CK_C_PATH_UNSTASH(this._id);
        }
      }

      // _withPath for fill and stroke, without allocating a closure per call.
      _paintPath(ops, paint, rule) {
        if (this._recordingDrawList) {
          const need = countRecordedPath(ops);
          if (!this._canRecord(need[0] + 3, need[1])) return;
        }
        bridge.__CK_C_PATH_STASH(this._id);
        this._pathDepth++;
        try {
          replayPath(this, ops);
          paint(this._id, rule);
        } finally {
          this._pathDepth--;
          bridge.__CK_C_PATH_UNSTASH(this._id);
        }
      }

      // The operations of a live Path2D argument, or null when the argument is not a path.
      _pathArg(command, a) {
        return livePathOps(a) || null;
      }

      // While recording, a Path2D is recognized by its WeakMap entry and the fill rule must be a string.
      _recordedPath(command, a, b) {
        if (a !== null && (typeof a === 'object' || typeof a === 'function')) {
          const ops = pathOps.get(a);
          if (!ops) throw new TypeError(command + ': argument 1 must be a Path2D or a fill rule string while recording a draw list');
          checkRecorded(command, '.S', a, b);
          checkRecordedPath(this, command, ops);
          return ops;
        }
        checkRecorded(command, 'S', a);
        return null;
      }

      fill(a, b) {
        const path = this._recordingDrawList ? this._recordedPath('fill', a, b) : this._pathArg('fill', a);
        const rule = (path ? b : a) === 'evenodd' ? 1 : 0;
        if (!this._id) return;
        if (typeof this._fillStyle !== 'string') this._prepFill();
        if (path) this._paintPath(path, bridge.__CK_C_FILL, rule);
        else {
          if (pqLen !== 0) pqFlush();
          fillNative(this._id, rule);
        }
      }
      stroke(path) {
        let ops;
        if (this._recordingDrawList) {
          ops = path == null ? null : pathOps.get(path);
          if (ops === undefined) throw new TypeError('stroke: argument 1 must be a Path2D while recording a draw list');
          if (ops) checkRecordedPath(this, 'stroke', ops);
        } else {
          ops = path ? this._pathArg('stroke', path) : null;
        }
        if (!this._id) return;
        if (typeof this._strokeStyle !== 'string') this._prepStroke();
        if (ops) this._paintPath(ops, bridge.__CK_C_STROKE);
        else {
          pqFlush();
          strokeNative(this._id);
        }
      }
      clip(a, b) {
        const path = this._recordingDrawList ? this._recordedPath('clip', a, b) : this._pathArg('clip', a);
        const rule = (path ? b : a) === 'evenodd' ? 1 : 0;
        if (!this._id) return;
        if (this._recordingDrawList) {
          warnDrawListUnsupported('clip()');
          return;
        }
        this._withPath(path, () => bridge.__CK_C_CLIP(this._id, rule));
      }
      isPointInPath(a, b, c, d) {
        if (this._recordingDrawList) return false;
        const path = this._pathArg('isPointInPath', a);
        const px = path ? b : a, py = path ? c : b;
        const x = (typeof px === 'number' ? px : toNumber(px)), y = (typeof py === 'number' ? py : toNumber(py));
        const rule = (path ? d : c) === 'evenodd' ? 1 : 0;
        if (this._recordingDrawList || !this._id) return false;
        let hit = false;
        this._withPath(path, () => { hit = !!bridge.__CK_C_IS_POINT_IN_PATH(this._id, x, y, rule); });
        return hit;
      }
      isPointInStroke(a, b, c) {
        if (this._recordingDrawList) return false;
        const path = this._pathArg('isPointInStroke', a);
        const px = path ? b : a, py = path ? c : b;
        const x = (typeof px === 'number' ? px : toNumber(px)), y = (typeof py === 'number' ? py : toNumber(py));
        if (this._recordingDrawList || !this._id) return false;
        let hit = false;
        this._withPath(path, () => { hit = !!bridge.__CK_C_IS_POINT_IN_STROKE(this._id, x, y); });
        return hit;
      }

      // maxWidth: when given, <= 0 / NaN draws nothing; otherwise text wider than maxWidth is squeezed to fit.
      fillText(text, x, y, maxWidth) {
        if (this._recordingDrawList) checkRecorded('fillText', 'snnN', text, x, y, maxWidth);
        let mw = -1;
        if (maxWidth !== undefined) {
          mw = (typeof maxWidth === 'number' ? maxWidth : toNumber(maxWidth));
          if (!(mw > 0)) return;
        }
        if (this._id && typeof this._fillStyle !== 'string') this._prepFill();
        const s = (typeof text === 'string' ? text : toText(text)), nx = (typeof x === 'number' ? x : toNumber(x)) || 0, ny = (typeof y === 'number' ? y : toNumber(y)) || 0;
        if (!this._id) return;
        if (this._recordingDrawList && !this._canRecord()) return;
        const str = this._recordingDrawList ? this._payloadString(s) : s;
        if (str !== null && bridge.__CK_C_FILL_TEXT) bridge.__CK_C_FILL_TEXT(this._id, str, nx, ny, mw);
      }
      strokeText(text, x, y, maxWidth) {
        if (this._recordingDrawList) checkRecorded('strokeText', 'snnN', text, x, y, maxWidth);
        let mw = -1;
        if (maxWidth !== undefined) {
          mw = (typeof maxWidth === 'number' ? maxWidth : toNumber(maxWidth));
          if (!(mw > 0)) return;
        }
        if (this._id && typeof this._strokeStyle !== 'string') this._prepStroke();
        const s = (typeof text === 'string' ? text : toText(text)), nx = (typeof x === 'number' ? x : toNumber(x)) || 0, ny = (typeof y === 'number' ? y : toNumber(y)) || 0;
        if (!this._id) return;
        if (this._recordingDrawList && !this._canRecord()) return;
        const str = this._recordingDrawList ? this._payloadString(s) : s;
        if (str !== null && bridge.__CK_C_STROKE_TEXT) bridge.__CK_C_STROKE_TEXT(this._id, str, nx, ny, mw);
      }
      measureText(text) {
        if (this._recordingDrawList) checkRecorded('measureText', 's', text);
        const s = (typeof text === 'string' ? text : toText(text));
        const w = !this._id ? 0 : bridge.__CK_C_MEASURE_TEXT ? bridge.__CK_C_MEASURE_TEXT(this._id, s) : s.length * 8;
        return new TextMetricsShim(this, s, w);
      }

      // Kept under V8's inlining budget. Runtime sources use their own record; anything else, and every
      // recording, takes _drawImageSlow. Conversion can start a recording, so recheck before drawing.
      drawImage(src, a, b, c, d, e, f, g, h) {
        const n = arguments.length;
        let r;
        if (!this._recordingDrawList && typeof a === 'number' && typeof b === 'number' && src != null &&
            (r = src[SOURCE]) !== undefined && r.owner === src) {
          if (n === 5 ? typeof c === 'number' && typeof d === 'number' : n === 3) {
            // Unguarded for speed: a width or height getter runs before anything is sent, and the one command
            // that follows goes wholly live or wholly into a recording.
            const size = r.size, w = +size.width, height = +size.height, dst = this._id, id = slotIds[r.slot];
            if (n === 3) { c = w; d = height; }
            if (id && dst) {
              if (drawBatching) {
                if (pqLen + 12 > PQ_CAP) pqFlush();
                const q = pqLen; pqLen = q + 12;
                PQ[q] = 14; PQ[q + 1] = dst; PQ[q + 2] = id;
                PQ[q + 3] = 0; PQ[q + 4] = 0; PQ[q + 5] = w; PQ[q + 6] = height;
                PQ[q + 7] = a; PQ[q + 8] = b; PQ[q + 9] = c; PQ[q + 10] = d; PQ[q + 11] = n;
              } else {
                if (pqLen !== 0) pqFlush();
                drawImageNative(dst, id, 0, 0, w, height, a, b, c, d, n);
              }
            }
            return;
          }
          if (n === 9 && typeof c === 'number' && typeof d === 'number' && typeof e === 'number' &&
              typeof f === 'number' && typeof g === 'number' && typeof h === 'number') {
            const dst = this._id, id = slotIds[r.slot];
            if (id && dst) {
              if (drawBatching) {
                if (pqLen + 12 > PQ_CAP) pqFlush();
                const q = pqLen; pqLen = q + 12;
                PQ[q] = 14; PQ[q + 1] = dst; PQ[q + 2] = id;
                PQ[q + 3] = a; PQ[q + 4] = b; PQ[q + 5] = c; PQ[q + 6] = d;
                PQ[q + 7] = e; PQ[q + 8] = f; PQ[q + 9] = g; PQ[q + 10] = h; PQ[q + 11] = 9;
              } else {
                if (pqLen !== 0) pqFlush();
                drawImageNative(dst, id, a, b, c, d, e, f, g, h);
              }
            }
            return;
          }
        }
        this._drawImageSlow(src, n, a, b, c, d, e, f, g, h);
      }

      _drawImageSlow(src, n, a, b, c, d, e, f, g, h) {
        if (this._recordingDrawList) return this._recordImage(src, n, a, b, c, d, e, f, g, h);
        if (n === 5) {
          a = (typeof a === 'number' ? a : toNumber(a)); b = (typeof b === 'number' ? b : toNumber(b)); c = (typeof c === 'number' ? c : toNumber(c)); d = (typeof d === 'number' ? d : toNumber(d));
        } else if (n === 9) {
          a = (typeof a === 'number' ? a : toNumber(a)); b = (typeof b === 'number' ? b : toNumber(b)); c = (typeof c === 'number' ? c : toNumber(c)); d = (typeof d === 'number' ? d : toNumber(d)); e = (typeof e === 'number' ? e : toNumber(e)); f = (typeof f === 'number' ? f : toNumber(f)); g = (typeof g === 'number' ? g : toNumber(g)); h = (typeof h === 'number' ? h : toNumber(h));
        } else if (n === 3) {
          a = (typeof a === 'number' ? a : toNumber(a)); b = (typeof b === 'number' ? b : toNumber(b));
        } else return;
        if (this._recordingDrawList) return this._recordImage(src, n, a, b, c, d, e, f, g, h);
        const token = sources.get(src);
        if (!token) return;
        const id = token.id;
        if (n === 9) {
          if (!id || !this._id) return;
          if (drawBatching) queueImage(this._id, id, a, b, c, d, e, f, g, h, 9);
          else {
            if (pqLen !== 0) pqFlush();
            drawImageNative(this._id, id, a, b, c, d, e, f, g, h);
          }
          return;
        }
        const size = token.canvas || src;
        const w = +size.width, height = +size.height;
        if (sources.get(src) !== token || token.id !== id || !id || !this._id) return;
        if (this._recordingDrawList) return this._recordImage(src, n, a, b, c, d, e, f, g, h);
        if (drawBatching) {
          queueImage(this._id, id, 0, 0, w, height, a, b, n === 3 ? w : c, n === 3 ? height : d, n);
          return;
        }
        if (pqLen !== 0) pqFlush();
        drawImageNative(this._id, id, 0, 0, w, height, a, b, n === 3 ? w : c, n === 3 ? height : d, n);
      }

      // Recording reads the source through the WeakMap and never reads user getters: replay resolves
      // implicit canvas sizes from the live source, and explicit Image dimensions from its private slot.
      _recordImage(src, n, a, b, c, d, e, f, g, h) {
        if (n !== 3 && n !== 5 && n !== 9) return;
        checkRecorded('drawImage', n === 3 ? '.nn' : n === 5 ? '.nnnn' : '.nnnnnnnn', src, a, b, c, d, e, f, g, h);
        const token = sources.get(src);
        const id = token ? token.id : 0;
        if (!id || !this._id) return;
        if (pqLen !== 0) pqFlush();
        if (n === 9) drawImageNative(this._id, id, a, b, c, d, e, f, g, h, 9);
        else if (token.dims) {
          const wd = Object.getOwnPropertyDescriptor(src, 'width');
          const hd = Object.getOwnPropertyDescriptor(src, 'height');
          const w = wd && 'value' in wd && typeof wd.value === 'number' ? wd.value : token.dims.w;
          const h2 = hd && 'value' in hd && typeof hd.value === 'number' ? hd.value : token.dims.h;
          drawImageNative(this._id, id, 0, 0, w, h2, a, b, n === 5 ? c : w, n === 5 ? d : h2, 9);
        } else drawImageNative(this._id, id, 0, 0, 0, 0, a, b, n === 5 ? c : 0, n === 5 ? d : 0, n);
      }

      createImageData(w, h) {
        if (w && typeof w === 'object') { h = w.height; w = w.width; }
        return { width: w, height: h, data: new Uint8ClampedArray(w * h * 4) };
      }
      getImageData(x, y, w, h) {
        if (this._recordingDrawList) checkRecorded('getImageData', 'nnnn', x, y, w, h);
        const data = new Uint8ClampedArray(w * h * 4);
        const ix = x | 0, iy = y | 0, iw = w | 0, ih = h | 0;
        const result = this._id && bridge.__CK_C_GET_IMG(this._id, data, ix, iy, iw, ih);
        // The browser bridge returns ImageData; the native bridge fills `data` and returns a boolean.
        if (result && typeof result === 'object') return result;
        return { width: w, height: h, data };
      }
      putImageData(imgData, dx, dy, dirtyX, dirtyY, dirtyW, dirtyH) {
        if (this._recordingDrawList) {
          warnDrawListUnsupported('putImageData()');
          return;
        }
        const sw = imgData.width | 0, sh = imgData.height | 0;
        const dX = dirtyX !== undefined ? (dirtyX | 0) : 0;
        const dY = dirtyY !== undefined ? (dirtyY | 0) : 0;
        const dW = dirtyW !== undefined ? (dirtyW | 0) : sw;
        const dH = dirtyH !== undefined ? (dirtyH | 0) : sh;
        const data = imgData.data;
        dx = dx | 0; dy = dy | 0;
        if (this._recordingDrawList) {
          warnDrawListUnsupported('putImageData()');
          return;
        }
        if (this._id) bridge.__CK_C_PUT_IMG(this._id, data, sw, sh, dx, dy, dX, dY, dW, dH);
      }
    }

    // Hosts without __CK_C_PATH_BATCH send each path call straight to native.
    if (!pathBatchNative) {
      const direct = [null, bridge.__CK_C_BEGIN_PATH, bridge.__CK_C_MOVE_TO, bridge.__CK_C_LINE_TO,
        bridge.__CK_C_CLOSE_PATH, bridge.__CK_C_QUAD_TO, bridge.__CK_C_BEZIER_TO, bridge.__CK_C_ARC_TO,
        bridge.__CK_C_RECT, bridge.__CK_C_ARC, bridge.__CK_C_ELLIPSE, bridge.__CK_C_ROUND_RECT, bridge.__CK_C_ROUND_RECT4];
      for (const name of ['beginPath', 'moveTo', 'lineTo', 'closePath', 'quadraticCurveTo', 'bezierCurveTo',
        'arcTo', 'rect', 'roundRect', 'arc', 'ellipse']) {
        const encode = Canvas2DShim.prototype[name];
        Canvas2DShim.prototype[name] = function (a, b, c, d, e, f, g, h) {
          encode.call(this, a, b, c, d, e, f, g, h);
          if (!pqLen) return;
          const op = PQ[0];
          pqLen = 0;
          direct[op](PQ[1], PQ[2], PQ[3], PQ[4], PQ[5], PQ[6], PQ[7], PQ[8], PQ[9]);
        };
      }
    }


    // Path2D replay calls these captured methods, never properties of the context object.
    const PATH_OP_BY_NAME = {
      moveTo: PATH_OPS.moveTo, lineTo: PATH_OPS.lineTo, closePath: PATH_OPS.close,
      quadraticCurveTo: PATH_OPS.quadTo, bezierCurveTo: PATH_OPS.bezierTo,
      arcTo: PATH_OPS.arcTo, rect: PATH_OPS.rect, roundRect: PATH_OPS.roundRect,
      arc: PATH_OPS.arc, ellipse: PATH_OPS.ellipse,
    };
    function countRecordedPath(ops) {
      let cmds = 0, words = 0, qLen = 0;
      function flush() { if (qLen > 0) { cmds++; qLen = 0; } }
      function walk(list) {
        for (let i = 0; i < list.length; i++) {
          const op = list[i], name = op[0];
          if (name === 'addPath') {
            flush();
            cmds += 2;
            walk(op[2]);
            flush();
            cmds += 1;
            continue;
          }
          if (name === 'roundRect') {
            const a = op[1], r = a[4] === undefined ? 0 : a[4];
            if (!finite(a[0], a[1], a[2], a[3], r)) continue;
          }
          const sz = PATH_SIZES[PATH_OP_BY_NAME[name]];
          if (!pathBatchNative) {
            cmds++;
            words += sz - 1;
          } else {
            if (qLen + sz > PQ_CAP) flush();
            qLen += sz;
            words += sz - 1;
          }
        }
      }
      walk(ops);
      flush();
      return [cmds, words];
    }
    const contextMethods = Object.create(null);
    for (const name of ['save', 'restore', 'transform'].concat(Object.keys(PATH2D_RECORDED))) {
      contextMethods[name] = Canvas2DShim.prototype[name];
    }
    function replayPath(ctx, ops) {
      for (let i = 0; i < ops.length; i++) {
        const op = ops[i];
        if (op[0] === 'addPath') {
          const m = op[1];
          contextMethods.save.call(ctx);
          try {
            contextMethods.transform.call(ctx, m[0], m[1], m[2], m[3], m[4], m[5]);
            replayPath(ctx, op[2]);
          } finally {
            contextMethods.restore.call(ctx);
          }
        } else {
          contextMethods[op[0]].apply(ctx, op[1]);
        }
      }
    }

    // ---- Canvas Element ----
    const canvasIds = new WeakMap();
    class CanvasElementShim {
      constructor(isMain) {
        this._isMain = !!isMain;
        canvasIds.set(this, bridge.__CK_C_CREATE(this._isMain ? 1 : 0));
        markSource(this, newSourceSlot(this), this);
        this._width = 0;
        this._height = 0;
        this._ctx = null;
        this.style = {};
      }
      get _id() { return canvasIds.get(this); }
      _syncSource() {
        const current = sources.get(this);
        const id = canvasIds.get(this);
        if (this._width > 0 && this._height > 0 && id) {
          if (current) return;
          const token = { id, canvas: this };
          sources.set(this, token);
          if (this._ctx) sources.set(this._ctx, token);
          slotIds[this[SOURCE].slot] = id;
        } else if (current) {
          current.id = 0;
          sources.delete(this);
          if (this._ctx) sources.delete(this._ctx);
          slotIds[this[SOURCE].slot] = 0;
        }
      }
      _syncResize() {
        if (this._width > 0 && this._height > 0) {
          if (!this._id && !this._isMain) {
            canvasIds.set(this, bridge.__CK_C_CREATE(0));
            if (this._ctx) this._ctx._id = this._id;
          }
          if (this._id) bridge.__CK_C_RESIZE(this._id, this._width, this._height);
        } else if (this._width <= 0 && this._height <= 0) {
          if (this._id) bridge.__CK_C_RESIZE(this._id, 0, 0);
          if (!this._isMain) {
            canvasIds.set(this, 0);
            if (this._ctx) this._ctx._id = 0;
          }
        } else if (this._id) {
          bridge.__CK_C_RESIZE(this._id, this._width, this._height);
        }
        this._syncSource();
        if (this._ctx) this._ctx._resetForResize();
      }
      // Like the DOM, reject receivers the runtime did not create (for example Object.create(canvas)): they
      // must not allocate an ID or rebind the original's context.
      get width() { return this._width; }
      set width(v) {
        if (!canvasIds.has(this)) throw new TypeError('Illegal invocation');
        this._width = (typeof v === 'number' ? v | 0 : toInt(v));
        this._syncResize();
      }
      get height() { return this._height; }
      set height(v) {
        if (!canvasIds.has(this)) throw new TypeError('Illegal invocation');
        this._height = (typeof v === 'number' ? v | 0 : toInt(v));
        this._syncResize();
      }
      getContext(kind) {
        if (!canvasIds.has(this)) throw new TypeError('Illegal invocation');
        if (kind !== '2d') return null;
        if (!this._ctx) {
          this._ctx = new Canvas2DShim(this, this._id);
          markSource(this._ctx, this[SOURCE].slot, this);
          const token = sources.get(this);
          if (token) sources.set(this._ctx, token);
        }
        return this._ctx;
      }
      toDataURL(type, quality) {
        const mime = type === undefined ? 'image/png' : (typeof type === 'string' ? type : toText(type));
        const q = quality === undefined ? -1 : (typeof quality === 'number' ? quality : toNumber(quality));
        const id = sources.get(this)?.id;
        if (!id || typeof bridge.__CK_C_TO_DATA_URL !== 'function') return 'data:,';
        return bridge.__CK_C_TO_DATA_URL(id, mime, q);
      }
    }

    // Browser bridge counterpart of pathBatchFn. Each contiguous canvas run
    // excludes the routing IDs from its recorded word count.
    function visitPathRuns(q, length, visit) {
      const names = ['', 'beginPath', 'moveTo', 'lineTo', 'closePath', 'quadraticCurveTo',
        'bezierCurveTo', 'arcTo', 'rect', 'arc', 'ellipse', 'roundRect', 'roundRect'];
      let id, words = 0, ops = [];
      for (let i = 0; i < length;) {
        const op = q[i], next = q[i + 1], end = i + PATH_SIZES[op];
        // Skip invalid routing IDs in incoming batches.
        if (next) {
          if (next !== id && words) {
            visit(id, ops, words);
            ops = [];
            words = 0;
          }
          id = next;
          q[i + 1] = 0; // Release the browser canvas reference after decoding.
          const args = q.slice(i + 2, end);
          if (op === PATH_OPS.roundRect4) args.push(args.splice(4));
          ops.push([names[op], args]);
          words += PATH_SIZES[op] - 1;
        }
        i = end;
      }
      if (words) visit(id, ops, words);
    }

    // Browser storage implements the same atomic append contract as CouchDrawListRecorder.
    class CommandBuffer {
      constructor() {
        this.commands = [];
        this.pathWords = 0;
        this.overflowed = false;
      }
      append(command, words = 0) {
        if (this.commands.length >= MAX_DRAW_LIST_COMMANDS || this.pathWords + words > MAX_DRAW_LIST_PATH_WORDS) this.overflowed = true;
        if (this.overflowed) return false;
        this.pathWords += words;
        this.commands.push(command);
        return true;
      }
    }

    // `state` is the context model that records (web-play passes it for browser contexts).
    function drawPadBadge(ctx, x, y, r, button, style, state = ctx) {
      if (!ctx) return;
      if (state && state._recordingDrawList) checkRecorded('drawPadBadge', 'nnNSS', x, y, r, button, style);
      x = (typeof x === 'number' ? x : toNumber(x)); y = (typeof y === 'number' ? y : toNumber(y));
      const st = (style ? (typeof style === 'string' ? style : toText(style)) : 'xbox').toLowerCase();
      const btn = (button ? (typeof button === 'string' ? button : toText(button)) : 'A').toUpperCase();
      const rad = Math.max(6, (r ? (typeof r === 'number' ? r : toNumber(r)) : 0) || 12);
      ctx.save();
      ctx.beginPath();
      ctx.arc(x, y, rad, 0, Math.PI * 2);
      if (st === 'ps') {
        ctx.fillStyle = '#262930';
        ctx.fill();
        ctx.strokeStyle = 'rgba(255,255,255,0.28)';
        ctx.lineWidth = Math.max(1, rad * 0.11);
        ctx.stroke();
        const k = rad * 0.45;
        ctx.lineWidth = Math.max(1.5, rad * 0.16);
        ctx.lineCap = 'round';
        ctx.lineJoin = 'round';
        if (btn === 'A' || btn === 'CROSS' || btn === 'X_PS') {
          ctx.strokeStyle = '#6da8ff';
          ctx.beginPath(); ctx.moveTo(x - k, y - k); ctx.lineTo(x + k, y + k); ctx.moveTo(x + k, y - k); ctx.lineTo(x - k, y + k); ctx.stroke();
        } else if (btn === 'B' || btn === 'CIRCLE') {
          ctx.strokeStyle = '#ff6b6b';
          ctx.beginPath(); ctx.arc(x, y, k * 1.05, 0, Math.PI * 2); ctx.stroke();
        } else if (btn === 'X' || btn === 'SQUARE') {
          ctx.strokeStyle = '#e58ad8';
          ctx.strokeRect(x - k, y - k, k * 2, k * 2);
        } else {
          ctx.strokeStyle = '#5ee0c4';
          ctx.beginPath(); ctx.moveTo(x, y - k * 1.05); ctx.lineTo(x + k * 1.05, y + k * 0.9); ctx.lineTo(x - k * 1.05, y + k * 0.9); ctx.closePath(); ctx.stroke();
        }
      } else {
        const colors = st === 'xbox'
          ? { A: '#3ab54a', B: '#e0483e', X: '#2d7ff9', Y: '#e8b931' }
          : st === 'nintendo'
          ? { A: '#e0483e', B: '#e8b931', X: '#2d7ff9', Y: '#3ab54a' }
          : { A: '#2c2f36', B: '#2c2f36', X: '#2c2f36', Y: '#2c2f36' };
        ctx.fillStyle = colors[btn] || '#2c2f36';
        ctx.fill();
        ctx.strokeStyle = 'rgba(255,255,255,0.32)';
        ctx.lineWidth = Math.max(1, rad * 0.11);
        ctx.stroke();
        if (st === 'siri' && (btn === 'A' || btn === 'SELECT')) {
          ctx.fillStyle = '#ffffff';
          ctx.beginPath();
          ctx.arc(x, y, rad * 0.38, 0, Math.PI * 2);
          ctx.fill();
        } else if (st === 'siri' && (btn === 'X' || btn === 'PLAY' || btn === 'PLAYPAUSE')) {
          const k = rad * 0.44;
          ctx.fillStyle = '#ffffff';
          ctx.beginPath();
          ctx.moveTo(x - k * 0.65, y - k);
          ctx.lineTo(x + k * 0.95, y);
          ctx.lineTo(x - k * 0.65, y + k);
          ctx.closePath();
          ctx.fill();
        } else if (st === 'siri' && (btn === 'MENU' || btn === 'BACK')) {
          const k = rad * 0.44;
          ctx.strokeStyle = '#ffffff';
          ctx.lineWidth = Math.max(1.5, rad * 0.16);
          ctx.lineCap = 'round';
          ctx.lineJoin = 'round';
          ctx.beginPath();
          ctx.moveTo(x + k * 0.45, y - k);
          ctx.lineTo(x - k * 0.55, y);
          ctx.lineTo(x + k * 0.45, y + k);
          ctx.stroke();
        } else {
          const fontScale = btn.length >= 4 ? 0.58 : btn.length > 2 ? 0.72 : 1.15;
          ctx.fillStyle = '#ffffff';
          ctx.font = 'bold ' + Math.max(8, Math.round(rad * fontScale)) + 'px sans-serif';
          ctx.textAlign = 'center';
          ctx.textBaseline = 'middle';
          ctx.fillText(btn, x, y + 0.5, rad * 1.68);
        }
      }
      ctx.restore();
    }

    function drawQR(ctx, text, x, y, size, darkColor, lightColor) {
      // Ignored while recording, before any argument conversion.
      if (ctx && ctx._recordingDrawList) {
        warnDrawListUnsupported('CouchKit.drawQR()');
        return false;
      }
      text = text ? (typeof text === 'string' ? text : toText(text)) : ''; x = (typeof x === 'number' ? x : toNumber(x)) || 0; y = (typeof y === 'number' ? y : toNumber(y)) || 0; size = (size ? (typeof size === 'number' ? size : toNumber(size)) : 0) || 120;
      if (!ctx || !ctx._id || typeof bridge.__CK_C_DRAW_QR !== 'function') return false;
      if (ctx._recordingDrawList) {
        warnDrawListUnsupported('CouchKit.drawQR()');
        return false;
      }
      const d = parseColor(darkColor || '#111111') || [17, 17, 17, 255];
      const l = parseColor(lightColor || '#ffffff') || [255, 255, 255, 255];
      const darkRGB = ((d[0] & 0xff) << 16) | ((d[1] & 0xff) << 8) | (d[2] & 0xff);
      const lightRGB = ((l[0] & 0xff) << 16) | ((l[1] & 0xff) << 8) | (l[2] & 0xff);
      return !!bridge.__CK_C_DRAW_QR(ctx._id, text, x, y, size, darkRGB, lightRGB);
    }

    function loadFont(path) {
      if (!bridge.__CK_C_LOAD_FONT || typeof path !== 'string') return null;
      return bridge.__CK_C_LOAD_FONT(path) || null;
    }

    function loadedImageId() {
      const record = this[SOURCE];
      return record ? slotIds[record.slot] : 0;
    }

    const imageCache = Object.create(null);
    const imageCacheOrder = [];
    const MAX_CACHED_IMAGES = 64;
    let imageCacheGen = 0;

    function clearImageCache() {
      while (imageCacheOrder.length > 0) {
        const oldKey = imageCacheOrder.shift();
        const old = imageCache[oldKey];
        delete imageCache[oldKey];
        if (!old) continue;
        old.id = 0;
        slotIds[old.slot] = 0;
        old.elements.forEach((ref, slot) => { if (ref.deref()) slotIds[slot] = 0; });
        old.elements.clear();
      }
    }

    function loadImageCached(cacheKey, raw, decode) {
      if (!cacheKey || typeof cacheKey !== 'string') return null;
      const gen = typeof bridge.__CK_C_GEN === 'function' ? bridge.__CK_C_GEN() : 0;
      if (gen !== imageCacheGen) {
        clearImageCache();
        imageCacheGen = gen;
      }
      const key = raw ? '\u0000raw:' + cacheKey : cacheKey;
      if (imageCache[key]) {
        const idx = imageCacheOrder.indexOf(key);
        if (idx >= 0) { imageCacheOrder.splice(idx, 1); imageCacheOrder.push(key); }
        return imageCache[key].image;
      }
      const meta = decode();
      if (!meta || meta.length < 3 || !meta[0]) return null;
      // All aliases read the same revocable ID, even if the public image is frozen.
      const entry = { id: meta[0], elements: new Map() };
      entry.image = {
        width: meta[1] | 0,
        height: meta[2] | 0,
        complete: true,
        needsRaw: !!meta[3],
      };
      // One shared getter keeps every loaded image on the same hidden class.
      Object.defineProperty(entry.image, '_id', { get: loadedImageId, enumerable: true });
      entry.slot = newSourceSlot(entry.image);
      slotIds[entry.slot] = entry.id;
      markSource(entry.image, entry.slot, entry.image);
      sources.set(entry.image, entry);
      imageCache[key] = entry;
      imageCacheOrder.push(key);
      while (imageCacheOrder.length > MAX_CACHED_IMAGES) {
        const oldKey = imageCacheOrder.shift();
        const old = imageCache[oldKey];
        delete imageCache[oldKey];
        const id = old.id;
        old.id = 0;
        slotIds[old.slot] = 0;
        old.elements.forEach((ref, slot) => { if (ref.deref()) slotIds[slot] = 0; });
        old.elements.clear();
        if (typeof bridge.__CK_C_RESIZE === 'function') bridge.__CK_C_RESIZE(id, 0, 0);
      }
      return entry.image;
    }

    // Native metadata is [id, width, height, needsRaw, sourceWidth, sourceHeight].
    function warnImageDownscaled(meta) {
      if (!meta || !(meta[4] > meta[1] || meta[5] > meta[2])) return;
      if (!host.console || typeof host.console.warn !== 'function') return;
      host.console.warn('[CouchKit] A ' + meta[4] + 'x' + meta[5] + ' data: image was downscaled to ' + meta[1] + 'x' + meta[2] +
        ', so drawImage source rectangles measured on the original no longer match. data: images are capped at ' +
        Math.max(meta[1], meta[2]) + ' px on the longest edge. For full size, use createImageBitmap(blob).');
    }

    // `raw` decodes without colorspace conversion (WebGL's UNPACK_COLORSPACE_CONVERSION_WEBGL = NONE); `needsRaw` on
    // the result says whether that differs from the converted pixels.
    function loadImageFromDataUrl(dataUrl, raw) {
      if (!dataUrl || typeof dataUrl !== 'string') return null;
      return loadImageCached(dataUrl, raw, () => {
        if (typeof bridge.__CK_C_LOAD_IMAGE !== 'function') return null;
        const meta = bridge.__CK_C_LOAD_IMAGE(dataUrl, !!raw);
        if (!raw) warnImageDownscaled(meta);
        return meta;
      });
    }

    function loadImageFromBytes(cacheKey, bytes, raw) {
      if (!cacheKey || typeof cacheKey !== 'string' || !bytes) return null;
      return loadImageCached(cacheKey, raw, () => {
        if (typeof bridge.__CK_C_LOAD_IMAGE_BYTES !== 'function') return null;
        return bridge.__CK_C_LOAD_IMAGE_BYTES(bytes, !!raw);
      });
    }

    return { bridge, sources, Canvas2DShim, CanvasElementShim, CanvasGradientShim, CanvasPatternShim,
      Path2DShim, DOMMatrixReadOnlyShim, DOMMatrixShim, drawPadBadge, drawQR, loadFont, loadImageFromDataUrl,
      loadImageFromBytes,
      CommandBuffer, visitPathRuns, flushPaths: pqFlush, drawBatching, bindBitmapSource, bindElementSource, linkElementSource,
      domError, MAX_ACTIVE_RECORDINGS, MAX_LIVE_DRAW_LISTS, MAX_DRAW_LIST_COMMANDS, MAX_DRAW_LIST_PATH_WORDS };
  }
  // END CouchKit shared Canvas2D

  const { bridge, sources, Canvas2DShim, CanvasElementShim, CanvasGradientShim, CanvasPatternShim,
    Path2DShim, DOMMatrixReadOnlyShim, DOMMatrixShim, drawPadBadge, drawQR, loadFont, loadImageFromDataUrl,
    loadImageFromBytes,
    bindBitmapSource, bindElementSource, linkElementSource, domError, flushPaths, drawBatching } = createCanvasRuntime(global, global, Float64Array);
  // Direct canvas bridge calls outside the context must observe the same pending queue.
  Object.assign(global, bridge);
  if (typeof global.Path2D === 'undefined') global.Path2D = Path2DShim;
  if (typeof global.DOMMatrixReadOnly === 'undefined') global.DOMMatrixReadOnly = DOMMatrixReadOnlyShim;
  if (typeof global.DOMMatrix === 'undefined') global.DOMMatrix = DOMMatrixShim;
  if (typeof global.CanvasGradient === 'undefined') global.CanvasGradient = CanvasGradientShim;
  if (typeof global.CanvasPattern === 'undefined') global.CanvasPattern = CanvasPatternShim;
  if (typeof global.CanvasRenderingContext2D === 'undefined') global.CanvasRenderingContext2D = Canvas2DShim;

  // ---- TextDecoder / TextEncoder (WHATWG UTF-8) ----
  const UTF8_LABELS = Object.create(null);
  ['utf-8', 'utf8', 'unicode-1-1-utf-8', 'unicode11utf8', 'unicode20utf8', 'x-unicode20utf8'].forEach((l) => {
    UTF8_LABELS[l] = true;
  });

  function toUint8View(input, fnName) {
    if (input === undefined) return new Uint8Array(0);
    if (input instanceof ArrayBuffer) return new Uint8Array(input);
    if (typeof SharedArrayBuffer !== 'undefined' && input instanceof SharedArrayBuffer) return new Uint8Array(input);
    if (ArrayBuffer.isView(input)) return new Uint8Array(input.buffer, input.byteOffset, input.byteLength);
    throw new TypeError(fnName + ': input must be an ArrayBuffer or ArrayBufferView');
  }

  class TextDecoderShim {
    constructor(label, options) {
      const raw = label === undefined ? 'utf-8' : String(label);
      const norm = raw.replace(/^[\t\n\f\r ]+|[\t\n\f\r ]+$/g, '').toLowerCase();
      if (!UTF8_LABELS[norm]) {
        throw new RangeError("TextDecoder: unsupported encoding '" + raw + "'");
      }
      if (options !== undefined && options !== null && typeof options !== 'object') {
        throw new TypeError('TextDecoder: options must be an object');
      }
      this._fatal = !!(options && options.fatal);
      this._ignoreBOM = !!(options && options.ignoreBOM);
      this._resetState();
    }
    _resetState() {
      this._codePoint = 0;
      this._bytesSeen = 0;
      this._bytesNeeded = 0;
      this._lowerBoundary = 0x80;
      this._upperBoundary = 0xBF;
      this._bomSeen = false;
    }
    get encoding() { return 'utf-8'; }
    get fatal() { return this._fatal; }
    get ignoreBOM() { return this._ignoreBOM; }
    decode(input, options) {
      if (options !== undefined && options !== null && typeof options !== 'object') {
        throw new TypeError('TextDecoder.decode: options must be an object');
      }
      const stream = !!(options && options.stream);
      const bytes = toUint8View(input, 'TextDecoder.decode');
      const fatal = this._fatal;
      const ignoreBOM = this._ignoreBOM;
      let out = '';
      const chunk = [];
      const flush = () => {
        if (chunk.length > 0) {
          out += String.fromCharCode.apply(null, chunk);
          chunk.length = 0;
        }
      };
      const emit = (cp) => {
        if (!this._bomSeen) {
          this._bomSeen = true;
          if (!ignoreBOM && cp === 0xFEFF) return;
        }
        if (cp <= 0xFFFF) {
          chunk.push(cp);
        } else {
          const adj = cp - 0x10000;
          chunk.push(0xD800 + (adj >> 10), 0xDC00 + (adj & 0x3FF));
        }
        if (chunk.length >= 4096) flush();
      };
      const failOrReplace = () => {
        if (fatal) {
          this._resetState();
          throw new TypeError('The encoded data was not valid for encoding utf-8');
        }
        emit(0xFFFD);
      };

      const len = bytes.length;
      for (let i = 0; i < len; i++) {
        const b = bytes[i];
        if (this._bytesNeeded === 0) {
          if (b <= 0x7F) {
            emit(b);
          } else if (b >= 0xC2 && b <= 0xDF) {
            this._bytesNeeded = 1;
            this._codePoint = b & 0x1F;
          } else if (b >= 0xE0 && b <= 0xEF) {
            if (b === 0xE0) this._lowerBoundary = 0xA0;
            else if (b === 0xED) this._upperBoundary = 0x9F;
            this._bytesNeeded = 2;
            this._codePoint = b & 0x0F;
          } else if (b >= 0xF0 && b <= 0xF4) {
            if (b === 0xF0) this._lowerBoundary = 0x90;
            else if (b === 0xF4) this._upperBoundary = 0x8F;
            this._bytesNeeded = 3;
            this._codePoint = b & 0x07;
          } else {
            failOrReplace();
          }
        } else if (b < this._lowerBoundary || b > this._upperBoundary) {
          this._codePoint = 0;
          this._bytesNeeded = 0;
          this._bytesSeen = 0;
          this._lowerBoundary = 0x80;
          this._upperBoundary = 0xBF;
          i--;
          failOrReplace();
        } else {
          this._lowerBoundary = 0x80;
          this._upperBoundary = 0xBF;
          this._codePoint = (this._codePoint << 6) | (b & 0x3F);
          this._bytesSeen++;
          if (this._bytesSeen === this._bytesNeeded) {
            const cp = this._codePoint;
            this._codePoint = 0;
            this._bytesNeeded = 0;
            this._bytesSeen = 0;
            emit(cp);
          }
        }
      }

      if (!stream) {
        const incomplete = this._bytesNeeded !== 0;
        this._resetState();
        if (incomplete) {
          if (fatal) throw new TypeError('The encoded data was not valid for encoding utf-8');
          chunk.push(0xFFFD);
        }
      }
      flush();
      return out;
    }
  }

  class TextEncoderShim {
    get encoding() { return 'utf-8'; }
    encode(input) {
      const s = input === undefined ? '' : String(input);
      const len = s.length;
      const out = new Uint8Array(len * 3);
      let pos = 0;
      for (let i = 0; i < len; i++) {
        let cp = s.charCodeAt(i);
        if (cp <= 0x7F) {
          out[pos++] = cp;
        } else if (cp <= 0x7FF) {
          out[pos++] = 0xC0 | (cp >> 6);
          out[pos++] = 0x80 | (cp & 0x3F);
        } else if (cp >= 0xD800 && cp <= 0xDBFF) {
          if (i + 1 < len) {
            const lo = s.charCodeAt(i + 1);
            if (lo >= 0xDC00 && lo <= 0xDFFF) {
              i++;
              cp = 0x10000 + ((cp - 0xD800) << 10) + (lo - 0xDC00);
              out[pos++] = 0xF0 | (cp >> 18);
              out[pos++] = 0x80 | ((cp >> 12) & 0x3F);
              out[pos++] = 0x80 | ((cp >> 6) & 0x3F);
              out[pos++] = 0x80 | (cp & 0x3F);
              continue;
            }
          }
          out[pos++] = 0xEF; out[pos++] = 0xBF; out[pos++] = 0xBD;
        } else if (cp >= 0xDC00 && cp <= 0xDFFF) {
          out[pos++] = 0xEF; out[pos++] = 0xBF; out[pos++] = 0xBD;
        } else {
          out[pos++] = 0xE0 | (cp >> 12);
          out[pos++] = 0x80 | ((cp >> 6) & 0x3F);
          out[pos++] = 0x80 | (cp & 0x3F);
        }
      }
      return out.subarray(0, pos).slice();
    }
    encodeInto(source, destination) {
      if (!(destination instanceof Uint8Array)) {
        throw new TypeError('TextEncoder.encodeInto: destination must be a Uint8Array');
      }
      const s = source === undefined ? '' : String(source);
      const len = s.length;
      const cap = destination.length;
      let read = 0;
      let written = 0;
      for (let i = 0; i < len; i++) {
        let cp = s.charCodeAt(i);
        let units = 1;
        if (cp >= 0xD800 && cp <= 0xDBFF) {
          if (i + 1 < len) {
            const lo = s.charCodeAt(i + 1);
            if (lo >= 0xDC00 && lo <= 0xDFFF) {
              cp = 0x10000 + ((cp - 0xD800) << 10) + (lo - 0xDC00);
              units = 2;
            } else {
              cp = 0xFFFD;
            }
          } else {
            cp = 0xFFFD;
          }
        } else if (cp >= 0xDC00 && cp <= 0xDFFF) {
          cp = 0xFFFD;
        }
        const need = cp <= 0x7F ? 1 : cp <= 0x7FF ? 2 : cp <= 0xFFFF ? 3 : 4;
        if (written + need > cap) break;
        if (need === 1) {
          destination[written++] = cp;
        } else if (need === 2) {
          destination[written++] = 0xC0 | (cp >> 6);
          destination[written++] = 0x80 | (cp & 0x3F);
        } else if (need === 3) {
          destination[written++] = 0xE0 | (cp >> 12);
          destination[written++] = 0x80 | ((cp >> 6) & 0x3F);
          destination[written++] = 0x80 | (cp & 0x3F);
        } else {
          destination[written++] = 0xF0 | (cp >> 18);
          destination[written++] = 0x80 | ((cp >> 12) & 0x3F);
          destination[written++] = 0x80 | ((cp >> 6) & 0x3F);
          destination[written++] = 0x80 | (cp & 0x3F);
        }
        read += units;
        if (units === 2) i++;
      }
      return { read, written };
    }
  }
  if (typeof global.TextDecoder === 'undefined') global.TextDecoder = TextDecoderShim;
  if (typeof global.TextEncoder === 'undefined') global.TextEncoder = TextEncoderShim;

  // ---- AbortController / AbortSignal ----
  const ABORT_SIGNAL_TOKEN = Object.freeze({});
  const abortSignalState = new WeakMap();
  function requireSignal(self, fnName) {
    const st = abortSignalState.get(self);
    if (!st) throw new TypeError(fnName + ': Illegal invocation');
    return st;
  }
  function defaultAbortReason() {
    return domError('AbortError', 'The operation was aborted.');
  }
  function triggerAbort(signal, reason) {
    const st = abortSignalState.get(signal);
    if (!st || st.aborted) return;
    st.aborted = true;
    st.reason = reason !== undefined ? reason : defaultAbortReason();
    const ev = {
      type: 'abort',
      target: signal,
      currentTarget: signal,
      defaultPrevented: false,
      preventDefault() {},
    };
    signal.dispatchEvent(ev);
  }

  class AbortSignalShim {
    constructor(token) {
      if (token !== ABORT_SIGNAL_TOKEN) throw new TypeError('Illegal constructor');
      abortSignalState.set(this, {
        aborted: false,
        reason: undefined,
        onabort: null,
        listeners: Object.create(null),
      });
    }
    get aborted() { return requireSignal(this, 'AbortSignal.aborted').aborted; }
    get reason() { return requireSignal(this, 'AbortSignal.reason').reason; }
    get onabort() { return requireSignal(this, 'AbortSignal.onabort').onabort; }
    set onabort(fn) {
      const st = requireSignal(this, 'AbortSignal.onabort');
      st.onabort = typeof fn === 'function' ? fn : null;
    }
    throwIfAborted() {
      const st = requireSignal(this, 'AbortSignal.throwIfAborted');
      if (st.aborted) throw st.reason;
    }
    addEventListener(type, listener, options) {
      const st = requireSignal(this, 'AbortSignal.addEventListener');
      if (listener == null || (typeof listener !== 'function' && typeof listener !== 'object')) return;
      const key = String(type);
      const opts = typeof options === 'object' && options !== null ? options : null;
      const once = !!(opts && opts.once);
      const optSignal = opts ? opts.signal : undefined;
      if (optSignal !== undefined) {
        if (!abortSignalState.has(optSignal)) {
          throw new TypeError('AbortSignal.addEventListener: options.signal must be an AbortSignal');
        }
        if (optSignal.aborted) return;
      }
      const bucket = st.listeners[key] || (st.listeners[key] = []);
      for (let i = 0; i < bucket.length; i++) {
        if (bucket[i].listener === listener) return;
      }
      const entry = { listener, once, removed: false, signal: optSignal || null, onSignalAbort: null };
      bucket.push(entry);
      if (optSignal) {
        const onSignalAbort = () => this.removeEventListener(key, listener);
        entry.onSignalAbort = onSignalAbort;
        optSignal.addEventListener('abort', onSignalAbort, { once: true });
      }
    }
    removeEventListener(type, listener) {
      const st = requireSignal(this, 'AbortSignal.removeEventListener');
      const bucket = st.listeners[String(type)];
      if (!bucket) return;
      for (let i = 0; i < bucket.length; i++) {
        if (bucket[i].listener === listener) {
          const entry = bucket[i];
          entry.removed = true;
          bucket.splice(i, 1);
          if (entry.signal && entry.onSignalAbort) {
            const sig = entry.signal;
            const fn = entry.onSignalAbort;
            entry.signal = null;
            entry.onSignalAbort = null;
            sig.removeEventListener('abort', fn);
          }
          return;
        }
      }
    }
    dispatchEvent(event) {
      const st = requireSignal(this, 'AbortSignal.dispatchEvent');
      if (!event || typeof event.type !== 'string') {
        throw new TypeError('AbortSignal.dispatchEvent: event must have a string type');
      }
      if (event.type === 'abort' && typeof st.onabort === 'function') {
        try { st.onabort.call(this, event); } catch (_) {}
      }
      const bucket = st.listeners[event.type];
      if (bucket && bucket.length > 0) {
        const snapshot = bucket.slice();
        for (let i = 0; i < snapshot.length; i++) {
          const entry = snapshot[i];
          if (entry.removed) continue;
          if (entry.once) this.removeEventListener(event.type, entry.listener);
          try {
            if (typeof entry.listener === 'function') {
              entry.listener.call(this, event);
            } else if (typeof entry.listener.handleEvent === 'function') {
              entry.listener.handleEvent(event);
            }
          } catch (_) {}
        }
      }
      return !event.defaultPrevented;
    }
    static abort(reason) {
      const s = new AbortSignalShim(ABORT_SIGNAL_TOKEN);
      const st = abortSignalState.get(s);
      st.aborted = true;
      st.reason = reason !== undefined ? reason : defaultAbortReason();
      return s;
    }
    static any(signals) {
      if (signals == null || typeof signals[Symbol.iterator] !== 'function') {
        throw new TypeError('AbortSignal.any: argument must be iterable');
      }
      const list = [];
      for (const s of signals) {
        if (!abortSignalState.has(s)) {
          throw new TypeError('AbortSignal.any: every element must be an AbortSignal');
        }
        list.push(s);
      }
      for (let i = 0; i < list.length; i++) {
        if (list[i].aborted) return AbortSignalShim.abort(list[i].reason);
      }
      const composite = new AbortSignalShim(ABORT_SIGNAL_TOKEN);
      const cleanups = [];
      const onSourceAbort = (src) => {
        for (let i = 0; i < cleanups.length; i++) cleanups[i]();
        cleanups.length = 0;
        triggerAbort(composite, src.reason);
      };
      for (let i = 0; i < list.length; i++) {
        const src = list[i];
        const handler = () => onSourceAbort(src);
        src.addEventListener('abort', handler, { once: true });
        cleanups.push(() => src.removeEventListener('abort', handler));
      }
      return composite;
    }
  }

  class AbortControllerShim {
    constructor() {
      this._signal = new AbortSignalShim(ABORT_SIGNAL_TOKEN);
    }
    get signal() { return this._signal; }
    abort(reason) {
      triggerAbort(this._signal, arguments.length > 0 ? reason : undefined);
    }
  }
  if (typeof global.AbortSignal === 'undefined') global.AbortSignal = AbortSignalShim;
  if (typeof global.AbortController === 'undefined') global.AbortController = AbortControllerShim;

  // ---- Blob, URL.createObjectURL / URL.revokeObjectURL & Local fetch (blob: / data:) ----
  const blobData = new WeakMap();
  const textEncoderInternal = new TextEncoderShim();
  const textDecoderInternal = new TextDecoderShim();

  function normalizeBlobType(raw) {
    if (raw === undefined || raw === null) return '';
    const s = String(raw);
    for (let i = 0; i < s.length; i++) {
      const c = s.charCodeAt(i);
      if (c < 0x20 || c > 0x7E) return '';
    }
    return s.toLowerCase();
  }

  function requireBlob(self, fnName) {
    const rec = blobData.get(self);
    if (!rec) throw new TypeError(fnName + ': Illegal invocation');
    return rec;
  }

  class BlobShim {
    constructor(blobParts, options) {
      if (options !== undefined && options !== null && typeof options !== 'object') {
        throw new TypeError('Blob: options must be an object');
      }
      const endings = options && options.endings !== undefined ? String(options.endings) : 'transparent';
      if (endings !== 'transparent' && endings !== 'native') {
        throw new TypeError("Blob: invalid endings '" + endings + "'");
      }
      const type = options && options.type !== undefined ? normalizeBlobType(options.type) : '';
      const chunks = [];
      let total = 0;
      if (blobParts !== undefined) {
        if (blobParts === null || typeof blobParts[Symbol.iterator] !== 'function') {
          throw new TypeError('Blob: blobParts must be iterable');
        }
        for (const part of blobParts) {
          let bytes;
          const existing = part && typeof part === 'object' ? blobData.get(part) : null;
          if (existing) {
            bytes = existing.bytes;
          } else if (part instanceof ArrayBuffer) {
            bytes = new Uint8Array(part).slice();
          } else if (typeof SharedArrayBuffer !== 'undefined' && part instanceof SharedArrayBuffer) {
            bytes = new Uint8Array(part).slice();
          } else if (ArrayBuffer.isView(part)) {
            bytes = new Uint8Array(part.buffer, part.byteOffset, part.byteLength).slice();
          } else {
            let s = String(part);
            if (endings === 'native') s = s.replace(/\r\n|\r/g, '\n');
            bytes = textEncoderInternal.encode(s);
          }
          if (bytes.byteLength > 0) {
            chunks.push(bytes);
            total += bytes.byteLength;
          }
        }
      }
      const merged = new Uint8Array(total);
      let off = 0;
      for (let i = 0; i < chunks.length; i++) {
        merged.set(chunks[i], off);
        off += chunks[i].byteLength;
      }
      blobData.set(this, { bytes: merged, type });
    }
    get size() { return requireBlob(this, 'Blob.size').bytes.byteLength; }
    get type() { return requireBlob(this, 'Blob.type').type; }
    slice(start, end, contentType) {
      const rec = requireBlob(this, 'Blob.slice');
      const size = rec.bytes.byteLength;
      const toRel = (v, dflt) => {
        if (v === undefined) return dflt;
        const n = Math.trunc(Number(v)) || 0;
        return n < 0 ? Math.max(size + n, 0) : Math.min(n, size);
      };
      const s = toRel(start, 0);
      const e = toRel(end, size);
      const sliced = e > s ? rec.bytes.slice(s, e) : new Uint8Array(0);
      const next = Object.create(BlobShim.prototype);
      blobData.set(next, { bytes: sliced, type: contentType === undefined ? '' : normalizeBlobType(contentType) });
      return next;
    }
    arrayBuffer() {
      const rec = requireBlob(this, 'Blob.arrayBuffer');
      return Promise.resolve(rec.bytes.slice().buffer);
    }
    bytes() {
      const rec = requireBlob(this, 'Blob.bytes');
      return Promise.resolve(rec.bytes.slice());
    }
    text() {
      const rec = requireBlob(this, 'Blob.text');
      return Promise.resolve(textDecoderInternal.decode(rec.bytes));
    }
  }
  if (typeof global.Blob === 'undefined') global.Blob = BlobShim;

  const MAX_OBJECT_URLS = 256;
  const objectUrls = new Map();
  let nextObjectUrlId = 1;

  function createObjectURL(obj) {
    if (!blobData.has(obj)) {
      throw new TypeError('URL.createObjectURL: argument must be a Blob');
    }
    const url = 'blob:couchkit/' + (nextObjectUrlId++);
    objectUrls.set(url, obj);
    while (objectUrls.size > MAX_OBJECT_URLS) {
      const oldest = objectUrls.keys().next().value;
      objectUrls.delete(oldest);
    }
    return url;
  }

  function revokeObjectURL(url) {
    objectUrls.delete(String(url));
  }

  class URLShim {
    constructor(input, base) {
      let s = String(input);
      if (base !== undefined) {
        const b = base instanceof URLShim ? base : new URLShim(base);
        if (!/^[a-zA-Z][a-zA-Z0-9+.-]*:/.test(s)) {
          if (s.indexOf('//') === 0) {
            s = b.protocol + s;
          } else if (s.indexOf('/') === 0) {
            s = b.origin + s;
          } else {
            const basePath = b.pathname;
            const slash = basePath.lastIndexOf('/');
            const dir = slash >= 0 ? basePath.slice(0, slash + 1) : '/';
            const segs = (dir + s).split('/');
            const resolved = [];
            for (let i = 0; i < segs.length; i++) {
              const seg = segs[i];
              if (seg === '.' || (seg === '' && i > 0 && i < segs.length - 1)) continue;
              if (seg === '..') { if (resolved.length > 1) resolved.pop(); }
              else resolved.push(seg);
            }
            s = (b.origin !== 'null' ? b.origin : b.protocol) + (resolved.join('/') || '/');
          }
        }
      }
      const schemeMatch = /^([a-zA-Z][a-zA-Z0-9+.-]*):(.*)$/s.exec(s);
      if (!schemeMatch) throw new TypeError("Invalid URL: '" + s + "'");
      const protocol = schemeMatch[1].toLowerCase() + ':';
      let rest = schemeMatch[2];
      let hash = '';
      const hashIdx = rest.indexOf('#');
      if (hashIdx >= 0) { hash = rest.slice(hashIdx); rest = rest.slice(0, hashIdx); }
      let search = '';
      const queryIdx = rest.indexOf('?');
      if (queryIdx >= 0) { search = rest.slice(queryIdx); rest = rest.slice(0, queryIdx); }
      let hostname = '', port = '', host = '', pathname = rest, origin = 'null';
      if (rest.indexOf('//') === 0) {
        const afterSlash = rest.slice(2);
        const pathIdx = afterSlash.indexOf('/');
        const authority = pathIdx >= 0 ? afterSlash.slice(0, pathIdx) : afterSlash;
        pathname = pathIdx >= 0 ? afterSlash.slice(pathIdx) : '/';
        const atIdx = authority.lastIndexOf('@');
        const hostPort = atIdx >= 0 ? authority.slice(atIdx + 1) : authority;
        const hpMatch = /^(\[[0-9a-fA-F:]+\]|[^:\[\]]*)(?::(\d*))?$/.exec(hostPort);
        if (!hpMatch) throw new TypeError("Invalid URL: '" + s + "'");
        hostname = hpMatch[1].toLowerCase();
        port = hpMatch[2] || '';
        host = port ? hostname + ':' + port : hostname;
        if (protocol === 'http:' || protocol === 'https:' || protocol === 'ws:' || protocol === 'wss:') {
          origin = protocol + '//' + host;
        }
        this.href = protocol + '//' + authority + pathname + search + hash;
      } else {
        this.href = protocol + pathname + search + hash;
      }
      this.protocol = protocol;
      this.origin = origin;
      this.host = host;
      this.hostname = hostname;
      this.port = port;
      this.pathname = pathname;
      this.search = search;
      this.hash = hash;
    }
    toString() { return this.href; }
    toJSON() { return this.href; }
  }
  if (typeof global.URL !== 'function') {
    global.URL = URLShim;
  }
  if (typeof global.URL.createObjectURL !== 'function') {
    global.URL.createObjectURL = createObjectURL;
  }
  if (typeof global.URL.revokeObjectURL !== 'function') {
    global.URL.revokeObjectURL = revokeObjectURL;
  }

  const B64_ALPHA = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/';
  function encodeBase64Bytes(bytes) {
    if (typeof global.btoa === 'function') {
      let bin = '';
      for (let i = 0; i < bytes.length; i += 4096) {
        bin += String.fromCharCode.apply(null, bytes.subarray(i, Math.min(bytes.length, i + 4096)));
      }
      return global.btoa(bin);
    }
    let out = '';
    for (let i = 0; i < bytes.length; i += 3) {
      const a = bytes[i];
      const b = i + 1 < bytes.length ? bytes[i + 1] : 0;
      const c = i + 2 < bytes.length ? bytes[i + 2] : 0;
      const n = (a << 16) | (b << 8) | c;
      out += B64_ALPHA[(n >> 18) & 63] + B64_ALPHA[(n >> 12) & 63] +
        (i + 1 < bytes.length ? B64_ALPHA[(n >> 6) & 63] : '=') +
        (i + 2 < bytes.length ? B64_ALPHA[n & 63] : '=');
    }
    return out;
  }

  function decodeBase64ToBytes(str) {
    const clean = str.replace(/[\t\n\f\r ]+/g, '');
    if (typeof global.atob === 'function') {
      const bin = global.atob(clean);
      const out = new Uint8Array(bin.length);
      for (let i = 0; i < bin.length; i++) out[i] = bin.charCodeAt(i);
      return out;
    }
    const stripped = clean.replace(/=+$/, '');
    if (stripped.length % 4 === 1) throw new TypeError('Invalid base64 data');
    const padded = stripped + '==='.slice(0, (4 - (stripped.length % 4)) % 4);
    const len = padded.length;
    const pad = padded.endsWith('==') ? 2 : padded.endsWith('=') ? 1 : 0;
    const out = new Uint8Array((len * 3) / 4 - pad);
    let pos = 0;
    for (let i = 0; i < len; i += 4) {
      const a = B64_ALPHA.indexOf(padded[i]);
      const b = B64_ALPHA.indexOf(padded[i + 1]);
      const c = padded[i + 2] === '=' ? 0 : B64_ALPHA.indexOf(padded[i + 2]);
      const d = padded[i + 3] === '=' ? 0 : B64_ALPHA.indexOf(padded[i + 3]);
      if (a < 0 || b < 0 || c < 0 || d < 0) throw new TypeError('Invalid base64 data');
      const n = (a << 18) | (b << 12) | (c << 6) | d;
      out[pos++] = (n >> 16) & 255;
      if (padded[i + 2] !== '=') out[pos++] = (n >> 8) & 255;
      if (padded[i + 3] !== '=') out[pos++] = n & 255;
    }
    return out;
  }

  function bytesToDataUrl(bytes, mime) {
    return 'data:' + (mime || 'application/octet-stream') + ';base64,' + encodeBase64Bytes(bytes);
  }

  function loadImageFromBlob(cacheKey, blob, raw) {
    const rec = blobData.get(blob);
    if (!rec || rec.bytes.byteLength === 0) return null;
    if (typeof bridge.__CK_C_LOAD_IMAGE_BYTES === 'function') {
      return loadImageFromBytes(cacheKey, rec.bytes, raw);
    }
    return loadImageFromDataUrl(bytesToDataUrl(rec.bytes, rec.type), raw);
  }

  function hexDigitValue(b) {
    if (b >= 0x30 && b <= 0x39) return b - 0x30;
    if (b >= 0x41 && b <= 0x46) return b - 0x37;
    if (b >= 0x61 && b <= 0x66) return b - 0x57;
    return -1;
  }

  function percentDecodeStringToBytes(str) {
    const utf8 = textEncoderInternal.encode(str);
    const out = new Uint8Array(utf8.length);
    let pos = 0;
    for (let i = 0; i < utf8.length; i++) {
      if (utf8[i] === 0x25 && i + 2 < utf8.length) {
        const hi = hexDigitValue(utf8[i + 1]);
        const lo = hexDigitValue(utf8[i + 2]);
        if (hi >= 0 && lo >= 0) {
          out[pos++] = (hi << 4) | lo;
          i += 2;
          continue;
        }
      }
      out[pos++] = utf8[i];
    }
    return pos === out.length ? out : out.subarray(0, pos);
  }

  function decodeDataUrlToBlob(url) {
    const comma = url.indexOf(',');
    if (comma < 0) throw new TypeError('Failed to fetch: malformed data URL');
    const meta = url.slice(5, comma);
    const body = url.slice(comma + 1);
    const isBase64 = /;base64$/i.test(meta);
    const mediaRaw = isBase64 ? meta.slice(0, -7) : meta;
    const semi = mediaRaw.indexOf(';');
    const mime = (semi >= 0 ? mediaRaw.slice(0, semi) : mediaRaw).trim() || 'text/plain';
    let bytes = percentDecodeStringToBytes(body);
    if (isBase64) {
      let ascii = '';
      for (let i = 0; i < bytes.length; i += 4096) {
        ascii += String.fromCharCode.apply(null, bytes.subarray(i, Math.min(bytes.length, i + 4096)));
      }
      bytes = decodeBase64ToBytes(ascii);
    }
    return new BlobShim([bytes], { type: mime });
  }

  function signalAbortReason(signal) {
    return signal.reason !== undefined ? signal.reason : defaultAbortReason();
  }

  function makeFetchResponse(url, blob, signal) {
    const contentType = blob.type || 'application/octet-stream';
    const headers = {
      get(name) { return String(name).toLowerCase() === 'content-type' ? contentType : null; },
      has(name) { return String(name).toLowerCase() === 'content-type'; },
    };
    const res = {
      ok: true,
      status: 200,
      statusText: 'OK',
      type: 'basic',
      url,
      headers,
      bodyUsed: false,
      blob() {
        return readBody(() => blob);
      },
      arrayBuffer() {
        return readBody(() => blob.arrayBuffer());
      },
      bytes() {
        return readBody(() => blob.bytes());
      },
      text() {
        return readBody(() => blob.text());
      },
      json() {
        return readBody(() => blob.text().then((txt) => {
          if (signal && signal.aborted) throw signalAbortReason(signal);
          return JSON.parse(txt);
        }));
      },
      clone() {
        if (res.bodyUsed) {
          throw new TypeError("Failed to execute 'clone' on 'Response': Response body is already used");
        }
        return makeFetchResponse(url, blob, signal);
      },
    };
    function readBody(fn) {
      if (res.bodyUsed) {
        return Promise.reject(new TypeError('Body has already been consumed'));
      }
      res.bodyUsed = true;
      if (signal && signal.aborted) {
        return Promise.reject(signalAbortReason(signal));
      }
      return Promise.resolve().then(() => {
        if (signal && signal.aborted) throw signalAbortReason(signal);
        return fn();
      }).then((val) => {
        if (signal && signal.aborted) throw signalAbortReason(signal);
        return val;
      }, (err) => {
        if (signal && signal.aborted) throw signalAbortReason(signal);
        throw err;
      });
    }
    return res;
  }

  // Local fetch for in-memory `blob:` and `data:` URLs (used by Three.js's ImageBitmapLoader).
  // Network URLs reject: the TV runtime does not perform outbound HTTP requests.
  function localFetch(input, init) {
    const signal = init && typeof init === 'object' ? init.signal : undefined;
    if (signal && signal.aborted) {
      return Promise.reject(signalAbortReason(signal));
    }
    let url;
    if (input && typeof input === 'object' && typeof input.url === 'string') url = input.url;
    else url = String(input);
    let blob = null;
    let err = null;
    if (url.indexOf('blob:') === 0) {
      blob = objectUrls.get(url) || null;
      if (!blob) err = new TypeError('Failed to fetch: unknown or revoked blob URL');
    } else if (url.indexOf('data:') === 0) {
      try {
        blob = decodeDataUrlToBlob(url);
      } catch (e) {
        err = e;
      }
    } else {
      err = new TypeError('fetch: only blob: and data: URLs are supported on the TV runtime');
    }
    return Promise.resolve().then(() => {
      if (signal && signal.aborted) throw signalAbortReason(signal);
      if (err) throw err;
      return makeFetchResponse(url, blob, signal);
    });
  }
  if (typeof global.fetch === 'undefined') global.fetch = localFetch;

  // ---- HTMLImageElement (`new Image()`) ----
  // Browser-shaped Image: assigning `src` loads the backing bitmap through CouchKit.loadImage (which handles
  // `data:` URLs and bundled asset names). `__CK_C_LOAD_IMAGE` is synchronous here, so dimensions and the
  // underlying native id (`__imgId`) land before the setter returns — `drawImage(img)` works right away —
  // while `onload` / `onerror` fire on a microtask, as in a browser, so `img.src = x; img.onload = fn` also
  // works in either order.
  // Only elements this constructor made can load an image, as in the DOM, so an object derived from an image
  // (for example with Object.create) never becomes a drawable source.
  const imageElements = new WeakSet();
  const imageDims = new WeakMap();
  class HTMLImageElementShim {
    constructor(width, height) {
      const w = width | 0 || 0, h = height | 0 || 0;
      this._src = '';
      this.width = w;
      this.height = h;
      imageDims.set(this, { w, h });
      this.naturalWidth = 0;
      this.naturalHeight = 0;
      this.complete = false;
      this.onload = null;
      this.onerror = null;
      this._image = null;
      this._blob = null;
      this.__needsRaw = false;
      this._listeners = { load: [], error: [] };
      imageElements.add(this);
      bindElementSource(this);
    }
    // Native id of the pixels decoded without colorspace conversion (WebGL uploads with
    // UNPACK_COLORSPACE_CONVERSION_WEBGL = NONE); the converted pixels when the two are the same.
    // Looked up in the image cache on every call (not kept here): the cache may have evicted and freed it.
    __rawImgId() {
      if (!this.__imgId || !this.__needsRaw) return this.__imgId;
      const raw = this._blob
        ? loadImageFromBlob(this._src, this._blob, true)
        : loadImageFromDataUrl(this._src, true);
      const same = raw && raw._id && raw.width === this.naturalWidth && raw.height === this.naturalHeight;
      return same ? raw._id : this.__imgId;
    }
    addEventListener(type, fn) {
      if (typeof fn !== 'function') return;
      const bucket = this._listeners[type];
      if (bucket) bucket.push(fn);
    }
    removeEventListener(type, fn) {
      const bucket = this._listeners[type];
      if (!bucket) return;
      const i = bucket.indexOf(fn);
      if (i >= 0) bucket.splice(i, 1);
    }
    _dispatch(type) {
      const ev = { type, target: this, currentTarget: this };
      const handler = type === 'load' ? this.onload : this.onerror;
      try { if (typeof handler === 'function') handler.call(this, ev); } catch (_) {}
      const bucket = this._listeners[type];
      if (!bucket) return;
      const snapshot = bucket.slice();
      for (let i = 0; i < snapshot.length; i++) {
        try { snapshot[i].call(this, ev); } catch (_) {}
      }
    }
    get __imgId() { return this._image ? this._image._id : 0; }
    get src() { return this._src; }
    set src(v) {
      if (!imageElements.has(this)) throw new TypeError('Illegal invocation');
      const value = v == null ? '' : String(v);
      this._src = value;
      this._blob = null;
      this.__needsRaw = false;
      sources.delete(this);
      // An empty src resets the image, as browsers do; neither event fires.
      if (value === '') {
        this._image = null;
        linkElementSource(this, null);
        this.naturalWidth = 0;
        this.naturalHeight = 0;
        this.complete = false;
        return;
      }
      let img = null;
      let loadedBlob = null;
      if (value.indexOf('blob:') === 0) {
        const blob = objectUrls.get(value);
        if (blob) {
          img = loadImageFromBlob(value, blob, false);
          if (img && img._id) loadedBlob = blob;
        }
      } else if (value.indexOf('data:') === 0) {
        img = loadImageFromDataUrl(value);
      } else {
        img = CouchKit.loadImage(value);
      }
      if (img && img._id) {
        this._image = img;
        this._blob = loadedBlob;
        this.__needsRaw = !!img.needsRaw;
        const token = sources.get(img);
        const dims = imageDims.get(this);
        if (token) {
          const owner = this;
          sources.set(this, { get id() { return sources.get(owner) === this ? token.id : 0; }, dims });
        }
        linkElementSource(this, img);
        this.naturalWidth = img.width;
        this.naturalHeight = img.height;
        if (dims) {
          if (!dims.w) dims.w = img.width;
          if (!dims.h) dims.h = img.height;
        }
        if (!this.width) this.width = img.width;
        if (!this.height) this.height = img.height;
        this.complete = true;
        Promise.resolve().then(() => this._dispatch('load'));
      } else {
        this._image = null;
        linkElementSource(this, null);
        this.naturalWidth = 0;
        this.naturalHeight = 0;
        this.complete = true;
        Promise.resolve().then(() => this._dispatch('error'));
      }
    }
  }
  if (typeof global.HTMLImageElement === 'undefined') global.HTMLImageElement = HTMLImageElementShim;
  if (typeof global.Image === 'undefined') global.Image = HTMLImageElementShim;

  function currentCanvasGen() {
    return typeof bridge.__CK_C_GEN === 'function' ? bridge.__CK_C_GEN() : 0;
  }

  function createMainCanvas() {
    const c = new CanvasElementShim(true);
    c.width = 1280;
    c.height = 720;
    return c;
  }

  let mainCanvasGen = currentCanvasGen();
  let mainCanvas = createMainCanvas();
  let devErrorCanvas = null;
  let devErrorCanvasGen = mainCanvasGen;

  function getMainCanvas() {
    const gen = currentCanvasGen();
    if (gen !== mainCanvasGen) {
      mainCanvasGen = gen;
      mainCanvas = createMainCanvas();
      devErrorCanvas = null;
      devErrorCanvasGen = gen;
    }
    return mainCanvas;
  }

  // ---- ImageBitmap / createImageBitmap ----
  // An ImageBitmap owns an offscreen canvas (`_id`, so drawImage and createPattern take it directly). Its
  // orientation and alpha are fixed when it is made, from the createImageBitmap options; WebGL uploads ignore
  // UNPACK_FLIP_Y / PREMULTIPLY_ALPHA / COLORSPACE_CONVERSION for it, as the WebGL spec says.
  const IMAGE_BITMAP_KEY = {};
  const MAX_BITMAP_SIDE = 16384;
  const MAX_BITMAP_BYTES = 256 * 1024 * 1024;
  // Each bitmap keeps its pixel canvas for its whole life, closed or not, so its source slot is never reused.
  const bitmapCanvases = new WeakMap();
  class ImageBitmapShim {
    constructor(key, canvas, premultiplied) {
      if (key !== IMAGE_BITMAP_KEY) throw new TypeError('Illegal constructor');
      this._id = canvas._id;
      this._width = canvas.width;
      this._height = canvas.height;
      this.__premultiplied = premultiplied;
      bitmapCanvases.set(this, canvas);
      bindBitmapSource(this, canvas);
    }
    get width() { return this._width; }
    get height() { return this._height; }
    // Emptying the canvas frees its pixels and revokes the bitmap for live draws and recorded draw lists.
    close() {
      const canvas = bitmapCanvases.get(this);
      if (canvas && canvas._id) {
        canvas.width = 0;
        canvas.height = 0;
      }
      this._id = 0;
      this._width = 0;
      this._height = 0;
    }
  }

  function bitmapSource(image, rawColors) {
    if (image instanceof ImageBitmapShim) {
      if (!image._id) throw domError('InvalidStateError', 'createImageBitmap: the ImageBitmap is closed');
      return { id: image._id, width: image._width, height: image._height };
    }
    if (image instanceof HTMLImageElementShim) {
      if (!image.__imgId) throw domError('InvalidStateError', 'createImageBitmap: the image is not loaded');
      return { id: rawColors ? image.__rawImgId() : image.__imgId, width: image.naturalWidth, height: image.naturalHeight };
    }
    if (image instanceof CanvasElementShim) return { id: image._id, width: image.width, height: image.height };
    if (blobData.has(image)) {
      const rec = blobData.get(image);
      if (!rec || rec.bytes.byteLength === 0) {
        throw domError('InvalidStateError', 'createImageBitmap: the Blob could not be decoded');
      }
      let meta = null;
      if (typeof bridge.__CK_C_LOAD_IMAGE_BYTES === 'function') {
        meta = bridge.__CK_C_LOAD_IMAGE_BYTES(rec.bytes, !!rawColors);
      } else if (typeof bridge.__CK_C_LOAD_IMAGE === 'function') {
        meta = bridge.__CK_C_LOAD_IMAGE(bytesToDataUrl(rec.bytes, rec.type), !!rawColors);
      }
      if (!meta || meta.length < 3 || !meta[0]) {
        throw domError('InvalidStateError', 'createImageBitmap: the Blob could not be decoded');
      }
      return { id: meta[0], width: meta[1] | 0, height: meta[2] | 0, temporary: true };
    }
    if (image && typeof image === 'object' && (image.data instanceof Uint8ClampedArray || image.data instanceof Uint8Array) &&
        Number.isInteger(image.width) && Number.isInteger(image.height) && image.width >= 0 && image.height >= 0) {
      if (image.data.byteLength < image.width * image.height * 4) throw new TypeError('createImageBitmap: ImageData data is too short');
      if (image.width === 0 || image.height === 0) return { id: 0, width: 0, height: 0 };
      if (image.width > MAX_BITMAP_SIDE || image.height > MAX_BITMAP_SIDE || image.width * image.height * 4 > MAX_BITMAP_BYTES) {
        throw domError('InvalidStateError', 'createImageBitmap: ImageData exceeds the maximum supported dimensions');
      }
      const c = new CanvasElementShim(false);
      if (!c._id) throw domError('InvalidStateError', 'createImageBitmap: offscreen canvas limit reached');
      try {
        c.width = image.width;
        c.height = image.height;
        if (!c._id || !(c.width > 0 && c.height > 0)) {
          throw domError('InvalidStateError', 'createImageBitmap: offscreen canvas limit reached');
        }
        if (typeof bridge.__CK_C_SIZE === 'function') {
          const actual = bridge.__CK_C_SIZE(c._id);
          if (!actual || actual[0] !== image.width || actual[1] !== image.height) {
            throw domError('InvalidStateError', 'createImageBitmap: failed to allocate canvas backing store');
          }
        }
        c.getContext('2d').putImageData(image, 0, 0);
      } catch (e) {
        c.width = 0;
        c.height = 0;
        throw e;
      }
      return { id: c._id, width: c.width, height: c.height, temporary: true };
    }
    throw new TypeError('createImageBitmap: the source is not an image, canvas, Blob, ImageBitmap or ImageData');
  }

  // Note: bitmaps live in CouchKit canvases, which store premultiplied pixels, so a `premultiplyAlpha: 'none'`
  // bitmap made from ImageData loses the colour of fully transparent pixels.
  function createImageBitmap(image, sx, sy, sw, sh, options) {
    let src = null;
    let out = null;
    try {
      const cropped = arguments.length >= 5;
      if (!cropped) options = sx;
      // Read every option once, up front: getters run before anything is allocated.
      const o = options && typeof options === 'object' ? options : {};
      const opts = { imageOrientation: o.imageOrientation, premultiplyAlpha: o.premultiplyAlpha,
        colorSpaceConversion: o.colorSpaceConversion, resizeWidth: o.resizeWidth, resizeHeight: o.resizeHeight };
      let x = 0, y = 0, w = 0, h = 0;
      if (cropped) {
        // `long` arguments: ToInt32 (non-finite values become 0).
        x = (+sx) | 0; y = (+sy) | 0; w = (+sw) | 0; h = (+sh) | 0;
        if (w === 0 || h === 0) throw new RangeError('createImageBitmap: the source width and height must not be 0');
        if (w < 0) { x += w; w = -w; }
        if (h < 0) { y += h; h = -h; }
      }
      // resizeWidth / resizeHeight are [EnforceRange] unsigned longs: non-finite or out of range is a TypeError,
      // 0 an InvalidStateError. Sides past MAX_BITMAP_SIDE or buffers past MAX_BITMAP_BYTES cannot be allocated.
      const enforce = (v) => {
        if (v === undefined) return undefined;
        const n = +v;
        if (!Number.isFinite(n)) throw new TypeError('createImageBitmap: resizeWidth / resizeHeight must be finite');
        const t = Math.trunc(n);  // [EnforceRange]: truncate, then range-check
        if (t < 0 || t > 4294967295) throw new TypeError('createImageBitmap: resizeWidth / resizeHeight out of range');
        return t;
      };
      const rw = enforce(opts.resizeWidth), rh = enforce(opts.resizeHeight);
      if (rw === 0 || rh === 0) throw domError('InvalidStateError', 'createImageBitmap: resizeWidth and resizeHeight must be positive');
      src = bitmapSource(image, opts.colorSpaceConversion === 'none');
      if (!src.id || !(src.width > 0 && src.height > 0)) throw domError('InvalidStateError', 'createImageBitmap: the source has no pixels');
      if (!cropped) { w = src.width; h = src.height; }
      const outW = rw !== undefined ? rw : rh !== undefined ? Math.max(1, Math.ceil(w * rh / h)) : w;
      const outH = rh !== undefined ? rh : rw !== undefined ? Math.max(1, Math.ceil(h * rw / w)) : h;
      if (outW > MAX_BITMAP_SIDE || outH > MAX_BITMAP_SIDE || outW * outH * 4 > MAX_BITMAP_BYTES) {
        throw domError('InvalidStateError', 'createImageBitmap: the bitmap exceeds the maximum supported dimensions');
      }
      out = new CanvasElementShim(false);
      if (!out._id) throw domError('InvalidStateError', 'createImageBitmap: offscreen canvas limit reached');
      out.width = outW;
      out.height = outH;
      if (!out._id || !(out.width > 0 && out.height > 0)) {
        throw domError('InvalidStateError', 'createImageBitmap: offscreen canvas limit reached');
      }
      if (typeof bridge.__CK_C_SIZE === 'function') {
        const actual = bridge.__CK_C_SIZE(out._id);
        if (!actual || actual[0] !== outW || actual[1] !== outH) {
          throw domError('InvalidStateError', 'createImageBitmap: failed to allocate bitmap backing store');
        }
      }
      // Only the part of the crop rectangle inside the source is drawn; the rest stays transparent black.
      const ix0 = Math.max(x, 0), iy0 = Math.max(y, 0);
      const ix1 = Math.min(x + w, src.width), iy1 = Math.min(y + h, src.height);
      if (ix1 > ix0 && iy1 > iy0) {
        const g = out.getContext('2d');
        if (opts.imageOrientation === 'flipY') { g.translate(0, outH); g.scale(1, -1); }
        const kx = outW / w, ky = outH / h;
        global.__CK_C_DRAW_IMG(out._id, src.id, ix0, iy0, ix1 - ix0, iy1 - iy0,
          (ix0 - x) * kx, (iy0 - y) * ky, (ix1 - ix0) * kx, (iy1 - iy0) * ky);
      }
      const bmp = new ImageBitmapShim(IMAGE_BITMAP_KEY, out, opts.premultiplyAlpha === 'premultiply');
      out = null;
      return Promise.resolve(bmp);
    } catch (e) {
      if (out) {
        out.width = 0;
        out.height = 0;
      }
      return Promise.reject(e);
    } finally {
      if (src && src.temporary) global.__CK_C_RESIZE(src.id, 0, 0);
    }
  }
  if (typeof global.ImageBitmap === 'undefined') global.ImageBitmap = ImageBitmapShim;
  if (typeof global.createImageBitmap === 'undefined') global.createImageBitmap = createImageBitmap;

  // ---- Timers ----
  // Timers have frame precision: due callbacks run at the start of each host tick, before requestAnimationFrame
  // callbacks. Their clock stops between `pagehide` and `pageshow`.
  function createTimerQueue(now) {
    const pending = new Map();
    let nextId = 1;
    let hiddenMs = 0;
    let pausedAt = null;
    const clock = () => (pausedAt === null ? now() : pausedAt) - hiddenMs;
    return {
      add(api, fn, delay, args, repeats) {
        if (typeof fn !== 'function') throw new TypeError(api + ': the first argument must be a function.');
        const ms = Number(delay);
        const wait = ms > 0 && Number.isFinite(ms) ? ms : 0;
        const id = nextId++;
        pending.set(id, { id, fn, args, due: clock() + wait, every: repeats ? wait : null });
        return id;
      },
      remove(id) { pending.delete(id); },
      pause() { if (pausedAt === null) pausedAt = now(); },
      resume() {
        if (pausedAt === null) return;
        hiddenMs += now() - pausedAt;
        pausedAt = null;
      },
      // Returns what the callbacks threw. A timer added by a callback waits for the next tick.
      runDue() {
        const errors = [];
        if (pending.size === 0) return errors;
        const t = clock();
        const due = Array.from(pending.values()).filter((timer) => timer.due <= t);
        due.sort((a, b) => a.due - b.due || a.id - b.id);
        for (let i = 0; i < due.length; i++) {
          const timer = due[i];
          if (pending.get(timer.id) !== timer) continue;
          if (timer.every === null) {
            pending.delete(timer.id);
          } else {
            // Keep the phase, but skip the runs missed during a long frame.
            timer.due += timer.every;
            if (timer.due <= t) timer.due = t + timer.every;
          }
          try {
            timer.fn(...timer.args);
          } catch (e) {
            errors.push(e);
          }
        }
        return errors;
      },
    };
  }

  // ---- Browser APIs that Apple TV does not have ----
  [
    ['Audio', 'Use CouchKit.playSound(name) or CouchKit.playMusic(name).'],
    ['AudioContext', 'Use CouchKit.playTone(), CouchKit.playNoise() or CouchKit.playFoley().'],
    ['WebSocket', 'Use CouchKit.onPadMessage() and CouchKit.sendToPad() to talk to phones.'],
    ['XMLHttpRequest', 'Use CouchKit.loadText(name) to read a file that ships with the game.'],
  ].forEach(([name, replacement]) => {
    if (typeof global[name] !== 'undefined') return;
    global[name] = function () {
      throw new Error(name + " isn't available on Apple TV. " + replacement);
    };
  });

  // ---- Events & rAF ----
  const timers = createTimerQueue(__now);
  const listeners = Object.create(null);
  function addEventListener(type, fn) {
    if (!listeners[type]) listeners[type] = [];
    listeners[type].push(fn);
  }
  function removeEventListener(type, fn) {
    const arr = listeners[type];
    if (!arr) return;
    const i = arr.indexOf(fn);
    if (i >= 0) arr.splice(i, 1);
  }
  function dispatchEvent(type, payload) {
    if (type === 'pagehide') timers.pause();
    else if (type === 'pageshow') timers.resume();
    const arr = listeners[type];
    if (!arr) return;
    const ev = payload && typeof payload === 'object' ? payload : { type };
    for (let i = 0; i < arr.length; i++) arr[i](ev);
  }
  global.__CK_DISPATCH = drawBatching
    ? function (type, payload) { try { dispatchEvent(type, payload); } finally { flushPaths(); } }
    : dispatchEvent;
  // Hosts call this before they read canvas pixels outside a native canvas call.
  if (drawBatching) global.__CK_FLUSH_DRAWS = flushPaths;

  let rafNextId = 1;
  let rafQueue = [];
  global.requestAnimationFrame = function (cb) {
    const id = rafNextId++;
    rafQueue.push({ id, cb });
    return id;
  };
  global.cancelAnimationFrame = function (id) {
    rafQueue = rafQueue.filter((item) => item.id !== id);
  };
  if (typeof global.setTimeout !== 'function') {
    global.setTimeout = (fn, delay, ...args) => timers.add('setTimeout', fn, delay, args, false);
    global.setInterval = (fn, delay, ...args) => timers.add('setInterval', fn, delay, args, true);
    global.clearTimeout = global.clearInterval = (id) => { timers.remove(id); };
  }

  const tick = function (nowMs) {
    const errors = timers.runDue();
    try {
      runFrame(nowMs);
    } catch (e) {
      errors.push(e);
    }
    if (errors.length === 0) return;
    // The host reports one exception per tick, so the rest go to the log.
    for (let i = 1; i < errors.length; i++) global.console.error('Uncaught', errors[i]);
    throw errors[0];
  };
  function runFrame(nowMs) {
    if (typeof global.__CK_GET_CONFIG === 'function' &&
        (lastPadLayoutJSON !== null || inlineBroadcastLayoutJSON !== null || Object.keys(inlineLayoutsBySlot).length)) {
      currentTransportConfig();
      if (needsLayoutValidation) {
        revalidateRetainedLayouts();
      }
    }
    const current = rafQueue;
    rafQueue = [];
    for (let i = 0; i < current.length; i++) {
      current[i].cb(nowMs);
    }
    if (hasDeveloperErrors()) {
      const mc = getMainCanvas();
      const gen = currentCanvasGen();
      if (!devErrorCanvas || devErrorCanvasGen !== gen ||
          devErrorCanvas.width !== (mc.width || 1280) || devErrorCanvas.height !== (mc.height || 720)) {
        syncDeveloperErrorOverlay();
      }
    }
  }
  global.__CK_TICK = drawBatching ? function (nowMs) { try { tick(nowMs); } finally { flushPaths(); } } : tick;

  // ---- Storage ----
  const memStore = Object.create(null);
  global.localStorage = {
    getItem(k) {
      if (typeof global.__CK_STORAGE_GET === 'function') {
        const v = global.__CK_STORAGE_GET(String(k));
        return v === undefined || v === null ? null : String(v);
      }
      return k in memStore ? memStore[k] : null;
    },
    setItem(k, v) {
      const s = String(v);
      memStore[k] = s;
      if (typeof global.__CK_STORAGE_SET === 'function') global.__CK_STORAGE_SET(String(k), s);
    },
    removeItem(k) {
      delete memStore[k];
      if (typeof global.__CK_STORAGE_REMOVE === 'function') global.__CK_STORAGE_REMOVE(String(k));
    },
  };

  // ---- Gamepads (MAX_PADS x 23 Float64Array) ----
  const VALID_FAMILIES = Object.create(null);
  ['dualsense', 'dualshock', 'xbox', 'switch', 'siri_remote', 'keyboard', 'generic'].forEach((f) => {
    VALID_FAMILIES[f] = true;
  });

  function parseUsbIds(s) {
    const vm = /(?:^|[ \t\r\n(,;])vendor:[ \t\r\n]*(?:0x)?([0-9a-f]{1,4})(?=$|[ \t\r\n),;-])/.exec(s);
    const pm = /(?:^|[ \t\r\n(,;])product:[ \t\r\n]*(?:0x)?([0-9a-f]{1,4})(?=$|[ \t\r\n),;-])/.exec(s);
    if (vm || pm) {
      return {
        vid: vm ? parseInt(vm[1], 16) : -1,
        pid: pm ? parseInt(pm[1], 16) : -1,
      };
    }
    const hm = /(?:^|[ \t\r\n(])([0-9a-f]{3,4})-([0-9a-f]{3,4})(?=$|[ \t\r\n)-])/.exec(s);
    if (hm) {
      return {
        vid: parseInt(hm[1], 16),
        pid: parseInt(hm[2], 16),
      };
    }
    return { vid: -1, pid: -1 };
  }

  function classifyControllerFamily(id, isMicroGamepad, remote) {
    if (remote) return 'generic';
    if (isMicroGamepad) return 'siri_remote';
    const s = typeof id === 'string' ? id.trim().toLowerCase() : '';
    const usb = parseUsbIds(s);
    if (
      s.indexOf('dualsense') >= 0 ||
      s.indexOf('dual sense') >= 0 ||
      /(?:^|[^a-z0-9])(?:ps5|playstation\s*(?:\(r\)|®)?\s*5)(?![a-z0-9])/.test(s) ||
      (usb.vid === 0x054c && (usb.pid === 0x0ce6 || usb.pid === 0x0df2))
    ) {
      return 'dualsense';
    }
    if (
      s.indexOf('dualshock') >= 0 ||
      s.indexOf('dual shock') >= 0 ||
      /(?:^|[^a-z0-9])ps[34](?![a-z0-9])/.test(s) ||
      s.indexOf('playstation') >= 0 ||
      s.indexOf('sony') >= 0 ||
      usb.vid === 0x054c
    ) {
      return 'dualshock';
    }
    if (
      s.indexOf('xbox') >= 0 ||
      s.indexOf('x-box') >= 0 ||
      s.indexOf('xinput') >= 0 ||
      usb.vid === 0x045e
    ) {
      return 'xbox';
    }
    if (
      s.indexOf('nintendo') >= 0 ||
      s.indexOf('switch') >= 0 ||
      s.indexOf('joy-con') >= 0 ||
      s.indexOf('joycon') >= 0 ||
      s.indexOf('pro controller') >= 0 ||
      usb.vid === 0x057e
    ) {
      return 'switch';
    }
    if (
      /(?:^|[^a-z0-9])siri(?![a-z0-9])/.test(s) ||
      s.indexOf('apple tv remote') >= 0 ||
      s.indexOf('apple remote') >= 0 ||
      s.indexOf('tv remote') >= 0 ||
      s.indexOf('control center remote') >= 0 ||
      s.indexOf('microgamepad') >= 0
    ) {
      return 'siri_remote';
    }
    if (s.indexOf('keyboard') >= 0) {
      return 'keyboard';
    }
    return 'generic';
  }

  function resolveControllerFamily(explicitFamily, id, isMicroGamepad, remote) {
    if (remote) return 'generic';
    if (isMicroGamepad) return 'siri_remote';
    if (typeof explicitFamily === 'string' && VALID_FAMILIES[explicitFamily]) {
      return explicitFamily;
    }
    return classifyControllerFamily(id, false, false);
  }

  const MAX_PADS = Math.max(1, Math.min(16, (typeof global.__CK_MAX_PADS === 'function' ? (global.__CK_MAX_PADS() | 0) : 4) || 4));
  const PAD_STRIDE = 23;
  const padBuf = new Float64Array(MAX_PADS * PAD_STRIDE);
  let lastMetaVersion = -1;
  let padMeta = Array.from({ length: MAX_PADS }, () => (
    { id: '', mapping: 'standard', remote: false, isMicroGamepad: false, style: 'xbox' }
  ));
  const padObjects = Array.from({ length: MAX_PADS }, () => ({
    connected: false,
    index: -1,
    id: '',
    mapping: 'standard',
    remote: false,
    isMicroGamepad: false,
    style: 'xbox',
    family: 'generic',
    axes: [0, 0, 0, 0],
    buttons: Array.from({ length: 17 }, () => ({ pressed: false, value: 0 })),
  }));

  global.navigator = {
    getGamepads() {
      if (typeof global.__CK_POLL_PADS !== 'function') return new Array(MAX_PADS).fill(null);
      const ver = global.__CK_POLL_PADS(padBuf);
      if (ver !== lastMetaVersion && typeof global.__CK_GET_PAD_META === 'function') {
        lastMetaVersion = ver;
        const m = global.__CK_GET_PAD_META();
        if (Array.isArray(m)) padMeta = m;
      }
      const out = new Array(MAX_PADS).fill(null);
      for (let s = 0; s < MAX_PADS; s++) {
        const base = s * PAD_STRIDE;
        if (padBuf[base] > 0.5) {
          const gp = padObjects[s];
          const meta = padMeta[s] || {};
          gp.connected = true;
          gp.index = padBuf[base + 1] | 0;
          gp.id = meta.id || ('Controller ' + (s + 1));
          gp.mapping = meta.mapping || 'standard';
          gp.remote = !!meta.remote;
          gp.isMicroGamepad = !!meta.isMicroGamepad;
          gp.style = meta.style || (gp.remote ? 'phone' : gp.isMicroGamepad ? 'siri' : 'xbox');
          gp.family = resolveControllerFamily(meta.family, meta.id, gp.isMicroGamepad, gp.remote);
          gp.axes[0] = padBuf[base + 2];
          gp.axes[1] = padBuf[base + 3];
          gp.axes[2] = padBuf[base + 4];
          gp.axes[3] = padBuf[base + 5];
          for (let b = 0; b < 17; b++) {
            const v = padBuf[base + 6 + b];
            gp.buttons[b].value = v;
            gp.buttons[b].pressed = v > 0.5;
          }
          out[s] = gp;
        } else {
          const gp = padObjects[s];
          if (gp.connected) {
            gp.connected = false;
            gp.index = -1;
            gp.family = 'generic';
            gp.axes[0] = 0;
            gp.axes[1] = 0;
            gp.axes[2] = 0;
            gp.axes[3] = 0;
            for (let b = 0; b < 17; b++) {
              gp.buttons[b].value = 0;
              gp.buttons[b].pressed = false;
            }
          }
        }
      }
      return out;
    },
  };

  // ---- Minimal Document / Window ----
  global.window = global;
  if (typeof global.self === 'undefined') global.self = global;
  global.innerWidth = mainCanvas.width;
  global.innerHeight = mainCanvas.height;
  global.addEventListener = addEventListener;
  global.removeEventListener = removeEventListener;
  global.document = {
    getElementById(id) {
      if (id === 'game' || id === 'canvas' || id === 'screen') return getMainCanvas();
      return null;
    },
    querySelector(sel) {
      if (sel === 'canvas' || sel === '#game' || sel === '#canvas') return getMainCanvas();
      return null;
    },
    createElement(tag) {
      const name = String(tag).toLowerCase();
      if (name === 'canvas') return new CanvasElementShim(false);
      if (name === 'img') return new HTMLImageElementShim();
      return { style: {} };
    },
    // Three.js's ImageLoader makes its <img> through createElementNS.
    createElementNS(namespace, tag) {
      return global.document.createElement(tag);
    },
    addEventListener,
    removeEventListener,
    body: { appendChild() {}, style: {} },
  };

  // ---- Shared Pad Profile & Image Cache ----
  const padProfiles = Object.create(null);
  const padProfileListeners = [];
  // Occupant ids tracked strictly on the main-queue event stream so lobby/profile bindings
  // never race ahead of a queued `padreplaced` event by polling synchronous __CK_PAD_OCCUPANT.
  const padEventOccupants = Object.create(null);
  const padProfileOccupants = Object.create(null);

  // Active phone controller mode ('default' | 'html' | 'layout'). Custom setPadHTML pages do not
  // run couchkit-phone.js's declarative 'lobby' widget, so createLobby auto-readies remote phones
  // in 'html' mode unless opts.autoReadyPhones overrides it.
  let activePadMode = 'default';
  const padModeListeners = [];

  function setActivePadMode(mode) {
    if (activePadMode === mode) return;
    activePadMode = mode;
    const list = padModeListeners.slice();
    for (let i = 0; i < list.length; i++) {
      try { list[i](mode); } catch (_) {}
    }
  }

  function eventOrLiveOccupant(slot) {
    const s = slot | 0;
    if (Object.prototype.hasOwnProperty.call(padEventOccupants, s)) {
      return padEventOccupants[s] | 0;
    }
    return global.CouchKit.padOccupant(s);
  }

  function handleProfilePayload(slot, parsed, occupant) {
    if (!parsed || parsed.type !== 'couchkit:profile') return false;
    const s = slot | 0;
    const occ = occupant | 0;
    const prevOcc = padProfileOccupants[s] | 0;
    if (prevOcc > 0 && occ > 0 && occ < prevOcc) return false;
    const sameOcc = !prevOcc || !occ || prevOcc === occ;
    const prev = (sameOcc && padProfiles[s]) ? padProfiles[s] : {};
    const name = typeof parsed.name === 'string' ? parsed.name.trim().slice(0, 18) : (prev.name || '');
    const emoji = typeof parsed.emoji === 'string' ? parsed.emoji.trim().slice(0, 8) : (prev.emoji || '');
    const color = typeof parsed.color === 'string' ? parsed.color.trim().slice(0, 24) : (prev.color || '');
    const photo = typeof parsed.photo === 'string' ? parsed.photo : (parsed.photo === null ? '' : (prev.photo || ''));
    const avatarImage = photo ? loadImageFromDataUrl(photo) : null;
    const profile = { slot: s, name, emoji, color, photo, avatarImage };
    padProfiles[s] = profile;
    if (occ > 0) padProfileOccupants[s] = occ;
    else if (!sameOcc) delete padProfileOccupants[s];
    for (let i = 0; i < padProfileListeners.length; i++) {
      try { padProfileListeners[i](s, profile); } catch (_) {}
    }
    return true;
  }

  addEventListener('padconnect', (ev) => {
    const s = ev.slot | 0;
    const occ = ev.occupant | 0;
    if (occ > 0) padEventOccupants[s] = occ;
  });

  addEventListener('paddisconnect', (ev) => {
    const s = ev.slot | 0;
    const occ = ev.occupant | 0;
    if (!occ || padEventOccupants[s] === occ) padEventOccupants[s] = 0;
  });

  addEventListener('padmessage', (ev) => {
    let parsed = null;
    try { parsed = JSON.parse(ev.raw); } catch (_) {}
    if (parsed && parsed.type === 'couchkit:profile') {
      handleProfilePayload(ev.slot | 0, parsed, ev.occupant | 0);
    }
  });

  // A different phone took the seat: it must not inherit the previous player's profile.
  addEventListener('padreplaced', (ev) => {
    const s = ev.slot | 0;
    const occ = ev.occupant | 0;
    delete padProfiles[s];
    delete padProfileOccupants[s];
    if (occ > 0) padEventOccupants[s] = occ;
  });

  // Seat index for sendToPad: -1 broadcasts, null for anything that does not name a seat.
  function padSendTarget(slot) {
    const n = typeof slot === 'string' && slot.trim() !== '' ? Number(slot) : slot;
    if (typeof n !== 'number' || !Number.isFinite(n)) return null;
    return n < 0 ? -1 : Math.trunc(n);
  }

  // ---- Opt-in Secure Pad Transport & Layout Capability Validation ----
  const MISSING_RELAY_URL_MESSAGE = "Invalid CouchKit transport config: transport 'relay' requires relay.url: the https:// origin of a relay you operate (CouchKit has no hosted default relay).";
  const BUILTIN_WIDGET_REQS = Object.assign(Object.create(null), {
    tilt: ['secureContext'],
    swing: ['secureContext'],
    motion: ['secureContext'],
  });
  const BUILTIN_WIDGET_FALLBACKS = Object.assign(Object.create(null), {
    tilt: ['drag'],
  });

  function trimASCII(s) {
    return s.replace(/^[ \t\r\n]+|[ \t\r\n]+$/g, '');
  }

  function freezeTransportConfig(raw) {
    const mode = raw && (raw.transport === 'relay' || raw.transport === 'localTls') ? raw.transport : 'lan';
    const secureContext = raw && typeof raw.secureContext === 'boolean'
      ? raw.secureContext
      : (mode === 'relay' || mode === 'localTls');
    const relay = mode === 'relay'
      && raw && raw.relay && typeof raw.relay.url === 'string' && raw.relay.url
      ? Object.freeze({ url: raw.relay.url })
      : null;
    return Object.freeze({ transport: mode, secureContext, relay });
  }

  function isValidHttpsRelayUrl(urlStr) {
    if (typeof urlStr !== 'string') return false;
    const s = trimASCII(urlStr);
    const m = /^https:\/\/([^\/?#\s]+)(\/[^?#\s]*)?$/i.exec(s);
    if (!m) return false;
    const authority = m[1];
    if (!authority || authority.indexOf('@') >= 0) return false;
    // Reject empty host or malformed port
    const hostPort = /^(\[[0-9a-fA-F:]+\]|[^:\[\]]+)(?::(\d+))?$/.exec(authority);
    if (!hostPort || !hostPort[1]) return false;
    if (hostPort[2] !== undefined) {
      const port = Number(hostPort[2]);
      if (!(port >= 1 && port <= 65535)) return false;
    }
    return true;
  }

  function parseTransportConfigJS(cfg) {
    if (!cfg || typeof cfg !== 'object' || Array.isArray(cfg)) {
      throw new TypeError('Invalid CouchKit transport config: Configuration must be an object.');
    }
    const mode = cfg.transport === undefined || cfg.transport === null ? 'lan' : cfg.transport;
    if (typeof mode !== 'string') {
      throw new TypeError("Invalid CouchKit transport config: 'transport' must be a string ('lan', 'relay', or 'localTls').");
    }
    if (mode !== 'lan' && mode !== 'relay' && mode !== 'localTls') {
      throw new Error("Unknown pad transport '" + mode + "'. Expected 'lan', 'relay', or 'localTls'.");
    }
    const hasRelay = cfg.relay !== undefined && cfg.relay !== null;
    if (mode !== 'relay') {
      if (hasRelay) {
        throw new Error("relay options are only valid when transport is 'relay' (got '" + mode + "').");
      }
      return freezeTransportConfig({ transport: mode });
    }
    if (!hasRelay) {
      throw new Error(MISSING_RELAY_URL_MESSAGE);
    }
    if (typeof cfg.relay !== 'object' || Array.isArray(cfg.relay)) {
      throw new TypeError("Invalid CouchKit transport config: 'relay' must be an object with a 'url' string.");
    }
    if (cfg.relay.url !== undefined && cfg.relay.url !== null) {
      if (typeof cfg.relay.url !== 'string' || !isValidHttpsRelayUrl(cfg.relay.url)) {
        throw new Error("Invalid relay.url '" + String(cfg.relay.url) + "'. Expected an https:// URL with a valid host/port (1-65535) and no credentials, query, or fragment.");
      }
      return freezeTransportConfig({ transport: 'relay', relay: { url: trimASCII(cfg.relay.url) } });
    }
    throw new Error(MISSING_RELAY_URL_MESSAGE);
  }

  let activeTransportConfig = typeof global.__CK_GET_CONFIG === 'function'
    ? freezeTransportConfig(global.__CK_GET_CONFIG())
    : freezeTransportConfig({ transport: 'lan' });
  let needsLayoutValidation = false;
  let lastPadLayoutJSON = null;
  let knownLayoutPhases = Object.create(null); // phaseName -> true (from active declarative setPadLayout)
  let inlineBroadcastLayoutJSON = null;
  let inlineLayoutsBySlot = Object.create(null); // slot -> jsonString
  let layoutIssuesBySource = Object.create(null); // source -> issue[]
  let activeDevErrors = [];
  const scriptErrors = [];
  const MAX_SCRIPT_ERRORS = 20;

  function updateKnownLayoutPhases(jsonStr) {
    knownLayoutPhases = Object.create(null);
    if (typeof jsonStr !== 'string' || !jsonStr) return;
    let spec;
    try { spec = JSON.parse(jsonStr); } catch (_) { return; }
    if (!spec || typeof spec !== 'object' || Array.isArray(spec)) return;
    const phases = spec.phases;
    if (!phases || typeof phases !== 'object' || Array.isArray(phases)) return;
    const keys = Object.keys(phases);
    for (let i = 0; i < keys.length; i++) {
      knownLayoutPhases[keys[i]] = true;
    }
  }

  function revalidateRetainedLayouts() {
    needsLayoutValidation = false;
    if (lastPadLayoutJSON !== null) {
      validatePadLayout(lastPadLayoutJSON, 'layout');
    }
    if (inlineBroadcastLayoutJSON !== null) {
      validatePadLayout(inlineBroadcastLayoutJSON, 'inline:broadcast');
    }
    const inlineSlots = Object.keys(inlineLayoutsBySlot);
    for (let i = 0; i < inlineSlots.length; i++) {
      const s = inlineSlots[i];
      validatePadLayout(inlineLayoutsBySlot[s], 'inline:slot:' + s);
    }
  }

  function observeTransportConfig(raw) {
    const next = freezeTransportConfig(raw);
    if (next.secureContext !== activeTransportConfig.secureContext || next.transport !== activeTransportConfig.transport) {
      needsLayoutValidation = true;
    }
    activeTransportConfig = next;
  }

  function currentTransportConfig() {
    if (typeof global.__CK_GET_CONFIG === 'function') {
      observeTransportConfig(global.__CK_GET_CONFIG());
    }
    return activeTransportConfig;
  }

  function validatePadLayoutJS(jsonStr, resolvedCfg) {
    let spec;
    try { spec = JSON.parse(jsonStr); } catch (_) { return []; }
    if (!spec || typeof spec !== 'object' || Array.isArray(spec)) return [];
    const issues = [];
    const providedSecure = !!(resolvedCfg && resolvedCfg.secureContext);
    const transportName = (resolvedCfg && resolvedCfg.transport) || 'lan';
    const transportWantsSecure = transportName === 'relay' || transportName === 'localTls';

    function parseReqs(raw) {
      if (!raw) return [];
      const arr = Array.isArray(raw) ? raw : [raw];
      const out = [];
      for (let i = 0; i < arr.length; i++) {
        if (arr[i] === 'secureContext' && out.indexOf('secureContext') < 0) out.push('secureContext');
      }
      return out;
    }

    function hasValidFallback(typeName, rawFallback) {
      if (typeof rawFallback !== 'string' || rawFallback.length === 0) return false;
      const trimmed = trimASCII(rawFallback);
      if (!trimmed) return false;
      const allowed = BUILTIN_WIDGET_FALLBACKS[typeName];
      if (allowed) return allowed.indexOf(rawFallback) >= 0;
      return rawFallback === trimmed;
    }

    function checkWidget(w, loc) {
      if (!w || typeof w !== 'object' || Array.isArray(w)) return;
      const typeName = typeof w.type === 'string' ? w.type : '';
      const widgetId = typeof w.id === 'string' ? w.id : undefined;
      const builtIn = BUILTIN_WIDGET_REQS[typeName];
      const reqs = builtIn ? builtIn.slice() : [];
      const extra = parseReqs(w.requires);
      for (let i = 0; i < extra.length; i++) if (reqs.indexOf(extra[i]) < 0) reqs.push(extra[i]);

      if (reqs.length > 0 && !hasValidFallback(typeName, w.fallback)) {
        for (let i = 0; i < reqs.length; i++) {
          const cap = reqs[i];
          if (cap === 'secureContext' && !providedSecure) {
            const label = typeName || 'widget';
            const idSuffix = widgetId ? ' id="' + widgetId + '"' : '';
            const fb = typeName === 'tilt' ? "fallback: 'drag'" : "fallback: 'flick'";
            const msg = transportWantsSecure
              ? 'Widget "' + label + '"' + idSuffix + ' at ' + loc + ' requires ' + cap + ', and transport "' + transportName + '" has no active secure transport backend attached on this host.'
              : 'Widget "' + label + '"' + idSuffix + ' at ' + loc + ' requires ' + cap + ', which is unavailable under transport "' + transportName + '".';
            const hint = transportWantsSecure
              ? 'Attach a ' + transportName + ' transport backend on CouchPadServer, or set ' + fb + ' on the widget.'
              : "Opt into a secure transport with CouchKit.configure({ transport: 'relay', relay: { url: 'https://your-relay.example' } }) or { transport: 'localTls' }, or set " + fb + ' on the widget.';
            const entry = { widgetType: label, location: loc, missingCapability: cap, transport: transportName, message: msg, fixHint: hint };
            if (widgetId) entry.widgetId = widgetId;
            issues.push(entry);
          }
        }
      }
      if (w.shoulder && typeof w.shoulder === 'object') {
        checkWidget(w.shoulder, loc + '.shoulder');
      }
    }

    function checkBody(body, prefix) {
      if (!body || typeof body !== 'object') return;
      const keys = ['widgets', 'left', 'center', 'right'];
      for (let k = 0; k < keys.length; k++) {
        const key = keys[k];
        const raw = body[key];
        if (!raw) continue;
        const basePath = prefix ? prefix + '.' + key : key;
        if (Array.isArray(raw)) {
          for (let i = 0; i < raw.length; i++) checkWidget(raw[i], basePath + '[' + i + ']');
        } else if (typeof raw === 'object') {
          checkWidget(raw, basePath);
        }
      }
    }

    checkBody(spec, '');
    if (spec.landscape) checkBody(spec.landscape, 'landscape');
    if (spec.portrait) checkBody(spec.portrait, 'portrait');
    if (spec.phases && typeof spec.phases === 'object' && !Array.isArray(spec.phases)) {
      const names = Object.keys(spec.phases).sort();
      for (let i = 0; i < names.length; i++) {
        const name = names[i];
        const ps = spec.phases[name];
        if (ps && typeof ps === 'object') {
          const p = 'phases.' + name;
          checkBody(ps, p);
          if (ps.landscape) checkBody(ps.landscape, p + '.landscape');
          if (ps.portrait) checkBody(ps.portrait, p + '.portrait');
        }
      }
    }
    return issues;
  }

  function hasDeveloperErrors() {
    return scriptErrors.length > 0 || activeDevErrors.length > 0;
  }

  function syncDeveloperErrorOverlay() {
    const gen = currentCanvasGen();
    if (devErrorCanvas && devErrorCanvasGen !== gen) {
      devErrorCanvas = null;
      devErrorCanvasGen = gen;
    }
    if (!hasDeveloperErrors()) {
      if (typeof global.__CK_C_SET_DEV_OVERLAY === 'function') {
        global.__CK_C_SET_DEV_OVERLAY(0);
      }
      if (devErrorCanvas) {
        devErrorCanvas.width = 0;
        devErrorCanvas.height = 0;
      }
      return;
    }
    const mc = getMainCanvas();
    const W = mc.width || 1280;
    const H = mc.height || 720;
    const overlayGen = currentCanvasGen();
    if (!devErrorCanvas || devErrorCanvasGen !== overlayGen) {
      devErrorCanvas = new CanvasElementShim(false);
      devErrorCanvasGen = overlayGen;
    }
    if (devErrorCanvas.width !== W || devErrorCanvas.height !== H) {
      devErrorCanvas.width = W;
      devErrorCanvas.height = H;
    }
    const octx = devErrorCanvas.getContext('2d');
    octx.clearRect(0, 0, W, H);
    if (scriptErrors.length > 0) drawScriptErrorOverlay(octx, scriptErrors, W, H);
    else drawDeveloperErrorOverlay(octx, activeDevErrors, W, H);
    if (typeof global.__CK_C_SET_DEV_OVERLAY === 'function') {
      global.__CK_C_SET_DEV_OVERLAY(devErrorCanvas._id);
    }
  }

  function clearInlineSources() {
    inlineBroadcastLayoutJSON = null;
    inlineLayoutsBySlot = Object.create(null);
    const keys = Object.keys(layoutIssuesBySource);
    for (let i = 0; i < keys.length; i++) {
      if (keys[i].indexOf('inline:') === 0) delete layoutIssuesBySource[keys[i]];
    }
  }

  function rebuildDevErrors() {
    const merged = [];
    const seen = Object.create(null);
    const keys = Object.keys(layoutIssuesBySource).sort();
    for (let k = 0; k < keys.length; k++) {
      const list = layoutIssuesBySource[keys[k]];
      if (!Array.isArray(list)) continue;
      for (let i = 0; i < list.length; i++) {
        const item = list[i];
        if (!item || !item.message) continue;
        if (seen[item.message]) continue;
        seen[item.message] = true;
        merged.push(item);
      }
    }
    activeDevErrors = merged;
    syncDeveloperErrorOverlay();
  }

  function validatePadLayout(jsonStr, source) {
    let issues;
    if (typeof global.__CK_VALIDATE_LAYOUT === 'function') {
      const raw = global.__CK_VALIDATE_LAYOUT(jsonStr, source);
      if (raw && raw.config) {
        observeTransportConfig(raw.config);
        issues = raw.issues;
      } else {
        // Older hosts return only the issues array.
        currentTransportConfig();
        issues = Array.isArray(raw) ? raw : [];
      }
    } else {
      issues = validatePadLayoutJS(jsonStr, currentTransportConfig());
    }
    if (issues.length > 0) {
      layoutIssuesBySource[source] = issues;
    } else {
      delete layoutIssuesBySource[source];
    }
    rebuildDevErrors();
    for (let i = 0; i < issues.length; i++) {
      const it = issues[i];
      const errLine = '[CouchKit] ' + it.message + (it.fixHint ? ' ' + it.fixHint : '');
      global.console.error(errLine);
    }
    return issues;
  }

  // Called by hosts that show script errors on screen, once per uncaught exception. The overlay stays up until the
  // script is loaded again.
  global.__CK_SCRIPT_ERROR = function (message, location) {
    const text = String(message);
    const at = location ? String(location) : '';
    if (scriptErrors.length >= MAX_SCRIPT_ERRORS ||
        scriptErrors.some((e) => e.message === text && e.location === at)) return;
    scriptErrors.push({ message: text, location: at });
    try {
      syncDeveloperErrorOverlay();
    } finally {
      if (drawBatching) flushPaths();
    }
  };

  // Called by live-reload hosts (e.g. couchkit-preview) before evaluating a reloaded script so named
  // phase lookups know the retained layout's phases without prematurely validating it.
  global.__CK_SEED_RETAINED_PHASES = updateKnownLayoutPhases;

  // Called by live-reload hosts (e.g. couchkit-preview) when a reloaded script omits setPadLayout/setPadHTML
  // and retains the previously served declarative layout under the new context's transport config.
  // Preserves any inline couchLayout issues already recorded by the reloaded script.
  global.__CK_SYNC_RETAINED_LAYOUT = function (json) {
    if (typeof json !== 'string' || !json) return;
    lastPadLayoutJSON = json;
    updateKnownLayoutPhases(json);
    validatePadLayout(json, 'layout');
  };

  function drawRoundedCard(ctx, x, y, w, h, r) {
    const rr = Math.min(r, w / 2, h / 2);
    ctx.beginPath();
    ctx.moveTo(x + rr, y);
    ctx.lineTo(x + w - rr, y);
    ctx.arcTo(x + w, y, x + w, y + rr, rr);
    ctx.lineTo(x + w, y + h - rr);
    ctx.arcTo(x + w, y + h, x + w - rr, y + h, rr);
    ctx.lineTo(x + rr, y + h);
    ctx.arcTo(x, y + h, x, y + h - rr, rr);
    ctx.lineTo(x, y + rr);
    ctx.arcTo(x, y, x + rr, y, rr);
    ctx.closePath();
  }

  function clipText(ctx, text, maxWidth) {
    const s = String(text || '');
    if (ctx.measureText(s).width <= maxWidth) return s;
    let lo = 0, hi = s.length;
    while (lo < hi) {
      const mid = (lo + hi + 1) >> 1;
      if (ctx.measureText(s.slice(0, mid) + '…').width <= maxWidth) lo = mid;
      else hi = mid - 1;
    }
    return s.slice(0, Math.max(0, lo)) + '…';
  }

  function wrapText(ctx, text, maxWidth, maxLines) {
    const lines = [];
    const paragraphs = String(text).split('\n');
    for (let p = 0; p < paragraphs.length; p++) {
      let rest = paragraphs[p];
      while (ctx.measureText(rest).width > maxWidth) {
        if (lines.length === maxLines - 1) break;
        const fits = clipText(ctx, rest, maxWidth).length - 1;
        const space = rest.lastIndexOf(' ', fits);
        const cut = space > 0 ? space : Math.max(1, fits);
        lines.push(rest.slice(0, cut));
        rest = rest.slice(cut).trim();
      }
      const last = lines.length === maxLines - 1 && p < paragraphs.length - 1;
      lines.push(clipText(ctx, last ? rest + ' …' : rest, maxWidth));
      if (lines.length === maxLines) break;
    }
    return lines;
  }

  // Dims the frame and draws the empty error card in a logical 1280x720 space. The caller restores `ctx`.
  function beginDeveloperErrorCard(ctx, W, H, cardH) {
    const scale = Math.min(W / 1280, H / 720);
    ctx.save();
    ctx.setTransform(1, 0, 0, 1, 0, 0);
    ctx.globalAlpha = 1;
    ctx.globalCompositeOperation = 'source-over';
    ctx.filter = 'none';
    ctx.shadowColor = 'transparent';
    ctx.shadowBlur = 0;
    ctx.shadowOffsetX = 0;
    ctx.shadowOffsetY = 0;
    ctx.letterSpacing = '0px';

    // Dim backdrop over the TV canvas
    ctx.fillStyle = 'rgba(8, 10, 16, 0.88)';
    ctx.fillRect(0, 0, W, H);

    // Center logical 1280x720 error card
    ctx.translate((W - 1280 * scale) / 2, (H - 720 * scale) / 2);
    ctx.scale(scale, scale);

    const cardW = 1088;
    const cardX = (1280 - cardW) / 2;
    const cardY = Math.round((720 - cardH) / 2);

    drawRoundedCard(ctx, cardX, cardY, cardW, cardH, 20);
    ctx.fillStyle = '#131722';
    ctx.fill();

    // Top crimson accent bar clipped to card corners
    ctx.save();
    drawRoundedCard(ctx, cardX, cardY, cardW, cardH, 20);
    ctx.clip();
    ctx.fillStyle = '#ff4d5e';
    ctx.fillRect(cardX, cardY, cardW, 7);
    ctx.restore();

    drawRoundedCard(ctx, cardX, cardY, cardW, cardH, 20);
    ctx.lineWidth = 2.5;
    ctx.strokeStyle = 'rgba(255, 77, 94, 0.78)';
    ctx.stroke();

    const padX = cardX + 44;
    const innerW = cardW - 88;

    // Header badge pill
    drawRoundedCard(ctx, padX, cardY + 32, 248, 30, 8);
    ctx.fillStyle = '#d92c43';
    ctx.fill();
    ctx.fillStyle = '#ffffff';
    ctx.font = '800 13px system-ui, sans-serif';
    ctx.textAlign = 'center';
    ctx.textBaseline = 'middle';
    ctx.fillText('COUCHKIT DEVELOPER ERROR', padX + 124, cardY + 47);
    return { cardX, cardY, cardW, padX, innerW };
  }

  // Shows the first error, which usually causes the rest.
  function drawScriptErrorOverlay(ctx, errors, W, H) {
    const messageFont = '600 20px ui-monospace, monospace';
    const lineH = 30;
    ctx.save();
    ctx.font = messageFont;
    const lines = wrapText(ctx, errors[0].message, 1088 - 88 - 40, 8);
    ctx.restore();
    const boxH = 32 + lines.length * lineH + (errors[0].location ? 38 : 0);
    const cardH = 136 + boxH + 62;
    const { cardY, padX, innerW } = beginDeveloperErrorCard(ctx, W, H, cardH);

    ctx.textAlign = 'left';
    ctx.textBaseline = 'top';
    ctx.fillStyle = '#f8fafc';
    ctx.font = '800 34px system-ui, sans-serif';
    ctx.fillText('Game script error', padX, cardY + 78);

    const boxY = cardY + 136;
    drawRoundedCard(ctx, padX, boxY, innerW, boxH, 12);
    ctx.fillStyle = '#0b0e17';
    ctx.fill();
    ctx.lineWidth = 1;
    ctx.strokeStyle = 'rgba(255, 77, 94, 0.30)';
    ctx.stroke();

    ctx.fillStyle = '#f8fafc';
    ctx.font = messageFont;
    for (let i = 0; i < lines.length; i++) ctx.fillText(lines[i], padX + 20, boxY + 18 + i * lineH);
    if (errors[0].location) {
      ctx.fillStyle = '#5ce1ff';
      ctx.fillText(clipText(ctx, errors[0].location, innerW - 40), padX + 20, boxY + 18 + lines.length * lineH + 8);
    }

    ctx.fillStyle = 'rgba(242, 244, 248, 0.56)';
    ctx.font = '500 16px system-ui, sans-serif';
    const more = errors.length - 1;
    ctx.fillText(
      (more > 0 ? '+ ' + more + ' more error' + (more === 1 ? '' : 's') + ' in the log. ' : '') +
        'Fix the script and load the game again.',
      padX, cardY + cardH - 40
    );
    ctx.restore();
  }

  function drawDeveloperErrorOverlay(ctx, issues, width, height) {
    if (!ctx || !issues || !issues.length) return;
    const mc = getMainCanvas();
    const W = width || mc.width || 1280;
    const H = height || mc.height || 720;
    const first = issues[0];
    const transportName = (first && first.transport) || currentTransportConfig().transport || 'lan';
    const transportWantsSecure = transportName === 'relay' || transportName === 'localTls';
    const firstType = (first && first.widgetType) || 'tilt';
    const fallbackVal = firstType === 'tilt' ? 'drag' : 'flick';

    const shown = Math.min(3, issues.length);
    const extraCount = issues.length - shown;
    const listH = 40 + shown * 28 + (extraCount > 0 ? 22 : 0) + 12;
    const fixH = 158;
    const cardH = 164 + listH + 18 + fixH + 58;
    const { cardX, cardY, cardW, padX, innerW } = beginDeveloperErrorCard(ctx, W, H, cardH);

    // Transport pill on the right
    const transportPill = transportWantsSecure
      ? 'TRANSPORT: ' + String(transportName).toUpperCase() + ' (NO BACKEND)'
      : 'TRANSPORT: ' + String(transportName).toUpperCase() + ' (HTTP)';
    drawRoundedCard(ctx, cardX + cardW - 44 - 264, cardY + 32, 264, 30, 8);
    ctx.fillStyle = 'rgba(255, 77, 94, 0.14)';
    ctx.fill();
    ctx.lineWidth = 1;
    ctx.strokeStyle = 'rgba(255, 77, 94, 0.45)';
    ctx.stroke();
    ctx.fillStyle = '#ff9ea7';
    ctx.font = '700 12px ui-monospace, monospace';
    ctx.textAlign = 'center';
    ctx.fillText(transportPill, cardX + cardW - 44 - 132, cardY + 47);

    // Headline + summary
    ctx.textAlign = 'left';
    ctx.textBaseline = 'top';
    ctx.fillStyle = '#f8fafc';
    ctx.font = '800 34px system-ui, sans-serif';
    ctx.fillText(transportWantsSecure ? 'Secure transport backend not active' : 'Secure pad transport required', padX, cardY + 78);

    ctx.fillStyle = 'rgba(242, 244, 248, 0.78)';
    ctx.font = '500 18px system-ui, sans-serif';
    ctx.fillText(
      transportWantsSecure
        ? 'Transport "' + transportName + '" is configured, but no active HTTPS/WSS backend is attached to CouchPadServer on this host.'
        : 'This pad layout uses widgets that require a browser Secure Context (HTTPS), unavailable under transport "' + transportName + '".',
      padX,
      cardY + 124
    );

    // Offending widgets panel
    const listY = cardY + 164;
    drawRoundedCard(ctx, padX, listY, innerW, listH, 12);
    ctx.fillStyle = '#0b0e17';
    ctx.fill();
    ctx.lineWidth = 1;
    ctx.strokeStyle = 'rgba(255, 77, 94, 0.30)';
    ctx.stroke();

    ctx.fillStyle = '#ff7a86';
    ctx.font = '800 12px system-ui, sans-serif';
    ctx.fillText('UNMET WIDGET REQUIREMENTS', padX + 20, listY + 14);

    for (let i = 0; i < shown; i++) {
      const it = issues[i];
      const rowY = listY + 38 + i * 28;
      ctx.fillStyle = '#ff4d5e';
      ctx.font = '800 16px ui-monospace, monospace';
      ctx.fillText('•', padX + 20, rowY);

      ctx.fillStyle = '#f8fafc';
      ctx.font = '600 15px ui-monospace, monospace';
      const idPart = it.widgetId ? ' (#' + it.widgetId + ')' : '';
      const line = (it.widgetType || 'widget') + idPart + ' at ' + (it.location || 'layout') + ' — requires ' + (it.missingCapability || 'secureContext');
      ctx.fillText(clipText(ctx, line, innerW - 56), padX + 40, rowY);
    }
    if (extraCount > 0) {
      ctx.fillStyle = 'rgba(242, 244, 248, 0.6)';
      ctx.font = '600 14px system-ui, sans-serif';
      ctx.fillText('+ ' + extraCount + ' more widget' + (extraCount === 1 ? '' : 's') + ' require a secure transport', padX + 40, listY + 38 + shown * 28);
    }

    // Fix panel
    const fixY = listY + listH + 18;
    drawRoundedCard(ctx, padX, fixY, innerW, fixH, 12);
    ctx.fillStyle = '#0b0e17';
    ctx.fill();
    ctx.lineWidth = 1;
    ctx.strokeStyle = 'rgba(92, 225, 255, 0.28)';
    ctx.stroke();

    ctx.fillStyle = '#5ce1ff';
    ctx.font = '800 12px system-ui, sans-serif';
    ctx.fillText('HOW TO FIX (CHOOSE ONE)', padX + 20, fixY + 14);

    ctx.fillStyle = 'rgba(242, 244, 248, 0.78)';
    ctx.font = '600 15px system-ui, sans-serif';
    ctx.fillText('1. Opt into a secure transport in your game script:', padX + 20, fixY + 38);
    ctx.fillStyle = '#9be8ff';
    ctx.font = '600 15px ui-monospace, monospace';
    ctx.fillText("CouchKit.configure({ transport: 'localTls' });   // or 'relay' + relay.url", padX + 42, fixY + 62);

    ctx.fillStyle = 'rgba(242, 244, 248, 0.78)';
    ctx.font = '600 15px system-ui, sans-serif';
    ctx.fillText('2. Or opt into an explicit non-secure fallback on the widget:', padX + 20, fixY + 96);
    ctx.fillStyle = '#8ef0b2';
    ctx.font = '600 15px ui-monospace, monospace';
    ctx.fillText("{ type: '" + firstType + "', fallback: '" + fallbackVal + "' }", padX + 42, fixY + 120);

    // Footer
    ctx.fillStyle = 'rgba(242, 244, 248, 0.56)';
    ctx.font = '500 14px system-ui, sans-serif';
    ctx.fillText('LAN-only is the default. Widgets never silently degrade unless you declare a fallback.', padX, cardY + cardH - 32);

    ctx.restore();
  }

  // ---- High-level CouchKit Helper Namespace ----
  global.CouchKit = {
    get canvas() { return getMainCanvas(); },
    configure(cfg) {
      if (!cfg || typeof cfg !== 'object' || Array.isArray(cfg)) {
        throw new TypeError('Invalid CouchKit transport config: Configuration must be an object.');
      }
      if (typeof global.__CK_CONFIGURE === 'function') {
        const res = global.__CK_CONFIGURE(JSON.stringify(cfg));
        if (!res || !res.ok) {
          throw new Error((res && res.error) ? String(res.error) : 'Invalid CouchKit transport config.');
        }
        activeTransportConfig = freezeTransportConfig(res.config);
      } else {
        activeTransportConfig = parseTransportConfigJS(cfg);
      }
      revalidateRetainedLayouts();
      return activeTransportConfig;
    },
    config() {
      return currentTransportConfig();
    },
    padUrl() {
      return typeof global.__CK_PAD_URL === 'function' ? global.__CK_PAD_URL() : '';
    },
    gamepadFamily(slot) {
      const idx = (slot === undefined || slot === null) ? 0 : slot;
      if (typeof idx !== 'number' || !Number.isInteger(idx) || idx < 0) return 'generic';
      const pads = global.navigator && typeof global.navigator.getGamepads === 'function'
        ? global.navigator.getGamepads()
        : null;
      if (!pads || idx >= pads.length) return 'generic';
      const gp = pads[idx];
      if (!gp || !gp.connected) return 'generic';
      return resolveControllerFamily(gp.family, gp.id, !!gp.isMicroGamepad, !!gp.remote);
    },
    haptic(kindOrMs, slot) {
      let targetSlot = -1;
      if (slot !== undefined && slot !== null) {
        const n = Number(slot);
        if (!Number.isFinite(n)) return;
        targetSlot = n < 0 ? -1 : (n | 0);
      }
      if (typeof kindOrMs === 'string' && typeof global.__CK_HAPTIC_PATTERN === 'function') {
        global.__CK_HAPTIC_PATTERN(kindOrMs, targetSlot);
      } else if (typeof kindOrMs === 'number' && typeof global.__CK_REMOTE_HAPTIC === 'function') {
        global.__CK_REMOTE_HAPTIC(kindOrMs | 0, targetSlot);
      }
    },
    // With an options object, a tone becomes a mixed voice: it overlaps other sounds and can start at an
    // exact audioTime(). Without one it keeps the legacy behavior of queueing behind earlier tones.
    playTone(freq, durationMs, wave, volume, endFreq, opts) {
      if (opts && typeof opts === 'object' && typeof global.__CK_AUDIO_VOICE_TONE === 'function') {
        global.__CK_AUDIO_VOICE_TONE(freq || 440, durationMs || 100, wave === 1 || wave === 2 || wave === 3 ? wave : 0, volume !== undefined ? volume : 0.25, endFreq || 0,
          +opts.at || 0, opts.attack != null ? +opts.attack : -1, opts.release != null ? +opts.release : -1,
          +opts.decay || 0, opts.bus === 'music' ? 1 : 0);
        return;
      }
      if (typeof global.__CK_AUDIO_TONE === 'function') {
        global.__CK_AUDIO_TONE(freq || 440, durationMs || 100, wave | 0, volume !== undefined ? volume : 0.25, endFreq || 0);
      }
    },
    playNoise(durationMs, volume, cutoffHz, opts) {
      if (opts && typeof opts === 'object' && typeof global.__CK_AUDIO_VOICE_NOISE === 'function') {
        global.__CK_AUDIO_VOICE_NOISE(durationMs || 80, volume !== undefined ? volume : 0.2, cutoffHz || 0,
          +opts.at || 0, opts.attack != null ? +opts.attack : -1, opts.bus === 'music' ? 1 : 0);
        return;
      }
      if (typeof global.__CK_AUDIO_NOISE === 'function') {
        global.__CK_AUDIO_NOISE(durationMs || 80, volume !== undefined ? volume : 0.2, cutoffHz || 0);
      }
    },
    // Seconds on the clock mixed voices schedule against, or -1 when the host has no audio clock.
    audioTime() {
      return typeof global.__CK_AUDIO_TIME === 'function' ? +global.__CK_AUDIO_TIME() : -1;
    },
    // Bumps on background pause/resume and engine (re)start; when it changes, re-anchor any sequencer.
    audioEpoch() {
      return typeof global.__CK_AUDIO_EPOCH === 'function' ? +global.__CK_AUDIO_EPOCH() : 0;
    },
    // Fades out (~30 ms) and drops pending and sounding mixed voices, all or one bus ('music' | 'sfx').
    cancelVoices(bus) {
      if (typeof global.__CK_AUDIO_CANCEL_VOICES === 'function') {
        global.__CK_AUDIO_CANCEL_VOICES(bus === 'music' || bus === 'sfx' ? bus : undefined);
      }
    },
    playSound(name, volume, opts) {
      if (typeof global.__CK_AUDIO_SAMPLE === 'function' && typeof name === 'string') {
        const pri = opts && typeof opts === 'object' && typeof opts.priority === 'number' && Number.isFinite(opts.priority)
          ? (Math.trunc(opts.priority) || 0)
          : 0;
        global.__CK_AUDIO_SAMPLE(name, volume !== undefined ? +volume : 1.0, pri);
      }
    },
    stopSound(name) {
      if (typeof global.__CK_AUDIO_STOP_SOUND === 'function') {
        if (name === undefined || name === null) {
          global.__CK_AUDIO_STOP_SOUND(undefined);
        } else if (typeof name === 'string') {
          global.__CK_AUDIO_STOP_SOUND(name);
        }
      }
    },
    setSfxVolume(volume) {
      if (typeof global.__CK_AUDIO_SFX_VOL === 'function') {
        global.__CK_AUDIO_SFX_VOL(Math.max(0, Math.min(1, +volume || 0)));
      }
    },
    playMusic(name, volume) {
      if (typeof global.__CK_AUDIO_MUSIC_PLAY === 'function') {
        global.__CK_AUDIO_MUSIC_PLAY(String(name || 'jazz'), volume !== undefined ? Math.max(0, Math.min(1, +volume)) : -1);
      }
    },
    setMusicVolume(volume) {
      if (typeof global.__CK_AUDIO_MUSIC_VOL === 'function') {
        global.__CK_AUDIO_MUSIC_VOL(Math.max(0, Math.min(1, +volume || 0)));
      }
    },
    stopMusic() {
      if (typeof global.__CK_AUDIO_MUSIC_STOP === 'function') {
        global.__CK_AUDIO_MUSIC_STOP();
      }
    },
    drawQR,
    loadImage(dataUrl) { return loadImageFromDataUrl(dataUrl); },
    getPadProfile(slot) {
      return padProfiles[slot | 0] || null;
    },
    onPadProfile(cb) {
      if (typeof cb === 'function') padProfileListeners.push(cb);
    },
    hostProfile() {
      if (typeof global.__CK_GC_HOST_PROFILE !== 'function') return null;
      const p = global.__CK_GC_HOST_PROFILE();
      if (!p || !p.name) return null;
      return {
        name: String(p.name),
        photo: p.photo || '',
        avatarImage: p.photo ? loadImageFromDataUrl(p.photo) : null,
      };
    },
    submitScore(leaderboardId, value) {
      if (typeof global.__CK_GC_SUBMIT_SCORE === 'function') {
        global.__CK_GC_SUBMIT_SCORE(String(leaderboardId || ''), value | 0);
      }
    },
    unlockAchievement(achievementId, percent) {
      if (typeof global.__CK_GC_ACHIEVEMENT === 'function') {
        const p = percent !== undefined ? +percent : 100;
        global.__CK_GC_ACHIEVEMENT(String(achievementId || ''), Number.isFinite(p) ? Math.max(0, Math.min(100, p)) : 100);
      }
    },
    showGameCenter() {
      if (typeof global.__CK_GC_SHOW === 'function') {
        global.__CK_GC_SHOW();
      }
    },
    perf() {
      return typeof global.__CK_PERF === 'function' ? global.__CK_PERF() : null;
    },
    padStats() {
      return typeof global.__CK_PAD_STATS === 'function' ? global.__CK_PAD_STATS() : [];
    },
    // Extra arguments are ignored, as in web-play; recording state comes from the context itself.
    drawPadBadge(ctx, x, y, r, button, style) { return drawPadBadge(ctx, x, y, r, button, style); },
    setMenuExitsApp(exits) {
      if (typeof global.__CK_SET_MENU_EXITS === 'function') {
        global.__CK_SET_MENU_EXITS(!!exits);
      }
    },
    setFrameRate(fps) {
      if (typeof fps !== 'number' || !Number.isFinite(fps) || fps < 0) return null;
      if (typeof global.__CK_SET_FRAME_RATE !== 'function') return null;
      var applied = global.__CK_SET_FRAME_RATE(fps);
      return typeof applied === 'number' && applied > 0 ? applied : null;
    },
    setPadHTML(html) {
      lastPadLayoutJSON = null;
      knownLayoutPhases = Object.create(null);
      clearInlineSources();
      if (typeof global.__CK_VALIDATE_LAYOUT === 'function') {
        global.__CK_VALIDATE_LAYOUT('{}', 'layout');
      }
      delete layoutIssuesBySource.layout;
      rebuildDevErrors();
      if (typeof global.__CK_PAD_SET_HTML === 'function') {
        global.__CK_PAD_SET_HTML(String(html));
      }
      setActivePadMode('html');
    },
    setPadLayout(spec) {
      const json = typeof spec === 'string' ? spec : JSON.stringify(spec || {});
      lastPadLayoutJSON = json;
      updateKnownLayoutPhases(json);
      clearInlineSources();
      validatePadLayout(json, 'layout');
      if (typeof global.__CK_PAD_SET_LAYOUT === 'function') {
        global.__CK_PAD_SET_LAYOUT(json);
      }
      setActivePadMode('layout');
    },
    sendToPad(slot, payload, opts) {
      const target = padSendTarget(slot);
      if (target === null) return false;
      const json = typeof payload === 'string' ? payload : JSON.stringify(payload);
      let delivered = false;
      if (opts && typeof opts === 'object' && 'occupant' in opts) {
        // Guarded: one seat, and only while that occupant holds it. Fails closed on hosts without the check.
        const occupant = opts.occupant;
        if (target < 0 || typeof occupant !== 'number' || !(occupant > 0)) return false;
        if (typeof global.__CK_PAD_SEND_TO !== 'function') return false;
        delivered = !!global.__CK_PAD_SEND_TO(target, json, occupant);
      } else {
        if (typeof global.__CK_PAD_SEND !== 'function') return false;
        global.__CK_PAD_SEND(target, json);
        delivered = true;
      }
      if (!delivered) return false;

      let parsedPayload = typeof payload === 'object' && payload !== null ? payload : null;
      if (!parsedPayload && typeof payload === 'string' && payload.indexOf('couchLayout') >= 0) {
        try { parsedPayload = JSON.parse(payload); } catch (_) {}
      }
      if (parsedPayload && parsedPayload.couchLayout != null) {
        const cl = parsedPayload.couchLayout;
        if (typeof cl === 'string') {
          // Only clear inline overrides when the active declarative layout actually defines this phase;
          // unknown phase names are rejected by CouchPhone.mount().setPhase() and leave the inline layout active.
          if (knownLayoutPhases[cl]) {
            if (target < 0) {
              clearInlineSources();
              if (typeof global.__CK_VALIDATE_LAYOUT === 'function') {
                global.__CK_VALIDATE_LAYOUT('{}', 'inline:broadcast');
              }
              rebuildDevErrors();
            } else {
              const key = String(target);
              delete inlineLayoutsBySlot[key];
              if (typeof global.__CK_VALIDATE_LAYOUT === 'function') {
                global.__CK_VALIDATE_LAYOUT('{}', 'inline:slot:' + key);
              }
              delete layoutIssuesBySource['inline:slot:' + key];
              rebuildDevErrors();
            }
          }
        } else if (typeof cl === 'object' && !Array.isArray(cl)) {
          const inlineJSON = JSON.stringify(cl);
          if (target < 0) {
            clearInlineSources();
            inlineBroadcastLayoutJSON = inlineJSON;
            validatePadLayout(inlineJSON, 'inline:broadcast');
          } else {
            const key = String(target);
            inlineLayoutsBySlot[key] = inlineJSON;
            validatePadLayout(inlineJSON, 'inline:slot:' + key);
          }
        }
      }
      return true;
    },
    padOccupant(slot) {
      const target = padSendTarget(slot);
      if (target === null || target < 0 || typeof global.__CK_PAD_OCCUPANT !== 'function') return 0;
      return global.__CK_PAD_OCCUPANT(target) | 0;
    },
    onPadMessage(cb) {
      if (typeof cb !== 'function') return;
      addEventListener('padmessage', (ev) => {
        let parsed = null;
        try { parsed = JSON.parse(ev.raw); } catch (_) {}
        cb(ev.slot | 0, parsed, ev.raw, ev.occupant | 0);
      });
    },
    loadText(filename) {
      if (typeof global.__CK_LOAD_TEXT === 'function') {
        const v = global.__CK_LOAD_TEXT(String(filename));
        return v === undefined || v === null ? null : String(v);
      }
      return null;
    },
    playFoley(name) {
      if (typeof global.__CK_PLAY_FOLEY === 'function' && typeof name === 'string') {
        global.__CK_PLAY_FOLEY(name);
      }
    },
    duckMusic(factor, durationMs) {
      if (typeof global.__CK_DUCK_MUSIC === 'function') {
        global.__CK_DUCK_MUSIC(
          typeof factor === 'number' ? factor : 0.35,
          typeof durationMs === 'number' ? durationMs : 450
        );
      }
    },

    // Headless lobby state machine plus a Canvas2D TV renderer and a cooperating phone widget.
    // Seats track connected phones/gamepads (via navigator.getGamepads()); open seats are filled
    // with bots at start() when `fillBots` is true. Phones receive per-slot snapshots so each
    // sees its own `isHost` / `mySeat`. See docs/guide/controllers.md for the full contract.
    // Register a bundled or filesystem .ttf/.otf font for the current process and return its family name.
    loadFont,

    createLobby(opts) {
      opts = opts || {};
      const LOBBY_SEAT_COLORS = ['#f5d365', '#5ce1ff', '#6ef57a', '#ff7396', '#c586ff', '#ffb27a', '#7affdb', '#ff8cc1'];
      const LOBBY_BOT_NAMES = ['Ada', 'Milo', 'Nora', 'Cleo', 'Sam', 'Jules', 'Tess', 'Leo'];
      const title = String(opts.title == null ? 'Lobby' : opts.title);
      const subtitle = opts.subtitle == null ? '' : String(opts.subtitle);
      const minPlayers = Math.max(1, (opts.minPlayers | 0) || 1);
      const maxPlayers = Math.min(16, Math.max(1, (opts.maxPlayers | 0) || 4));
      const fillBots = opts.fillBots !== false;
      const botNames = (Array.isArray(opts.botNames) && opts.botNames.length
        ? opts.botNames.slice()
        : LOBBY_BOT_NAMES.slice()).map(String);
      const settingsSpec = Array.isArray(opts.settings)
        ? opts.settings
            .filter((s) => s && typeof s.key === 'string' && Array.isArray(s.options) && s.options.length)
            .map((s) => ({
              key: s.key,
              label: String(s.label == null ? s.key : s.label),
              options: s.options.map(String),
              value: s.value != null && s.options.indexOf(s.value) >= 0 ? String(s.value) : String(s.options[0]),
            }))
        : [];
      const playPhase = typeof opts.playPhase === 'string' ? opts.playPhase : null;
      const manageMenuExit = opts.manageMenuExit !== false;
      const ignoreMicroGamepads = !!opts.ignoreMicroGamepads;
      const autoReadyOpt = typeof opts.autoReadyPhones === 'boolean' ? opts.autoReadyPhones : null;
      const onChange = typeof opts.onChange === 'function' ? opts.onChange : null;
      const onStart = typeof opts.onStart === 'function' ? opts.onStart : null;

      function remoteAutoReady() {
        return autoReadyOpt !== null ? autoReadyOpt : activePadMode === 'html';
      }

      function makePadInfo(isRemote, occ, prof) {
        return {
          name: (prof && prof.name) || '',
          color: (prof && prof.color) || '',
          avatar: (prof && prof.avatarImage) || null,
          ready: isRemote ? remoteAutoReady() : true,
          readyExplicit: false,
          remote: isRemote,
          occupant: occ,
        };
      }

      const settings = Object.create(null);
      settingsSpec.forEach((s) => { settings[s.key] = s.value; });

      const seats = [];
      for (let i = 0; i < maxPlayers; i++) {
        seats.push({
          index: i,
          kind: 'open',
          slot: -1,
          name: '',
          color: LOBBY_SEAT_COLORS[i % LOBBY_SEAT_COLORS.length],
          avatar: null,
          ready: false,
          remote: false,
          occupant: 0,
        });
      }

      // ('r:' | 'h:') + pad.index -> { name, color, avatar, ready, remote, occupant }.
      // Separated by remote vs hardware so a Siri Remote lending its slot to a joining phone
      // (or stepping back into a vacated phone slot) never leaks ready/profile/occupant state.
      const infoByPad = Object.create(null);
      // seat index -> pad.index currently claiming it (-1 = open), plus whether that occupant is a phone.
      const padSlotOf = new Array(maxPlayers).fill(-1);
      const padRemoteOf = new Array(maxPlayers).fill(false);

      function padKey(slot, remote) {
        return (remote ? 'r:' : 'h:') + (slot | 0);
      }

      function findSeat(slot, remote) {
        const s = slot | 0;
        const r = !!remote;
        for (let j = 0; j < maxPlayers; j++) {
          if (padSlotOf[j] === s && padRemoteOf[j] === r) return j;
        }
        return -1;
      }

      let isOpen = false;
      let selIndex = settingsSpec.length; // START button is the last navigable row.
      let destroyed = false;

      function clipStr(s, n) {
        return typeof s === 'string' ? s.trim().slice(0, n) : '';
      }

      function humanSeats() {
        const out = [];
        for (let i = 0; i < seats.length; i++) if (seats[i].kind === 'human') out.push(seats[i]);
        return out;
      }

      function hostSeat() {
        for (let i = 0; i < seats.length; i++) if (seats[i].kind === 'human') return seats[i];
        return null;
      }

      function canStartNow() {
        const humans = humanSeats();
        if (humans.length < minPlayers) return false;
        for (let i = 0; i < humans.length; i++) if (!humans[i].ready) return false;
        return true;
      }

      function freshSnapshot() {
        const humans = humanSeats();
        let readyCount = 0;
        for (let i = 0; i < humans.length; i++) if (humans[i].ready) readyCount++;
        return {
          open: isOpen,
          title,
          subtitle,
          seats: seats.map((s) => ({
            index: s.index, kind: s.kind, slot: s.slot, name: s.name,
            color: s.color, avatar: s.avatar, ready: s.ready, remote: s.remote, occupant: s.occupant,
          })),
          settings: Object.assign({}, settings),
          canStart: canStartNow(),
          humanCount: humans.length,
          readyCount: readyCount,
        };
      }

      function setStateSnapshot() {
        lobby.state = freshSnapshot();
      }

      function fireChange() {
        if (!onChange) return;
        try { onChange(lobby.state); } catch (e) { if (global.console) global.console.error(e); }
      }

      function snapshotForPhone(padIdx, wireSeats) {
        const host = hostSeat();
        const isHost = !!(host && host.remote && host.slot === padIdx);
        const mySeat = findSeat(padIdx, true);
        const state = lobby.state;
        return {
          title, subtitle,
          seats: wireSeats,
          settings: state.settings,
          canStart: state.canStart,
          humanCount: state.humanCount,
          readyCount: state.readyCount,
          isHost: isHost,
          mySeat: mySeat,
        };
      }

      function broadcast() {
        // Custom setPadHTML pages do not run couchkit-phone.js and pass every { t: 'm', d }
        // frame into their own renderer, so a couchPatch.lobby frame would throw there.
        // Only broadcast declarative couchPatch.lobby frames while a mounted layout runs;
        // custom-page games relay host/Start state from lobby.state / onChange themselves.
        if (activePadMode === 'html') return;
        // Occupant ids stay on the TV.
        const wireSeats = lobby.state.seats.map((s) => ({
          index: s.index, kind: s.kind, slot: s.slot, name: s.name,
          color: s.color, avatar: s.avatar, ready: s.ready, remote: s.remote,
        }));
        for (let i = 0; i < maxPlayers; i++) {
          const padIdx = padSlotOf[i];
          if (padIdx < 0 || !seats[i].remote) continue;
          global.CouchKit.sendToPad(padIdx, { couchPatch: { lobby: snapshotForPhone(padIdx, wireSeats) } });
        }
      }

      function ensureSeatForSlot(slot) {
        const existing = findSeat(slot, true);
        if (existing >= 0) return existing;
        for (let j = 0; j < maxPlayers; j++) {
          if (padSlotOf[j] < 0) {
            padSlotOf[j] = slot;
            padRemoteOf[j] = true;
            return j;
          }
        }
        return -1;
      }

      function syncPadAssignments(pads) {
        const list = pads || (global.navigator && global.navigator.getGamepads
          ? global.navigator.getGamepads()
          : []);
        const connected = [];
        for (let i = 0; i < list.length; i++) {
          const p = list[i];
          if (!p || !p.connected) continue;
          if (ignoreMicroGamepads && (p.isMicroGamepad || p.style === 'siri')) continue;
          connected.push(p);
        }
        // Release seats whose (pad.index, remote) pair disconnected or handed off to a different device kind.
        for (let i = 0; i < maxPlayers; i++) {
          if (padSlotOf[i] < 0) continue;
          let still = false;
          for (let j = 0; j < connected.length; j++) {
            if ((connected[j].index | 0) === padSlotOf[i] && !!connected[j].remote === padRemoteOf[i]) {
              still = true;
              break;
            }
          }
          if (!still) {
            padSlotOf[i] = -1;
            padRemoteOf[i] = false;
          }
        }
        // Assign new pads to the lowest free seat in pad.index order (stable).
        connected.sort((a, b) => (a.index | 0) - (b.index | 0) || (a.remote ? 0 : 1) - (b.remote ? 0 : 1));
        for (let i = 0; i < connected.length; i++) {
          const p = connected[i];
          const idx = p.index | 0;
          const isRemote = !!p.remote;
          if (findSeat(idx, isRemote) >= 0) continue;
          const free = padSlotOf.indexOf(-1);
          if (free < 0) continue;
          padSlotOf[free] = idx;
          padRemoteOf[free] = isRemote;
          const key = padKey(idx, isRemote);
          if (!infoByPad[key]) {
            const occ = isRemote ? eventOrLiveOccupant(idx) : 0;
            const prof = isRemote ? global.CouchKit.getPadProfile(idx) : null;
            const profOcc = isRemote ? (padProfileOccupants[idx] | 0) : 0;
            const profOk = isRemote && prof && (!profOcc || profOcc === occ);
            infoByPad[key] = makePadInfo(isRemote, occ, profOk ? prof : null);
          } else if (isRemote) {
            const info = infoByPad[key];
            if (!info.occupant) {
              const occ = eventOrLiveOccupant(idx);
              if (occ > 0) info.occupant = occ;
            }
            const prof = global.CouchKit.getPadProfile(idx);
            const profOcc = padProfileOccupants[idx] | 0;
            const profOk = prof && (!profOcc || profOcc === info.occupant);
            if (profOk) {
              if (!info.name && prof.name) info.name = prof.name;
              if (!info.color && prof.color) info.color = prof.color;
              if (!info.avatar && prof.avatarImage) info.avatar = prof.avatarImage;
            }
          }
        }
      }

      function rebuildSeats() {
        for (let i = 0; i < maxPlayers; i++) {
          const padIdx = padSlotOf[i];
          const seat = seats[i];
          if (padIdx < 0) {
            seat.kind = 'open';
            seat.slot = -1;
            seat.name = '';
            seat.color = LOBBY_SEAT_COLORS[i % LOBBY_SEAT_COLORS.length];
            seat.avatar = null;
            seat.ready = false;
            seat.remote = false;
            seat.occupant = 0;
          } else {
            const isRemote = padRemoteOf[i];
            const info = infoByPad[padKey(padIdx, isRemote)] || {};
            seat.kind = 'human';
            seat.slot = padIdx;
            seat.name = info.name || ('Player ' + (i + 1));
            seat.color = info.color || LOBBY_SEAT_COLORS[i % LOBBY_SEAT_COLORS.length];
            seat.avatar = info.avatar || null;
            seat.ready = !!info.ready;
            seat.remote = isRemote;
            seat.occupant = isRemote ? (info.occupant | 0) : 0;
          }
        }
      }

      function seatSignature() {
        const out = [];
        for (let i = 0; i < seats.length; i++) {
          const s = seats[i];
          out.push(s.kind + '|' + s.slot + '|' + (s.remote ? 1 : 0) + '|' + s.name + '|' + s.color + '|' + (s.ready ? 1 : 0) + '|' + s.occupant);
        }
        return out.join(';');
      }

      // ---- Pad message / profile listeners ----
      function padMessageHandler(ev) {
        if (destroyed || !isOpen) return;
        let data = null;
        try { data = JSON.parse(ev.raw); } catch (_) { return; }
        if (!data || typeof data !== 'object' || data.couchLobby == null) return;
        const slot = ev.slot | 0;
        const evOcc = ev.occupant | 0;
        const kind = typeof data.couchLobby === 'string' ? data.couchLobby : (data.couchLobby && data.couchLobby.action);
        if (!kind) return;
        const key = padKey(slot, true);
        const existing = infoByPad[key];
        if (existing && existing.occupant > 0 && evOcc > 0 && evOcc !== existing.occupant) {
          if (evOcc < existing.occupant) return;
          infoByPad[key] = makePadInfo(true, evOcc, null);
        }
        if (kind === 'start') {
          const host = hostSeat();
          if (host && host.remote && host.slot === slot && (!evOcc || !host.occupant || host.occupant === evOcc)) lobby.start();
          return;
        }
        ensureSeatForSlot(slot);
        const info = infoByPad[key] || (infoByPad[key] = makePadInfo(true, evOcc, null));
        info.remote = true;
        if (!info.occupant && evOcc > 0) info.occupant = evOcc;
        if (kind === 'ready') {
          if (typeof data.name === 'string') info.name = clipStr(data.name, 18);
          if (typeof data.color === 'string') info.color = clipStr(data.color, 24);
          info.ready = !!data.ready;
          info.readyExplicit = true;
        } else if (kind === 'name') {
          if (typeof data.name === 'string') info.name = clipStr(data.name, 18);
        } else if (kind === 'color') {
          if (typeof data.color === 'string') info.color = clipStr(data.color, 24);
        } else {
          return;
        }
        rebuildSeats();
        setStateSnapshot();
        fireChange();
        broadcast();
      }

      function padProfileHandler(slot, profile) {
        if (destroyed) return;
        const padIdx = slot | 0;
        const profOcc = padProfileOccupants[padIdx] | 0;
        const key = padKey(padIdx, true);
        const existing = infoByPad[key];
        if (existing && existing.occupant > 0 && profOcc > 0 && profOcc !== existing.occupant) {
          if (profOcc < existing.occupant) return;
          infoByPad[key] = makePadInfo(true, profOcc, null);
        }
        const info = infoByPad[key] || (infoByPad[key] = makePadInfo(true, profOcc, null));
        if (!info.occupant && profOcc > 0) info.occupant = profOcc;
        if (!info.name && profile && profile.name) info.name = String(profile.name);
        if (!info.color && profile && profile.color) info.color = String(profile.color);
        if (profile && profile.avatarImage) info.avatar = profile.avatarImage;
        if (findSeat(padIdx, true) < 0) return;
        rebuildSeats();
        setStateSnapshot();
        if (!isOpen) return;
        fireChange();
        broadcast();
      }

      function padConnectHandler(ev) {
        if (destroyed) return;
        const padIdx = ev.slot | 0;
        const occ = ev.occupant | 0;
        if (!(occ > 0)) return;
        const prof = global.CouchKit.getPadProfile(padIdx);
        const profOcc = padProfileOccupants[padIdx] | 0;
        const profOk = prof && (!profOcc || profOcc === occ);
        const key = padKey(padIdx, true);
        const existing = infoByPad[key];
        if (!existing) {
          infoByPad[key] = makePadInfo(true, occ, profOk ? prof : null);
        } else if (existing.occupant > 0 && existing.occupant !== occ) {
          if (occ < existing.occupant) return;
          infoByPad[key] = makePadInfo(true, occ, profOk ? prof : null);
        } else {
          existing.remote = true;
          existing.occupant = occ;
          if (profOk) {
            if (!existing.name && prof.name) existing.name = prof.name;
            if (!existing.color && prof.color) existing.color = prof.color;
            if (!existing.avatar && prof.avatarImage) existing.avatar = prof.avatarImage;
          }
        }
        if (findSeat(padIdx, true) < 0) return;
        rebuildSeats();
        setStateSnapshot();
        if (!isOpen) return;
        fireChange();
        broadcast();
      }

      // A different phone took the seat: start it from a blank player.
      function padReplacedHandler(ev) {
        if (destroyed) return;
        const padIdx = ev.slot | 0;
        const occ = ev.occupant | 0;
        const key = padKey(padIdx, true);
        const existing = infoByPad[key];
        if (existing && existing.occupant > 0 && occ > 0 && occ < existing.occupant) return;
        infoByPad[key] = makePadInfo(true, occ > 0 ? occ : 0, null);
        if (findSeat(padIdx, true) < 0) return;
        rebuildSeats();
        setStateSnapshot();
        if (!isOpen) return;
        fireChange();
        broadcast();
      }

      function padModeHandler() {
        if (destroyed) return;
        if (autoReadyOpt === null) {
          const nextReady = remoteAutoReady();
          let changed = false;
          const keys = Object.keys(infoByPad);
          for (let i = 0; i < keys.length; i++) {
            const info = infoByPad[keys[i]];
            if (info && info.remote && !info.readyExplicit && info.ready !== nextReady) {
              info.ready = nextReady;
              changed = true;
            }
          }
          if (changed) {
            const before = seatSignature();
            rebuildSeats();
            const after = seatSignature();
            setStateSnapshot();
            if (isOpen && before !== after) fireChange();
          }
        }
        // A phone mounting a widget layout on this switch needs the current snapshot even when
        // the seat signature is unchanged (e.g. explicit ready flags fixed across a
        // setPadHTML -> setPadLayout switch). broadcast() stays a no-op in 'html' mode.
        if (isOpen) broadcast();
      }

      addEventListener('padmessage', padMessageHandler);
      addEventListener('padconnect', padConnectHandler);
      addEventListener('padreplaced', padReplacedHandler);
      global.CouchKit.onPadProfile(padProfileHandler);
      padModeListeners.push(padModeHandler);

      // ---- Drawing ----
      function themed(theme, key, dflt) {
        return (theme && typeof theme[key] === 'string' && theme[key]) ? theme[key] : dflt;
      }

      function startCtaText(theme) {
        const state = lobby.state;
        const humans = state.humanCount;
        const ready = state.readyCount;
        const bots = fillBots ? Math.max(0, maxPlayers - humans) : 0;
        if (humans === 0) return 'WAITING FOR PLAYERS';
        if (humans < minPlayers) return humans + ' / ' + minPlayers + ' PLAYERS NEEDED';
        if (ready < humans) return ready + ' / ' + humans + ' READY';
        if (bots === 0) return humans === 1 ? 'START GAME' : 'START ' + humans + ' PLAYERS';
        if (humans === 1) return 'START SOLO (1 + ' + bots + ' BOT' + (bots === 1 ? '' : 'S') + ')';
        return 'START MATCH (' + humans + ' PLAYERS + ' + bots + ' BOT' + (bots === 1 ? '' : 'S') + ')';
      }

      function roundRectPath(ctx, x, y, w, h, r) {
        const rr = Math.min(r, w / 2, h / 2);
        ctx.beginPath();
        ctx.moveTo(x + rr, y);
        ctx.lineTo(x + w - rr, y);
        ctx.arcTo(x + w, y, x + w, y + rr, rr);
        ctx.lineTo(x + w, y + h - rr);
        ctx.arcTo(x + w, y + h, x + w - rr, y + h, rr);
        ctx.lineTo(x + rr, y + h);
        ctx.arcTo(x, y + h, x, y + h - rr, rr);
        ctx.lineTo(x, y + rr);
        ctx.arcTo(x, y, x + rr, y, rr);
        ctx.closePath();
      }

      function drawLobby(ctx, themeOpt) {
        if (!ctx || typeof ctx.fillRect !== 'function') return;
        const theme = themeOpt || {};
        const bg = themed(theme, 'bg', '#0b0d12');
        const panel = themed(theme, 'panel', '#161a24');
        const accent = themed(theme, 'accent', '#5ce1ff');
        const text = themed(theme, 'text', '#f2f4f8');
        const dim = themed(theme, 'dim', 'rgba(242,244,248,0.55)');
        const panelHi = 'rgba(255,255,255,0.06)';

        ctx.save();
        ctx.fillStyle = bg;
        ctx.fillRect(0, 0, 1280, 720);

        // Title
        ctx.fillStyle = text;
        ctx.font = '800 56px system-ui, sans-serif';
        ctx.textAlign = 'left';
        ctx.textBaseline = 'top';
        ctx.fillText(title, 60, 52);
        if (subtitle) {
          ctx.fillStyle = dim;
          ctx.font = '500 22px system-ui, sans-serif';
          ctx.fillText(subtitle, 60, 124);
        }

        // Left column: QR card + roster
        const leftX = 60, leftY = 180, leftW = 560;
        ctx.fillStyle = panel;
        roundRectPath(ctx, leftX, leftY, leftW, 230, 20);
        ctx.fill();
        ctx.strokeStyle = panelHi;
        ctx.lineWidth = 1;
        ctx.stroke();

        const padUrl = typeof global.CouchKit.padUrl === 'function' ? global.CouchKit.padUrl() : '';
        const qrSize = 180;
        const qrX = leftX + 25, qrY = leftY + 25;
        ctx.fillStyle = '#ffffff';
        roundRectPath(ctx, qrX - 8, qrY - 8, qrSize + 16, qrSize + 16, 12);
        ctx.fill();
        let drewQR = false;
        if (typeof global.CouchKit.drawQR === 'function') {
          drewQR = !!global.CouchKit.drawQR(ctx, padUrl || 'http://example.invalid/pad', qrX, qrY, qrSize, '#111111', '#ffffff');
        }
        if (!drewQR) {
          ctx.fillStyle = '#111111';
          ctx.font = 'bold 14px sans-serif';
          ctx.textAlign = 'center';
          ctx.textBaseline = 'middle';
          ctx.fillText('QR', qrX + qrSize / 2, qrY + qrSize / 2);
        }

        // Join URL + instructions
        ctx.fillStyle = text;
        ctx.font = 'bold 20px sans-serif';
        ctx.textAlign = 'left';
        ctx.textBaseline = 'top';
        ctx.fillText('JOIN WITH YOUR PHONE', qrX + qrSize + 32, qrY + 20);
        ctx.fillStyle = accent;
        ctx.font = 'bold 22px sans-serif';
        ctx.fillText(padUrl || 'SCANNING…', qrX + qrSize + 32, qrY + 54);
        ctx.fillStyle = dim;
        ctx.font = '16px sans-serif';
        ctx.fillText('Scan the code, or', qrX + qrSize + 32, qrY + 92);
        ctx.fillText('open the URL in Safari.', qrX + qrSize + 32, qrY + 114);

        // Seat roster (adapt row height when >4 seats so 6+ players stay inside 720p safe area)
        const rosterY = leftY + 248;
        ctx.fillStyle = dim;
        ctx.font = 'bold 14px sans-serif';
        ctx.textBaseline = 'top';
        ctx.fillText('PLAYERS', leftX, rosterY);
        const rosterTop = rosterY + 22;
        const rowGap = maxPlayers > 4 ? 5 : 8;
        const availH = 700 - rosterTop;
        const rowH = maxPlayers > 4
          ? Math.max(30, Math.min(44, Math.floor((availH - (maxPlayers - 1) * rowGap) / maxPlayers)))
          : 44;
        const badgeSz = Math.min(28, rowH - 10);
        const pillH = Math.min(24, rowH - 10);
        for (let i = 0; i < maxPlayers; i++) {
          const seat = seats[i];
          const y = rosterTop + i * (rowH + rowGap);
          ctx.fillStyle = panel;
          roundRectPath(ctx, leftX, y, leftW, rowH, 10);
          ctx.fill();
          // Color badge
          ctx.fillStyle = seat.kind === 'open' ? '#2a2f3b' : seat.color;
          roundRectPath(ctx, leftX + 10, y + (rowH - badgeSz) / 2, badgeSz, badgeSz, 6);
          ctx.fill();
          // Seat label
          ctx.fillStyle = text;
          ctx.font = (rowH < 38 ? 'bold 16px' : 'bold 18px') + ' sans-serif';
          ctx.textBaseline = 'middle';
          ctx.textAlign = 'left';
          const seatLabel = 'Seat ' + (i + 1);
          ctx.fillText(seatLabel, leftX + 48, y + rowH / 2);
          const nameText = seat.kind === 'human' ? (seat.name || ('Player ' + (i + 1)))
            : seat.kind === 'bot' ? (seat.name || 'Bot') : 'OPEN';
          ctx.fillStyle = seat.kind === 'open' ? dim : text;
          const nameSz = rowH < 38 ? 15 : 18;
          ctx.font = (seat.kind === 'open' ? 'italic ' + (nameSz - 1) + 'px' : nameSz + 'px') + ' sans-serif';
          ctx.fillText(nameText, leftX + 144, y + rowH / 2);
          // Tag
          let tag;
          if (seat.kind === 'bot') tag = 'BOT';
          else if (seat.kind === 'open') tag = 'OPEN';
          else tag = seat.remote ? 'PHONE' : 'TV';
          ctx.font = 'bold 11px sans-serif';
          ctx.textAlign = 'right';
          ctx.fillStyle = dim;
          ctx.fillText(tag, leftX + leftW - 108, y + rowH / 2);
          // Ready pill
          if (seat.ready && seat.kind === 'human') {
            ctx.fillStyle = '#1f9b55';
            roundRectPath(ctx, leftX + leftW - 88, y + (rowH - pillH) / 2, 74, pillH, pillH / 2);
            ctx.fill();
            ctx.fillStyle = '#ffffff';
            ctx.font = 'bold 11px sans-serif';
            ctx.textAlign = 'center';
            ctx.textBaseline = 'middle';
            ctx.fillText('READY', leftX + leftW - 51, y + rowH / 2);
          }
        }

        // Right column (height 500 aligns with left roster; adapts row pitch for 5+ settings)
        const rightX = 680, rightY = 180, rightW = 540, rightH = 500;
        ctx.fillStyle = panel;
        roundRectPath(ctx, rightX, rightY, rightW, rightH, 20);
        ctx.fill();
        ctx.strokeStyle = panelHi;
        ctx.stroke();

        const compactSettings = settingsSpec.length > 4;
        const settingStep = compactSettings ? 54 : 68;
        const settingRowH = compactSettings ? 46 : 60;
        const settingMid = settingRowH / 2;
        let cursorY = rightY + (compactSettings ? 24 : 32);
        // Settings
        for (let i = 0; i < settingsSpec.length; i++) {
          const spec = settingsSpec[i];
          const sel = selIndex === i;
          const value = settings[spec.key];
          const rowX = rightX + 24, rowW = rightW - 48;
          if (sel) {
            ctx.fillStyle = 'rgba(92,225,255,0.14)';
            roundRectPath(ctx, rowX - 8, cursorY - 4, rowW + 16, settingRowH, 12);
            ctx.fill();
          }
          ctx.fillStyle = text;
          ctx.font = (compactSettings ? 'bold 19px' : 'bold 20px') + ' sans-serif';
          ctx.textAlign = 'left';
          ctx.textBaseline = 'middle';
          ctx.fillText(spec.label, rowX, cursorY + settingMid - 4);
          ctx.fillStyle = sel ? accent : dim;
          ctx.font = 'bold 18px sans-serif';
          ctx.textAlign = 'center';
          ctx.fillText('‹', rowX + rowW - 224, cursorY + settingMid - 4);
          ctx.fillText('›', rowX + rowW - 8, cursorY + settingMid - 4);
          ctx.fillStyle = sel ? accent : text;
          ctx.font = (compactSettings ? 'bold 19px' : 'bold 20px') + ' sans-serif';
          ctx.textAlign = 'center';
          ctx.fillText(String(value), rowX + rowW - 116, cursorY + settingMid - 4);
          cursorY += settingStep;
        }

        // Start button (anchored cleanly above footer)
        const btnH = compactSettings ? 78 : 92;
        const btnY = Math.max(cursorY + 14, rightY + rightH - 44 - btnH);
        const btnX = rightX + 24;
        const btnW = rightW - 48;
        const canStart = lobby.state.canStart;
        const isStartFocused = selIndex === settingsSpec.length;
        ctx.fillStyle = canStart ? '#1f9b55' : '#2a2f3b';
        roundRectPath(ctx, btnX, btnY, btnW, btnH, 18);
        ctx.fill();
        if (isStartFocused) {
          ctx.strokeStyle = accent;
          ctx.lineWidth = 3;
          roundRectPath(ctx, btnX - 2, btnY - 2, btnW + 4, btnH + 4, 20);
          ctx.stroke();
        }
        ctx.fillStyle = canStart ? '#ffffff' : dim;
        ctx.font = 'bold 26px sans-serif';
        ctx.textAlign = 'center';
        ctx.textBaseline = 'middle';
        ctx.fillText(startCtaText(theme), btnX + btnW / 2, btnY + btnH / 2);

        // Footer
        ctx.fillStyle = dim;
        ctx.font = 'bold 14px sans-serif';
        ctx.textAlign = 'left';
        ctx.textBaseline = 'alphabetic';
        ctx.fillText('[MENU] HOME SCREEN', rightX + 24, rightY + rightH - 18);

        ctx.restore();
      }

      const lobby = {
        state: null,
        open() {
          if (destroyed || isOpen) return;
          isOpen = true;
          selIndex = settingsSpec.length;
          if (manageMenuExit) global.CouchKit.setMenuExitsApp(true);
          syncPadAssignments();
          rebuildSeats();
          setStateSnapshot();
          fireChange();
          broadcast();
        },
        close() {
          if (destroyed || !isOpen) return;
          isOpen = false;
          if (manageMenuExit) global.CouchKit.setMenuExitsApp(false);
          setStateSnapshot();
          fireChange();
        },
        start() {
          if (destroyed) return;
          const humans = humanSeats().map((s) => ({
            index: s.index, kind: 'human', slot: s.slot, name: s.name,
            color: s.color, avatar: s.avatar, ready: s.ready, remote: s.remote, occupant: s.occupant,
          }));
          const roster = humans.slice();
          if (fillBots && roster.length < maxPlayers) {
            const needed = maxPlayers - roster.length;
            const openIndices = [];
            for (let i = 0; i < maxPlayers; i++) if (seats[i].kind !== 'human') openIndices.push(i);
            for (let i = 0; i < needed && i < openIndices.length; i++) {
              const idx = openIndices[i];
              roster.push({
                index: idx, kind: 'bot', slot: -1,
                name: botNames[i % botNames.length],
                color: LOBBY_SEAT_COLORS[idx % LOBBY_SEAT_COLORS.length],
                avatar: null, ready: true, remote: false, occupant: 0,
              });
            }
          }
          roster.sort((a, b) => a.index - b.index);
          isOpen = false;
          if (manageMenuExit) global.CouchKit.setMenuExitsApp(false);
          if (playPhase) global.CouchKit.sendToPad(-1, { couchLayout: playPhase });
          setStateSnapshot();
          fireChange();
          if (onStart) {
            try { onStart(roster, Object.assign({}, settings)); } catch (e) { if (global.console) global.console.error(e); }
          }
        },
        setSetting(key, value) {
          const spec = settingsSpec.find((s) => s.key === key);
          if (!spec) return;
          const v = String(value);
          if (spec.options.indexOf(v) < 0) return;
          if (settings[key] === v) return;
          settings[key] = v;
          spec.value = v;
          setStateSnapshot();
          fireChange();
          broadcast();
        },
        cycleSetting(key, dir) {
          const spec = settingsSpec.find((s) => s.key === key);
          if (!spec) return;
          const cur = Math.max(0, spec.options.indexOf(settings[key]));
          const step = (dir | 0) < 0 ? -1 : 1;
          const n = spec.options.length;
          const next = (((cur + step) % n) + n) % n;
          this.setSetting(key, spec.options[next]);
        },
        handleInput(action) {
          if (destroyed) return;
          const rows = settingsSpec.length + 1;
          const maxIdx = rows - 1;
          if (action === 'up') {
            if (selIndex > 0) { selIndex--; global.CouchKit.playFoley('uiTick'); }
          } else if (action === 'down') {
            if (selIndex < maxIdx) { selIndex++; global.CouchKit.playFoley('uiTick'); }
          } else if (action === 'left' || action === 'right') {
            if (selIndex < settingsSpec.length) {
              const spec = settingsSpec[selIndex];
              this.cycleSetting(spec.key, action === 'left' ? -1 : 1);
              global.CouchKit.playFoley('uiTick');
            }
          } else if (action === 'select') {
            if (selIndex < settingsSpec.length) {
              const spec = settingsSpec[selIndex];
              this.cycleSetting(spec.key, 1);
              global.CouchKit.playFoley('uiTick');
            } else if (selIndex === settingsSpec.length) {
              if (lobby.state && lobby.state.canStart) {
                global.CouchKit.playFoley('confirm');
                this.start();
              }
            }
          } else if (action === 'back') {
            this.close();
          }
        },
        update(pads) {
          if (destroyed) return;
          if (!isOpen) {
            syncPadAssignments(pads);
            rebuildSeats();
            setStateSnapshot();
            return;
          }
          const before = seatSignature();
          syncPadAssignments(pads);
          rebuildSeats();
          const after = seatSignature();
          if (before !== after) {
            setStateSnapshot();
            fireChange();
            broadcast();
          } else {
            setStateSnapshot();
          }
        },
        draw(ctx, theme) {
          if (!lobby.state) setStateSnapshot();
          drawLobby(ctx, theme);
        },
        destroy() {
          if (destroyed) return;
          const wasOpen = isOpen;
          isOpen = false;
          destroyed = true;
          if (wasOpen && manageMenuExit) global.CouchKit.setMenuExitsApp(false);
          removeEventListener('padmessage', padMessageHandler);
          removeEventListener('padconnect', padConnectHandler);
          removeEventListener('padreplaced', padReplacedHandler);
          const modeIdx = padModeListeners.indexOf(padModeHandler);
          if (modeIdx >= 0) padModeListeners.splice(modeIdx, 1);
          // CouchKit.onPadProfile has no public remove; padProfileHandler now bails via `destroyed`.
        },
      };

      setStateSnapshot();
      return lobby;
    },
  };
})(typeof globalThis !== 'undefined' ? globalThis : this);
