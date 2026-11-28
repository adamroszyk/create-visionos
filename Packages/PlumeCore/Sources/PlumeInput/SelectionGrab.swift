// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// The Select tool's grab (room-and-sharing plan B1): a selection held by one pinch follows the hand (moves and turns
// with it, Tilt Brush's `SelectionWidget` grab); when the other hand pinches too, the two pinch points scale, turn and
// move it (`TwoHandTransform`, as the world grab does). Switching between one and two hands mid-gesture keeps what was
// done so far. Everything is canvas space; the result is the selection's transform since the gesture began.

import Foundation
import PlumeMath
import simd

public struct SelectionGrab: Sendable, Equatable {
  /// The selection's transform since the gesture began (canvas space).
  public private(set) var transform: TrTransform = .identity
  /// Clamp of the two-hand scale relative to where the second hand joined.
  public var minScaleRatio: Float = 0.05
  public var maxScaleRatio: Float = 20

  private var base: TrTransform = .identity
  private var hand0: TrTransform
  private var pair0: (left: Vec3, right: Vec3)?

  public static func == (a: Self, b: Self) -> Bool {
    a.transform == b.transform && a.base == b.base && a.hand0 == b.hand0
      && a.pair0?.left == b.pair0?.left && a.pair0?.right == b.pair0?.right
  }

  /// Starts a grab with the holding hand's pose (canvas space; its scale is ignored).
  public init(hand: TrTransform) {
    hand0 = TrTransform.TR(hand.translation, hand.rotation)
  }

  /// Feeds this frame's holding-hand pose and, while the other hand pinches too, its pinch point. Returns `transform`.
  @discardableResult
  public mutating func update(hand: TrTransform, second: Vec3?) -> TrTransform {
    let h = TrTransform.TR(hand.translation, hand.rotation)
    if let second {
      if pair0 == nil {
        base = transform
        pair0 = (second, h.translation)
      }
      guard let p = pair0 else { return transform }
      let delta = TwoHandTransform.twoPointObjectTransformation(
        l0: .T(p.left), r0: .T(p.right), l1: .T(second), r1: .T(h.translation), obj0: .identity,
        deltaScaleMin: minScaleRatio, deltaScaleMax: maxScaleRatio)
      if delta.isFinite { transform = delta * base }
    } else {
      if pair0 != nil {
        // The second hand let go: carry on with one hand from here.
        pair0 = nil
        base = transform
        hand0 = h
      }
      let delta = h * hand0.inverse
      if delta.isFinite { transform = delta * base }
    }
    return transform
  }
}
