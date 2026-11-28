// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// Castle piece: the dragon. Its body follows the stroke in 3D from the tail (where it starts) to the head (where it
// ends), thickest at the shoulders, with wings, legs, spines along the back and horns.

import simd
import PlumeMath

extension CastleBuilder {
  /// The stroke resampled every `spacing` in 3D and smoothed, so a wobbly hand gives a sinuous body.
  func spine(spacing: Float) -> [Vec3] {
    let raw = path.raw
    guard raw.count >= 2 else { return raw }
    var out = [raw[0]]
    var carry: Float = 0
    for (a, b) in zip(raw, raw.dropFirst()) {
      let seg = simd_distance(a, b)
      guard seg > 1e-6 else { continue }
      var t = spacing - carry
      while t <= seg {
        out.append(a + (b - a) * (t / seg))
        t += spacing
      }
      carry = seg - (t - spacing)
    }
    if let l = out.last, simd_distance(l, raw[raw.count - 1]) > spacing * 0.3 { out.append(raw[raw.count - 1]) }
    for _ in 0 ..< 3 where out.count > 2 {
      let prev = out
      for i in 1 ..< out.count - 1 { out[i] = (prev[i - 1] + prev[i] * 2 + prev[i + 1]) / 4 }
    }
    return out
  }

  mutating func dragon() {
    let pts = spine(spacing: 0.45 * u)
    guard pts.count >= 4 else { return }
    var total: Float = 0
    for (a, b) in zip(pts, pts.dropFirst()) { total += simd_distance(a, b) }
    guard total > 3 * u else { return }
    let up = CastleMesh.up
    let R = min(max(total * 0.085, 0.75 * u), 3 * u)
    let belly = SIMD3<Float>(0.95, 0.83, 0.55)
    let horn = SIMD3<Float>(0.93, 0.88, 0.74)
    let dark = main * 0.55
    // Body thickness along the spine: a thin tail, full at the shoulders, a narrower neck.
    func profile(_ t: Float) -> Float {
      func ss(_ x: Float) -> Float { let c = max(0, min(1, x)); return c * c * (3 - 2 * c) }
      if t < 0.55 { return 0.16 + 0.84 * ss(t / 0.55) }
      if t < 0.74 { return 1 }
      return 1 - 0.4 * ss((t - 0.74) / 0.26)
    }
    // A frame per ring: tangent, side, and back (the side of the ring facing up).
    var acc: Float = 0
    var frames: [(c: Vec3, t: Vec3, s: Vec3, v: Vec3, r: Float, at: Float)] = []
    var lastS = CastleMesh.right(of: facing)
    for i in pts.indices {
      if i > 0 { acc += simd_distance(pts[i - 1], pts[i]) }
      let t = simd_normalize(pts[min(i + 1, pts.count - 1)] - pts[max(i - 1, 0)])
      var s = simd_cross(up, t)
      s = simd_length(s) > 1e-3 ? simd_normalize(s) : lastS
      if simd_dot(s, lastS) < 0 && i > 0 { s = -s }
      var v = simd_normalize(simd_cross(t, s))
      if v.y < 0 { v = -v }
      s = simd_normalize(simd_cross(v, t))
      lastS = s
      let at = acc / total
      frames.append((pts[i], t, s, v, R * profile(at), at))
    }
    let n = 7
    func ring(_ f: (c: Vec3, t: Vec3, s: Vec3, v: Vec3, r: Float, at: Float)) -> [Vec3] {
      (0 ..< n).map { k in
        let a = 2 * Float.pi * Float(k) / Float(n) + .pi / 2
        return f.c + f.s * (cos(a) * f.r) + f.v * (sin(a) * f.r * 0.85)
      }
    }
    var prev = ring(frames[0])
    for i in 1 ..< frames.count {
      let cur = ring(frames[i])
      let axis = (frames[i - 1].c + frames[i].c) / 2
      for k in 0 ..< n {
        let j = (k + 1) % n
        let quad = [prev[k], prev[j], cur[j], cur[k]]
        let mid = quad.reduce(.zero, +) / 4
        let a = 2 * Float.pi * (Float(k) + 0.5) / Float(n) + .pi / 2
        let under = sin(a) < -0.45
        let c = under ? belly * (i % 2 == 0 ? 1 : 0.93) : main * (0.9 + 0.14 * stable(210, i * n + k))
        mesh.face([quad[0], quad[1], quad[2]], c, outward: mid - axis, jitter: 0)
        mesh.face([quad[0], quad[2], quad[3]], c, outward: mid - axis, jitter: 0)
      }
      prev = cur
      if mesh.isFull { return }
    }
    // The tail ends in a spade.
    let f0 = frames[0]
    let tailTip = f0.c - f0.t * (R * 0.9)
    mesh.face(ring(f0), main * 0.8, outward: -f0.t, jitter: 0)
    mesh.doubleFace([f0.c + f0.t * (R * 0.2), f0.c - f0.t * (R * 0.2) + f0.s * (R * 0.55), tailTip], dark)
    mesh.doubleFace([f0.c + f0.t * (R * 0.2), tailTip, f0.c - f0.t * (R * 0.2) - f0.s * (R * 0.55)], dark)
    // Spines along the back.
    for (i, f) in frames.enumerated() where i % 2 == 0 && f.at > 0.08 && f.at < 0.9 {
      let h = R * (0.25 + 0.35 * profile(f.at))
      let root = f.c + f.v * (f.r * 0.8)
      mesh.doubleFace([root - f.t * (h * 0.45), root + f.t * (h * 0.35), root - f.t * (h * 0.4) + f.v * h], dark)
    }
    func frame(at x: Float) -> (c: Vec3, t: Vec3, s: Vec3, v: Vec3, r: Float, at: Float) {
      frames.min { abs($0.at - x) < abs($1.at - x) }!
    }
    // Legs: a front pair at the shoulders, a back pair at the hips.
    for x: Float in [0.48, 0.7] {
      let f = frame(at: x)
      for side: Float in [-1, 1] {
        let hip = f.c + f.s * (side * f.r * 0.7) - f.v * (f.r * 0.2)
        let knee = hip + f.s * (side * R * 0.35) - up * (R * 0.9) + f.t * (R * 0.25)
        let foot = knee - up * (R * 0.75) - f.t * (R * 0.1)
        mesh.cylinder(hip, knee, r0: R * 0.32, r1: R * 0.22, sides: 5, main * 0.92)
        mesh.cylinder(knee, foot, r0: R * 0.22, r1: R * 0.16, sides: 5, main * 0.85)
        for c: Float in [-1, 0, 1] {
          let claw = foot + f.t * (R * 0.32) + f.s * (c * R * 0.12)
          mesh.cylinder(foot, claw, r0: R * 0.07, r1: 0, sides: 3, horn, caps: false)
        }
      }
    }
    // Wings at the shoulders, spread up and out.
    let w = frame(at: 0.66)
    let span = R * 5.2
    let membrane = (main * 0.7 + belly * 0.3) * 0.9
    for side: Float in [-1, 1] {
      let root = w.c + w.s * (side * w.r * 0.6) + w.v * (w.r * 0.55)
      let elbow = root + w.s * (side * span * 0.42) + w.v * (span * 0.42) - w.t * (span * 0.05)
      let tip = root + w.s * (side * span) + w.v * (span * 0.32) - w.t * (span * 0.28)
      let f2 = root + w.s * (side * span * 0.82) - w.v * (span * 0.02) - w.t * (span * 0.5)
      let f3 = root + w.s * (side * span * 0.5) - w.v * (span * 0.08) - w.t * (span * 0.62)
      let back = root - w.t * (R * 1.6)
      for tri in [[root, elbow, tip], [elbow, tip, f2], [elbow, f2, f3], [root, elbow, f3], [root, f3, back]] {
        mesh.doubleFace(tri, membrane)
      }
      for (a, b, r0) in [(root, elbow, R * 0.2), (elbow, tip, R * 0.13), (elbow, f2, R * 0.1), (elbow, f3, R * 0.1)] {
        mesh.cylinder(a, b, r0: r0, r1: r0 * 0.6, sides: 4, dark)
      }
      mesh.cylinder(elbow, elbow + w.v * (R * 0.5) + w.s * (side * R * 0.15), r0: R * 0.09, r1: 0, sides: 3, horn,
                    caps: false)
    }
    // The head at the end of the stroke.
    let h = frames[frames.count - 1]
    let hr = max(h.r, R * 0.7)
    func box(_ c: Vec3, _ half: Vec3, _ color: SIMD3<Float>) {
      mesh.box(center: c, right: h.s, up: h.v, forward: h.t, half: half, color, bottomFace: true, jitter: 0.03)
    }
    box(h.c + h.t * (hr * 0.5), Vec3(hr * 0.75, hr * 0.62, hr * 0.85), main)
    box(h.c + h.t * (hr * 1.55) + h.v * (hr * 0.05), Vec3(hr * 0.5, hr * 0.32, hr * 0.7), main * 1.04)
    box(h.c + h.t * (hr * 1.35) - h.v * (hr * 0.45), Vec3(hr * 0.44, hr * 0.12, hr * 0.7), belly)
    for side: Float in [-1, 1] {
      let eye = h.c + h.t * (hr * 0.95) + h.v * (hr * 0.3) + h.s * (side * hr * 0.66)
      mesh.box(center: eye, right: h.s, up: h.v, forward: h.t, half: Vec3(hr * 0.12, hr * 0.1, hr * 0.14), Tone.gold,
               jitter: 0)
      let nostril = h.c + h.t * (hr * 2.2) + h.v * (hr * 0.3) + h.s * (side * hr * 0.25)
      mesh.box(center: nostril, right: h.s, up: h.v, forward: h.t, half: Vec3(hr * 0.07, hr * 0.05, hr * 0.06),
               Tone.window, jitter: 0)
      let hornRoot = h.c + h.v * (hr * 0.5) + h.s * (side * hr * 0.42) + h.t * (hr * 0.2)
      mesh.cylinder(hornRoot, hornRoot - h.t * (hr * 1.4) + h.v * (hr * 0.75) + h.s * (side * hr * 0.35), r0: hr * 0.17,
                    r1: 0, sides: 5, horn, caps: false)
      // Teeth along the jaw.
      for k in 0 ..< 3 {
        let base = h.c + h.t * (hr * (1.1 + 0.4 * Float(k))) + h.s * (side * hr * 0.4) - h.v * (hr * 0.32)
        mesh.cylinder(base, base - h.v * (hr * 0.18), r0: hr * 0.06, r1: 0, sides: 3, Tone.plaster, caps: false)
      }
    }
  }
}
