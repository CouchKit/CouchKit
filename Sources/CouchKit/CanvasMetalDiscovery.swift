import Foundation
import JavaScriptCore
import Metal
import QuartzCore

/// Configuration for GPU-first resident Metal Canvas2D rendering.
/// The standard tvOS host prefers Metal unless its surface composites the CPU overlay.
public struct CouchMetalCanvasConfig: Sendable, Equatable {
    public var enabled: Bool
    /// Hard byte budget for resident Metal textures when `adaptiveBudget` is false, or initial budget when true.
    public var textureBudgetBytes: Int
    /// When true, adapts the texture budget at frame boundaries using system memory headroom (`os_proc_available_memory` on tvOS).
    public var adaptiveBudget: Bool
    /// Upper bound on total resident texture bytes when `adaptiveBudget` is true.
    public var adaptiveCeilingBytes: Int
    /// System memory headroom reserved for the JS heap, staging, and app when `adaptiveBudget` is true.
    public var adaptiveReserveBytes: Int
    /// Maximum number of whole offscreen sprite textures cached concurrently.
    public var maxCachedSources: Int

    /// Internal immutable renderer options (kept out of the public API surface).
    var rendererOptions: MetalRendererOptions

    public init(
        enabled: Bool = true,
        textureBudgetBytes: Int = 32 * 1024 * 1024,
        adaptiveBudget: Bool = true,
        adaptiveCeilingBytes: Int = 80 * 1024 * 1024,
        adaptiveReserveBytes: Int = 256 * 1024 * 1024,
        maxCachedSources: Int = 64
    ) {
        self.enabled = enabled
        self.textureBudgetBytes = textureBudgetBytes
        self.adaptiveBudget = adaptiveBudget
        self.adaptiveCeilingBytes = adaptiveCeilingBytes
        self.adaptiveReserveBytes = adaptiveReserveBytes
        self.maxCachedSources = maxCachedSources
        self.rendererOptions = .standard
    }

    init(
        enabled: Bool = true,
        textureBudgetBytes: Int = 32 * 1024 * 1024,
        adaptiveBudget: Bool = true,
        adaptiveCeilingBytes: Int = 80 * 1024 * 1024,
        adaptiveReserveBytes: Int = 256 * 1024 * 1024,
        maxCachedSources: Int = 64,
        rendererOptions: MetalRendererOptions
    ) {
        self.enabled = enabled
        self.textureBudgetBytes = textureBudgetBytes
        self.adaptiveBudget = adaptiveBudget
        self.adaptiveCeilingBytes = adaptiveCeilingBytes
        self.adaptiveReserveBytes = adaptiveReserveBytes
        self.maxCachedSources = maxCachedSources
        self.rendererOptions = rendererOptions
    }

    func shouldUseMetal(
        compositesOverlay: Bool,
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) -> Bool {
        enabled && !compositesOverlay && !MetalEnvironment.canvasDisabled(in: environment)
    }

    /// Returns a copy configured for a standard frame-loop host (`CouchGameViewController`).
    func forStandardHost() -> CouchMetalCanvasConfig {
        var resolved = self
        resolved.rendererOptions = rendererOptions.forStandardHost()
        return resolved
    }

    public static let disabled = CouchMetalCanvasConfig(enabled: false)
    public static let enabledDefault = CouchMetalCanvasConfig(enabled: true)
}

public enum CouchMetalCanvasError: Error, LocalizedError, Equatable, Sendable {
    case deviceUnavailable
    case alreadyConfigured
    case presenterUnavailable

    public var errorDescription: String? {
        switch self {
        case .deviceUnavailable: return "No Metal device is available for resident Canvas2D."
        case .alreadyConfigured: return "Resident Metal Canvas2D is already configured on this engine."
        case .presenterUnavailable: return "Resident Metal presenter could not be initialized."
        }
    }
}

/// Observable activation and counters for the resident Metal Canvas2D renderer.
public struct CouchMetalCanvasTelemetry: Equatable, Sendable {
    public var configured: Bool
    public var active: Bool
    public var degraded: Bool
    public var deviceName: String?
    public var routedFillRects: Int
    public var routedDrawImages: Int
    public var routedTotal: Int
    public var fallbackTotal: Int
    public var terminalCPUTotal: Int
    public var residentReadbacks: Int
    public var residentWaits: Int
    public var residentUploads: Int
    public var residentUploadBytes: Int
    public var residentTextureBytes: Int
    public var peakTextureBytes: Int
    public var submittedBatches: Int
    public var encodedPresentations: Int
    public var missedPresentations: Int
    public var drawCalls: Int
    public var instancedDraws: Int
    public var instancedSprites: Int
    public var attachments: Int
    public var returnsToCPU: Int

    public init(
        configured: Bool = false,
        active: Bool = false,
        degraded: Bool = false,
        deviceName: String? = nil,
        routedFillRects: Int = 0,
        routedDrawImages: Int = 0,
        routedTotal: Int = 0,
        fallbackTotal: Int = 0,
        terminalCPUTotal: Int = 0,
        residentReadbacks: Int = 0,
        residentWaits: Int = 0,
        residentUploads: Int = 0,
        residentUploadBytes: Int = 0,
        residentTextureBytes: Int = 0,
        peakTextureBytes: Int = 0,
        submittedBatches: Int = 0,
        encodedPresentations: Int = 0,
        missedPresentations: Int = 0,
        drawCalls: Int = 0,
        instancedDraws: Int = 0,
        instancedSprites: Int = 0,
        attachments: Int = 0,
        returnsToCPU: Int = 0
    ) {
        self.configured = configured
        self.active = active
        self.degraded = degraded
        self.deviceName = deviceName
        self.routedFillRects = routedFillRects
        self.routedDrawImages = routedDrawImages
        self.routedTotal = routedTotal
        self.fallbackTotal = fallbackTotal
        self.terminalCPUTotal = terminalCPUTotal
        self.residentReadbacks = residentReadbacks
        self.residentWaits = residentWaits
        self.residentUploads = residentUploads
        self.residentUploadBytes = residentUploadBytes
        self.residentTextureBytes = residentTextureBytes
        self.peakTextureBytes = peakTextureBytes
        self.submittedBatches = submittedBatches
        self.encodedPresentations = encodedPresentations
        self.missedPresentations = missedPresentations
        self.drawCalls = drawCalls
        self.instancedDraws = instancedDraws
        self.instancedSprites = instancedSprites
        self.attachments = attachments
        self.returnsToCPU = returnsToCPU
    }

    /// `CouchKit.perf()` fields published when Metal Canvas2D is configured. Empty when not configured.
    public var perfFields: [String: Double] {
        guard configured else { return [:] }
        return [
            "metalCanvasActive": active ? 1.0 : 0.0,
            "metalRoutedDraws": Double(routedTotal),
            "metalFallbacks": Double(fallbackTotal),
            "metalReadbacks": Double(residentReadbacks),
            "metalWaits": Double(residentWaits),
            "metalTextureMB": Double(residentTextureBytes) / 1_048_576.0,
        ]
    }
}

/// Internal router. Each entry counts one immediate bridge operation, excluding recording.
final class CanvasMetalDiscovery {
    enum Draw: String {
        case fillRect, drawImage, clearRect, strokeRect, fill, stroke, fillText, strokeText, putImageData, drawList
    }
    enum Rejection: String {
        case cpuOperation, storage, destination, cacheLimit, transform, clip, shadow, alpha
        case alias, paint, filter, blend, cropOrScale, fractional, fractionalSource, boundsOrCapacity
        case textSqueeze, textGlyphs, textInk, textWork, textVerify, textCalibration
        case textOverlapMany, textOverlapAmbiguous, textOverlapUnresolved, textOverlapEdge
    }

    let device: MTLDevice
    let budget: CanvasTextureBudget
    let options: MetalRendererOptions
    var limit: Int { budget.admissionLimit() }
    private(set) var routed: [Draw: Int] = [:], fallback: [Draw: Int] = [:]
    private(set) var reasons: [Rejection: Int] = [:]
    private var onGPU = false
    private(set) var runs = 0, returnsToCPU = 0
    /// Puts absorbed by a canvas that owns no texture. They are CPU writes, not GPU routes or fallbacks.
    private(set) var deferredPuts = 0
    func endFrame() { onGPU = false }
    private(set) var attachments = 0, peakBytes = 0
    private(set) var retiredUploads = 0, retiredReads = 0, retiredWaits = 0
    private(set) var retiredUploadBytes = 0, retiredReadBytes = 0, retiredBlits = 0
    private(set) var retiredSubmitted = 0, retiredEncodedOutputs = 0, retiredMissedOutputs = 0
    private(set) var retiredDrawCalls = 0, retiredInstancedDraws = 0, retiredInstancedSprites = 0

    convenience init(_ device: MTLDevice, limit: Int, options: MetalRendererOptions = .standard) {
        self.init(device, budget: .fixed(limit), options: options)
    }

    init(_ device: MTLDevice, budget: CanvasTextureBudget, options: MetalRendererOptions = .standard) {
        self.device = device
        self.budget = budget
        self.options = options
    }

    /// Runs after a successful frame submission: advances the session frame and, in adaptive mode,
    /// samples headroom, updates the budget limit, and trims excess cold textures.
    func frameBoundary(_ route: ImmediateMetalSession?) {
        guard let route else {
            if budget.isAdaptive {
                budget.boundary(usage: nil, demand: .init())
            }
            return
        }
        peakBytes = max(peakBytes, route.gpu.liveTextureBytes)
        defer { route.advanceFrame() }
        guard budget.isAdaptive else { return }
        let usage = CanvasTextureBudget.Usage(total: route.gpu.liveTextureBytes, baseline: route.gpu.baselineBytes)
        budget.boundary(usage: usage, demand: route.takeDemand())
        let excess = usage.total - budget.limit
        budget.recordTrim(excess > 0 ? route.trim(excess: excess, coldFrames: budget.coldFrames) : .init())
    }

    func retired(_ m: ResidentMetalCanvas.Metrics) {
        retiredUploads += m.uploads
        retiredReads += m.readbacks
        retiredUploadBytes += m.uploadBytes
        retiredReadBytes += m.readBytes
        retiredWaits += m.waits
        retiredBlits += m.proxyBytes
        retiredSubmitted += m.submitted
        retiredEncodedOutputs += m.encodedOutputs
        retiredMissedOutputs += m.missedOutputs
        retiredDrawCalls += m.drawCalls
        retiredInstancedDraws += m.instancedDraws
        retiredInstancedSprites += m.instancedSprites
    }

    private(set) var terminalCPU: [Draw: Int] = [:]
    private var deferredFillRejection: Rejection?

    func recordTerminalCPU(_ draw: Draw) {
        terminalCPU[draw, default: 0] += 1
    }

    func commitDeferredFillRejection() {
        guard let why = deferredFillRejection else { return }
        deferredFillRejection = nil
        reject(.fillRect, why)
    }

    func reject(_ draw: Draw, _ why: Rejection = .cpuOperation) {
        if draw == .fillRect { deferredFillRejection = nil }
        if onGPU { returnsToCPU += 1 }
        onGPU = false
        fallback[draw, default: 0] += 1
        reasons[why, default: 0] += 1
    }

    func session(_ engine: CouchCanvasEngine) -> ImmediateMetalSession? {
        if let route = engine.resident {
            return route.failure == nil ? route : nil
        }
        guard let main = engine.stateCanvas(for: engine.mainCanvasId),
            let route = try? ImmediateMetalSession(device: device, main: main, limit: limit, options: options)
        else { return nil }
        route.textureBudget = budget
        attachments += 1
        engine.resident = route
        peakBytes = max(peakBytes, route.gpu.liveTextureBytes)
        return route
    }

    func prepare(
        _ engine: CouchCanvasEngine, _ dst: CouchBitmapCanvas, _ src: CouchBitmapCanvas?,
        _ x: Double, _ y: Double, _ w: Double, _ h: Double, sample: (Double, Double, Double, Double)? = nil
    ) -> ImmediateMetalSession? {
        let draw: Draw = src == nil ? .fillRect : .drawImage
        func fail(_ why: Rejection) -> ImmediateMetalSession? {
            reject(draw, why)
            return nil
        }
        let state = dst.state
        if src === dst || src?.id == engine.mainCanvasId { return fail(.alias) }
        if let src, MetalLighter2x(dst, src, x, y, w, h, sample: sample, outwardCrop: options.lighterRoutes) != nil {
            return attach(engine, dst, src, draw, fullSource: false)
        }
        if options.lighterRoutes, let src, let sample,
           MetalSpriteGeometry.exactLighter(dst, src, x, y, w, h, sample: sample) != nil {
            return attach(engine, dst, src, draw, fullSource: false)
        }
        let t = state.ctm
        if !state.canUseCGTransform || (src == nil && (t.b != 0 || t.c != 0 || t.a <= 0 || t.d <= 0)) { return fail(.transform) }
        if state.clipped || state.hasClipRect {
            guard options.clippedDraws, state.clipped, state.hasClipRect else { return fail(.clip) }
        }
        if state.shadowActive { return fail(.shadow) }
        if !(0...1).contains(state.alpha) { return fail(.alpha) }
        if src == nil && state.fillPaint != nil { return fail(.paint) }
        let clip = state.deviceClip
        let allowQTAlpha = engine.resident.map { $0.options.exactBlending && $0.gpu.canBlendExactly }
            ?? (options.exactBlending && device.supportsFamily(.apple2))
        if let src, let sample, state.filter == nil, state.composite == .sourceOver,
           MetalSpriteGeometry(t, x, y, w, h, sample, dst, src, clip: clip, allowQuarterTurnAlpha: allowQTAlpha) != nil
            // A clip that leaves nothing visible is still a GPU no-op, so the destination is not read back.
            || (clip != nil && MetalSpriteGeometry(t, x, y, w, h, sample, dst, src, allowQuarterTurnAlpha: allowQTAlpha) != nil) {
            return attach(engine, dst, src, draw, fullSource: false)
        }
        if t.b != 0 || t.c != 0 || t.a <= 0 || t.d <= 0 { return fail(.transform) }
        if src == nil, state.clipped {
            guard MetalBackingRect.clipped(
                t, x, y, w, h, clip: (state.clipX0, state.clipY0, state.clipX1, state.clipY1),
                withinWidth: dst.width, height: dst.height) != nil
            else {
                let device = [Double(t.tx) + x * Double(t.a), Double(t.ty) + y * Double(t.d),
                              Double(t.tx) + (x + w) * Double(t.a), Double(t.ty) + (y + h) * Double(t.d)]
                return fail(device.contains { CouchBitmapCanvas.exactInt($0) == nil } ? .fractional : .boundsOrCapacity)
            }
            if ResidentMetalCanvas.Blend(state.composite) == nil { return fail(.blend) }
            if state.filter != nil { return fail(.filter) }
            return attach(engine, dst, nil, draw, fullSource: false)
        }
        let extent: (width: Int, height: Int)
        if clip != nil {
            guard let place = MetalBackingRect.Placement(t, x, y, w, h) else {
                let device = [Double(t.tx) + x * Double(t.a), Double(t.ty) + y * Double(t.d),
                              Double(t.tx) + (x + w) * Double(t.a), Double(t.ty) + (y + h) * Double(t.d)]
                if device.contains(where: { CouchBitmapCanvas.exactInt($0) == nil }) { return fail(.fractional) }
                return fail(.boundsOrCapacity)
            }
            extent = (place.right - place.left, place.bottom - place.top)
        } else {
            guard let rect = MetalBackingRect(t, x, y, w, h, withinWidth: dst.width, height: dst.height) else {
                if [t.tx + x*t.a, t.ty + y*t.d, w*t.a, h*t.d].contains(where: { Int(exactly: $0) == nil }) {
                    if src == nil {
                        deferredFillRejection = .fractional
                        return nil
                    }
                    return fail(.fractional)
                }
                return fail(.boundsOrCapacity)
            }
            extent = (rect.width, rect.height)
        }
        var fullSource = false
        if let src {
            guard let (sx, sy, sw, sh) = sample, sw == Double(extent.width), sh == Double(extent.height),
                  let u = Int(exactly: sx), let v = Int(exactly: sy),
                  ResidentMetalCanvas.Crop(x: u, y: v, width: extent.width, height: extent.height).fits(src.width, src.height)
            else { return fail(.cropOrScale) }
            fullSource = clip == nil && dst.id == engine.mainCanvasId && src.width == dst.width && src.height == dst.height
                && extent.width == src.width && extent.height == src.height && state.alpha == 1
        }
        if ResidentMetalCanvas.Blend(state.composite) == nil {
            return fail(.blend)
        }
        if let filter = state.filter {
            guard fullSource, t.isIdentity, filter.stages.count == 1, case .blur(let radius) = filter.stages[0],
                (0...32).contains(radius)
            else { return fail(.filter) }
        }
        return attach(engine, dst, src, draw, fullSource: fullSource)
    }

    // Resource discovery is independent of how user coordinates map to device pixels.
    private func attach(
        _ engine: CouchCanvasEngine, _ dst: CouchBitmapCanvas, _ src: CouchBitmapCanvas?,
        _ draw: Draw, fullSource: Bool
    ) -> ImmediateMetalSession? {
        func fail(_ why: Rejection) -> ImmediateMetalSession? {
            reject(draw, why)
            return nil
        }
        let state = dst.state
        guard let route = session(engine) else { return fail(.storage) }
        guard route.discover(dst, sampling: false, limit: limit) else {
            return fail(.destination)
        }
        peakBytes = max(peakBytes, route.gpu.liveTextureBytes)
        if let src {
            guard route.discover(src, sampling: true, limit: limit, fullSource: fullSource)
                || (options.sampledWindows && route.windowable(src)) else { return fail(.cacheLimit) }
            peakBytes = max(peakBytes, route.gpu.liveTextureBytes)
            if route.isCached(src.id) && state.filter != nil {
                return fail(.filter)
            }
        }
        return route
    }

    private(set) var residentSpriteDraws = 0

    func residentSprite(_ engine: CouchCanvasEngine, _ dst: CouchBitmapCanvas, _ src: CouchBitmapCanvas,
                        _ sx: Double, _ sy: Double, _ sw: Double, _ sh: Double,
                        _ dx: Double, _ dy: Double, _ dw: Double, _ dh: Double) -> Bool? {
        guard let route = engine.resident, src !== dst, src.id != engine.mainCanvasId,
              dst.state.allowsDirectPixelDraw, dst.state.canUseCGTransform, (0...1).contains(dst.state.alpha),
              dst.state.clipped == dst.state.hasClipRect, !dst.state.clipped || options.clippedDraws else { return nil }
        let alpha = UInt8((255 * dst.state.alpha).rounded())
        let accepted = route.residentSprite(dst, src, sx, sy, sw, sh, dx, dy, dw, dh, alpha: alpha) {
            peakBytes = max(peakBytes, route.gpu.liveTextureBytes)
        }
        if accepted == true { residentSpriteDraws += 1 }
        return accepted
    }

    /// Nil when the draw is not this route's. Otherwise whether it was queued, with its rejection counted.
    func filteredSprite(_ engine: CouchCanvasEngine, _ dst: CouchBitmapCanvas, _ src: CouchBitmapCanvas,
                        _ sx: Double, _ sy: Double, _ sw: Double, _ sh: Double,
                        _ dx: Double, _ dy: Double, _ dw: Double, _ dh: Double) -> Bool? {
        guard options.frostedClippedDraws, dst.state.filter != nil, dst.id == engine.mainCanvasId, src !== dst,
              src.width != dst.width || src.height != dst.height else { return nil }
        func fail(_ why: Rejection) -> Bool {
            reject(.drawImage, why)
            return false
        }
        guard let route = session(engine) else { return fail(.storage) }
        guard route.discover(dst, sampling: false, limit: limit) else { return fail(.destination) }
        guard route.discover(src, sampling: true, limit: limit) else { return fail(.cacheLimit) }
        peakBytes = max(peakBytes, route.gpu.liveTextureBytes)
        let verdict = route.filteredImage(dst, src, sx, sy, sw, sh, dx, dy, dw, dh)
        if let why = verdict.why { return fail(why) }
        record(.drawImage, accepted: verdict.accepted)
        return verdict.accepted
    }

    private(set) var fillStateReuses = 0
    private(set) var fractionalRoutes = 0

    // The integer fast path and generic placement reject a fractional edge. Fuse only for
    // an already resident, opaque source-over fill under an integer rectangle.
    func fractionalMask(_ engine: CouchCanvasEngine, _ dst: CouchBitmapCanvas,
                        _ x: Double, _ y: Double, _ w: Double, _ h: Double) -> Bool {
        let s = dst.state
        guard s.clipped, s.hasClipRect, options.clippedDraws, !options.frostedClippedDraws,
              options.residualSolidDraws, dst.id == engine.mainCanvasId, engine.resident != nil,
              s.canUseCGTransform, !s.shadowActive, s.filter == nil, s.fillPaint == nil,
              s.composite == .sourceOver, s.alpha == 1, s.fillA == 255,
              x.isFinite, y.isFinite, w.isFinite, h.isFinite, w > 0, h > 0 else { return false }
        let t = s.ctm
        guard t.b == 0, t.c == 0, t.a > 0, t.d > 0 else { return false }
        let left = t.tx + x * t.a, top = t.ty + y * t.d
        guard abs(left) <= 1_000_000, abs(top) <= 1_000_000,
              left.rounded(.towardZero) != left || top.rounded(.towardZero) != top,
              let route = attach(engine, dst, nil, .fillRect, fullSource: false),
              route.mask(.fillRect(CGRect(x: x, y: y, width: w, height: h)), on: dst, opaqueSolid: true)
        else { return false }
        record(.fillRect, accepted: true)
        fractionalRoutes += 1
        return true
    }

    private(set) var solidRunRects = 0
    func recordSolidRun(_ count: Int) {
        if !onGPU { runs += 1 }
        onGPU = true
        routed[.fillRect, default: 0] += count
        fillStateReuses += count
        fastFillRects += count
        solidRunRects += count
    }
    private(set) var fastFillRects = 0

    /// Nil hands classification back to the full bridge. Both routes record an attempted fill exactly once.
    func fastFillRect(_ engine: CouchCanvasEngine, _ dst: CouchBitmapCanvas,
                      _ x: Double, _ y: Double, _ w: Double, _ h: Double,
                      cached: ImmediateMetalSession.FillState?, captureState: Bool)
        -> (accepted: Bool, state: ImmediateMetalSession.FillState?)? {
        let clipped = dst.state.clipped
        guard clipped == dst.state.hasClipRect,
              !clipped || (options.clippedDraws && (!options.frostedClippedDraws || dst.id != engine.mainCanvasId))
        else { return nil }

        // Unclipped coverage requires full containment, so an offscreen fill cannot take precedence.
        if let cached {
            guard let coverage = cached.coverage(dst, x, y, w, h) else { return nil }
            let accepted = reuseFillRect(engine, dst, coverage: coverage, state: cached)
            if accepted { fastFillRects += 1 }
            return (accepted, nil)
        }

        let state = dst.state
        guard state.canUseCGTransform, !state.shadowActive, (0...1).contains(state.alpha),
              state.fillPaint == nil, state.filter == nil,
              let blend = ResidentMetalCanvas.Blend(state.composite),
              let coverage = ImmediateMetalSession.FillState.coverage(state.ctm, state.deviceClip, dst, x, y, w, h)
        else { return nil }
        guard let route = attach(engine, dst, nil, .fillRect, fullSource: false) else { return (false, nil) }
        let result = route.fill(dst, coverage: coverage, blend: blend, captureState: captureState)
        record(.fillRect, accepted: result.accepted)
        if result.accepted { fastFillRects += 1 }
        return result
    }

    func fillRect(_ engine: CouchCanvasEngine, _ dst: CouchBitmapCanvas,
                  _ x: Double, _ y: Double, _ w: Double, _ h: Double,
                  cached: ImmediateMetalSession.FillState?, captureState: Bool)
        -> (accepted: Bool, state: ImmediateMetalSession.FillState?) {
        if let cached, let coverage = cached.coverage(dst, x, y, w, h) {
            return (reuseFillRect(engine, dst, coverage: coverage, state: cached), nil)
        }
        // Let discovery classify this rectangle, including fractional or out-of-bounds rejections.
        guard let route = prepare(engine, dst, nil, x, y, w, h) else { return (false, nil) }
        let result = route.fill(dst.id, x, y, w, h, captureState: captureState)
        record(.fillRect, accepted: result.accepted)
        return result
    }

    private(set) var unalignedClippedFills = 0

    func unalignedClippedFill(_ engine: CouchCanvasEngine, _ dst: CouchBitmapCanvas,
                              _ x: Double, _ y: Double, _ w: Double, _ h: Double) -> Bool {
        let s = dst.state
        guard let clip = s.deviceClip, !s.smooth, s.allowsDirectPixelDraw, s.fillPaint == nil,
              (0...1).contains(s.alpha), Double(s.fillA) * s.alpha < 255,
              s.sx > 0, s.sy > 0, w > 0, h > 0 else { return false }
        let edges = [s.tx + x * s.sx, s.ty + y * s.sy, s.tx + (x + w) * s.sx, s.ty + (y + h) * s.sy]
        guard edges.allSatisfy({ abs($0) <= 1_000_000 }),
              edges.contains(where: { $0.rounded(.towardZero) != $0 }),
              let route = session(engine), route.discover(dst, sampling: false, limit: limit),
              route.unalignedClippedFill(dst, CGRect(x: x, y: y, width: w, height: h), clip: clip)
        else { return false }
        unalignedClippedFills += 1
        record(.fillRect, accepted: true)
        return true
    }

    private func reuseFillRect(_ engine: CouchCanvasEngine, _ dst: CouchBitmapCanvas,
                               coverage: MetalBackingRect.Clipped, state: ImmediateMetalSession.FillState) -> Bool {
        fillStateReuses += 1
        guard let route = attach(engine, dst, nil, .fillRect, fullSource: false) else { return false }
        let accepted = route.fill(dst, coverage: coverage, state: state)
        record(.fillRect, accepted: accepted)
        return accepted
    }

    /// Nil when the draw is not a clipped solid rect this route handles.
    func clippedFillRect(_ engine: CouchCanvasEngine, _ dst: CouchBitmapCanvas,
                         _ x: Double, _ y: Double, _ w: Double, _ h: Double) -> Bool? {
        guard options.frostedClippedDraws, dst.id == engine.mainCanvasId, dst.state.clipped || dst.state.hasClipRect,
              dst.state.fillPaint == nil else { return nil }
        func fail(_ why: Rejection) -> Bool {
            reject(.fillRect, why)
            return false
        }
        guard let route = session(engine) else { return fail(.storage) }
        guard route.discover(dst, sampling: false, limit: limit) else { return fail(.destination) }
        let verdict = route.clippedFill(dst, x, y, w, h)
        if let why = verdict.why { return fail(why) }
        record(.fillRect, accepted: verdict.accepted)
        return verdict.accepted
    }

    func reflectionFill(_ engine: CouchCanvasEngine, _ dst: CouchBitmapCanvas,
                        _ x: Double, _ y: Double, _ w: Double, _ h: Double) -> Bool {
        let s = dst.state
        guard options.reflections, dst.id == engine.mainCanvasId, s.clipped, !s.hasClipRect,
              s.reflectionClip != nil, s.fillPaint == nil, s.filter == nil, !s.shadowActive,
              s.composite == .sourceOver, s.canUseCGTransform,
              x.isFinite, y.isFinite, w.isFinite, h.isFinite, w > 0, h > 0,
              let route = session(engine), route.discover(dst, sampling: false, limit: limit) else { return false }
        let rect = CGRect(x: x, y: y, width: w, height: h)
        if route.nativeReflectionFill(dst, rect) {
            reflectionNativeFills += 1
            record(.fillRect, accepted: true)
            return true
        }
        let accepted = route.reflectionFill(dst, rect)
        if accepted { record(.fillRect, accepted: true) }
        return accepted
    }

    private(set) var offscreenFillsSkipped = 0

    func offscreenFill(
        _ engine: CouchCanvasEngine, _ dst: CouchBitmapCanvas,
        _ x: Double, _ y: Double, _ w: Double, _ h: Double
    ) -> Bool {
        let s = dst.state
        guard options.fastCacheAdmission, s.allowsDirectPixelDraw, s.fillPaint == nil,
              s.canUseCGTransform, !s.clipped, !s.hasClipRect, dst.pixels32 != nil,
              (0...1).contains(s.alpha), w > 0, h > 0,
              let x0 = CouchBitmapCanvas.exactInt(s.tx + x * s.sx),
              let y0 = CouchBitmapCanvas.exactInt(s.ty + y * s.sy),
              let x1 = CouchBitmapCanvas.exactInt(s.tx + (x + w) * s.sx),
              let y1 = CouchBitmapCanvas.exactInt(s.ty + (y + h) * s.sy)
        else { return false }

        // Integer edges select the same pixel centers as the stock direct fill.
        let left = min(x0, x1), top = min(y0, y1)
        let right = max(x0, x1), bottom = max(y0, y1)
        guard left < 0 || top < 0 || right > dst.width || bottom > dst.height else { return false }
        let x = max(0, left), y = max(0, top)
        let w = min(dst.width, right) - x, h = min(dst.height, bottom) - y
        if w <= 0 || h <= 0 || (Double(s.fillA) * s.alpha).rounded() == 0 {
            offscreenFillsSkipped += 1
            return true
        }
        guard let route = session(engine), route.discover(dst, sampling: false, limit: limit),
              route.fillBackingRect(dst, x, y, w, h, color: SIMD4(
                UInt8(s.fillR), UInt8(s.fillG), UInt8(s.fillB), UInt8((Double(s.fillA) * s.alpha).rounded())
              ))
        else { return false }
        peakBytes = max(peakBytes, route.gpu.liveTextureBytes)
        record(.fillRect, accepted: true)
        return true
    }

    private(set) var clippedImagesSkipped = 0
    private(set) var offscreenImagesSkipped = 0

    func skipOffscreenImage(
        _ dst: CouchBitmapCanvas, _ src: CouchBitmapCanvas,
        _ sx: Double, _ sy: Double, _ sw: Double, _ sh: Double,
        _ dx: Double, _ dy: Double, _ dw: Double, _ dh: Double
    ) -> Bool {
        let s = dst.state
        guard dst !== src, s.canUseCGTransform, (0...1).contains(s.alpha) else { return false }
        if s.clipped || s.hasClipRect {
            guard options.fastCacheAdmission, s.deviceClip != nil, !s.smooth, s.allowsDirectPixelDraw,
                  Self.validImageCrop(src, sx, sy, sw, sh),
                  let visibility = Self.imageVisibility(dst, dx, dy, dw, dh), visibility != .visible
            else { return false }
            clippedImagesSkipped += 1
            return true
        }

        if options.lighterRoutes, s.composite == .lighter,
           !s.smooth, !s.shadowActive, s.filter == nil,
           src.width > 0, src.height > 0,
           (sx, sy, sw, sh) == (0, 0, Double(src.width), Double(src.height)),
           let place = MetalBackingRect.Placement(s.ctm, dx, dy, dw, dh),
           case .empty = place.visible(clip: nil, withinWidth: dst.width, height: dst.height) {
            offscreenImagesSkipped += 1
            return true
        }

        guard options.fastCacheAdmission, s.allowsDirectPixelDraw,
              Self.validImageCrop(src, sx, sy, sw, sh),
              Self.imageVisibility(dst, dx, dy, dw, dh) == .outsideCanvas else { return false }
        offscreenImagesSkipped += 1
        return true
    }

    private static func validImageCrop(_ src: CouchBitmapCanvas, _ sx: Double, _ sy: Double,
                                       _ sw: Double, _ sh: Double) -> Bool {
        guard let u = CouchBitmapCanvas.exactInt(sx), let v = CouchBitmapCanvas.exactInt(sy),
              let w = CouchBitmapCanvas.exactInt(sw), let h = CouchBitmapCanvas.exactInt(sh),
              w <= 32767, h <= 32767 else { return false }
        return ResidentMetalCanvas.Crop(x: u, y: v, width: w, height: h).fits(src.width, src.height)
    }

    private enum ImageVisibility: String { case outsideCanvas, emptyClipIntersection, visible }

    // Same half-open pixel-center bounds as drawImageFast, including flipped and subpixel draws.
    private static func imageVisibility(_ dst: CouchBitmapCanvas, _ dx: Double, _ dy: Double,
                                        _ dw: Double, _ dh: Double) -> ImageVisibility? {
        let s = dst.state
        guard s.simpleCtm, s.clipped == s.hasClipRect, dw > 0, dh > 0 else { return nil }
        let x0 = s.tx + dx * s.sx, x1 = s.tx + (dx + dw) * s.sx
        let y0 = s.ty + dy * s.sy, y1 = s.ty + (dy + dh) * s.sy
        guard [x0, x1, y0, y1].allSatisfy({ abs($0) <= 1_000_000 }) else { return nil }
        let left = Int(ceil(min(x0, x1) - 0.5)), right = Int(ceil(max(x0, x1) - 0.5))
        let top = Int(ceil(min(y0, y1) - 0.5)), bottom = Int(ceil(max(y0, y1) - 0.5))
        if right <= 0 || left >= dst.width || bottom <= 0 || top >= dst.height { return .outsideCanvas }
        if let clip = s.deviceClip,
           max(0, clip.x0, left) >= min(dst.width, clip.x1, right) ||
           max(0, clip.y0, top) >= min(dst.height, clip.y1, bottom) { return .emptyClipIntersection }
        return .visible
    }

    func clippedTransform(_ engine: CouchCanvasEngine, _ dst: CouchBitmapCanvas, _ src: CouchBitmapCanvas,
                          _ sx: Double, _ sy: Double, _ sw: Double, _ sh: Double,
                          _ dx: Double, _ dy: Double, _ dw: Double, _ dh: Double) -> Bool {
        let s = dst.state
        guard options.clippedDraws, s.deviceClip != nil, !s.simpleCtm, s.canUseCGTransform, !s.smooth,
              s.composite == .sourceOver, s.alpha == 1, !s.shadowActive, s.filter == nil,
              src !== dst, src.id != engine.mainCanvasId, dw > 0, dh > 0,
              [dx, dy, dw, dh].allSatisfy({ abs($0) <= 16384 }),
              Self.validImageCrop(src, sx, sy, sw, sh),
              MetalSpriteGeometry(s.ctm, dx, dy, dw, dh, (sx, sy, sw, sh), dst, src) == nil,
              let route = session(engine), route.discover(dst, sampling: false, limit: limit)
        else { return false }
        defer { peakBytes = max(peakBytes, route.gpu.liveTextureBytes) }
        return route.clippedTransform(dst, src, .init(x: Int(sx), y: Int(sy), width: Int(sw), height: Int(sh)),
                                      CGRect(x: dx, y: dy, width: dw, height: dh)) {
            route.discover(src, sampling: true, limit: limit) || (options.sampledWindows && route.windowable(src))
        }
    }

    var reflectionCoverage: Bool { options.reflections }
    private(set) var reflectionAssists = 0
    private(set) var reflectionBytes = 0
    private(set) var reflectionNativeDraws = 0
    private(set) var reflectionNativeFills = 0

    func reflection(_ engine: CouchCanvasEngine, _ dst: CouchBitmapCanvas, _ src: CouchBitmapCanvas,
                    _ sample: CGRect, _ rect: CGRect) -> Bool {
        let state = dst.state, t = state.ctm
        guard options.reflections, state.clipped, !state.hasClipRect, state.reflectionClip != nil,
              dst !== src, t.b == 0, t.c == 0, t.d < 0, t.d.rounded() != t.d,
              state.composite == .sourceOver, state.filter == nil, !state.shadowActive,
              sample.width > 0, sample.height > 0, rect.width > 0, rect.height > 0 else { return false }

        guard dst.id == engine.mainCanvasId, state.canUseCGTransform, (0...1).contains(state.alpha),
              let context = dst.ctx else { return false }
        let bounds = rect.applying(context.ctm)
        if [bounds.minX, bounds.maxX, bounds.minY, bounds.maxY].allSatisfy({ $0.isFinite }),
           bounds.maxX <= -1 || bounds.maxY <= -1
            || bounds.minX >= CGFloat(dst.width) + 1 || bounds.minY >= CGFloat(dst.height) + 1 {
            reflectionAssists += 1
            return true
        }
        guard let route = session(engine) else { return false }
        let before = route.nativeReflections.stats.rasterizations
        let probes = route.movingReflections.stats.probes
        let builds = route.nativeReflections.stats.rampBuilds
        let accepted = route.nativeReflection(dst, src, sample, rect, moving: true,
                                              mapped: true, extended: true,
                                              admitSource: { route.discover(src, sampling: true, limit: self.limit) })
        let moving = route.movingReflections.stats.probes - probes
        let rasters = route.nativeReflections.stats.rasterizations - before
        route.readSites["reflection.setup.probes", default: 0] += moving
        route.readSites["reflection.setup.rasters", default: 0] += rasters
        route.readSites["reflection.setup.rampBuilds", default: 0] += route.nativeReflections.stats.rampBuilds - builds
        for _ in 0..<(moving + rasters) { route.gpu.noteRaster() }
        if accepted {
            reflectionNativeDraws += 1
            return true
        }
        let restored = route.reflectionScratch.restoredDraws
        let count = route.reflection(dst, src, sample, rect, observingSource: true, restoreDrawCTM: true)
        let plan = route.reflectionPlanFailure ?? "unknown"
        let outcome = route.reflectionFailure ?? "assist"
        route.readSites["reflection.\(outcome).\(plan)", default: 0] += 1
        route.readSites["reflection.restoredCTM", default: 0] += route.reflectionScratch.restoredDraws - restored
        guard let count else { return false }
        reflectionAssists += 1
        reflectionBytes += count
        return true
    }

    func admitLighter(_ src: CouchBitmapCanvas, _ route: ImmediateMetalSession) -> Bool {
        defer { peakBytes = max(peakBytes, route.gpu.liveTextureBytes) }
        return route.discover(src, sampling: true, limit: limit)
    }

    /// A rect fill whose whole device extent lies inside one convex `clip()` path (a rounded playfield, say) is
    /// drawn as if unclipped, because the clip then changes no pixel. A fill that reaches the path edge, a clip made
    /// of several paths or on an already clipped canvas, or a concave path stays on the CPU. Images are not covered:
    /// under a path clip Core Graphics antialiases a fractional destination edge that the unclipped blit leaves alone.
    /// Lifts a covered path clip for one GPU attempt. Call the result before any CPU fallback runs.
    func suspendCoveredClip(_ dst: CouchBitmapCanvas, _ x: Double, _ y: Double, _ w: Double, _ h: Double) -> () -> Void {
        guard options.clippedDraws, dst.state.clipped, !dst.state.hasClipRect, let hull = dst.state.convexClip,
              dst.state.canUseCGTransform else { return {} }
        let t = dst.state.ctm
        let a = Double(t.a), b = Double(t.b), c = Double(t.c), d = Double(t.d)
        let tx = Double(t.tx), ty = Double(t.ty)
        let xw = x + w, yh = y + h
        let x0 = a * x + c * y + tx, y0 = b * x + d * y + ty
        let x1 = a * xw + c * y + tx, y1 = b * xw + d * y + ty
        let x2 = a * x + c * yh + tx, y2 = b * x + d * yh + ty
        let x3 = a * xw + c * yh + tx, y3 = b * xw + d * yh + ty
        guard hull.covers(minX: min(min(x0, x1), min(x2, x3)),
                          minY: min(min(y0, y1), min(y2, y3)),
                          maxX: max(max(x0, x1), max(x2, x3)),
                          maxY: max(max(y0, y1), max(y2, y3))) else { return {} }
        dst.state.clipped = false
        coveredClips += 1
        return { dst.state.clipped = true }
    }

    private(set) var coveredClips = 0

    func deferPut() { deferredPuts += 1 }

    func clearRect(_ engine: CouchCanvasEngine, _ dst: CouchBitmapCanvas,
                   _ x: Double, _ y: Double, _ w: Double, _ h: Double) -> Bool {
        guard x.isFinite, y.isFinite, w.isFinite, h.isFinite else { return false }
        let s = dst.state
        if !s.canUseCGTransform || w == 0 || h == 0 { return true }
        guard s.simpleCtm else { return false }
        if s.clipped || s.hasClipRect {
            guard options.clippedDraws, s.clipped, s.hasClipRect else { return false }
        }
        let rx0 = s.tx + x * s.sx
        let ry0 = s.ty + y * s.sy
        let rx1 = s.tx + (x + w) * s.sx
        let ry1 = s.ty + (y + h) * s.sy
        guard let ix0 = CouchBitmapCanvas.exactInt(min(rx0, rx1)),
              let iy0 = CouchBitmapCanvas.exactInt(min(ry0, ry1)),
              let ix1 = CouchBitmapCanvas.exactInt(max(rx0, rx1)),
              let iy1 = CouchBitmapCanvas.exactInt(max(ry0, ry1)) else { return false }
        let minX = s.hasClipRect ? max(0, s.clipX0) : 0
        let minY = s.hasClipRect ? max(0, s.clipY0) : 0
        let maxX = s.hasClipRect ? min(dst.width, s.clipX1) : dst.width
        let maxY = s.hasClipRect ? min(dst.height, s.clipY1) : dst.height
        let cx0 = max(minX, ix0), cy0 = max(minY, iy0)
        let cx1 = min(maxX, ix1), cy1 = min(maxY, iy1)
        if cx0 >= cx1 || cy0 >= cy1 { return true }

        let route: ImmediateMetalSession
        if dst.id == engine.mainCanvasId {
            guard let attached = session(engine),
                  attached.discover(dst, sampling: false, limit: limit) else { return false }
            route = attached
        } else {
            // Only clear offscreen canvases on Metal when already resident and writable so
            // clearRect alone does not eagerly allocate GPU textures for CPU-only sprites.
            guard let existing = engine.resident, existing.isWritableResident(dst.id) else { return false }
            route = existing
        }
        guard route.clearBackingRect(dst, cx0, cy0, cx1 - cx0, cy1 - cy0) else { return false }
        peakBytes = max(peakBytes, route.gpu.liveTextureBytes)
        record(.clearRect, accepted: true)
        return true
    }

    func residualSolidDraw(_ engine: CouchCanvasEngine, _ canvas: CouchBitmapCanvas,
                           _ shape: MetalRasterSource.Shape) -> Bool {
        let s = canvas.state
        guard options.residualSolidDraws, s.canUseCGTransform, !s.clipped || (options.clippedDraws && s.hasClipRect),
              s.composite == .sourceOver, s.filter == nil, !s.shadowActive else { return false }
        switch shape {
        case .stroke:
            guard s.strokePaint == nil else { return false }
            if canvas.ctx?.isPathEmpty == true || s.alpha == 0 || s.strokeA == 0 { return true }
            guard (s.alpha == 1 && s.strokeA == 255) || options.fastFills else { return false }
        case .fillRect(let rect):
            guard s.fillPaint == nil, [rect.origin.x, rect.origin.y, rect.size.width, rect.size.height]
                .allSatisfy({ $0.isFinite }) else { return false }
            if rect.size.width == 0 || rect.size.height == 0 || s.alpha == 0 || s.fillA == 0 {
                deferredFillRejection = nil
                return true
            }
            guard s.alpha == 1, s.fillA == 255 else { return false }
        case .fill, .label:
            return false
        }
        guard let route = session(engine), route.discover(canvas, sampling: false, limit: limit),
              route.mask(shape, on: canvas, opaqueSolid: true, translucent: options.fastFills && shape.draw == .stroke)
        else { return false }
        peakBytes = max(peakBytes, route.gpu.liveTextureBytes)
        record(shape.draw, accepted: true)
        return true
    }

    private(set) var additiveClipped: [Draw: Int] = [:]
    private(set) var additiveUnclipped: [Draw: Int] = [:]

    func additiveGeometry(_ engine: CouchCanvasEngine, _ canvas: CouchBitmapCanvas,
                          _ shape: MetalRasterSource.Shape) -> Bool {
        let s = canvas.state
        guard options.lighterRoutes, s.composite == .lighter, !s.smooth, s.simpleCtm, s.canUseCGTransform,
              !s.shadowActive, s.filter == nil, s.fillPaint == nil,
              (0...1).contains(s.alpha) else { return false }
        switch shape {
        case .fill:
            break
        case .fillRect(let rect):
            guard [rect.origin.x, rect.origin.y, rect.size.width, rect.size.height].allSatisfy({ $0.isFinite })
            else { return false }
        case .stroke, .label:
            return false
        }
        guard let route = engine.resident, route.additiveGeometry(shape, on: canvas) else { return false }
        if s.clipped {
            additiveClipped[shape.draw, default: 0] += 1
        } else {
            additiveUnclipped[shape.draw, default: 0] += 1
        }
        record(shape.draw, accepted: true)
        return true
    }

    func raster(_ engine: CouchCanvasEngine, _ canvas: CouchBitmapCanvas, _ shape: MetalRasterSource.Shape) -> Bool {
        let s = canvas.state
        func fail(_ reason: Rejection) -> Bool {
            reject(shape.draw, reason)
            return false
        }
        if additiveGeometry(engine, canvas, shape) { return true }
        if case .stroke = shape {
            if residualSolidDraw(engine, canvas, .stroke) { return true }
            return fail(.cpuOperation)
        }
        let solidFill = options.fastFills && shape.draw == .fill
            && canvas.id == engine.mainCanvasId && s.composite == .sourceOver && s.fillPaint == nil
            && !s.smooth && (!s.clipped || (options.clippedDraws && s.hasClipRect)) && !s.shadowActive && s.filter == nil
        guard solidFill else { return fail(.cpuOperation) }
        if !s.canUseCGTransform || !s.simpleCtm { return fail(.transform) }
        if !(0...1).contains(s.alpha) { return fail(.alpha) }
        guard let route = attach(engine, canvas, nil, shape.draw, fullSource: false) else { return false }
        let accepted = route.mask(shape, on: canvas, binaryCoverage: true)
        record(shape.draw, accepted: accepted)
        return accepted
    }

    func text(_ engine: CouchCanvasEngine, _ canvas: CouchBitmapCanvas, _ text: String, _ x: Double, _ y: Double,
              _ maxWidth: Double, isStroke: Bool = false) -> Bool {
        let draw: Draw = isStroke ? .strokeText : .fillText
        func fail(_ why: Rejection) -> Bool {
            reject(draw, why)
            return false
        }
        guard options.textMasks else { return fail(.cpuOperation) }
        let s = canvas.state
        // Exact no-op guard matching CouchBitmapCanvas.drawText (checked before filter/composite).
        if text.isEmpty || !x.isFinite || !y.isFinite || !s.canUseCGTransform {
            return true
        }
        if s.shadowActive { return fail(.shadow) }
        if s.filter != nil { return fail(.filter) }
        if !(0...1).contains(s.alpha) { return fail(.alpha) }
        if isStroke ? (s.strokePaint != nil) : (s.fillPaint != nil) { return fail(.paint) }
        if isStroke && !s.lineDash.isEmpty { return fail(.cpuOperation) }
        guard MetalTextMask.Paint.Mode(s.composite) != nil else { return fail(.blend) }
        let paintA = isStroke ? s.strokeA : s.fillA
        if paintA == 0 || s.alpha == 0 {
            return true
        }
        if s.clipped && !s.hasClipRect {
            guard options.clippedDraws, s.convexClip != nil else { return fail(.clip) }
        }
        guard let route = attach(engine, canvas, nil, draw, fullSource: false) else { return false }
        if let why = route.text(text, x, y, maxWidth, on: canvas, isStroke: isStroke,
                                allowPartialOverlap: true, reuse: true, movingReuse: true) {
            return fail(why)
        }
        peakBytes = max(peakBytes, route.gpu.liveTextureBytes)
        record(draw, accepted: true)
        return true
    }

    func record(_ draw: Draw, accepted: Bool) {
        if draw == .fillRect { deferredFillRejection = nil }
        guard accepted else {
            reject(draw, .boundsOrCapacity)
            return
        }
        if !onGPU { runs += 1 }
        onGPU = true
        routed[draw, default: 0] += 1
    }
}

extension CouchCanvasEngine {
    /// True when the host has configured resident Metal Canvas2D.
    public var isMetalCanvasConfigured: Bool { discovery != nil }

    /// True when a resident Metal session is currently attached to the main canvas and healthy.
    public var isMetalCanvasActive: Bool {
        guard let route = resident else { return false }
        return route.failure == nil && !metalDegraded
    }

    /// Opt into GPU-first resident Metal Canvas2D rendering on this engine.
    /// Does nothing when `config.enabled` is false. Preserves the stock CPU path unless enabled.
    public func enableMetalCanvas(
        device: MTLDevice? = MTLCreateSystemDefaultDevice(),
        config: CouchMetalCanvasConfig = .enabledDefault
    ) throws {
        guard config.enabled else { return }
        guard resident == nil, discovery == nil else { throw CouchMetalCanvasError.alreadyConfigured }
        guard let device else { throw CouchMetalCanvasError.deviceUnavailable }
        let presenter: ResidentMetalPresenter
        do {
            presenter = try ResidentMetalPresenter(device: device, compositeBackground: true)
        } catch {
            throw CouchMetalCanvasError.presenterUnavailable
        }
        let budget: CanvasTextureBudget
        if config.adaptiveBudget {
            var policy = CanvasTextureBudget.Policy()
            policy.initialBytes = max(0, config.textureBudgetBytes)
            policy.ceilingBytes = max(policy.initialBytes, config.adaptiveCeilingBytes)
            policy.reserveBytes = max(0, config.adaptiveReserveBytes)
            policy.maxEntries = max(1, config.maxCachedSources)
            budget = CanvasTextureBudget.adaptive(policy)
        } else {
            budget = CanvasTextureBudget.fixed(max(0, config.textureBudgetBytes), maxEntries: config.maxCachedSources)
        }
        let options = config.rendererOptions
        let disc = CanvasMetalDiscovery(device, budget: budget, options: options)
        drawBatchEnabled = options.drawBatching
        drawStateBatchEnabled = options.drawBatching && options.drawStateBatching
        discovery = disc
        metalPresenter = presenter
        metalConfig = config
        metalDegraded = false
    }

    /// Retires any live resident Metal session back to CPU storage and disables Metal routing.
    /// On failure the engine remains attached to protect unsynchronized pixels. Discard it.
    public func disableMetalCanvas() throws {
        flushQueuedDraws()
        if let route = resident {
            do {
                try route.retire(replacing: -1)
            } catch {
                metalDegraded = true
                throw error
            }
            discovery?.retired(route.gpu.metrics)
            resident = nil
        }
        discovery = nil
        metalPresenter = nil
        metalConfig = .disabled
    }

    /// Snapshot of observable Metal Canvas2D activation and runtime counters.
    public func metalCanvasTelemetry() -> CouchMetalCanvasTelemetry {
        guard let disc = discovery else {
            return CouchMetalCanvasTelemetry(degraded: metalDegraded)
        }
        let live = resident?.gpu.metrics
        let routedFill = disc.routed[.fillRect, default: 0]
        let routedImg = disc.routed[.drawImage, default: 0]
        let routedTotal = disc.routed.values.reduce(0, +)
        let fallbackTotal = disc.fallback.values.reduce(0, +)
        let terminalTotal = disc.terminalCPU.values.reduce(0, +)
        return CouchMetalCanvasTelemetry(
            configured: true,
            active: isMetalCanvasActive,
            degraded: metalDegraded,
            deviceName: disc.device.name,
            routedFillRects: routedFill,
            routedDrawImages: routedImg,
            routedTotal: routedTotal,
            fallbackTotal: fallbackTotal,
            terminalCPUTotal: terminalTotal,
            residentReadbacks: disc.retiredReads + (live?.readbacks ?? 0),
            residentWaits: disc.retiredWaits + (live?.waits ?? 0),
            residentUploads: disc.retiredUploads + (live?.uploads ?? 0),
            residentUploadBytes: disc.retiredUploadBytes + (live?.uploadBytes ?? 0),
            residentTextureBytes: live?.textureBytes ?? 0,
            peakTextureBytes: max(disc.peakBytes, live?.textureBytes ?? 0),
            submittedBatches: disc.retiredSubmitted + (live?.submitted ?? 0),
            encodedPresentations: disc.retiredEncodedOutputs + (live?.encodedOutputs ?? 0),
            missedPresentations: disc.retiredMissedOutputs + (live?.missedOutputs ?? 0),
            drawCalls: disc.retiredDrawCalls + (live?.drawCalls ?? 0),
            instancedDraws: disc.retiredInstancedDraws + (live?.instancedDraws ?? 0),
            instancedSprites: disc.retiredInstancedSprites + (live?.instancedSprites ?? 0),
            attachments: disc.attachments,
            returnsToCPU: disc.returnsToCPU
        )
    }

    /// Additional `CouchKit.perf()` fields published when Metal Canvas2D is configured. Empty when disabled.
    public func metalPerfFields() -> [String: Double] {
        metalCanvasTelemetry().perfFields
    }

    enum HostPresentation {
        case metal, cpu, keepPrevious
    }

    enum MetalPresentationRecovery: Equatable {
        case recoveredCPU
        case fatalOverlayPresented
        case fatalNoOverlay
    }

    func hostPresentation(encoded: Bool) -> HostPresentation {
        if encoded { return .metal }
        return resident == nil ? .cpu : .keepPrevious
    }

    /// Handles an error thrown by `presentResidentMetal`. When the resident session can still be retired
    /// cleanly, disables Metal and presents through CPU. When retirement failed or the resident session
    /// is already failed, renders the developer error overlay through the CPU canvas before stopping the
    /// display loop so the pad server stays alive and the TV is not left blank.
    @discardableResult
    func recoverFromMetalPresentationFailure(
        _ error: Error,
        jsCtx: JSContext,
        presentCPU: () -> Any?,
        stopLoopKeepingServer: () -> Void
    ) -> MetalPresentationRecovery {
        let fatalError: Error
        if resident?.failure == nil {
            do {
                try disableMetalCanvas()
                _ = presentCPU()
                return .recoveredCPU
            } catch {
                fatalError = error
            }
        } else {
            metalDegraded = true
            fatalError = error
        }
        CouchJSBridge.showScriptError(
            CouchScriptError(message: "Metal rendering failed: \(fatalError.localizedDescription)"),
            in: jsCtx
        )
        let drawable = presentCPU()
        stopLoopKeepingServer()
        return drawable != nil ? .fatalOverlayPresented : .fatalNoOverlay
    }

    /// Flushes queued GPU Canvas2D operations and presents the resident main canvas directly into a `CAMetalLayer`
    /// without CPU readback. Returns true when a drawable was acquired and encoded.
    @discardableResult
    public func presentResidentMetal(
        into layer: CAMetalLayer,
        pixelated: Bool = true,
        clearColor: MTLClearColor = MTLClearColorMake(0, 0, 0, 1),
        presented: ((CFTimeInterval) -> Void)? = nil
    ) throws -> Bool {
        guard let presenter = metalPresenter else { throw CouchMetalCanvasError.presenterUnavailable }
        defer { if resident != nil { notePresentedFrame() } }
        return try flushResident { buffer, history in
            presenter.present(
                buffer, history,
                pixelated: pixelated,
                clearColor: clearColor,
                acquire: { layer.nextDrawable() },
                presented: { presented?($0) }
            )
        }
    }

    /// Flushes queued GPU Canvas2D operations and encodes the resident main canvas into a BGRA8 Metal texture
    /// without CPU readback. Intended for headless verification and custom Metal hosts.
    @discardableResult
    public func encodeResidentMetal(
        into target: MTLTexture,
        pixelated: Bool = true,
        clearColor: MTLClearColor = MTLClearColorMake(0, 0, 0, 0)
    ) throws -> Bool {
        guard let presenter = metalPresenter else { throw CouchMetalCanvasError.presenterUnavailable }
        notePresentedFrame()
        return try flushResident { buffer, history in
            presenter.encode(buffer, history, into: target, pixelated: pixelated, clearColor: clearColor)
        }
    }

    func enableResidentDiscovery(device: MTLDevice, limit: Int = 32 * 1024 * 1024) throws {
        guard resident == nil, discovery == nil else { throw ResidentMetalCanvas.Failure.unsupported }
        discovery = CanvasMetalDiscovery(device, limit: limit)
        metalPresenter = try? ResidentMetalPresenter(device: device)
    }

    /// Explicit texture budget (fixed or adaptive). `enableResidentDiscovery(device:limit:)` uses a fixed limit.
    func enableResidentDiscovery(device: MTLDevice, budget: CanvasTextureBudget) throws {
        guard resident == nil, discovery == nil else { throw ResidentMetalCanvas.Failure.unsupported }
        discovery = CanvasMetalDiscovery(device, budget: budget)
        metalPresenter = try? ResidentMetalPresenter(device: device)
    }

    @discardableResult
    func flushResident(present: ResidentMetalCanvas.Presentation? = nil) throws -> Bool {
        flushQueuedDraws()
        defer { discovery?.endFrame() }
        guard let route = resident ?? (present == nil ? nil : discovery?.session(self)) else {
            if present != nil { discovery?.frameBoundary(nil) }
            return false
        }
        let outcome = try route.flushOutcome(present: present)
        if outcome.submitted || present != nil {
            discovery?.frameBoundary(route)
        }
        return outcome.encoded
    }
}
