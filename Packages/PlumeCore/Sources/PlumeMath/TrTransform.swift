// Copyright 2026 100visionapps. Portions derived from Tilt Brush, Copyright 2020 Google LLC.
// Licensed under the Apache License, Version 2.0. See LICENSE and NOTICE.
//
// Port of Tilt Brush `TrTransform` (Assets/Scripts/Util/TrTransform.cs):
// translation + rotation + *uniform* scale. Tilt Brush uses this everywhere for
// scene/canvas/widget poses; .tilt metadata stores poses in this form.

import simd

public struct TrTransform: Equatable, Sendable, CustomStringConvertible {
  public var translation: Vec3
  public var rotation: Quat
  public var scale: Float

  public init(translation: Vec3 = .zero, rotation: Quat = .identity, scale: Float = 1) {
    self.translation = translation
    self.rotation = rotation
    self.scale = scale
  }

  public static let identity = TrTransform()

  public static func T(_ t: Vec3) -> TrTransform { .init(translation: t) }
  public static func R(_ r: Quat) -> TrTransform { .init(rotation: r) }
  public static func R(degrees: Float, axis: Vec3) -> TrTransform { .init(rotation: .angleAxis(degrees: degrees, axis: axis)) }
  public static func S(_ s: Float) -> TrTransform { .init(scale: s) }
  public static func TR(_ t: Vec3, _ r: Quat) -> TrTransform { .init(translation: t, rotation: r) }
  public static func TRS(_ t: Vec3, _ r: Quat, _ s: Float) -> TrTransform { .init(translation: t, rotation: r, scale: s) }

  /// `InvMul(a, b) == a.inverse * b`, computed without building the inverse.
  public static func invMul(_ a: TrTransform, _ b: TrTransform) -> TrTransform {
    let aInv = a.rotation.trueInverse
    return TRS(aInv.rotate((b.translation - a.translation) / a.scale),
               aInv * b.rotation,
               b.scale / a.scale)
  }

  /// Interpolates translation linearly, rotation spherically and scale logarithmically.
  public static func lerp(_ a: TrTransform, _ b: TrTransform, _ t: Float) -> TrTransform {
    precondition(a.scale > 0 && b.scale > 0)
    return TRS(.lerp(a.translation, b.translation, t),
               .slerp(a.rotation, b.rotation, t),
               exp(Mathf.lerp(log(a.scale), log(b.scale), t)))
  }

  public static func * (a: TrTransform, b: TrTransform) -> TrTransform {
    TRS(a.rotation.rotate(a.scale * b.translation) + a.translation,
        a.rotation * b.rotation,
        a.scale * b.scale)
  }

  public static func * (a: TrTransform, p: Vec3) -> Vec3 { a.multiplyPoint(p) }

  public var inverse: TrTransform {
    let rInv = rotation.trueInverse
    let invScale = 1 / scale
    return Self.TRS(rInv.rotate(translation) * -invScale, rInv, invScale)
  }

  public var forward: Vec3 { rotation.rotate(.unityForward) }
  public var up: Vec3 { rotation.rotate(.unityUp) }
  public var right: Vec3 { rotation.rotate(.unityRight) }

  public func multiplyPoint(_ p: Vec3) -> Vec3 { translation + rotation.rotate(scale * p) }
  public func multiplyVector(_ v: Vec3) -> Vec3 { rotation.rotate(scale * v) }
  public func multiplyBivector(_ v: Vec3) -> Vec3 { rotation.rotate((scale * scale) * v) }
  public func multiplyNormal(_ v: Vec3) -> Vec3 { rotation.rotate(v) }

  /// Tilt Brush `TransformBy`: conjugate this transform by `rhs` (rhs * this * rhs.inverse),
  /// keeping this transform's scale.
  public func transformed(by rhs: TrTransform) -> TrTransform {
    let similar = rhs.rotation * rotation * rhs.rotation.trueInverse
    let t = similar.rotate(-scale * rhs.translation)
      + rhs.rotation.rotate(rhs.scale * translation)
      + rhs.translation
    return Self.TRS(t, similar, scale)
  }

  public var isFinite: Bool {
    translation.x.isFinite && translation.y.isFinite && translation.z.isFinite
      && rotation.isFinite && scale.isFinite
  }

  /// Column-major 4x4 matrix (same space as the transform; no axis conversion).
  public var matrix: simd_float4x4 {
    let r = simd_float3x3(rotation) * scale
    return simd_float4x4(columns: (
      Vec4(r.columns.0, 0),
      Vec4(r.columns.1, 0),
      Vec4(r.columns.2, 0),
      Vec4(translation, 1)
    ))
  }

  /// Decompose a TRS matrix with uniform scale. Non-uniform scale is averaged.
  public init(matrix m: simd_float4x4) {
    let c0 = Vec3(m.columns.0.x, m.columns.0.y, m.columns.0.z)
    let c1 = Vec3(m.columns.1.x, m.columns.1.y, m.columns.1.z)
    let c2 = Vec3(m.columns.2.x, m.columns.2.y, m.columns.2.z)
    let s = (simd_length(c0) + simd_length(c1) + simd_length(c2)) / 3
    let rot = simd_float3x3(columns: (c0 / s, c1 / s, c2 / s))
    self.init(translation: Vec3(m.columns.3.x, m.columns.3.y, m.columns.3.z),
              rotation: simd_quatf(rot).normalized,
              scale: s)
  }

  public func isApproximately(_ other: TrTransform, tolerance: Float = 1e-4) -> Bool {
    simd_distance(translation, other.translation) <= tolerance
      && Quat.angle(rotation, other.rotation) <= tolerance * Mathf.rad2Deg * 10
      && abs(scale - other.scale) <= tolerance
  }

  public var description: String {
    "TrTransform(t: \(translation), r: \(rotation.vector), s: \(scale))"
  }
}
