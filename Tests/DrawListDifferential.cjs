'use strict';

// Invoked by CouchDrawListTests.checkBrowser with the real web-play adapter
// and its Canvas2D fixture. The reference bridge models Swift independently.
const assert = require('node:assert/strict');
const fs = require('node:fs');
const vm = require('node:vm');

// `trace`, when given, receives every live path stash, unstash and paint in bridge order.
function nativeHost(trace) {
  const source = fs.readFileSync('Sources/CouchKit/Resources/couchkit-shim.js', 'utf8');
  const recorders = new Map(), lists = new Map();
  const paints = [], batches = [], sources = [];
  let nextID = 1;
  function append(id, paint, words = 0, bytes = 0) {
    const rec = recorders.get(id);
    if (!rec) {
      if (paint) paints.push(paint);
      return;
    }
    if (rec.count >= 8192 || rec.words + words > 65536 || rec.bytes + bytes > 512 * 1024) rec.stopped = true;
    if (rec.stopped) return false;
    rec.count++;
    rec.words += words;
    rec.bytes += bytes;
    if (paint) rec.paints.push(paint);
    return true;
  }

  const shim = {
    __CK_C_CREATE: () => nextID++,
    __CK_C_RESIZE(id) { recorders.delete(id); },
    __CK_C_TO_DATA_URL: () => 'data:image/png;base64,test',
    __CK_C_LOAD_IMAGE: () => [nextID++, 8, 8],
    __CK_C_CREATE_PATTERN() { sources.push('pattern'); return 1; },
    __CK_C_DRAW_QR() { return false; },
    __CK_C_IS_POINT_IN_PATH: () => true,
    __CK_C_IS_POINT_IN_STROKE: () => true,
    __CK_C_GET_TRANSFORM: () => [1, 0, 0, 1, 0, 0],
    __CK_C_GET_IMG() {},
    __CK_C_MEASURE_TEXT: () => 10,
    __CK_C_MEASURE_TEXT_EX: () => [10, 0, 10, 0, 0, 0, 0],
    __CK_C_DRAW_LIST_BEGIN(id) {
      recorders.set(id, { paints: [], count: 0, words: 0, bytes: 0 });
      return true;
    },
    __CK_C_DRAW_LIST_SAVE: id => append(id),
    __CK_C_DRAW_LIST_OVERFLOW(id) { recorders.get(id).stopped = true; },
    __CK_C_DRAW_LIST_CAN_RECORD(id, cmds, words) {
      const rec = recorders.get(id);
      if (!rec || rec.stopped) return false;
      const needCmds = cmds === undefined ? 1 : cmds;
      const needWords = words === undefined ? 0 : words;
      if (!(needCmds >= 0) || !(needWords >= 0)) return false;
      if (needCmds > 8192 - rec.count || needWords > 65536 - rec.words) {
        rec.stopped = true;
        return false;
      }
      return true;
    },
    __CK_C_DRAW_LIST_END(id) {
      const rec = recorders.get(id);
      recorders.delete(id);
      if (!rec.count) return null;
      const key = nextID++;
      lists.set(key, rec.paints);
      return [key, rec.count];
    },
    __CK_C_DRAW_LIST_PLAY(id, key) { if (!recorders.has(id) && lists.has(key)) paints.push(...lists.get(key)); },
    __CK_C_DRAW_LIST_RELEASE(key) { lists.delete(key); },
    __CK_C_PATH_BATCH(q, n) {
      batches.push(n);
      const sizes = [0, 2, 4, 4, 2, 6, 8, 7, 6, 8, 10, 7, 10];
      let last, words = 0;
      for (let i = 0; i < n;) {
        const size = sizes[q[i]], id = q[i + 1];
        assert.ok(size && i + size <= n);
        if (last !== id && words) {
          append(last, null, words);
          words = 0;
        }
        last = id;
        words += size - 1;
        i += size;
      }
      append(last, null, words);
    },
    __CK_C_SET_DEV_OVERLAY() {},
    __CK_PAD_SEND() {},
    __CK_C_SET_DASH(id, segments) { append(id, null, 0, segments.length * 8); },
    __CK_C_SET_FONT(id, family) {
      append(id, null, 0, family.length * 2);
      if (recorders.has(id)) recorders.get(id).font = true;
    },
    __CK_C_SET_TABULAR_NUMS(id) {
      const rec = recorders.get(id);
      if (rec?.font) rec.font = false;
      else append(id);
    },
  };
  for (const key of ['SET_FILL', 'SET_STROKE', 'SET_ALPHA', 'SET_LW', 'SET_DASH_OFFSET',
    'SET_LINE_JOIN', 'SET_LINE_CAP', 'SET_COMP', 'SET_SMOOTH', 'SET_MITER', 'SET_LETTER_SPACING',
    'SET_TEXT_ALIGN', 'SET_TEXT_BASELINE', 'SAVE', 'RESTORE', 'TRANSLATE', 'SCALE', 'ROTATE', 'TRANSFORM',
    'SET_TRANSFORM', 'PATH_STASH', 'PATH_UNSTASH', 'SET_SHADOW', 'SET_FILTER']) {
    shim['__CK_C_' + key] = id => append(id);
  }
  for (const [key, name] of Object.entries({
    FILL_RECT: 'fillRect', STROKE_RECT: 'strokeRect', CLEAR_RECT: 'clearRect', FILL_TEXT: 'fillText',
    STROKE_TEXT: 'strokeText', FILL: 'fill', STROKE: 'stroke', DRAW_IMG: 'drawImage', CLIP: 'clip', PUT_IMG: 'putImageData',
  })) shim['__CK_C_' + key] = (id, first, x) => append(id, [name, name.endsWith('Rect') ? first : name.endsWith('Text') ? x : null],
    0, name.endsWith('Text') ? first.length * 2 : 0);
  const draw = shim.__CK_C_DRAW_IMG;
  shim.__CK_C_DRAW_IMG = (...args) => { sources.push('image'); return draw(...args); };
  if (trace) {
    for (const key of Object.keys(shim)) {
      const name = key === '__CK_C_PATH_STASH' ? 'stash' : key === '__CK_C_PATH_UNSTASH' ? 'unstash' : null;
      const call = shim[key];
      if (name) shim[key] = (id, ...rest) => { if (!recorders.has(id)) trace.push(name); return call(id, ...rest); };
    }
    const push = paints.push;
    paints.push = (...items) => { for (const item of items) trace.push(item[0]); return push.apply(paints, items); };
  }
  vm.runInNewContext(source, shim);
  return { shim, paints, batches, sources };
}

module.exports = function compare({ sandbox, ops }) {
  const { shim, paints, batches } = nativeHost();
  const web = sandbox.probe;
  // Exercise the actual public helpers around the browser adapter.
  const html = fs.readFileSync('Examples/web-play.html', 'utf8');
  const helpers = html.slice(html.indexOf('    configure(cfg) {'), html.indexOf('    playTone(freq,'));
  vm.runInNewContext(`
    let activeTransportConfig, activePadConfig = null;
    function padSendTarget(slot) { return slot; }
    const virtualPadServer = { sendTo() { return true; } };
    function setActivePadMode() {}
    function postPadConfigToParent() {}
    globalThis.CouchKit = { ${helpers} };
  `, sandbox);
  // One recorded command that spends the given payload bytes (two per UTF-16 unit) without painting on screen.
  const filler = (c, bytes) => c.fillText('x'.repeat(bytes / 2), -100, -100);
  const fullPayload = 512 * 1024;
  const dash = segments => c => {
    try { c.setLineDash(segments); } catch (error) { assert.equal(error.name, 'TypeError'); }
  };
  let seed = 0x5eedcafe;
  function random(n) {
    seed = (Math.imul(seed, 1664525) + 1013904223) >>> 0;
    return seed % n;
  }
  function context(host) {
    const canvas = host.document.createElement('canvas');
    canvas.width = canvas.height = 100;
    return canvas.getContext('2d');
  }

  function run(label, sequence, expected) {
    const native = [context(shim), context(shim)];
    const browser = [context(sandbox), context(sandbox)];
    batches.length = web.batches.length = ops.length = paints.length = 0;
    const counts = [], charges = [];
    function both(i, fn) {
      fn(native[i], native[1-i], shim);
      fn(browser[i], browser[1-i], sandbox);
      assert.equal(web.model(browser[i])._payloadLeft, native[i]._payloadLeft, label + ' charge');
    }
    function end(i) {
      const state = web.model(browser[i]);
      assert.equal(state._payloadLeft, native[i]._payloadLeft, label + ' payload');
      charges.push(state._payloadLeft);
      const a = native[i].endDrawList(), b = browser[i].endDrawList();
      assert.equal(b?.commandCount, a?.commandCount, label + ' commands');
      counts.push(a?.commandCount);
      if (a) {
        native[i].drawList(a);
        browser[i].drawList(b);
        a.dispose();
        b.dispose();
      }
    }
    both(0, c => c.beginDrawList());
    sequence(both, end);
    end(0);
    assert.equal(web.batches.length, batches.length, label + ' batches');
    for (let i = 0; i < batches.length; i++) assert.equal(web.batches[i], batches[i], label + ' queue ' + i);
    assert.equal(ops.length, paints.length, label + ' paints');
    for (let i = 0; i < paints.length; i++) {
      const [name, arg] = paints[i];
      assert.equal(ops[i][0], name, label + ' paint ' + i);
      if (arg !== null) assert.equal(ops[i][name.endsWith('Rect') ? 1 : 2], arg, label + ' paint argument ' + i);
    }
    if (expected) {
      assert.equal(counts[0], expected.commands, label);
      assert.equal(batches.length, expected.batches, label);
      assert.equal(paints.at(-1)?.[0], expected.last, label);
      if (expected.left !== undefined) assert.equal(charges[0], expected.left, label);
    }
  }

  // Reproduce the exact cap edges before mixing them in generated sequences.
  for (const [name, live, flush] of [
    ['alpha', (b, i) => { b.globalAlpha = i % 2; }, true],
    ['empty restore', b => b.restore(), false],
    ['missing style', b => { b.fontVariantNumeric = 'tabular-nums'; }, true],
    ['invalid dash', b => b.setLineDash([-1]), false],
    ['zero maxWidth', b => b.fillText('x', 0, 0, 0), false],
  ]) run(name, both => {
    both(0, (a, b) => {
      for (let i = 0; i < 8192; i++) { a.lineTo(i, i); live(b, i); }
      a.stroke();
    });
  }, flush ? { commands: 8192, batches: 8192 } : { commands: 5, batches: 4, last: 'stroke' });

  for (const name of ['lineTo', 'roundRect', 'pattern']) run(name, both => {
    both(0, (a, b) => {
      for (let i = 0; i < 8190; i++) a.fillRect(i, 0, 1, 1);
      if (name === 'pattern') {
        a.moveTo(0, 0);
        assert.ok(b.createPattern(b.canvas, 'repeat'));
        a.lineTo(1, 1);
      } else {
        if (name === 'lineTo') b.lineTo(0, 0);
        else b.roundRect(0, 0, 5, 5, NaN);
        for (let i = 0; i < 2048; i++) a.lineTo(i, i);
        b.measureText('A');
      }
      a.stroke();
    });
  }, { commands: 8192, batches: name === 'roundRect' ? 1 : 2, last: name === 'roundRect' ? 'stroke' : 'fillRect' });

  run('late invalid text', both => both(0, a => {
    filler(a, fullPayload);
    a.fillText('x', 0, 0, 0);
    a.fillRect(1, 2, 3, 4);
  }), { commands: 2, batches: 0, left: 0, last: 'fillRect' });

  run('mutated phase names', both => both(0, (a, b, host) => {
    const spec = { phases: { foo: {} } };
    host.CouchKit.setPadLayout(spec);
    delete spec.phases.foo;
    for (let i = 0; i < 8190; i++) a.fillRect(i, 0, 1, 1);
    a.moveTo(0, 0);
    host.CouchKit.sendToPad(-1, { couchLayout: 'foo' });
    a.lineTo(1, 1);
    a.stroke();
  }), { commands: 8192, batches: 2, last: 'fillRect' });

  run('invalid colors', both => {
    both(0, a => {
      filler(a, fullPayload);
      a.fillStyle = 'rgb(100%,0,0)';
      a.strokeStyle = 'rgba(0,50%,1,1)';
      a.fillStyle = 'rgb(1.2.3%, 20%, 30%)';
      a.strokeStyle = 'hsl(0 50% 50% / 2.%)';
      a.fillRect(1, 2, 3, 4);
    });
  }, { commands: 2, batches: 0, left: 0, last: 'fillRect' });

  for (const [font, fits] of [['caption', false], ['bold 16px ABCDEFGH', true]]) {
    run('font ' + font, both => both(0, a => {
      filler(a, fullPayload - 16);
      a.font = font;
      a.fillRect(0, 0, 2, 2);
    }), { commands: fits ? 3 : 1, batches: 0, left: fits ? 0 : -1, last: fits ? 'fillRect' : 'fillText' });
  }

  for (const op of ['setPadLayout', 'configure', 'setPadHTML', 'inline', 'revalidate inline', 'configure without layout']) {
    const flush = op !== 'configure without layout';
    run(op, both => both(0, (a, b, host) => {
      if (op === 'configure') host.CouchKit.setPadLayout({});
      if (!flush || op === 'revalidate inline') host.CouchKit.setPadHTML('');
      if (op === 'revalidate inline') host.CouchKit.sendToPad(0, { couchLayout: {} });
      for (let i = 0; i < 8190; i++) a.fillRect(i, 0, 1, 1);
      a.moveTo(0, 0);
      if (op === 'setPadLayout') host.CouchKit.setPadLayout({});
      else if (op === 'setPadHTML') host.CouchKit.setPadHTML('');
      else if (op === 'inline') host.CouchKit.sendToPad(-1, { couchLayout: {} });
      else host.CouchKit.configure({ transport: 'localTls' });
      a.lineTo(1, 1);
      a.stroke();
    }), { commands: 8192, batches: flush ? 2 : 1, last: flush ? 'fillRect' : 'stroke' });
  }

  run('padded font', both => both(0, a => {
    filler(a, fullPayload - 16);
    a.font = ' '.repeat(524288) + 'bold 16px ABCDEFGH';
    assert.equal(a.font.trim(), '700 16px ABCDEFGH');
    a.fillRect(0, 0, 2, 2);
  }), { commands: 3, batches: 0, left: 0, last: 'fillRect' });

  run('unsized pattern', both => both(0, (a, b, host) => {
    const src = host.document.createElement('canvas');
    assert.deepEqual([src.width, src.height], [0, 0]);
    a.moveTo(0, 0);
    assert.equal(a.createPattern(src, 'repeat'), null);
    a.lineTo(1, 1);
    a.stroke();
  }), { commands: 2, batches: 1, last: 'stroke' });

  for (const [button, cost, last] of [['A', 11, 'fill'], ['MENU', 14, 'stroke']]) {
    run('Siri badge ' + button, both => both(0, (a, b, host) => {
      host.CouchKit.drawPadBadge(a, 12, 12, 12, button, 'siri');
    }), { commands: cost, batches: 2, last });
    run('Siri badge cap ' + button, both => both(0, (a, b, host) => {
      for (let i = 0; i < 8192 - cost; i++) a.fillRect(i, 0, 1, 1);
      host.CouchKit.drawPadBadge(a, 12, 12, 12, button, 'siri');
      a.fillRect(999, 0, 1, 1);
    }), { commands: 8192, batches: 2, last });
  }

  for (const color of ['rgb(none,0,0)', 'rgba(0,0,0,none)', 'hsl(none,50%,50%)', 'hsla(0,50%,50%,none)']) {
    run(color, both => both(0, a => {
      filler(a, fullPayload);
      a.fillStyle = color;
      a.fillRect(1, 2, 3, 4);
    }), { commands: 2, batches: 0, left: 0, last: 'fillRect' });
  }

  const actions = [
    (c, i) => c.lineTo(i, 0), (c, i) => c.moveTo(i, 0), c => c.roundRect(0, 0, 5, 5, NaN),
    c => c.roundRect(0, 0, 5, 5, 2), c => c.rect(1, 2, 3, 4), c => c.closePath(),
    c => c.restore(), c => c.save(), dash([-1]), dash([1, 2, 3]),
    c => c.fillText('x', 0, 0, 0), c => c.createPattern(c.canvas, 'repeat'),
    c => { c.fontVariantNumeric = 'tabular-nums'; }, c => { c.fontVariantNumeric = 'invalid'; },
    c => { c.lineWidth = 2; }, c => { c.lineWidth = -2; }, c => { c.globalAlpha = 0.5; },
    c => { c.globalAlpha = NaN; }, c => { c.fillStyle = 'rgb(100%,0,0)'; },
    c => { c.strokeStyle = 'rgba(10%,20%,0,1)'; }, c => { c.fillStyle = 'rgb(1.2.3%, 20%, 30%)'; },
    c => { c.fillStyle = 'rgb(100% 0 0)'; }, c => { c.strokeStyle = 'rgba(0%,0%,0%,1)'; },
    c => { c.font = '16px sans-serif'; }, c => { c.letterSpacing = ' 1px '; },
    c => { c.shadowBlur = 1; }, c => { c.filter = 'blur(2px)'; }, c => { c.direction = 'rtl'; },
    c => c.getTransform(), c => c.getImageData(0, 0, 1, 1), c => c.getLineDash(),
    c => c.measureText('a'), c => c.translate(1, 0), c => c.transform(NaN, 0, 0, 1, 0, 0),
    (c, i) => c.fillText('xy🏠', i, 0), (c, i) => c.strokeText('xyz', i, 2),
    (c, i) => c.fillRect(i, 1, 2, 3), (c, i) => c.strokeRect(i, 1, 2, 3),
    (c, i) => c.clearRect(i, 1, 2, 3), (c, i, other) => c.drawImage(other.canvas, i, 1),
    (c, i, other, host) => c.stroke(new host.Path2D('M0 0L1 1')),
    dash([]), c => { c.imageSmoothingEnabled = true; },
    c => c.quadraticCurveTo(1, 2, 3, 4), c => c.arcTo(1, 2, 3, 4, 5),
  ];
  for (let trial = 0; trial < 256; trial++) {
    run('seed 0x5eedcafe trial ' + trial, (both, end) => {
      if (trial % 8 === 0) both(0, c => filler(c, fullPayload));
      if (trial % 8 === 1) both(0, c => { for (let i = 0; i < 8170; i++) c.fillRect(i, 0, 1, 1); });
      if (trial % 8 === 2) both(0, c => { for (let i = 0; i < 21840; i++) c.lineTo(i, 0); });
      const n = 80 + random(60);
      for (let i = 0; i < n; i++) {
        if (i === 24) both(1, c => c.beginDrawList());
        if (i === 64) end(1);
        const action = actions[random(actions.length)];
        both(random(7) < 3 ? 1 : 0, (c, other, host) => action(c, i, other, host));
      }
      both(0, c => c.fillRect(999, 0, 1, 1));
    });
  }
  console.log('256 seeded sequences and 29 targeted regressions passed');
};

module.exports.nativeHost = nativeHost;
