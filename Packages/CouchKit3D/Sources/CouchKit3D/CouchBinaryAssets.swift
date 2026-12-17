import Foundation
import JavaScriptCore
import ImageIO
import CoreGraphics
import Accelerate
import CouchGLShim

/// Binary asset bridge for 3D games: `CouchKit.loadBinary(path)` hands JS an `ArrayBuffer` of a bundled
/// file (`.glb`, `.bin`, `.png`, ...) and `CouchKit.decodeImage(bytes, opts)` turns PNG/JPEG bytes
/// (e.g. a glTF `bufferView`) into an ImageData-like `{ width, height, data: Uint8Array }` RGBA8 texture.
/// Platform independent, so it also works in the macOS preview and tests.
public enum CouchBinaryAssets {
    public typealias Resolver = (String) -> URL?

    public struct DecodedImage {
        public let width: Int
        public let height: Int
        public let rgba: Data
        public let colorSpace: String

        public init(width: Int, height: Int, rgba: Data, colorSpace: String = "srgb") {
            self.width = width
            self.height = height
            self.rgba = rgba
            self.colorSpace = colorSpace
        }
    }

    /// Resolves `path` against `bundle` (honouring sub-directories, then the flattened last path component)
    /// and then each of `roots`. Rejects absolute paths and `..` components.
    public static func bundleResolver(bundle: Bundle = .main, roots: [URL] = []) -> Resolver {
        return { path in
            let trimmed = path.trimmingCharacters(in: .whitespacesAndNewlines)
            let parts = trimmed.split(separator: "/").map(String.init)
            guard !trimmed.isEmpty, !trimmed.hasPrefix("/"), !parts.contains(".."), let last = parts.last else { return nil }
            let fm = FileManager.default
            let file = URL(fileURLWithPath: last)
            let ext = file.pathExtension.isEmpty ? nil : file.pathExtension
            let base = ext == nil ? last : file.deletingPathExtension().lastPathComponent
            let dir = parts.count > 1 ? parts.dropLast().joined(separator: "/") : nil
            if let url = bundle.url(forResource: base, withExtension: ext, subdirectory: dir) { return url }
            if dir != nil, let url = bundle.url(forResource: base, withExtension: ext) { return url }
            for root in roots {
                let candidate = root.appendingPathComponent(trimmed)
                if fm.fileExists(atPath: candidate.path) { return candidate }
            }
            return nil
        }
    }

    /// Installs `__CK_LOAD_BINARY` / `__CK_DECODE_IMAGE` and attaches `CouchKit.loadBinary`,
    /// `CouchKit.decodeImage` and `CouchKit.loadImageData`. Run after the CouchKit shim so the helpers
    /// land on the shim's `CouchKit` namespace (a bare namespace is created otherwise).
    public static func install(into jsCtx: JSContext, resolver: @escaping Resolver = bundleResolver()) {
        let loadFn: @convention(block) (String) -> JSValue? = { path in
            guard let ctx = JSContext.current() else { return nil }
            guard let url = resolver(path), let data = try? Data(contentsOf: url, options: .mappedIfSafe) else {
                return JSValue(nullIn: ctx)
            }
            return makeArrayBuffer(data, in: ctx)
        }
        let decodeFn: @convention(block) (JSValue, Bool, Bool, JSValue) -> JSValue? = { source, flipY, premultiply, csVal in
            guard let ctx = JSContext.current() else { return nil }
            var bytes = CouchGLBytes()
            let cs = (csVal.isString && csVal.toString() == "display-p3") ? "display-p3" : "srgb"
            guard couch_gl_borrow_bytes(ctx.jsGlobalContextRef, source.jsValueRef, &bytes, nil), let base = bytes.bytes,
                  let image = decodeImage(Data(bytes: base, count: bytes.byteLength), flipY: flipY, premultiplyAlpha: premultiply, colorSpace: cs) else {
                return JSValue(nullIn: ctx)
            }
            return makeImageData(image, in: ctx)
        }
        jsCtx.setObject(loadFn, forKeyedSubscript: "__CK_LOAD_BINARY" as NSString)
        jsCtx.setObject(decodeFn, forKeyedSubscript: "__CK_DECODE_IMAGE" as NSString)
        jsCtx.evaluateScript(glue)
    }

    /// Decodes PNG / JPEG / HEIC bytes into tightly packed RGBA8 rows (top row first unless `flipY`).
    /// Alpha is straight (WebGL's default) unless `premultiplyAlpha` is set.
    public static func decodeImage(_ data: Data, flipY: Bool = false, premultiplyAlpha: Bool = false, colorSpace: String = "srgb") -> DecodedImage? {
        guard let src = CGImageSourceCreateWithData(data as CFData, nil),
              let cg = CGImageSourceCreateImageAtIndex(src, 0, [kCGImageSourceShouldCache: false] as CFDictionary) else { return nil }
        let w = cg.width, h = cg.height
        guard w > 0, h > 0, w <= 16384, h <= 16384 else { return nil }
        let useP3 = colorSpace == "display-p3"
        let resolvedCS = useP3 ? "display-p3" : "srgb"
        let rowBytes = w * 4
        var pixels = Data(count: rowBytes * h)
        let ok = pixels.withUnsafeMutableBytes { raw -> Bool in
            guard let base = raw.baseAddress,
                  let cs = CGColorSpace(name: useP3 ? CGColorSpace.displayP3 : CGColorSpace.sRGB),
                  let gc = CGContext(data: base, width: w, height: h, bitsPerComponent: 8, bytesPerRow: rowBytes, space: cs,
                                     bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue)
            else { return false }
            gc.interpolationQuality = .none
            gc.setBlendMode(.copy)
            // CGContext's origin is bottom-left, so an unflipped draw already stores the top row first in memory.
            if flipY {
                gc.translateBy(x: 0, y: CGFloat(h))
                gc.scaleBy(x: 1, y: -1)
            }
            gc.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
            if !premultiplyAlpha && cg.alphaInfo != .none && cg.alphaInfo != .noneSkipFirst && cg.alphaInfo != .noneSkipLast {
                var buf = vImage_Buffer(data: base, height: vImagePixelCount(h), width: vImagePixelCount(w), rowBytes: rowBytes)
                vImageUnpremultiplyData_RGBA8888(&buf, &buf, vImage_Flags(kvImageNoFlags))
            }
            return true
        }
        return ok ? DecodedImage(width: w, height: h, rgba: pixels, colorSpace: resolvedCS) : nil
    }

    // MARK: - JS value construction (one copy into JSC-owned memory, then zero-copy views)

    private static let freeDeallocator: JSTypedArrayBytesDeallocator = { bytes, _ in free(bytes) }

    static func makeArrayBuffer(_ data: Data, in ctx: JSContext) -> JSValue? {
        let ref = ctx.jsGlobalContextRef
        let count = data.count
        guard let ptr = malloc(max(count, 1)) else { return JSValue(nullIn: ctx) }
        data.copyBytes(to: ptr.assumingMemoryBound(to: UInt8.self), count: count)
        var exc: JSValueRef?
        guard let obj = JSObjectMakeArrayBufferWithBytesNoCopy(ref, ptr, count, freeDeallocator, nil, &exc) else {
            free(ptr)
            return JSValue(nullIn: ctx)
        }
        return JSValue(jsValueRef: obj, in: ctx)
    }

    static func makeImageData(_ image: DecodedImage, in ctx: JSContext) -> JSValue? {
        let ref = ctx.jsGlobalContextRef
        let count = image.rgba.count
        guard let ptr = malloc(max(count, 1)) else { return JSValue(nullIn: ctx) }
        image.rgba.copyBytes(to: ptr.assumingMemoryBound(to: UInt8.self), count: count)
        var exc: JSValueRef?
        guard let arr = JSObjectMakeTypedArrayWithBytesNoCopy(ref, kJSTypedArrayTypeUint8Array, ptr, count, freeDeallocator, nil, &exc),
              let result = JSValue(newObjectIn: ctx) else {
            free(ptr)
            return JSValue(nullIn: ctx)
        }
        result.setValue(image.width, forProperty: "width")
        result.setValue(image.height, forProperty: "height")
        result.setValue(JSValue(jsValueRef: arr, in: ctx), forProperty: "data")
        result.setValue(image.colorSpace, forProperty: "colorSpace")
        return result
    }

    private static let glue = """
    (function (g) {
      var ck = g.CouchKit || (g.CouchKit = {});
      ck.loadBinary = function (path) {
        if (typeof path !== 'string' || typeof g.__CK_LOAD_BINARY !== 'function') return null;
        return g.__CK_LOAD_BINARY(path) || null;
      };
      ck.decodeImage = function (bytes, opts) {
        if (!bytes || typeof g.__CK_DECODE_IMAGE !== 'function') return null;
        opts = opts || {};
        return g.__CK_DECODE_IMAGE(bytes, !!opts.flipY, !!opts.premultiplyAlpha, opts.colorSpace || 'srgb') || null;
      };
      ck.loadImageData = function (path, opts) {
        var buf = ck.loadBinary(path);
        return buf ? ck.decodeImage(buf, opts) : null;
      };
    })(this);
    """
}
