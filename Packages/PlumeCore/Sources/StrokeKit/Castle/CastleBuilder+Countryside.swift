// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// Castle pieces: knights, banners, floating islands and trees.

import simd
import PlumeMath

extension CastleBuilder {
  /// Positions along the stroke every `step`, the first half a step in; a tap gives one at the tap.
  func stationsAlong(step: Float, jitter: Float, kind: Int32) -> [(p: Vec3, dir: Vec3)] {
    guard path.groundLength > 0.3 * u else { return [(path.first, facing)] }
    let pts = path.resampled(spacing: 0.4 * u)
    var out = CastlePath.stations(along: pts, step: step, start: step * 0.5)
    for i in out.indices {
      let s = CastleMesh.right(of: out[i].dir)
      out[i].p += s * ((stable(kind, i) - 0.5) * 2 * jitter)
    }
    return out.isEmpty ? [(path.first, CastleMesh.horizontal(path.last - path.first))] : out
  }

  /// A file of knights along the stroke, facing out to its right, shields and tabards in the brush colour.
  mutating func knights() {
    for (i, st) in stationsAlong(step: 1.5 * u, jitter: 0.08 * u, kind: 30).enumerated() {
      knight(at: st.p, facing: CastleMesh.right(of: st.dir), index: i)
      if mesh.isFull { break }
    }
  }

  /// A chunky toy knight about two modules tall standing on `p`.
  mutating func knight(at p: Vec3, facing f: Vec3, index i: Int) {
    let up = CastleMesh.up
    let r = CastleMesh.right(of: f)
    let k = u * (0.92 + 0.16 * stable(31, i))
    let armour = Tone.steel * (0.95 + 0.1 * stable(32, i))
    // Legs, boots, body, tabard, belt.
    for x: Float in [-0.17, 0.17] {
      mesh.block(base: p + r * (x * k), forward: f, width: 0.24 * k, depth: 0.3 * k, height: 0.18 * k, Tone.darkSteel)
      mesh.block(base: p + r * (x * k) + up * (0.18 * k), forward: f, width: 0.21 * k, depth: 0.24 * k, height: 0.55 * k,
                 armour)
    }
    let hips = p + up * (0.7 * k)
    mesh.block(base: hips, forward: f, width: 0.66 * k, depth: 0.42 * k, height: 0.72 * k, armour)
    mesh.block(base: hips - up * (0.12 * k), forward: f, width: 0.56 * k, depth: 0.46 * k, height: 0.82 * k, main,
               topColor: main * 0.85)
    mesh.block(base: hips + up * (0.18 * k), forward: f, width: 0.6 * k, depth: 0.5 * k, height: 0.1 * k, Tone.darkWood,
               jitter: 0)
    // A gold cross on the tabard.
    let chest = hips + f * (0.235 * k) + up * (0.42 * k)
    mesh.block(base: chest - up * (0.15 * k), forward: f, width: 0.07 * k, depth: 0.02 * k, height: 0.32 * k, Tone.gold, jitter: 0)
    mesh.block(base: chest + up * (0.03 * k), forward: f, width: 0.26 * k, depth: 0.02 * k, height: 0.07 * k, Tone.gold, jitter: 0)
    // Pauldrons and arms.
    let shoulder = hips + up * (0.66 * k)
    for x: Float in [-1, 1] {
      mesh.block(base: shoulder + r * (x * 0.41 * k) - up * (0.06 * k), forward: f, width: 0.24 * k, depth: 0.36 * k,
                 height: 0.16 * k, armour * 1.05)
      mesh.block(base: shoulder + r * (x * 0.41 * k) - up * (0.6 * k), forward: f, width: 0.17 * k, depth: 0.2 * k,
                 height: 0.56 * k, armour * 0.95)
    }
    // Great helm with a visor slit and a plume.
    let neck = shoulder + up * (0.06 * k)
    mesh.prism(base: neck, r0: 0.24 * k, r1: 0.22 * k, height: 0.42 * k, sides: 8, phase: atan2(f.z, f.x) + .pi / 8,
               armour * 1.08, capColor: armour)
    mesh.block(base: neck + up * (0.24 * k) + f * (0.22 * k), forward: f, width: 0.34 * k, depth: 0.04 * k,
               height: 0.05 * k, Tone.window, jitter: 0)
    let crest = neck + up * (0.42 * k)
    if stable(33, i) < 0.6 {
      mesh.cone(base: crest, radius: 0.1 * k, height: 0.42 * k, sides: 5, main * 1.1)
    } else {
      mesh.block(base: crest, forward: f, width: 0.06 * k, depth: 0.42 * k, height: 0.2 * k, main * 1.1)
    }
    // Shield on the left arm: a kite in the brush colour with a gold boss.
    let sc = shoulder - r * (0.58 * k) - up * (0.45 * k) + f * (0.08 * k)
    let shield = [sc + up * (0.32 * k) - f * (0.2 * k), sc + up * (0.32 * k) + f * (0.2 * k),
                  sc + f * (0.2 * k), sc - up * (0.38 * k), sc - f * (0.2 * k)]
    mesh.face(shield, main * 0.95, outward: -r, jitter: 0)
    mesh.face(shield.map { $0 + r * (0.05 * k) }, Tone.wood, outward: r, jitter: 0)
    for e in 0 ..< shield.count {
      let a = shield[e], b = shield[(e + 1) % shield.count]
      mesh.face([a, b, b + r * (0.05 * k), a + r * (0.05 * k)], Tone.gold * 0.85, outward: (a + b) / 2 - sc, jitter: 0)
    }
    mesh.block(base: sc - r * (0.03 * k) - up * (0.04 * k), forward: f, width: 0.02 * k, depth: 0.09 * k, height: 0.09 * k,
               Tone.gold, jitter: 0)
    // Weapon in the right hand: a spear with a pennon, or a raised sword.
    let hand = shoulder + r * (0.41 * k) - up * (0.6 * k) + f * (0.08 * k)
    if stable(34, i) < 0.55 {
      let foot = hand - up * (0.62 * k), tip = hand + up * (1.7 * k)
      beam(foot, tip, width: 0.06 * k, depth: 0.06 * k, side: r, Tone.wood)
      mesh.cone(base: tip, radius: 0.07 * k, height: 0.26 * k, sides: 4, Tone.steel * 1.1, bottomCap: true)
      mesh.doubleFace([tip - up * (0.02 * k), tip - up * (0.26 * k), tip - up * (0.12 * k) + f * (0.4 * k)], main * 1.05)
    } else {
      let blade0 = hand + up * (0.08 * k), blade1 = hand + up * (0.9 * k) + f * (0.25 * k)
      beam(hand - up * (0.12 * k), blade0, width: 0.06 * k, depth: 0.06 * k, side: r, Tone.darkWood)
      beam(blade0 - r * (0.13 * k), blade0 + r * (0.13 * k), width: 0.05 * k, depth: 0.05 * k, side: f, Tone.gold)
      beam(blade0, blade1, width: 0.09 * k, depth: 0.025 * k, side: r, Tone.steel * 1.15)
    }
  }

  /// A pole drawn upwards with a flag (or a hanging banner) in the brush colour.
  mutating func banner() {
    let rise = path.maxY - path.minY
    guard rise > 0.6 * u || path.groundLength > 0.6 * u else { return }
    let up = CastleMesh.up
    let H = max(rise, 2.5 * u)
    let b = Vec3(path.first.x, path.minY, path.first.z)
    let r = CastleMesh.right(of: facing)
    mesh.prism(base: b - up * (0.1 * u), r0: 0.3 * u, r1: 0.22 * u, height: 0.3 * u, sides: 6, Tone.stone * 0.8)
    mesh.prism(base: b, r0: 0.07 * u, r1: 0.06 * u, height: H, sides: 6, Tone.darkWood)
    let top = b + up * H
    mesh.cone(base: top, radius: 0.13 * u, height: 0.13 * u, sides: 4, Tone.gold)
    mesh.cone(base: top, radius: 0.13 * u, height: 0.3 * u, sides: 4, Tone.gold, bottomCap: false)
    let fw = max(1.6 * u, H * 0.42), fh = fw * 0.62
    let cols = 7
    let phase = stable(40, 0) * 6
    if stable(41, 0) < 0.6 {
      // A swallow-tailed flag waving out from the pole.
      var grid: [[Vec3]] = []
      for c in 0 ... cols {
        let t = Float(c) / Float(cols)
        let wave = sin(phase + t * 4.2) * 0.12 * fw * t
        let x = top - up * (0.15 * u) + r * (t * fw) + facing * wave
        let notch: Float = c == cols ? 0.22 : 0
        grid.append([x, x - up * (fh * 0.5) - r * (notch * fw), x - up * fh])
      }
      for c in 0 ..< cols {
        for row in 0 ..< 2 {
          let shade: Float = row == 0 ? 1 : 0.94
          mesh.doubleFace([grid[c][row], grid[c + 1][row], grid[c + 1][row + 1], grid[c][row + 1]], main * shade)
        }
      }
      // A stripe of gold along the hoist.
      mesh.doubleFace([grid[0][0], grid[1][0], grid[1][2], grid[0][2]], Tone.gold)
    } else {
      // A banner hanging from a crossbar, ending in a point.
      let bar = top - up * (0.25 * u)
      beam(bar - r * (fw * 0.36), bar + r * (fw * 0.36), width: 0.08 * u, depth: 0.08 * u, side: up, Tone.darkWood)
      let len = H * 0.42
      let rows = 6
      var prev: [Vec3] = []
      for row in 0 ... rows {
        let t = Float(row) / Float(rows)
        let sway = facing * (sin(phase + t * 3) * 0.06 * len * t)
        let y = bar - up * (t * len) + sway + facing * (0.06 * u)
        let half = fw * 0.3
        let line = row == rows ? [y - up * (0.25 * len) ] : [y - r * half, y + r * half]
        if !prev.isEmpty {
          let quad = line.count == 1 ? [prev[0], prev[1], line[0]] : [prev[0], prev[1], line[1], line[0]]
          mesh.doubleFace(quad, main * (row % 2 == 0 ? 1 : 0.93))
        }
        prev = line
      }
    }
  }

  // MARK: Island

  /// Ear-clipping triangulation of a simple polygon on the ground plane; indices into `poly`.
  static func triangulate(_ poly: [Vec3]) -> [(Int, Int, Int)] {
    var idx = Array(poly.indices)
    var area: Float = 0
    for i in idx { let a = poly[i], b = poly[(i + 1) % poly.count]; area += a.x * b.z - b.x * a.z }
    let sign: Float = area >= 0 ? 1 : -1
    func cross(_ a: Vec3, _ b: Vec3, _ c: Vec3) -> Float { (b.x - a.x) * (c.z - a.z) - (b.z - a.z) * (c.x - a.x) }
    func inside(_ p: Vec3, _ a: Vec3, _ b: Vec3, _ c: Vec3) -> Bool {
      let d1 = cross(a, b, p) * sign, d2 = cross(b, c, p) * sign, d3 = cross(c, a, p) * sign
      return d1 > 0 && d2 > 0 && d3 > 0
    }
    var out: [(Int, Int, Int)] = []
    var guardCount = 0
    while idx.count > 3 && guardCount < 10_000 {
      guardCount += 1
      var clipped = false
      for k in idx.indices {
        let i0 = idx[(k + idx.count - 1) % idx.count], i1 = idx[k], i2 = idx[(k + 1) % idx.count]
        let a = poly[i0], b = poly[i1], c = poly[i2]
        guard cross(a, b, c) * sign > 1e-9 else { continue }
        if idx.contains(where: { $0 != i0 && $0 != i1 && $0 != i2 && inside(poly[$0], a, b, c) }) { continue }
        out.append((i0, i1, i2))
        idx.remove(at: k)
        clipped = true
        break
      }
      if !clipped { break }
    }
    if idx.count == 3 { out.append((idx[0], idx[1], idx[2])) }
    else if idx.count > 3 { for k in 1 ..< idx.count - 1 { out.append((idx[0], idx[k], idx[k + 1])) } }
    return out
  }

  /// Whether ground point `p` lies inside polygon `poly`, at least `margin` from its outline's points.
  static func contains(_ poly: [Vec3], _ p: Vec3, margin: Float = 0) -> Bool {
    var inside = false
    var j = poly.count - 1
    for i in poly.indices {
      let a = poly[i], b = poly[j]
      if (a.z > p.z) != (b.z > p.z), p.x < (b.x - a.x) * (p.z - a.z) / (b.z - a.z) + a.x { inside.toggle() }
      j = i
    }
    return inside && poly.allSatisfy { simd_length(CastlePath.flat($0 - p)) > margin }
  }

  /// A floating island: the stroke's loop becomes a grassy plateau in the brush colour over a faceted rock cone.
  mutating func island() {
    guard path.groundLength > 2 * u else { return }
    var poly = path.straightened(spacing: 0.5 * u, tolerance: 0.25 * u)
    if poly.count > 3, simd_length(CastlePath.flat(poly[poly.count - 1] - poly[0])) < 1.2 * u { poly.removeLast() }
    guard poly.count >= 3 else { return }
    let up = CastleMesh.up
    let y0 = poly.map(\.y).reduce(0, +) / Float(poly.count)
    var centre = poly.reduce(.zero, +) / Float(poly.count)
    centre.y = y0
    let flatPoly = poly.map { Vec3($0.x, y0, $0.z) }
    let meanR = flatPoly.map { simd_length(CastlePath.flat($0 - centre)) }.reduce(0, +) / Float(poly.count)
    guard meanR > 0.5 * u else { return }
    // Grass top and its lip.
    for (a, b, c) in Self.triangulate(flatPoly) {
      // No per-face jitter: ear clipping leaves long slivers that would show as rays.
      mesh.face([flatPoly[a], flatPoly[b], flatPoly[c]], main, outward: up, jitter: 0)
    }
    func ring(_ scale: Float, _ dy: Float, _ kind: Int32, _ jitter: Float) -> [Vec3] {
      flatPoly.enumerated().map { i, p in
        let off = CastlePath.flat(p - centre)
        let j = 1 + (stable(kind, i) - 0.5) * 2 * jitter
        return centre + off * (scale * j) + up * (dy + (stable(kind + 1, i) - 0.5) * 0.3 * u)
      }
    }
    let lip = flatPoly.enumerated().map { i, p in p + CastleMesh.horizontal(p - centre) * (0.1 * u) - up * (0.4 * u) }
    let depth = min(max(meanR * 1.3, 3 * u), 14 * u)
    let rings: [[Vec3]] = [flatPoly, lip, ring(1.0, -1.2 * u, 50, 0.05), ring(0.86, -depth * 0.35, 52, 0.1),
                           ring(0.55, -depth * 0.7, 54, 0.12)]
    let tones: [SIMD3<Float>] = [main * 0.82, Tone.dirt, Tone.rock, Tone.rock * 0.9]
    let n = flatPoly.count
    for level in 0 ..< rings.count - 1 {
      let a = rings[level], b = rings[level + 1]
      for i in 0 ..< n {
        let j = (i + 1) % n
        let mid = (a[i] + a[j] + b[i] + b[j]) / 4
        let out = CastlePath.flat(mid - centre)
        mesh.face([a[i], a[j], b[j]], tones[level], outward: out, jitter: 0.08)
        mesh.face([a[i], b[j], b[i]], tones[level], outward: out, jitter: 0.08)
      }
    }
    let apex = centre - up * depth
    let last = rings[rings.count - 1]
    for i in 0 ..< n {
      let j = (i + 1) % n
      mesh.face([last[i], last[j], apex], Tone.rock * 0.8, outward: CastlePath.flat((last[i] + last[j]) / 2 - centre) - up,
                jitter: 0.1)
    }
    // Meadow patches a shade lighter or darker, and clusters of flowers, so the grass is not one flat colour.
    let patches = min(28, Int(meanR * meanR / (5 * u * u)))
    let flowers: [SIMD3<Float>] = [SIMD3(0.98, 0.97, 0.92), SIMD3(0.98, 0.85, 0.3), SIMD3(0.95, 0.6, 0.75),
                                   SIMD3(0.7, 0.65, 0.95)]
    for k in 0 ..< patches {
      let ang = stable(70, k) * 2 * .pi, rad = sqrt(stable(71, k)) * meanR * 0.85
      let c = centre + Vec3(cos(ang), 0, sin(ang)) * rad + up * (0.02 * u)
      let size = u * (1.0 + 1.8 * stable(72, k))
      guard Self.contains(flatPoly, c, margin: size) else { continue }
      let blob = (0 ..< 7).map { i -> Vec3 in
        let a = ang + 2 * Float.pi * Float(i) / 7
        return c + Vec3(cos(a), 0, sin(a)) * (size * (0.7 + 0.5 * stable(73, k * 8 + i)))
      }
      for i in 0 ..< 7 {
        mesh.face([c, blob[i], blob[(i + 1) % 7]], main * (stable(74, k) < 0.5 ? 0.9 : 1.08), outward: up, jitter: 0)
      }
      if stable(75, k) < 0.45 {
        let tint = pick(flowers, stable(76, k))
        for f in 0 ..< 5 {
          let a = stable(77, k * 8 + f) * 2 * .pi, r = sqrt(stable(78, k * 8 + f)) * size * 0.7
          mesh.cone(base: c + Vec3(cos(a), 0, sin(a)) * r, radius: 0.09 * u, height: 0.14 * u, sides: 4, phase: a, tint,
                    bottomCap: false, jitter: 0)
        }
      }
    }
    // A few boulders and tufts on the grass.
    let count = min(12, Int(meanR / u))
    for k in 0 ..< count {
      let ang = stable(56, k) * 2 * .pi, rad = sqrt(stable(57, k)) * meanR * 0.6
      let p = centre + Vec3(cos(ang), 0, sin(ang)) * rad
      if stable(58, k) < 0.5 {
        mesh.prism(base: p - up * (0.05 * u), r0: 0.3 * u, r1: 0.16 * u, height: 0.3 * u, sides: 5, phase: ang,
                   Tone.rock * 1.1)
      } else {
        mesh.cone(base: p, radius: 0.18 * u, height: 0.4 * u, sides: 4, phase: ang, main * 0.9, bottomCap: false)
      }
    }
  }

  // MARK: Trees

  /// Low-poly trees along the stroke (round, pine or cypress), crowns in the brush colour.
  mutating func trees() {
    for (i, st) in stationsAlong(step: 2.2 * u, jitter: 0.6 * u, kind: 60).enumerated() {
      tree(at: st.p, index: i)
      if mesh.isFull { break }
    }
  }

  mutating func tree(at p: Vec3, index i: Int) {
    let up = CastleMesh.up
    let h = u * (2.4 + 1.6 * stable(61, i))
    let leaf = main * (0.82 + 0.3 * stable(62, i))
    let spin = stable(63, i) * 2 * .pi
    let kind = stable(64, i)
    if kind < 0.22 {
      // Oak: a forked trunk carrying a cluster of leaf balls, broader than it is tall.
      let trunkTop = p + up * (h * 0.42)
      mesh.prism(base: p - up * (0.1 * u), r0: 0.26 * u, r1: 0.18 * u, height: h * 0.42 + 0.1 * u, sides: 6, phase: spin,
                 Tone.wood * 0.9)
      let R = h * 0.26
      for k in 0 ..< 4 {
        let a = spin + Float(k) * 2.1
        let off = k == 0 ? Vec3.zero : Vec3(cos(a), 0, sin(a)) * (R * 0.75)
        let c = trunkTop + off + up * (R * (k == 0 ? 1.0 : 0.55 + 0.3 * stable(65, i * 4 + k)))
        if k > 0 {
          mesh.cylinder(trunkTop, c - up * (R * 0.3), r0: 0.12 * u, r1: 0.07 * u, sides: 4, Tone.wood * 0.85, caps: false)
        }
        mesh.ball(center: c, radius: R * (k == 0 ? 1.0 : 0.78), sides: 7, phase: a,
                  leaf * (0.86 + 0.18 * stable(66, i * 4 + k)), jitter: 0.07)
      }
    } else if kind < 0.5 {
      // Round crown: three faceted tiers, each turned against the last.
      mesh.prism(base: p - up * (0.1 * u), r0: 0.2 * u, r1: 0.14 * u, height: h * 0.45, sides: 5, phase: spin, Tone.wood)
      let R = h * 0.33
      let c = p + up * (h * 0.38)
      mesh.prism(base: c, r0: R * 0.55, r1: R, height: R * 0.55, sides: 7, phase: spin, leaf * 0.9, topCap: false,
                 bottomCap: true, jitter: 0.08)
      mesh.prism(base: c + up * (R * 0.55), r0: R, r1: R * 0.8, height: R * 0.6, sides: 7, phase: spin, leaf,
                 topCap: false, jitter: 0.08)
      mesh.cone(base: c + up * (R * 1.15), radius: R * 0.8, height: R * 0.75, sides: 7, phase: spin, leaf * 1.08,
                bottomCap: false, jitter: 0.08)
    } else if kind < 0.85 {
      // Pine: stacked cones.
      mesh.prism(base: p - up * (0.1 * u), r0: 0.18 * u, r1: 0.14 * u, height: h * 0.25, sides: 5, phase: spin, Tone.wood)
      let tiers = 3
      for t in 0 ..< tiers {
        let f = Float(t) / Float(tiers)
        mesh.cone(base: p + up * (h * (0.18 + 0.24 * f)), radius: h * (0.32 - 0.08 * f), height: h * (0.42 - 0.06 * f),
                  sides: 6, phase: spin + Float(t) * 0.5, leaf * (0.8 + 0.1 * Float(t)), jitter: 0.07)
      }
    } else {
      // Cypress: a tall slim spindle.
      mesh.prism(base: p - up * (0.1 * u), r0: 0.15 * u, r1: 0.12 * u, height: h * 0.2, sides: 5, phase: spin, Tone.wood)
      let R = h * 0.17
      mesh.prism(base: p + up * (h * 0.15), r0: R * 0.6, r1: R, height: h * 0.3, sides: 6, phase: spin, leaf * 0.85,
                 topCap: false, bottomCap: true, jitter: 0.08)
      mesh.cone(base: p + up * (h * 0.45), radius: R, height: h * 0.85, sides: 6, phase: spin, leaf, bottomCap: false,
                jitter: 0.08)
    }
    // Undergrowth at some trunks: a bush or a pair of mushrooms.
    let under = stable(67, i)
    if under < 0.3 {
      let b = p + Vec3(cos(spin + 1), 0, sin(spin + 1)) * (0.45 * u)
      mesh.ball(center: b + up * (0.12 * u), radius: 0.3 * u, sides: 6, phase: spin, leaf * 0.75)
    } else if under < 0.42 {
      for k in 0 ..< 2 {
        let m = p + Vec3(cos(spin + Float(k) * 0.9 + 2), 0, sin(spin + Float(k) * 0.9 + 2)) * (0.4 * u)
        let mh = (0.16 + 0.08 * Float(k)) * u
        mesh.prism(base: m, r0: 0.04 * u, r1: 0.04 * u, height: mh, sides: 4, Tone.plaster)
        mesh.cone(base: m + up * mh, radius: 0.11 * u, height: 0.08 * u, sides: 6, SIMD3(0.82, 0.2, 0.16))
      }
    }
  }
}
