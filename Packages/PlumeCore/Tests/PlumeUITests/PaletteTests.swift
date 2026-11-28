import XCTest
import simd
@testable import PlumeUI
import PlumeInput
import PlumeMath

/// Fixture tests from input-ui-tools-spec 5.7 (the Mac-side half of the palette gate).
final class PaletteVisibilityTests: XCTestCase {
  let head = HandFixtures.head

  /// Runs a sequence and returns the per-frame palette output.
  func run(_ c: inout PaletteController, _ seq: [(time: Double, frame: HandFixtures.Frame)],
           tracked: (Double) -> Bool = { _ in true }, interaction: (Double) -> PaletteInteractionState = { _ in PaletteInteractionState() },
           curl: Float = 0) -> [(Double, PaletteFrame)] {
    seq.map { step in
      let hand = HandFixtures.canonical(.left, frame: step.frame, curl: curl, tracked: tracked(step.time))
      return (step.time, c.update(hand: hand.isTracked ? hand : nil, head: head, interaction: interaction(step.time), time: step.time))
    }
  }

  func hold(_ f: HandFixtures.Frame, from t0: Double, duration: Double) -> [(time: Double, frame: HandFixtures.Frame)] {
    HandFixtures.sequence(from: f, to: f, duration: duration, start: t0)
  }

  func testRaisedPaletteHandSatisfiesShowConditions() {
    let c = PaletteController()
    let f = PaletteHandFrame(HandFixtures.canonical(.left, frame: HandFixtures.raisedLeft()))!
    XCTAssertTrue(c.conditionsHold(f, head: head, interaction: .init(), lenient: false))
    XCTAssertLessThan(simd_dot(f.palmNormal, Vec3(0, 1, 0)), 0.55)   // palm sideways, not up
    let lowered = PaletteHandFrame(HandFixtures.canonical(.left, frame: HandFixtures.loweredLeft()))!
    XCTAssertFalse(c.conditionsHold(lowered, head: head, interaction: .init(), lenient: false))
  }

  func testRaiseShowsAfterDwellAndNeverBefore() {
    var c = PaletteController()
    let seq = HandFixtures.sequence(from: HandFixtures.loweredLeft(), to: HandFixtures.raisedLeft(), duration: 0.5)
      + hold(HandFixtures.raisedLeft(), from: 0.51, duration: 0.6)
    let out = run(&c, seq)
    guard let firstShow = out.first(where: { $0.1.phase != .hidden }) else { return XCTFail("never shown") }
    // Conditions only hold near the end of the raise; showing must wait >= 120 ms after that.
    let firstHold = seq.first { s in
      let f = PaletteHandFrame(HandFixtures.canonical(.left, frame: s.frame))!
      return c.conditionsHold(f, head: head, interaction: .init(), lenient: false)
    }!.time
    XCTAssertGreaterThanOrEqual(firstShow.0 - firstHold, 0.119)
    XCTAssertEqual(out.last?.1.phase, .visible)
    XCTAssertEqual(out.last?.1.alpha, 1)
    // Show latency budget (P6): <= 300 ms after conditions hold, fully visible.
    let fullyVisible = out.first { $0.1.phase == .visible }!.0
    XCTAssertLessThanOrEqual(fullyVisible - firstHold, 0.30)
  }

  func testLowerHidesAfterDwellPlusFade() {
    var c = PaletteController()
    var out = run(&c, hold(HandFixtures.raisedLeft(), from: 0, duration: 0.5))
    XCTAssertEqual(out.last?.1.phase, .visible)
    out = run(&c, hold(HandFixtures.loweredLeft(), from: 0.51, duration: 0.6))
    let hiddenAt = out.first { $0.1.phase == .hidden }?.0
    XCTAssertNotNil(hiddenAt)
    XCTAssertGreaterThanOrEqual(hiddenAt! - 0.51, 0.25 + 0.16 - 0.02)
  }

  func testPalmUpHidesWithoutFlicker() {
    var c = PaletteController()
    _ = run(&c, hold(HandFixtures.raisedLeft(), from: 0, duration: 0.5))
    let up = HandFixtures.palmUp(HandFixtures.raisedLeft(), chirality: .left, amount: 1)
    let seq = HandFixtures.sequence(from: HandFixtures.raisedLeft(), to: up, duration: 0.4, start: 0.51)
      + hold(up, from: 0.92, duration: 0.6)
    let out = run(&c, seq)
    XCTAssertEqual(out.last?.1.phase, .hidden)
    // At most one visible -> hidden transition (no flicker).
    var transitions = 0
    var prev = PaletteVisibilityPhase.visible
    for (_, f) in out where f.phase != prev {
      if (prev == .visible && f.phase == .hiding) || (prev == .hiding && f.phase == .visible) { transitions += 1 }
      prev = f.phase
    }
    XCTAssertLessThanOrEqual(transitions, 1)
  }

  func testShortTrackingLossKeepsPaletteDimmedLongLossHides() {
    var c = PaletteController()
    _ = run(&c, hold(HandFixtures.raisedLeft(), from: 0, duration: 0.5))
    // 0.2 s gap: stays (faded to 50%), not hidden.
    var out = run(&c, hold(HandFixtures.raisedLeft(), from: 0.51, duration: 0.2), tracked: { _ in false })
    XCTAssertTrue(out.allSatisfy { $0.1.phase != .hidden })
    XCTAssertLessThanOrEqual(out.last!.1.alpha, 0.5)
    out = run(&c, hold(HandFixtures.raisedLeft(), from: 0.72, duration: 0.3))
    XCTAssertEqual(out.last?.1.alpha, 1)
    // 0.6 s gap: hides.
    out = run(&c, hold(HandFixtures.raisedLeft(), from: 1.03, duration: 0.6), tracked: { _ in false })
    XCTAssertEqual(out.last?.1.phase, .hidden)
  }

  func testReacquisitionAppearsAtNewPoseWithoutSliding() {
    var c = PaletteController()
    _ = run(&c, hold(HandFixtures.raisedLeft(), from: 0, duration: 0.5))
    _ = run(&c, hold(HandFixtures.raisedLeft(), from: 0.51, duration: 0.8), tracked: { _ in false })
    let moved = HandFixtures.raisedLeft(offset: Vec3(0.25, 0.05, 0))
    let out = run(&c, hold(moved, from: 1.4, duration: 0.5))
    let firstShown = out.first { $0.1.phase != .hidden && $0.1.pose != nil }!
    let target = c.anchor.targetPose(hand: PaletteHandFrame(HandFixtures.canonical(.left, frame: moved))!, head: head)
    XCTAssertLessThan(simd_distance(firstShown.1.pose!.translation, target.translation), 0.03)
  }

  func testFastMotionCapsDisplayedStepWithoutLatch() {
    var c = PaletteController()
    _ = run(&c, hold(HandFixtures.raisedLeft(), from: 0, duration: 0.5))
    let far = HandFixtures.raisedLeft(offset: Vec3(0.3, 0, 0))  // 1.5 m/s over 0.2 s
    let out = run(&c, HandFixtures.sequence(from: HandFixtures.raisedLeft(), to: far, duration: 0.2, start: 0.51))
    var prev: Vec3?
    for (_, f) in out {
      XCTAssertFalse(f.latched)
      if let p = f.pose?.translation, let q = prev { XCTAssertLessThanOrEqual(simd_distance(p, q), 0.0151) }
      prev = f.pose?.translation
    }
  }

  func testLatchFreezesPaletteDuringPinchJitter() {
    var c = PaletteController()
    _ = run(&c, hold(HandFixtures.raisedLeft(), from: 0, duration: 0.5))
    // Carrying-hand pinch moves the wrist by 12 mm while engaged.
    let jitter = HandFixtures.raisedLeft(offset: Vec3(0.012, -0.004, 0.003))
    let engaged: (Double) -> PaletteInteractionState = { _ in var s = PaletteInteractionState(); s.carryingHandPinching = true; return s }
    let out = run(&c, HandFixtures.sequence(from: HandFixtures.raisedLeft(), to: jitter, duration: 0.3, start: 0.51), interaction: engaged)
    let poses = out.compactMap { $0.1.pose?.translation }
    XCTAssertTrue(out.dropFirst().allSatisfy(\.1.latched))
    for p in poses.dropFirst(2) { XCTAssertEqual(simd_distance(p, poses[1]), 0, accuracy: 1e-6) }   // P4: 0 mm while latched
    // Release after quiet time: re-follow moves <= 5 mm per frame.
    let after = run(&c, hold(jitter, from: 0.82, duration: 0.6))
    XCTAssertFalse(after.last!.1.latched)
    var prev = poses.last!
    for (_, f) in after {
      if let p = f.pose?.translation { XCTAssertLessThanOrEqual(simd_distance(p, prev), 0.0051); prev = p }
    }
  }

  func testFistHidesPalette() {
    var c = PaletteController()
    _ = run(&c, hold(HandFixtures.raisedLeft(), from: 0, duration: 0.5))
    let out = run(&c, hold(HandFixtures.raisedLeft(), from: 0.51, duration: 0.6),
                  interaction: { _ in var s = PaletteInteractionState(); s.gripOrWorldGrab = true; return s })
    XCTAssertEqual(out.last?.1.phase, .hidden)
  }

  func testLeftHandedModeUsesRightHandAsCarrier() {
    var c = PaletteController()
    let right = HandFixtures.Frame(wrist: Vec3(0.12, 1.0, -0.32), along: Vec3(-0.25, 0.15, -1), lateral: Vec3(0, 1, 0))
    let out = HandFixtures.sequence(from: right, to: right, duration: 0.5).map { s in
      c.update(hand: HandFixtures.canonical(.right, frame: s.frame), head: head, interaction: .init(), time: s.time)
    }
    XCTAssertEqual(out.last?.phase, .visible)
    // Palette sits on the thumb side (above for a thumb-up hand), toward the head.
    XCTAssertGreaterThan(out.last!.pose!.translation.y, right.wrist.y)
  }
}

final class PaletteInteractionTests: XCTestCase {
  let tuning = PaletteTuning()
  let panel = TrTransform.TR(Vec3(0, 1.0, -0.45), .identity)   // facing +Z (toward the viewer at the origin)

  func layout(_ tab: PaletteTab = .tools, left: Bool = false, large: Bool = false) -> PaletteLayout {
    var input = PaletteLayoutInput()
    input.tab = tab
    input.leftHanded = left
    input.largeTargets = large
    input.brushes = (0 ..< 30).map { (UUID(), "Brush \($0)") }
    input.environments = (0 ..< 12).map { (UUID(), "Scene \($0)") }
    return PaletteLayout.build(input, tuning: large ? .largeTargets : tuning)
  }

  func worldPoint(_ local: Vec2, z: Float) -> Vec3 { panel.multiplyPoint(Vec3(local.x, local.y, z)) }

  /// Approach -> press -> release on a control, with optional lateral noise.
  func poke(_ d: inout PokeDetector, at p: Vec2, l: PaletteLayout, t0: Double, noise: Float = 0) -> [PaletteEvent] {
    var events: [PaletteEvent] = []
    var t = t0
    let depths: [Float] = [0.05, 0.03, 0.02, 0.012, 0.006, 0.0, -0.002, -0.002, 0.004, 0.009, 0.015, 0.03]
    for (i, z) in depths.enumerated() {
      let jitter = noise * Float(i % 3 - 1)
      events += d.update(fingertip: worldPoint(p + Vec2(jitter, -jitter), z: z), panel: panel, layout: l, interactive: true, time: t)
      t += 1.0 / 90
    }
    return events
  }

  func testEveryP0ActionKindIsOnThePaletteOrOrnamentOnly() {
    // Palette covers the core painting actions; the ornament (app) must cover all kinds (APP-08).
    let kinds = Set(PaletteTab.allCases.flatMap { layout($0).controls.compactMap { $0.action?.kind } })
    for k: PaletteActionKind in [.undo, .redo, .setTool, .toggleMirror, .recenter, .setImmersion, .selectBrush, .pickSwatch, .page, .pickEnvironment] {
      XCTAssertTrue(kinds.contains(k), "\(k) missing from palette")
    }
  }

  func testControlsDoNotOverlapAndMeetTargetSize() {
    for tab in PaletteTab.allCases {
      for large in [false, true] {
        let l = layout(tab, large: large)
        let fg = l.controls.filter { $0.kind != .background }
        // Every target >= the visionOS minimum (~20 mm at 0.45 m); buttons at full target size.
        for c in fg {
          let minSide = min(c.rect.size.x, c.rect.size.y)
          if case .slider(let horizontal) = c.kind, !horizontal { XCTAssertGreaterThanOrEqual(c.rect.size.x, 0.020); continue }
          XCTAssertGreaterThanOrEqual(minSide, 0.020 - 1e-5, "\(c.accessibilityLabel)")
          if c.kind == .button || c.kind == .toggle { XCTAssertGreaterThanOrEqual(minSide, (large ? 0.040 : 0.028) - 1e-5, "\(tab) \(c.accessibilityLabel)") }
        }
        for (i, a) in fg.enumerated() {
          for b in fg[(i + 1)...] {
            let overlapX = abs(a.rect.center.x - b.rect.center.x) < (a.rect.size.x + b.rect.size.x) / 2 - 1e-4
            let overlapY = abs(a.rect.center.y - b.rect.center.y) < (a.rect.size.y + b.rect.size.y) / 2 - 1e-4
            XCTAssertFalse(overlapX && overlapY, "\(tab) \(a.accessibilityLabel) overlaps \(b.accessibilityLabel)")
          }
          XCTAssertTrue(abs(a.rect.center.x) + a.rect.size.x / 2 <= l.size.x / 2 + 1e-4, "\(a.accessibilityLabel) outside panel")
          XCTAssertTrue(abs(a.rect.center.y) + a.rect.size.y / 2 <= l.size.y / 2 + 1e-4, "\(a.accessibilityLabel) outside panel (y)")
        }
      }
    }
  }

  func testPokeClicksIntendedControlAndNotNeighbors() {
    let l = layout(.tools)
    for target in l.controls where target.kind == .button || target.kind == .toggle {
      var d = PokeDetector(tuning: tuning)
      let events = poke(&d, at: target.rect.center, l: l, t0: 10, noise: 0.003)
      let clicks = events.compactMap { if case .click(let id) = $0 { return id } else { return nil } }
      XCTAssertEqual(clicks, [target.id], target.accessibilityLabel)
    }
  }

  func testSwipeThroughDoesNotPress() {
    let l = layout(.tools)
    var d = PokeDetector(tuning: tuning)
    var events: [PaletteEvent] = []
    // Fast lateral pass (1 m/s) through the plane.
    for i in 0 ..< 20 {
      let x = -0.06 + Float(i) * 0.011
      events += d.update(fingertip: worldPoint(Vec2(x, 0.0), z: 0.004 - Float(i) * 0.001), panel: panel, layout: l, interactive: true, time: Double(i) / 90)
    }
    XCTAssertFalse(events.contains { if case .click = $0 { return true }; return false })
  }

  func testDebouncePreventsDoubleClicks() {
    let l = layout(.tools)
    let target = l.controls.first { $0.action == .recenter }!
    var d = PokeDetector(tuning: tuning)
    let a = poke(&d, at: target.rect.center, l: l, t0: 0)
    let b = poke(&d, at: target.rect.center, l: l, t0: 0.135)   // starts within debounce window
    func clicks(_ e: [PaletteEvent]) -> Int { e.filter { if case .click = $0 { return true }; return false }.count }
    XCTAssertEqual(clicks(a), 1)
    XCTAssertEqual(clicks(b), 0)
  }

  func testPushingThroughTheButtonStillClicksWhenTheFingerComesBack() {
    // There is no surface to feel, so people overshoot: 4 cm through the panel and back is still a press.
    let l = layout(.tools)
    let target = l.controls.first { $0.action == .recenter }!
    var d = PokeDetector(tuning: tuning)
    var events: [PaletteEvent] = []
    var t = 0.0
    for z: Float in [0.03, 0.012, 0.0, -0.01, -0.03, -0.04, -0.04, -0.01, 0.02, 0.03] {
      events += d.update(fingertip: worldPoint(target.rect.center, z: z), panel: panel, layout: l, interactive: true, time: t)
      t += 1.0 / 90
    }
    XCTAssertTrue(events.contains(.click(controlID: target.id)))
    XCTAssertFalse(events.contains(.cancel(controlID: target.id)))
  }

  func testAFingerFarThroughThePanelCancels() {
    let l = layout(.tools)
    let target = l.controls.first { $0.action == .recenter }!
    var d = PokeDetector(tuning: tuning)
    var events: [PaletteEvent] = []
    var t = 0.0
    for z: Float in [0.03, 0.012, 0.0, -0.03, -0.1, -0.1, 0.03] {   // 10 cm behind the plane: not a press any more
      events += d.update(fingertip: worldPoint(target.rect.center, z: z), panel: panel, layout: l, interactive: true, time: t)
      t += 1.0 / 90
    }
    XCTAssertTrue(events.contains(.cancel(controlID: target.id)))
    XCTAssertFalse(events.contains(.click(controlID: target.id)))
  }

  func testSliderPokeEmitsValues() {
    let l = layout(.tools)
    let slider = l.controls.first { if case .slider = $0.kind { return true }; return false }!
    var d = PokeDetector(tuning: tuning)
    let right = slider.rect.center + Vec2(slider.rect.size.x * 0.4, 0)
    let events = poke(&d, at: right, l: l, t0: 0)
    let values = events.compactMap { if case .value(_, let v) = $0 { return v.x } else { return nil } }
    XCTAssertFalse(values.isEmpty)
    XCTAssertEqual(values.first!, 0.9, accuracy: 0.05)
  }

  func testGazePinchUsesAreaIDAndBackgroundNeverClicks() {
    let l = layout(.tools)
    var g = GazePinchHandler(tuning: tuning)
    let undo = l.controls.first { $0.action == .undo }!
    XCTAssertEqual(g.handle(phase: .began, controlID: undo.id, rayHit: nil, devicePose: nil, panel: panel, layout: l), [.press(controlID: undo.id)])
    XCTAssertEqual(g.handle(phase: .ended, controlID: nil, rayHit: nil, devicePose: nil, panel: panel, layout: l), [.click(controlID: undo.id)])
    // Background: claimed (the caller never paints) but no click.
    XCTAssertEqual(g.handle(phase: .began, controlID: 0, rayHit: nil, devicePose: nil, panel: panel, layout: l), [])
    XCTAssertEqual(g.handle(phase: .ended, controlID: nil, rayHit: nil, devicePose: nil, panel: panel, layout: l), [])
  }

  func testGazePinchSliderFollowsDeviceDeltas() {
    let l = layout(.tools)
    let slider = l.controls.first { if case .slider = $0.kind { return true }; return false }!
    var g = GazePinchHandler(tuning: tuning)
    _ = g.handle(phase: .began, controlID: slider.id, rayHit: slider.rect.center, devicePose: Vec3(0, 1, -0.3), panel: panel, layout: l)
    let e = g.handle(phase: .active, controlID: nil, rayHit: nil, devicePose: Vec3(0.02, 1, -0.3), panel: panel, layout: l)
    guard case .value(_, let v)? = e.first else { return XCTFail() }
    XCTAssertEqual(v.x, 0.5 + 0.02 * 1.5 / slider.rect.size.x, accuracy: 1e-4)
  }

  func testLeftHandedLayoutMirrorsUndoRedo() {
    let r = layout(.tools), lft = layout(.tools, left: true)
    let undoR = r.controls.first { $0.action == .undo }!.rect.center.x
    let undoL = lft.controls.first { $0.action == .undo }!.rect.center.x
    XCTAssertEqual(undoR, -undoL, accuracy: 1e-6)
  }

  func testRayHitAndTrackingAreaEncoding() {
    let hit = PaletteHit.ray(origin: Vec3(0.01, 1.02, 0), direction: Vec3(0, 0, -1), panel: panel, maxDistance: 3)
    XCTAssertEqual(hit!.x, 0.01, accuracy: 1e-5)
    XCTAssertNil(PaletteHit.ray(origin: Vec3(0, 1, -1), direction: Vec3(0, 0, -1), panel: panel, maxDistance: 3))
    let id = TrackingAreaID(surface: .palette, instance: 3, control: 42, generation: 7)
    XCTAssertEqual(id.surface, .palette)
    XCTAssertEqual(id.instance, 3)
    XCTAssertEqual(id.control, 42)
    XCTAssertEqual(id.generation, 7)
    var reg = TrackingAreaRegistry()
    for i in 1 ... 260 { reg.register(TrackingAreaID(surface: .widget, control: UInt32(i), generation: 1)) }
    XCTAssertEqual(reg.areas.count, TrackingAreaRegistry.budget)
    XCTAssertEqual(reg.refused, 10)
  }
}
