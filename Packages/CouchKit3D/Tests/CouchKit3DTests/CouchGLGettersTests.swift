import XCTest
import CouchGLShim
@testable import CouchKit3D

final class CouchGLGettersSurfaceTests: XCTestCase {
    private func methodNames(version: Int32) -> [String] {
        var names: [String] = []
        guard var cursor = couch_gl_method_names(version) else { return names }
        while let c = cursor.pointee {
            names.append(String(cString: c))
            cursor = cursor.advanced(by: 1)
        }
        return names
    }

    func testGettersAndIsMethodsRegistered() {
        let gl1 = Set(methodNames(version: 1))
        let gl2 = Set(methodNames(version: 2))
        let both = [
            "validateProgram", "getAttachedShaders", "getUniform",
            "getVertexAttrib", "getVertexAttribOffset",
            "getBufferParameter", "getRenderbufferParameter",
            "getFramebufferAttachmentParameter",
            "isBuffer", "isFramebuffer", "isProgram", "isRenderbuffer",
            "isShader", "isTexture",
        ]
        for name in both {
            XCTAssertTrue(gl1.contains(name), "WebGL 1 missing \(name)")
            XCTAssertTrue(gl2.contains(name), "WebGL 2 missing \(name)")
        }
        XCTAssertFalse(gl1.contains("isVertexArray"), "WebGL 1 must not expose isVertexArray")
        XCTAssertTrue(gl2.contains("isVertexArray"), "WebGL 2 missing isVertexArray")
    }

    func testHandleMetadataRoundTrip() {
        let ownerA: UInt32 = 910_001
        let ownerB: UInt32 = 910_002
        let id = couch_gl_handle_new(Int32(COUCH_GL_HANDLE_UNIFORM_LOCATION.rawValue), ownerA, 7)
        XCTAssertGreaterThan(id, 0)
        couch_gl_handle_set_meta(id, 42, 3)

        var name: Int64 = -1
        var m0: UInt32 = 0
        var m1: UInt32 = 0
        XCTAssertTrue(couch_gl_handle_get_meta(id, Int32(COUCH_GL_HANDLE_UNIFORM_LOCATION.rawValue), ownerA, &name, &m0, &m1))
        XCTAssertEqual(name, 7)
        XCTAssertEqual(m0, 42)
        XCTAssertEqual(m1, 3)

        // Wrong owner or kind must fail.
        XCTAssertFalse(couch_gl_handle_get_meta(id, Int32(COUCH_GL_HANDLE_UNIFORM_LOCATION.rawValue), ownerB, &name, &m0, &m1))
        XCTAssertFalse(couch_gl_handle_get_meta(id, Int32(COUCH_GL_HANDLE_PROGRAM.rawValue), ownerA, &name, &m0, &m1))

        couch_gl_handle_invalidate(id)
        XCTAssertFalse(couch_gl_handle_get_meta(id, Int32(COUCH_GL_HANDLE_UNIFORM_LOCATION.rawValue), ownerA, &name, &m0, &m1))
        couch_gl_handle_release(id)
    }
}

#if canImport(UIKit) && canImport(CanvasNative)
import JavaScriptCore
import UIKit

/// Spec-conformance tests for WebGL 1/2 inspection getters, `is*` predicates, and `validateProgram` (COUCHK-79).
@MainActor
final class CouchGLGettersTests: XCTestCase {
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

    private func makeForeignGL(_ version: Couch3DSurfaceConfig.Version, globalName: String) throws -> (Couch3DSurface, UIView) {
        let s2 = Couch3DSurface(config: Couch3DSurfaceConfig(version: version, antialias: false, globalName: globalName))
        let h2 = UIView(frame: CGRect(x: 0, y: 0, width: 8, height: 8))
        s2.mount(in: h2)
        s2.install(into: ctx)
        try XCTSkipIf(s2.activeVersion != version, "CanvasNative could not create secondary \(version) context")
        return (s2, h2)
    }

    func testIsPredicatesWebGL2AndForeignContext() throws {
        try makeGL(.webgl2)
        let (s2, h2) = try makeForeignGL(.webgl2, globalName: "gl2")
        defer { _ = (s2, h2) }

        let got = json("""
        const buf = gl.createBuffer();
        const fb = gl.createFramebuffer();
        const rb = gl.createRenderbuffer();
        const tex = gl.createTexture();
        const vao = gl.createVertexArray();
        const sh = gl.createShader(gl.VERTEX_SHADER);
        const prog = gl.createProgram();

        const beforeBind = [
          gl.isBuffer(buf), gl.isFramebuffer(fb), gl.isRenderbuffer(rb),
          gl.isTexture(tex), gl.isVertexArray(vao),
          gl.isShader(sh), gl.isProgram(prog),
        ];

        gl.bindBuffer(gl.ARRAY_BUFFER, buf);
        gl.bindFramebuffer(gl.FRAMEBUFFER, fb);
        gl.bindRenderbuffer(gl.RENDERBUFFER, rb);
        gl.bindTexture(gl.TEXTURE_2D, tex);
        gl.bindVertexArray(vao);

        const afterBind = [
          gl.isBuffer(buf), gl.isFramebuffer(fb), gl.isRenderbuffer(rb),
          gl.isTexture(tex), gl.isVertexArray(vao),
          gl.isShader(sh), gl.isProgram(prog),
        ];

        // Foreign context objects return false with NO_ERROR.
        const fBuf = gl2.createBuffer(); gl2.bindBuffer(gl2.ARRAY_BUFFER, fBuf);
        const fProg = gl2.createProgram();
        const fVao = gl2.createVertexArray(); gl2.bindVertexArray(fVao);
        const foreign = [gl.isBuffer(fBuf), gl.isProgram(fProg), gl.isVertexArray(fVao), e()];

        // Null / undefined return false with NO_ERROR.
        const nullish = [
          gl.isBuffer(null), gl.isBuffer(undefined),
          gl.isFramebuffer(null), gl.isRenderbuffer(null),
          gl.isTexture(null), gl.isShader(null), gl.isProgram(null), gl.isVertexArray(null),
          e(),
        ];

        // Wrong types / missing args throw TypeError.
        const types = [
          thrown(() => gl.isBuffer()),
          thrown(() => gl.isBuffer(tex)),
          thrown(() => gl.isTexture(buf)),
          thrown(() => gl.isProgram(sh)),
          thrown(() => gl.isShader(prog)),
          thrown(() => gl.isFramebuffer({})),
          thrown(() => gl.isRenderbuffer(123)),
          thrown(() => gl.isVertexArray(buf)),
        ];

        gl.deleteBuffer(buf);
        gl.deleteFramebuffer(fb);
        gl.deleteRenderbuffer(rb);
        gl.deleteTexture(tex);
        gl.deleteVertexArray(vao);
        gl.deleteShader(sh);
        gl.deleteProgram(prog);

        const afterDelete = [
          gl.isBuffer(buf), gl.isFramebuffer(fb), gl.isRenderbuffer(rb),
          gl.isTexture(tex), gl.isVertexArray(vao),
          gl.isShader(sh), gl.isProgram(prog),
          e(),
        ];

        return { beforeBind, afterBind, foreign, nullish, types, afterDelete };
        """)

        let expected = #"{"beforeBind":[false,false,false,false,false,true,true],"afterBind":[true,true,true,true,true,true,true],"foreign":[false,false,false,0],"nullish":[false,false,false,false,false,false,false,false,0],"types":["TypeError","TypeError","TypeError","TypeError","TypeError","TypeError","TypeError","TypeError"],"afterDelete":[false,false,false,false,false,false,false,0]}"#
        XCTAssertEqual(got, expected)
    }

    func testValidateProgramAndGetAttachedShaders() throws {
        try makeGL(.webgl2)
        let (s2, h2) = try makeForeignGL(.webgl2, globalName: "gl2")
        defer { _ = (s2, h2) }

        let got = json("""
        const vs = gl.createShader(gl.VERTEX_SHADER);
        gl.shaderSource(vs, '#version 300 es\\nvoid main(){gl_Position=vec4(0.0);}');
        gl.compileShader(vs);
        const fs = gl.createShader(gl.FRAGMENT_SHADER);
        gl.shaderSource(fs, '#version 300 es\\nprecision mediump float;out vec4 o;void main(){o=vec4(1.0);}');
        gl.compileShader(fs);
        const p = gl.createProgram();

        const initAttached = gl.getAttachedShaders(p).length;
        gl.attachShader(p, vs);
        gl.attachShader(p, fs);
        const attached = gl.getAttachedShaders(p);
        const exactMatch = attached.length === 2 && attached.includes(vs) && attached.includes(fs);

        gl.linkProgram(p);
        gl.validateProgram(p);
        const valid = [gl.getProgramParameter(p, gl.VALIDATE_STATUS), e()];

        // Deleting a shader while still attached keeps it in getAttachedShaders(p) with === identity,
        // and detachShader(p, vs) MUST still detach that flagged shader cleanly (ES 2.0 §2.10).
        gl.deleteShader(vs);
        __gc();
        const afterDelVs = gl.getAttachedShaders(p);
        const stillHasVs = afterDelVs.length === 2 && afterDelVs.includes(vs) && afterDelVs.includes(fs) && !gl.isShader(vs);
        gl.detachShader(p, vs);
        const afterDetachDeletedVs = gl.getAttachedShaders(p);
        const detachedDeletedOk = afterDetachDeletedVs.length === 1 && afterDetachDeletedVs[0] === fs && e() === 0;
        // Detaching an already-detached deleted shader must raise INVALID_OPERATION.
        gl.detachShader(p, vs);
        const doubleDetachDeletedErr = e();

        // Anonymous attached shader survives GC via program attachment tracking.
        const pGC = gl.createProgram();
        (() => {
          const s = gl.createShader(gl.VERTEX_SHADER);
          s._tag = 'gc-sh';
          gl.attachShader(pGC, s);
        })();
        __gc();
        const gcAttached = gl.getAttachedShaders(pGC);
        const gcAlive = gcAttached.length === 1 && (gcAttached[0] instanceof WebGLShader) && gcAttached[0]._tag === 'gc-sh';

        gl.detachShader(p, fs);
        const afterDetach = gl.getAttachedShaders(p);
        const detachedOk = afterDetach.length === 0;

        // Foreign and deleted program errors + TypeErrors.
        const fProg = gl2.createProgram();
        const foreignAttach = [gl.getAttachedShaders(fProg), e()];
        gl.validateProgram(fProg);
        const foreignVal = e();

        gl.deleteProgram(p);
        const delAttach = [gl.getAttachedShaders(p), e()];
        gl.validateProgram(p);
        const delVal = e();

        const types = [
          thrown(() => gl.validateProgram()),
          thrown(() => gl.validateProgram(null)),
          thrown(() => gl.validateProgram(fs)),
          thrown(() => gl.getAttachedShaders()),
          thrown(() => gl.getAttachedShaders(null)),
          thrown(() => gl.getAttachedShaders({})),
        ];

        return { initAttached, exactMatch, valid, stillHasVs, detachedDeletedOk, doubleDetachDeletedErr, gcAlive, detachedOk, foreignAttach, foreignVal, delAttach, delVal, types };
        """)

        let expected = #"{"initAttached":0,"exactMatch":true,"valid":[true,0],"stillHasVs":true,"detachedDeletedOk":true,"doubleDetachDeletedErr":1282,"gcAlive":true,"detachedOk":true,"foreignAttach":[null,1282],"foreignVal":1282,"delAttach":[null,1281],"delVal":1281,"types":["TypeError","TypeError","TypeError","TypeError","TypeError","TypeError"]}"#
        XCTAssertEqual(got, expected)
    }

    func testGetUniformAllWebGL2TypesAndValidation() throws {
        try makeGL(.webgl2)
        let (s2, h2) = try makeForeignGL(.webgl2, globalName: "gl2")
        defer { _ = (s2, h2) }

        let got = json("""
        function buildProg(frag) {
          const vs = gl.createShader(gl.VERTEX_SHADER);
          gl.shaderSource(vs, '#version 300 es\\nvoid main(){gl_Position=vec4(0.0);}');
          gl.compileShader(vs);
          const fs = gl.createShader(gl.FRAGMENT_SHADER);
          gl.shaderSource(fs, frag);
          gl.compileShader(fs);
          const p = gl.createProgram();
          gl.attachShader(p, vs); gl.attachShader(p, fs);
          gl.linkProgram(p);
          return p;
        }
        const p = buildProg(`#version 300 es
          precision highp float;
          precision highp int;
          uniform float uF;
          uniform vec2 uV2;
          uniform vec3 uV3;
          uniform vec4 uV4;
          uniform mat2 uM2;
          uniform mat3 uM3;
          uniform mat4 uM4;
          uniform mat2x3 uM23;
          uniform int uI;
          uniform ivec2 uIV2;
          uniform ivec3 uIV3;
          uniform ivec4 uIV4;
          uniform uint uU;
          uniform uvec2 uUV2;
          uniform uvec3 uUV3;
          uniform uvec4 uUV4;
          uniform bool uB;
          uniform bvec2 uBV2;
          uniform bvec3 uBV3;
          uniform bvec4 uBV4;
          uniform sampler2D uTex;
          uniform float uArr[3];
          out vec4 o;
          void main() {
            float acc = uF + uV2.x + uV3.y + uV4.z + uM2[0][0] + uM3[0][0] + uM4[0][0] + uM23[1][2]
                      + float(uI + uIV2.x + uIV3.y + uIV4.z)
                      + float(uU + uUV2.x + uUV3.y + uUV4.z)
                      + (uB ? 1.0 : 0.0) + (uBV2.x ? 1.0 : 0.0) + (uBV3.y ? 1.0 : 0.0) + (uBV4.z ? 1.0 : 0.0)
                      + uArr[0] + uArr[1] + uArr[2]
                      + texture(uTex, vec2(0.5)).r;
            o = vec4(acc);
          }`);
        gl.useProgram(p);
        const L = (n) => gl.getUniformLocation(p, n);
        gl.uniform1f(L('uF'), 1.5);
        gl.uniform2f(L('uV2'), 2, 3);
        gl.uniform3f(L('uV3'), 4, 5, 6);
        gl.uniform4f(L('uV4'), 7, 8, 9, 10);
        gl.uniformMatrix2fv(L('uM2'), false, [1, 2, 3, 4]);
        gl.uniformMatrix3fv(L('uM3'), false, [1,2,3,4,5,6,7,8,9]);
        gl.uniformMatrix4fv(L('uM4'), false, [1,0,0,0, 0,2,0,0, 0,0,3,0, 0,0,0,4]);
        gl.uniform1i(L('uI'), -7);
        gl.uniform2i(L('uIV2'), -1, 2);
        gl.uniform3i(L('uIV3'), -3, 4, -5);
        gl.uniform4i(L('uIV4'), 6, -7, 8, -9);
        gl.uniform1ui(L('uU'), 3000000000);
        gl.uniform2ui(L('uUV2'), 1, 2);
        gl.uniform3ui(L('uUV3'), 3, 4, 5);
        gl.uniform4ui(L('uUV4'), 6, 7, 8, 9);
        gl.uniform1i(L('uB'), 1);
        gl.uniform2i(L('uBV2'), 1, 0);
        gl.uniform3i(L('uBV3'), 0, 1, 0);
        gl.uniform4i(L('uBV4'), 1, 0, 1, 1);
        gl.uniform1i(L('uTex'), 3);
        gl.uniform1f(L('uArr[0]'), 11.25);
        gl.uniform1f(L('uArr[2]'), 33.75);

        const r = {};
        const vF = gl.getUniform(p, L('uF'));
        const vV2 = gl.getUniform(p, L('uV2'));
        const vV3 = gl.getUniform(p, L('uV3'));
        const vV4 = gl.getUniform(p, L('uV4'));
        const vM2 = gl.getUniform(p, L('uM2'));
        const vM3 = gl.getUniform(p, L('uM3'));
        const vM4 = gl.getUniform(p, L('uM4'));
        const vM23 = gl.getUniform(p, L('uM23'));
        const vI = gl.getUniform(p, L('uI'));
        const vIV2 = gl.getUniform(p, L('uIV2'));
        const vIV3 = gl.getUniform(p, L('uIV3'));
        const vIV4 = gl.getUniform(p, L('uIV4'));
        const vU = gl.getUniform(p, L('uU'));
        const vUV2 = gl.getUniform(p, L('uUV2'));
        const vUV3 = gl.getUniform(p, L('uUV3'));
        const vUV4 = gl.getUniform(p, L('uUV4'));
        const vB = gl.getUniform(p, L('uB'));
        const vBV2 = gl.getUniform(p, L('uBV2'));
        const vBV3 = gl.getUniform(p, L('uBV3'));
        const vBV4 = gl.getUniform(p, L('uBV4'));
        const vTex = gl.getUniform(p, L('uTex'));
        const vArr0 = gl.getUniform(p, L('uArr[0]'));
        const vArr2 = gl.getUniform(p, L('uArr[2]'));

        r.scalars = [typeof vF === 'number' && vF === 1.5, typeof vI === 'number' && vI === -7,
                     typeof vU === 'number' && vU === 3000000000, vB === true,
                     typeof vTex === 'number' && vTex === 3, vArr0 === 11.25, vArr2 === 33.75];
        r.floats = [vV2 instanceof Float32Array && vV2[0] === 2 && vV2[1] === 3,
                    vV3 instanceof Float32Array && vV3.length === 3 && vV3[2] === 6,
                    vV4 instanceof Float32Array && vV4.length === 4 && vV4[3] === 10,
                    vM2 instanceof Float32Array && vM2.length === 4 && vM2[3] === 4,
                    vM3 instanceof Float32Array && vM3.length === 9 && vM3[8] === 9,
                    vM4 instanceof Float32Array && vM4.length === 16 && vM4[15] === 4,
                    vM23 instanceof Float32Array && vM23.length === 6 && vM23[0] === 0 && vM23[5] === 0];
        r.ints = [vIV2 instanceof Int32Array && vIV2[0] === -1 && vIV2[1] === 2,
                  vIV3 instanceof Int32Array && vIV3[2] === -5,
                  vIV4 instanceof Int32Array && vIV4[3] === -9,
                  vUV2 instanceof Uint32Array && vUV2[1] === 2,
                  vUV3 instanceof Uint32Array && vUV3[2] === 5,
                  vUV4 instanceof Uint32Array && vUV4[3] === 9];
        r.bools = [Array.isArray(vBV2) && vBV2[0] === true && vBV2[1] === false,
                   Array.isArray(vBV3) && vBV3[1] === true && vBV3[2] === false,
                   Array.isArray(vBV4) && vBV4[0] === true && vBV4[1] === false && vBV4[3] === true];
        r.cleanErr = e();

        // Wrong program & stale location after relink must raise INVALID_OPERATION and return null.
        const pOther = buildProg('#version 300 es\\nprecision mediump float;uniform float uX;out vec4 o;void main(){o=vec4(uX);}');
        const locOther = gl.getUniformLocation(pOther, 'uX');
        r.wrongProg = [gl.getUniform(p, locOther), e()];
        const oldLoc = L('uF');
        gl.linkProgram(p);
        r.staleLoc = [gl.getUniform(p, oldLoc), e()];

        // Program-name reuse: deleting pTemp and immediately creating/linking pReused must not accept pTemp's old location.
        const pTemp = buildProg('#version 300 es\\nprecision mediump float;uniform float uR;out vec4 o;void main(){o=vec4(uR);}');
        const locTemp = gl.getUniformLocation(pTemp, 'uR');
        gl.deleteProgram(pTemp);
        const pReused = buildProg('#version 300 es\\nprecision mediump float;uniform float uR;out vec4 o;void main(){o=vec4(uR);}');
        r.reusedProg = [gl.getUniform(pReused, locTemp), e()];

        // Foreign WebGLUniformLocation on own program -> INVALID_OPERATION + null.
        const fVs = gl2.createShader(gl2.VERTEX_SHADER);
        gl2.shaderSource(fVs, '#version 300 es\\nvoid main(){gl_Position=vec4(0.0);}'); gl2.compileShader(fVs);
        const fFs = gl2.createShader(gl2.FRAGMENT_SHADER);
        gl2.shaderSource(fFs, '#version 300 es\\nprecision mediump float;uniform float uF;out vec4 o;void main(){o=vec4(uF);}'); gl2.compileShader(fFs);
        const fProgLinked = gl2.createProgram();
        gl2.attachShader(fProgLinked, fVs); gl2.attachShader(fProgLinked, fFs); gl2.linkProgram(fProgLinked);
        const fLoc = gl2.getUniformLocation(fProgLinked, 'uF');
        r.foreignLoc = [gl.getUniform(p, fLoc), e()];

        // Deleted program -> INVALID_VALUE; foreign program -> INVALID_OPERATION; TypeErrors on null/wrong type.
        gl.deleteProgram(pOther);
        r.deletedProg = [gl.getUniform(pOther, locOther), e()];
        const fProg = gl2.createProgram();
        r.foreignProg = [gl.getUniform(fProg, L('uF')), e()];
        r.types = [
          thrown(() => gl.getUniform()),
          thrown(() => gl.getUniform(p)),
          thrown(() => gl.getUniform(null, L('uF'))),
          thrown(() => gl.getUniform(p, null)),
          thrown(() => gl.getUniform({}, L('uF'))),
          thrown(() => gl.getUniform(p, {})),
        ];
        return r;
        """)

        let expected = #"{"scalars":[true,true,true,true,true,true,true],"floats":[true,true,true,true,true,true,true],"ints":[true,true,true,true,true,true],"bools":[true,true,true],"cleanErr":0,"wrongProg":[null,1282],"staleLoc":[null,1282],"reusedProg":[null,1282],"foreignLoc":[null,1282],"deletedProg":[null,1281],"foreignProg":[null,1282],"types":["TypeError","TypeError","TypeError","TypeError","TypeError","TypeError"]}"#
        XCTAssertEqual(got, expected)
    }

    func testGetVertexAttribAndOffsetIncludingGC() throws {
        try makeGL(.webgl2)
        let got = json("""
        const init = [
          gl.getVertexAttrib(0, gl.VERTEX_ATTRIB_ARRAY_BUFFER_BINDING),
          gl.getVertexAttrib(0, gl.VERTEX_ATTRIB_ARRAY_ENABLED),
          gl.getVertexAttrib(0, gl.VERTEX_ATTRIB_ARRAY_SIZE),
          gl.getVertexAttrib(0, gl.VERTEX_ATTRIB_ARRAY_STRIDE),
          gl.getVertexAttrib(0, gl.VERTEX_ATTRIB_ARRAY_TYPE) === gl.FLOAT,
          gl.getVertexAttrib(0, gl.VERTEX_ATTRIB_ARRAY_NORMALIZED),
          gl.getVertexAttrib(0, gl.VERTEX_ATTRIB_ARRAY_INTEGER),
          gl.getVertexAttrib(0, gl.VERTEX_ATTRIB_ARRAY_DIVISOR),
          gl.getVertexAttribOffset(0, gl.VERTEX_ATTRIB_ARRAY_POINTER),
        ];
        const curInit = gl.getVertexAttrib(0, gl.CURRENT_VERTEX_ATTRIB);
        const curInitOk = curInit instanceof Float32Array && curInit.length === 4 &&
                          curInit[0] === 0 && curInit[1] === 0 && curInit[2] === 0 && curInit[3] === 1;

        const buf = gl.createBuffer();
        gl.bindBuffer(gl.ARRAY_BUFFER, buf);
        gl.bufferData(gl.ARRAY_BUFFER, 64, gl.STATIC_DRAW);
        gl.vertexAttribPointer(1, 3, gl.UNSIGNED_SHORT, true, 12, 4);
        gl.enableVertexAttribArray(1);
        gl.vertexAttribDivisor(1, 2);

        gl.vertexAttribIPointer(2, 2, gl.INT, 8, 8);
        gl.vertexAttrib4f(3, 1.5, 2.5, 3.5, 4.5);

        const configured = [
          gl.getVertexAttrib(1, gl.VERTEX_ATTRIB_ARRAY_BUFFER_BINDING) === buf,
          gl.getVertexAttrib(1, gl.VERTEX_ATTRIB_ARRAY_ENABLED),
          gl.getVertexAttrib(1, gl.VERTEX_ATTRIB_ARRAY_SIZE),
          gl.getVertexAttrib(1, gl.VERTEX_ATTRIB_ARRAY_STRIDE),
          gl.getVertexAttrib(1, gl.VERTEX_ATTRIB_ARRAY_TYPE) === gl.UNSIGNED_SHORT,
          gl.getVertexAttrib(1, gl.VERTEX_ATTRIB_ARRAY_NORMALIZED),
          gl.getVertexAttrib(1, gl.VERTEX_ATTRIB_ARRAY_INTEGER),
          gl.getVertexAttrib(1, gl.VERTEX_ATTRIB_ARRAY_DIVISOR),
          gl.getVertexAttribOffset(1, gl.VERTEX_ATTRIB_ARRAY_POINTER),
          gl.getVertexAttrib(2, gl.VERTEX_ATTRIB_ARRAY_INTEGER),
          gl.getVertexAttribOffset(2, gl.VERTEX_ATTRIB_ARRAY_POINTER),
        ];
        const cur3 = gl.getVertexAttrib(3, gl.CURRENT_VERTEX_ATTRIB);
        const cur3Ok = cur3 instanceof Float32Array && cur3[0] === 1.5 && cur3[1] === 2.5 && cur3[2] === 3.5 && cur3[3] === 4.5;

        // Switching ARRAY_BUFFER directly from buf -> bufB without unbinding must return exact === bufB.
        const bufB = gl.createBuffer();
        gl.bindBuffer(gl.ARRAY_BUFFER, bufB);
        gl.bufferData(gl.ARRAY_BUFFER, 32, gl.STATIC_DRAW);
        gl.vertexAttribPointer(5, 2, gl.FLOAT, false, 8, 0);
        const switchOk = gl.getVertexAttrib(5, gl.VERTEX_ATTRIB_ARRAY_BUFFER_BINDING) === bufB &&
                         gl.getVertexAttrib(1, gl.VERTEX_ATTRIB_ARRAY_BUFFER_BINDING) === buf;

        // Anonymous buffer bound via batched bindBuffer survives GC both before vertexAttribPointer and after unbinding,
        // preserving exact identity (_tag === 'gc-buf'), not the previously bound buffer.
        (() => {
          const anon = gl.createBuffer();
          anon._tag = 'gc-buf';
          gl.bindBuffer(gl.ARRAY_BUFFER, anon);
        })();
        __gc();
        gl.bufferData(gl.ARRAY_BUFFER, 32, gl.STATIC_DRAW);
        gl.vertexAttribPointer(4, 2, gl.FLOAT, false, 8, 0);
        gl.bindBuffer(gl.ARRAY_BUFFER, null);
        __gc();
        const gcBuf = gl.getVertexAttrib(4, gl.VERTEX_ATTRIB_ARRAY_BUFFER_BINDING);
        const gcOk = (gcBuf instanceof WebGLBuffer) && gcBuf._tag === 'gc-buf';

        const cleanErr = e();
        const maxA = gl.getParameter(gl.MAX_VERTEX_ATTRIBS);
        const errs = [
          gl.getVertexAttrib(maxA, gl.VERTEX_ATTRIB_ARRAY_ENABLED), e(),
          gl.getVertexAttrib(0, 0x9999), e(),
          gl.getVertexAttribOffset(maxA, gl.VERTEX_ATTRIB_ARRAY_POINTER), e(),
          gl.getVertexAttribOffset(0, 0x9999), e(),
        ];
        const types = [
          thrown(() => gl.getVertexAttrib(0)),
          thrown(() => gl.getVertexAttribOffset(0)),
        ];
        return { init, curInitOk, configured, cur3Ok, switchOk, gcOk, cleanErr, errs, types };
        """)

        let expected = #"{"init":[null,false,4,0,true,false,false,0,0],"curInitOk":true,"configured":[true,true,3,12,true,true,false,2,4,true,8],"cur3Ok":true,"switchOk":true,"gcOk":true,"cleanErr":0,"errs":[null,1281,null,1280,0,1281,0,1280],"types":["TypeError","TypeError"]}"#
        XCTAssertEqual(got, expected)
    }

    func testGetVertexAttribWebGL1RejectsWebGL2Pnames() throws {
        try makeGL(.webgl1)
        let got = json("""
        const intRes = [gl.getVertexAttrib(0, 0x88FD), e()];
        const divRes = [gl.getVertexAttrib(0, 0x88FE), e()];
        return { intRes, divRes, hasIsVAO: 'isVertexArray' in gl };
        """)
        XCTAssertEqual(got, #"{"intRes":[null,1280],"divRes":[null,1280],"hasIsVAO":false}"#)
    }

    func testGetBufferAndRenderbufferParameter() throws {
        try makeGL(.webgl2)
        let got = json("""
        // Unbound targets must return null + INVALID_OPERATION (never 0).
        const unboundBuf = [gl.getBufferParameter(gl.ARRAY_BUFFER, gl.BUFFER_SIZE), e()];
        const unboundRb = [gl.getRenderbufferParameter(gl.RENDERBUFFER, gl.RENDERBUFFER_WIDTH), e()];

        const b1 = gl.createBuffer();
        gl.bindBuffer(gl.ARRAY_BUFFER, b1);
        gl.bufferData(gl.ARRAY_BUFFER, 128, gl.DYNAMIC_DRAW);
        const arrBuf = [
          gl.getBufferParameter(gl.ARRAY_BUFFER, gl.BUFFER_SIZE),
          gl.getBufferParameter(gl.ARRAY_BUFFER, gl.BUFFER_USAGE) === gl.DYNAMIC_DRAW,
          e(),
        ];

        const b2 = gl.createBuffer();
        gl.bindBuffer(gl.UNIFORM_BUFFER, b2);
        gl.bufferData(gl.UNIFORM_BUFFER, 64, gl.STATIC_DRAW);
        const uboBuf = [
          gl.getBufferParameter(gl.UNIFORM_BUFFER, gl.BUFFER_SIZE),
          gl.getBufferParameter(gl.UNIFORM_BUFFER, gl.BUFFER_USAGE) === gl.STATIC_DRAW,
          e(),
        ];

        const rb = gl.createRenderbuffer();
        gl.bindRenderbuffer(gl.RENDERBUFFER, rb);
        gl.renderbufferStorageMultisample(gl.RENDERBUFFER, 0, gl.RGBA8, 24, 32);
        const rbParams = [
          gl.getRenderbufferParameter(gl.RENDERBUFFER, gl.RENDERBUFFER_WIDTH),
          gl.getRenderbufferParameter(gl.RENDERBUFFER, gl.RENDERBUFFER_HEIGHT),
          gl.getRenderbufferParameter(gl.RENDERBUFFER, gl.RENDERBUFFER_INTERNAL_FORMAT) === gl.RGBA8,
          gl.getRenderbufferParameter(gl.RENDERBUFFER, gl.RENDERBUFFER_RED_SIZE) >= 8,
          gl.getRenderbufferParameter(gl.RENDERBUFFER, gl.RENDERBUFFER_ALPHA_SIZE) >= 8,
          gl.getRenderbufferParameter(gl.RENDERBUFFER, gl.RENDERBUFFER_SAMPLES) === 0,
          e(),
        ];

        const badEnums = [
          gl.getBufferParameter(0x9999, gl.BUFFER_SIZE), e(),
          gl.getBufferParameter(gl.ARRAY_BUFFER, 0x9999), e(),
          gl.getRenderbufferParameter(0x9999, gl.RENDERBUFFER_WIDTH), e(),
          gl.getRenderbufferParameter(gl.RENDERBUFFER, 0x9999), e(),
        ];
        return { unboundBuf, unboundRb, arrBuf, uboBuf, rbParams, badEnums };
        """)

        let expected = #"{"unboundBuf":[null,1282],"unboundRb":[null,1282],"arrBuf":[128,true,0],"uboBuf":[64,true,0],"rbParams":[24,32,true,true,true,true,0],"badEnums":[null,1280,null,1280,null,1280,null,1280]}"#
        XCTAssertEqual(got, expected)
    }

    func testGetFramebufferAttachmentParameterWebGL2AndWebGL1() throws {
        try makeGL(.webgl2)
        let got = json("""
        // Default framebuffer on WebGL 2: FBO attachment token -> INVALID_OPERATION, unknown enum -> INVALID_ENUM.
        const defBackType = gl.getFramebufferAttachmentParameter(gl.FRAMEBUFFER, gl.BACK, gl.FRAMEBUFFER_ATTACHMENT_OBJECT_TYPE);
        const defBackRed = gl.getFramebufferAttachmentParameter(gl.FRAMEBUFFER, gl.BACK, gl.FRAMEBUFFER_ATTACHMENT_RED_SIZE);
        const defCleanErr = e();
        const defBadName = [gl.getFramebufferAttachmentParameter(gl.FRAMEBUFFER, gl.BACK, gl.FRAMEBUFFER_ATTACHMENT_OBJECT_NAME), e()];
        const defBadAtt = [gl.getFramebufferAttachmentParameter(gl.FRAMEBUFFER, gl.COLOR_ATTACHMENT0, gl.FRAMEBUFFER_ATTACHMENT_OBJECT_TYPE), e()];
        const defUnknownAtt = [gl.getFramebufferAttachmentParameter(gl.FRAMEBUFFER, 0x9999, gl.FRAMEBUFFER_ATTACHMENT_OBJECT_TYPE), e()];

        // User FBO with texture + renderbuffer + empty attachment.
        const fbo = gl.createFramebuffer();
        gl.bindFramebuffer(gl.FRAMEBUFFER, fbo);
        const tex = gl.createTexture();
        gl.bindTexture(gl.TEXTURE_2D, tex);
        gl.texImage2D(gl.TEXTURE_2D, 0, gl.RGBA8, 8, 8, 0, gl.RGBA, gl.UNSIGNED_BYTE, null);
        gl.framebufferTexture2D(gl.FRAMEBUFFER, gl.COLOR_ATTACHMENT0, gl.TEXTURE_2D, tex, 0);

        const rb = gl.createRenderbuffer();
        gl.bindRenderbuffer(gl.RENDERBUFFER, rb);
        gl.renderbufferStorage(gl.RENDERBUFFER, gl.DEPTH24_STENCIL8, 8, 8);
        gl.framebufferRenderbuffer(gl.FRAMEBUFFER, gl.DEPTH_STENCIL_ATTACHMENT, gl.RENDERBUFFER, rb);

        const userTex = [
          gl.getFramebufferAttachmentParameter(gl.FRAMEBUFFER, gl.COLOR_ATTACHMENT0, gl.FRAMEBUFFER_ATTACHMENT_OBJECT_TYPE) === gl.TEXTURE,
          gl.getFramebufferAttachmentParameter(gl.FRAMEBUFFER, gl.COLOR_ATTACHMENT0, gl.FRAMEBUFFER_ATTACHMENT_OBJECT_NAME) === tex,
          gl.getFramebufferAttachmentParameter(gl.FRAMEBUFFER, gl.COLOR_ATTACHMENT0, gl.FRAMEBUFFER_ATTACHMENT_TEXTURE_LEVEL) === 0,
          gl.getFramebufferAttachmentParameter(gl.FRAMEBUFFER, gl.COLOR_ATTACHMENT0, gl.FRAMEBUFFER_ATTACHMENT_RED_SIZE) >= 8,
          e(),
        ];
        const userDS = [
          gl.getFramebufferAttachmentParameter(gl.FRAMEBUFFER, gl.DEPTH_STENCIL_ATTACHMENT, gl.FRAMEBUFFER_ATTACHMENT_OBJECT_TYPE) === gl.RENDERBUFFER,
          gl.getFramebufferAttachmentParameter(gl.FRAMEBUFFER, gl.DEPTH_STENCIL_ATTACHMENT, gl.FRAMEBUFFER_ATTACHMENT_OBJECT_NAME) === rb,
          gl.getFramebufferAttachmentParameter(gl.FRAMEBUFFER, gl.DEPTH_ATTACHMENT, gl.FRAMEBUFFER_ATTACHMENT_DEPTH_SIZE) >= 16,
          gl.getFramebufferAttachmentParameter(gl.FRAMEBUFFER, gl.STENCIL_ATTACHMENT, gl.FRAMEBUFFER_ATTACHMENT_STENCIL_SIZE) >= 8,
          e(),
        ];
        const dsCompTypeErr = [gl.getFramebufferAttachmentParameter(gl.FRAMEBUFFER, gl.DEPTH_STENCIL_ATTACHMENT, gl.FRAMEBUFFER_ATTACHMENT_COMPONENT_TYPE), e()];
        const rbTexLevelErr = [gl.getFramebufferAttachmentParameter(gl.FRAMEBUFFER, gl.DEPTH_ATTACHMENT, gl.FRAMEBUFFER_ATTACHMENT_TEXTURE_LEVEL), e()];
        const emptyAtt = [
          gl.getFramebufferAttachmentParameter(gl.FRAMEBUFFER, gl.COLOR_ATTACHMENT1, gl.FRAMEBUFFER_ATTACHMENT_OBJECT_TYPE) === gl.NONE,
          gl.getFramebufferAttachmentParameter(gl.FRAMEBUFFER, gl.COLOR_ATTACHMENT1, gl.FRAMEBUFFER_ATTACHMENT_OBJECT_NAME) === null,
          e(),
        ];

        // Excessive COLOR_ATTACHMENTi on user FBO -> INVALID_OPERATION (ES 3.0.6 §6.1.13).
        const maxColor = gl.getParameter(gl.MAX_COLOR_ATTACHMENTS);
        const excessColorAtt = [gl.getFramebufferAttachmentParameter(gl.FRAMEBUFFER, gl.COLOR_ATTACHMENT0 + maxColor, gl.FRAMEBUFFER_ATTACHMENT_OBJECT_TYPE), e()];

        // DEPTH_STENCIL_ATTACHMENT with different mip levels of the same texture -> INVALID_OPERATION.
        const fboMip = gl.createFramebuffer();
        gl.bindFramebuffer(gl.FRAMEBUFFER, fboMip);
        const dsTex = gl.createTexture();
        gl.bindTexture(gl.TEXTURE_2D, dsTex);
        gl.texStorage2D(gl.TEXTURE_2D, 2, gl.DEPTH24_STENCIL8, 8, 8);
        gl.framebufferTexture2D(gl.FRAMEBUFFER, gl.DEPTH_ATTACHMENT, gl.TEXTURE_2D, dsTex, 0);
        gl.framebufferTexture2D(gl.FRAMEBUFFER, gl.STENCIL_ATTACHMENT, gl.TEXTURE_2D, dsTex, 1);
        const dsMipMismatch = [gl.getFramebufferAttachmentParameter(gl.FRAMEBUFFER, gl.DEPTH_STENCIL_ATTACHMENT, gl.FRAMEBUFFER_ATTACHMENT_OBJECT_TYPE), e()];

        // Split DRAW_FRAMEBUFFER / READ_FRAMEBUFFER queries return each target's exact attachment wrapper.
        const fboRead = gl.createFramebuffer();
        const texRead = gl.createTexture();
        gl.bindFramebuffer(gl.READ_FRAMEBUFFER, fboRead);
        gl.bindTexture(gl.TEXTURE_2D, texRead);
        gl.texImage2D(gl.TEXTURE_2D, 0, gl.RGBA8, 4, 4, 0, gl.RGBA, gl.UNSIGNED_BYTE, null);
        gl.framebufferTexture2D(gl.READ_FRAMEBUFFER, gl.COLOR_ATTACHMENT0, gl.TEXTURE_2D, texRead, 0);
        gl.bindFramebuffer(gl.DRAW_FRAMEBUFFER, fbo);
        const splitOk = [
          gl.getFramebufferAttachmentParameter(gl.DRAW_FRAMEBUFFER, gl.COLOR_ATTACHMENT0, gl.FRAMEBUFFER_ATTACHMENT_OBJECT_NAME) === tex,
          gl.getFramebufferAttachmentParameter(gl.READ_FRAMEBUFFER, gl.COLOR_ATTACHMENT0, gl.FRAMEBUFFER_ATTACHMENT_OBJECT_NAME) === texRead,
          e(),
        ];

        // Anonymous attached texture survives GC with exact identity (_tag === 'gc-tex').
        const fboGC = gl.createFramebuffer();
        gl.bindFramebuffer(gl.FRAMEBUFFER, fboGC);
        (() => {
          const t = gl.createTexture();
          t._tag = 'gc-tex';
          gl.bindTexture(gl.TEXTURE_2D, t);
          gl.texImage2D(gl.TEXTURE_2D, 0, gl.RGBA8, 4, 4, 0, gl.RGBA, gl.UNSIGNED_BYTE, null);
          gl.framebufferTexture2D(gl.FRAMEBUFFER, gl.COLOR_ATTACHMENT0, gl.TEXTURE_2D, t, 0);
          gl.bindTexture(gl.TEXTURE_2D, null);
        })();
        __gc();
        const gcTex = gl.getFramebufferAttachmentParameter(gl.FRAMEBUFFER, gl.COLOR_ATTACHMENT0, gl.FRAMEBUFFER_ATTACHMENT_OBJECT_NAME);
        const gcOk = (gcTex instanceof WebGLTexture) && gcTex._tag === 'gc-tex';

        return {
          defBackType: defBackType === gl.FRAMEBUFFER_DEFAULT,
          defBackRed: defBackRed >= 8,
          defCleanErr, defBadName, defBadAtt, defUnknownAtt, excessColorAtt, dsMipMismatch, splitOk,
          userTex, userDS, dsCompTypeErr, rbTexLevelErr, emptyAtt, gcOk,
        };
        """)

        let expected = #"{"defBackType":true,"defBackRed":true,"defCleanErr":0,"defBadName":[null,1280],"defBadAtt":[null,1282],"defUnknownAtt":[null,1280],"excessColorAtt":[null,1282],"dsMipMismatch":[null,1282],"splitOk":[true,true,0],"userTex":[true,true,true,true,0],"userDS":[true,true,true,true,0],"dsCompTypeErr":[null,1282],"rbTexLevelErr":[null,1282],"emptyAtt":[true,true,0],"gcOk":true}"#
        XCTAssertEqual(got, expected)

        // Also check WebGL 1 default-framebuffer rejection.
        try makeGL(.webgl1)
        let got1 = json("""
        const defErr = [gl.getFramebufferAttachmentParameter(gl.FRAMEBUFFER, gl.COLOR_ATTACHMENT0, gl.FRAMEBUFFER_ATTACHMENT_OBJECT_TYPE), e()];
        const rbSamplesErr = [gl.getRenderbufferParameter(gl.RENDERBUFFER, 0x8CAB), e()];
        const uboErr = [gl.getBufferParameter(0x8A11, gl.BUFFER_SIZE), e()];
        return { defErr, rbSamplesErr, uboErr };
        """)
        XCTAssertEqual(got1, #"{"defErr":[null,1282],"rbSamplesErr":[null,1280],"uboErr":[null,1280]}"#)
    }

    func testLostContextReturnsSpecDefaults() throws {
        try makeGL(.webgl2)
        let got = json("""
        const vs = gl.createShader(gl.VERTEX_SHADER);
        gl.shaderSource(vs, '#version 300 es\\nvoid main(){gl_Position=vec4(0.0);}');
        gl.compileShader(vs);
        const fs = gl.createShader(gl.FRAGMENT_SHADER);
        gl.shaderSource(fs, '#version 300 es\\nprecision mediump float;uniform float u;out vec4 o;void main(){o=vec4(u);}');
        gl.compileShader(fs);
        const p = gl.createProgram();
        gl.attachShader(p, vs); gl.attachShader(p, fs); gl.linkProgram(p);
        const loc = gl.getUniformLocation(p, 'u');
        const buf = gl.createBuffer(); gl.bindBuffer(gl.ARRAY_BUFFER, buf);
        const fb = gl.createFramebuffer(); gl.bindFramebuffer(gl.FRAMEBUFFER, fb);
        const rb = gl.createRenderbuffer(); gl.bindRenderbuffer(gl.RENDERBUFFER, rb);
        const tex = gl.createTexture(); gl.bindTexture(gl.TEXTURE_2D, tex);
        const vao = gl.createVertexArray(); gl.bindVertexArray(vao);

        const ext = gl.getExtension('WEBGL_lose_context');
        ext.loseContext();

        gl.validateProgram(p);
        return {
          isAll: [
            gl.isBuffer(buf), gl.isFramebuffer(fb), gl.isProgram(p),
            gl.isRenderbuffer(rb), gl.isShader(vs), gl.isTexture(tex), gl.isVertexArray(vao),
          ],
          getters: [
            gl.getAttachedShaders(p),
            gl.getUniform(p, loc),
            gl.getVertexAttrib(0, gl.VERTEX_ATTRIB_ARRAY_ENABLED),
            gl.getVertexAttribOffset(0, gl.VERTEX_ATTRIB_ARRAY_POINTER),
            gl.getBufferParameter(gl.ARRAY_BUFFER, gl.BUFFER_SIZE),
            gl.getRenderbufferParameter(gl.RENDERBUFFER, gl.RENDERBUFFER_WIDTH),
            gl.getFramebufferAttachmentParameter(gl.FRAMEBUFFER, gl.COLOR_ATTACHMENT0, gl.FRAMEBUFFER_ATTACHMENT_OBJECT_TYPE),
          ],
        };
        """)
        XCTAssertEqual(got, #"{"isAll":[false,false,false,false,false,false,false],"getters":[null,null,null,0,null,null,null]}"#)
    }

    func testPrototypeTamperingDoesNotBreakTrackingOrGetters() throws {
        try makeGL(.webgl2)
        let got = json("""
        const origMapGet = Map.prototype.get;
        const origWeakMapGet = WeakMap.prototype.get;
        const origSetAdd = Set.prototype.add;
        const origBoolean = globalThis.Boolean;
        Map.prototype.get = () => { throw new Error('tampered Map.get'); };
        WeakMap.prototype.get = () => { throw new Error('tampered WeakMap.get'); };
        Set.prototype.add = () => { throw new Error('tampered Set.add'); };
        globalThis.Boolean = () => true;
        try {
          const buf = gl.createBuffer();
          gl.bindBuffer(gl.ARRAY_BUFFER, buf);
          gl.bufferData(gl.ARRAY_BUFFER, 16, gl.STATIC_DRAW);
          gl.vertexAttribPointer(0, 2, gl.FLOAT, false, 8, 0);
          const fbo = gl.createFramebuffer();
          gl.bindFramebuffer(gl.FRAMEBUFFER, fbo);
          const tex = gl.createTexture();
          gl.bindTexture(gl.TEXTURE_2D, tex);
          gl.texImage2D(gl.TEXTURE_2D, 0, gl.RGBA8, 4, 4, 0, gl.RGBA, gl.UNSIGNED_BYTE, null);
          gl.framebufferTexture2D(gl.FRAMEBUFFER, gl.COLOR_ATTACHMENT0, gl.TEXTURE_2D, tex, 0);
          const vs = gl.createShader(gl.VERTEX_SHADER);
          const unattached = gl.createShader(gl.FRAGMENT_SHADER);
          gl.deleteShader(unattached);
          const p = gl.createProgram();
          gl.attachShader(p, vs);
          // Mutated global Boolean must not fool detachShader into detaching an unattached deleted shader.
          gl.detachShader(p, unattached);
          const unattachedDetachErr = e();
          return {
            bufOk: gl.getVertexAttrib(0, gl.VERTEX_ATTRIB_ARRAY_BUFFER_BINDING) === buf,
            texOk: gl.getFramebufferAttachmentParameter(gl.FRAMEBUFFER, gl.COLOR_ATTACHMENT0, gl.FRAMEBUFFER_ATTACHMENT_OBJECT_NAME) === tex,
            shOk: gl.getAttachedShaders(p)[0] === vs,
            unattachedDetachErr,
            err: e(),
          };
        } finally {
          Map.prototype.get = origMapGet;
          WeakMap.prototype.get = origWeakMapGet;
          Set.prototype.add = origSetAdd;
          globalThis.Boolean = origBoolean;
        }
        """)
        XCTAssertEqual(got, #"{"bufOk":true,"texOk":true,"shOk":true,"unattachedDetachErr":1282,"err":0}"#)
    }

    func testUnboundParentRetainsDeletedChildIdentityAcrossTurnsAndGC() throws {
        try makeGL(.webgl2)
        // Turn 1: attach buf1 to vao1, unbind vao1, delete buf1, allocate replacement buffers;
        // also attach tex1 to fbo1, unbind fbo1, delete tex1, allocate replacement textures.
        let setup = json("""
        globalThis.__vao1 = gl.createVertexArray();
        gl.bindVertexArray(globalThis.__vao1);
        const buf1 = gl.createBuffer();
        buf1._tag = 'buf1';
        gl.bindBuffer(gl.ARRAY_BUFFER, buf1);
        gl.bufferData(gl.ARRAY_BUFFER, 16, gl.STATIC_DRAW);
        gl.vertexAttribPointer(0, 2, gl.FLOAT, false, 8, 0);
        gl.bindVertexArray(null);
        gl.bindBuffer(gl.ARRAY_BUFFER, null);
        gl.deleteBuffer(buf1);
        const buf2 = gl.createBuffer();
        buf2._tag = 'buf2';
        gl.bindBuffer(gl.ARRAY_BUFFER, buf2);
        globalThis.__buf2 = buf2;

        globalThis.__fbo1 = gl.createFramebuffer();
        gl.bindFramebuffer(gl.FRAMEBUFFER, globalThis.__fbo1);
        const tex1 = gl.createTexture();
        tex1._tag = 'tex1';
        gl.bindTexture(gl.TEXTURE_2D, tex1);
        gl.texImage2D(gl.TEXTURE_2D, 0, gl.RGBA8, 4, 4, 0, gl.RGBA, gl.UNSIGNED_BYTE, null);
        gl.framebufferTexture2D(gl.FRAMEBUFFER, gl.COLOR_ATTACHMENT0, gl.TEXTURE_2D, tex1, 0);
        gl.bindFramebuffer(gl.FRAMEBUFFER, null);
        gl.bindTexture(gl.TEXTURE_2D, null);
        gl.deleteTexture(tex1);
        const tex2 = gl.createTexture();
        tex2._tag = 'tex2';
        gl.bindTexture(gl.TEXTURE_2D, tex2);
        globalThis.__tex2 = tex2;
        return e();
        """)
        XCTAssertEqual(setup, "0")

        // Separate GC pass between JS evaluation turns.
        JSGarbageCollect(ctx.jsGlobalContextRef)

        // Turn 2: rebind vao1 and fbo1, verify original child identity is preserved (never replaced by buf2/tex2),
        // then delete replacement buf2 while vao1 is bound (if GL reused the name and detached it, getter returns null;
        // if GL kept a distinct name, getter keeps returning buf1 — never buf2).
        let check = json("""
        gl.bindVertexArray(globalThis.__vao1);
        const gotBuf = gl.getVertexAttrib(0, gl.VERTEX_ATTRIB_ARRAY_BUFFER_BINDING);
        gl.deleteBuffer(globalThis.__buf2);
        const gotBufAfterDel2 = gl.getVertexAttrib(0, gl.VERTEX_ATTRIB_ARRAY_BUFFER_BINDING);
        gl.bindFramebuffer(gl.FRAMEBUFFER, globalThis.__fbo1);
        const gotTex = gl.getFramebufferAttachmentParameter(gl.FRAMEBUFFER, gl.COLOR_ATTACHMENT0, gl.FRAMEBUFFER_ATTACHMENT_OBJECT_NAME);
        return {
          bufTag: gotBuf ? gotBuf._tag : null,
          bufNotReplaced: gotBuf !== globalThis.__buf2,
          bufAfterDel2Ok: gotBufAfterDel2 !== globalThis.__buf2 && (gotBufAfterDel2 === null || gotBufAfterDel2 === gotBuf),
          texTag: gotTex ? gotTex._tag : null,
          texNotReplaced: gotTex !== globalThis.__tex2,
          err: e(),
        };
        """)
        XCTAssertEqual(check, #"{"bufTag":"buf1","bufNotReplaced":true,"bufAfterDel2Ok":true,"texTag":"tex1","texNotReplaced":true,"err":0}"#)
    }
}
#endif
