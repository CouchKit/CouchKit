import XCTest
import JavaScriptCore
#if canImport(UIKit) && canImport(CanvasNative)
import UIKit
@testable import CouchKit3D

/// readPixels into client memory and into a PIXEL_PACK_BUFFER, sync objects, getBufferSubData and uniform
/// blocks. GL writes readPixels' whole rectangle to the pointer it is given, so a destination that cannot hold it
/// is INVALID_OPERATION and GL never runs; the guard bytes after each view check nothing was written past it.
@MainActor
final class CouchGLReadbackTests: XCTestCase {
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
    const native = Object.getPrototypeOf(gl);
    function errs() { const out = []; for (let e; (e = gl.getError()) !== gl.NO_ERROR && out.length < 8;) out.push(e); return out; }
    function thrown(f) { try { f(); return 'none'; } catch (e) { return e.constructor.name; } }
    // A view with `guard` sentinel bytes after it in the same buffer.
    function guarded(Type, length, guard = 8) {
      const buffer = new ArrayBuffer(length * Type.BYTES_PER_ELEMENT + guard);
      new Uint8Array(buffer).fill(0xAB);
      return { view: new Type(buffer, 0, length), tail: new Uint8Array(buffer, length * Type.BYTES_PER_ELEMENT) };
    }
    const intact = (g) => g.tail.every((b) => b === 0xAB);
    // Clears the 64×64 drawing buffer to an opaque colour (0–255 per channel).
    function clearTo(r, g, b) { gl.clearColor(r / 255, g / 255, b / 255, 1); gl.clear(gl.COLOR_BUFFER_BIT); }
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
    private let none: [Int] = []

    // MARK: - readPixels into client memory (both versions)

    private func checkClientReadPixels() {
        expect("""
        clearTo(10, 20, 30);
        const r = {};
        const read = (w, h, Type, length, format = gl.RGBA, type = gl.UNSIGNED_BYTE) => {
          const g = guarded(Type, length);
          gl.readPixels(0, 0, w, h, format, type, g.view);
          return [errs(), intact(g), Array.from(new Uint8Array(g.view.buffer, 0, 4))];
        };
        r.fits = read(2, 2, Uint8Array, 16);
        r.short = read(2, 2, Uint8Array, 15);
        r.wide = read(64, 64, Uint8Array, 4);
        r.clamped = (() => { const v = new Uint8ClampedArray(4); gl.readPixels(0, 0, 1, 1, gl.RGBA, gl.UNSIGNED_BYTE, v); return [errs(), Array.from(v)]; })();
        r.mismatch = read(1, 1, Float32Array, 4);
        r.dataView = (() => { gl.readPixels(0, 0, 1, 1, gl.RGBA, gl.UNSIGNED_BYTE, new DataView(new ArrayBuffer(64))); return errs(); })();
        r.badFormat = read(1, 1, Uint8Array, 4, 0x1234);
        r.depthFormat = read(1, 1, Uint8Array, 4, gl.DEPTH_COMPONENT);
        r.negative = read(-1, 1, Uint8Array, 4);
        r.empty = read(0, 0, Uint8Array, 0);
        r.nullDst = (() => { gl.readPixels(0, 0, 1, 1, gl.RGBA, gl.UNSIGNED_BYTE, null); return errs(); })();
        r.arrayBuffer = thrown(() => gl.readPixels(0, 0, 1, 1, gl.RGBA, gl.UNSIGNED_BYTE, new ArrayBuffer(4)));
        r.plainObject = thrown(() => gl.readPixels(0, 0, 1, 1, gl.RGBA, gl.UNSIGNED_BYTE, {}));
        r.arity = thrown(() => gl.readPixels(0, 0, 1, 1, gl.RGBA, gl.UNSIGNED_BYTE));
        // PACK_ALIGNMENT pads every row but the last: 1×2 RGBA at alignment 8 needs 8 + 4 bytes.
        gl.pixelStorei(gl.PACK_ALIGNMENT, 8);
        r.alignedFits = read(1, 2, Uint8Array, 12);
        r.alignedShort = read(1, 2, Uint8Array, 11);
        gl.pixelStorei(gl.PACK_ALIGNMENT, 4);
        // A detach during argument conversion leaves an empty view: nothing to write into.
        if (ArrayBuffer.prototype.transfer) {
          const v = new Uint8Array(16);
          gl.readPixels(0, 0, 2, { valueOf() { v.buffer.transfer(); return 2; } }, gl.RGBA, gl.UNSIGNED_BYTE, v);
          r.detached = errs();
        } else r.detached = [gl.INVALID_OPERATION];
        return r;
        """, ["fits": [none, true, [10, 20, 30, 255]], "short": [[invalidOperation], true, [0xAB, 0xAB, 0xAB, 0xAB]],
              "wide": [[invalidOperation], true, [0xAB, 0xAB, 0xAB, 0xAB]], "clamped": [none, [10, 20, 30, 255]],
              "mismatch": [[invalidOperation], true, [0xAB, 0xAB, 0xAB, 0xAB]],
              "dataView": [invalidOperation], "badFormat": [[invalidEnum], true, [0xAB, 0xAB, 0xAB, 0xAB]],
              "depthFormat": [[invalidEnum], true, [0xAB, 0xAB, 0xAB, 0xAB]],
              "negative": [[invalidValue], true, [0xAB, 0xAB, 0xAB, 0xAB]], "empty": [none, true, [0xAB, 0xAB, 0xAB, 0xAB]],
              "nullDst": [invalidValue], "arrayBuffer": "TypeError", "plainObject": "TypeError", "arity": "TypeError",
              "alignedFits": [none, true, [10, 20, 30, 255]], "alignedShort": [[invalidOperation], true, [0xAB, 0xAB, 0xAB, 0xAB]],
              "detached": [invalidOperation]])
    }

    func testReadPixelsOnWebGL1() throws {
        try makeGL(.webgl1)
        checkClientReadPixels()
        expect("""
        return { offsetIsNotAView: thrown(() => gl.readPixels(0, 0, 1, 1, gl.RGBA, gl.UNSIGNED_BYTE, 0)),
                 syncIsWebGL2: typeof gl.fenceSync };
        """, ["offsetIsNotAView": "TypeError", "syncIsWebGL2": "undefined"])
    }

    func testReadPixelsOnWebGL2() throws {
        try makeGL(.webgl2)
        checkClientReadPixels()
        expect("""
        clearTo(10, 20, 30);
        const r = {};
        // dstOffset counts elements of the view.
        const v = new Uint8Array(12).fill(0xAB);
        gl.readPixels(0, 0, 1, 1, gl.RGBA, gl.UNSIGNED_BYTE, v, 8);
        r.dstOffset = [errs(), Array.from(v)];
        gl.readPixels(0, 0, 1, 1, gl.RGBA, gl.UNSIGNED_BYTE, v, 9);
        r.dstOffsetShort = errs();
        gl.readPixels(0, 0, 1, 1, gl.RGBA, gl.UNSIGNED_BYTE, v, 13);
        r.dstOffsetPastEnd = errs();
        r.nullWithOffset = thrown(() => gl.readPixels(0, 0, 1, 1, gl.RGBA, gl.UNSIGNED_BYTE, null, 0));
        r.numberWithOffset = thrown(() => gl.readPixels(0, 0, 1, 1, gl.RGBA, gl.UNSIGNED_BYTE, 0, 0));
        // CanvasNative passes only PACK_ALIGNMENT to GL; PACK_ROW_LENGTH and PACK_SKIP_* never reach it, so the
        // write stays tight and the size check follows the layout GL actually uses.
        gl.pixelStorei(gl.PACK_ROW_LENGTH, 4);
        gl.pixelStorei(gl.PACK_SKIP_PIXELS, 1);
        gl.pixelStorei(gl.PACK_SKIP_ROWS, 1);
        const g = guarded(Uint8Array, 8);
        gl.readPixels(0, 0, 1, 2, gl.RGBA, gl.UNSIGNED_BYTE, g.view);
        r.packLayoutIgnored = [errs(), intact(g), Array.from(g.view.slice(4, 8))];
        gl.pixelStorei(gl.PACK_ROW_LENGTH, 0);
        gl.pixelStorei(gl.PACK_SKIP_PIXELS, 0);
        gl.pixelStorei(gl.PACK_SKIP_ROWS, 0);
        r.maxWait = gl.getParameter(gl.MAX_CLIENT_WAIT_TIMEOUT_WEBGL);
        // A zero-size read takes an empty view of any element type.
        r.emptyReads = [thrown(() => gl.readPixels(0, 0, 0, 0, gl.RGBA, gl.FLOAT, new Float32Array(0))),
                        thrown(() => gl.readPixels(0, 0, 0, 0, gl.RGBA, gl.UNSIGNED_SHORT_4_4_4_4, new Uint16Array(0)))];
        errs();
        return r;
        """, ["dstOffset": [none, [0xAB, 0xAB, 0xAB, 0xAB, 0xAB, 0xAB, 0xAB, 0xAB, 10, 20, 30, 255]],
              "dstOffsetShort": [invalidOperation], "dstOffsetPastEnd": [invalidValue],
              "nullWithOffset": "TypeError", "numberWithOffset": "TypeError",
              "packLayoutIgnored": [none, true, [10, 20, 30, 255]],
              "maxWait": 0, "emptyReads": ["none", "none"]])
    }

    // MARK: - PIXEL_PACK_BUFFER, sync objects, getBufferSubData (WebGL2)

    func testPixelPackBufferReadbackWithSync() throws {
        try makeGL(.webgl2)
        expect("""
        const r = {};
        clearTo(10, 20, 30);
        r.noPBO = (() => { gl.readPixels(0, 0, 1, 1, gl.RGBA, gl.UNSIGNED_BYTE, 0); return errs(); })();
        const pbo = gl.createBuffer();
        gl.bindBuffer(gl.PIXEL_PACK_BUFFER, pbo);
        gl.bufferData(gl.PIXEL_PACK_BUFFER, 16, gl.STREAM_READ);
        r.clientWithPBO = (() => { gl.readPixels(0, 0, 1, 1, gl.RGBA, gl.UNSIGNED_BYTE, new Uint8Array(4)); return errs(); })();
        r.nullWithPBO = (() => { gl.readPixels(0, 0, 1, 1, gl.RGBA, gl.UNSIGNED_BYTE, null); return errs(); })();
        r.negativeOffset = (() => { gl.readPixels(0, 0, 1, 1, gl.RGBA, gl.UNSIGNED_BYTE, -4); return errs(); })();
        r.pastBuffer = (() => { gl.readPixels(0, 0, 2, 2, gl.RGBA, gl.UNSIGNED_BYTE, 4); return errs(); })();
        gl.readPixels(0, 0, 1, 1, gl.RGBA, gl.UNSIGNED_BYTE, 4);
        r.read = errs();
        const sync = gl.fenceSync(gl.SYNC_GPU_COMMANDS_COMPLETE, 0);
        r.isSyncObject = sync instanceof WebGLSync && gl.isSync(sync);
        r.objectType = gl.getSyncParameter(sync, gl.OBJECT_TYPE) === gl.SYNC_FENCE;
        r.condition = gl.getSyncParameter(sync, gl.SYNC_CONDITION) === gl.SYNC_GPU_COMMANDS_COMPLETE;
        r.flags = gl.getSyncParameter(sync, gl.SYNC_FLAGS);
        gl.finish();
        r.status = gl.getSyncParameter(sync, gl.SYNC_STATUS) === gl.SIGNALED;
        const wait = gl.clientWaitSync(sync, gl.SYNC_FLUSH_COMMANDS_BIT, 0);
        r.waited = wait === gl.ALREADY_SIGNALED || wait === gl.CONDITION_SATISFIED;
        const out = new Uint8Array(8).fill(0xAB);
        gl.getBufferSubData(gl.PIXEL_PACK_BUFFER, 4, out, 2, 4);
        r.copied = [errs(), Array.from(out)];
        gl.deleteSync(sync);
        r.deleted = [gl.isSync(sync), gl.clientWaitSync(sync, 0, 0) === gl.WAIT_FAILED, errs()];
        gl.bindBuffer(gl.PIXEL_PACK_BUFFER, null);
        gl.deleteBuffer(pbo);
        return r;
        """, ["noPBO": [invalidOperation], "clientWithPBO": [invalidOperation], "nullWithPBO": [invalidOperation], "negativeOffset": [invalidValue],
              "pastBuffer": [invalidOperation], "read": none, "isSyncObject": true, "objectType": true, "condition": true,
              "flags": 0, "status": true, "waited": true,
              "copied": [none, [0xAB, 0xAB, 10, 20, 30, 255, 0xAB, 0xAB]], "deleted": [false, true, [invalidValue]]])
    }

    func testSyncObjectValidation() throws {
        try makeGL(.webgl2)
        expect("""
        const r = {};
        r.badCondition = [gl.fenceSync(0x1234, 0), errs()];
        r.badFlags = [gl.fenceSync(gl.SYNC_GPU_COMMANDS_COMPLETE, 1), errs()];
        const sync = gl.fenceSync(gl.SYNC_GPU_COMMANDS_COMPLETE, 0);
        r.badWaitFlags = [gl.clientWaitSync(sync, 2, 0) === gl.WAIT_FAILED, errs()];
        r.timeout = [gl.clientWaitSync(sync, 0, 1) === gl.WAIT_FAILED, errs()];
        r.badPname = [gl.getSyncParameter(sync, 0x1234), errs()];
        gl.waitSync(sync, 0, gl.TIMEOUT_IGNORED);
        r.waitSync = errs();
        gl.waitSync(sync, 1, gl.TIMEOUT_IGNORED);
        gl.waitSync(sync, 0, 0);
        r.waitSyncInvalid = errs();
        r.notASync = [thrown(() => gl.clientWaitSync({}, 0, 0)), thrown(() => gl.getSyncParameter(gl.createBuffer(), gl.SYNC_STATUS)),
                      thrown(() => gl.isSync({})), thrown(() => gl.deleteSync(1)), thrown(() => gl.waitSync(null, 0, -1))];
        r.nullable = [gl.isSync(null), (gl.deleteSync(null), errs())];
        r.arity = [thrown(() => gl.fenceSync(gl.SYNC_GPU_COMMANDS_COMPLETE)), thrown(() => gl.clientWaitSync(sync, 0))];
        gl.deleteSync(sync);
        gl.deleteSync(sync);
        r.deleteTwice = errs();
        r.deletedParameter = [gl.getSyncParameter(sync, gl.SYNC_STATUS), errs()];
        return r;
        """, ["badCondition": [NSNull(), [invalidEnum]], "badFlags": [NSNull(), [invalidValue]],
              "badWaitFlags": [true, [invalidValue]], "timeout": [true, [invalidOperation]], "badPname": [NSNull(), [invalidEnum]],
              "waitSync": none, "waitSyncInvalid": [invalidValue],
              "notASync": ["TypeError", "TypeError", "TypeError", "TypeError", "TypeError"], "nullable": [false, none],
              "arity": ["TypeError", "TypeError"], "deleteTwice": none, "deletedParameter": [NSNull(), [invalidValue]]])
    }

    func testSyncObjectsBelongToTheirContext() throws {
        try makeGL(.webgl2)
        let other = Couch3DSurface(config: Couch3DSurfaceConfig(version: .webgl2, antialias: false))
        let otherHost = UIView(frame: CGRect(x: 0, y: 0, width: 16, height: 16))
        other.mount(in: otherHost)
        let otherCtx = JSContext()!
        other.install(into: otherCtx)
        try XCTSkipIf(other.activeVersion != .webgl2, "no second WebGL2 context")
        let foreign = otherCtx.evaluateScript("gl.fenceSync(gl.SYNC_GPU_COMMANDS_COMPLETE, 0)")!
        let foreignDeleted = otherCtx.evaluateScript("(() => { const s = gl.fenceSync(gl.SYNC_GPU_COMMANDS_COMPLETE, 0); gl.deleteSync(s); return s; })()")!
        let foreignBuffer = otherCtx.evaluateScript("gl.createBuffer()")!
        // A sync object only works with the context that made it; JSC lets the wrapper cross JS contexts.
        ctx.setObject(foreign, forKeyedSubscript: "foreign" as NSString)
        ctx.setObject(foreignDeleted, forKeyedSubscript: "foreignDeleted" as NSString)
        ctx.setObject(foreignBuffer, forKeyedSubscript: "foreignBuffer" as NSString)
        expect("""
        const r = {};
        r.wait = [gl.clientWaitSync(foreign, 0, 0) === gl.WAIT_FAILED, errs()];
        r.isSync = [gl.isSync(foreign), errs()];
        gl.deleteSync(foreign);
        r.del = errs();
        gl.deleteSync(foreignDeleted);
        r.delDeleted = errs();
        gl.bindBufferBase(gl.UNIFORM_BUFFER, 0, foreignBuffer);
        r.base = errs();
        gl.bindBufferRange(gl.UNIFORM_BUFFER, 0, foreignBuffer, 0, 16);
        r.range = errs();
        return r;
        """, ["wait": [true, [invalidOperation]], "isSync": [false, none], "del": [invalidOperation],
              "delDeleted": [invalidOperation], "base": [invalidOperation], "range": [invalidOperation]])
        withExtendedLifetime((other, otherHost, otherCtx)) {}
    }

    func testGetBufferSubDataValidation() throws {
        try makeGL(.webgl2)
        expect("""
        const r = {};
        const b = gl.createBuffer();
        gl.bindBuffer(gl.COPY_READ_BUFFER, b);
        gl.bufferData(gl.COPY_READ_BUFFER, new Uint8Array([1, 2, 3, 4, 5, 6, 7, 8]), gl.STATIC_DRAW);
        const get = (target, src, view, ...rest) => { gl.getBufferSubData(target, src, view, ...rest); return errs(); };
        const all = new Uint8Array(8);
        r.all = [get(gl.COPY_READ_BUFFER, 0, all), Array.from(all)];
        const u16 = new Uint16Array(2);
        r.typed = [get(gl.COPY_READ_BUFFER, 4, u16), Array.from(new Uint8Array(u16.buffer))];
        const dv = new DataView(new ArrayBuffer(3));
        r.dataView = [get(gl.COPY_READ_BUFFER, 5, dv), [dv.getUint8(0), dv.getUint8(1), dv.getUint8(2)]];
        const part = new Uint8Array(6).fill(0xAB);
        r.dstOffsetLength = [get(gl.COPY_READ_BUFFER, 1, part, 2, 3), Array.from(part)];
        r.pastBuffer = get(gl.COPY_READ_BUFFER, 4, new Uint8Array(5));
        r.negativeSrc = get(gl.COPY_READ_BUFFER, -1, new Uint8Array(1));
        r.dstOffsetPastView = get(gl.COPY_READ_BUFFER, 0, new Uint8Array(4), 5);
        r.lengthPastView = get(gl.COPY_READ_BUFFER, 0, new Uint8Array(4), 2, 3);
        r.badTarget = get(0x1234, 0, new Uint8Array(1));
        r.noBuffer = get(gl.COPY_WRITE_BUFFER, 0, new Uint8Array(1));
        r.empty = get(gl.COPY_READ_BUFFER, 8, new Uint8Array(0));
        r.arrayBuffer = thrown(() => gl.getBufferSubData(gl.COPY_READ_BUFFER, 0, new ArrayBuffer(4)));
        r.nullDst = thrown(() => gl.getBufferSubData(gl.COPY_READ_BUFFER, 0, null));
        r.arity = thrown(() => gl.getBufferSubData(gl.COPY_READ_BUFFER, 0));
        return r;
        """, ["all": [none, [1, 2, 3, 4, 5, 6, 7, 8]], "typed": [none, [5, 6, 7, 8]], "dataView": [none, [6, 7, 8]],
              "dstOffsetLength": [none, [0xAB, 0xAB, 2, 3, 4, 0xAB]], "pastBuffer": [invalidValue], "negativeSrc": [invalidValue],
              "dstOffsetPastView": [invalidValue], "lengthPastView": [invalidValue], "badTarget": [invalidEnum],
              "noBuffer": [invalidOperation], "empty": none, "arrayBuffer": "TypeError", "nullDst": "TypeError", "arity": "TypeError"])
    }

    // MARK: - Uniform blocks (WebGL2)

    private let uboProgram = """
    function link(vs, fs) {
      const p = gl.createProgram();
      for (const [t, src] of [[gl.VERTEX_SHADER, vs], [gl.FRAGMENT_SHADER, fs]]) {
        const s = gl.createShader(t); gl.shaderSource(s, src); gl.compileShader(s);
        if (!gl.getShaderParameter(s, gl.COMPILE_STATUS)) throw new Error(gl.getShaderInfoLog(s));
        gl.attachShader(p, s);
      }
      gl.linkProgram(p);
      if (!gl.getProgramParameter(p, gl.LINK_STATUS)) throw new Error(gl.getProgramInfoLog(p));
      return p;
    }
    const program = link(`#version 300 es
      layout(location = 0) in vec2 p;
      void main() { gl_Position = vec4(p, 0.0, 1.0); }`,
      `#version 300 es
      precision mediump float;
      uniform Tint { vec4 color; vec4 unused; mat4 rowMajorCheck; };
      out vec4 fragColor;
      void main() { fragColor = color + unused * 0.0 + rowMajorCheck[0] * 0.0; }`);
    gl.useProgram(program);
    const vb = gl.createBuffer();
    gl.bindBuffer(gl.ARRAY_BUFFER, vb);
    gl.bufferData(gl.ARRAY_BUFFER, new Float32Array([-1, -1, 3, -1, -1, 3]), gl.STATIC_DRAW);
    gl.enableVertexAttribArray(0);
    gl.vertexAttribPointer(0, 2, gl.FLOAT, false, 0, 0);
    gl.viewport(0, 0, 64, 64);
    function centre() { const px = new Uint8Array(4); gl.readPixels(32, 32, 1, 1, gl.RGBA, gl.UNSIGNED_BYTE, px); return Array.from(px); }
    """

    func testUniformBlocks() throws {
        try makeGL(.webgl2)
        run(uboProgram)
        expect("""
        const r = {};
        const block = gl.getUniformBlockIndex(program, 'Tint');
        r.block = block;
        r.missing = gl.getUniformBlockIndex(program, 'Nope') === gl.INVALID_INDEX;
        r.name = gl.getActiveUniformBlockName(program, block);
        const size = gl.getActiveUniformBlockParameter(program, block, gl.UNIFORM_BLOCK_DATA_SIZE);
        r.sizeAtLeast = size >= 96;
        r.activeUniforms = gl.getActiveUniformBlockParameter(program, block, gl.UNIFORM_BLOCK_ACTIVE_UNIFORMS);
        const indices = gl.getActiveUniformBlockParameter(program, block, gl.UNIFORM_BLOCK_ACTIVE_UNIFORM_INDICES);
        r.indicesType = indices instanceof Uint32Array && indices.length === r.activeUniforms;
        r.fragment = gl.getActiveUniformBlockParameter(program, block, gl.UNIFORM_BLOCK_REFERENCED_BY_FRAGMENT_SHADER);
        r.vertex = gl.getActiveUniformBlockParameter(program, block, gl.UNIFORM_BLOCK_REFERENCED_BY_VERTEX_SHADER);
        r.binding = gl.getActiveUniformBlockParameter(program, block, gl.UNIFORM_BLOCK_BINDING);
        r.errors = errs();
        const ids = gl.getUniformIndices(program, ['color', 'unused', 'rowMajorCheck', 'nope']);
        r.unknownIndex = ids[3] === gl.INVALID_INDEX;
        const known = ids.slice(0, 3);
        r.offsets = gl.getActiveUniforms(program, known, gl.UNIFORM_OFFSET);
        r.types = gl.getActiveUniforms(program, known, gl.UNIFORM_TYPE).map((t) => t === gl.FLOAT_VEC4 || t === gl.FLOAT_MAT4);
        r.blockIndex = gl.getActiveUniforms(program, known, gl.UNIFORM_BLOCK_INDEX);
        r.rowMajor = gl.getActiveUniforms(program, known, gl.UNIFORM_IS_ROW_MAJOR);
        // The block's own index list (a Uint32Array) is a valid sequence.
        r.typedIndices = gl.getActiveUniforms(program, indices, gl.UNIFORM_BLOCK_INDEX);
        r.queryErrors = errs();
        // Bind the block to point 2 and draw with a buffer behind it, then with a range of a larger one.
        gl.uniformBlockBinding(program, block, 2);
        const ubo = gl.createBuffer();
        gl.bindBuffer(gl.UNIFORM_BUFFER, ubo);
        const data = new Float32Array(size / 4); data.set([1, 0, 0, 1]);
        gl.bufferData(gl.UNIFORM_BUFFER, data, gl.DYNAMIC_DRAW);
        gl.bindBufferBase(gl.UNIFORM_BUFFER, 2, ubo);
        gl.clearColor(0, 0, 0, 1); gl.clear(gl.COLOR_BUFFER_BIT);
        gl.drawArrays(gl.TRIANGLES, 0, 3);
        r.base = [centre(), errs()];
        const align = gl.getParameter(gl.UNIFORM_BUFFER_OFFSET_ALIGNMENT);
        const big = new Float32Array((align + size) / 4); big.set([0, 0, 1, 1], align / 4);
        const ubo2 = gl.createBuffer();
        gl.bindBuffer(gl.UNIFORM_BUFFER, ubo2);
        gl.bufferData(gl.UNIFORM_BUFFER, big, gl.DYNAMIC_DRAW);
        gl.bindBufferRange(gl.UNIFORM_BUFFER, 2, ubo2, align, size);
        gl.clear(gl.COLOR_BUFFER_BIT);
        gl.drawArrays(gl.TRIANGLES, 0, 3);
        r.range = [centre(), errs()];
        r.bindingAfter = gl.getActiveUniformBlockParameter(program, block, gl.UNIFORM_BLOCK_BINDING);
        return r;
        """, ["block": 0, "missing": true, "name": "Tint", "sizeAtLeast": true, "activeUniforms": 3, "indicesType": true,
              "fragment": true, "vertex": false, "binding": 0, "errors": none, "unknownIndex": true,
              "offsets": [0, 16, 32], "types": [true, true, true], "blockIndex": [0, 0, 0], "rowMajor": [false, false, false],
              "typedIndices": [0, 0, 0], "queryErrors": none, "base": [[255, 0, 0, 255], none], "range": [[0, 0, 255, 255], none], "bindingAfter": 2])
    }

    func testUniformBlockValidation() throws {
        try makeGL(.webgl2)
        run(uboProgram)
        expect("""
        const r = {};
        const max = gl.getParameter(gl.MAX_UNIFORM_BUFFER_BINDINGS);
        r.blockParamBadIndex = [gl.getActiveUniformBlockParameter(program, 5, gl.UNIFORM_BLOCK_DATA_SIZE), errs()];
        r.blockParamBadPname = [gl.getActiveUniformBlockParameter(program, 0, 0x1234), errs()];
        r.blockNameBadIndex = [gl.getActiveUniformBlockName(program, 5), errs()];
        gl.uniformBlockBinding(program, 5, 0);
        r.bindingBadIndex = errs();
        gl.uniformBlockBinding(program, 0, max);
        r.bindingPastMax = errs();
        r.activeBadIndex = [gl.getActiveUniforms(program, [0, 999], gl.UNIFORM_OFFSET), errs()];
        r.activeBadPname = [gl.getActiveUniforms(program, [0], 0x1234), errs()];
        r.notAnArray = [thrown(() => gl.getUniformIndices(program, 'color')),
                        thrown(() => gl.getActiveUniforms(program, new ArrayBuffer(4), gl.UNIFORM_OFFSET))];
        r.notAProgram = [thrown(() => gl.getUniformBlockIndex({}, 'Tint')), thrown(() => gl.getActiveUniforms(null, [0], gl.UNIFORM_OFFSET))];
        gl.bindBufferBase(0x1234, 0, null);
        r.baseBadTarget = errs();
        gl.bindBufferRange(0x1234, 0, null, 0, 0);
        r.rangeBadTarget = errs();
        gl.bindBufferBase(gl.UNIFORM_BUFFER, max, gl.createBuffer());
        r.basePastMax = errs();
        r.arity = [thrown(() => gl.bindBufferRange(gl.UNIFORM_BUFFER, 0, null, 0)), thrown(() => gl.getActiveUniforms(program, [0]))];
        const p2 = gl.createProgram();
        gl.deleteProgram(p2);
        r.deletedProgram = [gl.getUniformBlockIndex(p2, 'Tint') === gl.INVALID_INDEX, errs()];
        // An unlinked program has no uniforms to query.
        const p3 = gl.createProgram();
        r.unlinked = [gl.getUniformIndices(p3, ['color']), errs(), gl.getActiveUniforms(p3, [], gl.UNIFORM_OFFSET), errs(),
                      gl.getActiveUniforms(p3, [], gl.UNIFORM_IS_ROW_MAJOR), errs()];
        gl.deleteProgram(p3);
        // A buffer argument must be a WebGLBuffer (TypeError, before later arguments convert); a deleted one is
        // INVALID_OPERATION after the offset and size convert.
        const boom = { valueOf() { throw new RangeError('boom'); } };
        r.notABuffer = [thrown(() => gl.bindBufferBase(gl.UNIFORM_BUFFER, 0, {})), thrown(() => gl.bindBufferRange(gl.UNIFORM_BUFFER, 0, 123, boom, 16))];
        const dead = gl.createBuffer();
        gl.deleteBuffer(dead);
        gl.bindBufferBase(gl.UNIFORM_BUFFER, 0, dead);
        r.deletedBase = errs();
        gl.bindBufferRange(gl.UNIFORM_BUFFER, 0, dead, 0, 16);
        r.deletedRange = errs();
        r.deletedRangeConverts = [thrown(() => gl.bindBufferRange(gl.UNIFORM_BUFFER, 0, dead, boom, 16)), errs()];
        return r;
        """, ["blockParamBadIndex": [NSNull(), [invalidValue]], "blockParamBadPname": [NSNull(), [invalidEnum]],
              "blockNameBadIndex": [NSNull(), [invalidValue]], "bindingBadIndex": [invalidValue], "bindingPastMax": [invalidValue],
              "activeBadIndex": [NSNull(), [invalidValue]], "activeBadPname": [NSNull(), [invalidEnum]],
              "notAnArray": ["TypeError", "TypeError"], "notAProgram": ["TypeError", "TypeError"], "baseBadTarget": [invalidEnum],
              "rangeBadTarget": [invalidEnum], "basePastMax": [invalidValue], "arity": ["TypeError", "TypeError"],
              "deletedProgram": [true, [invalidValue]],
              "unlinked": [NSNull(), [invalidOperation], NSNull(), [invalidOperation], NSNull(), [invalidOperation]],
              "notABuffer": ["TypeError", "TypeError"], "deletedBase": [invalidOperation], "deletedRange": [invalidOperation],
              "deletedRangeConverts": ["RangeError", none]])
    }

    func testWebGL2ReadbackMethodsRejectWebGL1Receivers() throws {
        try makeGL(.webgl1)
        expect("""
        const g2 = WebGL2RenderingContext.prototype;
        const names = ['bindBufferBase', 'bindBufferRange', 'getUniformBlockIndex', 'uniformBlockBinding',
                       'getActiveUniformBlockParameter', 'getActiveUniformBlockName', 'getUniformIndices', 'getActiveUniforms',
                       'fenceSync', 'clientWaitSync', 'waitSync', 'deleteSync', 'isSync', 'getSyncParameter', 'getBufferSubData'];
        return { present: names.every((n) => typeof g2[n] === 'function'),
                 thrown: names.map((n) => thrown(() => g2[n].call(native, 0, 0, 0, 0, 0))) };
        """, ["present": true, "thrown": Array(repeating: "TypeError", count: 15)])
    }
}
#endif
