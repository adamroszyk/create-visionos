// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// A stroke controller is created every time the immersive space opens, while the document and the
// engine's batches outlive it. Painted render keys must therefore continue from a host-supplied
// counter: if two strokes shared a key, undoing the old one would hide the new one.

import XCTest
@testable import PlumeRender

final class PaintKeyTests: XCTestCase {
  func testFirstCommittedStrokeUsesTheInjectedKey() throws {
    let rig = try PaintRig(hands: PaintDemo.circleHands(), firstKey: 41)
    rig.run(seconds: 2.2)
    let c = try XCTUnwrap(rig.commits.all.first)
    XCTAssertEqual(c.key, 41)
  }

  func testDefaultKeyStartsAtOneAndPaintedKeysStayBelowTheLoadedRange() throws {
    let rig = try PaintRig(hands: PaintDemo.circleHands())
    rig.run(seconds: 2.2)
    let c = try XCTUnwrap(rig.commits.all.first)
    XCTAssertEqual(c.key, 1)
    XCTAssertLessThan(c.key, 1 << 40, "painted keys must not reach the engine's loaded-stroke range")
  }

  func testAKeyOfZeroIsNeverUsed() throws {
    // Key 0 means "assign on append" to the engine, so a controller must never commit it.
    let rig = try PaintRig(hands: PaintDemo.circleHands(), firstKey: 0)
    rig.run(seconds: 2.2)
    XCTAssertGreaterThan(try XCTUnwrap(rig.commits.all.first).key, 0)
  }
}
