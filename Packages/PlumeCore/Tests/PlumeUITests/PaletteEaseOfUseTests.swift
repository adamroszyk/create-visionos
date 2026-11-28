import XCTest
import simd
@testable import PlumeUI
import PlumeInput
import PlumeMath

/// "Sometimes it is hard to press the button": direct touch, point and pinch, and gaze and pinch all have to forgive what
/// hands and eyes do: no surface to feel, a few millimetres of tracking noise, a fingertip that drifts while the fingers
/// close, and a panel that moved between the pinch and the moment the app hears about it.
final class PaletteEaseOfUseTests: XCTestCase {
  let tuning = PaletteTuning()
  let panel = TrTransform.TR(Vec3(0, 1.0, -0.45), .identity)

  func layout(_ tab: PaletteTab = .brushes) -> PaletteLayout {
    var input = PaletteLayoutInput()
    input.tab = tab
    input.brushes = (0 ..< 30).map { (UUID(), "Brush \($0)") }
    return PaletteLayout.build(input, tuning: tuning)
  }

  func world(_ local: Vec2, z: Float) -> Vec3 { panel.multiplyPoint(Vec3(local.x, local.y, z)) }

  func clicks(_ events: [PaletteEvent]) -> [Int] {
    events.compactMap { if case .click(let id) = $0 { return id } else { return nil } }
  }

  // MARK: Direct touch

  func testATapThatNeverReachesThePlaneStillPresses() {
    // The fingertip stops 5 mm short of the plane (tracking never sees it go through) and backs off: a click.
    let l = layout()
    let target = l.controls.first { $0.kind == .button && $0.isEnabled }!
    var d = PokeDetector(tuning: tuning)
    var events: [PaletteEvent] = []
    var t = 0.0
    for z: Float in [0.06, 0.04, 0.025, 0.012, 0.005, 0.005, 0.012, 0.02, 0.03] {
      events += d.update(fingertip: world(target.rect.center, z: z), panel: panel, layout: l, interactive: true, time: t)
      t += 1.0 / 90
    }
    XCTAssertEqual(clicks(events), [target.id])
  }

  func testATapWithFourMillimetresOfTrackingNoiseClicksOnceOnTheRightControl() {
    let l = layout()
    for target in l.controls where target.kind == .button && target.isEnabled {
      var d = PokeDetector(tuning: tuning)
      var events: [PaletteEvent] = []
      var t = 0.0
      let depths: [Float] = [0.06, 0.04, 0.02, 0.008, 0.004, 0.0, -0.004, 0.002, -0.002, 0.006, 0.016, 0.03]
      for (i, z) in depths.enumerated() {
        let jitter = Vec2(0.004 * Float((i % 3) - 1), -0.004 * Float(((i + 1) % 3) - 1))
        events += d.update(fingertip: world(target.rect.center + jitter, z: z), panel: panel, layout: l, interactive: true, time: t)
        t += 1.0 / 90
      }
      XCTAssertEqual(clicks(events), [target.id], target.accessibilityLabel)
    }
  }

  func testPressingThenWigglingBeforeLettingGoDoesNotCancelTheClick() {
    let l = layout()
    let target = l.controls.first { $0.kind == .button && $0.isEnabled }!
    var d = PokeDetector(tuning: tuning)
    var events: [PaletteEvent] = []
    var t = 0.0
    // In, then 11 mm sideways while pressed (inside the 14 mm tolerance beyond the edge), then out.
    let path: [(Vec2, Float)] = [(.zero, 0.04), (.zero, 0.02), (.zero, 0.004), (Vec2(0.011 + 0.014, 0), 0.0),
                                 (Vec2(0.011 + 0.014, 0), 0.0), (.zero, 0.0), (.zero, 0.02), (.zero, 0.03)]
    for (offset, z) in path {
      events += d.update(fingertip: world(target.rect.center + offset, z: z), panel: panel, layout: l, interactive: true, time: t)
      t += 1.0 / 90
    }
    XCTAssertEqual(clicks(events), [target.id])
  }

  // MARK: Point and pinch

  func pinchSequence(_ p: inout PinchPointer, l: PaletteLayout, hover: Vec2, z: Float, driftTo: Vec2? = nil, t0: Double = 0)
    -> [PaletteEvent] {
    var events: [PaletteEvent] = []
    var t = t0
    for _ in 0 ..< 12 {   // hovering
      events += p.update(cursor: world(hover, z: z), pinchPoint: world(hover, z: z), pinch: .inactive, panel: panel, layout: l,
                         interactive: true, enabled: true, time: t)
      t += 1.0 / 90
    }
    let end = driftTo ?? hover
    for i in 0 ..< 10 {   // the fingers close: the fingertip drifts while the pinch point follows
      let k = Float(i) / 9
      let tip = hover + (end - hover) * k
      events += p.update(cursor: world(tip, z: z), pinchPoint: world(tip, z: z), pinch: i == 0 ? .began : .active, panel: panel,
                         layout: l, interactive: true, enabled: true, time: t)
      t += 1.0 / 90
    }
    events += p.update(cursor: world(end, z: z), pinchPoint: world(end, z: z), pinch: .ended, panel: panel, layout: l,
                       interactive: true, enabled: true, time: t)
    return events
  }

  func testPointingFromNineCentimetresAndPinchingIsClaimedAndClicks() {
    let l = layout()
    let target = l.controls.first { $0.kind == .button && $0.isEnabled }!
    var p = PinchPointer(tuning: tuning)
    let events = pinchSequence(&p, l: l, hover: target.rect.center, z: 0.085)
    XCTAssertEqual(clicks(events), [target.id])
  }

  func testPinchingFromTwelveCentimetresIsNotThePalettes() {
    let l = layout()
    let target = l.controls.first { $0.kind == .button && $0.isEnabled }!
    var p = PinchPointer(tuning: tuning)
    let events = pinchSequence(&p, l: l, hover: target.rect.center, z: 0.12)
    XCTAssertTrue(clicks(events).isEmpty)
    XCTAssertFalse(p.holding, "a pinch that far from the panel is a stroke")
  }

  func testTheTargetDoesNotJumpToANeighbourWhileTheFingersClose() {
    let l = layout()
    let brushes = l.controls.filter { if case .selectBrush = $0.action { return true } else { return false } }
    let a = brushes[0]
    let b = brushes[1]            // the next button to the right
    XCTAssertGreaterThan(b.rect.center.x, a.rect.center.x)
    var p = PinchPointer(tuning: tuning)
    // The fingertip drifts from the middle of A to 3 mm inside B while the fingers close.
    let into = b.rect.center.x - b.rect.size.x / 2 + 0.003
    let events = pinchSequence(&p, l: l, hover: a.rect.center, z: 0.03, driftTo: Vec2(into, a.rect.center.y))
    XCTAssertEqual(clicks(events), [a.id], "the control that was pointed at, not the one the fingertip slid onto")
  }

  func testAClearMoveToTheNeighbourDoesSwitchTheTarget() {
    let l = layout()
    let brushes = l.controls.filter { if case .selectBrush = $0.action { return true } else { return false } }
    let a = brushes[0], b = brushes[1]
    var p = PinchPointer(tuning: tuning)
    var events: [PaletteEvent] = []
    var t = 0.0
    for tipX in [a.rect.center.x, a.rect.center.x, b.rect.center.x, b.rect.center.x, b.rect.center.x] {
      events += p.update(cursor: world(Vec2(tipX, a.rect.center.y), z: 0.03), pinchPoint: nil, pinch: .inactive, panel: panel,
                         layout: l, interactive: true, enabled: true, time: t)
      t += 1.0 / 90
    }
    XCTAssertEqual(p.hover, b.id)
    _ = events
  }
}

/// Gaze and pinch when the hand that carries the panel moved between the pinch and the event.
final class PaletteGazeLatencyTests: XCTestCase {
  func testAGazePinchStillPicksTheControlThePanelHeldWhenThePinchHappened() {
    let guids = (0 ..< 20).map { _ in UUID() }
    var rig = PaletteSystemTests.Rig(guids: guids)
    rig.raise()
    let target = rig.control { if case .selectBrush(let g)? = $0.action { return g == guids[2] }; return false }
    // Where the control was when the user pinched.
    let aimed = rig.world(target.rect.center, z: 0)
    let origin = HandFixtures.head.position
    // The carrying hand swings 10 cm over the next 0.1 s (fast: the panel follows at up to 15 mm per frame), then the
    // event for the earlier pinch arrives: the panel is no longer where the user was looking.
    let start = HandFixtures.raisedLeft()
    for i in 0 ..< 9 {
      rig.carrierFrame = HandFixtures.Frame(wrist: start.wrist + Vec3(0, 0.10, 0) * Float(i + 1) / 9, along: start.along, lateral: start.lateral)
      rig.step(tip: Vec3(0.3, 0.7, -0.2))
    }
    let currentCenter = rig.world(target.rect.center, z: 0)
    XCTAssertGreaterThan(simd_distance(currentCenter, aimed), 0.02, "the panel really moved away from where the control was")
    var began = UISignal(source: .layer, phase: .began, chirality: .right,
                         ray: UIRay(origin: origin, direction: aimed - origin), devicePosition: Vec3(0, 1.0, -0.3))
    began.claimedByUI = false
    let out = rig.step(tip: Vec3(0.3, 0.7, -0.2), signals: [began])
    XCTAssertTrue(out.signals[0].claimedByUI)
    rig.step(tip: Vec3(0.3, 0.7, -0.2), signals: [UISignal(source: .layer, phase: .ended, chirality: .right)])
    XCTAssertEqual(rig.actions, [.selectBrush(guids[2])], "the control that was under the gaze, not its neighbour")
    XCTAssertGreaterThan(rig.system.lastGaze.poseAge, 0, "explained by an earlier pose of the panel")
  }
}
