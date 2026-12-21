import Foundation
import CoreGraphics
import CoreImage
import ImageIO
import JavaScriptCore

private final class CouchQRRasterCache {
    // Swift String equality merges canonically equivalent text, but QR payloads preserve the UTF-8 bytes.
    private struct Key: Hashable {
        let data: Data
        let size: Int
        let dark: Int
        let light: Int
    }

    private let limit = 8
    private var order: [Key] = []
    private var images: [Key: CGImage] = [:]

    func image(for data: Data, size: Int, dark: Int, light: Int) -> CGImage? {
        let key = Key(data: data, size: size, dark: dark, light: light)
        return images[key]
    }

    func insert(_ image: CGImage, for data: Data, size: Int, dark: Int, light: Int) {
        let key = Key(data: data, size: size, dark: dark, light: light)
        if let idx = order.firstIndex(of: key) { order.remove(at: idx) }
        images[key] = image
        order.append(key)
        while order.count > limit {
            images[order.removeFirst()] = nil
        }
    }
}

// MARK: - Image & Pixel Bridge Bindings

extension CouchCanvasEngine {
    // MARK: Images (drawImage, toDataURL, QR codes, loadImage)

    func installImageBindings(into jsCtx: JSContext) {
        CouchFastFunction.define(jsCtx, "__CK_C_DRAW_IMG") { [weak self] args in
            guard let dstId = args.int(0), let srcId = args.int(1), let sx = args.double(2), let sy = args.double(3), let sw = args.double(4), let sh = args.double(5), let dx = args.double(6), let dy = args.double(7), let dw = args.double(8), let dh = args.double(9) else { return }
            guard let self = self else { return }
            self.drawBatchCounters.directCrossings &+= 1
            self.applyDrawImage(dstId, srcId, sx, sy, sw, sh, dx, dy, dw, dh, sizing: args.int(10) ?? 9)
        }

        // canvas.toDataURL(type, quality): PNG by default, JPEG for "image/jpeg" (flattened onto opaque black, as
        // browsers do). Unknown types fall back to PNG; an empty canvas returns "data:,".
        let toDataURLFn: @convention(block) (Int, String, Double) -> String = { [weak self] id, type, quality in
            self?.encodeDataURL(canvasId: id, type: type, quality: quality) ?? "data:,"
        }
        jsCtx.setObject(toDataURLFn, forKeyedSubscript: "__CK_C_TO_DATA_URL" as NSString)

        let ciContext = CIContext(options: [.useSoftwareRenderer: false])
        let qrCache = CouchQRRasterCache()
        // Pack dark/light RGB as 24-bit ints (7 args instead of 11); the 11-arg @convention(block)
        // zeroed the 11th parameter (lb) under JSC, turning ivory/white QR backgrounds neon yellow.
        let drawQRFn: @convention(block) (Int, String, Double, Double, Double, Int, Int) -> Bool = {
            [weak self] id, text, x, y, size, darkRGB, lightRGB in
            self?.drawQRCode(
                canvasId: id, text: text, x: x, y: y, size: size,
                darkRGB: darkRGB, lightRGB: lightRGB, ciContext: ciContext, qrCache: qrCache
            ) ?? false
        }
        jsCtx.setObject(drawQRFn, forKeyedSubscript: "__CK_C_DRAW_QR" as NSString)

        // (dataUrl, raw): raw skips colorspace conversion (WebGL's UNPACK_COLORSPACE_CONVERSION_WEBGL = NONE).
        let loadImageFn: @convention(block) (String, Bool) -> [Int] = { [weak self] dataUrl, raw in
            self?.loadImageFromDataURL(dataUrl, raw: raw) ?? []
        }
        jsCtx.setObject(loadImageFn, forKeyedSubscript: "__CK_C_LOAD_IMAGE" as NSString)

        // (bytes, raw): decodes PNG/JPEG/HEIC bytes from a TypedArray or ArrayBuffer without base64 overhead.
        let loadImageBytesFn: @convention(block) (JSValue, Bool) -> [Int] = { [weak self, weak jsCtx] arrVal, raw in
            guard let self, let ctxRef = jsCtx?.jsGlobalContextRef else { return [] }
            return self.loadImageBytes(ctxRef: ctxRef, arrVal: arrVal, raw: raw)
        }
        jsCtx.setObject(loadImageBytesFn, forKeyedSubscript: "__CK_C_LOAD_IMAGE_BYTES" as NSString)
    }

    private func encodeDataURL(canvasId id: Int, type: String, quality: Double) -> String {
        guard let cv = canvas(for: id), let image = cv.copyCurrentImage() else { return "data:," }
        let isJPEG = type.lowercased() == "image/jpeg"
        let output = NSMutableData()
        let uti = (isJPEG ? "public.jpeg" : "public.png") as CFString
        guard let dest = CGImageDestinationCreateWithData(output as CFMutableData, uti, 1, nil) else { return "data:," }
        if isJPEG {
            let w = image.width, h = image.height
            guard let flat = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                       space: CouchBitmapCanvas.colorSpace,
                                       bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return "data:," }
            flat.setFillColor(red: 0, green: 0, blue: 0, alpha: 1)
            flat.fill(CGRect(x: 0, y: 0, width: w, height: h))
            flat.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
            guard let opaque = flat.makeImage() else { return "data:," }
            let q = (quality >= 0 && quality <= 1) ? quality : 0.92
            let props = [kCGImageDestinationLossyCompressionQuality: q] as CFDictionary
            CGImageDestinationAddImage(dest, opaque, props)
        } else {
            CGImageDestinationAddImage(dest, image, nil)
        }
        guard CGImageDestinationFinalize(dest) else { return "data:," }
        let mime = isJPEG ? "image/jpeg" : "image/png"
        return "data:\(mime);base64," + (output as Data).base64EncodedString()
    }

    private func drawQRCode(
        canvasId id: Int,
        text: String,
        x: Double,
        y: Double,
        size: Double,
        darkRGB: Int,
        lightRGB: Int,
        ciContext: CIContext,
        qrCache: CouchQRRasterCache
    ) -> Bool {
        return measureRaster {
            let dr = (darkRGB >> 16) & 0xFF
            let dg = (darkRGB >> 8) & 0xFF
            let db = darkRGB & 0xFF
            let lr = (lightRGB >> 16) & 0xFF
            let lg = (lightRGB >> 8) & 0xFF
            let lb = lightRGB & 0xFF
            guard let cv = self.canvas(for: id), cv.recorder == nil, cv.state.canUseCGTransform, let c = cv.ctx,
                  !text.isEmpty, CouchBitmapCanvas.isCGCoord(x), CouchBitmapCanvas.isCGCoord(y),
                  CouchBitmapCanvas.isCGCoord(size), size > 0,
                  let data = text.data(using: .utf8) else { return false }
            let cacheSize = Int(exactly: size.rounded())
            let cgImg: CGImage
            if let cacheSize, let cached = qrCache.image(for: data, size: cacheSize, dark: darkRGB, light: lightRGB) {
                self.qrCacheHitCount &+= 1
                cgImg = cached
            } else {
                guard let qrFilter = CIFilter(name: "CIQRCodeGenerator") else { return false }
                qrFilter.setValue(data, forKey: "inputMessage")
                qrFilter.setValue("M", forKey: "inputCorrectionLevel")
                guard let rawQR = qrFilter.outputImage else { return false }

                let colored: CIImage
                if let falseColor = CIFilter(name: "CIFalseColor") {
                    falseColor.setValue(rawQR, forKey: kCIInputImageKey)
                    falseColor.setValue(CIColor(red: CGFloat(dr) / 255.0, green: CGFloat(dg) / 255.0, blue: CGFloat(db) / 255.0), forKey: "inputColor0")
                    falseColor.setValue(CIColor(red: CGFloat(lr) / 255.0, green: CGFloat(lg) / 255.0, blue: CGFloat(lb) / 255.0), forKey: "inputColor1")
                    colored = falseColor.outputImage ?? rawQR
                } else {
                    colored = rawQR
                }

                guard let fresh = ciContext.createCGImage(colored, from: colored.extent) else { return false }
                if let cacheSize {
                    qrCache.insert(fresh, for: data, size: cacheSize, dark: darkRGB, light: lightRGB)
                }
                cgImg = fresh
            }
            cv.syncCGPaintIfNeeded()
            cv.ensureBackSynced()
            c.saveGState()
            c.interpolationQuality = .none
            c.setAllowsAntialiasing(false)
            c.setShouldAntialias(false)
            // Draw quiet-zone background + crisp pixel-exact QR modules
            let pad = max(4.0, (size * 0.08).rounded())
            c.setFillColor(red: CGFloat(lr) / 255.0, green: CGFloat(lg) / 255.0, blue: CGFloat(lb) / 255.0, alpha: 1.0)
            c.fill(CGRect(x: x, y: y, width: size, height: size))
            let inner = size - pad * 2.0
            c.translateBy(x: CGFloat(x + pad), y: CGFloat(y + pad + inner))
            c.scaleBy(x: 1, y: -1)
            c.draw(cgImg, in: CGRect(x: 0, y: 0, width: inner, height: inner))
            c.restoreGState()
            c.setAllowsAntialiasing(cv.state.smooth)
            c.setShouldAntialias(cv.state.smooth)
            cv.markDirty()
            return true
        }
    }

    private func loadImageBytes(ctxRef: JSGlobalContextRef, arrVal: JSValue, raw: Bool) -> [Int] {
        guard canAllocateOffscreenCanvas() else { return [] }
        if let src = CouchTypedArrayBytes(ctxRef, arrVal.jsValueRef) {
            guard src.byteCount > 0, src.byteCount <= CouchCanvasEngine.maxEncodedImageBytes else { return [] }
            return loadImageFromData(
                Data(bytes: src.base, count: src.byteCount),
                raw: raw,
                maxDimension: CouchBitmapCanvas.maxDimension
            )
        }
        if JSValueGetTypedArrayType(ctxRef, arrVal.jsValueRef, nil) == kJSTypedArrayTypeArrayBuffer,
           let obj = JSValueToObject(ctxRef, arrVal.jsValueRef, nil) {
            let len = JSObjectGetArrayBufferByteLength(ctxRef, obj, nil)
            guard len > 0, len <= CouchCanvasEngine.maxEncodedImageBytes,
                  let ptr = JSObjectGetArrayBufferBytesPtr(ctxRef, obj, nil) else { return [] }
            return loadImageFromData(
                Data(bytes: ptr, count: len),
                raw: raw,
                maxDimension: CouchBitmapCanvas.maxDimension
            )
        }
        return []
    }

    // MARK: Pixels (putImageData / getImageData)

    func installPixelBindings(into jsCtx: JSContext) {
        // Zero-copy raw typed-array pointer transfer for putImageData (supports 3-arg and 7-arg dirty-rect!)
        // Any typed array is read as bytes, without assuming 4-byte alignment. Rect arguments are clamped to the
        // Int32 range the shim sends, so the clipping arithmetic below cannot overflow.
        let putImgFn: @convention(block) (Int, JSValue, Int, Int, Int, Int, Int, Int, Int, Int) -> Void = {
            [weak self, weak jsCtx] id, arrVal, sw0, sh0, dx0, dy0, dirtyX, dirtyY, dirtyW, dirtyH in
            guard let self, let ctxRef = jsCtx?.jsGlobalContextRef else { return }
            self.putImageData(
                canvasId: id, ctxRef: ctxRef, arrVal: arrVal,
                sw0: sw0, sh0: sh0, dx0: dx0, dy0: dy0,
                dirtyX: dirtyX, dirtyY: dirtyY, dirtyW: dirtyW, dirtyH: dirtyH
            )
        }
        jsCtx.setObject(putImgFn, forKeyedSubscript: "__CK_C_PUT_IMG" as NSString)

        // Zero-copy raw typed-array pointer transfer for getImageData (unpremultiplies RGBA unless `premultiplied`,
        // which hands back the stored premultiplied texels exactly, as WebGL's UNPACK_PREMULTIPLY_ALPHA wants).
        // Any typed array is written as bytes, without assuming 4-byte alignment; rect arguments are clamped as
        // in putImageData.
        // Returns true when the whole rect lay inside the canvas and the array held it.
        let getImgFn: @convention(block) (Int, JSValue, Int, Int, Int, Int, Bool) -> Bool = {
            [weak self, weak jsCtx] id, arrVal, sxArg, syArg, wArg, hArg, premultiplied in
            guard let self else { return false }
            return self.getImageData(
                canvasId: id, jsCtx: jsCtx, arrVal: arrVal,
                sxArg: sxArg, syArg: syArg, wArg: wArg, hArg: hArg, premultiplied: premultiplied
            )
        }
        jsCtx.setObject(getImgFn, forKeyedSubscript: "__CK_C_GET_IMG" as NSString)

        let setDevOverlayFn: @convention(block) (Int) -> Void = { [weak self] id in
            self?.setDevOverlayCanvas(id)
        }
        jsCtx.setObject(setDevOverlayFn, forKeyedSubscript: "__CK_C_SET_DEV_OVERLAY" as NSString)
    }

    private func putImageData(
        canvasId id: Int,
        ctxRef: JSGlobalContextRef,
        arrVal: JSValue,
        sw0: Int,
        sh0: Int,
        dx0: Int,
        dy0: Int,
        dirtyX: Int,
        dirtyY: Int,
        dirtyW: Int,
        dirtyH: Int
    ) {
        guard let cv = stateCanvas(for: id),
              cv.recorder == nil,
              let dst32 = cv.pixels32,
              let src = CouchTypedArrayBytes(ctxRef, arrVal.jsValueRef) else { return }
        let srcLen = src.byteCount
        let cw = cv.width, ch = cv.height
        let sw = Self.clampRectArg(sw0), sh = Self.clampRectArg(sh0)
        let dx = Self.clampRectArg(dx0), dy = Self.clampRectArg(dy0)
        guard sw > 0, sh > 0, cw > 0, ch > 0 else { return }
        var dX = Self.clampRectArg(dirtyX), dY = Self.clampRectArg(dirtyY)
        var dW = Self.clampRectArg(dirtyW), dH = Self.clampRectArg(dirtyH)
        if dW < 0 { dX += dW; dW = -dW }
        if dH < 0 { dY += dH; dH = -dH }
        let maxPx = srcLen >> 2
        let maxRows = min(sh, maxPx / sw)
        let syStart = max(0, max(dY, -dy))
        let syEnd = min(maxRows, min(dY + dH, ch - dy))
        let sxStart = max(0, max(dX, -dx))
        let sxEnd = min(sw, min(dX + dW, cw - dx))
        guard syStart < syEnd, sxStart < sxEnd else { return }
        let full = dx + sxStart == 0 && dy + syStart == 0 && dx + sxEnd == cw && dy + syEnd == ch
        let route = discovery?.session(self) ?? resident
        // A put alone never needs a texture: the canvas is tracked and admitted at its first draw use.
        let attached = route?.track(cv) == true
        // Seal earlier samples before mutating the CPU storage used for upload.
        guard route == nil || acquireCPU(id, overwrite: true) else { return }
        if attached { route?.preparePixelUpload(id, full: full) }
        if attached, route?.isDeferred(id) == true { discovery?.deferPut() }
        else { discovery?.record(.putImageData, accepted: attached) }
        discovery?.recordTerminalCPU(.putImageData)
        measureRaster {
            if full {
                cv.needsSyncFromFront = false
            } else {
                cv.ensureBackSynced()
            }
            let count = sxEnd - sxStart
            for sy in syStart..<syEnd {
                let sRow = UnsafeRawPointer(src.base) + (sy * sw + sxStart) * 4
                let dRow = dst32 + (dy + sy) * cw + (dx + sxStart)
                for i in 0..<count {
                    let px = sRow.loadUnaligned(fromByteOffset: i * 4, as: UInt32.self)
                    let a = Int(px >> 24)
                    if a == 255 {
                        dRow[i] = px
                    } else if a == 0 {
                        dRow[i] = 0
                    } else {
                        let r = Int(px & 0xFF)
                        let g = Int((px >> 8) & 0xFF)
                        let b = Int((px >> 16) & 0xFF)
                        let pr = UInt32((r * a + 127) / 255)
                        let pg = UInt32((g * a + 127) / 255)
                        let pb = UInt32((b * a + 127) / 255)
                        dRow[i] = pr | (pg << 8) | (pb << 16) | (UInt32(a) << 24)
                    }
                }
            }
            cv.markPixelWrite(x: dx + sxStart, y: dy + syStart, w: sxEnd - sxStart, h: syEnd - syStart)
        }
    }

    private func getImageData(
        canvasId id: Int,
        jsCtx: JSContext?,
        arrVal: JSValue,
        sxArg: Int,
        syArg: Int,
        wArg: Int,
        hArg: Int,
        premultiplied: Bool
    ) -> Bool {
        guard let cv = canvas(for: id),
              let ctxRef = jsCtx?.jsGlobalContextRef,
              let dst = CouchTypedArrayBytes(ctxRef, arrVal.jsValueRef) else { return false }
        let sx0 = Self.clampRectArg(sxArg), sy0 = Self.clampRectArg(syArg)
        let w = Self.clampRectArg(wArg), h = Self.clampRectArg(hArg)
        return cv.withReadPixels32 { src32 -> Bool in
            guard let src32 = src32 else { return false }
            let dstLen = dst.byteCount
            let cw = cv.width, ch = cv.height
            guard w > 0, h > 0, cw > 0, ch > 0 else { return false }
            let maxPx = dstLen >> 2
            let maxRows = min(h, maxPx / w)
            let yStart = max(0, -sy0)
            let yEnd = min(maxRows, ch - sy0)
            let xStart = max(0, -sx0)
            let xEnd = min(w, cw - sx0)
            guard yStart < yEnd, xStart < xEnd else { return false }
            let count = xEnd - xStart
            for y in yStart..<yEnd {
                let sRow = src32 + (sy0 + y) * cw + (sx0 + xStart)
                let dRow = dst.base + (y * w + xStart) * 4
                if premultiplied {
                    dRow.copyMemory(from: sRow, byteCount: count * 4)
                    continue
                }
                for i in 0..<count {
                    let px = sRow[i]
                    let a = Int(px >> 24)
                    if a == 255 {
                        dRow.storeBytes(of: px, toByteOffset: i * 4, as: UInt32.self)
                    } else if a == 0 {
                        dRow.storeBytes(of: 0, toByteOffset: i * 4, as: UInt32.self)
                    } else {
                        // Round to nearest, as the WebGL upload path (CouchGLPixels.c) does.
                        let r = min(255, (Int(px & 0xFF) * 255 + a / 2) / a)
                        let g = min(255, (Int((px >> 8) & 0xFF) * 255 + a / 2) / a)
                        let b = min(255, (Int((px >> 16) & 0xFF) * 255 + a / 2) / a)
                        dRow.storeBytes(of: UInt32(r) | (UInt32(g) << 8) | (UInt32(b) << 16) | (UInt32(a) << 24),
                                        toByteOffset: i * 4, as: UInt32.self)
                    }
                }
            }
            return yStart == 0 && yEnd == h && xStart == 0 && xEnd == w
        }
    }
}
