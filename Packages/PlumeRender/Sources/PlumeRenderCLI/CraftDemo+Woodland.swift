// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// Demo strokes for CraftBuilder+Woodland.swift: hanging things drawn as high boughs, the log and roots low, the
// bonsai trunk rising in an S.

import BrushKit
import PlumeMath
import simd

extension CraftKind {
  static func demoWoodland(_ k: CraftKind) -> DemoStroke? {
    typealias D = DemoStroke
    switch k {
    case .weepingWillow:
      // A bough that rises and arches over, its curtain hanging below.
      return D(points: D.curve { t in Vec3(-3.5 + 7 * t, 5.2 + 1.6 * t - 2.2 * t * t, 0.5 * sin(t * 3)) }, size: 0.8,
               color: SIMD3(0.56, 0.7, 0.3))
    case .spiderWeb:
      // A line slung between two twigs.
      return D(points: D.curve { t in Vec3(-3.5 + 7 * t, 5.4 - 0.5 * sin(.pi * t), 0.3 * sin(t * 3)) }, size: 1.3,
               color: SIMD3(0.93, 0.95, 0.99))
    case .bramble:
      // A cane arching out of the ground and back down.
      return D(points: D.curve { t in Vec3(-3.5 + 7 * t, 0.4 + 5.2 * t - 4.8 * t * t, 0.6 * sin(t * 4)) }, size: 0.85,
               color: SIMD3(0.2, 0.06, 0.18))
    case .shelfFungus:
      // A fallen log.
      return D(points: D.curve { t in Vec3(-3.5 + 7 * t, 1.2 + 0.4 * t, 0.6 * sin(t * 3)) }, size: 1.0,
               color: SIMD3(0.66, 0.42, 0.24))
    case .roots:
      return D(points: D.curve { t in Vec3(-3.5 + 7 * t, 4 - 0.6 * t + 0.3 * sin(t * 6), 0.6 * sin(t * 4)) }, size: 0.9,
               color: SIMD3(0.48, 0.35, 0.24), pressure: { t in 1 - 0.4 * t })
    case .ginkgo:
      return D(points: D.curve { t in Vec3(-3.5 + 7 * t, 2.5 + 2 * t - 0.8 * t * t, 0.5 * sin(t * 4)) }, size: 0.85,
               color: SIMD3(0.96, 0.76, 0.18))
    case .mapleKeys:
      return D(points: D.curve { t in Vec3(-3.5 + 7 * t, 5 + 0.6 * t - 0.3 * sin(t * 5), 0.4 * sin(t * 3)) }, size: 0.85,
               color: SIMD3(0.82, 0.6, 0.38))
    case .glowingFungi:
      // A mossy log on the forest floor.
      return D(points: D.curve { t in Vec3(-3.5 + 7 * t, 0.5 + 0.3 * t, 0.8 * sin(t * 3)) }, size: 1.0,
               color: SIMD3(0.5, 1, 0.62))
    case .bonsai:
      // A trunk rising in an S, then cascading out to one side.
      return D(points: D.curve(80) { t in
        Vec3(-1.2 + 1.6 * sin(t * 4.2) + 1.8 * t * t, 5.2 * t - 0.8 * t * t * t, 0.6 * sin(t * 3))
      }, size: 1.0, color: SIMD3(0.24, 0.44, 0.2))
    case .spanishMoss:
      return D(points: D.curve { t in Vec3(-3.5 + 7 * t, 5.5 + 0.5 * sin(t * 3), 0.4 * sin(t * 4)) }, size: 0.85,
               color: SIMD3(0.64, 0.68, 0.58))
    default:
      return nil
    }
  }
}
