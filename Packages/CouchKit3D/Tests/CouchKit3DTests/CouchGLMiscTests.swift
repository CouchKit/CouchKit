import XCTest
import CouchGLShim
@testable import CouchKit3D

final class CouchGLMiscSurfaceTests: XCTestCase {
    private func methodNames(version: Int32) -> [String] {
        var names: [String] = []
        guard var cursor = couch_gl_method_names(version) else { return names }
        while let c = cursor.pointee {
            names.append(String(cString: c))
            cursor = cursor.advanced(by: 1)
        }
        return names
    }

    func testCompleteWebGL1And2MethodIDL() {
        let gl1 = Set(methodNames(version: 1))
        let gl2 = Set(methodNames(version: 2))

        // Complete Khronos WebGL 1.0 method IDL, excluding `getContextAttributes` (installed by Couch3DSurface)
        // and `makeXRCompatible` (intentionally omitted — no WebXR on tvOS).
        let expectedGL1: Set<String> = [
            "activeTexture", "attachShader", "bindAttribLocation", "bindBuffer", "bindFramebuffer",
            "bindRenderbuffer", "bindTexture", "blendColor", "blendEquation", "blendEquationSeparate",
            "blendFunc", "blendFuncSeparate", "bufferData", "bufferSubData", "checkFramebufferStatus",
            "clear", "clearColor", "clearDepth", "clearStencil", "colorMask", "compileShader",
            "compressedTexImage2D", "compressedTexSubImage2D", "copyTexImage2D", "copyTexSubImage2D",
            "createBuffer", "createFramebuffer", "createProgram", "createRenderbuffer", "createShader",
            "createTexture", "cullFace", "deleteBuffer", "deleteFramebuffer", "deleteProgram",
            "deleteRenderbuffer", "deleteShader", "deleteTexture", "depthFunc", "depthMask", "depthRange",
            "detachShader", "disable", "disableVertexAttribArray", "drawArrays", "drawElements",
            "enable", "enableVertexAttribArray", "finish", "flush", "framebufferRenderbuffer",
            "framebufferTexture2D", "frontFace", "generateMipmap", "getActiveAttrib", "getActiveUniform",
            "getAttachedShaders", "getAttribLocation", "getBufferParameter", "getError", "getExtension",
            "getFramebufferAttachmentParameter", "getParameter", "getProgramInfoLog", "getProgramParameter",
            "getRenderbufferParameter", "getShaderInfoLog", "getShaderParameter", "getShaderPrecisionFormat",
            "getShaderSource", "getSupportedExtensions", "getTexParameter", "getUniform", "getUniformLocation",
            "getVertexAttrib", "getVertexAttribOffset", "hint", "isBuffer", "isContextLost", "isEnabled",
            "isFramebuffer", "isProgram", "isRenderbuffer", "isShader", "isTexture", "lineWidth",
            "linkProgram", "pixelStorei", "polygonOffset", "readPixels", "renderbufferStorage",
            "sampleCoverage", "scissor", "shaderSource", "stencilFunc", "stencilFuncSeparate",
            "stencilMask", "stencilMaskSeparate", "stencilOp", "stencilOpSeparate", "texImage2D",
            "texParameterf", "texParameteri", "texSubImage2D",
            "uniform1f", "uniform1fv", "uniform1i", "uniform1iv",
            "uniform2f", "uniform2fv", "uniform2i", "uniform2iv",
            "uniform3f", "uniform3fv", "uniform3i", "uniform3iv",
            "uniform4f", "uniform4fv", "uniform4i", "uniform4iv",
            "uniformMatrix2fv", "uniformMatrix3fv", "uniformMatrix4fv", "useProgram", "validateProgram",
            "vertexAttrib1f", "vertexAttrib1fv", "vertexAttrib2f", "vertexAttrib2fv",
            "vertexAttrib3f", "vertexAttrib3fv", "vertexAttrib4f", "vertexAttrib4fv",
            "vertexAttribPointer", "viewport",
        ]

        // Complete Khronos WebGL 2.0 additional method IDL.
        let expectedGL2Only: Set<String> = [
            "copyBufferSubData", "getBufferSubData", "blitFramebuffer", "framebufferTextureLayer",
            "getInternalformatParameter", "invalidateFramebuffer", "invalidateSubFramebuffer",
            "readBuffer", "renderbufferStorageMultisample", "texStorage2D", "texStorage3D",
            "texImage3D", "texSubImage3D", "copyTexSubImage3D", "compressedTexImage3D",
            "compressedTexSubImage3D", "getFragDataLocation",
            "uniform1ui", "uniform2ui", "uniform3ui", "uniform4ui",
            "uniform1uiv", "uniform2uiv", "uniform3uiv", "uniform4uiv",
            "uniformMatrix2x3fv", "uniformMatrix3x2fv", "uniformMatrix2x4fv",
            "uniformMatrix4x2fv", "uniformMatrix3x4fv", "uniformMatrix4x3fv",
            "vertexAttribI4i", "vertexAttribI4iv", "vertexAttribI4ui", "vertexAttribI4uiv",
            "vertexAttribIPointer", "vertexAttribDivisor",
            "drawArraysInstanced", "drawElementsInstanced", "drawRangeElements", "drawBuffers",
            "clearBufferfv", "clearBufferiv", "clearBufferuiv", "clearBufferfi",
            "createQuery", "deleteQuery", "isQuery", "beginQuery", "endQuery", "getQuery", "getQueryParameter",
            "createSampler", "deleteSampler", "isSampler", "bindSampler",
            "samplerParameteri", "samplerParameterf", "getSamplerParameter",
            "fenceSync", "isSync", "deleteSync", "clientWaitSync", "waitSync", "getSyncParameter",
            "createTransformFeedback", "deleteTransformFeedback", "isTransformFeedback",
            "bindTransformFeedback", "beginTransformFeedback", "endTransformFeedback",
            "transformFeedbackVaryings", "getTransformFeedbackVarying",
            "pauseTransformFeedback", "resumeTransformFeedback",
            "bindBufferBase", "bindBufferRange", "getIndexedParameter",
            "getUniformIndices", "getActiveUniforms", "getUniformBlockIndex",
            "getActiveUniformBlockParameter", "getActiveUniformBlockName", "uniformBlockBinding",
            "createVertexArray", "deleteVertexArray", "isVertexArray", "bindVertexArray",
        ]

        XCTAssertEqual(expectedGL1.subtracting(gl1), [], "Missing WebGL 1 methods")
        XCTAssertEqual(expectedGL1.subtracting(gl2), [], "WebGL 2 missing WebGL 1 methods")
        XCTAssertEqual(expectedGL2Only.subtracting(gl2), [], "Missing WebGL 2 methods")
        XCTAssertEqual(expectedGL2Only.intersection(gl1), [], "WebGL 2-only methods leaked onto WebGL 1")
    }
}

#if canImport(UIKit) && canImport(CanvasNative)
@testable import CouchKit
import JavaScriptCore
import UIKit

/// Spec-conformance tests for the remaining WebGL 1/2 methods (COUCHK-79 PR5).
@MainActor
final class CouchGLMiscTests: XCTestCase {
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

    func testSampleCoverageOnWebGL1And2() throws {
        for version: Couch3DSurfaceConfig.Version in [.webgl1, .webgl2] {
            try makeGL(version)
            let got = json("""
            const init = [gl.getParameter(gl.SAMPLE_COVERAGE_VALUE), gl.getParameter(gl.SAMPLE_COVERAGE_INVERT), e()];
            gl.sampleCoverage(0.5, true);
            const mid = [gl.getParameter(gl.SAMPLE_COVERAGE_VALUE), gl.getParameter(gl.SAMPLE_COVERAGE_INVERT), e()];
            gl.sampleCoverage(2.5, false);
            const hi = [gl.getParameter(gl.SAMPLE_COVERAGE_VALUE), gl.getParameter(gl.SAMPLE_COVERAGE_INVERT), e()];
            gl.sampleCoverage(-1.0, true);
            const lo = [gl.getParameter(gl.SAMPLE_COVERAGE_VALUE), gl.getParameter(gl.SAMPLE_COVERAGE_INVERT), e()];
            const missingArg = thrown(() => gl.sampleCoverage(0.5));
            return { init, mid, hi, lo, missingArg };
            """)
            XCTAssertEqual(
                got,
                #"{"init":[1,false,0],"mid":[0.5,true,0],"hi":[1,false,0],"lo":[0,true,0],"missingArg":"TypeError"}"#,
                "Failed for \(version)"
            )
        }
    }

    func testSampleCoveragePreservedAcrossHUDComposite() throws {
        try makeGL(.webgl2, compositeHUD: true)
        try XCTSkipIf(!surface.compositesHUD, "HUD compositing unavailable here")

        let set = json("""
        gl.sampleCoverage(0.25, true);
        return [gl.getParameter(gl.SAMPLE_COVERAGE_VALUE), gl.getParameter(gl.SAMPLE_COVERAGE_INVERT), e()];
        """)
        XCTAssertEqual(set, "[0.25,true,0]")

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
        XCTAssertTrue(composited, "HUD compositor should composite normally here")

        let after = json("""
        return [gl.getParameter(gl.SAMPLE_COVERAGE_VALUE), gl.getParameter(gl.SAMPLE_COVERAGE_INVERT), e()];
        """)
        XCTAssertEqual(after, "[0.25,true,0]")
    }

    func testDrawRangeElementsAndValidation() throws {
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
        const p = gl.createProgram();
        gl.attachShader(p, vs); gl.attachShader(p, fs);
        gl.linkProgram(p);
        gl.useProgram(p);

        const vb = gl.createBuffer();
        gl.bindBuffer(gl.ARRAY_BUFFER, vb);
        gl.bufferData(gl.ARRAY_BUFFER, new Float32Array([-1, -1, 3, -1, -1, 3]), gl.STATIC_DRAW);
        gl.enableVertexAttribArray(0);
        gl.vertexAttribPointer(0, 2, gl.FLOAT, false, 0, 0);

        // No ELEMENT_ARRAY_BUFFER bound -> INVALID_OPERATION.
        gl.drawRangeElements(gl.TRIANGLES, 0, 2, 3, gl.UNSIGNED_SHORT, 0);
        const noEab = e();

        const ib = gl.createBuffer();
        gl.bindBuffer(gl.ELEMENT_ARRAY_BUFFER, ib);
        gl.bufferData(gl.ELEMENT_ARRAY_BUFFER, new Uint16Array([0, 1, 2]), gl.STATIC_DRAW);

        // end < start, count < 0, offset < 0 -> INVALID_VALUE.
        gl.drawRangeElements(gl.TRIANGLES, 3, 2, 3, gl.UNSIGNED_SHORT, 0);
        const badRange = e();
        gl.drawRangeElements(gl.TRIANGLES, 0, 2, -1, gl.UNSIGNED_SHORT, 0);
        const negCount = e();
        gl.drawRangeElements(gl.TRIANGLES, 0, 2, 3, gl.UNSIGNED_SHORT, -2);
        const negOffset = e();
        const missing = thrown(() => gl.drawRangeElements(gl.TRIANGLES, 0, 2, 3, gl.UNSIGNED_SHORT));

        // Unaligned offset, out-of-bounds element range, no current program, and attribute-type mismatch -> INVALID_OPERATION.
        gl.drawRangeElements(gl.TRIANGLES, 0, 2, 3, gl.UNSIGNED_SHORT, 1);
        const unalignedOffset = e();
        gl.drawRangeElements(gl.TRIANGLES, 0, 2, 4, gl.UNSIGNED_SHORT, 0);
        const oobCount = e();
        gl.drawRangeElements(gl.TRIANGLES, 0, 2, 3, gl.UNSIGNED_SHORT, 4);
        const oobOffset = e();
        gl.useProgram(null);
        gl.drawRangeElements(gl.TRIANGLES, 0, 2, 3, gl.UNSIGNED_SHORT, 0);
        const noProg = e();

        // Integer shader attribute (used in fragment output so it cannot be optimized out) paired with float generic attribute -> INVALID_OPERATION.
        const vsInt = compile(gl.VERTEX_SHADER, `#version 300 es
          layout(location = 0) in vec2 aPos;
          layout(location = 1) in ivec4 aInt;
          flat out int vInt;
          void main() { vInt = aInt.x; gl_Position = vec4(aPos, 0.0, 1.0); }
        `);
        const fsInt = compile(gl.FRAGMENT_SHADER, `#version 300 es
          precision mediump float;
          flat in int vInt;
          out vec4 o;
          void main() { o = vec4(float(vInt & 1), 1.0, 0.0, 1.0); }
        `);
        const pInt = gl.createProgram();
        gl.attachShader(pInt, vsInt); gl.attachShader(pInt, fsInt);
        gl.linkProgram(pInt);
        gl.useProgram(pInt);
        const pIntReady = gl.getProgramParameter(pInt, gl.LINK_STATUS) === true && e() === 0;
        gl.vertexAttrib4f(1, 1, 2, 3, 4);
        gl.drawRangeElements(gl.TRIANGLES, 0, 2, 3, gl.UNSIGNED_SHORT, 0);
        const attrMismatch = e();

        // Matrix attribute column 1 (location 2) with integer generic attribute -> INVALID_OPERATION.
        const vsMat = compile(gl.VERTEX_SHADER, `#version 300 es
          layout(location = 0) in vec2 aPos;
          layout(location = 1) in mat2 aMat;
          out vec2 vM;
          void main() { vM = aMat * aPos; gl_Position = vec4(aPos, 0.0, 1.0); }
        `);
        const fsMat = compile(gl.FRAGMENT_SHADER, `#version 300 es
          precision mediump float;
          in vec2 vM;
          out vec4 o;
          void main() { o = vec4(vM, 0.0, 1.0); }
        `);
        const pMat = gl.createProgram();
        gl.attachShader(pMat, vsMat); gl.attachShader(pMat, fsMat);
        gl.linkProgram(pMat);
        gl.useProgram(pMat);
        const pMatReady = gl.getProgramParameter(pMat, gl.LINK_STATUS) === true && e() === 0;
        gl.vertexAttrib4f(1, 1, 0, 0, 1);
        gl.vertexAttribI4i(2, 0, 1, 0, 1);
        gl.drawRangeElements(gl.TRIANGLES, 0, 2, 3, gl.UNSIGNED_SHORT, 0);
        const matColMismatch = e();
        gl.vertexAttrib4f(2, 0, 1, 0, 1);

        // Active uniform block backing validation: missing UBO & undersized UBO -> INVALID_OPERATION, valid UBO -> OK.
        const fsUbo = compile(gl.FRAGMENT_SHADER, `#version 300 es
          precision mediump float;
          layout(std140) uniform Block { vec4 uColor; vec4 uExtra; };
          out vec4 o;
          void main() { o = uColor + uExtra * 0.001; }
        `);
        const pUbo = gl.createProgram();
        gl.attachShader(pUbo, vs); gl.attachShader(pUbo, fsUbo);
        gl.linkProgram(pUbo);
        gl.uniformBlockBinding(pUbo, gl.getUniformBlockIndex(pUbo, 'Block'), 0);
        gl.useProgram(pUbo);
        const pUboReady = gl.getProgramParameter(pUbo, gl.LINK_STATUS) === true && e() === 0;
        gl.drawRangeElements(gl.TRIANGLES, 0, 2, 3, gl.UNSIGNED_SHORT, 0);
        const uboMissing = e();
        const smallUbo = gl.createBuffer();
        gl.bindBuffer(gl.UNIFORM_BUFFER, smallUbo);
        gl.bufferData(gl.UNIFORM_BUFFER, 16, gl.STATIC_DRAW); // Block needs 32 bytes
        gl.bindBufferBase(gl.UNIFORM_BUFFER, 0, smallUbo);
        gl.drawRangeElements(gl.TRIANGLES, 0, 2, 3, gl.UNSIGNED_SHORT, 0);
        const uboTooSmall = e();
        gl.bufferData(gl.UNIFORM_BUFFER, 32, gl.STATIC_DRAW);
        gl.drawRangeElements(gl.TRIANGLES, 0, 2, 3, gl.UNSIGNED_SHORT, 0);
        const uboValid = e();
        gl.bindBufferBase(gl.UNIFORM_BUFFER, 0, null);

        gl.useProgram(p);
        gl.viewport(0, 0, 16, 16);
        gl.clearColor(0, 0, 0, 1);
        gl.clear(gl.COLOR_BUFFER_BIT);
        gl.drawRangeElements(gl.TRIANGLES, 0, 2, 3, gl.UNSIGNED_SHORT, 0);
        const px = new Uint8Array(4);
        gl.readPixels(4, 4, 1, 1, gl.RGBA, gl.UNSIGNED_BYTE, px);
        return {
          noEab, badRange, negCount, negOffset, missing,
          unalignedOffset, oobCount, oobOffset, noProg,
          pIntReady, attrMismatch, pMatReady, matColMismatch,
          pUboReady, uboMissing, uboTooSmall, uboValid,
          px: Array.from(px), err: e(),
        };
        """)
        XCTAssertEqual(
            got,
            #"{"noEab":1282,"badRange":1281,"negCount":1281,"negOffset":1281,"missing":"TypeError","unalignedOffset":1282,"oobCount":1282,"oobOffset":1282,"noProg":1282,"pIntReady":true,"attrMismatch":1282,"pMatReady":true,"matColMismatch":1282,"pUboReady":true,"uboMissing":1282,"uboTooSmall":1282,"uboValid":0,"px":[0,255,0,255],"err":0}"#
        )
    }

    func testNonSquareUniformMatricesAndTransposeAndRanges() throws {
        try makeGL(.webgl2)
        let got = json("""
        function compile(type, src) {
          const s = gl.createShader(type);
          gl.shaderSource(s, src);
          gl.compileShader(s);
          if (!gl.getShaderParameter(s, gl.COMPILE_STATUS)) throw new Error(gl.getShaderInfoLog(s));
          return s;
        }
        const vs = compile(gl.VERTEX_SHADER, `#version 300 es
          void main() {
            vec2 p[3] = vec2[3](vec2(-1.0, -1.0), vec2(3.0, -1.0), vec2(-1.0, 3.0));
            gl_Position = vec4(p[gl_VertexID], 0.0, 1.0);
          }
        `);
        const fs = compile(gl.FRAGMENT_SHADER, `#version 300 es
          precision mediump float;
          uniform mat2x3 u23;
          uniform mat3x2 u32;
          uniform mat2x4 u24;
          uniform mat4x2 u42;
          uniform mat3x4 u34;
          uniform mat4x3 u43;
          out vec4 o;
          void main() {
            float s = u23[1][2] + u32[2][1] + u24[1][3] + u42[3][1] + u34[2][3] + u43[3][2];
            o = vec4(s / 100.0, 0.0, 0.0, 1.0);
          }
        `);
        const p = gl.createProgram();
        gl.attachShader(p, vs); gl.attachShader(p, fs);
        gl.linkProgram(p);
        gl.useProgram(p);

        const l23 = gl.getUniformLocation(p, 'u23');
        const l32 = gl.getUniformLocation(p, 'u32');
        const l24 = gl.getUniformLocation(p, 'u24');
        const l42 = gl.getUniformLocation(p, 'u42');
        const l34 = gl.getUniformLocation(p, 'u34');
        const l43 = gl.getUniformLocation(p, 'u43');

        // Plain array + Float32Array + srcOffset/srcLength + transpose=true.
        gl.uniformMatrix2x3fv(l23, false, [1, 2, 3, 4, 5, 6]);
        // Transpose a 3x2 row-major [1,2, 3,4, 5,6] -> column-major mat3x2 (3 cols x 2 rows) = [1,3,5, 2,4,6] wait:
        // In GLSL matCxR has C columns and R rows; row-major input has R rows of C elements:
        // mat3x2 has 3 cols, 2 rows -> row0=[1,2,3], row1=[4,5,6] -> col0=[1,4], col1=[2,5], col2=[3,6].
        gl.uniformMatrix3x2fv(l32, true, new Float32Array([99, 1, 2, 3, 4, 5, 6, 88]), 1, 6);
        gl.uniformMatrix2x4fv(l24, false, new Float32Array([1, 2, 3, 4, 5, 6, 7, 8]));
        gl.uniformMatrix4x2fv(l42, false, [1, 2, 3, 4, 5, 6, 7, 8]);
        gl.uniformMatrix3x4fv(l34, false, new Float32Array([1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12]));
        gl.uniformMatrix4x3fv(l43, false, [1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12]);

        const readbacks = {
          u23: Array.from(gl.getUniform(p, l23)),
          u32: Array.from(gl.getUniform(p, l32)),
          u24: Array.from(gl.getUniform(p, l24)),
          u42: Array.from(gl.getUniform(p, l42)),
          u34: Array.from(gl.getUniform(p, l34)),
          u43: Array.from(gl.getUniform(p, l43)),
          err: e(),
        };

        // Validation: bad length / bad range raise INVALID_VALUE even on null location; valid null is no-op.
        gl.uniformMatrix2x3fv(null, false, [1, 2, 3, 4, 5, 6]);
        const nullValid = e();
        gl.uniformMatrix2x3fv(null, false, [1, 2, 3, 4, 5]);
        const nullBadLen = e();
        gl.uniformMatrix3x4fv(l34, false, new Float32Array(12), 13);
        const badOffset = e();
        gl.uniformMatrix4x2fv(l42, false, new Float32Array(8), 0, 7);
        const badSliceLen = e();
        const badType = thrown(() => gl.uniformMatrix2x3fv({}, false, [1, 2, 3, 4, 5, 6]));
        const badSeq = thrown(() => gl.uniformMatrix2x3fv(l23, false, 42));

        // Wrong-program location and stale relinked location must raise INVALID_OPERATION without mutating uniforms.
        const pOther = gl.createProgram();
        gl.attachShader(pOther, vs); gl.attachShader(pOther, fs);
        gl.linkProgram(pOther);
        const l23Other = gl.getUniformLocation(pOther, 'u23');
        gl.uniformMatrix2x3fv(l23Other, false, [9, 9, 9, 9, 9, 9]);
        const wrongProg = [e(), Array.from(gl.getUniform(p, l23))];

        gl.linkProgram(p);
        gl.useProgram(p);
        gl.uniformMatrix2x3fv(l23, false, [8, 8, 8, 8, 8, 8]);
        const staleGen = e();

        return { readbacks, nullValid, nullBadLen, badOffset, badSliceLen, badType, badSeq, wrongProg, staleGen };
        """)
        XCTAssertEqual(
            got,
            #"{"readbacks":{"u23":[1,2,3,4,5,6],"u32":[1,4,2,5,3,6],"u24":[1,2,3,4,5,6,7,8],"u42":[1,2,3,4,5,6,7,8],"u34":[1,2,3,4,5,6,7,8,9,10,11,12],"u43":[1,2,3,4,5,6,7,8,9,10,11,12],"err":0},"nullValid":0,"nullBadLen":1281,"badOffset":1281,"badSliceLen":1281,"badType":"TypeError","badSeq":"TypeError","wrongProg":[1282,[1,2,3,4,5,6]],"staleGen":1282}"#
        )
    }

    func testVertexAttribI4SettersAndGetVertexAttribRoundTrip() throws {
        try makeGL(.webgl2)
        let got = json("""
        gl.vertexAttribI4i(1, -10, 20, -30, 40);
        const v1 = gl.getVertexAttrib(1, gl.CURRENT_VERTEX_ATTRIB);
        const i4i = [v1 instanceof Int32Array, Array.from(v1), e()];

        gl.vertexAttribI4ui(2, 0, 1, 2147483648, 4294967295);
        const v2 = gl.getVertexAttrib(2, gl.CURRENT_VERTEX_ATTRIB);
        const i4ui = [v2 instanceof Uint32Array, Array.from(v2), e()];

        gl.vertexAttribI4iv(1, new Int32Array([-1, -2, -3, -4, 99]));
        const v3 = gl.getVertexAttrib(1, gl.CURRENT_VERTEX_ATTRIB);
        const i4iv = [v3 instanceof Int32Array, Array.from(v3), e()];

        gl.vertexAttribI4uiv(2, [4294967295, 100, 200, 300, 999]);
        const v4 = gl.getVertexAttrib(2, gl.CURRENT_VERTEX_ATTRIB);
        const i4uiv = [v4 instanceof Uint32Array, Array.from(v4), e()];

        // Switching back to float resets getVertexAttrib return type to Float32Array.
        gl.vertexAttrib4f(1, 1, 2, 3, 4);
        const v5 = gl.getVertexAttrib(1, gl.CURRENT_VERTEX_ATTRIB);
        const backToFloat = [v5 instanceof Float32Array, Array.from(v5), e()];

        // Validation: too short, out-of-range index, missing args, non-sequence.
        gl.vertexAttribI4iv(1, [1, 2, 3]);
        const shortIv = e();
        gl.vertexAttribI4uiv(1, new Uint32Array([1, 2, 3]));
        const shortUiv = e();
        const limit = gl.getParameter(gl.MAX_VERTEX_ATTRIBS);
        gl.vertexAttribI4i(limit, 1, 2, 3, 4);
        const oobIdx = e();
        const typeErrs = [
          thrown(() => gl.vertexAttribI4i(1, 1, 2, 3)),
          thrown(() => gl.vertexAttribI4ui(1, 1, 2, 3)),
          thrown(() => gl.vertexAttribI4iv(1, 42)),
          thrown(() => gl.vertexAttribI4uiv(1, null)),
        ];

        // Real GPU draw reading disabled integer generic attributes.
        function compile(type, src) {
          const s = gl.createShader(type);
          gl.shaderSource(s, src);
          gl.compileShader(s);
          return s;
        }
        const vs = compile(gl.VERTEX_SHADER, `#version 300 es
          layout(location = 1) in ivec4 aI;
          layout(location = 2) in uvec4 aU;
          flat out vec4 vColor;
          void main() {
            vec2 p[3] = vec2[3](vec2(-1.0, -1.0), vec2(3.0, -1.0), vec2(-1.0, 3.0));
            gl_Position = vec4(p[gl_VertexID], 0.0, 1.0);
            vColor = vec4(aI.x == -7 ? 1.0 : 0.0, aU.y == 300u ? 1.0 : 0.0, 0.0, 1.0);
          }
        `);
        const fs = compile(gl.FRAGMENT_SHADER, `#version 300 es
          precision mediump float;
          flat in vec4 vColor;
          out vec4 o;
          void main() { o = vColor; }
        `);
        const prog = gl.createProgram();
        gl.attachShader(prog, vs); gl.attachShader(prog, fs);
        gl.linkProgram(prog);
        gl.useProgram(prog);
        gl.vertexAttribI4i(1, -7, 0, 0, 1);
        gl.vertexAttribI4ui(2, 0, 300, 0, 1);
        gl.viewport(0, 0, 16, 16);
        gl.drawArrays(gl.TRIANGLES, 0, 3);
        const px = new Uint8Array(4);
        gl.readPixels(4, 4, 1, 1, gl.RGBA, gl.UNSIGNED_BYTE, px);

        return { i4i, i4ui, i4iv, i4uiv, backToFloat, shortIv, shortUiv, oobIdx, typeErrs, px: Array.from(px), err: e() };
        """)
        XCTAssertEqual(
            got,
            #"{"i4i":[true,[-10,20,-30,40],0],"i4ui":[true,[0,1,2147483648,4294967295],0],"i4iv":[true,[-1,-2,-3,-4],0],"i4uiv":[true,[4294967295,100,200,300],0],"backToFloat":[true,[1,2,3,4],0],"shortIv":1281,"shortUiv":1281,"oobIdx":1281,"typeErrs":["TypeError","TypeError","TypeError","TypeError"],"px":[255,255,0,255],"err":0}"#
        )
    }

    func testCopyBufferSubDataAndConflictGuards() throws {
        try makeGL(.webgl2)
        let got = json("""
        const src = gl.createBuffer();
        const dst = gl.createBuffer();
        gl.bindBuffer(gl.COPY_READ_BUFFER, src);
        gl.bufferData(gl.COPY_READ_BUFFER, new Uint32Array([10, 20, 30, 40]), gl.STATIC_COPY);
        gl.bindBuffer(gl.COPY_WRITE_BUFFER, dst);
        gl.bufferData(gl.COPY_WRITE_BUFFER, 16, gl.STATIC_COPY);

        // Cross-buffer copy of middle 2 uints (bytes 4..12) to dst offset 4.
        gl.copyBufferSubData(gl.COPY_READ_BUFFER, gl.COPY_WRITE_BUFFER, 4, 4, 8);
        const outDst = new Uint32Array(4);
        gl.getBufferSubData(gl.COPY_WRITE_BUFFER, 0, outDst);
        const crossCopy = [Array.from(outDst), e()];

        // Non-overlapping same-buffer copy (first 8 bytes -> last 8 bytes).
        gl.copyBufferSubData(gl.COPY_READ_BUFFER, gl.COPY_READ_BUFFER, 0, 8, 8);
        const outSelf = new Uint32Array(4);
        gl.getBufferSubData(gl.COPY_READ_BUFFER, 0, outSelf);
        const selfCopy = [Array.from(outSelf), e()];

        // Zero-size copy is valid.
        gl.copyBufferSubData(gl.COPY_READ_BUFFER, gl.COPY_WRITE_BUFFER, 16, 16, 0);
        const zeroCopy = e();

        // Overlapping same-buffer copy and out-of-bounds/negative args -> INVALID_VALUE.
        gl.copyBufferSubData(gl.COPY_READ_BUFFER, gl.COPY_READ_BUFFER, 0, 4, 8);
        const overlapErr = e();
        gl.copyBufferSubData(gl.COPY_READ_BUFFER, gl.COPY_WRITE_BUFFER, -4, 0, 4);
        const negErr = e();
        gl.copyBufferSubData(gl.COPY_READ_BUFFER, gl.COPY_WRITE_BUFFER, 12, 0, 8);
        const oobErr = e();

        // Bad target -> INVALID_ENUM.
        gl.copyBufferSubData(0x9999, gl.COPY_WRITE_BUFFER, 0, 0, 4);
        const badTarget = e();

        // Classified ELEMENT_ARRAY_BUFFERs may bind to COPY_READ/COPY_WRITE and copy to each other,
        // while copying between an element buffer and a non-element buffer (even via COPY_* targets) raises INVALID_OPERATION.
        const eb1 = gl.createBuffer();
        const eb2 = gl.createBuffer();
        gl.bindBuffer(gl.ELEMENT_ARRAY_BUFFER, eb1);
        gl.bufferData(gl.ELEMENT_ARRAY_BUFFER, new Uint16Array([1, 2, 3, 4]), gl.STATIC_DRAW);
        gl.bindBuffer(gl.ELEMENT_ARRAY_BUFFER, eb2);
        gl.bufferData(gl.ELEMENT_ARRAY_BUFFER, 8, gl.STATIC_DRAW);
        gl.bindBuffer(gl.COPY_READ_BUFFER, eb1);
        gl.bindBuffer(gl.COPY_WRITE_BUFFER, eb2);
        gl.copyBufferSubData(gl.COPY_READ_BUFFER, gl.COPY_WRITE_BUFFER, 0, 0, 8);
        const elemViaCopyOut = new Uint16Array(4);
        gl.getBufferSubData(gl.COPY_WRITE_BUFFER, 0, elemViaCopyOut);
        const elemViaCopy = [Array.from(elemViaCopyOut), e()];

        // Fresh buffer first bound to COPY_READ_BUFFER is assigned other-data kind and cannot subsequently bind to ELEMENT_ARRAY_BUFFER.
        const copyFirst = gl.createBuffer();
        gl.bindBuffer(gl.COPY_READ_BUFFER, copyFirst);
        gl.bindBuffer(gl.ELEMENT_ARRAY_BUFFER, copyFirst);
        const copyFirstThenElem = e();
        gl.deleteBuffer(copyFirst);

        // Non-element buffer `dst` (already classified other-data by COPY_WRITE_BUFFER) vs element buffer `eb1` on COPY_READ_BUFFER -> INVALID_OPERATION.
        gl.bindBuffer(gl.COPY_READ_BUFFER, eb1);
        gl.bindBuffer(gl.COPY_WRITE_BUFFER, dst);
        gl.copyBufferSubData(gl.COPY_READ_BUFFER, gl.COPY_WRITE_BUFFER, 0, 0, 4);
        const elemToNonElemViaCopy = e();

        // Restore non-element `src`/`dst` on COPY_READ/COPY_WRITE and test indexed TF + double-bound generic TF conflicts.
        gl.bindBuffer(gl.COPY_READ_BUFFER, src);
        gl.bindBuffer(gl.COPY_WRITE_BUFFER, dst);
        gl.bindBufferBase(gl.TRANSFORM_FEEDBACK_BUFFER, 0, src);
        gl.copyBufferSubData(gl.COPY_READ_BUFFER, gl.COPY_WRITE_BUFFER, 0, 0, 4);
        const tfConflict = e();
        // Double-bound `src` (indexed TF + generic TF + ARRAY_BUFFER/COPY_READ_BUFFER) copied via generic TF -> INVALID_OPERATION.
        gl.bindBuffer(gl.ARRAY_BUFFER, src);
        gl.copyBufferSubData(gl.TRANSFORM_FEEDBACK_BUFFER, gl.COPY_WRITE_BUFFER, 0, 0, 4);
        const tfDoubleBoundGeneric = e();
        gl.bindBuffer(gl.ARRAY_BUFFER, null);
        gl.bindBuffer(gl.COPY_READ_BUFFER, null);
        gl.bindBufferBase(gl.TRANSFORM_FEEDBACK_BUFFER, 0, null);

        return {
          crossCopy, selfCopy, zeroCopy, overlapErr, negErr, oobErr, badTarget,
          elemViaCopy, copyFirstThenElem, elemToNonElemViaCopy, tfConflict, tfDoubleBoundGeneric,
        };
        """)
        XCTAssertEqual(
            got,
            #"{"crossCopy":[[0,20,30,0],0],"selfCopy":[[10,20,10,20],0],"zeroCopy":0,"overlapErr":1281,"negErr":1281,"oobErr":1281,"badTarget":1280,"elemViaCopy":[[1,2,3,4],0],"copyFirstThenElem":1282,"elemToNonElemViaCopy":1282,"tfConflict":1282,"tfDoubleBoundGeneric":1282}"#
        )
    }

    func testCopyBufferSubDataPreservesKindAcrossWrapperGC() throws {
        try makeGL(.webgl2)
        let setup = json("""
        const dst = gl.createBuffer();
        gl.bindBuffer(gl.COPY_WRITE_BUFFER, dst);
        gl.bufferData(gl.COPY_WRITE_BUFFER, 16, gl.STATIC_COPY);
        globalThis.__copyDst = dst;

        globalThis.__elemCopyRef = (function () {
          const eb = gl.createBuffer();
          gl.bindBuffer(gl.ELEMENT_ARRAY_BUFFER, eb);
          gl.bufferData(gl.ELEMENT_ARRAY_BUFFER, new Uint16Array([1, 2, 3, 4]), gl.STATIC_DRAW);
          gl.bindBuffer(gl.ELEMENT_ARRAY_BUFFER, null);
          gl.bindBuffer(gl.COPY_READ_BUFFER, eb);
          return new WeakRef(eb);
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
            if ctx.evaluateScript("globalThis.__elemCopyRef.deref() === undefined")?.toBool() == true {
                break
            }
        }

        let afterGC = json("""
        const collected = globalThis.__elemCopyRef.deref() === undefined;
        // Reap collected handles before copying; element kind on COPY_READ_BUFFER must still reject copy into non-element COPY_WRITE_BUFFER.
        gl.copyBufferSubData(gl.COPY_READ_BUFFER, gl.COPY_WRITE_BUFFER, 0, 0, 4);
        return { collected, err: e() };
        """)
        XCTAssertEqual(afterGC, #"{"collected":true,"err":1282}"#)
    }

    func testGetIndexedParameterIdentityRangeGCAndFailedBindKind() throws {
        try makeGL(.webgl2)
        let setup = json("""
        const align = gl.getParameter(gl.UNIFORM_BUFFER_OFFSET_ALIGNMENT);
        const ubo = gl.createBuffer();
        ubo._tag = 'ubo';
        gl.bindBuffer(gl.UNIFORM_BUFFER, ubo);
        gl.bufferData(gl.UNIFORM_BUFFER, Math.max(align * 2, 256), gl.STATIC_DRAW);
        gl.bindBuffer(gl.UNIFORM_BUFFER, null);

        const tf1 = gl.createTransformFeedback();
        const tf2 = gl.createTransformFeedback();
        const tfb1 = gl.createBuffer(); tfb1._tag = 'tfb1';
        const tfb2 = gl.createBuffer(); tfb2._tag = 'tfb2';
        gl.bindBuffer(gl.TRANSFORM_FEEDBACK_BUFFER, tfb1);
        gl.bufferData(gl.TRANSFORM_FEEDBACK_BUFFER, 64, gl.STATIC_READ);
        gl.bindBuffer(gl.TRANSFORM_FEEDBACK_BUFFER, tfb2);
        gl.bufferData(gl.TRANSFORM_FEEDBACK_BUFFER, 64, gl.STATIC_READ);
        gl.bindBuffer(gl.TRANSFORM_FEEDBACK_BUFFER, null);

        gl.bindBufferRange(gl.UNIFORM_BUFFER, 0, ubo, align, 32);
        const uboCheck = [
          gl.getIndexedParameter(gl.UNIFORM_BUFFER_BINDING, 0) === ubo,
          gl.getIndexedParameter(gl.UNIFORM_BUFFER_START, 0) === align,
          gl.getIndexedParameter(gl.UNIFORM_BUFFER_SIZE, 0) === 32,
          e(),
        ];

        gl.bindTransformFeedback(gl.TRANSFORM_FEEDBACK, tf1);
        gl.bindBufferRange(gl.TRANSFORM_FEEDBACK_BUFFER, 0, tfb1, 8, 24);
        gl.bindTransformFeedback(gl.TRANSFORM_FEEDBACK, tf2);
        gl.bindBufferBase(gl.TRANSFORM_FEEDBACK_BUFFER, 0, tfb2);
        const tf2Check = [
          gl.getIndexedParameter(gl.TRANSFORM_FEEDBACK_BUFFER_BINDING, 0) === tfb2,
          gl.getIndexedParameter(gl.TRANSFORM_FEEDBACK_BUFFER_START, 0),
          gl.getIndexedParameter(gl.TRANSFORM_FEEDBACK_BUFFER_SIZE, 0),
          e(),
        ];
        gl.bindTransformFeedback(gl.TRANSFORM_FEEDBACK, tf1);
        const tf1Check = [
          gl.getIndexedParameter(gl.TRANSFORM_FEEDBACK_BUFFER_BINDING, 0) === tfb1,
          gl.getIndexedParameter(gl.TRANSFORM_FEEDBACK_BUFFER_START, 0),
          gl.getIndexedParameter(gl.TRANSFORM_FEEDBACK_BUFFER_SIZE, 0),
          e(),
        ];

        // Validation: invalid target -> INVALID_ENUM, out-of-range index -> INVALID_VALUE.
        const badTarget = [gl.getIndexedParameter(gl.ARRAY_BUFFER_BINDING, 0), e()];
        const uboLimit = gl.getParameter(gl.MAX_UNIFORM_BUFFER_BINDINGS);
        const oobUbo = [gl.getIndexedParameter(gl.UNIFORM_BUFFER_BINDING, uboLimit), e()];
        const tfLimit = gl.getParameter(gl.MAX_TRANSFORM_FEEDBACK_SEPARATE_ATTRIBS);
        const oobTf = [gl.getIndexedParameter(gl.TRANSFORM_FEEDBACK_BUFFER_BINDING, tfLimit), e()];

        // Failed initial bindBufferRange (negative offset / out-of-range index) must NOT latch non-element kind.
        const fresh = gl.createBuffer();
        gl.bindBufferRange(gl.UNIFORM_BUFFER, 0, fresh, -4, 16);
        const failNeg = e();
        gl.bindBufferBase(gl.UNIFORM_BUFFER, uboLimit, fresh);
        const failIdx = e();
        gl.bindBuffer(gl.ELEMENT_ARRAY_BUFFER, fresh);
        const bindAsElemAfterFailedIndexed = e();
        gl.bindBuffer(gl.ELEMENT_ARRAY_BUFFER, null);
        gl.deleteBuffer(fresh);

        // Keep tf1 bound and drop local JS refs to ubo & tfb1 to test GC retention.
        globalThis.__tf1Keep = tf1;
        globalThis.__unboundBufRefs = [];
        for (let i = 0; i < 64; i++) globalThis.__unboundBufRefs.push(new WeakRef(gl.createBuffer()));
        gl.deleteTransformFeedback(tf2);
        gl.deleteBuffer(tfb2);

        return { uboCheck, tf2Check, tf1Check, badTarget, oobUbo, oobTf, failNeg, failIdx, bindAsElemAfterFailedIndexed };
        """)
        XCTAssertEqual(
            setup,
            #"{"uboCheck":[true,true,true,0],"tf2Check":[true,0,0,0],"tf1Check":[true,8,24,0],"badTarget":[null,1280],"oobUbo":[null,1281],"oobTf":[null,1281],"failNeg":1281,"failIdx":1281,"bindAsElemAfterFailedIndexed":0}"#
        )

        for _ in 0..<16 {
            autoreleasepool {
                ctx.evaluateScript("(() => { var a = []; for (let i = 0; i < 50000; i++) a.push({ i }); a = null; })()")
            }
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.02))
            JSGarbageCollect(ctx.jsGlobalContextRef)
            if ctx.evaluateScript("globalThis.__unboundBufRefs.some(r => r.deref() === undefined)")?.toBool() == true {
                break
            }
        }

        let afterGC = json("""
        const u = gl.getIndexedParameter(gl.UNIFORM_BUFFER_BINDING, 0);
        const t = gl.getIndexedParameter(gl.TRANSFORM_FEEDBACK_BUFFER_BINDING, 0);
        let collected = 0;
        for (const r of globalThis.__unboundBufRefs) if (r.deref() === undefined) collected++;
        // Deleting bound indexed buffers clears the indexed slots to null.
        gl.deleteBuffer(u);
        gl.deleteBuffer(t);
        const cleared = [
          gl.getIndexedParameter(gl.UNIFORM_BUFFER_BINDING, 0),
          gl.getIndexedParameter(gl.TRANSFORM_FEEDBACK_BUFFER_BINDING, 0),
          e(),
        ];
        return {
          uOk: u instanceof WebGLBuffer && u._tag === 'ubo',
          tOk: t instanceof WebGLBuffer && t._tag === 'tfb1',
          anyCollected: collected > 0,
          cleared,
        };
        """)
        XCTAssertEqual(afterGC, #"{"uOk":true,"tOk":true,"anyCollected":true,"cleared":[null,null,0]}"#)
    }

    func testGetInternalformatParameter() throws {
        try makeGL(.webgl2)
        let got = json("""
        const rgba8 = gl.getInternalformatParameter(gl.RENDERBUFFER, gl.RGBA8, gl.SAMPLES);
        const isDescending = (a) => {
          for (let i = 1; i < a.length; i++) if (a[i] >= a[i - 1]) return false;
          return true;
        };
        const rgba8Ok = [
          rgba8 instanceof Int32Array,
          rgba8.length > 0 && rgba8[0] >= 4,
          isDescending(rgba8),
          e(),
        ];
        const depth = gl.getInternalformatParameter(gl.RENDERBUFFER, gl.DEPTH24_STENCIL8, gl.SAMPLES);
        const depthOk = [depth instanceof Int32Array, depth.length > 0, isDescending(depth), e()];

        // Integer format is valid renderbuffer internalformat (returns Int32Array, often empty).
        const iFmt = gl.getInternalformatParameter(gl.RENDERBUFFER, gl.RGBA8I, gl.SAMPLES);
        const intOk = [iFmt instanceof Int32Array, e()];

        // Float format gated behind EXT_color_buffer_float.
        const fBefore = [gl.getInternalformatParameter(gl.RENDERBUFFER, gl.RGBA32F, gl.SAMPLES), e()];
        const ext = gl.getExtension('EXT_color_buffer_float');
        let fAfter = [true, 0];
        if (ext) {
          const r = gl.getInternalformatParameter(gl.RENDERBUFFER, gl.RGBA32F, gl.SAMPLES);
          fAfter = [r instanceof Int32Array, e()];
        }

        // Invalid target, pname, or non-renderable internalformat -> INVALID_ENUM + null.
        const badTarget = [gl.getInternalformatParameter(gl.TEXTURE_2D, gl.RGBA8, gl.SAMPLES), e()];
        const badPname = [gl.getInternalformatParameter(gl.RENDERBUFFER, gl.RGBA8, gl.MAX_SAMPLES), e()];
        const badFmtUnsized = [gl.getInternalformatParameter(gl.RENDERBUFFER, gl.RGBA, gl.SAMPLES), e()];
        const badFmtNonRender = [gl.getInternalformatParameter(gl.RENDERBUFFER, gl.RGB16F, gl.SAMPLES), e()];

        return { rgba8Ok, depthOk, intOk, fBefore, fAfter, badTarget, badPname, badFmtUnsized, badFmtNonRender };
        """)
        XCTAssertEqual(
            got,
            #"{"rgba8Ok":[true,true,true,0],"depthOk":[true,true,true,0],"intOk":[true,0],"fBefore":[null,1280],"fAfter":[true,0],"badTarget":[null,1280],"badPname":[null,1280],"badFmtUnsized":[null,1280],"badFmtNonRender":[null,1280]}"#
        )
    }

    func testGetFragDataLocationAndWebGL1Rejection() throws {
        try makeGL(.webgl2)
        let got = json("""
        function compile(type, src) {
          const s = gl.createShader(type);
          gl.shaderSource(s, src);
          gl.compileShader(s);
          return s;
        }
        const vs = compile(gl.VERTEX_SHADER, `#version 300 es
          void main() { gl_Position = vec4(0.0); }
        `);
        const fs = compile(gl.FRAGMENT_SHADER, `#version 300 es
          precision mediump float;
          layout(location = 0) out vec4 oColor;
          layout(location = 1) out vec4 oNormal;
          void main() { oColor = vec4(1.0); oNormal = vec4(0.5); }
        `);
        const p = gl.createProgram();
        gl.attachShader(p, vs); gl.attachShader(p, fs);
        const unlinked = [gl.getFragDataLocation(p, 'oColor'), e()];
        gl.linkProgram(p);
        const linked = [
          gl.getFragDataLocation(p, 'oColor'),
          gl.getFragDataLocation(p, 'oNormal'),
          gl.getFragDataLocation(p, 'missingOut'),
          gl.getFragDataLocation(p, 'gl_FragColor'),
          e(),
        ];
        const badType = thrown(() => gl.getFragDataLocation({}, 'oColor'));
        gl.deleteProgram(p);
        const deleted = [gl.getFragDataLocation(p, 'oColor'), e()];
        return { unlinked, linked, badType, deleted };
        """)
        XCTAssertEqual(
            got,
            #"{"unlinked":[-1,1282],"linked":[0,1,-1,-1,0],"badType":"TypeError","deleted":[-1,1281]}"#
        )

        // All 15 WebGL 2-only PR5 methods must be absent on WebGL 1 and throw Illegal invocation even with full valid arity.
        try makeGL(.webgl1)
        let gl1Got = json("""
        const p1 = gl.createProgram();
        const cases = [
          ['drawRangeElements', [gl.TRIANGLES, 0, 2, 3, gl.UNSIGNED_SHORT, 0]],
          ['copyBufferSubData', [gl.ARRAY_BUFFER, gl.ARRAY_BUFFER, 0, 0, 4]],
          ['getIndexedParameter', [0x8A28, 0]],
          ['getInternalformatParameter', [gl.RENDERBUFFER, 0x8058, 0x80A9]],
          ['getFragDataLocation', [p1, 'oColor']],
          ['uniformMatrix2x3fv', [null, false, new Float32Array(6)]],
          ['uniformMatrix3x2fv', [null, false, new Float32Array(6)]],
          ['uniformMatrix2x4fv', [null, false, new Float32Array(8)]],
          ['uniformMatrix4x2fv', [null, false, new Float32Array(8)]],
          ['uniformMatrix3x4fv', [null, false, new Float32Array(12)]],
          ['uniformMatrix4x3fv', [null, false, new Float32Array(12)]],
          ['vertexAttribI4i', [0, 1, 2, 3, 4]],
          ['vertexAttribI4ui', [0, 1, 2, 3, 4]],
          ['vertexAttribI4iv', [0, [1, 2, 3, 4]]],
          ['vertexAttribI4uiv', [0, [1, 2, 3, 4]]],
        ];
        const absent = cases.every(([m]) => gl[m] === undefined);
        const illegal = cases.every(([m, args]) => {
          try { WebGL2RenderingContext.prototype[m].apply(gl, args); return false; }
          catch (x) { return x && x.name === 'TypeError' && String(x.message).includes('Illegal invocation'); }
        });
        gl.deleteProgram(p1);
        return { absent, illegal };
        """)
        XCTAssertEqual(gl1Got, #"{"absent":true,"illegal":true}"#)
    }
}
#endif
