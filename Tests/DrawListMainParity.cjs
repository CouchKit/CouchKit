'use strict';

// With no recording active every canvas call must behave as on main (9335ade): the same argument conversions
// in the same order and the same bridge calls. EXPECTED holds main's traces for these cases. Arguments the
// draw-list bridge appends (the destination of createPattern, the drawImage arity, the font flag of
// setTabularNums) are ignored by native outside a recording and are dropped before comparing.
const assert = require('node:assert/strict');
const fs = require('node:fs');
const vm = require('node:vm');

const DRAW_LIST_ARGS = { CREATE_PATTERN: 2, DRAW_IMG: 10, SET_TABULAR_NUMS: 2 };
function host(src, names) {
  const log = [];
  let id = 1;
  const g = { __log() {}, __now: () => 0 };
  const ret = {
    __CK_C_CREATE: () => id++, __CK_C_LOAD_IMAGE: () => [id++, 8, 8], __CK_C_MEASURE_TEXT: () => 10,
    __CK_C_MEASURE_TEXT_EX: () => [10, 0, 10, 0, 0, 0, 0], __CK_C_GET_TRANSFORM: () => [1, 0, 0, 1, 0, 0],
    __CK_C_CREATE_PATTERN: () => 7, __CK_C_DRAW_LIST_BEGIN: () => true, __CK_C_DRAW_LIST_END: () => [99, 1],
    __CK_C_IS_POINT_IN_PATH: () => true, __CK_C_IS_POINT_IN_STROKE: () => true, __CK_C_DRAW_LIST_SAVE: () => true,
    __CK_C_TO_DATA_URL: () => 'data:,x',
  };
  const fmt = v => (v && typeof v === 'object') ? (ArrayBuffer.isView(v) ? 'TA' : Array.isArray(v) ? JSON.stringify(v) : 'obj') : typeof v === 'number' && !Number.isFinite(v) ? String(v) : v;
  for (const n of names) {
    g[n] = (...a) => {
      if (n === '__CK_C_PATH_BATCH') log.push(['PATH_BATCH', Array.from(a[0].slice(0, a[1])).map(fmt)]);
      else log.push([n.slice(7), ...a.map(fmt)]);
      return ret[n] ? ret[n](...a) : undefined;
    };
  }
  vm.runInNewContext(src, g);
  return { g, log };
}
const T = (log, tag, v) => ({ valueOf() { log.push(['conv', tag]); return v; }, toString() { log.push(['str', tag]); return String(v); } });
const cases = {
  arc: (c, t) => c.arc(t('x', 1), t('y', 2), t('r', 3), t('s', 0), t('e', 1), t('ccw', 0)),
  arcTo: (c, t) => c.arcTo(t('x1', 1), t('y1', 2), t('x2', 3), t('y2', 4), t('r', 5)),
  ellipse: (c, t) => c.ellipse(t('x', 1), t('y', 2), t('rx', 3), t('ry', 4), t('rot', 0), t('s', 0), t('e', 1), t('ccw', 0)),
  roundRect: (c, t) => c.roundRect(t('x', 1), t('y', 2), t('w', 3), t('h', 4), t('r', 1)),
  roundRectArr: (c, t) => c.roundRect(t('x', 1), t('y', 2), t('w', 3), t('h', 4), [t('r0', 1), t('r1', 2)]),
  roundRectNeg: (c, t) => { try { c.roundRect(t('x', 1), t('y', 2), t('w', 3), t('h', 4), t('r', -1)); } catch (e) { return e.name; } },
  fillTextZero: (c, t) => c.fillText(t('txt', 'hi'), t('x', 1), t('y', 2), 0),
  fillTextW: (c, t) => c.fillText(t('txt', 'hi'), t('x', 1), t('y', 2), t('w', 5)),
  strokeTextZero: (c, t) => c.strokeText(t('txt', 'hi'), t('x', 1), t('y', 2), 0),
  fillRect: (c, t) => c.fillRect(t('x', 1), t('y', 2), t('w', 3), t('h', 4)),
  rect: (c, t) => c.rect(t('x', 1), t('y', 2), t('w', 3), t('h', 4)),
  lineTo: (c, t) => { c.moveTo(t('a', 0), t('b', 0)); c.lineTo(t('x', 1), t('y', 2)); c.stroke(); },
  curves: (c, t) => { c.quadraticCurveTo(t('a', 1), t('b', 2), t('c', 3), t('d', 4)); c.bezierCurveTo(t('a', 1), t('b', 2), t('c', 3), t('d', 4), t('e', 5), t('f', 6)); c.fill(); },
  transform: (c, t) => { c.translate(t('x', 1), t('y', 2)); c.scale(t('a', 2), t('b', 2)); c.rotate(t('r', 1)); c.transform(t('a', 1), t('b', 0), t('c', 0), t('d', 1), t('e', 0), t('f', 0)); c.setTransform(t('a', 1), t('b', 0), t('c', 0), t('d', 1), t('e', 0), t('f', 0)); },
  styles: (c, t) => { c.lineWidth = t('lw', 2); c.globalAlpha = t('ga', 0.5); c.font = t('font', '12px sans-serif'); c.textAlign = t('ta', 'center'); c.lineCap = t('lc', 'round'); c.miterLimit = t('ml', 3); c.shadowBlur = t('sb', 2); c.fillStyle = t('fs', '#f00'); },
  clearRect: (c, t) => c.clearRect(t('x', 1), t('y', 2), t('w', 3), t('h', 4)),
  proxyGradient: (c, t, g) => { const gr = c.createLinearGradient(0, 0, 1, 1); gr.addColorStop(0, 'red'); c.fillStyle = new Proxy(gr, {}); c.fillRect(0, 0, 1, 1); },
  proxyPattern: (c, t, g) => { const p = c.createPattern(c.canvas, 'repeat'); c.strokeStyle = new Proxy(p, {}); c.strokeRect(0, 0, 1, 1); },
  proxyPath: (c, t, g) => { const p = new g.Path2D(); p.rect(1, 2, 3, 4); c.fill(new Proxy(p, {})); c.stroke(Object.create(p)); },
  createPath: (c, t, g) => { const p = new g.Path2D(); p.arc(t('x', 1), t('y', 2), t('r', 3), t('s', 0), t('e', 1)); p.roundRect(t('x', 1), t('y', 2), t('w', 3), t('h', 4), t('r', 1)); c.fill(p, t('rule', 'evenodd')); },
  clipRule: (c, t) => { c.rect(0, 0, 2, 2); c.clip(t('rule', 'evenodd')); c.fill(t('rule', 'nonzero')); },
  measure: (c, t) => c.measureText(t('txt', 'abc')).width,
  pointIn: (c, t) => c.isPointInPath(t('x', 1), t('y', 2), t('r', 'nonzero')),
  imageData: (c, t) => { const d = c.createImageData(t('w', 2), t('h', 2)); c.putImageData(d, t('x', 1), t('y', 2)); c.getImageData(t('x', 0), t('y', 0), t('w', 1), t('h', 1)); },
  saveRestore: (c, t) => { c.save(); c.fillStyle = '#0f0'; c.restore(); c.reset && c.reset(); },
  gradient: (c, t) => { const gr = c.createRadialGradient(t('a', 0), t('b', 0), t('c', 1), t('d', 1), t('e', 1), t('f', 2)); gr.addColorStop(t('o', 0.5), t('col', 'red')); c.fillStyle = gr; c.fillRect(0, 0, 1, 1); },

  rrNum: (c, t) => c.roundRect(t('x', 1), t('y', 2), t('w', 3), t('h', 4), 1),
  rrArr: (c, t) => c.roundRect(t('x', 1), t('y', 2), t('w', 3), t('h', 4), [1, 2]),
  rrPoint: (c, t) => c.roundRect(t('x', 1), t('y', 2), t('w', 3), t('h', 4), [{ x: t('px', 1) }]),
  rrUndef: (c, t) => c.roundRect(t('x', 1), t('y', 2), t('w', 3), t('h', 4)),
  rrNegNum: (c, t) => c.roundRect(t('x', 1), t('y', 2), t('w', 3), t('h', 4), -1),
  arcNeg: (c, t) => c.arc(t('x', 1), t('y', 2), t('r', -3), t('s', 0), t('e', 1)),
  ellipseNoEnd: (c, t) => c.ellipse(t('x', 1), t('y', 2), t('rx', 3), t('ry', 4), t('rot', 0), t('s', 0)),
  pathMethods: (c, t, g) => { const p = new g.Path2D(); p.moveTo(t('a', 0), t('b', 0)); p.arcTo(t('x1', 1), t('y1', 2), t('x2', 3), t('y2', 4), t('r', 5)); p.ellipse(t('x', 1), t('y', 2), t('rx', 3), t('ry', 4), t('rot', 0), t('s', 0), t('e', 1)); p.roundRect(t('x', 1), t('y', 2), t('w', 3), t('h', 4), [1, 2]); p.rect(t('x', 1), t('y', 2), t('w', 3), t('h', 4)); p.closePath(); c.stroke(p); c.fill(p); },
  textNoMax: (c, t) => { c.fillText(t('txt', 'hi'), t('x', 1), t('y', 2)); c.strokeText(t('txt', 'hi'), t('x', 1), t('y', 2), t('w', 7)); },
  textNaN: (c, t) => c.fillText(t('txt', 'hi'), t('x', 1), t('y', 2), t('w', NaN)),
  strokeRect: (c, t) => c.strokeRect(t('x', 1), t('y', 2), t('w', 3), t('h', 4)),
  getImg: (c, t) => { const d = c.getImageData(t('x', 0), t('y', 0), t('w', 1), t('h', 1)); return [typeof d.width, d.data.length]; },
  createImg: (c, t) => { const d = c.createImageData(t('w', 2), t('h', 2)); return [typeof d.width, d.data.length]; },
  putDirty: (c, t) => { const d = c.createImageData(2, 2); c.putImageData(d, t('x', 1), t('y', 2), t('dx', 0), t('dy', 0), t('dw', 1), t('dh', 1)); },
  inStroke: (c, t) => c.isPointInStroke(t('x', 1), t('y', 2)),
  moreStyles: (c, t) => { c.textBaseline = t('tb', 'middle'); c.lineJoin = t('lj', 'round'); c.globalCompositeOperation = t('gco', 'multiply'); c.imageSmoothingEnabled = t('ise', 0); c.imageSmoothingQuality = t('isq', 'high'); c.shadowOffsetX = t('sx', 1); c.shadowOffsetY = t('sy', 1); c.shadowColor = t('sc', 'red'); c.direction = t('dir', 'rtl'); c.letterSpacing = t('ls', '2px'); c.filter = t('fl', 'blur(2px)'); c.fontVariantNumeric = t('fvn', 'tabular-nums'); c.strokeStyle = t('ss', '#00f'); },
  setTransformObj: (c, t) => { c.setTransform({ a: t('a', 1), b: t('b', 0), c: t('c', 0), d: t('d', 1), e: t('e', 3), f: t('f', 4) }); return c.getTransform().e; },
  patternTransform: (c, t, g) => { const p = c.createPattern(c.canvas, t('rep', 'repeat')); p.setTransform({ a: t('a', 2), b: 0, c: 0, d: 2, e: 0, f: 0 }); c.fillStyle = p; c.fillRect(0, 0, 1, 1); },
  linearGrad: (c, t) => { const gr = c.createLinearGradient(t('a', 0), t('b', 0), t('c', 1), t('d', 1)); gr.addColorStop(t('o', 0), t('col', 'blue')); c.strokeStyle = gr; c.stroke(); },
  clipPath: (c, t, g) => { const p = new g.Path2D(); p.rect(0, 0, 2, 2); c.clip(p, t('rule', 'evenodd')); },
  fillRuleObj: (c, t) => { c.rect(0, 0, 2, 2); c.fill(t('rule', 'evenodd')); c.clip(t('rule', 'evenodd')); },
};

function traces(source) {
  const names = [...new Set(source.match(/__CK_C_[A-Z0-9_]+/g))];
  const out = {};
  for (const [name, fn] of Object.entries(cases)) {
    const { g, log } = host(source, names);
    const cv = g.document.createElement('canvas'); cv.width = cv.height = 16;
    const c = cv.getContext('2d');
    c.measureText('flush');
    log.length = 0;
    let r;
    try { r = fn(c, (tag, v) => T(log, tag, v), g, log); } catch (e) { r = 'THREW ' + e.name + ': ' + e.message; }
    c.measureText('flush');
    out[name] = { r: r === undefined ? null : r, log: log.map(e => {
      e = e.slice(0, (DRAW_LIST_ARGS[e[0]] ?? e.length) + 1);
      while (e.length && e[e.length - 1] === undefined) e.pop();
      return e;
    }) };
  }
  return JSON.parse(JSON.stringify(out));
}

// Generated from main's couchkit-shim.js with traces().
const EXPECTED = {"arc":{"r":null,"log":[["conv","r"],["conv","x"],["conv","y"],["conv","r"],["conv","s"],["conv","e"],["PATH_BATCH",[9,2,1,2,3,0,1,1]],["MEASURE_TEXT",2,"flush"]]},"arcTo":{"r":null,"log":[["conv","r"],["conv","x1"],["conv","y1"],["conv","x2"],["conv","y2"],["conv","r"],["PATH_BATCH",[7,2,1,2,3,4,5]],["MEASURE_TEXT",2,"flush"]]},"ellipse":{"r":null,"log":[["conv","rx"],["conv","ry"],["conv","x"],["conv","y"],["conv","rx"],["conv","ry"],["conv","rot"],["conv","s"],["conv","e"],["PATH_BATCH",[10,2,1,2,3,4,0,0,1,1]],["MEASURE_TEXT",2,"flush"]]},"roundRect":{"r":null,"log":[["conv","x"],["conv","y"],["conv","w"],["conv","h"],["MEASURE_TEXT",2,"flush"]]},"roundRectArr":{"r":null,"log":[["conv","x"],["conv","y"],["conv","w"],["conv","h"],["MEASURE_TEXT",2,"flush"]]},"roundRectNeg":{"r":null,"log":[["conv","x"],["conv","y"],["conv","w"],["conv","h"],["MEASURE_TEXT",2,"flush"]]},"fillTextZero":{"r":null,"log":[["MEASURE_TEXT",2,"flush"]]},"fillTextW":{"r":null,"log":[["conv","w"],["str","txt"],["conv","x"],["conv","y"],["FILL_TEXT",2,"hi",1,2,5],["MEASURE_TEXT",2,"flush"]]},"strokeTextZero":{"r":null,"log":[["MEASURE_TEXT",2,"flush"]]},"fillRect":{"r":null,"log":[["conv","x"],["conv","y"],["conv","w"],["conv","h"],["FILL_RECT",2,1,2,3,4],["MEASURE_TEXT",2,"flush"]]},"rect":{"r":null,"log":[["conv","x"],["conv","y"],["conv","w"],["conv","h"],["PATH_BATCH",[8,2,1,2,3,4]],["MEASURE_TEXT",2,"flush"]]},"lineTo":{"r":null,"log":[["conv","a"],["conv","b"],["conv","x"],["conv","y"],["PATH_BATCH",[2,2,0,0,3,2,1,2]],["STROKE",2],["MEASURE_TEXT",2,"flush"]]},"curves":{"r":null,"log":[["conv","a"],["conv","b"],["conv","c"],["conv","d"],["conv","a"],["conv","b"],["conv","c"],["conv","d"],["conv","e"],["conv","f"],["PATH_BATCH",[5,2,1,2,3,4,6,2,1,2,3,4,5,6]],["FILL",2,0],["MEASURE_TEXT",2,"flush"]]},"transform":{"r":null,"log":[["conv","x"],["conv","y"],["TRANSLATE",2,1,2],["conv","a"],["conv","b"],["SCALE",2,2,2],["conv","r"],["ROTATE",2,1],["conv","a"],["conv","b"],["conv","c"],["conv","d"],["conv","e"],["conv","f"],["TRANSFORM",2,1,0,0,1,0,0],["SET_TRANSFORM",2,1,0,0,1,0,0],["MEASURE_TEXT",2,"flush"]]},"styles":{"r":null,"log":[["conv","lw"],["SET_LW",2,2],["conv","ga"],["SET_ALPHA",2,0.5],["str","font"],["SET_FONT",2,"sans-serif",12,400,false],["SET_TABULAR_NUMS",2,false],["str","ta"],["str","ta"],["SET_TEXT_ALIGN",2,1],["str","lc"],["str","lc"],["SET_LINE_CAP",2,1],["conv","ml"],["SET_MITER",2,3],["conv","sb"],["SET_SHADOW",2,2,0,0,0,0,0,0],["MEASURE_TEXT",2,"flush"]]},"clearRect":{"r":null,"log":[["conv","x"],["conv","y"],["conv","w"],["conv","h"],["CLEAR_RECT",2,1,2,3,4],["MEASURE_TEXT",2,"flush"]]},"proxyGradient":{"r":null,"log":[["SET_PAINT_GRADIENT",2,false,0,"[0,0,1,1]","[0,255,0,0,255]"],["FILL_RECT",2,0,0,1,1],["MEASURE_TEXT",2,"flush"]]},"proxyPattern":{"r":null,"log":[["CREATE_PATTERN",2,0],["SET_PAINT_PATTERN",2,true,7,"[1,0,0,1,0,0]"],["STROKE_RECT",2,0,0,1,1],["MEASURE_TEXT",2,"flush"]]},"proxyPath":{"r":null,"log":[["PATH_STASH",2],["PATH_BATCH",[8,2,1,2,3,4]],["FILL",2,0],["PATH_UNSTASH",2],["PATH_STASH",2],["PATH_BATCH",[8,2,1,2,3,4]],["STROKE",2],["PATH_UNSTASH",2],["MEASURE_TEXT",2,"flush"]]},"createPath":{"r":null,"log":[["conv","r"],["PATH_STASH",2],["conv","r"],["conv","x"],["conv","y"],["conv","r"],["conv","s"],["conv","e"],["conv","x"],["conv","y"],["conv","w"],["conv","h"],["PATH_BATCH",[9,2,1,2,3,0,1,0]],["FILL",2,0],["PATH_UNSTASH",2],["MEASURE_TEXT",2,"flush"]]},"clipRule":{"r":null,"log":[["PATH_BATCH",[8,2,0,0,2,2]],["CLIP",2,0],["FILL",2,0],["MEASURE_TEXT",2,"flush"]]},"measure":{"r":10,"log":[["str","txt"],["MEASURE_TEXT",2,"abc"],["MEASURE_TEXT",2,"flush"]]},"pointIn":{"r":true,"log":[["conv","x"],["conv","y"],["IS_POINT_IN_PATH",2,1,2,0],["MEASURE_TEXT",2,"flush"]]},"imageData":{"r":null,"log":[["conv","x"],["conv","y"],["PUT_IMG",2,"TA",0,0,1,2,0,0,0,0],["conv","w"],["conv","h"],["conv","x"],["conv","y"],["conv","w"],["conv","h"],["GET_IMG",2,"TA",0,0,1,1],["MEASURE_TEXT",2,"flush"]]},"saveRestore":{"r":null,"log":[["SAVE",2],["SET_FILL",2,0,255,0,255],["RESTORE",2],["RESET",2],["MEASURE_TEXT",2,"flush"]]},"gradient":{"r":null,"log":[["conv","a"],["conv","b"],["conv","c"],["conv","d"],["conv","e"],["conv","f"],["conv","o"],["str","col"],["SET_PAINT_GRADIENT",2,false,1,"[0,0,1,1,1,2]","[0.5,255,0,0,255]"],["FILL_RECT",2,0,0,1,1],["MEASURE_TEXT",2,"flush"]]},"rrNum":{"r":null,"log":[["conv","x"],["conv","y"],["conv","w"],["conv","h"],["conv","x"],["conv","y"],["conv","w"],["conv","h"],["PATH_BATCH",[11,2,1,2,3,4,1]],["MEASURE_TEXT",2,"flush"]]},"rrArr":{"r":null,"log":[["conv","x"],["conv","y"],["conv","w"],["conv","h"],["conv","x"],["conv","y"],["conv","w"],["conv","h"],["PATH_BATCH",[12,2,1,2,3,4,1,2,1,2]],["MEASURE_TEXT",2,"flush"]]},"rrPoint":{"r":null,"log":[["conv","px"],["conv","x"],["conv","y"],["conv","w"],["conv","h"],["conv","x"],["conv","y"],["conv","w"],["conv","h"],["PATH_BATCH",[11,2,1,2,3,4,1]],["MEASURE_TEXT",2,"flush"]]},"rrUndef":{"r":null,"log":[["conv","x"],["conv","y"],["conv","w"],["conv","h"],["conv","x"],["conv","y"],["conv","w"],["conv","h"],["PATH_BATCH",[11,2,1,2,3,4,0]],["MEASURE_TEXT",2,"flush"]]},"rrNegNum":{"r":"THREW RangeError: roundRect: negative radius","log":[["conv","x"],["conv","y"],["conv","w"],["conv","h"],["MEASURE_TEXT",2,"flush"]]},"arcNeg":{"r":"THREW IndexSizeError: arc: negative radius","log":[["conv","r"],["MEASURE_TEXT",2,"flush"]]},"ellipseNoEnd":{"r":null,"log":[["conv","rx"],["conv","ry"],["conv","x"],["conv","y"],["conv","rx"],["conv","ry"],["conv","rot"],["conv","s"],["PATH_BATCH",[10,2,1,2,3,4,0,0,6.283185307179586,0]],["MEASURE_TEXT",2,"flush"]]},"pathMethods":{"r":null,"log":[["conv","r"],["conv","rx"],["conv","ry"],["PATH_STASH",2],["conv","a"],["conv","b"],["conv","r"],["conv","x1"],["conv","y1"],["conv","x2"],["conv","y2"],["conv","r"],["conv","rx"],["conv","ry"],["conv","x"],["conv","y"],["conv","rx"],["conv","ry"],["conv","rot"],["conv","s"],["conv","e"],["conv","x"],["conv","y"],["conv","w"],["conv","h"],["conv","x"],["conv","y"],["conv","w"],["conv","h"],["conv","x"],["conv","y"],["conv","w"],["conv","h"],["PATH_BATCH",[2,2,0,0,7,2,1,2,3,4,5,10,2,1,2,3,4,0,0,1,0,12,2,1,2,3,4,1,2,1,2,8,2,1,2,3,4,4,2]],["STROKE",2],["PATH_UNSTASH",2],["PATH_STASH",2],["conv","a"],["conv","b"],["conv","r"],["conv","x1"],["conv","y1"],["conv","x2"],["conv","y2"],["conv","r"],["conv","rx"],["conv","ry"],["conv","x"],["conv","y"],["conv","rx"],["conv","ry"],["conv","rot"],["conv","s"],["conv","e"],["conv","x"],["conv","y"],["conv","w"],["conv","h"],["conv","x"],["conv","y"],["conv","w"],["conv","h"],["conv","x"],["conv","y"],["conv","w"],["conv","h"],["PATH_BATCH",[2,2,0,0,7,2,1,2,3,4,5,10,2,1,2,3,4,0,0,1,0,12,2,1,2,3,4,1,2,1,2,8,2,1,2,3,4,4,2]],["FILL",2,0],["PATH_UNSTASH",2],["MEASURE_TEXT",2,"flush"]]},"textNoMax":{"r":null,"log":[["str","txt"],["conv","x"],["conv","y"],["FILL_TEXT",2,"hi",1,2,-1],["conv","w"],["str","txt"],["conv","x"],["conv","y"],["STROKE_TEXT",2,"hi",1,2,7],["MEASURE_TEXT",2,"flush"]]},"textNaN":{"r":null,"log":[["conv","w"],["MEASURE_TEXT",2,"flush"]]},"strokeRect":{"r":null,"log":[["conv","x"],["conv","y"],["conv","w"],["conv","h"],["STROKE_RECT",2,1,2,3,4],["MEASURE_TEXT",2,"flush"]]},"getImg":{"r":["object",4],"log":[["conv","w"],["conv","h"],["conv","x"],["conv","y"],["conv","w"],["conv","h"],["GET_IMG",2,"TA",0,0,1,1],["MEASURE_TEXT",2,"flush"]]},"createImg":{"r":["undefined",0],"log":[["MEASURE_TEXT",2,"flush"]]},"putDirty":{"r":null,"log":[["conv","dx"],["conv","dy"],["conv","dw"],["conv","dh"],["conv","x"],["conv","y"],["PUT_IMG",2,"TA",2,2,1,2,0,0,1,1],["MEASURE_TEXT",2,"flush"]]},"inStroke":{"r":true,"log":[["conv","x"],["conv","y"],["IS_POINT_IN_STROKE",2,1,2],["MEASURE_TEXT",2,"flush"]]},"moreStyles":{"r":null,"log":[["str","tb"],["str","tb"],["SET_TEXT_BASELINE",2,2],["str","lj"],["str","lj"],["SET_LINE_JOIN",2,1],["str","gco"],["SET_COMP",2,11],["SET_SMOOTH",2,true],["conv","sx"],["SET_SHADOW",2,0,1,0,0,0,0,0],["conv","sy"],["SET_SHADOW",2,0,1,1,0,0,0,0],["str","ls"],["SET_LETTER_SPACING",2,2],["str","fl"],["SET_FILTER",2,"[0,2]"],["str","fvn"],["SET_TABULAR_NUMS",2,true],["MEASURE_TEXT",2,"flush"]]},"setTransformObj":{"r":0,"log":[["conv","a"],["conv","b"],["conv","c"],["conv","d"],["conv","e"],["conv","f"],["SET_TRANSFORM",2,1,0,0,1,3,4],["GET_TRANSFORM",2],["MEASURE_TEXT",2,"flush"]]},"patternTransform":{"r":null,"log":[["str","rep"],["CREATE_PATTERN",2,0],["conv","a"],["SET_PAINT_PATTERN",2,false,7,"[2,0,0,2,0,0]"],["FILL_RECT",2,0,0,1,1],["MEASURE_TEXT",2,"flush"]]},"linearGrad":{"r":null,"log":[["conv","a"],["conv","b"],["conv","c"],["conv","d"],["conv","o"],["str","col"],["SET_PAINT_GRADIENT",2,true,0,"[0,0,1,1]","[0,0,0,255,255]"],["STROKE",2],["MEASURE_TEXT",2,"flush"]]},"clipPath":{"r":null,"log":[["PATH_STASH",2],["PATH_BATCH",[8,2,0,0,2,2]],["CLIP",2,0],["PATH_UNSTASH",2],["MEASURE_TEXT",2,"flush"]]},"fillRuleObj":{"r":null,"log":[["PATH_BATCH",[8,2,0,0,2,2]],["FILL",2,0],["CLIP",2,0],["MEASURE_TEXT",2,"flush"]]}};

exports.traces = traces;
exports.check = (path = 'Sources/CouchKit/Resources/couchkit-shim.js') => {
  const actual = traces(fs.readFileSync(path, 'utf8'));
  const failures = [];
  for (const name of Object.keys(EXPECTED)) {
    try { assert.deepEqual(actual[name], EXPECTED[name]); } catch (err) { failures.push(name + ': ' + err.message.slice(0, 600)); }
  }
  assert.equal(Object.keys(actual).length, Object.keys(EXPECTED).length, 'every case has a main trace');
  if (failures.length) throw Error(failures.join('\n'));
  console.log(Object.keys(EXPECTED).length, 'calls match main');
};
