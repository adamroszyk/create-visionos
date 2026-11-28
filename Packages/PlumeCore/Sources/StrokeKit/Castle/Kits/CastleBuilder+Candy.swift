// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// Candy Land pieces: a gingerbread house, lollipop trees, a candy-cane fence, a cupcake tower, gumdrop hills, a
// chocolate river, an ice-cream tower and a peppermint path. The brush colour paints the main surface
// (gingerbread, candy, frosting, gumdrops, chocolate, the first scoop, the peppermint stripes); icing, wafer,
// licorice and the sprinkle colours come from `CandyTone`.

import simd
import PlumeMath

private enum CandyTone {
  static let icing = SIMD3<Float>(0.99, 0.97, 0.95)
  static let pink = SIMD3<Float>(0.99, 0.64, 0.76)
  static let mint = SIMD3<Float>(0.62, 0.93, 0.8)
  static let lemon = SIMD3<Float>(1.0, 0.9, 0.42)
  static let lilac = SIMD3<Float>(0.78, 0.66, 0.97)
  static let sky = SIMD3<Float>(0.56, 0.8, 0.99)
  static let red = SIMD3<Float>(0.93, 0.16, 0.24)
  static let orange = SIMD3<Float>(1.0, 0.58, 0.2)
  static let green = SIMD3<Float>(0.4, 0.82, 0.38)
  static let choc = SIMD3<Float>(0.38, 0.21, 0.12)
  static let darkChoc = SIMD3<Float>(0.24, 0.13, 0.08)
  static let cream = SIMD3<Float>(0.99, 0.93, 0.8)
  static let waffle = SIMD3<Float>(0.87, 0.62, 0.32)
  static let licorice = SIMD3<Float>(0.13, 0.09, 0.11)
  static let window = SIMD3<Float>(1.0, 0.84, 0.45)
  /// Sprinkles, gumdrops and candy buttons.
  static let bright: [SIMD3<Float>] = [red, orange, lemon, green, sky, lilac, pink]
  /// Frostings and ice-cream flavours: strawberry, mint, vanilla, chocolate, lemon, blueberry.
  static let flavours: [SIMD3<Float>] = [pink, mint, cream, choc * 1.4, lemon, lilac]
  /// Cupcake liners.
  static let liners: [SIMD3<Float>] = [sky, pink, lemon, mint, lilac]
}

extension CastleBuilder {
  static let candyBuilders: [String: KitBuild] = [
    "candyGingerbread": { $0.candyGingerbreads() },
    "candyLollipops": { $0.candyLollipops() },
    "candyCaneFence": { $0.candyCaneFence() },
    "candyCupcakes": { $0.candyCupcakeTower() },
    "candyGumdrops": { $0.candyGumdrops() },
    "candyChocolateRiver": { $0.candyChocolateRiver() },
    "candyIceCream": { $0.candyIceCreamTower() },
    "candyPeppermintPath": { $0.candyPeppermintPath() },
  ]

  // MARK: Shared parts

  /// A faceted ball or dome round `c`: latitude bands from `lat0` to `lat1` (radians, -pi/2 the bottom pole),
  /// heights scaled by `squash`. `stripe`, when given, paints alternate facets in a twist (hard-candy swirls).
  mutating func candyBall(_ c: Vec3, radius r: Float, squash: Float = 1, sides n: Int = 10, bands: Int = 4,
                          from lat0: Float = -.pi / 2, to lat1: Float = .pi / 2, phase: Float = 0,
                          _ color: SIMD3<Float>, stripe: SIMD3<Float>? = nil, jitter: Float = 0.05) {
    let up = CastleMesh.up
    func ring(_ lat: Float) -> [Vec3] {
      (0 ..< n).map { i in
        let a = phase + 2 * Float.pi * Float(i) / Float(n)
        return c + Vec3(cos(a) * r * cos(lat), r * sin(lat) * squash, sin(a) * r * cos(lat))
      }
    }
    var lo = ring(lat0)
    for k in 0 ..< bands {
      let lat = lat0 + (lat1 - lat0) * Float(k + 1) / Float(bands)
      let hi = ring(lat)
      let top = cos(lat) * r < 1e-4
      let bottom = cos(lat0 + (lat1 - lat0) * Float(k) / Float(bands)) * r < 1e-4
      for i in 0 ..< n {
        let j = (i + 1) % n
        let col = stripe != nil && (i + k) % 2 == 1 ? stripe! : color
        let quad: [Vec3] = top ? [lo[i], lo[j], hi[i]] : bottom ? [lo[i], hi[j], hi[i]] : [lo[i], lo[j], hi[j], hi[i]]
        let fc = quad.reduce(.zero, +) / Float(quad.count)
        mesh.face(quad, col, outward: fc - c, jitter: jitter)
      }
      lo = hi
    }
    if cos(lat0) * r > 1e-4 { mesh.face(ring(lat0), color * 0.85, outward: -up, jitter: 0) }
    if cos(lat1) * r > 1e-4 { mesh.face(ring(lat1), color, outward: up, jitter: 0) }
  }

  /// A swirled disc (a peppermint, a lollipop) centred on `c`, its faces along `axis`: pinwheel wedges in `a` and
  /// `b` that twist from the centre to the rim, both faces and the rim.
  mutating func candySwirl(_ c: Vec3, axis: Vec3, radius R: Float, thickness t: Float, _ a: SIMD3<Float>,
                           _ b: SIMD3<Float>, wedges n: Int = 12, twist: Float = 0.45, centre: SIMD3<Float>? = nil,
                           backFace: Bool = true) {
    let ax = simd_normalize(axis)
    let (e1, e2) = CastleMesh.basis(around: ax)
    func rim(_ k: Int, _ r: Float, _ turn: Float, _ side: Float) -> Vec3 {
      let ang = 2 * Float.pi * Float(k) / Float(n) + turn
      return c + (e1 * cos(ang) + e2 * sin(ang)) * r + ax * (side * t / 2)
    }
    for side: Float in backFace ? [-1, 1] : [1] {
      let o = ax * side
      let mid = c + o * (t / 2)
      for k in 0 ..< n {
        let col = k % 2 == 0 ? a : b
        let m0 = rim(k, R * 0.5, twist * side, side), m1 = rim(k + 1, R * 0.5, twist * side, side)
        let r0 = rim(k, R, 0, side), r1 = rim(k + 1, R, 0, side)
        mesh.face([mid, m0, m1], col, outward: o, jitter: 0)
        mesh.face([m0, r0, r1], col, outward: o, jitter: 0)
        mesh.face([m0, r1, m1], col, outward: o, jitter: 0)
      }
      if let centre {
        mesh.face((0 ..< n).map { rim($0, R * 0.17, 0, side) + o * (0.012 * R) }, centre, outward: o, jitter: 0)
      }
    }
    for k in 0 ..< n {
      let p0 = rim(k, R, 0, -1), p1 = rim(k + 1, R, 0, -1), q0 = rim(k, R, 0, 1), q1 = rim(k + 1, R, 0, 1)
      mesh.face([p0, p1, q1, q0], k % 2 == 0 ? a * 0.9 : b * 0.9, outward: (p0 + p1) / 2 - (c - ax * (t / 2)), jitter: 0)
    }
  }

  /// A ring donut lying flat on `c` (its middle), frosting on top with sprinkles.
  mutating func candyDonut(_ c: Vec3, radius R: Float, tube r: Float, icing: SIMD3<Float>, index i: Int) {
    let up = CastleMesh.up
    let seg = 12, sides = 6
    func pt(_ a: Int, _ b: Int) -> (Vec3, Vec3) {
      let t = 2 * Float.pi * Float(a) / Float(seg), v = 2 * Float.pi * Float(b) / Float(sides)
      let radial = Vec3(cos(t), 0, sin(t))
      let tc = c + radial * R
      return (tc + radial * (r * cos(v)) + up * (r * sin(v)), tc)
    }
    for a in 0 ..< seg {
      for b in 0 ..< sides {
        let (p00, c0) = pt(a, b), (p10, c1) = pt(a + 1, b)
        let p11 = pt(a + 1, b + 1).0, p01 = pt(a, b + 1).0
        let v = 2 * Float.pi * (Float(b) + 0.5) / Float(sides)
        let mid = (p00 + p10 + p11 + p01) / 4
        let col = sin(v) > -0.1 ? icing : CandyTone.waffle * 1.05
        strip(p00, p10, p11, p01, col, outward: mid - (c0 + c1) / 2)
      }
    }
    for k in 0 ..< 10 {
      let t = stable(400, i * 10 + k) * 2 * .pi
      let q = c + Vec3(cos(t), 0, sin(t)) * (R + (stable(401, i * 10 + k) - 0.5) * r) + up * (r * 0.95)
      mesh.block(base: q, forward: Vec3(cos(t * 3), 0, sin(t * 3)), width: 0.05 * r, depth: 0.3 * r, height: 0.07 * r,
                 pick(CandyTone.bright, stable(402, i * 10 + k)), jitter: 0)
    }
  }

  /// A gumdrop sitting on `p`: straight sugared sides under a round top, with sugar crystals.
  mutating func candyGumdrop(at p: Vec3, radius R: Float, _ color: SIMD3<Float>, index i: Int) {
    let up = CastleMesh.up
    let spin = stable(410, i) * 2
    mesh.prism(base: p - up * (0.08 * u), r0: R, r1: R * 0.97, height: R * 0.38 + 0.08 * u, sides: 12, phase: spin, color,
               topCap: false, jitter: 0.03)
    candyBall(p + up * (R * 0.38), radius: R * 0.97, squash: 0.95, sides: 12, bands: 4, from: 0, to: .pi / 2, phase: spin,
              color * 1.05, jitter: 0.04)
    let crystals = max(3, Int(R / (0.18 * u)))
    for k in 0 ..< crystals {
      let a = stable(411, i * 16 + k) * 2 * .pi, lat = stable(412, i * 16 + k) * 1.2
      let q = p + up * (R * 0.38) + Vec3(cos(a) * cos(lat), sin(lat) * 0.95, sin(a) * cos(lat)) * (R * 0.98)
      mesh.block(base: q - up * (0.03 * u), forward: Vec3(cos(a * 2), 0, sin(a * 2)), width: 0.07 * u, depth: 0.07 * u,
                 height: 0.07 * u, CandyTone.icing, jitter: 0)
    }
  }

  /// Hard-candy stripes up a straight shaft from `a` to `b`, alternating `c0` and `c1` every `pitch`.
  mutating func candyStripes(_ a: Vec3, _ b: Vec3, radius r: Float, pitch: Float, _ c0: SIMD3<Float>, _ c1: SIMD3<Float>,
                             start k0: Int = 0) -> Int {
    let len = simd_distance(a, b)
    let n = max(1, Int((len / pitch).rounded()))
    for k in 0 ..< n {
      let p = a + (b - a) * (Float(k) / Float(n)), q = a + (b - a) * (Float(k + 1) / Float(n))
      mesh.cylinder(p, q, r0: r, r1: r, sides: 8, phase: Float(k) * 0.4, (k0 + k) % 2 == 0 ? c0 : c1, caps: k == 0)
    }
    return k0 + n
  }

  // MARK: Gingerbread house

  /// Gingerbread houses (a tap: one facing you), walls in the brush colour, roofs piped with icing and studded
  /// with candy buttons, candy-cane door posts and gumdrops in the frosting.
  mutating func candyGingerbreads() {
    if path.groundLength <= 0.3 * u {
      candyGingerbread(at: path.first, out: facing, index: 0)
      return
    }
    for (i, st) in stationsAlong(step: 5.2 * u, jitter: 0.15 * u, kind: 420).enumerated() {
      candyGingerbread(at: st.p, out: CastleMesh.right(of: st.dir), index: i)
      if mesh.isFull { break }
    }
  }

  mutating func candyGingerbread(at p: Vec3, out o: Vec3, index i: Int) {
    let up = CastleMesh.up
    let d = CastleMesh.right(of: o)
    let W: Float = 2.7 * u, D: Float = 2.3 * u, Hw: Float = 1.75 * u
    let ginger = main * (0.94 + 0.1 * stable(421, i))
    let roofTone = ginger * 0.82
    // A frosting yard, then the walls.
    mesh.prism(base: p - up * (0.15 * u), r0: 2.25 * u, r1: 2.15 * u, height: 0.27 * u, sides: 12, phase: 0.13,
               CandyTone.icing, capColor: CandyTone.icing)
    mesh.block(base: p + up * (0.1 * u), forward: o, width: W, depth: D, height: Hw, ginger, topColor: ginger * 0.9)
    // Piped icing at the corners and along the wall top.
    for (x, z) in [(-1, -1), (1, -1), (1, 1), (-1, 1)] as [(Float, Float)] {
      let corner = p + d * (x * W / 2) + o * (z * D / 2)
      beam(corner + up * (0.1 * u), corner + up * (Hw + 0.1 * u), width: 0.13 * u, depth: 0.13 * u, side: d, CandyTone.icing)
    }
    for (face, out, width) in [(p + o * (D / 2), o, W), (p - o * (D / 2), -o, W), (p + d * (W / 2), d, D), (p - d * (W / 2), -d, D)] {
      let along = CastleMesh.right(of: out)
      // A wavy line of icing under the eaves.
      let k = Int(width / (0.28 * u))
      for q in 0 ..< k {
        let x = -width / 2 + width * (Float(q) + 0.5) / Float(k)
        mesh.ball(center: face + along * x + out * (0.03 * u) + up * (Hw - 0.08 * u - 0.07 * u * Float(q % 2)),
                  radius: 0.08 * u, sides: 4, CandyTone.icing, jitter: 0)
      }
    }
    // Roof: two gingerbread slabs, icing along the eaves dripping down, candy buttons in rows.
    let rh: Float = 1.45 * u
    let ext = d * (W / 2 + 0.3 * u)
    let ridge = p + up * (Hw + 0.1 * u + rh)
    for side: Float in [-1, 1] {
      let eave = p + o * (side * (D / 2 + 0.45 * u)) + up * (Hw + 0.1 * u - 0.3 * u)
      let top = [ridge - ext, ridge + ext, eave + ext, eave - ext]
      var nrm = simd_cross(ext, eave - ridge)
      nrm = simd_normalize(nrm.y < 0 ? -nrm : nrm)
      mesh.hexahedron(bottom: top.map { $0 - nrm * (0.22 * u) }, top: top, roofTone * 0.85, topColor: roofTone, jitter: 0.04)
      // Thick icing along the eave, with drips.
      beam(eave - ext + nrm * (0.02 * u), eave + ext + nrm * (0.02 * u), width: 0.26 * u, depth: 0.26 * u, side: nrm,
           CandyTone.icing)
      let drips = Int(2 * simd_length(ext) / (0.32 * u))
      for q in 0 ..< drips {
        let x = -1 + 2 * (Float(q) + 0.5) / Float(drips)
        let base = eave + ext * x - up * (0.08 * u)
        let len = (0.18 + 0.28 * stable(422, i * 64 + q + (side > 0 ? 32 : 0))) * u
        mesh.cylinder(base, base - up * len, r0: 0.09 * u, r1: 0.05 * u, sides: 5, CandyTone.icing, caps: false)
        mesh.ball(center: base - up * len, radius: 0.065 * u, sides: 4, CandyTone.icing, jitter: 0)
      }
      // Candy buttons: three rows down the slope.
      for row in 0 ..< 3 {
        let v = 0.22 + 0.25 * Float(row)
        let cols = Int(2 * simd_length(ext) / (0.55 * u))
        for q in 0 ..< cols {
          let x = -1 + 2 * (Float(q) + 0.5 + (row % 2 == 0 ? 0 : 0.5)) / Float(cols)
          guard abs(x) < 0.95 else { continue }
          let c = ridge + (eave - ridge) * v + ext * x
          mesh.cylinder(c - nrm * (0.02 * u), c + nrm * (0.08 * u), r0: 0.15 * u, r1: 0.12 * u, sides: 7,
                        pick(CandyTone.bright, stable(423, i * 64 + row * 16 + q + (side > 0 ? 8 : 0))))
        }
      }
    }
    // Ridge: icing with gumdrops on it.
    beam(ridge - ext + up * (0.06 * u), ridge + ext + up * (0.06 * u), width: 0.26 * u, depth: 0.26 * u, side: o,
         CandyTone.icing)
    for q in 0 ..< 3 {
      let x = (Float(q) - 1) * 0.8
      candyGumdrop(at: ridge + d * (x * u) + up * (0.15 * u), radius: 0.22 * u,
                   pick(CandyTone.bright, stable(424, i * 4 + q)), index: i * 4 + q)
    }
    // Gable ends: gingerbread triangles, icing along the edges and a peppermint window.
    for end: Float in [-1, 1] {
      let e = p + d * (end * W / 2)
      let a = e + o * (D / 2) + up * (Hw + 0.1 * u), b = e - o * (D / 2) + up * (Hw + 0.1 * u)
      let apex = e + up * (Hw + 0.1 * u + rh * 0.92)
      mesh.face([a, b, apex], ginger, outward: d * end, jitter: 0)
      candySwirl(e + d * (end * 0.06 * u) + up * (Hw + 0.1 * u + rh * 0.35), axis: d * end, radius: 0.32 * u,
                 thickness: 0.1 * u, CandyTone.red, CandyTone.icing, wedges: 10, backFace: false)
      // Side window.
      let w = e + up * (1.05 * u)
      mesh.block(base: w - up * (0.3 * u), forward: d * end, width: 0.6 * u, depth: 0.04 * u, height: 0.6 * u,
                 CandyTone.window, jitter: 0)
      candyIcingFrame(w + d * (end * 0.04 * u), out: d * end, width: 0.62 * u, height: 0.62 * u)
    }
    // Front: a chocolate door between candy-cane posts, two windows, a peppermint over the door.
    let front = p + o * (D / 2)
    let door = CastleMesh.archOutline(center: front + o * (0.03 * u) + up * (0.1 * u), right: d, width: 0.66 * u,
                                      spring: 0.62 * u)
    mesh.face(door, CandyTone.darkChoc, outward: o, jitter: 0)
    mesh.ball(center: front + o * (0.07 * u) + d * (0.2 * u) + up * (0.55 * u), radius: 0.05 * u, sides: 4, Tone.gold,
              jitter: 0)
    for x: Float in [-1, 1] {
      let post = front + o * (0.12 * u) + d * (x * 0.45 * u)
      _ = candyStripes(post, post + up * (1.25 * u), radius: 0.07 * u, pitch: 0.14 * u, CandyTone.red, CandyTone.icing)
      let win = front + d * (x * 0.95 * u) + up * (1.05 * u)
      mesh.block(base: win - up * (0.28 * u), forward: o, width: 0.52 * u, depth: 0.04 * u, height: 0.56 * u,
                 CandyTone.window, jitter: 0)
      candyIcingFrame(win + o * (0.04 * u), out: o, width: 0.56 * u, height: 0.58 * u)
    }
    candySwirl(front + o * (0.07 * u) + up * (1.42 * u), axis: o, radius: 0.2 * u, thickness: 0.08 * u, CandyTone.red,
               CandyTone.icing, wedges: 8, backFace: false)
    // Back windows.
    for x: Float in [-0.6, 0.6] {
      let win = p - o * (D / 2) + d * (x * u) + up * (1.05 * u)
      mesh.block(base: win - up * (0.28 * u), forward: -o, width: 0.52 * u, depth: 0.04 * u, height: 0.56 * u,
                 CandyTone.window, jitter: 0)
      candyIcingFrame(win - o * (0.04 * u), out: -o, width: 0.56 * u, height: 0.58 * u)
    }
    // Chimney with an icing cap and three puffs of cream rising.
    let chim = p + d * (W * 0.28) - o * (D * 0.22) + up * (Hw + 0.1 * u + rh * 0.4)
    mesh.block(base: chim, forward: o, width: 0.46 * u, depth: 0.46 * u, height: rh * 0.95, ginger * 0.9)
    mesh.block(base: chim + up * (rh * 0.95), forward: o, width: 0.6 * u, depth: 0.6 * u, height: 0.14 * u, CandyTone.icing)
    for k in 0 ..< 3 {
      mesh.ball(center: chim + up * (rh * 0.95 + (0.45 + 0.42 * Float(k)) * u) + o * (Float(k) * 0.12 * u),
                radius: (0.18 + 0.05 * Float(k)) * u, sides: 6, CandyTone.icing * 0.98, jitter: 0.03)
    }
    // Gumdrops and a lollipop in the frosting yard.
    for q in 0 ..< 4 {
      let a = Float(q) * 1.57 + 0.8 + stable(425, i * 4 + q) * 0.4
      let g = p + Vec3(cos(a), 0, sin(a)) * (1.95 * u) + up * (0.12 * u)
      if simd_dot(CastlePath.flat(g - p), o) > 1.2 * u { continue }
      candyGumdrop(at: g, radius: 0.26 * u, pick(CandyTone.bright, stable(426, i * 4 + q)), index: 100 + i * 4 + q)
    }
  }

  /// Four bars of piped icing round a window on a wall facing `out`, with a cross of mullions.
  mutating func candyIcingFrame(_ c: Vec3, out o: Vec3, width w: Float, height h: Float) {
    let up = CastleMesh.up
    let a = CastleMesh.right(of: o)
    let t: Float = 0.08 * u
    beam(c - a * (w / 2) - up * (h / 2), c + a * (w / 2) - up * (h / 2), width: t, depth: t, side: o, CandyTone.icing)
    beam(c - a * (w / 2) + up * (h / 2), c + a * (w / 2) + up * (h / 2), width: t, depth: t, side: o, CandyTone.icing)
    beam(c - a * (w / 2) - up * (h / 2), c - a * (w / 2) + up * (h / 2), width: t, depth: t, side: o, CandyTone.icing)
    beam(c + a * (w / 2) - up * (h / 2), c + a * (w / 2) + up * (h / 2), width: t, depth: t, side: o, CandyTone.icing)
    beam(c - up * (h / 2), c + up * (h / 2), width: t * 0.6, depth: t * 0.6, side: o, CandyTone.icing)
    beam(c - a * (w / 2), c + a * (w / 2), width: t * 0.6, depth: t * 0.6, side: o, CandyTone.icing)
  }

  // MARK: Lollipop trees

  /// Lollipop trees (a tap: one) on mint mounds: swirled discs or striped balls in the brush colour and white, on
  /// white sticks with ribbon bows.
  mutating func candyLollipops() {
    if path.groundLength <= 0.3 * u {
      candyLollipop(at: path.first, out: facing, index: 0)
      return
    }
    for (i, st) in stationsAlong(step: 2.1 * u, jitter: 0.45 * u, kind: 430).enumerated() {
      let turn = (stable(431, i) - 0.5) * 0.7
      let o = CastleMesh.right(of: st.dir)
      let f = simd_normalize(o * cos(turn) + st.dir * sin(turn))
      candyLollipop(at: st.p, out: f, index: i)
      if mesh.isFull { break }
    }
  }

  mutating func candyLollipop(at p: Vec3, out o: Vec3, index i: Int) {
    let up = CastleMesh.up
    let H = (2.3 + 1.1 * stable(432, i)) * u
    let candy = i % 3 == 2 ? pick(CandyTone.bright, stable(433, i)) : main * (0.94 + 0.12 * stable(434, i))
    let second = stable(435, i) < 0.75 ? CandyTone.icing : pick(CandyTone.flavours, stable(436, i))
    candyBall(p - up * (0.05 * u), radius: 0.55 * u, squash: 0.45, sides: 9, bands: 2, from: 0, to: .pi / 2,
              CandyTone.mint * (0.92 + 0.1 * stable(437, i)), jitter: 0.04)
    mesh.prism(base: p, r0: 0.075 * u, r1: 0.07 * u, height: H, sides: 6, CandyTone.icing)
    let ball = stable(438, i) < 0.35
    let R = ball ? (0.62 + 0.15 * stable(439, i)) * u : (0.78 + 0.25 * stable(439, i)) * u
    let c = p + up * (H + R * 0.92)
    if ball {
      candyBall(c, radius: R, sides: 10, bands: 6, phase: stable(440, i) * 3, candy, stripe: second, jitter: 0.02)
    } else {
      candySwirl(c, axis: o, radius: R, thickness: 0.26 * u, candy, second, wedges: 12, twist: 0.55,
                 centre: stable(441, i) < 0.5 ? second : nil)
    }
    // A ribbon bow at the neck.
    let neck = p + up * (H - 0.05 * u)
    let a = CastleMesh.right(of: o)
    let bow = pick(CandyTone.bright, stable(442, i) * 0.999)
    for x: Float in [-1, 1] {
      mesh.doubleFace([neck + o * (0.09 * u), neck + o * (0.09 * u) + a * (x * 0.34 * u) + up * (0.16 * u),
                       neck + o * (0.09 * u) + a * (x * 0.34 * u) - up * (0.14 * u)], bow)
      mesh.doubleFace([neck + o * (0.09 * u), neck + o * (0.09 * u) + a * (x * 0.14 * u) - up * (0.36 * u),
                       neck + o * (0.09 * u) + a * (x * 0.24 * u) - up * (0.32 * u)], bow * 0.9)
    }
    mesh.ball(center: neck + o * (0.1 * u), radius: 0.08 * u, sides: 5, bow * 0.95, jitter: 0)
  }

  // MARK: Candy-cane fence

  /// Candy canes along the stroke, striped in the brush colour and white, hooks curling the way it was drawn,
  /// joined by two taffy rails with a bow on every third cane.
  mutating func candyCaneFence() {
    guard path.groundLength > 0.5 * u else { return }
    let up = CastleMesh.up
    let pts = path.resampled(spacing: 0.85 * u)
    let dirs = Self.headings(pts)
    let red = main, white = CandyTone.icing
    let H: Float = 1.75 * u, r: Float = 0.11 * u
    for (i, p) in pts.enumerated() {
      let d = dirs[i]
      let h = H * (0.94 + 0.1 * stable(450, i))
      var k = candyStripes(p - up * (0.12 * u), p + up * h, radius: r, pitch: 0.2 * u, red, white, start: i)
      // The hook: a half circle over the top.
      let hr: Float = 0.3 * u
      let centre = p + up * h + d * hr
      var prev = p + up * h
      let steps = 7
      for s in 1 ... steps {
        let a = Float.pi * (1 - Float(s) / Float(steps) * 0.95)
        let q = centre + d * (hr * cos(a)) + up * (hr * sin(a))
        mesh.cylinder(prev, q, r0: r, r1: r, sides: 8, phase: Float(s) * 0.4, k % 2 == 0 ? red : white, caps: s == steps)
        mesh.ball(center: q, radius: r * 1.0, sides: 6, k % 2 == 0 ? red : white, jitter: 0)
        prev = q
        k += 1
      }
      if mesh.isFull { return }
    }
    // Rails, and bows.
    for i in 0 ..< pts.count - 1 {
      for y: Float in [0.55, 1.15] {
        beam(pts[i] + up * (y * u), pts[i + 1] + up * (y * u), width: 0.1 * u, depth: 0.14 * u, side: up,
             y < 1 ? CandyTone.pink : CandyTone.mint)
      }
    }
    for i in stride(from: 1, to: pts.count, by: 3) {
      let o = CastleMesh.right(of: dirs[i])
      let a = dirs[i]
      let c = pts[i] + up * (1.15 * u) + o * (0.13 * u)
      let bow = pick(CandyTone.bright, stable(451, i) * 0.999)
      for x: Float in [-1, 1] {
        mesh.doubleFace([c, c + a * (x * 0.3 * u) + up * (0.15 * u), c + a * (x * 0.3 * u) - up * (0.13 * u)], bow)
        mesh.doubleFace([c, c + a * (x * 0.1 * u) - up * (0.34 * u), c + a * (x * 0.2 * u) - up * (0.3 * u)], bow * 0.9)
      }
      mesh.ball(center: c + o * (0.02 * u), radius: 0.07 * u, sides: 5, bow, jitter: 0)
    }
  }

  // MARK: Cupcake tower

  /// A tiered stand drawn upwards, as many tiers as the stroke is tall, each ringed with cupcakes frosted in the
  /// brush colour; a giant cupcake with a cherry crowns it.
  mutating func candyCupcakeTower() {
    let rise = path.maxY - path.minY
    guard rise > 0.8 * u || path.groundLength > 0.8 * u else { return }
    let up = CastleMesh.up
    let H = max(rise, 4 * u)
    let b = Vec3(path.first.x, path.minY, path.first.z)
    let tiers = max(1, min(6, Int((H - 1.6 * u) / (1.45 * u))))
    let step = (H - 1.6 * u) / Float(tiers)
    // Foot and the central column.
    mesh.prism(base: b - up * (0.1 * u), r0: 1.1 * u, r1: 0.45 * u, height: 0.5 * u, sides: 14, CandyTone.icing)
    mesh.prism(base: b + up * (0.4 * u), r0: 0.12 * u, r1: 0.12 * u, height: H - 1.6 * u, sides: 8, Tone.gold)
    var n = 0
    for t in 0 ..< tiers {
      let f = tiers == 1 ? 0 : Float(t) / Float(tiers - 1)
      let R = (2.5 - 1.2 * f) * u
      let y = 0.4 * u + step * Float(t) + (t == 0 ? 0 : 0.0)
      let plate = b + up * y
      mesh.prism(base: plate, r0: R * 0.96, r1: R, height: 0.12 * u, sides: 18, phase: Float(t) * 0.2, CandyTone.icing,
                 bottomCap: true)
      // A lace frill under the plate.
      mesh.prism(base: plate - up * (0.1 * u), r0: R * 0.9, r1: R * 0.97, height: 0.1 * u, sides: 18, phase: Float(t) * 0.2,
                 CandyTone.pink, topCap: false)
      let count = max(3, Int(2 * Float.pi * (R - 0.5 * u) / (0.95 * u)))
      for k in 0 ..< count {
        let a = 2 * Float.pi * Float(k) / Float(count) + Float(t) * 0.4
        let q = plate + up * (0.12 * u) + Vec3(cos(a), 0, sin(a)) * (R - 0.5 * u)
        candyCupcake(at: q, scale: u * (0.95 + 0.1 * stable(460, n)), index: n)
        n += 1
        if mesh.isFull { return }
      }
    }
    // The crown.
    let top = b + up * (0.4 * u + step * Float(tiers - 1) + 0.12 * u)
    candyCupcake(at: top, scale: u * 1.7, index: n, cherry: true)
  }

  mutating func candyCupcake(at p: Vec3, scale k: Float, index i: Int, cherry: Bool = false) {
    let up = CastleMesh.up
    let liner = pick(CandyTone.liners, stable(461, i))
    let frost = stable(462, i) < 0.7 ? main * (0.95 + 0.1 * stable(463, i)) : pick(CandyTone.flavours, stable(464, i))
    let n = 12
    let lo = CastleMesh.ring(p, 0.3 * k, n, 0), hi = CastleMesh.ring(p + up * (0.42 * k), 0.4 * k, n, 0)
    for s in 0 ..< n {
      let j = (s + 1) % n
      let quad = [lo[s], lo[j], hi[j], hi[s]]
      var out = quad.reduce(.zero, +) / 4 - p
      out.y = 0
      mesh.face(quad, s % 2 == 0 ? liner : liner * 0.8, outward: out, jitter: 0)
    }
    let spin = stable(465, i) * 2
    let base = p + up * (0.4 * k)
    mesh.prism(base: base, r0: 0.45 * k, r1: 0.42 * k, height: 0.14 * k, sides: 9, phase: spin, frost, topCap: false,
               bottomCap: true)
    mesh.prism(base: base + up * (0.14 * k), r0: 0.42 * k, r1: 0.3 * k, height: 0.18 * k, sides: 9, phase: spin + 0.35,
               frost * 1.04, topCap: false)
    mesh.prism(base: base + up * (0.32 * k), r0: 0.33 * k, r1: 0.17 * k, height: 0.17 * k, sides: 9, phase: spin + 0.7,
               frost * 0.97, topCap: false)
    mesh.cone(base: base + up * (0.49 * k), radius: 0.19 * k, height: 0.2 * k, sides: 9, phase: spin + 1.05, frost * 1.06)
    for s in 0 ..< 6 {
      let a = stable(466, i * 8 + s) * 2 * .pi
      let q = base + up * ((0.17 + 0.08 * stable(467, i * 8 + s)) * k) + Vec3(cos(a), 0, sin(a)) * (0.38 * k)
      mesh.block(base: q, forward: Vec3(cos(a * 3), 0, sin(a * 3)), width: 0.04 * k, depth: 0.12 * k, height: 0.04 * k,
                 pick(CandyTone.bright, stable(468, i * 8 + s)), jitter: 0)
    }
    if cherry || stable(469, i) < 0.45 {
      let c = base + up * (0.72 * k)
      mesh.ball(center: c, radius: 0.12 * k, sides: 7, CandyTone.red, jitter: 0.03)
      beam(c + up * (0.08 * k), c + up * (0.3 * k) + Vec3(0.08, 0, 0.05) * k, width: 0.025 * k, depth: 0.025 * k,
           side: up, Tone.wood)
    }
  }

  // MARK: Gumdrop hills

  /// A rolling chain of gumdrops along the stroke, big and small, alternating the brush colour with bright
  /// candy colours.
  mutating func candyGumdrops() {
    let total = path.groundLength
    guard total > 0.8 * u else { return }
    let pts = path.resampled(spacing: 0.5 * u)
    let dirs = Self.headings(pts)
    var s: Float = 0
    var i = 0
    while s < total {
      let R = u * (0.75 + 0.95 * smoothNoise(470, i, width: 1))
      let idx = min(pts.count - 1, Int(s / (0.5 * u)))
      let side = CastleMesh.right(of: dirs[idx])
      let p = Self.point(along: pts, at: s) + side * ((stable(471, i) - 0.5) * 0.9 * u)
      let color = i % 2 == 0 ? main * (0.95 + 0.1 * stable(472, i)) : pick(CandyTone.bright, stable(473, i))
      candyGumdrop(at: p, radius: R, color, index: i)
      if stable(474, i) < 0.5 {
        let x: Float = stable(475, i) < 0.5 ? -1 : 1
        candyGumdrop(at: p + side * (x * (R + 0.35 * u)) + dirs[idx] * (0.3 * u), radius: 0.4 * u,
                     pick(CandyTone.bright, stable(476, i)), index: 500 + i)
      }
      s += R * 1.35
      i += 1
      if mesh.isFull { break }
    }
  }

  // MARK: Chocolate river

  /// A river of chocolate in the brush colour between wafer banks topped with pink frosting, with cream swirls,
  /// floating marshmallows, wafer-stick reeds and chocolate chips.
  mutating func candyChocolateRiver() {
    guard path.groundLength > 1 * u else { return }
    let up = CastleMesh.up
    let pts = path.resampled(spacing: 0.6 * u)
    let dirs = Self.headings(pts)
    let n = pts.count
    let level: Float = 0.12 * u, bank: Float = 0.45 * u
    let half: [Float] = (0 ..< n).map { i in u * (1.2 + 0.5 * smoothNoise(480, i, width: 3)) }
    func at(_ i: Int, _ x: Float, _ y: Float) -> Vec3 { pts[i] + CastleMesh.right(of: dirs[i]) * x + up * y }
    for i in 0 ..< n - 1 {
      let j = i + 1
      let c0 = main * (0.94 + 0.1 * stable(481, i * 2)), c1 = main * (0.94 + 0.1 * stable(481, i * 2 + 1))
      mesh.face([at(i, -half[i], level), at(j, -half[j], level), at(j, half[j], level)], c0, outward: up, jitter: 0)
      mesh.face([at(i, -half[i], level), at(j, half[j], level), at(i, half[i], level)], c1, outward: up, jitter: 0)
      for side: Float in [-1, 1] {
        let out = CastleMesh.right(of: dirs[i]) * side
        let a0 = at(i, side * half[i], -0.02 * u), b0 = at(j, side * half[j], -0.02 * u)
        let a1 = at(i, side * (half[i] + 0.12 * u), bank), b1 = at(j, side * (half[j] + 0.12 * u), bank)
        let a2 = at(i, side * (half[i] + 1.2 * u), bank), b2 = at(j, side * (half[j] + 1.2 * u), bank)
        let a3 = at(i, side * (half[i] + 1.3 * u), -0.05 * u), b3 = at(j, side * (half[j] + 1.3 * u), -0.05 * u)
        // Wafer wall in light and dark bands, frosting on top, cookie outside.
        strip(a0, b0, b1, a1, CandyTone.waffle * (i % 2 == 0 ? 1 : 0.86), outward: -out + up * 0.2)
        strip(a1, b1, b2, a2, CandyTone.pink * (0.95 + 0.08 * stable(482, i * 2 + (side > 0 ? 1 : 0))), outward: up)
        strip(a2, b2, b3, a3, CandyTone.waffle * 0.9, outward: out)
        // Frosting drips over the wafer.
        if stable(483, i * 2 + (side > 0 ? 1 : 0)) < 0.5 {
          let q = (a1 + b1) / 2 - out * (0.02 * u)
          mesh.cylinder(q + up * (0.02 * u), q - up * (0.22 * u) - out * (0.03 * u), r0: 0.09 * u, r1: 0.05 * u, sides: 5,
                        CandyTone.pink, caps: false)
          mesh.ball(center: q - up * (0.22 * u) - out * (0.03 * u), radius: 0.06 * u, sides: 4, CandyTone.pink, jitter: 0)
        }
      }
      // Cream swirls on the chocolate.
      if stable(484, i) < 0.4 {
        let x = (stable(485, i) - 0.5) * 1.2 * half[i]
        let c = at(i, x, level + 0.01 * u) + dirs[i] * (0.3 * u)
        let s = CastleMesh.right(of: dirs[i])
        var prev = c
        for k in 1 ... 6 {
          let a = Float(k) * 1.0
          let r = 0.06 * u * Float(k)
          let q = c + (dirs[i] * cos(a) + s * sin(a)) * r
          let w = s * (0.035 * u)
          mesh.face([prev - w, q - w, q + w, prev + w], CandyTone.cream, outward: up, jitter: 0)
          prev = q
        }
      }
      // Something floating or on the bank.
      let r = stable(486, i)
      let side: Float = stable(487, i) < 0.5 ? -1 : 1
      if r < 0.22 {
        // A marshmallow bobbing in the chocolate.
        let m = at(i, (stable(488, i) - 0.5) * half[i], level - 0.08 * u)
        mesh.prism(base: m, r0: 0.24 * u, r1: 0.24 * u, height: 0.3 * u, sides: 8, phase: r * 9,
                   stable(489, i) < 0.6 ? CandyTone.icing : CandyTone.pink)
      } else if r < 0.34 {
        // Wafer-stick reeds at the edge.
        for k in 0 ..< 3 {
          let q = at(i, side * (half[i] - 0.1 * u), -0.02 * u) + dirs[i] * (Float(k) * 0.2 * u)
          beam(q, q + up * ((0.9 + 0.35 * stable(490, i * 3 + k)) * u) + dirs[i] * (0.06 * u), width: 0.1 * u,
               depth: 0.1 * u, side: dirs[i], k == 1 ? CandyTone.darkChoc : CandyTone.waffle)
        }
      } else if r < 0.52 {
        // Chocolate chips on the frosting.
        for k in 0 ..< 3 {
          let q = at(i, side * (half[i] + (0.4 + 0.25 * Float(k)) * u), bank) + dirs[i] * ((stable(491, i * 3 + k) - 0.5) * 0.4 * u)
          mesh.cone(base: q, radius: 0.13 * u, height: 0.17 * u, sides: 6, CandyTone.darkChoc)
        }
      } else if r < 0.62 {
        candyGumdrop(at: at(i, side * (half[i] + 0.7 * u), bank), radius: 0.3 * u, pick(CandyTone.bright, stable(492, i)),
                     index: 600 + i)
      }
      if mesh.isFull { return }
    }
  }

  // MARK: Ice-cream tower

  /// A waffle cone drawn upwards with as many scoops as the stroke is tall, the first in the brush colour, each
  /// dripping, leaning a little, topped with cream, a cherry and a wafer.
  mutating func candyIceCreamTower() {
    let rise = path.maxY - path.minY
    guard rise > 0.8 * u || path.groundLength > 0.8 * u else { return }
    let up = CastleMesh.up
    let H = max(rise, 4.2 * u)
    let b = Vec3(path.first.x, path.minY, path.first.z)
    let Hc: Float = 2.4 * u, Rc: Float = 0.95 * u
    let first = main
    // A melted puddle and a cookie the cone stands in.
    mesh.prism(base: b - up * (0.08 * u), r0: 1.0 * u, r1: 0.98 * u, height: 0.12 * u, sides: 11, phase: 0.3, first * 0.95)
    mesh.prism(base: b - up * (0.05 * u), r0: 0.42 * u, r1: 0.38 * u, height: 0.22 * u, sides: 10, CandyTone.choc * 1.3)
    // Waffle cone: a checker of light and dark facets.
    let rings = 4, sides = 10
    for k in 0 ..< rings {
      let y0 = Hc * Float(k) / Float(rings), y1 = Hc * Float(k + 1) / Float(rings)
      let lo = CastleMesh.ring(b + up * y0, Rc * y0 / Hc, sides, 0), hi = CastleMesh.ring(b + up * y1, Rc * y1 / Hc, sides, 0)
      for s in 0 ..< sides {
        let j = (s + 1) % sides
        let quad = k == 0 ? [lo[s], hi[j], hi[s]] : [lo[s], lo[j], hi[j], hi[s]]
        var out = quad.reduce(.zero, +) / Float(quad.count) - (b + up * ((y0 + y1) / 2))
        out.y = 0
        mesh.face(quad, (s + k) % 2 == 0 ? CandyTone.waffle : CandyTone.waffle * 0.8, outward: out, jitter: 0)
      }
    }
    mesh.prism(base: b + up * (Hc - 0.05 * u), r0: Rc + 0.05 * u, r1: Rc + 0.08 * u, height: 0.22 * u, sides: sides,
               CandyTone.waffle * 1.06, capColor: first)
    // Scoops.
    let pitch: Float = 1.3 * u
    let count = max(1, Int((H - Hc - 0.9 * u) / pitch))
    var c = b + up * (Hc + 0.6 * u)
    var lastFlavour = -1
    for k in 0 ..< count {
      var flavour = first
      if k > 0 {
        var f = Int(stable(500, k) * Float(CandyTone.flavours.count)) % CandyTone.flavours.count
        if f == lastFlavour { f = (f + 1) % CandyTone.flavours.count }
        lastFlavour = f
        flavour = CandyTone.flavours[f]
      }
      let R = (1.08 - 0.03 * Float(min(k, 5))) * u
      candyScoop(c, radius: R, flavour, index: k)
      if mesh.isFull { return }
      let lean = Vec3(stable(501, k) - 0.5, 0, stable(502, k) - 0.5) * (0.28 * u)
      if k < count - 1 { c += up * pitch + lean }
    }
    // Whipped cream, sprinkles, a cherry and a wafer.
    let topY = c + up * (0.8 * u)
    mesh.prism(base: topY - up * (0.1 * u), r0: 0.62 * u, r1: 0.5 * u, height: 0.25 * u, sides: 9, CandyTone.icing,
               topCap: false, bottomCap: true)
    mesh.prism(base: topY + up * (0.15 * u), r0: 0.5 * u, r1: 0.3 * u, height: 0.25 * u, sides: 9, phase: 0.35,
               CandyTone.icing * 0.98, topCap: false)
    mesh.cone(base: topY + up * (0.4 * u), radius: 0.32 * u, height: 0.32 * u, sides: 9, phase: 0.7, CandyTone.icing)
    mesh.ball(center: topY + up * (0.85 * u), radius: 0.2 * u, sides: 8, CandyTone.red, jitter: 0.03)
    beam(topY + up * (1.0 * u), topY + up * (1.45 * u) + facing * (0.15 * u), width: 0.04 * u, depth: 0.04 * u,
         side: CastleMesh.right(of: facing), Tone.wood)
    let wafer = topY + CastleMesh.right(of: facing) * (0.35 * u)
    beam(wafer - up * (0.2 * u), wafer + up * (0.75 * u) + CastleMesh.right(of: facing) * (0.35 * u), width: 0.22 * u,
         depth: 0.1 * u, side: facing, CandyTone.waffle)
  }

  /// One scoop: a squashed ball with a lumpy rim and drips running down from it, sprinkles on top.
  mutating func candyScoop(_ c: Vec3, radius R: Float, _ color: SIMD3<Float>, index k: Int) {
    let up = CastleMesh.up
    let spin = stable(503, k) * 2
    candyBall(c, radius: R, squash: 0.82, sides: 11, bands: 5, from: -0.75, to: .pi / 2, phase: spin, color, jitter: 0.04)
    let rimY = c - up * (R * 0.82 * sin(0.75))
    let rimR = R * cos(0.75)
    // Lumpy rim and drips.
    let drips = 9
    for q in 0 ..< drips {
      let a = spin + 2 * Float.pi * (Float(q) + 0.5) / Float(drips)
      let dir = Vec3(cos(a), 0, sin(a))
      mesh.ball(center: rimY + dir * (rimR * 1.02), radius: 0.2 * R, sides: 5, phase: a, color * 0.96, jitter: 0.03)
      if stable(504, k * 16 + q) < 0.55 {
        let len = (0.25 + 0.35 * stable(505, k * 16 + q)) * u
        let top = rimY + dir * (rimR * 1.05)
        mesh.cylinder(top, top - up * len + dir * (0.03 * u), r0: 0.11 * u, r1: 0.08 * u, sides: 5, color, caps: false)
        mesh.ball(center: top - up * len + dir * (0.03 * u), radius: 0.1 * u, sides: 5, color, jitter: 0)
      }
    }
    for s in 0 ..< 7 {
      let a = stable(506, k * 8 + s) * 2 * .pi, lat = 0.5 + 0.8 * stable(507, k * 8 + s)
      let q = c + Vec3(cos(a) * cos(lat) * R, sin(lat) * R * 0.82, sin(a) * cos(lat) * R) * 1.01
      mesh.block(base: q - up * (0.02 * u), forward: Vec3(cos(a * 3), 0, sin(a * 3)), width: 0.05 * u, depth: 0.16 * u,
                 height: 0.05 * u, pick(CandyTone.bright, stable(508, k * 8 + s)), jitter: 0)
    }
  }

  // MARK: Peppermint path

  /// Stepping stones of peppermint swirls (stripes in the brush colour) along the stroke between licorice ropes,
  /// with donuts, gumdrops and little lollipops beside it.
  mutating func candyPeppermintPath() {
    guard path.groundLength > 0.5 * u else { return }
    let up = CastleMesh.up
    let pts = path.resampled(spacing: 1.1 * u)
    let dirs = Self.headings(pts)
    for (i, p) in pts.enumerated() {
      let s = CastleMesh.right(of: dirs[i])
      let off = (i % 2 == 0 ? -0.22 : 0.22) * u + (stable(510, i) - 0.5) * 0.15 * u
      let R = (0.48 + 0.06 * stable(511, i)) * u
      candySwirl(p + s * off + up * (0.05 * u), axis: up, radius: R, thickness: 0.16 * u, main, CandyTone.icing,
                 wedges: 12, twist: 0.5 + 0.2 * stable(512, i), centre: CandyTone.icing, backFace: false)
      if mesh.isFull { return }
    }
    // Licorice ropes: short twisted lengths, alternating black and a dark sheen.
    let rope = path.resampled(spacing: 0.32 * u)
    let rdirs = Self.headings(rope)
    for side: Float in [-1, 1] {
      for i in 0 ..< rope.count - 1 {
        let a = rope[i] + CastleMesh.right(of: rdirs[i]) * (side * 1.05 * u) + up * (0.1 * u)
        let b = rope[i + 1] + CastleMesh.right(of: rdirs[i + 1]) * (side * 1.05 * u) + up * (0.1 * u)
        mesh.cylinder(a, b, r0: 0.13 * u, r1: 0.13 * u, sides: 6, phase: Float(i) * 0.5,
                      i % 2 == 0 ? CandyTone.licorice : CandyTone.licorice * 2.4, caps: i == 0 || i == rope.count - 2)
      }
    }
    // Treats beside the path.
    for (k, st) in CastlePath.stations(along: pts, step: 2.6 * u, start: 1.3 * u).enumerated() {
      let s = CastleMesh.right(of: st.dir)
      let side: Float = k % 2 == 0 ? 1 : -1
      let q = st.p + s * (side * 1.75 * u)
      let r = stable(513, k)
      if r < 0.4 {
        candyDonut(q + up * (0.16 * u), radius: 0.38 * u, tube: 0.18 * u, icing: pick(CandyTone.flavours, stable(514, k)),
                   index: k)
      } else if r < 0.75 {
        candyGumdrop(at: q, radius: 0.36 * u, pick(CandyTone.bright, stable(515, k)), index: 700 + k)
      } else {
        mesh.prism(base: q - up * (0.05 * u), r0: 0.05 * u, r1: 0.05 * u, height: 1.0 * u, sides: 5, CandyTone.icing)
        candySwirl(q + up * (1.3 * u), axis: s * side, radius: 0.36 * u, thickness: 0.14 * u,
                   pick(CandyTone.bright, stable(516, k)), CandyTone.icing, wedges: 10)
      }
    }
  }
}
