// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// Lazily built render pipelines and depth states (renderer-spec 2.4 `BrushPipelineFactory`, v1:
// synchronous build on the render thread; async warm-up and MTLBinaryArchive come with RND-28).

import Foundation
import Metal
import PlumeShaderTypes
import StrokeKit

/// Formats of the intermediate scene targets (renderer-spec 4.4).
enum SceneFormats {
  static let hdr: MTLPixelFormat = .rgba16Float
  static let glow: MTLPixelFormat = .r16Float
  /// Cleared into the glow target: "no glow here".
  static let glowFar: Double = 65504
}

final class PipelineCache {
  private let rd: RenderDevice
  private var brush: [BrushKey: MTLRenderPipelineState] = [:]
  private var composite: [CompositeKey: MTLRenderPipelineState] = [:]
  private var glowDepth: [CompositeKey: MTLRenderPipelineState] = [:]
  private var backdropDepth: [CompositeKey: MTLRenderPipelineState] = [:]
  private var depthStates: [String: MTLDepthStencilState] = [:]
  /// Guards `brush`: the prewarm queue (BrushPrewarm.swift) builds brush pipelines on another thread while the render
  /// thread looks them up. Building itself happens outside the lock; two threads racing on one key just build twice.
  private let brushLock = NSLock()

  struct BrushKey: Hashable {
    var family: VertexFamily
    var blend: BlendPreset
    /// Entry points (ShaderCatalog `ProgramPass`); nil selects the family default (`vs_brush` / `fs_brush`,
    /// or `vs_particle` / `fs_particle` for genius particles).
    var vertexFunction: String? = nil
    var fragmentFunction: String? = nil
    var amplified: Bool
    var viewCount: Int
    var depthFormat: MTLPixelFormat
  }

  struct CompositeKey: Hashable {
    var colorFormat: MTLPixelFormat
    var depthFormat: MTLPixelFormat
    var amplified: Bool
    var viewCount: Int
  }

  /// True when the host binds the material block to the *vertex* stage as well (the engine calls
  /// `setVertexBuffer(materialBuffer, ..., PLBindMaterial)` next to the fragment bind). Particle
  /// pipelines then read their per-brush constants (scroll rate and distance, jitter, spread rate)
  /// to drift, fall and curl; without it they are billboarded and spread but static.
  let vertexMaterial: Bool

  init(_ rd: RenderDevice, vertexMaterial: Bool = false) {
    self.rd = rd
    self.vertexMaterial = vertexMaterial
  }

  // MARK: Brush

  func hasBrushPipeline(_ k: BrushKey) -> Bool {
    brushLock.lock(); defer { brushLock.unlock() }
    return brush[k] != nil
  }

  /// How many brush pipelines are built (tests).
  var brushPipelineCount: Int {
    brushLock.lock(); defer { brushLock.unlock() }
    return brush.count
  }

  func brushPipeline(_ k: BrushKey) throws -> MTLRenderPipelineState {
    brushLock.lock()
    let cached = brush[k]
    brushLock.unlock()
    if let cached { return cached }
    let fc = MTLFunctionConstantValues()
    var family = UInt16(k.family.rawValue)
    var glow = k.blend.writesGlowDistance
    var amplified = k.amplified
    var vertexMaterial = self.vertexMaterial
    fc.setConstantValue(&family, type: .ushort, index: Int(PLFCFamily.rawValue))
    fc.setConstantValue(&glow, type: .bool, index: Int(PLFCGlowOut.rawValue))
    fc.setConstantValue(&amplified, type: .bool, index: Int(PLFCAmplified.rawValue))
    fc.setConstantValue(&vertexMaterial, type: .bool, index: Int(PLFCVertexMaterial.rawValue))

    // Genius particles rebuild camera-facing quads and have their own sprite recipes (Particles.metal).
    let particle = k.family == .particle
    let vertexName = k.vertexFunction ?? (particle ? "vs_particle" : "vs_brush")
    let fragmentName = k.fragmentFunction ?? (particle ? "fs_particle" : "fs_brush")
    let d = MTLRenderPipelineDescriptor()
    d.label = "Plume.Brush.\(k.family).\(k.blend).\(fragmentName)\(k.amplified ? ".amp" : "")"
    d.vertexFunction = try Self.function(rd.library, vertexName, fc)
    d.fragmentFunction = try Self.function(rd.library, fragmentName, fc)
    d.depthAttachmentPixelFormat = k.depthFormat
    if k.depthFormat == .depth32Float_stencil8 { d.stencilAttachmentPixelFormat = k.depthFormat }
    if k.amplified { d.maxVertexAmplificationCount = k.viewCount }

    let c0 = d.colorAttachments[0]!
    c0.pixelFormat = SceneFormats.hdr
    let c1 = d.colorAttachments[1]!
    c1.pixelFormat = SceneFormats.glow
    c1.writeMask = []
    switch k.blend {
    case .opaque, .cutout:
      c0.isBlendingEnabled = false
    case .premultipliedAlpha:
      c0.isBlendingEnabled = true
      c0.rgbBlendOperation = .add
      c0.alphaBlendOperation = .add
      c0.sourceRGBBlendFactor = .one
      c0.destinationRGBBlendFactor = .oneMinusSourceAlpha
      c0.sourceAlphaBlendFactor = .one
      c0.destinationAlphaBlendFactor = .oneMinusSourceAlpha
    case .alphaBlend:
      c0.isBlendingEnabled = true
      c0.rgbBlendOperation = .add
      c0.alphaBlendOperation = .add
      c0.sourceRGBBlendFactor = .sourceAlpha
      c0.destinationRGBBlendFactor = .oneMinusSourceAlpha
      c0.sourceAlphaBlendFactor = .one
      c0.destinationAlphaBlendFactor = .oneMinusSourceAlpha
    case .oneSrcAlpha:
      c0.isBlendingEnabled = true
      c0.rgbBlendOperation = .add
      c0.alphaBlendOperation = .add
      c0.sourceRGBBlendFactor = .one
      c0.destinationRGBBlendFactor = .sourceAlpha
      c0.sourceAlphaBlendFactor = .one
      c0.destinationAlphaBlendFactor = .sourceAlpha
    case .multiply:
      c0.isBlendingEnabled = true
      c0.rgbBlendOperation = .add
      c0.alphaBlendOperation = .add
      c0.sourceRGBBlendFactor = .destinationColor
      c0.destinationRGBBlendFactor = .zero
      c0.sourceAlphaBlendFactor = .destinationAlpha
      c0.destinationAlphaBlendFactor = .zero
    case .additive, .additiveSrcAlpha:
      // Adds light; leaves destination alpha untouched (the composite policy derives alpha).
      // `One One` brushes multiply rgb by alpha in the fragment (Bloom, Additive); `SrcAlpha One`
      // brushes (Highlighter, SoftHighlighter, VelvetInk, Smoke, Snow) let the blender do it.
      c0.isBlendingEnabled = true
      c0.rgbBlendOperation = .add
      c0.alphaBlendOperation = .add
      c0.sourceRGBBlendFactor = k.blend == .additiveSrcAlpha ? .sourceAlpha : .one
      c0.destinationRGBBlendFactor = .one
      c0.sourceAlphaBlendFactor = .zero
      c0.destinationAlphaBlendFactor = .one
      // Nearest glow distance wins (min blend).
      c1.writeMask = .red
      c1.isBlendingEnabled = true
      c1.rgbBlendOperation = .min
      c1.alphaBlendOperation = .min
      c1.sourceRGBBlendFactor = .one
      c1.destinationRGBBlendFactor = .one
      c1.sourceAlphaBlendFactor = .one
      c1.destinationAlphaBlendFactor = .one
    }
    if k.blend.writesGlowDistance {
      // Nearest glow distance wins (min blend).
      c1.writeMask = .red
      c1.isBlendingEnabled = true
      c1.rgbBlendOperation = .min
      c1.alphaBlendOperation = .min
      c1.sourceRGBBlendFactor = .one
      c1.destinationRGBBlendFactor = .one
      c1.sourceAlphaBlendFactor = .one
      c1.destinationAlphaBlendFactor = .one
    }
    let p = try rd.device.makeRenderPipelineState(descriptor: d)
    brushLock.lock()
    brush[k] = p
    brushLock.unlock()
    return p
  }

  /// A shader entry point, with a message that names the function when a .metal file does not define it.
  private static func function(_ library: MTLLibrary, _ name: String, _ fc: MTLFunctionConstantValues) throws -> MTLFunction {
    guard library.functionNames.contains(name) else {
      throw RenderError.pipeline("shader function `\(name)` is not in the library (is it in a .metal file under Shaders/?)")
    }
    return try library.makeFunction(name: name, constantValues: fc)
  }

  func brushDepthState(_ blend: BlendPreset) -> MTLDepthStencilState {
    // Reverse-Z: nearer = greater. Opaque and cut-out geometry writes depth; blended and additive
    // geometry only tests against it.
    depthState(name: "brush.\(blend.writesDepth ? "write" : "test")", compare: .greaterEqual, write: blend.writesDepth)
  }

  // MARK: Composite

  func compositePipeline(_ k: CompositeKey) throws -> MTLRenderPipelineState {
    if let p = composite[k] { return p }
    let d = compositeDescriptor(k, fragment: "fs_composite", label: "Plume.Composite")
    d.colorAttachments[0].pixelFormat = k.colorFormat
    let p = try rd.device.makeRenderPipelineState(descriptor: d)
    composite[k] = p
    return p
  }

  func glowDepthPipeline(_ k: CompositeKey) throws -> MTLRenderPipelineState {
    if let p = glowDepth[k] { return p }
    let d = compositeDescriptor(k, fragment: "fs_glow_depth", label: "Plume.GlowDepth")
    d.colorAttachments[0].pixelFormat = k.colorFormat
    d.colorAttachments[0].writeMask = []
    let p = try rd.device.makeRenderPipelineState(descriptor: d)
    glowDepth[k] = p
    return p
  }

  /// Full immersion: the depth-only backdrop fill (Composite.metal `vs_fullscreen_backdrop`). No
  /// fragment stage and no colour writes; the colour attachment is only declared because the
  /// composite encoder has one bound.
  func backdropDepthPipeline(_ k: CompositeKey) throws -> MTLRenderPipelineState {
    if let p = backdropDepth[k] { return p }
    let d = compositeDescriptor(k, vertex: "vs_fullscreen_backdrop", fragment: nil, label: "Plume.BackdropDepth")
    d.colorAttachments[0].pixelFormat = k.colorFormat
    d.colorAttachments[0].writeMask = []
    let p = try rd.device.makeRenderPipelineState(descriptor: d)
    backdropDepth[k] = p
    return p
  }

  private func compositeDescriptor(_ k: CompositeKey, vertex: String = "vs_fullscreen", fragment: String?,
                                   label: String) -> MTLRenderPipelineDescriptor {
    let fc = MTLFunctionConstantValues()
    var manual = Self.needsManualOETF(k.colorFormat)
    var amplified = k.amplified
    fc.setConstantValue(&manual, type: .bool, index: Int(PLFCManualOETF.rawValue))
    fc.setConstantValue(&amplified, type: .bool, index: Int(PLFCAmplified.rawValue))
    let d = MTLRenderPipelineDescriptor()
    d.label = label
    d.vertexFunction = try? rd.library.makeFunction(name: vertex, constantValues: fc)
    d.fragmentFunction = fragment.flatMap { try? rd.library.makeFunction(name: $0, constantValues: fc) }
    d.depthAttachmentPixelFormat = k.depthFormat
    if k.depthFormat == .depth32Float_stencil8 { d.stencilAttachmentPixelFormat = k.depthFormat }
    if k.amplified { d.maxVertexAmplificationCount = k.viewCount }
    return d
  }

  /// Non-sRGB 8/10-bit drawables need the transfer curve applied in the shader; `_srgb` formats
  /// encode on store and float formats hold linear values.
  static func needsManualOETF(_ f: MTLPixelFormat) -> Bool {
    switch f {
    case .bgra8Unorm, .rgba8Unorm, .rgb10a2Unorm, .bgr10a2Unorm: return true
    default: return false
    }
  }

  func compositeColorDepthState() -> MTLDepthStencilState {
    depthState(name: "composite.color", compare: .always, write: false)
  }

  func compositeGlowDepthState() -> MTLDepthStencilState {
    depthState(name: "composite.glow", compare: .greater, write: true)
  }

  private func depthState(name: String, compare: MTLCompareFunction, write: Bool) -> MTLDepthStencilState {
    if let s = depthStates[name] { return s }
    let d = MTLDepthStencilDescriptor()
    d.depthCompareFunction = compare
    d.isDepthWriteEnabled = write
    d.label = "Plume.Depth.\(name)"
    let s = rd.device.makeDepthStencilState(descriptor: d)!
    depthStates[name] = s
    return s
  }
}
