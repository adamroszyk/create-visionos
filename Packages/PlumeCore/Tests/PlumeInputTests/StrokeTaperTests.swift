// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// Ink taper: the ramps, the dab rule, short strokes, and the pieces of a split stroke.

import XCTest
@testable import PlumeInput

final class StrokeTaperTests: XCTestCase {
  private let soft = StrokeTaper.soft

  /// Cumulative distances of `count` evenly spaced points over `length` metres.
  private func path(_ length: Float, points count: Int = 101) -> [Float] {
    (0 ..< count).map { length * Float($0) / Float(count - 1) }
  }

  func testOffIsOffAndSoftIsNot() {
    XCTAssertTrue(StrokeTaper.off.isOff)
    XCTAssertFalse(soft.isOff)
    XCTAssertEqual(StrokeTaper.off.factors(forCumulativeDistances: path(0.3)), [Float](repeating: 1, count: 101))
    XCTAssertEqual(StrokeTaper.off.startFactor(travelled: 0), 1)
    // A taper whose pressures are 1 does nothing even with lengths set.
    XCTAssertTrue(StrokeTaper(inLength: 0.01, outLength: 0.01, inPressure: 1, outPressure: 1).isOff)
  }

  func testTheStartRampsFromTheStartPressureToOneAndStaysThere() {
    XCTAssertEqual(soft.startFactor(travelled: 0), soft.inPressure, accuracy: 1e-6)
    XCTAssertEqual(soft.startFactor(travelled: soft.inLength), 1, accuracy: 1e-6)
    XCTAssertEqual(soft.startFactor(travelled: 5), 1)
    var last: Float = 0
    for i in 0 ... 20 {
      let f = soft.startFactor(travelled: soft.inLength * Float(i) / 20)
      XCTAssertGreaterThanOrEqual(f, last, "no dip on the way up")
      last = f
    }
    XCTAssertEqual(soft.startFactor(travelled: -1), soft.inPressure, "negative travel is the start")
  }

  func testTheEndRampsDownOverTheLastCentimetres() {
    XCTAssertEqual(soft.endFactor(fromEnd: 0), soft.outPressure, accuracy: 1e-6)
    XCTAssertEqual(soft.endFactor(fromEnd: soft.outLength), 1, accuracy: 1e-6)
    XCTAssertEqual(soft.endFactor(fromEnd: 1), 1)
  }

  func testALongStrokeIsFullWidthInTheMiddleAndTaperedAtBothEnds() throws {
    let d = path(0.5)
    let f = soft.factors(forCumulativeDistances: d)
    XCTAssertEqual(f.first!, soft.inPressure, accuracy: 1e-5)
    XCTAssertEqual(f.last!, soft.outPressure, accuracy: 1e-5)
    XCTAssertEqual(f[50], 1, accuracy: 1e-6)
    // Monotone up, flat, monotone down.
    let peak = f.firstIndex(of: f.max()!)!
    XCTAssertEqual(Array(f[...peak]), Array(f[...peak]).sorted())
    XCTAssertEqual(Array(f[peak...]), Array(f[peak...]).sorted(by: >))
    XCTAssertTrue(f.allSatisfy { $0 > 0 && $0 <= 1 }, "never zero: the stroke never pinches off")
  }

  func testADabKeepsFullPressure() {
    XCTAssertEqual(soft.factors(forCumulativeDistances: path(0.01, points: 5)), [Float](repeating: 1, count: 5))
    XCTAssertEqual(soft.factors(forCumulativeDistances: [0]), [1], "a single point")
    XCTAssertEqual(soft.factors(forCumulativeDistances: []), [])
    XCTAssertNotEqual(soft.factors(forCumulativeDistances: path(0.03, points: 8)), [Float](repeating: 1, count: 8),
                      "a 3 cm stroke that took its time is a stroke")
  }

  func testAQuickTapIsADabEvenThoughClosingTheFingersMovedThePinchPoint() {
    // 4 cm of travel in a tenth of a second: the hook of a tap, not a line.
    XCTAssertTrue(soft.isDab(length: 0.04, duration: 0.1))
    XCTAssertEqual(soft.factors(forCumulativeDistances: path(0.04, points: 9), duration: 0.1), [Float](repeating: 1, count: 9))
    // The same 4 cm drawn slowly is a stroke.
    XCTAssertFalse(soft.isDab(length: 0.04, duration: 0.6))
    // A long, fast flick is a stroke however quick it was.
    XCTAssertFalse(soft.isDab(length: 0.15, duration: 0.1))
    XCTAssertNotEqual(soft.factors(forCumulativeDistances: path(0.15), duration: 0.1), [Float](repeating: 1, count: 101))
    // And a short travel is a dab however long the finger lingered.
    XCTAssertTrue(soft.isDab(length: 0.01, duration: 5))
  }

  func testAShortStrokeShrinksItsRampsSoTheyNeverFightOverTheMiddle() {
    let f = soft.factors(forCumulativeDistances: path(0.03, points: 61))
    XCTAssertEqual(f[30], 1, accuracy: 0.05, "the middle of even a 3 cm stroke reaches almost full width")
    XCTAssertEqual(f.first!, soft.inPressure, accuracy: 1e-5)
    XCTAssertEqual(f.last!, soft.outPressure, accuracy: 1e-5)
  }

  func testThePiecesOfASplitStrokeOnlyTaperAtTheOuterEnds() {
    let d = path(0.4)
    let first = soft.factors(forCumulativeDistances: d, start: true, end: false)
    let middle = soft.factors(forCumulativeDistances: d, start: false, end: false)
    let last = soft.factors(forCumulativeDistances: d, start: false, end: true)
    XCTAssertEqual(first.first!, soft.inPressure, accuracy: 1e-5)
    XCTAssertEqual(first.last!, 1, "the join is full width")
    XCTAssertEqual(middle, [Float](repeating: 1, count: d.count))
    XCTAssertEqual(last.first!, 1)
    XCTAssertEqual(last.last!, soft.outPressure, accuracy: 1e-5)
  }
}
