import XCTest
import JavaScriptCore
@testable import CouchKit3D
import CouchGLShim

/// The GL command batch must be invisible: the same call script, run directly against a recording fake
/// context and through `CouchGLBatch` + the native queue, has to produce the identical call log (same
/// order, same values, vector data captured at call time), including when argument conversion re-enters.
final class CouchGLBatchTests: XCTestCase {
    private final class Harness {
        var queue = CouchGLQueue()
        var replay: JSValue?
        deinit { couch_gl_queue_destroy(&queue) }
    }

    private static let fv = [1: "uniform1fv", 2: "uniform2fv", 3: "uniform3fv", 4: "uniform4fv"]
    private static let iv = [1: "uniform1iv", 2: "uniform2iv", 3: "uniform3iv", 4: "uniform4iv"]
    private static let uiv = [1: "uniform1uiv", 2: "uniform2uiv", 3: "uniform3uiv", 4: "uniform4uiv"]
    private static let mat = [4: "uniformMatrix2fv", 9: "uniformMatrix3fv", 16: "uniformMatrix4fv"]
    private static let names: [Int: String] = [
        Int(COUCH_GL_OP_DRAW_ELEMENTS.rawValue): "drawElements", Int(COUCH_GL_OP_DRAW_ARRAYS.rawValue): "drawArrays",
        Int(COUCH_GL_OP_DRAW_ELEMENTS_INSTANCED.rawValue): "drawElementsInstanced",
        Int(COUCH_GL_OP_DRAW_ARRAYS_INSTANCED.rawValue): "drawArraysInstanced",
        Int(COUCH_GL_OP_UNIFORM1F.rawValue): "uniform1f", Int(COUCH_GL_OP_UNIFORM2F.rawValue): "uniform2f",
        Int(COUCH_GL_OP_UNIFORM3F.rawValue): "uniform3f", Int(COUCH_GL_OP_UNIFORM4F.rawValue): "uniform4f",
        Int(COUCH_GL_OP_UNIFORM1I.rawValue): "uniform1i", Int(COUCH_GL_OP_UNIFORM2I.rawValue): "uniform2i",
        Int(COUCH_GL_OP_UNIFORM3I.rawValue): "uniform3i", Int(COUCH_GL_OP_UNIFORM4I.rawValue): "uniform4i",
        Int(COUCH_GL_OP_USE_PROGRAM.rawValue): "useProgram", Int(COUCH_GL_OP_BIND_VERTEX_ARRAY.rawValue): "bindVertexArray",
        Int(COUCH_GL_OP_BIND_TEXTURE.rawValue): "bindTexture", Int(COUCH_GL_OP_ACTIVE_TEXTURE.rawValue): "activeTexture",
        Int(COUCH_GL_OP_BIND_BUFFER.rawValue): "bindBuffer", Int(COUCH_GL_OP_BIND_FRAMEBUFFER.rawValue): "bindFramebuffer",
        Int(COUCH_GL_OP_BIND_BUFFER_BASE.rawValue): "bindBufferBase", Int(COUCH_GL_OP_BIND_BUFFER_RANGE.rawValue): "bindBufferRange",
        Int(COUCH_GL_OP_ENABLE.rawValue): "enable", Int(COUCH_GL_OP_DISABLE.rawValue): "disable",
        Int(COUCH_GL_OP_BLEND_FUNC.rawValue): "blendFunc", Int(COUCH_GL_OP_BLEND_FUNC_SEPARATE.rawValue): "blendFuncSeparate",
        Int(COUCH_GL_OP_DEPTH_MASK.rawValue): "depthMask", Int(COUCH_GL_OP_DEPTH_FUNC.rawValue): "depthFunc",
        Int(COUCH_GL_OP_CULL_FACE.rawValue): "cullFace", Int(COUCH_GL_OP_FRONT_FACE.rawValue): "frontFace",
        Int(COUCH_GL_OP_VIEWPORT.rawValue): "viewport", Int(COUCH_GL_OP_SCISSOR.rawValue): "scissor",
        Int(COUCH_GL_OP_CLEAR.rawValue): "clear", Int(COUCH_GL_OP_CLEAR_COLOR.rawValue): "clearColor",
        Int(COUCH_GL_OP_POLYGON_OFFSET.rawValue): "polygonOffset", Int(COUCH_GL_OP_COLOR_MASK.rawValue): "colorMask",
    ]

    /// Fake native context. Methods are read-only (like the native static functions) and follow the native
    /// contract: `hooks.enter()` (drain the queue, bump the depth), convert arguments (which may run user
    /// code), log, `hooks.exit()`. Conversion mirrors the bindings: float slots stay raw (NaN included),
    /// int / handle slots map NaN to 0, booleans to 0 / 1, handles to `__id`, vectors to their elements
    /// after the optional (srcOffset, length) range. `replayed` applies the same normalization to records
    /// coming out of the queue.
    private static let fakeGL = """
    (function (names) {
      var log = [], hooks = { enter: function () {}, exit: function () {} };
      var floats = { uniform1f: [1], uniform2f: [1, 2], uniform3f: [1, 2, 3], uniform4f: [1, 2, 3, 4],
        clearColor: [0, 1, 2, 3], polygonOffset: [0, 1] };
      var bools = { depthMask: [0], colorMask: [0, 1, 2, 3] };
      var handles = { uniform1f: [0], uniform2f: [0], uniform3f: [0], uniform4f: [0], uniform1i: [0], uniform2i: [0],
        uniform3i: [0], uniform4i: [0], useProgram: [0], bindVertexArray: [0], bindTexture: [1], bindBuffer: [1],
        bindFramebuffer: [1], bindBufferBase: [2], bindBufferRange: [2],
        uniform1fv: [0], uniform2fv: [0], uniform3fv: [0], uniform4fv: [0],
        uniform1iv: [0], uniform2iv: [0], uniform3iv: [0], uniform4iv: [0],
        uniform1uiv: [0], uniform2uiv: [0], uniform3uiv: [0], uniform4uiv: [0],
        uniformMatrix2fv: [0], uniformMatrix3fv: [0], uniformMatrix4fv: [0] };
      var REJECT = {};
      var vecAt = { uniform1fv: 1, uniform2fv: 1, uniform3fv: 1, uniform4fv: 1,
        uniform1iv: 1, uniform2iv: 1, uniform3iv: 1, uniform4iv: 1,
        uniform1uiv: 1, uniform2uiv: 1, uniform3uiv: 1, uniform4uiv: 1,
        uniformMatrix2fv: 2, uniformMatrix3fv: 2, uniformMatrix4fv: 2 };
      var arity = { drawElements: 4, drawArrays: 3, drawElementsInstanced: 5, drawArraysInstanced: 4,
        uniform1f: 2, uniform2f: 3, uniform3f: 4, uniform4f: 5, uniform1i: 2, uniform2i: 3, uniform3i: 4, uniform4i: 5,
        useProgram: 1, bindVertexArray: 1, bindTexture: 2, activeTexture: 1, bindBuffer: 2,
        bindFramebuffer: 2, bindBufferBase: 3, bindBufferRange: 5,
        enable: 1, disable: 1, blendFunc: 2, blendFuncSeparate: 4, depthMask: 1, depthFunc: 1,
        cullFace: 1, frontFace: 1, viewport: 4, scissor: 4, clear: 1, clearColor: 4, polygonOffset: 2, colorMask: 4 };
      function isFloat(name, k) { return (floats[name] || []).indexOf(k) >= 0; }
      function isBool(name, k) { return (bools[name] || []).indexOf(k) >= 0; }
      function isHandle(name, k) { return (handles[name] || []).indexOf(k) >= 0; }
      function conv(name, k, v) {
        if (isHandle(name, k)) {
          if (v === null || v === undefined) return 0;
          var h = (typeof v === 'object' && '__id' in v) ? +v.__id : NaN;
          if (!h) throw REJECT;
          return h;
        }
        if (isBool(name, k)) return v ? 1 : 0;
        if (isFloat(name, k)) return v === undefined ? 0 : Number(v);
        var n = Number(v);
        return n === n ? n : 0;
      }
      function values(name, v, so, sl) {
        // The binding borrows the matching typed array's bytes and reads anything else through its `length`.
        var taProto = Object.getPrototypeOf(Float32Array.prototype);
        var tag = Object.getOwnPropertyDescriptor(taProto, Symbol.toStringTag).get.call(v);
        var isInt = /iv$/.test(name) && !/uiv$/.test(name);
        var isUint = /uiv$/.test(name);
        var want = isUint ? 'Uint32Array' : (isInt ? 'Int32Array' : 'Float32Array');
        var proto = isUint ? Uint32Array.prototype : (isInt ? Int32Array.prototype : Float32Array.prototype);
        var len = tag === want ? Object.getOwnPropertyDescriptor(taProto, 'length').get.call(v) : 0;
        var a = tag === want ? (len > 0 ? Array.from(proto.values.call(v)) : []) : Array.prototype.slice.call(v);
        so = so | 0; sl = sl | 0;
        return a.slice(so, sl ? so + sl : undefined).map(function (x) {
          if (isUint) return (+x) >>> 0;
          if (isInt) return (+x) | 0;
          return Math.fround(+x);
        });
      }
      var gl = {};
      names.forEach(function (name) {
        Object.defineProperty(gl, name, { enumerable: true, writable: false, value: function () {
          hooks.enter();
          try {
            var own = this === gl || (this !== null && typeof this === 'object' && Object.getPrototypeOf(this) === gl);
            var rec = [own ? name : name + '@foreign'];
            if (name in vecAt) {
              var at = vecAt[name];
              rec.push(conv(name, 0, arguments[0]));
              if (at === 2) rec.push(arguments[1] ? 1 : 0);
              rec.push(values(name, arguments[at], arguments[at + 1], arguments[at + 2]));
            } else {
              var n = arity[name] || arguments.length;
              for (var k = 0; k < n; k++) rec.push(conv(name, k, arguments[k]));
            }
            log.push(rec);
            return name === 'getError' ? 0 : undefined;
          } catch (e) {
            if (e !== REJECT) throw e;
          } finally { hooks.exit(); }
        } });
      });
      function replayed(rec) {
        var name = rec[0];
        if (name in vecAt) rec[1] = rec[1] === rec[1] ? rec[1] : 0;
        else for (var k = 1; k < rec.length; k++) if (!isFloat(name, k - 1) && rec[k] !== rec[k]) rec[k] = 0;
        log.push(rec);
      }
      return { gl: gl, log: log, hooks: hooks, replayed: replayed };
    })
    """

    /// Gives the fake the native queue entry points, backed by the real C queue.
    private static let attachNative = """
    (function (fake, create, drain) {
      var H = null;
      Object.defineProperty(fake.gl, '__registerBatch', { value: function () {
        if (H) return null; var a = create(); H = a[2]; return a; } });
      Object.defineProperty(fake.gl, '__flushBatch', { value: function () { fake.hooks.enter(); fake.hooks.exit(); } });
      fake.hooks.enter = function () { if (H) { drain(); H[2]++; } };
      fake.hooks.exit = function () { if (H) H[2]--; };
    })
    """

    /// Every batched op, passthrough calls in between (ordering), scratch-array reuse after the call,
    /// plain-array vectors, range arguments, NaN and missing floats, null handles, queue and payload
    /// overflow, and argument conversion that re-enters the context.
    private static let callScript = """
    (function (gl) {
      var raw = Object.getPrototypeOf(gl).bufferData ? Object.getPrototypeOf(gl) : gl;
      var prog = { __id: 3 }, vao = { __id: 8 }, tex = { __id: 1 }, buf = { __id: 12 }, fb = { __id: 2 };
      var loc = { __id: 1 }, loc2 = { __id: 6 }, m = new Float32Array(16), v4 = new Float32Array(4);
      var i4 = new Int32Array([-2147483648, -1, 42, 2147483647]);
      var u4 = new Uint32Array([0xDEADBEEF, 0xFFFFFFFF, 0x7F800001, 0x80000000]);
      gl.viewport(0, 0, 1920, 1080); gl.scissor(960, 0, 960, 540);
      gl.clearColor(0.1, 0.2, 0.3, 1); gl.clear(16640);
      gl.enable(2929); gl.disable(3042); gl.depthFunc(515); gl.cullFace(1029); gl.frontFace(2305);
      gl.blendFunc(770, 771); gl.blendFuncSeparate(770, 771, 1, 771);
      gl.depthMask(false); gl.depthMask(true); gl.colorMask(true, false, 1, 0); gl.polygonOffset(-1, -2);
      gl.useProgram(prog); gl.bindVertexArray(vao); gl.bindVertexArray(null);
      gl.activeTexture(33985); gl.bindTexture(3553, tex); gl.bindTexture(3553, null);
      gl.bindBuffer(34962, buf); gl.bindFramebuffer(36160, fb); gl.bindFramebuffer(36160, null);
      gl.bindBufferBase(0x8A11, 0, buf); gl.bindBufferBase(0x8C8E, 1, buf); gl.bindBufferBase(0x8A11, 0, null);
      gl.bindBufferBase(0x8892, 0, buf); gl.bindBufferBase(0x8A11, -1, buf); gl.bindBufferBase(0x8A11, 0, {});
      gl.bindBufferRange(0x8A11, 2, buf, 256, 512); gl.bindBufferRange(0x8C8E, 0, buf, 0, 64); gl.bindBufferRange(0x8A11, 2, null, 0, 0);
      gl.bindBufferRange(0x8A11, 2, null, -16, -16); gl.bindBufferRange(0x8A11, 2, buf, 0, 0);
      gl.bindBufferRange(0x8A11, 2, buf, -1, 16); gl.bindBufferRange(0x8A11, 2, buf, 0, -4);
      gl.bindBufferRange(0x8A11, 2, buf, 0x80000000, 16); gl.bindBufferRange(0x8A11, 2, buf, 0, 1.5);
      gl.bindBufferRange(0x8A11, 2, {}, 0, 16);
      gl.uniform1f(loc, 0.5); gl.uniform2f(loc, 1.5, -2); gl.uniform3f(loc2, 1, 2, 3); gl.uniform4f(loc2, 1, 2, 3, 4);
      gl.uniform4f(loc2, 1, 2, 3); gl.uniform1f(null, 9); gl.uniform1f(loc, NaN); gl.uniform1i(loc);
      gl.uniform1i(loc, 7); gl.uniform2i(loc, 1, 2); gl.uniform3i(loc, 1, 2, 3); gl.uniform4i(loc, 1, 2, 3, 4);
      for (var i = 0; i < 16; i++) m[i] = i * 0.25;
      gl.uniformMatrix4fv(loc, false, m);
      m[0] = 99;
      gl.uniformMatrix4fv(loc2, true, m);
      gl.uniformMatrix3fv(loc, false, [1, 2, 3, 4, 5, 6, 7, 8, 9]);
      gl.uniformMatrix2fv(loc, false, new Float32Array([1, 2, 3, 4]));
      gl.uniformMatrix2fv(loc, 0, new Float64Array([1.5, 2, 3, 4]));
      v4.set([0.1, 0.2, 0.3, 0.4]); gl.uniform4fv(loc, v4); v4[0] = 5;
      gl.uniform1fv(loc, [1, 2, 3]); gl.uniform2fv(loc, new Float32Array([1, 2, 3, 4])); gl.uniform3fv(loc, [1, 2, 3]);
      gl.uniform4iv(loc, i4); i4[0] = 99;
      gl.uniform1iv(loc, new Int32Array([-7, 8])); gl.uniform2iv(loc, [1, -2, 3, -4]); gl.uniform3iv(loc, new Int32Array([1, 2, 3]));
      gl.uniform4uiv(loc, u4); u4[0] = 123;
      gl.uniform1uiv(loc, new Uint32Array([0x01020304, 0xCAFEBABE])); gl.uniform2uiv(loc, [10, 20]); gl.uniform3uiv(loc, new Uint32Array([1, 2, 3]));
      gl.drawElements(4, 36, 5123, 0);
      gl.getError();
      gl.drawArrays(4, 0, 3); gl.drawElementsInstanced(4, 6, 5123, 12, 3); gl.drawArraysInstanced(4, 0, 3, 2);
      gl.bufferData(34962, 64, 35044);

      // Range arguments, including a srcLength with an undefined srcOffset, and empty / unaligned vectors.
      var v8 = new Float32Array([1, 2, 3, 4, 5, 6, 7, 8]);
      var i8 = new Int32Array([-1, -2, -3, -4, 5, 6, 7, 8]);
      var u8 = new Uint32Array([1, 2, 3, 4, 5, 6, 7, 8]);
      gl.uniform4fv(loc, v8, 4, 4); gl.uniform4fv(loc, v8, undefined, 4); gl.uniformMatrix2fv(loc, false, v8, 4);
      gl.uniform4iv(loc, i8, 4, 4); gl.uniform4iv(loc, i8, undefined, 4);
      gl.uniform4uiv(loc, u8, 4, 4); gl.uniform4uiv(loc, u8, undefined, 4);
      gl.uniform1fv(loc, new Float32Array(0)); gl.uniform2fv(loc, new Float32Array(3));
      gl.uniform3fv(loc, new Float32Array(5)); gl.uniform4fv(loc, new Float32Array(3));
      gl.uniform4fv(loc, new Float32Array(5)); gl.uniformMatrix2fv(loc, false, new Float32Array(3));
      gl.uniformMatrix3fv(loc, false, new Float32Array(10)); gl.uniformMatrix4fv(loc, false, new Float32Array(15));
      gl.uniformMatrix4fv(loc, false, new Float32Array(0));
      gl.uniform1iv(loc, new Int32Array(0)); gl.uniform2iv(loc, new Int32Array(3)); gl.uniform4iv(loc, new Int32Array(5));
      gl.uniform1uiv(loc, new Uint32Array(0)); gl.uniform2uiv(loc, new Uint32Array(3)); gl.uniform4uiv(loc, new Uint32Array(5));
      gl.uniform4fv(loc, v8, 8, 0); gl.uniform4fv(loc, v8, -1); gl.uniform4fv(loc, v8, 0, -1);
      gl.uniform4fv({ get __id() { gl.cullFace(1028); return 1; } }, new Float32Array(3));
      gl.uniform4iv({ get __id() { gl.cullFace(1029); return 1; } }, i4);
      gl.uniform4uiv({ get __id() { gl.cullFace(1028); return 1; } }, u4);
      // A lying own `length` must not change how many values are sent.
      var odd = new Float32Array([9, 8, 7, 6]); Object.defineProperty(odd, 'length', { value: 4.5 });
      gl.uniform4fv(loc, odd);
      var oddI = new Int32Array([-9, 8, -7, 6]); Object.defineProperty(oddI, 'length', { value: 2 });
      gl.uniform4iv(loc, oddI);
      var oddU = new Uint32Array([9, 8, 7, 6]); Object.defineProperty(oddU, 'length', { value: 2 });
      gl.uniform4uiv(loc, oddU);
      var odd64 = new Float64Array([1, 2, 3, 4]); Object.defineProperty(odd64, 'length', { value: 2 });
      gl.uniform2fv(loc, odd64);
      Object.setPrototypeOf(odd64, Float32Array.prototype);
      gl.uniform2fv(loc, odd64);
      // A patched TypedArray set must not run while a vector record is half written.
      var origSet = Float32Array.prototype.set, origISet = Int32Array.prototype.set, origUSet = Uint32Array.prototype.set;
      Float32Array.prototype.set = function () { gl.getError(); return origSet.apply(this, arguments); };
      Int32Array.prototype.set = function () { gl.getError(); return origISet.apply(this, arguments); };
      Uint32Array.prototype.set = function () { gl.getError(); return origUSet.apply(this, arguments); };
      gl.uniform4fv(loc, v4); gl.uniformMatrix4fv(loc, false, m);
      gl.uniform4iv(loc, i4); gl.uniform4uiv(loc, u4);
      Float32Array.prototype.set = origSet; Int32Array.prototype.set = origISet; Uint32Array.prototype.set = origUSet;

      // Argument conversion that re-enters: queues, drains, and overflows the queue mid-call.
      gl.uniform1f(loc, { valueOf: function () { gl.enable(3042); return 2; } });
      gl.uniform2f(loc, { valueOf: function () { gl.getError(); gl.clear(1); return 1; } }, 3);
      gl.viewport(0, { valueOf: function () { for (var k = 0; k < 900; k++) gl.enable(k); return 5; } }, 6, 7);
      gl.bindBuffer(34962, { get __id() { gl.disable(2929); return 12; } });
      gl.bindBufferBase(0x8A11, { valueOf: function () { gl.enable(2929); return 1; } }, buf);
      gl.bindBufferRange(0x8A11, 0, buf, { valueOf: function () { gl.disable(3042); return 256; } }, 64);
      gl.uniform4fv({ get __id() { gl.cullFace(1028); return 1; } }, v4);
      // Native methods converting arguments run hot ops in place, not after themselves.
      gl.bufferData(34962, { valueOf: function () { gl.disable(2929); return 64; } }, 35044);
      gl.bufferData(34962, { valueOf: function () { gl.uniform1f(loc, 4); return 64; } }, 35044);
      gl.bufferData(34962, { valueOf: function () { gl.bindTexture(3553, tex); return 64; } }, 35044);
      gl.bufferData(34962, { valueOf: function () { gl.uniformMatrix4fv(loc, false, m); return 64; } }, 35044);
      gl.bufferData(34962, { valueOf: function () { gl.bindBufferBase(0x8A11, 0, buf); gl.uniform4iv(loc, i4); gl.uniform4uiv(loc, u4); return 64; } }, 35044);
      // The raw prototype method still runs after everything queued before it.
      gl.enable(7); raw.bufferData.call(raw, 1, 2, 3); gl.enable(8);

      // Non-handles are rejected (the call is dropped) before later arguments convert; null still unbinds.
      gl.bindBuffer(34962, {}); gl.useProgram(5); gl.bindTexture(3553, 'tex'); gl.bindFramebuffer(36160, undefined);
      gl.uniform1f({}, { valueOf: function () { gl.enable(41); return 1; } }); gl.uniform4fv({}, v4);
      gl.uniform4iv({}, i4); gl.uniform4uiv({}, u4); gl.uniform4iv(null, i4); gl.uniform4uiv(null, u4);
      gl.uniformMatrix4fv([], false, m); gl.uniform2i(null, 1, 2);
      // BigInt numbers convert like the binding's ToNumber; a zero-id placeholder is rejected, not a null.
      gl.drawElements(4, 6n, 5123, { valueOf: function () { return 12n; } }); gl.bindTexture(3553, { __id: 0 });
      // A conversion that throws drops the call on both paths.
      try { gl.viewport({ valueOf: function () { throw 'x'; } }, 0, 1, 1); } catch (e) {}
      try { gl.uniform3f(loc, 1, { valueOf: function () { throw 'y'; } }, 3); } catch (e) {}
      try { gl.drawElements(4, { valueOf: function () { gl.enable(42); throw 'z'; } }, 5123, 0); } catch (e) {}
      // Explicit undefined is 0 for float arguments and NaN for integer ones; strings and objects convert.
      gl.clearColor(undefined, '0.5', null, true); gl.polygonOffset(undefined, '2'); gl.viewport(undefined, '1', 2, null);
      gl.uniform4f(loc, undefined, '1', null, false); gl.uniform4f(loc2, 1, undefined, 2, undefined); gl.uniform2i(loc, undefined, '3'); gl.blendFunc('770', undefined);
      gl.colorMask({}, '', 0, NaN); gl.depthMask('x'); gl.enable('3042'); gl.drawArrays(4, undefined, '3');
      gl.drawElementsInstanced(4, '6', 5123, undefined, 2); gl.bindTexture('3553', tex); gl.activeTexture(undefined);
      // A hot op called on another receiver goes to the native method with that receiver.
      gl.enable(43); gl.clear.call({}, 1); gl.uniform1f.call(raw === gl ? {} : {}, loc, 1);
      gl.bindBufferBase.call({}, 0x8A11, 0, buf); gl.bindBufferRange.call({}, 0x8A11, 0, buf, 0, 16);
      gl.uniform4iv.call({}, loc, i4); gl.uniform4uiv.call({}, loc, u4); gl.enable(44);

      gl.uniform4fv(loc, new Float32Array(8), 4, 4);
      for (var k = 0; k < 2600; k++) {
        m[1] = k; i4[1] = -k; u4[1] = k >>> 0;
        if ((k & 3) === 0) gl.bindBufferBase(0x8A11, k & 3, buf);
        else if ((k & 3) === 1) gl.bindBufferRange(0x8A11, k & 3, buf, (k & 7) * 256, 256);
        else if ((k & 3) === 2) gl.uniform4iv(loc, i4);
        else gl.uniform4uiv(loc, u4);
        gl.uniformMatrix4fv(loc, false, m); gl.drawElements(4, k, 5123, 0);
      }
      gl.getError();
      gl.enable(9);
    })
    """

    private func run(batched: Bool, queueCapacity: Int = 1000, payloadCapacity: Int = 600) throws -> String {
        let ctx = try XCTUnwrap(JSContext())
        var exceptions: [String] = []
        ctx.exceptionHandler = { _, e in exceptions.append(e?.toString() ?? "?") }
        let names = (["getError", "bufferData"] + Self.names.values + Self.fv.values + Self.iv.values + Self.uiv.values + Self.mat.values)
        let fake = try XCTUnwrap(ctx.evaluateScript(Self.fakeGL)?.call(withArguments: [names]))
        let fakeGL = try XCTUnwrap(fake.objectForKeyedSubscript("gl"))
        let log = try XCTUnwrap(fake.objectForKeyedSubscript("log"))
        let harness = Harness()
        harness.replay = fake.objectForKeyedSubscript("replayed")
        defer { harness.replay = nil }
        var gl = fakeGL
        if batched {
            let create: @convention(block) () -> JSValue? = { [weak ctx] in
                guard let ctx else { return nil }
                var out: [JSValueRef?] = [nil, nil, nil]
                guard couch_gl_queue_create(&harness.queue, ctx.jsGlobalContextRef, queueCapacity, payloadCapacity,
                                            &out, nil) else { return nil }
                let arr = JSObjectMakeArray(ctx.jsGlobalContextRef, 3, out, nil)
                return JSValue(jsValueRef: arr, in: ctx)
            }
            let drain: @convention(block) () -> Void = {
                let sink: CouchGLBatchSink = { rec, user in
                    guard let rec = rec?.pointee, let user else { return }
                    let h = Unmanaged<Harness>.fromOpaque(user).takeUnretainedValue()
                    let args = (0..<Int(rec.argc)).map { rec.args[$0] }
                    let entry: [Any]
                    switch Int(rec.op) {
                    case Int(COUCH_GL_OP_UNIFORM_FV.rawValue):
                        let values: [Any] = (0..<rec.valueCount).map { Double(rec.values[$0]) }
                        entry = [CouchGLBatchTests.fv[Int(args[1])]!, args[0], values]
                    case Int(COUCH_GL_OP_UNIFORM_IV.rawValue):
                        let values: [Any] = CouchGLBatchTests.loadInt32s(rec.intValues, count: rec.valueCount).map { Int($0) }
                        entry = [CouchGLBatchTests.iv[Int(args[1])]!, args[0], values]
                    case Int(COUCH_GL_OP_UNIFORM_UIV.rawValue):
                        let values: [Any] = CouchGLBatchTests.loadUInt32s(rec.uintValues, count: rec.valueCount).map { UInt($0) }
                        entry = [CouchGLBatchTests.uiv[Int(args[1])]!, args[0], values]
                    case Int(COUCH_GL_OP_UNIFORM_MATRIX.rawValue):
                        let values: [Any] = (0..<rec.valueCount).map { Double(rec.values[$0]) }
                        entry = [CouchGLBatchTests.mat[Int(args[1])]!, args[0], args[2], values]
                    default: entry = [CouchGLBatchTests.names[Int(rec.op)]!] + args
                    }
                    h.replay?.call(withArguments: [entry])
                }
                couch_gl_queue_drain(&harness.queue, sink, Unmanaged.passUnretained(harness).toOpaque())
            }
            ctx.evaluateScript(Self.attachNative)?.call(withArguments: [fake, create, drain])
            gl = try XCTUnwrap(CouchGLBatch.wrap(fakeGL, in: ctx), "wrapper must install when the native queue exists")
            XCTAssertFalse(gl.isEqual(to: fakeGL))
            let keys = ctx.evaluateScript("(function (o) { var k = []; for (var n in o) k.push(n); return k; })")?
                .call(withArguments: [gl]).toArray() as? [String] ?? []
            XCTAssertTrue(keys.contains("uniform4f"), "hot ops must stay enumerable")
            XCTAssertTrue(keys.contains("bufferData"), "inherited native methods must stay enumerable")
        }
        ctx.evaluateScript(Self.callScript)?.call(withArguments: [gl])
        if batched {
            XCTAssertTrue(couch_gl_queue_pending(&harness.queue), "the trailing enable stays queued until present")
            fakeGL.invokeMethod("__flushBatch", withArguments: [])
            XCTAssertFalse(couch_gl_queue_pending(&harness.queue))
            XCTAssertEqual(harness.queue.header[Int(COUCH_GL_QUEUE_DEPTH)], 0)
        }
        XCTAssertEqual(exceptions, [])
        return try XCTUnwrap(ctx.evaluateScript("JSON.stringify")?.call(withArguments: [log]).toString())
    }

    func testBatchedCallLogMatchesDirectCalls() throws {
        let direct = try run(batched: false)
        XCTAssertGreaterThan(direct.count, 10_000)
        XCTAssertEqual(try run(batched: true), direct)
        XCTAssertEqual(try run(batched: true, queueCapacity: 16_384, payloadCapacity: 32_768), direct)
    }

    func testEmptyAndUnalignedUniformVectorsBypassBatchQueue() throws {
        let ctx = try XCTUnwrap(JSContext())
        var exceptions: [String] = []
        ctx.exceptionHandler = { _, e in exceptions.append(e?.toString() ?? "?") }
        let names = (["getError", "bufferData"] + Self.names.values + Self.fv.values + Self.iv.values + Self.uiv.values + Self.mat.values)
        let fake = try XCTUnwrap(ctx.evaluateScript(Self.fakeGL)?.call(withArguments: [names]))
        let fakeGL = try XCTUnwrap(fake.objectForKeyedSubscript("gl"))
        let harness = Harness()
        harness.replay = fake.objectForKeyedSubscript("replayed")
        defer { harness.replay = nil }
        let create: @convention(block) () -> JSValue? = { [weak ctx] in
            guard let ctx else { return nil }
            var out: [JSValueRef?] = [nil, nil, nil]
            guard couch_gl_queue_create(&harness.queue, ctx.jsGlobalContextRef, 64, 64, &out, nil) else { return nil }
            let arr = JSObjectMakeArray(ctx.jsGlobalContextRef, 3, out, nil)
            return JSValue(jsValueRef: arr, in: ctx)
        }
        let drain: @convention(block) () -> Void = {
            couch_gl_queue_drain(&harness.queue, { _, _ in }, nil)
        }
        ctx.evaluateScript(Self.attachNative)?.call(withArguments: [fake, create, drain])
        let gl = try XCTUnwrap(CouchGLBatch.wrap(fakeGL, in: ctx))

        let check = try XCTUnwrap(ctx.evaluateScript("""
        (function (gl, pending) {
          var loc = { __id: 1 };
          var out = {};
          gl.uniform4fv(loc, new Float32Array(4)); out.validVecQueued = pending();
          gl.uniform4fv(loc, new Float32Array(0)); out.emptyVecBypassed = !pending();
          gl.uniform4fv(loc, new Float32Array(8)); out.validMultiVecQueued = pending();
          gl.uniform4fv(loc, new Float32Array(3)); out.shortVecBypassed = !pending();
          gl.uniform2fv(loc, new Float32Array(4)); out.validVec2Queued = pending();
          gl.uniform2fv(loc, new Float32Array(5)); out.unalignedVec2Bypassed = !pending();
          gl.uniform4iv(loc, new Int32Array(4)); out.validInt4Queued = pending();
          gl.uniform4iv(loc, new Int32Array(0)); out.emptyInt4Bypassed = !pending();
          gl.uniform3iv(loc, new Int32Array(6)); out.validInt3Queued = pending();
          gl.uniform3iv(loc, new Int32Array(5)); out.unalignedInt3Bypassed = !pending();
          gl.uniform2iv(loc, new Int32Array(2)); out.validInt2Queued = pending();
          gl.uniform2iv(loc, new Uint32Array(2)); out.wrongTypeIntBypassed = !pending();
          gl.uniform4uiv(loc, new Uint32Array(4)); out.validUint4Queued = pending();
          gl.uniform4uiv(loc, new Uint32Array(0)); out.emptyUint4Bypassed = !pending();
          gl.uniform3uiv(loc, new Uint32Array(6)); out.validUint3Queued = pending();
          gl.uniform3uiv(loc, new Uint32Array(5)); out.unalignedUint3Bypassed = !pending();
          gl.uniform2uiv(loc, new Uint32Array(2)); out.validUint2Queued = pending();
          gl.uniform2uiv(loc, new Int32Array(2)); out.wrongTypeUintBypassed = !pending();
          gl.uniformMatrix4fv(loc, false, new Float32Array(16)); out.validMat4Queued = pending();
          gl.uniformMatrix4fv(loc, false, new Float32Array(15)); out.unalignedMat4Bypassed = !pending();
          gl.uniformMatrix3fv(loc, false, new Float32Array(9)); out.validMat3Queued = pending();
          gl.uniformMatrix3fv(loc, false, new Float32Array(0)); out.emptyMat3Bypassed = !pending();
          gl.uniformMatrix2fv(loc, false, new Float32Array(8)); out.validMat2Queued = pending();
          gl.uniformMatrix2fv(loc, false, new Float32Array(6)); out.unalignedMat2Bypassed = !pending();
          return JSON.stringify(out);
        })
        """))
        let isPending: @convention(block) () -> Bool = { couch_gl_queue_pending(&harness.queue) }
        let result = try XCTUnwrap(check.call(withArguments: [gl, isPending]).toString())
        XCTAssertEqual(exceptions, [])
        let parsed = try XCTUnwrap(try JSONSerialization.jsonObject(with: Data(result.utf8)) as? [String: Bool])
        for (key, value) in parsed {
            XCTAssertTrue(value, "\(key) failed in \(result)")
        }
        XCTAssertEqual(parsed.count, 24)
    }

    func testReentrantLocationGetterCannotCorruptBatchedPayloads() throws {
        let ctx = try XCTUnwrap(JSContext())
        var exceptions: [String] = []
        ctx.exceptionHandler = { _, e in exceptions.append(e?.toString() ?? "?") }
        let names = (["getError", "bufferData"] + Self.names.values + Self.fv.values + Self.iv.values + Self.uiv.values + Self.mat.values)
        let fake = try XCTUnwrap(ctx.evaluateScript(Self.fakeGL)?.call(withArguments: [names]))
        let fakeGL = try XCTUnwrap(fake.objectForKeyedSubscript("gl"))
        let log = try XCTUnwrap(fake.objectForKeyedSubscript("log"))
        let harness = Harness()
        harness.replay = fake.objectForKeyedSubscript("replayed")
        defer { harness.replay = nil }
        let create: @convention(block) () -> JSValue? = { [weak ctx] in
            guard let ctx else { return nil }
            var out: [JSValueRef?] = [nil, nil, nil]
            guard couch_gl_queue_create(&harness.queue, ctx.jsGlobalContextRef, 64, 64, &out, nil) else { return nil }
            let arr = JSObjectMakeArray(ctx.jsGlobalContextRef, 3, out, nil)
            return JSValue(jsValueRef: arr, in: ctx)
        }
        let drain: @convention(block) () -> Void = {
            let sink: CouchGLBatchSink = { rec, user in
                guard let rec = rec?.pointee, let user else { return }
                let h = Unmanaged<Harness>.fromOpaque(user).takeUnretainedValue()
                let args = (0..<Int(rec.argc)).map { rec.args[$0] }
                let entry: [Any]
                switch Int(rec.op) {
                case Int(COUCH_GL_OP_UNIFORM_FV.rawValue):
                    let values: [Any] = (0..<rec.valueCount).map { Double(rec.values[$0]) }
                    entry = [CouchGLBatchTests.fv[Int(args[1])]!, args[0], values]
                case Int(COUCH_GL_OP_UNIFORM_IV.rawValue):
                    let values: [Any] = CouchGLBatchTests.loadInt32s(rec.intValues, count: rec.valueCount).map { Int($0) }
                    entry = [CouchGLBatchTests.iv[Int(args[1])]!, args[0], values]
                case Int(COUCH_GL_OP_UNIFORM_UIV.rawValue):
                    let values: [Any] = CouchGLBatchTests.loadUInt32s(rec.uintValues, count: rec.valueCount).map { UInt($0) }
                    entry = [CouchGLBatchTests.uiv[Int(args[1])]!, args[0], values]
                case Int(COUCH_GL_OP_UNIFORM_MATRIX.rawValue):
                    let values: [Any] = (0..<rec.valueCount).map { Double(rec.values[$0]) }
                    entry = [CouchGLBatchTests.mat[Int(args[1])]!, args[0], args[2], values]
                default: entry = [CouchGLBatchTests.names[Int(rec.op)]!] + args
                }
                h.replay?.call(withArguments: [entry])
            }
            couch_gl_queue_drain(&harness.queue, sink, Unmanaged.passUnretained(harness).toOpaque())
        }
        ctx.evaluateScript(Self.attachNative)?.call(withArguments: [fake, create, drain])
        let gl = try XCTUnwrap(CouchGLBatch.wrap(fakeGL, in: ctx))
        let isPending: @convention(block) () -> Bool = { couch_gl_queue_pending(&harness.queue) }

        let check = try XCTUnwrap(ctx.evaluateScript("""
        (function (gl, log, pending) {
          var out = {};
          // Getter that detaches a typed array must bypass queuing and never commit stale payload values.
          if (typeof ArrayBuffer.prototype.transfer === 'function') {
            var vDetach = new Float32Array([1, 2, 3, 4]);
            var detCalls = 0;
            gl.uniform4fv({ get __id() { detCalls++; vDetach.buffer.transfer(); return 1; } }, vDetach);
            out.detachBypassed = !pending();
            out.detachCalls = detCalls;
            out.detachPayloadLen = log[log.length - 1][2].length;

            var iDetach = new Int32Array([-1, -2, -3, -4]);
            var iDetCalls = 0;
            gl.uniform4iv({ get __id() { iDetCalls++; iDetach.buffer.transfer(); return 1; } }, iDetach);
            out.intDetachBypassed = !pending();
            out.intDetachCalls = iDetCalls;
            out.intDetachPayloadLen = log[log.length - 1][2].length;

            var uDetach = new Uint32Array([1, 2, 3, 4]);
            var uDetCalls = 0;
            gl.uniform4uiv({ get __id() { uDetCalls++; uDetach.buffer.transfer(); return 1; } }, uDetach);
            out.uintDetachBypassed = !pending();
            out.uintDetachCalls = uDetCalls;
            out.uintDetachPayloadLen = log[log.length - 1][2].length;

            var mDetach = new Float32Array(16).fill(2);
            var mDetCalls = 0;
            gl.uniformMatrix4fv({ get __id() { mDetCalls++; mDetach.buffer.transfer(); return 1; } }, false, mDetach);
            out.matDetachBypassed = !pending();
            out.matDetachCalls = mDetCalls;
            out.matDetachPayloadLen = log[log.length - 1][3].length;
          } else {
            out.detachBypassed = true; out.detachCalls = 1; out.detachPayloadLen = 0;
            out.intDetachBypassed = true; out.intDetachCalls = 1; out.intDetachPayloadLen = 0;
            out.uintDetachBypassed = true; out.uintDetachCalls = 1; out.uintDetachPayloadLen = 0;
            out.matDetachBypassed = true; out.matDetachCalls = 1; out.matDetachPayloadLen = 0;
          }
          // Getter that shrinks a resizable typed array must bypass queuing and never commit stale payload values.
          var vShrink = null, iShrink = null, uShrink = null, mShrink = null;
          try {
            vShrink = new Float32Array(new ArrayBuffer(16, { maxByteLength: 16 }));
            iShrink = new Int32Array(new ArrayBuffer(16, { maxByteLength: 16 }));
            uShrink = new Uint32Array(new ArrayBuffer(16, { maxByteLength: 16 }));
            mShrink = new Float32Array(new ArrayBuffer(64, { maxByteLength: 64 }));
          } catch (e) {}
          if (vShrink && vShrink.buffer.resizable) {
            vShrink.set([5, 6, 7, 8]);
            var shCalls = 0;
            gl.uniform4fv({ get __id() { shCalls++; vShrink.buffer.resize(0); return 1; } }, vShrink);
            out.shrinkBypassed = !pending();
            out.shrinkCalls = shCalls;
            out.shrinkPayloadLen = log[log.length - 1][2].length;

            iShrink.set([-5, -6, -7, -8]);
            var iShCalls = 0;
            gl.uniform4iv({ get __id() { iShCalls++; iShrink.buffer.resize(0); return 1; } }, iShrink);
            out.intShrinkBypassed = !pending();
            out.intShrinkCalls = iShCalls;
            out.intShrinkPayloadLen = log[log.length - 1][2].length;

            uShrink.set([5, 6, 7, 8]);
            var uShCalls = 0;
            gl.uniform4uiv({ get __id() { uShCalls++; uShrink.buffer.resize(0); return 1; } }, uShrink);
            out.uintShrinkBypassed = !pending();
            out.uintShrinkCalls = uShCalls;
            out.uintShrinkPayloadLen = log[log.length - 1][2].length;

            mShrink.fill(3);
            var mShCalls = 0;
            gl.uniformMatrix4fv({ get __id() { mShCalls++; mShrink.buffer.resize(0); return 1; } }, false, mShrink);
            out.matShrinkBypassed = !pending();
            out.matShrinkCalls = mShCalls;
            out.matShrinkPayloadLen = log[log.length - 1][3].length;
          } else {
            out.shrinkBypassed = true; out.shrinkCalls = 1; out.shrinkPayloadLen = 0;
            out.intShrinkBypassed = true; out.intShrinkCalls = 1; out.intShrinkPayloadLen = 0;
            out.uintShrinkBypassed = true; out.uintShrinkCalls = 1; out.uintShrinkPayloadLen = 0;
            out.matShrinkBypassed = true; out.matShrinkCalls = 1; out.matShrinkPayloadLen = 0;
          }
          return JSON.stringify(out);
        })
        """))
        let result = try XCTUnwrap(check.call(withArguments: [gl, log, isPending]).toString())
        XCTAssertEqual(exceptions, [])
        let parsed = try XCTUnwrap(try JSONSerialization.jsonObject(with: Data(result.utf8)) as? [String: Any])
        for prefix in ["detach", "intDetach", "uintDetach", "matDetach", "shrink", "intShrink", "uintShrink", "matShrink"] {
            XCTAssertEqual(parsed["\(prefix)Bypassed"] as? Bool, true, "\(prefix): \(result)")
            XCTAssertEqual(parsed["\(prefix)Calls"] as? Int, 1, "\(prefix): \(result)")
            XCTAssertEqual(parsed["\(prefix)PayloadLen"] as? Int, 0, "\(prefix): \(result)")
        }
    }

    func testBatchUniformLocationLookupAndVersionGating() throws {
        let ctx = try XCTUnwrap(JSContext())
        var exceptions: [String] = []
        ctx.exceptionHandler = { _, e in exceptions.append(e?.toString() ?? "?") }
        let result = try XCTUnwrap(ctx.evaluateScript("""
        (function (wrap) {
          function makeCase(version) {
            var Q = new Float64Array(64), P = new Float32Array(64), H = new Int32Array(3);
            var valid = {}, registered = new WeakMap();
            registered.set(valid, 42);
            var nativeCalls = [];
            var gl = {
              __registerBatch: function () { return [Q, P, H, null, function (o) { return registered.get(o) || 0; }, version]; },
              __flushBatch: function () { H[0] = 0; H[1] = 0; },
              uniform4fv: function () { H[0] = 0; H[1] = 0; nativeCalls.push(['fv', arguments.length]); },
              uniform4iv: function () { H[0] = 0; H[1] = 0; nativeCalls.push(['iv', arguments.length]); },
              uniform4uiv: function () { H[0] = 0; H[1] = 0; nativeCalls.push(['uiv', arguments.length]); },
              uniformMatrix4fv: function () { H[0] = 0; H[1] = 0; nativeCalls.push(['mat', arguments.length]); },
            };
            var w = wrap(gl, []);
            var v4 = new Float32Array([1, 2, 3, 4]), m4 = new Float32Array(16);
            var i4 = new Int32Array([-1, 2, -3, 4]), u4 = new Uint32Array([1, 2, 3, 0xDEADBEEF]);
            var getterRan = false;
            var synthetic = { __id: 42 };
            var getterLoc = { get __id() { getterRan = true; return 42; } };

            w.uniform4fv(valid, v4);
            var validQueued = H[0] > 0 && Q[1] === 42;
            w.uniform4fv(synthetic, v4);
            var syntheticBypassed = H[0] === 0;
            w.uniform4fv(getterLoc, v4);
            var getterBypassed = H[0] === 0 && !getterRan;
            w.uniform4fv(valid, v4, 5, 99);
            var extraFvQueued = H[0] > 0;
            w.__flushBatch();

            w.uniform4iv(valid, i4);
            var validIvQueued = H[0] > 0 && Q[0] === 37 && Q[1] === 42;
            w.uniform4iv(synthetic, i4);
            var syntheticIvBypassed = H[0] === 0;
            w.uniform4iv(getterLoc, i4);
            var getterIvBypassed = H[0] === 0 && !getterRan;
            w.uniform4iv(valid, i4, 5, 99);
            var extraIvQueued = H[0] > 0;
            w.__flushBatch();

            w.uniform4uiv(valid, u4);
            var validUivQueued = H[0] > 0 && Q[0] === 38 && Q[1] === 42;
            w.__flushBatch();
            w.uniform4uiv(synthetic, u4);
            var syntheticUivBypassed = H[0] === 0;
            w.uniform4uiv(getterLoc, u4);
            var getterUivBypassed = H[0] === 0 && !getterRan;
            w.uniform4uiv(valid, u4, 5, 99);
            var extraUivQueued = H[0] > 0;
            w.__flushBatch();

            w.uniformMatrix4fv(valid, false, m4, 5, 99);
            var extraMatQueued = H[0] > 0;
            w.__flushBatch();
            w.uniform4fv(valid);
            var shortFvArgc = nativeCalls[nativeCalls.length - 1][1];
            w.uniform4iv(valid);
            var shortIvArgc = nativeCalls[nativeCalls.length - 1][1];
            w.uniform4uiv(valid);
            var shortUivArgc = nativeCalls[nativeCalls.length - 1][1];
            return {
              validQueued: validQueued,
              syntheticBypassed: syntheticBypassed,
              getterBypassed: getterBypassed,
              extraFvQueued: extraFvQueued,
              validIvQueued: validIvQueued,
              syntheticIvBypassed: syntheticIvBypassed,
              getterIvBypassed: getterIvBypassed,
              extraIvQueued: extraIvQueued,
              validUivQueued: validUivQueued,
              syntheticUivBypassed: syntheticUivBypassed,
              getterUivBypassed: getterUivBypassed,
              extraUivQueued: extraUivQueued,
              extraMatQueued: extraMatQueued,
              shortFvArgc: shortFvArgc,
              shortIvArgc: shortIvArgc,
              shortUivArgc: shortUivArgc,
              nativeCount: nativeCalls.length,
            };
          }
          return JSON.stringify({ gl1: makeCase(1), gl2: makeCase(2) });
        })
        """)?.call(withArguments: [ctx.evaluateScript(CouchGLBatch.script) as Any])?.toString())
        XCTAssertEqual(exceptions, [])
        let parsed = try XCTUnwrap(try JSONSerialization.jsonObject(with: Data(result.utf8)) as? [String: [String: Any]])
        let gl1 = try XCTUnwrap(parsed["gl1"])
        let gl2 = try XCTUnwrap(parsed["gl2"])
        XCTAssertEqual(gl1["validQueued"] as? Bool, true, result)
        XCTAssertEqual(gl1["syntheticBypassed"] as? Bool, true, result)
        XCTAssertEqual(gl1["getterBypassed"] as? Bool, true, result)
        XCTAssertEqual(gl1["extraFvQueued"] as? Bool, true, "WebGL 1 ignores extra range args and stays batched")
        XCTAssertEqual(gl1["validIvQueued"] as? Bool, true, result)
        XCTAssertEqual(gl1["syntheticIvBypassed"] as? Bool, true, result)
        XCTAssertEqual(gl1["getterIvBypassed"] as? Bool, true, result)
        XCTAssertEqual(gl1["extraIvQueued"] as? Bool, true, "WebGL 1 ignores extra range args for uniform*iv")
        XCTAssertEqual(gl1["validUivQueued"] as? Bool, false, "WebGL 1 never queues uniform*uiv")
        XCTAssertEqual(gl1["extraUivQueued"] as? Bool, false, result)
        XCTAssertEqual(gl1["extraMatQueued"] as? Bool, true, "WebGL 1 ignores extra range args and stays batched")
        XCTAssertEqual(gl1["shortFvArgc"] as? Int, 1, "Fallback preserves exact arguments.length")
        XCTAssertEqual(gl1["shortIvArgc"] as? Int, 1, "Fallback preserves exact arguments.length")
        XCTAssertEqual(gl1["shortUivArgc"] as? Int, 1, "Fallback preserves exact arguments.length")

        XCTAssertEqual(gl2["validQueued"] as? Bool, true, result)
        XCTAssertEqual(gl2["syntheticBypassed"] as? Bool, true, result)
        XCTAssertEqual(gl2["getterBypassed"] as? Bool, true, result)
        XCTAssertEqual(gl2["extraFvQueued"] as? Bool, false, "WebGL 2 routes extra range args to native")
        XCTAssertEqual(gl2["validIvQueued"] as? Bool, true, result)
        XCTAssertEqual(gl2["syntheticIvBypassed"] as? Bool, true, result)
        XCTAssertEqual(gl2["getterIvBypassed"] as? Bool, true, result)
        XCTAssertEqual(gl2["extraIvQueued"] as? Bool, false, "WebGL 2 routes extra range args for uniform*iv to native")
        XCTAssertEqual(gl2["validUivQueued"] as? Bool, true, result)
        XCTAssertEqual(gl2["syntheticUivBypassed"] as? Bool, true, result)
        XCTAssertEqual(gl2["getterUivBypassed"] as? Bool, true, result)
        XCTAssertEqual(gl2["extraUivQueued"] as? Bool, false, "WebGL 2 routes extra range args for uniform*uiv to native")
        XCTAssertEqual(gl2["extraMatQueued"] as? Bool, false, "WebGL 2 routes extra range args to native")
        XCTAssertEqual(gl2["shortFvArgc"] as? Int, 1, "Fallback preserves exact arguments.length")
        XCTAssertEqual(gl2["shortIvArgc"] as? Int, 1, "Fallback preserves exact arguments.length")
        XCTAssertEqual(gl2["shortUivArgc"] as? Int, 1, "Fallback preserves exact arguments.length")
    }

    func testBindBufferBaseAndRangeBatchingAndFallthrough() throws {
        let ctx = try XCTUnwrap(JSContext())
        var exceptions: [String] = []
        ctx.exceptionHandler = { _, e in exceptions.append(e?.toString() ?? "?") }
        let result = try XCTUnwrap(ctx.evaluateScript("""
        (function (wrap) {
          function makeCase(version) {
            var Q = new Float64Array(64), P = new Float32Array(64), H = new Int32Array(3);
            var validBuf = {}, registeredBufs = new WeakMap();
            registeredBufs.set(validBuf, 77);
            var retained = [], nativeCalls = [];
            var gl = {
              __registerBatch: function () {
                return [Q, P, H, function (x) { retained.push(x); }, null, version, function (o) { return registeredBufs.get(o) || 0; }];
              },
              __flushBatch: function () { H[0] = 0; H[1] = 0; },
              bindBufferBase: function () { H[0] = 0; nativeCalls.push(['base', arguments.length]); },
              bindBufferRange: function () { H[0] = 0; nativeCalls.push(['range', arguments.length]); },
            };
            var w = wrap(gl, []);
            var getterRan = false;
            var synthetic = { __id: 77 };
            var getterBuf = { get __id() { getterRan = true; return 77; } };
            var out = {};

            w.bindBufferBase(0x8A11, 2, validBuf);
            out.baseUboQueued = H[0] === 4 && Q[0] === 35 && Q[1] === 0x8A11 && Q[2] === 2 && Q[3] === 77 && retained.length === 1;
            w.__flushBatch();
            w.bindBufferBase(0x8C8E, 0, null);
            out.baseTfNullQueued = H[0] === 4 && Q[0] === 35 && Q[1] === 0x8C8E && Q[2] === 0 && Q[3] === 0 && retained.length === 1;
            w.__flushBatch();
            w.bindBufferBase(0x8892, 0, validBuf); out.baseBadTargetBypassed = H[0] === 0;
            w.bindBufferBase(0x8A11, -1, validBuf); out.baseNegIdxBypassed = H[0] === 0;
            w.bindBufferBase(0x8A11, 1.5, validBuf); out.baseFracIdxBypassed = H[0] === 0;
            w.bindBufferBase(0x8A11, 0x100000000, validBuf); out.baseBigIdxBypassed = H[0] === 0;
            w.bindBufferBase(0x8A11, 0, synthetic); out.baseSyntheticBypassed = H[0] === 0;
            w.bindBufferBase(0x8A11, 0, getterBuf); out.baseGetterBypassed = H[0] === 0 && !getterRan;
            w.bindBufferBase(0x8A11, 0, 123); out.basePrimBypassed = H[0] === 0;
            w.bindBufferBase(0x8A11, 0); out.baseShortArgc = nativeCalls[nativeCalls.length - 1][1];

            w.bindBufferRange(0x8A11, 3, validBuf, 256, 0x7fffffff);
            out.rangeUboQueued = H[0] === 6 && Q[0] === 36 && Q[1] === 0x8A11 && Q[2] === 3 && Q[3] === 77 && Q[4] === 256 && Q[5] === 0x7fffffff && retained.length === 2;
            w.__flushBatch();
            w.bindBufferRange(0x8C8E, 1, null, 0, 0);
            out.rangeNullQueued = H[0] === 6 && Q[0] === 36 && Q[3] === 0 && retained.length === 2;
            w.__flushBatch();
            w.bindBufferRange(0x8A11, 1, null, -16, -16);
            out.rangeNullNegQueued = H[0] === 6 && Q[0] === 36 && Q[3] === 0 && Q[4] === -16 && Q[5] === -16 && retained.length === 2;
            w.__flushBatch();
            w.bindBufferRange(0x8892, 0, validBuf, 0, 16); out.rangeBadTargetBypassed = H[0] === 0;
            w.bindBufferRange(0x8A11, 0, validBuf, -1, 16); out.rangeNegOffBypassed = H[0] === 0;
            w.bindBufferRange(0x8A11, 0, validBuf, 0, -1); out.rangeNegSizeBypassed = H[0] === 0;
            w.bindBufferRange(0x8A11, 0, validBuf, 0, 0); out.rangeZeroSizeBypassed = H[0] === 0;
            w.bindBufferRange(0x8A11, 0, validBuf, 0x80000000, 16); out.rangeOverflowOffBypassed = H[0] === 0;
            w.bindBufferRange(0x8A11, 0, validBuf, 0, 0x80000000); out.rangeOverflowSizeBypassed = H[0] === 0;
            w.bindBufferRange(0x8A11, 0, validBuf, NaN, 16); out.rangeNanOffBypassed = H[0] === 0;
            w.bindBufferRange(0x8A11, 0, validBuf, 0, Infinity); out.rangeInfSizeBypassed = H[0] === 0;
            w.bindBufferRange(0x8A11, 0, validBuf, 1.5, 16); out.rangeFracOffBypassed = H[0] === 0;
            w.bindBufferRange(0x8A11, 0, synthetic, 0, 16); out.rangeSyntheticBypassed = H[0] === 0;
            w.bindBufferRange(0x8A11, 0, getterBuf, 0, 16); out.rangeGetterBypassed = H[0] === 0 && !getterRan;
            w.bindBufferRange(0x8A11, 0, validBuf, 0); out.rangeShortArgc = nativeCalls[nativeCalls.length - 1][1];
            return out;
          }
          return JSON.stringify({ gl1: makeCase(1), gl2: makeCase(2) });
        })
        """)?.call(withArguments: [ctx.evaluateScript(CouchGLBatch.script) as Any])?.toString())
        XCTAssertEqual(exceptions, [])
        let parsed = try XCTUnwrap(try JSONSerialization.jsonObject(with: Data(result.utf8)) as? [String: [String: Any]])
        let gl1 = try XCTUnwrap(parsed["gl1"])
        let gl2 = try XCTUnwrap(parsed["gl2"])
        XCTAssertEqual(gl1["baseUboQueued"] as? Bool, false, "WebGL 1 never queues bindBufferBase")
        XCTAssertEqual(gl1["baseTfNullQueued"] as? Bool, false, "WebGL 1 never queues bindBufferBase")
        XCTAssertEqual(gl1["rangeUboQueued"] as? Bool, false, "WebGL 1 never queues bindBufferRange")
        XCTAssertEqual(gl1["rangeNullQueued"] as? Bool, false, "WebGL 1 never queues bindBufferRange")
        XCTAssertEqual(gl1["rangeNullNegQueued"] as? Bool, false, "WebGL 1 never queues bindBufferRange")

        XCTAssertEqual(gl2["baseShortArgc"] as? Int, 2, result)
        XCTAssertEqual(gl2["rangeShortArgc"] as? Int, 4, result)
        for (key, value) in gl2 where key != "baseShortArgc" && key != "rangeShortArgc" {
            XCTAssertEqual(value as? Bool, true, "\(key) failed in \(result)")
        }
    }

    func testDecoderStopsAtMalformedRecords() {
        var q: [Double] = [Double(COUCH_GL_OP_ENABLE.rawValue), 2929, 999, 1, 2]
        var count = 0
        let sink: CouchGLBatchSink = { _, user in user!.assumingMemoryBound(to: Int.self).pointee += 1 }
        XCTAssertEqual(couch_gl_batch_decode(&q, q.count, nil, 0, sink, &count), 1)
        XCTAssertEqual(count, 1)

        var truncated: [Double] = [Double(COUCH_GL_OP_VIEWPORT.rawValue), 0, 0, 1920]
        XCTAssertEqual(couch_gl_batch_decode(&truncated, truncated.count, nil, 0, sink, &count), 0)
        var truncBase: [Double] = [Double(COUCH_GL_OP_BIND_BUFFER_BASE.rawValue), 0x8A11, 0]
        XCTAssertEqual(couch_gl_batch_decode(&truncBase, truncBase.count, nil, 0, sink, &count), 0)
        var okBase: [Double] = [Double(COUCH_GL_OP_BIND_BUFFER_BASE.rawValue), 0x8A11, 0, 7]
        XCTAssertEqual(couch_gl_batch_decode(&okBase, okBase.count, nil, 0, sink, &count), 1)
        var truncRange: [Double] = [Double(COUCH_GL_OP_BIND_BUFFER_RANGE.rawValue), 0x8A11, 0, 7, 256]
        XCTAssertEqual(couch_gl_batch_decode(&truncRange, truncRange.count, nil, 0, sink, &count), 0)
        var okRange: [Double] = [Double(COUCH_GL_OP_BIND_BUFFER_RANGE.rawValue), 0x8A11, 0, 7, 256, 512]
        XCTAssertEqual(couch_gl_batch_decode(&okRange, okRange.count, nil, 0, sink, &count), 1)

        var p: [Float] = [1, 2, 3, 4]
        for op in [COUCH_GL_OP_UNIFORM_FV, COUCH_GL_OP_UNIFORM_IV, COUCH_GL_OP_UNIFORM_UIV] {
            for bad: [Double] in [[2, 4], [0, 4.5], [0.5, 2], [0, 1e300], [-1, 2], [.nan, 1]] {
                var rec: [Double] = [Double(op.rawValue), 1, 4] + bad
                XCTAssertEqual(couch_gl_batch_decode(&rec, rec.count, &p, p.count, sink, &count), 0, "\(op) \(bad)")
            }
            var inRange: [Double] = [Double(op.rawValue), 1, 4, 0, 4]
            XCTAssertEqual(couch_gl_batch_decode(&inRange, inRange.count, &p, p.count, sink, &count), 1, "\(op)")
        }

        // Verify bit-exact int32 and uint32 payload decoding (including sNaN bit pattern 0x7F800001)
        // via raw-byte loads (SE-0107 compliant over Float-bound storage).
        let rawBits: [UInt32] = [0x8000_0000, 0xFFFF_FFFF, 0x7F80_0001, 0xDEAD_BEEF]
        let rawPayload: [Float] = rawBits.map { Float(bitPattern: $0) }
        var decodedI: [Int32] = []
        var decodedU: [UInt32] = []
        var recI: [Double] = [Double(COUCH_GL_OP_UNIFORM_IV.rawValue), 1, 4, 0, 4]
        var recU: [Double] = [Double(COUCH_GL_OP_UNIFORM_UIV.rawValue), 1, 4, 0, 4]
        rawPayload.withUnsafeBufferPointer { buf in
            let sinkI: CouchGLBatchSink = { op, user in
                guard let op = op?.pointee, let user else { return }
                let out = user.assumingMemoryBound(to: [Int32].self)
                out.pointee = CouchGLBatchTests.loadInt32s(op.intValues, count: op.valueCount)
            }
            let sinkU: CouchGLBatchSink = { op, user in
                guard let op = op?.pointee, let user else { return }
                let out = user.assumingMemoryBound(to: [UInt32].self)
                out.pointee = CouchGLBatchTests.loadUInt32s(op.uintValues, count: op.valueCount)
            }
            withUnsafeMutablePointer(to: &decodedI) { outPtr in
                XCTAssertEqual(couch_gl_batch_decode(&recI, recI.count, buf.baseAddress, buf.count, sinkI, outPtr), 1)
            }
            withUnsafeMutablePointer(to: &decodedU) { outPtr in
                XCTAssertEqual(couch_gl_batch_decode(&recU, recU.count, buf.baseAddress, buf.count, sinkU, outPtr), 1)
            }
        }
        XCTAssertEqual(decodedI, rawBits.map { Int32(bitPattern: $0) })
        XCTAssertEqual(decodedU, rawBits)
    }

    private static func loadInt32s(_ ptr: UnsafePointer<Int32>?, count: Int) -> [Int32] {
        guard let ptr, count > 0 else { return [] }
        let raw = UnsafeRawBufferPointer(start: UnsafeRawPointer(ptr), count: count * MemoryLayout<UInt32>.stride)
        return (0..<count).map {
            Int32(bitPattern: raw.loadUnaligned(fromByteOffset: $0 * MemoryLayout<UInt32>.stride, as: UInt32.self))
        }
    }

    private static func loadUInt32s(_ ptr: UnsafePointer<UInt32>?, count: Int) -> [UInt32] {
        guard let ptr, count > 0 else { return [] }
        let raw = UnsafeRawBufferPointer(start: UnsafeRawPointer(ptr), count: count * MemoryLayout<UInt32>.stride)
        return (0..<count).map {
            raw.loadUnaligned(fromByteOffset: $0 * MemoryLayout<UInt32>.stride, as: UInt32.self)
        }
    }

    func testQueueDrainClampsTheRecordCount() throws {
        let ctx = try XCTUnwrap(JSContext())
        var queue = CouchGLQueue()
        var out: [JSValueRef?] = [nil, nil, nil]
        XCTAssertTrue(couch_gl_queue_create(&queue, ctx.jsGlobalContextRef, 8, 8, &out, nil))
        defer { couch_gl_queue_destroy(&queue) }
        for k in 0..<4 { queue.queue[2 * k] = Double(COUCH_GL_OP_ENABLE.rawValue); queue.queue[2 * k + 1] = 2929 }
        queue.header[0] = Int32.max
        queue.header[1] = 99
        var count = 0
        let sink: CouchGLBatchSink = { _, user in user!.assumingMemoryBound(to: Int.self).pointee += 1 }
        XCTAssertEqual(couch_gl_queue_drain(&queue, sink, &count), 4)
        XCTAssertEqual(queue.header[0], 0)
        XCTAssertEqual(queue.header[1], 0)
        queue.header[0] = -5
        XCTAssertFalse(couch_gl_queue_pending(&queue))
        XCTAssertEqual(couch_gl_queue_drain(&queue, sink, &count), 0)

        // Submitted payloadCount must be snapshotted and clamped before zeroing: a record claiming 4 elements
        // when only 1 was submitted (even within payloadCapacity = 8) must fail immediately rather than reading
        // stale previous-frame payload values.
        for k in 0..<8 { queue.payload[k] = Float(k + 1) }
        for op in [COUCH_GL_OP_UNIFORM_FV, COUCH_GL_OP_UNIFORM_IV, COUCH_GL_OP_UNIFORM_UIV] {
            queue.queue[0] = Double(op.rawValue); queue.queue[1] = 1; queue.queue[2] = 4; queue.queue[3] = 0; queue.queue[4] = 4
            queue.header[0] = 5
            queue.header[1] = 1
            XCTAssertEqual(couch_gl_queue_drain(&queue, sink, &count), 0, "\(op) must reject slice past submitted payloadCount")
            XCTAssertEqual(queue.header[0], 0)
            XCTAssertEqual(queue.header[1], 0)

            queue.header[0] = 5
            queue.header[1] = -4
            XCTAssertEqual(couch_gl_queue_drain(&queue, sink, &count), 0, "\(op) must clamp negative payloadCount to 0")

            queue.header[0] = 5
            queue.header[1] = Int32.max
            XCTAssertEqual(couch_gl_queue_drain(&queue, sink, &count), 1, "\(op) clamps oversized payloadCount to capacity")

            queue.queue[4] = 9
            queue.header[0] = 5
            queue.header[1] = Int32.max
            XCTAssertEqual(couch_gl_queue_drain(&queue, sink, &count), 0, "\(op) still rejects slice past payloadCapacity")
        }
    }

    func testHandleRegistryChecksKindOwnerAndGeneration() {
        let texture = Int32(COUCH_GL_HANDLE_TEXTURE.rawValue), buffer = Int32(COUCH_GL_HANDLE_BUFFER.rawValue)
        let a: UInt32 = 0xA000_0001, b: UInt32 = 0xA000_0002
        var name: Int64 = -1
        let tex = couch_gl_handle_new(texture, a, 7)
        XCTAssertGreaterThan(tex, 0)
        XCTAssertTrue(couch_gl_handle_lookup(tex, texture, a, &name))
        XCTAssertEqual(name, 7)
        XCTAssertFalse(couch_gl_handle_lookup(tex, buffer, a, &name), "a texture must not resolve as a buffer")
        XCTAssertFalse(couch_gl_handle_lookup(tex, texture, b, &name), "another context's texture must not resolve")
        for bogus in [0, -1, tex + 0.5, .nan, .infinity, 1e300, tex + 1] {
            XCTAssertFalse(couch_gl_handle_lookup(bogus, texture, a, &name), "\(bogus)")
        }
        couch_gl_handle_invalidate(tex)
        XCTAssertFalse(couch_gl_handle_lookup(tex, texture, a, &name), "a deleted handle must not resolve")

        // A collected live handle keeps resolving for its owner until that owner reaps; others' reaps leave it.
        let held = couch_gl_handle_new(texture, a, 11)
        couch_gl_handle_release(held)
        couch_gl_handle_reap(b)
        XCTAssertTrue(couch_gl_handle_lookup(held, texture, a, &name), "only the owner's reap frees its handles")
        XCTAssertEqual(name, 11)
        couch_gl_handle_reap(a)
        XCTAssertFalse(couch_gl_handle_lookup(held, texture, a, &name))

        // A deleted handle's slot is freed as soon as its wrapper goes, with no reap.
        couch_gl_handle_release(tex)
        let reused = couch_gl_handle_new(buffer, a, 9)
        XCTAssertNotEqual(reused, tex)
        XCTAssertEqual(UInt64(reused) & 0xFF_FFFF, UInt64(tex) & 0xFF_FFFF, "the deleted handle's slot was free for reuse")
        XCTAssertFalse(couch_gl_handle_lookup(tex, buffer, a, &name), "a stale id must not resolve to the reused slot")
        XCTAssertTrue(couch_gl_handle_lookup(reused, buffer, a, &name))
        XCTAssertEqual(name, 9)

        // Retiring an owner kills its live handles; their wrappers then free the slots directly.
        let orphan = couch_gl_handle_new(buffer, b, 3)
        couch_gl_handle_retire(b)
        XCTAssertFalse(couch_gl_handle_lookup(orphan, buffer, b, &name))
        couch_gl_handle_release(orphan)
        XCTAssertTrue(couch_gl_handle_lookup(reused, buffer, a, &name), "retiring one owner leaves others alone")

        couch_gl_handle_release(reused)
        couch_gl_handle_release(reused)
        couch_gl_handle_reap(a)
        couch_gl_handle_reap(a)
        XCTAssertFalse(couch_gl_handle_lookup(reused, buffer, a, &name))
        let next = couch_gl_handle_new(buffer, a, 1), after = couch_gl_handle_new(buffer, a, 2)
        XCTAssertNotEqual(next, after, "a double release must not put the slot on the free list twice")
        couch_gl_handle_retire(a)
        couch_gl_handle_release(next); couch_gl_handle_release(after)
    }

    func testQueueMemoryOutlivesItsOwnerWhileViewsAreAlive() throws {
        let ctx = try XCTUnwrap(JSContext())
        var queue = CouchGLQueue()
        var out: [JSValueRef?] = [nil, nil, nil]
        XCTAssertTrue(couch_gl_queue_create(&queue, ctx.jsGlobalContextRef, 8, 4, &out, nil))
        let records = try XCTUnwrap(JSValue(jsValueRef: out[0], in: ctx))
        couch_gl_queue_destroy(&queue)
        XCTAssertNil(queue.header)
        // The view still owns a reference; writing and reading it must stay valid after the owner let go.
        let sum = ctx.evaluateScript("(function (q) { for (var i = 0; i < q.length; i++) q[i] = i; return q[7] + q.length; })")?
            .call(withArguments: [records])
        XCTAssertEqual(sum?.toDouble(), 15)
        var view = CouchGLBytes()
        XCTAssertTrue(couch_gl_borrow_bytes(ctx.jsGlobalContextRef, records.jsValueRef, &view, nil))
        let doubles = try XCTUnwrap(view.bytes).assumingMemoryBound(to: Double.self)
        XCTAssertEqual(doubles[7], 7)
    }

    func testRemainingMethodsAndConstantsAreHoistedOntoTheWrapper() throws {
        let ctx = try XCTUnwrap(JSContext())
        let result = ctx.evaluateScript("""
        (function (wrap) {
          var Q = new Float64Array(64), P = new Float32Array(64), H = new Float64Array(3), width = 100, calls = [];
          var proto = { inheritedMethod: function () { calls.push(['inherited', this === w]); } };
          var gl = Object.create(proto);
          gl.__registerBatch = function () { return [Q, P, H]; };
          gl.__flushBatch = function () { H[0] = 0; };
          gl.clear = function () {};
          gl.bufferData = function (a) { calls.push(['bufferData', a, Object.getPrototypeOf(this) === gl]); };
          Object.defineProperty(gl, 'TEXTURE_2D', { value: 3553, enumerable: true });
          Object.defineProperty(gl, 'drawingBufferWidth', { get: function () { return width; }, enumerable: true });
          gl.lowercaseNumber = 5;
          var getterRan = false, live = 1;
          Object.defineProperty(gl, 'throwingGetter', { get: function () { getterRan = true; throw new Error('x'); } });
          Object.defineProperty(gl, 'LIVE_CONST', { get: function () { return live; }, enumerable: true });
          Object.defineProperty(gl, 'hiddenMethod', { value: function () {}, enumerable: false });
          var w = wrap(gl, ['inheritedMethod', 'notAMethod', 'throwingGetter']), fails = [], own = Object.prototype.hasOwnProperty;
          if (!own.call(w, 'bufferData') || w.bufferData !== gl.bufferData) fails.push('bufferData not hoisted');
          if (!own.call(w, 'inheritedMethod')) fails.push('named method not hoisted');
          if (!own.call(w, 'TEXTURE_2D') || w.TEXTURE_2D !== 3553) fails.push('constant not hoisted');
          if (own.call(w, 'drawingBufferWidth')) fails.push('accessor hoisted');
          width = 200; if (w.drawingBufferWidth !== 200) fails.push('accessor not live');
          if (own.call(w, 'lowercaseNumber')) fails.push('non-constant number hoisted');
          if (own.call(w, '__flushBatch') || own.call(w, '__registerBatch')) fails.push('internal entry point hoisted');
          if (own.call(w, 'notAMethod')) fails.push('missing name hoisted');
          w.bufferData(7); w.inheritedMethod();
          if (JSON.stringify(calls) !== JSON.stringify([['bufferData', 7, true], ['inherited', true]])) fails.push('calls ' + JSON.stringify(calls));
          var keys = []; for (var k in w) keys.push(k);
          if (keys.indexOf('bufferData') < 0 || keys.indexOf('TEXTURE_2D') < 0) fails.push('hoisted names not enumerable');
          if (getterRan) fails.push('hoist ran a getter');
          if (own.call(w, 'LIVE_CONST')) fails.push('accessor constant hoisted');
          live = 2; if (w.LIVE_CONST !== 2) fails.push('accessor constant not live');
          if (!own.call(w, 'hiddenMethod')) fails.push('non-enumerable method not hoisted');
          if (keys.indexOf('hiddenMethod') >= 0) fails.push('non-enumerable method became enumerable');
          var d = Object.getOwnPropertyDescriptor(w, 'bufferData');
          if (d.writable || d.configurable) fails.push('hoisted method writable or configurable');
          (function () { 'use strict'; try { w.bufferData = null; fails.push('strict write to a hoisted method did not throw'); } catch (e) {} })();
          return fails.join('; ');
        })
        """)?.call(withArguments: [ctx.evaluateScript(CouchGLBatch.script) as Any])
        XCTAssertEqual(result?.toString(), "")
    }

    func testWrapIsANoOpWithoutNativeBatch() throws {
        let ctx = try XCTUnwrap(JSContext())
        let gl = try XCTUnwrap(ctx.evaluateScript("({ clear: function () {} })"))
        XCTAssertNil(CouchGLBatch.wrap(gl, in: ctx))
    }
}
