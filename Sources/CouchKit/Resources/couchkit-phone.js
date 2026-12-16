/*
 * couchkit-phone.js — zero-dependency phone-side micro-SDK for CouchKit Apple TV games.
 * Served by CouchPadServer at GET /couchkit-phone.js. Exposes window.CouchPhone.
 *
 * Wire protocol (phone -> TV):  {t:'hi', n, tok}  {t:'ping', q, c, r}  {t:'m', ...custom, tok}
 *   ping: q = sequence, c = send time (performance.now ms), r = last measured round trip ms
 *   profile push:               {t:'m', type:'couchkit:profile', name, emoji, color, photo, tok}
 *   (photo is the avatar data URL; the TV shim's CouchKit profile handler consumes this shape)
 * Wire protocol (TV -> phone):  {t:'ok', slot}  {t:'full'}  {t:'m', d}  {t:'h', ms}  {t:'pong', q, c} (ping's q/c echoed)
 *
 * CouchPhone.mount(root, spec) builds a declarative controller UI (joystick, tilt, buttons, dpad,
 * cardTray, bettingBar, choices, buzzer, prompt) on top of connect(); see the section below.
 */
(function (global) {
  'use strict';
  if (global.CouchPhone && global.CouchPhone.__couchkit) return;

  var PROFILE_KEY = 'couchkit_profile_v1';
  var TOKEN_KEY = 'couchkit_tok_v1';
  var NAME_MAX = 18, EMOJI_MAX = 8, COLOR_MAX = 24;
  var memoryStore = {};

  // Memory mirror wins within a page session so values survive private mode / quota failures.
  function storageGet(kind, key) {
    if (Object.prototype.hasOwnProperty.call(memoryStore, kind + ':' + key)) return memoryStore[kind + ':' + key];
    try { return global[kind].getItem(key); } catch (e) { return null; }
  }

  function storageSet(kind, key, value) {
    memoryStore[kind + ':' + key] = value;
    try { global[kind].setItem(key, value); return true; } catch (e) { return false; }
  }

  function now() {
    return (global.performance && performance.now) ? performance.now() : Date.now();
  }

  function assign(target) {
    for (var i = 1; i < arguments.length; i++) {
      var src = arguments[i];
      if (!src) continue;
      for (var k in src) if (Object.prototype.hasOwnProperty.call(src, k)) target[k] = src[k];
    }
    return target;
  }

  function clip(v, max) {
    return typeof v === 'string' ? v.trim().slice(0, max) : '';
  }

  // ---- Profile ----

  function normalizeProfile(p) {
    p = p || {};
    var avatar = (typeof p.avatar === 'string' && p.avatar.indexOf('data:image/') === 0) ? p.avatar : null;
    return { name: clip(p.name, NAME_MAX), emoji: clip(p.emoji, EMOJI_MAX), color: clip(p.color, COLOR_MAX), avatar: avatar };
  }

  function loadProfile() {
    var raw = storageGet('localStorage', PROFILE_KEY);
    if (!raw) return normalizeProfile(null);
    try { return normalizeProfile(JSON.parse(raw)); } catch (e) { return normalizeProfile(null); }
  }

  function saveProfile(partial) {
    var next = normalizeProfile(assign(loadProfile(), partial || {}));
    if (!storageSet('localStorage', PROFILE_KEY, JSON.stringify(next)) && next.avatar) {
      // Quota exceeded: keep the avatar in memory for this session, persist the rest.
      var lite = assign({}, next, { avatar: null });
      try { global.localStorage.setItem(PROFILE_KEY, JSON.stringify(lite)); } catch (e) {}
    }
    return next;
  }

  // ---- Seat token ----

  function randomToken() {
    var bytes = new Uint8Array(16), out = '', i;
    if (global.crypto && crypto.getRandomValues) crypto.getRandomValues(bytes);
    else for (i = 0; i < bytes.length; i++) bytes[i] = Math.floor(Math.random() * 256);
    for (i = 0; i < bytes.length; i++) out += (bytes[i] < 16 ? '0' : '') + bytes[i].toString(16);
    return out;
  }

  function sessionToken() {
    var tok = storageGet('localStorage', TOKEN_KEY) || storageGet('sessionStorage', TOKEN_KEY);
    if (!tok || !/^[0-9a-zA-Z_-]{8,64}$/.test(tok)) tok = randomToken();
    storageSet('localStorage', TOKEN_KEY, tok);
    storageSet('sessionStorage', TOKEN_KEY, tok);
    return tok;
  }

  // ---- Avatar compression ----

  function loadImage(src) {
    return new Promise(function (resolve, reject) {
      var img = new Image(), objectUrl = null;
      img.onload = function () { if (objectUrl) URL.revokeObjectURL(objectUrl); resolve(img); };
      img.onerror = function () { if (objectUrl) URL.revokeObjectURL(objectUrl); reject(new Error('CouchPhone: could not decode image')); };
      if (typeof src === 'string') {
        img.src = src;
      } else if (src && typeof Blob !== 'undefined' && src instanceof Blob) {
        objectUrl = URL.createObjectURL(src);
        img.src = objectUrl;
      } else {
        reject(new TypeError('CouchPhone.compressAvatar expects a File, Blob, or data URL'));
      }
    });
  }

  function renderSquare(img, size, type, quality, background) {
    var canvas = document.createElement('canvas');
    canvas.width = size; canvas.height = size;
    var ctx = canvas.getContext('2d');
    var w = img.naturalWidth || img.width, h = img.naturalHeight || img.height;
    var side = Math.min(w, h);
    ctx.fillStyle = background;
    ctx.fillRect(0, 0, size, size);
    ctx.imageSmoothingEnabled = true;
    if ('imageSmoothingQuality' in ctx) ctx.imageSmoothingQuality = 'high';
    ctx.drawImage(img, (w - side) / 2, (h - side) / 2, side, side, 0, 0, size, size);
    var out = canvas.toDataURL(type, quality);
    canvas.width = canvas.height = 0;
    return out;
  }

  // Center-crops to a square JPEG data URL, stepping quality/size down until it fits maxBytes
  // (default 48 KB) so a profile push stays well under CouchKit's 64 KB WebSocket frame limit.
  function compressAvatar(fileOrDataUrl, opts) {
    opts = opts || {};
    var size = Math.max(16, Math.round(opts.size || 160));
    var quality = typeof opts.quality === 'number' ? opts.quality : 0.78;
    var maxBytes = opts.maxBytes || 48 * 1024;
    var type = opts.type || 'image/jpeg';
    var background = opts.background || '#111';
    return loadImage(fileOrDataUrl).then(function (img) {
      if (!(img.naturalWidth || img.width)) throw new Error('CouchPhone: image has no dimensions');
      var q = quality, s = size, out = renderSquare(img, s, type, q, background);
      while (out.length > maxBytes) {
        if (q > 0.45) q = Math.max(0.45, q - 0.1);
        else if (s > 48) { s = Math.max(48, Math.round(s * 0.75)); q = quality; }
        else break;
        out = renderSquare(img, s, type, q, background);
      }
      if (out.length > maxBytes) throw new Error('CouchPhone: avatar could not be compressed under ' + maxBytes + ' bytes');
      return out;
    });
  }

  // ---- Audio unlock + haptics ----

  var audioCtx = null;
  var soundMode = 'fallback'; // 'fallback' (only when vibrate is unsupported), 'always', 'off'
  var HAPTICS = {
    tap: { vib: 8, tone: [[1800, 0.018, 0.05]] },
    light: { vib: 10, tone: [[1600, 0.02, 0.05]] },
    select: { vib: 12, tone: [[1400, 0.024, 0.06]] },
    medium: { vib: 20, tone: [[900, 0.03, 0.07]] },
    heavy: { vib: 35, tone: [[520, 0.045, 0.09]] },
    success: { vib: [12, 40, 18], tone: [[1320, 0.06, 0.05], [1760, 0.09, 0.05, 0.07]] },
    warn: { vib: [20, 60, 20], tone: [[700, 0.06, 0.06], [700, 0.06, 0.06, 0.09]] },
    error: { vib: [30, 50, 30, 50, 30], tone: [[330, 0.09, 0.07], [247, 0.12, 0.07, 0.1]] }
  };

  function audioContextClass() {
    return global.AudioContext || global.webkitAudioContext || null;
  }

  function unlockAudio() {
    var Ctor = audioContextClass();
    if (!Ctor) return Promise.resolve(false);
    try {
      if (!audioCtx) audioCtx = new Ctor();
      var buf = audioCtx.createBuffer(1, 1, 22050);
      var src = audioCtx.createBufferSource();
      src.buffer = buf;
      src.connect(audioCtx.destination);
      src.start(0);
      var resumed = audioCtx.state === 'running' ? Promise.resolve() : audioCtx.resume();
      return Promise.resolve(resumed).then(function () { return audioCtx.state === 'running'; }, function () { return false; });
    } catch (e) {
      return Promise.resolve(false);
    }
  }

  var UNLOCK_EVENTS = ['pointerdown', 'touchend', 'keydown'];
  var GESTURE_EVENTS = ['pointerdown', 'pointerup', 'touchstart', 'touchend', 'click', 'keydown'];
  var lastGestureAt = -1e9;
  var iosSwitchLabel = null;
  var iosSwitchSupported = null;

  function markUserGesture() {
    lastGestureAt = now();
  }

  function hasActiveUserGesture(opts) {
    if (opts && opts.fromServer) return false;
    if (typeof navigator !== 'undefined' && navigator.userActivation && typeof navigator.userActivation.isActive === 'boolean') {
      if (navigator.userActivation.isActive) return true;
    }
    return (now() - lastGestureAt) <= 100;
  }

  function hasIPhoneTapticEngine() {
    if (typeof navigator === 'undefined') return false;
    var ua = String(navigator.userAgent || '');
    if (/iPhone|iPod/i.test(ua)) return true;
    if (/Macintosh/i.test(ua) && (navigator.maxTouchPoints || 0) > 1 && typeof screen !== 'undefined') {
      var minSide = Math.min(screen.width || 9999, screen.height || 9999);
      if (minSide > 0 && minSide <= 520) return true;
    }
    return false;
  }

  function ensureIOSSwitchLabel() {
    if (iosSwitchSupported === false) return null;
    if (iosSwitchLabel && iosSwitchLabel.parentNode) return iosSwitchLabel;
    if (typeof document === 'undefined' || !document.body) return null;
    if (!hasIPhoneTapticEngine()) {
      iosSwitchSupported = false;
      return null;
    }
    var input = document.createElement('input');
    input.type = 'checkbox';
    input.setAttribute('switch', '');
    if (!('switch' in input)) {
      iosSwitchSupported = false;
      return null;
    }
    var id = 'ck-ios-haptic-switch';
    input.id = id;
    input.tabIndex = -1;
    input.setAttribute('aria-hidden', 'true');
    var label = document.createElement('label');
    label.htmlFor = id;
    label.setAttribute('for', id);
    label.setAttribute('aria-hidden', 'true');
    var host = document.createElement('div');
    host.id = 'ck-ios-haptic-host';
    host.setAttribute('aria-hidden', 'true');
    host.style.cssText = 'position:fixed;left:-9999px;top:0;width:2px;height:2px;opacity:0.01;overflow:hidden;pointer-events:none;z-index:-1;';
    host.appendChild(input);
    host.appendChild(label);
    document.body.appendChild(host);
    if (typeof label.click !== 'function') {
      if (host.parentNode) host.parentNode.removeChild(host);
      iosSwitchSupported = false;
      return null;
    }
    iosSwitchSupported = true;
    iosSwitchLabel = label;
    return iosSwitchLabel;
  }

  function triggerIOSSwitchHaptic(vibSpec, opts) {
    if (!hasActiveUserGesture(opts)) return false;
    var label = ensureIOSSwitchLabel();
    if (!label) return false;
    try {
      label.click();
      if (Array.isArray(vibSpec) && vibSpec.length >= 3) {
        var gapMs = Math.max(45, Math.min(120, (vibSpec[0] | 0) + (vibSpec[1] | 0)));
        setTimeout(function () {
          if (typeof navigator !== 'undefined' && navigator.userActivation && navigator.userActivation.isActive === false) return;
          try { if (iosSwitchLabel) iosSwitchLabel.click(); } catch (e) {}
        }, gapMs);
      }
      return true;
    } catch (e) {
      return false;
    }
  }

  function onFirstGesture() {
    markUserGesture();
    unlockAudio().then(function (ok) {
      if (!ok) return;
      for (var i = 0; i < UNLOCK_EVENTS.length; i++) document.removeEventListener(UNLOCK_EVENTS[i], onFirstGesture, true);
    });
  }

  function playTone(freq, dur, vol, delay) {
    if (!audioCtx || audioCtx.state !== 'running') return;
    var t0 = audioCtx.currentTime + (delay || 0);
    var osc = audioCtx.createOscillator(), gain = audioCtx.createGain();
    osc.type = 'sine';
    osc.frequency.setValueAtTime(freq, t0);
    osc.frequency.exponentialRampToValueAtTime(freq * 0.82, t0 + dur);
    gain.gain.setValueAtTime(0.0001, t0);
    gain.gain.exponentialRampToValueAtTime(vol, t0 + 0.004);
    gain.gain.exponentialRampToValueAtTime(0.0001, t0 + dur);
    osc.connect(gain); gain.connect(audioCtx.destination);
    osc.start(t0); osc.stop(t0 + dur + 0.02);
  }

  function haptic(msOrKind, opts) {
    opts = opts || {};
    var spec;
    if (typeof msOrKind === 'number' && isFinite(msOrKind)) {
      var ms = Math.max(1, Math.min(400, Math.round(msOrKind)));
      spec = { vib: ms, tone: [[ms >= 30 ? 600 : 1500, Math.min(0.08, 0.012 + ms / 1000), 0.06]] };
    } else {
      spec = HAPTICS[msOrKind] || HAPTICS.tap;
    }
    var vibrated = false;
    if (typeof navigator !== 'undefined' && typeof navigator.vibrate === 'function') {
      try { vibrated = navigator.vibrate(spec.vib) !== false; } catch (e) {}
    }
    if (!vibrated) {
      vibrated = triggerIOSSwitchHaptic(spec.vib, opts);
    }
    var mode = opts.sound === true ? 'always' : opts.sound === false ? 'off' : soundMode;
    if (mode === 'always' || (mode === 'fallback' && !vibrated)) {
      if (audioCtx && audioCtx.state !== 'running') { try { audioCtx.resume(); } catch (e) {} }
      for (var i = 0; i < spec.tone.length; i++) {
        var t = spec.tone[i];
        playTone(t[0], t[1], t[2], t[3]);
      }
    }
    return vibrated;
  }

  function setSoundMode(mode) {
    if (mode === 'fallback' || mode === 'always' || mode === 'off') soundMode = mode;
    return soundMode;
  }

  // ---- Wake lock ----

  var wakeLock = null, wakeWanted = false;

  function acquireWakeLock() {
    if (!wakeWanted || wakeLock || !navigator.wakeLock || document.visibilityState !== 'visible') return Promise.resolve(!!wakeLock);
    return navigator.wakeLock.request('screen').then(function (lock) {
      wakeLock = lock;
      lock.addEventListener('release', function () { if (wakeLock === lock) wakeLock = null; });
      return true;
    }, function () { return false; });
  }

  function requestWakeLock() {
    wakeWanted = true;
    return acquireWakeLock();
  }

  function releaseWakeLock() {
    wakeWanted = false;
    var lock = wakeLock;
    wakeLock = null;
    if (lock) { try { lock.release(); } catch (e) {} }
  }

  // ---- Connection ----

  function socketURL() {
    return (location.protocol === 'https:' ? 'wss://' : 'ws://') + location.host + '/ws';
  }

  function connect(opts) {
    opts = opts || {};
    var minDelay = opts.minDelay || 800, maxDelay = opts.maxDelay || 3000;
    var pingInterval = opts.pingInterval || 1500, deadAfter = opts.deadAfter || 6000;
    var autoProfile = opts.profile !== false;
    var tagToken = opts.tagToken !== false;
    var hapticOnPulse = opts.hapticOnPulse !== false;
    var tok = sessionToken();
    var connId = randomToken();
    var claimChannel = null;
    if (typeof BroadcastChannel === 'function') {
      try { claimChannel = new BroadcastChannel('couchkit_pad_claim_v1'); } catch (e) { claimChannel = null; }
    }
    var ws = null, seat = 0, announcedSeat = 0, status = 'idle', attempt = 0, closed = false, superseded = false, gotFull = false;
    var reconnectTimer = 0, profileTimer = 0, pingTimer = 0;
    var lastRx = 0, pongSeen = false;
    var pingSeq = 0, lastPongSeq = 0, lastRtt = -1, rtts = [];

    function isHiddenTab() {
      return typeof document !== 'undefined' && document.visibilityState === 'hidden';
    }

    if (opts.profile && typeof opts.profile === 'object') saveProfile(opts.profile);

    function emit(name) {
      var fn = opts[name];
      if (typeof fn !== 'function') return;
      try { fn.apply(null, Array.prototype.slice.call(arguments, 1)); } catch (e) { if (global.console) console.error(e); }
    }

    function setStatus(next) {
      if (status === next) return;
      status = next;
      emit('onState', next, api);
    }

    function rawSend(obj) {
      if (!ws || ws.readyState !== 1) return false;
      try { ws.send(JSON.stringify(obj)); return true; } catch (e) { return false; }
    }

    function displayName() {
      return loadProfile().name || clip(opts.name, NAME_MAX) || 'Player';
    }

    function sayHello() { rawSend({ t: 'hi', n: displayName(), tok: tok }); }

    function pushProfile() {
      if (!autoProfile) return false;
      var p = loadProfile();
      return rawSend({ t: 'm', type: 'couchkit:profile', name: p.name || displayName(), emoji: p.emoji, color: p.color, photo: p.avatar || null, tok: tok });
    }

    function clearTimers() {
      clearTimeout(reconnectTimer); clearTimeout(profileTimer);
      reconnectTimer = profileTimer = 0;
    }

    function detach(sock) {
      if (!sock) return;
      sock.onopen = sock.onmessage = sock.onclose = sock.onerror = null;
      try { sock.close(); } catch (e) {}
    }

    function scheduleReconnect(delay, keepFull) {
      if (closed) return;
      clearTimeout(reconnectTimer);
      reconnectTimer = 0;
      if (superseded || isHiddenTab()) {
        setStatus('reconnecting');
        return;
      }
      if (delay === undefined) delay = Math.min(maxDelay, Math.round(minDelay * Math.pow(1.6, attempt)));
      attempt++;
      if (!keepFull) setStatus('reconnecting');
      reconnectTimer = setTimeout(function () { open(keepFull); }, delay);
    }

    function dropAndReconnect(delay, keepFull) {
      var hadSeat = seat;
      detach(ws); ws = null; seat = 0; pongSeen = false; gotFull = false;
      pingSeq = 0; lastPongSeq = 0; lastRtt = -1; rtts = [];
      clearTimers();
      announcedSeat = 0;
      if (hadSeat) emit('onClose', api);
      scheduleReconnect(delay, keepFull);
    }

    function handle(msg) {
      if (!msg || typeof msg.t !== 'string') return;
      if (msg.t === 'ok' && msg.slot) {
        gotFull = false;
        seat = msg.slot | 0;
        attempt = 0;
        // Coalesce back-to-back ok replies so the seat is announced and the avatar pushed once.
        clearTimeout(profileTimer);
        profileTimer = setTimeout(function () {
          setStatus('seated');
          if (seat && seat !== announcedSeat) { announcedSeat = seat; emit('onSeat', seat, api); }
          pushProfile();
        }, 150);
      } else if (msg.t === 'full') {
        gotFull = true;
        seat = 0; announcedSeat = 0;
        setStatus('full');
        emit('onFull', api);
      } else if (msg.t === 'm') {
        emit('onMessage', msg.d, api);
      } else if (msg.t === 'h') {
        var ms = Math.max(1, Math.min(120, (msg.ms | 0) || 15));
        var pulsed = false;
        if (hapticOnPulse) pulsed = haptic(ms, { fromServer: true });
        emit('onHaptic', ms, api, pulsed);
      } else if (msg.t === 'pong') {
        pongSeen = true;
        if (typeof msg.q === 'number' && isFinite(msg.q) && Math.floor(msg.q) === msg.q &&
            msg.q > lastPongSeq && msg.q <= pingSeq &&
            typeof msg.c === 'number' && isFinite(msg.c)) {
          var rtt = now() - msg.c;
          if (rtt >= 0 && rtt < 60000) {
            lastPongSeq = msg.q;
            lastRtt = rtt;
            rtts.push(rtt);
            if (rtts.length > 32) rtts.shift();
            emit('onLatency', latency(), api);
          }
        }
      }
    }

    function open(keepFull) {
      if (closed) return;
      if (isHiddenTab()) {
        setStatus('reconnecting');
        return;
      }
      superseded = false;
      if (claimChannel) {
        try { claimChannel.postMessage({ type: 'claim', tok: tok, id: connId }); } catch (e) {}
      }
      clearTimeout(reconnectTimer);
      reconnectTimer = 0;
      detach(ws);
      seat = 0; pongSeen = false; gotFull = false;
      pingSeq = 0; lastPongSeq = 0; lastRtt = -1; rtts = [];
      lastRx = now();
      if (!keepFull) setStatus('connecting');
      var sock;
      try { sock = new WebSocket(opts.url || socketURL()); } catch (e) { scheduleReconnect(); return; }
      ws = sock;
      sock.onopen = function () {
        if (ws !== sock) return;
        lastRx = now();
        if (!keepFull) setStatus('open');
        sayHello();
        emit('onOpen', api);
      };
      sock.onmessage = function (ev) {
        if (ws !== sock) return;
        lastRx = now();
        var msg;
        try { msg = JSON.parse(ev.data); } catch (e) { return; }
        handle(msg);
      };
      sock.onclose = function () { if (ws === sock) dropAndReconnect(undefined, gotFull); };
      sock.onerror = function () { if (ws === sock) { try { sock.close(); } catch (e) {} } };
    }

    if (claimChannel) {
      claimChannel.onmessage = function (ev) {
        var d = ev && ev.data;
        if (closed || !d || d.type !== 'claim' || d.tok !== tok || d.id === connId) return;
        superseded = true;
        dropAndReconnect();
      };
    }

    function ping() {
      var msg = { t: 'ping', q: ++pingSeq, c: now() };
      if (lastRtt >= 0) msg.r = Math.round(lastRtt * 10) / 10;
      rawSend(msg);
    }

    function latency() {
      if (!rtts.length) return { rttMs: null, rttP50Ms: null, rttP95Ms: null, count: 0 };
      var sorted = rtts.slice().sort(function (a, b) { return a - b; });
      var pick = function (p) { return sorted[Math.min(sorted.length - 1, Math.max(0, Math.ceil(p * sorted.length) - 1))]; };
      return { rttMs: lastRtt, rttP50Ms: pick(0.5), rttP95Ms: pick(0.95), count: rtts.length };
    }

    function tick() {
      if (closed || superseded || isHiddenTab() || !ws) return;
      if (ws.readyState === 1) {
        // iOS Safari can resurrect a zombie socket after screen lock; only trust pong-based liveness once seen.
        if (pongSeen && now() - lastRx > deadAfter) { dropAndReconnect(0, status === 'full'); return; }
        ping();
      } else if (ws.readyState === 0 && now() - lastRx > deadAfter) {
        dropAndReconnect(0, status === 'full');
      }
    }

    function revive() {
      if (closed || isHiddenTab()) return;
      superseded = false;
      if (!ws || ws.readyState > 1) { attempt = 0; open(status === 'full'); return; }
      if (ws.readyState === 1) ping();
    }

    function onVisibility() { revive(); }
    function onPageShow(e) { if (e && e.persisted) { superseded = false; attempt = 0; open(); } else revive(); }

    document.addEventListener('visibilitychange', onVisibility);
    global.addEventListener('pageshow', onPageShow);
    global.addEventListener('online', onVisibility);
    pingTimer = setInterval(tick, pingInterval);

    var api = {
      token: tok,
      send: function (obj) {
        if (!obj || typeof obj !== 'object') return false;
        var msg = assign({}, obj);
        if (!msg.t) msg.t = 'm';
        if (msg.t === 'm' && tagToken && msg.tok === undefined) msg.tok = tok;
        // Samples carry their send time so the TV can measure arrival jitter (CouchKit.padStats()).
        if (msg.t === 's' && msg.c === undefined) msg.c = Math.round(now() * 10) / 10;
        return rawSend(msg);
      },
      latency: latency,
      sendProfile: function (partial) {
        if (partial) saveProfile(partial);
        return pushProfile();
      },
      close: function () {
        if (closed) return;
        closed = true;
        rawSend({ t: 'bye' });
        clearTimers();
        clearInterval(pingTimer);
        if (claimChannel) { try { claimChannel.close(); } catch (e) {} claimChannel = null; }
        document.removeEventListener('visibilitychange', onVisibility);
        global.removeEventListener('pageshow', onPageShow);
        global.removeEventListener('online', onVisibility);
        detach(ws); ws = null; seat = 0;
        pingSeq = 0; lastPongSeq = 0; lastRtt = -1; rtts = [];
        setStatus('closed');
      },
      state: function () {
        return { status: status, seat: seat, connected: !!ws && ws.readyState === 1, token: tok, attempt: attempt };
      }
    };

    open();
    return api;
  }

  // ---- Declarative controller UI: CouchPhone.mount(root, spec) ----
  //
  // spec = {
  //   title, orientation: 'auto' | 'landscape' | 'portrait', haptics: true, gripToggle: true,
  //   left | center | right: widget | widget[],  widgets: [{ zone: 'left' | 'center' | 'right', ... }],
  //   landscape: { left, center, right }, portrait: { ... },   // per-orientation zone overrides
  //   phases: { name: { left, center, right, title, ... } }, initialPhase,
  //   connect: { ...CouchPhone.connect options } | conn: existingConnection,
  //   onMessage(d, ui), onAction(msg, ui), onPhase(name, ui)
  // }
  // TV -> phone (sendToPad payload): { couchLayout: 'phase' | { ...spec } }, { couchPatch: { widgetId: {...}, title } }
  // phone -> TV: { t:'s', mx, my, rx, ry, b, n } coalesced to <=60 Hz on change (immediate on button edges);
  //              widget actions { t:'m', a, ...extra, tok }.

  var UI_CSS_ID = 'couchphone-ui-css';
  var GRIP_KEY = 'couchkit_grip_v1';
  var GRIP_MODES = ['auto', 'portrait', 'landscape'];
  var SVG_NS = 'http://www.w3.org/2000/svg';
  var ZONES = ['left', 'center', 'right'];
  var LAYOUT_KEYS = ['left', 'center', 'right', 'widgets', 'landscape', 'portrait'];
  var DPAD_BITS = { up: 12, down: 13, left: 14, right: 15 };
  var BUTTON_COLORS = ['green', 'gold', 'blue', 'red', 'purple', 'dark'];
  var CHOICE_COLORS = ['blue', 'gold', 'green', 'red'];
  var SEAT_COLORS = ['#f5d365', '#5ce1ff', '#6ef57a', '#ff7396'];
  var SUITS = { S: '♠', H: '♥', D: '♦', C: '♣' };
  var STATE_INTERVAL_MS = 16;
  var RING_R = 44, RING_C = 2 * Math.PI * RING_R;
  var widgetTypes = Object.create(null);
  var widgetMeta = Object.create(null);
  widgetMeta.tilt = { requires: ['secureContext'] };
  widgetMeta.swing = { requires: ['secureContext'] };
  widgetMeta.motion = { requires: ['secureContext'] };
  var widgetBuiltInFallbacks = Object.create(null);
  widgetBuiltInFallbacks.tilt = ['drag'];
  var tiltState = { permission: 'unknown', offset: {} };

  var UI_CSS = [
    'html.cpu-lock,html.cpu-lock body{margin:0;height:100%;overflow:hidden;overscroll-behavior:none;touch-action:none;background:#0b0d12;-webkit-text-size-adjust:100%}',
    '.cpu-root{--cpu-acc:#5ce1ff;position:fixed;top:0;right:0;bottom:0;left:0;display:flex;flex-direction:column;box-sizing:border-box;overflow:hidden;background:radial-gradient(120% 90% at 50% 0%,#161a24 0%,#0b0d12 62%);color:#f2f4f8;font:600 15px/1.2 -apple-system,BlinkMacSystemFont,"SF Pro Rounded","Segoe UI",Roboto,sans-serif;touch-action:none;overscroll-behavior:none;-webkit-user-select:none;user-select:none;-webkit-touch-callout:none;-webkit-tap-highlight-color:transparent;padding:env(safe-area-inset-top,0px) env(safe-area-inset-right,0px) env(safe-area-inset-bottom,0px) env(safe-area-inset-left,0px)}',
    '.cpu-root *,.cpu-root *::before,.cpu-root *::after{box-sizing:border-box}',
    '.cpu-root.cpu-haptic-flash{box-shadow:inset 0 0 0 2px var(--cpu-acc,#5ce1ff),inset 0 0 24px rgba(92,225,255,.22)}',
    '@media (prefers-reduced-motion:reduce){.cpu-root.cpu-haptic-flash{box-shadow:inset 0 0 0 2px var(--cpu-acc,#5ce1ff)}}',
    '.cpu-none{display:none!important}',
    '.cpu-top{flex:0 0 auto;display:flex;align-items:center;gap:8px;min-height:40px;padding:4px 12px;font-size:11px;letter-spacing:.12em;text-transform:uppercase;color:rgba(242,244,248,.66)}',
    '.cpu-dot{flex:0 0 auto;width:8px;height:8px;border-radius:50%;background:#ff5d6c;transition:background .2s,box-shadow .2s}',
    '.cpu-dot.cpu-on{background:#5ef08a;box-shadow:0 0 8px rgba(94,240,138,.8)}',
    '.cpu-seat{font-weight:800;color:var(--cpu-acc)}',
    '.cpu-rtt{font-size:11px;font-variant-numeric:tabular-nums;opacity:.55}',
    '.cpu-title{flex:1 1 auto;min-width:0;text-align:center;white-space:nowrap;overflow:hidden;text-overflow:ellipsis;color:rgba(242,244,248,.82)}',
    '.cpu-chip{flex:0 0 auto;display:inline-flex;align-items:center;justify-content:center;min-height:28px;padding:0 12px;border-radius:999px;border:1px solid rgba(255,255,255,.14);background:rgba(255,255,255,.06);color:rgba(242,244,248,.82);font-size:11px;font-weight:700;letter-spacing:.12em;cursor:pointer}',
    '.cpu-chip:active{background:rgba(255,255,255,.16)}',
    '.cpu-stage{flex:1 1 auto;position:relative;display:flex;min-height:0;gap:12px;padding:6px 14px 14px}',
    '.cpu-stage.cpu-morph{animation:cpu-in .24s cubic-bezier(.2,.8,.2,1)}',
    '@keyframes cpu-in{from{opacity:0;transform:translateY(6px) scale(.985)}to{opacity:1;transform:none}}',
    '.cpu-zone{position:relative;display:flex;flex-direction:column;gap:12px;min-width:0;min-height:0}',
    '.cpu-landscape .cpu-stage{flex-direction:row;align-items:stretch}',
    '.cpu-landscape .cpu-left,.cpu-landscape .cpu-right{flex:1 1 0;justify-content:flex-end}',
    '.cpu-landscape .cpu-center{flex:1.15 1 0;justify-content:center}',
    '.cpu-portrait .cpu-stage{flex-direction:column}',
    '.cpu-portrait .cpu-center{flex:1 1 auto;justify-content:center;width:100%}',
    '.cpu-thumbs{flex:0 0 auto;display:flex;gap:12px;height:44%;min-height:180px}',
    '.cpu-portrait .cpu-stage>.cpu-thumbs:only-child{flex:1 1 auto;height:auto}',
    '.cpu-thumbs>.cpu-zone{flex:1 1 0;justify-content:flex-end}',
    '.cpu-w{position:relative;display:flex;flex-direction:column;min-width:0;min-height:0}',
    '.cpu-grow{flex:1 1 auto}',
    // Buttons
    '.cpu-btn{position:relative;display:flex;flex-direction:column;align-items:center;justify-content:center;flex:1 1 auto;min-height:60px;padding:8px;border-radius:20px;color:#fff;background:var(--cpu-c);font-size:18px;font-weight:800;letter-spacing:.06em;text-align:center;text-shadow:0 1px 2px rgba(0,0,0,.35);box-shadow:inset 0 -4px 0 rgba(0,0,0,.28),inset 0 1px 0 rgba(255,255,255,.18),0 6px 16px rgba(0,0,0,.28);transition:transform .07s ease-out,filter .07s;overflow:hidden;cursor:pointer}',
    '.cpu-btn.cpu-on{transform:scale(.96);filter:brightness(1.18);box-shadow:inset 0 -1px 0 rgba(0,0,0,.28),0 2px 8px rgba(0,0,0,.28)}',
    '.cpu-btn.cpu-confirmed{filter:brightness(1.32)}',
    '.cpu-btn.cpu-disabled{opacity:.34;filter:saturate(.3);pointer-events:none}',
    '.cpu-label,.cpu-sub{position:relative;z-index:1}',
    '.cpu-sub{margin-top:4px;font-size:11px;font-weight:700;letter-spacing:.12em;opacity:.75}',
    '.cpu-btn-sm{flex:0 0 auto;min-height:44px;font-size:13px;border-radius:14px}',
    '.cpu-c-green{--cpu-c:linear-gradient(180deg,#43d17f,#1f9b55)}',
    '.cpu-c-gold{--cpu-c:linear-gradient(180deg,#ffd45e,#e09b16);color:#2b1c00;text-shadow:none}',
    '.cpu-c-blue{--cpu-c:linear-gradient(180deg,#5aa8ff,#2a6fe0)}',
    '.cpu-c-red{--cpu-c:linear-gradient(180deg,#ff6b78,#d92c43)}',
    '.cpu-c-purple{--cpu-c:linear-gradient(180deg,#b886ff,#7a46e0)}',
    '.cpu-c-dark{--cpu-c:linear-gradient(180deg,#2d3446,#1d2230)}',
    '.cpu-ring{position:absolute;top:6px;left:6px;width:calc(100% - 12px);height:calc(100% - 12px);transform:rotate(-90deg);pointer-events:none;z-index:0}',
    '.cpu-ring-track,.cpu-ring-fill{fill:none;stroke-width:5}',
    '.cpu-ring-track{stroke:rgba(255,255,255,.14)}',
    '.cpu-ring-fill{stroke:#fff;stroke-linecap:round}',
    '.cpu-btns{display:grid;gap:10px;flex:1 1 auto}',
    '.cpu-grid-2x2{grid-template-columns:1fr 1fr;grid-auto-rows:1fr}',
    '.cpu-stack{grid-template-columns:1fr;grid-auto-rows:1fr}',
    '.cpu-row{grid-auto-flow:column;grid-auto-columns:1fr}',
    // Joystick
    '.cpu-joy{flex:1 1 auto;gap:10px}',
    '.cpu-stick{position:relative;flex:1 1 auto;min-height:140px;border-radius:26px;background:rgba(255,255,255,.035);box-shadow:inset 0 0 0 1px rgba(255,255,255,.05);overflow:hidden}',
    '.cpu-stick-base{position:absolute;left:50%;top:50%;border-radius:50%;background:radial-gradient(circle,rgba(255,255,255,.1) 0%,rgba(255,255,255,.03) 70%);border:2px solid rgba(255,255,255,.14);transition:opacity .15s}',
    '.cpu-stick-dynamic:not(.cpu-active) .cpu-stick-base{opacity:.4}',
    '.cpu-stick-knob{position:absolute;left:50%;top:50%;border-radius:50%;background:radial-gradient(circle at 35% 30%,#ffffff,#cfd6e4 55%,#8e98ad);box-shadow:0 6px 14px rgba(0,0,0,.45);transition:transform .18s cubic-bezier(.3,1.7,.5,1)}',
    '.cpu-stick.cpu-active .cpu-stick-knob{transition:none;background:radial-gradient(circle at 35% 30%,#ffffff,var(--cpu-acc) 60%,#3b4252)}',
    '.cpu-stick-label{position:absolute;left:0;right:0;bottom:10px;text-align:center;font-size:10px;letter-spacing:.18em;opacity:.38;pointer-events:none}',
    // D-pad
    '.cpu-dpad{position:relative;align-self:center;flex:0 0 auto;width:min(100%,240px);aspect-ratio:1/1;border-radius:50%;background:rgba(255,255,255,.035)}',
    '.cpu-dpad-arm,.cpu-dpad-hub{position:absolute;width:34%;height:34%;background:linear-gradient(180deg,#2d3446,#1d2230)}',
    '.cpu-dpad-arm{border-radius:12px;box-shadow:inset 0 -3px 0 rgba(0,0,0,.3);transition:background .06s}',
    '.cpu-dpad-up{left:33%;top:0}.cpu-dpad-down{left:33%;bottom:0}.cpu-dpad-left{left:0;top:33%}.cpu-dpad-right{right:0;top:33%}',
    '.cpu-dpad-hub{left:33%;top:33%}',
    '.cpu-dpad-arm.cpu-on{background:var(--cpu-acc)}',
    // Tilt
    '.cpu-tilt{flex:1 1 auto;justify-content:center;align-items:stretch;gap:14px;padding:8px}',
    '.cpu-tilt-label,.cpu-tilt-note{text-align:center;font-size:11px;letter-spacing:.16em;opacity:.6}',
    '.cpu-wheel{position:relative;align-self:center;width:112px;height:112px;border-radius:50%;border:10px solid rgba(255,255,255,.2);transition:transform .06s linear}',
    '.cpu-wheel-spoke{position:absolute;left:50%;top:50%;width:10px;height:50%;margin-left:-5px;background:var(--cpu-acc);border-radius:5px}',
    '.cpu-gauge{position:relative;height:16px;border-radius:8px;background:rgba(255,255,255,.08);overflow:hidden}',
    '.cpu-gauge::after{content:"";position:absolute;left:50%;top:0;bottom:0;width:2px;margin-left:-1px;background:rgba(255,255,255,.55)}',
    '.cpu-gauge-fill{position:absolute;top:0;bottom:0;left:50%;width:0;background:var(--cpu-acc);border-radius:8px}',
    '.cpu-perm{align-self:center;min-height:44px;padding:0 20px;font-size:13px;color:#0b0d12;background:var(--cpu-acc);border:0}',
    // Card tray
    '.cpu-tray{gap:12px;align-items:center;padding:16px;border-radius:22px;background:radial-gradient(ellipse at 50% 25%,#23855199 0%,#145c36 55%,#0c4227 100%);box-shadow:inset 0 0 0 2px rgba(255,255,255,.08),inset 0 10px 30px rgba(0,0,0,.35)}',
    '.cpu-tray-head{display:flex;align-items:center;justify-content:space-between;gap:8px;width:100%;font-size:11px;letter-spacing:.14em;opacity:.9}',
    '.cpu-badge{padding:4px 10px;border-radius:999px;background:rgba(0,0,0,.35);color:#ffd45e;font-weight:800}',
    '.cpu-peekzone{display:flex;flex-direction:column;align-items:center;gap:10px;width:100%}',
    '.cpu-cards{display:flex;flex-wrap:wrap;justify-content:center;gap:8px;min-height:92px}',
    '.cpu-card{display:flex;align-items:center;justify-content:center;width:64px;height:92px;border-radius:9px;background:#fbfbf7;color:#15171c;font-size:26px;font-weight:800;box-shadow:0 4px 12px rgba(0,0,0,.35);transition:transform .18s}',
    '.cpu-card-red{color:#d22c3c}',
    '.cpu-card-back,.cpu-tray.cpu-hidden .cpu-card{color:transparent;background:repeating-linear-gradient(45deg,#7a1f2e 0 6px,#922637 6px 12px);border:3px solid #fbfbf7}',
    '.cpu-tray.cpu-peeking .cpu-card{transform:translateY(-6px)}',
    '.cpu-cards-empty{align-self:center;font-size:12px;letter-spacing:.14em;opacity:.55}',
    // Betting bar
    '.cpu-bet{gap:10px}',
    '.cpu-stepper{display:flex;align-items:center;gap:10px}',
    '.cpu-stepper .cpu-btn{flex:0 0 64px;min-height:56px;font-size:28px}',
    '.cpu-amt{flex:1 1 auto;text-align:center;font-size:30px;font-weight:800;font-variant-numeric:tabular-nums}',
    '.cpu-presets,.cpu-actions{display:grid;grid-auto-flow:column;grid-auto-columns:1fr;gap:8px}',
    '.cpu-presets .cpu-btn{min-height:38px;font-size:12px;border-radius:12px}',
    '.cpu-actions .cpu-btn{min-height:64px}',
    // Choices
    '.cpu-choices-w{gap:12px}',
    '.cpu-prompt-card{padding:18px;border-radius:20px;background:rgba(255,255,255,.06);font-size:20px;line-height:1.3;text-align:center}',
    '.cpu-choices{display:grid;grid-template-columns:1fr 1fr;grid-auto-rows:minmax(72px,1fr);gap:10px}',
    '.cpu-choices-3>.cpu-btn:last-child{grid-column:span 2}',
    '.cpu-btn.cpu-picked{box-shadow:0 0 0 3px #fff,0 6px 16px rgba(0,0,0,.28)}',
    // Buzzer
    '.cpu-buzz-w{align-items:center;justify-content:center}',
    '.cpu-btn.cpu-buzzer{flex:0 0 auto;width:min(82vmin,440px);height:min(82vmin,440px);max-width:100%;max-height:100%;border-radius:50%;font-size:32px;background:radial-gradient(circle at 40% 32%,#ff8a8a,#e0283c 58%,#9e1426);box-shadow:0 12px 0 #6e0c19,0 24px 40px rgba(0,0,0,.45)}',
    '.cpu-btn.cpu-buzzer.cpu-on{transform:translateY(9px);box-shadow:0 3px 0 #6e0c19,0 8px 18px rgba(0,0,0,.4)}',
    '.cpu-locked .cpu-buzzer{filter:grayscale(.85) brightness(.6)}',
    // Prompt + text
    '.cpu-prompt-w{gap:10px}',
    '.cpu-prompt-label{font-size:12px;letter-spacing:.14em;opacity:.7}',
    '.cpu-prompt{display:flex;gap:8px}',
    '.cpu-prompt .cpu-btn{flex:0 0 auto;min-width:96px;min-height:52px}',
    '.cpu-input{flex:1 1 auto;min-width:0;height:52px;padding:0 14px;border-radius:14px;border:2px solid rgba(255,255,255,.14);background:rgba(255,255,255,.06);color:#fff;font:inherit;font-size:17px;outline:none;-webkit-user-select:text;user-select:text;touch-action:manipulation}',
    '.cpu-input:focus{border-color:var(--cpu-acc)}',
    '.cpu-text{text-align:center;font-size:15px;opacity:.82}.cpu-text-lg{font-size:24px;font-weight:800}.cpu-text-sm{font-size:12px;letter-spacing:.12em}',
    // Lobby widget (createLobby)
    '.cpu-lobby-w{gap:14px;padding:18px;border-radius:22px;background:rgba(255,255,255,.04);box-shadow:inset 0 0 0 1px rgba(255,255,255,.07)}',
    '.cpu-lobby-title{font-size:22px;font-weight:900;text-align:center;letter-spacing:.02em}',
    '.cpu-lobby-sub{font-size:11px;letter-spacing:.16em;text-align:center;opacity:.65;text-transform:uppercase}',
    '.cpu-lobby-namerow{display:flex;gap:8px}',
    '.cpu-lobby-name{flex:1 1 auto;color:#fff;background:rgba(0,0,0,.35);border-color:rgba(255,255,255,.22);font-size:18px;font-weight:700;text-align:center}',
    '.cpu-lobby-colors{display:grid;grid-template-columns:repeat(6,1fr);gap:10px;justify-items:center}',
    '.cpu-lobby-sw{width:44px;height:44px;border-radius:50%;box-shadow:inset 0 -3px 0 rgba(0,0,0,.3),0 3px 10px rgba(0,0,0,.35);border:3px solid transparent;cursor:pointer;transition:transform .08s ease-out}',
    '.cpu-lobby-sw.cpu-lobby-sw-on{border-color:#fff;transform:scale(1.08)}',
    '.cpu-lobby-sw:active{transform:scale(.94)}',
    '.cpu-lobby-ready{min-height:72px;font-size:22px;letter-spacing:.1em}',
    '.cpu-lobby-ready.cpu-confirmed{filter:brightness(1.2) saturate(1.1)}',
    '.cpu-lobby-start{min-height:60px}',
    '.cpu-lobby-status{text-align:center;font-size:12px;letter-spacing:.1em;opacity:.7}',
    // Rotate overlay (locked orientation)
    '.cpu-cap-error{flex:1 1 auto;display:flex;flex-direction:column;justify-content:center;align-items:center;gap:10px;padding:18px;border-radius:20px;background:rgba(217,44,67,.14);border:2px solid rgba(255,77,94,.72);text-align:center}',
    '.cpu-cap-badge{padding:4px 10px;border-radius:999px;background:#d92c43;color:#fff;font-size:10px;font-weight:800;letter-spacing:.14em;text-transform:uppercase}',
    '.cpu-cap-title{font-size:16px;font-weight:800;color:#fff;letter-spacing:.02em}',
    '.cpu-cap-detail{font-size:12px;line-height:1.4;color:rgba(242,244,248,.82);max-width:340px}',
    '.cpu-cap-hint{font-size:11px;line-height:1.35;color:#9be8ff;font-family:ui-monospace,SFMono-Regular,Menlo,monospace;background:rgba(0,0,0,.35);padding:8px 10px;border-radius:10px;max-width:340px;word-break:break-word}',
    '.cpu-rotate{position:absolute;top:0;right:0;bottom:0;left:0;z-index:50;display:none;flex-direction:column;align-items:center;justify-content:center;gap:22px;background:#0b0d12;font-size:14px;font-weight:800;letter-spacing:.16em;text-align:center}',
    '.cpu-rotate-on .cpu-rotate{display:flex}',
    '.cpu-rotate-on .cpu-stage{visibility:hidden}',
    '.cpu-rotate-icon{width:52px;height:88px;border:3px solid var(--cpu-acc);border-radius:12px;animation:cpu-rot-l 1.9s ease-in-out infinite}',
    '.cpu-rotate-to-portrait .cpu-rotate-icon{animation-name:cpu-rot-p}',
    '@keyframes cpu-rot-l{0%,25%{transform:rotate(0)}60%,100%{transform:rotate(-90deg)}}',
    '@keyframes cpu-rot-p{0%,25%{transform:rotate(-90deg)}60%,100%{transform:rotate(0)}}',
    // iPad ergonomics: thumb-anchored side clusters, capped party trays (min-height keeps landscape iPhones out)
    '@media (min-width:600px) and (min-height:600px){',
    '.cpu-landscape .cpu-left,.cpu-landscape .cpu-right{flex:0 0 auto;width:clamp(240px,27vw,340px);max-height:min(100%,440px);align-self:flex-end}',
    '.cpu-landscape .cpu-left{margin-right:auto}.cpu-landscape .cpu-right{margin-left:auto}',
    '.cpu-landscape .cpu-center{flex:1 1 auto;max-width:520px;margin:0 auto}',
    '.cpu-portrait .cpu-center{max-width:520px;margin:0 auto}',
    '.cpu-thumbs{height:clamp(240px,34vh,380px);justify-content:space-between}',
    '.cpu-thumbs>.cpu-zone{flex:0 0 auto;width:clamp(220px,36vw,320px)}',
    '.cpu-tray-w{width:100%;max-width:520px;align-self:center}',
    '}'
  ].join('\n');

  function has(o, k) { return !!o && Object.prototype.hasOwnProperty.call(o, k); }
  function list(v) { return v == null ? [] : (Array.isArray(v) ? v : [v]); }
  function num(v, d) { return typeof v === 'number' && isFinite(v) ? v : d; }
  function clampNum(v, lo, hi) { return v < lo ? lo : (v > hi ? hi : v); }
  function round3(v) { var r = Math.round(v * 1000) / 1000; return r === 0 ? 0 : r; }
  function validBit(b) { return typeof b === 'number' && b >= 0 && b <= 30 && Math.floor(b) === b; }

  function safeCall(fn) {
    if (typeof fn !== 'function') return undefined;
    try { return fn.apply(null, Array.prototype.slice.call(arguments, 1)); } catch (e) { if (global.console) console.error(e); }
    return undefined;
  }

  function h(tag, cls, text) {
    var node = document.createElement(tag);
    if (cls) node.className = cls;
    if (text != null) node.textContent = String(text);
    return node;
  }

  function svgNode(tag, attrs) {
    var node = document.createElementNS(SVG_NS, tag);
    for (var k in attrs) if (has(attrs, k)) node.setAttribute(k, String(attrs[k]));
    return node;
  }

  function setClass(node, cls, on) {
    if (on) node.classList.add(cls); else node.classList.remove(cls);
  }

  function clearChildren(node) {
    while (node.firstChild) node.removeChild(node.firstChild);
  }

  function onTap(node, fn) {
    node.setAttribute('role', 'button');
    node.addEventListener('click', function (e) { if (e && e.preventDefault) e.preventDefault(); fn(e); });
  }

  function injectUICSS() {
    if (document.getElementById(UI_CSS_ID)) return;
    var style = document.createElement('style');
    style.id = UI_CSS_ID;
    style.textContent = UI_CSS;
    (document.head || document.documentElement).appendChild(style);
  }

  function readGrip() {
    var g = storageGet('localStorage', GRIP_KEY);
    return GRIP_MODES.indexOf(g) >= 0 ? g : 'auto';
  }

  function viewportOrientation() {
    var w = global.innerWidth || (document.documentElement && document.documentElement.clientWidth) || 0;
    var hgt = global.innerHeight || (document.documentElement && document.documentElement.clientHeight) || 0;
    return w > hgt ? 'landscape' : 'portrait';
  }

  function normalizeOrientation(o) {
    return o === 'landscape' || o === 'portrait' ? o : 'auto';
  }

  function hasLayout(spec) {
    for (var i = 0; i < LAYOUT_KEYS.length; i++) if (has(spec, LAYOUT_KEYS[i])) return true;
    return false;
  }

  // Phase layouts replace the base layout; non-layout keys (title, orientation, hooks...) inherit.
  function composeSpec(base, sub) {
    var out = {};
    for (var k in base) if (has(base, k) && LAYOUT_KEYS.indexOf(k) < 0 && k !== 'phases' && k !== 'initialPhase') out[k] = base[k];
    return assign(out, sub);
  }

  function resolveZones(spec, orient) {
    var over = spec[orient] && typeof spec[orient] === 'object' && !Array.isArray(spec[orient]) ? spec[orient] : null;
    var zones = {};
    for (var i = 0; i < ZONES.length; i++) {
      var z = ZONES[i];
      zones[z] = list(over && has(over, z) ? over[z] : spec[z]).slice();
    }
    var loose = list(over && has(over, 'widgets') ? over.widgets : spec.widgets);
    for (var j = 0; j < loose.length; j++) {
      var w = loose[j];
      if (w) zones[ZONES.indexOf(w.zone) >= 0 ? w.zone : 'center'].push(w);
    }
    return zones;
  }

  // One pointer per control: a second finger on the same control is ignored, so twin sticks
  // and simultaneous buttons never steal each other's touches.
  function onPointer(node, handlers) {
    var pid = null;
    function down(e) {
      if (pid !== null) return;
      if (handlers.down(e) === false) return;
      pid = e.pointerId;
      if (node.setPointerCapture) { try { node.setPointerCapture(pid); } catch (err) {} }
      if (e.cancelable !== false && e.preventDefault) e.preventDefault();
    }
    function move(e) {
      if (pid !== null && e.pointerId === pid && handlers.move) handlers.move(e);
    }
    function end(e) {
      if (pid === null || e.pointerId !== pid) return;
      pid = null;
      if (handlers.up) handlers.up(e, e.type !== 'pointerup');
    }
    var events = { pointerdown: down, pointermove: move, pointerup: end, pointercancel: end, lostpointercapture: end };
    for (var k in events) node.addEventListener(k, events[k]);
    return {
      active: function () { return pid !== null; },
      cancel: function () {
        if (pid === null) return;
        var p = pid;
        pid = null;
        if (node.releasePointerCapture) { try { node.releasePointerCapture(p); } catch (err) {} }
        if (handlers.up) handlers.up(null, true);
      },
      off: function () { for (var k2 in events) node.removeEventListener(k2, events[k2]); }
    };
  }

  // Shared button primitive: bit (held while pressed) or action (sent on press), optional hold-to-confirm ring.
  function makeButton(source, ctx, opts) {
    opts = opts || {};
    var item = assign({}, source);
    var node = h('div', 'cpu-btn' + (opts.cls ? ' ' + opts.cls : ''));
    node.setAttribute('role', 'button');
    var labelEl = h('span', 'cpu-label'), subEl = h('span', 'cpu-sub');
    node.appendChild(labelEl);
    node.appendChild(subEl);
    var ringEl = null, ringFill = null, colorCls = '', holdTimer = 0, confirmed = false;

    function holdMs() { return num(item.holdMs, 0) > 0 ? item.holdMs : 0; }

    function setRing(progress, ms) {
      if (!ringFill) return;
      ringFill.style.transition = ms ? 'stroke-dashoffset ' + Math.round(ms) + 'ms linear' : 'none';
      ringFill.style.strokeDashoffset = (RING_C * (1 - progress)).toFixed(2);
    }

    function syncRing() {
      var want = holdMs() > 0;
      if (want && !ringEl) {
        ringEl = svgNode('svg', { 'class': 'cpu-ring', viewBox: '0 0 100 100', 'aria-hidden': 'true' });
        ringEl.appendChild(svgNode('circle', { 'class': 'cpu-ring-track', cx: 50, cy: 50, r: RING_R }));
        ringFill = svgNode('circle', { 'class': 'cpu-ring-fill', cx: 50, cy: 50, r: RING_R });
        ringFill.style.strokeDasharray = RING_C.toFixed(2);
        ringEl.appendChild(ringFill);
        node.insertBefore(ringEl, node.firstChild);
        setRing(0, 0);
      } else if (!want && ringEl) {
        node.removeChild(ringEl);
        ringEl = ringFill = null;
      }
    }

    function render() {
      var color = BUTTON_COLORS.indexOf(item.color) >= 0 ? item.color : (opts.color || 'dark');
      if (colorCls) node.classList.remove(colorCls);
      colorCls = 'cpu-c-' + color;
      node.classList.add(colorCls);
      labelEl.textContent = item.label == null ? '' : String(item.label);
      subEl.textContent = item.sublabel == null ? '' : String(item.sublabel);
      setClass(subEl, 'cpu-none', item.sublabel == null || item.sublabel === '');
      setClass(node, 'cpu-disabled', !!item.disabled);
      node.setAttribute('aria-disabled', item.disabled ? 'true' : 'false');
      syncRing();
    }

    function press() {
      if (validBit(item.bit)) ctx.setBit(item.bit, true);
      else if (item.action) ctx.action(String(item.action), assign({}, item.payload, opts.payload ? opts.payload(item) : null));
      safeCall(opts.onPress, item);
    }

    function release() {
      if (validBit(item.bit)) ctx.setBit(item.bit, false);
      safeCall(opts.onRelease, item);
    }

    function confirm() {
      holdTimer = 0;
      confirmed = true;
      node.classList.add('cpu-confirmed');
      if (item.haptic !== false) ctx.haptic('success');
      press();
    }

    var ptr = onPointer(node, {
      down: function () {
        if (item.disabled || ctx.blocked() || (opts.canPress && !opts.canPress(item))) return false;
        confirmed = false;
        node.classList.add('cpu-on');
        var ms = holdMs();
        if (ms) {
          if (item.haptic !== false) ctx.haptic('light');
          node.classList.add('cpu-holding');
          setRing(0, 0);
          node.getBoundingClientRect(); // commit the empty ring so the fill transition restarts
          setRing(1, ms);
          holdTimer = setTimeout(confirm, ms);
        } else {
          if (item.haptic !== false) ctx.haptic(item.haptic || 'light');
          press();
        }
      },
      up: function () {
        var ms = holdMs(), wasConfirmed = confirmed;
        clearTimeout(holdTimer);
        holdTimer = 0;
        confirmed = false;
        node.classList.remove('cpu-on');
        node.classList.remove('cpu-holding');
        node.classList.remove('cpu-confirmed');
        setRing(0, wasConfirmed ? 0 : 160);
        if (!ms || wasConfirmed) release();
      }
    });

    render();
    return {
      el: node,
      item: item,
      patch: function (d) {
        if (!d || typeof d !== 'object') return;
        if (has(d, 'value') && !has(d, 'label')) item.label = d.value;
        var keys = ['label', 'sublabel', 'color', 'disabled', 'holdMs', 'bit', 'action', 'payload', 'haptic'];
        for (var i = 0; i < keys.length; i++) if (has(d, keys[i])) item[keys[i]] = d[keys[i]];
        render();
        if (item.disabled && ptr.active()) ptr.cancel();
      },
      cancel: ptr.cancel,
      destroy: function () { clearTimeout(holdTimer); ptr.off(); }
    };
  }

  function screenAngle() {
    var so = global.screen && global.screen.orientation;
    if (so && typeof so.angle === 'number') return so.angle;
    if (typeof global.orientation === 'number') return global.orientation;
    return 0;
  }

  // Steering angle in degrees, positive = turn right, for the current screen rotation.
  function steerAngle(e) {
    var a = ((Math.round(screenAngle()) % 360) + 360) % 360;
    var beta = num(e.beta, 0), gamma = num(e.gamma, 0);
    if (a === 90) return beta;
    if (a === 270) return -beta;
    if (a === 180) return -gamma;
    return gamma;
  }

  function tiltNeedsPermission() {
    var D = global.DeviceOrientationEvent;
    return !!(D && typeof D.requestPermission === 'function') && tiltState.permission !== 'granted';
  }

  function requestTiltPermission() {
    var D = global.DeviceOrientationEvent;
    if (!D || typeof D.requestPermission !== 'function') {
      tiltState.permission = 'granted';
      return Promise.resolve('granted');
    }
    var pending;
    try { pending = Promise.resolve(D.requestPermission()); } catch (e) { pending = Promise.reject(e); }
    return pending.then(function (s) {
      tiltState.permission = s === 'granted' ? 'granted' : 'denied';
      return tiltState.permission;
    }, function () {
      tiltState.permission = 'denied';
      return 'denied';
    });
  }

  function parseCard(c) {
    if (c == null || c === '?' || c === 'back') return { back: true };
    if (typeof c === 'object') {
      var s = c.suit || c.s || '';
      return { rank: String(c.rank || c.r || ''), suit: SUITS[String(s).toUpperCase()] || String(s), back: !!(c.back || c.hidden) };
    }
    var str = String(c), last = str.slice(-1), up = last.toUpperCase();
    if (str.length >= 2 && SUITS[up]) return { rank: str.slice(0, -1), suit: SUITS[up] };
    if ('♠♥♦♣'.indexOf(last) >= 0) return { rank: str.slice(0, -1), suit: last };
    return { rank: str, suit: '' };
  }

  function cardNode(c) {
    var card = parseCard(c);
    if (card.back) return h('div', 'cpu-card cpu-card-back');
    var red = card.suit === SUITS.H || card.suit === SUITS.D;
    return h('div', 'cpu-card' + (red ? ' cpu-card-red' : ''), card.rank + card.suit);
  }

  // ---- Widgets: factory(cfg, ctx) -> { el, patch?, cancel?, destroy?, recenter?, mounted?, wantsRecenterButton? } ----

  widgetTypes.joystick = function (cfg, ctx) {
    var axis = cfg.axis === 'right' ? 'right' : 'left';
    var dynamic = cfg.mode !== 'static';
    var dz = clampNum(num(cfg.deadzone, 0.12), 0, 0.9);
    var wrap = h('div', 'cpu-joy cpu-grow');
    if (cfg.shoulder && typeof cfg.shoulder === 'object') {
      var sh = ctx.child(assign({ type: 'button', color: 'dark' }, cfg.shoulder), 'shoulder');
      if (sh && sh.el) { sh.el.classList.add('cpu-btn-sm'); wrap.appendChild(sh.el); }
    }
    var area = h('div', 'cpu-stick ' + (dynamic ? 'cpu-stick-dynamic' : 'cpu-stick-static'));
    var base = h('div', 'cpu-stick-base'), knob = h('div', 'cpu-stick-knob');
    base.appendChild(knob);
    area.appendChild(base);
    if (cfg.label) area.appendChild(h('div', 'cpu-stick-label', cfg.label));
    wrap.appendChild(area);
    var r = 60, ox = 0, oy = 0, atEdge = false;

    function radiusFor(rect) {
      return num(cfg.radius, 0) > 0 ? cfg.radius : clampNum(Math.min(rect.width || 0, rect.height || 0) * 0.3, 44, 96);
    }
    function sizeBase(rad) {
      var k = Math.round(rad * 0.9);
      base.style.width = base.style.height = (rad * 2) + 'px';
      base.style.marginLeft = base.style.marginTop = (-rad) + 'px';
      knob.style.width = knob.style.height = k + 'px';
      knob.style.marginLeft = knob.style.marginTop = (-k / 2) + 'px';
    }
    function rest() {
      base.style.left = '50%';
      base.style.top = '50%';
      knob.style.transform = 'translate3d(0px,0px,0)';
      area.classList.remove('cpu-active');
    }
    function track(x, y) {
      var dx = (x - ox) / r, dy = (y - oy) / r, mag = Math.sqrt(dx * dx + dy * dy);
      if (mag > 1) { dx /= mag; dy /= mag; mag = 1; }
      knob.style.transform = 'translate3d(' + (dx * r).toFixed(1) + 'px,' + (dy * r).toFixed(1) + 'px,0)';
      var scaled = mag <= dz ? 0 : (mag - dz) / (1 - dz);
      var k = mag > 0 ? scaled / mag : 0;
      ctx.setAxes(axis, dx * k, dy * k);
      if (!atEdge && mag >= 0.98) {
        atEdge = true;
        if (cfg.edgeHaptic !== false) ctx.haptic('tap');
      } else if (atEdge && mag < 0.85) {
        atEdge = false;
      }
    }
    var ptr = onPointer(area, {
      down: function (e) {
        if (ctx.blocked()) return false;
        var rect = area.getBoundingClientRect();
        r = radiusFor(rect);
        sizeBase(r);
        if (dynamic) {
          ox = e.clientX; oy = e.clientY;
          base.style.left = (ox - rect.left) + 'px';
          base.style.top = (oy - rect.top) + 'px';
        } else {
          ox = rect.left + rect.width / 2; oy = rect.top + rect.height / 2;
        }
        area.classList.add('cpu-active');
        atEdge = false;
        track(e.clientX, e.clientY);
      },
      move: function (e) { track(e.clientX, e.clientY); },
      up: function () { rest(); atEdge = false; ctx.setAxes(axis, 0, 0); }
    });
    return {
      el: wrap,
      mounted: function () { sizeBase(radiusFor(area.getBoundingClientRect())); rest(); },
      cancel: ptr.cancel,
      destroy: ptr.off
    };
  };

  widgetTypes.tilt = function (cfg, ctx) {
    var axis = cfg.axis === 'right' ? 'right' : 'left';
    var maxAngle = Math.max(1, num(cfg.maxAngle, 35)), dz = clampNum(num(cfg.deadzone, 4), 0, maxAngle - 0.5);
    var wrap = h('div', 'cpu-tilt cpu-grow');
    var label = h('div', 'cpu-tilt-label', cfg.label == null ? 'TILT TO STEER' : cfg.label);
    var wheel = h('div', 'cpu-wheel');
    wheel.appendChild(h('div', 'cpu-wheel-spoke'));
    var gauge = h('div', 'cpu-gauge'), fill = h('div', 'cpu-gauge-fill');
    gauge.appendChild(fill);
    var permBtn = h('div', 'cpu-chip cpu-perm', cfg.permissionLabel || 'TAP TO ENABLE TILT');
    var note = h('div', 'cpu-tilt-note cpu-none');
    wrap.appendChild(label);
    wrap.appendChild(wheel);
    wrap.appendChild(gauge);
    wrap.appendChild(permBtn);
    wrap.appendChild(note);
    var raw = 0, value = 0, listening = false, gotData = false, silenceTimer = 0;
    var dragId = null, dragX0 = 0, dragSpan = 110;

    function showNote(text) { note.textContent = text; setClass(note, 'cpu-none', !text); }
    function render() {
      var pct = Math.abs(value) * 50;
      fill.style.left = (value < 0 ? 50 - pct : 50).toFixed(1) + '%';
      fill.style.width = pct.toFixed(1) + '%';
      wheel.style.transform = 'rotate(' + (value * 90).toFixed(1) + 'deg)';
    }
    function setSteer(out) {
      value = ctx.blocked() ? 0 : round3(clampNum(out, -1, 1));
      ctx.setAxes(axis, value, 0);
      render();
    }
    function apply() {
      if (dragId !== null) return;
      var v = raw - (tiltState.offset[axis] || 0);
      if (cfg.invert) v = -v;
      var mag = Math.abs(v);
      var out = mag <= dz ? 0 : clampNum((mag - dz) / (maxAngle - dz), 0, 1) * (v < 0 ? -1 : 1);
      setSteer(out);
    }
    function onOrient(e) {
      if (!e || (e.beta == null && e.gamma == null)) return;
      if (!gotData) { gotData = true; showNote(''); }
      raw = steerAngle(e);
      apply();
    }
    function onDown(e) {
      if (e.target === permBtn || dragId !== null) return;
      dragId = e.pointerId;
      dragX0 = e.clientX;
      var rect = wheel.getBoundingClientRect ? wheel.getBoundingClientRect() : null;
      dragSpan = Math.max(70, rect && rect.width ? rect.width * 0.65 : 110);
      if (wrap.setPointerCapture) { try { wrap.setPointerCapture(dragId); } catch (_) {} }
      if (e.preventDefault) e.preventDefault();
    }
    function onMove(e) {
      if (e.pointerId !== dragId) return;
      var dx = e.clientX - dragX0;
      if (cfg.invert) dx = -dx;
      setSteer(dx / dragSpan);
      if (e.preventDefault) e.preventDefault();
    }
    function onUp(e) {
      if (e.pointerId !== dragId) return;
      dragId = null;
      setSteer(0);
    }
    wrap.addEventListener('pointerdown', onDown);
    wrap.addEventListener('pointermove', onMove);
    wrap.addEventListener('pointerup', onUp);
    wrap.addEventListener('pointercancel', onUp);
    function start() {
      if (listening) return;
      listening = true;
      permBtn.classList.add('cpu-none');
      if (!isSecureContext()) {
        showNote(cfg.httpFallbackLabel || 'DRAG WHEEL TO STEER (TILT FALLBACK)');
        return;
      }
      global.addEventListener('deviceorientation', onOrient);
      clearTimeout(silenceTimer);
      silenceTimer = setTimeout(function () { if (!gotData) showNote(cfg.noDataLabel || 'DRAG WHEEL TO STEER'); }, 2500);
    }
    onTap(permBtn, function () {
      requestTiltPermission().then(function (state) {
        if (state === 'granted') { showNote(''); start(); ctx.haptic('success'); }
        else showNote(cfg.deniedLabel || 'DRAG WHEEL TO STEER (TILT DENIED)');
      });
    });
    if (!isSecureContext()) start();
    else if (tiltNeedsPermission()) permBtn.classList.remove('cpu-none');
    else start();
    render();
    return {
      el: wrap,
      wantsRecenterButton: !!cfg.recenterButton,
      recenter: function () { tiltState.offset[axis] = raw; apply(); ctx.haptic('select'); },
      cancel: function () { dragId = null; value = 0; ctx.setAxes(axis, 0, 0); render(); },
      destroy: function () {
        clearTimeout(silenceTimer);
        global.removeEventListener('deviceorientation', onOrient);
        wrap.removeEventListener('pointerdown', onDown);
        wrap.removeEventListener('pointermove', onMove);
        wrap.removeEventListener('pointerup', onUp);
        wrap.removeEventListener('pointercancel', onUp);
      },
      value: function () { return value; }
    };
  };

  widgetTypes.button = function (cfg, ctx) {
    var b = makeButton(cfg, ctx, { cls: cfg.size === 'sm' ? 'cpu-btn-sm' : '' });
    return { el: b.el, patch: b.patch, cancel: b.cancel, destroy: b.destroy };
  };

  widgetTypes.buttons = function (cfg, ctx) {
    var layout = ['grid-2x2', 'stack', 'row'].indexOf(cfg.layout) >= 0 ? cfg.layout : 'grid-2x2';
    var wrap = h('div', 'cpu-btns cpu-' + layout);
    var items = list(cfg.items || cfg.buttons);
    var btns = [];
    for (var i = 0; i < items.length; i++) {
      if (!items[i]) continue;
      var b = makeButton(items[i], ctx.sub(i), {});
      if (items[i].id != null) ctx.register(items[i].id, b.patch);
      wrap.appendChild(b.el);
      btns.push(b);
    }
    function each(fn) { for (var j = 0; j < btns.length; j++) fn(btns[j], j); }
    return {
      el: wrap,
      patch: function (d) {
        if (Array.isArray(d.items)) each(function (b, j) { if (d.items[j]) b.patch(d.items[j]); });
        if (has(d, 'disabled')) each(function (b) { b.patch({ disabled: d.disabled }); });
      },
      cancel: function () { each(function (b) { b.cancel(); }); },
      destroy: function () { each(function (b) { b.destroy(); }); }
    };
  };

  widgetTypes.dpad = function (cfg, ctx) {
    var eight = cfg.ways === 8 || cfg.mode === '8way' || cfg.diagonals === true;
    var dz = clampNum(num(cfg.deadzone, 0.2), 0, 0.9);
    var pad = h('div', 'cpu-dpad');
    var arms = {}, dirs = { up: false, down: false, left: false, right: false };
    for (var d in DPAD_BITS) { arms[d] = h('div', 'cpu-dpad-arm cpu-dpad-' + d); pad.appendChild(arms[d]); }
    pad.appendChild(h('div', 'cpu-dpad-hub'));

    function apply(next) {
      var changed = false, any = false;
      for (var k in DPAD_BITS) {
        if (next[k]) any = true;
        if (next[k] === dirs[k]) continue;
        dirs[k] = next[k];
        changed = true;
        ctx.setBit(DPAD_BITS[k], next[k]);
        setClass(arms[k], 'cpu-on', next[k]);
      }
      if (changed && any) ctx.haptic('tap');
    }
    function resolve(e) {
      var n = { up: false, down: false, left: false, right: false };
      var rect = pad.getBoundingClientRect();
      var dx = e.clientX - (rect.left + rect.width / 2), dy = e.clientY - (rect.top + rect.height / 2);
      var rad = Math.max(1, Math.min(rect.width, rect.height) / 2);
      if (Math.sqrt(dx * dx + dy * dy) / rad < dz) return n;
      if (eight) {
        var sector = Math.round(Math.atan2(dy, dx) / (Math.PI / 4)); // 0 = right, 2 = down, +-4 = left, -2 = up
        n.right = sector >= -1 && sector <= 1;
        n.down = sector >= 1 && sector <= 3;
        n.left = sector >= 3 || sector <= -3;
        n.up = sector <= -1 && sector >= -3;
      } else if (Math.abs(dx) > Math.abs(dy)) {
        n[dx > 0 ? 'right' : 'left'] = true;
      } else {
        n[dy > 0 ? 'down' : 'up'] = true;
      }
      return n;
    }
    var ptr = onPointer(pad, {
      down: function (e) { if (ctx.blocked()) return false; apply(resolve(e)); },
      move: function (e) { apply(resolve(e)); },
      up: function () { apply({ up: false, down: false, left: false, right: false }); }
    });
    return { el: pad, cancel: ptr.cancel, destroy: ptr.off };
  };

  widgetTypes.cardTray = function (cfg, ctx) {
    var s = { cards: list(cfg.cards), badge: cfg.badge, label: cfg.label, peek: !!cfg.peek };
    var toggleMode = cfg.peekMode === 'toggle';
    var wrap = h('div', 'cpu-tray cpu-tray-w');
    var head = h('div', 'cpu-tray-head'), labelEl = h('span', 'cpu-tray-label'), badgeEl = h('span', 'cpu-badge');
    head.appendChild(labelEl);
    head.appendChild(badgeEl);
    var zone = h('div', 'cpu-peekzone'), cardsEl = h('div', 'cpu-cards'), peekBtn = h('div', 'cpu-chip cpu-peek');
    zone.appendChild(cardsEl);
    zone.appendChild(peekBtn);
    wrap.appendChild(head);
    wrap.appendChild(zone);
    var revealed = false;

    function renderCards() {
      clearChildren(cardsEl);
      for (var i = 0; i < s.cards.length; i++) cardsEl.appendChild(cardNode(s.cards[i]));
      if (!s.cards.length) cardsEl.appendChild(h('div', 'cpu-cards-empty', cfg.emptyLabel || 'NO CARDS'));
    }
    function renderHead() {
      labelEl.textContent = s.label == null ? '' : String(s.label);
      badgeEl.textContent = s.badge == null ? '' : String(s.badge);
      setClass(badgeEl, 'cpu-none', s.badge == null || s.badge === '');
      setClass(head, 'cpu-none', !labelEl.textContent && !badgeEl.textContent);
    }
    function renderPeek() {
      var hidden = !!(s.peek && !revealed);
      setClass(peekBtn, 'cpu-none', !s.peek);
      setClass(wrap, 'cpu-hidden', hidden);
      setClass(wrap, 'cpu-peeking', s.peek && revealed);
      if (hidden) cardsEl.setAttribute('aria-hidden', 'true');
      else cardsEl.removeAttribute('aria-hidden');
      peekBtn.textContent = revealed ? (toggleMode ? 'HIDE' : 'PEEKING') : (toggleMode ? 'TAP TO PEEK' : 'HOLD TO PEEK');
    }
    function reveal(on) {
      if (!s.peek || revealed === on) return;
      revealed = on;
      renderPeek();
      ctx.haptic(on ? 'select' : 'light');
      ctx.action('peek', { on: on });
    }
    var ptr = onPointer(zone, {
      down: function () {
        if (!s.peek || ctx.blocked()) return false;
        reveal(toggleMode ? !revealed : true);
      },
      up: function () { if (!toggleMode) reveal(false); }
    });
    renderHead();
    renderCards();
    renderPeek();
    return {
      el: wrap,
      patch: function (d) {
        if (has(d, 'cards') || Array.isArray(d.value)) { s.cards = list(has(d, 'cards') ? d.cards : d.value); renderCards(); }
        if (has(d, 'badge')) s.badge = d.badge;
        if (has(d, 'label')) s.label = d.label;
        if (has(d, 'peek')) { s.peek = !!d.peek; if (!s.peek) revealed = false; }
        renderHead();
        renderPeek();
      },
      cancel: function () { ptr.cancel(); if (toggleMode) reveal(false); },
      destroy: ptr.off
    };
  };

  widgetTypes.bettingBar = function (cfg, ctx) {
    var s = {
      value: num(cfg.value, num(cfg.min, 0)),
      step: Math.max(0.0001, num(cfg.step, 1)),
      min: num(cfg.min, 0),
      max: num(cfg.max, Infinity),
      pot: num(cfg.pot, null),
      disabled: !!cfg.disabled
    };
    var prefix = cfg.prefix == null ? '' : String(cfg.prefix);
    var wrap = h('div', 'cpu-bet cpu-tray-w');
    var labelEl = h('div', 'cpu-prompt-label' + (cfg.label ? '' : ' cpu-none'), cfg.label || '');
    var stepper = h('div', 'cpu-stepper'), amtEl = h('div', 'cpu-amt');
    var presetsEl = h('div', 'cpu-presets'), actionsEl = h('div', 'cpu-actions');
    var repeatTimer = 0, presetBtns = [], presetDefs = [], actionBtns = [];

    function fmt(v) { return prefix + (Math.round(v * 100) / 100); }
    function setValue(v, silent, initial) {
      v = clampNum(num(v, s.value), s.min, s.max);
      var changed = v !== s.value;
      s.value = v;
      amtEl.textContent = fmt(v);
      if (!initial) ctx.remember({ value: v }); // the constructor must not clobber replayed memory
      if (changed && !silent) { ctx.haptic('tap'); safeCall(cfg.onChange, v); }
    }
    function stepBy(dir) { setValue(s.value + dir * s.step); }
    function stopRepeat() { clearTimeout(repeatTimer); repeatTimer = 0; }
    function startRepeat(dir) {
      stopRepeat();
      var tick = function () { stepBy(dir); repeatTimer = setTimeout(tick, 90); };
      repeatTimer = setTimeout(tick, 420);
    }
    function presetValue(p) {
      if (p && typeof p === 'object') return typeof p.value === 'number' ? p.value : presetValue(p.label);
      var key = String(p).toUpperCase().replace(/\s+/g, '');
      if (key === 'MIN') return s.min;
      if (key === 'MAX' || key === 'ALL-IN' || key === 'ALLIN') return isFinite(s.max) ? s.max : null;
      if (key === 'POT') return s.pot;
      if (key === '½POT' || key === '1/2POT' || key === 'HALFPOT') return s.pot == null ? null : s.pot / 2;
      var n = parseFloat(key);
      return isFinite(n) ? n : null;
    }
    function presetLabel(p) { return p && typeof p === 'object' ? p.label : p; }
    function refreshPresets() {
      for (var i = 0; i < presetBtns.length; i++) presetBtns[i].patch({ disabled: s.disabled || presetValue(presetDefs[i]) == null });
    }
    function renderPresets() {
      for (var i = 0; i < presetBtns.length; i++) presetBtns[i].destroy();
      clearChildren(presetsEl);
      presetBtns = [];
      presetDefs = list(cfg.presets);
      presetDefs.forEach(function (p, idx) {
        var b = makeButton({ label: presetLabel(p), color: 'dark' }, ctx.sub('preset' + idx), {
          onPress: function () { var v = presetValue(p); if (v != null) setValue(s.step % 1 === 0 ? Math.round(v) : v); }
        });
        presetsEl.appendChild(b.el);
        presetBtns.push(b);
      });
      setClass(presetsEl, 'cpu-none', !presetDefs.length);
      refreshPresets();
    }
    var minus = makeButton({ label: '−', color: 'dark' }, ctx.sub('minus'), {
      onPress: function () { stepBy(-1); startRepeat(-1); }, onRelease: stopRepeat
    });
    var plus = makeButton({ label: '+', color: 'dark' }, ctx.sub('plus'), {
      onPress: function () { stepBy(1); startRepeat(1); }, onRelease: stopRepeat
    });
    minus.el.classList.add('cpu-step-minus');
    plus.el.classList.add('cpu-step-plus');
    stepper.appendChild(minus.el);
    stepper.appendChild(amtEl);
    stepper.appendChild(plus.el);
    list(cfg.actions).forEach(function (item, idx) {
      if (!item) return;
      var b = makeButton(item, ctx.sub('action' + idx), {
        payload: function (it) {
          var inject = it.amt === true || (it.amt !== false && /^(raise|bet)$/i.test(String(it.action || '')));
          return inject ? { amt: s.value } : null;
        }
      });
      if (item.id != null) ctx.register(item.id, b.patch);
      actionsEl.appendChild(b.el);
      actionBtns.push(b);
    });
    setClass(actionsEl, 'cpu-none', !actionBtns.length);
    wrap.appendChild(labelEl);
    wrap.appendChild(stepper);
    wrap.appendChild(presetsEl);
    wrap.appendChild(actionsEl);
    renderPresets();
    setValue(s.value, true, true);

    function all() { return [minus, plus].concat(presetBtns, actionBtns); }
    return {
      el: wrap,
      patch: function (d) {
        if (has(d, 'min')) s.min = num(d.min, s.min);
        if (has(d, 'max')) s.max = d.max == null ? Infinity : num(d.max, s.max);
        if (has(d, 'step')) s.step = Math.max(0.0001, num(d.step, s.step));
        if (has(d, 'pot')) s.pot = num(d.pot, null);
        if (has(d, 'label')) { labelEl.textContent = d.label == null ? '' : String(d.label); setClass(labelEl, 'cpu-none', !d.label); }
        if (has(d, 'presets')) { cfg = assign({}, cfg, { presets: d.presets }); renderPresets(); }
        if (Array.isArray(d.actions)) d.actions.forEach(function (p, i) { if (p && actionBtns[i]) actionBtns[i].patch(p); });
        if (has(d, 'disabled')) {
          s.disabled = !!d.disabled;
          [minus, plus].concat(actionBtns).forEach(function (b) { b.patch({ disabled: s.disabled }); });
        }
        refreshPresets();
        setValue(has(d, 'value') ? d.value : s.value, true);
      },
      value: function () { return s.value; },
      cancel: function () { stopRepeat(); all().forEach(function (b) { b.cancel(); }); },
      destroy: function () { stopRepeat(); all().forEach(function (b) { b.destroy(); }); }
    };
  };

  widgetTypes.choices = function (cfg, ctx) {
    var s = { prompt: cfg.prompt, choices: list(cfg.choices), selected: null, locked: false };
    var lockOnAnswer = cfg.lockOnAnswer !== false;
    var wrap = h('div', 'cpu-choices-w cpu-tray-w');
    var promptEl = h('div', 'cpu-prompt-card'), grid = h('div', 'cpu-choices');
    wrap.appendChild(promptEl);
    wrap.appendChild(grid);
    var btns = [];

    function renderPrompt() {
      promptEl.textContent = s.prompt == null ? '' : String(s.prompt);
      setClass(promptEl, 'cpu-none', !promptEl.textContent);
    }
    function renderStates() {
      for (var i = 0; i < btns.length; i++) {
        setClass(btns[i].el, 'cpu-picked', s.selected === i);
        btns[i].patch({ disabled: s.locked && s.selected !== i });
      }
    }
    function pick(i, choice) {
      if (s.locked) return;
      s.selected = i;
      if (lockOnAnswer) s.locked = true;
      ctx.remember({ selected: i, locked: s.locked });
      ctx.action(cfg.action || 'answer', { choice: choice });
      ctx.haptic('success');
      renderStates();
    }
    function renderChoices() {
      for (var i = 0; i < btns.length; i++) btns[i].destroy();
      clearChildren(grid);
      btns = [];
      var shown = s.choices.slice(0, 4);
      shown.forEach(function (c, idx) {
        var item = c && typeof c === 'object' ? assign({}, c) : { label: String(c) };
        var choice = item.value !== undefined ? item.value : (item.id !== undefined ? item.id : idx);
        if (!item.color) item.color = CHOICE_COLORS[idx % CHOICE_COLORS.length];
        item.bit = undefined;
        item.action = null;
        var b = makeButton(item, ctx.sub('choice' + idx), { onPress: function () { pick(idx, choice); } });
        grid.appendChild(b.el);
        btns.push(b);
      });
      grid.className = 'cpu-choices cpu-choices-' + shown.length;
      renderStates();
    }
    renderPrompt();
    renderChoices();
    return {
      el: wrap,
      patch: function (d) {
        if (has(d, 'prompt')) { s.prompt = d.prompt; renderPrompt(); }
        if (has(d, 'choices')) {
          s.choices = list(d.choices);
          if (!has(d, 'selected')) { s.selected = null; s.locked = false; ctx.remember({ selected: null, locked: false }); }
          renderChoices();
        }
        if (d.reset) { s.selected = null; s.locked = false; ctx.remember({ selected: null, locked: false }); }
        if (has(d, 'selected')) s.selected = d.selected == null ? null : d.selected | 0;
        if (has(d, 'locked')) s.locked = !!d.locked;
        renderStates();
      },
      cancel: function () { btns.forEach(function (b) { b.cancel(); }); },
      destroy: function () { btns.forEach(function (b) { b.destroy(); }); }
    };
  };

  widgetTypes.buzzer = function (cfg, ctx) {
    var lockoutMs = Math.max(0, num(cfg.lockoutMs, 0)), lockedUntil = 0, lockTimer = 0;
    var wrap = h('div', 'cpu-buzz-w cpu-grow');
    var item = assign({ label: 'BUZZ', color: 'red', haptic: 'heavy' }, cfg);
    if (!validBit(item.bit) && !item.action) item.action = 'buzz';
    function unlock() { lockedUntil = 0; lockTimer = 0; wrap.classList.remove('cpu-locked'); }
    function lock(ms) {
      lockedUntil = now() + ms;
      wrap.classList.add('cpu-locked');
      clearTimeout(lockTimer);
      lockTimer = setTimeout(unlock, ms);
    }
    var btn = makeButton(item, ctx, {
      cls: 'cpu-buzzer',
      canPress: function () { return now() >= lockedUntil; },
      onPress: function () { if (lockoutMs > 0) lock(lockoutMs); }
    });
    wrap.appendChild(btn.el);
    return {
      el: wrap,
      patch: function (d) {
        if (has(d, 'lockoutMs')) lockoutMs = Math.max(0, num(d.lockoutMs, lockoutMs));
        if (num(d.lockout, 0) > 0) lock(d.lockout);
        if (d.unlock) { clearTimeout(lockTimer); unlock(); }
        btn.patch(d);
      },
      cancel: btn.cancel,
      destroy: function () { clearTimeout(lockTimer); btn.destroy(); }
    };
  };

  widgetTypes.prompt = function (cfg, ctx) {
    var maxLen = Math.max(1, num(cfg.maxLength, 80));
    var wrap = h('div', 'cpu-prompt-w cpu-tray-w');
    var labelEl = h('div', 'cpu-prompt-label' + (cfg.label ? '' : ' cpu-none'), cfg.label || '');
    var row = h('div', 'cpu-prompt');
    var input = h('input', 'cpu-input');
    input.setAttribute('type', 'text');
    input.setAttribute('maxlength', String(maxLen));
    input.setAttribute('autocomplete', 'off');
    input.setAttribute('autocorrect', 'off');
    input.setAttribute('enterkeyhint', 'send');
    input.setAttribute('placeholder', cfg.placeholder || 'Type here…');
    function submit() {
      var text = String(input.value || '').trim().slice(0, maxLen);
      if (!text) { ctx.haptic('warn'); return; }
      ctx.action(cfg.action || 'prompt', { text: text });
      input.value = '';
      if (cfg.blurOnSubmit !== false && input.blur) input.blur();
      ctx.haptic('success');
    }
    var btn = makeButton({ label: cfg.submitLabel || 'SEND', color: cfg.color || 'green' }, ctx.sub('submit'), { onPress: submit });
    function onKey(e) { if (e && (e.key === 'Enter' || e.keyCode === 13)) { if (e.preventDefault) e.preventDefault(); submit(); } }
    input.addEventListener('keydown', onKey);
    row.appendChild(input);
    row.appendChild(btn.el);
    wrap.appendChild(labelEl);
    wrap.appendChild(row);
    return {
      el: wrap,
      patch: function (d) {
        if (has(d, 'label')) { labelEl.textContent = d.label == null ? '' : String(d.label); setClass(labelEl, 'cpu-none', !d.label); }
        if (has(d, 'placeholder')) input.setAttribute('placeholder', String(d.placeholder || ''));
        if (has(d, 'value')) input.value = d.value == null ? '' : String(d.value);
        if (has(d, 'disabled')) { input.disabled = !!d.disabled; btn.patch({ disabled: !!d.disabled }); }
      },
      cancel: btn.cancel,
      destroy: function () { input.removeEventListener('keydown', onKey); btn.destroy(); }
    };
  };

  // CouchKit.createLobby's phone widget: name/color picker + READY toggle + optional host START,
  // backed by localStorage so a reconnect keeps the player's choices. The TV pushes per-slot
  // snapshots through couchPatch[cfg.id] (isHost, canStart, humanCount, readyCount, mySeat).
  widgetTypes.lobby = function (cfg, ctx) {
    var LOBBY_COLORS = ['#f5d365', '#5ce1ff', '#6ef57a', '#ff7396', '#c586ff', '#ffb27a'];
    var LOBBY_KEY = 'couchkit_lobby_prefs_v1';

    var stored = {};
    try { stored = JSON.parse(storageGet('localStorage', LOBBY_KEY) || '') || {}; } catch (e) { stored = {}; }
    var profile = loadProfile();
    var name = clip(typeof stored.name === 'string' ? stored.name : profile.name, NAME_MAX);
    var color = (typeof stored.color === 'string' && LOBBY_COLORS.indexOf(stored.color) >= 0)
      ? stored.color
      : LOBBY_COLORS[0];
    var ready = false;
    var isHost = false;
    var canStart = false;
    var humanCount = 0;
    var readyCount = 0;

    var wrap = h('div', 'cpu-lobby-w cpu-tray-w');
    var titleEl = h('div', 'cpu-lobby-title', cfg.title || 'LOBBY');
    var subtitleEl = h('div', 'cpu-lobby-sub', cfg.subtitle || 'Pick a name and color');
    var nameRow = h('div', 'cpu-lobby-namerow');
    var nameInput = h('input', 'cpu-input cpu-lobby-name');
    nameInput.setAttribute('type', 'text');
    nameInput.setAttribute('maxlength', String(NAME_MAX));
    nameInput.setAttribute('placeholder', cfg.namePlaceholder || 'Your name');
    nameInput.setAttribute('autocomplete', 'off');
    nameInput.setAttribute('autocorrect', 'off');
    nameInput.setAttribute('enterkeyhint', 'done');
    nameInput.value = name;
    nameRow.appendChild(nameInput);

    var colorRow = h('div', 'cpu-lobby-colors');
    var swatches = [];
    for (var ci = 0; ci < LOBBY_COLORS.length; ci++) {
      (function (c) {
        var sw = h('div', 'cpu-lobby-sw' + (c === color ? ' cpu-lobby-sw-on' : ''));
        sw.style.setProperty('background', c);
        sw.setAttribute('data-color', c);
        sw.setAttribute('role', 'button');
        sw.setAttribute('aria-label', 'Color ' + c);
        onTap(sw, function () { setColor(c); });
        colorRow.appendChild(sw);
        swatches.push(sw);
      })(LOBBY_COLORS[ci]);
    }

    var readyBtn = h('div', 'cpu-btn cpu-c-green cpu-lobby-ready');
    readyBtn.setAttribute('role', 'button');
    var readyLabelEl = h('span', 'cpu-label', 'READY');
    readyBtn.appendChild(readyLabelEl);

    var startBtn = h('div', 'cpu-btn cpu-c-gold cpu-lobby-start cpu-none');
    startBtn.setAttribute('role', 'button');
    var startLabelEl = h('span', 'cpu-label', 'START GAME');
    startBtn.appendChild(startLabelEl);

    var statusLine = h('div', 'cpu-lobby-status', 'Waiting for the TV…');

    wrap.appendChild(titleEl);
    wrap.appendChild(subtitleEl);
    wrap.appendChild(nameRow);
    wrap.appendChild(colorRow);
    wrap.appendChild(readyBtn);
    wrap.appendChild(startBtn);
    wrap.appendChild(statusLine);

    function savePrefs() {
      storageSet('localStorage', LOBBY_KEY, JSON.stringify({ name: name, color: color }));
    }

    function pushReady() {
      ctx.send({ couchLobby: 'ready', name: name, color: color, ready: ready });
    }

    function pushName() {
      ctx.send({ couchLobby: 'name', name: name });
    }

    function pushColor() {
      ctx.send({ couchLobby: 'color', color: color });
    }

    function renderReady() {
      setClass(readyBtn, 'cpu-confirmed', ready);
      readyLabelEl.textContent = ready ? 'READY ✓' : 'READY';
      setClass(startBtn, 'cpu-none', !(isHost && canStart));
    }

    function renderStatus() {
      var people = humanCount === 1 ? '1 player' : humanCount + ' players';
      var tail = isHost
        ? (canStart ? 'ready to start' : (humanCount ? 'waiting for ready' : 'waiting for players'))
        : 'waiting for host';
      statusLine.textContent = people + ' in lobby — ' + tail;
    }

    function setColor(c) {
      if (color === c) return;
      color = c;
      for (var i = 0; i < swatches.length; i++) {
        setClass(swatches[i], 'cpu-lobby-sw-on', swatches[i].getAttribute('data-color') === c);
      }
      ctx.haptic('select');
      savePrefs();
      pushColor();
      if (ready) pushReady();
    }

    function onInput() {
      name = clip(nameInput.value, NAME_MAX);
      savePrefs();
    }
    function onBlur() { pushName(); }
    function onKey(e) {
      if (e && (e.key === 'Enter' || e.keyCode === 13)) {
        if (e.preventDefault) e.preventDefault();
        pushName();
        if (nameInput.blur) nameInput.blur();
      }
    }
    nameInput.addEventListener('input', onInput);
    nameInput.addEventListener('blur', onBlur);
    nameInput.addEventListener('keydown', onKey);

    var readyPtr = onPointer(readyBtn, {
      down: function () {
        if (readyBtn.classList.contains('cpu-disabled') || ctx.blocked()) return false;
        readyBtn.classList.add('cpu-on');
      },
      up: function () {
        readyBtn.classList.remove('cpu-on');
        ready = !ready;
        ctx.haptic(ready ? 'success' : 'select');
        renderReady();
        renderStatus();
        savePrefs();
        pushReady();
      }
    });

    var startPtr = onPointer(startBtn, {
      down: function () {
        if (startBtn.classList.contains('cpu-none') || ctx.blocked()) return false;
        startBtn.classList.add('cpu-on');
      },
      up: function () {
        startBtn.classList.remove('cpu-on');
        if (!isHost || !canStart) return;
        ctx.haptic('success');
        ctx.send({ couchLobby: 'start' });
      }
    });

    function patch(d) {
      if (!d || typeof d !== 'object') return;
      if (has(d, 'title')) titleEl.textContent = d.title == null ? '' : String(d.title);
      if (has(d, 'subtitle')) subtitleEl.textContent = d.subtitle == null ? '' : String(d.subtitle);
      if (has(d, 'isHost')) isHost = !!d.isHost;
      if (has(d, 'canStart')) canStart = !!d.canStart;
      if (has(d, 'humanCount')) humanCount = d.humanCount | 0;
      if (has(d, 'readyCount')) readyCount = d.readyCount | 0;
      renderReady();
      renderStatus();
    }

    renderReady();
    renderStatus();
    return {
      el: wrap,
      patch: patch,
      cancel: function () { readyPtr.cancel(); startPtr.cancel(); },
      destroy: function () {
        nameInput.removeEventListener('input', onInput);
        nameInput.removeEventListener('blur', onBlur);
        nameInput.removeEventListener('keydown', onKey);
        readyPtr.off();
        startPtr.off();
      }
    };
  };

  widgetTypes.text = function (cfg) {
    var node = h('div', 'cpu-text cpu-text-' + (cfg.size === 'lg' || cfg.size === 'sm' ? cfg.size : 'md'), cfg.text == null ? '' : cfg.text);
    return {
      el: node,
      patch: function (d) {
        var t = has(d, 'text') ? d.text : d.value;
        if (t !== undefined) node.textContent = t == null ? '' : String(t);
      }
    };
  };

  function trimASCII(s) {
    return s.replace(/^[ \t\r\n]+|[ \t\r\n]+$/g, '');
  }

  function isSecureContext() {
    if (typeof global.isSecureContext === 'boolean') return global.isSecureContext;
    return !!(global.location && global.location.protocol === 'https:');
  }

  function normalizeCapabilities(req) {
    if (!req) return [];
    var arr = Array.isArray(req) ? req : [req];
    var out = [];
    for (var i = 0; i < arr.length; i++) {
      if (arr[i] === 'secureContext' && out.indexOf('secureContext') < 0) out.push('secureContext');
    }
    return out;
  }

  function widgetRequirements(type, cfg) {
    var out = has(widgetMeta, type) ? widgetMeta[type].requires.slice() : [];
    var extra = cfg && cfg.requires ? normalizeCapabilities(cfg.requires) : [];
    for (var i = 0; i < extra.length; i++) if (out.indexOf(extra[i]) < 0) out.push(extra[i]);
    return out;
  }

  function hasValidFallback(type, cfg) {
    var fb = cfg && typeof cfg.fallback === 'string' ? cfg.fallback : '';
    if (!fb) return false;
    var trimmed = trimASCII(fb);
    if (!trimmed) return false;
    if (has(widgetBuiltInFallbacks, type)) return widgetBuiltInFallbacks[type].indexOf(fb) >= 0;
    return fb === trimmed;
  }

  function missingCapabilities(type, cfg) {
    var reqs = widgetRequirements(type, cfg);
    if (!reqs.length || hasValidFallback(type, cfg)) return [];
    var missing = [];
    for (var i = 0; i < reqs.length; i++) {
      if (reqs[i] === 'secureContext' && !isSecureContext()) missing.push('secureContext');
    }
    return missing;
  }

  function makeCapabilityErrorWidget(type, missing) {
    var fallbackHint = type === 'tilt' ? "fallback: 'drag'" : "fallback: 'flick'";
    var hint = "CouchKit.configure({ transport: 'relay', relay: { url: 'https://your-relay.example' } }) or { transport: 'localTls' }, or set " + fallbackHint;
    var msg = 'CouchPhone: widget "' + type + '" requires ' + missing.join(', ') +
      ' (HTTPS), which is unavailable on this page. Enable ' + hint + ' on the widget.';
    if (global.console && typeof global.console.error === 'function') console.error(msg);

    var wrap = h('div', 'cpu-cap-error cpu-grow');
    wrap.setAttribute('role', 'alert');
    wrap.setAttribute('data-cpu-error', 'missing-capability');
    wrap.setAttribute('data-cpu-missing', missing.join(','));
    wrap.appendChild(h('div', 'cpu-cap-badge', 'SECURE CONTEXT REQUIRED'));
    wrap.appendChild(h('div', 'cpu-cap-title', 'Widget "' + type + '" needs HTTPS'));
    wrap.appendChild(h('div', 'cpu-cap-detail',
      'Missing capability: ' + missing.join(', ') + '. This pad page is served over plain HTTP, so browser motion and orientation APIs are blocked.'));
    wrap.appendChild(h('div', 'cpu-cap-hint', hint));
    return { el: wrap };
  }

  function defineWidget(type, factory, meta) {
    if (typeof type !== 'string' || !type || typeof factory !== 'function') throw new TypeError('CouchPhone.defineWidget(type, factory)');
    widgetTypes[type] = factory;
    var reqs = normalizeCapabilities((meta && meta.requires) || factory.requires);
    if (reqs.length) widgetMeta[type] = { requires: reqs };
    else delete widgetMeta[type];
  }

  var browserLocked = false;
  function lockBrowserGestures() {
    if (browserLocked || typeof document === 'undefined' || !document.addEventListener) return;
    browserLocked = true;
    var stop = function (e) {
      var tag = e && e.target && e.target.tagName;
      if (tag === 'INPUT' || tag === 'TEXTAREA' || tag === 'SELECT') return;
      if (e && e.preventDefault) e.preventDefault();
    };
    document.addEventListener('gesturestart', stop, { passive: false });
    document.addEventListener('gesturechange', stop, { passive: false });
    document.addEventListener('gestureend', stop, { passive: false });
    document.addEventListener('dblclick', stop, { passive: false });
    document.addEventListener('contextmenu', stop);
  }

  function mount(root, spec) {
    if (typeof document === 'undefined') throw new Error('CouchPhone.mount requires a DOM');
    if (typeof root === 'string') root = document.querySelector(root);
    root = root || document.body;
    spec = spec || {};
    injectUICSS();
    lockBrowserGestures();

    var baseSpec = spec, activeSpec = spec, phaseName = null, titleOverride = null;
    var orientationMode = 'auto', currentOrient = null, overlayOn = false, grip = readGrip();
    var instances = [], targets = {}, contrib = {}, memory = {};
    var lastSent = null, lastSentAt = -1e9, sendTimer = 0, settleTimer = 0, suspended = 0, destroyed = false;
    var connOpts = spec.connect || {};

    var rootEl = h('div', 'cpu-root');
    var topBar = h('div', 'cpu-top');
    var dotEl = h('span', 'cpu-dot'), seatEl = h('span', 'cpu-seat', 'P–'), titleEl = h('span', 'cpu-title');
    var rttEl = h('span', 'cpu-rtt cpu-none');
    var recenterBtn = h('div', 'cpu-chip cpu-recenter cpu-none', 'RECENTER');
    var gripBtn = h('div', 'cpu-chip cpu-grip cpu-none');
    var stage = h('div', 'cpu-stage');
    var overlay = h('div', 'cpu-rotate'), overlayText = h('div', 'cpu-rotate-text');
    topBar.appendChild(dotEl);
    topBar.appendChild(seatEl);
    topBar.appendChild(rttEl);
    topBar.appendChild(titleEl);
    topBar.appendChild(recenterBtn);
    topBar.appendChild(gripBtn);
    overlay.appendChild(h('div', 'cpu-rotate-icon'));
    overlay.appendChild(overlayText);
    rootEl.appendChild(topBar);
    rootEl.appendChild(stage);
    rootEl.appendChild(overlay);

    // ---- State loop ----

    function displayName() {
      return loadProfile().name || clip(connOpts.name || spec.name, NAME_MAX) || 'Player';
    }

    function slot(id) {
      return contrib[id] || (contrib[id] = { mx: 0, my: 0, rx: 0, ry: 0, b: 0 });
    }

    // Axes: the strongest contributor per stick wins; buttons: OR across all widgets.
    function mergedState() {
      var s = { mx: 0, my: 0, rx: 0, ry: 0, b: 0 };
      for (var id in contrib) {
        if (!has(contrib, id)) continue;
        var c = contrib[id];
        if (c.mx * c.mx + c.my * c.my > s.mx * s.mx + s.my * s.my) { s.mx = c.mx; s.my = c.my; }
        if (c.rx * c.rx + c.ry * c.ry > s.rx * s.rx + s.ry * s.ry) { s.rx = c.rx; s.ry = c.ry; }
        s.b |= c.b;
      }
      return s;
    }

    function sameState(a, b) {
      return !!a && !!b && a.mx === b.mx && a.my === b.my && a.rx === b.rx && a.ry === b.ry && a.b === b.b;
    }

    function flushState(force) {
      clearTimeout(sendTimer);
      sendTimer = 0;
      if (destroyed) return;
      var s = mergedState();
      if (!force && sameState(s, lastSent)) return;
      if (conn.send({ t: 's', mx: s.mx, my: s.my, rx: s.rx, ry: s.ry, b: s.b, n: displayName() })) {
        lastSent = s;
        lastSentAt = now();
      }
    }

    function scheduleState(immediate) {
      if (destroyed || suspended) return;
      if (immediate) { flushState(false); return; }
      if (sendTimer) return;
      var wait = STATE_INTERVAL_MS - (now() - lastSentAt);
      if (wait <= 0) flushState(false);
      else sendTimer = setTimeout(function () { sendTimer = 0; flushState(false); }, wait);
    }

    // ---- Widget lifecycle ----

    function registerTarget(key, fn) {
      (targets[key] = targets[key] || []).push(fn);
      if (memory[key]) safeCall(fn, memory[key]);
    }

    function makeCtx(id) {
      return {
        id: id,
        setAxes: function (axis, x, y) {
          var c = slot(id), kx = axis === 'right' ? 'rx' : 'mx', ky = axis === 'right' ? 'ry' : 'my';
          x = round3(clampNum(num(x, 0), -1, 1));
          y = round3(clampNum(num(y, 0), -1, 1));
          if (c[kx] === x && c[ky] === y) return;
          c[kx] = x;
          c[ky] = y;
          scheduleState(false);
        },
        setBit: function (bit, on) {
          if (!validBit(bit)) return;
          var c = slot(id), mask = 1 << bit, next = on ? (c.b | mask) : (c.b & ~mask);
          if (next === c.b) return;
          c.b = next;
          scheduleState(true);
        },
        action: function (name, extra) {
          var msg = assign({}, extra, { a: name });
          safeCall(activeSpec.onAction, msg, api);
          return conn.send(msg);
        },
        send: function (obj) { return conn.send(obj); },
        haptic: function (kind) { if (activeSpec.haptics !== false) haptic(kind); },
        remember: function (data) { memory[id] = assign(memory[id] || {}, data); },
        blocked: function () { return overlayOn; },
        orientation: function () { return currentOrient; },
        sub: function (key) { return makeCtx(id + '#' + key); },
        child: function (cfg, key) { return createInstance(cfg, id + '/' + key); },
        register: function (key, fn) { registerTarget(String(key), fn); }
      };
    }

    function createInstance(cfg, fallbackId) {
      if (!cfg || typeof cfg !== 'object') return null;
      var type = String(cfg.type || '');
      // The lobby widget's patches always arrive as couchPatch.lobby, so an unnamed lobby
      // defaults to the 'lobby' target instead of the zone fallback (lobby@center0, ...).
      var id = cfg.id != null ? String(cfg.id) : (type === 'lobby' ? 'lobby' : fallbackId);
      var missing = missingCapabilities(type, cfg);
      if (!missing.length && !has(widgetTypes, type)) {
        if (global.console) console.warn('CouchPhone.mount: unknown widget type "' + type + '"');
        return null;
      }
      var inst = missing.length ? makeCapabilityErrorWidget(type, missing) : (widgetTypes[type](cfg, makeCtx(id)) || {});
      inst.id = id;
      inst.type = type;
      if (inst.el) {
        inst.el.classList.add('cpu-w');
        inst.el.setAttribute('data-cpu-type', type);
        inst.el.setAttribute('data-cpu-id', id);
        if (cfg.flex != null) inst.el.style.flex = String(cfg.flex);
      }
      instances.push(inst);
      if (typeof inst.patch === 'function') registerTarget(id, inst.patch);
      return inst;
    }

    function cancelAll() {
      suspended++;
      for (var i = 0; i < instances.length; i++) safeCall(instances[i].cancel);
      suspended--;
      scheduleState(true);
    }

    function teardown() {
      var old = instances;
      instances = [];
      targets = {};
      suspended++;
      for (var i = 0; i < old.length; i++) { safeCall(old[i].cancel); safeCall(old[i].destroy); }
      suspended--;
      contrib = {};
    }

    function effectiveOrientation() {
      if (orientationMode !== 'auto') return orientationMode;
      if (grip !== 'auto') return grip;
      return viewportOrientation();
    }

    function updateOverlay() {
      var show = orientationMode !== 'auto' && viewportOrientation() !== orientationMode;
      overlayText.textContent = 'ROTATE DEVICE TO ' + (orientationMode === 'portrait' ? 'PORTRAIT' : 'LANDSCAPE');
      setClass(rootEl, 'cpu-rotate-on', show);
      setClass(rootEl, 'cpu-rotate-to-portrait', orientationMode === 'portrait');
      var wasOn = overlayOn;
      overlayOn = show;
      if (show && !wasOn) cancelAll();
    }

    function renderChrome() {
      titleEl.textContent = titleOverride != null ? titleOverride : (activeSpec.title == null ? '' : String(activeSpec.title));
      var wantsRecenter = false;
      for (var i = 0; i < instances.length; i++) if (instances[i].wantsRecenterButton) wantsRecenter = true;
      setClass(recenterBtn, 'cpu-none', !wantsRecenter);
      setClass(gripBtn, 'cpu-none', orientationMode !== 'auto' || activeSpec.gripToggle === false);
      gripBtn.textContent = grip.toUpperCase();
    }

    function build(morph) {
      teardown();
      currentOrient = effectiveOrientation();
      var zones = resolveZones(activeSpec, currentOrient);
      rootEl.className = 'cpu-root cpu-' + currentOrient + (activeSpec.className ? ' ' + activeSpec.className : '');
      clearChildren(stage);
      var zoneEls = {};
      for (var zi = 0; zi < ZONES.length; zi++) {
        var z = ZONES[zi], zoneEl = h('div', 'cpu-zone cpu-' + z), cfgs = zones[z];
        for (var i = 0; i < cfgs.length; i++) {
          var inst = createInstance(cfgs[i], (cfgs[i] && cfgs[i].type) + '@' + z + i);
          if (inst && inst.el) zoneEl.appendChild(inst.el);
        }
        zoneEls[z] = zoneEl.firstChild ? zoneEl : null;
      }
      if (currentOrient === 'landscape') {
        for (var li = 0; li < ZONES.length; li++) if (zoneEls[ZONES[li]]) stage.appendChild(zoneEls[ZONES[li]]);
      } else {
        if (zoneEls.center) stage.appendChild(zoneEls.center);
        if (zoneEls.left || zoneEls.right) {
          var thumbs = h('div', 'cpu-thumbs');
          if (zoneEls.left) thumbs.appendChild(zoneEls.left);
          if (zoneEls.right) thumbs.appendChild(zoneEls.right);
          stage.appendChild(thumbs);
        }
      }
      renderChrome();
      updateOverlay();
      if (morph) {
        stage.classList.remove('cpu-morph');
        void stage.offsetWidth; // restart the morph animation
        stage.classList.add('cpu-morph');
      }
      for (var mi = 0; mi < instances.length; mi++) safeCall(instances[mi].mounted);
      scheduleState(true);
    }

    // ---- Phases + live patches ----

    function setPhase(next) {
      if (destroyed) return false;
      var sub;
      if (typeof next === 'string') {
        if (!has(baseSpec.phases, next)) {
          if (global.console) console.warn('CouchPhone.mount: unknown phase "' + next + '"');
          return false;
        }
        sub = baseSpec.phases[next];
        phaseName = next;
      } else if (next && typeof next === 'object') {
        sub = next;
        phaseName = typeof next.name === 'string' ? next.name : null;
      } else {
        return false;
      }
      activeSpec = composeSpec(baseSpec, sub);
      orientationMode = normalizeOrientation(activeSpec.orientation);
      memory = {};
      titleOverride = null;
      build(true);
      safeCall(activeSpec.onPhase, phaseName, api);
      return true;
    }

    function patch(data) {
      if (destroyed) return false;
      if (typeof data === 'string') { try { data = JSON.parse(data); } catch (e) { return false; } }
      if (!data || typeof data !== 'object') return false;
      for (var key in data) {
        if (!has(data, key)) continue;
        var val = data[key];
        if (val === null || typeof val !== 'object' || Array.isArray(val)) val = { value: val };
        if (key === 'title' && !targets.title) {
          titleOverride = val.value == null ? '' : String(val.value);
          titleEl.textContent = titleOverride;
          continue;
        }
        memory[key] = assign(memory[key] || {}, val);
        var fns = (targets[key] || []).slice();
        for (var i = 0; i < fns.length; i++) safeCall(fns[i], val);
      }
      return true;
    }

    function handleTVMessage(d) {
      if (typeof d === 'string') { try { d = JSON.parse(d); } catch (e) { return false; } }
      if (!d || typeof d !== 'object') return false;
      var handled = false;
      if (d.couchLayout != null) handled = setPhase(d.couchLayout) || handled;
      if (d.couchPatch && typeof d.couchPatch === 'object') handled = patch(d.couchPatch) || handled;
      return handled;
    }

    function recenter() {
      var any = false;
      for (var i = 0; i < instances.length; i++) if (typeof instances[i].recenter === 'function') { safeCall(instances[i].recenter); any = true; }
      return any;
    }

    // ---- Chrome + viewport ----

    var mountStatus = '';
    function renderStatus(st) {
      mountStatus = st;
      setClass(dotEl, 'cpu-on', st === 'seated');
      dotEl.setAttribute('data-status', String(st));
      if (st === 'full') seatEl.textContent = 'FULL';
      if (st !== 'seated') setClass(rttEl, 'cpu-none', true);
    }

    function renderLatency(l) {
      if (mountStatus !== 'seated' || !l || l.rttMs == null) return;
      rttEl.textContent = Math.round(l.rttMs) + ' ms';
      setClass(rttEl, 'cpu-none', false);
    }

    function renderSeat(seat) {
      seatEl.textContent = 'P' + seat;
      rootEl.style.setProperty('--cpu-acc', SEAT_COLORS[(seat - 1) & 3]);
    }

    function onViewportChange() {
      if (destroyed) return;
      if (effectiveOrientation() !== currentOrient) build(true);
      else updateOverlay();
    }

    function onOrientationChange() {
      onViewportChange();
      clearTimeout(settleTimer);
      settleTimer = setTimeout(onViewportChange, 300); // iOS reports new dimensions late
    }

    function onTouchMove(e) {
      var t = e && e.target;
      if (t && (t.tagName === 'INPUT' || t.tagName === 'TEXTAREA')) return;
      if (e && e.cancelable !== false && e.preventDefault) e.preventDefault();
    }

    function preventDefault(e) { if (e && e.preventDefault) e.preventDefault(); }

    onTap(gripBtn, function () {
      grip = GRIP_MODES[(GRIP_MODES.indexOf(grip) + 1) % GRIP_MODES.length];
      storageSet('localStorage', GRIP_KEY, grip);
      gripBtn.textContent = grip.toUpperCase();
      if (activeSpec.haptics !== false) haptic('select');
      onViewportChange();
    });
    onTap(recenterBtn, function () { recenter(); });

    global.addEventListener('resize', onViewportChange);
    global.addEventListener('orientationchange', onOrientationChange);
    rootEl.addEventListener('touchmove', onTouchMove, { passive: false });
    rootEl.addEventListener('gesturestart', preventDefault);
    rootEl.addEventListener('contextmenu', preventDefault);

    var hapticFlashTimer = 0;
    function flashHapticFallback() {
      if (destroyed || activeSpec.haptics === false) return;
      setClass(rootEl, 'cpu-haptic-flash', true);
      clearTimeout(hapticFlashTimer);
      hapticFlashTimer = setTimeout(function () { setClass(rootEl, 'cpu-haptic-flash', false); }, 110);
    }

    var ownsConn = !spec.conn;
    var conn = spec.conn || connect(assign({}, connOpts, {
      name: connOpts.name || spec.name,
      onMessage: function (d, c) {
        handleTVMessage(d);
        safeCall(connOpts.onMessage, d, c);
        safeCall(activeSpec.onMessage, d, api);
      },
      onHaptic: function (ms, c, vibrated) {
        if (!vibrated) flashHapticFallback();
        safeCall(connOpts.onHaptic, ms, c, vibrated);
      },
      onState: function (st, c) { renderStatus(st); safeCall(connOpts.onState, st, c); },
      onLatency: function (l, c) { renderLatency(l); safeCall(connOpts.onLatency, l, c); },
      onSeat: function (seat, c) { renderSeat(seat); flushState(true); safeCall(connOpts.onSeat, seat, c); }
    }));
    if (!ownsConn && typeof conn.state === 'function') {
      var st0 = conn.state();
      renderStatus(st0.status);
      if (st0.seat) renderSeat(st0.seat);
    }

    var api = {
      conn: conn,
      el: rootEl,
      setPhase: setPhase,
      patch: patch,
      recenter: recenter,
      handleMessage: handleTVMessage,
      phase: function () { return phaseName; },
      orientation: function () { return currentOrient; },
      state: function () { return mergedState(); },
      widget: function (id) {
        for (var i = 0; i < instances.length; i++) if (instances[i].id === String(id)) return instances[i];
        return null;
      },
      destroy: function () {
        if (destroyed) return;
        teardown();
        flushState(false); // release everything on the TV side
        destroyed = true;
        clearTimeout(sendTimer);
        clearTimeout(settleTimer);
        clearTimeout(hapticFlashTimer);
        global.removeEventListener('resize', onViewportChange);
        global.removeEventListener('orientationchange', onOrientationChange);
        rootEl.removeEventListener('touchmove', onTouchMove, { passive: false });
        rootEl.removeEventListener('gesturestart', preventDefault);
        rootEl.removeEventListener('contextmenu', preventDefault);
        if (rootEl.parentNode) rootEl.parentNode.removeChild(rootEl);
        if (document.documentElement) document.documentElement.classList.remove('cpu-lock');
        if (ownsConn) conn.close();
      }
    };

    if (document.documentElement) document.documentElement.classList.add('cpu-lock');
    root.appendChild(rootEl);

    var initial = spec.initialPhase;
    if (initial == null && spec.phases && !hasLayout(spec)) initial = Object.keys(spec.phases)[0];
    if (initial != null && has(spec.phases, initial)) {
      phaseName = initial;
      activeSpec = composeSpec(spec, spec.phases[initial]);
    }
    orientationMode = normalizeOrientation(activeSpec.orientation);
    build(false);
    return api;
  }

  if (typeof document !== 'undefined') {
    for (var gi = 0; gi < GESTURE_EVENTS.length; gi++) document.addEventListener(GESTURE_EVENTS[gi], markUserGesture, true);
    for (var i = 0; i < UNLOCK_EVENTS.length; i++) document.addEventListener(UNLOCK_EVENTS[i], onFirstGesture, true);
    document.addEventListener('visibilitychange', function () {
      if (document.visibilityState !== 'visible') return;
      acquireWakeLock();
      if (audioCtx && audioCtx.state !== 'running') { try { audioCtx.resume(); } catch (e) {} }
    });
  }

  global.CouchPhone = {
    __couchkit: true,
    version: '1.1.0',
    PROFILE_KEY: PROFILE_KEY,
    loadProfile: loadProfile,
    saveProfile: saveProfile,
    compressAvatar: compressAvatar,
    haptic: haptic,
    setSoundMode: setSoundMode,
    unlockAudio: unlockAudio,
    requestWakeLock: requestWakeLock,
    releaseWakeLock: releaseWakeLock,
    connect: connect,
    mount: mount,
    defineWidget: defineWidget,
    isSecureContext: isSecureContext,
    widgetRequirements: function (type) { return widgetRequirements(String(type || ''), null); },
    requestTiltPermission: requestTiltPermission,
    GRIP_KEY: GRIP_KEY
  };
})(typeof window !== 'undefined' ? window : this);
