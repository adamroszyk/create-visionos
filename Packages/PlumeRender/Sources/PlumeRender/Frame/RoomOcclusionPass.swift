// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// Real objects hide paint behind them (feature 1, ADR 0014). In mixed immersion the room mesh that ARKit's scene
// reconstruction reports (`RenderTarget.roomMeshes`, world space) is drawn depth-only right after the scene pass clears
// depth and before the environment and the strokes: no colour, reverse-Z `.greaterEqual`, depth write on. A stroke
// behind the mesh then fails the depth test and its pixels keep the clear colour (alpha 0), so passthrough shows the
// real object; a stroke in front draws as before. The pipeline is keyed like the shadow receivers (amplification,
// view count, depth format), and each mesh anchor's GPU buffers are cached by anchor id and rebuilt when its
// `version` changes.

import Foundation
import Metal
import PlumeInput
import PlumeShaderTypes
import simd

final class RoomOcclusionPass {
  /// Mirror of RoomOcclusion.metal's RoomOcclusionUniforms.
  struct Uniforms {
    var worldFromMesh: simd_float4x4
    var eye0: SIMD4<Float>
    var eye1: SIMD4<Float>
    var params: SIMD4<Float>
  }

  struct Key: Hashable {
    var amplified: Bool
    var viewCount: Int
    var depthFormat: MTLPixelFormat
  }

  /// How far the mesh is pushed away from the eye (metres): scene reconstruction sits up to a few centimetres proud of
  /// real surfaces, and paint drawn onto a table must not vanish into it. A by-eye guess, to tune on the headset.
  static let defaultPushBack: Float = 0.02

  private struct Cached {
    var version: Int
    var vertices: MTLBuffer
    var indices: MTLBuffer
    var indexCount: Int
  }

  let device: MTLDevice
  let library: MTLLibrary
  private let depthState: MTLDepthStencilState
  private var pipelines: [Key: MTLRenderPipelineState] = [:]
  private var cache: [UUID: Cached] = [:]
  var pushBack: Float = RoomOcclusionPass.defaultPushBack

  init(device: MTLDevice, library: MTLLibrary) throws {
    self.device = device
    self.library = library
    guard library.functionNames.contains("vs_room_occluder") else { throw RenderError.pipeline("vs_room_occluder missing") }
    let d = MTLDepthStencilDescriptor()
    d.depthCompareFunction = .greaterEqual   // reverse-Z: nearer is larger
    d.isDepthWriteEnabled = true
    guard let s = device.makeDepthStencilState(descriptor: d) else { throw RenderError.pipeline("room occluder depth") }
    depthState = s
  }

  /// Anchors currently held on the GPU (tests).
  var cachedMeshCount: Int { cache.count }

  /// Brings the GPU copies in line with `meshes`: new or changed anchors are uploaded, vanished ones dropped.
  func sync(_ meshes: [RoomMesh]) {
    var seen = Set<UUID>()
    for m in meshes {
      seen.insert(m.id)
      if let c = cache[m.id], c.version == m.version { continue }
      guard m.triangleCount > 0, !m.positions.isEmpty else { cache[m.id] = nil; continue }
      var packed = [Float]()
      packed.reserveCapacity(m.positions.count * 3)
      for p in m.positions { packed += [p.x, p.y, p.z] }
      let indexCount = m.triangleCount * 3
      guard let vb = device.makeBuffer(bytes: packed, length: packed.count * 4, options: .storageModeShared),
            let ib = m.indices.withUnsafeBytes({ device.makeBuffer(bytes: $0.baseAddress!, length: indexCount * 4,
                                                                   options: .storageModeShared) })
      else { continue }
      vb.label = "Plume.RoomMesh.vertices"
      ib.label = "Plume.RoomMesh.indices"
      cache[m.id] = Cached(version: m.version, vertices: vb, indices: ib, indexCount: indexCount)
    }
    for id in cache.keys where !seen.contains(id) { cache[id] = nil }
  }

  /// Draws `meshes` depth-only into the scene pass (views, draw params and amplification already bound by the caller).
  /// `eyes` are the views' world eye positions. Call `sync` first.
  func encode(_ enc: MTLRenderCommandEncoder, meshes: [RoomMesh], eyes: [SIMD3<Float>], key: Key) {
    guard !meshes.isEmpty, let pso = try? pipeline(key) else { return }
    enc.pushDebugGroup("Plume.RoomOcclusion")
    enc.setRenderPipelineState(pso)
    enc.setDepthStencilState(depthState)
    enc.setCullMode(.none)
    let e0 = eyes.first ?? .zero
    let e1 = eyes.count > 1 ? eyes[1] : e0
    for m in meshes {
      guard let c = cache[m.id], c.version == m.version else { continue }
      var u = Uniforms(worldFromMesh: m.worldFromMesh, eye0: SIMD4(e0, 1), eye1: SIMD4(e1, 1),
                       params: SIMD4(pushBack, 0, 0, 0))
      enc.setVertexBytes(&u, length: MemoryLayout<Uniforms>.stride, index: Int(PLBindMaterial.rawValue))
      enc.setVertexBuffer(c.vertices, offset: 0, index: Int(PLBindVertices.rawValue))
      enc.drawIndexedPrimitives(type: .triangle, indexCount: c.indexCount, indexType: .uint32, indexBuffer: c.indices,
                                indexBufferOffset: 0)
    }
    enc.popDebugGroup()
  }

  private func pipeline(_ k: Key) throws -> MTLRenderPipelineState {
    if let p = pipelines[k] { return p }
    let fc = MTLFunctionConstantValues()
    var amplified = k.amplified
    fc.setConstantValue(&amplified, type: .bool, index: Int(PLFCAmplified.rawValue))
    let d = MTLRenderPipelineDescriptor()
    d.label = "Plume.RoomOccluder\(k.amplified ? ".amp" : "")"
    d.vertexFunction = try library.makeFunction(name: "vs_room_occluder", constantValues: fc)
    d.fragmentFunction = nil   // depth only
    d.depthAttachmentPixelFormat = k.depthFormat
    if k.depthFormat == .depth32Float_stencil8 { d.stencilAttachmentPixelFormat = k.depthFormat }
    if k.amplified { d.maxVertexAmplificationCount = k.viewCount }
    let c0 = d.colorAttachments[0]!
    c0.pixelFormat = SceneFormats.hdr
    c0.writeMask = []
    let c1 = d.colorAttachments[1]!
    c1.pixelFormat = SceneFormats.glow
    c1.writeMask = []
    let p = try device.makeRenderPipelineState(descriptor: d)
    pipelines[k] = p
    return p
  }
}
