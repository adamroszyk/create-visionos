// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// First-run onboarding (PRD FR-APP-02, app-model-persistence-spec 7.2, task APP-13): a Welcome card, a short
// explanation of the permissions the space asks for, then a three-step tour that checks what you do (paint a
// stroke, raise the other hand for the palette, pick a scene) instead of making you read. It is skippable at
// every point, saved when it ends, and can be replayed from Help. This file is the state machine only: no
// SwiftUI, so it is unit-tested directly (OnboardingFlowTests); the cards are in OnboardingViews.swift.
//
// The product brief asks for "delight in 60 seconds, no tutorial wall": nothing here blocks painting. The cards
// sit above the Studio window and the tour moves on by itself as soon as it sees you do each thing.

import Foundation
import Observation

/// One step of the tour.
enum OnboardingStep: Int, CaseIterable, Identifiable, Sendable {
  case paint = 1
  /// Draw a Castle wall on your table: the procedural pieces, the app's "aha".
  case build = 4
  case palette = 2
  case scene = 3

  var id: Int { rawValue }

  /// The onboarding version that introduced the step. Raising `OnboardingFlow.currentVersion` shows only the
  /// steps introduced after the version a user last completed (spec 7.2: "bumping the version re-shows
  /// changed steps only").
  var introducedIn: Int { self == .build ? 2 : 1 }
}

/// What the tour looks at to decide a step is done. The host polls the model for these a few times a second.
struct OnboardingSignals: Equatable, Sendable {
  var spaceOpen = false
  /// Active strokes in the sketch.
  var strokeCount = 0
  /// The hand palette is showing (not hidden).
  var paletteVisible = false
  /// The scene (environment) in use.
  var scene: UUID?

  init(spaceOpen: Bool = false, strokeCount: Int = 0, paletteVisible: Bool = false, scene: UUID? = nil) {
    self.spaceOpen = spaceOpen
    self.strokeCount = strokeCount
    self.paletteVisible = paletteVisible
    self.scene = scene
  }
}

@Observable
final class OnboardingFlow {
  /// Bump when a step is added or changed; users who finished an older version see only what is new.
  static let currentVersion = 2
  /// `UserDefaults` key of the last completed version (`Preferences.onboardingCompletedVersion` in the spec).
  static let completedVersionKey = "PlumeOnboardingCompletedVersion"
  /// How long a finished step is celebrated before the tour moves on (seconds).
  static let celebration: TimeInterval = 1.4

  enum Phase: Equatable {
    case hidden
    case welcome
    /// Why the space asks for hand tracking and room sensing, shown before the system prompt.
    case primer
    case tutorial(OnboardingStep)
    case finished
  }

  private(set) var phase: Phase = .hidden
  /// The steps this run shows, in order.
  private(set) var steps: [OnboardingStep] = OnboardingStep.allCases
  /// The current step was just completed: the card celebrates for `celebration` seconds, then advances.
  private(set) var stepDone = false
  /// True when the user finished an older version and only the new steps are shown.
  private(set) var isReturning = false

  @ObservationIgnored private let store: UserDefaults
  @ObservationIgnored private var baseline: OnboardingSignals?
  @ObservationIgnored private var doneAt: Date?

  /// - Parameters:
  ///   - automation: automated runs (`-PlumeAutoEnter`, `-PlumeSketch`, `-PlumeSkipOnboarding`) never show it,
  ///     and nothing is saved, so a real first launch afterwards still gets it.
  ///   - reset: forget the saved completion first (`-PlumeResetOnboarding YES`).
  init(store: UserDefaults = .standard, automation: Bool = false, reset: Bool = false) {
    self.store = store
    if reset { store.removeObject(forKey: Self.completedVersionKey) }
    guard !automation else { return }
    let completed = store.integer(forKey: Self.completedVersionKey)
    if completed >= Self.currentVersion { return }
    isReturning = completed > 0
    steps = OnboardingStep.allCases.filter { $0.introducedIn > completed }
    phase = steps.isEmpty ? .hidden : .welcome
    if steps.isEmpty { markCompleted() }
  }

  /// The last onboarding version the user completed (0: never).
  var completedVersion: Int { store.integer(forKey: Self.completedVersionKey) }

  var isActive: Bool { phase != .hidden }

  /// The step being shown and its place in the tour ("2 of 3").
  var current: (step: OnboardingStep, index: Int, count: Int)? {
    guard case .tutorial(let step) = phase, let i = steps.firstIndex(of: step) else { return nil }
    return (step, i, steps.count)
  }

  // MARK: Moving through it

  /// "Start painting" on the Welcome card. With the space already open there is nothing to explain first.
  func start(spaceOpen: Bool) {
    guard phase == .welcome, let first = steps.first else { return }
    if spaceOpen { enter(first) } else { phase = .primer }
  }

  /// "Continue" on the permission card; the host then opens the space.
  func primerContinued() {
    guard phase == .primer, let first = steps.first else { return }
    enter(first)
  }

  /// Replay from Help: the whole tour, straight into the first step (the Welcome and the permission card were
  /// for a first launch).
  func replay() {
    steps = OnboardingStep.allCases
    isReturning = false
    if let first = steps.first { enter(first) }
  }

  /// Skip this step (or leave the celebration early).
  func advance() {
    guard case .tutorial(let step) = phase, let i = steps.firstIndex(of: step) else { return }
    if i + 1 < steps.count {
      enter(steps[i + 1])
    } else {
      phase = .finished
      stepDone = false
      baseline = nil
      markCompleted()
    }
  }

  /// "Skip tutorial" anywhere: counts as completed (it is not shown again until the next onboarding version).
  func skipAll() {
    guard phase != .hidden else { return }
    markCompleted()
    close()
  }

  /// "Start painting" on the last card.
  func finish() {
    guard phase == .finished else { return }
    close()
  }

  /// Looks at the signals; completes the current step when you did what it asked, and moves on once the
  /// celebration has run. Call a few times a second while a step is showing.
  func tick(_ signals: OnboardingSignals, now: Date = Date()) {
    guard case .tutorial(let step) = phase else { return }
    if stepDone {
      if let doneAt, now.timeIntervalSince(doneAt) >= Self.celebration { advance() }
      return
    }
    guard let base = baseline else {
      baseline = signals   // what "more strokes" and "a different scene" are measured from
      return
    }
    let done: Bool
    switch step {
    case .paint, .build: done = signals.spaceOpen && signals.strokeCount > base.strokeCount
    case .palette: done = signals.spaceOpen && signals.paletteVisible
    case .scene: done = signals.scene != base.scene
    }
    if done {
      stepDone = true
      doneAt = now
    }
  }

  // MARK: Private

  private func enter(_ step: OnboardingStep) {
    phase = .tutorial(step)
    stepDone = false
    doneAt = nil
    baseline = nil
  }

  private func close() {
    phase = .hidden
    stepDone = false
    doneAt = nil
    baseline = nil
  }

  private func markCompleted() {
    store.set(Self.currentVersion, forKey: Self.completedVersionKey)
  }
}
