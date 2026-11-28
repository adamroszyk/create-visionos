// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// Halo depth for bloom over passthrough (RPL-08). The compositor shows a pixel only when it has a depth, and only the
// fragments an additive stroke drew have one (their glow distance). Bloom spreads light past them, so without this the
// halo is cut off along each quad of the stroke: rectangular smudges around Light, Fire, Neon and every glowing brush.
//
// This pass min-reduces the glow-distance target into a mip pyramid (level k = 2^(k+1) pixels per texel, nearest
// distance wins); `fs_glow_depth` gives a halo pixel the distance of the finest level that has one.

import Metal

final class GlowHaloPass {
  /// Mip levels: the halo reaches up to 2^levels pixels from the stroke (Composite.metal `kGlowMinLevels`).
  static let levels = 7

  private let device: MTLDevice
  private let reduce: MTLComputePipelineState
  private var cached: (key: Key, texture: MTLTexture, views: [MTLTexture])?

  private struct Key: Equatable { var width: Int, height: Int, slices: Int }

  init(renderDevice rd: RenderDevice) throws {
    device = rd.device
    guard let f = rd.library.makeFunction(name: "glow_min_reduce") else { throw RenderError.pipeline("missing kernel glow_min_reduce") }
    f.label = "glow_min_reduce"
    reduce = try rd.device.makeComputePipelineState(function: f)
  }

  /// Encodes the pyramid for `glow` (an r16Float 2D array) and returns it: one texture, half the size of `glow`,
  /// with `levels` mips, for `PLTexGlowMin`.
  func encode(into cb: MTLCommandBuffer, glow: MTLTexture) -> MTLTexture? {
    let key = Key(width: glow.width, height: glow.height, slices: glow.arrayLength)
    if cached?.key != key {
      let d = MTLTextureDescriptor()
      d.textureType = .type2DArray
      d.pixelFormat = glow.pixelFormat
      d.width = max(1, glow.width / 2)
      d.height = max(1, glow.height / 2)
      d.arrayLength = glow.arrayLength
      d.mipmapLevelCount = min(Self.levels, 1 + Int(log2(Double(max(d.width, d.height)))))
      d.usage = [.shaderRead, .shaderWrite]
      d.storageMode = .private
      guard let t = device.makeTexture(descriptor: d) else { return nil }
      t.label = "Plume.glowMin"
      let views = (0 ..< d.mipmapLevelCount).compactMap {
        t.makeTextureView(pixelFormat: t.pixelFormat, textureType: .type2DArray, levels: $0 ..< $0 + 1,
                          slices: 0 ..< t.arrayLength)
      }
      cached = (key, t, views)
    }
    guard let (_, texture, views) = cached, let enc = cb.makeComputeCommandEncoder() else { return nil }
    enc.label = "Plume.GlowHalo"
    enc.setComputePipelineState(reduce)
    var source = glow
    for view in views {
      enc.setTexture(source, index: 0)
      enc.setTexture(view, index: 1)
      let w = reduce.threadExecutionWidth
      let h = max(1, reduce.maxTotalThreadsPerThreadgroup / w)
      enc.dispatchThreads(MTLSize(width: view.width, height: view.height, depth: view.arrayLength),
                          threadsPerThreadgroup: MTLSize(width: w, height: h, depth: 1))
      source = view
    }
    enc.endEncoding()
    return texture
  }
}
