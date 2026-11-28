// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// Synthetic painting for tests and the offscreen CLI: a scripted hand that approaches, pinches,
// draws a circle in the air and releases.

import Foundation
import PlumeInput
import PlumeMath
import PlumeUI
import simd

public enum PaintDemo {
  /// A right (or left) hand whose index tip draws a circle of `radius` metres around `center`
  /// (in the plane facing the user) between `pinchFrom` and `pinchTo` seconds.
  public static func circleHands(center: Vec3 = Vec3(0, 1.35, -0.5), radius: Float = 0.15,
                                 pinchFrom: Double = 0.3, pinchTo: Double = 1.7, turns: Float = 1,
                                 chirality: Chirality = .right) -> ScriptedHandSource {
    ScriptedHandSource { t in
      let u = Float(max(0, min(1, (t - pinchFrom) / (pinchTo - pinchFrom))))
      let angle = 2 * Float.pi * turns * u
      let tip = center + Vec3(radius * cos(angle), radius * sin(angle), 0)
      // Fingers point forward (-Z); the index tip is ~16.5 cm beyond the wrist.
      let frame = HandFixtures.Frame(wrist: tip + Vec3(0, 0, 0.165), along: Vec3(0, 0, -1), lateral: Vec3(0, 1, 0))
      let pinching = t >= pinchFrom && t <= pinchTo
      let pose = HandFixtures.canonical(chirality, frame: frame, pinch: pinching)
      return chirality == .right ? HandPoses(right: pose) : HandPoses(left: pose)
    }
  }

  /// A hand that never pinches: its index tip circles `center` at `speed` metres per second
  /// (`speed` 0 holds it still at the right of the circle, where `circleHands` starts). The idle
  /// pointer, for the size ring and the preview line (a hand at rest leaves no trail).
  public static func hoverHands(center: Vec3 = Vec3(0, 1.35, -0.5), radius: Float = 0.15, speed: Float = 0.5,
                                chirality: Chirality = .right) -> ScriptedHandSource {
    scriptedHand(chirality: chirality, pinches: []) { t in
      let angle = radius > 0 ? Float(t) * speed / radius : 0
      return center + Vec3(radius * cos(angle), radius * sin(angle), 0)
    }
  }

  /// A hand whose index tip follows `tip(t)` (world metres), fingers along `along`, thumb side
  /// toward `lateral` (so the palm faces `along x lateral` for a left hand, the opposite for a
  /// right hand), pinching during any of the `pinches` intervals (seconds). The wrist sits 16.5 cm
  /// behind the tip. `lateral` (0, 1, 0) is palm sideways (as `circleHands`); for a right hand,
  /// `lateral` (-1, 0, 0) is palm down with the back of the hand up.
  public static func scriptedHand(chirality: Chirality = .right, pinches: [ClosedRange<Double>],
                                  along: Vec3 = Vec3(0, 0, -1), lateral: Vec3 = Vec3(0, 1, 0),
                                  tip: @escaping @Sendable (Double) -> Vec3) -> ScriptedHandSource {
    let direction = simd_normalize(along)
    return ScriptedHandSource { t in
      let frame = HandFixtures.Frame(wrist: tip(t) - direction * 0.165, along: direction, lateral: lateral)
      let pose = HandFixtures.canonical(chirality, frame: frame, pinch: pinches.contains { $0.contains(t) })
      return chirality == .right ? HandPoses(right: pose) : HandPoses(left: pose)
    }
  }
}
