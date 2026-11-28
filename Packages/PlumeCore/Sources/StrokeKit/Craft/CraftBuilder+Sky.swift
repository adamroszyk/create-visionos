// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// Earth & Sky, the fifth wave: lights in the sky (an aurora curtain, a meteor shower, sunbeams with dust, a rainbow
// between two clouds), ice (snowflakes, frost ferns) and the ground (a lava flow, cracked geodes, canyon strata,
// travertine terraces, hoodoos). Continuous surfaces along the stroke (curtains, cliffs, the rainbow) are swept in
// segments from global functions of arc length, so chunks meet seamlessly; everything else is anchored at stations.

import simd
import PlumeMath

extension CraftBuilder {
  // MARK: Shared

  /// Ground frame at a sample: up, forward along the stroke (flattened), sideways.
  private func skyGround(_ smp: CraftPath.Sample) -> (up: Vec3, fwd: Vec3, side: Vec3) {
    let fwd = CraftMesh.horizontal(smp.t, fallback: smp.b)
    return (Self.worldUp, fwd, simd_cross(Self.worldUp, fwd))
  }

  /// A surface swept along the stroke from `s0` to `s1` (`cols` steps): `column(s)` gives the profile's points (the
  /// same count everywhere) at arc length `s`. Normals are central differences in global arc length, so neighbouring
  /// segments shade seamlessly; they face cross(d/ds, d/dk) (`flip` turns them). A repeated point makes a hard edge.
  private func skySweep(_ s0: Float, _ s1: Float, cols: Int, flip: Bool = false, twoSided: Bool = false,
                        _ column: (Float) -> [Vec3], finish: (Int, Float) -> CraftFinish,
                        back: ((Int, Float) -> CraftFinish)? = nil) {
    guard cols >= 1, s1 > s0 + 1e-5, !mesh.isFull else { return }
    let h = size * 0.04
    let n = column(s0).count
    guard n >= 2 else { return }
    var grid: [Vec3] = [], nrm: [Vec3] = [], arcs: [Float] = []
    grid.reserveCapacity((cols + 1) * n)
    for j in 0 ... cols {
      let s = s0 + (s1 - s0) * Float(j) / Float(cols)
      arcs.append(s)
      let col = column(s), ahead = column(s + h), behind = column(s - h)
      guard col.count == n, ahead.count == n, behind.count == n else { return }
      for k in 0 ..< n {
        let dk = col[min(k + 1, n - 1)] - col[max(k - 1, 0)]
        var nn = simd_cross(ahead[k] - behind[k], dk)
        if flip { nn = -nn }
        grid.append(col[k])
        nrm.append(simd_length_squared(nn) > 1e-20 ? nn : Self.worldUp)
      }
    }
    for side in (twoSided ? [Float(1), -1] : [1]) {
      let base = Int32(mesh.vertexCount)
      for j in 0 ... cols {
        for k in 0 ..< n {
          let f: CraftFinish
          if side < 0, let back { f = back(k, arcs[j]) } else { f = finish(k, arcs[j]) }
          mesh.vert(grid[j * n + k], nrm[j * n + k] * side, f)
        }
      }
      for j in 0 ..< cols {
        for k in 0 ..< n - 1 {
          let a = base + Int32(j * n + k), b = base + Int32((j + 1) * n + k)
          mesh.quad(a, a + 1, b + 1, b)
        }
      }
    }
  }

  /// A bumpy surface of revolution round `axis` through `base`: profile `prof(w)` gives (radius, height) for w in
  /// 0...1 bottom to top, `bump(angle, w)` scales the radius. Outward normals; `finish(angle01, w)`.
  private func skyColumn(base: Vec3, axis: Vec3, spin: Float, sides: Int, rows: Int,
                         prof: (Float) -> (r: Float, h: Float), bump: (Float, Float) -> Float,
                         finish: (Float, Float) -> CraftFinish) {
    let a = simd_normalize(axis)
    let (e1, e2) = CraftMesh.basis(a)
    mesh.sheet(rows: sides, cols: rows, twoSided: false, { u, w in
      let th = spin + u * 2 * .pi
      let p = prof(w)
      return base + (e1 * cos(th) + e2 * sin(th)) * (p.r * bump(u * 2 * .pi, w)) + a * p.h
    }, finish: finish)
  }

  /// An ellipsoid with radii `rx`, `ry`, `rz` along `ex`, `ey`, `ez`, pushed by `bump(dir)`; `finish(dir)`.
  private func skyBlob(_ c: Vec3, ex: Vec3, ey: Vec3, ez: Vec3, rx: Float, ry: Float, rz: Float, rows: Int, sides: Int,
                       bump: (Vec3) -> Float = { _ in 1 }, finish: (Vec3) -> CraftFinish) {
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

  /// A flat polygon seen from both sides (a hair apart so the faces never fight).
  private func skyPlate(_ pts: [Vec3], normal: Vec3, gap: Float, _ front: CraftFinish, _ back: CraftFinish? = nil) {
    mesh.facet(pts.map { $0 + normal * gap }, outward: normal, front)
    mesh.facet(pts.map { $0 - normal * gap }, outward: -normal, back ?? front)
  }

  /// A rock of the stroke's ground: a lumpy flattened blob.
  private func skyRock(_ key: Int, at p: Vec3, up: Vec3, fwd: Vec3, r R: Float, color: SIMD3<Float>) {
    let heading = Self.rotate(fwd, around: up, by: r(key, 30) * 6.28)
    let side = simd_cross(up, heading)
    let ph = r(key, 31) * 6.28
    skyBlob(p + up * (R * 0.25), ex: heading, ey: side, ez: up, rx: R * (1 + 0.3 * r(key, 32)), ry: R,
            rz: R * (0.55 + 0.25 * r(key, 33)), rows: 4, sides: 7, bump: { d in 1 + 0.12 * sin(d.x * 5 + d.y * 3 + ph) }) { d in
      CraftFinish(Self.tone(color, v: 0.8 + 0.25 * d.z), gloss: 0.08)
    }
  }

  // MARK: Aurora

  /// A curtain of light hanging from the stroke: two folded glowing sheets (green at the bright lower hem, through
  /// the ink to violet at the top), striped with vertical rays, and loose ray strands below and above.
  func aurora() {
    let base = inkIsNeutral ? SIMD3<Float>(0.3, 1, 0.55) : ink
    let hem = Self.mix(Self.tone(base, s: 0.9, v: 1.1), Self.white, 0.12)
    let mid = Self.tone(base, dh: 0.05, s: 1.05, v: 0.85)
    let top = Self.tone(base, dh: 0.4, s: 0.9, v: 0.65)
    let down = -Self.worldUp
    let ph = (0 ..< 8).map { r(0, 200 + $0) * 6.28 }
    let sz = size
    func across(_ smp: CraftPath.Sample) -> Vec3 {
      simd_cross(Self.worldUp, CraftMesh.horizontal(smp.t, fallback: smp.b))
    }
    /// How bright the vertical rays are at arc length s (0.2...1).
    func rays(_ s: Float, _ layer: Int) -> Float {
      let x = s / sz + Float(layer) * 0.37
      let a = 0.5 + 0.5 * sin(x * 11 + 2.5 * sin(x * 1.7 + ph[6]))
      let b = 0.5 + 0.5 * sin(x * 4.3 + ph[7])
      return 0.2 + 0.8 * pow(a, 2) * (0.55 + 0.45 * b)
    }
    /// Curtain `layer`: its fold offset and drop at arc length s.
    func fold(_ s: Float, _ layer: Int) -> Float {
      let x = s / sz, o = Float(layer) * 2.1
      return sz * (0.45 * sin(x * 1.3 + ph[0] + o) + 0.22 * sin(x * 3.1 + ph[1] - o) + 0.08 * sin(x * 7.3 + ph[2]))
    }
    func drop(_ smp: CraftPath.Sample, _ layer: Int) -> Float {
      let x = smp.s / sz, o = Float(layer) * 1.7
      let k = 2.3 + 0.55 * sin(x * 0.9 + ph[3] + o) + 0.35 * sin(x * 2.3 + ph[4]) + 0.15 * sin(x * 5.9 + ph[5])
      // Bright rays reach further down: a ragged hem.
      return girth(smp) * k * (layer == 0 ? 1 : 1.25) * (0.85 + 0.25 * rays(smp.s, layer))
        * growth(smp.s, reach: sz * 2.5, floor: 0.3)
    }
    let rows = 7
    func curtain(_ smp: CraftPath.Sample, _ k: Int, _ layer: Int) -> Vec3 {
      let v = Float(k) / Float(rows - 1)
      let lift = layer == 0 ? 0 : sz * 0.25
      let out = across(smp) * (fold(smp.s, layer) * (0.7 + 0.5 * v) + (layer == 0 ? 0 : sz * 0.55))
      return smp.p + out + down * (drop(smp, layer) * v - lift)
    }
    func shade(_ k: Int, _ s: Float, _ layer: Int) -> CraftFinish {
      let v = Float(k) / Float(rows - 1)
      var c = v < 0.55 ? Self.mix(top, mid, Self.smooth(0, 0.55, v)) : Self.mix(mid, hem, Self.smooth(0.55, 1, v))
      // The glow carries the brightness (the shader keeps only the hue of a glowing colour): dark gaps between rays.
      let ray = rays(s, layer)
      c *= ray * (0.6 + 0.4 * v)
      if layer == 1 { c = Self.mix(c, top * ray, 0.4) * 0.8 }
      return CraftFinish(c, gloss: 0, glow: (0.15 + 0.85 * ray) * (0.55 + 0.45 * v) * (layer == 1 ? 0.8 : 1))
    }
    let seg = size * 0.5
    for (_, s) in stations(every: seg) {
      let s1 = min(s + seg, path.length)
      for layer in 0 ..< 2 {
        skySweep(s, s1, cols: 8, twoSided: true, { ss in
          let smp = self.path.at(ss)
          return (0 ..< rows).map { curtain(smp, $0, layer) }
        },
                 finish: { k, ss in shade(k, ss, layer) })
      }
    }
    // Loose rays: bright strands hanging past the hem, dim violet ones rising above the top.
    for (i, s) in stations(every: size * 0.13, offset: size * 0.05) {
      let smp = path.at(s)
      let layer = r(i, 1) < 0.7 ? 0 : 1
      let nAcross = across(smp)
      let H = drop(smp, layer)
      let lowRay = r(i, 2) < 0.85
      let v0: Float = lowRay ? 0.35 + 0.4 * r(i, 3) : -0.25 - 0.2 * r(i, 3)
      let v1: Float = lowRay ? 1.02 + 0.25 * r(i, 4) : 0.2 + 0.25 * r(i, 4)
      let w = size * (0.025 + 0.03 * r(i, 5))
      let face = nAcross * (rs(i, 6) > 0 ? 1 : -1) * (size * 0.03)
      let fwd = simd_normalize(simd_cross(nAcross, Self.worldUp))
      let foldOff = nAcross * (fold(s, layer) + (layer == 0 ? 0 : size * 0.55))
      let bright = 0.7 + 0.3 * r(i, 7)
      mesh.sheet(rows: 2, cols: 1, { u, ww in
        let v = v0 + (v1 - v0) * u
        return smp.p + foldOff * (0.7 + 0.5 * max(v, 0)) + face + down * (H * v) + fwd * (w * (ww - 0.5) * (1 - 0.6 * u))
      }, finish: { u, _ in
        let v = v0 + (v1 - v0) * u
        let c = lowRay ? Self.mix(mid, hem, Self.smooth(0.4, 1, v)) : Self.mix(top, Self.tone(top, dh: 0.05, v: 0.6), u)
        return CraftFinish(c * bright, gloss: 0, glow: lowRay ? 1 : 0.7)
      })
    }
  }

  // MARK: Lava flow

  /// A glowing molten core (the ink) under a crust of dark cooling plates with glowing seams between them; the tip
  /// is still bare and molten, and glowing drips hang from the underside.
  func lavaFlow() {
    let base = inkIsNeutral ? SIMD3<Float>(1, 0.42, 0.08) : ink
    let hot = Self.mix(base, SIMD3(1, 0.95, 0.6), 0.55)
    let deep = Self.tone(base, dh: -0.02, s: 1.1, v: 0.7)
    let sz = size
    spineTube(sides: 9, radius: { self.girth($0) * 0.3 }, finish: { smp, a in
      let x = smp.s / sz
      let k = 0.5 + 0.5 * sin(x * 5.3 + a * 12.6 + 1.7 * sin(x * 2.1))
      return CraftFinish(Self.mix(deep, hot, k), gloss: 0.3, glow: 1)
    })
    let basalt = SIMD3<Float>(0.15, 0.12, 0.11)
    let ember = Self.mix(Self.tone(base, v: 0.6), SIMD3(0.45, 0.08, 0.03), 0.4)
    for (i, s) in stations(every: size * 0.2, offset: size * 0.1) {
      let smp = path.at(s)
      let g = girth(smp)
      // Bare near the tip: the crust forms as the lava cools.
      let cool = growth(s, reach: size * 2.5, floor: 0) * 1.15 - 0.15
      guard cool > 0.05 else { continue }
      let up = upish(smp)
      let sideV = simd_cross(smp.t, up)
      let R = g * 0.3
      for j in 0 ..< 3 {
        let key = i * 3 + j
        let th = (Float(j) - 1) * 1.15 + rs(key, 1) * 0.4
        let radial = up * cos(th) + sideV * sin(th)
        let along = smp.t
        let around = simd_cross(radial, along)
        let pr = R * (0.55 + 0.25 * r(key, 2)) * cool
        let c = smp.p + radial * (R * 0.92) + along * (rs(key, 3) * size * 0.05)
        let tint = Self.tone(basalt, v: 0.8 + 0.5 * r(key, 4))
        let ph = r(key, 5) * 6.28
        let spin = rs(key, 6) * 0.5
        let ex = along * cos(spin) + around * sin(spin), ey = around * cos(spin) - along * sin(spin)
        skyBlob(c, ex: ex, ey: ey, ez: radial, rx: pr * (0.9 + 0.4 * r(key, 7)), ry: pr, rz: pr * 0.32, rows: 4, sides: 7,
                bump: { d in 1 + 0.12 * sin(d.x * 4 + d.y * 3 + ph) }) { d in
          // The rim of each plate still glows dull red: the seams.
          let edge = 1 - min(1, abs(d.z) * 2.4)
          return CraftFinish(Self.mix(tint, ember, edge * edge), gloss: 0.15, glow: 0.45 * edge * edge)
        }
      }
    }
    // Drips: glowing threads from the underside, a bead at the end, sometimes a falling drop below.
    for (i, s) in stations(every: size * 0.55, offset: size * 0.3) where r(i, 10) < 0.65 {
      let smp = path.at(s)
      let g = girth(smp)
      let grow = growth(s, reach: size * 1.5, floor: 0.2)
      let down = -Self.worldUp
      let side = simd_cross(smp.t, upish(smp))
      let top = smp.p + down * (g * 0.24) + side * (rs(i, 11) * g * 0.12)
      let L = g * (0.3 + 0.6 * r(i, 12)) * grow
      let wob = side * (rs(i, 13) * L * 0.08)
      let bead = top + down * L + wob
      mesh.tube([top - down * (g * 0.05), top + down * (L * 0.5) + wob * 0.5, bead], radii: [g * 0.11, g * 0.045, g * 0.06],
                sides: 6, caps: false) { k, _ in CraftFinish(Self.mix(deep, hot, Float(k) * 0.4), gloss: 0.3, glow: 1) }
      mesh.sphere(bead + down * (g * 0.05), g * 0.08, axis: down, stretch: 1.4, rows: 4, sides: 7) { _ in
        CraftFinish(hot, gloss: 0.4, glow: 1)
      }
      if r(i, 14) < 0.45 {
        mesh.sphere(bead + down * (g * (0.3 + 0.2 * r(i, 15))), g * 0.05, axis: down, stretch: 1.3, rows: 3, sides: 6) { _ in
          CraftFinish(hot, gloss: 0.4, glow: 1)
        }
      }
    }
  }

  // MARK: Meteor shower

  /// Fireballs streaking along the stroke and falling: a white-hot head, a flared coma, a tapering glowing tail in
  /// the ink fading to smoke, thin ion streaks beside it and sparks shed behind.
  func meteorShower() {
    let base = inkIsNeutral ? SIMD3<Float>(1, 0.55, 0.2) : ink
    let white = Self.mix(SIMD3(1, 0.97, 0.88), base, 0.12)
    let smoke = SIMD3<Float>(0.42, 0.4, 0.42)
    for (i, s) in stations(every: size * 0.55, offset: size * 0.2) {
      let smp = path.at(s)
      let g = girth(smp)
      let grow = growth(s, reach: size * 2, floor: 0.3)
      let up = upish(smp)
      let side = simd_cross(smp.t, up)
      let D = simd_normalize(smp.t + Self.worldUp * (-0.45 + 0.15 * rs(i, 1)) + side * (0.12 * rs(i, 2)))
      let big = r(i, 3)
      let Rh = g * (0.05 + 0.11 * big * big + 0.02 * r(i, 4))
      let head = smp.p + side * (rs(i, 5) * size * 0.85) + up * (rs(i, 6) * size * 0.6) + smp.t * (rs(i, 7) * size * 0.15)
      let L = g * (1.6 + 2.6 * r(i, 8)) * grow * (0.6 + 0.6 * big)
      let tint = vary(base, i, hue: 0.03, sat: 0.1, val: 0.1)
      let (e1, e2) = CraftMesh.basis(D)
      // The tail: a flared coma right behind the head, then a long taper, wavering slightly.
      let n = 9
      var pts: [Vec3] = [], radii: [Float] = []
      for k in 0 ... n {
        let x = Float(k) / Float(n)
        let wav = (e1 * sin(x * 7 + Float(i)) + e2 * cos(x * 5 + Float(i))) * (Rh * 0.25 * x)
        pts.append(head - D * (L * pow(x, 1.15) - Rh * 0.3) + wav)
        let flare: Float = k == 1 ? 1.35 : 1
        radii.append(Rh * (k == 0 ? 0.6 : flare * max(0.05, pow(1 - x, 1.4)) * 1.05))
      }
      mesh.tube(pts, radii: radii, sides: 8, caps: false) { k, _ in
        let x = Float(k) / Float(n)
        var c = x < 0.15 ? Self.mix(white, tint, x / 0.15) : Self.mix(tint, Self.tone(tint, dh: -0.03, v: 0.55), (x - 0.15) / 0.85)
        if x > 0.8 { c = Self.mix(c, smoke, (x - 0.8) * 3) }
        return CraftFinish(c, gloss: 0.2, glow: x > 0.85 ? 0.3 : 1 - 0.4 * x)
      }
      mesh.sphere(head, Rh, axis: D, stretch: 1.25, rows: 5, sides: 8) { d in
        CraftFinish(Self.mix(white, Self.white, max(0, simd_dot(d, D)) * 0.5), gloss: 0.3, glow: 1)
      }
      // Ion streaks beside the tail.
      for k in 0 ..< 2 where r(i * 2 + k, 9) < 0.7 {
        let key = i * 2 + k
        let off = (e1 * cos(Float(k) * 3 + r(key, 10) * 2) + e2 * sin(Float(k) * 3 + r(key, 10) * 2)) * (Rh * 1.3)
        let l = L * (0.4 + 0.4 * r(key, 11))
        let a = head - D * (Rh * 1.5) + off, b = a - D * l + off * 0.6
        mesh.tube([a, (a + b) * 0.5, b], radii: [Rh * 0.12, Rh * 0.08, Rh * 0.02], sides: 4, caps: false) { k, _ in
          CraftFinish(Self.mix(Self.tone(tint, s: 0.6, v: 1.2), tint, Float(k) * 0.5), gloss: 0.1, glow: 0.9)
        }
      }
      // Sparks shed behind, and a few puffs of smoke at the far end.
      for k in 0 ..< 4 {
        let key = i * 4 + k
        let x = 0.15 + 0.6 * r(key, 12)
        let p = head - D * (L * x) + (e1 * rs(key, 13) + e2 * rs(key, 14)) * (Rh * (1.4 + 2 * x))
        mesh.sphere(p, Rh * (0.12 + 0.12 * r(key, 15)), rows: 2, sides: 4) { _ in
          CraftFinish(Self.mix(white, tint, x), gloss: 0.2, glow: 1)
        }
      }
      if big > 0.4 {
        for k in 0 ..< 2 {
          let key = i * 2 + k
          let p = head - D * (L * (0.92 + 0.12 * Float(k))) + (e1 * rs(key, 16) + e2 * rs(key, 17)) * (Rh * 0.4)
          mesh.sphere(p, Rh * (0.45 - 0.12 * Float(k)), rows: 4, sides: 6) { d in
            CraftFinish(Self.tone(smoke, v: 0.9 + 0.2 * d.y), gloss: 0.02, skin: .velvet, amount: 0.5)
          }
        }
      }
    }
  }

  // MARK: Geodes

  /// Rough rocks cracked open: a polished agate rim in bands, a cavity lined with faceted crystals in the ink.
  /// Some lie as two halves, some still whole.
  func geodes() {
    let base = inkIsNeutral ? SIMD3<Float>(0.62, 0.4, 0.86) : ink
    let rocks: [SIMD3<Float>] = [SIMD3(0.42, 0.36, 0.3), SIMD3(0.5, 0.43, 0.36), SIMD3(0.36, 0.33, 0.31), SIMD3(0.55, 0.47, 0.4)]
    for (i, s) in stations(every: size * 0.9, offset: size * 0.3) {
      let smp = path.at(s)
      let (up, fwd, side) = skyGround(smp)
      let g = girth(smp)
      let grow = growth(s, reach: size * 1.5, floor: 0.3)
      let R = g * (0.32 + 0.18 * r(i, 1)) * grow
      let rock = rocks[Int(r(i, 2) * 3.99)]
      let crystal = vary(scheme(i, [0, 0.06, -0.08], fallback: [base, SIMD3(0.45, 0.62, 0.9), SIMD3(0.92, 0.85, 0.95)]),
                         i, hue: 0.03, sat: 0.15, val: 0.12)
      let p0 = smp.p + side * (rs(i, 3) * size * 0.3) + fwd * (rs(i, 4) * size * 0.1)
      let face = Self.rotate(side * (rs(i, 5) > 0 ? 1 : -1), around: up, by: rs(i, 6) * 0.6)
      let tilt = 0.45 + 0.5 * r(i, 7)
      let kind = r(i, 8)
      if kind < 0.2 {
        // Still whole: a lumpy rock with a glimpse of crystal through a crack.
        skyRock(i, at: p0, up: up, fwd: fwd, r: R * 0.8, color: rock)
        continue
      }
      let a = simd_normalize(up * cos(tilt) + face * sin(tilt))
      skyGeodeHalf(i * 2, center: p0 + up * (R * 0.3), axis: a, R: R, rock: rock, crystal: crystal)
      if kind > 0.6 {
        // Its other half, lying a little way off, opened the other way.
        let a2 = simd_normalize(up * cos(tilt * 0.8) - face * sin(tilt * 0.8))
        let p2 = p0 - face * (R * 2.1) + fwd * (rs(i, 9) * R * 0.6)
        skyGeodeHalf(i * 2 + 1, center: p2 + up * (R * 0.3), axis: a2, R: R * 0.95, rock: rock, crystal: crystal)
      }
    }
  }

  /// One half geode: rough outside, banded rim, crystal-lined cavity, opening along `axis`.
  private func skyGeodeHalf(_ key: Int, center c: Vec3, axis a: Vec3, R: Float, rock: SIMD3<Float>, crystal: SIMD3<Float>) {
    // Profile (radius, height) in R: the outer dome, the flat rim (bands), the cavity.
    let prof: [(r: Float, h: Float)] = [
      (0, -0.85), (0.38, -0.79), (0.7, -0.6), (0.9, -0.33), (1, 0), (1, 0),
      (0.93, 0.01), (0.86, 0.01), (0.8, 0.01), (0.8, 0.01),
      (0.77, -0.1), (0.66, -0.34), (0.47, -0.52), (0.22, -0.62), (0, -0.64),
    ]
    let n = prof.count - 1
    let agate = [Self.mix(rock, Self.white, 0.75), Self.mix(crystal, Self.white, 0.55), Self.tone(rock, s: 0.4, v: 1.25)]
    let cavity = Self.tone(crystal, v: 0.45)
    let ph = (r(key, 20) * 6.28, r(key, 21) * 6.28)
    func bump(_ th: Float, _ k: Int) -> Float {
      let outer: Float = k <= 5 ? 1 : 0.5
      return 1 + outer * (0.07 * sin(th * 3 + ph.0) + 0.05 * sin(th * 5 + ph.1)) + (k < 4 ? 0.04 * sin(th * 9 + Float(k) * 2) : 0)
    }
    skyColumn(base: c, axis: a, spin: r(key, 22) * 6.28, sides: 12, rows: n, prof: { w in
      let k = min(Int((w * Float(n)).rounded()), n)
      return (prof[k].r * R, prof[k].h * R)
    }, bump: { th, w in bump(th, Int((w * Float(n)).rounded())) }, finish: { _, w in
      let k = Int((w * Float(n)).rounded())
      switch k {
      case 0 ... 5: return CraftFinish(Self.tone(rock, v: 0.8 + 0.25 * Float(k) / 5), gloss: 0.06)
      case 6 ... 8: return CraftFinish(agate[(k + key) % 3], gloss: 0.7)
      default: return CraftFinish(cavity, gloss: 0.6)
      }
    })
    // Crystals: faceted points rising from the cavity wall towards its middle; quartz-white near the rim.
    let (e1, e2) = CraftMesh.basis(a)
    let hub = c - a * (R * 0.2)
    let count = 24 + Int(r(key, 23) * 8)
    for j in 0 ..< count {
      let q = key * 32 + j
      let th = r(q, 24) * 2 * .pi
      let x = pow(r(q, 25), 0.8)  // 0 at the bottom of the cavity, 1 at the rim
      let pr = (0.12 + 0.62 * x) * R, ph = (-0.62 + 0.55 * x * x) * R
      let radial = e1 * cos(th) + e2 * sin(th)
      let foot = c + radial * pr + a * ph
      let dir = simd_normalize(simd_normalize(hub - foot) + a * 0.5 + radial * (rs(q, 26) * 0.2))
      let cr = R * (0.09 + 0.08 * r(q, 27)) * (1.15 - 0.45 * x)
      let len = cr * (1.5 + 1.3 * r(q, 28))
      let (b1, b2) = CraftMesh.basis(dir)
      let spin = r(q, 29) * 6.28
      let corners = (0 ..< 4).map { m -> Vec3 in
        let ang = spin + Float(m) * .pi / 2
        return foot + (b1 * cos(ang) + b2 * sin(ang)) * cr
      }
      let apex = foot + dir * len
      let quartz = x > 0.85 && r(q, 30) < 0.6
      let col = quartz ? Self.mix(crystal, Self.white, 0.75) : vary(crystal, q, hue: 0.02, sat: 0.12, val: 0.18)
      for m in 0 ..< 4 {
        let a0 = corners[m], a1 = corners[(m + 1) % 4]
        let mid = (a0 + a1 + apex) / 3
        let lit = Self.mix(col, Self.white, 0.12 * Float(m % 2))
        mesh.facet([a0, a1, apex], outward: mid - foot, CraftFinish(lit, gloss: 0.95, glow: 0.08))
      }
    }
  }

  // MARK: Snowflakes

  /// Six-armed snowflakes drifting along the stroke, each its own: stellar dendrites with side branches, broad
  /// sectored plates, or fern-like stars; every flake's six arms alike.
  func snowflakes() {
    let base = inkIsNeutral ? SIMD3<Float>(0.88, 0.94, 1) : Self.mix(Self.white, ink, 0.6)
    for (i, s) in stations(every: size * 0.45, offset: size * 0.2) {
      let smp = path.at(s)
      let g = girth(smp)
      let grow = growth(s, reach: size * 1.5, floor: 0.25)
      let up = upish(smp)
      let side = simd_cross(smp.t, up)
      let L = g * (0.3 + 0.35 * r(i, 1)) * grow
      let c = smp.p + side * (rs(i, 2) * size * 0.6) + up * (rs(i, 3) * size * 0.55) + smp.t * (rs(i, 4) * size * 0.12)
      let nrm = simd_normalize(side * (rs(i, 5) > 0 ? 1 : -1) + up * (rs(i, 6) * 0.7) + smp.t * (rs(i, 7) * 0.7))
      let (b1, b2) = CraftMesh.basis(nrm)
      let spin = r(i, 8) * 6.28
      let col = vary(base, i, hue: 0.03, sat: 0.25, val: 0.06)
      let edge = Self.mix(col, Self.white, 0.6)
      let gap = L * 0.004
      let style = r(i, 9)
      // Branch layout shared by all six arms.
      let nb = style < 0.35 ? 2 : (style < 0.7 ? 3 : 5)
      let bAt = (0 ..< nb).map { b in 0.25 + 0.6 * (Float(b) + 0.3 + 0.4 * r(i, 10 + b)) / Float(nb) }
      let bLen = (0 ..< nb).map { b in (0.22 + 0.25 * r(i, 20 + b)) * (1 - 0.45 * Float(b) / Float(nb)) * (nb == 5 ? 0.7 : 1) }
      let armW: Float = style < 0.35 ? 0.22 : 0.095
      let tipPlate = style < 0.35 || r(i, 30) < 0.3
      func flat(_ x: Float, _ y: Float, _ ax: Vec3, _ ay: Vec3) -> Vec3 { c + ax * (x * L) + ay * (y * L) }
      for k in 0 ..< 6 {
        let ang = spin + Float(k) * .pi / 3
        let ax = b1 * cos(ang) + b2 * sin(ang), ay = b1 * -sin(ang) + b2 * cos(ang)
        let w = armW * 0.5
        let arm = [flat(0.1, w * 0.6, ax, ay), flat(0.85, w, ax, ay), flat(1, 0, ax, ay), flat(0.85, -w, ax, ay),
                   flat(0.1, -w * 0.6, ax, ay), flat(0.05, 0, ax, ay)]
        skyPlate(arm, normal: nrm, gap: gap, CraftFinish(col, gloss: 0.9, glow: 0.4))
        for b in 0 ..< nb {
          let x0 = bAt[b], l = bLen[b]
          for sgn in [Float(-1), 1] {
            let dx = cos(Float.pi / 3) * l, dy = sin(Float.pi / 3) * l * sgn
            let bw: Float = 0.05
            skyPlate([flat(x0, 0, ax, ay), flat(x0 + dx * 0.2 + bw * 0.5, dy * 0.2 + sgn * bw * 0.3, ax, ay),
                      flat(x0 + dx, dy, ax, ay), flat(x0 + dx * 0.2 - bw * 0.3, dy * 0.2 - sgn * bw * 0.2, ax, ay)],
                     normal: nrm, gap: gap, CraftFinish(edge, gloss: 0.9, glow: 0.45))
          }
        }
        if tipPlate {
          let tc: Float = 0.88, tr: Float = 0.1
          let hex = (0 ..< 6).map { m -> Vec3 in
            let a = Float(m) * .pi / 3 + .pi / 6
            return flat(tc + tr * cos(a), tr * sin(a), ax, ay)
          }
          skyPlate(hex, normal: nrm, gap: gap * 2, CraftFinish(edge, gloss: 0.95, glow: 0.3))
        }
      }
      let hub = (0 ..< 6).map { m -> Vec3 in
        let a = spin + Float(m) * .pi / 3 + .pi / 6
        return c + (b1 * cos(a) + b2 * sin(a)) * (L * (style < 0.35 ? 0.32 : 0.17))
      }
      skyPlate(hub, normal: nrm, gap: gap * 2, CraftFinish(edge, gloss: 0.95, glow: 0.5))
    }
  }

  // MARK: Sunbeams

  /// Shafts of light slanting down from the stroke (one sun, so they all slant alike): flat glowing wedges in the
  /// ink that widen as they fall and dim away, overlapping in a fan with gaps between, and dust motes glinting.
  func sunbeams() {
    let base = inkIsNeutral ? SIMD3<Float>(1, 0.88, 0.6) : ink
    let sun = simd_normalize(Vec3(0.38, -1, 0.18))
    for (i, s) in stations(every: size * 0.32, offset: size * 0.1) {
      let smp = path.at(s)
      let g = girth(smp)
      let grow = growth(s, reach: size * 2, floor: 0.25)
      // The beams lie in the plane of the stroke and the sun.
      let along = CraftPath.perpendicular(smp.t, to: sun) ?? CraftMesh.basis(sun).0
      let depth = simd_cross(sun, along)
      let o = smp.p + along * (rs(i, 1) * size * 0.1) + depth * (rs(i, 2) * size * 0.25)
      let L = g * (3 + 2.6 * r(i, 3)) * grow
      let w0 = g * (0.05 + 0.1 * r(i, 4)), w1 = g * (0.3 + 0.55 * r(i, 5))
      let skew = rs(i, 6) * 0.25
      let bright = 0.6 + 0.4 * r(i, 7)
      let tint = vary(base, i, hue: 0.02, sat: 0.2, val: 0.05)
      let topC = Self.mix(tint, Self.white, 0.5) * bright
      let lowC = Self.tone(tint, s: 1.2, v: 0.45) * bright
      mesh.sheet(rows: 4, cols: 1, { u, w in
        let width = w0 + (w1 - w0) * u
        let soft: Float = u > 0.8 ? 1 - (u - 0.8) * 2.5 : 1
        return o + sun * (L * u) + along * ((w - 0.5) * width * soft + skew * L * u * 0.3)
      }, finish: { u, _ in
        CraftFinish(Self.mix(topC, lowC, u), gloss: 0, glow: bright * (1 - 0.65 * u))
      })
      // Dust motes drifting in the light.
      for m in 0 ..< 2 where r(i * 2 + m, 8) < 0.8 {
        let key = i * 2 + m
        let x = 0.15 + 0.75 * r(key, 9)
        let p = o + sun * (L * x) + along * (rs(key, 10) * (w0 + (w1 - w0) * x) * 0.6) + depth * (rs(key, 11) * size * 0.2)
        mesh.sphere(p, size * (0.012 + 0.012 * r(key, 12)), rows: 3, sides: 5) { _ in
          CraftFinish(Self.mix(tint, Self.white, 0.8), gloss: 0.5, glow: 1)
        }
      }
    }
    // The bright edge the light pours from.
    spineTube(sides: 6, radius: { self.girth($0) * 0.035 }, finish: { _, _ in
      CraftFinish(Self.mix(base, Self.white, 0.65), gloss: 0, glow: 1)
    })
  }

  // MARK: Canyon strata

  /// Natural rock bands: sand, rust, cream, deep red, pink, ochre, brown.
  private static let strataColors: [SIMD3<Float>] = [
    SIMD3(0.86, 0.68, 0.45), SIMD3(0.72, 0.36, 0.2), SIMD3(0.93, 0.86, 0.72), SIMD3(0.55, 0.25, 0.16),
    SIMD3(0.85, 0.55, 0.45), SIMD3(0.8, 0.55, 0.25), SIMD3(0.48, 0.32, 0.22),
  ]

  /// The colour of rock band `j` (keyed by band, so a band runs the whole stroke): natural sandstone, about half the
  /// bands in tones of the ink.
  private func skyBand(_ j: Int) -> SIMD3<Float> {
    let nat = Self.strataColors[min(Int(r(j, 140) * Float(Self.strataColors.count)), Self.strataColors.count - 1)]
    guard !inkIsNeutral else { return nat }
    let inked = tone(dh: 0.03 * rs(j, 141), s: 0.75 + 0.45 * r(j, 142), v: 0.7 + 0.45 * r(j, 143))
    return r(j, 144) < 0.45 ? inked : Self.mix(nat, inked, 0.3)
  }

  /// A cliff wall along the ground built of layered bands: hard bands stand as vertical cliffs and jut out as
  /// ledges, soft ones slope back; gullies cut down through them, a talus slope at the foot and fallen blocks.
  /// Pressure raises the wall.
  func canyonStrata() {
    let N = 9
    let thick = (0 ..< N).map { j in 0.4 + 1.0 * r(j, 101) }
    let total = thick.reduce(0, +)
    var cum: [Float] = [0]
    for t in thick { cum.append(cum.last! + t / total) }
    let hard = (0 ..< N).map { j in r(j, 102) }
    let ph = (0 ..< N).map { j in r(j, 103) * 6.28 }
    let g0 = r(0, 109) * 6.28
    let sz = size
    let colors = (0 ..< N).map { skyBand($0 + 7) }
    func H(_ smp: CraftPath.Sample) -> Float { girth(smp) * 2.6 * growth(smp.s, reach: sz * 2, floor: 0.3) }
    func depth(_ j: Int, _ smp: CraftPath.Sample) -> Float {
      let x = smp.s / sz
      let W = girth(smp) * 0.5
      let gully = pow(0.5 + 0.5 * sin(x * 1.9 + g0 + 0.8 * sin(x * 0.7)), 6)
      let wander = 0.09 * sin(x * (0.8 + 0.6 * hard[j]) + ph[j]) + 0.04 * sin(x * 3.1 + ph[j] * 2)
      return W * (1 - 0.3 * Float(j) / Float(N)) * (0.78 + 0.4 * hard[j] + wander) * (1 - 0.3 * gully)
    }
    // The left half of the profile, bottom to top: (x across, h up, band, part) with part 0 face, 1 ledge, 2 talus,
    // 3 top. Corners repeat for hard edges.
    struct P { var x: Float; var h: Float; var band: Int; var part: Int }
    func half(_ smp: CraftPath.Sample) -> [P] {
      let h = H(smp)
      let d = (0 ..< N).map { depth($0, smp) }
      // Soft bands slope back towards their top.
      let topX = (0 ..< N).map { d[$0] * (hard[$0] > 0.5 ? 1 : 0.8) }
      var out: [P] = [P(x: d[0] * 1.5, h: -0.03 * h, band: 0, part: 2), P(x: d[0] * 1.03, h: cum[1] * h * 0.4, band: 0, part: 2),
                      P(x: d[0] * 1.03, h: cum[1] * h * 0.4, band: 0, part: 0)]
      for j in 0 ..< N {
        let h0 = cum[j] * h, h1 = cum[j + 1] * h
        if j > 0 { out.append(P(x: d[j], h: h0, band: j, part: 0)) }
        out.append(P(x: topX[j], h: h1, band: j, part: 0))
        let last = j + 1 == N
        let next = last ? topX[j] * 0.8 : d[j + 1]
        let ledgeBand = !last && next > topX[j] ? j + 1 : j
        out.append(P(x: topX[j], h: h1, band: ledgeBand, part: last ? 3 : 1))
        out.append(P(x: next, h: h1 + (last ? 0.02 * h : 0), band: ledgeBand, part: last ? 3 : 1))
        if last { out.append(P(x: 0, h: h1 + 0.03 * h, band: j, part: 3)) }
      }
      return out
    }
    func profile(_ smp: CraftPath.Sample) -> [P] {
      let l = half(smp)
      return l.map { var q = $0; q.x = -q.x; return q } + l.dropLast().reversed()
    }
    func place(_ smp: CraftPath.Sample, _ q: P) -> Vec3 {
      let (up, _, side) = skyGround(smp)
      return smp.p + side * q.x + up * q.h
    }
    func shade(_ q: P, _ s: Float) -> CraftFinish {
      let x = s / sz
      var c = colors[q.band]
      switch q.part {
      case 1: c = Self.tone(c, s: 0.85, v: 1.1)
      case 2: c = Self.tone(colors[0], s: 0.7, v: 0.8)
      case 3: c = Self.tone(c, s: 0.8, v: 1.12)
      default:
        // Desert varnish: dark streaks running down the faces.
        let streak = pow(0.5 + 0.5 * sin(x * 6.7 + Float(q.band) * 1.3 + 2 * sin(x * 2.1)), 6)
        c = Self.tone(c, v: 1 - 0.25 * streak)
      }
      return CraftFinish(c, gloss: 0.05)
    }
    let seg = size * 0.4
    for (_, s) in stations(every: seg) {
      let s1 = min(s + seg, path.length)
      var cache: [Float: [P]] = [:]
      func at(_ ss: Float) -> [P] {
        if let q = cache[ss] { return q }
        let q = profile(path.at(ss))
        cache[ss] = q
        return q
      }
      skySweep(s, s1, cols: 3, { ss in
        let smp = self.path.at(ss)
        return at(ss).map { place(smp, $0) }
      }, finish: { k, ss in shade(at(ss)[k], ss) })
    }
    // The open ends.
    for (isEnd, s) in [(false, Float(0)), (true, path.length)] where isEnd ? includesEnd : includesStart {
      let smp = path.at(s)
      let l = half(smp)
      mesh.sheet(rows: l.count - 1, cols: 1, { u, w in
        var q = l[min(Int((u * Float(l.count - 1)).rounded()), l.count - 1)]
        q.x *= 1 - 2 * w
        return place(smp, q)
      }, finish: { u, _ in
        let q = l[min(Int((u * Float(l.count - 1)).rounded()), l.count - 1)]
        return CraftFinish(Self.tone(colors[q.band], v: 0.92), gloss: 0.05)
      })
    }
    // Fallen blocks at the foot.
    for (i, s) in stations(every: size * 0.45, offset: size * 0.2) where r(i, 104) < 0.65 {
      let smp = path.at(s)
      let (up, fwd, side) = skyGround(smp)
      let d0 = depth(0, smp)
      let sgn: Float = rs(i, 105) > 0 ? 1 : -1
      let p = smp.p + side * (sgn * d0 * (1.35 + 0.5 * r(i, 106)))
      skyRock(i, at: p, up: up, fwd: fwd, r: girth(smp) * (0.07 + 0.09 * r(i, 107)),
              color: colors[min(Int(r(i, 108) * Float(N)), N - 1)])
    }
  }

  // MARK: Travertine

  /// Stepped mineral terraces (Pamukkale): round pools of turquoise water in the ink, white flowstone rims and
  /// rippled walls, stepping down to either side of the stroke.
  func travertine() {
    let water = inkIsNeutral ? SIMD3<Float>(0.35, 0.82, 0.86) : ink
    let deepW = Self.tone(water, s: 1.15, v: 0.75)
    let stone = SIMD3<Float>(0.97, 0.96, 0.93)
    let cream = SIMD3<Float>(0.9, 0.85, 0.74)
    for (i, s) in stations(every: size * 0.9, offset: size * 0.3) {
      let smp = path.at(s)
      let (up, fwd, side) = skyGround(smp)
      let g = girth(smp)
      let grow = growth(s, reach: size * 1.8, floor: 0.35)
      let step = g * 0.34 * grow
      let tiers = 3
      for t in 0 ..< tiers * 2 - 1 {
        let tier = (t + 1) / 2
        let sgn: Float = t % 2 == 0 ? 1 : -1
        let key = i * 8 + t
        let R = g * (0.42 + 0.12 * r(key, 1)) * (1 + 0.12 * Float(tier)) * grow
        let c = smp.p + side * (sgn * Float(tier) * g * 0.68 * grow + rs(key, 2) * g * 0.06) + fwd * (rs(key, 3) * g * 0.12)
        let h = step * (Float(tiers - tier) + 0.25 * rs(key, 4)) + step * 0.3
        let ph = (r(key, 5) * 6.28, r(key, 6) * 6.28)
        func bump(_ th: Float, _ w: Float) -> Float {
          1 + 0.07 * sin(th * 2 + ph.0) + 0.035 * sin(th * 3 + ph.1) + 0.045 * sin(th * 11 + ph.0) * (1 - w)
        }
        let hw = h - R * 0.05
        // The wall: flaring at the foot, rippled curtains of flowstone, a rounded lip falling in to the water.
        let prof: [(r: Float, h: Float)] = [
          (1.3, 0), (1.18, 0.25), (1.15, 0.45), (1.07, 0.66), (1.06, 0.82), (1.01, 0.96), (0.97, 1.0), (0.93, 0.97),
        ]
        let n = prof.count - 1
        skyColumn(base: c, axis: up, spin: 0, sides: 16, rows: n, prof: { w in
          let k = min(Int((w * Float(n)).rounded()), n)
          return (prof[k].r * R, k == n ? hw : prof[k].h * h)
        }, bump: bump, finish: { _, w in
          let c = Self.mix(cream, stone, Self.smooth(0, 0.8, w))
          return CraftFinish(c, gloss: 0.45, skin: .wet, amount: 0.35)
        })
        // The water, the same outline as the lip, deeper in the middle.
        skyColumn(base: c, axis: up, spin: 0, sides: 16, rows: 2, prof: { w in
          ((1 - w) * 0.93 * R, hw)
        }, bump: { th, _ in bump(th, 1) }, finish: { _, w in
          CraftFinish(Self.mix(Self.mix(water, Self.white, 0.25), deepW, w), gloss: 0.95, skin: .wet, amount: 1)
        })
      }
    }
  }

  // MARK: Frost ferns

  /// Feathery frost crystals growing out from a frosted line: curving stems with spiky pinnae, each pinna spiked
  /// again, sparkling at the tips.
  func frostFerns() {
    let ice = inkIsNeutral ? SIMD3<Float>(0.8, 0.9, 1) : Self.mix(Self.white, ink, 0.65)
    let deepIce = Self.tone(ice, s: 1.8, v: 0.85)
    spineTube(sides: 5, radius: { self.girth($0) * 0.025 }, finish: { _, _ in CraftFinish(deepIce, gloss: 0.9, glow: 0.2) })
    for (i, s) in stations(every: size * 0.3, offset: size * 0.1) {
      let smp = path.at(s)
      let g = girth(smp)
      let grow = growth(s, reach: size * 2, floor: 0.15)
      let L = g * (0.7 + 0.8 * r(i, 1)) * grow
      let th = r(i, 2) * 6.28
      var dir = simd_normalize(around(smp, th) + smp.t * (0.5 * rs(i, 3) + 0.3))
      let plane = simd_normalize(simd_cross(dir, around(smp, th + .pi / 2)))
      let curl = rs(i, 4) * 0.22
      let n = 6
      var p = smp.p + dir * (g * 0.02)
      var stem = [p], dirs = [dir]
      for _ in 0 ..< n {
        p += dir * (L / Float(n))
        stem.append(p)
        dir = Self.rotate(dir, around: plane, by: curl)
        dirs.append(dir)
      }
      mesh.tube(stem, radii: stem.indices.map { L * 0.03 * (1 - 0.8 * Float($0) / Float(n)) }, sides: 3, caps: false) { k, _ in
        CraftFinish(Self.mix(deepIce, ice, Float(k) / Float(n)), gloss: 0.9, glow: 0.15)
      }
      let gap = L * 0.003
      for k in 1 ... n {
        let x = Float(k) / Float(n)
        let lp = L * 0.42 * (1 - 0.75 * x) * (0.85 + 0.3 * r(i * 8 + k, 5))
        for sgn in [Float(-1), 1] {
          let d = Self.rotate(dirs[k], around: plane, by: sgn * 0.95)
          let perp = simd_normalize(simd_cross(plane, d)) * sgn
          let b = stem[k] - dirs[k] * (L / Float(n) * 0.35 * Float(k % 2))
          let tip = b + d * lp
          let w = lp * 0.1
          let col = Self.mix(ice, Self.white, 0.35 * x)
          skyPlate([b - perp * (w * 0.5), b + perp * (w * 0.5), tip], normal: plane, gap: gap,
                   CraftFinish(col, gloss: 0.95, glow: 0.35 + 0.25 * x))
          // Spikes off the pinna, towards the frond's tip.
          for m in 0 ..< 2 {
            let at = b + d * (lp * (0.35 + 0.3 * Float(m)))
            let sd = simd_normalize(d + dirs[k] * 1.2)
            let sl = lp * (0.38 - 0.12 * Float(m))
            let sp = simd_normalize(simd_cross(plane, sd))
            skyPlate([at - sp * (w * 0.3), at + sp * (w * 0.3), at + sd * sl], normal: plane, gap: gap,
                     CraftFinish(Self.mix(col, Self.white, 0.3), gloss: 0.95, glow: 0.5))
          }
        }
      }
      if r(i, 6) < 0.5, let tip = stem.last {
        mesh.sphere(tip + dirs[n] * (L * 0.03), L * 0.035, rows: 2, sides: 4) { _ in CraftFinish(Self.white, gloss: 1, glow: 1) }
      }
    }
  }

  // MARK: Rainbow

  /// Seven bands of colour along the stroke, red on the outside of the arc, glowing softly, with misty clouds where
  /// it begins and ends. A coloured ink tints the bands a little and the clouds a little more.
  func rainbow() {
    let spectrum: [SIMD3<Float>] = [
      SIMD3(0.95, 0.22, 0.24), SIMD3(1, 0.58, 0.18), SIMD3(1, 0.9, 0.28), SIMD3(0.34, 0.82, 0.38),
      SIMD3(0.25, 0.6, 1), SIMD3(0.34, 0.34, 0.86), SIMD3(0.66, 0.38, 0.9),
    ]
    let bands = spectrum.map { inkIsNeutral ? $0 : Self.mix($0, ink, 0.18) }
    let mist = inkIsNeutral ? SIMD3<Float>(0.97, 0.97, 1) : Self.mix(Self.white, ink, 0.15)
    func width(_ smp: CraftPath.Sample) -> Float { girth(smp) * 0.95 }
    // Profile across: each band's two edges repeated, so the colours meet sharply.
    let n = 14
    func edge(_ k: Int) -> (x: Float, band: Int) {
      let band = min(k / 2, 6)
      return (Float(band + k % 2) / 7, band)
    }
    let seg = size * 0.5
    for (_, s) in stations(every: seg) {
      let s1 = min(s + seg, path.length)
      skySweep(s, s1, cols: 5, twoSided: true, { ss in
        let smp = self.path.at(ss)
        let up = self.upish(smp), W = width(smp)
        return (0 ..< n).map { smp.p + up * (W * (0.5 - edge($0).x)) }
      }, finish: { k, _ in CraftFinish(bands[edge(k).band], gloss: 0.3, glow: 0.55) })
    }
    // Misty clouds at both ends.
    for (isEnd, s) in [(false, Float(0)), (true, path.length)] where isEnd ? includesEnd : includesStart {
      let smp = path.at(s)
      let W = width(smp)
      let up = upish(smp)
      let side = simd_cross(smp.t, up)
      for k in 0 ..< 9 {
        let key = (isEnd ? 3000 : 1000) + k
        let R = W * (k == 0 ? 0.6 : 0.28 + 0.25 * r(key, 1))
        let c = smp.p + up * (rs(key, 2) * W * 0.6) + side * (rs(key, 3) * W * 0.6) + smp.t * (rs(key, 4) * W * 0.4)
          - Self.worldUp * (W * 0.1)
        mesh.sphere(c, R, axis: Self.worldUp, stretch: 0.8, rows: 9, sides: 14) { d in
          let lit = 0.78 + 0.22 * d.y
          return CraftFinish(Self.tone(mist, v: lit), gloss: 0.04, skin: .velvet, amount: 0.6)
        }
      }
    }
  }

  // MARK: Hoodoos

  /// Rock spires along the ground, pinched and bulging, banded in sandstone colours (bands at fixed heights, so
  /// neighbours share them), each crowned with a balanced cap stone; rubble at their feet.
  func hoodoos() {
    let main = inkIsNeutral ? SIMD3<Float>(0.86, 0.52, 0.32) : ink
    let bandH = size * 0.16
    let bands = (0 ..< 12).map { j -> SIMD3<Float> in
      let pick = r(j, 150)
      if pick < 0.4 { return vary(main, j, hue: 0.02, sat: 0.1, val: 0.08, k: 3) }
      if pick < 0.6 { return Self.mix(main, SIMD3(0.95, 0.88, 0.76), 0.6) }
      if pick < 0.8 { return Self.tone(main, dh: -0.02, s: 1.15, v: 0.72) }
      return Self.tone(main, dh: 0.03, s: 0.8, v: 1.05)
    }
    let capColors: [SIMD3<Float>] = [SIMD3(0.42, 0.36, 0.32), SIMD3(0.72, 0.66, 0.58), SIMD3(0.55, 0.46, 0.4)]
    for (i, s) in stations(every: size * 0.9, offset: size * 0.4) {
      let smp = path.at(s)
      let (up, fwd, side) = skyGround(smp)
      let g = girth(smp)
      let grow = growth(s, reach: size * 2, floor: 0.2)
      let count = 1 + Int(r(i, 1) * 2.4)
      for m in 0 ..< count {
        let key = i * 4 + m
        let Hh = g * (m == 0 ? 2.2 + 1.2 * r(key, 2) : 1.1 + 1.0 * r(key, 2)) * grow
        let R = Hh * (0.11 + 0.04 * r(key, 3))
        let base = smp.p + side * (m == 0 ? rs(key, 4) * size * 0.15 : rs(key, 4) * size * 0.55)
          + fwd * (m == 0 ? 0 : rs(key, 5) * size * 0.35)
        let lean = simd_normalize(up + (fwd * rs(key, 6) + side * rs(key, 7)) * 0.06)
        let waves = 2.5 + 2 * r(key, 8)
        let wph = r(key, 9) * 6.28
        let neck = 0.86 + 0.06 * r(key, 10)
        let prof: (Float) -> (r: Float, h: Float) = { w in
          var rr = R * (1.25 - 0.45 * w) * (1 + 0.2 * sin(w * .pi * waves + wph))
          rr *= 1 + 0.45 * pow(max(0, 1 - w * 6), 2)  // a flared foot
          rr *= 1 - 0.55 * exp(-pow((w - neck) / 0.07, 2))  // the pinched neck under the cap
          return (w >= 1 ? R * 0.55 : rr, w * Hh)
        }
        let ph = r(key, 11) * 6.28
        skyColumn(base: base, axis: lean, spin: ph, sides: 9, rows: 22, prof: prof, bump: { th, w in
          1 + 0.07 * sin(th * 3 + ph) + 0.05 * sin(th * 5 + w * 9)
        }, finish: { u, w in
          let b = bands[Int(max(0, w * Hh / bandH)) % bands.count]
          return CraftFinish(Self.tone(b, v: 0.92 + 0.12 * sin(u * 6.28 * 3 + w * 20)), gloss: 0.05)
        })
        // The cap stone, a little wider than the column, balanced a touch off-centre.
        let top = base + lean * Hh
        let capR = R * (1.15 + 0.35 * r(key, 12))
        let tilt = simd_normalize(lean + (fwd * rs(key, 13) + side * rs(key, 14)) * 0.15)
        let (cx, cy) = CraftMesh.basis(tilt)
        let capC = capColors[Int(r(key, 15) * 2.99)]
        skyBlob(top + tilt * (capR * 0.2), ex: cx, ey: cy, ez: tilt, rx: capR, ry: capR * (0.8 + 0.2 * r(key, 16)),
                rz: capR * (0.38 + 0.12 * r(key, 17)), rows: 5, sides: 9,
                bump: { d in 1 + 0.1 * sin(d.x * 4 + d.y * 3 + ph) * (1 - abs(d.z) * 0.5) }) { d in
          CraftFinish(Self.tone(capC, v: 0.82 + 0.25 * max(d.z, 0)), gloss: 0.06)
        }
        if m == 0 {
          for q in 0 ..< 2 {
            let rk = key * 2 + q
            let a = r(rk, 18) * 6.28
            let p = base + (fwd * cos(a) + side * sin(a)) * (R * (1.7 + 0.6 * r(rk, 19)))
            skyRock(rk, at: p, up: up, fwd: fwd, r: R * (0.25 + 0.2 * r(rk, 20)), color: bands[Int(r(rk, 21) * 11)])
          }
        }
      }
    }
  }
}
