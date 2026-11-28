// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// Live strokes (renderer-spec 2.4 `LiveStrokeSource` / `LiveStrokeRing`): geometry that changes
// every frame (the stroke being painted, the brush cursor) is packed on the render thread right
// after the optimal-input wait and drawn from per-frame-slot buffers. A finished stroke is
// returned as a commit and appended to the static batch store in the same frame.

import Foundation
import Metal
import simd
import PlumeMath
import StrokeKit

/// Per-frame geometry in canvas space (Unity left-handed decimetres), drawn for one frame only.
public struct LiveMesh: @unchecked Sendable {
  public var family: VertexFamily
  public var blend: BlendPreset
  /// Brush (descriptor GUID) whose material draws this mesh; nil = the fallback for `blend`
  /// (the brush cursor and other non-brush geometry).
  public var brush: UUID?
  public var vertices: [UInt8]
  /// Local (0-based) triangle indices.
  public var indices: [UInt32]
  /// True for the stroke being painted, which shows in every level of a nest; false for the brush cursor and the preview.
  public var nestable: Bool

  public init(family: VertexFamily, blend: BlendPreset, brush: UUID? = nil, vertices: [UInt8], indices: [UInt32],
              nestable: Bool = false) {
    self.family = family
    self.blend = blend
    self.brush = brush
    self.vertices = vertices
    self.indices = indices
    self.nestable = nestable
  }
}

public struct LiveFrameContext: Sendable {
  /// ARKit/CompositorServices time at which anchors (hands) should be queried.
  public var time: TimeInterval
  public var frameIndex: Int
  /// Last known head pose in world space.
  public var headPose: simd_float4x4?
  /// Maps visionOS world space (metres, right-handed) to canvas space (decimetres, left-handed).
  public var tbRoomFromWorld: simd_float4x4
  public var worldFromTbRoom: simd_float4x4
  /// False until the sketch has a placement (input is ignored until then).
  public var placed: Bool
}

public struct LiveFrameOutput: @unchecked Sendable {
  public var meshes: [LiveMesh] = []
  /// Strokes finished this frame, with their `key` set. Appended to the batch store.
  public var commits: [PackedStroke] = []
  /// A stroke is being drawn (the zoom must not renumber nest levels under it).
  public var strokeActive = false
  /// Both fists hold the painting (no painting this frame).
  public var grabbing = false
  /// How far the grab moved the painting this frame, world space (nil when it did not move).
  public var worldGrabDelta: TrTransform?
  public init(meshes: [LiveMesh] = [], commits: [PackedStroke] = []) {
    self.meshes = meshes
    self.commits = commits
  }
}

/// Called on the render thread once per frame (never the main actor).
public protocol LiveStrokeSource: AnyObject {
  func updateLiveStrokes(_ context: LiveFrameContext) -> LiveFrameOutput
}

/// One draw: a vertex buffer, an index buffer and the index runs to draw.
struct DrawItem {
  var family: VertexFamily
  var material: MaterialSlotID
  var vertexBuffer: MTLBuffer
  var indexBuffer: MTLBuffer
  var runs: [IndexRun]
  /// Drawn once per nest level (stored strokes and the stroke being painted); false = once, at the main level.
  var nestable = true
  /// Selected strokes: drawn through the selection's uniform blocks (SelectionRuntime.swift).
  var selected = false
}

/// Per-frame-slot vertex/index buffers for live meshes (3 frames in flight).
final class LiveStrokeRing {
  private struct Entry {
    var vertex: MTLBuffer
    var index: MTLBuffer
  }

  private let device: MTLDevice
  private var slots: [[Entry]]

  init(device: MTLDevice, slotCount: Int = 3) {
    self.device = device
    slots = Array(repeating: [], count: slotCount)
  }

  /// Copies `meshes` into the buffers of `slot` and returns the draws. Call only after the
  /// in-flight semaphore guarantees the GPU is done with this slot.
  func write(_ meshes: [LiveMesh], slot: Int, materials: BrushMaterialTable) -> [DrawItem] {
    var items: [DrawItem] = []
    for (i, m) in meshes.enumerated() where !m.indices.isEmpty && !m.vertices.isEmpty {
      if slots[slot].count <= i { slots[slot].append(makeEntry(vertexBytes: m.vertices.count, indexBytes: m.indices.count * 4)) }
      var e = slots[slot][i]
      if e.vertex.length < m.vertices.count { e.vertex = makeBuffer(m.vertices.count, "Plume.Live.Vertices") }
      if e.index.length < m.indices.count * 4 { e.index = makeBuffer(m.indices.count * 4, "Plume.Live.Indices") }
      slots[slot][i] = e
      m.vertices.withUnsafeBytes { e.vertex.contents().copyMemory(from: $0.baseAddress!, byteCount: $0.count) }
      m.indices.withUnsafeBytes { e.index.contents().copyMemory(from: $0.baseAddress!, byteCount: $0.count) }
      items.append(DrawItem(family: m.family, material: materials.resolve(brush: m.brush, fallback: m.blend),
                            vertexBuffer: e.vertex, indexBuffer: e.index,
                            runs: [IndexRun(first: 0, count: m.indices.count)], nestable: m.nestable))
    }
    return items
  }

  private func makeEntry(vertexBytes: Int, indexBytes: Int) -> Entry {
    Entry(vertex: makeBuffer(vertexBytes, "Plume.Live.Vertices"), index: makeBuffer(indexBytes, "Plume.Live.Indices"))
  }

  private func makeBuffer(_ needed: Int, _ label: String) -> MTLBuffer {
    var size = 64 * 1024
    while size < needed { size *= 2 }
    let b = device.makeBuffer(length: size, options: .storageModeShared)!
    b.label = label
    return b
  }
}
