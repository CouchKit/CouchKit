import Foundation

/// Centralized runtime environment overrides for the resident Metal Canvas2D renderer.
/// All toggles use the `COUCHKIT_METAL_*` prefix and default to enabled when unset.
enum MetalEnvironment {
    /// Set `COUCHKIT_METAL_CANVAS=0` to force CPU Canvas2D on hosts that otherwise prefer Metal.
    static func canvasDisabled(in environment: [String: String] = ProcessInfo.processInfo.environment) -> Bool {
        environment["COUCHKIT_METAL_CANVAS"] == "0"
    }

    /// Set `COUCHKIT_METAL_DRAW_BATCH=0` to disable host draw/state command batching in the shim queue.
    static func drawBatchDisabled(in environment: [String: String] = ProcessInfo.processInfo.environment) -> Bool {
        environment["COUCHKIT_METAL_DRAW_BATCH"] == "0"
    }

    /// Set `COUCHKIT_METAL_SHIM_FAST=0` to disable redundant JS-to-native state skipping in the shim.
    static func shimFastDisabled(in environment: [String: String] = ProcessInfo.processInfo.environment) -> Bool {
        environment["COUCHKIT_METAL_SHIM_FAST"] == "0"
    }
}

/// Immutable internal behavior options for the resident Metal Canvas2D renderer, session, and router.
/// Passed once at initialization so discovery, session, and GPU layers share one consistent configuration.
struct MetalRendererOptions: Sendable, Equatable {
    /// GPU render-pass encoding optimizations: instanced sprite/mapped batching, binding reuse,
    /// specialized solid/unmapped/opaque pipelines, pass grouping, direct texture uploads,
    /// opaque pass clear, tiny-mask packing, GPU path-mask reuse, and deferred presented snapshots.
    var fastPipelines: Bool

    /// Programmable exact source-over support (Apple2+), hardware-over fast paths, and quarter-turn translucent sprites.
    var exactBlending: Bool

    /// Relaxed float-UV sampling for arbitrary axis-aligned sprite draws. Kept OFF in all default presets.
    var fastAxisUV: Bool

    /// Bounded evictable window textures for oversized or budget-refused sources (with tight cropping,
    /// padded static windows, and idle-source reclamation).
    var sampledWindows: Bool

    /// Cache admission and eviction optimizations: budget-epoch refusal memoization, cold LRU eviction,
    /// opaque idle reclamation, writable reservation caching, hollow sprite splitting, resident sprite
    /// fast paths, and offscreen/clipped image skipping.
    var fastCacheAdmission: Bool

    /// Clipped GPU draw routes: integer-rect-clipped fills and draws, clipped transforms, covered convex
    /// path clips, and unaligned clipped fills.
    var clippedDraws: Bool

    /// Fast fill routes: fill-state reuse, single-pass coverage fills, native/action fill runs,
    /// fast fractional edges, solid-fill reconstruction, coverage/path-mask reuse, unantialiased solid
    /// path fills, translucent solid strokes, and residual fill rects.
    var fastFills: Bool

    /// Additive (`lighter`) GPU routes: exact 2x/scaled lighter blits, additive geometry, lighter image
    /// assists, separable lighter maps, and direct UV-quad lighter draws.
    var lighterRoutes: Bool

    /// Mirrored reflection GPU routes: source/coverage tracking, native cached reflections,
    /// analytical moving reflections, and extended nested-clip reflections.
    var reflections: Bool

    /// Route opaque solid residual fills and strokes through GPU coverage masks.
    var residualSolidDraws: Bool

    /// Route common solid `fillText` and `strokeText` draws through cached GPU text coverage masks.
    var textMasks: Bool

    /// Route clipped solid fills and blurred sprites through the frosted-clip coverage path.
    /// Off in production presets; enabled selectively in unit tests exercising coverage-probe sync.
    var frostedClippedDraws: Bool

    /// Queue consecutive `fillRect`, `drawImage`, `fillStyle`, and `globalAlpha` calls in the shim path batch.
    /// Off for direct `CouchCanvasEngine` callers; enabled for frame-loop hosts driving `__CK_TICK`.
    var drawBatching: Bool

    /// Queue live graphics state (`save`/`restore`/transforms/composite/smoothing) alongside batched draws.
    /// Effective only when `drawBatching` is true.
    var drawStateBatching: Bool

    /// Skip redundant JS-to-native state updates in the shim when values match cached JS state.
    var fastShimStateSkips: Bool

    /// Verified production Metal Canvas2D behavior for direct `CouchCanvasEngine` callers.
    static let standard = MetalRendererOptions(
        fastPipelines: true,
        exactBlending: true,
        fastAxisUV: false,
        sampledWindows: true,
        fastCacheAdmission: true,
        clippedDraws: true,
        fastFills: true,
        lighterRoutes: true,
        reflections: true,
        residualSolidDraws: true,
        textMasks: true,
        frostedClippedDraws: false,
        drawBatching: false,
        drawStateBatching: false,
        fastShimStateSkips: false
    )

    /// Verified production Metal Canvas2D behavior for hosts driving frames through `__CK_TICK`
    /// (`CouchGameViewController`), enabling shim draw/state batching and fast state skips.
    static let standardHost = MetalRendererOptions(
        fastPipelines: true,
        exactBlending: true,
        fastAxisUV: false,
        sampledWindows: true,
        fastCacheAdmission: true,
        clippedDraws: true,
        fastFills: true,
        lighterRoutes: true,
        reflections: true,
        residualSolidDraws: true,
        textMasks: true,
        frostedClippedDraws: false,
        drawBatching: true,
        drawStateBatching: true,
        fastShimStateSkips: true
    )

    /// Conservative baseline preset for unit tests comparing baseline and optimized paths.
    static let minimal = MetalRendererOptions(
        fastPipelines: false,
        exactBlending: false,
        fastAxisUV: false,
        sampledWindows: false,
        fastCacheAdmission: false,
        clippedDraws: false,
        fastFills: false,
        lighterRoutes: false,
        reflections: false,
        residualSolidDraws: false,
        textMasks: false,
        frostedClippedDraws: false,
        drawBatching: false,
        drawStateBatching: false,
        fastShimStateSkips: false
    )

    /// Returns a copy configured for a standard frame-loop host, applying centralized `COUCHKIT_METAL_*` overrides.
    func forStandardHost(environment: [String: String] = ProcessInfo.processInfo.environment) -> MetalRendererOptions {
        var resolved = self
        if resolved.fastFills {
            let batching = !MetalEnvironment.drawBatchDisabled(in: environment)
            resolved.drawBatching = batching
            resolved.drawStateBatching = batching
            resolved.fastShimStateSkips = !MetalEnvironment.shimFastDisabled(in: environment)
        }
        return resolved
    }
}
