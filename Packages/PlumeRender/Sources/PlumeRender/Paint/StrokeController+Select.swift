// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// The Select tool's input (room-and-sharing plan B1.4). Like the eraser, the painting hand's pinch reports
// `ToolProbe`s and the app owns the strokes; the Select tool also reports the tip's canvas pose (for the one-hand
// grab), the other hand's pinch point while it pinches too (two-hand scale), and an `.ended` probe when the pinch lets
// go, which is when the app commits the move. What a probe means (add to the selection, grab, clear) is decided by
// the app's `SelectionController`, which knows the selection.

import Foundation
import PlumeInput
import PlumeMath
import simd

/// Render-thread state of a Select pinch.
struct SelectProbeState {
  /// The other hand's pinch (the second hand of a two-hand scale).
  var offPinch = HysteresisDetector(config: .pinch, lowerEngages: true)
  /// The last probe sent, so `.ended` can repeat where the pinch was.
  var last: ToolProbe?
}

extension StrokeController {
  /// Sends a Select probe for the tip pose `tip` (world). `offHand` is the hand that is not painting.
  func reportSelect(_ tip: TrTransform, phase: ToolProbe.Phase, offHand: HandPose?, settings s: PaintSettings,
                    ctx: LiveFrameContext) {
    let m = ctx.worldFromTbRoom
    let metresPerUnit = max(simd_length(SIMD3(m.columns.0.x, m.columns.0.y, m.columns.0.z)), 1e-6)
    let pose = Self.canvasPose(tip, ctx: ctx)
    var secondary: SIMD3<Float>?
    let offDown = selectProbe.offPinch.update(value: offHand?.isTracked == true ? offHand?.pinchDistance : nil, time: ctx.time)
    if offDown.isDown, let hand = offHand, let t = hand[.thumbTip], let i = hand[.indexTip] {
      let w = (t + i) * 0.5
      let c = ctx.tbRoomFromWorld * SIMD4(w, 1)
      secondary = SIMD3(c.x, c.y, c.z)
    }
    let probe = ToolProbe(tool: .select, center: pose.translation, radius: Self.toolRadius(s) / metresPerUnit,
                          began: phase == .began, phase: phase, pose: pose, secondary: secondary)
    if phase == .began { selectProbe.offPinch.reset() }
    selectProbe.last = probe
    onToolProbe?(probe)
  }

  /// The Select pinch let go (or was taken away): the app commits what the grab did.
  func reportSelectEnded() {
    guard var p = selectProbe.last else { return }
    selectProbe.last = nil
    p.phase = .ended
    p.began = false
    p.secondary = nil
    onToolProbe?(p)
  }
}
