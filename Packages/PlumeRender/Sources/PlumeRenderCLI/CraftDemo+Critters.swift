// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// Demo strokes for CraftBuilder+Critters.swift.

import BrushKit
import PlumeMath
import simd

extension CraftKind {
  static func demoCritters(_ k: CraftKind) -> DemoStroke? {
    switch k {
    case .murmuration:
      // A big swooping S across the sky.
      return DemoStroke(points: DemoStroke.curve(80) { t in Vec3(-3.5 + 7 * t, 3.2 + 1.3 * sin(t * 5.5), 1.2 * cos(t * 4)) },
                        size: 1.5, color: SIMD3(0.2, 0.17, 0.24), pressure: { t in 0.65 + 0.35 * sin(.pi * t) })
    case .fireflies:
      return DemoStroke(points: DemoStroke.curve { t in Vec3(-3.5 + 7 * t, 2.2 + 0.8 * sin(t * 4.5), 0.9 * cos(t * 3.5)) },
                        size: 1.1, color: SIMD3(0.82, 0.96, 0.3))
    case .honeycomb:
      // A branch overhead, sagging a little, the comb hanging below it.
      return DemoStroke(points: DemoStroke.curve { t in Vec3(-3.3 + 6.6 * t, 3.6 - 0.5 * sin(.pi * t), 0.6 * sin(t * 3)) },
                        size: 1.0, color: SIMD3(0.95, 0.72, 0.22), pressure: { t in 0.7 + 0.3 * sin(.pi * t) })
    case .hummingbirds:
      return DemoStroke(points: DemoStroke.curve { t in Vec3(-3.3 + 6.6 * t, 2.6 + 0.9 * sin(t * 3.2), 0.6 * cos(t * 3)) },
                        size: 1.1, color: SIMD3(0.12, 0.66, 0.42))
    case .penguins:
      return DemoStroke(points: DemoStroke.curve { t in Vec3(-3.5 + 7 * t, 0, 1.2 * sin(t * 4)) }, size: 0.9,
                        color: SIMD3(0.12, 0.13, 0.2))
    case .snakeScales:
      // Slithering: a wavy S along the ground.
      return DemoStroke(points: DemoStroke.curve(90) { t in Vec3(-3.3 + 6.6 * t, 0.15, 0.9 * sin(t * 8)) }, size: 0.8,
                        color: SIMD3(0.58, 0.5, 0.26))
    case .birdNests:
      return DemoStroke(points: DemoStroke.curve { t in Vec3(-3.5 + 7 * t, 2.2 + 0.5 * sin(t * 3), 0.6 * sin(t * 4)) },
                        size: 1.1, color: SIMD3(0.5, 0.78, 0.84))
    case .candles:
      return DemoStroke(points: DemoStroke.curve { t in Vec3(-3.2 + 6.4 * t, 0, 1.0 * sin(t * 4)) }, size: 0.8,
                        color: SIMD3(0.95, 0.86, 0.68), pressure: { t in 0.7 + 0.3 * sin(t * 9) })
    case .pixelTrail:
      // A rising arc that comes apart at the tip.
      return DemoStroke(points: DemoStroke.curve { t in Vec3(-3.5 + 7 * t, 1 + 3 * t - 1.2 * t * t, 0.8 * sin(t * 3.5)) },
                        size: 0.9, color: SIMD3(0.9, 0.2, 0.85))
    default:
      return nil
    }
  }
}
