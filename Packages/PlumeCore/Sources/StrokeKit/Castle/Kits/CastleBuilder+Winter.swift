// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// Winter Wonderland pieces: snowmen, snowy pines, igloo, log cabin, ice rink, reindeer sled, candy-cane lamp posts
// and a Christmas tree. The brush colour paints the main surface (scarves, needles, ice, logs, the sled, the cane
// stripes); snow, coal, glow and the festive ornament colours come from the fixed tones below.

import simd
import PlumeMath

extension CastleBuilder {
  static let winterBuilders: [String: KitBuild] = [
    "winterSnowman": { $0.winterSnowmen() },
    "winterPines": { $0.winterPines() },
    "winterIgloo": { $0.winterIgloos() },
    "winterCabin": { $0.winterCabins() },
    "winterRink": { $0.winterRink() },
    "winterSled": { $0.winterSleds() },
    "winterLampPosts": { $0.winterLampPosts() },
    "winterTree": { $0.winterTree() },
  ]

  enum WinterTone {
    static let snow = SIMD3<Float>(0.95, 0.97, 1.0)
    static let snowShade = SIMD3<Float>(0.82, 0.88, 0.97)
    static let ice = SIMD3<Float>(0.80, 0.92, 1.0)
    static let coal = SIMD3<Float>(0.10, 0.10, 0.12)
    static let carrot = SIMD3<Float>(0.98, 0.52, 0.14)
    static let glow = SIMD3<Float>(1.0, 0.83, 0.42)
    static let twig = SIMD3<Float>(0.36, 0.24, 0.15)
    static let fur = SIMD3<Float>(0.56, 0.38, 0.24)
    static let antler = SIMD3<Float>(0.80, 0.68, 0.50)
    static let pine = SIMD3<Float>(0.14, 0.42, 0.26)
    static let chimney = SIMD3<Float>(0.58, 0.55, 0.52)
    static let smoke = SIMD3<Float>(0.88, 0.89, 0.92)
    static let skin = SIMD3<Float>(0.96, 0.78, 0.66)
    static let festive: [SIMD3<Float>] = [
      SIMD3(0.86, 0.14, 0.16), SIMD3(0.14, 0.52, 0.28), SIMD3(0.97, 0.76, 0.24), SIMD3(0.22, 0.44, 0.88),
      SIMD3(0.96, 0.96, 0.94), SIMD3(0.62, 0.34, 0.80),
    ]
  }

  /// Which way an item of a row faces: towards the viewer for a tap, else out to the stroke's right.
  func winterFront(_ dir: Vec3) -> Vec3 { path.groundLength > 0.3 * u ? CastleMesh.right(of: dir) : -facing }

  // MARK: Shared parts

  /// A rounder ball than `ball`: five bands, `n` sides (snowballs, ornaments, smoke, heads).
  mutating func winterOrb(_ c: Vec3, _ r: Float, sides n: Int = 8, phase: Float = 0, _ color: SIMD3<Float>,
                          jitter: Float = 0.04) {
    let up = CastleMesh.up
    mesh.prism(base: c - up * (0.92 * r), r0: 0.4 * r, r1: 0.83 * r, height: 0.37 * r, sides: n, phase: phase, color,
               topCap: false, bottomCap: true, jitter: jitter)
    mesh.prism(base: c - up * (0.55 * r), r0: 0.83 * r, r1: r, height: 0.55 * r, sides: n, phase: phase + .pi / Float(n),
               color, topCap: false, jitter: jitter)
    mesh.prism(base: c, r0: r, r1: 0.83 * r, height: 0.55 * r, sides: n, phase: phase + .pi / Float(n), color,
               topCap: false, jitter: jitter)
    mesh.prism(base: c + up * (0.55 * r), r0: 0.83 * r, r1: 0.4 * r, height: 0.37 * r, sides: n, phase: phase, color,
               jitter: jitter)
  }

  /// A wrapped present standing on `p`, with ribbon bands and a bow.
  mutating func winterPresent(at p: Vec3, forward f: Vec3, size w: Float, height h: Float, _ color: SIMD3<Float>,
                              ribbon: SIMD3<Float>) {
    let up = CastleMesh.up
    let r = CastleMesh.right(of: f)
    mesh.block(base: p, forward: f, width: w, depth: w * 0.9, height: h, color)
    mesh.block(base: p - up * (0.005 * u), forward: f, width: w * 0.18, depth: w * 0.9 + 0.03 * u, height: h + 0.025 * u,
               ribbon, jitter: 0)
    mesh.block(base: p - up * (0.005 * u), forward: f, width: w + 0.03 * u, depth: w * 0.16, height: h + 0.025 * u,
               ribbon, jitter: 0)
    let top = p + up * (h + 0.02 * u)
    for side: Float in [-1, 1] {
      mesh.doubleFace([top, top + r * (side * w * 0.34) + up * (w * 0.24) + f * (w * 0.1),
                       top + r * (side * w * 0.36) + up * (w * 0.04) - f * (w * 0.12)], ribbon)
    }
    mesh.block(base: top - up * (0.01 * u), forward: f, width: w * 0.14, depth: w * 0.14, height: w * 0.1, ribbon * 0.9)
  }

  /// A gabled roof with a blanket of snow and icicles along the eaves. `c` is the eave centre, the ridge runs along
  /// `d` for `length`, `span` across, rising `rise`.
  mutating func winterSnowRoof(at c: Vec3, along d: Vec3, length w: Float, span dp: Float, rise rh: Float,
                               _ roof: SIMD3<Float>, gable: SIMD3<Float>, overhang oh: Float, kind: Int32) {
    let up = CastleMesh.up
    let d = CastleMesh.horizontal(d)
    let sv = CastleMesh.right(of: d)
    let ext = d * (w / 2 + oh * u)
    let ridge = c + up * rh
    for side: Float in [-1, 1] {
      let eave = c + sv * (side * (dp / 2 + oh * u)) - up * (oh * u * rh / max(dp / 2, 1e-3))
      let top = [ridge - ext, ridge + ext, eave + ext, eave - ext]
      var n = simd_cross(ext, eave - ridge)
      n = simd_normalize(n.y < 0 ? -n : n)
      mesh.hexahedron(bottom: top.map { $0 - n * (0.14 * u) }, top: top, roof * 0.78, topColor: roof, jitter: 0.06)
      let sext = d * (w / 2 + oh * u - 0.04 * u)
      let drip = eave + sv * (side * 0.06 * u) - up * (0.04 * u)
      let snowTop = [ridge - sext, ridge + sext, drip + sext, drip - sext]
      mesh.hexahedron(bottom: snowTop.map { $0 + n * (0.005 * u) }, top: snowTop.map { $0 + n * (0.2 * u) },
                      WinterTone.snowShade, topColor: WinterTone.snow, jitter: 0.03)
      // Icicles hanging from the eave.
      let lo = eave - n * (0.14 * u)
      let count = max(2, Int((2 * simd_length(ext)) / (0.3 * u)))
      for k in 0 ..< count {
        let t = (Float(k) + 0.5) / Float(count) * 2 - 1
        let tip = lo + ext * (t * 0.97)
        let len = u * (0.14 + 0.38 * stable(kind, k + (side > 0 ? 500 : 0)))
        mesh.cylinder(tip, tip - up * len, r0: 0.06 * u, r1: 0, sides: 4, WinterTone.ice, caps: false, jitter: 0.08)
      }
    }
    beam(ridge - ext + up * (0.14 * u), ridge + ext + up * (0.14 * u), width: 0.36 * u, depth: 0.22 * u, side: sv,
         WinterTone.snow)
    for end: Float in [-1, 1] {
      let e = c + d * (end * w / 2)
      mesh.face([e + sv * (dp / 2), e - sv * (dp / 2), e + up * rh], gable, outward: d * end, jitter: 0)
    }
  }

  /// A mound of snow on the ground at `p`.
  mutating func winterMound(_ p: Vec3, radius r: Float, phase: Float = 0) {
    let up = CastleMesh.up
    mesh.prism(base: p - up * (0.1 * u), r0: r, r1: r * 0.72, height: 0.22 * u, sides: 9, phase: phase,
               WinterTone.snowShade, capColor: WinterTone.snow, jitter: 0.03)
  }

  // MARK: Snowmen

  /// Snowmen: three snowballs, coal eyes and buttons, a carrot nose, stick arms, a scarf in the brush colour and a
  /// top hat or a bobble hat.
  mutating func winterSnowmen() {
    for (i, st) in stationsAlong(step: 2.4 * u, jitter: 0.2 * u, kind: 4101).enumerated() {
      winterSnowman(at: st.p, facing: winterFront(st.dir), index: i)
      if mesh.isFull { break }
    }
  }

  mutating func winterSnowman(at p: Vec3, facing f0: Vec3, index i: Int) {
    let up = CastleMesh.up
    let turn = (stable(4102, i) - 0.5) * 0.7
    let f = simd_normalize(f0 * cos(turn) + CastleMesh.right(of: f0) * sin(turn))
    let s = CastleMesh.right(of: f)
    let r1 = u * 0.82 * (0.92 + 0.16 * stable(4103, i)), r2 = r1 * 0.72, r3 = r1 * 0.54
    let c1 = p + up * (0.92 * r1 - 0.12 * u)
    let c2 = c1 + up * ((r1 + r2) * 0.78)
    let c3 = c2 + up * ((r2 + r3) * 0.8)
    let ph = atan2(f.z, f.x)
    winterMound(p, radius: r1 * 1.3, phase: ph)
    winterOrb(c1, r1, sides: 9, phase: ph, WinterTone.snow)
    winterOrb(c2, r2, sides: 9, phase: ph + 0.3, WinterTone.snow)
    winterOrb(c3, r3, sides: 8, phase: ph, WinterTone.snow)
    // Face.
    for side: Float in [-1, 1] {
      mesh.block(base: c3 + f * (r3 * 0.86) + s * (side * r3 * 0.36) + up * (r3 * 0.18), forward: f, width: 0.12 * u,
                 depth: 0.14 * u, height: 0.12 * u, WinterTone.coal, jitter: 0)
    }
    mesh.cylinder(c3 + f * (r3 * 0.8), c3 + f * (r3 + 0.5 * u) - up * (0.03 * u), r0: 0.09 * u, r1: 0, sides: 5,
                  WinterTone.carrot)
    for k in 0 ..< 5 {
      let a = (Float(k) / 4 - 0.5) * 1.2
      let m = c3 + f * (r3 * 0.84 * cos(a)) + s * (r3 * 0.84 * sin(a) * 0.62) - up * (r3 * (0.32 - 0.1 * abs(a)))
      mesh.block(base: m, forward: f, width: 0.07 * u, depth: 0.1 * u, height: 0.07 * u, WinterTone.coal, jitter: 0)
    }
    for k in 0 ..< 3 {
      let y = (0.45 - 0.42 * Float(k)) * r2
      let rad = r2 * (0.95 - 0.12 * abs(y / r2))
      mesh.block(base: c2 + f * rad + up * y, forward: f, width: 0.12 * u, depth: 0.14 * u, height: 0.12 * u,
                 WinterTone.coal, jitter: 0)
    }
    // Scarf with a hanging tail.
    let neck = c2 + up * (r2 * 0.62)
    mesh.prism(base: neck, r0: r2 * 0.8, r1: r2 * 0.66, height: 0.24 * u, sides: 9, phase: ph, main, jitter: 0.05)
    let knot = neck + f * (r2 * 0.66) + s * (r2 * 0.35) + up * (0.1 * u)
    beam(knot, knot + f * (0.18 * u) - up * (0.6 * u) + s * (0.05 * u), width: 0.2 * u, depth: 0.06 * u, side: s,
         main * 0.9)
    for k in 0 ..< 3 {
      let tip = knot + f * (0.18 * u) - up * (0.62 * u) + s * ((Float(k) - 1) * 0.06 * u + 0.05 * u)
      beam(tip, tip - up * (0.1 * u), width: 0.04 * u, depth: 0.04 * u, side: s, main * 1.1)
    }
    // Stick arms, one waving.
    for side: Float in [-1, 1] {
      let root = c2 + s * (side * r2 * 0.8) + up * (0.05 * u)
      let wave = side > 0 && stable(4104, i) < 0.6
      let hand = root + s * (side * 0.85 * u) + up * (wave ? 0.75 * u : 0.2 * u) + f * (0.1 * u)
      beam(root, hand, width: 0.07 * u, depth: 0.07 * u, side: f, WinterTone.twig)
      let dir = simd_normalize(hand - root)
      beam(hand - dir * (0.25 * u), hand - dir * (0.05 * u) + up * (0.22 * u), width: 0.05 * u, depth: 0.05 * u,
           side: f, WinterTone.twig)
      beam(hand, hand + dir * (0.18 * u) + up * (0.1 * u), width: 0.05 * u, depth: 0.05 * u, side: f, WinterTone.twig)
    }
    // Hat.
    let crown = c3 + up * (r3 * 0.78)
    if stable(4105, i) < 0.5 {
      mesh.prism(base: crown, r0: r3 * 1.05, r1: r3 * 1.05, height: 0.07 * u, sides: 10, phase: ph, WinterTone.coal,
                 bottomCap: true)
      mesh.prism(base: crown + up * (0.07 * u), r0: r3 * 0.66, r1: r3 * 0.7, height: 0.62 * u, sides: 10, phase: ph,
                 WinterTone.coal * 1.4)
      mesh.prism(base: crown + up * (0.08 * u), r0: r3 * 0.68, r1: r3 * 0.69, height: 0.12 * u, sides: 10, phase: ph,
                 main, topCap: false)
      let holly = crown + up * (0.15 * u) + f * (r3 * 0.68) + s * (r3 * 0.3)
      for side: Float in [-1, 1] {
        mesh.doubleFace([holly, holly + s * (side * 0.2 * u) + up * (0.08 * u), holly + s * (side * 0.12 * u) - up * (0.06 * u)],
                        WinterTone.festive[1])
      }
      winterOrb(holly + f * (0.04 * u), 0.05 * u, sides: 4, WinterTone.festive[0], jitter: 0)
    } else {
      mesh.prism(base: crown - up * (r3 * 0.18), r0: r3 * 0.92, r1: r3 * 0.9, height: 0.16 * u, sides: 10, phase: ph,
                 main * 0.8)
      mesh.prism(base: crown - up * (r3 * 0.18) + up * (0.16 * u), r0: r3 * 0.88, r1: r3 * 0.35, height: r3 * 0.7,
                 sides: 10, phase: ph, main)
      winterOrb(crown + up * (r3 * 0.62), 0.16 * u, sides: 6, WinterTone.snow)
    }
  }

  // MARK: Snowy pines

  /// Pines with snow lying on every tier, a drift at the foot, and now and then a red cardinal.
  mutating func winterPines() {
    for (i, st) in stationsAlong(step: 2.0 * u, jitter: 0.5 * u, kind: 4201).enumerated() {
      winterPine(at: st.p, index: i)
      if mesh.isFull { break }
    }
  }

  mutating func winterPine(at p: Vec3, index i: Int) {
    let up = CastleMesh.up
    let h = u * (2.6 + 2.0 * stable(4202, i))
    let spin = stable(4203, i) * 2 * .pi
    let leaf = main * (0.85 + 0.25 * stable(4204, i))
    let tiers = h > 3.6 * u ? 4 : 3
    winterMound(p, radius: h * 0.28, phase: spin)
    mesh.prism(base: p - up * (0.1 * u), r0: 0.18 * u, r1: 0.14 * u, height: h * 0.25, sides: 5, phase: spin, Tone.wood)
    for t in 0 ..< tiers {
      let f = Float(t) / Float(tiers)
      let y = h * (0.15 + 0.66 * f)
      let R = h * (0.34 - 0.22 * f)
      let th = h * (0.38 - 0.1 * f)
      let ph = spin + Float(t) * 0.45
      mesh.cone(base: p + up * y, radius: R, height: th, sides: 7, phase: ph, leaf * (0.82 + 0.08 * Float(t)),
                jitter: 0.07)
      mesh.cone(base: p + up * (y + th * 0.42), radius: R * 0.64, height: th * 0.58 + 0.03 * u, sides: 7, phase: ph,
                WinterTone.snow, bottomCap: true, jitter: 0.03)
      if t == 1 && stable(4205, i) < 0.3 {
        // A cardinal perched on the rim of the second tier.
        let a = spin + stable(4206, i) * 2 * .pi
        let d = Vec3(cos(a), 0, sin(a))
        let t0 = CastleMesh.right(of: d)
        let b = p + up * (y + 0.2 * u) + d * (R * 0.82)
        let red = SIMD3<Float>(0.86, 0.12, 0.12)
        winterOrb(b, 0.14 * u, sides: 6, phase: a, red)
        winterOrb(b + t0 * (0.12 * u) + up * (0.14 * u), 0.1 * u, sides: 6, phase: a, red * 1.05)
        mesh.cone(base: b + t0 * (0.14 * u) + up * (0.22 * u), radius: 0.04 * u, height: 0.12 * u, sides: 4, red)
        mesh.cylinder(b + t0 * (0.2 * u) + up * (0.14 * u), b + t0 * (0.32 * u) + up * (0.12 * u), r0: 0.035 * u,
                      r1: 0, sides: 4, WinterTone.carrot)
        beam(b - t0 * (0.08 * u), b - t0 * (0.3 * u) + up * (0.06 * u), width: 0.1 * u, depth: 0.03 * u, side: d,
             red * 0.7)
      }
    }
  }

  // MARK: Igloo

  /// Igloos: a dome of ice blocks in the brush colour with a tunnel entrance, and sometimes a penguin.
  mutating func winterIgloos() {
    for (i, st) in stationsAlong(step: 6 * u, jitter: 0.3 * u, kind: 4301).enumerated() {
      winterIgloo(at: st.p, facing: winterFront(st.dir), index: i)
      if mesh.isFull { break }
    }
  }

  mutating func winterIgloo(at p: Vec3, facing f: Vec3, index i: Int) {
    let up = CastleMesh.up
    let s = CastleMesh.right(of: f)
    let R: Float = 1.75 * u
    let courses = 6
    let mortar = main * 0.74
    let face = atan2(simd_dot(f, Vec3(0, 0, 1)), simd_dot(f, Vec3(1, 0, 0)))
    winterMound(p, radius: R * 1.18, phase: face)
    func sph(_ phi: Float, _ th: Float, _ r: Float) -> Vec3 {
      p + Vec3(cos(phi) * cos(th), 0, sin(phi) * cos(th)) * r + up * (sin(th) * r)
    }
    // The mortar dome under the blocks.
    for k in 0 ..< courses {
      let t0 = Float(k) / Float(courses) * .pi / 2, t1 = Float(k + 1) / Float(courses) * .pi / 2
      mesh.prism(base: p + up * (sin(t0) * R), r0: cos(t0) * R, r1: cos(t1) * R, height: (sin(t1) - sin(t0)) * R,
                 sides: 14, phase: face, mortar, topCap: false, jitter: 0)
    }
    // Ice blocks, each course offset half a block.
    let gap: Float = 0.05
    for k in 0 ..< courses - 1 {
      let t0 = Float(k) / Float(courses) * .pi / 2, t1 = Float(k + 1) / Float(courses) * .pi / 2
      let m = max(4, Int(2 * Float.pi * R * cos((t0 + t1) / 2) / (0.95 * u)))
      let dt = (t1 - t0) * gap
      for j in 0 ..< m {
        let p0 = face + (Float(j) + (k % 2 == 0 ? 0 : 0.5)) * 2 * .pi / Float(m)
        let p1 = p0 + 2 * .pi / Float(m)
        let mid = (p0 + p1) / 2
        // The tunnel covers the lowest courses at the front.
        var off = abs(remainder(mid - face, 2 * Float.pi))
        off = min(off, 2 * .pi - off)
        if k < 2 && off < 0.42 { continue }
        let dp = (p1 - p0) * gap
        let tone = main * (0.94 + 0.12 * stable(4302, i * 200 + k * 30 + j))
        let ro = R * 1.045, ri = R * 0.99
        let o = [sph(p0 + dp, t0 + dt, ro), sph(p1 - dp, t0 + dt, ro), sph(p1 - dp, t1 - dt, ro), sph(p0 + dp, t1 - dt, ro)]
        let n = [sph(p0 + dp, t0 + dt, ri), sph(p1 - dp, t0 + dt, ri), sph(p1 - dp, t1 - dt, ri), sph(p0 + dp, t1 - dt, ri)]
        let centre = sph(mid, (t0 + t1) / 2, R)
        strip(o[0], o[1], o[2], o[3], tone, outward: centre - p)
        for e in 0 ..< 4 {
          let a = e, b = (e + 1) % 4
          strip(o[a], n[a], n[b], o[b], tone * 0.88, outward: (o[a] + o[b]) / 2 - centre)
        }
      }
    }
    let capT = Float(courses - 1) / Float(courses) * .pi / 2
    mesh.prism(base: p + up * (sin(capT) * R * 1.02), r0: cos(capT) * R * 1.02, r1: cos(capT) * R * 0.5,
               height: R * 0.07, sides: 9, phase: face, main * 1.05)
    // Tunnel: a half-round vault of blocks with a dark doorway.
    let rt: Float = 0.82 * u
    let t0 = p + f * (R * 0.7), t1 = p + f * (R + 0.95 * u)
    let arc = 6
    func arcPt(_ c: Vec3, _ k: Int, _ r: Float) -> Vec3 {
      let a = Float.pi * Float(k) / Float(arc)
      return c + s * (cos(a) * r) + up * (sin(a) * r)
    }
    for k in 0 ..< arc {
      let mid = (arcPt(t0, k, rt) + arcPt(t0, k + 1, rt)) / 2 - t0
      strip(arcPt(t0, k, rt * 0.97), arcPt(t1, k, rt * 0.97), arcPt(t1, k + 1, rt * 0.97), arcPt(t0, k + 1, rt * 0.97),
            mortar, outward: mid)
      for row in 0 ..< 2 {
        let a = t0 + (t1 - t0) * (Float(row) / 2 + 0.03), b = t0 + (t1 - t0) * (Float(row + 1) / 2 - 0.03)
        let r0 = rt * 1.05
        let tone = main * (0.94 + 0.12 * stable(4303, i * 40 + k * 2 + row))
        let ka = Float(k) + 0.06, kb = Float(k + 1) - 0.06
        func ap(_ c: Vec3, _ kk: Float) -> Vec3 {
          let ang = Float.pi * kk / Float(arc)
          return c + s * (cos(ang) * r0) + up * (sin(ang) * r0)
        }
        strip(ap(a, ka), ap(b, ka), ap(b, kb), ap(a, kb), tone, outward: mid)
        strip(ap(b, ka), ap(b, kb), ap(b, kb) - (ap(b, kb) - b) * 0.06, ap(b, ka) - (ap(b, ka) - b) * 0.06,
              tone * 0.9, outward: f)
      }
      // The face of the arch round the doorway, and the doorway itself.
      strip(arcPt(t1, k, rt * 0.62), arcPt(t1, k + 1, rt * 0.62), arcPt(t1, k + 1, rt * 1.05), arcPt(t1, k, rt * 1.05),
            main * 0.98, outward: f)
      mesh.face([t1 + f * (0.01 * u), arcPt(t1, k, rt * 0.62) + f * (0.01 * u), arcPt(t1, k + 1, rt * 0.62) + f * (0.01 * u)],
                SIMD3(0.10, 0.13, 0.22), outward: f, jitter: 0)
    }
    if stable(4304, i) < 0.65 {
      winterPenguin(at: p + f * (R + 0.9 * u) + s * (1.5 * u), facing: simd_normalize(f - s * 0.5), index: i)
    }
  }

  /// A little penguin standing on `p`.
  mutating func winterPenguin(at p: Vec3, facing f: Vec3, index i: Int) {
    let up = CastleMesh.up
    let s = CastleMesh.right(of: f)
    let black = SIMD3<Float>(0.13, 0.14, 0.18)
    let ph = atan2(f.z, f.x)
    winterOrb(p + up * (0.38 * u), 0.36 * u, sides: 8, phase: ph, black)
    winterOrb(p + up * (0.36 * u) + f * (0.1 * u), 0.29 * u, sides: 8, phase: ph, WinterTone.snow)
    winterOrb(p + up * (0.86 * u), 0.23 * u, sides: 8, phase: ph, black)
    mesh.cylinder(p + up * (0.84 * u) + f * (0.18 * u), p + up * (0.82 * u) + f * (0.38 * u), r0: 0.06 * u, r1: 0,
                  sides: 4, WinterTone.carrot)
    for side: Float in [-1, 1] {
      mesh.block(base: p + up * (0.9 * u) + f * (0.18 * u) + s * (side * 0.09 * u), forward: f, width: 0.06 * u,
                 depth: 0.06 * u, height: 0.06 * u, WinterTone.snow, jitter: 0)
      mesh.block(base: p - up * (0.03 * u) + f * (0.12 * u) + s * (side * 0.12 * u), forward: f, width: 0.13 * u,
                 depth: 0.22 * u, height: 0.06 * u, WinterTone.carrot)
      beam(p + up * (0.62 * u) + s * (side * 0.33 * u), p + up * (0.25 * u) + s * (side * 0.45 * u) + f * (0.05 * u),
           width: 0.06 * u, depth: 0.16 * u, side: f, black * 1.2)
    }
  }

  // MARK: Log cabin

  /// Log cabins: notched logs in the brush colour, a snowy roof with icicles, warm windows, a wreath on the door,
  /// a stone chimney puffing smoke and a stack of firewood.
  mutating func winterCabins() {
    for (i, st) in stationsAlong(step: 8.5 * u, jitter: 0.2 * u, kind: 4401).enumerated() {
      winterCabin(at: st.p, facing: winterFront(st.dir), index: i)
      if mesh.isFull { break }
    }
  }

  mutating func winterCabin(at p: Vec3, facing f: Vec3, index i: Int) {
    let up = CastleMesh.up
    let s = CastleMesh.right(of: f)
    let W: Float = 4.2 * u, D: Float = 3.2 * u
    let lr: Float = 0.18 * u, course: Float = 0.34 * u
    let courses = 6
    let wallH = Float(courses) * course + lr
    mesh.block(base: p - up * (0.1 * u), forward: f, width: W + 1.4 * u, depth: D + 1.4 * u, height: 0.2 * u,
               WinterTone.snowShade, topColor: WinterTone.snow, jitter: 0.02)
    mesh.block(base: p, forward: f, width: W - 0.3 * u, depth: D - 0.3 * u, height: wallH, main * 0.6)
    let endGrain = SIMD3<Float>(0.86, 0.70, 0.50)
    for c in 0 ..< courses {
      for side: Float in [-1, 1] {
        let y = lr + Float(c) * course
        let tone = main * (0.88 + 0.22 * stable(4402, i * 100 + c * 4 + (side > 0 ? 0 : 1)))
        let fy = p + f * (side * D / 2) + up * y
        mesh.cylinder(fy - s * (W / 2 + 0.3 * u), fy + s * (W / 2 + 0.3 * u), r0: lr, r1: lr, sides: 6, tone,
                      capColor: endGrain)
        let sy = p + s * (side * W / 2) + up * (y + course / 2)
        let tone2 = main * (0.88 + 0.22 * stable(4402, i * 100 + c * 4 + (side > 0 ? 2 : 3)))
        mesh.cylinder(sy - f * (D / 2 + 0.3 * u), sy + f * (D / 2 + 0.3 * u), r0: lr, r1: lr, sides: 6, tone2,
                      capColor: endGrain)
      }
    }
    // Roof: the ridge runs across, so the front shows a long slope.
    let eave = p + up * (wallH + 0.1 * u)
    winterSnowRoof(at: eave, along: s, length: W + 0.3 * u, span: D + 0.2 * u, rise: 1.6 * u, SIMD3(0.42, 0.24, 0.18),
                   gable: main * 0.8, overhang: 0.4, kind: 4403)
    // Front: door with a wreath between two glowing windows.
    let front = p + f * (D / 2 + lr)
    mesh.block(base: front - f * (0.05 * u), forward: f, width: 0.95 * u, depth: 0.14 * u, height: 1.65 * u,
               Tone.darkWood, jitter: 0)
    for k in 0 ..< 3 {
      mesh.block(base: front + f * (0.03 * u) + s * ((Float(k) - 1) * 0.3 * u), forward: f, width: 0.04 * u,
                 depth: 0.02 * u, height: 1.6 * u, Tone.darkWood * 0.7, jitter: 0)
    }
    mesh.block(base: front + f * (0.04 * u) + s * (0.3 * u) + up * (0.8 * u), forward: f, width: 0.08 * u,
               depth: 0.06 * u, height: 0.08 * u, Tone.gold, jitter: 0)
    let wc = front + f * (0.06 * u) + up * (1.2 * u)
    for k in 0 ..< 10 {
      let a = 2 * Float.pi * Float(k) / 10
      winterOrb(wc + s * (cos(a) * 0.3 * u) + up * (sin(a) * 0.3 * u), 0.1 * u, sides: 5, phase: a,
                WinterTone.pine * (0.9 + 0.2 * stable(4404, k)), jitter: 0)
      if k % 3 == 1 {
        winterOrb(wc + s * (cos(a) * 0.3 * u) + up * (sin(a) * 0.3 * u) + f * (0.08 * u), 0.04 * u, sides: 4,
                  WinterTone.festive[0], jitter: 0)
      }
    }
    let bow = wc - up * (0.3 * u) + f * (0.1 * u)
    for side: Float in [-1, 1] {
      mesh.doubleFace([bow, bow + s * (side * 0.2 * u) + up * (0.1 * u), bow + s * (side * 0.2 * u) - up * (0.1 * u)],
                      WinterTone.festive[0])
    }
    mesh.block(base: front - up * (0.1 * u) + f * (0.25 * u), forward: f, width: 1.3 * u, depth: 0.5 * u,
               height: 0.22 * u, Tone.stone * 0.8, topColor: WinterTone.snow)
    for side: Float in [-1, 1] {
      let c = front + s * (side * W * 0.29) + up * (1.15 * u)
      mesh.block(base: c - up * (0.4 * u) - f * (0.04 * u), forward: f, width: 0.85 * u, depth: 0.1 * u, height: 0.8 * u,
                 Tone.darkWood * 0.8, jitter: 0)
      mesh.block(base: c - up * (0.33 * u), forward: f, width: 0.7 * u, depth: 0.1 * u, height: 0.66 * u,
                 WinterTone.glow, jitter: 0.03)
      mesh.block(base: c - up * (0.33 * u) + f * (0.04 * u), forward: f, width: 0.05 * u, depth: 0.04 * u,
                 height: 0.66 * u, Tone.darkWood, jitter: 0)
      mesh.block(base: c + f * (0.04 * u) - up * (0.025 * u), forward: f, width: 0.7 * u, depth: 0.04 * u,
                 height: 0.05 * u, Tone.darkWood, jitter: 0)
      mesh.block(base: c - up * (0.46 * u) + f * (0.04 * u), forward: f, width: 1.0 * u, depth: 0.24 * u,
                 height: 0.12 * u, WinterTone.snow, jitter: 0)
    }
    // Side window glowing too.
    let sw = p + s * (-(W / 2 + lr)) + up * (1.2 * u)
    mesh.block(base: sw - up * (0.3 * u), forward: -s, width: 0.7 * u, depth: 0.1 * u, height: 0.6 * u, WinterTone.glow,
               jitter: 0)
    // Chimney on the other gable end, with smoke.
    let ch = p + s * (W / 2 + 0.55 * u)
    let chTop = wallH + 1.6 * u + 0.9 * u
    let rows = Int(chTop / (0.42 * u))
    for k in 0 ..< rows {
      let shade = 0.82 + 0.3 * stable(4405, i * 40 + k)
      mesh.block(base: ch - up * (0.1 * u) + up * (Float(k) * chTop / Float(rows)), forward: f,
                 width: k % 2 == 0 ? 0.85 * u : 0.8 * u, depth: k % 2 == 0 ? 0.95 * u : 1.0 * u,
                 height: chTop / Float(rows), WinterTone.chimney * shade, jitter: 0.02)
    }
    mesh.block(base: ch + up * (chTop - 0.1 * u), forward: f, width: 1.0 * u, depth: 1.1 * u, height: 0.14 * u,
               WinterTone.snow, jitter: 0)
    for k in 0 ..< 4 {
      let t = Float(k)
      let drift = simd_normalize(s + f * (stable(4406, i) - 0.5))
      winterOrb(ch + up * (chTop + 0.45 * u + t * 0.55 * u) + drift * (t * t * 0.12 * u), u * (0.22 + 0.08 * t),
                sides: 6, phase: t, WinterTone.smoke * (1 - 0.03 * t))
    }
    // Firewood stacked by the far gable.
    let wood = p - s * (W / 2 + 0.75 * u) + f * (0.4 * u)
    for row in 0 ..< 3 {
      for k in 0 ..< (3 - row) {
        let c = wood + up * (0.16 * u + Float(row) * 0.27 * u) + f * ((Float(k) - Float(2 - row) / 2) * 0.3 * u)
        mesh.cylinder(c - s * (0.4 * u), c + s * (0.4 * u), r0: 0.14 * u, r1: 0.14 * u, sides: 6, Tone.wood,
                      capColor: endGrain)
      }
    }
    mesh.block(base: wood + up * (0.72 * u) - f * (0.15 * u), forward: f, width: 0.9 * u, depth: 0.5 * u,
               height: 0.1 * u, WinterTone.snow, jitter: 0)
  }

  // MARK: Ice rink

  /// A frozen pond in the loop: ice in the brush colour with skate trails, a bank of snow round the edge and a few
  /// skaters gliding round.
  mutating func winterRink() {
    guard path.groundLength > 2 * u else { return }
    var poly = path.straightened(spacing: 0.5 * u, tolerance: 0.2 * u)
    if poly.count > 3, simd_length(CastlePath.flat(poly[poly.count - 1] - poly[0])) < 1.2 * u { poly.removeLast() }
    guard poly.count >= 3 else { return }
    let up = CastleMesh.up
    let y0 = poly.map(\.y).reduce(0, +) / Float(poly.count)
    poly = poly.map { Vec3($0.x, y0, $0.z) }
    var centre = poly.reduce(.zero, +) / Float(poly.count)
    centre.y = y0
    let meanR = poly.map { simd_length(CastlePath.flat($0 - centre)) }.reduce(0, +) / Float(poly.count)
    guard meanR > 0.6 * u else { return }
    let iy: Float = 0.05 * u
    let n = poly.count
    let scales: [Float] = [1, 0.66, 0.33]
    let tones: [SIMD3<Float>] = [main * 1.06, main * 0.97, main * 1.02]
    for level in 0 ..< scales.count {
      let a = poly.map { centre + ($0 - centre) * scales[level] + up * iy }
      if level + 1 < scales.count {
        let b = poly.map { centre + ($0 - centre) * scales[level + 1] + up * iy }
        for i in 0 ..< n { strip(a[i], a[(i + 1) % n], b[(i + 1) % n], b[i], tones[level], outward: up) }
      } else {
        for i in 0 ..< n { mesh.face([a[i], a[(i + 1) % n], centre + up * iy], tones[level], outward: up, jitter: 0) }
      }
    }
    // Skate trails: pale loops scored into the ice.
    let trail = SIMD3<Float>(0.97, 0.99, 1.0)
    let loops = max(2, min(8, Int(meanR / (1.3 * u))))
    for k in 0 ..< loops {
      let a = stable(4501, k) * 2 * .pi, rr = sqrt(stable(4502, k)) * meanR * 0.6
      let c = centre + Vec3(cos(a), 0, sin(a)) * rr + up * (iy + 0.01 * u)
      let rx = u * (0.8 + 1.4 * stable(4503, k)), rz = rx * (0.5 + 0.4 * stable(4504, k))
      let rot = stable(4505, k) * .pi
      let e1 = Vec3(cos(rot), 0, sin(rot)), e2 = Vec3(-sin(rot), 0, cos(rot))
      let m = 18
      for j in 0 ..< m {
        let t0 = 2 * Float.pi * Float(j) / Float(m), t1 = 2 * Float.pi * Float(j + 1) / Float(m)
        let pa = c + e1 * (cos(t0) * rx) + e2 * (sin(t0) * rz), pb = c + e1 * (cos(t1) * rx) + e2 * (sin(t1) * rz)
        guard Self.contains(poly, (pa + pb) / 2, margin: 0.5 * u) else { continue }
        let side = CastleMesh.right(of: CastleMesh.horizontal(pb - pa)) * (0.025 * u)
        mesh.face([pa - side, pb - side, pb + side, pa + side], trail, outward: up, jitter: 0)
      }
    }
    // Snowbank.
    let edge = CastlePath(poly + [poly[0]]).resampled(spacing: 0.7 * u, smooth: 0)
    for (i, p) in edge.enumerated() where i < edge.count - 1 {
      let out = CastleMesh.horizontal(p - centre)
      let r = u * (0.42 + 0.26 * stable(4510, i))
      winterOrb(p + out * (0.3 * u) + up * (0.1 * u), r, sides: 7, phase: stable(4511, i) * 3,
                stable(4512, i) < 0.3 ? WinterTone.snowShade : WinterTone.snow)
      if mesh.isFull { return }
    }
    // Skaters circling the middle.
    let skaters = max(1, min(4, Int(meanR / (2.4 * u))))
    for k in 0 ..< skaters {
      let a = stable(4520, k) * 2 * .pi + Float(k) * 2 * .pi / Float(skaters)
      let rr = meanR * (0.35 + 0.25 * stable(4521, k))
      let p = centre + Vec3(cos(a), 0, sin(a)) * rr
      guard Self.contains(poly, p, margin: 1.0 * u) else { continue }
      let heading = Vec3(-sin(a), 0, cos(a))
      winterSkater(at: p + up * iy, heading: heading, index: k)
    }
  }

  /// A skater gliding along `heading` on one foot, arms out, in a bright coat.
  mutating func winterSkater(at p: Vec3, heading h: Vec3, index i: Int) {
    let up = CastleMesh.up
    let n = CastleMesh.right(of: h)
    let k = 0.95 * u
    let coat = pick(WinterTone.festive, stable(4530, i))
    let scarf = pick(WinterTone.festive, (stable(4530, i) + 0.34).truncatingRemainder(dividingBy: 1))
    let trousers = SIMD3<Float>(0.20, 0.22, 0.32)
    let hip = p + up * (1.0 * k)
    let feet = [p + n * (0.12 * k) + up * (0.12 * k), p - n * (0.12 * k) - h * (0.6 * k) + up * (0.45 * k)]
    for (j, foot) in feet.enumerated() {
      let side: Float = j == 0 ? 1 : -1
      beam(hip + n * (side * 0.12 * k), foot, width: 0.17 * k, depth: 0.19 * k, side: h, trousers)
      mesh.block(base: foot - up * (0.06 * k), forward: h, width: 0.16 * k, depth: 0.3 * k, height: 0.2 * k,
                 WinterTone.snow * 0.95)
      mesh.block(base: foot - up * (0.13 * k), forward: h, width: 0.04 * k, depth: 0.42 * k, height: 0.08 * k, Tone.steel,
                 jitter: 0)
    }
    let shoulder = hip + up * (0.75 * k) + h * (0.18 * k)
    beam(hip - up * (0.05 * k), shoulder, width: 0.44 * k, depth: 0.34 * k, side: n, coat)
    for side: Float in [-1, 1] {
      let hand = shoulder + n * (side * 0.72 * k) - up * (0.12 * k) - h * (0.05 * k)
      beam(shoulder + n * (side * 0.2 * k) - up * (0.08 * k), hand, width: 0.13 * k, depth: 0.13 * k, side: h, coat * 0.9)
      mesh.block(base: hand - up * (0.06 * k), forward: h, width: 0.12 * k, depth: 0.12 * k, height: 0.12 * k, scarf)
    }
    mesh.prism(base: shoulder - up * (0.04 * k), r0: 0.2 * k, r1: 0.17 * k, height: 0.12 * k, sides: 8, scarf)
    beam(shoulder + up * (0.02 * k) - h * (0.15 * k), shoulder - h * (0.5 * k) - up * (0.08 * k), width: 0.12 * k,
         depth: 0.04 * k, side: n, scarf * 0.9)
    let head = shoulder + up * (0.3 * k)
    winterOrb(head, 0.2 * k, sides: 7, phase: atan2(h.z, h.x), WinterTone.skin)
    mesh.prism(base: head + up * (0.06 * k), r0: 0.21 * k, r1: 0.08 * k, height: 0.24 * k, sides: 7, scarf)
    winterOrb(head + up * (0.32 * k), 0.07 * k, sides: 5, WinterTone.snow, jitter: 0)
  }

  // MARK: Reindeer sled

  /// Sleds in the brush colour heaped with presents, each pulled by a reindeer (the first with a red nose).
  mutating func winterSleds() {
    for (i, st) in stationsAlong(step: 6 * u, jitter: 0, kind: 4601).enumerated() {
      let heading = path.groundLength > 0.3 * u ? st.dir : CastleMesh.right(of: facing)
      winterSled(at: st.p - heading * (1.2 * u), heading: heading, index: i)
      if mesh.isFull { break }
    }
  }

  mutating func winterSled(at p: Vec3, heading h: Vec3, index i: Int) {
    let up = CastleMesh.up
    let n = CastleMesh.right(of: h)
    let brass = Tone.gold * 0.92
    // Runners curling up at the front.
    let profile: [(Float, Float)] = [(-1.1, 0.06), (0.8, 0.06), (1.12, 0.2), (1.3, 0.5), (1.22, 0.82), (1.0, 0.92),
                                     (0.86, 0.8)]
    for side: Float in [-1, 1] {
      let pts = profile.map { p + h * ($0.0 * u) + up * ($0.1 * u) + n * (side * 0.5 * u) }
      for (a, b) in zip(pts, pts.dropFirst()) {
        beam(a, b, width: 0.1 * u, depth: 0.1 * u, side: n, brass)
      }
      for x: Float in [-0.8, 0, 0.7] {
        let foot = p + h * (x * u) + n * (side * 0.5 * u) + up * (0.06 * u)
        beam(foot, foot + up * (0.4 * u), width: 0.08 * u, depth: 0.08 * u, side: h, Tone.darkWood)
      }
    }
    // Body, back rest and gold trim.
    let deck = p + up * (0.42 * u)
    mesh.block(base: deck - h * (0.1 * u), forward: h, width: 1.2 * u, depth: 1.9 * u, height: 0.32 * u, main,
               topColor: main * 0.8)
    mesh.block(base: deck - h * (0.95 * u), forward: h, width: 1.24 * u, depth: 0.2 * u, height: 0.85 * u, main * 1.05)
    mesh.block(base: deck - h * (0.95 * u) + up * (0.85 * u), forward: h, width: 1.3 * u, depth: 0.26 * u,
               height: 0.08 * u, brass)
    for side: Float in [-1, 1] {
      mesh.block(base: deck - h * (0.1 * u) + n * (side * 0.61 * u) + up * (0.12 * u), forward: h, width: 0.03 * u,
                 depth: 1.86 * u, height: 0.07 * u, brass, jitter: 0)
    }
    mesh.hexahedron(bottom: [deck + h * (0.85 * u) - n * (0.6 * u), deck + h * (1.05 * u) - n * (0.6 * u),
                             deck + h * (1.05 * u) + n * (0.6 * u), deck + h * (0.85 * u) + n * (0.6 * u)],
                    top: [deck + h * (0.85 * u) - n * (0.6 * u) + up * (0.32 * u),
                          deck + h * (1.15 * u) - n * (0.6 * u) + up * (0.55 * u),
                          deck + h * (1.15 * u) + n * (0.6 * u) + up * (0.55 * u),
                          deck + h * (0.85 * u) + n * (0.6 * u) + up * (0.32 * u)], main * 0.95)
    // Presents piled on the back.
    let top = deck + up * (0.32 * u)
    let slots: [(Float, Float, Float)] = [(-0.45, -0.28, 0), (-0.45, 0.28, 0), (0.15, -0.25, 0), (0.15, 0.27, 0),
                                          (-0.3, 0, 1)]
    var lift: Float = 0
    for (k, slot) in slots.enumerated() {
      let w = u * (0.42 + 0.16 * stable(4602, i * 8 + k))
      let hh = u * (0.32 + 0.2 * stable(4603, i * 8 + k))
      let col = pick(WinterTone.festive, stable(4604, i * 8 + k))
      var rib = pick(WinterTone.festive, stable(4605, i * 8 + k))
      if simd_length(rib - col) < 0.1 { rib = Tone.gold }
      let yaw = (stable(4606, i * 8 + k) - 0.5) * 0.6
      let f = simd_normalize(h * cos(yaw) + n * sin(yaw))
      if slot.2 > 0 { lift = 0.5 * u }
      winterPresent(at: top + h * (slot.0 * u) + n * (slot.1 * u) + up * (slot.2 > 0 ? lift : 0), forward: f, size: w,
                    height: hh, col, ribbon: rib)
    }
    // Reindeer and harness.
    let deer = p + h * (2.6 * u)
    winterReindeer(at: deer, heading: h, rudolph: i == 0)
    for side: Float in [-1, 1] {
      beam(p + h * (1.1 * u) + up * (0.65 * u) + n * (side * 0.45 * u),
           deer - h * (0.2 * u) + up * (1.15 * u) + n * (side * 0.34 * u), width: 0.06 * u, depth: 0.06 * u, side: up,
           SIMD3(0.55, 0.12, 0.12))
    }
  }

  mutating func winterReindeer(at p: Vec3, heading h: Vec3, rudolph: Bool) {
    let up = CastleMesh.up
    let n = CastleMesh.right(of: h)
    let fur = WinterTone.fur
    let body0 = p - h * (0.6 * u) + up * (1.1 * u), body1 = p + h * (0.55 * u) + up * (1.15 * u)
    mesh.cylinder(body0, body1, r0: 0.34 * u, r1: 0.38 * u, sides: 8, fur)
    mesh.cylinder(body0 - h * (0.12 * u), body0, r0: 0.2 * u, r1: 0.34 * u, sides: 8, fur * 0.95, caps: false)
    mesh.block(base: body0 - h * (0.25 * u) + up * (0.12 * u), forward: h, width: 0.16 * u, depth: 0.14 * u,
               height: 0.2 * u, WinterTone.snow)
    mesh.cylinder(body0 + up * (-0.12 * u), body1 + up * (-0.12 * u), r0: 0.28 * u, r1: 0.3 * u, sides: 8,
                  SIMD3(0.82, 0.70, 0.56), caps: false)
    for x: Float in [-0.45, 0.42] {
      for side: Float in [-1, 1] {
        let hip = p + h * (x * u) + n * (side * 0.19 * u) + up * (0.95 * u)
        let foot = hip - up * (0.85 * u) + h * (x > 0 ? 0.08 * u : -0.05 * u)
        beam(hip, foot, width: 0.13 * u, depth: 0.13 * u, side: h, fur * 0.85)
        mesh.block(base: foot - up * (0.05 * u), forward: h, width: 0.15 * u, depth: 0.18 * u, height: 0.12 * u,
                   SIMD3(0.18, 0.13, 0.1))
      }
    }
    // Neck, collar with bells, head.
    let neck0 = p + h * (0.5 * u) + up * (1.3 * u), neck1 = p + h * (0.85 * u) + up * (1.85 * u)
    mesh.cylinder(neck0, neck1, r0: 0.2 * u, r1: 0.16 * u, sides: 7, fur)
    mesh.cylinder(neck0 + (neck1 - neck0) * 0.15, neck0 + (neck1 - neck0) * 0.35, r0: 0.23 * u, r1: 0.21 * u, sides: 7,
                  SIMD3(0.70, 0.12, 0.12))
    for k in 0 ..< 3 {
      let a = Float(k - 1) * 0.8
      let bell = neck0 + (neck1 - neck0) * 0.25 + h * (cos(a) * 0.23 * u) + n * (sin(a) * 0.23 * u) - up * (0.05 * u)
      winterOrb(bell, 0.07 * u, sides: 5, Tone.gold, jitter: 0)
    }
    let head = neck1 + h * (0.12 * u)
    mesh.box(center: head, right: n, forward: h, half: Vec3(0.16 * u, 0.15 * u, 0.22 * u), fur * 1.05)
    mesh.box(center: head + h * (0.26 * u) - up * (0.05 * u), right: n, forward: h,
             half: Vec3(0.11 * u, 0.1 * u, 0.1 * u), SIMD3(0.70, 0.55, 0.40))
    winterOrb(head + h * (0.38 * u) - up * (0.03 * u), 0.08 * u, sides: 6,
              rudolph ? SIMD3(0.98, 0.12, 0.12) : SIMD3(0.12, 0.08, 0.08), jitter: 0)
    for side: Float in [-1, 1] {
      mesh.block(base: head + n * (side * 0.165 * u) + h * (0.08 * u) + up * (0.02 * u), forward: h, width: 0.02 * u,
                 depth: 0.06 * u, height: 0.06 * u, WinterTone.coal, jitter: 0)
      let ear = head + n * (side * 0.16 * u) + up * (0.1 * u) - h * (0.1 * u)
      beam(ear, ear + n * (side * 0.22 * u) + up * (0.06 * u), width: 0.06 * u, depth: 0.1 * u, side: h, fur * 0.9)
      // Antlers: a beam up and out with two tines.
      let root = head + n * (side * 0.08 * u) + up * (0.15 * u) - h * (0.06 * u)
      let tip = root + up * (0.6 * u) + n * (side * 0.3 * u) - h * (0.18 * u)
      beam(root, tip, width: 0.06 * u, depth: 0.06 * u, side: h, WinterTone.antler)
      for t: Float in [0.45, 0.75] {
        let q = root + (tip - root) * t
        beam(q, q + up * (0.2 * u) + h * (0.14 * u) + n * (side * 0.04 * u), width: 0.05 * u, depth: 0.05 * u, side: n,
             WinterTone.antler)
      }
    }
  }

  // MARK: Candy-cane lamp posts

  /// Candy-cane lamp posts along the street, stripes in the brush colour, each hook carrying a glowing lantern,
  /// with garland and coloured bulbs swagged between them.
  mutating func winterLampPosts() {
    let up = CastleMesh.up
    var posts: [(p: Vec3, dir: Vec3)]
    if path.groundLength > 0.5 * u {
      let pts = path.resampled(spacing: 0.4 * u)
      posts = CastlePath.stations(along: pts, step: 2.6 * u)
      if let last = pts.last, let lp = posts.last, simd_length(CastlePath.flat(last - lp.p)) > 1.3 * u {
        posts.append((last, CastleMesh.horizontal(last - pts[max(0, pts.count - 2)])))
      }
    } else {
      posts = [(path.first, CastleMesh.right(of: facing))]
    }
    let Hp: Float = 3.0 * u
    let garland: Float = 2.25 * u
    for (i, st) in posts.enumerated() {
      let d = st.dir
      winterMound(st.p, radius: 0.45 * u)
      // Striped shaft.
      let bands = 11
      for k in 0 ..< bands {
        let y0 = Hp * Float(k) / Float(bands)
        mesh.prism(base: st.p + up * (y0 - (k == 0 ? 0.1 * u : 0)), r0: 0.12 * u, r1: 0.12 * u,
                   height: Hp / Float(bands) + (k == 0 ? 0.1 * u : 0), sides: 8, phase: Float(k) * 0.3,
                   k % 2 == 0 ? WinterTone.snow : main, topCap: false, jitter: 0)
      }
      // The hook over the top.
      let top = st.p + up * Hp
      let hr: Float = 0.42 * u
      let hc = top + d * hr
      var prev = top
      let segs = 8
      for k in 1 ... segs {
        let a = Float.pi * Float(k) / Float(segs)
        let q = hc - d * (hr * cos(a)) + up * (hr * sin(a))
        mesh.cylinder(prev, q, r0: 0.12 * u, r1: 0.12 * u, sides: 8, k % 2 == 0 ? WinterTone.snow : main,
                      caps: k == segs, jitter: 0)
        prev = q
      }
      mesh.prism(base: top - up * (0.02 * u), r0: 0.12 * u, r1: 0.12 * u, height: 0.04 * u, sides: 8, main)
      // Lantern hanging from the end of the hook.
      let end = hc + d * hr
      beam(end, end - up * (0.3 * u), width: 0.03 * u, depth: 0.03 * u, side: d, Tone.darkSteel)
      let lt = end - up * (0.3 * u)
      mesh.cone(base: lt - up * (0.14 * u), radius: 0.26 * u, height: 0.16 * u, sides: 4, phase: atan2(d.z, d.x) + .pi / 4,
                Tone.darkSteel)
      mesh.block(base: lt - up * (0.56 * u), forward: d, width: 0.28 * u, depth: 0.28 * u, height: 0.42 * u, WinterTone.glow,
                 jitter: 0.02)
      for (a, b) in [(Float(1), Float(1)), (-1, 1), (-1, -1), (1, -1)] {
        let c = lt + d * (a * 0.15 * u) + CastleMesh.right(of: d) * (b * 0.15 * u)
        beam(c - up * (0.58 * u), c - up * (0.13 * u), width: 0.04 * u, depth: 0.04 * u, side: d, Tone.darkSteel)
      }
      mesh.block(base: lt - up * (0.62 * u), forward: d, width: 0.34 * u, depth: 0.34 * u, height: 0.06 * u,
                 Tone.darkSteel)
      // A bow where the garland meets the post.
      let bowC = st.p + up * (garland + 0.08 * u) + CastleMesh.right(of: d) * (0.13 * u)
      for side: Float in [-1, 1] {
        mesh.doubleFace([bowC, bowC + d * (side * 0.22 * u) + up * (0.12 * u), bowC + d * (side * 0.22 * u) - up * (0.08 * u)],
                        WinterTone.festive[0])
      }
      // Garland to the next post.
      guard i + 1 < posts.count else { continue }
      let a = st.p + up * garland, b = posts[i + 1].p + up * garland
      let segN = 9
      var g0 = a
      for k in 1 ... segN {
        let t = Float(k) / Float(segN)
        let g1 = a + (b - a) * t - up * (0.5 * u * 4 * t * (1 - t))
        mesh.cylinder(g0, g1, r0: 0.1 * u, r1: 0.1 * u, sides: 5, phase: Float(k),
                      WinterTone.pine * (0.85 + 0.25 * stable(4701, i * 16 + k)), caps: false)
        if k < segN {
          let bulb = pick(WinterTone.festive, stable(4702, i * 16 + k))
          mesh.cylinder(g1 - up * (0.06 * u), g1 - up * (0.24 * u), r0: 0.07 * u, r1: 0.02 * u, sides: 4,
                        bulb * 1.1, jitter: 0)
        }
        g0 = g1
      }
      if mesh.isFull { return }
    }
  }

  // MARK: Christmas tree

  /// A Christmas tree as tall as the stroke: tiers in the brush colour, gold tinsel spiralling up, baubles and
  /// lights, a star on top and presents underneath.
  mutating func winterTree() {
    guard let (b, H) = upright(minimum: 3.5 * u) else { return }
    let up = CastleMesh.up
    let f = -facing
    let s = CastleMesh.right(of: f)
    let tiers = max(3, min(7, Int(H / (1.3 * u))))
    let y0 = H * 0.1
    let apex = H * 0.92
    let span = apex - y0
    // Skirt, trunk.
    mesh.prism(base: b - up * (0.1 * u), r0: H * 0.3, r1: H * 0.29, height: 0.12 * u, sides: 12,
               SIMD3(0.72, 0.12, 0.14), capColor: SIMD3(0.78, 0.14, 0.16))
    mesh.prism(base: b - up * (0.1 * u) + up * (0.12 * u), r0: H * 0.3 + 0.02 * u, r1: H * 0.3 + 0.02 * u,
               height: 0.03 * u, sides: 12, WinterTone.snow, topCap: false)
    mesh.prism(base: b, r0: max(0.2 * u, H * 0.035), r1: max(0.16 * u, H * 0.028), height: y0 + span * 0.2, sides: 6,
               Tone.wood)
    var rims: [(y: Float, r: Float, h: Float)] = []
    for t in 0 ..< tiers {
      let fr = Float(t) / Float(tiers)
      let base = y0 + span * fr * 0.9
      let R = H * 0.3 * (1 - fr * 0.82)
      let th = span * (1 - fr * 0.9) * 0.55
      let ht = min(th, apex - base)
      mesh.cone(base: b + up * base, radius: R, height: ht, sides: 9, phase: Float(t) * 0.35,
                main * (0.82 + 0.05 * Float(t)), jitter: 0.06)
      rims.append((base, R, ht))
    }
    func envelope(_ y: Float) -> Float {
      var r: Float = 0
      for rim in rims where y >= rim.y && y <= rim.y + rim.h { r = max(r, rim.r * (1 - (y - rim.y) / rim.h)) }
      return r
    }
    // Tinsel spiral.
    let turns: Float = 3.2
    let steps = 64
    var prev: Vec3?
    for k in 0 ... steps {
      let t = Float(k) / Float(steps)
      let y = y0 + span * (0.04 + 0.86 * t)
      let r = envelope(y) + 0.07 * u
      let a = t * turns * 2 * .pi + atan2(f.z, f.x)
      let q = b + up * y + Vec3(cos(a), 0, sin(a)) * r
      if let pr = prev, r > 0.1 * u {
        beam(pr, q, width: 0.08 * u, depth: 0.08 * u, side: up, Tone.gold * (0.9 + 0.15 * stable(4801, k)))
      }
      prev = q
    }
    // Baubles hung from the rims, lights on the slopes.
    for (t, rim) in rims.enumerated() {
      let m = max(3, Int(2 * Float.pi * rim.r / (0.95 * u)))
      for j in 0 ..< m {
        let a = (Float(j) + stable(4802, t * 40 + j) * 0.5) * 2 * .pi / Float(m)
        let d = Vec3(cos(a), 0, sin(a))
        let c = b + up * (rim.y - 0.1 * u) + d * (rim.r * 0.93)
        let r = u * (0.13 + 0.06 * stable(4803, t * 40 + j))
        winterOrb(c - up * r, r, sides: 6, phase: a, pick(WinterTone.festive, stable(4804, t * 40 + j)), jitter: 0.03)
        mesh.prism(base: c - up * (0.02 * u), r0: 0.04 * u, r1: 0.04 * u, height: 0.06 * u, sides: 4, Tone.gold)
        let ly = rim.y + rim.h * 0.42
        let la = a + .pi / Float(m)
        let ld = Vec3(cos(la), 0, sin(la))
        let lr = rim.r * 0.58 + 0.04 * u
        mesh.block(base: b + up * ly + ld * lr, forward: ld, width: 0.09 * u, depth: 0.09 * u, height: 0.12 * u,
                   j % 3 == 0 ? WinterTone.glow : pick(WinterTone.festive, stable(4805, t * 40 + j)) * 1.15, jitter: 0)
      }
      if mesh.isFull { return }
    }
    // A five-pointed star on top, facing the viewer.
    let sc = b + up * (apex + 0.38 * u)
    let pts = (0 ..< 10).map { k -> Vec3 in
      let a = Float(k) * .pi / 5
      let r = k % 2 == 0 ? 0.5 * u : 0.21 * u
      return sc + s * (sin(a) * r) + up * (cos(a) * r)
    }
    let th: Float = 0.07 * u
    for k in 0 ..< 10 {
      let a = pts[k], c = pts[(k + 1) % 10]
      mesh.face([sc + f * th, a + f * th, c + f * th], Tone.gold * 1.05, outward: f, jitter: 0)
      mesh.face([sc - f * th, a - f * th, c - f * th], Tone.gold * 0.95, outward: -f, jitter: 0)
      strip(a + f * th, c + f * th, c - f * th, a - f * th, Tone.gold * 0.8, outward: (a + c) / 2 - sc)
    }
    // Presents under the tree.
    let count = 3 + Int(stable(4806, 0) * 3)
    for k in 0 ..< count {
      let a = atan2(f.z, f.x) + (Float(k) - Float(count - 1) / 2) * 0.75
      let d = Vec3(cos(a), 0, sin(a))
      let w = u * (0.5 + 0.3 * stable(4807, k))
      let col = pick(WinterTone.festive, stable(4808, k))
      var rib = pick(WinterTone.festive, stable(4809, k))
      if simd_length(rib - col) < 0.1 { rib = Tone.gold }
      winterPresent(at: b + d * (H * 0.24 + w * 0.3) + up * (0.02 * u), forward: d, size: w, height: w * 0.8, col,
                    ribbon: rib)
    }
  }
}
