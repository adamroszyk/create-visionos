// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// The Wildlife page: jewel beetles, dragonflies, snails, peacock feathers. Each mixes materials (CraftSkin): a
// beetle's iridescent wing cases over a glossy dark thorax and matte legs, a dragonfly's shimmering body under
// translucent veined wings, a snail's glossy banded shell on a wet body and slime trail, a peacock eye's iridescent
// rings. Same rules as the others (ink is the main colour, elements anchored at arc lengths and emitted in their chunk).

import simd
import PlumeMath

/// An animal's own axes: forward, side (its left) and up, about an origin.
private struct Body {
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
  // MARK: Jewel beetles

  func beetles() {
    let dark = SIMD3<Float>(0.06, 0.05, 0.05)
    for (i, s) in stations(every: size * 0.95, offset: size * 0.35) {
      let smp = path.at(s)
      let g = girth(smp) * growth(s, reach: size * 1.5, floor: 0.35)
      let L = g * (0.7 + 0.2 * r(i, 1))
      // Most walk along the stroke; one in four has taken off, wing cases up and wings out.
      let flying = r(i, 2) > 0.75
      let heading = simd_normalize(smp.t + (smp.n * rs(i, 3) + smp.b * rs(i, 4)) * 0.45)
      let lift = flying ? (smp.n * rs(i, 5) + smp.b * rs(i, 6)) * (g * 0.5) : .zero
      let b = Body(smp.p + lift, forward: heading, up: flying ? upish(smp) : smp.hand)
      let shell = scheme(i, [0, 0.08, -0.08, 0.16], fallback: [SIMD3(0.1, 0.6, 0.35), SIMD3(0.15, 0.35, 0.75),
                                                                SIMD3(0.55, 0.2, 0.6), SIMD3(0.7, 0.45, 0.1)])
      let hue = vary(shell, i, hue: 0.03, sat: 0.1, val: 0.15)
      let thoraxC = Self.mix(dark, Self.tone(hue, v: 0.5), 0.35)

      // Wing cases: two domed halves with a seam down the middle and faint lengthwise ridges, hinged at the seam.
      let open: Float = flying ? 0.95 : 0
      for sgn in [Float(1), -1] {
        let hinge = b.at(0.12 * L, 0, 0.16 * L)
        mesh.sheet(rows: 10, cols: 7, { u, w in
          let x = 0.14 * L - u * 0.62 * L
          let prof = pow(max(0, sin(.pi * (0.12 + 0.88 * pow(u, 0.85)))), 0.5) * (1 - 0.25 * u)
          let y = (0.012 + 0.29 * w * prof) * L * sgn
          let ridge = 0.008 * L * sin(w * 4 * .pi) * (1 - w)
          let z = 0.04 * L + (0.2 * L * prof + ridge) * (1 - w * w).squareRoot() * min(1, u * 8 + 0.5)
          let p = b.at(x, y, z)
          // Opened: turned about the forward axis through the hinge, up and out.
          guard open > 0 else { return p }
          let axis = b.f * sgn
          return hinge + Self.rotate(p - hinge, around: axis, by: -open) + b.f * (0.04 * L)
        }, finish: { u, w in
          let ridge = 0.5 + 0.5 * cos(w * 8 * .pi)
          let c = Self.mix(Self.tone(hue, s: 1.05, v: 0.85), Self.tone(hue, s: 0.85, v: 1.3), ridge * 0.45 + 0.35 * u)
          return CraftFinish(c, gloss: 0.85, skin: .iridescent, amount: 0.75)
        })
        if flying {
          // Hind wings: thin smoky membranes spread behind the cases.
          let root = b.at(0.06 * L, sgn * 0.08 * L, 0.18 * L)
          let out = b.dir(-0.45, sgn * 1, 0.25)
          leaf(base: root, dir: out, normal: b.u, length: L * 0.85, width: L * 0.28, shape: .lance, curl: 0.05,
               fold: 0, rows: 6, cols: 3,
               finish: { u, x in
                 let vein = pow(abs(cos(x * 3 * .pi)), 30) + (u > 0.82 ? 0.4 : 0)
                 return CraftFinish(Self.mix(SIMD3(0.42, 0.33, 0.24), dark, 0.2 + 0.5 * min(vein, 1)), gloss: 0.5,
                                    skin: .translucent, amount: 0.7)
               })
        }
      }
      // Under the cases, a dark belly so the hollow never shows.
      mesh.sphere(b.at(-0.17 * L, 0, 0.03 * L), 0.16 * L, axis: b.f, stretch: 1.7, rows: 5, sides: 8) { _ in
        CraftFinish(Self.tone(thoraxC, v: 0.8), gloss: 0.4)
      }
      // Pronotum and head: glossy, nearly black, a tint of the shell's colour.
      mesh.sphere(b.at(0.2 * L, 0, 0.12 * L), 0.15 * L, axis: b.u, stretch: 0.62, rows: 5, sides: 12) { _ in
        CraftFinish(thoraxC, gloss: 0.82)
      }
      mesh.sphere(b.at(0.36 * L, 0, 0.1 * L), 0.085 * L, axis: b.f, stretch: 0.9, rows: 4, sides: 8) { _ in
        CraftFinish(dark, gloss: 0.7)
      }
      for sgn in [Float(1), -1] {
        mesh.sphere(b.at(0.41 * L, sgn * 0.05 * L, 0.12 * L), 0.028 * L, rows: 3, sides: 6) { _ in
          CraftFinish(SIMD3(0.02, 0.02, 0.02), gloss: 0.8)
        }
        // Antennae: forward and out, with a small club.
        let a0 = b.at(0.43 * L, sgn * 0.04 * L, 0.13 * L)
        let wav = rs(i * 4 + Int(sgn + 1), 7) * 0.15
        let ant = [a0, b.at(0.55 * L, sgn * (0.1 + wav) * L, 0.2 * L), b.at(0.7 * L, sgn * (0.18 + wav) * L, 0.22 * L)]
        mesh.tube(ant, radii: [0.012 * L, 0.009 * L], sides: 4, caps: false) { _, _ in CraftFinish(dark, gloss: 0.25) }
        mesh.sphere(ant[2], 0.025 * L, axis: ant[2] - ant[1], stretch: 1.6, rows: 3, sides: 5) { _ in
          CraftFinish(dark, gloss: 0.3)
        }
        // Six jointed legs: out from the body, a knee up, down to the ground (tucked under when flying).
        for k in 0 ..< 3 {
          let x0 = (0.18 - 0.17 * Float(k)) * L
          let sweep = (Float(k) - 1) * 0.55 + 0.15 * rs(i * 8 + k, 8)
          let reach = flying ? 0.18 * L : 0.34 * L
          let hip = b.at(x0, sgn * 0.1 * L, 0.06 * L)
          let knee = b.at(x0 + sin(sweep) * reach * 0.5, sgn * (0.12 * L + cos(sweep) * reach * 0.6), 0.14 * L)
          let foot = b.at(x0 + sin(sweep) * reach * 1.1, sgn * (0.12 * L + cos(sweep) * reach),
                          flying ? -0.06 * L : -0.03 * L)
          mesh.tube([hip, knee, foot], radii: [0.022 * L, 0.018 * L, 0.012 * L], sides: 4, caps: false) { _, _ in
            CraftFinish(dark, gloss: 0.15)
          }
          mesh.sphere(knee, 0.022 * L, rows: 2, sides: 5) { _ in CraftFinish(dark, gloss: 0.2) }
        }
      }
    }
  }

  // MARK: Dragonflies

  func dragonflies() {
    for (i, s) in stations(every: size * 1.3, offset: size * 0.6) {
      let smp = path.at(s)
      let g = girth(smp) * growth(s, reach: size * 2, floor: 0.4)
      let L = g * (0.95 + 0.2 * r(i, 1))
      // Hovering: each at its own heading round the stroke, a little up or down.
      let yaw = rs(i, 2) * 0.9
      let heading = simd_normalize(smp.t * cos(yaw) + smp.b * sin(yaw) + smp.n * (rs(i, 3) * 0.25))
      let b = Body(smp.p + (smp.n * rs(i, 4) + smp.b * rs(i, 5)) * (g * 0.4), forward: heading, up: upish(smp))
      let base = scheme(i, [0, 0.12, -0.1], fallback: [SIMD3(0.1, 0.45, 0.85), SIMD3(0.15, 0.6, 0.35),
                                                        SIMD3(0.75, 0.15, 0.12)])
      let hue = vary(base, i, hue: 0.03, sat: 0.1, val: 0.12)
      let dark = Self.tone(hue, s: 0.6, v: 0.18)

      // Abdomen: long, slender, segmented (a bulge and a dark ring per segment), curving gently down at the tail.
      let segs = 10
      var pts: [Vec3] = [], radii: [Float] = []
      let n = segs * 3
      for k in 0 ... n {
        let t = Float(k) / Float(n)
        let x = -0.05 * L - t * 0.68 * L
        let droop = -0.05 * L * t * t + 0.015 * L * sin(t * 3)
        pts.append(b.at(x, 0, droop))
        let local = Float(k % 3) / 3
        let bulge = 0.85 + 0.15 * sin(.pi * local)
        radii.append(L * (0.035 - 0.012 * t + (t < 0.12 ? 0.02 * (1 - t / 0.12) : 0)) * bulge)
      }
      mesh.tube(pts, radii: radii, sides: 7, up: b.u) { k, _ in
        let ring = k % 3 == 0 ? 0.7 : 0
        let c = Self.mix(Self.tone(hue, v: 0.95 - 0.25 * Float(k) / Float(n)), dark, Float(ring))
        return CraftFinish(c, gloss: 0.7, skin: .iridescent, amount: 0.8)
      }
      // Tail claspers.
      if let tail = pts.last {
        for sgn in [Float(1), -1] {
          mesh.rod(tail, tail - b.f * (0.04 * L) + b.s * (sgn * 0.015 * L), r0: 0.008 * L, r1: 0.004 * L, sides: 3,
                   CraftFinish(dark, gloss: 0.4))
        }
      }
      // Thorax: stout, iridescent with darker stripes.
      mesh.sphere(b.at(0.05 * L, 0, 0.01 * L), 0.075 * L, axis: b.f, stretch: 1.4, rows: 6, sides: 10) { d in
        let stripe = pow(abs(sin(simd_dot(d, b.f) * 5 + simd_dot(d, b.u) * 3)), 6)
        return CraftFinish(Self.mix(Self.tone(hue, s: 0.9, v: 1.05), dark, stripe * 0.6), gloss: 0.65,
                           skin: .iridescent, amount: 0.9)
      }
      // Head and the two big glossy compound eyes, almost meeting on top.
      mesh.sphere(b.at(0.17 * L, 0, 0.0), 0.04 * L, rows: 4, sides: 8) { _ in CraftFinish(dark, gloss: 0.5) }
      let eyeC = Self.mix(Self.tone(hue, dh: 0.05, s: 1, v: 0.75), SIMD3(0.05, 0.05, 0.06), 0.35)
      for sgn in [Float(1), -1] {
        mesh.sphere(b.at(0.2 * L, sgn * 0.045 * L, 0.03 * L), 0.055 * L, rows: 5, sides: 9) { d in
          // Darker facing forward-down, a lighter crown: a hint of facets' depth.
          let k = 0.5 + 0.5 * simd_dot(d, b.u)
          return CraftFinish(Self.mix(Self.tone(eyeC, v: 0.6), eyeC, k), gloss: 0.85, skin: .wet, amount: 0.7)
        }
      }
      // Legs folded under the thorax.
      for k in 0 ..< 3 {
        for sgn in [Float(1), -1] {
          let hip = b.at((0.1 - 0.05 * Float(k)) * L, sgn * 0.03 * L, -0.04 * L)
          let knee = hip + b.dir(0.3, sgn * 0.6, -0.6) * (0.08 * L)
          let foot = knee + b.dir(0.7, sgn * 0.1, -0.4) * (0.07 * L)
          mesh.tube([hip, knee, foot], radii: [0.007 * L, 0.005 * L], sides: 3, caps: false) { _, _ in
            CraftFinish(dark, gloss: 0.2)
          }
        }
      }
      // Four wings: clear, faintly tinted, a net of veins, a dark spot (pterostigma) near each tip.
      let tint = Self.mix(SIMD3<Float>(0.42, 0.44, 0.46), hue, 0.18)
      let veinC = Self.tone(hue, s: 0.4, v: 0.12)
      let beat = rs(i, 6) * 0.25
      for (k, x0) in [Float(0.08), -0.02].enumerated() {
        for sgn in [Float(1), -1] {
          let root = b.at(x0 * L, sgn * 0.03 * L, 0.06 * L)
          let span = (k == 0 ? 0.78 : 0.74) * L
          let sweep: Float = k == 0 ? 0.12 : -0.18
          let out = b.dir(sweep, sgn, beat + 0.08)
          let back = simd_normalize(-b.f + out * simd_dot(b.f, out))
          let chord = (k == 0 ? 0.16 : 0.2) * L
          let wingN = simd_cross(out, back)
          mesh.sheet(rows: 10, cols: 4, { u, w in
            // u from root to tip, w from the leading edge (0) to the trailing edge (1).
            let width = chord * pow(sin(.pi * min(1, 0.08 + 0.92 * u)), 0.55) * (k == 1 ? 1 + 0.4 * (1 - u) * (1 - u) : 1)
            let lead = chord * 0.08 * sin(.pi * u)
            return root + out * (u * span) + back * (w * width - lead) + wingN * (0.03 * span * u * u)
          }, finish: { u, w in
            // Veins: the lines that run the length (along w multiples) and the cross veins (u multiples).
            let longV = pow(abs(cos(w * 4.5 * .pi)), 24)
            let cross = pow(abs(cos(u * 22 * .pi + w * 2)), 40) * 0.6
            let edge = Self.smooth(0.85, 1, max(w, u * 0.98)) + (w < 0.06 ? 1 : 0)
            var c = Self.mix(tint, veinC, min(1, max(longV, cross) * 0.75 + edge * 0.8))
            // The pterostigma: a small dark cell on the leading edge near the tip.
            let pu = (u - 0.86) / 0.05, pw = (w - 0.1) / 0.1
            if pu * pu + pw * pw < 1 { c = Self.tone(hue, s: 0.6, v: 0.22) }
            return CraftFinish(c, gloss: 0.6, skin: .translucent, amount: 0.55)
          })
        }
      }
    }
  }

  // MARK: Snails

  func snails() {
    // The slime trail: a thin wet ribbon lying along the stroke, faintly catching the light.
    let seg = size * 0.5
    for (_, s) in stations(every: seg) {
      let s1 = min(s + seg, path.length)
      guard s1 - s > size * 0.02 else { continue }
      let rows = max(2, Int(((s1 - s) / (size * 0.12)).rounded(.up)))
      mesh.sheet(rows: rows, cols: 2, { u, w in
        let smp = self.path.at(s + (s1 - s) * u)
        let up = self.upish(smp)
        return smp.p + simd_normalize(simd_cross(smp.t, up)) * ((w * 2 - 1) * self.girth(smp) * 0.06) + up * (self.size * 0.006)
      }, finish: { _, w in
        CraftFinish(SIMD3(0.3, 0.32, 0.34), gloss: 0.6, skin: .wet, amount: 0.9 - 0.4 * abs(w * 2 - 1))
      })
    }
    for (i, s) in stations(every: size * 1.5, offset: size * 0.8) {
      let smp = path.at(s)
      let g = girth(smp) * growth(s, reach: size * 2, floor: 0.35)
      let L = g * (0.75 + 0.2 * r(i, 1))
      let up = upish(smp)
      let b = Body(smp.p, forward: smp.t, up: up)
      // Body: soft, grey-brown, wet; the foot flat on the ground, the head raised.
      let skinC = vary(SIMD3(0.55, 0.48, 0.4), i, hue: 0.02, sat: 0.2, val: 0.15, k: 3)
      var pts: [Vec3] = [], radii: [Float] = []
      for k in 0 ... 12 {
        let t = Float(k) / 12
        let x = (-0.55 + t * 1.1) * L
        let z = 0.07 * L + max(0, t - 0.7) * 0.35 * L
        pts.append(b.at(x, 0, z))
        radii.append(L * 0.115 * (0.3 + 0.7 * pow(sin(.pi * min(1, t * 1.1 + 0.08)), 0.5)))
      }
      var rings = CraftMesh.rings(pts, radii: radii, up: b.s)
      for j in rings.indices { rings[j].aspect = 0.7 }
      mesh.tube(rings, sides: 12) { k, a in
        // Darker on top with a mottled skin, paler at the foot's edge.
        let top = 0.5 + 0.5 * sin(a * 2 * .pi)
        let mottle = 0.9 + 0.1 * sin(Float(k) * 2.3 + a * 19)
        return CraftFinish(Self.mix(Self.tone(skinC, v: 1.15), Self.tone(skinC, v: 0.7), top) * mottle, gloss: 0.45,
                           skin: .wet, amount: 0.95)
      }
      // Eye stalks (long, a dark eye at the tip) and the short lower tentacles.
      let head = pts.last ?? b.o
      for sgn in [Float(1), -1] {
        let tip = head + b.dir(0.5, sgn * 0.35, 1) * (0.32 * L)
        let mid = head + b.dir(0.4, sgn * 0.2, 1) * (0.16 * L)
        mesh.tube([head, mid, tip], radii: [0.02 * L, 0.014 * L, 0.011 * L], sides: 5, caps: false) { _, _ in
          CraftFinish(Self.tone(skinC, v: 0.9), gloss: 0.4, skin: .wet, amount: 0.9)
        }
        mesh.sphere(tip, 0.022 * L, rows: 3, sides: 6) { _ in CraftFinish(SIMD3(0.05, 0.04, 0.04), gloss: 0.7) }
        let low = head + b.dir(0.9, sgn * 0.5, -0.2) * (0.1 * L)
        mesh.tube([head, low], radii: [0.016 * L, 0.009 * L], sides: 4) { _, _ in
          CraftFinish(Self.tone(skinC, v: 0.95), gloss: 0.4, skin: .wet, amount: 0.9)
        }
      }
      // The shell: a tube along a logarithmic spiral, coiled about an axis across the body, offset sideways as it
      // grows (a right-handed whorl), glossy and banded.
      let shellC = scheme(i, [0, 0.05, -0.05], fallback: [SIMD3(0.62, 0.42, 0.22), SIMD3(0.78, 0.62, 0.4),
                                                           SIMD3(0.45, 0.3, 0.2)])
      let shell = vary(shellC, i, hue: 0.03, sat: 0.15, val: 0.12, k: 5)
      let band = Self.tone(shell, s: 1.1, v: 0.45)
      let pale = Self.mix(shell, SIMD3(0.98, 0.94, 0.86), 0.45)
      let R0 = 0.3 * L
      let c0 = b.at(-0.12 * L, 0, 0.34 * L)
      let turns: Float = 3.2
      let k = log(Float(9)) / (turns * 2 * .pi)
      let steps = 46
      var spiral: [Vec3] = [], sr: [Float] = []
      for j in 0 ... steps {
        let th = Float(j) / Float(steps) * turns * 2 * .pi
        // Radius grows outwards from the apex; th runs from the apex out to the mouth.
        let rad = R0 * exp(k * (th - turns * 2 * .pi))
        let a = th + 0.6 + rs(i, 9) * 0.3
        spiral.append(c0 + b.f * (cos(a) * rad) + b.u * (sin(a) * rad) + b.s * (rad * 0.5 - 0.12 * L))
        sr.append(rad * 0.46)
      }
      let striped = r(i, 10) > 0.25
      mesh.tube(spiral, radii: sr, sides: 9, capStart: true, capEnd: true, up: b.s) { j, a in
        let t = Float(j) / Float(steps)
        // Spiral bands round the whorl and fine growth lines across it, paler towards the lip.
        let bandK = striped ? Self.smooth(0.55, 0.75, 0.5 + 0.5 * cos(a * 2 * .pi * 3 + 1)) : 0
        let lines = 0.88 + 0.12 * pow(abs(sin(Float(j) * 2.6)), 3)
        let c = Self.mix(Self.mix(shell, band, bandK * 0.85), pale, t > 0.97 ? 0.8 : 0.15 * (1 - t))
        return CraftFinish(c * lines, gloss: 0.72)
      }
    }
  }

  // MARK: Peacock feathers

  func peacock() {
    let classic = SIMD3<Float>(0.08, 0.5, 0.42)
    let bronze = SIMD3<Float>(0.62, 0.4, 0.14)
    let navy = SIMD3<Float>(0.03, 0.06, 0.28)
    for (i, s) in stations(every: size * 1.0, offset: size * 0.3) {
      let smp = path.at(s)
      let g = girth(smp) * growth(s, reach: size * 3, floor: 0.25)
      let Lf = g * (2.6 + 0.9 * r(i, 1))
      let main = inkIsNeutral ? vary(classic, i, hue: 0.03, sat: 0.1, val: 0.12) : vary(ink, i, hue: 0.03, sat: 0.1, val: 0.12)
      // Fanned out along the stroke: rising off the wrist's up, leaning back, spread side to side.
      let side0 = simd_cross(smp.t, smp.hand)
      let dir = simd_normalize(smp.hand + smp.t * (-0.35 + 0.2 * rs(i, 2)) + side0 * (0.45 * rs(i, 3)))
      let side = CraftPath.perpendicular(side0, to: dir) ?? CraftMesh.basis(dir).0
      let face = simd_cross(dir, side)
      // The shaft droops a little towards the tip.
      func shaft(_ t: Float) -> Vec3 { smp.p + dir * (t * Lf) - face * (0.08 * Lf * t * t) }
      let shaftPts = (0 ... 8).map { shaft(Float($0) / 8) }
      let shaftC = Self.mix(SIMD3(0.72, 0.62, 0.42), main, 0.2)
      mesh.tube(shaftPts, radii: (0 ... 8).map { Lf * (0.008 - 0.005 * Float($0) / 8) }, sides: 4) { _, _ in CraftFinish(shaftC, gloss: 0.45) }
      // Loose barbs along the lower shaft: fine filaments in metallic green-bronze.
      let barbs = 16
      for k in 0 ..< barbs {
        let t = 0.1 + 0.68 * Float(k) / Float(barbs)
        for sgn in [Float(1), -1] {
          let root = shaft(t)
          let len = Lf * (0.12 + 0.1 * t) * (0.8 + 0.4 * r(i * 64 + k * 2 + Int(sgn + 1), 11))
          let out = simd_normalize(side * sgn + dir * 1.4 - face * 0.2)
          let end = root + out * len - face * (len * 0.2) + dir * (len * 0.15)
          let c = Self.tone(Self.mix(main, bronze, 0.2 + 0.45 * r(i * 64 + k, 12)), v: 0.75 + 0.3 * t)
          mesh.rod(root, end, r0: 0.0028 * Lf, r1: 0.0012 * Lf, sides: 3, caps: false,
                   CraftFinish(c, gloss: 0.5, skin: .iridescent, amount: 0.35))
        }
      }
      // The eye: concentric rings on a vane near the tip (navy heart, turquoise, bronze, green, a golden fringe).
      let ec = shaft(0.86)
      let A = 0.19 * Lf, B = 0.17 * Lf
      let turq = Self.tone(main, dh: -0.06, s: 1, v: 1.25)
      let heart = Self.mix(navy, Self.tone(main, dh: 0.1, v: 0.35), 0.3)
      let fringe = Self.tone(Self.mix(main, SIMD3(0.8, 0.72, 0.3), 0.35), v: 0.8)
      mesh.sheet(rows: 6, cols: 16, { u, w in
        let a = w * 2 * .pi
        // Wider towards the tip, a little heart-shaped near the shaft.
        let rr = u * (1 + 0.12 * cos(a))
        let x = cos(a) * A * rr, y = sin(a) * B * rr * (1 + 0.15 * cos(a))
        return ec + dir * x + side * y + face * (0.03 * Lf * (1 - rr * rr))
      }, finish: { u, w in
        // The rings sit off-centre, towards the base: the heart is lower than the vane's middle.
        let a = w * 2 * .pi
        let d = u * (1 + 0.18 * cos(a))
        let c: SIMD3<Float>
        if d < 0.32 { c = heart } else if d < 0.46 { c = Self.mix(heart, turq, Self.smooth(0.32, 0.38, d)) }
        else if d < 0.62 { c = Self.mix(turq, bronze, Self.smooth(0.46, 0.52, d)) }
        else if d < 0.82 { c = Self.mix(bronze, main, Self.smooth(0.62, 0.7, d)) }
        else { c = Self.mix(main, fringe, Self.smooth(0.82, 1, d)) }
        return CraftFinish(c, gloss: 0.6, skin: .iridescent, amount: 0.3)
      }, back: { _, _ in CraftFinish(Self.tone(main, s: 0.6, v: 0.45), gloss: 0.3) })
      // Fringe filaments radiating past the eye's edge.
      for k in 0 ..< 14 {
        let a = Float(k) / 14 * 2 * .pi
        let rim = ec + dir * (cos(a) * A * 0.95) + side * (sin(a) * B * 0.95)
        let out = simd_normalize(dir * cos(a) * 1.2 + side * sin(a) + dir * 0.6)
        let len = Lf * (0.06 + 0.06 * r(i * 64 + k, 13))
        mesh.rod(rim, rim + out * len, r0: 0.0035 * Lf, r1: 0.001 * Lf, sides: 3, caps: false,
                 CraftFinish(fringe, gloss: 0.5, skin: .iridescent, amount: 0.3))
      }
    }
  }
}
