// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// Thin in-scene guides drawn like the brush cursor: the mirror widget, the dashed pointer ray to the palette and the
// bar between the hands during a world grab. Built in world metres (they belong to the room and the hands, not the
// painting), mapped to canvas space and handed to the engine as one opaque live mesh per frame.

import Foundation
import PlumeMath
import simd
import StrokeKit

struct GizmoMesh {
  private var verts: [Vec3] = []
  private var normals: [Vec3] = []
  private var colors: [SIMD4<UInt8>] = []
  private var tris: [Int32] = []

  var isEmpty: Bool { tris.isEmpty }

  /// A round tube from `a` to `b` (world metres).
  mutating func tube(_ a: Vec3, _ b: Vec3, radius: Float, color: SIMD4<Float>, sides: Int = 6) {
    let d = b - a
    let len = simd_length(d)
    guard len > 1e-5 else { return }
    let axis = d / len
    let reference = abs(axis.y) < 0.95 ? Vec3(0, 1, 0) : Vec3(1, 0, 0)
    let u = simd_normalize(simd_cross(reference, axis))
    let v = simd_cross(axis, u)
    let base = Int32(verts.count)
    let c = Self.pack(color)
    for end in [a, b] {
      for i in 0 ..< sides {
        let ang = 2 * Float.pi * Float(i) / Float(sides)
        let n = u * cos(ang) + v * sin(ang)
        verts.append(end + n * radius)
        normals.append(n)
        colors.append(c)
      }
    }
    let s = Int32(sides)
    for i in 0 ..< s {
      let j = (i + 1) % s
      tris += [base + i, base + s + i, base + j, base + j, base + s + i, base + s + j]
    }
  }

  /// A dashed line: tubes of `dash` with `gap` between them, starting at `a`.
  mutating func dashed(_ a: Vec3, _ b: Vec3, radius: Float, dash: Float, gap: Float, color: SIMD4<Float>) {
    let d = b - a
    let len = simd_length(d)
    guard len > 1e-4 else { return }
    let dir = d / len
    var s: Float = 0
    while s < len {
      tube(a + dir * s, a + dir * min(s + dash, len), radius: radius, color: color, sides: 5)
      s += dash + gap
    }
  }

  /// A small sphere.
  mutating func sphere(_ c: Vec3, radius: Float, color: SIMD4<Float>) {
    let rings = 5, around = 8
    let base = Int32(verts.count)
    let packed = Self.pack(color)
    for r in 0 ... rings {
      let phi = Float.pi * Float(r) / Float(rings)
      for s in 0 ... around {
        let theta = 2 * Float.pi * Float(s) / Float(around)
        let n = Vec3(sin(phi) * cos(theta), cos(phi), sin(phi) * sin(theta))
        verts.append(c + n * radius)
        normals.append(n)
        colors.append(packed)
      }
    }
    let stride = Int32(around + 1)
    for r in 0 ..< Int32(rings) {
      for s in 0 ..< Int32(around) {
        let a = base + r * stride + s, b = a + 1, c0 = a + stride, d = c0 + 1
        tris += [a, c0, b, b, c0, d]
      }
    }
  }

  /// The outline of a square centred at `c`, spanned by unit vectors `u` and `v`, `half` metres from the centre.
  mutating func square(_ c: Vec3, u: Vec3, v: Vec3, half: Float, radius: Float, color: SIMD4<Float>) {
    let p = [c + (u + v) * half, c + (u - v) * half, c - (u + v) * half, c + (v - u) * half]
    for i in 0 ..< 4 { tube(p[i], p[(i + 1) % 4], radius: radius, color: color, sides: 5) }
  }

  /// The mesh in canvas space (`canvasFromWorld` is `LiveFrameContext.tbRoomFromWorld`), nil when empty.
  func liveMesh(canvasFromWorld m: simd_float4x4) -> LiveMesh? {
    guard !tris.isEmpty else { return nil }
    var layout = VertexLayout()
    layout.useNormals = true
    layout.useColors = true
    var pool = GeometryPool(layout: layout)
    let linear = simd_float3x3(Vec3(m.columns.0.x, m.columns.0.y, m.columns.0.z),
                               Vec3(m.columns.1.x, m.columns.1.y, m.columns.1.z),
                               Vec3(m.columns.2.x, m.columns.2.y, m.columns.2.z))
    pool.numVerts = verts.count
    pool.vertices = verts.map { let p = m * SIMD4<Float>($0, 1); return Vec3(p.x, p.y, p.z) }
    pool.normals = normals.map { let t = linear * $0; return simd_length(t) > 1e-9 ? simd_normalize(t) : Vec3(0, 1, 0) }
    pool.colors = colors
    pool.tris = tris
    return LiveMesh(family: .stroke, blend: .opaque, vertices: VertexPacker.pack(pool, as: .stroke),
                    indices: VertexPacker.indices(pool))
  }

  private static func pack(_ c: SIMD4<Float>) -> SIMD4<UInt8> { unityColor32(c) }
}
