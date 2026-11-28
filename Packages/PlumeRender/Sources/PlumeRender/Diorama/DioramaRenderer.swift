// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// DioramaRenderer: draws a sketch and its scene in miniature, from an orbit camera, with the same
// RenderEngine, brushes, shaders, bloom and environments as the painting space. It owns an engine of its
// own, so a preview never touches the sketch being painted.
//
// Two uses:
//   live       `render(into:camera:)` draws one frame into any texture (a CAMetalLayer drawable in the
//              Studio window), called from one thread at a time (the host's render queue);
//   still      `renderImage` / `pngData` draw a finished picture (sketchbook thumbnails, the thumbnail
//              saved inside a .tilt), blocking until every stroke has reached the GPU.
//
// `show` and `clear` may be called from any thread; drawing is confined to one thread at a time.

import CoreGraphics
import Foundation
import ImageIO
import Metal
import UniformTypeIdentifiers
import simd
import BrushKit

private let log = PlumeLogger("diorama")

/// Renders into whatever texture it is handed for the next frame (a drawable's), with its own depth buffer.
final class DioramaViewProvider: ViewProvider {
  var colorTexture: MTLTexture?
  var headPose = matrix_identity_float4x4
  var fovDegrees: Float = 34
  var present: ((MTLCommandBuffer) -> Void)?
  private let device: MTLDevice
  private var depthTexture: MTLTexture?

  init(device: MTLDevice) { self.device = device }

  var state: ProviderState { .running }
  func waitUntilRunning() {}

  func nextFrame() -> ProvidedFrame? {
    guard let color = colorTexture else { return nil }
    return DioramaFrame(target: makeTarget(color))
  }

  private func depth(matching color: MTLTexture) -> MTLTexture {
    if let d = depthTexture, d.width == color.width, d.height == color.height { return d }
    let desc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .depth32Float, width: color.width,
                                                        height: color.height, mipmapped: false)
    desc.usage = [.renderTarget, .shaderRead]
    desc.storageMode = .private
    let d = device.makeTexture(descriptor: desc)!
    d.label = "Plume.Diorama.depth"
    depthTexture = d
    return d
  }

  private func makeTarget(_ color: MTLTexture) -> RenderTarget {
    let aspect = Float(color.width) / Float(max(color.height, 1))
    let view = RenderView(viewFromWorld: headPose.inverse,
                          projection: OffscreenViewProvider.projection(fovDegrees: fovDegrees, aspect: aspect),
                          viewport: MTLViewport(originX: 0, originY: 0, width: Double(color.width),
                                                height: Double(color.height), znear: 0, zfar: 1))
    let present = present
    return RenderTarget(layout: .dedicated, colorTextures: [color], depthTextures: [depth(matching: color)],
                        rateMaps: [], views: [view], originFromDevice: headPose, presentationTime: 0,
                        encodePresent: { cb in present?(cb) })
  }
}

private final class DioramaFrame: ProvidedFrame {
  let target: RenderTarget
  init(target: RenderTarget) { self.target = target }
  func beginUpdate() {}
  func endUpdate() {}
  func waitUntilOptimalInput() {}
  var trackableAnchorTime: TimeInterval { 0 }
  func beginSubmission() -> [RenderTarget] { [target] }
  func endSubmission() {}
}

public final class DioramaRenderer: @unchecked Sendable {
  public let renderDevice: RenderDevice
  public let engine: RenderEngine

  /// The colour format `render(into:)` expects (a CAMetalLayer's `pixelFormat`).
  public static let colorFormat: MTLPixelFormat = .bgra8Unorm_srgb

  private let lock = NSLock()
  private var _framing = DioramaFraming(boundsMin: .zero, boundsMax: .zero)
  private var expectedStrokes = 0
  private var clockMs: UInt32 = 0
  private var environmentWanted = false
  private let provider: DioramaViewProvider

  /// - Parameters:
  ///   - renderDevice: share the painting engine's device and shader library, or nil for a device of its own.
  ///   - textureRoot: brush textures folder (the app's `Brushes` resources); nil finds the default.
  public init(renderDevice: RenderDevice? = nil, textureRoot: URL? = nil, catalog: BrushCatalog? = nil) throws {
    let rd = try renderDevice ?? RenderDevice(textureRoot: textureRoot)
    self.renderDevice = rd
    var settings = RenderSettings()
    settings.immersion = .full
    settings.placement = .fixed(matrix_identity_float4x4)
    engine = RenderEngine(renderDevice: rd, settings: settings, textureRoot: textureRoot, catalog: catalog)
    provider = DioramaViewProvider(device: rd.device)
  }

  // MARK: Content

  /// Where the miniature sits (changes with `show`).
  public var framing: DioramaFraming {
    lock.lock(); defer { lock.unlock() }
    return _framing
  }

  /// Shows `sketch` in `environment` (nil: no scene, a dark backdrop). Replaces what was shown.
  public func show(_ sketch: LoadedSketch, environment: EnvironmentPreset?) {
    let framing = DioramaFraming(boundsMin: sketch.boundsMin, boundsMax: sketch.boundsMax)
    lock.lock()
    _framing = framing
    expectedStrokes = sketch.strokes.count
    clockMs = sketch.nextTimestampMs == .max ? 0 : sketch.nextTimestampMs
    environmentWanted = environment != nil
    let clock = clockMs
    lock.unlock()
    engine.inbox.post(.resetSketch(boundsMin: sketch.boundsMin, boundsMax: sketch.boundsMax))
    engine.inbox.post(.setSketchClockOffset(milliseconds: clock))
    engine.inbox.post(.setPlacement(.fixed(framing.worldFromTbRoom)))
    engine.inbox.post(.appendStrokes(sketch.strokes))
    engine.inbox.post(.setEnvironment(environment.map { EnvironmentSelection(preset: $0, instant: true) }))
  }

  /// Removes the sketch and the scene.
  public func clear() {
    lock.lock()
    _framing = DioramaFraming(boundsMin: .zero, boundsMax: .zero)
    expectedStrokes = 0
    environmentWanted = false
    lock.unlock()
    engine.inbox.post(.resetSketch(boundsMin: .zero, boundsMax: .zero))
    engine.inbox.post(.setEnvironment(nil))
  }

  /// Strokes on the GPU so far and in total (the engine streams them in under a per-frame budget).
  public var uploadProgress: (uploaded: Int, total: Int) {
    lock.lock(); let total = expectedStrokes; lock.unlock()
    return (min(engine.stats.strokes, total), total)
  }

  /// Every stroke is on the GPU (the scene's meshes may still be loading).
  public var hasAllStrokes: Bool { let p = uploadProgress; return p.uploaded >= p.total }

  /// Freezes the shader clock a little after the last stroke (stills), or lets it run (live).
  public func setFrozenTime(_ frozen: Bool) {
    lock.lock(); let t = Float(clockMs) / 1000 + 1.5; lock.unlock()
    engine.inbox.post(.setTimeOverride(frozen ? t : nil))
  }

  // MARK: Live

  /// Draws one frame into `texture` (format `colorFormat`). One thread at a time. `present` runs on the
  /// frame's command buffer (a drawable's `present`).
  public func render(into texture: MTLTexture, camera: DioramaCamera, present: ((MTLCommandBuffer) -> Void)? = nil) {
    provider.colorTexture = texture
    provider.headPose = camera.headPose(framing: framing, aspect: Float(texture.width) / Float(max(texture.height, 1)))
    provider.fovDegrees = camera.fovDegrees
    provider.present = present
    engine.renderOnce(on: provider)
    provider.colorTexture = nil
    provider.present = nil
  }

  // MARK: Stills

  /// A finished picture of the diorama: blocks until the strokes (and the scene, when it has content) are on
  /// the GPU, then draws at `width` x `height`. Call off the main thread; one thread at a time.
  /// `time`: freeze the animation a little after the last stroke (default), or nil to leave the clock running.
  public func renderImage(width: Int, height: Int, camera: DioramaCamera = DioramaCamera(),
                          freezeTime: Bool = true, maxPumpFrames: Int = 4000) -> CGImage? {
    setFrozenTime(freezeTime)
    let aspect = Float(width) / Float(max(height, 1))
    let pose = camera.headPose(framing: framing, aspect: aspect)
    let rd = renderDevice
    // Small frames to stream the strokes in: each costs a little, none of them is shown.
    let pump = OffscreenViewProvider(device: rd.device, width: 16, height: 16, headPose: pose, fovDegrees: camera.fovDegrees)
    var frames = 0
    while !hasAllStrokes, frames < maxPumpFrames {
      engine.renderOnce(on: pump)
      frames += 1
    }
    lock.lock(); let wantsEnvironment = environmentWanted; lock.unlock()
    if wantsEnvironment { engine.waitForEnvironmentContent() }
    let out = OffscreenViewProvider(device: rd.device, width: width, height: height, headPose: pose, fovDegrees: camera.fovDegrees)
    for _ in 0 ..< 4 { engine.renderOnce(on: out) }
    if let cb = rd.queue.makeCommandBuffer() { cb.commit(); cb.waitUntilCompleted() }
    if !hasAllStrokes { log.error("diorama still: \(uploadProgress.uploaded)/\(uploadProgress.total) strokes after \(frames) frames") }
    return out.readback()
  }

  /// `renderImage` encoded as an sRGB PNG, the form the thumbnail of a .tilt takes.
  public func pngData(width: Int = 512, height: Int = 512, camera: DioramaCamera = DioramaCamera()) -> Data? {
    guard let image = renderImage(width: width, height: height, camera: camera) else { return nil }
    return Self.encodePNG(image)
  }

  /// PNG bytes of `image` converted to sRGB (Tilt Brush and Open Brush read thumbnails without a colour profile).
  public static func encodePNG(_ image: CGImage) -> Data? {
    guard let srgb = CGColorSpace(name: CGColorSpace.sRGB),
          let ctx = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: 0,
                              space: srgb, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
    ctx.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
    guard let converted = ctx.makeImage() else { return nil }
    let data = NSMutableData()
    guard let dest = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil) else { return nil }
    CGImageDestinationAddImage(dest, converted, nil)
    return CGImageDestinationFinalize(dest) ? data as Data : nil
  }
}
