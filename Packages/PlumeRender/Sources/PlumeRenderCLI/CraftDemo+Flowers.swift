// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// Demo strokes for CraftBuilder+Flowers.swift: ground plants drawn along the floor in a gentle S (pressure swelling in
// the middle), water lilies along a pond's still surface, the passionflower climbing like the roses.

import BrushKit
import PlumeMath
import simd

extension CraftKind {
  static func demoFlowers(_ k: CraftKind) -> DemoStroke? {
    /// Along the ground with a swell of pressure in the middle.
    func bed(_ size: Float, _ color: SIMD3<Float>) -> DemoStroke {
      DemoStroke(points: DemoStroke.curve { t in Vec3(-3.5 + 7 * t, 0, 1.2 * sin(t * 4)) }, size: size, color: color,
                 pressure: { t in 0.6 + 0.4 * sin(.pi * t) })
    }
    switch k {
    case .dandelions: return bed(1.0, SIMD3(0.96, 0.96, 0.94))
    case .waterLilies:
      return DemoStroke(points: DemoStroke.curve { t in Vec3(-3.5 + 7 * t, 0, 1.4 * sin(t * 3.5)) }, size: 1.1,
                        color: SIMD3(0.96, 0.55, 0.72), pressure: { t in 0.7 + 0.3 * sin(.pi * t) })
    case .venusFlytraps: return bed(1.0, SIMD3(0.86, 0.12, 0.12))
    case .passionflower:
      return DemoStroke(points: DemoStroke.curve(80) { t in
        Vec3(-2.5 + 5 * t + 0.6 * sin(t * 9), 0.3 + 5.5 * t, 0.8 * cos(t * 7))
      }, size: 0.8, color: SIMD3(0.42, 0.36, 0.92))
    case .tulips: return bed(0.9, SIMD3(0.9, 0.14, 0.2))
    case .hydrangea: return bed(1.0, SIMD3(0.42, 0.52, 0.96))
    case .bluebells: return bed(0.9, SIMD3(0.36, 0.42, 0.92))
    case .succulents: return bed(0.85, SIMD3(0.55, 0.72, 0.64))
    case .pumpkinVine: return bed(1.0, SIMD3(0.96, 0.5, 0.1))
    default: return nil
    }
  }
}
