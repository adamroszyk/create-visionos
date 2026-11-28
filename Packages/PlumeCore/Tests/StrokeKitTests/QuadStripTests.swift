// Copyright 2026 100visionapps. Portions derived from Tilt Brush, Copyright 2020 Google LLC.
// Licensed under the Apache License, Version 2.0. See LICENSE and NOTICE.
//
// Tests for the QuadStripBrush port (Sources/StrokeKit/Brushes/QuadStrip*.swift), which ports
// Assets/Scripts/Brushes/QuadStripBrush*.cs and QuadStripUnitizedUVBrush.cs.

import XCTest
import simd
import PlumeMath
import BrushKit
import TiltFormat
@testable import StrokeKit

/// Shared fixtures in Packages/PlumeCore/Fixtures, located relative to this file.
private enum QuadStripFixtures {
  static let perfTestDir = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent()   // StrokeKitTests
    .deletingLastPathComponent()   // Tests
    .deletingLastPathComponent()   // PlumeCore
    .appendingPathComponent("Fixtures/TiltBrush/PerfTest")

  static let stretchUV = ["Light", "Ink", "Fire", "OilPaint", "Hypercolor", "SoftHighlighter", "Velvet",
                          "Waveform", "Simple"]
  static let distanceUV = ["Flat", "Marker", "Paper", "Duct", "Highlighter", "Rainbow", "Streamers", "ThickPaint"]
  static var all: [String] { stretchUV + distanceUV }

  static let catalog: BrushCatalog = try! BrushCatalog.bundled()

  struct Regenerated {
    var name: String
    var strokes: [StrokeRecord]
    var descriptors: [BrushDescriptor]
    /// nil where the brush discarded the stroke (ShouldDiscard).
    var pools: [GeometryPool?]
  }

  /// One regeneration pass over every fixture, shared by the tests below.
  static let cached: [String: Regenerated] = {
    var out: [String: Regenerated] = [:]
    for name in all { out[name] = try! regenerate(name) }
    return out
  }()

  static func regenerate(_ name: String) throws -> Regenerated {
    let doc = try TiltDocument(contentsOf: perfTestDir.appendingPathComponent("\(name).tilt"))
    var out = Regenerated(name: name, strokes: doc.sketch.strokes, descriptors: [], pools: [])
    for stroke in doc.sketch.strokes {
      let guid = doc.brushGuid(for: stroke)
      let desc = try XCTUnwrap(guid.flatMap { catalog.descriptor(for: catalog.resolveForLoad($0)) })
      out.descriptors.append(desc)
      let gen = try StrokeGenerator.regenerate(stroke, brushGuid: guid, catalog: catalog)
      out.pools.append(gen?.geometry)
    }
    return out
  }
}

final class QuadStripTests: XCTestCase {
  // MARK: Helpers

  private var catalog: BrushCatalog { QuadStripFixtures.catalog }

  private func descriptor(_ name: String, backfaces: Bool) throws -> BrushDescriptor {
    try XCTUnwrap(catalog.brushes.first { $0.name == name && $0.renderBackfaces == backfaces },
                  "\(name) backfaces=\(backfaces)")
  }

  /// Structural validity of a finished pool.
  private func assertValid(_ pool: GeometryPool, _ context: String, file: StaticString = #filePath, line: UInt = #line) {
    XCTAssertTrue(pool.verifySizes(), "verifySizes \(context)", file: file, line: line)
    XCTAssertEqual(pool.tris.count % 3, 0, context, file: file, line: line)
    let n = Int32(pool.vertices.count)
    XCTAssertTrue(pool.tris.allSatisfy { $0 >= 0 && $0 < n }, "index out of range \(context)", file: file, line: line)
    func finite3(_ v: Vec3) -> Bool { v.x.isFinite && v.y.isFinite && v.z.isFinite }
    func finite4(_ v: Vec4) -> Bool { v.x.isFinite && v.y.isFinite && v.z.isFinite && v.w.isFinite }
    XCTAssertTrue(pool.vertices.allSatisfy(finite3), "non-finite position \(context)", file: file, line: line)
    XCTAssertTrue(pool.normals.allSatisfy(finite3), "non-finite normal \(context)", file: file, line: line)
    XCTAssertTrue(pool.tangents.allSatisfy(finite4), "non-finite tangent \(context)", file: file, line: line)
    XCTAssertTrue(pool.texcoord0.allSatisfy(finite4), "non-finite uv0 \(context)", file: file, line: line)
  }

  /// Checks the welded single-sided topology (FlatGeometry style) and returns the number of
  /// quads in each connected run. A run of k+1 quads must use exactly 4 + 2k vertices.
  @discardableResult
  private func weldedRuns(_ pool: GeometryPool, _ context: String,
                          file: StaticString = #filePath, line: UInt = #line) -> [Int] {
    XCTAssertEqual(pool.tris.count % 6, 0, context, file: file, line: line)
    var runs: [Int] = []
    var prevBase = -4
    for q in 0 ..< pool.tris.count / 6 {
      let t = pool.tris[(6 * q) ..< (6 * q + 6)].map(Int.init)
      let b = t[0]
      // (BR, BL, FL) (BR, FL, FR) with BR=b, BL=b+1, FR=b+2, FL=b+3
      XCTAssertEqual(t, [b, b + 1, b + 3, b, b + 3, b + 2], "quad \(q) \(context)", file: file, line: line)
      if b == prevBase + 2 && q > 0 {
        runs[runs.count - 1] += 1  // shares BR/BL with the previous quad's FR/FL
      } else {
        XCTAssertEqual(b, prevBase + 4, "quad \(q) \(context)", file: file, line: line)
        runs.append(1)
      }
      prevBase = b
    }
    let expectedVerts = runs.reduce(0) { $0 + 4 + 2 * ($1 - 1) }
    XCTAssertEqual(pool.vertices.count, expectedVerts, "4 + 2k verts per run \(context)", file: file, line: line)
    return runs
  }

  /// Indices of the first quad's base vertex for each welded run.
  private func runStartBases(_ pool: GeometryPool) -> [Int] {
    var starts: [Int] = []
    var prevBase = -4
    for q in 0 ..< pool.tris.count / 6 {
      let b = Int(pool.tris[6 * q])
      if q == 0 || b != prevBase + 2 { starts.append(b) }
      prevBase = b
    }
    return starts
  }

  /// Drives a brush directly the way StrokeGenerator does (cp0 fed again first).
  private func drive(_ desc: BrushDescriptor, _ points: [Vec3], ori: Quat = .identity, sizePS: Float = 0.1,
                     pressure: Float = 1, color: SIMD4<Float> = SIMD4(1, 0.5, 0.25, 1), seed: Int32 = 1234,
                     step: ((QuadStripBrush) -> Void)? = nil) throws -> (brush: QuadStripBrush, pool: GeometryPool?) {
    let xf0 = TrTransform.TRS(points[0], ori, 1)
    let base = try XCTUnwrap(BrushFactory.make(desc, xf: xf0, color: color, sizePS: sizePS, seed: seed, mode: .loading))
    let brush = try XCTUnwrap(base as? QuadStripBrush)
    for p in points {
      brush.updatePositionLS(TrTransform.TRS(p, ori, 1), pressure: pressure)
      step?(brush)
    }
    brush.applyChangesToVisuals()
    if brush.shouldDiscard() { return (brush, nil) }
    return (brush, brush.finalizeBatchedBrush())
  }

  // MARK: Fixtures

  func testEveryQuadStripFixtureRegeneratesValidWeldedGeometry() throws {
    for name in QuadStripFixtures.all {
      let r = try XCTUnwrap(QuadStripFixtures.cached[name])
      XCTAssertGreaterThan(r.strokes.count, 0, name)
      for (i, pool) in r.pools.enumerated() {
        let desc = r.descriptors[i]
        guard case .quadStrip = desc.geometryConfig else { return XCTFail("\(name) is \(desc.geometryConfig)") }
        XCTAssertFalse(desc.renderBackfaces, "\(name): fixtures are single-sided")
        let pool = try XCTUnwrap(pool, "\(name) stroke \(i) discarded")
        XCTAssertEqual(pool.layout, QuadStripRegistration.maker!(desc, .identity, SIMD4(1, 1, 1, 1), 1, 0, .loading).vertexLayout)
        assertValid(pool, "\(name) stroke \(i)")
        weldedRuns(pool, "\(name) stroke \(i)")
      }
    }
  }

  func testRegenerationIsDeterministic() throws {
    for name in QuadStripFixtures.all {
      let first = try XCTUnwrap(QuadStripFixtures.cached[name])
      let second = try QuadStripFixtures.regenerate(name)
      XCTAssertEqual(first.pools, second.pools, name)
    }
  }

  /// Regression goldens. These numbers were produced by this Swift port itself (2026-10-09);
  /// they are NOT verified against a Unity/Tilt Brush mesh dump. Update them only for a
  /// deliberate behaviour change, and replace them with Unity-dumped goldens when available.
  func testSummaryGoldens() throws {
    let goldens: [(name: String, verts: Int, triangles: Int, runs: Int)] = [
      ("Light", 2452, 2296, 78),
      ("Flat", 1298, 1156, 71),
      ("Ink", 2452, 2296, 78),
    ]
    for g in goldens {
      let r = try XCTUnwrap(QuadStripFixtures.cached[g.name])
      let pools = r.pools.compactMap { $0 }
      XCTAssertEqual(pools.count, 67, g.name)
      XCTAssertEqual(pools.reduce(0) { $0 + $1.vertices.count }, g.verts, g.name)
      XCTAssertEqual(pools.reduce(0) { $0 + $1.numTris }, g.triangles, g.name)
      XCTAssertEqual(pools.reduce(0) { $0 + runStartBases($1).count }, g.runs, g.name)
    }
  }

  func testHypercolorStoresWidthInTexcoord0Z() throws {
    let r = try XCTUnwrap(QuadStripFixtures.cached["Hypercolor"])
    XCTAssertEqual(r.descriptors[0].geometryConfig, .quadStrip(.stretch(storeWidthInTexcoord0Z: true)))
    var checked = 0
    for pool in r.pools.compactMap({ $0 }) {
      XCTAssertEqual(pool.layout.texcoord0, TexcoordInfo(size: 3, semantic: .xyIsUvZIsDistance))
      XCTAssertTrue(pool.texcoord0.allSatisfy { $0.z >= 0 && $0.w == 0 })
      XCTAssertTrue(pool.texcoord0.contains { $0.z > 0 })
      // uv0.z is the quad's trailing width |v0 - v2|, i.e. |BL - BR| at the start of a run.
      for b in runStartBases(pool) {
        let width = simd_length(pool.vertices[b + 1] - pool.vertices[b])
        XCTAssertEqual(pool.texcoord0[b].z, width, accuracy: 1e-6)
        XCTAssertEqual(pool.texcoord0[b + 1].z, width, accuracy: 1e-6)
        checked += 1
      }
    }
    XCTAssertGreaterThan(checked, 0)
    // Without the flag uv0 stays 2-component.
    let light = try XCTUnwrap(QuadStripFixtures.cached["Light"])
    XCTAssertEqual(light.pools[0]?.layout.texcoord0, TexcoordInfo(size: 2, semantic: .xyIsUv))
    XCTAssertTrue(light.pools.compactMap { $0 }.allSatisfy { $0.texcoord0.allSatisfy { $0.z == 0 } })
  }

  func testDistanceUVAlphaIsZeroAtSegmentStartAndTip() throws {
    for name in QuadStripFixtures.distanceUV {
      let r = try XCTUnwrap(QuadStripFixtures.cached[name])
      for (i, pool) in r.pools.enumerated() {
        let pool = try XCTUnwrap(pool)
        for b in runStartBases(pool) {
          XCTAssertEqual(pool.colors[b].w, 0, "\(name) stroke \(i) BR")
          XCTAssertEqual(pool.colors[b + 1].w, 0, "\(name) stroke \(i) BL")
        }
        let n = pool.vertices.count
        XCTAssertEqual(pool.colors[n - 1].w, 0, "\(name) stroke \(i) tip FL")
        XCTAssertEqual(pool.colors[n - 2].w, 0, "\(name) stroke \(i) tip FR")
      }
    }
  }

  // MARK: Synthetic strokes

  private static func line(_ count: Int, spacing: Float = 0.1, y: Float = 0) -> [Vec3] {
    (0 ..< count).map { Vec3(Float($0) * spacing, y, 0) }
  }

  func testStraightLineDistanceUV() throws {
    let flat = try descriptor("Flat", backfaces: false)
    let (brush, pool) = try drive(flat, Self.line(20))
    let p = try XCTUnwrap(pool)
    // cp0 is fed twice (no-op), then each of the 19 moves (0.1 >= interval 0.035) lays a quad.
    XCTAssertEqual(brush.leadingQuadIndex, 19)
    XCTAssertEqual(weldedRuns(p, "line"), [19])
    XCTAssertEqual(p.vertices.count, 4 + 2 * 18)
    XCTAssertEqual(p.numTris, 38)
    assertValid(p, "line")
    // Pointer forward +Z, moving +X: right = +Y, normal = +Z; width = pressured size 0.1.
    for q in 0 ..< 19 {
      let b = Int(p.tris[6 * q])
      XCTAssertEqual(simd_length(p.vertices[b] - p.vertices[b + 1]), 0.1, accuracy: 1e-5)
      XCTAssertEqual(p.vertices[b].y - p.vertices[b + 1].y, 0.1, accuracy: 1e-5)  // BR is at +right
      XCTAssertEqual(p.vertices[b + 2].x, Float(q + 1) * 0.1, accuracy: 1e-5)
    }
    XCTAssertTrue(p.normals.allSatisfy { simd_distance($0, Vec3(0, 0, 1)) < 1e-5 })
    XCTAssertTrue(p.tangents.allSatisfy { abs(abs($0.x) - 1) < 1e-5 && abs($0.w) == 1 })
    // u advances by tileRate * length / size = 1 per quad from a random start.
    for q in 0 ..< 19 {
      let b = Int(p.tris[6 * q])
      XCTAssertEqual(p.texcoord0[b + 2].x - p.texcoord0[b].x, 1, accuracy: 1e-4)
    }
    // Fade: 0 at both ends, 255 in the middle (fade distance 0.25 units).
    XCTAssertEqual(p.colors[0].w, 0)
    XCTAssertEqual(p.colors[p.vertices.count - 1].w, 0)
    XCTAssertEqual(p.colors[2 * 10 + 2].w, 255)
  }

  func testStraightLineStretchUV() throws {
    let ink = try descriptor("Ink", backfaces: false)
    let (_, pool) = try drive(ink, Self.line(20))
    let p = try XCTUnwrap(pool)
    XCTAssertEqual(weldedRuns(p, "ink line"), [19])
    assertValid(p, "ink line")
    // u is stretched 0...1 over the segment; v spans one of Ink's 4 atlas rows.
    XCTAssertEqual(p.texcoord0[0].x, 0)
    XCTAssertEqual(p.texcoord0[p.vertices.count - 1].x, 1, accuracy: 1e-5)
    let v0 = p.texcoord0[1].y, v1 = p.texcoord0[0].y
    XCTAssertEqual(v1 - v0, 0.25, accuracy: 1e-6)
    XCTAssertEqual((v0 * 4).rounded(), v0 * 4)
    // StretchUV keeps the pressured opacity (Ink: 1).
    XCTAssertTrue(p.colors.allSatisfy { $0 == SIMD4(255, 127, 63, 255) })
  }

  func testHairpinReversalForcesBreak() throws {
    let flat = try descriptor("Flat", backfaces: false)
    // Out along +X, then back along -X offset by half a brush width.
    let pts = Self.line(10) + (0 ..< 9).map { Vec3(0.8 - Float($0) * 0.1, 0.05, 0) }
    let (brush, pool) = try drive(flat, pts)
    let p = try XCTUnwrap(pool)
    XCTAssertEqual(brush.initialQuadIndex, 9, "the reversal starts a new segment at quad 9")
    XCTAssertEqual(weldedRuns(p, "hairpin"), [9, 9])
    assertValid(p, "hairpin")
    for b in runStartBases(p) {
      XCTAssertEqual(p.colors[b].w, 0)
      XCTAssertEqual(p.colors[b + 1].w, 0)
    }
  }

  func testTightCurlForcesShrinkWithoutBreak() throws {
    let flat = try descriptor("Flat", backfaces: false)
    // Radius 0.08 is smaller than the half-width 0.1, so the inner edge would fold back.
    let pts = (0 ... 24).map { (i: Int) -> Vec3 in
      let a = Float(i) * .pi / 4
      return Vec3(0.08 * cos(a), 0.08 * sin(a), 0)
    }
    var maxShrink: Float = 0
    var sawBreak = false
    let (brush, pool) = try drive(flat, pts, sizePS: 0.2) { b in
      maxShrink = max(maxShrink, b.lastSizeShrink)
      sawBreak = sawBreak || b.initialQuadIndex != 0
    }
    XCTAssertGreaterThan(maxShrink, 0.05)
    XCTAssertFalse(sawBreak)
    XCTAssertEqual(brush.leadingQuadIndex, 24)
    let p = try XCTUnwrap(pool)
    XCTAssertEqual(weldedRuns(p, "curl"), [24])
    assertValid(p, "curl")
    // The shrunk quads are narrower than the nominal 0.2.
    let widths = (0 ..< 24).map { q -> Float in
      let b = Int(p.tris[6 * q])
      return simd_length(p.vertices[b] - p.vertices[b + 1])
    }
    XCTAssertLessThan(widths.min()!, 0.19)
  }

  func testLoneSolidStrokeIsDiscarded() throws {
    let flat = try descriptor("Flat", backfaces: false)
    // One quad only: GetNumUsedVerts drops a lone one-solid segment.
    let (brush, pool) = try drive(flat, Self.line(2))
    XCTAssertEqual(brush.leadingQuadIndex, 1)
    XCTAssertEqual(brush.numUsedVerts(), 0)
    XCTAssertTrue(brush.shouldDiscard())
    XCTAssertNil(pool)
    // A sub-interval move after the last quad is a leading edge attached to a 1-solid segment:
    // both are dropped.
    let (brush2, pool2) = try drive(flat, [Vec3(0, 0, 0), Vec3(0.1, 0, 0), Vec3(0.11, 0, 0)])
    XCTAssertEqual(brush2.leadingSegmentInitialQuadIndex, 0)
    XCTAssertNil(pool2)
    // Two quads plus a leading edge: the leading edge is kept.
    let (brush3, pool3) = try drive(flat, [Vec3(0, 0, 0), Vec3(0.1, 0, 0), Vec3(0.2, 0, 0), Vec3(0.21, 0, 0)])
    XCTAssertEqual(brush3.numUsedVerts(), 3 * 6)
    XCTAssertEqual(try XCTUnwrap(pool3).vertices.count, 4 + 2 * 2)
  }

  func testStrokeStopsAt1000QuadLimit() throws {
    let flat = try descriptor("Flat", backfaces: false)
    let (brush, pool) = try drive(flat, Self.line(1200))
    // IsOutOfVerts: leading >= kActiveStrokeQuads - 1.
    XCTAssertEqual(MasterBrush.kActiveStrokeQuads, 1000)
    XCTAssertEqual(brush.leadingQuadIndex, 999)
    XCTAssertTrue(brush.isOutOfVerts())
    let p = try XCTUnwrap(pool)
    XCTAssertEqual(weldedRuns(p, "limit"), [999])
    XCTAssertEqual(p.vertices.count, 2000)
  }

  // MARK: Double-sided and Unitized

  /// Back quads interleave with front quads (stride 12) and mirror them: same positions in
  /// order 0 2 1 3 5 4, negated normals, mirrored uvs, tangents with w negated.
  private func assertMirroredSolids(_ p: GeometryPool, _ context: String) {
    let map = [0, 2, 1, 3, 5, 4]
    XCTAssertEqual(p.vertices.count % 12, 0, context)
    XCTAssertEqual(p.tris, (0 ..< Int32(p.vertices.count)).map { $0 }, context)
    for f in stride(from: 0, to: p.vertices.count, by: 12) {
      for i in 0 ..< 6 {
        let front = f + map[i], back = f + 6 + i
        XCTAssertEqual(p.vertices[back], p.vertices[front], context)
        XCTAssertEqual(p.normals[back], -p.normals[front], context)
        XCTAssertEqual(p.texcoord0[back], p.texcoord0[front], context)
        XCTAssertEqual(p.tangents[back], Vec4(p.tangents[front].x, p.tangents[front].y, p.tangents[front].z,
                                             -p.tangents[front].w), context)
      }
    }
  }

  func testDoubleSidedStretchUVWithBackfaceHueShift() throws {
    let wet = try descriptor("WetPaint", backfaces: true)
    XCTAssertEqual(wet.backfaceHueShift, 0.25)
    let color = SIMD4<Float>(0.9, 0.2, 0.6, 1)
    let (_, pool) = try drive(wet, Self.line(20), color: color)
    let p = try XCTUnwrap(pool)
    XCTAssertEqual(p.vertices.count, 19 * 12)
    assertValid(p, "WetPaint")
    assertMirroredSolids(p, "WetPaint")
    // Back verts at leading positions (back 2, 4, 5) get the hue-shifted m_Color, which keeps
    // the stroke alpha; front leading verts keep the stroke color with pressured opacity.
    var hsl = HSLColor(color32: unityColor32(color))
    hsl.hueDegrees += 0.25
    let shifted = unityColor32(hsl.color)
    for f in stride(from: 0, to: p.vertices.count, by: 12) {
      XCTAssertEqual(p.colors[f + 1], unityColor32(color))
      for i in [2, 4, 5] { XCTAssertEqual(p.colors[f + 6 + i], shifted) }
    }
  }

  func testDoubleSidedDistanceUV() throws {
    for name in ["Flat", "WigglyGraphite"] {
      let desc = try descriptor(name, backfaces: true)
      let (_, pool) = try drive(desc, Self.line(20))
      let p = try XCTUnwrap(pool, name)
      XCTAssertEqual(p.vertices.count, 19 * 12, name)
      assertValid(p, name)
      assertMirroredSolids(p, name)
      // Quirk: the alpha fade mirrors front colors onto the back quad, so WigglyGraphite's
      // backface hue shift does not survive in DistanceUV output.
      let map = [0, 2, 1, 3, 5, 4]
      for f in stride(from: 0, to: p.vertices.count, by: 12) {
        for i in 0 ..< 6 { XCTAssertEqual(p.colors[f + 6 + i], p.colors[f + map[i]], name) }
      }
      XCTAssertEqual(p.colors[0].w, 0, name)
    }
  }

  func testUnitizedUVWeldReusesLeadingUVs() throws {
    let wire = try descriptor("Wireframe", backfaces: false)
    XCTAssertEqual(wire.geometryConfig, .quadStrip(.unitized))
    let (_, pool) = try drive(wire, Self.line(10))
    let p = try XCTUnwrap(pool)
    XCTAssertEqual(weldedRuns(p, "wire"), [9])
    assertValid(p, "wire")
    // Each quad is laid out (0,1) (1,1) (0,0) (0,0) (1,1) (1,0). The weld keeps only the first
    // quad's trailing pair; continuing quads share the previous leading pair (u = 1).
    XCTAssertEqual(p.texcoord0[0], Vec4(0, 0, 0, 0))  // BR <- old 2
    XCTAssertEqual(p.texcoord0[1], Vec4(0, 1, 0, 0))  // BL <- old 0
    for q in 0 ..< 9 {
      let b = Int(p.tris[6 * q])
      XCTAssertEqual(p.texcoord0[b + 2], Vec4(1, 0, 0, 0))  // FR <- old 5
      XCTAssertEqual(p.texcoord0[b + 3], Vec4(1, 1, 0, 0))  // FL <- old 1
    }
  }

  // MARK: Helpers' semantics

  func testHSLHueShift() {
    var red = HSLColor(color32: SIMD4(255, 0, 0, 255))
    XCTAssertEqual(red.hueDegrees, 0)
    red.hueDegrees += 120
    XCTAssertEqual(unityColor32(red.color), SIMD4(0, 255, 0, 255))
    red.hueDegrees += 250  // wraps past 360
    XCTAssertEqual(red.hueDegrees, 10, accuracy: 1e-4)
    var gray = HSLColor(color32: SIMD4(128, 128, 128, 7))
    gray.hueDegrees += 90
    XCTAssertEqual(unityColor32(gray.color), SIMD4(128, 128, 128, 7))
  }

  func testUnitySemanticsHelpers() {
    // Unity Vector3 == is approximate (squared distance < 1e-10).
    XCTAssertTrue(QuadStripBrush.unityVector3Equals(Vec3(1, 2, 3), Vec3(1, 2, 3.000005)))
    XCTAssertFalse(QuadStripBrush.unityVector3Equals(Vec3(1, 2, 3), Vec3(1, 2, 3.00002)))
    XCTAssertFalse(QuadStripBrush.unityVector3Equals(Vec3(.nan, 0, 0), Vec3(.nan, 0, 0)))
    // C# (byte) truncates.
    XCTAssertEqual(QuadStripBrush.csByte(254.99), 254)
    XCTAssertEqual(QuadStripBrush.csByte(0.5 * 255), 127)
    XCTAssertEqual(QuadStripBrush.csByte(.nan), 0)
  }
}
