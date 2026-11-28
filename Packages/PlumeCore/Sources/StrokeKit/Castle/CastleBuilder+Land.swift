// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// Castle pieces that shape the land: the palisade, the cobbled road, the river, the cliff and the field.

import simd
import PlumeMath

extension CastleBuilder {
  /// A horizontal unit heading at each point of `pts` (from its neighbours).
  static func headings(_ pts: [Vec3]) -> [Vec3] {
    pts.indices.map { i in CastleMesh.horizontal(pts[min(i + 1, pts.count - 1)] - pts[max(i - 1, 0)]) }
  }

  /// Seeded noise that varies smoothly along an index (the average of neighbouring `stable` values), 0...1.
  func smoothNoise(_ kind: Int32, _ i: Int, width: Int = 2) -> Float {
    var sum: Float = 0
    for k in -width ... width { sum += stable(kind, i + k + 1000) }
    let n = Float(2 * width + 1)
    // Averages crowd the middle: stretch back out to about 0...1.
    return max(0, min(1, 0.5 + (sum / n - 0.5) * sqrt(n)))
  }

  /// A quad as two triangles, each facing `outward`: strips that bend round corners can twist out of plane.
  mutating func strip(_ a: Vec3, _ b: Vec3, _ c: Vec3, _ d: Vec3, _ color: SIMD3<Float>, outward: Vec3) {
    mesh.face([a, b, c], color, outward: outward, jitter: 0)
    mesh.face([a, c, d], color, outward: outward, jitter: 0)
  }

  // MARK: Palisade

  /// Sharpened logs along the stroke, bound by two rails on the inside.
  mutating func palisade() {
    guard path.groundLength > 0.5 * u else { return }
    let pts = path.resampled(spacing: 0.44 * u)
    let dirs = Self.headings(pts)
    let up = CastleMesh.up
    for (i, p) in pts.enumerated() {
      let h = u * (2.3 + 0.7 * stable(140, i))
      let r = 0.23 * u * (0.9 + 0.25 * stable(141, i))
      let spin = stable(142, i) * .pi
      let wood = main * (0.86 + 0.22 * stable(143, i))
      let lean = CastleMesh.right(of: dirs[i]) * ((stable(144, i) - 0.5) * 0.12 * u)
      mesh.prism(base: p - up * (0.2 * u), r0: r, r1: r * 0.94, height: h, sides: 6, phase: spin, wood, topCap: false)
      mesh.cylinder(p + up * (h - 0.2 * u), p + up * (h + 0.45 * u) + lean, r0: r * 0.94, r1: 0, sides: 6, phase: spin,
                    wood * 1.25, caps: false)
      if mesh.isFull { return }
    }
    let runs = path.straightened(spacing: 0.4 * u, tolerance: 0.3 * u)
    for (a, b) in zip(runs, runs.dropFirst()) {
      let s = CastleMesh.right(of: CastleMesh.horizontal(b - a))
      for y: Float in [0.6, 1.75] {
        beam(a + up * (y * u) - s * (0.28 * u), b + up * (y * u) - s * (0.28 * u), width: 0.14 * u, depth: 0.16 * u,
             side: up, Tone.darkWood)
      }
    }
  }

  // MARK: Road

  /// A cobbled road along the stroke: rows of stones in the brush colour between kerbs, on a dirt bed.
  mutating func road() {
    guard path.groundLength > 0.5 * u else { return }
    let up = CastleMesh.up
    let W: Float = 2.5 * u
    let row: Float = 0.5 * u
    let pts = path.resampled(spacing: row)
    let dirs = Self.headings(pts)
    // The bed under the stones, as quads between neighbouring rows so curves stay closed.
    for i in 0 ..< pts.count - 1 {
      let a = pts[i], b = pts[i + 1]
      let sa = CastleMesh.right(of: dirs[i]) * (W / 2 + 0.3 * u), sb = CastleMesh.right(of: dirs[i + 1]) * (W / 2 + 0.3 * u)
      strip(a - sa, b - sb, b + sb, a + sa, Tone.dirt * 0.72, outward: up)
      for side: Float in [-1, 1] {
        let ea = a + sa * side, eb = b + sb * side
        strip(ea - up * (0.12 * u), eb - up * (0.12 * u), eb, ea, Tone.dirt * 0.6, outward: sa * side)
      }
    }
    for (i, p) in pts.enumerated() {
      let d = dirs[i]
      let s = CastleMesh.right(of: d)
      var x = -W / 2 + (i % 2 == 0 ? 0 : 0.27 * u)
      var k = 0
      while x < W / 2 - 0.15 * u {
        let w = min(0.5 * u + 0.12 * u * stable(150, i * 16 + k), W / 2 - x)
        // Stones vary in shade, and one in four is warmer, so the road reads as laid by hand.
        let shade = 0.66 + 0.26 * stable(151, i * 16 + k)
        let warm = stable(154, i * 16 + k) < 0.25 ? Tone.dirt * 0.3 + main * 0.7 : main
        let h = 0.06 * u + 0.08 * u * stable(152, i * 16 + k)
        mesh.block(base: p + s * (x + w / 2) - up * (0.05 * u), forward: d, width: w * 0.86, depth: row * 0.84,
                   height: h + 0.05 * u, warm * shade, topColor: warm * (shade + 0.06), jitter: 0)
        x += w
        k += 1
      }
      // Kerbs.
      for side: Float in [-1, 1] {
        mesh.block(base: p + s * (side * (W / 2 + 0.17 * u)) - up * (0.1 * u), forward: d, width: 0.28 * u,
                   depth: row * 0.94, height: 0.32 * u, trim * (0.9 + 0.15 * stable(153, i * 2 + (side > 0 ? 1 : 0))))
      }
      if mesh.isFull { return }
    }
  }

  // MARK: River

  /// A river along the stroke: water in the brush colour between dirt banks topped with grass, with ripples,
  /// stones, reeds and lily pads.
  mutating func river() {
    guard path.groundLength > 1 * u else { return }
    let up = CastleMesh.up
    let pts = path.resampled(spacing: 0.6 * u)
    let dirs = Self.headings(pts)
    let grass = SIMD3<Float>(0.45, 0.66, 0.32)
    let water: Float = 0.1 * u, bank: Float = 0.38 * u
    let n = pts.count
    let half: [Float] = (0 ..< n).map { i in u * (1.25 + 0.55 * smoothNoise(160, i, width: 3)) }
    func at(_ i: Int, _ x: Float, _ y: Float) -> Vec3 { pts[i] + CastleMesh.right(of: dirs[i]) * x + up * y }
    for i in 0 ..< n - 1 {
      let j = i + 1
      // Water, two triangles a strip, each a little different so the surface shimmers.
      let w0 = main * (0.92 + 0.12 * stable(161, i * 2)), w1 = main * (0.92 + 0.12 * stable(161, i * 2 + 1))
      mesh.face([at(i, -half[i], water), at(j, -half[j], water), at(j, half[j], water)], w0, outward: up, jitter: 0)
      mesh.face([at(i, -half[i], water), at(j, half[j], water), at(i, half[i], water)], w1, outward: up, jitter: 0)
      for side: Float in [-1, 1] {
        let out = CastleMesh.right(of: dirs[i]) * side
        // Riverbed wall up to the bank, then the grassy top.
        let a0 = at(i, side * half[i], 0), b0 = at(j, side * half[j], 0)
        let a1 = at(i, side * (half[i] + 0.35 * u), bank), b1 = at(j, side * (half[j] + 0.35 * u), bank)
        let a2 = at(i, side * (half[i] + 1.3 * u), bank * 0.75), b2 = at(j, side * (half[j] + 1.3 * u), bank * 0.75)
        let a3 = at(i, side * (half[i] + 1.5 * u), -0.05 * u), b3 = at(j, side * (half[j] + 1.5 * u), -0.05 * u)
        strip(a0, b0, b1, a1, Tone.dirt * (0.9 + 0.1 * stable(162, i)), outward: -out + up)
        strip(a1, b1, b2, a2, grass * (0.92 + 0.12 * stable(163, i * 2 + (side > 0 ? 1 : 0))), outward: up)
        strip(a2, b2, b3, a3, grass * 0.78, outward: out + up)
      }
      // Ripples: pale streaks lying on the water, running with the flow.
      if stable(164, i) < 0.45 {
        let x = (stable(165, i) - 0.5) * 1.4 * half[i]
        let c = at(i, x, water + 0.01 * u) + dirs[i] * (0.3 * u)
        let s = CastleMesh.right(of: dirs[i])
        let len = (0.5 + 0.6 * stable(166, i)) * u
        mesh.face([c - dirs[i] * len - s * (0.04 * u), c + dirs[i] * len - s * (0.04 * u), c + dirs[i] * len + s * (0.04 * u),
                   c - dirs[i] * len + s * (0.04 * u)], main * 1.45 + SIMD3(repeating: 0.12), outward: up, jitter: 0)
      }
      // Bank life: a stone, a clump of reeds or a lily pad.
      let r = stable(167, i)
      let side: Float = stable(168, i) < 0.5 ? -1 : 1
      if r < 0.16 {
        mesh.ball(center: at(i, side * (half[i] + 0.1 * u), bank * 0.6), radius: 0.3 * u, phase: r * 20, Tone.rock)
      } else if r < 0.3 {
        for k in 0 ..< 4 {
          let p = at(i, side * (half[i] - 0.15 * u + 0.12 * u * Float(k % 2)), water) + dirs[i] * (Float(k) * 0.12 * u)
          mesh.cylinder(p, p + up * (0.7 * u + 0.25 * u * stable(169, i * 4 + k)) + dirs[i] * (0.08 * u), r0: 0.04 * u,
                        r1: 0, sides: 3, grass * 0.8, caps: false)
        }
        let top = at(i, side * (half[i] - 0.1 * u), water + 0.75 * u)
        mesh.cylinder(top - up * (0.15 * u), top + up * (0.12 * u), r0: 0.06 * u, r1: 0.06 * u, sides: 4, Tone.darkWood)
      } else if r < 0.4 {
        let c = at(i, side * half[i] * 0.55, water + 0.015 * u)
        // A round pad with a notch cut out of it.
        let pad = CastleMesh.ring(c, 0.32 * u, 7, r * 9)
        for k in 0 ..< 5 { mesh.face([c, pad[k], pad[k + 1]], grass * 1.05, outward: up, jitter: 0) }
        if stable(170, i) < 0.5 {
          mesh.cone(base: c + up * (0.01 * u), radius: 0.1 * u, height: 0.12 * u, sides: 5, SIMD3(0.98, 0.75, 0.85))
        }
      }
      if mesh.isFull { return }
    }
  }

  // MARK: Cliff

  /// A ridge of faceted rock along the stroke, grassy on top, with boulders at its foot.
  mutating func cliff() {
    guard path.groundLength > 0.8 * u else { return }
    let up = CastleMesh.up
    let pts = path.resampled(spacing: 1.1 * u)
    let dirs = Self.headings(pts)
    for (i, p0) in pts.enumerated() {
      let s = CastleMesh.right(of: dirs[i])
      let p = p0 + s * ((stable(180, i) - 0.5) * 0.7 * u)
      let h = u * (1.6 + 3.2 * smoothNoise(181, i))
      let r0 = u * (1.25 + 0.35 * stable(182, i))
      let n = stable(183, i) < 0.5 ? 5 : 6
      let ph = stable(184, i) * 2 * .pi
      let rock = Tone.rock * (0.88 + 0.22 * stable(185, i))
      // Two stacked tiers that lean and shrink, so the face reads as strata.
      let mid = p + up * (h * 0.55) + s * ((stable(186, i) - 0.5) * 0.3 * u)
      mesh.prism(base: p - up * (0.25 * u), r0: r0, r1: r0 * 0.9, height: h * 0.55 + 0.25 * u, sides: n, phase: ph, rock,
                 topCap: false, jitter: 0.1)
      mesh.prism(base: mid, r0: r0 * 0.92, r1: r0 * 0.66, height: h * 0.45, sides: n, phase: ph + 0.4, rock * 1.08,
                 topCap: false, jitter: 0.1)
      // A darker band where the tiers meet.
      mesh.prism(base: mid - up * (0.1 * u), r0: r0 * 0.93, r1: r0 * 0.93, height: 0.12 * u, sides: n, phase: ph + 0.2,
                 rock * 0.75, topCap: false, jitter: 0)
      let top = mid + up * (h * 0.45)
      mesh.prism(base: top - up * (0.05 * u), r0: r0 * 0.74, r1: r0 * 0.6, height: 0.3 * u, sides: n, phase: ph + 0.4,
                 main * (0.9 + 0.18 * stable(187, i)), jitter: 0.06)
      if stable(188, i) < 0.3 {
        let t = top + up * (0.2 * u) + s * ((stable(189, i) - 0.5) * 0.5 * r0)
        mesh.prism(base: t, r0: 0.1 * u, r1: 0.08 * u, height: 0.5 * u, sides: 4, Tone.wood)
        mesh.cone(base: t + up * (0.35 * u), radius: 0.55 * u, height: 1.2 * u, sides: 6, phase: ph, main * 0.82, jitter: 0.08)
      }
      for k in 0 ..< 2 where stable(190, i * 2 + k) < 0.55 {
        let side: Float = k == 0 ? -1 : 1
        let b = p + s * (side * (r0 + 0.25 * u)) + dirs[i] * ((stable(191, i * 2 + k) - 0.5) * u)
        mesh.ball(center: b + up * (0.15 * u), radius: (0.25 + 0.25 * stable(192, i * 2 + k)) * u, phase: ph,
                  Tone.rock * 0.95)
      }
      if mesh.isFull { return }
    }
  }

  // MARK: Field

  /// A ploughed field filling the stroke's loop: furrows with rows of crops in the brush colour, and sometimes a
  /// scarecrow.
  mutating func field() {
    guard path.groundLength > 2 * u else { return }
    var poly = path.straightened(spacing: 0.5 * u, tolerance: 0.25 * u)
    if poly.count > 3, simd_length(CastlePath.flat(poly[poly.count - 1] - poly[0])) < 1.2 * u { poly.removeLast() }
    guard poly.count >= 3 else { return }
    let up = CastleMesh.up
    let y0 = path.first.y
    let soil: Float = 0.14 * u
    let flat = poly.map { Vec3($0.x, y0, $0.z) }
    // The soil: a slab in the outline's shape.
    for (a, b, c) in Self.triangulate(flat) {
      mesh.face([flat[a], flat[b], flat[c]].map { $0 + up * soil }, Tone.dirt * 0.85, outward: up, jitter: 0.03)
    }
    for i in flat.indices {
      let a = flat[i], b = flat[(i + 1) % flat.count]
      let centre = flat.reduce(.zero, +) / Float(flat.count)
      mesh.face([a - up * (0.05 * u), b - up * (0.05 * u), b + up * soil, a + up * soil], Tone.dirt * 0.62,
                outward: CastlePath.flat((a + b) / 2 - centre), jitter: 0)
    }
    // Rows run along the outline's longest edge.
    var along = Vec3(1, 0, 0)
    var longest: Float = 0
    for i in flat.indices {
      let e = CastlePath.flat(flat[(i + 1) % flat.count] - flat[i])
      if simd_length(e) > longest { longest = simd_length(e); along = simd_normalize(e) }
    }
    let across = CastleMesh.right(of: along)
    let vs = flat.map { simd_dot($0, across) }
    guard let vMin = vs.min(), let vMax = vs.max() else { return }
    let crop = stable(200, 0)
    var row = 0
    var v = vMin + 0.45 * u
    while v < vMax - 0.3 * u {
      // Where this row crosses the outline: pairs of entry and exit distances along the row.
      var xs: [Float] = []
      for i in flat.indices {
        let a = flat[i], b = flat[(i + 1) % flat.count]
        let va = simd_dot(a, across), vb = simd_dot(b, across)
        guard (va <= v) != (vb <= v) else { continue }
        let t = (v - va) / (vb - va)
        xs.append(simd_dot(a + (b - a) * t, along))
      }
      xs.sort()
      var k = 0
      while k + 1 < xs.count {
        let x0 = xs[k] + 0.3 * u, x1 = xs[k + 1] - 0.3 * u
        k += 2
        guard x1 > x0 else { continue }
        func point(_ x: Float) -> Vec3 { Vec3(0, y0, 0) + along * x + across * v - up * simd_dot(along * x + across * v, up) }
        let a = point(x0), b = point(x1)
        // The furrow ridge.
        slab(a, b, halfWidth: 0.2 * u, bottom: soil, top: soil + 0.1 * u, Tone.dirt * 0.7, topColor: Tone.dirt * 0.62, jitter: 0)
        var x = x0 + 0.2 * u
        var c = 0
        while x < x1 - 0.1 * u {
          let p = point(x) + up * (soil + 0.1 * u)
          let g = main * (0.82 + 0.3 * stable(201, row * 512 + c))
          let h = u * (0.45 + 0.3 * stable(202, row * 512 + c))
          if crop < 0.4 {
            // Wheat: slim golden-tipped spikes.
            mesh.cone(base: p, radius: 0.13 * u, height: h * 1.4, sides: 4, phase: Float(c), g, bottomCap: false)
          } else if crop < 0.75 {
            // Cabbages: round heads.
            mesh.ball(center: p + up * (0.12 * u), radius: 0.2 * u, phase: Float(c), g)
          } else {
            // Corn: a stalk with leaves.
            mesh.prism(base: p, r0: 0.05 * u, r1: 0.04 * u, height: h * 2, sides: 4, phase: Float(c), g * 0.9)
            mesh.cone(base: p + up * (h * 0.9), radius: 0.22 * u, height: h * 1.3, sides: 3, phase: Float(c), g,
                      bottomCap: false)
          }
          x += 0.45 * u
          c += 1
          if mesh.isFull { return }
        }
      }
      v += 0.75 * u
      row += 1
    }
    // A scarecrow near the middle of big fields.
    let centre = flat.reduce(.zero, +) / Float(flat.count)
    if stable(203, 0) < 0.6, vMax - vMin > 5 * u {
      let p = centre + up * soil
      beam(p, p + up * (2.4 * u), width: 0.1 * u, depth: 0.1 * u, side: along, Tone.wood)
      beam(p + up * (1.7 * u) - along * (0.8 * u), p + up * (1.7 * u) + along * (0.8 * u), width: 0.09 * u,
           depth: 0.09 * u, side: up, Tone.wood)
      mesh.block(base: p + up * (1.1 * u), forward: across, width: 0.7 * u, depth: 0.35 * u, height: 0.75 * u,
                 pick(Tone.flags, stable(204, 0)) * 0.8)
      mesh.ball(center: p + up * (2.15 * u), radius: 0.24 * u, Tone.plaster * 0.9)
      mesh.cone(base: p + up * (2.3 * u), radius: 0.45 * u, height: 0.35 * u, sides: 6, Tone.gold * 0.85)
    }
  }
}
