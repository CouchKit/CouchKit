import XCTest
#if canImport(UIKit) && canImport(CanvasNative)
import JavaScriptCore
import UIKit
@testable import CouchKit3D

/// Conformance tests for `getExtension` / `getSupportedExtensions` across WebGL 1 and WebGL 2:
/// float / half-float color buffers, float linear filtering, anisotropic filtering (+ bound-texture check
/// and `getTexParameter` readback), compressed textures, debug renderer info, and async `WEBGL_lose_context`.
@MainActor
final class CouchGLExtensionTests: XCTestCase {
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

    func testSupportedExtensionsCaseInsensitivityAndIdentity() throws {
        try makeGL(.webgl2)
        let got = json("""
        const supported = gl.getSupportedExtensions();
        const isArr = Array.isArray(supported);
        const freshArr = gl.getSupportedExtensions() !== supported;
        const missingArg = thrown(() => gl.getExtension());
        const unknown = gl.getExtension('NO_SUCH_EXTENSION');

        // Every advertised extension must return a non-null cached object, case-insensitively.
        let allCached = true;
        for (const name of supported) {
          const a = gl.getExtension(name);
          const b = gl.getExtension(name.toLowerCase());
          const c = gl.getExtension(name.toUpperCase());
          if (!a || a !== b || a !== c) allCached = false;
        }
        return {
          isArr, freshArr, missingArg, unknown, allCached,
          hasLose: supported.includes('WEBGL_lose_context'),
          hasDebug: supported.includes('WEBGL_debug_renderer_info'),
          hasEtc: supported.includes('WEBGL_compressed_texture_etc'),
          hasHalfFloatLinear: supported.includes('OES_texture_half_float_linear'),
          supported,
          err: e(),
        };
        """)
        let data = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(got.utf8)) as? [String: Any], got)
        XCTAssertEqual(data["isArr"] as? Bool, true, got)
        XCTAssertEqual(data["freshArr"] as? Bool, true, got)
        XCTAssertEqual(data["missingArg"] as? String, "TypeError", got)
        XCTAssertTrue(data["unknown"] is NSNull, got)
        XCTAssertEqual(data["allCached"] as? Bool, true, got)
        XCTAssertEqual(data["hasLose"] as? Bool, true, got)
        XCTAssertEqual(data["hasDebug"] as? Bool, true, got)
        XCTAssertEqual(data["hasEtc"] as? Bool, true, got)
        // OES_texture_half_float_linear is core in WebGL 2 and must not be advertised as an extension there.
        XCTAssertEqual(data["hasHalfFloatLinear"] as? Bool, false, got)
        XCTAssertEqual(data["err"] as? Int, 0, got)
    }

    func testWebGL1DoesNotExposeWebGL2OnlyOrUnsatisfiedExtensions() throws {
        try makeGL(.webgl1)
        let got = json("""
        const supported = gl.getSupportedExtensions();
        return {
          hasColorBufFloat: supported.includes('EXT_color_buffer_float'),
          getColorBufFloat: gl.getExtension('EXT_color_buffer_float'),
          hasColorBufHalfFloat: supported.includes('EXT_color_buffer_half_float'),
          getColorBufHalfFloat: gl.getExtension('EXT_color_buffer_half_float'),
          hasLose: supported.includes('WEBGL_lose_context'),
          hasDebug: supported.includes('WEBGL_debug_renderer_info'),
          err: e(),
        };
        """)
        XCTAssertEqual(
            got,
            #"{"hasColorBufFloat":false,"getColorBufFloat":null,"hasColorBufHalfFloat":false,"getColorBufHalfFloat":null,"hasLose":true,"hasDebug":true,"err":0}"#
        )
    }

    func testAnisotropicFilteringGatingBoundTextureAndGetTexParameter() throws {
        try makeGL(.webgl2)
        let got = json("""
        const supported = gl.getSupportedExtensions();
        const hasAniso = supported.includes('EXT_texture_filter_anisotropic');
        const MAX_ANISO = 0x84FF, TEX_MAX_ANISO = 0x84FE;
        const tex = gl.createTexture();
        gl.bindTexture(gl.TEXTURE_2D, tex);
        // Before enabling: getParameter, texParameter*, and getTexParameter must raise INVALID_ENUM.
        const beforeMax = gl.getParameter(MAX_ANISO);
        const beforeMaxErr = e();
        gl.texParameterf(gl.TEXTURE_2D, TEX_MAX_ANISO, 4);
        const beforeSetFErr = e();
        gl.texParameteri(gl.TEXTURE_2D, TEX_MAX_ANISO, 4);
        const beforeSetIErr = e();
        const beforeGetTex = gl.getTexParameter(gl.TEXTURE_2D, TEX_MAX_ANISO);
        const beforeGetTexErr = e();

        const out = { hasAniso, beforeMax, beforeMaxErr, beforeSetFErr, beforeSetIErr, beforeGetTex, beforeGetTexErr };
        if (hasAniso) {
          const ext = gl.getExtension('EXT_texture_filter_anisotropic');
          out.consts = [ext.TEXTURE_MAX_ANISOTROPY_EXT, ext.MAX_TEXTURE_MAX_ANISOTROPY_EXT];
          out.maxAniso = gl.getParameter(ext.MAX_TEXTURE_MAX_ANISOTROPY_EXT);
          out.afterMaxErr = e();
          // Unbound texture must raise INVALID_OPERATION on texParameter* and getTexParameter.
          gl.bindTexture(gl.TEXTURE_2D, null);
          gl.texParameterf(gl.TEXTURE_2D, ext.TEXTURE_MAX_ANISOTROPY_EXT, 2);
          out.unboundSetFErr = e();
          gl.texParameteri(gl.TEXTURE_2D, ext.TEXTURE_MAX_ANISOTROPY_EXT, 2);
          out.unboundSetIErr = e();
          out.unboundGetVal = gl.getTexParameter(gl.TEXTURE_2D, ext.TEXTURE_MAX_ANISOTROPY_EXT);
          out.unboundGetErr = e();

          gl.bindTexture(gl.TEXTURE_2D, tex);
          const want = Math.min(4, out.maxAniso);
          gl.texParameterf(gl.TEXTURE_2D, ext.TEXTURE_MAX_ANISOTROPY_EXT, want);
          out.setFValidErr = e();
          out.readbackF = gl.getTexParameter(gl.TEXTURE_2D, ext.TEXTURE_MAX_ANISOTROPY_EXT);
          out.readbackFErr = e();
          gl.texParameteri(gl.TEXTURE_2D, ext.TEXTURE_MAX_ANISOTROPY_EXT, 2);
          out.setIValidErr = e();
          out.readbackI = gl.getTexParameter(gl.TEXTURE_2D, ext.TEXTURE_MAX_ANISOTROPY_EXT);
          out.readbackIErr = e();
          out.minFilter = gl.getTexParameter(gl.TEXTURE_2D, gl.TEXTURE_MIN_FILTER);
          out.minFilterErr = e();

          gl.texParameterf(gl.TEXTURE_2D, ext.TEXTURE_MAX_ANISOTROPY_EXT, 0.5);
          out.setFBelow1Err = e();
          gl.texParameterf(gl.TEXTURE_2D, ext.TEXTURE_MAX_ANISOTROPY_EXT, NaN);
          out.setFNaNErr = e();
          gl.texParameteri(gl.TEXTURE_2D, ext.TEXTURE_MAX_ANISOTROPY_EXT, 0);
          out.setIBelow1Err = e();
          gl.texParameterf(0x9999, ext.TEXTURE_MAX_ANISOTROPY_EXT, 2);
          out.badTargetErr = e();
        }
        gl.deleteTexture(tex);
        return out;
        """)
        let data = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(got.utf8)) as? [String: Any], got)
        XCTAssertTrue(data["beforeMax"] is NSNull, got)
        XCTAssertEqual(data["beforeMaxErr"] as? Int, 1280, got)
        XCTAssertEqual(data["beforeSetFErr"] as? Int, 1280, got)
        XCTAssertEqual(data["beforeSetIErr"] as? Int, 1280, got)
        XCTAssertTrue(data["beforeGetTex"] is NSNull, got)
        XCTAssertEqual(data["beforeGetTexErr"] as? Int, 1280, got)
        if data["hasAniso"] as? Bool == true {
            XCTAssertEqual(data["consts"] as? [Int], [0x84FE, 0x84FF], got)
            let maxAniso = try XCTUnwrap(data["maxAniso"] as? Double, got)
            XCTAssertGreaterThanOrEqual(maxAniso, 2.0, got)
            XCTAssertEqual(data["afterMaxErr"] as? Int, 0, got)
            XCTAssertEqual(data["unboundSetFErr"] as? Int, 1282, got)
            XCTAssertEqual(data["unboundSetIErr"] as? Int, 1282, got)
            XCTAssertTrue(data["unboundGetVal"] is NSNull, got)
            XCTAssertEqual(data["unboundGetErr"] as? Int, 1282, got)
            XCTAssertEqual(data["setFValidErr"] as? Int, 0, got)
            XCTAssertEqual(data["readbackF"] as? Double ?? -1, min(4.0, maxAniso), accuracy: 0.01, got)
            XCTAssertEqual(data["readbackFErr"] as? Int, 0, got)
            XCTAssertEqual(data["setIValidErr"] as? Int, 0, got)
            XCTAssertEqual(data["readbackI"] as? Double ?? -1, 2.0, accuracy: 0.01, got)
            XCTAssertEqual(data["readbackIErr"] as? Int, 0, got)
            XCTAssertEqual(data["minFilterErr"] as? Int, 0, got)
            XCTAssertEqual(data["setFBelow1Err"] as? Int, 1281, got)
            XCTAssertEqual(data["setFNaNErr"] as? Int, 1281, got)
            XCTAssertEqual(data["setIBelow1Err"] as? Int, 1281, got)
            XCTAssertEqual(data["badTargetErr"] as? Int, 1280, got)
        }
    }

    func testFloatColorBufferAndHalfFloatConstantsAndCompleteness() throws {
        try makeGL(.webgl2)
        let got = json("""
        const out = {};
        const extFloat = gl.getExtension('EXT_color_buffer_float');
        const extHalf = gl.getExtension('EXT_color_buffer_half_float');
        out.hasFloat = extFloat !== null;
        out.hasHalf = extHalf !== null;
        if (extHalf) {
          out.halfConsts = [
            extHalf.RGBA16F_EXT,
            extHalf.RGB16F_EXT,
            extHalf.FRAMEBUFFER_ATTACHMENT_COMPONENT_TYPE_EXT,
            extHalf.UNSIGNED_NORMALIZED_EXT,
          ];
        }
        const checkRT = (internalFmt, fmt, type) => {
          const tex = gl.createTexture();
          const fbo = gl.createFramebuffer();
          gl.bindTexture(gl.TEXTURE_2D, tex);
          gl.texImage2D(gl.TEXTURE_2D, 0, internalFmt, 4, 4, 0, fmt, type, null);
          gl.bindFramebuffer(gl.FRAMEBUFFER, fbo);
          gl.framebufferTexture2D(gl.FRAMEBUFFER, gl.COLOR_ATTACHMENT0, gl.TEXTURE_2D, tex, 0);
          const status = gl.checkFramebufferStatus(gl.FRAMEBUFFER);
          gl.bindFramebuffer(gl.FRAMEBUFFER, null);
          gl.deleteFramebuffer(fbo);
          gl.deleteTexture(tex);
          return [status === gl.FRAMEBUFFER_COMPLETE, e()];
        };
        if (extFloat) {
          out.rgba32f = checkRT(gl.RGBA32F, gl.RGBA, gl.FLOAT);
          out.rgba16f = checkRT(gl.RGBA16F, gl.RGBA, gl.HALF_FLOAT);
          out.r11g11b10f = checkRT(gl.R11F_G11F_B10F, gl.RGB, gl.UNSIGNED_INT_10F_11F_11F_REV);
        }
        if (extHalf) {
          out.r16f = checkRT(gl.R16F, gl.RED, gl.HALF_FLOAT);
          out.rg16f = checkRT(gl.RG16F, gl.RG, gl.HALF_FLOAT);
          out.rgba16fHalf = checkRT(gl.RGBA16F, gl.RGBA, gl.HALF_FLOAT);
        }
        return out;
        """)
        let data = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(got.utf8)) as? [String: Any], got)
        XCTAssertTrue((data["hasFloat"] as? Bool == true) || (data["hasHalf"] as? Bool == true), got)
        if data["hasHalf"] as? Bool == true {
            XCTAssertEqual(data["halfConsts"] as? [Int], [0x881A, 0x881B, 0x8211, 0x8C17], got)
            XCTAssertEqual(data["r16f"] as? [AnyHashable], [true, 0], got)
            XCTAssertEqual(data["rg16f"] as? [AnyHashable], [true, 0], got)
            XCTAssertEqual(data["rgba16fHalf"] as? [AnyHashable], [true, 0], got)
        }
        if data["hasFloat"] as? Bool == true {
            XCTAssertEqual(data["rgba32f"] as? [AnyHashable], [true, 0], got)
            XCTAssertEqual(data["rgba16f"] as? [AnyHashable], [true, 0], got)
            XCTAssertEqual(data["r11g11b10f"] as? [AnyHashable], [true, 0], got)
        }
    }

    func testDebugRendererInfoGatingAndStrings() throws {
        try makeGL(.webgl2)
        let got = json("""
        const UNMASKED_VENDOR = 0x9245, UNMASKED_RENDERER = 0x9246;
        const beforeV = gl.getParameter(UNMASKED_VENDOR);
        const beforeVErr = e();
        const beforeR = gl.getParameter(UNMASKED_RENDERER);
        const beforeRErr = e();
        const ext = gl.getExtension('WEBGL_debug_renderer_info');
        const vendor = gl.getParameter(ext.UNMASKED_VENDOR_WEBGL);
        const renderer = gl.getParameter(ext.UNMASKED_RENDERER_WEBGL);
        return {
          beforeV, beforeVErr, beforeR, beforeRErr,
          consts: [ext.UNMASKED_VENDOR_WEBGL, ext.UNMASKED_RENDERER_WEBGL],
          vendorOk: typeof vendor === 'string' && vendor.length > 0,
          rendererOk: typeof renderer === 'string' && renderer.length > 0,
          err: e(),
        };
        """)
        XCTAssertEqual(got, #"{"beforeV":null,"beforeVErr":1280,"beforeR":null,"beforeRErr":1280,"consts":[37445,37446],"vendorOk":true,"rendererOk":true,"err":0}"#)
    }

    func testLoseContextAsyncPreventDefaultStateResetAndErrorIsolation() throws {
        try makeGL(.webgl2)
        let got = json("""
        const timers = [];
        globalThis.setTimeout = (fn) => { timers.push(fn); return timers.length; };
        const flushTimers = () => { while (timers.length) timers.shift()(); };

        const ext = gl.getExtension('WEBGL_lose_context');
        const preDebug = gl.getExtension('WEBGL_debug_renderer_info');
        const preBuf = gl.createBuffer();
        gl.bindBuffer(gl.ARRAY_BUFFER, preBuf);
        gl.pixelStorei(gl.UNPACK_FLIP_Y_WEBGL, true);
        // Stash a pre-loss error to verify it does NOT leak through after CONTEXT_LOST_WEBGL.
        gl.getParameter(0x84FF); // INVALID_ENUM (anisotropy not enabled)

        const badLose = thrown(() => ext.loseContext.call({}));
        const badRestore = thrown(() => ext.restoreContext.call({}));

        // restoreContext on a live context raises INVALID_OPERATION.
        ext.restoreContext();
        const restoreLiveErrs = [gl.getError(), gl.getError()];
        // Fill the drawing buffer with red, bind indexed UBO + set generic vertexAttrib4f + dirty native GL state & native GL error before loss.
        gl.clearColor(1, 0, 0, 1);
        gl.clear(gl.COLOR_BUFFER_BIT);
        const preUbo = gl.createBuffer();
        gl.bindBufferBase(gl.UNIFORM_BUFFER, 0, preUbo);
        const preTex = gl.createTexture();
        gl.bindTexture(gl.TEXTURE_2D, preTex);
        gl.vertexAttrib4f(0, 0.25, 0.5, 0.75, 0.5);
        gl.getParameter(0x84FF);
        Object.getPrototypeOf(gl).enable.call(gl, 0xDEAD);
        gl.colorMask(false, false, false, false);
        gl.enable(gl.SCISSOR_TEST);
        gl.scissor(0, 0, 0, 0);

        const events = [];
        let restoreInsideHandlerErr = -1;
        const onLost = (ev) => {
          ev.preventDefault();
          // Attempting restoreContext inside webglcontextlost before it returns must fail with INVALID_OPERATION.
          ext.restoreContext();
          restoreInsideHandlerErr = gl.getError();
          events.push(['lost', ev.cancelable, ev.defaultPrevented, gl.isContextLost()]);
        };
        const onRestored = (ev) => {
          events.push(['restored', ev.cancelable, ev.defaultPrevented, gl.isContextLost()]);
        };
        gl.canvas.addEventListener('webglcontextlost', onLost);
        gl.canvas.addEventListener('webglcontextrestored', onRestored);

        // loseContext transitions synchronously to lost, clears pre-loss errors, and schedules webglcontextlost ASYNC.
        ext.loseContext();
        const eventsSyncAfterLose = events.length;
        const lostState = gl.isContextLost();
        const lostErr1 = gl.getError();
        const lostErr2 = gl.getError(); // must be 0, NOT the pre-loss INVALID_ENUM!
        const extWhileLost = gl.getExtension('WEBGL_lose_context');
        const supWhileLost = gl.getSupportedExtensions();
        const paramWhileLost = gl.getParameter(gl.MAX_TEXTURE_SIZE);
        const createWhileLost = gl.createBuffer();
        const attrsWhileLost = gl.getContextAttributes();
        const dimsWhileLost = [gl.drawingBufferWidth, gl.drawingBufferHeight];
        const syncWhileLost = gl.fenceSync(gl.SYNC_GPU_COMMANDS_COMPLETE, 0);
        const isEnabledWhileLost = gl.isEnabled(gl.SCISSOR_TEST);
        const lostReadPx = new Uint8Array([9, 8, 7, 6]);
        gl.readPixels(0, 0, 1, 1, gl.RGBA, gl.UNSIGNED_BYTE, lostReadPx);
        // Direct & batched state setters while lost must be no-ops.
        gl.pixelStorei(gl.UNPACK_FLIP_Y_WEBGL, true);
        Object.getPrototypeOf(gl).colorMask.call(gl, false, false, false, false);
        Object.getPrototypeOf(gl).enable.call(gl, 0xDEAD);

        // restoreContext BEFORE webglcontextlost runs must raise INVALID_OPERATION.
        ext.restoreContext();
        const restoreBeforeEventErr = gl.getError();

        // Calling loseContext again while already lost raises INVALID_OPERATION.
        ext.loseContext();
        const loseAgainErr = gl.getError();

        // Run async webglcontextlost (which calls preventDefault).
        flushTimers();
        const eventsAfterLostTick = events.length;
        const stillLostBeforeRestore = gl.isContextLost();

        // Now restoreContext schedules async restore; calling it twice before restore fires raises INVALID_OPERATION.
        ext.restoreContext();
        const restoreSchedErr = gl.getError();
        const stillLostSyncAfterRestore = gl.isContextLost();
        ext.restoreContext();
        const restoreDoubleErr = gl.getError();

        // Run async webglcontextrestored.
        flushTimers();
        const restoredState = gl.isContextLost();
        const restoredErr = e();

        // Post-restore invariants: native & shim state reset (colorMask true, scissor off, UNPACK_FLIP_Y_WEBGL false),
        // extensions disabled & fresh objects, pre-loss handles invalidated, pre-loss native error cleared, and rendering works again.
        const flipYAfterRestore = gl.getParameter(gl.UNPACK_FLIP_Y_WEBGL);
        const scissorAfterRestore = gl.isEnabled(gl.SCISSOR_TEST);
        const attrsAfterRestore = gl.getContextAttributes() !== null;
        const dimsAfterRestore = gl.drawingBufferWidth > 0 && gl.drawingBufferHeight > 0;
        const debugParamBeforeReenable = gl.getParameter(0x9245);
        const debugParamErr = e();
        const postDebug = gl.getExtension('WEBGL_debug_renderer_info');
        const postLose = gl.getExtension('WEBGL_lose_context');
        const freshExts = [postDebug !== preDebug, postLose !== ext];
        // Pre-loss buffer handle must be invalidated (rejected by bindBuffer; ARRAY_BUFFER stays null).
        gl.bindBuffer(gl.ARRAY_BUFFER, preBuf);
        const preBufBinding = gl.getParameter(gl.ARRAY_BUFFER_BINDING);

        // Immediately after restore (BEFORE any new clear), pre-loss red pixels must be cleared to transparent black.
        const preClearPx = new Uint8Array(4);
        gl.readPixels(0, 0, 1, 1, gl.RGBA, gl.UNSIGNED_BYTE, preClearPx);

        gl.clearColor(0, 1, 0, 1);
        gl.clear(gl.COLOR_BUFFER_BIT);
        const px = new Uint8Array(4);
        gl.readPixels(0, 0, 1, 1, gl.RGBA, gl.UNSIGNED_BYTE, px);

        gl.canvas.removeEventListener('webglcontextlost', onLost);
        gl.canvas.removeEventListener('webglcontextrestored', onRestored);
        return {
          badLose, badRestore, restoreLiveErrs,
          eventsSyncAfterLose, lostState, lostErr1, lostErr2,
          extWhileLost, supWhileLost, paramWhileLost, createWhileLost,
          attrsWhileLost, dimsWhileLost, syncWhileLost, isEnabledWhileLost,
          lostReadPx: Array.from(lostReadPx),
          restoreBeforeEventErr, loseAgainErr,
          eventsAfterLostTick, restoreInsideHandlerErr, stillLostBeforeRestore,
          restoreSchedErr, stillLostSyncAfterRestore, restoreDoubleErr,
          restoredState, restoredErr, flipYAfterRestore, scissorAfterRestore,
          attrsAfterRestore, dimsAfterRestore,
          debugParamBeforeReenable, debugParamErr, freshExts, preBufBinding,
          preClearPx: Array.from(preClearPx),
          px: Array.from(px), events, endErr: e(),
        };
        """)
        let data = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(got.utf8)) as? [String: Any], got)
        XCTAssertEqual(data["badLose"] as? String, "TypeError", got)
        XCTAssertEqual(data["badRestore"] as? String, "TypeError", got)
        XCTAssertEqual(data["restoreLiveErrs"] as? [Int], [1280, 1282], got)
        XCTAssertEqual(data["eventsSyncAfterLose"] as? Int, 0, got)
        XCTAssertEqual(data["lostState"] as? Bool, true, got)
        XCTAssertEqual(data["lostErr1"] as? Int, 0x9242, got)
        XCTAssertEqual(data["lostErr2"] as? Int, 0, got)
        XCTAssertTrue(data["extWhileLost"] is NSNull, got)
        XCTAssertTrue(data["supWhileLost"] is NSNull, got)
        XCTAssertTrue(data["paramWhileLost"] is NSNull, got)
        XCTAssertTrue(data["createWhileLost"] is NSNull, got)
        XCTAssertTrue(data["attrsWhileLost"] is NSNull, got)
        XCTAssertEqual(data["dimsWhileLost"] as? [Int], [0, 0], got)
        XCTAssertTrue(data["syncWhileLost"] is NSNull, got)
        XCTAssertEqual(data["isEnabledWhileLost"] as? Bool, false, got)
        XCTAssertEqual(data["lostReadPx"] as? [Int], [9, 8, 7, 6], got)
        XCTAssertEqual(data["restoreBeforeEventErr"] as? Int, 1282, got)
        XCTAssertEqual(data["loseAgainErr"] as? Int, 1282, got)
        XCTAssertEqual(data["eventsAfterLostTick"] as? Int, 1, got)
        XCTAssertEqual(data["restoreInsideHandlerErr"] as? Int, 1282, got)
        XCTAssertEqual(data["stillLostBeforeRestore"] as? Bool, true, got)
        XCTAssertEqual(data["restoreSchedErr"] as? Int, 0, got)
        XCTAssertEqual(data["stillLostSyncAfterRestore"] as? Bool, true, got)
        XCTAssertEqual(data["restoreDoubleErr"] as? Int, 1282, got)
        XCTAssertEqual(data["restoredState"] as? Bool, false, got)
        XCTAssertEqual(data["restoredErr"] as? Int, 0, got)
        XCTAssertEqual(data["flipYAfterRestore"] as? Bool, false, got)
        XCTAssertEqual(data["scissorAfterRestore"] as? Bool, false, got)
        XCTAssertEqual(data["attrsAfterRestore"] as? Bool, true, got)
        XCTAssertEqual(data["dimsAfterRestore"] as? Bool, true, got)
        XCTAssertTrue(data["debugParamBeforeReenable"] is NSNull, got)
        XCTAssertEqual(data["debugParamErr"] as? Int, 1280, got)
        XCTAssertEqual(data["freshExts"] as? [Bool], [true, true], got)
        XCTAssertTrue((data["preBufBinding"] is NSNull) || (data["preBufBinding"] as? Int == 0), got)
        XCTAssertEqual(data["preClearPx"] as? [Int], [0, 0, 0, 0], got)
        XCTAssertEqual(data["px"] as? [Int], [0, 255, 0, 255], got)
        XCTAssertEqual(data["endErr"] as? Int, 0, got)
        let events = try XCTUnwrap(data["events"] as? [[Any]], got)
        XCTAssertEqual(events.count, 2, got)
        guard events.count == 2 else { return }
        XCTAssertEqual(events[0][0] as? String, "lost", got)
        XCTAssertEqual(events[0][1] as? Bool, true, got)
        XCTAssertEqual(events[0][2] as? Bool, true, got)
        XCTAssertEqual(events[0][3] as? Bool, true, got)
        XCTAssertEqual(events[1][0] as? String, "restored", got)
        XCTAssertEqual(events[1][1] as? Bool, false, got)
        XCTAssertEqual(events[1][2] as? Bool, false, got)
        XCTAssertEqual(events[1][3] as? Bool, false, got)
    }

    func testLoseContextWithoutPreventDefaultRefusesRestore() throws {
        try makeGL(.webgl2)
        let got = json("""
        const timers = [];
        globalThis.setTimeout = (fn) => { timers.push(fn); return timers.length; };
        const flushTimers = () => { while (timers.length) timers.shift()(); };

        const ext = gl.getExtension('WEBGL_lose_context');
        let sawLost = false;
        gl.canvas.addEventListener('webglcontextlost', () => { sawLost = true; /* no preventDefault() */ });
        ext.loseContext();
        const lostErr = gl.getError();
        flushTimers();
        ext.restoreContext();
        const restoreErr = gl.getError();
        flushTimers();
        return { sawLost, lostErr, restoreErr, stillLost: gl.isContextLost() };
        """)
        XCTAssertEqual(got, #"{"sawLost":true,"lostErr":37442,"restoreErr":1282,"stillLost":true}"#)
    }
}
#endif
