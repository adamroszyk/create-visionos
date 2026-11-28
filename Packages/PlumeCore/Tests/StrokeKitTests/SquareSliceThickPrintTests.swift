// Copyright 2026 100visionapps. Portions derived from Tilt Brush, Copyright 2020 Google LLC.
// Licensed under the Apache License, Version 2.0. See LICENSE and NOTICE.
//
// Tests for the SquareBrush, SliceBrush, ThickGeometryBrush and Square3DPrintBrush ports
// (Sources/StrokeKit/Brushes), which port Assets/Scripts/Brushes/{SquareBrush,SliceBrush,
// ThickGeometryBrush,Square3DPrintBrush}.cs. Expected positions are worked out by hand from the C#.

import XCTest
import simd
import PlumeMath
import BrushKit
import TiltFormat
@testable import StrokeKit

// MARK: - Helpers (private so they cannot collide with other StrokeKit test files)

private let catalog: BrushCatalog = try! BrushCatalog.bundled()

private func descriptor(_ name: String) -> BrushDescriptor { catalog.descriptor(named: name)! }

/// `count` control points from `from`, `step` apart, all with the same pointer orientation and pressure.
private func straight(_ from: Vec3, step: Vec3, count: Int, orientation: Quat = .identity,
                      pressure: Float = 1) -> [ControlPoint] {
  (0 ..< count).map {
    ControlPoint(position: from + step * Float($0), orientation: orientation, pressure: pressure,
                 timestampMs: UInt32($0 * 10))
  }
}

private func points(_ positions: [Vec3], orientation: Quat = .identity) -> [ControlPoint] {
  positions.enumerated().map {
    ControlPoint(position: $0.element, orientation: orientation, pressure: 1, timestampMs: UInt32($0.offset * 10))
  }
}

private let white = SIMD4<Float>(1, 1, 1, 1)

/// The geometry StrokeGenerator.regenerate produces for `cps` (the Tilt Brush load path).
private func generate(_ desc: BrushDescriptor, _ cps: [ControlPoint], size: Float, seed: Int32 = 1,
                      color: SIMD4<Float> = white, scale: Float = 1) throws -> GeometryPool {
  var r = StrokeRecord(brushIndex: 0, color: color, brushSize: size, controlPoints: cps)
  r.seed = seed
  r.brushScale = scale
  let cat = BrushCatalog(brushes: catalog.brushes.map { $0.guid == desc.guid ? desc : $0 })
  return try XCTUnwrap(try StrokeGenerator.regenerate(r, brushGuid: desc.guid, catalog: cat)).geometry
}

/// Same sequence as StrokeGenerator.regenerate, but keeps the brush for inspection.
private func drive(_ desc: BrushDescriptor, _ cps: [ControlPoint], size: Float, seed: Int32 = 1,
                   color: SIMD4<Float> = white, scale: Float = 1) -> GeometryBrush {
  let cp0 = cps[0]
  let brush = BrushFactory.make(desc, xf: .TRS(cp0.position, cp0.orientation, scale), color: color, sizePS: size,
                                seed: seed, mode: .loading)! as! GeometryBrush
  for cp in cps { brush.updatePositionLS(.TRS(cp.position, cp.orientation, scale), pressure: cp.pressure) }
  brush.applyChangesToVisuals()
  return brush
}

private func assertEqual(_ a: Vec3, _ b: Vec3, accuracy: Float = 1e-5, _ message: String = "",
                         file: StaticString = #filePath, line: UInt = #line) {
  XCTAssertEqual(a.x, b.x, accuracy: accuracy, "x \(message)", file: file, line: line)
  XCTAssertEqual(a.y, b.y, accuracy: accuracy, "y \(message)", file: file, line: line)
  XCTAssertEqual(a.z, b.z, accuracy: accuracy, "z \(message)", file: file, line: line)
}

private func tri(_ g: GeometryPool, _ i: Int) -> [Int32] { Array(g.tris[(i * 3) ..< (i * 3 + 3)]) }

// MARK: - SquareBrush

final class SquareBrushTests: XCTestCase {
  static let desc = descriptor("SquarePaper")

  /// Straight stroke along +X with an identity pointer: nMove = +X, so ComputeSurfaceFrameNew gives
  /// nRight = +Y and nSurface = +Z. Size 1: half width 0.5, half height 0.5 * 0.375.
  func testStraightStrokeHasTheEightVertSquareSectionAtEveryKnot() throws {
    let color = SIMD4<Float>(0.8, 0.4, 0.2, 0.5)
    let g = try generate(Self.desc, straight(.zero, step: Vec3(1, 0, 0), count: 4), size: 1, color: color)
    // Three knots with geometry: 16 verts for the first, 8 more for each other (8 shared), 8 tris per
    // knot plus 2 for the start cap and 2 for the end cap.
    XCTAssertEqual(g.numVerts, 32)
    XCTAssertEqual(g.numTris, 28)
    XCTAssertTrue(g.verifySizes())
    XCTAssertTrue(g.layout.useNormals && g.layout.useColors && !g.layout.useTangents)
    XCTAssertEqual(g.layout.texcoord0.size, 2)
    XCTAssertTrue(g.tangents.isEmpty, "SquareBrush has no tangents")

    let r = Vec3(0, 0.5, 0), u = Vec3(0, 0, 0.5 * 0.375)
    let s = Vec3(0, 0, 1), rt = Vec3(0, 1, 0)
    // BBR_B, BBR_R, BTL_T, BTL_L, BTR_T, BTR_R, BBL_B, BBL_L
    let offsets: [Vec3] = [-u + r, -u + r, u - r, u - r, u + r, u + r, -u - r, -u - r]
    let normals: [Vec3] = [-s, rt, s, -rt, s, rt, -s, -rt]
    for x in 0 ..< 4 {
      // The back verts of knot k are the front verts of knot k-1 (shared): rings at x = 0 ... 3.
      for j in 0 ..< 8 {
        let v = x * 8 + j
        assertEqual(g.vertices[v], Vec3(Float(x), 0, 0) + offsets[j], "vert \(v)")
        assertEqual(g.normals[v], normals[j], "normal \(v)")
      }
    }
    // Colour is the stroke's Color32 with alpha forced to 255; uv is the constant (0.5, 0.5).
    var expected = unityColor32(color)
    expected.w = 255
    XCTAssertTrue(g.colors.allSatisfy { $0 == expected })
    XCTAssertTrue(g.texcoord0.allSatisfy { $0 == Vec4(0.5, 0.5, 0, 0) })

    // Knot 1 (vertex base 0, tri base 0): BTR_T, BTL_T, FTR_T then FTR_T, BTL_T, FTL_T ...
    XCTAssertEqual(tri(g, 0), [4, 2, 12])
    XCTAssertEqual(tri(g, 1), [12, 2, 10])
    // ... the right quads ...
    XCTAssertEqual(tri(g, 2), [5, 13, 1])
    // ... and the start cap (tris 8 and 9).
    XCTAssertEqual(tri(g, 8), [5, 1, 3])
    XCTAssertEqual(tri(g, 9), [3, 1, 7])
    // Knot 3 (vertex base 16, tri base 18) closes the stroke with the end cap (tris 8 and 9 of the knot).
    XCTAssertEqual(tri(g, 18 + 8), [16 + 13, 16 + 11, 16 + 9])
    XCTAssertEqual(tri(g, 18 + 9), [16 + 9, 16 + 11, 16 + 15])
    XCTAssertEqual(g.tris.count, 28 * 3)
    XCTAssertTrue(g.tris.allSatisfy { $0 >= 0 && Int($0) < g.numVerts })
  }

  func testPressureDoesNotChangeSizeButTheSizeScalesTheSection() throws {
    // SquarePaper's pressure size range is [1, 1], so pressure never changes the width.
    let lo = try generate(Self.desc, straight(.zero, step: Vec3(1, 0, 0), count: 4, pressure: 0.2), size: 1)
    let hi = try generate(Self.desc, straight(.zero, step: Vec3(1, 0, 0), count: 4, pressure: 1), size: 1)
    XCTAssertEqual(lo.vertices, hi.vertices)
    // Doubling the size doubles the section, not the length.
    let big = try generate(Self.desc, straight(.zero, step: Vec3(1, 0, 0), count: 4), size: 2)
    XCTAssertEqual(big.vertices[0].y, 1.0, accuracy: 1e-5)
    XCTAssertEqual(big.vertices[0].z, -0.375, accuracy: 1e-5)
    XCTAssertEqual(big.vertices[0].x, 0, accuracy: 1e-6)
  }

  /// A reversal of direction breaks the strip: the first segment gets its end cap, the next one
  /// starts with a start cap.
  func testSharpTurnBreaksTheStripIntoTwoCappedSegments() throws {
    // Width 0.2: break angle = 2 * atan(1 / 0.2) = 157 degrees; the reversal is 180.
    let cps = points([Vec3(0, 0, 0), Vec3(1, 0, 0), Vec3(2, 0, 0), Vec3(1, 0, 0), Vec3(0, 0, 0)])
    let brush = drive(Self.desc, cps, size: 0.2)
    let knots = brush.knots
    XCTAssertTrue(knots[1].hasGeometry && knots[2].hasGeometry)
    XCTAssertFalse(knots[3].hasGeometry, "the reversal is a break")
    XCTAssertTrue(knots[4].hasGeometry && knots[4].startsGeometry)
    XCTAssertTrue(knots[2].endsGeometry, "the first segment ends at the break")
    // Segment 1: 16 + 8 verts, tris 10 + 10; segment 2: 16 verts, 8 + 2 + 2 tris.
    XCTAssertEqual(brush.geometry.numVerts, 24 + 16)
    XCTAssertEqual(brush.geometry.numTris, 20 + 12)
    XCTAssertTrue(brush.geometry.verifySizes())
  }

  /// A gentle bend does not break (a 90 degree turn at width 1 is below 2 * atan(1) = 90 only when smaller).
  func testGentleBendKeepsOneSegment() throws {
    let cps = points([Vec3(0, 0, 0), Vec3(1, 0, 0), Vec3(2, 0.4, 0), Vec3(3, 1.2, 0)])
    let brush = drive(Self.desc, cps, size: 1)
    XCTAssertTrue((1 ... 3).allSatisfy { brush.knots[$0].hasGeometry })
    XCTAssertEqual(brush.geometry.numVerts, 16 + 8 + 8)
  }

  func testIncrementalAndOneShotGenerationAgree() throws {
    let cps = points((0 ..< 12).map { Vec3(Float($0), sin(Float($0) * 0.4), 0.1 * Float($0 % 3)) })
    let oneShot = drive(Self.desc, cps, size: 0.8).geometry
    // Live drawing applies the changes after every control point.
    let cp0 = cps[0]
    let live = BrushFactory.make(Self.desc, xf: .TRS(cp0.position, cp0.orientation, 1), color: white, sizePS: 0.8,
                                 seed: 1, mode: .interactive)! as! GeometryBrush
    for cp in cps {
      live.updatePositionLS(.TRS(cp.position, cp.orientation, 1), pressure: cp.pressure)
      live.applyChangesToVisuals()
    }
    XCTAssertEqual(live.geometry.numVerts, oneShot.numVerts)
    XCTAssertEqual(live.geometry.tris, oneShot.tris)
    for (a, b) in zip(live.geometry.vertices, oneShot.vertices) { assertEqual(a, b, accuracy: 1e-4) }
  }

  func testPreviewBrushIsRebuiltEveryFrame() throws {
    let brush = BrushFactory.make(Self.desc, xf: .identity, color: white, sizePS: 1, seed: 1, mode: .preview)!
    XCTAssertTrue(brush.alwaysRebuildPreviewBrush())
    XCTAssertEqual(brush.spawnInterval(pressure01: 1), 0.002 * 10 + 0.2, accuracy: 1e-6)
  }
}

// MARK: - SliceBrush

final class SliceBrushTests: XCTestCase {
  static let desc = descriptor("Slice")

  /// +X stroke, identity pointer: frame right = +Y, up = +Z, forward = +X (worked out in the C#).
  func testStraightStrokeStacksQuadsFacingTheStrokeDirection() throws {
    let g = try generate(Self.desc, straight(.zero, step: Vec3(1, 0, 0), count: 3), size: 1)
    // Knot 1: back quad + front quad (8 verts); knot 2 shares the front quad and adds one.
    XCTAssertEqual(g.numVerts, 12)
    XCTAssertEqual(g.numTris, 6)
    XCTAssertEqual(g.layout.texcoord0.size, 3)
    XCTAssertTrue(g.layout.useNormals && g.layout.useColors && !g.layout.useTangents)
    XCTAssertTrue(g.tangents.isEmpty)

    let quad: [(Vec3, Vec3)] = [  // (offset, (u, v, _))
      (Vec3(0, -0.5, -0.5), Vec3(0, 0, 0)), (Vec3(0, -0.5, 0.5), Vec3(0, 1, 0)),
      (Vec3(0, 0.5, 0.5), Vec3(1, 1, 0)), (Vec3(0, 0.5, -0.5), Vec3(1, 0, 0)),
    ]
    for x in 0 ..< 3 {
      for j in 0 ..< 4 {
        let v = x * 4 + j
        assertEqual(g.vertices[v], Vec3(Float(x), 0, 0) + quad[j].0, "vert \(v)")
        assertEqual(g.normals[v], Vec3(1, 0, 0), "normal \(v)")
        // uvw: u, v across the quad; w is the distance along the stroke in METERS (1 unit = 0.1 m).
        XCTAssertEqual(g.texcoord0[v].x, quad[j].1.x)
        XCTAssertEqual(g.texcoord0[v].y, quad[j].1.y)
        XCTAssertEqual(g.texcoord0[v].z, Float(x) * 0.1, accuracy: 1e-6, "w of vert \(v)")
      }
    }
    XCTAssertTrue(g.colors.allSatisfy { $0.w == 255 })
  }

  /// Quirk of the original: the triangle indices are relative to the knot's first vert, so every
  /// knot draws the previous knot's front quad and the last quad has no triangles.
  func testEveryKnotDrawsThePreviousKnotsFrontQuad() throws {
    let g = try generate(Self.desc, straight(.zero, step: Vec3(1, 0, 0), count: 3), size: 1)
    // Start knot: both quads index verts 0..3, with the winding (t0, t2, t1) the original appends.
    XCTAssertEqual(tri(g, 0), [0, 2, 1])
    XCTAssertEqual(tri(g, 1), [2, 0, 3])
    XCTAssertEqual(tri(g, 2), [0, 2, 1])
    XCTAssertEqual(tri(g, 3), [2, 0, 3])
    // Second knot (vert base 4): its tris index the shared quad 4..7 = the previous front quad.
    XCTAssertEqual(tri(g, 4), [4, 6, 5])
    XCTAssertEqual(tri(g, 5), [6, 4, 7])
    XCTAssertFalse(g.tris.contains { $0 >= 8 }, "the last quad (verts 8..11) is never referenced")
  }

  func testFrameIsParallelTransportedAlongABend() throws {
    // Climb out of the XZ plane: the quad stays perpendicular to the direction of motion.
    let cps = points([Vec3(0, 0, 0), Vec3(1, 0, 0), Vec3(2, 0.5, 0), Vec3(3, 1.5, 0), Vec3(4, 3, 0)])
    let brush = drive(Self.desc, cps, size: 1)
    for k in 1 ..< brush.knots.count - 1 where brush.knots[k].hasGeometry {
      let cur = brush.knots[k]
      let tangent = (cur.point.position - brush.knots[k - 1].point.position).unityNormalized
      assertEqual(cur.qFrame.rotate(.unityForward), tangent, accuracy: 1e-4, "knot \(k) forward")
    }
    // The quads' normals are the knot's forward axis; every quad is a unit-area square of side `size`.
    let g = brush.geometry
    for q in stride(from: 0, to: g.numVerts, by: 4) {
      XCTAssertEqual(simd_distance(g.vertices[q], g.vertices[q + 1]), 1, accuracy: 1e-4)
      XCTAssertEqual(simd_distance(g.vertices[q + 1], g.vertices[q + 2]), 1, accuracy: 1e-4)
      XCTAssertEqual(simd_dot(g.vertices[q + 1] - g.vertices[q], g.normals[q]), 0, accuracy: 1e-4)
    }
  }

  func testVertexBudgetIsDoubledBecauseTheBrushIsConstructedDoubleSided() throws {
    let brush = BrushFactory.make(Self.desc, xf: .identity, color: white, sizePS: 1, seed: 1, mode: .loading)!
    XCTAssertEqual((brush as! GeometryBrush).upperBoundVertsPerKnot, 4 * 2 * 2)
    XCTAssertEqual(brush.spawnInterval(pressure01: 1), 0.0001 * 10 + 0.2, accuracy: 1e-6)
  }
}

// MARK: - ThickGeometryBrush

final class ThickGeometryBrushTests: XCTestCase {
  static let desc = descriptor("ThickGeometry")
  static let belly: Float = 1.0 / 8
  static let sinTheta = belly / (1 + belly * belly).squareRoot()
  static let cosTheta = 1 / (1 + belly * belly).squareRoot()

  func testStraightStrokeBuildsTheFlattenedDiamondSection() throws {
    let g = try generate(Self.desc, straight(.zero, step: Vec3(1, 0, 0), count: 4), size: 1, seed: 1)
    // Three knots: 12 verts for the first, 6 more each; 8 tris per knot. Single-sided although the
    // descriptor renders backfaces (the brush never calls SetDoubleSided).
    XCTAssertTrue(Self.desc.renderBackfaces)
    XCTAssertEqual(g.numVerts, 24)
    XCTAssertEqual(g.numTris, 24)
    XCTAssertTrue(g.verifySizes())
    XCTAssertTrue(g.layout.useTangents)

    let up = Vec3(0, 0, 1), right = Vec3(0, 1, 0)  // nSurface, nRight for +X with an identity pointer
    // Back of knot 1 (verts 0...5): BRT BRB BMT BMB BLT BLB at x = 0.
    let back: [(Vec3, Vec3)] = [
      (Vec3(0, 0.5, 0), up), (Vec3(0, 0.5, 0), -up), (Vec3(0, 0, 0), up), (Vec3(0, 0, 0), -up),
      (Vec3(0, -0.5, 0), up), (Vec3(0, -0.5, 0), -up),
    ]
    for (i, e) in back.enumerated() {
      assertEqual(g.vertices[i], e.0, "back vert \(i)")
      assertEqual(g.normals[i], e.1, "back normal \(i)")
    }
    // Front of knot 1 (verts 6...11) at x = 1: the belly lifts the middle by size / 16 and tilts the edge normals.
    let s = Self.sinTheta, c = Self.cosTheta
    let front: [(Vec3, Vec3)] = [
      (Vec3(1, 0.5, 0), c * up + s * right), (Vec3(1, 0.5, 0), -c * up + s * right),
      (Vec3(1, 0, 0.0625), up), (Vec3(1, 0, -0.0625), -up),
      (Vec3(1, -0.5, 0), c * up - s * right), (Vec3(1, -0.5, 0), -c * up - s * right),
    ]
    for (i, e) in front.enumerated() {
      assertEqual(g.vertices[6 + i], e.0, "front vert \(i)")
      assertEqual(g.normals[6 + i], e.1, accuracy: 1e-5, "front normal \(i)")
    }
    // The last knot pinches closed: no belly, normals straight up/down (verts 18...23 at x = 3).
    for (i, e) in [(Vec3(3, 0.5, 0), up), (Vec3(3, 0.5, 0), -up), (Vec3(3, 0, 0), up), (Vec3(3, 0, 0), -up),
                   (Vec3(3, -0.5, 0), up), (Vec3(3, -0.5, 0), -up)].enumerated() {
      assertEqual(g.vertices[18 + i], e.0, "end vert \(i)")
      assertEqual(g.normals[18 + i], e.1, "end normal \(i)")
    }
    // Top-right and middle triangles of the first solid.
    XCTAssertEqual(tri(g, 0), [0, 2, 8])
    XCTAssertEqual(tri(g, 1), [0, 8, 6])
    XCTAssertEqual(tri(g, 2), [1, 7, 9])
  }

  func testDistanceUVsUseTheTextureEdgeChopAndTheTileRate() throws {
    let g = try generate(Self.desc, straight(.zero, step: Vec3(1, 0, 0), count: 4), size: 1, seed: 1)
    let u0 = StatelessRng(seed: 1).in01(-1)
    let v0 = Self.desc.geometry.params["m_TextureEdgeChop"]!.float!  // 0.1 of a one-row atlas
    XCTAssertEqual(v0, 0.1, accuracy: 1e-6)
    // Left (BLT) at v0, middle at 0.5, right (BRT) at 1 - chop.
    XCTAssertEqual(g.texcoord0[4].x, u0, accuracy: 1e-6)
    XCTAssertEqual(g.texcoord0[4].y, 0.1, accuracy: 1e-6)
    XCTAssertEqual(g.texcoord0[0].y, 0.9, accuracy: 1e-6)
    XCTAssertEqual(g.texcoord0[2].y, 0.5, accuracy: 1e-6)
    // Front of knot 1: u1 = u0 + tile * length / size with the descriptor's tile rate 0.6.
    XCTAssertEqual(g.texcoord0[6].x, u0 + 0.6, accuracy: 1e-5)
    XCTAssertEqual(g.texcoord0[12].x, u0 + 1.2, accuracy: 1e-5)  // knot 2's front
    XCTAssertEqual(g.texcoord0[18].x, u0 + 1.8, accuracy: 1e-5)  // knot 3's front
    XCTAssertEqual(g.texcoord0[10].y, 0.1, accuracy: 1e-6)
    XCTAssertEqual(g.texcoord0[6].y, 0.9, accuracy: 1e-6)
  }

  func testStretchUVsRunFromZeroToOneAcrossTheSegment() throws {
    var d = Self.desc
    d.geometry.params["m_uvStyle"] = .number(1)
    d.geometry.params["m_TextureEdgeChop"] = .number(0.25)
    var expectedConfig = GeometryConfig.ThickGeometry()
    expectedConfig.textureEdgeChop = 0.25
    expectedConfig.uvStyle = .stretch
    XCTAssertEqual(d.geometryConfig, .thickGeometry(expectedConfig))
    let g = try generate(d, straight(.zero, step: Vec3(1, 0, 0), count: 4), size: 1)
    for i in 0 ..< 6 { XCTAssertEqual(g.texcoord0[i].x, 0, accuracy: 1e-6, "start u \(i)") }
    XCTAssertEqual(g.texcoord0[6].x, 1.0 / 3, accuracy: 1e-5)
    XCTAssertEqual(g.texcoord0[12].x, 2.0 / 3, accuracy: 1e-5)
    XCTAssertEqual(g.texcoord0[18].x, 1, accuracy: 1e-5)
    // Edge chop 0.25: v spans [0.25, 0.75].
    XCTAssertEqual(g.texcoord0[4].y, 0.25, accuracy: 1e-6)
    XCTAssertEqual(g.texcoord0[0].y, 0.75, accuracy: 1e-6)
    XCTAssertEqual(g.texcoord0[2].y, 0.5, accuracy: 1e-6)
  }

  func testTangentsAreUnitAndOrthogonalToTheNormal() throws {
    let cps = points((0 ..< 20).map { Vec3(Float($0) * 0.8, sin(Float($0) * 0.5), cos(Float($0) * 0.3)) })
    let g = try generate(Self.desc, cps, size: 0.8)
    XCTAssertEqual(g.tangents.count, g.numVerts)
    for (i, t) in g.tangents.enumerated() {
      let v = Vec3(t.x, t.y, t.z)
      XCTAssertEqual(simd_length(v), 1, accuracy: 1e-4, "tangent \(i)")
      XCTAssertEqual(simd_dot(v, g.normals[i]), 0, accuracy: 1e-4, "tangent \(i) vs normal")
      XCTAssertEqual(t.w, 1)
    }
    // Along +X the s axis of the uvs is +X.
    let straightG = try generate(Self.desc, straight(.zero, step: Vec3(1, 0, 0), count: 4), size: 1)
    assertEqual(Vec3(straightG.tangents[2].x, straightG.tangents[2].y, straightG.tangents[2].z), Vec3(1, 0, 0),
                accuracy: 1e-5)
  }

  func testSameSeedSameGeometryDifferentSeedDifferentUVs() throws {
    let cps = points((0 ..< 15).map { Vec3(Float($0), 0.3 * sin(Float($0)), 0) })
    let a = try generate(Self.desc, cps, size: 1, seed: 42)
    let b = try generate(Self.desc, cps, size: 1, seed: 42)
    let c = try generate(Self.desc, cps, size: 1, seed: 43)
    XCTAssertEqual(a, b)
    XCTAssertEqual(a.vertices, c.vertices)
    XCTAssertNotEqual(a.texcoord0, c.texcoord0)
  }
}

// MARK: - Square3DPrintBrush

final class Square3DPrintBrushTests: XCTestCase {
  static let desc = descriptor("3D Printing Brush")

  /// Moving along the pointer's up axis (the plane normal) with an identity pointer: width +X,
  /// thickness -Z, stroke inline with the plane normal.
  static let up = straight(.zero, step: Vec3(0, 1, 0), count: 3)

  func testLayoutHasOnlyPositionsAndColours() {
    let brush = BrushFactory.make(Self.desc, xf: .identity, color: white, sizePS: 1, seed: 1, mode: .loading)!
    let l = brush.vertexLayout
    XCTAssertTrue(l.useColors)
    XCTAssertFalse(l.useNormals)
    XCTAssertFalse(l.useTangents)
    XCTAssertEqual(l.texcoord0.size, 0)
    XCTAssertEqual(l.texcoord1.size, 0)
  }

  func testTwoKnotStrokeHasCapsRingsAndTheCounts() throws {
    let g = try generate(Self.desc, Self.up, size: 1)
    // Knot 1: start cap (4) + ring at the start (8) + ring at knot 1 (8) = 20 verts;
    // knot 2: ring (8) + end cap (4) = 12 more.
    XCTAssertEqual(g.numVerts, 32)
    // Knot 1: start cap 2 + cap-to-ring 12 + 8 quads (16); knot 2: 16 + cap-to-ring 12 + end cap 2.
    XCTAssertEqual(g.numTris, 30 + 30)
    XCTAssertTrue(g.verifySizes())
    XCTAssertTrue(g.normals.isEmpty && g.tangents.isEmpty && g.texcoord0.isEmpty)
    XCTAssertEqual(g.colors.count, 32)
    XCTAssertTrue(g.tris.allSatisfy { $0 >= 0 && Int($0) < 32 })
  }

  /// The descriptor is M11-compatible, so the pressure smoothing starts from 0: knot 1 (1 unit
  /// from the start, smoothing window 1 unit) has pressure 0.9, knot 2 has 0.99. The size
  /// multiplier is lerp(0.9, 1, pressure): 0.99 and 0.999.
  func testRingIsASquareWithChamferedCorners() throws {
    XCTAssertTrue(Self.desc.m11Compatibility)
    let g = try generate(Self.desc, Self.up, size: 1)
    // Both rings of knot 1 (y = 0 and y = 1) and the ring of knot 2 (y = 2) are squares of the knot's
    // size with the corners cut by (1 - 0.99) of the half size: each corner contributes two verts, one
    // on each adjoining edge.
    func ring(at first: Int, y: Float, size: Float) {
      let w = size / 2, i = w * 0.99
      let expectedXZ: [(Float, Float)] = [
        (w, i), (i, w),      // corner x+, z+
        (-i, w), (-w, i),    // x-, z+
        (-w, -i), (-i, -w),  // x-, z-
        (i, -w), (w, -i),    // x+, z-
      ]
      for (k, e) in expectedXZ.enumerated() {
        let v = g.vertices[first + k]
        XCTAssertEqual(v.x, e.0, accuracy: 1e-5, "ring at \(first) vert \(k) x")
        XCTAssertEqual(v.y, y, accuracy: 1e-5, "ring at \(first) vert \(k) y")
        XCTAssertEqual(v.z, e.1, accuracy: 1e-5, "ring at \(first) vert \(k) z")
      }
    }
    ring(at: 4, y: 0, size: 0.99)
    ring(at: 12, y: 1, size: 0.99)
    ring(at: 20, y: 2, size: 0.999)
    // Caps are offset along the stroke by min(1 - bevelRatio, 0.01) = 0.01, away from the tube, and
    // sit on the inset square (verts 0...3 and 28...31).
    let inset: Float = 0.99 / 2 * 0.99
    XCTAssertEqual(g.vertices[0].y, -0.01, accuracy: 1e-5)
    XCTAssertEqual(g.vertices[3].y, -0.01, accuracy: 1e-5)
    XCTAssertEqual(g.vertices[0].x, inset, accuracy: 1e-5)
    XCTAssertEqual(g.vertices[0].z, inset, accuracy: 1e-5)
    XCTAssertEqual(g.vertices[2].x, -inset, accuracy: 1e-5)
    XCTAssertEqual(g.vertices[2].z, -inset, accuracy: 1e-5)
    let endInset: Float = 0.999 / 2 * 0.99
    for v in 28 ..< 32 {
      XCTAssertEqual(g.vertices[v].y, 2.01, accuracy: 1e-5, "end cap vert \(v)")
      XCTAssertEqual(abs(g.vertices[v].x), endInset, accuracy: 1e-5)
      XCTAssertEqual(abs(g.vertices[v].z), endInset, accuracy: 1e-5)
    }
  }

  /// The brush promises a manifold, 3D-printable solid: every undirected edge is shared by exactly
  /// two triangles that traverse it in opposite directions.
  func testSolidIsManifoldAndConsistentlyWound() throws {
    for cps in [Self.up,
                points([Vec3(0, 0, 0), Vec3(0, 1, 0), Vec3(0, 2, 0), Vec3(0, 3, 0), Vec3(0, 4, 0)])] {
      let g = try generate(Self.desc, cps, size: 1)
      var directed: [Int64: Int] = [:]
      func key(_ a: Int32, _ b: Int32) -> Int64 { Int64(a) << 32 | Int64(b) }
      for t in 0 ..< g.numTris {
        let v = tri(g, t)
        for e in 0 ..< 3 { directed[key(v[e], v[(e + 1) % 3]), default: 0] += 1 }
      }
      XCTAssertEqual(directed.values.max(), 1, "no directed edge is used twice")
      for (k, _) in directed {
        let a = Int32(k >> 32), b = Int32(k & 0xffffffff)
        XCTAssertNotNil(directed[key(b, a)], "edge \(a)-\(b) has no opposite")
      }
    }
  }

  /// A stroke that crosses the pointer's plane reverses the cross-section parity (CASE 5/6): the
  /// approaching segment is closed with a face and a degenerate ring turns the tube around.
  func testReversingAcrossThePlaneAddsAFlipRing() throws {
    let cps = points([Vec3(0, 0, 0), Vec3(0, 1, 0), Vec3(0, 2, 0), Vec3(0, 1, 0), Vec3(0, 0, 0)])
    let brush = drive(Self.desc, cps, size: 1)
    XCTAssertEqual(brush.geometry.numVerts, 20 + 8 + 16 + 12)
    XCTAssertEqual(brush.geometry.numTris, 30 + 16 + (6 + 16) + 30)
    XCTAssertTrue(brush.geometry.tris.allSatisfy { $0 >= 0 && Int($0) < brush.geometry.numVerts })
  }

  func testTwistingThePointerBreaksTheStroke() throws {
    var cps = Self.up
    cps = cps + [ControlPoint(position: Vec3(0, 2, 0), orientation: .angleAxis(degrees: 90, axis: .unityUp),
                              pressure: 1, timestampMs: 40)]
    cps.append(ControlPoint(position: Vec3(0, 3, 0), orientation: .angleAxis(degrees: 90, axis: .unityUp),
                            pressure: 1, timestampMs: 50))
    cps.append(ControlPoint(position: Vec3(0, 4, 0), orientation: .angleAxis(degrees: 90, axis: .unityUp),
                            pressure: 1, timestampMs: 60))
    let brush = drive(Self.desc, cps, size: 1)
    // A 90 degree twist about up fails the twist test (dot(right, right') = 0 < 0.94).
    let breaks = brush.knots.indices.dropFirst().filter { !brush.knots[$0].hasGeometry }
    XCTAssertFalse(breaks.isEmpty)
    XCTAssertTrue(brush.knots[1].hasGeometry && brush.knots[2].hasGeometry)
    XCTAssertTrue(brush.geometry.verifySizes())
  }

  func testStrokeInThePointerPlaneIsABreak() throws {
    // Moving along +X with an identity pointer is in the indicator plane (|dot(tangent, up)| < 0.0087).
    var r = StrokeRecord(brushIndex: 0, color: white, brushSize: 1,
                         controlPoints: straight(.zero, step: Vec3(1, 0, 0), count: 4))
    r.seed = 1
    XCTAssertNil(try StrokeGenerator.regenerate(r, brushGuid: Self.desc.guid, catalog: catalog),
                 "nothing is generated: every knot is a break")
  }

  func testSpawnIntervalIsTheDenseRingDistanceClampedToTheScale() throws {
    let b1 = BrushFactory.make(Self.desc, xf: .TRS(.zero, .identity, 1), color: white, sizePS: 1, seed: 1, mode: .loading)!
    XCTAssertEqual(b1.spawnInterval(pressure01: 1), 0.05, accuracy: 1e-6)  // 0.005 m = 0.05 units
    // At a small brush scale the clamp's lower end (0.001 m in pointer space) is 0.01 * scale.
    let b2 = BrushFactory.make(Self.desc, xf: .TRS(.zero, .identity, 0.2), color: white, sizePS: 1, seed: 1, mode: .loading)!
    XCTAssertEqual(b2.spawnInterval(pressure01: 1), 0.05, accuracy: 1e-6)
    let b3 = BrushFactory.make(Self.desc, xf: .TRS(.zero, .identity, 8), color: white, sizePS: 1, seed: 1, mode: .loading)!
    XCTAssertEqual(b3.spawnInterval(pressure01: 1), 0.08, accuracy: 1e-5)  // clamped up to 0.001 m * 8 * 10
  }

  func testDebugOrientationColoursTheRings() throws {
    var d = Self.desc
    d.geometry.params["m_debugShowSurfaceOrientation"] = .number(1)
    XCTAssertEqual(d.geometryConfig, .square3DPrint(debugShowSurfaceOrientation: true))
    let g = try generate(d, Self.up, size: 1, color: SIMD4(0.2, 0.9, 0.1, 1))
    // Blue for the first two corners of a ring, red for the last two; caps keep the stroke colour.
    XCTAssertEqual(g.colors[4], SIMD4<UInt8>(0, 0, 255, 255))
    XCTAssertEqual(g.colors[7], SIMD4<UInt8>(0, 0, 255, 255))
    XCTAssertEqual(g.colors[8], SIMD4<UInt8>(255, 0, 0, 255))
    XCTAssertEqual(g.colors[11], SIMD4<UInt8>(255, 0, 0, 255))
    XCTAssertEqual(g.colors[0], unityColor32(SIMD4(0.2, 0.9, 0.1, 1)))
  }
}

// MARK: - Registration and packing

final class NewBrushRegistrationTests: XCTestCase {
  func testEveryClassIsRegisteredAndUsesTheStrokeFamily() {
    for name in ["SquarePaper", "Slice", "ThickGeometry", "3D Printing Brush", "Braid3", "Snowflake", "CandyCane",
                 "HolidayTree"] {
      let d = descriptor(name)
      XCTAssertNotNil(BrushFactory.maker(for: d.geometryConfig), name)
      XCTAssertEqual(d.geometryConfig.vertexFamily, .stroke, name)
      XCTAssertTrue(d.hasTypedGeometry, name)
    }
  }

  func testPackingFillsMissingAttributesWithZeroOrWhite() throws {
    let g = try generate(descriptor("3D Printing Brush"), Square3DPrintBrushTests.up, size: 1)
    let bytes = VertexPacker.pack(g, as: .stroke)
    XCTAssertEqual(bytes.count, g.numVerts * VertexFamily.stroke.stride)
    let first = bytes.withUnsafeBytes { $0.load(as: StrokeVertex.self) }
    XCTAssertEqual(first.normal, PackedFloat3(0, 0, 0))
    XCTAssertEqual(first.uv0, PackedFloat3(0, 0, 0))
    XCTAssertEqual(first.position, PackedFloat3(g.vertices[0]))
  }
}
