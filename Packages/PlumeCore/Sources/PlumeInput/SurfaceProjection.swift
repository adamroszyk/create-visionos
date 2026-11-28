// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// Painting onto real surfaces (feature 3, "Surface"): the fingertip is pulled onto the nearest real surface in reach,
// a detected plane (floor, table, wall) or a scene-reconstruction mesh triangle, and the stroke stays on the surface
// it started on (hysteresis: the surface holds the stroke out to `holdReach`, and no other surface can take it).
// World space: visionOS metres, +Y up.

import Foundation
import simd
import PlumeMath

/// A point on a real surface and the surface's normal there, facing the point that was projected.
public struct SurfaceHit: Sendable, Equatable {
  public enum Source: Sendable, Hashable {
    case plane(UUID)
    case mesh(UUID)
  }
  public var point: Vec3
  /// Unit normal on the side of the projected point.
  public var normal: Vec3
  /// Distance from the projected point to `point` (metres).
  public var distance: Float
  public var source: Source

  public init(point: Vec3, normal: Vec3, distance: Float, source: Source) {
    self.point = point
    self.normal = normal
    self.distance = distance
    self.source = source
  }
}

public struct SurfaceProjection: Sendable {
  /// How close the tip must come for a surface to take it (metres).
  public var reach: Float
  /// How far the tip may wander from the surface the stroke started on before the stroke leaves it.
  public var holdReach: Float
  /// Slack around a plane's rectangle: detected planes stop short of real edges.
  public var edgeMargin: Float
  /// The surface the current stroke is on (nil between strokes or while free).
  public private(set) var locked: SurfaceHit.Source?
  /// The side of that surface the stroke started on: a hand that sinks into a table keeps painting on top of it.
  public private(set) var lockedNormal: Vec3?

  public static let defaultReach: Float = 0.04
  /// How far a painted point is lifted off the surface along the normal, so it does not z-fight the real thing.
  public static let lift: Float = 0.002

  public init(reach: Float = SurfaceProjection.defaultReach, holdReach: Float = 0.10, edgeMargin: Float = 0.03) {
    self.reach = reach
    self.holdReach = max(holdReach, reach)
    self.edgeMargin = edgeMargin
  }

  /// Forgets the surface of the last stroke (call when a stroke begins or ends).
  public mutating func reset() {
    locked = nil
    lockedNormal = nil
  }

  /// The stroke's surface point for `p`: the locked surface while it is within `holdReach`, else the nearest surface
  /// in `reach` (which then becomes the locked one). Nil leaves the point free.
  public mutating func project(_ p: Vec3, in room: RoomGeometry) -> SurfaceHit? {
    if let source = locked {
      if var hit = Self.nearest(to: p, in: room, within: holdReach, edgeMargin: edgeMargin, only: source) {
        if let side = lockedNormal, simd_dot(hit.normal, side) < 0 { hit.normal = -hit.normal }
        return hit
      }
      reset()
    }
    guard let hit = Self.nearest(to: p, in: room, within: reach, edgeMargin: edgeMargin) else { return nil }
    locked = hit.source
    lockedNormal = hit.normal
    return hit
  }

  /// Stateless: the nearest surface point within `within` metres (the hover ring).
  public func nearest(to p: Vec3, in room: RoomGeometry) -> SurfaceHit? {
    Self.nearest(to: p, in: room, within: reach, edgeMargin: edgeMargin)
  }

  public static func nearest(to p: Vec3, in room: RoomGeometry, within maxDistance: Float, edgeMargin: Float = 0.03,
                             only: SurfaceHit.Source? = nil) -> SurfaceHit? {
    var best: SurfaceHit?
    func consider(_ h: SurfaceHit?) {
      guard let h, h.distance <= maxDistance else { return }
      if best == nil || h.distance < best!.distance { best = h }
    }
    for s in room.surfaces {
      if let only, only != .plane(s.id) { continue }
      consider(project(p, onto: s, edgeMargin: edgeMargin))
    }
    for m in room.meshes {
      if let only, only != .mesh(m.id) { continue }
      consider(project(p, onto: m, within: maxDistance))
    }
    return best
  }

  /// `p` dropped onto the plane of `s`, if its foot lies on the rectangle (grown by `edgeMargin`).
  public static func project(_ p: Vec3, onto s: RoomSurface, edgeMargin: Float) -> SurfaceHit? {
    let d = p - s.center
    let h = simd_dot(d, s.normal)
    let u = simd_dot(d, s.axisU), v = simd_dot(d, s.axisV)
    guard abs(u) <= s.halfExtent.x + edgeMargin, abs(v) <= s.halfExtent.y + edgeMargin else { return nil }
    let n = h >= 0 ? s.normal : -s.normal
    return SurfaceHit(point: p - s.normal * h, normal: n, distance: abs(h), source: .plane(s.id))
  }

  /// The closest point to `p` on any triangle of `m` within `maxDistance`.
  public static func project(_ p: Vec3, onto m: RoomMesh, within maxDistance: Float) -> SurfaceHit? {
    guard m.triangleCount > 0 else { return nil }
    // Mesh anchors are rigid: local = R^T (p - t).
    let r = simd_float3x3(SIMD3(m.worldFromMesh.columns.0.x, m.worldFromMesh.columns.0.y, m.worldFromMesh.columns.0.z),
                          SIMD3(m.worldFromMesh.columns.1.x, m.worldFromMesh.columns.1.y, m.worldFromMesh.columns.1.z),
                          SIMD3(m.worldFromMesh.columns.2.x, m.worldFromMesh.columns.2.y, m.worldFromMesh.columns.2.z))
    let t = Vec3(m.worldFromMesh.columns.3.x, m.worldFromMesh.columns.3.y, m.worldFromMesh.columns.3.z)
    let q = r.transpose * (p - t)
    // Cheap reject: the point is not near the mesh's box.
    let lo = m.boundsMin - Vec3(repeating: maxDistance), hi = m.boundsMax + Vec3(repeating: maxDistance)
    guard all(q .>= lo), all(q .<= hi) else { return nil }
    var bestD2 = maxDistance * maxDistance
    var bestPoint: Vec3?
    var bestNormal = Vec3(0, 1, 0)
    let pos = m.positions, idx = m.indices
    var i = 0
    while i + 2 < idx.count {
      let ia = Int(idx[i]), ib = Int(idx[i + 1]), ic = Int(idx[i + 2])
      i += 3
      guard ia < pos.count, ib < pos.count, ic < pos.count else { continue }
      let a = pos[ia], b = pos[ib], c = pos[ic]
      let cp = closestPointOnTriangle(q, a, b, c)
      let d2 = simd_length_squared(q - cp)
      if d2 < bestD2 {
        let fn = simd_cross(b - a, c - a)
        guard simd_length_squared(fn) > 1e-14 else { continue }
        bestD2 = d2
        bestPoint = cp
        bestNormal = simd_normalize(fn)
      }
    }
    guard let local = bestPoint else { return nil }
    // Face the projected point: the side the hand is on.
    if simd_dot(q - local, bestNormal) < 0 { bestNormal = -bestNormal }
    return SurfaceHit(point: r * local + t, normal: simd_normalize(r * bestNormal), distance: bestD2.squareRoot(),
                      source: .mesh(m.id))
  }

  /// Ericson, Real-Time Collision Detection 5.1.5.
  public static func closestPointOnTriangle(_ p: Vec3, _ a: Vec3, _ b: Vec3, _ c: Vec3) -> Vec3 {
    let ab = b - a, ac = c - a, ap = p - a
    let d1 = simd_dot(ab, ap), d2 = simd_dot(ac, ap)
    if d1 <= 0, d2 <= 0 { return a }
    let bp = p - b
    let d3 = simd_dot(ab, bp), d4 = simd_dot(ac, bp)
    if d3 >= 0, d4 <= d3 { return b }
    let vc = d1 * d4 - d3 * d2
    if vc <= 0, d1 >= 0, d3 <= 0 { return a + ab * (d1 / (d1 - d3)) }
    let cp = p - c
    let d5 = simd_dot(ab, cp), d6 = simd_dot(ac, cp)
    if d6 >= 0, d5 <= d6 { return c }
    let vb = d5 * d2 - d1 * d6
    if vb <= 0, d2 >= 0, d6 <= 0 { return a + ac * (d2 / (d2 - d6)) }
    let va = d3 * d6 - d5 * d4
    if va <= 0, d4 - d3 >= 0, d5 - d6 >= 0 { return b + (c - b) * ((d4 - d3) / ((d4 - d3) + (d5 - d6))) }
    let denom = 1 / (va + vb + vc)
    return a + ab * (vb * denom) + ac * (vc * denom)
  }
}
