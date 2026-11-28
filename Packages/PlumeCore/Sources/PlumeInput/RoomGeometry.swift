// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// The real room as ARKit reports it, in plain values the renderer and the stroke controller can share across threads:
// - `RoomSurface`: a detected plane (floor, table, wall) as an oriented rectangle with a normal.
// - `RoomMesh`: one scene-reconstruction mesh anchor (positions and triangle indices copied out of ARKit's buffers).
// - `RoomGeometry`: a snapshot of both.
// World space: visionOS metres, right-handed, +Y up. No ARKit here (the adapter is PlumeRender's `RoomTracking`).

import Foundation
import simd
import PlumeMath

/// A detected real plane: a rectangle `center ± axisU * halfExtent.x ± axisV * halfExtent.y` with unit `normal`.
/// The normal's sign is not meaningful (ARKit's plane frames differ); users orient it towards the point of interest.
public struct RoomSurface: Sendable, Equatable {
  public var id: UUID
  public var center: Vec3
  public var axisU: Vec3
  public var axisV: Vec3
  public var normal: Vec3
  public var halfExtent: SIMD2<Float>

  public init(id: UUID = UUID(), center: Vec3, axisU: Vec3, axisV: Vec3, halfExtent: SIMD2<Float>) {
    self.id = id
    self.center = center
    self.axisU = simd_normalize(axisU)
    self.axisV = simd_normalize(axisV)
    self.normal = simd_normalize(simd_cross(axisU, axisV))
    self.halfExtent = halfExtent
  }

  /// A horizontal support surface (normal up).
  public init(_ s: SupportSurface, id: UUID = UUID()) {
    self.id = id
    center = s.center
    axisU = s.axisU
    axisV = s.axisV
    normal = Vec3(0, 1, 0)
    halfExtent = s.halfExtent
  }

  /// A plane anchor's rectangle: `worldFromExtent` is its world transform times its extent transform; the extent's
  /// width runs along local x. ARKit's plane frame puts the normal on local y or z depending on the API generation, so
  /// the normal is chosen by what the plane is: for a horizontal plane the more vertical of y and z, for a vertical
  /// one (a wall) the more horizontal. The other one spans the rectangle's height.
  public init(id: UUID, worldFromExtent m: simd_float4x4, width: Float, height: Float, vertical: Bool) {
    let x = simd_normalize(Vec3(m.columns.0.x, m.columns.0.y, m.columns.0.z))
    let y = simd_normalize(Vec3(m.columns.1.x, m.columns.1.y, m.columns.1.z))
    let z = simd_normalize(Vec3(m.columns.2.x, m.columns.2.y, m.columns.2.z))
    let yIsNormal = vertical ? abs(y.y) <= abs(z.y) : abs(y.y) >= abs(z.y)
    self.id = id
    center = Vec3(m.columns.3.x, m.columns.3.y, m.columns.3.z)
    axisU = x
    axisV = yIsNormal ? z : y
    normal = yIsNormal ? y : z
    halfExtent = SIMD2(width, height) / 2
  }

  public var isHorizontal: Bool { abs(normal.y) > 0.9 }
  public var isVertical: Bool { abs(normal.y) < 0.3 }
}

/// One scene-reconstruction mesh: triangles in mesh-local space plus the anchor's (rigid) world transform.
public struct RoomMesh: Sendable, Equatable {
  public var id: UUID
  /// Bumped every time ARKit updates this anchor, so GPU copies know when to rebuild.
  public var version: Int
  public var worldFromMesh: simd_float4x4
  public var positions: [SIMD3<Float>]
  /// Three indices per triangle.
  public var indices: [UInt32]
  /// Local bounds of `positions` (zero for an empty mesh).
  public var boundsMin: SIMD3<Float>
  public var boundsMax: SIMD3<Float>

  public init(id: UUID = UUID(), version: Int = 0, worldFromMesh: simd_float4x4 = matrix_identity_float4x4,
              positions: [SIMD3<Float>], indices: [UInt32]) {
    self.id = id
    self.version = version
    self.worldFromMesh = worldFromMesh
    self.positions = positions
    self.indices = indices
    var lo = SIMD3<Float>(repeating: .greatestFiniteMagnitude), hi = -lo
    for p in positions { lo = simd_min(lo, p); hi = simd_max(hi, p) }
    boundsMin = positions.isEmpty ? .zero : lo
    boundsMax = positions.isEmpty ? .zero : hi
  }

  public var triangleCount: Int { indices.count / 3 }

  /// An axis-aligned box (world space, closed, outward winding): tests and demos.
  public static func box(id: UUID = UUID(), center: SIMD3<Float>, size: SIMD3<Float>) -> RoomMesh {
    let h = size / 2
    var p: [SIMD3<Float>] = []
    for i in 0 ..< 8 {
      p.append(SIMD3(i & 1 == 0 ? -h.x : h.x, i & 2 == 0 ? -h.y : h.y, i & 4 == 0 ? -h.z : h.z))
    }
    // Two triangles per face, counter-clockwise seen from outside.
    let faces: [[UInt32]] = [[0, 2, 3, 1], [4, 5, 7, 6], [0, 1, 5, 4], [2, 6, 7, 3], [0, 4, 6, 2], [1, 3, 7, 5]]
    var idx: [UInt32] = []
    for f in faces { idx += [f[0], f[1], f[2], f[0], f[2], f[3]] }
    return RoomMesh(id: id, worldFromMesh: simd_float4x4(translation: center), positions: p, indices: idx)
  }
}

/// Everything known about the real room at one moment.
public struct RoomGeometry: Sendable, Equatable {
  public var surfaces: [RoomSurface]
  public var meshes: [RoomMesh]
  public init(surfaces: [RoomSurface] = [], meshes: [RoomMesh] = []) {
    self.surfaces = surfaces
    self.meshes = meshes
  }
  public var isEmpty: Bool { surfaces.isEmpty && meshes.isEmpty }
}

extension simd_float4x4 {
  fileprivate init(translation t: SIMD3<Float>) {
    self = matrix_identity_float4x4
    columns.3 = SIMD4(t, 1)
  }
}
