// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// Feeds the onboarding cards (OnboardingViews.swift) from the app model and, during the tour, watches what you do
// (a stroke painted, the palette opened, a scene picked) so each step completes itself.

import SwiftUI
import UIKit

/// Shows the card for the current onboarding phase and, during the tour, watches the model for what you do.
struct OnboardingHost: View {
  @Environment(AppModel.self) private var model
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @Environment(\.openURL) private var openURL
  /// Opens the immersive space (the Studio window's Enter action).
  let enterSpace: () async -> Void

  var body: some View {
    let flow = model.onboarding
    VStack(spacing: 0) {
      switch flow.phase {
      case .hidden:
        EmptyView()
      case .welcome:
        WelcomeCard(flow: flow, animated: !reduceMotion) {
          if flow.phase == .welcome { flow.start(spaceOpen: model.spaceState == .open) }
        }
      case .primer:
        PermissionPrimerCard(flow: flow) {
          flow.primerContinued()
          Task { await enterSpace() }
        }
      case .tutorial:
        if let current = flow.current {
          TutorialCard(flow: flow, step: current.step, index: current.index, count: current.count,
                       animated: !reduceMotion, otherHand: model.dominant == .right ? "left" : "right",
                       spaceOpen: model.spaceState == .open, inTransition: model.spaceState == .inTransition,
                       trackingDenied: model.session.trackingDenied,
                       enterSpace: { Task { await enterSpace() } },
                       openSettings: {
                         if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                       })
        }
      case .finished:
        FinishedCard(flow: flow, animated: !reduceMotion)
      }
    }
    .padding(.horizontal, 24)
    .padding(.bottom, flow.isActive ? 10 : 0)
    .animation(reduceMotion ? nil : .smooth(duration: 0.35), value: flow.phase)
    .animation(reduceMotion ? nil : .smooth(duration: 0.3), value: flow.stepDone)
    // Poll what the user does while a step is showing; the task restarts for each step.
    .task(id: flow.current?.step) {
      guard let step = flow.current?.step else { return }
      if step == .build { model.selectFirstBuildPiece() }
      while !Task.isCancelled {
        flow.tick(model.onboardingSignals)
        try? await Task.sleep(for: .milliseconds(250))
      }
    }
  }
}

extension AppModel {
  /// What the tour watches: the space, strokes painted, the hand palette, the scene.
  var onboardingSignals: OnboardingSignals {
    OnboardingSignals(spaceOpen: spaceState == .open, strokeCount: document.strokeCount,
                      paletteVisible: session.paletteStatus.phase != .hidden, scene: environments.selected)
  }
}


extension AppModel {
  /// The Build step's brush: the Castle wall, the piece that shows off growing best.
  func selectFirstBuildPiece() {
    if let wall = brushes.first(where: { $0.kitSpec?.piece == .wall }) { selectBrush(wall.guid) }
  }
}
