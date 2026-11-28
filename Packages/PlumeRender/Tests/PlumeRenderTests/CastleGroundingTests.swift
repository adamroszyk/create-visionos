// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// Castle strokes meet the ground while they are drawn: laid level on a real table under the hand (or level at the
// start height without one), towers standing on it, bridges left in the air. The snapped heights are what the
// control points record, so the saved stroke reloads on the table too.

import BrushKit
import Foundation
import PlumeInput
import PlumeMath
import TiltFormat
import XCTest
import simd
@testable import PlumeRender

final class CastleGroundingTests: XCTestCase {
  /// A table top at 1.30 m, a metre square around the origin's x and the hand's z.
  static let table = SupportSurface(height: 1.30, center: SIMD2(0, -0.5), size: SIMD2(2, 1))

  /// A hand sweeping +X over 0.6 s with a few centimetres of wobble, 4-6 cm above the table.
  private func wobblySweep() -> ScriptedHandSource {
    PaintDemo.scriptedHand(pinches: [0.3 ... 0.9]) { t in
      let u = Float(max(0, min(1, (t - 0.3) / 0.6)))
      return Vec3(-0.15 + 0.3 * u, 1.35 + 0.01 * sin(u * 20), -0.5)
    }
  }

  /// A hand rising 25 cm straight up from 3 cm above the table.
  private func liftUp() -> ScriptedHandSource {
    PaintDemo.scriptedHand(pinches: [0.3 ... 0.9]) { t in
      let u = Float(max(0, min(1, (t - 0.3) / 0.6)))
      return Vec3(0, 1.33 + 0.25 * u, -0.5)
    }
  }

  private func draw(_ brush: String, hands: ScriptedHandSource, surfaces: [SupportSurface]) throws -> [ControlPoint] {
    let rig = try PaintRig(hands: hands, brushName: brush, size: 0.4)
    rig.controller.surfaces = { surfaces }
    rig.run(seconds: 1.2)
    let commit = try XCTUnwrap(rig.commits.all.first, "\(brush) committed nothing")
    return commit.record.controlPoints
  }

  func testAWallLandsLevelOnTheTableUnderTheHand() throws {
    let cps = try draw("CastleWall", hands: wobblySweep(), surfaces: [Self.table])
    XCTAssertGreaterThan(cps.count, 5)
    // World-origin placement: canvas decimetres, the table at 13.0. The first point is the ground; the rest keep only
    // the hand's rise above where the stroke started (the builder reads it as "grow taller here"), a few cm of wobble.
    XCTAssertEqual(cps[0].position.y, 13.0, accuracy: 1e-3)
    for cp in cps { XCTAssertEqual(cp.position.y, 13.0, accuracy: 0.5) }
    XCTAssertGreaterThan(cps.last!.position.x - cps.first!.position.x, 2.5, "the wall still runs along the sweep")
  }

  func testWithoutASurfaceAWallStaysLevelAtItsStartHeight() throws {
    let cps = try draw("CastleWall", hands: wobblySweep(), surfaces: [])
    let y0 = cps[0].position.y
    XCTAssertGreaterThan(y0, 13.3, "where the pinch started (the brush tip sits a little above the scripted fingertip)")
    for cp in cps { XCTAssertEqual(cp.position.y, y0, accuracy: 0.5, "level at the start height, plus the hand's rise") }
  }

  func testATableOutOfReachIsIgnored() throws {
    let low = SupportSurface(height: 1.0, center: SIMD2(0, -0.5), size: SIMD2(2, 1))
    let cps = try draw("CastleWall", hands: wobblySweep(), surfaces: [low])
    XCTAssertGreaterThan(cps[0].position.y, 13.3, "35 cm above the table is drawing in the air")
  }

  func testATowerStandsOnTheTableAndRisesWithTheHand() throws {
    let cps = try draw("CastleTower", hands: liftUp(), surfaces: [Self.table])
    XCTAssertEqual(cps[0].position.y, 13.0, accuracy: 1e-3, "the foot lands on the table")
    XCTAssertGreaterThan(cps.last!.position.y, 15.0, "the rest follows the hand up")
  }

  func testABridgeIsDrawnInTheAir() throws {
    let cps = try draw("CastleBridge", hands: wobblySweep(), surfaces: [Self.table])
    XCTAssertGreaterThan(cps[0].position.y, 13.3)
    XCTAssertGreaterThan(Set(cps.map { ($0.position.y * 1000).rounded() }).count, 2, "the deck keeps the hand's height")
  }

  func testOtherBrushesIgnoreSurfaces() throws {
    let cps = try draw("Marker", hands: wobblySweep(), surfaces: [Self.table])
    XCTAssertGreaterThan(cps[0].position.y, 13.3)
  }

  func testHoveringWithACastleBrushShowsAGhostAndOtherBrushesDoNot() throws {
    func translucentMeshes(_ brush: String) throws -> Int {
      let catalog = try BrushCatalog.bundled()
      let desc = try XCTUnwrap(catalog.descriptor(named: brush))
      var s = PaintSettings(brush: desc.guid, color: SIMD4(0.9, 0.8, 0.7, 1), size: 0.3)
      s.paintingEnabled = true
      let controller = StrokeController(catalog: catalog, hands: PaintDemo.hoverHands(radius: 0),
                                        settings: PaintSettingsBox(s))
      controller.surfaces = { [Self.table] }
      let head = simd_float4x4(SIMD4(1, 0, 0, 0), SIMD4(0, 1, 0, 0), SIMD4(0, 0, 1, 0), SIMD4(0, 1.6, 0, 1))
      let worldFromTb = AxisConvention.unityToRealityKit * simd_float4x4(diagonal: SIMD4(0.1, 0.1, 0.1, 1))
      var count = 0
      for i in 0 ..< 120 {
        let ctx = LiveFrameContext(time: Double(i) / 90, frameIndex: i, headPose: head,
                                   tbRoomFromWorld: worldFromTb.inverse, worldFromTbRoom: worldFromTb, placed: true)
        count = controller.updateLiveStrokes(ctx).meshes.filter { $0.blend == .premultipliedAlpha }.count
      }
      return count
    }
    XCTAssertEqual(try translucentMeshes("CastleWall"), 1)
    XCTAssertEqual(try translucentMeshes("Marker"), 0)
  }
}
