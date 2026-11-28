// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// The Nature procedural strokes: things that grow along the hand's path. The ink colour is the living colour (the
// leaves, petals, fronds, coral, crystals); stems and bark keep natural tones. Elements near the moving tip are young
// and small, so a stroke visibly grows as it is drawn.

import simd
import PlumeMath

extension CraftBuilder {
  // MARK: Ivy

  func ivy() {
    let stem = Self.mix(tone(s: 0.6, v: 0.42), Self.bark, 0.55)
    let len = path.length
    spineTube(sides: 6, radius: { smp in
      max(self.size * 0.035, self.girth(smp) * 0.08) * self.taper(smp.s, start: self.size * 0.4, end: self.size * 1.2,
                                                                  floor: 0.35)
    }, finish: { _, _ in CraftFinish(stem, gloss: 0.15) })

    for (i, s) in stations(every: size * 0.62, offset: size * 0.3) {
      let smp = path.at(s)
      let grow = growth(s, reach: size * 2.2, floor: 0.18)
      let L = girth(smp) * 1.05 * grow * (0.8 + 0.4 * r(i, 1))
      let sideSign: Float = i % 2 == 0 ? 1 : -1
      let out = around(smp, sideSign * (1.25 + 0.4 * rs(i, 2)))
      let stemR = max(size * 0.035, girth(smp) * 0.08)
      // Ivy leaves turn their faces to the light and stand off the stem on a short stalk.
      let up = upish(smp)
      let stalkEnd = smp.p + out * (stemR + L * 0.28) + smp.t * (L * 0.12) + up * (L * 0.08)
      mesh.rod(smp.p + out * stemR * 0.5, stalkEnd, r0: stemR * 0.35, r1: stemR * 0.22, sides: 4,
               CraftFinish(stem, gloss: 0.15))
      let dir = simd_normalize(out * 0.75 + smp.t * 0.55 + up * 0.1)
      let leafC = tone(dh: 0.015 * rs(i, 3), s: 0.95 + 0.1 * r(i, 4), v: 0.78 + 0.3 * r(i, 5))
      let tip = Self.tone(leafC, dh: 0.02, s: 0.9, v: 1.18)
      let vein = Self.mix(leafC, Self.white, 0.35)
      let under = Self.tone(leafC, s: 0.7, v: 1.12)
      leaf(base: stalkEnd, dir: dir, normal: up, length: L, width: L * 0.95, shape: .ivy, curl: -0.12, fold: 0.22,
           twist: 0.25 * rs(i, 6), rows: 10, cols: 6,
           finish: { u, x in CraftFinish(x < 0.2 ? vein : Self.mix(leafC, tip, u * u), gloss: 0.42, skin: .translucent, amount: 0.5) },
           back: { _, _ in CraftFinish(under, gloss: 0.12, skin: .translucent, amount: 0.7) })

      // Now and then a tendril curls off the other side.
      if i % 5 == 3, len - s > size * 1.5 {
        let tDir = simd_normalize(-out * 0.7 + smp.t * 0.7)
        let pts = Self.spiral(from: smp.p - out * stemR, dir: tDir, axis: simd_normalize(simd_cross(tDir, up)),
                              step: size * 0.12, turn: 0.55, shrink: 0.9, count: 14)
        mesh.tube(pts, radii: pts.indices.map { stemR * 0.35 * (1 - Float($0) / Float(pts.count) * 0.75) }, sides: 4,
                  up: up) { _, _ in CraftFinish(Self.mix(stem, leafC, 0.4), gloss: 0.2) }
      }
    }
    // The growing tip: a folded bud.
    guard includesEnd else { return }
    let end = path.at(len)
    mesh.sphere(end.p + end.t * size * 0.06, size * 0.07, axis: end.t, stretch: 1.8, rows: 4, sides: 6) { _ in
      CraftFinish(self.tone(dh: 0.02, v: 1.15), gloss: 0.35)
    }
  }

  // MARK: Blossom

  func blossom() {
    let barkC = Self.mix(Self.bark, tone(s: 0.4, v: 0.4), 0.15)
    let len = path.length
    let branchR: (Float) -> Float = { s in
      max(self.size * 0.03, self.girth(at: s) * 0.075) * self.taper(s, start: self.size * 0.3, end: self.size * 1.8,
                                                                  floor: 0.3)
    }
    spineTube(sides: 7, radius: { branchR($0.s) }, finish: { smp, a in
      // Bark: darker grooves running round the branch.
      let groove = 0.86 + 0.14 * sin(a * 2 * .pi * 3 + smp.s / self.size * 5)
      return CraftFinish(barkC * groove, gloss: 0.08)
    })
    let petalC = ink
    let leafC = Self.mix(SIMD3(0.42, 0.68, 0.3), tone(s: 0.6), 0.15)

    for (i, s) in stations(every: size * 0.85, offset: size * 0.35) {
      let smp = path.at(s)
      let grow = growth(s, reach: size * 2.5, floor: 0.15)
      let g = girth(smp)
      let sideSign: Float = i % 2 == 0 ? 1 : -1
      let out = around(smp, sideSign * (1.1 + 0.5 * rs(i, 1)))
      let up = upish(smp)
      let twigLen = g * (0.35 + 0.35 * r(i, 2)) * grow
      let twigEnd = smp.p + simd_normalize(out + smp.t * 0.6 + up * 0.25) * twigLen
      let br = branchR(s)
      mesh.rod(smp.p, twigEnd, r0: br * 0.55, r1: br * 0.3, sides: 5, CraftFinish(barkC, gloss: 0.08))

      // A fresh leaf at some twig bases.
      if r(i, 3) > 0.55 {
        let ld = simd_normalize(-out * 0.3 + smp.t * 0.8 + up * 0.2)
        leaf(base: smp.p, dir: ld, normal: up, length: g * 0.55 * grow, width: g * 0.25 * grow, shape: .ovate,
             curl: -0.15, rows: 4, cols: 2, finish: { u, _ in
               CraftFinish(Self.tone(leafC, v: 0.85 + 0.3 * u), gloss: 0.3, skin: .translucent, amount: 0.6)
             })
      }

      let flowers = 1 + Int(r(i, 4) * 2.6)
      for f in 0 ..< flowers {
        let key = i * 8 + f
        let face = simd_normalize(out * 0.7 + up * 0.6 + smp.t * 0.2 + around(smp, r(key, 5) * 6.28) * 0.35)
        let center = twigEnd + around(smp, r(key, 6) * 6.28) * (g * 0.12 * Float(f))
        if grow < 0.45 || r(key, 7) < 0.12 {
          // A bud: a closed, deeper-coloured drop.
          mesh.sphere(center + face * g * 0.06, g * 0.07 * max(grow, 0.5), axis: face, stretch: 1.5, rows: 4,
                      sides: 6) { _ in CraftFinish(Self.tone(petalC, s: 1.15, v: 0.8), gloss: 0.3) }
          continue
        }
        flower(at: center, face: face, petal: g * (0.26 + 0.08 * r(key, 8)) * grow, color: petalC, key: key)
      }
    }
    guard includesEnd else { return }
    let end = path.at(len)
    mesh.sphere(end.p, branchR(len) * 1.6, axis: end.t, stretch: 1.6, rows: 4, sides: 6) { _ in
      CraftFinish(Self.tone(petalC, s: 1.1, v: 0.75), gloss: 0.3)
    }
  }

  /// A five-petal flower facing `face`: cupped petals white at the heart, a yellow centre and stamens.
  func flower(at center: Vec3, face: Vec3, petal petalL: Float, color petalC: SIMD3<Float>, key: Int,
              petals: Int = 5, stamens: Int = 6) {
    let heart = SIMD3<Float>(0.98, 0.84, 0.4)
    let (e1, e2) = CraftMesh.basis(face)
    let phase = r(key, 9) * 6.28
    for p in 0 ..< petals {
      let a = phase + Float(p) / Float(petals) * 2 * .pi
      let dir = simd_normalize(e1 * cos(a) + e2 * sin(a) + face * 0.35)
      let tint = 0.92 + 0.12 * r(key * 5 + p, 10)
      leaf(base: center, dir: dir, normal: face, length: petalL, width: petalL * 0.85, shape: .petal,
           curl: 0.25, fold: 0.12, rows: 4, cols: 3,
           finish: { u, _ in CraftFinish(Self.mix(Self.white, petalC * tint, 0.35 + 0.65 * min(1, u * 1.6)), gloss: 0.28, skin: .translucent, amount: 0.85) },
           back: { u, _ in CraftFinish(Self.mix(Self.white, petalC, 0.5 + 0.4 * u) * 0.92, gloss: 0.15, skin: .translucent, amount: 0.85) })
    }
    mesh.sphere(center + face * petalL * 0.1, petalL * 0.18, axis: face, stretch: 0.7, rows: 3, sides: 6) { _ in
      CraftFinish(heart, gloss: 0.3)
    }
    for k in 0 ..< stamens {
      let a = phase + Float(k) / Float(stamens) * 2 * .pi + 0.3
      let tip = center + face * petalL * 0.38 + (e1 * cos(a) + e2 * sin(a)) * petalL * 0.17
      mesh.rod(center, tip, r0: petalL * 0.012, r1: petalL * 0.01, sides: 3, caps: false,
               CraftFinish(Self.mix(heart, Self.white, 0.5), gloss: 0.2))
      mesh.sphere(tip, petalL * 0.035, rows: 2, sides: 4) { _ in CraftFinish(heart * 0.9, gloss: 0.4) }
    }
  }

  // MARK: Fern

  func fern() {
    let len = path.length
    let stalk = tone(s: 0.75, v: 0.5)
    // The frond tapers to the tip; past a few sizes the end rolls into a fiddlehead.
    let coil = len > size * 2 ? min(size * 0.9, len * 0.18) : 0
    let frondEnd = len - coil
    let rachisR: (Float) -> Float = { s in
      // Thinning towards the tip over the last few sizes (not the whole length, so finished parts never change).
      max(self.size * 0.02, self.girth(at: s) * 0.045) * (0.4 + 0.6 * min(1, (len - s) / (self.size * 5)))
    }
    spineTube(sides: 5, radius: { rachisR($0.s) }, finish: { _, _ in CraftFinish(stalk, gloss: 0.25) })

    for (i, s) in stations(every: size * 0.2, offset: size * 0.25) where s < frondEnd {
      let smp = path.at(s)
      let base = min(1, s / (size * 0.8))
      let tipward = pow(min(1, max(0, (frondEnd - s) / (size * 3.5))), 0.75)
      let L = girth(smp) * 0.95 * base * tipward * growth(s, reach: size * 1.5, floor: 0.4)
      guard L > size * 0.03 else { continue }
      // The frond lies in the plane the wrist sets.
      let side = simd_cross(smp.t, smp.hand)
      for sgn in [Float(1), -1] {
        let key = i * 2 + (sgn > 0 ? 0 : 1)
        let at = smp.p + smp.t * (sgn > 0 ? 0 : size * 0.06)
        let dir = simd_normalize(side * sgn + smp.t * 0.62 - smp.hand * 0.12)
        let c = tone(dh: 0.01 * rs(key, 1), v: 0.75 + 0.25 * r(key, 2))
        let tip = Self.tone(c, dh: 0.025, s: 0.85, v: 1.25)
        leaf(base: at, dir: dir, normal: smp.hand, length: L * (0.92 + 0.16 * r(key, 3)), width: L * 0.26,
             shape: .serrated, curl: -0.12, fold: 0.18, rows: 6, cols: 2,
             finish: { u, x in CraftFinish(x < 0.3 ? Self.mix(c, Self.white, 0.2) : Self.mix(c, tip, u), gloss: 0.22, skin: .translucent, amount: 0.6) },
             back: { _, _ in CraftFinish(Self.tone(c, s: 0.7, v: 1.1), gloss: 0.1, skin: .translucent, amount: 0.6) })
      }
    }
    if coil > 0, includesEnd {
      let start = path.at(frondEnd)
      let pts = Self.spiral(from: start.p, dir: start.t, axis: simd_cross(start.t, -start.hand),
                            step: coil * 0.16, turn: 0.42, shrink: 0.87, count: 18)
      let r0 = rachisR(frondEnd)
      mesh.tube(pts, radii: pts.indices.map { r0 * (1.3 - 0.8 * Float($0) / Float(pts.count)) }, sides: 6,
                up: start.hand) { i, _ in
        CraftFinish(Self.mix(stalk, self.tone(v: 1.1), Float(i) / Float(pts.count)), gloss: 0.3)
      }
    }
  }

  // MARK: Grass

  func grass() {
    let rootC = tone(s: 0.9, v: 0.45)
    for (i, s) in stations(every: size * 0.11) {
      let smp = path.at(s)
      let g = girth(smp) * taper(s, start: size * 0.3, end: size * 0.6, floor: 0.35)
      for k in 0 ..< 2 {
        let key = i * 2 + k
        let base = smp.p + smp.b * (rs(key, 1) * size * 0.18) + smp.n * (rs(key, 2) * size * 0.05)
        let H = g * (0.9 + 1.4 * r(key, 3))
        let lean = simd_normalize(Self.worldUp + (smp.t * rs(key, 4) + smp.b * rs(key, 5)) * 0.4)
        let bendDir = simd_normalize(lean * 0.2 + (smp.t * rs(key, 6) + smp.b * rs(key, 7)))
        let droop = 0.15 + 0.35 * r(key, 8)
        let W = size * 0.075 * (0.7 + 0.6 * r(key, 9))
        let face = simd_normalize(simd_cross(lean, CraftBuilder.rotate(smp.b, around: lean, by: r(key, 10) * 3)))
        let widthDir = simd_cross(face, lean)
        let tipC = tone(dh: 0.03 + 0.02 * rs(key, 11), s: 0.85, v: 1.05 + 0.2 * r(key, 12))
        mesh.sheet(rows: 4, cols: 1, { u, w in
          let curve = lean * (H * u) + bendDir * (H * droop * u * u)
          return base + curve + widthDir * ((w - 0.5) * W * Self.leafWidth(.blade, u)) + face * (abs(w - 0.5) * W * 0.25)
        }, finish: { u, _ in CraftFinish(Self.mix(rootC, tipC, pow(u, 0.7)), gloss: 0.18, skin: .translucent, amount: 0.55) })
        // A few seed heads above the blades.
        if r(key, 13) > 0.94 {
          let tip = base + lean * H * 1.05 + bendDir * (H * droop * 0.6)
          mesh.rod(base, tip, r0: W * 0.1, r1: W * 0.06, sides: 3, CraftFinish(rootC, gloss: 0.15))
          mesh.sphere(tip, W * 0.45, axis: lean, stretch: 2.2, rows: 4, sides: 6) { _ in
            CraftFinish(self.tone(dh: 0.09, s: 0.55, v: 1.2), gloss: 0.2)
          }
        }
      }
    }
  }

  // MARK: Coral

  func coral() {
    let body = ink
    let tipC = tone(s: 0.65, v: 1.25)
    let mainR: (Float) -> Float = { s in self.girth(at: s) * 0.2 * self.taper(s, start: self.size * 0.15, end: self.size * 0.5, floor: 0.5) }
    spineTube(sides: 8, radius: { mainR($0.s) }, finish: { smp, _ in
      CraftFinish(Self.mix(body, tipC, 0.15 * sin(smp.s / self.size * 3) + 0.15), gloss: 0.3, skin: .velvet, amount: 0.35)
    })
    if includesEnd {
      let end = path.at(path.length)
      mesh.sphere(end.p, mainR(path.length) * 1.35, rows: 5, sides: 8) { _ in CraftFinish(tipC, gloss: 0.35) }
    }

    for (i, s) in stations(every: size * 0.75, offset: size * 0.4) where r(i, 0) > 0.2 {
      let smp = path.at(s)
      let grow = growth(s, reach: size * 1.8, floor: 0.25)
      let dir = simd_normalize(around(smp, r(i, 1) * 6.28) * 0.85 + upish(smp) * 0.55 + smp.t * 0.25)
      coralBranch(from: smp.p, dir: dir, length: girth(smp) * (1.0 + 1.1 * r(i, 2)) * grow, radius: mainR(s) * 0.75,
                  key: i, depth: 0, body: body, tipC: tipC)
    }
  }

  private func coralBranch(from p: Vec3, dir: Vec3, length L: Float, radius r0: Float, key: Int, depth: Int,
                                    body: SIMD3<Float>, tipC: SIMD3<Float>) {
    guard L > size * 0.05, !mesh.isFull else { return }
    let n = 6
    let wobble = CraftMesh.basis(dir)
    var pts: [Vec3] = []
    for k in 0 ... n {
      let t = Float(k) / Float(n)
      let sway = (wobble.0 * rs(key * 13 + k, 20 + depth) + wobble.1 * rs(key * 13 + k, 30 + depth)) * (L * 0.06)
      pts.append(p + dir * (L * t) + Self.worldUp * (L * 0.3 * t * t) + sway * t)
    }
    let radii = (0 ... n).map { r0 * (1 - 0.45 * Float($0) / Float(n)) }
    mesh.tube(pts, radii: radii, sides: 6, caps: false) { i, _ in
      CraftFinish(Self.mix(body, tipC, Float(i) / Float(n) * 0.7), gloss: 0.3)
    }
    mesh.sphere(pts[n], radii[n] * 1.25, rows: 4, sides: 6) { _ in CraftFinish(tipC, gloss: 0.35) }
    if depth < 2 {
      let forks = depth == 0 ? 2 : 1
      for f in 0 ..< forks where r(key * 7 + f, 40 + depth) > 0.3 {
        let at = 0.45 + 0.3 * r(key * 7 + f, 50 + depth)
        let idx = min(n, Int(at * Float(n)))
        let spread = (wobble.0 * rs(key * 7 + f, 60 + depth) + wobble.1 * rs(key * 7 + f, 70 + depth))
        let d = simd_normalize(dir + spread * 0.9 + Self.worldUp * 0.3)
        coralBranch(from: pts[idx], dir: d, length: L * 0.55, radius: radii[idx] * 0.8, key: key * 7 + f + 1,
                    depth: depth + 1, body: body, tipC: tipC)
      }
    }
  }

  // MARK: Crystals

  func crystal() {
    let rock = Self.mix(SIMD3(0.32, 0.3, 0.3), tone(s: 0.3, v: 0.4), 0.3)
    for (i, s) in stations(every: size * 0.9, offset: size * 0.25) {
      let smp = path.at(s)
      let g = girth(smp)
      let grow = growth(s, reach: size * 1.6, floor: 0.2)
      let up = upish(smp)
      mesh.sphere(smp.p, g * 0.28, axis: up, stretch: 0.55, rows: 3, sides: 6) { _ in CraftFinish(rock, gloss: 0.05) }
      let count = 2 + Int(r(i, 1) * 4.5)
      for j in 0 ..< count {
        let key = i * 8 + j
        let spread: Float = j == 0 ? 0.25 : 0.95
        let d = simd_normalize(up + (smp.n * rs(key, 2) + smp.b * rs(key, 3) + smp.t * rs(key, 4)) * spread)
        let L = g * (0.45 + 1.25 * pow(r(key, 5), 1.5)) * grow * (j == 0 ? 1.25 : 1)
        let R = L * (0.15 + 0.08 * r(key, 6))
        let base = smp.p + (smp.t * rs(key, 7) + smp.b * rs(key, 8)) * (g * 0.15)
        let shade = 0.88 + 0.24 * r(key, 9)
        crystalPrism(base: base, axis: d, length: L, radius: R, spin: r(key, 10) * 6.28,
                     side: tone(dh: 0.02 * rs(key, 11), v: shade), tip: tone(s: 0.6, v: 1.3 * shade))
      }
    }
  }

  /// A hexagonal crystal with a pointed termination, flat-shaded; it glows a little towards the tip.
  private func crystalPrism(base: Vec3, axis: Vec3, length L: Float, radius R: Float, spin: Float,
                                     side: SIMD3<Float>, tip: SIMD3<Float>) {
    let (e1, e2) = CraftMesh.basis(axis)
    let shoulder = base + axis * (L * 0.72)
    let apex = base + axis * L + e1 * (R * 0.15)
    func ring(_ c: Vec3, _ r: Float) -> [Vec3] {
      (0 ..< 6).map { k in
        let a = spin + Float(k) / 6 * 2 * .pi
        return c + (e1 * cos(a) + e2 * sin(a)) * r
      }
    }
    let lo = ring(base, R * 0.8), hi = ring(shoulder, R)
    for k in 0 ..< 6 {
      let j = (k + 1) % 6
      let mid = (lo[k] + lo[j] + hi[k] + hi[j]) * 0.25
      mesh.facet([lo[k], lo[j], hi[j], hi[k]], outward: mid - (base + shoulder) * 0.5, CraftFinish(side, gloss: 0.95, glow: 0.1))
      let tmid = (hi[k] + hi[j] + apex) / 3
      mesh.facet([hi[k], hi[j], apex], outward: tmid - shoulder, CraftFinish(tip, gloss: 0.95, glow: 0.35))
    }
  }

  // MARK: Feather

  func feather() {
    let len = path.length
    let shaftC = Self.mix(Self.white, ink, 0.18)
    let quill = len * 0.14
    spineTube(sides: 6, radius: { smp in
      max(self.size * 0.012, self.size * 0.045 * (1 - 0.8 * smp.s / max(len, 1e-4)))
    }, finish: { _, _ in CraftFinish(shaftC, gloss: 0.45) })

    let striped = r(0, 99) > 0.5
    let inner = Self.mix(ink, Self.white, 0.5)
    let edge = ink
    let tipC = tone(v: 0.7)
    let rows = min(120, max(8, Int(len / (size * 0.12))))
    // Splits in the vane, where barbs have come apart: a few gaps at seeded fractions.
    for sideSign in [Float(1), -1] {
      let widthScale: Float = sideSign > 0 ? 1 : 0.62
      var cuts: [Float] = [0]
      let nCuts = 1 + Int(r(sideSign > 0 ? 1 : 2, 98) * 3)
      for c in 0 ..< nCuts { cuts.append(0.25 + 0.65 * r(c, sideSign > 0 ? 97 : 96)) }
      cuts.append(1)
      cuts.sort()
      for c in 0 ..< cuts.count - 1 {
        let a = cuts[c] + (c > 0 ? 0.006 : 0), b = cuts[c + 1]
        guard b - a > 0.02 else { continue }
        let n = max(2, Int(Float(rows) * (b - a)))
        mesh.sheet(rows: n, cols: 3, { u, w in
          let x = a + (b - a) * u
          let s = quill + (len - quill) * x
          let smp = self.path.at(s)
          let shape = pow(sin(.pi * pow(x, 0.7)), 0.55) * (x > 0.9 ? 1 - (x - 0.9) * 4 : 1)
          let W = self.girth(smp) * 0.75 * widthScale * max(shape, 0)
          let side = simd_cross(smp.t, smp.hand) * sideSign
          let reach = w * W
          // Barbs sweep towards the tip and the vane cups a little.
          return smp.p + side * reach + smp.t * (reach * 0.55) - smp.hand * (reach * reach / max(self.size, 1e-4) * 0.35)
        }, finish: { u, w in
          let x = a + (b - a) * u
          var c = Self.mix(inner, edge, pow(w, 0.6))
          c = Self.mix(c, tipC, max(0, x - 0.7) * 1.6)
          if striped { c *= 0.82 + 0.18 * sin(x * len / self.size * 4) }
          return CraftFinish(c, gloss: 0.32, skin: .velvet, amount: 0.4)
        })
      }
    }
    // Down at the base of the vane.
    let downBase = path.at(quill)
    for k in 0 ..< 9 {
      let a = Float(k) / 9 * 2 * .pi + r(k, 95)
      let dir = simd_normalize(around(downBase, a) + downBase.t * 0.4)
      let pts = Self.spiral(from: downBase.p, dir: dir, axis: simd_cross(dir, downBase.t), step: size * 0.07,
                            turn: 0.35 * rs(k, 94), shrink: 0.92, count: 5)
      mesh.tube(pts, radii: [size * 0.012, size * 0.004], sides: 3) { _, _ in
        CraftFinish(Self.mix(inner, Self.white, 0.5), gloss: 0.1)
      }
    }
  }

  // MARK: Cloud

  func cloud() {
    let base = Self.mix(Self.white, ink, 0.3)
    let shadow = Self.tone(base, v: 0.74)
    func shade(_ dir: Vec3) -> CraftFinish {
      let k = simd_dot(dir, Self.worldUp) * 0.5 + 0.5
      return CraftFinish(Self.mix(shadow, base, k), gloss: 0.04, skin: .velvet, amount: 0.55)
    }
    var s: Float = 0
    var i = 0
    while s <= path.length, i < 2048, !mesh.isFull {
      let smp = path.at(s)
      let g = girth(smp) * taper(s, start: size * 0.6, end: size * 0.6, floor: 0.45)
      let R = g * (0.42 + 0.3 * r(i, 1))
      defer {
        s += R * 0.9
        i += 1
      }
      guard inWindow(s) else { continue }
      let c = smp.p + (smp.n * rs(i, 2) + smp.b * rs(i, 3)) * (R * 0.18)
      mesh.sphere(c, R, axis: Self.worldUp, stretch: 0.82, rows: 9, sides: 16, finish: shade)
      for k in 0 ..< 2 where r(i * 2 + k, 4) > 0.3 {
        let key = i * 2 + k
        let off = Self.worldUp * (R * (0.45 + 0.2 * r(key, 5))) + (smp.t * rs(key, 6) + smp.b * rs(key, 7)) * (R * 0.55)
        mesh.sphere(c + off, R * (0.45 + 0.25 * r(key, 8)), axis: Self.worldUp, stretch: 0.9, rows: 8, sides: 14,
                    finish: shade)
      }
    }
  }

  // MARK: Mushrooms

  func mushrooms() {
    let stemC = SIMD3<Float>(0.94, 0.9, 0.82)
    let gill = SIMD3<Float>(0.9, 0.82, 0.7)
    let spotC = SIMD3<Float>(0.98, 0.96, 0.92)
    for (i, s) in stations(every: size * 0.8, offset: size * 0.2) {
      let smp = path.at(s)
      let grow = growth(s, reach: size * 1.4, floor: 0.25)
      let count = 1 + Int(r(i, 1) * 2.7)
      for m in 0 ..< count {
        let key = i * 4 + m
        let g = girth(smp) * grow * (m == 0 ? 1 : 0.55 + 0.3 * r(key, 2))
        let up = simd_normalize(Self.worldUp + (smp.t * rs(key, 3) + smp.b * rs(key, 4)) * 0.28)
        let base = smp.p + (smp.t * rs(key, 5) + smp.b * rs(key, 6)) * (size * 0.3 * Float(min(m, 1)))
        let H = g * (0.55 + 0.7 * r(key, 7))
        let stemR = g * 0.085 * (0.8 + 0.4 * r(key, 8))
        let bend = (smp.b * rs(key, 9) + smp.t * rs(key, 10)) * (H * 0.12)
        let top = base + up * H + bend
        mesh.tube([base, base + up * (H * 0.5) + bend * 0.35, top], radii: [stemR * 1.25, stemR, stemR * 0.9],
                  sides: 7) { _, _ in CraftFinish(stemC, gloss: 0.15) }
        let Rc = H * (0.42 + 0.28 * r(key, 11))
        let dome: Float = 0.45 + 0.55 * r(key, 12)
        let capAxis = simd_normalize(up + bend / max(H, 1e-4))
        let profile: [(r: Float, h: Float)] = [
          (stemR, Rc * 0.04), (Rc * 0.55, -Rc * 0.02), (Rc * 0.95, -Rc * 0.05), (Rc * 1.0, Rc * 0.06),
          (Rc * 0.92, Rc * 0.3 * dome), (Rc * 0.7, Rc * 0.58 * dome), (Rc * 0.38, Rc * 0.76 * dome), (0, Rc * 0.82 * dome),
        ]
        let capC = tone(dh: 0.02 * rs(key, 13), v: 0.85 + 0.25 * r(key, 14))
        mesh.lathe(base: top, axis: capAxis, profile: profile, sides: 12, phase: r(key, 15) * 6.28) { j in
          j < 3 ? CraftFinish(gill, gloss: 0.1) : CraftFinish(Self.mix(capC, Self.tone(capC, v: 1.2), Float(j - 3) / 4), gloss: 0.38)
        }
        if r(key, 16) > 0.4 {
          let (e1, e2) = CraftMesh.basis(capAxis)
          for d in 0 ..< 7 {
            let a = r(key * 7 + d, 17) * 6.28
            let t = 0.3 + 0.55 * r(key * 7 + d, 18)
            // On the dome: between profile points 3...7 (rim to apex).
            let f = 3 + t * 4
            let j0 = min(Int(f), 6), w = f - Float(j0)
            let pr = profile[j0].r + (profile[j0 + 1].r - profile[j0].r) * w
            let ph = profile[j0].h + (profile[j0 + 1].h - profile[j0].h) * w
            let radial = e1 * cos(a) + e2 * sin(a)
            let p = top + radial * pr + capAxis * ph
            let nrm = simd_normalize(radial * (1 - t) + capAxis * (0.4 + t))
            mesh.sphere(p, Rc * 0.09, axis: nrm, stretch: 0.35, rows: 3, sides: 6) { _ in CraftFinish(spotC, gloss: 0.2) }
          }
        }
      }
    }
  }

  // MARK: Kelp

  func kelp() {
    let stipe = tone(s: 0.9, v: 0.62)
    spineTube(sides: 6, radius: { smp in
      max(self.size * 0.02, self.girth(smp) * 0.06) * self.taper(smp.s, start: 0, end: self.size, floor: 0.5)
    }, finish: { _, _ in CraftFinish(stipe, gloss: 0.4) })
    for (i, s) in stations(every: size * 0.7, offset: size * 0.4) {
      let smp = path.at(s)
      let grow = growth(s, reach: size * 2, floor: 0.2)
      let L = girth(smp) * (1.5 + 0.9 * r(i, 1)) * grow
      let sideSign: Float = i % 2 == 0 ? 1 : -1
      let out = around(smp, sideSign * (1.4 + 0.5 * rs(i, 2)))
      // The blades stream along the stroke, as if the current went the way the hand moved.
      let dir = simd_normalize(smp.t * 0.8 + out * 0.6)
      let c = tone(dh: 0.015 * rs(i, 3), v: 0.8 + 0.25 * r(i, 4))
      let edge = Self.tone(c, dh: 0.04, s: 0.85, v: 1.2)
      let bladder = smp.p + out * (size * 0.06)
      mesh.sphere(bladder, L * 0.07, axis: dir, stretch: 1.3, rows: 4, sides: 7) { _ in
        CraftFinish(Self.tone(c, dh: 0.03, v: 1.1), gloss: 0.5, skin: .wet, amount: 0.8)
      }
      leaf(base: bladder + dir * (L * 0.06), dir: dir, normal: smp.hand, length: L, width: L * 0.3, shape: .lance,
           curl: 0.1 * rs(i, 5), fold: 0.05, ruffle: 1, twist: 0.6 * rs(i, 6), rows: 9, cols: 4,
           finish: { u, x in CraftFinish(Self.mix(c, edge, max(x * 0.8, u * 0.5)), gloss: 0.45, skin: .translucent, amount: 0.75) })
    }
  }
}
