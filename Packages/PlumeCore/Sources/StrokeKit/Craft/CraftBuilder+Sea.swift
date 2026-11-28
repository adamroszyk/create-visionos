// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// The Sea page (and river pebbles on Earth & Sky): seashells, anemones, jellyfish, starfish, pebbles. Each mixes
// materials (CraftSkin): nacre inside a shell, light through an anemone's tentacles or a jellyfish's bell, wet
// stones. Same rules as the others (elements anchored at arc lengths and emitted in their chunk); ground-laid kinds sit
// on the stroke, jellyfish drift along it.

import simd
import PlumeMath

extension CraftBuilder {
  /// Natural colours for grey ink: sand, shell, coral pink, driftwood.
  private static let shellColors: [SIMD3<Float>] = [
    SIMD3(0.95, 0.88, 0.76), SIMD3(0.93, 0.7, 0.58), SIMD3(0.82, 0.62, 0.44), SIMD3(0.96, 0.8, 0.78),
    SIMD3(0.7, 0.52, 0.4), SIMD3(0.98, 0.94, 0.88),
  ]
  /// River stones: greys, sand, slate, rust, charcoal, cream, a green cast.
  private static let stoneColors: [SIMD3<Float>] = [
    SIMD3(0.55, 0.54, 0.52), SIMD3(0.62, 0.56, 0.48), SIMD3(0.76, 0.68, 0.55), SIMD3(0.42, 0.46, 0.5),
    SIMD3(0.56, 0.4, 0.31), SIMD3(0.27, 0.27, 0.28), SIMD3(0.85, 0.82, 0.76), SIMD3(0.48, 0.5, 0.41),
  ]

  /// Ground frame at a sample: up, forward along the stroke (flattened), sideways.
  private func ground(_ smp: CraftPath.Sample) -> (up: Vec3, fwd: Vec3, side: Vec3) {
    let fwd = CraftMesh.horizontal(smp.t, fallback: smp.b)
    return (Self.worldUp, fwd, simd_cross(Self.worldUp, fwd))
  }

  /// An ellipsoid with radii `rx`, `ry`, `rz` along `ex`, `ey`, `ez`, its surface pushed by `bump(dir)` (a small
  /// irregularity, 1 = none). `finish(dir)` gets the unit direction in the (ex, ey, ez) frame.
  private func ellipsoid(_ c: Vec3, ex: Vec3, ey: Vec3, ez: Vec3, rx: Float, ry: Float, rz: Float, rows: Int,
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
        let k = bump(d)
        let p = c + (ex * (rx * d.x) + ey * (ry * d.y) + ez * (rz * d.z)) * k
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

  // MARK: Seashells

  func shells() {
    let fallback = Self.shellColors
    for (i, s) in stations(every: size * 0.8, offset: size * 0.25) {
      let smp = path.at(s)
      let (up, fwd, side) = ground(smp)
      let grow = growth(s, reach: size * 1.5, floor: 0.35)
      let L = girth(smp) * (0.6 + 0.45 * r(i, 1)) * grow
      let base = smp.p + (side * rs(i, 2) + fwd * rs(i, 3) * 0.4) * (size * 0.4)
      let heading = Self.rotate(fwd, around: up, by: r(i, 4) * 2 * .pi)
      let body = vary(scheme(i, [0, 0.05, -0.06, 0.08], fallback: fallback), i, hue: 0.03, sat: 0.25, val: 0.12)
      let band = Self.tone(body, dh: -0.02, s: 1.3, v: 0.55)
      let nacre = Self.mix(SIMD3<Float>(0.98, 0.86, 0.88), body, 0.25)
      switch Int(r(i, 5) * 4) {
      case 0: spiralShell(i, base: base, up: up, heading: heading, L: L, tall: 1.25, perTurn: 1.65, turns: 4.5, ribs: 0,
                          body: body, band: band, nacre: nacre)
      case 1: scallop(i, base: base, up: up, heading: heading, L: L * 0.85, body: body, band: band, nacre: nacre)
      case 2: cowrie(i, base: base, up: up, heading: heading, L: L * 0.85, body: body, band: band)
      default: spiralShell(i, base: base, up: up, heading: heading, L: L * 0.95, tall: 1.6, perTurn: 1.35, turns: 6, ribs: 7,
                           body: body, band: band, nacre: nacre)
      }
    }
  }

  /// A coiled shell (whelk, conch, turret) lying on its side: a tube swept along a logarithmic helico-spiral, banded
  /// along the coil, its mouth flaring into a nacre lip.
  private func spiralShell(_ i: Int, base: Vec3, up: Vec3, heading: Vec3, L: Float, tall: Float, perTurn: Float,
                           turns: Float, ribs: Int, body: SIMD3<Float>, band: SIMD3<Float>, nacre: SIMD3<Float>) {
    // The coil's axis lies along the ground, tilted a little; the apex points away from `heading`.
    let axis = simd_normalize(-heading + up * (0.15 + 0.2 * r(i, 6)))
    let (e1, e2) = CraftMesh.basis(axis)
    let Rend = L * 0.3
    let n = Int(turns * 9)
    let theta = turns * 2 * .pi
    let spin = r(i, 7) * 6.28
    let apex = base + up * (Rend * 1.15) + axis * (tall * Rend * 0.5)
    var pts: [Vec3] = [], radii: [Float] = []
    for k in 0 ... n {
      let th = Float(k) / Float(n) * theta
      let R = Rend * pow(perTurn, (th - theta) / (2 * .pi))
      pts.append(apex + (e1 * cos(th + spin) + e2 * sin(th + spin)) * R - axis * (tall * R))
      radii.append(R * (ribs > 0 ? 0.62 : 0.74))
    }
    let stripes = Float(2 + Int(r(i, 8) * 3))
    let zig = r(i, 9) > 0.5
    var rings = CraftMesh.rings(pts, radii: radii, up: axis)
    for j in rings.indices where ribs > 0 {
      rings[j].ribs = ribs
      rings[j].ribDepth = 0.14
    }
    let sides = ribs > 0 ? 28 : 12
    mesh.tube(rings, sides: sides, capStart: true, capEnd: false) { k, a in
      let spiral = Self.smooth(0.55, 0.9, 0.5 + 0.5 * sin(a * 2 * .pi * stripes))
      let streak = zig ? Self.smooth(0.7, 0.95, 0.5 + 0.5 * sin(Float(k) * 1.9 + a * 9)) : 0
      let ridge = Self.smooth(0.6, 1, 0.5 + 0.5 * cos(Float(k) * 2.4))
      let c = Self.mix(body, band, max(spiral * 0.75, streak * 0.6))
      return CraftFinish(Self.mix(c, Self.tone(body, s: 0.6, v: 1.15), ridge * 0.25), gloss: 0.3)
    }
    guard rings.count > 5, let last = rings.last else { return }
    // The mouth: a pearly lining a little way in, closed by a deep disc, and a lip flared outward.
    let deep = rings.count - 5
    let lining = Array(rings[deep...])
    let lip = Self.tone(nacre, v: 0.6)
    mesh.sheet(rows: 14, cols: lining.count - 1, { u, w in
      let f = w * Float(lining.count - 1)
      let j = min(Int(f), lining.count - 2), t = f - Float(j)
      let a = u * 2 * .pi
      func at(_ r: CraftRing) -> Vec3 { r.center + (r.u * cos(a) + r.v * sin(a)) * (r.radius * 0.93) }
      return at(lining[j]) + (at(lining[j + 1]) - at(lining[j])) * t
    }, finish: { _, w in CraftFinish(Self.mix(lip, nacre, w), gloss: 0.6, skin: .iridescent, amount: 0.35) })
    let d = lining[0]
    mesh.sheet(rows: 12, cols: 2, { u, w in
      let a = u * 2 * .pi
      return d.center + (d.u * cos(a) + d.v * sin(a)) * (d.radius * 0.94 * w)
    }, finish: { _, _ in CraftFinish(Self.tone(nacre, v: 0.45), gloss: 0.4) })
    let tdir = simd_normalize(last.center - rings[rings.count - 2].center)
    let rr = last.radius
    // The outer lip flares; the inner side (against the body whorl) barely does.
    let flare: Float = ribs > 0 ? 0.15 : 0.3 + 0.2 * r(i, 10)
    let lipAt = r(i, 11) * 2 * .pi
    mesh.sheet(rows: 18, cols: 2, { u, w in
      let a = u * 2 * .pi
      let radial = last.u * cos(a) + last.v * sin(a)
      let side = pow(0.5 + 0.5 * cos(a - lipAt), 2)
      return last.center + radial * (rr * (1 + flare * side * w)) + tdir * (rr * (0.1 + 0.2 * side) * w)
    }, finish: { _, w in CraftFinish(Self.mix(body, Self.tone(body, s: 0.7, v: 1.15), w), gloss: 0.3) },
    back: { _, w in CraftFinish(Self.mix(nacre, Self.tone(nacre, dh: 0.04, v: 1.05), w), gloss: 0.6, skin: .iridescent,
                                amount: 0.35) })
  }

  /// A scallop: a ribbed fan, its top banded, its inside nacre, with two ears at the hinge.
  private func scallop(_ i: Int, base: Vec3, up: Vec3, heading: Vec3, L: Float, body: SIMD3<Float>,
                       band: SIMD3<Float>, nacre: SIMD3<Float>) {
    let tilt = simd_normalize(up + heading * (0.25 * rs(i, 11)))
    let fwd = CraftPath.perpendicular(heading, to: tilt) ?? heading
    let side = simd_cross(tilt, fwd)
    let hinge = base - fwd * (L * 0.45) + tilt * (L * 0.06)
    let spread: Float = 1.45 + 0.25 * r(i, 12)
    let ribsN: Float = 9 + Float(Int(r(i, 13) * 5))
    let bands = 4 + 3 * r(i, 14)
    func point(_ u: Float, _ w: Float) -> Vec3 {
      let x = 2 * w - 1
      let ang = x * spread * 0.5
      let radial = fwd * cos(ang) + side * sin(ang)
      // Straight sides from the hinge, a rounded outer edge.
      let reach = L * (1 - 0.3 * pow(abs(x), 3))
      let dome = L * 0.3 * pow(sin(.pi * (0.15 + 0.6 * u)), 0.7) * (1 - 0.6 * x * x)
      let rib = L * 0.028 * pow(u, 0.7) * (0.5 + 0.5 * cos(x * ribsN * .pi))
      return hinge + radial * (reach * u) + tilt * (dome + rib - L * 0.04 * u * u)
    }
    mesh.sheet(rows: 8, cols: Int(ribsN) * 3, point, finish: { u, w in
      let ribK = pow(0.5 + 0.5 * cos((2 * w - 1) * ribsN * .pi), 2)
      let growthBand = Self.smooth(0.6, 0.9, 0.5 + 0.5 * sin(u * bands * 2 * .pi))
      var c = Self.mix(Self.tone(body, s: 1.25, v: 0.85), band, growthBand * 0.5)
      c = Self.mix(c, Self.tone(body, s: 0.75, v: 1.1), ribK * 0.3)
      return CraftFinish(Self.mix(Self.tone(body, s: 0.5, v: 1.1), c, Self.smooth(0, 0.3, u)), gloss: 0.25)
    }, back: { u, _ in CraftFinish(Self.mix(Self.tone(nacre, v: 0.9), nacre, u), gloss: 0.6, skin: .iridescent, amount: 0.55) })
    // Ears either side of the hinge.
    for sgn in [Float(-1), 1] {
      mesh.sheet(rows: 2, cols: 2, { u, w in
        hinge + side * (sgn * L * 0.13 * w) + fwd * (L * (0.02 + 0.09 * u * (1 - 0.3 * w))) + tilt * (L * (0.06 + 0.03 * u))
      }, finish: { _, _ in CraftFinish(Self.tone(body, s: 1.1, v: 0.85), gloss: 0.2) },
      back: { _, _ in CraftFinish(Self.tone(body, v: 0.8), gloss: 0.2) })
    }
  }

  /// A cowrie: a glossy porcelain egg, spotted, with a toothed slit underneath.
  private func cowrie(_ i: Int, base: Vec3, up: Vec3, heading: Vec3, L: Float, body: SIMD3<Float>,
                      band: SIMD3<Float>) {
    let fwd = CraftPath.perpendicular(heading, to: up) ?? heading
    let side = simd_cross(up, fwd)
    let rz = L * 0.3, ry = L * 0.33, rx = L * 0.48
    let c = base + up * (rz * 0.85)
    let spot = Self.tone(band, v: 0.8)
    let light = Self.mix(body, Self.white, 0.45)
    let seed = r(i, 15) * 20
    ellipsoid(c, ex: fwd, ey: side, ez: up, rx: rx, ry: ry, rz: rz, rows: 10, sides: 18, bump: { d in
      // Flattened underneath.
      d.z < -0.3 ? 1 + (d.z + 0.3) * 0.25 : 1
    }, finish: { d in
      if d.z < -0.55 {
        // The slit and its teeth.
        let slit = abs(d.y) < 0.12
        let teeth = 0.5 + 0.5 * sin(d.x * 40)
        return CraftFinish(slit ? Self.tone(band, v: 0.35) : Self.mix(light, Self.white, teeth * 0.5), gloss: 0.7)
      }
      let dots = sin(d.x * 23 + seed) * sin(d.y * 19 - seed) * sin(d.z * 17 + seed * 0.5)
      let spotK = Self.smooth(0.25, 0.45, dots)
      let flank = Self.smooth(-0.1, -0.5, d.z)
      return CraftFinish(Self.mix(Self.mix(body, spot, spotK), light, flank), gloss: 0.78, skin: .wet, amount: 0.6)
    })
  }

  // MARK: Anemones

  func anemones() {
    let fallback: [SIMD3<Float>] = [SIMD3(0.95, 0.4, 0.5), SIMD3(0.55, 0.85, 0.5), SIMD3(0.98, 0.6, 0.3),
                                    SIMD3(0.7, 0.45, 0.9)]
    for (i, s) in stations(every: size * 1.0, offset: size * 0.35) {
      let smp = path.at(s)
      let (up, fwd, side) = ground(smp)
      let grow = growth(s, reach: size * 1.6, floor: 0.3)
      let g = girth(smp) * (0.75 + 0.45 * r(i, 1)) * grow
      let base = smp.p + (side * rs(i, 2) + fwd * rs(i, 3) * 0.3) * (size * 0.3)
      let colC = vary(scheme(i, [0, 0.07, -0.08, 0.45], fallback: fallback), i, hue: 0.03, sat: 0.2, val: 0.15)
      let tentC = vary(scheme(i, [0, 0.1, -0.12, 0.5], fallback: fallback, k: 1), i, hue: 0.04, k: 1)
      let tipC = Self.mix(tentC, Self.white, 0.55)
      let glowing = r(i, 4) > 0.6
      let H = g * (0.35 + 0.25 * r(i, 5))
      let R = g * 0.17
      let lean = (fwd * rs(i, 6) + side * rs(i, 7)) * 0.15
      let axis = simd_normalize(up + lean)
      let top = base + axis * H
      // The column: glossy, striped up its sides.
      let stripes = Float(6 + Int(r(i, 8) * 6))
      mesh.tube([base, base + axis * (H * 0.5), top], radii: [R * 1.3, R * 0.9, R * 1.08], sides: 12) { k, a in
        let st = 0.5 + 0.5 * cos(a * 2 * .pi * stripes)
        let c = Self.mix(Self.tone(colC, v: 0.7), colC, Float(k) / 2)
        return CraftFinish(Self.mix(c, Self.tone(c, s: 0.6, v: 1.2), st * 0.4), gloss: 0.62)
      }
      // The oral disc: radial bands to a dark mouth.
      let disc: [(r: Float, h: Float)] = [(R * 1.12, 0), (R * 0.75, H * 0.05), (R * 0.3, H * 0.02), (R * 0.12, -H * 0.03),
                                          (0, -H * 0.04)]
      mesh.lathe(base: top, axis: axis, profile: disc, sides: 16) { k in
        let c: SIMD3<Float> = k < 2 ? Self.tone(colC, v: 1.1) : k < 3 ? Self.mix(colC, tipC, 0.5)
          : Self.tone(tentC, s: 1.1, v: 0.45)
        return CraftFinish(c, gloss: 0.5)
      }
      // Tentacles: two rows reaching out and up, then nodding over; light shines through them.
      let (e1, e2) = CraftMesh.basis(axis)
      let count = 13 + Int(r(i, 9) * 7)
      for t in 0 ..< count {
        let key = i * 40 + t
        let row = t % 2
        let a = Float(t) / Float(count) * 2 * .pi + r(i, 10) * 6.28
        let radial = e1 * cos(a) + e2 * sin(a)
        let tang = e1 * -sin(a) + e2 * cos(a)
        let TL = g * (row == 0 ? 0.55 : 0.4) * (0.8 + 0.4 * r(key, 11))
        let p0 = top + radial * (R * (row == 0 ? 1.0 : 0.62)) + axis * (H * 0.02)
        let droop: Float = 0.4 + 0.8 * r(key, 12)
        let phase = r(key, 13) * 6.28
        var pts: [Vec3] = [], radii: [Float] = []
        for k in 0 ... 7 {
          let f = Float(k) / 7
          pts.append(p0 + radial * (TL * (0.55 * f + 0.15 * f * f)) + axis * (TL * (0.75 * f - droop * 0.55 * f * f))
                     + tang * (TL * 0.12 * sin(f * 3 + phase)))
          radii.append(R * (row == 0 ? 0.2 : 0.16) * (1 - 0.9 * f))
        }
        mesh.tube(pts, radii: radii, sides: 5, caps: false) { k, _ in
          let f = Float(k) / 7
          return CraftFinish(Self.mix(tentC, tipC, f * f), gloss: 0.5,
                             glow: glowing ? 0.65 * f * f : 0, skin: .translucent, amount: 1)
        }
      }
    }
  }

  // MARK: Jellyfish

  func jellyfish() {
    for (i, s) in stations(every: size * 1.45, offset: size * 0.6) {
      let smp = path.at(s)
      let grow = growth(s, reach: size * 2, floor: 0.3)
      let g = girth(smp) * (0.55 + 0.6 * r(i, 1)) * grow
      let c = smp.p + (smp.n * rs(i, 2) + smp.b * rs(i, 3)) * (g * 0.35)
      // Swimming up and along: the bell leans into the stroke.
      let axis = simd_normalize(Self.worldUp + smp.t * (0.35 * rs(i, 4)) + smp.b * (0.25 * rs(i, 5)))
      let trail = CraftPath.perpendicular(-smp.t, to: axis) ?? -smp.t
      let R = g * 0.5, H = R * (0.75 + 0.35 * r(i, 6))
      let bell = vary(Self.mix(ink, Self.white, 0.2), i, hue: 0.06, sat: 0.2, val: 0.1)
      let rim = Self.tone(bell, dh: 0.06 * rs(i, 7), s: 1.25, v: 1.05)
      let inner = Self.tone(bell, s: 1.2, v: 0.75)
      // The bell: under-surface from the apex out to the rim, then over the top.
      let profile: [(r: Float, h: Float)] = [
        (0, H * 0.55), (R * 0.45, H * 0.45), (R * 0.8, H * 0.22), (R * 0.95, 0), (R * 1.0, H * 0.1),
        (R * 0.95, H * 0.45), (R * 0.75, H * 0.78), (R * 0.42, H * 0.97), (0, H * 1.03),
      ]
      mesh.lathe(base: c, axis: axis, profile: profile, sides: 20, phase: r(i, 8) * 6.28) { k in
        let c: SIMD3<Float> = k < 3 ? inner : k < 5 ? rim : Self.mix(rim, bell, Float(k - 4) / 4)
        return CraftFinish(c, gloss: 0.7, glow: k < 3 ? 0.3 : 0.18, skin: .translucent, amount: 1)
      }
      let (e1, e2) = CraftMesh.basis(axis)
      // Four glowing gonads seen through the bell.
      for q in 0 ..< 4 {
        let a = Float(q) * .pi / 2 + r(i, 9)
        let centre = c + axis * (H * 0.6) + (e1 * cos(a) + e2 * sin(a)) * (R * 0.25)
        let loop = (0 ..< 10).map { k -> Vec3 in
          let b = Float(k) / 10 * 2 * .pi
          return centre + (e1 * cos(a + b) + e2 * sin(a + b)) * (R * 0.12) + axis * (R * 0.03 * sin(b * 2))
        }
        mesh.tube(loop, radii: [R * 0.035], sides: 5, closed: true, caps: false) { _, _ in
          CraftFinish(Self.tone(rim, dh: 0.05, s: 1.2), gloss: 0.4, glow: 0.6, skin: .translucent)
        }
      }
      // Lappets round the rim.
      for q in 0 ..< 16 {
        let a = Float(q) / 16 * 2 * .pi
        let p = c + (e1 * cos(a) + e2 * sin(a)) * (R * 0.98) - axis * (H * 0.02)
        mesh.sphere(p, R * 0.07, axis: axis, stretch: 0.6, rows: 2, sides: 5) { _ in
          CraftFinish(rim, gloss: 0.5, glow: 0.45, skin: .translucent)
        }
      }
      // Frilly oral arms streaming down and back.
      for q in 0 ..< 4 {
        let key = i * 8 + q
        let a = Float(q) * .pi / 2 + 0.6 + r(i, 10)
        let radial = e1 * cos(a) + e2 * sin(a)
        let dir = simd_normalize(-axis + trail * 0.35 + radial * 0.15)
        leaf(base: c + axis * (H * 0.3) + radial * (R * 0.1), dir: dir, normal: radial,
             length: H * (2.0 + 1.2 * r(key, 11)), width: R * 0.4, shape: .lance, curl: 0.15 * rs(key, 12),
             fold: 0.3, ruffle: 2.5, twist: 2.4 * rs(key, 13), rows: 12, cols: 3,
             finish: { u, _ in CraftFinish(Self.mix(rim, Self.white, 0.25 + 0.3 * u), gloss: 0.5, glow: 0.3,
                                           skin: .translucent) })
      }
      // Long thread tentacles from the rim, trailing behind in waves.
      let count = 9 + Int(r(i, 14) * 5)
      for q in 0 ..< count {
        let key = i * 32 + q
        let a = Float(q) / Float(count) * 2 * .pi
        let radial = e1 * cos(a) + e2 * sin(a)
        let tang = e1 * -sin(a) + e2 * cos(a)
        let TL = H * (2.6 + 1.8 * r(key, 15))
        let phase = r(key, 16) * 6.28
        let base = c + radial * (R * 0.93)
        let pts = (0 ... 12).map { k -> Vec3 in
          let f = Float(k) / 12
          return base - axis * (TL * f) + trail * (TL * 0.4 * f * f) + radial * (R * 0.2 * f)
            + tang * (R * 0.15 * sin(f * 7 + phase))
        }
        mesh.tube(pts, radii: [g * 0.011], sides: 4, caps: false) { k, _ in
          CraftFinish(Self.mix(rim, Self.white, Float(k) / 24), gloss: 0.4, glow: 0.4, skin: .translucent)
        }
      }
    }
  }

  // MARK: Starfish

  func starfish() {
    let fallback: [SIMD3<Float>] = [SIMD3(0.95, 0.45, 0.2), SIMD3(0.85, 0.22, 0.2), SIMD3(0.6, 0.3, 0.6),
                                    SIMD3(0.92, 0.7, 0.4)]
    for (i, s) in stations(every: size * 0.75, offset: size * 0.3) {
      let smp = path.at(s)
      let (up, fwd, side) = ground(smp)
      let grow = growth(s, reach: size * 1.5, floor: 0.3)
      let g = girth(smp) * (0.7 + 0.45 * r(i, 1)) * grow
      let base = smp.p + (side * rs(i, 2) + fwd * rs(i, 3) * 0.4) * (size * 0.4)
      let pick = r(i, 4)
      if pick < 0.62 {
        starfishBody(i, base: base, up: up, fwd: fwd, g: g, color: vary(scheme(i, [0, 0.05, -0.05, 0.6], fallback: fallback), i,
                                                                        hue: 0.03, sat: 0.2, val: 0.15))
      } else if pick < 0.86 {
        urchin(i, base: base, up: up, g: g)
      } else {
        // A wet pebble among them.
        let col = vary(Self.stoneColors[Int(r(i, 5) * 8) % 8], i, hue: 0.02, sat: 0.2, val: 0.2)
        let rz = g * 0.1, rx = g * (0.2 + 0.1 * r(i, 6)), ry = g * (0.15 + 0.06 * r(i, 7))
        let h = Self.rotate(fwd, around: up, by: r(i, 8) * 6.28)
        ellipsoid(base + up * (rz * 0.7), ex: h, ey: simd_cross(up, h), ez: up, rx: rx, ry: ry, rz: rz, rows: 7, sides: 12,
                  finish: { _ in CraftFinish(col, gloss: 0.35, skin: .wet, amount: 0.9) })
      }
    }
  }

  /// A starfish lying on the ground: a raised disc and five (sometimes six) tapering, flattened arms, curling a little,
  /// rough-skinned (velvet) and studded with pale tubercles.
  private func starfishBody(_ i: Int, base: Vec3, up: Vec3, fwd: Vec3, g: Float, color: SIMD3<Float>) {
    let arms = r(i, 9) > 0.85 ? 6 : 5
    let L = g * (0.45 + 0.15 * r(i, 10))
    let W = L * (0.22 + 0.08 * r(i, 11))
    let dots = Self.tone(color, dh: 0.06, s: 0.45, v: 1.3)
    let under = Self.tone(color, s: 0.6, v: 0.7)
    let spin = r(i, 12) * 6.28
    let c = base + up * (W * 0.35)
    for k in 0 ..< arms {
      let key = i * 8 + k
      let a = spin + Float(k) / Float(arms) * 2 * .pi
      let dir = Self.rotate(fwd, around: up, by: a)
      let perp = simd_cross(up, dir)
      let curl = rs(key, 13) * 0.25
      let lift = 0.15 * r(key, 14)
      var pts: [Vec3] = [], radii: [Float] = []
      for j in 0 ... 7 {
        let f = Float(j) / 7
        pts.append(c + dir * (L * f) + perp * (L * curl * f * f) + up * (L * (lift * f * f - 0.05 * f)))
        radii.append(W * (1 - 0.72 * f))
      }
      var rings = CraftMesh.rings(pts, radii: radii, up: up)
      // Flatten: the up axis becomes the short one.
      for j in rings.indices {
        let u = rings[j].u
        rings[j].u = rings[j].v
        rings[j].v = u
        rings[j].aspect = 0.55
      }
      mesh.tube(rings, sides: 10, capStart: false, capEnd: true) { _, a in
        // Top (round the up axis) in the body colour, the underside paler.
        let top = 0.5 + 0.5 * sin(a * 2 * .pi)
        return CraftFinish(Self.mix(under, color, Self.smooth(0.2, 0.6, top)), gloss: 0.15, skin: .velvet, amount: 0.4)
      }
      // Tubercles: a row along the top and two smaller rows down the sides.
      for j in 0 ..< 6 {
        let f = (Float(j) + 0.5) / 6.5
        let p = c + dir * (L * f) + perp * (L * curl * f * f) + up * (L * (lift * f * f - 0.05 * f))
        let w = W * (1 - 0.72 * f)
        mesh.sphere(p + up * (w * 0.52), w * 0.2, axis: up, stretch: 0.8, rows: 2, sides: 5) { _ in
          CraftFinish(dots, gloss: 0.35)
        }
        for sgn in [Float(-1), 1] where j % 2 == 0 {
          mesh.sphere(p + up * (w * 0.32) + perp * (sgn * w * 0.75), w * 0.13, rows: 2, sides: 4) { _ in
            CraftFinish(dots, gloss: 0.35)
          }
        }
      }
    }
    ellipsoid(c, ex: fwd, ey: simd_cross(up, fwd), ez: up, rx: W * 1.25, ry: W * 1.25, rz: W * 0.62, rows: 6, sides: 12,
              finish: { d in CraftFinish(Self.mix(under, color, Self.smooth(-0.3, 0.3, d.z)), gloss: 0.15, skin: .velvet,
                                         amount: 0.4) })
    mesh.sphere(c + up * (W * 0.62), W * 0.22, axis: up, stretch: 0.6, rows: 3, sides: 6) { _ in
      CraftFinish(dots, gloss: 0.4)
    }
  }

  /// A sea urchin: a dark, glossy test bristling with spines that pale at their tips.
  private func urchin(_ i: Int, base: Vec3, up: Vec3, g: Float) {
    let dark: [SIMD3<Float>] = [SIMD3(0.22, 0.08, 0.26), SIMD3(0.1, 0.09, 0.1), SIMD3(0.16, 0.22, 0.1), SIMD3(0.38, 0.12, 0.16)]
    let body = inkIsNeutral ? dark[Int(r(i, 20) * 4) % 4] : Self.tone(tone(dh: 0.5 + 0.1 * rs(i, 21)), s: 0.8, v: 0.35)
    let tip = Self.mix(body, Self.white, 0.55)
    let R = g * (0.16 + 0.06 * r(i, 22))
    let c = base + up * (R * 0.7)
    mesh.sphere(c, R, axis: up, stretch: 0.75, rows: 6, sides: 12) { _ in CraftFinish(body, gloss: 0.5) }
    let (e1, e2) = CraftMesh.basis(up)
    let count = 44
    for k in 0 ..< count {
      // A golden-angle spiral over the upper three quarters.
      let y = 1 - (Float(k) + 0.5) / Float(count) * 1.45
      let rad = max(0, 1 - y * y).squareRoot()
      let th = Float(k) * 2.39996 + r(i, 23) * 6.28
      let dir = simd_normalize(up * y + (e1 * cos(th) + e2 * sin(th)) * rad)
      let from = c + Vec3(dir.x * R, dir.y * R * 0.75, dir.z * R) * 0.95
      let len = R * (1.4 + 0.6 * r(i * 64 + k, 24))
      mesh.tube([from, from + dir * len], radii: [R * 0.06, R * 0.012], sides: 4, caps: false) { j, _ in
        CraftFinish(j == 0 ? body : tip, gloss: 0.6)
      }
    }
  }

  // MARK: River pebbles

  func pebbles() {
    let moss = SIMD3<Float>(0.24, 0.38, 0.13)
    for (i, s) in stations(every: size * 0.5, offset: size * 0.2) {
      let smp = path.at(s)
      let (up, fwd, side) = ground(smp)
      let grow = growth(s, reach: size * 1.2, floor: 0.35)
      let count = 1 + Int(r(i, 1) * 2.4)
      for m in 0 ..< count {
        let key = i * 4 + m
        let g = girth(smp) * grow * (m == 0 ? 1 : 0.5 + 0.3 * r(key, 2))
        let base = smp.p + (side * rs(key, 3) + fwd * rs(key, 4) * 0.5) * (size * (m == 0 ? 0.15 : 0.45))
        let natural = Self.stoneColors[Int(r(key, 5) * 8) % 8]
        let col0 = inkIsNeutral ? natural : Self.mix(natural, vary(ink, key, hue: 0.04, sat: 0.3, val: 0.2), 0.45)
        let col = vary(col0, key, hue: 0.02, sat: 0.2, val: 0.18, k: 1)
        let rx = g * (0.24 + 0.12 * r(key, 6)), ry = g * (0.17 + 0.08 * r(key, 7)), rz = g * (0.08 + 0.07 * r(key, 8))
        let h = Self.rotate(fwd, around: up, by: r(key, 9) * 6.28)
        let tilt = simd_normalize(up + (h * rs(key, 10) + side * rs(key, 11)) * 0.12)
        let ex = CraftPath.perpendicular(h, to: tilt) ?? h
        let ey = simd_cross(tilt, ex)
        let c = base + up * (rz * 0.75)
        // Markings: veins, speckles or a quartz band; some stones are wet, the rest dry and matte.
        let kind = Int(r(key, 12) * 4)
        // Lying axes (little z), so veins and bands run across the stone rather than gathering at its top.
        let va = r(key, 13) * 6.28, vb = r(key, 16) * 6.28
        let vAxis = simd_normalize(Vec3(0.25 * rs(key, 15), sin(va), cos(va)))
        let vAxis2 = simd_normalize(Vec3(0.3 * rs(key, 18), sin(vb), cos(vb)))
        let veinC = r(key, 19) > 0.5 ? Self.tone(col, v: 0.55) : Self.mix(col, Self.white, 0.6)
        let quartz = SIMD3<Float>(0.93, 0.92, 0.88)
        let wet = r(key, 20) < 0.5
        let phase = r(key, 21) * 6.28
        let fin: (Vec3) -> CraftFinish = { d in
          var c = col
          switch kind {
          case 0:
            let v = abs(sin(simd_dot(d, vAxis) * 7 + sin(simd_dot(d, vAxis2) * 4 + phase) * 1.4))
            c = Self.mix(col, veinC, Self.smooth(0.3, 0.08, v))
          case 1:
            let sp = sin(d.x * 31 + phase) * sin(d.y * 27 - phase) * sin(d.z * 29 + phase * 0.7)
            c = Self.mix(col, Self.tone(col, v: sp > 0 ? 0.6 : 1.3), Self.smooth(0.35, 0.6, abs(sp)))
          case 2:
            let band = abs(simd_dot(d, vAxis) + 0.1 * sin(simd_dot(d, vAxis2) * 5))
            c = Self.mix(col, quartz, Self.smooth(0.16, 0.08, band))
          default:
            c = Self.mix(col, Self.tone(col, v: 1.15), Self.smooth(-0.2, 0.8, d.x) * 0.5)
          }
          return wet ? CraftFinish(c, gloss: 0.4, skin: .wet, amount: 0.7 + 0.3 * self.r(key, 22))
            : CraftFinish(Self.tone(c, s: 0.85, v: 1.05), gloss: 0.12)
        }
        let b1 = r(key, 23) * 6.28, b2 = r(key, 24) * 6.28
        // The poles at the stone's two ends (along its length), where a pattern's pinch does not show.
        ellipsoid(c, ex: tilt, ey: ey, ez: ex, rx: rz, ry: ry, rz: rx, rows: 14, sides: 20, bump: { d in
          1 + 0.025 * sin(d.x * 3 + b1) * sin(d.y * 2.5 + b2) + 0.015 * sin(d.z * 4 + b2)
        }, finish: fin)
        // Moss on a few dry tops.
        if !wet, r(key, 25) > 0.6 {
          for q in 0 ..< 3 {
            let a = r(key * 4 + q, 26) * 6.28
            let k = r(key * 4 + q, 27) * 0.45
            let p = c + ex * (cos(a) * k * rx) + ey * (sin(a) * k * ry) + tilt * (rz * 0.86)
            mesh.sphere(p, rx * (0.22 + 0.15 * r(key * 4 + q, 28)), axis: tilt, stretch: 0.3, rows: 3, sides: 9) { _ in
              CraftFinish(self.vary(moss, key * 4 + q, hue: 0.03, val: 0.2), gloss: 0.05, skin: .velvet)
            }
          }
        }
      }
    }
  }
}
