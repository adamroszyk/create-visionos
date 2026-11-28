// Copyright 2026 100visionapps. Portions derived from Tilt Brush, Copyright 2020 Google LLC.
// Licensed under the Apache License, Version 2.0. See LICENSE and NOTICE.
//
// Per-brush colour limits. Ports:
//   Assets/Scripts/BrushColorController.cs        CurrentColor setter and OnMainPointerBrushChange
//   Assets/Scripts/Util/ColorPickerUtils.cs       ClampLuminance (:553-566), the HS-L cases of
//                                                 ApplySliderConstraint / ApplyPlanarConstraint (:349-419)
//   Assets/Scripts/HSLColor.cs                    Color <-> HSL
// Colours are gamma-space RGBA (Unity `Color`), as Tilt Brush stores them.

/// `BrushDescriptor.m_ColorLuminanceMin` and `m_ColorSaturationMax` plus the rules that apply them.
public struct BrushColorLimits: Sendable, Equatable {
  /// Minimum HSL lightness, in [0, 1).
  public var luminanceMin: Float
  /// Maximum HSL saturation, in (0, 1].
  public var saturationMax: Float

  public init(luminanceMin: Float = 0, saturationMax: Float = 1) {
    self.luminanceMin = luminanceMin
    self.saturationMax = saturationMax
  }

  /// No restriction (descriptor defaults).
  public static let none = BrushColorLimits()

  /// `ColorPickerUtils.ClampLuminance`: lifts HSL lightness to `luminanceMin`. HDR colours (any of r, g, b
  /// above 1) cannot be converted to HSL and already satisfy the minimum, so they pass through. A colour that
  /// is already bright enough is returned untouched (no round trip through HSL).
  public func clampLuminance(_ color: SIMD4<Float>) -> SIMD4<Float> {
    if color.x > 1 || color.y > 1 || color.z > 1 { return color }
    var hsl = HSL(color: color)
    if hsl.l >= luminanceMin { return color }
    hsl.l = luminanceMin
    return hsl.color
  }

  /// `BrushColorController.CurrentColor` setter: the colour the brush actually receives. Luminance only:
  /// the saturation maximum is enforced by the picker, never here (BrushColorController.cs:23-48).
  public func apply(to color: SIMD4<Float>) -> SIMD4<Float> { clampLuminance(color) }

  /// `BrushColorController.OnMainPointerBrushChange`: on a brush change the current colour is re-assigned only
  /// when it violates the new limits, and the re-assignment is the luminance clamp alone. So a colour that is
  /// too saturated for the new brush survives the change unless its lightness is also too low.
  public func colorAfterBrushChange(_ color: SIMD4<Float>) -> SIMD4<Float> {
    if color.x > 1 || color.y > 1 || color.z > 1 { return color }
    let hsl = HSL(color: color)
    if hsl.l < luminanceMin || hsl.s > saturationMax { return apply(to: color) }
    return color
  }

  /// A colour chosen in the picker, in the default `HS_L_Polar` mode: the plane radius (saturation) is clamped
  /// to `saturationMax` (`ApplyPlanarConstraint`, polar case) and the lightness slider to `luminanceMin`
  /// (`ApplySliderConstraint`, HS-L case), then the brush's own luminance clamp runs. A pick outside the disc
  /// therefore projects to the rim rather than being ignored. HDR colours pass through.
  public func constrainPicked(_ color: SIMD4<Float>) -> SIMD4<Float> {
    if color.x > 1 || color.y > 1 || color.z > 1 { return color }
    var hsl = HSL(color: color)
    if hsl.s > saturationMax || hsl.l < luminanceMin {
      hsl.s = min(hsl.s, saturationMax)
      hsl.l = max(hsl.l, luminanceMin)
      return apply(to: hsl.color)
    }
    return apply(to: color)
  }
}

/// `HSLColor.cs` (`h` in [0, 6), not degrees). Internal: StrokeKit has its own copy for backface hue shift.
struct HSL: Equatable, Sendable {
  static let hueMax: Float = 6

  var h: Float
  var s: Float
  var l: Float
  var a: Float

  init(h: Float, s: Float, l: Float, a: Float = 1) {
    var hh = h.truncatingRemainder(dividingBy: Self.hueMax)  // C# `%` on floats is fmod
    if hh < 0 { hh += Self.hueMax }
    self.h = hh
    self.s = s
    self.l = l
    self.a = a
  }

  /// `explicit operator HSLColor(Color)`. HDR input is clamped to 1, as the original does after its assert.
  init(color c: SIMD4<Float>) {
    var color = c
    var mn = min(min(color.x, color.y), color.z)
    if mn > 1 {
      mn = 1
      color.x = min(color.x, mn)
      color.y = min(color.y, mn)
      color.z = min(color.z, mn)
      color.w = min(color.w, mn)
    }
    let mx = max(max(color.x, color.y), color.z)
    let delta = mx - mn
    var h: Float = 0
    var s: Float = 0
    let l = (mx + mn) * 0.5
    if delta != 0 {
      s = l < 0.5 ? delta / (mx + mn) : delta / (2 - mx - mn)
      if color.x == mx {
        h = (color.y - color.z) / delta
      } else if color.y == mx {
        h = 2 + (color.z - color.x) / delta
      } else if color.z == mx {
        h = 4 + (color.x - color.y) / delta
      }
    }
    h *= Self.hueMax / 6
    self.init(h: h, s: s, l: l, a: color.w)
  }

  /// `explicit operator Color(HSLColor)`.
  var color: SIMD4<Float> {
    if s == 0 { return SIMD4(l, l, l, a) }
    let t2: Float = l < 0.5 ? l * (1 + s) : (l + s) - (l * s)
    let t1 = 2 * l - t2
    let th = h * (6 / Self.hueMax)
    return SIMD4(Self.channel(th + 2, t1, t2), Self.channel(th, t1, t2), Self.channel(th - 2, t1, t2), a)
  }

  /// `ColorCalc`: `c` is periodic in [0, 6); t1 and t2 are in [0, 1].
  private static func channel(_ c0: Float, _ t1: Float, _ t2: Float) -> Float {
    var c = c0
    if c < 0 { c += 6 } else if c >= 6 { c -= 6 }
    if c < 1 { return t1 + (t2 - t1) * c }
    if c < 3 { return t2 }
    if c < 4 { return t1 + (t2 - t1) * (4 - c) }
    return t1
  }
}
