// Copyright 2026 100visionapps. Portions derived from Tilt Brush, Copyright 2020 Google LLC.
// Licensed under the Apache License, Version 2.0. See LICENSE and NOTICE.
//
// The two rotations Tilt Brush puts between the controller and the brush:
//   - the pointer angle (PointerManager.m_DefaultPointerAngle = 25, PointerManager.cs:84),
//     applied as the local X rotation of the controller's pointer attach anchor
//     (InputManager.SetControllersAttachAngle, InputManager.cs:883-896), and
//   - a 180 degree yaw (FreePaintTool.sm_OrientationAdjust = Euler(0, 180, 0), FreePaintTool.cs:50,101).
// Together: pointerRotation = attachRotation * Euler(25, 0, 0) * Euler(0, 180, 0).
//
// Space (ADR 0003): both rotations are Unity quaternions in Unity's left-handed convention, so
// they are applied to the *canvas-space* pose, after the hand frame has been converted from
// visionOS world space. Applied before the conversion in right-handed axes, Euler(25, 0, 0)
// would pitch the pointer the other way. The hand frame must be a Unity-style frame by then:
// +Z along the pointing direction, +Y out of the back of the hand, i.e. the directions of
// `HandBrushEstimator`'s forward (-Z) and up (+Y) axes expressed in canvas axes (done by
// `StrokeController.canvasPose` for any canvas placement).

import simd
import PlumeMath

public struct PointerSynthesis: Sendable, Equatable {
  /// `PointerManager.m_DefaultPointerAngle`. For bare hands this is only a starting point: the
  /// knuckle-to-pinch axis already droops, so the value is tuned on the headset (SPK-01).
  public static let defaultAngleDegrees: Float = 25

  /// Pitch of the pointer about the device frame's X axis, degrees (Unity Euler X: positive tilts +Z down).
  public var pointerAngleDegrees: Float

  public init(pointerAngleDegrees: Float = PointerSynthesis.defaultAngleDegrees) {
    self.pointerAngleDegrees = pointerAngleDegrees
  }

  /// `FreePaintTool.sm_OrientationAdjust`.
  public static let orientationAdjust = Quat.euler(degrees: Vec3(0, 180, 0))

  /// The pointer rotation for a device (hand tip) rotation in canvas space.
  public func pointerRotation(deviceCanvas q: Quat) -> Quat {
    let attach = q * Quat.euler(degrees: Vec3(pointerAngleDegrees, 0, 0))
    return (attach * Self.orientationAdjust).normalized
  }

  /// The pointer pose for a device (hand tip) pose in canvas space. Position and scale are the
  /// device's: the attach point is at the tip (the estimator already includes its tip offset).
  public func pointerPose(deviceCanvas d: TrTransform) -> TrTransform {
    TrTransform(translation: d.translation, rotation: pointerRotation(deviceCanvas: d.rotation), scale: d.scale)
  }
}
