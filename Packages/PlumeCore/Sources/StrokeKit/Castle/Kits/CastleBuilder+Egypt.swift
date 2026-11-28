// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// Ancient Egypt pieces: a stepped pyramid with a gold cap, an obelisk, sphinxes, a temple with a pylon gate, date
// palms and an oasis, dunes with camels, feluccas and the Nile. The brush colour paints each piece's main surface
// (limestone, granite, sandstone, sail, fronds, sand, water); paint and gold come from EgyptTone.

import simd
import PlumeMath

extension CastleBuilder {
  static let egyptBuilders: [String: KitBuild] = [
    "egyptPyramid": { $0.egyptPyramid() },
    "egyptSphinx": { $0.egyptSphinxes() },
    "egyptObelisk": { $0.egyptObelisk() },
    "egyptTemple": { $0.egyptTemple() },
    "egyptNile": { $0.egyptNile() },
    "egyptFelucca": { $0.egyptFeluccas() },
    "egyptPalms": { $0.egyptPalms() },
    "egyptDunes": { $0.egyptDunes() },
  ]

  enum EgyptTone {
    static let sand = SIMD3<Float>(0.90, 0.78, 0.56)
    static let lapis = SIMD3<Float>(0.16, 0.30, 0.64)
    static let turquoise = SIMD3<Float>(0.20, 0.62, 0.62)
    static let ochre = SIMD3<Float>(0.74, 0.26, 0.17)
    static let papyrus = SIMD3<Float>(0.42, 0.62, 0.30)
    static let field = SIMD3<Float>(0.44, 0.62, 0.27)
    static let trunk = SIMD3<Float>(0.58, 0.44, 0.30)
    static let mud = SIMD3<Float>(0.46, 0.34, 0.23)
    static let camel = SIMD3<Float>(0.78, 0.60, 0.40)
    static let croc = SIMD3<Float>(0.33, 0.42, 0.24)
    static let hull = SIMD3<Float>(0.93, 0.91, 0.85)
    static let water = SIMD3<Float>(0.24, 0.52, 0.66)
    static let dates = SIMD3<Float>(0.78, 0.42, 0.14)
    static let gold = SIMD3<Float>(0.98, 0.76, 0.24)
  }

  /// Items along the stroke every `step`; a tap gives one heading across the view.
  func egyptStations(step: Float, jitter: Float, kind: Int32) -> [(p: Vec3, dir: Vec3)] {
    guard path.groundLength > 0.3 * u else { return [(path.first, CastleMesh.right(of: facing))] }
    return stationsAlong(step: step, jitter: jitter, kind: kind)
  }

  // MARK: Pyramid

  /// A stepped pyramid as tall as the stroke rises, a gold capstone, an entrance facing you and, when it is big, a
  /// row of small queens' pyramids beside it.
  mutating func egyptPyramid() {
    guard let (b, H) = upright(minimum: 3 * u) else { return }
    let up = CastleMesh.up
    let f = -facing
    let s = CastleMesh.right(of: f)
    let half = H * 0.8
    let n = max(5, min(32, Int(H / (0.42 * u))))
    let step = H / Float(n)
    let ph = atan2(f.z, f.x) + .pi / 4
    mesh.block(base: b - up * (0.25 * u), forward: f, width: 2 * half + 1.4 * u, depth: 2 * half + 1.4 * u,
               height: 0.32 * u, EgyptTone.sand * 0.92, topColor: EgyptTone.sand)
    for k in 0 ..< n - 2 {
      let w = 2 * half * (1 - Float(k) / Float(n))
      let tone = main * (0.9 + 0.12 * stable(3000, k)) * (k % 2 == 0 ? 1 : 0.95)
      mesh.block(base: b + up * (Float(k) * step), forward: f, width: w, depth: w, height: step, tone,
                 topColor: tone * 1.07, jitter: 0.03)
    }
    // The pyramidion: gold, the last two courses.
    let capW = 2 * half * 2 / Float(n)
    mesh.cone(base: b + up * (Float(n - 2) * step), radius: capW / 2 * sqrt(2), height: 2 * step + 0.1 * u, sides: 4,
              phase: ph, EgyptTone.gold, jitter: 0.04)
    // The entrance, a few courses up the front.
    let k0 = max(1, n / 6)
    let wk = 2 * half * (1 - Float(k0) / Float(n))
    let door = b + f * (wk / 2) + up * (Float(k0) * step)
    let dh = min(step * 0.95, 0.9 * u)
    mesh.block(base: door - f * (0.04 * u), forward: f, width: dh * 0.7, depth: 0.1 * u, height: dh, Tone.window,
               jitter: 0)
    let lintel = door + up * dh + f * (0.04 * u)
    let lw = dh * 0.6
    mesh.face([lintel - s * lw, lintel + s * lw, lintel + up * (lw * 0.75)], main * 0.8, outward: f, jitter: 0)
    // A causeway leading out towards you.
    mesh.block(base: b + f * (half + 0.6 * u) - up * (0.2 * u), forward: f, width: 1.1 * u, depth: 2.4 * u,
               height: 0.36 * u, main * 0.85)
    // Queens' pyramids.
    if H > 5 * u {
      for j in 0 ..< 3 {
        let hq = H * (0.26 - 0.04 * Float(j))
        let hw = hq * 0.8
        let c = b + s * (half + 1.2 * u + hw + Float(j) * (H * 0.45)) + f * (half * 0.5)
        mesh.block(base: c - up * (0.2 * u), forward: f, width: 2 * hw + 0.5 * u, depth: 2 * hw + 0.5 * u,
                   height: 0.3 * u, EgyptTone.sand * 0.9)
        mesh.cone(base: c + up * (0.08 * u), radius: hw * sqrt(2), height: hq, sides: 4, phase: ph,
                  main * (0.95 + 0.06 * Float(j)), jitter: 0.04)
        mesh.cone(base: c + up * (0.08 * u + hq * 0.82), radius: hw * 0.18 * sqrt(2), height: hq * 0.18, sides: 4,
                  phase: ph, EgyptTone.gold, bottomCap: false)
      }
    }
  }

  // MARK: Obelisk

  /// A tapering granite needle on a stepped plinth, carved with a column of glyphs, tipped in gold.
  mutating func egyptObelisk() {
    guard let (b, H) = upright(minimum: 4 * u) else { return }
    let up = CastleMesh.up
    let f = -facing
    let s = CastleMesh.right(of: f)
    let ph = atan2(f.z, f.x) + .pi / 4
    let hw0 = min(max(H * 0.055, 0.42 * u), 1.0 * u)
    let hw1 = hw0 * 0.64
    let cap = hw1 * 1.5
    mesh.block(base: b - up * (0.25 * u), forward: f, width: hw0 * 2 + 1.6 * u, depth: hw0 * 2 + 1.6 * u,
               height: 0.5 * u, EgyptTone.sand * 0.88, topColor: EgyptTone.sand)
    mesh.block(base: b + up * (0.25 * u), forward: f, width: hw0 * 2 + 0.7 * u, depth: hw0 * 2 + 0.7 * u,
               height: 0.45 * u, EgyptTone.sand, topColor: EgyptTone.sand * 1.05)
    let y0: Float = 0.7 * u
    let y1 = max(H - cap, y0 + 2 * u)
    mesh.prism(base: b + up * y0, r0: hw0 * sqrt(2), r1: hw1 * sqrt(2), height: y1 - y0, sides: 4, phase: ph, main,
               topCap: false, jitter: 0.03)
    mesh.cone(base: b + up * y1, radius: hw1 * sqrt(2), height: cap, sides: 4, phase: ph, EgyptTone.gold,
              bottomCap: false, jitter: 0.03)
    // Glyphs on every face, carved dark into the stone, between two border lines.
    let ink = main * 0.5
    func half(_ y: Float) -> Float { hw0 + (hw1 - hw0) * (y - y0) / (y1 - y0) }
    for (fi, out) in [f, s, -f, -s].enumerated() {
      let side = CastleMesh.right(of: out)
      let ya = y0 + 0.35 * u, yb = y1 - 0.3 * u
      for x: Float in [-0.62, 0.62] {
        let pa = b + up * ya + out * half(ya) + side * (x * half(ya))
        let pb = b + up * yb + out * half(yb) + side * (x * half(yb))
        beam(pa, pb, width: 0.05 * u, depth: 0.04 * u, side: side, ink)
      }
      var y = ya + 0.2 * u
      var g = 0
      while y < yb - 0.3 * u {
        let hy = half(y)
        let c = b + up * y + out * hy
        let r = stable(3100, fi * 64 + g)
        let gw = 0.5 * hy
        if r < 0.3 {
          mesh.block(base: c, forward: out, width: gw, depth: 0.06 * u, height: 0.08 * u, ink, jitter: 0)
        } else if r < 0.55 {
          mesh.block(base: c - up * (0.06 * u), forward: out, width: 0.08 * u, depth: 0.06 * u, height: 0.3 * u, ink,
                     jitter: 0)
          mesh.block(base: c + side * (gw * 0.4), forward: out, width: 0.14 * u, depth: 0.06 * u, height: 0.14 * u, ink,
                     jitter: 0)
        } else if r < 0.8 {
          for x: Float in [-0.3, 0.3] {
            mesh.block(base: c + side * (x * gw), forward: out, width: 0.12 * u, depth: 0.06 * u, height: 0.12 * u,
                       ink, jitter: 0)
          }
        } else {
          mesh.block(base: c - up * (0.05 * u), forward: out, width: gw * 0.8, depth: 0.06 * u, height: 0.24 * u,
                     EgyptTone.gold * 0.8, jitter: 0)
        }
        y += 0.42 * u
        g += 1
      }
      if mesh.isFull { return }
    }
  }

  // MARK: Sphinx

  /// A recumbent lion with a pharaoh's head and striped headdress; a stroke lines up an avenue of them facing it.
  mutating func egyptSphinxes() {
    for (i, st) in egyptStations(step: 3.4 * u, jitter: 0, kind: 3200).enumerated() {
      egyptSphinx(at: st.p, facing: CastleMesh.right(of: st.dir), index: i)
      if mesh.isFull { break }
    }
  }

  mutating func egyptSphinx(at p0: Vec3, facing f: Vec3, index i: Int) {
    let up = CastleMesh.up
    let s = CastleMesh.right(of: f)
    let k = u * 1.05
    let p = p0 - f * (1.0 * k)
    func at(_ x: Float, _ y: Float, _ z: Float = 0) -> Vec3 { p + f * (x * k) + up * (y * k) + s * (z * k) }
    let body = main
    let shade = body * 0.88
    // Plinth.
    mesh.block(base: at(0.3, -0.2), forward: f, width: 2.4 * k, depth: 6.4 * k, height: 0.5 * k, EgyptTone.sand * 0.85,
               topColor: EgyptTone.sand)
    mesh.block(base: at(0.3, 0.25), forward: f, width: 2.5 * k, depth: 6.5 * k, height: 0.06 * k, EgyptTone.ochre * 0.9,
               jitter: 0)
    // Haunch, back, chest.
    mesh.block(base: at(-1.75, 0.3), forward: f, width: 1.55 * k, depth: 1.5 * k, height: 1.15 * k, body)
    mesh.block(base: at(-0.4, 0.3), forward: f, width: 1.4 * k, depth: 2.4 * k, height: 1.05 * k, body * 1.02)
    mesh.block(base: at(0.85, 0.3), forward: f, width: 1.5 * k, depth: 1.0 * k, height: 1.55 * k, body)
    // Forelegs and paws.
    for z: Float in [-0.45, 0.45] {
      mesh.block(base: at(2.0, 0.3, z), forward: f, width: 0.5 * k, depth: 1.9 * k, height: 0.42 * k, shade)
      mesh.block(base: at(3.05, 0.3, z), forward: f, width: 0.56 * k, depth: 0.3 * k, height: 0.36 * k, body * 1.05)
      for t: Float in [-0.14, 0, 0.14] {
        mesh.block(base: at(3.2, 0.3, z + t), forward: f, width: 0.03 * k, depth: 0.02 * k, height: 0.3 * k, shade * 0.7,
                   jitter: 0)
      }
    }
    // Hind paws tucked at the sides, a tail curled along the plinth.
    for z: Float in [-0.85, 0.85] {
      mesh.block(base: at(-1.15, 0.3, z), forward: f, width: 0.32 * k, depth: 1.1 * k, height: 0.38 * k, shade)
    }
    beam(at(-2.45, 0.55, 0.6), at(-1.9, 0.35, 0.98), width: 0.13 * k, depth: 0.13 * k, side: up, shade)
    beam(at(-1.9, 0.35, 0.98), at(-0.7, 0.36, 0.98), width: 0.12 * k, depth: 0.12 * k, side: up, shade)
    mesh.ball(center: at(-0.65, 0.42, 0.98), radius: 0.12 * k, sides: 5, shade * 0.85)
    // Neck and head.
    mesh.block(base: at(1.0, 1.8), forward: f, width: 0.75 * k, depth: 0.7 * k, height: 0.45 * k, body)
    mesh.block(base: at(1.25, 2.12), forward: f, width: 0.74 * k, depth: 0.72 * k, height: 0.82 * k, body * 1.04)
    // Nemes: a striped cap and lappets falling to the chest, gold and lapis.
    let bands = 5
    for j in 0 ..< bands {
      let t0 = Float(j) / Float(bands), t1 = Float(j + 1) / Float(bands)
      let c = j % 2 == 0 ? EgyptTone.gold : EgyptTone.lapis
      for z: Float in [-1, 1] {
        func lap(_ t: Float) -> [Vec3] {
          let y = 2.95 - 1.15 * t
          let zi = 0.37 + 0.08 * t, zo = 0.52 + 0.3 * t
          return [at(0.9, y, z * zi), at(1.42, y, z * zi), at(1.42, y, z * zo), at(0.9, y, z * zo)]
        }
        mesh.hexahedron(bottom: lap(t1), top: lap(t0), c, jitter: 0)
      }
      // The back of the headdress, banded the same way.
      let y = 2.95 - 0.7 * t1
      mesh.block(base: at(0.82, y), forward: f, width: 0.95 * k, depth: 0.42 * k, height: 0.7 * k / Float(bands), c,
                 jitter: 0)
    }
    mesh.block(base: at(1.2, 2.9), forward: f, width: 0.92 * k, depth: 0.85 * k, height: 0.2 * k, EgyptTone.gold,
               jitter: 0)
    mesh.block(base: at(1.15, 3.1), forward: f, width: 0.72 * k, depth: 0.7 * k, height: 0.12 * k, EgyptTone.lapis,
               jitter: 0)
    // Face: eyes, brows, nose, mouth, a cobra on the brow and a plaited beard.
    let face = 1.62
    for z: Float in [-0.17, 0.17] {
      mesh.block(base: at(Float(face), 2.6, z), forward: f, width: 0.17 * k, depth: 0.04 * k, height: 0.07 * k,
                 Tone.window, jitter: 0)
      mesh.block(base: at(Float(face), 2.72, z), forward: f, width: 0.2 * k, depth: 0.03 * k, height: 0.04 * k,
                 EgyptTone.lapis, jitter: 0)
    }
    mesh.block(base: at(Float(face), 2.36, 0), forward: f, width: 0.13 * k, depth: 0.12 * k, height: 0.2 * k, body * 0.95)
    mesh.block(base: at(Float(face), 2.24, 0), forward: f, width: 0.24 * k, depth: 0.03 * k, height: 0.035 * k,
               body * 0.6, jitter: 0)
    mesh.cone(base: at(Float(face) - 0.02, 2.95), radius: 0.07 * k, height: 0.24 * k, sides: 4, EgyptTone.gold)
    mesh.block(base: at(1.5, 1.82), forward: f, width: 0.16 * k, depth: 0.14 * k, height: 0.32 * k, EgyptTone.lapis)
    mesh.block(base: at(1.5, 1.78), forward: f, width: 0.2 * k, depth: 0.18 * k, height: 0.06 * k, EgyptTone.gold,
               jitter: 0)
    _ = i
  }

  // MARK: Temple

  /// A pylon gate where the stroke starts, then a hall of papyrus columns on a platform down the stroke.
  mutating func egyptTemple() {
    let total = path.groundLength
    guard total > 1.0 * u else { return }
    let up = CastleMesh.up
    let pts = path.resampled(spacing: 0.5 * u)
    let dirs = Self.headings(pts)
    let floorY: Float = 0.3 * u
    let W: Float = 2.4 * u
    // Platform with a step all round.
    for i in 0 ..< pts.count - 1 {
      let a = pts[i], b = pts[i + 1]
      let sa = CastleMesh.right(of: dirs[i]), sb = CastleMesh.right(of: dirs[i + 1])
      let top = EgyptTone.sand * (0.97 + 0.06 * stable(3300, i))
      strip(a - sa * W + up * floorY, b - sb * W + up * floorY, b + sb * W + up * floorY, a + sa * W + up * floorY, top,
            outward: up)
      for z: Float in [-1, 1] {
        strip(a + sa * (z * W) + up * floorY, b + sb * (z * W) + up * floorY, b + sb * (z * W) - up * (0.1 * u),
              a + sa * (z * W) - up * (0.1 * u), EgyptTone.sand * 0.8, outward: sa * z)
        strip(a + sa * (z * (W + 0.35 * u)) + up * (0.12 * u), b + sb * (z * (W + 0.35 * u)) + up * (0.12 * u),
              b + sb * (z * (W + 0.35 * u)) - up * (0.1 * u), a + sa * (z * (W + 0.35 * u)) - up * (0.1 * u),
              EgyptTone.sand * 0.75, outward: sa * z)
        strip(a + sa * (z * W) + up * (0.12 * u), b + sb * (z * W) + up * (0.12 * u),
              b + sb * (z * (W + 0.35 * u)) + up * (0.12 * u), a + sa * (z * (W + 0.35 * u)) + up * (0.12 * u),
              EgyptTone.sand * 0.9, outward: up)
      }
    }
    // Columns in two rows, architraves along them and lintels across.
    let start: Float = total > 4 * u ? 2.4 * u : 0.8 * u
    let cols = CastlePath.stations(along: pts, step: 2.0 * u, start: start)
    var tops: [[Vec3]] = [[], []]
    for (i, st) in cols.enumerated() {
      let s = CastleMesh.right(of: st.dir)
      for (r, z) in [Float(-1), Float(1)].enumerated() {
        let base = st.p + s * (z * 1.55 * u) + up * floorY
        tops[r].append(egyptColumn(at: base, index: i * 2 + r))
      }
      beam(tops[0][i] + up * (0.2 * u), tops[1][i] + up * (0.2 * u), width: 0.5 * u, depth: 0.4 * u, side: st.dir,
           main * 0.92)
      if mesh.isFull { return }
    }
    for r in 0 ..< 2 {
      for (a, b) in zip(tops[r], tops[r].dropFirst()) {
        let out = CastleMesh.right(of: CastleMesh.horizontal(b - a)) * (r == 0 ? -1 : 1)
        beam(a + up * (0.25 * u), b + up * (0.25 * u), width: 0.7 * u, depth: 0.5 * u, side: out, main * 0.95)
        // A painted frieze and a cornice on the outside.
        beam(a + up * (0.25 * u) + out * (0.36 * u), b + up * (0.25 * u) + out * (0.36 * u), width: 0.03 * u,
             depth: 0.16 * u, side: out, EgyptTone.lapis)
        beam(a + up * (0.6 * u) + out * (0.12 * u), b + up * (0.6 * u) + out * (0.12 * u), width: 0.95 * u,
             depth: 0.18 * u, side: out, main * 1.05)
      }
    }
    if total > 4 * u { egyptPylon(at: pts[0] + up * floorY, along: dirs[0]) }
  }

  /// One papyrus column on `base`: shaft, painted bands, an open bell capital and an abacus. Returns the top.
  mutating func egyptColumn(at base: Vec3, index i: Int) -> Vec3 {
    let up = CastleMesh.up
    let h: Float = 3.0 * u
    let ph = stable(3310, 0) * .pi
    mesh.prism(base: base - up * (0.05 * u), r0: 0.52 * u, r1: 0.5 * u, height: 0.22 * u, sides: 8, phase: ph,
               main * 0.9)
    mesh.prism(base: base + up * (0.17 * u), r0: 0.4 * u, r1: 0.33 * u, height: h, sides: 8, phase: ph, main,
               topCap: false, jitter: 0.04)
    for (j, c) in [EgyptTone.lapis, EgyptTone.ochre, EgyptTone.gold].enumerated() {
      let y = h * 0.74 + Float(j) * 0.17 * u
      let r = 0.4 * u - 0.07 * u * (y / h) + 0.015 * u
      mesh.prism(base: base + up * (0.17 * u + y), r0: r, r1: r, height: 0.1 * u, sides: 8, phase: ph, c, topCap: false,
                 jitter: 0)
    }
    let cap = base + up * (0.17 * u + h)
    mesh.prism(base: cap, r0: 0.33 * u, r1: 0.64 * u, height: 0.6 * u, sides: 8, phase: ph, EgyptTone.turquoise * 0.95,
               jitter: 0.04)
    mesh.prism(base: cap + up * (0.5 * u), r0: 0.65 * u, r1: 0.66 * u, height: 0.1 * u, sides: 8, phase: ph,
               EgyptTone.gold, capColor: main)
    mesh.block(base: cap + up * (0.6 * u), forward: Vec3(cos(ph), 0, sin(ph)), width: 0.62 * u, depth: 0.62 * u,
               height: 0.22 * u, main * 0.9)
    _ = i
    return cap + up * (0.82 * u)
  }

  /// Twin battered towers either side of a gate, facing back along `d`, with flagpoles and a winged sun.
  mutating func egyptPylon(at p: Vec3, along d: Vec3) {
    let up = CastleMesh.up
    let s = CastleMesh.right(of: d)
    let f = -d
    let H: Float = 5.4 * u
    for z: Float in [-1, 1] {
      let c = p + s * (z * 2.75 * u)
      func ring(_ hx: Float, _ hz: Float, _ y: Float) -> [Vec3] {
        [c - s * hx - d * hz + up * y, c + s * hx - d * hz + up * y, c + s * hx + d * hz + up * y,
         c - s * hx + d * hz + up * y]
      }
      mesh.hexahedron(bottom: ring(1.65 * u, 0.9 * u, -0.3 * u), top: ring(1.25 * u, 0.62 * u, H), main,
                      topColor: main * 1.05, jitter: 0.03)
      // Torus moulding and cornice.
      mesh.hexahedron(bottom: ring(1.28 * u, 0.65 * u, H), top: ring(1.45 * u, 0.82 * u, H + 0.45 * u), main * 1.06,
                      topColor: main * 1.1, jitter: 0)
      // A painted panel on the front: the pharaoh in lapis and ochre.
      let front = c + f * (0.78 * u) + up * (2.4 * u)
      mesh.block(base: front - up * (1.3 * u), forward: f, width: 1.5 * u, depth: 0.05 * u, height: 2.6 * u,
                 EgyptTone.ochre * 0.85, jitter: 0)
      mesh.block(base: front - up * (1.0 * u), forward: f, width: 0.36 * u, depth: 0.08 * u, height: 1.4 * u,
                 EgyptTone.lapis, jitter: 0)
      mesh.block(base: front + up * (0.45 * u), forward: f, width: 0.26 * u, depth: 0.08 * u, height: 0.32 * u,
                 EgyptTone.gold, jitter: 0)
      mesh.block(base: front + up * (0.1 * u) + s * (0.25 * u), forward: f, width: 0.4 * u, depth: 0.08 * u,
                 height: 0.08 * u, EgyptTone.gold, jitter: 0)
      // Flagpoles in niches, pennants flying.
      for x: Float in [-0.55, 0.55] {
        let foot = c + s * (x * u) + f * (1.0 * u)
        beam(foot - up * (0.2 * u), foot + up * (H + 1.8 * u), width: 0.1 * u, depth: 0.1 * u, side: s, Tone.darkWood)
        let flag = x * z < 0 ? EgyptTone.ochre : SIMD3<Float>(0.95, 0.93, 0.86)
        pennant(on: foot + up * (H + 0.6 * u), toward: s * z, height: 1.1 * u, flag)
      }
    }
    // The gate: jambs, lintel and a winged sun disc.
    for z: Float in [-1, 1] {
      mesh.block(base: p + s * (z * 1.0 * u) - up * (0.1 * u), forward: d, width: 0.35 * u, depth: 1.2 * u,
                 height: 3.6 * u, main * 0.95)
    }
    mesh.block(base: p + up * (3.5 * u), forward: d, width: 2.5 * u, depth: 1.3 * u, height: 0.7 * u, main * 0.97,
               topColor: main * 1.05)
    let sun = p + f * (0.66 * u) + up * (3.85 * u)
    mesh.cylinder(sun, sun + f * (0.06 * u), r0: 0.2 * u, r1: 0.2 * u, sides: 10, EgyptTone.gold)
    for z: Float in [-1, 1] {
      mesh.face([sun + s * (z * 0.18 * u) + up * (0.12 * u), sun + s * (z * 1.05 * u) + up * (0.18 * u),
                 sun + s * (z * 0.95 * u) - up * (0.05 * u), sun + s * (z * 0.18 * u) - up * (0.12 * u)],
                EgyptTone.lapis, outward: f, jitter: 0)
    }
  }

  // MARK: Palms

  /// A tap makes an oasis: a pool ringed by palms. A stroke plants a row of date palms, fronds in the brush colour.
  mutating func egyptPalms() {
    let up = CastleMesh.up
    if path.groundLength <= 0.3 * u {
      let c = path.first
      let R: Float = 1.7 * u
      let n = 12
      let ring = (0 ..< n).map { k -> Vec3 in
        let a = 2 * Float.pi * Float(k) / Float(n)
        return c + Vec3(cos(a), 0, sin(a)) * (R * (0.85 + 0.25 * stable(3400, k)))
      }
      let water = c + up * (0.06 * u)
      for k in 0 ..< n {
        let a = ring[k], b = ring[(k + 1) % n]
        mesh.face([water, a + up * (0.06 * u), b + up * (0.06 * u)], EgyptTone.water * (0.95 + 0.1 * stable(3401, k)),
                  outward: up, jitter: 0)
        let oa = c + (a - c) * 1.45, ob = c + (b - c) * 1.45
        strip(a + up * (0.06 * u), b + up * (0.06 * u), ob + up * (0.14 * u), oa + up * (0.14 * u),
              EgyptTone.field * (0.9 + 0.15 * stable(3402, k)), outward: up)
        let fa = c + (a - c) * 1.8, fb = c + (b - c) * 1.8
        strip(oa + up * (0.14 * u), ob + up * (0.14 * u), fb - up * (0.08 * u), fa - up * (0.08 * u),
              EgyptTone.sand * 0.95, outward: up)
        strip(a - up * (0.1 * u), b - up * (0.1 * u), b + up * (0.06 * u), a + up * (0.06 * u), EgyptTone.mud,
              outward: c - a)
      }
      for j in 0 ..< 4 {
        let a = stable(3403, 0) * 6 + Float(j) * 1.65
        let r = R * (1.55 + 0.3 * stable(3404, j))
        egyptPalm(at: c + Vec3(cos(a), 0, sin(a)) * r, scale: 1 - 0.12 * Float(j % 2), index: j, lean: c)
      }
      // Reeds at the water's edge.
      for j in 0 ..< 6 {
        let a = stable(3405, j) * 2 * .pi
        let q = c + Vec3(cos(a), 0, sin(a)) * (R * 0.95)
        mesh.cylinder(q, q + up * ((0.6 + 0.4 * stable(3406, j)) * u), r0: 0.05 * u, r1: 0, sides: 3,
                      EgyptTone.papyrus * 0.85, caps: false)
      }
      return
    }
    for (i, st) in stationsAlong(step: 2.4 * u, jitter: 0.6 * u, kind: 3410).enumerated() {
      egyptPalm(at: st.p, scale: 1, index: i, lean: nil)
      if stable(3411, i) < 0.45 {
        let a = stable(3412, i) * 2 * .pi
        let q = st.p + Vec3(cos(a), 0, sin(a)) * (0.6 * u)
        mesh.ball(center: q + up * (0.1 * u), radius: 0.26 * u, sides: 5, phase: a, main * 0.75)
      }
      if mesh.isFull { break }
    }
  }

  /// A date palm on `p`: a scaly, gently leaning trunk, drooping fronds and clusters of dates. `lean` is a point it
  /// leans away from (an oasis pool leans its palms outwards... and over the water when nil is not given).
  mutating func egyptPalm(at p: Vec3, scale sc: Float, index i: Int, lean: Vec3?) {
    let up = CastleMesh.up
    let h = u * sc * (3.3 + 1.6 * stable(3420, i))
    let spin = stable(3421, i) * 2 * .pi
    var ld = Vec3(cos(spin * 1.7), 0, sin(spin * 1.7))
    if let lean { ld = CastleMesh.horizontal(lean - p) }
    let bend = h * (0.12 + 0.12 * stable(3422, i))
    func trunk(_ t: Float) -> Vec3 { p + ld * (bend * t * t) + up * (h * t) }
    let segs = 7
    for j in 0 ..< segs {
      let t0 = Float(j) / Float(segs), t1 = Float(j + 1) / Float(segs)
      let r = u * sc * (0.24 - 0.07 * t0)
      let a = j == 0 ? trunk(t0) - up * (0.1 * u) : trunk(t0)
      mesh.cylinder(a, trunk(t1) + up * (0.02 * u), r0: r * 1.12, r1: r * 0.86, sides: 6, phase: spin,
                    EgyptTone.trunk * (j % 2 == 0 ? 1 : 0.88), capColor: EgyptTone.trunk * 0.7)
    }
    let top = trunk(1)
    mesh.ball(center: top + up * (0.05 * u), radius: 0.28 * u * sc, sides: 6, phase: spin, EgyptTone.trunk * 0.8)
    // Fronds: arching, leaflets folded into a V.
    let nf = 9
    let L = u * sc * (2.0 + 0.4 * stable(3423, i))
    for k in 0 ..< nf {
      let a = spin + 2 * Float.pi * (Float(k) + 0.3 * stable(3424, i * 16 + k)) / Float(nf)
      let dir = Vec3(cos(a), 0, sin(a))
      let side = CastleMesh.right(of: dir)
      let lift = 0.55 + 0.35 * stable(3425, i * 16 + k)
      let len = L * (0.85 + 0.25 * stable(3426, i * 16 + k))
      func rib(_ t: Float) -> Vec3 { top + dir * (len * t) + up * (len * (lift * t - 0.95 * t * t)) }
      let green = main * (0.82 + 0.28 * stable(3427, i * 16 + k))
      let ts: [Float] = [0, 0.3, 0.62, 1]
      for j in 0 ..< ts.count - 1 {
        let wa = 0.42 * u * sc * sin(.pi * min(1, ts[j] * 1.15 + 0.08)), wb = 0.42 * u * sc * sin(.pi * min(1, ts[j + 1] * 1.15 + 0.08))
        let a0 = rib(ts[j]), a1 = rib(ts[j + 1])
        let droopA = up * (-wa * 0.45), droopB = up * (-wb * 0.45)
        mesh.doubleFace([a0, a1, a1 + side * wb + droopB, a0 + side * wa + droopA], green)
        mesh.doubleFace([a0, a0 - side * wa + droopA, a1 - side * wb + droopB, a1], green * 0.9)
      }
    }
    // Dates.
    for k in 0 ..< 3 {
      let a = spin + Float(k) * 2.2 + 0.5
      let q = top + Vec3(cos(a), 0, sin(a)) * (0.32 * u * sc) - up * (0.35 * u * sc)
      mesh.ball(center: q, radius: 0.17 * u * sc, sides: 5, phase: a, EgyptTone.dates * (0.9 + 0.15 * stable(3428, k)))
    }
  }

  // MARK: Dunes

  /// Rolling dunes along the crest you draw: gentle windward slopes, steep slip faces, a camel caravan at their foot.
  mutating func egyptDunes() {
    let up = CastleMesh.up
    let tap = path.groundLength < 1.0 * u
    var pts: [Vec3]
    if tap {
      let d = CastleMesh.right(of: facing)
      pts = (0 ... 12).map { path.first + d * ((Float($0) - 6) * 0.6 * u) }
    } else {
      pts = path.resampled(spacing: 0.6 * u)
    }
    let dirs = Self.headings(pts)
    let n = pts.count
    guard n >= 2 else { return }
    let xs: [Float] = [-3.6, -2.8, -2.1, -1.5, -1.0, -0.55, -0.2, 0, 0.35, 0.8, 1.3, 1.9, 2.5].map { $0 * u }
    var len: [Float] = [0]
    for i in 1 ..< n { len.append(len[i - 1] + simd_length(CastlePath.flat(pts[i] - pts[i - 1]))) }
    let total = len[n - 1]
    func height(_ i: Int, _ x: Float) -> Float {
      let crest = (smoothNoise(3500, i, width: 3) - 0.5) * 1.3 * u
      let wave = 0.5 + 0.5 * sin(len[i] / (2.2 * u) + stable(3501, 0) * 6)
      let ends = min(1, min(len[i], total - len[i]) / (2.0 * u))
      let amp = u * (0.7 + 1.0 * wave + 0.6 * smoothNoise(3502, i, width: 2)) * ends * ends * (3 - 2 * ends)
      let xr = x - crest
      let t = xr <= 0 ? max(0, 1 + xr / (3.0 * u)) : max(0, 1 - xr / (1.25 * u))
      let prof = xr <= 0 ? t * t * (3 - 2 * t) : t
      return amp * prof - 0.12 * u
    }
    var grid: [[Vec3]] = []
    var crests: [Int] = []
    for i in 0 ..< n {
      let s = CastleMesh.right(of: dirs[i])
      grid.append(xs.map { pts[i] + s * $0 + up * height(i, $0) })
      let crest = (smoothNoise(3500, i, width: 3) - 0.5) * 1.3 * u
      crests.append(xs.firstIndex { $0 > crest } ?? xs.count - 1)
    }
    for i in 0 ..< n - 1 {
      for j in 0 ..< xs.count - 1 {
        let a = grid[i][j], b = grid[i + 1][j], c = grid[i + 1][j + 1], d = grid[i][j + 1]
        let slip = j >= crests[i]
        let tone = main * (slip ? 0.86 : 1.0) * (0.95 + 0.08 * stable(3503, i * 16 + j))
        mesh.face([a, b, c], tone, outward: up, jitter: 0.02)
        mesh.face([a, c, d], tone * 0.98, outward: up, jitter: 0.02)
      }
      // Ripples on the windward side.
      if i % 2 == 0 {
        let j = 2 + Int(stable(3504, i) * 3)
        let p = (grid[i][j] + grid[i + 1][j]) / 2 + up * (0.02 * u)
        let q = (grid[i][j + 1] + grid[i + 1][j + 1]) / 2 + up * (0.02 * u)
        beam(p, q, width: 0.06 * u, depth: 0.03 * u, side: dirs[i], main * 1.12)
      }
      if mesh.isFull { return }
    }
    // Dry scrub and stones on the flats.
    for i in stride(from: 1, to: n - 1, by: 3) where stable(3505, i) < 0.35 {
      let s = CastleMesh.right(of: dirs[i])
      let p = pts[i] + s * (stable(3506, i) < 0.5 ? -3.9 * u : 2.9 * u)
      for k in 0 ..< 4 {
        let a = Float(k) * 1.6 + stable(3507, i)
        mesh.cylinder(p, p + Vec3(cos(a), 0, sin(a)) * (0.25 * u) + up * (0.45 * u), r0: 0.04 * u, r1: 0, sides: 3,
                      EgyptTone.trunk * 0.9, caps: false)
      }
    }
    // A caravan walking along the windward foot.
    let camels = tap ? 1 : min(3, max(1, Int(total / (5 * u))))
    let route = pts.map { $0 }
    for c in 0 ..< camels {
      let at = (tap ? 0.5 : 0.62) * total - Float(c) * 2.6 * u
      guard at > 0 else { break }
      let a = Self.point(along: route, at: at), b = Self.point(along: route, at: at + 0.5 * u)
      let d = CastleMesh.horizontal(b - a)
      egyptCamel(at: a - CastleMesh.right(of: d) * (4.4 * u), heading: d, index: c)
    }
  }

  mutating func egyptCamel(at p: Vec3, heading d: Vec3, index i: Int) {
    let up = CastleMesh.up
    let s = CastleMesh.right(of: d)
    let k = u * 0.9
    let coat = EgyptTone.camel * (0.92 + 0.14 * stable(3510, i))
    func at(_ x: Float, _ y: Float, _ z: Float = 0) -> Vec3 { p + d * (x * k) + up * (y * k) + s * (z * k) }
    let stride = (stable(3511, i) - 0.5) * 0.4
    for (x, z, sw) in [(Float(0.6), Float(-0.2), stride), (0.6, 0.2, -stride), (-0.6, -0.2, -stride), (-0.6, 0.2, stride)] {
      beam(at(x, 1.55, z), at(x + sw, 0.1, z), width: 0.13 * k, depth: 0.15 * k, side: s, coat * 0.9)
      mesh.block(base: at(x + sw, -0.05, z), forward: d, width: 0.2 * k, depth: 0.26 * k, height: 0.12 * k, coat * 0.7,
                 jitter: 0)
    }
    mesh.block(base: at(0, 1.35), forward: d, width: 0.6 * k, depth: 1.7 * k, height: 0.55 * k, coat)
    mesh.prism(base: at(-0.1, 1.85), r0: 0.42 * k, r1: 0.12 * k, height: 0.55 * k, sides: 6, coat * 1.05)
    // A striped blanket over the hump and a tassel.
    let blanket = i % 2 == 0 ? EgyptTone.ochre : EgyptTone.lapis
    mesh.block(base: at(-0.1, 1.78), forward: d, width: 0.66 * k, depth: 0.9 * k, height: 0.14 * k, blanket, jitter: 0)
    mesh.block(base: at(-0.1, 1.5), forward: d, width: 0.64 * k, depth: 0.7 * k, height: 0.3 * k, EgyptTone.gold * 0.9,
               jitter: 0)
    // Neck down and forward, then up to the head.
    beam(at(0.75, 1.7), at(1.25, 1.55), width: 0.26 * k, depth: 0.32 * k, side: s, coat)
    beam(at(1.2, 1.5), at(1.45, 2.35), width: 0.22 * k, depth: 0.26 * k, side: s, coat)
    beam(at(1.35, 2.35), at(1.85, 2.25), width: 0.24 * k, depth: 0.26 * k, side: s, coat * 1.04)
    for z: Float in [-0.08, 0.08] {
      mesh.cone(base: at(1.38, 2.45, z), radius: 0.05 * k, height: 0.12 * k, sides: 4, coat * 0.85, bottomCap: false)
    }
    beam(at(-0.85, 1.75), at(-1.0, 1.15), width: 0.07 * k, depth: 0.07 * k, side: s, coat * 0.75)
  }

  // MARK: Felucca

  /// Nile sailing boats with a tall lateen sail in the brush colour; a stroke sends a fleet the way you drew.
  mutating func egyptFeluccas() {
    for (i, st) in egyptStations(step: 6 * u, jitter: 0.6 * u, kind: 3600).enumerated() {
      egyptFelucca(at: st.p, heading: st.dir, index: i)
      if mesh.isFull { break }
    }
  }

  mutating func egyptFelucca(at c: Vec3, heading d: Vec3, index i: Int) {
    let up = CastleMesh.up
    let s = CastleMesh.right(of: d)
    let L: Float = 4.6 * u
    let B: Float = 0.8 * u
    let ts: [Float] = [-1, -0.8, -0.5, -0.15, 0.2, 0.55, 0.82, 1]
    func hw(_ t: Float) -> Float { B * pow(max(0, 1 - t * t), 0.55) + 0.04 * u }
    func sheer(_ t: Float) -> Float { 0.6 * u + 0.3 * u * t * t + (t > 0 ? 0.25 * u * t * t * t : 0) }
    func keel(_ t: Float) -> Float { -0.1 * u + 0.4 * u * t * t }
    func pt(_ t: Float, _ z: Float, _ y: Float) -> Vec3 { c + d * (t * L / 2) + s * z + up * y }
    let band = i % 2 == 0 ? EgyptTone.turquoise : EgyptTone.lapis
    for j in 0 ..< ts.count - 1 {
      let a = ts[j], b = ts[j + 1]
      for z: Float in [-1, 1] {
        let out = s * z
        let da = pt(a, z * hw(a), sheer(a)), db = pt(b, z * hw(b), sheer(b))
        let ma = pt(a, z * hw(a) * 0.97, sheer(a) - 0.2 * u), mb = pt(b, z * hw(b) * 0.97, sheer(b) - 0.2 * u)
        let ka = pt(a, z * hw(a) * 0.4, keel(a)), kb = pt(b, z * hw(b) * 0.4, keel(b))
        strip(da, db, mb, ma, band, outward: out + up * 0.2)
        strip(ma, mb, kb, ka, EgyptTone.hull * (0.95 + 0.05 * stable(3601, j)), outward: out - up * 0.3)
      }
      let kal = pt(a, -hw(a) * 0.4, keel(a)), kar = pt(a, hw(a) * 0.4, keel(a))
      let kbl = pt(b, -hw(b) * 0.4, keel(b)), kbr = pt(b, hw(b) * 0.4, keel(b))
      strip(kal, kbl, kbr, kar, EgyptTone.hull * 0.7, outward: -up)
      // Deck boards, a little below the gunwale.
      let y0 = sheer(a) - 0.12 * u, y1 = sheer(b) - 0.12 * u
      strip(pt(a, -hw(a) * 0.95, y0), pt(b, -hw(b) * 0.95, y1), pt(b, hw(b) * 0.95, y1), pt(a, hw(a) * 0.95, y0),
            Tone.wood * 1.15, outward: up)
    }
    // Stem and stern posts.
    beam(pt(1, 0, sheer(1) - 0.1 * u), pt(1.06, 0, sheer(1) + 0.35 * u), width: 0.1 * u, depth: 0.1 * u, side: s,
         Tone.darkWood)
    // A rudder and tiller.
    beam(pt(-1.0, 0, sheer(-1)), pt(-1.08, 0, -0.05 * u), width: 0.06 * u, depth: 0.35 * u, side: s, Tone.darkWood)
    beam(pt(-1.0, 0, sheer(-1) + 0.05 * u), pt(-0.75, 0, sheer(-1) + 0.2 * u), width: 0.05 * u, depth: 0.05 * u,
         side: s, Tone.wood)
    // Mast, yard rising steeply aft, a boom along the foot, and the sail between them.
    let mastFoot = pt(0.4, 0, sheer(0.4) - 0.12 * u)
    let mastTop = pt(0.42, 0, 3.4 * u)
    beam(mastFoot, mastTop, width: 0.12 * u, depth: 0.12 * u, side: s, Tone.darkWood)
    let tack = pt(1.05, 0, 1.15 * u)
    let peak = pt(-0.85, 0, 6.6 * u)
    let clew = pt(-0.78, 0, 1.25 * u)
    beam(tack, peak, width: 0.08 * u, depth: 0.08 * u, side: s, Tone.darkWood)
    beam(tack, clew, width: 0.07 * u, depth: 0.07 * u, side: up, Tone.wood)
    let belly = s * (0.45 * u)
    let mid = (tack + peak + clew) / 3 + belly
    let yardMid = (tack + peak) / 2 + belly * 0.3
    let footMid = (tack + clew) / 2 + belly * 0.4
    let leech = (peak + clew) / 2 + belly * 0.5
    let sail = main
    mesh.doubleFace([tack, yardMid, mid], sail * 1.02)
    mesh.doubleFace([yardMid, peak, mid], sail * 0.97)
    mesh.doubleFace([peak, leech, mid], sail * 0.93)
    mesh.doubleFace([leech, clew, mid], sail * 0.96)
    mesh.doubleFace([clew, footMid, mid], sail)
    mesh.doubleFace([footMid, tack, mid], sail * 1.04)
    // Rigging: a forestay and a sheet.
    beam(mastTop, pt(1.0, 0, sheer(1)), width: 0.025 * u, depth: 0.025 * u, side: s, Tone.dirt)
    beam(clew, pt(-0.85, 0, sheer(-0.85)), width: 0.025 * u, depth: 0.025 * u, side: s, Tone.dirt)
    mesh.prism(base: mastTop, r0: 0.08 * u, r1: 0.0, height: 0.25 * u, sides: 4, EgyptTone.gold)
    // A pennant at the masthead.
    let tip = peak + up * (0.05 * u)
    mesh.doubleFace([tip, tip - (peak - tack) * 0.08, tip - d * (0.7 * u) - up * (0.1 * u)], EgyptTone.ochre)
  }

  // MARK: Nile

  /// The river: water in the brush colour, mud banks, a green strip of fields, then sand. Papyrus, lotus, palms, a
  /// shaduf lifting water and a crocodile basking on the bank.
  mutating func egyptNile() {
    guard path.groundLength > 1 * u else { return }
    let up = CastleMesh.up
    let pts = path.resampled(spacing: 0.6 * u)
    let dirs = Self.headings(pts)
    let n = pts.count
    let half: [Float] = (0 ..< n).map { i in u * (1.6 + 0.6 * smoothNoise(3700, i, width: 3)) }
    let waterY: Float = 0.12 * u, bank: Float = 0.32 * u
    func at(_ i: Int, _ x: Float, _ y: Float) -> Vec3 { pts[i] + CastleMesh.right(of: dirs[i]) * x + up * y }
    let croc = n > 8 ? 2 + Int(stable(3701, 0) * Float(n - 6)) : -1
    let shaduf = n > 12 ? (croc + n / 2) % (n - 4) + 2 : -1
    for i in 0 ..< n - 1 {
      let j = i + 1
      let w0 = main * (0.93 + 0.1 * stable(3702, i * 2)), w1 = main * (0.93 + 0.1 * stable(3702, i * 2 + 1))
      mesh.face([at(i, -half[i], waterY), at(j, -half[j], waterY), at(j, half[j], waterY)], w0, outward: up, jitter: 0)
      mesh.face([at(i, -half[i], waterY), at(j, half[j], waterY), at(i, half[i], waterY)], w1, outward: up, jitter: 0)
      for side: Float in [-1, 1] {
        let out = CastleMesh.right(of: dirs[i]) * side
        let a0 = at(i, side * half[i], 0), b0 = at(j, side * half[j], 0)
        let a1 = at(i, side * (half[i] + 0.4 * u), bank), b1 = at(j, side * (half[j] + 0.4 * u), bank)
        let a2 = at(i, side * (half[i] + 1.7 * u), bank), b2 = at(j, side * (half[j] + 1.7 * u), bank)
        let a3 = at(i, side * (half[i] + 2.5 * u), -0.05 * u), b3 = at(j, side * (half[j] + 2.5 * u), -0.05 * u)
        strip(a0, b0, b1, a1, EgyptTone.mud * (0.9 + 0.1 * stable(3703, i)), outward: -out + up)
        let fieldTone = EgyptTone.field * (i % 4 < 2 ? 1.0 : 0.88)
        strip(a1, b1, b2, a2, fieldTone, outward: up)
        strip(a2, b2, b3, a3, EgyptTone.sand * (0.92 + 0.08 * stable(3704, i)), outward: out + up)
      }
      // Ripples.
      if stable(3705, i) < 0.4 {
        let x = (stable(3706, i) - 0.5) * 1.3 * half[i]
        let c = at(i, x, waterY + 0.01 * u) + dirs[i] * (0.3 * u)
        let s = CastleMesh.right(of: dirs[i])
        let len = (0.5 + 0.5 * stable(3707, i)) * u
        mesh.face([c - dirs[i] * len - s * (0.04 * u), c + dirs[i] * len - s * (0.04 * u),
                   c + dirs[i] * len + s * (0.04 * u), c - dirs[i] * len + s * (0.04 * u)],
                  main * 1.4 + SIMD3(repeating: 0.12), outward: up, jitter: 0)
      }
      let side: Float = stable(3708, i) < 0.5 ? -1 : 1
      let r = stable(3709, i)
      if i == croc {
        egyptCrocodile(at: at(i, side * (half[i] + 0.15 * u), bank * 0.45), heading: dirs[i], index: i)
      } else if i == shaduf {
        egyptShaduf(at: at(i, side * (half[i] + 0.9 * u), bank), toward: CastleMesh.right(of: dirs[i]) * -side,
                    along: dirs[i])
      } else if r < 0.24 {
        // A clump of papyrus.
        for k in 0 ..< 5 {
          let base = at(i, side * (half[i] - 0.1 * u + 0.15 * u * Float(k % 3)), waterY) + dirs[i] * (Float(k) * 0.14 * u)
          let ht = (1.1 + 0.6 * stable(3710, i * 8 + k)) * u
          let tip = base + up * ht + dirs[i] * ((Float(k) - 2) * 0.1 * u)
          mesh.cylinder(base, tip, r0: 0.04 * u, r1: 0.03 * u, sides: 3, EgyptTone.papyrus * 0.85, caps: false)
          mesh.prism(base: tip - up * (0.05 * u), r0: 0.03 * u, r1: 0.26 * u, height: 0.24 * u, sides: 6,
                     EgyptTone.papyrus * 1.15, capColor: EgyptTone.papyrus * 1.3)
        }
      } else if r < 0.36 {
        // Lotus pads and a blue flower.
        let c = at(i, side * half[i] * 0.5, waterY + 0.015 * u)
        let pad = CastleMesh.ring(c, 0.3 * u, 7, r * 9)
        for k in 0 ..< 6 { mesh.face([c, pad[k], pad[k + 1]], EgyptTone.papyrus * 1.05, outward: up, jitter: 0) }
        mesh.cone(base: c + up * (0.01 * u), radius: 0.12 * u, height: 0.16 * u, sides: 6, SIMD3(0.55, 0.62, 0.95))
      } else if r < 0.46 {
        egyptPalm(at: at(i, side * (half[i] + 1.1 * u), bank), scale: 0.75, index: 100 + i, lean: at(i, 0, 0))
      }
      if mesh.isFull { return }
    }
  }

  mutating func egyptCrocodile(at p: Vec3, heading d0: Vec3, index i: Int) {
    let up = CastleMesh.up
    let d = simd_normalize(d0 + CastleMesh.right(of: d0) * ((stable(3720, i) - 0.5) * 0.6))
    let s = CastleMesh.right(of: d)
    let k = u * 0.85
    let skin = EgyptTone.croc
    func at(_ x: Float, _ y: Float, _ z: Float = 0) -> Vec3 { p + d * (x * k) + up * (y * k) + s * (z * k) }
    // Body segments tapering to the tail and the snout.
    let segs: [(Float, Float, Float)] = [(-2.4, 0.12, 0.1), (-1.8, 0.2, 0.17), (-1.1, 0.3, 0.24), (-0.3, 0.42, 0.3),
                                         (0.5, 0.44, 0.3), (1.1, 0.34, 0.24), (1.5, 0.22, 0.14), (2.3, 0.14, 0.08)]
    for (a, b) in zip(segs, segs.dropFirst()) {
      let ra = [at(a.0, 0, -a.1), at(a.0, 0, a.1), at(a.0, a.2, a.1 * 0.8), at(a.0, a.2, -a.1 * 0.8)]
      let rb = [at(b.0, 0, -b.1), at(b.0, 0, b.1), at(b.0, b.2, b.1 * 0.8), at(b.0, b.2, -b.1 * 0.8)]
      let mid = (at(a.0, a.2 * 0.5) + at(b.0, b.2 * 0.5)) / 2
      for q in 0 ..< 4 {
        let quad = [ra[q], rb[q], rb[(q + 1) % 4], ra[(q + 1) % 4]]
        let fc = quad.reduce(.zero, +) / 4
        strip(quad[0], quad[1], quad[2], quad[3], q == 2 ? skin * 1.1 : skin, outward: fc - mid)
      }
    }
    // Ridges along the back, eyes, legs.
    for x in stride(from: Float(-2.0), to: 0.9, by: 0.32) {
      let y: Float = x < -1.1 ? 0.2 + (x + 2.0) * 0.12 : 0.42
      mesh.cone(base: at(x, y), radius: 0.07 * k, height: 0.12 * k, sides: 4, skin * 0.75, bottomCap: false)
    }
    for z: Float in [-0.12, 0.12] {
      mesh.prism(base: at(1.35, 0.25, z), r0: 0.06 * k, r1: 0.05 * k, height: 0.08 * k, sides: 5, Tone.gold * 0.8)
    }
    for (x, z) in [(Float(0.7), Float(-1)), (0.7, 1), (-0.8, -1), (-0.8, 1)] {
      beam(at(x, 0.15, z * 0.28), at(x + 0.15, 0.05, z * 0.55), width: 0.12 * k, depth: 0.1 * k, side: d, skin * 0.9)
    }
  }

  /// A shaduf: a counterweighted pole on a frame, its bucket dipped towards the water.
  mutating func egyptShaduf(at p: Vec3, toward w: Vec3, along d: Vec3) {
    let up = CastleMesh.up
    for z: Float in [-0.4, 0.4] {
      beam(p + d * (z * u) - up * (0.1 * u), p + d * (z * u) + up * (2.0 * u), width: 0.14 * u, depth: 0.14 * u, side: d,
           EgyptTone.mud * 1.2)
    }
    let pivot = p + up * (2.0 * u)
    beam(pivot - d * (0.5 * u), pivot + d * (0.5 * u), width: 0.1 * u, depth: 0.1 * u, side: up, Tone.darkWood)
    let wet = pivot + w * (2.2 * u) - up * (0.6 * u)
    let dry = pivot - w * (1.1 * u) + up * (0.4 * u)
    beam(dry, wet, width: 0.08 * u, depth: 0.08 * u, side: d, Tone.wood)
    mesh.ball(center: dry - up * (0.1 * u), radius: 0.3 * u, sides: 6, EgyptTone.mud)
    beam(wet, wet - up * (1.2 * u), width: 0.025 * u, depth: 0.025 * u, side: d, Tone.dirt)
    mesh.prism(base: wet - up * (1.5 * u), r0: 0.14 * u, r1: 0.2 * u, height: 0.28 * u, sides: 7, EgyptTone.mud * 1.3,
               capColor: EgyptTone.water)
  }
}
