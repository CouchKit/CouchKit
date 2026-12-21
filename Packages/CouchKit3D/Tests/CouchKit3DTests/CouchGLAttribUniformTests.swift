import XCTest
import JavaScriptCore
import CouchGLShim
#if canImport(UIKit) && canImport(CanvasNative)
import UIKit
@testable import CouchKit3D
#endif

/// Constant vertex attributes (`vertexAttrib{1,2,3,4}fv`), `getShaderSource` and unsigned integer uniforms
/// (`uniform{2,3,4}ui`, `uniform{1,2,3,4}uiv`) that Three.js reaches from a ShaderMaterial.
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

    // MARK: - uniform{1,2,3,4}fv / uniform{1,2,3,4}iv / uniformMatrix{2,3,4}fv validation

    private let floatIntMatrixProgram = """
    const fimProgram = link(
      'attribute vec2 pos; void main() { gl_Position = vec4(pos, 0.0, 1.0); }',
      `precision highp float;
      uniform float f1; uniform vec2 f2; uniform vec3 f3; uniform vec4 f4;
      uniform int i1; uniform ivec2 i2; uniform ivec3 i3; uniform ivec4 i4;
      uniform mat2 m2; uniform mat3 m3; uniform mat4 m4;
      uniform int which;
      void main() {
        vec4 c = vec4(0.0);
        if (which == 1) c = vec4(f1, 0.0, 0.0, 1.0);
        else if (which == 2) c = vec4(f2, 0.0, 1.0);
        else if (which == 3) c = vec4(f3, 1.0);
        else if (which == 4) c = f4;
        else if (which == 5) c = vec4(float(i1) / 255.0, 0.0, 0.0, 1.0);
        else if (which == 6) c = vec4(vec2(i2) / 255.0, 0.0, 1.0);
        else if (which == 7) c = vec4(vec3(i3) / 255.0, 1.0);
        else if (which == 8) c = vec4(i4) / 255.0;
        else if (which == 9) c = vec4(m2[0], m2[1]);
        else if (which == 10) c = vec4(m3[0], m3[1].x);
        else if (which == 11) c = vec4(m4[0].x, m4[1].y, m4[2].z, m4[3].w);
        else c = vec4(m4[0].y, m4[1].x, m4[2].w, m4[3].z);
        gl_FragColor = c;
      }`, ['pos']);
    gl.useProgram(fimProgram); fullScreen();
    const UF = (name) => gl.getUniformLocation(fimProgram, name);
    const showFIM = (n) => { gl.uniform1i(UF('which'), n); return draw(); };
    drainErrors();
    """

    /// Exercises `uniform{1,2,3,4}fv`, `uniform{1,2,3,4}iv`, and `uniformMatrix{2,3,4}fv` across both the
    /// batched wrapper (`gl`) and the raw native context (`Object.getPrototypeOf(gl)`), verifying exact
    /// parity on valid updates, INVALID_VALUE for empty / unaligned / (WebGL 2) out-of-range / overflow /
    /// negative ranges, WebGL 1 ignoring extra range arguments, WebGL 1 vs WebGL 2 `transpose`, `null`
    /// location handling, detached buffers, wrong-program and relink-stale locations, reentrant synthetic
    /// location getters, and TypeErrors.
    private func checkUniformVectorAndMatrixValidation(version: Couch3DSurfaceConfig.Version) {
        let isWebGL2 = version == .webgl2
        let result = json("""
        const direct = Object.getPrototypeOf(gl);
        const isWebGL2 = \(isWebGL2 ? "true" : "false");
        const fimVS = 'attribute vec2 pos; void main() { gl_Position = vec4(pos, 0.0, 1.0); }';
        const fimFS = `precision highp float;
          uniform float f1; uniform vec2 f2; uniform vec3 f3; uniform vec4 f4;
          uniform int i1; uniform ivec2 i2; uniform ivec3 i3; uniform ivec4 i4;
          uniform mat2 m2; uniform mat3 m3; uniform mat4 m4;
          uniform int which;
          void main() {
            vec4 c = vec4(0.0);
            if (which == 1) c = vec4(f1, 0.0, 0.0, 1.0);
            else if (which == 2) c = vec4(f2, 0.0, 1.0);
            else if (which == 3) c = vec4(f3, 1.0);
            else if (which == 4) c = f4;
            else if (which == 5) c = vec4(float(i1) / 255.0, 0.0, 0.0, 1.0);
            else if (which == 6) c = vec4(vec2(i2) / 255.0, 0.0, 1.0);
            else if (which == 7) c = vec4(vec3(i3) / 255.0, 1.0);
            else if (which == 8) c = vec4(i4) / 255.0;
            else if (which == 9) c = vec4(m2[0], m2[1]);
            else if (which == 10) c = vec4(m3[0], m3[1].x);
            else if (which == 11) c = vec4(m4[0].x, m4[1].y, m4[2].z, m4[3].w);
            else c = vec4(m4[0].y, m4[1].x, m4[2].w, m4[3].z);
            gl_FragColor = c;
          }`;
        const otherProg = link(fimVS, fimFS, ['pos']);
        const otherLoc = {
          f4: gl.getUniformLocation(otherProg, 'f4'),
          i4: gl.getUniformLocation(otherProg, 'i4'),
          m4: gl.getUniformLocation(otherProg, 'm4'),
        };
        function runPath(ctx) {
          const e = () => ctx.getError();
          const prog = link(fimVS, fimFS, ['pos']);
          ctx.useProgram(prog);
          const U = (name) => ctx.getUniformLocation(prog, name);
          const show = (n) => { ctx.uniform1i(U('which'), n); return draw(); };
          const l = {
            f1: U('f1'), f2: U('f2'), f3: U('f3'), f4: U('f4'),
            i1: U('i1'), i2: U('i2'), i3: U('i3'), i4: U('i4'),
            m2: U('m2'), m3: U('m3'), m4: U('m4'),
          };
          drainErrors();
          const out = {};

          // Baseline valid values (Float32Array, Int32Array, plain Array, subarray).
          ctx.uniform1fv(l.f1, new Float32Array([0.2]));
          ctx.uniform2fv(l.f2, new Float32Array([0.2, 0.4]));
          ctx.uniform3fv(l.f3, [0.2, 0.4, 0.6]);
          ctx.uniform4fv(l.f4, new Float32Array([9, 0.2, 0.4, 0.6, 0.8, 9]).subarray(1, 5));
          ctx.uniform1iv(l.i1, new Int32Array([51]));
          ctx.uniform2iv(l.i2, [51, 102]);
          ctx.uniform3iv(l.i3, new Int32Array([51, 102, 153]));
          ctx.uniform4iv(l.i4, isWebGL2 ? [9, 51, 102, 153, 204] : [51, 102, 153, 204], isWebGL2 ? 1 : undefined, isWebGL2 ? 4 : undefined);
          ctx.uniformMatrix2fv(l.m2, false, new Float32Array([0.2, 0.4, 0.6, 0.8]));
          ctx.uniformMatrix3fv(l.m3, false, [0.2, 0.4, 0.6, 0.8, 0, 0, 0, 0, 0]);
          ctx.uniformMatrix4fv(l.m4, false, new Float32Array([
            0.2, 0, 0, 0,
            0, 0.4, 0, 0,
            0, 0, 0.6, 0,
            0, 0, 0, 0.8
          ]));
          out.baselineErr = e();
          out.baseline = {
            f1: show(1), f2: show(2), f3: show(3), f4: show(4),
            i1: show(5), i2: show(6), i3: show(7), i4: show(8),
            m2: show(9), m3: show(10), m4: show(11),
          };

          if (isWebGL2) {
            // WebGL 2: valid srcOffset / srcLength (including srcLength = 0 meaning "to end").
            ctx.uniform2fv(l.f2, new Float32Array([0, 0.4, 0.8]), 1, 2);
            ctx.uniform2fv(l.f2, [0, 0.2, 0.4], 1, 0);
            ctx.uniform2iv(l.i2, new Int32Array([0, 51, 102]), 1, 0);
            ctx.uniformMatrix2fv(l.m2, false, new Float32Array([9, 0.2, 0.4, 0.6, 0.8]), 1, 0);
            out.rangeBehaviorErr = e();
          } else {
            // WebGL 1: extra arguments beyond the 2-arg vector / 3-arg matrix signature are ignored per WebIDL
            // (valueOf is never called, bogus offsets don't fail valid data, and unaligned data still fails).
            let extraTouched = false;
            const poison = { valueOf() { extraTouched = true; throw new RangeError('should not run in WebGL 1'); } };
            ctx.uniform2fv(l.f2, new Float32Array([0.2, 0.4]), 5, 99);
            const e1 = e();
            ctx.uniform2fv(l.f2, new Float32Array([0.2, 0.4]), poison, poison);
            const e2 = e();
            ctx.uniform2iv(l.i2, new Int32Array([51, 102]), poison, 99);
            const e3 = e();
            ctx.uniformMatrix2fv(l.m2, false, new Float32Array([0.2, 0.4, 0.6, 0.8]), poison, 99);
            const e4 = e();
            // Unaligned length (3) must still raise INVALID_VALUE even when extra args would slice to 2 on WebGL 2.
            ctx.uniform2fv(l.f2, new Float32Array([1, 1, 1]), 1, 2);
            const eUnaligned = e();
            out.gl1ExtraArgs = { e1, e2, e3, e4, eUnaligned, extraTouched };
          }

          // Empty arrays / typed arrays / Sets -> INVALID_VALUE, uniforms unchanged.
          out.empty = [
            (ctx.uniform1fv(l.f1, []), e()),
            (ctx.uniform1fv(l.f1, new Float32Array(0)), e()),
            (ctx.uniform2fv(l.f2, new Float32Array(0)), e()),
            (ctx.uniform3fv(l.f3, []), e()),
            (ctx.uniform4fv(l.f4, new Float32Array(0)), e()),
            (ctx.uniform4fv(l.f4, new Set()), e()),
            (ctx.uniform1iv(l.i1, []), e()),
            (ctx.uniform1iv(l.i1, new Int32Array(0)), e()),
            (ctx.uniform2iv(l.i2, new Int32Array(0)), e()),
            (ctx.uniform3iv(l.i3, []), e()),
            (ctx.uniform4iv(l.i4, new Int32Array(0)), e()),
            (ctx.uniformMatrix2fv(l.m2, false, new Float32Array(0)), e()),
            (ctx.uniformMatrix3fv(l.m3, false, []), e()),
            (ctx.uniformMatrix4fv(l.m4, false, new Float32Array(0)), e()),
          ];

          // Non-multiples of width (both shorter and longer than width) -> INVALID_VALUE, no silent truncation.
          out.badLen = [
            (ctx.uniform2fv(l.f2, [1]), e()),
            (ctx.uniform2fv(l.f2, new Float32Array([1, 1, 1])), e()),
            (ctx.uniform2fv(l.f2, [1, 1, 1]), e()),
            (ctx.uniform3fv(l.f3, new Float32Array([1, 1])), e()),
            (ctx.uniform3fv(l.f3, new Float32Array([1, 1, 1, 1])), e()),
            (ctx.uniform3fv(l.f3, [1, 1, 1, 1, 1]), e()),
            (ctx.uniform4fv(l.f4, new Float32Array([1, 1, 1])), e()),
            (ctx.uniform4fv(l.f4, new Float32Array([1, 1, 1, 1, 1])), e()),
            (ctx.uniform4fv(l.f4, [1, 1, 1, 1, 1, 1]), e()),
            (ctx.uniform2iv(l.i2, [1]), e()),
            (ctx.uniform2iv(l.i2, new Int32Array([1, 1, 1])), e()),
            (ctx.uniform3iv(l.i3, [1, 1]), e()),
            (ctx.uniform3iv(l.i3, new Int32Array([1, 1, 1, 1])), e()),
            (ctx.uniform4iv(l.i4, [1, 1, 1]), e()),
            (ctx.uniform4iv(l.i4, new Int32Array([1, 1, 1, 1, 1])), e()),
            (ctx.uniformMatrix2fv(l.m2, false, new Float32Array(3)), e()),
            (ctx.uniformMatrix2fv(l.m2, false, new Float32Array(5)), e()),
            (ctx.uniformMatrix2fv(l.m2, false, [1, 1, 1, 1, 1, 1]), e()),
            (ctx.uniformMatrix3fv(l.m3, false, new Float32Array(8)), e()),
            (ctx.uniformMatrix3fv(l.m3, false, new Float32Array(10)), e()),
            (ctx.uniformMatrix4fv(l.m4, false, new Float32Array(15)), e()),
            (ctx.uniformMatrix4fv(l.m4, false, new Float32Array(20)), e()),
          ];

          const f4a = new Float32Array([1, 1, 1, 1]);
          const i4a = new Int32Array([255, 255, 255, 255]);
          const m4a = new Float32Array(16).fill(1);
          if (isWebGL2) {
            // WebGL 2 invalid srcOffset / srcLength (negative, at end with length 0, past end, overflow, unaligned slice).
            out.badRanges = [
              (ctx.uniform1fv(l.f1, f4a, 4, 0), e()),
              (ctx.uniform2fv(l.f2, [1, 1, 1, 1], 4, 0), e()),
              (ctx.uniform1iv(l.i1, i4a, 4, 0), e()),
              (ctx.uniformMatrix4fv(l.m4, false, m4a, 16, 0), e()),
              (ctx.uniform2fv(l.f2, f4a, 5), e()),
              (ctx.uniform2fv(l.f2, [1, 1], 3), e()),
              (ctx.uniform2iv(l.i2, i4a, 5), e()),
              (ctx.uniformMatrix2fv(l.m2, false, f4a, 5), e()),
              (ctx.uniform2fv(l.f2, f4a, -1), e()),
              (ctx.uniform2fv(l.f2, [1, 1], -1), e()),
              (ctx.uniform2fv(l.f2, f4a, 4294967296), e()),
              (ctx.uniform2fv(l.f2, [1, 1], 1e20), e()),
              (ctx.uniform2iv(l.i2, i4a, -1), e()),
              (ctx.uniformMatrix4fv(l.m4, false, m4a, -1), e()),
              (ctx.uniform2fv(l.f2, f4a, 0, -1), e()),
              (ctx.uniform2fv(l.f2, [1, 1, 1, 1], 0, -2), e()),
              (ctx.uniform2iv(l.i2, i4a, 0, -1), e()),
              (ctx.uniformMatrix2fv(l.m2, false, f4a, 0, -1), e()),
              (ctx.uniform2fv(l.f2, f4a, 2, 4), e()),
              (ctx.uniform2fv(l.f2, f4a, 2, 0xFFFFFFFF), e()),
              (ctx.uniform2fv(l.f2, [1, 1, 1, 1], 0xFFFFFFFE, 4), e()),
              (ctx.uniform2iv(l.i2, i4a, 2, 0xFFFFFFFF), e()),
              (ctx.uniformMatrix2fv(l.m2, false, f4a, 2, 4), e()),
              (ctx.uniformMatrix4fv(l.m4, false, m4a, 4, 0xFFFFFFFF), e()),
              (ctx.uniform2fv(l.f2, f4a, 1, 0), e()),
              (ctx.uniform2fv(l.f2, f4a, 0, 3), e()),
              (ctx.uniform4fv(l.f4, [1, 1, 1, 1], 0, 2), e()),
              (ctx.uniform2iv(l.i2, i4a, 1, 0), e()),
              (ctx.uniformMatrix2fv(l.m2, false, f4a, 1, 0), e()),
              (ctx.uniformMatrix4fv(l.m4, false, m4a, 0, 12), e()),
            ];
          }

          // Wrong-program locations -> INVALID_OPERATION without mutating the active program's uniforms.
          out.wrongProgram = [
            (ctx.uniform4fv(otherLoc.f4, new Float32Array([1, 1, 1, 1])), e()),
            (ctx.uniform4iv(otherLoc.i4, new Int32Array([255, 255, 255, 255])), e()),
            (ctx.uniformMatrix4fv(otherLoc.m4, false, m4a), e()),
          ];
          // Switch program and send old program's location in the same batch without an intervening flush.
          ctx.useProgram(otherProg);
          ctx.uniform4fv(l.f4, new Float32Array([1, 1, 1, 1]));
          ctx.useProgram(prog);
          out.wrongProgramInBatch = e();

          // Uniform values must be completely unchanged by every rejected call above.
          out.unchanged = {
            f1: show(1), f2: show(2), f3: show(3), f4: show(4),
            i1: show(5), i2: show(6), i3: show(7), i4: show(8),
            m2: show(9), m3: show(10), m4: show(11),
          };

          // Detached buffers: pre-detached (WebGL 1 & 2) and detached inside srcOffset.valueOf() (WebGL 2) -> INVALID_VALUE.
          if (typeof ArrayBuffer.prototype.transfer === 'function') {
            const preF = new Float32Array([1, 1, 1, 1]); preF.buffer.transfer();
            const preI = new Int32Array([1, 1, 1, 1]); preI.buffer.transfer();
            const preM = new Float32Array(16).fill(1); preM.buffer.transfer();
            const det = [
              (ctx.uniform4fv(l.f4, preF), e()),
              (ctx.uniform4iv(l.i4, preI), e()),
              (ctx.uniformMatrix4fv(l.m4, false, preM), e()),
            ];
            if (isWebGL2) {
              const midF = new Float32Array([1, 1, 1, 1]);
              det.push((ctx.uniform2fv(l.f2, midF, { valueOf() { midF.buffer.transfer(); return 0; } }), e()));
            }
            out.detached = det;
          } else {
            out.detached = 'skipped';
          }

          // null location: no-op without error for vector setters and non-transposed matrices.
          ctx.uniform2fv(null, new Float32Array([1, 2]));
          ctx.uniform2fv(null, new Float32Array([1]));
          ctx.uniform2fv(null, [1]);
          ctx.uniform2fv(null, f4a, 5);
          ctx.uniform2iv(null, [1]);
          ctx.uniformMatrix4fv(null, false, new Float32Array(16));
          ctx.uniformMatrix4fv(null, false, new Float32Array(3));
          out.nullLocation = e();

          // transpose = true: INVALID_VALUE on WebGL 1 (both valid and null location), valid on WebGL 2.
          const rowMajor4 = new Float32Array([
            0.2, 0.4, 0, 0,
            0.6, 0.4, 0, 0,
            0, 0, 0.6, 0.8,
            0, 0, 0.2, 0.8
          ]);
          ctx.uniformMatrix2fv(l.m2, true, new Float32Array([0.2, 0.4, 0.6, 0.8]));
          const tM2 = e();
          ctx.uniformMatrix3fv(l.m3, true, new Float32Array([0.2, 0.4, 0.6, 0.8, 0, 0, 0, 0, 0]));
          const tM3 = e();
          ctx.uniformMatrix4fv(l.m4, true, rowMajor4);
          const tM4 = e();
          ctx.uniformMatrix4fv(null, true, rowMajor4);
          const tNull = e();
          out.transpose = [tM2, tM3, tM4, tNull];
          out.transposePixel = show(12);

          // Non-WebGLUniformLocation handles (including synthetic __id and reentrant getters) -> TypeError, getter never runs.
          let locGetterRan = false;
          const vNoDetach = new Float32Array([1, 1, 1, 1]);
          const mNoDetach = new Float32Array(16).fill(1);
          const evilLoc = { get __id() { locGetterRan = true; if (vNoDetach.buffer.transfer) vNoDetach.buffer.transfer(); return l.f4.__id; } };
          out.types = [
            thrown(() => ctx.uniform4fv(l.f4)),
            thrown(() => ctx.uniform4fv(l.f4, null)),
            thrown(() => ctx.uniform4fv(l.f4, 42)),
            thrown(() => ctx.uniform4iv(l.i4)),
            thrown(() => ctx.uniform4iv(l.i4, null)),
            thrown(() => ctx.uniformMatrix4fv(l.m4, false)),
            thrown(() => ctx.uniformMatrix4fv(l.m4, false, null)),
            thrown(() => ctx.uniformMatrix4fv(l.m4, false, {})),
            thrown(() => ctx.uniform4fv({}, vNoDetach)),
            thrown(() => ctx.uniform4fv({ __id: l.f4.__id }, vNoDetach)),
            thrown(() => ctx.uniform4fv(evilLoc, vNoDetach)),
            thrown(() => ctx.uniform4fv(prog, vNoDetach)),
            thrown(() => ctx.uniform4iv({ __id: l.i4.__id }, i4a)),
            thrown(() => ctx.uniformMatrix4fv({ __id: l.m4.__id }, false, mNoDetach)),
            thrown(() => ctx.uniformMatrix4fv(evilLoc, false, mNoDetach)),
          ];
          out.locGetterRan = locGetterRan;
          out.vStillAttached = vNoDetach.length === 4;

          // Post-relink stale locations -> INVALID_OPERATION without mutating uniforms.
          ctx.linkProgram(prog);
          ctx.useProgram(prog);
          const freshF4 = ctx.getUniformLocation(prog, 'f4');
          const freshI4 = ctx.getUniformLocation(prog, 'i4');
          const freshM4 = ctx.getUniformLocation(prog, 'm4');
          ctx.uniform4fv(freshF4, new Float32Array([0.2, 0.4, 0.6, 0.8]));
          ctx.uniform4iv(freshI4, new Int32Array([51, 102, 153, 204]));
          ctx.uniformMatrix4fv(freshM4, false, new Float32Array([
            0.2, 0, 0, 0,
            0, 0.4, 0, 0,
            0, 0, 0.6, 0,
            0, 0, 0, 0.8
          ]));
          out.relinkErr = [
            e(),
            (ctx.uniform4fv(l.f4, new Float32Array([1, 1, 1, 1])), e()),
            (ctx.uniform4iv(l.i4, new Int32Array([255, 255, 255, 255])), e()),
            (ctx.uniformMatrix4fv(l.m4, false, m4a), e()),
          ];
          out.afterRelink = { f4: show(4), i4: show(8), m4: show(11) };
          out.endErr = e();
          return out;
        }
        const batched = runPath(gl);
        const raw = runPath(direct);
        return { batched, raw, identical: JSON.stringify(batched) === JSON.stringify(raw) };
        """)

        guard let root = try? JSONSerialization.jsonObject(with: Data(result.utf8)) as? [String: Any],
              let batched = root["batched"] as? [String: Any] else {
            return XCTFail("not a JSON object: \(result)")
        }
        XCTAssertEqual(root["identical"] as? Bool, true, "batched and direct paths must match 100%: \(result)")
        XCTAssertEqual(batched["baselineErr"] as? Int, 0)
        if isWebGL2 {
            XCTAssertEqual(batched["rangeBehaviorErr"] as? Int, 0)
            XCTAssertEqual(batched["badRanges"] as? [Int], Array(repeating: 1281, count: 30))
        } else {
            let extra = batched["gl1ExtraArgs"] as? [String: Any]
            XCTAssertEqual(extra?["e1"] as? Int, 0)
            XCTAssertEqual(extra?["e2"] as? Int, 0)
            XCTAssertEqual(extra?["e3"] as? Int, 0)
            XCTAssertEqual(extra?["e4"] as? Int, 0)
            XCTAssertEqual(extra?["eUnaligned"] as? Int, 1281)
            XCTAssertEqual(extra?["extraTouched"] as? Bool, false)
        }
        XCTAssertEqual(batched["empty"] as? [Int], Array(repeating: 1281, count: 14))
        XCTAssertEqual(batched["badLen"] as? [Int], Array(repeating: 1281, count: 22))
        XCTAssertEqual(batched["wrongProgram"] as? [Int], [1282, 1282, 1282])
        XCTAssertEqual(batched["wrongProgramInBatch"] as? Int, 1282)
        XCTAssertEqual(batched["baseline"] as? NSDictionary, batched["unchanged"] as? NSDictionary,
                       "rejected uniform calls must leave uniform values unchanged")
        if let detached = batched["detached"] as? [Int] {
            XCTAssertEqual(detached, Array(repeating: 1281, count: isWebGL2 ? 4 : 3))
        } else {
            XCTAssertEqual(batched["detached"] as? String, "skipped")
        }
        XCTAssertEqual(batched["nullLocation"] as? Int, 0)
        XCTAssertEqual(batched["transpose"] as? [Int], isWebGL2 ? [0, 0, 0, 0] : [1281, 1281, 1281, 1281])
        XCTAssertEqual(batched["transposePixel"] as? [Int], isWebGL2 ? [153, 102, 51, 204] : [0, 0, 0, 0])
        XCTAssertEqual(batched["types"] as? [String], Array(repeating: "TypeError", count: 15))
        XCTAssertEqual(batched["locGetterRan"] as? Bool, false)
        XCTAssertEqual(batched["vStillAttached"] as? Bool, true)
        XCTAssertEqual(batched["relinkErr"] as? [Int], [0, 1282, 1282, 1282])
        XCTAssertEqual(batched["afterRelink"] as? NSDictionary,
                       ["f4": [51, 102, 153, 204], "i4": [51, 102, 153, 204], "m4": [51, 102, 153, 204]] as NSDictionary)
        XCTAssertEqual(batched["endErr"] as? Int, 0)
    }

    func testUniformVectorAndMatrixValidationOnWebGL1() throws {
        try makeGL(.webgl1)
        js(floatIntMatrixProgram)
        checkUniformVectorAndMatrixValidation(version: .webgl1)
    }

    func testUniformVectorAndMatrixValidationOnWebGL2() throws {
        try makeGL(.webgl2)
        js(floatIntMatrixProgram)
        checkUniformVectorAndMatrixValidation(version: .webgl2)
    }

    /// Cross-context foreign `WebGLUniformLocation` handles must raise INVALID_OPERATION without mutating
    /// uniforms, while `null` / non-sequence data still throws TypeError first (WebIDL argument conversion
    /// order), identically on batched and direct paths for WebGL 1 and WebGL 2.
    private func checkUniformVectorAndMatrixForeignLocation(version: Couch3DSurfaceConfig.Version) throws {
        try makeGL(version)
        js(floatIntMatrixProgram)
        let other = Couch3DSurface(config: Couch3DSurfaceConfig(version: version, antialias: false, globalName: "otherGL"))
        let otherHost = UIView(frame: CGRect(x: 0, y: 0, width: 16, height: 16))
        other.mount(in: otherHost)
        other.install(into: ctx)
        try XCTSkipIf(other.activeVersion != version, "could not create second \(version.contextType) context")
        let result = json("""
        const direct = Object.getPrototypeOf(gl);
        const vs = otherGL.createShader(otherGL.VERTEX_SHADER);
        otherGL.shaderSource(vs, 'attribute vec2 pos; void main() { gl_Position = vec4(pos, 0.0, 1.0); }');
        otherGL.compileShader(vs);
        const fs = otherGL.createShader(otherGL.FRAGMENT_SHADER);
        otherGL.shaderSource(fs, 'precision highp float; uniform vec4 f4; uniform ivec4 i4; uniform mat4 m4; void main() { gl_FragColor = m4 * f4 + vec4(i4); }');
        otherGL.compileShader(fs);
        const op = otherGL.createProgram();
        otherGL.attachShader(op, vs); otherGL.attachShader(op, fs); otherGL.linkProgram(op);
        const foreignF4 = otherGL.getUniformLocation(op, 'f4');
        const foreignI4 = otherGL.getUniformLocation(op, 'i4');
        const foreignM4 = otherGL.getUniformLocation(op, 'm4');

        gl.uniform4fv(UF('f4'), new Float32Array([0.2, 0.4, 0.6, 0.8]));
        gl.uniform4iv(UF('i4'), new Int32Array([51, 102, 153, 204]));
        gl.uniformMatrix4fv(UF('m4'), false, new Float32Array([
          0.2, 0, 0, 0,
          0, 0.4, 0, 0,
          0, 0, 0.6, 0,
          0, 0, 0, 0.8
        ]));

        function runPath(ctx) {
          const e = () => ctx.getError();
          drainErrors();
          const fvErr = (ctx.uniform4fv(foreignF4, new Float32Array([1, 1, 1, 1])), e());
          const ivErr = (ctx.uniform4iv(foreignI4, new Int32Array([255, 255, 255, 255])), e());
          const matErr = (ctx.uniformMatrix4fv(foreignM4, false, new Float32Array(16).fill(1)), e());
          const typeFirst = [
            thrown(() => ctx.uniform4fv(foreignF4, null)),
            thrown(() => ctx.uniform4iv(foreignI4, null)),
            thrown(() => ctx.uniformMatrix4fv(foreignM4, false, null)),
          ];
          const errAfterTypeError = e();
          return {
            located: foreignF4 !== null && foreignI4 !== null && foreignM4 !== null,
            fvErr, ivErr, matErr, typeFirst, errAfterTypeError,
            f4: showFIM(4), i4: showFIM(8), m4: showFIM(11),
          };
        }
        const batched = runPath(gl);
        const raw = runPath(direct);
        return { batched, raw, identical: JSON.stringify(batched) === JSON.stringify(raw) };
        """)
        guard let root = try? JSONSerialization.jsonObject(with: Data(result.utf8)) as? [String: Any],
              let batched = root["batched"] as? [String: Any] else {
            return XCTFail("not a JSON object: \(result)")
        }
        XCTAssertEqual(root["identical"] as? Bool, true, result)
        XCTAssertEqual(batched["located"] as? Bool, true)
        XCTAssertEqual(batched["fvErr"] as? Int, 1282)
        XCTAssertEqual(batched["ivErr"] as? Int, 1282)
        XCTAssertEqual(batched["matErr"] as? Int, 1282)
        XCTAssertEqual(batched["typeFirst"] as? [String], ["TypeError", "TypeError", "TypeError"])
        XCTAssertEqual(batched["errAfterTypeError"] as? Int, 0)
        XCTAssertEqual(batched["f4"] as? [Int], [51, 102, 153, 204])
        XCTAssertEqual(batched["i4"] as? [Int], [51, 102, 153, 204])
        XCTAssertEqual(batched["m4"] as? [Int], [51, 102, 153, 204])
        withExtendedLifetime((other, otherHost)) {}
    }

    func testUniformVectorAndMatrixForeignLocationOnWebGL1() throws {
        try checkUniformVectorAndMatrixForeignLocation(version: .webgl1)
    }

    func testUniformVectorAndMatrixForeignLocationOnWebGL2() throws {
        try checkUniformVectorAndMatrixForeignLocation(version: .webgl2)
    }

    /// Exercises `COUCH_GL_OP_UNIFORM_FV` and `COUCH_GL_OP_UNIFORM_MATRIX` replay directly in `exec_batch_op`
    /// by writing records straight into a raw native batch queue (bypassing the JS wrapper's fallthrough),
    /// including foreign, bogus, wrong-program (after batched `useProgram`), and post-relink stale locations.
    private func checkBatchReplayUniformValidation(version: Couch3DSurfaceConfig.Version) throws {
        let rawSurface = Couch3DSurface(config: Couch3DSurfaceConfig(version: version, antialias: false))
        let rawHost = UIView(frame: CGRect(x: 0, y: 0, width: 32, height: 32))
        rawSurface.mount(in: rawHost)
        try XCTSkipIf(rawSurface.activeVersion != version, "CanvasNative could not create a \(version.contextType) context")
        let otherSurface = Couch3DSurface(config: Couch3DSurfaceConfig(version: version, antialias: false))
        let otherHost = UIView(frame: CGRect(x: 0, y: 0, width: 16, height: 16))
        otherSurface.mount(in: otherHost)
        try XCTSkipIf(otherSurface.activeVersion != version, "CanvasNative could not create second \(version.contextType) context")

        let rawCtx = JSContext()!
        var rawExceptions: [String] = []
        rawCtx.exceptionHandler = { _, exc in rawExceptions.append(exc?.toString() ?? "unknown") }
        guard let state = UnsafeMutableRawPointer(bitPattern: Int(rawSurface.canvas.nativeContext)),
              couch_gl_install(rawCtx.jsGlobalContextRef, state, Int32(version.rawValue), "rawGL") != nil,
              let otherState = UnsafeMutableRawPointer(bitPattern: Int(otherSurface.canvas.nativeContext)),
              couch_gl_install(rawCtx.jsGlobalContextRef, otherState, Int32(version.rawValue), "otherRawGL") != nil else {
            return XCTFail("couch_gl_install failed")
        }
        let isWebGL2 = version == .webgl2
        let res = try XCTUnwrap(rawCtx.evaluateScript("""
        (function () {
          const gl = rawGL;
          const arrays = gl.__registerBatch();
          if (!arrays) return JSON.stringify({ error: 'no batch' });
          const Q = arrays[0], P = arrays[1], H = arrays[2];
          function makeProg(g) {
            const vs = g.createShader(g.VERTEX_SHADER);
            g.shaderSource(vs, \(isWebGL2 ? "'#version 300 es\\nin vec2 pos; void main() { gl_Position = vec4(pos, 0.0, 1.0); }'" : "'attribute vec2 pos; void main() { gl_Position = vec4(pos, 0.0, 1.0); }'"));
            g.compileShader(vs);
            const fs = g.createShader(g.FRAGMENT_SHADER);
            g.shaderSource(fs, \(isWebGL2 ? "'#version 300 es\\nprecision highp float; precision highp int; uniform vec4 f4; uniform ivec4 i4; uniform uvec4 u4; uniform mat4 m4; out vec4 o; void main() { o = m4 * f4 + vec4(i4) + vec4(u4); }'" : "'precision mediump float; uniform vec4 f4; uniform ivec4 i4; uniform mat4 m4; void main() { gl_FragColor = m4 * f4 + vec4(i4); }'"));
            g.compileShader(fs);
            const p = g.createProgram();
            g.attachShader(p, vs); g.attachShader(p, fs); g.linkProgram(p);
            return p;
          }
          const isWebGL2 = \(isWebGL2 ? "true" : "false");
          const PI = new Int32Array(P.buffer, P.byteOffset, P.byteLength >>> 2);
          const PU = new Uint32Array(P.buffer, P.byteOffset, P.byteLength >>> 2);
          const p = makeProg(gl);
          const pOther = makeProg(gl);
          const pForeign = makeProg(otherRawGL);
          gl.useProgram(p);
          const lf4 = gl.getUniformLocation(p, 'f4');
          const li4 = gl.getUniformLocation(p, 'i4');
          const lu4 = isWebGL2 ? gl.getUniformLocation(p, 'u4') : null;
          const lm4 = gl.getUniformLocation(p, 'm4');
          const lf4Other = gl.getUniformLocation(pOther, 'f4');
          const li4Other = gl.getUniformLocation(pOther, 'i4');
          const lu4Other = isWebGL2 ? gl.getUniformLocation(pOther, 'u4') : null;
          const lm4Other = gl.getUniformLocation(pOther, 'm4');
          const lf4Foreign = otherRawGL.getUniformLocation(pForeign, 'f4');
          const li4Foreign = otherRawGL.getUniformLocation(pForeign, 'i4');
          const lu4Foreign = isWebGL2 ? otherRawGL.getUniformLocation(pForeign, 'u4') : null;
          const lm4Foreign = otherRawGL.getUniformLocation(pForeign, 'm4');
          gl.uniform4fv(lf4, new Float32Array([0.25, 0.5, 0.75, 1.0]));
          gl.uniform4iv(li4, new Int32Array([-10, 20, -30, 40]));
          if (isWebGL2) gl.uniform4uiv(lu4, new Uint32Array([10, 20, 30, 40]));
          gl.uniformMatrix4fv(lm4, false, new Float32Array([
            0.25, 0, 0, 0,  0, 0.5, 0, 0,  0, 0, 0.75, 0,  0, 0, 0, 1.0
          ]));
          while (gl.getError() !== gl.NO_ERROR) {}

          function replayFV(locId, width, count, fillVal) {
            const v = fillVal === undefined ? 1.0 : fillVal;
            for (let k = 0; k < count; k++) P[k] = v;
            Q[0] = 13; Q[1] = locId; Q[2] = width; Q[3] = 0; Q[4] = count;
            H[0] = 5; H[1] = count;
            gl.__flushBatch();
            return gl.getError();
          }
          function replayIV(locId, width, count, vals) {
            for (let k = 0; k < count; k++) PI[k] = vals ? vals[k % vals.length] : 7;
            Q[0] = 37; Q[1] = locId; Q[2] = width; Q[3] = 0; Q[4] = count;
            H[0] = 5; H[1] = count;
            gl.__flushBatch();
            return gl.getError();
          }
          function replayUIV(locId, width, count, vals) {
            for (let k = 0; k < count; k++) PU[k] = vals ? vals[k % vals.length] : 7;
            Q[0] = 38; Q[1] = locId; Q[2] = width; Q[3] = 0; Q[4] = count;
            H[0] = 5; H[1] = count;
            gl.__flushBatch();
            return gl.getError();
          }
          function replayMat(locId, width, transpose, count, fillVal) {
            const v = fillVal === undefined ? 1.0 : fillVal;
            for (let k = 0; k < count; k++) P[k] = v;
            Q[0] = 14; Q[1] = locId; Q[2] = width; Q[3] = transpose; Q[4] = 0; Q[5] = count;
            H[0] = 6; H[1] = count;
            gl.__flushBatch();
            return gl.getError();
          }
          // Same-batch useProgram(pOther) followed by uniform4fv/iv/uiv(old loc) must reject as wrong-program.
          for (let k = 0; k < 4; k++) P[k] = 9.0;
          Q[0] = 15; Q[1] = pOther.__id;
          Q[2] = 13; Q[3] = lf4.__id; Q[4] = 4; Q[5] = 0; Q[6] = 4;
          Q[7] = 15; Q[8] = p.__id;
          H[0] = 9; H[1] = 4;
          gl.__flushBatch();
          const batchSwitchWrongProg = gl.getError();

          for (let k = 0; k < 4; k++) PI[k] = 99;
          Q[0] = 15; Q[1] = pOther.__id;
          Q[2] = 37; Q[3] = li4.__id; Q[4] = 4; Q[5] = 0; Q[6] = 4;
          Q[7] = 15; Q[8] = p.__id;
          H[0] = 9; H[1] = 4;
          gl.__flushBatch();
          const batchSwitchWrongProgIV = gl.getError();

          const fvWrongProg = replayFV(lf4Other.__id, 4, 4, 9.0);
          const ivWrongProg = replayIV(li4Other.__id, 4, 4, [99]);
          const matWrongProg = replayMat(lm4Other.__id, 16, 0, 16, 9.0);
          const fvForeign = replayFV(lf4Foreign.__id, 4, 4, 9.0);
          const ivForeign = replayIV(li4Foreign.__id, 4, 4, [99]);
          const matForeign = replayMat(lm4Foreign.__id, 16, 0, 16, 9.0);
          const fvBogus = replayFV(999999, 4, 4, 9.0);
          const ivBogus = replayIV(999999, 4, 4, [99]);
          const matWrongKind = replayMat(p.__id, 16, 0, 16, 9.0);
          const f4Unchanged = Array.from(gl.getUniform(p, lf4));
          const i4Unchanged = Array.from(gl.getUniform(p, li4));

          const fvZero = replayFV(lf4.__id, 4, 0);
          const fvShort = replayFV(lf4.__id, 4, 3);
          const fvOver = replayFV(lf4.__id, 4, 5);
          const fvValid = replayFV(lf4.__id, 4, 4);
          const fvNullBad = replayFV(0, 4, 3);
          const fvFracWidth = replayFV(lf4.__id, 4.5, 4, 9.0);
          // Submitted payloadCount (H[1]=1) < record count (4): must stop before reading stale P[1..3].
          P[0] = 9.0; P[1] = 9.0; P[2] = 9.0; P[3] = 9.0;
          Q[0] = 13; Q[1] = lf4.__id; Q[2] = 4; Q[3] = 0; Q[4] = 4;
          H[0] = 5; H[1] = 1;
          gl.__flushBatch();
          const fvPastPayload = gl.getError();
          const f4AfterBadBatch = Array.from(gl.getUniform(p, lf4));

          const ivZero = replayIV(li4.__id, 4, 0);
          const ivShort = replayIV(li4.__id, 4, 3);
          const ivOver = replayIV(li4.__id, 4, 5);
          const ivValid = replayIV(li4.__id, 4, 4, [-2147483648, -1, 42, 2147483647]);
          const ivFracWidth = replayIV(li4.__id, 4.5, 4, [99, 99, 99, 99]);
          PI[0] = 77; PI[1] = 77; PI[2] = 77; PI[3] = 77;
          Q[0] = 37; Q[1] = li4.__id; Q[2] = 4; Q[3] = 0; Q[4] = 4;
          H[0] = 5; H[1] = 1;
          gl.__flushBatch();
          const ivPastPayload = gl.getError();
          const i4Updated = Array.from(gl.getUniform(p, li4));
          const ivNullBad = replayIV(0, 4, 3);
          const matZero = replayMat(lm4.__id, 16, 0, 0);
          const matShort = replayMat(lm4.__id, 16, 0, 15);
          const matOver = replayMat(lm4.__id, 16, 0, 20);
          const matValid = replayMat(lm4.__id, 16, 0, 16);
          const matFracWidth = replayMat(lm4.__id, 16.5, 0, 16, 9.0);
          const m4Diag = [0, 5, 10, 15].map((k) => gl.getUniform(p, lm4)[k]);
          const matNullBad = replayMat(0, 16, 0, 15);
          const matTranspose = replayMat(lm4.__id, 16, 1, 16);
          const matNullTranspose = replayMat(0, 16, 1, 16);

          // WebGL 2-only ops: UIV, BIND_BUFFER_BASE, BIND_BUFFER_RANGE (ignored safely on WebGL 1).
          let uivRes = null, uboReplay = null;
          if (isWebGL2) {
            const uivWrongProg = replayUIV(lu4Other.__id, 4, 4, [99]);
            const uivForeign = replayUIV(lu4Foreign.__id, 4, 4, [99]);
            const uivBogus = replayUIV(999999, 4, 4, [99]);
            const u4Unchanged = Array.from(gl.getUniform(p, lu4));
            const uivZero = replayUIV(lu4.__id, 4, 0);
            const uivShort = replayUIV(lu4.__id, 4, 3);
            const uivOver = replayUIV(lu4.__id, 4, 5);
            const uivValid = replayUIV(lu4.__id, 4, 4, [0xDEADBEEF, 0xFFFFFFFF, 0x7F800001, 42]);
            const uivFracWidth = replayUIV(lu4.__id, 4.5, 4, [99, 99, 99, 99]);
            PU[0] = 77; PU[1] = 77; PU[2] = 77; PU[3] = 77;
            Q[0] = 38; Q[1] = lu4.__id; Q[2] = 4; Q[3] = 0; Q[4] = 4;
            H[0] = 5; H[1] = 1;
            gl.__flushBatch();
            const uivPastPayload = gl.getError();
            const u4Updated = Array.from(gl.getUniform(p, lu4));
            const uivNullBad = replayUIV(0, 4, 3);
            uivRes = { uivWrongProg, uivForeign, uivBogus, u4Unchanged, uivZero, uivShort, uivOver, uivValid, uivFracWidth, uivPastPayload, u4Updated, uivNullBad };

            function replayBase(target, index, bufId) {
              Q[0] = 35; Q[1] = target; Q[2] = index; Q[3] = bufId;
              H[0] = 4; H[1] = 0;
              gl.__flushBatch();
              return gl.getError();
            }
            function replayRange(target, index, bufId, off, sz) {
              Q[0] = 36; Q[1] = target; Q[2] = index; Q[3] = bufId; Q[4] = off; Q[5] = sz;
              H[0] = 6; H[1] = 0;
              gl.__flushBatch();
              return gl.getError();
            }
            const ubo = gl.createBuffer();
            gl.bindBuffer(gl.UNIFORM_BUFFER, ubo);
            gl.bufferData(gl.UNIFORM_BUFFER, 512, gl.STATIC_DRAW);
            const idxBuf = gl.createBuffer();
            gl.bindBuffer(gl.ELEMENT_ARRAY_BUFFER, idxBuf);
            gl.bufferData(gl.ELEMENT_ARRAY_BUFFER, 16, gl.STATIC_DRAW);
            const delBuf = gl.createBuffer();
            gl.deleteBuffer(delBuf);
            const foreignBuf = otherRawGL.createBuffer();
            const align = gl.getParameter(gl.UNIFORM_BUFFER_OFFSET_ALIGNMENT);
            const maxBindings = gl.getParameter(gl.MAX_UNIFORM_BUFFER_BINDINGS);
            while (gl.getError() !== gl.NO_ERROR) {}
            const baseOk = replayBase(gl.UNIFORM_BUFFER, 1, ubo.__id);
            const baseBoundMatches = gl.getIndexedParameter(gl.UNIFORM_BUFFER_BINDING, 1) === ubo;
            const rangeOk = replayRange(gl.UNIFORM_BUFFER, 1, ubo.__id, align, 64);
            const rangeStart = gl.getIndexedParameter(gl.UNIFORM_BUFFER_START, 1);
            const rangeSize = gl.getIndexedParameter(gl.UNIFORM_BUFFER_SIZE, 1);
            const baseUnbind = replayBase(gl.UNIFORM_BUFFER, 1, 0);
            const baseUnboundNull = gl.getIndexedParameter(gl.UNIFORM_BUFFER_BINDING, 1) === null;
            replayBase(gl.UNIFORM_BUFFER, 1, ubo.__id);
            const rangeNullZero = replayRange(gl.UNIFORM_BUFFER, 1, 0, 0, 0);
            const rangeNullZeroUnbound = gl.getIndexedParameter(gl.UNIFORM_BUFFER_BINDING, 1) === null;
            replayBase(gl.UNIFORM_BUFFER, 1, ubo.__id);
            const rangeNullNeg = replayRange(gl.UNIFORM_BUFFER, 1, 0, -16, -16);
            const rangeNullNegUnbound = gl.getIndexedParameter(gl.UNIFORM_BUFFER_BINDING, 1) === null;
            const baseBadTarget = replayBase(0x1234, 0, ubo.__id);
            const rangeBadTarget = replayRange(0x1234, 0, ubo.__id, 0, 16);
            const baseDeleted = replayBase(gl.UNIFORM_BUFFER, 0, delBuf.__id);
            const rangeForeign = replayRange(gl.UNIFORM_BUFFER, 0, foreignBuf.__id, 0, 16);
            const baseBogus = replayBase(gl.UNIFORM_BUFFER, 0, 999999);
            const baseWrongKind = replayBase(gl.UNIFORM_BUFFER, 0, p.__id);
            const baseElementConflict = replayBase(gl.UNIFORM_BUFFER, 0, idxBuf.__id);
            const rangeElementConflict = replayRange(gl.UNIFORM_BUFFER, 0, idxBuf.__id, 0, 16);
            const rangeNegOff = replayRange(gl.UNIFORM_BUFFER, 0, ubo.__id, -1, 16);
            const rangeNegSize = replayRange(gl.UNIFORM_BUFFER, 0, ubo.__id, 0, -16);
            const rangeZeroSize = replayRange(gl.UNIFORM_BUFFER, 0, ubo.__id, 0, 0);
            const basePastMax = replayBase(gl.UNIFORM_BUFFER, maxBindings, ubo.__id);
            uboReplay = {
              baseOk, baseBoundMatches, rangeOk, rangeStartMatches: rangeStart === align, rangeSize,
              baseUnbind, baseUnboundNull, rangeNullZero, rangeNullZeroUnbound, rangeNullNeg, rangeNullNegUnbound,
              baseBadTarget, rangeBadTarget, baseDeleted, rangeForeign,
              baseBogus, baseWrongKind, baseElementConflict, rangeElementConflict,
              rangeNegOff, rangeNegSize, rangeZeroSize, basePastMax,
            };
          } else {
            // On WebGL 1, WebGL 2 opcodes in raw queue must be ignored cleanly without GL errors.
            Q[0] = 35; Q[1] = 0x8A11; Q[2] = 0; Q[3] = 0;
            Q[4] = 36; Q[5] = 0x8A11; Q[6] = 0; Q[7] = 0; Q[8] = 0; Q[9] = 16;
            Q[10] = 38; Q[11] = li4.__id; Q[12] = 4; Q[13] = 0; Q[14] = 4;
            H[0] = 15; H[1] = 4;
            gl.__flushBatch();
            uivRes = gl.getError();
          }

          // Relink p and verify stale lf4 / li4 / lu4 / lm4 fail in batch replay without mutating uniforms.
          gl.linkProgram(p);
          gl.useProgram(p);
          const freshF4 = gl.getUniformLocation(p, 'f4');
          const freshI4 = gl.getUniformLocation(p, 'i4');
          const freshU4 = isWebGL2 ? gl.getUniformLocation(p, 'u4') : null;
          gl.uniform4fv(freshF4, new Float32Array([0.25, 0.5, 0.75, 1.0]));
          gl.uniform4iv(freshI4, new Int32Array([-10, 20, -30, 40]));
          if (isWebGL2) gl.uniform4uiv(freshU4, new Uint32Array([10, 20, 30, 40]));
          while (gl.getError() !== gl.NO_ERROR) {}
          const fvStale = replayFV(lf4.__id, 4, 4, 9.0);
          const ivStale = replayIV(li4.__id, 4, 4, [99]);
          const uivStale = isWebGL2 ? replayUIV(lu4.__id, 4, 4, [99]) : 0;
          const matStale = replayMat(lm4.__id, 16, 0, 16, 9.0);
          const f4AfterRelink = Array.from(gl.getUniform(p, freshF4));
          const i4AfterRelink = Array.from(gl.getUniform(p, freshI4));
          const u4AfterRelink = isWebGL2 ? Array.from(gl.getUniform(p, freshU4)) : null;

          // Deferred deletion: deleteProgram(pDel) while pDel is current keeps its locations valid
          // in batch replay until a batched useProgram switches away, after which they are rejected.
          const pDel = makeProg(gl);
          gl.useProgram(pDel);
          const delF4 = gl.getUniformLocation(pDel, 'f4');
          const delI4 = gl.getUniformLocation(pDel, 'i4');
          const delU4 = isWebGL2 ? gl.getUniformLocation(pDel, 'u4') : null;
          const delM4 = gl.getUniformLocation(pDel, 'm4');
          gl.deleteProgram(pDel);
          while (gl.getError() !== gl.NO_ERROR) {}
          const delCurrentFV = replayFV(delF4.__id, 4, 4, 0.5);
          const delCurrentIV = replayIV(delI4.__id, 4, 4, [1, 2, 3, 4]);
          const delCurrentUIV = isWebGL2 ? replayUIV(delU4.__id, 4, 4, [1, 2, 3, 4]) : 0;
          const delCurrentMat = replayMat(delM4.__id, 16, 0, 16, 0.5);
          // Switch away via batched COUCH_GL_OP_USE_PROGRAM (op 15) and verify stale locations reject.
          Q[0] = 15; Q[1] = p.__id;
          H[0] = 2; H[1] = 0;
          gl.__flushBatch();
          const delAfterSwitchFV = replayFV(delF4.__id, 4, 4, 9.0);
          const delAfterSwitchIV = replayIV(delI4.__id, 4, 4, [99]);
          const delAfterSwitchUIV = isWebGL2 ? replayUIV(delU4.__id, 4, 4, [99]) : 0;
          const delAfterSwitchMat = replayMat(delM4.__id, 16, 0, 16, 9.0);

          return JSON.stringify({
            batchSwitchWrongProg, batchSwitchWrongProgIV,
            fvWrongProg, ivWrongProg, matWrongProg,
            fvForeign, ivForeign, matForeign, fvBogus, ivBogus, matWrongKind,
            f4Unchanged, i4Unchanged,
            fvZero, fvShort, fvOver, fvValid, fvNullBad, fvFracWidth, fvPastPayload, f4AfterBadBatch,
            ivZero, ivShort, ivOver, ivValid, ivFracWidth, ivPastPayload, i4Updated, ivNullBad,
            matZero, matShort, matOver, matValid, matFracWidth, m4Diag, matNullBad,
            matTranspose, matNullTranspose,
            uivRes, uboReplay,
            fvStale, ivStale, uivStale, matStale,
            f4AfterRelink, i4AfterRelink, u4AfterRelink,
            delCurrentFV, delCurrentIV, delCurrentUIV, delCurrentMat,
            delAfterSwitchFV, delAfterSwitchIV, delAfterSwitchUIV, delAfterSwitchMat,
          });
        })()
        """)?.toString())
        XCTAssertEqual(rawExceptions, [])
        var expected: [String: Any] = [
            "batchSwitchWrongProg": 1282, "batchSwitchWrongProgIV": 1282,
            "fvWrongProg": 1282, "ivWrongProg": 1282, "matWrongProg": 1282,
            "fvForeign": 1282, "ivForeign": 1282, "matForeign": 1282,
            "fvBogus": 1282, "ivBogus": 1282, "matWrongKind": 1282,
            "f4Unchanged": [0.25, 0.5, 0.75, 1.0],
            "i4Unchanged": [-10, 20, -30, 40],
            "fvZero": 1281, "fvShort": 1281, "fvOver": 1281, "fvValid": 0, "fvNullBad": 0,
            "fvFracWidth": 0, "fvPastPayload": 0, "f4AfterBadBatch": [1.0, 1.0, 1.0, 1.0],
            "ivZero": 1281, "ivShort": 1281, "ivOver": 1281, "ivValid": 0,
            "ivFracWidth": 0, "ivPastPayload": 0,
            "i4Updated": [-2147483648, -1, 42, 2147483647], "ivNullBad": 0,
            "matZero": 1281, "matShort": 1281, "matOver": 1281, "matValid": 0, "matFracWidth": 0,
            "m4Diag": [1.0, 1.0, 1.0, 1.0], "matNullBad": 0,
            "matTranspose": isWebGL2 ? 0 : 1281,
            "matNullTranspose": isWebGL2 ? 0 : 1281,
            "fvStale": 1282, "ivStale": 1282, "uivStale": isWebGL2 ? 1282 : 0, "matStale": 1282,
            "f4AfterRelink": [0.25, 0.5, 0.75, 1.0],
            "i4AfterRelink": [-10, 20, -30, 40],
            "delCurrentFV": 0, "delCurrentIV": 0, "delCurrentUIV": 0, "delCurrentMat": 0,
            "delAfterSwitchFV": 1282, "delAfterSwitchIV": 1282, "delAfterSwitchUIV": isWebGL2 ? 1282 : 0, "delAfterSwitchMat": 1282,
        ]
        if isWebGL2 {
            expected["u4AfterRelink"] = [10, 20, 30, 40]
            expected["uivRes"] = [
                "uivWrongProg": 1282, "uivForeign": 1282, "uivBogus": 1282,
                "u4Unchanged": [10, 20, 30, 40],
                "uivZero": 1281, "uivShort": 1281, "uivOver": 1281, "uivValid": 0,
                "uivFracWidth": 0, "uivPastPayload": 0,
                "u4Updated": [0xDEADBEEF, 0xFFFFFFFF, 0x7F800001, 42], "uivNullBad": 0,
            ]
            expected["uboReplay"] = [
                "baseOk": 0, "baseBoundMatches": true, "rangeOk": 0, "rangeStartMatches": true, "rangeSize": 64,
                "baseUnbind": 0, "baseUnboundNull": true,
                "rangeNullZero": 0, "rangeNullZeroUnbound": true, "rangeNullNeg": 0, "rangeNullNegUnbound": true,
                "baseBadTarget": 1280, "rangeBadTarget": 1280,
                "baseDeleted": 1282, "rangeForeign": 1282, "baseBogus": 1282, "baseWrongKind": 1282,
                "baseElementConflict": 1282, "rangeElementConflict": 1282,
                "rangeNegOff": 1281, "rangeNegSize": 1281, "rangeZeroSize": 1281, "basePastMax": 1281,
            ]
        } else {
            expected["uivRes"] = 0
        }
        expect(res, expected)
        withExtendedLifetime((rawSurface, rawHost, otherSurface, otherHost)) {}
    }

    func testBatchReplayUniformValidationOnWebGL1() throws {
        try checkBatchReplayUniformValidation(version: .webgl1)
    }

    func testBatchReplayUniformValidationOnWebGL2() throws {
        try checkBatchReplayUniformValidation(version: .webgl2)
    }

    /// Deferred program deletion: `deleteProgram(p)` while `p` is current keeps `p`'s existing uniform
    /// locations valid on both batched and direct paths until `useProgram(other)` switches away, after
    /// which those locations are rejected even if GL reuses `p`'s program ID.
    private func checkDeletedCurrentProgramUniforms(version: Couch3DSurfaceConfig.Version) throws {
        try makeGL(version)
        js(floatIntMatrixProgram)
        let result = json("""
        const direct = Object.getPrototypeOf(gl);
        const fimVS = 'attribute vec2 pos; void main() { gl_Position = vec4(pos, 0.0, 1.0); }';
        const fimFS = `precision highp float;
          uniform vec4 f4; uniform ivec4 i4; uniform mat4 m4; uniform int which;
          void main() {
            vec4 c = vec4(0.0);
            if (which == 4) c = f4;
            else if (which == 8) c = vec4(i4) / 255.0;
            else c = vec4(m4[0].x, m4[1].y, m4[2].z, m4[3].w);
            gl_FragColor = c;
          }`;
        const other = link(fimVS, fimFS, ['pos']);
        const otherF4 = gl.getUniformLocation(other, 'f4');
        const otherWhich = gl.getUniformLocation(other, 'which');
        gl.useProgram(other);
        gl.uniform4fv(otherF4, new Float32Array([0.2, 0.2, 0.2, 1.0]));

        function runPath(ctx) {
          const e = () => ctx.getError();
          const p = link(fimVS, fimFS, ['pos']);
          const locF4 = ctx.getUniformLocation(p, 'f4');
          const locI4 = ctx.getUniformLocation(p, 'i4');
          const locM4 = ctx.getUniformLocation(p, 'm4');
          const locWhich = ctx.getUniformLocation(p, 'which');
          ctx.useProgram(p);
          ctx.deleteProgram(p);
          drainErrors();

          ctx.uniform4fv(locF4, new Float32Array([0.2, 0.4, 0.6, 0.8]));
          const fvErr = e();
          ctx.uniform1i(locWhich, 4);
          const fvPx = draw();

          ctx.uniform4iv(locI4, new Int32Array([51, 102, 153, 204]));
          const ivErr = e();
          ctx.uniform1i(locWhich, 8);
          const ivPx = draw();

          ctx.uniformMatrix4fv(locM4, false, new Float32Array([
            0.2, 0, 0, 0,  0, 0.4, 0, 0,  0, 0, 0.6, 0,  0, 0, 0, 0.8
          ]));
          const matErr = e();
          ctx.uniform1i(locWhich, 11);
          const matPx = draw();

          // Switch away: deleted program is now truly freed and its locations must be rejected.
          ctx.useProgram(other);
          const afterSwitch = [
            (ctx.uniform4fv(locF4, new Float32Array([1, 1, 1, 1])), e()),
            (ctx.uniform4iv(locI4, new Int32Array([255, 255, 255, 255])), e()),
            (ctx.uniformMatrix4fv(locM4, false, new Float32Array(16).fill(1)), e()),
          ];
          ctx.uniform1i(otherWhich, 4);
          const otherPx = draw();

          // Create & bind a fresh program (which may reuse p's GL name); old locF4 must still reject.
          const reused = link(fimVS, fimFS, ['pos']);
          ctx.useProgram(reused);
          const afterReuse = (ctx.uniform4fv(locF4, new Float32Array([1, 1, 1, 1])), e());
          ctx.useProgram(other);
          ctx.deleteProgram(reused);

          return {
            fvErr, fvPx, ivErr, ivPx, matErr, matPx,
            afterSwitch, otherPx, afterReuse, endErr: e(),
          };
        }
        const batched = runPath(gl);
        const raw = runPath(direct);
        return { batched, raw, identical: JSON.stringify(batched) === JSON.stringify(raw) };
        """)
        guard let root = try? JSONSerialization.jsonObject(with: Data(result.utf8)) as? [String: Any],
              let batched = root["batched"] as? [String: Any] else {
            return XCTFail("not a JSON object: \(result)")
        }
        XCTAssertEqual(root["identical"] as? Bool, true, "batched and direct paths must match: \(result)")
        XCTAssertEqual(batched["fvErr"] as? Int, 0)
        XCTAssertEqual(batched["fvPx"] as? [Int], [51, 102, 153, 204])
        XCTAssertEqual(batched["ivErr"] as? Int, 0)
        XCTAssertEqual(batched["ivPx"] as? [Int], [51, 102, 153, 204])
        XCTAssertEqual(batched["matErr"] as? Int, 0)
        XCTAssertEqual(batched["matPx"] as? [Int], [51, 102, 153, 204])
        XCTAssertEqual(batched["afterSwitch"] as? [Int], [1282, 1282, 1282])
        XCTAssertEqual(batched["otherPx"] as? [Int], [51, 51, 51, 255])
        XCTAssertEqual(batched["afterReuse"] as? Int, 1282)
        XCTAssertEqual(batched["endErr"] as? Int, 0)
    }

    func testDeletedCurrentProgramUniformsOnWebGL1() throws {
        try checkDeletedCurrentProgramUniforms(version: .webgl1)
    }

    func testDeletedCurrentProgramUniformsOnWebGL2() throws {
        try checkDeletedCurrentProgramUniforms(version: .webgl2)
    }

    /// Verifies WebGL 2 `uniform{1,2,3,4}uiv` batched vs direct parity, including bit-exact high bits
    /// (sNaN bit pattern `0x7F800001`), wrong-program, same-batch program switch, post-relink stale,
    /// deleted-current program + name reuse, synthetic/getter location rejection, and invalid lengths/ranges.
    func testUnsignedUniformBatchedMatchesDirect() throws {
        try makeGL(.webgl2)
        js(uintProgram)
        let result = json("""
        const direct = Object.getPrototypeOf(gl);
        const vs = '#version 300 es\\nin vec2 pos; void main() { gl_Position = vec4(pos, 0.0, 1.0); }';
        const fs = `#version 300 es
          precision highp float; precision highp int;
          uniform uint u1; uniform uvec2 u2; uniform uvec3 u3; uniform uvec4 u4;
          uniform int which;
          out vec4 o;
          void main() {
            uvec4 v;
            if (which == 1) v = uvec4(u1 & 255u, (u1 >> 8) & 255u, (u1 >> 16) & 255u, u1 >> 24);
            else if (which == 2) v = uvec4(u2, 0u, 255u);
            else if (which == 3) v = uvec4(u3, 255u);
            else v = u4;
            o = vec4(v) / 255.0;
          }`;
        const other = link(vs, fs, ['pos']);
        const otherU4 = gl.getUniformLocation(other, 'u4');

        function runPath(ctx) {
          const e = () => ctx.getError();
          const p = link(vs, fs, ['pos']);
          ctx.useProgram(p);
          const U = (n) => ctx.getUniformLocation(p, n);
          const show = (n) => { ctx.uniform1i(U('which'), n); return draw(); };
          const l1 = U('u1'), l2 = U('u2'), l3 = U('u3'), l4 = U('u4');
          drainErrors();

          // Valid Uint32Array writes (including sNaN bit pattern 0x7F800001 to prove bit-exact payload transfer).
          ctx.uniform1uiv(l1, new Uint32Array([0x7F800001]));
          ctx.uniform2uiv(l2, new Uint32Array([11, 22]));
          ctx.uniform3uiv(l3, new Uint32Array([33, 44, 55]));
          ctx.uniform4uiv(l4, new Uint32Array([66, 77, 88, 99]));
          const baseErr = e();
          const basePx = [show(1), show(2), show(3), show(4)];

          // Empty / unaligned / bad range -> INVALID_VALUE, uniforms unchanged.
          const bad = [
            (ctx.uniform1uiv(l1, new Uint32Array(0)), e()),
            (ctx.uniform2uiv(l2, new Uint32Array(3)), e()),
            (ctx.uniform3uiv(l3, new Uint32Array(5)), e()),
            (ctx.uniform4uiv(l4, new Uint32Array(3)), e()),
            (ctx.uniform4uiv(l4, new Uint32Array(4), 4, 0), e()),
            (ctx.uniform4uiv(l4, new Uint32Array(4), -1), e()),
            (ctx.uniform4uiv(l4, new Uint32Array(4), 0, -1), e()),
          ];

          // Wrong program & same-batch useProgram switch -> INVALID_OPERATION.
          const wrongProg = (ctx.uniform4uiv(otherU4, new Uint32Array([1, 2, 3, 4])), e());
          ctx.useProgram(other);
          ctx.uniform4uiv(l4, new Uint32Array([1, 2, 3, 4]));
          ctx.useProgram(p);
          const batchSwitchWrong = e();
          const unchangedPx = show(4);

          // Synthetic / getter location -> TypeError, getter must not run.
          let getterRan = false;
          const uArr = new Uint32Array([1, 2, 3, 4]);
          const evilLoc = { get __id() { getterRan = true; return l4.__id; } };
          const types = [
            thrown(() => ctx.uniform4uiv({ __id: l4.__id }, uArr)),
            thrown(() => ctx.uniform4uiv(evilLoc, uArr)),
            thrown(() => ctx.uniform4uiv(l4)),
          ];

          // Relink stale location -> INVALID_OPERATION.
          ctx.linkProgram(p);
          ctx.useProgram(p);
          const fresh4 = ctx.getUniformLocation(p, 'u4');
          ctx.uniform4uiv(fresh4, new Uint32Array([66, 77, 88, 99]));
          const staleErr = (ctx.uniform4uiv(l4, new Uint32Array([1, 2, 3, 4])), e());
          const afterRelinkPx = show(4);

          // Deleted current program stays valid while current, then rejects after switching away.
          const pDel = link(vs, fs, ['pos']);
          const delU4 = ctx.getUniformLocation(pDel, 'u4');
          const delWhich = ctx.getUniformLocation(pDel, 'which');
          ctx.useProgram(pDel);
          ctx.deleteProgram(pDel);
          drainErrors();
          ctx.uniform4uiv(delU4, new Uint32Array([12, 34, 56, 78]));
          const delCurrentErr = e();
          ctx.uniform1i(delWhich, 4);
          const delCurrentPx = draw();
          ctx.useProgram(p);
          const delAfterSwitchErr = (ctx.uniform4uiv(delU4, new Uint32Array([1, 2, 3, 4])), e());

          return {
            baseErr, basePx, bad, wrongProg, batchSwitchWrong, unchangedPx,
            types, getterRan, staleErr, afterRelinkPx,
            delCurrentErr, delCurrentPx, delAfterSwitchErr, endErr: e(),
          };
        }
        const batched = runPath(gl);
        const raw = runPath(direct);
        return { batched, raw, identical: JSON.stringify(batched) === JSON.stringify(raw) };
        """)
        guard let root = try? JSONSerialization.jsonObject(with: Data(result.utf8)) as? [String: Any],
              let batched = root["batched"] as? [String: Any] else {
            return XCTFail("not a JSON object: \(result)")
        }
        XCTAssertEqual(root["identical"] as? Bool, true, "batched and direct uniform*uiv must match: \(result)")
        XCTAssertEqual(batched["baseErr"] as? Int, 0)
        XCTAssertEqual(batched["basePx"] as? [[Int]], [[0x01, 0x00, 0x80, 0x7F], [11, 22, 0, 255], [33, 44, 55, 255], [66, 77, 88, 99]])
        XCTAssertEqual(batched["bad"] as? [Int], Array(repeating: 1281, count: 7))
        XCTAssertEqual(batched["wrongProg"] as? Int, 1282)
        XCTAssertEqual(batched["batchSwitchWrong"] as? Int, 1282)
        XCTAssertEqual(batched["unchangedPx"] as? [Int], [66, 77, 88, 99])
        XCTAssertEqual(batched["types"] as? [String], ["TypeError", "TypeError", "TypeError"])
        XCTAssertEqual(batched["getterRan"] as? Bool, false)
        XCTAssertEqual(batched["staleErr"] as? Int, 1282)
        XCTAssertEqual(batched["afterRelinkPx"] as? [Int], [66, 77, 88, 99])
        XCTAssertEqual(batched["delCurrentErr"] as? Int, 0)
        XCTAssertEqual(batched["delCurrentPx"] as? [Int], [12, 34, 56, 78])
        XCTAssertEqual(batched["delAfterSwitchErr"] as? Int, 1282)
        XCTAssertEqual(batched["endErr"] as? Int, 0)
    }

    /// Verifies WebGL 2 `bindBufferBase` and `bindBufferRange` batched vs direct parity: UBO draws
    /// interleaved in a single batch without intermediate flushes, `getIndexedParameter` object identity,
    /// `null` unbind, target-kind conflict (including same-batch), foreign/deleted/synthetic/getter buffers,
    /// invalid target/index/offset/size, and `TRANSFORM_FEEDBACK_BUFFER` indexed binding tracking.
    func testBatchedUBOBindBufferBaseAndRangeParity() throws {
        try makeGL(.webgl2)
        let other = Couch3DSurface(config: Couch3DSurfaceConfig(version: .webgl2, antialias: false, globalName: "otherGL"))
        let otherHost = UIView(frame: CGRect(x: 0, y: 0, width: 16, height: 16))
        other.mount(in: otherHost)
        other.install(into: ctx)
        try XCTSkipIf(other.activeVersion != .webgl2, "could not create second WebGL 2 context")
        let result = json("""
        const direct = Object.getPrototypeOf(gl);
        const prog = link(
          '#version 300 es\\nin vec2 pos; void main() { gl_Position = vec4(pos, 0.0, 1.0); }',
          `#version 300 es
          precision highp float;
          layout(std140) uniform Tint { vec4 color; };
          out vec4 o;
          void main() { o = color; }`,
          ['pos']
        );
        gl.useProgram(prog); fullScreen();
        const blockIdx = gl.getUniformBlockIndex(prog, 'Tint');
        gl.uniformBlockBinding(prog, blockIdx, 2);
        const align = gl.getParameter(gl.UNIFORM_BUFFER_OFFSET_ALIGNMENT);
        const maxBindings = gl.getParameter(gl.MAX_UNIFORM_BUFFER_BINDINGS);
        const foreignBuf = otherGL.createBuffer();

        function runPath(ctx) {
          const e = () => ctx.getError();
          drainErrors();
          const uboA = ctx.createBuffer();
          ctx.bindBuffer(ctx.UNIFORM_BUFFER, uboA);
          ctx.bufferData(ctx.UNIFORM_BUFFER, new Float32Array([0.2, 0.4, 0.6, 0.8]), ctx.STATIC_DRAW);

          const uboB = ctx.createBuffer();
          const rangeData = new Float32Array((align * 2) / 4);
          rangeData.set([0.8, 0.2, 0.4, 1.0], 0);
          rangeData.set([0.4, 0.8, 0.2, 0.6], align / 4);
          ctx.bindBuffer(ctx.UNIFORM_BUFFER, uboB);
          ctx.bufferData(ctx.UNIFORM_BUFFER, rangeData, ctx.STATIC_DRAW);

          // Draw-order interleaving across scissor halves in one batch (no flush between UBO binds and draws).
          ctx.clearColor(0, 0, 0, 0); ctx.clear(ctx.COLOR_BUFFER_BIT);
          ctx.enable(ctx.SCISSOR_TEST);
          ctx.scissor(0, 0, 32, 64);
          ctx.bindBufferBase(ctx.UNIFORM_BUFFER, 2, uboA);
          ctx.drawArrays(ctx.TRIANGLES, 0, 3);
          ctx.scissor(32, 0, 32, 64);
          ctx.bindBufferRange(ctx.UNIFORM_BUFFER, 2, uboB, align, 16);
          ctx.drawArrays(ctx.TRIANGLES, 0, 3);
          ctx.disable(ctx.SCISSOR_TEST);
          const leftPx = new Uint8Array(4), rightPx = new Uint8Array(4);
          ctx.readPixels(16, 32, 1, 1, ctx.RGBA, ctx.UNSIGNED_BYTE, leftPx);
          ctx.readPixels(48, 32, 1, 1, ctx.RGBA, ctx.UNSIGNED_BYTE, rightPx);
          const drawErr = e();

          // Indexed binding tracking & object identity + null unbind.
          const boundB = ctx.getIndexedParameter(ctx.UNIFORM_BUFFER_BINDING, 2) === uboB;
          const boundStart = ctx.getIndexedParameter(ctx.UNIFORM_BUFFER_START, 2) === align;
          const boundSize = ctx.getIndexedParameter(ctx.UNIFORM_BUFFER_SIZE, 2);
          ctx.bindBufferBase(ctx.UNIFORM_BUFFER, 2, null);
          const unboundNull = ctx.getIndexedParameter(ctx.UNIFORM_BUFFER_BINDING, 2) === null;
          const unbindErr = e();

          // WebGL 2 §3.7.16: bindBufferRange with null unbinds and must accept 0 or negative offset/size.
          ctx.bindBufferBase(ctx.UNIFORM_BUFFER, 2, uboB);
          ctx.bindBufferRange(ctx.UNIFORM_BUFFER, 2, null, 0, 0);
          const rangeNullZeroErr = e();
          const rangeNullZeroUnbound = ctx.getIndexedParameter(ctx.UNIFORM_BUFFER_BINDING, 2) === null;
          ctx.bindBufferBase(ctx.UNIFORM_BUFFER, 2, uboB);
          ctx.bindBufferRange(ctx.UNIFORM_BUFFER, 2, null, -16, -16);
          const rangeNullNegErr = e();
          const rangeNullNegUnbound = ctx.getIndexedParameter(ctx.UNIFORM_BUFFER_BINDING, 2) === null;

          // Transform feedback indexed & generic binding tracking.
          const tfBuf = ctx.createBuffer();
          ctx.bindBufferBase(ctx.TRANSFORM_FEEDBACK_BUFFER, 0, tfBuf);
          const tfIndexedOk = ctx.getIndexedParameter(ctx.TRANSFORM_FEEDBACK_BUFFER_BINDING, 0) === tfBuf;
          const tfGenericOk = ctx.getParameter(ctx.TRANSFORM_FEEDBACK_BUFFER_BINDING) === tfBuf;
          ctx.bindBufferBase(ctx.TRANSFORM_FEEDBACK_BUFFER, 0, null);
          const tfUnboundNull = ctx.getIndexedParameter(ctx.TRANSFORM_FEEDBACK_BUFFER_BINDING, 0) === null;
          const tfErr = e();

          // Validation errors: invalid target, out-of-range index, negative/overflow offset/size, deleted/foreign/element-array buffer.
          const delBuf = ctx.createBuffer();
          ctx.deleteBuffer(delBuf);
          const idxBuf = ctx.createBuffer();
          // Same-batch bindBuffer(ELEMENT_ARRAY_BUFFER) + bindBufferBase(UNIFORM_BUFFER) must reject!
          ctx.bindBuffer(ctx.ELEMENT_ARRAY_BUFFER, idxBuf);
          ctx.bindBufferBase(ctx.UNIFORM_BUFFER, 2, idxBuf);
          const sameBatchConflict = e();
          ctx.bindBufferRange(ctx.UNIFORM_BUFFER, 2, idxBuf, 0, 16);
          const rangeConflict = e();

          // 64-bit positive aligned offset (> INT32_MAX) falls back to native and preserves exact 64-bit start.
          ctx.bindBufferRange(ctx.UNIFORM_BUFFER, 2, uboB, 0x80000000, 16);
          const largeOffsetErr = e();
          const largeOffsetStart = ctx.getIndexedParameter(ctx.UNIFORM_BUFFER_START, 2);
          ctx.bindBufferBase(ctx.UNIFORM_BUFFER, 2, null);

          const errs = [
            (ctx.bindBufferBase(0x1234, 0, uboA), e()),
            (ctx.bindBufferRange(0x1234, 0, uboA, 0, 16), e()),
            (ctx.bindBufferBase(ctx.UNIFORM_BUFFER, maxBindings, uboA), e()),
            (ctx.bindBufferBase(ctx.UNIFORM_BUFFER, -1, uboA), e()),
            (ctx.bindBufferRange(ctx.UNIFORM_BUFFER, 2, uboB, -align, 16), e()),
            (ctx.bindBufferRange(ctx.UNIFORM_BUFFER, 2, uboB, 0, -16), e()),
            (ctx.bindBufferRange(ctx.UNIFORM_BUFFER, 2, uboB, 0, 0), e()),
            (ctx.bindBufferRange(ctx.UNIFORM_BUFFER, 2, uboB, 0x80000001, 16), e()),
            (ctx.bindBufferBase(ctx.UNIFORM_BUFFER, 2, delBuf), e()),
            (ctx.bindBufferRange(ctx.UNIFORM_BUFFER, 2, delBuf, 0, 16), e()),
            (ctx.bindBufferBase(ctx.UNIFORM_BUFFER, 2, foreignBuf), e()),
            (ctx.bindBufferRange(ctx.UNIFORM_BUFFER, 2, foreignBuf, 0, 16), e()),
          ];

          // Synthetic / getter / non-WebGLBuffer / missing args -> TypeError, getter must not run.
          let bufGetterRan = false;
          const evilBuf = { get __id() { bufGetterRan = true; return uboA.__id; } };
          const types = [
            thrown(() => ctx.bindBufferBase(ctx.UNIFORM_BUFFER, 2, { __id: uboA.__id })),
            thrown(() => ctx.bindBufferBase(ctx.UNIFORM_BUFFER, 2, evilBuf)),
            thrown(() => ctx.bindBufferBase(ctx.UNIFORM_BUFFER, 2, {})),
            thrown(() => ctx.bindBufferBase(ctx.UNIFORM_BUFFER, 2)),
            thrown(() => ctx.bindBufferRange(ctx.UNIFORM_BUFFER, 2, { __id: uboA.__id }, 0, 16)),
            thrown(() => ctx.bindBufferRange(ctx.UNIFORM_BUFFER, 2, evilBuf, 0, 16)),
            thrown(() => ctx.bindBufferRange(ctx.UNIFORM_BUFFER, 2, 123, 0, 16)),
            thrown(() => ctx.bindBufferRange(ctx.UNIFORM_BUFFER, 2, uboA, 0)),
          ];

          ctx.deleteBuffer(uboA); ctx.deleteBuffer(uboB); ctx.deleteBuffer(tfBuf); ctx.deleteBuffer(idxBuf);
          return {
            leftPx: Array.from(leftPx), rightPx: Array.from(rightPx), drawErr,
            boundB, boundStart, boundSize, unboundNull, unbindErr,
            rangeNullZeroErr, rangeNullZeroUnbound, rangeNullNegErr, rangeNullNegUnbound,
            tfIndexedOk, tfGenericOk, tfUnboundNull, tfErr,
            sameBatchConflict, rangeConflict, largeOffsetErr, largeOffsetStart, errs, types, bufGetterRan, endErr: e(),
          };
        }
        const batched = runPath(gl);
        const raw = runPath(direct);
        return { batched, raw, identical: JSON.stringify(batched) === JSON.stringify(raw) };
        """)
        guard let root = try? JSONSerialization.jsonObject(with: Data(result.utf8)) as? [String: Any],
              let batched = root["batched"] as? [String: Any] else {
            return XCTFail("not a JSON object: \(result)")
        }
        XCTAssertEqual(root["identical"] as? Bool, true, "batched and direct bindBufferBase/Range must match: \(result)")
        XCTAssertEqual(batched["leftPx"] as? [Int], [51, 102, 153, 204])
        XCTAssertEqual(batched["rightPx"] as? [Int], [102, 204, 51, 153])
        XCTAssertEqual(batched["drawErr"] as? Int, 0)
        XCTAssertEqual(batched["boundB"] as? Bool, true)
        XCTAssertEqual(batched["boundStart"] as? Bool, true)
        XCTAssertEqual(batched["boundSize"] as? Int, 16)
        XCTAssertEqual(batched["unboundNull"] as? Bool, true)
        XCTAssertEqual(batched["unbindErr"] as? Int, 0)
        XCTAssertEqual(batched["rangeNullZeroErr"] as? Int, 0)
        XCTAssertEqual(batched["rangeNullZeroUnbound"] as? Bool, true)
        XCTAssertEqual(batched["rangeNullNegErr"] as? Int, 0)
        XCTAssertEqual(batched["rangeNullNegUnbound"] as? Bool, true)
        XCTAssertEqual(batched["tfIndexedOk"] as? Bool, true)
        XCTAssertEqual(batched["tfGenericOk"] as? Bool, true)
        XCTAssertEqual(batched["tfUnboundNull"] as? Bool, true)
        XCTAssertEqual(batched["tfErr"] as? Int, 0)
        XCTAssertEqual(batched["sameBatchConflict"] as? Int, 1282)
        XCTAssertEqual(batched["rangeConflict"] as? Int, 1282)
        XCTAssertEqual(batched["largeOffsetErr"] as? Int, 0)
        XCTAssertEqual((batched["largeOffsetStart"] as? NSNumber)?.int64Value, 0x80000000)
        XCTAssertEqual(batched["errs"] as? [Int], [1280, 1280, 1281, 1281, 1281, 1281, 1281, 1281, 1282, 1282, 1282, 1282])
        XCTAssertEqual(batched["types"] as? [String], Array(repeating: "TypeError", count: 8))
        XCTAssertEqual(batched["bufGetterRan"] as? Bool, false)
        XCTAssertEqual(batched["endErr"] as? Int, 0)
        withExtendedLifetime((other, otherHost)) {}
    }

    /// Regression test: defining a non-writable `Object.prototype.__id` must not poison WeakMap handle
    /// registration for `createBuffer` / `getUniformLocation`; batched `bindBufferBase`, `bindBufferRange`,
    /// `uniform4iv`, `uniform4uiv`, and `uniform4fv` still resolve to the real native handles.
    func testPrototypePollutedIdDoesNotBreakBatchedBufferOrUniformHandles() throws {
        try makeGL(.webgl2)
        let result = json("""
        const prog = link(
          '#version 300 es\\nin vec2 pos; void main() { gl_Position = vec4(pos, 0.0, 1.0); }',
          `#version 300 es
          precision highp float; precision highp int;
          layout(std140) uniform Tint { vec4 uboColor; };
          uniform ivec4 i4;
          uniform uvec4 u4;
          uniform vec4 f4;
          uniform int mode;
          out vec4 o;
          void main() {
            if (mode == 0) o = uboColor;
            else if (mode == 1) o = vec4(i4) / 255.0;
            else if (mode == 2) o = vec4(u4) / 255.0;
            else o = f4;
          }`,
          ['pos']
        );
        gl.useProgram(prog); fullScreen();
        const blockIdx = gl.getUniformBlockIndex(prog, 'Tint');
        gl.uniformBlockBinding(prog, blockIdx, 1);
        const modeLoc = gl.getUniformLocation(prog, 'mode');
        const align = gl.getParameter(gl.UNIFORM_BUFFER_OFFSET_ALIGNMENT);
        drainErrors();

        Object.defineProperty(Object.prototype, '__id', { value: 999, writable: false, configurable: true });
        try {
          const ubo = gl.createBuffer();
          const rangeData = new Float32Array((align * 2) / 4);
          rangeData.set([0.2, 0.4, 0.6, 0.8], 0);
          rangeData.set([0.8, 0.6, 0.4, 0.2], align / 4);
          gl.bindBufferBase(gl.UNIFORM_BUFFER, 1, ubo);
          gl.bufferData(gl.UNIFORM_BUFFER, rangeData, gl.STATIC_DRAW);

          const locI4 = gl.getUniformLocation(prog, 'i4');
          const locU4 = gl.getUniformLocation(prog, 'u4');
          const locF4 = gl.getUniformLocation(prog, 'f4');

          // Confirm Object.prototype.__id shadowed JSObjectSetProperty on both handles.
          const bufPolluted = ubo.__id === 999;
          const locPolluted = locI4.__id === 999 && locU4.__id === 999 && locF4.__id === 999;

          const baseBound = gl.getIndexedParameter(gl.UNIFORM_BUFFER_BINDING, 1) === ubo;
          gl.uniform1i(modeLoc, 0);
          const basePx = draw();

          gl.bindBufferRange(gl.UNIFORM_BUFFER, 1, ubo, align, 16);
          const rangeStart = gl.getIndexedParameter(gl.UNIFORM_BUFFER_START, 1) === align;
          const rangePx = draw();

          gl.uniform4iv(locI4, new Int32Array([12, 34, 56, 78]));
          gl.uniform1i(modeLoc, 1);
          const ivPx = draw();
          const ivVal = Array.from(gl.getUniform(prog, locI4));

          gl.uniform4uiv(locU4, new Uint32Array([90, 110, 130, 150]));
          gl.uniform1i(modeLoc, 2);
          const uivPx = draw();
          const uivVal = Array.from(gl.getUniform(prog, locU4));

          gl.uniform4fv(locF4, new Float32Array([0.2, 0.4, 0.6, 0.8]));
          gl.uniform1i(modeLoc, 3);
          const fvPx = draw();

          gl.bindBufferBase(gl.UNIFORM_BUFFER, 1, null);
          gl.deleteBuffer(ubo);
          return {
            bufPolluted, locPolluted, baseBound, basePx, rangeStart, rangePx,
            ivPx, ivVal, uivPx, uivVal, fvPx, err: gl.getError(),
          };
        } finally {
          delete Object.prototype.__id;
        }
        """)
        expect(result, [
            "bufPolluted": true, "locPolluted": true,
            "baseBound": true, "basePx": [51, 102, 153, 204],
            "rangeStart": true, "rangePx": [204, 153, 102, 51],
            "ivPx": [12, 34, 56, 78], "ivVal": [12, 34, 56, 78],
            "uivPx": [90, 110, 130, 150], "uivVal": [90, 110, 130, 150],
            "fvPx": [51, 102, 153, 204], "err": 0,
        ])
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
