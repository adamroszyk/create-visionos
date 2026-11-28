// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// Two-fist world grab: close both hands into fists and the painting follows them (move, turn about the vertical,
// scale by the distance between the fists). Tilt Brush does the same with the two grip buttons
// (SketchControlsScript.cs:2155-2186, `TwoHandTransform`); a bare hand has no button, so a fist stands in for it.
//
// A fist is told from a pinch by the index finger: a pinch keeps it extended, a fist curls it with the other three.
// The thresholds are starting points (`HysteresisConfig.fist`) that need the headset to settle.

import simd
import PlumeMath

public extension HandPose {
  /// How closed the hand is, 0 (open) to 1 (fist): the least curled of the four fingers, each measured as the
  /// fingertip's distance to the palm relative to the palm length and mapped like `curl` (extended about 1.1,
  /// curled about 0.5). The index finger counts, so a pinch (index extended to meet the thumb) never reads as a fist.
  var fistCurl: Float? {
    guard let palm = palmCenter, let len = palmLength, len > 0.02 else { return nil }
    let tips: [HandJoint] = [.indexTip, .middleTip, .ringTip, .littleTip]
    let ds = tips.compactMap { self[$0] }.map { simd_distance($0, palm) / len }
    guard ds.count == 4, let widest = ds.max() else { return nil }
    return Mathf.clamp01((1.1 - widest) / (1.1 - 0.5))
  }

  /// Where the grab holds this hand: the palm, turned like the wrist.
  var gripPose: TrTransform? {
    guard let p = palmCenter else { return nil }
    return TrTransform(translation: p, rotation: wristOrientation ?? .identity)
  }
}

public struct TwoFistGrab: Sendable {
  private var leftFist = HysteresisDetector(config: .fist, lowerEngages: false)
  private var rightFist = HysteresisDetector(config: .fist, lowerEngages: false)
  private var prevLeft = TrTransform.identity
  private var prevRight = TrTransform.identity
  public private(set) var isGrabbing = false

  public init() {}

  public mutating func reset() {
    leftFist.reset()
    rightFist.reset()
    isGrabbing = false
  }

  /// Feeds both hands for one frame. Returns the world-space transform to apply to the painting this frame while
  /// grabbing (the hands moved by it), nil while idle, on the frame the grab starts, or when nothing moved.
  public mutating func update(left: HandPose?, right: HandPose?, time: Double) -> TrTransform? {
    let l = left?.isTracked == true ? left : nil
    let r = right?.isTracked == true ? right : nil
    leftFist.update(value: l?.fistCurl, time: time)
    rightFist.update(value: r?.fistCurl, time: time)
    guard leftFist.phase.isDown, rightFist.phase.isDown, let lg = l?.gripPose, let rg = r?.gripPose else {
      isGrabbing = false
      return nil
    }
    defer { prevLeft = lg; prevRight = rg }
    guard isGrabbing else {
      isGrabbing = true
      return nil
    }
    let delta = TwoHandTransform.twoPointObjectTransformation(
      l0: prevLeft, r0: prevRight, l1: lg, r1: rg, obj0: .identity, rotationAxisConstraint: .unityUp)
    return delta.isFinite && !delta.isApproximately(.identity, tolerance: 1e-7) ? delta : nil
  }
}
