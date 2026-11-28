// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// Space Station pieces: a rocket on its launch pad, habitat domes linked by tubes, solar panels, a radar dish, a
// six-wheeled moon rover, astronauts, cratered moon ground and a flying saucer. The brush colour paints the main
// surface (hull, domes, suits, cells, regolith); trim comes from a fixed palette of white panels, steel, hazard
// yellow and rocket red so any colour still reads as a space base.

import simd
import PlumeMath

private enum SpaceTone {
  static let concrete = SIMD3<Float>(0.66, 0.66, 0.69)
  static let hazard = SIMD3<Float>(0.98, 0.78, 0.14)
  static let red = SIMD3<Float>(0.90, 0.24, 0.18)
  static let gantry = SIMD3<Float>(0.88, 0.40, 0.18)
  static let glass = SIMD3<Float>(0.30, 0.62, 0.88)
  static let panel = SIMD3<Float>(0.93, 0.94, 0.96)
  static let rubber = SIMD3<Float>(0.20, 0.20, 0.23)
  static let cell = SIMD3<Float>(0.14, 0.24, 0.52)
  static let visor = SIMD3<Float>(0.98, 0.74, 0.26)
  static let beam = SIMD3<Float>(0.99, 0.96, 0.62)
  static let alien = SIMD3<Float>(0.48, 0.86, 0.34)
  static let lights: [SIMD3<Float>] = [SIMD3(1.0, 0.86, 0.25), SIMD3(0.98, 0.38, 0.72), SIMD3(0.35, 0.95, 0.62)]
}

extension CastleBuilder {
  static let spaceBuilders: [String: KitBuild] = [
    "spaceRocket": { $0.spaceRocket() },
    "spaceHabitat": { $0.spaceHabitat() },
    "spaceSolar": { $0.spaceSolar() },
    "spaceDish": { $0.spaceDish() },
    "spaceRover": { $0.spaceRover() },
    "spaceAstronauts": { $0.spaceAstronauts() },
    "spaceGround": { $0.spaceGround() },
    "spaceUFO": { $0.spaceUFO() },
  ]

  // MARK: Shared

  /// Stations along the stroke: `dir` the way it runs (sideways to the viewer for a tap, so vehicles show their
  /// profile) and `face` across it, turned towards the viewer.
  func spaceRow(step: Float, jitter: Float, kind: Int32) -> [(p: Vec3, dir: Vec3, face: Vec3)] {
    let tap = path.groundLength <= 0.3 * u
    return stationsAlong(step: step, jitter: jitter, kind: kind).map { st in
      var f = CastleMesh.right(of: st.dir)
      if simd_dot(f, facing) > 0 { f = -f }
      return tap ? (st.p, CastleMesh.right(of: facing), -facing) : (st.p, st.dir, f)
    }
  }

  /// A sphere (or the top of one, `upper` only) of latitude rings; `paint` colours a facet by its outward direction.
  mutating func spaceOrb(center c: Vec3, radius R: Float, sides n: Int = 10, rings k: Int = 6, upper: Bool = false,
                         phase: Float = 0, _ color: SIMD3<Float>, paint: ((Vec3) -> SIMD3<Float>?)? = nil) {
    let lo: Float = upper ? 0 : -Float.pi / 2
    func point(_ j: Int, _ i: Int) -> Vec3 {
      let lat = lo + (Float.pi / 2 - lo) * Float(j) / Float(k)
      let a = phase + 2 * Float.pi * Float(i) / Float(n)
      let r = max(0, cos(lat)) * R
      return c + Vec3(cos(a) * r, sin(lat) * R, sin(a) * r)
    }
    for j in 0 ..< k {
      for i in 0 ..< n {
        var quad = [point(j, i), point(j, i + 1), point(j + 1, i + 1), point(j + 1, i)]
        if j == k - 1 { quad.removeLast() }
        if j == 0 && !upper { quad = [quad[0], quad[2], quad[3]] }
        let mid = quad.reduce(.zero, +) / Float(quad.count)
        let out = simd_normalize(mid - c)
        let tint = paint?(out) ?? color
        mesh.face(quad, tint, outward: out, jitter: 0.04)
      }
    }
    if upper { mesh.face((0 ..< n).map { point(0, $0) }, color * 0.7, outward: -CastleMesh.up, jitter: 0) }
  }

  /// A round window with a steel rim on a surface facing `out`.
  mutating func spacePorthole(at p: Vec3, facing out: Vec3, radius r: Float) {
    let o = simd_normalize(out)
    mesh.cylinder(p - o * (0.04 * u), p + o * (0.05 * u), r0: r, r1: r, sides: 8, Tone.steel, capColor: Tone.steel * 1.1)
    mesh.cylinder(p + o * (0.05 * u), p + o * (0.07 * u), r0: r * 0.72, r1: r * 0.72, sides: 8, SpaceTone.glass,
                  capColor: SpaceTone.glass * 1.15)
  }

  // MARK: Rocket

  /// A rocket as tall as the stroke on an octagonal launch pad, with fins, portholes and a service gantry.
  mutating func spaceRocket() {
    guard let (b, H) = upright(minimum: 5 * u) else { return }
    let up = CastleMesh.up
    let toward = -facing
    let side = CastleMesh.right(of: toward)
    let R = min(max(H * 0.075, 0.6 * u), 2.2 * u)
    let g: Float = 0.55 * u
    let gantryOff = R * 2.3 + g
    let padR = max(R * 3.4, gantryOff + g + 0.6 * u)
    let deckY: Float = 0.35 * u
    let deck = b + up * deckY
    func dir(_ a: Float) -> Vec3 { Vec3(cos(a), 0, sin(a)) }
    // The pad: concrete, a ring of hazard stripes, a flame trench grate.
    mesh.prism(base: b - up * (0.2 * u), r0: padR * 1.06, r1: padR, height: 0.55 * u, sides: 8, phase: .pi / 8,
               SpaceTone.concrete, capColor: SpaceTone.concrete * 1.06)
    for i in 0 ..< 20 {
      let a0 = 2 * Float.pi * Float(i) / 20, a1 = 2 * Float.pi * Float(i + 1) / 20
      let r0 = padR * 0.74, r1 = padR * 0.86
      let lift = up * (0.012 * u)
      mesh.face([deck + dir(a0) * r0 + lift, deck + dir(a1) * r0 + lift, deck + dir(a1) * r1 + lift,
                 deck + dir(a0) * r1 + lift], i % 2 == 0 ? SpaceTone.hazard : SpaceTone.rubber, outward: up, jitter: 0)
    }
    mesh.prism(base: deck - up * (0.02 * u), r0: R * 1.5, r1: R * 1.5, height: 0.04 * u, sides: 10, Tone.darkSteel)
    // Engine bell and the body.
    let bodyY = deckY + R * 1.05
    let noseH = R * 3.0
    let topY = max(H - noseH, bodyY + 2 * R)
    let ph = atan2(toward.z, toward.x) - .pi / 12
    mesh.prism(base: deck + up * (0.04 * u), r0: R * 0.78, r1: R * 0.42, height: R * 1.05, sides: 10, Tone.darkSteel,
               capColor: Tone.darkSteel)
    mesh.prism(base: b + up * bodyY, r0: R, r1: R, height: topY - bodyY, sides: 12, phase: ph, main, topCap: false,
               bottomCap: true)
    // Bands: red at the foot and the shoulder, a dark stage joint, a black-and-white roll pattern.
    let bands: [(Float, SIMD3<Float>)] = [(bodyY, SpaceTone.red), (bodyY + (topY - bodyY) * 0.52, Tone.darkSteel),
                                         (topY - 0.24 * u, SpaceTone.red)]
    for (y, c) in bands {
      mesh.prism(base: b + up * y, r0: R * 1.03, r1: R * 1.03, height: 0.24 * u, sides: 12, phase: ph, c,
                 bottomCap: true)
    }
    let rollY = bodyY + (topY - bodyY) * 0.62
    for i in 0 ..< 12 where i % 3 == 0 {
      let a0 = ph + 2 * Float.pi * Float(i) / 12, a1 = ph + 2 * Float.pi * Float(i + 1) / 12
      let rr = R * 1.012
      let p0 = b + up * rollY, p1 = p0 + up * (0.9 * u)
      mesh.face([p0 + dir(a0) * rr, p0 + dir(a1) * rr, p1 + dir(a1) * rr, p1 + dir(a0) * rr], Tone.window * 1.6,
                outward: dir((a0 + a1) / 2), jitter: 0)
    }
    // Nose cone with a gold tip.
    mesh.prism(base: b + up * topY, r0: R, r1: R * 0.74, height: noseH * 0.38, sides: 12, phase: ph, SpaceTone.red,
               topCap: false)
    mesh.cone(base: b + up * (topY + noseH * 0.38), radius: R * 0.74, height: noseH * 0.62, sides: 12, phase: ph,
              SpaceTone.red, bottomCap: false)
    mesh.prism(base: b + up * (topY + noseH * 0.92), r0: 0.09 * u, r1: 0.02 * u, height: noseH * 0.2, sides: 6, Tone.gold)
    // Portholes up the side facing the viewer.
    let face0 = R * cos(Float.pi / 12)
    var y = topY - R * 1.1
    var holes = 0
    while y > rollY + 1.4 * u && holes < 3 {
      spacePorthole(at: b + up * y + toward * face0, facing: toward, radius: R * 0.34)
      y -= R * 1.3
      holes += 1
    }
    // Four fins splayed diagonally, reaching down to the deck.
    for k in 0 ..< 4 {
      let a = atan2(toward.z, toward.x) + .pi / 4 + Float(k) * .pi / 2
      let d = dir(a)
      let t = Vec3(-d.z, 0, d.x) * (0.08 * u)
      let quad = [b + up * (bodyY + R * 0.1) + d * (R * 0.9), b + up * (deckY + 0.02 * u) + d * (R * 2.1),
                  b + up * (bodyY + R * 0.9) + d * (R * 2.1), b + up * (bodyY + R * 2.4) + d * (R * 0.9)]
      mesh.hexahedron(bottom: quad.map { $0 - t }, top: quad.map { $0 + t }, SpaceTone.red)
    }
    // The gantry: a lattice tower beside the rocket, an access arm and a beacon.
    let gc = deck + side * gantryOff
    let gH = max(topY * 0.92, 3 * u)
    let corners = [gc + side * g + toward * g, gc - side * g + toward * g, gc - side * g - toward * g,
                   gc + side * g - toward * g]
    for c in corners { beam(c, c + up * gH, width: 0.13 * u, depth: 0.13 * u, side: side, SpaceTone.gantry) }
    let level: Float = 1.1 * u
    let levels = max(2, Int(gH / level))
    for l in 1 ... levels {
      let y1 = gH * Float(l) / Float(levels), y0 = gH * Float(l - 1) / Float(levels)
      for e in 0 ..< 4 {
        let a = corners[e], c = corners[(e + 1) % 4]
        beam(a + up * y1, c + up * y1, width: 0.08 * u, depth: 0.08 * u, side: up, SpaceTone.gantry * 0.9)
        let (p, q) = l % 2 == 0 ? (a, c) : (c, a)
        beam(p + up * y0, q + up * y1, width: 0.06 * u, depth: 0.06 * u, side: up, SpaceTone.gantry * 0.8)
      }
    }
    mesh.block(base: gc + up * gH, forward: toward, width: 2 * g + 0.4 * u, depth: 2 * g + 0.4 * u, height: 0.12 * u,
               Tone.darkSteel)
    mesh.prism(base: gc + up * (gH + 0.12 * u), r0: 0.03 * u, r1: 0.03 * u, height: 1.2 * u, sides: 4, Tone.steel)
    mesh.ball(center: gc + up * (gH + 1.35 * u), radius: 0.14 * u, sides: 6, SpaceTone.red * 1.1)
    let armY = topY - R * 0.6
    let armA = gc + up * armY - side * g, armB = b + up * armY + side * (R * 0.95)
    beam(armA, armB, width: 0.4 * u, depth: 0.12 * u, side: toward, Tone.darkSteel)
    mesh.block(base: armB + side * (0.25 * u) + up * (0.06 * u), forward: side, width: 0.6 * u, depth: 0.5 * u,
               height: 0.55 * u, SpaceTone.panel, topColor: SpaceTone.panel * 0.9)
    // Steam rolling out under the engine.
    for k in 0 ..< 5 {
      let a = stable(250, k) * 2 * .pi
      let r = R * (1.1 + 0.4 * stable(251, k))
      mesh.ball(center: deck + dir(a) * r + up * (0.12 * u), radius: u * (0.28 + 0.2 * stable(252, k)), sides: 6,
                phase: a, SpaceTone.panel * 0.97)
    }
  }

  // MARK: Habitat

  /// Habitat domes along the stroke, each with an airlock facing the viewer, linked by ribbed tubes.
  mutating func spaceHabitat() {
    let sts = spaceRow(step: 3.8 * u, jitter: 0.35 * u, kind: 300)
    let up = CastleMesh.up
    for i in 1 ..< max(1, sts.count) {
      let a = sts[i - 1].p + up * (0.7 * u), b = sts[i].p + up * (0.7 * u)
      let r: Float = 0.4 * u
      mesh.cylinder(a, b, r0: r, r1: r, sides: 8, SpaceTone.panel * 0.92, caps: false)
      let len = simd_distance(a, b)
      let d = (b - a) / max(len, 1e-4)
      let ribs = max(1, Int(len / (0.8 * u)))
      for k in 1 ..< ribs {
        let c = a + d * (len * Float(k) / Float(ribs))
        mesh.cylinder(c - d * (0.06 * u), c + d * (0.06 * u), r0: r * 1.14, r1: r * 1.14, sides: 8, Tone.steel)
      }
      let mid = (a + b) / 2
      mesh.block(base: mid - up * (0.72 * u), forward: d, width: 0.5 * u, depth: 0.25 * u, height: 0.32 * u, Tone.darkSteel)
    }
    for (i, st) in sts.enumerated() {
      habitatDome(at: st.p, face: st.face, index: i)
      if mesh.isFull { break }
    }
  }

  mutating func habitatDome(at p: Vec3, face f: Vec3, index i: Int) {
    let up = CastleMesh.up
    let R = u * (1.25 + 0.5 * stable(301, i))
    let n = 12, k = 4
    let ph = atan2(f.z, f.x) - .pi / Float(n)
    mesh.prism(base: p - up * (0.1 * u), r0: R * 1.1, r1: R * 1.05, height: 0.6 * u, sides: n, phase: ph,
               SpaceTone.panel * 0.82, capColor: Tone.steel)
    let c = p + up * (0.5 * u)
    func point(_ j: Int, _ s: Int) -> Vec3 {
      let lat = Float.pi / 2 * Float(j) / Float(k)
      let a = ph + 2 * Float.pi * Float(s) / Float(n)
      return c + Vec3(cos(a) * cos(lat) * R, sin(lat) * R, sin(a) * cos(lat) * R)
    }
    let windowRow = 1
    for j in 0 ..< k {
      for s in 0 ..< n {
        var quad = [point(j, s), point(j, s + 1), point(j + 1, s + 1), point(j + 1, s)]
        if j == k - 1 { quad.removeLast() }
        let mid = quad.reduce(.zero, +) / Float(quad.count)
        let out = simd_normalize(mid - c)
        mesh.face(quad, main * (s % 2 == 0 ? 1 : 0.94), outward: out, jitter: 0.02)
        if j == windowRow && s % 2 == 0 {
          let pane = quad.map { mid + ($0 - mid) * 0.62 + out * (0.03 * u) }
          mesh.face(pane, SpaceTone.glass, outward: out, jitter: 0)
        }
      }
    }
    // Hatch and either an antenna or a little dish on top.
    let top = c + up * R
    mesh.prism(base: top - up * (0.08 * u), r0: R * 0.28, r1: R * 0.24, height: 0.2 * u, sides: 8, Tone.steel)
    if stable(302, i) < 0.5 {
      mesh.prism(base: top, r0: 0.04 * u, r1: 0.03 * u, height: 1.3 * u, sides: 4, Tone.steel)
      mesh.ball(center: top + up * (1.35 * u), radius: 0.12 * u, sides: 6, SpaceTone.red * 1.1)
    } else {
      let a = top + up * (0.45 * u)
      mesh.prism(base: top, r0: 0.07 * u, r1: 0.07 * u, height: 0.45 * u, sides: 5, Tone.steel)
      let aim = simd_normalize(f + up)
      mesh.cylinder(a, a + aim * (0.18 * u), r0: 0.48 * u, r1: 0.5 * u, sides: 10, SpaceTone.panel, capColor: SpaceTone.panel * 0.86)
    }
    // Airlock towards the viewer.
    let door = p + f * (R * 1.02)
    let r = CastleMesh.right(of: f)
    mesh.block(base: door - up * (0.05 * u), forward: f, width: 1.0 * u, depth: 1.0 * u, height: 1.25 * u,
               SpaceTone.panel, topColor: SpaceTone.panel * 0.88)
    let front = door + f * (0.51 * u)
    mesh.face([front - r * (0.3 * u) + up * (0.12 * u), front + r * (0.3 * u) + up * (0.12 * u),
               front + r * (0.3 * u) + up * (0.95 * u), front - r * (0.3 * u) + up * (0.95 * u)], Tone.darkSteel,
              outward: f, jitter: 0)
    mesh.face([front - r * (0.12 * u) + up * (0.55 * u) + f * (0.01 * u), front + r * (0.12 * u) + up * (0.55 * u) + f * (0.01 * u),
               front + r * (0.12 * u) + up * (0.8 * u) + f * (0.01 * u), front - r * (0.12 * u) + up * (0.8 * u) + f * (0.01 * u)],
              SpaceTone.glass, outward: f, jitter: 0)
    for s in 0 ..< 5 {
      let x0 = -0.5 + Float(s) * 0.2
      let a = front + r * (x0 * u) + f * (0.01 * u), b = front + r * ((x0 + 0.2) * u) + f * (0.01 * u)
      mesh.face([a, b, b + up * (0.1 * u), a + up * (0.1 * u)], s % 2 == 0 ? SpaceTone.hazard : SpaceTone.rubber,
                outward: f, jitter: 0)
    }
    mesh.ball(center: front + up * (1.1 * u), radius: 0.07 * u, sides: 5, SpaceTone.lights[2])
  }

  // MARK: Solar panels

  /// A row of tilted solar panels along the stroke, cells in the brush colour, a battery cabinet at the start.
  mutating func spaceSolar() {
    let up = CastleMesh.up
    let sts = stationsAlong(step: 1.75 * u, jitter: 0, kind: 310)
    let tilt: Float = 0.6
    for (i, st) in sts.enumerated() {
      let d = st.dir
      var f = CastleMesh.right(of: d)
      if simd_dot(f, facing) > 0 { f = -f }
      let p = st.p
      mesh.prism(base: p - up * (0.08 * u), r0: 0.3 * u, r1: 0.26 * u, height: 0.2 * u, sides: 6, SpaceTone.concrete)
      beam(p, p + up * (1.25 * u), width: 0.13 * u, depth: 0.13 * u, side: d, Tone.steel)
      let n = simd_normalize(up * cos(tilt) + f * sin(tilt))
      let fw = simd_normalize(simd_cross(n, d))
      let c = p + up * (1.35 * u)
      let hx: Float = 0.8 * u, hz: Float = 0.62 * u
      mesh.box(center: c, right: d, up: n, forward: fw, half: Vec3(hx, 0.04 * u, hz), Tone.steel * 0.9)
      let high = c + fw * (hz * 0.8 * (fw.y > 0 ? 1 : -1)) - n * (0.05 * u)
      beam(p + up * (0.6 * u), high, width: 0.07 * u, depth: 0.07 * u, side: d, Tone.steel * 0.85)
      let top = c + n * (0.045 * u)
      let cols = 4, rows = 3
      for gx in 0 ..< cols {
        for gz in 0 ..< rows {
          let cx = (Float(gx) + 0.5) / Float(cols) * 2 - 1, cz = (Float(gz) + 0.5) / Float(rows) * 2 - 1
          let cc = top + d * (cx * hx) + fw * (cz * hz)
          let ax = d * (hx / Float(cols) * 0.86), az = fw * (hz / Float(rows) * 0.86)
          let shine = 0.9 + 0.2 * stable(311, i * 16 + gx * 4 + gz)
          mesh.face([cc - ax - az, cc + ax - az, cc + ax + az, cc - ax + az], main * shine, outward: n, jitter: 0)
        }
      }
      if i > 0 {
        let q = sts[i - 1].p
        beam(q + up * (0.06 * u), p + up * (0.06 * u), width: 0.06 * u, depth: 0.06 * u, side: up, SpaceTone.rubber)
      }
      if mesh.isFull { break }
    }
    // The battery cabinet at the start of the row.
    if let s0 = sts.first {
      let d = s0.dir
      var f = CastleMesh.right(of: d)
      if simd_dot(f, facing) > 0 { f = -f }
      let p = s0.p - d * (1.5 * u)
      mesh.block(base: p - up * (0.05 * u), forward: f, width: 0.8 * u, depth: 0.6 * u, height: 1.05 * u, SpaceTone.panel,
                 topColor: Tone.steel)
      mesh.block(base: p + f * (0.3 * u) + up * (0.25 * u), forward: f, width: 0.5 * u, depth: 0.02 * u, height: 0.55 * u,
                 Tone.darkSteel, jitter: 0)
      mesh.ball(center: p + f * (0.32 * u) + up * (0.92 * u), radius: 0.06 * u, sides: 5, SpaceTone.lights[2])
      beam(p + up * (0.06 * u), s0.p + up * (0.06 * u), width: 0.06 * u, depth: 0.06 * u, side: up, SpaceTone.rubber)
    }
  }

  // MARK: Radar dish

  mutating func spaceDish() {
    for (i, st) in spaceRow(step: 4.5 * u, jitter: 0.2 * u, kind: 320).enumerated() {
      radarDish(at: st.p, toward: st.face, index: i)
      if mesh.isFull { break }
    }
  }

  /// A dish on a yoke over a little equipment hut, tipped up towards the sky, a feed horn on three struts.
  mutating func radarDish(at p: Vec3, toward f0: Vec3, index i: Int) {
    let up = CastleMesh.up
    let f = f0, r = CastleMesh.right(of: f)
    mesh.block(base: p - up * (0.1 * u), forward: f, width: 1.9 * u, depth: 1.6 * u, height: 1.25 * u, SpaceTone.panel,
               topColor: SpaceTone.panel * 0.88)
    let front = p + f * (0.81 * u)
    mesh.face([front - r * (0.55 * u), front - r * (0.05 * u), front - r * (0.05 * u) + up * (0.85 * u),
               front - r * (0.55 * u) + up * (0.85 * u)], Tone.darkSteel, outward: f, jitter: 0)
    mesh.face([front + r * (0.2 * u) + up * (0.5 * u), front + r * (0.65 * u) + up * (0.5 * u),
               front + r * (0.65 * u) + up * (0.85 * u), front + r * (0.2 * u) + up * (0.85 * u)], SpaceTone.glass,
              outward: f, jitter: 0)
    for s in 0 ..< 6 {
      let x0 = -0.95 + Float(s) * 0.317
      let a = front + r * (x0 * u) + f * (0.01 * u), b = front + r * ((x0 + 0.317) * u) + f * (0.01 * u)
      mesh.face([a + up * (1.0 * u), b + up * (1.0 * u), b + up * (1.12 * u), a + up * (1.12 * u)],
                s % 2 == 0 ? SpaceTone.red : SpaceTone.panel, outward: f, jitter: 0)
    }
    mesh.prism(base: p + up * (1.15 * u), r0: 0.62 * u, r1: 0.52 * u, height: 0.22 * u, sides: 10, Tone.steel)
    mesh.prism(base: p + up * (1.37 * u), r0: 0.24 * u, r1: 0.2 * u, height: 0.55 * u, sides: 6, Tone.steel * 0.9)
    let pivot = p + up * (2.15 * u)
    let yaw = (stable(321, i) - 0.5) * 1.1
    let fh = simd_normalize(f * cos(yaw) + r * sin(yaw))
    let el = 0.55 + 0.35 * stable(322, i)
    let A = simd_normalize(fh * cos(el) + up * sin(el))
    let ax = CastleMesh.right(of: fh)
    for s: Float in [-1, 1] {
      beam(p + up * (1.85 * u) + ax * (s * 0.5 * u), pivot + ax * (s * 0.5 * u), width: 0.12 * u, depth: 0.12 * u,
           side: fh, Tone.steel)
    }
    beam(pivot - ax * (0.55 * u), pivot + ax * (0.55 * u), width: 0.12 * u, depth: 0.12 * u, side: up, Tone.darkSteel)
    let cb = pivot + A * (0.2 * u)
    mesh.cylinder(pivot - A * (0.15 * u), cb, r0: 0.3 * u, r1: 0.28 * u, sides: 6, Tone.darkSteel)
    let R: Float = 1.55 * u, D: Float = 0.5 * u
    let k = 4, n = 12
    let (e1, e2) = CastleMesh.basis(around: A)
    func pt(_ j: Int, _ s: Int) -> Vec3 {
      let t = Float(j) / Float(k)
      let a = 2 * Float.pi * Float(s) / Float(n)
      return cb + A * (D * t * t) + (e1 * cos(a) + e2 * sin(a)) * (R * t)
    }
    for j in 0 ..< k {
      for s in 0 ..< n {
        let quad = j == 0 ? [pt(0, 0), pt(1, s), pt(1, s + 1)] : [pt(j, s), pt(j, s + 1), pt(j + 1, s + 1), pt(j + 1, s)]
        mesh.face(quad, main * (j % 2 == 0 ? 1 : 0.92), outward: A, jitter: 0.02)
        mesh.face(quad, main * 0.7, outward: -A, jitter: 0.02)
      }
    }
    for s in 0 ..< n {
      mesh.cylinder(pt(k, s), pt(k, s + 1), r0: 0.06 * u, r1: 0.06 * u, sides: 4, main * 0.85, caps: false)
    }
    let feed = cb + A * (R * 0.95)
    for s in [0, 4, 8] {
      beam(pt(k, s), feed, width: 0.05 * u, depth: 0.05 * u, side: A, Tone.steel)
    }
    mesh.cylinder(feed - A * (0.2 * u), feed + A * (0.12 * u), r0: 0.16 * u, r1: 0.1 * u, sides: 6, Tone.darkSteel)
    mesh.ball(center: feed + A * (0.22 * u), radius: 0.09 * u, sides: 5, SpaceTone.red * 1.1)
  }

  // MARK: Rover

  mutating func spaceRover() {
    for (i, st) in spaceRow(step: 4 * u, jitter: 0, kind: 330).enumerated() {
      rover(at: st.p, heading: st.dir, index: i)
      if mesh.isFull { break }
    }
  }

  /// A six-wheeled rover driving along `d`: rocker-bogie legs, a solar deck, a camera mast and a dish.
  mutating func rover(at p: Vec3, heading d: Vec3, index i: Int) {
    let up = CastleMesh.up
    let s = CastleMesh.right(of: d)
    let wr: Float = 0.36 * u
    // Wheels and suspension.
    for side: Float in [-1, 1] {
      var hubs: [Vec3] = []
      for x: Float in [-1.0, 0, 1.0] {
        let c = p + d * (x * u) + s * (side * 1.0 * u) + up * wr
        mesh.wheel(center: c, axle: s, radius: wr, width: 0.32 * u, SpaceTone.rubber, hub: Tone.steel, spokes: 3)
        hubs.append(c + s * (side * 0.18 * u))
      }
      let pivot = p + s * (side * 0.8 * u) + up * (0.98 * u)
      let bogie = p - d * (0.5 * u) + s * (side * 0.9 * u) + up * (0.72 * u)
      beam(pivot, hubs[2], width: 0.1 * u, depth: 0.1 * u, side: s, Tone.darkSteel)
      beam(pivot, bogie, width: 0.1 * u, depth: 0.1 * u, side: s, Tone.darkSteel)
      beam(bogie, hubs[0], width: 0.09 * u, depth: 0.09 * u, side: s, Tone.darkSteel)
      beam(bogie, hubs[1], width: 0.09 * u, depth: 0.09 * u, side: s, Tone.darkSteel)
    }
    // Body and solar deck.
    mesh.block(base: p + up * (0.82 * u), forward: d, width: 1.3 * u, depth: 2.1 * u, height: 0.55 * u, main,
               topColor: main * 0.88)
    let deckC = p + up * (1.42 * u)
    mesh.box(center: deckC, right: s, forward: d, half: Vec3(0.85 * u, 0.04 * u, 1.2 * u), Tone.steel)
    for gx in 0 ..< 2 {
      for gz in 0 ..< 4 {
        let cc = deckC + up * (0.045 * u) + s * ((Float(gx) - 0.5) * 0.85 * u) + d * ((Float(gz) - 1.5) * 0.6 * u)
        let a = s * (0.38 * u), b = d * (0.26 * u)
        mesh.face([cc - a - b, cc + a - b, cc + a + b, cc - a + b], SpaceTone.cell * (0.9 + 0.2 * stable(331, gx * 4 + gz)),
                  outward: up, jitter: 0)
      }
    }
    // Headlights and a stripe.
    for side: Float in [-1, 1] {
      mesh.block(base: p + up * (1.0 * u) + d * (1.05 * u) + s * (side * 0.4 * u), forward: d, width: 0.22 * u,
                 depth: 0.06 * u, height: 0.16 * u, SpaceTone.hazard, jitter: 0)
    }
    // Camera mast with two eyes, looking a little to the side.
    let mast = p + d * (0.75 * u) + s * (0.35 * u) + up * (1.46 * u)
    beam(mast, mast + up * (1.05 * u), width: 0.1 * u, depth: 0.1 * u, side: d, Tone.steel)
    let look = simd_normalize(d + s * ((stable(332, i) - 0.5) * 1.2) * -1)
    let head = mast + up * (1.05 * u)
    mesh.block(base: head, forward: look, width: 0.55 * u, depth: 0.32 * u, height: 0.28 * u, SpaceTone.panel)
    let ls = CastleMesh.right(of: look)
    for e: Float in [-1, 1] {
      let c = head + up * (0.14 * u) + ls * (e * 0.13 * u) + look * (0.16 * u)
      mesh.cylinder(c, c + look * (0.08 * u), r0: 0.08 * u, r1: 0.08 * u, sides: 6, SpaceTone.rubber,
                    capColor: SpaceTone.glass)
    }
    // A dish and a whip antenna at the back.
    let dishFoot = p - d * (0.6 * u) - s * (0.35 * u) + up * (1.46 * u)
    beam(dishFoot, dishFoot + up * (0.45 * u), width: 0.07 * u, depth: 0.07 * u, side: d, Tone.steel)
    let aim = simd_normalize(up - d * 0.6)
    mesh.cylinder(dishFoot + up * (0.45 * u), dishFoot + up * (0.45 * u) + aim * (0.08 * u), r0: 0.38 * u, r1: 0.4 * u,
                  sides: 10, SpaceTone.panel, capColor: SpaceTone.panel * 0.85)
    let whip = p - d * (0.95 * u) + s * (0.5 * u) + up * (1.46 * u)
    beam(whip, whip + up * (1.3 * u) - d * (0.1 * u), width: 0.035 * u, depth: 0.035 * u, side: d, Tone.darkSteel)
    mesh.ball(center: whip + up * (1.33 * u) - d * (0.1 * u), radius: 0.08 * u, sides: 5, SpaceTone.red * 1.1)
  }

  // MARK: Astronauts

  mutating func spaceAstronauts() {
    for (i, st) in spaceRow(step: 1.6 * u, jitter: 0.12 * u, kind: 340).enumerated() {
      astronaut(at: st.p, facing: st.face, index: i)
      if mesh.isFull { break }
    }
  }

  /// A chunky astronaut about two modules tall: suit in the brush colour, a gold visor, a backpack; some wave and
  /// some carry a flag.
  mutating func astronaut(at p: Vec3, facing f0: Vec3, index i: Int) {
    let up = CastleMesh.up
    let turn = (stable(345, i) - 0.5) * 0.6
    let f = simd_normalize(f0 * cos(turn) + CastleMesh.right(of: f0) * sin(turn))
    let r = CastleMesh.right(of: f)
    let k = u * (0.95 + 0.12 * stable(341, i))
    let suit = main
    let boot = SpaceTone.rubber * 1.5
    for x: Float in [-0.18, 0.18] {
      mesh.block(base: p + r * (x * k) + f * (0.03 * k), forward: f, width: 0.27 * k, depth: 0.38 * k, height: 0.2 * k, boot)
      mesh.block(base: p + r * (x * k) + up * (0.2 * k), forward: f, width: 0.26 * k, depth: 0.3 * k, height: 0.48 * k,
                 suit * 0.96)
      mesh.block(base: p + r * (x * k) + up * (0.36 * k), forward: f, width: 0.29 * k, depth: 0.33 * k, height: 0.08 * k,
                 Tone.steel, jitter: 0)
    }
    let hips = p + up * (0.66 * k)
    mesh.block(base: hips, forward: f, width: 0.74 * k, depth: 0.5 * k, height: 0.74 * k, suit, topColor: suit * 0.94)
    mesh.block(base: hips + up * (0.03 * k), forward: f, width: 0.77 * k, depth: 0.53 * k, height: 0.1 * k, Tone.steel,
               jitter: 0)
    // Chest control box with buttons.
    let chest = hips + up * (0.3 * k) + f * (0.25 * k)
    mesh.block(base: chest, forward: f, width: 0.4 * k, depth: 0.1 * k, height: 0.24 * k, Tone.steel * 0.85)
    for (b, c) in [SpaceTone.red, SpaceTone.lights[2], SpaceTone.hazard].enumerated() {
      mesh.block(base: chest + up * (0.08 * k) + r * ((Float(b) - 1) * 0.11 * k) + f * (0.05 * k), forward: f,
                 width: 0.07 * k, depth: 0.03 * k, height: 0.07 * k, c, jitter: 0)
    }
    // A flag patch on the left shoulder, the backpack.
    mesh.block(base: hips + up * (0.5 * k) - r * (0.375 * k), forward: r, width: 0.2 * k, depth: 0.02 * k, height: 0.13 * k,
               pick(Tone.flags, stable(342, i)), jitter: 0)
    mesh.block(base: hips + up * (0.1 * k) - f * (0.36 * k), forward: f, width: 0.64 * k, depth: 0.26 * k, height: 0.7 * k,
               SpaceTone.panel * 0.86, topColor: SpaceTone.panel * 0.8)
    for x: Float in [-0.17, 0.17] {
      mesh.prism(base: hips + up * (0.8 * k) - f * (0.36 * k) + r * (x * k), r0: 0.06 * k, r1: 0.06 * k, height: 0.12 * k,
                 sides: 5, Tone.steel)
    }
    // Arms: hanging, one waving, or one holding a flag.
    let pose = stable(343, i)
    let shoulder = hips + up * (0.64 * k)
    for side: Float in [-1, 1] {
      let sh = shoulder + r * (side * 0.47 * k)
      let hand: Vec3
      if side > 0 && pose < 0.35 {
        hand = sh + up * (0.55 * k) + r * (0.22 * k) + f * (0.05 * k)
      } else if side < 0 && pose > 0.7 {
        hand = sh - up * (0.35 * k) + f * (0.3 * k)
      } else {
        hand = sh - up * (0.55 * k) + r * (side * 0.04 * k)
      }
      mesh.cylinder(sh, hand, r0: 0.14 * k, r1: 0.12 * k, sides: 6, suit * 0.97)
      mesh.ball(center: hand + simd_normalize(hand - sh) * (0.05 * k), radius: 0.12 * k, sides: 5, Tone.steel * 1.1)
      if side < 0 && pose > 0.7 {
        let foot = hand - up * (0.6 * k), tip = hand + up * (1.4 * k)
        beam(foot, tip, width: 0.04 * k, depth: 0.04 * k, side: r, Tone.steel)
        let flag = pick(Tone.flags, stable(344, i))
        let a = tip - up * (0.05 * k), b = tip - up * (0.5 * k)
        mesh.doubleFace([a, a - r * (0.75 * k), b - r * (0.75 * k), b], flag)
        mesh.doubleFace([a - r * (0.02 * k) - up * (0.03 * k), a - r * (0.3 * k) - up * (0.03 * k),
                         a - r * (0.3 * k) - up * (0.22 * k), a - r * (0.02 * k) - up * (0.22 * k)].map { $0 + f * (0.005 * k) },
                        SpaceTone.panel)
      }
    }
    // Round helmet with a wraparound gold visor and a little light.
    let hc = hips + up * (1.05 * k)
    spaceOrb(center: hc, radius: 0.36 * k, sides: 12, rings: 7, phase: atan2(f.z, f.x) - .pi / 12, suit * 1.03) { out in
      simd_dot(out, f) > 0.45 && abs(out.y) < 0.55 ? SpaceTone.visor * (0.85 + 0.25 * max(0, out.y + 0.3)) : nil
    }
    mesh.prism(base: hc - up * (0.42 * k), r0: 0.3 * k, r1: 0.3 * k, height: 0.12 * k, sides: 10, Tone.steel)
    mesh.ball(center: hc + up * (0.38 * k) + r * (0.12 * k), radius: 0.06 * k, sides: 5, SpaceTone.red * 1.1)
  }

  // MARK: Moon ground

  /// A loop of moon ground in the brush colour: a low plateau pocked with rimmed craters, rocks, a planted flag
  /// and a trail of boot prints.
  mutating func spaceGround() {
    guard path.groundLength > 2 * u else { return }
    var poly = path.straightened(spacing: 0.5 * u, tolerance: 0.25 * u)
    if poly.count > 3, simd_length(CastlePath.flat(poly[poly.count - 1] - poly[0])) < 1.2 * u { poly.removeLast() }
    guard poly.count >= 3 else { return }
    let up = CastleMesh.up
    let y0 = poly.map(\.y).reduce(0, +) / Float(poly.count)
    var centre = poly.reduce(.zero, +) / Float(poly.count)
    centre.y = y0
    let h: Float = 0.3 * u
    let top = poly.map { Vec3($0.x, y0 + h, $0.z) }
    let meanR = top.map { simd_length(CastlePath.flat($0 - centre)) }.reduce(0, +) / Float(top.count)
    guard meanR > 0.5 * u else { return }
    for (a, b, c) in Self.triangulate(top) {
      mesh.face([top[a], top[b], top[c]], main, outward: up, jitter: 0)
    }
    let n = top.count
    for i in 0 ..< n {
      let j = (i + 1) % n
      let fa = top[i] + CastleMesh.horizontal(top[i] - centre) * (0.25 * u) - up * (h + 0.12 * u)
      let fb = top[j] + CastleMesh.horizontal(top[j] - centre) * (0.25 * u) - up * (h + 0.12 * u)
      let out = CastlePath.flat((top[i] + top[j]) / 2 - centre)
      mesh.face([top[i], top[j], fb], main * 0.72, outward: out, jitter: 0.05)
      mesh.face([top[i], fb, fa], main * 0.72, outward: out, jitter: 0.05)
    }
    let surface = centre + up * h
    // Craters, biggest first, each kept clear of the edge.
    let count = min(14, max(2, Int(meanR * meanR / (5 * u * u))))
    var placed: [(Vec3, Float)] = []
    for k in 0 ..< count * 2 where placed.count < count {
      let ang = stable(350, k) * 2 * .pi, rad = sqrt(stable(351, k)) * meanR * 0.85
      let c = surface + Vec3(cos(ang), 0, sin(ang)) * rad
      let rc = u * (0.45 + 1.1 * stable(352, k) * (k < 2 ? 1.3 : 1))
      guard Self.contains(top, c, margin: rc * 1.4),
            placed.allSatisfy({ simd_distance($0.0, c) > ($0.1 + rc) * 1.25 }) else { continue }
      placed.append((c, rc))
      let sides = 10
      let ph = ang
      mesh.prism(base: c - up * (0.02 * u), r0: rc * 1.35, r1: rc * 1.05, height: 0.2 * u + rc * 0.08, sides: sides,
                 phase: ph, main * 0.94, topCap: false)
      let rimY = 0.18 * u + rc * 0.08
      let rim = CastleMesh.ring(c + up * rimY, rc * 1.05, sides, ph)
      let floor = CastleMesh.ring(c + up * (0.02 * u), rc * 0.7, sides, ph)
      for s in 0 ..< sides {
        let t = (s + 1) % sides
        let mid = (rim[s] + rim[t] + floor[s] + floor[t]) / 4
        mesh.face([rim[s], rim[t], floor[t], floor[s]], main * 0.8, outward: up + CastlePath.flat(c - mid), jitter: 0.04)
      }
      mesh.face(floor, main * 0.66, outward: up, jitter: 0)
    }
    // Rocks.
    for k in 0 ..< min(12, Int(meanR / (0.8 * u))) {
      let ang = stable(355, k) * 2 * .pi, rad = sqrt(stable(356, k)) * meanR * 0.8
      let p = surface + Vec3(cos(ang), 0, sin(ang)) * rad
      guard Self.contains(top, p, margin: 0.5 * u) else { continue }
      mesh.ball(center: p + up * (0.06 * u), radius: u * (0.14 + 0.18 * stable(357, k)), sides: 5, phase: ang,
                main * 0.62 + Tone.rock * 0.3)
    }
    // A flag planted near the middle and boot prints leading to it.
    let flagAt = surface + Vec3(cos(stable(358, 0) * 6.3), 0, sin(stable(358, 0) * 6.3)) * (meanR * 0.2)
    let r = CastleMesh.right(of: facing)
    mesh.prism(base: flagAt, r0: 0.04 * u, r1: 0.04 * u, height: 2.4 * u, sides: 4, Tone.steel)
    let ft = flagAt + up * (2.35 * u)
    beam(ft, ft + r * (1.2 * u), width: 0.03 * u, depth: 0.03 * u, side: up, Tone.steel)
    let flag = pick(Tone.flags, stable(359, 0))
    mesh.doubleFace([ft, ft + r * (1.2 * u), ft + r * (1.2 * u) - up * (0.75 * u), ft - up * (0.75 * u)], flag)
    mesh.doubleFace([ft + r * (0.05 * u) - up * (0.05 * u), ft + r * (0.45 * u) - up * (0.05 * u),
                     ft + r * (0.45 * u) - up * (0.33 * u), ft + r * (0.05 * u) - up * (0.33 * u)].map { $0 - facing * (0.01 * u) },
                    SpaceTone.panel)
    let trailDir = CastleMesh.horizontal(Vec3(cos(stable(358, 1) * 6.3), 0, sin(stable(358, 1) * 6.3)))
    let ts = CastleMesh.right(of: trailDir)
    for k in 0 ..< 10 {
      let p = flagAt + trailDir * (0.6 * u + Float(k) * 0.42 * u) + ts * ((k % 2 == 0 ? 1 : -1) * 0.14 * u) + up * (0.012 * u)
      guard Self.contains(top, p, margin: 0.3 * u) else { break }
      let a = trailDir * (0.15 * u), b = ts * (0.07 * u)
      mesh.face([p - a - b, p + a - b, p + a + b, p - a + b], main * 0.6, outward: up, jitter: 0)
    }
  }

  // MARK: Flying saucer

  mutating func spaceUFO() {
    for (i, st) in spaceRow(step: 4.8 * u, jitter: 0.3 * u, kind: 360).enumerated() {
      ufo(at: st.p, facing: st.face, index: i)
      if mesh.isFull { break }
    }
  }

  /// A flying saucer hovering over where you tapped: rim lights, an alien in the open cockpit, and a striped
  /// tractor beam to the ground, sometimes lifting a cow.
  mutating func ufo(at p: Vec3, facing f: Vec3, index i: Int) {
    let up = CastleMesh.up
    let r = CastleMesh.right(of: f)
    let hover = u * (3.4 + 0.6 * stable(361, i))
    let c = p + up * hover
    let n = 16
    let ph = stable(362, i) * 2 * .pi
    mesh.prism(base: c - up * (0.38 * u), r0: 0.8 * u, r1: 1.95 * u, height: 0.38 * u, sides: n, phase: ph, Tone.steel * 0.82,
               topCap: false, bottomCap: true, capColor: SpaceTone.beam * 1.2)
    mesh.prism(base: c, r0: 1.95 * u, r1: 1.95 * u, height: 0.12 * u, sides: n, phase: ph, main * 0.8, topCap: false)
    mesh.prism(base: c + up * (0.12 * u), r0: 1.95 * u, r1: 1.0 * u, height: 0.36 * u, sides: n, phase: ph, main,
               capColor: main * 0.75)
    for k in 0 ..< 12 {
      let a = ph + 2 * Float.pi * Float(k) / 12
      mesh.ball(center: c + Vec3(cos(a), 0, sin(a)) * (1.97 * u) + up * (0.06 * u), radius: 0.12 * u, sides: 5,
                SpaceTone.lights[k % 3])
    }
    // Cockpit: a rim, a curved windscreen at the front, and an alien.
    let deck = c + up * (0.48 * u)
    mesh.prism(base: deck, r0: 0.9 * u, r1: 0.86 * u, height: 0.14 * u, sides: 12, Tone.steel, capColor: Tone.darkSteel)
    let screenA = atan2(f.z, f.x)
    for s in 0 ..< 5 {
      let a0 = screenA + (Float(s) - 2.5) * 0.36, a1 = a0 + 0.36
      let b0 = deck + up * (0.14 * u) + Vec3(cos(a0), 0, sin(a0)) * (0.86 * u)
      let b1 = deck + up * (0.14 * u) + Vec3(cos(a1), 0, sin(a1)) * (0.86 * u)
      let t0 = deck + up * (0.62 * u) + Vec3(cos(a0), 0, sin(a0)) * (0.62 * u)
      let t1 = deck + up * (0.62 * u) + Vec3(cos(a1), 0, sin(a1)) * (0.62 * u)
      mesh.doubleFace([b0, b1, t1, t0], SpaceTone.glass * 1.2)
    }
    let al = deck + up * (0.14 * u) - f * (0.1 * u)
    mesh.prism(base: al, r0: 0.26 * u, r1: 0.2 * u, height: 0.35 * u, sides: 6, SpaceTone.alien * 0.9)
    let head = al + up * (0.68 * u)
    spaceOrb(center: head, radius: 0.36 * u, sides: 8, rings: 5, SpaceTone.alien)
    for e: Float in [-1, 1] {
      mesh.box(center: head + f * (0.3 * u) + r * (e * 0.15 * u) + up * (0.02 * u), right: r, forward: f,
               half: Vec3(0.1 * u, 0.13 * u, 0.06 * u), Tone.window, jitter: 0)
      let tip = head + up * (0.75 * u) + r * (e * 0.3 * u)
      beam(head + up * (0.3 * u) + r * (e * 0.1 * u), tip, width: 0.04 * u, depth: 0.04 * u, side: f, SpaceTone.alien * 0.8)
      mesh.ball(center: tip, radius: 0.08 * u, sides: 5, SpaceTone.lights[1])
    }
    if stable(363, i) < 0.5 {
      // A waving arm.
      let sh = al + up * (0.3 * u) + r * (0.22 * u)
      mesh.cylinder(sh, sh + up * (0.4 * u) + r * (0.25 * u), r0: 0.07 * u, r1: 0.06 * u, sides: 5, SpaceTone.alien * 0.9)
    }
    // The tractor beam: alternate stripes of pale light down to a glow on the ground.
    let bn = 14
    let top = CastleMesh.ring(c - up * (0.38 * u), 0.72 * u, bn, ph)
    let foot = CastleMesh.ring(p + up * (0.02 * u), 1.5 * u, bn, ph)
    for s in 0 ..< bn where s % 2 == 0 {
      let t = (s + 1) % bn
      mesh.doubleFace([foot[s], foot[t], top[t], top[s]], SpaceTone.beam * (0.92 + 0.08 * Float(s % 4) / 2))
    }
    mesh.face(foot, SpaceTone.beam * 0.95, outward: up, jitter: 0)
    if stable(364, i) < 0.65 {
      spaceCow(at: p + up * (hover * 0.42), heading: CastleMesh.right(of: f) * (stable(365, i) < 0.5 ? 1 : -1))
    }
  }

  /// A small black-and-white cow, tipped nose-up as it floats.
  mutating func spaceCow(at c: Vec3, heading d: Vec3) {
    let s = CastleMesh.right(of: d)
    let fw = simd_normalize(d + CastleMesh.up * 0.45)
    var v = simd_normalize(simd_cross(fw, s))
    if v.y < 0 { v = -v }
    let white = Tone.plaster, black = Tone.window * 1.4
    mesh.box(center: c, right: s, up: v, forward: fw, half: Vec3(0.28 * u, 0.26 * u, 0.48 * u), white, bottomFace: true)
    for (z, y, x) in [(0.2, 0.27, 0.29), (-0.25, 0.1, -0.29), (-0.05, 0.27, 0.0)] as [(Float, Float, Float)] {
      mesh.box(center: c + fw * (z * u) + v * (y * u) + s * (x * u), right: s, up: v, forward: fw,
               half: Vec3(x == 0 ? 0.15 * u : 0.02 * u, x == 0 ? 0.02 * u : 0.12 * u, 0.14 * u), black, jitter: 0)
    }
    let head = c + fw * (0.6 * u) + v * (0.12 * u)
    mesh.box(center: head, right: s, up: v, forward: fw, half: Vec3(0.2 * u, 0.2 * u, 0.2 * u), white, bottomFace: true)
    mesh.box(center: head + fw * (0.2 * u) - v * (0.06 * u), right: s, up: v, forward: fw,
             half: Vec3(0.17 * u, 0.11 * u, 0.06 * u), SIMD3(0.96, 0.62, 0.66), jitter: 0)
    for e: Float in [-1, 1] {
      mesh.box(center: head + s * (e * 0.2 * u) + v * (0.06 * u) + fw * (0.08 * u), right: s, up: v, forward: fw,
               half: Vec3(0.02 * u, 0.04 * u, 0.04 * u), Tone.window, jitter: 0)
      mesh.cylinder(head + v * (0.18 * u) + s * (e * 0.12 * u), head + v * (0.34 * u) + s * (e * 0.2 * u), r0: 0.04 * u,
                    r1: 0, sides: 4, Tone.plaster * 0.9, caps: false)
      for z: Float in [-0.32, 0.32] {
        let hip = c + s * (e * 0.18 * u) + fw * (z * u) - v * (0.2 * u)
        mesh.cylinder(hip, hip - v * (0.32 * u) + fw * (0.05 * u), r0: 0.07 * u, r1: 0.06 * u, sides: 4, white)
      }
    }
  }
}
