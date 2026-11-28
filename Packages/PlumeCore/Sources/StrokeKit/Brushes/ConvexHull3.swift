// Copyright 2026 100visionapps. Portions derived from Tilt Brush, Copyright 2020 Google LLC.
// Licensed under the Apache License, Version 2.0. See LICENSE and NOTICE.
//
// 3D convex hull (Quickhull, Barber/Dobkin/Huhdanpaa 1996), written for Plume as the
// replacement of MIConvexHull (Copyright (c) 2010 David Sehnal, Matthew Campbell, MIT
// License), which Tilt Brush ships as a prebuilt DLL (ThirdParty/MIConvexHull, built from
// 62aa861). No MIConvexHull code is ported; the conventions HullBrush depends on are
// reproduced on purpose:
//
// - Faces are triangles (MIConvexHull never merges coplanar facets).
// - Face winding: cross(p1 - p0, p2 - p0) points along the outward normal. MIConvexHull
//   swaps vertices 0 and n-1 of faces whose normal it flipped, which gives this order. In
//   Unity's left-handed space this is clockwise seen from outside, i.e. front-facing.
// - A point is "beyond" a face if its signed distance is >= the tolerance (MIConvexHull's
//   IsBeyond). Points closer to the hull surface are absorbed and are not hull vertices.
// - `points` lists the input indices referenced by faces in descending index order, the
//   order MIConvexHull's GetHullVertices fills ConvexHull.Points in.
// - Inputs with no 3D extent beyond the tolerance (fewer than 4 points, all coincident,
//   collinear or coplanar) return nil, where MIConvexHull throws (HullBrush catches that
//   and draws nothing).
//
// Differences that remain (VERIFY against golden meshes): face order, and the
// triangulation of coplanar regions; MIConvexHull may also emit a flat tetrahedron for
// input that is coplanar only up to rounding. The hull surface is the same.

import simd

public struct ConvexHull3: Sendable {
  public typealias Point = SIMD3<Double>

  public struct Face: Sendable, Equatable {
    /// Input indices; cross(p[v.y] - p[v.x], p[v.z] - p[v.x]) points along `normal`.
    public var vertices: SIMD3<Int>
    /// Unit outward normal.
    public var normal: Point
  }

  public let faces: [Face]
  /// Input indices of the hull vertices, descending.
  public let points: [Int]

  /// Computes the hull of `input` or returns nil if it is degenerate (see the file header).
  /// `tolerance` is an absolute plane distance; it is raised to a few ulps of the input's
  /// magnitude so a zero tolerance stays robust. Non-finite points are ignored.
  public static func compute(_ input: [Point], tolerance: Double) -> ConvexHull3? {
    var b = Builder(input, tolerance: tolerance)
    return b.run()
  }

  public static func compute(_ input: [SIMD3<Float>], tolerance: Double) -> ConvexHull3? {
    compute(input.map { Point(Double($0.x), Double($0.y), Double($0.z)) }, tolerance: tolerance)
  }
}

// MARK: - Implementation

private struct HullFace {
  var v: SIMD3<Int>
  /// n[k] is the face across the directed edge v[k] -> v[(k + 1) % 3].
  var n: SIMD3<Int>
  var normal: ConvexHull3.Point
  var offset: Double
  var outside: [Int] = []
  var alive = true

  @inline(__always) func distance(_ p: ConvexHull3.Point) -> Double { simd_dot(normal, p) - offset }

  /// Index k of the directed edge a -> b, or -1.
  @inline(__always) func edgeIndex(_ a: Int, _ b: Int) -> Int {
    for k in 0 ..< 3 where v[k] == a && v[(k + 1) % 3] == b { return k }
    return -1
  }
}

private struct Builder {
  typealias Point = ConvexHull3.Point

  let pts: [Point]
  var tol: Double
  var faces: [HullFace] = []
  /// visibleStamp[f] == iteration: face f is visible from the current eye point.
  var visibleStamp: [Int] = []
  var vertexStamp: [Int]

  init(_ input: [Point], tolerance: Double) {
    pts = input
    var maxAbs = Point.zero
    for p in input where Self.isFinite(p) { maxAbs = simd_max(maxAbs, simd_abs(p)) }
    // Same automatic floor as John Lloyd's QuickHull3D.
    let floor = 3 * Double.ulpOfOne * (maxAbs.x + maxAbs.y + maxAbs.z)
    tol = max(tolerance.isFinite ? tolerance : 0, floor)
    vertexStamp = Array(repeating: -1, count: input.count)
  }

  static func isFinite(_ p: Point) -> Bool { p.x.isFinite && p.y.isFinite && p.z.isFinite }

  /// Plane through a, b, c with normal along cross(b - a, c - a); nil if degenerate.
  func plane(_ a: Int, _ b: Int, _ c: Int) -> (normal: Point, offset: Double)? {
    let n = simd_cross(pts[b] - pts[a], pts[c] - pts[a])
    let len = simd_length(n)
    guard len > 0, len.isFinite else { return nil }
    let nn = n / len
    return (nn, simd_dot(nn, pts[a]))
  }

  mutating func addFace(_ v: SIMD3<Int>, _ n: SIMD3<Int>, _ pl: (normal: Point, offset: Double)) -> Int {
    faces.append(HullFace(v: v, n: n, normal: pl.normal, offset: pl.offset))
    visibleStamp.append(-1)
    return faces.count - 1
  }

  // MARK: Initial simplex

  /// The 4 simplex vertices, or nil if the input has no 3D extent beyond `tol`.
  func initialSimplex(_ valid: [Int]) -> (Int, Int, Int, Int)? {
    var lo = SIMD3<Int>(repeating: valid[0]), hi = lo
    for i in valid {
      let p = pts[i]
      for a in 0 ..< 3 {
        if p[a] < pts[lo[a]][a] { lo[a] = i }
        if p[a] > pts[hi[a]][a] { hi[a] = i }
      }
    }
    // Farthest pair among the 6 axis extremes.
    let extremes = [lo.x, hi.x, lo.y, hi.y, lo.z, hi.z]
    var v0 = extremes[0], v1 = extremes[0], best = -1.0
    for i in 0 ..< extremes.count {
      for j in i + 1 ..< extremes.count {
        let d = simd_distance_squared(pts[extremes[i]], pts[extremes[j]])
        if d > best { best = d; v0 = extremes[i]; v1 = extremes[j] }
      }
    }
    guard best.squareRoot() > tol else { return nil }

    // Farthest from the line v0 v1.
    let dir = simd_normalize(pts[v1] - pts[v0])
    var v2 = -1
    best = -1
    for i in valid {
      let d = simd_length(simd_cross(pts[i] - pts[v0], dir))
      if d > best { best = d; v2 = i }
    }
    guard best > tol, let pl = plane(v0, v1, v2) else { return nil }

    // Farthest from the plane v0 v1 v2.
    var v3 = -1
    best = -1
    for i in valid {
      let d = abs(simd_dot(pl.normal, pts[i]) - pl.offset)
      if d > best { best = d; v3 = i }
    }
    guard best > tol else { return nil }
    return (v0, v1, v2, v3)
  }

  // MARK: Main loop

  mutating func run() -> ConvexHull3? {
    let valid = pts.indices.filter { Self.isFinite(pts[$0]) }
    guard valid.count >= 4, let s = initialSimplex(valid) else { return nil }

    // Tetrahedron, each face oriented away from the 4th vertex.
    let tri = [(s.0, s.1, s.2, s.3), (s.0, s.1, s.3, s.2), (s.0, s.2, s.3, s.1), (s.1, s.2, s.3, s.0)]
    for (a, b, c, opposite) in tri {
      var v = SIMD3(a, b, c)
      guard var pl = plane(a, b, c) else { return nil }
      if simd_dot(pl.normal, pts[opposite]) - pl.offset > 0 {
        v = SIMD3(a, c, b)
        pl = (-pl.normal, -pl.offset)
      }
      _ = addFace(v, SIMD3(repeating: -1), pl)
    }
    for f in 0 ..< 4 {
      for k in 0 ..< 3 {
        let a = faces[f].v[k], b = faces[f].v[(k + 1) % 3]
        for g in 0 ..< 4 where g != f && faces[g].edgeIndex(b, a) >= 0 { faces[f].n[k] = g }
      }
    }

    let simplex: Set<Int> = [s.0, s.1, s.2, s.3]
    assign(valid.filter { !simplex.contains($0) }, to: 0 ..< 4)

    // Faces are processed FIFO; each pass consumes one outside point (added to the hull or
    // dropped as singular), so the loop runs at most `pts.count` times.
    var queue = (0 ..< 4).filter { !faces[$0].outside.isEmpty }
    var head = 0
    var iteration = 0
    while head < queue.count {
      let fi = queue[head]
      head += 1
      guard faces[fi].alive, !faces[fi].outside.isEmpty else { continue }
      iteration += 1

      var eye = faces[fi].outside[0]
      var eyeDist = faces[fi].distance(pts[eye])
      for i in faces[fi].outside.dropFirst() {
        let d = faces[fi].distance(pts[i])
        if d > eyeDist { eyeDist = d; eye = i }
      }

      guard let (visible, horizon) = visibleRegion(from: fi, eye: eye, iteration: iteration),
            let planes = conePlanes(horizon, eye: eye) else {
        // Numerically singular eye point (MIConvexHull's HandleSingular case): drop it.
        faces[fi].outside.removeAll { $0 == eye }
        if !faces[fi].outside.isEmpty { queue.append(fi) }
        continue
      }

      var orphans: [Int] = []
      for f in visible {
        faces[f].alive = false
        for i in faces[f].outside where i != eye { orphans.append(i) }
        faces[f].outside = []
      }

      let base = faces.count
      let m = horizon.count
      for (j, h) in horizon.enumerated() {
        let nf = addFace(SIMD3(h.a, h.b, eye), SIMD3(h.nb, base + (j + 1) % m, base + (j + m - 1) % m), planes[j])
        let k = faces[h.nb].edgeIndex(h.b, h.a)
        faces[h.nb].n[k] = nf
      }
      assign(orphans, to: base ..< faces.count)
      for f in base ..< faces.count where !faces[f].outside.isEmpty { queue.append(f) }
    }

    var out: [ConvexHull3.Face] = []
    out.reserveCapacity(faces.count)
    var used = Array(repeating: false, count: pts.count)
    for f in faces where f.alive {
      out.append(ConvexHull3.Face(vertices: f.v, normal: f.normal))
      used[f.v.x] = true; used[f.v.y] = true; used[f.v.z] = true
    }
    return ConvexHull3(faces: out, points: used.indices.reversed().filter { used[$0] })
  }

  /// Gives each point to the face it is farthest beyond; points within `tol` of every
  /// candidate face are inside (or on) the hull and are dropped.
  mutating func assign(_ points: [Int], to range: Range<Int>) {
    for i in points {
      var best = -1, bestDist = -Double.infinity
      for f in range {
        let d = faces[f].distance(pts[i])
        if d >= tol && d > bestDist { bestDist = d; best = f }
      }
      if best >= 0 { faces[best].outside.append(i) }
    }
  }

  /// Faces visible from `eye` (connected to `start`) and the horizon as an ordered loop of
  /// directed edges a -> b, each with the hidden face across it. Nil if the horizon is
  /// not a simple loop, which only happens through rounding on near-coplanar faces.
  mutating func visibleRegion(from start: Int, eye: Int, iteration: Int)
    -> (visible: [Int], horizon: [(a: Int, b: Int, nb: Int)])? {
    let p = pts[eye]
    var visible = [start]
    visibleStamp[start] = iteration
    var horizon: [(a: Int, b: Int, nb: Int)] = []
    // Iterative form of the recursive edge walk (as in QuickHull3D / three.js): entering a
    // face through an edge and visiting its other edges in order emits the horizon edges
    // in loop order.
    var stack: [(face: Int, first: Int, k: Int, count: Int)] = [(start, 0, 0, 3)]
    while let top = stack.last {
      if top.k == top.count { stack.removeLast(); continue }
      stack[stack.count - 1].k += 1
      let e = (top.first + top.k) % 3
      let f = faces[top.face]
      let nb = f.n[e]
      if visibleStamp[nb] == iteration { continue }
      let a = f.v[e], b = f.v[(e + 1) % 3]
      if faces[nb].distance(p) >= tol {
        visibleStamp[nb] = iteration
        visible.append(nb)
        let j = faces[nb].edgeIndex(b, a)
        guard j >= 0 else { return nil }
        stack.append((nb, (j + 1) % 3, 0, 2))
      } else {
        horizon.append((a, b, nb))
      }
    }
    let m = horizon.count
    guard m >= 3 else { return nil }
    for j in 0 ..< m {
      let h = horizon[j]
      if h.b != horizon[(j + 1) % m].a || vertexStamp[h.a] == iteration { return nil }
      vertexStamp[h.a] = iteration
    }
    return (visible, horizon)
  }

  /// Planes of the cone faces (a, b, eye); nil if any is degenerate.
  func conePlanes(_ horizon: [(a: Int, b: Int, nb: Int)], eye: Int) -> [(normal: Point, offset: Double)]? {
    var out: [(normal: Point, offset: Double)] = []
    out.reserveCapacity(horizon.count)
    for h in horizon {
      guard let pl = plane(h.a, h.b, eye) else { return nil }
      out.append(pl)
    }
    return out
  }
}
