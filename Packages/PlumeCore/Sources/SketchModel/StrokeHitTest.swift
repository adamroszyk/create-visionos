// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// Which strokes a tool tip touches: the eraser deletes them, the dropper takes the colour of the nearest one. Tilt
// Brush asks the physics engine (`EraserTool`, `DropperTool` test the brush tip's collider against the stroke
// colliders); Plume has no colliders, so a stroke is its control-point polyline thickened by half its width, and the
// tip is a sphere. Everything is in canvas space (the units the control points are stored in).
//
// `StrokeHitIndex` keeps one bounding box per stroke so a probe only walks the polylines of strokes whose box it
// touches; the index is rebuilt lazily for strokes it has not seen yet and forgets erased ones.

import Foundation
import simd
import PlumeMath
import TiltFormat

public struct StrokeHit: Sendable, Equatable {
  public var id: StrokeID
  /// Distance from the probe centre to the stroke's surface (canvas units, 0 or negative when inside it).
  public var distance: Float
}

public struct StrokeHitIndex {
  private struct Entry {
    var min: Vec3
    var max: Vec3
    var radius: Float
    var points: [Vec3]
  }
  private var entries: [StrokeID: Entry] = [:]

  public init() {}

  /// Forgets everything (a new canvas or a loaded sketch).
  public mutating func reset() { entries.removeAll() }

  /// Half the stroke's width in canvas units, never less than `floor` so hair-thin strokes can still be hit.
  static func radius(of record: StrokeRecord, floor: Float) -> Float {
    max(record.brushSize * max(record.brushScale, 1e-6) * 0.5, floor)
  }

  private static func entry(for record: StrokeRecord, floor: Float) -> Entry? {
    guard let first = record.controlPoints.first else { return nil }
    var lo = first.position, hi = first.position
    var points: [Vec3] = []
    points.reserveCapacity(record.controlPoints.count)
    for cp in record.controlPoints {
      let p = cp.position
      lo = simd_min(lo, p)
      hi = simd_max(hi, p)
      points.append(p)
    }
    return Entry(min: lo, max: hi, radius: radius(of: record, floor: floor), points: points)
  }

  /// Distance from `p` to the segment `a`-`b`.
  static func distance(_ p: Vec3, segment a: Vec3, _ b: Vec3) -> Float {
    let ab = b - a
    let len2 = simd_length_squared(ab)
    guard len2 > 1e-12 else { return simd_distance(p, a) }
    let t = min(max(simd_dot(p - a, ab) / len2, 0), 1)
    return simd_distance(p, a + ab * t)
  }

  /// The active strokes of `sketch` within `radius` of `center`, nearest first. `floor` is the smallest half-width a
  /// stroke is given (canvas units).
  /// `excludingLayers`: layers whose strokes are skipped (hidden or locked, `Sketch.uneditableLayers`).
  public mutating func hits(in sketch: Sketch, center: Vec3, radius: Float, floor: Float = 0,
                            excludingLayers: Set<Int> = []) -> [StrokeHit] {
    var out: [StrokeHit] = []
    for id in sketch.order {
      guard let stroke = sketch[id], stroke.isActive else { continue }
      if !excludingLayers.isEmpty, excludingLayers.contains(stroke.layer) { continue }
      if entries[id] == nil { entries[id] = Self.entry(for: stroke.record, floor: floor) }
      guard let e = entries[id] else { continue }
      let reach = radius + e.radius
      if center.x < e.min.x - reach || center.y < e.min.y - reach || center.z < e.min.z - reach
        || center.x > e.max.x + reach || center.y > e.max.y + reach || center.z > e.max.z + reach { continue }
      var best = Float.greatestFiniteMagnitude
      if e.points.count == 1 {
        best = simd_distance(center, e.points[0])
      } else {
        for i in 1 ..< e.points.count {
          best = min(best, Self.distance(center, segment: e.points[i - 1], e.points[i]))
        }
      }
      let surface = best - e.radius
      if surface <= radius { out.append(StrokeHit(id: id, distance: surface)) }
    }
    return out.sorted { $0.distance < $1.distance }
  }

  /// Forgets the boxes of strokes whose control points changed (moved, scaled, duplicated over): they are rebuilt
  /// from the current record at the next probe.
  public mutating func invalidate(_ ids: [StrokeID]) {
    for id in ids { entries[id] = nil }
  }

  /// Drops strokes that left the sketch for good, so the index does not grow without end.
  public mutating func prune(keeping sketch: Sketch) {
    entries = entries.filter { sketch[$0.key] != nil }
  }
}
