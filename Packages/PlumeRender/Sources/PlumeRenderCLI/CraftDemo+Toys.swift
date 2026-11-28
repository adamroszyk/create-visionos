// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// Demo strokes for CraftBuilder+Toys.swift: launch lines and conveyors along the ground, gears and chocolate on a
// gentle arc in the air, cranes and mirror balls hanging from a line overhead, paper planes swooping.

import BrushKit
import PlumeMath
import simd

extension CraftKind {
  static func demoToys(_ k: CraftKind) -> DemoStroke? {
    switch k {
    case .fireworks:
      return DemoStroke(points: DemoStroke.curve { t in Vec3(-3.5 + 7 * t, 0, 0.8 * sin(t * 3.5)) }, size: 0.7,
                        color: SIMD3(1, 0.42, 0.32))
    case .clockwork:
      return DemoStroke(points: DemoStroke.curve { t in Vec3(-3.5 + 7 * t, 1.2 + 0.5 * sin(t * .pi), 0.6 * sin(t * 3)) },
                        size: 0.8, color: SIMD3(0.86, 0.64, 0.3))
    case .circuitTraces:
      return DemoStroke(points: DemoStroke.curve { t in Vec3(-3.5 + 7 * t, 0, 1.2 * sin(t * 4)) }, size: 0.8,
                        color: SIMD3(0.2, 0.9, 1))
    case .origamiCranes:
      return DemoStroke(points: DemoStroke.curve { t in Vec3(-3.5 + 7 * t, 3 - 0.7 * sin(t * .pi), 0.6 * sin(t * 3)) },
                        size: 0.8, color: SIMD3(0.92, 0.3, 0.36))
    case .discoBalls:
      return DemoStroke(points: DemoStroke.curve { t in Vec3(-3.5 + 7 * t, 3 - 0.5 * sin(t * .pi), 0.6 * sin(t * 3)) },
                        size: 0.8, color: SIMD3(0.7, 0.5, 1))
    case .pinwheels:
      return DemoStroke(points: DemoStroke.curve { t in Vec3(-3.5 + 7 * t, 0, 0.9 * sin(t * 4)) }, size: 0.8,
                        color: SIMD3(0.95, 0.32, 0.4))
    case .paperPlanes:
      return DemoStroke(points: DemoStroke.curve { t in Vec3(-3.5 + 7 * t, 1.5 + 0.9 * sin(t * 5), 1.1 * sin(t * 3)) },
                        size: 0.8, color: SIMD3(0.4, 0.62, 0.95), roll: { t in 0.4 * sin(t * 5) })
    case .sushiConveyor:
      return DemoStroke(points: DemoStroke.curve { t in Vec3(-3.5 + 7 * t, 0, 1.0 * sin(t * 4)) }, size: 0.8,
                        color: SIMD3(0.72, 0.16, 0.13))
    case .chocolateDrip:
      return DemoStroke(points: DemoStroke.curve { t in Vec3(-3.5 + 7 * t, 1.6 - 0.4 * sin(t * .pi), 0.8 * sin(t * 3.5)) },
                        size: 0.8, color: SIMD3(0.4, 0.22, 0.12), pressure: { t in 0.6 + 0.4 * sin(.pi * t) })
    case .cableKnit:
      return DemoStroke(points: DemoStroke.curve { t in Vec3(-3.5 + 7 * t, 1 + 0.3 * sin(t * 4), 0.9 * sin(t * 3)) },
                        size: 0.9, color: SIMD3(0.75, 0.2, 0.3))
    case .pianoKeys:
      return DemoStroke(points: DemoStroke.curve { t in Vec3(-3.5 + 7 * t, 0, 0.9 * sin(t * 3.2)) }, size: 0.8,
                        color: SIMD3(0.05, 0.05, 0.05))
    default:
      return nil
    }
  }
}
