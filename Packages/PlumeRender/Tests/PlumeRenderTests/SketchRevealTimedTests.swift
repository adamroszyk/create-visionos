// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// The timed draw-in a spatial letter plays (`RenderCommand.revealSketchTimed`, docs/room-and-sharing-plan.md C2.1).

import XCTest
@testable import PlumeRender

final class SketchRevealTimedTests: XCTestCase {
  func testStrokesAppearAtTheirTimes() {
    var r = SketchReveal(times: [0, 1, 1, 4], total: 4, base: 10)
    XCTAssertEqual(r.target(now: 100), 1, "the first stroke shows at once")
    XCTAssertEqual(r.target(now: 100.99), 1)
    XCTAssertEqual(r.target(now: 101), 3)
    XCTAssertEqual(r.target(now: 103.9), 3)
    let end = r.target(now: 104)
    XCTAssertEqual(end, 4)
    XCTAssertTrue(r.isComplete(end))
    XCTAssertEqual(r.duration, 4)
    XCTAssertEqual(r.base, 10)
  }

  func testOutOfOrderTimesWaitAndMissingTimesFollowTheLast() {
    var r = SketchReveal(times: [0, 3, 1], total: 5)
    XCTAssertEqual(r.target(now: 0), 1)
    XCTAssertEqual(r.target(now: 2), 1, "stroke 2 (t=1) waits for stroke 1 (t=3)")
    XCTAssertEqual(r.target(now: 3), 5, "strokes with no time appear with the last")
  }

  func testCountBasedModeIsUnchanged() {
    var r = SketchReveal(total: 10, duration: 1)
    XCTAssertEqual(r.target(now: 0), 0)
    XCTAssertEqual(r.target(now: 1), 10)
  }
}
