// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// Pinch-to-paint (input-ui-tools-spec section 3, "stroke lifecycle", first cut). Runs on the
// render thread once per frame: reads the hands at the frame's anchor time, runs the pinch
// detector, drives a Tilt Brush brush (StrokeKit) in canvas space and hands the engine the live
// geometry. A finished stroke is returned as a commit and reported with the control points a
// .tilt file stores, so it can be undone and saved.
//
// Spaces (ADR 0003): hands arrive in visionOS world space (RH, metres). The brush works in
// canvas space (Unity LH, decimetres), reached through `tbRoomFromWorld`. A pose's rotation is
// converted to the directions of its right, up and forward axes in canvas axes, which is a proper
// rotation: the tip frame (-Z forward, +Y back of the hand in world space) becomes a
// Unity frame with +Z forward and +Y back of the hand. Tilt Brush's pointer angle and 180 degree
// yaw are applied *after* that, in canvas space (`PointerSynthesis`), because they are Unity
// Euler rotations. The pointer scale is the brush scale: 1 / (placement scale), so a stroke's
// size in the room is exactly its brush size.
//
// Control points follow PointerScript.SetControlPoint (PointerScript.cs:472-475,680-700): the
// head point is stored on every fed pose and overwritten until the brush spawns geometry for it
// (the point then becomes a keeper and the next pose appends). A saved stroke therefore
// regenerates to exactly the geometry drawn, including the last partial segment. Timestamps are
// absolute sketch time in milliseconds from the controller's sketch clock.
//
// Brush feedback (BRG-07, BRG-09): while the hand is tracked the controller draws a size ring
// (`CursorMesh`) at the tip, and while it is also idle (not pinching, painting allowed, hand raised)
// a preview line (`PreviewLine`): the selected brush, drawn in preview mode as a short trail behind
// the tip with the brush's own material. The preview never records control points or commits.

import Foundation
import simd
import BrushKit
import PlumeInput
import PlumeMath
import PlumeUI
import StrokeKit
import TiltFormat

private let log = PlumeLogger("paint")

/// A stroke ready for the model (undo stack, save).
public struct StrokeCommit: @unchecked Sendable {
  /// Render key: pass to `RenderCommand.setStrokesVisible` for undo/redo.
  public var key: UInt64
  public var record: StrokeRecord
  public var brushGuid: UUID
  /// True for the second and later pieces of one pinch that was split at the vertex limit.
  /// The undo stack should merge them into the first piece's step. It is deliberately not the
  /// file flag `.isGroupContinue`: Tilt Brush never sets that for a vertex-limit continuation
  /// (`PointerManager.FinalizeLine` ignores its `isContinue` argument), and the flag requires
  /// an identical head timestamp, which a later piece cannot have.
  public var continuesPreviousStroke = false

  public init(key: UInt64, record: StrokeRecord, brushGuid: UUID, continuesPreviousStroke: Bool = false) {
    self.key = key
    self.record = record
    self.brushGuid = brushGuid
    self.continuesPreviousStroke = continuesPreviousStroke
  }
}

public final class StrokeController: LiveStrokeSource, @unchecked Sendable {
  private let catalog: BrushCatalog
  private let hands: HandSource
  private let settings: PaintSettingsBox
  /// A spatial stylus (Logitech Muse). While one is tracked it is the brush instead of the fingertip: its press starts
  /// a stroke and its force is the pressure (`StylusSource`). nil: hands only.
  public var stylus: StylusSource?
  /// Called on the render thread when a stroke ends.
  public var onStrokeCommitted: (@Sendable (StrokeCommit) -> Void)?
  /// Plays the soft tap of the brush touching down and lifting off, from where the tip is. nil is silent.
  public var sound: SoundEngine?
  /// Real horizontal surfaces (world space) Castle strokes land on; nil or empty without plane detection.
  public var surfaces: (@Sendable () -> [SupportSurface])?
  /// The real room (planes and mesh, world space) Surface paint lands on (StrokeController+Surface.swift); nil: none.
  public var room: (@Sendable () -> RoomGeometry)?
  /// The surface the current Surface-paint stroke is on, and its normal there (nil: the stroke is free).
  var surfaceProjection = SurfaceProjection()
  var surfaceNormalWorld: Vec3?
  /// The height the Castle stroke being drawn is held at (world y), and whether that is a real surface.
  private var castleGround: (grounding: CastlePiece.Grounding, y: Float, landed: Bool)?
  /// The world height the hand started a level Castle stroke at: how far it rises from there is kept in the points
  /// (lifted above the ground), and the piece grows taller there (CastleBrush, `KitPieceSpec.respondsToLift`).
  private var castleStartY: Float = 0
  /// How many elements of the Castle stroke being drawn have already sounded.
  private var castleBeatsHeard = 0
  /// The seed the next stroke gets, chosen ahead so the Castle ghost shows the roofs and flags the piece will have.
  private var nextSeed = Int32.random(in: .min ... .max)
  private var lastCastleCue: Double = -.infinity
  /// Where the tip was the last time it fed a stroke (world metres): where the stroke's end is heard from.
  private var lastTipWorld: Vec3?

  // Render-thread state.
  private var estimator = HandBrushEstimator()
  /// Two fists hold the painting: move, turn and scale it (and so zoom). Takes the hands from painting while it lasts.
  private var grab = TwoFistGrab()
  /// The Scale tool: pinching hands hold the painting (both: scale, carry and turn it; one: carry it).
  private var scaleGrab = PinchWorldGrab()
  private var estimatorHand: Chirality?
  private var pinch = HysteresisDetector(config: .pinch, lowerEngages: true)
  /// The stylus press, whether this frame's brush is the stylus, and the pressure it gives (nil while the hand paints).
  private var stylusPress = HysteresisDetector(config: .stylusPress, lowerEngages: false)
  private var usingStylus = false
  private var stylusPressure: Float?
  private var suppressedUntilRelease = false
  /// A stroke whose start waits for the system to confirm the pinch (`PinchArbiter` verdict `pending`).
  private var pendingStart = false
  private var arbiter = PinchArbiter()
  /// Pinches the main actor saw (layer spatial events, the Studio window): the evidence for "UI pinches never paint".
  public let uiSignals = UISignalInbox()
  /// The hand palette. It runs first each frame so a pinch that confirms one of its controls is claimed before
  /// it can start a stroke.
  public var handUI: HandUILayer?
  /// Reference images: placed, held and scaled by hand (ReferenceImageGrab.swift). nil: no images.
  public var referenceGrab: ReferenceImageGrab?
  private var active: ActiveStroke?
  /// The mirrored copy of `active` while the mirror is on (Tilt Brush's second pointer, `SymmetryMode.SinglePlane`).
  private var twin: ActiveStroke?
  /// The mirror widget (canvas space) once placed, the placement request it answers, and a drag of it in progress
  /// (world-space start poses of the tip and the widget).
  private var mirrorPlane: SymmetryPlane?
  private var mirrorPlacedGeneration = Int.min
  private var mirrorDrag: (tip: TrTransform, center: Vec3, normal: Vec3, up: Vec3)?
  /// Straight edge: where the held pinch began (tip pose, world, and frame time). The line is rebuilt from here to the
  /// tip every frame.
  private var straightAnchor: (pose: TrTransform, time: Double)?
  /// An eraser or dropper pinch in progress, and where its last probe was (world).
  private var toolHeld: ToolKind?
  private var lastProbeAt: Vec3?
  /// A Select pinch in progress (StrokeController+Select.swift).
  var selectProbe = SelectProbeState()
  /// Called on the render thread when the eraser or dropper touches the painting.
  public var onToolProbe: (@Sendable (ToolProbe) -> Void)?
  private var nextKey: UInt64 = 1
  private var committed = 0
  private var speedPressure = SpeedPressureTracker()
  private var pressureNow: Float = 1
  /// `pressureNow` before the ink taper (what the pressure source said); the taper is re-applied from it at the end.
  private var basePressureNow: Float = 1
  private var frameTime: Double = 0
  /// Frame time at which the last stroke (not a continuation) ended: pre-roll never reaches
  /// back before it, so a quick second pinch does not drag the end of the first stroke in.
  private var lastStrokeEnd: Double = -.infinity

  // Preview line state (render thread). `previewAllowed` mirrors PointerScript.m_AllowPreviewLine;
  // a line is made only once `previewCreateAt` has passed.
  private var previewLine: PreviewLine?
  private var previewTrail: [PreviewLine.Point] = []
  private var previewAllowed = false
  private var previewCreateAt: Double = -.infinity
  /// A brush whose family has no preview port: the ring is all it gets (and no retry per frame).
  private var previewUnsupported: UUID?

  // Sketch clock. `clockOrigin` is the frame time that is sketch time 0; only the render thread
  // touches it. A request from another thread waits in `pendingOffsetMs` and is applied at the
  // start of the next frame in which no stroke is active.
  private var clockOrigin: Double?
  /// Sketch time (seconds) of the pose being fed: what the brush's `sketchTime` closure returns.
  private var feedSeconds: Double = 0
  private let clockLock = NSLock()
  private var pendingOffsetMs: UInt32?
  private var publishedSketchMs: UInt32 = 0

  private let statusLock = NSLock()
  private var _status = PaintStatus()
  public var status: PaintStatus { statusLock.lock(); defer { statusLock.unlock() }; return _status }

  private final class ActiveStroke {
    let brush: BaseBrush
    let desc: BrushDescriptor
    let family: VertexFamily
    let color: SIMD4<Float>
    let size: Float
    let scale: Float
    let seed: Int32
    let continuation: Bool
    var controlPoints: [ControlPoint] = []
    /// The pressure each control point had before the ink taper, in step with `controlPoints`.
    var basePressures: [Float] = []
    /// Ink taper this stroke was started with, and the hand travel so far (m) that drives its start ramp.
    let taper: StrokeTaper
    var travel: Float = 0
    var lastTip: Vec3?
    private var lastControlPointIsKeeper = false
    /// The most recent pointer pose fed to the brush (the head control point).
    var lastXf: TrTransform

    init(brush: BaseBrush, desc: BrushDescriptor, family: VertexFamily, color: SIMD4<Float>, size: Float,
         scale: Float, seed: Int32, continuation: Bool, lastXf: TrTransform, taper: StrokeTaper = .off) {
      self.taper = taper
      self.brush = brush
      self.desc = desc
      self.family = family
      self.color = color
      self.size = size
      self.scale = scale
      self.seed = seed
      self.continuation = continuation
      self.lastXf = lastXf
    }

    /// PointerScript.SetControlPoint: append when the previous point is a keeper (or there is none),
    /// otherwise overwrite it. `isKeeper` is "the brush generated permanent geometry for this pose".
    func setControlPoint(_ xf: TrTransform, pressure: Float, basePressure: Float, timestampMs: UInt32, isKeeper: Bool) {
      let cp = ControlPoint(position: xf.translation, orientation: xf.rotation, pressure: pressure,
                            timestampMs: timestampMs)
      if controlPoints.isEmpty || lastControlPointIsKeeper {
        controlPoints.append(cp)
        basePressures.append(basePressure)
      } else {
        controlPoints[controlPoints.count - 1] = cp
        basePressures[basePressures.count - 1] = basePressure
      }
      lastControlPointIsKeeper = isKeeper
      lastXf = xf
    }
  }

  /// - Parameter firstKey: render key of the first stroke this controller commits. A controller is
  ///   created each time the immersive space opens while the document (and the engine's batches)
  ///   outlive it, so the host passes a session-wide counter to keep painted keys unique. Painted
  ///   keys live below 2^40 (the engine's anonymous loaded range starts there).
  public init(catalog: BrushCatalog, hands: HandSource, settings: PaintSettingsBox, firstKey: UInt64 = 1) {
    self.catalog = catalog
    self.hands = hands
    self.settings = settings
    self.nextKey = max(firstKey, 1)
    // A stroke can start up to `PinchArbiter.Config.confirmTimeout` after the hand pinch began; it begins from the
    // pose history of that window, so nothing is lost.
    estimator.historyDuration = 0.35
  }

  // MARK: Sketch clock

  /// Starts the sketch clock over: the next frame is sketch time 0 (a new canvas). Safe from any
  /// thread. Takes effect at the next frame without an active stroke.
  public func resetSketchClock() { setSketchClock(offsetMs: 0) }

  /// Sets the sketch time of the next frame to `offsetMs` and lets it run on from there, like
  /// Tilt Brush restoring `App.CurrentSketchTime` to the last stroke's timestamp on load. Use
  /// the largest timestamp in a loaded sketch (plus 1) so strokes painted over it sort after it.
  /// Safe from any thread. Takes effect at the next frame without an active stroke.
  public func setSketchClock(offsetMs: UInt32) {
    clockLock.lock()
    pendingOffsetMs = offsetMs
    clockLock.unlock()
  }

  /// Sketch time in milliseconds as of the latest frame (what a stroke begun now would store).
  public var sketchTimeMs: UInt32 {
    clockLock.lock(); defer { clockLock.unlock() }
    return publishedSketchMs
  }

  private func syncClock(_ time: Double) {
    clockLock.lock()
    if active == nil, let off = pendingOffsetMs {
      clockOrigin = time - Double(off) / 1000
      pendingOffsetMs = nil
    }
    if clockOrigin == nil { clockOrigin = time }
    publishedSketchMs = Self.milliseconds(time - clockOrigin!)
    clockLock.unlock()
  }

  /// `(uint)(CurrentSketchTime * 1000)`: truncating, never negative.
  private static func milliseconds(_ seconds: Double) -> UInt32 {
    let ms = seconds * 1000
    return ms <= 0 ? 0 : UInt32(min(ms, Double(UInt32.max)))
  }

  private func timestampMs(at time: Double) -> UInt32 { Self.milliseconds(time - (clockOrigin ?? time)) }

  // MARK: LiveStrokeSource

  public func updateLiveStrokes(_ ctx: LiveFrameContext) -> LiveFrameOutput {
    var out = LiveFrameOutput()
    var s = settings.value
    var status = PaintStatus()
    let poses = hands.poses(at: ctx.time)
    // A tracked stylus is the brush; the fingertip takes over again when it is put down or lost. Tilt Brush zeroes the
    // pointer angle for the Logitech pen (InputManager.cs:884-888): the tip already points where the stroke goes.
    let pen = stylus?.sample(at: ctx.time).flatMap { $0.isTracked ? $0 : nil }
    if pen != nil { s.pointerAngleDegrees = 0 }
    status.leftTracked = poses.left?.isTracked == true
    status.rightTracked = poses.right?.isTracked == true
    status.strokesCommitted = committed
    let hand = s.dominant == .right ? poses.right : poses.left
    frameTime = ctx.time
    syncClock(ctx.time)

    defer {
      statusLock.lock(); _status = status; statusLock.unlock()
    }

    guard ctx.placed else {
      endActive(&out)
      endPreview()
      return out
    }
    // Two fists hold the painting: no painting, palette or cursor while they do (the engine applies the move).
    // (Not while a stylus is held: the hand around the pen reads as a fist.)
    let grabDelta = grab.update(left: pen == nil ? poses.left : nil, right: pen == nil ? poses.right : nil, time: ctx.time)
    if grab.isGrabbing {
      endActive(&out)
      endPreview()
      pendingStart = false
      toolHeld = nil
      mirrorDrag = nil
      pinch.reset()
      arbiter.reset()
      out.grabbing = true
      out.worldGrabDelta = grabDelta
      status.grabbing = true
      // The bar between the fists (Tilt Brush draws one between the controllers while both grips hold the world).
      var g = GizmoMesh()
      if let l = poses.left?.palmCenter, let r = poses.right?.palmCenter { Self.drawGrabBar(&g, l, r) }
      if s.mirror, let plane = mirrorPlane { drawMirror(&g, plane, ctx: ctx, highlighted: false) }
      if let mesh = g.liveMesh(canvasFromWorld: ctx.tbRoomFromWorld) { out.meshes.append(mesh) }
      return out
    }
    if estimatorHand != s.dominant {
      estimator.reset()
      pinch.reset()
      arbiter.reset()
      pendingStart = false
      estimatorHand = s.dominant
      toolHeld = nil
      mirrorDrag = nil
      endActive(&out)
      endPreview()
    }
    if (pen != nil) != usingStylus {
      usingStylus = pen != nil
      log.info(usingStylus ? "stylus tracked: it is the brush" : "stylus gone: the hand is the brush again")
      estimator.reset()
      pinch.reset()
      stylusPress.reset()
      arbiter.reset()
      pendingStart = false
      suppressedUntilRelease = false
      toolHeld = nil
      mirrorDrag = nil
      endActive(&out)
      endPreview()
    }
    status.stylus = usingStylus
    var pinchConfig = HysteresisConfig.pinch
    pinchConfig.engage = s.pinchEngage
    pinchConfig.release = s.pinchRelease
    pinch.config = pinchConfig

    var tip: TrTransform?
    if let hand, hand.isTracked, pen == nil { tip = estimator.update(hand, time: ctx.time) }
    let handPhase = pinch.update(value: hand?.isTracked == true ? hand?.pinchDistance : nil, time: ctx.time)
    // What paints: the stylus press while there is a stylus, else the pinch.
    var phase = handPhase
    stylusPressure = nil
    if let pen {
      tip = pen.tip
      phase = stylusPress.update(value: pen.press, time: ctx.time)
      stylusPressure = StylusSample.pressure(forPress: pen.press)
    }
    status.pinching = phase.isDown

    // UI first: the palette sees the hands and this frame's pinch events, and says whether the pinch is its own.
    var signals = uiSignals.drain(at: ctx.time)
    var claimed = false
    var uiScene: PaletteScene?
    if let handUI {
      let head = ctx.headPose.map {
        HeadPose(position: Vec3($0.columns.3.x, $0.columns.3.y, $0.columns.3.z),
                 forward: -Vec3($0.columns.2.x, $0.columns.2.y, $0.columns.2.z))
      }
      // With a stylus the pen operates the palette like a fingertip (Tilt Brush's wand panel): its tip hovers and
      // pokes, its press clicks. The palette rides the hand that is not holding the pen.
      let operating = pen?.held ?? s.dominant
      let carrier = operating == .right ? poses.left : poses.right
      let pointer = pen.map { Self.penPointer($0, hand: operating) } ?? hand
      let ui = handUI.updateHandUI(PaletteFrameInput(time: ctx.time, head: head, carrier: carrier, pointer: pointer,
                                                     pinch: pen != nil ? phase : handPhase, signals: signals))
      claimed = ui.claimsPinch
      signals = ui.signals
      uiScene = ui.scene
    }
    arbiter.config.trigger = s.paintTrigger
    let before = arbiter.verdict
    let handVerdict = arbiter.update(time: ctx.time, phase: handPhase, hand: s.dominant, claimedByUI: claimed, signals: signals)
    if handVerdict != before { logVerdict(handVerdict) }
    // A stylus press is never a click on a window: it paints the moment it is pressed, unless the pen is at the
    // palette, where the press is a click.
    let verdict: PinchArbiter.Verdict = usingStylus
      ? (claimed ? .blocked(.palette) : (phase.isDown ? .paint : .idle)) : handVerdict
    status.pinchVerdict = verdict
    status.uiCounters = arbiter.counters

    // The hand-tracking trigger keeps the old "hand raised in front of you" guard: without the system's say-so it
    // is the only thing that keeps a hand resting in the lap, pinching to click a window, from painting.
    let handAllowed = usingStylus || s.paintTrigger != .handTracking || Self.isRaisedInFront(hand, head: ctx.headPose)

    // The Scale tool: pinches hold the painting instead of painting. The painting hand joins only with a pinch the
    // palette and windows did not claim; the palette hand joins with any pinch it makes.
    if s.tool == .scale, pen == nil {
      scaleGrab.config = pinchConfig
      let paintingHand = s.dominant
      let delta = scaleGrab.update(left: poses.left, right: poses.right, time: ctx.time) { side in
        side != paintingHand || (!claimed && !verdict.isBlocked)
      }
      if scaleGrab.isGrabbing {
        endActive(&out)
        endPreview()
        pendingStart = false
        toolHeld = nil
        suppressedUntilRelease = true
        out.grabbing = true
        out.worldGrabDelta = delta
        status.grabbing = true
        var g = GizmoMesh()
        let grips = [poses.left?.pinchGripPose, poses.right?.pinchGripPose]
        switch scaleGrab.hold {
        case .both:
          if let l = grips[0]?.translation, let r = grips[1]?.translation { Self.drawGrabBar(&g, l, r) }
        case .left, .right:
          if let p = grips[scaleGrab.hold == .left ? 0 : 1]?.translation {
            g.sphere(p, radius: 0.009, color: SIMD4(0.62, 0.78, 1, 1))
          }
        case .none:
          break
        }
        if let mesh = g.liveMesh(canvasFromWorld: ctx.tbRoomFromWorld) { out.meshes.append(mesh) }
        return out
      }
    } else if scaleGrab.isGrabbing || s.tool != .scale {
      scaleGrab.reset()
    }

    // The mirror widget: placed in front of you when the mirror turns on (or is asked to come back), and dragged by
    // a pinch that starts on it instead of painting.
    if s.mirror, mirrorPlane == nil || mirrorPlacedGeneration != s.mirrorPlacement { placeMirror(ctx, generation: s.mirrorPlacement) }
    if phase == .began, s.mirror, !claimed, active == nil, let tip, let plane = mirrorPlane,
       simd_distance(tip.translation, worldWidget(plane, ctx: ctx).center) < Self.mirrorGrabRadius {
      let w = worldWidget(plane, ctx: ctx)
      mirrorDrag = (tip, w.center, w.normal, w.up)
      pendingStart = false
    }
    // A pinch that starts on a reference image holds it instead of painting (ReferenceImageGrab.swift).
    let holdingImage = referenceGrab?.update(phase: phase, tip: tip, other: s.dominant == .right ? poses.left : poses.right,
                                             ctx: ctx, canClaim: !claimed && !verdict.isBlocked && active == nil && mirrorDrag == nil) ?? false
    if holdingImage {
      pendingStart = false
    } else if let drag = mirrorDrag {
      if phase.isDown, let tip {
        let dq = (tip.rotation * drag.tip.rotation.inverse).normalized
        let center = tip.translation + dq.act(drag.center - drag.tip.translation)
        mirrorPlane = canvasPlane(centerWorld: center, normalWorld: dq.act(drag.normal), upWorld: dq.act(drag.up), ctx: ctx)
      } else if !phase.isDown {
        mirrorDrag = nil
      }
      status.draggingMirror = mirrorDrag != nil
    } else {
      switch phase {
      case .began:
        pendingStart = false
        suppressedUntilRelease = false
        switch verdict {
        case .paint:
          if let tip, s.paintingEnabled, handAllowed {
            startPinchAction(samples: preRollSamples(tip: tip, settings: s, ctx: ctx, fromEngagement: false), tip: tip, settings: s, ctx: ctx)
          } else {
            suppressedUntilRelease = true
          }
        case .pending: pendingStart = true
        case .blocked, .idle: suppressedUntilRelease = true
        }
      case .active:
        if pendingStart {
          switch verdict {
          case .paint:
            pendingStart = false
            if let tip, s.paintingEnabled, handAllowed {
              // The system confirmed the pinch some frames after the fingers closed: the stroke starts where the
              // pinch did, from the pose history, so the confirmation delay costs no geometry.
              startPinchAction(samples: preRollSamples(tip: tip, settings: s, ctx: ctx, fromEngagement: true), tip: tip, settings: s, ctx: ctx)
            } else {
              suppressedUntilRelease = true
            }
          case .blocked, .idle:
            pendingStart = false
            suppressedUntilRelease = true
          case .pending:
            break
          }
        } else if let held = toolHeld {
          // The eraser keeps erasing what the tip passes through; the dropper only looked once.
          if held == .erase, !verdict.isBlocked, let tip { probe(tip, tool: held, settings: s, ctx: ctx, began: false) }
          if held == .select, !verdict.isBlocked, let tip {
            reportSelect(tip, phase: .moved, offHand: s.dominant == .right ? poses.left : poses.right, settings: s, ctx: ctx)
          }
        } else if active != nil {
          if verdict.isBlocked {
            // UI evidence arrived after the stroke began (a window pinch up to 0.3 s late): drop it, unrecorded.
            discardActive()
            suppressedUntilRelease = true
          } else if let tip {
            if !s.paintingEnabled {
              endActive(&out)
            } else if straightAnchor != nil {
              rebuildStraight(to: tip, time: ctx.time, settings: s, ctx: ctx)
            } else {
              feed(tip, time: ctx.time, settings: s, ctx: ctx)
            }
          }
        }
      case .ended, .cancelled:
        pendingStart = false
        if toolHeld == .select { reportSelectEnded() }
        toolHeld = nil
        endActive(&out)
        suppressedUntilRelease = false
      case .inactive:
        break
      }
    }
    status.pinchSuppressed = suppressedUntilRelease && phase.isDown

    // Strokes are limited to ~64k vertices: continue seamlessly in a new stroke (FR-PNT-09), at
    // the pose the finished stroke ended on, like Tilt Brush restarting at the current pointer.
    if let a = active, straightAnchor == nil,
       a.brush.shouldCurrentLineEnd() || twin?.brush.shouldCurrentLineEnd() == true {
      let last = a.lastXf
      endActive(&out, continuation: true)
      begin(last, time: ctx.time, settings: s, continuation: true)
    }

    // Live geometry: the stroke being drawn, the preview line, then the size ring.
    if active != nil {
      // One mesh per drawing brush: an ordinary brush draws everything with its own material, a composite
      // brush (Braid3, HolidayTree...) with the materials of its child brushes.
      var drawing = 0
      for a in [active, twin].compactMap({ $0 }) {
      for part in a.brush.currentParts {
        let g = part.geometry
        guard g.numVerts > 0, g.tris.count >= 3, g.verifySizes() else { continue }
        let family = part.brush.geometryConfig.vertexFamily ?? a.family
        out.meshes.append(LiveMesh(family: family, blend: BlendPreset(part.brush.blendMode), brush: part.brush.guid,
                                   vertices: VertexPacker.pack(g, as: family), indices: VertexPacker.indices(g),
                                   nestable: true))
        drawing += g.numVerts
      }
      }
      if drawing > 0 { status.drawingVertices = drawing }
    }
    let tracked = tip != nil && (usingStylus || hand?.isTracked == true)
    let idle = tracked && active == nil && !phase.isDown && s.paintingEnabled && s.tool == .paint && mirrorDrag == nil
      && (usingStylus || Self.isRaisedInFront(hand, head: ctx.headPose))
    if let tip, idle {
      updatePreview(tip: tip, settings: s, ctx: ctx, out: &out, status: &status)
    } else {
      endPreview()
    }
    if let tip, tracked {
      // The ring wears the ink colour (Tilt Brush tints the brush controller); the eraser's is red and shows its reach,
      // the dropper's is small and white.
      var color = s.paintingEnabled ? s.color : SIMD4<Float>(0.5, 0.5, 0.5, 1)
      var size = s.size
      switch s.tool {
      case .erase:
        color = SIMD4(1, 0.32, 0.30, 1)
        size = Self.toolRadius(s) * 2 / TBUnits.unitsToMeters
      case .dropper:
        color = SIMD4(1, 1, 1, 1)
        size = Self.toolRadius(s) * 2 / TBUnits.unitsToMeters
      case .select:
        color = SIMD4(0.55, 0.80, 1, 1)
        size = Self.toolRadius(s) * 2 / TBUnits.unitsToMeters
      case .scale:
        color = SIMD4(0.62, 0.78, 1, 1)
        size = 0.012 / TBUnits.unitsToMeters
      default:
        break
      }
      let facing = CursorMesh.facing(from: tip.translation, head: ctx.headPose)
      out.meshes.append(CursorMesh.ring(centerWorld: tip.translation, facing: facing, size: size, color: color,
                                        canvasFromWorld: ctx.tbRoomFromWorld))
      status.cursorDiameter = CursorMesh.diameter(forSize: size)
      // The see-through preview stays away while the hand works the palette: drawn at the fingertip, inches from the
      // eyes, it filled the view with a ghost castle whenever the hand reached for a control.
      if idle, s.tool == .paint, !claimed, !Self.handIsAtPalette(tip.translation, uiScene),
         let piece = castlePiece(s) {
        appendCastleGhost(piece, tip: tip, settings: s, ctx: ctx, out: &out)
      }
      if idle, s.tool == .paint, let landing = castleLanding(tip: tip.translation, settings: s) {
        // Where a Castle piece would stand: a ring lying on the real surface, joined to the fingertip.
        out.meshes.append(CursorMesh.ring(centerWorld: landing + Vec3(0, 0.002, 0), facing: Vec3(0, 1, 0), size: size * 1.4,
                                          color: SIMD4(color.x, color.y, color.z, 0.8), canvasFromWorld: ctx.tbRoomFromWorld))
        var g = GizmoMesh()
        g.dashed(tip.translation, landing, radius: 0.0006, dash: 0.005, gap: 0.004, color: SIMD4(1, 1, 1, 0.8))
        if let mesh = g.liveMesh(canvasFromWorld: ctx.tbRoomFromWorld) { out.meshes.append(mesh) }
      }
      if idle, s.tool == .paint {
        // Surface paint: where the stroke would land.
        appendSurfaceRing(tip: tip, settings: s, ctx: ctx, color: color, size: size, out: &out)
      }
    }

    // Guides: the mirror widget, and a dashed ray from the fingertip to the palette control it points at.
    var guides = GizmoMesh()
    if s.mirror, let plane = mirrorPlane { drawMirror(&guides, plane, ctx: ctx, highlighted: mirrorDrag != nil) }
    if active == nil, let scene = uiScene, scene.interactive, let id = scene.hover, let control = scene.layout.control(id),
       let finger = hand?[.indexTip] {
      let target = scene.pose.multiplyPoint(Vec3(control.rect.center.x, control.rect.center.y, 0.001))
      if simd_distance(finger, target) > 0.035 {
        guides.dashed(finger, target, radius: 0.0007, dash: 0.006, gap: 0.004, color: SIMD4(0.9, 0.95, 1, 1))
      }
    }
    if let mesh = guides.liveMesh(canvasFromWorld: ctx.tbRoomFromWorld) { out.meshes.append(mesh) }
    out.strokeActive = active != nil
    return out
  }

  // MARK: Preview line (PointerScript.UpdatePointer, preview branch)

  /// Feeds the preview line for an idle, tracked hand and appends its mesh. A line is created
  /// `PreviewLine.creationDelay` after the pointer became available again, and rebuilt at once
  /// when the brush, size, colour or canvas scale changes (`SetBrush`, `ResetPreviewProperties`).
  private func updatePreview(tip: TrTransform, settings s: PaintSettings, ctx: LiveFrameContext,
                             out: inout LiveFrameOutput, status: inout PaintStatus) {
    if !previewAllowed {
      // AllowPreviewLine(true): the delay timer restarts.
      previewAllowed = true
      previewCreateAt = ctx.time + PreviewLine.creationDelay
    }
    let guid = catalog.resolveForLoad(s.brush)
    guard let desc = catalog.descriptor(for: guid) else { return }
    let xf = Self.pointerPose(tip, ctx: ctx, settings: s)
    let key = PreviewLine.Key(brush: desc.guid, size: s.size, color: s.color, scale: xf.scale)

    if let line = previewLine, line.key != key {
      // The brush changed: a new line and a new trail. Size or colour: the trail carries over.
      if line.key.brush != desc.guid { previewTrail.removeAll() } else { previewTrail = line.points }
      previewLine = nil
    }
    if previewLine == nil, ctx.time >= previewCreateAt, previewUnsupported != desc.guid {
      if let line = PreviewLine(desc: desc, xf: xf, color: s.color, size: s.size, carrying: previewTrail) {
        previewLine = line
        previewTrail = []
      } else {
        previewUnsupported = desc.guid
        previewTrail = []
        log.info("no preview line for \(desc.name): geometry family not ported; ring only")
      }
    }
    guard let line = previewLine else { return }
    line.update(xf: xf, time: ctx.time, sketchSeconds: max(0, ctx.time - (clockOrigin ?? ctx.time)))
    if let preview = line.mesh() {
      out.meshes.append(preview.mesh)
      status.previewVertices = preview.vertices
    }
    status.previewActive = true
  }

  /// DisablePreviewLine + AllowPreviewLine(false): the line and its trail go, and the next one
  /// waits for the delay again.
  private func endPreview() {
    previewLine = nil
    previewTrail.removeAll()
    previewAllowed = false
  }

  // MARK: Stroke lifecycle

  /// The tip poses a stroke starts from, oldest first, the last being the current frame: the
  /// window `[engagedAt - preRollSeconds, now]` of the estimator's history, never earlier than
  /// the end of the previous stroke. With no pre-roll it is just the current pose.
  private func preRollSamples(tip: TrTransform, settings s: PaintSettings, ctx: LiveFrameContext,
                              fromEngagement: Bool)
    -> [(time: Double, pose: TrTransform)] {
    let current = [(time: ctx.time, pose: tip)]
    // A stylus press starts at once and the hand's pose history is not the pen's: no pre-roll.
    if usingStylus { return current }
    let lead = max(0, s.preRollSeconds)
    // A start that waited for the system's confirmation always reaches back to when the pinch engaged.
    guard lead > 0 || fromEngagement else { return current }
    let seconds = max(0, ctx.time - (pinch.engagedAt ?? ctx.time)) + lead
    var samples = estimator.preRollSamples(seconds: seconds, now: ctx.time).filter { $0.time > lastStrokeEnd }
    if samples.last?.time != ctx.time { samples.append(current[0]) }
    return samples
  }

  /// Starts a stroke at the first sample and feeds the rest like ordinary frames.
  private func beginStroke(samples: [(time: Double, pose: TrTransform)], settings s: PaintSettings,
                           ctx: LiveFrameContext) {
    guard var first = samples.first else { return }
    castleBeatsHeard = 0
    castleGround = groundFor(start: first.pose.translation, settings: s)
    castleStartY = first.pose.translation.y
    first.pose = grounded(first.pose, first: true)
    first.pose = surfaceBegin(first.pose, settings: s)
    speedPressure.reset()
    basePressureNow = pressure(of: first.pose, at: first.time, settings: s)
    pressureNow = basePressureNow * s.taper.startFactor(travelled: 0)
    begin(surfacePointer(Self.pointerPose(first.pose, ctx: ctx, settings: s), ctx: ctx), time: first.time, settings: s,
          continuation: false)
    active?.lastTip = first.pose.translation
    lastTipWorld = first.pose.translation
    if active != nil {
      sound?.play(SoundCue(castleGround?.landed == true ? .castleLand : .strokeBegin, at: first.pose.translation))
      if usingStylus { stylus?.tap(strength: 0.55) }
    }
    for sample in samples.dropFirst() { feed(sample.pose, time: sample.time, settings: s, ctx: ctx) }
  }

  /// `PointerManager.InitiateLine` + `PointerScript.CreateNewLine`: the brush is created at the
  /// pointer pose and control point 0 is stored as a keeper. As upstream's interactive path, cp0
  /// is not fed to the brush (the brush already starts there); `StrokeGenerator.regenerate` feeds
  /// it again on load, which changes nothing because a zero move spawns nothing.
  private func begin(_ xf: TrTransform, time: Double, settings s: PaintSettings, continuation: Bool, quiet: Bool = false) {
    guard let desc = catalog.descriptor(for: catalog.resolveForLoad(s.brush)),
          let family = desc.geometryConfig.vertexFamily else { return }
    let seed = nextSeed
    guard let brush = BrushFactory.make(desc, xf: xf, color: s.color, sizePS: s.size, seed: seed, mode: .interactive) else { return }
    brush.sketchTime = { [weak self] in self?.feedSeconds ?? 0 }
    feedSeconds = max(0, time - (clockOrigin ?? time))
    let a = ActiveStroke(brush: brush, desc: desc, family: family, color: s.color, size: s.size, scale: xf.scale,
                         seed: seed, continuation: continuation, lastXf: xf, taper: s.taper)
    active = a
    if !quiet { log.info("stroke begin: \(desc.name) size=\(s.size) scale=\(xf.scale)\(continuation ? " (continuation)" : "")") }
    a.setControlPoint(xf, pressure: pressureNow, basePressure: basePressureNow, timestampMs: timestampMs(at: time), isKeeper: true)
    // Mirror: a second brush at the reflected pointer (PointerManager.UpdateSymmetryPointerTransforms).
    twin = nil
    if s.mirror, let plane = mirrorPlane {
      let txf = plane.reflectPose(xf)
      let tseed = seed &+ 1
      if let tb = BrushFactory.make(desc, xf: txf, color: s.color, sizePS: s.size, seed: tseed, mode: .interactive) {
        tb.sketchTime = { [weak self] in self?.feedSeconds ?? 0 }
        let t = ActiveStroke(brush: tb, desc: desc, family: family, color: s.color, size: s.size, scale: txf.scale,
                             seed: tseed, continuation: continuation, lastXf: txf, taper: s.taper)
        t.setControlPoint(txf, pressure: pressureNow, basePressure: basePressureNow, timestampMs: timestampMs(at: time), isKeeper: true)
        twin = t
      }
    }
  }

  private func feed(_ tipWorld: TrTransform, time: Double, settings s: PaintSettings, ctx: LiveFrameContext) {
    let tipWorld = surfaceFeed(grounded(tipWorld, first: false), settings: s)
    basePressureNow = pressure(of: tipWorld, at: time, settings: s)
    pressureNow = basePressureNow
    lastTipWorld = tipWorld.translation
    // Ink taper: the start ramps up with the hand's travel (a continuation of a split stroke starts at full width).
    if let a = active, !a.taper.isOff {
      if let last = a.lastTip { a.travel += simd_distance(last, tipWorld.translation) }
      a.lastTip = tipWorld.translation
      if !a.continuation { pressureNow *= a.taper.startFactor(travelled: a.travel) }
    }
    record(surfacePointer(Self.pointerPose(tipWorld, ctx: ctx, settings: s), ctx: ctx), time: time)
  }

  /// `PointerScript.UpdateLineFromObject`: feed the brush, then store the head control point.
  private func record(_ xf: TrTransform, time: Double) {
    guard let a = active else { return }
    feedSeconds = max(0, time - (clockOrigin ?? time))
    let spawned = a.brush.updatePositionLS(xf, pressure: pressureNow)
    a.setControlPoint(xf, pressure: pressureNow, basePressure: basePressureNow, timestampMs: timestampMs(at: time), isKeeper: spawned)
    a.brush.applyChangesToVisuals()
    if let castle = a.brush as? CastleBrush { soundCastleGrowth(castle, time: time) }
    if let craft = a.brush as? CraftBrush { soundGrowth(beats: craft.beats, material: craft.kind.sound, time: time) }
    if let t = twin, let plane = mirrorPlane {
      let txf = plane.reflectPose(xf)
      let tspawned = t.brush.updatePositionLS(txf, pressure: pressureNow)
      t.setControlPoint(txf, pressure: pressureNow, basePressure: basePressureNow, timestampMs: timestampMs(at: time), isKeeper: tspawned)
      t.brush.applyChangesToVisuals()
    }
  }

  private func pressure(of tipWorld: TrTransform, at time: Double, settings s: PaintSettings) -> Float {
    if let stylusPressure { return stylusPressure }
    switch s.pressureSource {
    case .constant: return 1
    case .speed: return speedPressure.update(position: tipWorld.translation, time: time)
    }
  }

  /// Drops the stroke being drawn without a trace: nothing is committed, recorded or reported.
  private func discardActive() {
    guard active != nil else { return }
    active = nil
    twin = nil
    straightAnchor = nil
    log.info("stroke discarded: the pinch turned out to be UI")
  }

  private func logVerdict(_ v: PinchArbiter.Verdict) {
    switch v {
    case .paint:
      if let lag = arbiter.counters.lastConfirmLag, arbiter.confirmedLate {
        log.info("pinch confirmed by the system after \(Int(lag * 1000)) ms")
      }
    case .blocked(let reason):
      log.info("pinch is UI, no stroke (\(reason.rawValue))")
    case .idle, .pending:
      break
    }
  }

  private func endActive(_ out: inout LiveFrameOutput, continuation: Bool = false) {
    guard let a = active else { twin = nil; return }
    let mirrored = twin
    active = nil
    twin = nil
    nextSeed = Int32.random(in: .min ... .max)
    if !continuation {
      lastStrokeEnd = frameTime
      straightAnchor = nil
    }
    // The mirrored stroke undoes together with the stroke it mirrors (one step, like Tilt Brush's symmetry strokes).
    guard finish(a, continuation: continuation, groupWithPrevious: a.continuation, out: &out) else { return }
    if let mirrored { _ = finish(mirrored, continuation: continuation, groupWithPrevious: true, out: &out) }
    if !continuation {
      sound?.play(SoundCue(.strokeEnd, at: lastTipWorld))
      if usingStylus { stylus?.tap(strength: 0.3) }
    }
  }

  /// Commits one finished stroke. Returns false when it was too short to keep (nothing committed).
  private func finish(_ a: ActiveStroke, continuation: Bool, groupWithPrevious: Bool, out: inout LiveFrameOutput) -> Bool {
    a.brush.applyChangesToVisuals()
    // PointerScript.ShouldDiscardCurrentLine
    if a.controlPoints.count <= 1 || a.brush.shouldDiscard() { return false }
    var controlPoints = a.controlPoints
    var parts = a.brush.finalizeParts()
    // Ink taper: now the stroke is finished its real length is known, so the whole taper is worked out again from the
    // hand's own pressure: the tail thins out, a dab gets its full width back, and the geometry is regenerated from
    // the same control points a saved sketch will reload (the regeneration test pins that the two agree).
    if let tapered = taperedControlPoints(a, endsStroke: !continuation) {
      var rec = StrokeRecord(brushIndex: 0, color: a.color, brushSize: a.size, controlPoints: tapered)
      rec.brushScale = a.scale
      rec.seed = a.seed
      if let generated = try? StrokeGenerator.regenerate(rec, brushGuid: a.desc.guid, catalog: catalog) {
        controlPoints = tapered
        parts = generated.parts
      }
    }
    // One packed piece per drawing brush (a single one except for composite brushes), all under one key.
    let key = nextKey
    var pieces: [PackedStroke] = []
    var vertexTotal = 0
    for part in parts {
      let pool = part.geometry
      let family = part.brush.geometryConfig.vertexFamily ?? a.family
      guard pool.numVerts > 0, pool.tris.count >= 3, pool.verifySizes(), let b = pool.bounds else { continue }
      pieces.append(PackedStroke(key: key, family: family, blend: BlendPreset(part.brush.blendMode),
                                 brush: part.brush.guid, cullBackfaces: false, vertices: VertexPacker.pack(pool, as: family),
                                 indices: VertexPacker.indices(pool), vertexCount: pool.numVerts,
                                 boundsMin: b.min, boundsMax: b.max))
      vertexTotal += pool.numVerts
    }
    guard !pieces.isEmpty else { return false }
    nextKey += 1
    var rec = StrokeRecord(brushIndex: 0, color: a.color, brushSize: a.size, controlPoints: controlPoints)
    rec.brushScale = a.scale
    rec.seed = a.seed
    out.commits.append(contentsOf: pieces)
    committed += 1
    log.info("stroke end: \(a.desc.name) \(controlPoints.count) control points, \(vertexTotal) vertices")
    var commit = StrokeCommit(key: key, record: rec, brushGuid: a.desc.guid)
    commit.continuesPreviousStroke = groupWithPrevious
    onStrokeCommitted?(commit)
    return true
  }

  // MARK: Tools (eraser, dropper, straight edge, mirror)

  /// The pinch just became the painting hand's: a stroke, a straight line, or a probe for the eraser or dropper.
  private func startPinchAction(samples: [(time: Double, pose: TrTransform)], tip: TrTransform, settings s: PaintSettings,
                                ctx: LiveFrameContext) {
    switch s.tool {
    case .scale:
      // The Scale tool's pinches move the painting (PinchWorldGrab), never paint.
      break
    case .erase, .dropper, .select:
      toolHeld = s.tool
      lastProbeAt = nil
      if s.tool == .select {
        reportSelect(tip, phase: .began, offHand: nil, settings: s, ctx: ctx)
      } else {
        probe(tip, tool: s.tool, settings: s, ctx: ctx, began: true)
      }
    default:
      if s.straightEdge, let first = samples.first {
        beginStroke(samples: [first], settings: s, ctx: ctx)
        guard active != nil else { return }
        straightAnchor = (grounded(first.pose, first: true), first.time)
        rebuildStraight(to: tip, time: ctx.time, settings: s, ctx: ctx)
      } else {
        beginStroke(samples: samples, settings: s, ctx: ctx)
      }
    }
  }

  /// Reach of the eraser and dropper tips (world metres): the eraser is as wide as the brush ring (at least 1.5 cm),
  /// the dropper a fixed small sphere.
  static func toolRadius(_ s: PaintSettings) -> Float {
    s.tool == .dropper ? 0.012 : max(CursorMesh.diameter(forSize: s.size) * 0.5, 0.015)
  }

  /// Tells the app where the eraser or dropper is. The eraser reports again only once the tip has moved 3 mm.
  private func probe(_ tip: TrTransform, tool: ToolKind, settings s: PaintSettings, ctx: LiveFrameContext, began: Bool) {
    let p = tip.translation
    if !began, let last = lastProbeAt, simd_distance(last, p) < 0.003 { return }
    lastProbeAt = p
    let m = ctx.worldFromTbRoom
    let metresPerUnit = max(simd_length(SIMD3(m.columns.0.x, m.columns.0.y, m.columns.0.z)), 1e-6)
    let c = ctx.tbRoomFromWorld * SIMD4(p, 1)
    onToolProbe?(ToolProbe(tool: tool, center: SIMD3(c.x, c.y, c.z), radius: Self.toolRadius(s) / metresPerUnit, began: began))
  }

  /// Straight edge: the stroke is drawn again from the anchor to the tip, as a line of poses 5 mm apart (at most 300).
  private func rebuildStraight(to tip: TrTransform, time: Double, settings s: PaintSettings, ctx: LiveFrameContext) {
    guard let anchor = straightAnchor else { return }
    active = nil
    twin = nil
    basePressureNow = pressure(of: anchor.pose, at: anchor.time, settings: s)
    pressureNow = basePressureNow * s.taper.startFactor(travelled: 0)
    begin(Self.pointerPose(anchor.pose, ctx: ctx, settings: s), time: anchor.time, settings: s, continuation: false, quiet: true)
    active?.lastTip = anchor.pose.translation
    let length = simd_distance(anchor.pose.translation, tip.translation)
    let n = min(max(Int(length / 0.005), 1), 300)
    for i in 1 ... n {
      let f = Float(i) / Float(n)
      let pose = TrTransform(translation: simd_mix(anchor.pose.translation, tip.translation, SIMD3(repeating: f)),
                             rotation: simd_slerp(anchor.pose.rotation, tip.rotation, f), scale: tip.scale)
      feed(pose, time: anchor.time + (time - anchor.time) * Double(f), settings: s, ctx: ctx)
    }
  }

  /// How close (m) the pinch must start to the widget's centre to grab it.
  static let mirrorGrabRadius: Float = 0.06

  /// Puts the mirror 45 cm in front of the user, slightly below the eyes, its plane splitting left from right.
  private func placeMirror(_ ctx: LiveFrameContext, generation: Int) {
    guard let head = ctx.headPose else { return }
    let hp = Vec3(head.columns.3.x, head.columns.3.y, head.columns.3.z)
    var fwd = -Vec3(head.columns.2.x, head.columns.2.y, head.columns.2.z)
    fwd.y = 0
    fwd = simd_length(fwd) < 1e-3 ? Vec3(0, 0, -1) : simd_normalize(fwd)
    let right = simd_normalize(simd_cross(fwd, Vec3(0, 1, 0)))
    mirrorPlane = canvasPlane(centerWorld: hp + fwd * 0.45 - Vec3(0, 0.12, 0), normalWorld: right, upWorld: Vec3(0, 1, 0), ctx: ctx)
    mirrorPlacedGeneration = generation
  }

  /// A widget pose in canvas space from its centre, plane normal and up direction in the world.
  private func canvasPlane(centerWorld c: Vec3, normalWorld n: Vec3, upWorld u: Vec3, ctx: LiveFrameContext) -> SymmetryPlane {
    let m = ctx.tbRoomFromWorld
    let linear = simd_float3x3(Vec3(m.columns.0.x, m.columns.0.y, m.columns.0.z), Vec3(m.columns.1.x, m.columns.1.y, m.columns.1.z),
                               Vec3(m.columns.2.x, m.columns.2.y, m.columns.2.z))
    let p = m * SIMD4(c, 1)
    let x = simd_normalize(linear * n)
    var y = linear * u
    y -= simd_dot(y, x) * x
    y = simd_length(y) < 1e-6 ? Vec3(0, 1, 0) : simd_normalize(y)
    let z = simd_cross(x, y)
    let q = simd_quatf(simd_float3x3(columns: (x, y, z))).normalized
    return SymmetryPlane(pose: TrTransform(translation: Vec3(p.x, p.y, p.z), rotation: q))
  }

  /// The widget in the world: centre, plane normal and up (unit vectors).
  private func worldWidget(_ plane: SymmetryPlane, ctx: LiveFrameContext) -> (center: Vec3, normal: Vec3, up: Vec3) {
    let m = ctx.worldFromTbRoom
    let linear = simd_float3x3(Vec3(m.columns.0.x, m.columns.0.y, m.columns.0.z), Vec3(m.columns.1.x, m.columns.1.y, m.columns.1.z),
                               Vec3(m.columns.2.x, m.columns.2.y, m.columns.2.z))
    let c = m * SIMD4(plane.pose.translation, 1)
    let n = simd_normalize(linear * plane.normal)
    let up = simd_normalize(linear * plane.pose.rotation.rotate(Vec3(0, 1, 0)))
    return (Vec3(c.x, c.y, c.z), n, up)
  }

  /// The mirror widget (Tilt Brush's SymmetryWidget): a square handle with long crosshair lines across its plane.
  private func drawMirror(_ g: inout GizmoMesh, _ plane: SymmetryPlane, ctx: LiveFrameContext, highlighted: Bool) {
    let w = worldWidget(plane, ctx: ctx)
    let side = simd_normalize(simd_cross(w.up, w.normal))
    let handle = highlighted ? SIMD4<Float>(0.45, 0.85, 1, 1) : SIMD4<Float>(0.95, 0.95, 0.98, 1)
    let line = SIMD4<Float>(0.62, 0.64, 0.70, 1)
    g.square(w.center, u: side, v: w.up, half: 0.03, radius: 0.0013, color: handle)
    let reach: Float = 0.6, inner: Float = 0.03
    g.tube(w.center + side * inner, w.center + side * reach, radius: 0.0006, color: line)
    g.tube(w.center - side * inner, w.center - side * reach, radius: 0.0006, color: line)
    g.tube(w.center + w.up * inner, w.center + w.up * reach, radius: 0.0006, color: line)
    g.tube(w.center - w.up * inner, w.center - w.up * reach, radius: 0.0006, color: line)
  }

  /// The bar between the fists during a world grab, with a knob at each hand and one in the middle.
  static func drawGrabBar(_ g: inout GizmoMesh, _ a: Vec3, _ b: Vec3) {
    let color = SIMD4<Float>(0.62, 0.78, 1, 1)
    g.tube(a, b, radius: 0.0022, color: color)
    g.sphere(a, radius: 0.007, color: color)
    g.sphere(b, radius: 0.007, color: color)
    g.sphere((a + b) * 0.5, radius: 0.005, color: SIMD4(1, 1, 1, 1))
  }

  // MARK: Ink taper

  /// The stroke's control points with the ink taper applied to the hand's own pressure, or nil when no taper applies
  /// (off, or a continuation piece that is neither the start nor the end of the stroke). Path length is measured in
  /// metres of hand travel: canvas units times `0.1 / brushScale` (a canvas unit is 10 cm at brush scale 1).
  private func taperedControlPoints(_ a: ActiveStroke, endsStroke: Bool) -> [ControlPoint]? {
    let start = !a.continuation
    guard !a.taper.isOff, start || endsStroke, a.basePressures.count == a.controlPoints.count else { return nil }
    // Spray and particle brushes time-stamp their geometry live; regenerating would change it (as a reload does).
    switch a.desc.geometryConfig {
    case .spray, .lifetimeSpray, .geniusParticles: return nil
    default: break
    }
    let metersPerUnit = 0.1 / max(a.scale, 1e-6)
    var distances: [Float] = [0]
    for i in 1 ..< a.controlPoints.count {
      distances.append(distances[i - 1] + simd_distance(a.controlPoints[i].position, a.controlPoints[i - 1].position) * metersPerUnit)
    }
    let duration = Double(a.controlPoints[a.controlPoints.count - 1].timestampMs &- a.controlPoints[0].timestampMs) / 1000
    let factors = a.taper.factors(forCumulativeDistances: distances, duration: duration, start: start, end: endsStroke)
    var out = a.controlPoints
    for i in out.indices { out[i].pressure = a.basePressures[i] * factors[i] }
    return out
  }

  // MARK: Geometry helpers

  /// The pen as the palette's pointer: a "hand" whose index and thumb tips are both the writing tip, so hovering,
  /// poking and point-and-press all happen at the tip.
  static func penPointer(_ pen: StylusSample, hand: Chirality) -> HandPose {
    let tip = pen.tip.translation
    return HandPose(chirality: hand, isTracked: true, joints: [.indexTip: tip, .thumbTip: tip],
                    wristOrientation: pen.tip.rotation)
  }

  /// A pinch only starts a stroke when the pinch point is in front of the body and roughly at
  /// chest height or above, so pinching with a hand resting in the lap (to click the Studio
  /// window with gaze + pinch) does not leave stray strokes. Tuned on the headset (SPK-01).
  static func isRaisedInFront(_ hand: HandPose?, head: simd_float4x4?) -> Bool {
    guard let head, let hand, let thumb = hand[.thumbTip], let index = hand[.indexTip] else { return true }
    let p = (thumb + index) * 0.5
    let hp = Vec3(head.columns.3.x, head.columns.3.y, head.columns.3.z)
    var fwd = -Vec3(head.columns.2.x, head.columns.2.y, head.columns.2.z)
    fwd.y = 0
    fwd = simd_length(fwd) < 1e-3 ? Vec3(0, 0, -1) : simd_normalize(fwd)
    let d = p - hp
    let ahead = simd_dot(Vec3(d.x, 0, d.z), fwd)
    return simd_length(d) < 0.95 && ahead > 0.10 && d.y > -0.55
  }

  /// World-space (RH, metres) rigid pose -> canvas-space pose with scale = brushScale. A tip frame
  /// with -Z forward and +Y out of the back of the hand becomes a Unity frame with +Z forward and
  /// +Y out of the back of the hand, for any canvas placement. This is the *device* frame; the
  /// brush takes `pointerPose`.
  static func canvasPose(_ world: TrTransform, ctx: LiveFrameContext) -> TrTransform {
    let m = ctx.worldFromTbRoom
    let c0 = Vec3(m.columns.0.x, m.columns.0.y, m.columns.0.z)
    let c1 = Vec3(m.columns.1.x, m.columns.1.y, m.columns.1.z)
    let c2 = Vec3(m.columns.2.x, m.columns.2.y, m.columns.2.z)
    let s = simd_length(c0)                                  // metres per canvas unit (0.1 * fit scale)
    let u = simd_float3x3(columns: (c0 / s, c1 / s, c2 / s)) // orthonormal, det -1 (includes the reflection)
    let rw = simd_float3x3(world.rotation)
    // Canvas frame = L * Rw * D with L = u^T (canvas-from-world) and D = diag(1, 1, -1) turning the
    // tip frame's -Z forward into Unity's +Z forward: the hand's right, up and forward directions
    // expressed in canvas axes, a proper rotation. It equals the conjugation u^T Rw u only when
    // u = D (an unrotated canvas); for a rotated canvas the conjugation would leave the placement
    // yaw baked into the orientation. This is Tilt Brush's canvas.AsCanvas[pointer] (the canvas
    // rotation undone, then the room frame converted) and the spec's `CanvasMapping.canvasPose`.
    let flipZ = simd_float3x3(diagonal: Vec3(1, 1, -1))
    let rc = u.transpose * rw * flipZ
    let q = simd_quatf(rc).normalized
    let p = ctx.tbRoomFromWorld * SIMD4(world.translation, 1)
    return TrTransform(translation: Vec3(p.x, p.y, p.z), rotation: q, scale: 0.1 / s)
  }

  /// The brush pose for a hand tip pose in world space: `canvasPose`, then Tilt Brush's pointer
  /// angle and 180 degree yaw in canvas space (`PointerSynthesis`). The pointer's forward axis
  /// then points back toward the user, so ribbon brushes face the viewer.
  // MARK: Castle strokes

  /// The Castle piece the settings paint with, if any.
  func castlePiece(_ s: PaintSettings) -> CastlePiece? {
    guard let d = catalog.descriptor(for: catalog.resolveForLoad(s.brush)), case .castle(let piece) = d.geometryConfig
    else { return nil }
    return piece
  }

  /// How a Castle stroke starting at `p` (world) meets the ground: on the real surface under it when there is one in
  /// reach, else (for pieces laid along the ground) level at the height it started.
  private func groundFor(start p: Vec3, settings s: PaintSettings) -> (grounding: CastlePiece.Grounding, y: Float, landed: Bool)? {
    guard let piece = castlePiece(s), piece.grounding != .free else { return nil }
    if let surface = SurfaceSnap.surface(under: p, in: surfaces?() ?? []) {
      return (piece.grounding, surface.height, true)
    }
    return piece.grounding == .level ? (.level, p.y, false) : nil
  }

  /// `tip` held at the stroke's ground: every point of a level piece, only the first of a standing one.
  private func grounded(_ tip: TrTransform, first: Bool) -> TrTransform {
    guard let g = castleGround, g.grounding == .level || first else { return tip }
    var t = tip
    // A level piece keeps the hand's rise above where the stroke started: the builder lays the piece flat and reads
    // the rise as "grow taller here". The first point is the ground itself.
    t.translation.y = g.grounding == .level && !first ? g.y + (tip.translation.y - castleStartY) : g.y
    return t
  }

  /// Where a Castle piece started at `tip` would land on a real surface (world), for the hover footprint.
  private func castleLanding(tip: Vec3, settings s: PaintSettings) -> Vec3? {
    guard let piece = castlePiece(s), piece.grounding != .free,
          let surface = SurfaceSnap.surface(under: tip, in: surfaces?() ?? []) else { return nil }
    return Vec3(tip.x, surface.height, tip.z)
  }

  /// The piece as it would be built from here, see-through, at the size it will have: what you are about to place.
  /// It stands where the stroke would (on the surface in reach, else at the tip), runs across the view, and uses the
  /// seed the stroke will get.
  private func appendCastleGhost(_ piece: CastlePiece, tip: TrTransform, settings s: PaintSettings, ctx: LiveFrameContext,
                                 out: inout LiveFrameOutput) {
    var baseWorld = tip.translation
    if piece.grounding != .free, let surface = SurfaceSnap.surface(under: baseWorld, in: surfaces?() ?? []) {
      baseWorld.y = surface.height
    }
    let m = ctx.tbRoomFromWorld
    let base4 = m * SIMD4(baseWorld, 1)
    let pointer = Self.pointerPose(tip, ctx: ctx, settings: s)
    // The same facing the stroke will get if you pinch here without moving sideways (CastleBrush.facing: the
    // pointer's forward, flattened), so the preview never turns when it lands.
    var forward = pointer.rotation.act(Vec3(0, 0, 1))
    forward.y = 0
    if simd_length(forward) < 1e-4 { forward = Vec3(0, 0, 1) }
    forward = simd_normalize(forward)
    let right = Vec3(forward.z, 0, -forward.x)
    let module = s.size * pointer.scale
    let pool = CastleGhost.geometry(for: piece, at: Vec3(base4.x, base4.y, base4.z), right: right, module: module,
                                    color: SIMD3(s.color.x, s.color.y, s.color.z), seed: nextSeed)
    guard pool.numVerts > 0 else { return }
    out.meshes.append(LiveMesh(family: .stroke, blend: .premultipliedAlpha, vertices: VertexPacker.pack(pool, as: .stroke),
                               indices: VertexPacker.indices(pool)))
  }

  /// One knock per new element of the piece, a little tune as it grows; at most one every 70 ms.
  private func soundCastleGrowth(_ castle: CastleBrush, time: Double) {
    soundGrowth(beats: castle.beats, material: castle.piece.sound, time: time)
  }

  /// The same for any growing brush (castle pieces, procedural strokes): `beats` counts its elements so far.
  private func soundGrowth(beats: Int, material: CastlePiece.Sound, time: Double) {
    guard beats > castleBeatsHeard else { return }
    castleBeatsHeard = beats
    guard time - lastCastleCue >= 0.07 else { return }
    lastCastleCue = time
    sound?.play(SoundCue(.castle(material, variant: beats), at: lastTipWorld))
  }

  /// The fingertip is over the palette, or within reach of a visible one (world metres).
  static func handIsAtPalette(_ tipWorld: Vec3, _ scene: PaletteScene?, reach: Float = 0.25) -> Bool {
    guard let scene, scene.alpha > 0.05 else { return false }
    if scene.cursor != nil || scene.hover != nil || scene.pressed != nil { return true }
    return simd_distance(tipWorld, scene.pose.translation) < reach
  }

  static func pointerPose(_ tipWorld: TrTransform, ctx: LiveFrameContext, settings s: PaintSettings) -> TrTransform {
    PointerSynthesis(pointerAngleDegrees: s.pointerAngleDegrees).pointerPose(deviceCanvas: canvasPose(tipWorld, ctx: ctx))
  }
}
