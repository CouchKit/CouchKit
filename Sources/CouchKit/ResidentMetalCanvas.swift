import CoreImage
import Dispatch
import Metal

private let spriteShader = """
  #include <metal_stdlib>
  using namespace metal;

  kernel void snapshotRGBA(texture2d<float, access::read> src [[texture(0)]],
                           device uchar4 *dst [[buffer(0)]], uint2 p [[thread_position_in_grid]]) {
      if (p.x < src.get_width() && p.y < src.get_height())
          dst[p.y * src.get_width() + p.x] = uchar4(round(src.read(p) * 255.0f));
  }

  struct Sprite {
      float4 quad;    // xy: device-space low corner, zw: high corner (top-left origin)
      float4 uvRect;  // normalized source-rect corners; the winding encodes any mirror
      float4 paint;   // x: < 0 samples the texture; >= 0 is a solid rect's premultiplied color
                      // (w: premultiply factor, globalAlpha folded into the source alpha)
  };

  struct SpriteOut {
      float4 pos [[position]];
      float2 uv;
      float4 paint [[flat]];
      int2 extent [[flat]];
      uint mapBase [[flat]];
  };

  vertex SpriteOut spriteVertex(uint v [[vertex_id]], uint i [[instance_id]],
                                device const Sprite *items [[buffer(0)]],
                                constant float2 &size [[buffer(1)]]) {
      float2 corner = float2(v & 1, v >> 1);
      Sprite q = items[i];
      float2 p = mix(q.quad.xy, q.quad.zw, corner);
      float2 uv = mix(q.uvRect.xy, q.uvRect.zw, corner);
      return {float4(p / size * float2(2, -2) + float2(-1, 1), 0, 1), uv, q.paint, int2(q.quad.zw - q.quad.xy), q.paint.x < -1 ? uint(q.uvRect.x) : 0u};
  }

  struct TextPaint {
      uint4 pp;       // premultiplied paint channels for paint alpha < 1
      uint4 p8;       // straight paint bytes for paint alpha 1
      uint pa8;
      uint opaque;    // bit 0: opaque; bits 1..2: mode (0=sourceOver, 1=lighter, 2=destinationOut); bit 3: pureBlackFloor
      uint2 origin;
  };

  // Programmable blending: the mask came from clear-canvas draws, and the destination is read only here, as the
  // blend input. Matches MetalTextMask.blend bit-for-bit across source-over, lighter, and destination-out.
  static uint4 textBlend(uint4 d, uint c, constant TextPaint &p) {
      bool isOpaque = (p.opaque & 1u) != 0u;
      uint mode = (p.opaque >> 1u) & 3u;
      bool blackFloor = (p.opaque & 8u) != 0u;
      if (mode == 1u) {
          uint4 sc = (p.pp * c + 127u) / 255u;
          return min(d + sc, uint4(255u));
      }
      if (mode == 2u) {
          uint sa = isOpaque ? c : (c * p.pa8 + 127u) / 255u;
          uint4 y = d * (255u - sa);
          return blackFloor ? (y / 255u) : ((y + 127u) / 255u);
      }
      if (isOpaque) {
          uint4 x = uint4(p.p8.rgb, 255u) * c;
          uint4 y = d * (255u - c);
          uint4 out = (x + y + (x >> 8) + (y >> 8) + 2u) >> 8;
          if (blackFloor && p.p8.x == 0u && p.p8.y == 0u && p.p8.z == 0u) {
              out.rgb = (d.rgb * (255u - c)) / 255u;
          }
          return out;
      }
      uint sa = (c * p.pa8 + 127u) / 255u;
      uint4 sc = (p.pp * c + 127u) / 255u;
      return min(sc + (d * (255u - sa) + 127u) / 255u, uint4(255u));
  }

  fragment float4 textFragment(SpriteOut in [[stage_in]], float4 dst [[color(0)]],
                               texture2d<uint, access::read> mask [[texture(0)]],
                               constant TextPaint &p [[buffer(0)]]) {
      uint4 m = mask.read(uint2(in.pos.xy) - p.origin);
      if (m.r == 0) return dst;
      uint4 d = uint4(rint(dst * 255.0f));
      uint4 o = m.a == 1 ? textBlend(textBlend(d, m.g, p), m.b, p) : textBlend(d, m.r, p);
      return float4(o) / 255.0f;
  }

  vertex float4 uploadVertex(uint v [[vertex_id]]) {
      return float4(v == 1 ? 3 : -1, v == 2 ? -3 : 1, 0, 1);
  }

  fragment float4 uploadFragment(float4 position [[position]],
                                  device const uchar4 *pixels [[buffer(0)]],
                                  constant uint4 &region [[buffer(1)]]) {
      uint2 local = min(uint2(position.xy) - region.xy, region.zw - uint2(1));
      return float4(pixels[local.y * region.z + local.x]) / 255.0f;
  }

  inline float4 spriteSource(SpriteOut in, texture2d<float> sprite, device const uint *indices) {
      constexpr sampler s(filter::nearest, address::clamp_to_edge);
      if (in.paint.x >= 0) return in.paint;
      float4 texel;
      if (in.paint.x < -1) {
          indices += in.mapBase;
          // Helper fragments may be outside the mapped quad. Bound both axes before indexing.
          uint2 p = uint2(clamp(int2(in.pos.xy) - int2(in.paint.yz), int2(0), max(in.extent - int2(1), int2(0))));
          if (in.paint.x == -4) {
              uint pick = indices[2 + p.y * indices[0] + p.x];
              if (pick == 0xffffffffu) return float4(0);
              uint uv = indices[1] + pick;
              return sprite.read(uint2(uv & 65535u, uv >> 16));
          }
          uint2 uv = uint2(indices[1 + p.x], indices[1 + uint(in.extent.x) + p.y]);
          texel = sprite.read(in.paint.x == -3 ? uv.yx : uv);
      } else {
          texel = sprite.sample(s, in.uv);
      }
      if (in.paint.w == 1) return texel;
      // Stock rounds each premultiplied channel to a byte before source-over.
      return round(texel * (in.paint.w * 255.0f)) / 255.0f;
  }
  fragment float4 solidFragment(SpriteOut in [[stage_in]]) {
      return in.paint;
  }
  fragment float4 solidExactOverFragment(SpriteOut in [[stage_in]], float4 dst [[color(0)]]) {
      uint4 src = uint4(round(in.paint * 255.0f));
      uint4 d = uint4(round(dst * 255.0f));
      return float4(min(src + (d * (255u - src.a) + 127u) / 255u, uint4(255u))) / 255.0f;
  }
  fragment float4 unmappedFragment(SpriteOut in [[stage_in]], texture2d<float> sprite [[texture(0)]]) {
      if (in.paint.x >= 0) return in.paint;
      constexpr sampler s(filter::nearest, address::clamp_to_edge);
      float4 texel = sprite.sample(s, in.uv);
      if (in.paint.w == 1) return texel;
      return round(texel * (in.paint.w * 255.0f)) / 255.0f;
  }
  fragment float4 spriteFragment(SpriteOut in [[stage_in]], texture2d<float> sprite [[texture(0)]],
                                 device const uint *indices [[buffer(0)]]) {
      return spriteSource(in, sprite, indices);
  }
  fragment float4 exactOverFragment(SpriteOut in [[stage_in]], texture2d<float> sprite [[texture(0)]],
                                    device const uint *indices [[buffer(0)]], float4 dst [[color(0)]]) {
      uint4 src = uint4(round(spriteSource(in, sprite, indices) * 255.0f));
      uint4 d = uint4(round(dst * 255.0f));
      return float4(src + (d * (255u - src.a) + 127u) / 255u) / 255.0f;
  }
  """

// Reads the destination pixel in the tile (framebuffer fetch) and writes the integer blend that matches
// Quartz's antialiased source-over for a uniform premultiplied paint. Opaque pure black is a distinct
// Quartz path (an exact floor) and is reproduced as such.
private let maskShader = """
  #include <metal_stdlib>
  using namespace metal;

  struct MaskUniforms {
      uint4 rect;   // x, y, width, height in device pixels (top-left origin)
      uint4 paint;  // premultiplied RGBA bytes
  };

  struct MaskOut { float4 pos [[position]]; };

  vertex MaskOut maskVertex(uint v [[vertex_id]], constant MaskUniforms &u [[buffer(0)]],
                            constant float2 &size [[buffer(1)]]) {
      float2 corner = float2(v & 1, v >> 1);
      float2 lo = float2(u.rect.xy), hi = float2(u.rect.xy + u.rect.zw);
      float2 p = mix(lo, hi, corner);
      return {float4(p / size * float2(2, -2) + float2(-1, 1), 0, 1)};
  }

  int4 maskBlend(int4 s, int a, int4 d) {
      int4 v;
      if (s.w < 255) {
          int ea = (s.w * a + 127) / 255;
          v = (s * a + 127) / 255 + (d * (255 - ea) + 127) / 255;
      } else {
          int4 x = s * a, y = d * (255 - a);
          v = (x + y + x / 256 + y / 256 + 2) / 256;
          if (s.x == 0 && s.y == 0 && s.z == 0) v.xyz = d.xyz * (255 - a) / 255;
      }
      return v;
  }

  struct PositionedMaskUniforms {
      uint4 rect;
      uint4 paint;
      uint4 atlasOrigin;
  };

  fragment float4 maskFragment(MaskOut in [[stage_in]], constant PositionedMaskUniforms &u [[buffer(0)]],
                               texture2d<float, access::read> coverage [[texture(0)]],
                               float4 dstColor [[color(0)]]) {
      int a = int(round(coverage.read(uint2(in.pos.xy) - u.rect.xy + u.atlasOrigin.xy).r * 255.0f));
      int4 d = int4(round(dstColor * 255.0f));
      if (a == 0) return dstColor;
      return float4(clamp(maskBlend(int4(u.paint), a, d), 0, 255)) / 255.0f;
  }

  // A premultiplied source pixel per position (gradient strokes), composed source-over with a rounded divide by 255.
  fragment float4 paintedMaskFragment(MaskOut in [[stage_in]], constant MaskUniforms &u [[buffer(0)]],
                                      texture2d<uint, access::read> paints [[texture(0)]],
                                      float4 dstColor [[color(0)]]) {
      int4 s = int4(paints.read(uint2(in.pos.xy) - u.rect.xy));
      if (s.w == 0) return dstColor;
      int4 d = int4(round(dstColor * 255.0f));
      int4 v = s + (d * (255 - s.w) + 127) / 255;
      return float4(clamp(v, 0, 255)) / 255.0f;
  }

  static int4 div255(int4 x) { x += 128; return (x + (x >> 8)) >> 8; }

  // A blurred premultiplied sprite through an 8-bit clip coverage, as Quartz composes it: each channel is scaled
  // by the coverage with a rounded divide by 255, then source-over with the same rounded divide.
  // u.paint.x != 0 means the coverage texture applies; otherwise the sprite is composed unclipped.
  fragment float4 frostFragment(MaskOut in [[stage_in]], constant MaskUniforms &u [[buffer(0)]],
                                texture2d<float, access::read> blurred [[texture(0)]],
                                texture2d<float, access::read> coverage [[texture(1)]],
                                float4 dstColor [[color(0)]]) {
      uint2 at = uint2(in.pos.xy) - u.rect.xy;
      int m = u.paint.x != 0 ? int(round(coverage.read(at).r * 255.0f)) : 255;
      if (m == 0) return dstColor;
      int4 s = int4(round(blurred.read(at) * 255.0f));
      int4 d = int4(round(dstColor * 255.0f));
      int4 scaled = m == 255 ? s : div255(s * m);
      int4 v = scaled + div255(d * (255 - scaled.w));
      return float4(clamp(v, 0, 255)) / 255.0f;
  }
  """

// A shadow layer is premultiplied Quartz output. Quartz composites it source-over with round-to-nearest division
// by 255 on every channel, which is reproduced here on the destination read in the tile.
private let shadowShader = """
  #include <metal_stdlib>
  using namespace metal;

  struct ShadowUniforms { uint4 rect; };
  struct ShadowOut { float4 pos [[position]]; };

  vertex ShadowOut shadowVertex(uint v [[vertex_id]], constant ShadowUniforms &u [[buffer(0)]],
                                constant float2 &size [[buffer(1)]]) {
      float2 corner = float2(v & 1, v >> 1);
      float2 lo = float2(u.rect.xy), hi = float2(u.rect.xy + u.rect.zw);
      float2 p = mix(lo, hi, corner);
      return {float4(p / size * float2(2, -2) + float2(-1, 1), 0, 1)};

  }

  fragment float4 shadowFragment(ShadowOut in [[stage_in]], constant ShadowUniforms &u [[buffer(0)]],
                                 texture2d<uint, access::read> layer [[texture(0)]],
                                 float4 dstColor [[color(0)]]) {
      uint4 s = layer.read(uint2(in.pos.xy) - u.rect.xy);
      if (s.a == 0) return dstColor;
      uint4 d = uint4(round(dstColor * 255.0f));
      uint4 v = min(s + (d * (255u - s.a) + 127u) / 255u, uint4(255u));
      return float4(v) / 255.0f;
  }
  """

/// Single producer. Only the completion ledger crosses queues. No automatic CPU fallback.
final class ResidentMetalCanvas {
  enum Failure: Error { case unavailable, unsupported, busy, disposed, deviceFailure }
  enum Target: Equatable { case source, destination, cached(Int) }

  private func renderTexture(_ target: Target, _ s: Surfaces) -> MTLTexture? {
    switch target {
    case .source: return s.source
    case .destination: return s.destination
    case .cached(let id): return cached[id]
    }
  }
  struct Crop {
    let x, y, width, height: Int

    var doubled = false
    var scale: Int { doubled ? 2 : 1 }

    func fits(_ w: Int, _ h: Int) -> Bool {
      width > 0 && height > 0 && x >= 0 && y >= 0 && x <= w - width && y <= h - height
    }
  }
  enum Blend {
    case over, exactOver, lighter, destinationOut

    init?(_ mode: CanvasCompositeOperation) {
      switch mode {
      case .sourceOver: self = .over
      case .lighter: self = .lighter
      case .destinationOut: self = .destinationOut
      default: return nil
      }
    }
  }
  enum Op {
    case raster(Target, MetalRasterSource, blend: Blend = .over)
    case mask(Target, MetalMaskSource)
    case shadow(Target, MetalShadowLayer)
    case paintedMask(Target, MetalPaintedMaskSource)
    case text(Target, MetalTextMask)
    case fill(Target, Int, Int, Int, Int, SIMD4<UInt8>, blend: Blend = .over)
    case exactFill(Target, Int, Int, Int, Int, SIMD4<UInt8>)
    case sprite(Target, Int, Int)
    case mapped(Target, Int, UInt8, MetalSpriteGeometry, blend: Blend = .over)
    case cached(Target, Int, Int, Int, UInt8, crop: Crop, blend: Blend = .over)
    case uvQuad(Target, Int, Int, Int, Int, Int, Float, uv: SIMD4<Float>, blend: Blend = .over)
    case composite(sigma: Double, blend: CanvasCompositeOperation)
    case frosted(MetalFrostedSprite)
  }
  // Presentation may encode reads of the destination on the supplied command buffer.
  typealias Presentation = (MTLCommandBuffer, MTLTexture) -> Bool
  struct Metrics {
    var rasterUploads = 0, rasterBytes = 0, rasterHits = 0
    var maskUploads = 0, maskBytes = 0, maskHits = 0
    var maskAtlasPages = 0, packedMasks = 0
    var maskGPUHits = 0, maskGPUBytesSaved = 0, maskGPUResidentBytes = 0
    var shadowUploads = 0, shadowBytes = 0, paintedMasks = 0, paintedBytes = 0
    var textReuseHits = 0
    var textMasks = 0, textGuarded = 0, textDraws = 0, textUploads = 0, textBytes = 0, textHits = 0
    var textGPUResidentBytes = 0, textGPUEvictions = 0
    var proxyBlits = 0, proxyBytes = 0, encodedOutputs = 0, missedOutputs = 0
    var skippedSnapshots = 0, skippedSnapshotBytes = 0, snapshotReadSubmissions = 0
    // Admitted canvas draws only. Upload, snapshot and presentation encoders are separate.
    var drawPipelineBinds = 0, drawPipelineBindSkips = 0
    var drawTexture0Binds = 0, drawTexture0BindSkips = 0
    var canvasPasses = 0, canvasLoads = 0, opaquePassClears = 0
    // Every admitted drawPrimitives call on a canvas pass. Instanced sprites fold into fewer calls.
    var drawCalls = 0, instancedDraws = 0, instancedSprites = 0
    var uploads = 0, uploadBytes = 0, readbacks = 0, readBytes = 0
    var waits = 0, cpuAssists = 0, submitted = 0, completed = 0, busy = 0, frostedDraws = 0
    var inFlight = 0, peak = 0, textureBytes = 0, gpuSamples = 0
    var gpuSeconds = 0.0
    var inFlightStagingBytes = 0, peakStagingBytes = 0
    // Mapped index memory. Live is encoding or in flight. Retained adds pooled idle buffers.
    var mappedDraws = 0, mappedBatches = 0, mappedAllocations = 0, mappedReuses = 0, mappedStalls = 0
    var mappedLive = 0, mappedRetained = 0, mappedPeak = 0
  }
  // Mapped draws read per-axis source indices from one pooled shared buffer per command buffer.
  // Queued work is bounded by queuedBytes and queued plus in-flight plus pooled buffers by residentBytes.
  struct MappedLimits {
    var queuedBytes = 4 << 20
    var residentBytes = 8 << 20
    var resident: Int { max(queuedBytes, residentBytes) }
  }
  var mappedLimits = MappedLimits()
  enum LazyPipeline: Hashable { case paintedMasked, frosted, shadowed, text }
  // Optional deterministic fault and backpressure injection for Release tests.
  struct Hooks {
    var beforeAdmission: (() -> Void)?
    var beforeWait: (() -> Void)?
    var completion: ((@escaping (Bool) -> Void) -> Void)?
    var beforeLazyPipelineCompile: ((LazyPipeline) throws -> Void)?
  }
  var hooks = Hooks()
  private final class Ledger {
    let group = DispatchGroup()
    private let lock = NSLock()
    private var metrics = Metrics()
    private var failed = false
    func recordDeviceFailure() { update { _ in failed = true } }
    private var flight = [Int]()
    /// Oldest admitted submission that has not completed. Nothing at or after it is safe to release.
    var oldestInFlight: Int? { update { _ in flight.first } }
    func update<T>(_ body: (inout Metrics) -> T) -> T {
      lock.lock()
      defer { lock.unlock() }
      return body(&metrics)
    }
    func check() throws {
      if update({ _ in failed }) { throw Failure.deviceFailure }
    }
    private var pool: [MTLBuffer] = []
    // The pool shares the ledger lock. Completion handlers recycle buffers from Metal's queue.
    func acquireArena(_ need: Int, _ limits: MappedLimits, _ device: MTLDevice) throws -> MTLBuffer {
      lock.lock()
      defer { lock.unlock() }
      var fit: Int?
      for (i, b) in pool.enumerated() where b.length >= need && (fit.map { b.length < pool[$0].length } ?? true) { fit = i }
      if let fit {
        let buffer = pool.remove(at: fit)
        metrics.mappedLive += buffer.length
        metrics.mappedReuses += 1
        return buffer
      }
      var capacity = 4096
      while capacity < need { capacity <<= 1 }
      capacity = min(capacity, max(need, limits.queuedBytes))
      while metrics.mappedRetained + capacity > limits.resident, let idle = pool.popLast() {
        metrics.mappedRetained -= idle.length
      }
      guard metrics.mappedRetained + capacity <= limits.resident else {
        metrics.busy += 1
        metrics.mappedStalls += 1
        throw Failure.busy
      }
      guard let buffer = device.makeBuffer(length: capacity, options: .storageModeShared) else { throw Failure.unavailable }
      metrics.mappedAllocations += 1
      metrics.mappedLive += capacity
      metrics.mappedRetained += capacity
      metrics.mappedPeak = max(metrics.mappedPeak, metrics.mappedRetained)
      return buffer
    }
    // A buffer that never completed cleanly is dropped instead of pooled.
    func recycle(_ buffer: MTLBuffer, reuse: Bool) {
      update { release(buffer, reuse: reuse, &$0) }
    }
    private func release(_ buffer: MTLBuffer, reuse: Bool, _ m: inout Metrics) {
      m.mappedLive -= buffer.length
      if reuse { pool.append(buffer) } else { m.mappedRetained -= buffer.length }
    }
    func dropPool() {
      update { m in
        m.mappedRetained -= pool.reduce(0) { $0 + $1.length }
        pool.removeAll()
      }
    }
    func admit(_ buffer: MTLCommandBuffer, arena: MTLBuffer?, mappedDraws: Int, stagingBytes: Int,
               completion: ((@escaping (Bool) -> Void) -> Void)?) throws {
      lock.lock()
      defer { lock.unlock() }
      guard !failed else { throw Failure.deviceFailure }
      group.enter()
      metrics.submitted += 1
      metrics.inFlight += 1
      metrics.inFlightStagingBytes += stagingBytes
      metrics.peakStagingBytes = max(metrics.peakStagingBytes, metrics.inFlightStagingBytes)
      metrics.peak = max(metrics.peak, metrics.inFlight)
      if arena != nil {
        metrics.mappedBatches += 1
        metrics.mappedDraws += mappedDraws
      }
      let serial = metrics.submitted
      flight.append(serial)
      // Metal may invoke handlers on discarded buffers. Register only after admission.
      buffer.addCompletedHandler { [self] buffer in
        let finish = { (failed: Bool) in self.finish(buffer, serial: serial, arena: arena, stagingBytes: stagingBytes, injectedFailure: failed) }
        if let completion { completion(finish) } else { finish(false) }
      }
      buffer.commit()
    }
    func finish(_ buffer: MTLCommandBuffer, serial: Int, arena: MTLBuffer?, stagingBytes: Int, injectedFailure: Bool) {
      update {
        if let index = flight.firstIndex(of: serial) { flight.remove(at: index) }
        if injectedFailure || buffer.status != .completed { failed = true }
        if let arena { release(arena, reuse: !failed, &$0) }
        $0.inFlight -= 1
        $0.inFlightStagingBytes -= stagingBytes
        $0.completed += 1
        if buffer.gpuEndTime > buffer.gpuStartTime {
          $0.gpuSeconds += buffer.gpuEndTime - buffer.gpuStartTime
          $0.gpuSamples += 1
        }
        group.leave()
      }
    }
  }
  private struct Surfaces {
    let source, destination, blur: MTLTexture
    let snapshot: MTLBuffer
    init(_ device: MTLDevice, _ w: Int, _ h: Int) throws {
      source = try texture(device, w, h, .shared)
      destination = try texture(device, w, h, .private)
      blur = try texture(device, w, h, .private)
      guard let snapshot = device.makeBuffer(length: w * h * 4, options: .storageModeShared)
      else { throw Failure.unavailable }
      self.snapshot = snapshot
    }
    var bytes: Int { [source, destination, blur].reduce(snapshot.allocatedSize) { $0 + $1.allocatedSize } }
  }
  private static func texture(
    _ device: MTLDevice, _ w: Int, _ h: Int,
    _ storage: MTLStorageMode,
    usage: MTLTextureUsage = [.shaderRead, .renderTarget, .shaderWrite]
  ) throws -> MTLTexture {
    guard (1...4096).contains(w), (1...4096).contains(h) else { throw Failure.unsupported }
    let desc = MTLTextureDescriptor.texture2DDescriptor(
      pixelFormat: .rgba8Unorm,
      width: w, height: h, mipmapped: false)
    desc.storageMode = storage
    desc.usage = usage
    guard let t = device.makeTexture(descriptor: desc) else { throw Failure.unavailable }
    return t
  }
  private let ledger = Ledger()
  private let queue: MTLCommandQueue
  private let pipelineArchive: MetalPipelineArchive
  private let snapshotPipeline: MTLComputePipelineState
  private let context: CIContext
  private let spriteLibrary: MTLLibrary
  private let maskLibrary: MTLLibrary
  private let pipelineLock = NSLock()
  private var shadowLibrary: MTLLibrary?
  private var paintedMaskedState: MTLRenderPipelineState?
  private var frostedState: MTLRenderPipelineState?
  private var shadowedState: MTLRenderPipelineState?
  private var textState: MTLRenderPipelineState?
  private let exactOver, solidExactOver: MTLRenderPipelineState?
  var canBlendExactly: Bool { exactOver != nil }
  var pipelineArchiveStats: MetalPipelineArchive.Stats { pipelineArchive.stats }
  private let over, lighter, destinationOut, masked, upload: MTLRenderPipelineState
  private let solidOver, solidLighter, solidDestOut: MTLRenderPipelineState
  private let unmappedOver, unmappedLighter, unmappedDestOut: MTLRenderPipelineState
  private let opaqueSolid, opaqueUnmapped, opaqueSprite: MTLRenderPipelineState

  private func withPipelineLock<T>(_ body: () -> T) -> T {
    pipelineLock.lock()
    defer { pipelineLock.unlock() }
    return body()
  }

  var hasCompiledShadowLibrary: Bool {
    withPipelineLock { shadowLibrary != nil }
  }

  var compiledLazyPipelines: Set<LazyPipeline> {
    withPipelineLock {
      var set = Set<LazyPipeline>()
      if paintedMaskedState != nil { set.insert(.paintedMasked) }
      if frostedState != nil { set.insert(.frosted) }
      if shadowedState != nil { set.insert(.shadowed) }
      if textState != nil { set.insert(.text) }
      return set
    }
  }

  private func makeRenderPipeline(
    library: MTLLibrary, vertex: String, fragment: String
  ) throws -> MTLRenderPipelineState {
    guard let vertexFunction = library.makeFunction(name: vertex),
          let fragmentFunction = library.makeFunction(name: fragment)
    else { throw Failure.unavailable }
    let descriptor = MTLRenderPipelineDescriptor()
    descriptor.vertexFunction = vertexFunction
    descriptor.fragmentFunction = fragmentFunction
    descriptor.colorAttachments[0]?.pixelFormat = .rgba8Unorm
    let state = try pipelineArchive.makeRenderPipelineState(descriptor: descriptor)
    pipelineArchive.persistIfNeeded()
    return state
  }

  private func paintedMaskedPipeline() throws -> MTLRenderPipelineState {
    if let existing = withPipelineLock({ paintedMaskedState }) { return existing }
    try hooks.beforeLazyPipelineCompile?(.paintedMasked)
    let compiled = try makeRenderPipeline(library: maskLibrary, vertex: "maskVertex", fragment: "paintedMaskFragment")
    return withPipelineLock {
      if let existing = paintedMaskedState { return existing }
      paintedMaskedState = compiled
      return compiled
    }
  }

  private func frostedPipeline() throws -> MTLRenderPipelineState {
    if let existing = withPipelineLock({ frostedState }) { return existing }
    try hooks.beforeLazyPipelineCompile?(.frosted)
    let compiled = try makeRenderPipeline(library: maskLibrary, vertex: "maskVertex", fragment: "frostFragment")
    return withPipelineLock {
      if let existing = frostedState { return existing }
      frostedState = compiled
      return compiled
    }
  }

  private func shadowedPipeline() throws -> MTLRenderPipelineState {
    if let existing = withPipelineLock({ shadowedState }) { return existing }
    try hooks.beforeLazyPipelineCompile?(.shadowed)
    let library: MTLLibrary
    if let existingLibrary = withPipelineLock({ shadowLibrary }) {
      library = existingLibrary
    } else {
      let compiledLibrary = try queue.device.makeLibrary(source: shadowShader, options: nil)
      library = withPipelineLock {
        if let existingLibrary = shadowLibrary { return existingLibrary }
        shadowLibrary = compiledLibrary
        return compiledLibrary
      }
    }
    let compiled = try makeRenderPipeline(library: library, vertex: "shadowVertex", fragment: "shadowFragment")
    return withPipelineLock {
      if let existing = shadowedState { return existing }
      shadowedState = compiled
      return compiled
    }
  }

  private func textPipeline() throws -> MTLRenderPipelineState {
    if let existing = withPipelineLock({ textState }) { return existing }
    try hooks.beforeLazyPipelineCompile?(.text)
    let compiled = try makeRenderPipeline(library: spriteLibrary, vertex: "spriteVertex", fragment: "textFragment")
    return withPipelineLock {
      if let existing = textState { return existing }
      textState = compiled
      return compiled
    }
  }
  private var surfaces: Surfaces?
  private var asset: MTLTexture?
  static let maxCachedSources = 64
  // Window textures hold one sampled rectangle of a source that was refused whole. They share the byte
  // budget but have their own slot count, so they never consume the 64 whole-source slots.
  static let maxWindowTextures = 256
  private var cached = [Int: MTLTexture]()
  private var opaqueCached = Set<Int>()
  private var lastUse = [Int: Int]()
  func markOpaque(_ id: Int, _ opaque: Bool) {
    if opaque { opaqueCached.insert(id) } else { opaqueCached.remove(id) }
  }
  var cachedCount: Int { cached.count - windowIDs.count }
  var baselineBytes: Int { (surfaces?.bytes ?? 0) + (asset?.allocatedSize ?? 0) }
  func cachedBytes(_ id: Int) -> Int? { cached[id]?.allocatedSize }

  private var windowIDs = Set<Int>()
  private(set) var windowBytes = 0
  private(set) var liveTextureBytes = 0
  var windowCount: Int { windowIDs.count }

  /// Recomputed ground-truth sum of resident texture bytes across surfaces, sprite asset, cached sprites/windows,
  /// and cached GPU text mask textures. Used to verify `liveTextureBytes` accounting stays exact.
  var expectedLiveTextureBytes: Int {
    let surfaceBytes = surfaces?.bytes ?? 0
    let assetBytes = asset?.allocatedSize ?? 0
    let cachedBytes = cached.values.reduce(0) { $0 + $1.allocatedSize }
    let textBytes = textMaskTextures.values.reduce(0) { $0 + $1.texture.allocatedSize }
    return surfaceBytes + assetBytes + cachedBytes + textBytes
  }

  private func addTextureBytes(_ delta: Int) {
    liveTextureBytes += delta
    ledger.update { $0.textureBytes += delta }
  }

  private func setTextureBytes(_ total: Int) {
    liveTextureBytes = total
    ledger.update { $0.textureBytes = total }
  }

  enum WindowAdmissionFailure: Error {
    case unavailable, dimensions, entryLimit, availableBytes, allocatedBytes
  }

  func cacheWindow(_ id: Int, width: Int, height: Int, limit: Int) throws {
    guard surfaces != nil, cached[id] == nil else { throw WindowAdmissionFailure.unavailable }
    guard windowIDs.count < Self.maxWindowTextures else { throw WindowAdmissionFailure.entryLimit }
    guard (1...4096).contains(width), (1...4096).contains(height) else { throw WindowAdmissionFailure.dimensions }
    guard width * height * 4 <= limit - liveTextureBytes else { throw WindowAdmissionFailure.availableBytes }
    let usage: MTLTextureUsage = options.fastPipelines ? [.shaderRead] : [.shaderRead, .renderTarget]
    let texture = try Self.texture(queue.device, width, height, .shared, usage: usage)
    guard texture.allocatedSize <= limit - liveTextureBytes else { throw WindowAdmissionFailure.allocatedBytes }
    cached[id] = texture
    windowIDs.insert(id)
    windowBytes += texture.allocatedSize
    addTextureBytes(texture.allocatedSize)
  }

  /// Writes CPU pixels directly into an idle shared cached/window texture with zero staging buffer or render pass.
  func replaceCachedDirect(_ id: Int, x: Int, y: Int, width: Int, height: Int,
                           bytes: UnsafeRawPointer, bytesPerRow: Int) -> Bool {
    guard options.fastPipelines, let dst = cached[id], dst.storageMode == .shared, isIdle(id),
          width > 0, height > 0, x >= 0, y >= 0,
          x <= dst.width - width, y <= dst.height - height else { return false }
    dst.replace(region: MTLRegionMake2D(x, y, width, height), mipmapLevel: 0,
                withBytes: bytes, bytesPerRow: bytesPerRow)
    directTextureUploads += 1
    ledger.update {
      $0.uploads += 1
      $0.uploadBytes += width * height * 4
    }
    return true
  }

  /// Non-throwing capacity-checked cache admission to avoid Swift throw overhead on denied entries/bytes.
  enum CacheOutcome { case admitted, entryLimit, byteLimit(Int), unavailable }

  func tryCache(_ id: Int, width: Int, height: Int, limit: Int, maxEntries: Int = maxCachedSources,
                reclaim: ((Int) -> Void)? = nil) -> CacheOutcome {
    guard surfaces != nil, cached[id] == nil else { return .unavailable }
    guard cachedCount < maxEntries else { return .entryLimit }
    guard (1...4096).contains(width), (1...4096).contains(height) else { return .unavailable }
    let estimate = width * height * 4
    guard estimate <= limit - liveTextureBytes else { return .byteLimit(estimate) }
    guard let texture = try? Self.texture(queue.device, width, height, .shared, usage: [.shaderRead, .renderTarget])
    else { return .unavailable }
    if texture.allocatedSize > limit - liveTextureBytes { reclaim?(texture.allocatedSize) }
    guard texture.allocatedSize <= limit - liveTextureBytes else { return .byteLimit(texture.allocatedSize) }
    cached[id] = texture
    addTextureBytes(texture.allocatedSize)
    return .admitted
  }

  // Metal's command buffers retain what they encode. Callers evict only windows no pending or in-flight buffer uses.
  func evictWindow(_ id: Int) {
    guard windowIDs.remove(id) != nil, let old = cached.removeValue(forKey: id) else { return }
    opaqueCached.remove(id)
    lastUse.removeValue(forKey: id)
    windowBytes -= old.allocatedSize
    addTextureBytes(-old.allocatedSize)
  }

  func cache(_ id: Int, width: Int, height: Int, limit: Int, maxEntries: Int = maxCachedSources,
             reclaim: ((Int) -> Void)? = nil) throws {
    guard surfaces != nil, cached[id] == nil, cachedCount < maxEntries,
          (1...4096).contains(width), (1...4096).contains(height),
          width * height * 4 <= limit - liveTextureBytes else { throw Failure.unsupported }
    let texture = try Self.texture(queue.device, width, height, .shared)
    if texture.allocatedSize > limit - liveTextureBytes { reclaim?(texture.allocatedSize) }
    guard texture.allocatedSize <= limit - liveTextureBytes else { throw Failure.unsupported }
    cached[id] = texture
    addTextureBytes(texture.allocatedSize)
  }

  /// True when no admitted-but-incomplete submission can reference this texture.
  func isIdle(_ id: Int) -> Bool {
    guard cached[id] != nil, (try? ledger.check()) != nil else { return false }
    guard let oldest = ledger.oldestInFlight else { return true }
    return (lastUse[id] ?? 0) < oldest
  }

  /// Releases an idle source without draining. Metal command buffers retain what they use,
  /// but an in-flight source is refused so accounting never runs ahead of memory.
  @discardableResult
  func evictCached(_ id: Int) -> Bool {
    guard !windowIDs.contains(id), isIdle(id), let old = cached.removeValue(forKey: id) else { return false }
    opaqueCached.remove(id)
    lastUse.removeValue(forKey: id)
    addTextureBytes(-old.allocatedSize)
    return true
  }

  func removeCached(_ id: Int) throws {
    try drain()
    opaqueCached.remove(id)
    lastUse.removeValue(forKey: id)
    if let old = cached.removeValue(forKey: id) {
      addTextureBytes(-old.allocatedSize)
    }
  }
  private struct PathMaskTexture {
    let identity: MetalMaskSource.CoverageIdentity
    let texture: MTLTexture
    var lastUse: Int
  }
  private struct TextMaskTexture {
    weak var identity: MetalTextMask.CacheIdentity?
    let texture: MTLTexture
    var lastUse: Int
  }

  let options: MetalRendererOptions
  private(set) var mappedInstances = 0
  private(set) var directTextureUploads = 0
  private(set) var mergedFillBatches = 0
  private(set) var exactFillDraws = 0
  private(set) var fastUVMapped = 0
  private(set) var opaquePipelineDraws = 0
  private(set) var opaqueExactBypasses = 0
  private(set) var passGroupingSavedSwitches = 0
  var pathMaskGPUByteLimit = 4 << 20
  private var pathMaskTextures: [ObjectIdentifier: PathMaskTexture] = [:]
  var textMaskGPUByteLimit = 4 << 20
  var textMaskGPUEntryLimit = 128
  private var textMaskTextures: [UInt64: TextMaskTexture] = [:]
  var textMaskTextureCount: Int { textMaskTextures.count }
  private(set) var textMaskBytes = 0

  /// Evicts idle GPU text mask textures (orphaned entries first, then LRU) to reclaim at least `needBytes`
  /// from `liveTextureBytes`. Never touches textures referenced by in-flight submissions.
  @discardableResult
  func evictIdleTextMasks(needBytes: Int = Int.max) -> Int {
    guard !textMaskTextures.isEmpty else { return 0 }
    let oldestInFlight = ledger.oldestInFlight ?? Int.max
    var freed = 0
    let dead = textMaskTextures.filter { $0.value.identity == nil && $0.value.lastUse < oldestInFlight }.map(\.key)
    for key in dead {
      if let old = textMaskTextures.removeValue(forKey: key) {
        let size = old.texture.allocatedSize
        freed += size
        textMaskBytes -= size
        addTextureBytes(-size)
        ledger.update {
          $0.textGPUResidentBytes -= size
          $0.textGPUEvictions += 1
        }
      }
    }
    while freed < needBytes {
      guard let oldest = textMaskTextures.filter({ $0.value.lastUse < oldestInFlight })
        .min(by: { $0.value.lastUse < $1.value.lastUse }) else { break }
      textMaskTextures.removeValue(forKey: oldest.key)
      let size = oldest.value.texture.allocatedSize
      freed += size
      textMaskBytes -= size
      addTextureBytes(-size)
      ledger.update {
        $0.textGPUResidentBytes -= size
        $0.textGPUEvictions += 1
      }
    }
    return freed
  }

  private let onDemandSnapshot: Bool
  private var snapshotPending = false
  private var fresh = true
  var metrics: Metrics { ledger.update { $0 } }

  init(device: MTLDevice, width: Int, height: Int, sprite: [UInt8]? = nil, w: Int = 0, h: Int = 0,
       onDemandSnapshot: Bool = false, options: MetalRendererOptions = .minimal,
       pipelineCacheDirectory: URL? = nil) throws {
    self.options = options
    self.onDemandSnapshot = onDemandSnapshot
    guard let queue = device.makeCommandQueue() else { throw Failure.unavailable }
    self.queue = queue
    let archive = MetalPipelineArchive(
      device: device,
      scope: "canvas",
      descriptorTags: [
        "color=\(MTLPixelFormat.rgba8Unorm.rawValue)",
        "mask=\(MTLPixelFormat.r8Unorm.rawValue)",
        "uint=\(MTLPixelFormat.rgba8Uint.rawValue)",
        "apple2=\(device.supportsFamily(.apple2) ? 1 : 0)",
      ],
      shaderSources: [spriteShader, maskShader, shadowShader],
      cacheDirectory: pipelineCacheDirectory ?? MetalPipelineArchive.defaultCacheDirectory
    )
    self.pipelineArchive = archive
    context = CIContext(
      mtlCommandQueue: queue,
      options: [
        .workingColorSpace: NSNull(), .outputColorSpace: NSNull(), .cacheIntermediates: false,
      ])
    let library = try device.makeLibrary(source: spriteShader, options: nil)
    spriteLibrary = library
    guard let snapshot = library.makeFunction(name: "snapshotRGBA") else { throw Failure.unavailable }
    let snapshotDescriptor = MTLComputePipelineDescriptor()
    snapshotDescriptor.computeFunction = snapshot
    snapshotPipeline = try archive.makeComputePipelineState(descriptor: snapshotDescriptor)
    func pipeline(_ dst: MTLBlendFactor, source: MTLBlendFactor = .one, fragment: String = "spriteFragment") throws -> MTLRenderPipelineState {
      guard let vertexFunction = library.makeFunction(name: "spriteVertex"),
            let fragmentFunction = library.makeFunction(name: fragment)
      else { throw Failure.unavailable }
      let p = MTLRenderPipelineDescriptor()
      p.vertexFunction = vertexFunction
      p.fragmentFunction = fragmentFunction
      if let c = p.colorAttachments[0] {
        c.pixelFormat = .rgba8Unorm
        c.isBlendingEnabled = true
        c.sourceRGBBlendFactor = source
        c.sourceAlphaBlendFactor = source
        c.destinationRGBBlendFactor = dst
        c.destinationAlphaBlendFactor = dst
      }
      return try archive.makeRenderPipelineState(descriptor: p)
    }
    let maskLibrary = try device.makeLibrary(source: maskShader, options: nil)
    self.maskLibrary = maskLibrary
    guard let maskVertex = maskLibrary.makeFunction(name: "maskVertex"),
          let maskFragment = maskLibrary.makeFunction(name: "maskFragment")
    else { throw Failure.unavailable }
    let m = MTLRenderPipelineDescriptor()
    m.vertexFunction = maskVertex
    m.fragmentFunction = maskFragment
    m.colorAttachments[0]?.pixelFormat = .rgba8Unorm
    masked = try archive.makeRenderPipelineState(descriptor: m)
    if options.exactBlending && device.supportsFamily(.apple2) {
      guard let spriteVertex = library.makeFunction(name: "spriteVertex"),
            let exactOverFragment = library.makeFunction(name: "exactOverFragment")
      else { throw Failure.unavailable }
      let p = MTLRenderPipelineDescriptor()
      p.vertexFunction = spriteVertex
      p.fragmentFunction = exactOverFragment
      p.colorAttachments[0]?.pixelFormat = .rgba8Unorm
      exactOver = try archive.makeRenderPipelineState(descriptor: p)
    } else { exactOver = nil }
    func opaquePipeline(_ fragment: String) throws -> MTLRenderPipelineState {
      guard let vertexFunction = library.makeFunction(name: "spriteVertex"),
            let fragmentFunction = library.makeFunction(name: fragment)
      else { throw Failure.unavailable }
      let p = MTLRenderPipelineDescriptor()
      p.vertexFunction = vertexFunction
      p.fragmentFunction = fragmentFunction
      if let c = p.colorAttachments[0] {
        c.pixelFormat = .rgba8Unorm
        c.isBlendingEnabled = false
      }
      return try archive.makeRenderPipelineState(descriptor: p)
    }
    opaqueSolid = try opaquePipeline("solidFragment")
    opaqueUnmapped = try opaquePipeline("unmappedFragment")
    opaqueSprite = try opaquePipeline("spriteFragment")
    over = try pipeline(.oneMinusSourceAlpha)
    lighter = try pipeline(.one)
    destinationOut = try pipeline(.oneMinusSourceAlpha, source: .zero)
    solidOver = try pipeline(.oneMinusSourceAlpha, fragment: "solidFragment")
    solidLighter = try pipeline(.one, fragment: "solidFragment")
    solidDestOut = try pipeline(.oneMinusSourceAlpha, source: .zero, fragment: "solidFragment")
    if device.supportsFamily(.apple2) {
      guard let spriteVertex = library.makeFunction(name: "spriteVertex"),
            let solidExactOverFragment = library.makeFunction(name: "solidExactOverFragment")
      else { throw Failure.unavailable }
      let seo = MTLRenderPipelineDescriptor()
      seo.vertexFunction = spriteVertex
      seo.fragmentFunction = solidExactOverFragment
      seo.colorAttachments[0]?.pixelFormat = .rgba8Unorm
      solidExactOver = try archive.makeRenderPipelineState(descriptor: seo)
    } else {
      solidExactOver = nil
    }
    unmappedOver = try pipeline(.oneMinusSourceAlpha, fragment: "unmappedFragment")
    unmappedLighter = try pipeline(.one, fragment: "unmappedFragment")
    unmappedDestOut = try pipeline(.oneMinusSourceAlpha, source: .zero, fragment: "unmappedFragment")

    guard let uploadVertex = library.makeFunction(name: "uploadVertex"),
          let uploadFragment = library.makeFunction(name: "uploadFragment")
    else { throw Failure.unavailable }
    let uploadDescriptor = MTLRenderPipelineDescriptor()
    uploadDescriptor.vertexFunction = uploadVertex
    uploadDescriptor.fragmentFunction = uploadFragment
    uploadDescriptor.colorAttachments[0]?.pixelFormat = .rgba8Unorm
    upload = try archive.makeRenderPipelineState(descriptor: uploadDescriptor)
    archive.persistIfNeeded()
    let initialSurfaces = try Surfaces(device, width, height)
    surfaces = initialSurfaces
    setTextureBytes(initialSurfaces.bytes)
    if let sprite { try replaceSprite(sprite, w, h) }
  }

  func drain() throws {
    if metrics.inFlight > 0 {
      ledger.update { $0.waits += 1 }
      hooks.beforeWait?()
    }
    ledger.group.wait()
    try ledger.check()
  }
  func resize(_ w: Int, _ h: Int) throws {
    try ledger.check()
    guard metrics.inFlight == 0 else { throw Failure.busy }
    guard surfaces != nil else { throw Failure.disposed }
    guard cached.isEmpty else { throw Failure.unsupported }
    let next = try Surfaces(queue.device, w, h)
    surfaces = next
    snapshotPending = false
    fresh = true
    textMaskTextures.removeAll()
    textMaskBytes = 0
    pathMaskTextures.removeAll()
    ledger.update {
      $0.textGPUResidentBytes = 0
      $0.maskGPUResidentBytes = 0
    }
    setTextureBytes(next.bytes + (asset?.allocatedSize ?? 0))
  }
  func replaceSprite(_ rgba: [UInt8], _ w: Int, _ h: Int) throws {
    guard surfaces != nil else { throw Failure.disposed }
    try ledger.check()
    guard metrics.inFlight == 0 else { throw Failure.busy }
    guard cached.isEmpty else { throw Failure.unsupported }
    let next = try Self.texture(queue.device, w, h, .shared)
    guard rgba.count == w * h * 4 else { throw Failure.unsupported }
    rgba.withUnsafeBytes {
      next.replace(
        region: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0,
        withBytes: $0.baseAddress!, bytesPerRow: w * 4)
    }
    let oldAssetBytes = asset?.allocatedSize ?? 0
    asset = next
    let delta = next.allocatedSize - oldAssetBytes
    liveTextureBytes += delta
    ledger.update {
      $0.uploads += 1
      $0.uploadBytes += rgba.count
      $0.textureBytes += delta
    }
  }
  func dispose() throws {
    guard metrics.inFlight == 0 else { throw Failure.busy }
    cached.removeAll()
    opaqueCached.removeAll()
    lastUse.removeAll()
    windowIDs.removeAll()
    windowBytes = 0
    asset = nil
    surfaces = nil
    pathMaskTextures.removeAll()
    textMaskTextures.removeAll()
    textMaskBytes = 0
    ledger.update {
      $0.maskGPUResidentBytes = 0
      $0.textGPUResidentBytes = 0
    }
    ledger.dropPool()
    setTextureBytes(0)
  }

  enum AssistCategory: String, CaseIterable {
    case raster, mask, maskHit, gradientStroke, shadowLayer, shadowCoverage, textMask
    case lighterImage, filteredClip, clippedFill, reflectionFill, reflectionImage
    case unalignedClippedFill, residualFillRect
    case solidReconstruction, straightenReadback, additiveGeometry
  }

  struct AssistCost {
    var attempts = 0
    var cacheHits = 0
    var assists = 0
    var nanoseconds = 0
  }

  var measureAssistCosts = false
  private(set) var assistCosts: [AssistCategory: AssistCost] = [:]

  func measureAssist<Result>(
    _ category: AssistCategory, counted: (Result) -> Bool = { _ in true },
    _ work: () -> Result
  ) -> Result {
    guard measureAssistCosts else { return work() }
    let start = DispatchTime.now().uptimeNanoseconds
    let result = work()
    recordAssist(category, since: start, counted: counted(result))
    return result
  }

  /// Time already spent on `category` since `start`, for work whose category is only known once it has run.
  /// A `counted: false` attempt adds time and an attempt but no assist.
  func recordAssist(_ category: AssistCategory, since start: UInt64, counted: Bool) {
    guard measureAssistCosts else { return }
    let elapsed = Int(DispatchTime.now().uptimeNanoseconds - start)
    var cost = assistCosts[category, default: AssistCost()]
    cost.attempts += 1
    if counted { cost.assists += 1 }
    cost.nanoseconds += elapsed
    assistCosts[category] = cost
  }

  func noteCoverageHit(_ category: AssistCategory) {
    guard measureAssistCosts else { return }
    assistCosts[category, default: AssistCost()].cacheHits += 1
  }
  /// A path mask answered from the cache: no CPU assist ran.
  func noteMaskHit() { ledger.update { $0.maskHits += 1 } }

  func noteRaster() { ledger.update { $0.cpuAssists += 1 } }

  func noteTextReuse() { ledger.update { $0.textReuseHits += 1 } }

  func noteTextSetup(draws: Int) {
    guard draws > 0 else { return }
    ledger.update {
      $0.cpuAssists += 1
      $0.textDraws += draws
    }
  }

  func noteText(draws: Int, admitted: Bool) {
    ledger.update {
      if draws > 0 { $0.cpuAssists += 1 }
      $0.textDraws += draws
      if admitted { $0.textMasks += 1 } else if draws > 0 { $0.textGuarded += 1 }
    }
  }

  func checkHealth() throws { try ledger.check() }

  struct Upload {
    enum Slot: Equatable { case source, destination, sprite, cached(Int) }
    let slot: Slot
    let x, y, width, height: Int
    let pixels: [UInt8]
  }

  @discardableResult
  func submit(_ ops: [Op], uploads: [Upload] = [], present: Presentation? = nil, budgetLimit: Int? = nil) throws -> Bool {
    guard let s = surfaces else { throw Failure.disposed }
    try ledger.check()
    guard metrics.inFlight < 3 else {
      ledger.update { $0.busy += 1 }
      throw Failure.busy
    }
    let w = s.destination.width
    let h = s.destination.height
    func fits(_ target: Target, _ x: Int, _ y: Int, _ a: Int, _ b: Int) -> Bool {
      guard let t = renderTexture(target, s) else { return false }
      return Crop(x: x, y: y, width: a, height: b).fits(t.width, t.height)
    }
    guard ops.count <= 4096,
      ops.allSatisfy({
        switch $0 {
        case .raster(let target, let r, _):
          return fits(target, r.x, r.y, r.width, r.height) && r.pixels.count == r.width * r.height * 4
        case .mask(let target, let m):
          return fits(target, m.x, m.y, m.width, m.height) && m.coverage.count == m.width * m.height
        case .paintedMask(let target, let m):
          return fits(target, m.x, m.y, m.width, m.height) && m.paints.count == m.width * m.height * 4
        case .shadow(let target, let l):
          return fits(target, l.x, l.y, l.width, l.height) && l.pixels.count == l.width * l.height * 4
        case .text(let target, let m):
          return fits(target, m.x, m.y, m.width, m.height) && m.texels.count == m.width * m.height * 4
        case .fill(let target, let x, let y, let a, let b, _, _): return fits(target, x, y, a, b)
        case .exactFill(let target, let x, let y, let a, let b, _): return fits(target, x, y, a, b)
        case .sprite(let target, let x, let y):
          guard let asset else { return false }
          return fits(target, x, y, asset.width, asset.height)
        case .mapped(let target, let id, _, let map, _):
          // The index words address the source texture and the destination pixels, so both are
          // checked against the real textures. A write may never leave its own target.
          guard target != .cached(id), let texture = cached[id], let output = renderTexture(target, s)
          else { return false }
          return map.crop.fits(texture.width, texture.height)
            && map.x.pixels.upperBound <= output.width && map.y.pixels.upperBound <= output.height
        case .cached(let target, let id, let x, let y, _, let crop, _):
          guard target != .cached(id), let texture = cached[id] else { return false }
          return crop.fits(texture.width, texture.height)
            && fits(target, x, y, crop.width * crop.scale, crop.height * crop.scale)
        case .uvQuad(let target, let id, let x, let y, let a, let b, _, _, _):
          return target != .cached(id) && cached[id] != nil && fits(target, x, y, a, b)
        case .composite(let sigma, let mode):
          return (0...32).contains(sigma) && (mode == .lighter || mode == .sourceOver)
        case .frosted(let f):
          // The blurred region is staged in the canvas-sized blur texture before it is composed.
          guard f.sigma > 0, f.sigma <= 32, cached[f.source] != nil,
                Crop(x: f.region.x, y: f.region.y, width: f.region.width, height: f.region.height).fits(w, h),
                f.region.width * f.region.height * 4 <= MetalFrostedSprite.maxRegionBytes,
                abs(f.x) <= MetalFrostedSprite.maxOffset, abs(f.y) <= MetalFrostedSprite.maxOffset
          else { return false }
          return f.coverage.map { $0.count == f.region.width * f.region.height } ?? true
        }
      })
    else { throw Failure.unsupported }
    func axisFastUV(_ axis: MetalSpriteGeometry.Axis, texSize: Int) -> Bool {
      if options.fastAxisUV {
        guard axis.table == nil, !axis.pixels.isEmpty, texSize > 0 else { return false }
        if axis.start == 0 && axis.count == texSize { return true }
        let v0 = (Double(axis.pixels.lowerBound) + 0.5 - axis.origin) * axis.ratio
        let v1 = (Double(axis.pixels.upperBound - 1) + 0.5 - axis.origin) * axis.ratio
        return min(v0, v1) >= 1e-3 && max(v0, v1) <= Double(axis.count) - 1e-3
      }
      return axis.fitsFloatUV(texSize: texSize)
    }
    var mappedBytes = 0
    var mappedCount = 0
    var needPaintedMask = false
    var needShadow = false
    var needText = false
    var needFrosted = false
    for op in ops {
      switch op {
      case .mapped(_, let id, _, let map, _):
        if options.fastPipelines, !map.perPixel, !map.swapped, let tex = cached[id],
           axisFastUV(map.x, texSize: tex.width), axisFastUV(map.y, texSize: tex.height) {
          continue
        }
        mappedBytes += map.indexBytes
        mappedCount += 1
      case .paintedMask: needPaintedMask = true
      case .shadow: needShadow = true
      case .text: needText = true
      case .frosted: needFrosted = true
      default: break
      }
    }
    guard mappedBytes <= mappedLimits.queuedBytes else { throw Failure.unsupported }
    let lazyPaintedMasked = needPaintedMask ? try paintedMaskedPipeline() : nil
    let lazyShadowed = needShadow ? try shadowedPipeline() : nil
    let lazyText = needText ? try textPipeline() : nil
    let lazyFrosted = needFrosted ? try frostedPipeline() : nil
    // Backpressure throws busy before any encoding. The caller drains and resubmits the same ops.
    let arena = mappedBytes > 0 ? try ledger.acquireArena(mappedBytes, mappedLimits, queue.device) : nil
    var admitted = false
    defer { if !admitted, let arena { ledger.recycle(arena, reuse: true) } }
    var arenaOffset = 0
    var stagingBytes = 0
    // Pages belong to this command buffer. Published regions are never rewritten.
    let maskPageSize = 64
    let maskPageLimit = 8
    var maskPage: MTLTexture?
    var maskPageCount = 0
    var maskX = 0, maskY = 0, maskRowHeight = 0

    func packMask(_ mask: MetalMaskSource) -> (MTLTexture, SIMD4<UInt32>)? {
      guard options.fastPipelines, mask.width <= 16, mask.height <= 16 else { return nil }
      if maskX + mask.width > maskPageSize {
        maskX = 0
        maskY += maskRowHeight
        maskRowHeight = 0
      }
      if maskPage == nil || maskY + mask.height > maskPageSize {
        guard maskPageCount < maskPageLimit else { return nil }
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(
          pixelFormat: .r8Unorm, width: maskPageSize, height: maskPageSize, mipmapped: false)
        descriptor.storageMode = .shared
        descriptor.usage = .shaderRead
        guard let page = queue.device.makeTexture(descriptor: descriptor) else { return nil }
        maskPage = page
        maskPageCount += 1
        stagingBytes += page.allocatedSize
        maskX = 0
        maskY = 0
        maskRowHeight = 0
      }
      guard let maskPage else { return nil }
      let origin = SIMD4<UInt32>(UInt32(maskX), UInt32(maskY), 0, 0)
      mask.coverage.withUnsafeBytes {
        maskPage.replace(region: MTLRegionMake2D(maskX, maskY, mask.width, mask.height), mipmapLevel: 0,
                         withBytes: $0.baseAddress!, bytesPerRow: mask.width)
      }
      maskX += mask.width
      maskRowHeight = max(maskRowHeight, mask.height)
      return (maskPage, origin)
    }
    var usedPathMasks = Set<ObjectIdentifier>()
    var usedTextMasks = Set<UInt64>()
    let oldestInFlight = ledger.oldestInFlight
    func evictPathMask() -> Bool {
      // A texture used by this encoder or an admitted buffer must remain charged.
      let oldest = pathMaskTextures.filter {
        !usedPathMasks.contains($0.key) && $0.value.lastUse < (oldestInFlight ?? Int.max)
      }.min { $0.value.lastUse < $1.value.lastUse }
      guard let oldest else { return false }
      pathMaskTextures.removeValue(forKey: oldest.key)
      ledger.update { $0.maskGPUResidentBytes -= oldest.value.texture.allocatedSize }
      return true
    }
    func purgeDeadTextMasks() {
      let limitSerial = oldestInFlight ?? Int.max
      let dead = textMaskTextures.filter {
        $0.value.identity == nil && !usedTextMasks.contains($0.key) && $0.value.lastUse < limitSerial
      }.map(\.key)
      for key in dead {
        if let old = textMaskTextures.removeValue(forKey: key) {
          let size = old.texture.allocatedSize
          textMaskBytes -= size
          addTextureBytes(-size)
          ledger.update {
            $0.textGPUResidentBytes -= size
            $0.textGPUEvictions += 1
          }
        }
      }
    }
    func evictTextMask() -> Bool {
      let limitSerial = oldestInFlight ?? Int.max
      let oldest = textMaskTextures.filter {
        !usedTextMasks.contains($0.key) && $0.value.lastUse < limitSerial
      }.min { $0.value.lastUse < $1.value.lastUse }
      guard let oldest else { return false }
      textMaskTextures.removeValue(forKey: oldest.key)
      let size = oldest.value.texture.allocatedSize
      textMaskBytes -= size
      addTextureBytes(-size)
      ledger.update {
        $0.textGPUResidentBytes -= size
        $0.textGPUEvictions += 1
      }
      return true
    }
    purgeDeadTextMasks()
    if !options.fastPipelines {
      while evictPathMask() {}
    }
    guard let buffer = queue.makeCommandBuffer() else { throw Failure.unavailable }
    var active: Target?
    var encoder: MTLRenderCommandEncoder?
    defer { encoder?.endEncoding() }
    let reuseBindings = options.fastPipelines
    // This command buffer retains the objects referenced by its draws.
    var boundPipeline: ObjectIdentifier?
    var boundTexture0: ObjectIdentifier?
    var pipelineBinds = 0, pipelineBindSkips = 0
    var texture0Binds = 0, texture0BindSkips = 0
    var canvasPasses = 0, canvasLoads = 0, opaquePassClears = 0
    var drawCalls = 0, instancedDraws = 0, instancedSprites = 0
    // Sprites are 3 float4 each and setVertexBytes holds at most 4096 bytes.
    let maxInstances = 85
    struct Batch {
      let blend: Blend
      var texture: MTLTexture?
      var usesArena: Bool
      var hasFill: Bool
      var hasSprite: Bool
      var opaque: Bool
      var items: [SIMD4<Float>]
      var count: Int { items.count / 3 }
    }
    var batch: Batch?
    func end() throws {
      defer {
        encoder?.endEncoding()
        encoder = nil
        active = nil
        boundPipeline = nil
        boundTexture0 = nil
      }
      try flushBatch()
    }
    func pipeline(for blend: Blend, solid: Bool = false, unmapped: Bool = false, opaque: Bool = false) throws -> MTLRenderPipelineState {
      if options.fastPipelines && opaque && blend == .over {
        if solid { return opaqueSolid }
        return unmapped ? opaqueUnmapped : opaqueSprite
      }
      if options.fastPipelines {
        if solid {
          switch blend {
          case .over: return solidOver
          case .lighter: return solidLighter
          case .destinationOut: return solidDestOut
          case .exactOver:
            guard let solidExactOver else { throw Failure.unsupported }
            return solidExactOver
          }
        } else if unmapped {
          switch blend {
          case .over: return unmappedOver
          case .lighter: return unmappedLighter
          case .destinationOut: return unmappedDestOut
          case .exactOver: break
          }
        }
      }
      switch blend {
      case .over: return over
      case .exactOver:
        guard let exactOver else { throw Failure.unsupported }
        return exactOver
      case .lighter: return lighter
      case .destinationOut: return destinationOut
      }
    }
    func flushBatch() throws {
      guard let flushed = batch, let e = encoder else { return }
      batch = nil
      let isSolid = flushed.texture == nil
      let isUnmapped = !isSolid && !flushed.usesArena
      let useOpaque = options.fastPipelines && flushed.opaque && flushed.blend == .over
      if useOpaque { opaquePipelineDraws += 1 }
      bindPipeline(try pipeline(for: flushed.blend, solid: isSolid, unmapped: isUnmapped, opaque: useOpaque), on: e)
      flushed.items.withUnsafeBytes { e.setVertexBytes($0.baseAddress!, length: $0.count, index: 0) }
      if !options.fastPipelines || flushed.usesArena || (flushed.blend == .exactOver && !isSolid) {
        if options.fastPipelines, let arena {
          e.setFragmentBuffer(arena, offset: 0, index: 0)
        } else {
          var unused: UInt32 = 0
          e.setFragmentBytes(&unused, length: 4, index: 0)
        }
      }
      if let tex = flushed.texture {
        bindTexture0(tex, on: e)
      }
      if flushed.hasFill && flushed.hasSprite { mergedFillBatches += 1 }
      e.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4, instanceCount: flushed.count)
      drawCalls += 1
      if flushed.count > 1 {
        instancedDraws += 1
        instancedSprites += flushed.count
      }
    }
    func bindPipeline(_ pipeline: MTLRenderPipelineState, on e: MTLRenderCommandEncoder) {
      if reuseBindings {
        let identity = ObjectIdentifier(pipeline)
        if boundPipeline == identity {
          pipelineBindSkips += 1
          return
        }
        boundPipeline = identity
        boundTexture0 = nil
      }
      e.setRenderPipelineState(pipeline)
      pipelineBinds += 1
    }
    func bindTexture0(_ texture: MTLTexture, on e: MTLRenderCommandEncoder) {
      if reuseBindings {
        let identity = ObjectIdentifier(texture)
        if boundTexture0 == identity {
          texture0BindSkips += 1
          return
        }
        boundTexture0 = identity
      }
      e.setFragmentTexture(texture, index: 0)
      texture0Binds += 1
    }
    func begin(_ target: Target, clear: MTLClearColor? = nil) throws {
      if active == target { return }
      try end()
      let pass = MTLRenderPassDescriptor()
      let c = pass.colorAttachments[0]!
      guard let output = renderTexture(target, s) else { throw Failure.unsupported }
      c.texture = output
      c.loadAction = clear != nil ? .clear : .load
      c.clearColor = clear ?? MTLClearColorMake(0, 0, 0, 0)
      c.storeAction = .store
      guard let e = buffer.makeRenderCommandEncoder(descriptor: pass) else {
        throw Failure.unavailable
      }
      canvasPasses += 1
      if clear == nil { canvasLoads += 1 }
      encoder = e
      active = target
      var size = SIMD2(Float(output.width), Float(output.height))
      e.setVertexBytes(&size, length: 8, index: 1)
    }
    func draw(
      _ target: Target, _ x: Int, _ y: Int, _ a: Int, _ b: Int,
      _ texture: MTLTexture?, _ color: SIMD4<Float>, _ blend: Blend = .over, uv: SIMD4<Float> = SIMD4(0, 0, 1, 1),
      map: MetalSpriteGeometry? = nil, opaque: Bool = false
    ) throws {
      try begin(target)
      let quad = SIMD4(Float(x), Float(y), Float(x + a), Float(y + b))
      let isSolid = texture == nil
      let resolvedTex = texture ?? (asset ?? s.blur)
      let wantOpaque = options.fastPipelines && opaque && blend == .over && (a * b >= 131_072)
      let selected = try pipeline(for: blend, solid: isSolid, unmapped: !isSolid && map == nil, opaque: wantOpaque)
      // Each mapped instance carries a word offset in its unused UV field.
      // Keep the single-draw path for offsets outside Float's exact integer range.
      if options.fastPipelines, map == nil || arenaOffset / 4 <= 1 << 24 {
        var bounds = uv
        if let map {
          guard let arena, arenaOffset + map.indexBytes <= arena.length else { throw Failure.unsupported }
          bounds.x = Float(arenaOffset / 4)
          map.writeIndices(into: arena.contents() + arenaOffset)
          arenaOffset += map.indexBytes
          mappedInstances += 1
        }
        let canMerge: Bool
        if let open = batch, open.blend == blend, open.count < maxInstances {
          let opaqueCompat: Bool
          if !options.fastPipelines || blend != .over {
            opaqueCompat = true
          } else if open.opaque {
            opaqueCompat = opaque
          } else {
            opaqueCompat = !wantOpaque
          }
          if !opaqueCompat {
            canMerge = false
          } else if options.fastPipelines {
            if isSolid {
              // Do not merge solidExactOver with textured exactOver.
              canMerge = blend != .exactOver || open.texture == nil
            } else {
              canMerge = (open.texture == nil && blend != .exactOver) || open.texture === texture
            }
          } else {
            canMerge = open.texture === resolvedTex
          }
        } else {
          canMerge = false
        }
        if !canMerge {
          try flushBatch()
          batch = Batch(blend: blend, texture: options.fastPipelines ? texture : resolvedTex,
                        usesArena: map != nil, hasFill: isSolid, hasSprite: !isSolid,
                        opaque: wantOpaque, items: [])
        } else {
          if options.fastPipelines && !isSolid && batch!.texture == nil {
            batch!.texture = texture
          }
          if map != nil { batch!.usesArena = true }
          if isSolid { batch!.hasFill = true } else { batch!.hasSprite = true }
        }
        batch!.items.append(quad)
        batch!.items.append(bounds)
        batch!.items.append(color)
        return
      }
      try flushBatch()
      let vertices = [quad, uv, color]
      let e = encoder!
      if wantOpaque { opaquePipelineDraws += 1 }
      bindPipeline(selected, on: e)
      vertices.withUnsafeBytes { e.setVertexBytes($0.baseAddress!, length: $0.count, index: 0) }
      if let map {
        guard let arena, arenaOffset + map.indexBytes <= arena.length else { throw Failure.unsupported }
        map.writeIndices(into: arena.contents() + arenaOffset)
        e.setFragmentBuffer(arena, offset: arenaOffset, index: 0)
        arenaOffset += map.indexBytes
      } else if !options.fastPipelines || (!isSolid && blend == .exactOver) {
        var unused: UInt32 = 0
        e.setFragmentBytes(&unused, length: 4, index: 0)
      }
      if !options.fastPipelines || !isSolid {
        bindTexture0(resolvedTex, on: e)
      }
      e.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
      drawCalls += 1
    }
    if fresh {
      try begin(.source, clear: MTLClearColorMake(0, 0, 0, 0))
      try begin(.destination, clear: MTLClearColorMake(0, 0, 0, 0))
    }
    if !uploads.isEmpty {
      try end()
      guard uploads.count <= 3 + cached.count else { throw Failure.unavailable }
      var blitEncoder: MTLBlitCommandEncoder?
      defer { blitEncoder?.endEncoding() }
      for u in uploads {
        let dst: MTLTexture
        var idleCached = false
        switch u.slot {
        case .source: dst = s.source
        case .destination: dst = s.destination
        case .sprite:
          guard let asset else { throw Failure.unsupported }
          dst = asset
        case .cached(let id):
          guard let texture = cached[id] else { throw Failure.unsupported }
          dst = texture
          idleCached = isIdle(id)
        }
        guard u.width > 0, u.height > 0, u.x >= 0, u.y >= 0,
              u.x <= dst.width - u.width, u.y <= dst.height - u.height,
              u.pixels.count == u.width * u.height * 4 else { throw Failure.unsupported }
        if options.fastPipelines, idleCached, dst.storageMode == .shared {
          u.pixels.withUnsafeBytes {
            dst.replace(region: MTLRegionMake2D(u.x, u.y, u.width, u.height), mipmapLevel: 0,
                        withBytes: $0.baseAddress!, bytesPerRow: u.width * 4)
          }
          directTextureUploads += 1
          ledger.update {
            $0.uploads += 1
            $0.uploadBytes += u.pixels.count
          }
          continue
        }
        let staging = u.pixels.withUnsafeBytes {
          queue.device.makeBuffer(bytes: $0.baseAddress!, length: $0.count, options: .storageModeShared)
        }
        guard let staging else { throw Failure.unavailable }
        stagingBytes += staging.allocatedSize
        if options.fastPipelines {
          if blitEncoder == nil {
            guard let enc = buffer.makeBlitCommandEncoder() else { throw Failure.unavailable }
            blitEncoder = enc
          }
          blitEncoder!.copy(from: staging, sourceOffset: 0, sourceBytesPerRow: u.width * 4,
                            sourceBytesPerImage: u.pixels.count,
                            sourceSize: MTLSize(width: u.width, height: u.height, depth: 1),
                            to: dst, destinationSlice: 0, destinationLevel: 0,
                            destinationOrigin: MTLOrigin(x: u.x, y: u.y, z: 0))
          directTextureUploads += 1
        } else {
          let pass = MTLRenderPassDescriptor()
          let color = pass.colorAttachments[0]!
          color.texture = dst
          color.loadAction = u.width == dst.width && u.height == dst.height ? .dontCare : .load
          color.storeAction = .store
          guard let uploadEncoder = buffer.makeRenderCommandEncoder(descriptor: pass)
          else { throw Failure.unavailable }
          var region = SIMD4(UInt32(u.x), UInt32(u.y), UInt32(u.width), UInt32(u.height))
          uploadEncoder.setRenderPipelineState(upload)
          uploadEncoder.setScissorRect(MTLScissorRect(x: u.x, y: u.y, width: u.width, height: u.height))
          uploadEncoder.setFragmentBuffer(staging, offset: 0, index: 0)
          uploadEncoder.setFragmentBytes(&region, length: MemoryLayout.size(ofValue: region), index: 1)
          uploadEncoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
          uploadEncoder.endEncoding()
        }
        ledger.update {
          $0.uploads += 1
          $0.uploadBytes += u.pixels.count
        }
      }
      blitEncoder?.endEncoding()
      blitEncoder = nil
    }
    let sample = SIMD4<Float>(-1, 0, 0, 1)
    var lastRaster: (MetalRasterSource, MTLTexture)?
    var lastText: (MetalTextMask, MTLTexture)?
    let scheduledOps: [Op]
    if options.fastPipelines && ops.count > 2 {
      var grouped = [Op]()
      grouped.reserveCapacity(ops.count)
      var order = [Int]()
      var buckets = [Int: [Op]]()
      var written = Set<Int>()
      var read = Set<Int>()
      var origSwitches = 0
      var lastBuffered: Int? = nil
      func flushGrouped() {
        if order.count > 1 && origSwitches > order.count - 1 {
          passGroupingSavedSwitches += origSwitches - (order.count - 1)
        }
        for id in order {
          if let list = buckets[id] { grouped.append(contentsOf: list) }
        }
        order.removeAll(keepingCapacity: true)
        buckets.removeAll(keepingCapacity: true)
        written.removeAll(keepingCapacity: true)
        read.removeAll(keepingCapacity: true)
        origSwitches = 0
        lastBuffered = nil
      }
      for op in ops {
        let dstTarget: Target?
        let srcCached: Int?
        switch op {
        case .fill(let t, _, _, _, _, _, _), .exactFill(let t, _, _, _, _, _),
             .raster(let t, _, _), .mask(let t, _), .paintedMask(let t, _),
             .shadow(let t, _), .text(let t, _), .sprite(let t, _, _):
          dstTarget = t; srcCached = nil
        case .mapped(let t, let id, _, _, _), .cached(let t, let id, _, _, _, _, _), .uvQuad(let t, let id, _, _, _, _, _, _, _):
          dstTarget = t; srcCached = id
        case .composite, .frosted:
          dstTarget = nil; srcCached = nil
        }
        if case .cached(let dstId) = dstTarget {
          if let s = srcCached, written.contains(s) { flushGrouped() }
          if read.contains(dstId) { flushGrouped() }
          if buckets[dstId] == nil {
            order.append(dstId)
            buckets[dstId] = [op]
          } else {
            buckets[dstId]!.append(op)
          }
          if let prev = lastBuffered, prev != dstId { origSwitches += 1 }
          lastBuffered = dstId
          written.insert(dstId)
          if let s = srcCached { read.insert(s) }
        } else {
          if !order.isEmpty { flushGrouped() }
          grouped.append(op)
        }
      }
      if !order.isEmpty { flushGrouped() }
      scheduledOps = grouped
    } else {
      scheduledOps = ops
    }
    for op in scheduledOps {
      switch op {
      case .raster, .fill, .exactFill, .sprite, .mapped, .cached, .uvQuad, .composite: break
      case .mask, .paintedMask, .shadow, .text, .frosted: try flushBatch()
      }
      switch op {
      case .raster(let target, let r, let blend):
        let texture: MTLTexture
        if let (previous, cached) = lastRaster, previous.width == r.width, previous.height == r.height,
           previous.pixels == r.pixels {
          texture = cached
          ledger.update { $0.rasterHits += 1 }
        } else {
          texture = try Self.texture(queue.device, r.width, r.height, .shared)
          r.pixels.withUnsafeBytes {
            texture.replace(region: MTLRegionMake2D(0, 0, r.width, r.height), mipmapLevel: 0,
                            withBytes: $0.baseAddress!, bytesPerRow: r.width * 4)
          }
          lastRaster = (r, texture)
          stagingBytes += texture.allocatedSize
          ledger.update {
            $0.uploads += 1
            $0.uploadBytes += r.pixels.count
            $0.rasterUploads += 1
            $0.rasterBytes += r.pixels.count
          }
        }
        try draw(target, r.x, r.y, r.width, r.height, texture, sample, blend)
      case .mask(let target, let m):
        let identity = options.fastPipelines ? m.pathCoverageIdentity : nil
        let key = identity.map(ObjectIdentifier.init)
        let texture: MTLTexture
        var uploaded = true
        var origin = SIMD4<UInt32>.zero
        if let key, let cached = pathMaskTextures[key] {
          texture = cached.texture
          uploaded = false
          usedPathMasks.insert(key)
          ledger.update {
            $0.maskGPUHits += 1
            $0.maskGPUBytesSaved += m.coverage.count
          }
        } else if key == nil, let packed = packMask(m) {
          (texture, origin) = packed
          ledger.update { $0.packedMasks += 1 }
        } else {
          let desc = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .r8Unorm, width: m.width, height: m.height, mipmapped: false)
          desc.storageMode = .shared
          desc.usage = .shaderRead
          guard let made = queue.device.makeTexture(descriptor: desc) else { throw Failure.unavailable }
          texture = made
          if let identity, let key, made.allocatedSize <= pathMaskGPUByteLimit {
            while pathMaskTextures.count >= 256 ||
                  made.allocatedSize > pathMaskGPUByteLimit - metrics.maskGPUResidentBytes {
              guard evictPathMask() else { break }
            }
            if pathMaskTextures.count < 256 &&
               made.allocatedSize <= pathMaskGPUByteLimit - metrics.maskGPUResidentBytes {
              pathMaskTextures[key] = PathMaskTexture(identity: identity, texture: made, lastUse: 0)
              usedPathMasks.insert(key)
              ledger.update { $0.maskGPUResidentBytes += made.allocatedSize }
            } else {
              stagingBytes += made.allocatedSize
            }
          } else {
            stagingBytes += made.allocatedSize
          }
          m.coverage.withUnsafeBytes {
            texture.replace(region: MTLRegionMake2D(0, 0, m.width, m.height), mipmapLevel: 0,
                            withBytes: $0.baseAddress!, bytesPerRow: m.width)
          }
        }
        if uploaded {
          ledger.update {
            $0.uploads += 1
            $0.uploadBytes += m.coverage.count
            $0.maskUploads += 1
            $0.maskBytes += m.coverage.count
          }
        }
        try begin(target)
        var uniforms = (SIMD4<UInt32>(UInt32(m.x), UInt32(m.y), UInt32(m.width), UInt32(m.height)),
                        SIMD4<UInt32>(UInt32(m.paint.x), UInt32(m.paint.y), UInt32(m.paint.z), UInt32(m.paint.w)), origin)
        let e = encoder!
        bindPipeline(masked, on: e)
        withUnsafeBytes(of: &uniforms) {
          e.setVertexBytes($0.baseAddress!, length: $0.count, index: 0)
          e.setFragmentBytes($0.baseAddress!, length: $0.count, index: 0)
        }
        bindTexture0(texture, on: e)
        e.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
        drawCalls += 1
      case .paintedMask(let target, let m):
        let paintDesc = MTLTextureDescriptor.texture2DDescriptor(
          pixelFormat: .rgba8Uint, width: m.width, height: m.height, mipmapped: false)
        paintDesc.storageMode = .shared
        paintDesc.usage = .shaderRead
        guard let paints = queue.device.makeTexture(descriptor: paintDesc) else { throw Failure.unavailable }
        m.paints.withUnsafeBytes {
          paints.replace(region: MTLRegionMake2D(0, 0, m.width, m.height), mipmapLevel: 0,
                         withBytes: $0.baseAddress!, bytesPerRow: m.width * 4)
        }
        ledger.update {
          $0.uploads += 1
          $0.uploadBytes += m.paints.count
          $0.paintedMasks += 1
          $0.paintedBytes += m.paints.count
        }
        try begin(target)
        var uniforms = (SIMD4<UInt32>(UInt32(m.x), UInt32(m.y), UInt32(m.width), UInt32(m.height)), SIMD4<UInt32>(0, 0, 0, 0))
        let e = encoder!
        bindPipeline(try lazyPaintedMasked ?? paintedMaskedPipeline(), on: e)
        withUnsafeBytes(of: &uniforms) {
          e.setVertexBytes($0.baseAddress!, length: $0.count, index: 0)
          e.setFragmentBytes($0.baseAddress!, length: $0.count, index: 0)
        }
        bindTexture0(paints, on: e)
        e.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
        drawCalls += 1
      case .shadow(let target, let l):
        let desc = MTLTextureDescriptor.texture2DDescriptor(
          pixelFormat: .rgba8Uint, width: l.width, height: l.height, mipmapped: false)
        desc.storageMode = .shared
        desc.usage = .shaderRead
        guard let texture = queue.device.makeTexture(descriptor: desc) else { throw Failure.unavailable }
        l.pixels.withUnsafeBytes {
          texture.replace(region: MTLRegionMake2D(0, 0, l.width, l.height), mipmapLevel: 0,
                          withBytes: $0.baseAddress!, bytesPerRow: l.width * 4)
        }
        ledger.update {
          $0.uploads += 1
          $0.uploadBytes += l.pixels.count
          $0.shadowUploads += 1
          $0.shadowBytes += l.pixels.count
        }
        try begin(target)
        var uniforms = SIMD4<UInt32>(UInt32(l.x), UInt32(l.y), UInt32(l.width), UInt32(l.height))
        let e = encoder!
        bindPipeline(try lazyShadowed ?? shadowedPipeline(), on: e)
        e.setVertexBytes(&uniforms, length: MemoryLayout.size(ofValue: uniforms), index: 0)
        e.setFragmentBytes(&uniforms, length: MemoryLayout.size(ofValue: uniforms), index: 0)
        bindTexture0(texture, on: e)
        e.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
        drawCalls += 1
      case .text(let target, let m):
        let identity = m.cacheIdentity
        let key = identity?.id
        let texture: MTLTexture
        if let key, let cached = textMaskTextures[key], cached.identity === identity {
          texture = cached.texture
          usedTextMasks.insert(key)
          ledger.update { $0.textHits += 1 }
        } else if let (previous, cached) = lastText, previous.width == m.width, previous.height == m.height,
           previous.texels == m.texels {
          texture = cached
          ledger.update { $0.textHits += 1 }
        } else {
          let desc = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .rgba8Uint, width: m.width, height: m.height, mipmapped: false)
          desc.storageMode = .shared
          desc.usage = .shaderRead
          guard let made = queue.device.makeTexture(descriptor: desc) else { throw Failure.unavailable }
          m.texels.withUnsafeBytes {
            made.replace(region: MTLRegionMake2D(0, 0, m.width, m.height), mipmapLevel: 0,
                         withBytes: $0.baseAddress!, bytesPerRow: m.width * 4)
          }
          texture = made
          lastText = (m, made)
          var cachedInGPU = false
          if let identity, let key, textMaskTextures[key] == nil {
            let size = made.allocatedSize
            let textCap = min(textMaskGPUByteLimit, budgetLimit ?? textMaskGPUByteLimit)
            let fitsBudget: () -> Bool = {
              let withinCap = self.textMaskBytes + size <= textCap
              let withinTotal = budgetLimit.map { self.liveTextureBytes + size <= $0 } ?? true
              return self.textMaskTextures.count < self.textMaskGPUEntryLimit && withinCap && withinTotal
            }
            if size <= textCap && (budgetLimit.map { size <= $0 } ?? true) {
              while !fitsBudget() {
                guard evictTextMask() else { break }
              }
              if fitsBudget() {
                textMaskTextures[key] = TextMaskTexture(identity: identity, texture: made, lastUse: 0)
                usedTextMasks.insert(key)
                textMaskBytes += size
                addTextureBytes(size)
                ledger.update { $0.textGPUResidentBytes += size }
                cachedInGPU = true
              }
            }
          }
          if !cachedInGPU {
            stagingBytes += made.allocatedSize
          }
          ledger.update {
            $0.uploads += 1
            $0.uploadBytes += m.texels.count
            $0.textUploads += 1
            $0.textBytes += m.texels.count
          }
        }
        try begin(target)
        var quad = [SIMD4(Float(m.x), Float(m.y), Float(m.x + m.width), Float(m.y + m.height)), SIMD4<Float>(0, 0, 0, 0), SIMD4<Float>(-1, 0, 0, 1)]
        var paint = m.paint
        let e = encoder!
        bindPipeline(try lazyText ?? textPipeline(), on: e)
        quad.withUnsafeMutableBytes { e.setVertexBytes($0.baseAddress!, length: $0.count, index: 0) }
        bindTexture0(texture, on: e)
        e.setFragmentBytes(&paint, length: MemoryLayout<MetalTextMask.Paint>.stride, index: 0)
        e.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
        drawCalls += 1
      case .fill(let target, let x, let y, let a, let b, let rgba, let blend):
        // Only replace an opening draw. Splitting a live pass would force an extra store.
        if options.fastPipelines, active != target, blend == .over, rgba.w == 255,
           x == 0, y == 0, let output = renderTexture(target, s), a == output.width, b == output.height {
          try begin(target, clear: MTLClearColorMake(
            Double(rgba.x) / 255, Double(rgba.y) / 255, Double(rgba.z) / 255, 1))
          opaquePassClears += 1
          continue
        }
        let c = SIMD4<Float>(rgba)
        let premultiplied = (c * SIMD4(c.w, c.w, c.w, 255) / 255).rounded(.toNearestOrAwayFromZero) / 255
        try draw(target, x, y, a, b, nil, premultiplied, blend, opaque: blend == .over && rgba.w == 255)
      case .exactFill(let target, let x, let y, let a, let b, let premulBytes):
        let color = SIMD4<Float>(premulBytes) / 255
        exactFillDraws += 1
        try draw(target, x, y, a, b, nil, color, options.exactBlending ? .over : .exactOver)
      case .sprite(let target, let x, let y):
        guard let asset else { throw Failure.unsupported }
        try draw(target, x, y, asset.width, asset.height, asset, sample)
      case .mapped(let target, let id, let alpha, let map, let rawBlend):
        guard let texture = cached[id] else { throw Failure.unsupported }
        let x = map.x.pixels, y = map.y.pixels
        let opaqueSrc = options.fastPipelines && alpha == 255 && map.paintAlpha == nil && opaqueCached.contains(id)
        if opaqueSrc && rawBlend == .exactOver { opaqueExactBypasses += 1 }
        let blend: Blend = (opaqueSrc && rawBlend == .exactOver) ? .over : rawBlend
        let exact = blend == .exactOver
        if exact { try end() }
        if options.fastPipelines && !map.perPixel && !map.swapped
            && axisFastUV(map.x, texSize: texture.width) && axisFastUV(map.y, texSize: texture.height) {
          let uvEps = options.fastAxisUV ? 1e-4 : 0.0
          let (u0, u1) = map.x.uvEndpoints(eps: uvEps)
          let (v0, v1) = map.y.uvEndpoints(eps: uvEps)
          let invW = 1.0 / Float(texture.width), invH = 1.0 / Float(texture.height)
          let uvRect = SIMD4(u0 * invW, v0 * invH, u1 * invW, v1 * invH)
          let paint = SIMD4<Float>(-1, 0, 0, map.paintAlpha ?? Float(alpha) / 255)
          fastUVMapped += 1
          try draw(target, x.lowerBound, y.lowerBound, x.count, y.count, texture, paint, blend, uv: uvRect, opaque: opaqueSrc)
        } else {
          let paint = SIMD4<Float>(map.perPixel ? -4 : map.swapped ? -3 : -2, Float(x.lowerBound), Float(y.lowerBound), map.paintAlpha ?? Float(alpha) / 255)
          try draw(target, x.lowerBound, y.lowerBound, x.count, y.count, texture, paint, blend, map: map, opaque: opaqueSrc)
        }
        if exact { try end() }
      case .cached(let target, let id, let x, let y, let alpha, let r, let rawBlend):
        guard let texture = cached[id] else { throw Failure.unsupported }
        let bounds = SIMD4(Float(r.x), Float(r.y), Float(r.x + r.width), Float(r.y + r.height))
        let size = SIMD4(Float(texture.width), Float(texture.height), Float(texture.width), Float(texture.height))
        let opaqueSrc = options.fastPipelines && alpha == 255 && opaqueCached.contains(id)
        if opaqueSrc && rawBlend == .exactOver { opaqueExactBypasses += 1 }
        let blend: Blend = (opaqueSrc && rawBlend == .exactOver) ? .over : rawBlend
        let exact = blend == .exactOver
        if exact { try end() }
        try draw(target, x, y, r.width * r.scale, r.height * r.scale, texture, SIMD4(-1, 0, 0, Float(alpha) / 255), blend, uv: bounds / size, opaque: opaqueSrc)
        if exact { try end() }
      case .uvQuad(let target, let id, let x, let y, let a, let b, let alpha, let uv, let blend):
        guard let texture = cached[id] else { throw Failure.unsupported }
        try draw(target, x, y, a, b, texture, SIMD4(-1, 0, 0, alpha), blend, uv: uv)
      case .composite(let sigma, let mode):
        if sigma > 0 {
          try end()
          guard let input = CIImage(mtlTexture: s.source, options: [.colorSpace: NSNull()]),
            let filter = CanvasFilter(encoded: [0, sigma])
          else { throw Failure.unavailable }
          // Full-size source and target. Stock CI coordinates put row zero at the top.
          let region = CGRect(x: 0, y: 0, width: w, height: h)
          let flip = CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: 0, ty: region.maxY)
          let canvas = input.transformed(by: flip).cropped(to: region)
          let output = filter.apply(to: canvas, region: region).transformed(by: flip)
          context.render(
            output, to: s.blur, commandBuffer: buffer,
            bounds: region, colorSpace: CGColorSpaceCreateDeviceRGB())
        }
        try draw(.destination, 0, 0, w, h, sigma > 0 ? s.blur : s.source, sample, mode == .lighter ? .lighter : .over)
      case .frosted(let f):
        guard let texture = cached[f.source], f.region.fits(s.blur.width, s.blur.height),
              let filter = CanvasFilter(encoded: [0, f.sigma]),
              let input = CIImage(mtlTexture: texture, options: [.colorSpace: NSNull()])
        else { throw Failure.unsupported }
        try end()
        // The CPU filter sees the canvas as a bitmap whose row zero is the top, in Core Image's bottom-left space.
        // Put the sprite where it sits on that canvas, crop to the CPU's region, blur, then flip the region into
        // top-left texture rows at the origin of the blur texture.
        let rw = f.region.width, rh = f.region.height
        let flipSprite = CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: 0, ty: CGFloat(texture.height))
        let placed = input.transformed(by: flipSprite)
          .transformed(by: CGAffineTransform(translationX: CGFloat(f.x), y: CGFloat(h - f.y - texture.height)))
        let ciRegion = CGRect(x: f.region.x, y: h - f.region.y - rh, width: rw, height: rh)
        // The CPU blurs a bitmap that is exactly the region, with clear pixels around the sprite. Match that extent.
        let padded = placed.composited(over: CIImage(color: CIColor(red: 0, green: 0, blue: 0, alpha: 0)))
        let blurred = filter.apply(to: padded.cropped(to: ciRegion), region: ciRegion)
        let local = blurred.transformed(by: CGAffineTransform(translationX: -ciRegion.minX, y: -ciRegion.minY))
        let staged = local.transformed(by: CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: 0, ty: CGFloat(rh)))
        context.render(staged, to: s.blur, commandBuffer: buffer,
                       bounds: CGRect(x: 0, y: 0, width: rw, height: rh), colorSpace: CGColorSpaceCreateDeviceRGB())
        var coverage = s.blur
        if let bytes = f.coverage {
          let desc = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .r8Unorm, width: rw, height: rh, mipmapped: false)
          desc.storageMode = .shared
          desc.usage = .shaderRead
          guard let made = queue.device.makeTexture(descriptor: desc) else { throw Failure.unavailable }
          bytes.withUnsafeBytes {
            made.replace(region: MTLRegionMake2D(0, 0, rw, rh), mipmapLevel: 0,
                         withBytes: $0.baseAddress!, bytesPerRow: rw)
          }
          coverage = made
          ledger.update {
            $0.uploads += 1
            $0.uploadBytes += bytes.count
            $0.maskUploads += 1
            $0.maskBytes += bytes.count
          }
        }
        ledger.update { $0.frostedDraws += 1 }
        try begin(.destination)
        var uniforms = (SIMD4<UInt32>(UInt32(f.region.x), UInt32(f.region.y), UInt32(rw), UInt32(rh)),
                        SIMD4<UInt32>(f.coverage == nil ? 0 : 1, 0, 0, 0))
        let e = encoder!
        bindPipeline(try lazyFrosted ?? frostedPipeline(), on: e)
        withUnsafeBytes(of: &uniforms) {
          e.setVertexBytes($0.baseAddress!, length: $0.count, index: 0)
          e.setFragmentBytes($0.baseAddress!, length: $0.count, index: 0)
        }
        bindTexture0(s.blur, on: e)
        e.setFragmentTexture(coverage, index: 1)
        e.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
        drawCalls += 1
      }
    }
    try end()
    ledger.update { $0.maskAtlasPages += maskPageCount }
    // Keep synchronous fallback flushes eager so a CPU draw does not need another submission.
    let deferred = onDemandSnapshot || (options.fastPipelines && present != nil)
    if !deferred { try encodeSnapshot(s, on: buffer) }
    try ledger.check()
    // Borrow history on this buffer only. Acquisition can block, so keep it outside admission.
    let encoded = present?(buffer, s.destination)
    hooks.beforeAdmission?()
    let serial = metrics.submitted + 1
    func touch(_ target: Target) { if case .cached(let id) = target { lastUse[id] = serial } }
    for op in ops {
      switch op {
      case .fill(let target, _, _, _, _, _, _), .exactFill(let target, _, _, _, _, _), .sprite(let target, _, _),
           .raster(let target, _, _), .mask(let target, _), .text(let target, _),
           .shadow(let target, _), .paintedMask(let target, _):
        touch(target)
      case .cached(let target, let id, _, _, _, _, _), .mapped(let target, let id, _, _, _), .uvQuad(let target, let id, _, _, _, _, _, _, _):
        touch(target)
        lastUse[id] = serial
      case .frosted(let sprite):
        lastUse[sprite.source] = serial
      case .composite: break
      }
    }
    for upload in uploads { if case .cached(let id) = upload.slot { lastUse[id] = serial } }
    try ledger.admit(buffer, arena: arena, mappedDraws: mappedCount, stagingBytes: stagingBytes, completion: hooks.completion)
    for key in usedPathMasks { pathMaskTextures[key]?.lastUse = serial }
    for key in usedTextMasks { textMaskTextures[key]?.lastUse = serial }
    admitted = true
    snapshotPending = deferred
    ledger.update {
      $0.drawPipelineBinds += pipelineBinds
      $0.drawPipelineBindSkips += pipelineBindSkips
      $0.drawTexture0Binds += texture0Binds
      $0.drawTexture0BindSkips += texture0BindSkips
      $0.canvasPasses += canvasPasses
      $0.canvasLoads += canvasLoads
      $0.opaquePassClears += opaquePassClears
      $0.drawCalls += drawCalls
      $0.instancedDraws += instancedDraws
      $0.instancedSprites += instancedSprites
      if deferred {
        $0.skippedSnapshots += 1
        $0.skippedSnapshotBytes += w * h * 4
      } else {
        $0.proxyBlits += 1
        $0.proxyBytes += w * h * 4
      }
      if let encoded {
        if encoded { $0.encodedOutputs += 1 } else { $0.missedOutputs += 1 }
      }
    }
    fresh = false
    return encoded ?? false
  }

  func size(of target: Target) -> (width: Int, height: Int)? {
    guard let surfaces else { return nil }
    guard let t = renderTexture(target, surfaces) else { return nil }
    return (t.width, t.height)
  }

  private func encodeSnapshot(_ s: Surfaces, on buffer: MTLCommandBuffer) throws {
    let w = s.destination.width
    let h = s.destination.height
    // Keep the readback linear. The texture copy path produced corrupt tiles on partial updates.
    guard let copy = buffer.makeComputeCommandEncoder() else { throw Failure.unavailable }
    copy.setComputePipelineState(snapshotPipeline)
    copy.setTexture(s.destination, index: 0)
    copy.setBuffer(s.snapshot, offset: 0, index: 0)
    copy.dispatchThreadgroups(MTLSize(width: (w + 7) / 8, height: (h + 7) / 8, depth: 1),
                             threadsPerThreadgroup: MTLSize(width: 8, height: 8, depth: 1))
    copy.endEncoding()
  }

  private func materializeSnapshot(_ s: Surfaces) throws {
    guard let buffer = queue.makeCommandBuffer() else { throw Failure.unavailable }
    try encodeSnapshot(s, on: buffer)
    ledger.update {
      $0.proxyBlits += 1
      $0.proxyBytes += s.destination.width * s.destination.height * 4
      $0.snapshotReadSubmissions += 1
      $0.waits += 1
    }
    buffer.commit()
    buffer.waitUntilCompleted()
    guard buffer.status == .completed else {
      ledger.recordDeviceFailure()
      throw Failure.deviceFailure
    }
    snapshotPending = false
  }

  // Latest-only synchronous observation. The next commit overwrites the snapshot.
  func readback(straight: Bool = false, target: Target = .destination) throws -> [UInt8] {
    guard let surfaces else { throw Failure.disposed }
    guard let t = renderTexture(target, surfaces) else { throw Failure.unsupported }
    try drain()
    var bytes = [UInt8](repeating: 0, count: t.width * t.height * 4)
    if fresh { return bytes }
    if target == .destination {
      if snapshotPending { try materializeSnapshot(surfaces) }
      bytes.withUnsafeMutableBytes { out in
        out.baseAddress!.copyMemory(from: surfaces.snapshot.contents(), byteCount: out.count)
      }
    } else {
      t.getBytes(&bytes, bytesPerRow: t.width * 4, from: MTLRegionMake2D(0, 0, t.width, t.height), mipmapLevel: 0)
    }
    ledger.update {
      $0.readbacks += 1
      $0.readBytes += bytes.count
      if straight { $0.cpuAssists += 1 }
    }
    if straight {
      measureAssist(.straightenReadback) {
        for i in stride(from: 0, to: bytes.count, by: 4) {
          let a = Int(bytes[i + 3])
          if a == 0 || a == 255 { continue }
          for j in i...i + 2 { bytes[j] = UInt8(clamping: (Int(bytes[j]) * 255 + a / 2) / a) }
        }
      }
    }
    return bytes
  }
}
