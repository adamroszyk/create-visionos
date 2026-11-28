// Copyright 2026 100visionapps. Portions derived from Tilt Brush, Copyright 2020 Google LLC.
// Licensed under the Apache License, Version 2.0. See LICENSE and NOTICE.
//
// The mirror tool's plane (Tilt Brush `SymmetryMode.SinglePlane`, PointerManager.cs:629-631,657-662): the second
// pointer is the main pointer reflected across the symmetry widget's plane with `ReflectPoseKeepHandedness`, so the
// mirrored stroke is an ordinary stroke (no negative scale) that a .tilt stores like any other.
//
// The widget's pose is canvas space (it moves with the painting, like Tilt Brush's widget, which lives in the canvas).
// The reflection plane is the widget's local YZ plane: its normal is the widget's +X axis (SymmetryWidget.cs
// `ReflectionPlane` = `new Plane(transform.right, transform.position)`).

import Foundation
import simd
import PlumeMath

public struct SymmetryPlane: Sendable, Equatable {
  /// Widget pose in canvas space (scale ignored).
  public var pose: TrTransform

  public init(pose: TrTransform) { self.pose = pose }

  /// Plane normal (canvas space, unit): the widget's +X.
  public var normal: Vec3 { simd_normalize(pose.rotation.rotate(Vec3(1, 0, 0))) }

  var unityPlane: UnityPlane {
    let n = normal
    return UnityPlane(normal: n, distance: -simd_dot(n, pose.translation))
  }

  /// A point reflected across the plane.
  public func reflect(_ point: Vec3) -> Vec3 { unityPlane.reflectPoint(point) }

  /// The mirrored pointer for a pointer pose (`Plane.ReflectPoseKeepHandedness`).
  public func reflectPose(_ xf: TrTransform) -> TrTransform { unityPlane.reflectPoseKeepHandedness(xf) }
}
