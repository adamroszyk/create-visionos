// Copyright 2026 100visionapps. Portions derived from Tilt Brush, Copyright 2020 Google LLC.
// Licensed under the Apache License, Version 2.0. See LICENSE and NOTICE.
//
// Axis-convention conversions (port of Assets/Scripts/Util/AxisConvention.cs plus the
// visionOS conventions we need).
//
// Canvas space (everything in a .tilt and everything StrokeKit generates) uses Unity's
// convention: right +X, up +Y, forward +Z (left-handed).
// visionOS / RealityKit / ARKit / CompositorServices world space: right +X, up +Y,
// forward -Z (right-handed). USD and glTF-as-written-by-Tilt-Brush use the same.
//
// The change of basis is the reflection S = diag(1, 1, -1). It has determinant -1, so it
// flips triangle winding: the renderer applies S once at the canvas root and inverts its
// front-face winding for canvas content (see docs/adr/0003).

import simd

public struct AxisConvention: Sendable, Equatable {
  public var right: Vec3
  public var up: Vec3
  public var forward: Vec3

  public init(right: Vec3, up: Vec3, forward: Vec3) {
    self.right = right
    self.up = up
    self.forward = forward
  }

  public static let unity = AxisConvention(right: Vec3(1, 0, 0), up: Vec3(0, 1, 0), forward: Vec3(0, 0, 1))
  /// visionOS, RealityKit, ARKit, CompositorServices, USD.
  public static let realityKit = AxisConvention(right: Vec3(1, 0, 0), up: Vec3(0, 1, 0), forward: Vec3(0, 0, -1))
  public static let usd = realityKit
  /// Tilt Brush's legacy glTF 1 / Poly convention.
  public static let gltfAccordingToPoly = realityKit
  /// glTF 2.0 per spec as interpreted by Tilt Brush ("front faces +Z").
  public static let gltf2 = AxisConvention(right: Vec3(-1, 0, 0), up: Vec3(0, 1, 0), forward: Vec3(0, 0, 1))
  public static let fbxAccordingToUnity = AxisConvention(right: Vec3(-1, 0, 0), up: Vec3(0, 1, 0), forward: Vec3(0, 0, 1))

  /// Matrix converting a vector from Unity axes to `dst` axes.
  public static func fromUnity(_ dst: AxisConvention) -> simd_float4x4 {
    simd_float4x4(columns: (Vec4(dst.right, 0), Vec4(dst.up, 0), Vec4(dst.forward, 0), Vec4(0, 0, 0, 1)))
  }

  /// Matrix converting a vector from `src` axes to Unity axes (transpose: orthonormal).
  public static func toUnity(_ src: AxisConvention) -> simd_float4x4 { fromUnity(src).transpose }

  /// Unity canvas space -> visionOS world space: diag(1, 1, -1).
  public static let unityToRealityKit: simd_float4x4 = fromUnity(.realityKit)

  @inlinable public static func pointUnityToRealityKit(_ p: Vec3) -> Vec3 { Vec3(p.x, p.y, -p.z) }
  @inlinable public static func pointRealityKitToUnity(_ p: Vec3) -> Vec3 { Vec3(p.x, p.y, -p.z) }

  /// Conjugating a rotation by the Z reflection negates the x and y imaginary parts.
  @inlinable public static func rotationUnityToRealityKit(_ q: Quat) -> Quat {
    Quat(ix: -q.imag.x, iy: -q.imag.y, iz: q.imag.z, r: q.real)
  }

  @inlinable public static func rotationRealityKitToUnity(_ q: Quat) -> Quat { rotationUnityToRealityKit(q) }

  public static func transformUnityToRealityKit(_ xf: TrTransform) -> TrTransform {
    TrTransform(translation: pointUnityToRealityKit(xf.translation),
                rotation: rotationUnityToRealityKit(xf.rotation),
                scale: xf.scale)
  }

  public static func transformRealityKitToUnity(_ xf: TrTransform) -> TrTransform {
    transformUnityToRealityKit(xf)
  }
}
