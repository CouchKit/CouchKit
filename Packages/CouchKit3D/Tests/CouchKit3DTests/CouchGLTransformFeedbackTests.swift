import XCTest
import CouchGLShim
@testable import CouchKit3D

final class CouchGLTransformFeedbackSurfaceTests: XCTestCase {
    private func methodNames(version: Int32) -> [String] {
        var names: [String] = []
        guard var cursor = couch_gl_method_names(version) else { return names }
        while let c = cursor.pointee {
            names.append(String(cString: c))
            cursor = cursor.advanced(by: 1)
        }
        return names
    }

    func testTransformFeedbackMethodsOnlyOnWebGL2() {
        let gl1 = Set(methodNames(version: 1))
        let gl2 = Set(methodNames(version: 2))
        let methods = [
            "createTransformFeedback", "deleteTransformFeedback", "isTransformFeedback",
            "bindTransformFeedback", "beginTransformFeedback", "endTransformFeedback",
            "pauseTransformFeedback", "resumeTransformFeedback",
            "transformFeedbackVaryings", "getTransformFeedbackVarying",
        ]
        for name in methods {
            XCTAssertFalse(gl1.contains(name), "WebGL 1 must not expose \(name)")
            XCTAssertTrue(gl2.contains(name), "WebGL 2 missing \(name)")
        }
    }
}

#if canImport(UIKit) && canImport(CanvasNative)
@testable import CouchKit
import JavaScriptCore
import UIKit

/// Spec-conformance tests for WebGL 2 transform feedback (COUCHK-79 PR4).
@MainActor
final class CouchGLTransformFeedbackTests: XCTestCase {
    private var surface: Couch3DSurface!
    private var host: UIView!
    private var ctx: JSContext!
    private var exceptions: [String] = []

    override func tearDown() {
        surface = nil; host = nil; ctx = nil; exceptions = []
        super.tearDown()
    }

    private func makeGL(_ version: Couch3DSurfaceConfig.Version, compositeHUD: Bool = false) throws {
        surface = Couch3DSurface(config: Couch3DSurfaceConfig(version: version, antialias: false, compositeHUD: compositeHUD))
        host = UIView(frame: CGRect(x: 0, y: 0, width: 16, height: 16))
        surface.mount(in: host)
        ctx = JSContext()!
        ctx.exceptionHandler = { [weak self] _, exc in self?.exceptions.append(exc?.toString() ?? "unknown") }
        surface.install(into: ctx)
        try XCTSkipIf(surface.activeVersion != version, "CanvasNative could not create a \(version) context here")
    }

    private func json(_ body: String) -> String {
        let script = """
        (function () {
          const e = () => { const err = gl.getError(); while (gl.getError() !== gl.NO_ERROR) {} return err; };
          const thrown = (fn) => { try { fn(); return null; } catch (x) { return x.name; } };
          while (gl.getError() !== gl.NO_ERROR) {}
          \(body)
        })()
        """
        let v = ctx.evaluateScript("JSON.stringify(\(script))")
        XCTAssertEqual(exceptions, [])
        return v?.toString() ?? ""
    }

    func testLifecycleBindingAndValidation() throws {
        try makeGL(.webgl2)
        let got = json("""
        const tf = gl.createTransformFeedback();
        const isInst = tf instanceof WebGLTransformFeedback;
        const init = [
          gl.isTransformFeedback(tf),
          gl.isTransformFeedback(null),
          gl.isTransformFeedback(undefined),
          gl.getParameter(gl.TRANSFORM_FEEDBACK_BINDING),
          gl.getParameter(gl.TRANSFORM_FEEDBACK_ACTIVE),
          gl.getParameter(gl.TRANSFORM_FEEDBACK_PAUSED),
          e(),
        ];

        gl.bindTransformFeedback(gl.TRANSFORM_FEEDBACK, tf);
        const afterBind = [
          gl.isTransformFeedback(tf),
          gl.getParameter(gl.TRANSFORM_FEEDBACK_BINDING) === tf,
          e(),
        ];

        // Bad target and wrong types preserve the existing binding.
        gl.bindTransformFeedback(gl.ARRAY_BUFFER, null);
        const badTarget = [e(), gl.getParameter(gl.TRANSFORM_FEEDBACK_BINDING) === tf];
        const typeErrors = [
          thrown(() => gl.isTransformFeedback({})),
          thrown(() => gl.deleteTransformFeedback({})),
          thrown(() => gl.bindTransformFeedback(gl.TRANSFORM_FEEDBACK, {})),
          thrown(() => gl.beginTransformFeedback()),
          thrown(() => gl.transformFeedbackVaryings({}, ['a'], gl.INTERLEAVED_ATTRIBS)),
          thrown(() => gl.getTransformFeedbackVarying({}, 0)),
        ];

        // Bad begin primitive mode raises INVALID_ENUM without activating.
        gl.beginTransformFeedback(gl.TRIANGLE_STRIP);
        const badMode = [e(), gl.getParameter(gl.TRANSFORM_FEEDBACK_ACTIVE)];

        // end / pause / resume when inactive raise INVALID_OPERATION.
        gl.endTransformFeedback();
        const endIdle = e();
        gl.pauseTransformFeedback();
        const pauseIdle = e();
        gl.resumeTransformFeedback();
        const resumeIdle = e();

        // Deleting a bound inactive TF unbinds back to null; double delete and null delete are no-ops.
        gl.deleteTransformFeedback(tf);
        const afterDelete = [
          gl.isTransformFeedback(tf),
          gl.getParameter(gl.TRANSFORM_FEEDBACK_BINDING),
          e(),
        ];
        gl.deleteTransformFeedback(tf);
        gl.deleteTransformFeedback(null);
        const noopDeletes = e();

        // Rebinding a deleted TF raises INVALID_OPERATION and preserves binding.
        const tf2 = gl.createTransformFeedback();
        gl.bindTransformFeedback(gl.TRANSFORM_FEEDBACK, tf2);
        gl.bindTransformFeedback(gl.TRANSFORM_FEEDBACK, tf);
        const bindDeleted = [e(), gl.getParameter(gl.TRANSFORM_FEEDBACK_BINDING) === tf2];
        gl.bindTransformFeedback(gl.TRANSFORM_FEEDBACK, null);
        const unbind = [gl.getParameter(gl.TRANSFORM_FEEDBACK_BINDING), e()];
        gl.deleteTransformFeedback(tf2);

        return {
          isInst, init, afterBind, badTarget, typeErrors, badMode,
          idleOps: [endIdle, pauseIdle, resumeIdle],
          afterDelete, noopDeletes, bindDeleted, unbind,
        };
        """)
        XCTAssertEqual(
            got,
            #"{"isInst":true,"init":[false,false,false,null,false,false,0],"afterBind":[true,true,0],"badTarget":[1280,true],"typeErrors":["TypeError","TypeError","TypeError","TypeError","TypeError","TypeError"],"badMode":[1280,false],"idleOps":[1282,1282,1282],"afterDelete":[false,null,0],"noopDeletes":0,"bindDeleted":[1282,true],"unbind":[null,0]}"#
        )
    }

    func testRealGPUCaptureInterleavedSeparatePauseResumeAndPrimitivesQuery() throws {
        try makeGL(.webgl2)
        let setupAndCapture = json("""
        function compile(type, src) {
          const s = gl.createShader(type);
          gl.shaderSource(s, src);
          gl.compileShader(s);
          if (!gl.getShaderParameter(s, gl.COMPILE_STATUS)) throw new Error(gl.getShaderInfoLog(s));
          return s;
        }
        const fs = compile(gl.FRAGMENT_SHADER, `#version 300 es
          precision mediump float;
          out vec4 o;
          void main() { o = vec4(1.0); }
        `);

        // 1) Interleaved capture with pause/resume, TF object switching, active delete rejection, and primitives query.
        const vs1 = compile(gl.VERTEX_SHADER, `#version 300 es
          out vec2 vPos;
          out float vScale;
          void main() {
            float id = float(gl_VertexID);
            vPos = vec2(id, id + 10.0);
            vScale = id + 100.0;
            gl_Position = vec4(0.0, 0.0, 0.0, 1.0);
          }
        `);
        const p1 = gl.createProgram();
        gl.attachShader(p1, vs1);
        gl.attachShader(p1, fs);
        // Unlinked query must return null + INVALID_VALUE.
        const beforeLink = [gl.getTransformFeedbackVarying(p1, 0), e()];
        gl.transformFeedbackVaryings(p1, new Set(['vPos', 'vScale']), gl.INTERLEAVED_ATTRIBS);
        gl.linkProgram(p1);
        if (!gl.getProgramParameter(p1, gl.LINK_STATUS)) throw new Error(gl.getProgramInfoLog(p1));
        const v0 = gl.getTransformFeedbackVarying(p1, 0);
        const v1 = gl.getTransformFeedbackVarying(p1, 1);
        const vOob = [gl.getTransformFeedbackVarying(p1, 2), e()];
        const meta = [
          gl.getProgramParameter(p1, gl.TRANSFORM_FEEDBACK_BUFFER_MODE) === gl.INTERLEAVED_ATTRIBS,
          gl.getProgramParameter(p1, gl.TRANSFORM_FEEDBACK_VARYINGS),
          v0 instanceof WebGLActiveInfo, v0 ? [v0.name, v0.size, v0.type === gl.FLOAT_VEC2] : null,
          v1 instanceof WebGLActiveInfo, v1 ? [v1.name, v1.size, v1.type === gl.FLOAT] : null,
          e(),
        ];

        const tf1 = gl.createTransformFeedback();
        const tf2 = gl.createTransformFeedback();
        const buf1 = gl.createBuffer();
        gl.bindBuffer(gl.TRANSFORM_FEEDBACK_BUFFER, buf1);
        gl.bufferData(gl.TRANSFORM_FEEDBACK_BUFFER, 9 * 4, gl.STATIC_READ);
        gl.bindBuffer(gl.TRANSFORM_FEEDBACK_BUFFER, null);

        gl.bindTransformFeedback(gl.TRANSFORM_FEEDBACK, tf1);
        gl.bindBufferBase(gl.TRANSFORM_FEEDBACK_BUFFER, 0, buf1);

        const qPrims = gl.createQuery();
        globalThis.__qPrims = qPrims;

        gl.useProgram(p1);
        gl.enable(gl.RASTERIZER_DISCARD);
        gl.beginQuery(gl.TRANSFORM_FEEDBACK_PRIMITIVES_WRITTEN, qPrims);
        gl.beginTransformFeedback(gl.POINTS);

        const activeState = [
          gl.getParameter(gl.TRANSFORM_FEEDBACK_ACTIVE),
          gl.getParameter(gl.TRANSFORM_FEEDBACK_PAUSED),
          e(),
        ];

        // Switching TF or deleting TF while active+running must fail with INVALID_OPERATION.
        gl.bindTransformFeedback(gl.TRANSFORM_FEEDBACK, tf2);
        const bindWhileRunning = [e(), gl.getParameter(gl.TRANSFORM_FEEDBACK_BINDING) === tf1];
        gl.deleteTransformFeedback(tf1);
        const deleteWhileRunning = [e(), gl.isTransformFeedback(tf1), gl.getParameter(gl.TRANSFORM_FEEDBACK_BINDING) === tf1];

        // Capture 2 points: VertexID 0 and 1.
        gl.drawArrays(gl.POINTS, 0, 2);

        // Pause, verify state, draw 1 unrecorded point, switch to tf2, try deleting unbound paused tf1.
        gl.pauseTransformFeedback();
        const pausedState = [
          gl.getParameter(gl.TRANSFORM_FEEDBACK_ACTIVE),
          gl.getParameter(gl.TRANSFORM_FEEDBACK_PAUSED),
          e(),
        ];
        gl.drawArrays(gl.POINTS, 99, 1);

        gl.bindTransformFeedback(gl.TRANSFORM_FEEDBACK, tf2);
        const switchedToTf2 = [
          gl.getParameter(gl.TRANSFORM_FEEDBACK_BINDING) === tf2,
          gl.getParameter(gl.TRANSFORM_FEEDBACK_ACTIVE),
          gl.getParameter(gl.TRANSFORM_FEEDBACK_PAUSED),
          e(),
        ];
        gl.deleteTransformFeedback(tf1);
        const deleteWhilePausedUnbound = [e(), gl.isTransformFeedback(tf1)];

        // Switch back to tf1: active + paused state must be preserved.
        gl.bindTransformFeedback(gl.TRANSFORM_FEEDBACK, tf1);
        const backToTf1 = [
          gl.getParameter(gl.TRANSFORM_FEEDBACK_BINDING) === tf1,
          gl.getParameter(gl.TRANSFORM_FEEDBACK_ACTIVE),
          gl.getParameter(gl.TRANSFORM_FEEDBACK_PAUSED),
          e(),
        ];

        // Resume and capture 1 more point (VertexID 2).
        gl.resumeTransformFeedback();
        const resumedState = [
          gl.getParameter(gl.TRANSFORM_FEEDBACK_ACTIVE),
          gl.getParameter(gl.TRANSFORM_FEEDBACK_PAUSED),
          e(),
        ];
        gl.drawArrays(gl.POINTS, 2, 1);
        gl.endTransformFeedback();
        gl.endQuery(gl.TRANSFORM_FEEDBACK_PRIMITIVES_WRITTEN);
        gl.disable(gl.RASTERIZER_DISCARD);
        gl.finish();

        const endedState = [
          gl.getParameter(gl.TRANSFORM_FEEDBACK_ACTIVE),
          gl.getParameter(gl.TRANSFORM_FEEDBACK_PAUSED),
          e(),
        ];

        // Unbind TF buffer from TF1 before reading back via COPY_READ_BUFFER.
        gl.bindBufferBase(gl.TRANSFORM_FEEDBACK_BUFFER, 0, null);
        gl.bindTransformFeedback(gl.TRANSFORM_FEEDBACK, null);
        gl.bindBuffer(gl.COPY_READ_BUFFER, buf1);
        const out1 = new Float32Array(9);
        gl.getBufferSubData(gl.COPY_READ_BUFFER, 0, out1);
        gl.bindBuffer(gl.COPY_READ_BUFFER, null);

        // Now tf1 is inactive and can be deleted cleanly.
        gl.deleteTransformFeedback(tf1);
        const deletedAfterEnd = [gl.isTransformFeedback(tf1), e()];
        gl.deleteTransformFeedback(tf2);

        // 2) Separate attribs into 2 buffers using default TF (null).
        const vs2 = compile(gl.VERTEX_SHADER, `#version 300 es
          out float vA;
          out float vB;
          void main() {
            float id = float(gl_VertexID);
            vA = id + 1.0;
            vB = (id + 1.0) * 10.0;
            gl_Position = vec4(0.0, 0.0, 0.0, 1.0);
          }
        `);
        const p2 = gl.createProgram();
        gl.attachShader(p2, vs2);
        gl.attachShader(p2, fs);
        gl.transformFeedbackVaryings(p2, ['vA', 'vB'], gl.SEPARATE_ATTRIBS);
        gl.linkProgram(p2);
        const bufA = gl.createBuffer(), bufB = gl.createBuffer();
        gl.bindBuffer(gl.TRANSFORM_FEEDBACK_BUFFER, bufA);
        gl.bufferData(gl.TRANSFORM_FEEDBACK_BUFFER, 3 * 4, gl.STATIC_READ);
        gl.bindBuffer(gl.TRANSFORM_FEEDBACK_BUFFER, bufB);
        gl.bufferData(gl.TRANSFORM_FEEDBACK_BUFFER, 3 * 4, gl.STATIC_READ);
        gl.bindBuffer(gl.TRANSFORM_FEEDBACK_BUFFER, null);
        // Duplicate indexed output buffers in SEPARATE_ATTRIBS must raise INVALID_OPERATION without activating.
        gl.bindBufferBase(gl.TRANSFORM_FEEDBACK_BUFFER, 0, bufA);
        gl.bindBufferBase(gl.TRANSFORM_FEEDBACK_BUFFER, 1, bufA);
        gl.useProgram(p2);
        gl.enable(gl.RASTERIZER_DISCARD);
        gl.beginTransformFeedback(gl.POINTS);
        const dupSeparateBase = [e(), gl.getParameter(gl.TRANSFORM_FEEDBACK_ACTIVE)];
        gl.bindBufferRange(gl.TRANSFORM_FEEDBACK_BUFFER, 0, bufA, 0, 4);
        gl.bindBufferRange(gl.TRANSFORM_FEEDBACK_BUFFER, 1, bufA, 4, 4);
        gl.beginTransformFeedback(gl.POINTS);
        const dupSeparateRange = [e(), gl.getParameter(gl.TRANSFORM_FEEDBACK_ACTIVE)];

        gl.bindBufferBase(gl.TRANSFORM_FEEDBACK_BUFFER, 0, bufA);
        gl.bindBufferBase(gl.TRANSFORM_FEEDBACK_BUFFER, 1, bufB);
        gl.beginTransformFeedback(gl.POINTS);
        const defaultActive = [
          gl.getParameter(gl.TRANSFORM_FEEDBACK_BINDING),
          gl.getParameter(gl.TRANSFORM_FEEDBACK_ACTIVE),
        ];
        gl.drawArrays(gl.POINTS, 0, 3);
        // getBufferSubData on TRANSFORM_FEEDBACK_BUFFER while active (running, paused, or paused+unbound) must fail with INVALID_OPERATION.
        const sentinel = new Float32Array([77, 88, 99]);
        gl.bindBuffer(gl.TRANSFORM_FEEDBACK_BUFFER, bufA);
        gl.getBufferSubData(gl.TRANSFORM_FEEDBACK_BUFFER, 0, sentinel);
        const readWhileRunning = [e(), Array.from(sentinel)];
        gl.getBufferSubData(gl.TRANSFORM_FEEDBACK_BUFFER, 0, new Float32Array(0));
        const zeroReadWhileRunning = e();
        gl.pauseTransformFeedback();
        const tfOther = gl.createTransformFeedback();
        gl.bindTransformFeedback(gl.TRANSFORM_FEEDBACK, tfOther);
        gl.bindBuffer(gl.TRANSFORM_FEEDBACK_BUFFER, bufA);
        gl.getBufferSubData(gl.TRANSFORM_FEEDBACK_BUFFER, 0, sentinel);
        const readWhilePausedUnbound = [e(), Array.from(sentinel)];
        gl.getBufferSubData(gl.TRANSFORM_FEEDBACK_BUFFER, 0, new Float32Array(0));
        const zeroReadWhilePausedUnbound = e();
        gl.bindTransformFeedback(gl.TRANSFORM_FEEDBACK, null);
        gl.deleteTransformFeedback(tfOther);
        gl.endTransformFeedback();
        gl.disable(gl.RASTERIZER_DISCARD);
        gl.finish();
        gl.bindBufferBase(gl.TRANSFORM_FEEDBACK_BUFFER, 0, null);
        gl.bindBufferBase(gl.TRANSFORM_FEEDBACK_BUFFER, 1, null);
        const outA = new Float32Array(3), outB = new Float32Array(3);
        gl.bindBuffer(gl.TRANSFORM_FEEDBACK_BUFFER, bufA);
        gl.getBufferSubData(gl.TRANSFORM_FEEDBACK_BUFFER, 0, outA);
        gl.bindBuffer(gl.COPY_READ_BUFFER, bufB);
        gl.getBufferSubData(gl.COPY_READ_BUFFER, 0, outB);

        return {
          beforeLink, vOob, meta, activeState, bindWhileRunning, deleteWhileRunning,
          pausedState, switchedToTf2, deleteWhilePausedUnbound, backToTf1,
          resumedState, endedState, out1: Array.from(out1), deletedAfterEnd,
          dupSeparateBase, dupSeparateRange, defaultActive,
          readWhileRunning, zeroReadWhileRunning, readWhilePausedUnbound, zeroReadWhilePausedUnbound,
          outA: Array.from(outA), outB: Array.from(outB), err: e(),
        };
        """)
        XCTAssertEqual(
            setupAndCapture,
            #"{"beforeLink":[null,1281],"vOob":[null,1281],"meta":[true,2,true,["vPos",1,true],true,["vScale",1,true],0],"activeState":[true,false,0],"bindWhileRunning":[1282,true],"deleteWhileRunning":[1282,true,true],"pausedState":[true,true,0],"switchedToTf2":[true,false,false,0],"deleteWhilePausedUnbound":[1282,true],"backToTf1":[true,true,true,0],"resumedState":[true,false,0],"endedState":[false,false,0],"out1":[0,10,100,1,11,101,2,12,102],"deletedAfterEnd":[false,0],"dupSeparateBase":[1282,false],"dupSeparateRange":[1282,false],"defaultActive":[null,true],"readWhileRunning":[1282,[77,88,99]],"zeroReadWhileRunning":1282,"readWhilePausedUnbound":[1282,[77,88,99]],"zeroReadWhilePausedUnbound":1282,"outA":[1,2,3],"outB":[10,20,30],"err":0}"#
        )

        // Next event loop turn: TRANSFORM_FEEDBACK_PRIMITIVES_WRITTEN query must report 3 captured points.
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05))
        let prims = json("""
        return [
          gl.getQueryParameter(globalThis.__qPrims, gl.QUERY_RESULT_AVAILABLE),
          gl.getQueryParameter(globalThis.__qPrims, gl.QUERY_RESULT),
          e(),
        ];
        """)
        XCTAssertEqual(prims, "[true,3,0]")
    }

    func testVaryingsWebIDLSequenceAndPrototypeTampering() throws {
        try makeGL(.webgl2)
        let got = json("""
        function compile(type, src) {
          const s = gl.createShader(type);
          gl.shaderSource(s, src);
          gl.compileShader(s);
          return s;
        }
        const vs = compile(gl.VERTEX_SHADER, `#version 300 es
          out float vOut;
          void main() { vOut = 1.0; gl_Position = vec4(0.0); }
        `);
        const fs = compile(gl.FRAGMENT_SHADER, `#version 300 es
          precision mediump float;
          out vec4 o;
          void main() { o = vec4(1.0); }
        `);
        const p = gl.createProgram();
        gl.attachShader(p, vs);
        gl.attachShader(p, fs);

        // WebIDL sequence<DOMString> rejects primitives (including strings) and non-iterables.
        const badSeqs = [
          thrown(() => gl.transformFeedbackVaryings(p, null, gl.INTERLEAVED_ATTRIBS)),
          thrown(() => gl.transformFeedbackVaryings(p, undefined, gl.INTERLEAVED_ATTRIBS)),
          thrown(() => gl.transformFeedbackVaryings(p, 42, gl.INTERLEAVED_ATTRIBS)),
          thrown(() => gl.transformFeedbackVaryings(p, 'vOut', gl.INTERLEAVED_ATTRIBS)),
          thrown(() => gl.transformFeedbackVaryings(p, {}, gl.INTERLEAVED_ATTRIBS)),
        ];

        // IteratorClose on Symbol conversion TypeError.
        let closed = false;
        const symIterable = {
          [Symbol.iterator]() {
            let step = 0;
            return {
              next() { return step++ === 0 ? { value: Symbol('bad'), done: false } : { done: true }; },
              return() { closed = true; return { done: true }; },
            };
          }
        };
        const symErr = thrown(() => gl.transformFeedbackVaryings(p, symIterable, gl.INTERLEAVED_ATTRIBS));

        // Prototype tampering + global Symbol shadowing + ToString(hint=string) preference over valueOf.
        const origSym = globalThis.Symbol;
        const origDescArr = Object.getOwnPropertyDescriptor(Array.prototype, 0);
        const origDescObj = Object.getOwnPropertyDescriptor(Object.prototype, 0);
        let tamperedOk = false;
        let varyingName = null;
        try {
          Object.defineProperty(Array.prototype, 0, { configurable: true, set() { throw new Error('arr-setter'); } });
          Object.defineProperty(Object.prototype, 0, { configurable: true, set() { throw new Error('obj-setter'); } });
          const gen = (function* () { yield { toString() { return 'vOut'; }, valueOf() { return 'wrong'; } }; })();
          globalThis.Symbol = null;
          gl.transformFeedbackVaryings(p, gen, gl.INTERLEAVED_ATTRIBS);
          gl.linkProgram(p);
          const info = gl.getTransformFeedbackVarying(p, 0);
          varyingName = info ? info.name : null;
          tamperedOk = gl.getProgramParameter(p, gl.LINK_STATUS) === true && e() === 0;
        } finally {
          globalThis.Symbol = origSym;
          if (origDescArr) Object.defineProperty(Array.prototype, 0, origDescArr); else delete Array.prototype[0];
          if (origDescObj) Object.defineProperty(Object.prototype, 0, origDescObj); else delete Object.prototype[0];
        }

        // Empty sequence clears varyings; invalid bufferMode raises INVALID_ENUM; deleted program raises INVALID_VALUE.
        gl.transformFeedbackVaryings(p, [], gl.INTERLEAVED_ATTRIBS);
        const emptyErr = e();
        gl.transformFeedbackVaryings(p, ['vOut'], 0x9999);
        const badMode = e();
        gl.deleteProgram(p);
        gl.transformFeedbackVaryings(p, ['vOut'], gl.INTERLEAVED_ATTRIBS);
        const delVaryings = e();
        const delGet = [gl.getTransformFeedbackVarying(p, 0), e()];

        return { badSeqs, symErr, closed, tamperedOk, varyingName, emptyErr, badMode, delVaryings, delGet };
        """)
        XCTAssertEqual(
            got,
            #"{"badSeqs":["TypeError","TypeError","TypeError","TypeError","TypeError"],"symErr":"TypeError","closed":true,"tamperedOk":true,"varyingName":"vOut","emptyErr":0,"badMode":1280,"delVaryings":1281,"delGet":[null,1281]}"#
        )
    }

    func testWebGL1RejectionAndForeignContext() throws {
        try makeGL(.webgl1)
        let gl1Got = json("""
        const methods = [
          'createTransformFeedback', 'deleteTransformFeedback', 'isTransformFeedback',
          'bindTransformFeedback', 'beginTransformFeedback', 'endTransformFeedback',
          'pauseTransformFeedback', 'resumeTransformFeedback',
          'transformFeedbackVaryings', 'getTransformFeedbackVarying',
        ];
        const absent = methods.every((m) => gl[m] === undefined);
        const borrowed = methods.map((m) => thrown(() => WebGL2RenderingContext.prototype[m].call(gl)));
        // WebGL 1 getParameter must reject WebGL 2 TF pnames with INVALID_ENUM + null.
        const pBind = [gl.getParameter(0x8E25), e()];
        const pActive = [gl.getParameter(0x8E24), e()];
        const pPaused = [gl.getParameter(0x8E23), e()];
        const pBufBind = [gl.getParameter(0x8C8F), e()];
        return { absent, allTypeErr: borrowed.every((x) => x === 'TypeError'), pBind, pActive, pPaused, pBufBind };
        """)
        XCTAssertEqual(
            gl1Got,
            #"{"absent":true,"allTypeErr":true,"pBind":[null,1280],"pActive":[null,1280],"pPaused":[null,1280],"pBufBind":[null,1280]}"#
        )

        // Foreign WebGLTransformFeedback and foreign WebGLProgram between two WebGL 2 contexts.
        try makeGL(.webgl2)
        let surfaceB = Couch3DSurface(config: Couch3DSurfaceConfig(version: .webgl2, antialias: false, globalName: "glB"))
        let hostB = UIView(frame: CGRect(x: 0, y: 0, width: 16, height: 16))
        surfaceB.mount(in: hostB)
        surfaceB.install(into: ctx)
        try XCTSkipIf(surfaceB.activeVersion != .webgl2, "Second WebGL 2 context unavailable here")

        let foreignGot = json("""
        const tfB = glB.createTransformFeedback();
        const progB = glB.createProgram();
        glB.bindTransformFeedback(glB.TRANSFORM_FEEDBACK, tfB);
        const isOnA = [gl.isTransformFeedback(tfB), e()];
        gl.bindTransformFeedback(gl.TRANSFORM_FEEDBACK, tfB);
        const bindOnA = e();
        gl.deleteTransformFeedback(tfB);
        const delOnA = e();
        gl.transformFeedbackVaryings(progB, ['a'], gl.INTERLEAVED_ATTRIBS);
        const varyingsOnA = e();
        const getVaryingOnA = [gl.getTransformFeedbackVarying(progB, 0), e()];
        glB.deleteTransformFeedback(tfB);
        glB.deleteProgram(progB);
        return { isOnA, bindOnA, delOnA, varyingsOnA, getVaryingOnA };
        """)
        XCTAssertEqual(
            foreignGot,
            #"{"isOnA":[false,0],"bindOnA":1282,"delOnA":1282,"varyingsOnA":1282,"getVaryingOnA":[null,1282]}"#
        )
    }

    func testBoundWrapperSurvivesGCAndUnboundCollects() throws {
        try makeGL(.webgl2)
        let setup = json("""
        globalThis.__unboundTFRefs = [];
        (function () {
          const bound = gl.createTransformFeedback();
          bound._tag = 'keep';
          gl.bindTransformFeedback(gl.TRANSFORM_FEEDBACK, bound);
          for (let i = 0; i < 64; i++) {
            globalThis.__unboundTFRefs.push(new WeakRef(gl.createTransformFeedback()));
          }
        })();
        return e();
        """)
        XCTAssertEqual(setup, "0")

        for _ in 0..<16 {
            autoreleasepool {
                ctx.evaluateScript("(() => { var a = []; for (let i = 0; i < 50000; i++) a.push({ i }); a = null; })()")
            }
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.02))
            JSGarbageCollect(ctx.jsGlobalContextRef)
            if ctx.evaluateScript("globalThis.__unboundTFRefs.some(r => r.deref() === undefined)")?.toBool() == true {
                break
            }
        }

        let after = json("""
        const cur = gl.getParameter(gl.TRANSFORM_FEEDBACK_BINDING);
        let collected = 0;
        for (const r of globalThis.__unboundTFRefs) if (r.deref() === undefined) collected++;
        gl.bindTransformFeedback(gl.TRANSFORM_FEEDBACK, null);
        return { isInst: cur instanceof WebGLTransformFeedback, tag: cur ? cur._tag : null, anyUnboundCollected: collected > 0, err: e() };
        """)
        XCTAssertEqual(after, #"{"isInst":true,"tag":"keep","anyUnboundCollected":true,"err":0}"#)
    }

    func testContextLossAndRestoreResetsActiveAndPausedTransformFeedback() throws {
        try makeGL(.webgl2)
        let beforeLoss = json("""
        function compile(type, src) {
          const s = gl.createShader(type);
          gl.shaderSource(s, src);
          gl.compileShader(s);
          return s;
        }
        const vs = compile(gl.VERTEX_SHADER, `#version 300 es
          out float vOut;
          void main() { vOut = float(gl_VertexID) + 5.0; gl_Position = vec4(0.0); }
        `);
        const fs = compile(gl.FRAGMENT_SHADER, `#version 300 es
          precision mediump float;
          out vec4 o;
          void main() { o = vec4(1.0); }
        `);
        const p = gl.createProgram();
        gl.attachShader(p, vs); gl.attachShader(p, fs);
        gl.transformFeedbackVaryings(p, ['vOut'], gl.INTERLEAVED_ATTRIBS);
        gl.linkProgram(p);
        const tf1 = gl.createTransformFeedback();
        const tf2 = gl.createTransformFeedback();
        const b1 = gl.createBuffer(), b2 = gl.createBuffer();
        gl.bindBuffer(gl.TRANSFORM_FEEDBACK_BUFFER, b1);
        gl.bufferData(gl.TRANSFORM_FEEDBACK_BUFFER, 16, gl.STATIC_READ);
        gl.bindBuffer(gl.TRANSFORM_FEEDBACK_BUFFER, b2);
        gl.bufferData(gl.TRANSFORM_FEEDBACK_BUFFER, 16, gl.STATIC_READ);
        gl.bindBuffer(gl.TRANSFORM_FEEDBACK_BUFFER, null);

        gl.useProgram(p);
        gl.enable(gl.RASTERIZER_DISCARD);
        gl.bindTransformFeedback(gl.TRANSFORM_FEEDBACK, tf1);
        gl.bindBufferBase(gl.TRANSFORM_FEEDBACK_BUFFER, 0, b1);
        gl.beginTransformFeedback(gl.POINTS);
        gl.pauseTransformFeedback();

        gl.bindTransformFeedback(gl.TRANSFORM_FEEDBACK, tf2);
        gl.bindBufferBase(gl.TRANSFORM_FEEDBACK_BUFFER, 0, b2);
        gl.beginTransformFeedback(gl.POINTS);

        globalThis.__oldTf1 = tf1;
        globalThis.__oldTf2 = tf2;
        globalThis.__oldProg = p;
        globalThis.__ext = gl.getExtension('WEBGL_lose_context');
        gl.canvas.addEventListener('webglcontextlost', (ev) => ev.preventDefault());
        globalThis.__ext.loseContext();
        return e();
        """)
        XCTAssertEqual(beforeLoss, "37442") // CONTEXT_LOST_WEBGL

        let whileLost = json("""
        const created = gl.createTransformFeedback();
        const is1 = gl.isTransformFeedback(globalThis.__oldTf1);
        const binding = gl.getParameter(gl.TRANSFORM_FEEDBACK_BINDING);
        const active = gl.getParameter(gl.TRANSFORM_FEEDBACK_ACTIVE);
        const paused = gl.getParameter(gl.TRANSFORM_FEEDBACK_PAUSED);
        const varying = gl.getTransformFeedbackVarying(globalThis.__oldProg, 0);
        gl.bindTransformFeedback(gl.TRANSFORM_FEEDBACK, globalThis.__oldTf1);
        gl.beginTransformFeedback(gl.POINTS);
        gl.pauseTransformFeedback();
        gl.resumeTransformFeedback();
        gl.endTransformFeedback();
        gl.deleteTransformFeedback(globalThis.__oldTf1);
        gl.transformFeedbackVaryings(globalThis.__oldProg, ['vOut'], gl.INTERLEAVED_ATTRIBS);
        return { created, is1, binding, active, paused, varying };
        """)
        XCTAssertEqual(whileLost, #"{"created":null,"is1":false,"binding":null,"active":null,"paused":null,"varying":null}"#)

        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05))
        ctx.evaluateScript("globalThis.__ext.restoreContext();")
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05))

        let afterRestore = json("""
        const oldInvalid = [
          gl.isTransformFeedback(globalThis.__oldTf1),
          gl.isTransformFeedback(globalThis.__oldTf2),
        ];
        gl.bindTransformFeedback(gl.TRANSFORM_FEEDBACK, globalThis.__oldTf1);
        const bindOld = e();
        const cleanState = [
          gl.getParameter(gl.TRANSFORM_FEEDBACK_BINDING),
          gl.getParameter(gl.TRANSFORM_FEEDBACK_ACTIVE),
          gl.getParameter(gl.TRANSFORM_FEEDBACK_PAUSED),
        ];
        const fresh = gl.createTransformFeedback();
        gl.bindTransformFeedback(gl.TRANSFORM_FEEDBACK, fresh);
        const freshOk = [
          gl.isTransformFeedback(fresh),
          gl.getParameter(gl.TRANSFORM_FEEDBACK_BINDING) === fresh,
          e(),
        ];
        gl.deleteTransformFeedback(fresh);
        return { oldInvalid, bindOld, cleanState, freshOk };
        """)
        XCTAssertEqual(
            afterRestore,
            #"{"oldInvalid":[false,false],"bindOld":1282,"cleanState":[null,false,false],"freshOk":[true,true,0]}"#
        )
    }

    func testActiveTransformFeedbackCleanedUpAcrossSurfaceReinstall() throws {
        try makeGL(.webgl2)
        let started = json("""
        function compile(type, src) {
          const s = gl.createShader(type);
          gl.shaderSource(s, src);
          gl.compileShader(s);
          return s;
        }
        const vs = compile(gl.VERTEX_SHADER, `#version 300 es
          out float vOut;
          void main() { vOut = 7.0; gl_Position = vec4(0.0); }
        `);
        const fs = compile(gl.FRAGMENT_SHADER, `#version 300 es
          precision mediump float;
          out vec4 o;
          void main() { o = vec4(1.0); }
        `);
        const p = gl.createProgram();
        gl.attachShader(p, vs); gl.attachShader(p, fs);
        gl.transformFeedbackVaryings(p, ['vOut'], gl.INTERLEAVED_ATTRIBS);
        gl.linkProgram(p);
        const b = gl.createBuffer();
        gl.bindBuffer(gl.TRANSFORM_FEEDBACK_BUFFER, b);
        gl.bufferData(gl.TRANSFORM_FEEDBACK_BUFFER, 16, gl.STATIC_READ);
        // Bind to default TF 0 slot 0 so reinstall must clear both the active state and indexed slot 0.
        gl.bindBufferBase(gl.TRANSFORM_FEEDBACK_BUFFER, 0, b);
        const boundBefore = gl.getParameter(gl.TRANSFORM_FEEDBACK_BUFFER_BINDING) === b;
        gl.useProgram(p);
        gl.enable(gl.RASTERIZER_DISCARD);
        gl.beginTransformFeedback(gl.POINTS);
        return [boundBefore, gl.getParameter(gl.TRANSFORM_FEEDBACK_ACTIVE), e()];
        """)
        XCTAssertEqual(started, "[true,true,0]")

        // Reinstall the same native surface into a new JSContext without ending the prior transform feedback.
        let ctx2 = JSContext()!
        ctx2.exceptionHandler = { [weak self] _, exc in self?.exceptions.append(exc?.toString() ?? "unknown") }
        surface.install(into: ctx2)
        ctx = ctx2

        let afterReinstall = json("""
        const init = [
          gl.getParameter(gl.TRANSFORM_FEEDBACK_BINDING),
          gl.getParameter(gl.TRANSFORM_FEEDBACK_ACTIVE),
          gl.getParameter(gl.TRANSFORM_FEEDBACK_PAUSED),
          gl.isEnabled(gl.RASTERIZER_DISCARD),
          gl.getParameter(gl.TRANSFORM_FEEDBACK_BUFFER_BINDING),
        ];
        // Verify rasterization actually produces pixels after reinstall (RASTERIZER_DISCARD cleared).
        function compile(type, src) {
          const s = gl.createShader(type);
          gl.shaderSource(s, src);
          gl.compileShader(s);
          return s;
        }
        const vs = compile(gl.VERTEX_SHADER, `#version 300 es
          out float vOut;
          void main() {
            vOut = 1.0;
            vec2 p[3] = vec2[3](vec2(-1.0, -1.0), vec2(3.0, -1.0), vec2(-1.0, 3.0));
            gl_Position = vec4(p[gl_VertexID], 0.0, 1.0);
          }
        `);
        const fs = compile(gl.FRAGMENT_SHADER, `#version 300 es
          precision mediump float;
          out vec4 o;
          void main() { o = vec4(1.0, 0.0, 0.0, 1.0); }
        `);
        const prog = gl.createProgram();
        gl.attachShader(prog, vs); gl.attachShader(prog, fs);
        gl.transformFeedbackVaryings(prog, ['vOut'], gl.INTERLEAVED_ATTRIBS);
        gl.linkProgram(prog);
        gl.viewport(0, 0, 16, 16);
        gl.clearColor(0, 0, 0, 1);
        gl.clear(gl.COLOR_BUFFER_BIT);
        gl.useProgram(prog);
        gl.drawArrays(gl.TRIANGLES, 0, 3);
        const px = new Uint8Array(4);
        gl.readPixels(4, 4, 1, 1, gl.RGBA, gl.UNSIGNED_BYTE, px);

        // Independently verify indexed TF slot 0 was cleared on reinstall: beginTransformFeedback must fail.
        gl.beginTransformFeedback(gl.POINTS);
        const slotCleared = [e(), gl.getParameter(gl.TRANSFORM_FEEDBACK_ACTIVE)];

        // Verify TRANSFORM_FEEDBACK_BUFFER_BINDING returns exact WebGLBuffer wrapper identity.
        const freshBuf = gl.createBuffer();
        gl.bindBuffer(gl.TRANSFORM_FEEDBACK_BUFFER, freshBuf);
        const bufIdentity = gl.getParameter(gl.TRANSFORM_FEEDBACK_BUFFER_BINDING) === freshBuf;
        gl.bindBuffer(gl.TRANSFORM_FEEDBACK_BUFFER, null);

        const tf2 = gl.createTransformFeedback();
        gl.bindTransformFeedback(gl.TRANSFORM_FEEDBACK, tf2);
        const bound = gl.getParameter(gl.TRANSFORM_FEEDBACK_BINDING) === tf2;
        gl.deleteTransformFeedback(tf2);
        gl.deleteBuffer(freshBuf);
        return { init, px: Array.from(px), slotCleared, bufIdentity, bound, err: e() };
        """)
        XCTAssertEqual(
            afterReinstall,
            #"{"init":[null,false,false,false,null],"px":[255,0,0,255],"slotCleared":[1282,false],"bufIdentity":true,"bound":true,"err":0}"#
        )
    }

    func testSimultaneousTFBufferUseRejectedEvenWhenInactive() throws {
        try makeGL(.webgl2)
        let got = json("""
        function compile(type, src) {
          const s = gl.createShader(type);
          gl.shaderSource(s, src);
          gl.compileShader(s);
          return s;
        }
        const vs = compile(gl.VERTEX_SHADER, `#version 300 es
          layout(location = 0) in vec2 aPos;
          void main() { gl_Position = vec4(aPos, 0.0, 1.0); }
        `);
        const fs = compile(gl.FRAGMENT_SHADER, `#version 300 es
          precision mediump float;
          out vec4 o;
          void main() { o = vec4(0.0, 1.0, 0.0, 1.0); }
        `);
        const prog = gl.createProgram();
        gl.attachShader(prog, vs); gl.attachShader(prog, fs);
        gl.linkProgram(prog);
        gl.useProgram(prog);

        const buf = gl.createBuffer();
        gl.bindBuffer(gl.ARRAY_BUFFER, buf);
        gl.bufferData(gl.ARRAY_BUFFER, new Float32Array([-1, -1, 3, -1, -1, 3]), gl.STATIC_DRAW);
        gl.enableVertexAttribArray(0);
        gl.vertexAttribPointer(0, 2, gl.FLOAT, false, 0, 0);

        const idxBuf = gl.createBuffer();
        gl.bindBuffer(gl.ELEMENT_ARRAY_BUFFER, idxBuf);
        gl.bufferData(gl.ELEMENT_ARRAY_BUFFER, new Uint16Array([0, 1, 2]), gl.STATIC_DRAW);

        // Bind `buf` to indexed TF slot 0 while TF stays INACTIVE.
        gl.bindBufferBase(gl.TRANSFORM_FEEDBACK_BUFFER, 0, buf);
        const tfBufIdentity = gl.getParameter(gl.TRANSFORM_FEEDBACK_BUFFER_BINDING) === buf;

        // 1) Vertex input conflict: both batched drawArrays and direct drawArrays must raise INVALID_OPERATION.
        gl.drawArrays(gl.TRIANGLES, 0, 3);
        const batchedDrawErr = e();
        const directDraw = Object.getPrototypeOf(gl).drawArrays;
        directDraw.call(gl, gl.TRIANGLES, 0, 3);
        const directDrawErr = e();

        // 2) Pixel-pack PBO conflict: readPixels into `buf` must raise INVALID_OPERATION.
        gl.bindBuffer(gl.PIXEL_PACK_BUFFER, buf);
        gl.readPixels(0, 0, 1, 1, gl.RGBA, gl.UNSIGNED_BYTE, 0);
        const packErr = e();
        gl.bindBuffer(gl.PIXEL_PACK_BUFFER, null);

        // 3) Copy-read conflict: getBufferSubData(COPY_READ_BUFFER) on `buf` must raise INVALID_OPERATION without writing.
        const probe = new Float32Array([9, 9]);
        gl.bindBuffer(gl.COPY_READ_BUFFER, buf);
        gl.getBufferSubData(gl.COPY_READ_BUFFER, 0, probe);
        const copyReadErr = [e(), Array.from(probe)];

        // 4) bufferData / bufferSubData on ARRAY_BUFFER while `buf` is bound to indexed TF slot 0 must raise INVALID_OPERATION.
        gl.bufferData(gl.ARRAY_BUFFER, 64, gl.STATIC_DRAW);
        const bufDataSizeErr = e();
        gl.bufferData(gl.ARRAY_BUFFER, new Float32Array([5, 5, 5, 5, 5, 5]), gl.STATIC_DRAW);
        const bufDataViewErr = e();
        gl.bufferSubData(gl.ARRAY_BUFFER, 0, new Float32Array([7, 7]));
        const bufSubDataErr = e();

        // 5) PIXEL_UNPACK_BUFFER uncompressed & compressed texture uploads from `buf` must raise INVALID_OPERATION.
        const tex = gl.createTexture();
        gl.bindTexture(gl.TEXTURE_2D, tex);
        gl.bindBuffer(gl.PIXEL_UNPACK_BUFFER, buf);
        gl.texImage2D(gl.TEXTURE_2D, 0, gl.RGBA, 1, 1, 0, gl.RGBA, gl.UNSIGNED_BYTE, 0);
        const pboTexErr = e();
        const etcExt = gl.getExtension('WEBGL_compressed_texture_etc');
        let pboCompErr = 1282;
        if (etcExt) {
          gl.compressedTexImage2D(gl.TEXTURE_2D, 0, etcExt.COMPRESSED_RGB8_ETC2, 4, 4, 0, 8, 0);
          pboCompErr = e();
        }
        gl.bindBuffer(gl.PIXEL_UNPACK_BUFFER, null);

        // 6) Element-array buffer cannot be bound to TRANSFORM_FEEDBACK_BUFFER (rejected at bindBufferBase, preserving binding).
        gl.bindBufferBase(gl.TRANSFORM_FEEDBACK_BUFFER, 0, idxBuf);
        const elemBindBaseErr = [e(), gl.getParameter(gl.TRANSFORM_FEEDBACK_BUFFER_BINDING) === buf];
        gl.bindBuffer(gl.ELEMENT_ARRAY_BUFFER, buf);
        const nonElemToElemErr = e();

        // Unbind indexed TF slot 0: all operations now succeed cleanly and `buf` retains its original vertex data.
        gl.bindBufferBase(gl.TRANSFORM_FEEDBACK_BUFFER, 0, null);
        gl.drawArrays(gl.TRIANGLES, 0, 3);
        gl.drawElements(gl.TRIANGLES, 3, gl.UNSIGNED_SHORT, 0);
        gl.bindBuffer(gl.PIXEL_PACK_BUFFER, buf);
        gl.readPixels(0, 0, 1, 1, gl.RGBA, gl.UNSIGNED_BYTE, 0);
        gl.bindBuffer(gl.PIXEL_PACK_BUFFER, null);
        gl.getBufferSubData(gl.COPY_READ_BUFFER, 0, probe);
        gl.bufferSubData(gl.ARRAY_BUFFER, 0, new Float32Array([-1, -1]));
        gl.bindBuffer(gl.PIXEL_UNPACK_BUFFER, buf);
        gl.texImage2D(gl.TEXTURE_2D, 0, gl.RGBA, 1, 1, 0, gl.RGBA, gl.UNSIGNED_BYTE, 0);
        gl.bindBuffer(gl.PIXEL_UNPACK_BUFFER, null);
        const afterUnbindErr = e();

        return {
          tfBufIdentity, batchedDrawErr, directDrawErr, packErr, copyReadErr,
          bufDataSizeErr, bufDataViewErr, bufSubDataErr, pboTexErr, pboCompErr,
          elemBindBaseErr, nonElemToElemErr, afterUnbindErr,
        };
        """)
        XCTAssertEqual(
            got,
            #"{"tfBufIdentity":true,"batchedDrawErr":1282,"directDrawErr":1282,"packErr":1282,"copyReadErr":[1282,[9,9]],"bufDataSizeErr":1282,"bufDataViewErr":1282,"bufSubDataErr":1282,"pboTexErr":1282,"pboCompErr":1282,"elemBindBaseErr":[1282,true],"nonElemToElemErr":1282,"afterUnbindErr":0}"#
        )
    }

    func testCollectedPausedUnboundTFDoesNotBlockReadback() throws {
        try makeGL(.webgl2)
        let setup = json("""
        function compile(type, src) {
          const s = gl.createShader(type);
          gl.shaderSource(s, src);
          gl.compileShader(s);
          return s;
        }
        const vs = compile(gl.VERTEX_SHADER, `#version 300 es
          out float vOut;
          void main() { vOut = float(gl_VertexID) + 3.0; gl_Position = vec4(0.0); }
        `);
        const fs = compile(gl.FRAGMENT_SHADER, `#version 300 es
          precision mediump float;
          out vec4 o;
          void main() { o = vec4(1.0); }
        `);
        const p = gl.createProgram();
        gl.attachShader(p, vs); gl.attachShader(p, fs);
        gl.transformFeedbackVaryings(p, ['vOut'], gl.INTERLEAVED_ATTRIBS);
        gl.linkProgram(p);
        gl.useProgram(p);
        gl.enable(gl.RASTERIZER_DISCARD);

        const buf1 = gl.createBuffer();
        gl.bindBuffer(gl.TRANSFORM_FEEDBACK_BUFFER, buf1);
        gl.bufferData(gl.TRANSFORM_FEEDBACK_BUFFER, new Float32Array([11, 22, 33, 44]), gl.STATIC_READ);
        gl.bindBuffer(gl.TRANSFORM_FEEDBACK_BUFFER, null);
        globalThis.__orphanReadBuf = buf1;

        globalThis.__orphanTFRef = (function () {
          const tf = gl.createTransformFeedback();
          gl.bindTransformFeedback(gl.TRANSFORM_FEEDBACK, tf);
          gl.bindBufferBase(gl.TRANSFORM_FEEDBACK_BUFFER, 0, buf1);
          gl.beginTransformFeedback(gl.POINTS);
          gl.pauseTransformFeedback();
          gl.bindTransformFeedback(gl.TRANSFORM_FEEDBACK, null);
          return new WeakRef(tf);
        })();
        return e();
        """)
        XCTAssertEqual(setup, "0")

        for _ in 0..<16 {
            autoreleasepool {
                ctx.evaluateScript("(() => { var a = []; for (let i = 0; i < 50000; i++) a.push({ i }); a = null; })()")
            }
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.02))
            JSGarbageCollect(ctx.jsGlobalContextRef)
            if ctx.evaluateScript("globalThis.__orphanTFRef.deref() === undefined")?.toBool() == true {
                break
            }
        }

        let after = json("""
        const collected = globalThis.__orphanTFRef.deref() === undefined;
        const out = new Float32Array(4);
        gl.bindBuffer(gl.TRANSFORM_FEEDBACK_BUFFER, globalThis.__orphanReadBuf);
        gl.getBufferSubData(gl.TRANSFORM_FEEDBACK_BUFFER, 0, out);
        return { collected, out: Array.from(out), err: e() };
        """)
        XCTAssertEqual(after, #"{"collected":true,"out":[11,22,33,44],"err":0}"#)
    }

    func testActiveTransformFeedbackUnpollutedAcrossHUDComposite() throws {
        try makeGL(.webgl2, compositeHUD: true)
        try XCTSkipIf(!surface.compositesHUD, "HUD compositing unavailable here")

        let began = json("""
        function compile(type, src) {
          const s = gl.createShader(type);
          gl.shaderSource(s, src);
          gl.compileShader(s);
          return s;
        }
        const vs = compile(gl.VERTEX_SHADER, `#version 300 es
          out float vOut;
          void main() { vOut = float(gl_VertexID) + 42.0; gl_Position = vec4(0.0); }
        `);
        const fs = compile(gl.FRAGMENT_SHADER, `#version 300 es
          precision mediump float;
          out vec4 o;
          void main() { o = vec4(1.0); }
        `);
        const p = gl.createProgram();
        gl.attachShader(p, vs); gl.attachShader(p, fs);
        gl.transformFeedbackVaryings(p, ['vOut'], gl.INTERLEAVED_ATTRIBS);
        gl.linkProgram(p);
        const tf = gl.createTransformFeedback();
        const b = gl.createBuffer();
        gl.bindBuffer(gl.TRANSFORM_FEEDBACK_BUFFER, b);
        gl.bufferData(gl.TRANSFORM_FEEDBACK_BUFFER, 16, gl.STATIC_READ);
        gl.bindBuffer(gl.TRANSFORM_FEEDBACK_BUFFER, null);
        gl.bindTransformFeedback(gl.TRANSFORM_FEEDBACK, tf);
        gl.bindBufferBase(gl.TRANSFORM_FEEDBACK_BUFFER, 0, b);
        gl.useProgram(p);
        gl.enable(gl.RASTERIZER_DISCARD);
        gl.beginTransformFeedback(gl.POINTS);
        globalThis.__hudTf = tf;
        globalThis.__hudBuf = b;
        return [gl.getParameter(gl.TRANSFORM_FEEDBACK_ACTIVE), e()];
        """)
        XCTAssertEqual(began, "[true,0]")

        // Present a non-blank HUD frame while transform feedback is active: compositor must fall back to layer.
        var pixels = [UInt8](repeating: 255, count: 4 * 4 * 4)
        let composited = pixels.withUnsafeBufferPointer { buf -> Bool in
            let frame = CouchOverlayFrame(
                bytes: buf.baseAddress!, width: 4, height: 4, rowBytes: 16,
                changed: [CouchOverlayRect(x: 0, y: 0, width: 4, height: 4)],
                reallocate: true, isBlank: false, target: 0,
                damagePixels: 16, damageTilePixels: 16, surface: nil
            )
            return surface.present(overlay: frame)
        }
        XCTAssertFalse(composited, "HUD compositor must fall back to layer while transform feedback is active")

        let captured = json("""
        gl.drawArrays(gl.POINTS, 0, 1);
        gl.endTransformFeedback();
        gl.disable(gl.RASTERIZER_DISCARD);
        gl.finish();
        gl.bindBufferBase(gl.TRANSFORM_FEEDBACK_BUFFER, 0, null);
        gl.bindTransformFeedback(gl.TRANSFORM_FEEDBACK, null);
        gl.bindBuffer(gl.COPY_READ_BUFFER, globalThis.__hudBuf);
        const out = new Float32Array(2);
        gl.getBufferSubData(gl.COPY_READ_BUFFER, 0, out);
        gl.deleteTransformFeedback(globalThis.__hudTf);
        return { out: Array.from(out), err: e() };
        """)
        XCTAssertEqual(captured, #"{"out":[42,0],"err":0}"#)
    }
}
#endif
