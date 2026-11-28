// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// Demo strokes for CraftBuilder+Made.swift (the Structures page): fences, railings and lamps run along the ground,
// pipes turn corners in the air, the staircase spirals up, the treehouse walkway winds through the air.

import BrushKit
import PlumeMath
import simd

extension CraftKind {
  static func demoMade(_ k: CraftKind) -> DemoStroke? {
    typealias D = DemoStroke
    /// A gentle curve along the floor.
    func along(_ size: Float, _ color: SIMD3<Float>, bend: Float = 1.2) -> DemoStroke {
      D(points: D.curve { t in Vec3(-3.5 + 7 * t, 0, bend * sin(t * 4)) }, size: size, color: color)
    }
    switch k {
    case .picketFence:
      return along(0.7, SIMD3(0.96, 0.96, 0.94))
    case .wroughtIron:
      return along(0.8, SIMD3(0.14, 0.14, 0.16), bend: 0.9)
    case .streetLamps:
      return D(points: D.curve { t in Vec3(-3.5 + 7 * t, 0, 1.0 * sin(t * 3)) }, size: 0.55, color: SIMD3(0.1, 0.26, 0.18))
    case .industrialPipes:
      // A run with square-ish corners: along, up, along and back.
      let corners: [Vec3] = [Vec3(-3.5, 1.2, 0), Vec3(-0.8, 1.2, 0), Vec3(-0.8, 3.4, 0), Vec3(2.2, 3.4, 0), Vec3(2.2, 3.4, 1.8),
                             Vec3(3.6, 3.4, 1.8)]
      var pts: [Vec3] = []
      for k in 0 ..< corners.count - 1 {
        for j in 0 ..< 12 { pts.append(corners[k] + (corners[k + 1] - corners[k]) * (Float(j) / 12)) }
      }
      pts.append(corners[corners.count - 1])
      return D(points: pts, size: 0.45, color: SIMD3(0.64, 0.65, 0.68))
    case .dominoRun:
      return D(points: D.curve(80) { t in Vec3(-3.4 + 6.8 * t, 0, 1.4 * sin(t * 5.5)) }, size: 0.5, color: SIMD3(0.95, 0.94, 0.9))
    case .staircase:
      return D(points: D.curve(90) { t in
        let a = t * 1.7 * .pi
        return Vec3(2.2 * cos(a), 0.3 + 4.2 * t, 2.2 * sin(a))
      }, size: 0.8, color: SIMD3(0.6, 0.4, 0.22))
    case .buildingBricks:
      return along(0.6, SIMD3(0.7, 0.7, 0.7), bend: 1.0)
    case .voxelBlocks:
      return along(0.7, SIMD3(0.6, 0.6, 0.6))
    case .mosaic:
      return D(points: D.curve { t in Vec3(-3.5 + 7 * t, 0.05, 1.3 * sin(t * 4)) }, size: 1.0, color: SIMD3(0.12, 0.34, 0.7))
    case .treehouse:
      return D(points: D.curve(80) { t in Vec3(-3.5 + 7 * t, 3 + 0.6 * sin(t * 3), 1.6 * sin(t * 4.5)) }, size: 0.8,
               color: SIMD3(0.62, 0.44, 0.28))
    default:
      return nil
    }
  }
}
