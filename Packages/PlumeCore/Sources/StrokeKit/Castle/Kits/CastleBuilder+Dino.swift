// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// Dinosaur Valley pieces: a T. rex, a long-neck whose neck follows the stroke, triceratops, a pterodactyl flock,
// a smoking volcano, ferns and cycads, a nest with a hatching egg and a fossil dig. The brush colour paints the
// hide (or the rock, leaves, eggs, bones); bellies, horns, claws, lava and sand come from fixed tones. Creatures are
// one smooth tube along a spine (Catmull-Rom through a few control points) with chunky legs and big cartoon eyes.

import simd
import PlumeMath

private enum DinoTone {
  static let cream = SIMD3<Float>(0.96, 0.88, 0.66)
  static let ivory = SIMD3<Float>(0.96, 0.92, 0.80)
  static let mouth = SIMD3<Float>(0.62, 0.20, 0.22)
  static let beak = SIMD3<Float>(0.36, 0.30, 0.27)
  static let lava = SIMD3<Float>(1.0, 0.42, 0.08)
  static let lavaHot = SIMD3<Float>(1.0, 0.80, 0.26)
  static let smoke = SIMD3<Float>(0.74, 0.73, 0.73)
  static let sand = SIMD3<Float>(0.88, 0.76, 0.54)
  static let hay = SIMD3<Float>(0.86, 0.72, 0.42)
  static let moss = SIMD3<Float>(0.36, 0.56, 0.26)
  static let crest = SIMD3<Float>(0.94, 0.40, 0.22)
  static let baby = SIMD3<Float>(0.52, 0.80, 0.38)
  static let flag = SIMD3<Float>(0.98, 0.50, 0.12)
}

/// How a creature's tube is painted: hide, a lighter belly, and a darker back in stripes or spots.
private struct DinoSkin {
  var base: SIMD3<Float>
  var belly: SIMD3<Float>
  var back: SIMD3<Float>
  var stripeEvery = 0
  var spots: Float = 0
  var kind: Int32 = 0
}

private typealias DinoFrame = (c: Vec3, t: Vec3, s: Vec3, v: Vec3, r: Float)

extension CastleBuilder {
  static let dinoBuilders: [String: KitBuild] = [
    "dinoTrex": { $0.dinoTrex() },
    "dinoSauropod": { $0.dinoSauropod() },
    "dinoTriceratops": { $0.dinoTriceratops() },
    "dinoPterodactyl": { $0.dinoPterodactyl() },
    "dinoVolcano": { $0.dinoVolcano() },
    "dinoFerns": { $0.dinoFerns() },
    "dinoNest": { $0.dinoNest() },
    "dinoFossil": { $0.dinoFossil() },
  ]

  // MARK: Shared

  /// Stations along the stroke: `dir` the way it runs (sideways to the viewer for a tap, so creatures show their
  /// profile) and `face` across it, turned towards the viewer.
  func dinoRow(step: Float, jitter: Float, kind: Int32) -> [(p: Vec3, dir: Vec3, face: Vec3)] {
    let tap = path.groundLength <= 0.3 * u
    return stationsAlong(step: step, jitter: jitter, kind: kind).map { st in
      var f = CastleMesh.right(of: st.dir)
      if simd_dot(f, facing) > 0 { f = -f }
      return tap ? (st.p, CastleMesh.right(of: facing), -facing) : (st.p, st.dir, f)
    }
  }

  /// Catmull-Rom through control points (x forward, y up, z right, w radius), `per` samples a span.
  fileprivate static func dinoSpline(_ ctrl: [SIMD4<Float>], per: Int) -> [SIMD4<Float>] {
    guard ctrl.count >= 2 else { return ctrl }
    var out: [SIMD4<Float>] = []
    for i in 0 ..< ctrl.count - 1 {
      let p0 = ctrl[max(i - 1, 0)], p1 = ctrl[i], p2 = ctrl[i + 1], p3 = ctrl[min(i + 2, ctrl.count - 1)]
      for k in 0 ..< per {
        let t = Float(k) / Float(per)
        let t2 = t * t, t3 = t2 * t
        let a = p1 * 2
        let b = (p2 - p0) * t
        // Split into typed steps (same evaluation order) so older compilers type-check it quickly.
        let c1: SIMD4<Float> = p0 * 2 - p1 * 5
        let c2: SIMD4<Float> = c1 + p2 * 4 - p3
        let c: SIMD4<Float> = c2 * t2
        let d1: SIMD4<Float> = p1 * 3 - p0
        let d2: SIMD4<Float> = d1 - p2 * 3 + p3
        let d: SIMD4<Float> = d2 * t3
        let sum: SIMD4<Float> = a + b + c + d
        out.append(sum * 0.5)
      }
    }
    out.append(ctrl[ctrl.count - 1])
    return out
  }

  /// A frame per point of a 3D polyline: tangent, side and back (the side of the ring facing up).
  fileprivate func dinoFrames(_ pts: [Vec3], _ radii: [Float], hint: Vec3) -> [DinoFrame] {
    let up = CastleMesh.up
    var out: [DinoFrame] = []
    var lastS = hint
    for i in pts.indices {
      let span = pts[min(i + 1, pts.count - 1)] - pts[max(i - 1, 0)]
      let t = simd_length(span) > 1e-6 ? simd_normalize(span) : (out.last?.t ?? CastleMesh.horizontal(hint))
      var s = simd_cross(up, t)
      s = simd_length(s) > 1e-3 ? simd_normalize(s) : lastS
      if simd_dot(s, lastS) < 0 && i > 0 { s = -s }
      var v = simd_normalize(simd_cross(t, s))
      if v.y < 0 { v = -v }
      s = simd_normalize(simd_cross(v, t))
      lastS = s
      out.append((pts[i], t, s, v, radii[i]))
    }
    return out
  }

  /// A smooth tube through `fr`, flattened by `squash` top to bottom, painted by `skin`.
  fileprivate mutating func dinoTube(_ fr: [DinoFrame], sides n: Int = 8, squash: Float = 0.9, skin: DinoSkin,
                                     capStart: Bool = true, capEnd: Bool = true) {
    guard fr.count >= 2 else { return }
    func ring(_ f: DinoFrame) -> [Vec3] {
      (0 ..< n).map { k in
        let a = 2 * Float.pi * Float(k) / Float(n) + .pi / 2
        return f.c + f.s * (cos(a) * f.r) + f.v * (sin(a) * f.r * squash)
      }
    }
    var prev = ring(fr[0])
    for i in 1 ..< fr.count {
      let cur = ring(fr[i])
      let axis = (fr[i - 1].c + fr[i].c) / 2
      for k in 0 ..< n {
        let j = (k + 1) % n
        let sn = sin(2 * Float.pi * (Float(k) + 0.5) / Float(n) + .pi / 2)
        var c = skin.base
        if sn < -0.45 {
          c = skin.belly
        } else if sn > 0.3 {
          if skin.stripeEvery > 0 && i % skin.stripeEvery == 0 { c = skin.back }
          if skin.spots > 0 && stable(skin.kind, i * n + k) < skin.spots { c = skin.back }
        }
        c *= 0.95 + 0.1 * stable(skin.kind &+ 1, i * n + k)
        let mid = (prev[k] + prev[j] + cur[j] + cur[k]) / 4
        mesh.face([prev[k], prev[j], cur[j]], c, outward: mid - axis, jitter: 0)
        mesh.face([prev[k], cur[j], cur[k]], c, outward: mid - axis, jitter: 0)
      }
      prev = cur
      if mesh.isFull { return }
    }
    if capStart && fr[0].r > 1e-5 { mesh.face(ring(fr[0]), skin.base * 0.85, outward: -fr[0].t, jitter: 0) }
    if capEnd && fr[fr.count - 1].r > 1e-5 { mesh.face(prev, skin.base * 0.9, outward: fr[fr.count - 1].t, jitter: 0) }
  }

  /// A creature's body: the control points mapped from (forward, up, right) at `p`, `k` per unit.
  fileprivate mutating func dinoBody(_ ctrl: [SIMD4<Float>], at p: Vec3, forward d: Vec3, scale k: Float,
                                     skin: DinoSkin, per: Int = 3, sides: Int = 8, squash: Float = 0.88) {
    let s = CastleMesh.right(of: d)
    let pts = Self.dinoSpline(ctrl, per: per)
    let world = pts.map { p + d * ($0.x * k) + CastleMesh.up * ($0.y * k) + s * ($0.z * k) }
    dinoTube(dinoFrames(world, pts.map { max($0.w, 0.01) * k }, hint: s), sides: sides, squash: squash, skin: skin)
  }

  /// A sphere of latitude rings.
  fileprivate mutating func dinoOrb(center c: Vec3, radius R: Float, sides n: Int = 8, rings k: Int = 5,
                                    _ color: SIMD3<Float>, jitter: Float = 0.04) {
    func point(_ j: Int, _ i: Int) -> Vec3 {
      let lat = -Float.pi / 2 + Float.pi * Float(j) / Float(k)
      let a = 2 * Float.pi * Float(i) / Float(n)
      let r = max(0, cos(lat)) * R
      return c + Vec3(cos(a) * r, sin(lat) * R, sin(a) * r)
    }
    for j in 0 ..< k {
      for i in 0 ..< n {
        var quad = [point(j, i), point(j, i + 1), point(j + 1, i + 1), point(j + 1, i)]
        if j == k - 1 { quad.removeLast() } else if j == 0 { quad = [quad[0], quad[2], quad[3]] }
        let mid = quad.reduce(.zero, +) / Float(quad.count)
        mesh.face(quad, color, outward: mid - c, jitter: jitter)
      }
    }
  }

  /// A big cartoon eye on the side `out` of a head looking along `look`.
  fileprivate mutating func dinoEye(at c: Vec3, out: Vec3, look: Vec3, size r: Float) {
    dinoOrb(center: c, radius: r, sides: 7, rings: 4, Tone.plaster * 1.05, jitter: 0)
    let o = simd_normalize(out)
    let l = simd_normalize(look - o * simd_dot(look, o))
    mesh.box(center: c + o * (r * 0.78) + l * (r * 0.25), right: l, up: CastleMesh.up, forward: o,
             half: Vec3(r * 0.36, r * 0.48, r * 0.3), Tone.window, jitter: 0)
    mesh.box(center: c + o * (r * 0.95) + l * (r * 0.38) + CastleMesh.up * (r * 0.2), right: l, up: CastleMesh.up,
             forward: o, half: Vec3(r * 0.1, r * 0.1, r * 0.08), Tone.plaster * 1.1, jitter: 0)
  }

  // MARK: T. rex

  mutating func dinoTrex() {
    for (i, st) in dinoRow(step: 5 * u, jitter: 0.4 * u, kind: 400).enumerated() {
      trex(at: st.p, heading: st.dir, index: i)
      if mesh.isFull { break }
    }
  }

  /// A chunky T. rex mid-stride: a big head with an open toothy jaw, tiny arms, a tail held out behind.
  mutating func trex(at p: Vec3, heading d: Vec3, index i: Int) {
    let up = CastleMesh.up, s = CastleMesh.right(of: d)
    let k = u * (0.95 + 0.2 * stable(401, i))
    func W(_ x: Float, _ y: Float, _ z: Float = 0) -> Vec3 { p + d * (x * k) + up * (y * k) + s * (z * k) }
    let sway = (stable(402, i) - 0.5) * 1.6
    let belly = main * 0.45 + DinoTone.cream * 0.55
    let skin = DinoSkin(base: main, belly: belly, back: main * 0.62, stripeEvery: 2, kind: 403)
    dinoBody([SIMD4(-3.3, 1.35, sway, 0.04), SIMD4(-2.4, 1.65, sway * 0.6, 0.22), SIMD4(-1.5, 1.95, sway * 0.2, 0.44),
              SIMD4(-0.6, 2.15, 0, 0.68), SIMD4(0.3, 2.3, 0, 0.74), SIMD4(0.95, 2.62, 0, 0.52), SIMD4(1.3, 3.0, 0, 0.42)],
             at: p, forward: d, scale: k, skin: skin)
    // Head: skull, brows, an open jaw with a red mouth and teeth.
    let hc = W(1.75, 3.15)
    mesh.box(center: hc, right: s, forward: d, half: Vec3(0.4 * k, 0.34 * k, 0.64 * k), main, bottomFace: true)
    mesh.box(center: hc + up * (0.36 * k) - d * (0.25 * k), right: s, forward: d, half: Vec3(0.3 * k, 0.06 * k, 0.3 * k),
             main * 0.62, jitter: 0)
    for e: Float in [-1, 1] {
      mesh.box(center: hc + up * (0.3 * k) + s * (e * 0.28 * k) - d * (0.02 * k), right: s, forward: d,
               half: Vec3(0.12 * k, 0.08 * k, 0.18 * k), main * 0.82)
    }
    mesh.box(center: hc - up * (0.38 * k) + d * (0.06 * k), right: s, forward: d, half: Vec3(0.32 * k, 0.06 * k, 0.5 * k),
             DinoTone.mouth, jitter: 0)
    let jf = simd_normalize(d - up * 0.32)
    var ju = simd_normalize(simd_cross(jf, s))
    if ju.y < 0 { ju = -ju }
    let jc = hc - up * (0.5 * k) + d * (0.02 * k)
    mesh.box(center: jc, right: s, up: ju, forward: jf, half: Vec3(0.34 * k, 0.1 * k, 0.56 * k), belly, bottomFace: true)
    for e: Float in [-1, 1] {
      for t in 0 ..< 4 {
        let x = 0.1 + 0.15 * Float(t)
        let a = hc + d * (x * k) + s * (e * 0.3 * k) - up * (0.33 * k)
        mesh.cylinder(a, a - up * (0.15 * k), r0: 0.055 * k, r1: 0, sides: 3, DinoTone.ivory, caps: false)
        let b = jc + jf * ((x - 0.1) * k) + ju * (0.09 * k) + s * (e * 0.27 * k)
        mesh.cylinder(b, b + ju * (0.11 * k), r0: 0.045 * k, r1: 0, sides: 3, DinoTone.ivory, caps: false)
      }
      dinoEye(at: hc + up * (0.12 * k) + s * (e * 0.38 * k) - d * (0.08 * k), out: s * e, look: d, size: 0.13 * k)
      mesh.box(center: hc + d * (0.62 * k) + up * (0.24 * k) + s * (e * 0.15 * k), right: s, forward: d,
               half: Vec3(0.05 * k, 0.03 * k, 0.04 * k), Tone.window, jitter: 0)
    }
    // Tiny arms with two claws each.
    for e: Float in [-1, 1] {
      let a = W(0.65, 2.15, e * 0.5), b = W(0.95, 1.85, e * 0.62), h = W(1.15, 1.98, e * 0.56)
      mesh.cylinder(a, b, r0: 0.13 * k, r1: 0.1 * k, sides: 5, main * 0.92)
      mesh.cylinder(b, h, r0: 0.1 * k, r1: 0.07 * k, sides: 5, main * 0.92)
      for c: Float in [-1, 1] {
        mesh.cylinder(h, h + d * (0.13 * k) - up * (0.1 * k) + s * (c * 0.05 * k), r0: 0.035 * k, r1: 0, sides: 3,
                      DinoTone.ivory, caps: false)
      }
    }
    // Big legs mid-stride with three-toed feet.
    let stride: Float = stable(404, i) < 0.5 ? 0.32 : -0.32
    for e: Float in [-1, 1] {
      let sw = e * stride
      let hip = W(-0.35, 2.0, e * 0.5), knee = W(0.12 + sw, 1.15, e * 0.6)
      let ankle = W(-0.38 + sw, 0.42, e * 0.56), toe = W(0.22 + sw, 0.14, e * 0.56)
      mesh.cylinder(hip, knee, r0: 0.52 * k, r1: 0.3 * k, sides: 7, main * 0.96)
      mesh.cylinder(knee, ankle, r0: 0.28 * k, r1: 0.18 * k, sides: 6, main * 0.9)
      mesh.cylinder(ankle, toe, r0: 0.19 * k, r1: 0.15 * k, sides: 6, main * 0.9)
      for c: Float in [-1, 0, 1] {
        let b = toe + s * (c * 0.1 * k)
        mesh.cylinder(b, b + d * (0.26 * k) + s * (c * 0.07 * k) - up * (0.1 * k), r0: 0.075 * k, r1: 0, sides: 3,
                      DinoTone.ivory, caps: false)
      }
    }
  }

  // MARK: Long neck

  /// A sauropod standing where the stroke starts, its neck following the stroke up to the head at its end.
  mutating func dinoSauropod() {
    let up = CastleMesh.up
    let p = Vec3(path.first.x, path.minY, path.first.z)
    let span = CastlePath.flat(path.last - path.first)
    let d = simd_length(span) > 0.6 * u ? simd_normalize(span) : CastleMesh.right(of: facing)
    let s = CastleMesh.right(of: d)
    let k = u
    func W(_ x: Float, _ y: Float, _ z: Float = 0) -> Vec3 { p + d * (x * k) + up * (y * k) + s * (z * k) }
    let sway = (stable(410, 0) - 0.5) * 2.4
    let skin = DinoSkin(base: main, belly: main * 0.5 + DinoTone.cream * 0.5, back: main * 0.7, spots: 0.22, kind: 411)
    dinoBody([SIMD4(-6.2, 1.2, sway, 0.05), SIMD4(-4.8, 1.75, sway * 0.7, 0.26), SIMD4(-3.2, 2.55, sway * 0.25, 0.68),
              SIMD4(-1.7, 3.0, 0, 1.18), SIMD4(-0.3, 3.15, 0, 1.34), SIMD4(0.9, 3.0, 0, 1.1), SIMD4(1.5, 3.15, 0, 0.72)],
             at: p, forward: d, scale: k, skin: skin, sides: 9, squash: 0.85)
    // The neck: the stroke itself, lifted onto the shoulders.
    let shoulder = W(1.4, 3.3)
    let drawn = spine(spacing: 0.5 * u)
    var drawnLen: Float = 0
    for (a, b) in zip(drawn, drawn.dropFirst()) { drawnLen += simd_distance(a, b) }
    var neck: [Vec3]
    if drawn.count >= 3 && drawnLen > 2.2 * u {
      neck = drawn.map { $0 - path.first + shoulder }
    } else {
      neck = Self.dinoSpline([SIMD4(1.4, 3.3, 0, 0), SIMD4(2.3, 4.4, 0, 0), SIMD4(2.9, 5.6, 0, 0), SIMD4(3.3, 6.5, 0, 0)],
                             per: 3).map { W($0.x, $0.y) }
    }
    neck.insert(W(0.8, 3.05), at: 0)
    var acc: [Float] = [0]
    for (a, b) in zip(neck, neck.dropFirst()) { acc.append(acc[acc.count - 1] + simd_distance(a, b)) }
    let total = max(acc[acc.count - 1], 1e-4)
    let radii = acc.map { a -> Float in
      let t = a / total
      return k * (t < 0.08 ? 0.85 - 1.6 * t : 0.74 * (1 - t) + 0.3 * t)
    }
    let frames = dinoFrames(neck, radii, hint: s)
    dinoTube(frames, sides: 8, squash: 0.92, skin: DinoSkin(base: main, belly: skin.belly, back: main * 0.7, spots: 0.15,
                                                            kind: 412), capStart: false, capEnd: true)
    // A small smiling head at the end.
    let end = frames[frames.count - 1]
    let ft = CastlePath.flat(end.t)
    let hf = simd_length(ft) > 0.25 ? simd_normalize(ft) : d
    let hd = simd_normalize(hf - up * 0.2)
    let hs = CastleMesh.right(of: hf)
    var hu = simd_normalize(simd_cross(hd, hs))
    if hu.y < 0 { hu = -hu }
    let hc = end.c + hd * (0.3 * k) + hu * (0.08 * k)
    mesh.box(center: hc, right: hs, up: hu, forward: hd, half: Vec3(0.32 * k, 0.28 * k, 0.45 * k), main, bottomFace: true)
    mesh.box(center: hc + hd * (0.45 * k) - hu * (0.06 * k), right: hs, up: hu, forward: hd,
             half: Vec3(0.26 * k, 0.2 * k, 0.2 * k), main * 1.04, bottomFace: true)
    for e: Float in [-1, 1] {
      dinoEye(at: hc + hu * (0.14 * k) + hs * (e * 0.3 * k) - hd * (0.05 * k), out: hs * e, look: hd, size: 0.11 * k)
      mesh.box(center: hc + hd * (0.42 * k) - hu * (0.14 * k) + hs * (e * 0.265 * k), right: hs, up: hu, forward: hd,
               half: Vec3(0.012 * k, 0.018 * k, 0.2 * k), Tone.window, jitter: 0)
      mesh.box(center: hc + hd * (0.21 * k) - hu * (0.1 * k) + hs * (e * 0.3 * k), right: hs, up: hu, forward: hd,
               half: Vec3(0.012 * k, 0.05 * k, 0.018 * k), Tone.window, jitter: 0)
      mesh.box(center: hc + hd * (0.65 * k) + hu * (0.1 * k) + hs * (e * 0.1 * k), right: hs, up: hu, forward: hd,
               half: Vec3(0.04 * k, 0.03 * k, 0.03 * k), Tone.window, jitter: 0)
    }
    // Four pillar legs with toenails.
    for (x, z) in [(-1.7, -0.8), (-1.7, 0.8), (0.75, -0.75), (0.75, 0.75)] as [(Float, Float)] {
      let foot = p + d * (x * k) + s * (z * k)
      mesh.prism(base: foot - up * (0.05 * k), r0: 0.5 * k, r1: 0.44 * k, height: 3.0 * k, sides: 8, main * 0.9,
                 topCap: false)
      for c: Float in [-1, 0, 1] {
        mesh.block(base: foot + d * (0.45 * k) + s * (c * 0.22 * k) - up * (0.04 * k), forward: d, width: 0.15 * k,
                   depth: 0.12 * k, height: 0.16 * k, DinoTone.ivory, jitter: 0)
      }
    }
  }

  // MARK: Triceratops

  mutating func dinoTriceratops() {
    for (i, st) in dinoRow(step: 4.4 * u, jitter: 0.5 * u, kind: 420).enumerated() {
      triceratops(at: st.p, heading: st.dir, index: i)
      if mesh.isFull { break }
    }
  }

  /// A stocky triceratops: a frill rimmed with knobs, two long brow horns and a nose horn, a parrot beak.
  mutating func triceratops(at p: Vec3, heading d: Vec3, index i: Int) {
    let up = CastleMesh.up, s = CastleMesh.right(of: d)
    let k = u * (0.9 + 0.25 * stable(421, i))
    func W(_ x: Float, _ y: Float, _ z: Float = 0) -> Vec3 { p + d * (x * k) + up * (y * k) + s * (z * k) }
    let sway = (stable(422, i) - 0.5) * 1.2
    let belly = main * 0.5 + DinoTone.cream * 0.5
    dinoBody([SIMD4(-2.5, 0.9, sway, 0.05), SIMD4(-1.8, 1.1, sway * 0.5, 0.3), SIMD4(-1.0, 1.42, 0, 0.82),
              SIMD4(0.0, 1.56, 0, 0.94), SIMD4(0.8, 1.38, 0, 0.74), SIMD4(1.25, 1.22, 0, 0.5)],
             at: p, forward: d, scale: k, skin: DinoSkin(base: main, belly: belly, back: main * 0.72, stripeEvery: 3, kind: 423),
             sides: 9, squash: 0.85)
    let hc = W(1.65, 1.12)
    mesh.box(center: hc, right: s, forward: d, half: Vec3(0.42 * k, 0.38 * k, 0.5 * k), main, bottomFace: true)
    mesh.cylinder(hc + d * (0.4 * k) - up * (0.1 * k), hc + d * (0.95 * k) - up * (0.32 * k), r0: 0.27 * k, r1: 0.02 * k,
                  sides: 5, DinoTone.beak)
    // The frill: a fan leaning back over the neck.
    let fc = hc - d * (0.3 * k) + up * (0.25 * k)
    let fv = simd_normalize(up * 0.8 - d * 0.6)
    let nrm = simd_normalize(simd_cross(s, fv)) * (simd_dot(simd_cross(s, fv), d) > 0 ? 1 : -1)
    let frill = main * 0.55 + SIMD3<Float>(0.98, 0.62, 0.28) * 0.45
    func fan(_ scale: Float, _ push: Float) -> [Vec3] {
      [fc - fv * (0.2 * k * scale) + nrm * push] + (0 ... 8).map { j in
        let a = -1.45 + 2.9 * Float(j) / 8
        return fc + (s * sin(a) + fv * cos(a)) * (1.08 * k * scale) + nrm * push
      }
    }
    let front = fan(1, 0.04 * k), back = fan(1, -0.04 * k)
    mesh.face(front, frill, outward: nrm, jitter: 0)
    mesh.face(back, main * 0.8, outward: -nrm, jitter: 0)
    mesh.face(fan(0.62, 0.05 * k), main * 0.78, outward: nrm, jitter: 0)
    for j in 1 ..< front.count - 1 {
      let o = (front[j] + front[j + 1]) / 2 - fc
      mesh.face([front[j], front[j + 1], back[j + 1], back[j]], main * 0.75, outward: o, jitter: 0)
    }
    for j in 1 ..< front.count {
      let o = simd_normalize(front[j] - fc - nrm * simd_dot(front[j] - fc, nrm))
      mesh.cylinder(front[j] - nrm * (0.04 * k), front[j] - nrm * (0.04 * k) + o * (0.2 * k), r0: 0.08 * k, r1: 0,
                    sides: 4, DinoTone.ivory, caps: false)
    }
    // Horns and eyes.
    for e: Float in [-1, 1] {
      let root = hc + up * (0.3 * k) + s * (e * 0.2 * k) + d * (0.05 * k)
      mesh.cylinder(root, root + d * (0.85 * k) + up * (0.5 * k) + s * (e * 0.12 * k), r0: 0.11 * k, r1: 0, sides: 5,
                    DinoTone.ivory, caps: false)
      dinoEye(at: hc + up * (0.12 * k) + d * (0.08 * k) + s * (e * 0.42 * k), out: s * e, look: d, size: 0.11 * k)
    }
    let nose = hc + d * (0.45 * k) + up * (0.15 * k)
    mesh.cylinder(nose, nose + d * (0.2 * k) + up * (0.36 * k), r0: 0.09 * k, r1: 0, sides: 5, DinoTone.ivory, caps: false)
    // Four stout legs.
    let stride: Float = stable(424, i) < 0.5 ? 0.18 : -0.18
    for (x, e) in [(-0.95, -1), (-0.95, 1), (0.65, -1), (0.65, 1)] as [(Float, Float)] {
      let sw = stride * e * (x < 0 ? -1 : 1)
      let hip = W(x, 1.05, e * 0.55), foot = W(x + sw, 0.1, e * 0.64)
      mesh.cylinder(hip, foot, r0: 0.34 * k, r1: 0.27 * k, sides: 6, main * 0.9)
      mesh.prism(base: W(x + sw, -0.03, e * 0.64), r0: 0.31 * k, r1: 0.28 * k, height: 0.16 * k, sides: 6, main * 0.78)
    }
  }

  // MARK: Pterodactyls

  /// A flock strung along the stroke in the air, each bird heading the way it was drawn, wings mid-flap.
  mutating func dinoPterodactyl() {
    let pts = spine(spacing: 0.4 * u)
    var total: Float = 0
    for (a, b) in zip(pts, pts.dropFirst()) { total += simd_distance(a, b) }
    var birds: [(p: Vec3, t: Vec3)] = []
    if pts.count < 3 || total < 2 * u {
      birds = [(path.last, CastleMesh.right(of: facing))]
    } else {
      var next = min(1.2 * u, total * 0.5), acc: Float = 0
      for (a, b) in zip(pts, pts.dropFirst()) {
        let seg = simd_distance(a, b)
        guard seg > 1e-6 else { continue }
        while next <= acc + seg {
          birds.append((a + (b - a) * ((next - acc) / seg), (b - a) / seg))
          next += 3.6 * u
        }
        acc += seg
      }
    }
    for (i, b) in birds.enumerated() {
      let side = CastleMesh.right(of: CastleMesh.horizontal(b.t))
      let off = side * ((i % 2 == 0 ? 1 : -1) * (0.4 + 0.8 * stable(430, i)) * u) * (i == 0 ? 0 : 1)
        + CastleMesh.up * ((stable(433, i) - 0.5) * 0.8 * u)
      pterodactyl(at: b.p + off, heading: b.t, index: i)
      if mesh.isFull { break }
    }
  }

  mutating func pterodactyl(at c: Vec3, heading t: Vec3, index i: Int) {
    let up = CastleMesh.up
    let h = CastleMesh.horizontal(t)
    let fwd = simd_normalize(h + up * max(-0.45, min(0.45, t.y)))
    let s = CastleMesh.right(of: h)
    var v = simd_normalize(simd_cross(fwd, s))
    if v.y < 0 { v = -v }
    let k = u * (0.95 + 0.3 * stable(431, i))
    let pts = [c - fwd * (0.8 * k) + v * (0.02 * k), c - fwd * (0.4 * k), c + fwd * (0.05 * k) + v * (0.03 * k),
               c + fwd * (0.42 * k) + v * (0.12 * k), c + fwd * (0.62 * k) + v * (0.22 * k)]
    let radii: [Float] = [0.03, 0.16, 0.21, 0.13, 0.1].map { $0 * k }
    dinoTube(dinoFrames(pts, radii, hint: s), sides: 6, squash: 0.9,
             skin: DinoSkin(base: main, belly: main * 0.5 + DinoTone.cream * 0.5, back: main * 0.75, kind: 434))
    let hc = c + fwd * (0.74 * k) + v * (0.26 * k)
    mesh.box(center: hc, right: s, up: v, forward: fwd, half: Vec3(0.12 * k, 0.13 * k, 0.2 * k), main, bottomFace: true)
    mesh.cylinder(hc + fwd * (0.14 * k) - v * (0.03 * k), hc + fwd * (0.95 * k) - v * (0.1 * k), r0: 0.09 * k, r1: 0,
                  sides: 4, DinoTone.cream * 0.95, caps: false)
    mesh.doubleFace([hc + v * (0.1 * k) + fwd * (0.06 * k), hc - fwd * (0.75 * k) + v * (0.36 * k),
                     hc - fwd * (0.15 * k) + v * (0.02 * k)], DinoTone.crest)
    for e: Float in [-1, 1] {
      dinoEye(at: hc + s * (e * 0.11 * k) + v * (0.04 * k) + fwd * (0.02 * k), out: s * e, look: fwd, size: 0.065 * k)
    }
    let flap = (stable(432, i) - 0.5) * 1.3
    let membrane = main * 0.72 + DinoTone.crest * 0.28
    for e: Float in [-1, 1] {
      let out = s * (e * cos(flap)) + v * sin(flap)
      let sh = c + fwd * (0.18 * k) + s * (e * 0.12 * k) + v * (0.06 * k)
      let elbow = sh + out * (1.15 * k) + fwd * (0.25 * k)
      let tip = sh + out * (2.6 * k) - fwd * (0.45 * k)
      let trail = sh + out * (1.3 * k) - fwd * (0.75 * k)
      let hip = c - fwd * (0.42 * k) + s * (e * 0.08 * k)
      mesh.doubleFace([sh, elbow, trail], membrane)
      mesh.doubleFace([elbow, tip, trail], membrane * 0.94)
      mesh.doubleFace([sh, trail, hip], membrane * 0.9)
      mesh.cylinder(sh, elbow, r0: 0.075 * k, r1: 0.055 * k, sides: 4, main * 0.8)
      mesh.cylinder(elbow, tip, r0: 0.055 * k, r1: 0, sides: 4, main * 0.8, caps: false)
      mesh.cylinder(elbow, elbow + fwd * (0.16 * k) + v * (0.08 * k), r0: 0.03 * k, r1: 0, sides: 3, DinoTone.ivory,
                    caps: false)
      mesh.cylinder(hip, hip - fwd * (0.38 * k) - v * (0.1 * k), r0: 0.045 * k, r1: 0.03 * k, sides: 4, main * 0.8)
    }
  }

  // MARK: Volcano

  /// A volcano as tall as the stroke: a flared rocky cone, a crater of glowing lava, lava running down the side
  /// towards you, puffs of smoke drifting off the top and boulders at its foot.
  mutating func dinoVolcano() {
    guard let (b, H) = upright(minimum: 4 * u) else { return }
    let up = CastleMesh.up
    let R = min(max(H * 0.8, 3 * u), 14 * u)
    let n = 12, rings = 6
    let topR = R * 0.3, topY = H * 0.82
    func radius(_ t: Float) -> Float { topR + (R - topR) * pow(1 - t, 1.7) }
    var grid: [[Vec3]] = []
    for j in 0 ... rings {
      let t = Float(j) / Float(rings)
      let y = j == 0 ? -0.15 * u : topY * t
      grid.append((0 ..< n).map { i in
        let a = 2 * Float.pi * Float(i) / Float(n)
        let jit: Float = j == rings ? 0.03 : 0.08
        let r = radius(t) * (1 + (stable(440, j * n + i) - 0.5) * 2 * jit)
        let dy: Float = (j == 0 || j == rings) ? 0 : (stable(441, j * n + i) - 0.5) * 0.3 * u
        return b + Vec3(cos(a) * r, y + dy, sin(a) * r)
      })
    }
    for j in 0 ..< rings {
      for i in 0 ..< n {
        let i1 = (i + 1) % n
        let q = [grid[j][i], grid[j][i1], grid[j + 1][i1], grid[j + 1][i]]
        let mid = q.reduce(.zero, +) / 4
        var col = main * (0.92 + 0.12 * stable(442, j * n + i))
        if j == 0 { col = main * 0.55 + DinoTone.moss * 0.45 }
        if j == rings - 1 { col = main * 0.68 }
        let out = CastlePath.flat(mid - b) + up * (R * 0.4)
        mesh.face([q[0], q[1], q[2]], col, outward: out, jitter: 0.05)
        mesh.face([q[0], q[2], q[3]], col, outward: out, jitter: 0.05)
      }
    }
    // The crater and its lava pool.
    let rim = grid[rings]
    let pool = (0 ..< n).map { i -> Vec3 in
      let a = 2 * Float.pi * Float(i) / Float(n)
      return b + Vec3(cos(a) * topR * 0.7, topY - 0.45 * u, sin(a) * topR * 0.7)
    }
    for i in 0 ..< n {
      let i1 = (i + 1) % n
      let mid = (rim[i] + rim[i1] + pool[i] + pool[i1]) / 4
      let out = up + CastlePath.flat(b - mid)
      mesh.face([rim[i], rim[i1], pool[i1]], main * 0.45, outward: out, jitter: 0)
      mesh.face([rim[i], pool[i1], pool[i]], main * 0.45, outward: out, jitter: 0)
    }
    mesh.face(pool, DinoTone.lavaHot, outward: up, jitter: 0)
    for k in 0 ..< 3 {
      let a = stable(443, k) * 2 * .pi
      mesh.ball(center: b + up * (topY - 0.4 * u) + Vec3(cos(a), 0, sin(a)) * (topR * 0.35 * stable(444, k)),
                radius: 0.18 * u, sides: 5, DinoTone.lava)
    }
    // Lava flows down the side facing the viewer, along edge midpoints of the cone.
    let view = atan2(-facing.z, -facing.x)
    let flows = 2 + Int(stable(445, 0) * 2.99)
    for f in 0 ..< flows {
      var a = view + (Float(f) - Float(flows - 1) / 2) * 1.1 + (stable(446, f) - 0.5) * 0.4
      a = a.truncatingRemainder(dividingBy: 2 * .pi)
      if a < 0 { a += 2 * .pi }
      let col = Int(a / (2 * .pi) * Float(n)) % n
      let col1 = (col + 1) % n
      let reach = 2 + Int(stable(447, f) * 2.99)
      var prev: (Vec3, Vec3)?
      for j in stride(from: rings, through: rings - reach, by: -1) {
        for half in 0 ..< (j == rings - reach ? 1 : 2) {
          let jj = Float(j) - Float(half) * 0.5
          let j0 = Int(jj.rounded(.down)), j1 = min(rings, j0 + 1), w = jj - Float(j0)
          func at(_ c: Int) -> Vec3 { grid[j0][c] + (grid[j1][c] - grid[j0][c]) * w }
          let e0 = at(col), e1 = at(col1)
          let mid = (e0 + e1) / 2
          let out = CastleMesh.horizontal(mid - b)
          let along = simd_normalize(e1 - e0)
          let drop = Float(rings - j) + Float(half) * 0.5
          let width = u * (0.55 - 0.08 * drop + 0.12 * sin(Float(f) + drop * 2.3))
          let c = mid + out * (0.14 * u) + up * (0.05 * u)
          let l = c - along * max(width, 0.15 * u), r = c + along * max(width, 0.15 * u)
          if let (pl, pr) = prev {
            let o = out + up * 0.7
            let tone = Int(drop * 2) % 2 == 0 ? DinoTone.lava : DinoTone.lavaHot
            mesh.face([pl, pr, r], tone, outward: o, jitter: 0)
            mesh.face([pl, r, l], tone, outward: o, jitter: 0)
          }
          prev = (l, r)
        }
      }
      if let (pl, pr) = prev { mesh.ball(center: (pl + pr) / 2, radius: 0.22 * u, sides: 5, DinoTone.lava) }
    }
    // Smoke puffs drifting off the top, and a couple of lava bombs.
    let da = stable(448, 0) * 2 * .pi
    let drift = Vec3(cos(da), 0, sin(da))
    for m in 0 ..< 5 {
      let fm = Float(m)
      let rr = u * (0.65 + 0.3 * fm) * min(1.6, max(0.8, H / (7 * u)))
      let c = b + up * (topY + 0.5 * u + fm * 1.05 * u + rr * 0.5) + drift * (fm * fm * 0.2 * u)
      dinoOrb(center: c, radius: rr, sides: 7, rings: 4, DinoTone.smoke * (1 + 0.04 * fm), jitter: 0.06)
    }
    for k in 0 ..< 2 {
      let a = stable(449, k) * 2 * .pi
      mesh.ball(center: b + up * (topY + 1.2 * u + 0.8 * u * Float(k)) + Vec3(cos(a), 0, sin(a)) * (topR * 1.1),
                radius: 0.2 * u, sides: 5, DinoTone.lava)
    }
    for k in 0 ..< 6 {
      let a = stable(450, k) * 2 * .pi
      let p = b + Vec3(cos(a), 0, sin(a)) * (R * (1.02 + 0.1 * stable(451, k)))
      mesh.ball(center: p + up * (0.15 * u), radius: u * (0.3 + 0.3 * stable(452, k)), sides: 5, phase: a, Tone.rock)
    }
  }

  // MARK: Ferns

  /// One leafy frond from `root` arching along `dir`: a rib with sawtooth leaflets either side.
  fileprivate mutating func dinoFrond(root: Vec3, dir: Vec3, length L: Float, lift: Float, droop: Float, width w: Float,
                                      _ color: SIMD3<Float>, segments m: Int = 5) {
    let up = CastleMesh.up
    let s = CastleMesh.right(of: dir)
    func pt(_ t: Float) -> Vec3 { root + dir * (L * t) + up * (L * (lift * t - droop * t * t)) }
    for q in 0 ..< m {
      let t0 = Float(q) / Float(m), t1 = Float(q + 1) / Float(m)
      let a = pt(t0), b = pt(t1)
      let width = w * (1 - 0.75 * t0)
      for side: Float in [-1, 1] {
        let tip = (a + b) / 2 + s * (side * width) + dir * (L * 0.05) - up * (L * 0.03)
        mesh.doubleFace([a, b, tip], color * (side > 0 ? 1 : 0.88) * (1 - 0.05 * Float(q)))
      }
    }
  }

  mutating func dinoFerns() {
    for (i, st) in stationsAlong(step: 1.8 * u, jitter: 0.5 * u, kind: 460).enumerated() {
      let r = stable(461, i)
      if r < 0.45 { fern(at: st.p, index: i) } else if r < 0.8 { cycad(at: st.p, index: i) } else { horsetail(at: st.p, index: i) }
      if mesh.isFull { break }
    }
  }

  mutating func fern(at p: Vec3, index i: Int) {
    let up = CastleMesh.up
    let spin = stable(462, i) * 2 * .pi
    let leaf = main * (0.9 + 0.2 * stable(463, i))
    let n = 8
    for f in 0 ..< n {
      let a = spin + 2 * Float.pi * Float(f) / Float(n)
      let L = u * (1.3 + 0.5 * stable(464, i * n + f))
      dinoFrond(root: p + up * (0.1 * u), dir: Vec3(cos(a), 0, sin(a)), length: L, lift: 1.5 + 0.4 * stable(465, i * n + f),
                droop: 1.2, width: 0.3 * u, leaf)
    }
    mesh.cone(base: p - up * (0.05 * u), radius: 0.3 * u, height: 0.45 * u, sides: 6, phase: spin, leaf * 0.7)
  }

  mutating func cycad(at p: Vec3, index i: Int) {
    let up = CastleMesh.up
    let spin = stable(466, i) * 2 * .pi
    let h = u * (0.9 + 0.8 * stable(467, i))
    let layers = max(3, Int(h / (0.24 * u)))
    for l in 0 ..< layers {
      let f = Float(l) / Float(layers)
      let r0 = u * (0.36 - 0.08 * f), r1 = u * (0.36 - 0.08 * (f + 1 / Float(layers)))
      mesh.prism(base: p + up * (h * f - 0.05 * u), r0: r0 * 0.88, r1: r1 * 1.1, height: h / Float(layers), sides: 7,
                 phase: spin + Float(l) * 0.45, l % 2 == 0 ? Tone.wood : Tone.darkWood * 1.2, topCap: l == layers - 1)
    }
    let top = p + up * (h - 0.05 * u)
    let leaf = main * (0.85 + 0.2 * stable(468, i))
    let n = 10
    for f in 0 ..< n {
      let a = spin + 2 * Float.pi * Float(f) / Float(n)
      dinoFrond(root: top, dir: Vec3(cos(a), 0, sin(a)), length: u * (1.6 + 0.4 * stable(469, i * n + f)),
                lift: 1.1 + 0.3 * stable(470, i * n + f), droop: 0.75, width: 0.22 * u, leaf * (f % 2 == 0 ? 1 : 0.9),
                segments: 6)
    }
    mesh.prism(base: top, r0: 0.2 * u, r1: 0.16 * u, height: 0.3 * u, sides: 6, phase: spin, SIMD3(0.92, 0.62, 0.25))
    mesh.cone(base: top + up * (0.3 * u), radius: 0.16 * u, height: 0.22 * u, sides: 6, phase: spin, SIMD3(0.92, 0.62, 0.25))
  }

  mutating func horsetail(at p: Vec3, index i: Int) {
    let up = CastleMesh.up
    let stems = 3 + Int(stable(471, i) * 2.99)
    for k in 0 ..< stems {
      let a = stable(472, i * 8 + k) * 2 * .pi, rr = stable(473, i * 8 + k) * 0.45 * u
      let base = p + Vec3(cos(a), 0, sin(a)) * rr
      let h = u * (1.3 + 1.1 * stable(474, i * 8 + k))
      let segs = max(3, Int(h / (0.35 * u)))
      let seg = h / Float(segs)
      for q in 0 ..< segs {
        let y = Float(q) * seg
        mesh.prism(base: base + up * (y - 0.05 * u), r0: 0.08 * u, r1: 0.07 * u, height: seg, sides: 5, main, topCap: false)
        mesh.prism(base: base + up * (y + seg - 0.06 * u), r0: 0.1 * u, r1: 0.1 * u, height: 0.05 * u, sides: 5,
                   Tone.darkWood, bottomCap: true)
        if q > 0 && q < segs - 1 {
          for w in 0 ..< 4 {
            let wa = a + Float(w) * .pi / 2 + Float(q) * 0.4
            let wd = Vec3(cos(wa), 0, sin(wa))
            let root = base + up * (y + seg - 0.04 * u)
            mesh.cylinder(root, root + wd * (0.32 * u) - up * (0.12 * u), r0: 0.025 * u, r1: 0, sides: 3, main * 0.85,
                          caps: false)
          }
        }
      }
      mesh.cone(base: base + up * (h - 0.05 * u), radius: 0.1 * u, height: 0.26 * u, sides: 5, Tone.wood)
    }
  }

  // MARK: Nest

  mutating func dinoNest() {
    for (i, st) in dinoRow(step: 3.8 * u, jitter: 0.3 * u, kind: 480).enumerated() {
      nest(at: st.p, facing: st.face, index: i)
      if mesh.isFull { break }
    }
  }

  /// A spotted egg standing on `p`; an open one stops just past its waist with a jagged rim. Returns the top (or
  /// the middle of the opening).
  @discardableResult
  fileprivate mutating func dinoEgg(at p: Vec3, height eh: Float, radius er: Float, _ color: SIMD3<Float>,
                                    spot: SIMD3<Float>, kind: Int32, open: Bool = false) -> Vec3 {
    let up = CastleMesh.up
    let n = 9, k = 7
    func ring(_ th: Float) -> (y: Float, r: Float) {
      let y = eh * (1 - cos(th)) / 2
      return (y, max(0, er * sin(th) * (1 - 0.22 * y / eh)))
    }
    let last = open ? 4 : k
    let ph = stable(kind, 0) * 2
    for j in 0 ..< last {
      let a = ring(Float.pi * max(Float(j), 0.3) / Float(k)), b = ring(Float.pi * Float(j + 1) / Float(k))
      mesh.prism(base: p + up * a.y, r0: a.r, r1: b.r, height: b.y - a.y, sides: n, phase: ph, color * (1 - 0.02 * Float(j % 2)),
                 topCap: false, bottomCap: j == 0, jitter: 0.02)
    }
    for s in 0 ..< 5 {
      let th = Float.pi * (0.3 + 0.35 * stable(kind &+ 1, s))
      let (y, r) = ring(th)
      let a = stable(kind &+ 2, s) * 2 * .pi
      mesh.ball(center: p + up * y + Vec3(cos(a), 0, sin(a)) * (r * 0.93), radius: er * (0.14 + 0.1 * stable(kind &+ 3, s)),
                sides: 4, phase: a, spot)
    }
    guard open else { return p + up * eh }
    let (y, r) = ring(Float.pi * Float(last) / Float(k))
    let rim = CastleMesh.ring(p + up * y, r, n, ph)
    for s in 0 ..< n {
      let t = (s + 1) % n
      let tip = (rim[s] + rim[t]) / 2 + up * (er * (0.25 + 0.25 * stable(kind &+ 4, s)))
      mesh.doubleFace([rim[s], rim[t], tip], color * 1.02)
    }
    mesh.face(CastleMesh.ring(p + up * (y - 0.05 * er), r * 0.95, n, ph), Tone.darkWood * 0.6, outward: up, jitter: 0)
    return p + up * y
  }

  /// A twig nest of spotted eggs in the brush colour, one hatching with a baby peeking out at you.
  mutating func nest(at p: Vec3, facing f: Vec3, index i: Int) {
    let up = CastleMesh.up
    let R: Float = 1.15 * u
    mesh.prism(base: p - up * (0.1 * u), r0: R * 1.32, r1: R * 1.12, height: 0.4 * u, sides: 12, DinoTone.hay * 0.8,
               capColor: DinoTone.hay * 0.68)
    let woods: [SIMD3<Float>] = [Tone.wood, Tone.darkWood * 1.15, Tone.wood * 1.2, DinoTone.hay * 0.75]
    for layer in 0 ..< 3 {
      for t in 0 ..< 13 {
        let idx = layer * 16 + t
        let a = 2 * Float.pi * (Float(t) + 0.5 * Float(layer)) / 13 + stable(481, idx) * 0.2
        let rr = R * (1.12 - 0.04 * Float(layer))
        let c = p + Vec3(cos(a), 0, sin(a)) * rr + up * (0.28 * u + Float(layer) * 0.15 * u)
        let tang = Vec3(-sin(a), 0, cos(a))
        let tilt = up * ((stable(482, idx) - 0.5) * 0.3 * u) + Vec3(cos(a), 0, sin(a)) * ((stable(483, idx) - 0.5) * 0.25 * u)
        let half = u * (0.45 + 0.2 * stable(484, idx))
        beam(c - tang * half - tilt, c + tang * half + tilt, width: 0.1 * u, depth: 0.1 * u, side: up,
             pick(woods, stable(485, idx)))
      }
    }
    let count = 3 + Int(stable(486, i) * 2.99)
    let hatch = stable(487, i) < 0.85
    let fa = atan2(f.z, f.x)
    for e in 0 ..< count {
      let a = fa + 2 * Float.pi * Float(e) / Float(count) + 0.3
      let ep = p + Vec3(cos(a), 0, sin(a)) * (count == 3 ? 0.45 * u : 0.55 * u) + up * (0.24 * u)
      let open = hatch && e == 0
      let spot = stable(488, i) < 0.5 ? main * 0.55 : SIMD3<Float>(0.45, 0.62, 0.72)
      let top = dinoEgg(at: ep, height: 0.95 * u, radius: 0.36 * u, main * (0.97 + 0.06 * stable(489, i * 8 + e)),
                        spot: spot, kind: 490 + Int32(i * 8 + e) * 5, open: open)
      if open {
        // The baby: a neck, a big-eyed head looking at you, a bit of shell on its head.
        let s = CastleMesh.right(of: f)
        mesh.prism(base: top - up * (0.25 * u), r0: 0.16 * u, r1: 0.14 * u, height: 0.55 * u, sides: 7, DinoTone.baby)
        let hc = top + up * (0.48 * u) + f * (0.06 * u)
        mesh.box(center: hc, right: s, forward: f, half: Vec3(0.21 * u, 0.18 * u, 0.22 * u), DinoTone.baby, bottomFace: true)
        mesh.box(center: hc + f * (0.2 * u) - up * (0.06 * u), right: s, forward: f, half: Vec3(0.15 * u, 0.1 * u, 0.08 * u),
                 DinoTone.baby * 1.05)
        for side: Float in [-1, 1] {
          dinoEye(at: hc + up * (0.08 * u) + s * (side * 0.12 * u) + f * (0.16 * u), out: f, look: up, size: 0.085 * u)
          mesh.box(center: hc + f * (0.285 * u) - up * (0.1 * u) + s * (side * 0.06 * u), right: s, forward: f,
                   half: Vec3(0.05 * u, 0.012 * u, 0.01 * u), Tone.window, jitter: 0)
        }
        let capC = hc + up * (0.18 * u) - s * (0.04 * u)
        mesh.prism(base: capC, r0: 0.27 * u, r1: 0.18 * u, height: 0.1 * u, sides: 9, main, bottomCap: true)
        mesh.cone(base: capC + up * (0.1 * u), radius: 0.18 * u, height: 0.14 * u, sides: 9, main, bottomCap: false)
      }
    }
    if hatch {
      // A shell shard on the straw.
      let a = fa + 2.4
      let sp = p + Vec3(cos(a), 0, sin(a)) * (R * 0.55) + up * (0.31 * u)
      mesh.prism(base: sp, r0: 0.18 * u, r1: 0.12 * u, height: 0.08 * u, sides: 5, phase: a, main * 0.98, bottomCap: true)
    }
  }

  // MARK: Fossil dig

  /// A dinosaur skeleton laid out along the stroke from tail to skull in a sandy dig pit, with roped pegs, a
  /// shovel and a bucket. Bones in the brush colour.
  mutating func dinoFossil() {
    let up = CastleMesh.up
    let pts = path.resampled(spacing: 0.35 * u, smooth: 2)
    guard pts.count >= 4 else { return }
    var cum: [Float] = [0]
    for (a, b) in zip(pts, pts.dropFirst()) { cum.append(cum[cum.count - 1] + simd_length(CastlePath.flat(b - a))) }
    let L = cum[cum.count - 1]
    guard L > 2 * u else { return }
    let n = pts.count
    func dirAt(_ i: Int) -> Vec3 { CastleMesh.horizontal(pts[min(i + 1, n - 1)] - pts[max(i - 1, 0)]) }
    let bone = main
    let topY: Float = 0.12 * u
    // The pit: a sandy ribbon under the whole skeleton, a little longer at both ends.
    let hw: Float = 1.75 * u
    var rib: [(Vec3, Vec3)] = [(pts[0] - dirAt(0) * (1.1 * u), dirAt(0))]
    for i in 0 ..< n { rib.append((pts[i], dirAt(i))) }
    rib.append((pts[n - 1] + dirAt(n - 1) * (1.6 * u), dirAt(n - 1)))
    func edge(_ q: Int, _ side: Float, _ y: Float) -> Vec3 {
      rib[q].0 + CastleMesh.right(of: rib[q].1) * (side * hw) + up * y
    }
    for q in 0 ..< rib.count - 1 {
      let tone = DinoTone.sand * (0.97 + 0.05 * stable(500, q))
      mesh.face([edge(q, -1, topY), edge(q + 1, -1, topY), edge(q + 1, 1, topY), edge(q, 1, topY)], tone, outward: up,
                jitter: 0)
      for side: Float in [-1, 1] {
        mesh.face([edge(q, side, topY), edge(q + 1, side, topY), edge(q + 1, side, -0.1 * u), edge(q, side, -0.1 * u)],
                  DinoTone.sand * 0.78, outward: CastleMesh.right(of: rib[q].1) * side, jitter: 0.03)
      }
    }
    for (q, sign) in [(0, Float(-1)), (rib.count - 1, Float(1))] {
      mesh.face([edge(q, -1, topY), edge(q, 1, topY), edge(q, 1, -0.1 * u), edge(q, -1, -0.1 * u)], DinoTone.sand * 0.75,
                outward: rib[q].1 * sign, jitter: 0)
    }
    // Pegs with orange flags and a rope along both sides.
    let pegEvery = max(1, Int((2.6 * u) / (0.35 * u)))
    var pegQ = Array(stride(from: 0, to: rib.count, by: pegEvery))
    if pegQ.last != rib.count - 1 { pegQ.append(rib.count - 1) }
    for side: Float in [-1, 1] {
      var prev: Vec3?
      for q in pegQ {
        let foot = rib[q].0 + CastleMesh.right(of: rib[q].1) * (side * (hw + 0.15 * u))
        beam(foot - up * (0.1 * u), foot + up * (0.75 * u), width: 0.08 * u, depth: 0.08 * u, side: rib[q].1, Tone.wood)
        let top = foot + up * (0.62 * u)
        if let p = prev { beam(p, top, width: 0.03 * u, depth: 0.03 * u, side: up, Tone.plaster) }
        prev = top
        if q == pegQ.first || q == pegQ.last {
          mesh.doubleFace([foot + up * (0.75 * u), foot + up * (0.5 * u), foot + up * (0.62 * u) + rib[q].1 * (0.4 * u)],
                          DinoTone.flag)
        }
      }
    }
    // The spine: vertebrae from the tail to the neck, with spines on top through the back.
    func profile(_ t: Float) -> Float {
      func ss(_ x: Float) -> Float { let c = max(0, min(1, x)); return c * c * (3 - 2 * c) }
      if t < 0.55 { return 0.2 + 0.8 * ss(t / 0.55) }
      if t < 0.78 { return 1 }
      return 1 - 0.4 * ss((t - 0.78) / 0.22)
    }
    let spineEnd = L - 0.5 * u
    for i in 0 ..< n where cum[i] <= spineEnd {
      let t = cum[i] / L
      let pr = profile(t)
      let vb = u * (0.1 + 0.2 * pr)
      let d = dirAt(i)
      let p = pts[i] + up * topY
      mesh.block(base: p - up * (0.03 * u), forward: d, width: vb * 1.7, depth: min(vb * 1.1, 0.26 * u), height: vb * 1.05,
                 bone * (0.95 + 0.08 * stable(501, i)))
      if t > 0.12 && t < 0.86 {
        mesh.block(base: p + up * (vb * 1.0), forward: d, width: vb * 0.35, depth: vb * 0.5, height: vb * (0.6 + 0.8 * pr),
                   bone * 0.92)
      }
      // Ribs: arched pairs over the chest.
      if t > 0.38 && t < 0.74 && i % 2 == 0 {
        let rl = u * (0.55 + 0.8 * sin(Float.pi * (t - 0.38) / 0.36))
        let s = CastleMesh.right(of: d)
        for side: Float in [-1, 1] {
          var prev = p + up * (vb * 0.5)
          for m in 1 ... 4 {
            let th = Float.pi / 2 * Float(m) / 4
            let q = p + up * (vb * 0.5 + rl * 0.42 * sin(th * 2)) + s * (side * (vb * 0.6 + rl * sin(th)))
              - d * (rl * 0.35 * (1 - cos(th)))
            beam(prev, q, width: 0.09 * u, depth: 0.08 * u, side: up, bone * 0.97)
            prev = q
          }
        }
      }
    }
    // Legs splayed flat: hind (bigger) and fore.
    for (tx, scale) in [(Float(0.36), Float(1.0)), (Float(0.74), Float(0.72))] {
      let i = cum.firstIndex { $0 >= tx * L } ?? n / 2
      let p = pts[i] + up * (topY + 0.1 * u)
      let d = dirAt(i), s = CastleMesh.right(of: d)
      for side: Float in [-1, 1] {
        let hip = p + s * (side * 0.3 * u)
        let knee = hip + (s * (side * 1.15) - d * 0.3) * (u * scale)
        let foot = knee + (s * (side * 0.35) - d * 0.85) * (u * scale)
        beam(hip, knee, width: 0.18 * u * scale, depth: 0.16 * u * scale, side: up, bone)
        beam(knee, foot, width: 0.13 * u * scale, depth: 0.12 * u * scale, side: up, bone * 0.95)
        for c in [hip, knee] { mesh.ball(center: c, radius: 0.15 * u * scale, sides: 5, bone * 1.03) }
        for c: Float in [-1, 0, 1] {
          beam(foot, foot + (s * (side * 0.25 + c * 0.2) - d * 0.35) * (u * scale), width: 0.06 * u, depth: 0.06 * u,
               side: up, bone * 0.93)
        }
      }
    }
    // The skull at the end of the stroke: sockets, a jaw, teeth.
    let de = dirAt(n - 1), se = CastleMesh.right(of: de)
    let sc = pts[n - 1] + de * (0.25 * u) + up * (topY + 0.36 * u)
    mesh.box(center: sc, right: se, forward: de, half: Vec3(0.44 * u, 0.3 * u, 0.72 * u), bone, bottomFace: true)
    mesh.box(center: sc - up * (0.34 * u) + de * (0.05 * u), right: se, forward: de, half: Vec3(0.38 * u, 0.08 * u, 0.66 * u),
             bone * 0.9, bottomFace: true)
    for e: Float in [-1, 1] {
      mesh.box(center: sc + up * (0.12 * u) - de * (0.2 * u) + se * (e * 0.38 * u), right: se, forward: de,
               half: Vec3(0.1 * u, 0.13 * u, 0.17 * u), Tone.window, jitter: 0)
      mesh.box(center: sc + up * (0.02 * u) + de * (0.32 * u) + se * (e * 0.4 * u), right: se, forward: de,
               half: Vec3(0.07 * u, 0.08 * u, 0.12 * u), Tone.window, jitter: 0)
      for t in 0 ..< 5 {
        let a = sc + de * ((0.6 - 0.22 * Float(t)) * u) + se * (e * 0.38 * u) - up * (0.28 * u)
        mesh.cylinder(a, a - up * (0.13 * u), r0: 0.045 * u, r1: 0, sides: 3, DinoTone.ivory, caps: false)
      }
    }
    // A shovel stuck in the sand and a red bucket beside the tail.
    let s0 = CastleMesh.right(of: rib[0].1)
    let sp = rib[0].0 + s0 * (hw * 0.62) + up * topY
    let lean = simd_normalize(up + s0 * 0.35 + rib[0].1 * 0.2)
    beam(sp, sp + lean * (1.6 * u), width: 0.07 * u, depth: 0.07 * u, side: s0, Tone.wood)
    beam(sp + lean * (1.6 * u) - s0 * (0.18 * u), sp + lean * (1.6 * u) + s0 * (0.18 * u), width: 0.07 * u, depth: 0.07 * u,
         side: up, Tone.darkWood)
    let bladeR = CastleMesh.right(of: rib[0].1)
    mesh.doubleFace([sp - bladeR * (0.2 * u), sp + bladeR * (0.2 * u), sp + bladeR * (0.18 * u) - lean * (0.45 * u),
                     sp - bladeR * (0.18 * u) - lean * (0.45 * u)].map { $0 + rib[0].1 * (0.01 * u) }, Tone.steel)
    let bp = rib[0].0 - s0 * (hw * 0.6) + up * topY
    mesh.prism(base: bp, r0: 0.26 * u, r1: 0.32 * u, height: 0.45 * u, sides: 8, SIMD3(0.88, 0.24, 0.2), capColor: DinoTone.sand)
  }
}
