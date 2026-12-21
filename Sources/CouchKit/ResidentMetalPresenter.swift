import Foundation
import Metal
import QuartzCore

private let presenterShader = """
  #include <metal_stdlib>
  using namespace metal;
  struct Vertex { float4 position [[position]]; float2 uv; };
  vertex Vertex screenVertex(uint id [[vertex_id]]) {
    float2 uv = float2(id & 1, id >> 1);
    return {float4(uv * float2(2,-2) + float2(-1,1), 0, 1), uv};
  }
  fragment float4 screenFragmentNearest(Vertex in [[stage_in]], texture2d<float> image [[texture(0)]]) {
    constexpr sampler s(filter::nearest, address::clamp_to_edge);
    return image.sample(s, in.uv);
  }
  fragment float4 screenFragmentLinear(Vertex in [[stage_in]], texture2d<float> image [[texture(0)]]) {
    constexpr sampler s(filter::linear, address::clamp_to_edge);
    return image.sample(s, in.uv);
  }
  """

/// Serial producer. The host configures a BGRA8 layer and updates drawableSize in backing pixels.
/// Supply submit([], present: ...) to redisplay current history after a miss or a layout change.
final class ResidentMetalPresenter {
  private let pipelineArchive: MetalPipelineArchive
  private let nearestPipeline: MTLRenderPipelineState
  private let linearPipeline: MTLRenderPipelineState
  private let compositeBackground: Bool

  var device: MTLDevice { nearestPipeline.device }
  var pipelineArchiveStats: MetalPipelineArchive.Stats { pipelineArchive.stats }

  init(
    device: MTLDevice,
    compositeBackground: Bool = false,
    pipelineCacheDirectory: URL? = nil
  ) throws {
    self.compositeBackground = compositeBackground
    let archive = MetalPipelineArchive(
      device: device,
      scope: "presenter",
      descriptorTags: [
        "color=\(MTLPixelFormat.bgra8Unorm.rawValue)",
      ],
      shaderSources: [presenterShader],
      cacheDirectory: pipelineCacheDirectory ?? MetalPipelineArchive.defaultPresenterCacheDirectory
    )
    self.pipelineArchive = archive
    let library = try device.makeLibrary(source: presenterShader, options: nil)
    func makePipeline(fragment: String) throws -> MTLRenderPipelineState {
      guard let vertexFunction = library.makeFunction(name: "screenVertex"),
            let fragmentFunction = library.makeFunction(name: fragment)
      else { throw ResidentMetalCanvas.Failure.unavailable }
      let descriptor = MTLRenderPipelineDescriptor()
      descriptor.vertexFunction = vertexFunction
      descriptor.fragmentFunction = fragmentFunction
      if let attachment = descriptor.colorAttachments[0] {
        attachment.pixelFormat = .bgra8Unorm
        if compositeBackground {
          attachment.isBlendingEnabled = true
          attachment.sourceRGBBlendFactor = .one
          attachment.sourceAlphaBlendFactor = .one
          attachment.destinationRGBBlendFactor = .oneMinusSourceAlpha
          attachment.destinationAlphaBlendFactor = .oneMinusSourceAlpha
        }
      }
      return try archive.makeRenderPipelineState(descriptor: descriptor)
    }
    nearestPipeline = try makePipeline(fragment: "screenFragmentNearest")
    linearPipeline = try makePipeline(fragment: "screenFragmentLinear")
    archive.persistIfNeeded()
  }

  /// Borrow a drawable only for this submission. A nil acquisition drops display work alone.
  func present(
    _ buffer: MTLCommandBuffer, _ history: MTLTexture,
    pixelated: Bool = true,
    clearColor: MTLClearColor = MTLClearColorMake(0, 0, 0, 1),
    acquire: () -> CAMetalDrawable?,
    presented: @escaping (CFTimeInterval) -> Void
  ) -> Bool {
    guard let drawable = acquire(),
          encode(buffer, history, into: drawable.texture, pixelated: pixelated, clearColor: clearColor) else {
      return false
    }
    #if !targetEnvironment(simulator)
    drawable.addPresentedHandler { presented($0.presentedTime) }
    #else
    buffer.addCompletedHandler { completed in
      guard completed.status == .completed else { return }
      presented(CACurrentMediaTime())
    }
    #endif
    buffer.present(drawable)
    return true
  }

  func encode(
    _ buffer: MTLCommandBuffer, _ history: MTLTexture, into target: MTLTexture,
    pixelated: Bool = true,
    clearColor: MTLClearColor = MTLClearColorMake(0, 0, 0, 1)
  ) -> Bool {
    let pipeline = pixelated ? nearestPipeline : linearPipeline
    guard target.pixelFormat == .bgra8Unorm, target.device === pipeline.device,
      history.device === pipeline.device, buffer.device === pipeline.device
    else { return false }
    let w = Double(target.width)
    let h = Double(target.height)
    let scale = min(w / Double(history.width), h / Double(history.height))
    let width = max(1, (Double(history.width) * scale).rounded())
    let height = max(1, (Double(history.height) * scale).rounded())
    let ox = floor((w - width) / 2), oy = floor((h - height) / 2)
    let coversAll = ox <= 0 && oy <= 0 && ox + width >= w && oy + height >= h
    let pass = MTLRenderPassDescriptor()
    let color = pass.colorAttachments[0]!
    color.texture = target
    color.loadAction = (!compositeBackground && coversAll) ? .dontCare : .clear
    color.clearColor = clearColor
    color.storeAction = .store
    guard let encoder = buffer.makeRenderCommandEncoder(descriptor: pass) else { return false }
    encoder.setViewport(
      MTLViewport(
        originX: ox, originY: oy,
        width: width, height: height, znear: 0, zfar: 1))
    encoder.setRenderPipelineState(pipeline)
    encoder.setFragmentTexture(history, index: 0)
    encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
    encoder.endEncoding()
    return true
  }
}
