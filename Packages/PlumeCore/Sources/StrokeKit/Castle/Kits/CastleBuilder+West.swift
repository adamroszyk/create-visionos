// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// Wild West pieces: a main street of false-front buildings, a steam train on its track, a railroad, a water tower,
// a windpump, covered wagons, cacti and red-rock mesas. The brush colour paints each piece's main surface
// (clapboard, boiler, ties, tank, blades, canvas, cactus, rock); trim comes from WestTone.

import simd
import PlumeMath

extension CastleBuilder {
  static let westBuilders: [String: KitBuild] = [
    "westStreet": { $0.westStreet() },
    "westTrain": { $0.westTrain() },
    "westRailroad": { $0.westRailroad() },
    "westWaterTower": { $0.westWaterTower() },
    "westWindpump": { $0.westWindpump() },
    "westWagon": { $0.westWagons() },
    "westCactus": { $0.westCacti() },
    "westMesa": { $0.westMesa() },
  ]

  enum WestTone {
    static let weathered = SIMD3<Float>(0.58, 0.45, 0.33)
    static let iron = SIMD3<Float>(0.17, 0.17, 0.19)
    static let red = SIMD3<Float>(0.72, 0.17, 0.12)
    static let blue = SIMD3<Float>(0.24, 0.40, 0.62)
    static let sand = SIMD3<Float>(0.86, 0.72, 0.52)
    static let ballast = SIMD3<Float>(0.56, 0.52, 0.47)
    static let cream = SIMD3<Float>(0.95, 0.90, 0.76)
    static let smoke = SIMD3<Float>(0.90, 0.90, 0.92)
    static let water = SIMD3<Float>(0.22, 0.45, 0.62)
    static let sage = SIMD3<Float>(0.55, 0.62, 0.45)
    /// Sign boards: cream, oxblood, bottle green, mustard, sky.
    static let signs: [SIMD3<Float>] = [
      SIMD3(0.94, 0.88, 0.70), SIMD3(0.56, 0.16, 0.14), SIMD3(0.20, 0.38, 0.27), SIMD3(0.87, 0.64, 0.22),
      SIMD3(0.36, 0.55, 0.70),
    ]
    /// Railway cars: red, green, mustard, brown.
    static let cars: [SIMD3<Float>] = [
      SIMD3(0.64, 0.20, 0.15), SIMD3(0.24, 0.42, 0.30), SIMD3(0.84, 0.62, 0.26), SIMD3(0.48, 0.30, 0.20),
    ]
  }

  /// Items along the stroke every `step`; a tap gives one heading across the view (so its side shows).
  func westStations(step: Float, jitter: Float, kind: Int32) -> [(p: Vec3, dir: Vec3)] {
    guard path.groundLength > 0.3 * u else { return [(path.first, CastleMesh.right(of: facing))] }
    return stationsAlong(step: step, jitter: jitter, kind: kind)
  }

  // MARK: Main street

  /// False-front buildings down the street: saloon, general store, sheriff, bank and hotel, fronts to the right.
  mutating func westStreet() {
    let total = path.groundLength
    guard total > 1.5 * u else { return }
    let pts = path.resampled(spacing: 0.5 * u)
    var s0: Float = 0
    var i = 0
    while s0 < total - 1.2 * u {
      var w = 2.9 * u + 1.3 * u * stable(2000, i)
      if s0 + w > total { if i == 0 { w = total } else { break } }
      let pa = Self.point(along: pts, at: s0), pb = Self.point(along: pts, at: s0 + w)
      westBuilding(at: (pa + pb) / 2, along: CastleMesh.horizontal(pb - pa), width: w, index: i)
      s0 += w + 0.3 * u
      i += 1
      if mesh.isFull { break }
    }
  }

  /// A window with a pale frame and a cross of glazing bars, centred at `c` on a wall facing `out`.
  mutating func westWindow(at c: Vec3, facing out: Vec3, width w: Float, height h: Float, frame: SIMD3<Float>,
                           bars: Bool = false) {
    let up = CastleMesh.up
    let o = CastleMesh.horizontal(out)
    let r = CastleMesh.right(of: o)
    mesh.block(base: c - up * (h / 2 + 0.1 * u), forward: o, width: w + 0.2 * u, depth: 0.06 * u, height: h + 0.2 * u,
               frame, jitter: 0)
    mesh.block(base: c - up * (h / 2), forward: o, width: w, depth: 0.1 * u, height: h, Tone.window, jitter: 0)
    let f = c + o * (0.06 * u)
    if bars {
      for x: Float in [-0.25, 0, 0.25] {
        beam(f + r * (x * w) - up * (h / 2), f + r * (x * w) + up * (h / 2), width: 0.05 * u, depth: 0.04 * u,
             side: r, WestTone.iron)
      }
    } else {
      beam(f - up * (h / 2), f + up * (h / 2), width: 0.05 * u, depth: 0.03 * u, side: r, frame)
      beam(f - r * (w / 2), f + r * (w / 2), width: 0.05 * u, depth: 0.03 * u, side: up, frame)
    }
    // A sill.
    mesh.block(base: c - up * (h / 2 + 0.16 * u) + o * (0.05 * u), forward: o, width: w + 0.3 * u, depth: 0.16 * u,
               height: 0.08 * u, frame * 0.9, jitter: 0)
  }

  mutating func westBuilding(at c: Vec3, along d: Vec3, width w: Float, index i: Int) {
    let up = CastleMesh.up
    let sv = CastleMesh.right(of: d)
    // 0 saloon, 1 general store, 2 sheriff, 3 bank, 4 hotel.
    let kind = (i + Int(stable(2001, 0) * 5)) % 5
    let tall = kind == 0 || kind == 4
    let dp = 3.0 * u + 0.7 * u * stable(2002, i)
    let hw = (tall ? 4.6 : 2.9) * u + 0.4 * u * stable(2003, i)
    let wall = main * (0.9 + 0.16 * stable(2004, i))
    let trimC = stable(2005, i) < 0.5 ? WestTone.cream : wall * 0.62
    let back = c - sv * (dp / 2)
    // Footing, body and a low gable roof hidden behind the false front.
    mesh.block(base: back - up * (0.3 * u), forward: sv, width: w + 0.1 * u, depth: dp + 0.1 * u, height: 0.45 * u,
               WestTone.weathered * 0.8)
    mesh.block(base: back + up * (0.15 * u), forward: sv, width: w - 0.1 * u, depth: dp, height: hw - 0.15 * u, wall)
    gableRoof(at: back + up * hw, along: sv, length: dp - 0.2 * u, span: w - 0.1 * u, rise: 0.7 * u,
              Tone.darkWood * 1.1, gable: wall, overhang: 0.12)
    // The false front: taller than the roof, with clapboard lines, corner boards and a cornice.
    let fh = hw + 1.0 * u + 0.6 * u * stable(2006, i)
    let fc = c - sv * (0.12 * u)
    mesh.block(base: fc - up * (0.2 * u), forward: sv, width: w, depth: 0.24 * u, height: fh + 0.2 * u, wall * 1.04)
    let front = c
    var y: Float = 0.75 * u
    while y < fh - 0.3 * u {
      mesh.block(base: front + up * y, forward: sv, width: w - 0.1 * u, depth: 0.04 * u, height: 0.05 * u, wall * 0.78,
                 jitter: 0)
      y += 0.42 * u
    }
    for x: Float in [-1, 1] {
      mesh.block(base: front + d * (x * (w / 2 - 0.08 * u)) - up * (0.2 * u), forward: sv, width: 0.18 * u,
                 depth: 0.1 * u, height: fh + 0.2 * u, trimC, jitter: 0)
    }
    let shape = Int(stable(2007, i) * 3)
    let top = fc + up * fh
    mesh.block(base: top - up * (0.18 * u), forward: sv, width: w + 0.3 * u, depth: 0.46 * u, height: 0.2 * u, trimC)
    if shape == 1 {
      // Stepped: a raised middle panel with its own cap.
      mesh.block(base: top, forward: sv, width: w * 0.5, depth: 0.24 * u, height: 0.6 * u, wall * 1.04)
      mesh.block(base: top + up * (0.58 * u), forward: sv, width: w * 0.5 + 0.25 * u, depth: 0.4 * u,
                 height: 0.16 * u, trimC)
    } else if shape == 2 {
      // A pediment.
      let a = top - d * (w / 2), b = top + d * (w / 2), apex = top + up * (0.75 * u)
      for z: Float in [-1, 1] {
        let o = sv * (z * 0.12 * u)
        mesh.face([a + o, b + o, apex + o], wall * 1.04, outward: sv * z, jitter: 0)
      }
      for (p, q) in [(a, apex), (apex, b)] {
        let n = simd_normalize(simd_cross(q - p, sv))
        let out = simd_dot(n, up) > 0 ? n : -n
        mesh.face([p - sv * (0.12 * u), q - sv * (0.12 * u), q + sv * (0.12 * u), p + sv * (0.12 * u)], trimC,
                  outward: out, jitter: 0)
      }
    }
    // The sign board with lettering.
    let sign = pick(WestTone.signs, stable(2008, i))
    let ink = sign.x + sign.y + sign.z > 2.1 ? Tone.window : WestTone.cream
    let signY = tall ? fh - 1.25 * u : hw + 0.05 * u
    let sw = w * 0.78
    mesh.block(base: front + sv * (0.02 * u) + up * signY, forward: sv, width: sw, depth: 0.1 * u, height: 0.8 * u,
               sign, jitter: 0)
    mesh.block(base: front + sv * (0.04 * u) + up * (signY - 0.06 * u), forward: sv, width: sw + 0.14 * u,
               depth: 0.06 * u, height: 0.92 * u, ink * 0.9, jitter: 0)
    let letters = max(3, Int(sw / (0.34 * u)) - 1)
    for k in 0 ..< letters {
      let x = (Float(k) - Float(letters - 1) / 2) * 0.3 * u
      let lh = (0.26 + 0.1 * stable(2009, i * 16 + k)) * u
      mesh.block(base: front + sv * (0.1 * u) + d * x + up * (signY + 0.4 * u - lh / 2), forward: sv, width: 0.17 * u,
                 depth: 0.03 * u, height: lh, ink, jitter: 0)
    }
    // Boardwalk.
    mesh.block(base: front + sv * (0.8 * u) - up * (0.1 * u), forward: sv, width: w + 0.02 * u, depth: 1.6 * u,
               height: 0.36 * u, Tone.wood, topColor: Tone.wood * 1.12)
    let deck = front + up * (0.26 * u)
    for k in 0 ..< 3 {
      let p = deck + sv * ((0.35 + 0.45 * Float(k)) * u)
      mesh.block(base: p, forward: sv, width: w, depth: 0.03 * u, height: 0.012 * u, Tone.darkWood, jitter: 0)
    }
    // Door: swinging half doors on the saloon, a plain one elsewhere.
    let doorX = kind == 0 || kind == 3 ? 0 : (stable(2010, i) - 0.5) * (w - 1.8 * u)
    let door = front + d * doorX + sv * (0.02 * u)
    mesh.block(base: door + up * (0.26 * u), forward: sv, width: 0.95 * u, depth: 0.06 * u, height: 1.75 * u,
               Tone.window, jitter: 0)
    mesh.block(base: door + up * (2.0 * u), forward: sv, width: 1.15 * u, depth: 0.1 * u, height: 0.14 * u, trimC,
               jitter: 0)
    if kind == 0 {
      for x: Float in [-1, 1] {
        let hinge = door + d * (x * 0.46 * u) + up * (0.75 * u)
        let swing = simd_normalize(-d * x + sv * 0.45)
        beam(hinge + swing * (0.01 * u), hinge + swing * (0.44 * u), width: 0.06 * u, depth: 0.7 * u, side: up,
             Tone.wood * 1.25)
      }
    } else {
      mesh.block(base: door + up * (0.3 * u) + sv * (0.02 * u), forward: sv, width: 0.8 * u, depth: 0.04 * u,
                 height: 1.65 * u, kind == 3 ? WestTone.iron : Tone.darkWood, jitter: 0)
    }
    // Ground-floor windows either side of the door.
    for x: Float in [-1, 1] {
      let wx = doorX + x * (0.62 * u + 0.55 * u)
      guard abs(wx) < w / 2 - 0.6 * u else { continue }
      westWindow(at: front + d * wx + sv * (0.02 * u) + up * (1.35 * u), facing: sv, width: 0.75 * u,
                 height: 1.0 * u, frame: trimC, bars: kind == 2 || kind == 3)
    }
    // Porch roof on posts, or a balcony with a railing for two-storey buildings.
    let ph: Float = 2.35 * u
    let edge: Float = 1.5 * u
    let posts: [Float] = w > 3.6 * u ? [-1, 0, 1] : [-1, 1]
    for x in posts {
      let p = front + sv * edge + d * (x * (w / 2 - 0.16 * u)) + up * (0.25 * u)
      beam(p, p + up * (ph - 0.25 * u), width: 0.13 * u, depth: 0.13 * u, side: d, Tone.wood * 1.05)
    }
    let inner = front + up * (tall ? ph + 0.02 * u : ph + 0.42 * u)
    let outer = front + sv * (edge + 0.2 * u) + up * ph
    let hd = d * (w / 2 + 0.05 * u)
    let roofTop = [inner - hd, inner + hd, outer + hd, outer - hd]
    mesh.hexahedron(bottom: roofTop.map { $0 - up * (0.14 * u) }, top: roofTop, Tone.darkWood * 1.15,
                    topColor: tall ? Tone.wood : Tone.darkWood * 1.3)
    if tall {
      // Balcony rail, upper windows.
      let railY = ph + 0.75 * u
      for k in 0 ... Int(w / (0.4 * u)) {
        let x = -w / 2 + 0.1 * u + Float(k) * 0.4 * u
        guard x < w / 2 else { break }
        let p = front + sv * (edge + 0.05 * u) + d * x + up * ph
        beam(p, p + up * (0.75 * u), width: 0.06 * u, depth: 0.06 * u, side: d, trimC)
      }
      beam(outer - hd + up * railY - up * ph - sv * (0.15 * u), outer + hd + up * railY - up * ph - sv * (0.15 * u),
           width: 0.1 * u, depth: 0.1 * u, side: up, trimC)
      let nWin = max(1, Int((w - 0.6 * u) / (1.15 * u)))
      for k in 0 ..< nWin {
        let x = (Float(k) - Float(nWin - 1) / 2) * 1.15 * u
        westWindow(at: front + d * x + sv * (0.02 * u) + up * (ph + 1.05 * u), facing: sv, width: 0.6 * u,
                   height: 0.95 * u, frame: trimC)
      }
    }
    // What stands out front.
    switch kind {
    case 0:
      // A hitching rail and a water trough.
      let rail = front + sv * (2.1 * u)
      for x: Float in [-0.9, 0.9] {
        beam(rail + d * (x * u) - up * (0.1 * u), rail + d * (x * u) + up * (1.0 * u), width: 0.12 * u, depth: 0.12 * u,
             side: d, Tone.wood)
      }
      beam(rail - d * (1.05 * u) + up * (0.95 * u), rail + d * (1.05 * u) + up * (0.95 * u), width: 0.1 * u,
           depth: 0.1 * u, side: up, Tone.wood * 1.1)
      mesh.block(base: rail + sv * (0.45 * u) - up * (0.05 * u), forward: sv, width: 1.4 * u, depth: 0.5 * u,
                 height: 0.45 * u, Tone.darkWood, topColor: WestTone.water)
    case 1:
      // Barrels and crates on the boardwalk.
      for k in 0 ..< 3 {
        let x = (Float(k) - 1) * 0.55 * u + (w / 2 - 1.0 * u) * (stable(2011, i) < 0.5 ? 1 : -1) * 0.8
        let p = deck + sv * (0.75 * u) + d * x
        if k == 1 {
          mesh.block(base: p, forward: d, width: 0.5 * u, depth: 0.5 * u, height: 0.45 * u, Tone.wood * 1.2)
          mesh.block(base: p + up * (0.45 * u), forward: d.rotatedQuarter(0.3), width: 0.4 * u, depth: 0.4 * u,
                     height: 0.35 * u, Tone.wood * 1.05)
        } else {
          mesh.prism(base: p, r0: 0.22 * u, r1: 0.25 * u, height: 0.32 * u, sides: 8, Tone.wood * 0.95, topCap: false)
          mesh.prism(base: p + up * (0.32 * u), r0: 0.25 * u, r1: 0.22 * u, height: 0.32 * u, sides: 8, Tone.wood * 0.95,
                     capColor: Tone.wood * 1.15)
          mesh.prism(base: p + up * (0.3 * u), r0: 0.26 * u, r1: 0.26 * u, height: 0.05 * u, sides: 8, WestTone.iron,
                     topCap: false)
        }
      }
    case 2:
      // A gold star on the front and a bench.
      westStar(at: front + sv * (0.05 * u) + up * (signY - 0.55 * u) + d * (w * 0.33 * (doorX > 0 ? -1 : 1)),
               facing: sv, radius: 0.42 * u)
      let bench = deck + sv * (0.45 * u) + d * (doorX > 0 ? -0.9 * u : 0.9 * u)
      mesh.block(base: bench + up * (0.4 * u), forward: sv, width: 1.2 * u, depth: 0.35 * u, height: 0.08 * u, Tone.wood)
      for x: Float in [-0.5, 0.5] {
        mesh.block(base: bench + d * (x * u), forward: sv, width: 0.08 * u, depth: 0.3 * u, height: 0.4 * u,
                   Tone.darkWood)
      }
    default:
      break
    }
  }

  /// A five-pointed star lying on a wall that faces `out`.
  mutating func westStar(at c: Vec3, facing out: Vec3, radius r: Float) {
    let o = CastleMesh.horizontal(out)
    let side = CastleMesh.right(of: o)
    let up = CastleMesh.up
    func pt(_ k: Int, _ rr: Float) -> Vec3 {
      let a = Float.pi / 2 + Float(k) * Float.pi / 5
      return c + side * (cos(a) * rr) + up * (sin(a) * rr)
    }
    let inner = (0 ..< 5).map { pt($0 * 2 + 1, r * 0.42) }
    mesh.face(inner, Tone.gold, outward: o, jitter: 0)
    for k in 0 ..< 5 {
      mesh.face([inner[(k + 4) % 5], pt(k * 2, r), inner[k]], Tone.gold * 1.05, outward: o, jitter: 0)
    }
  }

  // MARK: Railroad

  /// Ballast, ties and two rails along `pts` (headings `dirs`). Rails sit 0.38 modules up.
  mutating func westTrack(_ pts: [Vec3], _ dirs: [Vec3], kind: Int32) {
    guard pts.count >= 2 else { return }
    let up = CastleMesh.up
    func side(_ i: Int) -> Vec3 { CastleMesh.right(of: dirs[i]) }
    // The ballast bed: a flat top and sloped shoulders, as strips between neighbouring points.
    for i in 0 ..< pts.count - 1 {
      let a = pts[i], b = pts[i + 1]
      let sa = side(i), sb = side(i + 1)
      let g = WestTone.ballast * (0.92 + 0.12 * stable(kind, i))
      strip(a - sa * (1.3 * u) + up * (0.12 * u), b - sb * (1.3 * u) + up * (0.12 * u), b + sb * (1.3 * u) + up * (0.12 * u),
            a + sa * (1.3 * u) + up * (0.12 * u), g, outward: up)
      for z: Float in [-1, 1] {
        let ia = a + sa * (z * 1.3 * u) + up * (0.12 * u), ib = b + sb * (z * 1.3 * u) + up * (0.12 * u)
        let oa = a + sa * (z * 1.85 * u) - up * (0.1 * u), ob = b + sb * (z * 1.85 * u) - up * (0.1 * u)
        strip(ia, ib, ob, oa, g * 0.82, outward: sa * z + up)
      }
    }
    // Ties in the brush colour.
    for (i, p) in pts.enumerated() {
      let tone = main * (0.82 + 0.24 * stable(kind + 1, i))
      let skew = (stable(kind + 2, i) - 0.5) * 0.12
      let d = simd_normalize(dirs[i] + side(i) * skew)
      mesh.block(base: p + up * (0.1 * u), forward: d, width: 2.15 * u, depth: 0.28 * u, height: 0.15 * u, tone,
                 jitter: 0.03)
      if mesh.isFull { return }
    }
    // Two continuous rails that bend with the curve, on tie plates.
    for z: Float in [-1, 1] {
      for i in 0 ..< pts.count - 1 {
        let ca = pts[i] + side(i) * (z * 0.72 * u), cb = pts[i + 1] + side(i + 1) * (z * 0.72 * u)
        let ha = side(i) * (0.07 * u), hb = side(i + 1) * (0.07 * u)
        let lo = up * (0.25 * u), hi = up * (0.4 * u)
        mesh.hexahedron(bottom: [ca - ha + lo, cb - hb + lo, cb + hb + lo, ca + ha + lo],
                        top: [ca - ha + hi, cb - hb + hi, cb + hb + hi, ca + ha + hi], Tone.darkSteel,
                        topColor: Tone.steel * 1.15, jitter: 0)
      }
      for (i, p) in pts.enumerated() {
        mesh.block(base: p + side(i) * (z * 0.72 * u) + up * (0.24 * u), forward: dirs[i], width: 0.26 * u,
                   depth: 0.2 * u, height: 0.02 * u, WestTone.iron, jitter: 0)
      }
    }
  }

  /// A track along the stroke with telegraph poles beside it.
  mutating func westRailroad() {
    guard path.groundLength > 0.5 * u else { return }
    let pts = path.resampled(spacing: 0.6 * u)
    let dirs = Self.headings(pts)
    westTrack(pts, dirs, kind: 2100)
    // Telegraph poles on the left, wires sagging between them.
    let up = CastleMesh.up
    let stations = CastlePath.stations(along: pts, step: 7 * u, start: 1.5 * u)
    var tops: [(Vec3, Vec3)] = []
    for st in stations {
      let s = CastleMesh.right(of: st.dir)
      let foot = st.p - s * (2.6 * u)
      let h: Float = 3.8 * u
      mesh.prism(base: foot - up * (0.1 * u), r0: 0.12 * u, r1: 0.09 * u, height: h + 0.1 * u, sides: 5, Tone.wood * 0.9)
      beam(foot + up * (h - 0.35 * u) - s * (0.6 * u), foot + up * (h - 0.35 * u) + s * (0.6 * u), width: 0.1 * u,
           depth: 0.12 * u, side: up, Tone.wood * 0.85)
      for x: Float in [-0.45, 0.45] {
        mesh.prism(base: foot + up * (h - 0.29 * u) + s * (x * u), r0: 0.05 * u, r1: 0.03 * u, height: 0.14 * u,
                   sides: 4, SIMD3(0.45, 0.72, 0.62))
      }
      tops.append((foot + up * (h - 0.15 * u), s))
    }
    for (a, b) in zip(tops, tops.dropFirst()) {
      for x: Float in [-0.45, 0.45] {
        let p = a.0 + a.1 * (x * u), q = b.0 + b.1 * (x * u)
        let mid = (p + q) / 2 - up * (0.35 * u)
        beam(p, mid, width: 0.025 * u, depth: 0.025 * u, side: up, WestTone.iron)
        beam(mid, q, width: 0.025 * u, depth: 0.025 * u, side: up, WestTone.iron)
      }
    }
  }

  // MARK: Steam train

  /// A train on its own track: the engine at the end of the stroke, then the tender, coaches and a caboose
  /// following the curve back to where you started. A tap gives an engine and tender side-on.
  mutating func westTrain() {
    let up = CastleMesh.up
    let total = path.groundLength
    let tap = total < 1.0 * u
    var pts: [Vec3]
    if tap {
      let d = CastleMesh.right(of: facing)
      pts = (0 ... 16).map { path.first + d * ((Float($0) - 9) * 0.6 * u) }
    } else {
      pts = path.resampled(spacing: 0.6 * u)
      // Run the track on a little beyond both ends.
      let d0 = CastleMesh.horizontal(pts[1] - pts[0]), d1 = CastleMesh.horizontal(pts[pts.count - 1] - pts[pts.count - 2])
      let a = pts[0], b = pts[pts.count - 1]
      pts = [a - d0 * (1.2 * u), a - d0 * (0.6 * u)] + pts + [b + d1 * (0.6 * u), b + d1 * (1.2 * u)]
    }
    westTrack(pts, Self.headings(pts), kind: 2120)
    let rail = up * (0.4 * u)
    // Vehicles from the front of the train backwards.
    let lengths: [Float] = [5.4 * u, 2.9 * u, 4.4 * u]
    let route = tap ? pts : path.resampled(spacing: 0.3 * u)
    var front: Float = tap ? 9.6 * u : total
    var cars: [(Vec3, Vec3)] = []
    while cars.count < 10 {
      let len = lengths[min(cars.count, 2)]
      if cars.count >= 1 && front - len < -0.3 * u { break }
      if tap && cars.count >= 2 { break }
      let p = Self.point(along: route, at: front), q = Self.point(along: route, at: front - len)
      cars.append(((p + q) / 2 + rail, CastleMesh.horizontal(p - q)))
      front -= len + 0.35 * u
    }
    for (k, car) in cars.enumerated() {
      switch k {
      case 0: westLocomotive(at: car.0, heading: car.1)
      case 1: westTender(at: car.0, heading: car.1)
      default:
        if k == cars.count - 1 && k >= 3 {
          westCoach(at: car.0, heading: car.1, index: k, caboose: true)
        } else {
          westCoach(at: car.0, heading: car.1, index: k, caboose: false)
        }
      }
      if mesh.isFull { break }
    }
  }

  /// Wheels on both sides at `x` along the car (modules), radius `r`.
  mutating func westWheels(_ c: Vec3, _ d: Vec3, x: Float, radius r: Float, _ color: SIMD3<Float>) {
    let s = CastleMesh.right(of: d)
    for z: Float in [-1, 1] {
      mesh.wheel(center: c + d * (x * u) + s * (z * 0.78 * u) + CastleMesh.up * r, axle: s, radius: r,
                 width: 0.13 * u, color, hub: Tone.darkSteel)
    }
  }

  mutating func westLocomotive(at c: Vec3, heading d: Vec3) {
    let up = CastleMesh.up
    let s = CastleMesh.right(of: d)
    let k = u
    func at(_ x: Float, _ y: Float, _ z: Float = 0) -> Vec3 { c + d * (x * k) + up * (y * k) + s * (z * k) }
    let boiler = main
    let brass = Tone.gold * 0.95
    // Frame, running boards, wheels and rods.
    mesh.block(base: at(-0.2, 0.55), forward: d, width: 1.25 * k, depth: 4.9 * k, height: 0.32 * k, WestTone.iron)
    for z: Float in [-1, 1] {
      mesh.block(base: at(0.4, 0.95, z * 0.72), forward: d, width: 0.32 * k, depth: 2.9 * k, height: 0.06 * k,
                 WestTone.iron * 1.4, jitter: 0)
    }
    for x: Float in [-1.0, 0.45] { westWheels(c, d, x: x, radius: 0.66 * k, WestTone.red) }
    westWheels(c, d, x: 1.7, radius: 0.34 * k, WestTone.red)
    for z: Float in [-1, 1] {
      beam(at(-1.0, 0.5, z * 0.88), at(0.45, 0.5, z * 0.88), width: 0.06 * k, depth: 0.12 * k, side: up, Tone.steel)
      beam(at(0.45, 0.5, z * 0.9), at(1.6, 0.95, z * 0.9), width: 0.05 * k, depth: 0.1 * k, side: up, Tone.steel)
      mesh.cylinder(at(1.35, 1.0, z * 0.72), at(2.05, 1.0, z * 0.72), r0: 0.24 * k, r1: 0.24 * k, sides: 8,
                    Tone.darkSteel, capColor: Tone.steel)
    }
    // Boiler with brass bands, smokebox and a headlamp.
    mesh.cylinder(at(-0.95, 1.55), at(1.95, 1.55), r0: 0.62 * k, r1: 0.62 * k, sides: 10, boiler, capColor: boiler * 0.8)
    for x: Float in [-0.25, 0.6, 1.45] {
      mesh.cylinder(at(x, 1.55), at(x + 0.09, 1.55), r0: 0.645 * k, r1: 0.645 * k, sides: 10, brass, caps: false)
    }
    mesh.cylinder(at(1.95, 1.55), at(2.45, 1.55), r0: 0.66 * k, r1: 0.66 * k, sides: 10, WestTone.iron,
                  capColor: WestTone.iron * 1.5)
    mesh.block(base: at(2.25, 2.2), forward: d, width: 0.42 * k, depth: 0.38 * k, height: 0.42 * k, WestTone.iron * 1.6)
    mesh.block(base: at(2.45, 2.28), forward: d, width: 0.28 * k, depth: 0.03 * k, height: 0.26 * k,
               SIMD3(1.0, 0.86, 0.4), jitter: 0)
    // A balloon smokestack, domes and a bell.
    let stack = at(1.95, 2.1)
    mesh.prism(base: stack, r0: 0.17 * k, r1: 0.2 * k, height: 0.5 * k, sides: 8, WestTone.iron * 1.3, topCap: false)
    mesh.prism(base: stack + up * (0.5 * k), r0: 0.22 * k, r1: 0.55 * k, height: 0.55 * k, sides: 8, WestTone.iron * 1.2,
               topCap: false, bottomCap: true)
    mesh.prism(base: stack + up * (1.05 * k), r0: 0.55 * k, r1: 0.42 * k, height: 0.2 * k, sides: 8, WestTone.iron,
               capColor: Tone.window)
    for (x, r) in [(Float(0.75), Float(0.28)), (-0.15, 0.24)] {
      mesh.prism(base: at(x, 2.05), r0: r * k, r1: r * 0.92 * k, height: 0.32 * k, sides: 8, x > 0 ? brass : boiler,
                 topCap: false)
      mesh.prism(base: at(x, 2.37), r0: r * 0.92 * k, r1: r * 0.3 * k, height: 0.16 * k, sides: 8, brass)
    }
    mesh.prism(base: at(1.3, 2.18), r0: 0.18 * k, r1: 0.11 * k, height: 0.24 * k, sides: 8, brass, capColor: brass)
    beam(at(1.3, 2.1), at(1.3, 2.18), width: 0.05 * k, depth: 0.05 * k, side: s, brass)
    // The cab.
    mesh.block(base: at(-1.75, 0.85), forward: d, width: 1.5 * k, depth: 1.7 * k, height: 2.0 * k, boiler * 0.82)
    mesh.block(base: at(-1.75, 1.3), forward: d, width: 1.52 * k, depth: 1.72 * k, height: 0.08 * k, brass, jitter: 0)
    for z: Float in [-1, 1] {
      mesh.block(base: at(-1.75, 1.85, z * 0.71), forward: s * z, width: 0.95 * k, depth: 0.06 * k, height: 0.65 * k,
                 Tone.window, jitter: 0)
    }
    for z: Float in [-0.42, 0.42] {
      mesh.block(base: at(-0.9, 2.05, z), forward: d, width: 0.42 * k, depth: 0.06 * k, height: 0.42 * k, Tone.window,
                 jitter: 0)
    }
    mesh.block(base: at(-1.8, 2.85), forward: d, width: 1.75 * k, depth: 2.1 * k, height: 0.14 * k, WestTone.iron * 1.3)
    // Cowcatcher.
    let cb = [at(2.35, 0.12, -0.78), at(3.0, 0.12, -0.12), at(3.0, 0.12, 0.12), at(2.35, 0.12, 0.78)]
    let ct = [at(2.35, 0.8, -0.78), at(2.48, 0.8, -0.1), at(2.48, 0.8, 0.1), at(2.35, 0.8, 0.78)]
    mesh.hexahedron(bottom: cb, top: ct, WestTone.red * 0.9, bottomFace: true, topColor: WestTone.iron)
    // Smoke puffing from the stack, drifting back.
    for j in 0 ..< 3 {
      let f = Float(j)
      let p = stack + up * ((1.75 + 0.6 * f) * k) - d * ((0.35 + 0.6 * f) * k) + s * ((stable(2130, j) - 0.5) * 0.3 * k)
      mesh.ball(center: p, radius: (0.32 + 0.12 * f) * k, sides: 6, phase: f, WestTone.smoke * (1 - 0.05 * f))
    }
  }

  mutating func westTender(at c: Vec3, heading d: Vec3) {
    let up = CastleMesh.up
    let s = CastleMesh.right(of: d)
    for x: Float in [-0.85, 0.85] { westWheels(c, d, x: x, radius: 0.36 * u, WestTone.red) }
    mesh.block(base: c + up * (0.45 * u), forward: d, width: 1.25 * u, depth: 2.6 * u, height: 0.3 * u, WestTone.iron)
    mesh.block(base: c + up * (0.75 * u), forward: d, width: 1.55 * u, depth: 2.7 * u, height: 1.05 * u, main * 0.82)
    mesh.block(base: c + up * (1.15 * u), forward: d, width: 1.57 * u, depth: 2.72 * u, height: 0.07 * u, Tone.gold,
               jitter: 0)
    // A stack of logs.
    for row in 0 ..< 3 {
      let n = 4 - row
      for j in 0 ..< n {
        let z = (Float(j) - Float(n - 1) / 2) * 0.32 * u
        let y = (1.95 + Float(row) * 0.27) * u
        let p = c + up * y + s * z
        mesh.cylinder(p - d * (1.15 * u), p + d * (1.15 * u), r0: 0.15 * u, r1: 0.15 * u, sides: 6,
                      Tone.wood * (0.85 + 0.3 * stable(2131, row * 4 + j)), capColor: Tone.wood * 1.45)
      }
    }
  }

  mutating func westCoach(at c: Vec3, heading d: Vec3, index i: Int, caboose: Bool) {
    let up = CastleMesh.up
    let s = CastleMesh.right(of: d)
    let color = caboose ? WestTone.red : pick(WestTone.cars, stable(2140, i))
    let len: Float = caboose ? 3.4 * u : 4.2 * u
    for x: Float in [-1.45, -0.85, 0.85, 1.45] { westWheels(c, d, x: x * (caboose ? 0.8 : 1), radius: 0.32 * u, Tone.darkSteel) }
    mesh.block(base: c + up * (0.45 * u), forward: d, width: 1.2 * u, depth: len - 0.2 * u, height: 0.35 * u,
               WestTone.iron)
    mesh.block(base: c + up * (0.8 * u), forward: d, width: 1.5 * u, depth: len - 0.7 * u, height: 1.55 * u, color)
    // Ends: platforms with a rail.
    for x: Float in [-1, 1] {
      let e = c + d * (x * (len / 2 - 0.2 * u))
      mesh.block(base: e + up * (0.8 * u), forward: d, width: 1.5 * u, depth: 0.4 * u, height: 0.08 * u, Tone.darkWood)
      beam(e + up * (1.4 * u) - s * (0.7 * u), e + up * (1.4 * u) + s * (0.7 * u), width: 0.05 * u, depth: 0.05 * u,
           side: up, WestTone.iron)
      for z: Float in [-0.7, 0.7] {
        beam(e + up * (0.88 * u) + s * (z * u), e + up * (1.4 * u) + s * (z * u), width: 0.05 * u, depth: 0.05 * u,
             side: d, WestTone.iron)
      }
    }
    // Windows and a gold stripe along both sides.
    let n = caboose ? 2 : 5
    for z: Float in [-1, 1] {
      mesh.block(base: c + up * (1.15 * u) + s * (z * 0.75 * u), forward: s * z, width: len - 0.75 * u,
                 depth: 0.03 * u, height: 0.07 * u, Tone.gold, jitter: 0)
      for j in 0 ..< n {
        let x = (Float(j) - Float(n - 1) / 2) * ((len - 1.4 * u) / Float(max(n - 1, 1)))
        mesh.block(base: c + d * x + up * (1.45 * u) + s * (z * 0.75 * u), forward: s * z, width: 0.42 * u,
                   depth: 0.04 * u, height: 0.55 * u, Tone.window, jitter: 0)
      }
    }
    // Roof: a clerestory on coaches, a cupola on the caboose.
    let roofC = color * 0.45
    mesh.block(base: c + up * (2.35 * u), forward: d, width: 1.7 * u, depth: len - 0.3 * u, height: 0.12 * u, roofC)
    if caboose {
      mesh.block(base: c + up * (2.47 * u), forward: d, width: 1.0 * u, depth: 1.2 * u, height: 0.7 * u, color)
      for z: Float in [-1, 1] {
        mesh.block(base: c + up * (2.65 * u) + s * (z * 0.5 * u), forward: s * z, width: 0.75 * u, depth: 0.04 * u,
                   height: 0.35 * u, Tone.window, jitter: 0)
      }
      mesh.block(base: c + up * (3.17 * u), forward: d, width: 1.2 * u, depth: 1.4 * u, height: 0.1 * u, roofC)
      mesh.prism(base: c + up * (3.27 * u) - d * (0.4 * u), r0: 0.08 * u, r1: 0.08 * u, height: 0.35 * u, sides: 5,
                 WestTone.iron)
    } else {
      mesh.block(base: c + up * (2.47 * u), forward: d, width: 0.8 * u, depth: len - 1.2 * u, height: 0.26 * u,
                 color * 0.8)
      mesh.block(base: c + up * (2.73 * u), forward: d, width: 1.0 * u, depth: len - 1.0 * u, height: 0.08 * u, roofC)
    }
  }

  // MARK: Water tower

  /// A timber tank on splayed legs with cross bracing, a conical roof, a ladder and a spout.
  mutating func westWaterTower() {
    guard let (b, H) = upright(minimum: 5 * u) else { return }
    let up = CastleMesh.up
    let f = -facing
    let s = CastleMesh.right(of: f)
    let R = min(max(H * 0.2, 1.3 * u), 2.8 * u)
    let roofH = R * 0.55
    let tankH = R * 1.3
    let legTop = max(H - roofH - tankH, 1.5 * u)
    let diag = [f + s, f - s, -f - s, -f + s].map { simd_normalize($0) }
    func leg(_ k: Int, _ y: Float) -> Vec3 {
      let t = y / legTop
      return b + diag[k % 4] * (R * (1.25 - 0.45 * t)) + up * y
    }
    for k in 0 ..< 4 {
      mesh.block(base: leg(k, 0) - up * (0.2 * u), forward: f, width: 0.5 * u, depth: 0.5 * u, height: 0.45 * u,
                 Tone.stone)
      beam(leg(k, 0), leg(k, legTop), width: 0.26 * u, depth: 0.26 * u, side: diag[k], Tone.wood)
    }
    let levels = max(1, Int(legTop / (1.9 * u)))
    for l in 0 ..< levels {
      let y0 = legTop * Float(l) / Float(levels) + 0.3 * u, y1 = legTop * Float(l + 1) / Float(levels)
      for k in 0 ..< 4 {
        beam(leg(k, y0), leg(k + 1, y1), width: 0.1 * u, depth: 0.1 * u, side: up, Tone.darkWood)
        beam(leg(k, y1), leg(k + 1, y0), width: 0.1 * u, depth: 0.1 * u, side: up, Tone.darkWood)
        beam(leg(k, y1), leg(k + 1, y1), width: 0.14 * u, depth: 0.14 * u, side: up, Tone.wood * 0.9)
      }
    }
    // Deck, tank with iron hoops, roof.
    let deck = b + up * legTop
    mesh.prism(base: deck, r0: R * 1.15, r1: R * 1.15, height: 0.18 * u, sides: 14, Tone.darkWood, bottomCap: true)
    let tank = deck + up * (0.18 * u)
    mesh.prism(base: tank, r0: R, r1: R * 0.96, height: tankH, sides: 14, main, topCap: false, jitter: 0.07)
    for t: Float in [0.15, 0.5, 0.85] {
      let r = R * (1 - 0.04 * t) + 0.04 * u
      mesh.prism(base: tank + up * (tankH * t), r0: r, r1: r, height: 0.09 * u, sides: 14, WestTone.iron, topCap: false)
    }
    let top = tank + up * tankH
    mesh.prism(base: top - up * (0.05 * u), r0: R * 1.12, r1: R * 1.12, height: 0.12 * u, sides: 14, Tone.darkWood,
               bottomCap: true)
    mesh.cone(base: top + up * (0.07 * u), radius: R * 1.12, height: roofH, sides: 14, Tone.darkWood * 1.3, jitter: 0.05)
    mesh.prism(base: top + up * (roofH - 0.05 * u), r0: 0.12 * u, r1: 0.04 * u, height: 0.4 * u, sides: 5, WestTone.iron)
    // A spout swung out to the side.
    let root = tank + s * (R * 0.95) + up * (0.3 * u)
    mesh.cylinder(root, root + s * (0.7 * u), r0: 0.16 * u, r1: 0.16 * u, sides: 6, WestTone.iron)
    mesh.cylinder(root + s * (0.65 * u), root + s * (1.6 * u) - up * (1.1 * u), r0: 0.15 * u, r1: 0.12 * u, sides: 6,
                  WestTone.iron * 1.3)
    beam(root + s * (1.5 * u) - up * (1.0 * u), top + s * (R * 0.6), width: 0.03 * u, depth: 0.03 * u, side: f,
         Tone.dirt)
    // A ladder up the front.
    let lx = b + f * (R * 1.2) + up * (0.1 * u)
    let lh = legTop + tankH
    for z: Float in [-0.32, 0.32] {
      beam(lx + s * (z * u), lx + s * (z * u) + up * lh, width: 0.07 * u, depth: 0.07 * u, side: s, Tone.wood * 1.1)
    }
    var y: Float = 0.4 * u
    while y < lh {
      beam(lx - s * (0.32 * u) + up * y, lx + s * (0.32 * u) + up * y, width: 0.05 * u, depth: 0.05 * u, side: up,
           Tone.wood * 1.1)
      y += 0.45 * u
    }
  }

  // MARK: Windpump

  /// A steel lattice tower with a bladed wheel turned to the viewer, a tail vane and a stock tank below.
  mutating func westWindpump() {
    guard let (b, H) = upright(minimum: 4.5 * u) else { return }
    let up = CastleMesh.up
    let f = -facing
    let s = CastleMesh.right(of: f)
    let top = H - 1.3 * u
    let diag = [f + s, f - s, -f - s, -f + s].map { simd_normalize($0) }
    func leg(_ k: Int, _ y: Float) -> Vec3 { b + diag[k % 4] * (u * (1.15 - 0.85 * y / top)) + up * y }
    let steel = Tone.steel * 0.9
    mesh.block(base: b - up * (0.2 * u), forward: f, width: 2.0 * u, depth: 2.0 * u, height: 0.3 * u, Tone.stone * 0.9)
    for k in 0 ..< 4 { beam(leg(k, 0), leg(k, top), width: 0.12 * u, depth: 0.12 * u, side: diag[k], steel) }
    let levels = max(2, Int(top / (1.1 * u)))
    for l in 0 ..< levels {
      let y0 = top * Float(l) / Float(levels) + 0.1 * u, y1 = top * Float(l + 1) / Float(levels)
      for k in 0 ..< 4 {
        beam(leg(k, y0), leg(k + 1, y1), width: 0.05 * u, depth: 0.05 * u, side: up, steel * 0.85)
        beam(leg(k, y1), leg(k + 1, y1), width: 0.07 * u, depth: 0.07 * u, side: up, steel)
      }
    }
    // Pump rod down the middle.
    beam(b + up * (0.1 * u), b + up * top, width: 0.05 * u, depth: 0.05 * u, side: f, Tone.darkSteel)
    // Head: gearbox, tail and the wheel.
    let head = b + up * top
    mesh.block(base: head - up * (0.1 * u), forward: f, width: 0.42 * u, depth: 0.9 * u, height: 0.5 * u, Tone.darkSteel)
    mesh.prism(base: head - up * (0.1 * u), r0: 0.35 * u, r1: 0.3 * u, height: 0.12 * u, sides: 6, steel)
    let hub = head + up * (0.25 * u) + f * (0.65 * u)
    let tailRoot = head + up * (0.25 * u) - f * (0.3 * u)
    let tailEnd = tailRoot - f * (2.0 * u)
    beam(tailRoot, tailEnd, width: 0.07 * u, depth: 0.07 * u, side: up, steel)
    mesh.doubleFace([tailEnd + f * (0.4 * u) - up * (0.2 * u), tailEnd - up * (0.45 * u), tailEnd + up * (0.75 * u),
                     tailEnd + f * (0.4 * u) + up * (0.35 * u)], main * 0.92)
    mesh.cylinder(hub - f * (0.4 * u), hub + f * (0.12 * u), r0: 0.12 * u, r1: 0.12 * u, sides: 6, Tone.darkSteel)
    mesh.cylinder(hub + f * (0.12 * u), hub + f * (0.32 * u), r0: 0.14 * u, r1: 0.02 * u, sides: 6, Tone.darkSteel,
                  caps: false)
    let n = 16
    let R0: Float = 0.38 * u
    let R1: Float = min(1.35 * u, top * 0.32)
    let spin = stable(2200, 0) * .pi / Float(n)
    var rim0: [Vec3] = [], rim1: [Vec3] = []
    for i in 0 ..< n {
      let a = spin + 2 * Float.pi * Float(i) / Float(n)
      let w0: Float = 0.12, w1: Float = 0.17
      func ray(_ ang: Float, _ r: Float) -> Vec3 { hub + s * (cos(ang) * r) + up * (sin(ang) * r) }
      let blade = [ray(a - w0, R0), ray(a - w1, R1) - f * (0.12 * u), ray(a + w1, R1) + f * (0.12 * u), ray(a + w0, R0)]
      mesh.doubleFace(blade, main * (i % 2 == 0 ? 1.0 : 0.88))
      rim0.append(ray(a, R0 * 1.05))
      rim1.append(ray(a, R1 * 0.98))
    }
    for i in 0 ..< n {
      let j = (i + 1) % n
      beam(rim1[i], rim1[j], width: 0.05 * u, depth: 0.05 * u, side: f, Tone.darkSteel)
      beam(rim0[i], rim0[j], width: 0.04 * u, depth: 0.04 * u, side: f, Tone.darkSteel)
      if i % 4 == 0 { beam(hub, rim1[i], width: 0.04 * u, depth: 0.04 * u, side: f, Tone.darkSteel) }
    }
    // A round stock tank fed by a pipe.
    let tank = b + s * (2.1 * u) + f * (0.4 * u)
    mesh.prism(base: tank - up * (0.1 * u), r0: 1.0 * u, r1: 1.0 * u, height: 0.65 * u, sides: 12, Tone.steel,
               topCap: false)
    mesh.face(CastleMesh.ring(tank + up * (0.48 * u), 0.97 * u, 12, 0), WestTone.water, outward: up, jitter: 0)
    mesh.prism(base: tank + up * (0.5 * u), r0: 1.03 * u, r1: 1.03 * u, height: 0.06 * u, sides: 12, Tone.darkSteel,
               topCap: false)
    beam(b + up * (0.9 * u) + s * (0.4 * u), tank + up * (0.9 * u) - s * (0.6 * u), width: 0.08 * u, depth: 0.08 * u,
         side: up, Tone.darkSteel)
    beam(tank + up * (0.95 * u) - s * (0.6 * u), tank + up * (0.6 * u) - s * (0.55 * u), width: 0.08 * u,
         depth: 0.08 * u, side: s, Tone.darkSteel)
  }

  // MARK: Covered wagon

  /// Prairie schooners heading the way you drew, canvas in the brush colour, with a pair of horses.
  mutating func westWagons() {
    for (i, st) in westStations(step: 7 * u, jitter: 0.3 * u, kind: 2300).enumerated() {
      westWagon(at: st.p, heading: st.dir, index: i)
      if mesh.isFull { break }
    }
  }

  mutating func westWagon(at p0: Vec3, heading d: Vec3, index i: Int) {
    let up = CastleMesh.up
    let s = CastleMesh.right(of: d)
    let p = p0 - d * (1.5 * u)
    // Big wheels at the back, small at the front, red on a blue box.
    for z: Float in [-1, 1] {
      mesh.wheel(center: p - d * (1.05 * u) + s * (z * 1.0 * u) + up * (0.85 * u), axle: s, radius: 0.85 * u,
                 width: 0.14 * u, WestTone.red, hub: WestTone.iron, spokes: 6)
      mesh.wheel(center: p + d * (1.2 * u) + s * (z * 0.95 * u) + up * (0.62 * u), axle: s, radius: 0.62 * u,
                 width: 0.13 * u, WestTone.red, hub: WestTone.iron, spokes: 5)
    }
    mesh.cylinder(p - d * (1.05 * u) + up * (0.85 * u) - s * (1.0 * u), p - d * (1.05 * u) + up * (0.85 * u) + s * (1.0 * u),
                  r0: 0.07 * u, r1: 0.07 * u, sides: 5, WestTone.iron)
    mesh.cylinder(p + d * (1.2 * u) + up * (0.62 * u) - s * (0.95 * u), p + d * (1.2 * u) + up * (0.62 * u) + s * (0.95 * u),
                  r0: 0.07 * u, r1: 0.07 * u, sides: 5, WestTone.iron)
    // The boat-shaped box: sloping ends.
    let y0: Float = 0.95 * u, y1: Float = 1.6 * u
    let hb: Float = 0.72 * u
    let bot = [p - d * (1.45 * u) - s * hb, p + d * (1.5 * u) - s * hb, p + d * (1.5 * u) + s * hb, p - d * (1.45 * u) + s * hb]
    let topR = [p - d * (1.8 * u) - s * hb, p + d * (1.85 * u) - s * hb, p + d * (1.85 * u) + s * hb, p - d * (1.8 * u) + s * hb]
    mesh.hexahedron(bottom: bot.map { $0 + up * y0 }, top: topR.map { $0 + up * y1 }, WestTone.blue,
                    bottomFace: true, topColor: Tone.darkWood)
    for z: Float in [-1, 1] {
      mesh.block(base: p + s * (z * (hb + 0.01 * u)) + up * (y1 - 0.12 * u), forward: d, width: 0.04 * u,
                 depth: 3.5 * u, height: 0.1 * u, WestTone.red, jitter: 0)
    }
    // Bonnet: hoops flaring out at both ends with canvas between.
    let hoops = 5
    let segs = 7
    var arcs: [[Vec3]] = []
    for h in 0 ..< hoops {
      let t = Float(h) / Float(hoops - 1) * 2 - 1
      let flare: Float = t < -0.99 ? -0.45 : (t > 0.99 ? 0.45 : 0)
      let base = p + d * (t * 1.55 * u) + up * y1
      arcs.append((0 ... segs).map { j in
        let a = Float.pi * Float(j) / Float(segs)
        return base + s * (cos(a) * 0.82 * u) + up * (sin(a) * 1.3 * u) + d * (flare * sin(a) * u)
      })
    }
    let canvas = main
    let mid = p + up * (y1 + 0.4 * u)
    for h in 0 ..< hoops - 1 {
      for j in 0 ..< segs {
        let q = [arcs[h][j], arcs[h + 1][j], arcs[h + 1][j + 1], arcs[h][j + 1]]
        let c = (q[0] + q[1] + q[2] + q[3]) / 4
        let tone = canvas * (0.93 + 0.08 * Float((j + h) % 2))
        strip(q[0], q[1], q[2], q[3], tone, outward: c - mid)
      }
    }
    for (h, z) in [(0, Float(-1)), (hoops - 1, Float(1))] {
      // Puckered openings: a dark inside behind each end.
      let ring = arcs[h]
      let base = (ring[0] + ring[segs]) / 2
      let inner = ring.map { base + ($0 - base) * 0.82 - d * (z * 0.35 * u) }
      mesh.face(inner, Tone.window, outward: d * z, jitter: 0)
      for (a, b) in zip(ring, ring.dropFirst()) {
        beam(a, b, width: 0.1 * u, depth: 0.1 * u, side: d, canvas * 0.82)
      }
    }
    // Barrel, toolbox, bucket.
    let side = s * (hb + 0.25 * u)
    mesh.prism(base: p + side + d * (0.4 * u) + up * (0.9 * u), r0: 0.22 * u, r1: 0.25 * u, height: 0.55 * u, sides: 8,
               Tone.wood, capColor: Tone.wood * 1.2)
    mesh.prism(base: p + side + d * (0.4 * u) + up * (1.15 * u), r0: 0.26 * u, r1: 0.26 * u, height: 0.05 * u,
               sides: 8, WestTone.iron, topCap: false)
    mesh.block(base: p - side + up * (1.0 * u), forward: d, width: 0.3 * u, depth: 1.0 * u, height: 0.35 * u,
               Tone.darkWood)
    mesh.prism(base: p - d * (1.9 * u) + up * (0.7 * u), r0: 0.16 * u, r1: 0.2 * u, height: 0.3 * u, sides: 7,
               Tone.steel, capColor: WestTone.water)
    // Tongue and a team of two.
    let hitch = p + d * (1.6 * u) + up * (0.65 * u)
    beam(hitch, hitch + d * (2.4 * u) + up * (0.25 * u), width: 0.11 * u, depth: 0.11 * u, side: s, Tone.darkWood)
    let coats: [SIMD3<Float>] = [SIMD3(0.45, 0.28, 0.16), SIMD3(0.27, 0.18, 0.12), SIMD3(0.72, 0.55, 0.36),
                                 SIMD3(0.16, 0.15, 0.15), SIMD3(0.85, 0.83, 0.8)]
    for z: Float in [-1, 1] {
      let hp = p + d * (4.0 * u) + s * (z * 0.5 * u)
      westHorse(at: hp, heading: d, coat: pick(coats, stable(2301, i * 2 + (z > 0 ? 1 : 0))), index: i * 2 + (z > 0 ? 1 : 0))
      // Traces back to the wagon.
      beam(hp + up * (1.1 * u) - d * (0.7 * u), hitch + s * (z * 0.4 * u) + up * (0.2 * u), width: 0.04 * u,
           depth: 0.04 * u, side: up, Tone.darkWood)
    }
  }

  /// A plain horse in harness, about the height of a knight on foot.
  mutating func westHorse(at p: Vec3, heading d: Vec3, coat: SIMD3<Float>, index i: Int) {
    let up = CastleMesh.up
    let s = CastleMesh.right(of: d)
    let k = u * 0.92
    let stride = (stable(2302, i) - 0.5) * 0.35
    for (x, z, swing) in [(Float(-1), Float(1), stride), (1, 1, -stride), (-1, -1, -stride), (1, -1, stride)] {
      let hip = p + d * (z * 0.62 * k) + s * (x * 0.22 * k) + up * (1.15 * k)
      let hoof = p + d * (z * 0.62 * k + swing * k) + s * (x * 0.22 * k) + up * (0.12 * k)
      beam(hip, hoof, width: 0.17 * k, depth: 0.19 * k, side: s, coat * 0.92)
      mesh.block(base: hoof - up * (0.12 * k), forward: d, width: 0.2 * k, depth: 0.24 * k, height: 0.14 * k,
                 Tone.darkWood, jitter: 0)
    }
    mesh.block(base: p + up * (0.95 * k), forward: d, width: 0.66 * k, depth: 1.75 * k, height: 0.68 * k, coat)
    let withers = p + d * (0.62 * k) + up * (1.5 * k)
    let poll = p + d * (1.02 * k) + up * (2.15 * k)
    beam(withers, poll, width: 0.3 * k, depth: 0.42 * k, side: s, coat)
    beam(poll - d * (0.08 * k), poll + d * (0.55 * k) - up * (0.32 * k), width: 0.27 * k, depth: 0.3 * k, side: s, coat)
    beam(poll + d * (0.32 * k) - up * (0.2 * k), poll + d * (0.6 * k) - up * (0.36 * k), width: 0.28 * k, depth: 0.2 * k,
         side: s, coat * 0.75)
    for x: Float in [-1, 1] {
      mesh.cone(base: poll + s * (x * 0.09 * k) + up * (0.1 * k), radius: 0.06 * k, height: 0.2 * k, sides: 4, coat * 0.9,
                bottomCap: false)
    }
    beam(withers - d * (0.1 * k) + up * (0.18 * k), poll + up * (0.12 * k), width: 0.08 * k, depth: 0.12 * k, side: s,
         Tone.darkWood)
    beam(p - d * (0.85 * k) + up * (1.5 * k), p - d * (1.05 * k) + up * (0.75 * k), width: 0.09 * k, depth: 0.1 * k,
         side: s, Tone.darkWood)
    // Collar and a red saddle blanket.
    mesh.cylinder(withers - d * (0.05 * k) - up * (0.05 * k), withers + d * (0.15 * k) + up * (0.12 * k), r0: 0.3 * k,
                  r1: 0.3 * k, sides: 6, Tone.darkWood)
    mesh.block(base: p + up * (1.58 * k), forward: d, width: 0.7 * k, depth: 0.55 * k, height: 0.07 * k, WestTone.red,
               jitter: 0)
  }

  // MARK: Cacti

  /// Saguaros with raised arms, with the odd prickly pear or barrel cactus, in the brush colour.
  mutating func westCacti() {
    for (i, st) in westStations(step: 2.3 * u, jitter: 0.7 * u, kind: 2400).enumerated() {
      let r = stable(2401, i)
      if i == 0 || r < 0.62 {
        westSaguaro(at: st.p, index: i)
      } else if r < 0.84 {
        westPricklyPear(at: st.p, index: i)
      } else {
        westBarrel(at: st.p, index: i)
      }
      // A pebble or two at the foot.
      if stable(2402, i) < 0.5 {
        let a = stable(2403, i) * 2 * .pi
        mesh.ball(center: st.p + Vec3(cos(a), 0, sin(a)) * (0.65 * u) + CastleMesh.up * (0.08 * u), radius: 0.18 * u,
                  phase: a, WestTone.sand * 0.85)
      }
      if mesh.isFull { break }
    }
  }

  mutating func westSaguaro(at p: Vec3, index i: Int) {
    let up = CastleMesh.up
    let h = u * (2.8 + 1.8 * stable(2410, i))
    let r = u * (0.3 + 0.07 * stable(2411, i))
    let green = main * (0.88 + 0.2 * stable(2412, i))
    let spin = stable(2413, i) * .pi
    mesh.prism(base: p - up * (0.15 * u), r0: r * 1.08, r1: r * 0.95, height: h + 0.15 * u, sides: 8, phase: spin, green,
               topCap: false, jitter: 0.09)
    mesh.prism(base: p + up * h, r0: r * 0.95, r1: r * 0.55, height: r * 0.55, sides: 8, phase: spin, green * 1.08,
               jitter: 0.06)
    // Arms: out, an elbow, then up.
    let arms = 1 + Int(stable(2414, i) * 2.6)
    for a in 0 ..< arms {
      let ang = spin + Float(a) * (2 * .pi / Float(arms)) + (stable(2415, i * 4 + a) - 0.5) * 0.8
      let dir = Vec3(cos(ang), 0, sin(ang))
      let ra = r * 0.72
      let y = h * (0.32 + 0.25 * stable(2416, i * 4 + a))
      let reach = (0.55 + 0.25 * stable(2417, i * 4 + a)) * u
      let rise = (0.7 + 0.9 * stable(2418, i * 4 + a)) * u
      let root = p + up * y
      let elbow = root + dir * reach + up * (0.15 * u)
      mesh.cylinder(root, elbow, r0: ra, r1: ra, sides: 7, phase: spin, green * 0.95, caps: false)
      mesh.prism(base: elbow - up * (ra * 1.0), r0: ra * 1.02, r1: ra, height: ra * 1.0 + rise, sides: 8, phase: spin,
                 green, topCap: false, bottomCap: true, jitter: 0.09)
      mesh.prism(base: elbow + up * rise, r0: ra, r1: ra * 0.5, height: ra * 0.5, sides: 8, phase: spin, green * 1.08)
    }
    // Spring flowers on top, sometimes.
    if stable(2419, i) < 0.5 {
      for k in 0 ..< 3 {
        let a = spin + Float(k) * 2.1
        let q = p + up * (h + r * 0.4) + Vec3(cos(a), 0, sin(a)) * (r * 0.5)
        mesh.prism(base: q, r0: 0.06 * u, r1: 0.12 * u, height: 0.1 * u, sides: 5, WestTone.cream, capColor: Tone.gold)
      }
    }
  }

  mutating func westPricklyPear(at p: Vec3, index i: Int) {
    let up = CastleMesh.up
    let spin = stable(2420, i) * 2 * .pi
    let green = main * (0.95 + 0.15 * stable(2421, i))
    // Pads: flat ovals on edge, stacked and branching.
    var tips: [(Vec3, Float)] = [(p + up * (0.05 * u), spin)]
    var pads = 0
    var level = 0
    while level < 3 && pads < 7 {
      var next: [(Vec3, Float)] = []
      for (j, t) in tips.enumerated() {
        let tilt: Float = level == 0 ? 0 : (stable(2422, i * 8 + pads) - 0.5) * 1.2
        let face = Vec3(cos(t.1), 0, sin(t.1))
        let side = CastleMesh.right(of: face)
        let axis = simd_normalize(up + side * tilt)
        let R = (0.42 - 0.07 * Float(level)) * u
        let c = t.0 + axis * R
        let ring = (0 ..< 8).map { k -> Vec3 in
          let a = 2 * Float.pi * Float(k) / 8
          return c + side * (cos(a) * R * 0.72 * (1 + 0 * axis.y)) + axis * (sin(a) * R)
        }
        let th = face * (0.07 * u)
        mesh.hexahedron(bottom: [ring[0] - th, ring[2] - th, ring[4] - th, ring[6] - th],
                        top: [ring[0] + th, ring[2] + th, ring[4] + th, ring[6] + th], green, jitter: 0.06)
        mesh.hexahedron(bottom: [ring[1] - th, ring[3] - th, ring[5] - th, ring[7] - th],
                        top: [ring[1] + th, ring[3] + th, ring[5] + th, ring[7] + th], green * 0.92, jitter: 0.06)
        pads += 1
        let top = c + axis * (R * 0.9)
        if level == 2 || stable(2423, i * 8 + pads) < 0.4 {
          mesh.prism(base: top, r0: 0.05 * u, r1: 0.09 * u, height: 0.12 * u, sides: 5, SIMD3(0.92, 0.35, 0.55))
        }
        if level < 2 {
          next.append((top - side * (R * 0.35), t.1 + 0.6))
          if j == 0 { next.append((top + side * (R * 0.4), t.1 - 0.5)) }
        }
      }
      tips = next
      level += 1
    }
  }

  mutating func westBarrel(at p: Vec3, index i: Int) {
    let up = CastleMesh.up
    let r = u * (0.4 + 0.15 * stable(2430, i))
    let green = main * 0.9
    mesh.prism(base: p - up * (0.1 * u), r0: r * 0.85, r1: r, height: r * 0.8, sides: 12, green, topCap: false,
               jitter: 0.1)
    mesh.prism(base: p + up * (r * 0.7), r0: r, r1: r * 0.55, height: r * 0.6, sides: 12, green * 1.08, jitter: 0.1)
    for k in 0 ..< 5 {
      let a = 2 * Float.pi * Float(k) / 5
      let q = p + up * (r * 1.28) + Vec3(cos(a), 0, sin(a)) * (r * 0.35)
      mesh.prism(base: q, r0: 0.05 * u, r1: 0.1 * u, height: 0.12 * u, sides: 5, Tone.gold, capColor: WestTone.red)
    }
  }

  // MARK: Mesa

  /// Flat-topped red-rock buttes along the stroke: a talus skirt, banded cliffs and a pale cap rock.
  mutating func westMesa() {
    let up = CastleMesh.up
    let tap = path.groundLength < 1.0 * u
    let pts = tap ? [path.first] : path.resampled(spacing: 1.5 * u)
    let dirs = tap ? [CastleMesh.right(of: facing)] : Self.headings(pts)
    let talus = main * 0.55 + WestTone.sand * 0.4
    let cap = main * 0.5 + WestTone.cream * 0.45
    for (i, p0) in pts.enumerated() {
      let s = CastleMesh.right(of: dirs[i])
      let p = p0 + s * ((stable(2500, i) - 0.5) * 0.8 * u)
      let h = u * (tap ? 5 : 3.6 + 2.8 * smoothNoise(2501, i, width: 2))
      let r = u * (tap ? 2.4 : 1.55 + 0.45 * stable(2502, i))
      let n = 7
      let ph = stable(2503, i) * 2 * .pi
      let rock = main * (0.92 + 0.14 * stable(2504, i))
      mesh.prism(base: p - up * (0.25 * u), r0: r * 1.6, r1: r * 1.08, height: h * 0.26 + 0.25 * u, sides: n, phase: ph,
                 talus * (0.92 + 0.12 * stable(2505, i)), topCap: false, jitter: 0.08)
      let c0 = p + up * (h * 0.26)
      mesh.prism(base: c0, r0: r * 1.06, r1: r, height: h * 0.64, sides: n, phase: ph, rock, topCap: false, jitter: 0.07)
      // Strata.
      for (t, tone) in [(Float(0.3), Float(1.2)), (0.55, 0.78), (0.72, 1.15)] {
        let rr = r * (1.06 - 0.06 * t) + 0.05 * u
        mesh.prism(base: c0 + up * (h * 0.64 * t), r0: rr, r1: rr, height: 0.22 * u, sides: n, phase: ph,
                   rock * tone, topCap: false, jitter: 0)
      }
      let capBase = p + up * (h * 0.9)
      mesh.prism(base: capBase, r0: r * 0.99, r1: r * 1.07, height: h * 0.1, sides: n, phase: ph, cap,
                 capColor: rock * 1.12, jitter: 0.05)
      // Scrub on top, boulders at the foot.
      if stable(2506, i) < 0.55 {
        let a = ph + 1.3
        mesh.ball(center: capBase + up * (h * 0.1 + 0.12 * u) + Vec3(cos(a), 0, sin(a)) * (r * 0.4), radius: 0.28 * u,
                  sides: 5, phase: a, WestTone.sage)
      }
      if stable(2507, i) < 0.6 {
        let side: Float = stable(2508, i) < 0.5 ? -1 : 1
        mesh.ball(center: p + s * (side * r * 1.75) + up * (0.15 * u), radius: (0.3 + 0.25 * stable(2509, i)) * u,
                  phase: ph, rock * 0.85)
      }
      if mesh.isFull { return }
    }
  }
}

private extension SIMD3 where Scalar == Float {
  /// This horizontal direction turned by `angle` radians about +Y.
  func rotatedQuarter(_ angle: Float) -> SIMD3<Float> {
    SIMD3(x * cos(angle) - z * sin(angle), y, x * sin(angle) + z * cos(angle))
  }
}
