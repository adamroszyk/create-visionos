// Copyright 2026 100visionapps. Portions derived from Tilt Brush, Copyright 2020 Google LLC.
// Licensed under the Apache License, Version 2.0. See LICENSE and NOTICE.
//
// Port of Tilt Brush `MathUtils.TwoPointObjectTransformation` (Assets/Scripts/Util/MathUtils.cs:180)
// used for two-handed world grab (SketchControlsScript.cs:2155-2186) and two-handed widget
// scaling. The math is handedness-agnostic. Plume calls it in visionOS world space on the
// right-handed `room_from_scene` pose (see ADR 0003); +Y is up in both conventions, so
// `Vec3.unityUp` is the yaw axis either way.

import simd
import PlumeMath

public enum TwoHandTransform {
  /// Returns the new object pose such that the object-space grab points follow the hands.
  ///
  /// - Parameters:
  ///   - l0, r0: previous left/right grip poses. l1, r1: current grip poses.
  ///   - obj0: object pose at the previous frame.
  ///   - deltaScaleMin/Max: clamp for this frame's scale *ratio* (pass < 0 to disable).
  ///   - rotationAxisConstraint: if non-zero, only rotation about this axis is kept
  ///     (Tilt Brush world grab uses `Vec3.unityUp`: yaw only).
  ///   - useLeftAsPivot: pivot on the left grip instead of the midpoint.
  public static func twoPointObjectTransformation(
    l0: TrTransform, r0: TrTransform,
    l1: TrTransform, r1: TrTransform,
    obj0: TrTransform,
    deltaScaleMin: Float = -1, deltaScaleMax: Float = -1,
    rotationAxisConstraint: Vec3 = .zero,
    useLeftAsPivot: Bool = false
  ) -> TrTransform {
    let vLR0 = r0.translation - l0.translation
    let vLR1 = r1.translation - l1.translation

    let t: Float = useLeftAsPivot ? 0 : 0.5
    let inv0 = Vec3.lerp(l0.translation, r0.translation, t)
    let inv1 = Vec3.lerp(l1.translation, r1.translation, t)

    let xfDelta1 = TrTransform.T(inv1 - inv0)

    let dist0 = simd_length(vLR0)
    let dist1 = simd_length(vLR1)
    var deltaScale: Float = dist0 == 0 ? 1 : dist1 / dist0
    if deltaScaleMin >= 0 { deltaScale = max(deltaScale, deltaScaleMin) }
    if deltaScaleMax >= 0 { deltaScale = min(deltaScale, deltaScaleMax) }

    let qSwing = Quat.fromToRotation(from: vLR0, to: vLR1)
    let qTwist = Quat.slerp(
      .constrainRotationDelta(l0.rotation, l1.rotation, axis: vLR0),
      .constrainRotationDelta(r0.rotation, r1.rotation, axis: vLR0),
      0.5)
    var qDelta = qSwing * qTwist
    if rotationAxisConstraint != .zero {
      qDelta = .constrainRotationDelta(.identity, qDelta, axis: rotationAxisConstraint)
    }

    let xfDelta23 = TrTransform.TRS(.zero, qDelta, deltaScale).transformed(by: .T(inv1))
    return xfDelta23 * xfDelta1 * obj0
  }
}

/// Stateful world-grab controller: feeds two grip poses per frame, applies Tilt Brush's
/// clamps (scene scale 0.1x..10x by default, yaw only) and exposes the new scene pose.
public struct WorldGrabController: Sendable {
  public var minScale: Float = 0.1
  public var maxScale: Float = 10
  public var yawOnly = true
  public private(set) var isGrabbing = false
  private var prevL = TrTransform.identity
  private var prevR = TrTransform.identity

  public init() {}

  public mutating func begin(left: TrTransform, right: TrTransform) {
    prevL = left
    prevR = right
    isGrabbing = true
  }

  /// Returns the updated scene pose. `scenePose` is the current `room_from_scene` pose of
  /// the sketch root in visionOS world space.
  public mutating func update(left: TrTransform, right: TrTransform, scenePose: TrTransform) -> TrTransform {
    guard isGrabbing else { return scenePose }
    let new = TwoHandTransform.twoPointObjectTransformation(
      l0: prevL, r0: prevR, l1: left, r1: right, obj0: scenePose,
      deltaScaleMin: minScale / scenePose.scale,
      deltaScaleMax: maxScale / scenePose.scale,
      rotationAxisConstraint: yawOnly ? .unityUp : .zero)
    prevL = left
    prevR = right
    return new
  }

  public mutating func end() { isGrabbing = false }
}
