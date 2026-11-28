// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// The Scale tool's grab: pinch with both hands and the painting follows them (spread or squeeze to scale it about the
// hands, move them together to carry it, turn them to spin it about the vertical), the two-fist grab done with the
// gesture Vision Pro already teaches for zooming. One pinching hand carries the painting without scaling it.
//
// Each hand holds where its thumb and index meet. A hand that joins or leaves the grab starts a new hold from where
// the hands are now, so the painting never jumps.

import simd
import PlumeMath

public extension HandPose {
  /// Where a pinch holds: between the thumb and index tips, turned like the wrist.
  var pinchGripPose: TrTransform? {
    guard let t = self[.thumbTip], let i = self[.indexTip] else { return nil }
    return TrTransform(translation: (t + i) * 0.5, rotation: wristOrientation ?? .identity)
  }
}

public struct PinchWorldGrab: Sendable {
  /// Which hands hold the painting.
  public enum Hold: Sendable, Equatable { case none, left, right, both }

  private var leftPinch: HysteresisDetector
  private var rightPinch: HysteresisDetector
  private var prevLeft = TrTransform.identity
  private var prevRight = TrTransform.identity
  private var leftHolds = false
  private var rightHolds = false
  public private(set) var hold: Hold = .none
  public var isGrabbing: Bool { hold != .none }

  public init(config: HysteresisConfig = .pinch) {
    leftPinch = HysteresisDetector(config: config, lowerEngages: true)
    rightPinch = HysteresisDetector(config: config, lowerEngages: true)
  }

  /// The pinch thresholds (the user's pinch sensitivity setting).
  public var config: HysteresisConfig {
    get { leftPinch.config }
    set { leftPinch.config = newValue; rightPinch.config = newValue }
  }

  public mutating func reset() {
    leftPinch.reset()
    rightPinch.reset()
    leftHolds = false
    rightHolds = false
    hold = .none
  }

  /// Feeds both hands for one frame. A hand joins the grab only on the frame its pinch begins and only when
  /// `canStart` says so for it (a pinch on the palette or a window is not a grab), and stays in it until it lets go.
  /// Returns the world-space transform to apply to the painting this frame, nil while idle, when the set of holding
  /// hands changed, or when nothing moved.
  public mutating func update(left: HandPose?, right: HandPose?, time: Double,
                              canStart: (Chirality) -> Bool) -> TrTransform? {
    let l = left?.isTracked == true ? left : nil
    let r = right?.isTracked == true ? right : nil
    let lp = leftPinch.update(value: l?.pinchDistance, time: time)
    let rp = rightPinch.update(value: r?.pinchDistance, time: time)
    if lp == .began, canStart(.left) { leftHolds = true }
    if rp == .began, canStart(.right) { rightHolds = true }
    if !lp.isDown { leftHolds = false }
    if !rp.isDown { rightHolds = false }
    let lg = leftHolds ? l?.pinchGripPose : nil
    let rg = rightHolds ? r?.pinchGripPose : nil
    let now: Hold = switch (lg != nil, rg != nil) {
    case (true, true): .both
    case (true, false): .left
    case (false, true): .right
    case (false, false): .none
    }
    defer {
      if let lg { prevLeft = lg }
      if let rg { prevRight = rg }
      hold = now
    }
    guard now == hold else { return nil }
    let delta: TrTransform
    switch now {
    case .none:
      return nil
    case .both:
      delta = TwoHandTransform.twoPointObjectTransformation(
        l0: prevLeft, r0: prevRight, l1: lg!, r1: rg!, obj0: .identity, rotationAxisConstraint: .unityUp)
    case .left:
      delta = .T(lg!.translation - prevLeft.translation)
    case .right:
      delta = .T(rg!.translation - prevRight.translation)
    }
    return delta.isFinite && !delta.isApproximately(.identity, tolerance: 1e-7) ? delta : nil
  }
}
