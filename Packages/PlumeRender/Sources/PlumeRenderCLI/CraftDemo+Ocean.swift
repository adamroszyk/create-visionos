// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// Demo strokes for CraftBuilder+Ocean.swift: swimmers drawn through the water the way they would swim (a school
// swooping, mantas gliding in a wide bank, koi weaving low), the wave and the wreck along the sea floor.

import BrushKit
import PlumeMath
import simd

extension CraftKind {
  static func demoOcean(_ k: CraftKind) -> DemoStroke? {
    switch k {
    case .fishSchool:
      return DemoStroke(points: DemoStroke.curve(80) { t in Vec3(-3.5 + 7 * t, 2.6 + 1.3 * sin(t * 5), 1.0 * cos(t * 3.5)) },
                        size: 0.9, color: SIMD3(0.4, 0.55, 0.72))
    case .curlingWave:
      // Turned so its face and barrel look out at the icon camera.
      return DemoStroke(points: DemoStroke.curve { t in
        let x = -3.8 + 7.6 * t, z = 1.0 * sin(t * 3)
        return Vec3(-0.857 * x - 0.516 * z, 0, 0.516 * x - 0.857 * z)
      }, size: 1.3,
                        color: SIMD3(0.06, 0.5, 0.62), pressure: { t in 0.7 + 0.3 * sin(.pi * t) })
    case .bubbles:
      return DemoStroke(points: DemoStroke.curve { t in Vec3(-2.5 + 5 * t + 0.5 * sin(t * 8), 0.6 + 5 * t, 0.6 * cos(t * 6)) },
                        size: 0.9, color: SIMD3(0.62, 0.86, 0.96), pressure: { t in 0.6 + 0.4 * t })
    case .koi:
      return DemoStroke(points: DemoStroke.curve(80) { t in Vec3(-3.5 + 7 * t, 1.2 + 0.2 * sin(t * 4), 1.4 * sin(t * 4.5)) },
                        size: 1.0, color: SIMD3(0.95, 0.38, 0.08))
    case .mantaRays:
      return DemoStroke(points: DemoStroke.curve(80) { t in Vec3(-3.6 + 7.2 * t, 3 + 1.2 * sin(t * 3.5), 1.4 * cos(t * 3)) },
                        size: 1.5, color: SIMD3(0.2, 0.27, 0.38))
    case .glowingPlankton:
      return DemoStroke(points: DemoStroke.curve(80) { t in Vec3(-3.5 + 7 * t, 2.5 + 1.2 * sin(t * 6), 1.0 * cos(t * 4)) },
                        size: 1.1, color: SIMD3(0.2, 0.62, 1.0), pressure: { t in 0.6 + 0.4 * sin(.pi * t) })
    case .seahorses:
      return DemoStroke(points: DemoStroke.curve { t in Vec3(-3.5 + 7 * t, 1.5 + 0.8 * t + 0.3 * sin(t * 5), 0.4 * sin(t * 3)) },
                        size: 1.1, color: SIMD3(0.96, 0.68, 0.16))
    case .seaTurtles:
      return DemoStroke(points: DemoStroke.curve(80) { t in Vec3(-3.6 + 7.2 * t, 2.6 + 0.9 * sin(t * 4), 1.0 * cos(t * 3)) },
                        size: 1.5, color: SIMD3(0.46, 0.33, 0.17))
    case .shipwreck:
      return DemoStroke(points: DemoStroke.curve { t in Vec3(-3.6 + 7.2 * t, 0, 0.6 * sin(t * 3)) }, size: 1.5,
                        color: SIMD3(0.55, 0.3, 0.22), pressure: { t in 0.7 + 0.3 * sin(.pi * t) })
    case .nautilus:
      return DemoStroke(points: DemoStroke.curve(80) { t in Vec3(-3.5 + 7 * t, 2.5 + 1.0 * sin(t * 5), 0.8 * cos(t * 4)) },
                        size: 1.1, color: SIMD3(0.68, 0.32, 0.12))
    default:
      return nil
    }
  }
}
