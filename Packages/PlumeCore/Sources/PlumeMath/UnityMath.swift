// Copyright 2026 100visionapps. Portions derived from Tilt Brush, Copyright 2020 Google LLC.
// Licensed under the Apache License, Version 2.0. See LICENSE and NOTICE.
//
// Unity-compatible math helpers.
//
// Sketch data (.tilt files) and every brush geometry algorithm we port were written
// against Unity's math library. To keep geometry regeneration faithful, PlumeCore does
// all canvas-space math with Unity semantics (left-handed, +Y up, +Z forward, angles in
// degrees for public APIs). The renderer converts canvas space to visionOS world space
// (right-handed, -Z forward) once, at the canvas root, via `AxisConvention.unityToRealityKit`.
// See docs/adr/0003-canvas-space-keeps-unity-convention.md.

import simd

public typealias Vec2 = SIMD2<Float>
public typealias Vec3 = SIMD3<Float>
public typealias Vec4 = SIMD4<Float>
public typealias Quat = simd_quatf

public enum Mathf {
  public static let pi: Float = .pi
  public static let deg2Rad: Float = .pi / 180
  public static let rad2Deg: Float = 180 / .pi
  /// Unity's `Mathf.Epsilon` (smallest positive subnormal float).
  public static let epsilon: Float = .leastNonzeroMagnitude

  @inlinable public static func clamp01(_ v: Float) -> Float { min(max(v, 0), 1) }
  @inlinable public static func clamp(_ v: Float, _ lo: Float, _ hi: Float) -> Float { min(max(v, lo), hi) }

  /// Unity `Mathf.Lerp` (t clamped to [0, 1]).
  @inlinable public static func lerp(_ a: Float, _ b: Float, _ t: Float) -> Float { a + (b - a) * clamp01(t) }
  /// Unity `Mathf.LerpUnclamped`.
  @inlinable public static func lerpUnclamped(_ a: Float, _ b: Float, _ t: Float) -> Float { a + (b - a) * t }

  /// Unity `Mathf.InverseLerp`.
  @inlinable public static func inverseLerp(_ a: Float, _ b: Float, _ v: Float) -> Float {
    a != b ? clamp01((v - a) / (b - a)) : 0
  }

  /// Unity `Mathf.SmoothStep` (Hermite between from/to).
  @inlinable public static func smoothStep(_ from: Float, _ to: Float, _ t: Float) -> Float {
    let t = clamp01(t)
    let h = -2 * t * t * t + 3 * t * t
    return to * h + from * (1 - h)
  }

  /// Unity `Mathf.Approximately`.
  @inlinable public static func approximately(_ a: Float, _ b: Float) -> Bool {
    abs(b - a) < max(1e-6 * max(abs(a), abs(b)), epsilon * 8)
  }

  /// Unity `Mathf.Repeat`.
  @inlinable public static func `repeat`(_ t: Float, _ length: Float) -> Float {
    clamp(t - (t / length).rounded(.down) * length, 0, length)
  }
}

// MARK: - Vector helpers

public extension SIMD3 where Scalar == Float {
  static let unityRight = Vec3(1, 0, 0)
  static let unityUp = Vec3(0, 1, 0)
  /// Unity forward is +Z (left-handed). visionOS forward is -Z.
  static let unityForward = Vec3(0, 0, 1)

  @inlinable var magnitude: Float { simd_length(self) }
  @inlinable var sqrMagnitude: Float { simd_length_squared(self) }

  /// Unity `Vector3.normalized`: returns zero for vectors shorter than 1e-5.
  @inlinable var unityNormalized: Vec3 {
    let m = simd_length(self)
    return m > 1e-5 ? self / m : .zero
  }

  /// Unity `Vector3.Lerp` (clamped).
  @inlinable static func lerp(_ a: Vec3, _ b: Vec3, _ t: Float) -> Vec3 { a + (b - a) * Mathf.clamp01(t) }
}

// MARK: - Quaternion helpers (Unity semantics)

public extension simd_quatf {
  static let identity = simd_quatf(ix: 0, iy: 0, iz: 0, r: 1)

  /// Construct from Unity's (x, y, z, w) component order.
  @inlinable init(unityX x: Float, y: Float, z: Float, w: Float) {
    self.init(ix: x, iy: y, iz: z, r: w)
  }

  /// Unity component accessors.
  @inlinable var x: Float { imag.x }
  @inlinable var y: Float { imag.y }
  @inlinable var z: Float { imag.z }
  @inlinable var w: Float { real }

  /// Unity `Quaternion.AngleAxis` (angle in degrees).
  @inlinable static func angleAxis(degrees: Float, axis: Vec3) -> Quat {
    let n = axis.unityNormalized
    if n == .zero { return .identity }
    return simd_quatf(angle: degrees * Mathf.deg2Rad, axis: n)
  }

  /// Unity `Quaternion.Euler(x, y, z)` (degrees). Unity applies Z, then X, then Y.
  @inlinable static func euler(degrees e: Vec3) -> Quat {
    let qx = simd_quatf(angle: e.x * Mathf.deg2Rad, axis: .unityRight)
    let qy = simd_quatf(angle: e.y * Mathf.deg2Rad, axis: .unityUp)
    let qz = simd_quatf(angle: e.z * Mathf.deg2Rad, axis: .unityForward)
    return qy * qx * qz
  }

  /// Unity `Quaternion.LookRotation(forward, upwards)` in Unity's left-handed convention:
  /// the result maps +Z to `forward` and +Y as close as possible to `upwards`.
  static func lookRotation(forward: Vec3, up: Vec3 = .unityUp) -> Quat {
    let f = forward.unityNormalized
    if f == .zero { return .identity }
    var r = simd_cross(up, f)
    if simd_length_squared(r) < 1e-12 {
      // Forward and up are colinear; Unity falls back to the shortest arc from +Z.
      return fromToRotation(from: .unityForward, to: f)
    }
    r = simd_normalize(r)
    let u = simd_cross(f, r)
    return simd_quatf(simd_float3x3(columns: (r, u, f))).normalized
  }

  /// Unity `Quaternion.FromToRotation`.
  static func fromToRotation(from: Vec3, to: Vec3) -> Quat {
    let a = from.unityNormalized, b = to.unityNormalized
    if a == .zero || b == .zero { return .identity }
    let d = simd_dot(a, b)
    if d < -0.999999 {
      // 180 degree turn: pick any orthogonal axis.
      var axis = simd_cross(.unityRight, a)
      if simd_length_squared(axis) < 1e-6 { axis = simd_cross(.unityUp, a) }
      return simd_quatf(angle: .pi, axis: simd_normalize(axis))
    }
    return simd_quatf(from: a, to: b)
  }

  /// Tilt Brush `QuaternionExtensions.TrueInverse` (correct for non-unit quaternions).
  @inlinable var trueInverse: Quat { inverse }

  /// Unity `q * v`.
  @inlinable func rotate(_ v: Vec3) -> Vec3 { act(v) }

  /// Unity `Quaternion.Slerp` (t clamped).
  @inlinable static func slerp(_ a: Quat, _ b: Quat, _ t: Float) -> Quat {
    simd_slerp(a, b, Mathf.clamp01(t))
  }

  /// Unity `Quaternion.Angle` in degrees.
  @inlinable static func angle(_ a: Quat, _ b: Quat) -> Float {
    let d = min(abs(simd_dot(a.vector, b.vector)), 1)
    return d > 1 - 1e-6 ? 0 : acos(d) * 2 * Mathf.rad2Deg
  }

  @inlinable var isFinite: Bool {
    vector.x.isFinite && vector.y.isFinite && vector.z.isFinite && vector.w.isFinite
  }
}

// MARK: - Quaternion log/exp and constrained deltas (Tilt Brush QuaternionExtensions / MathUtils)

public extension simd_quatf {
  /// Tilt Brush `Negated()`.
  @inlinable var negated: Quat { Quat(vector: -vector) }

  /// Tilt Brush `Log()` for unit quaternions: returns a pure quaternion (w = 0) whose
  /// imaginary part is axis * half-angle.
  func unitLog() -> Quat {
    let v = imag
    let sinTheta = simd_length(v)
    let theta = atan2(sinTheta, real)
    if sinTheta < 1e-5 {
      // theta / sin(theta) -> 1 near identity; near -identity the axis is undefined.
      return real > 0 ? Quat(ix: v.x, iy: v.y, iz: v.z, r: 0)
                      : Quat(ix: theta, iy: 0, iz: 0, r: 0)
    }
    let k = theta / sinTheta
    return Quat(ix: v.x * k, iy: v.y * k, iz: v.z * k, r: 0)
  }

  /// Tilt Brush `Exp()` for pure quaternions (w must be 0).
  func pureExp() -> Quat {
    let v = imag
    let len = simd_length(v)
    let s: Float = len < 1e-4 ? 1 : sin(len) / len
    let w = v * s
    return Quat(ix: w.x, iy: w.y, iz: w.z, r: cos(len))
  }

  /// Tilt Brush `MathUtils.ConstrainRotationDelta`: the part of the rotation q0 -> q1 that
  /// is about `axis` (twist decomposition in log space).
  static func constrainRotationDelta(_ q0: Quat, _ q1: Quat, axis: Vec3) -> Quat {
    var q1 = q1
    if simd_dot(q0.vector, q1.vector) < 0 { q1 = q1.negated }
    let a = axis.unityNormalized
    let adjust = q1 * q0.inverse
    let ln = adjust.normalized.unitLog().imag
    let constrained = a * simd_dot(a, ln)
    return Quat(ix: constrained.x, iy: constrained.y, iz: constrained.z, r: 0).pureExp()
  }
}
