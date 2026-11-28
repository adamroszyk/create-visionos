// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// Open water for any theme: the stroke's loop becomes a lake (or a sea, drawn big) with faceted waves in the brush
// colour, pale shallows, a foam line and a sandy shore with pebbles. Ships, wrecks and koi ponds sit in it.

import simd
import PlumeMath

extension CastleBuilder {
  static let waterBuilders: [String: KitBuild] = [
    "lake": { $0.lake() },
  ]

  mutating func lake() {
    guard path.groundLength > 2 * u else { return }
    var poly = path.straightened(spacing: 0.6 * u, tolerance: 0.25 * u)
    if poly.count > 3, simd_length(CastlePath.flat(poly[poly.count - 1] - poly[0])) < 1.2 * u { poly.removeLast() }
    guard poly.count >= 3 else { return }
    let up = CastleMesh.up
    let y0 = poly.map(\.y).reduce(0, +) / Float(poly.count)
    var centre = poly.reduce(.zero, +) / Float(poly.count)
    centre.y = y0
    let edge = poly.map { Vec3($0.x, y0, $0.z) }
    let n = edge.count
    func toward(_ p: Vec3, _ k: Float, _ dy: Float) -> Vec3 { centre + (p - centre) * k + up * dy }
    func outward(_ i: Int) -> Vec3 { CastleMesh.horizontal(edge[i] - centre) }

    // Water: rings shrinking to the centre, each vertex nudged up or down a little so the facets catch the light.
    let deep = main, shallow = main * 0.55 + SIMD3(0.45, 0.5, 0.5)
    let levels: [Float] = [1.0, 0.82, 0.6, 0.36, 0.12]
    let surface: Float = 0.1 * u
    var rings: [[Vec3]] = []
    for (l, k) in levels.enumerated() {
      rings.append(edge.indices.map { i in
        let wave = l == 0 ? 0 : (stable(60 + Int32(l), i) - 0.5) * 0.09 * u
        return toward(edge[i], k, surface + wave)
      })
    }
    for l in 0 ..< rings.count - 1 {
      let t = Float(l) / Float(rings.count - 2)
      let c = shallow * (1 - t) + deep * t
      for i in 0 ..< n {
        let j = (i + 1) % n
        mesh.face([rings[l][i], rings[l][j], rings[l + 1][j]], c, outward: up, jitter: 0.04)
        mesh.face([rings[l][i], rings[l + 1][j], rings[l + 1][i]], c, outward: up, jitter: 0.04)
      }
    }
    let inner = rings[rings.count - 1]
    let mid = centre + up * surface
    for i in 0 ..< n { mesh.face([inner[i], inner[(i + 1) % n], mid], deep, outward: up, jitter: 0.04) }

    // Foam: short white dashes just inside the edge.
    for i in 0 ..< n where stable(70, i) > 0.35 {
      let j = (i + 1) % n
      let a = toward(edge[i], 0.97, surface + 0.02 * u), b = toward(edge[j], 0.97, surface + 0.02 * u)
      let a2 = toward(edge[i], 0.92, surface + 0.02 * u), b2 = toward(edge[j], 0.92, surface + 0.02 * u)
      mesh.face([a, b, b2, a2], SIMD3(0.95, 0.97, 0.98), outward: up, jitter: 0)
    }

    // Shore: a sandy bank sloping out from the water's edge, and pebbles on it.
    let sand = SIMD3<Float>(0.9, 0.82, 0.62)
    let lip = edge.indices.map { edge[$0] + up * (0.16 * u) }
    let outer = edge.indices.map { i in edge[i] + outward(i) * ((0.7 + 0.4 * stable(71, i)) * u) }
    for i in 0 ..< n {
      let j = (i + 1) % n
      mesh.face([lip[i], lip[j], edge[j] + up * surface, edge[i] + up * surface], sand * 0.9, outward: -outward(i), jitter: 0)
      mesh.face([outer[i], outer[j], lip[j], lip[i]], sand, outward: up + outward(i) * 0.3, jitter: 0.06)
      if stable(72, i) > 0.55 {
        let p = (lip[i] + outer[i]) / 2 + up * (0.02 * u)
        mesh.ball(center: p, radius: (0.12 + 0.1 * stable(73, i)) * u, sides: 5, phase: stable(74, i) * 3, Tone.rock)
      }
    }
  }
}
