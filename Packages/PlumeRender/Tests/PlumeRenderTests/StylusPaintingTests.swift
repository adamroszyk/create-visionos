// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// A spatial stylus (Logitech Muse) as the brush, through the real stroke controller and engine with a scripted pen:
// its press paints with no pinch, its force is the pressure, a pinch does not paint while it is tracked, the hand
// takes over when it is gone, and it taps on stroke start and end.

import PlumeInput
import PlumeMath
import PlumeUI
import XCTest
import simd
@testable import PlumeRender

final class StylusPaintingTests: XCTestCase {
  /// Hands that never pinch unless asked, resting where a hand holding a pen would be.
  private func idleHands(pinches: [ClosedRange<Double>] = []) -> ScriptedHandSource {
    PaintDemo.scriptedHand(pinches: pinches) { t in Vec3(-0.3 + 0.2 * Float(t), 1.3, -0.45) }
  }

  /// A pen sweeping along +X at 0.25 m/s, pressed with `force(t)`; nil (put down) outside `present`.
  private func pen(present: ClosedRange<Double> = 0 ... 100, force: @escaping @Sendable (Double) -> Float)
    -> ScriptedStylusSource {
    ScriptedStylusSource { t in
      guard present.contains(t) else { return nil }
      let tip = TrTransform(translation: Vec3(-0.2 + 0.25 * Float(t), 1.35, -0.5))
      return StylusSample(tip: tip, squeeze: force(t), held: .right)
    }
  }

  func testTheStylusPaintsWithItsPressAndNoPinch() throws {
    let stylus = pen { t in (0.3 ... 1.0).contains(t) ? 0.8 : 0 }
    let rig = try PaintRig(hands: idleHands(), size: 0.3)
    rig.controller.stylus = stylus
    rig.run(seconds: 1.4)
    XCTAssertEqual(rig.commits.all.count, 1)
    let cps = try XCTUnwrap(rig.commits.all.first).record.controlPoints
    XCTAssertGreaterThan(cps.count, 5)
    // It follows the pen: from x = -0.2 + 0.25 * 0.3 to -0.2 + 0.25 * 1.0 metres, in decimetres on the canvas.
    XCTAssertEqual(cps.first!.position.x, -1.25, accuracy: 0.15)
    XCTAssertEqual(cps.last!.position.x, 0.5, accuracy: 0.15)
    XCTAssertEqual(cps[cps.count / 2].pressure, StylusSample.pressure(forPress: 0.8), accuracy: 0.001)
    XCTAssertTrue(rig.controller.status.stylus)
  }

  func testForceIsPressure() throws {
    // Light, then hard: the control points carry the force curve (`pow(force, 0.7)`).
    let stylus = pen { t in (0.3 ... 1.2).contains(t) ? (t < 0.75 ? 0.2 : 1.0) : 0 }
    let rig = try PaintRig(hands: idleHands(), size: 0.3)
    rig.controller.stylus = stylus
    rig.run(seconds: 1.5)
    let cps = try XCTUnwrap(rig.commits.all.first).record.controlPoints
    let light = cps.filter { $0.timestampMs < 700 }.map(\.pressure)
    let hard = cps.filter { $0.timestampMs > 800 }.map(\.pressure)
    XCTAssertFalse(light.isEmpty || hard.isEmpty)
    XCTAssertEqual(light.max()!, StylusSample.pressure(forPress: 0.2), accuracy: 0.001)
    XCTAssertEqual(hard.min()!, 1, accuracy: 0.001)
  }

  /// A palette that claims every press and records what operated it.
  private final class ClaimingPalette: HandUILayer {
    var pointers: [Vec3] = []
    var pressBegan = false
    func updateHandUI(_ input: PaletteFrameInput) -> PaletteFrameOutput {
      if let tip = input.pointer?[.indexTip] { pointers.append(tip) }
      if input.pinch == .began { pressBegan = true }
      var out = PaletteFrameOutput()
      out.claimsPinch = true
      out.signals = input.signals
      return out
    }
  }

  func testThePenOperatesThePaletteAndAPressThereDoesNotPaint() throws {
    let stylus = pen { t in (0.3 ... 1.0).contains(t) ? 0.8 : 0 }
    let rig = try PaintRig(hands: idleHands(), size: 0.3)
    let palette = ClaimingPalette()
    rig.controller.handUI = palette
    rig.controller.stylus = stylus
    rig.run(seconds: 1.4)
    XCTAssertTrue(rig.commits.all.isEmpty)
    XCTAssertTrue(palette.pressBegan, "the pen's press reaches the palette as its pinch")
    // The palette's pointer is the pen tip, not the hand.
    let last = try XCTUnwrap(palette.pointers.last)
    XCTAssertEqual(last.y, 1.35, accuracy: 0.001)
    XCTAssertEqual(last.z, -0.5, accuracy: 0.001)
  }

  func testAPinchDoesNotPaintWhileTheStylusIsTracked() throws {
    let stylus = pen { _ in 0 }  // held, never pressed
    let rig = try PaintRig(hands: idleHands(pinches: [0.3 ... 0.9]), size: 0.3)
    rig.controller.stylus = stylus
    rig.run(seconds: 1.2)
    XCTAssertTrue(rig.commits.all.isEmpty)
  }

  func testTheHandPaintsAgainOnceTheStylusIsPutDown() throws {
    let stylus = pen(present: 0 ... 0.5) { _ in 0 }
    let rig = try PaintRig(hands: idleHands(pinches: [0.9 ... 1.4]), size: 0.3)
    rig.controller.stylus = stylus
    rig.run(seconds: 1.7)
    XCTAssertEqual(rig.commits.all.count, 1)
    XCTAssertFalse(rig.controller.status.stylus)
  }

  func testAResistingTipDoesNotPaintAndAStrokeTapsTwice() throws {
    // Below the engage force (a pen resting on a desk) nothing paints; a real press taps at its start and end.
    let stylus = pen { t in (0.2 ... 0.5).contains(t) ? 0.04 : ((0.7 ... 1.1).contains(t) ? 0.6 : 0) }
    let rig = try PaintRig(hands: idleHands(), size: 0.3)
    rig.controller.stylus = stylus
    rig.run(seconds: 1.4)
    XCTAssertEqual(rig.commits.all.count, 1)
    XCTAssertEqual(stylus.taps.count, 2)
  }

  func testPressureCurve() {
    XCTAssertEqual(StylusSample.pressure(forPress: 0), 0.15)
    XCTAssertEqual(StylusSample.pressure(forPress: 1), 1)
    XCTAssertEqual(StylusSample.pressure(forPress: 0.5), pow(0.5, 0.7), accuracy: 1e-6)
    XCTAssertEqual(StylusSample(tip: TrTransform(), tipForce: 0.3, squeeze: 0.6).press, 0.6)
  }

  // MARK: Calibration (Settings > Stylus)

  func testCalibrationRescalesThePress() {
    var c = StylusCalibration()
    c.firmness = .light   // the calibrated rest decides here, not the firmness
    c.restForce = 0.1
    c.fullForce = 0.6
    XCTAssertEqual(c.press(forRaw: 0.05), 0)
    XCTAssertEqual(c.press(forRaw: 0.35), 0.5, accuracy: 1e-6)
    XCTAssertEqual(c.press(forRaw: 0.9), 1)
    let s = c.apply(StylusSample(tip: TrTransform(), tipForce: 0.35, squeeze: 0.1))
    XCTAssertEqual(s?.tipForce ?? -1, 0.5, accuracy: 1e-6)
    XCTAssertEqual(s?.squeeze, 0)
  }

  func testTipOffsetMovesAlongTheBarrel() {
    var c = StylusCalibration()
    c.tipOffset = 0.01
    // A pen pointing along +X (its -Z turned onto +X): the tip moves 1 cm further along +X.
    let r = simd_quatf(angle: -.pi / 2, axis: Vec3(0, 1, 0))
    let s = c.apply(StylusSample(tip: TrTransform(translation: Vec3(1, 2, 3), rotation: r)))!
    XCTAssertEqual(s.tip.translation.x, 1.01, accuracy: 1e-5)
    XCTAssertEqual(s.tip.translation.y, 2, accuracy: 1e-5)
    XCTAssertEqual(s.tip.translation.z, 3, accuracy: 1e-5)
  }

  func testATouchDoesNotPaintUntilThePressIsFirm() {
    let c = StylusCalibration()
    XCTAssertEqual(c.firmness, .firm)
    // A tip resting on the table, a finger on the middle button: no press at all.
    for raw: Float in [0, 0.05, 0.15, 0.29] { XCTAssertEqual(c.press(forRaw: raw), 0, "raw \(raw)") }
    // A firm press paints, and pressing harder still thickens the stroke.
    XCTAssertGreaterThan(c.press(forRaw: 0.4), HysteresisConfig.stylusPress.engage)
    XCTAssertLessThan(c.press(forRaw: 0.4), c.press(forRaw: 0.8))
    XCTAssertEqual(c.press(forRaw: 1), 1)
    // Very firm needs more; gentle paints at a touch, as before.
    var v = c; v.firmness = .veryFirm
    XCTAssertEqual(v.press(forRaw: 0.45), 0)
    var g = c; g.firmness = .light
    XCTAssertGreaterThan(g.press(forRaw: 0.12), HysteresisConfig.stylusPress.engage)
  }

  func testACalibrationSavedBeforeFirmnessExistedLoadsAsFirm() throws {
    let json = #"{"restForce":0.05,"fullForce":0.8,"tipOffset":0,"paints":true,"haptics":false}"#
    let c = try JSONDecoder().decode(StylusCalibration.self, from: Data(json.utf8))
    XCTAssertEqual(c.firmness, .firm)
    XCTAssertEqual(c.restForce, 0.05)
    XCTAssertFalse(c.haptics)
  }

  func testFittedKeepsTheLightTouchPainting() {
    var c = StylusCalibration.fitted(lightest: 0.2, firmest: 0.7)
    c.firmness = .light
    XCTAssertEqual(c.restForce, 0.1, accuracy: 1e-6)
    XCTAssertEqual(c.fullForce, 0.665, accuracy: 1e-6)
    // The light touch is above the engage threshold once calibrated, and the firm press is full.
    XCTAssertGreaterThan(c.press(forRaw: 0.2), HysteresisConfig.stylusPress.engage)
    XCTAssertEqual(c.press(forRaw: 0.7), 1)
    // A shaky calibration (firm barely above light) still leaves a usable range.
    let d = StylusCalibration.fitted(lightest: 0.3, firmest: 0.25)
    XCTAssertGreaterThanOrEqual(d.fullForce - d.restForce, 0.15)
  }

  func testAStylusSwitchedOffLeavesPaintingToTheHand() throws {
    var c = StylusCalibration()
    c.paints = false
    XCTAssertNil(c.apply(StylusSample(tip: TrTransform(), squeeze: 1)))
  }

  func testCalibrationRoundTripsThroughDefaults() throws {
    let defaults = try XCTUnwrap(UserDefaults(suiteName: "StylusCalibrationTests"))
    defaults.removePersistentDomain(forName: "StylusCalibrationTests")
    XCTAssertEqual(StylusCalibration.load(from: defaults), StylusCalibration())
    var c = StylusCalibration()
    c.restForce = 0.05; c.fullForce = 0.8; c.tipOffset = -0.004; c.haptics = false
    c.save(to: defaults)
    XCTAssertEqual(StylusCalibration.load(from: defaults), c)
  }
}
