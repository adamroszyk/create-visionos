// Copyright 2026 100visionapps. Portions derived from Tilt Brush, Copyright 2020 Google LLC.
// Licensed under the Apache License, Version 2.0. See LICENSE and NOTICE.
//
// Port of Assets/Scripts/Brushes/SnowflakeBrush.cs: this brush illustrates 6-fold symmetry.
// - First layer does 3 rotations
// - Second layer does a reflection for each rotation
//
// The coordinate frame for the rotations + reflections is (necessarily) fixed at stroke start
// time.

import Foundation
import simd
import PlumeMath
import BrushKit

enum SnowflakeRegistration {
  static let maker: BrushFactory.Maker? = { desc, xf, color, sizePS, seed, mode in
    SnowflakeBrush(desc: desc, xf: xf, color: color, sizePS: sizePS, seed: seed, mode: mode)
  }
}

/// Unity `Plane` (normal, distance): points with dot(normal, p) + distance == 0.
struct UnityPlane: Equatable {
  var normal: Vec3
  var distance: Float

  /// `TrTransform * Plane` (TrTransform.cs).
  static func * (xf: TrTransform, plane: UnityPlane) -> UnityPlane {
    let normal1 = xf.rotation.rotate(plane.normal)
    let d1 = (xf.scale * plane.distance) - simd_dot(normal1, xf.translation)
    return UnityPlane(normal: normal1, distance: d1)
  }

  /// PlaneExtensions.ReflectPoint.
  func reflectPoint(_ point: Vec3) -> Vec3 {
    point - 2 * (simd_dot(normal, point) + distance) * normal
  }

  /// PlaneExtensions.ToTrTransform: a reflection across the plane.
  var trTransform: TrTransform {
    TrTransform.TRS(reflectPoint(.zero), Quat.angleAxis(degrees: 180, axis: normal), -1)
  }

  /// PlaneExtensions.ReflectPoseKeepHandedness: similar to `trTransform * xf` except the result
  /// doesn't flip handedness (it has no negative scale): a carefully-crafted rotation and
  /// translation. The extra reflection in X is chosen because brush geometry generation happens
  /// to be symmetric in (object space) X.
  func reflectPoseKeepHandedness(_ xf: TrTransform) -> TrTransform {
    let kReflectX = UnityPlane(normal: Vec3(1, 0, 0), distance: 0).trTransform
    return trTransform * xf * kReflectX
  }
}

public final class SnowflakeBrush: ParentBrush {
  final class PbChildKnotBasedMirror: PbChildWithKnotBasedFrame {
    /// in knot space
    let plane: UnityPlane

    /// Plane is in the frame of the knot
    init(frameKnot: Int, frame: AttachFrame, plane: UnityPlane) {
      self.plane = plane
      super.init(frameKnot: frameKnot, frame: frame)
    }

    override func calculateChildXf(_ parentKnots: [PbKnot]) -> TrTransform {
      let canvasFromKnot = getAttachTransform(parentKnots)
      let plane_CS = canvasFromKnot * plane
      let pointerPose_CS = parentKnots[parentKnots.count - 1].pointer
      return plane_CS.reflectPoseKeepHandedness(pointerPose_CS)
    }
  }

  static let kReflectionPlane = UnityPlane(normal: Vec3(1, 0, 0), distance: 0)

  // Serialized prefab parameters.
  public let config: GeometryConfig.Snowflake

  public override init(desc: BrushDescriptor, xf: TrTransform, color: SIMD4<Float>, sizePS: Float,
                       seed: Int32, mode: BrushMode) {
    var s = GeometryConfig.Snowflake()
    if case .snowflake(let c) = desc.geometryConfig { s = c }
    config = s
    super.init(desc: desc, xf: xf, color: color, sizePS: sizePS, seed: seed, mode: mode)
  }

  override func maybeCreateChildrenImpl() {
    // Only create children once
    if children.count > 1 { return }

    var childDesc: BrushDescriptor? = desc
    if recursionLevel == 1 { childDesc = config.baseBrush.flatMap { ChildBrushCatalog.shared?.descriptor(for: $0) } }

    // Since we're doing these color modifications, doing reflection or rotation first
    // changes the look.
    if recursionLevel == 0 {
      // Reflection
      var reflectedColor = HSLColor(color32: color)
      reflectedColor.s += config.saturationDelta * ((reflectedColor.s > 0.5) ? -1 : 1)

      initializeAndAddChild(PbChildIdentityXf(), childDesc, unityColor(color))
      initializeAndAddChild(
        PbChildKnotBasedMirror(frameKnot: 0, frame: .pointer, plane: Self.kReflectionPlane),
        childDesc, reflectedColor.color)
    } else if recursionLevel == 1 {
      // Rotation
      let rotationDeltaDegrees = 360 / Float(config.numRotations)
      for i in 0 ..< config.numRotations {
        let iWrapped = i + ((i * 2 > config.numRotations) ? -config.numRotations : 0)
        var rotatedColor = HSLColor(color32: color)
        let angle = Float(iWrapped) * rotationDeltaDegrees
        rotatedColor.hueDegrees += config.hueDeltaPct * angle
        let offset = TrTransform.R(degrees: angle, axis: .unityForward)
        initializeAndAddChild(
          PbChildWithOffset(0, .pointer, offset, 0),
          childDesc, rotatedColor.color)
      }
    }
  }
}
