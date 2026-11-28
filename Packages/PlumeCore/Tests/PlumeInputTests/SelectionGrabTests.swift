// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.

import XCTest
import simd
@testable import PlumeInput
import PlumeMath

final class SelectionGrabTests: XCTestCase {
  func close(_ a: Vec3, _ b: Vec3, _ tol: Float = 1e-4, file: StaticString = #filePath, line: UInt = #line) {
    XCTAssertLessThan(simd_distance(a, b), tol, "\(a) vs \(b)", file: file, line: line)
  }

  func testOneHandMovesAndTurnsTheSelectionWithTheHand() {
    let start = TrTransform.TR(Vec3(1, 0, 0), .identity)
    var grab = SelectionGrab(hand: start)
    XCTAssertTrue(grab.update(hand: start, second: nil).isApproximately(.identity))
    // The hand moves 2 up and turns 90 degrees about +Y: a point held 1 to the hand's right follows.
    let turned = TrTransform.TR(Vec3(1, 2, 0), .angleAxis(degrees: 90, axis: Vec3(0, 1, 0)))
    let xf = grab.update(hand: turned, second: nil)
    let held = Vec3(2, 0, 0)                        // 1 unit along +X from the hand at the start
    let expected = turned.multiplyPoint(start.inverse.multiplyPoint(held))
    close(xf.multiplyPoint(held), expected)
    XCTAssertEqual(xf.scale, 1, accuracy: 1e-5)
  }

  func testHandScaleIsIgnored() {
    var grab = SelectionGrab(hand: .TRS(.zero, .identity, 0.3))
    let xf = grab.update(hand: .TRS(Vec3(0, 1, 0), .identity, 0.3), second: nil)
    close(xf.translation, Vec3(0, 1, 0))
    XCTAssertEqual(xf.scale, 1, accuracy: 1e-5)
  }

  func testTwoHandsScaleAndOneHandCarriesOn() {
    var grab = SelectionGrab(hand: .T(Vec3(1, 0, 0)))
    grab.update(hand: .T(Vec3(1, 0, 0)), second: Vec3(-1, 0, 0))   // second hand joins
    let xf = grab.update(hand: .T(Vec3(2, 0, 0)), second: Vec3(-2, 0, 0))   // hands twice as far apart
    XCTAssertEqual(xf.scale, 2, accuracy: 1e-4)
    close(xf.multiplyPoint(Vec3(1, 0, 0)), Vec3(2, 0, 0))
    // The second hand lets go: the scale stays and the holding hand moves it on.
    grab.update(hand: .T(Vec3(2, 0, 0)), second: nil)
    let after = grab.update(hand: .T(Vec3(2, 1, 0)), second: nil)
    XCTAssertEqual(after.scale, 2, accuracy: 1e-4)
    close(after.multiplyPoint(Vec3(1, 0, 0)), Vec3(2, 1, 0))
  }

  func testTwoHandScaleIsClamped() {
    var grab = SelectionGrab(hand: .T(Vec3(1, 0, 0)))
    grab.update(hand: .T(Vec3(1, 0, 0)), second: Vec3(-1, 0, 0))
    let xf = grab.update(hand: .T(Vec3(0.0001, 0, 0)), second: Vec3(-0.0001, 0, 0))
    XCTAssertEqual(xf.scale, grab.minScaleRatio, accuracy: 1e-5)
  }
}
