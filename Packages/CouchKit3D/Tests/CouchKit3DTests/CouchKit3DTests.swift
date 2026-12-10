import XCTest
import JavaScriptCore
import ImageIO
import UniformTypeIdentifiers
@testable import CouchKit
@testable import CouchKit3D
import CouchGLShim

/// CouchKit3D Layer 0: zero-copy typed-array borrowing (the `subarray()` byteOffset trap), the
/// `CouchKit.loadBinary` / `decodeImage` asset bridge layered onto the real shim, and the WebGL surface
/// manifest. The CanvasNative-backed bindings themselves only exist on tvOS / iOS builds.
final class CouchKit3DTests: XCTestCase {
    private var ctx: JSContext!
    private var engine: CouchCanvasEngine!
    private var exceptions: [String] = []
    private var assetRoot: URL!

    override func setUpWithError() throws {
        ctx = JSContext()!
        exceptions = []
        ctx.exceptionHandler = { [weak self] _, exc in
            self?.exceptions.append(exc?.toString() ?? "unknown")
        }
        couch_gl_reset_stats()
        assetRoot = FileManager.default.temporaryDirectory.appendingPathComponent("couchkit3d-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: assetRoot.appendingPathComponent("models"), withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        ctx = nil
        engine = nil
        try? FileManager.default.removeItem(at: assetRoot)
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

    private func borrow(_ script: String) -> CouchGLBytes? {
        let value = js(script)
        var out = CouchGLBytes()
        return couch_gl_borrow_bytes(ctx.jsGlobalContextRef, value.jsValueRef, &out, nil) ? out : nil
    }

    private func loadShimWithAssets() throws {
        engine = CouchCanvasEngine(prefersIOSurface: false)
        engine.install(into: ctx)
        ctx.evaluateScript(try XCTUnwrap(CouchKitResources.loadBundledShim()))
        XCTAssertEqual(exceptions, [], "Shim evaluation raised exceptions")
        CouchBinaryAssets.install(into: ctx, resolver: CouchBinaryAssets.bundleResolver(bundle: .main, roots: [assetRoot]))
    }

    // MARK: - Zero-copy typed-array borrowing

    func testFloat32SubarrayBorrowAppliesByteOffset() throws {
        js("var base = new Float32Array([0, 1, 2, 3, 4, 5, 6, 7]); var view = base.subarray(2, 5);")
        let b = try XCTUnwrap(borrow("view"))
        XCTAssertEqual(b.type, kJSTypedArrayTypeFloat32Array)
        XCTAssertEqual(b.byteLength, 12)
        let floats = Array(UnsafeBufferPointer(start: b.bytes.assumingMemoryBound(to: Float.self), count: 3))
        XCTAssertEqual(floats, [2, 3, 4], "BytesPtr is the ArrayBuffer base; the view's byteOffset must be added")
    }

    func testIndexAndByteViewsBorrowFromTheirOffset() throws {
        js("var u16 = new Uint16Array([10, 11, 12, 13, 14, 15]).subarray(3);")
        let a = try XCTUnwrap(borrow("u16"))
        XCTAssertEqual(a.byteLength, 6)
        XCTAssertEqual(Array(UnsafeBufferPointer(start: a.bytes.assumingMemoryBound(to: UInt16.self), count: 3)), [13, 14, 15])

        js("var buf = new ArrayBuffer(32); new Uint32Array(buf).set([100, 101, 102, 103, 104, 105, 106, 107]); var u32 = new Uint32Array(buf, 8, 3);")
        let b = try XCTUnwrap(borrow("u32"))
        XCTAssertEqual(b.type, kJSTypedArrayTypeUint32Array)
        XCTAssertEqual(Array(UnsafeBufferPointer(start: b.bytes.assumingMemoryBound(to: UInt32.self), count: 3)), [102, 103, 104])

        js("var u8 = new Uint8Array([9, 8, 7, 6, 5]).subarray(1, 3);")
        let c = try XCTUnwrap(borrow("u8"))
        XCTAssertEqual(Array(UnsafeBufferPointer(start: c.bytes.assumingMemoryBound(to: UInt8.self), count: c.byteLength)), [8, 7])
    }

    func testArrayBufferAndDataViewBorrow() throws {
        js("var ab = new Uint8Array([1, 2, 3, 4, 5, 6, 7, 8]).buffer; var dv = new DataView(ab, 5, 2);")
        let whole = try XCTUnwrap(borrow("ab"))
        XCTAssertEqual(whole.type, kJSTypedArrayTypeArrayBuffer)
        XCTAssertEqual(whole.byteLength, 8)
        XCTAssertEqual(whole.bytes.load(as: UInt8.self), 1)

        let view = try XCTUnwrap(borrow("dv"))
        XCTAssertTrue(view.isDataView)
        XCTAssertEqual(view.byteLength, 2)
        XCTAssertEqual(Array(UnsafeBufferPointer(start: view.bytes.assumingMemoryBound(to: UInt8.self), count: 2)), [6, 7])
    }

    func testBorrowAliasesJSMemoryWithoutCopying() throws {
        js("var backing = new Float32Array(6); var tail = backing.subarray(4);")
        let b = try XCTUnwrap(borrow("tail"))
        UnsafeMutableRawPointer(mutating: b.bytes).storeBytes(of: Float(42.5), as: Float.self)
        XCTAssertEqual(js("backing[4]").toDouble(), 42.5)
        XCTAssertEqual(couch_gl_stats().typedArrayBorrows, 1)
        XCTAssertEqual(couch_gl_stats().typedArrayBytes, 8)
    }

    func testNonBinaryValuesAreRejected() {
        XCTAssertNil(borrow("42"))
        XCTAssertNil(borrow("({ length: 4 })"))
        XCTAssertNil(borrow("[1, 2, 3]"))
        XCTAssertNil(borrow("'bytes'"))
    }

    // MARK: - CouchKit.loadBinary

    func testLoadBinaryReturnsArrayBufferOnShimNamespace() throws {
        let payload = Data((0..<300).map { UInt8($0 & 0xFF) })
        try payload.write(to: assetRoot.appendingPathComponent("models/arena.bin"))
        try loadShimWithAssets()

        XCTAssertEqual(js("typeof CouchKit.createLobby").toString(), "function", "loadBinary must extend, not replace, the shim namespace")
        XCTAssertTrue(js("CouchKit.loadBinary('models/arena.bin') instanceof ArrayBuffer").toBool())
        XCTAssertEqual(js("CouchKit.loadBinary('models/arena.bin').byteLength").toInt32(), 300)
        XCTAssertEqual(js("new Uint8Array(CouchKit.loadBinary('models/arena.bin'))[257]").toInt32(), 1)
        XCTAssertTrue(js("CouchKit.loadBinary('models/missing.glb') === null").toBool())
        XCTAssertTrue(js("CouchKit.loadBinary('../etc/passwd') === null").toBool())
        XCTAssertTrue(js("CouchKit.loadBinary(42) === null").toBool())
    }

    func testLoadBinaryFeedsAGLBParser() throws {
        try makeGLB(json: #"{"asset":{"version":"2.0"},"meshes":[{"name":"paintball"}]}"#, bin: [1, 2, 3, 4, 5, 6, 7, 8])
            .write(to: assetRoot.appendingPathComponent("models/paintball.glb"))
        try loadShimWithAssets()

        let parsed = js("""
        (function () {
          var buf = CouchKit.loadBinary('models/paintball.glb');
          var dv = new DataView(buf);
          if (dv.getUint32(0, true) !== 0x46546C67) return 'bad magic';
          var jsonLen = dv.getUint32(12, true);
          var json = JSON.parse(String.fromCharCode.apply(null, new Uint8Array(buf, 20, jsonLen)).trim());
          var binLen = dv.getUint32(20 + jsonLen, true);
          var bin = new Uint8Array(buf, 28 + jsonLen, binLen);
          return json.meshes[0].name + ':' + dv.getUint32(4, true) + ':' + binLen + ':' + bin[7];
        })()
        """)
        XCTAssertEqual(parsed.toString(), "paintball:2:8:8")
    }

    // MARK: - CouchKit.decodeImage

    func testDecodeImageReturnsStraightAlphaRGBA() throws {
        // Top row: opaque red, half-transparent green. Bottom row: opaque blue, opaque white.
        let png = try makePNG(width: 2, height: 2, rgba: [255, 0, 0, 255, 0, 255, 0, 128, 0, 0, 255, 255, 255, 255, 255, 255])
        let decoded = try XCTUnwrap(CouchBinaryAssets.decodeImage(png))
        XCTAssertEqual(decoded.width, 2)
        XCTAssertEqual(decoded.height, 2)
        let px = [UInt8](decoded.rgba)
        XCTAssertEqual(Array(px[0..<4]), [255, 0, 0, 255])
        XCTAssertEqual(Int(px[5]), 255, accuracy: 2, "alpha must be un-premultiplied by default")
        XCTAssertEqual(px[7], 128)
        XCTAssertEqual(Array(px[8..<12]), [0, 0, 255, 255])

        let flipped = [UInt8](try XCTUnwrap(CouchBinaryAssets.decodeImage(png, flipY: true)).rgba)
        XCTAssertEqual(Array(flipped[0..<4]), [0, 0, 255, 255], "flipY puts the bottom row first")

        let premultiplied = [UInt8](try XCTUnwrap(CouchBinaryAssets.decodeImage(png, premultiplyAlpha: true)).rgba)
        XCTAssertEqual(Int(premultiplied[5]), 128, accuracy: 2)
    }

    func testDecodeImageFromJSSubarrayView() throws {
        let png = try makePNG(width: 1, height: 1, rgba: [10, 20, 30, 255])
        var glbLike = Data([0xAA, 0xBB, 0xCC])
        glbLike.append(png)
        glbLike.append(contentsOf: [0xDD])
        try glbLike.write(to: assetRoot.appendingPathComponent("embedded.bin"))
        try loadShimWithAssets()

        let result = js("""
        (function () {
          var buf = CouchKit.loadBinary('embedded.bin');
          var img = CouchKit.decodeImage(new Uint8Array(buf, 3, \(png.count)));
          return img ? [img.width, img.height, img.data instanceof Uint8Array, img.data.length, img.data[0], img.data[1], img.data[2]].join(',') : 'null';
        })()
        """)
        XCTAssertEqual(result.toString(), "1,1,true,4,10,20,30")
        XCTAssertTrue(js("CouchKit.decodeImage(new Uint8Array([1, 2, 3])) === null").toBool())
    }

    // MARK: - WebGL surface manifest

    func testWebGLSurfaceCoversTheFPSSubset() {
        let required = """
        createShader shaderSource compileShader getShaderParameter getShaderInfoLog deleteShader createProgram \
        attachShader linkProgram getProgramParameter getProgramInfoLog useProgram deleteProgram createBuffer \
        bindBuffer bufferData bufferSubData deleteBuffer getAttribLocation enableVertexAttribArray \
        disableVertexAttribArray vertexAttribPointer getUniformLocation uniform1i uniform1f uniform2f uniform3f \
        uniform4f uniform3fv uniform4fv uniformMatrix3fv uniformMatrix4fv createTexture bindTexture activeTexture \
        texImage2D texParameteri generateMipmap deleteTexture pixelStorei viewport scissor clearColor clearDepth \
        clear enable disable depthFunc depthMask cullFace frontFace blendFunc blendFuncSeparate polygonOffset \
        colorMask drawArrays drawElements getError getParameter
        """.split(separator: " ").map(String.init)
        let gl1 = methodNames(version: 1)
        let gl2 = methodNames(version: 2)
        XCTAssertEqual(Set(required).subtracting(gl1), [], "WebGL1 surface is missing required methods")
        XCTAssertTrue(Set(gl1).isSubset(of: Set(gl2)))
        XCTAssertTrue(gl2.contains("createVertexArray") && gl2.contains("drawElementsInstanced"))
        XCTAssertFalse(gl1.contains("createVertexArray"))
        XCTAssertEqual(gl2.count, Set(gl2).count, "duplicate method names")
        XCTAssertGreaterThan(couch_gl_constant_count(), 450)
    }

    func testCanvasNativeIsAbsentOnMacOSAndInstallIsANoOp() {
        #if os(macOS)
        XCTAssertFalse(couch_gl_is_available())
        var dummy = 0
        XCTAssertNil(couch_gl_install(ctx.jsGlobalContextRef, &dummy, 2, "gl"))
        XCTAssertTrue(js("typeof gl === 'undefined'").toBool())
        #endif
    }

    // MARK: - Fixtures

    private func methodNames(version: Int32) -> [String] {
        var names: [String] = []
        var cursor = couch_gl_method_names(version)!
        while let name = cursor.pointee {
            names.append(String(cString: name))
            cursor += 1
        }
        return names
    }

    func testMemoryInfoReportsFootprintAndCollectGarbageRuns() {
        CouchMemory.install(into: ctx)
        let snap = CouchMemory.snapshot()
        XCTAssertNotNil(snap)
        XCTAssertGreaterThan(snap?.footprint ?? 0, 0)
        XCTAssertTrue(js("var m = CouchKit.memoryInfo(); m.footprint > 1e6 && m.resident > 0 && typeof m.available === 'number'").toBool())
        js("var junk = []; for (var i = 0; i < 1000; i++) junk.push({ i: i }); junk = null; CouchKit.collectGarbage();")
        XCTAssertTrue(exceptions.isEmpty)
    }

    private func makeGLB(json: String, bin: [UInt8]) -> Data {
        func le(_ v: UInt32) -> [UInt8] { withUnsafeBytes(of: v.littleEndian, Array.init) }
        var jsonBytes = Array(json.utf8)
        while jsonBytes.count % 4 != 0 { jsonBytes.append(0x20) }
        var binBytes = bin
        while binBytes.count % 4 != 0 { binBytes.append(0) }
        let total = 12 + 8 + jsonBytes.count + 8 + binBytes.count
        var out: [UInt8] = []
        out += le(0x4654_6C67) + le(2) + le(UInt32(total))
        out += le(UInt32(jsonBytes.count)) + le(0x4E4F_534A) + jsonBytes
        out += le(UInt32(binBytes.count)) + le(0x004E_4942) + binBytes
        return Data(out)
    }

    private func makePNG(width: Int, height: Int, rgba: [UInt8]) throws -> Data {
        let provider = try XCTUnwrap(CGDataProvider(data: Data(rgba) as CFData))
        let image = try XCTUnwrap(CGImage(
            width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4,
            space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.last.rawValue),
            provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent
        ))
        let out = NSMutableData()
        let dest = try XCTUnwrap(CGImageDestinationCreateWithData(out, UTType.png.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(dest, image, nil)
        XCTAssertTrue(CGImageDestinationFinalize(dest))
        return out as Data
    }
}
