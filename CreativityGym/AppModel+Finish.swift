// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// The settings behind Plume's finish: interface sounds, ink taper, and Reduce Motion reaching the palette. Each one is
// a plain on/off in the Studio window, remembered in UserDefaults, and on by default.

import Foundation
import PlumeInput
import UIKit

enum FinishDefaults {
  /// "Sound effects": the palette's ticks and chimes and the brush's touch-down tap.
  static let soundKey = "PlumeSoundEffects"
  /// "Taper stroke ends": strokes ease in and flick out.
  static let taperKey = "PlumeStrokeTaper"
}

extension AppModel {
  /// Reads the saved choices and follows the system's Reduce Motion setting. Call once, after `wirePalette()`.
  func wireFinish() {
    if defaults.object(forKey: FinishDefaults.soundKey) != nil { soundEffects = defaults.bool(forKey: FinishDefaults.soundKey) }
    if defaults.object(forKey: FinishDefaults.taperKey) != nil { strokeTaper = defaults.bool(forKey: FinishDefaults.taperKey) }
    session.soundEnabled = soundEffects
    // Only the taper and the brush warm-up order: the rest of the paint settings stay as they were until applied.
    var settings = session.paintSettings.value
    settings.taper = strokeTaper ? .soft : .off
    session.paintSettings.value = settings
    session.warmBrushes(selected: selectedBrush, picker: brushes.filter(isPaintable).map(\.guid))
    NotificationCenter.default.addObserver(forName: UIAccessibility.reduceMotionStatusDidChangeNotification, object: nil,
                                           queue: .main) { [weak self] _ in
      Task { @MainActor in self?.publishPalette() }
    }
  }

  func setSoundEffects(_ on: Bool) {
    soundEffects = on
    defaults.set(on, forKey: FinishDefaults.soundKey)
    session.soundEnabled = on
  }

  func setStrokeTaper(_ on: Bool) {
    strokeTaper = on
    defaults.set(on, forKey: FinishDefaults.taperKey)
    applyPaintSettings()
  }
}
