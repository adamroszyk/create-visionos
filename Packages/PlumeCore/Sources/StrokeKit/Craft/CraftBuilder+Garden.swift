// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// The Garden page: climbing roses, lavender, wildflowers, morning glory. Each mixes materials (`CraftSkin`): velvet
// petals, glossy leaves with wet dew, translucent trumpets and poppies, silvery felted leaves. Same rules as the other
// kinds (ink is the flower colour, elements anchored at arc lengths and emitted in their chunk).

import simd
import PlumeMath

extension CraftBuilder {
  // MARK: Climbing roses

  func roses() {
    let len = path.length
    let caneC = Self.mix(SIMD3<Float>(0.3, 0.42, 0.18), Self.bark, 0.35)
    let thornC = SIMD3<Float>(0.5, 0.24, 0.16)
    let leafC = SIMD3<Float>(0.2, 0.4, 0.16)
    let flush = SIMD3<Float>(0.55, 0.22, 0.16)
    func caneR(_ s: Float) -> Float {
      max(size * 0.03, girth(at: s) * 0.06) * taper(s, start: size * 0.3, end: size * 1.2, floor: 0.35)
    }
    spineTube(sides: 7, radius: { caneR($0.s) }, finish: { smp, a in
      // Green cane, browner and streaked towards the old wood at the start.
      let old = 1 - min(1, smp.s / (self.size * 6))
      let streak = 0.9 + 0.1 * sin(a * 2 * .pi * 2 + smp.s / self.size * 3)
      return CraftFinish(Self.mix(caneC, Self.bark, old * 0.5) * streak, gloss: 0.3)
    })
    // Thorns: hooked cones leaning back down the cane.
    for (i, s) in stations(every: size * 0.32, offset: size * 0.15) {
      let smp = path.at(s)
      let rr = caneR(s)
      let out = around(smp, r(i, 1) * 6.28)
      let base = smp.p + out * (rr * 0.8)
      let tip = base + simd_normalize(out - smp.t * 0.45) * (rr * 1.6 + size * 0.03)
      mesh.rod(base, tip, r0: rr * 0.45, r1: rr * 0.04, sides: 4, CraftFinish(thornC, gloss: 0.1))
    }
    for (i, s) in stations(every: size * 0.8, offset: size * 0.4) {
      let smp = path.at(s)
      let g = girth(smp)
      let grow = growth(s, reach: size * 2.5, floor: 0.2)
      let up = upish(smp)
      let sideSign: Float = i % 2 == 0 ? 1 : -1
      let out = around(smp, sideSign * (1.2 + 0.4 * rs(i, 2)))
      // A compound leaf: a rachis with a terminal leaflet and two pairs, young ones flushed red.
      let rachisDir = simd_normalize(out * 0.8 + smp.t * 0.45 + up * 0.25)
      let RL = g * 0.7 * grow
      let rachisEnd = smp.p + rachisDir * RL
      mesh.rod(smp.p, rachisEnd, r0: caneR(s) * 0.35, r1: caneR(s) * 0.15, sides: 3, caps: false,
               CraftFinish(caneC, gloss: 0.25))
      let young = 1 - grow
      let lc = Self.mix(vary(leafC, i, hue: 0.03, sat: 0.15, val: 0.2), flush, young * 0.7)
      let side = simd_normalize(simd_cross(rachisDir, up))
      for k in 0 ..< 5 {
        let key = i * 8 + k
        let pair = Float(k / 2)
        let at = k == 4 ? rachisEnd : smp.p + rachisDir * (RL * (0.4 + 0.3 * pair))
        let sgn: Float = k == 4 ? 0 : (k % 2 == 0 ? 1 : -1)
        let d = simd_normalize(rachisDir * (k == 4 ? 1 : 0.55) + side * sgn + up * 0.1)
        let L = g * (k == 4 ? 0.5 : 0.42) * grow * (0.9 + 0.2 * r(key, 3))
        let c = Self.tone(lc, v: 0.9 + 0.2 * r(key, 4))
        let vein = Self.mix(c, SIMD3(0.7, 0.8, 0.5), 0.35)
        leaf(base: at, dir: d, normal: up, length: L, width: L * 0.72, shape: .serrated, curl: -0.12, fold: 0.25,
             twist: 0.2 * rs(key, 5), rows: 5, cols: 3,
             finish: { u, x in CraftFinish(x < 0.15 ? vein : Self.mix(Self.tone(c, v: 0.85), c, u), gloss: 0.62) },
             back: { _, _ in CraftFinish(Self.tone(c, s: 0.75, v: 1.05), gloss: 0.12) })
        // Dew: a few clear beads sitting on the leaflets.
        if r(key, 6) > 0.8, grow > 0.7 {
          let nrm = CraftPath.perpendicular(up, to: d) ?? up
          mesh.sphere(at + d * (L * (0.35 + 0.25 * r(key, 7))) + nrm * (L * 0.06), L * (0.06 + 0.05 * r(key, 8)),
                      axis: nrm, stretch: 0.75, rows: 4, sides: 8) { _ in
            CraftFinish(Self.mix(c, Self.white, 0.55), gloss: 0.85, skin: .wet)
          }
        }
      }
      // Flowers on the other side: open roses, half-open, buds and now and then a hip.
      guard r(i, 9) > 0.15 else { continue }
      let fout = simd_normalize(-out * 0.7 + up * 0.6 + smp.t * 0.25)
      let stalk = smp.p + fout * (g * 0.28 * grow)
      mesh.rod(smp.p, stalk, r0: caneR(s) * 0.4, r1: caneR(s) * 0.25, sides: 4, caps: false, CraftFinish(caneC, gloss: 0.25))
      let color = scheme(i, [0, 0.025, -0.03], fallback: [SIMD3(0.98, 0.95, 0.88), SIMD3(0.98, 0.78, 0.76),
                                                            SIMD3(0.96, 0.9, 0.7)])
      let c = vary(color, i, hue: 0.02, sat: 0.12, val: 0.12, k: 3)
      let kind = r(i, 10)
      let R = g * (0.46 + 0.12 * r(i, 11)) * grow
      if grow < 0.5 || kind < 0.25 {
        roseBud(at: stalk, face: fout, R: R * 0.55, color: c, key: i)
      } else if kind > 0.92 {
        // A hip: glossy, with the dried sepals as a crown.
        let hipC = SIMD3<Float>(0.88, 0.3, 0.1)
        mesh.sphere(stalk + fout * (R * 0.3), R * 0.3, axis: fout, stretch: 1.25, rows: 6, sides: 10) { _ in
          CraftFinish(hipC, gloss: 0.72)
        }
        sepals(at: stalk + fout * (R * 0.66), face: fout, length: R * 0.25, color: Self.tone(Self.bark, v: 0.8),
               key: i, back: true)
      } else {
        roseBloom(at: stalk, face: fout, R: R, color: c, open: 0.5 + 0.5 * r(i, 12), key: i)
      }
    }
    guard includesEnd else { return }
    let end = path.at(len)
    roseBud(at: end.p, face: end.t, R: size * 0.1, color: tone(s: 1.1, v: 0.75), key: 7_777)
  }

  /// A rose: cupped petals in a golden-angle spiral, tight and upright at the heart, opening and turning back outside.
  /// Velvet, deeper at the heart and the base of each petal.
  private func roseBloom(at center: Vec3, face: Vec3, R: Float, color c: SIMD3<Float>, open: Float, key: Int) {
    let f = simd_normalize(face)
    let (e1, e2) = CraftMesh.basis(f)
    let n = 13
    let deep = Self.tone(c, s: 1.1, v: 0.55)
    let edge = Self.tone(c, s: 0.85, v: 1.12)
    mesh.sphere(center, R * 0.2, axis: f, stretch: 0.8, rows: 3, sides: 6) { _ in
      CraftFinish(SIMD3(0.3, 0.45, 0.2), gloss: 0.3)
    }
    sepals(at: center, face: f, length: R * 0.55, color: SIMD3(0.24, 0.42, 0.18), key: key, back: true)
    for k in 0 ..< n {
      let t = Float(k) / Float(n - 1)
      let a = Float(k) * 2.39996 + r(key, 20) * 6.28
      let radial = e1 * cos(a) + e2 * sin(a)
      // Inner petals stand up and wrap the heart; outer ones open out and roll back.
      let tilt = 0.12 + t * (0.5 + 0.9 * open)
      let dir = simd_normalize(f * cos(tilt) + radial * sin(tilt))
      let inward = simd_normalize(f * sin(tilt) - radial * cos(tilt))
      let L = R * (0.38 + 0.62 * pow(t, 0.8))
      let pc = vary(c, key * 20 + k, hue: 0.008, sat: 0.05, val: 0.07, k: 5)
      let shade = 0.75 + 0.25 * t
      leaf(base: center + radial * (R * 0.06 * t) + f * (R * 0.05 * (1 - t)), dir: dir, normal: inward, length: L,
           width: L * (0.95 + 0.2 * t), shape: .petal, curl: 0.35 - t * (0.35 + 0.35 * open), fold: 0.45 - 0.2 * t,
           rows: t > 0.5 ? 5 : 4, cols: t > 0.5 ? 4 : 3,
           finish: { u, x in
             let body = Self.mix(deep, pc, Self.smooth(0, 0.6, u))
             return CraftFinish(Self.mix(body, edge, Self.smooth(0.7, 1, max(u, x * 0.9)) * 0.5) * shade, gloss: 0.15,
                                skin: .velvet, amount: 0.85)
           },
           back: { u, _ in CraftFinish(Self.mix(Self.tone(pc, v: 0.8), edge, u * 0.6), gloss: 0.12, skin: .velvet,
                                       amount: 0.6) })
    }
  }

  /// A rosebud: a velvet teardrop, the petals' spiral showing at the tip, held by sepals.
  private func roseBud(at base: Vec3, face: Vec3, R: Float, color c: SIMD3<Float>, key: Int) {
    let f = simd_normalize(face)
    let (e1, e2) = CraftMesh.basis(f)
    mesh.sphere(base + f * (R * 0.9), R * 0.55, axis: f, stretch: 1.7, rows: 7, sides: 10) { dir in
      let h = simd_dot(dir, f)
      let a = atan2(simd_dot(dir, e2), simd_dot(dir, e1))
      // Wrapped petal edges spiral up to the tip.
      let wrap = pow(abs(sin(a * 1.5 + h * 4)), 6) * Self.smooth(0, 0.9, h)
      return CraftFinish(Self.mix(Self.tone(c, s: 1.1, v: 0.7), Self.tone(c, s: 0.9, v: 1.1), wrap * 0.6 + max(h, 0) * 0.3),
                         gloss: 0.15, skin: .velvet, amount: 0.8)
    }
    sepals(at: base + f * (R * 0.2), face: f, length: R * 1.4, color: SIMD3(0.26, 0.44, 0.2), key: key, back: false)
  }

  /// Five slim green sepals round a flower's base: folded back under a bloom, hugging a bud.
  private func sepals(at center: Vec3, face: Vec3, length L: Float, color: SIMD3<Float>, key: Int, back: Bool) {
    let (e1, e2) = CraftMesh.basis(face)
    for k in 0 ..< 5 {
      let a = Float(k) / 5 * 2 * .pi + r(key, 30) * 6.28
      let radial = e1 * cos(a) + e2 * sin(a)
      let dir = simd_normalize(radial + face * (back ? -0.5 : 1.6))
      leaf(base: center, dir: dir, normal: back ? face : -radial, length: L, width: L * 0.28, shape: .lance,
           curl: back ? -0.3 : 0.25, fold: 0.1, rows: 3, cols: 1,
           finish: { u, _ in CraftFinish(Self.tone(color, v: 0.85 + 0.3 * u), gloss: 0.3) })
    }
  }

  // MARK: Lavender

  func lavender() {
    let sage = SIMD3<Float>(0.5, 0.6, 0.46)
    let stemC = SIMD3<Float>(0.45, 0.55, 0.36)
    let calyx = SIMD3<Float>(0.42, 0.36, 0.5)
    for (i, s) in stations(every: size * 0.65, offset: size * 0.3) {
      let smp = path.at(s)
      let g = girth(smp) * taper(s, start: size * 0.4, end: size * 0.6, floor: 0.5)
      let grow = growth(s, reach: size * 2.5, floor: 0.2)
      let root = smp.p + smp.b * (rs(i, 1) * size * 0.15)
      let bloom = scheme(i, [0, 0.03, -0.04], fallback: [SIMD3(0.55, 0.42, 0.82), SIMD3(0.42, 0.3, 0.72),
                                                         SIMD3(0.78, 0.72, 0.9)])
      // A mound of narrow felted leaves, silvery from their down.
      for k in 0 ..< 7 {
        let key = i * 16 + k
        let a = Float(k) / 7 * 6.28 + r(key, 2)
        let out = CraftMesh.horizontal(around(smp, a), fallback: smp.b)
        let d = simd_normalize(out * (0.5 + 0.4 * r(key, 3)) + Self.worldUp * (0.9 + 0.6 * r(key, 4)))
        let L = g * (0.6 + 0.35 * r(key, 5)) * grow
        let c = vary(sage, key, hue: 0.02, sat: 0.2, val: 0.12)
        leaf(base: root, dir: d, normal: Self.worldUp, length: L, width: L * 0.13, shape: .lance, curl: -0.3, fold: 0.3,
             rows: 3, cols: 1, finish: { u, _ in CraftFinish(Self.tone(c, v: 0.6 + 0.25 * u), gloss: 0.1, skin: .velvet,
                                                               amount: 0.4) })
      }
      // Stems fanning out of the clump, each with a whorled spike.
      let stems = 4 + Int(r(i, 6) * 3)
      for k in 0 ..< stems {
        let key = i * 16 + k
        let a = Float(k) / Float(stems) * 6.28 + r(key, 7) * 1.5
        let out = CraftMesh.horizontal(around(smp, a), fallback: smp.b)
        let lean = 0.15 + 0.3 * r(key, 8)
        let H = g * (1.6 + 1.1 * r(key, 9)) * grow
        let top = root + simd_normalize(Self.worldUp + out * lean) * H
        let mid = root + Self.worldUp * (H * 0.5) + out * (H * lean * 0.35)
        mesh.tube([root, mid, top], radii: [g * 0.025, g * 0.02, g * 0.015], sides: 3, caps: false) { _, _ in
          CraftFinish(stemC, gloss: 0.2)
        }
        guard grow > 0.3 else { continue }
        let axis = simd_normalize(top - mid)
        let (e1, e2) = CraftMesh.basis(axis)
        let spike = H * (0.32 + 0.1 * r(key, 10))
        let fc = vary(bloom, key, hue: 0.025, sat: 0.12, val: 0.15, k: 2)
        let whorls = 5
        for w in 0 ..< whorls {
          // Whorls crowd together towards the tip; the lowest stand apart.
          let t = Float(w) / Float(whorls - 1)
          let at = top - axis * (spike * pow(1 - t, 1.4))
          let fr = g * 0.05 * (1.1 - 0.5 * t)
          let wc = Self.tone(fc, s: 1 + 0.15 * t, v: 1.05 - 0.3 * t)
          for q in 0 ..< 3 {
            let qa = Float(q) / 3 * 6.28 + Float(w) * 1.05
            let p = at + (e1 * cos(qa) + e2 * sin(qa)) * (fr * 0.9)
            mesh.sphere(p, fr * 1.2, axis: axis, stretch: 1.25, rows: 2, sides: 5) { dir in
              // Calyx grey-violet below, the floret opening at the top.
              CraftFinish(Self.mix(calyx, wc, Self.smooth(-0.6, 0.5, simd_dot(dir, axis))), gloss: 0.15, skin: .velvet,
                          amount: 0.9)
            }
          }
        }
        mesh.sphere(top + axis * (g * 0.03), g * 0.035, axis: axis, stretch: 1.6, rows: 2, sides: 5) { _ in
          CraftFinish(Self.tone(fc, s: 1.1, v: 0.6), gloss: 0.15, skin: .velvet, amount: 0.9)
        }
      }
    }
  }

  // MARK: Wildflowers

  func wildflowers() {
    let rootC = SIMD3<Float>(0.24, 0.36, 0.14)
    let grassC = SIMD3<Float>(0.45, 0.66, 0.26)
    let stemC = SIMD3<Float>(0.34, 0.52, 0.22)
    // Grass between the flowers, natural green whatever the ink.
    for (i, s) in stations(every: size * 0.09) {
      let smp = path.at(s)
      let g = girth(smp) * taper(s, start: size * 0.3, end: size * 0.6, floor: 0.35)
      let base = smp.p + smp.b * (rs(i, 1) * size * 0.25) + smp.t * (rs(i, 14) * size * 0.05)
      let H = g * (0.6 + 1.0 * r(i, 3))
      let lean = simd_normalize(Self.worldUp + (smp.t * rs(i, 4) + smp.b * rs(i, 5)) * 0.45)
      let bend = simd_normalize(smp.t * rs(i, 6) + smp.b * rs(i, 7) + Self.worldUp * 0.01)
      let droop = 0.15 + 0.35 * r(i, 8)
      let W = size * 0.075 * (0.7 + 0.6 * r(i, 9))
      let face = simd_normalize(simd_cross(lean, Self.rotate(smp.b, around: lean, by: r(i, 10) * 3)))
      let widthDir = simd_cross(face, lean)
      let tipC = Self.tone(vary(grassC, i, hue: 0.04, sat: 0.2, val: 0.2), v: 1.1)
      mesh.sheet(rows: 3, cols: 1, { u, w in
        base + lean * (H * u) + bend * (H * droop * u * u) + widthDir * ((w - 0.5) * W * Self.leafWidth(.blade, u))
          + face * (abs(w - 0.5) * W * 0.25)
      }, finish: { u, _ in CraftFinish(Self.mix(rootC, tipC, pow(u, 0.7)), gloss: 0.18, skin: .translucent, amount: 0.3) })
    }
    // Flowers of several kinds and heights, coloured round the ink.
    for (i, s) in stations(every: size * 0.38, offset: size * 0.2) {
      let smp = path.at(s)
      let g = girth(smp) * taper(s, start: size * 0.3, end: size * 0.5, floor: 0.4)
      let grow = growth(s, reach: size * 2, floor: 0.2)
      let base = smp.p + smp.b * (rs(i, 1) * size * 0.3)
      let H = g * (1.0 + 1.5 * r(i, 2)) * grow
      let lean = simd_normalize(Self.worldUp + (smp.t * rs(i, 3) + smp.b * rs(i, 4)) * 0.3)
      let nod = simd_normalize(CraftMesh.horizontal(smp.b * rs(i, 5) + smp.t * rs(i, 6), fallback: smp.b))
      let top = base + lean * H
      let face = simd_normalize(Self.worldUp * 0.7 + nod * (0.5 + 0.5 * r(i, 7)))
      mesh.tube([base, base + lean * (H * 0.5) + nod * (H * 0.03), top], radii: [g * 0.025, g * 0.02, g * 0.017],
                sides: 4, caps: false) { _, _ in CraftFinish(stemC, gloss: 0.2) }
      // A leaf or two on the stem.
      for k in 0 ..< 1 + Int(r(i, 8) * 2) {
        let at = base + lean * (H * (0.2 + 0.25 * Float(k)))
        let out = CraftMesh.horizontal(around(smp, Float(k) * 3 + r(i, 9) * 6), fallback: smp.b)
        let L = g * 0.4 * grow
        leaf(base: at, dir: simd_normalize(out + Self.worldUp * 0.5), normal: Self.worldUp, length: L, width: L * 0.25,
             shape: .lance, curl: -0.3, rows: 3, cols: 1,
             finish: { u, _ in CraftFinish(Self.tone(stemC, v: 0.8 + 0.25 * u), gloss: 0.25, skin: .translucent, amount: 0.25) })
      }
      let color = scheme(i, [0, 0.1, -0.06, 0.62, 0.15],
                         fallback: [SIMD3(0.9, 0.16, 0.1), SIMD3(0.3, 0.45, 0.92), SIMD3(0.98, 0.84, 0.2),
                                    SIMD3(0.96, 0.95, 0.92), SIMD3(0.92, 0.5, 0.7)])
      let c = vary(color, i, hue: 0.02, sat: 0.1, val: 0.1, k: 4)
      let P = g * (0.32 + 0.1 * r(i, 10)) * grow
      guard grow > 0.4 else {
        mesh.sphere(top, P * 0.35, axis: face, stretch: 1.4, rows: 3, sides: 6) { _ in CraftFinish(stemC, gloss: 0.25) }
        continue
      }
      switch Int(r(i, 11) * 4) {
      case 0: poppy(at: top, face: face, P: P * 1.15, color: c, key: i)
      case 1: daisy(at: top, face: face, P: P, tint: c, key: i)
      case 2: cornflower(at: top, face: face, P: P * 0.8, color: c, key: i)
      default: buttercup(at: top, face: face, P: P * 0.75, color: c, key: i)
      }
    }
  }

  /// Four crinkled, translucent cupped petals with a dark blotch at the base, a seed pod and its crown.
  private func poppy(at c: Vec3, face: Vec3, P: Float, color: SIMD3<Float>, key: Int) {
    let (e1, e2) = CraftMesh.basis(face)
    let blotch = SIMD3<Float>(0.08, 0.06, 0.06)
    for p in 0 ..< 4 {
      let a = Float(p) / 4 * 6.28 + r(key, 20) * 6.28 + (p % 2 == 0 ? 0 : 0.2)
      let radial = e1 * cos(a) + e2 * sin(a)
      let dir = simd_normalize(radial + face * (p < 2 ? 0.9 : 0.6))
      let pc = vary(color, key * 10 + p, hue: 0.01, sat: 0.05, val: 0.08, k: 6)
      leaf(base: c, dir: dir, normal: simd_normalize(face - radial * 0.4), length: P, width: P * 1.15, shape: .petal,
           curl: 0.3, fold: 0.3, ruffle: 0.7, rows: 6, cols: 5,
           finish: { u, x in
             let k = Self.smooth(0.12, 0.28, u + x * 0.06)
             return CraftFinish(Self.mix(blotch, Self.mix(Self.tone(pc, v: 0.85), pc, u), k), gloss: 0.3, skin: .translucent,
                                amount: 0.9)
           },
           back: { u, _ in CraftFinish(Self.tone(pc, s: 0.9, v: 0.8 + 0.2 * u), gloss: 0.2, skin: .translucent, amount: 0.9) })
    }
    mesh.sphere(c + face * (P * 0.15), P * 0.17, axis: face, stretch: 1.1, rows: 4, sides: 8) { _ in
      CraftFinish(SIMD3(0.45, 0.55, 0.38), gloss: 0.35)
    }
    mesh.sphere(c + face * (P * 0.33), P * 0.12, axis: face, stretch: 0.3, rows: 2, sides: 8) { _ in
      CraftFinish(SIMD3(0.2, 0.16, 0.24), gloss: 0.2, skin: .velvet)
    }
  }

  /// A white daisy faintly tinted by the ink: a ring of narrow rays round a domed golden disc.
  private func daisy(at c: Vec3, face: Vec3, P: Float, tint: SIMD3<Float>, key: Int) {
    let (e1, e2) = CraftMesh.basis(face)
    let rayC = Self.mix(Self.white, tint, 0.12)
    let rays = 14
    for p in 0 ..< rays {
      let a = Float(p) / Float(rays) * 6.28 + r(key, 21) * 6.28
      let radial = e1 * cos(a) + e2 * sin(a)
      let dir = simd_normalize(radial + face * (0.1 + 0.15 * rs(key * 20 + p, 22)))
      leaf(base: c + radial * (P * 0.15), dir: dir, normal: face, length: P * (0.9 + 0.15 * r(key * 20 + p, 23)),
           width: P * 0.22, shape: .lance, curl: -0.1, fold: 0.15, rows: 3, cols: 1,
           finish: { u, _ in CraftFinish(Self.mix(Self.mix(rayC, tint, 0.3), rayC, Self.smooth(0, 0.5, u)), gloss: 0.25,
                                         skin: .translucent, amount: 0.6) })
    }
    mesh.sphere(c + face * (P * 0.05), P * 0.24, axis: face, stretch: 0.55, rows: 4, sides: 10) { dir in
      CraftFinish(Self.mix(SIMD3(0.85, 0.55, 0.06), SIMD3(1, 0.82, 0.2), simd_dot(dir, face) * 0.5 + 0.5), gloss: 0.2,
                  skin: .velvet, amount: 0.6)
    }
  }

  /// A cornflower: a ring of frilled funnel florets round a darker heart.
  private func cornflower(at c: Vec3, face: Vec3, P: Float, color: SIMD3<Float>, key: Int) {
    let (e1, e2) = CraftMesh.basis(face)
    mesh.sphere(c - face * (P * 0.15), P * 0.22, axis: face, stretch: 1.2, rows: 3, sides: 6) { _ in
      CraftFinish(SIMD3(0.35, 0.45, 0.3), gloss: 0.2)
    }
    for p in 0 ..< 9 {
      let a = Float(p) / 9 * 6.28 + r(key, 24) * 6.28
      let radial = e1 * cos(a) + e2 * sin(a)
      let dir = simd_normalize(radial + face * 0.45)
      leaf(base: c, dir: dir, normal: face, length: P, width: P * 0.55, shape: .serrated, curl: 0.15, fold: 0.4,
           ruffle: 0.6, rows: 4, cols: 2,
           finish: { u, _ in CraftFinish(Self.mix(Self.tone(color, s: 1.1, v: 0.5), color, Self.smooth(0.2, 0.7, u)),
                                         gloss: 0.2, skin: .velvet, amount: 0.5) })
    }
    mesh.sphere(c + face * (P * 0.12), P * 0.18, axis: face, stretch: 0.8, rows: 3, sides: 6) { _ in
      CraftFinish(Self.tone(color, dh: 0.05, s: 1.1, v: 0.35), gloss: 0.2, skin: .velvet)
    }
  }

  /// A buttercup: five cupped petals with a lacquered shine, a ring of stamens.
  private func buttercup(at c: Vec3, face: Vec3, P: Float, color: SIMD3<Float>, key: Int) {
    let (e1, e2) = CraftMesh.basis(face)
    for p in 0 ..< 5 {
      let a = Float(p) / 5 * 6.28 + r(key, 25) * 6.28
      let radial = e1 * cos(a) + e2 * sin(a)
      leaf(base: c, dir: simd_normalize(radial + face * 0.8), normal: simd_normalize(face - radial * 0.5), length: P,
           width: P * 1.0, shape: .petal, curl: 0.45, fold: 0.3, rows: 4, cols: 3,
           finish: { u, _ in CraftFinish(Self.mix(Self.tone(color, v: 0.8), Self.tone(color, s: 0.9, v: 1.1), u), gloss: 0.8) },
           back: { _, _ in CraftFinish(Self.tone(color, s: 0.7, v: 0.85), gloss: 0.3) })
    }
    mesh.sphere(c + face * (P * 0.12), P * 0.2, axis: face, stretch: 0.7, rows: 3, sides: 8) { _ in
      CraftFinish(Self.tone(color, dh: 0.03, v: 0.75), gloss: 0.3, skin: .velvet)
    }
  }

  // MARK: Morning glory

  func morningGlory() {
    let len = path.length
    let vineC = SIMD3<Float>(0.36, 0.5, 0.22)
    let leafC = SIMD3<Float>(0.26, 0.52, 0.2)
    func vineR(_ smp: CraftPath.Sample) -> Float {
      max(size * 0.025, girth(smp) * 0.05) * taper(smp.s, start: size * 0.3, end: size * 0.9, floor: 0.4)
    }
    // The vine twines round the stroke as round a cane.
    func twine(_ smp: CraftPath.Sample) -> Vec3 { around(smp, smp.s / size * 2.4) * (girth(smp) * 0.09) }
    offsetTube(from: 0, to: len, step: size * 0.12, sides: 5, offset: twine, radius: vineR, finish: { smp, a in
      CraftFinish(Self.tone(vineC, v: 0.9 + 0.15 * sin(a * 6.28 * 2 + smp.s * 7)), gloss: 0.3)
    })
    for (i, s) in stations(every: size * 0.7, offset: size * 0.35) {
      let smp = path.at(s)
      let g = girth(smp)
      let grow = growth(s, reach: size * 2.4, floor: 0.2)
      let at = smp.p + twine(smp)
      let up = upish(smp)
      let sideSign: Float = i % 2 == 0 ? 1 : -1
      let out = around(smp, sideSign * (1.3 + 0.4 * rs(i, 1)))
      // Heart leaves on long stalks, turned to the light; thin enough to glow through.
      let stalkEnd = at + simd_normalize(out + up * 0.4) * (g * 0.3 * grow)
      mesh.rod(at, stalkEnd, r0: vineR(smp) * 0.5, r1: vineR(smp) * 0.35, sides: 3, caps: false,
               CraftFinish(vineC, gloss: 0.25))
      let L = g * (0.75 + 0.2 * r(i, 2)) * grow
      let lc = vary(leafC, i, hue: 0.03, sat: 0.15, val: 0.18)
      let vein = Self.mix(lc, SIMD3(0.75, 0.85, 0.55), 0.4)
      leaf(base: stalkEnd, dir: simd_normalize(out * 0.6 + smp.t * 0.4 - up * 0.15), normal: up, length: L,
           width: L * 0.95, shape: .heart, curl: -0.18, fold: 0.18, twist: 0.2 * rs(i, 3), rows: 8, cols: 6,
           finish: { u, x in CraftFinish(x < 0.12 ? vein : Self.mix(Self.tone(lc, v: 0.85), lc, u), gloss: 0.4,
                                         skin: .translucent, amount: 0.3) },
           back: { _, x in CraftFinish(x < 0.12 ? vein : Self.tone(lc, s: 0.7, v: 1.15), gloss: 0.12, skin: .translucent,
                                       amount: 0.3) })
      // Tendrils curl off now and then.
      if i % 4 == 2, len - s > size * 1.2 {
        let d = simd_normalize(-out * 0.6 + smp.t * 0.8)
        let pts = Self.spiral(from: at, dir: d, axis: simd_normalize(simd_cross(d, up)), step: size * 0.1, turn: 0.6,
                              shrink: 0.9, count: 12)
        mesh.tube(pts, radii: pts.indices.map { vineR(smp) * 0.35 * (1 - Float($0) / Float(pts.count) * 0.7) }, sides: 3,
                  up: up) { _, _ in CraftFinish(vineC, gloss: 0.25) }
      }
      // Trumpets on the other side, and furled buds near the tip.
      guard r(i, 4) > 0.35 else { continue }
      let color = scheme(i, [0, 0.07, 0.15], fallback: [SIMD3(0.35, 0.55, 0.95), SIMD3(0.55, 0.3, 0.82),
                                                         SIMD3(0.92, 0.42, 0.66)])
      let c = vary(color, i, hue: 0.02, sat: 0.1, val: 0.1, k: 2)
      let face = simd_normalize(-out * 0.8 + up * 0.6 + smp.t * 0.2)
      let base = at - out * vineR(smp)
      let R = g * (0.42 + 0.1 * r(i, 5))
      if grow < 0.55 || r(i, 6) < 0.25 {
        furledBud(at: base, face: face, R: R * max(grow, 0.5), color: c)
      } else {
        trumpet(at: base, face: face, R: R * grow, color: c, key: i)
      }
    }
    guard includesEnd else { return }
    let end = path.at(len)
    mesh.sphere(end.p + twine(end) + end.t * (size * 0.04), size * 0.05, axis: end.t, stretch: 1.8, rows: 3, sides: 6) { _ in
      CraftFinish(Self.tone(vineC, v: 1.15), gloss: 0.3)
    }
  }

  /// A morning-glory trumpet: a slim tube flaring to a wide bell, a five-pointed pale star inside and a white throat,
  /// thin enough for light to come through.
  private func trumpet(at base: Vec3, face: Vec3, R: Float, color c: SIMD3<Float>, key: Int) {
    let f = simd_normalize(face)
    let (e1, e2) = CraftMesh.basis(f)
    let throat = SIMD3<Float>(0.98, 0.96, 0.85)
    let outside = Self.tone(c, s: 0.8, v: 0.95)
    let phase = r(key, 40) * 6.28
    func radius(_ u: Float) -> Float { R * (0.06 + 0.94 * pow(u, 2.6)) }
    func height(_ u: Float) -> Float { R * (1.1 * u - 0.15 * pow(u, 4)) }
    // Front faces in (into the trumpet), back faces out (see CraftMesh.sheet).
    mesh.sheet(rows: 7, cols: 20, { u, w in
      let a = w * 2 * .pi + phase
      // The rim is softly pentagonal: five shallow points where the midribs end.
      let rim = 1 + 0.06 * cos(5 * a) * pow(u, 4)
      return base + f * height(u) + (e1 * cos(a) + e2 * sin(a)) * (radius(u) * rim)
    }, finish: { u, w in
      let star = pow(abs(cos(5 * .pi * w)), 10) * Self.smooth(0.3, 0.9, u)
      let body = Self.mix(throat, c, Self.smooth(0.4, 0.85, u))
      return CraftFinish(Self.mix(body, Self.mix(c, Self.white, 0.6), star), gloss: 0.3, skin: .translucent, amount: 0.85)
    }, back: { u, w in
      let rib = pow(abs(cos(5 * .pi * w)), 8)
      return CraftFinish(Self.mix(Self.mix(throat, outside, Self.smooth(0.2, 0.8, u)), Self.white, rib * 0.4), gloss: 0.2,
                         skin: .translucent, amount: 0.85)
    })
    // Green calyx at the base.
    sepals(at: base, face: f, length: R * 0.35, color: SIMD3(0.3, 0.48, 0.2), key: key, back: false)
  }

  /// A furled bud: a slim cone twisted shut, its colour spiralling up in stripes.
  private func furledBud(at base: Vec3, face: Vec3, R: Float, color c: SIMD3<Float>) {
    let f = simd_normalize(face)
    let (e1, e2) = CraftMesh.basis(f)
    mesh.sphere(base + f * (R * 0.5), R * 0.16, axis: f, stretch: 3.2, rows: 7, sides: 8) { dir in
      let a = atan2(simd_dot(dir, e2), simd_dot(dir, e1))
      let stripe = 0.5 + 0.5 * sin(5 * a + 7 * simd_dot(dir, f))
      return CraftFinish(Self.mix(Self.tone(c, s: 1.1, v: 0.6), Self.mix(c, Self.white, 0.4), stripe * 0.7), gloss: 0.25,
                         skin: .translucent, amount: 0.6)
    }
    sepals(at: base, face: f, length: R * 0.3, color: SIMD3(0.3, 0.48, 0.2), key: Int(R * 1000), back: false)
  }
}
