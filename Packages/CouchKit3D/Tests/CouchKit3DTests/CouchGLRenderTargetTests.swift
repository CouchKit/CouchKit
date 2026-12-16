import XCTest
import JavaScriptCore
#if canImport(UIKit) && canImport(CanvasNative)
import UIKit
@testable import CouchKit3D

/// Render-target extras: framebufferTextureLayer, copyTexImage2D / copyTexSubImage2D / copyTexSubImage3D,
/// clearBuffer{fv,iv,uiv,fi} and invalidate(Sub)Framebuffer. Each result is read back through readPixels.
@MainActor
final class CouchGLRenderTargetTests: XCTestCase {
    private var surface: Couch3DSurface!
    private var host: UIView!
    private var ctx: JSContext!
    private var exceptions: [String] = []

    private func makeGL(_ version: Couch3DSurfaceConfig.Version) throws {
        surface = Couch3DSurface(config: Couch3DSurfaceConfig(version: version, antialias: false))
        host = UIView(frame: CGRect(x: 0, y: 0, width: 64, height: 64))
        surface.mount(in: host)
        ctx = JSContext()!
        exceptions = []
        ctx.exceptionHandler = { [weak self] _, exc in self?.exceptions.append(exc?.toString() ?? "unknown") }
        surface.install(into: ctx)
        try XCTSkipIf(surface.activeVersion != version, "CanvasNative could not create a \(version.contextType) context here")
        run(helpers)
    }

    override func tearDown() {
        surface = nil
        host = nil
        ctx = nil
    }

    private let helpers = """
    function errs() { const out = []; for (let e; (e = gl.getError()) !== gl.NO_ERROR && out.length < 8;) out.push(e); return out; }
    function thrown(f) { try { f(); return 'none'; } catch (e) { return e.constructor.name; } }
    function clearTo(r, g, b, a = 255) { gl.clearColor(r / 255, g / 255, b / 255, a / 255); gl.clear(gl.COLOR_BUFFER_BIT); }
    function px(x = 0, y = 0) { const p = new Uint8Array(4); gl.readPixels(x, y, 1, 1, gl.RGBA, gl.UNSIGNED_BYTE, p); return Array.from(p); }
    // A size×size texture with `layers` layers (or none for 2D), every level-0 texel zero. The zeros are uploaded:
    // a null upload leaves GL's storage uninitialized here (it reads 0xBE under Address Sanitizer).
    function makeTex(target, internal, format, type, size, layers) {
      const t = gl.createTexture();
      gl.bindTexture(target, t);
      gl.texParameteri(target, gl.TEXTURE_MIN_FILTER, gl.NEAREST);
      gl.texParameteri(target, gl.TEXTURE_MAG_FILTER, gl.NEAREST);
      const View = type === gl.INT ? Int32Array : type === gl.UNSIGNED_INT ? Uint32Array : Uint8Array;
      const zeros = new View(size * size * 4 * (layers || 1));
      if (layers) gl.texImage3D(target, 0, internal, size, size, layers, 0, format, type, zeros);
      else gl.texImage2D(target, 0, internal, size, size, 0, format, type, zeros);
      return t;
    }
    function fboWith(tex, layer) {
      const fb = gl.createFramebuffer();
      gl.bindFramebuffer(gl.FRAMEBUFFER, fb);
      if (layer === undefined) gl.framebufferTexture2D(gl.FRAMEBUFFER, gl.COLOR_ATTACHMENT0, gl.TEXTURE_2D, tex, 0);
      else gl.framebufferTextureLayer(gl.FRAMEBUFFER, gl.COLOR_ATTACHMENT0, tex, 0, layer);
      return fb;
    }
    errs();
    """

    @discardableResult
    private func run(_ script: String, file: StaticString = #filePath, line: UInt = #line) -> JSValue {
        let before = exceptions.count
        let v = ctx.evaluateScript(script)!
        if exceptions.count > before {
            XCTFail("JS exception: \(exceptions[before...].joined(separator: "; "))", file: file, line: line)
            exceptions.removeSubrange(before...)
        }
        return v
    }

    private func expect(_ body: String, _ expected: [String: Any], file: StaticString = #filePath, line: UInt = #line) {
        let text = run("JSON.stringify((function(){ \(body) })())", file: file, line: line).toString() ?? ""
        guard let data = text.data(using: .utf8),
              let got = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return XCTFail("not a JSON object: \(text)", file: file, line: line)
        }
        for (key, want) in expected {
            XCTAssertEqual(canonical(got[key]), canonical(want), "\(key) in \(text)", file: file, line: line)
        }
        let unchecked = Set(got.keys).subtracting(expected.keys)
        XCTAssertTrue(unchecked.isEmpty, "unchecked keys \(unchecked.sorted()) in \(text)", file: file, line: line)
    }

    private func canonical(_ value: Any?) -> String {
        guard let value else { return "missing" }
        let data = try? JSONSerialization.data(withJSONObject: [value], options: [.sortedKeys, .fragmentsAllowed])
        return data.flatMap { String(data: $0, encoding: .utf8) } ?? "\(value)"
    }

    private let invalidEnum = 0x0500, invalidValue = 0x0501, invalidOperation = 0x0502, invalidFramebufferOperation = 0x0506
    private let none: [Int] = []

    func testWebGL1HasOnlyTheCoreCopies() throws {
        try makeGL(.webgl1)
        expect("""
        const r = {};
        r.webgl2Only = ['clearBufferfv', 'clearBufferiv', 'clearBufferuiv', 'clearBufferfi', 'copyTexSubImage3D',
          'framebufferTextureLayer', 'invalidateFramebuffer', 'invalidateSubFramebuffer'].map((n) => typeof gl[n]);
        clearTo(0, 0, 255);
        const t = gl.createTexture();
        gl.bindTexture(gl.TEXTURE_2D, t);
        gl.copyTexImage2D(gl.TEXTURE_2D, 0, gl.RGBA, 0, 0, 4, 4, 0);
        r.copyImage = errs();
        // Sized formats are WebGL 2 only.
        gl.copyTexImage2D(gl.TEXTURE_2D, 0, 0x8058 /* RGBA8 */, 0, 0, 4, 4, 0);
        r.sizedInWebGL1 = errs();
        clearTo(255, 0, 0);
        gl.copyTexSubImage2D(gl.TEXTURE_2D, 0, 2, 2, 0, 0, 2, 2);
        r.copySub = errs();
        fboWith(t);
        r.texel00 = px(0, 0);
        r.texel33 = px(3, 3);
        // WebGL 1 has only FRAMEBUFFER; check both batched and direct (unbatched) bindFramebuffer.
        const nativeBind = Object.getPrototypeOf(gl).bindFramebuffer;
        r.webgl2Targets = [(gl.bindFramebuffer(0x8CA8 /* READ_FRAMEBUFFER */, null), errs()),
                           (gl.bindFramebuffer(0x8CA9 /* DRAW_FRAMEBUFFER */, null), errs()),
                           (nativeBind.call(gl, 0x8CA8 /* READ_FRAMEBUFFER */, null), errs()),
                           (nativeBind.call(gl, 0x8CA9 /* DRAW_FRAMEBUFFER */, null), errs())];
        r.arity = [thrown(() => gl.copyTexImage2D(gl.TEXTURE_2D, 0, gl.RGBA, 0, 0, 4, 4)),
                   thrown(() => gl.copyTexSubImage2D(gl.TEXTURE_2D, 0, 0, 0, 0, 0, 1))];
        gl.bindFramebuffer(gl.FRAMEBUFFER, null);
        return r;
        """, ["webgl2Only": Array(repeating: "undefined", count: 8), "copyImage": none,
              "sizedInWebGL1": [invalidEnum], "copySub": none, "texel00": [0, 0, 255, 255],
              "texel33": [255, 0, 0, 255], "arity": ["TypeError", "TypeError"],
              "webgl2Targets": [[invalidEnum], [invalidEnum], [invalidEnum], [invalidEnum]]])
    }

    func testCopyTexSubImageRejectsFeedbackLoops() throws {
        try makeGL(.webgl2)
        expect("""
        const r = {};
        const a = makeTex(gl.TEXTURE_2D, gl.RGBA8, gl.RGBA, gl.UNSIGNED_BYTE, 4);
        const fb = fboWith(a);
        clearTo(0, 255, 0);
        // Reading level 0 of `a` while writing level 0 of `a`.
        gl.copyTexSubImage2D(gl.TEXTURE_2D, 0, 0, 0, 0, 0, 2, 2);
        r.sameLevel = errs();
        gl.copyTexImage2D(gl.TEXTURE_2D, 0, gl.RGBA8, 0, 0, 2, 2, 0);
        r.sameLevelImage = errs();
        // Another level of the same texture is no loop.
        gl.texImage2D(gl.TEXTURE_2D, 1, gl.RGBA8, 2, 2, 0, gl.RGBA, gl.UNSIGNED_BYTE, null);
        gl.copyTexSubImage2D(gl.TEXTURE_2D, 1, 0, 0, 0, 0, 2, 2);
        r.otherLevel = errs();
        // A different texture.
        const b = makeTex(gl.TEXTURE_2D, gl.RGBA8, gl.RGBA, gl.UNSIGNED_BYTE, 4);
        gl.copyTexSubImage2D(gl.TEXTURE_2D, 0, 1, 1, 0, 0, 2, 2);
        r.otherTexture = errs();
        gl.framebufferTexture2D(gl.FRAMEBUFFER, gl.COLOR_ATTACHMENT0, gl.TEXTURE_2D, b, 0);
        r.copied = [px(0, 0), px(1, 1), px(2, 2), px(3, 3)];
        // READ_FRAMEBUFFER alone decides: with `b` bound only for drawing, copying into `b` reads the canvas.
        gl.bindFramebuffer(gl.READ_FRAMEBUFFER, null);
        gl.bindTexture(gl.TEXTURE_2D, b);
        gl.copyTexSubImage2D(gl.TEXTURE_2D, 0, 0, 0, 0, 0, 1, 1);
        r.drawOnly = errs();
        // Cube maps: only the attached face loops.
        const cube = gl.createTexture(); gl.bindTexture(gl.TEXTURE_CUBE_MAP, cube);
        gl.texStorage2D(gl.TEXTURE_CUBE_MAP, 1, gl.RGBA8, 4, 4);
        gl.bindFramebuffer(gl.FRAMEBUFFER, fb);
        gl.framebufferTexture2D(gl.FRAMEBUFFER, gl.COLOR_ATTACHMENT0, gl.TEXTURE_CUBE_MAP_POSITIVE_Y, cube, 0);
        r.cube = [(gl.copyTexSubImage2D(gl.TEXTURE_CUBE_MAP_POSITIVE_Y, 0, 0, 0, 0, 0, 1, 1), errs()),
                  (gl.copyTexSubImage2D(gl.TEXTURE_CUBE_MAP_NEGATIVE_Z, 0, 0, 0, 0, 0, 1, 1), errs())];
        gl.bindFramebuffer(gl.FRAMEBUFFER, null);
        gl.deleteFramebuffer(fb);
        return r;
        """, ["cube": [[invalidOperation], none], "sameLevel": [invalidOperation], "sameLevelImage": [invalidOperation], "otherLevel": none,
              "otherTexture": none,
              "copied": [[0, 0, 0, 0], [0, 255, 0, 255], [0, 255, 0, 255], [0, 0, 0, 0]], "drawOnly": none])
    }

    func testFramebufferTextureLayerAndCopyTexSubImage3D() throws {
        try makeGL(.webgl2)
        for target in ["TEXTURE_2D_ARRAY", "TEXTURE_3D"] {
            expect("""
            const r = {};
            const t = makeTex(gl.\(target), gl.RGBA8, gl.RGBA, gl.UNSIGNED_BYTE, 4, 3);
            const fb = fboWith(t, 1);
            r.status = gl.checkFramebufferStatus(gl.FRAMEBUFFER) === gl.FRAMEBUFFER_COMPLETE;
            clearTo(255, 0, 0);
            gl.framebufferTextureLayer(gl.FRAMEBUFFER, gl.COLOR_ATTACHMENT0, t, 0, 2);
            clearTo(0, 0, 255);
            r.cleared = errs();
            // Copy from layer 2 into layer 1 at (2, 2): no loop. Into layer 2 itself: a loop.
            gl.copyTexSubImage3D(gl.\(target), 0, 2, 2, 1, 0, 0, 2, 2);
            r.otherLayer = errs();
            gl.copyTexSubImage3D(gl.\(target), 0, 0, 0, 2, 0, 0, 1, 1);
            r.sameLayer = errs();
            r.layers = [0, 1, 2].map((l) => {
              gl.framebufferTextureLayer(gl.FRAMEBUFFER, gl.COLOR_ATTACHMENT0, t, 0, l);
              return [px(0, 0), px(3, 3)];
            });
            gl.framebufferTextureLayer(gl.FRAMEBUFFER, gl.COLOR_ATTACHMENT0, null, 0, 0);
            r.detach = [errs(), gl.checkFramebufferStatus(gl.FRAMEBUFFER) === gl.FRAMEBUFFER_INCOMPLETE_MISSING_ATTACHMENT];
            r.badLayer = [(gl.framebufferTextureLayer(gl.FRAMEBUFFER, gl.COLOR_ATTACHMENT0, t, 0, 1 << 20), errs()),
                          (gl.framebufferTextureLayer(gl.FRAMEBUFFER, gl.COLOR_ATTACHMENT0, t, 0, -1), errs()),
                          (gl.framebufferTextureLayer(gl.FRAMEBUFFER, gl.COLOR_ATTACHMENT0, null, 0, -1), errs())];
            r.types = [thrown(() => gl.framebufferTextureLayer(gl.FRAMEBUFFER, gl.COLOR_ATTACHMENT0, fb, 0, 0)),
                       thrown(() => gl.framebufferTextureLayer(gl.FRAMEBUFFER, gl.COLOR_ATTACHMENT0, 5, 0, 0)),
                       thrown(() => gl.framebufferTextureLayer(gl.FRAMEBUFFER, gl.COLOR_ATTACHMENT0, t, 0)),
                       thrown(() => gl.copyTexSubImage3D(gl.\(target), 0, 0, 0, 0, 0, 0, 1))];
            r.badTarget = (gl.framebufferTextureLayer(gl.TEXTURE_2D, gl.COLOR_ATTACHMENT0, t, 0, 0), errs());
            r.conversionOrder = thrown(() => gl.framebufferTextureLayer(gl.FRAMEBUFFER, gl.COLOR_ATTACHMENT0, 5,
                                                                        { valueOf() { throw new RangeError(); } }, 0));
            // A negative zoffset is GL's INVALID_VALUE, not a feedback loop; 2D targets are not 3D targets
            // (bind and attach a TEXTURE_2D so copy_is_feedback would falsely trigger without the target check).
            gl.framebufferTextureLayer(gl.FRAMEBUFFER, gl.COLOR_ATTACHMENT0, t, 0, 0);
            const copyNeg = (gl.copyTexSubImage3D(gl.\(target), 0, 0, 0, -1, 0, 0, 1, 1), errs());
            const t2d = makeTex(gl.TEXTURE_2D, gl.RGBA8, gl.RGBA, gl.UNSIGNED_BYTE, 4);
            gl.framebufferTexture2D(gl.FRAMEBUFFER, gl.COLOR_ATTACHMENT0, gl.TEXTURE_2D, t2d, 0);
            const copy2dOn3d = (gl.copyTexSubImage3D(gl.TEXTURE_2D, 0, 0, 0, 0, 0, 0, 1, 1), errs());
            gl.framebufferTextureLayer(gl.FRAMEBUFFER, gl.COLOR_ATTACHMENT0, t, 0, 0);
            gl.bindTexture(gl.\(target), t);
            const copy3dOn2d = (gl.copyTexSubImage2D(gl.\(target), 0, 0, 0, 0, 0, 1, 1), errs());
            gl.deleteTexture(t2d);
            r.copyArgs = [copyNeg, copy2dOn3d, copy3dOn2d];
            gl.deleteTexture(t);
            gl.framebufferTextureLayer(gl.FRAMEBUFFER, gl.COLOR_ATTACHMENT0, t, 0, 0);
            r.deleted = errs();
            gl.bindFramebuffer(gl.FRAMEBUFFER, null);
            r.onCanvas = [(gl.framebufferTextureLayer(gl.FRAMEBUFFER, gl.COLOR_ATTACHMENT0, null, 0, 0), errs()),
                          (gl.framebufferTextureLayer(gl.TEXTURE_2D, gl.COLOR_ATTACHMENT0, null, 0, 0), errs()),
                          gl.checkFramebufferStatus(gl.FRAMEBUFFER) === gl.FRAMEBUFFER_COMPLETE,
                          (px(0, 0), errs())];
            gl.deleteFramebuffer(fb);
            return r;
            """, ["status": true, "cleared": none, "otherLayer": none, "sameLayer": [invalidOperation],
                  "layers": [[[0, 0, 0, 0], [0, 0, 0, 0]], [[255, 0, 0, 255], [0, 0, 255, 255]],
                             [[0, 0, 255, 255], [0, 0, 255, 255]]],
                  "detach": [none, true], "badLayer": [[invalidValue], [invalidValue], none],
                  "types": ["TypeError", "TypeError", "TypeError", "TypeError"], "deleted": [invalidOperation],
                  "badTarget": [invalidEnum], "conversionOrder": "TypeError",
                  "copyArgs": [[invalidValue], [invalidEnum], [invalidEnum]],
                  "onCanvas": [[invalidOperation], [invalidEnum], true, none]])
        }
    }

    func testFramebufferTextureLayerRejectsAnotherContextsTexture() throws {
        try makeGL(.webgl2)
        let other = Couch3DSurface(config: Couch3DSurfaceConfig(version: .webgl2, antialias: false))
        let otherHost = UIView(frame: CGRect(x: 0, y: 0, width: 8, height: 8))
        other.mount(in: otherHost)
        let otherCtx = JSContext()!
        other.install(into: otherCtx)
        try XCTSkipIf(other.activeVersion != .webgl2, "no second WebGL 2 context")
        let foreign = otherCtx.evaluateScript("""
        const t = gl.createTexture(); gl.bindTexture(gl.TEXTURE_2D_ARRAY, t);
        gl.texImage3D(gl.TEXTURE_2D_ARRAY, 0, gl.RGBA8, 2, 2, 2, 0, gl.RGBA, gl.UNSIGNED_BYTE, null); t
        """)!
        ctx.setObject(foreign, forKeyedSubscript: "foreignTex" as NSString)
        expect("""
        const fb = gl.createFramebuffer(); gl.bindFramebuffer(gl.FRAMEBUFFER, fb);
        gl.framebufferTextureLayer(gl.FRAMEBUFFER, gl.COLOR_ATTACHMENT0, foreignTex, 0, 0);
        const e = errs(); gl.bindFramebuffer(gl.FRAMEBUFFER, null);
        return { foreign: e };
        """, ["foreign": [invalidOperation]])
        withExtendedLifetime((other, otherHost, otherCtx)) {}
    }

    func testWebGL2MethodsRefuseAWebGL1Receiver() throws {
        try makeGL(.webgl2)
        let other = Couch3DSurface(config: Couch3DSurfaceConfig(version: .webgl1, antialias: false))
        let otherHost = UIView(frame: CGRect(x: 0, y: 0, width: 8, height: 8))
        other.mount(in: otherHost)
        let otherCtx = JSContext()!
        other.install(into: otherCtx)
        try XCTSkipIf(other.activeVersion != .webgl1, "no WebGL 1 context")
        ctx.setObject(otherCtx.evaluateScript("gl")!, forKeyedSubscript: "gl1" as NSString)
        expect("""
        const native = Object.getPrototypeOf(gl);
        return { calls: [['clearBufferfv', [gl.COLOR, 0, [0, 0, 0, 0]]], ['clearBufferiv', [gl.COLOR, 0, [0, 0, 0, 0]]],
                         ['clearBufferuiv', [gl.COLOR, 0, [0, 0, 0, 0]]], ['clearBufferfi', [gl.DEPTH_STENCIL, 0, 1, 0]],
                         ['copyTexSubImage3D', [gl.TEXTURE_3D, 0, 0, 0, 0, 0, 0, 1, 1]],
                         ['framebufferTextureLayer', [gl.FRAMEBUFFER, gl.COLOR_ATTACHMENT0, null, 0, 0]],
                         ['invalidateFramebuffer', [gl.FRAMEBUFFER, [gl.COLOR]]],
                         ['invalidateSubFramebuffer', [gl.FRAMEBUFFER, [gl.COLOR], 0, 0, 1, 1]]]
          .map(([name, args]) => thrown(() => (native[name] || gl[name]).apply(Object.getPrototypeOf(gl1), args))) };
        """, ["calls": Array(repeating: "TypeError", count: 8)])
        withExtendedLifetime((other, otherHost, otherCtx)) {}
    }

    func testClearBufferOnIntegerAndFloatTargets() throws {
        try makeGL(.webgl2)
        expect("""
        const r = {};
        const ti = makeTex(gl.TEXTURE_2D, gl.RGBA32I, gl.RGBA_INTEGER, gl.INT, 2);
        const fb = fboWith(ti);
        r.status = gl.checkFramebufferStatus(gl.FRAMEBUFFER) === gl.FRAMEBUFFER_COMPLETE;
        const readInt = () => { const p = new Int32Array(4); gl.readPixels(0, 0, 1, 1, gl.RGBA_INTEGER, gl.INT, p); return Array.from(p); };
        gl.clearBufferiv(gl.COLOR, 0, new Int32Array([-5, 6, -7, 8]));
        r.iv = [errs(), readInt()];
        gl.clearBufferiv(gl.COLOR, 0, new Int32Array([0, 0, 1, 2, 3, 4]), 2);
        r.ivOffset = [errs(), readInt()];
        gl.clearBufferiv(gl.COLOR, 0, [9, -9, 10.7, '-11']);
        r.ivSequence = [errs(), readInt()];
        // A typed array of another type converts as a sequence.
        gl.clearBufferiv(gl.COLOR, 0, new Float32Array([1, 2, 3, 4]));
        r.ivFromFloat32 = [errs(), readInt()];
        // GL keeps only the first error until it is read, so each case reads its own.
        r.wrongType = [(gl.clearBufferfv(gl.COLOR, 0, [1, 1, 1, 1]), errs()),
                       (gl.clearBufferuiv(gl.COLOR, 0, [1, 1, 1, 1]), errs())];
        r.short = [(gl.clearBufferiv(gl.COLOR, 0, new Int32Array(3)), errs()),
                   (gl.clearBufferiv(gl.COLOR, 0, new Int32Array(6), 3), errs()),
                   (gl.clearBufferiv(gl.COLOR, 0, [1, 2, 3, 4], 5), errs())];
        r.badBuffer = [(gl.clearBufferiv(gl.DEPTH_STENCIL, 0, [1]), errs()),
                       (gl.clearBufferiv(gl.COLOR_ATTACHMENT0, 0, [1, 2, 3, 4]), errs())];
        r.types = [thrown(() => gl.clearBufferiv(gl.COLOR, 0, 5)), thrown(() => gl.clearBufferiv(gl.COLOR, 0, null)),
                   thrown(() => gl.clearBufferiv(gl.COLOR, 0)), thrown(() => gl.clearBufferfi(gl.DEPTH_STENCIL, 0, 1))];

        const tu = makeTex(gl.TEXTURE_2D, gl.RGBA32UI, gl.RGBA_INTEGER, gl.UNSIGNED_INT, 2);
        gl.framebufferTexture2D(gl.FRAMEBUFFER, gl.COLOR_ATTACHMENT0, gl.TEXTURE_2D, tu, 0);
        gl.clearBufferuiv(gl.COLOR, 0, new Uint32Array([1, 0xFFFFFFFF, 3, 4]));
        const pu = new Uint32Array(4); gl.readPixels(0, 0, 1, 1, gl.RGBA_INTEGER, gl.UNSIGNED_INT, pu);
        r.uiv = [errs(), Array.from(pu)];
        gl.clearBufferiv(gl.COLOR, 0, [1, 1, 1, 1]);
        r.uivWrongType = errs();

        // Normalized colour plus a depth-stencil renderbuffer.
        const tf = makeTex(gl.TEXTURE_2D, gl.RGBA8, gl.RGBA, gl.UNSIGNED_BYTE, 2);
        gl.framebufferTexture2D(gl.FRAMEBUFFER, gl.COLOR_ATTACHMENT0, gl.TEXTURE_2D, tf, 0);
        const rb = gl.createRenderbuffer(); gl.bindRenderbuffer(gl.RENDERBUFFER, rb);
        gl.renderbufferStorage(gl.RENDERBUFFER, gl.DEPTH24_STENCIL8, 2, 2);
        gl.framebufferRenderbuffer(gl.FRAMEBUFFER, gl.DEPTH_STENCIL_ATTACHMENT, gl.RENDERBUFFER, rb);
        gl.clearBufferfv(gl.COLOR, 0, new Float32Array([0, 1, 0, 1]));
        r.fv = [errs(), px()];
        // Depth and stencil clears, checked by depth- and stencil-tested draws of a quad at depth 0.5 (z = 0).
        const prog = gl.createProgram();
        for (const [type, src] of [[gl.VERTEX_SHADER, 'attribute vec2 p; void main() { gl_Position = vec4(p, 0.0, 1.0); }'],
                                   [gl.FRAGMENT_SHADER, 'precision mediump float; void main() { gl_FragColor = vec4(1.0, 0.0, 1.0, 1.0); }']]) {
          const sh = gl.createShader(type); gl.shaderSource(sh, src); gl.compileShader(sh); gl.attachShader(prog, sh);
        }
        gl.bindAttribLocation(prog, 0, 'p'); gl.linkProgram(prog); gl.useProgram(prog);
        const vb = gl.createBuffer(); gl.bindBuffer(gl.ARRAY_BUFFER, vb);
        gl.bufferData(gl.ARRAY_BUFFER, new Float32Array([-1, -1, 1, -1, -1, 1, 1, 1]), gl.STATIC_DRAW);
        gl.enableVertexAttribArray(0); gl.vertexAttribPointer(0, 2, gl.FLOAT, false, 0, 0);
        gl.viewport(0, 0, 2, 2);
        const drawn = (setup) => {
          gl.clearBufferfv(gl.COLOR, 0, [0, 0, 0, 1]);
          setup();
          gl.drawArrays(gl.TRIANGLE_STRIP, 0, 4);
          gl.disable(gl.DEPTH_TEST); gl.disable(gl.STENCIL_TEST);
          return px()[0] === 255;
        };
        const depthLess = () => { gl.enable(gl.DEPTH_TEST); gl.depthFunc(gl.LESS); };
        const stencilEq = (ref) => () => { gl.enable(gl.STENCIL_TEST); gl.stencilFunc(gl.EQUAL, ref, 0xFF); };
        r.depthStencil = [
          drawn(() => { gl.clearBufferfv(gl.DEPTH, 0, [0.25]); depthLess(); }),       // 0.5 < 0.25: hidden
          drawn(() => { gl.clearBufferfv(gl.DEPTH, 0, [0.75]); depthLess(); }),       // 0.5 < 0.75: drawn
          drawn(() => { gl.clearBufferiv(gl.STENCIL, 0, [7]); stencilEq(7)(); }),
          drawn(() => { gl.clearBufferiv(gl.STENCIL, 0, [7]); stencilEq(3)(); }),
          drawn(() => { gl.clearBufferfi(gl.DEPTH_STENCIL, 0, 0.25, 3); depthLess(); }),
          drawn(() => { gl.clearBufferfi(gl.DEPTH_STENCIL, 0, 0.75, 3); stencilEq(3)(); gl.enable(gl.DEPTH_TEST); }),
          errs()];
        // fv clears COLOR or DEPTH, iv COLOR or STENCIL, uiv only COLOR. Empty [] ensures INVALID_ENUM beats INVALID_VALUE.
        r.kindEnums = [(gl.clearBufferfv(gl.STENCIL, 0, []), errs()), (gl.clearBufferiv(gl.DEPTH, 0, []), errs()),
                       (gl.clearBufferuiv(gl.DEPTH, 0, []), errs()), (gl.clearBufferuiv(gl.STENCIL, 0, []), errs())];
        r.empty = [(gl.clearBufferfv(gl.COLOR, 0, new Float32Array(0)), errs()),
                   (gl.clearBufferfv(gl.DEPTH, 0, new Float32Array(0)), errs())];
        // More than 16 elements converts through the heap.
        const many = new Array(40).fill(0); many[37] = 1; many[39] = 1;
        gl.clearBufferfv(gl.COLOR, 0, many, 36);
        r.heapSequence = [errs(), px()];
        r.notLists = [thrown(() => gl.clearBufferfv(gl.COLOR, 0, {})), thrown(() => gl.clearBufferfv(gl.COLOR, 0, new ArrayBuffer(16))),
                      thrown(() => gl.clearBufferfv(gl.COLOR, 0, new DataView(new ArrayBuffer(16))))];
        // Throwing Symbol.iterator on arrays/mismatched typed arrays, throwing element getters, string length, shadowed Symbol.
        const badIterArr = Object.defineProperty([0, 0, 0, 0], Symbol.iterator, { get() { throw new RangeError(); } });
        const badIterTA = Object.defineProperty(new Float32Array(4), Symbol.iterator, { get() { throw new RangeError(); } });
        const badElemArr = [0, 0, 0, 0];
        Object.defineProperty(badElemArr, 2, { get() { throw new RangeError(); } });
        const strLenList = { 0: 0, 1: 1, 2: 0, 3: 1, length: '4', [Symbol.iterator]() { return [][Symbol.iterator](); } };
        const origSym = globalThis.Symbol;
        globalThis.Symbol = null;
        gl.clearBufferfv(gl.COLOR, 0, strLenList);
        const shadowedOk = [errs(), px()];
        globalThis.Symbol = origSym;
        r.iterEdges = [thrown(() => gl.clearBufferfv(gl.COLOR, 0, badIterArr)),
                       thrown(() => gl.clearBufferiv(gl.COLOR, 0, badIterTA)),
                       thrown(() => gl.clearBufferfv(gl.COLOR, 0, badElemArr)),
                       shadowedOk];
        // Incomplete FBO (unallocated texture attached) must raise INVALID_FRAMEBUFFER_OPERATION, not INVALID_OPERATION.
        const fbInc = gl.createFramebuffer();
        const tInc = gl.createTexture();
        gl.bindTexture(gl.TEXTURE_2D, tInc);
        gl.bindFramebuffer(gl.FRAMEBUFFER, fbInc);
        gl.framebufferTexture2D(gl.FRAMEBUFFER, gl.COLOR_ATTACHMENT0, gl.TEXTURE_2D, tInc, 0);
        const incAttachErrs = errs();
        gl.clearBufferiv(gl.COLOR, 0, [1, 2, 3, 4]);
        r.incompleteFbo = [incAttachErrs, errs()];
        gl.deleteTexture(tInc);
        gl.deleteFramebuffer(fbInc);
        gl.bindFramebuffer(gl.FRAMEBUFFER, fb);
        gl.clearBufferfv(gl.DEPTH, 0, []);
        r.depthShort = errs();
        gl.clearBufferfv(gl.COLOR, 1, [1, 0, 0, 1]);
        r.unusedDrawBuffer = errs();

        // The default framebuffer is normalized: only clearBufferfv fits its colour buffer.
        gl.bindFramebuffer(gl.FRAMEBUFFER, null);
        gl.clearBufferfv(gl.COLOR, 0, [1, 0, 0, 1]);
        r.defaultFv = [errs(), px()];
        r.defaultInt = [(gl.clearBufferiv(gl.COLOR, 0, [1, 0, 0, 1]), errs()),
                        (gl.clearBufferuiv(gl.COLOR, 0, [1, 0, 0, 1]), errs())];
        // The canvas's other draw buffers are NONE (nothing to clear); out-of-range ones are INVALID_VALUE (even for iv).
        r.defaultDrawBuffers = [(gl.clearBufferiv(gl.COLOR, 1, [1, 0, 0, 1]), errs()),
                                (gl.clearBufferiv(gl.COLOR, -1, [1, 0, 0, 1]), errs()),
                                (gl.clearBufferiv(gl.COLOR, 1 << 20, [1, 0, 0, 1]), errs())];
        // Deleting the bound framebuffer falls back to the canvas, in WebGL and in GL.
        gl.bindFramebuffer(gl.FRAMEBUFFER, fb);
        gl.deleteFramebuffer(fb);
        gl.clearBufferfv(gl.COLOR, 0, [0, 0, 1, 1]);
        r.afterDelete = [(gl.clearBufferiv(gl.COLOR, 0, [1, 0, 0, 1]), errs()), errs(), px(),
                         (gl.invalidateFramebuffer(gl.DRAW_FRAMEBUFFER, [gl.COLOR]), errs()),
                         gl.checkFramebufferStatus(gl.FRAMEBUFFER) === gl.FRAMEBUFFER_COMPLETE];
        const fb2 = gl.createFramebuffer();
        gl.bindFramebuffer(gl.READ_FRAMEBUFFER, fb2);
        gl.deleteFramebuffer(fb2);
        r.afterReadDelete = [errs(), gl.checkFramebufferStatus(gl.READ_FRAMEBUFFER) === gl.FRAMEBUFFER_COMPLETE];
        return r;
        """, ["status": true, "iv": [none, [-5, 6, -7, 8]], "ivOffset": [none, [1, 2, 3, 4]],
              "ivSequence": [none, [9, -9, 10, -11]], "ivFromFloat32": [none, [1, 2, 3, 4]],
              "wrongType": [[invalidOperation], [invalidOperation]],
              "short": [[invalidValue], [invalidValue], [invalidValue]], "badBuffer": [[invalidEnum], [invalidEnum]],
              "types": ["TypeError", "TypeError", "TypeError", "TypeError"],
              "uiv": [none, [1, 4294967295, 3, 4]], "uivWrongType": [invalidOperation],
              "fv": [none, [0, 255, 0, 255]], "depthShort": [invalidValue],
              "depthStencil": [false, true, true, false, false, true, none],
              "kindEnums": [[invalidEnum], [invalidEnum], [invalidEnum], [invalidEnum]],
              "empty": [[invalidValue], [invalidValue]], "heapSequence": [none, [0, 255, 0, 255]],
              "notLists": ["TypeError", "TypeError", "TypeError"],
              "iterEdges": ["RangeError", "RangeError", "RangeError", [none, [0, 255, 0, 255]]],
              "incompleteFbo": [none, [invalidFramebufferOperation]],
              "unusedDrawBuffer": none,
              "defaultFv": [none, [255, 0, 0, 255]], "defaultInt": [[invalidOperation], [invalidOperation]],
              "defaultDrawBuffers": [none, [invalidValue], [invalidValue]],
              "afterDelete": [[invalidOperation], none, [0, 0, 255, 255], none, true], "afterReadDelete": [none, true]])
    }

    func testInvalidateFramebuffer() throws {
        try makeGL(.webgl2)
        expect("""
        const r = {};
        gl.invalidateFramebuffer(gl.FRAMEBUFFER, [gl.COLOR, gl.DEPTH, gl.STENCIL]);
        gl.invalidateSubFramebuffer(gl.DRAW_FRAMEBUFFER, [gl.COLOR], 0, 0, 8, 8);
        r.defaultNames = errs();
        gl.invalidateFramebuffer(gl.FRAMEBUFFER, [gl.COLOR_ATTACHMENT0]);
        r.defaultAttachment = errs();
        const t = makeTex(gl.TEXTURE_2D, gl.RGBA8, gl.RGBA, gl.UNSIGNED_BYTE, 4);
        const fb = fboWith(t);
        r.fboAttachments = [(gl.invalidateFramebuffer(gl.FRAMEBUFFER, new Uint32Array([gl.COLOR_ATTACHMENT0, gl.DEPTH_ATTACHMENT])), errs()),
                            (gl.invalidateFramebuffer(gl.FRAMEBUFFER, [gl.DEPTH_STENCIL_ATTACHMENT]), errs()),
                            (gl.invalidateSubFramebuffer(gl.READ_FRAMEBUFFER, [gl.COLOR_ATTACHMENT0], 1, 1, 2, 2), errs()),
                            (gl.invalidateFramebuffer(gl.FRAMEBUFFER, []), errs())];
        gl.invalidateFramebuffer(gl.FRAMEBUFFER, [gl.COLOR]);
        r.fboNames = errs();
        // The read binding is tracked on its own.
        gl.bindFramebuffer(gl.READ_FRAMEBUFFER, null);
        gl.invalidateFramebuffer(gl.READ_FRAMEBUFFER, [gl.COLOR]);
        gl.invalidateFramebuffer(gl.DRAW_FRAMEBUFFER, [gl.COLOR_ATTACHMENT0]);
        r.split = errs();
        gl.invalidateSubFramebuffer(gl.DRAW_FRAMEBUFFER, [gl.COLOR_ATTACHMENT0], 0, 0, -1, 1);
        r.negativeSize = errs();
        gl.invalidateFramebuffer(gl.FRAMEBUFFER, new Array(5000).fill(gl.COLOR_ATTACHMENT0));
        r.huge = errs();
        gl.invalidateFramebuffer(gl.DRAW_FRAMEBUFFER, new Array(20).fill(gl.DEPTH_STENCIL_ATTACHMENT));
        r.heap = errs();
        const badInvElem = [gl.COLOR_ATTACHMENT0];
        Object.defineProperty(badInvElem, 0, { get() { throw new RangeError(); } });
        const badInvIter = Object.defineProperty([gl.COLOR_ATTACHMENT0], Symbol.iterator, { get() { throw new RangeError(); } });
        r.types = [thrown(() => gl.invalidateFramebuffer(gl.FRAMEBUFFER, {})),
                   thrown(() => gl.invalidateFramebuffer(gl.FRAMEBUFFER, new ArrayBuffer(8))),
                   thrown(() => gl.invalidateFramebuffer(gl.FRAMEBUFFER, 5)),
                   thrown(() => gl.invalidateFramebuffer(gl.FRAMEBUFFER)),
                   thrown(() => gl.invalidateSubFramebuffer(gl.FRAMEBUFFER, [], 0, 0, 1)),
                   thrown(() => gl.invalidateFramebuffer(gl.FRAMEBUFFER, badInvElem)),
                   thrown(() => gl.invalidateFramebuffer(gl.FRAMEBUFFER, badInvIter))];
        gl.bindFramebuffer(gl.FRAMEBUFFER, null);
        gl.deleteFramebuffer(fb);
        return r;
        """, ["defaultNames": none, "defaultAttachment": [invalidEnum], "fboAttachments": [none, none, none, none],
              "fboNames": [invalidEnum], "split": none, "negativeSize": [invalidValue], "huge": [invalidValue],
              "heap": none, "types": ["TypeError", "TypeError", "TypeError", "TypeError", "TypeError", "RangeError", "RangeError"]])
    }
}
#endif
