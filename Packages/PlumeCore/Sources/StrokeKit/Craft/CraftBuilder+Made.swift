// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// The Structures page: made things built along the stroke. Picket fence, wrought-iron railing, street lamps,
// industrial pipes, a domino run, a staircase, toy building bricks, voxel blocks, a mosaic border and a treehouse
// walkway. Ground-laid pieces stand in world up with forward along the flattened stroke; the ink paints the main
// body (pickets, bricks, tiles, planks) while fittings keep real materials (iron, brass, glass, rope, grout).
// Pieces near the tip assemble: posts rise, bricks drop into place, dominoes topple.

import simd
import PlumeMath

extension CraftBuilder {
  // MARK: Shared

  /// Ground frame at a sample: world up, forward along the stroke (flattened), sideways.
  private func madeFrame(_ smp: CraftPath.Sample) -> (up: Vec3, fwd: Vec3, side: Vec3) {
    let fwd = CraftMesh.horizontal(smp.t, fallback: smp.b)
    return (Self.worldUp, fwd, simd_cross(Self.worldUp, fwd))
  }

  /// How sharply the stroke turns in plan (radians) across `span` either side of `s`.
  private func madeTurn(_ s: Float, span: Float) -> Float {
    let a = CraftMesh.horizontal(path.at(max(0, s - span)).t, fallback: Vec3(0, 0, 1))
    let b = CraftMesh.horizontal(path.at(min(path.length, s + span)).t, fallback: a)
    return acos(min(max(simd_dot(a, b), -1), 1))
  }

  /// A box with bevelled edges and corners (flat faces, 96 vertices): axes from `x` and `y`, half extents `half`.
  /// `finish(outward)` shades each face, so a top can differ from the sides.
  private func madeBlock(_ c: Vec3, x: Vec3, y: Vec3, half h: Vec3, bevel: Float, _ finish: (Vec3) -> CraftFinish) {
    let ex = simd_normalize(x)
    let ey = CraftPath.perpendicular(y, to: ex) ?? CraftMesh.basis(ex).0
    let ez = simd_cross(ex, ey)
    let axes = [ex, ey, ez]
    let b = min(bevel, h.x * 0.45, h.y * 0.45, h.z * 0.45)
    func pt(_ q: SIMD3<Float>) -> Vec3 { c + ex * q.x + ey * q.y + ez * q.z }
    let signs: [Float] = [1, -1]
    let ring: [(Float, Float)] = [(1, 1), (1, -1), (-1, -1), (-1, 1)]
    for a in 0 ..< 3 {
      let b1 = (a + 1) % 3, b2 = (a + 2) % 3
      for sa in signs {
        // The face.
        var pts: [Vec3] = []
        for (u, v) in ring {
          var q = SIMD3<Float>(repeating: 0)
          q[a] = sa * h[a]
          q[b1] = u * (h[b1] - b)
          q[b2] = v * (h[b2] - b)
          pts.append(pt(q))
        }
        mesh.facet(pts, outward: axes[a] * sa, finish(axes[a] * sa))
        // The chamfer between this face and the next axis's faces.
        for sb in signs {
          var e: [Vec3] = []
          for (onA, sc) in [(true, Float(1)), (true, -1), (false, -1), (false, 1)] {
            var q = SIMD3<Float>(repeating: 0)
            q[a] = onA ? sa * h[a] : sa * (h[a] - b)
            q[b1] = onA ? sb * (h[b1] - b) : sb * h[b1]
            q[b2] = sc * (h[b2] - b)
            e.append(pt(q))
          }
          let out = simd_normalize(axes[a] * sa + axes[b1] * sb)
          mesh.facet(e, outward: out, finish(out))
        }
      }
    }
    for sx in signs {
      for sy in signs {
        for sz in signs {
          let pts = [pt(SIMD3(sx * h.x, sy * (h.y - b), sz * (h.z - b))),
                     pt(SIMD3(sx * (h.x - b), sy * h.y, sz * (h.z - b))),
                     pt(SIMD3(sx * (h.x - b), sy * (h.y - b), sz * h.z))]
          let out = simd_normalize(ex * sx + ey * sy + ez * sz)
          mesh.facet(pts, outward: out, finish(out))
        }
      }
    }
  }

  /// A flat convex outline (cyclic, in the `x`/`y` plane round `origin`) extruded `depth` along `z` both ways.
  private func madePrism(_ outline: [SIMD2<Float>], origin: Vec3, x: Vec3, y: Vec3, z: Vec3, depth: Float,
                         _ f: CraftFinish) {
    guard outline.count >= 3 else { return }
    let front = outline.map { origin + x * $0.x + y * $0.y + z * depth }
    let back = outline.map { origin + x * $0.x + y * $0.y - z * depth }
    mesh.facet(front, outward: z, f)
    mesh.facet(back, outward: -z, f)
    let centre = outline.reduce(SIMD2<Float>(0, 0), +) / Float(outline.count)
    for k in outline.indices {
      let k1 = (k + 1) % outline.count
      let mid = (outline[k] + outline[k1]) * 0.5 - centre
      mesh.facet([front[k], front[k1], back[k1], back[k]], outward: x * mid.x + y * mid.y, f)
    }
  }

  /// A slab between two heights (world up) over a convex plan `corners` (cyclic; only their x and z are used).
  private func madeSlab(_ corners: [Vec3], top: Float, bottom: Float, _ f: CraftFinish, sides: CraftFinish? = nil) {
    let t = corners.map { Vec3($0.x, top, $0.z) }, b = corners.map { Vec3($0.x, bottom, $0.z) }
    mesh.facet(t, outward: Self.worldUp, f)
    mesh.facet(b, outward: -Self.worldUp, sides ?? f)
    let centre = t.reduce(Vec3.zero, +) / Float(t.count)
    for k in t.indices {
      let k1 = (k + 1) % t.count
      mesh.facet([t[k], t[k1], b[k1], b[k]], outward: (t[k] + t[k1]) * 0.5 - centre, sides ?? f)
    }
  }

  /// A flat disc of `count` corners lying on a face (centre `c`, plane axes `u`, `v`, facing `n`).
  private func madeDot(_ c: Vec3, u: Vec3, v: Vec3, n: Vec3, radius: Float, count: Int = 6, _ f: CraftFinish) {
    let pts = (0 ..< count).map { k -> Vec3 in
      let a = Float(k) / Float(count) * 2 * .pi
      return c + u * (cos(a) * radius) + v * (sin(a) * radius)
    }
    mesh.facet(pts, outward: n, f)
  }

  /// A rope or wire hanging between two points, sagging `sag` at its middle.
  private func madeSag(_ a: Vec3, _ b: Vec3, sag: Float, radius: Float, segments: Int = 6, sides: Int = 5,
                       _ f: CraftFinish) {
    guard simd_distance(a, b) > 1e-5 else { return }
    let pts = (0 ... segments).map { k -> Vec3 in
      let t = Float(k) / Float(segments)
      return a + (b - a) * t - Self.worldUp * (sag * 4 * t * (1 - t))
    }
    mesh.tube(pts, radii: [radius], sides: sides, caps: false) { _, _ in f }
  }

  // MARK: Picket fence

  func picketFence() {
    let pitch = size * 0.3
    let grass = SIMD3<Float>(0.3, 0.55, 0.22)
    func fenceH(_ smp: CraftPath.Sample) -> Float { girth(smp) * 1.25 }
    // Rails sit behind the pickets.
    let railBack = size * 0.07
    for (i, s) in stations(every: pitch, offset: pitch * 0.5) {
      let smp = path.at(s)
      let f = madeFrame(smp)
      let g = growth(s, reach: size * 3, floor: 0)
      let H = fenceH(smp)
      let paint = vary(ink, i, hue: 0.006, sat: 0.08, val: 0.05)
      let isPost = i % 7 == 0 || (madeTurn(s, span: pitch * 1.5) > 0.5 && madeTurn(s, span: pitch * 1.5)
        >= max(madeTurn(s - pitch, span: pitch * 1.5), madeTurn(s + pitch, span: pitch * 1.5)))
      if isPost {
        // Square post with a cap and a ball finial: up first.
        let rise = Self.smooth(0, 0.35, g)
        guard rise > 0.02 else { continue }
        let ph = H * 1.12 * rise
        let base = smp.p - f.side * railBack
        box(base + f.up * (ph * 0.5 - size * 0.05), x: f.fwd, y: f.up, z: f.side,
            half: Vec3(size * 0.075, ph * 0.5 + size * 0.05, size * 0.075), CraftFinish(Self.tone(paint, v: 0.97), gloss: 0.35))
        box(base + f.up * (ph + size * 0.02), x: f.fwd, y: f.up, z: f.side, half: Vec3(size * 0.1, size * 0.022, size * 0.1),
            CraftFinish(paint, gloss: 0.4))
        mesh.sphere(base + f.up * (ph + size * 0.09), size * 0.055, rows: 4, sides: 8) { _ in CraftFinish(paint, gloss: 0.45) }
        // A tuft of grass round its foot.
        for k in 0 ..< 6 {
          let a = Float(k) * 1.05 + r(i, 5) * 3
          let out = f.fwd * cos(a) + f.side * sin(a)
          leaf(base: base + out * (size * 0.07), dir: simd_normalize(f.up * 2 + out), normal: out,
               length: size * (0.3 + 0.18 * r(i, 6 + k)), width: size * 0.08, shape: .blade, curl: -0.3, fold: 0.1,
               rows: 3, cols: 1, finish: { u, _ in CraftFinish(Self.tone(grass, v: 0.75 + 0.35 * u), gloss: 0.15, skin: .translucent, amount: 0.4) })
        }
      } else {
        // A pointed picket rising into place, a little out of true.
        let rise = Self.smooth(0.25, 0.75, g)
        guard rise > 0.02 else { continue }
        let h = H * (0.97 + 0.03 * r(i, 1)) * rise
        let pw = pitch * 0.6
        let lean = 0.025 * rs(i, 2)
        let up = simd_normalize(f.up + f.fwd * lean)
        let outline: [SIMD2<Float>] = [SIMD2(-pw * 0.5, -size * 0.05), SIMD2(pw * 0.5, -size * 0.05),
                                       SIMD2(pw * 0.5, h - pw * 0.55), SIMD2(0, h), SIMD2(-pw * 0.5, h - pw * 0.55)]
        madePrism(outline, origin: smp.p, x: f.fwd, y: up, z: f.side, depth: size * 0.022,
                  CraftFinish(paint, gloss: 0.35))
      }
      // Two rails to the next station once the pickets are up.
      let s1 = s + pitch
      guard s1 <= path.length, g > 0.55 else { continue }
      let nxt = path.at(s1)
      let f1 = madeFrame(nxt)
      let a = smp.p - f.side * railBack, b = nxt.p - f1.side * railBack
      let span = b - a
      let len = simd_length(span)
      guard len > 1e-5 else { continue }
      for hk: Float in [0.28, 0.74] {
        let ha = H * hk, hb = fenceH(nxt) * hk
        let ca = a + f.up * ha, cb = b + f1.up * hb
        box((ca + cb) * 0.5, x: cb - ca, y: Self.worldUp, z: f.side, half: Vec3(len * 0.53, size * 0.045, size * 0.026),
            CraftFinish(Self.tone(ink, v: 0.93), gloss: 0.3))
      }
    }
  }

  // MARK: Wrought-iron railing

  func wroughtIron() {
    let iron = ink * 0.22 + SIMD3(repeating: 0.025)
    let gilt = SIMD3<Float>(0.88, 0.68, 0.3)
    let pitch = size * 0.2
    func railH(_ smp: CraftPath.Sample) -> Float { girth(smp) * 1.35 }
    let ironF = CraftFinish(iron, gloss: 0.7)
    // Bottom, frieze and top rails, flat bars along the stroke.
    for (hk, rad) in [(Float(0.07), Float(0.03)), (0.64, 0.024), (0.84, 0.036)] {
      offsetTube(from: 0, to: path.length, step: size * 0.2, sides: 5, offset: { smp in
        Self.worldUp * (railH(smp) * hk)
      }, radius: { _ in self.size * rad }, finish: { _, _ in ironF })
    }
    for (i, s) in stations(every: pitch, offset: pitch * 0.5) {
      let smp = path.at(s)
      let f = madeFrame(smp)
      let H = railH(smp)
      let g = growth(s, reach: size * 2.5, floor: 0)
      let rise = Self.smooth(0, 0.6, g)
      guard rise > 0.02 else { continue }
      if i % 12 == 0 {
        // A stout square post with an urn finial.
        let ph = H * 1.05 * rise
        box(smp.p + f.up * (ph * 0.5), x: f.fwd, y: f.up, z: f.side, half: Vec3(size * 0.05, ph * 0.5, size * 0.05), ironF)
        let top = smp.p + f.up * ph
        mesh.lathe(base: top, axis: f.up, profile: [(size * 0.07, 0), (size * 0.07, size * 0.03), (size * 0.03, size * 0.05),
                                                    (size * 0.065, size * 0.12), (size * 0.03, size * 0.18), (0, size * 0.2)],
                   sides: 8) { _ in ironF }
        mesh.sphere(top + f.up * size * 0.23, size * 0.035, rows: 4, sides: 6) { _ in CraftFinish(gilt, gloss: 1) }
        // C-scroll brackets either side of its foot.
        for side: Float in [1, -1] {
          let start = smp.p + f.up * (H * 0.4) + f.fwd * (side * size * 0.05)
          let pts = Self.spiral(from: start, dir: f.fwd * side - f.up * 0.3, axis: f.side * side, step: size * 0.08,
                                turn: 0.42, shrink: 0.88, count: 10)
          mesh.tube(pts, radii: [size * 0.018], sides: 5, caps: true) { _, _ in ironF }
        }
        continue
      }
      // A baluster: every other one runs up through the top rail to a gilt spear.
      let tall = i % 2 == 0
      let top = H * (tall ? 0.98 : 0.84) * rise
      mesh.rod(smp.p + f.up * (H * 0.07), smp.p + f.up * top, r0: size * 0.018, r1: size * 0.018, sides: 5, caps: false, ironF)
      if tall {
        let L = size * 0.17 * rise
        let r0 = size * 0.018
        mesh.lathe(base: smp.p + f.up * top, axis: f.up,
                   profile: [(r0, 0), (r0 * 2, L * 0.1), (r0 * 1.9, L * 0.16), (r0 * 0.8, L * 0.22), (r0 * 2.6, L * 0.5), (0, L)],
                   sides: 4, phase: .pi / 4) { k in k >= 3 ? CraftFinish(gilt, gloss: 1) : ironF }
      }
      guard rise > 0.8 else { continue }
      // The frieze between the upper rails: circles and S-scrolls by turns.
      let nx = s + pitch
      guard nx <= path.length else { continue }
      let nxt = path.at(nx)
      let mid = (smp.p + nxt.p) * 0.5
      let band0 = (H + railH(nxt)) * 0.5 * 0.64, band1 = (H + railH(nxt)) * 0.5 * 0.84
      let cy = (band0 + band1) * 0.5
      let rad = min(pitch * 0.5, (band1 - band0) * 0.5) * 0.9
      let c = mid + f.up * cy
      let fwd = simd_normalize(nxt.p - smp.p + f.fwd * 1e-4)
      if i % 4 == 1 {
        let ring = (0 ..< 12).map { k -> Vec3 in
          let a = Float(k) / 12 * 2 * .pi
          return c + fwd * (cos(a) * rad) + f.up * (sin(a) * rad)
        }
        mesh.tube(ring, radii: [size * 0.014], sides: 5, closed: true) { _, _ in ironF }
      } else if i % 4 == 3 {
        // An S-scroll: two spirals curling away from the middle in opposite senses.
        for sgn: Float in [1, -1] {
          let dir = simd_normalize(fwd * sgn + f.up * (0.6 * sgn))
          let pts = Self.spiral(from: c, dir: dir, axis: f.side, step: rad * 0.42, turn: 0.6, shrink: 0.86, count: 9)
          mesh.tube(pts, radii: [size * 0.013], sides: 5, caps: true) { _, _ in ironF }
        }
      }
      // A pair of C-scrolls back to back in every third bay, low down, like a lyre.
      if i % 6 == 4 {
        let lc = mid + f.up * (H * 0.3)
        for sgn: Float in [1, -1] {
          let pts = Self.spiral(from: lc - f.up * (H * 0.2) + fwd * (sgn * pitch * 0.12), dir: f.up - fwd * (0.25 * sgn),
                                axis: f.side * sgn, step: H * 0.05, turn: 0.42, shrink: 0.88, count: 12)
          mesh.tube(pts, radii: [size * 0.013], sides: 5, caps: true) { _, _ in ironF }
        }
      }
    }
  }

  // MARK: Street lamps

  func streetLamps() {
    let paint = ink
    let glass = SIMD3<Float>(1, 0.84, 0.5)
    let pool = SIMD3<Float>(0.5, 0.4, 0.2)
    let brass = SIMD3<Float>(0.8, 0.62, 0.3)
    for (i, s) in stations(every: size * 2.2, offset: size * 0.9) {
      let smp = path.at(s)
      let f = madeFrame(smp)
      let g = growth(s, reach: size * 3, floor: 0)
      let rise = 0.3 + 0.7 * Self.smooth(0, 0.7, g)
      let lit = Self.smooth(0.6, 1, g)
      let H = girth(smp) * 3.2 * rise
      let k = size
      let paintF = CraftFinish(paint, gloss: 0.6)
      // The post: a fluted plinth, a slender shaft, a collar and a crossbar for the lamplighter's ladder.
      let profile: [(r: Float, h: Float)] = [
        (k * 0.17, 0), (k * 0.17, H * 0.03), (k * 0.13, H * 0.05), (k * 0.13, H * 0.13), (k * 0.1, H * 0.16),
        (k * 0.085, H * 0.2), (k * 0.095, H * 0.22), (k * 0.065, H * 0.25), (k * 0.048, H * 0.78), (k * 0.07, H * 0.8),
        (k * 0.07, H * 0.82), (k * 0.042, H * 0.84), (k * 0.042, H * 0.94), (k * 0.07, H * 0.97), (k * 0.07, H),
        (0, H),
      ]
      mesh.lathe(base: smp.p, axis: f.up, profile: profile, sides: 10) { _ in paintF }
      let bar = smp.p + f.up * (H * 0.86)
      mesh.rod(bar - f.side * (k * 0.2), bar + f.side * (k * 0.2), r0: k * 0.018, r1: k * 0.018, sides: 5, caps: false, paintF)
      for e: Float in [1, -1] {
        mesh.sphere(bar + f.side * (e * k * 0.21), k * 0.03, rows: 3, sides: 6) { _ in paintF }
      }
      // One lantern on top, or two hanging from scrolled arms.
      let twin = r(i, 1) > 0.55
      var heads: [(Vec3, Bool)] = []
      let top = smp.p + f.up * H
      if twin {
        for e: Float in [1, -1] {
          let tip = top + f.side * (e * k * 0.5) + f.up * (k * 0.02)
          let arm = [top - f.up * (k * 0.06), top + f.side * (e * k * 0.18) + f.up * (k * 0.06), tip]
          mesh.tube(arm, radii: [k * 0.025], sides: 6, caps: true) { _, _ in paintF }
          let curl = Self.spiral(from: top - f.up * (k * 0.12), dir: f.side * e - f.up * 0.2, axis: f.fwd * e,
                                 step: k * 0.05, turn: 0.5, shrink: 0.86, count: 8)
          mesh.tube(curl, radii: [k * 0.014], sides: 5, caps: true) { _, _ in paintF }
          heads.append((tip - f.up * (k * 0.62), true))
        }
        mesh.sphere(top + f.up * (k * 0.06), k * 0.05, rows: 4, sides: 8) { _ in paintF }
      } else {
        heads.append((top, false))
      }
      for (base, hangs) in heads {
        let s0: Float = hangs ? 0.8 : 1
        let L = k * 0.72 * s0
        if hangs { mesh.rod(base + f.up * (L * 0.98), base + f.up * (k * 0.62), r0: k * 0.01, r1: k * 0.01, sides: 4, caps: false, paintF) }
        // Bottom cup, glass, then a roof with a vent ball.
        mesh.lathe(base: base, axis: f.up, profile: [(0, -L * 0.08), (L * 0.1, -L * 0.04), (L * 0.13, L * 0.06), (L * 0.15, L * 0.1)],
                   sides: 6) { _ in paintF }
        let glow = CraftFinish(Self.mix(glass, Self.tone(glass, v: 0.55), 1 - lit), gloss: 0.9, glow: 0.92 * lit)
        mesh.lathe(base: base, axis: f.up, profile: [(L * 0.15, L * 0.1), (L * 0.22, L * 0.62), (L * 0.2, L * 0.64)],
                   sides: 6) { _ in glow }
        mesh.lathe(base: base, axis: f.up,
                   profile: [(L * 0.2, L * 0.6), (L * 0.29, L * 0.64), (L * 0.27, L * 0.68), (L * 0.12, L * 0.84),
                             (L * 0.06, L * 0.9), (L * 0.06, L * 0.94), (0, L * 0.96)],
                   sides: 6) { _ in paintF }
        mesh.sphere(base + f.up * (L * 1.0), L * 0.05, rows: 3, sides: 6) { _ in CraftFinish(brass, gloss: 1) }
        // Glazing bars down the corners.
        let (e1, e2) = CraftMesh.basis(f.up)
        for c in 0 ..< 6 {
          let a = Float(c) / 6 * 2 * .pi
          let d = e1 * cos(a) + e2 * sin(a)
          mesh.rod(base + d * (L * 0.155) + f.up * (L * 0.1), base + d * (L * 0.225) + f.up * (L * 0.62),
                   r0: L * 0.014, r1: L * 0.014, sides: 4, caps: false, paintF)
        }
      }
      // A soft pool of light on the ground.
      if lit > 0.05 {
        let R = k * 1.15
        mesh.lathe(base: smp.p + f.up * (k * 0.006), axis: f.up,
                   profile: [(R, 0), (R * 0.7, 0.0004 * k), (R * 0.35, 0.0008 * k), (k * 0.18, 0.001 * k)],
                   sides: 16) { j in
          let t = Float(j) / 3
          return CraftFinish(Self.mix(pool * 0.25, pool, t), gloss: 0, glow: 0.35 * lit * (0.4 + 0.6 * t))
        }
      }
    }
  }

  // MARK: Industrial pipes

  func industrialPipes() {
    let neutral = inkIsNeutral
    let paint = neutral ? SIMD3<Float>(0.6, 0.62, 0.64) : ink
    let band = neutral ? SIMD3<Float>(0.95, 0.74, 0.1) : SIMD3<Float>(0.94, 0.94, 0.9)
    let steel = SIMD3<Float>(0.55, 0.56, 0.58)
    let copper = SIMD3<Float>(0.8, 0.46, 0.26)
    let red = SIMD3<Float>(0.78, 0.1, 0.08)
    let gloss: Float = neutral ? 0.85 : 0.55
    let R = size * 0.22
    let flangeEvery = size * 1.8
    spineTube(sides: 12, radius: { _ in R }, finish: { smp, _ in
      // An identification band halfway between flanges.
      let m = (smp.s - flangeEvery * 0.5) / flangeEvery
      let x = m - m.rounded(.down)
      let inBand = abs(x - 0.5) < 0.05
      return CraftFinish(inBand ? band : paint, gloss: inBand ? 0.5 : gloss)
    })
    // A copper conduit running alongside.
    offsetTube(from: 0, to: path.length, step: size * 0.2, sides: 6, offset: { smp in
      let up = self.upish(smp)
      return simd_normalize(simd_cross(smp.t, up)) * (R * 1.9)
    }, radius: { _ in self.size * 0.065 }, finish: { _, _ in CraftFinish(copper, gloss: 0.9) })
    let steelF = CraftFinish(steel, gloss: 0.9)
    /// A flange pair with a ring of bolts, at arc length `s`.
    func flange(_ s: Float, radius fr: Float) {
      let smp = path.at(s)
      let w = size * 0.07
      mesh.lathe(base: smp.p, axis: smp.t,
                 profile: [(R * 0.98, -w * 1.2), (fr, -w), (fr, -w * 0.12), (fr * 0.97, 0), (fr, w * 0.12), (fr, w),
                           (R * 0.98, w * 1.2)],
                 sides: 12) { _ in CraftFinish(Self.tone(paint, v: 0.85), gloss: gloss) }
      for b in 0 ..< 6 {
        let d = around(smp, Float(b) / 6 * 2 * .pi + 0.26)
        let c = smp.p + d * (fr * 0.84)
        mesh.rod(c - smp.t * (w * 1.6), c + smp.t * (w * 1.6), r0: size * 0.032, r1: size * 0.032, sides: 6, steelF)
      }
    }
    for (i, s) in stations(every: flangeEvery, offset: flangeEvery * 0.5) {
      flange(s, radius: R * 1.45)
      let smp = path.at(s + size * 0.5)
      guard s + size * 0.9 <= path.length else { continue }
      let up = upish(smp)
      let side = simd_normalize(simd_cross(smp.t, up))
      if i % 3 == 1 {
        // A gate valve: a bulged body, a bonnet and a red hand wheel.
        mesh.sphere(smp.p, R * 1.3, axis: smp.t, stretch: 0.8, rows: 5, sides: 10) { _ in CraftFinish(Self.tone(paint, v: 0.8), gloss: gloss) }
        let top = smp.p + up * (R * 2.6)
        mesh.lathe(base: smp.p + up * (R * 0.9), axis: up,
                   profile: [(R * 0.45, 0), (R * 0.45, R * 0.5), (R * 0.3, R * 0.6), (R * 0.12, R * 0.7), (R * 0.1, R * 1.7)],
                   sides: 8) { _ in CraftFinish(Self.tone(paint, v: 0.8), gloss: gloss) }
        let wr = R * 1.15
        let (e1, e2) = CraftMesh.basis(up)
        let rim = (0 ..< 14).map { k -> Vec3 in
          let a = Float(k) / 14 * 2 * .pi
          return top + e1 * (cos(a) * wr) + e2 * (sin(a) * wr)
        }
        mesh.tube(rim, radii: [size * 0.04], sides: 6, closed: true) { _, _ in CraftFinish(red, gloss: 0.6) }
        for k in 0 ..< 3 {
          let a = Float(k) / 3 * 2 * .pi
          mesh.rod(top, top + (e1 * cos(a) + e2 * sin(a)) * wr, r0: size * 0.025, r1: size * 0.025, sides: 5, caps: false,
                   CraftFinish(red, gloss: 0.6))
        }
        mesh.sphere(top, size * 0.06, rows: 3, sides: 6) { _ in CraftFinish(red, gloss: 0.6) }
      } else if i % 3 == 2 {
        // A pressure gauge on a short stub.
        let base = smp.p + up * (R * 0.9)
        mesh.rod(base, base + up * (R * 0.9), r0: size * 0.045, r1: size * 0.045, sides: 6, caps: false, CraftFinish(copper, gloss: 0.9))
        let gc = base + up * (R * 1.6)
        let gr = R * 0.75
        mesh.lathe(base: gc - side * (size * 0.06), axis: side,
                   profile: [(0, -size * 0.02), (gr, 0), (gr * 1.05, size * 0.1), (gr * 0.9, size * 0.12)],
                   sides: 14) { _ in CraftFinish(SIMD3(0.15, 0.15, 0.16), gloss: 0.9) }
        let face = gc + side * (size * 0.061)
        let fu = up, fv = simd_cross(side, up)
        madeDot(face, u: fu, v: fv, n: side, radius: gr * 0.88, count: 14, CraftFinish(SIMD3(0.95, 0.94, 0.9), gloss: 0.9))
        for t in 0 ..< 9 {
          let a = Float(t) / 8 * 4.4 - 2.2 - .pi / 2
          let d = fu * -sin(a) + fv * cos(a)
          madeDot(face + side * (size * 0.002) + d * (gr * 0.72), u: fu, v: fv, n: side, radius: gr * 0.06, count: 4,
                  CraftFinish(t >= 7 ? red : SIMD3(0.1, 0.1, 0.1), gloss: 0.3))
        }
        let na = 1.2 * rs(i, 4)
        let nd = fu * cos(na) + fv * sin(na)
        box(face + side * (size * 0.004) + nd * (gr * 0.3), x: nd, y: simd_cross(side, nd), z: side,
            half: Vec3(gr * 0.38, gr * 0.035, size * 0.002), CraftFinish(red, gloss: 0.4))
      }
    }
    // Brackets: a clamp strap round the pipe and a leg down to a foot plate.
    for (_, s) in stations(every: size * 2.6, offset: size * 1.6) {
      let smp = path.at(s)
      let up = upish(smp)
      let strap = (0 ..< 12).map { k -> Vec3 in smp.p + around(smp, Float(k) / 12 * 2 * .pi) * (R * 1.08) }
      mesh.tube(strap, radii: [size * 0.035], sides: 5, closed: true) { _, _ in steelF }
      let foot = smp.p - Self.worldUp * (R + size * 0.9)
      let start = smp.p - up * (R * 1.1)
      mesh.rod(start, foot, r0: size * 0.045, r1: size * 0.05, sides: 6, caps: false, steelF)
      let fwd = CraftMesh.horizontal(smp.t, fallback: smp.b)
      box(foot, x: fwd, y: Self.worldUp, z: simd_cross(Self.worldUp, fwd), half: Vec3(size * 0.16, size * 0.02, size * 0.16), steelF)
    }
    // Elbow fittings where the run turns sharply: a thicker sleeve round the bend, with welded collars.
    for (_, s) in stations(every: size * 0.5, offset: size * 0.25) {
      let span = size * 0.5
      let turn = { (x: Float) -> Float in
        simd_dot(self.path.at(max(0, x - span)).t, self.path.at(min(self.path.length, x + span)).t)
      }
      let c = turn(s)
      guard c < 0.75, c <= turn(s - span), c < turn(s + span), s + span <= path.length, s > span else { continue }
      let pts = stride(from: s - span, through: s + span, by: span / 6).map { path.at($0).p }
      mesh.tube(pts, radii: [R * 1.14], sides: 12, caps: false) { _, _ in CraftFinish(Self.tone(paint, v: 0.88), gloss: gloss) }
      for e in [s - span, s + span] {
        let smp = path.at(e)
        mesh.lathe(base: smp.p, axis: smp.t, profile: [(R * 1.1, -size * 0.04), (R * 1.24, -size * 0.03), (R * 1.24, size * 0.03),
                                                       (R * 1.1, size * 0.04)], sides: 12) { _ in steelF }
      }
    }
    // End caps.
    for s in [Float(0), path.length] where s == 0 ? includesStart : includesEnd {
      flange(s, radius: R * 1.45)
    }
  }

  // MARK: Domino run

  /// Pip layouts for 0...6 on a -1...1 square.
  private static let madePips: [[SIMD2<Float>]] = [
    [], [SIMD2(0, 0)], [SIMD2(-1, -1), SIMD2(1, 1)], [SIMD2(-1, -1), SIMD2(0, 0), SIMD2(1, 1)],
    [SIMD2(-1, -1), SIMD2(1, -1), SIMD2(-1, 1), SIMD2(1, 1)],
    [SIMD2(-1, -1), SIMD2(1, -1), SIMD2(0, 0), SIMD2(-1, 1), SIMD2(1, 1)],
    [SIMD2(-1, -1), SIMD2(1, -1), SIMD2(-1, 0), SIMD2(1, 0), SIMD2(-1, 1), SIMD2(1, 1)],
  ]

  func dominoRun() {
    let pitch = size * 0.42
    let hx = size * 0.075, hy = size * 0.4, hz = size * 0.2
    let neutral = inkIsNeutral
    let brass = SIMD3<Float>(0.86, 0.7, 0.36)
    let hues: [Float] = [0, 0.07, -0.07, 0.5]
    for (i, s) in stations(every: pitch, offset: pitch * 0.5) {
      let smp = path.at(s)
      let f = madeFrame(smp)
      // The last few lean over, each a little further: the run caught mid-topple at the tip.
      let k = min(1, max(0, (path.length - s) / (size * 1.9)))
      let tilt = 1.2 * pow(1 - k, 1.6)
      let yaw = 0.06 * rs(i, 1)
      let fwd0 = simd_normalize(f.fwd * cos(yaw) + f.side * sin(yaw))
      let side = simd_cross(f.up, fwd0)
      let up = f.up * cos(tilt) + fwd0 * sin(tilt)
      let fwd = fwd0 * cos(tilt) - f.up * sin(tilt)
      let pivot = smp.p + side * (size * 0.03 * rs(i, 2)) + fwd0 * hx
      let c = pivot - fwd * hx + up * hy
      let body: SIMD3<Float>
      if neutral { body = vary(ink, i, hue: 0, sat: 0, val: 0.03) } else { body = vary(scheme(i, hues), i, hue: 0.01, sat: 0.08, val: 0.06) }
      let pip: SIMD3<Float> = (neutral && Self.hsv(ink).z > 0.5) ? SIMD3(0.06, 0.06, 0.07) : SIMD3(0.97, 0.97, 0.95)
      madeBlock(c, x: fwd, y: up, half: Vec3(hx, hy, hz), bevel: size * 0.03) { _ in CraftFinish(body, gloss: 0.75) }
      // Both faces: a divider, a brass spinner and the pips of each half.
      let a = Int(r(i, 3) * 7) % 7, b = Int(r(i, 4) * 7) % 7
      for face: Float in [-1, 1] {
        let n = fwd * face
        let fc = c + n * (hx + size * 0.002)
        box(fc, x: side, y: up, z: n, half: Vec3(hz * 0.78, size * 0.008, size * 0.002), CraftFinish(pip, gloss: 0.4))
        madeDot(fc + n * (size * 0.002), u: side, v: up, n: n, radius: size * 0.025, count: 8, CraftFinish(brass, gloss: 1))
        for (half, value) in [(Float(1), a), (-1, b)] {
          let hc = fc + up * (half * hy * 0.5)
          for q in Self.madePips[value] {
            let pc = hc + side * (q.x * hz * 0.52 * face) + up * (q.y * hy * 0.27)
            madeDot(pc + n * (size * 0.001), u: side, v: up, n: n, radius: size * 0.036, count: 6, CraftFinish(pip, gloss: 0.3))
          }
        }
      }
    }
  }

  // MARK: Staircase

  func staircase() {
    let pitch = size * 0.36
    let W = size * 1.1
    let riser = SIMD3<Float>(0.93, 0.92, 0.88)
    let rail = Self.tone(ink, v: 0.55)
    let Hr = size * 0.95
    let inset = W * 0.5 - size * 0.08
    func railPoint(_ smp: CraftPath.Sample) -> Vec3 {
      smp.p + Self.worldUp * Hr + madeFrame(smp).side * inset
    }
    offsetTube(from: 0, to: path.length, step: size * 0.15, sides: 7, offset: { smp in
      railPoint(smp) - smp.p
    }, radius: { _ in self.size * 0.05 }, finish: { _, _ in CraftFinish(rail, gloss: 0.6) })
    for (i, s) in stations(every: pitch) {
      let s1 = s + pitch
      guard s1 <= path.length else { continue }
      let a = path.at(s), b = path.at(s1)
      let fa = madeFrame(a), fb = madeFrame(b)
      let y = a.p.y
      let prevY = path.at(max(0, s - pitch)).p.y, nextY = b.p.y
      let drop = max(size * 0.16, max(y - prevY, y - nextY) + size * 0.1)
      let g = growth(s, reach: size * 2, floor: 0)
      let settle = (1 - Self.smooth(0, 0.8, g)) * size * 0.6
      let ty = y - settle
      // A wedge between this station and the next, so a curling stair fans out like a spiral.
      let corners = [a.p + fa.side * (W * 0.5), b.p + fb.side * (W * 0.5), b.p - fb.side * (W * 0.5), a.p - fa.side * (W * 0.5)]
      madeSlab(corners, top: ty - size * 0.05, bottom: ty - drop, CraftFinish(riser, gloss: 0.3))
      // The tread, its nosing over the riser.
      let nose = simd_normalize(fa.fwd + fb.fwd) * (size * 0.04)
      let tread = [corners[0] - nose + fa.side * (size * 0.02), corners[1] + fb.side * (size * 0.02),
                   corners[2] - fb.side * (size * 0.02), corners[3] - nose - fa.side * (size * 0.02)]
      let wood = vary(ink, i, hue: 0.01, sat: 0.08, val: 0.08)
      madeSlab(tread, top: ty, bottom: ty - size * 0.05, CraftFinish(wood, gloss: 0.45),
               sides: CraftFinish(Self.tone(wood, v: 0.8), gloss: 0.4))
      guard g > 0.6 else { continue }
      // Two turned balusters up to the handrail.
      for u: Float in [0.25, 0.75] {
        let top = railPoint(path.at(s + pitch * u))
        let foot = Vec3(top.x, ty, top.z)
        let L = top.y - foot.y
        guard L > size * 0.1 else { continue }
        let k = size
        mesh.lathe(base: foot, axis: Self.worldUp,
                   profile: [(k * 0.04, 0), (k * 0.04, L * 0.06), (k * 0.028, L * 0.1), (k * 0.022, L * 0.25),
                             (k * 0.042, L * 0.42), (k * 0.022, L * 0.6), (k * 0.02, L * 0.88), (k * 0.032, L * 0.93),
                             (k * 0.03, L)],
                   sides: 6) { _ in CraftFinish(riser, gloss: 0.4) }
      }
    }
    // Newel posts at each end.
    for s in [Float(0), path.length] where s == 0 ? includesStart : includesEnd {
      let smp = path.at(s)
      let f = madeFrame(smp)
      let foot = smp.p + f.side * inset
      box(foot + f.up * (Hr * 0.55), x: f.fwd, y: f.up, z: f.side, half: Vec3(size * 0.08, Hr * 0.6, size * 0.08),
          CraftFinish(rail, gloss: 0.5))
      mesh.sphere(foot + f.up * (Hr * 1.2), size * 0.09, rows: 4, sides: 8) { _ in CraftFinish(rail, gloss: 0.6) }
    }
  }

  // MARK: Building bricks

  private static let madeToyColors: [SIMD3<Float>] = [
    SIMD3(0.8, 0.08, 0.08), SIMD3(0.05, 0.33, 0.72), SIMD3(0.98, 0.78, 0.08), SIMD3(0.1, 0.52, 0.2),
    SIMD3(0.95, 0.95, 0.93), SIMD3(0.96, 0.45, 0.06), SIMD3(0.62, 0.78, 0.12), SIMD3(0.6, 0.62, 0.64),
  ]

  func buildingBricks() {
    let u = size * 0.25
    let L = u * 4, Wd = u * 2, h = u * 1.2
    let courses = 5
    let hues: [Float] = [0, 0.5, 0.12, -0.1, 0.3]
    func offset(_ k: Int) -> Float { k % 2 == 0 ? 0 : L * 0.5 }
    /// Brick j of course k (starting at arc length offset + j * L) is in the wall.
    func present(_ k: Int, _ j: Int) -> Bool {
      guard j >= 0, k >= 0, k < courses else { return false }
      let s0 = offset(k) + Float(j) * L
      guard s0 + L <= path.length else { return false }
      switch k {
      case 0, 1, 2: return true
      case 3: return r(j * 8 + k, 3) > 0.22
      default:
        guard r(j * 8 + k, 3) < 0.35 else { return false }
        let below = Int(((s0 - offset(k - 1)) / L).rounded(.down))
        return present(k - 1, below) || present(k - 1, below + 1)
      }
    }
    for k in 0 ..< courses {
      for (j, s0) in stations(every: L, offset: offset(k)) where present(k, j) {
        let id = j * 8 + k
        let a = path.at(s0), b = path.at(s0 + L), m = path.at(s0 + L * 0.5)
        let fwd = CraftMesh.horizontal(b.p - a.p, fallback: madeFrame(m).fwd)
        let side = simd_cross(Self.worldUp, fwd)
        let ground = (m.p.y / h).rounded() * h
        // Near the tip the upper courses hover and drop into place.
        let g = growth(s0 + L * 0.5, reach: size * 2.5, floor: 0)
        let lift = (1 - Self.smooth(0.1 * Float(k), 0.5 + 0.12 * Float(k), g)) * size * (0.35 + 0.3 * Float(k))
        let mid = (a.p + b.p) * 0.5
        let c = Vec3(mid.x, ground + (Float(k) + 0.5) * h + lift, mid.z)
        let col = vary(scheme(id, hues, fallback: Self.madeToyColors), id, hue: 0.006, sat: 0.05, val: 0.05)
        madeBlock(c, x: fwd, y: Self.worldUp, half: Vec3(L * 0.5 - size * 0.006, h * 0.5 - size * 0.004, Wd * 0.5),
                  bevel: size * 0.018) { _ in CraftFinish(col, gloss: 0.7) }
        // Studs wherever no brick sits on top.
        let topY = c.y + h * 0.5 - size * 0.004
        for q in 0 ..< 4 {
          let sq = s0 + (Float(q) + 0.5) * u
          let above = Int(((sq - offset(k + 1)) / L).rounded(.down))
          if present(k + 1, above) { continue }
          for e: Float in [-0.5, 0.5] {
            let sc = Vec3(c.x, topY, c.z) + fwd * ((Float(q) + 0.5) * u - L * 0.5) + side * (e * u)
            mesh.lathe(base: sc, axis: Self.worldUp,
                       profile: [(u * 0.3, 0), (u * 0.3, u * 0.17), (u * 0.27, u * 0.2), (0, u * 0.205)],
                       sides: 8) { _ in CraftFinish(col, gloss: 0.75) }
          }
        }
      }
    }
  }

  // MARK: Voxel blocks

  func voxelBlocks() {
    let v = size * 0.32
    let step = v * 0.5
    let neutral = inkIsNeutral
    let grass = SIMD3<Float>(0.37, 0.62, 0.22), dirt = SIMD3<Float>(0.52, 0.36, 0.22), stone = SIMD3<Float>(0.5, 0.5, 0.5)
    let log = SIMD3<Float>(0.4, 0.29, 0.16), leaves = SIMD3<Float>(0.22, 0.48, 0.16)
    let ores: [SIMD3<Float>] = [SIMD3(0.1, 0.1, 0.1), SIMD3(0.85, 0.66, 0.5), SIMD3(0.35, 0.85, 0.9), SIMD3(0.95, 0.8, 0.2)]
    struct Cell: Hashable { var x: Int32; var z: Int32 }
    func cells(_ s: Float) -> [Cell] {
      let smp = path.at(s)
      let side = madeFrame(smp).side
      var out: [Cell] = []
      for o: Float in [0, 1, -1] {
        let p = smp.p + side * (o * v)
        let c = Cell(x: Int32((p.x / v).rounded(.down)), z: Int32((p.z / v).rounded(.down)))
        if !out.contains(c) { out.append(c) }
      }
      return out
    }
    func id(_ c: Cell) -> Int { Int(c.x) &* 7_919 &+ Int(c.z) &* 104_729 }
    let up = Self.worldUp, ex = Vec3(1, 0, 0), ez = Vec3(0, 0, 1)
    /// One cube at lattice corner `o`: four sides, an optional top (in quarters, for a pixelly face) and bottom.
    func cube(_ o: Vec3, size e: Float, side: SIMD3<Float>, top: SIMD3<Float>?, fringe: SIMD3<Float>?, bottom: Bool,
              seed: Int, skin: CraftSkin = .none) {
      let c = o + Vec3(e, e, e) * 0.5
      let faces: [(Vec3, Vec3)] = [(ex, ez), (-ex, ez), (ez, ex), (-ez, ex)]
      for (n, t) in faces.enumerated() {
        let m = c + t.0 * (e * 0.5)
        let shade = 0.88 + 0.12 * r(seed, 20 + n)
        let col = side * shade
        let a = m - t.1 * (e * 0.5), b = m + t.1 * (e * 0.5)
        let lo = -e * 0.5, hi = e * 0.5
        if let fringe {
          // Grass blocks: a green fringe over dirt.
          let cut = hi - e * (0.18 + 0.08 * r(seed, 30 + n))
          mesh.facet([a + up * lo, b + up * lo, b + up * cut, a + up * cut], outward: t.0, CraftFinish(col, gloss: 0.08, skin: skin, amount: 0.4))
          mesh.facet([a + up * cut, b + up * cut, b + up * hi, a + up * hi], outward: t.0, CraftFinish(fringe * shade, gloss: 0.1, skin: skin, amount: 0.4))
        } else {
          mesh.facet([a + up * lo, b + up * lo, b + up * hi, a + up * hi], outward: t.0, CraftFinish(col, gloss: 0.08, skin: skin, amount: 0.4))
        }
      }
      if let top {
        let y = o.y + e
        for qx in 0 ..< 2 {
          for qz in 0 ..< 2 {
            let x0 = o.x + Float(qx) * e * 0.5, z0 = o.z + Float(qz) * e * 0.5
            let col = top * (0.9 + 0.18 * r(seed, 40 + qx * 2 + qz))
            mesh.facet([Vec3(x0, y, z0), Vec3(x0 + e * 0.5, y, z0), Vec3(x0 + e * 0.5, y, z0 + e * 0.5), Vec3(x0, y, z0 + e * 0.5)],
                       outward: up, CraftFinish(col, gloss: 0.1, skin: skin, amount: 0.4))
          }
        }
      }
      if bottom {
        mesh.facet([o, o + ex * e, o + ex * e + ez * e, o + ez * e], outward: -up, CraftFinish(side * 0.6, gloss: 0.05))
      }
    }
    for (i, s) in stations(every: step) {
      let smp = path.at(s)
      let now = cells(s)
      let before = i > 0 ? Set(cells(s - step)) : []
      let g = growth(s, reach: size * 2, floor: 0.25)
      let gp = girth(smp) / size
      let by = (smp.p.y / v).rounded(.down)
      for (slot, c) in now.enumerated() where !before.contains(c) {
        let n = id(c)
        let centre = slot == 0
        var h = 1 + Int(gp * (centre ? 1.6 + 2.6 * r(n, 1) : 0.6 + 1.6 * r(n, 2)))
        h = max(1, Int((Float(h) * g).rounded()))
        let o = Vec3(Float(c.x) * v, by * v, Float(c.z) * v)
        for k in 0 ..< h {
          let seed = n &+ k &* 31
          let isTop = k == h - 1
          let depth = h - 1 - k
          let base: SIMD3<Float>
          var topC: SIMD3<Float>? = nil, fringe: SIMD3<Float>? = nil
          if neutral {
            base = depth == 0 ? dirt : (depth < 3 ? dirt : stone)
            if isTop { topC = grass; fringe = grass }
          } else {
            base = Self.tone(ink, v: depth == 0 ? 0.85 : (depth < 3 ? 0.68 : 0.5))
            if isTop { topC = tone(v: 1.05); fringe = tone(v: 0.95) }
          }
          let col = vary(base, seed, hue: 0.01, sat: 0.06, val: 0.07)
          cube(o + up * (Float(k) * v), size: v, side: col, top: topC.map { vary($0, seed, hue: 0.012, sat: 0.08, val: 0.06, k: 3) },
               fringe: fringe, bottom: k == 0, seed: seed)
          // Ore specks in the deep stone.
          if neutral, depth >= 3, r(seed, 5) < 0.35 {
            let ore = ores[Int(r(seed, 6) * Float(ores.count)) % ores.count]
            let face = ex * (r(seed, 7) < 0.5 ? 1 : -1)
            let fc = o + up * (Float(k) * v) + Vec3(v, v, v) * 0.5 + face * (v * 0.502)
            for q in 0 ..< 3 {
              let d = ez * (rs(seed, 8 + q) * v * 0.3) + up * (rs(seed, 12 + q) * v * 0.3)
              box(fc + d, x: ez, y: up, z: face, half: Vec3(v * 0.07, v * 0.07, v * 0.008), CraftFinish(ore, gloss: 0.6))
            }
          }
        }
        guard centre, g > 0.9 else { continue }
        let topO = o + up * (Float(h) * v)
        let deco = r(n, 9)
        if deco < 0.07 {
          // A little tree: a log trunk and a cross of leaf blocks.
          let lc = neutral ? leaves : tone(dh: 0.02, v: 0.7)
          for t in 0 ..< 2 {
            cube(topO + up * (Float(t) * v), size: v, side: log, top: nil, fringe: nil, bottom: false, seed: n &+ 500 &+ t)
          }
          let crown = topO + up * (2 * v)
          for d in [Vec3.zero, ex, -ex, ez, -ez, up] {
            cube(crown + d * v, size: v, side: vary(lc, n, val: 0.1, k: 4), top: vary(lc, n, val: 0.1, k: 5), fringe: nil,
                 bottom: true, seed: n &+ 600, skin: .velvet)
          }
        } else if deco < 0.22 {
          // A flower: a stem and a bright head.
          let petal = neutral ? [SIMD3<Float>(0.9, 0.15, 0.12), SIMD3(0.98, 0.85, 0.15), SIMD3(0.5, 0.6, 0.98)][Int(r(n, 10) * 3) % 3]
            : tone(dh: 0.5)
          let fc = topO + Vec3(v * (0.35 + 0.3 * r(n, 11)), 0, v * (0.35 + 0.3 * r(n, 12)))
          box(fc + up * (v * 0.22), x: ex, y: up, z: ez, half: Vec3(v * 0.05, v * 0.24, v * 0.05), CraftFinish(grass * 0.8, gloss: 0.1))
          box(fc + up * (v * 0.56), x: ex, y: up, z: ez, half: Vec3(v * 0.15, v * 0.12, v * 0.15), CraftFinish(petal, gloss: 0.2))
        }
      }
    }
  }

  // MARK: Mosaic border

  func mosaic() {
    let pitch = size * 0.22
    let rows = 5
    let neutral = inkIsNeutral
    let gold = SIMD3<Float>(0.92, 0.72, 0.3)
    let grout = SIMD3<Float>(0.6, 0.58, 0.54)
    let border = neutral ? SIMD3<Float>(0.12, 0.12, 0.13) : tone(v: 0.42)
    let ground = neutral ? SIMD3<Float>(0.92, 0.88, 0.78) : Self.mix(ink, Self.white, 0.78)
    let motif = neutral ? SIMD3<Float>(0.72, 0.32, 0.2) : ink
    let ringC = neutral ? SIMD3<Float>(0.32, 0.4, 0.48) : tone(dh: -0.06, s: 0.8, v: 0.8)
    for (i, s) in stations(every: pitch, offset: pitch * 0.5) {
      let smp = path.at(s)
      let n = smp.hand
      let across = simd_normalize(simd_cross(smp.t, n))
      let q = girth(smp) * 1.1 / Float(rows)
      let g = growth(s, reach: size * 1.5, floor: 0.15)
      // The grout bed.
      box(smp.p - n * (q * 0.02), x: smp.t, y: across, z: n, half: Vec3(pitch * 0.52, q * Float(rows) * 0.52, q * 0.06),
          CraftFinish(grout, gloss: 0.05))
      let m = i % 8
      for row in 0 ..< rows {
        let e = i * 8 + row
        let d = abs(row - 2) + abs(m - 4)
        var col: SIMD3<Float>
        var isGold = false
        if row == 0 || row == rows - 1 {
          col = border
          isGold = i % 4 == 0
        } else if d == 0 {
          isGold = true
          col = gold
        } else if d == 1 {
          col = motif
        } else if d == 2 {
          col = ringC
        } else {
          col = ground
        }
        if isGold { col = gold }
        col = vary(col, e, hue: 0.012, sat: 0.1, val: 0.09)
        let jit = 0.09 * rs(e, 1)
        let tx = smp.t * cos(jit) + across * sin(jit)
        let ty = simd_cross(n, tx)
        let c = smp.p + across * ((Float(row) - 2) * q + rs(e, 2) * q * 0.04) + smp.t * (rs(e, 3) * pitch * 0.04)
          + n * (q * 0.08 * g + (1 - g) * size * 0.2)
        let tile = Vec3(pitch * 0.42, q * 0.42, q * 0.09) * g
        box(c, x: tx, y: ty, z: n, half: tile,
            isGold ? CraftFinish(col, gloss: 1) : CraftFinish(col, gloss: 0.7, skin: .wet, amount: 0.2))
      }
    }
  }

  // MARK: Treehouse walkway

  func treehouse() {
    let rope = SIMD3<Float>(0.78, 0.66, 0.45)
    let bark = Self.bark
    let lamp = SIMD3<Float>(1, 0.78, 0.4)
    let leafC = SIMD3<Float>(0.28, 0.5, 0.2)
    func across(_ smp: CraftPath.Sample) -> Vec3 { simd_normalize(simd_cross(smp.t, upish(smp))) }
    func W(_ smp: CraftPath.Sample) -> Float { girth(smp) * 1.0 }
    // Two stringers under the planks.
    for e: Float in [1, -1] {
      offsetTube(from: 0, to: path.length, step: size * 0.2, sides: 5, offset: { smp in
        across(smp) * (e * W(smp) * 0.36) - self.upish(smp) * (self.size * 0.07)
      }, radius: { _ in self.size * 0.045 }, finish: { _, _ in CraftFinish(Self.tone(bark, v: 0.9), gloss: 0.1) })
    }
    // Planks across, each its own board.
    for (i, s) in stations(every: size * 0.17, offset: size * 0.08) where r(i, 9) > 0.03 {
      let smp = path.at(s)
      let up = upish(smp)
      let g = growth(s, reach: size * 1.5, floor: 0)
      guard g > 0.05 else { continue }
      let yaw = 0.06 * rs(i, 1)
      let t = simd_normalize(smp.t * cos(yaw) + across(smp) * sin(yaw))
      let wood = vary(ink, i, hue: 0.015, sat: 0.12, val: 0.14)
      box(smp.p + across(smp) * (size * 0.04 * rs(i, 2)) - up * ((1 - g) * size * 0.3), x: t, y: up, z: simd_cross(t, up),
          half: Vec3(size * 0.075, size * 0.025, W(smp) * 0.5 * (0.96 + 0.08 * r(i, 3)) * g), CraftFinish(wood, gloss: 0.15))
    }
    // Posts both sides with rope railings to the next pair; lanterns now and then.
    let postEvery = size * 1.1
    for (i, s) in stations(every: postEvery, offset: size * 0.3) {
      let smp = path.at(s)
      let up = upish(smp)
      let g = growth(s, reach: size * 2.5, floor: 0)
      let rise = Self.smooth(0, 0.5, g)
      guard rise > 0.02 else { continue }
      let Hp = girth(smp) * 0.8 * rise
      let nx = s + postEvery
      let nextSmp = path.at(min(nx, path.length))
      let nup = upish(nextSmp)
      for e: Float in [1, -1] {
        let j = i * 2 + (e > 0 ? 0 : 1)
        let foot = smp.p + across(smp) * (e * W(smp) * 0.52) - up * (size * 0.1)
        let lean = across(smp) * (e * 0.04 * r(j, 1))
        let top = foot + simd_normalize(up + lean) * (Hp + size * 0.1)
        mesh.tube([foot, (foot + top) * 0.5 + lean * size * 0.3, top], radii: [size * 0.055, size * 0.05, size * 0.045], sides: 6,
                  caps: true) { _, _ in CraftFinish(Self.tone(bark, v: 0.95 + 0.1 * self.r(j, 2)), gloss: 0.1) }
        guard nx <= path.length, g > 0.6 else { continue }
        let nFoot = nextSmp.p + across(nextSmp) * (e * W(nextSmp) * 0.52) - nup * (size * 0.1)
        let nH = girth(nextSmp) * 0.8 + size * 0.1
        for hk: Float in [0.95, 0.5] {
          madeSag(top + (foot - top) * (1 - hk), nFoot + nup * (nH * hk), sag: size * (hk > 0.9 ? 0.18 : 0.12),
                  radius: size * 0.022, segments: 6, CraftFinish(rope, gloss: 0.1))
        }
        // A lantern hanging under the top rope every other bay, swapping sides.
        if (i + (e > 0 ? 0 : 1)) % 2 == 0 {
          let mid = (top + nFoot + nup * (nH * 0.95)) * 0.5 - Self.worldUp * (size * 0.18)
          mesh.rod(mid, mid - Self.worldUp * (size * 0.1), r0: size * 0.008, r1: size * 0.008, sides: 4, caps: false,
                   CraftFinish(rope, gloss: 0.1))
          let lc = mid - Self.worldUp * (size * 0.24)
          mesh.sphere(lc, size * 0.12, axis: Self.worldUp, stretch: 1.25, rows: 5, sides: 8) { _ in
            CraftFinish(lamp, gloss: 0.4, glow: 0.9, skin: .translucent, amount: 0.6)
          }
          mesh.lathe(base: lc + Self.worldUp * (size * 0.13), axis: Self.worldUp,
                     profile: [(size * 0.06, 0), (size * 0.06, size * 0.03), (0, size * 0.045)], sides: 6) { _ in
            CraftFinish(Self.tone(bark, v: 0.6), gloss: 0.2)
          }
        }
      }
      // Every third pair, struts down to the trees below.
      if i % 3 == 0 {
        for e: Float in [1, -1] {
          let foot = smp.p + across(smp) * (e * W(smp) * 0.4) - up * (size * 0.08)
          let low = foot - Self.worldUp * (size * 1.6 * rise) + across(smp) * (e * size * 0.5)
          mesh.rod(foot, low, r0: size * 0.05, r1: size * 0.065, sides: 6, CraftFinish(Self.tone(bark, v: 0.85), gloss: 0.1))
        }
      }
    }
    // Round platforms round a trunk now and then, with a leafy crown above.
    for (i, s) in stations(every: size * 5.5, offset: size * 2.8) {
      let smp = path.at(s)
      let g = growth(s, reach: size * 3, floor: 0)
      guard g > 0.3 else { continue }
      let e: Float = i % 2 == 0 ? 1 : -1
      let side = CraftPath.perpendicular(across(smp) * e, to: Self.worldUp) ?? madeFrame(smp).side
      let R = size * 0.9
      let c = smp.p + side * (W(smp) * 0.5 + R * 0.75) - Self.worldUp * (size * 0.02)
      let corners = (0 ..< 8).map { k -> Vec3 in
        let a = Float(k) / 8 * 2 * .pi + 0.39
        return c + Vec3(cos(a), 0, sin(a)) * R
      }
      madeSlab(corners, top: c.y + size * 0.025, bottom: c.y - size * 0.05, CraftFinish(vary(ink, i, val: 0.1), gloss: 0.15),
               sides: CraftFinish(Self.tone(ink, v: 0.75), gloss: 0.1))
      // A trunk through the middle.
      let trunkR = size * 0.32
      let pts = [c - Self.worldUp * (size * 3.2), c - Self.worldUp * (size * 1.2), c, c + Self.worldUp * (size * 1.6 * g),
                 c + Self.worldUp * (size * 2.6 * g) + side * (size * 0.2)]
      mesh.tube(pts, radii: [trunkR * 1.25, trunkR, trunkR * 0.9, trunkR * 0.75, trunkR * 0.45], sides: 10, caps: true) { k, a in
        CraftFinish(Self.tone(bark, v: 0.85 + 0.2 * sin(a * 6.28 * 5 + Float(k))), gloss: 0.08)
      }
      // A crown of leaf clumps.
      let crown = c + Self.worldUp * (size * 2.8 * g)
      for k in 0 ..< 5 {
        let a = Float(k) / 5 * 2 * .pi + r(i, k)
        let off = Vec3(cos(a), 0.3 * rs(i, 10 + k), sin(a)) * (size * 0.75)
        mesh.sphere(crown + off * g, size * (0.6 + 0.2 * r(i, 20 + k)) * g, rows: 5, sides: 8) { d in
          CraftFinish(Self.tone(leafC, dh: 0.02 * self.rs(i, 30 + k), v: 0.75 + 0.35 * max(0, d.y)), gloss: 0.1, skin: .velvet, amount: 0.7)
        }
      }
      // A lantern post at the platform's outer edge.
      let lp = c + side * (R * 0.8)
      mesh.rod(lp, lp + Self.worldUp * (size * 0.7), r0: size * 0.04, r1: size * 0.035, sides: 6, CraftFinish(bark, gloss: 0.1))
      mesh.sphere(lp + Self.worldUp * (size * 0.82), size * 0.1, axis: Self.worldUp, stretch: 1.2, rows: 5, sides: 8) { _ in
        CraftFinish(lamp, gloss: 0.4, glow: 0.9 * g, skin: .translucent, amount: 0.6)
      }
    }
  }
}
