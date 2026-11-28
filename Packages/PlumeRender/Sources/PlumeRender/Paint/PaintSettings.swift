// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.

import Foundation
import PlumeInput
import PlumeMath
import PlumeUI
import simd

/// What the user has chosen to paint with. Written from the main actor, read on the render thread.
public struct PaintSettings: Sendable, Equatable {
  /// Brush GUID (BrushKit catalog).
  public var brush: UUID
  /// Gamma-space RGBA, 0...1 (Unity `Color`; stored raw in .tilt files).
  public var color: SIMD4<Float>
  /// Pointer-space brush size (1 unit = 10 cm at brush scale 1).
  public var size: Float
  /// The hand that paints. The other hand is reserved for the palette and world grab.
  public var dominant: Chirality = .right
  public var paintingEnabled = true
  /// Thumb-index distance (metres) that starts / ends a pinch. Defaults to the shared pinch
  /// config (`HysteresisConfig.pinch`, the single source of truth); setting one of these
  /// overrides only that threshold for the session. Tune on the headset (spike SPK-01); the
  /// tuning procedure is in the doc comment of `HysteresisConfig.pinch`.
  public var pinchEngage: Float = HysteresisConfig.pinch.engage
  public var pinchRelease: Float = HysteresisConfig.pinch.release
  /// Pitch of the brush against the hand tip frame, degrees. 25 is Tilt Brush's
  /// `m_DefaultPointerAngle` (PointerManager.cs:84); for bare hands it is a starting point that
  /// SPK-01 corrects (`pointerAngleHands`). The 180 degree yaw flip is not a setting.
  public var pointerAngleDegrees: Float = PointerSynthesis.defaultAngleDegrees
  /// Seconds of pose history prepended to a stroke, before the moment the pinch engaged
  /// (clamped to `HandBrushEstimator.historyDuration`, 0.12 s). 0 for the custom pinch detector,
  /// which engages before the fingertips touch; about 0.033 if the system pinch (reported 1 to 3
  /// frames after the touch) becomes the trigger. It cannot remove a hook caused by the fingers
  /// closing: it only recovers motion between the touch and the detection.
  public var preRollSeconds: Double = 0
  public var pressureSource: PressureSource = .constant
  /// Ink taper (`StrokeTaper`): strokes ease in over the first centimetres of hand travel and flick out at the end.
  /// `.off` (constant width, as Tilt Brush) here so tests and the offscreen painter are unchanged; the app turns
  /// `.soft` on from the Studio "Taper stroke ends" setting.
  public var taper: StrokeTaper = .off
  /// What starts a stroke (`PinchArbiter`). `.handTracking`, the default here, starts it on the hand pinch alone, as
  /// tests and the offscreen painter expect. The app sets `.systemConfirmed`: the system must report the pinch to the
  /// canvas too, which is what keeps a pinch on a window or system control from painting.
  public var paintTrigger: PinchArbiter.Trigger = .handTracking
  /// What a pinch does: `.paint` draws, `.erase` deletes the strokes the tip touches, `.dropper` takes the colour of
  /// the stroke it touches (both report a `ToolProbe`; the app owns the strokes).
  public var tool: ToolKind = .paint
  /// Straight edge (Tilt Brush `StraightEdgeTool`): while the pinch is held the stroke is a straight line from where
  /// it began to the tip, committed on release.
  public var straightEdge = false
  /// Mirror (Tilt Brush single-plane symmetry): every stroke is also drawn reflected across the mirror widget.
  public var mirror = false
  /// Bump to put the mirror widget in front of the user again (it is placed there the first time mirror turns on).
  public var mirrorPlacement = 0
  /// Surface (feature 3): a stroke started within reach of a real surface (table, floor, wall, room mesh) is drawn
  /// onto it, lifted 2 mm, with the brush lying flat (StrokeController+Surface.swift).
  public var surfacePaint = false

  public init(brush: UUID, color: SIMD4<Float>, size: Float) {
    self.brush = brush
    self.color = color
    self.size = size
  }
}

/// Where a bare hand's stroke pressure comes from (input-ui-tools-spec 2.4). Tilt Brush uses the
/// trigger ratio; a hand has no trigger, so the default is a constant 1.
public enum PressureSource: Sendable, Equatable {
  /// Pressure 1 for the whole stroke.
  case constant
  /// Fast strokes thin, like ink: `HandPressure.speedPressure` of the smoothed tip speed.
  case speed
}

/// A tool tip touching the painting: the eraser (every frame it moves while pinched) or the dropper (once, when the
/// pinch starts). Canvas space, like the strokes' control points.
public struct ToolProbe: Sendable, Equatable {
  public var tool: ToolKind
  public var center: SIMD3<Float>
  /// Probe radius in canvas units.
  public var radius: Float
  /// The first probe of this pinch.
  public var began: Bool
  /// Where in the pinch this probe is: the eraser and dropper report `.began` and `.moved`; the Select tool also
  /// reports `.ended` when the pinch lets go (it commits a move then).
  public enum Phase: Sendable, Equatable { case began, moved, ended }
  public var phase: Phase
  /// The tip's pose in canvas space (translation in canvas units, a proper rotation; `StrokeController.canvasPose`).
  /// The Select tool's grab follows it.
  public var pose: TrTransform
  /// The other hand's pinch point in canvas space while it pinches too (Select: two-hand scale), else nil.
  public var secondary: SIMD3<Float>?

  public init(tool: ToolKind, center: SIMD3<Float>, radius: Float, began: Bool, phase: Phase? = nil,
              pose: TrTransform? = nil, secondary: SIMD3<Float>? = nil) {
    self.tool = tool
    self.center = center
    self.radius = radius
    self.began = began
    self.phase = phase ?? (began ? .began : .moved)
    self.pose = pose ?? .T(center)
    self.secondary = secondary
  }
}

/// Thread-safe holder for `PaintSettings`.
public final class PaintSettingsBox: @unchecked Sendable {
  private let lock = NSLock()
  private var _value: PaintSettings

  public init(_ value: PaintSettings) { _value = value }

  public var value: PaintSettings {
    get { lock.lock(); defer { lock.unlock() }; return _value }
    set { lock.lock(); _value = newValue; lock.unlock() }
  }
}

/// Live status for the UI (updated every frame on the render thread, read from anywhere).
public struct PaintStatus: Sendable, Equatable {
  public var leftTracked = false
  public var rightTracked = false
  public var pinching = false
  public var drawingVertices = 0
  public var strokesCommitted = 0
  /// Pinch refused because the hand was not raised in front of the body.
  public var pinchSuppressed = false
  /// A tracked stylus is the brush this frame (not the fingertip).
  public var stylus = false
  /// Both fists hold the painting (zoom and move); painting is off while they do.
  public var grabbing = false
  /// A preview line (the brush drawn as a trail behind the idle pointer) exists this frame.
  public var previewActive = false
  /// Vertices in the preview line this frame (0 while the trail is too short to draw, for
  /// example a hand at rest).
  public var previewVertices = 0
  /// Diameter of the size ring this frame, world metres (0 while no hand is tracked).
  public var cursorDiameter: Float = 0
  /// What the pinch arbiter decided for the dominant hand's current pinch, and the running tallies.
  public var pinchVerdict: PinchArbiter.Verdict = .idle
  public var uiCounters = PinchArbiter.Counters()
  /// The mirror widget is being dragged by the painting hand.
  public var draggingMirror = false
  public init() {}
}
