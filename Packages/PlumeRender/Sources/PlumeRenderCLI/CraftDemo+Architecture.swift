// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// Demo strokes for CraftBuilder+Architecture.swift: every structure stands on the ground, the stroke its base line
// (or the path walked under gates, pergola and glass).

import BrushKit
import PlumeMath
import simd

extension CraftKind {
  static func demoArchitecture(_ k: CraftKind) -> DemoStroke? {
    /// A long, gentle curve along the ground.
    func sweep(_ bend: Float = 1.0) -> [Vec3] {
      DemoStroke.curve { t in Vec3(-3.6 + 7.2 * t, 0, bend * (1.1 * sin(t * 3.2) - 0.5)) }
    }
    switch k {
    case .colonnade:
      return DemoStroke(points: sweep(0.8), size: 0.75, color: SIMD3(0.92, 0.89, 0.82))
    case .gothicTracery:
      return DemoStroke(points: sweep(0.7), size: 0.85, color: SIMD3(0.2, 0.35, 0.9))
    case .toriiGates:
      return DemoStroke(points: sweep(1.0), size: 0.9, color: SIMD3(0.9, 0.26, 0.1))
    case .pagodaEaves:
      return DemoStroke(points: sweep(0.6), size: 0.8, color: SIMD3(0.18, 0.46, 0.44))
    case .greenhouse:
      return DemoStroke(points: sweep(0.6), size: 0.95, color: SIMD3(0.94, 0.95, 0.93))
    case .pergola:
      return DemoStroke(points: sweep(0.9), size: 0.95, color: SIMD3(0.62, 0.48, 0.92))
    case .canalHouses:
      return DemoStroke(points: sweep(0.8), size: 0.8, color: SIMD3(0.62, 0.24, 0.18))
    case .skyline:
      // Pressure rises to a downtown peak and falls away again.
      return DemoStroke(points: sweep(0.7), size: 0.75, color: SIMD3(0.34, 0.42, 0.58),
                        pressure: { t in 0.25 + 0.75 * pow(sin(.pi * t), 1.5) })
    case .latticeTower:
      return DemoStroke(points: sweep(0.7), size: 0.75, color: SIMD3(0.45, 0.33, 0.24))
    case .stoneLanterns:
      return DemoStroke(points: sweep(1.0), size: 0.85, color: SIMD3(0.62, 0.6, 0.56))
    default:
      return nil
    }
  }
}
