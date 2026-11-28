// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// The Sea page, open water: a school of silver fish, a curling wave, bubbles, koi, manta rays, glowing plankton,
// seahorses, sea turtles, a shipwreck and nautilus shells. Swimmers pose themselves along the stroke, frozen mid-motion
// (a flick of the tail, a banked wing, a flipper on the downstroke); the wave and the wreck stand on it in world up.
// Iridescent scales, soap films and nacre, wet skins, translucent fins and wave lips, glow for the plankton. Same rules
// as the others (ink is the main colour, elements anchored at arc lengths and emitted in their chunk).

import simd
import PlumeMath

/// A swimmer's own axes: forward, side (its left) and up, about an origin.
private struct Swimmer {
  var o: Vec3
  var f: Vec3
  var s: Vec3
  var u: Vec3

  init(_ o: Vec3, forward: Vec3, up: Vec3) {
    self.o = o
    f = simd_length(forward) > 1e-6 ? simd_normalize(forward) : Vec3(0, 0, 1)
    u = CraftPath.perpendicular(up, to: f) ?? CraftMesh.basis(f).0
    s = simd_cross(u, f)
  }

  func at(_ x: Float, _ y: Float, _ z: Float) -> Vec3 { o + f * x + s * y + u * z }
  func dir(_ x: Float, _ y: Float, _ z: Float) -> Vec3 { simd_normalize(f * x + s * y + u * z) }
}

/// A wreck's hull frame at a point of the stroke: height, half beam, and its listed axes.
private struct WreckFrame {
  var H: Float
  var W: Float
  var fwd: Vec3
  var side: Vec3
  var up: Vec3
}

/// Catmull-Rom through `pts`, `per` points per span, both ends included.
private func oceanCurve(_ pts: [Vec3], per: Int) -> [Vec3] {
  guard pts.count >= 2, per >= 1 else { return pts }
  let n = pts.count
  var out: [Vec3] = []
  for i in 0 ..< n - 1 {
    for j in 0 ..< per {
      out.append(CraftPath.catmullRom(pts[max(i - 1, 0)], pts[i], pts[i + 1], pts[min(i + 2, n - 1)],
                                      Float(j) / Float(per)))
    }
  }
  out.append(pts[n - 1])
  return out
}

/// `values` linearly resampled to match `oceanCurve(_, per:)`.
private func oceanLerp(_ values: [Float], per: Int) -> [Float] {
  guard values.count >= 2 else { return values }
  var out: [Float] = []
  for i in 0 ..< values.count - 1 {
    for j in 0 ..< per { out.append(values[i] + (values[i + 1] - values[i]) * Float(j) / Float(per)) }
  }
  out.append(values[values.count - 1])
  return out
}

/// A point `w` (0...1) of the way along a polyline, by index.
private func oceanAlong(_ pts: [Vec3], _ w: Float) -> Vec3 {
  let f = min(max(w, 0), 1) * Float(pts.count - 1)
  let j = min(Int(f), pts.count - 2)
  return pts[j] + (pts[j + 1] - pts[j]) * (f - Float(j))
}

extension CraftBuilder {
  /// An ellipsoid with radii `rx`, `ry`, `rz` along `ex`, `ey`, `ez`, pushed by `bump(dir)`; `finish(dir)` gets the unit
  /// direction in the (ex, ey, ez) frame.
  private func oceanEllipsoid(_ c: Vec3, ex: Vec3, ey: Vec3, ez: Vec3, rx: Float, ry: Float, rz: Float, rows: Int,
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

  /// A body tube through `pts`, its section `radii` tall and `aspect` as wide (flattened across `up`).
  private func oceanBody(_ pts: [Vec3], radii: [Float], up: Vec3, aspect: Float, sides: Int, capStart: Bool = true,
                         capEnd: Bool = true, finish: (Int, Float) -> CraftFinish) {
    var rings = CraftMesh.rings(pts, radii: radii, up: up)
    for j in rings.indices { rings[j].aspect = aspect }
    mesh.tube(rings, sides: sides, capStart: capStart, capEnd: capEnd, finish: finish)
  }

  /// A round eye: a dark pupil looking out along `look`, a metallic iris round it.
  private func oceanEye(_ c: Vec3, _ r: Float, look: Vec3, iris: SIMD3<Float>) {
    mesh.sphere(c, r, axis: look, rows: 3, sides: 6) { d in
      let k = simd_dot(d, look)
      return CraftFinish(k > 0.55 ? SIMD3(0.02, 0.02, 0.03) : iris, gloss: 0.9, skin: .wet, amount: 0.8)
    }
  }

  // MARK: Fish school

  func fishSchool() {
    let steel = SIMD3<Float>(0.22, 0.34, 0.48)
    let back = inkIsNeutral ? steel : Self.mix(steel, tone(s: 1.1, v: 0.8), 0.7)
    for (i, s) in stations(every: size * 0.65, offset: size * 0.2) {
      let smp = path.at(s)
      let grow = growth(s, reach: size * 2, floor: 0.3)
      let g = girth(smp)
      let up0 = upish(smp)
      let side0 = simd_cross(smp.t, up0)
      let count = 2 + Int(r(i, 1) * 2.4)
      for m in 0 ..< count {
        let key = i * 8 + m
        // Spread through a lens round the stroke, wider than tall.
        let a = r(key, 2) * 2 * .pi, rad = r(key, 3).squareRoot()
        let off = side0 * (cos(a) * rad * g * 0.8) + up0 * (sin(a) * rad * g * 0.5) + smp.t * (rs(key, 4) * size * 0.2)
        // All heading on along the stroke, each a little its own way.
        let heading = smp.t + side0 * (0.14 * rs(key, 5)) + up0 * (0.1 * rs(key, 6))
        let L = g * (0.34 + 0.12 * r(key, 7)) * grow
        let b = Swimmer(smp.p + off, forward: heading, up: up0)
        silverFish(key, b, L: L, back: vary(back, key, hue: 0.02, sat: 0.12, val: 0.12))
      }
    }
  }

  /// One small fish, nose at +x: a slim, flattened body flicked into an S, a forked tail, a dorsal fin, pectorals, eyes.
  private func silverFish(_ key: Int, _ b: Swimmer, L: Float, back: SIMD3<Float>) {
    let silver = SIMD3<Float>(0.8, 0.84, 0.88)
    let belly = SIMD3<Float>(0.97, 0.97, 0.96)
    let flank = Self.mix(silver, back, 0.12)
    let line = Self.mix(Self.tone(back, s: 0.7, v: 1.5), silver, 0.3)
    let phase = r(key, 8) * 2 * .pi
    let amp = L * (0.05 + 0.06 * r(key, 9))
    let n = 9
    var pts: [Vec3] = [], radii: [Float] = []
    for k in 0 ... n {
      let t = Float(k) / Float(n)
      // The head holds its line, the tail swings: a frozen flick.
      let y = amp * pow(t, 1.6) * sin(phase + t * 3.2)
      pts.append(b.at(L * (0.5 - 0.88 * t), y, 0))
      let k0 = min(0.94, 0.06 + 0.88 * t)
      radii.append(L * 0.12 * pow(sin(.pi * pow(k0, 0.8)), 0.75))
    }
    oceanBody(pts, radii: radii, up: b.u, aspect: 0.5, sides: 8, capEnd: false) { k, a in
      let top = cos(a * 2 * .pi)  // 1 along the back, -1 along the belly
      var c = Self.mix(flank, back, Self.smooth(0.2, 0.75, top))
      c = Self.mix(c, belly, Self.smooth(-0.3, -0.8, top))
      // A bright line along each flank, the gill cover behind the head a shade darker.
      c = Self.mix(c, line, Self.smooth(0.12, 0, abs(top - 0.3)) * 0.6)
      if k == 2 { c = Self.tone(c, v: 0.85) }
      return CraftFinish(c, gloss: 0.9, skin: .iridescent, amount: 0.4)
    }
    for sgn in [Float(1), -1] {
      let hw = radii[1] * 0.5
      oceanEye(pts[1] + b.s * (sgn * hw * 0.85) + b.u * (radii[1] * 0.2), L * 0.024, look: b.s * sgn,
               iris: SIMD3(0.62, 0.58, 0.45))
      let root = pts[2] + b.s * (sgn * radii[2] * 0.42) - b.u * (radii[2] * 0.35)
      leaf(base: root, dir: b.dir(-1, sgn * 0.7, -0.35), normal: b.u, length: L * 0.16, width: L * 0.07, shape: .lance,
           curl: 0, fold: 0, rows: 2, cols: 1,
           finish: { u, _ in CraftFinish(Self.mix(silver, back, 0.2 + 0.3 * u), gloss: 0.6, skin: .translucent, amount: 0.6) })
    }
    // The forked tail, fanned across the body.
    let tailBack = simd_normalize(pts[n] - pts[n - 1])
    let tailUp = CraftPath.perpendicular(b.u, to: tailBack) ?? b.u
    let fin = Self.mix(silver, back, 0.4)
    mesh.sheet(rows: 3, cols: 4, { u, w in
      let x = 2 * w - 1
      let reach = L * 0.2 * (0.45 + 0.55 * pow(abs(x), 0.7))
      return pts[n] + tailBack * (u * reach - L * 0.015) + tailUp * (x * (L * 0.024 + u * L * 0.11))
    }, finish: { u, w in
      let ray = 0.85 + 0.15 * cos((2 * w - 1) * 7 * .pi)
      return CraftFinish(Self.mix(fin, back, u * 0.5) * ray, gloss: 0.6, skin: .translucent, amount: 0.6)
    })
    // The dorsal fin: a small swept triangle on the back.
    let d0 = pts[3] + b.u * (radii[3] * 0.85), d1 = pts[5] + b.u * (radii[5] * 0.85)
    mesh.sheet(rows: 3, cols: 2, { u, w in
      let h = L * 0.1 * (u < 0.25 ? 0.4 + 2.4 * u : (1 - u) / 0.75)
      return d0 + (d1 - d0) * (u + w * 0.35) + b.u * (w * h)
    }, finish: { _, w in CraftFinish(Self.mix(back, fin, w), gloss: 0.6, skin: .translucent, amount: 0.5) })
  }

  // MARK: Curling wave

  func curlingWave() {
    let sea = inkIsNeutral ? SIMD3<Float>(0.08, 0.45, 0.58) : ink
    let deep = Self.tone(sea, dh: 0.03, s: 1.15, v: 0.38)
    let light = Self.mix(Self.tone(sea, dh: -0.06, s: 0.8, v: 1.45), Self.white, 0.15)
    let foam = SIMD3<Float>(0.95, 0.97, 0.98)
    let ph1 = r(0, 90) * 6.28, ph2 = r(0, 91) * 6.28
    let up = Self.worldUp
    // The wave's height along the stroke: pressure, a slow swell, rising from the start and building near the tip.
    func height(_ smp: CraftPath.Sample) -> Float {
      let swell = 1 + 0.14 * sin(smp.s / size * 1.3 + ph1) + 0.07 * sin(smp.s / size * 3.1 + ph2)
      let rise = taper(smp.s, start: size * 1.2, end: 0, floor: 0.3) * growth(smp.s, reach: size * 1.5, floor: 0.35)
      return girth(smp) * 1.0 * swell * rise
    }
    // The way the wave runs: across the stroke, to its left.
    func across(_ smp: CraftPath.Sample) -> Vec3 {
      simd_cross(up, CraftMesh.horizontal(smp.t, fallback: smp.b))
    }
    // Sections in (across, up) in units of the height: the back slope over the crest and the curling lip, and the
    // concave face under it, from the trough up to the crest.
    let lip = oceanCurve([Vec3(-1.1, 0, 0), Vec3(-0.7, 0.12, 0), Vec3(-0.35, 0.42, 0), Vec3(-0.08, 0.78, 0),
                          Vec3(0.18, 1.02, 0), Vec3(0.5, 1.12, 0), Vec3(0.82, 1.05, 0), Vec3(1.1, 0.85, 0),
                          Vec3(1.25, 0.58, 0), Vec3(1.22, 0.36, 0), Vec3(1.1, 0.24, 0)], per: 2)
    let face = oceanCurve([Vec3(2.0, 0, 0), Vec3(1.5, 0.02, 0), Vec3(1.0, 0.07, 0), Vec3(0.6, 0.2, 0),
                           Vec3(0.32, 0.45, 0), Vec3(0.22, 0.75, 0), Vec3(0.3, 0.98, 0), Vec3(0.48, 1.08, 0)], per: 2)
    func place(_ smp: CraftPath.Sample, _ q: Vec3) -> Vec3 {
      let H = height(smp)
      return smp.p + across(smp) * (q.x * H) + up * (q.y * H)
    }
    let seg = size * 1.0
    for (_, s) in stations(every: seg) {
      let s1 = min(s + seg, path.length)
      guard s1 - s > size * 0.02 else { continue }
      let rows = max(1, Int(((s1 - s) / (size * 0.17)).rounded(.up)))
      let lc = lip.count - 1
      mesh.sheet(rows: rows, cols: lc, { u, w in
        place(self.path.at(s + (s1 - s) * u), lip[min(Int((w * Float(lc)).rounded()), lc)])
      }, finish: { u, w in
        // Deep on the back slope, clearing towards the crest, the thin lip lit through and frothing at its edge.
        var c = w < 0.55 ? Self.mix(deep, sea, Self.smooth(0.1, 0.55, w)) : Self.mix(sea, light, Self.smooth(0.55, 0.85, w))
        c = Self.mix(c, foam, Self.smooth(0.86, 1, w) * 0.75)
        let streak = 0.92 + 0.08 * sin(w * 47 + u * 2.3 + s * 3)
        return CraftFinish(c * streak, gloss: 0.45, skin: .translucent, amount: 0.4 + 0.6 * w)
      })
      let fc = face.count - 1
      mesh.sheet(rows: rows, cols: fc, { u, w in
        place(self.path.at(s + (s1 - s) * u), face[min(Int((w * Float(fc)).rounded()), fc)])
      }, finish: { u, w in
        var c = Self.mix(Self.tone(sea, v: 0.55), Self.mix(sea, light, 0.5), pow(w, 1.3))
        c = Self.mix(c, foam, Self.smooth(0.2, 0, w) * 0.6)
        let streak = 0.92 + 0.08 * sin(w * 31 + u * 1.7 + s * 5)
        return CraftFinish(c * streak, gloss: 0.45, skin: .translucent, amount: 0.5 + 0.5 * w)
      })
    }
    // A rope of foam along the falling lip.
    let lipTip = lip[lip.count - 1]
    offsetTube(from: 0, to: path.length, step: size * 0.1, sides: 6, offset: { smp in place(smp, lipTip) - smp.p },
               radius: { smp in
                 let lump = 1 + 0.3 * sin(smp.s / self.size * 9 + ph1) + 0.2 * sin(smp.s / self.size * 23)
                 return height(smp) * 0.075 * lump
               }, finish: { _, _ in CraftFinish(foam, gloss: 0.2, skin: .velvet, amount: 0.8) })
    // Froth on the crest and over the lip, spray flung ahead, spindrift blown back off the top.
    for (i, s) in stations(every: size * 0.2, offset: size * 0.05) {
      let smp = path.at(s)
      let H = height(smp)
      let ac = across(smp), fwd = CraftMesh.horizontal(smp.t, fallback: smp.b)
      if i % 2 == 0 {
        let key = i * 4
        let w = 0.8 + 0.2 * pow(r(key, 1), 0.6)
        let p = place(smp, oceanAlong(lip, w)) + fwd * (rs(key, 2) * size * 0.07)
        let rr = H * (0.03 + 0.035 * r(key, 3))
        mesh.sphere(p, rr, axis: simd_normalize(up + ac * rs(key, 4)), stretch: 0.7, rows: 4, sides: 8) { d in
          CraftFinish(Self.mix(foam, light, 0.25 * max(0, -d.y)), gloss: 0.3, skin: .velvet, amount: 0.7)
        }
      }
      // Foam claws: fingers of white water reaching out over the throwing lip and curling down.
      do {
        let w = 0.66 + 0.16 * r(i, 14)
        let a0 = oceanAlong(lip, w - 0.03), a1 = oceanAlong(lip, w), a2 = oceanAlong(lip, w + 0.03)
        let d1 = simd_normalize(ac * (a1.x - a0.x) + up * (a1.y - a0.y))
        let d2 = simd_normalize(ac * (a2.x - a1.x) + up * (a2.y - a1.y))
        let axis = CraftPath.perpendicular(simd_cross(d1, d2), to: d2) ?? fwd
        let outward = simd_cross(d2, axis)
        let start = place(smp, a1) + fwd * (rs(i, 11) * size * 0.05) - outward * (H * 0.03)
        let dir = simd_normalize(d2 * 0.7 + outward * 0.7)
        let len = H * (0.065 + 0.06 * r(i, 12))
        let claw = Self.spiral(from: start, dir: dir, axis: axis, step: len, turn: 0.5 + 0.25 * r(i, 13), shrink: 0.85,
                               count: 7)
        let radii = (0 ..< claw.count).map { H * 0.055 * (1 - 0.85 * Float($0) / Float(claw.count - 1)) }
        mesh.tube(claw, radii: radii, sides: 5, caps: false) { k, _ in
          CraftFinish(Self.mix(light, foam, min(1, 0.5 + Float(k) * 0.15)), gloss: 0.3, skin: .velvet, amount: 0.7)
        }
      }
      // Spray: drops stretched along their flight.
      let fromLip = r(i, 5) < 0.6
      let origin = place(smp, fromLip ? lipTip : lip[10])
      let fling = fromLip ? simd_normalize(ac * 0.9 + up * (0.6 * rs(i, 6)) + fwd * (0.3 * rs(i, 7)))
        : simd_normalize(-ac * 0.8 + up * (0.5 + 0.4 * r(i, 6)) + fwd * (0.3 * rs(i, 7)))
      let dist = H * (0.08 + 0.45 * r(i, 8))
      let dr = H * (0.012 + 0.02 * r(i, 9)) * (1 - 0.4 * dist / max(H, 1e-5))
      mesh.sphere(origin + fling * dist, dr, axis: fling, stretch: 1.8, rows: 3, sides: 5) { _ in
        CraftFinish(Self.mix(light, Self.white, 0.6), gloss: 0.9, skin: .wet, amount: 1)
      }
    }
    // White water churning where the lip lands: a rope of foam on the water and a few clots.
    offsetTube(from: 0, to: path.length, step: size * 0.1, sides: 6, offset: { smp in place(smp, Vec3(1.3, 0.03, 0)) - smp.p },
               radius: { smp in
                 let lump = 1 + 0.35 * sin(smp.s / self.size * 7 + ph2) + 0.2 * sin(smp.s / self.size * 17)
                 return height(smp) * 0.06 * lump
               }, finish: { _, _ in CraftFinish(foam, gloss: 0.25, skin: .velvet, amount: 0.7) })
    for (i, s) in stations(every: size * 0.45, offset: size * 0.12) {
      let smp = path.at(s)
      let H = height(smp)
      let ac = across(smp), fwd = CraftMesh.horizontal(smp.t, fallback: smp.b)
      for m in 0 ..< 1 {
        let key = i * 4 + m
        let p = smp.p + ac * (H * (1.45 + 0.4 * r(key, 1))) + fwd * (rs(key, 2) * size * 0.18) + up * (H * 0.03)
        mesh.sphere(p, H * (0.06 + 0.07 * r(key, 3)), axis: up, stretch: 0.4, rows: 4, sides: 8) { d in
          CraftFinish(Self.mix(foam, light, 0.3 * max(0, -d.y)), gloss: 0.3, skin: .velvet, amount: 0.7)
        }
      }
    }
  }

  // MARK: Bubbles

  func bubbles() {
    let film: [SIMD3<Float>] = [SIMD3(0.95, 0.7, 0.95), SIMD3(0.68, 0.94, 0.98), SIMD3(0.98, 0.93, 0.68),
                                SIMD3(0.74, 0.8, 1.0)]
    let tint = inkIsNeutral ? SIMD3<Float>(0.84, 0.9, 0.96) : Self.mix(ink, Self.white, 0.4)
    for (i, s) in stations(every: size * 0.24, offset: size * 0.1) {
      let smp = path.at(s)
      let grow = growth(s, reach: size * 1.5, floor: 0.3)
      let g = girth(smp)
      let up0 = upish(smp), side0 = simd_cross(smp.t, up0)
      let count = 1 + Int(r(i, 1) * 2.3)
      for m in 0 ..< count {
        let key = i * 8 + m
        // Mostly small, now and then a big one.
        let k = pow(r(key, 2), 2.4)
        let R = g * (0.035 + 0.24 * k) * grow
        let a = r(key, 3) * 2 * .pi, rad = g * 0.6 * r(key, 4).squareRoot()
        // Clustered round the stroke, the small ones strung out higher (rising faster).
        let rise = Self.worldUp * (g * 0.4 * r(key, 5) * (1 - k))
        let c = smp.p + side0 * (cos(a) * rad) + up0 * (sin(a) * rad) + rise + smp.t * (rs(key, 6) * size * 0.1)
        // Wobbling: squashed along a tilted axis, the big ones the most.
        let axis = simd_normalize(Self.worldUp + (smp.t * rs(key, 7) + side0 * rs(key, 8)) * 0.4)
        let stretch = 1 - (0.05 + 0.16 * k) * (0.5 + 0.5 * r(key, 9))
        let big = R > g * 0.09
        let swirl = r(key, 10) * 6.28
        let tintK = 0.35 + 0.2 * r(key, 11)
        mesh.sphere(c, R, axis: axis, stretch: stretch, rows: big ? 8 : 5, sides: big ? 14 : 8) { d in
          // Thin-film bands flowing round it.
          let band = (d.y * 2.2 + sin(d.x * 3 + swirl) * 0.8 + swirl) * 0.7
          let f = band - band.rounded(.down)
          let j = Int(band.rounded(.down)) & 3
          let c = Self.mix(Self.mix(film[j], film[(j + 1) & 3], Self.smooth(0.3, 0.7, f)), tint, tintK)
          return CraftFinish(c, gloss: 0.95, skin: .iridescent, amount: 1)
        }
        guard big else { continue }
        // The window highlight and a faint one opposite.
        let hd = simd_normalize(Self.worldUp * 0.8 + side0 * 0.35 + smp.t * 0.25)
        mesh.sphere(c + hd * (R * 0.93), R * 0.2, axis: hd, stretch: 0.3, rows: 3, sides: 6) { _ in
          CraftFinish(Self.white, gloss: 1, glow: 0.6)
        }
        mesh.sphere(c - hd * (R * 0.94), R * 0.08, axis: hd, stretch: 0.3, rows: 2, sides: 5) { _ in
          CraftFinish(Self.mix(tint, Self.white, 0.6), gloss: 1, glow: 0.35)
        }
      }
    }
  }

  // MARK: Koi

  func koi() {
    let red = inkIsNeutral ? SIMD3<Float>(0.95, 0.4, 0.08) : ink
    let white = SIMD3<Float>(0.97, 0.95, 0.91)
    let sumi = SIMD3<Float>(0.06, 0.06, 0.07)
    let wave = 1.4 / size
    let ph0 = r(0, 92) * 6.28
    for (i, s) in stations(every: size * 0.7, offset: size * 0.3) {
      let smp = path.at(s)
      let grow = growth(s, reach: size * 2, floor: 0.3)
      let g = girth(smp)
      let L = g * (0.95 + 0.3 * r(i, 1)) * grow
      let up0 = upish(smp), side0 = simd_cross(smp.t, up0)
      // Two lanes braided round the stroke: each koi on the other side from the last, weaving across.
      let lane: Float = i % 2 == 0 ? 1 : -1
      let ph = s * wave + ph0
      let A = g * 0.42
      let off = side0 * (lane * A * sin(ph)) + up0 * (lane * g * 0.13 * cos(ph))
      let heading = smp.t + side0 * (lane * A * wave * cos(ph)) + up0 * (0.08 * rs(i, 2))
      let b = Swimmer(smp.p + off, forward: heading, up: up0)
      let toSide = simd_dot(side0, b.s)
      let flick = r(i, 3) * 6.28
      let n = 15
      var pts: [Vec3] = [], radii: [Float] = []
      for k in 0 ... n {
        let t = Float(k) / Float(n)
        let x = L * (0.5 - 0.82 * t)
        // The body follows the weave, and the tail swings on its own.
        let bend = lane * A * (sin(ph - wave * x) - sin(ph) + wave * x * cos(ph))
        let y = bend * toSide + L * 0.07 * pow(t, 2) * sin(flick + t * 2.5)
        pts.append(b.at(x, y, 0))
        let k0 = min(0.9, 0.1 + 0.95 * pow(t, 0.85))
        radii.append(L * 0.125 * pow(sin(.pi * k0), 0.6))
      }
      let type = r(i, 4)
      let seed = r(i, 5) * 20
      let metal = type > 0.88
      let gold = Self.mix(Self.tone(red, s: 0.75, v: 1.15), SIMD3(0.98, 0.9, 0.6), 0.6)
      let redV = vary(red, i, hue: 0.03, sat: 0.1, val: 0.1)
      // Patterns: kohaku (red on white), tancho (a red crown), sanke (with black spots), showa (black ground), ogon.
      func skin(_ t: Float, _ a: Float) -> SIMD3<Float> {
        let top = cos(a * 2 * .pi)
        let n1 = sin(t * 9 + seed) * sin(a * 2 * .pi * 2 + seed * 1.3) + 0.6 * sin(t * 17 - seed * 0.7 + a * 5)
        let patch = Self.smooth(0.05, 0.3, n1 + top * 0.5 - 0.15) * Self.smooth(-0.45, 0.05, top)
        let spots = Self.smooth(0.55, 0.75, sin(t * 23 + seed) * sin(a * 31 - seed)) * Self.smooth(-0.1, 0.4, top)
        if metal { return Self.mix(gold, Self.white, Self.smooth(-0.2, -0.9, top) * 0.4) }
        if type < 0.38 { return Self.mix(white, redV, patch) }
        if type < 0.5 {
          let dt = (t - 0.12) / 0.09, da = min(a, 1 - a) / 0.11
          return dt * dt + da * da < 1 ? redV : white
        }
        if type < 0.74 { return Self.mix(Self.mix(white, redV, patch), sumi, spots) }
        let n2 = sin(t * 13 - seed) * sin(a * 2 * .pi * 3 + seed) + top * 0.3
        let base = Self.mix(Self.mix(sumi, redV, patch), white, Self.smooth(0.35, 0.6, n2))
        return Self.mix(base, white, Self.smooth(-0.5, -0.9, top) * 0.7)
      }
      oceanBody(pts, radii: radii, up: b.u, aspect: 0.8, sides: 12) { k, a in
        let t = Float(k) / Float(n)
        let scales = 0.95 + 0.05 * sin(t * 44) * sin(a * 2 * .pi * 10)
        return CraftFinish(skin(t, a) * scales, gloss: metal ? 0.95 : 0.75, skin: .wet, amount: 0.6)
      }
      let finC = Self.mix(white, metal ? gold : redV, type < 0.38 || metal ? 0.25 : 0.1)
      let long = r(i, 6) > 0.45
      // Eyes and barbels.
      for sgn in [Float(1), -1] {
        oceanEye(pts[1] + b.s * (sgn * radii[1] * 0.68) + b.u * (radii[1] * 0.3), L * 0.025, look: b.s * sgn,
                 iris: SIMD3(0.9, 0.75, 0.4))
        let m0 = pts[0] + b.s * (sgn * radii[0] * 0.5) - b.u * (radii[0] * 0.3)
        mesh.tube([m0, m0 + b.dir(0.5, sgn * 0.6, -0.4) * (L * 0.05), m0 + b.dir(0.1, sgn * 1, -0.6) * (L * 0.08)],
                  radii: [L * 0.009, L * 0.006, L * 0.003], sides: 4, caps: false) { _, _ in
          CraftFinish(Self.tone(finC, v: 0.85), gloss: 0.5)
        }
        // Pectoral fins: big rounded paddles, black-based on a showa.
        let root = pts[3] + b.s * (sgn * radii[3] * 0.6) - b.u * (radii[3] * 0.55)
        let pl = L * (long ? 0.3 : 0.22)
        leaf(base: root, dir: b.dir(-0.7, sgn * 0.8, -0.35), normal: b.u + b.s * (sgn * 0.3), length: pl, width: pl * 0.7,
             shape: .ovate, curl: -0.1, fold: 0.1, ruffle: long ? 0.8 : 0.3, rows: 4, cols: 3,
             finish: { u, x in
               let ray = 0.9 + 0.1 * cos(x * 9)
               var c = Self.mix(finC, Self.white, u * 0.3)
               if type >= 0.74, !metal, u < 0.35 { c = sumi }
               return CraftFinish(c * ray, gloss: 0.5, skin: .translucent, amount: 0.7)
             })
        // Pelvic fins.
        let pr = pts[8] + b.s * (sgn * radii[8] * 0.3) - b.u * (radii[8] * 0.85)
        leaf(base: pr, dir: b.dir(-1, sgn * 0.5, -0.5), normal: b.u, length: L * 0.1, width: L * 0.06, shape: .ovate,
             curl: 0, fold: 0, rows: 2, cols: 2,
             finish: { _, _ in CraftFinish(finC, gloss: 0.5, skin: .translucent, amount: 0.7) })
      }
      // Dorsal fin: low and long down the back, its edge rippling.
      let back0 = 4, back1 = 11
      mesh.sheet(rows: 7, cols: 2, { u, w in
        let f = Float(back0) + u * Float(back1 - back0)
        let j = min(Int(f), n - 1)
        let p = pts[j] + (pts[j + 1] - pts[j]) * (f - Float(j))
        let rr = radii[j] + (radii[j + 1] - radii[j]) * (f - Float(j))
        let h = L * (0.08 * pow(sin(.pi * min(1, u * 1.2 + 0.05)), 0.6) + 0.01) * (long ? 1.3 : 1)
        return p + b.u * (rr * 0.9 + w * h) - b.f * (w * h * 0.4) + b.s * (w * h * 0.15 * sin(u * 9 + flick))
      }, finish: { _, w in CraftFinish(Self.mix(skin(0.4, 0), finC, w), gloss: 0.5, skin: .translucent, amount: 0.7) })
      // Tail: a broad fan, long and trailing on the butterfly koi, swaying.
      let back = simd_normalize(pts[n] - pts[n - 1])
      let tailUp = CraftPath.perpendicular(b.u, to: back) ?? b.u
      let tailSide = simd_cross(back, tailUp)
      let tl = L * (long ? 0.45 : 0.28)
      mesh.sheet(rows: 5, cols: 4, { u, w in
        let x = 2 * w - 1
        let reach = tl * (0.62 + 0.38 * pow(abs(x), 0.8))
        let spread = L * 0.03 + u * L * (long ? 0.24 : 0.16)
        let sway = L * 0.09 * u * u * sin(flick + u * 2.2 + x * 0.6)
        return pts[n] + back * (u * reach - L * 0.02) + tailUp * (x * spread) + tailSide * sway
      }, finish: { u, w in
        let ray = 0.88 + 0.12 * cos((2 * w - 1) * 9)
        let c = Self.mix(Self.mix(finC, skin(0.95, 0), 0.5 * (1 - u)), Self.white, u * 0.25)
        return CraftFinish(c * ray, gloss: 0.5, skin: .translucent, amount: 0.7)
      })
    }
  }

  // MARK: Manta rays

  func mantaRays() {
    let navy = SIMD3<Float>(0.09, 0.11, 0.16)
    let backC = inkIsNeutral ? navy : Self.tone(ink, s: 0.85, v: 0.6)
    let pale = SIMD3<Float>(0.9, 0.9, 0.88)
    for (i, s) in stations(every: size * 1.5, offset: size * 0.7) {
      let smp = path.at(s)
      let grow = growth(s, reach: size * 2.5, floor: 0.3)
      let g = girth(smp)
      let L = g * (0.72 + 0.2 * r(i, 1)) * grow
      let S = L * 1.25
      let up0 = upish(smp), side0 = simd_cross(smp.t, up0)
      // Banking into the turn: how the stroke curves sideways here.
      let ahead = path.at(s + size * 0.4).t, behind = path.at(s - size * 0.4).t
      let turn = simd_dot(ahead - behind, side0)
      let bank = max(-0.7, min(0.7, -turn * 1.5)) + 0.2 * rs(i, 2)
      let up = Self.rotate(up0, around: smp.t, by: bank)
      let heading = smp.t + up0 * (0.15 * rs(i, 3)) + side0 * (0.1 * rs(i, 4))
      let b = Swimmer(smp.p + (side0 * rs(i, 5) + up0 * rs(i, 6)) * (g * 0.25), forward: heading, up: up)
      let beat = 0.4 * rs(i, 7)
      let black = r(i, 8) > 0.85
      let col = vary(backC, i, hue: 0.02, sat: 0.1, val: 0.15)
      let seed = r(i, 9) * 20
      // The planform: a broad head, rounded shoulders sweeping back to pointed tips, a concave trailing edge.
      func edges(_ e: Float) -> (le: Float, te: Float) {
        (L * (0.36 - 0.67 * pow(e, 1.8)), L * (-0.3 + 0.75 * e * pow(1 - e, 1.2) - 0.01 * e))
      }
      /// c: chord, 0 trailing ... 1 leading; eta: span, -1 ... 1; top or underside.
      func surf(_ c: Float, _ eta: Float, top: Bool) -> Vec3 {
        let e = min(abs(eta), 1)
        let (le, te) = edges(e)
        let x = te + (le - te) * c
        let body = 0.085 * exp(-(e / 0.26) * (e / 0.26)) + 0.014 * (1 - e)
        let T = L * body * pow(max(0, sin(.pi * c)), 0.6) + L * 0.003
        // The wings bowed up or down mid-beat, the tips curling further.
        let flap = L * (0.32 * e * e * beat + 0.06 * e * e * e)
        let camber = L * 0.02 * sin(.pi * c) * (1 - e)
        return b.at(x, eta * S, flap + camber + (top ? T : -T * 0.55))
      }
      let rowsC = 12, colsS = 24
      mesh.sheet(rows: rowsC, cols: colsS, twoSided: false, { u, w in surf(u, 2 * w - 1, top: true) }, finish: { u, w in
        let eta = 2 * w - 1, e = abs(eta)
        let (le, te) = edges(e)
        let X = (te + (le - te) * u) / L, Y = e * 1.25
        // The white chevrons on the shoulders.
        let xc = 0.2 - 0.55 * (Y - 0.1)
        let band = Self.smooth(0.1, 0.05, abs(X - xc)) * Self.smooth(0.08, 0.15, Y) * Self.smooth(0.62, 0.45, Y)
        var c = Self.mix(col, Self.tone(col, v: 0.7), Self.smooth(0.3, 1, e))
        if !black { c = Self.mix(c, pale, band * 0.85) }
        c = Self.mix(c, Self.tone(col, s: 0.7, v: 1.35), Self.smooth(0.85, 1, u) * 0.4)
        return CraftFinish(c, gloss: 0.3, skin: .wet, amount: 0.3)
      })
      mesh.sheet(rows: colsS, cols: rowsC, twoSided: false, { u, w in surf(w, 2 * u - 1, top: false) }, finish: { u, w in
        let eta = 2 * u - 1, e = abs(eta)
        let (le, te) = edges(e)
        let X = (te + (le - te) * w) / L, Y = e * 1.25
        // A white belly, dark wing margins, a few dark spots and five gill slits each side.
        var c = black ? Self.tone(col, v: 0.9) : pale
        c = Self.mix(c, Self.tone(col, v: 0.8), max(Self.smooth(0.72, 0.95, e), Self.smooth(0.14, 0, w)) * 0.85)
        let spot = Self.smooth(0.72, 0.86, sin(X * 31 + seed) * sin(Y * 27 + seed)) * Self.smooth(0.6, 0.2, e)
        c = Self.mix(c, Self.tone(col, v: 1.2), spot * 0.8)
        if Y > 0.09, Y < 0.2, X > 0.03, X < 0.21 { c = Self.mix(c, col, Self.smooth(0.8, 0.97, cos(X * 2 * .pi / 0.036))) }
        return CraftFinish(c, gloss: 0.35, skin: .wet, amount: 0.3)
      })
      // Cephalic fins curling down in front of the wide mouth; eyes at the corners of the head.
      for sgn in [Float(1), -1] {
        let horn = [b.at(0.33 * L, sgn * 0.1 * S, 0), b.at(0.44 * L, sgn * 0.11 * S, -0.015 * L),
                    b.at(0.52 * L, sgn * 0.09 * S, -0.06 * L), b.at(0.54 * L, sgn * 0.065 * S, -0.11 * L)]
        var rings = CraftMesh.rings(horn, radii: [0.032 * L, 0.03 * L, 0.024 * L, 0.012 * L], up: b.u)
        for j in rings.indices { rings[j].aspect = 0.45 }
        mesh.tube(rings, sides: 6) { k, _ in CraftFinish(Self.mix(col, pale, Float(k) * 0.08), gloss: 0.45, skin: .wet, amount: 0.4) }
        oceanEye(b.at(0.31 * L, sgn * 0.125 * S, 0.012 * L), 0.022 * L, look: b.s * sgn, iris: Self.tone(col, v: 1.6))
      }
      mesh.sphere(b.at(0.37 * L, 0, -0.012 * L), 0.022 * L, axis: b.s, stretch: 4.2, rows: 4, sides: 6) { _ in
        CraftFinish(SIMD3(0.05, 0.05, 0.06), gloss: 0.5)
      }
      // A small dorsal fin and the whip of a tail.
      mesh.sheet(rows: 2, cols: 2, { u, w in
        b.at(L * (-0.2 - 0.1 * u - 0.05 * w), 0, L * (0.03 + 0.05 * w * (1 - u * 0.7)))
      }, finish: { _, _ in CraftFinish(col, gloss: 0.4) })
      let tail = [b.at(-0.3 * L, 0, 0.005 * L), b.at(-0.6 * L, 0.03 * S * rs(i, 10), 0),
                  b.at(-0.9 * L, 0.07 * S * rs(i, 10), -0.03 * L)]
      mesh.tube(tail, radii: [0.014 * L, 0.006 * L, 0.002 * L], sides: 4, caps: false) { _, _ in
        CraftFinish(col, gloss: 0.4)
      }
    }
  }

  // MARK: Glowing plankton

  func glowingPlankton() {
    let blue = inkIsNeutral ? SIMD3<Float>(0.2, 0.62, 1.0) : ink
    let ph = r(0, 95) * 6.28
    for (i, s) in stations(every: size * 0.2, offset: size * 0.05) {
      let smp = path.at(s)
      let grow = growth(s, reach: size * 1.5, floor: 0.4)
      let g = girth(smp)
      let up0 = upish(smp), side0 = simd_cross(smp.t, up0)
      // Denser in clouds drifting along the stroke, thinning between.
      let clump = 0.5 + 0.5 * sin(s / size * 1.7 + ph)
      let count = 7 + Int((6 + 9 * clump) * r(i, 1) + 5 * clump)
      for m in 0 ..< count {
        let key = i * 32 + m
        let a = r(key, 2) * 2 * .pi
        let rad = g * 0.95 * pow(r(key, 3), 1.4) * grow
        let p = smp.p + side0 * (cos(a) * rad) + up0 * (sin(a) * rad * 0.8) + smp.t * (rs(key, 4) * size * 0.1)
        let tiny = g * (0.011 + 0.026 * pow(r(key, 5), 3))
        let hot = r(key, 6)
        let c = Self.mix(vary(blue, key, hue: 0.05, sat: 0.2, val: 0.1), Self.white, hot > 0.82 ? 0.6 : 0.12 * hot)
        let glow = 0.75 + 0.25 * r(key, 7)
        if r(key, 8) < 0.2 {
          // Drifting: a short glowing streak.
          let drift = simd_normalize(smp.t * 0.7 + up0 * (rs(key, 9) * 0.5) + side0 * (rs(key, 10) * 0.5))
          mesh.rod(p, p + drift * (tiny * 6), r0: tiny * 0.7, r1: tiny * 0.15, sides: 3, caps: false,
                   CraftFinish(c, gloss: 0.3, glow: glow * 0.85))
        } else {
          mesh.sphere(p, tiny, rows: 2, sides: 4) { _ in CraftFinish(c, gloss: 0.3, glow: glow) }
        }
      }
      // Now and then a comb jelly, its eight comb rows shimmering.
      guard r(i, 11) > 0.93 else { continue }
      let axis = simd_normalize(smp.t + up0 * rs(i, 12) * 0.6 + side0 * rs(i, 13) * 0.6)
      let (e1, e2) = CraftMesh.basis(axis)
      let jc = smp.p + (side0 * rs(i, 14) + up0 * rs(i, 15)) * (g * 0.5)
      let jr = g * (0.05 + 0.04 * r(i, 16)) * grow
      let body = Self.mix(blue, Self.white, 0.55)
      mesh.sphere(jc, jr, axis: axis, stretch: 1.35, rows: 6, sides: 16) { d in
        let ang = atan2(simd_dot(d, e2), simd_dot(d, e1))
        let comb = Self.smooth(0.8, 1, cos(ang * 8))
        let c = Self.mix(body, Self.tone(blue, dh: 0.25 * simd_dot(d, axis), s: 1.2, v: 1.2), comb)
        return CraftFinish(c, gloss: 0.7, glow: 0.3 + 0.6 * comb, skin: .translucent, amount: 1)
      }
    }
  }

  // MARK: Seahorses

  func seahorses() {
    let grass = SIMD3<Float>(0.34, 0.46, 0.2)
    // The sea grass they cling to: a strand along the stroke, and blades rising from it.
    spineTube(sides: 6, radius: { girth($0) * 0.055 }, finish: { smp, _ in
      CraftFinish(Self.tone(grass, v: 0.8 + 0.15 * sin(smp.s / size * 7)), gloss: 0.35, skin: .wet, amount: 0.5)
    })
    for (i, s) in stations(every: size * 1.25, offset: size * 0.05) {
      let smp = path.at(s)
      let grow = growth(s, reach: size * 1.5, floor: 0.3)
      let up0 = upish(smp), side0 = simd_cross(smp.t, up0)
      let dir = up0 + side0 * (0.5 * rs(i, 30)) + smp.t * (0.3 * rs(i, 31))
      leaf(base: smp.p, dir: dir, normal: side0, length: girth(smp) * (1.1 + 0.6 * r(i, 32)) * grow,
           width: girth(smp) * 0.1, shape: .blade, curl: -0.25 * r(i, 33), fold: 0.15, twist: rs(i, 34) * 1.4, rows: 6,
           cols: 2, finish: { u, _ in
             CraftFinish(Self.mix(Self.tone(grass, v: 0.8), Self.tone(grass, dh: -0.03, v: 1.25), u), gloss: 0.35,
                         skin: .translucent, amount: 0.8)
           })
    }
    let fallback: [SIMD3<Float>] = [SIMD3(0.96, 0.72, 0.18), SIMD3(0.92, 0.45, 0.16), SIMD3(0.55, 0.38, 0.24),
                                    SIMD3(0.9, 0.5, 0.45)]
    for (i, s) in stations(every: size * 1.25, offset: size * 0.65) {
      let smp = path.at(s)
      let grow = growth(s, reach: size * 2, floor: 0.3)
      let H = girth(smp) * (1.05 + 0.3 * r(i, 1)) * grow
      let stemR = girth(smp) * 0.055
      let up0 = upish(smp)
      let face = simd_cross(smp.t, up0) * (i % 2 == 0 ? 1 : -1)
      let lean = 0.3 * rs(i, 2)
      let col = vary(scheme(i, [0, 0.06, -0.06, 0.1], fallback: fallback), i, hue: 0.03, sat: 0.15, val: 0.12)
      let dark = Self.tone(col, s: 1.15, v: 0.45)
      let dots = Self.mix(col, Self.white, 0.65)
      let rt0 = H * 0.034
      // In the body's plane: x towards the way it looks, y up from the top of the stem.
      func P(_ x: Float, _ y: Float) -> Vec3 {
        smp.p + face * (x * H) + up0 * (y * H + stemR + rt0) + smp.t * (lean * y * H)
      }
      // The tail coiled round the stem, tip first.
      let turns: Float = 1.6, coilN = 18
      let pitch = H * 0.16
      var pts: [Vec3] = [], radii: [Float] = []
      for j in 0 ..< coilN {
        let f = Float(j) / Float(coilN)
        let th = -turns * 2 * .pi * (1 - f)
        let rt = H * 0.014 + (rt0 - H * 0.014) * f
        pts.append(smp.p + (up0 * cos(th) + face * sin(th)) * (stemR + rt) + smp.t * (pitch * th / (2 * .pi)))
        radii.append(rt)
      }
      // The body: tail rising, the round belly out front, the neck arched back, the head.
      let ctrl: [(Float, Float, Float)] = [
        (0, 0, 0.03), (-0.07, 0.12, 0.04), (-0.11, 0.25, 0.055), (-0.09, 0.38, 0.09), (-0.01, 0.5, 0.12),
        (0.03, 0.6, 0.115), (-0.01, 0.7, 0.085), (-0.07, 0.78, 0.06), (-0.07, 0.86, 0.06), (-0.03, 0.92, 0.065),
      ]
      let body = oceanCurve(ctrl.map { P($0.0, $0.1) }, per: 2)
      let bodyR = oceanLerp(ctrl.map { $0.2 * H }, per: 2)
      pts += body
      radii += bodyR
      // Bony plates: each ring a segment, ridged round.
      let segRadii = radii.enumerated().map { k, r in r * (1 + 0.08 * cos(Float(k) * 2 * .pi / 3)) }
      var rings = CraftMesh.rings(pts, radii: segRadii, up: face)
      for j in rings.indices {
        rings[j].ribs = 4
        rings[j].ribDepth = j < coilN ? 0.12 : 0.22
      }
      let shell = rings
      mesh.tube(rings, sides: 16) { k, a in
        // Darker down the back, paler on the belly, a dark ring at each plate, pale freckles.
        let rg = shell[k]
        let d = rg.u * cos(a * 2 * .pi) + rg.v * sin(a * 2 * .pi)
        let front = simd_dot(d, face)
        let band: Float = k % 3 == 0 ? 0.5 : 0
        var c = Self.mix(col, dark, Self.smooth(0.1, -0.8, front) * 0.8)
        c = Self.mix(c, Self.mix(col, Self.white, 0.35), Self.smooth(0.3, 0.9, front) * (k >= coilN ? 0.8 : 0))
        c = Self.mix(c, dark, band)
        let spot = Self.smooth(0.82, 0.95, sin(Float(k) * 1.7 + a * 13 + Float(i))) * (k >= coilN ? 1 : 0.3)
        return CraftFinish(Self.mix(c, dots, spot), gloss: 0.35, skin: .velvet, amount: 0.25)
      }
      // Head, snout, eyes, crown.
      mesh.sphere(P(0.02, 0.885), H * 0.07, axis: simd_normalize(face * 0.9 - up0 * 0.3), stretch: 1.25, rows: 5,
                  sides: 9) { _ in CraftFinish(col, gloss: 0.35, skin: .velvet, amount: 0.25) }
      let snout = [P(0.06, 0.875), P(0.17, 0.84), P(0.28, 0.8)]
      mesh.tube(snout, radii: [H * 0.036, H * 0.025, H * 0.034], sides: 7) { k, _ in
        CraftFinish(k == 2 ? dark : col, gloss: 0.35, skin: .velvet, amount: 0.25)
      }
      for sgn in [Float(1), -1] {
        oceanEye(P(0.035, 0.9) + smp.t * (sgn * H * 0.058), H * 0.022, look: smp.t * sgn, iris: dots)
        leaf(base: P(-0.03, 0.83) + smp.t * (sgn * H * 0.04), dir: smp.t * sgn - face * 0.5, normal: up0,
             length: H * 0.07, width: H * 0.05, shape: .ovate, curl: 0, fold: 0, rows: 2, cols: 2,
             finish: { _, _ in CraftFinish(Self.mix(col, Self.white, 0.4), gloss: 0.4, skin: .translucent, amount: 0.8) })
      }
      for k in 0 ..< 4 {
        let a = Float(k) / 4 * 2 * .pi
        let base = P(-0.04, 0.95) + (face * cos(a) + smp.t * sin(a)) * (H * 0.025)
        mesh.rod(base, base + simd_normalize(up0 + face * (cos(a) * 0.4) + smp.t * (sin(a) * 0.4)) * (H * 0.05),
                 r0: H * 0.012, r1: H * 0.003, sides: 4, caps: false, CraftFinish(dark, gloss: 0.3))
      }
      // Spines down the back.
      for j in stride(from: 2, to: body.count - 3, by: 2) {
        let p = body[j] - face * (bodyR[j] * 0.95)
        mesh.rod(p, p + simd_normalize(-face + up0 * 0.5) * (H * 0.035), r0: H * 0.011, r1: H * 0.002, sides: 4,
                 caps: false, CraftFinish(dark, gloss: 0.3))
      }
      // The dorsal fin, a little fan on the back.
      let f0 = P(-0.17, 0.4), f1 = P(-0.12, 0.54)
      mesh.sheet(rows: 2, cols: 4, { u, w in
        f0 + (f1 - f0) * w - face * (H * 0.08 * u * (0.6 + 0.4 * sin(.pi * w)))
      }, finish: { u, w in
        let ray = 0.85 + 0.15 * cos(w * 12 * .pi)
        return CraftFinish(Self.mix(col, Self.white, 0.3 + 0.3 * u) * ray, gloss: 0.4, skin: .translucent, amount: 0.8)
      })
    }
  }

  // MARK: Sea turtles

  /// The scute a point of the carapace lies in, seen from above (x forward, y across, unit disc): its index and centre.
  /// Vertebrals down the middle, costals either side, marginals round the rim; the seams are `turtleSeams`.
  private static func scute(_ x: Float, _ y: Float) -> (cell: Int, centre: SIMD2<Float>) {
    let rho = (x * x + y * y).squareRoot()
    if rho > 0.84 {
      let k = Int(((atan2(y, x) / (2 * .pi) + 1) * 22).rounded(.down)) % 22
      let a = (Float(k) + 0.5) / 22 * 2 * .pi
      return (20 + k, SIMD2(cos(a), sin(a)) * 0.92)
    }
    if abs(y) < 0.2 {
      let bounds: [Float] = [0.47, 0.17, -0.13, -0.42]
      let k = bounds.firstIndex { x > $0 } ?? 4
      let hi = k == 0 ? 0.84 : bounds[k - 1], lo = k == 4 ? -0.84 : bounds[k]
      return (k, SIMD2((hi + lo) / 2, 0))
    }
    let bounds: [Float] = [0.27, -0.02, -0.3]
    let k = bounds.firstIndex { x > $0 } ?? 3
    let hi = k == 0 ? 0.7 : bounds[k - 1], lo = k == 3 ? -0.7 : bounds[k]
    return (5 + k + (y > 0 ? 0 : 4), SIMD2((hi + lo) / 2, y > 0 ? 0.5 : -0.5))
  }

  /// The seams between the scutes, as polylines over the unit disc.
  private static let turtleSeams: [[SIMD2<Float>]] = {
    var lines: [[SIMD2<Float>]] = []
    lines.append((0 ... 24).map { k in
      let a = Float(k) / 24 * 2 * .pi
      return SIMD2(cos(a), sin(a)) * 0.84
    })
    for y in [Float(0.2), -0.2] {
      let x0 = (0.84 * 0.84 - y * y).squareRoot()
      lines.append((0 ... 8).map { k in SIMD2(x0 - 2 * x0 * Float(k) / 8, y + 0.025 * sin(Float(k) * 2.1)) })
    }
    for x in [Float(0.47), 0.17, -0.13, -0.42] { lines.append([SIMD2(x, -0.2), SIMD2(x, 0), SIMD2(x, 0.2)]) }
    for x in [Float(0.27), -0.02, -0.3] {
      for y in [Float(1), -1] {
        let y1 = (0.84 * 0.84 - x * x).squareRoot()
        lines.append([SIMD2(x, 0.2 * y), SIMD2(x - 0.02, (0.2 + y1) / 2 * y), SIMD2(x - 0.04, y1 * y)])
      }
    }
    for k in 0 ..< 22 {
      let a = Float(k) / 22 * 2 * .pi
      lines.append([SIMD2(cos(a), sin(a)) * 0.84, SIMD2(cos(a), sin(a)) * 0.99])
    }
    return lines
  }()

  func seaTurtles() {
    let olive = SIMD3<Float>(0.45, 0.36, 0.2)
    let shellC = inkIsNeutral ? olive : ink
    let cream = SIMD3<Float>(0.93, 0.86, 0.66)
    for (i, s) in stations(every: size * 1.8, offset: size * 0.8) {
      let smp = path.at(s)
      let grow = growth(s, reach: size * 2.5, floor: 0.3)
      let g = girth(smp)
      let L = g * (0.85 + 0.2 * r(i, 1)) * grow
      let up0 = upish(smp), side0 = simd_cross(smp.t, up0)
      let bank = 0.3 * rs(i, 2)
      let heading = smp.t + up0 * (0.15 * rs(i, 3)) + side0 * (0.12 * rs(i, 4))
      let b = Swimmer(smp.p + (side0 * rs(i, 5) + up0 * rs(i, 6)) * (g * 0.2), forward: heading,
                      up: Self.rotate(up0, around: smp.t, by: bank))
      let base = vary(shellC, i, hue: 0.03, sat: 0.15, val: 0.12)
      let skinC = Self.mix(Self.tone(base, s: 0.7, v: 0.5), SIMD3(0.22, 0.2, 0.16), 0.4)
      let skinLight = Self.mix(skinC, cream, 0.6)
      let rx = 0.5 * L, ry = 0.4 * L, rz = 0.2 * L
      func bump(_ d: Vec3) -> Float { d.z < 0 ? 1 - 0.5 * pow(-d.z, 1.5) : 1 - 0.07 * max(0, -d.x) * (1 - d.z) }
      // The carapace: a low dome, each scute streaked from its centre; the plastron pale underneath.
      oceanEllipsoid(b.o, ex: b.f, ey: b.s, ez: b.u, rx: rx, ry: ry, rz: rz, rows: 12, sides: 24, bump: bump,
                     finish: { d in
        if d.z < -0.12 { return CraftFinish(Self.mix(cream, base, 0.25), gloss: 0.3) }
        let (cell, c0) = Self.scute(d.x, d.y)
        let cellC = self.vary(base, i * 64 + cell, hue: 0.03, sat: 0.2, val: 0.3)
        let rel = SIMD2(d.x, d.y) - c0
        let ang = atan2(rel.y, rel.x)
        let streak = (0.5 + 0.5 * sin(ang * 4 + Float(cell) * 1.7)) * Self.smooth(0.03, 0.2, simd_length(rel))
        let c = Self.mix(Self.tone(cellC, s: 0.95, v: 1.05), Self.tone(cellC, dh: 0.01, s: 1.2, v: 0.35), streak * 0.8)
        return CraftFinish(c, gloss: 0.45, skin: .wet, amount: 0.3)
      })
      // Pale seams between the scutes, standing a hair proud of the shell.
      let seamC = Self.mix(base, cream, 0.55)
      for line in Self.turtleSeams {
        let pts = line.map { q -> Vec3 in
          let z = max(0, 1 - q.x * q.x - q.y * q.y).squareRoot()
          let d = Vec3(q.x, q.y, z)
          return b.o + (b.f * (rx * d.x) + b.s * (ry * d.y) + b.u * (rz * d.z)) * bump(d) + b.u * (L * 0.004)
        }
        mesh.tube(pts, radii: [L * 0.008], sides: 4, caps: false) { _, _ in CraftFinish(seamC, gloss: 0.4) }
      }
      // Neck and head: scaled, the beak darker.
      mesh.tube([b.at(0.36 * L, 0, 0), b.at(0.5 * L, 0, 0.01 * L)], radii: [0.09 * L, 0.075 * L], sides: 8, caps: false) {
        _, _ in CraftFinish(skinC, gloss: 0.35, skin: .wet, amount: 0.4)
      }
      oceanEllipsoid(b.at(0.6 * L, 0, 0.015 * L), ex: b.f, ey: b.s, ez: b.u, rx: 0.14 * L, ry: 0.1 * L, rz: 0.09 * L,
                     rows: 8, sides: 14, finish: { d in
        let cells = Self.smooth(0.75, 0.95, max(abs(sin(d.x * 8 + d.y * 4)), abs(sin(d.y * 8 - d.x * 3))))
        var c = Self.mix(skinC, skinLight, cells * 0.8 * Self.smooth(-0.4, 0.2, d.z))
        if d.x > 0.7, d.z < 0.35 { c = Self.tone(skinC, v: 0.5) }
        return CraftFinish(c, gloss: 0.4, skin: .wet, amount: 0.4)
      })
      for sgn in [Float(1), -1] {
        oceanEye(b.at(0.64 * L, sgn * 0.08 * L, 0.04 * L), 0.022 * L, look: b.dir(0.4, sgn, 0.2),
                 iris: SIMD3(0.3, 0.22, 0.12))
      }
      // Flippers: broad front paddles mid-stroke, short rear ones trailing. Flattened tubes, dark scales, pale edges.
      let beta = 0.65 * rs(i, 7)
      func flipper(_ pts: [Vec3], _ radii: [Float]) {
        var rings = CraftMesh.rings(pts, radii: radii, up: b.f)
        for j in rings.indices { rings[j].aspect = 0.2 }
        mesh.tube(rings, sides: 10) { k, a in
          let scale = Self.smooth(0.55, 0.9, abs(sin(Float(k) * 2.3 + a * 2 * .pi * 4)))
          let edge = Self.smooth(0.12, 0, min(a, 1 - a)) + Self.smooth(0.38, 0.5, a) * Self.smooth(0.62, 0.5, a)
          return CraftFinish(Self.mix(Self.mix(skinC, skinLight, scale * 0.55), skinLight, min(edge, 1) * 0.7), gloss: 0.35,
                             skin: .wet, amount: 0.4)
        }
      }
      for sgn in [Float(1), -1] {
        var fp: [Vec3] = [], fr: [Float] = []
        for k in 0 ... 9 {
          let f = Float(k) / 9
          let span = L * 0.72 * f
          // Out from the shoulder, the blade curving back towards the tip.
          let x = 0.24 * L - 0.08 * L * f - 0.3 * L * pow(f, 2.2)
          fp.append(b.at(x, sgn * (0.3 * L + cos(beta) * span), -0.03 * L + sin(beta) * span))
          fr.append(L * 0.15 * pow(sin(.pi * (0.1 + 0.9 * pow(f, 0.8))), 0.55) + 0.015 * L)
        }
        flipper(fp, fr)
        var rp: [Vec3] = [], rr: [Float] = []
        for k in 0 ... 5 {
          let f = Float(k) / 5
          rp.append(b.at(-0.34 * L - 0.24 * L * f, sgn * (0.22 * L + 0.16 * L * f), -0.05 * L - 0.03 * L * f + 0.05 * L * beta * f))
          rr.append(L * 0.09 * pow(sin(.pi * (0.12 + 0.8 * f)), 0.5) + 0.012 * L)
        }
        flipper(rp, rr)
      }
      mesh.rod(b.at(-0.42 * L, 0, -0.02 * L), b.at(-0.58 * L, 0, -0.04 * L), r0: 0.05 * L, r1: 0.008 * L, sides: 6,
               CraftFinish(skinC, gloss: 0.35, skin: .wet, amount: 0.4))
    }
  }

  // MARK: Shipwreck

  func shipwreck() {
    let wood = SIMD3<Float>(0.4, 0.33, 0.25)
    let paint = inkIsNeutral ? SIMD3<Float>(0.52, 0.46, 0.38) : ink
    let sand = SIMD3<Float>(0.42, 0.38, 0.3)
    let weed = SIMD3<Float>(0.36, 0.44, 0.16)
    let listPh = r(0, 93) * 6.28
    let listSign: Float = r(0, 94) > 0.5 ? 1 : -1
    // The hull's frame at a sample: listed over to one side, its height from the pressure.
    func frame(_ smp: CraftPath.Sample) -> WreckFrame {
      let fwd = CraftMesh.horizontal(smp.t, fallback: smp.b)
      let lean = listSign * (0.3 + 0.1 * sin(smp.s / size * 0.5 + listPh))
      let H = girth(smp) * 1.5
      return WreckFrame(H: H, W: H * 0.75, fwd: fwd, side: Self.rotate(simd_cross(Self.worldUp, fwd), around: fwd, by: lean),
                        up: Self.rotate(Self.worldUp, around: fwd, by: lean))
    }
    // The half section, keel (0) to gunwale (1), in (W, H) units.
    let section = oceanCurve([Vec3(0, 0, 0), Vec3(0.42, 0.07, 0), Vec3(0.78, 0.22, 0), Vec3(0.96, 0.45, 0),
                              Vec3(1.0, 0.7, 0), Vec3(0.95, 0.98, 0)], per: 2)
    func sink(_ smp: CraftPath.Sample, _ f: WreckFrame) -> Vec3 { smp.p - Self.worldUp * (f.H * 0.05) }
    func hullPoint(_ smp: CraftPath.Sample, _ f: WreckFrame, _ sgn: Float, _ v: Float) -> Vec3 {
      let q = oceanAlong(section, v)
      return sink(smp, f) + f.side * (sgn * q.x * f.W) + f.up * (q.y * f.H)
    }
    /// The outward normal of the hull at `v`, and the direction up the section.
    func hullDirs(_ f: WreckFrame, _ sgn: Float, _ v: Float) -> (out: Vec3, along: Vec3) {
      let d = oceanAlong(section, min(v + 0.03, 1)) - oceanAlong(section, max(v - 0.03, 0))
      let t = simd_normalize(Vec3(d.x * f.W, d.y * f.H, 0))
      return (simd_normalize(f.side * (sgn * t.y) - f.up * t.x), simd_normalize(f.side * (sgn * t.x) + f.up * t.y))
    }
    // How far up each rib still stands (most are broken off).
    func standing(_ j: Int, _ sgn: Float) -> Float {
      let key = j * 4 + (sgn > 0 ? 1 : 0)
      return r(key, 1) > 0.45 ? 1 : 0.4 + 0.5 * r(key, 2)
    }
    // The keel, lying along the stroke.
    offsetTube(from: 0, to: path.length, step: size * 0.25, sides: 4, offset: { smp in
      let f = frame(smp)
      return sink(smp, f) - smp.p + f.up * (f.H * 0.03)
    }, radius: { girth($0) * 0.075 }, finish: { _, _ in CraftFinish(Self.tone(wood, v: 0.7), gloss: 0.15) })
    let gap = size * 0.5
    for (j, s) in stations(every: gap, offset: size * 0.25) {
      let smp = path.at(s)
      let f = frame(smp)
      let ribR = f.H * 0.045
      let rise = growth(s, reach: size * 1.2, floor: 0)
      // Sand drifted against the hull.
      do {
        let key = j * 4
        let c = smp.p + f.side * (rs(key, 20) * f.W * 0.7) + f.fwd * (rs(key, 21) * gap * 0.3)
        let h = Self.rotate(f.fwd, around: Self.worldUp, by: rs(key, 22) * 0.5)
        oceanEllipsoid(c - Self.worldUp * (f.H * 0.04), ex: h, ey: simd_cross(Self.worldUp, h), ez: Self.worldUp,
                       rx: f.H * (0.3 + 0.2 * r(key, 23)), ry: f.H * (0.2 + 0.1 * r(key, 24)), rz: f.H * 0.08, rows: 5,
                       sides: 10, finish: { d in
          CraftFinish(Self.tone(self.vary(sand, key, val: 0.1), v: 0.8 + 0.2 * d.z), gloss: 0.08)
        })
      }
      // The ribs: square timbers curving up from the keel, snapped off at different heights.
      for sgn in [Float(-1), 1] {
        let key = j * 4 + (sgn > 0 ? 1 : 0)
        let e = standing(j, sgn) * rise
        guard e > 0.05 else { continue }
        let n = max(2, Int(e * 8))
        let pts = (0 ... n).map { k in hullPoint(smp, f, sgn, e * Float(k) / Float(n)) }
        let ribC = vary(Self.mix(wood, paint, 0.15), key, hue: 0.02, sat: 0.15, val: 0.12)
        mesh.tube(pts, radii: [ribR], sides: 4, up: f.fwd) { k, _ in
          // Greener low down, where weed and silt cling.
          CraftFinish(Self.mix(ribC, weed, 0.35 * (1 - Float(k) / Float(n))), gloss: 0.15)
        }
        if standing(j, sgn) < 1, let last = pts.last {
          let d = simd_normalize(hullDirs(f, sgn, e).along + f.fwd * rs(key, 3) * 0.5 + f.side * (sgn * 0.3 * rs(key, 4)))
          mesh.rod(last, last + d * (f.H * 0.12), r0: ribR * 0.9, r1: ribR * 0.12, sides: 4, caps: false,
                   CraftFinish(Self.tone(ribC, v: 1.2), gloss: 0.1))
        }
        // Barnacles crusting the rib.
        for m in 0 ..< 2 {
          let bk = key * 4 + m
          let v = e * (0.1 + 0.8 * r(bk, 5))
          let dirs = hullDirs(f, sgn, v)
          let axis = simd_normalize(dirs.out + f.fwd * (rs(bk, 6) * 0.5))
          let rb = f.H * (0.025 + 0.02 * r(bk, 7))
          let at = hullPoint(smp, f, sgn, v) + dirs.out * (ribR * 0.8) + f.fwd * (rs(bk, 8) * ribR * 0.6)
          mesh.lathe(base: at, axis: axis, profile: [(rb, 0), (rb * 0.75, rb * 0.6), (rb * 0.45, rb * 0.9),
                                                     (rb * 0.28, rb * 0.82), (0, rb * 0.5)], sides: 6) { k in
            CraftFinish(k >= 3 ? SIMD3(0.28, 0.24, 0.22) : self.vary(SIMD3(0.84, 0.81, 0.74), bk, val: 0.1), gloss: 0.2)
          }
        }
        // Weed streaming up from the broken tops.
        if r(key, 9) > 0.65, let last = pts.last {
          let drift = simd_normalize(Self.worldUp + f.fwd * (0.3 * rs(key, 10)) + f.side * 0.25)
          leaf(base: last, dir: drift, normal: f.fwd, length: f.H * (0.5 + 0.5 * r(key, 11)), width: f.H * 0.06,
               shape: .blade, curl: 0.2 * rs(key, 12), fold: 0.1, ruffle: 1.2, twist: 1.5 * rs(key, 13), rows: 5, cols: 2,
               finish: { u, _ in
                 CraftFinish(Self.mix(Self.tone(weed, v: 0.75), Self.tone(weed, dh: -0.03, v: 1.3), u), gloss: 0.3,
                             skin: .translucent, amount: 0.8)
               })
        }
      }
      // Planks: strakes from this rib to the next, missing in places, the loose ones hanging off.
      let plank = growth(s + gap, reach: size * 1.2, floor: 0)
      guard plank > 0.5, s + gap <= path.length else { continue }
      let next = path.at(s + gap)
      let fn = frame(next)
      for sgn in [Float(-1), 1] {
        let e0 = standing(j, sgn), e1 = standing(j + 1, sgn)
        for k in 0 ..< 7 {
          let key = j * 32 + k * 2 + (sgn > 0 ? 1 : 0)
          // Six strakes, the low ones mostly whole; a gunwale along the top where both ribs still stand.
          let gunwale = k == 6
          let v: Float = gunwale ? 0.97 : 0.08 + 0.155 * Float(k)
          if gunwale { guard e0 == 1, e1 == 1, r(key, 14) > 0.2 else { continue } }
          guard v < e0 + 0.05, r(key, 14) > (v < 0.5 ? 0.15 : 0.5) else { continue }
          let d0 = hullDirs(f, sgn, v), d1 = hullDirs(fn, sgn, v)
          let a = hullPoint(smp, f, sgn, v) + d0.out * (ribR * 1.6)
          var bEnd = hullPoint(next, fn, sgn, v) + d1.out * (ribR * 1.6)
          if v > e1 + 0.05 {
            // No rib to hold it: snapped short and sagging.
            let frac = 0.45 + 0.35 * r(key, 15)
            bEnd = a + (bEnd - a) * frac - Self.worldUp * (f.H * 0.12 * r(key, 16)) + d0.out * (f.H * 0.06)
          }
          let boardC = r(key, 17) < 0.3 ? vary(wood, key, val: 0.15)
            : vary(Self.mix(wood, paint, 0.55 + 0.35 * r(key, 18)), key, hue: 0.02, sat: 0.2, val: 0.15)
          oceanBoard(a, bEnd, across: d0.along, out: d0.out, width: f.H * (gunwale ? 0.07 : 0.19),
                     thick: f.H * (gunwale ? 0.06 : 0.028), color: Self.mix(boardC, weed, 0.3 * (1 - v)))
        }
      }
      // Now and then the stump of a mast, snapped and splintered.
      if j % 9 == 4, r(j, 19) > 0.3 {
        let foot = sink(smp, f) + f.up * (f.H * 0.05)
        let top = foot + simd_normalize(f.up + f.fwd * 0.2) * (f.H * (1.0 + 0.3 * r(j, 25)))
        mesh.rod(foot, top, r0: f.H * 0.06, r1: f.H * 0.05, sides: 8, caps: false, CraftFinish(Self.tone(wood, v: 0.85), gloss: 0.15))
        for q in 0 ..< 4 {
          let a = Float(q) / 4 * 2 * .pi + r(j, 26)
          let base = top + (f.side * cos(a) + f.fwd * sin(a)) * (f.H * 0.04)
          mesh.rod(base, base + simd_normalize(f.up + (f.side * cos(a) + f.fwd * sin(a)) * 0.3) * (f.H * (0.08 + 0.1 * r(j * 8 + q, 27))),
                   r0: f.H * 0.03, r1: f.H * 0.004, sides: 4, caps: false, CraftFinish(Self.tone(wood, v: 1.1), gloss: 0.1))
        }
      }
    }
  }

  /// A plank from `a` to `b`: a box `width` across (along `across`) and `thick` deep (along `out`).
  private func oceanBoard(_ a: Vec3, _ b: Vec3, across: Vec3, out: Vec3, width: Float, thick: Float, color: SIMD3<Float>) {
    guard simd_distance(a, b) > 1e-5 else { return }
    let along = simd_normalize(b - a)
    let o = CraftPath.perpendicular(out, to: along) ?? out
    let w = simd_normalize(simd_cross(o, along)) * (width * 0.5) * (simd_dot(simd_cross(o, along), across) < 0 ? -1 : 1)
    let t = o * (thick * 0.5)
    let c = [a - w - t, a + w - t, a + w + t, a - w + t, b - w - t, b + w - t, b + w + t, b - w + t]
    let top = CraftFinish(color, gloss: 0.12)
    let edge = CraftFinish(Self.tone(color, v: 0.75), gloss: 0.1)
    mesh.facet([c[3], c[2], c[6], c[7]], outward: o, top)
    mesh.facet([c[0], c[1], c[5], c[4]], outward: -o, edge)
    mesh.facet([c[1], c[2], c[6], c[5]], outward: w, edge)
    mesh.facet([c[0], c[3], c[7], c[4]], outward: -w, edge)
    mesh.facet([c[0], c[1], c[2], c[3]], outward: -along, edge)
    mesh.facet([c[4], c[5], c[6], c[7]], outward: along, edge)
  }

  // MARK: Nautilus

  func nautilus() {
    let rust = SIMD3<Float>(0.66, 0.3, 0.12)
    let stripeC0 = inkIsNeutral ? rust : ink
    let creamC = SIMD3<Float>(0.96, 0.91, 0.8)
    let pearl = SIMD3<Float>(0.93, 0.88, 0.9)
    let b = log(Float(3)) / (2 * .pi)
    for (i, s) in stations(every: size * 1.15, offset: size * 0.5) {
      let smp = path.at(s)
      let grow = growth(s, reach: size * 2, floor: 0.3)
      let g = girth(smp)
      let D = g * (0.8 + 0.3 * r(i, 1)) * grow
      let R = D / 2.44
      let up0 = upish(smp), side0 = simd_cross(smp.t, up0)
      // Drifting round the stroke, each turned its own way, the coil's axis mostly across the stroke.
      let c = smp.p + (side0 * rs(i, 2) + up0 * rs(i, 3)) * (g * 0.3)
      let axis = simd_normalize(side0 + smp.t * (0.5 * rs(i, 4)) + up0 * (0.4 * rs(i, 5)))
      let e1 = CraftPath.perpendicular(Self.rotate(up0, around: axis, by: r(i, 6) * 6.28), to: axis) ?? CraftMesh.basis(axis).0
      let e2 = simd_cross(axis, e1)
      let stripe = vary(stripeC0, i, hue: 0.03, sat: 0.15, val: 0.15)
      let turns: Float = 2.4
      let thMax = turns * 2 * .pi
      let n = Int(turns * 15)
      var rings: [CraftRing] = []
      var ths: [Float] = []
      for k in 0 ... n {
        let th = Float(k) / Float(n) * thMax
        let rr = R * exp(b * (th - thMax))
        let radial = e1 * cos(th) + e2 * sin(th)
        rings.append(CraftRing(center: c + radial * rr, u: radial, v: axis, radius: rr * 0.56, aspect: 0.82))
        ths.append(th)
      }
      let seed = r(i, 7) * 6.28
      mesh.tube(rings, sides: 14, capStart: true, capEnd: false) { k, a in
        let th = ths[k]
        // Flame stripes across the flanks, fading out over the last half turn; a dark stain by the aperture.
        let wav = sin(th * 6.5 + 2.2 * cos(a * 2 * .pi) + seed + 0.4 * sin(a * 2 * .pi * 3))
        let fade = Self.smooth(thMax - 0.2, thMax - 3.6, th)
        let flank = 0.75 + 0.25 * abs(sin(a * 2 * .pi))
        var col = Self.mix(creamC, stripe, Self.smooth(0.0, 0.35, wav) * fade * flank)
        if th > thMax - 0.7, abs(a - 0.5) < 0.14 { col = Self.mix(col, SIMD3(0.12, 0.08, 0.07), 0.85) }
        return CraftFinish(col, gloss: 0.6)
      }
      // The aperture: a nacre lining a little way in, closed by a pearly septum.
      let lining = Array(rings.suffix(5))
      let lip = Self.tone(pearl, v: 0.65)
      mesh.sheet(rows: 14, cols: lining.count - 1, { u, w in
        let f = w * Float(lining.count - 1)
        let j = min(Int(f), lining.count - 2), t = f - Float(j)
        let a = u * 2 * .pi
        func at(_ r: CraftRing) -> Vec3 { r.center + (r.u * cos(a) + r.v * (sin(a) * r.aspect)) * (r.radius * 0.95) }
        return at(lining[j]) + (at(lining[j + 1]) - at(lining[j])) * t
      }, finish: { _, w in CraftFinish(Self.mix(lip, pearl, w), gloss: 0.8, skin: .iridescent, amount: 0.9) })
      let d = lining[0]
      mesh.sheet(rows: 14, cols: 2, { u, w in
        let a = u * 2 * .pi
        return d.center + (d.u * cos(a) + d.v * (sin(a) * d.aspect)) * (d.radius * 0.96 * w)
      }, finish: { _, w in CraftFinish(Self.mix(Self.tone(pearl, v: 0.75), pearl, w), gloss: 0.8, skin: .iridescent, amount: 0.9) })
    }
  }
}
