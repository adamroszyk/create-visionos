import XCTest
import simd
@testable import PlumeUI
import PlumeInput
import PlumeMath

/// The hand palette end to end on synthetic hands: raise the left hand, point with the right one, pinch to confirm.
/// The claim rule ("a pinch on the palette never paints") is asserted at the frame the pinch begins.
final class PaletteSystemTests: XCTestCase {
  let guids = (0 ..< 20).map { _ in UUID() }

  /// Drives a `PaletteSystem` at 90 Hz with a left (carrying) and a right (pointing) hand.
  struct Rig {
    var system = PaletteSystem()
    var detector = HysteresisDetector(config: .pinch, lowerEngages: true)
    var t = 0.0
    var scene: PaletteScene?
    var actions: [PaletteAction] = []
    /// `claimsPinch` at every frame where the pinch began.
    var claimsAtBegan: [Bool] = []
    var lastOut: PaletteFrameOutput?
    var carrierFrame = HandFixtures.raisedLeft()

    init(guids: [UUID], configure: (inout PaletteModelState) -> Void = { _ in }) {
      var m = PaletteModelState()
      m.brushes = guids.enumerated().map { PaletteBrush(guid: $1, name: "Brush \($0)") }
      m.selectedBrush = guids.first
      m.swatches = (0 ..< 8).map { SIMD4(Float($0) / 8, 0.5, 0.5, 1) }
      configure(&m)
      system.setModel(m)
    }

    var carrier: HandPose { HandFixtures.canonical(.left, frame: carrierFrame) }

    /// A right hand whose index tip is at `tip` (world) and that pinches or not. The wrist is placed so the
    /// fixture's extended index finger ends at the tip.
    static func pointer(tip: Vec3, pinching: Bool, tracked: Bool = true) -> HandPose {
      let along = Vec3(0, 0, -1), lateral = Vec3(0, 1, 0)
      let wrist = tip - along * 0.165 - lateral * 0.02
      return HandFixtures.canonical(.right, frame: HandFixtures.Frame(wrist: wrist, along: along, lateral: lateral),
                                    pinch: pinching, tracked: tracked)
    }

    @discardableResult
    mutating func step(tip: Vec3?, pinching: Bool = false, carrier: HandPose? = nil, signals: [UISignal] = [],
                       carrierTracked: Bool = true) -> PaletteFrameOutput {
      t += 1.0 / 90
      let hand = tip.map { Self.pointer(tip: $0, pinching: pinching) }
      let phase = detector.update(value: hand?.pinchDistance, time: t)
      var stamped = signals
      for i in stamped.indices { stamped[i].time = t }
      let c = carrier ?? (carrierTracked ? self.carrier : nil)
      let out = system.update(PaletteFrameInput(time: t, head: HandFixtures.head, carrier: c, pointer: hand, pinch: phase,
                                                signals: stamped))
      if phase == .began { claimsAtBegan.append(out.claimsPinch) }
      scene = out.scene ?? scene
      actions += out.actions
      lastOut = out
      return out
    }

    /// Holds the pointer away from the palette for `seconds` (raising the carrier hand until the palette shows).
    mutating func raise(seconds: Double = 0.7) {
      for _ in 0 ..< Int(seconds * 90) { step(tip: nil) }
    }

    /// World position of a point in the panel's local frame (`z` in front of the plane).
    func world(_ local: Vec2, z: Float) -> Vec3 {
      scene!.pose.multiplyPoint(Vec3(local.x, local.y, z))
    }

    func control(_ predicate: (PlumeUI.UIControl) -> Bool) -> PlumeUI.UIControl {
      system.layout.controls.first(where: predicate)!
    }

    mutating func hover(_ local: Vec2, z: Float = 0.03, seconds: Double = 0.25) {
      for _ in 0 ..< Int(seconds * 90) { step(tip: world(local, z: z)) }
    }

    /// Pinches (a few frames to close), holds, opens, with the fingertip fixed at `local`.
    mutating func pinchHold(at local: Vec2, z: Float = 0.03, hold: Double = 0.2) {
      for _ in 0 ..< Int(hold * 90) { step(tip: world(local, z: z), pinching: true) }
    }

    mutating func release(at local: Vec2, z: Float = 0.03) {
      for _ in 0 ..< 6 { step(tip: world(local, z: z), pinching: false) }
    }
  }

  func testPaletteAppearsOnTheRaisedWristAndHidesWhenLowered() {
    var rig = Rig(guids: guids)
    rig.step(tip: nil)
    XCTAssertNil(rig.scene, "hidden at first")
    rig.raise()
    XCTAssertNotNil(rig.scene)
    XCTAssertTrue(rig.scene!.interactive)
    XCTAssertEqual(rig.scene!.alpha, 1, accuracy: 1e-5)
    rig.carrierFrame = HandFixtures.loweredLeft()
    for _ in 0 ..< 90 { rig.step(tip: nil) }
    XCTAssertNil(rig.lastOut?.scene, "hidden again after the hand is lowered")
  }

  func testPointAndPinchClicksTheHoveredBrush() {
    var rig = Rig(guids: guids)
    rig.raise()
    let target = rig.control { if case .selectBrush(let g)? = $0.action { return g == self.guids[2] }; return false }
    rig.hover(target.rect.center)
    XCTAssertEqual(rig.scene?.hover, target.id, "the control under the fingertip highlights")
    rig.pinchHold(at: target.rect.center)
    XCTAssertEqual(rig.scene?.pressed, target.id)
    XCTAssertTrue(rig.actions.isEmpty, "nothing happens until the pinch is released")
    rig.release(at: target.rect.center)
    XCTAssertEqual(rig.actions, [.selectBrush(guids[2])])
    XCTAssertEqual(rig.claimsAtBegan, [true], "the pinch that confirmed the control never starts a stroke")
  }

  func testPinchOnThePanelBodyIsClaimedAndDoesNothing() {
    var rig = Rig(guids: guids)
    rig.raise()
    // The gap between the tab bar and the grid: inside the panel, on no control.
    let gap = Vec2(0, rig.system.layout.size.y / 2 - 0.0005)
    rig.hover(gap, seconds: 0.2)
    rig.pinchHold(at: gap)
    rig.release(at: gap)
    XCTAssertEqual(rig.claimsAtBegan, [true])
    XCTAssertTrue(rig.actions.isEmpty)
  }

  func testPinchAwayFromThePaletteIsNotClaimed() {
    var rig = Rig(guids: guids)
    rig.raise()
    let far = rig.scene!.pose.translation + Vec3(0.35, 0.05, 0.3)
    for _ in 0 ..< 20 { rig.step(tip: far) }
    for _ in 0 ..< 20 { rig.step(tip: far, pinching: true) }
    XCTAssertEqual(rig.claimsAtBegan, [false], "painting elsewhere is unaffected")
    XCTAssertTrue(rig.actions.isEmpty)
  }

  func testPinchFarInFrontOfThePanelIsNotClaimed() {
    var rig = Rig(guids: guids)
    rig.raise()
    // Right over a control but 15 cm in front of the panel: that is a stroke in the air.
    let c = rig.system.layout.controls.first { $0.kind == .button }!.rect.center
    for _ in 0 ..< 20 { rig.step(tip: rig.world(c, z: 0.15)) }
    for _ in 0 ..< 20 { rig.step(tip: rig.world(c, z: 0.15), pinching: true) }
    XCTAssertEqual(rig.claimsAtBegan, [false])
  }

  func testHiddenPaletteNeverClaims() {
    var rig = Rig(guids: guids)
    rig.carrierFrame = HandFixtures.loweredLeft()
    for _ in 0 ..< 30 { rig.step(tip: Vec3(0, 1.0, -0.4)) }
    for _ in 0 ..< 30 { rig.step(tip: Vec3(0, 1.0, -0.4), pinching: true) }
    XCTAssertEqual(rig.claimsAtBegan, [false])
    XCTAssertNil(rig.scene)
  }

  func testDriftingOffTheControlWhileHoldingCancelsTheClick() {
    var rig = Rig(guids: guids)
    rig.raise()
    let target = rig.control { if case .selectBrush(let g)? = $0.action { return g == self.guids[1] }; return false }
    rig.hover(target.rect.center)
    rig.pinchHold(at: target.rect.center, hold: 0.1)
    // Slide 5 cm down while pinching (14 mm to the control's edge + 20 mm slide-off tolerance): the press cancels.
    let away = target.rect.center + Vec2(0, -0.05)
    for _ in 0 ..< 10 { rig.step(tip: rig.world(away, z: 0.03), pinching: true) }
    rig.release(at: away)
    XCTAssertTrue(rig.actions.isEmpty)
  }

  func testChevronTurnsThePageWithoutAnAppAction() {
    var rig = Rig(guids: guids)
    rig.raise()
    let next = rig.control { $0.icon == "ui.page.next" }
    let firstBefore = rig.system.layout.controls.first { if case .selectBrush = $0.action { return true }; return false }!.action
    rig.hover(next.rect.center)
    rig.pinchHold(at: next.rect.center)
    rig.release(at: next.rect.center)
    let firstAfter = rig.system.layout.controls.first { if case .selectBrush = $0.action { return true }; return false }!.action
    XCTAssertNotEqual(firstBefore, firstAfter, "the grid shows the next page")
    XCTAssertTrue(rig.actions.isEmpty, "paging is the palette's own business")
    XCTAssertGreaterThan(rig.system.surfaceRevision, 1)
  }

  func testSidewaysDragOfAHeldPinchSwipesToTheNextPageAndDoesNotClickTheBrush() {
    var rig = Rig(guids: guids)
    rig.raise()
    let target = rig.control { if case .selectBrush = $0.action { return true }; return false }
    let first = rig.system.layout.controls.first { if case .selectBrush = $0.action { return true }; return false }!.action
    let start = target.rect.center
    rig.hover(start)
    rig.pinchHold(at: start, hold: 0.1)
    // Drag left (content follows the hand) by 6 cm.
    for i in 1 ... 20 {
      let p = start + Vec2(-0.06 * Float(i) / 20, 0)
      rig.step(tip: rig.world(p, z: 0.03), pinching: true)
    }
    rig.release(at: start + Vec2(-0.06, 0))
    XCTAssertTrue(rig.actions.isEmpty, "a swipe is not a click")
    let now = rig.system.layout.controls.first { if case .selectBrush = $0.action { return true }; return false }!.action
    XCTAssertNotEqual(first, now, "swiped to the next page")
  }

  func testSwipingPastTheLastBrushPageMovesToTheColourTab() {
    var rig = Rig(guids: Array(guids.prefix(6)))      // one page of brushes
    rig.raise()
    let target = rig.control { if case .selectBrush = $0.action { return true }; return false }
    let start = target.rect.center
    rig.hover(start)
    rig.pinchHold(at: start, hold: 0.1)
    for i in 1 ... 20 { rig.step(tip: rig.world(start + Vec2(-0.05 * Float(i) / 20, 0), z: 0.03), pinching: true) }
    rig.release(at: start + Vec2(-0.05, 0))
    XCTAssertEqual(rig.system.tab, .color)
  }

  func testTabClickSwitchesTheTab() {
    var rig = Rig(guids: guids)
    rig.raise()
    let tools = rig.control { $0.kind == .tab(.tools) }
    rig.hover(tools.rect.center)
    rig.pinchHold(at: tools.rect.center)
    rig.release(at: tools.rect.center)
    XCTAssertEqual(rig.system.tab, .tools)
    XCTAssertEqual(rig.scene?.tab ?? .tools, .tools)
  }

  func testSizeSliderFollowsThePinchAndReportsValues() {
    var rig = Rig(guids: guids)
    rig.raise()
    let slider = rig.control { if case .slider(horizontal: true) = $0.kind { return true }; return false }
    // Where the knob sits for 10% and 90%: the pinch point follows the knob, not the control's edges.
    let left = Vec2(PaletteVisuals.sliderKnobX(slider.rect, value: 0.1), slider.rect.center.y)
    let right = Vec2(PaletteVisuals.sliderKnobX(slider.rect, value: 0.9), slider.rect.center.y)
    rig.hover(left)
    rig.pinchHold(at: left, hold: 0.1)
    for i in 1 ... 30 {
      let k = Float(i) / 30
      rig.step(tip: rig.world(left + (right - left) * k, z: 0.03), pinching: true)
    }
    rig.release(at: right)
    let sizes = rig.actions.compactMap { if case .setSize01(let v) = $0 { return v } else { return nil } }
    XCTAssertGreaterThan(sizes.count, 5)
    XCTAssertEqual(sizes.first!, 0.1, accuracy: 0.05)
    XCTAssertEqual(sizes.last!, 0.9, accuracy: 0.05)
    XCTAssertEqual(sizes, sizes.sorted(), "dragging right only grows the size")
    XCTAssertEqual(rig.scene!.sizeKnob, 0.9, accuracy: 0.05, "the knob stays where it was dragged until the model catches up")
  }

  func testColourFieldSetsSaturationAndValueKeepingTheHue() {
    var rig = Rig(guids: guids)
    var m = rig.system.model
    m.color = SIMD4(0.2, 0.2, 0.9, 1)
    rig.system.setModel(m)
    rig.raise()
    // Move to the colour tab by a click.
    let tab = rig.control { $0.kind == .tab(.color) }
    rig.hover(tab.rect.center); rig.pinchHold(at: tab.rect.center); rig.release(at: tab.rect.center)
    for _ in 0 ..< 30 { rig.step(tip: nil) }
    let field = rig.control { $0.kind == .colorField }
    let p = field.rect.center + Vec2(field.rect.size.x * 0.4, field.rect.size.y * 0.4)   // saturated and bright
    rig.actions.removeAll()
    rig.hover(p); rig.pinchHold(at: p, hold: 0.1); rig.release(at: p)
    guard case .setColor(let c)? = rig.actions.last else { return XCTFail("no colour action: \(rig.actions)") }
    let rgb = PaletteColor.rgb(fromRGBA8: c)
    let hsv = PaletteColor.hsv(fromRGB: rgb)
    let startHue = PaletteColor.hsv(fromRGB: SIMD3(0.2, 0.2, 0.9)).x
    XCTAssertEqual(hsv.x, startHue, accuracy: 0.02)
    XCTAssertEqual(hsv.y, 0.9, accuracy: 0.1)
    XCTAssertEqual(hsv.z, 0.9, accuracy: 0.1)
  }

  func testHoldingUndoRepeats() {
    var rig = Rig(guids: guids) { $0.canUndo = true }
    rig.raise()
    let undo = rig.control { $0.action == .undo }
    rig.hover(undo.rect.center)
    rig.pinchHold(at: undo.rect.center, hold: 1.2)
    rig.release(at: undo.rect.center)
    let undos = rig.actions.filter { $0 == .undo }.count
    XCTAssertGreaterThanOrEqual(undos, 4, "0.5 s delay then every 0.12 s over 1.2 s")
    XCTAssertLessThanOrEqual(undos, 8)
  }

  func testQuickPinchOnUndoClicksOnce() {
    var rig = Rig(guids: guids)
    rig.raise()
    let undo = rig.control { $0.action == .undo }
    rig.hover(undo.rect.center)
    rig.pinchHold(at: undo.rect.center, hold: 0.15)
    rig.release(at: undo.rect.center)
    XCTAssertEqual(rig.actions.filter { $0 == .undo }.count, 1)
  }

  func testUnavailableControlsAreInertButStillClaimThePinch() {
    var rig = Rig(guids: guids) { $0.unavailable = [.setTool(.erase), .toggleMirror] }
    rig.raise()
    let tools = rig.control { $0.kind == .tab(.tools) }
    rig.hover(tools.rect.center); rig.pinchHold(at: tools.rect.center); rig.release(at: tools.rect.center)
    for _ in 0 ..< 30 { rig.step(tip: nil) }
    let eraser = rig.control { $0.action == .setTool(.erase) }
    XCTAssertFalse(eraser.isEnabled)
    rig.actions.removeAll(); rig.claimsAtBegan.removeAll()
    rig.hover(eraser.rect.center); rig.pinchHold(at: eraser.rect.center); rig.release(at: eraser.rect.center)
    XCTAssertTrue(rig.actions.isEmpty)
    XCTAssertEqual(rig.claimsAtBegan, [true])
  }

  func testPokeStillClicksWithoutAPinch() {
    var rig = Rig(guids: guids)
    rig.raise()
    let target = rig.control { if case .selectBrush(let g)? = $0.action { return g == self.guids[3] }; return false }
    for z: Float in [0.05, 0.03, 0.02, 0.012, 0.006, 0.0, -0.002, -0.002, 0.004, 0.009, 0.015, 0.03] {
      for _ in 0 ..< 3 { rig.step(tip: rig.world(target.rect.center, z: z)) }
    }
    XCTAssertEqual(rig.actions, [.selectBrush(guids[3])])
  }

  // MARK: Gaze

  func gazeSignal(_ phase: UISignal.Phase, at local: Vec2, rig: Rig, device: Vec3 = Vec3(0, 1.0, -0.3)) -> UISignal {
    let target = rig.world(local, z: 0)
    let origin = HandFixtures.head.position
    return UISignal(source: .layer, phase: phase, chirality: .right, ray: UIRay(origin: origin, direction: target - origin),
                    devicePosition: device)
  }

  func testGazePinchOnAControlClicksItAndClaimsTheLayerPinch() {
    var rig = Rig(guids: guids)
    rig.raise()
    let target = rig.control { if case .selectBrush(let g)? = $0.action { return g == self.guids[4] }; return false }
    // The right hand rests low and far: this pinch is gaze + pinch, not a point.
    let rest = Vec3(0.3, 0.7, -0.2)
    let out = rig.step(tip: rest, signals: [gazeSignal(.began, at: target.rect.center, rig: rig)])
    XCTAssertTrue(out.signals[0].claimedByUI, "the layer pinch landed on the palette")
    XCTAssertTrue(out.claimsPinch)
    XCTAssertEqual(rig.scene?.pressed, target.id)
    XCTAssertTrue(rig.actions.isEmpty)
    for _ in 0 ..< 5 { rig.step(tip: rest, signals: [gazeSignal(.active, at: target.rect.center, rig: rig)]) }
    rig.step(tip: rest, signals: [gazeSignal(.ended, at: target.rect.center, rig: rig)])
    XCTAssertEqual(rig.actions, [.selectBrush(guids[4])])
  }

  func testGazePinchBesideThePanelButWithinMarginIsClaimedNotClicked() {
    var rig = Rig(guids: guids)
    rig.raise()
    let beside = Vec2(rig.system.layout.size.x / 2 + 0.015, 0)
    let out = rig.step(tip: Vec3(0.3, 0.7, -0.2), signals: [gazeSignal(.began, at: beside, rig: rig)])
    XCTAssertTrue(out.signals[0].claimedByUI)
    rig.step(tip: Vec3(0.3, 0.7, -0.2), signals: [gazeSignal(.ended, at: beside, rig: rig)])
    XCTAssertTrue(rig.actions.isEmpty)
  }

  func testGazePinchAwayFromThePanelIsNotClaimed() {
    var rig = Rig(guids: guids)
    rig.raise()
    var far = gazeSignal(.began, at: .zero, rig: rig)
    far.ray = UIRay(origin: HandFixtures.head.position, direction: Vec3(0.6, -0.1, -1))
    let out = rig.step(tip: Vec3(0.3, 0.7, -0.2), signals: [far])
    XCTAssertFalse(out.signals[0].claimedByUI)
    XCTAssertFalse(out.claimsPinch)
  }

  func testGazeAndPointPinchDoNotClickTwice() {
    var rig = Rig(guids: guids)
    rig.raise()
    let target = rig.control { if case .selectBrush(let g)? = $0.action { return g == self.guids[5] }; return false }
    rig.hover(target.rect.center)
    // The hand pinch begins first (point and pinch); the system's pinch for the same gesture follows with a gaze ray.
    rig.step(tip: rig.world(target.rect.center, z: 0.03), pinching: true)
    for _ in 0 ..< 4 { rig.step(tip: rig.world(target.rect.center, z: 0.03), pinching: true) }
    rig.step(tip: rig.world(target.rect.center, z: 0.03), pinching: true,
             signals: [gazeSignal(.began, at: target.rect.center, rig: rig)])
    for _ in 0 ..< 5 { rig.step(tip: rig.world(target.rect.center, z: 0.03), pinching: true) }
    rig.step(tip: rig.world(target.rect.center, z: 0.03), pinching: true,
             signals: [gazeSignal(.ended, at: target.rect.center, rig: rig)])
    rig.release(at: target.rect.center)
    XCTAssertEqual(rig.actions, [.selectBrush(guids[5])], "one pinch, one click")
  }

  // MARK: Model

  func testChoosingABrushElsewhereTurnsThePageToIt() {
    var rig = Rig(guids: guids)
    let last = guids.last!
    var m = rig.system.model
    m.selectedBrush = last
    rig.system.setModel(m)
    let shown = rig.system.layout.controls.contains { $0.action == .selectBrush(last) }
    XCTAssertTrue(shown, "the palette shows the selected brush")
  }

  func testPageTheUserTurnedToIsNotUndoneByTheModelEchoingTheirOwnChoice() {
    var rig = Rig(guids: guids)
    rig.raise()
    let target = rig.control { if case .selectBrush(let g)? = $0.action { return g == self.guids[1] }; return false }
    rig.hover(target.rect.center); rig.pinchHold(at: target.rect.center); rig.release(at: target.rect.center)
    XCTAssertEqual(rig.actions, [.selectBrush(guids[1])])
    // The user turns to the next page before the app echoes the selection back.
    let next = rig.control { $0.icon == "ui.page.next" }
    rig.hover(next.rect.center); rig.pinchHold(at: next.rect.center); rig.release(at: next.rect.center)
    var m = rig.system.model
    m.selectedBrush = guids[1]
    rig.system.setModel(m)
    XCTAssertFalse(rig.system.layout.controls.contains { $0.action == .selectBrush(guids[1]) },
                   "still on the page the user turned to")
  }

  func testSurfaceRevisionChangesOnlyWhenTheTextureNeedsRedrawing() {
    var rig = Rig(guids: guids)
    let r0 = rig.system.surfaceRevision
    var m = rig.system.model
    m.size01 = 0.8                                  // the size knob is drawn by the GPU, not the texture
    rig.system.setModel(m)
    XCTAssertEqual(rig.system.surfaceRevision, r0)
    m.canUndo = true
    rig.system.setModel(m)
    XCTAssertGreaterThan(rig.system.surfaceRevision, r0)
    let r1 = rig.system.surfaceRevision
    m.color = SIMD4(1, 0, 0, 1)
    rig.system.setModel(m)
    XCTAssertGreaterThan(rig.system.surfaceRevision, r1)
  }

  func testLeftHandedPaintersGetTheMirroredLayout() {
    // Layout flag only here; the carrier choice is the caller's (it passes the non-dominant hand).
    let rig = Rig(guids: guids) { $0.leftHanded = true }
    let undo = rig.system.layout.controls.first { $0.action == .undo }!
    XCTAssertGreaterThan(undo.rect.center.x, 0, "Undo moves to the dominant (right) side for a left-handed painter")
  }
}
