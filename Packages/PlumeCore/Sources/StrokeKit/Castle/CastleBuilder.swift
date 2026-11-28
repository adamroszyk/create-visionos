// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// Builds one castle piece from a stroke. Sizes are in modules (`u`, the brush size in canvas units): a curtain wall
// is about 3 modules tall, a knight 2. The brush colour paints the piece's main surface (stone, cloth, tiles, grass,
// leaves); trim, windows, wood and roofs come from a small fixed palette so every colour still reads as a castle.
// Pieces live in the CastleBuilder+*.swift files.

import simd
import PlumeMath
import BrushKit

struct CastleBuilder {
  let path: CastlePath
  /// One module in canvas units.
  let u: Float
  /// The brush colour (gamma RGB).
  let main: SIMD3<Float>
  let rng: StatelessRng
  /// Which way a piece with no direction of its own faces (ground plane, unit).
  let facing: Vec3
  var mesh: CastleMesh
  private var saltCounter: Int32 = 1000

  init(path: CastlePath, u: Float, color: SIMD3<Float>, seed: Int32, facing: Vec3) {
    self.path = path
    self.u = u
    main = color
    rng = StatelessRng(seed: seed)
    self.facing = facing
    mesh = CastleMesh(seed: seed)
  }

  mutating func build(_ piece: CastlePiece) {
    guard !path.raw.isEmpty else { return }
    switch piece {
    case .wall: curtainWall(joints: .pier, bricks: false)
    case .brickWall: curtainWall(joints: .none, bricks: true)
    case .rampart: curtainWall(joints: .tower, bricks: false)
    case .tower: standingTower(.tower)
    case .spire: standingTower(.spire)
    case .keep: keep()
    case .gatehouse: gatehouse()
    case .bridge: bridge()
    case .stairs: stairs()
    case .ladder: ladder()
    case .roof: tiledRoof()
    case .village: village()
    case .knights: knights()
    case .banner: banner()
    case .island: island()
    case .trees: trees()
    case .windmill: windmill()
    case .chapel: chapel()
    case .well: wells()
    case .tents: tents()
    case .market: market()
    case .palisade: palisade()
    case .road: road()
    case .river: river()
    case .cart: carts()
    case .catapult: catapults()
    case .cavalry: cavalry()
    case .dragon: dragon()
    case .cliff: cliff()
    case .field: field()
    default: KitBuilders.table[piece.rawValue]?(&self)
    }
  }

  // MARK: Palette (gamma RGB)

  enum Tone {
    static let window = SIMD3<Float>(0.09, 0.08, 0.11)
    static let wood = SIMD3<Float>(0.47, 0.30, 0.17)
    static let darkWood = SIMD3<Float>(0.30, 0.19, 0.11)
    static let gold = SIMD3<Float>(0.96, 0.74, 0.25)
    static let steel = SIMD3<Float>(0.63, 0.66, 0.70)
    static let darkSteel = SIMD3<Float>(0.36, 0.38, 0.42)
    static let stone = SIMD3<Float>(0.80, 0.76, 0.69)
    static let rock = SIMD3<Float>(0.52, 0.50, 0.49)
    static let dirt = SIMD3<Float>(0.55, 0.37, 0.22)
    static let plaster = SIMD3<Float>(0.93, 0.89, 0.80)
    static let skin = SIMD3<Float>(0.93, 0.74, 0.60)
    /// Roof tiles: red, slate, brown, terracotta, blue, moss.
    static let roofs: [SIMD3<Float>] = [
      SIMD3(0.70, 0.22, 0.18), SIMD3(0.36, 0.43, 0.53), SIMD3(0.50, 0.31, 0.21),
      SIMD3(0.82, 0.43, 0.26), SIMD3(0.30, 0.37, 0.64), SIMD3(0.42, 0.52, 0.32),
    ]
    static let flags: [SIMD3<Float>] = [
      SIMD3(0.86, 0.18, 0.20), SIMD3(0.20, 0.38, 0.80), SIMD3(0.96, 0.74, 0.20), SIMD3(0.20, 0.60, 0.35),
    ]
  }

  var trim: SIMD3<Float> { main * 0.82 }
  var plinth: SIMD3<Float> { main * 0.68 }

  /// A fresh random number in [0, 1): each call draws the next salt, so pieces built in the same order always
  /// get the same values.
  mutating func rand() -> Float {
    saltCounter &+= 1
    return rng.in01(saltCounter)
  }

  /// A seeded value that stays put for the `index`-th item of `kind`, however many items come before or after.
  func stable(_ kind: Int32, _ index: Int) -> Float {
    rng.in01(kind &* 7919 &+ Int32(truncatingIfNeeded: index))
  }

  func pick<T>(_ list: [T], _ r: Float) -> T { list[min(list.count - 1, Int(r * Float(list.count)))] }

  /// Roof colour of the whole stroke.
  var strokeRoof: SIMD3<Float> { pick(Tone.roofs, stable(1, 0)) }
  var strokeFlag: SIMD3<Float> { pick(Tone.flags, stable(2, 0)) }

  // MARK: Shared parts

  /// A slab between two ground points: `halfWidth` either side of the line, from `bottom` to `top` above each end
  /// (heights relative to a.y and b.y). `offset` shifts it sideways.
  mutating func slab(_ a: Vec3, _ b: Vec3, halfWidth hw: Float, bottom: Float, top: Float, offset: Float = 0,
                     _ color: SIMD3<Float>, topColor: SIMD3<Float>? = nil, jitter: Float = 0.04) {
    let d = CastleMesh.horizontal(b - a)
    let s = CastleMesh.right(of: d)
    let l = s * (offset - hw), r = s * (offset + hw)
    let up = CastleMesh.up
    mesh.hexahedron(bottom: [a + l + up * bottom, b + l + up * bottom, b + r + up * bottom, a + r + up * bottom],
                    top: [a + l + up * top, b + l + up * top, b + r + up * top, a + r + up * top],
                    color, topColor: topColor, jitter: jitter)
  }

  /// A square-section bar from `p` to `q` (rails, poles, spears), `side` hinting which way its width runs.
  mutating func beam(_ p: Vec3, _ q: Vec3, width: Float, depth: Float, side: Vec3, _ color: SIMD3<Float>) {
    let axis = q - p
    let len = simd_length(axis)
    guard len > 1e-6 else { return }
    let f = axis / len
    var r = side - f * simd_dot(side, f)
    if simd_length(r) < 1e-4 { r = abs(f.y) < 0.9 ? simd_cross(CastleMesh.up, f) : Vec3(1, 0, 0) }
    r = simd_normalize(r)
    let up = simd_cross(f, r)
    mesh.box(center: (p + q) / 2, right: r, up: up, forward: f, half: Vec3(width / 2, depth / 2, len / 2), color)
  }

  /// A dark window set into a wall facing `out`, with a lighter sill, centred at `c` (on the wall surface).
  mutating func window(at c: Vec3, facing out: Vec3, width w: Float, height h: Float, arched: Bool = true) {
    let o = CastleMesh.horizontal(out)
    let base = c - CastleMesh.up * (h / 2)
    mesh.block(base: base, forward: o, width: w, depth: 0.08 * u, height: h, Tone.window, jitter: 0)
    if arched {
      let r = CastleMesh.right(of: o)
      let top = c + CastleMesh.up * (h / 2) + o * (0.04 * u)
      mesh.face([top - r * (w / 2), top + r * (w / 2), top + CastleMesh.up * (w * 0.45)], Tone.window, outward: o, jitter: 0)
    }
    mesh.block(base: base - CastleMesh.up * (0.08 * u) + o * (0.05 * u), forward: o, width: w * 1.35, depth: 0.16 * u,
               height: 0.09 * u, trim * 1.12)
  }

  /// A pennant on a thin pole rising from `top`, flying towards `toward`.
  mutating func pennant(on top: Vec3, toward: Vec3, height h: Float, _ color: SIMD3<Float>) {
    let r = CastleMesh.horizontal(toward)
    let tip = top + CastleMesh.up * h
    beam(top, tip, width: 0.07 * u, depth: 0.07 * u, side: r, Tone.darkSteel)
    let a = tip - CastleMesh.up * (0.05 * u), b = tip - CastleMesh.up * (h * 0.42)
    let fly = (a + b) / 2 + r * (h * 0.75) + CastleMesh.up * (0.05 * u)
    mesh.doubleFace([a, b, fly], color)
  }

  enum TowerRoof { case cone, needle, flat }

  /// A round (faceted) tower standing on `base`, `height` to the top of its parapet.
  mutating func roundTower(base b: Vec3, radius R: Float, height H: Float, sides n: Int = 10, roof: TowerRoof,
                           roofColor: SIMD3<Float>, flag: SIMD3<Float>?, windows: Bool = true, phase: Float = 0) {
    let up = CastleMesh.up
    let H = max(H, 1.6 * u)
    let foot = min(0.6 * u, H * 0.15)
    mesh.prism(base: b - up * (0.2 * u), r0: R * 1.14, r1: R * 1.08, height: foot + 0.2 * u, sides: n, phase: phase, plinth)
    let shaftTop = H - 0.55 * u
    mesh.prism(base: b + up * foot, r0: R, r1: R * 0.97, height: shaftTop - foot, sides: n, phase: phase, main,
               topCap: false)
    if H > 5 * u {
      for f: Float in [0.36, 0.68] {
        mesh.prism(base: b + up * (H * f), r0: R * 0.99 + 0.12 * u, r1: R * 0.99 + 0.12 * u, height: 0.18 * u,
                   sides: n, phase: phase, trim, bottomCap: true)
      }
    }
    if windows {
      var row = 0
      var y = 1.7 * u
      while y < shaftTop - 1.4 * u {
        for i in 0 ..< n where (i + row * 2) % 4 == 0 {
          let a = phase + 2 * Float.pi * (Float(i) + 0.5) / Float(n)
          let dir = Vec3(cos(a), 0, sin(a))
          let rr = R * (1 - 0.03 * y / H) * cos(Float.pi / Float(n))
          window(at: b + dir * rr + up * y, facing: dir, width: 0.34 * u, height: 0.62 * u)
        }
        row += 1
        y += 2.1 * u
      }
    }
    // Corbelled parapet.
    let pr = R * 1.18
    mesh.prism(base: b + up * (shaftTop - 0.45 * u), r0: R * 0.97, r1: pr, height: 0.45 * u, sides: n, phase: phase,
               trim, topCap: false)
    mesh.prism(base: b + up * shaftTop, r0: pr, r1: pr, height: 0.55 * u, sides: n, phase: phase, main,
               capColor: plinth * 1.1)
    let top = b + up * H
    switch roof {
    case .flat:
      let ap = pr * cos(Float.pi / Float(n))
      let facet = 2 * pr * sin(Float.pi / Float(n))
      for i in 0 ..< n where i % 2 == 0 {
        let a = phase + 2 * Float.pi * (Float(i) + 0.5) / Float(n)
        let dir = Vec3(cos(a), 0, sin(a))
        mesh.block(base: top + dir * (ap - 0.18 * u), forward: dir, width: facet * 0.78, depth: 0.36 * u,
                   height: 0.5 * u, main, topColor: trim)
      }
      if let flag { pennant(on: top, toward: facing, height: 2.2 * u, flag) }
    case .cone, .needle:
      let rr = R * 1.32
      let h = roof == .cone ? R * 2.3 : R * 4.4
      mesh.prism(base: top - up * (0.12 * u), r0: rr, r1: rr, height: 0.14 * u, sides: n, phase: phase, roofColor * 0.75)
      mesh.cone(base: top + up * (0.02 * u), radius: rr, height: h, sides: n, phase: phase, roofColor, bottomCap: true)
      if roof == .needle {
        mesh.prism(base: top + up * (h * 0.55), r0: rr * 0.48, r1: rr * 0.48, height: 0.12 * u, sides: n,
                   phase: phase, Tone.gold, bottomCap: true)
      }
      let apex = top + up * (h - 0.1 * u)
      if let flag {
        pennant(on: apex, toward: facing, height: 1.6 * u, flag)
      } else {
        mesh.prism(base: apex, r0: 0.09 * u, r1: 0.0, height: 0.6 * u, sides: 4, Tone.gold)
      }
    }
  }

  /// A square merlon row along the top of a run from `a` to `b` (heights above each end), `depth` across.
  mutating func merlons(_ a: Vec3, _ b: Vec3, depth: Float, offset: Float = 0, pitch: Float = 1.0) {
    let len = simd_length(CastlePath.flat(b - a))
    guard len > 0.3 * u else { return }
    let d = CastleMesh.horizontal(b - a)
    let s = CastleMesh.right(of: d)
    let n = max(1, Int((len / (pitch * u)).rounded()))
    let step = len / Float(n)
    for k in 0 ..< n {
      let t = (Float(k) + 0.5) / Float(n)
      let p = a + (b - a) * t + s * offset
      mesh.block(base: p - CastleMesh.up * (0.02 * u), forward: d, width: depth, depth: step * 0.55,
                 height: 0.55 * u, main, topColor: trim * 1.1)
    }
  }
}
