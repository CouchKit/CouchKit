import XCTest
import JavaScriptCore
#if canImport(UIKit) && canImport(CanvasNative)
import UIKit
@testable import CouchKit3D

/// Draw validation: an enabled vertex attribute with no buffer, or an indexed draw with no element buffer, is
/// INVALID_OPERATION and never reaches GL (which would read a client array at the attribute's offset). The
/// state is tracked through vertexAttrib*Pointer, enable/disable, bindBuffer, deleteBuffer and VAOs, on both the
/// batched path (the wrapper a game sees) and direct native calls.
@MainActor
final class CouchGLDrawValidationTests: XCTestCase {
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

    // `native` is the context itself; `gl` is the batch wrapper over it.
    private let helpers = """
    const native = Object.getPrototypeOf(gl);
    function errs() { const out = []; for (let e; (e = gl.getError()) !== gl.NO_ERROR && out.length < 8;) out.push(e); return out; }
    function thrown(f) { try { f(); return 'none'; } catch (e) { return e.constructor.name; } }
    function link(vs, fs) {
      const p = gl.createProgram();
      for (const [t, src] of [[gl.VERTEX_SHADER, vs], [gl.FRAGMENT_SHADER, fs]]) {
        const s = gl.createShader(t); gl.shaderSource(s, src); gl.compileShader(s); gl.attachShader(p, s);
      }
      gl.bindAttribLocation(p, 0, 'p');
      gl.bindAttribLocation(p, 1, 'q');
      gl.linkProgram(p);
      if (!gl.getProgramParameter(p, gl.LINK_STATUS)) throw new Error(gl.getProgramInfoLog(p));
      return p;
    }
    // Red where a full-screen triangle drew. Attribute q (location 1) exists so a second attribute can be enabled.
    const program = link('attribute vec2 p; attribute float q; varying float v; void main(){ v = q; gl_Position = vec4(p, 0.0, 1.0); }',
                         'precision mediump float; varying float v; void main(){ gl_FragColor = vec4(1.0, v * 0.0, 0.0, 1.0); }');
    gl.useProgram(program);
    gl.viewport(0, 0, 64, 64);
    function fullScreenBuffer() {
      const b = gl.createBuffer();
      gl.bindBuffer(gl.ARRAY_BUFFER, b);
      gl.bufferData(gl.ARRAY_BUFFER, new Float32Array([-1, -1, 3, -1, -1, 3]), gl.STATIC_DRAW);
      return b;
    }
    function indexBuffer() {
      const b = gl.createBuffer();
      gl.bindBuffer(gl.ELEMENT_ARRAY_BUFFER, b);
      gl.bufferData(gl.ELEMENT_ARRAY_BUFFER, new Uint16Array([0, 1, 2]), gl.STATIC_DRAW);
      return b;
    }
    // Clears to black, runs draw(), and reports [errors, centre pixel is red].
    function drawn(draw) {
      gl.clearColor(0, 0, 0, 1); gl.clear(gl.COLOR_BUFFER_BIT);
      draw();
      const px = new Uint8Array(4);
      gl.readPixels(32, 32, 1, 1, gl.RGBA, gl.UNSIGNED_BYTE, px);
      return [errs(), px[0] === 255];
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
    }

    private func canonical(_ value: Any?) -> String {
        guard let value else { return "missing" }
        let data = try? JSONSerialization.data(withJSONObject: [value], options: [.sortedKeys, .fragmentsAllowed])
        return data.flatMap { String(data: $0, encoding: .utf8) } ?? "\(value)"
    }

    private let invalidEnum = 0x0500, invalidValue = 0x0501, invalidOperation = 0x0502
    private let ok: [Any] = [[Int](), true], rejected: [Any] = [[0x0502], false]

    // MARK: - Both versions

    private func checkAttribBuffers() {
        expect("""
        const r = {};
        gl.enableVertexAttribArray(0);
        r.noPointer = drawn(() => gl.drawArrays(gl.TRIANGLES, 0, 3));
        r.noPointerDirect = drawn(() => native.drawArrays.call(gl, gl.TRIANGLES, 0, 3));
        const buf = fullScreenBuffer();
        gl.vertexAttribPointer(0, 2, gl.FLOAT, false, 0, 0);
        r.backed = drawn(() => gl.drawArrays(gl.TRIANGLES, 0, 3));
        r.backedDirect = drawn(() => native.drawArrays.call(gl, gl.TRIANGLES, 0, 3));
        // A second enabled attribute with no buffer fails the draw even though the first is fine.
        gl.enableVertexAttribArray(1);
        r.secondUnbacked = drawn(() => gl.drawArrays(gl.TRIANGLES, 0, 3));
        gl.disableVertexAttribArray(1);
        r.secondDisabled = drawn(() => gl.drawArrays(gl.TRIANGLES, 0, 3));
        // vertexAttribPointer with ARRAY_BUFFER null and offset 0 is legal and leaves the attribute without a buffer.
        gl.bindBuffer(gl.ARRAY_BUFFER, null);
        gl.vertexAttribPointer(0, 2, gl.FLOAT, false, 0, 0);
        r.nullPointerErr = errs();
        r.nullPointer = drawn(() => gl.drawArrays(gl.TRIANGLES, 0, 3));
        gl.bindBuffer(gl.ARRAY_BUFFER, buf);
        gl.vertexAttribPointer(0, 2, gl.FLOAT, false, 0, 0);
        r.rebacked = drawn(() => gl.drawArrays(gl.TRIANGLES, 0, 3));
        // Deleting the buffer detaches it from the bound VAO's attributes (and from ARRAY_BUFFER).
        gl.deleteBuffer(buf);
        r.deleted = drawn(() => gl.drawArrays(gl.TRIANGLES, 0, 3));
        gl.disableVertexAttribArray(0);
        r.allDisabled = drawn(() => gl.drawArrays(gl.TRIANGLES, 0, 3))[0];
        return r;
        """, ["noPointer": rejected, "noPointerDirect": rejected, "backed": ok, "backedDirect": ok,
              "secondUnbacked": rejected, "secondDisabled": ok, "nullPointerErr": [Int](), "nullPointer": rejected,
              "rebacked": ok, "deleted": rejected, "allDisabled": [Int]()])
    }

    private func checkElementBuffer() {
        expect("""
        const r = {};
        fullScreenBuffer();
        gl.enableVertexAttribArray(0);
        gl.vertexAttribPointer(0, 2, gl.FLOAT, false, 0, 0);
        gl.bindBuffer(gl.ELEMENT_ARRAY_BUFFER, null);
        r.noIndices = drawn(() => gl.drawElements(gl.TRIANGLES, 3, gl.UNSIGNED_SHORT, 0));
        r.noIndicesDirect = drawn(() => native.drawElements.call(gl, gl.TRIANGLES, 3, gl.UNSIGNED_SHORT, 0));
        const ib = indexBuffer();
        r.indexed = drawn(() => gl.drawElements(gl.TRIANGLES, 3, gl.UNSIGNED_SHORT, 0));
        gl.deleteBuffer(ib);
        r.indicesDeleted = drawn(() => gl.drawElements(gl.TRIANGLES, 3, gl.UNSIGNED_SHORT, 0));
        gl.disableVertexAttribArray(0);
        return r;
        """, ["noIndices": rejected, "noIndicesDirect": rejected, "indexed": ok, "indicesDeleted": rejected])
    }

    private func checkPointerValidation(_ version: Couch3DSurfaceConfig.Version) {
        expect("""
        const r = {};
        const buf = fullScreenBuffer();
        gl.enableVertexAttribArray(0);
        gl.vertexAttribPointer(0, 2, gl.FLOAT, false, 0, 0);
        const max = gl.getParameter(gl.MAX_VERTEX_ATTRIBS);
        const p = (...a) => { gl.vertexAttribPointer(...a); return errs(); };
        r.size5 = p(0, 5, gl.FLOAT, false, 0, 0);
        r.size0 = p(0, 0, gl.FLOAT, false, 0, 0);
        r.badType = p(0, 2, 0x1234, false, 0, 0);
        r.stride256 = p(0, 2, gl.FLOAT, false, 256, 0);
        r.negativeOffset = p(0, 2, gl.FLOAT, false, 0, -4);
        r.misalignedOffset = p(0, 2, gl.FLOAT, false, 0, 2);
        r.misalignedStride = p(0, 2, gl.FLOAT, false, 6, 0);
        r.indexPastMax = p(max, 2, gl.FLOAT, false, 0, 0);
        r.enablePastMax = (() => { gl.enableVertexAttribArray(max); return errs(); })();
        r.arity = thrown(() => gl.vertexAttribPointer(0, 2, gl.FLOAT, false, 0));
        r.enableArity = thrown(() => gl.enableVertexAttribArray());
        gl.bindBuffer(gl.ARRAY_BUFFER, null);
        r.offsetWithoutBuffer = p(0, 2, gl.FLOAT, false, 0, 8);
        // None of the rejected calls replaced the attribute's buffer.
        r.stillBacked = drawn(() => gl.drawArrays(gl.TRIANGLES, 0, 3));
        gl.disableVertexAttribArray(0);
        gl.deleteBuffer(buf);
        r.halfFloat = (() => { gl.bindBuffer(gl.ARRAY_BUFFER, fullScreenBuffer()); return p(0, 2, 0x140B, false, 0, 0); })();
        r.negativeStride = p(0, 2, gl.FLOAT, false, -4, 0);
        r.int = p(0, 1, gl.INT, false, 0, 0);
        r.packedSize2 = p(0, 2, 0x8D9F, false, 0, 0);
        r.packedSize4 = p(0, 4, 0x8368, false, 0, 0);
        r.disablePastMax = (() => { gl.disableVertexAttribArray(max); return errs(); })();
        r.disableArity = thrown(() => gl.disableVertexAttribArray());
        // Rejected calls never give an attribute without a buffer one, even with ARRAY_BUFFER bound.
        gl.bindBuffer(gl.ARRAY_BUFFER, null);
        gl.vertexAttribPointer(0, 2, gl.FLOAT, false, 0, 0);
        gl.bindBuffer(gl.ARRAY_BUFFER, fullScreenBuffer());
        gl.enableVertexAttribArray(0);
        p(0, 5, gl.FLOAT, false, 0, 0); p(0, 2, 0x1234, false, 0, 0); p(0, 2, gl.FLOAT, false, 256, 0);
        p(0, 2, gl.FLOAT, false, 0, -4); p(0, 2, gl.FLOAT, false, 0, 2); p(0, 2, 0x8D9F, false, 0, 0);
        if (gl.vertexAttribIPointer) { gl.vertexAttribIPointer(0, 2, gl.FLOAT, 0, 0); gl.vertexAttribIPointer(0, 5, gl.INT, 0, 0); errs(); }
        r.rejectedStayUnbacked = drawn(() => gl.drawArrays(gl.TRIANGLES, 0, 3));
        gl.disableVertexAttribArray(0);
        // Arguments convert in order on the direct path, as on the batched one.
        const order = (f) => { const log = []; const v = (i, x) => ({ valueOf() { log.push(i); return x; } });
                               f(v); errs(); return log; };
        r.drawElementsOrder = order(v => native.drawElements.call(gl, v(0, gl.TRIANGLES), v(1, 0), v(2, gl.UNSIGNED_SHORT), v(3, 0)));
        r.batchedOrder = order(v => gl.drawElements(v(0, gl.TRIANGLES), v(1, 0), v(2, gl.UNSIGNED_SHORT), v(3, 0)));
        return r;
        """, ["negativeStride": [invalidValue], "int": version == .webgl2 ? [Int]() : [invalidEnum],
              "packedSize2": version == .webgl2 ? [invalidOperation] : [invalidEnum],
              "packedSize4": version == .webgl2 ? [Int]() : [invalidEnum], "disablePastMax": [invalidValue],
              "disableArity": "TypeError", "rejectedStayUnbacked": rejected,
              "drawElementsOrder": [0, 1, 2, 3], "batchedOrder": [0, 1, 2, 3],
              "size5": [invalidValue], "size0": [invalidValue], "badType": [invalidEnum], "stride256": [invalidValue],
              "negativeOffset": [invalidValue], "misalignedOffset": [invalidOperation],
              "misalignedStride": [invalidOperation], "indexPastMax": [invalidValue], "enablePastMax": [invalidValue],
              "arity": "TypeError", "enableArity": "TypeError", "offsetWithoutBuffer": [invalidOperation],
              "stillBacked": ok, "halfFloat": version == .webgl2 ? [Int]() : [invalidEnum]])
    }

    /// GL errors already pending come out before the draw's own.
    private func checkPendingErrorsComeFirst() {
        expect("""
        gl.enableVertexAttribArray(0);
        gl.bindBuffer(gl.ARRAY_BUFFER, null);
        gl.vertexAttribPointer(0, 2, gl.FLOAT, false, 0, 0);
        gl.enable(0x1234);
        gl.drawArrays(gl.TRIANGLES, 0, 3);
        const order = errs();
        gl.disableVertexAttribArray(0);
        return { order };
        """, ["order": [invalidEnum, invalidOperation]])
    }

    func testDrawValidationOnWebGL1() throws {
        try makeGL(.webgl1)
        checkAttribBuffers()
        checkElementBuffer()
        checkPointerValidation(.webgl1)
        checkPendingErrorsComeFirst()
        // WebGL 2 vertex-state methods borrowed onto a WebGL 1 context throw, and leave its state alone.
        expect("""
        const g2 = WebGL2RenderingContext.prototype;
        const r = { present: ['vertexAttribIPointer', 'createVertexArray', 'bindVertexArray', 'deleteVertexArray']
                      .every(n => typeof g2[n] === 'function') };
        fullScreenBuffer();
        r.iPointer = thrown(() => g2.vertexAttribIPointer.call(native, 0, 2, gl.SHORT, 0, 0));
        r.create = thrown(() => g2.createVertexArray.call(native));
        r.bind = thrown(() => g2.bindVertexArray.call(native, null));
        r.del = thrown(() => g2.deleteVertexArray.call(native, null));
        gl.enableVertexAttribArray(0);
        r.stillUnbacked = drawn(() => gl.drawArrays(gl.TRIANGLES, 0, 3));
        gl.disableVertexAttribArray(0);
        return r;
        """, ["present": true, "iPointer": "TypeError", "create": "TypeError", "bind": "TypeError", "del": "TypeError",
              "stillUnbacked": rejected])
    }

    func testDrawValidationOnWebGL2() throws {
        try makeGL(.webgl2)
        checkAttribBuffers()
        checkElementBuffer()
        checkPointerValidation(.webgl2)
        checkPendingErrorsComeFirst()
    }

    // MARK: - WebGL2: vertex array objects, instancing, integer attributes

    func testVertexArrayObjectsKeepTheirOwnState() throws {
        try makeGL(.webgl2)
        expect("""
        const r = {};
        const a = gl.createVertexArray();
        gl.bindVertexArray(a);
        const buf = fullScreenBuffer();
        gl.enableVertexAttribArray(0);
        gl.vertexAttribPointer(0, 2, gl.FLOAT, false, 0, 0);
        const ib = indexBuffer();
        r.inA = drawn(() => gl.drawElements(gl.TRIANGLES, 3, gl.UNSIGNED_SHORT, 0));
        // The default VAO has its own attribute and element state.
        gl.bindVertexArray(null);
        r.defaultNoIndices = drawn(() => gl.drawElements(gl.TRIANGLES, 3, gl.UNSIGNED_SHORT, 0));
        gl.enableVertexAttribArray(1);
        r.defaultUnbacked = drawn(() => gl.drawArrays(gl.TRIANGLES, 0, 3));
        // A fresh VAO starts with nothing enabled and no element buffer.
        const b = gl.createVertexArray();
        gl.bindVertexArray(b);
        r.freshArrays = drawn(() => gl.drawArrays(gl.TRIANGLES, 0, 3))[0];
        r.freshElements = drawn(() => gl.drawElements(gl.TRIANGLES, 3, gl.UNSIGNED_SHORT, 0));
        gl.bindVertexArray(a);
        r.backInA = drawn(() => gl.drawElements(gl.TRIANGLES, 3, gl.UNSIGNED_SHORT, 0));
        r.instanced = drawn(() => gl.drawArraysInstanced(gl.TRIANGLES, 0, 3, 2));
        r.instancedElements = drawn(() => gl.drawElementsInstanced(gl.TRIANGLES, 3, gl.UNSIGNED_SHORT, 0, 2));
        // Deleting buffers attached to a VAO that is not bound leaves that VAO's references in place.
        gl.bindVertexArray(b);
        gl.deleteBuffer(buf);
        gl.deleteBuffer(ib);
        gl.bindVertexArray(a);
        r.unboundDelete = drawn(() => gl.drawElements(gl.TRIANGLES, 3, gl.UNSIGNED_SHORT, 0));
        // Deleting the bound VAO reverts to the default one, where attribute 1 is enabled with no buffer.
        gl.deleteVertexArray(a);
        r.afterDelete = drawn(() => gl.drawArrays(gl.TRIANGLES, 0, 3));
        r.afterDeleteInstanced = drawn(() => gl.drawArraysInstanced(gl.TRIANGLES, 0, 3, 2));
        gl.disableVertexAttribArray(1);
        // Names GL reuses for a new VAO start clean.
        const c = gl.createVertexArray();
        gl.bindVertexArray(c);
        r.reused = drawn(() => gl.drawArrays(gl.TRIANGLES, 0, 3))[0];
        // Deleting a VAO that is not bound leaves the bound one's state alone.
        gl.enableVertexAttribArray(0);
        r.cUnbacked = drawn(() => gl.drawArrays(gl.TRIANGLES, 0, 3));
        gl.deleteVertexArray(b);
        r.cAfterOtherDelete = drawn(() => gl.drawArrays(gl.TRIANGLES, 0, 3));
        // A deleted VAO is not bound (the call is skipped), so c's state still applies.
        gl.bindVertexArray(b); errs();
        r.cStillBound = drawn(() => gl.drawArrays(gl.TRIANGLES, 0, 3));
        // The direct (unbatched) VAO and instanced paths track the same state.
        native.bindVertexArray.call(gl, null);
        r.directDefaultArrays = drawn(() => native.drawArraysInstanced.call(gl, gl.TRIANGLES, 0, 3, 2))[0];
        r.directDefault = drawn(() => native.drawElementsInstanced.call(gl, gl.TRIANGLES, 3, gl.UNSIGNED_SHORT, 0, 2));
        const log = [];
        const v = (i, x) => ({ valueOf() { log.push(i); return x; } });
        native.drawElementsInstanced.call(gl, v(0, gl.TRIANGLES), v(1, 0), v(2, gl.UNSIGNED_SHORT), v(3, 0), v(4, 1));
        errs();
        r.instancedOrder = log;
        native.bindVertexArray.call(gl, c);
        r.directC = drawn(() => native.drawArraysInstanced.call(gl, gl.TRIANGLES, 0, 3, 2));
        gl.disableVertexAttribArray(0);
        gl.bindVertexArray(null);
        return r;
        """, ["cUnbacked": rejected, "cAfterOtherDelete": rejected, "cStillBound": rejected, "directDefaultArrays": [Int](), "directDefault": rejected, "instancedOrder": [0, 1, 2, 3, 4], "directC": rejected,
              "inA": ok, "defaultNoIndices": rejected, "defaultUnbacked": rejected, "freshArrays": [Int](),
              "freshElements": rejected, "backInA": ok, "instanced": ok, "instancedElements": ok,
              "unboundDelete": ok, "afterDelete": rejected, "afterDeleteInstanced": rejected, "reused": [Int]()])
    }

    func testIntegerAttribPointerOnWebGL2() throws {
        try makeGL(.webgl2)
        expect("""
        const b = gl.createBuffer();
        gl.bindBuffer(gl.ARRAY_BUFFER, b);
        gl.bufferData(gl.ARRAY_BUFFER, new Int32Array(8), gl.STATIC_DRAW);
        const p = (...a) => { gl.vertexAttribIPointer(...a); return errs(); };
        const r = {
          float: p(1, 1, gl.FLOAT, 0, 0), half: p(1, 1, 0x140B, 0, 0), packed: p(1, 4, 0x8D9F, 0, 0),
          int: p(1, 1, gl.INT, 0, 0), arity: thrown(() => gl.vertexAttribIPointer(1, 1, gl.INT, 0)),
        };
        // A valid integer pointer gives the attribute a buffer; one with ARRAY_BUFFER null takes it away.
        gl.bindBuffer(gl.ARRAY_BUFFER, null);
        gl.vertexAttribIPointer(1, 1, gl.INT, 0, 0);
        fullScreenBuffer();
        gl.vertexAttribPointer(0, 2, gl.FLOAT, false, 0, 0);
        gl.enableVertexAttribArray(0);
        gl.enableVertexAttribArray(1);
        r.unbacked = drawn(() => gl.drawArrays(gl.TRIANGLES, 0, 3));
        gl.bindBuffer(gl.ARRAY_BUFFER, b);
        gl.vertexAttribIPointer(1, 1, gl.INT, 0, 0);
        r.backed = drawn(() => gl.drawArrays(gl.TRIANGLES, 0, 3))[0];
        gl.bindBuffer(gl.ARRAY_BUFFER, null);
        gl.vertexAttribIPointer(1, 1, gl.INT, 0, 0);
        r.cleared = drawn(() => gl.drawArrays(gl.TRIANGLES, 0, 3));
        gl.disableVertexAttribArray(0);
        gl.disableVertexAttribArray(1);
        return r;
        """, ["unbacked": rejected, "backed": [Int](), "cleared": rejected, "float": [invalidEnum], "half": [invalidEnum], "packed": [invalidEnum], "int": [Int](), "arity": "TypeError"])
    }
}
#endif
