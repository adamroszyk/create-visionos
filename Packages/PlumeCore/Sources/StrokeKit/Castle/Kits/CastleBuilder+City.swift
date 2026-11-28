// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// Downtown pieces: a skyscraper with setbacks, a row of brownstones, a street that follows the stroke, cars, a
// park, street lamps with traffic lights, a suspension bridge and a food truck. The brush colour paints the main
// surface (cladding, brick, paving, paintwork, leaves); glass, asphalt, iron and paint come from `CityTone`.

import simd
import PlumeMath

private enum CityTone {
  static let glass = SIMD3<Float>(0.25, 0.36, 0.5)
  static let glassDark = SIMD3<Float>(0.13, 0.17, 0.25)
  static let lit = SIMD3<Float>(1.0, 0.86, 0.5)
  static let asphalt = SIMD3<Float>(0.24, 0.24, 0.26)
  static let concrete = SIMD3<Float>(0.76, 0.75, 0.72)
  static let yellow = SIMD3<Float>(0.98, 0.8, 0.2)
  static let paint = SIMD3<Float>(0.96, 0.96, 0.93)
  static let iron = SIMD3<Float>(0.16, 0.18, 0.18)
  static let red = SIMD3<Float>(0.88, 0.16, 0.14)
  static let green = SIMD3<Float>(0.3, 0.9, 0.45)
  static let taxi = SIMD3<Float>(0.99, 0.78, 0.12)
  static let grass = SIMD3<Float>(0.46, 0.7, 0.32)
  static let tyre = SIMD3<Float>(0.13, 0.13, 0.14)
  static let chrome = SIMD3<Float>(0.84, 0.86, 0.88)
  static let soil = SIMD3<Float>(0.36, 0.25, 0.17)
  static let gravel = SIMD3<Float>(0.86, 0.8, 0.68)
  /// Cornices and trim on brownstones: deep green, chocolate, black, cream.
  static let cornices: [SIMD3<Float>] = [
    SIMD3(0.16, 0.3, 0.24), SIMD3(0.3, 0.2, 0.14), SIMD3(0.14, 0.14, 0.16), SIMD3(0.9, 0.86, 0.76),
  ]
  static let flowers: [SIMD3<Float>] = [
    SIMD3(0.95, 0.3, 0.4), SIMD3(0.98, 0.8, 0.25), SIMD3(0.96, 0.96, 0.92), SIMD3(0.7, 0.5, 0.95),
  ]
}

extension CastleBuilder {
  static let cityBuilders: [String: KitBuild] = [
    "citySkyscraper": { $0.citySkyscraper() },
    "cityBrownstones": { $0.cityBrownstones() },
    "cityStreet": { $0.cityStreet() },
    "cityCars": { $0.cityCars() },
    "cityPark": { $0.cityPark() },
    "cityLamps": { $0.cityLamps() },
    "cityBridge": { $0.cityBridge() },
    "cityFoodTruck": { $0.cityFoodTruck() },
  ]

  // MARK: Shared parts

  /// A flat rectangle standing on a wall that faces `out`, centred at `c`, `w` across and `h` tall.
  mutating func cityPane(_ c: Vec3, out o: Vec3, w: Float, h: Float, _ color: SIMD3<Float>) {
    let up = CastleMesh.up
    let a = CastleMesh.right(of: CastleMesh.horizontal(o))
    let p = c + CastleMesh.horizontal(o) * (0.015 * u)
    let x = a * (w / 2), y = up * (h / 2)
    mesh.face([p - x - y, p + x - y, p + x + y, p - x + y], color, outward: o, jitter: 0)
  }

  /// A flat rectangle lying on the ground plane at `c`, `along` long by `across` wide.
  mutating func cityDecal(_ c: Vec3, dir d: Vec3, along l: Float, across w: Float, _ color: SIMD3<Float>) {
    let s = CastleMesh.right(of: d)
    let x = d * (l / 2), y = s * (w / 2)
    mesh.face([c - x - y, c + x - y, c + x + y, c - x + y], color, outward: CastleMesh.up, jitter: 0)
  }

  /// Rows of windows on one face of a block: `c` the face's bottom centre, `out` its normal, `w` its width,
  /// floors `fh` tall from `y0` to `y1` above `c`. About one in six is lit.
  mutating func cityWindowGrid(_ c: Vec3, out o: Vec3, width w: Float, from y0: Float, to y1: Float, floor fh: Float,
                               kind: Int32) {
    let up = CastleMesh.up
    let a = CastleMesh.right(of: o)
    let cols = max(1, Int(w / (0.6 * u)))
    let pitch = w / Float(cols)
    var row = 0
    var y = y0
    while y + fh <= y1 + 1e-4 {
      for k in 0 ..< cols {
        let x = -w / 2 + pitch * (Float(k) + 0.5)
        let r = stable(kind, row * 64 + k)
        let color = r < 0.17 ? CityTone.lit * (0.92 + 0.08 * stable(kind + 2, row * 64 + k))
          : CityTone.glass * (0.8 + 0.35 * stable(kind + 1, row * 64 + k))
        cityPane(c + a * x + up * (y + fh * 0.52), out: o, w: pitch * 0.6, h: fh * 0.58, color)
      }
      row += 1
      y += fh
    }
  }

  /// A round tree: a trunk and a cluster of leaf balls in `leaf`, about `h` tall.
  mutating func cityTree(at p: Vec3, height h: Float, leaf: SIMD3<Float>, index i: Int) {
    let up = CastleMesh.up
    let spin = stable(300, i) * 2 * .pi
    mesh.prism(base: p - up * (0.1 * u), r0: 0.16 * u, r1: 0.11 * u, height: h * 0.5, sides: 5, phase: spin,
               Tone.wood * 0.85)
    let R = h * 0.27
    let c = p + up * (h * 0.62)
    mesh.ball(center: c, radius: R, sides: 7, phase: spin, leaf, jitter: 0.07)
    for k in 0 ..< 3 {
      let a = spin + Float(k) * 2.09
      let q = c + Vec3(cos(a), 0, sin(a)) * (R * 0.62) + up * (R * (0.15 + 0.35 * stable(301, i * 3 + k)))
      mesh.ball(center: q, radius: R * 0.68, sides: 6, phase: a, leaf * (0.88 + 0.22 * stable(302, i * 3 + k)),
                jitter: 0.07)
    }
  }

  /// A park bench `len` long whose sitter faces `o`.
  mutating func cityBench(at p: Vec3, facing o: Vec3, length len: Float) {
    let up = CastleMesh.up
    let a = CastleMesh.right(of: o)
    for k in 0 ..< 3 {
      mesh.block(base: p + up * (0.42 * u) + o * ((Float(k) - 1) * 0.15 * u), forward: o, width: len, depth: 0.11 * u,
                 height: 0.06 * u, Tone.wood * (0.95 + 0.1 * Float(k % 2)))
    }
    for k in 0 ..< 2 {
      mesh.block(base: p + up * ((0.62 + 0.2 * Float(k)) * u) - o * (0.27 * u), forward: o, width: len, depth: 0.06 * u,
                 height: 0.13 * u, Tone.wood)
    }
    for x: Float in [-1, 1] {
      let e = p + a * (x * (len / 2 - 0.1 * u))
      beam(e + o * (0.2 * u), e + o * (0.2 * u) + up * (0.42 * u), width: 0.06 * u, depth: 0.06 * u, side: a, CityTone.iron)
      beam(e - o * (0.24 * u), e - o * (0.3 * u) + up * (0.98 * u), width: 0.06 * u, depth: 0.06 * u, side: a, CityTone.iron)
      beam(e + o * (0.22 * u) + up * (0.6 * u), e - o * (0.26 * u) + up * (0.6 * u), width: 0.05 * u, depth: 0.05 * u,
           side: up, CityTone.iron)
    }
  }

  // MARK: Skyscraper

  /// A tower drawn upwards: a lobby, two or three setback tiers of windows, and a water tank or an Art Deco crown.
  mutating func citySkyscraper() {
    let rise = path.maxY - path.minY
    guard rise > 0.8 * u || path.groundLength > 0.8 * u else { return }
    let up = CastleMesh.up
    let H = max(rise, 6 * u)
    let b = Vec3(path.first.x, path.minY, path.first.z)
    let f = facing, r = CastleMesh.right(of: facing)
    let deco = stable(200, 0) < 0.5
    let fh: Float = 0.72 * u
    let W0: Float = 3.4 * u, lobbyH: Float = 1.4 * u
    // Lobby: a stone plinth with glass all round and a canopy over the front door.
    mesh.block(base: b - up * (0.2 * u), forward: f, width: W0 + 0.4 * u, depth: W0 + 0.4 * u, height: 0.32 * u,
               CityTone.concrete * 0.78)
    mesh.block(base: b + up * (0.12 * u), forward: f, width: W0, depth: W0, height: lobbyH - 0.12 * u, CityTone.concrete,
               topColor: CityTone.concrete * 0.9)
    for o in [f, -f, r, -r] {
      let face = b + o * (W0 / 2)
      for k in -1 ... 1 {
        cityPane(face + CastleMesh.right(of: o) * (Float(k) * 0.95 * u) + up * (0.72 * u), out: o, w: 0.8 * u,
                 h: 0.95 * u, k == 0 && o == f ? CityTone.lit : CityTone.glassDark)
      }
    }
    mesh.block(base: b + f * (W0 / 2 + 0.4 * u) + up * (1.2 * u), forward: f, width: 1.7 * u, depth: 0.8 * u,
               height: 0.12 * u, main * 0.6)
    for x: Float in [-0.75, 0.75] {
      beam(b + f * (W0 / 2 + 0.72 * u) + r * (x * u), b + f * (W0 / 2 + 0.72 * u) + r * (x * u) + up * (1.2 * u),
           width: 0.05 * u, depth: 0.05 * u, side: r, CityTone.chrome)
    }
    // Setback tiers.
    let crownH: Float = deco ? 1.6 * u : 0.4 * u
    let shaftTop = max(lobbyH + 2 * fh, H - crownH)
    let breaks: [Float] = shaftTop > 10 * u ? [0.55, 0.8, 1] : shaftTop > 6.5 * u ? [0.68, 1] : [1]
    var y0 = lobbyH
    var w = 3.0 * u
    for (t, fr) in breaks.enumerated() {
      let y1 = lobbyH + (shaftTop - lobbyH) * fr
      let h = y1 - y0
      mesh.block(base: b + up * y0, forward: f, width: w, depth: w, height: h, main, topColor: CityTone.concrete * 0.7)
      for o in [f, -f, r, -r] {
        cityWindowGrid(b + o * (w / 2) + up * y0, out: o, width: w - 0.5 * u, from: 0.15 * u, to: h - 0.3 * u,
                       floor: fh, kind: Int32(210 + t * 4))
        // Corner piers, a shade darker and standing proud.
        let a = CastleMesh.right(of: o)
        mesh.block(base: b + o * (w / 2 - 0.1 * u) + a * (w / 2 - 0.1 * u) + up * y0, forward: o, width: 0.3 * u,
                   depth: 0.3 * u, height: h, main * 0.86, topColor: main * 0.9)
      }
      // Cornice.
      mesh.block(base: b + up * (y1 - 0.18 * u), forward: f, width: w + 0.24 * u, depth: w + 0.24 * u, height: 0.2 * u,
                 main * 1.12, topColor: CityTone.concrete * 0.72)
      // Something on each setback roof: a vent box or a little roof garden.
      if t < breaks.count - 1 {
        let nw = w * 0.76
        let ledge = b + up * y1 + (f + r) * ((w + nw) / 4 * 0.98)
        if stable(205, t) < 0.5 {
          mesh.block(base: ledge, forward: f, width: 0.45 * u, depth: 0.45 * u, height: 0.35 * u, CityTone.chrome * 0.8)
        } else {
          mesh.ball(center: ledge + up * (0.2 * u), radius: 0.25 * u, sides: 6, CityTone.grass * 0.8)
        }
      }
      y0 = y1
      w *= 0.76
    }
    let top = b + up * shaftTop
    if deco {
      // Art Deco crown: stepped blocks, a lit band and a needle.
      var cw = w * 0.95
      var cy: Float = 0
      for k in 0 ..< 3 {
        let h: Float = 0.42 * u
        mesh.block(base: top + up * cy, forward: f, width: cw, depth: cw, height: h, k % 2 == 0 ? main * 1.08 : Tone.gold,
                   topColor: main)
        if k == 1 {
          for o in [f, -f, r, -r] { cityPane(top + o * (cw / 2) + up * (cy + h / 2), out: o, w: cw * 0.7, h: h * 0.4, CityTone.lit) }
        }
        cy += h
        cw *= 0.72
      }
      mesh.cone(base: top + up * cy, radius: cw * 0.8, height: 1.4 * u, sides: 4, phase: atan2(f.z, f.x) + .pi / 4,
                CityTone.chrome)
      beam(top + up * cy, top + up * (cy + 2.6 * u), width: 0.06 * u, depth: 0.06 * u, side: r, CityTone.chrome)
      mesh.ball(center: top + up * (cy + 2.65 * u), radius: 0.09 * u, sides: 5, CityTone.red, jitter: 0)
    } else {
      // A wooden water tank on legs, a stair hut and an antenna.
      let tank = top + (f - r) * (w * 0.18)
      for (dx, dz) in [(-1, -1), (-1, 1), (1, 1), (1, -1)] as [(Float, Float)] {
        let leg = tank + r * (dx * 0.32 * u) + f * (dz * 0.32 * u)
        beam(leg, leg + up * (0.6 * u), width: 0.07 * u, depth: 0.07 * u, side: r, CityTone.iron)
      }
      mesh.prism(base: tank + up * (0.6 * u), r0: 0.48 * u, r1: 0.46 * u, height: 0.85 * u, sides: 10, Tone.wood,
                 capColor: Tone.darkWood)
      for y: Float in [0.75, 1.15] {
        mesh.prism(base: tank + up * (y * u), r0: 0.5 * u, r1: 0.5 * u, height: 0.05 * u, sides: 10, CityTone.iron,
                   topCap: false)
      }
      mesh.cone(base: tank + up * (1.45 * u), radius: 0.52 * u, height: 0.35 * u, sides: 10, Tone.darkWood)
      mesh.block(base: top + (r - f) * (w * 0.2), forward: f, width: 0.8 * u, depth: 0.7 * u, height: 0.6 * u,
                 CityTone.concrete * 0.85)
      let mast = top + (r + f) * (w * 0.15)
      beam(mast, mast + up * (2.4 * u), width: 0.06 * u, depth: 0.06 * u, side: r, CityTone.iron)
      beam(mast + up * (1.6 * u) - r * (0.3 * u), mast + up * (1.6 * u) + r * (0.3 * u), width: 0.04 * u,
           depth: 0.04 * u, side: up, CityTone.iron)
      mesh.ball(center: mast + up * (2.45 * u), radius: 0.09 * u, sides: 5, CityTone.red, jitter: 0)
      // A parapet round the roof.
      for o in [f, -f, r, -r] {
        mesh.block(base: top + o * (w / 2 - 0.05 * u), forward: o, width: w, depth: 0.1 * u, height: 0.3 * u, main * 0.92)
      }
    }
  }

  // MARK: Brownstones

  /// A terrace of row houses along the stroke, fronts and stoops to its right.
  mutating func cityBrownstones() {
    let total = path.groundLength
    guard total > 1.2 * u else { return }
    let pts = path.resampled(spacing: 0.5 * u)
    var s0: Float = 0
    var i = 0
    while s0 < total - 1.0 * u {
      var w = 2.2 * u + 0.5 * u * stable(220, i)
      if s0 + w > total { if i == 0 { w = total } else { break } }
      let pa = Self.point(along: pts, at: s0), pb = Self.point(along: pts, at: s0 + w)
      let d = CastleMesh.horizontal(pb - pa)
      cityRowHouse(at: (pa + pb) / 2, along: d, out: CastleMesh.right(of: d), width: w, index: i)
      s0 += w
      i += 1
      if mesh.isFull { break }
    }
  }

  mutating func cityRowHouse(at c: Vec3, along d: Vec3, out o: Vec3, width w: Float, index i: Int) {
    let up = CastleMesh.up
    let floors = 3 + (stable(221, i) < 0.4 ? 1 : 0)
    let fh: Float = 1.15 * u, garden: Float = 0.95 * u
    let H = garden + Float(floors) * fh + 0.3 * u
    let D: Float = 3.2 * u
    let brick = (stable(222, i) < 0.3 ? main * 0.7 + SIMD3(0.18, 0.08, 0.06) : main) * (0.9 + 0.18 * stable(223, i))
    let corn = pick(CityTone.cornices, stable(224, i))
    let back = c - o * D
    mesh.block(base: c - o * (D / 2) - up * (0.2 * u), forward: o, width: w + 0.01 * u, depth: D, height: H + 0.2 * u,
               brick, topColor: CityTone.asphalt * 1.2)
    // Rusticated garden level, a shade darker, standing proud.
    mesh.block(base: c + o * (0.03 * u) - up * (0.2 * u), forward: o, width: w, depth: 0.14 * u, height: garden + 0.2 * u,
               brick * 0.78, topColor: brick * 0.9)
    // Stoop up to the parlour floor, with iron rails.
    let doorX = (i % 2 == 0 ? -1 : 1) * (w / 2 - 0.62 * u)
    let foot = c + d * doorX
    let steps = 5
    for k in 0 ..< steps {
      let depth = Float(steps - k) * 0.26 * u
      mesh.block(base: foot + o * (depth / 2), forward: o, width: 0.8 * u, depth: depth,
                 height: Float(k + 1) * (garden / Float(steps)), CityTone.concrete * (0.8 + 0.05 * Float(k % 2)),
                 topColor: CityTone.concrete * 0.92)
    }
    for x: Float in [-0.42, 0.42] {
      let lo = foot + d * (x * u) + o * (Float(steps) * 0.26 * u), hi = foot + d * (x * u) + o * (0.15 * u)
      beam(lo + up * (0.55 * u), hi + up * (garden + 0.55 * u), width: 0.05 * u, depth: 0.05 * u, side: d, CityTone.iron)
      beam(lo, lo + up * (0.6 * u), width: 0.05 * u, depth: 0.05 * u, side: d, CityTone.iron)
      beam(hi + up * garden, hi + up * (garden + 0.6 * u), width: 0.05 * u, depth: 0.05 * u, side: d, CityTone.iron)
    }
    // Front door with a lit transom and a stone hood.
    let doorBase = foot + o * (0.03 * u) + up * garden
    cityPane(doorBase + up * (0.5 * u), out: o, w: 0.56 * u, h: 1.0 * u, Tone.darkWood * (0.8 + 0.5 * stable(225, i)))
    cityPane(doorBase + up * (1.12 * u), out: o, w: 0.56 * u, h: 0.18 * u, CityTone.lit)
    mesh.block(base: doorBase + up * (1.24 * u), forward: o, width: 0.86 * u, depth: 0.22 * u, height: 0.14 * u,
               CityTone.concrete * 0.95)
    // Windows: two or three a floor, white sashes, stone lintels and sills, some with flower boxes.
    let cols = w > 2.55 * u ? 3 : 2
    for fl in 0 ..< floors {
      let y = garden + Float(fl) * fh + fh * 0.5
      for k in 0 ..< cols {
        let x = -w / 2 + w * (Float(k) + 0.5) / Float(cols)
        if fl == 0 && abs(x - doorX) < 0.7 * u { continue }
        let id = i * 32 + fl * 4 + k
        let p = c + d * x + up * y
        cityPane(p, out: o, w: 0.46 * u, h: 0.74 * u, stable(226, id) < 0.25 ? CityTone.lit : CityTone.glass)
        cityPane(p + o * (0.01 * u), out: o, w: 0.46 * u, h: 0.04 * u, CityTone.paint)
        mesh.block(base: p + up * (0.38 * u), forward: o, width: 0.62 * u, depth: 0.12 * u, height: 0.12 * u,
                   CityTone.concrete * 0.94)
        mesh.block(base: p - up * (0.44 * u), forward: o, width: 0.56 * u, depth: 0.14 * u, height: 0.07 * u,
                   CityTone.concrete * 0.9)
        if stable(227, id) < 0.25 {
          let box = p - up * (0.5 * u) + o * (0.14 * u)
          mesh.block(base: box - up * (0.12 * u), forward: o, width: 0.5 * u, depth: 0.16 * u, height: 0.14 * u, Tone.wood)
          for q in 0 ..< 3 {
            mesh.ball(center: box + d * ((Float(q) - 1) * 0.16 * u) + up * (0.06 * u), radius: 0.09 * u, sides: 5,
                      pick(CityTone.flowers, stable(228, id * 3 + q)), jitter: 0)
          }
        }
      }
    }
    // Back windows, plainer.
    for fl in 0 ..< floors {
      for k in 0 ..< cols {
        let x = -w / 2 + w * (Float(k) + 0.5) / Float(cols)
        cityPane(back + d * x + up * (garden + Float(fl) * fh + fh * 0.5), out: -o, w: 0.42 * u, h: 0.66 * u,
                 stable(229, i * 32 + fl * 4 + k) < 0.2 ? CityTone.lit : CityTone.glass)
      }
    }
    // Cornice on brackets.
    mesh.block(base: c - o * (0.12 * u) + up * (H - 0.34 * u), forward: o, width: w + 0.02 * u, depth: 0.5 * u,
               height: 0.36 * u, corn, topColor: corn * 0.9)
    var bx = -w / 2 + 0.25 * u
    while bx < w / 2 - 0.1 * u {
      mesh.block(base: c + d * bx + o * (0.05 * u) + up * (H - 0.56 * u), forward: o, width: 0.1 * u, depth: 0.2 * u,
                 height: 0.22 * u, corn * 0.85)
      bx += 0.5 * u
    }
    if stable(230, i) < 0.5 {
      mesh.block(base: c - o * (D * 0.7) + d * (w * 0.25) + up * (H - 0.1 * u), forward: o, width: 0.4 * u, depth: 0.4 * u,
                 height: 0.7 * u, brick * 0.85, topColor: CityTone.iron)
    }
  }

  // MARK: Street

  /// Two lanes of asphalt along the stroke between kerbs and sidewalks, with lane markings, manholes, tree pits
  /// and zebra crossings at the ends. Sidewalks in the brush colour.
  mutating func cityStreet() {
    guard path.groundLength > 0.5 * u else { return }
    let up = CastleMesh.up
    let pts = path.resampled(spacing: 0.5 * u)
    let dirs = Self.headings(pts)
    let n = pts.count
    let lane: Float = 1.35 * u, walk: Float = 1.25 * u, kerb: Float = 0.2 * u, road: Float = 0.02 * u
    func at(_ i: Int, _ x: Float, _ y: Float) -> Vec3 { pts[i] + CastleMesh.right(of: dirs[i]) * x + up * y }
    for i in 0 ..< n - 1 {
      let j = i + 1
      strip(at(i, -lane, road), at(j, -lane, road), at(j, lane, road), at(i, lane, road),
            CityTone.asphalt * (0.94 + 0.08 * stable(240, i)), outward: up)
      for side: Float in [-1, 1] {
        let out = CastleMesh.right(of: dirs[i]) * side
        // Kerb face, kerb stone, sidewalk, outer edge.
        strip(at(i, side * lane, road), at(j, side * lane, road), at(j, side * lane, kerb), at(i, side * lane, kerb),
              CityTone.concrete * 0.82, outward: -out)
        strip(at(i, side * lane, kerb), at(j, side * lane, kerb), at(j, side * (lane + 0.2 * u), kerb),
              at(i, side * (lane + 0.2 * u), kerb), CityTone.concrete, outward: up)
        let pave = main * (0.94 + 0.08 * stable(241, i * 2 + (side > 0 ? 1 : 0)))
        strip(at(i, side * (lane + 0.2 * u), kerb), at(j, side * (lane + 0.2 * u), kerb), at(j, side * (lane + walk), kerb),
              at(i, side * (lane + walk), kerb), pave, outward: up)
        strip(at(i, side * (lane + walk), kerb), at(j, side * (lane + walk), kerb), at(j, side * (lane + walk), -0.1 * u),
              at(i, side * (lane + walk), -0.1 * u), main * 0.7, outward: out)
        // Edge line.
        strip(at(i, side * (lane - 0.22 * u), road + 0.01 * u), at(j, side * (lane - 0.22 * u), road + 0.01 * u),
              at(j, side * (lane - 0.14 * u), road + 0.01 * u), at(i, side * (lane - 0.14 * u), road + 0.01 * u),
              CityTone.paint * 0.92, outward: up)
        // Sidewalk joints every metre or so.
        if i % 2 == 0 {
          strip(at(i, side * (lane + 0.2 * u), kerb + 0.006 * u), at(i, side * (lane + walk), kerb + 0.006 * u),
                at(i, side * (lane + walk), kerb + 0.006 * u) + dirs[i] * (0.04 * u),
                at(i, side * (lane + 0.2 * u), kerb + 0.006 * u) + dirs[i] * (0.04 * u), main * 0.72, outward: up)
        }
      }
      // Dashed centre line.
      if i % 2 == 0 {
        strip(at(i, -0.05 * u, road + 0.01 * u), at(j, -0.05 * u, road + 0.01 * u), at(j, 0.05 * u, road + 0.01 * u),
              at(i, 0.05 * u, road + 0.01 * u), CityTone.yellow, outward: up)
      }
      if mesh.isFull { return }
    }
    // Manholes in the lanes and tree pits on the sidewalks.
    var k = 0
    for (p, d) in CastlePath.stations(along: pts, step: 5 * u, start: 2.5 * u) {
      let s = CastleMesh.right(of: d)
      let side: Float = k % 2 == 0 ? 1 : -1
      let hole = p + s * (side * lane * 0.5) + up * (road + 0.012 * u)
      mesh.prism(base: hole, r0: 0.34 * u, r1: 0.34 * u, height: 0.01 * u, sides: 8, CityTone.iron * 1.4)
      if stable(242, k) < 0.7 {
        let pit = p - s * (side * (lane + walk * 0.55)) + up * kerb
        cityDecal(pit + up * (0.006 * u), dir: d, along: 0.7 * u, across: 0.7 * u, CityTone.soil)
        cityTree(at: pit, height: (2.2 + 0.8 * stable(243, k)) * u, leaf: CityTone.grass * 0.85, index: k)
      }
      k += 1
    }
    // Zebra crossings at both ends.
    guard path.groundLength > 4 * u else { return }
    for (p, d) in [(pts[0] + dirs[0] * (0.7 * u), dirs[0]), (pts[n - 1] - dirs[n - 1] * (0.7 * u), dirs[n - 1])] {
      let s = CastleMesh.right(of: d)
      for b in 0 ..< 5 {
        let x = -lane + 0.3 * u + Float(b) * (2 * lane - 0.6 * u) / 4
        cityDecal(p + s * x + up * (road + 0.012 * u), dir: d, along: 1.0 * u, across: 0.26 * u, CityTone.paint)
      }
    }
  }

  // MARK: Cars

  /// Cars along the stroke, driving the way it was drawn: saloons and hatchbacks in the brush colour, the odd taxi
  /// and delivery van.
  mutating func cityCars() {
    for (i, st) in stationsAlong(step: 3.3 * u, jitter: 0.08 * u, kind: 250).enumerated() {
      cityCar(at: st.p, heading: st.dir, index: i)
      if mesh.isFull { break }
    }
  }

  mutating func cityCar(at p: Vec3, heading d: Vec3, index i: Int) {
    let up = CastleMesh.up
    let s = CastleMesh.right(of: d)
    let kind = stable(251, i)
    let taxi = kind < 0.16, van = kind > 0.84
    let L: Float = (van ? 2.9 : kind > 0.55 ? 2.3 : 2.7) * u, W: Float = 1.3 * u, R: Float = 0.3 * u
    let paint = taxi ? CityTone.taxi : main * (0.92 + 0.14 * stable(252, i))
    for (x, z) in [(-1, -1), (1, -1), (1, 1), (-1, 1)] as [(Float, Float)] {
      mesh.wheel(center: p + s * (x * (W / 2 - 0.08 * u)) + d * (z * (L / 2 - 0.5 * u)) + up * R, axle: s, radius: R,
                 width: 0.22 * u, CityTone.tyre, hub: CityTone.chrome, spokes: 0)
    }
    let sill = p + up * (R * 0.95)
    let bodyH: Float = 0.5 * u
    mesh.block(base: sill, forward: d, width: W, depth: L, height: bodyH, paint, topColor: paint * 1.06)
    // Bumpers, lights, plate.
    for z: Float in [-1, 1] {
      mesh.block(base: sill + d * (z * L / 2) - up * (0.04 * u), forward: d, width: W + 0.04 * u, depth: 0.12 * u,
                 height: 0.16 * u, CityTone.iron * 1.6)
      for x: Float in [-1, 1] {
        cityPane(sill + d * (z * (L / 2 + 0.005 * u)) + s * (x * (W / 2 - 0.2 * u)) + up * (0.32 * u), out: d * z,
                 w: 0.24 * u, h: 0.12 * u, z > 0 ? SIMD3(1, 0.97, 0.8) : CityTone.red)
      }
      cityPane(sill + d * (z * (L / 2 + 0.07 * u)) + up * (0.05 * u), out: d * z, w: 0.34 * u, h: 0.1 * u, CityTone.paint)
    }
    let deck = sill + up * bodyH
    if van {
      // A tall box behind a short bonnet, with a side stripe.
      let boxL = L - 0.7 * u
      let bc = deck - d * (0.35 * u)
      mesh.block(base: bc, forward: d, width: W - 0.04 * u, depth: boxL, height: 0.85 * u, paint * 1.04,
                 topColor: CityTone.paint)
      cityPane(bc + d * (boxL / 2) + up * (0.5 * u), out: d, w: W * 0.8, h: 0.5 * u, CityTone.glassDark)
      for x: Float in [-1, 1] {
        cityPane(bc + s * (x * (W / 2 - 0.02 * u)) + d * (boxL / 2 - 0.35 * u) + up * (0.52 * u), out: s * x,
                 w: 0.45 * u, h: 0.4 * u, CityTone.glassDark)
        let stripe = bc + s * (x * (W / 2 - 0.01 * u)) - d * (0.3 * u) + up * (0.3 * u)
        mesh.face([stripe - d * (boxL * 0.32) - up * (0.06 * u), stripe + d * (boxL * 0.32) - up * (0.06 * u),
                   stripe + d * (boxL * 0.32) + up * (0.06 * u), stripe - d * (boxL * 0.32) + up * (0.06 * u)],
                  CityTone.paint, outward: s * x, jitter: 0)
      }
      return
    }
    // Cabin: glass all round under a roof in the paint colour, pillars between the windows.
    let back: Float = kind > 0.55 ? -L * 0.42 : -L * 0.34, front: Float = L * 0.16
    let ch: Float = 0.46 * u
    let lo = [deck + d * back - s * (W * 0.46), deck + d * front - s * (W * 0.46), deck + d * front + s * (W * 0.46),
              deck + d * back + s * (W * 0.46)]
    let topBack = back + (kind > 0.55 ? 0.05 : 0.22) * u, topFront = front - 0.42 * u
    let hi = [deck + d * topBack - s * (W * 0.4) + up * ch, deck + d * topFront - s * (W * 0.4) + up * ch,
              deck + d * topFront + s * (W * 0.4) + up * ch, deck + d * topBack + s * (W * 0.4) + up * ch]
    mesh.hexahedron(bottom: lo, top: hi, CityTone.glassDark * 1.2, topColor: paint, jitter: 0.03)
    mesh.hexahedron(bottom: hi, top: hi.map { $0 + up * (0.06 * u) }, paint, jitter: 0)
    for x: Float in [-1, 1] {
      let a = (lo[x < 0 ? 0 : 3] + lo[x < 0 ? 1 : 2]) / 2, b = (hi[x < 0 ? 0 : 3] + hi[x < 0 ? 1 : 2]) / 2
      beam(a + s * (x * 0.02 * u), b + s * (x * 0.02 * u), width: 0.1 * u, depth: 0.05 * u, side: d, paint)
    }
    if taxi {
      mesh.block(base: hi.reduce(.zero, +) / 4 + up * (0.06 * u), forward: s, width: 0.55 * u, depth: 0.22 * u,
                 height: 0.16 * u, CityTone.paint, topColor: CityTone.taxi)
      for x: Float in [-1, 1] {
        for k in 0 ..< 8 {
          let q = sill + s * (x * W / 2) + d * ((Float(k) - 3.5) * 0.14 * u) + up * (0.4 * u)
          cityPane(q, out: s * x, w: 0.14 * u, h: 0.07 * u, k % 2 == 0 ? CityTone.iron : CityTone.paint)
          cityPane(q - up * (0.07 * u), out: s * x, w: 0.14 * u, h: 0.07 * u, k % 2 == 1 ? CityTone.iron : CityTone.paint)
        }
      }
    }
    // Wing mirrors.
    for x: Float in [-1, 1] {
      mesh.block(base: deck + d * (front - 0.25 * u) + s * (x * (W / 2 + 0.06 * u)) + up * (0.08 * u), forward: d,
                 width: 0.1 * u, depth: 0.08 * u, height: 0.1 * u, paint * 0.9)
    }
  }

  // MARK: Park

  /// A tap: a round lawn with a tree, a bench and a lamp. Along the ground: a strip of lawn with a gravel path,
  /// trees either side (leaves in the brush colour), benches, flower beds and lamps.
  mutating func cityPark() {
    let up = CastleMesh.up
    let leaf = main
    guard path.groundLength > 1.5 * u else {
      let p = path.first, f = facing, r = CastleMesh.right(of: facing)
      mesh.prism(base: p - up * (0.1 * u), r0: 2.25 * u, r1: 2.2 * u, height: 0.22 * u, sides: 12, CityTone.concrete,
                 capColor: CityTone.concrete)
      mesh.prism(base: p - up * (0.1 * u), r0: 2.05 * u, r1: 2.0 * u, height: 0.26 * u, sides: 12, CityTone.grass,
                 capColor: CityTone.grass)
      cityTree(at: p - f * (0.5 * u) - r * (0.4 * u), height: 3.2 * u, leaf: leaf, index: 0)
      cityBench(at: p + f * (0.9 * u) + up * (0.16 * u), facing: f, length: 1.3 * u)
      cityParkLamp(at: p + r * (1.3 * u) + up * (0.16 * u))
      cityFlowerBed(at: p - r * (1.2 * u) + f * (0.6 * u) + up * (0.16 * u), index: 0)
      return
    }
    let pts = path.resampled(spacing: 0.5 * u)
    let dirs = Self.headings(pts)
    let half: Float = 2.2 * u, walk: Float = 0.5 * u, lawn: Float = 0.16 * u
    func at(_ i: Int, _ x: Float, _ y: Float) -> Vec3 { pts[i] + CastleMesh.right(of: dirs[i]) * x + up * y }
    for i in 0 ..< pts.count - 1 {
      let j = i + 1
      for side: Float in [-1, 1] {
        let out = CastleMesh.right(of: dirs[i]) * side
        strip(at(i, side * walk, lawn), at(j, side * walk, lawn), at(j, side * half, lawn), at(i, side * half, lawn),
              CityTone.grass * (0.94 + 0.1 * stable(260, i * 2 + (side > 0 ? 1 : 0))), outward: up)
        strip(at(i, side * half, lawn), at(j, side * half, lawn), at(j, side * (half + 0.15 * u), -0.1 * u),
              at(i, side * (half + 0.15 * u), -0.1 * u), CityTone.concrete * 0.85, outward: out + up)
        strip(at(i, side * walk, lawn), at(j, side * walk, lawn), at(j, side * walk, 0.06 * u), at(i, side * walk, 0.06 * u),
              CityTone.grass * 0.75, outward: -out)
      }
      strip(at(i, -walk, 0.06 * u), at(j, -walk, 0.06 * u), at(j, walk, 0.06 * u), at(i, walk, 0.06 * u),
            CityTone.gravel * (0.95 + 0.07 * stable(261, i)), outward: up)
      if mesh.isFull { return }
    }
    for (k, st) in CastlePath.stations(along: pts, step: 2.6 * u, start: 1.3 * u).enumerated() {
      let s = CastleMesh.right(of: st.dir)
      let side: Float = k % 2 == 0 ? 1 : -1
      let jitterAlong = (stable(262, k) - 0.5) * 0.6 * u
      cityTree(at: st.p + s * (side * (1.4 * u)) + st.dir * jitterAlong + up * lawn,
               height: (2.8 + 1.0 * stable(263, k)) * u, leaf: leaf * (0.88 + 0.22 * stable(264, k)), index: k)
      let other = st.p - s * (side * (walk + 0.45 * u)) + up * lawn
      let r = stable(265, k)
      if r < 0.5 {
        cityBench(at: other, facing: s * side, length: 1.2 * u)
      } else if r < 0.75 {
        cityFlowerBed(at: other - s * (side * 0.5 * u), index: k)
      } else {
        cityParkLamp(at: other)
      }
      if mesh.isFull { break }
    }
  }

  mutating func cityFlowerBed(at p: Vec3, index k: Int) {
    let up = CastleMesh.up
    mesh.prism(base: p - up * (0.05 * u), r0: 0.55 * u, r1: 0.55 * u, height: 0.18 * u, sides: 8, CityTone.concrete,
               capColor: CityTone.soil)
    let tint = pick(CityTone.flowers, stable(270, k))
    for q in 0 ..< 6 {
      let a = Float(q) * 1.047 + stable(271, k)
      mesh.ball(center: p + Vec3(cos(a), 0, sin(a)) * (0.3 * u) + up * (0.22 * u), radius: 0.12 * u, sides: 5,
                q % 2 == 0 ? tint : CityTone.grass * 0.8, jitter: 0)
    }
  }

  mutating func cityParkLamp(at p: Vec3) {
    let up = CastleMesh.up
    mesh.prism(base: p, r0: 0.14 * u, r1: 0.1 * u, height: 0.25 * u, sides: 6, CityTone.iron)
    mesh.prism(base: p, r0: 0.05 * u, r1: 0.05 * u, height: 1.9 * u, sides: 6, CityTone.iron)
    mesh.prism(base: p + up * (1.9 * u), r0: 0.12 * u, r1: 0.17 * u, height: 0.3 * u, sides: 6, CityTone.lit)
    mesh.cone(base: p + up * (2.2 * u), radius: 0.22 * u, height: 0.18 * u, sides: 6, CityTone.iron)
  }

  // MARK: Street lamps

  /// Lamp posts along the kerb in the brush colour, traffic lights at the ends, and hydrants, bins and mailboxes
  /// between them.
  mutating func cityLamps() {
    guard path.groundLength > 0.5 * u else { return }
    let pts = path.resampled(spacing: 0.5 * u)
    let total = path.groundLength
    let lights = total > 4 * u
    let sts = CastlePath.stations(along: pts, step: 3 * u, start: lights ? 0 : 0.5 * min(3 * u, total))
    for (i, st) in sts.enumerated() {
      let s = CastleMesh.right(of: st.dir)
      if lights && (i == 0 || (i == sts.count - 1 && i > 1)) {
        cityTrafficLight(at: st.p, heading: i == 0 ? st.dir : -st.dir, over: s)
      } else {
        cityStreetLamp(at: st.p, over: s, index: i)
      }
      // Between this lamp and the next.
      let mid = st.p + st.dir * (1.5 * u)
      if i < sts.count - 1 || total - Float(i) * 3 * u > 2 * u {
        let r = stable(281, i)
        if r < 0.35 { cityHydrant(at: mid) }
        else if r < 0.55 { cityBin(at: mid) }
        else if r < 0.7 { cityMailbox(at: mid, facing: s) }
      }
      if mesh.isFull { break }
    }
  }

  mutating func cityStreetLamp(at p: Vec3, over s: Vec3, index i: Int) {
    let up = CastleMesh.up
    let paint = main
    let H: Float = 3.3 * u
    mesh.prism(base: p - up * (0.1 * u), r0: 0.24 * u, r1: 0.2 * u, height: 0.2 * u, sides: 8, paint * 0.8)
    mesh.prism(base: p + up * (0.1 * u), r0: 0.16 * u, r1: 0.09 * u, height: 0.7 * u, sides: 8, paint)
    mesh.prism(base: p + up * (0.8 * u), r0: 0.07 * u, r1: 0.06 * u, height: H - 0.8 * u, sides: 6, paint)
    mesh.prism(base: p + up * (1.1 * u), r0: 0.1 * u, r1: 0.1 * u, height: 0.08 * u, sides: 8, Tone.gold, bottomCap: true)
    if stable(282, i) < 0.5 {
      // Shepherd's crook: the arm curls out over the road and the lantern hangs from it.
      let top = p + up * H
      var prev = top
      let R: Float = 0.45 * u
      for k in 1 ... 6 {
        let a = Float.pi * Float(k) / 6
        let q = top + s * (R - R * cos(a)) + up * (R * sin(a))
        beam(prev, q, width: 0.08 * u, depth: 0.08 * u, side: s, paint)
        prev = q
      }
      let hook = top + s * (2 * R)
      beam(hook, hook - up * (0.15 * u), width: 0.05 * u, depth: 0.05 * u, side: s, paint)
      mesh.cone(base: hook - up * (0.3 * u), radius: 0.22 * u, height: 0.16 * u, sides: 6, paint * 0.85)
      mesh.prism(base: hook - up * (0.62 * u), r0: 0.1 * u, r1: 0.17 * u, height: 0.32 * u, sides: 6, CityTone.lit,
                 bottomCap: true)
    } else {
      // A lantern on top.
      let top = p + up * H
      mesh.prism(base: top, r0: 0.1 * u, r1: 0.14 * u, height: 0.1 * u, sides: 6, paint * 0.85)
      mesh.prism(base: top + up * (0.1 * u), r0: 0.14 * u, r1: 0.22 * u, height: 0.45 * u, sides: 6, CityTone.lit)
      mesh.cone(base: top + up * (0.55 * u), radius: 0.28 * u, height: 0.25 * u, sides: 6, paint * 0.85)
      mesh.ball(center: top + up * (0.84 * u), radius: 0.06 * u, sides: 4, Tone.gold, jitter: 0)
    }
    if stable(283, i) < 0.4 {
      // A hanging flower basket.
      let arm = p + up * (2.3 * u)
      beam(arm, arm - s * (0.4 * u), width: 0.04 * u, depth: 0.04 * u, side: up, paint)
      mesh.ball(center: arm - s * (0.4 * u) - up * (0.22 * u), radius: 0.2 * u, sides: 6, CityTone.grass * 0.8)
      for q in 0 ..< 3 {
        let a = Float(q) * 2.1
        mesh.ball(center: arm - s * (0.4 * u) - up * (0.12 * u) + Vec3(cos(a), 0, sin(a)) * (0.14 * u), radius: 0.07 * u,
                  sides: 4, pick(CityTone.flowers, stable(284, i)), jitter: 0)
      }
    }
  }

  /// A traffic light at the end of the kerb: a mast arm over the road with a signal facing traffic coming the way
  /// of `d`, and a walk signal on the post.
  mutating func cityTrafficLight(at p: Vec3, heading d: Vec3, over s: Vec3) {
    let up = CastleMesh.up
    let H: Float = 3.4 * u
    mesh.prism(base: p - up * (0.1 * u), r0: 0.22 * u, r1: 0.18 * u, height: 0.3 * u, sides: 8, CityTone.iron)
    mesh.prism(base: p, r0: 0.09 * u, r1: 0.08 * u, height: H, sides: 8, main)
    let armEnd = p + up * (H - 0.2 * u) + s * (2.2 * u)
    beam(p + up * (H - 0.2 * u), armEnd, width: 0.09 * u, depth: 0.09 * u, side: up, main)
    beam(p + up * (H - 0.9 * u), p + up * (H - 0.2 * u) + s * (0.9 * u), width: 0.05 * u, depth: 0.05 * u, side: d, main)
    // Signal head: three lights, the top one lit.
    let head = armEnd - s * (0.3 * u) - up * (0.95 * u)
    mesh.block(base: head, forward: -d, width: 0.36 * u, depth: 0.28 * u, height: 0.9 * u, CityTone.taxi * 0.9)
    let lit = Int(stable(286, 0) * 3)
    let colors: [SIMD3<Float>] = [CityTone.red, SIMD3(1, 0.65, 0.1), CityTone.green]
    for k in 0 ..< 3 {
      let c = head + up * ((0.75 - 0.3 * Float(k)) * u) - d * (0.14 * u)
      mesh.cylinder(c, c - d * (0.03 * u), r0: 0.1 * u, r1: 0.1 * u, sides: 8,
                    k == lit ? colors[k] * 1.15 : colors[k] * 0.3, capColor: k == lit ? colors[k] * 1.2 : colors[k] * 0.3)
      mesh.block(base: c + up * (0.1 * u) - d * (0.08 * u), forward: -d, width: 0.24 * u, depth: 0.12 * u,
                 height: 0.03 * u, CityTone.iron)
    }
    // Street sign and a walk signal.
    mesh.block(base: p + up * (H - 0.5 * u) + s * (0.55 * u), forward: s, width: 0.04 * u, depth: 0.8 * u,
               height: 0.2 * u, SIMD3(0.18, 0.5, 0.3))
    let walkBox = p + up * (2.0 * u) - s * (0.17 * u)
    mesh.block(base: walkBox, forward: -s, width: 0.28 * u, depth: 0.16 * u, height: 0.32 * u, CityTone.iron)
    cityPane(walkBox - s * (0.08 * u) + up * (0.16 * u), out: -s, w: 0.18 * u, h: 0.2 * u, SIMD3(0.95, 0.95, 0.9))
  }

  mutating func cityHydrant(at p: Vec3) {
    let up = CastleMesh.up
    let red = CityTone.red
    mesh.prism(base: p - up * (0.05 * u), r0: 0.2 * u, r1: 0.2 * u, height: 0.1 * u, sides: 8, red * 0.8)
    mesh.prism(base: p + up * (0.05 * u), r0: 0.14 * u, r1: 0.13 * u, height: 0.42 * u, sides: 8, red)
    mesh.prism(base: p + up * (0.45 * u), r0: 0.17 * u, r1: 0.17 * u, height: 0.06 * u, sides: 8, red * 0.85, bottomCap: true)
    mesh.ball(center: p + up * (0.56 * u), radius: 0.13 * u, sides: 8, red * 1.05)
    mesh.prism(base: p + up * (0.66 * u), r0: 0.04 * u, r1: 0.03 * u, height: 0.08 * u, sides: 5, CityTone.chrome)
    for a in [0, Float.pi] {
      let o = Vec3(cos(a), 0, sin(a))
      mesh.cylinder(p + up * (0.32 * u), p + up * (0.32 * u) + o * (0.22 * u), r0: 0.06 * u, r1: 0.06 * u, sides: 6,
                    CityTone.chrome)
    }
  }

  mutating func cityBin(at p: Vec3) {
    let up = CastleMesh.up
    mesh.prism(base: p - up * (0.05 * u), r0: 0.2 * u, r1: 0.24 * u, height: 0.68 * u, sides: 8, SIMD3(0.22, 0.42, 0.3),
               capColor: CityTone.iron)
    mesh.prism(base: p + up * (0.63 * u), r0: 0.26 * u, r1: 0.22 * u, height: 0.08 * u, sides: 8, CityTone.iron * 1.5)
  }

  mutating func cityMailbox(at p: Vec3, facing s: Vec3) {
    let up = CastleMesh.up
    let blue = SIMD3<Float>(0.18, 0.32, 0.68)
    for x: Float in [-1, 1] {
      let leg = p + CastleMesh.right(of: s) * (x * 0.18 * u)
      beam(leg, leg + up * (0.3 * u), width: 0.06 * u, depth: 0.06 * u, side: s, blue * 0.7)
    }
    mesh.block(base: p + up * (0.3 * u), forward: s, width: 0.5 * u, depth: 0.45 * u, height: 0.55 * u, blue)
    mesh.cylinder(p + up * (0.85 * u) - CastleMesh.right(of: s) * (0.25 * u),
                  p + up * (0.85 * u) + CastleMesh.right(of: s) * (0.25 * u), r0: 0.225 * u, r1: 0.225 * u, sides: 10,
                  blue)
    cityPane(p + s * (0.23 * u) + up * (0.72 * u), out: s, w: 0.3 * u, h: 0.05 * u, CityTone.iron)
  }

  // MARK: Suspension bridge

  /// A road deck along the stroke hung from two cables over two towers in the brush colour, with anchorages at
  /// the ends.
  mutating func cityBridge() {
    let total = path.groundLength
    guard total > 3 * u else { return }
    let up = CastleMesh.up
    let pts = path.resampled(spacing: 0.5 * u, smooth: 3)
    let dirs = Self.headings(pts)
    let n = pts.count
    var dist: [Float] = [0]
    for (a, b) in zip(pts, pts.dropFirst()) { dist.append(dist[dist.count - 1] + simd_length(CastlePath.flat(b - a))) }
    let len = dist[n - 1]
    let hw: Float = 1.35 * u, deckT: Float = 0.55 * u, cableX: Float = hw + 0.32 * u
    let D: Float = 3.4 * u
    let T: Float = max(3.6 * u, min(9 * u, len * 0.22))
    let t1 = len * 0.24, t2 = len * 0.76
    func at(_ i: Int, _ x: Float, _ y: Float) -> Vec3 { pts[i] + CastleMesh.right(of: dirs[i]) * x + up * y }
    /// Cable height above the deck at distance `x`.
    func cableY(_ x: Float) -> Float {
      if x >= t1 && x <= t2 {
        let m = (t1 + t2) / 2, h = (t2 - t1) / 2
        let k = (x - m) / h
        return 0.55 * u + (T - 0.75 * u) * k * k
      }
      let (a, b) = x < t1 ? (Float(0), t1) : (len, t2)
      let k = (x - a) / (b - a)
      return 0.35 * u + (T - 0.55 * u) * k - 0.5 * u * sin(.pi * k)
    }
    // Deck: road on a stiffening girder, lane lines and railings.
    for i in 0 ..< n - 1 {
      let j = i + 1
      mesh.hexahedron(bottom: [at(i, -hw, -deckT), at(j, -hw, -deckT), at(j, hw, -deckT), at(i, hw, -deckT)],
                      top: [at(i, -hw, 0), at(j, -hw, 0), at(j, hw, 0), at(i, hw, 0)], main * 0.72,
                      bottomFace: true, topColor: CityTone.asphalt, jitter: 0.03)
      if i % 2 == 0 {
        strip(at(i, -0.05 * u, 0.01 * u), at(j, -0.05 * u, 0.01 * u), at(j, 0.05 * u, 0.01 * u), at(i, 0.05 * u, 0.01 * u),
              CityTone.yellow, outward: up)
      }
      for side: Float in [-1, 1] {
        let out = CastleMesh.right(of: dirs[i]) * side
        // Truss diagonals on the girder.
        let y0: Float = i % 2 == 0 ? -0.06 * u : -deckT + 0.06 * u, y1: Float = i % 2 == 0 ? -deckT + 0.06 * u : -0.06 * u
        beam(at(i, side * (hw + 0.03 * u), y0), at(j, side * (hw + 0.03 * u), y1), width: 0.06 * u, depth: 0.04 * u,
             side: out, main * 0.95)
        beam(at(i, side * (hw - 0.08 * u), 0.45 * u), at(j, side * (hw - 0.08 * u), 0.45 * u), width: 0.06 * u,
             depth: 0.06 * u, side: up, main)
        beam(at(i, side * (hw - 0.08 * u), 0), at(i, side * (hw - 0.08 * u), 0.45 * u), width: 0.05 * u, depth: 0.05 * u,
             side: out, main)
        strip(at(i, side * (hw - 0.35 * u), 0.01 * u), at(j, side * (hw - 0.35 * u), 0.01 * u),
              at(j, side * (hw - 0.27 * u), 0.01 * u), at(i, side * (hw - 0.27 * u), 0.01 * u), CityTone.paint * 0.9,
              outward: up)
      }
      if mesh.isFull { return }
    }
    // Main cables and hangers.
    for side: Float in [-1, 1] {
      var prev: Vec3?
      for i in 0 ..< n {
        let y = cableY(dist[i])
        let q = at(i, side * cableX, y)
        if let p = prev { beam(p, q, width: 0.13 * u, depth: 0.13 * u, side: up, main * 0.92) }
        prev = q
        let nearTower = abs(dist[i] - t1) < 0.4 * u || abs(dist[i] - t2) < 0.4 * u
        if !nearTower && y > 0.6 * u && i > 0 && i < n - 1 {
          beam(q, at(i, side * cableX, -0.1 * u), width: 0.035 * u, depth: 0.035 * u, side: up, main * 0.85)
        }
      }
    }
    // Towers: two legs per tower, portal beams, a footing and a red light on top.
    for t in [t1, t2] {
      let p = Self.point(along: pts, at: t)
      let d = CastleMesh.horizontal(Self.point(along: pts, at: min(len, t + 0.5 * u)) - Self.point(along: pts, at: max(0, t - 0.5 * u)))
      let s = CastleMesh.right(of: d)
      let foot = p - up * D
      mesh.block(base: foot - up * (0.4 * u), forward: d, width: 2 * cableX + 1.4 * u, depth: 1.5 * u, height: 1.1 * u,
                 CityTone.concrete * 0.85, topColor: CityTone.concrete)
      for x: Float in [-1, 1] {
        let leg = foot + s * (x * cableX)
        mesh.block(base: leg, forward: d, width: 0.5 * u, depth: 0.6 * u, height: D + T + 0.15 * u, main, topColor: main * 1.1)
        mesh.block(base: leg + up * (D + T * 0.5), forward: d, width: 0.6 * u, depth: 0.7 * u, height: 0.15 * u, main * 0.85)
        mesh.cone(base: leg + up * (D + T + 0.15 * u), radius: 0.36 * u, height: 0.3 * u, sides: 4,
                  phase: atan2(d.z, d.x) + .pi / 4, main * 0.9)
        mesh.ball(center: leg + up * (D + T + 0.5 * u), radius: 0.08 * u, sides: 5, CityTone.red, jitter: 0)
      }
      for y in [D + T - 0.2 * u, D + T * 0.62, D - 1.0 * u] {
        mesh.block(base: foot + up * (y - 0.2 * u), forward: d, width: 2 * cableX, depth: 0.42 * u, height: 0.4 * u, main * 0.94)
      }
    }
    // Anchorages at both ends, with a lamp each side.
    for (p, d) in [(pts[0], -dirs[0]), (pts[n - 1], dirs[n - 1])] {
      mesh.block(base: p - up * D + d * (0.4 * u), forward: d, width: 2 * cableX + 0.8 * u, depth: 1.6 * u,
                 height: D + 0.55 * u, CityTone.concrete, topColor: CityTone.concrete * 0.9)
      let s = CastleMesh.right(of: d)
      for x: Float in [-1, 1] {
        let l = p + d * (0.6 * u) + s * (x * (cableX + 0.1 * u)) + up * (0.55 * u)
        beam(l, l + up * (1.0 * u), width: 0.06 * u, depth: 0.06 * u, side: s, CityTone.iron)
        mesh.ball(center: l + up * (1.1 * u), radius: 0.13 * u, sides: 6, CityTone.lit, jitter: 0)
      }
    }
  }

  // MARK: Food truck

  /// Food trucks along the stroke (a tap: one with its hatch towards you), paint in the brush colour, a striped
  /// awning, a chef at the hatch and a giant snack on the roof.
  mutating func cityFoodTruck() {
    if path.groundLength <= 0.3 * u {
      let f = facing
      cityTruck(at: path.first, heading: Vec3(-f.z, 0, f.x), index: 0)
      return
    }
    for (i, st) in stationsAlong(step: 5.5 * u, jitter: 0.1 * u, kind: 290).enumerated() {
      cityTruck(at: st.p, heading: st.dir, index: i)
      if mesh.isFull { break }
    }
  }

  mutating func cityTruck(at p: Vec3, heading d: Vec3, index i: Int) {
    let up = CastleMesh.up
    let s = CastleMesh.right(of: d)
    let L: Float = 3.6 * u, W: Float = 1.55 * u, R: Float = 0.32 * u
    let paint = main * (0.95 + 0.1 * stable(291, i))
    for (x, z) in [(-1, -1), (1, -1), (1, 1), (-1, 1)] as [(Float, Float)] {
      mesh.wheel(center: p + s * (x * (W / 2 - 0.1 * u)) + d * (z * (L / 2 - 0.62 * u)) + up * R, axle: s, radius: R,
                 width: 0.24 * u, CityTone.tyre, hub: CityTone.chrome, spokes: 0)
    }
    let floor = p + up * (R * 1.05)
    mesh.block(base: floor - up * (0.1 * u), forward: d, width: W - 0.1 * u, depth: L, height: 0.2 * u, CityTone.iron * 1.4)
    // Cab at the front.
    let cabL: Float = 1.0 * u
    let cab = floor + d * (L / 2 - cabL / 2)
    mesh.block(base: cab, forward: d, width: W, depth: cabL, height: 0.55 * u, paint)
    let lo = [cab - d * (cabL / 2) - s * (W / 2), cab + d * (cabL / 2 - 0.3 * u) - s * (W / 2),
              cab + d * (cabL / 2 - 0.3 * u) + s * (W / 2), cab - d * (cabL / 2) + s * (W / 2)].map { $0 + up * (0.55 * u) }
    let hi = [lo[0] + up * (0.6 * u), lo[1] + up * (0.6 * u) - d * (0.25 * u), lo[2] + up * (0.6 * u) - d * (0.25 * u),
              lo[3] + up * (0.6 * u)]
    mesh.hexahedron(bottom: lo, top: hi, paint, topColor: CityTone.paint)
    let ws = (lo[1] + lo[2] + hi[1] + hi[2]) / 4
    let wn = simd_normalize(simd_cross(lo[2] - lo[1], hi[1] - lo[1]))
    let wo = simd_dot(wn, d) > 0 ? wn : -wn
    let wa = s * (W * 0.42), wb = (hi[1] - lo[1]) * 0.4
    mesh.face([ws - wa - wb + wo * (0.01 * u), ws + wa - wb + wo * (0.01 * u), ws + wa + wb + wo * (0.01 * u),
               ws - wa + wb + wo * (0.01 * u)], CityTone.glassDark * 1.3, outward: wo, jitter: 0)
    for x: Float in [-1, 1] {
      cityPane(cab + s * (x * W / 2) + up * (0.85 * u) - d * (0.1 * u), out: s * x, w: 0.45 * u, h: 0.38 * u,
               CityTone.glassDark * 1.3)
      cityPane(cab + d * (cabL / 2) + s * (x * (W / 2 - 0.22 * u)) + up * (0.32 * u), out: d, w: 0.22 * u, h: 0.14 * u,
               SIMD3(1, 0.97, 0.8))
      mesh.block(base: cab + s * (x * (W / 2 + 0.08 * u)) + d * (0.2 * u) + up * (0.9 * u), forward: d, width: 0.08 * u,
                 depth: 0.06 * u, height: 0.2 * u, CityTone.iron)
    }
    mesh.block(base: cab + d * (cabL / 2) - up * (0.05 * u), forward: d, width: W + 0.04 * u, depth: 0.12 * u,
               height: 0.18 * u, CityTone.chrome)
    // The box: paint over a cream stripe, a serving hatch on the right with a counter and a striped awning.
    let boxL = L - cabL - 0.05 * u, boxH: Float = 1.65 * u
    let box = floor + d * (-L / 2 + boxL / 2)
    mesh.block(base: box, forward: d, width: W, depth: boxL, height: boxH, paint, topColor: CityTone.paint)
    for x: Float in [-1, 1] {
      let side = box + s * (x * (W / 2 + 0.005 * u))
      mesh.face([side - d * (boxL / 2) + up * (0.12 * u), side + d * (boxL / 2) + up * (0.12 * u),
                 side + d * (boxL / 2) + up * (0.36 * u), side - d * (boxL / 2) + up * (0.36 * u)], CityTone.paint,
                outward: s * x, jitter: 0)
    }
    let hatch = box + s * (W / 2) + up * (1.0 * u)
    let hatchL = boxL * 0.66
    cityPane(hatch, out: s, w: hatchL, h: 0.62 * u, CityTone.lit * 0.75)
    mesh.block(base: hatch - up * (0.36 * u) + s * (0.15 * u), forward: s, width: hatchL + 0.1 * u, depth: 0.32 * u,
               height: 0.06 * u, CityTone.chrome)
    // The chef peeking out: a round face and a tall white hat.
    let chef = hatch + s * (0.08 * u) - d * (hatchL * 0.22) - up * (0.02 * u)
    mesh.ball(center: chef, radius: 0.17 * u, sides: 7, Tone.skin, jitter: 0.03)
    mesh.prism(base: chef + up * (0.12 * u), r0: 0.14 * u, r1: 0.16 * u, height: 0.18 * u, sides: 7, CityTone.paint)
    mesh.ball(center: chef + up * (0.34 * u), radius: 0.17 * u, sides: 7, CityTone.paint, jitter: 0.02)
    for k in 0 ..< 3 {
      let cup = hatch - up * (0.3 * u) + s * (0.2 * u) + d * ((Float(k) * 0.22 + 0.15) * u)
      mesh.prism(base: cup, r0: 0.05 * u, r1: 0.065 * u, height: 0.14 * u, sides: 5, pick(CityTone.flowers, stable(292, i * 3 + k)))
    }
    // Awning: stripes along the truck, alternating paint and white, sloping out and down.
    let aTop = hatch + up * (0.42 * u), aOut = aTop + s * (0.75 * u) - up * (0.3 * u)
    let stripes = 7
    for k in 0 ..< stripes {
      let z0 = -hatchL / 2 - 0.1 * u + (hatchL + 0.2 * u) * Float(k) / Float(stripes)
      let z1 = -hatchL / 2 - 0.1 * u + (hatchL + 0.2 * u) * Float(k + 1) / Float(stripes)
      let c = k % 2 == 0 ? paint * 0.85 : CityTone.paint
      mesh.doubleFace([aTop + d * z0, aTop + d * z1, aOut + d * z1, aOut + d * z0], c)
      // Scalloped valance.
      mesh.doubleFace([aOut + d * z0, aOut + d * z1, aOut + d * ((z0 + z1) / 2) - up * (0.14 * u)], c)
    }
    // String lights along the awning edge.
    for k in 0 ... 6 {
      let z = -hatchL / 2 + hatchL * Float(k) / 6
      mesh.ball(center: aOut + d * z - up * (0.2 * u + 0.05 * u * Float(k % 2)), radius: 0.05 * u, sides: 4,
                pick(CityTone.flowers, stable(293, k)), jitter: 0)
    }
    // A chalkboard sign on the pavement by the hatch.
    let board = p + s * (W / 2 + 1.0 * u) - d * (hatchL * 0.5)
    for x: Float in [-1, 1] {
      let a = board + s * (x * 0.22 * u), b = board + up * (0.85 * u)
      let wv = d * (0.3 * u)
      mesh.face([a - wv, a + wv, b + wv, b - wv], CityTone.iron * 1.2, outward: s * x + up * 0.3, jitter: 0)
      let m = (a + b) / 2 + s * (x * 0.012 * u)
      for k in 0 ..< 3 {
        let y = Float(k - 1) * 0.12 * u
        let q = m + up * y + (b - a) * 0 - s * (x * 0.0)
        mesh.face([q - d * (0.18 * u), q + d * (0.18 * u), q + d * (0.18 * u) + up * (0.04 * u), q - d * (0.18 * u) + up * (0.04 * u)],
                  CityTone.paint * 0.9, outward: s * x + up * 0.3, jitter: 0)
      }
    }
    // The giant snack on the roof: a donut, a burger or a hot dog.
    let roof = box + up * boxH
    let snack = stable(294, i)
    if snack < 0.34 {
      let c = roof + up * (0.75 * u)
      cityDonut(center: c, axis: s, radius: 0.55 * u, tube: 0.24 * u)
      beam(roof, c - up * (0.6 * u), width: 0.08 * u, depth: 0.08 * u, side: s, CityTone.iron)
    } else if snack < 0.67 {
      var y: Float = 0.05 * u
      let layers: [(Float, Float, SIMD3<Float>)] = [(0.6, 0.2, SIMD3(0.86, 0.58, 0.28)), (0.66, 0.14, SIMD3(0.36, 0.6, 0.22)),
                                                   (0.62, 0.18, SIMD3(0.38, 0.22, 0.14)), (0.66, 0.06, SIMD3(1, 0.8, 0.2))]
      for (r, h, c) in layers {
        mesh.prism(base: roof + up * y, r0: r * u, r1: r * u, height: h * u, sides: 10, c, bottomCap: true)
        y += h * u
      }
      let bun = roof + up * y
      mesh.prism(base: bun, r0: 0.62 * u, r1: 0.5 * u, height: 0.2 * u, sides: 10, SIMD3(0.9, 0.62, 0.3))
      mesh.cone(base: bun + up * (0.2 * u), radius: 0.5 * u, height: 0.25 * u, sides: 10, SIMD3(0.92, 0.65, 0.32))
      for k in 0 ..< 6 {
        let a = Float(k) * 1.05 + 0.3
        mesh.ball(center: bun + up * (0.32 * u) + Vec3(cos(a), 0, sin(a)) * (0.28 * u), radius: 0.035 * u, sides: 4,
                  CityTone.paint, jitter: 0)
      }
    } else {
      let c = roof + up * (0.35 * u)
      let half = boxL * 0.38
      for x: Float in [-1, 1] {
        mesh.cylinder(c - d * half + s * (x * 0.17 * u), c + d * half + s * (x * 0.17 * u), r0: 0.22 * u, r1: 0.22 * u,
                      sides: 8, SIMD3(0.9, 0.62, 0.3))
      }
      mesh.cylinder(c - d * (half + 0.25 * u) + up * (0.12 * u), c + d * (half + 0.25 * u) + up * (0.12 * u), r0: 0.17 * u,
                    r1: 0.17 * u, sides: 8, SIMD3(0.72, 0.26, 0.18))
      var prev = c - d * half + up * (0.3 * u)
      for k in 1 ... 8 {
        let q = c - d * half + d * (2 * half * Float(k) / 8) + up * (0.3 * u) + s * ((k % 2 == 0 ? -1 : 1) * 0.08 * u)
        beam(prev, q, width: 0.05 * u, depth: 0.04 * u, side: up, SIMD3(1, 0.82, 0.15))
        prev = q
      }
    }
  }

  /// A frosted donut standing on its edge, its hole along `axis`.
  mutating func cityDonut(center c: Vec3, axis: Vec3, radius R: Float, tube r: Float) {
    let a = simd_normalize(axis)
    let (e1, e2) = CastleMesh.basis(around: a)
    let seg = 12, sides = 6
    func pt(_ i: Int, _ j: Int) -> (Vec3, Vec3) {
      let t = 2 * Float.pi * Float(i) / Float(seg), b = 2 * Float.pi * Float(j) / Float(sides)
      let radial = e1 * cos(t) + e2 * sin(t)
      let tc = c + radial * R
      return (tc + radial * (r * cos(b)) + a * (r * sin(b)), tc)
    }
    let dough = SIMD3<Float>(0.9, 0.64, 0.34), icing = SIMD3<Float>(0.98, 0.55, 0.72)
    for i in 0 ..< seg {
      for j in 0 ..< sides {
        let (p00, c0) = pt(i, j), (p10, c1) = pt(i + 1, j)
        let p11 = pt(i + 1, j + 1).0, p01 = pt(i, j + 1).0
        let mid = (p00 + p10 + p11 + p01) / 4
        let b = 2 * Float.pi * (Float(j) + 0.5) / Float(sides)
        strip(p00, p10, p11, p01, sin(b) > -0.1 ? icing : dough, outward: mid - (c0 + c1) / 2)
      }
    }
    for k in 0 ..< 8 {
      let t = Float(k) * 0.785 + 0.2
      let q = c + (e1 * cos(t) + e2 * sin(t)) * R + a * (r * 1.02)
      mesh.block(base: q, forward: e1 * cos(t + 1) + e2 * sin(t + 1), width: 0.04 * u, depth: 0.12 * u, height: 0.04 * u,
                 pick(CityTone.flowers, stable(295, k)), jitter: 0)
    }
  }
}
