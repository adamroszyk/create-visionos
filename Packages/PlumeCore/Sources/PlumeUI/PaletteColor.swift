// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// Colour maths of the palette's colour tab: the saturation/value field and the hue strip work in HSV, the brush
// colour is gamma-space RGB (the space Tilt Brush stores).

import Foundation
import simd

public enum PaletteColor {
  /// h, s, v in [0, 1] (hue wraps).
  public static func hsv(fromRGB c: SIMD3<Float>) -> SIMD3<Float> {
    let mx = max(c.x, c.y, c.z), mn = min(c.x, c.y, c.z)
    let d = mx - mn
    var h: Float = 0
    if d > 1e-6 {
      if mx == c.x { h = (c.y - c.z) / d + (c.y < c.z ? 6 : 0) }
      else if mx == c.y { h = (c.z - c.x) / d + 2 }
      else { h = (c.x - c.y) / d + 4 }
      h /= 6
    }
    return SIMD3(h, mx > 1e-6 ? d / mx : 0, mx)
  }

  public static func rgb(fromHSV c: SIMD3<Float>) -> SIMD3<Float> {
    let h = c.x - c.x.rounded(.down)
    let s = min(max(c.y, 0), 1), v = min(max(c.z, 0), 1)
    let i = Int(h * 6) % 6
    let f = h * 6 - Float(Int(h * 6))
    let p = v * (1 - s), q = v * (1 - f * s), t = v * (1 - (1 - f) * s)
    switch i {
    case 0: return SIMD3(v, t, p)
    case 1: return SIMD3(q, v, p)
    case 2: return SIMD3(p, v, t)
    case 3: return SIMD3(p, q, v)
    case 4: return SIMD3(t, p, v)
    default: return SIMD3(v, p, q)
    }
  }

  /// The 8-bit RGBA of a colour: what `PaletteAction.setColor` carries.
  public static func rgba8(_ rgb: SIMD3<Float>) -> SIMD4<UInt8> {
    func q(_ x: Float) -> UInt8 { UInt8((min(max(x, 0), 1) * 255).rounded()) }
    return SIMD4(q(rgb.x), q(rgb.y), q(rgb.z), 255)
  }

  public static func rgb(fromRGBA8 c: SIMD4<UInt8>) -> SIMD3<Float> {
    SIMD3(Float(c.x), Float(c.y), Float(c.z)) / 255
  }
}
