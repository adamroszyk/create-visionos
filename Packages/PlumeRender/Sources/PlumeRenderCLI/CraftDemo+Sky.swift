// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// Demo strokes for CraftBuilder+Sky.swift: lights drawn high in the air (aurora, sunbeams, a rainbow arch, meteors
// streaking down), ice drifting at head height, rock and water laid along the ground.

import BrushKit
import PlumeMath
import simd

extension CraftKind {
  static func demoSky(_ k: CraftKind) -> DemoStroke? {
    typealias C = SIMD3<Float>
    let curve = DemoStroke.curve
    switch k {
    case .aurora:
      return DemoStroke(points: curve(80) { t in Vec3(-3.5 + 7 * t, 5.8 + 0.4 * sin(t * 5), 1.4 * sin(t * 3.2)) },
                        size: 1.1, color: C(0.3, 1, 0.55), pressure: { t in 0.7 + 0.3 * sin(.pi * t) })
    case .lavaFlow:
      return DemoStroke(points: curve(60) { t in Vec3(-3.5 + 7 * t, 2.4 - 2.0 * t + 0.25 * sin(t * 6), 1.0 * sin(t * 4)) },
                        size: 0.9, color: C(1, 0.42, 0.1))
    case .meteorShower:
      return DemoStroke(points: curve(60) { t in Vec3(-3.5 + 7 * t, 5.2 - 3.2 * t, 0.8 * sin(t * 3)) }, size: 0.9,
                        color: C(1, 0.55, 0.2))
    case .geodes:
      return .ground(size: 0.9, color: C(0.62, 0.38, 0.86))
    case .snowflakes:
      return DemoStroke(points: curve(60) { t in Vec3(-3.5 + 7 * t, 2.8 + 1.0 * sin(t * 6), 0.8 * cos(t * 5)) }, size: 0.9,
                        color: C(0.75, 0.88, 1))
    case .sunbeams:
      return DemoStroke(points: curve(60) { t in Vec3(-3.5 + 7 * t, 5.6 + 0.3 * sin(t * 4), 0.6 * sin(t * 3)) }, size: 1.1,
                        color: C(1, 0.86, 0.55))
    case .canyonStrata:
      return DemoStroke(points: curve(60) { t in Vec3(-3.5 + 7 * t, 0, 1.0 * sin(t * 3.5)) }, size: 0.9,
                        color: C(0.86, 0.5, 0.3), pressure: { t in 0.7 + 0.3 * sin(.pi * t) })
    case .travertine:
      return DemoStroke(points: curve(60) { t in Vec3(-3.5 + 7 * t, 0, 0.9 * sin(t * 3)) }, size: 1.0, color: C(0.35, 0.82, 0.86))
    case .frostFerns:
      return DemoStroke(points: curve(60) { t in Vec3(-3.5 + 7 * t, 2.6 + 0.8 * sin(t * 4), 0.6 * cos(t * 3)) }, size: 0.8,
                        color: C(0.75, 0.9, 1))
    case .rainbow:
      return DemoStroke(points: curve(80) { t in Vec3(-3.4 + 6.8 * t, 0.3 + 4.6 * sin(.pi * t), 0) }, size: 1.2,
                        color: C(0.95, 0.95, 0.95))
    case .hoodoos:
      return DemoStroke(points: curve(60) { t in Vec3(-3.5 + 7 * t, 0, 1.1 * sin(t * 4)) }, size: 0.8, color: C(0.86, 0.52, 0.32),
                        pressure: { t in 0.65 + 0.35 * sin(.pi * t) })
    default:
      return nil
    }
  }
}
