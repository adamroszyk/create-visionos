// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// Reads a hand-drawn stroke as a castle gesture: the raw points, an evenly resampled path with smoothed heights,
// and a straightened version (Ramer-Douglas-Peucker on the ground plane) so a wobbly hand still lays walls in clean
// runs with crisp corners.

import simd
import PlumeMath

struct CastlePath {
  /// The stroke's points, consecutive duplicates removed.
  let raw: [Vec3]

  init(_ points: [Vec3]) {
    var out: [Vec3] = []
    for p in points where out.last.map({ simd_distance($0, p) > 1e-4 }) ?? true { out.append(p) }
    raw = out
  }

  var first: Vec3 { raw.first ?? .zero }
  var last: Vec3 { raw.last ?? .zero }

  /// Length along the ground plane.
  var groundLength: Float {
    zip(raw, raw.dropFirst()).reduce(0) { $0 + simd_length(Self.flat($1.1 - $1.0)) }
  }

  var minY: Float { raw.map(\.y).min() ?? 0 }
  var maxY: Float { raw.map(\.y).max() ?? 0 }

  static func flat(_ v: Vec3) -> Vec3 { Vec3(v.x, 0, v.z) }

  /// Points every `spacing` along the ground plane, with heights averaged over `smooth` neighbours either side.
  func resampled(spacing: Float, smooth: Int = 2) -> [Vec3] {
    guard raw.count >= 2, spacing > 0 else { return raw }
    var out = [raw[0]]
    var carry: Float = 0
    for (a, b) in zip(raw, raw.dropFirst()) {
      let seg = simd_length(Self.flat(b - a))
      guard seg > 1e-6 else { continue }
      var t = spacing - carry
      while t <= seg {
        out.append(a + (b - a) * (t / seg))
        t += spacing
      }
      carry = seg - (t - spacing)
    }
    if let l = out.last, simd_length(Self.flat(raw[raw.count - 1] - l)) > spacing * 0.25 { out.append(raw[raw.count - 1]) }
    guard smooth > 0, out.count > 2 else { return out }
    let ys = out.map(\.y)
    for i in out.indices {
      let lo = max(0, i - smooth), hi = min(out.count - 1, i + smooth)
      out[i].y = ys[lo ... hi].reduce(0, +) / Float(hi - lo + 1)
    }
    return out
  }

  /// The resampled path straightened into runs: vertices where the ground-plane direction really changes.
  func straightened(spacing: Float, tolerance: Float) -> [Vec3] {
    let pts = resampled(spacing: spacing)
    guard pts.count > 2 else { return pts }
    var keep = [Bool](repeating: false, count: pts.count)
    keep[0] = true
    keep[pts.count - 1] = true
    var stack = [(0, pts.count - 1)]
    while let (i, j) = stack.popLast() {
      guard j > i + 1 else { continue }
      let a = Self.flat(pts[i]), b = Self.flat(pts[j])
      var best: Float = 0, bestK = -1
      for k in i + 1 ..< j {
        let d = Self.distance(Self.flat(pts[k]), a, b)
        if d > best { best = d; bestK = k }
      }
      if best > tolerance, bestK >= 0 {
        keep[bestK] = true
        stack.append((i, bestK))
        stack.append((bestK, j))
      }
    }
    return pts.indices.filter { keep[$0] }.map { pts[$0] }
  }

  /// True when the stroke ends close to where it started and is long enough to enclose something.
  func isClosed(minLength: Float, gap: Float) -> Bool {
    let len = groundLength
    return raw.count > 3 && len > minLength && simd_length(Self.flat(last - first)) < max(gap, len * 0.12)
  }

  static func distance(_ p: Vec3, _ a: Vec3, _ b: Vec3) -> Float {
    let ab = b - a
    let l2 = simd_length_squared(ab)
    guard l2 > 1e-12 else { return simd_distance(p, a) }
    let t = max(0, min(1, simd_dot(p - a, ab) / l2))
    return simd_distance(p, a + ab * t)
  }

  /// Points every `step` along a polyline, each with its ground-plane heading.
  static func stations(along pts: [Vec3], step: Float, start: Float = 0) -> [(p: Vec3, dir: Vec3)] {
    guard pts.count >= 2, step > 0 else { return [] }
    var out: [(Vec3, Vec3)] = []
    var next = start
    var acc: Float = 0
    for (a, b) in zip(pts, pts.dropFirst()) {
      let seg = simd_length(flat(b - a))
      guard seg > 1e-6 else { continue }
      let dir = flat(b - a) / seg
      while next <= acc + seg {
        out.append((a + (b - a) * ((next - acc) / seg), dir))
        next += step
      }
      acc += seg
    }
    return out
  }
}
