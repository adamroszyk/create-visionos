// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// Renders into textures we own: CLI renders, golden images, thumbnails, tests (renderer-spec
// 2.4 `OffscreenViewProvider`). Mono uses the dedicated layout; stereo uses the layered layout
// with vertex amplification, the same path as the headset.

import CoreGraphics
import Foundation
import ImageIO
import Metal
import PlumeInput
import UniformTypeIdentifiers
import simd

/// Synthetic foveation: a rasterization rate map with a high-rate centre, like the headset's
/// (renderer-spec 4.5). Render targets become *physical*-sized (smaller than the screen size).
public struct FoveationEmulation: Sendable {
  public var samples = 5
  /// Rate at the edges and midway to the centre (1 = full resolution).
  public var edgeRate: Float = 0.35
  public var midRate: Float = 0.7
  public init() {}
}

public final class OffscreenViewProvider: ViewProvider {
  public let device: MTLDevice
  /// Screen (logical) size. With foveation the textures are smaller (physical).
  public let width: Int
  public let height: Int
  public let stereo: Bool
  public var headPose: simd_float4x4
  public var fovDegrees: Float
  public var ipd: Float = 0.063
  public var clearOnEachFrame = true
  /// Pretend real surfaces (world space) for shadows, as plane detection would report them.
  public var supportSurfaces: [SupportSurface] = []
  /// Pretend room meshes (world space), as scene reconstruction would report them.
  public var roomMeshes: [RoomMesh] = []
  /// Frame clock handed to live-stroke sources as the anchor time (advances every frame).
  public var frameTime: TimeInterval = 0
  public var frameDuration: TimeInterval = 1.0 / 90.0

  public let colorTexture: MTLTexture
  public let depthTexture: MTLTexture
  public let rateMap: MTLRasterizationRateMap?
  private var frameIndex = 0

  public var state: ProviderState { .running }
  public func waitUntilRunning() {}

  public init(device: MTLDevice, width: Int, height: Int, stereo: Bool = false,
              colorFormat: MTLPixelFormat = .bgra8Unorm_srgb,
              headPose: simd_float4x4 = RenderEngine.translation(SIMD3(0, 1.5, 0)),
              fovDegrees: Float = 90,
              foveation: FoveationEmulation? = nil) {
    self.device = device
    self.width = width
    self.height = height
    self.stereo = stereo
    self.headPose = headPose
    self.fovDegrees = fovDegrees

    var physical = (width: width, height: height)
    if let f = foveation, device.supportsRasterizationRateMap(layerCount: stereo ? 2 : 1) {
      let n = max(f.samples, 3)
      let rates = (0 ..< n).map { i -> Float in
        let d = abs(Float(i) - Float(n - 1) / 2) / (Float(n - 1) / 2)   // 0 centre ... 1 edge
        return d < 0.34 ? 1 : (d < 0.67 ? f.midRate : f.edgeRate)
      }
      let size = MTLSize(width: width, height: height, depth: 0)
      func layer() -> MTLRasterizationRateLayerDescriptor {
        let l = MTLRasterizationRateLayerDescriptor(sampleCount: MTLSize(width: n, height: n, depth: 0))
        for i in 0 ..< n { l.horizontal[i] = rates[i]; l.vertical[i] = rates[i] }
        return l
      }
      let desc = MTLRasterizationRateMapDescriptor(screenSize: size, layer: layer())
      if stereo { desc.setLayer(layer(), at: 1) }
      rateMap = device.makeRasterizationRateMap(descriptor: desc)
      if let m = rateMap {
        let p = m.physicalSize(layer: 0)
        physical = (p.width, p.height)
      }
    } else {
      rateMap = nil
    }

    func make(_ f: MTLPixelFormat, _ label: String) -> MTLTexture {
      let d = MTLTextureDescriptor()
      d.pixelFormat = f
      d.width = physical.width
      d.height = physical.height
      if stereo { d.textureType = .type2DArray; d.arrayLength = 2 } else { d.textureType = .type2D }
      d.usage = [.renderTarget, .shaderRead]
      d.storageMode = f.isDepthFormatLike ? .private : .shared
      let t = device.makeTexture(descriptor: d)!
      t.label = label
      return t
    }
    colorTexture = make(colorFormat, "Plume.Offscreen.color")
    depthTexture = make(.depth32Float, "Plume.Offscreen.depth")
  }

  public func nextFrame() -> ProvidedFrame? {
    defer { frameIndex += 1; frameTime += frameDuration }
    return OffscreenFrame(provider: self, time: frameTime)
  }

  /// Reverse-Z infinite-far projection (matches CompositorServices' convention).
  static func projection(fovDegrees: Float, aspect: Float, near: Float = 0.05) -> simd_float4x4 {
    let f = 1 / tan(fovDegrees * .pi / 360)
    return simd_float4x4(columns: (SIMD4(f / aspect, 0, 0, 0), SIMD4(0, f, 0, 0), SIMD4(0, 0, 0, -1), SIMD4(0, 0, near, 0)))
  }

  func makeTarget() -> RenderTarget {
    let aspect = Float(width) / Float(height)
    let proj = Self.projection(fovDegrees: fovDegrees, aspect: aspect)
    let eyes: [Float] = stereo ? [-ipd / 2, ipd / 2] : [0]
    let views = eyes.map { dx -> RenderView in
      let eyePose = headPose * RenderEngine.translation(SIMD3(dx, 0, 0))
      return RenderView(viewFromWorld: eyePose.inverse, projection: proj,
                        viewport: MTLViewport(originX: 0, originY: 0, width: Double(width), height: Double(height),
                                              znear: 0, zfar: 1))
    }
    let target = RenderTarget(layout: stereo ? .layered : .dedicated,
                              colorTextures: [colorTexture], depthTextures: [depthTexture],
                              rateMaps: rateMap.map { [$0] } ?? [],
                              views: views, originFromDevice: headPose, presentationTime: 0,
                              encodePresent: { _ in })
    target.supportSurfaces = supportSurfaces
    target.roomMeshes = roomMeshes
    return target
  }

  /// Raw 8-bit pixels of one slice in the texture's native channel order (BGRA for the default
  /// `bgra8Unorm_srgb`), `width * 4` bytes per row. Alpha is the compositor's coverage.
  public func rawBytes(slice: Int = 0) -> [UInt8] {
    let w = colorTexture.width, h = colorTexture.height
    let bpr = w * 4
    var bytes = [UInt8](repeating: 0, count: bpr * h)
    let region = MTLRegionMake2D(0, 0, w, h)
    bytes.withUnsafeMutableBytes { p in
      if stereo {
        colorTexture.getBytes(p.baseAddress!, bytesPerRow: bpr, bytesPerImage: bpr * h, from: region,
                              mipmapLevel: 0, slice: slice)
      } else {
        colorTexture.getBytes(p.baseAddress!, bytesPerRow: bpr, from: region, mipmapLevel: 0)
      }
    }
    return bytes
  }

  /// What to do with the alpha the composite pass wrote (mixed immersion: the coverage that decides
  /// where the compositor shows light over passthrough, ADR 0006).
  public enum AlphaOutput: Sendable, Equatable {
    /// Colour only, alpha dropped (the original behaviour: `--mixed` renders show colour on black).
    case dropped
    /// RGBA with alpha kept and colour premultiplied, as the compositor receives it. PNG stores
    /// straight alpha, so ImageIO un-premultiplies and clamps on write (glow brighter than its
    /// alpha is clipped); use `overCheckerboard` to see what the user sees.
    case premultipliedRGBA
    /// Premultiplied-over a grey checkerboard, `out = rgb + (1 - a) * backdrop`, written opaque:
    /// transparent regions show the checkerboard, light adds to it. Composited in display-encoded
    /// values like an image viewer, not in the compositor's blending space.
    case overCheckerboard(tile: Int)
  }

  /// BGRA/RGBA8 readback of one slice as a CGImage (Display P3 tagged: the composite writes P3).
  public func readback(slice: Int = 0, alpha: AlphaOutput = .dropped) -> CGImage? {
    let width = colorTexture.width, height = colorTexture.height
    let bpr = width * 4
    var bytes = rawBytes(slice: slice)
    let isBGRA = colorTexture.pixelFormat == .bgra8Unorm_srgb || colorTexture.pixelFormat == .bgra8Unorm
    if isBGRA { // swizzle BGRA -> RGBA for CGImage
      for i in stride(from: 0, to: bytes.count, by: 4) { bytes.swapAt(i, i + 2) }
    }
    let info: CGImageAlphaInfo
    switch alpha {
    case .dropped:
      info = .noneSkipLast
    case .premultipliedRGBA:
      info = .premultipliedLast
    case .overCheckerboard(let tile):
      Self.compositeOverCheckerboard(&bytes, width: width, height: height, tile: max(1, tile))
      info = .noneSkipLast
    }
    guard let cs = CGColorSpace(name: CGColorSpace.displayP3),
          let provider = CGDataProvider(data: Data(bytes) as CFData) else { return nil }
    return CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: bpr,
                   space: cs, bitmapInfo: CGBitmapInfo(rawValue: info.rawValue),
                   provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
  }

  /// RGBA bytes (alpha = coverage, colour premultiplied) -> opaque RGBA over a checkerboard.
  static func compositeOverCheckerboard(_ rgba: inout [UInt8], width: Int, height: Int, tile: Int) {
    for y in 0 ..< height {
      for x in 0 ..< width {
        let i = (y * width + x) * 4
        let backdrop = ((x / tile + y / tile) & 1) == 0 ? 204 : 140
        let inv = 255 - Int(rgba[i + 3])
        for c in 0 ..< 3 { rgba[i + c] = UInt8(min(255, Int(rgba[i + c]) + (inv * backdrop + 127) / 255)) }
        rgba[i + 3] = 255
      }
    }
  }

  public func writePNG(to url: URL, slice: Int = 0, alpha: AlphaOutput = .dropped) throws {
    guard let img = readback(slice: slice, alpha: alpha),
          let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) else {
      throw RenderError.pipeline("could not create PNG")
    }
    CGImageDestinationAddImage(dest, img, nil)
    guard CGImageDestinationFinalize(dest) else { throw RenderError.pipeline("PNG write failed") }
  }
}

private final class OffscreenFrame: ProvidedFrame {
  let provider: OffscreenViewProvider
  let time: TimeInterval
  init(provider: OffscreenViewProvider, time: TimeInterval) {
    self.provider = provider
    self.time = time
  }
  func beginUpdate() {}
  func endUpdate() {}
  func waitUntilOptimalInput() {}
  var trackableAnchorTime: TimeInterval { time }
  func beginSubmission() -> [RenderTarget] { [provider.makeTarget()] }
  func endSubmission() {}
}

private extension MTLPixelFormat {
  var isDepthFormatLike: Bool {
    self == .depth32Float || self == .depth32Float_stencil8 || self == .depth16Unorm
  }
}
