// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// Surface paint (feature 3): with "Surface" on, a stroke started near a real surface is drawn onto it (2 mm above), its
// brush lying flat; a stroke started in the air, or with the setting off, is drawn where the hand is.

import BrushKit
import Foundation
import PlumeInput
import PlumeMath
import TiltFormat
import XCTest
import simd
@testable import PlumeRender

final class SurfacePaintTests: XCTestCase {
  /// A hand sweeping +X over 0.6 s at `y`, `z`, wobbling a centimetre up and down (and in and out).
  private func sweep(y: Float = 1.3, z: Float = -0.5) -> ScriptedHandSource {
    PaintDemo.scriptedHand(pinches: [0.3 ... 0.9]) { t in
      let u = Float(max(0, min(1, (t - 0.3) / 0.6)))
      let w = 0.01 * sin(u * 20)
      return Vec3(-0.15 + 0.3 * u, y + w, z + w)
    }
  }

  private func draw(hands: ScriptedHandSource, room: RoomGeometry?, surface: Bool = true,
                    brush: String = "Marker") throws -> [ControlPoint] {
    let rig = try PaintRig(hands: hands, brushName: brush, size: 0.4) { $0.surfacePaint = surface }
    if let room { rig.controller.room = { room } }
    rig.run(seconds: 1.2)
    let commit = try XCTUnwrap(rig.commits.all.first, "\(brush) committed nothing")
    return commit.record.controlPoints
  }

  /// Where the brush tip starts for `sweep()` in the room (world metres; world-origin placement: canvas dm, z flipped).
  /// The tip is not the scripted fingertip (the estimator's tip offset), so the surfaces are placed from it.
  private func freeStart() throws -> Vec3 {
    let p = try XCTUnwrap(try draw(hands: sweep(), room: nil, surface: false).first).position
    return Vec3(p.x, p.y, -p.z) * 0.1
  }

  func testAStrokeNearATableIsDrawnOntoItLyingFlat() throws {
    let tip = try freeStart()
    let height = tip.y - 0.02
    let table = RoomSurface(SupportSurface(height: height, center: SIMD2(0, tip.z), size: SIMD2(2, 1)))
    let cps = try draw(hands: sweep(), room: RoomGeometry(surfaces: [table]))
    XCTAssertGreaterThan(cps.count, 5)
    // World-origin placement: canvas decimetres; the stroke 2 mm above the table.
    for cp in cps { XCTAssertEqual(cp.position.y, (height + 0.002) * 10, accuracy: 1e-3) }
    XCTAssertGreaterThan(cps.last!.position.x - cps.first!.position.x, 2.5, "it still follows the hand along the table")
    // The brush faces up (canvas +Y): ribbons lie on the table.
    for cp in cps {
      let forward = cp.orientation.act(Vec3(0, 0, 1))
      XCTAssertEqual(forward.y, 1, accuracy: 1e-3)
    }
  }

  func testAStrokeNearAWallIsDrawnOntoIt() throws {
    let tip = try freeStart()
    // A wall 2 cm beyond the tip, facing the user (+z).
    let wallZ = tip.z - 0.02
    let wall = RoomSurface(center: SIMD3(0, 1.25, wallZ), axisU: SIMD3(1, 0, 0), axisV: SIMD3(0, 1, 0),
                           halfExtent: SIMD2(2, 1.25))
    let cps = try draw(hands: sweep(), room: RoomGeometry(surfaces: [wall]))
    // Canvas +Z is world -Z.
    for cp in cps { XCTAssertEqual(cp.position.z, -(wallZ + 0.002) * 10, accuracy: 1e-3) }
    for cp in cps {
      let forward = cp.orientation.act(Vec3(0, 0, 1))
      XCTAssertEqual(forward.z, -1, accuracy: 1e-3, "facing out of the wall, towards the user")
    }
  }

  func testAStrokeOnAMeshFollowsIt() throws {
    let tip = try freeStart()
    // A box (reconstruction-mesh form) whose top is 2 cm under the tip.
    let top = tip.y - 0.02
    let box = RoomMesh.box(center: SIMD3(0, top - 0.3, tip.z), size: SIMD3(1, 0.6, 0.6))
    let cps = try draw(hands: sweep(), room: RoomGeometry(meshes: [box]))
    for cp in cps { XCTAssertEqual(cp.position.y, (top + 0.002) * 10, accuracy: 1e-3) }
  }

  func testInTheAirOrWithSurfaceOffTheStrokeIsFree() throws {
    let tip = try freeStart()
    let far = RoomSurface(SupportSurface(height: tip.y - 0.10, center: SIMD2(0, tip.z), size: SIMD2(2, 1)))
    let air = try draw(hands: sweep(), room: RoomGeometry(surfaces: [far]))
    XCTAssertGreaterThan(Set(air.map { ($0.position.y * 1000).rounded() }).count, 3, "10 cm up: the wobble is kept")
    let near = RoomSurface(SupportSurface(height: tip.y - 0.02, center: SIMD2(0, tip.z), size: SIMD2(2, 1)))
    let off = try draw(hands: sweep(), room: RoomGeometry(surfaces: [near]), surface: false)
    XCTAssertGreaterThan(Set(off.map { ($0.position.y * 1000).rounded() }).count, 3, "Surface off")
  }

  func testFlatPointerKeepsUpNearTheHandsUp() {
    let pointer = TrTransform(translation: .zero, rotation: Quat(angle: 0.3, axis: Vec3(0, 1, 0)), scale: 1)
    // World-origin room: tbRoomFromWorld = scale 10 with z flipped; a world +z normal is canvas -z.
    let m = simd_float4x4(diagonal: SIMD4(10, 10, -10, 1))
    let flat = StrokeController.flatPointer(pointer, normalWorld: Vec3(0, 0, 1), tbRoomFromWorld: m)
    XCTAssertEqual(flat.rotation.act(Vec3(0, 0, 1)).z, -1, accuracy: 1e-4)
    XCTAssertEqual(flat.rotation.act(Vec3(0, 1, 0)).y, 1, accuracy: 1e-4, "the hand's up stays up")
  }
}
