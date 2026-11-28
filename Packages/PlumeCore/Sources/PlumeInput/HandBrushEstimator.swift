// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// Derives a stable brush-tip pose from a bare hand: position at the pinch point pushed
// slightly forward, orientation from the index finger chain, filtered with One Euro.
// Also keeps a short pose history so a stroke can start where the pinch began
// (the system pinch is detected 1-3 frames after the fingers actually touch).

import simd
import PlumeMath

public struct HandBrushEstimator: Sendable {
  /// Forward offset of the brush tip beyond the pinch point (meters).
  public var tipOffset: Float = 0.015
  public var positionFilter = OneEuroFilter<SIMD3<Float>>(.brushTipHands)
  public var rotationFilter = OneEuroRotationFilter(.brushTipHands)
  /// Seconds of history to keep for stroke pre-roll.
  public var historyDuration: Double = 0.12

  public private(set) var history: [(time: Double, pose: TrTransform)] = []

  public init() {}

  public mutating func reset() {
    positionFilter.reset()
    rotationFilter.reset()
    history.removeAll()
  }

  /// Raw (unfiltered) tip pose in world space (right-handed visionOS convention: the
  /// returned rotation maps -Z to the pointing direction, +Y to the back of the hand).
  public static func rawTip(_ hand: HandPose, tipOffset: Float) -> TrTransform? {
    guard let thumb = hand[.thumbTip], let index = hand[.indexTip],
          let knuckle = hand[.indexKnuckle] else { return nil }
    let pinchPoint = (thumb + index) * 0.5
    var forward = pinchPoint - knuckle
    guard simd_length_squared(forward) > 1e-8 else { return nil }
    forward = simd_normalize(forward)
    // "Up" = away from the palm: use the cross of the index direction and the
    // knuckle-to-little-knuckle direction; flip for the left hand so both hands agree.
    var across = Vec3(1, 0, 0)
    if let little = hand[.littleKnuckle] { across = little - knuckle }
    var up = simd_cross(across, forward)
    if hand.chirality == .left { up = -up }
    if simd_length_squared(up) < 1e-8 { up = Vec3(0, 1, 0) }
    up = simd_normalize(up)
    let right = simd_normalize(simd_cross(up, -forward))
    let trueUp = simd_cross(-forward, right)
    // Right-handed basis with -Z = forward.
    let rot = simd_quatf(simd_float3x3(columns: (right, trueUp, -forward))).normalized
    return TrTransform(translation: pinchPoint + forward * tipOffset, rotation: rot, scale: 1)
  }

  /// Update with a new hand sample; returns the filtered tip pose.
  public mutating func update(_ hand: HandPose, time: Double) -> TrTransform? {
    guard hand.isTracked, let raw = Self.rawTip(hand, tipOffset: tipOffset) else { return nil }
    let p = positionFilter.filter(raw.translation, time: time)
    let r = rotationFilter.filter(raw.rotation, time: time)
    let pose = TrTransform(translation: p, rotation: r, scale: 1)
    history.append((time, pose))
    while let first = history.first, time - first.time > historyDuration { history.removeFirst() }
    return pose
  }

  /// Poses from `seconds` ago up to now, oldest first: the stroke pre-roll.
  public func preRoll(seconds: Double, now: Double) -> [TrTransform] {
    preRollSamples(seconds: seconds, now: now).map(\.pose)
  }

  /// Like `preRoll`, with each pose's sample time. The window is limited to `historyDuration`;
  /// the last sample is the current one (`update` ran for `now`), so a window of 0 is `[now]`.
  public func preRollSamples(seconds: Double, now: Double) -> [(time: Double, pose: TrTransform)] {
    history.filter { now - $0.time <= seconds }
  }
}
