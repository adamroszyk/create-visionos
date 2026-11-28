// Copyright 2026 100visionapps. Portions derived from Tilt Brush, Copyright 2020 Google LLC.
// Licensed under the Apache License, Version 2.0. See LICENSE and NOTICE.
//
// Port of Assets/Scripts/Brushes/MasterBrush.cs: the fixed-size scratch mesh a QuadStripBrush
// draws into (1000 quads, 6 unshared verts each, identity index buffer).
//
// Tilt Brush pools these and Reset() only clears positions, so other attributes of a reused
// MasterBrush keep stale values. Every attribute of every *used* vertex is rewritten by the
// brush before it is read, so a fresh instance per stroke gives the same output.

import simd
import PlumeMath

final class MasterBrush {
  /// Taken from the old value used by Tilt Brush's Pointer prefabs.
  static let kActiveStrokeQuads = 1000

  let numVerts: Int
  var vertices: [Vec3]
  var tris: [Int32]
  var normals: [Vec3]
  var uvs: [Vec2]
  /// Used instead of `uvs` when the layout's uv0 has 3 components (m_StoreWidthInTexcoord0Z).
  var uvws: [Vec3]
  var colors: [SIMD4<UInt8>]
  var tangents: [Vec4]

  init() {
    numVerts = Self.kActiveStrokeQuads * 6
    vertices = Array(repeating: .zero, count: numVerts)
    tris = (0 ..< numVerts).map { Int32($0) }
    normals = Array(repeating: .unityUp, count: numVerts)
    let quadUVs: [Vec2] = [Vec2(0, 0), Vec2(1, 0), Vec2(0, 1), Vec2(0, 1), Vec2(1, 0), Vec2(1, 1)]
    uvs = (0 ..< numVerts).map { quadUVs[$0 % 6] }
    uvws = uvs.map { Vec3($0.x, $0.y, 0) }
    colors = Array(repeating: SIMD4(255, 255, 255, 255), count: numVerts)  // Color.white
    tangents = Array(repeating: .zero, count: numVerts)
  }

  /// MasterBrush.Reset: zero the first `numVerts` positions (all of them if negative).
  func reset(_ numVerts: Int = -1) {
    let n = numVerts < 0 ? self.numVerts : min(numVerts, self.numVerts)
    for i in 0 ..< n { vertices[i] = .zero }
  }
}
