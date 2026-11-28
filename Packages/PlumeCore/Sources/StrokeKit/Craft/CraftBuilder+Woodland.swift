// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// The Woodland brushes (Forest page): weeping willow, spider web, bramble, shelf fungus, roots, ginkgo, maple keys,
// glowing fungi, bonsai pine, Spanish moss. Hanging things (willow strands, moss, keys, webs) fall in world down;
// the rest grows off the stroke. Skins: translucent leaves, wings and petals, wet dew and berries, velvet moss, fungus
// and pads, glow for the fungi and (faintly) the silk. Same rules as the others: ink is the living colour, every
// element is anchored at an arc length and emitted in its chunk.

import simd
import PlumeMath

extension CraftBuilder {
  private static let wlDown = Vec3(0, -1, 0)

  /// The ground frame at a sample: world up, forward = the stroke flattened, side to its left.
  private func wlFrame(_ smp: CraftPath.Sample) -> (up: Vec3, fwd: Vec3, side: Vec3) {
    let fwd = CraftMesh.horizontal(smp.t, fallback: smp.b)
    return (Self.worldUp, fwd, simd_cross(Self.worldUp, fwd))
  }

  /// Bark: `c` with dark furrows round the twig (`a` runs 0...1 round it), lined up with `ribs` when it has them.
  private func wlBark(_ c: SIMD3<Float>, s: Float, a: Float, furrows: Float = 6, wobble: Float = 1) -> CraftFinish {
    let f = 0.5 + 0.5 * cos(a * 2 * .pi * furrows + sin(s / size * 2.3) * wobble)
    let fleck = Self.smooth(0.8, 1, sin(s / size * 4.1 + a * 17) * sin(a * 9 + s / size * 1.3))
    return CraftFinish(Self.mix(Self.tone(c, v: 0.62 + 0.42 * f), Self.tone(c, s: 0.5, v: 1.35), fleck * 0.5),
                       gloss: 0.07)
  }

  /// A one-sided sheet whose front faces `facing` at its middle (the `w` order is flipped when it does not).
  private func wlSheet(rows: Int, cols: Int, facing: Vec3, _ f: (Float, Float) -> Vec3,
                       finish: (Float, Float) -> CraftFinish) {
    let e: Float = 0.02
    let n = simd_cross(f(0.5 + e, 0.5) - f(0.5 - e, 0.5), f(0.5, 0.5 + e) - f(0.5, 0.5 - e))
    if simd_dot(n, facing) >= 0 {
      mesh.sheet(rows: rows, cols: cols, twoSided: false, f, finish: finish)
    } else {
      mesh.sheet(rows: rows, cols: cols, twoSided: false, { u, w in f(u, 1 - w) }, finish: { u, w in finish(u, 1 - w) })
    }
  }

  /// A lumpy ellipsoid: radii `rx`, `ry`, `rz` along `ex`, `ey`, `ez`, its surface pushed by `bump(dir)` (1 = none).
  /// `finish(dir)` gets the unit direction in the (ex, ey, ez) frame.
  private func wlBlob(_ c: Vec3, ex: Vec3, ey: Vec3, ez: Vec3, rx: Float, ry: Float, rz: Float, rows: Int, sides: Int,
                      bump: (Vec3) -> Float, finish: (Vec3) -> CraftFinish) {
    guard rx > 1e-6, ry > 1e-6, rz > 1e-6, !mesh.isFull else { return }
    var prev: [Int32] = []
    for i in 0 ... rows {
      let phi = Float(i) / Float(rows) * .pi
      var ring: [Int32] = []
      let count = (i == 0 || i == rows) ? 1 : sides + 1
      for j in 0 ..< count {
        let th = Float(j) / Float(sides) * 2 * .pi
        // ey is the pole, so a flattened pad stays smooth on top.
        let d = Vec3(sin(phi) * cos(th), cos(phi), sin(phi) * sin(th))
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

  /// A wandering line from `p`: each of `steps` segments turns by `wander` (seeded by `key`) and is pulled by `pull`.
  private func wlWalk(from p: Vec3, dir: Vec3, length L: Float, steps: Int, pull: Vec3, wander: Float,
                      key: Int) -> [Vec3] {
    var pts = [p]
    var q = p, d = simd_normalize(dir)
    for k in 0 ..< steps {
      let j = Vec3(rs(key * 16 + k, 1), rs(key * 16 + k, 2), rs(key * 16 + k, 3))
      let nd = d + pull + j * wander
      d = simd_length(nd) > 1e-5 ? simd_normalize(nd) : d
      q += d * (L / Float(steps))
      pts.append(q)
    }
    return pts
  }

  /// The point a fraction `t` (0...1) along a polyline (by index) and the direction there.
  private func wlAlong(_ pts: [Vec3], _ t: Float) -> (p: Vec3, d: Vec3) {
    let x = min(max(t, 0), 1) * Float(pts.count - 1)
    let j = min(Int(x), pts.count - 2)
    let f = x - Float(j)
    let d = pts[j + 1] - pts[j]
    return (pts[j] + d * f, simd_length(d) > 1e-9 ? simd_normalize(d) : Vec3(0, -1, 0))
  }

  // MARK: Weeping willow

  func weepingWillow() {
    let barkC = SIMD3<Float>(0.4, 0.34, 0.25)
    let leafC = inkIsNeutral ? SIMD3<Float>(0.56, 0.68, 0.3) : ink
    let silver = SIMD3<Float>(0.76, 0.82, 0.72)
    let boughR: (Float) -> Float = { s in
      max(self.size * 0.03, self.girth(at: s) * 0.075) * self.taper(s, start: self.size * 0.2, end: self.size * 2.5,
                                                                   floor: 0.3)
    }
    spineTube(sides: 7, radius: { boughR($0.s) }, finish: { smp, a in self.wlBark(barkC, s: smp.s, a: a, furrows: 5) })

    // Curtains of thin whips, each hung with narrow leaves, swaying as one along the bough.
    for (i, s) in stations(every: size * 0.25, offset: size * 0.08) {
      let smp = path.at(s)
      let g = girth(smp)
      let grow = growth(s, reach: size * 2.5, floor: 0.12)
      let f = wlFrame(smp)
      let a = rs(i, 1) * 1.5
      let off = -f.up * cos(a) + f.side * sin(a)
      let base = smp.p + off * (boughR(s) * 0.8)
      let L = g * (2.0 + 2.2 * r(i, 2)) * grow
      let sway = f.side * (0.24 * sin(s / size * 0.8 + 1.1) + 0.1 * rs(i, 3)) + f.fwd * (0.14 * rs(i, 4))
      let n = 10
      let pts = (0 ... n).map { k -> Vec3 in
        let t = Float(k) / Float(n)
        // Out from the bough a little, then down, bowing with the sway and a slight S.
        return base + off * (L * 0.07 * sin(min(t * 3, 1) * .pi / 2)) + Self.wlDown * (L * t) + sway * (L * t * t) +
          f.fwd * (L * 0.04 * sin(t * 5 + Float(i)))
      }
      let rr = max(size * 0.005, g * 0.012)
      mesh.tube(pts, radii: pts.indices.map { rr * (1 - 0.6 * Float($0) / Float(n)) }, sides: 3, capStart: false) { k, _ in
        CraftFinish(Self.mix(barkC * 1.2, Self.tone(leafC, s: 0.7, v: 0.8), Float(k) / Float(n)), gloss: 0.25)
      }
      let count = 14 + Int(r(i, 5) * 5)
      for k in 0 ..< count {
        let key = i * 16 + k
        let t = (Float(k) + 0.7) / Float(count)
        let (p, d) = wlAlong(pts, t * 0.97)
        let (e1, e2) = CraftMesh.basis(d)
        let b = Float(k) * 2.4 + r(key, 6)
        let radial = e1 * cos(b) + e2 * sin(b)
        let dir = simd_normalize(d + radial * (0.5 + 0.25 * r(key, 7)))
        let Ll = g * (0.3 + 0.12 * r(key, 8)) * (0.5 + 0.5 * grow) * (1 - 0.4 * t)
        let c = Self.mix(vary(leafC, key, hue: 0.03, sat: 0.15, val: 0.2), tone(dh: 0.03, s: 0.85, v: 1.25), t * t * 0.6)
        leaf(base: p, dir: dir, normal: radial, length: Ll, width: Ll * 0.22, shape: .lance, curl: 0.12, fold: 0.15,
             twist: 0.4 * rs(key, 9), rows: 2, cols: 1,
             finish: { u, _ in CraftFinish(Self.tone(c, v: 0.78 + 0.28 * u), gloss: 0.3, skin: .translucent, amount: 0.7) },
             back: { _, _ in CraftFinish(Self.mix(c, silver, 0.45), gloss: 0.15, skin: .translucent, amount: 0.7) })
      }
    }
  }

  // MARK: Spider web

  func spiderWeb() {
    let silk = inkIsNeutral ? SIMD3<Float>(0.93, 0.95, 0.99) : Self.mix(ink, Self.white, 0.3)
    let sr = max(size * 0.007, 1e-4)
    let silkF = CraftFinish(silk, gloss: 0.7, glow: 0.22)
    let dewC = Self.mix(silk, SIMD3(0.82, 0.92, 1), 0.5)
    // The bridge line everything hangs from.
    spineTube(sides: 3, radius: { _ in sr * 1.3 }, finish: { _, _ in silkF })

    for (i, s) in stations(every: size * 2.1, offset: size * 0.9) {
      let smp = path.at(s)
      let g = girth(smp)
      let grow = growth(s, reach: size * 3, floor: 0)
      guard grow > 0.05 else { continue }
      let f = wlFrame(smp)
      let R = g * (0.8 + 0.25 * r(i, 1))
      // The web hangs below the line in a plane along the stroke, tilted a little.
      let tilt = rs(i, 2) * 0.35
      let ex = f.fwd
      let ey = simd_normalize(f.up * cos(tilt) + f.side * sin(tilt))
      let nrm = simd_cross(ex, ey)
      let c = smp.p - ey * (R * 1.15)
      let N = 14 + Int(r(i, 3) * 5)
      var dirs: [Vec3] = [], ext: [Float] = []
      for k in 0 ..< N {
        let a = (Float(k) + 0.3 * rs(i * 32 + k, 4)) / Float(N) * 2 * .pi
        dirs.append(ex * cos(a) + ey * sin(a))
        ext.append(R * (0.84 + 0.2 * r(i * 32 + k, 5)))
      }
      // Spokes and the frame round them: the web is laid out first.
      let frame = (0 ..< N).map { c + dirs[$0] * ext[$0] }
      for k in 0 ..< N {
        mesh.rod(c, frame[k], r0: sr, r1: sr, sides: 3, caps: false, silkF)
      }
      mesh.tube(frame, radii: [sr * 1.2], sides: 3, closed: true) { _, _ in silkF }
      // Moorings: the top of the frame up to the line, and two long guys out to the sides.
      for k in 0 ..< N where simd_dot(dirs[k], ey) > 0.75 {
        let at = path.at(s + simd_dot(dirs[k], ex) * R * 1.2).p
        mesh.rod(frame[k], at, r0: sr, r1: sr, sides: 3, caps: false, silkF)
      }
      for sgn in [Float(-1), 1] {
        let k = (0 ..< N).max { simd_dot(dirs[$0], ex) * sgn < simd_dot(dirs[$1], ex) * sgn } ?? 0
        let at = path.at(s + sgn * R * 1.7).p
        mesh.rod(frame[k], at, r0: sr, r1: sr, sides: 3, caps: false, silkF)
      }
      // The hub: a tight little spiral.
      let hub = (0 ... N * 2).map { j -> Vec3 in
        let k = j % N
        return c + dirs[k] * (ext[k] * (0.04 + 0.1 * Float(j) / Float(N * 2)))
      }
      mesh.tube(hub, radii: [sr * 0.9], sides: 3) { _, _ in silkF }
      // The capture spiral, laid from the outside in as the web is spun (straight between spokes, as real ones are).
      let turns = Float(7) + 2 * r(i, 6)
      let total = Int(Float(N) * turns * grow)
      guard total >= 2 else { continue }
      let spiral = (0 ..< total).map { j -> Vec3 in
        let k = j % N
        let frac = Float(j) / (Float(N) * turns)
        return c + dirs[k] * (ext[k] * (0.92 - 0.66 * frac))
      }
      mesh.tube(spiral, radii: [sr * 0.85], sides: 3) { _, _ in silkF }
      // Dew strung along the threads.
      for j in 0 ..< total - 1 where r(i * 1024 + j, 7) > 0.84 {
        let t = 0.25 + 0.5 * r(i * 1024 + j, 8)
        let q = spiral[j] + (spiral[j + 1] - spiral[j]) * t
        let br = sr * (2.2 + 2.2 * r(i * 1024 + j, 9))
        mesh.sphere(q, br, axis: Self.worldUp, stretch: 1.1, rows: 3, sides: 6) { _ in
          CraftFinish(dewC, gloss: 0.95, glow: 0.12, skin: .wet, amount: 1)
        }
      }
      for k in 0 ..< N where r(i * 32 + k, 10) > 0.6 {
        let q = c + dirs[k] * (ext[k] * (0.3 + 0.6 * r(i * 32 + k, 11)))
        mesh.sphere(q, sr * (2 + 2 * r(i * 32 + k, 12)), rows: 3, sides: 6) { _ in
          CraftFinish(dewC, gloss: 0.95, glow: 0.12, skin: .wet, amount: 1)
        }
      }
      // The spider, head down at the hub, on some webs.
      if r(i, 13) > 0.45, grow > 0.8 { wlSpider(at: c + nrm * (R * 0.015), up: ey, across: ex, face: nrm, scale: R, key: i) }
    }
  }

  /// An orb weaver: a striped, cross-marked abdomen above a small head, eight jointed legs out on the web.
  private func wlSpider(at c: Vec3, up ey: Vec3, across ex: Vec3, face nrm: Vec3, scale R: Float, key: Int) {
    let bodyC = Self.mix(SIMD3<Float>(0.36, 0.2, 0.08), SIMD3(0.5, 0.36, 0.14), r(key, 20))
    let cream = SIMD3<Float>(0.92, 0.86, 0.7)
    let ab = R * 0.11
    let abC = c + ey * (ab * 1.0) + nrm * (ab * 0.6)
    mesh.sphere(abC, ab, axis: ey, stretch: 1.25, rows: 6, sides: 10) { d in
      // A pale cross on the back, chevrons down the sides.
      let back = simd_dot(d, nrm)
      let x = simd_dot(d, ex), y = simd_dot(d, ey)
      let cross = back > 0.3 && (abs(x) < 0.09 || abs(y - 0.15) < 0.09) ? 1 : Float(0)
      let chevron = Self.smooth(0.6, 0.9, sin((y + abs(x) * 0.8) * 14))
      let c = Self.mix(Self.mix(bodyC * 0.7, bodyC * 1.2, chevron), cream, cross)
      return CraftFinish(c, gloss: 0.3, skin: .velvet, amount: 0.4)
    }
    let headC = c - ey * (ab * 0.6) + nrm * (ab * 0.45)
    mesh.sphere(headC, ab * 0.55, axis: ey, stretch: 1.15, rows: 4, sides: 8) { _ in
      CraftFinish(bodyC * 0.6, gloss: 0.5)
    }
    let legL = R * 0.3
    let angles: [Float] = [0.3, 0.85, 1.75, 2.45]
    for side in [Float(-1), 1] {
      for (l, a) in angles.enumerated() {
        let k = key * 16 + l * 2 + (side > 0 ? 1 : 0)
        let out = -ey * cos(a + 0.1 * rs(k, 21)) + ex * (side * sin(a + 0.1 * rs(k, 21)))
        let L = legL * (l == 2 ? 0.75 : 1)
        let hip = headC + out * (ab * 0.3)
        let knee = hip + out * (L * 0.45) + nrm * (L * 0.4)
        let foot = c + out * (L * 1.05) + nrm * (R * 0.005)
        mesh.tube([hip, knee, foot], radii: [R * 0.009, R * 0.007, R * 0.004], sides: 3, capStart: false) { j, _ in
          CraftFinish(j == 1 ? cream * 0.8 : bodyC * 0.55, gloss: 0.4)
        }
      }
    }
  }

  // MARK: Bramble

  func bramble() {
    let caneC = SIMD3<Float>(0.46, 0.2, 0.24), caneG = SIMD3<Float>(0.38, 0.46, 0.2)
    let ripeC = inkIsNeutral ? SIMD3<Float>(0.14, 0.05, 0.14) : ink
    let leafG = SIMD3<Float>(0.15, 0.3, 0.1)
    let caneR: (Float) -> Float = { s in
      max(self.size * 0.03, self.girth(at: s) * 0.075) * self.taper(s, start: self.size * 0.2, end: self.size * 1.6,
                                                                   floor: 0.35)
    }
    spineTube(sides: 7, radius: { caneR($0.s) }, finish: { smp, a in
      // Green under a purple-red flush, with a faint waxy bloom.
      let flush = 0.55 + 0.35 * sin(smp.s / self.size * 1.3 + a * 6.28)
      return CraftFinish(Self.mix(caneG, caneC, flush), gloss: 0.4)
    })

    // Hooked thorns all round the cane.
    for (i, s) in stations(every: size * 0.15, offset: size * 0.04) {
      let smp = path.at(s)
      let cr = caneR(s)
      let grow = growth(s, reach: size * 1.2, floor: 0.3)
      let out = around(smp, Float(i) * 2.39996 + r(i, 1) * 0.6)
      let h = cr * (0.9 + 0.6 * r(i, 2)) * grow
      let base = smp.p + out * (cr * 0.85)
      mesh.tube([base, base + out * (h * 0.55) - smp.t * (h * 0.08), base + out * h - smp.t * (h * 0.5)],
                radii: [cr * 0.34, cr * 0.15, cr * 0.02], sides: 3, caps: false) { k, _ in
        CraftFinish(Self.mix(caneC * 1.1, SIMD3(0.86, 0.74, 0.58), Float(k) / 2), gloss: 0.45)
      }
    }

    // Leaves of three serrated leaflets on a prickly stalk, alternating.
    for (i, s) in stations(every: size * 0.7, offset: size * 0.35, endMargin: size * 0.2) {
      let smp = path.at(s)
      let g = girth(smp)
      let grow = growth(s, reach: size * 2, floor: 0.2)
      let sgn: Float = i % 2 == 0 ? 1 : -1
      let up = upish(smp)
      let side = simd_cross(smp.t, up)
      let out = simd_normalize(side * sgn + smp.t * 0.5 + up * (0.35 + 0.2 * rs(i, 1)))
      let P1 = smp.p + out * (g * 0.32 * grow)
      mesh.tube([smp.p, smp.p + out * (g * 0.16 * grow) + up * (g * 0.03), P1],
                radii: [caneR(s) * 0.35, caneR(s) * 0.25, caneR(s) * 0.2], sides: 4, capStart: false) { _, _ in
        CraftFinish(Self.mix(caneG, caneC, 0.5), gloss: 0.3)
      }
      let autumn = r(i, 2) > 0.85
      // Three leaflets, or five on the stronger leaves.
      let turns: [Float] = r(i, 6) > 0.5 ? [0, 0.95, -0.95, 1.9, -1.9] : [0, 1.15, -1.15]
      for (k, turn) in turns.enumerated() {
        let key = i * 8 + k
        let dir = simd_normalize(Self.rotate(out, around: up, by: turn) + up * 0.08)
        let L = g * (k == 0 ? 0.62 : (k < 3 ? 0.52 : 0.4)) * (0.85 + 0.25 * r(key, 3)) * grow
        let c = autumn ? Self.mix(SIMD3(0.32, 0.07, 0.12), SIMD3(0.46, 0.14, 0.08), r(key, 4))
          : vary(leafG, key, hue: 0.02, sat: 0.12, val: 0.18)
        let vein = Self.tone(c, s: 0.7, v: 1.25)
        let normal = CraftPath.perpendicular(up + side * (0.25 * rs(key, 5)), to: dir) ?? up
        leaf(base: P1 + dir * (g * 0.03), dir: dir, normal: normal, length: L, width: L * 0.62, shape: .serrated,
             curl: -0.12, fold: 0.28, twist: 0.25 * rs(key, 6), rows: 8, cols: 2,
             finish: { u, x in
               let v = Self.leafVeins(u, x, oak: false)
               return CraftFinish(Self.tone(Self.mix(c, vein, v * 0.45), v: 0.75 + 0.15 * u), gloss: 0.35,
                                  skin: .translucent, amount: 0.5)
             },
             back: { _, _ in CraftFinish(Self.tone(c, s: 0.75, v: 1.25), gloss: 0.1, skin: .translucent, amount: 0.5) })
      }
    }

    // Fruit trusses (and now and then flowers) hanging on the other side.
    for (i, s) in stations(every: size * 1.0, offset: size * 0.6, endMargin: size * 0.25) {
      let smp = path.at(s)
      let g = girth(smp)
      let grow = growth(s, reach: size * 2.5, floor: 0.2)
      let sgn: Float = i % 2 == 0 ? -1 : 1
      let up = upish(smp)
      let side = simd_cross(smp.t, up)
      let J = smp.p + simd_normalize(side * sgn * 0.6 + Self.wlDown + smp.t * 0.2) * (g * 0.32 * grow)
      mesh.tube([smp.p, smp.p + side * (sgn * g * 0.12) + up * (g * 0.02), J],
                radii: [caneR(s) * 0.3, caneR(s) * 0.22, caneR(s) * 0.18], sides: 4, capStart: false) { _, _ in
        CraftFinish(caneG, gloss: 0.3)
      }
      if r(i, 3) > 0.72 {
        let face = simd_normalize(side * sgn + up * 0.7 + smp.t * 0.2)
        wlBrambleFlower(at: J, face: face, radius: g * 0.22 * grow, key: i)
        continue
      }
      let count = 1 + Int(r(i, 4) * 2.6)
      for b in 0 ..< count {
        let key = i * 4 + b
        let ang = Float(b) * 2.3 + r(key, 5) * 1.2
        let spread = simd_normalize(Self.wlDown * 1.2 + (side * cos(ang) + smp.t * sin(ang)) * (count > 1 ? 0.8 : 0.2))
        let A = J + spread * (g * 0.14)
        mesh.rod(J, A, r0: caneR(s) * 0.16, r1: caneR(s) * 0.13, sides: 3, caps: false, CraftFinish(caneG, gloss: 0.3))
        let br = g * (0.13 + 0.04 * r(key, 6)) * (0.4 + 0.6 * grow)
        // Ripening at its own pace: green, red, then the ink's deep glossy black.
        let stage = min(1, r(key, 7) * 1.5) * (0.3 + 0.7 * grow)
        let c: SIMD3<Float> = stage > 0.6 ? ripeC
          : (stage > 0.32 ? SIMD3(0.72, 0.12, 0.14) : SIMD3(0.55, 0.66, 0.26))
        let axis = simd_normalize(spread * 0.4 + Self.wlDown)
        wlBerry(A + axis * (br * 1.05), axis: axis, radius: br, color: c, key: key)
      }
    }
  }

  /// A blackberry: a core packed with glossy drupelets, green sepals turned back at the stalk.
  private func wlBerry(_ c: Vec3, axis: Vec3, radius R: Float, color: SIMD3<Float>, key: Int) {
    mesh.sphere(c, R * 0.78, axis: axis, stretch: 1.12, rows: 4, sides: 7) { _ in CraftFinish(color * 0.55, gloss: 0.4) }
    let (e1, e2) = CraftMesh.basis(axis)
    let rows: [(phi: Float, n: Int)] = [(0.75, 5), (1.4, 6), (2.05, 6), (2.7, 3)]
    for (ri, row) in rows.enumerated() {
      for k in 0 ..< row.n {
        let j = key * 64 + ri * 8 + k
        let th = (Float(k) + (ri % 2 == 0 ? 0 : 0.5)) / Float(row.n) * 2 * .pi + r(key, 30)
        let radial = e1 * cos(th) + e2 * sin(th)
        let dir = -axis * cos(row.phi) * 1.12 + radial * sin(row.phi)
        let dc = Self.tone(color, v: 0.8 + 0.4 * r(j, 31))
        mesh.sphere(c + dir * (R * 0.82), R * (0.33 + 0.05 * r(j, 32)), axis: dir, rows: 3, sides: 5) { _ in
          CraftFinish(dc, gloss: 0.85, skin: .wet, amount: 0.9)
        }
      }
    }
    let top = c - axis * (R * 1.0)
    for k in 0 ..< 5 {
      let th = Float(k) / 5 * 2 * .pi + r(key, 33)
      let radial = e1 * cos(th) + e2 * sin(th)
      let dir = simd_normalize(radial - axis * 0.5)
      leaf(base: top, dir: dir, normal: -axis, length: R * 0.8, width: R * 0.35, shape: .lance, curl: -0.2, fold: 0.1,
           rows: 2, cols: 1, finish: { _, _ in CraftFinish(SIMD3(0.4, 0.5, 0.22), gloss: 0.2) },
           back: { _, _ in CraftFinish(SIMD3(0.5, 0.56, 0.32), gloss: 0.1) })
    }
  }

  /// A bramble flower: five crinkled white petals (a pink blush at the base) round a green boss and stamens.
  private func wlBrambleFlower(at c: Vec3, face: Vec3, radius R: Float, key: Int) {
    guard R > 1e-5 else { return }
    let (e1, e2) = CraftMesh.basis(face)
    let white = SIMD3<Float>(0.97, 0.95, 0.93), blush = SIMD3<Float>(0.95, 0.75, 0.82)
    for k in 0 ..< 5 {
      let th = Float(k) / 5 * 2 * .pi + r(key, 40)
      let radial = e1 * cos(th) + e2 * sin(th)
      let dir = simd_normalize(radial + face * 0.15)
      leaf(base: c + radial * (R * 0.12), dir: dir, normal: face, length: R, width: R * 0.85, shape: .petal,
           curl: 0.1, fold: 0.05, ruffle: 0.35, twist: 0.2 * rs(key * 8 + k, 41), rows: 3, cols: 3,
           finish: { u, _ in CraftFinish(Self.mix(blush, white, Self.smooth(0, 0.4, u)), gloss: 0.25,
                                         skin: .translucent, amount: 0.9) },
           back: { _, _ in CraftFinish(white * 0.92, gloss: 0.2, skin: .translucent, amount: 0.9) })
    }
    mesh.sphere(c + face * (R * 0.06), R * 0.2, axis: face, stretch: 0.7, rows: 4, sides: 7) { _ in
      CraftFinish(SIMD3(0.62, 0.7, 0.32), gloss: 0.3)
    }
    for k in 0 ..< 12 {
      let th = Float(k) / 12 * 2 * .pi + r(key, 42)
      let radial = e1 * cos(th) + e2 * sin(th)
      let a = c + radial * (R * 0.18) + face * (R * 0.05)
      let b = a + simd_normalize(radial * 0.7 + face) * (R * 0.32)
      mesh.rod(a, b, r0: R * 0.015, r1: R * 0.012, sides: 3, caps: false, CraftFinish(SIMD3(0.95, 0.93, 0.85), gloss: 0.2))
      mesh.sphere(b, R * 0.04, rows: 2, sides: 4) { _ in CraftFinish(SIMD3(0.95, 0.85, 0.5), gloss: 0.2) }
    }
  }

  // MARK: Shelf fungus

  func shelfFungus() {
    let barkC = SIMD3<Float>(0.34, 0.27, 0.21)
    let fallback: [SIMD3<Float>] = [SIMD3(0.62, 0.42, 0.26), SIMD3(0.55, 0.5, 0.42), SIMD3(0.72, 0.5, 0.22)]
    let barkR: (Float) -> Float = { s in
      max(self.size * 0.06, self.girth(at: s) * 0.3) * self.taper(s, start: self.size * 0.15, end: self.size * 0.6,
                                                                  floor: 0.45)
    }
    spineTube(sides: 18, ribs: 9, ribDepth: 0.16, radius: { barkR($0.s) }, finish: { smp, a in
      self.wlBark(barkC, s: smp.s, a: a, furrows: 9, wobble: 0)
    })

    // Tiers of half-moon brackets, alternating sides, each banded like a tree's rings.
    for (i, s) in stations(every: size * 0.7, offset: size * 0.3, endMargin: size * 0.1) {
      let smp = path.at(s)
      let g = girth(smp)
      let grow = growth(s, reach: size * 2.5, floor: 0.15)
      let f = wlFrame(smp)
      let sgn: Float = (i % 2 == 0 ? 1 : -1) * (r(i, 1) > 0.85 ? -1 : 1)
      let o = Self.rotate(f.side * sgn, around: f.up, by: rs(i, 2) * 0.45)
      let oOut = CraftPath.perpendicular(o, to: smp.t) ?? o
      let base0 = smp.p + oOut * (barkR(s) * 0.55)
      let tiers = 2 + Int(r(i, 3) * 2.6)
      let c = inkIsNeutral ? fallback[Int(r(i, 4) * 2.99)] : vary(ink, i, hue: 0.03, sat: 0.15, val: 0.15)
      for k in 0 ..< tiers {
        let key = i * 8 + k
        let R = g * (0.5 + 0.2 * r(key, 5)) * (1 - 0.15 * Float(k)) * grow
        let shift = f.fwd * (g * 0.18 * rs(key, 6))
        let base = base0 + f.up * (g * (0.24 - 0.17 * Float(k))) + shift
        let oo = Self.rotate(o, around: f.up, by: 0.25 * rs(key, 7))
        wlBracket(base: base, out: oo, up: f.up, radius: R, color: vary(c, key, hue: 0.015, sat: 0.08, val: 0.1, k: 1),
                  bark: barkR(s), along: smp.t, key: key)
      }
    }
  }

  /// One bracket: a half-moon shelf out from the bark, thickest at the wood and thin at the rim, its top banded in
  /// rings that end in a cream growing edge, its underside a pale pore surface. Its back tucks into the bark.
  private func wlBracket(base: Vec3, out o: Vec3, up: Vec3, radius R: Float, color c: SIMD3<Float>, bark: Float,
                         along t: Vec3, key: Int) {
    guard R > 1e-5 else { return }
    let across = simd_cross(up, o)
    let H = R * (0.12 + 0.08 * r(key, 10)), Hb = R * 0.06
    let wob = r(key, 11) * 6.28
    let droop = 0.06 + 0.1 * r(key, 12)
    let bands = 6 + 4 * r(key, 13)
    let cream = SIMD3<Float>(0.94, 0.9, 0.78), pore = SIMD3<Float>(0.84, 0.78, 0.64)
    let dark = Self.tone(c, s: 1.1, v: 0.38), mid = Self.tone(c, dh: -0.02, s: 0.85, v: 0.66)
    let grey = Self.mix(Self.tone(c, s: 0.4, v: 0.75), SIMD3(0.55, 0.53, 0.5), 0.4)
    let back: Float = 0
    let root = base - o * (bark * 0.3)
    // The straight back edge wraps round the bark (fully on an upright trunk, not at all along a log).
    let bend = (1 - pow(simd_dot(across, t), 2)) / max(bark, 1e-4)
    let wide: Float = 1.2
    func point(_ u: Float, _ w: Float, top: Bool) -> Vec3 {
      let th = (u - 0.5) * .pi
      let ext = 1 + 0.06 * sin(th * 7 + wob)
      let p = back + (1 - back) * w
      let pc = max(p, 0)
      let edge = pow(max(cos(th), 0), 0.5)
      let z = (top ? H * (1 - pow(pc, 1.6)) : -Hb * (1 - pc * pc)) * edge
      let sideways = R * wide * sin(th) * p * ext
      let wrap = min(sideways * sideways * bend * 0.5, bark)
      let radial = o * (R * cos(th) * p * ext - wrap) + across * sideways
      // Drooping a little towards the rim, which waves.
      return root + radial + up * (z - R * droop * pc * pc + R * 0.035 * pc * pc * sin(th * 9 + wob))
    }
    wlSheet(rows: 10, cols: 14, facing: up, { u, w in point(u, w, top: true) }) { u, w in
      let p = max(back + (1 - back) * w, 0)
      let th = (u - 0.5) * .pi
      let x = p * bands + 0.35 * sin(th * 5 + wob)
      let zone = ((Int(x.rounded(.down)) % 4) + 4) % 4
      var col = [dark, c, mid, grey][zone]
      // A thin pale line between bands, and the cream growing edge.
      let line = Self.smooth(0.85, 1, x - x.rounded(.down))
      col = Self.mix(col, Self.mix(col, cream, 0.5), line)
      col = Self.mix(col, cream, Self.smooth(0.9, 1, p))
      return CraftFinish(col, gloss: 0.14, skin: .velvet, amount: 0.4)
    }
    wlSheet(rows: 10, cols: 3, facing: -up, { u, w in point(u, w, top: false) }) { _, w in
      CraftFinish(Self.tone(pore, v: 0.75 + 0.25 * w), gloss: 0.05, skin: .velvet, amount: 0.2)
    }
  }

  // MARK: Roots

  func roots() {
    let rootC = inkIsNeutral ? SIMD3<Float>(0.46, 0.34, 0.24) : ink
    let tipC = SIMD3<Float>(0.9, 0.84, 0.7)
    let soil = SIMD3<Float>(0.3, 0.22, 0.15)
    let mainR: (Float) -> Float = { s in
      let gnarl = 1 + 0.12 * sin(s / self.size * 3.1) + 0.08 * sin(s / self.size * 7.3 + 1)
      return max(self.size * 0.04, self.girth(at: s) * 0.13) * gnarl *
        self.taper(s, start: self.size * 0.3, end: self.size * 1.5, floor: 0.25)
    }
    spineTube(sides: 10, ribs: 5, ribDepth: 0.14, radius: { mainR($0.s) }, finish: { smp, a in
      self.wlBark(rootC, s: smp.s, a: a, furrows: 5, wobble: 0)
    })

    // Side roots branch off and dig down, forking, tapering to pale tips fringed with root hairs.
    for (i, s) in stations(every: size * 0.32, offset: size * 0.15) {
      let smp = path.at(s)
      let g = girth(smp)
      let grow = growth(s, reach: size * 2.2, floor: 0.1)
      let f = wlFrame(smp)
      let sgn: Float = r(i, 1) > 0.5 ? 1 : -1
      let out = simd_normalize(f.side * (sgn * (0.5 + 0.5 * r(i, 2))) + Self.wlDown * (0.4 + 0.5 * r(i, 3)) +
                               smp.t * (0.35 * rs(i, 4)))
      let mr = mainR(s)
      let L = g * (1.3 + 1.9 * r(i, 5)) * grow
      let pts = wlWalk(from: smp.p + out * (mr * 0.5), dir: out, length: L, steps: 10, pull: Self.wlDown * 0.3,
                       wander: 0.5, key: i)
      let r0 = mr * (0.45 + 0.2 * r(i, 6))
      wlRoot(pts, r0: r0, color: rootC, tip: tipC, key: i)
      if r(i, 7) > 0.35 {
        let j = 3 + Int(r(i, 8) * 3.9)
        let d = simd_normalize(pts[j + 1] - pts[j])
        let fork = simd_normalize(Self.rotate(d, around: Self.worldUp, by: 0.9 * (r(i, 9) > 0.5 ? 1 : -1)) +
                                  f.side * (0.3 * rs(i, 10)))
        let sub = wlWalk(from: pts[j], dir: fork, length: L * 0.5, steps: 5, pull: Self.wlDown * 0.25, wander: 0.4,
                         key: i + 50_000)
        wlRoot(sub, r0: r0 * (1 - Float(j) / 11) * 0.65, color: rootC, tip: tipC, key: i + 50_000)
      }
      // Crumbs of earth still clinging to the root.
      if r(i, 11) > 0.55 {
        for k in 0 ..< 3 {
          let key = i * 4 + k
          let p = smp.p + f.up * (mr * 0.75) + around(smp, rs(key, 12) * 2.2) * (mr * 0.35) +
            smp.t * (mr * 1.2 * rs(key, 14))
          let d = simd_normalize(Vec3(rs(key, 15), 1, rs(key, 16)))
          mesh.sphere(p, mr * (0.22 + 0.2 * r(key, 13)), axis: d, stretch: 0.7, rows: 3, sides: 5) { n in
            CraftFinish(Self.tone(soil, v: 0.7 + 0.5 * max(n.y, 0)), gloss: 0.03, skin: .velvet, amount: 0.7)
          }
        }
      }
    }
  }

  /// One root along `pts`: bark-coloured, tapering from `r0`, its last stretch pale and fringed with root hairs.
  private func wlRoot(_ pts: [Vec3], r0: Float, color: SIMD3<Float>, tip: SIMD3<Float>, key: Int) {
    let n = pts.count - 1
    guard n >= 1, r0 > 1e-6 else { return }
    mesh.tube(pts, radii: pts.indices.map { r0 * pow(1 - 0.9 * Float($0) / Float(n), 1.2) }, sides: 5,
              capStart: false) { k, a in
      let t = Float(k) / Float(n)
      let bark = Self.tone(color, v: 0.75 + 0.3 * (0.5 + 0.5 * sin(a * 2 * .pi * 3 + Float(k))))
      return CraftFinish(Self.mix(bark, tip, Self.smooth(0.7, 1, t) * 0.8), gloss: 0.1)
    }
    let hairs = 7
    for h in 0 ..< hairs {
      let j = key * 16 + h
      let t = 0.5 + 0.45 * r(j, 1)
      let (p, d) = wlAlong(pts, t)
      let (e1, e2) = CraftMesh.basis(d)
      let a = r(j, 2) * 6.28
      let dir = simd_normalize(e1 * cos(a) + e2 * sin(a) + d * 0.3)
      let rad = r0 * pow(1 - 0.9 * t, 1.2)
      let len = r0 * (1.2 + 1.2 * r(j, 3))
      let bend = Self.wlDown * (len * 0.25)
      mesh.tube([p + dir * rad * 0.5, p + dir * (len * 0.5) + bend * 0.3, p + dir * len + bend], radii: [r0 * 0.07, r0 * 0.05, r0 * 0.02],
                sides: 3, caps: false) { _, _ in CraftFinish(tip, gloss: 0.15) }
    }
  }

  // MARK: Ginkgo

  func ginkgo() {
    let barkC = SIMD3<Float>(0.48, 0.42, 0.36)
    let gold = inkIsNeutral ? SIMD3<Float>(0.96, 0.78, 0.2) : ink
    let green = SIMD3<Float>(0.5, 0.64, 0.22)
    let twigR: (Float) -> Float = { s in
      max(self.size * 0.025, self.girth(at: s) * 0.06) * self.taper(s, start: self.size * 0.2, end: self.size * 1.5,
                                                                   floor: 0.4)
    }
    spineTube(sides: 7, radius: { twigR($0.s) }, finish: { smp, a in self.wlBark(barkC, s: smp.s, a: a, furrows: 4) })

    // Stubby spurs, each with a whorl of fans on long stalks.
    for (i, s) in stations(every: size * 0.6, offset: size * 0.25, endMargin: size * 0.1) {
      let smp = path.at(s)
      let g = girth(smp)
      let grow = growth(s, reach: size * 2.2, floor: 0.2)
      let up = upish(smp)
      let out = simd_normalize(around(smp, Float(i) * 2.39996 + rs(i, 1) * 0.4) + up * 0.9)
      let tr = twigR(s)
      let sl = g * (0.1 + 0.06 * r(i, 2))
      let spurTop = smp.p + out * (tr * 0.6 + sl)
      mesh.tube([smp.p + out * (tr * 0.4), smp.p + out * (tr * 0.6 + sl * 0.5), spurTop],
                radii: [tr * 0.75, tr * 0.65, tr * 0.6], sides: 6, capStart: false) { k, _ in
        CraftFinish(Self.tone(barkC, v: k == 1 ? 0.75 : 0.95), gloss: 0.1)
      }
      let n = 3 + Int(r(i, 3) * 2.99)
      let (e1, e2) = CraftMesh.basis(out)
      for k in 0 ..< n {
        let key = i * 8 + k
        let b = Float(k) / Float(n) * 2 * .pi + r(key, 4) * 0.8
        let radial = e1 * cos(b) + e2 * sin(b)
        let pd = simd_normalize(out * 0.55 + radial * 0.85)
        let lp = g * (0.26 + 0.12 * r(key, 5)) * (0.5 + 0.5 * grow)
        let tip = spurTop + pd * lp + Self.wlDown * (lp * 0.12)
        mesh.tube([spurTop, spurTop + pd * (lp * 0.5), tip], radii: [g * 0.012, g * 0.01, g * 0.009], sides: 3,
                  caps: false) { _, _ in CraftFinish(Self.mix(green, gold, 0.4) * 0.8, gloss: 0.2) }
        let bd = simd_normalize(pd + Self.wlDown * 0.3)
        let face = CraftPath.perpendicular(Self.worldUp + radial * 0.4 + Vec3(rs(key, 6), 0, rs(key, 7)) * 0.3, to: bd)
          ?? CraftMesh.basis(bd).0
        let c = vary(gold, key, hue: 0.02, sat: 0.1, val: 0.12)
        let greenAmt: Float = r(key, 8) > 0.6 ? 0.3 + 0.5 * r(key, 9) : 0
        wlFan(base: tip, dir: bd, normal: face, length: g * (0.36 + 0.14 * r(key, 10)) * grow, key: key, color: c,
              green: green, greenAmt: greenAmt * (0.6 + 0.4 * (1 - grow)))
      }
    }
    // Now and then a leaf already let go, drifting down below.
    for (i, s) in stations(every: size * 1.7, offset: size * 1.2, endMargin: size * 0.5) where r(i, 20) > 0.4 {
      let smp = path.at(s)
      let g = girth(smp)
      let grow = growth(s, reach: size * 3, floor: 0)
      guard grow > 0.5 else { continue }
      let f = wlFrame(smp)
      let p = smp.p + Self.wlDown * (g * (0.9 + 0.9 * r(i, 21))) + f.side * (g * 0.7 * rs(i, 22))
      let d = simd_normalize(Vec3(rs(i, 23), rs(i, 24) - 0.3, rs(i, 25)) + Vec3(0.01, 0, 0))
      let face = CraftPath.perpendicular(Vec3(rs(i, 26), 1, rs(i, 27)), to: d) ?? CraftMesh.basis(d).0
      wlFan(base: p, dir: d, normal: face, length: g * 0.42 * grow, key: 9_000 + i,
            color: vary(gold, 9_000 + i, hue: 0.03, val: 0.12), green: green, greenAmt: 0)
    }
  }

  /// A ginkgo fan: a wedge of fine parallel veins opening from the stalk, its rim wavy and (often) cleft in two.
  private func wlFan(base: Vec3, dir: Vec3, normal: Vec3, length L: Float, key: Int, color c: SIMD3<Float>,
                     green: SIMD3<Float>, greenAmt: Float) {
    guard L > 1e-5, simd_length(dir) > 1e-6 else { return }
    let d = simd_normalize(dir)
    let nrm = CraftPath.perpendicular(normal, to: d) ?? CraftMesh.basis(d).0
    let side = simd_cross(d, nrm)
    let span: Float = 0.9 + 0.25 * r(key, 30)
    let notch: Float = r(key, 31) > 0.45 ? 0.2 : 0.05
    let cup = 0.1 + 0.12 * r(key, 32)
    let ph = r(key, 33) * 6.28
    let droop = -0.08 + 0.16 * rs(key, 34)
    func reach(_ th: Float) -> Float {
      (1 - notch * exp(-pow(th / 0.16, 2))) * (1 + 0.03 * sin(th * 13 + ph)) * (1 - 0.15 * pow(th / span, 4))
    }
    let rim = Self.tone(c, dh: -0.02, s: 1.05, v: 0.82)
    let bright = Self.tone(c, s: 0.85, v: 1.2)
    let cols = 12
    mesh.sheet(rows: 4, cols: cols, { u, w in
      let th = (2 * w - 1) * span
      let rr = L * u * reach(th)
      let lift = cup * L * u * pow(th / span, 2) + droop * L * u * u
      return base + (d * cos(th) + side * sin(th)) * rr + nrm * lift
    }, finish: { u, w in
      // The fine fan of veins: every other radial line a shade darker.
      let vein: Float = Int((w * Float(cols)).rounded()) % 2 == 1 ? 1 : 0
      var col = Self.mix(bright, c, Self.smooth(0, 0.7, u))
      col = Self.mix(col, green, greenAmt * (1 - u * 0.7))
      col = Self.mix(col, Self.tone(col, v: 0.85), vein * Self.smooth(0.15, 0.5, u) * 0.6)
      col = Self.mix(col, rim, Self.smooth(0.88, 1, u) * 0.6)
      return CraftFinish(col, gloss: 0.28, skin: .translucent, amount: 0.9)
    }, back: { u, _ in
      CraftFinish(Self.tone(Self.mix(c, green, greenAmt * (1 - u)), s: 0.8, v: 0.95), gloss: 0.15, skin: .translucent,
                  amount: 0.9)
    })
  }

  // MARK: Maple keys

  func mapleKeys() {
    let barkC = SIMD3<Float>(0.44, 0.33, 0.27)
    let keyC = inkIsNeutral ? SIMD3<Float>(0.8, 0.62, 0.4) : ink
    let twigR: (Float) -> Float = { s in
      max(self.size * 0.025, self.girth(at: s) * 0.055) * self.taper(s, start: self.size * 0.2, end: self.size * 1.5,
                                                                    floor: 0.4)
    }
    spineTube(sides: 7, radius: { twigR($0.s) }, finish: { smp, a in self.wlBark(barkC, s: smp.s, a: a, furrows: 4) })

    // Bunches of paired keys hanging under the twig.
    for (i, s) in stations(every: size * 0.55, offset: size * 0.2, endMargin: size * 0.15) {
      let smp = path.at(s)
      let g = girth(smp)
      let grow = growth(s, reach: size * 2.2, floor: 0.2)
      let f = wlFrame(smp)
      let pairs = r(i, 1) > 0.55 ? 2 : 1
      for k in 0 ..< pairs {
        let key = i * 4 + k
        let hang = simd_normalize(Self.wlDown + f.side * (0.45 * rs(key, 2)) + f.fwd * (0.35 * rs(key, 3)))
        let J = smp.p + hang * (g * (0.3 + 0.2 * r(key, 4)) * (0.5 + 0.5 * grow))
        mesh.tube([smp.p, smp.p + hang * (g * 0.1) + f.fwd * (g * 0.02 * rs(key, 5)), J],
                  radii: [twigR(s) * 0.3, twigR(s) * 0.22, twigR(s) * 0.2], sides: 3, capStart: false) { _, _ in
          CraftFinish(Self.mix(barkC, keyC, 0.5) * 0.8, gloss: 0.3)
        }
        let psi = r(key, 6) * 6.28
        let across = f.fwd * cos(psi) + f.side * sin(psi)
        let h = 0.55 + 0.35 * r(key, 7)
        let L = g * (0.75 + 0.2 * r(key, 8)) * grow
        let plane = simd_normalize(simd_cross(across, hang))
        let c = vary(keyC, key, hue: 0.025, sat: 0.12, val: 0.15)
        for sgn in [Float(-1), 1] {
          let wd = simd_normalize(hang * cos(h) + across * (sgn * sin(h)))
          let normal = simd_normalize(plane + across * (0.3 * sgn))
          wlSamara(at: J + wd * (L * 0.06), dir: wd, normal: normal, length: L, key: key * 2 + (sgn > 0 ? 1 : 0), color: c)
        }
      }
    }
    // Single keys spun loose and falling: the wing near level, the seed below, a faint swirl where the tip has been.
    for (i, s) in stations(every: size * 1.1, offset: size * 0.75, endMargin: size * 0.3) where r(i, 20) > 0.3 {
      let smp = path.at(s)
      let g = girth(smp)
      let grow = growth(s, reach: size * 3, floor: 0)
      guard grow > 0.4 else { continue }
      let f = wlFrame(smp)
      let p = smp.p + Self.wlDown * (g * (0.9 + 1.1 * r(i, 21))) + f.side * (g * 0.9 * rs(i, 22)) -
        f.fwd * (g * 0.5 * r(i, 23))
      let az = r(i, 24) * 6.28
      let horiz = f.fwd * cos(az) + f.side * sin(az)
      let wd = simd_normalize(horiz + Self.worldUp * (0.3 + 0.2 * r(i, 25)))
      let tangential = simd_cross(Self.worldUp, horiz)
      let normal = CraftPath.perpendicular(Self.worldUp + tangential * 0.5, to: wd) ?? Self.worldUp
      let L = g * (0.8 + 0.15 * r(i, 26)) * grow
      let c = vary(keyC, 7_000 + i, hue: 0.03, sat: 0.1, val: 0.15)
      wlSamara(at: p, dir: wd, normal: normal, length: L, key: 7_000 + i, color: c)
      // Two faint arcs behind the spinning wing.
      for (q, frac) in [(Float(0.95), Float(1.6)), (0.6, 1.1)] {
        let rad = L * q
        let n = 10
        let arc = (0 ... n).map { k -> Vec3 in
          let a = -Float(k) / Float(n) * frac
          let dd = Self.rotate(wd, around: Self.worldUp, by: a)
          return p + dd * rad + Self.worldUp * (L * 0.04 * Float(k) / Float(n))
        }
        let ar = L * 0.012
        mesh.tube(arc, radii: arc.indices.map { ar * (1 - 0.9 * Float($0) / Float(n)) }, sides: 3) { k, _ in
          CraftFinish(Self.mix(c, Self.white, 0.35 + 0.4 * Float(k) / Float(n)), gloss: 0.1, skin: .translucent,
                      amount: 1)
        }
      }
    }
  }

  /// A samara: a ridged seed and its veined wing (leading edge straight and thick, trailing edge swelling to a
  /// rounded tip), lit through like a leaf.
  private func wlSamara(at p: Vec3, dir: Vec3, normal: Vec3, length L: Float, key: Int, color c: SIMD3<Float>) {
    guard L > 1e-5 else { return }
    let d = simd_normalize(dir)
    let nrm = CraftPath.perpendicular(normal, to: d) ?? CraftMesh.basis(d).0
    let side0 = simd_cross(d, nrm)
    let W = L * (0.34 + 0.06 * r(key, 40))
    let nr = W * 0.3
    let seedC = Self.tone(c, dh: -0.025, s: 1.15, v: 0.58)
    mesh.sphere(p + d * (nr * 0.7), nr, axis: d, stretch: 1.3, rows: 5, sides: 8) { dd in
      let ridge = 0.5 + 0.5 * cos(simd_dot(dd, side0) * 7)
      return CraftFinish(Self.tone(seedC, v: 0.9 + 0.2 * ridge), gloss: 0.35)
    }
    let twist = 0.35 * rs(key, 41)
    let sweep = 0.35 + 0.2 * r(key, 42)
    let tipC = Self.tone(c, s: 0.75, v: 1.12)
    // The wing at (u along, w across from the leading edge): a narrow neck at the seed, broad and rounded at the tip,
    // the whole blade swept back like a scimitar, cambered, twisting a little.
    func wing(_ u: Float, _ w: Float) -> Vec3 {
      // A neck at the seed swelling to a broad, round-ended blade.
      let width = u < 0.6 ? W * (0.3 + 0.7 * Self.smooth(0, 0.6, u)) : W * max(1 - pow((u - 0.6) / 0.4, 2), 0).squareRoot()
      let a = twist * u
      let side = side0 * cos(a) + nrm * sin(a), n2 = nrm * cos(a) - side0 * sin(a)
      return p + d * (nr * 1.1 + u * L) + side * (width * w - W * sweep * u * u) +
        n2 * (W * 0.1 * sin(.pi * w) * (1 - 0.5 * u))
    }
    mesh.sheet(rows: 8, cols: 3, wing, finish: { u, w in
      let k = u * 6 - w * 2.4
      let vein = exp(-pow((k - k.rounded()) / 0.09, 2)) * Self.smooth(0.1, 0.3, w)
      var col = Self.mix(seedC, c, Self.smooth(0.05, 0.35, u))
      col = Self.mix(col, tipC, Self.smooth(0.5, 1, w) * 0.5)
      col = Self.mix(col, Self.tone(col, v: 0.62), vein * 0.6)
      return CraftFinish(col, gloss: 0.22, skin: .translucent, amount: 0.9)
    }, back: { u, w in
      CraftFinish(Self.tone(Self.mix(seedC, c, Self.smooth(0.05, 0.35, u)), s: 0.85, v: 1.0 + 0.1 * w), gloss: 0.15,
                  skin: .translucent, amount: 0.9)
    })
    // The thick leading edge.
    let edge = (0 ... 6).map { wing(Float($0) / 6 * 0.97, 0) }
    mesh.tube(edge, radii: edge.indices.map { W * 0.04 * (1 - 0.7 * Float($0) / 6) }, sides: 3, capStart: false) { _, _ in
      CraftFinish(Self.tone(seedC, v: 1.1), gloss: 0.3)
    }
  }

  // MARK: Glowing fungi

  func glowingFungi() {
    let barkC = SIMD3<Float>(0.24, 0.18, 0.14)
    let mossC = SIMD3<Float>(0.24, 0.36, 0.12)
    let glowC = inkIsNeutral ? SIMD3<Float>(0.58, 1, 0.46) : ink
    let logR: (Float) -> Float = { s in
      max(self.size * 0.06, self.girth(at: s) * 0.19) * self.taper(s, start: self.size * 0.12, end: self.size * 0.5,
                                                                  floor: 0.55)
    }
    spineTube(sides: 14, ribs: 7, ribDepth: 0.12, radius: { logR($0.s) }, finish: { smp, a in
      // Bark, mossed over on top in soft patches.
      let dir = smp.n * cos(a * 2 * .pi) + smp.b * sin(a * 2 * .pi)
      let patch = sin(smp.s / self.size * 2.3 + a * 12) * 0.25 + sin(smp.s / self.size * 0.9) * 0.15
      let m = Self.smooth(0.35, 0.75, simd_dot(dir, Self.worldUp) + patch) *
        Self.smooth(-0.6, 0.2, sin(smp.s / self.size * 1.1 + 0.5) + 0.5 * sin(a * 6.28 + smp.s / self.size * 3))
      let ridge = 0.5 + 0.5 * cos(a * 2 * .pi * 7)
      let bark = Self.tone(barkC, v: 0.7 + 0.4 * ridge)
      return CraftFinish(Self.mix(bark, Self.tone(mossC, v: 0.8 + 0.3 * ridge), m), gloss: 0.06, skin: .velvet,
                         amount: 0.15 + 0.7 * m)
    })

    // Moss cushions along the top.
    for (i, s) in stations(every: size * 0.22, offset: size * 0.05) {
      let smp = path.at(s)
      let g = girth(smp)
      let grow = growth(s, reach: size * 1.2, floor: 0.4)
      let up = upish(smp)
      let a = rs(i, 1) * 1.2
      let out = simd_normalize(up * cos(a) + simd_cross(smp.t, up) * sin(a))
      let rad = g * (0.07 + 0.05 * r(i, 2)) * grow
      let c = vary(mossC, i, hue: 0.02, sat: 0.1, val: 0.2)
      mesh.sphere(smp.p + out * (logR(s) * 0.95), rad, axis: out, stretch: 0.5, rows: 4, sides: 8) { d in
        CraftFinish(Self.tone(c, v: 0.7 + 0.5 * max(simd_dot(d, out), 0)), gloss: 0.05, skin: .velvet, amount: 0.85)
      }
    }

    // Clusters of glowing bonnets: slender stems, bell caps, gills shining underneath.
    for (i, s) in stations(every: size * 0.9, offset: size * 0.35, endMargin: size * 0.1) {
      let smp = path.at(s)
      let g = girth(smp)
      let grow = growth(s, reach: size * 2.2, floor: 0.15)
      let up = upish(smp)
      let side = simd_cross(smp.t, up)
      let a = rs(i, 1) * 1.1
      let out = simd_normalize(up * cos(a) + side * sin(a))
      let lr = logR(s)
      let count = 3 + Int(r(i, 2) * 3.9)
      let c0 = vary(glowC, i, hue: 0.04, sat: 0.1, val: 0.1)
      for m in 0 ..< count {
        let key = i * 8 + m
        let spread = smp.t * (g * 0.32 * rs(key, 3)) + simd_cross(smp.t, out) * (g * 0.2 * rs(key, 4))
        let base = smp.p + out * (lr * 0.85) + spread
        let big = m == 0 ? 1 : 0.45 + 0.5 * r(key, 5)
        let h = g * (0.42 + 0.35 * r(key, 6)) * big * grow
        guard h > size * 0.02 else { continue }
        let lean = simd_normalize(Self.worldUp * 1.2 + out * 0.6 + simd_normalize(spread + smp.t * 1e-4) * 0.5 +
                                  Vec3(rs(key, 7), 0, rs(key, 8)) * 0.25)
        let top = base + simd_normalize(out + lean) * (h * 0.35) + lean * (h * 0.65)
        let mid = base + out * (h * 0.25) + lean * (h * 0.3)
        let sr = h * 0.045 + size * 0.004
        let cr = h * (0.3 + 0.12 * r(key, 9))
        let c = vary(c0, key, hue: 0.02, sat: 0.05, val: 0.08, k: 1)
        mesh.tube([base - out * (sr * 2), mid, top], radii: [sr * 1.5, sr * 1.05, sr], sides: 6, caps: false) { k, _ in
          let t = Float(k) / 2
          return CraftFinish(Self.mix(Self.tone(c, s: 0.5, v: 0.5), Self.tone(c, s: 0.6, v: 1.05), t), gloss: 0.3,
                             glow: 0.2 + 0.35 * t)
        }
        wlGlowCap(at: top, axis: simd_normalize(top - mid + lean * (h * 0.3)), stem: sr, radius: cr, color: c, key: key)
      }
      // Tiny pins coming up beside them.
      for k in 0 ..< 3 where r(i * 4 + k, 12) > 0.4 {
        let key = i * 4 + k
        let p = smp.p + out * (lr * 0.95) + smp.t * (g * 0.4 * rs(key, 13)) + side * (g * 0.15 * rs(key, 14))
        let pr = g * 0.025 * (0.6 + 0.6 * r(key, 15)) * grow
        mesh.sphere(p + out * pr, pr, axis: out, stretch: 1.5, rows: 3, sides: 5) { _ in
          CraftFinish(Self.tone(c0, s: 0.7, v: 0.95), gloss: 0.3, glow: 0.6)
        }
      }
      // Spores drifting up, glowing.
      for k in 0 ..< 4 where r(i * 4 + k, 16) > 0.35 && grow > 0.5 {
        let key = i * 4 + k
        let p = smp.p + out * lr + Self.worldUp * (g * (0.5 + 0.9 * r(key, 17))) + smp.t * (g * 0.6 * rs(key, 18)) +
          side * (g * 0.4 * rs(key, 19))
        mesh.sphere(p, size * (0.008 + 0.008 * r(key, 20)), rows: 3, sides: 4) { _ in
          CraftFinish(Self.mix(c0, Self.white, 0.3), gloss: 0.2, glow: 1)
        }
      }
    }
  }

  /// A glowing bonnet: a bell cap (darker at the crown, brightest at the rim) over a ring of gills that shine.
  private func wlGlowCap(at top: Vec3, axis: Vec3, stem sr: Float, radius cr: Float, color c: SIMD3<Float>, key: Int) {
    guard cr > 1e-5 else { return }
    let apex = cr * (0.55 + 0.4 * r(key, 30))
    let rimH = -cr * (0.12 + 0.1 * r(key, 31))
    let profile: [(r: Float, h: Float)] = [(cr * 0.97, rimH), (cr, rimH * 0.2), (cr * 0.88, apex * 0.38),
                                           (cr * 0.62, apex * 0.72), (cr * 0.3, apex * 0.94), (cr * 0.02, apex)]
    let crown = Self.tone(c, dh: -0.06, s: 1.0, v: 0.5)
    mesh.lathe(base: top, axis: axis, profile: profile, sides: 10, phase: r(key, 32) * 6.28) { j in
      let t = Float(j) / Float(profile.count - 1)
      return CraftFinish(Self.mix(Self.tone(c, s: 1.05, v: 0.95), crown, t * t), gloss: 0.45, glow: 0.6 - 0.35 * t,
                         skin: .velvet, amount: 0.3)
    }
    let (e1, e2) = CraftMesh.basis(axis)
    let ridges = 10
    let inner = sr * 1.1, outer = cr * 0.95
    let innerH = apex * 0.3
    wlSheet(rows: 3, cols: ridges * 2, facing: -axis, { u, w in
      let a = w * 2 * .pi
      let rr = inner + (outer - inner) * u
      let fold = (Int((w * Float(ridges * 2)).rounded()) % 2 == 1) ? Float(1) : 0
      let h = innerH + (rimH * 0.9 - innerH) * u - fold * cr * 0.12 * sin(.pi * u)
      return top + (e1 * cos(a) + e2 * sin(a)) * rr + axis * h
    }) { u, w in
      let fold = (Int((w * Float(ridges * 2)).rounded()) % 2 == 1) ? Float(1) : 0
      return CraftFinish(Self.mix(Self.tone(c, s: 1.0, v: 0.8), Self.tone(c, s: 0.75, v: 1.1), fold), gloss: 0.2,
                         glow: 0.6 + 0.35 * fold)
    }
  }

  // MARK: Bonsai pine

  func bonsai() {
    let barkC = SIMD3<Float>(0.4, 0.25, 0.18)
    let shari = SIMD3<Float>(0.82, 0.8, 0.74)
    let needleC = inkIsNeutral ? SIMD3<Float>(0.24, 0.42, 0.2) : ink
    let trunkR: (Float) -> Float = { s in
      let base = 0.38 + 0.62 * exp(-s / (self.size * 4))
      let knot = 1 + 0.08 * sin(s / self.size * 2.7) + 0.05 * sin(s / self.size * 6.1)
      return max(self.size * 0.04, self.girth(at: s) * 0.26 * base * knot) *
        self.taper(s, start: 0, end: self.size * 1.2, floor: 0.45)
    }
    spineTube(sides: 12, radius: { trunkR($0.s) }, finish: { smp, a in
      // Plated bark in twisting stripes, with a twisting band of silver deadwood on the old lower trunk.
      let tw = a + smp.s / (self.size * 4.5)
      let plate = 0.5 + 0.5 * sin(tw * 2 * .pi * 5 + sin(smp.s / self.size * 5) * 0.8)
      let bark = Self.tone(barkC, v: 0.55 + 0.6 * plate)
      let q = tw - tw.rounded(.down)
      let band = Self.smooth(0, 0.03, q) * (1 - Self.smooth(0.13, 0.17, q)) *
        (1 - Self.smooth(self.size * 3, self.size * 6, smp.s))
      let grain = 0.85 + 0.15 * sin(tw * 2 * .pi * 22)
      return CraftFinish(Self.mix(bark, shari * grain, band), gloss: 0.08 + 0.25 * band)
    })

    // Root flare at the base.
    if includesStart {
      let s0 = path.at(0)
      let r0 = trunkR(0)
      let f = wlFrame(s0)
      for k in 0 ..< 6 {
        let a = Float(k) / 6 * 2 * .pi + r(k, 1) * 0.5
        let d = f.fwd * cos(a) + f.side * sin(a)
        let L = r0 * (1.9 + 0.8 * r(k, 2))
        // Buttresses: born inside the trunk, swelling out over the soil and tapering away.
        mesh.tube([s0.p + Self.worldUp * (r0 * 1.4), s0.p + d * (r0 * 0.6) + Self.worldUp * (r0 * 0.35),
                   s0.p + d * (r0 * 1.2) - Self.worldUp * (r0 * 0.1), s0.p + d * L - Self.worldUp * (r0 * 0.3)],
                  radii: [r0 * 0.5, r0 * 0.48, r0 * 0.3, r0 * 0.07], sides: 8, capStart: false) { j, a in
          self.wlBark(barkC, s: Float(j) * self.size, a: a, furrows: 3)
        }
      }
    }

    // Horizontal branches, each ending in a cloud pad of needles.
    for (i, s) in stations(every: size * 1.0, offset: size * 1.3, endMargin: size * 0.4) {
      let smp = path.at(s)
      let g = girth(smp)
      let grow = growth(s, reach: size * 3, floor: 0.15)
      let f = wlFrame(smp)
      let sgn: Float = i % 2 == 0 ? 1 : -1
      let out = Self.rotate(f.side * sgn, around: f.up, by: rs(i, 1) * 0.6 + (i % 4 >= 2 ? 0.5 * sgn : 0))
      let tr = trunkR(s)
      let L = g * (0.9 + 0.6 * r(i, 2)) * grow
      let p0 = smp.p + out * (tr * 0.5)
      let pts = [p0, p0 + out * (L * 0.35) - f.up * (L * 0.08) + f.fwd * (L * 0.08 * rs(i, 3)),
                 p0 + out * (L * 0.7) - f.up * (L * 0.04) + f.fwd * (L * 0.1 * rs(i, 4)),
                 p0 + out * L + f.up * (L * 0.08)]
      mesh.tube(pts, radii: [tr * 0.42, tr * 0.28, tr * 0.2, tr * 0.14], sides: 6, capStart: false) { k, a in
        self.wlBark(barkC, s: Float(k) * self.size * 0.7, a: a, furrows: 3)
      }
      let pr = g * (0.5 + 0.2 * r(i, 5)) * grow
      wlPad(at: pts[3] + f.up * (pr * 0.12), radius: pr, along: out, key: i, color: needleC)
      if r(i, 6) > 0.45 {
        let off = Self.rotate(out, around: f.up, by: 1.2 * (r(i, 7) > 0.5 ? 1 : -1))
        wlPad(at: pts[2] + off * (pr * 0.4) - f.up * (pr * 0.05), radius: pr * 0.6, along: off, key: i + 40_000,
              color: needleC)
      }
    }
    guard includesEnd else { return }
    let end = path.at(path.length)
    let g = girth(end)
    let pr = g * 0.65 * growth(path.length, reach: size * 3, floor: 0.4)
    wlPad(at: end.p + Self.worldUp * (pr * 0.1), radius: pr, along: wlFrame(end).fwd, key: 99_999, color: needleC,
          dome: 1.5)
  }

  /// A foliage pad: a cloud of lumpy, flattened tufts (paler on top, shaded under), bristling with needles.
  private func wlPad(at c: Vec3, radius pr: Float, along: Vec3, key: Int, color: SIMD3<Float>, dome: Float = 1) {
    guard pr > 1e-5 else { return }
    let up = Self.worldUp
    let o = CraftMesh.horizontal(along, fallback: Vec3(1, 0, 0))
    let a2 = simd_cross(up, o)
    let base = vary(color, key, hue: 0.02, sat: 0.1, val: 0.12)
    let fresh = Self.tone(base, dh: 0.04, s: 0.85, v: 1.45)
    let blobs = 6
    for k in 0 ... blobs {
      let j = key * 8 + k
      let ang = Float(k) / Float(blobs) * 2 * .pi + r(j, 1) * 0.7
      let rad: Float = k == blobs ? 0 : pr * (0.45 + 0.2 * r(j, 2))
      let p = c + (o * (cos(ang) * 1.25) + a2 * sin(ang)) * rad + up * (k == blobs ? pr * 0.18 * dome : pr * 0.05 * rs(j, 3))
      let br = pr * (k == blobs ? 0.55 : 0.4 + 0.12 * r(j, 4))
      let ph = r(j, 5) * 6.28
      wlBlob(p, ex: o, ey: up, ez: a2, rx: br, ry: br * 0.5 * (k == blobs ? dome : 1), rz: br, rows: 4, sides: 9,
             bump: { d in 1 + 0.12 * sin(d.x * 7 + ph) * sin(d.z * 7 + ph * 2) + 0.08 * max(d.y, 0) * sin(d.x * 15 + d.z * 13 + ph) }) { d in
        let top = max(d.y, 0)
        let col = Self.mix(Self.tone(base, v: 0.2 + 0.45 * (d.y * 0.5 + 0.5)), fresh, top * top * 0.2)
        return CraftFinish(col, gloss: 0.1, skin: .velvet, amount: 0.8)
      }
    }
    // Needle tufts over the top and round the rim.
    for k in 0 ..< 22 {
      let j = key * 32 + k
      let ang = r(j, 6) * 6.28
      let rr = pr * (0.2 + 0.85 * r(j, 7).squareRoot())
      let radial = o * (cos(ang) * 1.2) + a2 * sin(ang)
      let p = c + radial * rr + up * (pr * 0.2 * (1 - rr / pr) * dome + pr * 0.04)
      let d = simd_normalize(up * 0.8 + radial * (0.4 + 0.8 * rr / pr) + Vec3(rs(j, 8), 0, rs(j, 9)) * 0.25)
      let L = pr * (0.22 + 0.12 * r(j, 10))
      // A bundle of needles fanning from one point.
      let (e1, e2) = CraftMesh.basis(d)
      let nc = Self.mix(base, fresh, 0.4 + 0.5 * r(j, 11))
      for n in 0 ..< 2 {
        let b = Float(n) * 3.1 + r(j, 12)
        let nd = simd_normalize(d + (e1 * cos(b) + e2 * sin(b)) * 0.35)
        mesh.rod(p, p + nd * L, r0: size * 0.008, r1: size * 0.002, sides: 3, caps: false, CraftFinish(nc, gloss: 0.45))
      }
    }
  }

  // MARK: Spanish moss

  func spanishMoss() {
    let barkC = SIMD3<Float>(0.36, 0.31, 0.26)
    let mossC = inkIsNeutral ? SIMD3<Float>(0.64, 0.68, 0.58) : ink
    let silver = SIMD3<Float>(0.8, 0.82, 0.76)
    let twigR: (Float) -> Float = { s in
      max(self.size * 0.025, self.girth(at: s) * 0.05) * self.taper(s, start: self.size * 0.2, end: self.size * 1.5,
                                                                   floor: 0.4)
    }
    spineTube(sides: 6, radius: { twigR($0.s) }, finish: { smp, a in self.wlBark(barkC, s: smp.s, a: a, furrows: 4) })
    let len = path.length
    // Festoons: strands looping down between two points of the branch.
    for (i, s) in stations(every: size * 0.3, offset: size * 0.1) {
      let span = size * (0.6 + 0.7 * r(i, 1))
      guard s + span < len - size * 0.3 else { continue }
      let smp = path.at(s), e = path.at(s + span)
      let g = girth(smp)
      let grow = growth(s, reach: size * 2.5, floor: 0.1)
      let f = wlFrame(smp)
      let pA = smp.p - f.up * (twigR(s) * 0.6), pB = e.p - f.up * (twigR(s + span) * 0.6)
      let depth = g * (0.35 + 0.8 * r(i, 2)) * grow
      let bulge = f.side * (depth * 0.3 * rs(i, 3))
      let pts = (0 ... 14).map { k -> Vec3 in
        let t = Float(k) / 14
        return pA + (pB - pA) * t + (Self.wlDown * depth + bulge) * sin(.pi * t)
      }
      wlMossStrand(pts, key: i, g: g, grow: grow, color: mossC, silver: silver)
    }
    // Beards: bunches of strands hanging from one place, splaying and curling.
    for (i, s) in stations(every: size * 0.4, offset: size * 0.05) {
      let smp = path.at(s)
      let g = girth(smp)
      let grow = growth(s, reach: size * 2.5, floor: 0.1)
      let f = wlFrame(smp)
      let a = rs(i, 4) * 1.4
      let off = -f.up * cos(a) + f.side * sin(a)
      let top = smp.p + off * (twigR(s) * 0.7)
      let L0 = g * (1.0 + 1.6 * r(i, 5)) * grow
      let sway = f.side * (0.2 * sin(s / size * 0.9) + 0.1 * rs(i, 6)) + f.fwd * (0.1 * rs(i, 7))
      let count = 3 + Int(r(i, 8) * 3.9)
      for k in 0 ..< count {
        let key = 20_000 + i * 8 + k
        let from = top + smp.t * (size * 0.12 * rs(key, 9)) + f.side * (size * 0.05 * rs(key, 10))
        let spread = Vec3(rs(key, 11), 0, rs(key, 12)) * 0.35
        let pts = wlWalk(from: from, dir: Self.wlDown + off * 0.3 + spread, length: L0 * (0.45 + 0.55 * r(key, 13)),
                         steps: 8, pull: Self.wlDown * 0.2 + sway * 0.12, wander: 0.25, key: key)
        wlMossStrand(pts, key: key, g: g, grow: grow, color: mossC, silver: silver)
      }
    }
  }

  /// One strand of Spanish moss along `pts`: grey-green, kinked like wire, with a short wisp off it.
  private func wlMossStrand(_ pts: [Vec3], key: Int, g: Float, grow: Float, color mossC: SIMD3<Float>,
                            silver: SIMD3<Float>) {
    guard pts.count >= 2 else { return }
    let c = Self.mix(vary(mossC, key, hue: 0.02, sat: 0.2, val: 0.2), silver, 0.35 * r(key, 30))
    let sr = max(size * 0.007, g * 0.017)
    let wig = g * (0.03 + 0.025 * r(key, 31))
    let ph = r(key, 32) * 6.28
    let (e1, e2) = CraftMesh.basis(Vec3(0.01, -1, 0.02))
    let curled = pts.enumerated().map { k, p -> Vec3 in
      p + (e1 * cos(Float(k) * 1.9 + ph) + e2 * sin(Float(k) * 2.3 + ph)) * (k == 0 ? 0 : wig)
    }
    let n = curled.count - 1
    mesh.tube(curled, radii: curled.indices.map { sr * (1 - 0.5 * Float($0) / Float(n)) }, sides: 3,
              capStart: false) { k, _ in
      CraftFinish(Self.tone(c, v: 0.8 + 0.3 * sin(Float(k) * 2.1 + ph)), gloss: 0.06, skin: .velvet, amount: 0.9)
    }
    if r(key, 33) > 0.4 {
      let (p, d) = wlAlong(curled, 0.3 + 0.5 * r(key, 34))
      let side = simd_normalize(simd_cross(d, Vec3(rs(key, 35), 0.1, 1)) + Vec3(0, -0.5, 0))
      let sub = wlWalk(from: p, dir: Self.wlDown + side, length: g * (0.25 + 0.4 * r(key, 36)) * grow, steps: 5,
                       pull: Self.wlDown * 0.3, wander: 0.35, key: key + 90_000)
      mesh.tube(sub, radii: sub.indices.map { sr * 0.8 * (1 - 0.6 * Float($0) / 5) }, sides: 3, capStart: false) { _, _ in
        CraftFinish(Self.tone(c, v: 0.9), gloss: 0.06, skin: .velvet, amount: 0.9)
      }
    }
  }
}
