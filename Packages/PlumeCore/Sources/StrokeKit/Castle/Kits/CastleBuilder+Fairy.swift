// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// Enchanted Forest pieces: giant toadstools, a tree-stump fairy house, a crooked wizard tower, crystal clusters,
// glowing flowers, a standing-stone circle, stepping stones and a magic portal. The brush colour paints each piece's
// main surface (caps, roofs, the hat, crystals, petals, stones, the portal's swirl); bark, moss, stems and the warm
// window glow come from FairyTone so any colour still reads as a fairy wood.

import simd
import PlumeMath

extension CastleBuilder {
  static let fairyBuilders: [String: KitBuild] = [
    "fairyToadstools": { $0.fairyToadstools() },
    "fairyStumpHouse": { $0.fairyStumpHouses() },
    "fairyWizardTower": { $0.fairyWizardTower() },
    "fairyCrystals": { $0.fairyCrystals() },
    "fairyFlowers": { $0.fairyFlowers() },
    "fairyStoneCircle": { $0.fairyStoneCircle() },
    "fairyPath": { $0.fairyPath() },
    "fairyPortal": { $0.fairyPortal() },
  ]

  enum FairyTone {
    static let stem = SIMD3<Float>(0.96, 0.91, 0.80)
    static let gill = SIMD3<Float>(0.84, 0.72, 0.58)
    static let spot = SIMD3<Float>(0.99, 0.98, 0.94)
    static let moss = SIMD3<Float>(0.40, 0.63, 0.27)
    static let leaf = SIMD3<Float>(0.27, 0.52, 0.25)
    static let glow = SIMD3<Float>(1.00, 0.84, 0.42)
    static let bark = SIMD3<Float>(0.46, 0.32, 0.21)
    static let rune = SIMD3<Float>(0.55, 0.98, 0.92)
    static let door = SIMD3<Float>(0.30, 0.52, 0.32)
    static let toadRed = SIMD3<Float>(0.86, 0.22, 0.19)
    static let petals: [SIMD3<Float>] = [SIMD3(0.98, 0.62, 0.80), SIMD3(0.99, 0.96, 0.90), SIMD3(0.98, 0.84, 0.36),
                                         SIMD3(0.72, 0.62, 0.98)]
  }

  // MARK: Shared fairy parts

  static func faeMix(_ a: SIMD3<Float>, _ b: SIMD3<Float>, _ t: Float) -> SIMD3<Float> { a + (b - a) * t }

  /// Horizontal `v` turned by `a` radians about +Y (towards its right).
  static func faeTurn(_ v: Vec3, _ a: Float) -> Vec3 { v * cos(a) + CastleMesh.right(of: v) * sin(a) }

  /// Stations along the stroke, each with the side that faces the viewer; a tap gives one, facing you.
  func faeRow(step: Float, jitter: Float, kind: Int32) -> [(p: Vec3, dir: Vec3, out: Vec3)] {
    guard path.groundLength > 0.3 * u else {
      let d = CastleMesh.right(of: facing)
      return [(path.first, d, CastleMesh.right(of: d))]
    }
    return stationsAlong(step: step, jitter: jitter, kind: kind).map { ($0.p, $0.dir, CastleMesh.right(of: $0.dir)) }
  }

  /// A surface of revolution around `axis` through `base`. `profile` is (radius, height) points listed
  /// counter-clockwise in the (r, y) plane: bottom first, out, up, then back in. `rib` pinches every other side in
  /// (pumpkin ribs, bark ridges); `color(band, side)` paints each face.
  mutating func faeLathe(_ base: Vec3, axis: Vec3 = CastleMesh.up, profile: [SIMD2<Float>], sides n: Int,
                         phase: Float = 0, rib: Float = 0, jitter: Float = 0.04,
                         _ color: (Int, Int) -> SIMD3<Float>) {
    guard profile.count >= 2, n >= 3 else { return }
    let a = simd_normalize(axis)
    let (e1, e2) = CastleMesh.basis(around: a)
    var dirs: [Vec3] = []
    var scale: [Float] = []
    for k in 0 ..< n {
      let ang = phase + 2 * Float.pi * Float(k) / Float(n)
      dirs.append(e1 * cos(ang) + e2 * sin(ang))
      scale.append(k % 2 == 1 ? 1 - rib : 1)
    }
    func pt(_ k: Int, _ p: SIMD2<Float>) -> Vec3 { base + a * p.y + dirs[k] * (p.x * scale[k]) }
    for b in 0 ..< profile.count - 1 {
      let p0 = profile[b], p1 = profile[b + 1]
      let dr = p1.x - p0.x, dy = p1.y - p0.y
      guard abs(dr) + abs(dy) > 1e-6, p0.x > 1e-6 || p1.x > 1e-6 else { continue }
      for k in 0 ..< n {
        let j = (k + 1) % n
        let mid = simd_normalize(dirs[k] + dirs[j])
        let out = mid * dy - a * dr
        let pts: [Vec3]
        if p0.x < 1e-6 {
          pts = [pt(k, p0), pt(j, p1), pt(k, p1)]
        } else if p1.x < 1e-6 {
          pts = [pt(k, p0), pt(j, p0), pt(k, p1)]
        } else {
          pts = [pt(k, p0), pt(j, p0), pt(j, p1), pt(k, p1)]
        }
        mesh.face(pts, color(b, k), outward: out, jitter: jitter)
      }
      if mesh.isFull { return }
    }
  }

  /// A small double pyramid (a sparkle, a firefly, a gem).
  mutating func faeGem(_ c: Vec3, _ r: Float, _ color: SIMD3<Float>, phase: Float = 0) {
    let up = CastleMesh.up
    mesh.cylinder(c, c + up * (r * 1.4), r0: r, r1: 0, sides: 4, phase: phase, color, caps: false, jitter: 0.1)
    mesh.cylinder(c, c - up * r, r0: r, r1: 0, sides: 4, phase: phase, color * 0.85, caps: false, jitter: 0.1)
  }

  /// A flat n-gon facing `normal`.
  mutating func faeDisc(_ c: Vec3, normal: Vec3, radius r: Float, sides n: Int = 8, phase: Float = 0,
                        _ color: SIMD3<Float>) {
    let nn = simd_normalize(normal)
    let (e1, e2) = CastleMesh.basis(around: nn)
    let pts = (0 ..< n).map { k -> Vec3 in
      let a = phase + 2 * Float.pi * Float(k) / Float(n)
      return c + (e1 * cos(a) + e2 * sin(a)) * r
    }
    mesh.face(pts, color, outward: nn, jitter: 0)
  }

  /// A convex outline pushed out along `o` by `depth` into a solid (door frames, window frames, slabs).
  mutating func faeExtrude(_ outline: [Vec3], along o: Vec3, depth: Float, _ color: SIMD3<Float>,
                           front: SIMD3<Float>? = nil) {
    guard outline.count >= 3 else { return }
    let off = o * depth
    let centre = outline.reduce(.zero, +) / Float(outline.count)
    mesh.face(outline.map { $0 + off }, front ?? color, outward: o, jitter: 0)
    mesh.face(outline, color * 0.8, outward: -o, jitter: 0)
    for i in outline.indices {
      let a = outline[i], b = outline[(i + 1) % outline.count]
      mesh.face([a, b, b + off, a + off], color * 0.9, outward: (a + b) / 2 - centre, jitter: 0.03)
    }
  }

  /// A round window glowing from inside, set in a wooden frame, with a cross of mullions.
  mutating func faeRoundWindow(at c: Vec3, facing o: Vec3, radius r: Float, frame: SIMD3<Float> = FairyTone.bark) {
    let oo = simd_normalize(o)
    let ring = (0 ..< 8).map { k -> Vec3 in
      let a = Float.pi / 8 + 2 * Float.pi * Float(k) / 8
      let (e1, e2) = CastleMesh.basis(around: oo)
      return c - oo * (0.25 * u) + (e1 * cos(a) + e2 * sin(a)) * (r * 1.3)
    }
    faeExtrude(ring, along: oo, depth: 0.3 * u, frame * 0.85)
    faeDisc(c + oo * (0.07 * u), normal: oo, radius: r, sides: 8, phase: .pi / 8, FairyTone.glow)
    let s = CastleMesh.right(of: CastleMesh.horizontal(oo))
    let f = c + oo * (0.1 * u)
    beam(f - s * r, f + s * r, width: 0.07 * u, depth: 0.05 * u, side: CastleMesh.up, frame * 0.7)
    beam(f - CastleMesh.up * r, f + CastleMesh.up * r, width: 0.07 * u, depth: 0.05 * u, side: s, frame * 0.7)
  }

  /// An arched window glowing from inside, in a dark frame with a sill.
  mutating func faeArchWindow(at c: Vec3, facing o: Vec3, width w: Float, height h: Float,
                              glow: SIMD3<Float> = FairyTone.glow, frame: SIMD3<Float> = FairyTone.bark * 0.8) {
    let out = CastleMesh.horizontal(o)
    let s = CastleMesh.right(of: out)
    let bottom = c - CastleMesh.up * (h / 2)
    let fr = CastleMesh.archOutline(center: bottom - CastleMesh.up * (0.08 * u), right: s, width: w + 0.18 * u,
                                    spring: h - w / 2, segments: 4)
    faeExtrude(fr.map { $0 - out * (0.2 * u) }, along: out, depth: 0.26 * u, frame)
    mesh.face(CastleMesh.archOutline(center: bottom + out * (0.07 * u), right: s, width: w, spring: h - w / 2 - 0.08 * u,
                                     segments: 4), glow, outward: out, jitter: 0)
    beam(bottom + out * (0.1 * u), bottom + out * (0.1 * u) + CastleMesh.up * (h * 0.85), width: 0.05 * u,
         depth: 0.04 * u, side: s, frame * 0.8)
    mesh.block(base: bottom - CastleMesh.up * (0.14 * u) + out * (0.06 * u), forward: out, width: w + 0.3 * u,
               depth: 0.3 * u, height: 0.1 * u, frame * 1.2)
  }

  /// A little tuft of grass blades.
  mutating func faeTuft(_ p: Vec3, _ size: Float, _ color: SIMD3<Float> = FairyTone.moss, seed: Int) {
    for k in 0 ..< 3 {
      let a = Float(k) * 2.1 + stable(380, seed) * 6
      let q = p + Vec3(cos(a), 0, sin(a)) * (size * 0.25)
      let tip = q + CastleMesh.up * (size * (0.9 + 0.5 * stable(381, seed * 3 + k))) + Vec3(cos(a), 0, sin(a)) * (size * 0.3)
      mesh.cylinder(q - CastleMesh.up * (0.02 * u), tip, r0: size * 0.12, r1: 0, sides: 3, phase: a,
                    color * (0.9 + 0.2 * stable(382, seed * 3 + k)), caps: false, jitter: 0)
    }
  }

  // MARK: Toadstools

  /// Giant toadstools along the stroke, caps in the brush colour with white spots; the biggest have a fairy door.
  mutating func fairyToadstools() {
    for (i, st) in faeRow(step: 2.8 * u, jitter: 0.5 * u, kind: 300).enumerated() {
      let h = u * (2.0 + 1.3 * stable(301, i))
      faeToadstool(at: st.p, height: h, out: st.out, index: i, cap: main, door: stable(302, i) < 0.6)
      let s = CastleMesh.right(of: st.out)
      for k in 0 ..< 2 {
        let side: Float = k == 0 ? -1 : 1
        let off = s * (side * u * (1.0 + 0.4 * stable(303, i * 2 + k))) - st.out * (u * 0.5 * stable(304, i * 2 + k))
        let hk = h * (0.32 + 0.25 * stable(305, i * 2 + k))
        faeToadstool(at: st.p + off, height: hk, out: st.out, index: 1000 + i * 2 + k, cap: main * 0.92, door: false)
      }
      faeTuft(st.p + st.out * (0.9 * u) + s * (0.4 * u), 0.5 * u, seed: i)
      faeTuft(st.p - st.out * (0.6 * u) - s * (0.7 * u), 0.45 * u, seed: i + 50)
      if mesh.isFull { break }
    }
  }

  mutating func faeToadstool(at p: Vec3, height h: Float, out: Vec3, index i: Int, cap: SIMD3<Float>, door: Bool) {
    let up = CastleMesh.up
    let leanK: Float = door ? 0.08 : 0.35
    let lean = Vec3(stable(306, i) - 0.5, 0, stable(307, i) - 0.5) * leanK
    let axis = simd_normalize(up + lean)
    let sr = h * (door ? 0.2 : 0.15)
    let capY = h * 0.78
    let spin = stable(308, i) * 2 * .pi
    faeLathe(p, axis: axis, profile: [SIMD2(0, -0.05 * u), SIMD2(sr * 1.35, -0.05 * u), SIMD2(sr * 1.15, h * 0.14),
                                      SIMD2(sr * 0.97, h * 0.45), SIMD2(sr * 0.82, capY), SIMD2(0, capY)],
             sides: 8, phase: spin) { b, _ in FairyTone.stem * (b == 0 ? 0.92 : 1) }
    // A little skirt under the cap.
    let sk = h * 0.6
    faeLathe(p, axis: axis, profile: [SIMD2(sr * 0.9, sk - 0.06 * h), SIMD2(sr * 1.55, sk - 0.1 * h),
                                      SIMD2(sr * 1.6, sk - 0.07 * h), SIMD2(sr * 0.9, sk)],
             sides: 8, phase: spin) { _, _ in FairyTone.stem * 0.94 }
    // The cap: gills underneath, a domed top.
    let R = h * (0.5 + 0.15 * stable(309, i))
    let capAxis = simd_normalize(axis + lean * 0.6)
    let capBase = p + axis * capY
    let prof: [SIMD2<Float>] = [SIMD2(sr * 0.7, 0), SIMD2(R, -0.07 * h), SIMD2(R * 1.03, 0.04 * h),
                                SIMD2(R * 0.88, 0.2 * h), SIMD2(R * 0.56, 0.31 * h), SIMD2(0, 0.35 * h)]
    faeLathe(capBase, axis: capAxis, profile: prof, sides: 10, phase: spin) { b, _ in
      b == 0 ? FairyTone.gill : cap * (0.86 + 0.07 * Float(b))
    }
    // White spots sitting on the dome.
    let (e1, e2) = CastleMesh.basis(around: capAxis)
    for k in 0 ..< 9 {
      let band = 2 + (k % 3 == 0 ? 1 : 0) + (k == 8 ? 1 : 0)
      let p0 = prof[band], p1 = prof[band + 1]
      let ang = spin + Float(k) * 2.39996 + stable(310, i * 9 + k) * 0.4
      let d = e1 * cos(ang) + e2 * sin(ang)
      let rr = (p0.x + p1.x) / 2, yy = (p0.y + p1.y) / 2
      let n = simd_normalize(d * (p1.y - p0.y) - capAxis * (p1.x - p0.x))
      let c = capBase + capAxis * yy + d * rr
      let rs = R * (0.1 + 0.07 * stable(311, i * 9 + k))
      mesh.cylinder(c - n * (0.02 * u), c + n * (0.04 * u), r0: rs, r1: rs * 0.8, sides: 6, phase: ang, FairyTone.spot,
                    capColor: FairyTone.spot, jitter: 0)
    }
    guard door else { return }
    // A round-topped door with a gold knob, and a glowing window above it.
    let s = CastleMesh.right(of: out)
    let dw = sr * 1.05
    let doorAt = p + out * (sr * 1.02)
    let frame = CastleMesh.archOutline(center: doorAt - up * (0.02 * u), right: s, width: dw + 0.16 * u,
                                       spring: dw * 0.55, segments: 5)
    faeExtrude(frame.map { $0 - out * (sr * 0.3) }, along: out, depth: sr * 0.4, FairyTone.bark)
    mesh.face(CastleMesh.archOutline(center: doorAt + out * (sr * 0.11), right: s, width: dw, spring: dw * 0.5,
                                     segments: 5), FairyTone.door, outward: out, jitter: 0)
    mesh.block(base: doorAt + out * (sr * 0.11) + s * (dw * 0.28) + up * (dw * 0.45), forward: out, width: 0.09 * u,
               depth: 0.08 * u, height: 0.09 * u, Tone.gold, jitter: 0)
    let wy = h * 0.45
    let wr = sr * 0.97 * cos(Float.pi / 8)
    faeDisc(p + axis * wy + out * (wr + 0.03 * u), normal: out, radius: sr * 0.32, sides: 8, FairyTone.glow)
    faeDisc(p + axis * wy + out * (wr + 0.01 * u), normal: out, radius: sr * 0.42, sides: 8, FairyTone.bark)
  }

  // MARK: Stump house

  /// Fairy houses in hollow tree stumps: a round door, glowing round windows, a crooked shingle roof in the brush
  /// colour and a smoking chimney.
  mutating func fairyStumpHouses() {
    for (i, st) in faeRow(step: 6.5 * u, jitter: 0.3 * u, kind: 320).enumerated() {
      faeStumpHouse(at: st.p, out: st.out, index: i)
      if mesh.isFull { break }
    }
  }

  mutating func faeStumpHouse(at p: Vec3, out: Vec3, index i: Int) {
    let up = CastleMesh.up
    let s = CastleMesh.right(of: out)
    let R = 1.45 * u, H = 2.7 * u
    let spin = stable(321, i) * 2 * .pi
    // The stump: ridged bark, flared at the foot, a cut top of pale rings.
    faeLathe(p, profile: [SIMD2(0, -0.05 * u), SIMD2(R * 1.4, -0.05 * u), SIMD2(R * 1.12, 0.4 * u),
                          SIMD2(R * 1.0, 1.2 * u), SIMD2(R * 0.97, H), SIMD2(R * 0.6, H + 0.02 * u), SIMD2(0, H)],
             sides: 12, phase: spin, rib: 0.07) { b, k in
      b >= 4 ? SIMD3<Float>(0.86, 0.72, 0.52) : FairyTone.bark * (k % 2 == 0 ? 1 : 0.84) * (b == 0 ? 0.88 : 1)
    }
    // Roots reaching out, away from the door.
    for k in 0 ..< 6 {
      let a = spin + Float(k) * 1.047 + 0.5
      let d = Vec3(cos(a), 0, sin(a))
      guard simd_dot(d, out) < 0.7 else { continue }
      let reach = R * (1.7 + 0.4 * stable(322, i * 6 + k))
      mesh.cylinder(p + d * (R * 0.85) + up * (0.8 * u), p + d * reach - up * (0.08 * u), r0: 0.32 * u, r1: 0.1 * u,
                    sides: 5, phase: a, FairyTone.bark * 0.9)
    }
    // A round door in a thick frame, a gold knob, a step of flat stones.
    let doorAt = p + out * (R * 1.0)
    let frame = CastleMesh.archOutline(center: doorAt - up * (0.05 * u), right: s, width: 1.3 * u, spring: 0.75 * u,
                                       segments: 6)
    faeExtrude(frame.map { $0 - out * (0.6 * u) }, along: out, depth: 0.95 * u, FairyTone.bark * 1.25)
    mesh.face(CastleMesh.archOutline(center: doorAt + out * (0.37 * u), right: s, width: 1.0 * u, spring: 0.7 * u,
                                     segments: 6), FairyTone.door, outward: out, jitter: 0)
    for x: Float in [-0.25, 0, 0.25] {
      beam(doorAt + out * (0.39 * u) + s * (x * u), doorAt + out * (0.39 * u) + s * (x * u) + up * (0.95 * u + (x == 0 ? 0.25 * u : 0.15 * u)),
           width: 0.05 * u, depth: 0.03 * u, side: s, FairyTone.door * 0.7)
    }
    mesh.block(base: doorAt + out * (0.4 * u) + s * (0.3 * u) + up * (0.6 * u), forward: out, width: 0.12 * u,
               depth: 0.1 * u, height: 0.12 * u, Tone.gold, jitter: 0)
    for (k, d) in [Float(1.0), 1.75].enumerated() {
      mesh.prism(base: p + out * (R + d * u) + s * (Float(k) * 0.25 * u - 0.1 * u) - up * (0.05 * u),
                 r0: 0.42 * u, r1: 0.36 * u, height: 0.15 * u, sides: 6, phase: Float(k), Tone.stone * 0.95)
    }
    // Round windows either side of the door.
    for a: Float in [-0.95, 0.95] {
      let d = Self.faeTurn(out, a)
      faeRoundWindow(at: p + d * (R * 0.96) + up * (1.55 * u), facing: d, radius: 0.36 * u)
    }
    // The roof: three shingle tiers stepping in, leaning a little, a sprout of leaves on top.
    let leanDir = Self.faeTurn(out, .pi * (0.6 + 0.8 * stable(323, i)))
    var c = p + up * (H - 0.15 * u)
    let mc = main
    for t in 0 ..< 3 {
      let tf = Float(t)
      let r0 = R * (1.38 - 0.36 * tf), r1 = r0 * 0.6
      let th = 0.95 * u
      faeLathe(c, profile: [SIMD2(0, 0), SIMD2(r0, 0), SIMD2(r0 * 0.98, 0.12 * u), SIMD2(r1, th), SIMD2(0, th)],
               sides: 10, phase: spin + tf * 0.3) { b, k in
        b == 0 ? mc * 0.6 : mc * (k % 2 == 0 ? 1 : 0.9) * (0.92 + 0.06 * tf)
      }
      c += up * (th * 0.72) + leanDir * (0.12 * u * (tf + 1))
    }
    let tip = c + up * (0.9 * u) + leanDir * (0.5 * u)
    mesh.cylinder(c, tip, r0: R * 0.36, r1: 0, sides: 10, phase: spin, main * 1.04, caps: true)
    for k in 0 ..< 2 {
      let a = spin + Float(k) * .pi
      let d = Vec3(cos(a), 0, sin(a))
      let base = tip - up * (0.05 * u)
      mesh.doubleFace([base, base + d * (0.45 * u) + up * (0.3 * u), base + d * (0.2 * u) + up * (0.45 * u)],
                      FairyTone.leaf * 1.2)
    }
    // A crooked stone chimney at the back with puffs of smoke.
    let back = Self.faeTurn(-out, 0.6)
    var ch = p + back * (R * 0.72) + up * (H + 0.2 * u)
    for k in 0 ..< 3 {
      let w = (0.62 - 0.06 * Float(k)) * u
      mesh.block(base: ch, forward: Self.faeTurn(out, Float(k) * 0.2 - 0.2), width: w, depth: w, height: 0.55 * u,
                 Tone.stone * (0.85 + 0.1 * stable(324, i * 3 + k)), topColor: Tone.rock)
      ch += up * (0.55 * u) + back * (0.06 * u)
    }
    for k in 0 ..< 3 {
      let fk = Float(k)
      mesh.ball(center: ch + up * (0.45 * u + fk * 0.55 * u) + leanDir * (fk * 0.25 * u), radius: (0.26 + 0.08 * fk) * u,
                sides: 6, phase: fk, SIMD3<Float>(0.9, 0.9, 0.93) * (1 - 0.04 * fk))
    }
    // A lantern on a post by the door, and toadstools at the foot.
    let post = p + out * (R + 0.9 * u) + s * (1.25 * u)
    beam(post - up * (0.05 * u), post + up * (1.5 * u), width: 0.12 * u, depth: 0.12 * u, side: s, FairyTone.bark * 0.8)
    beam(post + up * (1.45 * u), post + up * (1.45 * u) - s * (0.35 * u), width: 0.08 * u, depth: 0.08 * u, side: up,
         FairyTone.bark * 0.8)
    let lamp = post + up * (1.1 * u) - s * (0.35 * u)
    mesh.block(base: lamp, forward: out, width: 0.22 * u, depth: 0.22 * u, height: 0.28 * u, FairyTone.glow, jitter: 0)
    mesh.cone(base: lamp + up * (0.28 * u), radius: 0.2 * u, height: 0.16 * u, sides: 4, phase: .pi / 4, Tone.darkSteel)
    faeToadstool(at: p + Self.faeTurn(out, -1.6) * (R * 1.3), height: 0.9 * u, out: out, index: 2000 + i, cap: FairyTone.toadRed,
                 door: false)
    faeToadstool(at: p + Self.faeTurn(out, -1.95) * (R * 1.35), height: 0.6 * u, out: out, index: 2100 + i,
                 cap: FairyTone.toadRed, door: false)
    faeTuft(p + Self.faeTurn(out, 1.3) * (R * 1.35), 0.5 * u, seed: 900 + i)
  }

  // MARK: Wizard tower

  /// A crooked stone tower as tall as the stroke, glowing windows, a balcony and a bent pointed hat in the brush
  /// colour with gold stars and a crescent moon.
  mutating func fairyWizardTower() {
    guard let (b, H) = upright(minimum: 7 * u) else { return }
    let up = CastleMesh.up
    let out = -facing
    let bodyH = H * 0.64
    let nSeg = max(3, min(8, Int(bodyH / (1.5 * u))))
    let la = stable(340, 0) * 2 * .pi
    let L = Vec3(cos(la), 0, sin(la)), L2 = CastleMesh.right(of: L)
    let R0 = min(max(H * 0.1, 1.1 * u), 2.2 * u)
    var cs: [Vec3] = []
    var rs: [Float] = []
    let ph = stable(341, 0) * 6
    for k in 0 ... nSeg {
      let t = Float(k) / Float(nSeg)
      let wob = sin(Float(k) * 1.4 + ph) * 0.5 * u * t
      let wob2 = cos(Float(k) * 0.9 + ph) * 0.3 * u * t
      cs.append(b + up * (bodyH * t) + L * wob + L2 * wob2)
      rs.append(R0 * (1 - 0.25 * t))
    }
    let stone = Tone.stone
    mesh.prism(base: b - up * (0.2 * u), r0: R0 * 1.35, r1: R0 * 1.25, height: 0.55 * u, sides: 9, Tone.rock)
    for k in 0 ..< nSeg {
      let shade = 0.88 + 0.14 * stable(342, k)
      mesh.cylinder(cs[k], cs[k + 1], r0: rs[k], r1: rs[k + 1], sides: 9, phase: Float(k) * 0.2, stone * shade,
                    caps: k == nSeg - 1)
      if k > 0 {
        let ax = simd_normalize(cs[k + 1] - cs[k - 1])
        mesh.cylinder(cs[k] - ax * (0.1 * u), cs[k] + ax * (0.1 * u), r0: rs[k] + 0.12 * u, r1: rs[k] + 0.12 * u,
                      sides: 9, phase: Float(k) * 0.2, Tone.rock * 1.1)
      }
      // A window per storey, the first one facing you, the rest turning round the tower.
      if k >= 1 {
        let wd = Self.faeTurn(out, Float(k - 1) * 1.9 * (stable(343, 0) < 0.5 ? 1 : -1))
        let mid = (cs[k] + cs[k + 1]) / 2
        let rr = (rs[k] + rs[k + 1]) / 2 * 0.96
        faeArchWindow(at: mid + wd * rr, facing: wd, width: 0.42 * u, height: 0.75 * u)
      }
      // Ivy clumps.
      if stable(344, k) < 0.6 {
        let a = stable(345, k) * 2 * .pi
        let d = Vec3(cos(a), 0, sin(a))
        mesh.ball(center: cs[k] + d * (rs[k] * 0.95) + up * (0.4 * u), radius: 0.38 * u, sides: 5, phase: a,
                  FairyTone.leaf * (0.95 + 0.2 * stable(346, k)))
      }
    }
    // A door at the foot.
    let doorAt = b + out * (R0 * 0.95)
    let s = CastleMesh.right(of: out)
    faeExtrude(CastleMesh.archOutline(center: doorAt - up * (0.05 * u), right: s, width: 1.15 * u, spring: 0.9 * u,
                                      segments: 5).map { $0 - out * (0.4 * u) }, along: out, depth: 0.62 * u, Tone.rock)
    mesh.face(CastleMesh.archOutline(center: doorAt + out * (0.23 * u), right: s, width: 0.85 * u, spring: 0.85 * u,
                                     segments: 5), main * 0.55, outward: out, jitter: 0)
    // Balcony round the top storey.
    let top = cs[nSeg], rt = rs[nSeg]
    let bal = cs[nSeg - 1] + (top - cs[nSeg - 1]) * 0.35
    mesh.prism(base: bal - up * (0.12 * u), r0: rt * 1.25, r1: rt * 1.6, height: 0.28 * u, sides: 9, FairyTone.bark,
               bottomCap: true)
    var rail: [Vec3] = []
    for k in 0 ... 9 {
      let a = 2 * Float.pi * Float(k) / 9
      let q = bal + Vec3(cos(a), 0, sin(a)) * (rt * 1.52) + up * (0.16 * u)
      if k < 9 { beam(q, q + up * (0.55 * u), width: 0.07 * u, depth: 0.07 * u, side: up, FairyTone.bark * 0.75) }
      rail.append(q + up * (0.55 * u))
    }
    for (pq, q) in zip(rail, rail.dropFirst()) {
      beam(pq, q, width: 0.08 * u, depth: 0.08 * u, side: up, FairyTone.bark * 0.75)
    }
    // The hat: a brim and a cone that bends over towards its tip.
    let hatH = max(H - bodyH, 2.5 * u)
    let mc = main
    let brimR = rt * 1.55
    faeLathe(top - up * (0.05 * u), profile: [SIMD2(0, 0), SIMD2(brimR, 0), SIMD2(brimR * 0.96, 0.14 * u), SIMD2(0, 0.14 * u)],
             sides: 10) { b, _ in b == 0 ? mc * 0.55 : mc * 0.85 }
    let bendDir = Self.faeTurn(out, .pi / 2 * (stable(347, 0) < 0.5 ? 1 : -1))
    var hp: [Vec3] = []
    var hr: [Float] = []
    for k in 0 ... 5 {
      let t = Float(k) / 5
      hp.append(top + up * (0.08 * u + hatH * t * (1 - 0.12 * t * t)) + bendDir * (t * t * t * hatH * 0.42))
      hr.append(rt * 1.12 * (1 - t))
    }
    for k in 0 ..< 5 {
      mesh.cylinder(hp[k], hp[k + 1], r0: hr[k], r1: hr[k + 1], sides: 10, main * (0.95 + 0.04 * Float(k)),
                    caps: k == 0, jitter: 0.05)
      if k < 4 {
        let ax = simd_normalize(hp[k + 1] - hp[k])
        mesh.cylinder(hp[k + 1] - ax * (0.03 * u), hp[k + 1] + ax * (0.03 * u), r0: hr[k + 1] * 1.01,
                      r1: hr[k + 1] * 1.01, sides: 10, main, caps: false, jitter: 0)
      }
    }
    // A gold band and stars on the hat.
    let ax0 = simd_normalize(hp[1] - hp[0])
    mesh.cylinder(hp[0] + ax0 * (0.12 * u), hp[0] + ax0 * (0.38 * u), r0: hr[0] * 0.99 + 0.04 * u,
                  r1: hr[0] * 0.95 + 0.04 * u, sides: 10, Tone.gold, caps: false, jitter: 0)
    for k in 0 ..< 5 {
      let seg = 1 + k % 3
      let t = 0.3 + 0.4 * stable(348, k)
      let c = hp[seg] + (hp[seg + 1] - hp[seg]) * t
      let r = hr[seg] + (hr[seg + 1] - hr[seg]) * t
      let a = Float(k) * 2.4 + 0.3
      let ax = simd_normalize(hp[seg + 1] - hp[seg])
      let (e1, e2) = CastleMesh.basis(around: ax)
      let d = e1 * cos(a) + e2 * sin(a)
      faeGem(c + d * (r + 0.02 * u), 0.13 * u, Tone.gold, phase: a)
    }
    // A crescent moon on the tip.
    let tip = hp[5]
    let moonC = tip + up * (0.45 * u)
    var prev: Vec3?
    for k in 0 ... 6 {
      let a = 0.5 + Float(k) / 6 * 5.2
      let q = moonC + up * (cos(a) * 0.38 * u) + s * (sin(a) * 0.38 * u)
      if let pq = prev {
        let thick = (0.05 + 0.08 * sin(Float(k) / 6 * .pi)) * u
        mesh.cylinder(pq, q, r0: thick, r1: thick, sides: 5, Tone.gold)
      }
      prev = q
    }
    beam(tip, moonC - up * (0.38 * u), width: 0.05 * u, depth: 0.05 * u, side: s, Tone.gold)
    // Sparkles drifting round the tower.
    for k in 0 ..< 5 {
      let a = Float(k) * 1.3 + ph
      let y = bodyH * (0.3 + 0.6 * stable(349, k))
      faeGem(b + Vec3(cos(a), 0, sin(a)) * (R0 * 1.9) + up * y, 0.12 * u, FairyTone.rune, phase: a)
    }
  }

  // MARK: Crystals

  /// Clusters of crystal points in the brush colour growing out of mossy rocks.
  mutating func fairyCrystals() {
    for (i, st) in faeRow(step: 2.6 * u, jitter: 0.5 * u, kind: 350).enumerated() {
      faeCrystalCluster(at: st.p, index: i, scale: 0.8 + 0.4 * stable(351, i))
      if mesh.isFull { break }
    }
  }

  mutating func faeCrystalCluster(at p: Vec3, index i: Int, scale sc: Float) {
    let up = CastleMesh.up
    let spin = stable(352, i) * 2 * .pi
    mesh.ball(center: p + up * (0.12 * u), radius: 0.62 * u * sc, sides: 6, phase: spin, Tone.rock * 1.05)
    mesh.ball(center: p + Vec3(cos(spin), 0, sin(spin)) * (0.55 * u * sc), radius: 0.35 * u * sc, sides: 5,
              phase: spin + 1, Tone.rock * 0.95)
    faeTuft(p + Vec3(cos(spin + 2), 0, sin(spin + 2)) * (0.7 * u * sc), 0.4 * u, seed: 600 + i)
    let tipColor = Self.faeMix(main, SIMD3(1, 1, 1), 0.45)
    let count = 5 + Int(stable(353, i) * 3)
    for k in 0 ..< count {
      let a = spin + Float(k) * 2.39996
      let d = Vec3(cos(a), 0, sin(a))
      let tilt: Float = k == 0 ? 0.08 : 0.35 + 0.45 * stable(354, i * 8 + k)
      let axis = simd_normalize(up + d * tilt)
      let root = p + d * (k == 0 ? 0 : (0.2 + 0.25 * stable(355, i * 8 + k)) * u * sc)
      let len = (k == 0 ? 2.5 : 0.8 + 1.1 * stable(356, i * 8 + k)) * u * sc
      let rad = len * (k == 0 ? 0.15 : 0.17)
      let shade = 0.85 + 0.25 * stable(357, i * 8 + k)
      let ph = stable(358, i * 8 + k) * 2
      let top = root + axis * len
      mesh.cylinder(root - up * (0.05 * u), top, r0: rad, r1: rad * 0.9, sides: 6, phase: ph, main * shade,
                    caps: false, jitter: 0.12)
      mesh.cylinder(top, top + axis * (rad * 1.9), r0: rad * 0.9, r1: 0, sides: 6, phase: ph, tipColor * shade,
                    caps: false, jitter: 0.1)
    }
    for k in 0 ..< 2 {
      let a = spin + Float(k) * 2.8 + 0.7
      faeGem(p + Vec3(cos(a), 0, sin(a)) * (0.9 * u * sc) + up * ((1.6 + 0.9 * Float(k)) * u * sc), 0.1 * u,
             tipColor, phase: a)
    }
  }

  // MARK: Glowing flowers

  /// A bed of glowing flowers along the stroke: bluebells, star flowers and cups in tints of the brush colour, their
  /// hearts lit, with fireflies drifting over them.
  mutating func fairyFlowers() {
    let rows = faeRow(step: 0.42 * u, jitter: 0, kind: 360)
    let tints: [SIMD3<Float>] = [main, Self.faeMix(main, FairyTone.glow, 0.3), Self.faeMix(main, SIMD3(1, 1, 1), 0.35),
                                 main * 0.85]
    let up = CastleMesh.up
    let tap = rows.count == 1
    for (i, st) in rows.enumerated() {
      let s = CastleMesh.right(of: st.dir)
      let count = tap ? 7 : 1
      for j in 0 ..< count {
        let id = i * 8 + j
        var p = st.p + s * ((stable(361, id) - 0.5) * 1.8 * u)
        if tap { p = st.p + Vec3(cos(Float(j) * 2.4), 0, sin(Float(j) * 2.4)) * (sqrt(Float(j) / 7) * 1.2 * u) }
        faeFlower(at: p, index: id, color: pick(tints, stable(362, id)))
        if j % 3 == 0 { faeTuft(p + s * (0.3 * u), 0.35 * u, seed: 700 + id) }
        if stable(363, id) < 0.3 {
          faeGem(p + up * ((1.6 + 0.9 * stable(364, id)) * u) + st.dir * (0.3 * u), 0.07 * u, FairyTone.glow, phase: Float(id))
        }
      }
      if mesh.isFull { break }
    }
  }

  mutating func faeFlower(at p: Vec3, index i: Int, color: SIMD3<Float>) {
    let up = CastleMesh.up
    let h = u * (0.7 + 0.8 * stable(365, i))
    let a = stable(366, i) * 2 * .pi
    let d = Vec3(cos(a), 0, sin(a))
    let top = p + up * h + d * (0.12 * u)
    let kind = stable(367, i)
    beam(p - up * (0.03 * u), top, width: 0.06 * u, depth: 0.06 * u, side: d, FairyTone.leaf)
    for k in 0 ..< 2 {
      let ld = Self.faeTurn(d, Float(k) * .pi + 0.6)
      let lb = p + up * (h * (0.15 + 0.15 * Float(k)))
      mesh.doubleFace([lb, lb + ld * (0.35 * u) + up * (0.15 * u), lb + ld * (0.12 * u) + up * (0.4 * u)],
                      FairyTone.leaf * 1.15)
    }
    let r = u * (0.22 + 0.08 * stable(368, i))
    if kind < 0.36 {
      // A bluebell nodding off a hooked stem, glowing inside.
      let hook = top + d * (0.22 * u) + up * (0.05 * u)
      beam(top, hook, width: 0.05 * u, depth: 0.05 * u, side: up, FairyTone.leaf)
      let axis = simd_normalize(-up + d * 0.35)
      faeLathe(hook, axis: axis, profile: [SIMD2(0, 0), SIMD2(r * 0.5, r * 0.15), SIMD2(r * 0.8, r * 0.6),
                                           SIMD2(r * 1.0, r * 1.05)], sides: 6, phase: a) { b, _ in color * (0.85 + 0.08 * Float(b)) }
      faeDisc(hook + axis * (r * 0.98), normal: axis, radius: r * 0.92, sides: 6, phase: a, FairyTone.glow)
    } else if kind < 0.7 {
      // A star flower: five petals round a glowing heart.
      for k in 0 ..< 5 {
        let pa = a + Float(k) * 2 * .pi / 5
        let pd = Vec3(cos(pa), 0, sin(pa)), ps = CastleMesh.right(of: pd)
        let tip = top + pd * (r * 1.5) + up * (r * 0.35)
        mesh.doubleFace([top + ps * (r * 0.18), top + pd * (r * 0.8) + ps * (r * 0.45) + up * (r * 0.2), tip,
                         top + pd * (r * 0.8) - ps * (r * 0.45) + up * (r * 0.2)], color * (0.92 + 0.08 * Float(k % 2)))
      }
      mesh.ball(center: top + up * (0.06 * u), radius: r * 0.4, sides: 5, FairyTone.glow, jitter: 0)
    } else {
      // A tulip cup open to the sky, lit from within.
      faeLathe(top, profile: [SIMD2(0, 0), SIMD2(r * 0.7, r * 0.25), SIMD2(r * 0.9, r * 0.85), SIMD2(r * 0.75, r * 1.35)],
               sides: 6, phase: a) { b, k in color * (k % 2 == 0 ? 1 : 0.86) * (0.9 + 0.05 * Float(b)) }
      faeDisc(top + up * (r * 0.95), normal: up, radius: r * 0.75, sides: 6, phase: a, FairyTone.glow)
    }
  }

  // MARK: Stone circle

  /// Standing stones round the loop, mossy tops, glowing runes facing in, lintels across some pairs; a ring of
  /// toadstools and an altar with a glowing gem in the middle. An open stroke gives an avenue of stones.
  mutating func fairyStoneCircle() {
    guard path.groundLength > 2 * u else { return }
    let up = CastleMesh.up
    let pts = path.resampled(spacing: 0.4 * u)
    let closed = path.isClosed(minLength: 6 * u, gap: 2 * u)
    var st = CastlePath.stations(along: pts, step: 2.1 * u, start: closed ? 0 : 0.6 * u)
    if closed, st.count > 3, let f = st.first, let l = st.last, simd_length(CastlePath.flat(l.p - f.p)) < 1.3 * u {
      st.removeLast()
    }
    guard !st.isEmpty else { return }
    var centre = pts.reduce(.zero, +) / Float(pts.count)
    centre.y = pts[0].y
    let meanR = st.map { simd_length(CastlePath.flat($0.p - centre)) }.reduce(0, +) / Float(st.count)
    var heights = st.indices.map { u * (2.3 + 1.0 * stable(370, $0)) }
    let lintels = closed && st.count >= 6
    if lintels {
      for k in stride(from: 0, to: st.count - 1, by: 3) { heights[k + 1] = heights[k] }
    }
    for (k, s) in st.enumerated() {
      let inward = closed ? CastleMesh.horizontal(centre - s.p) : CastleMesh.right(of: s.dir)
      let r = CastleMesh.right(of: inward)
      let linked = lintels && (k % 3 == 0 || k % 3 == 1) && !(k % 3 == 0 && k + 1 >= st.count)
      let ht = heights[k]
      let hw: Float = (0.5 + 0.1 * stable(371, k)) * u, hd: Float = 0.3 * u
      let lean = linked ? Vec3.zero : (r * (stable(372, k) - 0.5) + inward * (stable(373, k) - 0.5)) * (0.5 * u)
      let sl = linked ? 0 : (stable(374, k) - 0.5) * 0.5 * u
      let p = s.p - up * (0.15 * u)
      let bot = [p - r * hw - inward * hd, p + r * hw - inward * hd, p + r * hw + inward * hd, p - r * hw + inward * hd]
      let tw: Float = 0.78, td: Float = 0.8
      let q = p + lean
      let top = [q - r * (hw * tw) - inward * (hd * td) + up * (ht + sl), q + r * (hw * tw) - inward * (hd * td) + up * (ht - sl),
                 q + r * (hw * tw) + inward * (hd * td) + up * (ht - sl), q - r * (hw * tw) + inward * (hd * td) + up * (ht + sl)]
      let mossy = stable(375, k) < 0.55
      let stone = main * (0.88 + 0.16 * stable(376, k))
      mesh.hexahedron(bottom: bot, top: top, stone, topColor: mossy ? FairyTone.moss : stone * 1.08, jitter: 0.06)
      // A glowing rune on the inner face.
      if k % 2 == 0 {
        let y = ht * 0.5
        let c = p + lean * 0.5 + inward * (hd * 0.9 + 0.04 * u) + up * y
        mesh.face([c - up * (0.32 * u), c + r * (0.17 * u), c + up * (0.32 * u), c - r * (0.17 * u)], FairyTone.rune,
                  outward: inward, jitter: 0)
      }
      if mossy {
        mesh.ball(center: q + up * (ht + 0.02 * u) + r * (0.12 * u), radius: 0.26 * u, sides: 5, phase: Float(k),
                  FairyTone.moss * 0.9)
      }
      faeTuft(s.p - inward * (0.55 * u) + r * (0.3 * u), 0.4 * u, seed: 800 + k)
      if lintels && k % 3 == 0 && k + 1 < st.count {
        let a = st[k].p + up * (ht - 0.15 * u), b = st[k + 1].p + up * (ht - 0.15 * u)
        let d = simd_normalize(b - a)
        beam(a - d * (0.55 * u) + up * (0.28 * u), b + d * (0.55 * u) + up * (0.28 * u), width: 0.62 * u, depth: 0.56 * u,
             side: CastleMesh.right(of: CastleMesh.horizontal(d)), main * 0.92)
      }
      if mesh.isFull { return }
    }
    guard closed, meanR > 2.6 * u else { return }
    // The altar and a fairy ring of toadstools.
    mesh.block(base: centre - up * (0.05 * u), forward: facing, width: 1.6 * u, depth: 1.0 * u, height: 0.65 * u, main * 0.9,
               topColor: main * 1.05)
    faeGem(centre + up * (1.0 * u), 0.3 * u, FairyTone.rune)
    let ringR = meanR * 0.48
    let n = min(14, max(6, Int(ringR * 2 * .pi / (1.2 * u))))
    for k in 0 ..< n {
      let a = 2 * Float.pi * Float(k) / Float(n) + stable(377, k) * 0.3
      let q = centre + Vec3(cos(a), 0, sin(a)) * ringR
      faeToadstool(at: q, height: u * (0.5 + 0.3 * stable(378, k)), out: facing, index: 3000 + k,
                   cap: FairyTone.toadRed, door: false)
    }
  }

  // MARK: Stepping stones

  /// Flat stepping stones in the brush colour, left and right of the stroke, with grass, toadstools, little flowers
  /// and now and then a stone with a glowing heart.
  mutating func fairyPath() {
    let up = CastleMesh.up
    for (i, st) in faeRow(step: 0.95 * u, jitter: 0.06 * u, kind: 390).enumerated() {
      let s = CastleMesh.right(of: st.dir)
      let off = (i % 2 == 0 ? 1 : -1) * 0.24 * u
      let p = st.p + s * off
      let r = u * (0.4 + 0.14 * stable(391, i))
      let h = 0.2 * u
      let n = 6 + i % 2
      let ph = stable(392, i) * 2
      let stone = main * (0.88 + 0.16 * stable(393, i))
      mesh.prism(base: p - up * (0.06 * u), r0: r, r1: r * 0.84, height: h, sides: n, phase: ph, stone,
                 capColor: stone * 1.08)
      if i % 5 == 2 {
        faeDisc(p + up * (h - 0.06 * u + 0.012 * u), normal: up, radius: r * 0.3, sides: 5, phase: ph, FairyTone.rune)
      }
      let side: Float = off > 0 ? 1 : -1
      let edge = p + s * (side * (r + 0.35 * u))
      let deco = stable(394, i)
      if deco < 0.35 {
        faeTuft(edge, 0.42 * u, seed: 1000 + i)
      } else if deco < 0.5 {
        faeToadstool(at: edge, height: u * (0.55 + 0.3 * stable(395, i)), out: s * side, index: 4000 + i,
                     cap: FairyTone.toadRed, door: false)
      } else if deco < 0.68 {
        let tint = pick(FairyTone.petals, stable(396, i))
        let stemTop = edge + up * (0.45 * u)
        beam(edge, stemTop, width: 0.05 * u, depth: 0.05 * u, side: s, FairyTone.leaf)
        for k in 0 ..< 5 {
          let a = Float(k) * 1.2566 + ph
          let d = Vec3(cos(a), 0, sin(a))
          mesh.doubleFace([stemTop, stemTop + Self.faeTurn(d, 0.4) * (0.18 * u), stemTop + d * (0.24 * u) + up * (0.04 * u),
                           stemTop + Self.faeTurn(d, -0.4) * (0.18 * u)], tint)
        }
        mesh.prism(base: stemTop - up * (0.02 * u), r0: 0.07 * u, r1: 0.05 * u, height: 0.06 * u, sides: 5, Tone.gold)
      } else if deco < 0.78 {
        mesh.prism(base: edge - up * (0.05 * u), r0: 0.2 * u, r1: 0.15 * u, height: 0.12 * u, sides: 5, phase: ph,
                   stone * 0.9)
      }
      if mesh.isFull { break }
    }
  }

  // MARK: Portal

  /// A magic portal drawn across its opening: an arch of mossy standing stones round a swirling disc in the brush
  /// colour, a glowing keystone, vines and sparkles.
  mutating func fairyPortal() {
    let up = CastleMesh.up
    let a0 = path.first, a1 = path.last
    var W = simd_length(CastlePath.flat(a1 - a0))
    let d = W > 0.8 * u ? CastleMesh.horizontal(a1 - a0) : CastleMesh.right(of: facing)
    W = min(max(W, 3.2 * u), 10 * u)
    let out = CastleMesh.right(of: d)
    var m = (a0 + a1) / 2
    m.y = min(a0.y, a1.y)
    let pw: Float = 0.95 * u
    let rc = W / 2
    let ri = rc - pw / 2
    let Hs = max(1.6 * u, W * 0.42)
    let stoneTone = Self.faeMix(Tone.stone, main, 0.12)
    // The step under it.
    mesh.block(base: m - up * (0.1 * u), forward: out, width: W + 1.6 * u, depth: 1.7 * u, height: 0.28 * u, Tone.rock,
               topColor: Tone.rock * 1.12)
    // Two pillars of stacked stones.
    for side: Float in [-1, 1] {
      let pc = m + d * (side * rc)
      let n = max(2, Int((Hs / (0.75 * u)).rounded()))
      let bh = Hs / Float(n)
      for k in 0 ..< n {
        let w = pw * (0.95 + 0.18 * stable(400, k * 2 + (side > 0 ? 1 : 0)))
        mesh.block(base: pc + up * (0.18 * u + bh * Float(k)), forward: Self.faeTurn(out, (stable(401, k * 2 + (side > 0 ? 1 : 0)) - 0.5) * 0.3),
                   width: w, depth: 0.95 * u, height: bh * 0.97,
                   stoneTone * (0.86 + 0.16 * stable(402, k * 2 + (side > 0 ? 1 : 0))))
      }
    }
    // The arch: voussoirs round a half circle, a glowing keystone.
    let base = m + up * (0.18 * u + Hs)
    let k = 9
    for j in 0 ..< k {
      let th = Float.pi * (Float(j) + 0.5) / Float(k)
      let n = d * cos(th) + up * sin(th)
      let t = -d * sin(th) + up * cos(th)
      let c = base + n * rc
      let half = Vec3(Float.pi * rc / Float(k) * 0.47, pw * 0.5, (j == k / 2 ? 0.58 : 0.48) * u)
      let tone = j == k / 2 ? stoneTone * 1.12 : stoneTone * (0.86 + 0.16 * stable(403, j))
      mesh.box(center: c, right: t, up: n, forward: out, half: half, tone)
      if j == k / 2 {
        for o: Float in [1, -1] {
          mesh.face([c + out * (o * 0.6 * u) + up * (0.28 * u), c + out * (o * 0.6 * u) + d * (0.2 * u),
                     c + out * (o * 0.6 * u) - up * (0.28 * u), c + out * (o * 0.6 * u) - d * (0.2 * u)], FairyTone.rune,
                    outward: out * o, jitter: 0)
        }
      }
      // Vines: leaves over the front and back of the arch.
      for o: Float in [1, -1] where stable(404, j * 2 + (o > 0 ? 1 : 0)) < 0.7 {
        let lc = c + out * (o * 0.5 * u) + t * ((stable(405, j) - 0.5) * 0.4 * u)
        let ld = simd_normalize(t * (stable(406, j) - 0.5) + n * 0.6)
        mesh.doubleFace([lc, lc + ld * (0.42 * u) + t * (0.18 * u), lc + ld * (0.5 * u) - t * (0.12 * u)],
                        FairyTone.leaf * (1.0 + 0.25 * stable(407, j)))
        if stable(408, j) < 0.3 {
          mesh.ball(center: lc + ld * (0.2 * u) + out * (o * 0.06 * u), radius: 0.12 * u, sides: 5,
                    pick(FairyTone.petals, stable(409, j)), jitter: 0)
        }
      }
    }
    // Leaves trailing down the pillars.
    for side: Float in [-1, 1] {
      for k in 0 ..< 4 {
        let id = k * 2 + (side > 0 ? 1 : 0)
        let y = 0.4 * u + Hs * (Float(k) + stable(410, id)) / 4
        let lc = m + d * (side * (rc + pw * 0.3 * (stable(411, id) - 0.5))) + out * (0.5 * u) + up * y
        mesh.doubleFace([lc, lc + d * (0.3 * u) - up * (0.2 * u), lc - up * (0.42 * u)],
                        FairyTone.leaf * (1.0 + 0.2 * stable(412, id)))
      }
    }
    // The swirl: nested layers of the opening, brighter and turning towards the middle, on both faces.
    let opening = CastleMesh.archOutline(center: m + up * (0.18 * u), right: d, width: 2 * ri, spring: Hs, segments: 10)
    let cen = m + up * (0.18 * u + Hs * 0.72)
    let layers: [Float] = [1.0, 0.8, 0.6, 0.4, 0.2]
    for (l, sc) in layers.enumerated() {
      let turn = Float(l) * 0.35
      let ring = opening.map { p -> Vec3 in
        let v = p - cen
        let x = simd_dot(v, d), y = simd_dot(v, up)
        let rx = x * cos(turn) - y * sin(turn), ry = x * sin(turn) + y * cos(turn)
        return cen + (d * rx + up * ry) * sc
      }
      let tint = Self.faeMix(main * 0.55, Self.faeMix(main, SIMD3(1, 1, 1), 0.7), Float(l) / 4)
      for o: Float in [1, -1] {
        mesh.face(ring.map { $0 + out * (o * (0.03 + 0.03 * Float(l)) * u) }, tint, outward: out * o, jitter: 0)
      }
    }
    // Sparkles and toadstools at the feet.
    for j in 0 ..< 7 {
      let a = Float.pi * stable(413, j)
      let rr = rc * (0.7 + 0.6 * stable(414, j))
      let q = base + (d * cos(a) + up * sin(a)) * rr + out * ((stable(415, j) - 0.3) * 1.6 * u)
      faeGem(q, 0.1 * u, j % 2 == 0 ? FairyTone.rune : FairyTone.glow, phase: Float(j))
    }
    faeToadstool(at: m + d * (rc + 1.0 * u) + out * (0.5 * u), height: 0.9 * u, out: out, index: 5000, cap: FairyTone.toadRed,
                 door: false)
    faeToadstool(at: m - d * (rc + 0.9 * u) + out * (0.7 * u), height: 0.6 * u, out: out, index: 5001, cap: FairyTone.toadRed,
                 door: false)
  }
}
