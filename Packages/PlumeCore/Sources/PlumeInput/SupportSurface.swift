// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// Real horizontal surfaces (floor, tables, seats) from plane detection, and the rule that lands a Castle stroke on
// one: the highest surface whose rectangle holds the fingertip and whose height is just below it (or a hair above).
// World space: visionOS metres, +Y up.

import simd
import PlumeMath

public struct SupportSurface: Sendable, Equatable {
  /// Centre of the plane's rectangle.
  public var center: Vec3
  /// Unit horizontal axes along the rectangle's two sides.
  public var axisU: Vec3
  public var axisV: Vec3
  /// Half the rectangle's size along `axisU` and `axisV`.
  public var halfExtent: SIMD2<Float>

  public init(center: Vec3, axisU: Vec3, axisV: Vec3, halfExtent: SIMD2<Float>) {
    self.center = center
    self.axisU = axisU
    self.axisV = axisV
    self.halfExtent = halfExtent
  }

  /// An axis-aligned surface (tests, demos).
  public init(height: Float, center: SIMD2<Float> = .zero, size: SIMD2<Float>) {
    self.init(center: Vec3(center.x, height, center.y), axisU: Vec3(1, 0, 0), axisV: Vec3(0, 0, 1), halfExtent: size / 2)
  }

  /// A detected plane: `worldFromExtent` is the anchor's world transform times its extent transform, `width` and
  /// `height` the extent's size. Whichever local axis ends up vertical is the normal; the other two span the
  /// rectangle. Nil for a plane that is not horizontal.
  public init?(worldFromExtent m: simd_float4x4, width: Float, height: Float) {
    let x = Vec3(m.columns.0.x, m.columns.0.y, m.columns.0.z)
    let y = Vec3(m.columns.1.x, m.columns.1.y, m.columns.1.z)
    let z = Vec3(m.columns.2.x, m.columns.2.y, m.columns.2.z)
    let side: Vec3
    if abs(simd_normalize(y).y) >= abs(simd_normalize(z).y) {
      guard abs(simd_normalize(y).y) > 0.9 else { return nil }
      side = z
    } else {
      guard abs(simd_normalize(z).y) > 0.9 else { return nil }
      side = y
    }
    self.init(center: Vec3(m.columns.3.x, m.columns.3.y, m.columns.3.z), axisU: Self.flat(x), axisV: Self.flat(side),
              halfExtent: SIMD2(width, height) / 2)
  }

  public var height: Float { center.y }

  /// True when `p`, seen from above, lies on the rectangle (grown by `margin` metres).
  public func contains(_ p: Vec3, margin: Float = 0) -> Bool {
    let d = p - center
    return abs(simd_dot(d, axisU)) <= halfExtent.x + margin && abs(simd_dot(d, axisV)) <= halfExtent.y + margin
  }

  static func flat(_ v: Vec3) -> Vec3 {
    let h = Vec3(v.x, 0, v.z)
    let l = simd_length(h)
    return l > 1e-6 ? h / l : Vec3(1, 0, 0)
  }
}

public enum SurfaceSnap {
  /// How far above a surface the fingertip may start and still land on it (metres).
  public static let reachAbove: Float = 0.15
  /// How far the fingertip may dip into a surface (hands sink into tables).
  public static let reachBelow: Float = 0.06
  /// Slack around a plane's rectangle: detected planes stop short of real table edges.
  public static let edgeMargin: Float = 0.06

  /// The surface a stroke starting at `p` lands on: the highest one in reach whose rectangle holds `p`.
  public static func surface(under p: Vec3, in surfaces: [SupportSurface]) -> SupportSurface? {
    surfaces
      .filter { p.y - $0.height <= reachAbove && $0.height - p.y <= reachBelow && $0.contains(p, margin: edgeMargin) }
      .max { $0.height < $1.height }
  }
}
