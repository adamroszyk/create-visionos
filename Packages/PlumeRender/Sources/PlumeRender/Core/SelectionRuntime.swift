// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// The selection on the render thread (room-and-sharing plan B1.3, option B). Selected strokes stay in their arenas;
// their index ranges are drawn a second time through an extra frame + canvas uniform block per nest level whose
// matrices carry the selection's live transform (`tbRoomFromCanvas * selection`) and whose `params.y` is the
// selection mix the brush shaders tint by (`brushSelectionTint`, PlumeBrushCommon.h). Their normal draw is skipped.
// While the hand moves a selection nothing is regenerated: only this transform changes. A box (GizmoMesh) marks it.
//
// Render-thread confined (the engine owns it). The app posts `RenderCommand.setSelection`.

import Foundation
import Metal
import simd
import PlumeMath
import PlumeShaderTypes

/// What is selected and where it is being moved to. Canvas space.
public struct SelectionSpec: Sendable, Equatable {
  /// Render keys of the selected strokes.
  public var keys: [UInt64]
  /// The selection's live transform (identity when it is not being moved).
  public var transform: TrTransform
  /// The box around the selection before `transform` (nil: no box drawn).
  public var boundsMin: SIMD3<Float>?
  public var boundsMax: SIMD3<Float>?
  /// 0...1: how strongly selected strokes are tinted (`PLCanvasUniforms.params.y`).
  public var tint: Float

  public init(keys: [UInt64], transform: TrTransform = .identity, boundsMin: SIMD3<Float>? = nil,
              boundsMax: SIMD3<Float>? = nil, tint: Float = 1) {
    self.keys = keys
    self.transform = transform
    self.boundsMin = boundsMin
    self.boundsMax = boundsMax
    self.tint = tint
  }

  public static let none = SelectionSpec(keys: [])
}

final class SelectionRuntime {
  private(set) var spec = SelectionSpec.none
  private var keySet = Set<UInt64>()
  /// Store size when the selection was last applied: strokes appended since (a regenerated stroke arriving after the
  /// selection names its key) are marked on the next frame.
  private var appliedStrokeCount = -1
  private let buffer: MTLBuffer
  private let levels: Int
  private static let blockSize = 768   // PLFrameUniforms (512) then PLCanvasUniforms (256), like the engine's levels
  private var currentSlot = 0

  init(device: MTLDevice, slots: Int, levels: Int) {
    self.levels = max(levels, 1)
    buffer = device.makeBuffer(length: slots * self.levels * Self.blockSize, options: .storageModeShared)!
    buffer.label = "Plume.SelectionUniforms"
  }

  var isActive: Bool { !keySet.isEmpty }

  func apply(_ new: SelectionSpec, store: GPUBatchStore) {
    let keys = Set(new.keys)
    if keys != keySet {
      keySet = keys
      store.setSelected(keys)
      appliedStrokeCount = store.strokeCount
    }
    spec = new
  }

  /// Marks strokes that reached the store after the selection was set.
  func sync(_ store: GPUBatchStore) {
    guard !keySet.isEmpty, store.strokeCount != appliedStrokeCount else { return }
    store.setSelected(keySet)
    appliedStrokeCount = store.strokeCount
  }

  /// The selected ranges of every arena, as draws through the selection block.
  func drawItems(_ store: GPUBatchStore) -> [DrawItem] {
    guard isActive else { return [] }
    sync(store)
    var out: [DrawItem] = []
    for a in store.orderedArenas {
      let runs = a.selectedRuns
      guard !runs.isEmpty else { continue }
      var item = DrawItem(family: a.key.family, material: a.key.material, vertexBuffer: a.vertexBuffer,
                          indexBuffer: a.indexBuffer, runs: runs)
      item.selected = true
      out.append(item)
    }
    return out
  }

  /// Writes the selection's copy of each level's frame and canvas blocks (read from the engine's ring, where the
  /// level blocks were just written) for uniform slot `slot`.
  func writeBlocks(ring: UnsafeMutableRawPointer, levelBase: Int, levelStride: Int, levelCount: Int, slot: Int) {
    currentSlot = slot
    guard isActive else { return }
    let sel = spec.transform.matrix
    let selRotation = Self.rotationMatrix(spec.transform.rotation)
    for k in 0 ..< min(levelCount, levels) {
      var f = (ring + levelBase + k * levelStride).load(as: PLFrameUniforms.self)
      var c = (ring + levelBase + k * levelStride + 512).load(as: PLCanvasUniforms.self)
      f.xf_CS = f.xf_CS * sel
      f.xf_I_CS = f.xf_CS.inverse
      c.tbRoomFromCanvas = c.tbRoomFromCanvas * sel
      c.canvasFromTbRoom = c.tbRoomFromCanvas.inverse
      c.normalTbRoomFromCanvas = c.normalTbRoomFromCanvas * selRotation
      c.params.y = min(max(spec.tint, 0), 1)
      let off = offset(slot: slot, block: k)
      (buffer.contents() + off).storeBytes(of: f, as: PLFrameUniforms.self)
      (buffer.contents() + off + 512).storeBytes(of: c, as: PLCanvasUniforms.self)
    }
  }

  /// Binds the selection's blocks of level `block` (frame and canvas, both stages). The caller re-binds the engine's
  /// ring before the next ordinary draw.
  func bind(_ enc: MTLRenderCommandEncoder, block: Int) {
    let off = offset(slot: currentSlot, block: min(block, levels - 1))
    enc.setVertexBuffer(buffer, offset: off, index: Int(PLBindFrame.rawValue))
    enc.setFragmentBuffer(buffer, offset: off, index: Int(PLBindFrame.rawValue))
    enc.setVertexBuffer(buffer, offset: off + 512, index: Int(PLBindCanvas.rawValue))
    enc.setFragmentBuffer(buffer, offset: off + 512, index: Int(PLBindCanvas.rawValue))
  }

  private func offset(slot: Int, block: Int) -> Int { (slot * levels + block) * Self.blockSize }

  private static func rotationMatrix(_ q: simd_quatf) -> simd_float4x4 {
    let r = simd_float3x3(q)
    return simd_float4x4(columns: (SIMD4(r.columns.0, 0), SIMD4(r.columns.1, 0), SIMD4(r.columns.2, 0), SIMD4(0, 0, 0, 1)))
  }

  // MARK: Box

  /// Edge thickness and colour of the selection box (world metres).
  static let boxRadius: Float = 0.0012
  static let boxColor = SIMD4<Float>(0.55, 0.80, 1, 1)

  /// The box around the selection, moved by its transform, as a live mesh in canvas space. Nil without a box.
  func boxMesh(worldFromCanvas: simd_float4x4) -> LiveMesh? {
    guard isActive, let lo = spec.boundsMin, let hi = spec.boundsMax, lo.x <= hi.x, lo.y <= hi.y, lo.z <= hi.z else {
      return nil
    }
    let m = worldFromCanvas * spec.transform.matrix
    func world(_ x: Float, _ y: Float, _ z: Float) -> Vec3 {
      let p = m * SIMD4(x, y, z, 1)
      return Vec3(p.x, p.y, p.z)
    }
    var c: [Vec3] = []
    for i in 0 ..< 8 {
      c.append(world(i & 1 == 0 ? lo.x : hi.x, i & 2 == 0 ? lo.y : hi.y, i & 4 == 0 ? lo.z : hi.z))
    }
    var g = GizmoMesh()
    for (a, b) in [(0, 1), (2, 3), (4, 5), (6, 7), (0, 2), (1, 3), (4, 6), (5, 7), (0, 4), (1, 5), (2, 6), (3, 7)] {
      g.tube(c[a], c[b], radius: Self.boxRadius, color: Self.boxColor, sides: 5)
    }
    for p in c { g.sphere(p, radius: Self.boxRadius * 2.2, color: Self.boxColor) }
    return g.liveMesh(canvasFromWorld: worldFromCanvas.inverse)
  }
}
