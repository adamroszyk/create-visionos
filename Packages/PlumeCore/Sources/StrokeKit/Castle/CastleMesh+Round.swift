// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// Round parts around any axis (wheels, logs, horns, limbs) and rings for bodies that follow a curve (the dragon).

import simd
import PlumeMath

extension CastleMesh {
  /// Two unit vectors perpendicular to unit `axis` and to each other.
  static func basis(around axis: Vec3) -> (Vec3, Vec3) {
    let helper = abs(axis.y) < 0.9 ? up : Vec3(1, 0, 0)
    let e1 = simd_normalize(simd_cross(axis, helper))
    return (e1, simd_cross(axis, e1))
  }

  /// An n-sided frustum from `a` (radius `r0`) to `b` (radius `r1`, 0 for a point) around any axis.
  mutating func cylinder(_ a: Vec3, _ b: Vec3, r0: Float, r1: Float, sides n: Int, phase: Float = 0,
                         _ color: SIMD3<Float>, caps: Bool = true, capColor: SIMD3<Float>? = nil,
                         jitter: Float = 0.05) {
    let len = simd_distance(a, b)
    guard len > 1e-6 else { return }
    let f = (b - a) / len
    let (e1, e2) = Self.basis(around: f)
    func ring(_ c: Vec3, _ r: Float) -> [Vec3] {
      (0 ..< n).map { i in
        let ang = phase + 2 * Float.pi * Float(i) / Float(n)
        return c + (e1 * cos(ang) + e2 * sin(ang)) * r
      }
    }
    let lo = ring(a, r0), hi = ring(b, r1)
    for i in 0 ..< n {
      let j = (i + 1) % n
      let quad = r1 > 1e-6 ? [lo[i], lo[j], hi[j], hi[i]] : [lo[i], lo[j], b]
      let fc = quad.reduce(.zero, +) / Float(quad.count)
      let axisPoint = a + f * simd_dot(fc - a, f)
      face(quad, color, outward: fc - axisPoint, jitter: jitter)
    }
    guard caps else { return }
    if r0 > 1e-6 { face(lo, capColor ?? color, outward: -f, jitter: 0) }
    if r1 > 1e-6 { face(hi, capColor ?? color, outward: f, jitter: 0) }
  }

  /// A wheel standing on the ground plane: centre `c`, turning about horizontal `axle`, `width` across.
  mutating func wheel(center c: Vec3, axle: Vec3, radius r: Float, width w: Float, _ color: SIMD3<Float>,
                      hub: SIMD3<Float>, spokes: Int = 4) {
    let a = simd_normalize(axle)
    // Phase so a vertex points straight down: the wheel touches the ground.
    let (e1, e2) = Self.basis(around: a)
    let down = -Self.up
    let phase = atan2(simd_dot(down, e2), simd_dot(down, e1))
    cylinder(c - a * (w / 2), c + a * (w / 2), r0: r, r1: r, sides: 10, phase: phase, color, capColor: color * 0.82)
    cylinder(c - a * (w * 0.9), c + a * (w * 0.9), r0: r * 0.22, r1: r * 0.22, sides: 6, hub)
    for k in 0 ..< spokes {
      let ang = Float.pi * Float(k) / Float(spokes) + 0.3
      let d = e1 * cos(ang) + e2 * sin(ang)
      for side: Float in [-1, 1] {
        let o = a * (side * (w / 2 + 0.004 * r))
        let p = c + o
        face([p - d * (r * 0.9) - simd_cross(a, d) * (r * 0.07), p + d * (r * 0.9) - simd_cross(a, d) * (r * 0.07),
              p + d * (r * 0.9) + simd_cross(a, d) * (r * 0.07), p - d * (r * 0.9) + simd_cross(a, d) * (r * 0.07)],
             color * 0.62, outward: a * side, jitter: 0)
      }
    }
  }

  /// A rough ball (an octahedron with a waist): stones, fruit, boulders.
  mutating func ball(center c: Vec3, radius r: Float, sides n: Int = 5, phase: Float = 0, _ color: SIMD3<Float>,
                     jitter: Float = 0.08) {
    let waist = c - Self.up * (r * 0.15)
    prism(base: waist, r0: r, r1: r * 0.55, height: r * 0.75, sides: n, phase: phase, color, jitter: jitter)
    prism(base: waist - Self.up * (r * 0.8), r0: r * 0.45, r1: r, height: r * 0.8, sides: n, phase: phase, color,
          topCap: false, bottomCap: true, jitter: jitter)
  }
}
