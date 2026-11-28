// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// The Forest page: pine bough, autumn leaves, moss, oak branch. Layered materials (CraftSkin): waxy needles and wet
// resin on the pine, leaves lit through from behind, velvet moss with glossy wet capsules, glossy acorns in rough cups.
// Same rules as the others (ink is the living colour, elements anchored at arc lengths and emitted in their chunk).

import simd
import PlumeMath

extension CraftBuilder {
  // MARK: Pine bough

  func pine() {
    let len = path.length
    let barkC = SIMD3<Float>(0.33, 0.24, 0.18)
    let needleC = ink
    let fresh = inkIsNeutral ? SIMD3<Float>(0.62, 0.78, 0.36) : tone(dh: 0.05, s: 0.75, v: 1.35)
    let boughR: (Float) -> Float = { s in
      max(self.size * 0.025, self.girth(at: s) * 0.07) * self.taper(s, start: self.size * 0.2, end: self.size * 2,
                                                                   floor: 0.35)
    }
    spineTube(sides: 7, radius: { boughR($0.s) }, finish: { smp, a in
      // Scaly bark: flakes as a broken stripe pattern round and along the bough.
      let flake = 0.82 + 0.18 * sin(a * 2 * .pi * 4 + sin(smp.s / self.size * 7) * 2)
      return CraftFinish(barkC * flake, gloss: 0.1)
    })

    // Needles straight off the bough, all round, swept forward.
    for (i, s) in stations(every: size * 0.1, offset: size * 0.05) {
      let smp = path.at(s)
      let g = girth(smp)
      let young = 1 - min(1, (len - s) / (size * 1.2))
      for k in 0 ..< 2 {
        let key = i * 2 + k
        let a = Float(key) * 2.39996 + r(key, 1) * 0.5
        let out = around(smp, a)
        let L = g * (0.4 + 0.14 * r(key, 2)) * taper(s, start: size * 0.3, end: 0, floor: 0.3) *
          (1 - 0.45 * young)
        needle(from: smp.p + out * boughR(s) * 0.7, dir: simd_normalize(out + smp.t * 0.75), length: L,
               color: Self.mix(vary(needleC, key, hue: 0.02, sat: 0.1, val: 0.22), fresh, young), young: young,
               key: key)
      }
    }

    // Side twigs, alternating, each a spray of needles that ends in pale new growth.
    for (i, s) in stations(every: size * 0.42, offset: size * 0.3, endMargin: size * 0.3) {
      let smp = path.at(s)
      let g = girth(smp)
      let grow = growth(s, reach: size * 2.5, floor: 0.25)
      let sgn: Float = i % 2 == 0 ? 1 : -1
      let up = upish(smp)
      let side = simd_cross(smp.t, up)
      let out = simd_normalize(side * sgn + smp.t * (0.55 + 0.3 * r(i, 1)) + up * (0.25 * rs(i, 2)))
      let T = g * (1.1 + 0.6 * r(i, 3)) * grow
      let br = boughR(s)
      let bendDir = up * (0.12 + 0.1 * rs(i, 4))
      let pts = (0 ... 4).map { k -> Vec3 in
        let t = Float(k) / 4
        return smp.p + out * (T * t) + bendDir * (T * t * t)
      }
      mesh.tube(pts, radii: pts.indices.map { br * (0.5 - 0.35 * Float($0) / 4) }, sides: 4, capStart: false,
                up: up) { _, _ in CraftFinish(barkC * 1.1, gloss: 0.1) }
      let count = Int(10 + 9 * grow)
      for n in 0 ..< count {
        let key = 100_000 + i * 64 + n
        let t = (Float(n) + 0.5) / Float(count)
        let at = smp.p + out * (T * t) + bendDir * (T * t * t)
        let dirT = simd_normalize(out + bendDir * (2 * t))
        let a = Float(n) * 2.39996 + r(key, 5)
        let (e1, e2) = CraftMesh.basis(dirT)
        let radial = e1 * cos(a) + e2 * sin(a)
        let young = Self.smooth(0.72, 1, t)
        let L = g * (0.42 + 0.12 * r(key, 6)) * (1 - 0.35 * young) * (0.5 + 0.5 * grow)
        needle(from: at, dir: simd_normalize(radial + dirT * 0.9), length: L,
               color: Self.mix(vary(needleC, key, hue: 0.02, sat: 0.1, val: 0.22), fresh, young), young: young,
               key: key)
      }
      // A pale bud at each twig tip.
      mesh.sphere(pts[4] + out * (br * 0.4), br * 0.55, axis: out, stretch: 1.8, rows: 3, sides: 5) { _ in
        CraftFinish(Self.mix(fresh, SIMD3(0.55, 0.38, 0.22), 0.7), gloss: 0.3, skin: .velvet, amount: 0.6)
      }

      // Now and then a cone hangs under the twig.
      if r(i, 7) > 0.62, grow > 0.6 {
        let at = smp.p + out * (T * 0.3)
        let hang = simd_normalize(-Self.worldUp * 0.85 + out * 0.4 + smp.t * 0.15 * rs(i, 8))
        cone(at: at, axis: hang, length: g * (0.55 + 0.25 * r(i, 9)), key: i)
      }
      // And a bead of resin on the bough.
      if r(i, 10) > 0.7 {
        let a = r(i, 11) * 6.28
        let p = smp.p + smp.t * (size * 0.12) + around(smp, a) * br
        mesh.sphere(p, br * (0.35 + 0.2 * r(i, 12)), axis: around(smp, a), stretch: 0.8, rows: 4, sides: 7) { _ in
          CraftFinish(SIMD3(0.95, 0.62, 0.16), gloss: 0.8, glow: 0.08, skin: .wet, amount: 1)
        }
      }
    }
    guard includesEnd else { return }
    let end = path.at(len)
    mesh.sphere(end.p + end.t * boughR(len), boughR(len) * 1.4, axis: end.t, stretch: 1.6, rows: 4, sides: 6) { _ in
      CraftFinish(Self.mix(fresh, SIMD3(0.72, 0.55, 0.36), 0.35), gloss: 0.3, skin: .velvet, amount: 0.6)
    }
  }

  /// One pine needle: a thin, waxy, sharp rod (new growth is softer and paler).
  private func needle(from p: Vec3, dir: Vec3, length L: Float, color c0: SIMD3<Float>, young: Float, key: Int) {
    guard L > 1e-4 else { return }
    // One needle in thirty has gone russet.
    let color = young < 0.1 && r(key, 40) > 0.965 ? SIMD3<Float>(0.62, 0.38, 0.18) : c0
    let tip = p + dir * L
    let rr = max(L * 0.04, size * 0.01)
    mesh.tube([p, tip], radii: [rr, rr * 0.15], sides: 3, caps: false) { k, _ in
      CraftFinish(Self.tone(color, v: 0.85 + 0.24 * Float(k)), gloss: 0.55 - 0.25 * young, skin: .wet,
                  amount: 0.35 * (1 - young))
    }
  }

  /// A pine cone: woody scales in a spiral (the golden angle) round a core, paler at their tips.
  private func cone(at top: Vec3, axis: Vec3, length L: Float, key: Int) {
    let woody = Self.tone(SIMD3(0.5, 0.32, 0.18), v: 0.9 + 0.2 * r(key, 20))
    let tipC = SIMD3<Float>(0.7, 0.55, 0.38)
    let R = L * 0.3
    mesh.rod(top - axis * (L * 0.05), top + axis * (L * 0.12), r0: R * 0.12, r1: R * 0.12, sides: 4,
             CraftFinish(woody * 0.7, gloss: 0.1))
    let core = top + axis * (L * 0.1)
    mesh.sphere(core + axis * (L * 0.45), R * 0.55, axis: axis, stretch: 1.7, rows: 5, sides: 8) { _ in
      CraftFinish(woody * 0.55, gloss: 0.08)
    }
    let n = 22
    let (e1, e2) = CraftMesh.basis(axis)
    for k in 0 ..< n {
      let h = (Float(k) + 0.5) / Float(n)
      let a = Float(k) * 2.39996 + r(key, 21)
      let radial = e1 * cos(a) + e2 * sin(a)
      // Egg-shaped: widest a third of the way down.
      let w = sin(.pi * pow(h, 0.75))
      let base = core + axis * (L * h * 0.95) + radial * (R * 0.45 * w)
      let dir = simd_normalize(radial * 1.0 - axis * 0.45)
      let len = R * (0.35 + 0.65 * w)
      leaf(base: base, dir: dir, normal: simd_normalize(axis + radial * 0.4), length: len, width: len * 0.95,
           shape: .ovate, curl: 0.18, fold: 0.25, rows: 2, cols: 2,
           finish: { u, _ in CraftFinish(Self.mix(woody, tipC, Self.smooth(0.55, 1, u)), gloss: 0.12) },
           back: { _, _ in CraftFinish(woody * 0.6, gloss: 0.06) })
    }
  }

  // MARK: Autumn leaves

  func autumnLeaves() {
    let fallback: [SIMD3<Float>] = [
      SIMD3(0.86, 0.2, 0.1), SIMD3(0.95, 0.45, 0.08), SIMD3(0.98, 0.72, 0.12), SIMD3(0.62, 0.3, 0.12),
      SIMD3(0.75, 0.62, 0.15),
    ]
    for (i, s) in stations(every: size * 0.32, offset: size * 0.2) {
      let smp = path.at(s)
      let g = girth(smp)
      let grow = growth(s, reach: size * 1.5, floor: 0.45)
      // Scattered round the path, each tumbling its own way.
      let c = smp.p + (smp.n * rs(i, 1) + smp.b * rs(i, 2)) * (g * 0.9) + smp.t * (size * 0.2 * rs(i, 3))
      let dir = simd_normalize(Vec3(rs(i, 4), rs(i, 5), rs(i, 6)) + smp.t * 0.3 + Vec3(0, 0.001, 0))
      let normal = CraftPath.perpendicular(Vec3(rs(i, 7), rs(i, 8) + 0.6, rs(i, 9)), to: dir) ??
        CraftMesh.basis(dir).0
      let L = g * (0.55 + 0.35 * r(i, 10)) * grow

      // Each leaf blends its own way: a main colour, a second one it turns towards at the tip, and (sometimes) the
      // last of its green lingering along the veins.
      let main = vary(scheme(i, [0, -0.04, 0.05, -0.07, 0.09], fallback: fallback), i, hue: 0.02, sat: 0.12, val: 0.2)
      let second = vary(scheme(i, [-0.05, 0.06, 0, -0.02], fallback: fallback, k: 1), i, hue: 0.02, k: 1)
      let green = SIMD3<Float>(0.38, 0.55, 0.16)
      let greenAmt: Float = r(i, 11) > 0.65 ? 0.4 + 0.4 * r(i, 12) : 0
      let blotchC = Self.tone(main, s: 1.1, v: 0.35)
      let blotches = (0 ..< 3).map { b in (u: 0.3 + 0.6 * r(i * 3 + b, 13), x: r(i * 3 + b, 14), on: r(i * 3 + b, 15) > 0.55) }
      func colour(_ u: Float, _ x: Float, vein: Float) -> SIMD3<Float> {
        var c = Self.mix(main, second, Self.smooth(0.2, 1, u * 0.7 + x * 0.4) * 0.8)
        c = Self.mix(c, green, greenAmt * (1 - Self.smooth(0, 0.45, x)) * (1 - u * 0.6))
        for b in blotches where b.on {
          let du = (u - b.u) / 0.07, dx = (x - b.x) / 0.1
          c = Self.mix(c, blotchC, 0.75 * exp(-(du * du + dx * dx)))
        }
        // Veins: darker and a touch redder, the edge a little browned.
        c = Self.mix(c, Self.tone(c, dh: -0.01, v: 0.6), vein * 0.6)
        return Self.mix(c, Self.tone(c, v: 0.55), Self.smooth(0.85, 1, x) * 0.5)
      }
      let shape = Int(r(i, 16) * 3)
      // A short stalk.
      let stalkC = Self.tone(main, s: 0.7, v: 0.6)
      mesh.rod(c - dir * (L * 0.18), c, r0: L * 0.018, r1: L * 0.012, sides: 3, caps: false,
               CraftFinish(stalkC, gloss: 0.2))
      let curl = -0.3 + 0.6 * r(i, 17)
      switch shape {
      case 0:
        palmLeaf(base: c, dir: dir, normal: normal, length: L, curl: curl, key: i,
                 finish: { u, x, vein in CraftFinish(colour(u, x, vein: vein), gloss: 0.22, skin: .translucent, amount: 0.85) },
                 back: { u, x, _ in CraftFinish(Self.tone(colour(u, x, vein: 0), s: 0.8, v: 1.05), gloss: 0.1,
                                                skin: .translucent, amount: 0.85) })
      default:
        let oak = shape == 1
        shapedLeaf(base: c, dir: dir, normal: normal, length: L * (oak ? 1.05 : 0.8), width: L * (oak ? 0.62 : 0.6),
                   curl: curl, fold: 0.2, twist: 0.5 * rs(i, 18), rows: oak ? 22 : 8, cols: 4,
                   width: oak ? Self.oakWidth : Self.birchWidth,
                   finish: { u, x in
                     let vein = Self.leafVeins(u, x, oak: oak)
                     return CraftFinish(colour(u, x, vein: vein), gloss: 0.22, skin: .translucent, amount: 0.85)
                   },
                   back: { u, x in CraftFinish(Self.tone(colour(u, x, vein: 0), s: 0.8, v: 1.05), gloss: 0.1,
                                               skin: .translucent, amount: 0.85) })
      }
    }
  }

  /// A maple leaf: five pointed lobes fanned from the stalk, serrated, veins running to each lobe tip.
  /// `finish(radial01, edge01, vein01)`.
  private func palmLeaf(base: Vec3, dir: Vec3, normal: Vec3, length L: Float, curl: Float, key: Int,
                        finish: (Float, Float, Float) -> CraftFinish,
                        back: @escaping (Float, Float, Float) -> CraftFinish) {
    guard L > 1e-5 else { return }
    let d = simd_normalize(dir)
    let nrm = CraftPath.perpendicular(normal, to: d) ?? CraftMesh.basis(d).0
    let side = simd_cross(d, nrm)
    let span: Float = 0.82 * .pi
    let lobes: [(a: Float, h: Float)] = [(0, 1), (0.36 * .pi, 0.86), (-0.36 * .pi, 0.86), (0.66 * .pi, 0.5),
                                         (-0.66 * .pi, 0.5)]
    func reach(_ th: Float) -> Float {
      var m: Float = 0.5
      for l in lobes {
        let d = (th - l.a) / 0.24
        // Broad lobes that narrow to a point, with a pair of side teeth.
        let body = 0.55 + 0.45 * exp(-d * d * 2.2)
        let teeth = 0.06 * exp(-pow((abs(d) - 0.55) / 0.12, 2))
        m = max(m, l.h * (body + teeth))
      }
      return m * (1 + 0.035 * sin(th * 40))
    }
    func vein(_ th: Float) -> Float {
      var v: Float = 0
      for l in lobes { v = max(v, exp(-pow((th - l.a) / 0.035, 2))) }
      return v
    }
    let rows = 8, cols = 30
    func point(_ u: Float, _ w: Float) -> Vec3 {
      let th = (2 * w - 1) * span
      let rr = reach(th) * L * u
      let lift = curl * L * u * u * 0.6 + 0.12 * L * u * abs(sin(th * 2.5))
      return base + (d * cos(th) + side * sin(th)) * rr + nrm * lift
    }
    mesh.sheet(rows: rows, cols: cols, point,
               finish: { u, w in
                 let th = (2 * w - 1) * span
                 // Edge: how far out towards this direction's rim, by the lobe envelope.
                 return finish(u, u, vein(th) * (u < 0.92 ? 1 : 0))
               },
               back: { u, w in back(u, u, 0) })
  }

  /// A leaf whose half-width along its length is `width(u)` (0...1): oak lobes, a birch's serrated oval.
  private func shapedLeaf(base: Vec3, dir: Vec3, normal: Vec3, length L: Float, width W: Float, curl: Float,
                          fold: Float, twist: Float, rows: Int, cols: Int, width: (Float) -> Float,
                          finish: @escaping (Float, Float) -> CraftFinish,
                          back: @escaping (Float, Float) -> CraftFinish) {
    guard L > 1e-5 else { return }
    let d = simd_normalize(dir)
    let nrm = CraftPath.perpendicular(normal, to: d) ?? CraftMesh.basis(d).0
    let side = simd_cross(d, nrm)
    func point(_ u: Float, _ w: Float) -> Vec3 {
      let x = 2 * w - 1
      let hw = width(u) * W * 0.5
      let a = twist * u
      let sideT = side * cos(a) + nrm * sin(a), nrmT = nrm * cos(a) - side * sin(a)
      let lift = curl * L * u * u + fold * abs(x) * hw
      return base + d * (u * L) + sideT * (x * hw) + nrmT * lift
    }
    mesh.sheet(rows: rows, cols: cols, point, finish: { u, w in finish(u, abs(2 * w - 1)) },
               back: { u, w in back(u, abs(2 * w - 1)) })
  }

  /// Oak: rounded lobes, about four a side, the sinuses between them deepest in the middle of the leaf.
  static func oakWidth(_ u: Float) -> Float {
    let u = min(max(u, 0), 1)
    let env = pow(sin(.pi * pow(u, 0.8)), 0.6)
    let f = u * 3.6 + 0.15
    let lobe = pow(sin(.pi * (f - f.rounded(.down))), 0.6)
    return env * (0.42 + 0.58 * lobe)
  }

  /// Birch: a pointed oval with fine teeth.
  static func birchWidth(_ u: Float) -> Float {
    let u = min(max(u, 0), 1)
    return pow(sin(.pi * pow(u, 0.7)), 0.9) * (1 - 0.3 * u * u) * (0.92 + 0.08 * abs(sin(u * 16 * .pi)))
  }

  /// Midrib and side veins, 0...1 (`x` from the midrib to the edge).
  static func leafVeins(_ u: Float, _ x: Float, oak: Bool) -> Float {
    let mid = exp(-pow(x / 0.06, 2))
    let n: Float = oak ? 4.5 : 7
    // Side veins run out and forward from the midrib.
    let k = (u - x * 0.22) * n
    let side = exp(-pow((k - k.rounded()) / 0.09, 2)) * (1 - Self.smooth(0.7, 0.95, x)) * Self.smooth(0.05, 0.15, u)
    return max(mid * Self.smooth(0, 0.05, u) * (1 - Self.smooth(0.9, 1, u)), side * 0.8)
  }

  // MARK: Moss

  func moss() {
    let len = path.length
    let soil = SIMD3<Float>(0.24, 0.18, 0.12)
    let fallback: [SIMD3<Float>] = [SIMD3(0.32, 0.48, 0.14), SIMD3(0.44, 0.55, 0.16), SIMD3(0.56, 0.54, 0.18),
                                    SIMD3(0.26, 0.4, 0.15)]
    let core: (CraftPath.Sample) -> Float = { smp in
      self.girth(smp) * 0.16 * self.taper(smp.s, start: self.size * 0.3, end: self.size * 0.5, floor: 0.3)
    }
    spineTube(sides: 6, radius: core, finish: { _, _ in CraftFinish(soil, gloss: 0.05) })

    // Cushions: soft, velvety blobs all round, greens running to gold.
    for (i, s) in stations(every: size * 0.125, offset: size * 0.03) {
      let smp = path.at(s)
      let g = girth(smp) * taper(s, start: size * 0.3, end: size * 0.5, floor: 0.3)
      let grow = growth(s, reach: size * 1.2, floor: 0.35)
      let cr = core(smp)
      for k in 0 ..< 4 {
        let key = i * 4 + k
        // Mostly on the top, some underneath.
        let a = (r(key, 1) - 0.5) * (k == 3 ? 6.28 : 3.8)
        let out = simd_normalize(upish(smp) * cos(a) + simd_cross(smp.t, upish(smp)) * sin(a))
        let rad = g * (0.085 + 0.065 * r(key, 2)) * grow
        // Colour drifts slowly along the cushion (patches), with a little per-blob jitter.
        let patch = Int(s / (size * 0.5)) * 7 + Int(r(key, 3) * 1.4)
        let c = vary(scheme(patch, [0, -0.03, 0.03, -0.06], fallback: fallback), key, hue: 0.01, sat: 0.08, val: 0.12)
        mesh.sphere(smp.p + out * (cr + rad * 0.2), rad, axis: out, stretch: 0.6, rows: 3, sides: 6) { dir in
          // Lighter on the crown, darker where it tucks in.
          let up = simd_dot(dir, out)
          return CraftFinish(Self.tone(c, s: 0.9, v: 0.55 + 0.35 * max(up, 0)), gloss: 0.05, skin: .velvet, amount: 0.8)
        }
      }
    }

    // Star moss shoots: a tiny stem with a rosette of pointed leaves.
    for (i, s) in stations(every: size * 0.11, offset: size * 0.07) {
      let smp = path.at(s)
      let g = girth(smp) * taper(s, start: size * 0.3, end: size * 0.5, floor: 0.3)
      let grow = growth(s, reach: size * 1.2, floor: 0.3)
      let a = rs(i, 3) * 1.6
      let out = simd_normalize(upish(smp) * cos(a) + simd_cross(smp.t, upish(smp)) * sin(a))
      let base = smp.p + out * (core(smp) + g * 0.06)
      let H = g * (0.1 + 0.08 * r(i, 4)) * grow
      let top = base + out * H
      let c = vary(scheme(i, [0.03, 0.07, -0.02], fallback: fallback, k: 2), i, hue: 0.02, val: 0.2, k: 2)
      let bright = Self.tone(c, dh: 0.02, s: 0.85, v: 1.3)
      mesh.rod(base, top, r0: H * 0.06, r1: H * 0.04, sides: 3, caps: false, CraftFinish(c * 0.7, gloss: 0.1))
      let (e1, e2) = CraftMesh.basis(out)
      for p in 0 ..< 4 {
        let pa = Float(p) / 4 * 2 * .pi + r(i, 5) * 6.28
        let dir = simd_normalize((e1 * cos(pa) + e2 * sin(pa)) + out * 0.7)
        leaf(base: top, dir: dir, normal: out, length: H * 0.55, width: H * 0.22, shape: .lance, curl: -0.2,
             fold: 0.1, rows: 2, cols: 1,
             finish: { u, _ in CraftFinish(Self.mix(c, bright, u), gloss: 0.15, skin: .velvet, amount: 0.7) },
             back: { _, _ in CraftFinish(c * 0.8, gloss: 0.05, skin: .velvet, amount: 0.7) })
      }
    }

    // Sporophytes: red-brown hair-fine stalks, each with a glossy, wet capsule.
    for (i, s) in stations(every: size * 0.17, offset: size * 0.11, endMargin: size * 0.1) where r(i, 6) > 0.5 {
      let smp = path.at(s)
      let g = girth(smp)
      let grow = growth(s, reach: size * 2, floor: 0)
      guard grow > 0.25 else { continue }
      let lean = (smp.t * rs(i, 7) + smp.b * rs(i, 8)) * 0.3
      let up = simd_normalize(upish(smp) + lean)
      let base = smp.p + upish(smp) * (core(smp) + g * 0.12)
      let H = g * (0.22 + 0.18 * r(i, 9)) * grow
      let bend = simd_normalize(lean + smp.t * 0.01) * (H * 0.15)
      let top = base + up * H + bend
      let stalkC = Self.mix(SIMD3(0.5, 0.2, 0.12), SIMD3(0.7, 0.45, 0.18), r(i, 10))
      mesh.tube([base, base + up * (H * 0.5) + bend * 0.3, top], radii: [g * 0.006, g * 0.005, g * 0.004], sides: 3,
                caps: false) { k, _ in CraftFinish(Self.mix(stalkC, stalkC * 1.3, Float(k) / 2), gloss: 0.35) }
      let capAxis = simd_normalize(up * 0.6 + bend / max(H, 1e-4) + smp.t * 0.3 * rs(i, 11))
      let capC = Self.mix(SIMD3(0.6, 0.4, 0.16), SIMD3(0.45, 0.55, 0.2), r(i, 12))
      mesh.sphere(top + capAxis * (g * 0.03), g * 0.025, axis: capAxis, stretch: 1.8, rows: 4, sides: 6) { _ in
        CraftFinish(capC, gloss: 0.6, skin: .wet, amount: 0.9)
      }
    }

    _ = len
  }

  // MARK: Oak branch

  func oak() {
    let len = path.length
    let barkC = SIMD3<Float>(0.38, 0.32, 0.26)
    let barkDark = SIMD3<Float>(0.2, 0.16, 0.13)
    let branchR: (Float) -> Float = { s in
      max(self.size * 0.035, self.girth(at: s) * 0.1) * self.taper(s, start: self.size * 0.2, end: self.size * 2.4,
                                                                  floor: 0.3)
    }
    let ribs = 11
    spineTube(sides: 22, ribs: ribs, ribDepth: 0.16, radius: { branchR($0.s) }, finish: { smp, a in
      // Deep furrows (dark in the valleys), the ridges twisting slowly along the branch, a hint of green lichen.
      let ridge = 0.5 + 0.5 * cos(Float(ribs) * a * 2 * .pi)
      let c = Self.mix(barkDark, barkC, ridge)
      let lichen = Self.smooth(0.75, 1, sin(smp.s / self.size * 1.7 + a * 9) * sin(a * 5 + smp.s / self.size * 0.6))
      return CraftFinish(Self.mix(c, SIMD3(0.5, 0.58, 0.4), lichen * 0.6), gloss: 0.06)
    })
    let leafFallback: [SIMD3<Float>] = [SIMD3(0.3, 0.5, 0.18), SIMD3(0.4, 0.56, 0.2), SIMD3(0.5, 0.55, 0.18)]
    for (i, s) in stations(every: size * 0.9, offset: size * 0.5, endMargin: size * 0.2) {
      let smp = path.at(s)
      let g = girth(smp)
      let grow = growth(s, reach: size * 3, floor: 0.2)
      let sgn: Float = i % 2 == 0 ? 1 : -1
      let up = upish(smp)
      let side = simd_cross(smp.t, up)
      let out = simd_normalize(side * sgn * (0.8 + 0.3 * r(i, 1)) + smp.t * 0.6 + up * (0.2 + 0.3 * rs(i, 2)))
      let T = g * (0.8 + 0.5 * r(i, 3)) * grow
      let br = branchR(s)
      // A crooked twig: three kinks.
      var pts = [smp.p]
      var p = smp.p, d = out
      for k in 0 ..< 4 {
        d = simd_normalize(d + (up * rs(i * 4 + k, 4) + side * rs(i * 4 + k, 5) + smp.t * 0.2) * 0.35)
        p += d * (T / 4)
        pts.append(p)
      }
      mesh.tube(pts, radii: pts.indices.map { br * (0.55 - 0.4 * Float($0) / 4) }, sides: 6, capStart: false,
                up: up) { k, a in
        CraftFinish(Self.mix(barkDark, barkC, 0.6 + 0.4 * sin(a * 2 * .pi * 4 + Float(k))), gloss: 0.08)
      }
      // A cluster of lobed leaves at the twig's end and along it.
      let tipDir = simd_normalize(pts[4] - pts[3])
      let count = 3 + Int(r(i, 6) * 3)
      for n in 0 ..< count {
        let key = i * 8 + n
        let at = n < 3 ? pts[4] : pts[2 + (n % 2)]
        let a = Float(n) * 2.1 + r(key, 7) * 1.2
        let (e1, e2) = CraftMesh.basis(tipDir)
        let dir = simd_normalize(tipDir * 0.7 + (e1 * cos(a) + e2 * sin(a)) * 0.9)
        let L = g * (0.8 + 0.3 * r(key, 8)) * grow
        let c = vary(inkIsNeutral ? leafFallback[key % 3] : ink, key, hue: 0.025, sat: 0.12, val: 0.18)
        // Some leaves are on the turn: yellowing from the tip, a brown edge.
        let turn: Float = r(key, 9) > 0.8 ? 0.4 + 0.5 * r(key, 10) : 0
        let turned = SIMD3<Float>(0.82, 0.62, 0.16)
        let vein = Self.tone(c, s: 0.8, v: 1.12)
        let normal = CraftPath.perpendicular(up + (e1 * cos(a) + e2 * sin(a)) * 0.3, to: dir) ?? up
        shapedLeaf(base: at + dir * (L * 0.08), dir: dir, normal: normal, length: L, width: L * 0.62,
                   curl: -0.15 + 0.2 * rs(key, 11), fold: 0.25, twist: 0.3 * rs(key, 12), rows: 16, cols: 3,
                   width: Self.oakWidth,
                   finish: { u, x in
                     let base = Self.mix(c, turned, turn * Self.smooth(0.3, 1, u + x * 0.3))
                     let v = Self.leafVeins(u, x, oak: true)
                     return CraftFinish(Self.tone(Self.mix(base, vein, v * 0.5), v: 0.72 + 0.12 * u), gloss: 0.24,
                                       skin: .translucent, amount: 0.5)
                   },
                   back: { u, x in
                     CraftFinish(Self.tone(Self.mix(c, turned, turn * u), s: 0.7, v: 0.95), gloss: 0.1,
                                 skin: .translucent, amount: 0.5)
                   })
        mesh.rod(at, at + dir * (L * 0.08), r0: L * 0.02, r1: L * 0.015, sides: 3, caps: false,
                 CraftFinish(Self.tone(c, s: 0.6, v: 0.7), gloss: 0.2))
      }
      // Acorns in pairs, hanging from the middle of the twig.
      if r(i, 13) > 0.4, grow > 0.55 {
        let at = pts[2]
        for k in 0 ..< (r(i, 14) > 0.35 ? 2 : 1) {
          let key = i * 2 + k
          let hang = simd_normalize(-Self.worldUp + (side * rs(key, 15) + smp.t * rs(key, 16)) * 0.5 +
                                    side * (k == 0 ? 0.3 : -0.3))
          acorn(at: at + hang * (g * 0.08), axis: hang, size: g * (0.3 + 0.06 * r(key, 17)), key: key)
        }
      }
    }
    guard includesEnd else { return }
    let end = path.at(len)
    for k in 0 ..< 3 {
      let d = simd_normalize(end.t + around(end, Float(k) * 2.1) * (k == 0 ? 0 : 0.6))
      mesh.sphere(end.p + d * (branchR(len) * 1.3), branchR(len) * 0.8, axis: d, stretch: 1.7, rows: 3, sides: 6) { _ in
        CraftFinish(SIMD3(0.55, 0.38, 0.24), gloss: 0.25)
      }
    }
  }

  /// An acorn: a glossy nut, green ripening to brown, in a matte scaly cup on a stub of stalk.
  private func acorn(at top: Vec3, axis: Vec3, size L: Float, key: Int) {
    let ripe = r(key, 18)
    let nutC = Self.mix(SIMD3(0.55, 0.62, 0.25), SIMD3(0.62, 0.38, 0.16), ripe)
    let cupC = Self.tone(SIMD3(0.55, 0.45, 0.3), v: 0.85 + 0.2 * r(key, 19))
    mesh.rod(top - axis * (L * 0.3), top + axis * (L * 0.05), r0: L * 0.05, r1: L * 0.06, sides: 4,
             CraftFinish(cupC * 0.7, gloss: 0.1))
    let R = L * 0.42
    // The cup: a shallow bowl, its scales a cross-hatch of light and dark.
    let profile: [(r: Float, h: Float)] = [(R * 0.25, 0), (R * 0.8, R * 0.18), (R * 1.08, R * 0.5), (R * 1.12, R * 0.75),
                                           (R * 0.98, R * 0.8)]
    let (e1, e2) = CraftMesh.basis(axis)
    _ = (e1, e2)
    mesh.lathe(base: top, axis: axis, profile: profile, sides: 10, phase: r(key, 20) * 6.28) { j in
      CraftFinish(Self.tone(cupC, v: j % 2 == 0 ? 0.8 : 1.1), gloss: 0.08, skin: .velvet, amount: 0.6)
    }
    // The nut: an egg pointing away from the cup, with a little tip.
    let c = top + axis * (R * 1.35)
    mesh.sphere(c, R * 0.92, axis: axis, stretch: 1.35, rows: 5, sides: 10) { dir in
      let t = simd_dot(dir, axis)
      return CraftFinish(Self.mix(nutC, Self.tone(nutC, v: 0.7), Self.smooth(0.6, 1, t)), gloss: 0.62)
    }
    mesh.rod(c + axis * (R * 1.2), c + axis * (R * 1.45), r0: R * 0.1, r1: R * 0.03, sides: 4,
             CraftFinish(nutC * 0.6, gloss: 0.3))
  }
}
