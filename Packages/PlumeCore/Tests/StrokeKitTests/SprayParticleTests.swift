// Copyright 2026 100visionapps. Portions derived from Tilt Brush, Copyright 2020 Google LLC.
// Licensed under the Apache License, Version 2.0. See LICENSE and NOTICE.
//
// Tests for the SprayBrush, MidpointPlusLifetimeSprayBrush and GeniusParticlesBrush ports
// (Assets/Scripts/Brushes/SprayBrush.cs, MidpointPlusLifetimeSprayBrush.cs,
// GeniusParticlesBrush.cs).

import XCTest
import Foundation
import simd
import PlumeMath
import BrushKit
import TiltFormat
@testable import StrokeKit

// MARK: - Helpers (fileprivate so they cannot clash with other StrokeKit test files)

private enum SPFixtures {
  static let perfTest = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent()   // StrokeKitTests
    .deletingLastPathComponent()   // Tests
    .deletingLastPathComponent()   // PlumeCore
    .appendingPathComponent("Fixtures/TiltBrush/PerfTest")

  static let catalog: BrushCatalog = try! BrushCatalog.bundled()

  static let spray = ["Bristles.tilt", "Splatter.tilt"]
  static let lifetime = ["Hypergrid.tilt"]
  static let particles = ["Bubbles.tilt", "Dots.tilt", "Embers.tilt", "Smoke.tilt", "Snow.tilt", "Stars.tilt"]
  static var all: [String] { spray + lifetime + particles }

  static func document(_ name: String) throws -> TiltDocument {
    try TiltDocument(contentsOf: perfTest.appendingPathComponent(name))
  }

  static func descriptor(_ guid: String) -> BrushDescriptor {
    catalog.descriptor(for: UUID(uuidString: guid)!)!
  }

  // Descriptor GUIDs (brushes.json).
  static let coarseBristles = "1161af82-50cf-47db-9706-0c3576d43c43"
  static let coarseBristlesDoubleSided = "79168f10-6961-464a-8be1-57ed364c5600"
  static let leaves = "4a76a27a-44d8-4bfe-9a8c-713749a499b0"
  static let dotMarker = "d1d991f2-e7a0-4cf1-b328-f57e915e6260"
  static let danceFloor = "6a1cf9f9-032c-45ec-311e-a6680bee32e9"
  static let waveformParticles = "6a1cf9f9-032c-45ec-9b6e-a6680bee30f7"
  static let bubbles = "89d104cd-d012-426b-b5b3-bbaee63ac43c"
  static let embers = "02ffb866-7fb2-4d15-b761-1012cefb1360"
}

private struct SPSummary: Equatable, CustomStringConvertible {
  var strokes = 0
  var generated = 0
  var verts = 0
  var tris = 0
  var description: String { "(strokes: \(strokes), generated: \(generated), verts: \(verts), tris: \(tris))" }
}

/// Regenerates every stroke of a fixture through the real load path.
private func spRegenerateAll(_ name: String, seedDelta: Int32 = 0,
                             sketchTime: @escaping () -> Double = { 0 }) throws
  -> (doc: TiltDocument, results: [GeneratedStroke?]) {
  let doc = try SPFixtures.document(name)
  var results: [GeneratedStroke?] = []
  for var stroke in doc.sketch.strokes {
    stroke.seed = stroke.seed &+ seedDelta
    results.append(try StrokeGenerator.regenerate(stroke, brushGuid: doc.brushGuid(for: stroke),
                                                  catalog: SPFixtures.catalog, sketchTime: sketchTime))
  }
  return (doc, results)
}

/// Same steps as StrokeGenerator.regenerate, but with an explicit descriptor (no supersede
/// upgrade) and access to the brush before finalization.
private func spDrive(_ desc: BrushDescriptor, _ stroke: StrokeRecord, mode: BrushMode = .loading,
                     sketchTime: @escaping () -> Double = { 0 }) -> BaseBrush {
  let cp0 = stroke.controlPoints[0]
  let scale = stroke.brushScale
  let brush = BrushFactory.make(desc, xf: TrTransform.TRS(cp0.position, cp0.orientation, scale),
                                color: stroke.color, sizePS: stroke.brushSize, seed: stroke.seed, mode: mode)!
  brush.sketchTime = sketchTime
  for cp in stroke.controlPoints {
    brush.updatePositionLS(TrTransform.TRS(cp.position, cp.orientation, scale), pressure: cp.pressure)
  }
  brush.applyChangesToVisuals()
  return brush
}

private func spFinite(_ v: Vec3) -> Bool { v.x.isFinite && v.y.isFinite && v.z.isFinite }
private func spFinite(_ v: Vec4) -> Bool { v.x.isFinite && v.y.isFinite && v.z.isFinite && v.w.isFinite }

private func spAssertValid(_ g: GeometryPool, _ context: @autoclosure () -> String,
                           file: StaticString = #filePath, line: UInt = #line) {
  XCTAssertTrue(g.verifySizes(), "verifySizes \(context())", file: file, line: line)
  XCTAssertEqual(g.tris.count % 3, 0, context(), file: file, line: line)
  let n = Int32(g.vertices.count)
  XCTAssertTrue(g.tris.allSatisfy { $0 >= 0 && $0 < n }, "index out of range \(context())", file: file, line: line)
  XCTAssertTrue(g.vertices.allSatisfy(spFinite), "non-finite position \(context())", file: file, line: line)
  if g.layout.useNormals {
    XCTAssertTrue(g.normals.allSatisfy(spFinite), "non-finite normal \(context())", file: file, line: line)
  }
  if g.layout.useTangents {
    XCTAssertTrue(g.tangents.allSatisfy(spFinite), "non-finite tangent \(context())", file: file, line: line)
  }
  if g.layout.texcoord0.size > 0 {
    XCTAssertTrue(g.texcoord0.allSatisfy(spFinite), "non-finite uv0 \(context())", file: file, line: line)
  }
  if g.layout.texcoord1.size > 0 {
    XCTAssertTrue(g.texcoord1.allSatisfy(spFinite), "non-finite uv1 \(context())", file: file, line: line)
  }
}

private func spNear(_ a: Vec3, _ b: Vec3, _ tol: Float) -> Bool { simd_length(a - b) <= tol }
private func spNear(_ a: Vec2, _ b: Vec2, _ tol: Float = 1e-6) -> Bool { simd_length(a - b) <= tol }

private let spAtlasCells: [Vec2] = [Vec2(0, 0), Vec2(0.5, 0), Vec2(0, 0.5), Vec2(0.5, 0.5)]

final class SprayParticleTests: XCTestCase {

  // MARK: Fixtures and goldens

  /// SELF-GENERATED REGRESSION GOLDENS: produced by this Swift port on its first passing run
  /// (2026-10-09), NOT by Tilt Brush. They only detect unintended changes; replace them with
  /// Unity-dumped numbers once a reference export exists. The spray quad and particle counts
  /// (verts / 4) were cross-checked with an independent float64 Python re-implementation of
  /// the knot/keep/spacing rules; Hypergrid (pressure smoothing) was not.
  private static let goldens: [String: SPSummary] = [
    "Bristles.tilt": SPSummary(strokes: 67, generated: 67, verts: 1444, tris: 722),
    "Splatter.tilt": SPSummary(strokes: 67, generated: 67, verts: 8944, tris: 4472),
    "Hypergrid.tilt": SPSummary(strokes: 68, generated: 68, verts: 4708, tris: 2354),
    "Bubbles.tilt": SPSummary(strokes: 67, generated: 67, verts: 5752, tris: 2876),
    "Dots.tilt": SPSummary(strokes: 67, generated: 67, verts: 3896, tris: 1948),
    "Embers.tilt": SPSummary(strokes: 67, generated: 67, verts: 13280, tris: 6640),
    "Smoke.tilt": SPSummary(strokes: 67, generated: 67, verts: 2008, tris: 1004),
    "Snow.tilt": SPSummary(strokes: 66, generated: 66, verts: 13084, tris: 6542),
    "Stars.tilt": SPSummary(strokes: 68, generated: 68, verts: 11404, tris: 5702),
  ]

  func testFixturesRegenerateWithValidGeometryAndMatchGoldens() throws {
    var report: [String] = []
    for name in SPFixtures.all {
      let (doc, results) = try spRegenerateAll(name)
      var summary = SPSummary()
      summary.strokes = doc.sketch.strokes.count
      for (i, r) in results.enumerated() {
        guard let r else { continue }
        summary.generated += 1
        summary.verts += r.geometry.numVerts
        summary.tris += r.geometry.numTris
        spAssertValid(r.geometry, "\(name) stroke \(i)")
        switch r.brush.geometryConfig {
        case .spray: XCTAssertTrue(SPFixtures.spray.contains(name), name)
        case .lifetimeSpray: XCTAssertTrue(SPFixtures.lifetime.contains(name), name)
        case .geniusParticles: XCTAssertTrue(SPFixtures.particles.contains(name), name)
        default: XCTFail("\(name): unexpected family \(r.brush.geometryConfig)")
        }
      }
      XCTAssertGreaterThan(summary.generated, 0, name)
      XCTAssertGreaterThan(summary.verts, 0, name)
      report.append("\"\(name)\": SPSummary(strokes: \(summary.strokes), generated: \(summary.generated), verts: \(summary.verts), tris: \(summary.tris)),")
      if let golden = Self.goldens[name] {
        XCTAssertEqual(summary, golden, "\(name) drifted from its self-generated golden")
      } else {
        XCTFail("missing golden for \(name): \(summary)")
      }
    }
    print("SprayParticleTests goldens:\n" + report.joined(separator: "\n"))
  }

  func testOtherFamilyMembersRegenerateFromBristlesControlPoints() throws {
    // No fixtures exist for these, so reuse CoarseBristles control points.
    let doc = try SPFixtures.document("Bristles.tilt")
    for guid in [SPFixtures.leaves, SPFixtures.dotMarker, SPFixtures.danceFloor, SPFixtures.waveformParticles] {
      let desc = SPFixtures.descriptor(guid)
      var verts = 0
      for (i, stroke) in doc.sketch.strokes.enumerated() {
        guard let r = try StrokeGenerator.regenerate(stroke, brushGuid: desc.guid, catalog: SPFixtures.catalog) else { continue }
        spAssertValid(r.geometry, "\(desc.name) stroke \(i)")
        verts += r.geometry.numVerts
        if guid == SPFixtures.dotMarker {
          // atlasV == 1: unit-square UVs in BR, BL, FR, FL order.
          let expected = [Vec2(0, 1), Vec2(0, 0), Vec2(1, 1), Vec2(1, 0)]
          for v in 0 ..< r.geometry.numVerts {
            XCTAssertTrue(spNear(Vec2(r.geometry.texcoord0[v].x, r.geometry.texcoord0[v].y), expected[v % 4]))
          }
        }
      }
      XCTAssertGreaterThan(verts, 0, desc.name)
    }
  }

  // MARK: Determinism

  func testRegenerateTwiceGivesIdenticalGeometry() throws {
    for name in SPFixtures.all {
      let a = try spRegenerateAll(name).results
      let b = try spRegenerateAll(name).results
      XCTAssertEqual(a.count, b.count)
      for i in a.indices {
        XCTAssertEqual(a[i]?.geometry, b[i]?.geometry, "\(name) stroke \(i)")
      }
    }
  }

  func testDifferentSeedsGiveDifferentScatterButSameCounts() throws {
    for name in ["Bristles.tilt", "Splatter.tilt", "Bubbles.tilt", "Dots.tilt", "Smoke.tilt", "Stars.tilt"] {
      let a = try spRegenerateAll(name).results
      let b = try spRegenerateAll(name, seedDelta: 7919).results
      var compared = 0, differing = 0
      for i in a.indices {
        guard let ga = a[i]?.geometry, let gb = b[i]?.geometry else {
          XCTAssertEqual(a[i] == nil, b[i] == nil, "\(name) stroke \(i)")
          continue
        }
        // Quad and particle counts depend only on spacing, never on the seed.
        XCTAssertEqual(ga.numVerts, gb.numVerts, "\(name) stroke \(i)")
        XCTAssertEqual(ga.tris, gb.tris, "\(name) stroke \(i)")
        compared += 1
        if ga.vertices != gb.vertices { differing += 1 }
      }
      XCTAssertGreaterThan(compared, 0, name)
      XCTAssertEqual(differing, compared, "\(name): every stroke should scatter differently")
    }
    // HyperGrid has no random parameters (no variance, atlas or random alpha): seed-independent.
    let a = try spRegenerateAll("Hypergrid.tilt").results
    let b = try spRegenerateAll("Hypergrid.tilt", seedDelta: 7919).results
    for i in a.indices { XCTAssertEqual(a[i]?.geometry, b[i]?.geometry) }
  }

  // MARK: Spray

  func testSprayAtlasUVsFallIn2x2Cells() throws {
    for name in SPFixtures.spray {
      var cellUse = [Int](repeating: 0, count: 4)
      for r in try spRegenerateAll(name).results.compactMap({ $0 }) {
        XCTAssertGreaterThan(r.brush.textureAtlasV ?? 0, 1)
        let g = r.geometry
        XCTAssertEqual(g.numVerts % 4, 0)
        for q in stride(from: 0, to: g.numVerts, by: 4) {
          let uv = (0 ..< 4).map { Vec2(g.texcoord0[q + $0].x, g.texcoord0[q + $0].y) }
          // BL (index 1) holds the cell origin.
          guard let cell = spAtlasCells.firstIndex(where: { spNear($0, uv[1]) }) else {
            XCTFail("\(name): BL uv \(uv[1]) is not a cell origin"); continue
          }
          cellUse[cell] += 1
          let o = spAtlasCells[cell]
          XCTAssertTrue(spNear(uv[0], o + Vec2(0, 0.5)))    // BR
          XCTAssertTrue(spNear(uv[2], o + Vec2(0.5, 0.5)))  // FR
          XCTAssertTrue(spNear(uv[3], o + Vec2(0.5, 0)))    // FL
          XCTAssertTrue(g.texcoord0[q ..< q + 4].allSatisfy { $0.z == 0 && $0.w == 0 })
        }
      }
      XCTAssertTrue(cellUse.allSatisfy { $0 > 0 }, "\(name): all four atlas cells should be used: \(cellUse)")
    }
  }

  func testSprayQuadsAreFlatWithSharedNormalAndTangent() throws {
    for r in try spRegenerateAll("Splatter.tilt").results.compactMap({ $0 }) {
      let g = r.geometry
      for q in stride(from: 0, to: g.numVerts, by: 4) {
        for k in 1 ..< 4 {
          XCTAssertEqual(g.normals[q + k], g.normals[q])
          XCTAssertEqual(g.tangents[q + k], g.tangents[q])
        }
        XCTAssertEqual(g.tangents[q].w, 1)
        XCTAssertEqual(simd_length(g.normals[q]), 1, accuracy: 1e-4)
        // Tangent = normalized FL - BL.
        let facing = simd_normalize(g.vertices[q + 3] - g.vertices[q + 1])
        XCTAssertTrue(spNear(Vec3(g.tangents[q].x, g.tangents[q].y, g.tangents[q].z), facing, 1e-3))
        // Triangles (BR, BL, FL), (BR, FL, FR).
        let t = Array(g.tris[(q / 4) * 6 ..< (q / 4) * 6 + 6]).map { Int($0) - q }
        XCTAssertEqual(t, [0, 1, 3, 0, 3, 2])
      }
    }
  }

  func testDoubleSidedSprayMirrorsSingleSided() throws {
    let doc = try SPFixtures.document("Bristles.tilt")
    let single = SPFixtures.descriptor(SPFixtures.coarseBristles)
    let double = SPFixtures.descriptor(SPFixtures.coarseBristlesDoubleSided)
    XCTAssertTrue(double.renderBackfaces)
    XCTAssertFalse(single.renderBackfaces)
    var checked = 0
    for stroke in doc.sketch.strokes.prefix(10) {
      let gs = spDrive(single, stroke).finalizeBatchedBrush()
      let gd = spDrive(double, stroke).finalizeBatchedBrush()
      spAssertValid(gd, "double-sided")
      XCTAssertEqual(gd.numVerts, 2 * gs.numVerts)
      XCTAssertEqual(gd.numTris, 2 * gs.numTris)
      for v in 0 ..< gs.numVerts {
        let front = (v / 4) * 8 + (v % 4) * 2
        XCTAssertEqual(gd.vertices[front], gs.vertices[v])
        XCTAssertEqual(gd.vertices[front + 1], gs.vertices[v])
        XCTAssertEqual(gd.normals[front + 1], -gd.normals[front])
        XCTAssertEqual(gd.texcoord0[front + 1], gd.texcoord0[front])
        XCTAssertEqual(gd.tangents[front].w, 1)
        XCTAssertEqual(gd.tangents[front + 1].w, -1)
      }
      checked += gs.numVerts
    }
    XCTAssertGreaterThan(checked, 0)
  }

  func testSprayPreviewDecayKeepsTailGeometryAndSalts() throws {
    let desc = SPFixtures.descriptor(SPFixtures.coarseBristles)
    let xf0 = TrTransform.TRS(.zero, .identity, 1)
    let brush = try XCTUnwrap(BrushFactory.make(desc, xf: xf0, color: SIMD4(1, 1, 1, 1), sizePS: 0.5,
                                                seed: 1234, mode: .preview) as? SprayBrush)
    XCTAssertFalse(brush.alwaysRebuildPreviewBrush())
    XCTAssertTrue(brush.needsStraightEdgeProxy())
    func draw(_ range: ClosedRange<Int>) {
      for i in range {
        brush.updatePositionLS(TrTransform.TRS(Vec3(Float(i) * 0.6, 0, 0), .identity, 1), pressure: 1)
        brush.applyChangesToVisuals()
      }
    }
    draw(0 ... 9)  // 9 kept knots (the first update sits on the initial knot)
    brush.decayBrush(deltaTime: 0.15)  // nothing expires yet
    XCTAssertEqual(brush.decayedKnots, 0)
    draw(10 ... 19)
    XCTAssertTrue(brush.knotInvariantsHold())
    let before = brush.geometry
    let knotsBefore = brush.knots
    // The first 9 timers reach 0.25 > previewDuration; the newer 10 are at 0.1.
    brush.decayBrush(deltaTime: 0.1)
    let shift = knotsBefore.count - brush.knots.count
    XCTAssertEqual(shift, 9)
    XCTAssertEqual(brush.decayedKnots, shift)
    XCTAssertTrue(brush.knotInvariantsHold())
    spAssertValid(brush.geometry, "decayed")
    let tailStart = knotsBefore[shift].iVert + knotsBefore[shift].nVert
    XCTAssertGreaterThan(before.numVerts - tailStart, 0)
    XCTAssertEqual(brush.geometry.vertices, Array(before.vertices[tailStart...]))
    // Regenerating the surviving knots reuses the same salts (decayed-knot offset).
    brush.firstChangedControlPoint = 1
    brush.applyChangesToVisuals()
    XCTAssertEqual(brush.geometry.vertices, Array(before.vertices[tailStart...]))
    XCTAssertEqual(brush.geometry.texcoord0, Array(before.texcoord0[tailStart...]))
  }

  // MARK: Lifetime spray

  func testLifetimeUv1IsCornerMinusCentreWithBirthTime() throws {
    let (_, results) = try spRegenerateAll("Hypergrid.tilt", sketchTime: { 42.5 })
    var quads = 0
    for r in results.compactMap({ $0 }) {
      let g = r.geometry
      XCTAssertEqual(g.layout.texcoord1.size, 4)
      XCTAssertEqual(g.layout.texcoord1.semantic, .vector)
      XCTAssertEqual(g.numVerts % 4, 0)
      for q in stride(from: 0, to: g.numVerts, by: 4) {
        let corners = (0 ..< 4).map { g.vertices[q + $0] }
        let centre = (corners[0] + corners[1] + corners[2] + corners[3]) / 4
        let scale = max(simd_length(centre), 1)
        for k in 0 ..< 4 {
          let uv1 = g.texcoord1[q + k]
          XCTAssertTrue(spNear(Vec3(uv1.x, uv1.y, uv1.z), corners[k] - centre, 1e-5 * scale))
          XCTAssertEqual(uv1.w, 42.5)
        }
        quads += 1
      }
    }
    XCTAssertGreaterThan(quads, 0)
  }

  func testBirthTimeClock() {
    XCTAssertEqual(BirthTimeClock().birthTime(timestampMs: 1500), 1.5)
    XCTAssertEqual(BirthTimeClock(sketchTimeBase: 10).birthTime(timestampMs: 1500), 11.5)
    XCTAssertEqual(BirthTimeClock(sketchTimeBase: 10, forceDeterministic: true).birthTime(timestampMs: 1500), 0)
  }

  // MARK: Particles

  func testParticleCornersShareCentreOriginAndCornerIndex() throws {
    for name in SPFixtures.particles {
      for (s, r) in try spRegenerateAll(name, sketchTime: { 3 }).results.enumerated() {
        guard let r else { continue }
        let g = r.geometry
        XCTAssertEqual(g.layout.normalSemantic, .position)
        XCTAssertEqual(g.layout.texcoord1.semantic, .position)
        XCTAssertFalse(g.layout.useTangents)
        XCTAssertEqual(g.numVerts % 4, 0, "\(name) stroke \(s)")
        XCTAssertEqual(g.numTris * 2, g.numVerts)
        let atlas = (r.brush.textureAtlasV ?? 0) > 1
        for p in stride(from: 0, to: g.numVerts, by: 4) {
          let centre = g.normals[p]
          let origin = g.texcoord1[p]
          var cornerDistances: [Float] = []
          var sum = Vec3.zero
          for k in 0 ..< 4 {
            XCTAssertEqual(g.normals[p + k], centre)
            XCTAssertEqual(Vec3(g.texcoord1[p + k].x, g.texcoord1[p + k].y, g.texcoord1[p + k].z),
                           Vec3(origin.x, origin.y, origin.z))
            XCTAssertEqual(g.texcoord1[p + k].w, Float(k), "corner index in build order")
            XCTAssertEqual(g.texcoord0[p + k].z, g.texcoord0[p].z)  // roll
            XCTAssertEqual(g.texcoord0[p + k].w, 3)                 // birth time, not preview
            XCTAssertEqual(g.colors[p + k], g.colors[p])
            cornerDistances.append(simd_length(g.vertices[p + k] - centre))
            sum += g.vertices[p + k]
          }
          let half = cornerDistances[0]
          XCTAssertGreaterThan(half, 0)
          for d in cornerDistances { XCTAssertEqual(d, half, accuracy: 1e-4 * max(half, 1)) }
          XCTAssertTrue(spNear(sum / 4, centre, 1e-4 * max(simd_length(centre), 1)))
          // UVs: BL = cell origin, FL = +u, BR = +v, FR = +uv (cell size 1 without atlas).
          let cell: Float = atlas ? 0.5 : 1
          let o = Vec2(g.texcoord0[p + 1].x, g.texcoord0[p + 1].y)
          if atlas { XCTAssertTrue(spAtlasCells.contains { spNear($0, o) }) } else { XCTAssertEqual(o, Vec2(0, 0)) }
          XCTAssertTrue(spNear(Vec2(g.texcoord0[p + 3].x, g.texcoord0[p + 3].y), o + Vec2(cell, 0)))
          XCTAssertTrue(spNear(Vec2(g.texcoord0[p + 0].x, g.texcoord0[p + 0].y), o + Vec2(0, cell)))
          XCTAssertTrue(spNear(Vec2(g.texcoord0[p + 2].x, g.texcoord0[p + 2].y), o + Vec2(cell, cell)))
          let t = Array(g.tris[(p / 4) * 6 ..< (p / 4) * 6 + 6]).map { Int($0) - p }
          XCTAssertEqual(t, [0, 1, 3, 0, 3, 2])
        }
      }
    }
  }

  func testParticlesAreArcLengthSpacedAndHangingParticleIsRemoved() throws {
    let desc = SPFixtures.descriptor(SPFixtures.embers)
    // An L-shaped path: 1 unit along +X, then 0.95 along +Z, with a CP every 0.05 units.
    // (Total length 1.95 keeps floor(length / interval) away from an integer boundary.)
    var path: [Vec3] = (0 ... 20).map { Vec3(Float($0) * 0.05, 0, 0) }
    path += (1 ... 19).map { Vec3(1, 0, Float($0) * 0.05) }
    let cps = path.map { ControlPoint(position: $0, orientation: .identity, pressure: 0.6) }
    var stroke = StrokeRecord(brushIndex: 0, color: SIMD4(1, 0.5, 0.25, 1), brushSize: 0.05, controlPoints: cps)
    stroke.seed = 99

    let brush = try XCTUnwrap(spDrive(desc, stroke) as? GeniusParticlesBrush)
    let interval = brush.particleSpawnInterval
    XCTAssertEqual(interval, (0.0025 * 10) / desc.particleRate!)
    let totalLength: Float = 1.95
    let expected = Int((totalLength / interval).rounded(.down)) + 1
    // Live geometry carries one extra particle hanging on the pointer.
    XCTAssertEqual(brush.numVerts, (expected + 1) * 4)
    XCTAssertEqual(Vec3(brush.geometry.texcoord1[brush.numVerts - 4].x,
                        brush.geometry.texcoord1[brush.numVerts - 4].y,
                        brush.geometry.texcoord1[brush.numVerts - 4].z), path.last!)
    let g = brush.finalizeBatchedBrush()
    XCTAssertEqual(g.numVerts, expected * 4)
    spAssertValid(g, "L path")

    func pointAtArcLength(_ s: Float) -> Vec3 {
      s <= 1 ? Vec3(s, 0, 0) : Vec3(1, 0, s - 1)
    }
    for n in 0 ..< expected {
      let o = g.texcoord1[n * 4]
      XCTAssertTrue(spNear(Vec3(o.x, o.y, o.z), pointAtArcLength(Float(n) * interval), 1e-4),
                    "particle \(n) origin \(o)")
    }
  }

  func testSingleClickMakesOneParticleAtFirstKnotWithMinimumPressure() throws {
    let desc = SPFixtures.descriptor(SPFixtures.bubbles)
    let p0 = Vec3(1, 2, 3)
    // Second CP moved a little (less than one spawn interval).
    let cps = [ControlPoint(position: p0, orientation: .identity, pressure: 0.1),
               ControlPoint(position: p0 + Vec3(0.001, 0, 0), orientation: .identity, pressure: 0.1)]
    var stroke = StrokeRecord(brushIndex: 0, color: SIMD4(1, 1, 1, 1), brushSize: 0.1, controlPoints: cps)
    stroke.seed = 5
    let brush = spDrive(desc, stroke)
    XCTAssertEqual(brush.currentGeometry?.numVerts, 8)  // particle + hanging particle
    let g = brush.finalizeBatchedBrush()
    XCTAssertEqual(g.numVerts, 4)
    spAssertValid(g, "single click")
    for k in 0 ..< 4 { XCTAssertEqual(Vec3(g.texcoord1[k].x, g.texcoord1[k].y, g.texcoord1[k].z), p0) }
    // Bubbles: pressureSizeRange [0, 1], sizeVariance 0 -> size = brushSize * max(0.8, p).
    let size: Float = 0.1 * 0.8
    let halfDiagonal = size * 0.5 * Float(2).squareRoot()
    XCTAssertEqual(simd_length(g.vertices[0] - g.normals[0]), halfDiagonal, accuracy: 1e-6)
  }

  func testParticlePreviewUsesNegativeBirthTimeAndDecays() throws {
    let desc = SPFixtures.descriptor(SPFixtures.embers)
    let brush = try XCTUnwrap(BrushFactory.make(desc, xf: TrTransform.TRS(.zero, .identity, 1),
                                                color: SIMD4(1, 1, 1, 1), sizePS: 0.05, seed: 77,
                                                mode: .preview) as? GeniusParticlesBrush)
    brush.sketchTime = { 2.0 }
    for i in 0 ... 30 {
      brush.updatePositionLS(TrTransform.TRS(Vec3(Float(i) * 0.05, 0, 0), .identity, 1), pressure: 1)
      brush.applyChangesToVisuals()
    }
    XCTAssertTrue(brush.geometry.texcoord0.allSatisfy { $0.w == -2.0 })
    let knotsBefore = brush.knots.count
    let vertsBefore = brush.numVerts
    brush.decayBrush(deltaTime: BaseBrush.previewDuration * 2)
    XCTAssertLessThan(brush.knots.count, knotsBefore)
    XCTAssertLessThan(brush.numVerts, vertsBefore)
    XCTAssertTrue(brush.knotInvariantsHold())
    spAssertValid(brush.geometry, "decayed particles")
    // Keep drawing after the decay: still valid, still one particle hanging on the pointer.
    for i in 31 ... 40 {
      brush.updatePositionLS(TrTransform.TRS(Vec3(Float(i) * 0.05, 0, 0), .identity, 1), pressure: 1)
      brush.applyChangesToVisuals()
    }
    spAssertValid(brush.geometry, "after decay")
    XCTAssertTrue(brush.knotInvariantsHold())
    let last = brush.geometry.texcoord1[brush.numVerts - 4]
    XCTAssertEqual(Vec3(last.x, last.y, last.z), Vec3(2.0, 0, 0))
  }

  func testSaltLayoutsMatchUpstream() throws {
    let xf = TrTransform.TRS(.zero, .identity, 1)
    let spray = SprayBrush(desc: SPFixtures.descriptor(SPFixtures.coarseBristles), xf: xf,
                           color: SIMD4(1, 1, 1, 1), sizePS: 1, seed: 0, mode: .loading)
    XCTAssertEqual(spray.calculateSalt(3, 2), 10 * (3 * 12 + 2))
    XCTAssertEqual(spray.calculateSalt(3, 14), 10 * (3 * 12 + 2))  // wraps every 12 quads
    let lifetime = MidpointPlusLifetimeSprayBrush(desc: SPFixtures.descriptor(SPFixtures.danceFloor), xf: xf,
                                                  color: SIMD4(1, 1, 1, 1), sizePS: 1, seed: 0, mode: .loading)
    XCTAssertEqual(lifetime.calculateSalt(3, 7), 10 * (3 * 5 + 7))  // no wrap upstream
    XCTAssertEqual(lifetime.NS, 1)
    XCTAssertTrue(lifetime.smoothPositions)
    let particles = GeniusParticlesBrush(desc: SPFixtures.descriptor(SPFixtures.bubbles), xf: xf,
                                         color: SIMD4(1, 1, 1, 1), sizePS: 1, seed: 0, mode: .loading)
    XCTAssertEqual(particles.calculateSalt(3, 5), 16 * (3 * 16 + 5))
    XCTAssertFalse(particles.smoothPositions)
    XCTAssertFalse(spray.smoothPositions)
  }
}
