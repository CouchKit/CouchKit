import XCTest
import CouchGLShim
@testable import CouchKit3D

final class CouchGLQuerySurfaceTests: XCTestCase {
    private func methodNames(version: Int32) -> [String] {
        var names: [String] = []
        guard var cursor = couch_gl_method_names(version) else { return names }
        while let c = cursor.pointee {
            names.append(String(cString: c))
            cursor = cursor.advanced(by: 1)
        }
        return names
    }

    func testQueryMethodsOnlyOnWebGL2() {
        let gl1 = Set(methodNames(version: 1))
        let gl2 = Set(methodNames(version: 2))
        let queries = [
            "createQuery", "deleteQuery", "isQuery", "beginQuery",
            "endQuery", "getQuery", "getQueryParameter",
        ]
        for name in queries {
            XCTAssertFalse(gl1.contains(name), "WebGL 1 must not expose \(name)")
            XCTAssertTrue(gl2.contains(name), "WebGL 2 missing \(name)")
        }
    }
}

#if canImport(UIKit) && canImport(CanvasNative)
@testable import CouchKit
import JavaScriptCore
import UIKit

/// Spec-conformance tests for WebGL 2 query objects (COUCHK-79 PR3).
@MainActor
final class CouchGLQueryTests: XCTestCase {
    private var surface: Couch3DSurface!
    private var host: UIView!
    private var ctx: JSContext!
    private var exceptions: [String] = []

    override func tearDown() {
        surface = nil; host = nil; ctx = nil; exceptions = []
        super.tearDown()
    }

    private func makeGL(_ version: Couch3DSurfaceConfig.Version) throws {
        surface = Couch3DSurface(config: Couch3DSurfaceConfig(version: version, antialias: false))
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

    func testQueryLifecycleOcclusionMutualExclusionAndActiveDelete() throws {
        try makeGL(.webgl2)
        let got = json("""
        const q1 = gl.createQuery();
        const q2 = gl.createQuery();
        const qTF = gl.createQuery();
        const isInst = q1 instanceof WebGLQuery;
        // ES 3.0.6 §6.1.7: isQuery is false until beginQuery has been called.
        const beforeBegin = [
          gl.isQuery(q1),
          gl.getQuery(gl.ANY_SAMPLES_PASSED, gl.CURRENT_QUERY),
          gl.getQuery(gl.ANY_SAMPLES_PASSED_CONSERVATIVE, gl.CURRENT_QUERY),
          gl.getQuery(gl.TRANSFORM_FEEDBACK_PRIMITIVES_WRITTEN, gl.CURRENT_QUERY),
          e(),
        ];

        // Querying before ever beginning raises INVALID_OPERATION + null.
        const neverBegun = [gl.getQueryParameter(q1, gl.QUERY_RESULT_AVAILABLE), e()];

        // Begin occlusion query on ANY_SAMPLES_PASSED.
        gl.beginQuery(gl.ANY_SAMPLES_PASSED, q1);
        const whileActive = [
          gl.isQuery(q1),
          gl.getQuery(gl.ANY_SAMPLES_PASSED, gl.CURRENT_QUERY) === q1,
          gl.getQuery(gl.ANY_SAMPLES_PASSED_CONSERVATIVE, gl.CURRENT_QUERY),
          gl.getQuery(gl.TRANSFORM_FEEDBACK_PRIMITIVES_WRITTEN, gl.CURRENT_QUERY),
          e(),
        ];

        // Occlusion targets are mutually exclusive, and querying an active query raises INVALID_OPERATION.
        gl.beginQuery(gl.ANY_SAMPLES_PASSED_CONSERVATIVE, q2);
        const mutualExclErr = e();
        const activeParamErr = [gl.getQueryParameter(q1, gl.QUERY_RESULT_AVAILABLE), e()];
        // Ending the wrong occlusion target raises INVALID_OPERATION and leaves q1 active.
        gl.endQuery(gl.ANY_SAMPLES_PASSED_CONSERVATIVE);
        const wrongEndErr = e();
        const stillActive = gl.getQuery(gl.ANY_SAMPLES_PASSED, gl.CURRENT_QUERY) === q1;

        // TF primitives written target is independent and may be active simultaneously.
        gl.beginQuery(gl.TRANSFORM_FEEDBACK_PRIMITIVES_WRITTEN, qTF);
        const tfSimultaneous = [
          gl.getQuery(gl.TRANSFORM_FEEDBACK_PRIMITIVES_WRITTEN, gl.CURRENT_QUERY) === qTF,
          gl.getQuery(gl.ANY_SAMPLES_PASSED, gl.CURRENT_QUERY) === q1,
          e(),
        ];
        gl.endQuery(gl.TRANSFORM_FEEDBACK_PRIMITIVES_WRITTEN);
        gl.endQuery(gl.ANY_SAMPLES_PASSED);

        const afterEnd = [
          gl.getQuery(gl.ANY_SAMPLES_PASSED, gl.CURRENT_QUERY),
          gl.getQuery(gl.TRANSFORM_FEEDBACK_PRIMITIVES_WRITTEN, gl.CURRENT_QUERY),
          e(),
        ];

        // Reusing q1 on a different target (even ANY_SAMPLES_PASSED_CONSERVATIVE) raises INVALID_OPERATION.
        gl.beginQuery(gl.ANY_SAMPLES_PASSED_CONSERVATIVE, q1);
        const rebindTargetErr = e();
        // Reusing q1 on its original target succeeds, and deleting an active query ends it so q2 can begin.
        gl.beginQuery(gl.ANY_SAMPLES_PASSED, q1);
        gl.deleteQuery(q1);
        const afterDelActive = [
          gl.isQuery(q1),
          gl.getQuery(gl.ANY_SAMPLES_PASSED, gl.CURRENT_QUERY),
          e(),
        ];
        gl.endQuery(gl.ANY_SAMPLES_PASSED);
        const endAfterDelErr = e();
        gl.beginQuery(gl.ANY_SAMPLES_PASSED_CONSERVATIVE, q2);
        const q2BegunOk = gl.getQuery(gl.ANY_SAMPLES_PASSED_CONSERVATIVE, gl.CURRENT_QUERY) === q2 && e() === 0;
        gl.endQuery(gl.ANY_SAMPLES_PASSED_CONSERVATIVE);
        // Deleting an active TF query also ends it so a fresh TF query can begin immediately.
        const qTF2 = gl.createQuery();
        gl.beginQuery(gl.TRANSFORM_FEEDBACK_PRIMITIVES_WRITTEN, qTF);
        gl.deleteQuery(qTF);
        const tfAfterDel = [
          gl.isQuery(qTF),
          gl.getQuery(gl.TRANSFORM_FEEDBACK_PRIMITIVES_WRITTEN, gl.CURRENT_QUERY),
          (gl.beginQuery(gl.TRANSFORM_FEEDBACK_PRIMITIVES_WRITTEN, qTF2),
           gl.getQuery(gl.TRANSFORM_FEEDBACK_PRIMITIVES_WRITTEN, gl.CURRENT_QUERY) === qTF2),
          (gl.endQuery(gl.TRANSFORM_FEEDBACK_PRIMITIVES_WRITTEN), e()),
        ];

        // Deleted-query misuse raises INVALID_OPERATION (and null for getQueryParameter).
        const deletedMisuse = [
          (gl.beginQuery(gl.ANY_SAMPLES_PASSED, q1), e()),
          gl.getQueryParameter(q1, gl.QUERY_RESULT_AVAILABLE), e(),
          gl.getQueryParameter(q1, gl.QUERY_RESULT), e(),
        ];

        gl.deleteQuery(q2);
        gl.deleteQuery(qTF2);
        gl.deleteQuery(q1); // double delete no-op
        gl.deleteQuery(null);

        return {
          isInst, beforeBegin, neverBegun, whileActive, mutualExclErr, activeParamErr,
          wrongEndErr, stillActive, tfSimultaneous, afterEnd, rebindTargetErr,
          afterDelActive, endAfterDelErr, q2BegunOk, tfAfterDel, deletedMisuse, finalErr: e(),
        };
        """)

        let expected = #"{"isInst":true,"beforeBegin":[false,null,null,null,0],"neverBegun":[null,1282],"whileActive":[true,true,null,null,0],"mutualExclErr":1282,"activeParamErr":[null,1282],"wrongEndErr":1282,"stillActive":true,"tfSimultaneous":[true,true,0],"afterEnd":[null,null,0],"rebindTargetErr":1282,"afterDelActive":[false,null,0],"endAfterDelErr":1282,"q2BegunOk":true,"tfAfterDel":[false,null,true,0],"deletedMisuse":[1282,null,1282,null,1282],"finalErr":0}"#
        XCTAssertEqual(got, expected)
    }

    func testOcclusionQueryRenderingVisibleVsCulled() throws {
        try makeGL(.webgl2)
        let got = json("""
        const vs = gl.createShader(gl.VERTEX_SHADER);
        gl.shaderSource(vs, `#version 300 es
          void main() {
            vec2 p = vec2((gl_VertexID == 1) ? 3.0 : -1.0, (gl_VertexID == 2) ? 3.0 : -1.0);
            gl_Position = vec4(p, 0.0, 1.0);
          }`);
        gl.compileShader(vs);
        const fs = gl.createShader(gl.FRAGMENT_SHADER);
        gl.shaderSource(fs, '#version 300 es\\nprecision mediump float; out vec4 o; void main() { o = vec4(1.0); }');
        gl.compileShader(fs);
        const prog = gl.createProgram();
        gl.attachShader(prog, vs); gl.attachShader(prog, fs); gl.linkProgram(prog);
        gl.useProgram(prog);

        const fbo = gl.createFramebuffer();
        const tex = gl.createTexture();
        gl.bindTexture(gl.TEXTURE_2D, tex);
        gl.texImage2D(gl.TEXTURE_2D, 0, gl.RGBA8, 8, 8, 0, gl.RGBA, gl.UNSIGNED_BYTE, null);
        gl.bindFramebuffer(gl.FRAMEBUFFER, fbo);
        gl.framebufferTexture2D(gl.FRAMEBUFFER, gl.COLOR_ATTACHMENT0, gl.TEXTURE_2D, tex, 0);
        gl.viewport(0, 0, 8, 8);

        // Visible draw: samples pass -> QUERY_RESULT === 1.
        const qVis = gl.createQuery();
        gl.beginQuery(gl.ANY_SAMPLES_PASSED, qVis);
        gl.drawArrays(gl.TRIANGLES, 0, 3);
        gl.endQuery(gl.ANY_SAMPLES_PASSED);

        // Culled draw (0x0 scissor): no samples pass -> QUERY_RESULT === 0.
        const qCulled = gl.createQuery();
        gl.enable(gl.SCISSOR_TEST);
        gl.scissor(0, 0, 0, 0);
        gl.beginQuery(gl.ANY_SAMPLES_PASSED, qCulled);
        gl.drawArrays(gl.TRIANGLES, 0, 3);
        gl.endQuery(gl.ANY_SAMPLES_PASSED);
        gl.disable(gl.SCISSOR_TEST);

        gl.finish();

        // WebGL 2 §3.7.12: results must remain unavailable during the same task even after gl.finish().
        const sameTask = [
          gl.getQueryParameter(qVis, gl.QUERY_RESULT_AVAILABLE),
          gl.getQueryParameter(qVis, gl.QUERY_RESULT_AVAILABLE),
          gl.getQueryParameter(qVis, gl.QUERY_RESULT),
          gl.getQueryParameter(qCulled, gl.QUERY_RESULT_AVAILABLE),
          e(),
        ];
        globalThis.__qVis = qVis;
        globalThis.__qCulled = qCulled;
        return sameTask;
        """)
        XCTAssertEqual(got, "[false,false,0,false,0]")

        // After returning to the event loop, results become available and return exact GPU outcomes.
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05))
        let nextTurn = json("""
        const availVis = gl.getQueryParameter(globalThis.__qVis, gl.QUERY_RESULT_AVAILABLE);
        const resVis = gl.getQueryParameter(globalThis.__qVis, gl.QUERY_RESULT);
        const availCulled = gl.getQueryParameter(globalThis.__qCulled, gl.QUERY_RESULT_AVAILABLE);
        const resCulled = gl.getQueryParameter(globalThis.__qCulled, gl.QUERY_RESULT);
        return {
          availTypes: [typeof availVis, typeof availCulled],
          availVals: [availVis, availCulled],
          resTypes: [typeof resVis, typeof resCulled],
          resVals: [resVis, resCulled],
          err: e(),
        };
        """)
        XCTAssertEqual(nextTurn, #"{"availTypes":["boolean","boolean"],"availVals":[true,true],"resTypes":["number","number"],"resVals":[1,0],"err":0}"#)

        // Reusing a resolved query (qVis, previously 1) with a culled draw must invalidate the cached result.
        let reusedSameTask = json("""
        gl.enable(gl.SCISSOR_TEST);
        gl.scissor(0, 0, 0, 0);
        gl.beginQuery(gl.ANY_SAMPLES_PASSED, globalThis.__qVis);
        gl.drawArrays(gl.TRIANGLES, 0, 3);
        gl.endQuery(gl.ANY_SAMPLES_PASSED);
        gl.disable(gl.SCISSOR_TEST);
        gl.finish();
        return [
          gl.getQueryParameter(globalThis.__qVis, gl.QUERY_RESULT_AVAILABLE),
          gl.getQueryParameter(globalThis.__qVis, gl.QUERY_RESULT),
          e(),
        ];
        """)
        XCTAssertEqual(reusedSameTask, "[false,0,0]")

        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05))
        let reusedNextTurn = json("""
        return [
          gl.getQueryParameter(globalThis.__qVis, gl.QUERY_RESULT_AVAILABLE),
          gl.getQueryParameter(globalThis.__qVis, gl.QUERY_RESULT),
          e(),
        ];
        """)
        XCTAssertEqual(reusedNextTurn, "[true,0,0]")
    }

    func testQueryErrorsForeignContextWebGL1AndGC() throws {
        try makeGL(.webgl2)
        let s2 = Couch3DSurface(config: Couch3DSurfaceConfig(version: .webgl2, antialias: false, globalName: "gl2"))
        let h2 = UIView(frame: CGRect(x: 0, y: 0, width: 8, height: 8))
        s2.mount(in: h2); s2.install(into: ctx)
        let s1 = Couch3DSurface(config: Couch3DSurfaceConfig(version: .webgl1, antialias: false, globalName: "gl1"))
        let h1 = UIView(frame: CGRect(x: 0, y: 0, width: 8, height: 8))
        s1.mount(in: h1); s1.install(into: ctx)
        defer { _ = (s2, h2, s1, h1) }

        let setup = json("""
        const fQ = gl2.createQuery();
        gl2.beginQuery(gl2.ANY_SAMPLES_PASSED, fQ);
        gl2.endQuery(gl2.ANY_SAMPLES_PASSED);
        const foreign = [
          gl.isQuery(fQ), e(),
          (gl.beginQuery(gl.ANY_SAMPLES_PASSED, fQ), e()),
          gl.getQueryParameter(fQ, gl.QUERY_RESULT_AVAILABLE), e(),
          (gl.deleteQuery(fQ), e()),
        ];

        const q = gl.createQuery();
        const badEnums = [
          (gl.beginQuery(0x9999, q), e()),
          (gl.endQuery(0x9999), e()),
          gl.getQuery(0x9999, gl.CURRENT_QUERY), e(),
          gl.getQuery(gl.ANY_SAMPLES_PASSED, 0x8864), e(), // QUERY_COUNTER_BITS invalid in WebGL 2
          gl.getQueryParameter(q, 0x9999), e(),
        ];

        const types = [
          thrown(() => gl.deleteQuery()),
          thrown(() => gl.deleteQuery({})),
          thrown(() => gl.isQuery()),
          thrown(() => gl.isQuery(gl.createBuffer())),
          thrown(() => gl.beginQuery(gl.ANY_SAMPLES_PASSED)),
          thrown(() => gl.beginQuery(gl.ANY_SAMPLES_PASSED, null)),
          thrown(() => gl.endQuery()),
          thrown(() => gl.getQuery(gl.ANY_SAMPLES_PASSED)),
          thrown(() => gl.getQueryParameter(null, gl.QUERY_RESULT)),
          thrown(() => WebGL2RenderingContext.prototype.createQuery.call(gl1)),
          thrown(() => WebGL2RenderingContext.prototype.isQuery.call(gl1, null)),
        ];

        // Begin an anonymous tagged query alongside 64 unbound WeakRef controls; active query survives GC while
        // unbound inactive queries are collected and reaped.
        (() => {
          const anon = gl.createQuery();
          anon._tag = 'gc-query';
          gl.beginQuery(gl.ANY_SAMPLES_PASSED, anon);
          const refs = [];
          for (let i = 0; i < 64; i++) refs.push(new WeakRef(gl.createQuery()));
          globalThis.__unboundQueryRefs = refs;
        })();

        return { foreign, badEnums, types, webgl1Absent: !('createQuery' in gl1) };
        """)

        let expectedSetup = #"{"foreign":[false,0,1282,null,1282,1282],"badEnums":[1280,1280,null,1280,null,1280,null,1280],"types":["TypeError","TypeError","TypeError","TypeError","TypeError","TypeError","TypeError","TypeError","TypeError","TypeError","TypeError"],"webgl1Absent":true}"#
        XCTAssertEqual(setup, expectedSetup)

        for _ in 0..<3 {
            autoreleasepool {
                _ = ctx.evaluateScript("var a = []; for (let i = 0; i < 50000; i++) a.push({ i }); a = null;")
            }
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05))
            JSGarbageCollect(ctx.jsGlobalContextRef)
        }

        let afterGC = json("""
        const cur = gl.getQuery(gl.ANY_SAMPLES_PASSED, gl.CURRENT_QUERY);
        const collected = globalThis.__unboundQueryRefs.filter((r) => r.deref() === undefined).length;
        gl.endQuery(gl.ANY_SAMPLES_PASSED);
        return { isInst: cur instanceof WebGLQuery, tag: cur ? cur._tag : null, anyUnboundCollected: collected > 0, err: e() };
        """)
        XCTAssertEqual(afterGC, #"{"isInst":true,"tag":"gc-query","anyUnboundCollected":true,"err":0}"#)
    }

    func testQueryLoseAndRestoreContextWhileActive() throws {
        try makeGL(.webgl2)
        let got = json("""
        const q = gl.createQuery();
        const qTF = gl.createQuery();
        gl.beginQuery(gl.ANY_SAMPLES_PASSED, q);
        gl.beginQuery(gl.TRANSFORM_FEEDBACK_PRIMITIVES_WRITTEN, qTF);
        const ext = gl.getExtension('WEBGL_lose_context');
        let lostFired = false, restoredFired = false;
        gl.canvas.addEventListener('webglcontextlost', (ev) => { lostFired = true; ev.preventDefault(); });
        gl.canvas.addEventListener('webglcontextrestored', () => { restoredFired = true; });
        ext.loseContext();
        globalThis.__lostState = {
          isQ: gl.isQuery(q),
          isQTF: gl.isQuery(qTF),
          create: gl.createQuery(),
          cur: gl.getQuery(gl.ANY_SAMPLES_PASSED, gl.CURRENT_QUERY),
          curTF: gl.getQuery(gl.TRANSFORM_FEEDBACK_PRIMITIVES_WRITTEN, gl.CURRENT_QUERY),
          param: gl.getQueryParameter(q, gl.QUERY_RESULT_AVAILABLE),
        };
        globalThis.__ext = ext;
        globalThis.__oldQ = q;
        globalThis.__oldQTF = qTF;
        globalThis.__flags = () => ({ lostFired, restoredFired });
        return true;
        """)
        XCTAssertEqual(got, "true")

        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05))
        _ = ctx.evaluateScript("globalThis.__ext.restoreContext()")
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05))

        let restored = json("""
        const flags = globalThis.__flags();
        const curAfterRestore = [
          gl.getQuery(gl.ANY_SAMPLES_PASSED, gl.CURRENT_QUERY),
          gl.getQuery(gl.TRANSFORM_FEEDBACK_PRIMITIVES_WRITTEN, gl.CURRENT_QUERY),
        ];
        const oldStillDead = [gl.isQuery(globalThis.__oldQ), gl.isQuery(globalThis.__oldQTF)];
        const fresh = gl.createQuery();
        const freshTF = gl.createQuery();
        gl.beginQuery(gl.ANY_SAMPLES_PASSED, fresh);
        gl.beginQuery(gl.TRANSFORM_FEEDBACK_PRIMITIVES_WRITTEN, freshTF);
        const freshActive = [
          gl.getQuery(gl.ANY_SAMPLES_PASSED, gl.CURRENT_QUERY) === fresh,
          gl.getQuery(gl.TRANSFORM_FEEDBACK_PRIMITIVES_WRITTEN, gl.CURRENT_QUERY) === freshTF,
        ];
        gl.endQuery(gl.ANY_SAMPLES_PASSED);
        gl.endQuery(gl.TRANSFORM_FEEDBACK_PRIMITIVES_WRITTEN);
        return { lost: globalThis.__lostState, flags, curAfterRestore, oldStillDead, freshActive, err: e() };
        """)
        XCTAssertEqual(restored, #"{"lost":{"isQ":false,"isQTF":false,"create":null,"cur":null,"curTF":null,"param":null},"flags":{"lostFired":true,"restoredFired":true},"curAfterRestore":[null,null],"oldStillDead":[false,false],"freshActive":[true,true],"err":0}"#)
    }

    func testSurfaceReinstallEndsActiveNativeQueries() throws {
        try makeGL(.webgl2)
        let started = json("""
        const q1 = gl.createQuery();
        const qTF1 = gl.createQuery();
        gl.beginQuery(gl.ANY_SAMPLES_PASSED, q1);
        gl.beginQuery(gl.TRANSFORM_FEEDBACK_PRIMITIVES_WRITTEN, qTF1);
        return e();
        """)
        XCTAssertEqual(started, "0")

        // Reinstall the same native surface into a brand new JSContext without ending the prior queries.
        let ctx2 = JSContext()!
        ctx2.exceptionHandler = { [weak self] _, exc in self?.exceptions.append(exc?.toString() ?? "unknown") }
        surface.install(into: ctx2)
        ctx = ctx2

        let afterReinstall = json("""
        const init = [
          gl.getQuery(gl.ANY_SAMPLES_PASSED, gl.CURRENT_QUERY),
          gl.getQuery(gl.TRANSFORM_FEEDBACK_PRIMITIVES_WRITTEN, gl.CURRENT_QUERY),
        ];
        const q2 = gl.createQuery();
        const qTF2 = gl.createQuery();
        gl.beginQuery(gl.ANY_SAMPLES_PASSED, q2);
        gl.beginQuery(gl.TRANSFORM_FEEDBACK_PRIMITIVES_WRITTEN, qTF2);
        const active = [
          gl.getQuery(gl.ANY_SAMPLES_PASSED, gl.CURRENT_QUERY) === q2,
          gl.getQuery(gl.TRANSFORM_FEEDBACK_PRIMITIVES_WRITTEN, gl.CURRENT_QUERY) === qTF2,
        ];
        gl.endQuery(gl.ANY_SAMPLES_PASSED);
        gl.endQuery(gl.TRANSFORM_FEEDBACK_PRIMITIVES_WRITTEN);
        return { init, active, err: e() };
        """)
        XCTAssertEqual(afterReinstall, #"{"init":[null,null],"active":[true,true],"err":0}"#)
    }

    func testEmptyOcclusionQueryUnpollutedAcrossHUDComposite() throws {
        surface = Couch3DSurface(config: Couch3DSurfaceConfig(version: .webgl2, antialias: false, compositeHUD: true))
        host = UIView(frame: CGRect(x: 0, y: 0, width: 16, height: 16))
        surface.mount(in: host)
        ctx = JSContext()!
        ctx.exceptionHandler = { [weak self] _, exc in self?.exceptions.append(exc?.toString() ?? "unknown") }
        surface.install(into: ctx)
        try XCTSkipIf(surface.activeVersion != .webgl2 || !surface.compositesHUD, "HUD compositing unavailable here")

        let began = json("""
        globalThis.__qHud = gl.createQuery();
        gl.beginQuery(gl.ANY_SAMPLES_PASSED, globalThis.__qHud);
        return e();
        """)
        XCTAssertEqual(began, "0")

        // Present a non-blank HUD frame while the empty occlusion query is active: compositor must fall back to layer.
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
        XCTAssertFalse(composited, "HUD compositor must fall back to layer while an occlusion query is active")

        let ended = json("""
        gl.endQuery(gl.ANY_SAMPLES_PASSED);
        gl.finish();
        return e();
        """)
        XCTAssertEqual(ended, "0")

        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05))
        let result = json("""
        return [
          gl.getQueryParameter(globalThis.__qHud, gl.QUERY_RESULT_AVAILABLE),
          gl.getQueryParameter(globalThis.__qHud, gl.QUERY_RESULT),
          e(),
        ];
        """)
        XCTAssertEqual(result, "[true,0,0]")
    }
}
#endif
