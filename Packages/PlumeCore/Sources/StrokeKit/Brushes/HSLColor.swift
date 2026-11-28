// Copyright 2026 100visionapps. Portions derived from Tilt Brush, Copyright 2020 Google LLC.
// Licensed under the Apache License, Version 2.0. See LICENSE and NOTICE.
//
// Port of Assets/Scripts/HSLColor.cs (the parts brushes use: Color <-> HSL and HueDegrees).
// Used by QuadStripBrush for BrushDescriptor.m_BackfaceHueShift.

import PlumeMath

/// Tilt Brush's HSL color. `h` is in [0, HUE_MAX), not degrees.
struct HSLColor: Equatable, Sendable {
  static let HUE_MAX: Float = 6

  var h: Float
  var s: Float
  var l: Float
  var a: Float

  /// C# `%` on floats is fmod (truncatingRemainder), so negative hues need the fix-up.
  init(h H: Float, s S: Float, l L: Float, a alpha: Float = 1) {
    var hh = H.truncatingRemainder(dividingBy: Self.HUE_MAX)
    if hh < 0 { hh += Self.HUE_MAX }
    h = hh
    s = S
    l = L
    a = alpha
  }

  var hueDegrees: Float {
    get { h * (360 / Self.HUE_MAX) }
    set {
      // Order of operations matters (the original avoids a ULP error this way).
      var value = ((newValue * Self.HUE_MAX) / 360).truncatingRemainder(dividingBy: Self.HUE_MAX)
      if value < 0 { value += Self.HUE_MAX }
      h = value
    }
  }

  /// `explicit operator HSLColor(Color)`. `c` is a Unity `Color` (r, g, b, a).
  init(color c: SIMD4<Float>) {
    var color = c
    var mn = Self.unityMin(Self.unityMin(color.x, color.y), color.z)
    if mn > 1 {
      // HDR input: the original asserts and clamps.
      mn = 1
      color.x = Self.unityMin(color.x, mn)
      color.y = Self.unityMin(color.y, mn)
      color.z = Self.unityMin(color.z, mn)
      color.w = Self.unityMin(color.w, mn)
    }
    let mx = Self.unityMax(Self.unityMax(color.x, color.y), color.z)
    let delta = mx - mn
    var h: Float = 0
    var s: Float = 0
    let l = (mx + mn) * 0.5
    if delta != 0 {
      if l < 0.5 {
        s = delta / (mx + mn)
      } else {
        s = delta / (2 - mx - mn)
      }
      if color.x == mx {
        h = (color.y - color.z) / delta
      } else if color.y == mx {
        h = 2 + (color.z - color.x) / delta
      } else if color.z == mx {
        h = 4 + (color.x - color.y) / delta
      }
    }
    h *= Self.HUE_MAX / 6
    self.init(h: h, s: s, l: l, a: color.w)
  }

  /// `explicit operator Color(HSLColor)`.
  var color: SIMD4<Float> {
    if s == 0 { return SIMD4(l, l, l, a) }
    let t2: Float
    if l < 0.5 {
      t2 = l * (1 + s)
    } else {
      t2 = (l + s) - (l * s)
    }
    let t1 = 2 * l - t2
    let th = h * (6 / Self.HUE_MAX)
    return SIMD4(Self.colorCalc(th + 2, t1, t2), Self.colorCalc(th, t1, t2),
                 Self.colorCalc(th - 2, t1, t2), a)
  }

  /// c is periodic in [0, 6); t1, t2 in [0, 1].
  private static func colorCalc(_ c: Float, _ t1: Float, _ t2: Float) -> Float {
    var c = c
    if c < 0 { c += 6 } else if c >= 6 { c -= 6 }
    if c < 1 { return t1 + (t2 - t1) * c }
    if c < 3 { return t2 }
    if c < 4 { return t1 + (t2 - t1) * (4 - c) }
    return t1
  }

  /// `implicit operator HSLColor(Color32)`: Color32 -> Color (c / 255f) -> HSLColor.
  init(color32 c: SIMD4<UInt8>) {
    self.init(color: SIMD4(Float(c.x) / 255, Float(c.y) / 255, Float(c.z) / 255, Float(c.w) / 255))
  }

  // Unity Mathf.Min/Max (a < b ? a : b), which differ from Swift's min/max only for NaN.
  @inline(__always) private static func unityMin(_ a: Float, _ b: Float) -> Float { a < b ? a : b }
  @inline(__always) private static func unityMax(_ a: Float, _ b: Float) -> Float { a > b ? a : b }
}
