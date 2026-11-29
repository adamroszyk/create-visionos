// Copyright 2026 100visionapps. Portions derived from Tilt Brush, Copyright 2020 Google LLC.
// Licensed under the Apache License, Version 2.0. See LICENSE and NOTICE.
//
// Tests for ConvexHull3 (the MIConvexHull replacement), HullBrush and ConcaveHullBrush.
// There are no hull fixture sketches, so strokes are synthetic.

import XCTest
import simd
import PlumeMath
import BrushKit
import TiltFormat
@testable import StrokeKit

// MARK: - Helpers

private struct SplitMix64 {
  var state: UInt64
  mutating func next() -> UInt64 {
    state &+= 0x9E37_79B9_7F4A_7C15
    var z = state
    z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
    z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
    return z ^ (z >> 31)
  }
  /// Uniform in [0, 1).
  mutating func unit() -> Double { Double(next() >> 11) / Double(1 << 53) }
  mutating func range(_ lo: Double, _ hi: Double) -> Double { lo + (hi - lo) * unit() }
  /// Fisher-Yates with this generator (stdlib shuffle's algorithm is not guaranteed stable).
  mutating func shuffle<T>(_ a: inout [T]) {
    guard a.count > 1 else { return }
    for i in stride(from: a.count - 1, to: 0, by: -1) { a.swapAt(i, Int(next() % UInt64(i + 1))) }
  }
  mutating func onSphere() -> SIMD3<Double> {
    while true {
      let v = SIMD3(range(-1, 1), range(-1, 1), range(-1, 1))
      let l = simd_length(v)
      if l > 0.1 && l <= 1 { return v / l }
    }
  }
}

private typealias P3 = SIMD3<Double>

/// Sum of signed tetrahedron volumes; positive for outward (CCW-from-outside) winding.
private func signedVolume(_ p: (Int) -> P3, _ tris: [SIMD3<Int>]) -> Double {
  var v = 0.0
  for t in tris { v += simd_dot(p(t.x), simd_cross(p(t.y), p(t.z))) }
  return v / 6
}

/// Every directed edge appears once and its reverse appears once: a closed, consistently
/// oriented 2-manifold (over the given vertex ids).
private func isClosedManifold(_ tris: [SIMD3<Int>]) -> Bool {
  struct E: Hashable { var a: Int, b: Int }
  var edges: [E: Int] = [:]
  for t in tris {
    if t.x == t.y || t.y == t.z || t.z == t.x { return false }
    for (a, b) in [(t.x, t.y), (t.y, t.z), (t.z, t.x)] { edges[E(a: a, b: b), default: 0] += 1 }
  }
  for (e, n) in edges where n != 1 || edges[E(a: e.b, b: e.a)] != 1 { return false }
  return true
}

private func checkHull(_ hull: ConvexHull3, _ pts: [P3], tol: Double,
                       file: StaticString = #filePath, line: UInt = #line) {
  let tris = hull.faces.map(\.vertices)
  XCTAssertTrue(isClosedManifold(tris), "hull is not a closed manifold", file: file, line: line)
  XCTAssertGreaterThan(signedVolume({ pts[$0] }, tris), 0, "hull is not outward-oriented", file: file, line: line)

  // Points: exactly the vertices referenced by faces, in descending order.
  var used = Set<Int>()
  for t in tris { used.insert(t.x); used.insert(t.y); used.insert(t.z) }
  XCTAssertEqual(hull.points, used.sorted(by: >), file: file, line: line)

  // Euler: V - E + F = 2 with E = 3F / 2.
  XCTAssertEqual(hull.points.count - tris.count * 3 / 2 + tris.count, 2, file: file, line: line)

  var worst = -Double.infinity
  for f in hull.faces {
    XCTAssertEqual(simd_length(f.normal), 1, accuracy: 1e-9, file: file, line: line)
    let a = pts[f.vertices.x], b = pts[f.vertices.y], c = pts[f.vertices.z]
    let n = simd_normalize(simd_cross(b - a, c - a))
    XCTAssertGreaterThan(simd_dot(n, f.normal), 0.999, "winding disagrees with normal", file: file, line: line)
    let offset = simd_dot(f.normal, a)
    for p in pts where p.x.isFinite && p.y.isFinite && p.z.isFinite {
      worst = max(worst, simd_dot(f.normal, p) - offset)
    }
  }
  XCTAssertLessThanOrEqual(worst, tol + 1e-9, "a point lies outside the hull", file: file, line: line)
}

private func catalog() throws -> BrushCatalog { try BrushCatalog.bundled() }

private func descriptor(_ name: String, _ edit: (inout BrushDescriptor) -> Void = { _ in }) throws -> BrushDescriptor {
  guard var d = try catalog().descriptor(named: name) else {
    XCTFail("missing \(name)")
    throw StrokeGenerationError.noControlPoints
  }
  edit(&d)
  return d
}

private func makeStroke(_ positions: [Vec3], orientations: [Quat]? = nil, pressures: [Float]? = nil,
                        size: Float = 0.2, scale: Float = 1) -> StrokeRecord {
  let cps = positions.indices.map { i in
    ControlPoint(position: positions[i], orientation: orientations?[i] ?? .identity,
                 pressure: pressures?[i] ?? 1, timestampMs: UInt32(i * 11))
  }
  var r = StrokeRecord(brushIndex: 0, color: SIMD4(0.8, 0.4, 0.2, 1), brushSize: size, controlPoints: cps)
  r.brushScale = scale
  r.seed = 1234
  return r
}

private func lineStroke(n: Int = 40, length: Float = 2) -> StrokeRecord {
  makeStroke((0 ..< n).map { Vec3(Float($0) * length / Float(n - 1), 0.5, -1) })
}

/// Helix with a twisting pointer and a pressure ramp.
private func curvedStroke(n: Int = 60, scale: Float = 1) -> StrokeRecord {
  var pos: [Vec3] = [], ori: [Quat] = [], pr: [Float] = []
  for i in 0 ..< n {
    let t = Float(i) / Float(n - 1)
    pos.append(Vec3(cos(t * 6), sin(t * 6), t * 2) * 0.8)
    ori.append(Quat.angleAxis(degrees: t * 270, axis: Vec3(0.2, 1, 0.3)))
    pr.append(0.2 + 0.8 * t)
  }
  return makeStroke(pos, orientations: ori, pressures: pr, scale: scale)
}

/// Generates the stroke with a single-descriptor catalog (so edited descriptors work).
private func generate(_ desc: BrushDescriptor, _ stroke: StrokeRecord) throws -> GeometryPool? {
  try StrokeGenerator.regenerate(stroke, brushGuid: desc.guid, catalog: BrushCatalog(brushes: [desc]))?.geometry
}

/// Same as StrokeGenerator.regenerate, but returns the brush so knots can be inspected.
private func loadBrush(_ desc: BrushDescriptor, _ stroke: StrokeRecord) -> GeometryBrush {
  let cp0 = stroke.controlPoints[0]
  let s = stroke.brushScale
  let brush = BrushFactory.make(desc, xf: .TRS(cp0.position, cp0.orientation, s), color: stroke.color,
                                sizePS: stroke.brushSize, seed: stroke.seed, mode: .loading) as! GeometryBrush
  for cp in stroke.controlPoints {
    brush.updatePositionLS(.TRS(cp.position, cp.orientation, s), pressure: cp.pressure)
  }
  brush.applyChangesToVisuals()
  return brush
}

private func tris(_ g: GeometryPool, from t0: Int = 0, to t1: Int? = nil) -> [SIMD3<Int>] {
  let end: Int = t1 ?? g.numTris
  return (t0 ..< end).map { (t: Int) -> SIMD3<Int> in
    let a = Int(g.tris[3 * t]), b = Int(g.tris[3 * t + 1]), c = Int(g.tris[3 * t + 2])
    return SIMD3<Int>(a, b, c)
  }
}

/// Maps vertices to ids by exact position, so faceted meshes can be checked for closure.
private func welded(_ g: GeometryPool, _ ts: [SIMD3<Int>]) -> [SIMD3<Int>] {
  var ids: [Vec3: Int] = [:]
  let id = { (i: Int) -> Int in
    if let k = ids[g.vertices[i]] { return k }
    ids[g.vertices[i]] = ids.count
    return ids.count - 1
  }
  return ts.map { SIMD3(id($0.x), id($0.y), id($0.z)) }
}

private func volume(_ g: GeometryPool, _ ts: [SIMD3<Int>]) -> Double {
  signedVolume({ P3(g.vertices[$0]) }, ts)
}

private func checkPool(_ g: GeometryPool, file: StaticString = #filePath, line: UInt = #line) {
  XCTAssertTrue(g.verifySizes(), file: file, line: line)
  XCTAssertEqual(g.tris.count % 3, 0, file: file, line: line)
  for v in g.vertices { XCTAssertTrue(v.x.isFinite && v.y.isFinite && v.z.isFinite, "NaN position", file: file, line: line) }
  for n in g.normals {
    XCTAssertTrue(n.x.isFinite && n.y.isFinite && n.z.isFinite, "NaN normal", file: file, line: line)
    XCTAssertEqual(simd_length(n), 1, accuracy: 1e-3, file: file, line: line)
  }
  for i in g.tris { XCTAssertTrue(i >= 0 && Int(i) < g.numVerts, "index out of range", file: file, line: line) }
}

// MARK: - ConvexHull3

final class ConvexHull3Tests: XCTestCase {
  func testTetrahedron() throws {
    let pts: [P3] = [P3(0, 0, 0), P3(1, 0, 0), P3(0, 1, 0), P3(0, 0, 1)]
    let hull = try XCTUnwrap(ConvexHull3.compute(pts, tolerance: 1e-9))
    XCTAssertEqual(hull.faces.count, 4)
    XCTAssertEqual(hull.points, [3, 2, 1, 0])
    XCTAssertEqual(signedVolume({ pts[$0] }, hull.faces.map(\.vertices)), 1.0 / 6, accuracy: 1e-12)
    checkHull(hull, pts, tol: 1e-9)
  }

  func testCubeWithInteriorPoints() throws {
    var pts: [P3] = []
    for x in [-1.0, 1] { for y in [-1.0, 1] { for z in [-1.0, 1] { pts.append(P3(x, y, z)) } } }
    var rng = SplitMix64(state: 1)
    for _ in 0 ..< 200 { pts.append(P3(rng.range(-0.99, 0.99), rng.range(-0.99, 0.99), rng.range(-0.99, 0.99))) }
    let hull = try XCTUnwrap(ConvexHull3.compute(pts, tolerance: 1e-9))
    XCTAssertEqual(hull.faces.count, 12)
    XCTAssertEqual(hull.points, Array((0 ..< 8).reversed()))
    XCTAssertEqual(signedVolume({ pts[$0] }, hull.faces.map(\.vertices)), 8, accuracy: 1e-9)
    checkHull(hull, pts, tol: 1e-9)
  }

  func testDuplicatesAreAbsorbed() throws {
    var corners: [P3] = []
    for x in [0.0, 2] { for y in [0.0, 3] { for z in [0.0, 1] { corners.append(P3(x, y, z)) } } }
    var pts = corners + corners + corners
    var rng = SplitMix64(state: 7)
    rng.shuffle(&pts)
    let hull = try XCTUnwrap(ConvexHull3.compute(pts, tolerance: 1e-9))
    XCTAssertEqual(hull.faces.count, 12)
    XCTAssertEqual(hull.points.count, 8)
    XCTAssertEqual(signedVolume({ pts[$0] }, hull.faces.map(\.vertices)), 6, accuracy: 1e-9)
    checkHull(hull, pts, tol: 1e-9)
  }

  func testRandomClouds() throws {
    for seed: UInt64 in [1, 2, 3, 42, 1234] {
      var rng = SplitMix64(state: seed)
      // Uniform in a box, and Gaussian-ish (sum of uniforms) in an anisotropic blob.
      var box: [P3] = (0 ..< 1000).map { _ in P3(rng.range(-3, 5), rng.range(-1, 1), rng.range(10, 11)) }
      box += (0 ..< 1000).map { _ in
        P3(rng.unit() + rng.unit() + rng.unit(), (rng.unit() + rng.unit()) * 0.1, rng.unit() * 0.01) * 4
      }
      let hull = try XCTUnwrap(ConvexHull3.compute(box, tolerance: 1e-7))
      checkHull(hull, box, tol: 1e-7)
    }
  }

  func testPointsOnSphereAreAllHullVertices() throws {
    var rng = SplitMix64(state: 99)
    let pts = (0 ..< 500).map { _ in rng.onSphere() * 3 + P3(1, 2, 3) }
    let hull = try XCTUnwrap(ConvexHull3.compute(pts, tolerance: 1e-9))
    XCTAssertEqual(hull.points.count, 500)
    XCTAssertEqual(hull.faces.count, 2 * 500 - 4)
    checkHull(hull, pts, tol: 1e-9)
  }

  func testLatticeIsRobust() throws {
    // Massively coplanar and collinear input.
    var pts: [P3] = []
    for x in 0 ..< 10 { for y in 0 ..< 10 { for z in 0 ..< 10 { pts.append(P3(Double(x), Double(y), Double(z))) } } }
    var rng = SplitMix64(state: 5)
    rng.shuffle(&pts)
    let hull = try XCTUnwrap(ConvexHull3.compute(pts, tolerance: 0))
    XCTAssertEqual(signedVolume({ pts[$0] }, hull.faces.map(\.vertices)), 729, accuracy: 1e-6)
    checkHull(hull, pts, tol: 1e-12)

    // Cube whose faces are covered with grid points (coplanar facets).
    var grid: [P3] = []
    for i in 0 ... 6 { for j in 0 ... 6 {
      let u = Double(i) / 3 - 1, v = Double(j) / 3 - 1
      grid += [P3(-1, u, v), P3(1, u, v), P3(u, -1, v), P3(u, 1, v), P3(u, v, -1), P3(u, v, 1)]
    } }
    let h2 = try XCTUnwrap(ConvexHull3.compute(grid, tolerance: 1e-9))
    XCTAssertEqual(signedVolume({ grid[$0] }, h2.faces.map(\.vertices)), 8, accuracy: 1e-9)
    checkHull(h2, grid, tol: 1e-9)
  }

  func testThinSlabAboveTolerance() throws {
    var rng = SplitMix64(state: 11)
    let pts = (0 ..< 300).map { _ in P3(rng.range(-1, 1), rng.range(-1, 1), rng.range(0, 1e-6)) }
    let hull = try XCTUnwrap(ConvexHull3.compute(pts, tolerance: 1e-9))
    checkHull(hull, pts, tol: 1e-9)
  }

  func testDegenerateInputsReturnNil() {
    var rng = SplitMix64(state: 3)
    XCTAssertNil(ConvexHull3.compute([P3](), tolerance: 1e-9))
    XCTAssertNil(ConvexHull3.compute([P3(0, 0, 0), P3(1, 0, 0), P3(0, 1, 0)], tolerance: 1e-9))
    // Coincident.
    XCTAssertNil(ConvexHull3.compute(Array(repeating: P3(1, 2, 3), count: 50), tolerance: 1e-9))
    // Collinear.
    XCTAssertNil(ConvexHull3.compute((0 ..< 50).map { _ in P3(1, 2, 3) * rng.unit() }, tolerance: 1e-9))
    // Coplanar, plane not axis-aligned.
    let coplanar = (0 ..< 200).map { _ -> P3 in
      let x = rng.range(-1, 1), y = rng.range(-1, 1)
      return P3(x, y, 0.3 * x - 0.2 * y + 4)
    }
    XCTAssertNil(ConvexHull3.compute(coplanar, tolerance: 1e-9))
    // Coplanar within the tolerance.
    let fuzzy = (0 ..< 200).map { _ in P3(rng.range(-1, 1), rng.range(-1, 1), rng.range(0, 1e-6)) }
    XCTAssertNil(ConvexHull3.compute(fuzzy, tolerance: 1e-5))
    // Four coplanar points.
    XCTAssertNil(ConvexHull3.compute([P3(0, 0, 0), P3(1, 0, 0), P3(0, 1, 0), P3(1, 1, 0)], tolerance: 1e-9))
    // Only non-finite garbage beyond a flat set.
    XCTAssertNil(ConvexHull3.compute([P3(0, 0, 0), P3(1, 0, 0), P3(0, 1, 0), P3(.nan, 0, 5)], tolerance: 1e-9))
  }

  func testNonFinitePointsAreIgnored() throws {
    var pts: [P3] = [P3(0, 0, 0), P3(1, 0, 0), P3(0, 1, 0), P3(0, 0, 1)]
    pts.insert(P3(.nan, 1, 1), at: 2)
    pts.append(P3(.infinity, 0, 0))
    let hull = try XCTUnwrap(ConvexHull3.compute(pts, tolerance: 1e-9))
    XCTAssertEqual(hull.faces.count, 4)
    XCTAssertFalse(hull.points.contains(2))
    XCTAssertFalse(hull.points.contains(5))
  }

  func testDeterministic() throws {
    var rng = SplitMix64(state: 77)
    let pts = (0 ..< 3000).map { _ in rng.onSphere() * rng.unit().squareRoot() }
    let a = try XCTUnwrap(ConvexHull3.compute(pts, tolerance: 1e-9))
    let b = try XCTUnwrap(ConvexHull3.compute(pts, tolerance: 1e-9))
    XCTAssertEqual(a.faces, b.faces)
    XCTAssertEqual(a.points, b.points)
  }

  func testLargeCloud() throws {
    var rng = SplitMix64(state: 2024)
    let pts = (0 ..< 50_000).map { _ in rng.onSphere() * rng.unit() }
    let t0 = Date()
    let hull = try XCTUnwrap(ConvexHull3.compute(pts, tolerance: 1e-9))
    let dt = Date().timeIntervalSince(t0)
    XCTAssertTrue(isClosedManifold(hull.faces.map(\.vertices)))
    XCTAssertGreaterThan(signedVolume({ pts[$0] }, hull.faces.map(\.vertices)), 0)
    print("ConvexHull3: 50k points -> \(hull.points.count) hull points in \(String(format: "%.3f", dt)) s")
  }
}

// MARK: - HullBrush

final class HullBrushTests: XCTestCase {
  func testRegistration() throws {
    let d = try descriptor("MatteHull")
    XCTAssertNotNil(BrushFactory.maker(for: d.geometryConfig))
    let brush = BrushFactory.make(d, xf: .identity, color: SIMD4(1, 1, 1, 1), sizePS: 0.1, seed: 0, mode: .loading)
    let hull = try XCTUnwrap(brush as? HullBrush)
    XCTAssertTrue(hull.faceted)
    XCTAssertTrue(hull.trackInterior)
    XCTAssertEqual(hull.knotConversion, .directedSphere)
    XCTAssertEqual(hull.simplifyMode, .disabled)
    XCTAssertEqual(hull.vertexLayout.texcoord0, TexcoordInfo(size: 3, semantic: .xyIsUvZIsDistance))
    XCTAssertFalse(hull.vertexLayout.useTangents)
  }

  private func checkFacetedHull(_ g: GeometryPool, size: Float, ns: Int = 1,
                                file: StaticString = #filePath, line: UInt = #line) {
    checkPool(g, file: file, line: line)
    XCTAssertGreaterThan(g.numTris, 0, file: file, line: line)
    XCTAssertEqual(g.numVerts, 3 * g.numTris, "faceted: 3 vertices per triangle", file: file, line: line)
    for uv in g.texcoord0 { XCTAssertEqual(uv, Vec4(0, 0, size, 0), file: file, line: line) }
    let ts = tris(g)
    if ns == 1 {
      XCTAssertTrue(isClosedManifold(welded(g, ts)), "not closed", file: file, line: line)
      XCTAssertGreaterThan(volume(g, ts), 0, "not outward", file: file, line: line)
      // Face normals agree with the winding.
      for t in ts {
        let n = simd_normalize(simd_cross(g.vertices[t.y] - g.vertices[t.x], g.vertices[t.z] - g.vertices[t.x]))
        XCTAssertGreaterThan(simd_dot(n, g.normals[t.x]), 0.99, file: file, line: line)
      }
    }
  }

  func testLine() throws {
    let stroke = lineStroke()
    for name in ["MatteHull", "ShinyHull", "UnlitHull", "DiamondHull"] {
      let g = try XCTUnwrap(generate(try descriptor(name), stroke), name)
      checkFacetedHull(g, size: stroke.brushSize)
      XCTAssertEqual(g.colors.first, unityColor32(stroke.color))
      // The hull is bounded by the path inflated by the brush radius.
      let b = try XCTUnwrap(g.bounds)
      XCTAssertGreaterThanOrEqual(b.min.x, -0.11)
      XCTAssertLessThanOrEqual(b.max.x, 2.11)
      XCTAssertLessThanOrEqual(b.max.y - b.min.y, 0.2 + 1e-4)
    }
  }

  func testCurvedPathScaledAndDeterministic() throws {
    let d = try descriptor("MatteHull")
    let stroke = curvedStroke(scale: 2.5)
    let a = try XCTUnwrap(generate(d, stroke))
    let b = try XCTUnwrap(generate(d, stroke))
    checkFacetedHull(a, size: stroke.brushSize)
    XCTAssertEqual(a, b)
  }

  func testTwoPointStroke() throws {
    let g = try XCTUnwrap(generate(try descriptor("MatteHull"), makeStroke([Vec3(0, 0, 0), Vec3(0.3, 0.1, 0)])))
    checkFacetedHull(g, size: 0.2)
  }

  func testSinglePointIsDiscarded() throws {
    let d = try descriptor("MatteHull")
    XCTAssertNil(try generate(d, makeStroke(Array(repeating: Vec3(1, 2, 3), count: 5))))
    XCTAssertNil(try generate(d, makeStroke([Vec3(1, 2, 3)])))
    // A move shorter than the spawn interval (0.02 units) keeps no knot, but the live last
    // knot is still hulled (as in Tilt Brush), so a tiny stroke is not discarded.
    let tiny = try XCTUnwrap(generate(d, makeStroke([Vec3(1, 2, 3), Vec3(1.001, 2, 3)])))
    checkFacetedHull(tiny, size: 0.2)
  }

  func testSmooth() throws {
    let d = try descriptor("MatteHull") { $0.geometry.params["m_Faceted"] = .number(0) }
    let stroke = curvedStroke()
    let g = try XCTUnwrap(generate(d, stroke))
    checkPool(g)
    let ts = tris(g)
    XCTAssertEqual(Set(g.vertices).count, g.numVerts, "smooth: shared vertices")
    XCTAssertTrue(isClosedManifold(ts))
    XCTAssertGreaterThan(volume(g, ts), 0)
    XCTAssertEqual(g.numVerts - ts.count * 3 / 2 + ts.count, 2)
    // Angle-weighted normals of a convex hull point outward.
    let c = g.vertices.reduce(Vec3.zero, +) / Float(g.numVerts)
    for (v, n) in zip(g.vertices, g.normals) { XCTAssertGreaterThan(simd_dot(n, v - c), 0) }
    // Same hull surface as the faceted version.
    let f = try XCTUnwrap(generate(try descriptor("MatteHull"), stroke))
    XCTAssertEqual(volume(g, ts), volume(f, tris(f)), accuracy: 1e-5)
  }

  func testOtherKnotConversions() throws {
    let tetra = try descriptor("MatteHull") { $0.geometry.params["m_KnotConversion"] = .number(1) }
    checkFacetedHull(try XCTUnwrap(generate(tetra, lineStroke())), size: 0.2)
    let point = try descriptor("MatteHull") { $0.geometry.params["m_KnotConversion"] = .number(0) }
    checkFacetedHull(try XCTUnwrap(generate(point, curvedStroke())), size: 0.2)
    // Points on a straight line are collinear: no hull, no geometry.
    XCTAssertNil(try generate(point, lineStroke()))
  }

  func testDoubleSided() throws {
    let d = try descriptor("MatteHull") { $0.renderBackfaces = true }
    let g = try XCTUnwrap(generate(d, curvedStroke()))
    checkFacetedHull(g, size: 0.2, ns: 2)
    let ts = tris(g)
    XCTAssertEqual(g.numVerts, 3 * ts.count)
    for i in stride(from: 0, to: ts.count, by: 2) {
      let f = ts[i], b = ts[i + 1]
      XCTAssertEqual(b, SIMD3(f.x + 1, f.z + 1, f.y + 1))
      XCTAssertEqual(g.normals[b.x], -g.normals[f.x])
    }
    let front = stride(from: 0, to: ts.count, by: 2).map { ts[$0] }
    XCTAssertTrue(isClosedManifold(welded(g, front)))
    XCTAssertGreaterThan(volume(g, front), 0)
  }

  func testSimplifyAtEnd() throws {
    let d = try descriptor("MatteHull") { $0.geometry.params["m_SimplifyMode"] = .number(1) }
    let stroke = curvedStroke()
    let a = try XCTUnwrap(generate(d, stroke))
    XCTAssertEqual(a, try generate(d, stroke))
    checkFacetedHull(a, size: 0.2)
    let full = try XCTUnwrap(generate(try descriptor("MatteHull"), stroke))
    XCTAssertLessThanOrEqual(a.numVerts, full.numVerts)
  }

  /// Live drawing (interior tracking prunes inputs on every pass) and reload must give the
  /// same hull surface.
  func testInteractiveMatchesReload() throws {
    let d = try descriptor("MatteHull")
    let stroke = curvedStroke(n: 80)
    let cp0 = stroke.controlPoints[0]
    let brush = HullBrush(desc: d, xf: .TRS(cp0.position, cp0.orientation, 1), color: stroke.color,
                          sizePS: stroke.brushSize, seed: 0, mode: .interactive)
    var passes = 0
    for cp in stroke.controlPoints {
      brush.updatePositionLS(.TRS(cp.position, cp.orientation, 1), pressure: cp.pressure)
      brush.applyChangesToVisuals()
      passes += 1
    }
    XCTAssertTrue(brush.allVertices.contains { $0.definitelyInterior }, "interior tracking never kicked in")
    let live = brush.finalizeBatchedBrush()
    let loaded = try XCTUnwrap(generate(d, stroke))
    checkFacetedHull(live, size: stroke.brushSize)
    XCTAssertEqual(volume(live, tris(live)), volume(loaded, tris(loaded)), accuracy: 1e-5)
    XCTAssertEqual(passes, stroke.controlPoints.count)
  }

  func testShouldCurrentLineEndLimits() throws {
    let brush = try XCTUnwrap(loadBrush(try descriptor("MatteHull"), curvedStroke()) as? HullBrush)
    XCTAssertFalse(brush.shouldCurrentLineEnd())
    brush.limits = HullBrush.Limits(maxKnots: 10, maxVertInputs: 2500)
    XCTAssertTrue(brush.shouldCurrentLineEnd())
  }
}

// MARK: - ConcaveHullBrush

final class ConcaveHullBrushTests: XCTestCase {
  /// Each knot's slice is its own closed convex piece.
  private func checkKnots(_ brush: GeometryBrush, faceted: Bool,
                          file: StaticString = #filePath, line: UInt = #line) -> Int {
    let g = brush.geometry
    checkPool(g, file: file, line: line)
    var pieces = 0
    for (i, k) in brush.knots.enumerated() {
      if i > 0 {
        let p = brush.knots[i - 1]
        XCTAssertEqual(k.iVert, p.iVert + p.nVert, file: file, line: line)
        XCTAssertEqual(k.iTri, p.iTri + p.nTri, file: file, line: line)
      }
      guard k.nTri > 0 else { continue }
      pieces += 1
      let ts = tris(g, from: k.iTri, to: k.iTri + k.nTri)
      for t in ts {
        for v in [t.x, t.y, t.z] { XCTAssertTrue(v >= k.iVert && v < k.iVert + k.nVert, file: file, line: line) }
      }
      if faceted {
        XCTAssertEqual(k.nVert, 3 * k.nTri, file: file, line: line)
        XCTAssertTrue(isClosedManifold(welded(g, ts)), "knot \(i) not closed", file: file, line: line)
        XCTAssertGreaterThan(volume(g, ts), 0, file: file, line: line)
      } else {
        // Both windings: the front half is closed and outward, the total volume cancels.
        let front = stride(from: 0, to: ts.count, by: 2).map { ts[$0] }
        XCTAssertTrue(isClosedManifold(front), "knot \(i) not closed", file: file, line: line)
        XCTAssertGreaterThan(volume(g, front), 0, file: file, line: line)
        XCTAssertEqual(volume(g, ts), 0, accuracy: 1e-6, file: file, line: line)
      }
    }
    let last = brush.knots[brush.knots.count - 1]
    XCTAssertEqual(g.numVerts, last.iVert + last.nVert, file: file, line: line)
    return pieces
  }

  func testRegistrationAndQuillPen() throws {
    let d = try descriptor("ConcaveHull")
    let brush = loadBrush(d, curvedStroke())
    let concave = try XCTUnwrap(brush as? ConcaveHullBrush)
    XCTAssertEqual(concave.knotConversion, .quillPen)
    XCTAssertEqual(concave.knotsInHull, 5)
    XCTAssertTrue(concave.faceted)
    XCTAssertEqual(concave.vertexLayout.texcoord0.size, 0)
    XCTAssertGreaterThan(checkKnots(brush, faceted: true), 50)
    // Matches the StrokeGenerator path and is deterministic.
    XCTAssertEqual(try generate(d, curvedStroke()), brush.geometry)
    XCTAssertEqual(try generate(d, curvedStroke()), try generate(d, curvedStroke()))
  }

  func testSmooth() throws {
    let d = try descriptor("ConcaveHull") { $0.geometry.params["m_Faceted"] = .number(0) }
    let brush = loadBrush(d, curvedStroke())
    XCTAssertGreaterThan(checkKnots(brush, faceted: false), 50)
  }

  func testSolidConversions() throws {
    for conversion in 2 ... 4 {
      let d = try descriptor("ConcaveHull") { $0.geometry.params["m_KnotConversion"] = .number(Double(conversion)) }
      for stroke in [lineStroke(), curvedStroke(scale: 0.5)] {
        let brush = loadBrush(d, stroke)
        XCTAssertGreaterThan(checkKnots(brush, faceted: true), 30, "conversion \(conversion)")
      }
    }
  }

  func testDegenerateStrokes() throws {
    let d = try descriptor("ConcaveHull")
    // QuillPen segments with a constant orientation along a straight line are coplanar.
    XCTAssertNil(try generate(d, lineStroke()))
    XCTAssertNil(try generate(d, makeStroke(Array(repeating: Vec3(1, 2, 3), count: 5))))
    let rapidograph = try descriptor("ConcaveHull") { $0.geometry.params["m_KnotConversion"] = .number(0) }
    XCTAssertNil(try generate(rapidograph, lineStroke()))
    // Rapidograph on a helix: windows of 5 points are 3D.
    XCTAssertGreaterThan(checkKnots(loadBrush(rapidograph, curvedStroke()), faceted: true), 40)
  }
}
