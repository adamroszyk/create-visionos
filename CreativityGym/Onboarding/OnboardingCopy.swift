// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// The words of the first-run tour. Plain Foundation (no SwiftUI) so the tests read it too; every string is looked up
// in the String Catalog (Localizable.xcstrings, app-model-persistence-spec 7.4). No third-party product
// names or logos belong in here (docs/legal-and-licensing.md); OnboardingFlowTests checks that.

import Foundation

extension OnboardingStep {
  var title: String {
    switch self {
    case .paint: String(localized: "Pinch to paint")
    case .build: String(localized: "Build on your table")
    case .palette: String(localized: "Raise your other hand")
    case .scene: String(localized: "Pick a scene")
    }
  }

  /// `dominant` is the hand that does *not* paint ("left" for a right-handed painter).
  func instruction(dominant other: String) -> String {
    switch self {
    case .paint:
      String(localized: "Touch your thumb and index finger together and move your hand through the air. Open your fingers to stop. Give it a try.")
    case .build:
      String(localized: "Your brush is now a Castle Wall. Pinch just above a table or the floor and draw a line along it: watch the wall grow. Then try a Tower from the Build pages.")
    case .palette:
      // A whole sentence per hand, so each language words "left" and "right" its own way.
      other == "right"
        ? String(localized: "Hold your right hand up in front of you, palm sideways. A palette opens on your wrist with brushes, colours and size.")
        : String(localized: "Hold your left hand up in front of you, palm sideways. A palette opens on your wrist with brushes, colours and size.")
    case .scene:
      String(localized: "Try the Dress Form, the Snowman or the Moon: they stand in your room. Choose one in the Scene section below.")
    }
  }

  var waiting: String {
    switch self {
    case .paint: String(localized: "Waiting for your first stroke…")
    case .build: String(localized: "Waiting for your wall…")
    case .palette: String(localized: "Waiting for the palette…")
    case .scene: String(localized: "Waiting for you to pick a scene…")
    }
  }

  var celebration: String {
    switch self {
    case .paint: String(localized: "That's your first stroke.")
    case .build: String(localized: "You built a castle wall. Fourteen more themes are waiting on the Build pages.")
    case .palette: String(localized: "There's the palette.")
    case .scene: String(localized: "Scene set.")
    }
  }
}
