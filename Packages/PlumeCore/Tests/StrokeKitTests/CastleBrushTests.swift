// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.

import XCTest
import simd
import PlumeMath
import BrushKit
import TiltFormat
@testable import StrokeKit

final class CastleBrushTests: XCTestCase {
  static let size: Float = 0.8

  /// A gesture that suits each piece, in canvas units (decimeters).
  static func gesture(for piece: CastlePiece) -> [Vec3] {
    func line(_ a: Vec3, _ b: Vec3, _ n: Int = 40) -> [Vec3] { (0 ... n).map { a + (b - a) * (Float($0) / Float(n)) } }
    switch piece {
    case .wall, .brickWall, .village, .knights, .trees, .bridge, .roof, .well, .tents, .market, .palisade, .road, .river,
         .cart, .catapult, .cavalry, .cliff:
      // An L: two runs and a corner.
      return line(Vec3(0, 5, 0), Vec3(20, 5, 0)) + line(Vec3(20, 5, 0), Vec3(20, 5, 14)).dropFirst()
    case .rampart, .island, .field:
      return (0 ... 64).map { i in
        let a = Float(i) / 64 * 2 * .pi
        return Vec3(10 * cos(a), 5, 8 * sin(a))
      }
    case .tower, .spire, .keep, .banner, .windmill, .chapel:
      return line(Vec3(0, 0, 0), Vec3(0.3, 9, 0.2))
    case .gatehouse:
      return line(Vec3(0, 0, 0), Vec3(8, 0, 0))
    case .stairs, .ladder:
      return line(Vec3(0, 0, 0), Vec3(0, 6, 7))
    case .dragon:
      return (0 ... 60).map { i in
        let t = Float(i) / 60
        return Vec3(18 * t, 6 + 3 * sin(t * 6), 4 * cos(t * 4))
      }
    default:
      switch piece.spec.gesture {
      case .run, .point:
        return line(Vec3(0, 5, 0), Vec3(20, 5, 0)) + line(Vec3(20, 5, 0), Vec3(20, 5, 14)).dropFirst()
      case .air:
        return line(Vec3(0, 5, 0), Vec3(16, 6, 3))
      case .loop:
        return (0 ... 64).map { i in
          let a = Float(i) / 64 * 2 * .pi
          return Vec3(10 * cos(a), 5, 8 * sin(a))
        }
      case .up:
        return line(Vec3(0, 0, 0), Vec3(0.3, 9, 0.2))
      case .ramp:
        return line(Vec3(0, 0, 0), Vec3(0, 6, 7))
      }
    }
  }

  static func record(_ points: [Vec3], seed: Int32 = 7) -> StrokeRecord {
    let cps = points.enumerated().map { i, p in
      ControlPoint(position: p, orientation: .identity, pressure: 1, timestampMs: UInt32(i * 11))
    }
    var r = StrokeRecord(brushIndex: 0, color: [0.8, 0.75, 0.68, 1], brushSize: size, controlPoints: cps)
    r.seed = seed
    return r
  }

  func castle(_ cat: BrushCatalog, _ piece: CastlePiece) throws -> BrushDescriptor {
    try XCTUnwrap(cat.plumeBrushes.first { $0.geometryConfig == .castle(piece) }, piece.rawValue)
  }

  func testCatalogHasACastleFamilyBesideTheTiltBrushPicker() throws {
    let cat = try BrushCatalog.bundled()
    XCTAssertEqual(cat.pickerBrushes.count, 48)
    // Plume's own brushes are the castle/kit pieces and the procedural stroke brushes (CraftBrushTests).
    let pieces = cat.plumeBrushes.filter { $0.craftKind == nil }
    XCTAssertEqual(pieces.count, CastlePiece.allCases.count)
    XCTAssertEqual(cat.plumeBrushes.count, CastlePiece.allCases.count + CraftKind.allCases.count)
    XCTAssertEqual(Set(pieces.compactMap { if case .castle(let p) = $0.geometryConfig { p } else { nil } }), Set(CastlePiece.allCases))
    XCTAssertTrue(pieces.allSatisfy { BrushCategory.of($0) == .castle })
    XCTAssertEqual(cat.appBrushes(experimental: false).suffix(cat.plumeBrushes.count).map(\.guid),
                   cat.plumeBrushes.map(\.guid))
    XCTAssertEqual(try castle(cat, .wall).guid, UUID(uuidString: "3a3a6431-95a8-56dd-83bf-8187f3c07866"))
  }

  /// Castle faces use the same front-face rule as the ported brushes: TubeBrush's outward normals agree with
  /// cross(b - a, c - a) of its triangles, and so must every castle triangle's stored normal.
  func testWindingMatchesTubeBrush() throws {
    let cat = try BrushCatalog.bundled()
    let wire = try XCTUnwrap(cat.descriptor(named: "Wire"))
    let pts = (0 ... 30).map { Vec3(Float($0) * 0.3, 0, sin(Float($0) * 0.2)) }
    let tube = try XCTUnwrap(StrokeGenerator.regenerate(Self.record(pts), brushGuid: wire.guid, catalog: cat)).geometry
    XCTAssertGreaterThan(Self.agreement(tube), 0.95)
    for piece in CastlePiece.allCases {
      let g = try XCTUnwrap(StrokeGenerator.regenerate(Self.record(Self.gesture(for: piece)),
                                                       brushGuid: try castle(cat, piece).guid, catalog: cat)).geometry
      XCTAssertEqual(Self.agreement(g), 1, accuracy: 1e-6, piece.rawValue)
    }
  }

  static func agreement(_ g: GeometryPool) -> Double {
    var agree = 0, total = 0
    for t in stride(from: 0, to: g.tris.count, by: 3) {
      let a = g.vertices[Int(g.tris[t])], b = g.vertices[Int(g.tris[t + 1])], c = g.vertices[Int(g.tris[t + 2])]
      let n = simd_cross(b - a, c - a)
      guard simd_length(n) > 1e-9 else { continue }
      total += 1
      let nn = g.normals[Int(g.tris[t])] + g.normals[Int(g.tris[t + 1])] + g.normals[Int(g.tris[t + 2])]
      if simd_dot(n, nn) > 0 { agree += 1 }
    }
    return total == 0 ? 0 : Double(agree) / Double(total)
  }

  func testEveryPieceBuildsSolidGeometryWithinTheVertexLimit() throws {
    let cat = try BrushCatalog.bundled()
    for piece in CastlePiece.allCases {
      let g = try XCTUnwrap(StrokeGenerator.regenerate(Self.record(Self.gesture(for: piece)),
                                                       brushGuid: try castle(cat, piece).guid, catalog: cat),
                            piece.rawValue).geometry
      XCTAssertTrue(g.verifySizes(), piece.rawValue)
      XCTAssertGreaterThan(g.numTris, 40, piece.rawValue)
      XCTAssertLessThan(g.numVerts, 0xfffe, piece.rawValue)
      XCTAssertTrue(g.vertices.allSatisfy { $0.x.isFinite && $0.y.isFinite && $0.z.isFinite }, piece.rawValue)
      XCTAssertTrue(g.normals.allSatisfy { abs(simd_length($0) - 1) < 1e-3 }, piece.rawValue)
      XCTAssertTrue(g.tris.allSatisfy { $0 >= 0 && Int($0) < g.numVerts }, piece.rawValue)
      XCTAssertEqual(GeometryConfig.castle(piece).vertexFamily, .stroke)
    }
  }

  /// Saved strokes reload exactly: the same control points and seed give the same mesh, and painting it live gives
  /// the mesh that loading it does.
  func testLivePaintingMatchesReloading() throws {
    let cat = try BrushCatalog.bundled()
    for piece in CastlePiece.allCases {
      let desc = try castle(cat, piece)
      let rec = Self.record(Self.gesture(for: piece))
      let a = try XCTUnwrap(StrokeGenerator.regenerate(rec, brushGuid: desc.guid, catalog: cat)).geometry
      let b = try XCTUnwrap(StrokeGenerator.regenerate(rec, brushGuid: desc.guid, catalog: cat)).geometry
      XCTAssertEqual(a, b, piece.rawValue)
      let cp0 = rec.controlPoints[0]
      let live = try XCTUnwrap(BrushFactory.make(desc, xf: TrTransform.TRS(cp0.position, cp0.orientation, 1),
                                                 color: rec.color, sizePS: rec.brushSize, seed: rec.seed,
                                                 mode: .interactive))
      for cp in rec.controlPoints {
        live.updatePositionLS(TrTransform.TRS(cp.position, cp.orientation, 1), pressure: cp.pressure)
        live.applyChangesToVisuals()
      }
      let g = live.finalizeBatchedBrush()
      XCTAssertEqual(g.vertices, a.vertices, piece.rawValue)
      XCTAssertEqual(g.tris, a.tris, piece.rawValue)
    }
  }

  func testTheSeedVariesThePieceAndTheSizeScalesIt() throws {
    let cat = try BrushCatalog.bundled()
    let village = try castle(cat, .village)
    let pts = Self.gesture(for: .village)
    let a = try XCTUnwrap(StrokeGenerator.regenerate(Self.record(pts, seed: 1), brushGuid: village.guid, catalog: cat))
    let b = try XCTUnwrap(StrokeGenerator.regenerate(Self.record(pts, seed: 2), brushGuid: village.guid, catalog: cat))
    XCTAssertNotEqual(a.geometry.vertices, b.geometry.vertices)

    let tower = try castle(cat, .tower)
    var big = Self.record(Self.gesture(for: .tower))
    big.brushSize = Self.size * 2
    let small = try XCTUnwrap(StrokeGenerator.regenerate(Self.record(Self.gesture(for: .tower)), brushGuid: tower.guid,
                                                         catalog: cat)).geometry.bounds!
    let large = try XCTUnwrap(StrokeGenerator.regenerate(big, brushGuid: tower.guid, catalog: cat)).geometry.bounds!
    XCTAssertGreaterThan(large.max.x - large.min.x, (small.max.x - small.min.x) * 1.5)
  }

  func testATowerRisesWithTheStroke() throws {
    let cat = try BrushCatalog.bundled()
    let tower = try castle(cat, .tower)
    func height(_ top: Float) throws -> Float {
      let pts = (0 ... 30).map { Vec3(0, top * Float($0) / 30, 0) }
      let g = try XCTUnwrap(StrokeGenerator.regenerate(Self.record(pts), brushGuid: tower.guid, catalog: cat)).geometry
      return g.bounds!.max.y
    }
    XCTAssertGreaterThan(try height(16), try height(8) + 6)
  }

  func testAClosedRampartHasNoEndTowersAndAnOpenOneHasTwo() {
    let ring = CastlePath(Self.gesture(for: .rampart))
    XCTAssertTrue(ring.isClosed(minLength: 8 * Self.size, gap: 2 * Self.size))
    let open = CastlePath(Self.gesture(for: .wall))
    XCTAssertFalse(open.isClosed(minLength: 8 * Self.size, gap: 2 * Self.size))
    let straight = open.straightened(spacing: 0.3, tolerance: 0.4)
    XCTAssertEqual(straight.count, 3, "an L straightens to two runs")
  }

  func testEarClippingCoversAConcavePolygon() {
    // A U shape: area 3 x 3 minus the 1 x 2 notch = 7.
    let u: [Vec3] = [Vec3(0, 0, 0), Vec3(3, 0, 0), Vec3(3, 0, 3), Vec3(2, 0, 3), Vec3(2, 0, 1), Vec3(1, 0, 1),
                     Vec3(1, 0, 3), Vec3(0, 0, 3)]
    let tris = CastleBuilder.triangulate(u)
    XCTAssertEqual(tris.count, u.count - 2)
    let area = tris.reduce(Float(0)) { acc, t in
      let a = u[t.0], b = u[t.1], c = u[t.2]
      return acc + abs((b.x - a.x) * (c.z - a.z) - (b.z - a.z) * (c.x - a.x)) / 2
    }
    XCTAssertEqual(area, 7, accuracy: 1e-4)
  }

  func testThePreviewStaysEmpty() throws {
    let cat = try BrushCatalog.bundled()
    let desc = try castle(cat, .tower)
    let b = try XCTUnwrap(BrushFactory.make(desc, xf: .identity, color: [1, 1, 1, 1], sizePS: 1, seed: 1, mode: .preview))
    b.updatePositionLS(TrTransform.TRS(Vec3(0, 9, 0), .identity, 1), pressure: 1)
    b.applyChangesToVisuals()
    XCTAssertTrue(b.shouldDiscard())
  }

  func testEveryPieceHasASeeThroughGhostThatStandsOnItsBase() {
    for piece in CastlePiece.allCases {
      let base = Vec3(3, 5, -2)
      let g = CastleGhost.geometry(for: piece, at: base, right: Vec3(0.8, 0.3, 0.6), module: Self.size,
                                   color: SIMD3(0.8, 0.75, 0.7), seed: 9)
      XCTAssertGreaterThan(g.numTris, 20, piece.rawValue)
      XCTAssertTrue(g.colors.allSatisfy { $0.w == UInt8(0.45 * 255) }, piece.rawValue)
      let b = g.bounds!
      XCTAssertLessThan(abs((b.min.x + b.max.x) / 2 - base.x), 8 * Self.size, "\(piece) is built around the tip")
      if piece.grounding != .free {
        XCTAssertEqual(b.min.y, base.y - 0.3 * Self.size, accuracy: 0.35 * Self.size, "\(piece) stands on its base")
      }
    }
  }

  // MARK: Lift to grow

  static func height(_ piece: CastlePiece, rise: Float) -> Float {
    let pts = (0 ... 40).map { i in Vec3(Float(i) * 0.4, 5 + rise * Float(i) / 40, 0) }
    let mesh = CastleBrush.build(piece, points: pts, module: 0.8, color: SIMD3(0.5, 0.6, 0.4), seed: 3,
                                 orientation: .identity)
    // The far end of the stroke, where the hand had risen (or dropped) the most.
    return (mesh.positions.filter { $0.x > 11 }.map(\.y).max() ?? 5) - 5
  }

  func testRaisingTheHandGrowsTreesAndWallsTaller() {
    for piece in [CastlePiece.trees, .wall, .village] {
      let flat = Self.height(piece, rise: 0), lifted = Self.height(piece, rise: 6)
      XCTAssertGreaterThan(lifted, flat * 1.5, piece.rawValue)
      XCTAssertLessThan(Self.height(piece, rise: -3), flat, "lowering the hand makes \(piece) lower")
    }
  }

  func testRigidPiecesKeepTheirHeight() {
    for piece in [CastlePiece.knights, .road, CastlePiece(id: "lake")] {
      XCTAssertFalse(piece.spec.respondsToLift, piece.rawValue)
      XCTAssertEqual(Self.height(piece, rise: 6), Self.height(piece, rise: 0), accuracy: 1e-4, piece.rawValue)
    }
  }

  func testAFlatStrokeIsUnchangedByTheLiftRule() {
    XCTAssertEqual(CastleMesh.liftScale(rise: 0, module: 0.8), 1)
    XCTAssertEqual(CastleMesh.liftScale(rise: 0.2, module: 0.8), 1, "wobble inside the dead zone")
    XCTAssertEqual(CastleMesh.liftScale(rise: 100, module: 0.8), 4)
    XCTAssertEqual(CastleMesh.liftScale(rise: -100, module: 0.8), 0.4)
  }

  // MARK: Facing

  func testAPieceFacesTheWayTheHandMovedElseThePointer() {
    let east = Vec3(1, 0, 0)
    let pointer = simd_quatf(angle: 0, axis: Vec3(0, 1, 0))   // forward +Z
    // A chapel drawn straight up faces where the pointer pointed (what the hover preview shows).
    let straight = (0 ... 20).map { Vec3(0, Float($0) * 0.4, 0) }
    XCTAssertEqual(CastleBrush.facing(.chapel, points: straight, module: 0.8, orientation: pointer).z, 1, accuracy: 1e-5)
    // Leaning the stroke east turns it east; a small wobble does not.
    let leaning = (0 ... 20).map { Vec3(Float($0) * 0.08, Float($0) * 0.4, 0) }
    XCTAssertEqual(simd_dot(CastleBrush.facing(.chapel, points: leaning, module: 0.8, orientation: pointer), east), 1, accuracy: 1e-5)
    let wobble = (0 ... 20).map { Vec3(Float($0 % 2) * 0.3, Float($0) * 0.4, 0) }
    XCTAssertEqual(CastleBrush.facing(.chapel, points: wobble, module: 0.8, orientation: pointer).z, 1, accuracy: 1e-5)
    // A well tapped and dragged east faces east.
    XCTAssertEqual(simd_dot(CastleBrush.facing(.well, points: [.zero, Vec3(0.5, 0, 0)], module: 0.8, orientation: pointer), east), 1, accuracy: 1e-5)
  }
}
