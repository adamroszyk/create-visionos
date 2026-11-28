// Copyright 2026 100visionapps. Portions derived from Tilt Brush, Copyright 2020 Google LLC.
// Licensed under the Apache License, Version 2.0. See LICENSE and NOTICE.
//
// Bit-exact port of Tilt Brush `StatelessRng` (Assets/Scripts/Util/StatelessRng.cs).
//
// Brushes that scatter geometry (spray, particles, hulls...) draw random numbers from a
// stateless generator keyed by (stroke seed, salt). The seed is saved in the .tilt file,
// so reproducing this generator exactly is what makes saved sketches regenerate
// identically. Do not "improve" this code: any change breaks deterministic loading.

import simd

public struct StatelessRng: Sendable, Equatable {
  /// 2^-32 as a Float.
  @usableFromInline static let twoToNegative32: Float = 1.0 / 4_294_967_296.0
  /// 1 minus ulp/2: the largest float strictly less than one.
  public static let largestFloatLessThanOne: Float = 1 - (1.0 / 16_777_216.0)

  public let seed: Int32

  public init(seed: Int32) { self.seed = seed }

  /// Low-bias 32-bit integer hash (constants from skeeto/hash-prospector).
  @inlinable static func lowbias32(_ v: UInt32) -> UInt32 {
    var x = v
    x ^= x >> 16
    x = x &* 0x7feb_352d
    x ^= x >> 15
    x = x &* 0x846c_a68b
    x ^= x >> 16
    return x
  }

  /// Maps a UInt32 to [0, 1), guarding against rounding up to exactly 1.
  @inlinable static func uint32ToFloat01(_ a: UInt32) -> Float {
    min(Float(a) * twoToNegative32, largestFloatLessThanOne)
  }

  /// Uniform in [0, 1).
  public func in01(_ salt: Int32) -> Float {
    let hash = Self.lowbias32(UInt32(bitPattern: seed ^ salt))
    return Self.uint32ToFloat01(hash)
  }

  /// Uniform in [min, max).
  public func inRange(_ salt: Int32, _ lo: Float, _ hi: Float) -> Float {
    lo + (hi - lo) * in01(salt)
  }

  /// Integer uniform in [min, max). Matches C# `(int)` truncation.
  public func inIntRange(_ salt: Int32, _ lo: Int32, _ hi: Int32) -> Int32 {
    let delta = hi - lo
    return lo + Int32(Float(delta) * in01(salt))
  }

  /// Unit vector uniformly distributed on the unit circle. Note Tilt Brush's (sin, cos) order.
  public func onUnitCircle(_ salt: Int32) -> Vec2 {
    let angle = inRange(salt, 0, 2 * Float.pi)
    return Vec2(sin(angle), cos(angle))
  }

  /// Uniform over the unit disc's area. Uses salts `salt` and `salt + 1`.
  public func inUnitCircle(_ salt: Int32) -> Vec2 {
    let k = in01(salt &+ 1).squareRoot()
    return k * onUnitCircle(salt)
  }

  /// Uniform on the unit sphere's surface. Uses salts `salt` and `salt + 1`.
  public func onUnitSphere(_ salt: Int32) -> Vec3 {
    let u = inRange(salt, -1, 1)
    let theta = inRange(salt &+ 1, 0, 2 * Float.pi)
    let k = (1 - u * u).squareRoot()
    return Vec3(k * cos(theta), k * sin(theta), u)
  }

  /// Uniform over the unit sphere's volume. Uses salts `salt` ... `salt + 2`.
  public func inUnitSphere(_ salt: Int32) -> Vec3 {
    let k = pow(in01(salt &+ 2), 1.0 / 3.0)
    return k * onUnitSphere(salt)
  }

  /// Uniformly distributed unit quaternion (Marsaglia 1972). Uses salts `salt` ... `salt + 2`.
  public func rotation(_ salt: Int32) -> Quat {
    let v12 = inUnitCircle(salt)
    let s1 = simd_length_squared(v12)
    let v34 = max(1 - s1, 0).squareRoot() * onUnitCircle(salt &+ 2)
    return Quat(unityX: v12.x, y: v12.y, z: v34.x, w: v34.y)
  }
}
