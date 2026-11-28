// Copyright 2026 100visionapps. Portions derived from Tilt Brush, Copyright 2020 Google LLC.
// Licensed under the Apache License, Version 2.0. See LICENSE and NOTICE.
//
// CPU-side mesh storage for one stroke: port of the parts of
// Assets/Scripts/Brushes/GeometryPool.cs that brush generation uses.
//
// Storage is struct-of-arrays, exactly like Unity's, so brush algorithms port line by line.
// Packing into interleaved GPU vertex structs happens once, in VertexFamilies.swift.
// All values are in canvas space (Unity left-handed axes, decimeters).

import simd
import PlumeMath

/// How a vertex attribute transforms (GeometryPool.Semantic). DO NOT reorder.
public enum VertexSemantic: Int, Sendable, Codable {
  case unspecified = 0
  /// Positions with units of distance: xf * (v, 1).
  case position
  /// Vectors with units of distance: xf * (v, 0).
  case vector
  /// .xy is a uv, .z is a distance: v * (1, 1, xf.scale).
  case xyIsUvZIsDistance
  /// Unit vectors: rotation only.
  case unitlessVector
  /// .xy is a uv.
  case xyIsUv
  /// .xy is uv, .z a distance, .w a timestamp.
  case xyIsUvZIsDistanceWIsTimestamp
  /// .xyz is a vector, .w a timestamp.
  case xyzIsVectorWIsTimestamp
  /// .xyz is a position, .w a timestamp.
  case xyzIsPositionWIsTimestamp
}

public struct TexcoordInfo: Sendable, Equatable {
  /// 0, 2, 3 or 4 elements.
  public var size: Int
  public var semantic: VertexSemantic
  public init(size: Int = 0, semantic: VertexSemantic = .unspecified) {
    self.size = size
    self.semantic = semantic
  }
}

/// GeometryPool.VertexLayout.
public struct VertexLayout: Sendable, Equatable {
  public var texcoord0 = TexcoordInfo()
  public var texcoord1 = TexcoordInfo()
  public var useNormals = true
  public var normalSemantic: VertexSemantic = .unitlessVector
  public var useColors = true
  public var useTangents = false
  public init() {}
}

/// Port of GeometryPool (the subset used by brushes). Texcoords are stored as Vec4 regardless
/// of their declared size; unused lanes are 0.
public struct GeometryPool: Sendable, Equatable {
  public var layout: VertexLayout
  public var vertices: [Vec3] = []
  public var normals: [Vec3] = []
  public var colors: [SIMD4<UInt8>] = []
  public var tangents: [Vec4] = []
  public var texcoord0: [Vec4] = []
  public var texcoord1: [Vec4] = []
  /// Triangle list, 3 indices per triangle (Unity int).
  public var tris: [Int32] = []

  public init(layout: VertexLayout) { self.layout = layout }

  /// Setting resizes every used attribute array (List<T>.SetCount semantics: keep the
  /// prefix, pad with zero).
  public var numVerts: Int {
    get { vertices.count }
    set {
      guard newValue != vertices.count else { return }
      Self.setCount(&vertices, newValue, .zero)
      if layout.useNormals { Self.setCount(&normals, newValue, .zero) }
      if layout.useColors { Self.setCount(&colors, newValue, .zero) }
      if layout.useTangents { Self.setCount(&tangents, newValue, .zero) }
      if layout.texcoord0.size > 0 { Self.setCount(&texcoord0, newValue, .zero) }
      if layout.texcoord1.size > 0 { Self.setCount(&texcoord1, newValue, .zero) }
    }
  }

  public var numTris: Int { tris.count / 3 }

  public mutating func setTriIndexCount(_ n: Int) { Self.setCount(&tris, n, 0) }

  @inline(__always)
  static func setCount<T>(_ a: inout [T], _ n: Int, _ zero: T) {
    if n < a.count { a.removeLast(a.count - n) } else if n > a.count { a.append(contentsOf: repeatElement(zero, count: n - a.count)) }
  }

  /// GeometryPool.ShiftForward: drop the first `verts` vertices and `tris` index entries,
  /// rebasing remaining indices.
  public mutating func shiftForward(verts: Int, tris triIndexCount: Int) {
    precondition(verts <= vertices.count && triIndexCount <= tris.count)
    vertices.removeFirst(verts)
    if layout.useNormals { normals.removeFirst(verts) }
    if layout.useColors { colors.removeFirst(verts) }
    if layout.useTangents { tangents.removeFirst(verts) }
    if layout.texcoord0.size > 0 { texcoord0.removeFirst(verts) }
    if layout.texcoord1.size > 0 { texcoord1.removeFirst(verts) }
    tris.removeFirst(triIndexCount)
    let shift = Int32(verts)
    for i in tris.indices { tris[i] -= shift }
  }

  /// Sanity check used before uploading (GeometryPool.VerifySizes).
  public func verifySizes() -> Bool {
    let n = vertices.count
    if layout.useNormals && normals.count != n { return false }
    if layout.useColors && colors.count != n { return false }
    if layout.useTangents && tangents.count != n { return false }
    if layout.texcoord0.size > 0 && texcoord0.count != n { return false }
    if layout.texcoord1.size > 0 && texcoord1.count != n { return false }
    return tris.count % 3 == 0
  }

  /// Axis-aligned bounds of the vertices (canvas space).
  public var bounds: (min: Vec3, max: Vec3)? {
    guard var lo = vertices.first else { return nil }
    var hi = lo
    for v in vertices { lo = simd_min(lo, v); hi = simd_max(hi, v) }
    return (lo, hi)
  }

  /// Appends another pool (same layout), rebasing its indices. Used by batching.
  public mutating func append(_ other: GeometryPool) {
    precondition(layout == other.layout)
    let base = Int32(vertices.count)
    vertices += other.vertices
    if layout.useNormals { normals += other.normals }
    if layout.useColors { colors += other.colors }
    if layout.useTangents { tangents += other.tangents }
    if layout.texcoord0.size > 0 { texcoord0 += other.texcoord0 }
    if layout.texcoord1.size > 0 { texcoord1 += other.texcoord1 }
    tris += other.tris.map { $0 + base }
  }
}
