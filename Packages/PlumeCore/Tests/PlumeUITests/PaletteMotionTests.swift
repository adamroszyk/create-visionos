// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// The palette's motion: the panel rises and settles, hover glows ease, presses spring and bounce back, the accent
// follows the brush colour, reduced motion switches everything off, and a stalled frame cannot fling a spring.

import PlumeMath
import simd
import XCTest
@testable import PlumeUI

final class PaletteMotionTests: XCTestCase {
  private let frame = 1.0 / 90

  private func layout() -> PaletteLayout {
    var input = PaletteLayoutInput()
    input.brushes = (0 ..< 20).map { (UUID(), "Brush \($0)") }
    input.swatches = 6
    return PaletteLayout.build(input, tuning: PaletteTuning())
  }

  private func scene(alpha: Float = 1, interactive: Bool = true, hover: Int? = nil, pressed: Int? = nil,
                     hsv: SIMD3<Float> = SIMD3(0.6, 0.8, 0.9), revision: Int = 1) -> PaletteScene {
    PaletteScene(pose: TrTransform.TR(Vec3(0, 1.5, -0.3), .identity), alpha: alpha, layout: layout(),
                 surfaceRevision: revision, tab: .brushes, hover: hover, pressed: pressed, sizeKnob: 0.4, hsv: hsv,
                 interactive: interactive)
  }

  /// Steps `seconds` of frames and returns every frame produced.
  private func run(_ motion: inout PaletteMotion, _ s: PaletteScene?, from t0: Double, seconds: Double,
                   reduceMotion: Bool = false) -> [PaletteMotionFrame] {
    var out: [PaletteMotionFrame] = []
    var t = t0
    while t < t0 + seconds {
      out.append(motion.step(scene: s, time: t, reduceMotion: reduceMotion))
      t += frame
    }
    return out
  }

  // MARK: The panel

  func testThePanelRisesFromAwayAndSettlesWithAHairOfOvershoot() {
    var m = PaletteMotion()
    let frames = run(&m, scene(), from: 0, seconds: 1.5)
    XCTAssertEqual(frames[0].scale, PaletteMotion.awayScale, accuracy: 1e-5, "starts away")
    XCTAssertEqual(frames[0].lift, PaletteMotion.awayLift, accuracy: 1e-5)
    let peak = frames.map(\.scale).max()!
    XCTAssertGreaterThan(peak, 1.0, "a spring that overshoots a little feels alive")
    XCTAssertLessThan(peak, 1.03, "but never wobbles")
    XCTAssertEqual(frames.last!.scale, 1, accuracy: 0.002, "settled at full size")
    XCTAssertEqual(frames.last!.lift, 0, accuracy: 0.0005)
    // It grows monotonically until the peak: no stutter on the way in.
    let upToPeak = frames.prefix(through: frames.firstIndex { $0.scale == peak }!).map(\.scale)
    XCTAssertEqual(upToPeak, upToPeak.sorted())
  }

  func testThePanelSinksAsItHidesAndResetsWhenGone() {
    var m = PaletteMotion()
    _ = run(&m, scene(), from: 0, seconds: 1)
    let hiding = run(&m, scene(alpha: 0.6, interactive: false), from: 1, seconds: 0.5)
    XCTAssertLessThan(hiding.last!.scale, 0.93)
    XCTAssertEqual(hiding.map(\.scale), hiding.map(\.scale).sorted(by: >), "shrinks without bouncing back up")
    // Hidden: back to rest, and the next show starts from away again.
    XCTAssertEqual(m.step(scene: nil, time: 2), .rest)
    XCTAssertEqual(m.step(scene: scene(), time: 2 + frame).scale, PaletteMotion.awayScale, accuracy: 0.01)
  }

  // MARK: Hover and press

  func testHoverEasesInAndOut() throws {
    let target = try XCTUnwrap(layout().controls.first { $0.kind == .button && $0.isEnabled })
    var m = PaletteMotion()
    _ = run(&m, scene(), from: 0, seconds: 0.5)
    let on = run(&m, scene(hover: target.id), from: 0.5, seconds: 0.4)
    XCTAssertGreaterThan(on[0].hoverAmount(target.id), 0, "it starts glowing the frame it is hovered")
    XCTAssertLessThan(on[0].hoverAmount(target.id), 0.5, "but eases rather than snapping")
    XCTAssertGreaterThan(on.last!.hoverAmount(target.id), 0.98)
    let off = run(&m, scene(), from: 0.9, seconds: 1.5)
    XCTAssertLessThan(off[Int(0.5 / frame)].hoverAmount(target.id), 0.1, "gone within half a second")
    XCTAssertTrue(off.last!.hover.isEmpty, "finished glows are dropped, not carried forever")
    XCTAssertEqual(off.map { $0.hoverAmount(target.id) }, off.map { $0.hoverAmount(target.id) }.sorted(by: >))
  }

  func testPressSpringsInAndBouncesBackOut() throws {
    let target = try XCTUnwrap(layout().controls.first { $0.kind == .button && $0.isEnabled })
    var m = PaletteMotion()
    _ = run(&m, scene(), from: 0, seconds: 0.5)
    let down = run(&m, scene(hover: target.id, pressed: target.id), from: 0.5, seconds: 0.5)
    let peak = down.map { $0.pressAmount(target.id) }.max()!
    XCTAssertGreaterThan(peak, 0.95)
    XCTAssertLessThanOrEqual(peak, 1.25)
    XCTAssertEqual(down.last!.pressAmount(target.id), 1, accuracy: 0.03, "settles fully pressed")
    let up = run(&m, scene(hover: target.id), from: 1, seconds: 2)
    XCTAssertTrue(up.last!.press.isEmpty, "released presses are dropped")
    XCTAssertTrue(up.allSatisfy { $0.pressAmount(target.id) >= 0 })
    XCTAssertLessThan(up[Int(0.6 / frame)].pressAmount(target.id), 0.05)
  }

  func testAnotherLayoutDropsTheOldGlow() throws {
    let target = try XCTUnwrap(layout().controls.first { $0.kind == .button && $0.isEnabled })
    var m = PaletteMotion()
    _ = run(&m, scene(hover: target.id, revision: 1), from: 0, seconds: 0.5)
    let next = m.step(scene: scene(revision: 2), time: 0.5 + frame)
    XCTAssertEqual(next.hoverAmount(target.id), 0, "ids mean other controls on another page or tab")
  }

  // MARK: Reduced motion, stalls

  func testReducedMotionKeepsTheSizeAndSwitchesAtOnce() throws {
    let target = try XCTUnwrap(layout().controls.first { $0.kind == .button && $0.isEnabled })
    var m = PaletteMotion()
    let f = m.step(scene: scene(hover: target.id, pressed: target.id), time: 0, reduceMotion: true)
    XCTAssertEqual(f.scale, 1)
    XCTAssertEqual(f.lift, 0)
    XCTAssertEqual(f.hoverAmount(target.id), 1)
    XCTAssertEqual(f.pressAmount(target.id), 1)
    let released = m.step(scene: scene(), time: frame, reduceMotion: true)
    XCTAssertEqual(released.hoverAmount(target.id), 0)
    XCTAssertEqual(released.pressAmount(target.id), 0)
  }

  func testAStalledFrameDoesNotFlingTheSprings() throws {
    let target = try XCTUnwrap(layout().controls.first { $0.kind == .button && $0.isEnabled })
    var m = PaletteMotion()
    _ = m.step(scene: scene(hover: target.id, pressed: target.id), time: 0)
    let f = m.step(scene: scene(hover: target.id, pressed: target.id), time: 30)   // a 30 s hitch
    XCTAssertTrue(f.scale.isFinite && f.lift.isFinite)
    XCTAssertLessThan(f.scale, 1.2)
    XCTAssertLessThanOrEqual(f.pressAmount(target.id), 1.25)
    // And time running backwards is a zero step, not a negative one.
    let back = m.step(scene: scene(), time: 10)
    XCTAssertTrue(back.scale.isFinite)
  }

  func testTheSpringsAreStableAtEveryFrameRate() {
    for rate in [30.0, 60, 90, 120, 240] {
      var m = PaletteMotion()
      var last: PaletteMotionFrame?
      var t = 0.0
      while t < 2 { last = m.step(scene: scene(), time: t); t += 1 / rate }
      XCTAssertEqual(last!.scale, 1, accuracy: 0.003, "settles at \(rate) fps")
    }
  }

  // MARK: Accent

  func testGreysAndBlacksKeepTheDefaultAccent() {
    XCTAssertEqual(PaletteAccent.color(forBrushHSV: SIMD3(0.3, 0.05, 0.9)), PaletteAccent.fallback, "white-ish paint")
    XCTAssertEqual(PaletteAccent.color(forBrushHSV: SIMD3(0.3, 0.9, 0.05)), PaletteAccent.fallback, "black-ish paint")
  }

  func testTheAccentTakesTheBrushHueAndStaysLegible() {
    let red = PaletteAccent.color(forBrushHSV: SIMD3(0.0, 0.9, 0.9))
    XCTAssertGreaterThan(red.x, red.y)
    XCTAssertGreaterThan(red.x, red.z)
    for hue in stride(from: Float(0), through: 1, by: 0.05) {
      let c = PaletteAccent.color(forBrushHSV: SIMD3(hue, 1, 1))
      let luminance = 0.2126 * c.x + 0.7152 * c.y + 0.0722 * c.z
      XCTAssertLessThanOrEqual(luminance, PaletteAccent.maxLuminance + 1e-4, "hue \(hue): a white icon stays readable on it")
      XCTAssertGreaterThan(luminance, 0.15, "hue \(hue): and it is still a visible highlight")
    }
  }

  func testTheAccentFollowsAColourChangeSmoothly() {
    var m = PaletteMotion()
    let blue = m.step(scene: scene(hsv: SIMD3(0.6, 0.9, 0.9)), time: 0).accent
    let next = m.step(scene: scene(hsv: SIMD3(0.0, 0.9, 0.9)), time: frame).accent
    let red = PaletteAccent.color(forBrushHSV: SIMD3(0.0, 0.9, 0.9))
    XCTAssertNotEqual(next, red, "a cross-fade, not a cut")
    XCTAssertLessThan(simd_distance(next, blue), simd_distance(red, blue))
    var t = 2 * frame
    var latest = next
    while t < 1.2 { latest = m.step(scene: scene(hsv: SIMD3(0.0, 0.9, 0.9)), time: t).accent; t += frame }
    XCTAssertLessThan(simd_distance(latest, red), 0.01)
  }

  func testInstantFramesReadTheSceneAsIs() {
    let f = PaletteMotionFrame.instant(for: scene(hover: 3, pressed: 4))
    XCTAssertEqual(f.hoverAmount(3), 1)
    XCTAssertEqual(f.pressAmount(4), 1)
    XCTAssertEqual(f.scale, 1)
  }
}
