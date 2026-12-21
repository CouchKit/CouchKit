import Foundation
import JavaScriptCore

/// JS side of the GL command batch (see `CouchGLBatchOpCode` and `CouchGLQueue` in CouchGLShim.h).
///
/// Under tvOS's interpreter-only JSC every bridged call drops and re-takes the JSLock once per C API
/// call, so a `uniform4f` costs six lock round trips. The wrapper returned here records the per-frame
/// hot calls into native-owned typed arrays instead. Every native entry point replays the queue before
/// it runs, so methods the wrapper does not override (inherited from the native context) stay in order
/// without any JS-side bookkeeping. The host replays whatever is left before presenting the frame.
///
/// Queued handle arguments are encoded from their `__id` (a read-only own property of every native
/// wrapper) and resolved natively by kind, so only objects carrying a real handle's id can name it. An
/// explicit `undefined` float reads as 0 on both paths; an argument whose conversion throws skips the
/// queued call (the exception propagates, as in WebGL). Methods must be called on the context object
/// itself (or an object inheriting from it); a call whose receiver does not reach a native context (for
/// example a `Proxy` around it, which JavaScriptCore's C API does not see through) is a no-op.
public enum CouchGLBatch {
    /// `COUCHKIT_GL_BATCH=0` publishes the raw native context instead (A/B switch).
    public static var isEnabled: Bool {
        ProcessInfo.processInfo.environment["COUCHKIT_GL_BATCH"] != "0"
    }

    /// Wraps `gl`, which must expose `__registerBatch` / `__flushBatch`. Returns nil (and logs why) when
    /// the batch cannot be installed, in which case callers keep using `gl` directly.
    /// `methodNames` lists the native context's methods (`couch_gl_method_names`) in case its own
    /// property names omit some; every method and constant not overridden is hoisted onto the wrapper.
    public static func wrap(_ gl: JSValue, in ctx: JSContext, methodNames: [String] = []) -> JSValue? {
        let previousException = ctx.exception
        ctx.exception = nil
        defer { if ctx.exception == nil { ctx.exception = previousException } }
        let result = ctx.evaluateScript(script)?.call(withArguments: [gl, methodNames])
        if let exc = ctx.exception {
            NSLog("[CouchKit3D] GL batch wrapper threw: %@", exc.toString() ?? "?")
            ctx.exception = nil
            return nil
        }
        guard let result, result.isObject else {
            NSLog("[CouchKit3D] GL batch unavailable: no native queue")
            return nil
        }
        return result
    }

    public static let script = """
    (function (gl, methodNames) {
      'use strict';
      if (typeof gl.__registerBatch !== 'function' || typeof gl.__flushBatch !== 'function') return null;
      var arrays = gl.__registerBatch();
      if (!arrays) return null;
      // Built-ins are bound up front so later patches (Function.prototype.call, TypedArray.prototype.set)
      // cannot run code between reserving queue space and finishing a record.
      var bind = Function.prototype.bind, apply = Reflect.apply;
      function bound(fn, self) { return bind.call(fn, self); }
      var hasOwn = bound(Function.prototype.call, Object.prototype.hasOwnProperty);
      var getDesc = Object.getOwnPropertyDescriptor, getProto = Object.getPrototypeOf;
      var Q = arrays[0], P = arrays[1], H = arrays[2];
      var retainFB = typeof arrays[3] === 'function' ? arrays[3] : null;
      var locLookup = typeof arrays[4] === 'function' ? arrays[4] : null;
      var version = typeof arrays[5] === 'number' ? arrays[5] : 2;
      var bufLookup = typeof arrays[6] === 'function' ? arrays[6] : null;
      var nativeFlush = bound(gl.__flushBatch, gl);
      var QCAP = Q.length, PCAP = P.length;
      var TypedArrayProto = getProto(Float32Array.prototype);
      function intrinsic(name) { return bind.call(Function.prototype.call, getDesc(TypedArrayProto, name).get); }
      // The element type and length come from the view's internal slots, not its prototype or own properties.
      var typeOf = intrinsic(Symbol.toStringTag), lengthOf = intrinsic('length');
      var bufferOf = intrinsic('buffer'), byteOffsetOf = intrinsic('byteOffset'), byteLengthOf = intrinsic('byteLength');
      var PI = new Int32Array(bufferOf(P), byteOffsetOf(P), byteLengthOf(P) >>> 2);
      var PU = new Uint32Array(bufferOf(P), byteOffsetOf(P), byteLengthOf(P) >>> 2);
      var setPayload = bound(Float32Array.prototype.set, P);
      var setIntPayload = bound(Int32Array.prototype.set, PI);
      var setUintPayload = bound(Uint32Array.prototype.set, PU);
      // H = [records, payload, nativeDepth]. Arguments are converted before space is reserved, so a
      // valueOf that queues or flushes cannot interleave with a half-written record; while a native
      // method is running (nativeDepth > 0) hot ops call straight through so they keep call order.
      function reserve(k) {
        var i = H[0];
        if (i > QCAP - k) { nativeFlush(); i = 0; }
        return i;
      }
      // 0 is an explicit null. Anything that is not a handle reads as NaN and the call is dropped right
      // there (before later arguments convert), like the binding rejecting it.
      // Real handle ids are never 0, so an object whose __id is 0 (a placeholder) is rejected, not a null.
      function id(o) { return o === null || o === undefined ? 0 : (+o.__id || NaN); }
      // Number() rather than unary +, which throws on BigInt where the binding's ToNumber does not.
      var toNumber = Number;
      function num(x) { return typeof x === 'number' ? x : toNumber(x); }
      function f(x) { return x === undefined ? 0 : num(x); }

      var w = Object.create(gl);
      function def(name, fn) {
        Object.defineProperty(w, name, { value: fn, writable: true, configurable: true, enumerable: true });
      }
      function native(name) { var fn = gl[name]; return typeof fn === 'function' ? bound(fn, gl) : null; }
      // A hot op called on any receiver other than this wrapper (method borrowed with .call, or detached)
      // goes to the native method with that receiver, which resolves (or rejects) the context itself.
      function raw(name) { return gl[name]; }

      function op1(name, code) { var nf = native(name), rf = raw(name); if (nf) def(name, function (a) {
        if (this !== w) return apply(rf, this, [a]);
        if (H[2] !== 0) return nf(a);
        if (typeof a !== 'number') a = toNumber(a);
        var i = H[0]; if (i > QCAP - 2) { nativeFlush(); i = 0; }
        Q[i] = code; Q[i + 1] = a; H[0] = i + 2; }); }
      // Conversions and queue space are inlined: each extra function call is a measurable share of a hot op
      // in the interpreter. z: an explicit undefined reads as 0 (like f) instead of NaN (like num).
      function op2(name, code, z) { var nf = native(name), rf = raw(name); if (nf) def(name, function (a, b) {
        if (this !== w) return apply(rf, this, [a, b]);
        if (H[2] !== 0) return nf(a, b);
        if (typeof a !== 'number') a = z && a === undefined ? 0 : toNumber(a);
        if (typeof b !== 'number') b = z && b === undefined ? 0 : toNumber(b);
        var i = H[0]; if (i > QCAP - 3) { nativeFlush(); i = 0; }
        Q[i] = code; Q[i + 1] = a; Q[i + 2] = b; H[0] = i + 3; }); }
      function op3(name, code) { var nf = native(name), rf = raw(name); if (nf) def(name, function (a, b, c) {
        if (this !== w) return apply(rf, this, [a, b, c]);
        if (H[2] !== 0) return nf(a, b, c);
        if (typeof a !== 'number') a = toNumber(a);
        if (typeof b !== 'number') b = toNumber(b);
        if (typeof c !== 'number') c = toNumber(c);
        var i = H[0]; if (i > QCAP - 4) { nativeFlush(); i = 0; } Q[i] = code; Q[i + 1] = a; Q[i + 2] = b; Q[i + 3] = c; H[0] = i + 4; }); }
      function op4(name, code, z) { var nf = native(name), rf = raw(name); if (nf) def(name, function (a, b, c, d) {
        if (this !== w) return apply(rf, this, [a, b, c, d]);
        if (H[2] !== 0) return nf(a, b, c, d);
        if (typeof a !== 'number') a = z && a === undefined ? 0 : toNumber(a);
        if (typeof b !== 'number') b = z && b === undefined ? 0 : toNumber(b);
        if (typeof c !== 'number') c = z && c === undefined ? 0 : toNumber(c);
        if (typeof d !== 'number') d = z && d === undefined ? 0 : toNumber(d);
        var i = H[0]; if (i > QCAP - 5) { nativeFlush(); i = 0; } Q[i] = code; Q[i + 1] = a; Q[i + 2] = b; Q[i + 3] = c; Q[i + 4] = d; H[0] = i + 5; }); }
      function op5(name, code) { var nf = native(name), rf = raw(name); if (nf) def(name, function (a, b, c, d, e) {
        if (this !== w) return apply(rf, this, [a, b, c, d, e]);
        if (H[2] !== 0) return nf(a, b, c, d, e);
        if (typeof a !== 'number') a = toNumber(a);
        if (typeof b !== 'number') b = toNumber(b);
        if (typeof c !== 'number') c = toNumber(c);
        if (typeof d !== 'number') d = toNumber(d);
        if (typeof e !== 'number') e = toNumber(e);
        var i = H[0]; if (i > QCAP - 6) { nativeFlush(); i = 0; } Q[i] = code; Q[i + 1] = a; Q[i + 2] = b; Q[i + 3] = c; Q[i + 4] = d; Q[i + 5] = e;
        H[0] = i + 6; }); }

      op4('drawElements', 1, false);
      op3('drawArrays', 2);
      op5('drawElementsInstanced', 3);
      op4('drawArraysInstanced', 4, false);

      function uni(name, code, n, z) { var nf = native(name), rf = raw(name); if (nf) def(name, function (l, a, b, c, d) {
        if (this !== w) return apply(rf, this, [l, a, b, c, d]);
        if (H[2] !== 0) return nf(l, a, b, c, d);
        l = l === null || l === undefined ? 0 : (+l.__id || NaN); if (l !== l) return;
        if (typeof a !== 'number') a = z && a === undefined ? 0 : toNumber(a);
        if (n > 1 && typeof b !== 'number') b = z && b === undefined ? 0 : toNumber(b);
        if (n > 2 && typeof c !== 'number') c = z && c === undefined ? 0 : toNumber(c);
        if (n > 3 && typeof d !== 'number') d = z && d === undefined ? 0 : toNumber(d);
        var i = H[0]; if (i > QCAP - 6) { nativeFlush(); i = 0; }
        Q[i] = code; Q[i + 1] = l; Q[i + 2] = a;
        if (n > 1) Q[i + 3] = b; if (n > 2) Q[i + 4] = c; if (n > 3) Q[i + 5] = d; H[0] = i + 2 + n; }); }
      uni('uniform1f', 5, 1, true); uni('uniform2f', 6, 2, true); uni('uniform3f', 7, 3, true); uni('uniform4f', 8, 4, true);
      uni('uniform1i', 9, 1, false); uni('uniform2i', 10, 2, false); uni('uniform3i', 11, 3, false); uni('uniform4i', 12, 4, false);

      // Only whole Float32Array / Int32Array / Uint32Array views with a non-empty, width-aligned element count
      // and (on WebGL 2) no (srcOffset, srcLength) range are queued: the location handle is resolved first
      // without running user code, the element count comes from the intrinsic getter, and copying runs no user
      // code between measuring and setPayload / setIntPayload / setUintPayload. Foreign, synthetic,
      // accessor-bearing, empty, unaligned, detached, oversized, ranged (WebGL 2), or mismatched typed-array
      // calls fall through to native with exact arguments.
      function uniformLocId(l) {
        if (l === null || l === undefined) return 0;
        if (typeof l !== 'object' && typeof l !== 'function') return -1;
        if (locLookup) return locLookup(l) || -1;
        var d = getDesc(l, '__id');
        return (d && hasOwn(d, 'value') && typeof d.value === 'number' && d.value > 0 && d.value < 1 / 0) ? d.value : -1;
      }
      function bufferObjId(b) {
        if (b === null || b === undefined) return 0;
        if (typeof b !== 'object' && typeof b !== 'function') return -1;
        if (bufLookup) return bufLookup(b) || -1;
        var d = getDesc(b, '__id');
        return (d && hasOwn(d, 'value') && typeof d.value === 'number' && d.value > 0 && d.value < 1 / 0) ? d.value : -1;
      }
      function vecLength(v, tag, width) {
        if (typeOf(v) !== tag) return -1;
        var n = lengthOf(v);
        return (n > 0 && n <= PCAP && n % width === 0) ? n : -1;
      }
      function fv(name, width) { var nf = native(name), rf = raw(name); if (nf) def(name, function (l, v, so, sl) {
        if (this !== w) return apply(rf, this, arguments);
        if (H[2] !== 0) return apply(rf, gl, arguments);
        var loc = uniformLocId(l);
        if (loc < 0) return apply(rf, gl, arguments);
        var extra = arguments.length > 2 && version >= 2 && (so !== undefined || sl !== undefined);
        var n = !extra ? vecLength(v, 'Float32Array', width) : -1;
        if (n < 0) return apply(rf, gl, arguments);
        var i = H[0], p = H[1];
        if (i > QCAP - 5 || p + n > PCAP) { nativeFlush(); i = 0; p = 0; }
        setPayload(v, p);
        Q[i] = 13; Q[i + 1] = loc; Q[i + 2] = width; Q[i + 3] = p; Q[i + 4] = n; H[0] = i + 5; H[1] = p + n; }); }
      fv('uniform1fv', 1); fv('uniform2fv', 2); fv('uniform3fv', 3); fv('uniform4fv', 4);
      function iv(name, width) { var nf = native(name), rf = raw(name); if (nf) def(name, function (l, v, so, sl) {
        if (this !== w) return apply(rf, this, arguments);
        if (H[2] !== 0) return apply(rf, gl, arguments);
        var loc = uniformLocId(l);
        if (loc < 0) return apply(rf, gl, arguments);
        var extra = arguments.length > 2 && version >= 2 && (so !== undefined || sl !== undefined);
        var n = !extra ? vecLength(v, 'Int32Array', width) : -1;
        if (n < 0) return apply(rf, gl, arguments);
        var i = H[0], p = H[1];
        if (i > QCAP - 5 || p + n > PCAP) { nativeFlush(); i = 0; p = 0; }
        setIntPayload(v, p);
        Q[i] = 37; Q[i + 1] = loc; Q[i + 2] = width; Q[i + 3] = p; Q[i + 4] = n; H[0] = i + 5; H[1] = p + n; }); }
      iv('uniform1iv', 1); iv('uniform2iv', 2); iv('uniform3iv', 3); iv('uniform4iv', 4);
      function uiv(name, width) { var nf = native(name), rf = raw(name); if (nf) def(name, function (l, v, so, sl) {
        if (this !== w) return apply(rf, this, arguments);
        if (H[2] !== 0 || version < 2) return apply(rf, gl, arguments);
        var loc = uniformLocId(l);
        if (loc < 0) return apply(rf, gl, arguments);
        var extra = arguments.length > 2 && (so !== undefined || sl !== undefined);
        var n = !extra ? vecLength(v, 'Uint32Array', width) : -1;
        if (n < 0) return apply(rf, gl, arguments);
        var i = H[0], p = H[1];
        if (i > QCAP - 5 || p + n > PCAP) { nativeFlush(); i = 0; p = 0; }
        setUintPayload(v, p);
        Q[i] = 38; Q[i + 1] = loc; Q[i + 2] = width; Q[i + 3] = p; Q[i + 4] = n; H[0] = i + 5; H[1] = p + n; }); }
      uiv('uniform1uiv', 1); uiv('uniform2uiv', 2); uiv('uniform3uiv', 3); uiv('uniform4uiv', 4);
      function mat(name, width) { var nf = native(name), rf = raw(name); if (nf) def(name, function (l, t, v, so, sl) {
        if (this !== w) return apply(rf, this, arguments);
        if (H[2] !== 0) return apply(rf, gl, arguments);
        var loc = uniformLocId(l);
        if (loc < 0) return apply(rf, gl, arguments);
        var extra = arguments.length > 3 && version >= 2 && (so !== undefined || sl !== undefined);
        var n = !extra ? vecLength(v, 'Float32Array', width) : -1;
        if (n < 0) return apply(rf, gl, arguments);
        t = t ? 1 : 0;
        var i = H[0], p = H[1];
        if (i > QCAP - 6 || p + n > PCAP) { nativeFlush(); i = 0; p = 0; }
        setPayload(v, p);
        Q[i] = 14; Q[i + 1] = loc; Q[i + 2] = width; Q[i + 3] = t; Q[i + 4] = p; Q[i + 5] = n; H[0] = i + 6; H[1] = p + n; }); }
      mat('uniformMatrix2fv', 4); mat('uniformMatrix3fv', 9); mat('uniformMatrix4fv', 16);

      function obj1(name, code) { var nf = native(name), rf = raw(name); if (nf) def(name, function (o) {
        if (this !== w) return apply(rf, this, [o]);
        if (H[2] !== 0) return nf(o);
        o = o === null || o === undefined ? 0 : (+o.__id || NaN); if (o !== o) return;
        var i = H[0]; if (i > QCAP - 2) { nativeFlush(); i = 0; } Q[i] = code; Q[i + 1] = o; H[0] = i + 2; }); }
      function obj2(name, code) { var nf = native(name), rf = raw(name); if (nf) def(name, function (t, o) {
        if (this !== w) return apply(rf, this, [t, o]);
        if (H[2] !== 0) return nf(t, o);
        if (typeof t !== 'number') t = toNumber(t);
        o = o === null || o === undefined ? 0 : (+o.__id || NaN); if (o !== o) return;
        var i = H[0]; if (i > QCAP - 3) { nativeFlush(); i = 0; } Q[i] = code; Q[i + 1] = t; Q[i + 2] = o; H[0] = i + 3; }); }
      obj1('useProgram', 15);
      var bindVAONative = native('bindVertexArray'), bindVAORaw = raw('bindVertexArray');
      if (bindVAONative) def('bindVertexArray', function (o) {
        if (this !== w) return apply(bindVAORaw, this, [o]);
        if (H[2] !== 0) return bindVAONative(o);
        var rawObj = o;
        o = o === null || o === undefined ? 0 : (+o.__id || NaN); if (o !== o) return;
        var i = H[0]; if (i > QCAP - 2) { nativeFlush(); i = 0; }
        if (o && retainFB) retainFB(rawObj);
        Q[i] = 16; Q[i + 1] = o; H[0] = i + 2; });
      obj2('bindTexture', 17);
      op1('activeTexture', 18);
      var bindBufNative = native('bindBuffer'), bindBufRaw = raw('bindBuffer');
      if (bindBufNative) def('bindBuffer', function (t, o) {
        if (this !== w) return apply(bindBufRaw, this, [t, o]);
        if (H[2] !== 0) return bindBufNative(t, o);
        if (typeof t !== 'number') t = toNumber(t);
        var rawObj = o;
        o = o === null || o === undefined ? 0 : (+o.__id || NaN); if (o !== o) return;
        var i = H[0]; if (i > QCAP - 3) { nativeFlush(); i = 0; }
        if (o && (t === 0x8892 || t === 0x8C8E) && retainFB) retainFB(rawObj);
        Q[i] = 19; Q[i + 1] = t; Q[i + 2] = o; H[0] = i + 3; });
      var bindBufBaseNative = native('bindBufferBase'), bindBufBaseRaw = raw('bindBufferBase');
      if (bindBufBaseNative) def('bindBufferBase', function (t, idx, b) {
        if (this !== w) return apply(bindBufBaseRaw, this, arguments);
        if (H[2] !== 0 || version < 2 || arguments.length < 3) return apply(bindBufBaseRaw, gl, arguments);
        if ((t !== 0x8A11 && t !== 0x8C8E) || typeof idx !== 'number' || (idx >>> 0) !== idx) return apply(bindBufBaseRaw, gl, arguments);
        var bid = bufferObjId(b);
        if (bid < 0) return apply(bindBufBaseRaw, gl, arguments);
        var i = H[0]; if (i > QCAP - 4) { nativeFlush(); i = 0; }
        if (bid && retainFB) retainFB(b);
        Q[i] = 35; Q[i + 1] = t; Q[i + 2] = idx; Q[i + 3] = bid; H[0] = i + 4; });
      var bindBufRangeNative = native('bindBufferRange'), bindBufRangeRaw = raw('bindBufferRange');
      if (bindBufRangeNative) def('bindBufferRange', function (t, idx, b, off, sz) {
        if (this !== w) return apply(bindBufRangeRaw, this, arguments);
        if (H[2] !== 0 || version < 2 || arguments.length < 5) return apply(bindBufRangeRaw, gl, arguments);
        if ((t !== 0x8A11 && t !== 0x8C8E) || typeof idx !== 'number' || (idx >>> 0) !== idx) return apply(bindBufRangeRaw, gl, arguments);
        var bid = bufferObjId(b);
        if (bid < 0) return apply(bindBufRangeRaw, gl, arguments);
        if (typeof off !== 'number' || (off | 0) !== off || (bid !== 0 && off < 0)) return apply(bindBufRangeRaw, gl, arguments);
        if (typeof sz !== 'number' || (sz | 0) !== sz || (bid !== 0 && sz <= 0)) return apply(bindBufRangeRaw, gl, arguments);
        var i = H[0]; if (i > QCAP - 6) { nativeFlush(); i = 0; }
        if (bid && retainFB) retainFB(b);
        Q[i] = 36; Q[i + 1] = t; Q[i + 2] = idx; Q[i + 3] = bid; Q[i + 4] = off; Q[i + 5] = sz; H[0] = i + 6; });
      var bindFBNative = native('bindFramebuffer'), bindFBRaw = raw('bindFramebuffer');
      if (bindFBNative) def('bindFramebuffer', function (t, o) {
        if (this !== w) return apply(bindFBRaw, this, [t, o]);
        if (H[2] !== 0) return bindFBNative(t, o);
        if (typeof t !== 'number') t = toNumber(t);
        var rawObj = o;
        o = o === null || o === undefined ? 0 : (+o.__id || NaN); if (o !== o) return;
        var i = H[0]; if (i > QCAP - 3) { nativeFlush(); i = 0; }
        if (o && retainFB) retainFB(rawObj);
        Q[i] = 20; Q[i + 1] = t; Q[i + 2] = o; H[0] = i + 3; });
      op1('enable', 21);
      op1('disable', 22);
      op2('blendFunc', 23, false);
      op4('blendFuncSeparate', 24, false);
      var depthMaskNative = native('depthMask'), depthMaskRaw = raw('depthMask');
      if (depthMaskNative) def('depthMask', function (m) {
        if (this !== w) return apply(depthMaskRaw, this, [m]);
        if (H[2] !== 0) return depthMaskNative(m);
        var i = H[0]; if (i > QCAP - 2) { nativeFlush(); i = 0; }
        Q[i] = 25; Q[i + 1] = m ? 1 : 0; H[0] = i + 2; });
      op1('depthFunc', 26);
      op1('cullFace', 27);
      op1('frontFace', 28);
      op4('viewport', 29, false);
      op4('scissor', 30, false);
      op1('clear', 31);
      op4('clearColor', 32, true);
      op2('polygonOffset', 33, true);
      var colorMaskNative = native('colorMask'), colorMaskRaw = raw('colorMask');
      if (colorMaskNative) def('colorMask', function (r, g, b, a) {
        if (this !== w) return apply(colorMaskRaw, this, [r, g, b, a]);
        if (H[2] !== 0) return colorMaskNative(r, g, b, a);
        var i = H[0]; if (i > QCAP - 5) { nativeFlush(); i = 0; }
        Q[i] = 34; Q[i + 1] = r ? 1 : 0; Q[i + 2] = g ? 1 : 0; Q[i + 3] = b ? 1 : 0; Q[i + 4] = a ? 1 : 0; H[0] = i + 5; });
      // A property lookup that falls through to the native context runs its uncacheable C API
      // getOwnPropertySlot on every access, so the remaining methods and the numeric constants become own
      // properties of the wrapper, read-only and non-configurable like the native ones. Only data properties
      // are copied, found by descriptor so no JS getter runs; accessors and the internal __ entry points stay
      // inherited. Enumerability comes from for-in over the context (C API descriptors report static
      // functions as non-enumerable although for-in lists them), so for-in visits the same names (hoisted ones
      // first, before inherited accessors); Object.keys now lists the enumerable ones.
      var constName = /^[A-Z][A-Z0-9_]*$/;
      var listed = Object.create(null);
      for (var key in gl) listed[key] = true;
      function dataDesc(name) {
        for (var o = gl; o !== null && o !== Object.prototype; o = getProto(o)) {
          var d;
          try { d = getDesc(o, name); } catch (e) { return null; }
          if (d) return hasOwn(d, 'value') ? d : null;
        }
        return null;
      }
      function hoist(names) {
        for (var k = 0; k < names.length; k++) {
          var name = names[k];
          if (typeof name !== 'string' || name.indexOf('__') === 0 || hasOwn(w, name)) continue;
          var d = dataDesc(name);
          if (!d) continue;
          var v = d.value;
          if (typeof v === 'function' || (typeof v === 'number' && constName.test(name)))
            Object.defineProperty(w, name, { value: v, writable: false, configurable: false, enumerable: listed[name] === true });
        }
      }
      hoist(Object.getOwnPropertyNames(gl));
      if (methodNames) hoist(methodNames);
      return w;
    })
    """
}
