// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// Packs a GeometryPool (struct-of-arrays, as brushes generate it) into the interleaved
// GPU vertex layouts the Metal renderer consumes. The byte layouts are mirrored exactly in
// Packages/PlumeRender/Sources/PlumeRender/include/PlumeShaderTypes.h; tests assert the
// strides and offsets on the Swift side. Everything stays in canvas space (ADR 0003).
//
// Families (research/01-brushes-geometry.md section 6.5):
//   A  StrokeVertex           QuadStrip, Flat (no offset), Tube, Spray        stride 56
//   B  StrokeOffsetVertex     Flat with uv1 offset (Pinched Flat/Marker, Electricity) 68
//   C  LifetimeQuadVertex     MidpointPlusLifetimeSpray (HyperGrid, ...)       72
//   D  ParticleVertex         GeniusParticles (center + origin + corner)       60
//   E  HullVertex             Hull, ConcaveHull                                40

import simd
import PlumeMath
import BrushKit

/// 3 packed floats (MSL packed_float3). SIMD3<Float> has a 16-byte stride; do not use it here.
@frozen public struct PackedFloat3: Equatable, Sendable {
  public var x: Float, y: Float, z: Float
  @inlinable public init(_ v: Vec3) { x = v.x; y = v.y; z = v.z }
  @inlinable public init(_ x: Float, _ y: Float, _ z: Float) { self.x = x; self.y = y; self.z = z }
}

/// 4 packed floats (MSL packed_float4).
@frozen public struct PackedFloat4: Equatable, Sendable {
  public var x: Float, y: Float, z: Float, w: Float
  @inlinable public init(_ v: Vec4) { x = v.x; y = v.y; z = v.z; w = v.w }
}

/// RGBA8 (MSL uchar4).
@frozen public struct PackedColor: Equatable, Sendable {
  public var r: UInt8, g: UInt8, b: UInt8, a: UInt8
  @inlinable public init(_ c: SIMD4<UInt8>) { r = c.x; g = c.y; b = c.z; a = c.w }
}

/// Family A. stride 56.
@frozen public struct StrokeVertex: Equatable, Sendable {
  public var position: PackedFloat3   //  0
  public var normal: PackedFloat3     // 12
  public var tangent: PackedFloat4    // 24  xyz + w handedness
  public var uv0: PackedFloat3        // 40  xy uv; z = tube radius | hypercolor width | hull size | 0
  public var color: PackedColor       // 52
}

/// Family B. stride 68.
@frozen public struct StrokeOffsetVertex: Equatable, Sendable {
  public var base: StrokeVertex       //  0
  public var offset: PackedFloat3     // 56  uv1 = ±halfRight (a vector)
}

/// Family C. stride 72.
@frozen public struct LifetimeQuadVertex: Equatable, Sendable {
  public var base: StrokeVertex       //  0
  public var uv1: PackedFloat4        // 56  xyz = corner - center (vector), w = birth time (s)
}

/// Family D. stride 60.
@frozen public struct ParticleVertex: Equatable, Sendable {
  public var position: PackedFloat3   //  0  CPU corner (Unity POSITION)
  public var center: PackedFloat3     // 12  particle center (Unity NORMAL; a position)
  public var origin: PackedFloat3     // 24  spawn origin (Unity TEXCOORD1.xyz; a position)
  public var uv0: PackedFloat4        // 36  u, v, roll (rad), birth time (negative = preview)
  public var color: PackedColor       // 52
  public var corner: UInt32           // 56  0..3 (stored in texcoord1.w by GeniusParticlesBrush)
}

/// Family E. stride 40.
@frozen public struct HullVertex: Equatable, Sendable {
  public var position: PackedFloat3   //  0
  public var normal: PackedFloat3     // 12
  public var uv0: PackedFloat3        // 24  (0, 0, baseSize_PS)
  public var color: PackedColor       // 36
}

public enum VertexFamily: Int, Sendable, CaseIterable {
  case stroke = 0, strokeOffset, lifetimeQuad, particle, hull

  public var stride: Int {
    switch self {
    case .stroke: return MemoryLayout<StrokeVertex>.stride
    case .strokeOffset: return MemoryLayout<StrokeOffsetVertex>.stride
    case .lifetimeQuad: return MemoryLayout<LifetimeQuadVertex>.stride
    case .particle: return MemoryLayout<ParticleVertex>.stride
    case .hull: return MemoryLayout<HullVertex>.stride
    }
  }
}

public extension GeometryConfig {
  /// GPU vertex family for this geometry class (nil for non-stroke brushes).
  var vertexFamily: VertexFamily? {
    switch self {
    case .quadStrip, .tube, .spray: return .stroke
    // Square/Slice/ThickGeometry/3D print use the stroke layout (missing attributes pack as zero). The composite
    // brushes have no geometry of their own: their children's families apply (all `.stroke` today), and this one
    // only lets a renderer decide that the brush can be drawn.
    case .square, .slice, .thickGeometry, .square3DPrint, .plait, .snowflake, .candyCane, .holidayTree: return .stroke
    case .flat(_, let offset): return offset ? .strokeOffset : .stroke
    case .castle, .craft: return .stroke
    case .lifetimeSpray: return .lifetimeQuad
    case .geniusParticles: return .particle
    case .hull, .concaveHull: return .hull
    case .unsupported: return nil
    }
  }
}

public enum VertexPacker {
  /// Packs `pool` into interleaved bytes for `family`. Missing attributes are zero.
  public static func pack(_ pool: GeometryPool, as family: VertexFamily) -> [UInt8] {
    let n = pool.numVerts
    func normal(_ i: Int) -> PackedFloat3 { pool.layout.useNormals && i < pool.normals.count ? PackedFloat3(pool.normals[i]) : PackedFloat3(0, 0, 0) }
    func tangent(_ i: Int) -> PackedFloat4 { pool.layout.useTangents && i < pool.tangents.count ? PackedFloat4(pool.tangents[i]) : PackedFloat4(.zero) }
    func color(_ i: Int) -> PackedColor { pool.layout.useColors && i < pool.colors.count ? PackedColor(pool.colors[i]) : PackedColor(SIMD4(255, 255, 255, 255)) }
    func uv0(_ i: Int) -> Vec4 { pool.layout.texcoord0.size > 0 && i < pool.texcoord0.count ? pool.texcoord0[i] : .zero }
    func uv1(_ i: Int) -> Vec4 { pool.layout.texcoord1.size > 0 && i < pool.texcoord1.count ? pool.texcoord1[i] : .zero }
    func strokeVertex(_ i: Int) -> StrokeVertex {
      let t = uv0(i)
      return StrokeVertex(position: PackedFloat3(pool.vertices[i]), normal: normal(i), tangent: tangent(i),
                          uv0: PackedFloat3(t.x, t.y, t.z), color: color(i))
    }

    switch family {
    case .stroke:
      return bytes(of: (0 ..< n).map(strokeVertex))
    case .strokeOffset:
      return bytes(of: (0 ..< n).map { i -> StrokeOffsetVertex in
        let o = uv1(i)
        return StrokeOffsetVertex(base: strokeVertex(i), offset: PackedFloat3(o.x, o.y, o.z))
      })
    case .lifetimeQuad:
      return bytes(of: (0 ..< n).map { LifetimeQuadVertex(base: strokeVertex($0), uv1: PackedFloat4(uv1($0))) })
    case .particle:
      return bytes(of: (0 ..< n).map { i -> ParticleVertex in
        let o = uv1(i)
        return ParticleVertex(position: PackedFloat3(pool.vertices[i]), center: normal(i),
                              origin: PackedFloat3(o.x, o.y, o.z), uv0: PackedFloat4(uv0(i)),
                              color: color(i), corner: UInt32(max(0, min(3, Int(o.w)))))
      })
    case .hull:
      return bytes(of: (0 ..< n).map { i -> HullVertex in
        let t = uv0(i)
        return HullVertex(position: PackedFloat3(pool.vertices[i]), normal: normal(i),
                          uv0: PackedFloat3(t.x, t.y, t.z), color: color(i))
      })
    }
  }

  /// UInt32 index buffer, rebased by `baseVertex` (batch-global indices).
  public static func indices(_ pool: GeometryPool, baseVertex: UInt32 = 0) -> [UInt32] {
    pool.tris.map { UInt32($0) &+ baseVertex }
  }

  @inline(__always)
  static func bytes<T>(of values: [T]) -> [UInt8] {
    values.withUnsafeBytes { Array($0) }
  }
}
