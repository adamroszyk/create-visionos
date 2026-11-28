// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// Toys and treats on the Craft page: fireworks bursting over their launch tubes, meshing clockwork gears, glowing
// circuit traces, hanging origami cranes, mirror balls, pinwheels, paper planes, a sushi conveyor, a chocolate drip,
// a chunky cable knit and a piano keyboard. Same rules as the other strokes: the ink is the main colour (paper, brass,
// yarn, lacquer, plates), materials stay real where they must (rice, ivory, steel), every element is anchored at an
// arc length and emitted in its chunk.

import simd
import PlumeMath

/// A toy's own axes: forward, side (its left) and up, about an origin.
private struct ToyFrame {
  var o: Vec3
  var f: Vec3
  var s: Vec3
  var u: Vec3

  init(_ o: Vec3, forward: Vec3, up: Vec3) {
    self.o = o
    f = simd_normalize(forward)
    u = CraftPath.perpendicular(up, to: f) ?? CraftMesh.basis(f).0
    s = simd_cross(u, f)
  }

  func at(_ x: Float, _ y: Float, _ z: Float) -> Vec3 { o + f * x + s * y + u * z }
  func dir(_ x: Float, _ y: Float, _ z: Float) -> Vec3 { simd_normalize(f * x + s * y + u * z) }
}

extension CraftBuilder {
  // MARK: Shared toy shapes

  /// A flat-faced block standing on `base` along `up`: half extents `bottom` (along x, across) at its foot and `top`
  /// at its head, `h` tall. `topF` shades the top face (the rest gets `f`).
  private func toyBlock(_ base: Vec3, x: Vec3, up: Vec3, bottom: SIMD2<Float>, top: SIMD2<Float>, h: Float,
                        _ f: CraftFinish, topF: CraftFinish? = nil) {
    guard h > 1e-6, !mesh.isFull else { return }
    let u = simd_normalize(up)
    let ex = CraftPath.perpendicular(x, to: u) ?? CraftMesh.basis(u).0
    let ey = simd_cross(u, ex)
    func p(_ sx: Float, _ sy: Float, _ hi: Bool) -> Vec3 {
      let hv = hi ? top : bottom
      return base + ex * (sx * hv.x) + ey * (sy * hv.y) + (hi ? u * h : .zero)
    }
    let mid = base + u * (h * 0.5)
    let corners: [(Float, Float)] = [(-1, -1), (1, -1), (1, 1), (-1, 1)]
    mesh.facet(corners.map { p($0.0, $0.1, true) }, outward: u, topF ?? f)
    mesh.facet(corners.map { p($0.0, $0.1, false) }, outward: -u, f)
    for k in 0 ..< 4 {
      let a = corners[k], b = corners[(k + 1) % 4]
      let quad = [p(a.0, a.1, false), p(b.0, b.1, false), p(b.0, b.1, true), p(a.0, a.1, true)]
      let c = (quad[0] + quad[1] + quad[2] + quad[3]) * 0.25
      mesh.facet(quad, outward: c - mid, f)
    }
  }

  /// A block centred on `c`.
  private func toyBox(_ c: Vec3, x: Vec3, up: Vec3, half: Vec3, _ f: CraftFinish, topF: CraftFinish? = nil) {
    let u = simd_normalize(up)
    toyBlock(c - u * half.z, x: x, up: u, bottom: SIMD2(half.x, half.y), top: SIMD2(half.x, half.y), h: half.z * 2, f,
             topF: topF)
  }

  /// A thin sheet seen from both sides: `front` on the side `toward` points to, `back` on the other.
  private func toyPaper(_ pts: [Vec3], toward: Vec3, _ front: CraftFinish, _ back: CraftFinish) {
    mesh.facet(pts, outward: toward, front)
    mesh.facet(pts, outward: -toward, back)
  }

  /// A slab along the spine from `s0` to `s1`, lying in the spine's ground plane (up is `upish`): from `x.x` to `x.y`
  /// to the left of travel and from `z.x` to `z.y` up. Flat faces, square ends only at the stroke's own ends.
  /// `finish(smp, face)`: 0 top, 1 bottom, 2 left, 3 right, 4 ends.
  private func toySlab(_ s0: Float, _ s1: Float, step: Float, x: (CraftPath.Sample) -> SIMD2<Float>,
                       z: (CraftPath.Sample) -> SIMD2<Float>, finish: (CraftPath.Sample, Int) -> CraftFinish) {
    guard s1 > s0 + 1e-5, !mesh.isFull else { return }
    let n = max(1, Int(((s1 - s0) / max(step, 1e-4)).rounded(.up)))
    struct Row { var smp: CraftPath.Sample; var up: Vec3; var side: Vec3; var x: SIMD2<Float>; var z: SIMD2<Float> }
    let rows: [Row] = (0 ... n).map { k in
      let smp = path.at(s0 + (s1 - s0) * Float(k) / Float(n))
      let up = upish(smp)
      return Row(smp: smp, up: up, side: simd_cross(up, smp.t), x: x(smp), z: z(smp))
    }
    func corner(_ r: Row, _ ix: Int, _ iz: Int) -> Vec3 { r.smp.p + r.side * r.x[ix] + r.up * r.z[iz] }
    // (corner a, corner b, normal) per long face.
    let faces: [((Int, Int), (Int, Int), (Row) -> Vec3)] = [
      ((0, 1), (1, 1), { $0.up }), ((0, 0), (1, 0), { -$0.up }), ((1, 0), (1, 1), { $0.side }),
      ((0, 0), (0, 1), { -$0.side }),
    ]
    for (fi, face) in faces.enumerated() {
      var prev: (Int32, Int32)?
      for r in rows {
        let f = finish(r.smp, fi)
        let a = mesh.vert(corner(r, face.0.0, face.0.1), face.2(r), f)
        let b = mesh.vert(corner(r, face.1.0, face.1.1), face.2(r), f)
        if let (pa, pb) = prev { mesh.quad(pa, pb, b, a) }
        prev = (a, b)
      }
    }
    for (row, away) in [(rows[0], Float(-1)), (rows[n], Float(1))] {
      let atEnd = away < 0 ? s0 <= 0 : s1 >= path.length
      guard atEnd else { continue }
      let pts = [corner(row, 0, 0), corner(row, 1, 0), corner(row, 1, 1), corner(row, 0, 1)]
      mesh.facet(pts, outward: row.smp.t * away, finish(row.smp, 4))
    }
  }

  /// An ellipsoid with radii `rx`, `ry`, `rz` along `ex`, `ey`, `ez`, pushed out by `bump(dir)` (1 = smooth).
  private func toyEllipsoid(_ c: Vec3, ex: Vec3, ey: Vec3, ez: Vec3, rx: Float, ry: Float, rz: Float, rows: Int,
                            sides: Int, bump: (Vec3) -> Float = { _ in 1 }, finish: (Vec3) -> CraftFinish) {
    guard rx > 1e-6, ry > 1e-6, rz > 1e-6, !mesh.isFull else { return }
    var prev: [Int32] = []
    for i in 0 ... rows {
      let phi = Float(i) / Float(rows) * .pi
      var ring: [Int32] = []
      let count = (i == 0 || i == rows) ? 1 : sides + 1
      for j in 0 ..< count {
        let th = Float(j) / Float(sides) * 2 * .pi
        let d = Vec3(sin(phi) * cos(th), sin(phi) * sin(th), cos(phi))
        let p = c + (ex * (rx * d.x) + ey * (ry * d.y) + ez * (rz * d.z)) * bump(d)
        let n = ex * (d.x / rx) + ey * (d.y / ry) + ez * (d.z / rz)
        ring.append(mesh.vert(p, n, finish(d)))
      }
      if !prev.isEmpty {
        if prev.count == 1 {
          for j in 0 ..< sides { mesh.tri(prev[0], ring[j], ring[j + 1]) }
        } else if ring.count == 1 {
          for j in 0 ..< sides { mesh.tri(prev[j], prev[j + 1], ring[0]) }
        } else {
          for j in 0 ..< sides { mesh.quad(prev[j], prev[j + 1], ring[j + 1], ring[j]) }
        }
      }
      prev = ring
    }
  }

  /// `n` directions spread evenly over the sphere (a Fibonacci lattice).
  private static func toySphereDirections(_ n: Int) -> [Vec3] {
    (0 ..< n).map { k in
      let y = 1 - 2 * (Float(k) + 0.5) / Float(n)
      let rr = max(0, 1 - y * y).squareRoot()
      let a = Float(k) * 2.399963
      return Vec3(rr * cos(a), y, rr * sin(a))
    }
  }

  // MARK: Fireworks

  func fireworks() {
    let up = Self.worldUp
    let gold = SIMD3<Float>(1, 0.74, 0.32)
    let palette: [SIMD3<Float>] = [SIMD3(1, 0.3, 0.32), SIMD3(0.35, 1, 0.5), SIMD3(0.4, 0.6, 1), SIMD3(1, 0.8, 0.35),
                                   SIMD3(0.85, 0.45, 1), SIMD3(1, 0.95, 0.9), SIMD3(0.3, 0.95, 1)]
    for (i, s) in stations(every: size * 1.5, offset: size * 0.5) {
      let smp = path.at(s)
      let g = girth(smp)
      let fwd = CraftMesh.horizontal(smp.t, fallback: smp.b)
      let side = simd_cross(up, fwd)
      // The launch tube: a paper-wrapped mortar with a dark mouth.
      let tubeH = g * 0.32, tubeR = g * 0.09
      let wrap = i % 3 == 0 ? Self.tone(vary(ink, i), v: 0.8) : (i % 3 == 1 ? SIMD3(0.8, 0.2, 0.18) : SIMD3(0.86, 0.8, 0.66))
      mesh.rod(smp.p, smp.p + up * tubeH, r0: tubeR * 1.05, r1: tubeR, sides: 8, caps: false, CraftFinish(wrap, gloss: 0.3))
      mesh.lathe(base: smp.p + up * tubeH, axis: up,
                 profile: [(tubeR, 0), (tubeR * 0.82, 0), (tubeR * 0.82, -tubeH * 0.4)], sides: 8) { _ in
        CraftFinish(SIMD3(0.08, 0.07, 0.06), gloss: 0.1)
      }

      // The rocket's climb: leaning a little, curving outwards, a faint wiggle.
      let H = g * (2.6 + 1.6 * r(i, 1))
      let lean = side * (rs(i, 2) * 0.32) + fwd * (rs(i, 3) * 0.2)
      func climb(_ u: Float) -> Vec3 {
        smp.p + up * (tubeH + H * u) + lean * (H * u * u) + side * (sin(u * 9 + Float(i)) * g * 0.025 * u)
      }
      // Age: rockets near the moving tip are still climbing; further back they have burst.
      let age = growth(s, reach: size * 4, floor: 0)
      let rising = age < 0.55
      let headU = rising ? age / 0.55 : 1
      let trailN = 9
      let trail = (0 ... trailN).map { climb(headU * Float($0) / Float(trailN)) }
      let trailR = (0 ... trailN).map { k -> Float in g * (0.006 + 0.012 * Float(k) / Float(trailN)) }
      mesh.tube(trail, radii: trailR, sides: 4, caps: false) { k, _ in
        let u = Float(k) / Float(trailN)
        let c = Self.mix(SIMD3(0.55, 0.2, 0.08), Self.mix(gold, Self.white, rising ? 0.4 : 0), u)
        return CraftFinish(c, gloss: 0.2, glow: rising ? 0.35 + 0.65 * u : 0.15 + 0.45 * u)
      }
      if rising {
        let head = climb(headU)
        mesh.sphere(head, g * 0.05, rows: 4, sides: 6) { _ in CraftFinish(Self.mix(gold, Self.white, 0.6), glow: 1) }
        for k in 0 ..< 5 {
          let d = simd_normalize(Vec3(rs(i * 7 + k, 4), -0.8 - r(i * 7 + k, 5), rs(i * 7 + k, 6)))
          mesh.rod(head + d * (g * 0.06), head + d * (g * (0.14 + 0.1 * r(i * 7 + k, 7))), r0: g * 0.01, r1: g * 0.002,
                   sides: 3, caps: false, CraftFinish(gold, glow: 0.9))
        }
        continue
      }

      // The burst.
      let open = min(1, (age - 0.55) / 0.45).squareRoot()
      let C = climb(1)
      let R = g * (1.3 + 0.6 * r(i, 4)) * (0.35 + 0.65 * open)
      let base = inkIsNeutral ? palette[Int(r(i, 8) * Float(palette.count)) % palette.count]
        : Self.tone(ink, dh: [0, 0, 0.33, -0.33, 0.5, 0.15][Int(r(i, 8) * 6) % 6], s: 1.1, v: 1.15)
      let second = inkIsNeutral ? palette[Int(r(i, 9) * Float(palette.count)) % palette.count]
        : Self.tone(ink, dh: 0.5 + 0.2 * rs(i, 9), s: 1.1, v: 1.15)
      let hot = Self.mix(base, Self.white, 0.45)
      let axis = simd_normalize(Vec3(rs(i, 10), rs(i, 11), rs(i, 12)) + Vec3(0.01, 0.02, 0.03))
      let turn = r(i, 13) * .pi
      let style = r(i, 14)
      if style < 0.42 {
        // Peony: streaks of colour, each ending in a white-hot star, sagging a little under gravity.
        for (k, d0) in Self.toySphereDirections(40).enumerated() {
          let d = Self.rotate(d0, around: axis, by: turn)
          let a = C + d * (R * 0.28)
          let m = C + d * (R * 0.66) - up * (R * 0.035)
          let e = C + d * (R * (0.94 + 0.1 * r(i * 40 + k, 15))) - up * (R * 0.12)
          mesh.tube([a, m, e], radii: [g * 0.006, g * 0.017, g * 0.026], sides: 4, caps: false) { j, _ in
            CraftFinish(Self.mix(Self.tone(base, v: 0.7), base, Float(j) / 2), gloss: 0.2, glow: 0.55 + 0.45 * Float(j) / 2)
          }
          mesh.sphere(e, g * 0.05, rows: 3, sides: 5) { _ in CraftFinish(hot, glow: 1) }
        }
      } else if style < 0.72 {
        // Dahlia: a shell of bright stars with short tails and an inner pistil of a second colour.
        for (k, d0) in Self.toySphereDirections(44).enumerated() {
          let d = Self.rotate(d0, around: axis, by: turn)
          let e = C + d * R - up * (R * 0.06)
          mesh.rod(e - d * (R * 0.22), e, r0: g * 0.005, r1: g * 0.022, sides: 3, caps: false,
                   CraftFinish(base, glow: 0.7))
          mesh.sphere(e, g * (0.045 + 0.02 * r(i * 50 + k, 16)), rows: 3, sides: 5) { _ in
            CraftFinish(Self.mix(base, Self.white, 0.25), glow: 1)
          }
        }
        for d0 in Self.toySphereDirections(14) {
          let d = Self.rotate(d0, around: axis, by: -turn)
          mesh.sphere(C + d * (R * 0.38), g * 0.05, rows: 3, sides: 5) { _ in
            CraftFinish(Self.mix(second, Self.white, 0.3), glow: 1)
          }
        }
      } else {
        // Willow: long golden strands that droop and fade, a few still glittering at their ends.
        let willow = Self.mix(gold, base, 0.25)
        for (k, d0) in Self.toySphereDirections(26).enumerated() {
          var d = Self.rotate(d0, around: axis, by: turn)
          d.y = abs(d.y) * 0.8 + 0.1
          d = simd_normalize(d)
          let pts = (0 ... 6).map { j -> Vec3 in
            let t = Float(j) / 6
            return C + d * (R * 0.95 * t * (1 - 0.25 * t)) - up * (R * 1.25 * t * t)
          }
          mesh.tube(pts, radii: (0 ... 6).map { g * (0.024 - 0.003 * Float($0)) }, sides: 4, caps: false) { j, _ in
            CraftFinish(Self.mix(willow, Self.tone(willow, v: 0.55), Float(j) / 6), gloss: 0.2,
                        glow: 1 - 0.55 * Float(j) / 6)
          }
          if r(i * 30 + k, 17) > 0.55 {
            mesh.sphere(pts[6], g * 0.022, rows: 3, sides: 4) { _ in CraftFinish(Self.mix(willow, Self.white, 0.5), glow: 1) }
          }
        }
      }
      // The flash at the heart of the burst.
      mesh.sphere(C, g * 0.07 * open, rows: 4, sides: 6) { _ in CraftFinish(Self.mix(hot, Self.white, 0.5), glow: 1) }
    }
  }

  // MARK: Clockwork gears

  /// A spur gear on `c` turning about `axis`: `teeth` trapezoid teeth of module `m` (pitch radius m·teeth/2), the
  /// first tooth centred at angle `phase` from `e1`. Big gears are a rim on spokes, small ones a solid disc.
  private func toyGear(_ c: Vec3, axis: Vec3, e1: Vec3, teeth N: Int, module m: Float, phase: Float, thick: Float,
                       spokes: Int, color: SIMD3<Float>) {
    guard !mesh.isFull, N >= 4 else { return }
    let A = simd_normalize(axis)
    let e2 = simd_cross(A, e1)
    let Rp = m * Float(N) / 2, Ra = Rp + m, Rf = Rp - 1.25 * m
    let pa = 2 * Float.pi / Float(N)
    var outline: [(a: Float, r: Float)] = []
    for k in 0 ..< N {
      let a0 = phase + Float(k) * pa
      for (f, rr) in [(Float(-0.29), Rf), (-0.13, Ra), (0.13, Ra), (0.29, Rf)] { outline.append((a0 + f * pa, rr)) }
    }
    func dir(_ a: Float) -> Vec3 { e1 * cos(a) + e2 * sin(a) }
    let half = thick / 2
    let side = CraftFinish(Self.tone(color, v: 0.72), gloss: 0.95)
    // Turned rings on the faces.
    func face(_ rr: Float) -> CraftFinish { CraftFinish(Self.tone(color, v: 0.9 + 0.1 * cos(rr / m * 2.6)), gloss: 0.9) }
    let hollow = spokes > 0
    let Ri = Rf - 1.5 * m
    let Rh = max(m * 1.3, Rp * (spokes > 0 ? 0.22 : 0.16))
    let count = outline.count
    for sgn in [Float(1), -1] {
      let n = A * sgn, top = c + A * (half * sgn)
      if hollow {
        var outer: [Int32] = [], inner: [Int32] = []
        for o in outline {
          outer.append(mesh.vert(top + dir(o.a) * o.r, n, face(o.r)))
          inner.append(mesh.vert(top + dir(o.a) * Ri, n, face(Ri)))
        }
        for k in 0 ..< count { mesh.quad(outer[k], outer[(k + 1) % count], inner[(k + 1) % count], inner[k]) }
      } else {
        let centre = mesh.vert(top, n, face(0))
        let rim = outline.map { mesh.vert(top + dir($0.a) * $0.r, n, face($0.r)) }
        for k in 0 ..< count { mesh.tri(centre, rim[k], rim[(k + 1) % count]) }
      }
    }
    // The tooth flanks, flat.
    for k in 0 ..< count {
      let o0 = outline[k], o1 = outline[(k + 1) % count]
      let p0 = dir(o0.a) * o0.r, p1 = dir(o1.a) * o1.r
      var nOut = simd_cross(p1 - p0, A)
      if simd_dot(nOut, p0 + p1) < 0 { nOut = -nOut }
      let a = mesh.vert(c + p0 - A * half, nOut, side), b = mesh.vert(c + p1 - A * half, nOut, side)
      let d = mesh.vert(c + p1 + A * half, nOut, side), e = mesh.vert(c + p0 + A * half, nOut, side)
      mesh.quad(a, b, d, e)
    }
    if hollow {
      mesh.lathe(base: c - A * half, axis: A, profile: [(Ri, thick), (Ri, 0)], sides: 18, phase: phase) { _ in side }
      for k in 0 ..< spokes {
        let a = phase + pa * 0.5 + Float(k) / Float(spokes) * 2 * .pi
        let mid = c + dir(a) * ((Rh + Ri) * 0.5) - A * (half * 0.75)
        let w = m * (0.8 + 0.25 * Float(N) / 30)
        toyBlock(mid, x: dir(a), up: A, bottom: SIMD2((Ri - Rh) * 0.5 + m * 0.3, w), top: SIMD2((Ri - Rh) * 0.5 + m * 0.3, w * 0.8),
                 h: thick * 0.75, side, topF: face(Rp * 0.5))
      }
    }
    // Hub, axle and a domed cap.
    mesh.rod(c - A * (half * 1.5), c + A * (half * 1.5), r0: Rh, r1: Rh, sides: 12, caps: false, face(Rh))
    mesh.lathe(base: c + A * (half * 1.5), axis: A, profile: [(Rh, 0), (Rh * 0.55, 0), (Rh * 0.45, thick * 0.3),
                                                               (Rh * 0.3, thick * 0.55), (0, thick * 0.65)], sides: 12) { k in
      k < 2 ? face(Rh) : CraftFinish(SIMD3(0.78, 0.8, 0.84), gloss: 1)
    }
    mesh.lathe(base: c - A * (half * 1.5), axis: -A, profile: [(Rh, 0), (0, 0)], sides: 12) { _ in face(Rh) }
  }

  func clockwork() {
    let len = path.length
    let m = size * 0.07
    let thick = size * 0.15
    let choices = [9, 11, 13, 16, 20, 24, 30]
    let brass = SIMD3<Float>(0.86, 0.64, 0.3), copper = SIMD3<Float>(0.8, 0.45, 0.3), steel = SIMD3<Float>(0.7, 0.72, 0.76)
    struct Gear { var c: Vec3; var e1: Vec3; var e2: Vec3; var N: Int; var phase: Float; var z: Float; var s: Float }
    var prev: Gear?
    var i = 0
    // Gears are placed one after another so each meshes with the last: centres a pitch-radius sum apart, teeth
    // turned into the neighbour's gaps. Everything follows from the path, so the train is the same in every chunk.
    while i < 4096, !mesh.isFull {
      let guessS = (prev?.s ?? 0) + (prev.map { m * Float($0.N) * 0.5 } ?? 0) + size * 0.6
      let gf = girth(at: min(guessS, len)) / size
      let N = max(8, Int((Float(choices[Int(r(i, 1) * Float(choices.count)) % choices.count]) * gf).rounded()))
      let Rp = m * Float(N) / 2
      let z = (i % 2 == 0 ? 1 : -1) * Rp * (0.1 + 0.45 * r(i, 2))
      var s: Float
      if let p = prev {
        let D = Rp + m * Float(p.N) / 2 + m * 0.12
        let dz = z - p.z
        s = p.s + max(D * D - dz * dz, D * D * 0.09).squareRoot()
      } else {
        s = Rp * 0.9
      }
      guard s <= len else { break }
      let smp = path.at(s)
      let up = upish(smp)
      let e1 = smp.t, e2 = up
      let axis = simd_cross(e1, e2)
      let c = smp.p + up * z
      var phase = r(i, 3) * 2 * .pi
      if let p = prev {
        let d = c - p.c
        let pa = 2 * Float.pi / Float(p.N)
        let th = atan2(simd_dot(d, p.e2), simd_dot(d, p.e1))
        var delta = (th - p.phase).truncatingRemainder(dividingBy: pa)
        if delta < 0 { delta += pa }
        let thB = atan2(simd_dot(-d, e2), simd_dot(-d, e1))
        let pitchArc = Float.pi * m
        phase = thB + (delta * m * Float(p.N) / 2 - pitchArc / 2) / Rp
      }
      let gear = Gear(c: c, e1: e1, e2: e2, N: N, phase: phase, z: z, s: s)
      if inWindow(s) {
        let grow = growth(s, reach: size * 2, floor: 0.3)
        let pick = r(i, 4)
        let base = inkIsNeutral ? (pick < 0.55 ? brass : (pick < 0.8 ? copper : steel))
          : (pick < 0.8 ? vary(ink, i, hue: 0.02, sat: 0.1, val: 0.1) : steel)
        let spokes = N >= 18 ? 4 + Int(r(i, 5) * 3) : 0
        // Gears near the tip slide in along their axle as they grow.
        let at = c + axis * ((1 - grow) * thick * 4)
        toyGear(at, axis: axis, e1: e1, teeth: N, module: m * grow, phase: phase, thick: thick * grow, spokes: spokes,
                color: base)
        if N >= 20, r(i, 6) > 0.4 {
          // A pinion on the same arbor, in front.
          toyGear(at + axis * (thick * 1.3 * grow), axis: axis, e1: e1, teeth: 8 + Int(r(i, 7) * 3), module: m * grow,
                  phase: r(i, 8) * 6.28, thick: thick * 0.9 * grow, spokes: 0, color: Self.tone(base, v: 0.92))
        }
      }
      prev = gear
      i += 1
    }
  }

  // MARK: Circuit traces

  func circuitTraces() {
    let len = path.length
    let cell = size * 1.2
    let board = inkIsNeutral ? SIMD3<Float>(0.05, 0.24, 0.13) : Self.mix(SIMD3(0.04, 0.16, 0.1), tone(s: 0.7, v: 0.3), 0.35)
    let edge = SIMD3<Float>(0.62, 0.56, 0.36)
    let glowC = inkIsNeutral ? SIMD3<Float>(1, 0.76, 0.36) : Self.mix(ink, Self.white, 0.12)
    let silver = SIMD3<Float>(0.8, 0.82, 0.85), copper = SIMD3<Float>(0.9, 0.66, 0.36)
    let chipC = SIMD3<Float>(0.05, 0.05, 0.06)
    func W(_ s: Float) -> Float { girth(at: min(max(s, 0), len)) * 1.5 }
    let lift = size * 0.012
    let traceR = size * 0.015
    func point(_ s: Float, _ v: Float) -> Vec3 {
      let smp = path.at(s)
      let up = upish(smp)
      return smp.p + simd_cross(up, smp.t) * v + up * lift
    }
    /// A glowing trace through (s, v) board points, cut at the stroke's end, long runs subdivided to follow it.
    func trace(_ raw: [(Float, Float)]) {
      var pts: [(Float, Float)] = []
      for (k, a) in raw.enumerated() {
        if a.0 <= len { pts.append(a); continue }
        if k > 0, raw[k - 1].0 < len {
          let p = raw[k - 1]
          pts.append((len, p.1 + (a.1 - p.1) * (len - p.0) / (a.0 - p.0)))
        }
        break
      }
      guard pts.count >= 2 else { return }
      var out = [point(pts[0].0, pts[0].1)]
      for k in 1 ..< pts.count {
        let p = pts[k - 1], a = pts[k]
        let span = a.0 - p.0
        let n = max(1, Int((abs(span) / (size * 0.3)).rounded(.up)))
        for j in 1 ... n {
          let f = Float(j) / Float(n)
          let q = point(p.0 + span * f, p.1 + (a.1 - p.1) * f)
          if let l = out.last, simd_distance(l, q) < size * 1e-3 { continue }
          out.append(q)
        }
      }
      guard out.count >= 2 else { return }
      mesh.tube(out, radii: [traceR], sides: 4, caps: true) { _, _ in CraftFinish(glowC, gloss: 0.4, glow: 0.85) }
    }
    func via(_ s: Float, _ v: Float, big: Bool) {
      guard s <= len else { return }
      let smp = path.at(s)
      let up = upish(smp)
      let p = point(s, v) - up * (lift * 0.5)
      let r1 = size * (big ? 0.055 : 0.04), r0 = r1 * 0.45
      mesh.lathe(base: p, axis: up, profile: [(r1, 0), (r1, lift * 1.2), (r0, lift * 1.2), (r0, lift * 0.2)], sides: 10) { k in
        k >= 3 ? CraftFinish(SIMD3(0.03, 0.03, 0.03)) : CraftFinish(copper, gloss: 0.9, glow: big ? 0.6 : 0.3)
      }
    }
    // Buses jog between an inner and an outer lane at each cell boundary.
    func bus(_ j: Int, _ k: Int) -> Float { r(j, 20 + k) > 0.5 ? 0.38 : 0.24 }
    for (j, s) in stations(every: cell) {
      let s1 = s + cell
      let w0 = W(s), w1 = W(s1)
      // The board: dark solder mask on top, fibreglass on the edges.
      toySlab(s, min(s1, len), step: size * 0.3, x: { smp in
        let w = self.girth(smp) * 1.5 * 0.5
        return SIMD2(-w, w)
      }, z: { _ in SIMD2(-self.size * 0.07, 0) }) { _, face in
        face == 0 ? CraftFinish(board, gloss: 0.35) : CraftFinish(edge, gloss: 0.3)
      }
      // Left and right buses of parallel traces, routed at 45°.
      for (k, sgn, lanes) in [(0, Float(1), 4), (1, Float(-1), 3)] {
        let v0 = bus(j, k) * w0 * sgn, v1 = bus(j + 1, k) * w1 * sgn
        let jogAt = s + cell * (0.2 + 0.25 * r(j, 30 + k))
        let dv = abs(v1 - v0)
        for l in 0 ..< lanes {
          let o = (Float(l) - Float(lanes - 1) * 0.5) * size * 0.075
          trace([(s, v0 + o), (jogAt, v0 + o), (jogAt + dv, v1 + o), (s1, v1 + o)])
        }
      }
      let chip = j % 2 == 1 && r(j, 2) > 0.15
      if chip {
        // An IC: black body, gull-wing pins, a pin-1 dot and faint markings. Stubs run from its pins to vias.
        let cs = s + cell * 0.5
        guard cs <= len else { continue }
        let smp = path.at(cs)
        let up = upish(smp), side = simd_cross(up, smp.t)
        let grow = growth(cs, reach: size * 2, floor: 0)
        let hl = cell * 0.3, hw = w0 * 0.17, h = size * 0.09
        let pins = 3 + Int(r(j, 3) * 3)
        let base = smp.p + up * ((1 - grow) * size * 0.8)
        toyBlock(base + up * (h * 0.15), x: smp.t, up: up, bottom: SIMD2(hl, hw), top: SIMD2(hl * 0.97, hw * 0.94), h: h,
                 CraftFinish(chipC, gloss: 0.4), topF: CraftFinish(SIMD3(0.09, 0.09, 0.1), gloss: 0.3))
        mesh.sphere(base + up * (h * 1.15) + smp.t * (hl * 0.7) + side * (hw * 0.55), hw * 0.12, rows: 3, sides: 6) { _ in
          CraftFinish(SIMD3(0.18, 0.18, 0.19), gloss: 0.2)
        }
        for k in 0 ..< 2 {
          toyBox(base + up * (h * 1.15) + smp.t * (hl * (0.1 - 0.35 * Float(k))) - side * (hw * 0.1), x: smp.t, up: up,
                 half: Vec3(hl * (0.4 - 0.12 * Float(k)), hw * 0.05, size * 0.003), CraftFinish(SIMD3(0.45, 0.45, 0.47)))
        }
        for p in 0 ..< pins {
          let a = cs - hl * 0.8 + hl * 1.6 * (Float(p) + 0.5) / Float(pins)
          for sgn in [Float(1), -1] {
            let out = side * sgn
            let pinBase = base + smp.t * (a - cs)
            toyBox(pinBase + out * (hw + size * 0.03) + up * (h * 0.5), x: smp.t, up: up,
                   half: Vec3(size * 0.018, size * 0.035, size * 0.008), CraftFinish(silver, gloss: 1))
            toyBox(pinBase + out * (hw + size * 0.07) + up * (h * 0.25), x: smp.t, up: up,
                   half: Vec3(size * 0.018, size * 0.008, h * 0.27), CraftFinish(silver, gloss: 1))
            guard grow > 0.95, r(j * 16 + p * 2 + (sgn > 0 ? 1 : 0), 4) > 0.3 else { continue }
            // A stub: out from the pin, then 45° along the board, ending in a via.
            let v0 = sgn * (hw + size * 0.09), v1 = sgn * (hw + size * 0.09 + w0 * 0.05)
            let ahead: Float = p < pins / 2 ? -1 : 1
            let end = a + ahead * size * (0.1 + 0.12 * r(j * 16 + p, 5))
            trace([(a, v0), (a + ahead * (v1 - v0) * sgn, v1), (end, v1)])
            via(end, v1, big: false)
          }
        }
        // The centre trace runs into the chip's ends.
        trace([(s, 0), (cs - hl - size * 0.04, 0)])
        trace([(cs + hl + size * 0.04, 0), (s1, 0)])
      } else {
        // The centre trace jogs and carries a surface-mount part or two.
        let vc = (r(j, 6) > 0.5 ? 1 : -1) * w0 * 0.07
        let at = s + cell * (0.3 + 0.2 * r(j, 7))
        trace([(s, 0), (at, 0), (at + abs(vc), vc), (s1 - abs(vc) - cell * 0.1, vc), (s1 - cell * 0.1, 0), (s1, 0)])
        let ps = s + cell * 0.82
        if ps <= len, r(j, 8) > 0.3 {
          let smp = path.at(ps)
          let up = upish(smp), side = simd_cross(up, smp.t)
          let p = smp.p + up * lift + side * vc
          let resistor = r(j, 9) > 0.5
          let bodyC = resistor ? SIMD3<Float>(0.08, 0.08, 0.08) : SIMD3<Float>(0.72, 0.6, 0.42)
          toyBox(p + up * (size * 0.025), x: smp.t, up: up, half: Vec3(size * 0.045, size * 0.035, size * 0.025),
                 CraftFinish(bodyC, gloss: 0.4))
          for sgn in [Float(1), -1] {
            toyBox(p + up * (size * 0.026) + smp.t * (sgn * size * 0.06), x: smp.t, up: up,
                   half: Vec3(size * 0.016, size * 0.037, size * 0.027), CraftFinish(silver, gloss: 1))
          }
        }
        if r(j, 10) > 0.4 { via(s + cell * 0.12, -w0 * 0.12, big: true) }
      }
      // Vias where buses dive through the board.
      if r(j, 11) > 0.5 { via(s + cell * 0.95, bus(j + 1, 0) * w1 + size * 0.15, big: true) }
      if r(j, 12) > 0.6 { via(s + cell * 0.6, -(bus(j + 1, 1) * w1 + size * 0.12), big: true) }
    }
  }

  // MARK: Origami cranes

  /// A folded paper crane about `b`, `L` long: a faceted body, a slim neck and tail, a beak bent down, wings with a
  /// crease (`flap` raises their tips). Coloured paper outside, paler on the underside.
  private func toyCrane(_ b: ToyFrame, L: Float, flap: Float, paper: SIMD3<Float>) {
    func P(_ x: Float, _ y: Float, _ z: Float) -> Vec3 { b.at(x * L, y * L, z * L) }
    let front = CraftFinish(paper, gloss: 0.15, skin: .translucent, amount: 0.45)
    let shade = CraftFinish(Self.tone(paper, v: 0.86), gloss: 0.15, skin: .translucent, amount: 0.45)
    let under = CraftFinish(Self.mix(paper, Self.white, 0.55), gloss: 0.1, skin: .translucent, amount: 0.45)
    // Body: a folded diamond.
    let F = P(0.2, 0, -0.03), B = P(-0.2, 0, -0.03), T = P(0, 0, 0.07), D = P(0, 0, -0.17)
    let centre = P(0, 0, -0.04)
    for y in [Float(0.075), -0.075] {
      let Y = P(0, y, -0.05)
      for tri in [[F, T, Y], [F, Y, D], [B, T, Y], [B, Y, D]] {
        let c = (tri[0] + tri[1] + tri[2]) / 3
        mesh.facet(tri, outward: c - centre, tri.contains(D) ? shade : front)
      }
    }
    // Neck and tail: narrow folded spikes, the neck ending in a beak bent down.
    for (dx, tipZ) in [(Float(1), Float(0.33)), (-1, 0.3)] {
      let root = P(0.1 * dx, 0, -0.11), mid = P(0.2 * dx, 0, -0.01), tip = P(0.45 * dx, 0, tipZ)
      for y in [Float(0.022), -0.022] {
        let q = P(0.17 * dx, y * 1.6, -0.06)
        toyPaper([root, tip, q], toward: b.s * (y > 0 ? 1 : -1), front, shade)
        toyPaper([mid, tip, q], toward: b.s * (y > 0 ? 1 : -1), shade, front)
      }
      if dx > 0 {
        toyPaper([tip, P(0.42, 0, 0.29), P(0.54, 0, 0.255)], toward: b.s, front, front)
      }
    }
    // Wings: two creased panels each side.
    let A = P(0.15, 0, 0.05), Bk = P(-0.16, 0, 0.05)
    for y in [Float(1), -1] {
      let C = P(-0.01, y * 0.25, 0.08 + 0.12 * flap)
      let Wt = P(-0.1, y * 0.5, 0.04 + 0.42 * flap)
      toyPaper([A, C, Bk], toward: b.u, front, under)
      toyPaper([A, Wt, C], toward: b.u, front, under)
      toyPaper([Bk, C, Wt], toward: b.u, shade, under)
    }
  }

  func origamiCranes() {
    let threadC = SIMD3<Float>(0.92, 0.9, 0.86)
    spineTube(sides: 4, caps: false, radius: { _ in self.size * 0.012 }, finish: { _, _ in CraftFinish(threadC, gloss: 0.2) })
    let papers: [SIMD3<Float>] = [SIMD3(0.92, 0.25, 0.28), SIMD3(0.98, 0.72, 0.2), SIMD3(0.25, 0.55, 0.9),
                                  SIMD3(0.3, 0.72, 0.45), SIMD3(0.95, 0.55, 0.7), SIMD3(0.97, 0.95, 0.9),
                                  SIMD3(0.6, 0.4, 0.82)]
    let down = -Self.worldUp
    for (i, s) in stations(every: size * 0.95, offset: size * 0.45) {
      let smp = path.at(s)
      let g = girth(smp) * growth(s, reach: size * 1.6, floor: 0.3)
      let cranes = 1 + Int(r(i, 1) * 2.6)
      var y = g * (0.25 + 0.45 * r(i, 2))
      var bottom = smp.p
      for k in 0 ..< cranes {
        let key = i * 4 + k
        let L = g * (0.7 + 0.25 * r(key, 3))
        let yaw = r(key, 4) * 2 * .pi
        let heading = Vec3(cos(yaw), rs(key, 5) * 0.15, sin(yaw))
        let centre = smp.p + down * (y + L * 0.12)
        let up = simd_normalize(Self.worldUp + Vec3(rs(key, 6), 0, rs(key, 7)) * 0.12)
        let paper = inkIsNeutral ? papers[Int(r(key, 8) * Float(papers.count)) % papers.count]
          : vary(scheme(key, [0, 0.08, -0.08, 0.5, 0.17]), key, hue: 0.02, sat: 0.12, val: 0.1)
        toyCrane(ToyFrame(centre, forward: heading, up: up), L: L, flap: r(key, 9) * 1.3 - 0.3, paper: paper)
        bottom = centre + down * (L * 0.17)
        // A glass bead under each crane on the thread.
        let bead = bottom + down * (g * 0.05)
        mesh.sphere(bead, g * 0.035, rows: 4, sides: 6) { _ in
          CraftFinish(Self.mix(paper, Self.white, 0.3), gloss: 0.9)
        }
        bottom = bead + down * (g * 0.035)
        y += L * 0.3 + g * (0.25 + 0.2 * r(key, 10))
      }
      mesh.rod(smp.p, bottom, r0: size * 0.006, r1: size * 0.006, sides: 3, caps: false, CraftFinish(threadC, gloss: 0.2))
      // A little tassel at the end of the thread.
      mesh.rod(bottom, bottom + down * (g * 0.16), r0: g * 0.015, r1: g * 0.04, sides: 5,
               CraftFinish(inkIsNeutral ? SIMD3(0.85, 0.2, 0.25) : tone(v: 0.8), gloss: 0.2))
    }
  }

  // MARK: Disco balls

  func discoBalls() {
    let chrome = SIMD3<Float>(0.8, 0.82, 0.86)
    spineTube(sides: 6, radius: { _ in self.size * 0.035 }, finish: { _, _ in CraftFinish(chrome, gloss: 1) })
    let light = inkIsNeutral ? SIMD3<Float>(1, 0.86, 0.62) : Self.mix(ink, Self.white, 0.2)
    let mirror = inkIsNeutral ? SIMD3<Float>(0.82, 0.84, 0.88) : Self.mix(SIMD3(0.82, 0.84, 0.88), ink, 0.3)
    let down = -Self.worldUp
    let (h1, h2) = CraftMesh.basis(down)
    for (i, s) in stations(every: size * 1.5, offset: size * 0.6) {
      let smp = path.at(s)
      let g = girth(smp) * growth(s, reach: size * 2, floor: 0.3)
      let R = g * (0.38 + 0.26 * r(i, 1))
      let drop = g * (0.2 + 0.9 * r(i, 2))
      // The chain: small links, every other one turned a quarter.
      let lk = size * 0.11, wire = size * 0.013
      let links = max(1, Int((drop / (lk * 0.72)).rounded()))
      let step = drop / Float(links)
      for k in 0 ..< links {
        let c = smp.p + down * (step * (Float(k) + 0.5))
        let across = k % 2 == 0 ? h1 : h2
        let pts = (0 ..< 8).map { j -> Vec3 in
          let a = Float(j) / 8 * 2 * .pi
          return c + down * (cos(a) * lk * 0.5) + across * (sin(a) * lk * 0.27)
        }
        mesh.tube(pts, radii: [wire], sides: 4, closed: true, caps: false, up: simd_cross(down, across)) { _, _ in
          CraftFinish(chrome, gloss: 1)
        }
      }
      let top = smp.p + down * drop
      let C = top + down * R
      // The cap and its ring.
      mesh.lathe(base: top - down * (R * 0.05), axis: down, profile: [(0, 0), (R * 0.16, 0.0), (R * 0.2, R * 0.08),
                                                                     (R * 0.22, R * 0.14)], sides: 10) { _ in
        CraftFinish(chrome, gloss: 1)
      }
      // A dark core behind the tiles.
      mesh.sphere(C, R * 0.965, rows: 6, sides: 10) { _ in CraftFinish(SIMD3(0.08, 0.08, 0.09), gloss: 0.3) }
      // Mirror tiles, rows of near-square facets; a few catch a light.
      let rows = 13
      let spin = r(i, 3) * 6.28
      for j in 1 ..< rows {
        let p0 = Float(j) / Float(rows) * .pi, p1 = Float(j + 1) / Float(rows) * .pi
        let pm = (p0 + p1) * 0.5
        let cols = max(4, Int((Float(rows) * 2 * sin(pm)).rounded()))
        let gp = (p1 - p0) * 0.07
        for k in 0 ..< cols {
          let t0 = spin + Float(k) / Float(cols) * 2 * .pi + Float(j) * 0.3
          let t1 = t0 + 2 * .pi / Float(cols)
          let gt = (t1 - t0) * 0.07
          func at(_ ph: Float, _ th: Float) -> Vec3 {
            C + (-down * cos(ph) + (h1 * cos(th) + h2 * sin(th)) * sin(ph)) * R
          }
          let quad = [at(p0 + gp, t0 + gt), at(p0 + gp, t1 - gt), at(p1 - gp, t1 - gt), at(p1 - gp, t0 + gt)]
          let n = simd_normalize(at(pm, (t0 + t1) * 0.5) - C)
          let key = i * 1000 + j * 61 + k
          let lit = r(key, 4) > 0.92
          let b = 0.75 + 0.6 * r(key, 5) + 0.3 * simd_dot(n, -down)
          let f = lit ? CraftFinish(light, gloss: 1, glow: 0.85) : CraftFinish(simd_min(mirror * b, SIMD3(repeating: 1)), gloss: 0.85)
          mesh.facet(quad, outward: n, f)
        }
      }
      // Light spots glinting round the ball.
      for k in 0 ..< 3 {
        let key = i * 5 + k
        let d = simd_normalize(Vec3(rs(key, 6), rs(key, 7) * 0.6, rs(key, 8)) + Vec3(0.01, 0, 0))
        let p = C + d * (R * (1.25 + 0.5 * r(key, 9)))
        let L = R * (0.22 + 0.15 * r(key, 10))
        let (a1, a2) = CraftMesh.basis(d)
        for (ax, l) in [(a1, L), (a2, L), (d, L * 0.5)] {
          for sgn in [Float(1), -1] {
            mesh.rod(p, p + ax * (l * sgn), r0: size * 0.022, r1: size * 0.001, sides: 3, caps: false,
                     CraftFinish(light, glow: 1))
          }
        }
      }
    }
  }

  // MARK: Pinwheels

  func pinwheels() {
    let wood = SIMD3<Float>(0.8, 0.64, 0.44)
    let rainbow: [SIMD3<Float>] = [SIMD3(0.95, 0.25, 0.3), SIMD3(1, 0.78, 0.2), SIMD3(0.25, 0.7, 0.4),
                                   SIMD3(0.25, 0.5, 0.95), SIMD3(0.95, 0.5, 0.75), SIMD3(0.55, 0.35, 0.85)]
    let up = Self.worldUp
    for (i, s) in stations(every: size * 1.15, offset: size * 0.45) {
      let smp = path.at(s)
      let g = girth(smp) * growth(s, reach: size * 1.8, floor: 0.3)
      let fwd = CraftMesh.horizontal(smp.t, fallback: smp.b)
      let side = simd_cross(up, fwd)
      let H = g * (1.4 + 0.9 * r(i, 1))
      let stickUp = simd_normalize(up + (fwd * rs(i, 2) + side * rs(i, 3)) * 0.12)
      let top = smp.p + stickUp * H
      let yaw = rs(i, 4) * 0.55 + (r(i, 5) < 0.3 ? .pi : 0)
      let facing = simd_normalize(Self.rotate(side, around: up, by: yaw) + up * (rs(i, 6) * 0.2))
      let e1 = CraftPath.perpendicular(up, to: facing) ?? CraftMesh.basis(facing).0
      let e2 = simd_cross(facing, e1)
      let Rw = g * (0.5 + 0.2 * r(i, 7))
      let hub = top + facing * (size * 0.05)
      // The stick, with a candy stripe on some.
      let striped = r(i, 9) > 0.5
      let stickC = striped ? SIMD3<Float>(0.97, 0.95, 0.92) : wood
      mesh.tube([smp.p, smp.p + stickUp * (H * 0.5), top + stickUp * (Rw * 0.08)], radii: [g * 0.035], sides: 6) { _, _ in
        CraftFinish(stickC, gloss: 0.3)
      }
      if striped {
        for k in 0 ..< 6 {
          let p0 = smp.p + stickUp * (H * (0.1 + 0.15 * Float(k)))
          mesh.rod(p0, p0 + stickUp * (H * 0.06), r0: g * 0.037, r1: g * 0.037, sides: 6, caps: false,
                   CraftFinish(Self.tone(vary(ink, i), v: 0.9), gloss: 0.3))
        }
      }
      // The pin and its bead.
      let pinEnd = hub + facing * (Rw * 0.12)
      mesh.rod(top - facing * (g * 0.04), pinEnd, r0: g * 0.012, r1: g * 0.012, sides: 4, CraftFinish(SIMD3(0.8, 0.8, 0.82), gloss: 1))
      // Colours: the ink and its neighbours (or a rainbow for grey ink), each vane its own, in a pattern.
      let pattern = Int(r(i, 10) * 3) % 3
      func vaneColor(_ k: Int) -> SIMD3<Float> {
        if inkIsNeutral { return rainbow[(Int(r(i, 11) * 6) + k * (pattern == 0 ? 1 : 2)) % rainbow.count] }
        let hues: [Float] = [0, 0.12, 0.5, -0.12]
        return Self.tone(ink, dh: hues[(k + i) % 4], s: 1.05, v: 1.05)
      }
      mesh.sphere(pinEnd, Rw * 0.08, rows: 4, sides: 8) { _ in CraftFinish(vaneColor(1), gloss: 0.8) }
      let spin = r(i, 8) * 2 * .pi
      for k in 0 ..< 4 {
        let a0 = spin + Float(k) * .pi / 2, a1 = a0 + .pi / 2
        let c0 = e1 * cos(a0) + e2 * sin(a0), c1 = e1 * cos(a1) + e2 * sin(a1)
        let col = vaneColor(k)
        let backC = pattern == 0 ? Self.mix(col, Self.white, 0.65) : vaneColor(k + 1)
        mesh.sheet(rows: 7, cols: 5, { u, w in
          // Flat by the first corner; the second corner curls over to the pin.
          let flat = (c0 * (1 - w) + c1 * w) * (u * Rw)
          let f = Self.smooth(0.15, 1, w) * pow(u, 1.15)
          let lift = facing * (Rw * (0.34 * sin(.pi * f) + 0.1 * f))
          return hub + flat * (1 - 0.9 * f) + lift
        }, finish: { u, w in
          var c = col
          switch pattern {
          case 1:
            // Polka dots.
            let d = sin(u * 13 + w * 2) * sin(w * 11)
            if d > 0.55 { c = Self.mix(col, Self.white, 0.85) }
          case 2:
            // Stripes across the vane.
            if sin(u * 22) > 0.3 { c = Self.mix(col, Self.white, 0.75) }
          default: break
          }
          return CraftFinish(c, gloss: 0.35, skin: .translucent, amount: 0.3)
        }, back: { _, _ in CraftFinish(backC, gloss: 0.3, skin: .translucent, amount: 0.3) })
      }
    }
  }

  // MARK: Paper planes

  func paperPlanes() {
    let papers: [SIMD3<Float>] = [SIMD3(0.97, 0.96, 0.93), SIMD3(0.98, 0.94, 0.82), SIMD3(0.75, 0.85, 0.98),
                                  SIMD3(0.98, 0.8, 0.84), SIMD3(0.85, 0.95, 0.8)]
    let streakC = inkIsNeutral ? SIMD3<Float>(0.9, 0.93, 1) : Self.mix(ink, Self.white, 0.6)
    for (i, s) in stations(every: size * 1.9, offset: size * 1.2) {
      let smp = path.at(s)
      let g = girth(smp) * growth(s, reach: size * 1.5, floor: 0.4)
      let L = g * (1.05 + 0.3 * r(i, 1))
      let centre = smp.p + (smp.n * rs(i, 2) + smp.b * rs(i, 3)) * (g * 0.3)
      let up0 = upish(smp)
      let side0 = simd_cross(up0, smp.t)
      let fwd = simd_normalize(smp.t + up0 * (rs(i, 4) * 0.12) + side0 * (rs(i, 5) * 0.1))
      let upB = Self.rotate(CraftPath.perpendicular(up0, to: fwd) ?? up0, around: fwd, by: rs(i, 6) * 0.5)
      let b = ToyFrame(centre, forward: fwd, up: upB)
      let base = inkIsNeutral ? papers[Int(r(i, 7) * Float(papers.count)) % papers.count]
        : (r(i, 7) < 0.4 ? papers[0] : Self.mix(vary(ink, i), Self.white, 0.35))
      let topF = CraftFinish(base, gloss: 0.15, skin: .translucent, amount: 0.35)
      let fold = CraftFinish(Self.tone(base, v: 0.88), gloss: 0.15, skin: .translucent, amount: 0.35)
      let under = CraftFinish(Self.tone(base, v: 0.78), gloss: 0.1, skin: .translucent, amount: 0.35)
      func P(_ x: Float, _ y: Float, _ z: Float) -> Vec3 { b.at(x * L, y * L, z * L) }
      let glider = r(i, 8) > 0.6
      let nose = P(glider ? 0.42 : 0.5, 0, 0)
      let tail = P(-0.5, 0, 0)
      var tips: [Vec3] = []
      for y in [Float(1), -1] {
        // Each wing: an inner fold beside the keel and the wing proper, with a dihedral; darts fold up winglets.
        let crease = P(-0.5, y * 0.12, 0.012)
        let tip = glider ? P(-0.44, y * 0.56, 0.07) : P(-0.5, y * 0.4, 0.06)
        toyPaper([nose, tail, crease], toward: b.u, fold, under)
        toyPaper([nose, crease, tip], toward: b.u, topF, under)
        if !glider {
          let wl = P(-0.5, y * 0.43, 0.15), wf = P(-0.22, y * 0.29, 0.04)
          toyPaper([tip, wl, wf], toward: b.s * y, fold, under)
          tips.append(wl)
        } else {
          tips.append(tip)
        }
        // The keel, folded down on each side.
        toyPaper([nose, tail, P(-0.5, y * 0.012, -0.14)], toward: b.s * y, fold, under)
      }
      // Faint motion streaks from the wingtips, following the path back.
      let reach = size * (1.1 + 0.6 * r(i, 9)) * growth(s, reach: size * 1.5, floor: 0.3)
      for tip in tips {
        let off = tip - smp.p
        let a0 = simd_dot(off, smp.t), a1 = simd_dot(off, smp.n), a2 = simd_dot(off, smp.b)
        let n = 7
        var pts: [Vec3] = [], radii: [Float] = []
        for j in 0 ... n {
          let s1 = s + a0 - reach * Float(j) / Float(n)
          guard s1 >= 0 else { break }
          let q = path.at(s1)
          pts.append(q.p + q.n * a1 + q.b * a2)
          radii.append(size * 0.011 * (1 - Float(j) / Float(n)) + size * 0.001)
        }
        guard pts.count >= 2 else { continue }
        mesh.tube(pts, radii: radii, sides: 3, caps: false) { j, _ in
          CraftFinish(streakC, gloss: 0.1, glow: 0.4 * (1 - Float(j) / Float(n)))
        }
      }
    }
  }

  // MARK: Sushi conveyor

  /// A nigiri on `p` (plate top), long along `x`: a hand-pressed rice bed under a slice of fish, egg or prawn.
  private func toyNigiri(_ i: Int, _ p: Vec3, x: Vec3, up: Vec3, R: Float) {
    let y = simd_cross(up, x)
    let rice = SIMD3<Float>(0.97, 0.96, 0.92)
    toyEllipsoid(p + up * (R * 0.1), ex: x, ey: y, ez: up, rx: R * 0.36, ry: R * 0.18, rz: R * 0.13, rows: 5, sides: 8,
                 bump: { d in 1 + 0.05 * sin(d.x * 23 + d.y * 7) * sin(d.y * 19 + d.z * 5) }) { _ in
      CraftFinish(rice, gloss: 0.25)
    }
    let kind = Int(r(i, 40) * 4) % 4
    let topC: SIMD3<Float>
    switch kind {
    case 0: topC = SIMD3(1, 0.5, 0.3)  // salmon
    case 1: topC = SIMD3(0.72, 0.1, 0.16)  // tuna
    case 2: topC = SIMD3(1, 0.84, 0.32)  // tamago
    default: topC = SIMD3(1, 0.62, 0.5)  // prawn
    }
    let thick: Float = kind == 2 ? 0.1 : 0.06
    let centre = p + up * (R * (0.2 + thick * 0.5))
    toyEllipsoid(centre, ex: x, ey: y, ez: up, rx: R * 0.42, ry: R * 0.21, rz: R * thick, rows: 4, sides: 10,
                 bump: { d in 1 - 0.25 * d.x * d.x * max(0, -d.z) }) { d in
      var c = topC
      if kind == 0 || kind == 3 {
        // Pale fat lines (salmon) or bands (prawn) across the slice.
        let k = sin((d.x * 4.5 + d.y * 1.5) * .pi)
        if k > 0.55 { c = Self.mix(topC, Self.white, kind == 0 ? 0.55 : 0.75) }
      }
      return CraftFinish(c, gloss: kind == 2 ? 0.3 : 0.7, skin: .wet, amount: kind == 2 ? 0.1 : 0.5)
    }
    if kind == 2 {
      // A nori belt round the egg.
      toyBox(p + up * (R * 0.17), x: x, up: up, half: Vec3(R * 0.06, R * 0.215, R * 0.17), CraftFinish(SIMD3(0.05, 0.09, 0.06), gloss: 0.3))
    }
  }

  func sushiConveyor() {
    let len = path.length
    let W = size, hT = size * 0.34
    let steel = SIMD3<Float>(0.76, 0.78, 0.81)
    let body = inkIsNeutral ? SIMD3<Float>(0.55, 0.36, 0.22) : ink
    let seg = size * 1.0
    // The cabinet, its top lip a band of the body colour each side of the belt.
    for (_, s) in stations(every: seg) {
      toySlab(s, min(s + seg, len), step: size * 0.25, x: { _ in SIMD2(-W * 0.64, W * 0.64) },
              z: { _ in SIMD2(0, hT - self.size * 0.05) }) { _, face in
        CraftFinish(face == 0 ? Self.tone(body, v: 0.85) : body, gloss: 0.6)
      }
    }
    // Guard rails along both edges.
    for sgn in [Float(1), -1] {
      offsetTube(from: 0, to: len, step: size * 0.25, sides: 6, offset: { smp in
        let up = self.upish(smp)
        return simd_cross(up, smp.t) * (sgn * W * 0.57) + up * (hT + self.size * 0.035)
      }, radius: { _ in self.size * 0.032 }, finish: { _, _ in CraftFinish(steel, gloss: 1) })
    }
    // The belt: steel slats.
    let slat = size * 0.2
    for (i, s) in stations(every: slat, offset: slat * 0.5, endMargin: slat * 0.45) {
      let smp = path.at(s)
      let up = upish(smp)
      toyBox(smp.p + up * (hT - size * 0.03), x: smp.t, up: up, half: Vec3(slat * 0.46, W * 0.5, size * 0.025),
             CraftFinish(Self.tone(steel, v: i % 2 == 0 ? 1 : 0.94), gloss: 0.9))
    }
    // Plates.
    let plates: [SIMD3<Float>] = [SIMD3(0.85, 0.2, 0.22), SIMD3(0.25, 0.45, 0.85), SIMD3(0.95, 0.75, 0.25),
                                  SIMD3(0.3, 0.65, 0.4), SIMD3(0.96, 0.95, 0.92)]
    let nori = SIMD3<Float>(0.05, 0.09, 0.06)
    for (i, s) in stations(every: size * 1.1, offset: size * 0.6, endMargin: size * 0.35) {
      let smp = path.at(s)
      let up = upish(smp), side = simd_cross(up, smp.t)
      let grow = growth(s, reach: size * 1.5, floor: 0)
      let R = size * 0.36
      let C = smp.p + up * (hT + (1 - grow) * size * 0.9) + side * (rs(i, 1) * W * 0.06)
      let plateC = inkIsNeutral ? plates[Int(r(i, 2) * 5) % 5] : scheme(i, [0, 0.5, 0.15, -0.15], fallback: plates)
      let band = Self.tone(plateC, v: 0.7)
      mesh.lathe(base: C, axis: up, profile: [(0, 0), (R * 0.5, 0), (R * 0.56, R * 0.05), (R * 0.97, R * 0.17),
                                              (R, R * 0.2), (R * 0.94, R * 0.21), (R * 0.6, R * 0.1), (0, R * 0.09)],
                 sides: 16) { k in
        CraftFinish(k == 4 || k == 5 ? band : plateC, gloss: 0.75)
      }
      let top = C + up * (R * 0.09)
      let yaw = rs(i, 3) * 0.5
      let x = Self.rotate(smp.t, around: up, by: yaw)
      let y = simd_cross(up, x)
      let dish = r(i, 4)
      if dish < 0.5 {
        // Two nigiri side by side.
        for k in 0 ..< 2 {
          toyNigiri(i * 2 + k, top + x * ((Float(k) - 0.5) * R * 0.48), x: y, up: up, R: R)
        }
      } else if dish < 0.8 {
        // Three maki: nori round rice round a filling.
        let fills: [SIMD3<Float>] = [SIMD3(0.75, 0.12, 0.18), SIMD3(0.35, 0.7, 0.3), SIMD3(1, 0.55, 0.3), SIMD3(1, 0.85, 0.3)]
        let fill = fills[Int(r(i, 5) * 4) % 4]
        let mr = R * 0.2, mh = R * 0.3
        for k in 0 ..< 3 {
          let a = Float(k) / 3 * 2 * .pi + yaw
          let at = top + (x * cos(a) + y * sin(a)) * (R * 0.33)
          mesh.lathe(base: at, axis: up, profile: [(mr, 0), (mr, mh), (mr * 0.86, mh * 1.04), (mr * 0.42, mh * 1.06),
                                                   (mr * 0.36, mh * 1.07), (0, mh * 1.08)], sides: 12) { j in
            j < 2 ? CraftFinish(nori, gloss: 0.35) : (j < 4 ? CraftFinish(SIMD3(0.97, 0.96, 0.92), gloss: 0.25)
              : CraftFinish(fill, gloss: 0.6, skin: .wet, amount: 0.4))
          }
        }
      } else {
        // Two gunkan: a nori wall filled with glossy roe.
        let roe = SIMD3<Float>(1, 0.42, 0.12)
        let gr = R * 0.24, gh = R * 0.28
        for k in 0 ..< 2 {
          let at = top + x * ((Float(k) - 0.5) * R * 0.52)
          mesh.lathe(base: at, axis: up, profile: [(gr, 0), (gr, gh), (gr * 0.9, gh), (gr * 0.9, gh * 0.4)], sides: 12) { _ in
            CraftFinish(nori, gloss: 0.35)
          }
          for b in 0 ..< 7 {
            let a = Float(b) / 6 * 2 * .pi
            let rr: Float = b == 6 ? 0 : gr * 0.5
            let q = at + (x * cos(a) + y * sin(a)) * rr + up * (gh * (b == 6 ? 1.05 : 0.92))
            mesh.sphere(q, gr * 0.32, rows: 3, sides: 6) { _ in CraftFinish(roe, gloss: 0.9, skin: .wet, amount: 0.7) }
          }
        }
      }
    }
  }

  // MARK: Chocolate drip

  func chocolateDrip() {
    let v = Self.hsv(ink).z
    let choc = inkIsNeutral ? (v > 0.85 ? SIMD3<Float>(0.95, 0.88, 0.74) : SIMD3<Float>(0.36, 0.2, 0.11)) : ink
    let sprinkles: [SIMD3<Float>] = [SIMD3(1, 0.35, 0.5), SIMD3(0.35, 0.75, 1), SIMD3(1, 0.85, 0.3), SIMD3(0.5, 0.9, 0.45),
                                     SIMD3(0.98, 0.97, 0.95), SIMD3(0.75, 0.5, 1)]
    let down = -Self.worldUp
    func R(_ smp: CraftPath.Sample) -> Float {
      let wobble = 1 + 0.07 * sin(smp.s / size * 5.3) + 0.04 * sin(smp.s / size * 11.7 + 1)
      return girth(smp) * 0.3 * wobble * taper(smp.s, start: size * 0.4, end: size * 0.4, floor: 0.45)
    }
    func finish(_ shade: Float) -> CraftFinish { CraftFinish(Self.tone(choc, v: shade), gloss: 0.85, skin: .wet, amount: 0.45) }
    spineTube(sides: 12, radius: R, finish: { smp, a in
      let ripple = 0.95 + 0.05 * sin(a * 2 * .pi * 3 + smp.s / self.size * 4)
      return finish(ripple)
    })
    // Drips hang from the underside, longer further from the tip (they keep running as you draw).
    for (i, s) in stations(every: size * 0.5, offset: size * 0.3, endMargin: size * 0.15) where r(i, 1) > 0.22 {
      let smp = path.at(s)
      let rr = R(smp)
      let hang = CraftPath.perpendicular(down, to: smp.t) ?? -smp.n
      let L = rr * (0.4 + 3.6 * r(i, 2) * r(i, 2)) * growth(s, reach: size * 2.5, floor: 0.15)
      let w = rr * (0.42 + 0.2 * r(i, 3))
      let base = smp.p + hang * (rr * 0.45) + smp.t * (rs(i, 4) * rr * 0.3)
      mesh.lathe(base: base, axis: down, profile: [(w * 1.5, 0), (w * 1.1, rr * 0.45), (w * 0.72, rr * 0.55 + L * 0.35),
                                                   (w * 0.62, rr * 0.55 + L * 0.75), (w * 0.82, rr * 0.55 + L),
                                                   (w * 0.72, rr * 0.55 + L + w * 0.55), (w * 0.4, rr * 0.55 + L + w * 0.95),
                                                   (0, rr * 0.55 + L + w * 1.08)], sides: 9) { k in
        finish(0.92 + 0.02 * Float(k))
      }
      if L > rr * 2.2, r(i, 5) > 0.5 {
        // A falling drop below.
        let drop = base + down * (rr * 0.55 + L + w * 1.08 + rr * 0.6)
        mesh.sphere(drop, w * 0.55, axis: down, stretch: 1.35, rows: 5, sides: 8) { _ in finish(1) }
      }
    }
    // A few sprinkles over the top.
    for (i, s) in stations(every: size * 0.22, offset: size * 0.1) where r(i, 6) > 0.62 {
      let smp = path.at(s)
      let rr = R(smp)
      let topDir = upish(smp)
      let side = simd_cross(topDir, smp.t)
      let a = rs(i, 7) * 1.1
      let d = topDir * cos(a) + side * sin(a)
      let along = Self.rotate(smp.t, around: d, by: r(i, 8) * .pi)
      let p = smp.p + d * (rr * 0.98)
      let l = size * 0.06
      mesh.rod(p - along * l, p + along * l, r0: size * 0.022, r1: size * 0.022, sides: 5,
               CraftFinish(sprinkles[Int(r(i, 9) * 6) % 6], gloss: 0.5))
    }
  }

  // MARK: Cable knit

  /// A tube offset from the spine like `offsetTube`, with ribs: knitted stitch columns.
  private func toyRibbedStrand(step: Float, sides: Int, ribs: Int, ribDepth: Float, offset: (CraftPath.Sample) -> Vec3,
                               radius: (CraftPath.Sample) -> Float, finish: (CraftPath.Sample, Float) -> CraftFinish) {
    let len = path.length
    guard len > 0 else { return }
    var arcs = Array(stride(from: Float(0), to: len, by: max(step, 1e-5)))
    if let l = arcs.last, len - l < step * 0.25, arcs.count > 1 { arcs[arcs.count - 1] = len } else { arcs.append(len) }
    let n = arcs.count - 1
    guard let range = windowIndices(arcs) else { return }
    let lo = max(range.lowerBound - 2, 0), hi = min(range.upperBound + 2, n)
    var samples: [Int: CraftPath.Sample] = [:]
    var points: [Int: Vec3] = [:]
    var outs: [Int: Vec3] = [:]
    for i in lo ... hi {
      let smp = path.at(arcs[i])
      let o = offset(smp)
      samples[i] = smp
      points[i] = smp.p + o
      outs[i] = simd_length(o) > 1e-7 ? o : smp.n
    }
    func ring(_ i: Int) -> CraftRing {
      let a = points[max(i - 1, 0)] ?? points[i]!, b = points[min(i + 1, n)] ?? points[i]!
      let d = b - a
      let t = simd_length(d) > 1e-9 ? simd_normalize(d) : Vec3(0, 0, 1)
      let u = CraftPath.perpendicular(outs[i]!, to: t) ?? CraftMesh.basis(t).0
      return CraftRing(center: points[i]!, u: u, v: simd_cross(t, u), radius: radius(samples[i]!), ribs: ribs,
                       ribDepth: ribDepth)
    }
    let rings = range.map(ring)
    let lead = range.lowerBound > 0 ? ring(range.lowerBound - 1) : nil
    let trail = range.upperBound < n ? ring(range.upperBound + 1) : nil
    mesh.tube(rings, sides: sides, caps: true, capStart: range.lowerBound == 0, capEnd: range.upperBound == n,
              lead: lead, trail: trail) { k, a in finish(samples[range.lowerBound + k]!, a) }
  }

  func cableKnit() {
    let yarn = inkIsNeutral ? Self.mix(SIMD3(0.93, 0.89, 0.8), ink, 0.25) : ink
    let pitch = size * 3.4
    let stitch = size * 0.16
    let columns = 4
    for k in 0 ..< 2 {
      let phase = Float(k) * .pi
      let c = Self.tone(yarn, v: k == 0 ? 1 : 0.93)
      toyRibbedStrand(step: stitch / 4, sides: columns * 4, ribs: columns, ribDepth: 0.32, offset: { smp in
        self.around(smp, phase + smp.s / pitch * 2 * .pi) * (self.girth(smp) * 0.21)
      }, radius: { smp in
        // Each row of stitches a little plump, pinched between rows.
        let row = 0.5 + 0.5 * cos(smp.s / stitch * 2 * .pi)
        return self.girth(smp) * 0.27 * (0.93 + 0.07 * row)
      }, finish: { smp, a in
        // V-shaped stitches: chevrons in each column, darker in the gaps between rows.
        let x = (a * Float(columns)).truncatingRemainder(dividingBy: 1) - 0.5
        var v = (smp.s / stitch + abs(x) * 0.9).truncatingRemainder(dividingBy: 1)
        if v < 0 { v += 1 }
        let shade = 0.68 + 0.32 * pow(sin(.pi * v), 0.6)
        return CraftFinish(c * shade, gloss: 0.06, skin: .velvet, amount: 0.75)
      })
    }
    // A slim purl core between the two cables, seen where they part.
    spineTube(sides: 8, caps: true, radius: { self.girth($0) * 0.16 }, finish: { smp, a in
      let bump = 0.8 + 0.2 * sin(smp.s / stitch * 2 * .pi) * sin(a * 2 * .pi * 6)
      return CraftFinish(Self.tone(yarn, v: 0.72) * bump, gloss: 0.05, skin: .velvet, amount: 0.6)
    })
  }

  // MARK: Piano keys

  func pianoKeys() {
    let len = path.length
    let wK = size * 0.26
    let depth = size * 1.55
    let hW = size * 0.12
    let lacquer = inkIsNeutral ? (Self.hsv(ink).z > 0.8 ? ink : SIMD3<Float>(0.05, 0.045, 0.045)) : ink
    let ebony = SIMD3<Float>(0.04, 0.04, 0.045)
    let felt = SIMD3<Float>(0.55, 0.06, 0.1)
    // Key bed under the keys, the cheek rail behind them with a strip of red felt.
    let seg = size * 1.2
    for (_, s) in stations(every: seg) {
      let s1 = min(s + seg, len)
      toySlab(s, s1, step: size * 0.25, x: { _ in SIMD2(-depth * 0.5, depth * 0.5) },
              z: { _ in SIMD2(-self.size * 0.07, 0) }) { _, _ in CraftFinish(SIMD3(0.12, 0.09, 0.07), gloss: 0.3) }
      toySlab(s, s1, step: size * 0.25, x: { _ in SIMD2(depth * 0.5 + self.size * 0.03, depth * 0.5 + self.size * 0.3) },
              z: { _ in SIMD2(-self.size * 0.07, hW + self.size * 0.24) }) { _, _ in CraftFinish(lacquer, gloss: 0.9) }
      toySlab(s, s1, step: size * 0.25, x: { _ in SIMD2(depth * 0.5, depth * 0.5 + self.size * 0.03) },
              z: { _ in SIMD2(0, hW + self.size * 0.04) }) { _, _ in
        CraftFinish(felt, gloss: 0.05, skin: .velvet, amount: 0.8)
      }
    }
    // White keys every key width, some pressed down as if being played; black keys raised at the back in twos and
    // threes. Keys near the tip drop into place.
    let blackAfter: Set<Int> = [0, 1, 3, 4, 5]
    for (i, s) in stations(every: wK, offset: wK * 0.5, endMargin: wK * 0.5) {
      let smp = path.at(s)
      let up = upish(smp)
      let fall = (1 - growth(s, reach: size * 1.5, floor: 0)) * size * 0.8
      let pressed = r(i, 1) > 0.88
      let tilt: Float = pressed ? 0.05 : 0
      let kUp = Self.rotate(up, around: smp.t, by: tilt)
      let ivory = Self.mix(SIMD3(0.97, 0.96, 0.92), SIMD3(0.95, 0.91, 0.8), r(i, 2) * 0.5)
      let lower: Float = pressed ? size * 0.025 : 0
      toyBox(smp.p + up * (hW * 0.5 + fall - lower), x: smp.t, up: kUp, half: Vec3(wK * 0.47, depth * 0.5, hW * 0.5),
             CraftFinish(Self.tone(ivory, v: 0.9), gloss: 0.5), topF: CraftFinish(ivory, gloss: 0.7))
      guard blackAfter.contains(i % 7), s + wK * 0.5 + wK * 0.5 <= len else { continue }
      let bs = s + wK * 0.5
      let b = path.at(bs)
      let bUp = upish(b), bSide = simd_cross(bUp, b.t)
      let bFall = (1 - growth(bs, reach: size * 1.5, floor: 0)) * size * 0.8
      let bl = depth * 0.62
      let foot = b.p + bSide * (depth * 0.5 - bl * 0.5) + bUp * (hW + bFall)
      toyBlock(foot, x: b.t, up: bUp, bottom: SIMD2(wK * 0.3, bl * 0.5), top: SIMD2(wK * 0.24, bl * 0.47), h: size * 0.1,
               CraftFinish(ebony, gloss: 0.85), topF: CraftFinish(SIMD3(0.07, 0.07, 0.075), gloss: 0.95))
    }
  }
}
