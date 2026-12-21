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
        bindFramebuffer: [1], uniform1fv: [0], uniform2fv: [0], uniform3fv: [0], uniform4fv: [0],
        uniformMatrix2fv: [0], uniformMatrix3fv: [0], uniformMatrix4fv: [0] };
      var REJECT = {};
      var vecAt = { uniform1fv: 1, uniform2fv: 1, uniform3fv: 1, uniform4fv: 1,
        uniformMatrix2fv: 2, uniformMatrix3fv: 2, uniformMatrix4fv: 2 };
      var arity = { drawElements: 4, drawArrays: 3, drawElementsInstanced: 5, drawArraysInstanced: 4,
        uniform1f: 2, uniform2f: 3, uniform3f: 4, uniform4f: 5, uniform1i: 2, uniform2i: 3, uniform3i: 4, uniform4i: 5,
        useProgram: 1, bindVertexArray: 1, bindTexture: 2, activeTexture: 1, bindBuffer: 2,
        bindFramebuffer: 2, enable: 1, disable: 1, blendFunc: 2, blendFuncSeparate: 4, depthMask: 1, depthFunc: 1,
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
      function values(v, so, sl) {
        // The binding borrows a Float32Array's bytes and reads anything else through its `length`.
        var taProto = Object.getPrototypeOf(Float32Array.prototype);
        var tag = Object.getOwnPropertyDescriptor(taProto, Symbol.toStringTag).get.call(v);
        var len = tag === 'Float32Array' ? Object.getOwnPropertyDescriptor(taProto, 'length').get.call(v) : 0;
        var a = tag === 'Float32Array' ? (len > 0 ? Array.from(Float32Array.prototype.values.call(v)) : []) : Array.prototype.slice.call(v);
        so = so | 0; sl = sl | 0;
        return a.slice(so, sl ? so + sl : undefined).map(function (x) { return Math.fround(+x); });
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
              rec.push(values(arguments[at], arguments[at + 1], arguments[at + 2]));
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
      gl.viewport(0, 0, 1920, 1080); gl.scissor(960, 0, 960, 540);
      gl.clearColor(0.1, 0.2, 0.3, 1); gl.clear(16640);
      gl.enable(2929); gl.disable(3042); gl.depthFunc(515); gl.cullFace(1029); gl.frontFace(2305);
      gl.blendFunc(770, 771); gl.blendFuncSeparate(770, 771, 1, 771);
      gl.depthMask(false); gl.depthMask(true); gl.colorMask(true, false, 1, 0); gl.polygonOffset(-1, -2);
      gl.useProgram(prog); gl.bindVertexArray(vao); gl.bindVertexArray(null);
      gl.activeTexture(33985); gl.bindTexture(3553, tex); gl.bindTexture(3553, null);
      gl.bindBuffer(34962, buf); gl.bindFramebuffer(36160, fb); gl.bindFramebuffer(36160, null);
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
      gl.drawElements(4, 36, 5123, 0);
      gl.getError();
      gl.drawArrays(4, 0, 3); gl.drawElementsInstanced(4, 6, 5123, 12, 3); gl.drawArraysInstanced(4, 0, 3, 2);
      gl.bufferData(34962, 64, 35044);

      // Range arguments, including a srcLength with an undefined srcOffset, and empty / unaligned vectors.
      var v8 = new Float32Array([1, 2, 3, 4, 5, 6, 7, 8]);
      gl.uniform4fv(loc, v8, 4, 4); gl.uniform4fv(loc, v8, undefined, 4); gl.uniformMatrix2fv(loc, false, v8, 4);
      gl.uniform1fv(loc, new Float32Array(0)); gl.uniform2fv(loc, new Float32Array(3));
      gl.uniform3fv(loc, new Float32Array(5)); gl.uniform4fv(loc, new Float32Array(3));
      gl.uniform4fv(loc, new Float32Array(5)); gl.uniformMatrix2fv(loc, false, new Float32Array(3));
      gl.uniformMatrix3fv(loc, false, new Float32Array(10)); gl.uniformMatrix4fv(loc, false, new Float32Array(15));
      gl.uniformMatrix4fv(loc, false, new Float32Array(0));
      gl.uniform4fv(loc, v8, 8, 0); gl.uniform4fv(loc, v8, -1); gl.uniform4fv(loc, v8, 0, -1);
      gl.uniform4fv({ get __id() { gl.cullFace(1028); return 1; } }, new Float32Array(3));
      // A lying own `length` must not change how many values are sent.
      var odd = new Float32Array([9, 8, 7, 6]); Object.defineProperty(odd, 'length', { value: 4.5 });
      gl.uniform4fv(loc, odd);
      var odd64 = new Float64Array([1, 2, 3, 4]); Object.defineProperty(odd64, 'length', { value: 2 });
      gl.uniform2fv(loc, odd64);
      Object.setPrototypeOf(odd64, Float32Array.prototype);
      gl.uniform2fv(loc, odd64);
      // A patched TypedArray set must not run while a vector record is half written.
      var origSet = Float32Array.prototype.set;
      Float32Array.prototype.set = function () { gl.getError(); return origSet.apply(this, arguments); };
      gl.uniform4fv(loc, v4); gl.uniformMatrix4fv(loc, false, m);
      Float32Array.prototype.set = origSet;

      // Argument conversion that re-enters: queues, drains, and overflows the queue mid-call.
      gl.uniform1f(loc, { valueOf: function () { gl.enable(3042); return 2; } });
      gl.uniform2f(loc, { valueOf: function () { gl.getError(); gl.clear(1); return 1; } }, 3);
      gl.viewport(0, { valueOf: function () { for (var k = 0; k < 900; k++) gl.enable(k); return 5; } }, 6, 7);
      gl.bindBuffer(34962, { get __id() { gl.disable(2929); return 12; } });
      gl.uniform4fv({ get __id() { gl.cullFace(1028); return 1; } }, v4);
      // Native methods converting arguments run hot ops in place, not after themselves.
      gl.bufferData(34962, { valueOf: function () { gl.disable(2929); return 64; } }, 35044);
      gl.bufferData(34962, { valueOf: function () { gl.uniform1f(loc, 4); return 64; } }, 35044);
      gl.bufferData(34962, { valueOf: function () { gl.bindTexture(3553, tex); return 64; } }, 35044);
      gl.bufferData(34962, { valueOf: function () { gl.uniformMatrix4fv(loc, false, m); return 64; } }, 35044);
      // The raw prototype method still runs after everything queued before it.
      gl.enable(7); raw.bufferData.call(raw, 1, 2, 3); gl.enable(8);

      // Non-handles are rejected (the call is dropped) before later arguments convert; null still unbinds.
      gl.bindBuffer(34962, {}); gl.useProgram(5); gl.bindTexture(3553, 'tex'); gl.bindFramebuffer(36160, undefined);
      gl.uniform1f({}, { valueOf: function () { gl.enable(41); return 1; } }); gl.uniform4fv({}, v4);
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
      gl.enable(43); gl.clear.call({}, 1); gl.uniform1f.call(raw === gl ? {} : {}, loc, 1); gl.enable(44);

      gl.uniform4fv(loc, new Float32Array(8), 4, 4);
      for (var k = 0; k < 2600; k++) { m[1] = k; gl.uniformMatrix4fv(loc, false, m); gl.drawElements(4, k, 5123, 0); }
      gl.getError();
      gl.enable(9);
    })
    """

    private func run(batched: Bool, queueCapacity: Int = 1000, payloadCapacity: Int = 600) throws -> String {
        let ctx = try XCTUnwrap(JSContext())
        var exceptions: [String] = []
        ctx.exceptionHandler = { _, e in exceptions.append(e?.toString() ?? "?") }
        let names = (["getError", "bufferData"] + Self.names.values + Self.fv.values + Self.mat.values)
        let fake = try XCTUnwrap(ctx.evaluateScript(Self.fakeGL)?.call(withArguments: [names]))
        let fakeGL = try XCTUnwrap(fake.objectForKeyedSubscript("gl"))
        let log = try XCTUnwrap(fake.objectForKeyedSubscript("log"))
        let harness = Harness()
        harness.replay = fake.objectForKeyedSubscript("replayed")
        var gl = fakeGL
        if batched {
            let create: @convention(block) () -> JSValue? = {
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
                    let values: [Any] = (0..<rec.valueCount).map { Double(rec.values[$0]) }
                    let entry: [Any]
                    switch Int(rec.op) {
                    case Int(COUCH_GL_OP_UNIFORM_FV.rawValue): entry = [CouchGLBatchTests.fv[Int(args[1])]!, args[0], values]
                    case Int(COUCH_GL_OP_UNIFORM_MATRIX.rawValue):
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
        let names = (["getError", "bufferData"] + Self.names.values + Self.fv.values + Self.mat.values)
        let fake = try XCTUnwrap(ctx.evaluateScript(Self.fakeGL)?.call(withArguments: [names]))
        let fakeGL = try XCTUnwrap(fake.objectForKeyedSubscript("gl"))
        let harness = Harness()
        harness.replay = fake.objectForKeyedSubscript("replayed")
        let create: @convention(block) () -> JSValue? = {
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
        XCTAssertEqual(parsed.count, 12)
    }

    func testReentrantLocationGetterCannotCorruptBatchedPayloads() throws {
        let ctx = try XCTUnwrap(JSContext())
        var exceptions: [String] = []
        ctx.exceptionHandler = { _, e in exceptions.append(e?.toString() ?? "?") }
        let names = (["getError", "bufferData"] + Self.names.values + Self.fv.values + Self.mat.values)
        let fake = try XCTUnwrap(ctx.evaluateScript(Self.fakeGL)?.call(withArguments: [names]))
        let fakeGL = try XCTUnwrap(fake.objectForKeyedSubscript("gl"))
        let log = try XCTUnwrap(fake.objectForKeyedSubscript("log"))
        let harness = Harness()
        harness.replay = fake.objectForKeyedSubscript("replayed")
        let create: @convention(block) () -> JSValue? = {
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
                let values: [Any] = (0..<rec.valueCount).map { Double(rec.values[$0]) }
                let entry: [Any]
                switch Int(rec.op) {
                case Int(COUCH_GL_OP_UNIFORM_FV.rawValue): entry = [CouchGLBatchTests.fv[Int(args[1])]!, args[0], values]
                case Int(COUCH_GL_OP_UNIFORM_MATRIX.rawValue):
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
          // Getter that detaches a Float32Array must bypass queuing and never commit stale payload floats.
          if (typeof ArrayBuffer.prototype.transfer === 'function') {
            var vDetach = new Float32Array([1, 2, 3, 4]);
            var detCalls = 0;
            gl.uniform4fv({ get __id() { detCalls++; vDetach.buffer.transfer(); return 1; } }, vDetach);
            out.detachBypassed = !pending();
            out.detachCalls = detCalls;
            out.detachPayloadLen = log[log.length - 1][2].length;

            var mDetach = new Float32Array(16).fill(2);
            var mDetCalls = 0;
            gl.uniformMatrix4fv({ get __id() { mDetCalls++; mDetach.buffer.transfer(); return 1; } }, false, mDetach);
            out.matDetachBypassed = !pending();
            out.matDetachCalls = mDetCalls;
            out.matDetachPayloadLen = log[log.length - 1][3].length;
          } else {
            out.detachBypassed = true; out.detachCalls = 1; out.detachPayloadLen = 0;
            out.matDetachBypassed = true; out.matDetachCalls = 1; out.matDetachPayloadLen = 0;
          }
          // Getter that shrinks a resizable Float32Array must bypass queuing and never commit stale payload floats.
          var vShrink = null, mShrink = null;
          try {
            vShrink = new Float32Array(new ArrayBuffer(16, { maxByteLength: 16 }));
            mShrink = new Float32Array(new ArrayBuffer(64, { maxByteLength: 64 }));
          } catch (e) {}
          if (vShrink && vShrink.buffer.resizable) {
            vShrink.set([5, 6, 7, 8]);
            var shCalls = 0;
            gl.uniform4fv({ get __id() { shCalls++; vShrink.buffer.resize(0); return 1; } }, vShrink);
            out.shrinkBypassed = !pending();
            out.shrinkCalls = shCalls;
            out.shrinkPayloadLen = log[log.length - 1][2].length;

            mShrink.fill(3);
            var mShCalls = 0;
            gl.uniformMatrix4fv({ get __id() { mShCalls++; mShrink.buffer.resize(0); return 1; } }, false, mShrink);
            out.matShrinkBypassed = !pending();
            out.matShrinkCalls = mShCalls;
            out.matShrinkPayloadLen = log[log.length - 1][3].length;
          } else {
            out.shrinkBypassed = true; out.shrinkCalls = 1; out.shrinkPayloadLen = 0;
            out.matShrinkBypassed = true; out.matShrinkCalls = 1; out.matShrinkPayloadLen = 0;
          }
          return JSON.stringify(out);
        })
        """))
        let result = try XCTUnwrap(check.call(withArguments: [gl, log, isPending]).toString())
        XCTAssertEqual(exceptions, [])
        let parsed = try XCTUnwrap(try JSONSerialization.jsonObject(with: Data(result.utf8)) as? [String: Any])
        XCTAssertEqual(parsed["detachBypassed"] as? Bool, true, result)
        XCTAssertEqual(parsed["detachCalls"] as? Int, 1, result)
        XCTAssertEqual(parsed["detachPayloadLen"] as? Int, 0, result)
        XCTAssertEqual(parsed["matDetachBypassed"] as? Bool, true, result)
        XCTAssertEqual(parsed["matDetachCalls"] as? Int, 1, result)
        XCTAssertEqual(parsed["matDetachPayloadLen"] as? Int, 0, result)
        XCTAssertEqual(parsed["shrinkBypassed"] as? Bool, true, result)
        XCTAssertEqual(parsed["shrinkCalls"] as? Int, 1, result)
        XCTAssertEqual(parsed["shrinkPayloadLen"] as? Int, 0, result)
        XCTAssertEqual(parsed["matShrinkBypassed"] as? Bool, true, result)
        XCTAssertEqual(parsed["matShrinkCalls"] as? Int, 1, result)
        XCTAssertEqual(parsed["matShrinkPayloadLen"] as? Int, 0, result)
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
              uniformMatrix4fv: function () { H[0] = 0; H[1] = 0; nativeCalls.push(['mat', arguments.length]); },
            };
            var w = wrap(gl, []);
            var v4 = new Float32Array([1, 2, 3, 4]), m4 = new Float32Array(16);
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
            w.uniformMatrix4fv(valid, false, m4, 5, 99);
            var extraMatQueued = H[0] > 0;
            w.__flushBatch();
            w.uniform4fv(valid);
            var shortArgc = nativeCalls[nativeCalls.length - 1][1];
            return {
              validQueued: validQueued,
              syntheticBypassed: syntheticBypassed,
              getterBypassed: getterBypassed,
              extraFvQueued: extraFvQueued,
              extraMatQueued: extraMatQueued,
              shortArgc: shortArgc,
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
        XCTAssertEqual(gl1["extraMatQueued"] as? Bool, true, "WebGL 1 ignores extra range args and stays batched")
        XCTAssertEqual(gl1["shortArgc"] as? Int, 1, "Fallback preserves exact arguments.length")

        XCTAssertEqual(gl2["validQueued"] as? Bool, true, result)
        XCTAssertEqual(gl2["syntheticBypassed"] as? Bool, true, result)
        XCTAssertEqual(gl2["getterBypassed"] as? Bool, true, result)
        XCTAssertEqual(gl2["extraFvQueued"] as? Bool, false, "WebGL 2 routes extra range args to native")
        XCTAssertEqual(gl2["extraMatQueued"] as? Bool, false, "WebGL 2 routes extra range args to native")
        XCTAssertEqual(gl2["shortArgc"] as? Int, 1, "Fallback preserves exact arguments.length")
    }

    func testDecoderStopsAtMalformedRecords() {
        var q: [Double] = [Double(COUCH_GL_OP_ENABLE.rawValue), 2929, 999, 1, 2]
        var count = 0
        let sink: CouchGLBatchSink = { _, user in user!.assumingMemoryBound(to: Int.self).pointee += 1 }
        XCTAssertEqual(couch_gl_batch_decode(&q, q.count, nil, 0, sink, &count), 1)
        XCTAssertEqual(count, 1)

        var truncated: [Double] = [Double(COUCH_GL_OP_VIEWPORT.rawValue), 0, 0, 1920]
        XCTAssertEqual(couch_gl_batch_decode(&truncated, truncated.count, nil, 0, sink, &count), 0)

        var p: [Float] = [1, 2, 3, 4]
        for bad: [Double] in [[2, 4], [0, 4.5], [0.5, 2], [0, 1e300], [-1, 2], [.nan, 1]] {
            var rec: [Double] = [Double(COUCH_GL_OP_UNIFORM_FV.rawValue), 1, 4] + bad
            XCTAssertEqual(couch_gl_batch_decode(&rec, rec.count, &p, p.count, sink, &count), 0, "\(bad)")
        }
        var inRange: [Double] = [Double(COUCH_GL_OP_UNIFORM_FV.rawValue), 1, 4, 0, 4]
        XCTAssertEqual(couch_gl_batch_decode(&inRange, inRange.count, &p, p.count, sink, &count), 1)
    }

    func testQueueDrainClampsTheRecordCount() throws {
        let ctx = try XCTUnwrap(JSContext())
        var queue = CouchGLQueue()
        var out: [JSValueRef?] = [nil, nil, nil]
        XCTAssertTrue(couch_gl_queue_create(&queue, ctx.jsGlobalContextRef, 8, 4, &out, nil))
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
