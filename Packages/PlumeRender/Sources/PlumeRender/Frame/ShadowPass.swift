// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// Strokes cast shadows on the real world, so a castle drawn on a table sits on it instead of floating over it.
// 1. Casters: every opaque brush stroke (painted, live, every geometry family) is drawn into a depth map from a light
//    above, tipped towards the scene light's direction so the shadows fall the way the shading says.
// 2. Receivers: the real horizontal surfaces plane detection found (`RenderTarget.supportSurfaces`) are drawn in the
//    scene pass as invisible rectangles that only darken where the map has something above them (Shadow.metal):
//    premultiplied black, so over passthrough the real table goes darker under the castle. They write depth where
//    they darken (the compositor drops colour at depth 0).
// The map covers the surfaces within `ShadowSettings.reach` of the head, up to `ShadowSettings.height` above them.

import Foundation
import Metal
import PlumeInput
import PlumeMath
import PlumeShaderTypes
import simd

public struct ShadowSettings: Sendable, Equatable {
  public var enabled = true
  /// Darkest a shadow gets (alpha of the black over passthrough).
  public var strength: Float = 0.5
  /// Surfaces farther than this from the head (metres, horizontally) receive no shadow.
  public var reach: Float = 4
  /// Casters this high above a surface still reach it (metres).
  public var height: Float = 2.5
  /// How far the light leans from straight down towards the scene light (0 = noon, 1 = the scene light itself).
  public var lean: Float = 0.6
  /// Penumbra of the shadow's shape and width of the soft contact darkening around every base (metres).
  public var sharpRadius: Float = 0.01
  public var softRadius: Float = 0.04
  public init() {}
}

final class ShadowPass {
  static let mapSize = 2048
  static let maxReceivers = 12

  /// Mirror of Shadow.metal's ShadowUniforms.
  struct Uniforms {
    var lightClipFromTbRoom: simd_float4x4
    var params: SIMD4<Float>
  }

  /// Mirror of Shadow.metal's ShadowReceiverVertex.
  struct ReceiverVertex {
    var posTb: SIMD4<Float>
    var local: SIMD4<Float>
  }

  struct ReceiverKey: Hashable {
    var amplified: Bool
    var viewCount: Int
    var depthFormat: MTLPixelFormat
  }

  let device: MTLDevice
  let library: MTLLibrary
  let map: MTLTexture
  private let casterPipeline: MTLRenderPipelineState
  private let casterDepth: MTLDepthStencilState
  private let receiverDepth: MTLDepthStencilState
  private var receiverPipelines: [ReceiverKey: MTLRenderPipelineState] = [:]

  init(device: MTLDevice, library: MTLLibrary) throws {
    self.device = device
    self.library = library
    let td = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .depth32Float, width: Self.mapSize,
                                                      height: Self.mapSize, mipmapped: false)
    td.usage = [.renderTarget, .shaderRead]
    td.storageMode = .private
    guard let map = device.makeTexture(descriptor: td) else { throw RenderError.pipeline("shadow map") }
    map.label = "Plume.ShadowMap"
    self.map = map

    let d = MTLRenderPipelineDescriptor()
    d.label = "Plume.Shadow.Caster"
    d.vertexFunction = library.makeFunction(name: "vs_shadow_caster")
    d.depthAttachmentPixelFormat = .depth32Float
    guard d.vertexFunction != nil else { throw RenderError.pipeline("vs_shadow_caster missing") }
    casterPipeline = try device.makeRenderPipelineState(descriptor: d)

    let cd = MTLDepthStencilDescriptor()
    cd.depthCompareFunction = .less
    cd.isDepthWriteEnabled = true
    guard let c = device.makeDepthStencilState(descriptor: cd) else { throw RenderError.pipeline("shadow depth") }
    casterDepth = c
    // The scene is reverse-Z: nearer is larger.
    let rd = MTLDepthStencilDescriptor()
    rd.depthCompareFunction = .greaterEqual
    rd.isDepthWriteEnabled = true
    guard let r = device.makeDepthStencilState(descriptor: rd) else { throw RenderError.pipeline("receiver depth") }
    receiverDepth = r
  }

  // MARK: Light

  /// The direction shadows fall (world, unit): straight down leaned `lean` of the way towards the scene light's
  /// horizontal direction. `towardLightWorld` points from the scene to the light.
  static func shadowDirection(towardLightWorld l: SIMD3<Float>, lean: Float) -> SIMD3<Float> {
    var h = SIMD3<Float>(-l.x, 0, -l.z)
    let len = simd_length(h)
    h = len > 1e-4 ? h / len : SIMD3(0, 0, 0)
    return simd_normalize(SIMD3(0, -1, 0) + h * max(0, min(lean, 1)))
  }

  /// The surfaces worth shadowing: within `reach` of the head (nearest first, at most `maxReceivers`).
  static func receivers(_ surfaces: [SupportSurface], head: SIMD3<Float>, reach: Float) -> [SupportSurface] {
    func distance(_ s: SupportSurface) -> Float {
      // Horizontal distance from the head to the rectangle.
      let d = SIMD3(head.x, s.center.y, head.z) - s.center
      let u = max(abs(simd_dot(d, s.axisU)) - s.halfExtent.x, 0)
      let v = max(abs(simd_dot(d, s.axisV)) - s.halfExtent.y, 0)
      return (u * u + v * v).squareRoot()
    }
    return Array(surfaces.filter { distance($0) <= reach }.sorted { distance($0) < distance($1) }.prefix(maxReceivers))
  }

  /// Clip-from-world of an orthographic light looking along `dir` that covers `surfaces` (clipped to `reach` around
  /// the head) and everything up to `height` above them. Metal clip space: z 0 nearest the light, 1 farthest.
  static func lightClipFromWorld(dir: SIMD3<Float>, surfaces: [SupportSurface], head: SIMD3<Float>, reach: Float,
                                 height: Float) -> simd_float4x4? {
    lightFit(dir: dir, surfaces: surfaces, head: head, reach: reach, height: height)?.clipFromWorld
  }

  /// `lightClipFromWorld` and the map's size across (metres, the larger side), to turn radii into map units.
  static func lightFit(dir: SIMD3<Float>, surfaces: [SupportSurface], head: SIMD3<Float>, reach: Float,
                       height: Float) -> (clipFromWorld: simd_float4x4, metresAcross: Float)? {
    guard !surfaces.isEmpty else { return nil }
    let f = simd_normalize(dir)
    let side = abs(f.y) > 0.99 ? SIMD3<Float>(0, 0, 1) : SIMD3<Float>(0, 1, 0)
    let r = simd_normalize(simd_cross(side, f))
    let u = simd_cross(f, r)
    var lo = SIMD3<Float>(repeating: .greatestFiniteMagnitude), hi = -lo
    for s in surfaces {
      for (a, b) in [(-1, -1), (1, -1), (1, 1), (-1, 1)] as [(Float, Float)] {
        var p = s.center + s.axisU * (a * s.halfExtent.x) + s.axisV * (b * s.halfExtent.y)
        // Keep a floor that fills the room to the part near the user.
        p.x = min(max(p.x, head.x - reach), head.x + reach)
        p.z = min(max(p.z, head.z - reach), head.z + reach)
        for lift in [0, height] {
          let q = p + SIMD3(0, lift, 0)
          let l = SIMD3(simd_dot(q, r), simd_dot(q, u), simd_dot(q, f))
          lo = simd_min(lo, l)
          hi = simd_max(hi, l)
        }
      }
    }
    let ext = simd_max(hi - lo, SIMD3(repeating: 0.01))
    let c = (lo + hi) / 2
    // Rows: x' = (dot(p, r) - c.x) * 2 / ext.x, y' likewise, z' = (dot(p, f) - lo.z) / ext.z.
    let sx = 2 / ext.x, sy = 2 / ext.y, sz = 1 / (ext.z + 0.05)
    return (simd_float4x4(rows: [
      SIMD4(r.x * sx, r.y * sx, r.z * sx, -c.x * sx),
      SIMD4(u.x * sy, u.y * sy, u.z * sy, -c.y * sy),
      SIMD4(f.x * sz, f.y * sz, f.z * sz, -(lo.z - 0.025) * sz),
      SIMD4(0, 0, 0, 1),
    ]), max(ext.x, ext.y))
  }

  // MARK: Encode

  /// One drawable batch of stroke geometry that casts.
  struct Caster {
    var vertexBuffer: MTLBuffer
    var indexBuffer: MTLBuffer
    var stride: Int
    var runs: [IndexRun]
  }

  /// Renders the casters into the map (cleared first). `canvas` is the canvas-uniform block of the base zoom level.
  func encodeCasters(into cb: MTLCommandBuffer, casters: [Caster], uniforms: Uniforms, canvas: MTLBuffer,
                     canvasOffset: Int) {
    let pd = MTLRenderPassDescriptor()
    pd.depthAttachment.texture = map
    pd.depthAttachment.loadAction = .clear
    pd.depthAttachment.storeAction = .store
    pd.depthAttachment.clearDepth = 1
    guard let enc = cb.makeRenderCommandEncoder(descriptor: pd) else { return }
    enc.label = "Plume.Shadow.Casters"
    enc.setRenderPipelineState(casterPipeline)
    enc.setDepthStencilState(casterDepth)
    enc.setCullMode(.none)
    enc.setDepthBias(2, slopeScale: 2.5, clamp: 0.01)
    var u = uniforms
    enc.setVertexBytes(&u, length: MemoryLayout<Uniforms>.stride, index: Int(PLBindMaterial.rawValue))
    enc.setVertexBuffer(canvas, offset: canvasOffset, index: Int(PLBindCanvas.rawValue))
    for c in casters {
      enc.setVertexBuffer(c.vertexBuffer, offset: 0, index: Int(PLBindVertices.rawValue))
      var stride = UInt32(c.stride)
      enc.setVertexBytes(&stride, length: 4, index: Int(PLBindDraw.rawValue))
      for run in c.runs where run.count > 0 {
        enc.drawIndexedPrimitives(type: .triangle, indexCount: run.count, indexType: .uint32,
                                  indexBuffer: c.indexBuffer, indexBufferOffset: run.first * 4)
      }
    }
    enc.endEncoding()
  }

  /// The receiver rectangles, two triangles each, in TB room space.
  static func receiverVertices(_ surfaces: [SupportSurface], tbRoomFromWorld m: simd_float4x4) -> [ReceiverVertex] {
    var out: [ReceiverVertex] = []
    for s in surfaces {
      let corners: [(Float, Float)] = [(-1, -1), (1, -1), (1, 1), (-1, -1), (1, 1), (-1, 1)]
      for (a, b) in corners {
        let w = s.center + s.axisU * (a * s.halfExtent.x) + s.axisV * (b * s.halfExtent.y)
        let p = m * SIMD4(w, 1)
        out.append(ReceiverVertex(posTb: SIMD4(p.x, p.y, p.z, 1), local: SIMD4(a, b, s.halfExtent.x, s.halfExtent.y)))
      }
    }
    return out
  }

  /// Draws the receivers into the scene pass (views, draw params and the encoder's state already bound).
  func encodeReceivers(_ enc: MTLRenderCommandEncoder, vertices: [ReceiverVertex], uniforms: Uniforms,
                       key: ReceiverKey) {
    guard !vertices.isEmpty, let pso = try? receiverPipeline(key) else { return }
    enc.setRenderPipelineState(pso)
    enc.setDepthStencilState(receiverDepth)
    enc.setCullMode(.none)
    var u = uniforms
    enc.setFragmentBytes(&u, length: MemoryLayout<Uniforms>.stride, index: Int(PLBindMaterial.rawValue))
    enc.setFragmentTexture(map, index: Int(PLTexMain.rawValue))
    // setVertexBytes takes up to 4 KB: a few rectangles per draw.
    let perDraw = 4096 / MemoryLayout<ReceiverVertex>.stride / 6 * 6
    var start = 0
    while start < vertices.count {
      var chunk = Array(vertices[start ..< min(start + perDraw, vertices.count)])
      enc.setVertexBytes(&chunk, length: chunk.count * MemoryLayout<ReceiverVertex>.stride,
                         index: Int(PLBindVertices.rawValue))
      enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: chunk.count)
      start += perDraw
    }
  }

  private func receiverPipeline(_ k: ReceiverKey) throws -> MTLRenderPipelineState {
    if let p = receiverPipelines[k] { return p }
    let fc = MTLFunctionConstantValues()
    var amplified = k.amplified
    fc.setConstantValue(&amplified, type: .bool, index: Int(PLFCAmplified.rawValue))
    let d = MTLRenderPipelineDescriptor()
    d.label = "Plume.Shadow.Receiver\(k.amplified ? ".amp" : "")"
    d.vertexFunction = try library.makeFunction(name: "vs_shadow_receiver", constantValues: fc)
    d.fragmentFunction = try library.makeFunction(name: "fs_shadow_receiver", constantValues: fc)
    d.depthAttachmentPixelFormat = k.depthFormat
    if k.depthFormat == .depth32Float_stencil8 { d.stencilAttachmentPixelFormat = k.depthFormat }
    if k.amplified { d.maxVertexAmplificationCount = k.viewCount }
    let c0 = d.colorAttachments[0]!
    c0.pixelFormat = SceneFormats.hdr
    c0.isBlendingEnabled = true
    c0.rgbBlendOperation = .add
    c0.alphaBlendOperation = .add
    c0.sourceRGBBlendFactor = .one
    c0.destinationRGBBlendFactor = .oneMinusSourceAlpha
    c0.sourceAlphaBlendFactor = .one
    c0.destinationAlphaBlendFactor = .oneMinusSourceAlpha
    let c1 = d.colorAttachments[1]!
    c1.pixelFormat = SceneFormats.glow
    c1.writeMask = []
    let p = try device.makeRenderPipelineState(descriptor: d)
    receiverPipelines[k] = p
    return p
  }
}
