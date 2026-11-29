// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// A procedural stroke's spine: the knots resampled into an even Catmull-Rom curve, with arc length, a
// parallel-transported frame (no twist, no flip when the stroke turns upright), the hand's own "up" (the pointer's
// roll, for ribbons and feathers that should turn with the wrist) and the pressure at every sample.

import simd
import PlumeMath

struct CraftPath {
  struct Sample {
    var p: Vec3
    /// Unit tangent.
    var t: Vec3
    /// Transported normal and binormal (t, n, b orthonormal).
    var n: Vec3
    var b: Vec3
    /// The pointer's up, made perpendicular to the tangent: the wrist's roll.
    var hand: Vec3
    /// Arc length from the start of the stroke.
    var s: Float
    var pressure: Float
  }

  private(set) var samples: [Sample] = []
  var length: Float { samples.last?.s ?? 0 }
  var isEmpty: Bool { samples.isEmpty }
  var first: Vec3 { samples.first?.p ?? .zero }
  var last: Vec3 { samples.last?.p ?? .zero }

  /// `points`, `ups` (the pointer's up per knot) and `pressures` are per knot; `step` is the resampling spacing.
  init(points: [Vec3], ups: [Vec3], pressures: [Float], step: Float) {
    // Drop knots that did not move (the brush starts with the first knot twice).
    var pts: [Vec3] = [], hu: [Vec3] = [], pr: [Float] = []
    let eps = max(step * 0.05, 1e-5)
    for i in points.indices {
      if let l = pts.last, simd_distance(l, points[i]) < eps {
        hu[hu.count - 1] = ups[i]; pr[pr.count - 1] = pressures[i]
        continue
      }
      pts.append(points[i]); hu.append(ups[i]); pr.append(pressures[i])
    }
    guard pts.count >= 2 else { return }

    var pos: [Vec3] = [], up: [Vec3] = [], press: [Float] = []
    let n = pts.count
    for i in 0 ..< n - 1 {
      let p0 = pts[max(i - 1, 0)], p1 = pts[i], p2 = pts[i + 1], p3 = pts[min(i + 2, n - 1)]
      let m = max(1, Int((simd_distance(p1, p2) / max(step, 1e-5)).rounded(.up)))
      for j in 0 ..< m {
        let f = Float(j) / Float(m)
        pos.append(Self.catmullRom(p0, p1, p2, p3, f))
        up.append(hu[i] + (hu[i + 1] - hu[i]) * f)
        press.append(pr[i] + (pr[i + 1] - pr[i]) * f)
      }
    }
    pos.append(pts[n - 1]); up.append(hu[n - 1]); press.append(pr[n - 1])

    var s: Float = 0
    var frameN = Vec3.zero
    for i in pos.indices {
      if i > 0 { s += simd_distance(pos[i - 1], pos[i]) }
      let d = pos[min(i + 1, pos.count - 1)] - pos[max(i - 1, 0)]
      let t = simd_length(d) > 1e-9 ? simd_normalize(d) : (samples.last?.t ?? Vec3(0, 0, 1))
      let hand = Self.perpendicular(up[i], to: t) ?? Self.perpendicular(Vec3(0, 1, 0), to: t) ?? CraftMesh.basis(t).0
      if i == 0 {
        frameN = hand
      } else {
        frameN = Self.perpendicular(frameN, to: t) ?? hand
      }
      samples.append(Sample(p: pos[i], t: t, n: frameN, b: simd_cross(t, frameN), hand: hand, s: s,
                            pressure: press[i]))
    }
  }

  /// `v` without its component along unit `t`, normalised; nil when `v` is (nearly) parallel to `t`.
  static func perpendicular(_ v: Vec3, to t: Vec3) -> Vec3? {
    let p = v - t * simd_dot(v, t)
    let l = simd_length(p)
    return l > 1e-4 ? p / l : nil
  }

  static func catmullRom(_ p0: Vec3, _ p1: Vec3, _ p2: Vec3, _ p3: Vec3, _ t: Float) -> Vec3 {
    let t2 = t * t, t3 = t2 * t
    let a = 2 * p1
    let b = (p2 - p0) * t
    // Split into typed steps (same evaluation order) so older compilers type-check it quickly.
    let c1: Vec3 = 2 * p0 - 5 * p1
    let c2: Vec3 = c1 + 4 * p2 - p3
    let c: Vec3 = c2 * t2
    let d1: Vec3 = 3 * p1 - p0
    let d2: Vec3 = d1 - 3 * p2 + p3
    let d: Vec3 = d2 * t3
    let sum: Vec3 = a + b + c + d
    return sum * 0.5
  }

  /// The spine at arc length `s` (clamped), interpolated between samples.
  func at(_ s: Float) -> Sample {
    guard let firstSample = samples.first else {
      return Sample(p: .zero, t: Vec3(0, 0, 1), n: Vec3(0, 1, 0), b: Vec3(1, 0, 0), hand: Vec3(0, 1, 0), s: 0,
                    pressure: 1)
    }
    if s <= 0 { return firstSample }
    if s >= length { return samples[samples.count - 1] }
    var lo = 0, hi = samples.count - 1
    while hi - lo > 1 {
      let mid = (lo + hi) / 2
      if samples[mid].s < s { lo = mid } else { hi = mid }
    }
    let a = samples[lo], b = samples[hi]
    let f = b.s > a.s ? (s - a.s) / (b.s - a.s) : 0
    func mix(_ x: Vec3, _ y: Vec3) -> Vec3 {
      let v = x + (y - x) * f
      return simd_length(v) > 1e-9 ? simd_normalize(v) : x
    }
    let t = mix(a.t, b.t)
    let n = Self.perpendicular(mix(a.n, b.n), to: t) ?? a.n
    return Sample(p: a.p + (b.p - a.p) * f, t: t, n: n, b: simd_cross(t, n),
                  hand: Self.perpendicular(mix(a.hand, b.hand), to: t) ?? n, s: s,
                  pressure: a.pressure + (b.pressure - a.pressure) * f)
  }

  /// Arc lengths every `spacing`, starting `offset` in: station `i` stays put as the stroke grows.
  func stations(every spacing: Float, offset: Float = 0, endMargin: Float = 0) -> [Float] {
    guard spacing > 1e-6, length > 0 else { return [] }
    var out: [Float] = []
    var s = offset
    while s <= length - endMargin, out.count < 4096 {
      out.append(s)
      s += spacing
    }
    return out
  }

  /// `count + 1` evenly spaced arc lengths from `a` to `b`.
  static func span(_ a: Float, _ b: Float, count: Int) -> [Float] {
    (0 ... max(count, 1)).map { a + (b - a) * Float($0) / Float(max(count, 1)) }
  }
}
