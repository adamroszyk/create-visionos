// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// Every palette number from input-ui-tools-spec section 5, in one tunable struct
// (InputTuning palette block, INP-16). Defaults are starting points; spike SPK-06 tunes
// them on device and the result is committed here. Units: meters, seconds, degrees.

import Foundation

public struct PaletteTuning: Sendable, Equatable, Codable {
  // 5.1 Anchoring
  // The panel hangs off the thumb side, forward of the wrist and above it, clear of the hand. The system draws the real
  // hand against our depth, so a panel that overlaps the hand (as the first 70 / -10 / 0 mm anchor did) flickers with its
  // outline. 100 / 80 / 70 mm clears the fingers and thumb by about 30 mm as seen from the head (PaletteClearanceTests).
  public var lateralOffset: Float = 0.100
  public var towardHeadOffset: Float = 0.040
  public var alongOffset: Float = 0.080
  /// Straight up in the world, on top of the offsets above.
  public var upOffset: Float = 0.070
  public var upBlendWorld: Float = 0.7
  public var positionMinCutoff: Float = 0.8
  public var positionBeta: Float = 2.0
  public var rotationTau: Double = 0.080
  public var deadZoneMeters: Float = 0.003
  public var deadZoneDegrees: Float = 1.5
  public var maxStepPerFrame: Float = 0.015

  // 5.2 Latch
  public var latchHoverDistance: Float = 0.030
  public var latchHoverMargin: Float = 0.010
  public var latchQuietTime: Double = 0.250
  public var latchBreakDistance: Float = 0.080
  public var latchBreakDegrees: Float = 30
  public var latchTrackingLossLimit: Double = 1.0
  public var refollowDuration: Double = 0.150
  public var refollowMaxStep: Float = 0.005
  public var crossFadeDistance: Float = 0.080

  // 5.3 Visibility
  public var showDwell: Double = 0.120
  public var hideDwell: Double = 0.250
  public var fadeDuration: Double = 0.160
  public var raisedBelowHead: Float = 0.60
  public var raisedBelowHeadHide: Float = 0.65
  public var frontAngle: Float = 55
  public var frontAngleHide: Float = 65
  public var palmUpDot: Float = 0.55
  public var palmUpDotHide: Float = 0.65
  public var facingDot: Float = 0.85
  public var facingDotHide: Float = 0.90
  /// Always-shown mode (`PaletteController.alwaysShown`): how far below the eyes the wrist may be (m) and how far from
  /// straight ahead (degrees) to show, and the looser limits that keep it up.
  public var alwaysShownBelowHead: Float = 0.58
  public var alwaysShownBelowHeadHide: Float = 0.66
  public var alwaysShownAngle: Float = 62
  public var alwaysShownAngleHide: Float = 72
  public var lossFadeAfter: Double = 0.150
  public var lossHideAfter: Double = 0.300

  // 5.5 Interaction
  public var targetSize: Float = 0.028
  public var gap: Float = 0.004
  public var fingertipRadius: Float = 0.008
  // Direct touch has no surface to feel and hand tracking is noisy by a few millimetres, so it is forgiving: a press
  // starts with the fingertip centre 6 mm short of the plane (penetration = radius - distance = 2 mm), a click ends when
  // it backs off to 14 mm (the 8 mm gap between the two is the hysteresis), and pushing straight through the panel is
  // still a press that clicks when the finger comes back; only an 8 cm push-through cancels.
  public var hoverZone: Float = 0.060
  public var hoverMargin: Float = 0.004
  public var pressPenetration: Float = 0.002
  public var releasePenetration: Float = -0.006
  public var pushThroughCancel: Float = 0.088
  public var frontRecency: Double = 0.400
  public var maxLateralPressSpeed: Float = 0.8
  public var sameControlDebounce: Double = 0.120
  public var toggleDebounce: Double = 0.250
  public var anyControlDebounce: Double = 0.060
  public var slideOffCancel: Float = 0.014
  public var trackingLossPressGrace: Double = 0.100
  public var gazeDeltaGain: Float = 1.5
  public var rayMaxDistance: Float = 3.0

  // Point-and-pinch (the dominant fingertip hovers a control, a pinch confirms it) and the poke zone.
  /// The poke zone: the dominant fingertip this close in front of the panel (and inside its bounds + margin) owns
  /// the pinch, so a pinch to confirm a control never starts a stroke (5.5 "poke zone").
  public var zoneDepth: Float = 0.09
  /// How far behind the plane the zone reaches (a fingertip pushed through the panel is still pointing at it).
  public var zoneBehind: Float = 0.06
  public var zoneMargin: Float = 0.03
  /// The zone and hover are remembered this long (s): closing the fingers moves the tip a little before the
  /// pinch is detected.
  public var zoneMemory: Double = 0.15
  /// A held pinch whose point moves further than this outside its control cancels (buttons).
  public var pinchSlideOff: Float = 0.03
  /// Horizontal travel (m) of a held pinch that turns a page or a tab ("swipe the menu"). Far enough that the hand
  /// drifting while the fingers close never turns a click into a swipe.
  public var swipeDistance: Float = 0.045
  /// A hovered control stays the target until the fingertip is this far outside it (m), so the hover cannot jump to a
  /// neighbour while the fingers close for a pinch.
  public var hoverStickiness: Float = 0.007
  /// Hold-to-repeat on Undo / Redo (4.1).
  public var repeatDelay: Double = 0.5
  public var repeatInterval: Double = 0.12
  /// A gaze ray that lands this far outside the panel still counts as looking at it.
  public var gazeMargin: Float = 0.04
  /// A gaze ray that lands this far outside a control still picks it, if it is the nearest (m). Gaze is good to about a
  /// degree, 8 mm at the palette's distance.
  public var gazeControlMargin: Float = 0.018
  /// The event reaches the app this long after the pinch (s); a gaze pinch is tested against the panel where it was a
  /// moment ago too, because the hand carrying it has moved since.
  public var gazeLatencyWindow: Double = 0.15

  public init() {}

  /// Settings > Accessibility > Larger palette targets.
  public static var largeTargets: PaletteTuning {
    var t = PaletteTuning()
    t.targetSize = 0.040
    t.gap = 0.006
    t.slideOffCancel = 0.012
    return t
  }
}
