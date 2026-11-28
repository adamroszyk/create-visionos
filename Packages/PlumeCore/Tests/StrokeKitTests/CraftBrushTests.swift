// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.

import XCTest
import simd
import PlumeMath
@testable import BrushKit
import TiltFormat
@testable import StrokeKit

final class CraftBrushTests: XCTestCase {
  static let size: Float = 0.6

  /// A hand-like stroke: an S-curve that rises, with a little wrist roll and a pressure swell.
  static func record(points n: Int = 60, length: Float = 8, seed: Int32 = 7, size: Float = CraftBrushTests.size)
    -> StrokeRecord {
    let cps = (0 ... n).map { i -> ControlPoint in
      let t = Float(i) / Float(n)
      let p = Vec3(-length / 2 + length * t, 2 + 1.5 * sin(t * 5), 0.8 * cos(t * 4))
      let q = simd_quatf(angle: t * 1.5, axis: Vec3(1, 0, 0))
      return ControlPoint(position: p, orientation: q, pressure: 0.5 + 0.5 * sin(.pi * t), timestampMs: UInt32(i * 11))
    }
    var r = StrokeRecord(brushIndex: 0, color: [0.3, 0.6, 0.85, 1], brushSize: size, controlPoints: cps)
    r.seed = seed
    return r
  }

  func craft(_ cat: BrushCatalog, _ kind: CraftKind) throws -> BrushDescriptor {
    try XCTUnwrap(cat.plumeBrushes.first { $0.craftKind == kind }, kind.rawValue)
  }

  func testEveryKindIsInTheCatalogWithAStableGuidAndItsOwnPage() throws {
    let cat = try BrushCatalog.bundled()
    for kind in CraftKind.allCases {
      let d = try craft(cat, kind)
      XCTAssertEqual(d.material.shader, "Plume/Craft")
      XCTAssertEqual(d.iconPath.map { $0.hasSuffix("Craft/\(kind.rawValue).png") }, true, kind.rawValue)
      XCTAssertEqual(BrushCategory.of(d), kind.spec.family.category)
      XCTAssertEqual(d.geometryConfig.vertexFamily, .stroke)
    }
    // GUIDs never change: a uuid5 of "plume.craft.<kind>" in the Castle namespace.
    XCTAssertEqual(try craft(cat, .ivy).guid, KitCatalog.uuid5(KitCatalog.namespace, "plume.craft.ivy"))
    XCTAssertEqual(Set(CraftKind.allCases.map { try! craft(cat, $0).guid }).count, CraftKind.allCases.count)
  }

  func testEveryKindBuildsSolidOutwardFacingGeometry() throws {
    let cat = try BrushCatalog.bundled()
    for kind in CraftKind.allCases {
      let g = try XCTUnwrap(StrokeGenerator.regenerate(Self.record(), brushGuid: try craft(cat, kind).guid,
                                                       catalog: cat), kind.rawValue).geometry
      XCTAssertTrue(g.verifySizes(), kind.rawValue)
      XCTAssertGreaterThan(g.numTris, 100, kind.rawValue)
      XCTAssertLessThan(g.numVerts, CraftBrush.vertexLimit + 4_000, kind.rawValue)
      XCTAssertTrue(g.vertices.allSatisfy { $0.x.isFinite && $0.y.isFinite && $0.z.isFinite }, kind.rawValue)
      XCTAssertTrue(g.normals.allSatisfy { abs(simd_length($0) - 1) < 1e-3 }, kind.rawValue)
      XCTAssertTrue(g.tris.allSatisfy { $0 >= 0 && Int($0) < g.numVerts }, kind.rawValue)
      XCTAssertEqual(CastleBrushTests.agreement(g), 1, accuracy: 1e-6, kind.rawValue)
      XCTAssertEqual(g.texcoord0.count, g.numVerts, kind.rawValue)
      XCTAssertTrue(g.texcoord0.allSatisfy { (0 ... 1).contains($0.x) && (0 ... 1).contains($0.y) }, kind.rawValue)
    }
  }

  /// Glowing kinds write glow; matte ones do not.
  func testLightsGlowAndPlantsDoNot() throws {
    let cat = try BrushCatalog.bundled()
    func glows(_ k: CraftKind) throws -> Bool {
      let g = try XCTUnwrap(StrokeGenerator.regenerate(Self.record(), brushGuid: try craft(cat, k).guid, catalog: cat)).geometry
      return g.texcoord0.contains { $0.y > 0.5 }
    }
    for k in [CraftKind.neon, .lightning, .fairyLights] { XCTAssertTrue(try glows(k), k.rawValue) }
    for k in [CraftKind.ivy, .rope, .fern, .chain] { XCTAssertFalse(try glows(k), k.rawValue) }
  }

  /// A stroke reloads exactly, and painting it live gives the mesh that loading it does.
  func testLivePaintingMatchesReloading() throws {
    let cat = try BrushCatalog.bundled()
    for kind in CraftKind.allCases {
      let desc = try craft(cat, kind)
      let rec = Self.record()
      let a = try XCTUnwrap(StrokeGenerator.regenerate(rec, brushGuid: desc.guid, catalog: cat)).geometry
      let b = try XCTUnwrap(StrokeGenerator.regenerate(rec, brushGuid: desc.guid, catalog: cat)).geometry
      XCTAssertEqual(a, b, kind.rawValue)
      let cp0 = rec.controlPoints[0]
      let live = try XCTUnwrap(BrushFactory.make(desc, xf: TrTransform.TRS(cp0.position, cp0.orientation, 1),
                                                 color: rec.color, sizePS: rec.brushSize, seed: rec.seed,
                                                 mode: .interactive))
      for cp in rec.controlPoints {
        live.updatePositionLS(TrTransform.TRS(cp.position, cp.orientation, 1), pressure: cp.pressure)
        live.applyChangesToVisuals()
      }
      let g = live.finalizeBatchedBrush()
      XCTAssertEqual(g.vertices, a.vertices, kind.rawValue)
      XCTAssertEqual(g.tris, a.tris, kind.rawValue)
    }
  }

  /// A long stroke drawn live reuses frozen chunks and still matches a reload exactly, and the chunks meet without
  /// gaps: the same vertices as building the stroke chunk by chunk from scratch.
  func testLongStrokesFreezeChunksAndStillMatchReloading() throws {
    let cat = try BrushCatalog.bundled()
    let rec = Self.record(points: 220, length: 30)
    for kind in CraftKind.allCases {
      let desc = try craft(cat, kind)
      let reload = try XCTUnwrap(StrokeGenerator.regenerate(rec, brushGuid: desc.guid, catalog: cat)).geometry
      let cp0 = rec.controlPoints[0]
      let live = try XCTUnwrap(BrushFactory.make(desc, xf: TrTransform.TRS(cp0.position, cp0.orientation, 1),
                                                 color: rec.color, sizePS: rec.brushSize, seed: rec.seed,
                                                 mode: .interactive) as? CraftBrush)
      for cp in rec.controlPoints {
        live.updatePositionLS(TrTransform.TRS(cp.position, cp.orientation, 1), pressure: cp.pressure)
        live.applyChangesToVisuals()
      }
      if !kind.isWhole { XCTAssertGreaterThan(live.frozen.count, 3, kind.rawValue) }
      let g = live.finalizeBatchedBrush()
      XCTAssertEqual(g.vertices, reload.vertices, kind.rawValue)
      XCTAssertEqual(g.normals, reload.normals, kind.rawValue)
      XCTAssertEqual(g.tris, reload.tris, kind.rawValue)
      XCTAssertEqual(CastleBrushTests.agreement(g), 1, accuracy: 1e-6, kind.rawValue)
    }
  }

  /// Growing a stroke keeps what was already built near its start (leaves do not jump as you keep drawing).
  func testElementsNearTheStartStayPutAsTheStrokeGrows() throws {
    for kind in [CraftKind.ivy, .chain, .pearls, .crystal] {
      let rec = Self.record(points: 80)
      func mesh(_ count: Int) -> CraftMesh {
        let cps = Array(rec.controlPoints.prefix(count))
        return CraftBrush.build(kind, points: cps.map(\.position), ups: cps.map { $0.orientation.act(Vec3(0, 1, 0)) },
                                pressures: cps.map { _ in 1 }, size: Self.size, pressureMin: kind.spec.pressureMin,
                                color: SIMD3(0.3, 0.6, 0.3), seed: 3)
      }
      let short = mesh(40), long = mesh(80)
      // The first quarter of the short stroke's vertices (everything near the start) reappears in the long one.
      let near = short.positions.filter { $0.x < -2.5 }
      XCTAssertFalse(near.isEmpty, kind.rawValue)
      func key(_ p: Vec3) -> SIMD3<Int32> { SIMD3<Int32>((p * 1000).rounded(.toNearestOrEven)) }
      let longSet = Set(long.positions.map(key))
      let kept = near.filter { longSet.contains(key($0)) }
      XCTAssertGreaterThan(Double(kept.count) / Double(near.count), 0.6, kind.rawValue)
    }
  }

  func testSeedVariesAndSizeScales() throws {
    let cat = try BrushCatalog.bundled()
    let crystal = try craft(cat, .crystal)
    let a = try XCTUnwrap(StrokeGenerator.regenerate(Self.record(seed: 1), brushGuid: crystal.guid, catalog: cat))
    let b = try XCTUnwrap(StrokeGenerator.regenerate(Self.record(seed: 2), brushGuid: crystal.guid, catalog: cat))
    XCTAssertNotEqual(a.geometry.vertices, b.geometry.vertices)
    let rope = try craft(cat, .rope)
    func width(_ size: Float) throws -> Float {
      let g = try XCTUnwrap(StrokeGenerator.regenerate(Self.record(size: size), brushGuid: rope.guid, catalog: cat)).geometry
      let zs = g.vertices.map(\.z)
      return (zs.max() ?? 0) - (zs.min() ?? 0)
    }
    XCTAssertGreaterThan(try width(1.0), try width(0.3))
  }

  /// Growth beats (the sound cue counter) rise as the stroke grows, about one per element.
  func testBeatsCountGrowth() throws {
    let cat = try BrushCatalog.bundled()
    let rec = Self.record()
    let cp0 = rec.controlPoints[0]
    let live = try XCTUnwrap(BrushFactory.make(try craft(cat, .chain), xf: TrTransform.TRS(cp0.position, cp0.orientation, 1),
                                               color: rec.color, sizePS: rec.brushSize, seed: rec.seed,
                                               mode: .interactive) as? CraftBrush)
    var seen: [Int] = []
    for cp in rec.controlPoints {
      live.updatePositionLS(TrTransform.TRS(cp.position, cp.orientation, 1), pressure: cp.pressure)
      live.applyChangesToVisuals()
      seen.append(live.beats)
    }
    XCTAssertEqual(seen, seen.sorted())
    // A ~13-unit stroke of 0.68-size links at size 0.6: around 30 links.
    XCTAssertGreaterThan(live.beats, 20)
    XCTAssertLessThan(live.beats, 45)
  }

  /// The hover preview follows the Tilt Brush rule: a pointer at rest shows nothing; a moving one shows the brush.
  func testThePreviewIsEmptyAtRestAndShowsTheBrushWhenMoving() throws {
    let cat = try BrushCatalog.bundled()
    let desc = try craft(cat, .ivy)
    let p = try XCTUnwrap(BrushFactory.make(desc, xf: TrTransform.TRS(Vec3(1, 2, 3), .identity, 1), color: [0.3, 0.6, 0.3, 1],
                                            sizePS: 0.5, seed: 1, mode: .preview))
    p.resetBrushForPreview(TrTransform.TRS(Vec3(1, 2, 3), .identity, 1))
    p.updatePositionLS(TrTransform.TRS(Vec3(1, 2, 3), .identity, 1), pressure: 1)
    p.applyChangesToVisuals()
    XCTAssertEqual(p.currentGeometry?.numVerts ?? 0, 0)
    for i in 1 ... 12 {
      p.updatePositionLS(TrTransform.TRS(Vec3(1 + Float(i) * 0.15, 2, 3), .identity, 1), pressure: Float(i) / 12)
      p.applyChangesToVisuals()
    }
    XCTAssertGreaterThan(p.currentGeometry?.numVerts ?? 0, 50)
    XCTAssertEqual((p as? CraftBrush)?.beats, 0)
  }

  func testADabDrawsABead() {
    let m = CraftBrush.build(.chain, points: [Vec3(1, 2, 3), Vec3(1, 2, 3)], ups: [Vec3(0, 1, 0), Vec3(0, 1, 0)],
                             pressures: [0, 0], size: 0.5, pressureMin: 1, color: SIMD3(1, 1, 1), seed: 1)
    XCTAssertGreaterThan(m.tris.count, 0)
    XCTAssertTrue(m.positions.allSatisfy { simd_distance($0, Vec3(1, 2, 3)) < 0.5 })
  }
}
