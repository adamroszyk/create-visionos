// Copyright 2026 100visionapps. Portions derived from Tilt Brush, Copyright 2020 Google LLC.
// Licensed under the Apache License, Version 2.0. See LICENSE and NOTICE.
//
// Port of Assets/Scripts/Brushes/ConcaveHullBrush.cs (experimental "ConcaveHull"). Each
// knot gets the convex hull of the point sets of itself and the previous
// m_KnotsInHull - 1 knots, so the stroke is a chain of overlapping convex pieces.
//
// Kept as in Tilt Brush:
// - The knot's slice of the pool is truncated only when its hull exists. While drawing
//   live, a pass whose newest hull is degenerate can leave stale vertices past the last
//   knot. Loading is a single pass and never does this.
// - Smooth mode emits every triangle with both windings.

import simd
import PlumeMath
import BrushKit
import TiltFormat

public final class ConcaveHullBrush: GeometryBrush {
  static let kToleranceMeters_PS: Double = 1e-6

  // Do not change these numbers; they are linked to determinism.
  static let kVerticesPerKnot_Rapidograph = 1
  static let kVerticesPerKnot_QuillPen = 2
  static let kVerticesPerKnot_Tetrahedron = 4
  static let kVerticesPerKnot_Octahedron = 6
  static let kVerticesPerKnot_Cube = 8

  /// ConcaveHullBrush.KnotConversion (serialized raw values).
  public enum KnotConversion: Int, Sendable {
    /// Just a point; ignores size.
    case rapidograph = 0
    /// A right-left oriented segment of "radius" size / 2.
    case quillPen = 1
    /// A tetrahedron of "radius" size / 2.
    case tetrahedron = 2
    /// An octahedron of "radius" size / 2.
    case octahedron = 3
    /// A cube whose edges are `size` long.
    case cube = 4
  }

  /// Number of knots per hull (Range(1, 40) in the prefab; the practical minimum is 2).
  public let knotsInHull: Int
  public let faceted: Bool
  /// nil for an unknown serialized value (no hull input is created).
  public let knotConversion: KnotConversion?

  /// Hull inputs; knot k owns [k * numVerticesPerKnot, (k + 1) * numVerticesPerKnot).
  var allVertices: [SIMD3<Double>] = []

  public init(desc: BrushDescriptor, xf: TrTransform, color: SIMD4<Float>, sizePS: Float,
              seed: Int32, mode: BrushMode) {
    let cfg: GeometryConfig.ConcaveHull
    if case .concaveHull(let h) = desc.geometryConfig { cfg = h } else { cfg = GeometryConfig.ConcaveHull() }
    knotsInHull = cfg.knotsInHull
    faceted = cfg.faceted
    knotConversion = KnotConversion(rawValue: cfg.knotConversion)
    // Backfaces are unsupported (Tilt Brush asserts !m_RenderBackfaces), so NS stays 1.
    super.init(desc: desc, canBatch: true, upperBoundVertsPerKnot: 1, doubleSided: false,
               layout: Self.makeVertexLayout(), xf: xf, color: color, sizePS: sizePS, seed: seed, mode: mode)
    // ConcaveHullBrush.InitBrush
    fixInitialKnotSize()
    createVerticesFromKnots(0)
  }

  static func makeVertexLayout() -> VertexLayout {
    var layout = VertexLayout()
    layout.useColors = true
    layout.useNormals = true
    layout.useTangents = false
    return layout
  }

  // MARK: GeometryBrush API

  public override var vertexLayout: VertexLayout { Self.makeVertexLayout() }

  public override func resetBrushForPreview(_ localPointerXf: TrTransform) {
    super.resetBrushForPreview(localPointerXf)
    fixInitialKnotSize()
    createVerticesFromKnots(0)
  }

  /// Looks terrible if the first knot has pressure 1, so Tilt Brush uses 0.
  func fixInitialKnotSize() {
    for i in 0 ..< 2 { knots[i].point.pressure = 0 }
  }

  public override func spawnInterval(pressure01: Float) -> Float {
    (desc.solidMinLengthMeters ?? 0.002) * POINTER_TO_LOCAL * TBUnits.metersToUnits
  }

  public override func controlPointsChanged(_ iKnot0: Int) {
    createVerticesFromKnots(iKnot0)
    onChangedMakeGeometry(iKnot0)
  }

  // MARK: Internals

  var numVerticesPerKnot: Int {
    switch knotConversion {
    case .rapidograph: return Self.kVerticesPerKnot_Rapidograph
    case .quillPen: return Self.kVerticesPerKnot_QuillPen
    case .tetrahedron: return Self.kVerticesPerKnot_Tetrahedron
    case .octahedron: return Self.kVerticesPerKnot_Octahedron
    case .cube: return Self.kVerticesPerKnot_Cube
    case nil: return 0
    }
  }

  func resizeVertices(_ desired: Int) {
    if allVertices.count > desired {
      allVertices.removeLast(allVertices.count - desired)
    } else if allVertices.count < desired {
      allVertices.append(contentsOf: repeatElement(.zero, count: desired - allVertices.count))
    }
  }

  @inline(__always) func setData(_ i: Int, _ v: Vec3) { allVertices[i] = SIMD3<Double>(v) }

  /// Creates hull inputs for knots >= iKnot0.
  func createVerticesFromKnots(_ iKnot0: Int) {
    let verticesPerKnot = numVerticesPerKnot
    resizeVertices(knots.count * verticesPerKnot)
    switch knotConversion {
    case .rapidograph:
      for iKnot in iKnot0 ..< knots.count {
        setData(iKnot, knots[iKnot].point.position)
      }

    case .quillPen:
      for iKnot in iKnot0 ..< knots.count {
        let knot = knots[iKnot]
        let halfSize = 0.5 * pressuredSize(knot.point.pressure)
        let halfExtent = halfSize * knot.point.orientation.rotate(.unityRight)
        let iv = iKnot * verticesPerKnot
        setData(iv + 0, knot.point.position - halfExtent)
        setData(iv + 1, knot.point.position + halfExtent)
      }

    case .tetrahedron:
      for iKnot in iKnot0 ..< knots.count {
        let k = knots[iKnot]
        let halfSize = 0.5 * pressuredSize(k.point.pressure)
        let h = halfSize / Float(3).squareRoot()
        let iv0 = iKnot * verticesPerKnot
        let q = k.point.orientation
        setData(iv0 + 0, k.point.position + q.rotate(Vec3(-h, -h, -h)))
        setData(iv0 + 1, k.point.position + q.rotate(Vec3(+h, +h, -h)))
        setData(iv0 + 2, k.point.position + q.rotate(Vec3(+h, -h, +h)))
        setData(iv0 + 3, k.point.position + q.rotate(Vec3(-h, +h, +h)))
      }

    case .octahedron:
      for iKnot in iKnot0 ..< knots.count {
        let knot = knots[iKnot]
        let halfSize = 0.5 * pressuredSize(knot.point.pressure)
        var iv = iKnot * verticesPerKnot
        for axis in 0 ..< 3 {
          var offset = Vec3.zero
          offset[axis] = halfSize
          offset = knot.point.orientation.rotate(offset)
          setData(iv, knot.point.position + offset); iv += 1
          setData(iv, knot.point.position - offset); iv += 1
        }
      }

    case .cube:
      for iKnot in iKnot0 ..< knots.count {
        let knot = knots[iKnot]
        let halfSize = 0.5 * pressuredSize(knot.point.pressure)
        var iv = iKnot * verticesPerKnot
        for xm: Float in [-1, 1] {
          for ym: Float in [-1, 1] {
            for zm: Float in [-1, 1] {
              let offset = Vec3(xm * halfSize, ym * halfSize, zm * halfSize)
              setData(iv, knot.point.position + knot.point.orientation.rotate(offset)); iv += 1
            }
          }
        }
      }

    case nil:
      break
    }
  }

  func onChangedMakeGeometry(_ iKnot0: Int) {
    let verticesPerKnot = numVerticesPerKnot
    let knotsInHull = max(self.knotsInHull, 1)
    for iKnot in iKnot0 ..< knots.count {
      var cur = knots[iKnot]
      if iKnot > 0 {
        let prev = knots[iKnot - 1]
        cur.iVert = prev.iVert + prev.nVert
        cur.iTri = prev.iTri + prev.nTri
      } else {
        cur.iVert = 0
        cur.iTri = 0
      }
      cur.nVert = 0
      cur.nTri = 0

      // Inputs from the half-open knot range [knotRange0, knotRange1).
      let knotRange0 = max(0, iKnot + 1 - knotsInHull)
      let knotRange1 = iKnot + 1
      let input = Array(allVertices[(verticesPerKnot * knotRange0) ..< (verticesPerKnot * knotRange1)])
      if let hull = createHull(input) {
        if faceted {
          createFacetedGeometry(&cur, hull, input)
        } else {
          createSmoothGeometry(&cur, hull, input)
        }
      }

      knots[iKnot] = cur
    }
  }

  func createHull(_ input: [SIMD3<Double>]) -> ConvexHull3? {
    if input.count < 3 { return nil }
    let tolerance = Self.kToleranceMeters_PS * Double(TBUnits.metersToUnits) * Double(POINTER_TO_LOCAL)
    return ConvexHull3.compute(input, tolerance: tolerance)
  }

  func createFacetedGeometry(_ knot: inout Knot, _ hull: ConvexHull3, _ positions: [SIMD3<Double>]) {
    geometry.numVerts = knot.iVert
    geometry.setTriIndexCount(knot.iTri * 3)

    for face in hull.faces {
      let v0 = knot.iVert + knot.nVert
      let normal = Vec3(face.normal)
      for k in 0 ..< 3 {
        appendVert(&knot, Vec3(positions[face.vertices[k]]), normal)
      }
      // Fan; hull faces are always triangles, so numFan == 1.
      let numFan = 3 - 2
      for iFan in 0 ..< numFan {
        appendTri(&knot, v0, v0 + (iFan + 1), v0 + (iFan + 2))
      }
    }
  }

  func createSmoothGeometry(_ knot: inout Knot, _ hull: ConvexHull3, _ positions: [SIMD3<Double>]) {
    geometry.numVerts = knot.iVert
    geometry.setTriIndexCount(knot.iTri * 3)

    var tempNormal = [Vec3](repeating: .zero, count: positions.count)
    var tempIndex = [Int](repeating: -1, count: positions.count)
    for face in hull.faces {
      accumulateAngleWeightedNormal(face, positions, &tempNormal)
    }

    for p in hull.points {
      tempIndex[p] = knot.iVert + knot.nVert
      appendVert(&knot, Vec3(positions[p]), tempNormal[p].unityNormalized)
    }

    for face in hull.faces {
      let vs = face.vertices
      appendTri(&knot, tempIndex[vs[0]], tempIndex[vs[1]], tempIndex[vs[2]])
      appendTri(&knot, tempIndex[vs[0]], tempIndex[vs[2]], tempIndex[vs[1]])
    }
  }

  func appendVert(_ k: inout Knot, _ v: Vec3, _ n: Vec3) {
    assert(k.iVert + k.nVert == geometry.vertices.count)
    geometry.vertices.append(v)
    geometry.normals.append(n)
    geometry.colors.append(color)
    k.nVert += 1
    if doubleSided {
      geometry.vertices.append(v)
      geometry.normals.append(-n)
      geometry.colors.append(color)
      k.nVert += 1
    }
  }

  /// vp{0,1,2} are indices of vertex pairs.
  func appendTri(_ k: inout Knot, _ vp0: Int, _ vp1: Int, _ vp2: Int) {
    assert((k.iTri + k.nTri) * 3 == geometry.tris.count)
    geometry.tris.append(Int32(vp0 * NS))
    geometry.tris.append(Int32(vp1 * NS))
    geometry.tris.append(Int32(vp2 * NS))
    k.nTri += 1
    if doubleSided {
      geometry.tris.append(Int32(vp0 * NS + 1))
      geometry.tris.append(Int32(vp2 * NS + 1))
      geometry.tris.append(Int32(vp1 * NS + 1))
      k.nTri += 1
    }
  }
}

enum ConcaveHullRegistration {
  static let maker: BrushFactory.Maker? = { desc, xf, color, sizePS, seed, mode in
    ConcaveHullBrush(desc: desc, xf: xf, color: color, sizePS: sizePS, seed: seed, mode: mode)
  }
}
