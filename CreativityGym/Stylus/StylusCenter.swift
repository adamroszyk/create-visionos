// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// Settings > Stylus: which stylus is connected, whether the headset is tracking it, its live press, a two-step press
// calibration and the tip offset (StylusCalibration). Painting reads the stylus through `MuseStylus` in the immersive
// space; this is the window's view of the same pen, so it works before you start painting. Pairing itself happens in
// the system's Bluetooth settings: apps cannot pair accessories.

import ARKit
import CoreHaptics
import GameController
import Observation
import PlumeRender
import SwiftUI

@MainActor @Observable
final class StylusCenter {
  /// A connected stylus as Settings shows it.
  struct Pen: Identifiable, Equatable {
    let id: ObjectIdentifier
    let name: String
    /// The headset can track it in space (Logitech Muse); a plain stylus can only press.
    let spatial: Bool
    let haptics: Bool
  }

  /// A calibration in progress: a light touch, then a firm press, each held for `stepSeconds`.
  enum CalibrationStep: Equatable {
    case idle
    case light(progress: Double)
    case firm(progress: Double)
    case done
  }

  static let stepSeconds = 3.0

  private(set) var pens: [Pen] = []
  /// The live press of the first pen, raw (0...1, the larger of tip and middle button) and calibrated.
  private(set) var rawPress: Float = 0
  private(set) var primaryPressed = false
  private(set) var step: CalibrationStep = .idle
  /// While painting: the headset sees the pen. Nil outside the painting space (tracking runs only there).
  private(set) var tracked: Bool?
  /// How far the painting space got with the pen ("tracking session running", "permission denied"...).
  private(set) var trackingDetail = ""
  let trackingSupported: Bool

  var calibration: StylusCalibration {
    didSet {
      guard calibration != oldValue else { return }
      calibration.save(to: model.defaults)
      model.session.stylus?.calibration = calibration
    }
  }

  var press: Float { calibration.press(forRaw: rawPress) }
  var pen: Pen? { pens.first }

  @ObservationIgnored private unowned let model: AppModel
  @ObservationIgnored private var observers: [NSObjectProtocol] = []
  @ObservationIgnored private var polling: Task<Void, Never>?
  @ObservationIgnored private var watchers = 0
  @ObservationIgnored private var lightSamples: [Float] = []
  @ObservationIgnored private var firmPeak: Float = 0
  @ObservationIgnored private var engine: CHHapticEngine?
  @ObservationIgnored private var engineOwner: ObjectIdentifier?

  init(model: AppModel) {
    self.model = model
    calibration = StylusCalibration.load(from: model.defaults)
    trackingSupported = AccessoryTrackingProvider.isSupported
  }

  // MARK: Watching (while the Stylus settings are on screen)

  /// Starts reading the pen ~30 times a second. Balanced by `endWatching`.
  func beginWatching() {
    watchers += 1
    guard watchers == 1 else { return }
    let center = NotificationCenter.default
    for name in [Notification.Name.GCStylusDidConnect, .GCStylusDidDisconnect] {
      observers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
        MainActor.assumeIsolated { self?.refreshPens() }
      })
    }
    refreshPens()
    polling = Task { [weak self] in
      while !Task.isCancelled {
        self?.poll()
        try? await Task.sleep(for: .milliseconds(33))
      }
    }
  }

  func endWatching() {
    watchers = max(0, watchers - 1)
    guard watchers == 0 else { return }
    observers.forEach(NotificationCenter.default.removeObserver)
    observers.removeAll()
    polling?.cancel()
    polling = nil
    if case .light = step { step = .idle }
    if case .firm = step { step = .idle }
  }

  private func refreshPens() {
    pens = GCStylus.styli.map { s in
      Pen(id: ObjectIdentifier(s), name: s.vendorName ?? String(localized: "Stylus"),
          spatial: s.productCategory == GCProductCategorySpatialStylus, haptics: s.haptics != nil)
    }
    .sorted { $0.spatial && !$1.spatial }
  }

  private var stylus: GCStylus? {
    let all = GCStylus.styli
    return all.first { $0.productCategory == GCProductCategorySpatialStylus } ?? all.first
  }

  private func poll() {
    let input = stylus?.input
    func force(_ name: GCButtonElementName) -> Float { input?.buttons[name]?.pressedInput.value ?? 0 }
    rawPress = max(force(.stylusTip), force(.stylusSecondaryButton))
    primaryPressed = input?.buttons[.stylusPrimaryButton]?.pressedInput.isPressed ?? false
    tracked = model.session.stylus.flatMap { s in s.status.connected.isEmpty ? nil : s.status.tracked }
    trackingDetail = model.session.stylus?.status.detail ?? ""
    advanceCalibration()
  }

  // MARK: Calibration

  func startCalibration() {
    lightSamples = []
    firmPeak = 0
    step = .light(progress: 0)
  }

  func cancelCalibration() { step = .idle }

  func resetCalibration() {
    var c = StylusCalibration()
    c.paints = calibration.paints
    c.haptics = calibration.haptics
    c.firmness = calibration.firmness
    calibration = c
    step = .idle
  }

  /// Counts time only while the pen is pressed, so the person can take a moment before pressing.
  private func advanceCalibration() {
    let dt = 0.033 / Self.stepSeconds
    switch step {
    case .light(let p):
      guard rawPress > 0.005 else { return }
      lightSamples.append(rawPress)
      if p + dt >= 1 {
        tap(0.5)
        step = .firm(progress: 0)
      } else {
        step = .light(progress: p + dt)
      }
    case .firm(let p):
      guard rawPress > 0.005 else { return }
      firmPeak = max(firmPeak, rawPress)
      if p + dt >= 1 {
        let sorted = lightSamples.sorted()
        let lightest = sorted.isEmpty ? 0 : sorted[sorted.count / 2]
        calibration = .fitted(lightest: lightest, firmest: firmPeak, keeping: calibration)
        tap(0.8)
        step = .done
      } else {
        step = .firm(progress: p + dt)
      }
    case .idle, .done:
      break
    }
  }

  // MARK: Haptics

  /// A short tap on the pen, to check it buzzes (and as calibration's step signal).
  func testHaptics() { tap(0.8, force: true) }

  private func tap(_ strength: Float, force: Bool = false) {
    guard force || calibration.haptics, let stylus, let haptics = stylus.haptics else { return }
    if engineOwner != ObjectIdentifier(stylus) {
      engine = haptics.createEngine(withLocality: .default)
      engine?.start(completionHandler: nil)
      engineOwner = ObjectIdentifier(stylus)
    }
    guard let engine else { return }
    let event = CHHapticEvent(eventType: .hapticTransient, parameters: [
      CHHapticEventParameter(parameterID: .hapticIntensity, value: strength),
      CHHapticEventParameter(parameterID: .hapticSharpness, value: 0.6),
    ], relativeTime: 0)
    if let pattern = try? CHHapticPattern(events: [event], parameters: []), let player = try? engine.makePlayer(with: pattern) {
      try? player.start(atTime: CHHapticTimeImmediate)
    }
  }
}
