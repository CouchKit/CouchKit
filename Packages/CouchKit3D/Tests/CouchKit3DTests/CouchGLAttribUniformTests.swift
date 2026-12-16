import XCTest
import JavaScriptCore
import CouchGLShim
#if canImport(UIKit) && canImport(CanvasNative)
import UIKit
@testable import CouchKit3D
#endif

/// Constant vertex attributes (`vertexAttrib{1,2,3,4}fv`), `getShaderSource` and unsigned integer uniforms
/// (`uniform{2,3,4}ui`, `uniform{1,2,3,4}uiv`) that Three.js reaches from a ShaderMaterial (COUCHK-73).
final class CouchGLAttribUniformTests: XCTestCase {
    func testMethodsAreOnTheRightVersions() {
        let both = ["vertexAttrib1fv", "vertexAttrib2fv", "vertexAttrib3fv", "vertexAttrib4fv", "getShaderSource"]
        let webgl2 = ["uniform1ui", "uniform2ui", "uniform3ui", "uniform4ui", "uniform1uiv", "uniform2uiv", "uniform3uiv", "uniform4uiv"]
        let gl1 = Set(methodNames(version: 1)), gl2 = Set(methodNames(version: 2))
        XCTAssertEqual(Set(both).subtracting(gl1), [])
        XCTAssertEqual(Set(both).subtracting(gl2), [])
        XCTAssertEqual(Set(webgl2).subtracting(gl2), [])
        XCTAssertEqual(Set(webgl2).intersection(gl1), [], "unsigned integer uniforms are WebGL2-only")
    }

    private func methodNames(version: Int32) -> [String] {
        var names: [String] = []
        var cursor = couch_gl_method_names(version)!
        while let name = cursor.pointee {
            names.append(String(cString: name))
            cursor += 1
        }
        return names
    }
}

#if canImport(UIKit) && canImport(CanvasNative)
/// Runs against CanvasNative's real GL context through `Couch3DSurface`, batch wrapper included. Values are checked
/// by drawing a full-screen triangle and reading the center pixel back.
@MainActor
final class CouchGLAttribUniformNativeTests: XCTestCase {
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
        js(setup)
    }

    override func tearDown() {
        surface = nil
        host = nil
        ctx = nil
    }

    @discardableResult
    private func js(_ script: String, file: StaticString = #filePath, line: UInt = #line) -> JSValue {
        let before = exceptions.count
        let v = ctx.evaluateScript(script)!
        if exceptions.count > before {
            XCTFail("JS exception: \(exceptions[before...].joined(separator: "; "))", file: file, line: line)
            exceptions.removeSubrange(before...)
        }
        return v
    }

    private func json(_ script: String, file: StaticString = #filePath, line: UInt = #line) -> String {
        js("JSON.stringify((function(){ \(script) })())", file: file, line: line).toString()
    }

    private let setup = """
    function compile(type, src) {
      const s = gl.createShader(type); gl.shaderSource(s, src); gl.compileShader(s);
      if (!gl.getShaderParameter(s, gl.COMPILE_STATUS)) throw new Error(gl.getShaderInfoLog(s));
      return s;
    }
    function link(vs, fs, attribs) {
      const p = gl.createProgram();
      gl.attachShader(p, compile(gl.VERTEX_SHADER, vs)); gl.attachShader(p, compile(gl.FRAGMENT_SHADER, fs));
      (attribs || []).forEach((name, i) => gl.bindAttribLocation(p, i, name));
      gl.linkProgram(p);
      if (!gl.getProgramParameter(p, gl.LINK_STATUS)) throw new Error(gl.getProgramInfoLog(p));
      return p;
    }
    function drainErrors() { while (gl.getError() !== gl.NO_ERROR) {} }
    // A full-screen triangle on attribute 0, drawn into a 64x64 RGBA texture (the canvas has no alpha channel).
    function fullScreen() {
      const t = gl.createTexture(); gl.bindTexture(gl.TEXTURE_2D, t);
      gl.texImage2D(gl.TEXTURE_2D, 0, gl.RGBA, 64, 64, 0, gl.RGBA, gl.UNSIGNED_BYTE, null);
      gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_MIN_FILTER, gl.NEAREST);
      gl.bindFramebuffer(gl.FRAMEBUFFER, gl.createFramebuffer());
      gl.framebufferTexture2D(gl.FRAMEBUFFER, gl.COLOR_ATTACHMENT0, gl.TEXTURE_2D, t, 0);
      gl.viewport(0, 0, 64, 64);
      const b = gl.createBuffer(); gl.bindBuffer(gl.ARRAY_BUFFER, b);
      gl.bufferData(gl.ARRAY_BUFFER, new Float32Array([-1, -1, 3, -1, -1, 3]), gl.STATIC_DRAW);
      gl.enableVertexAttribArray(0); gl.vertexAttribPointer(0, 2, gl.FLOAT, false, 0, 0);
    }
    function draw() {
      gl.clearColor(0, 0, 0, 0); gl.clear(gl.COLOR_BUFFER_BIT); gl.drawArrays(gl.TRIANGLES, 0, 3);
      const px = new Uint8Array(4); gl.readPixels(32, 32, 1, 1, gl.RGBA, gl.UNSIGNED_BYTE, px); return Array.from(px);
    }
    const thrown = (f) => { try { f(); return 'none'; } catch (e) { return e.constructor.name; } };
    """

    // MARK: - vertexAttrib{1,2,3,4}fv

    /// Attribute 1 is left disabled, so the draw reads its constant value: what Three.js sets (through
    /// vertexAttrib{2,3,4}fv) for a ShaderMaterial attribute the geometry does not have, such as `uv` or `color`.
    private func checkConstantAttributes() {
        let result = json("""
        const p = link('attribute vec2 pos; attribute vec4 c; varying vec4 vc; void main() { vc = c; gl_Position = vec4(pos, 0.0, 1.0); }',
                       'precision mediump float; varying vec4 vc; void main() { gl_FragColor = vc; }', ['pos', 'c']);
        gl.useProgram(p); fullScreen(); gl.disableVertexAttribArray(1);
        drainErrors();
        const out = {};
        // Missing components default to (0, 0, 0, 1); values past the width are ignored.
        gl.vertexAttrib1fv(1, new Float32Array([0.2, 0.4])); out.one = draw();
        gl.vertexAttrib2fv(1, [0.2, 0.4, 0.6]); out.two = draw();
        gl.vertexAttrib3fv(1, new Set([0.2, 0.4, 0.6])); out.three = draw();
        gl.vertexAttrib4fv(1, new Float32Array([0.2, 0.4, 0.6, 0.8])); out.four = draw();
        gl.vertexAttrib3fv(1, new Float64Array([0.8, 0.6, 0.4])); out.otherView = draw();
        out.err = gl.getError();

        // Too short: INVALID_VALUE and the constant is unchanged.
        gl.vertexAttrib4fv(1, new Float32Array([1, 1, 1, 1]));
        out.short = [gl.vertexAttrib1fv(1, []), gl.getError(), gl.vertexAttrib2fv(1, [0]), gl.getError(),
                     gl.vertexAttrib3fv(1, new Float32Array(2)), gl.getError(), gl.vertexAttrib4fv(1, [0, 0, 0]), gl.getError(),
                     gl.vertexAttrib4fv(1, new Set()), gl.getError()];
        out.unchanged = draw();
        // An index past MAX_VERTEX_ATTRIBS.
        const max = gl.getParameter(gl.MAX_VERTEX_ATTRIBS);
        gl.vertexAttrib4fv(max, [0, 0, 0, 0]); out.index = gl.getError();
        gl.vertexAttrib1fv(-1, [0]); out.negative = gl.getError();
        // Not a Float32List (a non-iterable object included), or too few arguments: TypeError.
        out.types = [thrown(() => gl.vertexAttrib4fv(1, null)), thrown(() => gl.vertexAttrib3fv(1, 5)),
                     thrown(() => gl.vertexAttrib2fv(1, 'ab')), thrown(() => gl.vertexAttrib1fv(1)), thrown(() => gl.vertexAttrib4fv()),
                     thrown(() => gl.vertexAttrib4fv(1, {})), thrown(() => gl.vertexAttrib3fv(1, { length: 3, 0: 1, 1: 1, 2: 1 })),
                     thrown(() => gl.vertexAttrib4fv(1, new ArrayBuffer(16)))];
        // A throwing element (valueOf or getter) stops the call.
        out.throws = thrown(() => gl.vertexAttrib2fv(1, [0, { valueOf() { throw new RangeError('x'); } }]));
        const getter = [0, 0]; Object.defineProperty(getter, 0, { get() { throw new RangeError('y'); } });
        out.getterThrows = thrown(() => gl.vertexAttrib2fv(1, getter));
        out.after = [gl.getError(), draw()];
        return out;
        """)
        let expected: [String: Any] = [
            "one": [51, 0, 0, 255], "two": [51, 102, 0, 255], "three": [51, 102, 153, 255], "four": [51, 102, 153, 204],
            "otherView": [204, 153, 102, 255], "err": 0,
            "short": [NSNull(), 1281, NSNull(), 1281, NSNull(), 1281, NSNull(), 1281, NSNull(), 1281],
            "unchanged": [255, 255, 255, 255], "index": 1281, "negative": 1281,
            "types": Array(repeating: "TypeError", count: 8),
            "throws": "RangeError", "getterThrows": "RangeError", "after": [0, [255, 255, 255, 255]],
        ]
        expect(result, expected)
    }

    func testConstantAttributesOnWebGL1() throws {
        try makeGL(.webgl1)
        checkConstantAttributes()
    }

    func testConstantAttributesOnWebGL2() throws {
        try makeGL(.webgl2)
        checkConstantAttributes()
    }

    // MARK: - getShaderSource

    private func checkShaderSource() {
        let result = json("""
        drainErrors();
        const src = '// a comment\\nprecision mediump float;\\nvoid main() {\\n  gl_FragColor = vec4(1.0);\\n}\\n';
        const s = gl.createShader(gl.FRAGMENT_SHADER);
        const fresh = gl.getShaderSource(s);
        gl.shaderSource(s, src);
        const same = gl.getShaderSource(s) === src;
        gl.compileShader(s);
        const afterCompile = gl.getShaderSource(s) === src;
        // A compile error: the info log and the source (Three.js prints both).
        const bad = gl.createShader(gl.FRAGMENT_SHADER);
        const badSrc = 'precision mediump float;\\nvoid main() {\\n  gl_FragColor = vec4(missingThing);\\n}';
        gl.shaderSource(bad, badSrc); gl.compileShader(bad);
        const log = gl.getShaderInfoLog(bad);
        const badCompile = { status: gl.getShaderParameter(bad, gl.COMPILE_STATUS), logNamesIt: /missingThing/.test(log),
                             source: gl.getShaderSource(bad) === badSrc };
        const err = gl.getError();
        gl.deleteShader(s);
        const deleted = [gl.getShaderSource(s), gl.getError()];
        // A non-shader is rejected before the source converts.
        const order = thrown(() => gl.shaderSource({}, { toString() { throw new RangeError('x'); } }));
        const types = [order, thrown(() => gl.shaderSource(null, '')), thrown(() => gl.getShaderSource()), thrown(() => gl.getShaderSource(null)),
                       thrown(() => gl.getShaderSource(gl.createProgram())), thrown(() => gl.getShaderSource({}))];
        return { fresh, same, afterCompile, badCompile, err, deleted, types, last: gl.getError() };
        """)
        expect(result, [
            "fresh": "", "same": true, "afterCompile": true,
            "badCompile": ["status": false, "logNamesIt": true, "source": true], "err": 0,
            "deleted": [NSNull(), 1281], "types": Array(repeating: "TypeError", count: 6), "last": 0,
        ])
    }

    func testShaderSourceOnWebGL1() throws {
        try makeGL(.webgl1)
        checkShaderSource()
    }

    func testShaderSourceOnWebGL2() throws {
        try makeGL(.webgl2)
        checkShaderSource()
    }

    /// Another context's shader is INVALID_OPERATION (not INVALID_VALUE, which means deleted).
    func testShaderSourceRejectsAnotherContextsShader() throws {
        try makeGL(.webgl2)
        let other = Couch3DSurface(config: Couch3DSurfaceConfig(version: .webgl2, antialias: false, globalName: "otherGL"))
        let otherHost = UIView(frame: CGRect(x: 0, y: 0, width: 16, height: 16))
        other.mount(in: otherHost)
        other.install(into: ctx)
        try XCTSkipIf(other.activeVersion == nil, "no second context")
        let result = json("""
        const s = gl.createShader(gl.VERTEX_SHADER); gl.shaderSource(s, 'void main() {}');
        while (otherGL.getError() !== otherGL.NO_ERROR) {}
        return { source: otherGL.getShaderSource(s), err: otherGL.getError(), own: gl.getShaderSource(s) };
        """)
        XCTAssertEqual(result, #"{"source":null,"err":1282,"own":"void main() {}"}"#)
        withExtendedLifetime((other, otherHost)) {}
    }

    /// The source converts before the shader is resolved: a toString that deletes the shader leaves nothing behind,
    /// and a new shader (which may reuse the GL name) starts with no source.
    func testShaderSourceConversionThatDeletesTheShader() throws {
        try makeGL(.webgl2)
        let result = json("""
        drainErrors();
        const s = gl.createShader(gl.VERTEX_SHADER);
        gl.shaderSource(s, { toString() { gl.deleteShader(s); return 'void main() {}'; } });
        const fresh = gl.createShader(gl.VERTEX_SHADER);
        return { deleted: gl.getShaderSource(s), deletedErr: gl.getError(), fresh: gl.getShaderSource(fresh), err: gl.getError() };
        """)
        XCTAssertEqual(result, #"{"deleted":null,"deletedErr":1281,"fresh":"","err":0}"#)
    }

    // MARK: - uniform{1,2,3,4}ui / uniform{1,2,3,4}uiv (WebGL2)

    private let uintProgram = """
    const uintProgram = link('#version 300 es\\nin vec2 pos; void main() { gl_Position = vec4(pos, 0.0, 1.0); }',
      `#version 300 es
      precision highp float; precision highp int;
      uniform uint u1; uniform uvec2 u2; uniform uvec3 u3; uniform uvec4 u4; uniform uint a1[2]; uniform uvec2 a2[2];
      uniform int which;
      out vec4 o;
      void main() {
        uvec4 v;
        if (which == 1) v = uvec4(u1 & 255u, (u1 >> 8) & 255u, (u1 >> 16) & 255u, u1 >> 24);
        else if (which == 2) v = uvec4(u2, 0u, 255u);
        else if (which == 3) v = uvec4(u3, 255u);
        else if (which == 4) v = u4;
        else if (which == 5) v = uvec4(a1[0], a1[1], 0u, 255u);
        else v = uvec4(a2[0], a2[1]);
        o = vec4(v) / 255.0;
      }`, ['pos']);
    gl.useProgram(uintProgram); fullScreen();
    const U = (name) => gl.getUniformLocation(uintProgram, name);
    const show = (n) => { gl.uniform1i(U('which'), n); return draw(); };
    drainErrors();
    """

    func testUnsignedUniformValues() throws {
        try makeGL(.webgl2)
        js(uintProgram)
        let result = json("""
        const out = {};
        gl.uniform1ui(U('u1'), 0xDEADBEEF); out.ui1 = show(1);
        gl.uniform1ui(U('u1'), -1); out.ui1Wrapped = show(1);
        gl.uniform2ui(U('u2'), 10, 20); out.ui2 = show(2);
        gl.uniform3ui(U('u3'), 10, 20, 30); out.ui3 = show(3);
        gl.uniform4ui(U('u4'), 10, 20, 30, 40); out.ui4 = show(4);
        gl.uniform1uiv(U('u1'), new Uint32Array([0x01020304])); out.uiv1 = show(1);
        gl.uniform2uiv(U('u2'), [50, 60]); out.uiv2 = show(2);
        gl.uniform3uiv(U('u3'), new Uint32Array([50, 60, 70])); out.uiv3 = show(3);
        gl.uniform4uiv(U('u4'), [50, 60, 70, 80]); out.uiv4 = show(4);
        // Arrays: every element is sent.
        gl.uniform1uiv(U('a1'), [5, 6]); out.array1 = show(5);
        gl.uniform2uiv(U('a2[0]'), new Uint32Array([1, 2, 3, 4])); out.array2 = show(6);
        // srcOffset / srcLength select a range.
        gl.uniform4uiv(U('u4'), new Uint32Array([1, 2, 3, 4, 90, 91, 92, 93]), 4); out.offset = show(4);
        gl.uniform2uiv(U('u2'), [7, 8, 9, 10, 11], 1, 2); out.range = show(2);
        gl.uniform2uiv(U('u2'), new Uint32Array([12, 13, 14, 15]), 2, 0); out.zeroLength = show(2);
        // Any other list converts as unsigned longs, wrapping like the scalar setters.
        gl.uniform1uiv(U('u1'), new Int32Array([-1])); out.int32View = show(1);
        gl.uniform1uiv(U('u1'), [4294967296 + 0x0A0B0C0D]); out.wrapped = show(1);
        gl.uniform1ui(U('u1'), 4294967296 * 3 + 7); out.scalarWrapped = show(1);
        gl.uniform2uiv(U('u2'), new Set([33, 34])); out.iterable = show(2);
        // srcLength is a GLuint: 2^32 + 1 is 1.
        gl.uniform1uiv(U('u1'), [10, 20], 0, 4294967297); out.lengthWraps = show(1);
        out.err = gl.getError();
        return out;
        """)
        expect(result, [
            "ui1": [0xEF, 0xBE, 0xAD, 0xDE], "ui1Wrapped": [255, 255, 255, 255], "ui2": [10, 20, 0, 255],
            "ui3": [10, 20, 30, 255], "ui4": [10, 20, 30, 40], "uiv1": [4, 3, 2, 1], "uiv2": [50, 60, 0, 255],
            "uiv3": [50, 60, 70, 255], "uiv4": [50, 60, 70, 80], "array1": [5, 6, 0, 255], "array2": [1, 2, 3, 4],
            "offset": [90, 91, 92, 93], "range": [8, 9, 0, 255], "zeroLength": [14, 15, 0, 255],
            "int32View": [255, 255, 255, 255], "wrapped": [0x0D, 0x0C, 0x0B, 0x0A], "scalarWrapped": [7, 0, 0, 0],
            "iterable": [33, 34, 0, 255], "lengthWraps": [10, 0, 0, 0], "err": 0,
        ])
    }

    func testUnsignedUniformErrors() throws {
        try makeGL(.webgl2)
        js(uintProgram)
        let result = json("""
        const out = {};
        gl.uniform2uiv(U('u2'), [100, 101]);
        const e = () => gl.getError();
        // A count that is zero or not a multiple of the width, or a range past the data: INVALID_VALUE, nothing set.
        out.counts = [(gl.uniform2uiv(U('u2'), [1, 2, 3]), e()), (gl.uniform2uiv(U('u2'), []), e()),
                      (gl.uniform1uiv(U('u1'), new Uint32Array(0)), e()), (gl.uniform4uiv(U('u4'), [1, 2]), e()),
                      (gl.uniform2uiv(U('u2'), new Set()), e())];
        out.ranges = [(gl.uniform2uiv(U('u2'), [1, 2], 3), e()), (gl.uniform2uiv(U('u2'), [1, 2], 2), e()),
                      (gl.uniform2uiv(U('u2'), new Uint32Array([1, 2, 3]), 1, 4), e()),
                      (gl.uniform2uiv(U('u2'), new Uint32Array([1, 2, 3]), 0, 3), e()),
                      (gl.uniform2uiv(U('u2'), [1, 2], -1), e()), (gl.uniform2uiv(U('u2'), [1, 2], 1e20), e()),
                      (gl.uniform2uiv(U('u2'), new Uint32Array([1, 2]), 4294967296), e())];
        out.unchanged = show(2);
        // GL's own type check: a uvec3 setter on a uvec2 uniform.
        gl.uniform3uiv(U('u2'), [1, 2, 3]); out.mismatch = e();
        gl.uniform1ui(U('which'), 1); out.scalarMismatch = e();
        // A null location does nothing, without an error.
        gl.uniform2uiv(null, [1, 2]); gl.uniform2ui(null, 1, 2); gl.uniform2uiv(null, [1]); out.nullLocation = e();
        out.types = [thrown(() => gl.uniform1uiv(U('u1'), null)), thrown(() => gl.uniform1uiv(U('u1'), 7)),
                     thrown(() => gl.uniform1uiv(null, 'x')), thrown(() => gl.uniform4uiv(U('u4'))), thrown(() => gl.uniform1uiv()),
                     thrown(() => gl.uniform2uiv(U('u2'), {})), thrown(() => gl.uniform1uiv({}, [1])), thrown(() => gl.uniform1ui({}, 1)),
                     thrown(() => gl.uniform2ui(U('u2'), 1)), thrown(() => gl.uniform4ui(U('u4'), 1, 2, 3)),
                     thrown(() => gl.uniform1uiv(U('u1'), new ArrayBuffer(16))), thrown(() => gl.drawBuffers(new ArrayBuffer(4)))];
        out.throws = thrown(() => gl.uniform2uiv(U('u2'), [0, { valueOf() { throw new RangeError('x'); } }]));
        const getter = [0, 0]; Object.defineProperty(getter, 1, { get() { throw new RangeError('y'); } });
        out.getterThrows = thrown(() => gl.uniform2uiv(U('u2'), getter));
        // A srcOffset whose valueOf detaches or shrinks the data: the range is checked against what is left.
        const detach = new Uint32Array([1, 2, 3, 4]);
        out.detached = typeof ArrayBuffer.prototype.transfer !== 'function' ? 'skipped' :
          (gl.uniform2uiv(U('u2'), detach, { valueOf() { detach.buffer.transfer(); return 0; } }), e());
        let shrinkable = null;
        try { shrinkable = new Uint32Array(new ArrayBuffer(16, { maxByteLength: 16 })); } catch (x) {}
        out.shrunk = !shrinkable || !shrinkable.buffer.resizable ? 'skipped' :
          (gl.uniform2uiv(U('u2'), shrinkable, { valueOf() { shrinkable.buffer.resize(0); return 0; } }), e());
        // Iterables: Symbol.iterator is read once, and each element converts as it is yielded.
        let reads = 0;
        const once = { get [Symbol.iterator]() { reads++; return [41, 42][Symbol.iterator].bind([41, 42]); }, length: 2, 0: 9, 1: 9 };
        gl.uniform2uiv(U('u2'), once); out.iteratorOnce = [reads, show(2)];
        let stepped = 0;
        const gen = { *[Symbol.iterator]() { stepped++; yield { valueOf() { throw new RangeError('z'); } }; stepped++; yield 2; } };
        out.generator = [thrown(() => gl.uniform2uiv(U('u2'), gen)), stepped];
        // An Array shrunk by its own element's valueOf stops there; an Array without an iterator is not a sequence;
        // a typed array's shadowed length does not matter.
        const shrinking = [{ valueOf() { shrinking.length = 1; return 1; } }, 2];
        gl.uniform2uiv(U('u2'), shrinking); out.shrinking = e();
        const noIterator = [1, 2]; noIterator[Symbol.iterator] = null;
        out.noIterator = thrown(() => gl.uniform2uiv(U('u2'), noIterator));
        const lying = new Uint16Array([51, 52]); Object.defineProperty(lying, 'length', { value: Infinity });
        gl.uniform2uiv(U('u2'), lying); out.lying = [e(), show(2)];
        // Sequence growth past scratch (256) exercises spill buffer; re-entrant valueOf must not clobber outer scratch.
        const longSeq = Array.from({ length: 300 }, (_, i) => i % 200);
        gl.uniform2uiv(U('u2'), longSeq, 296, 2); out.longSeq = [e(), show(2)];
        const reentrant = [71, { valueOf() { gl.uniform2uiv(U('u2'), [9, 8]); return 72; } }];
        gl.uniform2uiv(U('u2'), reentrant); out.reentrant = [e(), show(2)];
        // Generator IteratorClose runs on element conversion throw.
        let closed = false;
        const closingGen = { *[Symbol.iterator]() { try { yield { valueOf() { throw new RangeError('c'); } }; } finally { closed = true; } } };
        out.closing = [thrown(() => gl.uniform2uiv(U('u2'), closingGen)), closed];
        // Patched ArrayIterator.prototype.next is respected, then restored before Array.from readback.
        const iterProto = Object.getPrototypeOf([][Symbol.iterator]());
        const origNext = iterProto.next;
        let patchedErr = -1;
        try {
          let calls = 0;
          iterProto.next = function() { calls++; return calls <= 2 ? { value: 60 + calls, done: false } : { value: undefined, done: true }; };
          gl.uniform2uiv(U('u2'), [1, 2]); patchedErr = e();
        } finally { iterProto.next = origNext; }
        out.patchedNext = [patchedErr, show(2)];
        out.after = [e(), show(2)];
        return out;
        """)
        expect(result, [
            "iteratorOnce": [1, [41, 42, 0, 255]], "generator": ["RangeError", 1],
            "shrinking": 1281, "noIterator": "TypeError", "lying": [0, [51, 52, 0, 255]],
            "longSeq": [0, [96, 97, 0, 255]],
            "reentrant": [0, [71, 72, 0, 255]],
            "closing": ["RangeError", true],
            "patchedNext": [0, [61, 62, 0, 255]],
            "counts": [1281, 1281, 1281, 1281, 1281], "ranges": [1281, 1281, 1281, 1281, 1281, 1281, 1281],
            "unchanged": [100, 101, 0, 255], "mismatch": 1282, "scalarMismatch": 1282, "nullLocation": 0,
            "types": Array(repeating: "TypeError", count: 12),
            "throws": "RangeError", "getterThrows": "RangeError", "detached": 1281, "shrunk": 1281, "after": [0, [61, 62, 0, 255]],
        ])
    }

    /// A WebGL 2 method borrowed onto a WebGL 1 context is a TypeError; another context's location is INVALID_OPERATION.
    func testUnsignedUniformReceiverAndForeignLocation() throws {
        try makeGL(.webgl2)
        js(uintProgram)
        let gl1 = Couch3DSurface(config: Couch3DSurfaceConfig(version: .webgl1, antialias: false, globalName: "gl1"))
        let gl1Host = UIView(frame: CGRect(x: 0, y: 0, width: 16, height: 16))
        gl1.mount(in: gl1Host)
        gl1.install(into: ctx)
        let other = Couch3DSurface(config: Couch3DSurfaceConfig(version: .webgl2, antialias: false, globalName: "otherGL"))
        let otherHost = UIView(frame: CGRect(x: 0, y: 0, width: 16, height: 16))
        other.mount(in: otherHost)
        other.install(into: ctx)
        try XCTSkipIf(gl1.activeVersion != .webgl1 || other.activeVersion != .webgl2, "no second and third context")
        let result = json("""
        const receivers = ['uniform1ui', 'uniform2ui', 'uniform3ui', 'uniform4ui', 'uniform1uiv', 'uniform2uiv', 'uniform3uiv', 'uniform4uiv']
          .map((name) => thrown(() => gl[name].call(gl1, null, 1, 2, 3, 4)));
        const p = otherGL.createProgram();
        const vs = otherGL.createShader(otherGL.VERTEX_SHADER);
        otherGL.shaderSource(vs, '#version 300 es\\nuniform uint u; void main() { gl_Position = vec4(float(u)); }'); otherGL.compileShader(vs);
        const fs = otherGL.createShader(otherGL.FRAGMENT_SHADER);
        otherGL.shaderSource(fs, '#version 300 es\\nprecision mediump float; out vec4 o; void main() { o = vec4(1.0); }'); otherGL.compileShader(fs);
        otherGL.attachShader(p, vs); otherGL.attachShader(p, fs); otherGL.linkProgram(p);
        const foreign = otherGL.getUniformLocation(p, 'u');
        drainErrors();
        gl.uniform1uiv(foreign, [1]); const uivErr = gl.getError();
        gl.uniform1ui(foreign, 1); const uiErr = gl.getError();
        const typeFirst = thrown(() => gl.uniform1uiv(foreign, null));
        return { receivers, located: foreign !== null, uivErr, uiErr, typeFirst, last: gl.getError() };
        """)
        XCTAssertEqual(result, #"{"receivers":["TypeError","TypeError","TypeError","TypeError","TypeError","TypeError","TypeError","TypeError"],"located":true,"uivErr":1282,"uiErr":1282,"typeFirst":"TypeError","last":0}"#)
        withExtendedLifetime((gl1, gl1Host, other, otherHost)) {}
    }

    func testUnsignedUniformsAreNotOnWebGL1() throws {
        try makeGL(.webgl1)
        XCTAssertEqual(json("""
        return ['uniform1ui', 'uniform2ui', 'uniform3ui', 'uniform4ui', 'uniform1uiv', 'uniform2uiv', 'uniform3uiv', 'uniform4uiv']
          .filter((name) => typeof gl[name] !== 'undefined');
        """), "[]")
    }

    private func expect(_ result: String, _ expected: [String: Any], file: StaticString = #filePath, line: UInt = #line) {
        guard let got = try? JSONSerialization.jsonObject(with: Data(result.utf8)) as? NSDictionary else {
            return XCTFail("not a JSON object: \(result)", file: file, line: line)
        }
        for (key, want) in expected {
            XCTAssertEqual(got[key] as? NSObject, want as? NSObject, "\(key) in \(result)", file: file, line: line)
        }
    }
}
#endif
