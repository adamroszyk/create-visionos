// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// How strokes are recorded and oriented (gap rows BRG-22/23/25/29, TIN-06/08/15): the keeper rule,
// the sketch clock, Tilt Brush's pointer angle and yaw, the pre-roll and the pinch thresholds,
// all through the real stroke controller and engine with scripted hands.

import BrushKit
import PlumeInput
import PlumeMath
import StrokeKit
import TiltFormat
import XCTest
import simd
@testable import PlumeRender

final class StrokeRecordingTests: XCTestCase {
  // MARK: Helpers

  /// A stroke that moves 20 cm along +X in half a second, then holds still (pinch held) for 0.4 s.
  private func moveThenHold(pinch: ClosedRange<Double> = 0.3 ... 1.2) -> ScriptedHandSource {
    PaintDemo.scriptedHand(pinches: [pinch]) { t in
      let u = Float(max(0, min(1, (t - 0.3) / 0.5)))
      return Vec3(-0.1 + 0.2 * u, 1.35, -0.5)
    }
  }

  /// Hand sweeping along +X at `speed` m/s the whole time, pinching during `pinches`.
  private func sweep(speed: Float, pinches: [ClosedRange<Double>], palmDown: Bool = false,
                     startX: Float = -0.5) -> ScriptedHandSource {
    PaintDemo.scriptedHand(pinches: pinches, lateral: palmDown ? Vec3(-1, 0, 0) : Vec3(0, 1, 0)) { t in
      Vec3(startX + speed * Float(t), 1.35, -0.5)
    }
  }

  private func head(_ c: StrokeCommit) -> Int { Int(c.record.controlPoints.first!.timestampMs) }
  private func tail(_ c: StrokeCommit) -> Int { Int(c.record.controlPoints.last!.timestampMs) }

  // MARK: Keeper rule (BRG-22)

  func testHeadControlPointIsStoredEveryFrameAndOverwrittenUntilKept() throws {
    let rig = try PaintRig(hands: moveThenHold(), size: 0.4)
    rig.run(seconds: 1.6)
    let c = try XCTUnwrap(rig.commits.all.first)
    let cps = c.record.controlPoints
    // Keepers come about once per spawn interval (0.095 units = 0.95 cm for Marker at 0.4): 20 cm / 0.95 cm.
    XCTAssertGreaterThan(cps.count, 15)
    XCTAssertLessThan(cps.count, 40, "far fewer than the ~100 frames fed: the head point is overwritten")
    // The head point is the pose of the last fed frame: the stroke ended at 1.2 s, the last keeper
    // was at ~0.8 s. Timestamps are sketch time (the first frame is 0).
    let last = try XCTUnwrap(cps.last)
    XCTAssertGreaterThan(Int(last.timestampMs), 1100, "held frames that spawn nothing still update the head point")
    XCTAssertLessThanOrEqual(Int(last.timestampMs), 1200 + 12)
    // It sits where the hand stopped, not at the last keeper: 20 cm along +X from -10 cm.
    XCTAssertEqual(last.position.x, 1.0, accuracy: 0.05, "canvas units (decimetres)")
    // Every point before the head is a keeper: farther than the spawn interval from its predecessor.
    for i in 1 ..< cps.count - 1 {
      XCTAssertGreaterThan(simd_distance(cps[i].position, cps[i - 1].position), 0.09, "cp \(i)")
    }
    for i in 1 ..< cps.count {
      XCTAssertGreaterThanOrEqual(cps[i].timestampMs, cps[i - 1].timestampMs, "timestamps never go back")
    }
  }

  func testCommittedGeometryEqualsRegeneratedGeometryWithAPartialLastSegment() throws {
    // A saved stroke must reload to exactly what was drawn, last partial segment included. Without
    // the head control point the reload stops at the last keeper and differs in the final quads.
    let rig = try PaintRig(hands: moveThenHold(), size: 0.4)
    rig.run(seconds: 1.6)
    let c = try XCTUnwrap(rig.commits.all.first)
    let drawn = try XCTUnwrap(rig.recorder.packed.first)
    assertSameGeometry(drawn, try rig.regenerated(c), "Marker")
  }

  func testGeometryRoundTripsForEveryGeometryFamily() throws {
    // One brush per ported family except hulls. Strokes keep their random seed, so spray randomness
    // regenerates too.
    for name in ["Marker", "Ink", "Light", "Flat", "DoubleTaperedFlat", "Electricity", "Wire", "CoarseBristles"] {
      let rig = try PaintRig(hands: PaintDemo.circleHands(), brushName: name, size: 0.2)
      rig.run(seconds: 2.2)
      let c = try XCTUnwrap(rig.commits.all.first, name)
      assertSameGeometry(try XCTUnwrap(rig.recorder.packed.first, name), try rig.regenerated(c), name)
    }
  }

  func testHullStrokeReloadsToTheSameShape() throws {
    // Hull brushes rebuild a convex hull with an incremental, history-dependent interior
    // test, so vertices can come out in another order or triangulation; the shape is the same.
    let rig = try PaintRig(hands: PaintDemo.circleHands(), brushName: "ShinyHull", size: 0.2)
    rig.run(seconds: 2.2)
    let c = try XCTUnwrap(rig.commits.all.first)
    let drawn = try XCTUnwrap(rig.recorder.packed.first)
    let reloaded = try rig.regenerated(c)
    XCTAssertEqual(reloaded.vertexCount, drawn.vertexCount)
    XCTAssertEqual(reloaded.indices, drawn.indices)
    XCTAssertEqual(reloaded.boundsMin, drawn.boundsMin)
    XCTAssertEqual(reloaded.boundsMax, drawn.boundsMax)
  }

  func testDiscardsAStrokeWithASingleControlPoint() throws {
    // PointerScript.ShouldDiscardCurrentLine: one control point is a tap, not a stroke.
    let tap = PaintDemo.scriptedHand(pinches: [0.3 ... 0.305]) { _ in Vec3(0, 1.35, -0.5) }
    let rig = try PaintRig(hands: tap)
    rig.run(seconds: 0.8)
    XCTAssertTrue(rig.commits.all.isEmpty)
  }

  // MARK: Sketch clock (BRG-23, TIN-15, SAV-32)

  func testTimestampsAreSketchTimeAcrossStrokes() throws {
    let rig = try PaintRig(hands: sweep(speed: 0.2, pinches: [0.3 ... 0.8, 1.2 ... 1.7]), size: 0.2)
    rig.run(seconds: 2.2)
    let strokes = rig.commits.all
    XCTAssertEqual(strokes.count, 2)
    // Absolute milliseconds since the sketch clock started at the first frame, not per stroke.
    XCTAssertEqual(head(strokes[0]), 300, accuracy: 25)
    XCTAssertEqual(head(strokes[1]), 1200, accuracy: 25)
    XCTAssertEqual(tail(strokes[0]), 800, accuracy: 25)
    XCTAssertEqual(tail(strokes[1]), 1700, accuracy: 25)
    XCTAssertGreaterThan(head(strokes[1]), tail(strokes[0]), "the second stroke starts after the first ended")
    for s in strokes {
      let ts = s.record.controlPoints.map(\.timestampMs)
      XCTAssertEqual(ts, ts.sorted())
    }
    XCTAssertEqual(Int(rig.controller.sketchTimeMs), 2200, accuracy: 25)
  }

  func testSetSketchClockContinuesAfterALoadedSketch() throws {
    // Strokes painted over a loaded sketch must sort after its last timestamp (SAV-32).
    let rig = try PaintRig(hands: sweep(speed: 0.2, pinches: [0.3 ... 0.8]), size: 0.2)
    rig.controller.setSketchClock(offsetMs: 90_000)
    rig.run(seconds: 1.2)
    let s = try XCTUnwrap(rig.commits.all.first)
    XCTAssertEqual(head(s), 90_300, accuracy: 25)
    XCTAssertEqual(tail(s), 90_800, accuracy: 25)
    XCTAssertEqual(Int(rig.controller.sketchTimeMs), 91_200, accuracy: 25)
  }

  func testResetSketchClockStartsOver() throws {
    let rig = try PaintRig(hands: sweep(speed: 0.2, pinches: [0.3 ... 0.8, 1.2 ... 1.7]), size: 0.2)
    rig.run(seconds: 1.0)
    rig.controller.resetSketchClock()           // a new canvas
    rig.run(seconds: 1.2)
    let strokes = rig.commits.all
    XCTAssertEqual(strokes.count, 2)
    XCTAssertEqual(head(strokes[0]), 300, accuracy: 25)
    XCTAssertEqual(head(strokes[1]), 200, accuracy: 25, "0.2 s after the reset, not 1.2 s after the start")
  }

  func testClockChangeWaitsForTheStrokeInProgress() throws {
    // A reset while a stroke is being drawn must not make its timestamps jump back.
    let rig = try PaintRig(hands: sweep(speed: 0.2, pinches: [0.3 ... 0.8, 1.2 ... 1.7]), size: 0.2)
    rig.run(seconds: 0.5)
    rig.controller.resetSketchClock()
    rig.run(seconds: 1.7)
    let strokes = rig.commits.all
    XCTAssertEqual(strokes.count, 2)
    let ts = strokes[0].record.controlPoints.map(\.timestampMs)
    XCTAssertEqual(ts, ts.sorted())
    XCTAssertEqual(tail(strokes[0]), 800, accuracy: 25, "the stroke in progress kept the old clock")
    // The reset took effect at the first frame after the stroke ended (~0.81 s): 1.2 s is 0.39 s on.
    XCTAssertEqual(head(strokes[1]), 390, accuracy: 25)
  }

  func testVertexLimitContinuationIsASeparateStrokeAndNotAFileGroup() throws {
    // 20 turns at 1.5 m/s with a thin Marker overflow the quad strip (1000 quads) once.
    let hands = PaintDemo.circleHands(radius: 0.15, pinchFrom: 0.3, pinchTo: 12.3, turns: 20)
    let rig = try PaintRig(hands: hands, size: 0.05)
    rig.run(seconds: 12.6)
    let strokes = rig.commits.all
    XCTAssertGreaterThanOrEqual(strokes.count, 2, "the stroke was split at the vertex limit")
    // Tilt Brush never flags a vertex-limit continuation IsGroupContinue (PointerManager.FinalizeLine
    // ignores its isContinue argument), and the flag needs identical head timestamps, which a later
    // piece cannot have. The undo grouping travels in the commit instead.
    XCTAssertEqual(strokes.map(\.continuesPreviousStroke), [false] + Array(repeating: true, count: strokes.count - 1))
    for s in strokes { XCTAssertFalse(s.record.flags.contains(.isGroupContinue)) }
    for (a, b) in zip(strokes, strokes.dropFirst()) {
      XCTAssertGreaterThan(head(b), head(a), "head timestamps strictly increase")
      XCTAssertGreaterThanOrEqual(head(b), tail(a), "the continuation starts when the previous piece ended")
      // Seamless: the continuation starts on the pose the previous piece ended on.
      XCTAssertEqual(simd_distance(b.record.controlPoints.first!.position, a.record.controlPoints.last!.position), 0,
                     accuracy: 1e-5)
    }
    // Every piece reloads to what was drawn.
    for (i, s) in strokes.enumerated() {
      assertSameGeometry(rig.recorder.packed[i], try rig.regenerated(s), "piece \(i)")
    }
  }

  func testAnOrdinaryStrokeIsNotAContinuation() throws {
    let rig = try PaintRig(hands: PaintDemo.circleHands())
    rig.run(seconds: 2.2)
    let c = try XCTUnwrap(rig.commits.all.first)
    XCTAssertFalse(c.continuesPreviousStroke)
    XCTAssertTrue(c.record.flags.isEmpty)
  }

  // MARK: Pointer orientation (TIN-06, BRG-29)

  /// The world-space tip frame of the scripted hand (what `HandBrushEstimator` makes of it).
  private func tipFrame(of hands: ScriptedHandSource, at t: Double) throws -> (forward: Vec3, up: Vec3) {
    let hand = try XCTUnwrap(hands.poses(at: t).right)
    let tip = try XCTUnwrap(HandBrushEstimator.rawTip(hand, tipOffset: 0.015))
    return (tip.rotation.rotate(Vec3(0, 0, -1)), tip.rotation.rotate(Vec3(0, 1, 0)))
  }

  /// What Tilt Brush's pointer axes are in world space for a hand tip frame: forward points back
  /// toward the user, pitched 25 degrees toward the back of the hand (derivation in `PointerSynthesis`).
  private func upstreamPointerAxes(_ f: (forward: Vec3, up: Vec3)) -> (forward: Vec3, up: Vec3) {
    let c = cosf(25 * .pi / 180), s = sinf(25 * .pi / 180)
    return (-c * f.forward + s * f.up, c * f.up + s * f.forward)
  }

  private func canvasVector(_ world: Vec3, canvasFromWorld m: simd_float4x4) -> Vec3 {
    let v = m * SIMD4<Float>(world, 0)
    return simd_normalize(Vec3(v.x, v.y, v.z))
  }

  func testPointerPointsBackAtTheUserPitchedTowardTheBackOfTheHand() throws {
    // Hand pointing along -Z, palm sideways (the circle demo); world-origin canvas.
    let hands = PaintDemo.circleHands()
    let rig = try PaintRig(hands: hands, size: 0.2)
    rig.run(seconds: 2.2)
    let c = try XCTUnwrap(rig.commits.all.first)
    let cp = c.record.controlPoints[c.record.controlPoints.count / 2]
    let forward = cp.orientation.rotate(.unityForward), up = cp.orientation.rotate(.unityUp)
    // Upstream values for this hand in canvas space: forward (sin25, 0, -cos25), up (cos25, 0, sin25),
    // within the 1.5 degree tilt of the fixture's knuckle-to-pinch axis.
    let s = sinf(25 * .pi / 180), co = cosf(25 * .pi / 180)
    XCTAssertEqual(simd_distance(forward, Vec3(s, 0, -co)), 0, accuracy: 0.06, "forward \(forward)")
    XCTAssertEqual(simd_distance(up, Vec3(co, 0, s)), 0, accuracy: 0.06, "up \(up)")
    XCTAssertLessThan(forward.z, -0.85, "toward the user (canvas -Z)")
    // And exactly the world-space statement, whatever the fixture's small tilt is.
    let m = AxisConvention.unityToRealityKit      // canvas -> world for the world-origin canvas; its own inverse
    let expected = upstreamPointerAxes(try tipFrame(of: hands, at: 1.0))
    XCTAssertEqual(simd_distance(forward, canvasVector(expected.forward, canvasFromWorld: m)), 0, accuracy: 0.02)
    XCTAssertEqual(simd_distance(up, canvasVector(expected.up, canvasFromWorld: m)), 0, accuracy: 0.02)
  }

  func testPointerOrientationUnderAYawedAndScaledCanvas() throws {
    // The offset belongs in canvas space, after the world->canvas conjugation: it must come out the
    // same relative to the hand for any canvas placement (yaw 35 degrees, half size, offset).
    let yaw = simd_float4x4(simd_quatf(angle: 35 * .pi / 180, axis: Vec3(0, 1, 0)))
    let worldFromCanvas = RenderEngine.translation(Vec3(0.2, 1.0, -0.8)) * yaw * AxisConvention.unityToRealityKit
      * simd_float4x4(diagonal: Vec4(0.05, 0.05, 0.05, 1))
    let hands = sweep(speed: 0.3, pinches: [0.3 ... 1.2], palmDown: true)
    let rig = try PaintRig(hands: hands, size: 0.4, placement: .fixed(worldFromCanvas))
    rig.run(seconds: 1.6)
    let c = try XCTUnwrap(rig.commits.all.first)
    XCTAssertEqual(c.record.brushScale, 2, accuracy: 1e-3, "1 canvas unit is 5 cm: brush scale 1 / 0.5")
    let cp = c.record.controlPoints[c.record.controlPoints.count / 2]
    let expected = upstreamPointerAxes(try tipFrame(of: hands, at: 0.8))
    let canvasFromWorld = worldFromCanvas.inverse
    XCTAssertEqual(simd_distance(cp.orientation.rotate(.unityForward), canvasVector(expected.forward, canvasFromWorld: canvasFromWorld)),
                   0, accuracy: 0.02)
    XCTAssertEqual(simd_distance(cp.orientation.rotate(.unityUp), canvasVector(expected.up, canvasFromWorld: canvasFromWorld)),
                   0, accuracy: 0.02)
  }

  func testRibbonNormalFacesTheViewerAndIsPitched() throws {
    // INP-12: a palm-down hand sweeping along +X draws a ribbon. Its normal is the pointer's
    // forward axis, so it points from the hand toward the eyes (head at (0, 1.5, 0)), pitched by
    // 25 degrees (plus the fixture's 1.5 degree droop) above the horizontal backward direction.
    let hands = sweep(speed: 0.3, pinches: [0.3 ... 1.3], palmDown: true, startX: -0.24)   // x = 0 at t = 0.8
    let rig = try PaintRig(hands: hands, size: 0.4)
    rig.run(seconds: 1.6)
    let c = try XCTUnwrap(rig.commits.all.first)
    // The brush forward axis (control point orientation) faces the head.
    let cp = c.record.controlPoints[c.record.controlPoints.count / 2]
    let forwardWorld = AxisConvention.pointUnityToRealityKit(cp.orientation.rotate(.unityForward))
    let tipWorld = AxisConvention.pointUnityToRealityKit(cp.position * 0.1)
    let toHead = simd_normalize(Vec3(0, 1.5, 0) - tipWorld)
    XCTAssertGreaterThan(simd_dot(forwardWorld, toHead), 0.95)
    let frame = try tipFrame(of: hands, at: 0.8)
    let droop = asinf(-frame.forward.y)
    XCTAssertEqual(asinf(forwardWorld.y), 25 * .pi / 180 + droop, accuracy: 0.02, "pitch above the horizontal")
    // The ribbon geometry: average face normal of the regenerated stroke is that axis (up to sign).
    let g = try XCTUnwrap(try StrokeGenerator.regenerate(c.record, brushGuid: c.brushGuid, catalog: rig.catalog))
    let normals = g.geometry.normals
    XCTAssertGreaterThan(normals.count, 10)
    var mean = Vec3.zero
    for n in normals.dropFirst(4).dropLast(4) { mean += simd_dot(n, normals[normals.count / 2]) >= 0 ? n : -n }
    mean = simd_normalize(mean)
    let forwardCanvas = cp.orientation.rotate(.unityForward)
    XCTAssertGreaterThan(abs(simd_dot(mean, forwardCanvas)), 0.99, "ribbon normal \(mean) vs pointer forward \(forwardCanvas)")
    // Without the pointer angle the normal would be the raw finger direction (canvas +Z): not so here.
    XCTAssertLessThan(abs(simd_dot(mean, Vec3(0, 0, 1))), 0.92)
  }

  func testPointerAngleSettingChangesThePitch() throws {
    let hands = PaintDemo.circleHands()
    let flat = try PaintRig(hands: hands, size: 0.2) { $0.pointerAngleDegrees = 0 }
    flat.run(seconds: 2.2)
    let cp = try XCTUnwrap(flat.commits.all.first).record.controlPoints[40]
    // 0 degrees: only the 180 degree yaw; forward is the reversed finger direction.
    XCTAssertLessThan(cp.orientation.rotate(.unityForward).z, -0.99)
  }

  // MARK: Pre-roll (TIN-08)

  func testPreRollStartsTheStrokeWhereThePinchBegan() throws {
    // Sweeping at 0.5 m/s with a thin brush (every frame spawns). Pre-roll 0.06 s starts the
    // stroke 3 cm and 60 ms earlier along the path than the detection frame.
    func firstStroke(preRoll: Double) throws -> StrokeCommit {
      let rig = try PaintRig(hands: sweep(speed: 0.5, pinches: [0.5 ... 1.0]), size: 0.05) {
        $0.preRollSeconds = preRoll
      }
      rig.run(seconds: 1.3)
      return try XCTUnwrap(rig.commits.all.first)
    }
    let plain = try firstStroke(preRoll: 0)
    let rolled = try firstStroke(preRoll: 0.06)
    let dx = plain.record.controlPoints[0].position.x - rolled.record.controlPoints[0].position.x
    XCTAssertEqual(dx, 0.3, accuracy: 0.08, "decimetres: 0.5 m/s x 0.06 s = 3 cm")
    XCTAssertEqual(head(plain) - head(rolled), 60, accuracy: 15)
    XCTAssertEqual(rolled.record.controlPoints.count - plain.record.controlPoints.count, 5, accuracy: 2)
    // The rest of the stroke is the same.
    XCTAssertEqual(tail(plain), tail(rolled), accuracy: 12)
    // Pre-roll poses carry their own sample times: timestamps still never go back.
    let ts = rolled.record.controlPoints.map(\.timestampMs)
    XCTAssertEqual(ts, ts.sorted())
  }

  func testPreRollNeverReachesBackIntoThePreviousStroke() throws {
    // A second pinch 30 ms after the first ended, with a 120 ms pre-roll window.
    let hands = sweep(speed: 0.5, pinches: [0.5 ... 1.0, 1.03 ... 1.5])
    let rig = try PaintRig(hands: hands, size: 0.05) { $0.preRollSeconds = 0.12 }
    rig.run(seconds: 1.8)
    let strokes = rig.commits.all
    XCTAssertEqual(strokes.count, 2)
    XCTAssertGreaterThan(head(strokes[1]), tail(strokes[0]))
  }

  func testNoPreRollByDefault() {
    XCTAssertEqual(PaintSettings(brush: UUID(), color: SIMD4(1, 1, 1, 1), size: 1).preRollSeconds, 0)
  }

  // MARK: Pinch thresholds (TIN-02)

  func testPinchThresholdsDefaultToTheSharedConfig() {
    let s = PaintSettings(brush: UUID(), color: SIMD4(1, 1, 1, 1), size: 1)
    XCTAssertEqual(s.pinchEngage, HysteresisConfig.pinch.engage)
    XCTAssertEqual(s.pinchRelease, HysteresisConfig.pinch.release)
    XCTAssertEqual(s.pointerAngleDegrees, 25)
  }

  func testPinchThresholdOverridesStillReachTheDetector() throws {
    // The fixture's pinch is 4 mm apart. Default 18 mm engage: paints.
    let hands = sweep(speed: 0.2, pinches: [0.3 ... 0.8])
    let normal = try PaintRig(hands: hands, size: 0.2)
    normal.run(seconds: 1.2)
    XCTAssertEqual(normal.commits.all.count, 1)
    // Engage override below 4 mm: never engages.
    let strict = try PaintRig(hands: hands, size: 0.2) { $0.pinchEngage = 0.002 }
    strict.run(seconds: 1.2)
    XCTAssertTrue(strict.commits.all.isEmpty)
    // Release override below 4 mm: releases on the frame after it engaged, a one-point stroke.
    let twitchy = try PaintRig(hands: hands, size: 0.2) { $0.pinchRelease = 0.003 }
    twitchy.run(seconds: 1.2)
    XCTAssertTrue(twitchy.commits.all.isEmpty)
  }

  // MARK: Pressure source (BRG-19, TIN-10)

  func testConstantPressureByDefault() throws {
    let rig = try PaintRig(hands: sweep(speed: 1.0, pinches: [0.3 ... 0.8]), size: 0.2)
    rig.run(seconds: 1.2)
    let c = try XCTUnwrap(rig.commits.all.first)
    XCTAssertTrue(c.record.controlPoints.allSatisfy { $0.pressure == 1 })
  }

  func testSpeedPressureThinsFastStrokes() throws {
    // 1 m/s sweep, then the hand stops (pinch held): pressure falls while moving and recovers at rest.
    let hands = PaintDemo.scriptedHand(pinches: [0.3 ... 1.5]) { t in
      Vec3(-0.5 + Float(min(t, 0.9)), 1.35, -0.5)
    }
    let rig = try PaintRig(hands: hands, size: 0.2) { $0.pressureSource = .speed }
    rig.run(seconds: 1.8)
    let cps = try XCTUnwrap(rig.commits.all.first).record.controlPoints
    XCTAssertEqual(cps[0].pressure, 1, "no speed yet at the first point")
    let moving = cps.filter { $0.timestampMs > 600 && $0.timestampMs < 850 }
    XCTAssertFalse(moving.isEmpty)
    XCTAssertTrue(moving.allSatisfy { $0.pressure < 0.6 && $0.pressure >= 0.4 }, "\(moving.map(\.pressure))")
    XCTAssertGreaterThan(try XCTUnwrap(cps.last).pressure, 0.95, "at rest again")
  }
}
