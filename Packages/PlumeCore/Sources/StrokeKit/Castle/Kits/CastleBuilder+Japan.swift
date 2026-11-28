// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// Cherry Blossom pieces: pagoda, torii gates, cherry trees, moon bridge, stone lanterns, zen garden, tea house and
// koi pond. The brush colour paints the main surface (lacquer, blossom, stone, sand, roof tiles, water); lacquer
// black, cedar, paper and moss come from the fixed tones below.

import simd
import PlumeMath

extension CastleBuilder {
  static let japanBuilders: [String: KitBuild] = [
    "japanPagoda": { $0.japanPagoda() },
    "japanTorii": { $0.japanTorii() },
    "japanSakura": { $0.japanSakura() },
    "japanBridge": { $0.japanBridge() },
    "japanLantern": { $0.japanLanterns() },
    "japanZenGarden": { $0.japanZenGarden() },
    "japanTeaHouse": { $0.japanTeaHouses() },
    "japanKoiPond": { $0.japanKoiPond() },
  ]

  enum JapanTone {
    static let lacquer = SIMD3<Float>(0.13, 0.12, 0.13)
    static let tile = SIMD3<Float>(0.29, 0.31, 0.36)
    static let cedar = SIMD3<Float>(0.52, 0.35, 0.22)
    static let plank = SIMD3<Float>(0.62, 0.46, 0.31)
    static let paper = SIMD3<Float>(0.97, 0.94, 0.86)
    static let clay = SIMD3<Float>(0.84, 0.75, 0.58)
    static let bronze = SIMD3<Float>(0.78, 0.60, 0.30)
    static let moss = SIMD3<Float>(0.38, 0.55, 0.27)
    static let bark = SIMD3<Float>(0.32, 0.22, 0.20)
    static let glow = SIMD3<Float>(1.0, 0.84, 0.48)
    static let rock = SIMD3<Float>(0.45, 0.44, 0.45)
    static let bamboo = SIMD3<Float>(0.50, 0.68, 0.30)
    static let red = SIMD3<Float>(0.86, 0.18, 0.13)
  }

  /// Which way an item of a row faces: towards the viewer for a tap, else out to the stroke's right.
  func japanFront(_ dir: Vec3) -> Vec3 { path.groundLength > 0.3 * u ? CastleMesh.right(of: dir) : -facing }

  // MARK: Shared parts

  /// A hipped roof with upswept corners. `c` is the centre at eave height; `ex`/`ez` the eave's half extents
  /// across (`s`) and along `f`, `ix`/`iz` those of the top ring `rise` higher, `wx`/`wz` the wall under the soffit.
  mutating func japanRoof(at c: Vec3, forward f: Vec3, eave ex: Float, _ ez: Float, top ix: Float, _ iz: Float,
                          wall wx: Float, _ wz: Float, rise: Float, lift: Float, _ color: SIMD3<Float>,
                          under: SIMD3<Float>, cap: Bool, hips: Bool = true) {
    let up = CastleMesh.up
    let f = CastleMesh.horizontal(f)
    let s = CastleMesh.right(of: f)
    let signs: [(Float, Float)] = [(1, 1), (-1, 1), (-1, -1), (1, -1)]
    func corner(_ k: Int, _ hx: Float, _ hz: Float, _ y: Float) -> Vec3 {
      let (a, b) = signs[k % 4]
      return c + s * (a * hx) + f * (b * hz) + up * y
    }
    let t: Float = 0.13 * u
    for k in 0 ..< 4 {
      let oA = corner(k, ex, ez, lift), oB = corner(k + 1, ex, ez, lift)
      let oM = (oA + oB) / 2 - up * lift
      let iA = corner(k, ix, iz, rise), iB = corner(k + 1, ix, iz, rise)
      let iM = (iA + iB) / 2
      let wA = corner(k, wx, wz, -t), wB = corner(k + 1, wx, wz, -t)
      let wM = (wA + wB) / 2
      let out = CastleMesh.horizontal(oM - c)
      let slope = out + up * 1.5
      let tone = color * (0.94 + 0.1 * stable(3001, k))
      mesh.face([oA, oM, iM], tone, outward: slope, jitter: 0)
      mesh.face([oA, iM, iA], tone, outward: slope, jitter: 0)
      mesh.face([oM, oB, iB], tone * 0.97, outward: slope, jitter: 0)
      mesh.face([oM, iB, iM], tone * 0.97, outward: slope, jitter: 0)
      let dn = up * t
      strip(oA, oM, oM - dn, oA - dn, color * 0.7, outward: out)
      strip(oM, oB, oB - dn, oM - dn, color * 0.7, outward: out)
      mesh.face([oA - dn, oM - dn, wM], under, outward: -up, jitter: 0)
      mesh.face([oA - dn, wM, wA], under, outward: -up, jitter: 0)
      mesh.face([oM - dn, oB - dn, wB], under * 0.95, outward: -up, jitter: 0)
      mesh.face([oM - dn, wB, wM], under * 0.95, outward: -up, jitter: 0)
      if hips {
        beam(oA + up * (0.05 * u), iA + up * (0.05 * u), width: 0.13 * u, depth: 0.13 * u, side: up, color * 0.72)
      }
    }
    if cap {
      mesh.face([corner(0, ix, iz, rise), corner(1, ix, iz, rise), corner(2, ix, iz, rise), corner(3, ix, iz, rise)],
                color * 0.8, outward: up, jitter: 0)
    }
  }

  /// A lattice paper panel (shoji) standing on `base` on a wall facing `out`.
  mutating func japanShoji(base: Vec3, facing out: Vec3, width w: Float, height h: Float, bars: Int = 2) {
    let up = CastleMesh.up
    let o = CastleMesh.horizontal(out)
    let r = CastleMesh.right(of: o)
    mesh.block(base: base, forward: o, width: w, depth: 0.05 * u, height: h, JapanTone.paper, jitter: 0.02)
    let front = base + o * (0.035 * u)
    let bar: Float = 0.045 * u
    for k in 0 ... bars + 1 {
      let x = -w / 2 + w * Float(k) / Float(bars + 1)
      mesh.block(base: front + r * x, forward: o, width: bar, depth: 0.03 * u, height: h, JapanTone.cedar * 0.75,
                 jitter: 0)
    }
    let rows = max(2, Int((h / (0.4 * u)).rounded()))
    for k in 0 ... rows {
      let y = h * Float(k) / Float(rows) - (k == rows ? bar : 0)
      mesh.block(base: front + up * y, forward: o, width: w, depth: 0.03 * u, height: bar, JapanTone.cedar * 0.75,
                 jitter: 0)
    }
  }

  /// The stroke's loop on the ground: its straightened outline at a common height, centre and mean radius.
  func japanLoop() -> (poly: [Vec3], centre: Vec3, radius: Float)? {
    guard path.groundLength > 2 * u else { return nil }
    var poly = path.straightened(spacing: 0.5 * u, tolerance: 0.2 * u)
    if poly.count > 3, simd_length(CastlePath.flat(poly[poly.count - 1] - poly[0])) < 1.2 * u { poly.removeLast() }
    guard poly.count >= 3 else { return nil }
    let y0 = poly.map(\.y).reduce(0, +) / Float(poly.count)
    var centre = poly.reduce(.zero, +) / Float(poly.count)
    centre.y = y0
    let flat = poly.map { Vec3($0.x, y0, $0.z) }
    let meanR = flat.map { simd_length(CastlePath.flat($0 - centre)) }.reduce(0, +) / Float(flat.count)
    guard meanR > 0.6 * u else { return nil }
    return (flat, centre, meanR)
  }

  /// A seeded point inside `poly` at least `margin` from its outline, or nil after a few tries.
  func japanInside(_ poly: [Vec3], centre: Vec3, radius: Float, margin: Float, kind: Int32, _ i: Int) -> Vec3? {
    for attempt in 0 ..< 6 {
      let a = stable(kind, i * 8 + attempt) * 2 * .pi
      let r = sqrt(stable(kind + 1, i * 8 + attempt)) * radius * 0.9
      let p = centre + Vec3(cos(a), 0, sin(a)) * r
      if Self.contains(poly, p, margin: margin) { return p }
    }
    return nil
  }

  // MARK: Pagoda

  /// A five-storey style pagoda as tall as the stroke: lacquered tiers in the brush colour under upswept tile roofs,
  /// bells at the eaves and a bronze finial with nine rings.
  mutating func japanPagoda() {
    guard let (b, H) = upright(minimum: 6 * u) else { return }
    let up = CastleMesh.up
    let f = -facing
    let s = CastleMesh.right(of: f)
    let tiers = max(3, min(7, Int((H / (2.0 * u)).rounded())))
    let baseH: Float = 0.75 * u
    let W0 = min(max(H * 0.1, 1.2 * u), 3.0 * u)
    let budget = H * 0.8 - baseH
    let tierH = budget / (Float(tiers) * 0.82 + 0.25)
    // Two-step stone platform with a stair to the door.
    mesh.block(base: b - up * (0.2 * u), forward: f, width: W0 * 2 + 1.8 * u, depth: W0 * 2 + 1.8 * u, height: 0.5 * u,
               Tone.stone * 0.82, topColor: Tone.stone * 0.92)
    mesh.block(base: b + up * (0.3 * u), forward: f, width: W0 * 2 + 0.9 * u, depth: W0 * 2 + 0.9 * u,
               height: 0.45 * u, Tone.stone * 0.9, topColor: Tone.stone)
    for k in 0 ..< 3 {
      mesh.block(base: b + f * (W0 + 0.45 * u + Float(3 - k) * 0.25 * u) - up * (0.2 * u), forward: f, width: 1.1 * u,
                 depth: 0.3 * u, height: (Float(k) + 1) * 0.31 * u, Tone.stone * 0.86)
    }
    var y = baseH
    var top = y
    for t in 0 ..< tiers {
      let w = W0 * (1 - 0.34 * Float(t) / Float(tiers))
      let wNext = W0 * (1 - 0.34 * Float(t + 1) / Float(tiers))
      let bodyH = tierH * (t == 0 ? 0.62 : 0.46)
      let base = b + up * y
      mesh.block(base: base, forward: f, width: 2 * w, depth: 2 * w, height: bodyH, main)
      // Corner posts and a white bracket band under the eave.
      for (a, c) in [(Float(1), Float(1)), (-1, 1), (-1, -1), (1, -1)] {
        mesh.block(base: base + s * (a * (w - 0.06 * u)) + f * (c * (w - 0.06 * u)), forward: f, width: 0.24 * u,
                   depth: 0.24 * u, height: bodyH, main * 0.72)
      }
      mesh.block(base: base + up * (bodyH - 0.22 * u), forward: f, width: 2 * w + 0.12 * u, depth: 2 * w + 0.12 * u,
                 height: 0.22 * u, JapanTone.paper * 0.92, jitter: 0)
      // A door between two lattice windows on every side; a balcony rail on the upper tiers.
      for o in [f, -f, s, -s] {
        let r = CastleMesh.right(of: o)
        let face0 = base + o * w
        let dh = min(bodyH * 0.72, bodyH - 0.35 * u)
        mesh.block(base: face0 + up * (0.05 * u), forward: o, width: w * 0.5, depth: 0.08 * u, height: dh,
                   JapanTone.lacquer, jitter: 0)
        for k in 0 ..< 2 {
          let x = (Float(k) - 0.5) * w * 0.48
          let stud = face0 + r * x + up * (0.05 * u + dh * 0.5) + o * (0.04 * u)
          mesh.block(base: stud, forward: o, width: 0.08 * u, depth: 0.04 * u, height: 0.08 * u, Tone.gold, jitter: 0)
        }
        if w > 1.1 * u {
          for side: Float in [-1, 1] {
            japanShoji(base: face0 + r * (side * w * 0.62) + up * (bodyH * 0.25), facing: o, width: w * 0.36,
                       height: bodyH * 0.45, bars: 1)
          }
        }
        if t > 0 {
          let rail = base + o * (w + 0.32 * u) + up * (0.45 * u)
          beam(rail - r * (w + 0.32 * u), rail + r * (w + 0.32 * u), width: 0.08 * u, depth: 0.08 * u, side: up,
               main * 0.85)
          for k in 0 ... 4 {
            let x = (Float(k) / 4 - 0.5) * 2 * (w + 0.3 * u)
            beam(rail + r * x - up * (0.45 * u), rail + r * x, width: 0.07 * u, depth: 0.07 * u, side: o, main * 0.85)
          }
        }
      }
      let eave = y + bodyH + 0.1 * u
      let rise = tierH * 0.36
      let lift = tierH * 0.2
      let outer = w + max(0.9 * u, w * 0.72)
      let last = t == tiers - 1
      let inner = last ? wNext * 0.32 : wNext * 0.92
      japanRoof(at: b + up * eave, forward: f, eave: outer, outer, top: inner, inner, wall: w, w, rise: rise,
                lift: lift, JapanTone.tile, under: main * 0.55, cap: last)
      // Bronze bells hanging from the four eave corners.
      for (a, c) in [(Float(1), Float(1)), (-1, 1), (-1, -1), (1, -1)] {
        let tip = b + up * (eave + lift - 0.13 * u) + s * (a * outer * 0.96) + f * (c * outer * 0.96)
        beam(tip, tip - up * (0.25 * u), width: 0.03 * u, depth: 0.03 * u, side: s, JapanTone.lacquer)
        mesh.prism(base: tip - up * (0.47 * u), r0: 0.12 * u, r1: 0.05 * u, height: 0.22 * u, sides: 6, JapanTone.bronze,
                   bottomCap: true)
      }
      if last {
        // Platform for the finial on the last roof.
        mesh.block(base: b + up * (eave + rise - 0.05 * u), forward: f, width: inner * 2 + 0.1 * u,
                   depth: inner * 2 + 0.1 * u, height: 0.3 * u, JapanTone.tile * 0.8)
        top = eave + rise + 0.25 * u
      }
      y = eave + rise * 0.72
    }
    // Sorin: a bronze mast with nine rings, a water-flame and a jewel.
    let mast = max(H - top, 1.4 * u)
    let m0 = b + up * top
    mesh.prism(base: m0, r0: 0.08 * u, r1: 0.06 * u, height: mast, sides: 6, JapanTone.bronze)
    mesh.prism(base: m0, r0: 0.3 * u, r1: 0.22 * u, height: 0.2 * u, sides: 8, JapanTone.bronze * 0.85)
    for k in 0 ..< 9 {
      let ty = top + 0.35 * u + Float(k) * mast * 0.06
      let rr = (0.24 - 0.008 * Float(k)) * u
      mesh.prism(base: b + up * ty, r0: rr, r1: rr, height: 0.05 * u, sides: 8, Tone.gold, bottomCap: true)
    }
    let flame = b + up * (top + mast * 0.75)
    for k in 0 ..< 4 {
      let a = Float(k) * .pi / 2
      let d = Vec3(cos(a), 0, sin(a))
      mesh.doubleFace([flame, flame + d * (0.22 * u) + up * (0.12 * u), flame + up * (0.34 * u)], Tone.gold * 0.9)
    }
    mesh.ball(center: b + up * (top + mast + 0.06 * u), radius: 0.13 * u, sides: 6, Tone.gold)
  }

  // MARK: Torii

  /// A tunnel of vermilion torii gates along the stroke (in the brush colour), black-capped, over a stone walk.
  mutating func japanTorii() {
    let gates = stationsAlong(step: 1.7 * u, jitter: 0, kind: 3101)
    let walk = SIMD3<Float>(0.76, 0.73, 0.68)
    for (i, st) in gates.enumerated() {
      let d = path.groundLength > 0.3 * u ? st.dir : CastleMesh.right(of: facing)
      let up = CastleMesh.up
      let s = CastleMesh.right(of: d)
      let p = st.p
      mesh.block(base: p - up * (0.08 * u), forward: d, width: 1.75 * u, depth: 1.62 * u, height: 0.14 * u,
                 walk * (0.88 + 0.16 * stable(3102, i)), jitter: 0)
      let hw: Float = 1.05 * u
      let Hp: Float = 3.0 * u * (i == 0 && gates.count > 2 ? 1.12 : 1)
      for side: Float in [-1, 1] {
        let foot = p + s * (side * hw)
        mesh.prism(base: foot - up * (0.1 * u), r0: 0.21 * u, r1: 0.2 * u, height: 0.42 * u, sides: 8, JapanTone.lacquer)
        mesh.prism(base: foot + up * (0.3 * u), r0: 0.16 * u, r1: 0.14 * u, height: Hp - 0.3 * u, sides: 8, main,
                   topCap: false)
      }
      // Tie beam (nuki), the strut and plaque, then the lintel (shimaki) and the black upswept cap (kasagi).
      let nuki = p + up * (Hp * 0.72)
      beam(nuki - s * (hw + 0.38 * u), nuki + s * (hw + 0.38 * u), width: 0.15 * u, depth: 0.2 * u, side: d, main)
      let lintel = p + up * (Hp - 0.06 * u)
      beam(lintel - s * (hw + 0.6 * u), lintel + s * (hw + 0.6 * u), width: 0.24 * u, depth: 0.22 * u, side: d,
           main * 0.95)
      mesh.block(base: nuki + up * (0.1 * u), forward: d, width: 0.18 * u, depth: 0.14 * u,
                 height: Hp - 0.17 * u - Hp * 0.72 - 0.1 * u, main * 0.9)
      if i == 0 || i % 5 == 0 {
        let plaque = nuki + up * (0.32 * u)
        mesh.block(base: plaque, forward: d, width: 0.44 * u, depth: 0.2 * u, height: 0.5 * u, JapanTone.lacquer,
                   jitter: 0)
        for o in [d, -d] {
          mesh.block(base: plaque + o * (0.1 * u) + up * (0.08 * u), forward: o, width: 0.3 * u, depth: 0.02 * u,
                     height: 0.34 * u, Tone.gold, jitter: 0)
        }
      }
      let L = hw + 0.95 * u
      let y0 = Hp + 0.05 * u
      let th: Float = 0.2 * u, td: Float = 0.17 * u
      func P(_ x: Float, _ y: Float, _ z: Float) -> Vec3 { p + s * x + up * y + d * z }
      let xs: [Float] = [-L, -0.55 * L, 0.55 * L, L]
      let lifts: [Float] = [0.26 * u, 0, 0, 0.26 * u]
      for k in 0 ..< 3 {
        let xa = xs[k], xb = xs[k + 1], la = lifts[k], lb = lifts[k + 1]
        mesh.hexahedron(bottom: [P(xa, y0 + la, -td), P(xb, y0 + lb, -td), P(xb, y0 + lb, td), P(xa, y0 + la, td)],
                        top: [P(xa, y0 + la + th, -td - 0.03 * u), P(xb, y0 + lb + th, -td - 0.03 * u),
                              P(xb, y0 + lb + th, td + 0.03 * u), P(xa, y0 + la + th, td + 0.03 * u)],
                        JapanTone.lacquer, topColor: JapanTone.lacquer * 1.3)
      }
      if mesh.isFull { return }
    }
    // Stone fox guardians beside the first gate of a long row.
    guard gates.count > 3, let first = gates.first else { return }
    let s = CastleMesh.right(of: first.dir)
    for side: Float in [-1, 1] {
      japanFox(at: first.p - first.dir * (1.0 * u) + s * (side * 1.7 * u), facing: -s * side)
    }
  }

  /// A small stone fox (kitsune) on a plinth with a red bib.
  mutating func japanFox(at p: Vec3, facing f: Vec3) {
    let up = CastleMesh.up
    let r = CastleMesh.right(of: f)
    let st = Tone.stone * 0.92
    mesh.block(base: p - up * (0.1 * u), forward: f, width: 0.7 * u, depth: 0.7 * u, height: 0.5 * u, Tone.stone * 0.75)
    let seat = p + up * (0.4 * u)
    mesh.prism(base: seat, r0: 0.26 * u, r1: 0.16 * u, height: 0.55 * u, sides: 6, st)
    mesh.prism(base: seat + up * (0.3 * u), r0: 0.2 * u, r1: 0.19 * u, height: 0.1 * u, sides: 6, JapanTone.red)
    let head = seat + up * (0.68 * u) + f * (0.05 * u)
    mesh.ball(center: head, radius: 0.18 * u, sides: 6, st)
    mesh.cylinder(head + f * (0.1 * u), head + f * (0.32 * u) - up * (0.04 * u), r0: 0.08 * u, r1: 0.02 * u, sides: 4, st)
    for side: Float in [-1, 1] {
      let e = head + r * (side * 0.1 * u) + up * (0.08 * u)
      mesh.cone(base: e, radius: 0.06 * u, height: 0.2 * u, sides: 3, st * 1.05)
    }
    mesh.cylinder(seat - f * (0.2 * u) + up * (0.05 * u), seat - f * (0.35 * u) + up * (0.6 * u), r0: 0.1 * u,
                  r1: 0.04 * u, sides: 5, st * 1.08)
  }

  // MARK: Cherry trees

  /// Cherry trees in bloom: crooked dark trunks, clouds of blossom in the brush colour, petals on the ground.
  mutating func japanSakura() {
    for (i, st) in stationsAlong(step: 3.0 * u, jitter: 0.5 * u, kind: 3201).enumerated() {
      japanSakuraTree(at: st.p, index: i)
      if mesh.isFull { break }
    }
  }

  mutating func japanSakuraTree(at p: Vec3, index i: Int) {
    let up = CastleMesh.up
    let h = u * (2.7 + 1.0 * stable(3202, i))
    let spin = stable(3203, i) * 2 * .pi
    let lean = Vec3(cos(spin), 0, sin(spin))
    let bark = JapanTone.bark * (0.9 + 0.2 * stable(3204, i))
    let white = SIMD3<Float>(1, 0.97, 0.97)
    func blossom(_ k: Int) -> SIMD3<Float> {
      let r = stable(3205, i * 16 + k)
      return r < 0.3 ? main * 0.6 + white * 0.4 : main * (0.88 + 0.2 * r)
    }
    mesh.prism(base: p - up * (0.1 * u), r0: 0.42 * u, r1: 0.24 * u, height: 0.3 * u, sides: 6, phase: spin, bark * 0.9)
    let p1 = p + up * (h * 0.32) + lean * (0.3 * u)
    let p2 = p + up * (h * 0.55) - lean * (0.05 * u)
    mesh.cylinder(p, p1, r0: 0.26 * u, r1: 0.2 * u, sides: 6, phase: spin, bark)
    mesh.cylinder(p1, p2, r0: 0.2 * u, r1: 0.15 * u, sides: 6, phase: spin, bark * 1.05)
    let R = h * 0.21
    let n = 5
    for k in 0 ..< n {
      let a = spin + Float(k) * 2 * .pi / Float(n) + (stable(3206, i * 8 + k) - 0.5) * 0.8
      let d = Vec3(cos(a), 0, sin(a))
      let reach = h * (0.32 + 0.12 * stable(3207, i * 8 + k))
      let tip = p2 + d * reach + up * (h * (0.12 + 0.12 * stable(3208, i * 8 + k)))
      let elbow = p2 + d * (reach * 0.5) + up * (h * 0.02)
      mesh.cylinder(p2, elbow, r0: 0.13 * u, r1: 0.09 * u, sides: 5, bark)
      mesh.cylinder(elbow, tip, r0: 0.09 * u, r1: 0.05 * u, sides: 4, bark * 1.08)
      mesh.ball(center: tip + up * (R * 0.2), radius: R * (0.85 + 0.3 * stable(3209, i * 8 + k)), sides: 7, phase: a,
                blossom(k), jitter: 0.07)
      // A smaller puff part way along the branch.
      mesh.ball(center: elbow + up * (R * 0.55) + d * (0.2 * u), radius: R * 0.65, sides: 6, phase: a + 1, blossom(k + 8),
                jitter: 0.07)
    }
    mesh.ball(center: p2 + up * (h * 0.33), radius: R * 1.25, sides: 8, phase: spin, blossom(15), jitter: 0.07)
    // Petals: a carpet under the crown and a few still falling.
    for k in 0 ..< 12 {
      let a = stable(3210, i * 16 + k) * 2 * .pi, r = sqrt(stable(3211, i * 16 + k)) * h * 0.55
      let c = p + Vec3(cos(a), 0, sin(a)) * r + up * (0.02 * u)
      let e1 = Vec3(cos(a * 3), 0, sin(a * 3)) * (0.09 * u), e2 = Vec3(-sin(a * 3), 0, cos(a * 3)) * (0.07 * u)
      mesh.face([c - e1, c - e2, c + e1, c + e2], blossom(k), outward: up, jitter: 0)
    }
    for k in 0 ..< 4 {
      let a = stable(3212, i * 8 + k) * 2 * .pi, r = h * (0.3 + 0.3 * stable(3213, i * 8 + k))
      let c = p + Vec3(cos(a), 0, sin(a)) * r + up * (h * (0.15 + 0.35 * stable(3214, i * 8 + k)))
      let e1 = Vec3(cos(a * 2), 0.5, sin(a * 2)) * (0.09 * u), e2 = Vec3(-sin(a * 2), 0.2, cos(a * 2)) * (0.08 * u)
      mesh.doubleFace([c - e1, c - e2, c + e1], blossom(k + 4))
    }
  }

  // MARK: Moon bridge

  /// A red arched (taiko) bridge along the stroke: a humped plank deck, vermilion rails with bronze caps on the
  /// end posts, and legs standing in the water below.
  mutating func japanBridge() {
    guard path.groundLength > 1.5 * u else { return }
    let up = CastleMesh.up
    let base = path.resampled(spacing: 0.4 * u, smooth: 3)
    guard base.count >= 2 else { return }
    var dist: [Float] = [0]
    for (a, b) in zip(base, base.dropFirst()) { dist.append(dist.last! + simd_length(CastlePath.flat(b - a))) }
    let L = dist.last!
    let hump = min(max(L * 0.17, 0.5 * u), 3 * u)
    let q = base.indices.map { base[$0] + up * (hump * sin(Float.pi * dist[$0] / L)) }
    let dirs = Self.headings(base)
    let hw: Float = 1.05 * u
    for i in 0 ..< q.count - 1 {
      let a = q[i], b = q[i + 1]
      guard simd_length(CastlePath.flat(b - a)) > 1e-3 else { continue }
      let plank = JapanTone.plank * (0.88 + 0.18 * stable(3301, i))
      slab(a, b, halfWidth: hw, bottom: -0.2 * u, top: 0, plank * 0.85, topColor: plank, jitter: 0)
      for side: Float in [-1, 1] {
        slab(a, b, halfWidth: 0.1 * u, bottom: -0.42 * u, top: -0.12 * u, offset: side * (hw - 0.02 * u), main * 0.85)
      }
    }
    // Rails: posts every metre-ish with top and middle rails.
    let every = max(2, Int((1.0 * u / (0.4 * u)).rounded()))
    var posts = Array(stride(from: 0, to: q.count, by: every))
    if posts.last != q.count - 1 { posts.append(q.count - 1) }
    for side: Float in [-1, 1] {
      var prev: Vec3?
      for (n, i) in posts.enumerated() {
        let s = CastleMesh.right(of: dirs[i])
        let foot = q[i] + s * (side * (hw - 0.1 * u))
        let end = n == 0 || n == posts.count - 1
        let ph: Float = end ? 1.15 * u : 0.9 * u
        beam(foot - up * (0.1 * u), foot + up * ph, width: 0.15 * u, depth: 0.15 * u, side: s, main)
        if end {
          mesh.prism(base: foot + up * ph, r0: 0.11 * u, r1: 0.14 * u, height: 0.08 * u, sides: 8, JapanTone.bronze)
          mesh.ball(center: foot + up * (ph + 0.2 * u), radius: 0.14 * u, sides: 8, JapanTone.bronze)
          mesh.cone(base: foot + up * (ph + 0.28 * u), radius: 0.06 * u, height: 0.18 * u, sides: 6, JapanTone.bronze)
        }
        let topRail = foot + up * (0.82 * u)
        if let pr = prev {
          beam(pr, topRail, width: 0.13 * u, depth: 0.1 * u, side: up, main * 1.05)
          beam(pr - up * (0.4 * u), topRail - up * (0.4 * u), width: 0.08 * u, depth: 0.08 * u, side: up, main * 0.9)
        }
        prev = topRail
      }
    }
    // Legs down to the water, in braced pairs.
    let floor = path.minY - 2.4 * u
    let legEvery = max(3, Int((2.2 * u / (0.4 * u)).rounded()))
    for i in stride(from: legEvery / 2, to: q.count - 1, by: legEvery) {
      let s = CastleMesh.right(of: dirs[i])
      let top = q[i] - up * (0.3 * u)
      guard top.y - floor > 0.4 * u else { continue }
      var feet: [Vec3] = []
      for side: Float in [-1, 1] {
        let t = top + s * (side * (hw - 0.2 * u))
        let f = Vec3(t.x, floor, t.z) + s * (side * 0.15 * u)
        mesh.cylinder(f, t, r0: 0.15 * u, r1: 0.13 * u, sides: 6, main * 0.92)
        mesh.prism(base: f, r0: 0.19 * u, r1: 0.18 * u, height: 0.3 * u, sides: 6, JapanTone.lacquer)
        feet.append(t)
      }
      let midY = (top.y + floor) / 2 - top.y
      beam(feet[0] + up * midY, feet[1] + up * midY, width: 0.12 * u, depth: 0.16 * u, side: dirs[i], main * 0.8)
      if mesh.isFull { return }
    }
  }

  // MARK: Stone lanterns

  /// Stone lanterns (toro) in the brush colour: tall Kasuga lanterns and squat snow-viewing ones, lit warm.
  mutating func japanLanterns() {
    for (i, st) in stationsAlong(step: 2.4 * u, jitter: 0.1 * u, kind: 3401).enumerated() {
      japanLantern(at: st.p, facing: japanFront(st.dir), index: i)
      if mesh.isFull { break }
    }
  }

  mutating func japanLantern(at p: Vec3, facing f: Vec3, index i: Int) {
    let up = CastleMesh.up
    let ph = atan2(f.z, f.x) + .pi / 6
    let st = main * (0.95 + 0.1 * stable(3402, i))
    /// The hexagonal light box with glowing windows on alternate faces.
    func lightBox(_ y: Float, _ r: Float, _ h: Float) {
      mesh.prism(base: p + up * y, r0: r, r1: r, height: h, sides: 6, phase: ph, st)
      for k in 0 ..< 6 where k % 2 == 0 {
        let a = ph + 2 * Float.pi * (Float(k) + 0.5) / 6
        let d = Vec3(cos(a), 0, sin(a))
        let side = CastleMesh.right(of: d)
        let c = p + up * (y + h * 0.5) + d * (r * cos(Float.pi / 6) + 0.01 * u)
        let w = r * 0.42, hh = h * 0.32
        mesh.face([c - side * w - up * hh, c + side * w - up * hh, c + side * w + up * hh, c - side * w + up * hh],
                  JapanTone.glow, outward: d, jitter: 0)
      }
    }
    /// The umbrella roof with curled corners, moss and a jewel on top.
    func kasa(_ y: Float, _ r: Float) {
      mesh.prism(base: p + up * y, r0: r, r1: r * 0.3, height: r * 0.42, sides: 6, phase: ph, st * 1.04, bottomCap: true)
      for k in 0 ..< 6 {
        let a = ph + 2 * Float.pi * Float(k) / 6
        let c = p + up * (y + 0.02 * u) + Vec3(cos(a), 0, sin(a)) * (r * 0.97)
        mesh.cone(base: c, radius: 0.07 * u, height: 0.2 * u, sides: 4, phase: a, st * 1.04)
      }
      if stable(3403, i) < 0.7 {
        let a = ph + stable(3404, i) * 2 * .pi
        let c = p + up * (y + r * 0.2) + Vec3(cos(a), 0, sin(a)) * (r * 0.55)
        mesh.prism(base: c, r0: r * 0.3, r1: r * 0.2, height: 0.08 * u, sides: 5, phase: a, JapanTone.moss)
      }
      let t = p + up * (y + r * 0.42)
      mesh.prism(base: t, r0: 0.12 * u, r1: 0.1 * u, height: 0.1 * u, sides: 6, phase: ph, st)
      mesh.ball(center: t + up * (0.24 * u), radius: 0.14 * u, sides: 6, phase: ph, st * 1.06)
      mesh.cone(base: t + up * (0.33 * u), radius: 0.07 * u, height: 0.14 * u, sides: 6, phase: ph, st * 1.06)
    }
    if stable(3405, i) < 0.62 {
      // Kasuga: base, post, platform, light box, roof.
      mesh.prism(base: p - up * (0.1 * u), r0: 0.5 * u, r1: 0.44 * u, height: 0.3 * u, sides: 6, phase: ph, st * 0.92)
      mesh.prism(base: p + up * (0.2 * u), r0: 0.34 * u, r1: 0.22 * u, height: 0.16 * u, sides: 6, phase: ph, st)
      mesh.prism(base: p + up * (0.36 * u), r0: 0.15 * u, r1: 0.14 * u, height: 1.1 * u, sides: 6, phase: ph, st)
      mesh.prism(base: p + up * (0.86 * u), r0: 0.18 * u, r1: 0.18 * u, height: 0.08 * u, sides: 6, phase: ph, st * 0.9)
      mesh.prism(base: p + up * (1.46 * u), r0: 0.2 * u, r1: 0.42 * u, height: 0.2 * u, sides: 6, phase: ph, st,
                 bottomCap: true)
      lightBox(1.66 * u, 0.3 * u, 0.5 * u)
      kasa(2.16 * u, 0.62 * u)
    } else {
      // Yukimi: a broad roof on three bowed legs.
      for k in 0 ..< 3 {
        let a = ph + 2 * Float.pi * Float(k) / 3 + .pi / 6
        let d = Vec3(cos(a), 0, sin(a))
        let foot = p + d * (0.62 * u) - up * (0.05 * u), knee = p + d * (0.56 * u) + up * (0.4 * u)
        let hip = p + d * (0.3 * u) + up * (0.72 * u)
        mesh.cylinder(foot, knee, r0: 0.1 * u, r1: 0.09 * u, sides: 5, st * 0.95)
        mesh.cylinder(knee, hip, r0: 0.09 * u, r1: 0.08 * u, sides: 5, st * 0.95)
      }
      mesh.prism(base: p + up * (0.68 * u), r0: 0.4 * u, r1: 0.36 * u, height: 0.14 * u, sides: 6, phase: ph, st,
                 bottomCap: true)
      lightBox(0.82 * u, 0.3 * u, 0.4 * u)
      kasa(1.22 * u, 0.95 * u)
    }
  }

  // MARK: Zen garden

  /// A dry garden inside the loop: raked sand in the brush colour, rings of grooves following the edge and
  /// rippling round a few mossy rocks, inside a dark stone kerb.
  mutating func japanZenGarden() {
    guard let (poly, centre, meanR) = japanLoop() else { return }
    let up = CastleMesh.up
    let sandY: Float = 0.08 * u
    for (a, b, c) in Self.triangulate(poly) {
      mesh.face([poly[a] + up * sandY, poly[b] + up * sandY, poly[c] + up * sandY], main, outward: up, jitter: 0)
    }
    // Kerb.
    let kerb = SIMD3<Float>(0.40, 0.38, 0.36)
    for i in poly.indices {
      let a = poly[i], b = poly[(i + 1) % poly.count]
      guard simd_length(CastlePath.flat(b - a)) > 1e-3 else { continue }
      let mid = (a + b) / 2
      let s = CastleMesh.right(of: CastleMesh.horizontal(b - a))
      let outSide: Float = simd_dot(s, mid - centre) > 0 ? 1 : -1
      slab(a, b, halfWidth: 0.16 * u, bottom: -0.1 * u, top: 0.24 * u, offset: outSide * 0.14 * u,
           kerb * (0.9 + 0.2 * stable(3501, i)), topColor: kerb * 1.15)
      mesh.block(base: a + CastleMesh.horizontal(a - centre) * (0.14 * u) - up * (0.1 * u), forward: b - a,
                 width: 0.4 * u, depth: 0.4 * u, height: 0.36 * u, kerb * 0.95)
    }
    // Rocks in a loose group, each on a moss bed.
    let count = max(1, min(5, Int(meanR / (2.0 * u))))
    var rocks: [(Vec3, Float)] = []
    for k in 0 ..< count {
      let R = u * (0.45 + 0.4 * stable(3502, k)) * (k == 0 ? 1.3 : 1)
      guard let c = japanInside(poly, centre: centre, radius: meanR, margin: R * 1.6 + 1.0 * u, kind: 3503, k),
            !rocks.contains(where: { simd_length(CastlePath.flat($0.0 - c)) < $0.1 + R + 1.6 * u }) else { continue }
      rocks.append((c, R))
      let spin = stable(3505, k) * 2 * .pi
      mesh.prism(base: c + up * (sandY - 0.02 * u), r0: R * 1.5, r1: R * 1.35, height: 0.1 * u, sides: 9, phase: spin,
                 JapanTone.moss * (0.9 + 0.2 * stable(3506, k)))
      mesh.prism(base: c, r0: R, r1: R * 0.62, height: R * (1.0 + 0.8 * stable(3507, k)), sides: 5, phase: spin,
                 JapanTone.rock, jitter: 0.1)
      let top = c + up * (R * (1.0 + 0.8 * stable(3507, k)))
      mesh.cone(base: top, radius: R * 0.62, height: R * 0.45, sides: 5, phase: spin, JapanTone.rock * 1.12, bottomCap: false)
      if stable(3508, k) < 0.6 {
        let d = Vec3(cos(spin + 2), 0, sin(spin + 2))
        mesh.prism(base: c + d * (R * 1.1), r0: R * 0.45, r1: R * 0.25, height: R * 0.5, sides: 5, phase: spin,
                   JapanTone.rock * 0.9)
      }
    }
    let groove = main * 0.8
    let ridgeTop = main * 1.04
    let pitch: Float = 0.42 * u
    func nearRock(_ p: Vec3, _ extra: Float) -> Bool {
      rocks.contains { simd_length(CastlePath.flat($0.0 - p)) < $0.1 * 1.5 + extra }
    }
    // Grooves following the outline, broken where they meet a rock's ripples.
    var k = 1
    while true {
      let scale = 1 - Float(k) * pitch / meanR
      guard scale > 0.1, !mesh.isFull else { break }
      let ring = poly.map { centre + ($0 - centre) * scale }
      for i in ring.indices {
        let a = ring[i], b = ring[(i + 1) % ring.count]
        guard simd_length(CastlePath.flat(b - a)) > 0.05 * u, !nearRock((a + b) / 2, 3.2 * pitch) else { continue }
        slab(a, b, halfWidth: 0.05 * u, bottom: sandY - 0.01 * u, top: sandY + 0.05 * u, groove, topColor: ridgeTop,
             jitter: 0)
      }
      k += 1
    }
    for (c, R) in rocks {
      for ring in 1 ... 3 {
        let rr = R * 1.5 + Float(ring) * pitch
        let n = 14 + ring * 2
        for j in 0 ..< n {
          let a0 = 2 * Float.pi * Float(j) / Float(n), a1 = 2 * Float.pi * Float(j + 1) / Float(n)
          let pa = c + Vec3(cos(a0), 0, sin(a0)) * rr, pb = c + Vec3(cos(a1), 0, sin(a1)) * rr
          guard Self.contains(poly, (pa + pb) / 2, margin: 0.3 * u) else { continue }
          slab(pa, pb, halfWidth: 0.05 * u, bottom: sandY - 0.01 * u, top: sandY + 0.05 * u, groove, topColor: ridgeTop,
               jitter: 0)
        }
      }
    }
  }

  // MARK: Tea house

  /// Tea houses: a raised cedar room behind paper screens, a veranda, a hipped roof in the brush colour, a red
  /// paper lantern, a stone basin and stepping stones to the door.
  mutating func japanTeaHouses() {
    for (i, st) in stationsAlong(step: 7 * u, jitter: 0.2 * u, kind: 3601).enumerated() {
      japanTeaHouse(at: st.p, facing: japanFront(st.dir), index: i)
      if mesh.isFull { break }
    }
  }

  mutating func japanTeaHouse(at p: Vec3, facing f: Vec3, index i: Int) {
    let up = CastleMesh.up
    let s = CastleMesh.right(of: f)
    let W: Float = 3.4 * u, D: Float = 2.8 * u
    let floorY: Float = 0.55 * u, wallH: Float = 1.85 * u
    // Footing stones and posts.
    for (a, b) in [(Float(-1), Float(-1)), (1, -1), (-1, 1), (1, 1), (0, 1), (0, -1)] {
      let c = p + s * (a * (W / 2 - 0.1 * u)) + f * (b * (D / 2 - 0.1 * u))
      mesh.prism(base: c - up * (0.1 * u), r0: 0.24 * u, r1: 0.18 * u, height: 0.25 * u, sides: 6, Tone.stone * 0.85)
      beam(c + up * (0.1 * u), c + up * (floorY + wallH + 0.1 * u), width: 0.17 * u, depth: 0.17 * u, side: s,
           JapanTone.cedar * 0.85)
    }
    mesh.block(base: p + up * (0.32 * u), forward: f, width: W, depth: D, height: 0.23 * u, JapanTone.cedar * 0.7)
    // Veranda with board lines and a shoe stone.
    let ver = p + f * (D / 2 + 0.42 * u) + up * (0.36 * u)
    mesh.block(base: ver, forward: f, width: W + 0.4 * u, depth: 0.85 * u, height: 0.16 * u, JapanTone.plank,
               topColor: JapanTone.plank * 1.05)
    for k in 0 ..< 3 {
      let x = ver + f * ((Float(k) - 1) * 0.28 * u) + up * (0.16 * u)
      mesh.block(base: x, forward: f, width: W + 0.38 * u, depth: 0.02 * u, height: 0.01 * u, JapanTone.cedar * 0.6,
                 jitter: 0)
    }
    for side: Float in [-1, 1] {
      let leg = ver + s * (side * (W / 2 + 0.1 * u)) + f * (0.3 * u)
      beam(leg - up * (0.45 * u), leg, width: 0.12 * u, depth: 0.12 * u, side: s, JapanTone.cedar * 0.8)
    }
    mesh.block(base: p + f * (D / 2 + 1.15 * u) - up * (0.1 * u), forward: f, width: 1.0 * u, depth: 0.55 * u,
               height: 0.32 * u, Tone.stone * 0.95, topColor: Tone.stone)
    // Walls: clay with paper screens across the front, one slid open.
    let wallBase = p + up * floorY
    mesh.block(base: wallBase, forward: f, width: W - 0.12 * u, depth: D - 0.12 * u, height: wallH, JapanTone.clay)
    let panels = 4
    let pw = (W - 0.3 * u) / Float(panels)
    let open = Int(stable(3602, i) * Float(panels))
    for k in 0 ..< panels {
      let x = (Float(k) + 0.5 - Float(panels) / 2) * pw
      let at = wallBase + f * (D / 2 - 0.05 * u) + s * x + up * (0.05 * u)
      if k == open {
        mesh.block(base: at, forward: f, width: pw - 0.04 * u, depth: 0.04 * u, height: wallH - 0.4 * u,
                   Tone.window * 1.6, jitter: 0)
        // A tatami edge and a hanging scroll seen through the opening.
        mesh.block(base: at + f * (0.03 * u) + up * (wallH * 0.3), forward: f, width: pw * 0.35, depth: 0.02 * u,
                   height: wallH * 0.38, JapanTone.paper * 0.9, jitter: 0)
      } else {
        japanShoji(base: at, facing: f, width: pw - 0.05 * u, height: wallH - 0.4 * u, bars: 2)
      }
    }
    // A round window on one side, shoji on the other, a lintel round the top.
    let roundC = wallBase + s * (W / 2 - 0.04 * u) + up * (wallH * 0.52)
    let ring = (0 ..< 12).map { k -> Vec3 in
      let a = 2 * Float.pi * Float(k) / 12
      return roundC + f * (cos(a) * 0.55 * u) + up * (sin(a) * 0.55 * u)
    }
    mesh.face(ring.map { $0 + s * (0.02 * u) }, JapanTone.cedar * 0.7, outward: s, jitter: 0)
    mesh.face(ring.map { roundC + ($0 - roundC) * 0.84 + s * (0.04 * u) }, JapanTone.paper * 0.95, outward: s, jitter: 0)
    for k in -1 ... 1 {
      mesh.block(base: roundC + s * (0.06 * u) + f * (Float(k) * 0.2 * u) - up * (0.46 * u), forward: s,
                 width: 0.04 * u, depth: 0.02 * u, height: 0.92 * u, JapanTone.cedar * 0.75, jitter: 0)
    }
    japanShoji(base: wallBase - s * (W / 2 - 0.04 * u) + up * (0.5 * u), facing: -s, width: D * 0.5,
               height: wallH * 0.5, bars: 2)
    mesh.block(base: wallBase + up * (wallH - 0.25 * u), forward: f, width: W + 0.04 * u, depth: D + 0.04 * u,
               height: 0.22 * u, JapanTone.cedar * 0.9, jitter: 0)
    // Roof in the brush colour, a ridge with raised ends.
    let eaveY = floorY + wallH + 0.15 * u
    let rise: Float = 1.25 * u
    let ix = W / 2 * 0.55, iz: Float = 0.12 * u
    japanRoof(at: p + up * eaveY, forward: f, eave: W / 2 + 0.85 * u, D / 2 + 0.85 * u, top: ix, iz, wall: W / 2, D / 2,
              rise: rise, lift: 0.28 * u, main, under: JapanTone.cedar * 0.75, cap: true)
    let ridge = p + up * (eaveY + rise)
    mesh.block(base: ridge - up * (0.05 * u), forward: s, width: 0.34 * u, depth: ix * 2 + 0.5 * u, height: 0.24 * u,
               main * 0.7)
    for side: Float in [-1, 1] {
      let e = ridge + s * (side * (ix + 0.25 * u))
      mesh.block(base: e - up * (0.05 * u), forward: s, width: 0.4 * u, depth: 0.22 * u, height: 0.45 * u, main * 0.62)
    }
    // A red paper lantern under the front eave.
    let hook = p + f * (D / 2 + 0.55 * u) + s * (W / 2 - 0.2 * u) + up * (eaveY - 0.05 * u)
    beam(hook, hook - up * (0.3 * u), width: 0.03 * u, depth: 0.03 * u, side: s, JapanTone.lacquer)
    let lan = hook - up * (0.78 * u)
    mesh.prism(base: lan, r0: 0.16 * u, r1: 0.16 * u, height: 0.08 * u, sides: 8, JapanTone.lacquer, bottomCap: true)
    mesh.prism(base: lan + up * (0.08 * u), r0: 0.2 * u, r1: 0.24 * u, height: 0.16 * u, sides: 8, JapanTone.red)
    mesh.prism(base: lan + up * (0.24 * u), r0: 0.24 * u, r1: 0.2 * u, height: 0.16 * u, sides: 8, JapanTone.red,
               topCap: false)
    mesh.prism(base: lan + up * (0.4 * u), r0: 0.16 * u, r1: 0.16 * u, height: 0.08 * u, sides: 8, JapanTone.lacquer)
    // Stone basin with a bamboo spout, and stepping stones.
    let basin = p + f * (D / 2 + 1.1 * u) - s * (W / 2 + 0.3 * u)
    mesh.prism(base: basin - up * (0.1 * u), r0: 0.42 * u, r1: 0.38 * u, height: 0.5 * u, sides: 7, Tone.stone * 0.8,
               capColor: SIMD3(0.22, 0.42, 0.5))
    let spoutRoot = basin - s * (0.75 * u) + up * (0.2 * u)
    beam(spoutRoot - up * (0.3 * u), spoutRoot + up * (0.55 * u), width: 0.1 * u, depth: 0.1 * u, side: s,
         JapanTone.bamboo)
    mesh.cylinder(spoutRoot + up * (0.5 * u), basin + up * (0.55 * u) - s * (0.15 * u), r0: 0.06 * u, r1: 0.05 * u,
                  sides: 5, JapanTone.bamboo * 1.05)
    for k in 0 ..< 3 {
      let c = p + f * (D / 2 + 1.9 * u + Float(k) * 0.75 * u) + s * ((stable(3603, i * 4 + k) - 0.5) * 0.6 * u)
      mesh.prism(base: c - up * (0.1 * u), r0: 0.34 * u, r1: 0.3 * u, height: 0.17 * u, sides: 6,
                 phase: stable(3604, i * 4 + k) * 3, Tone.stone * (0.85 + 0.12 * stable(3605, i * 4 + k)))
    }
  }

  // MARK: Koi pond

  /// A pond in the loop: water in the brush colour, a rim of stones, koi, lily pads with lotus flowers and a
  /// stand of bamboo at the back.
  mutating func japanKoiPond() {
    guard let (poly, centre, meanR) = japanLoop() else { return }
    let up = CastleMesh.up
    let wy: Float = 0.06 * u
    // Water: rings darkening towards the middle.
    let scales: [Float] = [1, 0.72, 0.42]
    let tones: [SIMD3<Float>] = [main * 1.1, main * 0.97, main * 0.86]
    let n = poly.count
    for level in 0 ..< scales.count {
      let a = poly.map { centre + ($0 - centre) * scales[level] + up * wy }
      if level + 1 < scales.count {
        let b = poly.map { centre + ($0 - centre) * scales[level + 1] + up * wy }
        for i in 0 ..< n {
          let j = (i + 1) % n
          strip(a[i], a[j], b[j], b[i], tones[level], outward: up)
        }
      } else {
        for i in 0 ..< n {
          mesh.face([a[i], a[(i + 1) % n], centre + up * wy], tones[level], outward: up, jitter: 0)
        }
      }
    }
    // A rim of stones on the edge.
    let edge = CastlePath(poly + [poly[0]]).resampled(spacing: 0.75 * u, smooth: 0)
    for (i, p) in edge.enumerated() where i < edge.count - 1 {
      let out = CastleMesh.horizontal(p - centre)
      let r = u * (0.3 + 0.22 * stable(3701, i))
      let tone = Tone.stone * (0.72 + 0.25 * stable(3702, i))
      mesh.ball(center: p + out * (0.15 * u) + up * (0.14 * u), radius: r, sides: 6, phase: stable(3703, i) * 3, tone)
      if stable(3704, i) < 0.3 {
        mesh.prism(base: p + out * (0.6 * u) - up * (0.05 * u), r0: 0.3 * u, r1: 0.18 * u, height: 0.22 * u, sides: 5,
                   JapanTone.moss)
      }
      if mesh.isFull { return }
    }
    // Koi.
    let koi = max(3, min(12, Int(meanR * meanR / (4 * u * u))))
    let orange = SIMD3<Float>(0.98, 0.46, 0.12), white = SIMD3<Float>(0.97, 0.96, 0.93)
    let gold = SIMD3<Float>(0.98, 0.78, 0.26)
    for k in 0 ..< koi {
      guard let c = japanInside(poly, centre: centre, radius: meanR, margin: 0.9 * u, kind: 3710, k) else { continue }
      let a = stable(3712, k) * 2 * .pi
      let h = Vec3(cos(a), 0, sin(a))
      let style = stable(3713, k)
      let body = style < 0.4 ? white : (style < 0.8 ? orange : gold)
      let patch: SIMD3<Float>? = style < 0.4 ? orange : (style < 0.6 ? white : nil)
      japanKoi(at: c + up * wy, heading: h, length: u * (0.7 + 0.3 * stable(3714, k)), body, patch: patch,
               bend: (stable(3715, k) - 0.5) * 0.8)
    }
    // Lily pads, some with a lotus.
    let pads = max(2, min(14, Int(meanR * meanR / (5 * u * u))))
    for k in 0 ..< pads {
      guard let c = japanInside(poly, centre: centre, radius: meanR, margin: 0.6 * u, kind: 3720, k) else { continue }
      let r = u * (0.3 + 0.18 * stable(3722, k))
      let a0 = stable(3723, k) * 2 * .pi
      let m = 9
      let pc = c + up * (wy + 0.02 * u)
      let pad = SIMD3<Float>(0.30, 0.56, 0.26) * (0.9 + 0.2 * stable(3724, k))
      for j in 1 ..< m {
        let aa = a0 + 2 * Float.pi * Float(j) / Float(m), ab = a0 + 2 * Float.pi * Float(j + 1) / Float(m)
        mesh.face([pc, pc + Vec3(cos(aa), 0, sin(aa)) * r, pc + Vec3(cos(ab), 0, sin(ab)) * r], pad, outward: up,
                  jitter: 0)
      }
      if stable(3725, k) < 0.45 {
        let fc = pc + up * (0.02 * u)
        let pink = SIMD3<Float>(0.98, 0.70, 0.80)
        mesh.cone(base: fc, radius: 0.2 * u, height: 0.18 * u, sides: 6, phase: a0, pink * 0.95, bottomCap: false)
        mesh.cone(base: fc + up * (0.06 * u), radius: 0.12 * u, height: 0.2 * u, sides: 5, phase: a0 + 0.5, pink * 1.05,
                  bottomCap: false)
        mesh.prism(base: fc + up * (0.12 * u), r0: 0.04 * u, r1: 0.04 * u, height: 0.08 * u, sides: 4, Tone.gold)
      }
    }
    // Bamboo behind the far edge (away from the viewer).
    var far = poly[0]
    for p in poly where simd_dot(p - centre, facing) > simd_dot(far - centre, facing) { far = p }
    let grove = far + CastleMesh.horizontal(far - centre) * (1.0 * u)
    let culms = 7
    for k in 0 ..< culms {
      let a = stable(3730, k) * 2 * .pi, rr = sqrt(stable(3731, k)) * 1.1 * u
      let foot = grove + Vec3(cos(a), 0, sin(a)) * rr
      let h = u * (3.6 + 1.8 * stable(3732, k))
      let lean = Vec3(cos(a + 1), 0, sin(a + 1)) * (0.25 * u)
      let segs = max(4, Int(h / (0.65 * u)))
      let green = JapanTone.bamboo * (0.85 + 0.25 * stable(3733, k))
      var prev = foot - up * (0.1 * u)
      for j in 1 ... segs {
        let t = Float(j) / Float(segs)
        let q = foot + up * (h * t) + lean * (t * t)
        mesh.cylinder(prev, q, r0: 0.1 * u, r1: 0.09 * u, sides: 6, green, caps: false)
        mesh.prism(base: q - up * (0.03 * u), r0: 0.115 * u, r1: 0.115 * u, height: 0.06 * u, sides: 6, green * 1.15,
                   bottomCap: true)
        if t > 0.45 {
          let la = a + Float(j) * 2.3
          let ld = Vec3(cos(la), 0, sin(la))
          let side = Vec3(-ld.z, 0, ld.x) * (0.07 * u)
          mesh.doubleFace([q - side, q + side, q + ld * (0.65 * u) - up * (0.12 * u)], green * 0.82)
          mesh.doubleFace([q - side, q + side, q - ld * (0.5 * u) - up * (0.08 * u) + side * 2], green * 0.9)
        }
        prev = q
      }
    }
  }

  /// One koi lying on the water: a tapered body, a patch of colour, fins and a forked tail.
  mutating func japanKoi(at c: Vec3, heading h: Vec3, length L: Float, _ body: SIMD3<Float>, patch: SIMD3<Float>?,
                         bend: Float) {
    let up = CastleMesh.up
    let n = CastleMesh.right(of: h)
    let tail = simd_normalize(-h + n * bend)
    let outline: [(Float, Float)] = [(0.5, 0), (0.36, 0.11), (0.12, 0.16), (-0.14, 0.13), (-0.32, 0.06), (-0.32, -0.06),
                                     (-0.14, -0.13), (0.12, -0.16), (0.36, -0.11)]
    func pt(_ x: Float, _ z: Float, _ y: Float) -> Vec3 {
      let along = x < 0 ? -tail * (-x * L) : h * (x * L)
      return c + along + n * (z * L) + up * y
    }
    let topY: Float = 0.06 * u, lowY: Float = 0.005 * u
    let top = outline.map { pt($0.0, $0.1, topY) }
    let low = outline.map { pt($0.0, $0.1, lowY) }
    let mid = (top.reduce(.zero, +)) / Float(top.count)
    for i in top.indices {
      mesh.face([mid, top[i], top[(i + 1) % top.count]], body, outward: up, jitter: 0)
      let j = (i + 1) % top.count
      strip(low[i], low[j], top[j], top[i], body * 0.85, outward: CastlePath.flat((top[i] + top[j]) / 2 - mid))
    }
    if let patch {
      let pts = [pt(0.3, 0, topY + 0.004 * u), pt(0.1, 0.1, topY + 0.004 * u), pt(-0.1, 0.06, topY + 0.004 * u),
                 pt(-0.05, -0.08, topY + 0.004 * u), pt(0.2, -0.08, topY + 0.004 * u)]
      mesh.face(pts, patch, outward: up, jitter: 0)
    }
    let t0 = pt(-0.3, 0, topY * 0.6)
    let fork = c - tail * (0.62 * L) + up * (topY * 0.6)
    mesh.doubleFace([t0, fork + n * (0.17 * L) - tail * (0.04 * L), fork], body * 0.95)
    mesh.doubleFace([t0, fork, fork - n * (0.17 * L) - tail * (0.04 * L)], body * 0.95)
    for side: Float in [-1, 1] {
      let root = pt(0.18, side * 0.14, topY * 0.5)
      mesh.doubleFace([root, root + n * (side * 0.16 * L) - h * (0.12 * L), root - h * (0.08 * L)], body * 0.92)
    }
    for side: Float in [-1, 1] {
      mesh.block(base: pt(0.38, side * 0.07, topY), forward: h, width: 0.04 * u, depth: 0.04 * u, height: 0.01 * u,
                 Tone.window, jitter: 0)
    }
  }
}
