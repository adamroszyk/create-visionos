// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// "UI pinches never paint" (input-ui-tools-spec 1.6 and 5.5, ADR 0007, ADR 0012). The hand-tracking pinch that
// paints is also the gesture people use to click: on a SwiftUI window, on the in-scene palette, on a system
// control. The arbiter decides, per dominant-hand pinch, whether it starts a stroke.
//
// Evidence it uses (all of it arrives as `UISignal`s, stamped with the render frame time they were drained at, so
// no two clocks are ever compared):
//   - the layer: a CompositorServices spatial event. The system sends a pinch to the layer only when it is NOT
//     routed to a window or to system UI, so "a layer pinch happened" confirms the pinch was meant for the canvas.
//     A layer pinch the palette or a tracking area claims is UI;
//   - the window: a SwiftUI gesture on the Studio window sees every pinch the system routed to it;
//   - the palette's own claim: the fingertip is in the palette's poke zone.
//
// Two triggers (`PaintSettings.paintTrigger`):
//   .systemConfirmed (default on the headset): a stroke starts only after a layer pinch confirms the hand pinch.
//     The hand pinch is detected first (it engages before the fingers touch), so the verdict is `pending` for a
//     few frames; the stroke then starts from pose history, and nothing is lost. No layer pinch within
//     `confirmTimeout` means the pinch went to a window or the system: blocked.
//   .handTracking: the stroke starts at once, as before; a window or claimed pinch arriving up to `vetoAfter`
//     later vetoes it, and the controller discards the stroke that just began.
// In both, a window pinch vetoes the press, even after the stroke began (a veto inside the window).

import Foundation
import PlumeInput

/// One event that says where a pinch went. Produced on the main actor (the layer's `onSpatialEvent`, the Studio
/// window's gesture) and consumed on the render thread, which stamps `time`.
public struct UISignal: Sendable, Equatable {
  public enum Source: Sendable, Equatable {
    /// A spatial event delivered to the CompositorLayer: the pinch was not routed to a window.
    case layer
    /// A pinch that landed on a SwiftUI window (the Studio window).
    case window
  }

  public enum Phase: Sendable, Equatable { case began, active, ended, cancelled }

  public var source: Source
  public var phase: Phase
  /// The pinching hand, nil when the system did not say.
  public var chirality: Chirality?
  /// `trackingAreaIdentifier` of the event (0 = none): a pinch on one of our tracking areas is UI.
  public var trackingAreaID: UInt64
  /// Gaze ray at pinch start (`selectionRay`), world space.
  public var ray: UIRay?
  /// Pinch position (`inputDevicePose`), world space.
  public var devicePosition: SIMD3<Float>?
  /// Render frame time the signal was drained at (set by the consumer).
  public var time: Double = 0
  /// Set by the palette when this pinch landed on it (a gaze-pinch on a control, or on the panel body).
  public var claimedByUI = false

  public init(source: Source, phase: Phase, chirality: Chirality? = nil, trackingAreaID: UInt64 = 0,
              ray: UIRay? = nil, devicePosition: SIMD3<Float>? = nil) {
    self.source = source
    self.phase = phase
    self.chirality = chirality
    self.trackingAreaID = trackingAreaID
    self.ray = ray
    self.devicePosition = devicePosition
  }
}

public struct PinchArbiter: Sendable {
  public enum Trigger: String, Sendable, CaseIterable, Codable {
    /// A hand pinch starts a stroke only when the system also reports it to the canvas.
    case systemConfirmed
    /// A hand pinch starts a stroke at once; UI evidence vetoes it afterwards.
    case handTracking
  }

  public enum BlockReason: String, Sendable, Equatable {
    /// The fingertip is at the palette, or a gaze-pinch landed on it.
    case palette
    /// The pinch landed on a SwiftUI window.
    case window
    /// The pinch landed on one of our tracking areas.
    case trackingArea
    /// No layer pinch confirmed it in time: the system sent it to a window or to system UI.
    case noSystemPinch
  }

  public enum Verdict: Sendable, Equatable {
    case idle
    /// Waiting for the layer pinch. Do not start the stroke yet.
    case pending
    case paint
    case blocked(BlockReason)

    public var isBlocked: Bool { if case .blocked = self { return true }; return false }
  }

  public struct Config: Sendable, Equatable {
    public var trigger: Trigger = .systemConfirmed
    /// How long a hand pinch waits for its layer pinch (seconds). The system reports a pinch 1 to 3 frames after
    /// the fingers touch; the hand detector fires before the touch, so this has to cover that gap and the event's
    /// trip through the main actor. Tune from `Counters.lastConfirmLag` on the headset (spike SPK-04).
    public var confirmTimeout = 0.25
    /// A layer or window pinch up to this long before the hand pinch still belongs to it.
    public var lookback = 0.12
    /// A window or claimed pinch up to this long after the hand pinch began still vetoes it.
    public var vetoAfter = 0.30
    public init() {}
  }

  /// What happened so far; shown in the Studio window and logged, to tune the numbers on the headset.
  public struct Counters: Sendable, Equatable {
    public var layerPinches = 0
    public var windowPinches = 0
    public var painted = 0
    public var blockedPalette = 0
    public var blockedWindow = 0
    public var blockedTrackingArea = 0
    public var blockedNoSystemPinch = 0
    /// Seconds from the hand pinch to the layer pinch that confirmed the latest stroke (0 when the layer pinch
    /// came first).
    public var lastConfirmLag: Double?
    public init() {}
    public var blocked: Int { blockedPalette + blockedWindow + blockedTrackingArea + blockedNoSystemPinch }
  }

  public var config = Config()
  public private(set) var verdict: Verdict = .idle
  public private(set) var counters = Counters()
  /// Hand time at which the current press began.
  public private(set) var pressStart: Double?
  /// True when the current `paint` verdict came after waiting, so the stroke has to start from pose history.
  public private(set) var confirmedLate = false

  private var layerBeganAt: Double?
  private var layerClaimedAt: Double?
  private var windowBeganAt: Double?

  public init(config: Config = Config()) { self.config = config }

  public mutating func reset() {
    verdict = .idle
    pressStart = nil
    confirmedLate = false
    layerBeganAt = nil
    layerClaimedAt = nil
    windowBeganAt = nil
  }

  /// Advances one render frame. `phase` is the dominant hand's hand-tracking pinch; `claimedByUI` is true when
  /// the palette owns a pinch that begins now (the fingertip is in its zone); `signals` are this frame's events,
  /// already stamped.
  @discardableResult
  public mutating func update(time: Double, phase: GesturePhase, hand: Chirality, claimedByUI: Bool,
                              signals: [UISignal]) -> Verdict {
    for s in signals where s.phase == .began && (s.chirality == nil || s.chirality == hand) {
      switch s.source {
      case .layer:
        counters.layerPinches += 1
        if s.claimedByUI || s.trackingAreaID != 0 { layerClaimedAt = s.time } else { layerBeganAt = s.time }
      case .window:
        counters.windowPinches += 1
        windowBeganAt = s.time
      }
    }

    switch phase {
    case .began:
      pressStart = time
      confirmedLate = false
      verdict = decideAtBegin(time: time, claimedByUI: claimedByUI)
    case .active:
      guard let start = pressStart else { break }
      switch verdict {
      case .pending:
        verdict = decideWhilePending(time: time, start: start)
      case .paint:
        // A window pinch (or a claimed one) that shows up shortly after the stroke started still vetoes it.
        if time - start <= config.vetoAfter, let reason = vetoReason(since: start - config.lookback) {
          block(reason)
        }
      case .idle, .blocked:
        break
      }
    case .ended, .cancelled, .inactive:
      verdict = .idle
      pressStart = nil
    }
    return verdict
  }

  private mutating func decideAtBegin(time: Double, claimedByUI: Bool) -> Verdict {
    if claimedByUI { return block(.palette) }
    if let reason = vetoReason(since: time - config.lookback) { return block(reason) }
    switch config.trigger {
    case .handTracking:
      return paint(lag: nil)
    case .systemConfirmed:
      if let l = layerBeganAt, l >= time - config.lookback {
        layerBeganAt = nil
        return paint(lag: 0)
      }
      return .pending
    }
  }

  private mutating func decideWhilePending(time: Double, start: Double) -> Verdict {
    if let reason = vetoReason(since: start - config.lookback) { return block(reason) }
    if let l = layerBeganAt, l >= start - config.lookback {
      layerBeganAt = nil
      confirmedLate = l >= start
      return paint(lag: max(0, l - start))
    }
    if time - start >= config.confirmTimeout { return block(.noSystemPinch) }
    return .pending
  }

  /// The strongest piece of "this pinch went to UI" evidence at or after `since`, nil when there is none.
  private func vetoReason(since: Double) -> BlockReason? {
    if let w = windowBeganAt, w >= since { return .window }
    if let c = layerClaimedAt, c >= since { return .trackingArea }
    return nil
  }

  @discardableResult
  private mutating func block(_ reason: BlockReason) -> Verdict {
    switch reason {
    case .palette: counters.blockedPalette += 1
    case .window: counters.blockedWindow += 1
    case .trackingArea: counters.blockedTrackingArea += 1
    case .noSystemPinch: counters.blockedNoSystemPinch += 1
    }
    // The evidence is spent: it must not veto the next pinch too.
    windowBeganAt = nil
    layerClaimedAt = nil
    verdict = .blocked(reason)
    return verdict
  }

  private mutating func paint(lag: Double?) -> Verdict {
    counters.painted += 1
    if let lag { counters.lastConfirmLag = lag }
    verdict = .paint
    return .paint
  }
}
