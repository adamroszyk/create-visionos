// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.

import XCTest
import simd
import PlumeMath
@testable import PlumeInput

final class SupportSurfaceTests: XCTestCase {
  let floor = SupportSurface(height: 0, center: .zero, size: SIMD2(6, 6))
  let table = SupportSurface(height: 0.74, center: SIMD2(1, -1), size: SIMD2(1.2, 0.8))

  func testTheHighestSurfaceInReachUnderTheHandWins() {
    XCTAssertEqual(SurfaceSnap.surface(under: Vec3(1, 0.80, -1), in: [floor, table]), table)
    XCTAssertEqual(SurfaceSnap.surface(under: Vec3(1, 0.72, -1), in: [floor, table]), table, "a hand sunk into the table")
    XCTAssertEqual(SurfaceSnap.surface(under: Vec3(-2, 0.05, 2), in: [floor, table]), floor)
  }

  func testNothingIsInReachHighAboveOrBesideASurface() {
    XCTAssertNil(SurfaceSnap.surface(under: Vec3(1, 1.1, -1), in: [floor, table]), "36 cm above the table")
    XCTAssertNil(SurfaceSnap.surface(under: Vec3(2.0, 0.78, -1), in: [floor, table]), "beside the table, above the floor")
    XCTAssertNotNil(SurfaceSnap.surface(under: Vec3(1.63, 0.78, -1), in: [table]), "just past the detected edge")
  }

  func testAPlaneAnchorWithAVerticalYAxis() throws {
    // Turned 30 degrees about Y, 1.2 x 0.8 m, plane normal along local Y.
    let m = simd_float4x4(simd_quatf(angle: .pi / 6, axis: SIMD3(0, 1, 0)))
    var t = m
    t.columns.3 = SIMD4(1, 0.74, -1, 1)
    let s = try XCTUnwrap(SupportSurface(worldFromExtent: t, width: 1.2, height: 0.8))
    XCTAssertEqual(s.height, 0.74, accuracy: 1e-6)
    XCTAssertEqual(s.halfExtent, SIMD2(0.6, 0.4))
    let corner = Vec3(1, 0.74, -1) + simd_quatf(angle: .pi / 6, axis: SIMD3(0, 1, 0)).act(Vec3(0.58, 0, 0.38))
    XCTAssertTrue(s.contains(corner))
    XCTAssertFalse(s.contains(Vec3(1, 0.74, -1) + simd_quatf(angle: .pi / 6, axis: SIMD3(0, 1, 0)).act(Vec3(0.58, 0, 0.5))))
  }

  func testAPlaneAnchorWithAVerticalZAxisAndAWall() throws {
    // Normal along local Z: the rectangle spans local X and Y.
    var t = simd_float4x4(simd_quatf(angle: -.pi / 2, axis: SIMD3(1, 0, 0)))
    t.columns.3 = SIMD4(0, 0.5, 0, 1)
    let s = try XCTUnwrap(SupportSurface(worldFromExtent: t, width: 2, height: 1))
    XCTAssertTrue(s.contains(Vec3(0.9, 0.5, 0.45)))
    XCTAssertFalse(s.contains(Vec3(0.9, 0.5, 0.7)))
    // A wall: neither Y nor Z is vertical enough.
    let wall = simd_float4x4(simd_quatf(angle: .pi / 4, axis: SIMD3(1, 0, 0)))
    XCTAssertNil(SupportSurface(worldFromExtent: wall, width: 1, height: 1))
  }
}
