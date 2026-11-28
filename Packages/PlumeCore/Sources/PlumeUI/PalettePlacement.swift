// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// Palette anchoring, latch and visibility (input-ui-tools-spec 5.1-5.3). Pure Swift: the
// app feeds world-space (visionOS, meters) hand and head poses every render frame; tests
// feed synthetic sequences from HandFixtures.

import Foundation
import simd
import PlumeMath
import PlumeInput

public struct HeadPose: Sendable, Equatable {
  public var position: Vec3
  /// Unit forward vector (visionOS: -Z of the device anchor).
  public var forward: Vec3
  public init(position: Vec3, forward: Vec3) {
    self.position = position
    self.forward = simd_normalize(forward)
  }
}

/// Hand-derived frame used by the palette (5.1).
public struct PaletteHandFrame: Sendable, Equatable {
  public var wrist: Vec3
  /// Wrist -> middle knuckle.
  public var along: Vec3
  /// Little knuckle -> index knuckle (toward the thumb).
  public var lateral: Vec3
  /// Out of the palm.
  public var palmNormal: Vec3

  public init?(_ hand: HandPose) {
    guard hand.isTracked, let w = hand[.wrist], let m = hand[.middleKnuckle],
          let i = hand[.indexKnuckle], let l = hand[.littleKnuckle] else { return nil }
    let a = m - w, lat = i - l
    guard simd_length_squared(a) > 1e-6, simd_length_squared(lat) > 1e-6 else { return nil }
    wrist = w
    along = simd_normalize(a)
    lateral = simd_normalize(lat)
    // Right-handed world: cross(along, lateral) points out of the palm for a left hand and
    // into it for a right hand (thumb-up, palm-sideways pose); correct by chirality.
    let n = simd_normalize(simd_cross(along, lateral))
    palmNormal = hand.chirality == .left ? n : -n
  }
}

// MARK: - Anchoring (5.1)

public struct PaletteAnchor: Sendable {
  public var tuning: PaletteTuning
  /// Mount on the ulnar side (lateral flipped) instead of the thumb side.
  public var ulnarSide = false
  private var positionFilter: OneEuroFilter<SIMD3<Float>>
  private var filteredRotation: Quat?
  private var lastTime: Double?
  public private(set) var filtered: TrTransform?
  public private(set) var displayed: TrTransform?

  public init(tuning: PaletteTuning) {
    self.tuning = tuning
    positionFilter = OneEuroFilter(OneEuroParameters(minCutoff: tuning.positionMinCutoff, beta: tuning.positionBeta))
  }

  public mutating func reset() {
    positionFilter.reset()
    filteredRotation = nil
    lastTime = nil
    filtered = nil
    displayed = nil
  }

  /// Target pose before filtering. The panel's +Z faces the head; +Y is mostly world up.
  public func targetPose(hand: PaletteHandFrame, head: HeadPose) -> TrTransform {
    let lateral = ulnarSide ? -hand.lateral : hand.lateral
    let toHead = simd_normalize(head.position - hand.wrist)
    let a = hand.wrist + lateral * tuning.lateralOffset + toHead * tuning.towardHeadOffset + hand.along * tuning.alongOffset
      + Vec3(0, 1, 0) * tuning.upOffset
    let n = simd_normalize(head.position - a)
    var up = Vec3(0, 1, 0) * tuning.upBlendWorld + hand.along * (1 - tuning.upBlendWorld)
    up -= simd_dot(up, n) * n
    if simd_length_squared(up) < 1e-6 { up = Vec3(0, 1, 0) - simd_dot(Vec3(0, 1, 0), n) * n }
    up = simd_normalize(up)
    let right = simd_normalize(simd_cross(up, n))
    let rot = simd_quatf(simd_float3x3(columns: (right, simd_cross(n, right), n))).normalized
    return TrTransform(translation: a, rotation: rot, scale: 1)
  }

  /// Filters the target and applies the dead zone and the per-frame step cap.
  /// Returns the pose to display (unless latched; see PaletteController).
  public mutating func update(target: TrTransform, time: Double) -> TrTransform {
    let dt = max(time - (lastTime ?? time), 0)
    lastTime = time
    let p = positionFilter.filter(target.translation, time: time)
    var q = target.rotation
    if let prev = filteredRotation {
      let k = Float(1 - exp(-dt / tuning.rotationTau))
      q = simd_slerp(prev, target.rotation, k)
    }
    filteredRotation = q
    let f = TrTransform(translation: p, rotation: q, scale: 1)
    filtered = f
    guard let shown = displayed else {
      displayed = f
      return f
    }
    let dPos = simd_distance(shown.translation, f.translation)
    let dAng = Quat.angle(shown.rotation, f.rotation)
    guard dPos > tuning.deadZoneMeters || dAng > tuning.deadZoneDegrees else { return shown }
    displayed = Self.step(from: shown, to: f, maxStep: tuning.maxStepPerFrame)
    return displayed!
  }

  /// Snaps the displayed pose (used on re-acquisition: appear at the new pose, no slide).
  public mutating func snapDisplayed(to pose: TrTransform) { displayed = pose }

  static func step(from a: TrTransform, to b: TrTransform, maxStep: Float) -> TrTransform {
    let d = simd_distance(a.translation, b.translation)
    let t: Float = d > maxStep ? maxStep / d : 1
    return TrTransform(translation: Vec3.lerp(a.translation, b.translation, t),
                       rotation: simd_slerp(a.rotation, b.rotation, t), scale: 1)
  }
}

// MARK: - Visibility + latch (5.2, 5.3)

public enum PaletteVisibilityPhase: Sendable, Equatable {
  case hidden, showing, visible, hiding
}

/// What the app/UI system knows about ongoing interaction this frame (latch engage inputs).
public struct PaletteInteractionState: Sendable, Equatable {
  /// Dominant fingertip within the hover zone of the palette (d <= 30 mm, inside bounds + 10 mm).
  public var fingertipNear = false
  /// A gaze-pinch is captured on any palette tracking area (including the background).
  public var gazeCaptured = false
  /// A pinch on the palette-carrying hand began or is held while the palette is visible.
  public var carryingHandPinching = false
  /// Controller aim ray hovers the palette.
  public var aimHovering = false
  /// A poke press is in progress.
  public var pokePressed = false
  /// The carrying hand is in a fist (grip) or a world grab is in progress.
  public var gripOrWorldGrab = false
  public var viewOnly = false

  public init() {}

  public var engaged: Bool { fingertipNear || gazeCaptured || carryingHandPinching || aimHovering || pokePressed }
}

public struct PaletteFrame: Sendable, Equatable {
  public var phase: PaletteVisibilityPhase
  /// 0...1 opacity to render with (fades, tracking-loss dimming, cross-fades).
  public var alpha: Float
  /// Pose to render and hit-test against (nil when hidden and never placed).
  public var pose: TrTransform?
  public var latched: Bool
  /// True while hit-testing is allowed (visible or latched, alpha high enough).
  public var interactive: Bool
}

/// Combines anchoring, latch and visibility. One instance per palette (wrist mode).
public struct PaletteController: Sendable {
  public var tuning: PaletteTuning
  public private(set) var anchor: PaletteAnchor
  public private(set) var phase: PaletteVisibilityPhase = .hidden
  public private(set) var latchedPose: TrTransform?
  /// Tilt Brush mode: the palette stays up whenever the carrying hand is raised in front of you, whichever way its
  /// palm faces (only a fist, a world grab or view-only mode puts it away). Off: it shows only for the deliberate
  /// palm-sideways pose.
  public var alwaysShown = false
  private var phaseStart: Double = 0
  private var showCandidateSince: Double?
  private var hideCandidateSince: Double?
  private var lastTracked: Double?
  private var lastEngaged: Double?
  private var lastPose: TrTransform?
  private var refollowFrom: TrTransform?
  private var refollowStart: Double = 0
  private var crossFadeStart: Double?

  public init(tuning: PaletteTuning = PaletteTuning()) {
    self.tuning = tuning
    anchor = PaletteAnchor(tuning: tuning)
  }

  public var isLatched: Bool { latchedPose != nil }

  // MARK: Conditions (5.3)

  /// Show (strict) or keep-visible (lenient, hysteresis) conditions.
  public func conditionsHold(_ f: PaletteHandFrame, head: HeadPose, interaction: PaletteInteractionState,
                             lenient: Bool) -> Bool {
    let t = tuning
    let toWrist = simd_normalize(f.wrist - head.position)
    let angle = acos(Mathf.clamp(simd_dot(toWrist, head.forward), -1, 1)) * Mathf.rad2Deg
    if alwaysShown {
      // Only "the hand is up and in front of me": a hand dropped to the side or resting in the lap puts it away.
      let raised = f.wrist.y > head.position.y - (lenient ? t.alwaysShownBelowHeadHide : t.alwaysShownBelowHead)
      let inFront = angle < (lenient ? t.alwaysShownAngleHide : t.alwaysShownAngle)
      return raised && inFront && !interaction.gripOrWorldGrab && !interaction.viewOnly
    }
    let raised = f.wrist.y > head.position.y - (lenient ? t.raisedBelowHeadHide : t.raisedBelowHead)
    let inFront = angle < (lenient ? t.frontAngleHide : t.frontAngle)
    let notPalmUp = simd_dot(f.palmNormal, Vec3(0, 1, 0)) < (lenient ? t.palmUpDotHide : t.palmUpDot)
    let toHead = simd_normalize(head.position - f.wrist)
    let notFacing = abs(simd_dot(f.palmNormal, toHead)) < (lenient ? t.facingDotHide : t.facingDot)
    return raised && inFront && notPalmUp && notFacing && !interaction.gripOrWorldGrab && !interaction.viewOnly
  }

  // MARK: Update

  /// Advance one frame. `hand` is the palette-carrying (non-dominant) hand in world space.
  public mutating func update(hand: HandPose?, head: HeadPose, interaction: PaletteInteractionState,
                              time: Double) -> PaletteFrame {
    let frame = hand.flatMap(PaletteHandFrame.init)
    if frame != nil { lastTracked = time }
    if interaction.engaged { lastEngaged = time }

    // Anchor tracking continues underneath, even while latched.
    var live: TrTransform?
    if let f = frame {
      live = anchor.update(target: anchor.targetPose(hand: f, head: head), time: time)
    }

    // --- Latch (5.2)
    if let latched = latchedPose {
      let quietLongEnough = (lastEngaged.map { time - $0 >= tuning.latchQuietTime } ?? true) && !interaction.engaged
      var departed = false
      if let target = anchor.filtered {
        departed = simd_distance(target.translation, latched.translation) > tuning.latchBreakDistance
          || Quat.angle(target.rotation, latched.rotation) > tuning.latchBreakDegrees
      }
      let lostTooLong = lastTracked.map { time - $0 > tuning.latchTrackingLossLimit } ?? true
      if quietLongEnough || departed || lostTooLong {
        latchedPose = nil
        refollowFrom = latched
        refollowStart = time
        if lostTooLong { beginHide(time) }
      }
    } else if interaction.engaged, phase == .visible || phase == .showing, let pose = lastPose {
      latchedPose = pose
    }

    // --- Visibility (5.3)
    let tracked = frame != nil
    switch phase {
    case .hidden:
      if let f = frame, conditionsHold(f, head: head, interaction: interaction, lenient: false) {
        let since = showCandidateSince ?? time
        showCandidateSince = since
        if time - since >= tuning.showDwell {
          // Appear at the new pose (never slide from a stale pose).
          if let l = live { anchor.snapDisplayed(to: anchor.filtered ?? l) }
          refollowFrom = nil
          setPhase(.showing, time)
        }
      } else {
        showCandidateSince = nil
      }
    case .showing:
      if time - phaseStart >= tuning.fadeDuration { setPhase(.visible, time) }
      fallthrough
    case .visible:
      if isLatched { hideCandidateSince = nil; break }
      if !tracked {
        // Tracking-loss timeline handled below via lastTracked.
        if let lt = lastTracked, time - lt >= tuning.lossHideAfter { beginHide(time) }
        break
      }
      if let f = frame, !conditionsHold(f, head: head, interaction: interaction, lenient: true) {
        let since = hideCandidateSince ?? time
        hideCandidateSince = since
        if time - since >= tuning.hideDwell { beginHide(time) }
      } else {
        hideCandidateSince = nil
      }
    case .hiding:
      if time - phaseStart >= tuning.fadeDuration { setPhase(.hidden, time) }
      // Re-raise during fade-out: show again (at the live pose).
      if let f = frame, conditionsHold(f, head: head, interaction: interaction, lenient: false) {
        showCandidateSince = showCandidateSince ?? time
      }
    }

    // --- Displayed pose
    var pose: TrTransform? = latchedPose
    if pose == nil {
      if let from = refollowFrom, let target = anchor.displayed {
        // Re-follow (5.2): ease <= 5 mm/frame, or cross-fade when the gap is large.
        let gap = simd_distance(from.translation, target.translation)
        if gap > tuning.crossFadeDistance {
          crossFadeStart = time
          refollowFrom = nil
          pose = target
        } else {
          let next = PaletteAnchor.step(from: from, to: target, maxStep: tuning.refollowMaxStep)
          if simd_distance(next.translation, target.translation) < 1e-5
            || time - refollowStart > tuning.refollowDuration * 4 {
            refollowFrom = nil
            pose = target
          } else {
            refollowFrom = next
            pose = next
          }
        }
      } else {
        pose = tracked ? anchor.displayed : lastPose
      }
    }
    if pose != nil { lastPose = pose }

    // --- Alpha
    var alpha: Float
    switch phase {
    case .hidden: alpha = 0
    case .showing: alpha = Float(min((time - phaseStart) / tuning.fadeDuration, 1))
    case .visible: alpha = 1
    case .hiding: alpha = Float(max(1 - (time - phaseStart) / tuning.fadeDuration, 0))
    }
    if !tracked, !isLatched, let lt = lastTracked, time - lt >= tuning.lossFadeAfter, phase != .hidden {
      alpha = min(alpha, 0.5)
    }
    if let cf = crossFadeStart {
      let k = Float((time - cf) / tuning.refollowDuration)
      if k >= 1 { crossFadeStart = nil } else { alpha *= max(k, 0.0) }
    }
    let interactive = (phase == .visible || phase == .showing || isLatched) && alpha > 0.3
    return PaletteFrame(phase: phase, alpha: alpha, pose: phase == .hidden ? nil : lastPose,
                        latched: isLatched, interactive: interactive)
  }

  private mutating func setPhase(_ p: PaletteVisibilityPhase, _ time: Double) {
    phase = p
    phaseStart = time
    showCandidateSince = nil
    hideCandidateSince = nil
  }

  private mutating func beginHide(_ time: Double) {
    guard phase != .hidden && phase != .hiding else { return }
    latchedPose = nil
    setPhase(.hiding, time)
  }
}
