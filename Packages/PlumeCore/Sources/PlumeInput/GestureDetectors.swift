// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// Hysteresis gesture detectors over `HandPose` streams. Thresholds are starting points
// from docs/research/04-interaction-ui.md section 3.2. Final values come from device
// spike SPK-01 and are exposed in Settings > Advanced for tuning on device.
//
// `HysteresisConfig.pinch` is the single source of truth for the thumb-index pinch: the
// paint controller (`PaintSettings.pinchEngage` / `pinchRelease`) and `HandGestureState`
// both start from it, and an override replaces only the field it names.

import simd
import PlumeMath

/// Output phase of a binary gesture, mirroring SwiftUI's spatial event phases.
public enum GesturePhase: Sendable, Equatable {
  case inactive
  case began
  case active
  case ended
  /// Ended because tracking was lost for too long (the stroke must end, not bridge).
  case cancelled

  public var isDown: Bool { self == .began || self == .active }
}

public struct HysteresisConfig: Sendable, Equatable {
  /// Value must go below this to engage (distances) ...
  public var engage: Float
  /// ... and above this to release.
  public var release: Float
  /// Engage must hold this long before `began` fires (debounce), seconds.
  public var engageDelay: Double
  /// Tracking gaps shorter than this keep the gesture alive (interpolated upstream).
  public var dropoutGrace: Double

  public init(engage: Float, release: Float, engageDelay: Double = 0.0, dropoutGrace: Double = 0.1) {
    self.engage = engage
    self.release = release
    self.engageDelay = engageDelay
    self.dropoutGrace = dropoutGrace
  }

  /// Thumb-index pinch in meters: engage below 18 mm, release above 32 mm, no debounce, 0.1 s dropout grace.
  ///
  /// These are the values that have been on the headset (docs/device-testing.md) and are still
  /// untuned. How to tune them (SPK-01): log the raw `HandPose.pinchDistance` around real
  /// pinches and releases. If painting starts late or only after the fingers press hard, raise
  /// `engage`; if strokes start before the fingertips are close, lower it. If a held pinch
  /// flickers or ends early while the hand moves, raise `release`; if a stroke trails on after
  /// the fingers open, lower it. Keep `release - engage` larger than the tracking noise on the
  /// distance (about 4 mm). Change them for one session through `PaintSettings`; change the
  /// default here once the numbers are settled. Absolute millimetres do not scale with hand size
  /// yet (a smaller hand reaches the same distance sooner).
  public static let pinch = HysteresisConfig(engage: 0.018, release: 0.032, engageDelay: 0.0, dropoutGrace: 0.1)
  /// Thumb-middle pinch (secondary gesture), slightly stricter debounce.
  public static let middlePinch = HysteresisConfig(engage: 0.016, release: 0.03, engageDelay: 0.05, dropoutGrace: 0.1)
  /// Fist as "grip": curl value (0..1); engage *above* 0.75, release below 0.55.
  public static let fist = HysteresisConfig(engage: 0.75, release: 0.55, engageDelay: 0.06, dropoutGrace: 0.15)
}

/// Generic hysteresis detector. `lowerEngages = true` for distances (pinch), `false` for
/// curl-like signals (fist).
public struct HysteresisDetector: Sendable {
  public var config: HysteresisConfig
  public let lowerEngages: Bool
  public private(set) var phase: GesturePhase = .inactive
  /// Time the value first crossed the engage threshold for the current (or most recent) press.
  /// Earlier than `began` by up to `engageDelay`; used to start a stroke from pose history.
  public private(set) var engagedAt: Double?
  private var engagedCandidateSince: Double?
  private var lastValidTime: Double?

  public init(config: HysteresisConfig, lowerEngages: Bool) {
    self.config = config
    self.lowerEngages = lowerEngages
  }

  private func isEngaging(_ v: Float) -> Bool { lowerEngages ? v < config.engage : v > config.engage }
  private func isReleasing(_ v: Float) -> Bool { lowerEngages ? v > config.release : v < config.release }

  /// Feed one sample. `value == nil` means the signal is unavailable (joint untracked).
  @discardableResult
  public mutating func update(value: Float?, time: Double) -> GesturePhase {
    // Collapse one-frame phases.
    if phase == .began { phase = .active }
    if phase == .ended || phase == .cancelled { phase = .inactive }

    guard let v = value else {
      if phase.isDown, let last = lastValidTime, time - last > config.dropoutGrace {
        phase = .cancelled
        engagedCandidateSince = nil
      }
      return phase
    }
    lastValidTime = time

    switch phase {
    case .inactive:
      if isEngaging(v) {
        let since = engagedCandidateSince ?? time
        engagedCandidateSince = since
        if time - since >= config.engageDelay {
          phase = .began
          engagedAt = since
          engagedCandidateSince = nil
        }
      } else {
        engagedCandidateSince = nil
      }
    case .active, .began:
      if isReleasing(v) { phase = .ended }
    case .ended, .cancelled:
      break
    }
    return phase
  }

  public mutating func reset() {
    phase = .inactive
    engagedAt = nil
    engagedCandidateSince = nil
    lastValidTime = nil
  }
}

/// Per-hand bundle of detectors used by the hand input source.
public struct HandGestureState: Sendable {
  public var pinch = HysteresisDetector(config: .pinch, lowerEngages: true)
  public var middlePinch = HysteresisDetector(config: .middlePinch, lowerEngages: true)
  public var fist = HysteresisDetector(config: .fist, lowerEngages: false)

  public init() {}

  public mutating func update(_ hand: HandPose?, time: Double) {
    let tracked = hand?.isTracked == true
    pinch.update(value: tracked ? hand?.pinchDistance : nil, time: time)
    middlePinch.update(value: tracked ? hand?.middlePinchDistance : nil, time: time)
    // A fist is not a pinch: suppress fist while index is pinching to avoid conflicts.
    let curl = tracked ? hand?.curl : nil
    fist.update(value: pinch.phase.isDown ? 0 : curl, time: time)
  }
}
