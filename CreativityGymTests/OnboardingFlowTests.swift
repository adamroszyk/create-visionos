// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// The first-run tour's state machine (Onboarding/OnboardingFlow.swift): the first-launch gate, the tour, skipping,
// replay, version bumps and automated runs.

import XCTest
@testable import CreativityGym

@MainActor
final class OnboardingFlowTests: XCTestCase {
  private func makeStore() -> UserDefaults {
    let suite = "plume.tests.onboarding.\(UUID().uuidString)"
    let store = UserDefaults(suiteName: suite)!
    addTeardownBlock { store.removePersistentDomain(forName: suite) }
    return store
  }

  private let scene = UUID()
  private func signals(open: Bool = true, strokes: Int = 0, palette: Bool = false, scene: UUID? = nil) -> OnboardingSignals {
    OnboardingSignals(spaceOpen: open, strokeCount: strokes, paletteVisible: palette, scene: scene ?? self.scene)
  }

  /// Runs the tour to the end through the happy path, returning the flow.
  private func finishTour(_ flow: OnboardingFlow, at t0: Date = Date(timeIntervalSince1970: 1_000)) {
    var t = t0
    flow.tick(signals(strokes: 0), now: t)                 // baseline
    flow.tick(signals(strokes: 1), now: t)                 // painted
    t = t.addingTimeInterval(OnboardingFlow.celebration + 0.1)
    flow.tick(signals(strokes: 1), now: t)                 // celebration over: the Build step
    flow.tick(signals(strokes: 1), now: t)                 // baseline
    flow.tick(signals(strokes: 2), now: t)                 // built
    t = t.addingTimeInterval(OnboardingFlow.celebration + 0.1)
    flow.tick(signals(strokes: 2), now: t)                 // celebration over: next step
    flow.tick(signals(strokes: 2), now: t)                 // baseline
    flow.tick(signals(strokes: 2, palette: true), now: t)
    t = t.addingTimeInterval(OnboardingFlow.celebration + 0.1)
    flow.tick(signals(strokes: 1, palette: true), now: t)
    flow.tick(signals(strokes: 1), now: t)
    flow.tick(signals(strokes: 1, scene: UUID()), now: t)
    t = t.addingTimeInterval(OnboardingFlow.celebration + 0.1)
    flow.tick(signals(strokes: 1), now: t)
  }

  func testFirstLaunchShowsTheWelcomeCardAndNothingElse() {
    let flow = OnboardingFlow(store: makeStore())
    XCTAssertEqual(flow.phase, .welcome)
    XCTAssertTrue(flow.isActive)
    XCTAssertEqual(flow.steps, OnboardingStep.allCases)
    XCTAssertFalse(flow.isReturning)
    XCTAssertEqual(flow.completedVersion, 0)
  }

  func testStartExplainsThePermissionsBeforeTheSpaceOpensThenRunsThreeSteps() {
    let flow = OnboardingFlow(store: makeStore())
    flow.start(spaceOpen: false)
    XCTAssertEqual(flow.phase, .primer, "the system prompt comes after a plain explanation")
    flow.primerContinued()
    XCTAssertEqual(flow.phase, .tutorial(.paint))
    XCTAssertEqual(flow.current?.index, 0)
    XCTAssertEqual(flow.current?.count, 4)

    // Already in the space: straight to the first step.
    let inSpace = OnboardingFlow(store: makeStore())
    inSpace.start(spaceOpen: true)
    XCTAssertEqual(inSpace.phase, .tutorial(.paint))
  }

  func testEachStepCompletesWhenYouDoTheThingThenMovesOnAfterTheCelebration() {
    let flow = OnboardingFlow(store: makeStore())
    flow.start(spaceOpen: true)
    let t0 = Date(timeIntervalSince1970: 5_000)

    // Paint: needs the space open and a stroke beyond what was there when the step began.
    flow.tick(signals(open: true, strokes: 3), now: t0)     // baseline: 3 strokes already
    flow.tick(signals(open: true, strokes: 3), now: t0)
    XCTAssertFalse(flow.stepDone)
    flow.tick(signals(open: false, strokes: 4), now: t0)
    XCTAssertFalse(flow.stepDone, "strokes only count inside the space")
    flow.tick(signals(open: true, strokes: 4), now: t0)
    XCTAssertTrue(flow.stepDone)
    XCTAssertEqual(flow.phase, .tutorial(.paint), "the celebration holds the step")
    flow.tick(signals(open: true, strokes: 4), now: t0.addingTimeInterval(0.5))
    XCTAssertEqual(flow.phase, .tutorial(.paint))
    flow.tick(signals(open: true, strokes: 4), now: t0.addingTimeInterval(OnboardingFlow.celebration + 0.01))
    XCTAssertEqual(flow.phase, .tutorial(.build))
    XCTAssertFalse(flow.stepDone)

    // Build: one more stroke (the host hands over the Castle wall).
    let tb = t0.addingTimeInterval(5)
    flow.tick(signals(open: true, strokes: 4), now: tb)
    XCTAssertFalse(flow.stepDone)
    flow.tick(signals(open: true, strokes: 5), now: tb)
    XCTAssertTrue(flow.stepDone)
    flow.tick(signals(open: true, strokes: 5), now: tb.addingTimeInterval(OnboardingFlow.celebration + 0.01))
    XCTAssertEqual(flow.phase, .tutorial(.palette))

    // Palette: the hand palette becoming visible.
    let t1 = t0.addingTimeInterval(10)
    flow.tick(signals(strokes: 4), now: t1)
    flow.tick(signals(strokes: 4, palette: false), now: t1)
    XCTAssertFalse(flow.stepDone)
    flow.tick(signals(strokes: 4, palette: true), now: t1)
    XCTAssertTrue(flow.stepDone)
    flow.tick(signals(strokes: 4, palette: true), now: t1.addingTimeInterval(OnboardingFlow.celebration + 0.01))
    XCTAssertEqual(flow.phase, .tutorial(.scene))

    // Scene: a different scene from the one in use when the step began.
    let t2 = t1.addingTimeInterval(10)
    let start = UUID()
    flow.tick(signals(scene: start), now: t2)
    flow.tick(signals(scene: start), now: t2)
    XCTAssertFalse(flow.stepDone)
    flow.tick(signals(scene: UUID()), now: t2)
    XCTAssertTrue(flow.stepDone)
    flow.tick(signals(), now: t2.addingTimeInterval(OnboardingFlow.celebration + 0.01))
    XCTAssertEqual(flow.phase, .finished)
  }

  func testFinishingSavesCompletionAndAFreshLaunchSkipsTheTour() {
    let store = makeStore()
    let flow = OnboardingFlow(store: store)
    flow.start(spaceOpen: true)
    finishTour(flow)
    XCTAssertEqual(flow.phase, .finished)
    XCTAssertEqual(flow.completedVersion, OnboardingFlow.currentVersion)
    flow.finish()
    XCTAssertEqual(flow.phase, .hidden)
    XCTAssertFalse(flow.isActive)

    XCTAssertEqual(OnboardingFlow(store: store).phase, .hidden, "completed: not shown again")
  }

  func testSkippingEverywhereCountsAsCompleted() {
    for stage in 0 ..< 3 {
      let store = makeStore()
      let flow = OnboardingFlow(store: store)
      if stage >= 1 { flow.start(spaceOpen: false) }          // the permission card
      if stage >= 2 { flow.primerContinued() }                // a tour step
      flow.skipAll()
      XCTAssertEqual(flow.phase, .hidden, "stage \(stage)")
      XCTAssertEqual(OnboardingFlow(store: store).phase, .hidden, "stage \(stage): saved")
    }
  }

  func testSkippingAStepMovesOnWithoutCompletingIt() {
    let flow = OnboardingFlow(store: makeStore())
    flow.start(spaceOpen: true)
    flow.advance()
    XCTAssertEqual(flow.phase, .tutorial(.build))
    flow.advance()
    XCTAssertEqual(flow.phase, .tutorial(.palette))
    flow.advance()
    XCTAssertEqual(flow.phase, .tutorial(.scene))
    flow.advance()
    XCTAssertEqual(flow.phase, .finished)
    XCTAssertEqual(flow.completedVersion, OnboardingFlow.currentVersion, "reaching the end completes it")
  }

  func testQuittingMidTourShowsItAgainNextLaunch() {
    let store = makeStore()
    let flow = OnboardingFlow(store: store)
    flow.start(spaceOpen: true)
    flow.advance()                                            // got as far as step two, then the app was closed
    XCTAssertEqual(flow.completedVersion, 0)
    XCTAssertEqual(OnboardingFlow(store: store).phase, .welcome)
  }

  func testReplayGoesStraightIntoTheTourAndKeepsItCompleted() {
    let store = makeStore()
    let done = OnboardingFlow(store: store)
    done.skipAll()
    let flow = OnboardingFlow(store: store)
    XCTAssertEqual(flow.phase, .hidden)
    flow.replay()
    XCTAssertEqual(flow.phase, .tutorial(.paint), "no Welcome card or permission card the second time")
    XCTAssertEqual(flow.steps, OnboardingStep.allCases)
    flow.skipAll()
    XCTAssertEqual(flow.phase, .hidden)
    XCTAssertEqual(flow.completedVersion, OnboardingFlow.currentVersion)
  }

  func testAutomatedRunsNeverShowItAndSaveNothing() {
    let store = makeStore()
    let flow = OnboardingFlow(store: store, automation: true)
    XCTAssertEqual(flow.phase, .hidden)
    XCTAssertEqual(flow.completedVersion, 0, "a real first launch afterwards still gets the tour")
    XCTAssertEqual(OnboardingFlow(store: store).phase, .welcome)
  }

  func testResetForgetsCompletion() {
    let store = makeStore()
    OnboardingFlow(store: store).skipAll()
    XCTAssertEqual(OnboardingFlow(store: store).phase, .hidden)
    XCTAssertEqual(OnboardingFlow(store: store, reset: true).phase, .welcome)
  }

  func testAnOlderCompletedVersionShowsOnlyWhatIsNew() {
    // A user who completed a hypothetical version 0 of a one-step tour would see the later steps only; the
    // filter is by `introducedIn`. Version 2 added the Build step, so a version 1 user sees only that.
    let store = makeStore()
    store.set(1, forKey: OnboardingFlow.completedVersionKey)
    XCTAssertEqual(OnboardingFlow(store: store).steps, [.build])
    store.set(OnboardingFlow.currentVersion, forKey: OnboardingFlow.completedVersionKey)
    XCTAssertEqual(OnboardingFlow(store: store).phase, .hidden)
    XCTAssertTrue(OnboardingStep.allCases.allSatisfy { $0.introducedIn <= OnboardingFlow.currentVersion })
  }

  func testStepCopyIsComplete() {
    for step in OnboardingStep.allCases {
      XCTAssertFalse(step.title.isEmpty)
      XCTAssertFalse(step.instruction(dominant: "left").isEmpty)
      XCTAssertFalse(step.waiting.isEmpty)
      XCTAssertFalse(step.celebration.isEmpty)
    }
    XCTAssertTrue(OnboardingStep.palette.instruction(dominant: "left").contains("left"))
    // No third-party names or logos in what users read (docs/legal-and-licensing.md).
    for step in OnboardingStep.allCases {
      let text = [step.title, step.instruction(dominant: "left"), step.waiting, step.celebration].joined(separator: " ")
      XCTAssertFalse(text.localizedCaseInsensitiveContains("tilt brush"), "\(step)")
    }
  }

  func testModelStartsWithTheTourAndAutomationFlagsAreHonoured() {
    let suite = "plume.tests.onboarding.model.\(UUID().uuidString)"
    let store = UserDefaults(suiteName: suite)!
    addTeardownBlock { store.removePersistentDomain(forName: suite) }
    let model = AppModel(defaults: store)
    // The test process has no -PlumeAutoEnter etc., so a fresh store means a first launch.
    XCTAssertEqual(model.onboarding.phase, .welcome)
    XCTAssertEqual(model.onboardingSignals.strokeCount, 0)
    XCTAssertFalse(model.onboardingSignals.spaceOpen)
    XCTAssertEqual(model.onboardingSignals.scene, model.environments.selected)
  }
}
