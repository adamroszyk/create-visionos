// Copyright 2026 100visionapps. Portions derived from Tilt Brush, Copyright 2020 Google LLC.
// Licensed under the Apache License, Version 2.0. See LICENSE and NOTICE.
//
// Brush size model. Port of the size state in Assets/Scripts/PointerScript.cs:
//   _FromRadius / _ToRadius / BrushSize01 / BrushSizeAbsolute  (:108-156)  square-root lerp over the range
//   m_LastUsedBrushSize_CS, MarkBrushSizeUsed                   (:265-267)  size remembered in canvas units
//   SetBrush                                                    (:631-650)  carry the size over, clamped
//   Awake                                                       (:201-203)  size 1, range (1, 2) until a brush is set
// `DevOptions.BrushLerp` defaults to `SqrtRadius` (DevOptions.cs:61); the other lerps are development
// experiments and are not ported.

import PlumeMath

/// The user-facing size value, `BrushSize01`: a square-root lerp between the brush's size range.
///
/// `size = lerp(sqrt(min), sqrt(max), t)^2` and `t = invLerp(sqrt(min), sqrt(max), sqrt(size))`. Sizes are
/// pointer-space (room) units, 1 unit = 10 cm, and are the stroke diameter.
public enum BrushSize01 {
  /// `BrushSize01` getter. `Mathf.InverseLerp` clamps, so the result is in [0, 1]; a degenerate range gives 0.
  public static func value(forSize size: Float, range: SIMD2<Float>) -> Float {
    Mathf.inverseLerp(range.x.squareRoot(), range.y.squareRoot(), size.squareRoot())
  }

  /// `BrushSize01` setter before the absolute clamp: `t` is clamped to [0, 1] first. The result can differ from
  /// the range ends by one ULP; `clamp(_:to:)` is the `BrushSizeAbsolute` setter.
  public static func size(forValue t: Float, range: SIMD2<Float>) -> Float {
    let s = Mathf.lerp(range.x.squareRoot(), range.y.squareRoot(), Mathf.clamp01(t))
    return s * s
  }

  /// `BrushSizeAbsolute` setter: clamps to the brush's range.
  public static func clamp(_ size: Float, to range: SIMD2<Float>) -> Float {
    Mathf.clamp(size, range.x, range.y)
  }
}

/// What one `PointerScript` remembers about brush size: the current absolute size, the active brush's range
/// and the last used size in canvas units, so a brush change keeps the width the user was painting with.
public struct BrushSizeState: Sendable, Equatable {
  /// `m_BrushSizeRange` of the active brush.
  public private(set) var range: SIMD2<Float>
  /// `BrushSizeAbsolute` (`m_CurrentBrushSize`), pointer-space units. Always inside `range` after a setter.
  public private(set) var sizeAbsolute: Float
  /// `m_LastUsedBrushSize_CS`: nil until a brush is set or a size is marked used.
  public private(set) var lastUsedCanvasSize: Float?

  /// The `Awake` state: size 1, range (1, 2), nothing remembered. Call `setBrush` before use.
  public init() {
    range = SIMD2(1, 2)
    sizeAbsolute = 1
    lastUsedCanvasSize = nil
  }

  /// A state for `range` at `size01` that is also remembered as the last used size.
  public init(range: SIMD2<Float>, size01: Float = 0.5, canvasScale: Float = 1) {
    self.init()
    setBrush(range: range, canvasScale: canvasScale)
    self.size01 = size01
    markUsed(canvasScale: canvasScale)
  }

  /// `BrushSize01` (get is in [0, 1]; set clamps to [0, 1] and then to the range).
  public var size01: Float {
    get { BrushSize01.value(forSize: sizeAbsolute, range: range) }
    set { sizeAbsolute = BrushSize01.clamp(BrushSize01.size(forValue: newValue, range: range), to: range) }
  }

  /// `BrushSizeAbsolute` setter.
  public mutating func setSizeAbsolute(_ size: Float) {
    sizeAbsolute = BrushSize01.clamp(size, to: range)
  }

  /// `MarkBrushSizeUsed`: remembers the current size in canvas units (`absolute / canvasScale`).
  public mutating func markUsed(canvasScale: Float = 1) {
    lastUsedCanvasSize = (1 / canvasScale) * sizeAbsolute
  }

  /// `SetBrush` for a different brush: take the new range, re-apply the remembered canvas size clamped to it
  /// (first time: size01 0.5), then remember what resulted, so a size clamped by a narrow range is what comes
  /// back with the next brush. The caller skips this when the brush did not change (`rBrush != m_CurrentBrush`).
  public mutating func setBrush(range newRange: SIMD2<Float>, canvasScale: Float = 1) {
    range = newRange
    if let remembered = lastUsedCanvasSize {
      setSizeAbsolute(canvasScale * remembered)
    } else {
      size01 = 0.5
    }
    markUsed(canvasScale: canvasScale)
  }

  /// `OnActiveCanvasPoseChanged`: the canvas was scaled, so the same canvas-space size is a different room size.
  public mutating func canvasScaleChanged(to canvasScale: Float) {
    if let remembered = lastUsedCanvasSize { setSizeAbsolute(canvasScale * remembered) }
  }

  /// `AdjustAllPointersBrushSize01` followed by `MarkAllBrushSizeUsed` (FreePaintTool.cs:111-112), used by the
  /// size gesture and the slider: moves the normalised size and remembers it.
  public mutating func adjustSize01(by delta: Float, canvasScale: Float = 1) {
    size01 = size01 + delta
    markUsed(canvasScale: canvasScale)
  }

  /// `SetAllPointersBrushSize01(t)` followed by `MarkAllBrushSizeUsed`: the slider and `OnBrushSetToDefault`.
  public mutating func setSize01AndMarkUsed(_ t: Float, canvasScale: Float = 1) {
    size01 = t
    markUsed(canvasScale: canvasScale)
  }

  /// `ExplicitlySetAllPointersBrushSize` followed by `MarkAllBrushSizeUsed` (DropperTool.cs:178-180).
  public mutating func setSizeAbsoluteAndMarkUsed(_ size: Float, canvasScale: Float = 1) {
    setSizeAbsolute(size)
    markUsed(canvasScale: canvasScale)
  }
}
