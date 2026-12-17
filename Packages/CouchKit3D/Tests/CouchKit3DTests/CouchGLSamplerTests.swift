import XCTest
import CouchGLShim
@testable import CouchKit3D

final class CouchGLSamplerSurfaceTests: XCTestCase {
    private func methodNames(version: Int32) -> [String] {
        var names: [String] = []
        guard var cursor = couch_gl_method_names(version) else { return names }
        while let c = cursor.pointee {
            names.append(String(cString: c))
            cursor = cursor.advanced(by: 1)
        }
        return names
    }

    func testSamplerMethodsOnlyOnWebGL2() {
        let gl1 = Set(methodNames(version: 1))
        let gl2 = Set(methodNames(version: 2))
        let samplers = [
            "createSampler", "deleteSampler", "isSampler", "bindSampler",
            "samplerParameteri", "samplerParameterf", "getSamplerParameter",
        ]
        for name in samplers {
            XCTAssertFalse(gl1.contains(name), "WebGL 1 must not expose \(name)")
            XCTAssertTrue(gl2.contains(name), "WebGL 2 missing \(name)")
        }
    }
}

#if canImport(UIKit) && canImport(CanvasNative)
import JavaScriptCore
import UIKit

/// Spec-conformance tests for WebGL 2 sampler objects (COUCHK-79 PR2).
@MainActor
final class CouchGLSamplerTests: XCTestCase {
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
        let gcBlock: @convention(block) () -> Void = { [weak self] in
            guard let ref = self?.ctx.jsGlobalContextRef else { return }
            JSGarbageCollect(ref)
        }
        ctx.setObject(gcBlock, forKeyedSubscript: "__gc" as NSString)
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

    func testSamplerLifecycleBindingAndParameters() throws {
        try makeGL(.webgl2)
        let got = json("""
        const s = gl.createSampler();
        const isInst = s instanceof WebGLSampler;
        const isValidInit = gl.isSampler(s);

        const defaults = [
          gl.getSamplerParameter(s, gl.TEXTURE_MIN_FILTER) === gl.NEAREST_MIPMAP_LINEAR,
          gl.getSamplerParameter(s, gl.TEXTURE_MAG_FILTER) === gl.LINEAR,
          gl.getSamplerParameter(s, gl.TEXTURE_WRAP_S) === gl.REPEAT,
          gl.getSamplerParameter(s, gl.TEXTURE_WRAP_T) === gl.REPEAT,
          gl.getSamplerParameter(s, gl.TEXTURE_WRAP_R) === gl.REPEAT,
          gl.getSamplerParameter(s, gl.TEXTURE_MIN_LOD) === -1000,
          gl.getSamplerParameter(s, gl.TEXTURE_MAX_LOD) === 1000,
          gl.getSamplerParameter(s, gl.TEXTURE_COMPARE_MODE) === gl.NONE,
          gl.getSamplerParameter(s, gl.TEXTURE_COMPARE_FUNC) === gl.LEQUAL,
        ];

        gl.samplerParameteri(s, gl.TEXTURE_MIN_FILTER, gl.LINEAR);
        gl.samplerParameteri(s, gl.TEXTURE_MAG_FILTER, gl.NEAREST);
        gl.samplerParameteri(s, gl.TEXTURE_WRAP_S, gl.CLAMP_TO_EDGE);
        gl.samplerParameteri(s, gl.TEXTURE_WRAP_T, gl.MIRRORED_REPEAT);
        gl.samplerParameteri(s, gl.TEXTURE_WRAP_R, gl.CLAMP_TO_EDGE);
        gl.samplerParameterf(s, gl.TEXTURE_MIN_LOD, -2.5);
        gl.samplerParameterf(s, gl.TEXTURE_MAX_LOD, 5.25);
        gl.samplerParameteri(s, gl.TEXTURE_COMPARE_MODE, gl.COMPARE_REF_TO_TEXTURE);
        gl.samplerParameteri(s, gl.TEXTURE_COMPARE_FUNC, gl.GREATER);

        const updated = [
          gl.getSamplerParameter(s, gl.TEXTURE_MIN_FILTER) === gl.LINEAR,
          gl.getSamplerParameter(s, gl.TEXTURE_MAG_FILTER) === gl.NEAREST,
          gl.getSamplerParameter(s, gl.TEXTURE_WRAP_S) === gl.CLAMP_TO_EDGE,
          gl.getSamplerParameter(s, gl.TEXTURE_WRAP_T) === gl.MIRRORED_REPEAT,
          gl.getSamplerParameter(s, gl.TEXTURE_WRAP_R) === gl.CLAMP_TO_EDGE,
          gl.getSamplerParameter(s, gl.TEXTURE_MIN_LOD) === -2.5,
          gl.getSamplerParameter(s, gl.TEXTURE_MAX_LOD) === 5.25,
          gl.getSamplerParameter(s, gl.TEXTURE_COMPARE_MODE) === gl.COMPARE_REF_TO_TEXTURE,
          gl.getSamplerParameter(s, gl.TEXTURE_COMPARE_FUNC) === gl.GREATER,
        ];

        const initBinding = gl.getParameter(gl.SAMPLER_BINDING);
        gl.bindSampler(0, s);
        gl.bindSampler(2, s);
        gl.activeTexture(gl.TEXTURE0);
        const u0 = gl.getParameter(gl.SAMPLER_BINDING) === s;
        gl.activeTexture(gl.TEXTURE1);
        const u1 = gl.getParameter(gl.SAMPLER_BINDING);
        gl.activeTexture(gl.TEXTURE2);
        const u2 = gl.getParameter(gl.SAMPLER_BINDING) === s;

        gl.bindSampler(0, null);
        gl.activeTexture(gl.TEXTURE0);
        const u0AfterUnbind = gl.getParameter(gl.SAMPLER_BINDING);
        gl.activeTexture(gl.TEXTURE2);
        const u2StillBound = gl.getParameter(gl.SAMPLER_BINDING) === s;

        gl.deleteSampler(s);
        const afterDel = [
          gl.isSampler(s),
          gl.getParameter(gl.SAMPLER_BINDING),
          (gl.deleteSampler(s), gl.deleteSampler(null), e()),
        ];

        return { isInst, isValidInit, defaults, updated, initBinding, u0, u1, u2, u0AfterUnbind, u2StillBound, afterDel };
        """)

        let expected = #"{"isInst":true,"isValidInit":true,"defaults":[true,true,true,true,true,true,true,true,true],"updated":[true,true,true,true,true,true,true,true,true],"initBinding":null,"u0":true,"u1":null,"u2":true,"u0AfterUnbind":null,"u2StillBound":true,"afterDel":[false,null,0]}"#
        XCTAssertEqual(got, expected)
    }

    func testSamplerRenderingOverridesTextureFiltering() throws {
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
        gl.shaderSource(fs, `#version 300 es
          precision mediump float;
          uniform sampler2D uTex;
          out vec4 o;
          void main() { o = texture(uTex, vec2(0.5, 0.5)); }`);
        gl.compileShader(fs);
        const prog = gl.createProgram();
        gl.attachShader(prog, vs); gl.attachShader(prog, fs);
        gl.linkProgram(prog);
        gl.useProgram(prog);
        gl.uniform1i(gl.getUniformLocation(prog, 'uTex'), 0);

        const tex = gl.createTexture();
        gl.activeTexture(gl.TEXTURE0);
        gl.bindTexture(gl.TEXTURE_2D, tex);
        gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_MIN_FILTER, gl.NEAREST);
        gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_MAG_FILTER, gl.NEAREST);
        gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_WRAP_S, gl.CLAMP_TO_EDGE);
        gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_WRAP_T, gl.CLAMP_TO_EDGE);
        // Left texel = pure red, right texel = pure blue; sampling at u=0.5 blends 50/50 under LINEAR.
        gl.texImage2D(gl.TEXTURE_2D, 0, gl.RGBA8, 2, 1, 0, gl.RGBA, gl.UNSIGNED_BYTE,
                      new Uint8Array([255, 0, 0, 255, 0, 0, 255, 255]));

        const fbo = gl.createFramebuffer();
        const rt = gl.createTexture();
        gl.bindTexture(gl.TEXTURE_2D, rt);
        gl.texImage2D(gl.TEXTURE_2D, 0, gl.RGBA8, 4, 4, 0, gl.RGBA, gl.UNSIGNED_BYTE, null);
        gl.bindFramebuffer(gl.FRAMEBUFFER, fbo);
        gl.framebufferTexture2D(gl.FRAMEBUFFER, gl.COLOR_ATTACHMENT0, gl.TEXTURE_2D, rt, 0);
        gl.bindTexture(gl.TEXTURE_2D, tex);
        gl.viewport(0, 0, 4, 4);

        const samplePixel = () => {
          gl.drawArrays(gl.TRIANGLES, 0, 3);
          const px = new Uint8Array(4);
          gl.readPixels(1, 1, 1, 1, gl.RGBA, gl.UNSIGNED_BYTE, px);
          return Array.from(px);
        };

        const pxNearest = samplePixel();

        const samp = gl.createSampler();
        gl.samplerParameteri(samp, gl.TEXTURE_MIN_FILTER, gl.LINEAR);
        gl.samplerParameteri(samp, gl.TEXTURE_MAG_FILTER, gl.LINEAR);
        gl.samplerParameteri(samp, gl.TEXTURE_WRAP_S, gl.CLAMP_TO_EDGE);
        gl.samplerParameteri(samp, gl.TEXTURE_WRAP_T, gl.CLAMP_TO_EDGE);
        gl.bindSampler(0, samp);
        const pxLinear = samplePixel();

        gl.bindSampler(0, null);
        const pxRestored = samplePixel();

        return {
          nearestPure: (pxNearest[0] === 255 && pxNearest[2] === 0) || (pxNearest[0] === 0 && pxNearest[2] === 255),
          linearBlended: pxLinear[0] >= 120 && pxLinear[0] <= 135 && pxLinear[2] >= 120 && pxLinear[2] <= 135 && pxLinear[1] === 0,
          restoredPure: pxRestored[0] === pxNearest[0] && pxRestored[2] === pxNearest[2],
          err: e(),
        };
        """)
        XCTAssertEqual(got, #"{"nearestPure":true,"linearBlended":true,"restoredPure":true,"err":0}"#)
    }

    func testSamplerAnisotropyGating() throws {
        try makeGL(.webgl2)
        let got = json("""
        const s = gl.createSampler();
        const ANISO = 0x84FE;
        gl.samplerParameterf(s, ANISO, 4.0);
        const beforeSetErr = e();
        const beforeGet = [gl.getSamplerParameter(s, ANISO), e()];

        const ext = gl.getExtension('EXT_texture_filter_anisotropic');
        if (!ext) {
          return { supported: false, beforeSetErr, beforeGet };
        }
        const maxAniso = gl.getParameter(ext.MAX_TEXTURE_MAX_ANISOTROPY_EXT);
        gl.samplerParameterf(s, ext.TEXTURE_MAX_ANISOTROPY_EXT, 0.5);
        const lowErr = e();
        gl.samplerParameterf(s, ext.TEXTURE_MAX_ANISOTROPY_EXT, NaN);
        const nanErr = e();
        gl.samplerParameterf(s, ext.TEXTURE_MAX_ANISOTROPY_EXT, maxAniso + 100);
        const clampVal = gl.getSamplerParameter(s, ext.TEXTURE_MAX_ANISOTROPY_EXT);
        const clampErr = e();
        return {
          supported: true,
          beforeSetErr,
          beforeGet,
          lowErr,
          nanErr,
          clampOk: clampVal === maxAniso && clampErr === 0,
        };
        """)
        if got.contains(#""supported":false"#) {
            XCTAssertEqual(got, #"{"supported":false,"beforeSetErr":1280,"beforeGet":[null,1280]}"#)
        } else {
            XCTAssertEqual(got, #"{"supported":true,"beforeSetErr":1280,"beforeGet":[null,1280],"lowErr":1281,"nanErr":1281,"clampOk":true}"#)
        }
    }

    func testSamplerErrorsForeignContextWebGL1AndGC() throws {
        try makeGL(.webgl2)
        let s2 = Couch3DSurface(config: Couch3DSurfaceConfig(version: .webgl2, antialias: false, globalName: "gl2"))
        let h2 = UIView(frame: CGRect(x: 0, y: 0, width: 8, height: 8))
        s2.mount(in: h2); s2.install(into: ctx)
        let s1 = Couch3DSurface(config: Couch3DSurfaceConfig(version: .webgl1, antialias: false, globalName: "gl1"))
        let h1 = UIView(frame: CGRect(x: 0, y: 0, width: 8, height: 8))
        s1.mount(in: h1); s1.install(into: ctx)
        defer { _ = (s2, h2, s1, h1) }

        let setup = json("""
        const keep = gl.createSampler();
        gl.bindSampler(0, keep);

        const fSamp = gl2.createSampler();
        const foreign = [
          gl.isSampler(fSamp), e(),
          (gl.bindSampler(0, fSamp), e()),
          (gl.samplerParameteri(fSamp, gl.TEXTURE_MIN_FILTER, gl.NEAREST), e()),
          gl.getSamplerParameter(fSamp, gl.TEXTURE_MIN_FILTER), e(),
          (gl.deleteSampler(fSamp), e()),
        ];

        const del = gl.createSampler();
        gl.deleteSampler(del);
        const deleted = [
          (gl.bindSampler(0, del), e()),
          (gl.samplerParameteri(del, gl.TEXTURE_MIN_FILTER, gl.NEAREST), e()),
          gl.getSamplerParameter(del, gl.TEXTURE_MIN_FILTER), e(),
        ];

        const s = gl.createSampler();
        const maxUnits = gl.getParameter(gl.MAX_COMBINED_TEXTURE_IMAGE_UNITS);
        const bounds = [
          (gl.bindSampler(maxUnits, s), e()),
          (gl.bindSampler(-1, s), e()),
          (gl.samplerParameteri(s, 0x9999, 1), e()),
          gl.getSamplerParameter(s, 0x9999), e(),
        ];
        gl.activeTexture(gl.TEXTURE0);
        const preservedUnit0 = gl.getParameter(gl.SAMPLER_BINDING) === keep;

        const webgl1Param = [gl1.getParameter(0x8919), gl1.getError()];

        const types = [
          thrown(() => gl.deleteSampler()),
          thrown(() => gl.deleteSampler({})),
          thrown(() => gl.isSampler()),
          thrown(() => gl.isSampler(gl.createTexture())),
          thrown(() => gl.bindSampler(0)),
          thrown(() => gl.bindSampler(0, {})),
          thrown(() => gl.samplerParameteri(null, gl.TEXTURE_MIN_FILTER, gl.NEAREST)),
          thrown(() => gl.samplerParameterf({}, gl.TEXTURE_MIN_LOD, 0)),
          thrown(() => gl.getSamplerParameter(null, gl.TEXTURE_MIN_FILTER)),
          thrown(() => WebGL2RenderingContext.prototype.createSampler.call(gl1)),
          thrown(() => WebGL2RenderingContext.prototype.isSampler.call(gl1, null)),
        ];

        // Bind an anonymous tagged sampler to unit 1 alongside 64 unbound WeakRef controls; verify
        // unbound controls are collected and reaped while the bound sampler survives across GC turns.
        (() => {
          const anon = gl.createSampler();
          anon._tag = 'gc-samp';
          gl.bindSampler(1, anon);
          const refs = [];
          for (let i = 0; i < 64; i++) refs.push(new WeakRef(gl.createSampler()));
          globalThis.__unboundRefs = refs;
        })();
        return { foreign, deleted, bounds, preservedUnit0, webgl1Param, types, webgl1Absent: !('createSampler' in gl1) };
        """)

        let expectedSetup = #"{"foreign":[false,0,1282,1282,null,1282,1282],"deleted":[1282,1282,null,1282],"bounds":[1281,1281,1280,null,1280],"preservedUnit0":true,"webgl1Param":[null,1280],"types":["TypeError","TypeError","TypeError","TypeError","TypeError","TypeError","TypeError","TypeError","TypeError","TypeError","TypeError"],"webgl1Absent":true}"#
        XCTAssertEqual(setup, expectedSetup)

        // Force real heap pressure so JSC triggers a full sweep and clears WeakRef's KeepDuringJob epoch.
        for _ in 0..<3 {
            autoreleasepool {
                _ = ctx.evaluateScript("var a = []; for (let i = 0; i < 50000; i++) a.push({ i }); a = null;")
            }
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05))
            JSGarbageCollect(ctx.jsGlobalContextRef)
        }

        let afterGC = json("""
        gl.activeTexture(gl.TEXTURE1);
        const bound = gl.getParameter(gl.SAMPLER_BINDING);
        // Triggering a GL call above reaps collected samplers and deletes their native GL objects.
        const collectedCount = globalThis.__unboundRefs.filter((r) => r.deref() === undefined).length;
        return { isInst: bound instanceof WebGLSampler, tag: bound ? bound._tag : null, anyUnboundCollected: collectedCount > 0, err: e() };
        """)
        XCTAssertEqual(afterGC, #"{"isInst":true,"tag":"gc-samp","anyUnboundCollected":true,"err":0}"#)
    }

    func testSamplerLoseAndRestoreContext() throws {
        try makeGL(.webgl2)
        let got = json("""
        const s = gl.createSampler();
        gl.bindSampler(0, s);
        const ext = gl.getExtension('WEBGL_lose_context');
        let lostFired = false, restoredFired = false;
        gl.canvas.addEventListener('webglcontextlost', (ev) => { lostFired = true; ev.preventDefault(); });
        gl.canvas.addEventListener('webglcontextrestored', () => { restoredFired = true; });
        ext.loseContext();
        globalThis.__lostState = {
          isS: gl.isSampler(s),
          create: gl.createSampler(),
          getParam: gl.getSamplerParameter(s, gl.TEXTURE_MIN_FILTER),
          binding: gl.getParameter(gl.SAMPLER_BINDING),
        };
        globalThis.__ext = ext;
        globalThis.__oldS = s;
        globalThis.__flags = () => ({ lostFired, restoredFired });
        return true;
        """)
        XCTAssertEqual(got, "true")

        // Drain async context lost task, then restore and drain async context restored task.
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05))
        _ = ctx.evaluateScript("globalThis.__ext.restoreContext()")
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05))

        let restored = json("""
        const flags = globalThis.__flags();
        const afterRestoreBinding = gl.getParameter(gl.SAMPLER_BINDING);
        const oldStillDead = gl.isSampler(globalThis.__oldS);
        const fresh = gl.createSampler();
        gl.bindSampler(0, fresh);
        const freshOk = gl.isSampler(fresh) && gl.getParameter(gl.SAMPLER_BINDING) === fresh;
        return { lost: globalThis.__lostState, flags, afterRestoreBinding, oldStillDead, freshOk, err: e() };
        """)
        XCTAssertEqual(restored, #"{"lost":{"isS":false,"create":null,"getParam":null,"binding":null},"flags":{"lostFired":true,"restoredFired":true},"afterRestoreBinding":null,"oldStillDead":false,"freshOk":true,"err":0}"#)
    }
}
#endif
