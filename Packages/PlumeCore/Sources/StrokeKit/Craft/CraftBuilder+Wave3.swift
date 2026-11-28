// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// The third wave of procedural strokes: sunflowers, cactus, butterflies, paper lanterns, wisp, stained glass. Same
// rules as the others (ink is the main colour, elements anchored at arc lengths and emitted in their chunk).

import simd
import PlumeMath

extension CraftBuilder {
  // MARK: Sunflowers

  func sunflowers() {
    let stemC = SIMD3<Float>(0.36, 0.55, 0.24)
    let leafC = SIMD3<Float>(0.32, 0.56, 0.22)
    let disc = SIMD3<Float>(0.32, 0.2, 0.1)
    for (i, s) in stations(every: size * 1.3, offset: size * 0.4) {
      let smp = path.at(s)
      let g = girth(smp)
      let grow = growth(s, reach: size * 3, floor: 0.2)
      let H = g * (2.2 + 1.4 * r(i, 1)) * grow
      let lean = (smp.t * rs(i, 2) + smp.b * rs(i, 3)) * 0.12
      let top = smp.p + simd_normalize(Self.worldUp + lean) * H
      // The stem nods under the head's weight.
      let face = simd_normalize(CraftMesh.horizontal(smp.hand, fallback: smp.b) + Self.worldUp * 0.35 + lean)
      let mid = smp.p + Self.worldUp * (H * 0.55) + lean * H
      let head = top + face * (g * 0.12)
      mesh.tube([smp.p, mid, top, head], radii: [g * 0.06, g * 0.05, g * 0.045, g * 0.04], sides: 6) { _, _ in
        CraftFinish(stemC, gloss: 0.2)
      }
      // Two broad leaves off the stem.
      for k in 0 ..< 2 {
        let at = smp.p + Self.worldUp * (H * (0.3 + 0.22 * Float(k)))
        let out = CraftMesh.horizontal(around(smp, Float(k) * .pi + r(i, 4) * 2), fallback: smp.b)
        leaf(base: at, dir: simd_normalize(out + Self.worldUp * 0.3), normal: Self.worldUp, length: g * 0.75 * grow,
             width: g * 0.6 * grow, shape: .heart, curl: -0.25, fold: 0.2, rows: 6, cols: 4,
             finish: { u, x in CraftFinish(x < 0.2 ? Self.tone(leafC, v: 1.2) : Self.tone(leafC, v: 0.85 + 0.25 * u), gloss: 0.25, skin: .translucent, amount: 0.55) },
             back: { _, _ in CraftFinish(Self.tone(leafC, s: 0.7, v: 1.1), gloss: 0.1, skin: .translucent, amount: 0.55) })
      }
      guard grow > 0.35 else {
        mesh.sphere(head, g * 0.12, axis: face, stretch: 0.8, rows: 4, sides: 8) { _ in CraftFinish(stemC, gloss: 0.2) }
        continue
      }
      // The head: a seeded disc, two rings of petals in the ink colour.
      let R = g * (0.32 + 0.1 * r(i, 5)) * grow
      let profile: [(r: Float, h: Float)] = [(R * 1.02, -R * 0.08), (R * 1.0, R * 0.02), (R * 0.75, R * 0.12), (R * 0.4, R * 0.18),
                                             (0, R * 0.2)]
      mesh.lathe(base: head, axis: face, profile: profile, sides: 16) { k in
        CraftFinish(Self.tone(disc, v: 0.7 + 0.12 * Float(k)), gloss: 0.15, skin: .velvet, amount: 0.6)
      }
      let (e1, e2) = CraftMesh.basis(face)
      for ring in 0 ..< 2 {
        let n = 16
        for p in 0 ..< n {
          let a = (Float(p) + (ring == 0 ? 0 : 0.5)) / Float(n) * 2 * .pi + r(i, 6)
          let dir = simd_normalize(e1 * cos(a) + e2 * sin(a) - face * (ring == 0 ? 0.05 : 0.2))
          let c = tone(dh: 0.01 * rs(i * 40 + p + ring * 20, 7), v: ring == 0 ? 1 : 0.88)
          leaf(base: head + dir * (R * 0.9), dir: dir, normal: face, length: R * (0.95 + 0.2 * r(i * 40 + p, 8)),
               width: R * 0.32, shape: .lance, curl: 0.12, fold: 0.15, twist: 0.2 * rs(i * 40 + p, 9), rows: 4, cols: 2,
               finish: { u, _ in CraftFinish(Self.tone(c, v: 0.9 + 0.15 * u), gloss: 0.3, skin: .translucent, amount: 0.7) })
        }
      }
    }
  }

  // MARK: Cactus

  func cactus() {
    let skin = ink
    let rib = tone(s: 0.85, v: 1.15)
    let areole = SIMD3<Float>(0.96, 0.94, 0.86)
    let ribs = 9
    func R(_ s: Float) -> Float {
      girth(at: s) * 0.42 * taper(s, start: size * 0.15, end: size * 0.7, floor: 0.55)
    }
    spineTube(sides: 36, ribs: ribs, ribDepth: 0.18, radius: { R($0.s) }, finish: { _, a in
      // Ridges catch the light: a lighter line on each rib.
      let k = 0.5 + 0.5 * cos(Float(ribs) * a * 2 * .pi)
      return CraftFinish(Self.mix(skin, rib, k * k * 0.6), gloss: 0.3)
    })
    // Areoles: little white tufts along every ridge.
    for (i, s) in stations(every: size * 0.32, offset: size * 0.2) {
      let smp = path.at(s)
      let rr = R(s)
      for k in 0 ..< ribs {
        let a = (Float(k) + (i % 2 == 0 ? 0 : 0.5) * 0) / Float(ribs) * 2 * .pi
        let d = around(smp, a)
        mesh.sphere(smp.p + d * (rr * 1.01), size * 0.025, rows: 2, sides: 4) { _ in CraftFinish(areole, gloss: 0.1) }
      }
    }
    // Arms: out, then up, ribbed like the trunk.
    for (i, s) in stations(every: size * 1.5, offset: size * 1.4, endMargin: size * 0.9) where r(i, 1) > 0.2 {
      let smp = path.at(s)
      let rr = R(s) * (0.55 + 0.15 * r(i, 2))
      // Arms alternate sides, each turned a little from the last.
      let out = CraftMesh.horizontal(around(smp, Float(i) * 2.6 + r(i, 3)), fallback: smp.b)
      let reach = R(s) * (1.6 + 0.8 * r(i, 4)), rise = size * (1.0 + 1.6 * r(i, 5)) * growth(s, reach: size * 3, floor: 0.3)
      let start = smp.p + out * (R(s) * 0.5)
      var pts: [Vec3] = []
      for k in 0 ... 10 {
        let t = Float(k) / 10
        // A quarter circle into an upright: the saguaro elbow.
        let a = min(t * 1.6, 1) * (.pi / 2)
        let elbow = start + out * (reach * sin(a)) + Self.worldUp * (reach * (1 - cos(a)))
        pts.append(elbow + Self.worldUp * (rise * max(0, t - 0.6) / 0.4))
      }
      var rings = CraftMesh.rings(pts, radii: pts.indices.map { _ in rr }, up: Self.worldUp)
      for j in rings.indices {
        rings[j].ribs = ribs
        rings[j].ribDepth = 0.18
      }
      mesh.tube(rings, sides: 36, capStart: false, capEnd: true) { _, a in
        let k = 0.5 + 0.5 * cos(Float(ribs) * a * 2 * .pi)
        return CraftFinish(Self.mix(skin, rib, k * k * 0.6), gloss: 0.3)
      }
    }
    // A flower on top.
    if includesEnd, path.length > size * 2 {
      let end = path.at(path.length)
      flower(at: end.p + end.t * (R(path.length) * 0.68), face: end.t, petal: R(path.length) * 0.9,
             color: tone(dh: 0.42, s: 0.8, v: 1.1), key: 9_999)
    }
  }

  // MARK: Butterflies

  func butterflies() {
    let bodyC = SIMD3<Float>(0.12, 0.1, 0.09)
    for (i, s) in stations(every: size * 0.9, offset: size * 0.5) {
      let smp = path.at(s)
      let g = girth(smp) * growth(s, reach: size * 1.5, floor: 0.4)
      let c = smp.p + (smp.n * rs(i, 1) + smp.b * rs(i, 2)) * (g * 0.6)
      // Each flies its own way, roughly along the stroke, wings at its own beat.
      let heading = simd_normalize(smp.t + (smp.n * rs(i, 3) + smp.b * rs(i, 4)) * 0.6)
      let up = CraftPath.perpendicular(Self.worldUp, to: heading) ?? smp.n
      let side = simd_cross(heading, up)
      let flap = 0.1 + 0.55 * r(i, 5)
      let L = g * 0.75
      let hueC = tone(dh: 0.05 * rs(i, 6), s: 0.95 + 0.1 * r(i, 7))
      let edge = Self.tone(hueC, s: 0.6, v: 0.25)
      let spot = Self.mix(Self.white, hueC, 0.25)
      mesh.sphere(c, L * 0.07, axis: heading, stretch: 5, rows: 4, sides: 6) { _ in CraftFinish(bodyC, gloss: 0.3) }
      for sgn in [Float(1), -1] {
        let wing = simd_normalize(side * sgn * cos(flap) + up * sin(flap))
        let wingN = simd_normalize(simd_cross(heading, wing)) * sgn
        // Forewing (sweeping forward) and hindwing (back): widest at the outer edge, a dark rim and a pale eyespot,
        // blended smoothly so the pattern does not follow the mesh.
        func pattern(_ u: Float, _ x: Float, spotAt su: Float) -> CraftFinish {
          let base = Self.mix(Self.tone(hueC, v: 0.8), Self.tone(hueC, s: 0.9, v: 1.12), u)
          let rim = Self.smooth(0.72, 1, max(x, u * 0.95))
          let du = (u - su) / 0.14, dx = (x - 0.35) / 0.3
          let eye = exp(-(du * du + dx * dx))
          return CraftFinish(Self.mix(Self.mix(base, spot, eye * 0.85), edge, rim), gloss: 0.25, skin: .velvet, amount: 0.45)
        }
        leaf(base: c + heading * (L * 0.05), dir: simd_normalize(wing + heading * 0.3), normal: wingN, length: L,
             width: L * 0.8, shape: .petal, curl: 0, fold: 0, rows: 8, cols: 6,
             finish: { u, x in pattern(u, x, spotAt: 0.68) })
        leaf(base: c - heading * (L * 0.05), dir: simd_normalize(wing - heading * 0.65), normal: wingN, length: L * 0.72,
             width: L * 0.72, shape: .petal, curl: 0, fold: 0, rows: 6, cols: 5,
             finish: { u, x in pattern(u, x, spotAt: 0.6) })
      }
      for sgn in [Float(1), -1] {
        let tip = c + heading * (L * 0.45) + up * (L * 0.15) + side * (sgn * L * 0.12)
        mesh.rod(c + heading * (L * 0.3), tip, r0: L * 0.008, r1: L * 0.006, sides: 3, caps: false, CraftFinish(bodyC))
        mesh.sphere(tip, L * 0.025, rows: 2, sides: 4) { _ in CraftFinish(bodyC) }
      }
    }
  }

  // MARK: Paper lanterns

  func lanterns() {
    let wireC = SIMD3<Float>(0.1, 0.09, 0.08)
    spineTube(sides: 4, caps: false, radius: { _ in self.size * 0.02 }, finish: { _, _ in CraftFinish(wireC, gloss: 0.3) })
    let warm = SIMD3<Float>(1, 0.5, 0.28)
    for (i, s) in stations(every: size * 1.4, offset: size * 0.7) {
      let smp = path.at(s)
      let g = girth(smp)
      let hang = CraftPath.perpendicular(-Self.worldUp, to: smp.t) ?? -smp.n
      let drop = g * (0.25 + 0.25 * r(i, 1))
      let R = g * (0.4 + 0.12 * r(i, 2))
      let top = smp.p + hang * drop
      let centre = top + hang * (R * 0.95)
      let color = inkIsNeutral ? warm : tone(dh: 0.03 * rs(i, 3))
      mesh.rod(smp.p, top, r0: size * 0.012, r1: size * 0.012, sides: 3, caps: false, CraftFinish(wireC))
      // Paper glowing from inside, with darker ribs round it.
      let (e1, e2) = CraftMesh.basis(hang)
      mesh.sphere(centre, R, axis: hang, stretch: 0.85, rows: 10, sides: 20) { dir in
        let a = atan2(simd_dot(dir, e2), simd_dot(dir, e1))
        let ribK = pow(abs(cos(a * 6)), 40)
        return CraftFinish(Self.mix(color, Self.tone(color, v: 0.45), ribK), gloss: 0.15, glow: 0.7 * (1 - ribK))
      }
      for end in [Float(-1), 1] {
        let at = centre + hang * (end * R * 0.8)
        mesh.rod(at - hang * (R * 0.06), at + hang * (R * 0.06), r0: R * 0.42, r1: R * 0.42, sides: 12,
                 CraftFinish(wireC, gloss: 0.4))
      }
      // A tassel.
      let tasselTop = centre + hang * (R * 0.9)
      mesh.rod(tasselTop, tasselTop + hang * (R * 0.7), r0: R * 0.06, r1: R * 0.11, sides: 5,
               CraftFinish(Self.tone(color, v: 0.75), gloss: 0.2))
    }
  }

  // MARK: Wisp

  func wisp() {
    let len = path.length
    let core = Self.mix(ink, Self.white, 0.3)
    // Brightest and widest just behind the tip, fading to a thread over the last few sizes. (Tip-relative, so the
    // finished trail never changes.)
    func fresh(_ s: Float) -> Float { max(0, 1 - (len - s) / (size * 6)) }
    spineTube(sides: 6, radius: { smp in
      self.girth(smp) * 0.09 * (0.3 + 0.7 * fresh(smp.s))
    }, finish: { smp, _ in CraftFinish(Self.mix(self.tone(v: 0.7), core, fresh(smp.s)), gloss: 0.2, glow: 1) })
    // Motes spiralling round the trail.
    for (i, s) in stations(every: size * 0.22, offset: size * 0.1) {
      let smp = path.at(s)
      let g = girth(smp)
      let a = s / size * 2.4 + Float(i % 3) * 2.09
      let p = smp.p + around(smp, a) * (g * (0.2 + 0.25 * r(i, 1)))
      mesh.sphere(p, g * 0.05 * (0.5 + r(i, 2)) * (0.4 + 0.6 * fresh(s)), rows: 3, sides: 6) { _ in
        CraftFinish(core, gloss: 0.2, glow: 1)
      }
    }
    guard includesEnd else { return }
    let end = path.at(len)
    mesh.sphere(end.p, girth(end) * 0.16, rows: 6, sides: 10) { _ in CraftFinish(Self.mix(core, Self.white, 0.3), glow: 1) }
  }

  // MARK: Stained glass

  func stainedGlass() {
    let lead = SIMD3<Float>(0.18, 0.18, 0.2)
    let hues: [Float] = [0, 0.12, -0.12, 0.5, 0.3, -0.3]
    let seg = size * 0.65
    let leadR = size * 0.03
    // Panes along the stroke, two or three across, in the plane the wrist sets; light comes through (glow).
    for (i, s) in stations(every: seg) {
      let s1 = min(s + seg, path.length)
      guard s1 - s > size * 0.05 else { continue }
      var cuts: [Float] = [-1, 1]
      cuts.append(-0.4 + 0.8 * r(i, 1))
      if r(i, 2) > 0.5 { cuts.append(-0.8 + 1.6 * r(i, 3)) }
      cuts.sort()
      let rows = max(2, Int(((s1 - s) / (size * 0.15)).rounded(.up)))
      func point(_ u: Float, _ x: Float) -> Vec3 {
        let smp = path.at(s + (s1 - s) * u)
        return smp.p + simd_cross(smp.t, smp.hand) * (x * girth(smp) * 0.5)
      }
      for p in 0 ..< cuts.count - 1 {
        let x0 = cuts[p], x1 = cuts[p + 1]
        guard x1 - x0 > 0.08 else { continue }
        let c = tone(dh: hues[Int(r(i * 4 + p, 4) * 6) % 6], s: 0.95, v: 0.9 + 0.15 * r(i * 4 + p, 5))
        mesh.sheet(rows: rows, cols: 1, { u, w in point(u, x0 + (x1 - x0) * w) },
                   finish: { _, _ in CraftFinish(c, gloss: 0.7, glow: 0.55) })
        // The lead came between this pane and the next.
        if p > 0 {
          let pts = (0 ... rows).map { point(Float($0) / Float(rows), x0) }
          mesh.tube(pts, radii: [leadR], sides: 4, caps: false) { _, _ in CraftFinish(lead, gloss: 0.6) }
        }
      }
      // Across the ribbon at the start of each segment, and the two edges.
      let across = (0 ... 6).map { point(0, -1 + 2 * Float($0) / 6) }
      mesh.tube(across, radii: [leadR * 1.2], sides: 4, caps: false) { _, _ in CraftFinish(lead, gloss: 0.6) }
      for x in [Float(-1), 1] {
        let pts = (0 ... rows).map { point(Float($0) / Float(rows), x) }
        mesh.tube(pts, radii: [leadR * 1.3], sides: 4, caps: false) { _, _ in CraftFinish(lead, gloss: 0.6) }
      }
    }
  }
}

extension CraftMesh {
  /// `v` flattened onto the ground plane and normalised, or `fallback` (flattened) when `v` is upright.
  static func horizontal(_ v: Vec3, fallback: Vec3) -> Vec3 {
    let h = Vec3(v.x, 0, v.z)
    if simd_length(h) > 1e-4 { return simd_normalize(h) }
    let f = Vec3(fallback.x, 0, fallback.z)
    return simd_length(f) > 1e-4 ? simd_normalize(f) : Vec3(0, 0, 1)
  }
}
