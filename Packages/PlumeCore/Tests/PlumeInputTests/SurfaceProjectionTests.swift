// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.

import Foundation
import simd
import XCTest
@testable import PlumeInput

final class SurfaceProjectionTests: XCTestCase {
  let tableID = UUID(), wallID = UUID()
  /// A 1.2 x 0.8 m table top at 0.75 m, centred at (0, 0.75, -0.6).
  var table: RoomSurface {
    RoomSurface(SupportSurface(height: 0.75, center: SIMD2(0, -0.6), size: SIMD2(1.2, 0.8)), id: tableID)
  }
  /// A wall at z = -1.5 facing +z, 4 m wide, from the floor to 2.5 m.
  var wall: RoomSurface {
    RoomSurface(id: wallID, center: SIMD3(0, 1.25, -1.5), axisU: SIMD3(1, 0, 0), axisV: SIMD3(0, 1, 0),
                halfExtent: SIMD2(2, 1.25))
  }

  func testATipNearATableLandsOnItFacingUp() throws {
    let room = RoomGeometry(surfaces: [table])
    let hit = try XCTUnwrap(SurfaceProjection().nearest(to: SIMD3(0.1, 0.78, -0.5), in: room))
    XCTAssertEqual(hit.point.y, 0.75, accuracy: 1e-5)
    XCTAssertEqual(hit.point.x, 0.1, accuracy: 1e-5)
    XCTAssertEqual(hit.normal, SIMD3(0, 1, 0))
    XCTAssertEqual(hit.distance, 0.03, accuracy: 1e-5)
    XCTAssertEqual(hit.source, .plane(tableID))
  }

  func testOutOfReachOrOffTheEdgeIsFree() {
    let room = RoomGeometry(surfaces: [table])
    XCTAssertNil(SurfaceProjection().nearest(to: SIMD3(0, 0.80, -0.6), in: room), "5 cm above: out of the 4 cm reach")
    XCTAssertNil(SurfaceProjection().nearest(to: SIMD3(0.7, 0.76, -0.6), in: room), "10 cm past the table edge")
    XCTAssertNotNil(SurfaceProjection().nearest(to: SIMD3(0.62, 0.76, -0.6), in: room), "2 cm past: within the margin")
  }

  func testTheNormalFacesTheHandOnEitherSideOfAWall() throws {
    let room = RoomGeometry(surfaces: [wall])
    let front = try XCTUnwrap(SurfaceProjection().nearest(to: SIMD3(0, 1.2, -1.47), in: room))
    XCTAssertEqual(front.normal.z, 1, accuracy: 1e-5)
    XCTAssertEqual(front.point.z, -1.5, accuracy: 1e-5)
    let behind = try XCTUnwrap(SurfaceProjection().nearest(to: SIMD3(0, 1.2, -1.53), in: room))
    XCTAssertEqual(behind.normal.z, -1, accuracy: 1e-5)
  }

  func testAPlaneAnchorWallFrameGivesAHorizontalNormalWhicheverAxisARKitUses() {
    // Extent frame with the plane in local x-y (normal z) and with the plane in local x-z (normal y).
    let xy = simd_float4x4(columns: (SIMD4(1, 0, 0, 0), SIMD4(0, 1, 0, 0), SIMD4(0, 0, 1, 0), SIMD4(0, 1, -2, 1)))
    let xz = simd_float4x4(columns: (SIMD4(1, 0, 0, 0), SIMD4(0, 0, 1, 0), SIMD4(0, -1, 0, 0), SIMD4(0, 1, -2, 1)))
    for m in [xy, xz] {
      let s = RoomSurface(id: UUID(), worldFromExtent: m, width: 3, height: 2, vertical: true)
      XCTAssertTrue(s.isVertical)
      XCTAssertEqual(abs(s.normal.z), 1, accuracy: 1e-5)
      XCTAssertEqual(abs(s.axisV.y), 1, accuracy: 1e-5, "the height runs up the wall")
      XCTAssertEqual(s.halfExtent, SIMD2(1.5, 1))
    }
    // A floor in either convention: the normal is vertical.
    let floorXZ = simd_float4x4(columns: (SIMD4(1, 0, 0, 0), SIMD4(0, 1, 0, 0), SIMD4(0, 0, 1, 0), SIMD4(0, 0, 0, 1)))
    XCTAssertTrue(RoomSurface(id: UUID(), worldFromExtent: floorXZ, width: 3, height: 2, vertical: false).isHorizontal)
  }

  func testAMeshTriangleTakesTheTipAndItsNormalFacesIt() throws {
    // A 1 m box standing on the floor in front of the user: its top at y = 1.
    let box = RoomMesh.box(center: SIMD3(0, 0.5, -1), size: SIMD3(1, 1, 1))
    let room = RoomGeometry(meshes: [box])
    let top = try XCTUnwrap(SurfaceProjection().nearest(to: SIMD3(0.2, 1.03, -1.1), in: room))
    XCTAssertEqual(top.point.y, 1, accuracy: 1e-5)
    XCTAssertEqual(top.normal.y, 1, accuracy: 1e-4)
    let side = try XCTUnwrap(SurfaceProjection().nearest(to: SIMD3(0.1, 0.5, -0.48), in: room))
    XCTAssertEqual(side.point.z, -0.5, accuracy: 1e-5)
    XCTAssertEqual(side.normal.z, 1, accuracy: 1e-4)
    XCTAssertNil(SurfaceProjection().nearest(to: SIMD3(0, 1.2, -1), in: room))
  }

  func testTheNearestOfSeveralSurfacesWins() throws {
    let box = RoomMesh.box(center: SIMD3(0, 0.5, -1), size: SIMD3(1, 1, 1))
    let room = RoomGeometry(surfaces: [table], meshes: [box])
    // 1 cm over the table, 3 cm in front of the box: the table.
    let hit = try XCTUnwrap(SurfaceProjection().nearest(to: SIMD3(0, 0.76, -0.47), in: room))
    XCTAssertEqual(hit.source, .plane(tableID))
  }

  func testAStrokeStaysOnTheSurfaceItStartedOn() throws {
    // A table top meeting a wall: a stroke started on the table and drawn up the wall stays on the table plane until
    // the hand is 10 cm off it; the wall cannot take it meanwhile.
    let wallBehind = RoomSurface(id: wallID, center: SIMD3(0, 1.25, -1.0), axisU: SIMD3(1, 0, 0),
                                 axisV: SIMD3(0, 1, 0), halfExtent: SIMD2(2, 1.25))
    let room = RoomGeometry(surfaces: [table, wallBehind])
    var proj = SurfaceProjection()
    XCTAssertEqual(proj.project(SIMD3(0, 0.77, -0.95), in: room)?.source, .plane(tableID), "starts on the table")
    // 2 cm from the wall, 4 cm over the table: the table still holds it.
    let held = try XCTUnwrap(proj.project(SIMD3(0, 0.79, -0.98), in: room))
    XCTAssertEqual(held.source, .plane(tableID))
    XCTAssertEqual(held.point.y, 0.75, accuracy: 1e-5)
    // 12 cm over the table: the table lets go; the wall, 1 cm away, takes it.
    XCTAssertEqual(proj.project(SIMD3(0, 0.87, -0.99), in: room)?.source, .plane(wallID))
    XCTAssertEqual(proj.locked, .plane(wallID))
    proj.reset()
    XCTAssertNil(proj.locked)
    // Free when nothing is near.
    XCTAssertNil(proj.project(SIMD3(0, 1.6, 0), in: room))
  }

  func testAHandSinkingIntoTheTableKeepsPaintingOnTop() throws {
    let room = RoomGeometry(surfaces: [table])
    var proj = SurfaceProjection()
    XCTAssertEqual(proj.project(SIMD3(0, 0.77, -0.6), in: room)?.normal, SIMD3(0, 1, 0))
    let sunk = try XCTUnwrap(proj.project(SIMD3(0, 0.73, -0.6), in: room))
    XCTAssertEqual(sunk.normal, SIMD3(0, 1, 0), "2 cm into the table: still the top side")
    XCTAssertEqual(sunk.point.y, 0.75, accuracy: 1e-5)
    // Starting under it (a hand under a glass shelf) paints its underside.
    var under = SurfaceProjection()
    XCTAssertEqual(under.project(SIMD3(0, 0.72, -0.6), in: room)?.normal, SIMD3(0, -1, 0))
  }

  func testClosestPointOnTriangleRegions() {
    let a = SIMD3<Float>(0, 0, 0), b = SIMD3<Float>(1, 0, 0), c = SIMD3<Float>(0, 1, 0)
    XCTAssertLessThan(simd_distance(SurfaceProjection.closestPointOnTriangle(SIMD3(0.2, 0.2, 1), a, b, c), SIMD3(0.2, 0.2, 0)), 1e-6)
    XCTAssertEqual(SurfaceProjection.closestPointOnTriangle(SIMD3(-1, -1, 0), a, b, c), a)
    XCTAssertEqual(SurfaceProjection.closestPointOnTriangle(SIMD3(2, -0.5, 0), a, b, c), b)
    XCTAssertEqual(SurfaceProjection.closestPointOnTriangle(SIMD3(0.5, -1, 0), a, b, c), SIMD3(0.5, 0, 0))
    let e = SurfaceProjection.closestPointOnTriangle(SIMD3(1, 1, 0), a, b, c)
    XCTAssertEqual(e.x, 0.5, accuracy: 1e-6)
    XCTAssertEqual(e.y, 0.5, accuracy: 1e-6)
  }

  func testBoxMeshIsClosedAndOutward() {
    let box = RoomMesh.box(center: .zero, size: SIMD3(2, 2, 2))
    XCTAssertEqual(box.triangleCount, 12)
    for t in 0 ..< 12 {
      let a = box.positions[Int(box.indices[t * 3])], b = box.positions[Int(box.indices[t * 3 + 1])]
      let c = box.positions[Int(box.indices[t * 3 + 2])]
      let n = simd_cross(b - a, c - a)
      XCTAssertGreaterThan(simd_dot(n, (a + b + c) / 3), 0, "triangle \(t) faces out")
    }
  }
}
