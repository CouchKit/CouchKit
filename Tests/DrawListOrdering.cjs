'use strict';

const assert = require('node:assert/strict');
const vm = require('node:vm');

// Hosts run in their own VM realms, so match errors by name.
const typeError = err => err.name === 'TypeError';
const { nativeHost } = require('./DrawListDifferential.cjs');

function hosts({ sandbox, ops }) {
  const { shim, paints, batches, sources } = nativeHost();
  const web = sandbox.probe;
  return [
    { name: 'native', global: shim, api: shim.CouchKit, model: c => c, ops: paints, batches, sources },
    { name: 'web', global: sandbox, api: web.api, model: web.model, ops, batches: web.batches, sources: web.sources },
  ];
}

function context(host) {
  const canvas = host.global.document.createElement('canvas');
  canvas.width = canvas.height = 8;
  return canvas.getContext('2d');
}

exports.handles = fixture => {
  for (const host of hosts(fixture)) {
    const c = context(host), source = context(host);
    const img = host.api.loadImage('first.png'), alias = new host.global.Image();
    alias.src = 'first.png';
    img.width = img.height = alias.width = alias.height = 8;
    const copy = { ...img };
    const encode = source.canvas.toDataURL;
    assert.match(encode.call(source.canvas), /^data:image/);
    assert.equal(encode.call({ ...source.canvas }), 'data:,');
    function check(src, valid, label) {
      for (const args of [[1, 2], [1, 2, 3, 4], [0, 0, 1, 1, 2, 3, 4, 5]]) {
        const tag = [host.name, label, args.length + 1].join(' ');
        host.ops.length = host.sources.length = 0;
        c.drawImage(src, ...args);
        assert.equal(host.ops.length, +valid, tag + ' live');
        assert.equal(!!c.createPattern(src, 'repeat'), valid, tag + ' pattern');
        c.beginDrawList();
        c.drawImage(src, ...args);
        assert.equal(!!c.createPattern(src, 'repeat'), valid, tag + ' recording pattern');
        const list = c.endDrawList();
        assert.equal(list?.commandCount ?? 0, +valid, tag + ' capture');
        assert.equal(host.sources.length, valid ? 4 : 0, tag + ' source bridge calls');
        if (list) { c.drawList(list); list.dispose(); }
        assert.equal(host.ops.length, 2 * valid, tag + ' replay');
      }
    }
    for (const [label, src] of Object.entries({ img, alias, canvas: source.canvas, context: source })) {
      check(src, true, label);
      check({ ...src }, false, label + ' spread');
      check(Object.create(src), false, label + ' inherited');
      check(new Proxy(src, {}), false, label + ' proxy');
      check({ _id: img._id, width: 8, height: 8 }, false, label + ' plain _id');
    }
    // A receiver the runtime did not create cannot allocate an ID or rebind the original context.
    {
      const before = host.model(source)._id;
      const receiver = Object.create(source.canvas);
      assert.throws(() => { receiver.width = 8; }, typeError, host.name + ' unregistered width');
      assert.throws(() => { receiver.height = 8; }, typeError, host.name + ' unregistered height');
      assert.equal(host.model(source)._id, before, host.name + ' rebound context');
      check(receiver, false, 'unregistered receiver');
      check(source.canvas, true, 'original after unregistered receiver');
    }
    // A conversion that frees and revives the destination still paints into the revived canvas.
    {
      const d = context(host);
      host.ops.length = 0;
      d.fillRect({ valueOf() {
        d.canvas.width = d.canvas.height = 0;
        d.canvas.width = d.canvas.height = 8;
        return 1;
      } }, 0, 1, 1);
      context(host).measureText('flush');
      assert.deepEqual(host.ops.map(op => [op[0], op[1]]), [['fillRect', 1]], host.name + ' revived destination');
    }
    // Live draws of runtime-created images and canvases use their private source record, not the WeakMap.
    if (host.name === 'native') {
      const proto = vm.runInContext('WeakMap.prototype', host.global);
      const get = proto.get;
      let lookups = 0;
      proto.get = function (key) { lookups++; return get.call(this, key); };
      try {
        const sprites = [host.api.loadImage('fast-a'), host.api.loadImage('fast-b'), source.canvas];
        host.ops.length = 0;
        for (let i = 0; i < 30; i++) {
          c.drawImage(sprites[i % 3], i, 1);
          c.drawImage(sprites[i % 3], i, 1, 8, 8);
          c.drawImage(sprites[i % 3], 0, 0, 1, 1, i, 1, 8, 8);
        }
      } finally {
        proto.get = get;
      }
      assert.equal(host.ops.length, 90, 'fast path draws');
      assert.equal(lookups, 0, 'live drawImage used the WeakMap');
    }
    for (let i = 0; i < 64; i++) host.api.loadImage(i + '.png');
    assert.equal(source.canvas.toDataURL('image/png', { valueOf() {
      source.canvas.width = source.canvas.height = 0;
      return 1;
    } }), 'data:,');
    assert.equal(source.canvas.toDataURL(), 'data:,');
    context(host);
    for (const [label, src] of Object.entries({ img, copy, alias, canvas: source.canvas, context: source })) {
      check(src, false, label + ' stale');
    }
    source.canvas.width = source.canvas.height = 8;
    check(source.canvas, true, 'revived');
    check(source, true, 'revived context');
    for (const method of ['drawImage', 'createPattern']) {
      const sprite = host.api.loadImage(method);
      sprite.width = sprite.height = 8;
      const evict = () => { for (let i = 0; i < 64; i++) host.api.loadImage(method + i); };
      host.sources.length = 0;
      if (method === 'drawImage') c.drawImage(sprite, { valueOf() { evict(); return 0; } }, 0);
      else c.createPattern(sprite, { toString() { evict(); return 'repeat'; } });
      assert.equal(host.sources.length, 0, method + ' revoked in conversion');
    }
  }
};

// The oracle performs the side effect explicitly before the same primitive call.
// Compare the replayed paints, live paints, charges, and queue boundaries on both hosts.
exports.ordering = fixture => {
  const pair = hosts(fixture);
  const cases = new Map();
  // `prepare` runs before the measured sequence, so its allocations do not split path batches.
  function add(name, value, invoke, prepare) { cases.set(name, { value, invoke, prepare }); }
  for (const [name, count] of Object.entries({
    translate: 2, scale: 2, rotate: 1, transform: 6, setTransform: 6,
    createLinearGradient: 4, createRadialGradient: 6, clearRect: 4, fillRect: 4, strokeRect: 4,
    moveTo: 2, lineTo: 2, quadraticCurveTo: 4, bezierCurveTo: 6, arcTo: 5, rect: 4,
    roundRect: 4, arc: 5, ellipse: 7, isPointInPath: 2, isPointInStroke: 2, getImageData: 4,
    createImageData: 2,
  })) add(name, 1, (c, v) => c[name](...Array(count - 1).fill(1), v));
  add('setLineDash', 2, (c, v) => c.setLineDash([1, v]));
  add('invalid dash', 2, (c, v) => c.setLineDash([-1, v]));
  add('explicit path', 1, (c, v, list, h) => {
    const path = new h.global.Path2D();
    path.rect(0, 0, v, 1);
    c.fill(path);
  });
  add('toDataURL', 1, (c, v) => c.canvas.toDataURL('image/png', v));
  add('drawList', 1, (c, v, list) => c.drawList(list, v, 0));
  add('drawImage', 1, (c, v) => c.drawImage(c.canvas, 0, v));
  add('createPattern', 'repeat', (c, v) => c.createPattern(c.canvas, v));
  add('measureText', 'x', (c, v) => c.measureText(v));
  add('putImageData', 1, (c, v) => c.putImageData({ data: new Uint8ClampedArray(4), width: 1, height: 1 }, v, 0));
  // A live Path2D converts its arguments when it is drawn. As on main, the fill rule is compared, not converted.
  for (const name of ['fill', 'clip', 'stroke']) add(name, 1, (c, v, list, h) => {
    const path = new h.global.Path2D();
    path.rect(0, 0, v, 1);
    c[name](path, 'evenodd');
  });
  for (const name of ['fillText', 'strokeText']) {
    add(name, 1, (c, v) => c[name]('text', 0, v, 10));
    add(name + ' oversized', 1, (c, v) => c[name]('x'.repeat(262145), v, 1));
    add(name + ' invalid width', 1, (c, v) => c[name]('x', v, 1, 0));
  }
  for (const [name, value] of Object.entries({
    globalAlpha: 0.5, lineWidth: 2, lineDashOffset: 1, miterLimit: 2, shadowBlur: 1,
    shadowOffsetX: 1, shadowOffsetY: 1, font: '16px serif', fontVariantNumeric: 'tabular-nums',
    textAlign: 'center', textBaseline: 'top', lineCap: 'round', lineJoin: 'round',
    globalCompositeOperation: 'xor', letterSpacing: '1px', filter: 'blur(1px)',
  })) add(name, value, (c, v) => { c[name] = v; });
  add('drawQR', 1, (c, v, list, h) => h.api.drawQR(c, 'abc', v, 0, 32));
  add('drawPadBadge', 1, (c, v, list, h) => h.api.drawPadBadge(c, v, 2, 8, 'A', 'siri'));

  // While recording, object arguments are rejected (default), ignored without conversion, or converted by an
  // API that is not a context command.
  const whileRecording = { toDataURL: 'converts', createImageData: 'converts', isPointInPath: 'ignored',
    isPointInStroke: 'ignored', putImageData: 'ignored', drawList: 'ignored', drawQR: 'ignored' };
  for (const name of ['drawImage', 'createPattern']) {
    add(name + ' revoke', name === 'drawImage' ? 1 : 'repeat', (c, v, list, host, src) => {
      const free = () => { src.width = src.height = 0; };
      // The oracle frees the source before passing a primitive; the object frees it during conversion.
      let arg = v;
      if (typeof v === 'object') arg = { valueOf() { free(); return v.valueOf(); }, toString() { free(); return v.toString(); } };
      else free();
      if (name === 'drawImage') c.drawImage(src, arg, 0);
      else c.createPattern(src, arg);
    }, host => context(host).canvas);
  }
  // These setters accept a brand, a literal, or a Boolean. Conversion must not
  // invoke user code for those types, even during recording.
  const literals = ['fillStyle', 'strokeStyle', 'shadowColor', 'direction', 'imageSmoothingEnabled', 'imageSmoothingQuality'];
  for (const host of pair) for (const recording of [false, true]) {
    const c = context(host);
    if (recording) c.beginDrawList();
    const unexpected = () => { throw Error('unexpected primitive conversion'); };
    for (const key of literals) {
      const assign = () => { c[key] = { valueOf: unexpected, toString: unexpected }; };
      if (recording) assert.throws(assign, typeError, host.name + ' ' + key);
      else assign();
    }
    // Runtime gradients stay a one-time warning while recording.
    if (recording) c.fillStyle = c.createLinearGradient(0, 0, 1, 1);
    c.endDrawList()?.dispose();
  }
  const proto = pair[0].global.CanvasRenderingContext2D.prototype;
  for (const [key, desc] of Object.entries(Object.getOwnPropertyDescriptors(proto))) {
    if (desc.set) assert.ok(cases.has(key) || literals.includes(key), key);
    if (key !== 'constructor' && !key.startsWith('_') && desc.value?.length) assert.ok(cases.has(key), key);
  }
  function run(host, recording, action, { value, invoke, prepare }, mode) {
    const c = context(host), state = host.model(c);
    c.beginDrawList();
    c.fillRect(9, 0, 1, 1);
    const list = c.endDrawList(), results = [];
    const extra = prepare?.(host);
    host.batches.length = host.ops.length = 0;
    if (recording) c.beginDrawList();
    c.moveTo(1, 1);
    let calls = 0;
    // Some calls convert an argument twice, as on main; the action runs on the first conversion only.
    function convert() {
      if (calls++) return value;
      if (action === 'begin') c.beginDrawList();
      if (action === 'end') results.push(c.endDrawList());
      if (action === 'play') c.drawList(list);
      if (action === 'style') c.fillStyle = 'red';
      return value;
    }
    let error = null;
    try {
      if (mode !== 'skip') invoke(c, mode === 'object' ? { valueOf: convert, toString: convert } : convert(), list, host, extra);
    } catch (err) {
      error = err.name;
    }
    c.lineTo(2, 2);
    c.fillRect(4, 0, 1, 1);
    const left = state._recordingDrawList ? state._payloadLeft : null;
    results.push(c.endDrawList());
    const live = host.ops.length;
    for (const recorded of results) if (recorded) { c.drawList(recorded); recorded.dispose(); }
    list.dispose();
    return { live, paints: host.ops.map(op => [op[0], op[0].endsWith('Rect') ? op[1] : null]),
      batches: Array.from(host.batches), left, counts: results.map(r => r?.commandCount), calls, error };
  }
  for (const host of pair) {
    const c = context(host);
    c.beginDrawList();
    c.fillRect(0, 0, 1, 1);
    const list = c.endDrawList();
    host.ops.length = 0;
    c.drawList(list, { valueOf() { list.dispose(); return 0; } });
    assert.equal(host.ops.length, 0);
  }
  const failures = [];
  for (const host of pair) for (const recording of [false, true]) {
    for (const name of ['lineTo', 'clearRect', 'fillRect', 'strokeRect', 'fillText', 'strokeText']) {
      const c = context(host);
      if (recording) c.beginDrawList();
      host.ops.length = host.batches.length = 0;
      const free = () => cases.get(name).invoke(c, { valueOf() {
        c.canvas.width = c.canvas.height = 0;
        return 1;
      } });
      if (recording) assert.throws(free, typeError);
      else free();
      context(host).measureText('flush');
      if (host.ops.length || host.batches.length) failures.push(host.name + ' freed target ' + name);
    }
  }
  for (const [name, test] of cases) for (const recording of [false, true]) {
    for (const action of [recording ? 'end' : 'begin', 'play', 'style']) {
      let first;
      for (const host of pair) {
        try {
          // web-play leaves createImageData to the browser, which converts outside the runtime and records nothing.
          const browserNative = host.name === 'web' && name === 'createImageData';
          // As on main, text with a maxWidth that is not positive returns before converting anything else.
          const liveSkip = !recording && name.endsWith('invalid width');
          if (!recording && action === 'begin' && !browserNative && !liveSkip) {
            // A recording begun inside a conversion takes the rest of the call: the call either finishes into
            // the recording or throws a TypeError, and both hosts agree on what was recorded and charged.
            const result = run(host, recording, action, test, 'object');
            assert.ok(result.calls > 0, 'conversion count');
            assert.ok(result.error === null || result.error === 'TypeError', 'begin inside a conversion: ' + result.error);
            // While a live Path2D is drawn, beginDrawList itself throws and no recording starts.
            if (result.left === null) assert.deepEqual([result.error, result.counts], ['TypeError', [undefined]], 'rejected begin');
            assert.equal(result.counts.length, 1, 'one recording');
            if (first) assert.deepEqual(result, first);
            first = result;
            continue;
          }
          const expectation = recording ? whileRecording[name] || 'throws' : liveSkip ? 'ignored' : 'converts';
          const converts = expectation === 'converts';
          const expected = run(host, recording, action, test, converts ? 'primitive' : 'skip');
          const pixels = JSON.stringify(host.ops);
          const result = run(host, recording, action, test, 'object');
          assert.equal(JSON.stringify(host.ops), pixels, 'paint arguments or styles');
          assert.equal(result.calls > 0, converts, 'conversion count');
          assert.equal(result.error, converts ? expected.error : expectation === 'throws' ? 'TypeError' : null, 'rejection');
          result.calls = expected.calls;
          result.error = expected.error;
          assert.deepEqual(result, expected);
          if (first && !browserNative) assert.deepEqual(result, first);
          first = result;
          if (name.endsWith('oversized') && action === 'begin') {
            assert.equal(result.left, -1);
            assert.deepEqual(result.counts, [undefined]);
          }
        } catch (err) { failures.push([host.name, name, action, err.message.slice(0, 150)].join(' ')); }
      }
    }
  }
  if (failures.length) throw Error(failures.slice(0, 10).join('\n'));
  console.log(cases.size, 'commands and variants passed on both hosts');
};

const RECORDING_ERRORS = {
  dash: 'setLineDash: not allowed while recording a draw list; set the dash on the context that plays the list',
  radii: 'roundRect: radii must be one number while recording a draw list',
  pathBegin: 'beginDrawList: not allowed while this context is drawing a Path2D',
  list: name => name + ': argument must be a CouchDrawList returned by endDrawList()',
};
const rejects = message => err => typeError(err) && err.message === message;

// While recording, no argument runs user code: arguments the recording would have to read are rejected with a
// TypeError before anything is read.
exports.isolation = ({ sandbox, ops, drawn }) => {
  for (const host of hosts({ sandbox, ops })) {
    const tag = label => host.name + ' ' + label;
    const c = context(host), state = host.model(c);
    let traps = 0;
    const handler = { get() { traps++; try { c.endDrawList(); } catch {} c.fillRect(7, 8, 1, 1); } };
    for (const args of [[0, 0], [0, 0, 1, 1], [0, 0, 1, 1, 0, 0, 1, 1]]) {
      host.ops.length = 0;
      c.beginDrawList();
      c.drawImage(new Proxy({}, handler), ...args);
      assert.equal(c.createPattern(new Proxy({}, handler), 'repeat'), null, tag('proxy pattern'));
      assert.equal(state._recordingDrawList, true, tag('proxy source ended the recording'));
      assert.equal(c.endDrawList(), null, tag('proxy source recorded'));
      assert.equal(traps, 0, tag('proxy source traps'));
      assert.equal(host.ops.length, 0, tag('proxy source painted live'));
    }
    // Only elements the runtime created can load an image.
    const fake = Object.create(new host.global.Image());
    assert.throws(() => { fake.src = 'first.png'; }, typeError, tag('inherited image receiver'));
    host.ops.length = 0;
    c.drawImage(fake, 0, 0);
    assert.equal(c.createPattern(fake, 'repeat'), null, tag('inherited image pattern'));
    c.beginDrawList();
    c.drawImage(fake, 0, 0);
    assert.equal(c.endDrawList(), null, tag('inherited image recorded'));
    assert.equal(host.ops.length, 0, tag('inherited image drew'));
    // Replay keeps the pixels an image had when it was recorded, after its src changes.
    const img = new host.global.Image();
    img.src = 'red.png';
    c.beginDrawList();
    c.drawImage(img, 0, 0);
    const kept = c.endDrawList();
    img.src = 'blue.png';
    host.ops.length = 0;
    if (drawn) drawn.length = 0;
    c.drawList(kept);
    assert.equal(host.ops.length, 1, tag('replay after src change'));
    if (host.name === 'web') assert.deepEqual(Array.from(drawn), ['red.png'], tag('replayed pixels'));
    // Live Path2D reads its arguments when the path is used, as on main.
    const radii = [1], path = new host.global.Path2D();
    path.roundRect(0, 0, 40, 40, radii);
    radii[0] = 15;
    host.ops.length = 0;
    c.fill(path);
    if (host.name === 'web') {
      const fill = ops.find(op => op[0] === 'fill');
      assert.equal(fill[1][0][5], 15, tag('live Path2D radii'));
    }
  }
};

// setLineDash and roundRect radii take no arrays while recording.
exports.arrays = ({ sandbox, ops }) => {
  for (const host of hosts({ sandbox, ops })) {
    const tag = label => host.name + ' ' + label;
    const c = context(host), state = host.model(c);
    let traps = 0;
    // Arrays are rejected before they are read, so a Proxy array's traps never run and cannot add commands.
    const attack = () => {
      traps++;
      for (const attempt of [() => c.stroke(), () => c.setTransform(2, 0, 0, 2, 0, 0), () => c.endDrawList()]) {
        try { attempt(); } catch {}
      }
      c.fillRect(7, 8, 1, 1);
    };
    const trapped = target => new Proxy(target, Object.fromEntries(
      ['get', 'has', 'ownKeys', 'getOwnPropertyDescriptor', 'getPrototypeOf'].map(trap =>
        [trap, (...args) => { attack(); return Reflect[trap](...args); }])));
    const radiiPath = (radii) => {
      const path = new host.global.Path2D();
      path.roundRect(0, 0, 4, 4, radii);
      return path;
    };
    for (const [label, call, message] of [
      ['proxy dash', () => c.setLineDash(trapped([1, 2])), RECORDING_ERRORS.dash],
      ['plain dash', () => c.setLineDash([1, 2]), RECORDING_ERRORS.dash],
      ['empty dash', () => c.setLineDash([]), RECORDING_ERRORS.dash],
      ['proxy radii', () => c.roundRect(0, 0, 4, 4, trapped([1])), RECORDING_ERRORS.radii],
      ['plain radii', () => c.roundRect(0, 0, 4, 4, [1]), RECORDING_ERRORS.radii],
      ['object radius', () => c.roundRect(0, 0, 4, 4, trapped({})), RECORDING_ERRORS.radii],
      ['Path2D proxy radii', () => c.fill(radiiPath(trapped([1]))), RECORDING_ERRORS.radii],
      ['Path2D plain radii', () => c.stroke(radiiPath([1])), RECORDING_ERRORS.radii],
    ]) {
      host.ops.length = 0;
      c.beginDrawList();
      assert.throws(call, rejects(message), tag(label));
      assert.equal(state._recordingDrawList, true, tag(label + ' ended the recording'));
      c.fillRect(1, 2, 3, 4);
      const list = c.endDrawList();
      assert.equal(list?.commandCount, 1, tag(label + ' recorded more than the next command'));
      assert.equal(host.ops.length, 0, tag(label + ' painted live'));
      c.drawList(list);
      assert.deepEqual(host.ops.map(op => op[0]), ['fillRect'], tag(label + ' replay'));
      list.dispose();
    }
    assert.equal(traps, 0, tag('array traps ran'));
  }
};

// A live Path2D converts when drawn; a recording context accepts only primitive Path2D arguments.
exports.livePaths = ({ sandbox, ops }) => {
  for (const host of hosts({ sandbox, ops })) {
    const tag = label => host.name + ' ' + label;
    const c = context(host), state = host.model(c);
    let conversions = 0;
    // A Path2D whose arguments are not primitives is rejected before any of them is converted.
    const number = value => ({ valueOf() { conversions++; try { c.endDrawList(); } catch {} return value; } });
    const objectPath = new host.global.Path2D();
    objectPath.moveTo(0, 0);
    objectPath.lineTo(number(4), 4);
    host.ops.length = 0;
    c.beginDrawList();
    assert.throws(() => c.fill(objectPath), typeError, tag('object Path2D argument'));
    assert.equal(state._recordingDrawList, true, tag('object Path2D ended the recording'));
    assert.equal(c.endDrawList(), null, tag('object Path2D recorded'));
    assert.equal(conversions, 0, tag('object Path2D converted'));
    // A live Path2D converts its arguments when it is drawn, as on main. Its path is stashed meanwhile, so a
    // conversion cannot begin a recording on the same context: the rest of the path is never read and nothing
    // paints.
    const beginning = new host.global.Path2D();
    beginning.rect(0, 0, { valueOf() { conversions++; c.beginDrawList(); return 4; } }, 4);
    beginning.lineTo(number(1), 1);
    host.ops.length = 0;
    assert.throws(() => c.fill(beginning), rejects(RECORDING_ERRORS.pathBegin), tag('begin during live Path2D'));
    assert.equal(conversions, 1, tag('live Path2D kept converting after a begin'));
    assert.ok(!state._recordingDrawList, tag('live Path2D began a recording'));
    assert.equal(host.ops.length, 0, tag('live Path2D painted after a begin'));
    c.fill(new host.global.Path2D('M0 0L4 0L4 4Z'));
    c.fillRect(1, 2, 3, 4);
    assert.deepEqual(host.ops.map(op => op[0]), ['fill', 'fillRect'], tag('drawing after a rejected begin'));
    c.beginDrawList();
    c.fillRect(1, 2, 3, 4);
    assert.equal(c.endDrawList()?.commandCount, 1, tag('recording after a rejected begin'));
  }
};

exports.pathOrder = () => {
  // Live Path2D arguments convert while the current path is stashed, as on main, so a draw made by a
  // conversion lands between the stash and the unstash.
  const trace = [];
  const { shim } = nativeHost(trace);
  const c = shim.document.createElement('canvas').getContext('2d');
  const radii = [];
  Object.defineProperty(radii, 0, { get() { c.fillRect(1, 1, 1, 1); return 2; }, enumerable: true });
  const path = new shim.Path2D();
  path.roundRect(0, 0, 4, 4, radii);
  c.fill(path);
  assert.deepEqual(trace, ['stash', 'fillRect', 'fill', 'unstash'], 'native live Path2D conversion order');
};

// drawPadBadge validates against the context it draws on.
exports.badges = ({ sandbox, ops }) => {
  for (const host of hosts({ sandbox, ops })) {
    const tag = label => host.name + ' ' + label;
    const c = context(host);
    let conversions = 0;
    const number = value => ({ valueOf() { conversions++; try { c.endDrawList(); } catch {} return value; } });
    // Extra arguments to drawPadBadge are ignored; the context decides whether it is recording.
    host.ops.length = 0;
    c.beginDrawList();
    for (const extra of [null, false, {}]) {
      assert.throws(() => host.api.drawPadBadge(c, number(12), 12, 8, 'A', 'xbox', extra), typeError, tag('badge extra state'));
    }
    assert.equal(conversions, 0, tag('badge converted while recording'));
    host.api.drawPadBadge(c, 12, 12, 8, 'A', 'xbox', null);
    const badge = c.endDrawList();
    assert.ok(badge?.commandCount > 0, tag('badge recorded'));
    assert.equal(host.ops.length, 0, tag('badge painted live while recording'));
  }
};

// Draw list handles are branded.
exports.listBrands = ({ sandbox, ops }) => {
  for (const host of hosts({ sandbox, ops })) {
    const tag = label => host.name + ' ' + label;
    const c = context(host);
    // List handles are recognized by identity; a Proxy or a copy is never read.
    c.beginDrawList();
    c.fillRect(1, 2, 3, 4);
    const listA = c.endDrawList();
    let listTraps = 0;
    const forged = new Proxy(listA, { get(t, k) { listTraps++; return Reflect.get(t, k); },
      getPrototypeOf(t) { listTraps++; return Reflect.getPrototypeOf(t); } });
    const proto = Object.getPrototypeOf(listA);
    const commandCount = Object.getOwnPropertyDescriptor(proto, 'commandCount').get;
    host.ops.length = 0;
    for (const fake of [forged, Object.create(listA), {}]) {
      assert.throws(() => c.drawList(fake), rejects(RECORDING_ERRORS.list('drawList')), tag('forged list played'));
      assert.throws(() => proto.dispose.call(fake), rejects(RECORDING_ERRORS.list('dispose')), tag('forged list disposed'));
      assert.throws(() => commandCount.call(fake), rejects(RECORDING_ERRORS.list('commandCount')), tag('forged list counted'));
    }
    assert.equal(listTraps, 0, tag('forged list traps'));
    assert.equal(host.ops.length, 0, tag('forged list painted'));
    c.drawList(listA);
    assert.equal(host.ops.length, 1, tag('branded list'));
  }
};

// Only endDrawList() makes list handles: a handle's constructor cannot mint one for another list's id.
exports.listConstructor = ({ sandbox, ops }) => {
  for (const host of hosts({ sandbox, ops })) {
    const tag = label => host.name + ' ' + label;
    const c = context(host);
    c.beginDrawList();
    c.fillRect(1, 0, 1, 1);
    const a = c.endDrawList();
    c.beginDrawList();
    c.fillRect(7, 0, 1, 1);
    const b = c.endDrawList();
    host.ops.length = 0;
    for (let id = 0; id < 64; id++) {
      let fake = null;
      try { fake = new a.constructor(id, 999); } catch (err) { assert.ok(typeError(err), tag('constructor error')); }
      if (!fake) continue;
      try { c.drawList(fake); } catch {}
      try { fake.dispose(); } catch {}
    }
    assert.equal(host.ops.length, 0, tag('forged constructor played a list'));
    assert.equal(b.disposed, false, tag('forged constructor disposed a list'));
    c.drawList(b);
    assert.deepEqual(host.ops.map(op => op[1]), [7], tag('list after forged constructors'));
  }
};

// As on main, a Proxy or Object.create() of a Path2D draws and copies like the original. A copy holds the
// runtime-owned operations, so recording it reads no user object and its replay injects nothing.
exports.pathCopies = ({ sandbox, ops }) => {
  for (const host of hosts({ sandbox, ops })) {
    const tag = label => host.name + ' ' + label;
    const c = context(host);
    const p = new host.global.Path2D();
    p.moveTo(1, 2);
    p.lineTo(5, 6);
    let traps = 0;
    const proxy = new Proxy(p, { get(t, k) {
      traps++;
      const value = Reflect.get(t, k);
      if (!Array.isArray(value)) return value;
      return value.map(op => new Proxy(op, { get(o, j) { if (j === '0') c.fillRect(7, 1, 1, 1); return o[j]; } }));
    } });
    const derived = Object.create(p);
    host.ops.length = 0;
    c.stroke(proxy);
    c.fill(derived);
    assert.ok(traps > 0, tag('a Proxy Path2D is read through its traps, as on main'));
    assert.deepEqual(host.ops.map(op => op[0]), ['stroke', 'fill'], tag('look-alike Path2D drawn live'));
    const q = new host.global.Path2D(proxy);
    q.addPath(derived);
    derived.lineTo(8, 8);
    host.ops.length = 0;
    c.beginDrawList();
    c.stroke(q);
    assert.throws(() => c.stroke(proxy), typeError, tag('look-alike Path2D accepted while recording'));
    assert.throws(() => c.fill(derived), typeError, tag('derived Path2D accepted while recording'));
    const list = c.endDrawList();
    assert.equal(list?.commandCount > 0, true, tag('copy recorded'));
    assert.equal(host.ops.length, 0, tag('Path2D copy painted while recording'));
    c.drawList(list);
    list.dispose();
    assert.ok(!host.ops.some(op => op[0] === 'fillRect'), tag('Path2D copy replay injected a draw'));
    // A Path2D built through Object.create() extends the original, as on main.
    host.ops.length = 0;
    c.stroke(p);
    assert.deepEqual(host.ops.map(op => op[0]), ['stroke'], tag('original drawn'));
  }
};

// A recording begun inside a live setLineDash's iteration takes the rest of the call, which setLineDash may not
// do while recording: the call throws and leaves the dash unchanged.
exports.dashIteration = ({ sandbox, ops }) => {
  for (const host of hosts({ sandbox, ops })) {
    const tag = label => host.name + ' ' + label;
    const c = context(host), state = host.model(c);
    let later = 0;
    host.ops.length = 0;
    assert.throws(() => c.setLineDash([
      { valueOf() { c.beginDrawList(); return 1; } },
      { valueOf() { later++; c.fillRect(7, 1, 1, 1); return 2; } },
    ]), rejects(RECORDING_ERRORS.dash), tag('setLineDash finished into a recording'));
    assert.equal(later, 1, tag('setLineDash stopped converting'));
    assert.ok(state._recordingDrawList, tag('the recording begun by the conversion is active'));
    const list = c.endDrawList();
    assert.equal(list?.commandCount, 1, tag('the draw made by the conversion is recorded'));
    assert.equal(host.ops.length, 0, tag('setLineDash painted'));
    assert.deepEqual(Array.from(c.getLineDash()), [], tag('dash after a rejected setLineDash'));
    list.dispose();
  }
};
// As on main, fill and clip compare the fill rule without converting it.
exports.fillRule = ({ sandbox, ops }) => {
  for (const host of hosts({ sandbox, ops })) {
    const tag = label => host.name + ' ' + label;
    const c = context(host), state = host.model(c);
    const p = new host.global.Path2D();
    p.moveTo(1, 2);
    p.roundRect(1, 2, 3, 4, [1]);
    let calls = 0;
    const rule = { toString() { calls++; c.beginDrawList(); return 'evenodd'; } };
    host.ops.length = 0;
    c.fill(p, rule);
    c.clip(p, rule);
    assert.equal(calls, 0, tag('fill rule converted'));
    assert.ok(!state._recordingDrawList, tag('fill rule began a recording'));
    assert.equal(c.endDrawList(), null, tag('fill rule recorded'));
    assert.deepEqual(host.ops.map(op => op[0]), ['fill', 'clip'].slice(0, host.ops.length), tag('fill rule paints'));
    assert.equal(host.ops[0][0], 'fill', tag('fill painted'));
  }
};

// roundRect converts its radii before its coordinates, as on main.
exports.roundRectOrder = ({ sandbox, ops }) => {
  for (const host of hosts({ sandbox, ops })) {
    const tag = label => host.name + ' ' + label;
    const c = context(host);
    const order = [];
    const radii = [];
    Object.defineProperty(radii, 0, { get() { order.push('radius'); return 1; }, enumerable: true });
    const x = { valueOf() { order.push('x'); return 0; } };
    c.roundRect(x, 0, 40, 40, radii);
    assert.deepEqual(order.slice(0, 2), ['radius', 'x'], tag('context roundRect order'));
    order.length = 0;
    const p = new host.global.Path2D();
    p.roundRect(x, 0, 40, 40, radii);
    c.fill(p);
    assert.deepEqual(order.slice(0, 2), ['radius', 'x'], tag('Path2D roundRect order'));
    // A coordinate that changes the radii no longer changes the radius used.
    const live = [1], q = new host.global.Path2D();
    q.roundRect({ valueOf() { live[0] = 9; return 0; } }, 0, 40, 40, live);
    ops.length = 0;
    c.fill(q);
    if (host.name === 'web') assert.equal(ops.find(op => op[0] === 'fill')[1][0][5], 1, tag('radius read before coordinates'));
  }
};

// ImageBitmaps from createImageBitmap are runtime sources on both hosts, and close() revokes them.
exports.bitmaps = async ({ sandbox, ops }) => {
  for (const host of hosts({ sandbox, ops })) {
    const tag = label => host.name + ' ' + label;
    const c = context(host), source = context(host);
    const bitmap = await host.global.createImageBitmap(source.canvas);
    host.ops.length = 0;
    c.drawImage(bitmap, 0, 0);
    assert.equal(host.ops.length, 1, tag('live bitmap'));
    assert.ok(c.createPattern(bitmap, 'repeat'), tag('bitmap pattern'));
    c.beginDrawList();
    c.drawImage(bitmap, 0, 0, 4, 4);
    const kept = c.endDrawList();
    c.beginDrawList();
    c.drawImage(bitmap, 0, 0);
    const closedLater = c.endDrawList();
    assert.equal(kept?.commandCount, 1, tag('recorded bitmap'));
    host.ops.length = 0;
    c.drawList(kept);
    assert.equal(host.ops.length, 1, tag('replayed bitmap'));
    bitmap.close();
    host.ops.length = 0;
    c.drawList(closedLater);
    c.drawList(kept);
    // The node stand-in for the native engine replays without generation checks; the Swift tests check native
    // replay after close against the real engine.
    if (host.name === 'web') assert.equal(host.ops.length, 0, tag('replay after close'));
    host.ops.length = 0;
    c.drawImage(bitmap, 0, 0);
    assert.equal(host.ops.length, 0, tag('live draw after close'));
    assert.equal(c.createPattern(bitmap, 'repeat'), null, tag('pattern after close'));
  }
};

// V3: once a recording is full, rejected state changes leave the recorder's shadow state untouched.
exports.recorderState = ({ sandbox, ops }) => {
  for (const host of hosts({ sandbox, ops })) {
    const tag = label => host.name + ' ' + label;
    const c = context(host);
    const max = 8192;
    c.beginDrawList();
    for (let i = 0; i < max; i++) c.fillRect(0, 0, 1, 1);
    c.translate(7, 0);
    c.scale(2, 3);
    c.rotate(1);
    c.transform(1, 0, 0, 1, 5, 5);
    c.setTransform(2, 0, 0, 2, 9, 9);
    c.save(); c.translate(4, 4); c.restore();
    const t = c.getTransform();
    assert.deepEqual([t.a, t.b, t.c, t.d, t.e, t.f], [1, 0, 0, 1, 0, 0], tag('transform after a full recording'));
    const list = c.endDrawList();
    assert.equal(list?.commandCount, max, tag('command count'));
    host.ops.length = 0;
    c.drawList(list);
    c.fillRect(1, 1, 1, 1);
    const after = c.getTransform();
    assert.deepEqual([after.a, after.e, after.f], [1, 0, 0], tag('live transform after replay'));
    list.dispose();
  }
};

// N2: the browser bridge bounds how many recordings are open at once, like the native engine.
exports.recorderCap = ({ sandbox, ops }) => {
  const host = hosts({ sandbox, ops }).find(h => h.name === 'web');
  const ctxs = Array.from({ length: 18 }, () => context(host));
  let open = 0, refused = 0;
  for (const c of ctxs) {
    try { c.beginDrawList(); open++; } catch (err) { assert.match(String(err.message), /recordings are open/, 'refusal message'); refused++; }
  }
  assert.deepEqual([open, refused], [16, 2], 'open and refused recordings');
  for (const c of ctxs) if (host.model(c)._recordingDrawList) c.endDrawList();
  ctxs[17].beginDrawList();
  assert.equal(host.model(ctxs[17])._recordingDrawList, true, 'a slot frees up after endDrawList');
  ctxs[17].endDrawList();
};
