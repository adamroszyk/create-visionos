// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// The second wave of procedural strokes: wisteria, garland, icicles, braid, zipper, dragon spine, beads, sparkles.
// Same rules as the first: the ink is the main colour, everything is anchored at an arc length (so a stroke builds in
// chunks, CraftBrush), seeded by element index, and the parts near the moving tip grow in.

import simd
import PlumeMath

extension CraftBuilder {
  // MARK: Wisteria

  func wisteria() {
    let vine = Self.mix(Self.bark, tone(s: 0.3, v: 0.45), 0.2)
    spineTube(sides: 7, radius: { (smp: CraftPath.Sample) -> Float in
      let r: Float = max(self.size * 0.03, self.girth(smp) * 0.07)
      return r * self.taper(smp.s, start: self.size * 0.4, end: self.size * 1.5, floor: 0.35)
    }, finish: { (smp: CraftPath.Sample, a: Float) -> CraftFinish in
      // A twisted woody vine.
      let twist: Float = a * 2 * .pi * 2 + smp.s / self.size * 3
      let w: Float = 0.85 + 0.15 * sin(twist)
      return CraftFinish(vine * w, gloss: 0.08)
    })
    let down = -Self.worldUp
    let leafC = Self.mix(SIMD3(0.4, 0.62, 0.28), tone(s: 0.4), 0.1)
    let pale = Self.mix(ink, Self.white, 0.55)
    for (i, s) in stations(every: size * 0.9, offset: size * 0.5) {
      let smp = path.at(s)
      let g = girth(smp)
      let grow = growth(s, reach: size * 2.5, floor: 0.2)
      let side = around(smp, r(i, 1) * 6.28)
      let top = smp.p + simd_normalize(down * 0.6 + side * 0.4) * (g * 0.15)
      let L = g * (1.3 + 1.0 * r(i, 2)) * grow
      let axis = simd_normalize(down + (smp.t * rs(i, 3) + smp.b * rs(i, 4)) * 0.15)
      let (e1, e2) = CraftMesh.basis(axis)
      mesh.rod(smp.p, top + axis * (L * 0.95), r0: g * 0.025, r1: g * 0.012, sides: 4, CraftFinish(vine, gloss: 0.1))
      // Florets in a spiral down the raceme: open and deep at the top, pale buds at the tip.
      let count = max(5, Int(16 + 12 * r(i, 5) * grow))
      for f in 0 ..< count {
        let t = Float(f) / Float(count)
        let a = Float(f) * 2.4
        let radial = e1 * cos(a) + e2 * sin(a)
        let p = top + axis * (L * t) + radial * (g * 0.2 * (1 - t * 0.7))
        let fr = g * 0.11 * (1 - 0.55 * t)
        let c = Self.mix(Self.tone(ink, dh: 0.01 * rs(i * 32 + f, 6), v: 0.9 + 0.15 * r(i * 32 + f, 7)), pale, t * t)
        mesh.sphere(p, fr, axis: radial, stretch: 0.65, rows: 3, sides: 6) { _ in CraftFinish(c, gloss: 0.3, skin: .translucent, amount: 0.6) }
      }
      if i % 2 == 0 {
        // A pinnate leaf off the vine.
        let ld = simd_normalize(-side * 0.6 + smp.t * 0.7 + Self.worldUp * 0.2)
        for k in 0 ..< 3 {
          let base = smp.p + ld * (g * 0.25 * Float(k))
          for sgn in [Float(1), -1] {
            let d = simd_normalize(ld + simd_cross(ld, Self.worldUp) * (sgn * 1.2))
            leaf(base: base, dir: d, normal: Self.worldUp, length: g * 0.4 * grow, width: g * 0.18 * grow,
                 shape: .ovate, curl: -0.1, rows: 4, cols: 2, finish: { u, _ in
                   CraftFinish(Self.tone(leafC, v: 0.85 + 0.25 * u), gloss: 0.3, skin: .translucent, amount: 0.6)
                 })
          }
        }
      }
    }
  }

  // MARK: Garland

  func garland() {
    let leafC = Self.mix(SIMD3(0.3, 0.55, 0.34), tone(s: 0.4), 0.08)
    let stem = Self.tone(leafC, v: 0.5)
    spineTube(sides: 5, radius: { smp in self.girth(smp) * 0.05 }, finish: { _, _ in CraftFinish(stem, gloss: 0.2) })
    for (i, s) in stations(every: size * 0.16, offset: size * 0.1) {
      let smp = path.at(s)
      let g = girth(smp) * taper(s, start: size * 0.5, end: size * 0.8, floor: 0.4)
      for k in 0 ..< 3 {
        let key = i * 3 + k
        let a = Float(key) * 2.4 + rs(key, 1) * 0.3
        let out = around(smp, a)
        let dir = simd_normalize(out * 0.75 + smp.t * 0.65)
        let c = Self.tone(leafC, dh: 0.02 * rs(key, 2), v: 0.8 + 0.35 * r(key, 3))
        leaf(base: smp.p, dir: dir, normal: out, length: g * 0.5 * (0.8 + 0.4 * r(key, 4)), width: g * 0.3,
             shape: .ovate, curl: -0.15, fold: 0.15, rows: 4, cols: 2,
             finish: { u, _ in CraftFinish(Self.tone(c, v: 0.85 + 0.25 * u), gloss: 0.35, skin: .translucent, amount: 0.6) },
             back: { _, _ in CraftFinish(Self.tone(c, s: 0.6, v: 1.15), gloss: 0.1, skin: .translucent, amount: 0.6) })
      }
      if i % 8 == 3 {
        let a = r(i, 5) * 6.28
        let face = around(smp, a)
        flower(at: smp.p + face * (g * 0.22), face: face, petal: g * 0.32, color: ink, key: i, stamens: 5)
      } else if i % 8 == 7 {
        // A cluster of berries.
        let face = around(smp, r(i, 6) * 6.28)
        for b in 0 ..< 3 {
          let off = around(smp, Float(b) * 2.1 + r(i, 7)) * (g * 0.07)
          mesh.sphere(smp.p + face * (g * 0.2) + off, g * 0.07, rows: 4, sides: 7) { _ in
            CraftFinish(self.tone(dh: 0.5, s: 0.7, v: 0.9), gloss: 0.75)
          }
        }
      }
    }
  }

  // MARK: Icicles

  func icicles() {
    let snow = Self.mix(Self.white, ink, 0.08)
    let ice = Self.mix(tone(s: 0.35, v: 1.1), Self.white, 0.25)
    let down = -Self.worldUp
    // A ridge of snow along the top.
    for (i, s) in stations(every: size * 0.22) {
      let smp = path.at(s)
      let g = girth(smp) * taper(s, start: size * 0.3, end: size * 0.3, floor: 0.4)
      mesh.sphere(smp.p + smp.b * (rs(i, 1) * g * 0.05), g * (0.26 + 0.08 * r(i, 2)), axis: Self.worldUp,
                  stretch: 0.45, rows: 5, sides: 9) { dir in
        CraftFinish(snow * (0.86 + 0.14 * max(0, dir.y)), gloss: 0.12)
      }
    }
    for (i, s) in stations(every: size * 0.17, offset: size * 0.05) {
      let smp = path.at(s)
      let g = girth(smp) * taper(s, start: size * 0.3, end: size * 0.5, floor: 0.3)
      let L = g * (0.35 + 2.1 * r(i, 3) * r(i, 3)) * growth(s, reach: size * 1.5, floor: 0.3)
      let rb = g * 0.08 * (0.7 + 0.6 * r(i, 4)) * min(1, L / max(g * 0.6, 1e-4))
      let base = smp.p + smp.b * (rs(i, 5) * g * 0.18) + down * (g * 0.05)
      let axis = simd_normalize(down + smp.t * (rs(i, 6) * 0.08))
      let profile: [(r: Float, h: Float)] = (0 ... 8).map { k in
        let t = Float(k) / 8
        return (rb * pow(1 - t, 1.2) * (1 + 0.1 * sin(t * 19 + r(i, 7) * 6)), L * t)
      }
      mesh.lathe(base: base, axis: axis, profile: profile, sides: 6, phase: r(i, 8) * 6.28) { k in
        CraftFinish(Self.mix(ice, Self.white, Float(k) / 16), gloss: 0.84, glow: 0.06)
      }
      if r(i, 9) > 0.86 {
        mesh.sphere(base + axis * (L * 1.04), rb * 0.45, axis: axis, stretch: 1.3, rows: 4, sides: 6) { _ in
          CraftFinish(Self.mix(ice, Self.white, 0.5), gloss: 0.84, glow: 0.06)
        }
      }
    }
  }

  // MARK: Braid

  func braid() {
    let pitch = size * 2.4
    let colors = [ink, tone(v: 0.78), tone(dh: 0.03, v: 1.12)]
    let R0 = size * 0.5
    for k in 0 ..< 3 {
      let phase = Float(k) / 3 * 2 * .pi
      let c = colors[k]
      offsetTube(from: 0, to: path.length, step: pitch / 18, sides: 7, offset: { (smp: CraftPath.Sample) -> Vec3 in
        // Each strand weaves side to side and over and under: the classic three-strand plait.
        let th: Float = smp.s / pitch * 2 * .pi + phase
        let g: Float = self.girth(smp)
        let side: Float = g * 0.34 * sin(th)
        let over: Float = g * 0.16 * sin(2 * th)
        return smp.b * side + smp.n * over
      }, radius: { (smp: CraftPath.Sample) -> Float in self.girth(smp) * 0.2 },
      finish: { (smp: CraftPath.Sample, a: Float) -> CraftFinish in
        let wave: Float = (a * 4 + smp.s / R0 * 1.6) * 2 * .pi
        let w: Float = 0.86 + 0.14 * sin(wave)
        return CraftFinish(c * w, gloss: 0.15)
      })
    }
    let band = tone(s: 0.6, v: 0.5)
    for s in [Float(0), path.length] where s == 0 ? includesStart : includesEnd {
      let smp = path.at(s)
      let g = girth(smp)
      let inward: Float = s == 0 ? 1 : -1
      mesh.rod(smp.p + smp.t * (inward * g * 0.05), smp.p + smp.t * (inward * g * 0.4), r0: g * 0.42, r1: g * 0.42,
               sides: 10, CraftFinish(band, gloss: 0.3))
    }
  }

  // MARK: Zipper

  func zipper() {
    let len = path.length
    let W = size
    let tapeC = ink
    let metal = SIMD3<Float>(0.84, 0.82, 0.77)
    // The tapes: two strips either side of the teeth, in the plane the wrist sets. Built per chunk of arc length.
    let s0 = max(window?.lowerBound ?? 0, 0), s1 = min(window?.upperBound ?? len, len)
    if s1 > s0 {
      let rows = max(1, Int(((s1 - s0) / (size * 0.12)).rounded(.up)))
      for sgn in [Float(1), -1] {
        mesh.sheet(rows: rows, cols: 2, { u, w in
          let smp = self.path.at(s0 + (s1 - s0) * u)
          let side = simd_cross(smp.t, smp.hand) * sgn
          return smp.p + side * (W * (0.1 + 0.45 * w))
        }, finish: { _, w in CraftFinish(w > 0.9 ? Self.tone(tapeC, v: 0.85) : tapeC, gloss: 0.25) },
        back: { _, _ in CraftFinish(Self.tone(tapeC, v: 0.8), gloss: 0.15) })
      }
    }
    // Interlocking teeth, alternating sides.
    let pitch = size * 0.12
    for (i, s) in stations(every: pitch, offset: pitch * 0.5, endMargin: W * 0.6) {
      let smp = path.at(s)
      let side = simd_cross(smp.t, smp.hand) * (i % 2 == 0 ? 1 : -1)
      let c = smp.p + side * (W * 0.05)
      box(c, x: smp.t, y: side, z: smp.hand, half: Vec3(pitch * 0.3, W * 0.12, W * 0.05),
          CraftFinish(metal, gloss: 1))
    }
    guard includesEnd, len > W else { return }
    // The slider at the tip, its pull tab hanging from it.
    let e = path.at(max(0, len - W * 0.3))
    box(e.p, x: e.t, y: simd_cross(e.t, e.hand), z: e.hand, half: Vec3(W * 0.28, W * 0.2, W * 0.09),
        CraftFinish(metal, gloss: 1))
    let tab = e.p + e.hand * (W * 0.1) - e.t * (W * 0.35)
    box(tab, x: e.t, y: simd_cross(e.t, e.hand), z: e.hand, half: Vec3(W * 0.3, W * 0.09, W * 0.02),
        CraftFinish(metal * 0.9, gloss: 1))
  }

  /// A box with flat faces round `c`: axes `x`, `y`, `z` (made orthonormal from x and y), half extents `half`.
  func box(_ c: Vec3, x: Vec3, y: Vec3, z: Vec3, half: Vec3, _ f: CraftFinish) {
    let ex = simd_normalize(x)
    let ey = CraftPath.perpendicular(y, to: ex) ?? CraftMesh.basis(ex).0
    let ez = simd_dot(simd_cross(ex, ey), z) >= 0 ? simd_cross(ex, ey) : -simd_cross(ex, ey)
    let X = ex * half.x, Y = ey * half.y, Z = ez * half.z
    for (axis, u, v) in [(X, Y, Z), (-X, Y, Z), (Y, X, Z), (-Y, X, Z), (Z, X, Y), (-Z, X, Y)] {
      let m = c + axis
      mesh.facet([m - u - v, m + u - v, m + u + v, m - u + v], outward: axis, f)
    }
  }

  // MARK: Dragon spine

  func dragonSpine() {
    let back = tone(v: 0.72)
    let belly = tone(s: 0.5, v: 1.2)
    let bone = Self.mix(ink, SIMD3(0.95, 0.9, 0.78), 0.65)
    func R(_ s: Float) -> Float {
      girth(at: s) * 0.32 * taper(s, start: size * 0.8, end: size * 2.5, floor: 0.25)
    }
    spineTube(sides: 12, radius: { R($0.s) }, finish: { smp, a in
      // Around 0 is the back (the frame normal); the belly is paler, with a faint scale pattern.
      let k = max(0, -cos(a * 2 * .pi))
      let scales = 0.9 + 0.1 * sin(a * 2 * .pi * 6) * sin(smp.s / self.size * 9)
      return CraftFinish(Self.mix(back, belly, min(1, k * 1.5)) * scales, gloss: 0.5)
    })
    // Ridge spikes raked back.
    for (i, s) in stations(every: size * 0.45, offset: size * 0.4) {
      let smp = path.at(s)
      let rr = R(s)
      let h = rr * (0.9 + 0.5 * r(i, 1)) * growth(s, reach: size * 1.5, floor: 0.3)
      let axis = simd_normalize(smp.n - smp.t * 0.55)
      mesh.lathe(base: smp.p + smp.n * (rr * 0.85), axis: axis,
                 profile: [(rr * 0.3, 0), (rr * 0.22, h * 0.45), (rr * 0.1, h * 0.8), (0, h)], sides: 6) { k in
        CraftFinish(Self.mix(back, bone, Float(k) / 3), gloss: 0.55)
      }
    }
    // Overlapping scale plates down both flanks.
    for (i, s) in stations(every: size * 0.28, offset: size * 0.3) {
      let smp = path.at(s)
      let rr = R(s)
      guard rr > size * 0.04 else { continue }
      for (k, turn) in [Float(0.15), 0.27, 0.39, -0.15, -0.27, -0.39].enumerated() {
        let a = turn * 2 * .pi + (i % 2 == 0 ? 0 : 0.2)
        let d = around(smp, a)
        let base = smp.p + d * (rr * 0.98)
        let c = Self.tone(Self.mix(back, belly, abs(turn) * 1.3), v: 0.9 + 0.15 * r(i * 6 + k, 2))
        leaf(base: base, dir: simd_normalize(-smp.t * 0.95 + d * 0.2), normal: d, length: rr * 0.55, width: rr * 0.5,
             shape: .petal, curl: -0.2, fold: 0, rows: 3, cols: 2,
             finish: { u, _ in CraftFinish(Self.tone(c, v: 0.85 + 0.3 * u), gloss: 0.6) })
      }
    }
  }

  // MARK: Beads

  func beads() {
    let thread = tone(s: 0.3, v: 0.7)
    spineTube(sides: 4, caps: false, radius: { _ in self.size * 0.03 }, finish: { _, _ in CraftFinish(thread, gloss: 0.3) })
    let gold = SIMD3<Float>(0.95, 0.78, 0.4)
    let hues: [Float] = [0, 0.08, -0.08, 0.5, 0.17, -0.17]
    // Shape per bead index: 0 round, 1 rondelle, 2 cube, 3 bicone; every fourth is a small gold spacer.
    func shape(_ i: Int) -> Int { i % 4 == 3 ? 4 : Int(r(i, 1) * 4) % 4 }
    func radius(_ i: Int, _ s: Float) -> Float {
      girth(at: min(s, path.length)) * 0.5 * (shape(i) == 4 ? 0.45 : 0.75 + 0.35 * r(i, 2))
    }
    func extent(_ i: Int, _ R: Float) -> Float { [2.0, 1.1, 1.6, 2.2, 0.8][shape(i)] * R }
    var i = 0
    var s: Float = 0
    var R = radius(0, 0)
    s = extent(0, R) * 0.5
    while s <= path.length + R * 0.3, i < 4096, !mesh.isFull {
      let smp = path.at(min(s, path.length))
      let L = extent(i, R)
      if inWindow(min(s, path.length)) {
        let c = Self.tone(ink, dh: hues[Int(r(i, 3) * 6) % 6], s: 0.9 + 0.2 * r(i, 4))
        let glass = CraftFinish(c, gloss: 0.85)
        switch shape(i) {
        case 0:
          mesh.sphere(smp.p, R, axis: smp.t, rows: 6, sides: 10) { _ in glass }
        case 1, 4:
          let f = shape(i) == 4 ? CraftFinish(gold, gloss: 1) : glass
          mesh.lathe(base: smp.p - smp.t * (L * 0.5), axis: smp.t,
                     profile: [(R * 0.3, 0), (R * 0.85, L * 0.12), (R, L * 0.5), (R * 0.85, L * 0.88), (R * 0.3, L)],
                     sides: 12) { _ in f }
        case 2:
          box(smp.p, x: smp.t, y: smp.n * cos(0.785) + smp.b * sin(0.785), z: smp.b, half: Vec3(L * 0.5, R * 0.72, R * 0.72),
              glass)
        default:
          mesh.lathe(base: smp.p - smp.t * (L * 0.5), axis: smp.t,
                     profile: [(R * 0.2, 0), (R, L * 0.5), (R * 0.2, L)], sides: 8) { _ in glass }
        }
      }
      i += 1
      let next = radius(i, s + L)
      s += L * 0.5 + extent(i, next) * 0.5 + size * 0.03
      R = next
    }
  }

  // MARK: Sparkles

  func sparkles() {
    let warm = SIMD3<Float>(1, 0.84, 0.5)
    for (i, s) in stations(every: size * 0.1) {
      let smp = path.at(s)
      let g = girth(smp)
      let c = smp.p + (smp.n * rs(i, 1) + smp.b * rs(i, 2)) * (g * 0.55) + smp.t * (rs(i, 3) * size * 0.05)
      let big = i % 3 == 0
      let L = g * (big ? 0.3 : 0.14) * (0.5 + 0.8 * r(i, 4) * r(i, 4))
      let color = inkIsNeutral ? warm : tone(dh: 0.05 * rs(i, 5), s: 0.85)
      let f = CraftFinish(color, gloss: 0.3, glow: 1)
      // A star: three crossing spikes, tapering out from a bright core.
      let (e1, e2) = CraftMesh.basis(simd_normalize(smp.t + smp.n * rs(i, 6) + smp.b * rs(i, 7)))
      let axes = [e1, e2, simd_cross(e1, e2)]
      for (k, ax) in axes.enumerated() {
        let len = L * (k == 2 ? 0.6 : 1)
        mesh.rod(c, c + ax * len, r0: L * 0.08, r1: L * 0.005, sides: 4, caps: false, f)
        mesh.rod(c, c - ax * len, r0: L * 0.08, r1: L * 0.005, sides: 4, caps: false, f)
      }
      mesh.sphere(c, L * 0.12, rows: 3, sides: 6) { _ in f }
    }
  }
}
