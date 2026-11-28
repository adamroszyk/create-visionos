// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// Castle pieces: the windmill, the chapel and the well.

import simd
import PlumeMath

extension CastleBuilder {
  /// A gabled roof whose eaves sit at `c` (centre, eave height), the ridge running along `d` for `length`, `span`
  /// across, rising `rise`, with gable triangles in `gable`.
  mutating func gableRoof(at c: Vec3, along d: Vec3, length w: Float, span dp: Float, rise rh: Float,
                          _ roof: SIMD3<Float>, gable: SIMD3<Float>, overhang: Float = 0.3) {
    let up = CastleMesh.up
    let sv = CastleMesh.right(of: d)
    let ext = d * (w / 2 + overhang * u)
    let ridge = c + up * rh
    for side: Float in [-1, 1] {
      let eave = c + sv * (side * (dp / 2 + overhang * u)) - up * (overhang * u * rh / max(dp / 2, 1e-3))
      let top = [ridge - ext, ridge + ext, eave + ext, eave - ext]
      var n = simd_cross(ext, eave - ridge)
      n = simd_normalize(n.y < 0 ? -n : n)
      mesh.hexahedron(bottom: top.map { $0 - n * (0.14 * u) }, top: top, roof * 0.78, topColor: roof, jitter: 0.06)
    }
    beam(ridge - ext + up * (0.05 * u), ridge + ext + up * (0.05 * u), width: 0.22 * u, depth: 0.22 * u, side: sv,
         roof * 0.7)
    for end: Float in [-1, 1] {
      let e = c + d * (end * w / 2)
      mesh.face([e + sv * (dp / 2), e - sv * (dp / 2), e + up * rh], gable, outward: d * end, jitter: 0)
    }
  }

  /// Where an upright piece stands and how tall it is: the stroke's lowest point under its start, its rise (at
  /// least `minimum`).
  func upright(minimum: Float) -> (base: Vec3, height: Float)? {
    let rise = path.maxY - path.minY
    guard rise > 0.6 * u || path.groundLength > 0.6 * u else { return nil }
    return (Vec3(path.first.x, path.minY, path.first.z), max(rise, minimum))
  }

  // MARK: Windmill

  /// A tapering mill as tall as the stroke, a thatched cap and four lattice sails turned towards the viewer.
  mutating func windmill() {
    guard let (b, H) = upright(minimum: 4 * u) else { return }
    let up = CastleMesh.up
    let toward = -facing
    let side = CastleMesh.right(of: toward)
    let R = min(max(H * 0.17, 1.3 * u), 3.2 * u)
    let n = 8
    let ph = atan2(toward.z, toward.x) - .pi / Float(n)
    let bodyTop = H - R * 0.9
    mesh.prism(base: b - up * (0.2 * u), r0: R * 1.2, r1: R * 1.16, height: 0.6 * u, sides: n, phase: ph, plinth)
    mesh.prism(base: b + up * (0.4 * u), r0: R, r1: R * 0.66, height: bodyTop - 0.4 * u, sides: n, phase: ph, main,
               topCap: false)
    // A gallery ring halfway up, with a rail.
    let gy = bodyTop * 0.45
    let gr = R * (1 - 0.34 * gy / bodyTop)
    mesh.prism(base: b + up * gy, r0: gr * 1.28, r1: gr * 1.28, height: 0.16 * u, sides: n, phase: ph, Tone.wood,
               bottomCap: true)
    for i in 0 ..< n {
      let a = ph + 2 * Float.pi * Float(i) / Float(n)
      let p = b + Vec3(cos(a), 0, sin(a)) * (gr * 1.24) + up * gy
      beam(p, p + up * (0.6 * u), width: 0.07 * u, depth: 0.07 * u, side: up, Tone.darkWood)
    }
    let rail = (0 ... n).map { i -> Vec3 in
      let a = ph + 2 * Float.pi * Float(i) / Float(n)
      return b + Vec3(cos(a), 0, sin(a)) * (gr * 1.24) + up * (gy + 0.6 * u)
    }
    for (p, q) in zip(rail, rail.dropFirst()) {
      beam(p, q, width: 0.07 * u, depth: 0.07 * u, side: up, Tone.darkWood)
    }
    // Door and windows on the side facing the viewer.
    let face0 = b + toward * (R * cos(Float.pi / Float(n)) + 0.03 * u)
    mesh.face(CastleMesh.archOutline(center: face0 + up * (0.4 * u), right: side, width: 0.8 * u, spring: 0.8 * u),
              Tone.darkWood, outward: toward, jitter: 0)
    for f: Float in [0.68, 0.86] {
      let y = bodyTop * f
      let r = R * (1 - 0.34 * y / bodyTop) * cos(Float.pi / Float(n))
      window(at: b + toward * r + up * y, facing: toward, width: 0.36 * u, height: 0.55 * u)
    }
    // The cap: an overhanging ring and a thatched cone.
    let top = b + up * bodyTop
    let capR = R * 0.66 * 1.22
    mesh.prism(base: top - up * (0.1 * u), r0: capR, r1: capR, height: 0.2 * u, sides: n, phase: ph, Tone.darkWood,
               bottomCap: true)
    mesh.cone(base: top + up * (0.1 * u), radius: capR, height: R * 1.25, sides: n, phase: ph, strokeRoof, jitter: 0.08)
    mesh.prism(base: top + up * (0.1 * u + R * 1.25 - 0.05 * u), r0: 0.08 * u, r1: 0, height: 0.5 * u, sides: 4,
               Tone.gold)
    // Sails on a hub sticking out of the cap towards the viewer.
    let hub = top + up * (R * 0.35) + toward * (capR + 0.25 * u)
    mesh.cylinder(hub - toward * (0.9 * u), hub + toward * (0.25 * u), r0: 0.2 * u, r1: 0.2 * u, sides: 6, Tone.darkWood)
    let reach = min(max(H * 0.55, 3 * u), hub.y - b.y - 0.5 * u)
    let turn = stable(70, 0) * .pi / 2
    // Weathered canvas: warm, each sail a little different.
    let cloth = SIMD3<Float>(0.94, 0.86, 0.7)
    for k in 0 ..< 4 {
      let ang = turn + Float(k) * .pi / 2
      let arm = side * cos(ang) + up * sin(ang)
      let across = simd_cross(toward, arm)
      let root = hub + toward * (0.1 * u)
      beam(root, root + arm * reach, width: 0.16 * u, depth: 0.12 * u, side: across, Tone.wood)
      // A lattice sail trailing one side of the spar.
      let w = reach * 0.3
      let s0 = root + arm * (reach * 0.22) - toward * (0.06 * u), s1 = root + arm * (reach * 0.98) - toward * (0.06 * u)
      mesh.doubleFace([s0, s1, s1 + across * w, s0 + across * (w * 0.85)], cloth * (0.88 + 0.14 * stable(71, k)))
      for t: Float in [0.25, 0.5, 0.75, 1.0] {
        let p = s0 + (s1 - s0) * t + toward * (0.03 * u)
        beam(p, p + across * (w * (0.85 + 0.15 * t)), width: 0.05 * u, depth: 0.05 * u, side: arm, Tone.darkWood)
      }
      beam(s0 + across * (w * 0.85) + toward * (0.03 * u), s1 + across * w + toward * (0.03 * u), width: 0.05 * u,
           depth: 0.05 * u, side: toward, Tone.darkWood)
    }
  }

  // MARK: Chapel

  /// A small chapel: a bell tower as tall as the stroke at its start, the nave running back behind it, an apse.
  mutating func chapel() {
    guard let (b, H) = upright(minimum: 7.5 * u) else { return }
    let up = CastleMesh.up
    let nv = facing   // the nave runs away from the viewer
    let sv = CastleMesh.right(of: nv)
    let T: Float = 2.4 * u
    let W: Float = 3.6 * u, L: Float = 6.5 * u, hw: Float = 2.9 * u
    let roof = strokeRoof
    // Nave.
    let naveC = b + nv * (T / 2 + L / 2 - 0.2 * u)
    mesh.block(base: naveC - up * (0.25 * u), forward: nv, width: W + 0.3 * u, depth: L + 0.3 * u, height: 0.55 * u,
               plinth)
    mesh.block(base: naveC + up * (0.3 * u), forward: nv, width: W, depth: L, height: hw - 0.3 * u, main)
    gableRoof(at: naveC + up * hw, along: nv, length: L, span: W, rise: W * 0.62, roof, gable: main)
    for side: Float in [-1, 1] {
      for k in 0 ..< 3 {
        let p = naveC + nv * ((Float(k) - 1) * 1.9 * u) + sv * (side * (W / 2)) + up * (1.6 * u)
        window(at: p, facing: sv * side, width: 0.42 * u, height: 1.1 * u)
      }
      // Buttresses between the windows.
      for k in 0 ..< 4 {
        let p = naveC + nv * ((Float(k) - 1.5) * 1.9 * u) + sv * (side * (W / 2 + 0.2 * u))
        mesh.block(base: p - up * (0.2 * u), forward: sv * side, width: 0.4 * u, depth: 0.5 * u, height: hw * 0.7,
                   trim, topColor: trim * 1.1)
      }
    }
    // Apse: a half-round end with a cone roof.
    let apse = naveC + nv * (L / 2)
    mesh.prism(base: apse - up * (0.2 * u), r0: W * 0.42, r1: W * 0.42, height: hw * 0.85 + 0.2 * u, sides: 10, main)
    mesh.cone(base: apse + up * (hw * 0.85), radius: W * 0.5, height: W * 0.42, sides: 10, roof, jitter: 0.06)
    // Bell tower.
    let bodyH = H * 0.64
    mesh.block(base: b - up * (0.25 * u), forward: nv, width: T + 0.4 * u, depth: T + 0.4 * u, height: 0.7 * u, plinth)
    mesh.block(base: b, forward: nv, width: T, depth: T, height: bodyH, main * 1.03)
    mesh.block(base: b + up * (bodyH * 0.55), forward: nv, width: T + 0.16 * u, depth: T + 0.16 * u, height: 0.16 * u,
               trim, jitter: 0)
    mesh.block(base: b + up * (bodyH - 0.3 * u), forward: nv, width: T + 0.3 * u, depth: T + 0.3 * u, height: 0.3 * u,
               trim, topColor: trim * 1.1, jitter: 0)
    for out in [nv, -nv, sv, -sv] {
      let wall = b + out * (T / 2) + up * (bodyH - 1.3 * u)
      window(at: wall, facing: out, width: 0.6 * u, height: 1.0 * u)
    }
    // Door and a round window under the belfry, on the side facing the viewer.
    let front = b - nv * (T / 2 + 0.03 * u)
    mesh.face(CastleMesh.archOutline(center: front, right: sv, width: 1.0 * u, spring: 1.1 * u), Tone.darkWood,
              outward: -nv, jitter: 0)
    mesh.block(base: front - nv * (0.3 * u) - up * (0.2 * u), forward: -nv, width: 1.5 * u, depth: 0.6 * u,
               height: 0.3 * u, plinth * 1.1)
    if bodyH > 4.5 * u {
      let rose = front + up * (bodyH * 0.72)
      let ring = (0 ..< 10).map { i -> Vec3 in
        let a = 2 * Float.pi * Float(i) / 10
        return rose + sv * (cos(a) * 0.45 * u) + up * (sin(a) * 0.45 * u)
      }
      mesh.face(ring, Tone.gold * 0.85, outward: -nv, jitter: 0)
      mesh.face(ring.map { rose + ($0 - rose) * 0.68 - nv * (0.02 * u) }, Tone.window, outward: -nv, jitter: 0)
    }
    // Spire and a gold cross.
    let spireH = H - bodyH
    let top = b + up * bodyH
    let ph = atan2(nv.z, nv.x) + .pi / 4
    mesh.cone(base: top, radius: T * 0.72, height: spireH - 0.8 * u, sides: 4, phase: ph, roof, jitter: 0.05)
    let apex = top + up * (spireH - 0.85 * u)
    beam(apex, apex + up * (0.9 * u), width: 0.1 * u, depth: 0.1 * u, side: sv, Tone.gold)
    beam(apex + up * (0.6 * u) - sv * (0.28 * u), apex + up * (0.6 * u) + sv * (0.28 * u), width: 0.1 * u,
         depth: 0.1 * u, side: up, Tone.gold)
  }

  // MARK: Well

  /// Stone wells: one where you tap, or one every six modules along a stroke.
  mutating func wells() {
    for (i, st) in stationsAlong(step: 6 * u, jitter: 0.3 * u, kind: 80).enumerated() {
      well(at: st.p, facing: CastleMesh.right(of: st.dir), index: i)
      if mesh.isFull { break }
    }
  }

  mutating func well(at p: Vec3, facing f: Vec3, index i: Int) {
    let up = CastleMesh.up
    let s = CastleMesh.right(of: f)
    let R: Float = 1.05 * u
    let ph = stable(82, i) * .pi
    mesh.prism(base: p - up * (0.15 * u), r0: R, r1: R * 0.98, height: 0.95 * u, sides: 10, phase: ph, main, topCap: false)
    // Stone courses: a darker band and a coping ring.
    mesh.prism(base: p + up * (0.35 * u), r0: R * 1.01, r1: R * 1.01, height: 0.08 * u, sides: 10, phase: ph, trim,
               topCap: false)
    mesh.prism(base: p + up * (0.8 * u), r0: R * 1.1, r1: R * 1.1, height: 0.18 * u, sides: 10, phase: ph, trim * 1.08,
               bottomCap: true, capColor: trim * 1.15)
    let water = SIMD3<Float>(0.16, 0.34, 0.48)
    mesh.face(CastleMesh.ring(p + up * (0.985 * u), R * 0.74, 10, ph), water, outward: up, jitter: 0)
    // Posts, the winch and a little roof.
    for side: Float in [-1, 1] {
      let foot = p + s * (side * R * 0.92) + up * (0.95 * u)
      beam(foot, foot + up * (1.75 * u), width: 0.16 * u, depth: 0.16 * u, side: s, Tone.wood)
    }
    let axle = p + up * (2.25 * u)
    mesh.cylinder(axle - s * (R * 1.05), axle + s * (R * 1.05), r0: 0.12 * u, r1: 0.12 * u, sides: 6, Tone.darkWood)
    let crank = axle + s * (R * 1.05)
    beam(crank, crank - up * (0.4 * u), width: 0.06 * u, depth: 0.06 * u, side: s, Tone.darkSteel)
    beam(crank - up * (0.4 * u), crank - up * (0.4 * u) + s * (0.3 * u), width: 0.06 * u, depth: 0.06 * u, side: up,
         Tone.darkSteel)
    beam(axle, axle - up * (0.75 * u), width: 0.03 * u, depth: 0.03 * u, side: s, Tone.dirt)
    mesh.prism(base: axle - up * (1.1 * u), r0: 0.17 * u, r1: 0.21 * u, height: 0.35 * u, sides: 8, Tone.wood,
               bottomCap: true)
    gableRoof(at: p + up * (2.6 * u), along: s, length: R * 2.1, span: R * 1.6, rise: 0.85 * u,
              pick(Tone.roofs, stable(81, i)), gable: Tone.wood, overhang: 0.2)
    // A pail on the ground beside it.
    let pail = p + f * (R + 0.55 * u) + s * (0.5 * u)
    mesh.prism(base: pail, r0: 0.2 * u, r1: 0.25 * u, height: 0.35 * u, sides: 8, Tone.wood, capColor: water)
  }
}
