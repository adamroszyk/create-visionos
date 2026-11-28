// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// Composite (ParentBrush) brushes through the renderer: Braid3, Snowflake, CandyCane and HolidayTree have no
// geometry of their own, they drive child brushes, so one stroke is drawn with the materials of its children.
// A loaded record becomes one packed stroke per child brush (all under the record's render key) and a painted
// stroke commits the same pieces under one key.

import BrushKit
import PlumeInput
import PlumeMath
import StrokeKit
import TiltFormat
import XCTest
import simd
@testable import PlumeRender

final class CompositeBrushTests: XCTestCase {
  private var catalog: BrushCatalog { try! BrushCatalog.bundled() }

  /// A 20 unit (2 m) line along +X in front of the viewer, a control point every 0.5 units.
  private func line(brush: String, seed: Int32 = 3) throws -> (StrokeRecord, UUID) {
    let d = try XCTUnwrap(catalog.descriptor(named: brush))
    let cps = (0 ..< 40).map { i in
      ControlPoint(position: Vec3(-10 + 0.5 * Float(i), 12, 5), orientation: .identity, pressure: 1,
                   timestampMs: UInt32(50 * i))
    }
    var r = StrokeRecord(brushIndex: 0, color: SIMD4(0.9, 0.5, 0.2, 1), brushSize: 0.5, controlPoints: cps)
    r.seed = seed
    return (r, d.guid)
  }

  private func marker() throws -> StrokeRecord {
    var r = StrokeRecord(brushIndex: 1, color: SIMD4(1, 0, 0, 1), brushSize: 0.5,
                         controlPoints: (0 ..< 8).map {
                           ControlPoint(position: Vec3(0, 10 + 0.8 * Float($0), 5), orientation: .identity,
                                        pressure: 1, timestampMs: UInt32(50 * $0))
                         })
    r.seed = 7
    return r
  }

  private func document(brushes: [UUID], records: [StrokeRecord]) -> TiltDocument {
    var meta = SketchMetadata()
    meta.brushIndex = brushes
    return TiltDocument(metadata: meta, sketch: SketchBinary(strokes: records))
  }

  // MARK: Loading

  func testALoadedHolidayTreeIsOnePackedStrokePerChildBrushUnderTheRecordsKey() throws {
    let cat = catalog
    let icing = try XCTUnwrap(cat.descriptor(named: "Icing")).guid
    let lightWire = try XCTUnwrap(cat.descriptor(named: "LightWire")).guid
    let markerGuid = try XCTUnwrap(cat.descriptor(named: "Marker")).guid
    let (tree, treeGuid) = try line(brush: "HolidayTree")
    let doc = document(brushes: [treeGuid, markerGuid], records: [tree, try marker()])
    let loaded = try SketchLoader.load(document: doc, catalog: cat)

    XCTAssertEqual(loaded.stats.strokeRecords, 2)
    XCTAssertEqual(loaded.stats.strokesGenerated, 2, "records, not pieces")
    XCTAssertEqual(loaded.stats.strokesSkipped, 0)
    // The tree gives an Icing piece (trunk, branches, fronds) and a LightWire piece (the decorations), then the marker.
    XCTAssertEqual(loaded.strokes.count, 3)
    XCTAssertEqual(loaded.strokes.map(\.brush), [icing, lightWire, markerGuid])
    XCTAssertEqual(loaded.strokes[0].key, SketchLoader.renderKey(forRecordAt: 0))
    XCTAssertEqual(loaded.strokes[1].key, SketchLoader.renderKey(forRecordAt: 0), "the pieces share the record's key")
    XCTAssertEqual(loaded.strokes[2].key, SketchLoader.renderKey(forRecordAt: 1))
    XCTAssertEqual(loaded.keys, [SketchLoader.renderKey(forRecordAt: 0), SketchLoader.renderKey(forRecordAt: 1)])
    XCTAssertEqual(loaded.stats.vertexCount, loaded.strokes.reduce(0) { $0 + $1.vertexCount })
    XCTAssertEqual(loaded.stats.triangleCount, loaded.strokes.reduce(0) { $0 + $1.indices.count / 3 })
    XCTAssertTrue(loaded.strokes.allSatisfy { $0.family == .stroke && $0.vertexCount > 0 })
    // The bounds cover every piece.
    for s in loaded.strokes {
      XCTAssertTrue(all(s.boundsMin .>= loaded.boundsMin) && all(s.boundsMax .<= loaded.boundsMax))
    }
  }

  func testGenerateKeepsReturningTheFirstPieceAndGeneratePartsAllOfThem() throws {
    let (tree, treeGuid) = try line(brush: "HolidayTree")
    let cat = catalog
    let first = try XCTUnwrap(try SketchLoader.generate(tree, guid: treeGuid, catalog: cat))
    let parts = try SketchLoader.generateParts(tree, guid: treeGuid, catalog: cat)
    XCTAssertEqual(parts.count, 2)
    XCTAssertEqual(first.vertices, parts[0].vertices)
    XCTAssertEqual(first.brush, parts[0].brush)
    // An ordinary brush is one piece.
    let marker = try XCTUnwrap(cat.descriptor(named: "Marker"))
    let (m, _) = try line(brush: "Marker")
    XCTAssertEqual(try SketchLoader.generateParts(m, guid: marker.guid, catalog: cat).count, 1)
    // A parent whose children cannot be resolved draws nothing and is skipped like a discarded stroke.
    var broken = try XCTUnwrap(cat.descriptor(named: "Braid3"))
    broken.geometry.params["m_baseBrush"] = .string("00000000-0000-0000-0000-00000000dead")
    let brokenCatalog = BrushCatalog(brushes: cat.brushes.map { $0.guid == broken.guid ? broken : $0 })
    XCTAssertTrue(try SketchLoader.generateParts(tree, guid: broken.guid, catalog: brokenCatalog).isEmpty)
  }

  func testEachCompositeBrushLoadsWithItsChildMaterialsAndDistinctPieces() throws {
    let cat = catalog
    let expected: [String: [String]] = [
      "Braid3": ["Icing"], "Snowflake": ["Icing"], "CandyCane": ["Icing"], "HolidayTree": ["Icing", "LightWire"],
    ]
    for (name, brushes) in expected {
      let (r, guid) = try line(brush: name)
      let parts = try SketchLoader.generateParts(r, guid: guid, catalog: cat)
      XCTAssertEqual(parts.map { cat.descriptor(for: $0.brush!)!.name }, brushes, name)
      XCTAssertTrue(parts.allSatisfy { $0.indices.count >= 3 && $0.vertexCount > 0 }, name)
    }
  }

  // MARK: Painting

  /// Paints a circle with `brush` and compares every committed piece with the stroke regenerated from its
  /// saved control points.
  ///
  /// The two are close but not identical, unlike every other brush: a ParentBrush keeps a control point only where
  /// some child spawned geometry, and the children follow the parent's knots, so a reload feeds each child fewer
  /// poses than it saw live (Tilt Brush has the same property; see the design notes in ParentBrush.cs). The
  /// pieces, their brushes and the key are exact; counts agree within a few percent and the bounds within half a
  /// unit (5 cm).
  private func assertPaintedStrokeReloads(_ brush: String, pieces: Int, file: StaticString = #filePath,
                                          line: UInt = #line) throws {
    let rig = try PaintRig(hands: PaintDemo.circleHands(), brushName: brush, size: 0.2)
    rig.run(seconds: 2.2)
    let c = try XCTUnwrap(rig.commits.all.first, brush, file: file, line: line)
    let drawn = rig.recorder.packed
    XCTAssertEqual(drawn.count, pieces, "\(brush) pieces", file: file, line: line)
    XCTAssertTrue(drawn.allSatisfy { $0.key == c.key }, "\(brush): one key", file: file, line: line)
    let reloaded = try SketchLoader.generateParts(c.record, guid: c.brushGuid, catalog: rig.catalog)
    XCTAssertEqual(reloaded.count, pieces, file: file, line: line)
    XCTAssertEqual(drawn.map(\.brush), reloaded.map(\.brush), "\(brush) piece brushes", file: file, line: line)
    for (i, (a, b)) in zip(drawn, reloaded).enumerated() {
      XCTAssertEqual(Double(b.vertexCount), Double(a.vertexCount), accuracy: Double(a.vertexCount) * 0.05,
                     "\(brush) piece \(i) vertex count", file: file, line: line)
      XCTAssertLessThan(simd_distance(a.boundsMin, b.boundsMin), 0.5, "\(brush) piece \(i) bounds", file: file, line: line)
      XCTAssertLessThan(simd_distance(a.boundsMax, b.boundsMax), 0.5, "\(brush) piece \(i) bounds", file: file, line: line)
      XCTAssertEqual(b.family, a.family, file: file, line: line)
    }
    XCTAssertEqual(rig.engine.stats.strokes, pieces, file: file, line: line)
    XCTAssertEqual(rig.engine.stats.vertices, drawn.reduce(0) { $0 + $1.vertexCount }, file: file, line: line)
  }

  func testPaintedCompositeStrokesCommitOnePieceAndReloadToTheSameShape() throws {
    try assertPaintedStrokeReloads("Braid3", pieces: 1)
    try assertPaintedStrokeReloads("CandyCane", pieces: 1)
    try assertPaintedStrokeReloads("Snowflake", pieces: 1)
  }

  func testPaintedHolidayTreeCommitsTrunkAndDecorationPieces() throws {
    try assertPaintedStrokeReloads("HolidayTree", pieces: 2)
  }

  func testTheLiveStrokeIsDrawnWithTheChildBrushMaterials() throws {
    let rig = try PaintRig(hands: PaintDemo.circleHands(), brushName: "HolidayTree", size: 0.2)
    let spy = MeshSpy(rig.controller)
    rig.engine.inbox.post(.setLiveStrokeSource(spy))
    // The circle is drawn between 0.3 s and 2 s: stop with the pinch still held.
    rig.run(seconds: 1.5)
    XCTAssertTrue(rig.commits.all.isEmpty, "the stroke is still being drawn")
    XCTAssertGreaterThan(rig.controller.status.drawingVertices, 0)
    let icing = try XCTUnwrap(rig.catalog.descriptor(named: "Icing")).guid
    let lightWire = try XCTUnwrap(rig.catalog.descriptor(named: "LightWire")).guid
    let parent = try XCTUnwrap(rig.catalog.descriptor(named: "HolidayTree")).guid
    let brushes = Set(spy.meshes.compactMap(\.brush))
    XCTAssertTrue(brushes.contains(icing), "trunk, branches and fronds are Icing")
    XCTAssertTrue(brushes.contains(lightWire), "the decorations are LightWire")
    XCTAssertFalse(brushes.contains(parent), "the parent brush has no material of its own to draw with")
    XCTAssertEqual(rig.controller.status.drawingVertices,
                   spy.lastFrameMeshes.filter { $0.brush != nil }.reduce(0) { $0 + $1.vertices.count / VertexFamily.stroke.stride })
  }
}

/// Forwards to a controller and keeps the live meshes of every frame.
private final class MeshSpy: LiveStrokeSource, @unchecked Sendable {
  let inner: StrokeController
  private let lock = NSLock()
  private var _meshes: [LiveMesh] = []
  private var _last: [LiveMesh] = []

  init(_ inner: StrokeController) { self.inner = inner }

  /// Every live mesh drawn so far.
  var meshes: [LiveMesh] { lock.lock(); defer { lock.unlock() }; return _meshes }
  /// The meshes of the latest frame.
  var lastFrameMeshes: [LiveMesh] { lock.lock(); defer { lock.unlock() }; return _last }

  func updateLiveStrokes(_ context: LiveFrameContext) -> LiveFrameOutput {
    let out = inner.updateLiveStrokes(context)
    lock.lock(); _meshes += out.meshes; _last = out.meshes; lock.unlock()
    return out
  }
}
