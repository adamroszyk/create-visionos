// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// Interface sounds: which palette events earn which cue (and not too many of them), and that every synthesized cue
// is finite, quiet, click-free, deterministic and at the pitch it should be.

import PlumeMath
import BrushKit
import simd
import XCTest
@testable import PlumeUI

final class SoundCueDetectorTests: XCTestCase {
  private let pose = TrTransform.TR(Vec3(0.2, 1.4, -0.4), .identity)

  private func layout(revision: Int = 1) -> PaletteLayout {
    var input = PaletteLayoutInput()
    input.brushes = (0 ..< 20).map { (UUID(), "Brush \($0)") }
    input.swatches = 6
    return PaletteLayout.build(input, tuning: PaletteTuning())
  }

  private func scene(alpha: Float = 1, interactive: Bool = true, tab: PaletteTab = .brushes, hover: Int? = nil,
                     pressed: Int? = nil, revision: Int = 1) -> PaletteScene {
    PaletteScene(pose: pose, alpha: alpha, layout: layout(), surfaceRevision: revision, tab: tab, hover: hover,
                 pressed: pressed, sizeKnob: 0.5, hsv: SIMD3(0.6, 0.8, 0.9), interactive: interactive)
  }

  private var buttons: [PlumeUI.UIControl] { layout().controls.filter { $0.kind == .button && $0.isEnabled } }
  private var model: PaletteModelState {
    var m = PaletteModelState()
    m.brushes = (0 ..< 12).map { PaletteBrush(guid: UUID(), name: "B\($0)") }
    m.swatches = [SIMD4(1, 0, 0, 1), SIMD4(0, 1, 0, 1)]
    m.size01 = 0.5
    return m
  }

  private func kinds(_ cues: [SoundCue]) -> [SoundCueKind] { cues.map(\.kind) }

  func testTheCuesComeInInTheRightOrderAndNeverOnTheFirstFrame() throws {
    var d = PaletteCueDetector()
    let a = try XCTUnwrap(buttons.first), b = try XCTUnwrap(buttons.dropFirst().first)
    XCTAssertTrue(d.update(scene: nil, actions: [], model: model, time: 0).isEmpty, "hidden: silent")
    // It shows, already hovering: the show chime, no hover tick for a control that was there when it appeared.
    XCTAssertEqual(kinds(d.update(scene: scene(hover: a.id), actions: [], model: model, time: 1)), [.paletteShow])
    XCTAssertTrue(d.update(scene: scene(hover: a.id), actions: [], model: model, time: 1.1).isEmpty, "no change, no sound")
    XCTAssertEqual(kinds(d.update(scene: scene(hover: b.id), actions: [], model: model, time: 1.3)), [.hover])
    XCTAssertEqual(kinds(d.update(scene: scene(hover: b.id, pressed: b.id), actions: [], model: model, time: 1.5)), [.press])
    // Letting the palette go.
    XCTAssertEqual(kinds(d.update(scene: scene(alpha: 0.5, interactive: false), actions: [], model: model, time: 2.5)),
                   [.paletteHide])
    XCTAssertTrue(d.update(scene: nil, actions: [], model: model, time: 2.6).isEmpty)
  }

  func testHoverTicksAreThrottled() throws {
    var d = PaletteCueDetector()
    _ = d.update(scene: scene(), actions: [], model: model, time: 0)
    let ids = buttons.prefix(4).map(\.id)
    var ticks = 0
    for (i, id) in ids.enumerated() {   // a finger sweeping over four controls in 40 ms
      ticks += d.update(scene: scene(hover: id), actions: [], model: model, time: 1 + Double(i) * 0.01).count
    }
    XCTAssertEqual(ticks, 1, "a sweep ticks once, it does not machine-gun")
    let later = d.update(scene: scene(hover: ids[0]), actions: [], model: model, time: 1.5)
    XCTAssertEqual(kinds(later), [.hover])
  }

  func testNoHoverTickWhileAFingerIsAlreadyPressing() throws {
    var d = PaletteCueDetector()
    let a = try XCTUnwrap(buttons.first), b = try XCTUnwrap(buttons.dropFirst().first)
    _ = d.update(scene: scene(), actions: [], model: model, time: 0)
    _ = d.update(scene: scene(hover: a.id, pressed: a.id), actions: [], model: model, time: 1)
    XCTAssertTrue(kinds(d.update(scene: scene(hover: b.id, pressed: a.id), actions: [], model: model, time: 2)).isEmpty)
  }

  func testAnotherLayoutDoesNotTickForWhatJustAppearedUnderTheFinger() throws {
    var d = PaletteCueDetector()
    let a = try XCTUnwrap(buttons.first)
    _ = d.update(scene: scene(revision: 1), actions: [], model: model, time: 0)
    // A page turned: ids now mean other controls, and the finger rests on one.
    let cues = d.update(scene: scene(hover: a.id, revision: 2), actions: [], model: model, time: 1)
    XCTAssertFalse(kinds(cues).contains(.hover))
  }

  func testCuesComeFromWhereTheControlIs() throws {
    var d = PaletteCueDetector()
    let a = try XCTUnwrap(buttons.first), b = try XCTUnwrap(buttons.dropFirst().first)
    _ = d.update(scene: scene(), actions: [], model: model, time: 0)
    _ = d.update(scene: scene(hover: a.id), actions: [], model: model, time: 1)
    let cue = try XCTUnwrap(d.update(scene: scene(hover: b.id), actions: [], model: model, time: 2).first)
    let expected = pose.multiplyPoint(Vec3(b.rect.center.x, b.rect.center.y, 0))
    XCTAssertEqual(try XCTUnwrap(cue.position).x, expected.x, accuracy: 1e-5)
    XCTAssertEqual(try XCTUnwrap(cue.position).y, expected.y, accuracy: 1e-5)
    XCTAssertEqual(try XCTUnwrap(cue.position).z, expected.z, accuracy: 1e-5)
  }

  func testActionsEarnTheirOwnCues() throws {
    var d = PaletteCueDetector()
    let m = model
    _ = d.update(scene: scene(), actions: [], model: m, time: 0)
    func cues(_ actions: [PaletteAction], at t: Double) -> [SoundCueKind] {
      kinds(d.update(scene: scene(), actions: actions, model: m, time: t))
    }
    XCTAssertEqual(cues([.selectBrush(m.brushes[7].guid)], at: 1), [.brush(index: 7)])
    XCTAssertEqual(cues([.pickSwatch(1)], at: 2), [.color(hue: 1.0 / 3)])
    XCTAssertEqual(cues([.setColor(SIMD4(255, 0, 0, 255))], at: 3), [.color(hue: 0)])
    XCTAssertEqual(cues([.undo], at: 4), [.undo])
    XCTAssertEqual(cues([.redo], at: 5), [.redo])
    XCTAssertEqual(cues([.page(.next)], at: 6), [.page(forward: true)])
    XCTAssertEqual(cues([.page(.previous)], at: 7), [.page(forward: false)])
    XCTAssertEqual(cues([.save], at: 8), [.save])
    XCTAssertEqual(cues([.recenter], at: 9), [.confirm])
    XCTAssertEqual(cues([.pickSwatch(99)], at: 10), [], "a swatch that is not there is silent")
  }

  func testTheSizeSliderTicksOnDetentsNotOnEveryFrame() throws {
    var d = PaletteCueDetector()
    let slider = try XCTUnwrap(layout().controls.first { if case .slider(horizontal: true) = $0.kind { return true }; return false })
    _ = d.update(scene: scene(), actions: [], model: model, time: 0)
    var ticks = 0
    var t = 1.0
    // The drag: pressed throughout, the value creeping from 0.50 to 0.70 in 80 frames.
    for i in 0 ... 80 {
      let v = 0.50 + 0.20 * Float(i) / 80
      ticks += d.update(scene: scene(hover: slider.id, pressed: slider.id), actions: [.setSize01(v)], model: model, time: t).filter {
        if case .sizeTick = $0.kind { return true } else { return false }
      }.count
      t += 0.011
    }
    XCTAssertGreaterThanOrEqual(ticks, 2, "crossed several detents")
    XCTAssertLessThanOrEqual(ticks, 4, "0.2 of 16 detents is 3 or so, not 80")
  }

  func testATabTurnIsHeard() {
    var d = PaletteCueDetector()
    _ = d.update(scene: scene(tab: .brushes), actions: [], model: model, time: 0)
    XCTAssertEqual(kinds(d.update(scene: scene(tab: .color), actions: [], model: model, time: 1)), [.tab])
  }

  func testRepeatedUndoIsThrottled() {
    var d = PaletteCueDetector()
    _ = d.update(scene: scene(), actions: [], model: model, time: 0)
    var heard = 0
    for i in 0 ..< 10 {   // hold-to-repeat fires every 120 ms in the palette; the gate allows one per 100 ms
      heard += d.update(scene: scene(), actions: [.undo], model: model, time: 1 + Double(i) * 0.12).count
    }
    XCTAssertEqual(heard, 10)
    heard = 0
    for i in 0 ..< 10 { heard += d.update(scene: scene(), actions: [.undo], model: model, time: 5 + Double(i) * 0.02).count }
    XCTAssertLessThanOrEqual(heard, 2)
  }
}

final class CueSynthTests: XCTestCase {
  private let rate = CueSynth.sampleRate

  /// Every kind there is, with a few payloads for the ones that carry one.
  private var allKinds: [SoundCueKind] {
    [.paletteShow, .paletteHide, .hover, .press, .tab, .page(forward: true), .page(forward: false), .undo, .redo, .confirm,
     .save, .strokeBegin, .strokeEnd, .enter, .sizeTick(0), .sizeTick(0.5), .sizeTick(1)]
      + (0 ..< 9).map { SoundCueKind.brush(index: $0) } + [0, 0.33, 0.66, 0.99].map { SoundCueKind.color(hue: $0) }
      + [.castleLand] + CastlePiece.Sound.allCases.flatMap { s in (0 ..< 4).map { SoundCueKind.castle(s, variant: $0) } }
  }

  /// Signal power at `frequency` over `range` (Goertzel).
  private func power(_ x: [Float], _ frequency: Double, in range: Range<Int>? = nil) -> Double {
    let r = range ?? 0 ..< x.count
    let w = 2 * Double.pi * frequency / rate
    let coeff = 2 * cos(w)
    var s1 = 0.0, s2 = 0.0
    for i in r {
      let s = Double(x[i]) + coeff * s1 - s2
      s2 = s1; s1 = s
    }
    return (s1 * s1 + s2 * s2 - coeff * s1 * s2) / Double(r.count * r.count)
  }

  func testEveryCueIsFiniteQuietShortAndClickFree() {
    for kind in allKinds {
      let x = CueSynth.samples(for: kind)
      XCTAssertGreaterThan(x.count, Int(0.03 * rate), "\(kind)")
      XCTAssertLessThan(x.count, Int(1.2 * rate), "\(kind)")
      XCTAssertTrue(x.allSatisfy(\.isFinite), "\(kind)")
      let peak = x.map { abs($0) }.max()!
      XCTAssertGreaterThanOrEqual(peak, 0.05, "\(kind) is audible")
      XCTAssertLessThanOrEqual(peak, 0.30, "\(kind) is a UI sound, not an alert")
      XCTAssertLessThan(abs(x.first!), 0.01, "\(kind) starts from silence")
      XCTAssertLessThan(abs(x.last!), 1e-3, "\(kind) ends in silence")
      let mean = x.reduce(0, +) / Float(x.count)
      XCTAssertLessThan(abs(mean), 0.01, "\(kind) has no DC offset")
      // No sample-to-sample jump a speaker would click on.
      let jump = zip(x, x.dropFirst()).map { abs($1 - $0) }.max()!
      XCTAssertLessThan(jump, 0.2, "\(kind)")
    }
  }

  func testEveryCueIsDeterministic() {
    for kind in allKinds { XCTAssertEqual(CueSynth.samples(for: kind), CueSynth.samples(for: kind), "\(kind)") }
  }

  func testBrushesAndColoursPlayTheirNoteOfTheScale() {
    for degree in 0 ..< CueSynth.scale.count {
      let f = CueSynth.scale[degree]
      let brush = CueSynth.samples(for: .brush(index: degree))
      let window = 0 ..< Int(0.06 * rate)
      XCTAssertGreaterThan(power(brush, f, in: window), 8 * power(brush, f * 1.31, in: window), "brush \(degree) sounds at \(f) Hz")
      let color = CueSynth.samples(for: .color(hue: (Float(degree) + 0.5) / 9))
      XCTAssertGreaterThan(power(color, f / 2, in: window), 8 * power(color, f / 2 * 1.31, in: window), "colour \(degree)")
    }
  }

  func testNotesRepeatAfterNineBrushesAndHuesWrap() {
    XCTAssertEqual(CueSynth.degree(forIndex: 0), CueSynth.degree(forIndex: 9))
    XCTAssertEqual(CueSynth.degree(forIndex: -1), 8)
    XCTAssertEqual(CueSynth.degree(forHue: 0), 0)
    XCTAssertEqual(CueSynth.degree(forHue: 1), 0, "hue 1 is hue 0")
    XCTAssertEqual(CueSynth.degree(forHue: 0.999), 8)
    XCTAssertEqual(CueSynth.degree(forHue: -0.01), 8)
    XCTAssertEqual(CueSynth.cacheKey(for: .brush(index: 3)), CueSynth.cacheKey(for: .brush(index: 12)))
    XCTAssertNotEqual(CueSynth.cacheKey(for: .brush(index: 3)), CueSynth.cacheKey(for: .brush(index: 4)))
    let keys = Set(allKinds.map { CueSynth.cacheKey(for: $0) })
    XCTAssertGreaterThan(keys.count, 25)
  }

  func testPageSwipesSweepInTheDirectionOfTheTurn() {
    func bands(_ x: [Float]) -> (earlyLow: Double, earlyHigh: Double, lateLow: Double, lateHigh: Double) {
      let n = x.count
      let early = 0 ..< n / 3, late = 2 * n / 3 ..< n
      func band(_ r: Range<Int>, _ fs: [Double]) -> Double { fs.map { power(x, $0, in: r) }.reduce(0, +) }
      let low = [1500.0, 1800, 2100], high = [3600.0, 3900, 4200]
      return (band(early, low), band(early, high), band(late, low), band(late, high))
    }
    let next = bands(CueSynth.samples(for: .page(forward: true)))
    XCTAssertGreaterThan(next.earlyLow, next.earlyHigh, "next starts low")
    XCTAssertGreaterThan(next.lateHigh, next.lateLow, "and rises")
    let prev = bands(CueSynth.samples(for: .page(forward: false)))
    XCTAssertGreaterThan(prev.earlyHigh, prev.earlyLow, "previous starts high")
    XCTAssertGreaterThan(prev.lateLow, prev.lateHigh, "and falls")
  }

  func testUndoFallsAndRedoRises() {
    func firstAndSecond(_ kind: SoundCueKind) -> (first: Double, second: Double) {
      let x = CueSynth.samples(for: kind)
      let a = 0 ..< Int(0.05 * rate), b = Int(0.09 * rate) ..< Int(0.14 * rate)
      return (power(x, 880, in: a) - power(x, 739.99, in: a), power(x, 880, in: b) - power(x, 739.99, in: b))
    }
    let undo = firstAndSecond(.undo), redo = firstAndSecond(.redo)
    XCTAssertGreaterThan(undo.first, 0, "undo starts on the higher note")
    XCTAssertLessThan(undo.second, 0, "and steps down")
    XCTAssertLessThan(redo.first, 0)
    XCTAssertGreaterThan(redo.second, 0)
  }

  func testTheSizeTickRisesWithTheSize() {
    func pitch(_ v: Float) -> Double {
      let x = CueSynth.samples(for: .sizeTick(v))
      let w = 0 ..< Int(0.02 * rate)
      return stride(from: 600.0, through: 1800, by: 50).max { power(x, $0, in: w) < power(x, $1, in: w) }!
    }
    XCTAssertLessThan(pitch(0), pitch(0.5))
    XCTAssertLessThan(pitch(0.5), pitch(1))
  }
}

final class CastleCueTests: XCTestCase {
  func testEveryCastleMaterialHasFourNotesAndALanding() {
    let kinds = CastlePiece.Sound.allCases.flatMap { s in (0 ..< 4).map { SoundCueKind.castle(s, variant: $0) } }
    XCTAssertEqual(Set(kinds.map(CueSynth.cacheKey)).count, kinds.count)
    XCTAssertEqual(CueSynth.cacheKey(for: .castle(.stone, variant: 5)), CueSynth.cacheKey(for: .castle(.stone, variant: 1)),
                   "the notes cycle")
    for kind in kinds + [.castleLand] {
      XCTAssertTrue(CueSynth.warmKinds.contains(kind), "\(kind) is rendered ahead of time")
      // Short enough to repeat several times a second as a wall grows.
      XCTAssertLessThanOrEqual(CueSynth.samples(for: kind).count, Int(0.31 * CueSynth.sampleRate), "\(kind)")
    }
  }
}
