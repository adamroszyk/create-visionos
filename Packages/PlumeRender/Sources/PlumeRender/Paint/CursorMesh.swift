// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// The brush cursor: a thin ring whose diameter is the brush's width in the room, turned to face
// the viewer, with a small dot at the exact tip. Tilt Brush shows the same thing: the pointer
// prefab's `BrushSizeIndicator` (Assets/Models/BrushRadius.obj, a flat ring of outer radius 0.5126
// and inner radius 0.4874 at scale 1) is scaled by the brush size (PointerScript.cs:656-663), so
// its diameter is the stroke width, however large (30 cm for the biggest Marker).
//
// Built in world metres, then mapped to canvas space, because the ring is a property of the room
// (its size is what the stroke will measure in the room) and of the viewer (its plane), not of the
// canvas. It is an ordinary live mesh drawn every frame.

import Foundation
import PlumeMath
import simd
import StrokeKit

enum CursorMesh {
  /// Smallest ring diameter shown (centre line, metres). Brushes thinner than this (Marker's
  /// minimum is 5 mm, Electricity's 2 mm) still get a ring you can see and read as a ring.
  /// There is deliberately no upper limit: the ring is the real brush width.
  static let minimumDiameter: Float = 0.010
  /// Band width as a fraction of the diameter: BrushRadius.obj has 0.0252 of a 1.0 diameter.
  static let bandFraction: Float = 0.025
  /// The band never gets thinner than this (metres), or small rings would vanish at arm's length.
  static let minimumBandWidth: Float = 0.0015
  /// Radius of the dot that marks the exact tip (metres).
  static let dotRadius: Float = 0.002
  static let ringSegments = 64

  /// Ring diameter in world metres for a brush size in pointer space. A stroke of that size is
  /// `size * brushScale` canvas units wide, and `brushScale` is the inverse of the canvas
  /// placement scale, so in the room it is exactly `size * 0.1 m`.
  static func diameter(forSize size: Float) -> Float {
    max(size * TBUnits.unitsToMeters, minimumDiameter)
  }

  static func bandWidth(forDiameter diameter: Float) -> Float {
    max(diameter * bandFraction, minimumBandWidth)
  }

  /// The unit vector from `point` toward the head, which is the direction a ring at `point`
  /// must face to be seen face on. Falls back to world +Z (toward a viewer who looks along -Z)
  /// while there is no head pose.
  static func facing(from point: Vec3, head: simd_float4x4?) -> Vec3 {
    guard let head else { return Vec3(0, 0, 1) }
    let toHead = Vec3(head.columns.3.x, head.columns.3.y, head.columns.3.z) - point
    return simd_length(toHead) < 1e-4 ? Vec3(0, 0, 1) : simd_normalize(toHead)
  }

  /// Ring plus tip dot, in canvas space. `facing` is the unit vector from the tip toward the viewer
  /// (world space); `canvasFromWorld` is `LiveFrameContext.tbRoomFromWorld`.
  static func ring(centerWorld c: Vec3, facing n: Vec3, size: Float, color: SIMD4<Float>,
                   canvasFromWorld m: simd_float4x4, segments: Int = ringSegments) -> LiveMesh {
    var layout = VertexLayout()
    layout.useNormals = true
    layout.useColors = true
    var pool = GeometryPool(layout: layout)
    let c32 = unityColor32(color)

    var verts: [Vec3] = []
    var normals: [Vec3] = []
    var tris: [Int32] = []
    let linear = simd_float3x3(Vec3(m.columns.0.x, m.columns.0.y, m.columns.0.z),
                               Vec3(m.columns.1.x, m.columns.1.y, m.columns.1.z),
                               Vec3(m.columns.2.x, m.columns.2.y, m.columns.2.z))
    func add(_ world: Vec3, normal: Vec3) {
      let p = m * SIMD4<Float>(world, 1)
      verts.append(Vec3(p.x, p.y, p.z))
      let t = linear * normal
      normals.append(simd_length(t) > 1e-9 ? simd_normalize(t) : Vec3(0, 1, 0))
    }

    // A basis of the plane the viewer looks at: u, v perpendicular to n.
    let reference = abs(n.y) < 0.95 ? Vec3(0, 1, 0) : Vec3(1, 0, 0)
    let u = simd_normalize(simd_cross(reference, n))
    let v = simd_cross(n, u)

    // Ring: outer loop then inner loop around the centre line of radius diameter / 2.
    let diameter = Self.diameter(forSize: size)
    let half = Self.bandWidth(forDiameter: diameter) * 0.5
    let outer = diameter * 0.5 + half
    let inner = max(diameter * 0.5 - half, 0)
    for loop in [outer, inner] {
      for i in 0 ..< segments {
        let a = 2 * Float.pi * Float(i) / Float(segments)
        add(c + (u * cos(a) + v * sin(a)) * loop, normal: n)
      }
    }
    for i in 0 ..< segments {
      let j = (i + 1) % segments
      let a = Int32(i), b = Int32(j), c0 = Int32(segments + i), d = Int32(segments + j)
      tris += [a, c0, b, b, c0, d]
    }

    // Tip dot: a small sphere, so the tip reads from every angle.
    let rings = 5, around = 8
    let base = Int32(verts.count)
    for r in 0 ... rings {
      let phi = Float.pi * Float(r) / Float(rings)
      for s in 0 ... around {
        let theta = 2 * Float.pi * Float(s) / Float(around)
        let dir = u * (sin(phi) * cos(theta)) + n * cos(phi) + v * (sin(phi) * sin(theta))
        add(c + dir * dotRadius, normal: dir)
      }
    }
    let stride = Int32(around + 1)
    for r in 0 ..< Int32(rings) {
      for s in 0 ..< Int32(around) {
        let a = base + r * stride + s, b = a + 1, c0 = a + stride, d = c0 + 1
        tris += [a, c0, b, b, c0, d]
      }
    }

    pool.numVerts = verts.count
    pool.vertices = verts
    pool.normals = normals
    pool.colors = Array(repeating: c32, count: verts.count)
    pool.tris = tris
    return LiveMesh(family: .stroke, blend: .opaque, vertices: VertexPacker.pack(pool, as: .stroke),
                    indices: VertexPacker.indices(pool))
  }
}
