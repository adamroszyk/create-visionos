import XCTest
@testable import PlumeUI
import PlumeInput

/// "UI pinches never paint": the arbiter's verdict for a hand pinch given what the layer, the windows and the
/// palette report (input-ui-tools-spec 1.6, 5.5).
final class PinchArbiterTests: XCTestCase {
  let hz = 90.0

  func layer(_ phase: UISignal.Phase = .began, hand: Chirality? = .right, area: UInt64 = 0, at t: Double,
             claimed: Bool = false) -> UISignal {
    var s = UISignal(source: .layer, phase: phase, chirality: hand, trackingAreaID: area)
    s.time = t
    s.claimedByUI = claimed
    return s
  }

  func window(_ phase: UISignal.Phase = .began, hand: Chirality? = .right, at t: Double) -> UISignal {
    var s = UISignal(source: .window, phase: phase, chirality: hand)
    s.time = t
    return s
  }

  /// Runs frames from `t0` for `seconds`, with the hand pinch `.began` on the first frame and `.active` after.
  /// `signals(t)` supplies the events of each frame. Returns the verdict of every frame.
  func press(_ a: inout PinchArbiter, from t0: Double, seconds: Double, claimed: Bool = false,
             signals: (Double) -> [UISignal] = { _ in [] }) -> [(t: Double, verdict: PinchArbiter.Verdict)] {
    var out: [(Double, PinchArbiter.Verdict)] = []
    let n = Int(seconds * hz)
    for i in 0 ... n {
      let t = t0 + Double(i) / hz
      let v = a.update(time: t, phase: i == 0 ? .began : .active, hand: .right, claimedByUI: i == 0 && claimed,
                       signals: signals(t))
      out.append((t, v))
    }
    return out
  }

  func release(_ a: inout PinchArbiter, at t: Double) {
    a.update(time: t, phase: .ended, hand: .right, claimedByUI: false, signals: [])
    a.update(time: t + 1 / hz, phase: .inactive, hand: .right, claimedByUI: false, signals: [])
  }

  // MARK: System-confirmed

  func testLayerPinchAfterTheHandPinchConfirmsAndFlagsALateStart() {
    var a = PinchArbiter()
    let t0 = 1.0
    let frames = press(&a, from: t0, seconds: 0.3) { t in t >= t0 + 0.06 && t < t0 + 0.06 + 1 / 90 ? [self.layer(at: t)] : [] }
    XCTAssertEqual(frames.first?.verdict, .pending, "waits for the system pinch")
    let firstPaint = frames.first { $0.verdict == .paint }
    XCTAssertNotNil(firstPaint)
    XCTAssertEqual(firstPaint!.t - t0, 0.06, accuracy: 0.015)
    XCTAssertTrue(a.confirmedLate, "the stroke has to start from pose history")
    XCTAssertEqual(a.counters.painted, 1)
    XCTAssertEqual(a.counters.lastConfirmLag!, 0.06, accuracy: 0.015)
    XCTAssertEqual(frames.last?.verdict, .paint)
  }

  func testLayerPinchJustBeforeTheHandPinchPaintsAtOnce() {
    var a = PinchArbiter()
    let t0 = 2.0
    let v = a.update(time: t0, phase: .began, hand: .right, claimedByUI: false, signals: [layer(at: t0 - 0.05)])
    XCTAssertEqual(v, .paint)
    XCTAssertFalse(a.confirmedLate)
  }

  func testNoLayerPinchMeansTheSystemSentItElsewhere() {
    var a = PinchArbiter()
    let frames = press(&a, from: 3.0, seconds: 0.5)
    XCTAssertEqual(frames.first?.verdict, .pending)
    XCTAssertEqual(frames.last?.verdict, .blocked(.noSystemPinch))
    XCTAssertFalse(frames.contains { $0.verdict == .paint }, "a pinch on a window or system control never paints")
    // It blocks no earlier than the confirm timeout.
    let blockedAt = frames.first { $0.verdict.isBlocked }!.t
    XCTAssertGreaterThanOrEqual(blockedAt - 3.0, a.config.confirmTimeout - 1 / 90.0)
    XCTAssertEqual(a.counters.blockedNoSystemPinch, 1)
  }

  func testAStaleLayerPinchDoesNotConfirmALaterHandPinch() {
    var a = PinchArbiter()
    // A stroke's layer pinch 0.3 s ago, a new hand pinch now with no new layer pinch: this is a window click.
    let v = a.update(time: 5.0, phase: .began, hand: .right, claimedByUI: false, signals: [layer(at: 4.7)])
    XCTAssertEqual(v, .pending)
  }

  func testALayerPinchConfirmsOnlyOnePress() {
    var a = PinchArbiter()
    _ = press(&a, from: 6.0, seconds: 0.2) { t in t == 6.0 ? [self.layer(at: t)] : [] }
    XCTAssertEqual(a.verdict, .paint)
    release(&a, at: 6.3)
    // The next hand pinch, 0.1 s later, has no layer pinch of its own.
    let again = press(&a, from: 6.4, seconds: 0.4)
    XCTAssertEqual(again.last?.verdict, .blocked(.noSystemPinch))
  }

  func testLayerPinchOfTheOtherHandDoesNotConfirm() {
    var a = PinchArbiter()
    let frames = press(&a, from: 7.0, seconds: 0.4) { t in t == 7.0 ? [self.layer(hand: .left, at: t)] : [] }
    XCTAssertEqual(frames.last?.verdict, .blocked(.noSystemPinch))
  }

  func testLayerPinchWithUnknownHandConfirms() {
    var a = PinchArbiter()
    let frames = press(&a, from: 8.0, seconds: 0.2) { t in t == 8.0 ? [self.layer(hand: nil, at: t)] : [] }
    XCTAssertEqual(frames.last?.verdict, .paint)
  }

  func testTrackingAreaPinchIsUI() {
    var a = PinchArbiter()
    let frames = press(&a, from: 9.0, seconds: 0.3) { t in t == 9.0 ? [self.layer(area: 42, at: t)] : [] }
    XCTAssertEqual(frames.last?.verdict, .blocked(.trackingArea))
    XCTAssertEqual(a.counters.painted, 0)
  }

  func testPalettePinchClaimedByGazeRayIsUI() {
    var a = PinchArbiter()
    let frames = press(&a, from: 10.0, seconds: 0.3) { t in t == 10.0 ? [self.layer(at: t, claimed: true)] : [] }
    XCTAssertEqual(frames.last?.verdict, .blocked(.trackingArea))
  }

  func testPaletteClaimBlocksAtOnce() {
    var a = PinchArbiter()
    let frames = press(&a, from: 11.0, seconds: 0.3, claimed: true) { t in t == 11.0 ? [self.layer(at: t)] : [] }
    XCTAssertEqual(frames.first?.verdict, .blocked(.palette), "no waiting: the fingertip is on the palette")
    XCTAssertEqual(frames.last?.verdict, .blocked(.palette))
    XCTAssertEqual(a.counters.blockedPalette, 1)
  }

  func testWindowPinchBlocksAPendingPress() {
    var a = PinchArbiter()
    // The hand pinch engages first, the window's pinch follows 70 ms later.
    let frames = press(&a, from: 12.0, seconds: 0.3) { t in
      abs(t - 12.07) < 0.006 ? [self.window(at: t)] : []
    }
    XCTAssertFalse(frames.contains { $0.verdict == .paint })
    XCTAssertEqual(frames.last?.verdict, .blocked(.window))
  }

  func testWindowPinchBeforeTheHandPinchBlocksAtOnce() {
    var a = PinchArbiter()
    let v = a.update(time: 13.0, phase: .began, hand: .right, claimedByUI: false, signals: [window(at: 12.95)])
    XCTAssertEqual(v, .blocked(.window))
  }

  func testWindowPinchEvenBlocksAPressThatAlreadyConfirmed() {
    var a = PinchArbiter()
    // A layer pinch confirms the press, then a window pinch shows up 0.1 s in: the stroke is vetoed.
    let frames = press(&a, from: 14.0, seconds: 0.4) { t in
      if t == 14.0 { return [self.layer(at: t)] }
      if abs(t - 14.1) < 0.006 { return [self.window(at: t)] }
      return []
    }
    XCTAssertTrue(frames.contains { $0.verdict == .paint }, "it started painting first")
    XCTAssertEqual(frames.last?.verdict, .blocked(.window), "and the late veto ends it")
  }

  func testWindowEvidenceVetoesOnePressNotTheNext() {
    var a = PinchArbiter()
    _ = press(&a, from: 15.0, seconds: 0.2) { t in t == 15.0 ? [self.window(at: t)] : [] }
    XCTAssertEqual(a.verdict, .blocked(.window))
    release(&a, at: 15.3)
    // Looking away, a real stroke: its layer pinch arrives and nothing vetoes it.
    let frames = press(&a, from: 15.4, seconds: 0.2) { t in t == 15.4 ? [self.layer(at: t)] : [] }
    XCTAssertEqual(frames.last?.verdict, .paint)
  }

  // MARK: Hand tracking only

  func testHandTrackingTriggerPaintsImmediately() {
    var a = PinchArbiter(config: { var c = PinchArbiter.Config(); c.trigger = .handTracking; return c }())
    let v = a.update(time: 20.0, phase: .began, hand: .right, claimedByUI: false, signals: [])
    XCTAssertEqual(v, .paint)
    XCTAssertFalse(a.confirmedLate)
  }

  func testHandTrackingTriggerStillHonoursThePaletteAndWindowVetoes() {
    var cfg = PinchArbiter.Config()
    cfg.trigger = .handTracking
    var a = PinchArbiter(config: cfg)
    XCTAssertEqual(a.update(time: 21.0, phase: .began, hand: .right, claimedByUI: true, signals: []), .blocked(.palette))
    a.reset()
    // Paints at once; a window pinch 0.1 s later vetoes it.
    XCTAssertEqual(a.update(time: 22.0, phase: .began, hand: .right, claimedByUI: false, signals: []), .paint)
    XCTAssertEqual(a.update(time: 22.1, phase: .active, hand: .right, claimedByUI: false, signals: [window(at: 22.1)]),
                   .blocked(.window))
  }

  func testAWindowPinchLongAfterTheStrokeStartedNeverCancelsIt() {
    var cfg = PinchArbiter.Config()
    cfg.trigger = .handTracking
    var a = PinchArbiter(config: cfg)
    _ = a.update(time: 30.0, phase: .began, hand: .right, claimedByUI: false, signals: [])
    // 0.8 s into a stroke the other hand clicks the window: not the same pinch.
    XCTAssertEqual(a.update(time: 30.8, phase: .active, hand: .right, claimedByUI: false, signals: [window(hand: .left, at: 30.8)]), .paint)
    XCTAssertEqual(a.update(time: 30.9, phase: .active, hand: .right, claimedByUI: false, signals: [window(hand: .right, at: 30.9)]), .paint,
                   "outside the veto window")
  }

  func testReleaseReturnsToIdleAndAMissedBeganDoesNothing() {
    var a = PinchArbiter()
    // `.active` without a `.began` (the controller was not ready): nothing to decide.
    XCTAssertEqual(a.update(time: 40.0, phase: .active, hand: .right, claimedByUI: false, signals: []), .idle)
    _ = a.update(time: 41.0, phase: .began, hand: .right, claimedByUI: true, signals: [])
    release(&a, at: 41.1)
    XCTAssertEqual(a.verdict, .idle)
    XCTAssertNil(a.pressStart)
  }
}
