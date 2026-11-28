// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// Look-and-feel numbers the palette's two painters share: the SwiftUI view that makes the panel texture (app
// target) and the renderer's overlay quads (hover, press, slider knobs, the colour field). Both read them from
// here so a knob always sits exactly on the track the texture drew. Panel-local meters.

import Foundation
import simd
import PlumeMath

public enum PaletteVisuals {
  /// Corner radius of the panel body.
  public static let panelCornerRadius: Float = 0.007
  /// Corner radius of buttons, tabs and swatch tiles.
  public static let buttonCornerRadius: Float = 0.005
  /// Radius of the size and hue knobs.
  public static let knobRadius: Float = 0.0075
  /// Thickness of a slider track.
  public static let trackHeight: Float = 0.006
  /// How far the pinch-point cursor ring reaches in front of the plane before it is drawn at all (m).
  public static let cursorReach: Float = 0.06

  /// X range (panel-local) the centre of a horizontal slider's knob travels over: the track inset by the knob.
  public static func sliderTravel(_ rect: UIRect) -> ClosedRange<Float> {
    let inset = knobRadius + 0.001
    let lo = rect.center.x - rect.size.x / 2 + inset
    let hi = rect.center.x + rect.size.x / 2 - inset
    return lo ... max(lo, hi)
  }

  /// Knob centre for a slider value in 0...1.
  public static func sliderKnobX(_ rect: UIRect, value: Float) -> Float {
    let t = sliderTravel(rect)
    return t.lowerBound + (t.upperBound - t.lowerBound) * min(max(value, 0), 1)
  }

  /// Corner radius of the highlight laid over a control.
  public static func highlightRadius(for control: UIControl) -> Float {
    switch control.kind {
    case .slider(let horizontal):
      return (horizontal ? control.rect.size.y : control.rect.size.x) / 2
    case .colorField:
      return 0.003
    case .background:
      return panelCornerRadius
    default:
      return buttonCornerRadius
    }
  }
}
