// Copyright 2026 100visionapps. Portions derived from Tilt Brush, Copyright 2020 Google LLC.
// Licensed under the Apache License, Version 2.0. See LICENSE and NOTICE.
//
// Tests for the FlatGeometryBrush and TubeBrush ports (Sources/StrokeKit/Brushes), which port
// Assets/Scripts/Brushes/FlatGeometryBrush.cs and TubeBrush.cs.

import XCTest
import simd
import PlumeMath
import BrushKit
import TiltFormat
@testable import StrokeKit

// MARK: - Helpers (private so they cannot collide with other StrokeKit test files)

private enum FTFixtures {
  static let perfTest = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent()   // StrokeKitTests
    .deletingLastPathComponent()   // Tests
    .deletingLastPathComponent()   // PlumeCore
    .appendingPathComponent("Fixtures/TiltBrush/PerfTest")

  static func load(_ name: String) throws -> TiltDocument {
    try TiltDocument(contentsOf: perfTest.appendingPathComponent(name))
  }

  static let catalog: BrushCatalog = try! BrushCatalog.bundled()

  static let tubeFixtures = ["Wire.tilt", "Toon.tilt", "Disco.tilt", "NeonPulse.tilt", "NeonPulseMed.tilt",
                             "NeonPulseDense.tilt", "LightWire.tilt", "Chromatic.tilt"]
  static let flatFixtures = ["Electricity.tilt"]

  static func descriptor(_ name: String) -> BrushDescriptor { catalog.descriptor(named: name)! }

  /// Every catalog descriptor in the two families ported here.
  static var familyDescriptors: [BrushDescriptor] {
    catalog.brushes.filter {
      switch $0.geometryConfig {
      case .flat, .tube: return true
      default: return false
      }
    }
  }
}

private struct Driven {
  let brush: GeometryBrush
  /// Finalized geometry, or nil if the brush discarded the stroke.
  let geometry: GeometryPool?
}

/// Same sequence as StrokeGenerator.regenerate, but keeps the brush for inspection.
/// With `incremental`, geometry is regenerated after every control point (live drawing).
private func drive(_ stroke: StrokeRecord, _ desc: BrushDescriptor, incremental: Bool = false,
                   eachStep: ((GeometryBrush) -> Void)? = nil) -> Driven {
  let cp0 = stroke.controlPoints[0]
  let scale = stroke.brushScale
  let brush = BrushFactory.make(desc, xf: .TRS(cp0.position, cp0.orientation, scale), color: stroke.color,
                                sizePS: stroke.brushSize, seed: stroke.seed, mode: .loading)! as! GeometryBrush
  for cp in stroke.controlPoints {
    brush.updatePositionLS(.TRS(cp.position, cp.orientation, scale), pressure: cp.pressure)
    if incremental {
      brush.applyChangesToVisuals()
      eachStep?(brush)
    }
  }
  brush.applyChangesToVisuals()
  if brush.shouldDiscard() { return Driven(brush: brush, geometry: nil) }
  return Driven(brush: brush, geometry: brush.finalizeBatchedBrush())
}

private func isFinite(_ v: Vec3) -> Bool { v.x.isFinite && v.y.isFinite && v.z.isFinite }
private func isFinite(_ v: Vec4) -> Bool { v.x.isFinite && v.y.isFinite && v.z.isFinite && v.w.isFinite }

/// Structural checks that every generated mesh must pass.
private func validate(_ g: GeometryPool, _ layout: VertexLayout, _ context: String,
                      file: StaticString = #filePath, line: UInt = #line) {
  XCTAssertTrue(g.verifySizes(), "verifySizes \(context)", file: file, line: line)
  XCTAssertEqual(g.layout, layout, "layout \(context)", file: file, line: line)
  XCTAssertEqual(g.normals.count, g.vertices.count, context, file: file, line: line)
  XCTAssertEqual(g.colors.count, g.vertices.count, context, file: file, line: line)
  XCTAssertEqual(g.tangents.count, g.vertices.count, context, file: file, line: line)
  XCTAssertEqual(g.texcoord0.count, g.vertices.count, context, file: file, line: line)
  XCTAssertEqual(g.texcoord1.count, layout.texcoord1.size > 0 ? g.vertices.count : 0, context, file: file, line: line)
  let badPos = g.vertices.filter { !isFinite($0) }.count
  let badNrm = g.normals.filter { !isFinite($0) }.count
  let badTan = g.tangents.filter { !isFinite($0) }.count
  let badUv0 = g.texcoord0.filter { !isFinite($0) }.count
  let badUv1 = g.texcoord1.filter { !isFinite($0) }.count
  XCTAssertEqual(badPos + badNrm + badTan + badUv0 + badUv1, 0,
                 "non-finite pos \(badPos) nrm \(badNrm) tan \(badTan) uv0 \(badUv0) uv1 \(badUv1) \(context)",
                 file: file, line: line)
  let n = Int32(g.vertices.count)
  XCTAssertEqual(g.tris.filter { $0 < 0 || $0 >= n }.count, 0, "index out of range \(context)", file: file, line: line)
}

/// Maximal runs of knots with geometry (the strip segments).
private func segments(_ knots: [GeometryBrush.Knot]) -> [Range<Int>] {
  var out: [Range<Int>] = []
  var i = 1
  while i < knots.count {
    if knots[i].hasGeometry {
      let s = i
      while i < knots.count && knots[i].hasGeometry { i += 1 }
      out.append(s ..< i)
    } else {
      i += 1
    }
  }
  return out
}

/// Ring formula: per segment of n knots, (n + 1) circles plus two caps; 2 * points body
/// triangles per knot plus one triangle per cap vert.
private func expectedTubeCounts(_ tube: TubeBrush) -> (verts: Int, tris: Int) {
  var verts = 0, tris = 0
  for seg in segments(tube.knots) {
    verts += (seg.count + 1) * tube.vertsInClosedCircle + 2 * tube.vertsInCap
    tris += seg.count * 2 * tube.pointsInClosedCircle + 2 * tube.vertsInCap
  }
  return (verts, tris)
}

/// Short human-readable summary of how two meshes differ.
private func geometryDiff(_ a: GeometryPool, _ b: GeometryPool) -> String {
  if a.numVerts != b.numVerts || a.tris.count != b.tris.count {
    return "counts \(a.numVerts)/\(b.numVerts) verts, \(a.tris.count)/\(b.tris.count) idx"
  }
  func maxDiff3(_ x: [Vec3], _ y: [Vec3]) -> (Float, Int) {
    var m: Float = 0, at = -1
    for i in x.indices { let d = simd_length(x[i] - y[i]); if d > m || d.isNaN { m = d; at = i } }
    return (m, at)
  }
  func maxDiff4(_ x: [Vec4], _ y: [Vec4]) -> (Float, Int) {
    var m: Float = 0, at = -1
    for i in x.indices { let d = simd_length(x[i] - y[i]); if d > m || d.isNaN { m = d; at = i } }
    return (m, at)
  }
  let p = maxDiff3(a.vertices, b.vertices), n = maxDiff3(a.normals, b.normals)
  let t = maxDiff4(a.tangents, b.tangents), u0 = maxDiff4(a.texcoord0, b.texcoord0), u1 = maxDiff4(a.texcoord1, b.texcoord1)
  let triDiff = zip(a.tris, b.tris).filter { $0 != $1 }.count
  let colDiff = zip(a.colors, b.colors).filter { $0 != $1 }.count
  return "pos \(p) nrm \(n) tan \(t) uv0 \(u0) uv1 \(u1) tris \(triDiff) colors \(colDiff) of \(a.numVerts)"
}

// MARK: - Synthetic strokes

private enum Shape: String, CaseIterable {
  case straight, curved, sharpTurn, corner, pressureRamp
}

/// Pointer orientation: forward mostly +Z, strokes are drawn mostly in the XY plane.
private let kOri = Quat.angleAxis(degrees: 20, axis: Vec3(1, 0.3, 0))

private func makeStroke(_ points: [Vec3], pressures: [Float]? = nil, size: Float = 0.5, scale: Float = 1,
                        seed: Int32 = 1234, color: SIMD4<Float> = SIMD4(0.8, 0.4, 0.2, 1)) -> StrokeRecord {
  let cps = points.enumerated().map { i, p in
    ControlPoint(position: p, orientation: kOri, pressure: pressures?[i] ?? 1, timestampMs: UInt32(i * 11))
  }
  var s = StrokeRecord(brushIndex: 0, color: color, brushSize: size, controlPoints: cps)
  s.brushScale = scale
  s.seed = seed
  return s
}

private func points(_ shape: Shape) -> (pts: [Vec3], pressures: [Float]?) {
  switch shape {
  case .straight:
    return ((0 ..< 20).map { Vec3(Float($0) * 0.25, 1, 2) }, nil)
  case .curved:
    // Helix: radius 2, 7.5 degrees per point, slowly rising.
    return ((0 ..< 40).map { i -> Vec3 in
      let a = Float(i) * 7.5 * Mathf.deg2Rad
      return Vec3(2 * cos(a), 2 * sin(a), 2 + 0.02 * Float(i))
    }, nil)
  case .sharpTurn:
    // Out along +X, then (almost) straight back: forces a break in every brush.
    let out = (0 ..< 12).map { Vec3(Float($0) * 0.25, 1, 2) }
    let back = (1 ... 12).map { Vec3(Float(11 - $0) * 0.25, 1 + 0.02 * Float($0), 2) }
    return (out + back, nil)
  case .corner:
    let a = (0 ..< 10).map { Vec3(Float($0) * 0.25, 1, 2) }
    let b = (1 ... 10).map { Vec3(2.25, 1 + Float($0) * 0.25, 2) }
    return (a + b, nil)
  case .pressureRamp:
    let n = 30
    let pts = (0 ..< n).map { i -> Vec3 in Vec3(Float(i) * 0.2, 1 + 0.3 * sin(Float(i) * 0.4), 2) }
    let pr = (0 ..< n).map { Float($0) / Float(n - 1) }
    return (pts, pr)
  }
}

private func syntheticStroke(_ shape: Shape, scale: Float = 1) -> StrokeRecord {
  let (pts, pr) = points(shape)
  return makeStroke(pts.map { $0 * scale }, pressures: pr, scale: scale)
}

/// Descriptor variants exercising code paths no shipping prefab uses.
private func variant(_ base: String, _ name: String, _ edit: (inout BrushDescriptor) -> Void) -> BrushDescriptor {
  var d = FTFixtures.descriptor(base)
  d.name = name
  edit(&d)
  return d
}

private var syntheticVariants: [BrushDescriptor] {
  [
    variant("Wire", "Wire+Sin") { $0.geometry.params["m_ShapeModifier"] = .number(2) },
    variant("Wire", "Wire+NoRadiusZ") { $0.tubeStoreRadiusInTexcoord0Z = false },
    // Hard rings need 2 * points <= 12 (kUpperBoundVertsPerKnot), so 6 points.
    variant("Wire", "Wire+HardEdges") {
      $0.geometry.params["m_HardEdges"] = .number(1)
      $0.geometry.params["m_PointsInClosedCircle"] = .number(6)
    },
    variant("Spikes", "Spikes+DistanceUV") { $0.geometry.params["m_uvStyle"] = .number(0) },
    variant("Comet", "Comet+NoCaps") { $0.geometry.params["m_EndCaps"] = .number(0) },
    variant("TaperedMarker_Flat", "TaperedMarker+DoubleSided") { $0.renderBackfaces = true },
    variant("TaperedMarker_Flat", "TaperedMarker+DistanceUV+Offset") {
      $0.geometry.params["m_uvStyle"] = .number(0)
      $0.geometry.params["m_bOffsetInTexcoord1"] = .number(1)
    },
    variant("TaperedMarker_Flat", "TaperedMarker+BackInvisible") { $0.backIsInvisible = true },
    variant("Electricity", "Electricity+DoubleSided+DistanceUV") {
      $0.renderBackfaces = true
      $0.geometry.params["m_uvStyle"] = .number(0)
    },
  ]
}

// MARK: - Tests

final class FlatTubeTests: XCTestCase {
  func testRegistrationsAndClasses() {
    XCTAssertNotNil(FlatRegistration.maker)
    XCTAssertNotNil(TubeRegistration.maker)
    let all = FTFixtures.familyDescriptors
    XCTAssertEqual(all.count, 40, "13 flat + 27 tube descriptors, 22 of them experimental")
    for d in all {
      let b = BrushFactory.make(d, xf: .identity, color: SIMD4(1, 1, 1, 1), sizePS: 0.5, seed: 1, mode: .loading)
      switch d.geometryConfig {
      case .flat: XCTAssertTrue(b is FlatGeometryBrush, d.name)
      case .tube: XCTAssertTrue(b is TubeBrush, d.name)
      default: XCTFail(d.name)
      }
      XCTAssertEqual(b?.vertexLayout, (b as? GeometryBrush)?.geometry.layout, d.name)
    }
  }

  func testVertexLayouts() {
    let elec = FlatGeometryBrush.makeVertexLayout(offsetInTexcoord1: true)
    XCTAssertEqual(elec.texcoord0, TexcoordInfo(size: 2, semantic: .xyIsUv))
    XCTAssertEqual(elec.texcoord1, TexcoordInfo(size: 3, semantic: .vector))
    XCTAssertTrue(elec.useTangents && elec.useNormals && elec.useColors)
    XCTAssertEqual(FlatGeometryBrush.makeVertexLayout(offsetInTexcoord1: false).texcoord1.size, 0)
    let tube = TubeBrush.makeVertexLayout(radiusInZ: true)
    XCTAssertEqual(tube.texcoord0, TexcoordInfo(size: 3, semantic: .xyIsUvZIsDistance))
    XCTAssertEqual(tube.texcoord1.size, 0)
    XCTAssertTrue(tube.useTangents)
    XCTAssertEqual(TubeBrush.makeVertexLayout(radiusInZ: false).texcoord0, TexcoordInfo(size: 2, semantic: .xyIsUv))

    // Flat brushes in the catalog have renderBackfaces = false, so SetDoubleSided turns NS to 1.
    let flat = FlatGeometryBrush(desc: FTFixtures.descriptor("Electricity"), xf: .identity,
                                 color: SIMD4(1, 1, 1, 1), sizePS: 0.5, seed: 0, mode: .loading)
    XCTAssertEqual(flat.NS, 1)
    XCTAssertEqual(flat.upperBoundVertsPerKnot, 4)
    let tubeBrush = TubeBrush(desc: FTFixtures.descriptor("Petal"), xf: .identity,
                              color: SIMD4(1, 1, 1, 1), sizePS: 0.5, seed: 0, mode: .loading)
    XCTAssertEqual(tubeBrush.NS, 1)
    XCTAssertEqual(tubeBrush.upperBoundVertsPerKnot, 24)
    // Ring formulas: points + 1 (soft) or 2 * points (hard); caps have `points` verts.
    XCTAssertEqual(tubeBrush.vertsInClosedCircle, 2 * 5)
    XCTAssertEqual(tubeBrush.vertsInCap, 0)
    let wire = TubeBrush(desc: FTFixtures.descriptor("Wire"), xf: .identity,
                         color: SIMD4(1, 1, 1, 1), sizePS: 0.5, seed: 0, mode: .loading)
    XCTAssertEqual(wire.vertsInClosedCircle, 8 + 1)
    XCTAssertEqual(wire.vertsInCap, 8)
    XCTAssertEqual(wire.breakAngleMultiplier, 8)
  }

  /// Every stroke of every relevant fixture regenerates through the real load path, passes the
  /// structural checks, and matches the inspection helper.
  func testFixturesRegenerate() throws {
    for file in FTFixtures.tubeFixtures + FTFixtures.flatFixtures {
      let doc = try FTFixtures.load(file)
      var verts = 0, tris = 0, strokes = 0
      for (si, stroke) in doc.sketch.strokes.enumerated() {
        let guid = doc.brushGuid(for: stroke)
        guard let out = try StrokeGenerator.regenerate(stroke, brushGuid: guid, catalog: FTFixtures.catalog) else {
          continue
        }
        let desc = FTFixtures.catalog.descriptor(for: FTFixtures.catalog.resolveForLoad(guid!))!
        let ctx = "\(file) stroke \(si)"
        let driven = drive(stroke, desc)
        validate(out.geometry, driven.brush.vertexLayout, ctx)
        XCTAssertEqual(driven.geometry, out.geometry, ctx)
        XCTAssertTrue(driven.brush.knotInvariantsHold(), ctx)
        if let tube = driven.brush as? TubeBrush {
          let e = expectedTubeCounts(tube)
          XCTAssertEqual(out.geometry.numVerts, e.verts, ctx)
          XCTAssertEqual(out.geometry.numTris, e.tris, ctx)
        }
        verts += out.geometry.numVerts
        tris += out.geometry.numTris
        strokes += 1
      }
      XCTAssertGreaterThan(strokes, 0, file)
      XCTAssertGreaterThan(verts, 0, file)
      print("[FlatTubeTests] \(file): strokes \(strokes) verts \(verts) tris \(tris)")
    }
  }

  /// Regression goldens. SELF-GENERATED by this Swift port (not verified against Unity):
  /// they only catch unintended changes. Replace with Unity-dumped meshes when available.
  func testSummaryGoldens() throws {
    let goldens: [String: (strokes: Int, verts: Int, tris: Int)] = [
      "Wire.tilt": (67, 12228, 19520),
      "Toon.tilt": (67, 12125, 19536),
      "Electricity.tilt": (67, 2430, 2274),
    ]
    for (file, golden) in goldens.sorted(by: { $0.key < $1.key }) {
      let doc = try FTFixtures.load(file)
      var verts = 0, tris = 0, strokes = 0
      for stroke in doc.sketch.strokes {
        guard let out = try StrokeGenerator.regenerate(stroke, brushGuid: doc.brushGuid(for: stroke),
                                                       catalog: FTFixtures.catalog) else { continue }
        verts += out.geometry.numVerts
        tris += out.geometry.numTris
        strokes += 1
      }
      XCTAssertEqual(strokes, golden.strokes, file)
      XCTAssertEqual(verts, golden.verts, file)
      XCTAssertEqual(tris, golden.tris, file)
    }
  }

  func testDeterminism() throws {
    for file in ["Wire.tilt", "Electricity.tilt", "Chromatic.tilt"] {
      let doc = try FTFixtures.load(file)
      for stroke in doc.sketch.strokes {
        let a = try StrokeGenerator.regenerate(stroke, brushGuid: doc.brushGuid(for: stroke), catalog: FTFixtures.catalog)
        let b = try StrokeGenerator.regenerate(stroke, brushGuid: doc.brushGuid(for: stroke), catalog: FTFixtures.catalog)
        XCTAssertEqual(a?.geometry, b?.geometry, file)
      }
    }
    for desc in FTFixtures.familyDescriptors + syntheticVariants {
      for shape in Shape.allCases {
        let s = syntheticStroke(shape)
        XCTAssertEqual(drive(s, desc).geometry, drive(s, desc).geometry, "\(desc.name) \(shape)")
      }
    }
  }

  /// All 18 catalog descriptors plus variants, on straight, curved, sharp-turn, corner and
  /// pressure-ramp strokes, at two canvas scales.
  func testSyntheticStrokesAllBrushes() {
    for desc in FTFixtures.familyDescriptors + syntheticVariants {
      for shape in Shape.allCases {
        for scale: Float in [1, 0.3] {
          let ctx = "\(desc.name) \(shape) scale \(scale)"
          let d = drive(syntheticStroke(shape, scale: scale), desc)
          guard let g = d.geometry else { XCTFail("discarded \(ctx)"); continue }
          XCTAssertGreaterThan(g.numVerts, 0, ctx)
          validate(g, d.brush.vertexLayout, ctx)
          XCTAssertTrue(d.brush.knotInvariantsHold(), ctx)
          if let tube = d.brush as? TubeBrush {
            let e = expectedTubeCounts(tube)
            XCTAssertEqual(g.numVerts, e.verts, ctx)
            XCTAssertEqual(g.numTris, e.tris, ctx)
            // Colour rule: the stroke's Color32 everywhere, no pressure opacity. Tangent w = 1.
            let c = unityColor32(SIMD4(0.8, 0.4, 0.2, 1))
            XCTAssertTrue(g.colors.allSatisfy { $0 == c }, ctx)
            XCTAssertTrue(g.tangents.allSatisfy { $0.w == 1 }, ctx)
          }
          if shape == .sharpTurn {
            XCTAssertGreaterThanOrEqual(segments(d.brush.knots).count, 2, "no break: \(ctx)")
          }
          if shape == .straight {
            XCTAssertEqual(segments(d.brush.knots).count, 1, ctx)
          }
        }
      }
    }
  }

  /// Live drawing (regenerate after every control point) keeps the invariants at every step.
  /// Tube: the final mesh is identical to the one-shot load path.
  /// Flat: Tilt Brush itself is NOT incremental-consistent, and the port keeps that:
  ///  - tangents are only recomputed from iKnot0-1 while Stretch UVs rewrite the whole segment,
  ///    so earlier knots keep tangents computed from older UVs;
  ///  - non-M11 only: the second pass substitutes halfRightPrev only at the pass start; a break
  ///    knot met mid-loop contributes zero, so after a mid-stroke break the first front edge
  ///    differs between the load path and live drawing.
  /// Everything else (topology, colours, UVs, uv1, and positions without breaks) must match.
  func testIncrementalMatchesOneShot() {
    for desc in FTFixtures.familyDescriptors + syntheticVariants {
      for shape in Shape.allCases {
        let ctx = "\(desc.name) \(shape)"
        let s = syntheticStroke(shape)
        var steps = 0
        let inc = drive(s, desc, incremental: true) { b in
          steps += 1
          if !b.knotInvariantsHold() || !b.geometry.verifySizes() { XCTFail("step \(steps) \(ctx)") }
        }
        let once = drive(s, desc)
        let a = inc.geometry!, b = once.geometry!
        validate(a, inc.brush.vertexLayout, ctx)
        if inc.brush is TubeBrush {
          XCTAssertEqual(a, b, "\(ctx): \(a == b ? "" : geometryDiff(a, b))")
          continue
        }
        XCTAssertEqual(a.tris, b.tris, ctx)
        XCTAssertEqual(a.colors, b.colors, ctx)
        XCTAssertEqual(a.normals, b.normals, ctx)
        XCTAssertEqual(a.texcoord0, b.texcoord0, ctx)
        XCTAssertEqual(a.texcoord1, b.texcoord1, ctx)
        let hasMidStrokeBreak = segments(once.brush.knots).count > 1
        if desc.m11Compatibility || !hasMidStrokeBreak {
          XCTAssertEqual(a.vertices, b.vertices, ctx)
        }
        if desc.m11Compatibility {
          XCTAssertLessThan(zip(a.tangents, b.tangents).map { simd_length($0 - $1) }.max() ?? 0, 1e-5, ctx)
        }
      }
    }
  }

  func testTubeColorsRadiusAndCapsOnFixtures() throws {
    for file in ["Wire.tilt", "NeonPulse.tilt"] {
      let doc = try FTFixtures.load(file)
      for (si, stroke) in doc.sketch.strokes.enumerated() {
        let guid = doc.brushGuid(for: stroke)!
        let desc = FTFixtures.catalog.descriptor(for: FTFixtures.catalog.resolveForLoad(guid))!
        let d = drive(stroke, desc)
        guard let g = d.geometry, let tube = d.brush as? TubeBrush else { continue }
        let ctx = "\(file) \(si)"
        let c = unityColor32(stroke.color)
        XCTAssertTrue(g.colors.allSatisfy { $0 == c }, ctx)
        XCTAssertTrue(g.tangents.allSatisfy { $0.w == 1 }, ctx)
        // uv0.z is the ring radius; cap tips store 0.
        let capVerts = segments(tube.knots).count * 2 * tube.vertsInCap
        XCTAssertEqual(g.texcoord0.filter { $0.z == 0 }.count, capVerts, ctx)
        XCTAssertTrue(g.texcoord0.allSatisfy { $0.z >= 0 && $0.z <= stroke.brushSize * stroke.brushScale / 2 + 1e-6 }, ctx)
      }
    }
  }

  func testElectricityUv1IsOffset() throws {
    let doc = try FTFixtures.load("Electricity.tilt")
    var nonZero = 0, total = 0
    for (si, stroke) in doc.sketch.strokes.enumerated() {
      let guid = doc.brushGuid(for: stroke)!
      let desc = FTFixtures.catalog.descriptor(for: FTFixtures.catalog.resolveForLoad(guid))!
      XCTAssertTrue(desc.m11Compatibility)
      let d = drive(stroke, desc)
      guard let g = d.geometry else { continue }
      XCTAssertEqual(g.layout.texcoord1.size, 3)
      total += g.texcoord1.count
      nonZero += g.texcoord1.filter { simd_length($0) > 0 }.count
      // uv1 holds +-halfRight: right and left verts of each pair are exact opposites, and the
      // vertex positions straddle the knot by the same offset (M11 path).
      for k in d.brush.knots where k.hasGeometry {
        let fr = g.texcoord1[k.iVert + FlatGeometryBrush.FR], fl = g.texcoord1[k.iVert + FlatGeometryBrush.FL]
        XCTAssertEqual(fr, -fl, "stroke \(si)")
        let mid = (g.vertices[k.iVert + FlatGeometryBrush.FR] + g.vertices[k.iVert + FlatGeometryBrush.FL]) / 2
        XCTAssertLessThan(simd_distance(mid, k.point.position), 1e-4, "stroke \(si)")
        XCTAssertLessThan(simd_distance(g.vertices[k.iVert + FlatGeometryBrush.FR] - Vec3(fr.x, fr.y, fr.z),
                                        k.point.position), 1e-4, "stroke \(si)")
      }
    }
    XCTAssertGreaterThan(nonZero, total / 2)
  }

  func testFlatTrimShortStrokeAfterBreak() {
    // 8 points out, 3 kept points back (reversal -> break), then a final non-keeper so the last
    // knot has geometry. Non-M11 trims the 4-knot tail; M11 never trims.
    var pts = (0 ..< 8).map { Vec3(Float($0) * 0.25, 1, 2) }
    pts += (1 ... 3).map { Vec3(1.75 - Float($0) * 0.25, 1, 2) }
    pts.append(pts.last! - Vec3(0.06, 0, 0))
    let s = makeStroke(pts)

    let desc = FTFixtures.descriptor("TaperedMarker_Flat")
    let brush = BrushFactory.make(desc, xf: .TRS(pts[0], kOri, 1), color: s.color, sizePS: s.brushSize,
                                  seed: s.seed, mode: .loading) as! FlatGeometryBrush
    for cp in s.controlPoints { brush.updatePositionLS(.TRS(cp.position, cp.orientation, 1), pressure: cp.pressure) }
    brush.applyChangesToVisuals()
    XCTAssertEqual(brush.knots.count, 12)
    XCTAssertEqual(segments(brush.knots).map(\.count), [6, 4])
    XCTAssertFalse(brush.knots[7].hasGeometry)
    let before = brush.geometry.numVerts
    let g = brush.finalizeBatchedBrush()
    XCTAssertEqual(brush.knots.count, 8)
    XCTAssertEqual(g.numVerts, brush.knots[7].iVert)
    XCTAssertLessThan(g.numVerts, before)
    XCTAssertEqual(g.numVerts, 2 + 6 * 2)  // one strip of 6 knots: 4 verts + 2 per extra knot
    validate(g, brush.vertexLayout, "trimmed")
    XCTAssertTrue(brush.knotInvariantsHold())
    // Idempotent.
    XCTAssertEqual(brush.finalizeBatchedBrush(), g)

    // M11 (Electricity) keeps the tail.
    let m11 = drive(s, FTFixtures.descriptor("Electricity"))
    XCTAssertTrue(m11.brush.knots.count >= 12)
    XCTAssertTrue(segments(m11.brush.knots).count >= 2)
  }

  func testFlatDoubleSidedDuplicatesEveryVertex() {
    let desc = variant("TaperedMarker_Flat", "DS") { $0.renderBackfaces = true }
    let d = drive(syntheticStroke(.curved), desc)
    let g = d.geometry!
    XCTAssertEqual(d.brush.NS, 2)
    XCTAssertEqual(g.numVerts % 2, 0)
    for i in stride(from: 0, to: g.numVerts, by: 2) {
      XCTAssertEqual(g.vertices[i], g.vertices[i + 1])
      XCTAssertEqual(g.normals[i], -g.normals[i + 1])
      XCTAssertEqual(g.tangents[i].w, -g.tangents[i + 1].w)
    }
    for t in stride(from: 0, to: g.tris.count, by: 6) {
      XCTAssertEqual(g.tris[t] + 1, g.tris[t + 5])
      XCTAssertEqual(g.tris[t + 2] + 1, g.tris[t + 3])
    }
  }

  func testFlatStretchUVsSpanZeroToOnePerSegment() {
    let d = drive(syntheticStroke(.sharpTurn), FTFixtures.descriptor("TaperedMarker_Flat"))
    let g = d.geometry!
    for seg in segments(d.brush.knots) {
      let first = d.brush.knots[seg.lowerBound], last = d.brush.knots[seg.upperBound - 1]
      XCTAssertEqual(g.texcoord0[first.iVert + FlatGeometryBrush.BL].x, 0)
      XCTAssertEqual(g.texcoord0[last.iVert + FlatGeometryBrush.FL].x, 1, accuracy: 1e-5)
      XCTAssertEqual(g.texcoord0[last.iVert + FlatGeometryBrush.FR].y, 1)
    }
  }

  /// The silhouette modifiers rewrite each knot's shared back ring with the knot's own centre
  /// and curve, so on a straight stroke the last two rings of the segment coincide.
  func testShapeModifierRingOverwriteQuirk() {
    let descs = ["Comet", "Petal", "Lofted", "Spikes"].map(FTFixtures.descriptor)
      + [variant("Wire", "Wire+Sin") { $0.geometry.params["m_ShapeModifier"] = .number(2) }]
    for desc in descs {
      let d = drive(syntheticStroke(.straight), desc)
      let tube = d.brush as! TubeBrush
      let g = d.geometry!
      let segs = segments(tube.knots)
      XCTAssertEqual(segs.count, 1, desc.name)
      let lastKnot = tube.knots[segs[0].upperBound - 1]
      let ring = tube.vertsInClosedCircle
      for j in 0 ..< ring {
        XCTAssertLessThan(simd_distance(g.vertices[lastKnot.iVert + j], g.vertices[lastKnot.iVert + ring + j]), 1e-5,
                          "\(desc.name) ring vert \(j)")
      }
      // The first (back) ring of the segment is centred on knot 1's position, not knot 0's.
      let first = tube.knots[segs[0].lowerBound]
      let backRingStart = first.iVert + tube.vertsInCap
      var centroid = Vec3.zero
      for j in 0 ..< ring { centroid += g.vertices[backRingStart + j] }
      centroid /= Float(ring)
      XCTAssertLessThan(abs(centroid.x - first.smoothedPos.x), 1e-4, desc.name)
    }
  }

  func testShapeModifierProfiles() {
    // Spikes (Taper, scalar 1.1): radius shrinks to ~0 at the end of the stroke.
    let spikes = drive(syntheticStroke(.straight), FTFixtures.descriptor("Spikes"))
    let tube = spikes.brush as! TubeBrush
    let g = spikes.geometry!
    func ringRadius(_ k: GeometryBrush.Knot, _ offset: Int) -> Float {
      simd_distance(g.vertices[k.iVert + offset], k.smoothedPos)
    }
    let seg = segments(tube.knots)[0]
    let firstR = ringRadius(tube.knots[seg.lowerBound], tube.vertsInCap + tube.vertsInClosedCircle)
    let lastR = ringRadius(tube.knots[seg.upperBound - 1], tube.vertsInClosedCircle)
    XCTAssertGreaterThan(firstR, 0.2)
    XCTAssertLessThan(lastR, 1e-5)

    // Lofted profile: zero below 3 knots, in [0, 1] otherwise, symmetric-ish head and tail.
    let few = TubeBrush.LoftedProfile(brush: tube, firstKnotIndex: 1, lastKnotIndex: 2, totalLength: 1,
                                      lastLength: 0.1, knots: tube.knots)
    XCTAssertEqual(few.computeCurve(1, 1, 2, 0.5, 0), 0)
    let many = TubeBrush.LoftedProfile(brush: tube, firstKnotIndex: 1, lastKnotIndex: 16, totalLength: 1,
                                       lastLength: 0, knots: tube.knots)
    let curve = (1 ... 16).map { many.computeCurve($0, 1, 16, 0, 0) }
    XCTAssertTrue(curve.allSatisfy { $0 >= 0 && $0 <= 1 })
    XCTAssertEqual(curve.first!, 0)
    XCTAssertEqual(curve[7], 1)
    XCTAssertEqual(curve.last!, 0)
  }
}
