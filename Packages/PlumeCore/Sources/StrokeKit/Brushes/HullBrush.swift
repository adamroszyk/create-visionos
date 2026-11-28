// Copyright 2026 100visionapps. Portions derived from Tilt Brush, Copyright 2020 Google LLC.
// Licensed under the Apache License, Version 2.0. See LICENSE and NOTICE.
//
// Port of Assets/Scripts/Brushes/HullBrush.cs (MatteHull, ShinyHull, UnlitHull, DiamondHull).
// The whole stroke is one convex hull of points derived from every knot. It is rebuilt
// from scratch on every pass and its geometry is attached to knot 1. MIConvexHull is
// replaced by ConvexHull3 (see that file for the conventions kept).
//
// Simplification (m_SimplifyMode). Every shipping prefab uses 0 = Disabled: each pass hulls
// the inputs with the 1e-6 m tolerance only, and m_Simplification_PS (0.001) is never read.
// The other modes are ported as written but are not used by any catalogued brush:
// - SimplifyAtEnd re-hulls once in finalizeBatchedBrush with tolerance m_Simplification_PS
//   and keeps only the surviving points. It is a pure function of the inputs at finalize,
//   so reloads agree with each other, but a live stroke (inputs pruned by interior
//   tracking) can differ from its reload.
// - SimplifyInteractively runs on every pass that records interior points and
//   permanently drops points, so the result depends on input timing. Tilt Brush flags it
//   as nondeterministic.

import simd
import PlumeMath
import BrushKit
import TiltFormat

public final class HullBrush: GeometryBrush {
  static let kToleranceMeters_PS: Double = 1e-6

  // Do not change these numbers; they are linked to determinism.
  static let kVerticesPerKnot_Point = 1
  static let kVerticesPerKnot_Tetrahedron = 4
  static let kDirectedSphereRingPoints = 4
  static let kDirectedSphereRings = 2
  static let kDirectedSphereRingAngleDegrees: Float = 45
  static let kVerticesPerKnot_DirectedSphere = 1 + kDirectedSphereRingPoints * kDirectedSphereRings

  /// HullBrush.KnotConversion (serialized raw values).
  public enum KnotConversion: Int, Sendable {
    case point = 0, tetrahedron = 1, directedSphere = 2
  }

  /// HullBrush.SimplifyMode (serialized raw values). See the file header.
  public enum SimplifyMode: Int, Sendable {
    case disabled = 0, simplifyAtEnd = 1, simplifyInteractively = 2
  }

  /// PlatformConfig.HullBrushMaxKnots / HullBrushMaxVertInputs. Only used to end a live
  /// stroke (ShouldCurrentLineEnd), never on load.
  public struct Limits: Sendable, Equatable {
    public var maxKnots: Int
    public var maxVertInputs: Int
    public init(maxKnots: Int, maxVertInputs: Int) {
      self.maxKnots = maxKnots
      self.maxVertInputs = maxVertInputs
    }
    /// PlatformConfigPC.asset.
    public static let pc = Limits(maxKnots: 6000, maxVertInputs: 2500)
    /// PlatformConfigMobile.asset.
    public static let mobile = Limits(maxKnots: 900, maxVertInputs: 400)
  }

  /// HullBrush.Vertex: one hull input point.
  struct HullVertex {
    var position: SIMD3<Double>
    /// If set, this point is proven never to be on the hull and is no longer hulled.
    var definitelyInterior = false

    init(_ v: Vec3) {
      position = SIMD3<Double>(v)
    }
  }

  public let faceted: Bool
  public let trackInterior: Bool
  /// nil for an unknown serialized value (Tilt Brush then creates no hull input at all).
  public let knotConversion: KnotConversion?
  /// Pointer-space meters; only read by the simplify modes.
  public let simplificationPS: Float
  public let simplifyMode: SimplifyMode
  public var limits: Limits = .pc
  /// PointerManager.StraightEdgeModeEnabled (straight edge suppresses simplification).
  public var straightEdgeModeEnabled = false

  /// Hull inputs; knot k owns [k * numVerticesPerKnot, (k + 1) * numVerticesPerKnot).
  var allVertices: [HullVertex] = []

  public init(desc: BrushDescriptor, xf: TrTransform, color: SIMD4<Float>, sizePS: Float,
              seed: Int32, mode: BrushMode) {
    let cfg: GeometryConfig.Hull
    if case .hull(let h) = desc.geometryConfig { cfg = h } else { cfg = GeometryConfig.Hull() }
    faceted = cfg.faceted
    trackInterior = cfg.trackInterior
    knotConversion = KnotConversion(rawValue: cfg.knotConversion)
    simplificationPS = cfg.simplificationPS
    simplifyMode = SimplifyMode(rawValue: cfg.simplifyMode) ?? .disabled
    super.init(desc: desc, canBatch: true, upperBoundVertsPerKnot: 1, doubleSided: false,
               layout: Self.makeVertexLayout(), xf: xf, color: color, sizePS: sizePS, seed: seed, mode: mode)
    // HullBrush.InitBrush
    setDoubleSided(desc.renderBackfaces)
    createVerticesFromKnots(0)
  }

  static func makeVertexLayout() -> VertexLayout {
    var layout = VertexLayout()
    layout.useColors = true
    layout.useNormals = true
    layout.useTangents = false
    layout.texcoord0 = TexcoordInfo(size: 3, semantic: .xyIsUvZIsDistance)
    return layout
  }

  // MARK: GeometryBrush API

  public override var vertexLayout: VertexLayout { Self.makeVertexLayout() }

  public override func shouldCurrentLineEnd() -> Bool {
    // For Hull Brush the limiting factor is the number of points sent to the hull generator.
    var hullInputSize = 0
    for v in allVertices where !v.definitelyInterior { hullInputSize += 1 }
    return knots.count > limits.maxKnots
      || hullInputSize > limits.maxVertInputs
      || super.shouldCurrentLineEnd()
  }

  public override func spawnInterval(pressure01: Float) -> Float {
    (desc.solidMinLengthMeters ?? 0.002) * POINTER_TO_LOCAL * TBUnits.metersToUnits
  }

  public override func controlPointsChanged(_ iKnot0: Int) {
    onChangedFrameKnots(iKnot0)
    createVerticesFromKnots(iKnot0)
    onChangedMakeGeometry()
  }

  public override func resetBrushForPreview(_ localPointerXf: TrTransform) {
    super.resetBrushForPreview(localPointerXf)
    createVerticesFromKnots(0)
  }

  public override func finalizeBatchedBrush() -> GeometryPool {
    if simplifyMode == .simplifyAtEnd {
      onChangedMakeGeometry(isEnd: true)
    }
    return super.finalizeBatchedBrush()
  }

  // MARK: Internals

  func resizeVertices(_ desired: Int) {
    if allVertices.count > desired {
      allVertices.removeLast(allVertices.count - desired)
    } else if allVertices.count < desired {
      allVertices.append(contentsOf: repeatElement(HullVertex(.zero), count: desired - allVertices.count))
    }
  }

  func onChangedFrameKnots(_ iKnot0: Int) {
    var prev = knots[iKnot0 - 1]
    for iKnot in iKnot0 ..< knots.count {
      var cur = knots[iKnot]
      let vMove = cur.point.position - prev.point.position
      let frame = BaseBrush.computeSurfaceFrameNew(preferredRight: prev.nRight, nMove: vMove.unityNormalized,
                                                   ori: cur.point.orientation)
      cur.nRight = frame.nRight
      cur.nSurface = frame.nNormal
      knots[iKnot] = cur
      prev = cur
    }
  }

  var numVerticesPerKnot: Int {
    switch knotConversion {
    case .point: return Self.kVerticesPerKnot_Point
    case .tetrahedron: return Self.kVerticesPerKnot_Tetrahedron
    case .directedSphere: return Self.kVerticesPerKnot_DirectedSphere
    case nil: return 0
    }
  }

  /// Creates hull inputs for knots >= iKnot0 (resets their interior flags).
  func createVerticesFromKnots(_ iKnot0: Int) {
    let verticesPerKnot = numVerticesPerKnot
    resizeVertices(knots.count * verticesPerKnot)
    switch knotConversion {
    case .point:
      for iKnot in iKnot0 ..< knots.count {
        allVertices[iKnot] = HullVertex(knots[iKnot].point.position)
      }

    case .tetrahedron:
      // Tetrahedron inscribed in a cube of "radius" BaseSize: halfwidth = BaseSize / sqrt(3).
      // Tilt Brush uses the pointer-space size here (not pressure, not P2L); kept as is.
      let hw = baseSizePS / Float(3).squareRoot()
      for iKnot in iKnot0 ..< knots.count {
        let p = knots[iKnot].point.position
        let iv0 = iKnot * verticesPerKnot
        allVertices[iv0 + 0] = HullVertex(p + Vec3(-hw, -hw, -hw))
        allVertices[iv0 + 1] = HullVertex(p + Vec3(+hw, +hw, -hw))
        allVertices[iv0 + 2] = HullVertex(p + Vec3(+hw, -hw, +hw))
        allVertices[iv0 + 3] = HullVertex(p + Vec3(-hw, +hw, +hw))
      }

    case .directedSphere:
      // A tip point plus rings around the direction of motion (a cap of a sphere).
      for iKnot in iKnot0 ..< knots.count {
        let center = knots[iKnot].point.position
        if iKnot == 0 {
          // For indexing simplicity, put them all in the same place.
          for i in 0 ..< verticesPerKnot { allVertices[i] = HullVertex(center) }
          continue
        }
        let pressure = previewMode ? knots[iKnot].smoothedPressure : knots[iKnot].point.pressure
        let radius = pressuredSize(pressure) * 0.5
        let iv0 = iKnot * verticesPerKnot
        let dir = (center - knots[iKnot - 1].point.position).unityNormalized
        let ortho = knots[iKnot].nRight
        var p = dir * radius

        // One point at the tip...
        allVertices[iv0 + 0] = HullVertex(center + p)

        // ...and rings around it. phi is the angle with dir; theta the angle around the ring.
        let qPhi = Quat.angleAxis(degrees: Self.kDirectedSphereRingAngleDegrees, axis: ortho)
        let qHalfTheta = Quat.angleAxis(degrees: 360 / Float(Self.kDirectedSphereRingPoints) / 2, axis: dir)
        let qTheta = qHalfTheta * qHalfTheta
        for iRing in 0 ..< Self.kDirectedSphereRings {
          p = qPhi.rotate(p)
          for i in 0 ..< Self.kDirectedSphereRingPoints {
            allVertices[iv0 + 1 + iRing * Self.kDirectedSphereRingPoints + i] = HullVertex(center + p)
            p = qTheta.rotate(p)
          }
        }
      }

    case nil:
      break
    }
  }

  func onChangedMakeGeometry(isEnd: Bool = false) {
    // Interior tracking (see HullBrush.cs for the full argument): "not on the hull" can only
    // be trusted when every hulled knot is a keeper. GeometryBrush duplicates a knot when it
    // keeps it, so if the last two knots are equal (Unity's approximate ==) the last one is
    // dropped from the input; its duplicate keeps the hull unchanged. This temporarily
    // breaks the knots * verticesPerKnot invariant until the next resizeVertices.
    var recordInterior = false
    if trackInterior && knots.count >= 2 {
      let last = knots.count - 1
      if unityVector3Equals(knots[last].point.position, knots[last - 1].point.position) {
        recordInterior = true
        allVertices.removeLast(min(numVerticesPerKnot, allVertices.count))
      }
    }

    // Don't hull the points proven never to be on the hull.
    let input = allVertices.indices.filter { !allVertices[$0].definitelyInterior }
    let positions = input.map { allVertices[$0].position }

    // Clear geometry; it is recreated from scratch and attached to knot 1.
    var knot = knots[1]
    knot.iVert = 0
    knot.nVert = 0
    knot.iTri = 0
    knot.nTri = 0
    geometry.numVerts = 0
    geometry.setTriIndexCount(0)

    let simplify = !straightEdgeModeEnabled &&
      ((isEnd && simplifyMode == .simplifyAtEnd) ||
       (!isEnd && simplifyMode == .simplifyInteractively && recordInterior))

    if let hull = createHull(positions, enableSimplify: simplify) {
      if recordInterior {
        for i in input { allVertices[i].definitelyInterior = true }
        for p in hull.points { allVertices[input[p]].definitelyInterior = false }
      }
      if faceted {
        createFacetedGeometry(&knot, hull, positions)
      } else {
        createSmoothGeometry(&knot, hull, positions)
      }
    }

    knots[1] = knot
  }

  /// Hull of `input` (indices in the result refer to `input`), or nil if it is degenerate.
  func createHull(_ input: [SIMD3<Double>], enableSimplify: Bool) -> ConvexHull3? {
    if input.count < 3 { return nil }
    let localScale = Double(TBUnits.metersToUnits) * Double(POINTER_TO_LOCAL)
    if simplificationPS > 0 && enableSimplify {
      // Abuses the tolerance to strip points; that hull is sometimes nonmanifold, so only
      // its points are kept.
      guard let simple = ConvexHull3.compute(input, tolerance: Double(simplificationPS) * localScale) else { return nil }
      let subset = simple.points
      guard let hull = ConvexHull3.compute(subset.map { input[$0] }, tolerance: Self.kToleranceMeters_PS * localScale) else {
        return nil
      }
      return hull.remapped(through: subset)
    }
    return ConvexHull3.compute(input, tolerance: Self.kToleranceMeters_PS * localScale)
  }

  /// Geometry pool is empty: one vertex per face corner, with the face normal.
  func createFacetedGeometry(_ knot: inout Knot, _ hull: ConvexHull3, _ positions: [SIMD3<Double>]) {
    for face in hull.faces {
      // Index of a vertex pair, not a vertex.
      let v0 = geometry.vertices.count / NS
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

  /// Geometry pool is empty: shared vertices in hull.points order, angle-weighted normals.
  func createSmoothGeometry(_ knot: inout Knot, _ hull: ConvexHull3, _ positions: [SIMD3<Double>]) {
    var tempIndex = [Int](repeating: -1, count: positions.count)
    var tempNormal = [Vec3](repeating: .zero, count: positions.count)
    for (i, p) in hull.points.enumerated() { tempIndex[p] = i }

    for face in hull.faces {
      accumulateAngleWeightedNormal(face, positions, &tempNormal)
      let vs = face.vertices
      appendTri(&knot, tempIndex[vs[0]], tempIndex[vs[1]], tempIndex[vs[2]])
    }

    for p in hull.points {
      appendVert(&knot, Vec3(positions[p]), tempNormal[p].unityNormalized)
    }
  }

  func appendVert(_ k: inout Knot, _ v: Vec3, _ n: Vec3) {
    assert(k.iVert + k.nVert == geometry.vertices.count)
    let uv = Vec4(0, 0, baseSizePS, 0)
    geometry.vertices.append(v)
    geometry.normals.append(n)
    geometry.colors.append(color)
    geometry.texcoord0.append(uv)
    k.nVert += 1
    if doubleSided {
      geometry.vertices.append(v)
      geometry.normals.append(-n)
      geometry.colors.append(color)
      geometry.texcoord0.append(uv)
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

// MARK: - Shared hull-brush helpers

/// Unity `Vector3 ==`: squared distance below kEpsilon^2 (1e-5 squared, in float).
@inline(__always)
func unityVector3Equals(_ a: Vec3, _ b: Vec3) -> Bool {
  let kEpsilon: Float = 1e-5
  return simd_length_squared(a - b) < kEpsilon * kEpsilon
}

/// Adds this face's normal to each of its corners, weighted by the corner angle in degrees
/// (Vector3.Angle on float positions, as in Tilt Brush).
func accumulateAngleWeightedNormal(_ face: ConvexHull3.Face, _ positions: [SIMD3<Double>],
                                   _ tempNormal: inout [Vec3]) {
  let normal = Vec3(face.normal)
  let vs = face.vertices
  let nv = 3
  for iv in 0 ..< nv {
    let vprev = Vec3(positions[vs[(iv - 1 + nv) % nv]])
    let vnext = Vec3(positions[vs[(iv + 1) % nv]])
    let vcur = Vec3(positions[vs[iv]])
    let angle = BrushMath.vectorAngle(vprev - vcur, vnext - vcur)
    tempNormal[vs[iv]] += normal * angle
  }
}

extension ConvexHull3 {
  /// Re-indexes a hull computed on a subset: input index i becomes map[i].
  func remapped(through map: [Int]) -> ConvexHull3 {
    ConvexHull3(faces: faces.map { Face(vertices: SIMD3(map[$0.vertices.x], map[$0.vertices.y], map[$0.vertices.z]),
                                        normal: $0.normal) },
                points: points.map { map[$0] })
  }
}

enum HullRegistration {
  static let maker: BrushFactory.Maker? = { desc, xf, color, sizePS, seed, mode in
    HullBrush(desc: desc, xf: xf, color: color, sizePS: sizePS, seed: seed, mode: mode)
  }
}
