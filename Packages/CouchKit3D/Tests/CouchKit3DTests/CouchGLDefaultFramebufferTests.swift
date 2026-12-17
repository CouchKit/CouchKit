import XCTest
#if canImport(UIKit) && canImport(CanvasNative)
import JavaScriptCore
import UIKit
@testable import CouchKit3D

/// Conformance tests for WebGL default-framebuffer semantics on CanvasNative (#26):
/// CanvasNative backs the canvas with an FBO of its own, so the shim translates default-framebuffer
/// bindings (`null`), `drawBuffers([BACK|NONE])`, `readBuffer(BACK|NONE)`, and `DRAW_BUFFER0`/`READ_BUFFER`.
@MainActor
final class CouchGLDefaultFramebufferTests: XCTestCase {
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

    func testWebGL1DefaultFramebufferBindingIsNull() throws {
        try makeGL(.webgl1)
        let got = json("""
        const init = gl.getParameter(gl.FRAMEBUFFER_BINDING);
        const fbo = gl.createFramebuffer();
        gl.bindFramebuffer(gl.FRAMEBUFFER, fbo);
        const bound = gl.getParameter(gl.FRAMEBUFFER_BINDING) === fbo;
        gl.bindFramebuffer(gl.FRAMEBUFFER, null);
        const unbound = gl.getParameter(gl.FRAMEBUFFER_BINDING);
        gl.bindFramebuffer(gl.FRAMEBUFFER, fbo);
        gl.deleteFramebuffer(fbo);
        const afterDelete = gl.getParameter(gl.FRAMEBUFFER_BINDING);
        return { init, bound, unbound, afterDelete, err: e() };
        """)
        XCTAssertEqual(got, #"{"init":null,"bound":true,"unbound":null,"afterDelete":null,"err":0}"#)
    }

    func testWebGL2DefaultFramebufferDrawBuffersReadBufferAndGetParameter() throws {
        try makeGL(.webgl2)
        let got = json("""
        const out = {};
        // Initial default-framebuffer state.
        out.initBindings = [
          gl.getParameter(gl.FRAMEBUFFER_BINDING),
          gl.getParameter(gl.DRAW_FRAMEBUFFER_BINDING),
          gl.getParameter(gl.READ_FRAMEBUFFER_BINDING),
        ];
        out.initBuffers = [
          gl.getParameter(gl.DRAW_BUFFER0) === gl.BACK,
          gl.getParameter(gl.READ_BUFFER) === gl.BACK,
        ];

        // Default framebuffer drawBuffers: [BACK] and [NONE] succeed; COLOR_ATTACHMENT0 / [] / length > 1 give INVALID_OPERATION; bad enum gives INVALID_ENUM.
        gl.drawBuffers([gl.BACK]);
        out.drawBack = [e(), gl.getParameter(gl.DRAW_BUFFER0) === gl.BACK];
        gl.drawBuffers([gl.NONE]);
        out.drawNone = [e(), gl.getParameter(gl.DRAW_BUFFER0) === gl.NONE];
        gl.drawBuffers([gl.BACK]); e();
        gl.drawBuffers([gl.COLOR_ATTACHMENT0]); out.drawColor0 = e();
        gl.drawBuffers([]); out.drawEmpty = e();
        gl.drawBuffers([gl.BACK, gl.NONE]); out.drawTwo = e();
        gl.drawBuffers([0x9999]); out.drawBadEnum = e();
        const tooMany = Array(gl.getParameter(gl.MAX_DRAW_BUFFERS) + 1).fill(gl.NONE);
        gl.drawBuffers(tooMany); out.drawTooMany = e();
        out.drawArity = thrown(() => gl.drawBuffers());

        // Default framebuffer readBuffer: BACK and NONE succeed; COLOR_ATTACHMENT0 gives INVALID_OPERATION; bad enum gives INVALID_ENUM.
        gl.readBuffer(gl.BACK);
        out.readBack = [e(), gl.getParameter(gl.READ_BUFFER) === gl.BACK];
        gl.readBuffer(gl.NONE);
        out.readNone = [e(), gl.getParameter(gl.READ_BUFFER) === gl.NONE];
        gl.readBuffer(gl.BACK); e();
        gl.readBuffer(gl.COLOR_ATTACHMENT0); out.readColor0 = e();
        gl.readBuffer(0x9999); out.readBadEnum = e();
        out.readArity = thrown(() => gl.readBuffer());

        // User FBO: COLOR_ATTACHMENT0 succeeds, BACK raises INVALID_OPERATION, and unbinding (batched or direct) restores default behavior.
        const fbo = gl.createFramebuffer();
        const tex = gl.createTexture();
        gl.bindTexture(gl.TEXTURE_2D, tex);
        gl.texStorage2D(gl.TEXTURE_2D, 1, gl.RGBA8, 4, 4);
        gl.bindFramebuffer(gl.FRAMEBUFFER, fbo);
        gl.framebufferTexture2D(gl.FRAMEBUFFER, gl.COLOR_ATTACHMENT0, gl.TEXTURE_2D, tex, 0);
        out.fboBindings = [
          gl.getParameter(gl.FRAMEBUFFER_BINDING) === fbo,
          gl.getParameter(gl.DRAW_FRAMEBUFFER_BINDING) === fbo,
          gl.getParameter(gl.READ_FRAMEBUFFER_BINDING) === fbo,
        ];
        gl.drawBuffers([gl.COLOR_ATTACHMENT0]);
        out.fboDraw0 = [e(), gl.getParameter(gl.DRAW_BUFFER0) === gl.COLOR_ATTACHMENT0];
        gl.drawBuffers([gl.BACK]); out.fboDrawBack = e();
        gl.readBuffer(gl.COLOR_ATTACHMENT0);
        out.fboRead0 = [e(), gl.getParameter(gl.READ_BUFFER) === gl.COLOR_ATTACHMENT0];
        gl.readBuffer(gl.BACK); out.fboReadBack = e();

        // Separate DRAW_FRAMEBUFFER (user FBO) and READ_FRAMEBUFFER (default): verify the actual GL render
        // destination stays on `fbo` when READ_FRAMEBUFFER is unbound to null (CanvasNative's bind_frame_buffer
        // ignores target for 0, so the shim binds defaultFramebuffer on READ_FRAMEBUFFER directly).
        gl.bindFramebuffer(gl.FRAMEBUFFER, null);
        gl.clearColor(1, 0, 0, 1); gl.clear(gl.COLOR_BUFFER_BIT); // default canvas = red
        gl.bindFramebuffer(gl.DRAW_FRAMEBUFFER, fbo);
        gl.bindFramebuffer(gl.READ_FRAMEBUFFER, null);
        out.splitBindings = [
          gl.getParameter(gl.DRAW_FRAMEBUFFER_BINDING) === fbo,
          gl.getParameter(gl.READ_FRAMEBUFFER_BINDING),
        ];
        gl.drawBuffers([gl.COLOR_ATTACHMENT0]); out.splitDraw0 = e();
        gl.readBuffer(gl.BACK); out.splitReadBack = [e(), gl.getParameter(gl.READ_BUFFER) === gl.BACK];
        gl.readBuffer(gl.COLOR_ATTACHMENT0); out.splitRead0 = e();
        gl.clearColor(0, 1, 0, 1); gl.clear(gl.COLOR_BUFFER_BIT); // clears fbo (DRAW), NOT default canvas!
        const defPx = new Uint8Array(4);
        gl.readPixels(0, 0, 1, 1, gl.RGBA, gl.UNSIGNED_BYTE, defPx); // reads default canvas (READ) -> red
        gl.bindFramebuffer(gl.READ_FRAMEBUFFER, fbo);
        const fboPx = new Uint8Array(4);
        gl.readPixels(0, 0, 1, 1, gl.RGBA, gl.UNSIGNED_BYTE, fboPx); // reads fbo -> green
        out.splitPixels = [Array.from(defPx), Array.from(fboPx)];

        // drawBuffers takes WebIDL sequence<GLenum>: BigInt throws TypeError (state unchanged), and an Int32Array
        // with a throwing or custom Symbol.iterator must iterate.
        gl.bindFramebuffer(gl.FRAMEBUFFER, null);
        gl.drawBuffers([gl.BACK]); e();
        out.bigIntThrows = [thrown(() => gl.drawBuffers([0n])), gl.getParameter(gl.DRAW_BUFFER0) === gl.BACK];
        const customI32 = new Int32Array([gl.BACK]);
        customI32[Symbol.iterator] = function() { throw new RangeError('iter'); };
        out.i32IterThrows = thrown(() => gl.drawBuffers(customI32));
        const customI32Yield = new Int32Array([gl.COLOR_ATTACHMENT0]);
        customI32Yield[Symbol.iterator] = function*() { yield gl.NONE; };
        gl.drawBuffers(customI32Yield);
        out.i32IterYield = [e(), gl.getParameter(gl.DRAW_BUFFER0) === gl.NONE];
        gl.drawBuffers([gl.BACK]); e();

        // Unbind back to default via bindFramebuffer(FRAMEBUFFER, null) (exercises batched bindFramebuffer).
        gl.bindFramebuffer(gl.FRAMEBUFFER, fbo);
        gl.bindFramebuffer(gl.FRAMEBUFFER, null);
        gl.drawBuffers([gl.BACK]);
        out.afterUnbind = [e(), gl.getParameter(gl.FRAMEBUFFER_BINDING), gl.getParameter(gl.DRAW_BUFFER0) === gl.BACK];

        // Delete a split-bound DRAW_FRAMEBUFFER while READ_FRAMEBUFFER holds another FBO: preserves READ binding.
        const fbo2 = gl.createFramebuffer();
        const tex2 = gl.createTexture();
        gl.bindTexture(gl.TEXTURE_2D, tex2);
        gl.texStorage2D(gl.TEXTURE_2D, 1, gl.RGBA8, 4, 4);
        gl.bindFramebuffer(gl.FRAMEBUFFER, fbo2);
        gl.framebufferTexture2D(gl.FRAMEBUFFER, gl.COLOR_ATTACHMENT0, gl.TEXTURE_2D, tex2, 0);
        gl.clearColor(0, 0, 1, 1); gl.clear(gl.COLOR_BUFFER_BIT); // fbo2 = blue
        gl.bindFramebuffer(gl.DRAW_FRAMEBUFFER, fbo);
        gl.bindFramebuffer(gl.READ_FRAMEBUFFER, fbo2);
        gl.deleteFramebuffer(fbo);
        gl.drawBuffers([gl.BACK]);
        const drawAfterDelete = gl.getParameter(gl.DRAW_FRAMEBUFFER_BINDING);
        const queriedRead = gl.getParameter(gl.READ_FRAMEBUFFER_BINDING);
        const fbo2Px = new Uint8Array(4);
        gl.readPixels(0, 0, 1, 1, gl.RGBA, gl.UNSIGNED_BYTE, fbo2Px); // READ must still be fbo2 (blue)
        // Rebinding the queried READ_FRAMEBUFFER_BINDING object must bind fbo2 and preserve its pixels.
        gl.bindFramebuffer(gl.FRAMEBUFFER, null);
        gl.bindFramebuffer(gl.FRAMEBUFFER, queriedRead);
        const rebindPx = new Uint8Array(4);
        gl.readPixels(0, 0, 1, 1, gl.RGBA, gl.UNSIGNED_BYTE, rebindPx);
        out.afterDelete = [e(), drawAfterDelete, gl.getParameter(gl.DRAW_FRAMEBUFFER_BINDING) === fbo2, queriedRead === fbo2, Array.from(fbo2Px), Array.from(rebindPx)];

        gl.deleteFramebuffer(fbo2);
        gl.deleteTexture(tex2);
        gl.deleteTexture(tex);
        return out;
        """)
        let data = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(got.utf8)) as? [String: Any], got)
        XCTAssertEqual(data["initBindings"] as? [NSNull], [NSNull(), NSNull(), NSNull()], got)
        XCTAssertEqual(data["initBuffers"] as? [Bool], [true, true], got)
        XCTAssertEqual(data["drawBack"] as? [AnyHashable], [0, true], got)
        XCTAssertEqual(data["drawNone"] as? [AnyHashable], [0, true], got)
        XCTAssertEqual(data["drawColor0"] as? Int, 1282, got)
        XCTAssertEqual(data["drawEmpty"] as? Int, 1282, got)
        XCTAssertEqual(data["drawTwo"] as? Int, 1282, got)
        XCTAssertEqual(data["drawBadEnum"] as? Int, 1280, got)
        XCTAssertEqual(data["drawTooMany"] as? Int, 1281, got)
        XCTAssertEqual(data["drawArity"] as? String, "TypeError", got)
        XCTAssertEqual(data["readBack"] as? [AnyHashable], [0, true], got)
        XCTAssertEqual(data["readNone"] as? [AnyHashable], [0, true], got)
        XCTAssertEqual(data["readColor0"] as? Int, 1282, got)
        XCTAssertEqual(data["readBadEnum"] as? Int, 1280, got)
        XCTAssertEqual(data["readArity"] as? String, "TypeError", got)
        XCTAssertEqual(data["fboBindings"] as? [Bool], [true, true, true], got)
        XCTAssertEqual(data["fboDraw0"] as? [AnyHashable], [0, true], got)
        XCTAssertEqual(data["fboDrawBack"] as? Int, 1282, got)
        XCTAssertEqual(data["fboRead0"] as? [AnyHashable], [0, true], got)
        XCTAssertEqual(data["fboReadBack"] as? Int, 1282, got)
        XCTAssertEqual(data["splitBindings"] as? [AnyHashable], [true, NSNull()], got)
        XCTAssertEqual(data["splitDraw0"] as? Int, 0, got)
        XCTAssertEqual(data["splitReadBack"] as? [AnyHashable], [0, true], got)
        XCTAssertEqual(data["splitRead0"] as? Int, 1282, got)
        XCTAssertEqual(data["splitPixels"] as? [[Int]], [[255, 0, 0, 255], [0, 255, 0, 255]], got)
        XCTAssertEqual(data["bigIntThrows"] as? [AnyHashable], ["TypeError", true], got)
        XCTAssertEqual(data["i32IterThrows"] as? String, "RangeError", got)
        XCTAssertEqual(data["i32IterYield"] as? [AnyHashable], [0, true], got)
        XCTAssertEqual(data["afterUnbind"] as? [AnyHashable], [0, NSNull(), true], got)
        let afterDelete = try XCTUnwrap(data["afterDelete"] as? [Any], got)
        XCTAssertEqual(afterDelete.count, 6, got)
        XCTAssertEqual(afterDelete[0] as? Int, 0, got)
        XCTAssertTrue(afterDelete[1] is NSNull, got)
        XCTAssertEqual(afterDelete[2] as? Bool, true, got)
        XCTAssertEqual(afterDelete[3] as? Bool, true, got)
        XCTAssertEqual(afterDelete[4] as? [Int], [0, 0, 255, 255], got)
        XCTAssertEqual(afterDelete[5] as? [Int], [0, 0, 255, 255], got)
    }

    func testDrawBuffersAndReadBufferRejectWebGL1Receiver() throws {
        try makeGL(.webgl2)
        let gl1 = Couch3DSurface(config: Couch3DSurfaceConfig(version: .webgl1, antialias: false, globalName: "gl1"))
        let gl1Host = UIView(frame: CGRect(x: 0, y: 0, width: 16, height: 16))
        gl1.mount(in: gl1Host)
        gl1.install(into: ctx)
        try XCTSkipIf(gl1.activeVersion != .webgl1, "no second WebGL 1 context")
        let got = json("""
        return [
          thrown(() => gl.drawBuffers.call(gl1, [gl.BACK])),
          thrown(() => gl.readBuffer.call(gl1, gl.BACK)),
        ];
        """)
        XCTAssertEqual(got, #"["TypeError","TypeError"]"#)
        withExtendedLifetime((gl1, gl1Host)) {}
    }

    func testBatchedBindFramebufferRetainsWrapperAcrossGC() throws {
        try makeGL(.webgl2)
        // Queue a batched bindFramebuffer whose JS wrapper has no user reference, with a hostile Array.prototype[0]
        // setter installed, then force GC before replay.
        ctx.evaluateScript("""
        (function () {
          while (gl.getError() !== gl.NO_ERROR) {}
          Object.defineProperty(Array.prototype, '0', {
            configurable: true,
            set() { throw new Error('Array.prototype[0] setter ran'); },
          });
          try {
            gl.bindFramebuffer(gl.FRAMEBUFFER, gl.createFramebuffer());
          } finally {
            delete Array.prototype[0];
          }
        })();
        """)
        XCTAssertEqual(exceptions, [])
        for _ in 0..<3 {
            ctx.evaluateScript("for (let i = 0; i < 2000; i++) ({ a: i });")
            JSGarbageCollect(ctx.jsGlobalContextRef)
        }
        let got = json("""
        const bound = gl.getParameter(gl.FRAMEBUFFER_BINDING);
        const sameDraw = gl.getParameter(gl.DRAW_FRAMEBUFFER_BINDING) === bound;
        const sameRead = gl.getParameter(gl.READ_FRAMEBUFFER_BINDING) === bound;
        const isFB = bound instanceof WebGLFramebuffer;
        gl.bindFramebuffer(gl.FRAMEBUFFER, null);
        gl.deleteFramebuffer(bound);
        return { isFB, sameDraw, sameRead, afterUnbind: gl.getParameter(gl.FRAMEBUFFER_BINDING), err: e() };
        """)
        XCTAssertEqual(got, #"{"isFB":true,"sameDraw":true,"sameRead":true,"afterUnbind":null,"err":0}"#)
    }

    func testInvalidBindFramebufferTargetPreservesSplitBindings() throws {
        try makeGL(.webgl2)
        let got = json("""
        const mk = (r, g, b) => {
          const fbo = gl.createFramebuffer();
          const tex = gl.createTexture();
          gl.bindTexture(gl.TEXTURE_2D, tex);
          gl.texStorage2D(gl.TEXTURE_2D, 1, gl.RGBA8, 4, 4);
          gl.bindFramebuffer(gl.FRAMEBUFFER, fbo);
          gl.framebufferTexture2D(gl.FRAMEBUFFER, gl.COLOR_ATTACHMENT0, gl.TEXTURE_2D, tex, 0);
          gl.clearColor(r, g, b, 1); gl.clear(gl.COLOR_BUFFER_BIT);
          return { fbo, tex };
        };
        const a = mk(0, 1, 0), b = mk(0, 0, 1);
        gl.bindFramebuffer(gl.DRAW_FRAMEBUFFER, a.fbo);
        gl.bindFramebuffer(gl.READ_FRAMEBUFFER, b.fbo);
        e();
        // Batched invalid target with null must NOT clobber native split bindings via CanvasNative's default bind.
        gl.bindFramebuffer(0x9999, null);
        const errBatched = e();
        // Direct (unbatched) invalid target with null must also reject before dispatch.
        Object.getPrototypeOf(gl).bindFramebuffer.call(gl, 0x9999, null);
        const errDirect = e();
        const bindingsKept = [
          gl.getParameter(gl.DRAW_FRAMEBUFFER_BINDING) === a.fbo,
          gl.getParameter(gl.READ_FRAMEBUFFER_BINDING) === b.fbo,
        ];
        // Prove native GL state still points DRAW at a.fbo and READ at b.fbo.
        gl.clearColor(1, 1, 0, 1); gl.clear(gl.COLOR_BUFFER_BIT);
        const readPx = new Uint8Array(4);
        gl.readPixels(0, 0, 1, 1, gl.RGBA, gl.UNSIGNED_BYTE, readPx);
        gl.bindFramebuffer(gl.READ_FRAMEBUFFER, a.fbo);
        const drawPx = new Uint8Array(4);
        gl.readPixels(0, 0, 1, 1, gl.RGBA, gl.UNSIGNED_BYTE, drawPx);
        gl.bindFramebuffer(gl.FRAMEBUFFER, null);
        gl.deleteFramebuffer(a.fbo); gl.deleteTexture(a.tex);
        gl.deleteFramebuffer(b.fbo); gl.deleteTexture(b.tex);
        return { errBatched, errDirect, bindingsKept, readPx: Array.from(readPx), drawPx: Array.from(drawPx), err: e() };
        """)
        XCTAssertEqual(got, #"{"errBatched":1280,"errDirect":1280,"bindingsKept":[true,true],"readPx":[0,0,255,255],"drawPx":[255,255,0,255],"err":0}"#)
    }

    func testReinstallRestoresDefaultFramebuffer() throws {
        try makeGL(.webgl2)
        // Leave a user FBO bound in the first JSContext before reinstalling into a fresh context.
        ctx.evaluateScript("""
        const fbo = gl.createFramebuffer();
        const tex = gl.createTexture();
        gl.bindTexture(gl.TEXTURE_2D, tex);
        gl.texStorage2D(gl.TEXTURE_2D, 1, gl.RGBA8, 4, 4);
        gl.bindFramebuffer(gl.FRAMEBUFFER, fbo);
        gl.framebufferTexture2D(gl.FRAMEBUFFER, gl.COLOR_ATTACHMENT0, gl.TEXTURE_2D, tex, 0);
        gl.getParameter(gl.FRAMEBUFFER_BINDING); // flush batch so fbo is natively bound
        """)
        XCTAssertEqual(exceptions, [])
        let ctx2 = JSContext()!
        var exc2: [String] = []
        ctx2.exceptionHandler = { _, exc in exc2.append(exc?.toString() ?? "unknown") }
        surface.install(into: ctx2)
        let got = ctx2.evaluateScript("""
        JSON.stringify((function () {
          const e = () => { const err = gl.getError(); while (gl.getError() !== gl.NO_ERROR) {} return err; };
          while (gl.getError() !== gl.NO_ERROR) {}
          const fb = gl.getParameter(gl.FRAMEBUFFER_BINDING);
          gl.drawBuffers([gl.BACK]);
          const drawErr = e();
          const drawBuf0 = gl.getParameter(gl.DRAW_BUFFER0) === gl.BACK;
          gl.readBuffer(gl.BACK);
          const readErr = e();
          const readBuf = gl.getParameter(gl.READ_BUFFER) === gl.BACK;
          return { fb, drawErr, drawBuf0, readErr, readBuf };
        })())
        """)?.toString() ?? ""
        XCTAssertEqual(exc2, [])
        XCTAssertEqual(got, #"{"fb":null,"drawErr":0,"drawBuf0":true,"readErr":0,"readBuf":true}"#)
    }
}
#endif
