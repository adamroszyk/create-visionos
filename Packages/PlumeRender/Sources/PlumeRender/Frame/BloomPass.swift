// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// Bloom pyramid (renderer-spec 4.6), a port of the "low quality" Sonic Ether Natural Bloom chain
// that Tilt Brush ships (lowQuality = 1; Assets/ThirdParty/Sonic Ether/Natural Bloom/Scripts/
// SENaturalBloomAndDirtyLens.cs:71-194, settings in Assets/Prefabs/VrSystems/VrSystem.prefab:509-520).
//
// Per frame, per array slice, in the texel space of the HDR scene target:
//   octave 0     downsample to size/4, one vertical + one horizontal blur
//   octaves 1..3 downsample the previous octave to size/3, two vertical + horizontal blurs
// Blur = 5 bilinear taps (offsets 0, 1.38461, 3.23076; weights 0.22702, 0.31624, 0.07087). The
// composite (`fs_composite`) weights the four octaves and lerps them over the scene.
//
// The HDR target is physical-sized under foveation and the composite reads it by physical
// `[[position]]`, so the pyramid is built from, and sampled in, the same physical space
// (renderer-spec BloomSpace.physical). A rate-map-aware screen-space grid is a later option.
//
// Compute kernels in one encoder: 18 dispatches for any number of slices (a render pass per step
// and slice would be 36 for stereo, and every pass has a fixed cost on a tile GPU). Textures are
// private, plain rgba16Float arrays, and nothing here needs tile shaders, programmable blending or
// sRGB writes, so it also runs on the simulator's family-2-like Metal device.

import Foundation
import Metal

final class BloomPass {
  // MARK: Constants (the shipped chain; Bloom.metal holds the same blur and clamp values)

  static let octaveCount = 4
  /// Octave 0 is size / 4, every later octave is the previous one / 3 (integer division).
  static let firstDivisor = 4
  static let laterDivisor = 3
  /// Vertical + horizontal blur iterations per octave (`iterations = 1`, then 2 from octave 1).
  static let iterations = [1, 2, 2, 2]
  static let blurOffsets: [Float] = [0, 1.38461, 3.23076]
  static let blurWeights: [Float] = [0.22702, 0.31624, 0.07087]
  /// `bloom = 0.3401 * (0.5 b0 + 0.6 b1 + 0.6 b2 + 0.45 b3 + 0.35 b4)`; `_Bloom4` is never assigned
  /// in the low-quality path and reads black, so only four terms remain.
  static let compositeWeights = SIMD4<Float>(0.5, 0.6, 0.6, 0.45) * 0.3401
  /// Values above this are clamped before filtering (upstream decodeHdr ceiling).
  static let clampMax: Float = 30001

  /// Octave sizes for a W x H source: 1920x1824 gives 480x456, 160x152, 53x50, 17x16.
  static func levelSizes(width: Int, height: Int) -> [(width: Int, height: Int)] {
    var w = max(1, width / firstDivisor), h = max(1, height / firstDivisor)
    var out: [(Int, Int)] = []
    for _ in 0 ..< octaveCount {
      out.append((w, h))
      w = max(1, w / laterDivisor)
      h = max(1, h / laterDivisor)
    }
    return out
  }

  // MARK: Pyramid

  struct Pyramid {
    struct Key: Hashable { var width: Int, height: Int, slices: Int }
    var key: Key
    /// Octave 0 ... 3, each a 2D array with one slice per view, rgba16Float.
    var levels: [MTLTexture]
    /// Ping-pong partner of each level for the blurs.
    var scratch: [MTLTexture]
    /// Debug-group names, built once per size rather than per frame.
    var groupLabels: [String]
  }

  private let device: MTLDevice
  private let downsample: MTLComputePipelineState
  private let blurV: MTLComputePipelineState
  private let blurH: MTLComputePipelineState
  private var pool: [Pyramid.Key: Pyramid] = [:]
  private var poolOrder: [Pyramid.Key] = []

  /// Tests: make the pyramid CPU-readable.
  var debugShare = false

  init(renderDevice rd: RenderDevice) throws {
    device = rd.device
    func pso(_ name: String) throws -> MTLComputePipelineState {
      guard let f = rd.library.makeFunction(name: name) else { throw RenderError.pipeline("missing kernel \(name)") }
      f.label = name
      return try rd.device.makeComputePipelineState(function: f)
    }
    downsample = try pso("bloom_downsample")
    blurV = try pso("bloom_blur_v")
    blurH = try pso("bloom_blur_h")
  }

  /// Pooled by size, like the engine's hdr and glow targets: the pyramid for the current drawable
  /// size is reused every frame; the previous size is kept for one more resize (two drawables).
  func pyramid(width: Int, height: Int, slices: Int) -> Pyramid {
    let key = Pyramid.Key(width: width, height: height, slices: slices)
    if let p = pool[key] { return p }
    func make(_ i: Int, _ size: (width: Int, height: Int), _ kind: String) -> MTLTexture {
      let d = MTLTextureDescriptor()
      d.textureType = .type2DArray
      d.pixelFormat = .rgba16Float
      d.width = size.width
      d.height = size.height
      d.arrayLength = slices
      d.usage = [.shaderRead, .shaderWrite]
      d.storageMode = debugShare ? .shared : .private
      let t = device.makeTexture(descriptor: d)!
      t.label = "Plume.bloom.\(kind)\(i)"
      return t
    }
    let sizes = Self.levelSizes(width: width, height: height)
    let p = Pyramid(key: key,
                    levels: sizes.enumerated().map { make($0.offset, $0.element, "octave") },
                    scratch: sizes.enumerated().map { make($0.offset, $0.element, "scratch") },
                    groupLabels: sizes.enumerated().map { "octave \($0.offset) \($0.element.width)x\($0.element.height)" })
    pool[key] = p
    poolOrder.append(key)
    if poolOrder.count > 2 {
      pool[poolOrder.removeFirst()] = nil
    }
    return p
  }

  /// A 2-slice black texture for the composite's bloom bindings while bloom is off (the shader
  /// signature always declares them; unbound slots are an API-validation error).
  static func makeBlackTexture(device: MTLDevice) -> MTLTexture {
    let d = MTLTextureDescriptor()
    d.textureType = .type2DArray
    d.pixelFormat = .rgba16Float
    d.width = 1
    d.height = 1
    d.arrayLength = 2
    d.usage = [.shaderRead]
    d.storageMode = .shared
    let t = device.makeTexture(descriptor: d)!
    t.label = "Plume.bloom.black"
    var zero = [UInt16](repeating: 0, count: 4)
    for s in 0 ..< 2 {
      t.replace(region: MTLRegionMake2D(0, 0, 1, 1), mipmapLevel: 0, slice: s, withBytes: &zero,
                bytesPerRow: 8, bytesPerImage: 8)
    }
    return t
  }

  /// Encodes the whole chain for every slice of `source` (an rgba16Float 2D array in physical
  /// texel space) and returns the four octave textures the composite samples.
  func encode(into cb: MTLCommandBuffer, source: MTLTexture) -> Pyramid {
    let p = pyramid(width: source.width, height: source.height, slices: source.arrayLength)
    guard let enc = cb.makeComputeCommandEncoder() else { return p }
    enc.label = "Plume.Bloom"
    var input = source
    for i in 0 ..< Self.octaveCount {
      let level = p.levels[i], scratch = p.scratch[i]
      enc.pushDebugGroup(p.groupLabels[i])
      dispatch(enc, downsample, input, level)
      for _ in 0 ..< Self.iterations[i] {
        dispatch(enc, blurV, level, scratch)
        dispatch(enc, blurH, scratch, level)
      }
      enc.popDebugGroup()
      input = level
    }
    enc.endEncoding()
    return p
  }

  private func dispatch(_ enc: MTLComputeCommandEncoder, _ pso: MTLComputePipelineState,
                        _ src: MTLTexture, _ dst: MTLTexture) {
    enc.setComputePipelineState(pso)
    enc.setTexture(src, index: 0)
    enc.setTexture(dst, index: 1)
    // Threadgroup counts rounded up (non-uniform dispatch needs a newer GPU family); the kernels
    // bounds-check.
    let w = pso.threadExecutionWidth
    let h = max(1, min(8, pso.maxTotalThreadsPerThreadgroup / w))
    let groups = MTLSize(width: (dst.width + w - 1) / w, height: (dst.height + h - 1) / h, depth: dst.arrayLength)
    enc.dispatchThreadgroups(groups, threadsPerThreadgroup: MTLSize(width: w, height: h, depth: 1))
  }
}
