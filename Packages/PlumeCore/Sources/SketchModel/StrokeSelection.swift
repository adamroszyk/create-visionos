// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// Selection queries for the Select tool (room-and-sharing plan B1): the strokes a pinch-drag passes through, and the
// box around a selection (what the bounding-box gizmo draws and what a grab must start inside). Canvas space.

import Foundation
import PlumeMath
import simd

extension StrokeHitIndex {
  /// Strokes within `radius` of the segment `from`-`to` (sampled every half radius, so a fast drag does not skip a
  /// thin stroke), skipping `excludingLayers`. Unordered, no duplicates.
  public mutating func hits(in sketch: Sketch, along from: Vec3, _ to: Vec3, radius: Float, floor: Float = 0,
                            excludingLayers: Set<Int> = []) -> [StrokeID] {
    let length = simd_distance(from, to)
    let step = max(radius * 0.5, 1e-4)
    let n = min(max(Int((length / step).rounded(.up)), 1), 256)
    var seen = Set<StrokeID>()
    var out: [StrokeID] = []
    for i in 0 ... n {
      let p = simd_mix(from, to, Vec3(repeating: Float(i) / Float(n)))
      for h in hits(in: sketch, center: p, radius: radius, floor: floor, excludingLayers: excludingLayers)
      where seen.insert(h.id).inserted {
        out.append(h.id)
      }
    }
    return out
  }
}

extension Sketch {
  /// The box around the control points of `ids` (active ones only), grown by each stroke's half width. Nil when none.
  public func bounds(of ids: some Sequence<StrokeID>) -> (min: Vec3, max: Vec3)? {
    var lo = Vec3(repeating: .infinity), hi = Vec3(repeating: -.infinity)
    var any = false
    for id in ids {
      guard let s = self[id], s.isActive else { continue }
      let r = s.record.brushSize * max(s.record.brushScale, 1e-6) * 0.5
      for cp in s.record.controlPoints {
        lo = simd_min(lo, cp.position - Vec3(repeating: r))
        hi = simd_max(hi, cp.position + Vec3(repeating: r))
        any = true
      }
    }
    return any ? (lo, hi) : nil
  }

  /// Every active stroke on a layer tools may touch (Select All).
  public var editableActiveStrokes: [StrokeID] {
    let blocked = uneditableLayers
    return order.filter { id in
      guard let s = self[id], s.isActive else { return false }
      return !blocked.contains(s.layer)
    }
  }
}
