// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// Demo strokes for CraftBuilder+Walls.swift: walls run along the ground (pressure swelling where it sets the height),
// the hedge turns corners like a maze, the bridge's deck is drawn in the air with its piers reaching the floor.

import BrushKit
import PlumeMath
import simd

extension CraftKind {
  static func demoWalls(_ k: CraftKind) -> DemoStroke? {
    let curve = DemoStroke.curve
    /// A gentle bend along the ground.
    func bend(_ amp: Float) -> [Vec3] { curve(60) { t in Vec3(-3.5 + 7 * t, 0, amp * sin(t * 3.4 - 0.4)) } }
    switch k {
    case .brickWall:
      return DemoStroke(points: bend(1.1), size: 0.8, color: SIMD3(0.66, 0.27, 0.17),
                        pressure: { t in 0.55 + 0.45 * sin(.pi * t) })
    case .dryStoneWall:
      return DemoStroke(points: bend(1.3), size: 0.8, color: SIMD3(0.6, 0.58, 0.55),
                        pressure: { t in 0.65 + 0.35 * sin(.pi * t) })
    case .battlements:
      return DemoStroke(points: bend(0.9), size: 0.75, color: SIMD3(0.62, 0.6, 0.56))
    case .greatWall:
      // Snaking over a ridge.
      return DemoStroke(points: curve(80) { t in Vec3(-3.6 + 7.2 * t, 0.9 * sin(.pi * t), 1.5 * sin(t * 6.5)) },
                        size: 0.6, color: SIMD3(0.6, 0.57, 0.5))
    case .sandcastle:
      return DemoStroke(points: bend(1.1), size: 0.8, color: SIMD3(0.9, 0.78, 0.55))
    case .hedgeMaze:
      // A meander with square-ish turns.
      let knots: [Vec3] = [Vec3(-3.5, 0, 1.8), Vec3(-1.2, 0, 1.8), Vec3(-1.2, 0, -0.6), Vec3(1.2, 0, -0.6),
                           Vec3(1.2, 0, 1.6), Vec3(3.5, 0, 1.6)]
      var pts: [Vec3] = []
      for i in 0 ..< knots.count - 1 {
        for q in 0 ..< 14 { pts.append(knots[i] + (knots[i + 1] - knots[i]) * (Float(q) / 14)) }
      }
      pts.append(knots[knots.count - 1])
      return DemoStroke(points: pts, size: 0.55, color: SIMD3(0.2, 0.44, 0.17))
    case .brickTunnel:
      return DemoStroke(points: bend(1.2), size: 0.9, color: SIMD3(0.62, 0.3, 0.2))
    case .aqueduct:
      return DemoStroke(points: curve(60) { t in Vec3(-3.8 + 7.6 * t, 0, 0.7 * sin(t * 2.6)) }, size: 0.6,
                        color: SIMD3(0.84, 0.76, 0.62))
    case .stoneArchBridge:
      // The deck in the air, arching a little over the middle, piers down to the floor.
      return DemoStroke(points: curve(60) { t in Vec3(-3.6 + 7.2 * t, 1.25 + 0.25 * sin(.pi * t), 0.6 * sin(t * 3)) },
                        size: 0.6, color: SIMD3(0.72, 0.66, 0.55))
    case .basaltColumns:
      return DemoStroke(points: bend(1.0), size: 0.8, color: SIMD3(0.24, 0.25, 0.3),
                        pressure: { t in 0.35 + 0.65 * sin(.pi * t) })
    default:
      return nil
    }
  }
}
