'use strict';

// Batched Node runner for the browser CouchDrawList fallback in Examples/web-play.html.
// Loads and compiles the fallback block once, then executes every case in an isolated VM context.

const fs = require('fs');
const path = require('path');
const vm = require('vm');

const repoRoot = path.resolve(__dirname, '..');
const htmlPath = path.join(repoRoot, 'Examples', 'web-play.html');
const html = fs.readFileSync(htmlPath, 'utf8');

const startMarker = '// ---- Browser CouchDrawList fallback';
const endMarker = '// Keyboard modal boundaries in embedded mode';
const startIndex = html.indexOf(startMarker);
const endIndex = html.indexOf(endMarker);
if (startIndex < 0 || endIndex < 0 || startIndex >= endIndex) {
  throw new Error('Could not locate Browser CouchDrawList fallback block in Examples/web-play.html');
}

const fallbackJS = html.slice(startIndex, endIndex);
const instrumentedFallback = fallbackJS.replace(
  'const runtime = createCanvasRuntime',
  'globalThis.probe = { model, batches: [], sources: [], get api() { return browserCanvas; } }; ' +
  'for (const key of ["__CK_C_DRAW_IMG", "__CK_C_CREATE_PATTERN"]) { const fn = callbacks[key]; ' +
  'callbacks[key] = (...args) => { probe.sources.push(key); return fn(...args); }; } ' +
  'const batch = callbacks.__CK_C_PATH_BATCH; ' +
  'callbacks.__CK_C_PATH_BATCH = (q,n) => { probe.batches.push(n); batch(q,n); }; ' +
  'const runtime = createCanvasRuntime'
);
const compiledFallback = new vm.Script(instrumentedFallback, { filename: 'web-play-fallback.js' });

function createHarness() {
  const ops = [];
  class Path2D {
    constructor(src) { this.cmds = src && typeof src !== 'string' ? src.cmds.map((c) => c.slice()) : []; }
    rect(x, y, w, h) { this.cmds.push(['rect', x, y, w, h]); }
    moveTo(x, y) { this.cmds.push(['moveTo', x, y]); }
    lineTo(x, y) { this.cmds.push([this.cmds.length ? 'lineTo' : 'moveTo', x, y]); }
    closePath() { this.cmds.push(['closePath']); }
    ellipse(...args) { this.cmds.push(['ellipse', ...args]); }
    bezierCurveTo(...args) { this.cmds.push(['bezierCurveTo', ...args]); }
    quadraticCurveTo(...args) { this.cmds.push(['quadraticCurveTo', ...args]); }
    roundRect(x, y, w, h, r) { this.cmds.push(['roundRect', x, y, w, h, JSON.parse(JSON.stringify(r))]); }
    addPath(other, m) {
      const tx = m ? (m.e || 0) : 0, ty = m ? (m.f || 0) : 0;
      for (const c of other.cmds) {
        if (c[0] === 'rect') this.cmds.push(['rect', c[1] + tx, c[2] + ty, c[3], c[4]]);
        else if (c[0] === 'moveTo' || c[0] === 'lineTo') this.cmds.push([c[0], c[1] + tx, c[2] + ty]);
        else this.cmds.push(c.slice());
      }
    }
  }
  class DOMMatrix {
    constructor(init) {
      const m = Array.isArray(init) ? init : [1, 0, 0, 1, 0, 0];
      this.a = m[0]; this.b = m[1]; this.c = m[2]; this.d = m[3]; this.e = m[4]; this.f = m[5];
    }
  }
  // Like the DOM, canvas setters reject receivers that are not canvas elements and reset drawing state.
  const trace = [];
  const canvases = new WeakSet();
  function brand(target) { if (!canvases.has(target)) throw new TypeError('Illegal invocation'); }
  class HTMLCanvasElement {
    constructor() { this._w = 100; this._h = 100; canvases.add(this); }
    get width() { return this._w; }
    set width(v) { brand(this); trace.push(['reset']); this._w = v; }
    get height() { return this._h; }
    set height(v) { brand(this); trace.push(['reset']); this._h = v; }
    getContext() { return new CanvasRenderingContext2D(this); }
    toDataURL() { return 'data:image/png;base64,test'; }
  }
  // Model the canvas setter's ignore-on-invalid behavior for the fixture's color subset.
  const color = /^(#[0-9a-f]{6}|red|rgb[(][0-9, ]+[)])$/i;
  class CanvasRenderingContext2D {
    constructor(canvas) {
      this.canvas = canvas;
      this._fillStyle = '#000000';
      this._strokeStyle = '#000000';
      this._globalAlpha = 1;
      this._font = '16px sans-serif';
      this._shadowBlur = 0;
      this._shadowColor = 'rgba(0, 0, 0, 0)';
      this._shadowOffsetX = 0;
      this._shadowOffsetY = 0;
      this._filter = 'none';
      this._mat = [1, 0, 0, 1, 0, 0];
      this._stack = [];
      this._dash = [];
      this.liveBeginPathCalls = 0;
    }
    get fillStyle() { return this._fillStyle; }
    set fillStyle(v) { if (typeof v === 'object' || color.test(v)) this._fillStyle = v; }
    get strokeStyle() { return this._strokeStyle; }
    set strokeStyle(v) { if (typeof v === 'object' || color.test(v)) this._strokeStyle = v; }
    get globalAlpha() { return this._globalAlpha; }
    set globalAlpha(v) { this._globalAlpha = v; }
    get font() { return this._font; }
    set font(v) { this._font = v; }
    get shadowBlur() { return this._shadowBlur; }
    set shadowBlur(v) { this._shadowBlur = v; }
    get shadowColor() { return this._shadowColor; }
    set shadowColor(v) { this._shadowColor = v; }
    get shadowOffsetX() { return this._shadowOffsetX; }
    set shadowOffsetX(v) { this._shadowOffsetX = v; }
    get shadowOffsetY() { return this._shadowOffsetY; }
    set shadowOffsetY(v) { this._shadowOffsetY = v; }
    get filter() { return this._filter; }
    set filter(v) { this._filter = v; }
    save() { this._stack.push({ f: this._fillStyle, stroke: this._strokeStyle, a: this._globalAlpha, m: this._mat.slice(), sb: this._shadowBlur }); }
    restore() { const s = this._stack.pop(); if (s) { this._fillStyle = s.f; this._strokeStyle = s.stroke; this._globalAlpha = s.a; this._mat = s.m; this._shadowBlur = s.sb; } }
    translate(x, y) { this._mat[4] += this._mat[0] * x + this._mat[2] * y; this._mat[5] += this._mat[1] * x + this._mat[3] * y; }
    scale(x, y) { this._mat[0] *= x; this._mat[3] *= y; }
    rotate() {}
    transform(a, b, c, d, e, f) { this._mat = [a, b, c, d, this._mat[4] + e, this._mat[5] + f]; }
    setTransform(m) { this._mat = [m.a, m.b, m.c, m.d, m.e, m.f]; }
    resetTransform() { this._mat = [1, 0, 0, 1, 0, 0]; }
    getTransform() { return new DOMMatrix(this._mat); }
    getLineDash() { return this._dash.slice(); }
    setLineDash(d) { this._dash = d.slice(); }
    beginPath() { this.liveBeginPathCalls++; }
    rect(...args) { trace.push(['rect', ...args]); }
    moveTo() {}
    lineTo() {}
    closePath() {}
    arcTo() {}
    quadraticCurveTo() {}
    roundRect() {}
    createLinearGradient() { return { addColorStop() {} }; }
    clip() { ops.push(['clip']); }
    putImageData() { ops.push(['putImageData']); }
    createPattern() { return { setTransform() {} }; }
    strokeText(...args) { ops.push(['strokeText', ...args]); }
    strokeRect(...args) { ops.push(['strokeRect', ...args, this._strokeStyle]); }
    clearRect(...args) { ops.push(['clearRect', ...args]); }
    fillText(...args) { ops.push(['fillText', ...args]); }
    fillRect(x, y, w, h) { ops.push(['fillRect', x, y, w, h, this._fillStyle, this._mat[4]]); }
    fill(p, rule) { if (typeof p === 'string') { rule = p; p = null; } ops.push(['fill', p ? p.cmds.slice() : null, rule || 'nonzero', this._fillStyle, this._mat[4]]); }
    stroke(p) { ops.push(['stroke', p ? p.cmds.slice() : null, this._mat[4]]); }
    drawImage(img, ...args) { drawn.push(img._url ?? img); ops.push(['drawImage', img.width, img.height, ...args]); }
    measureText(txt) { return { width: (this._font.includes('32px') ? 20 : 10) * txt.length }; }
    createImageData(w, h) { return { width: +w, height: +h }; }
    getImageData() { return { data: new Uint8ClampedArray(4) }; }
    isPointInPath() { return true; }
    isPointInStroke() { return true; }
  }
  for (const prop of ['lineCap', 'lineJoin', 'textAlign', 'textBaseline', 'globalCompositeOperation', 'letterSpacing']) {
    Object.defineProperty(CanvasRenderingContext2D.prototype, prop, {
      configurable: true,
      get() { return this['_' + prop]; },
      set(v) { this['_' + prop] = v; },
    });
  }
  // Like the DOM, image accessors reject receivers that are not image elements. An element with a URL
  // decodes to 8 × 8 unless the test sizes it.
  const images = new WeakSet();
  const drawn = [];
  class HTMLImageElement {
    constructor() { images.add(this); }
    set src(url) { if (!images.has(this)) throw new TypeError('Illegal invocation'); this._url = url; }
    get src() { if (!images.has(this)) throw new TypeError('Illegal invocation'); return this._url; }
    get naturalWidth() { return this.width ?? (this._url ? 8 : 0); }
    get naturalHeight() { return this.height ?? (this._url ? 8 : 0); }
  }
  class ImageBitmap {
    constructor(w, h) { this._w = w; this._h = h; }
    get width() { return this._w; }
    get height() { return this._h; }
    close() { this._w = this._h = 0; }
  }
  const sandbox = {
    CanvasRenderingContext2D, HTMLCanvasElement, Path2D, DOMMatrix, HTMLImageElement, Image: HTMLImageElement,
    ImageBitmap, createImageBitmap: (source) => Promise.resolve(new ImageBitmap(source.width, source.height)),
    ImageData: class ImageData {},
    document: { createElement: () => new HTMLCanvasElement() },
  };
  vm.createContext(sandbox);
  compiledFallback.runInContext(sandbox);

  const canvas = new HTMLCanvasElement();
  const ctx = canvas.getContext('2d');
  return { sandbox, ops, trace, drawn, canvas, ctx, HTMLCanvasElement };
}

const cases = [
  ['browserDifferentialAgainstShimBridge', ({ sandbox, ops }) => {
    require('./DrawListDifferential.cjs')({ sandbox, ops });
  }],
  ['browserSourceIdentityAndGenerations', ({ sandbox, ops }) => {
    require('./DrawListOrdering.cjs').handles({ sandbox, ops });
  }],
  ['recordingArgumentsRunNoUserCodeOnBothHosts', ({ sandbox, ops, drawn }) => {
    require('./DrawListOrdering.cjs').isolation({ sandbox, ops, drawn });
  }],
  ['recordingRejectsArraysBeforeReadingThemOnBothHosts', ({ sandbox, ops }) => {
    require('./DrawListOrdering.cjs').arrays({ sandbox, ops });
  }],
  ['livePath2DCannotBeginRecordingAndRecordedPathsArePrimitiveOnBothHosts', ({ sandbox, ops }) => {
    require('./DrawListOrdering.cjs').livePaths({ sandbox, ops });
  }],
  ['livePath2DConvertsInsidePathStash', () => {
    require('./DrawListOrdering.cjs').pathOrder();
  }],
  ['drawPadBadgeIgnoresExtraArgumentsOnBothHosts', ({ sandbox, ops }) => {
    require('./DrawListOrdering.cjs').badges({ sandbox, ops });
  }],
  ['forgedDrawListHandlesThrowWithoutTrapsOnBothHosts', ({ sandbox, ops }) => {
    require('./DrawListOrdering.cjs').listBrands({ sandbox, ops });
  }],
  ['listConstructorCannotMintHandlesOnBothHosts', ({ sandbox, ops }) => {
    require('./DrawListOrdering.cjs').listConstructor({ sandbox, ops });
  }],
  ['lookAlikePath2DDrawsLiveButIsNotRecordedOnBothHosts', ({ sandbox, ops }) => {
    require('./DrawListOrdering.cjs').pathCopies({ sandbox, ops });
  }],
  ['recordingBegunInsideSetLineDashRejectsTheCallOnBothHosts', ({ sandbox, ops }) => {
    require('./DrawListOrdering.cjs').dashIteration({ sandbox, ops });
  }],
  ['fillRuleIsComparedNotConvertedOnBothHosts', ({ sandbox, ops }) => {
    require('./DrawListOrdering.cjs').fillRule({ sandbox, ops });
  }],
  ['liveCallsMatchMainConversionsAndBridgeCalls', () => {
    require('./DrawListMainParity.cjs').check();
  }],
  ['roundRectConvertsRadiiBeforeCoordinatesOnBothHosts', ({ sandbox, ops }) => {
    require('./DrawListOrdering.cjs').roundRectOrder({ sandbox, ops });
  }],
  ['imageBitmapsAreRuntimeSourcesOnBothHosts', async ({ sandbox, ops }) => {
    await require('./DrawListOrdering.cjs').bitmaps({ sandbox, ops });
  }],
  ['browserReentrantCommandMatrix', ({ sandbox, ops }) => {
    require('./DrawListOrdering.cjs').ordering({ sandbox, ops });
  }],
  ['overflowedRecorderPreservesGettersAndNegativeRoundRectInPath2DLeavesNoCommands', ({ sandbox, ctx }) => {
    ctx.beginDrawList();
    for (let i = 0; i < 8192; i++) ctx.fillRect(0, 0, 1, 1);
    const m = sandbox.probe.model(ctx);
    const leftBefore = m._payloadLeft;
    const alphaBefore = ctx.globalAlpha;
    const fillBefore = ctx.fillStyle;
    ctx.globalAlpha = 0.25;
    ctx.fillStyle = '#ff0000';
    if (ctx.globalAlpha !== alphaBefore || ctx.fillStyle !== fillBefore || m._payloadLeft !== leftBefore) {
      throw new Error('browser overflow mutated getter or payloadLeft');
    }
    const full = ctx.endDrawList();
    if (!full || full.commandCount !== 8192) throw new Error('expected 8192 commands');

    ctx.beginDrawList();
    const p = new sandbox.Path2D();
    p.rect(0, 0, 4, 4);
    p.roundRect(0, 0, 4, 4, -1);
    let threw = false;
    try { ctx.fill(p); } catch (e) { threw = e && e.name === 'RangeError'; }
    if (!threw) throw new Error('expected RangeError for negative roundRect radius');
    if (ctx.endDrawList() !== null) throw new Error('rejected Path2D fill must record 0 commands');

    ctx.beginDrawList();
    ctx.save();
    ctx.globalAlpha = 0.25;
    for (let j = 0; j < 8190; j++) ctx.fillRect(0, 0, 1, 1);
    ctx.restore();
    if (ctx.globalAlpha !== 0.25 || m._depth !== 1) throw new Error('rejected restore mutated alpha/depth');
    const restoreList = ctx.endDrawList();
    if (!restoreList || restoreList.commandCount !== 8192) throw new Error('expected 8192');

    ctx.beginDrawList();
    for (let k = 0; k < 8191; k++) ctx.fillRect(0, 0, 1, 1);
    const p2 = new sandbox.Path2D(); p2.rect(0, 0, 4, 4);
    ctx.fill(p2);
    const atomicList = ctx.endDrawList();
    if (!atomicList || atomicList.commandCount !== 8191) throw new Error('expected 8191, got ' + (atomicList && atomicList.commandCount));
  }],
  ['browserReplayNeverCallsArrayIterator', ({ sandbox, ctx }) => {
    ctx.beginDrawList();
    ctx.save();
    ctx.translate(2, 3);
    ctx.fillStyle = '#ff0000';
    ctx.fillRect(1, 2, 4, 4);
    ctx.beginPath();
    ctx.rect(1, 1, 3, 3);
    ctx.fill();
    ctx.beginPath();
    ctx.moveTo(0, 0);
    ctx.lineTo(5, 5);
    ctx.stroke();
    ctx.restore();
    const list = ctx.endDrawList();
    let iterCalls = 0, protoIndexCalls = 0;
    const vmArrProto = vm.runInContext('Array.prototype', sandbox);
    const origVmIter = vmArrProto[Symbol.iterator];
    vmArrProto[Symbol.iterator] = function () { iterCalls++; return origVmIter.call(this); };
    for (const idx of [1, 2, 3, 4]) {
      Object.defineProperty(vmArrProto, idx, { configurable: true, get() { protoIndexCalls++; return undefined; } });
    }
    try {
      ctx.drawList(list);
    } finally {
      vmArrProto[Symbol.iterator] = origVmIter;
      for (const idx of [1, 2, 3, 4]) delete vmArrProto[idx];
    }
    if (iterCalls !== 0) throw new Error('sandbox Array.prototype[Symbol.iterator] called ' + iterCalls + ' times during replay');
    if (protoIndexCalls !== 0) throw new Error('sandbox Array.prototype[1..4] getter called ' + protoIndexCalls + ' times during replay');
  }],
  ['transformedAddPathRestoresStackWhenChildBeginsRecording', ({ sandbox, ctx }) => {
    const child = new sandbox.Path2D();
    child.moveTo({ valueOf() { ctx.beginDrawList(); return 0; } }, 0);
    const parent = new sandbox.Path2D();
    parent.addPath(child, { e: 7 });
    let threw = false;
    try { ctx.fill(parent); } catch (e) { threw = e && e.name === 'TypeError'; }
    if (!threw) throw new Error('expected TypeError');
    const m = ctx.getTransform();
    if (sandbox.probe.model(ctx)._depth !== 0 || m.e !== 0) {
      throw new Error('stack or transform leaked: depth=' + sandbox.probe.model(ctx)._depth + ' e=' + m.e);
    }
  }],
  ['browserSameSourceReplay', ({ sandbox, ops, drawn, ctx }) => {
    const img = new sandbox.Image();
    img.src = 'sprite.png';
    img.width = img.height = 8;
    ctx.beginDrawList();
    ctx.drawImage(img, 2, 3);
    const list = ctx.endDrawList();
    img.src = img.src;
    ctx.drawList(list);
    if (ops.length !== 1) throw Error('same src invalidated replay');
    img.src = 'other.png';
    ctx.drawList(list);
    // As on native, replay keeps the pixels the image had when it was recorded.
    if (ops.length !== 2 || drawn.join() !== 'sprite.png,sprite.png') throw Error('replay after reassignment: ' + drawn);
  }],
  ['browserReplaySolidColorsBehindPaint', ({ ops, ctx }) => {
    ctx.beginDrawList();
    ctx.fillRect(0, 0, 2, 2);
    ctx.strokeRect(0, 0, 2, 2);
    const list = ctx.endDrawList();
    ctx.fillStyle = 'red';
    ctx.strokeStyle = '#123456';
    const gradient = ctx.createLinearGradient(0, 0, 1, 1);
    ctx.fillStyle = ctx.strokeStyle = gradient;
    ctx.save();
    ctx.fillStyle = ctx.strokeStyle = '#abcdef';
    ctx.restore();
    ctx.drawList(list);
    if (ops[0][5] !== '#ff0000' || ops[1][5] !== '#123456') throw Error(JSON.stringify(ops));
    if (ctx.fillStyle !== gradient || ctx.strokeStyle !== gradient) throw Error('lost paint');
  }],
  ['browserEvictedImagesSkipCaptureAndReplay', ({ sandbox, ops, ctx }) => {
    const api = sandbox.probe.api;
    const old = api.loadImage('first.png');
    const alias = new sandbox.Image();
    alias.src = 'first.png';
    old.width = old.height = alias.width = alias.height = 2;
    ctx.beginDrawList();
    ctx.drawImage(old, 0, 0);
    const before = ctx.endDrawList();
    for (let i = 0; i < 64; i++) api.loadImage(i + '.png');
    sandbox.document.createElement('canvas');
    ctx.drawList(before);
    ctx.drawImage(old, 0, 0);
    ctx.drawImage(alias, 0, 0);
    ctx.beginDrawList();
    ctx.drawImage(old, 0, 0);
    ctx.drawImage(alias, 0, 0);
    if (ctx.endDrawList() || ops.length) throw Error('expired image recorded or drawn');
    if (ctx.createPattern(old, 'repeat') || ctx.createPattern(alias, 'repeat')) throw Error('expired pattern');
  }],
  ['browserCanvasLifecycleAndNonContextBridgeBoundaries', ({ sandbox, ops, ctx }) => {
    const api = sandbox.probe.api;
    const other = sandbox.document.createElement('canvas');
    const live = other.getContext('2d');
    ctx.beginDrawList();
    ctx.moveTo(0, 0);
    api.drawQR(ctx, 'ignored', 0, 0, 1);
    api.loadFont(null);
    ctx.lineTo(1, 1);
    api.drawQR(live, 'live', 0, 0, 1);
    ctx.lineTo(2, 2);
    api.loadFont('example.ttf');
    ctx.lineTo(3, 3);
    const img = api.loadImage('example.png');
    ctx.lineTo(4, 4);
    api.loadImage('example.png');
    ctx.lineTo(5, 5);
    if (ctx.endDrawList().commandCount !== 4) throw Error('helper bridge boundaries');
    if (img.src !== 'example.png') throw Error('image source');
    other.width = other.height = 0;
    live.save(); live.restore();
    live.beginDrawList();
    live.fillRect(1, 2, 3, 4);
    const list = live.endDrawList();
    if (list.commandCount !== 1) throw Error('revived recorder');
    ctx.drawList(list);
    if (ops.length !== 1 || ops[0][1] !== 1) throw Error('revived replay');
  }],
  ['browserPathBatchesAndExplicitPathWordBudget', ({ sandbox, ops, ctx }) => {
    ctx.beginDrawList();
    ctx.beginPath(); ctx.moveTo(0, 0);
    for (let i = 0; i < 8200; ++i) ctx.lineTo(i, 1);
    ctx.stroke();
    const fits = ctx.endDrawList();
    if (fits.commandCount !== 6) throw Error('expected five native batches and stroke');
    ctx.drawList(fits);
    if (ops.length !== 1 || ops[0][1].length !== 8201) throw Error('dropped stroke');
    ops.length = 0;
    const path = new sandbox.Path2D();
    path.moveTo(0, 0);
    for (let i = 1; i < 21845; ++i) path.lineTo(i, 1);
    path.closePath(); // exactly 65,536 words
    const copy = new sandbox.Path2D(path);
    ctx.beginDrawList(); ctx.stroke(copy);
    const exact = ctx.endDrawList();
    if (exact.commandCount !== 14) throw Error('expected stash, 11 batches, stroke, unstash');
    ctx.drawList(exact);
    if (ops.length !== 1 || ops[0][1].length !== 21846) throw Error('exact limit');
    path.closePath();
    for (const explicit of [false, true]) {
      ops.length = 0;
      ctx.beginDrawList();
      ctx.fillRect(1, 2, 3, 4);
      if (explicit) {
        const combined = new sandbox.Path2D();
        combined.addPath(path);
        ctx.fill(combined);
      } else {
        ctx.beginPath();
        for (let i = 0; i < 21845; ++i) ctx.lineTo(i, 0);
        ctx.closePath(); ctx.stroke();
      }
      ctx.fillRect(5, 6, 7, 8);
      ctx.drawList(ctx.endDrawList());
      if (ops.length !== 1 || ops[0][1] !== 1) throw Error('non-atomic path overflow');
    }
    ops.length = 0;
    const svg = new sandbox.Path2D('M0 0' + 'L1 2'.repeat(21845));
    ctx.beginDrawList(); ctx.stroke(svg); ctx.fillRect(0, 0, 1, 1);
    if (ctx.endDrawList() !== null) throw Error('SVG bypassed the word budget');
  }],
  ['browserPathConstructorCopyCannotResetWordBudget', ({ sandbox, ops, ctx }) => {
    const p = new sandbox.Path2D();
    for (let i = 0; i < 22000; ++i) p.lineTo(i, i);
    const copy = new p.constructor(p);
    copy.lineTo(1, 2);
    ctx.beginDrawList();
    ctx.fillRect(1, 0, 1, 1);
    ctx.stroke(copy);
    ctx.fillRect(2, 0, 1, 1);
    ctx.drawList(ctx.endDrawList());
    if (ops.length !== 1 || ops[0][1] !== 1) throw Error('constructor copy bypassed path cap');
  }],
  ['browserCrossContextQueriesFlushPathBatchesAtCommandCap', ({ ops, ctx, HTMLCanvasElement }) => {
    const other = new HTMLCanvasElement().getContext('2d');
    ctx.beginDrawList();
    for (let i = 0; i < 8192; ++i) {
      ctx.lineTo(i, i);
      other.measureText('A');
    }
    ctx.stroke();
    const list = ctx.endDrawList();
    if (list.commandCount !== 8192) throw Error('cross-context command count ' + list.commandCount);
    ctx.drawList(list);
    if (ops.length) throw Error('stroke after command cap');

    other.beginDrawList();
    ctx.beginDrawList();
    ctx.lineTo(0, 0); other.getTransform();
    ctx.lineTo(1, 1); other.getImageData(0, 0, 1, 1);
    ctx.lineTo(2, 2); other.getLineDash(); ctx.lineTo(3, 3);
    if (ctx.endDrawList().commandCount !== 3 || other.endDrawList()) throw Error('shared query boundaries');
  }],
  ['browserLiveStateAndRestoreRespectNativePathBoundaries', ({ ops, ctx, HTMLCanvasElement }) => {
    const other = new HTMLCanvasElement().getContext('2d');
    ctx.beginDrawList();
    ctx.lineTo(0, 0);
    other.fillStyle = 'rgb(1.2.3%, 20%, 30%)';
    other.globalAlpha = -1;
    ctx.lineTo(1, 1);
    other.fillStyle = 'red';
    ctx.lineTo(2, 2);
    if (ctx.endDrawList().commandCount !== 2) throw Error('live style validation boundaries');

    ctx.beginDrawList();
    for (let i = 0; i < 8192; ++i) {
      ctx.lineTo(i, i);
      other.globalAlpha = i % 2;
    }
    ctx.stroke();
    const capped = ctx.endDrawList();
    if (capped.commandCount !== 8192) throw Error('missing live alpha boundaries');
    ctx.drawList(capped);
    if (ops.length) throw Error('stroke after live alpha cap');

    ctx.beginDrawList();
    for (let i = 0; i < 8192; ++i) {
      ctx.lineTo(i, i);
      other.restore();
    }
    ctx.stroke();
    const fits = ctx.endDrawList();
    if (fits.commandCount !== 5) throw Error('empty live restore split a batch');
    ctx.drawList(fits);
    if (ops.length !== 1 || ops[0][0] !== 'stroke') throw Error('lost stroke');

    other.save();
    ctx.beginDrawList();
    ctx.lineTo(0, 0); other.restore(); ctx.lineTo(1, 1);
    if (ctx.endDrawList().commandCount !== 2) throw Error('live restore with saved state');
    other.beginDrawList();
    ctx.beginDrawList();
    ctx.lineTo(0, 0); other.restore(); ctx.lineTo(1, 1);
    if (ctx.endDrawList().commandCount !== 2 || other.endDrawList().commandCount !== 1)
      throw Error('empty recorded restore must cross the bridge');
  }],
  ['browserSharedPathQueueOccupancyAtCommandCap', ({ ops, ctx, HTMLCanvasElement }) => {
    const other = new HTMLCanvasElement().getContext('2d');
    for (const recording of [false, true]) {
      if (recording) other.beginDrawList();
      ctx.beginDrawList();
      for (let i = 0; i < 8190; ++i) ctx.fillRect(0, 0, 1, 1);
      other.lineTo(0, 0);
      for (let i = 0; i < 2048; ++i) ctx.lineTo(i, i);
      other.measureText('A');
      ctx.stroke();
      const list = ctx.endDrawList();
      if (list.commandCount !== 8192) throw Error('expected two path batches');
      if (recording && other.endDrawList().commandCount !== 1) throw Error('lost other path');
      ctx.drawList(list);
      if (ops.length !== 8190 || ops.some(op => op[0] === 'stroke')) throw Error('over-cap stroke');
      ops.length = 0;
    }
    ctx.beginDrawList();
    ctx.lineTo(0, 0); other.lineTo(0, 0); ctx.lineTo(1, 1);
    if (ctx.endDrawList().commandCount !== 2) throw Error('canvas switch merged runs');
  }],
  ['browserQueriesFlushPathBatchesAtCommandCap', ({ ops, ctx }) => {
    ctx.beginDrawList();
    for (let i = 0; i < 8192; ++i) {
      ctx.lineTo(i, i);
      ctx.measureText('A');
    }
    ctx.stroke();
    const list = ctx.endDrawList();
    if (list.commandCount !== 8192) throw Error('missing measureText flush');
    ctx.drawList(list);
    if (ops.length) throw Error('stroke after command cap');
    ctx.beginDrawList();
    ctx.lineTo(0, 0); ctx.getTransform();
    ctx.lineTo(1, 1); ctx.getImageData(0, 0, 1, 1);
    ctx.lineTo(2, 2); ctx.getLineDash(); ctx.lineTo(3, 3);
    if (ctx.endDrawList().commandCount !== 3) throw Error('query batch boundaries');
  }],
  ['browserConnectedPathAcrossTransformRestoreAndClose', ({ ops, ctx }) => {
    ctx.beginDrawList();
    ctx.beginPath(); ctx.moveTo(0, 0);
    ctx.save(); ctx.translate(10, 0); ctx.lineTo(10, 0); ctx.stroke();
    ctx.restore(); ctx.lineTo(20, 10);
    ctx.scale(2, 2); ctx.closePath(); ctx.lineTo(1, 2);
    ctx.resetTransform(); ctx.stroke();
    ctx.drawList(ctx.endDrawList());
    const expected = [
      [['moveTo',-10,0],['lineTo',10,0]],
      [['moveTo',0,0],['lineTo',20,0],['lineTo',20,10],['closePath'],['lineTo',2,4]]
    ];
    if (JSON.stringify(ops.map(op => op[1])) !== JSON.stringify(expected)) throw Error(JSON.stringify(ops));
    if (ctx.liveBeginPathCalls) throw Error('changed caller path');
    ctx.beginDrawList(); ctx.moveTo(0, 0); ctx.translate(10, 0);
    ctx.arcTo(0, 0, 0, 10, 2); ctx.quadraticCurveTo(0, 10, 5, 10);
    ctx.resetTransform(); ctx.stroke(); ctx.drawList(ctx.endDrawList());
    const [, arc, quad] = ops[2][1];
    if (arc[0] !== 'ellipse' || Math.abs(arc[1] - 8) > 1e-9 || Math.abs(arc[2] - 2) > 1e-9 ||
        quad.join() !== 'quadraticCurveTo,10,10,15,10') throw Error('disconnected curve');
  }],
  ['browserRejectsObjectArgumentsDuringRecording', ({ ops, canvas, ctx }) => {
    let calls = 0;
    const number = { valueOf() { calls++; return 4; } };
    const string = { toString() { calls++; return 'evenodd'; } };
    ctx.beginDrawList();
    for (const attempt of [
      () => { ctx.font = string; }, () => ctx.fillRect(number, 1, 2, 3), () => ctx.fillText(string, 4, 1),
      () => ctx.drawImage(canvas, number, 1), () => ctx.moveTo(number, 1), () => ctx.fill(string),
    ]) {
      let rejected = false;
      try { attempt(); } catch (e) { rejected = e.name === 'TypeError'; }
      if (!rejected) throw Error('accepted an object while recording: ' + attempt);
    }
    ctx.font = '16px serif';
    ctx.fillRect(4, 1, 2, 3);
    ctx.fillText('evenodd', 4, 1);
    ctx.drawImage(canvas, 4, 1);
    ctx.beginPath(); ctx.moveTo(4, 1); ctx.lineTo(5, 4); ctx.fill('evenodd');
    ctx.fillRect(Infinity, 0, 1, 1);
    ctx.fillText('skip', 0, 0, -1);
    const list = ctx.endDrawList();
    ctx.drawList(list);
    if (calls) throw Error('converted an object while recording');
    if (ops.length !== 4 || ops[0][1] !== 4 || ops[1][1] !== 'evenodd' ||
        ops[1][2] !== 4 || ops[2][3] !== 4 || ops[3][1][0][1] !== 4 ||
        ops[3][1][1][2] !== 4 || ops[3][2] !== 'evenodd') throw Error('primitive recording');
  }],
  ['browserPositiveResizeUsesLiveImplicitImageDimensions', ({ ops, ctx, HTMLCanvasElement }) => {
    const src = new HTMLCanvasElement();
    src.width = src.height = 10;
    ctx.beginDrawList();
    ctx.drawImage(src, 1, 2);
    ctx.drawImage(src, 3, 4, 8, 9);
    const list = ctx.endDrawList();
    src.width = src.height = 20;
    ctx.drawList(list);
    if (JSON.stringify(ops) !== JSON.stringify([
      ['drawImage',20,20,1,2], ['drawImage',20,20,3,4,8,9]
    ])) throw new Error('implicit image sizes were frozen');
  }],
  ['browserFixedSizeStylesAtFullPayload', ({ ops, ctx }) => {
    ctx.beginDrawList();
    ctx.fillText('x'.repeat(262144), -100, -100);
    ctx.lineCap = 'round';
    ctx.fillRect(1, 0, 1, 1);
    const list = ctx.endDrawList();
    if (list.commandCount !== 3) throw Error('lineCap consumed payload');
    ctx.drawList(list);
    if (ops.length !== 2 || ops[1][1] !== 1) throw Error('lost rectangle');

    ctx.beginDrawList();
    ctx.fillText('x'.repeat(262144), -100, -100);
    ctx.lineJoin = 'bevel';
    ctx.textAlign = 'center';
    ctx.textBaseline = 'top';
    ctx.globalCompositeOperation = 'source-over';
    ctx.fontVariantNumeric = ' TABULAR-NUMS ';
    ctx.letterSpacing = ' 1.50px ';
    ctx.lineCap = 'x'.repeat(1048576);
    ctx.letterSpacing = 'invalid';
    if (ctx.letterSpacing !== '1.5px' || ctx.fontVariantNumeric !== 'tabular-nums') throw Error('style normalization');
    ctx.fillRect(2, 0, 1, 1);
    ctx.strokeStyle = 'red';
    ctx.fillRect(3, 0, 1, 1);
    const styles = ctx.endDrawList();
    if (styles.commandCount !== 8) throw Error('fixed and variable style accounting');
    ctx.drawList(styles);
    if (ops.length !== 4 || ops[3][1] !== 2) throw Error('style overflow boundary');
  }],
  ['browserInvalidColorsAtFullPayload', ({ ops, ctx }) => {
    ctx.beginDrawList();
    ctx.fillStyle = 'rgb(0% 0 0)';
    ctx.strokeStyle = 'rgba(255, 255, 255, 100%)';
    if (ctx.endDrawList().commandCount !== 2) throw Error('valid colors rejected');
    ctx.beginDrawList();
    ctx.fillText('x'.repeat(262144), -100, -100);
    ctx.fillStyle = 'bad-color';
    ctx.strokeStyle = 'bad-color';
    ctx.fillStyle = 'rgb(1.2.3%, 20%, 30%)';
    ctx.strokeStyle = 'hsl(0 50% 50% / 2.%)';
    ctx.fillStyle = 'rgb(100%,0,0)';
    ctx.strokeStyle = 'rgba(0,0%,0,0.4)';
    if (ctx.fillStyle !== '#000000' || ctx.strokeStyle !== '#000000') throw Error('invalid color applied');
    ctx.fillRect(1, 0, 1, 1);
    const list = ctx.endDrawList();
    if (list.commandCount !== 2) throw Error('invalid color consumed payload');
    ctx.drawList(list);
    if (ops.length !== 2 || ops[1][5] !== '#000000') throw Error('lost rectangle');
  }],
  ['browserMissingStyleDescriptorsStayIsolated', ({ canvas, ctx }) => {
    if (ctx.fontVariantNumeric !== 'normal') throw Error('missing shared style default');
    ctx.beginDrawList();
    ctx.fontVariantNumeric = 'tabular-nums';
    ctx.drawList(ctx.endDrawList());
    if (Object.hasOwn(ctx, 'fontVariantNumeric') || ctx.fontVariantNumeric !== 'normal') throw Error('created live property');
    ctx.fontVariantNumeric = 'normal';
    ctx.beginDrawList();
    ctx.fontVariantNumeric = ' TABULAR-NUMS ';
    ctx.save();
    ctx.fontVariantNumeric = 'normal';
    ctx.restore();
    if (ctx.fontVariantNumeric !== 'tabular-nums') throw Error('recording did not restore numeric variant');
    const list = ctx.endDrawList();
    if (list.commandCount !== 4 || ctx.fontVariantNumeric !== 'normal') throw Error('recording leaked');
    ctx.drawList(list);
    if (ctx.fontVariantNumeric !== 'normal') throw Error('replay leaked');
    ctx.beginDrawList();
    ctx.fontVariantNumeric = 'tabular-nums';
    canvas.width = 50;
    if (ctx.fontVariantNumeric !== 'normal' || ctx.endDrawList()) throw Error('resize leaked');
  }],
  ['browserRejectsUnwrappableStyleBeforeRecording', ({ ops, ctx }) => {
    Object.defineProperty(ctx, 'fontVariantNumeric', { value: 'normal', writable: true });
    let rejected = false;
    try {
      ctx.beginDrawList();
      ctx.fontVariantNumeric = 'tabular-nums';
    } catch (err) {
      rejected = err.name === 'TypeError' && err.message.includes('fontVariantNumeric');
    }
    if (!rejected || ctx.fontVariantNumeric !== 'normal' || ctx.endDrawList() !== null)
      throw Error('unwrappable style leaked into live state');
    if (Object.hasOwn(ctx, 'lineWidth') || ctx.__ckDrawListRec) throw Error('partial recorder installation');
    ctx.fillRect(0, 0, 1, 1);
    if (ops.length !== 1) throw Error('live drawing failed after rejection');
  }],
  ['drawListStringsReleaseOversizedBackingStorage', ({ ops, ctx }) => {
    const shim = {
      __CK_C_CREATE: () => 1, __CK_C_RESIZE() {},
      __CK_C_DRAW_LIST_BEGIN: () => true, __CK_C_DRAW_LIST_SAVE: () => true,
      __CK_C_SET_FILL() {}, __CK_C_SET_STROKE() {}, __CK_C_SET_COMP() {},
    };
    vm.runInNewContext(fs.readFileSync(path.join(repoRoot, 'Sources/CouchKit/Resources/couchkit-shim.js'), 'utf8'), shim);
    const native = shim.CouchKit.canvas.getContext('2d');
    function slice(s, i) { return (s + 'x'.repeat(1048576 + i)).slice(0, s.length); }
    function heap() { global.gc(); return process.memoryUsage().heapUsed; }
    const before = heap();
    ctx.beginDrawList();
    native.beginDrawList();
    for (let i = 0; i < 24; ++i) {
      ctx.fillText(slice('Hello World!!!', i), i, 0);
      for (const c of [ctx, native]) {
        c.font = slice('16px sans-serif', i);
        c.fillStyle = slice('rgb(10, 20, 30)', i);
        c.globalCompositeOperation = slice('destination-out', i);
        c.save();
      }
    }
    const list = ctx.endDrawList();
    const retained = heap() - before;
    if (retained > 8 * 1048576) throw Error('retained ' + retained + ' bytes from sliced strings');
    if (native._stack.length !== 24 || native._stack[0]._font !== '16px sans-serif' ||
        native._stack[0]._fillStyle !== 'rgb(10, 20, 30)' || list.commandCount !== 120) throw Error('lost snapshot');
    ctx.drawList(list);
    if (ops.length !== 24 || ops.some(op => op[1] !== 'Hello World!!!')) throw Error('lost text');
    const boundary = 'x'.repeat(4095) + String.fromCharCode(0xd83d, 0xde00, 0xd800);
    ctx.beginDrawList();
    ctx.fillText(boundary, 0, 0);
    ctx.drawList(ctx.endDrawList());
    if (ops[24][1] !== boundary) throw Error('changed UTF-16 units');
  }],
  ['browserAggregatePayloadOverflow', ({ ops, ctx }) => {
    ctx.beginDrawList();
    ctx.fillText('12345678', 1, 1);
    ctx.fillText('x'.repeat(262136), -100, -100);
    ctx.save(); ctx.restore();
    ctx.fillText('x'.repeat(8), -100, -100);
    ctx.fillRect(0, 0, 1, 1);
    const list = ctx.endDrawList();
    if (list.commandCount !== 4) throw new Error('payload boundary');
    ctx.drawList(list);
    if (ops.map(op => op[0]).join() !== 'fillText,fillText') throw new Error('payload overflow leaked');
  }],
  ['browserFallbackInWebPlayPreservesLivePathBoundMethodsResizeAbortAndSnapshots', ({ sandbox, ops, drawn, canvas, ctx, HTMLCanvasElement }) => {
    const boundFillRect = ctx.fillRect.bind(ctx);
    const zeroImg = { width: 0, height: 10 };
    const liveImg = sandbox.probe.api.loadImage('sprite.png');
    liveImg.width = liveImg.height = 16;
    const p2d = new sandbox.Path2D(); p2d.rect(1, 2, 3, 4);

    ctx.beginDrawList();
    boundFillRect(1, 1, 5, 5); // previously bound method must record, not paint live!
    ctx.font = '32px sans-serif';
    const w32 = ctx.measureText('ab').width;
    ctx.setTransform(1, 0, 0, 1, 7, 0);
    const txRec = ctx.getTransform().e;
    ctx.fillRect(2, 2, 3, 3); // must replay with tx = 10 + 7 = 17
    ctx.fill(p2d);
    p2d.rect(99, 99, 99, 99); // mutate Path2D after recording — must NOT affect replay!
    ctx.beginPath(); ctx.rect(2, 3, 4, 5); ctx.fill();
    ctx.drawImage(zeroImg, 0, 0);
    ctx.drawImage(liveImg, 5, 6);
    const hitDuring = ctx.isPointInPath(0, 0) || ctx.isPointInStroke(0, 0);
    const list = ctx.endDrawList();

    if (ops.length !== 0) throw new Error('Captured commands painted live: ' + JSON.stringify(ops));
    if (w32 !== 40) throw new Error('measureText during capture read live font: ' + w32);
    if (txRec !== 7) throw new Error('getTransform during capture read live matrix: ' + txRec);
    if (hitDuring) throw new Error('isPointInPath/Stroke must return false during capture');

    // Replay must NOT call live ctx.beginPath() (preserving caller's current path).
    ctx.beginPath();
    ctx.getTransform(); // Flush the caller's queued beginPath before measuring replay.
    const beforeCalls = ctx.liveBeginPathCalls;
    ctx.drawList(list, 10, 0);
    if (ctx.liveBeginPathCalls !== beforeCalls) throw new Error('drawList destroyed caller live path');
    // Check snapshotted Path2D (only 1 rect), snapshotted matrix (tx = 10 + 7 = 17), and zero-img skipped.
    const transformedFillRect = ops.find((o) => o[0] === 'fillRect' && o[1] === 2);
    if (!transformedFillRect || transformedFillRect[6] !== 17) throw new Error('setTransform matrix was not snapshotted: ' + JSON.stringify(transformedFillRect));
    const fillP2d = ops.find((o) => o[0] === 'fill' && o[1] && o[1][0][1] === 1);
    if (!fillP2d || fillP2d[1].length !== 1) throw new Error('Path2D was not cloned at record time');
    const drawImgs = ops.filter((o) => o[0] === 'drawImage');
    if (drawImgs.length !== 1 || drawn[drawn.length - 1] !== 'sprite.png') throw new Error('Zero-sized image was not skipped');

    // Verify construction-time transforms inside an implicit path:
    // rect(0,0,10,10) + save(); translate(20,0); rect(0,0,10,10); restore(); fill() at dx=10 -> x=10 and x=30.
    ctx.beginDrawList();
    ctx.beginPath();
    ctx.rect(0, 0, 10, 10);
    ctx.save();
    ctx.translate(20, 0);
    ctx.rect(0, 0, 10, 10);
    ctx.restore();
    ctx.fill();
    const midTransformPathList = ctx.endDrawList();

    // Also verify zeroed-and-revived HTMLCanvasElement source is skipped via generation counter.
    const revivedSrc = new HTMLCanvasElement();
    revivedSrc.width = 16; revivedSrc.height = 16;
    ctx.beginDrawList();
    ctx.drawImage(revivedSrc, 3, 4);
    const revivedSrcList = ctx.endDrawList();
    revivedSrc.width = 0;
    revivedSrc.width = 16;

    ops.length = 0;
    const callsBeforeMid = ctx.liveBeginPathCalls;
    ctx.drawList(midTransformPathList, 10, 0);
    if (ctx.liveBeginPathCalls !== callsBeforeMid) throw new Error('midTransformPathList called live beginPath');
    const midFill = ops.find((o) => o[0] === 'fill');
    const worldXs = midFill && midFill[1] ? midFill[1].map((c) => c[1] + midFill[4]) : [];
    if (worldXs.length !== 2 || worldXs[0] !== 10 || worldXs[1] !== 30) {
      throw new Error('Implicit path lost construction-time transform: ' + JSON.stringify({ midFill, worldXs }));
    }

    ops.length = 0;
    ctx.drawList(revivedSrcList);
    if (ops.some((o) => o[0] === 'drawImage')) {
      throw new Error('Zeroed-and-revived browser source canvas was not skipped');
    }
    midTransformPathList.dispose();
    revivedSrcList.dispose();

    // Resize must abort active recording.
    ctx.beginDrawList();
    ctx.fillRect(0, 0, 4, 4);
    canvas.width = 50;
    if (ctx.endDrawList() !== null) throw new Error('Canvas resize did not abort browser recording');
    list.dispose();
  }],
  ['recorderShadowStateChangesOnlyWhenACommandIsAcceptedInTheBrowser', ({ sandbox, ops }) => {
    require('./DrawListOrdering.cjs').recorderState({ sandbox, ops });
  }],
  ['activeRecordingsAreCappedInTheBrowser', ({ sandbox, ops }) => {
    require('./DrawListOrdering.cjs').recorderCap({ sandbox, ops });
  }],
  ['browserReplayReadsNoUserSourceProperties', ({ sandbox, ops, ctx }) => {
    const src = sandbox.document.createElement('canvas');
    src.width = src.height = 8;
    const img = new sandbox.Image();
    img.src = 'sprite.png';
    img.width = img.height = 8;
    let calls = 0;
    for (const target of [src, img]) {
      for (const key of ['naturalWidth', 'naturalHeight']) {
        Object.defineProperty(target, key, { configurable: true, get() {
          calls++;
          try { ctx.beginDrawList(); } catch (_) {}
          return 8;
        } });
      }
    }
    ctx.beginDrawList();
    ctx.drawImage(src, 0, 0);
    ctx.drawImage(img, 1, 1);
    ctx.fillRect(1, 2, 3, 4);
    const list = ctx.endDrawList();
    if (calls) throw Error('recording read user properties ' + calls);
    ctx.drawList(list);
    if (calls) throw Error('replay read user properties ' + calls);
    if (ops.map(op => op[0]).join() !== 'drawImage,drawImage,fillRect') throw Error(JSON.stringify(ops));
    if (ctx.endDrawList() !== null) throw Error('replay started a recording');
  }],
  ['browserCanvasResizeFlushesQueuedPathBeforeReset', ({ trace, canvas, ctx }) => {
    trace.length = 0;
    ctx.rect(0, 0, 2, 2);
    canvas.width = canvas.width;
    ctx.fill();
    const order = trace.map(t => t[0]).join();
    if (order !== 'rect,reset') throw Error('pending path survived the resize: ' + order);
  }],
  ['browserPath2DKeepsMainArityAndOptionalDefaults', ({ sandbox, ops, ctx }) => {
    const p = new sandbox.Path2D();
    p.ellipse(8, 8, 4, 4, 0, 0, undefined);
    p.rect(0, 0, 1, 1, { valueOf() { throw Error('extra argument converted'); } });
    ctx.fill(p);
    const ellipse = ops[0][1].find(c => c[0] === 'ellipse');
    if (!ellipse || !Number.isFinite(ellipse[7])) throw Error('dropped the ellipse ' + JSON.stringify(ops));
  }],
];

(async () => {
  const failures = [];
  for (const [name, fn] of cases) {
    try {
      const env = createHarness();
      await fn(env);
    } catch (err) {
      failures.push({ name, message: err && err.stack ? err.stack : String(err) });
    }
  }
  if (failures.length > 0) {
    for (const f of failures) {
      console.error(`FAIL [${f.name}]:\n${f.message}\n`);
    }
    console.error(`BROWSER_FALLBACK_FAILED ${failures.length}/${cases.length}`);
    process.exit(1);
  }
  console.log(`BROWSER_FALLBACK_OK ${cases.length}/${cases.length}`);
})();
