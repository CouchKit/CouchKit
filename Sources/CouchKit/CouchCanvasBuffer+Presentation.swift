import Foundation
import CoreGraphics
import IOSurface

// MARK: - Presentation, Swapping, Overlay & Damage Tracking

extension CouchBitmapCanvas {
    // CG gstate stacks and clips can't be moved to another context, so a frame that ends inside save() or with
    // a clip presents by snapshot. The CTM and the current path are carried across (see carryTransformAndPath).
    private func canSwapSafely(_ c: CGContext) -> Bool {
        return stateStack.isEmpty &&
            !state.clipped &&
            state.canUseCGTransform
    }

    // Games commonly end a frame with a scale transform and a leftover path (canvas keeps the path after
    // fill/stroke). Moves both onto the incoming slot's context so the swap is invisible to the next draw.
    // Both contexts are returned to their base gstate first (the current path is not part of the gstate, so it
    // survives), so the path is read and re-added in device space instead of round-tripping through a large
    // user-space transform, and the incoming CTM is set absolutely rather than corrected relative to whatever
    // it held when it was last active. canSwapSafely guarantees the base save is the only one on `old`.
    private func carryTransformAndPath(from old: CGContext, to new: CGContext) {
        old.restoreGState()
        old.saveGState()
        let path = old.isPathEmpty ? nil : old.path
        new.restoreGState()
        new.saveGState()
        new.beginPath()
        if let path { new.addPath(path) }
        if state.ctm != .identity { new.concatenate(state.ctm) }
    }

    // An immutable snapshot of the current pixels that does not disturb presentation bookkeeping.
    func copyCurrentImage() -> CGImage? {
        guard width > 0, height > 0, let c = ctx else { return nil }
        if !doubleBuffered { return snapshotImage() }
        ensureBackSynced()
        return c.makeImage()
    }

    private func makeZeroCopyImage(for slot: BufferSlot) -> CGImage? {
        guard width > 0, height > 0 else { return nil }
        let retained = Unmanaged.passRetained(slot.box).toOpaque()
        guard let provider = CGDataProvider(
            dataInfo: retained,
            data: slot.box.bytes,
            size: slot.box.byteCount,
            releaseData: releasePixelBufferBox
        ) else {
            Unmanaged<PixelBufferBox>.fromOpaque(retained).release()
            return nil
        }
        return CGImage(
            width: width,
            height: height,
            bitsPerComponent: 8,
            bitsPerPixel: 32,
            bytesPerRow: width * 4,
            space: Self.colorSpace,
            bitmapInfo: Self.bitmapInfo,
            provider: provider,
            decode: nil,
            shouldInterpolate: false,
            intent: .defaultIntent
        )
    }

    // Pick a back slot whose PixelBufferBox is NOT retained by any published CGImage / CoreAnimation frame.
    // Reuses an idle pooled slot in steady state (0 copies, 0 allocations), or allocates a fresh slot if all
    // pooled slots are still held externally so published CGImages are strictly immutable.
    // IOSurface-backed slots must additionally be released by the compositor (IOSurfaceIsInUse == false).
    private func selectWritableBackSlot(excluding frontIdx: Int, touchedSurface: inout Bool) -> Int? {
        var skippedCompositorHeld = false
        for idx in 0..<slots.count where idx != frontIdx {
            if slots[idx].box.surface != nil { touchedSurface = true }
            if slots[idx].box.isInUseByCompositor {
                skippedCompositorHeld = true
                continue
            }
            if isKnownUniquelyReferenced(&slots[idx].box) {
                if skippedCompositorHeld {
                    surfaceWaitCount += 1
                }
                return idx
            }
        }
        if skippedCompositorHeld {
            surfaceWaitCount += 1
        }
        guard let fresh = makeSlot(width: width, height: height) else { return nil }
        if fresh.box.surface != nil { touchedSurface = true }
        if slots.count < 4 {
            slots.append(fresh)
            return slots.count - 1
        }
        // Pool full and every non-front slot is still retained externally: detach one busy slot from the pool
        // (its CGDataProvider keeps its PixelBufferBox alive until released) and install the fresh slot.
        let replaceIdx = (frontIdx + 1) % slots.count
        slots[replaceIdx] = fresh
        return replaceIdx
    }

    // Publishes the active slot as the front buffer (releasing its CPU write lock) and activates a writable back
    // slot (taking its CPU write lock). The back slot lazily syncs from the front on its first partial draw.
    // Returns false (changing nothing) when no writable back slot exists; the caller must then not publish
    // the active buffer, which drawing keeps writing.
    @discardableResult
    private func swapToBackSlot(publishing frontIdx: Int) -> Bool {
        if frontIdx == activeSlot { ensureBackSynced(trackSurfaceLock: true) }  // never publish a buffer still waiting on its sync
        var touchedSurface = slots[frontIdx].box.surface != nil
        let t0 = prefersIOSurface ? mach_absolute_time() : 0
        defer {
            if touchedSurface {
                surfaceWaitTicks &+= mach_absolute_time() &- t0
            }
        }
        guard let nextIdx = selectWritableBackSlot(excluding: frontIdx, touchedSurface: &touchedSurface) else { return false }
        let frontBox = slots[frontIdx].box
        frontBox.unlockCPUWrite()
        presentedSlot = frontIdx
        dirty = false
        for idx in slots.indices where idx != frontIdx { slots[idx].box.syncPending?.formUnion(syncDamage) }
        frontBox.syncPending = CanvasTileMask(width: width, height: height)
        syncDamage.reset()
        activeSlot = nextIdx
        let nextSlot = slots[nextIdx]
        nextSlot.box.lockForCPUWrite()
        bytes = nextSlot.box.bytes
        pixels32 = nextSlot.box.pixels32
        let previousCtx = ctx
        ctx = nextSlot.ctx
        if let previousCtx, previousCtx !== nextSlot.ctx { carryTransformAndPath(from: previousCtx, to: nextSlot.ctx) }
        applyStateToContext(nextSlot.ctx)
        needsSyncFromFront = true
        return true
    }

    // Zero-copy immutable multi-buffered presentation for main display canvas.
    // Returns nil when nothing changed since the previous presentation.
    func presentImage() -> CGImage? {
        return presentImageImpl(countFallback: prefersIOSurface && doubleBuffered)
    }

    private func presentImageImpl(countFallback: Bool) -> CGImage? {
        guard width > 0, height > 0, let c = ctx else { return nil }
        if !dirty && !layerStale { return nil }
        if doubleBuffered && slots.count >= 2 && canSwapSafely(c) {
            let frontIdx = activeSlot
            guard let img = makeZeroCopyImage(for: slots[frontIdx]) else {
                if countFallback { surfaceFallbackCount += 1 }
                ensureBackSynced(trackSurfaceLock: true)
                let img = snapshotImage()
                if img != nil { layerStale = false }
                return img
            }
            // The previous images may be the last owners of the old front; drop them so it can be reused.
            presentedImage = nil
            cachedImage = nil
            if swapToBackSlot(publishing: frontIdx) {
                presentedImage = img
                cachedImage = img
                layerStale = false
                return img
            }
        }
        if countFallback { surfaceFallbackCount += 1 }
        ensureBackSynced(trackSurfaceLock: true)
        let img = snapshotImage()
        presentedSlot = activeSlot
        presentedImage = img
        if img != nil { layerStale = false }
        return img
    }

    // Overlay presentation (a render surface composites the canvas into its own frame; no CALayer): hands
    // `body` the active buffer's pixels and what to upload. The consumer keeps a ring of `overlayRingSize`
    // copies so it never writes one the GPU may still be reading. Every write and clear marks `overlayDamage`;
    // each frame with damage folds it into every copy's pending mask, moves to the next copy and sends that
    // copy's pending tiles. A frame without damage re-draws the current copy and sends nothing. No buffer
    // swap happens; drawing continues in place.
    // `overlayTargets[k]` is copy k's pending damage (nil: needs a full upload). `layerStale` says whether a
    // layer still needs the current pixels published (writes, GL frames, which leave the layer empty);
    // snapshots do not clear it, only a drawable or image presentation does.
    func withOverlayFrame(preferSurface: Bool = false, _ body: (CouchOverlayFrame) -> Bool) -> Bool {
        guard !inOverlayFrame, width > 0, height > 0, let c = ctx, activeSlot < slots.count else { return false }
        inOverlayFrame = true
        defer { inOverlayFrame = false }
        if CouchHUDDiagnostics.enabled { CouchHUDDiagnostics.endFrame() }
        let consumed: Bool
        if preferSurface, doubleBuffered, let viaSurface = withSurfaceFrame(c, body) {
            consumed = viaSurface
        } else {
            consumed = withUploadFrame(body)
            if consumed, preferSurface, prefersIOSurface, doubleBuffered {
                surfaceFallbackCount += 1
            }
        }
        overlayFrameCounted = !consumed  // a refused overlay falls back to the layer within this frame
        return consumed
    }

    // Zero-copy variant: when `preferSurface` is set and the canvas can swap, a frame with damage publishes the
    // active IOSurface slot as the front buffer (drawing continues in a back slot that syncs only the changed
    // tiles) and hands the consumer that surface to sample directly; a frame without damage hands the same
    // surface again. The consumer must hold an IOSurface use count while the GPU reads it, which keeps the
    // slot out of rotation. Frames that cannot swap fall back to the upload path.
    private func withSurfaceFrame(_ c: CGContext, _ body: (CouchOverlayFrame) -> Bool) -> Bool? {
        let damagePixels = overlayDamage.markedPixels, damageTilePixels = overlayDamage.tilePixels
        var front = surfaceFront.flatMap { $0 < slots.count && $0 == presentedSlot && $0 != activeSlot ? $0 : nil }
        if front == nil || !overlayDamage.isEmpty {
            let frontIdx = activeSlot
            guard canSwapSafely(c), slots[frontIdx].box.surface != nil,
                  swapToBackSlot(publishing: frontIdx) else { return nil }
            presentedImage = nil
            cachedImage = nil
            front = frontIdx
            surfaceFront = frontIdx
            overlayDamage.reset()
        }
        guard let frontIdx = front, let surface = slots[frontIdx].box.surface else { return nil }
        let box = slots[frontIdx].box
        let consumed = body(CouchOverlayFrame(bytes: UnsafePointer(box.bytes), width: width, height: height,
                                              rowBytes: width * 4, changed: [], reallocate: false,
                                              isBlank: box.tiles.isEmpty, target: 0, damagePixels: damagePixels,
                                              damageTilePixels: damageTilePixels, surface: surface))
        // The upload ring did not see these changes.
        overlayTargets = Array(repeating: nil, count: Self.overlayRingSize)
        if consumed {
            layerStale = true
        } else {
            if layerStale { dirty = true }
            surfaceFront = nil
        }
        return consumed
    }

    private func withUploadFrame(_ body: (CouchOverlayFrame) -> Bool) -> Bool {
        surfaceFront = nil
        ensureBackSynced(trackSurfaceLock: true)
        let box = slots[activeSlot].box
        let ring = Self.overlayRingSize
        if overlayTargets.count != ring { overlayTargets = Array(repeating: nil, count: ring); overlayCurrent = 0 }
        var target = overlayCurrent
        let damagePixels = overlayDamage.markedPixels, damageTilePixels = overlayDamage.tilePixels
        if !overlayDamage.isEmpty || overlayTargets[target] == nil {
            for k in 0..<ring { overlayTargets[k]?.formUnion(overlayDamage) }
            overlayDamage.reset()
            target = (overlayCurrent + 1) % ring
        }
        let pending = overlayTargets[target]
        // Writes during `body` land in overlayDamage for the next frame; a resize empties overlayTargets.
        let consumed = body(CouchOverlayFrame(bytes: UnsafePointer(box.bytes), width: width, height: height,
                                              rowBytes: width * 4, changed: pending?.rects() ?? [],
                                              reallocate: pending == nil, isBlank: box.tiles.isEmpty,
                                              target: target, damagePixels: damagePixels,
                                              damageTilePixels: damageTilePixels, surface: nil))
        guard overlayTargets.count == ring else { return consumed }
        if consumed {
            overlayTargets[target] = CanvasTileMask(width: width, height: height)
            overlayCurrent = target
            layerStale = true
        } else {
            // The caller shows this frame as a layer (which swaps buffers); resend everything next time.
            if layerStale { dirty = true }
            overlayTargets = Array(repeating: nil, count: ring)
        }
        return consumed
    }

    // Zero-copy presentation for CALayer.contents: returns the front IOSurface itself (no CGImage, no pixel copy)
    // when the active slot is IOSurface-backed and can swap; otherwise falls back to presentImage()'s CGImage.
    // The surface is recycled only after CoreAnimation stops using it (IOSurfaceIsInUse); callers that keep the
    // surface outside CALayer must IOSurfaceIncrementUseCount it themselves.
    func presentDrawable() -> Any? {
        guard width > 0, height > 0, let c = ctx else { return nil }
        // A frame whose overlay was refused presents here too; count it once.
        if CouchHUDDiagnostics.enabled, !overlayFrameCounted { CouchHUDDiagnostics.endFrame() }
        overlayFrameCounted = false
        if !dirty && !layerStale { return nil }
        if doubleBuffered && slots.count >= 2 && canSwapSafely(c),
           let surface = slots[activeSlot].box.surface, swapToBackSlot(publishing: activeSlot) {
            presentedImage = nil
            cachedImage = nil
            layerStale = false
            return surface
        }
        if prefersIOSurface && doubleBuffered {
            surfaceFallbackCount += 1
        }
        return presentImageImpl(countFallback: false)
    }

    func snapshotImage() -> CGImage? {
        guard width > 0, height > 0, let c = ctx else { return nil }
        if !dirty, let img = cachedImage ?? presentedImage { return img }
        ensureBackSynced()
        let img = c.makeImage()
        cachedImage = img
        dirty = false
        return img
    }

    func markPixelWrite(x: Int, y: Int, w: Int, h: Int) {
        guard residentDamage != nil else { markDirty(); return }
        if activeSlot < slots.count { slots[activeSlot].box.tiles.mark(x0: x, y0: y, x1: x + w, y1: y + h) }
        noteDamage(x0: x, y0: y, x1: x + w, y1: y + h)
        presentationChanged()
    }

    // A write whose extent isn't tracked: every tile may now hold pixels.
    @inline(__always)
    func markDirty(file: StaticString = #fileID, line: UInt = #line) {
        if activeSlot < slots.count { slots[activeSlot].box.tiles.markAll() }
        markPresentationDirty(file: file, line: line)  // damage: everything
    }

    // A write confined to `device` (top-left pixel space), widened for antialiasing and the current shadow.
    @inline(__always)
    func markDirty(device: CGRect, file: StaticString = #fileID, line: UInt = #line) {
        if activeSlot < slots.count {
            var r = device.insetBy(dx: -2, dy: -2)
            if state.shadowActive {
                let reach = CGFloat(Self.clampedShadowBlur(state.shadowBlur) * 2 + 2)
                let ox = CGFloat(Self.clampedShadowOffset(state.shadowOffsetX))
                let oy = CGFloat(Self.clampedShadowOffset(state.shadowOffsetY))
                r = r.union(r.offsetBy(dx: ox, dy: oy)
                    .insetBy(dx: -reach, dy: -reach))
            }
            slots[activeSlot].box.tiles.mark(r)
            // Unbounded composites (copy, source-in, ...) also clear everything outside the source.
            if state.composite.isUnbounded { noteDamageAll(file: file, line: line, kind: "unbounded") } else { noteDamage(r, file: file, line: line) }
            presentationChanged()
        } else {
            markPresentationDirty(file: file, line: line)
        }
    }

    // A change of unknown extent (the tile mask is still a valid over-approximation, e.g. pixels only moved
    // toward transparent): every pixel counts as changed for an overlay consumer.
    @inline(__always)
    func markPresentationDirty(file: StaticString = #fileID, line: UInt = #line) {
        noteDamageAll(file: file, line: line, kind: "all")
        presentationChanged()
    }

    @inline(__always)
    func noteDamage(x0: Int, y0: Int, x1: Int, y1: Int, file: StaticString = #fileID, line: UInt = #line) {
        residentDamage?(CGRect(x: x0, y: y0, width: x1 - x0, height: y1 - y0))
        let was = !CouchHUDDiagnostics.enabled || syncDamage.isFull
        overlayDamage.mark(x0: x0, y0: y0, x1: x1, y1: y1)
        syncDamage.mark(x0: x0, y0: y0, x1: x1, y1: y1)
        noteFullDamageIfNew(was, file, line, "rect")
    }

    @inline(__always)
    func noteDamage(_ r: CGRect, file: StaticString = #fileID, line: UInt = #line) {
        residentDamage?(r)
        let was = !CouchHUDDiagnostics.enabled || syncDamage.isFull
        overlayDamage.mark(r)
        syncDamage.mark(r)
        noteFullDamageIfNew(was, file, line, "rect")
    }

    @inline(__always)
    func noteDamageAll(file: StaticString = #fileID, line: UInt = #line, kind: StaticString = "all") {
        residentDamage?(nil)
        let was = !CouchHUDDiagnostics.enabled || syncDamage.isFull
        overlayDamage.markAll()
        syncDamage.markAll()
        noteFullDamageIfNew(was, file, line, kind)
    }

    @inline(__always)
    func noteDamage(union m: CanvasTileMask, file: StaticString = #fileID, line: UInt = #line) {
        residentDamage?(nil)
        let was = !CouchHUDDiagnostics.enabled || syncDamage.isFull
        overlayDamage.formUnion(m)
        syncDamage.formUnion(m)
        noteFullDamageIfNew(was, file, line, "union")
    }

    @inline(__always)
    private func noteFullDamageIfNew(_ was: Bool, _ file: StaticString, _ line: UInt, _ kind: StaticString) {
        if !was, doubleBuffered, syncDamage.isFull {
            CouchHUDDiagnostics.noteFullDamage("\(kind) \(file):\(line)")
        }
    }

    // Callers that changed pixels note the damage first.
    @inline(__always)
    func presentationChanged() {
        dirty = true
        layerStale = true
        cachedImage = nil
    }
}
