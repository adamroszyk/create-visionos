// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// The finishing touches that live in the session: the interface sounds (a spatial sound engine, created the first time
// the space opens) and the reveal of a sketch drawing itself in as it opens.

import Foundation
import PlumeRender
import PlumeUI
import UIKit

extension RenderSession {
  /// Unit tests start no audio engine: they would make noise on a CI machine and prove nothing.
  private static var isUnderTest: Bool {
    let env = ProcessInfo.processInfo.environment
    return env["XCTestConfigurationFilePath"] != nil || env["XCTestBundlePath"] != nil
  }

  /// The sound engine, created and started on first use (and `nil`-like silent under test: it never starts).
  func ensureSoundEngine() -> SoundEngine {
    if let soundEngine { return soundEngine }
    let engine = SoundEngine()
    engine.isEnabled = soundEnabled
    if !Self.isUnderTest { engine.start() }
    soundEngine = engine
    return engine
  }

  /// Whether a sketch that is being shown should draw itself in. Never for Reduce Motion, and never in scripted runs
  /// (simulator screenshots expect the whole painting at once).
  var shouldRevealOnOpen: Bool {
    revealOnOpen && !UIAccessibility.isReduceMotionEnabled && !AppModel.isAutomatedRun
  }

  /// Tells the renderer which brushes to compile and decode before they are first drawn, so choosing one never stalls
  /// a frame. `picker` is the palette's list in order. The brush in hand goes first, urgently, whenever it changes.
  func warmBrushes(selected: UUID, picker: [UUID]) {
    var seen = Set<UUID>()
    prewarmOrder = ([selected] + picker.prefix(12) + picker).filter { seen.insert($0).inserted }
    if warmedBrush != selected {
      warmedBrush = selected
      engine?.prewarm(brushes: [selected], urgent: true)
    }
  }
}
