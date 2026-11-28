// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// Dioramas: a sketch (with its scene) shown in miniature and orbited from outside, the way you would walk
// around a model on a table. This file is the pure framing and camera math; `DioramaRenderer` draws it.
//
// The sketch is scaled so its bounding sphere has a fixed radius in metres and its centre sits at the world
// origin. The scene's room (floor, props, lights, fog) lives in the same canvas space, so it shrinks with
// the sketch: a diorama of the whole scene, not just the strokes.

import Foundation
import simd
import PlumeMath

/// Where the miniature sits in world space and how big it is.
public struct DioramaFraming: Sendable, Equatable {
  /// Centre of the sketch bounds (canvas space, decimetres).
  public var centerTb: SIMD3<Float>
  /// Radius of the bounding sphere of the sketch bounds (canvas space, decimetres, at least 1).
  public var radiusDm: Float
  /// The bounding sphere's radius as shown, in metres.
  public var shownRadius: Float

  public init(boundsMin: SIMD3<Float>, boundsMax: SIMD3<Float>, shownRadius: Float = 0.5) {
    let finite = boundsMin.x.isFinite && boundsMax.x.isFinite && boundsMin.y.isFinite
      && boundsMax.y.isFinite && boundsMin.z.isFinite && boundsMax.z.isFinite
    let lo = finite ? simd_min(boundsMin, boundsMax) : .zero
    let hi = finite ? simd_max(boundsMin, boundsMax) : .zero
    centerTb = (lo + hi) * 0.5
    radiusDm = max(simd_length(hi - lo) * 0.5, 1)
    self.shownRadius = shownRadius
  }

  /// Canvas decimetres to metres of the miniature (the usual 0.1 times the shrink factor).
  public var metersPerDecimetre: Float { shownRadius / radiusDm }

  /// `worldFromTbRoom` for `SketchPlacement.fixed`: the sketch centre at the world origin.
  public var worldFromTbRoom: simd_float4x4 {
    AxisConvention.unityToRealityKit * RenderEngine.scale(metersPerDecimetre) * RenderEngine.translation(-centerTb)
  }
}

/// An orbit camera around a diorama.
public struct DioramaCamera: Sendable, Equatable {
  /// Angle around the vertical axis, radians (0 looks from +Z toward the origin).
  public var yaw: Float
  /// Elevation above the horizon, radians.
  public var pitch: Float
  /// Distance multiplier: 1 shows the whole sphere, less is closer.
  public var zoom: Float
  /// Vertical field of view, degrees.
  public var fovDegrees: Float

  public static let pitchRange: ClosedRange<Float> = -0.15 ... 1.3
  public static let zoomRange: ClosedRange<Float> = 0.3 ... 2.0

  public init(yaw: Float = 0.6, pitch: Float = 0.32, zoom: Float = 1, fovDegrees: Float = 34) {
    self.yaw = yaw
    self.pitch = pitch
    self.zoom = zoom
    self.fovDegrees = fovDegrees
  }

  /// A camera moved by a drag of `dx`, `dy` points (turn and tilt) and a pinch scale (> 1 comes closer).
  public func orbited(dx: Float, dy: Float, pinch: Float = 1) -> DioramaCamera {
    var c = self
    c.yaw += dx * 0.008
    c.pitch = min(max(c.pitch + dy * 0.006, Self.pitchRange.lowerBound), Self.pitchRange.upperBound)
    c.zoom = min(max(c.zoom / max(pinch, 0.05), Self.zoomRange.lowerBound), Self.zoomRange.upperBound)
    return c
  }

  /// Distance from the origin at which the sphere of radius `radius` just fits a view of this `aspect`.
  func distance(radius: Float, aspect: Float) -> Float {
    let halfV = fovDegrees * .pi / 360
    let halfH = atan(tan(halfV) * aspect)
    return radius * 1.22 / sin(min(halfV, halfH)) * zoom
  }

  /// The head pose (camera to world, right-handed, +Y up, looking along its -Z) of a camera on the orbit sphere
  /// looking at the origin.
  public func headPose(framing: DioramaFraming, aspect: Float) -> simd_float4x4 {
    let d = distance(radius: framing.shownRadius, aspect: aspect)
    let eye = SIMD3<Float>(sin(yaw) * cos(pitch), sin(pitch), cos(yaw) * cos(pitch)) * d
    let back = simd_normalize(eye)
    let right = simd_normalize(simd_cross(SIMD3(0, 1, 0), back))
    let up = simd_cross(back, right)
    return simd_float4x4(columns: (SIMD4(right, 0), SIMD4(up, 0), SIMD4(back, 0), SIMD4(eye, 1)))
  }
}
