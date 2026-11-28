// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// Demo strokes for the fifth wave of procedural brushes: each batch file (CraftDemo+<Batch>.swift) says how its kinds
// are drawn (points about 8 units across round the origin, size, colour, roll and pressure over t in 0...1).

import BrushKit
import PlumeMath
import simd

struct DemoStroke {
  var points: [Vec3]
  var size: Float
  var color: SIMD3<Float>
  var roll: (Float) -> Float = { _ in 0 }
  var pressure: (Float) -> Float = { _ in 1 }

  static func curve(_ n: Int = 60, _ f: (Float) -> Vec3) -> [Vec3] { (0 ... n).map { f(Float($0) / Float(n)) } }

  /// A gentle S along the ground, the default for anything laid on the floor.
  static func ground(size: Float, color: SIMD3<Float>) -> DemoStroke {
    DemoStroke(points: curve { t in Vec3(-3.5 + 7 * t, 0, 1.2 * sin(t * 4)) }, size: size, color: color)
  }
}

extension CraftKind {
  static func demoStroke(_ k: CraftKind) -> DemoStroke {
    if let d = demoRides(k) { return d }
    if let d = demoWalls(k) { return d }
    if let d = demoMade(k) { return d }
    if let d = demoArchitecture(k) { return d }
    if let d = demoWoodland(k) { return d }
    if let d = demoFlowers(k) { return d }
    if let d = demoOcean(k) { return d }
    if let d = demoSky(k) { return d }
    if let d = demoCritters(k) { return d }
    if let d = demoToys(k) { return d }
    return .ground(size: 0.8, color: SIMD3(0.7, 0.7, 0.7))
  }
}
