// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// Append-only GPU arenas, one per draw-state key (renderer-spec 2.4 `GPUBatchStore`).
// Strokes of the same family, material slot (brush textures and parameters) and cull mode are
// merged into one vertex buffer and one index buffer, so a sketch is a handful of draws. Each
// stroke keeps its index range, so undo/redo and hide are visibility flips that rebuild a list of
// draw runs: no GPU writes (RND-16, v1). Memory reclamation and compaction (erase) arrive with
// RND-27.

import Foundation
import Metal
import StrokeKit

/// A contiguous index range to draw.
struct IndexRun: Equatable {
  var first: Int
  var count: Int
}

final class Arena {
  struct Range {
    var key: UInt64
    var indexStart: Int
    var indexCount: Int
    var visible = true
    /// Drawn by the selection pass (with the selection's transform and tint) instead of the normal one.
    var selected = false
  }

  let key: BrushGroupKey
  /// GPU blend state of the arena's material (the draw bucket).
  let blend: BlendPreset
  private(set) var vertexBuffer: MTLBuffer
  private(set) var indexBuffer: MTLBuffer
  private(set) var vertexBytes = 0
  private(set) var vertexCount = 0
  private(set) var indexCount = 0
  private(set) var ranges: [Range] = []
  private var runsCache: [IndexRun]?
  private var selectedRunsCache: [IndexRun]?
  private let device: MTLDevice

  init(device: MTLDevice, key: BrushGroupKey, blend: BlendPreset) {
    self.device = device
    self.key = key
    self.blend = blend
    // Small start (arenas exist per brush, a sketch may use dozens); `grown` doubles on demand.
    vertexBuffer = device.makeBuffer(length: 1 << 18, options: .storageModeShared)!
    indexBuffer = device.makeBuffer(length: 1 << 18, options: .storageModeShared)!
    vertexBuffer.label = "Plume.Arena.Vertices.\(key.family)"
    indexBuffer.label = "Plume.Arena.Indices.\(key.family)"
  }

  /// Appends a stroke. Never rewrites published ranges; growth swaps in a larger buffer and
  /// Metal keeps the old one alive for command buffers that already reference it.
  func append(_ s: PackedStroke) {
    let vNeed = vertexBytes + s.vertices.count
    let iNeed = (indexCount + s.indices.count) * MemoryLayout<UInt32>.stride
    if vNeed > vertexBuffer.length { vertexBuffer = grown(vertexBuffer, used: vertexBytes, need: vNeed) }
    if iNeed > indexBuffer.length { indexBuffer = grown(indexBuffer, used: indexCount * 4, need: iNeed) }

    s.vertices.withUnsafeBytes { src in
      (vertexBuffer.contents() + vertexBytes).copyMemory(from: src.baseAddress!, byteCount: src.count)
    }
    let base = UInt32(vertexCount)
    let dst = (indexBuffer.contents() + indexCount * 4).assumingMemoryBound(to: UInt32.self)
    for (k, idx) in s.indices.enumerated() { dst[k] = idx &+ base }

    ranges.append(Range(key: s.key, indexStart: indexCount, indexCount: s.indices.count))
    vertexBytes = vNeed
    vertexCount += s.vertexCount
    indexCount += s.indices.count
    runsCache = nil
    selectedRunsCache = nil
  }

  /// Flips visibility of the given strokes. Returns true if anything changed.
  @discardableResult
  func setVisible(_ keys: Set<UInt64>, _ visible: Bool) -> Bool {
    var changed = false
    for i in ranges.indices where keys.contains(ranges[i].key) && ranges[i].visible != visible {
      ranges[i].visible = visible
      changed = true
    }
    if changed { runsCache = nil; selectedRunsCache = nil }
    return changed
  }

  /// Marks exactly `keys` as selected (every other range unselected). Returns true if anything changed.
  @discardableResult
  func setSelected(_ keys: Set<UInt64>) -> Bool {
    var changed = false
    for i in ranges.indices {
      let sel = keys.contains(ranges[i].key)
      if ranges[i].selected != sel { ranges[i].selected = sel; changed = true }
    }
    if changed { runsCache = nil; selectedRunsCache = nil }
    return changed
  }

  /// Visible, selected strokes as index runs (drawn by the selection pass).
  var selectedRuns: [IndexRun] {
    if let r = selectedRunsCache { return r }
    var out: [IndexRun] = []
    for r in ranges where r.visible && r.selected && r.indexCount > 0 {
      if let last = out.last, last.first + last.count == r.indexStart {
        out[out.count - 1].count += r.indexCount
      } else {
        out.append(IndexRun(first: r.indexStart, count: r.indexCount))
      }
    }
    selectedRunsCache = out
    return out
  }

  /// Visible strokes merged into the fewest contiguous index runs (selected ones excluded: the selection pass draws them).
  var visibleRuns: [IndexRun] {
    if let r = runsCache { return r }
    var out: [IndexRun] = []
    for r in ranges where r.visible && !r.selected && r.indexCount > 0 {
      if let last = out.last, last.first + last.count == r.indexStart {
        out[out.count - 1].count += r.indexCount
      } else {
        out.append(IndexRun(first: r.indexStart, count: r.indexCount))
      }
    }
    runsCache = out
    return out
  }

  private func grown(_ old: MTLBuffer, used: Int, need: Int) -> MTLBuffer {
    var size = max(old.length * 2, 1 << 20)
    while size < need { size *= 2 }
    let b = device.makeBuffer(length: size, options: .storageModeShared)!
    b.label = old.label
    if used > 0 { b.contents().copyMemory(from: old.contents(), byteCount: used) }
    return b
  }
}

final class GPUBatchStore {
  private let device: MTLDevice
  private let materials: BrushMaterialTable
  private(set) var arenas: [BrushGroupKey: Arena] = [:]
  /// A stroke key can live in several arenas: a composite brush (HolidayTree) puts each child brush's
  /// pieces under the record's key, each with its own material.
  private var arenasForStroke: [UInt64: [Arena]] = [:]
  private(set) var strokeCount = 0
  private(set) var vertexCount = 0
  private(set) var indexCount = 0

  init(device: MTLDevice, materials: BrushMaterialTable) {
    self.device = device
    self.materials = materials
  }

  /// The arena key of a stroke: its brush's material slot (or the fallback for its blend preset).
  func groupKey(for s: PackedStroke) -> BrushGroupKey {
    BrushGroupKey(family: s.family, material: materials.resolve(brush: s.brush, fallback: s.blend),
                  cullBackfaces: s.cullBackfaces)
  }

  func append(_ s: PackedStroke) {
    let key = groupKey(for: s)
    let arena: Arena
    if let a = arenas[key] { arena = a } else {
      arena = Arena(device: device, key: key, blend: materials[key.material].blend)
      arenas[key] = arena
    }
    arena.append(s)
    if s.key != 0, !(arenasForStroke[s.key]?.contains { $0 === arena } ?? false) {
      arenasForStroke[s.key, default: []].append(arena)
    }
    strokeCount += 1
    vertexCount += s.vertexCount
    indexCount += s.indices.count
  }

  /// Undo/redo/hide: no GPU writes, only the draw runs change.
  func setVisible(_ keys: [UInt64], _ visible: Bool) {
    var byArena: [ObjectIdentifier: (Arena, Set<UInt64>)] = [:]
    for k in keys {
      for a in arenasForStroke[k] ?? [] { byArena[ObjectIdentifier(a), default: (a, [])].1.insert(k) }
    }
    for (_, v) in byArena { v.0.setVisible(v.1, visible) }
  }

  /// The selection (render keys): their ranges draw in the selection pass. Applies to strokes appended later too
  /// (`SelectionRuntime.sync`).
  func setSelected(_ keys: Set<UInt64>) {
    for a in arenas.values { a.setSelected(keys) }
  }

  func removeAll() {
    arenas.removeAll()
    arenasForStroke.removeAll()
    strokeCount = 0
    vertexCount = 0
    indexCount = 0
  }

  /// Draw order: opaque, cut-out, alpha-blended, additive; then family and material for a stable order.
  var orderedArenas: [Arena] {
    arenas.values.sorted {
      ($0.blend.bucket, $0.key.family.rawValue, $0.key.material.index)
        < ($1.blend.bucket, $1.key.family.rawValue, $1.key.material.index)
    }
  }
}
