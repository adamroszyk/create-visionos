// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// Ink taper end to end: a scripted hand paints, the controller eases the stroke in live and thins its tail when the
// pinch lets go, a tap stays a full-size dot, and what is saved reloads to exactly the geometry that was drawn.

import BrushKit
import PlumeInput
import PlumeMath
import XCTest
@testable import PlumeRender

final class InkTaperTests: XCTestCase {
  /// A straight 30 cm stroke along x, pinching from 0.3 s to 1.3 s.
  private func lineHands() -> ScriptedHandSource {
    PaintDemo.scriptedHand(pinches: [0.3 ... 1.3]) { t in
      let u = Float(max(0, min(1, (t - 0.3) / 1.0)))
      return Vec3(-0.15 + 0.3 * u, 1.35, -0.5)
    }
  }

  func testAStrokeTapersAtBothEndsAndReloadsToExactlyWhatWasDrawn() throws {
    let rig = try PaintRig(hands: PaintDemo.circleHands(), size: 0.4, configure: { $0.taper = .soft })
    rig.run(seconds: 2.2)
    let c = try XCTUnwrap(rig.commits.all.first)
    let cps = c.record.controlPoints
    XCTAssertGreaterThan(cps.count, 20)
    XCTAssertLessThan(cps.first!.pressure, 0.6, "eases in")
    XCTAssertLessThan(cps.last!.pressure, 0.45, "flicks out")
    XCTAssertEqual(cps[cps.count / 2].pressure, 1, accuracy: 1e-4, "full width in the middle")
    XCTAssertTrue(cps.allSatisfy { $0.pressure > 0 && $0.pressure <= 1 })
    // The saved stroke regenerates to the drawn geometry, vertex for vertex.
    assertSameGeometry(try XCTUnwrap(rig.recorder.packed.first), try rig.regenerated(c), "tapered circle")
  }

  func testTheTaperActuallyChangesTheGeometry() throws {
    let plain = try PaintRig(hands: lineHands(), size: 0.4)
    plain.run(seconds: 1.8)
    let tapered = try PaintRig(hands: lineHands(), size: 0.4, configure: { $0.taper = .soft })
    tapered.run(seconds: 1.8)
    let a = try XCTUnwrap(plain.recorder.packed.first), b = try XCTUnwrap(tapered.recorder.packed.first)
    XCTAssertNotEqual(a.vertices, b.vertices, "a tapered stroke is not the plain one")
    XCTAssertEqual(a.vertexCount, b.vertexCount, "same path, same number of segments: only the width differs")
  }

  func testWithoutATaperEveryControlPointKeepsFullPressure() throws {
    let rig = try PaintRig(hands: PaintDemo.circleHands(), size: 0.4)
    rig.run(seconds: 2.2)
    let c = try XCTUnwrap(rig.commits.all.first)
    XCTAssertTrue(c.record.controlPoints.allSatisfy { $0.pressure == 1 })
  }

  func testATapLeavesAFullSizeDot() throws {
    // 1 cm of travel in a tenth of a second: a dab, not a stroke.
    let hands = PaintDemo.scriptedHand(pinches: [0.3 ... 0.5]) { t in
      let u = Float(max(0, min(1, (t - 0.3) / 0.2)))
      return Vec3(0.01 * u, 1.35, -0.5)
    }
    let rig = try PaintRig(hands: hands, size: 0.4, configure: { $0.taper = .soft })
    rig.run(seconds: 1.0)
    let c = try XCTUnwrap(rig.commits.all.first, "a tap still makes a mark")
    XCTAssertTrue(c.record.controlPoints.allSatisfy { abs($0.pressure - 1) < 1e-5 }, "dabs are not tapered")
    assertSameGeometry(try XCTUnwrap(rig.recorder.packed.first), try rig.regenerated(c), "dab")
  }

  func testTheHandsOwnPressureIsKeptUnderTheTaper() throws {
    // Speed pressure thins a fast stroke; the taper multiplies it rather than replacing it.
    let rig = try PaintRig(hands: lineHands(), size: 0.4, configure: { $0.taper = .soft; $0.pressureSource = .speed })
    rig.run(seconds: 1.8)
    let c = try XCTUnwrap(rig.commits.all.first)
    let middle = c.record.controlPoints[c.record.controlPoints.count / 2].pressure
    // 0.3 m/s is above the speed-thinning threshold (0.15 m/s), so the middle is below 1 but the tips are lower still.
    XCTAssertLessThan(middle, 1)
    XCTAssertLessThan(c.record.controlPoints.first!.pressure, middle)
    XCTAssertLessThan(c.record.controlPoints.last!.pressure, middle)
  }
}
