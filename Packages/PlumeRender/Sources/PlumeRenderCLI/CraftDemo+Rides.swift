// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// Demo strokes for CraftBuilder+Rides.swift: tracks laid along the floor, a coaster climbing over two hills, a
// marble run and a water slide winding down, bridges spanning (the rope bridge sagging) and a boardwalk over the water.

import BrushKit
import PlumeMath
import simd

extension CraftKind {
  static func demoRides(_ k: CraftKind) -> DemoStroke? {
    let curve = DemoStroke.curve
    switch k {
    case .railwayTrack:
      return DemoStroke(points: curve(60) { t in Vec3(-3.6 + 7.2 * t, 0.12, 1.3 * sin(t * 4)) }, size: 0.9,
                        color: SIMD3(0.42, 0.3, 0.2))
    case .rollerCoaster:
      return DemoStroke(points: curve(120) { t in
        let hill = 2.8 * exp(-pow((t - 0.3) / 0.13, 2)) + 1.5 * exp(-pow((t - 0.68) / 0.1, 2))
        return Vec3(-3.6 + 7.2 * t, 0.9 + hill, 1.3 * sin(t * 4.2))
      }, size: 0.6, color: SIMD3(0.86, 0.14, 0.14))
    case .toyTrain:
      return DemoStroke(points: curve(60) { t in Vec3(-3.4 + 6.8 * t, 0.02, 1.4 * sin(t * 4.5)) }, size: 0.9,
                        color: SIMD3(0.88, 0.16, 0.14))
    case .monorail:
      return DemoStroke(points: curve(80) { t in Vec3(-3.6 + 7.2 * t, 2.4 + 0.3 * sin(t * 3), 1.4 * sin(t * 3.5)) },
                        size: 0.7, color: SIMD3(0.16, 0.45, 0.88))
    case .marbleRun:
      // A spiral tower winding down.
      return DemoStroke(points: curve(140) { t in
        let a = t * 2 * .pi * 1.6
        return Vec3(2.4 * cos(a), 4.2 - 3.4 * t, 2.4 * sin(a))
      }, size: 0.8, color: SIMD3(0.2, 0.5, 0.95))
    case .waterSlide:
      return DemoStroke(points: curve(120) { t in
        Vec3(-3.4 + 6.8 * t, 0.5 + 4 * pow(1 - t, 1.4), 1.5 * sin(t * 4.2))
      }, size: 0.9, color: SIMD3(0.98, 0.55, 0.1))
    case .suspensionBridge:
      return DemoStroke(points: curve(80) { t in Vec3(-3.8 + 7.6 * t, 1.6 + 0.15 * sin(.pi * t), 0.6 * sin(t * 2.5)) },
                        size: 0.5, color: SIMD3(0.78, 0.26, 0.13))
    case .trussBridge:
      return DemoStroke(points: curve(60) { t in Vec3(-3.6 + 7.2 * t, 1.3 + 0.2 * sin(.pi * t), 0.4 * sin(t * 3)) },
                        size: 0.7, color: SIMD3(0.56, 0.2, 0.13))
    case .ropeBridge:
      return DemoStroke(points: curve(60) { t in Vec3(-3.6 + 7.2 * t, 2.6 - 1.1 * sin(.pi * t), 0.3 * sin(t * 3)) },
                        size: 0.75, color: SIMD3(0.6, 0.44, 0.28))
    case .boardwalk:
      return DemoStroke(points: curve(60) { t in Vec3(-3.6 + 7.2 * t, 0.5, 1.3 * sin(t * 4)) }, size: 0.8,
                        color: SIMD3(0.62, 0.52, 0.42))
    default:
      return nil
    }
  }
}
