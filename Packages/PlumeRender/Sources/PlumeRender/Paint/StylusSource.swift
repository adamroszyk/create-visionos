// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// A tracked spatial stylus (Logitech Muse) as the brush (input-ui-tools-spec 1.5.5, ADR 0007). While one is tracked,
// `StrokeController` paints from its tip instead of the fingertip: pressing starts a stroke (the tip on a surface, or
// the middle button squeezed in the air) and the force is the stroke's pressure. The headset source is
// `ARKitTracking`'s stylus half (GameController + ARKit `AccessoryTrackingProvider`); tests script one.

import Foundation
import PlumeInput
import PlumeMath

/// A stylus at one instant, in world space (visionOS, right-handed, metres).
public struct StylusSample: Sendable, Equatable {
  /// The writing tip: its position, with -Z pointing out of the tip along the barrel (the hand tip frame's convention).
  public var tip: TrTransform
  public var isTracked: Bool
  /// Force on the tip, 0...1 (drawing on a surface).
  public var tipForce: Float
  /// Force on the middle (secondary) button, 0...1: Apple's "in-air drawing" control.
  public var squeeze: Float
  /// The front (primary) button.
  public var primaryPressed: Bool
  /// The hand holding it, when the system knows.
  public var held: Chirality?

  public init(tip: TrTransform, isTracked: Bool = true, tipForce: Float = 0, squeeze: Float = 0,
              primaryPressed: Bool = false, held: Chirality? = nil) {
    self.tip = tip
    self.isTracked = isTracked
    self.tipForce = tipForce
    self.squeeze = squeeze
    self.primaryPressed = primaryPressed
    self.held = held
  }

  /// How hard the stylus is pressed, whichever way: the larger of the tip and the squeeze.
  public var press: Float { max(tipForce, squeeze) }

  /// The stroke pressure for a press (spec: `pow(max(tip, secondary), 0.7)`), never below a light touch so the first
  /// millimetres of a stroke are visible.
  public static func pressure(forPress press: Float) -> Float {
    max(0.15, min(1, pow(max(0, press), 0.7)))
  }
}

/// Anything that can report a stylus (the headset, scripts in tests). Called on the render thread only.
public protocol StylusSource: AnyObject {
  /// The stylus at `time`, nil when none is connected.
  func sample(at time: TimeInterval) -> StylusSample?
  /// A short haptic tap on the stylus (stroke start and end). `strength` 0...1.
  func tap(strength: Float)
}

extension HysteresisConfig {
  /// The stylus press (0...1 force): engage above 0.06, release below 0.03, so a resting tip does not paint and a
  /// light lift ends the stroke cleanly.
  public static let stylusPress = HysteresisConfig(engage: 0.06, release: 0.03, engageDelay: 0, dropoutGrace: 0.08)
}

/// A stylus driven by a closure: tests and replay.
public final class ScriptedStylusSource: StylusSource, @unchecked Sendable {
  private let script: @Sendable (TimeInterval) -> StylusSample?
  private let lock = NSLock()
  private var _taps: [Float] = []
  public init(_ script: @escaping @Sendable (TimeInterval) -> StylusSample?) { self.script = script }
  public func sample(at time: TimeInterval) -> StylusSample? { script(time) }
  public func tap(strength: Float) { lock.lock(); _taps.append(strength); lock.unlock() }
  /// The haptic taps played so far.
  public var taps: [Float] { lock.lock(); defer { lock.unlock() }; return _taps }
}

/// How this person's stylus is set up (Settings > Stylus): its press range, where the tip really is, and whether it
/// paints and taps at all. The headset source applies it before `StrokeController` sees a sample, so the controller's
/// thresholds and pressure curve work on the calibrated 0...1 press. Stored in UserDefaults as JSON.
public struct StylusCalibration: Codable, Equatable, Sendable {
  /// The UserDefaults key (also settable as a launch argument holding the JSON).
  public static let defaultsKey = "PlumeStylusCalibration"

  /// Raw force at or below this reads as no press: a tip resting on a desk, or a light grip on the middle button.
  public var restForce: Float = 0
  /// Raw force that reads as a full press. Below 1 for a light hand, so full pressure is reachable without pushing hard.
  public var fullForce: Float = 1
  /// Metres to move the painting point along the barrel from where the system reports the tip: positive is further
  /// out past the tip, negative back toward the grip.
  public var tipOffset: Float = 0
  /// The stylus paints when tracked. Off: the hands paint even with a stylus in hand.
  public var paints = true
  /// Haptic taps at stroke start and end.
  public var haptics = true
  /// How hard a press must be before it paints. Below it a press reads as none, so resting the tip on a table or a
  /// finger on the middle button does not paint.
  public var firmness: Firmness = .firm

  public enum Firmness: String, Codable, CaseIterable, Sendable {
    case light, firm, veryFirm

    /// Raw force (0...1) a press must pass to paint. By-hand starting points: not yet tuned on a real Muse.
    public var force: Float {
      switch self {
      case .light: 0.05
      case .firm: 0.3
      case .veryFirm: 0.5
      }
    }
  }

  public init() {}

  enum CodingKeys: String, CodingKey { case restForce, fullForce, tipOffset, paints, haptics, firmness }

  /// Calibrations saved before a field existed keep its default.
  public init(from decoder: Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    restForce = try c.decodeIfPresent(Float.self, forKey: .restForce) ?? 0
    fullForce = try c.decodeIfPresent(Float.self, forKey: .fullForce) ?? 1
    tipOffset = try c.decodeIfPresent(Float.self, forKey: .tipOffset) ?? 0
    paints = try c.decodeIfPresent(Bool.self, forKey: .paints) ?? true
    haptics = try c.decodeIfPresent(Bool.self, forKey: .haptics) ?? true
    firmness = try c.decodeIfPresent(Firmness.self, forKey: .firmness) ?? .firm
  }

  /// The raw force where painting starts: the calibrated rest or the firmness, whichever is harder.
  public var paintForce: Float { max(restForce, firmness.force) }

  /// The calibrated press for a raw force: 0 up to `paintForce`, then rising to 1 at `fullForce` (kept at least a
  /// quarter of the range above `paintForce`, so a firm threshold still leaves room for pressure).
  public func press(forRaw raw: Float) -> Float {
    let rest = paintForce
    let full = max(fullForce, min(1, rest + 0.25))
    let span = max(0.05, full - rest)
    return max(0, min(1, (raw - rest) / span))
  }

  /// `sample` with the calibration applied: forces rescaled, the tip moved along the barrel. Nil when the stylus is
  /// switched off for painting.
  public func apply(_ sample: StylusSample) -> StylusSample? {
    guard paints else { return nil }
    var s = sample
    s.tipForce = press(forRaw: sample.tipForce)
    s.squeeze = press(forRaw: sample.squeeze)
    if tipOffset != 0 {
      s.tip.translation += sample.tip.rotation.act(Vec3(0, 0, -tipOffset))
    }
    return s
  }

  /// Rest and full forces from a light touch and a firm press the person just made. The rest sits a little above the
  /// light touch's resting noise and well below the light touch itself, so that touch still paints.
  public static func fitted(lightest: Float, firmest: Float, keeping base: StylusCalibration = .init()) -> StylusCalibration {
    var c = base
    let light = max(0, min(0.5, lightest))
    c.restForce = light * 0.5
    c.fullForce = max(c.restForce + 0.15, min(1, firmest * 0.95))
    return c
  }

  public static func load(from defaults: UserDefaults = .standard) -> StylusCalibration {
    guard let data = defaults.string(forKey: defaultsKey)?.data(using: .utf8) ?? defaults.data(forKey: defaultsKey),
          let c = try? JSONDecoder().decode(StylusCalibration.self, from: data) else { return StylusCalibration() }
    return c
  }

  public func save(to defaults: UserDefaults = .standard) {
    guard let data = try? JSONEncoder().encode(self) else { return }
    defaults.set(String(decoding: data, as: UTF8.self), forKey: Self.defaultsKey)
  }
}
