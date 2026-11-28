// Copyright 2026 100visionapps. Portions derived from Tilt Brush, Copyright 2020 Google LLC.
// Licensed under the Apache License, Version 2.0. See LICENSE and NOTICE.
//
// Port of Assets/Scripts/Brushes/GeometryBrush.cs: knot-list based brushes (Flat, Tube,
// Spray, LifetimeSpray, GeniusParticles, Hull...). Geometry is a pure function of the knot
// list, which is what lets Tilt Brush (and us) regenerate strokes from saved control points.

import Foundation
import simd
import PlumeMath
import BrushKit
import TiltFormat

open class GeometryBrush: BaseBrush {
  public struct Knot: Sendable {
    public var point: ControlPoint
    public var smoothedPos: Vec3
    public var smoothedPressure: Float = 0
    /// Distance from previous knot (local space).
    public var length: Float = 0
    public var qFrame: Quat = .identity
    public var nRight: Vec3 = .zero
    public var nSurface: Vec3 = .zero
    public var iTri: Int = 0
    /// UInt16 in Tilt Brush; Int here (the 0xfffe limit is enforced by isOutOfVerts).
    public var iVert: Int = 0
    public var nTri: Int = 0
    public var nVert: Int = 0
    public var startsGeometry = false
    public var endsGeometry = false

    public init(point: ControlPoint, smoothedPos: Vec3) {
      self.point = point
      self.smoothedPos = smoothedPos
    }

    public var hasGeometry: Bool { nVert > 0 }
    public var frame: Quat? { hasGeometry ? qFrame : nil }
  }

  static let kPressureSmoothWindowMeters_PS: Float = 0.20

  public var upperBoundVertsPerKnot: Int
  public var doubleSided: Bool
  public let smoothPositions: Bool
  public var m11Compatibility: Bool
  public let softVertexLimit = 9000
  /// 1 = single-sided, 2 = double-sided (every vertex/triangle is duplicated).
  public var NS: Int
  public var knots: [Knot] = []
  public var geometry: GeometryPool
  public var firstChangedControlPoint: Int?

  public var numVerts: Int { geometry.vertices.count }
  public var numTris: Int { geometry.tris.count }

  public init(desc: BrushDescriptor, canBatch: Bool, upperBoundVertsPerKnot: Int, doubleSided: Bool,
              smoothPositions: Bool = true, layout: VertexLayout,
              xf: TrTransform, color: SIMD4<Float>, sizePS: Float, seed: Int32, mode: BrushMode) {
    self.doubleSided = doubleSided
    self.NS = doubleSided ? 2 : 1
    self.upperBoundVertsPerKnot = NS * upperBoundVertsPerKnot
    self.smoothPositions = smoothPositions
    self.m11Compatibility = desc.m11Compatibility
    self.geometry = GeometryPool(layout: layout)
    super.init(desc: desc, canBatch: canBatch, xf: xf, color: color, sizePS: sizePS, seed: seed, mode: mode)
    // GeometryBrush.InitBrush
    let knot = Knot(point: ControlPoint(position: xf.translation, orientation: xf.rotation, pressure: 1),
                    smoothedPos: xf.translation)
    knots = [knot, knot]
  }

  /// Subclasses regenerate geometry starting at knot `iKnot`.
  open func controlPointsChanged(_ iKnot: Int) { fatalError("subclass must implement controlPointsChanged") }

  open func distanceFromKnot(_ knotIndex: Int, _ pos: Vec3) -> Float {
    simd_length(pos - knots[knotIndex].point.position)
  }

  open override func alwaysRebuildPreviewBrush() -> Bool { true }
  open override func numUsedVerts() -> Int { numVerts }

  open override func isOutOfVerts() -> Bool {
    let lastValidIndex = 0xfffe
    return (numUsedVerts() + upperBoundVertsPerKnot) - 1 > lastValidIndex
  }

  open override func shouldCurrentLineEnd() -> Bool { isOutOfVerts() || numVerts > softVertexLimit }
  open override func shouldDiscard() -> Bool { numUsedVerts() <= 0 }

  open override func resetBrushForPreview(_ localPointerXf: TrTransform) {
    super.resetBrushForPreview(localPointerXf)
    let knot = Knot(point: ControlPoint(position: localPointerXf.translation,
                                        orientation: localPointerXf.rotation, pressure: 1),
                    smoothedPos: localPointerXf.translation)
    knots = [knot, knot]
  }

  /// GeometryBrush.SetDoubleSided.
  public func setDoubleSided(_ renderBackfaces: Bool) {
    if renderBackfaces && !doubleSided {
      doubleSided = true
      NS *= 2
      upperBoundVertsPerKnot *= 2
    } else if !renderBackfaces && doubleSided {
      doubleSided = false
      NS /= 2
      upperBoundVertsPerKnot /= 2
    }
  }

  open override func applyChangesToVisuals() {
    guard geometry.verifySizes() else { return }
    if let first = firstChangedControlPoint {
      controlPointsChanged(first)
      firstChangedControlPoint = nil
    }
  }

  open override func finalizeBatchedBrush() -> GeometryPool { geometry }
  open override var currentGeometry: GeometryPool? { geometry }

  open override func updatePositionImpl(pos: Vec3, ori: Quat, pressure: Float) -> Bool {
    precondition(knots.count >= 2)
    let iUpdate = knots.count - 1
    var updated = knots[iUpdate]
    updated.point.position = pos
    updated.point.orientation = ori
    updated.point.pressure = pressure
    updated.point.timestampMs = UInt32(clamping: Int64(sketchTime() * 1000))
    updated.smoothedPos = pos

    if iUpdate < 2 {
      // Retroactively update the 0th knot's pressure.
      let initialPressure: Float = m11Compatibility || previewMode ? 0 : pressure
      knots[0].point.pressure = initialPressure
      knots[0].smoothedPressure = initialPressure
    } else if smoothPositions {
      let v0 = knots[iUpdate - 2].point.position
      let v1 = knots[iUpdate - 1].point.position
      knots[iUpdate - 1].smoothedPos = (v0 + 2 * v1 + pos) / 4
    }

    if smoothPositions {
      applySmoothing(prev: knots[iUpdate - 1], next: &updated)
    } else {
      updated.smoothedPressure = updated.point.pressure
    }
    knots[iUpdate] = updated

    firstChangedControlPoint = min(firstChangedControlPoint ?? iUpdate, iUpdate)

    let lastLength = distanceFromKnot(iUpdate - 1, updated.point.position)
    let keep = lastLength > spawnInterval(pressure01: updated.smoothedPressure)
    if keep {
      var dupe = updated
      dupe.iVert = updated.iVert + updated.nVert
      dupe.nVert = 0
      dupe.iTri = updated.iTri + updated.nTri
      dupe.nTri = 0
      knots.append(dupe)
    }
    return keep
  }

  // MARK: Geometry helpers (SetTri/SetVert/... with double-sided duplication)

  public final func setTri(_ iTri: Int, _ iVert: Int, _ tp: Int, _ vp0: Int, _ vp1: Int, _ vp2: Int) {
    let i = (iTri + tp * NS) * 3
    geometry.tris[i] = Int32(iVert + vp0 * NS)
    geometry.tris[i + 1] = Int32(iVert + vp1 * NS)
    geometry.tris[i + 2] = Int32(iVert + vp2 * NS)
    if doubleSided {
      geometry.tris[i + 3] = Int32(iVert + vp2 * NS + 1)
      geometry.tris[i + 4] = Int32(iVert + vp1 * NS + 1)
      geometry.tris[i + 5] = Int32(iVert + vp0 * NS + 1)
    }
  }

  public final func setVert(_ iVert: Int, _ vp: Int, _ v: Vec3, _ n: Vec3, _ c: SIMD4<UInt8>, _ alpha: Float) {
    var c = c
    c.w = UInt8(clamping: Int(alpha * 255))  // C#: (byte)(alpha * 255)
    let i = iVert + vp * NS
    geometry.vertices[i] = v
    geometry.normals[i] = n
    geometry.colors[i] = c
    if doubleSided {
      geometry.vertices[i + 1] = v
      geometry.normals[i + 1] = -n
      geometry.colors[i + 1] = c
    }
  }

  public final func setUv0(_ iVert: Int, _ vp: Int, _ data: Vec2) {
    setUv0(iVert, vp, Vec4(data.x, data.y, 0, 0))
  }

  public final func setUv0(_ iVert: Int, _ vp: Int, _ data: Vec4) {
    let i = iVert + vp * NS
    geometry.texcoord0[i] = data
    if doubleSided { geometry.texcoord0[i + 1] = data }
  }

  public final func setUv1(_ iVert: Int, _ vp: Int, _ data: Vec3) {
    setUv1(iVert, vp, Vec4(data, 0))
  }

  public final func setUv1(_ iVert: Int, _ vp: Int, _ data: Vec4) {
    let i = iVert + vp * NS
    geometry.texcoord1[i] = data
    if doubleSided { geometry.texcoord1[i + 1] = data }
  }

  public final func setTangent(_ iVert: Int, _ vp: Int, _ tangent: Vec3, w: Float = 1) {
    let i = iVert + vp * NS
    let normal = geometry.normals[i]
    let ortho = (tangent - simd_dot(tangent, normal) * normal).unityNormalized
    geometry.tangents[i] = Vec4(ortho, w)
    if doubleSided { geometry.tangents[i + 1] = Vec4(ortho, -w) }
  }

  /// Sizes the geometry arrays to exactly the last knot's extent.
  public final func resizeGeometry() {
    let k = knots[knots.count - 1]
    geometry.numVerts = k.iVert + k.nVert
    geometry.setTriIndexCount((k.iTri + k.nTri) * 3)
  }

  /// GeometryBrush.RemoveInitialKnots.
  public final func removeInitialKnots(_ knotsToShift: Int) {
    guard knotsToShift > 0 else { return }
    knots.removeFirst(knotsToShift)
    if let f = firstChangedControlPoint { firstChangedControlPoint = max(f - knotsToShift, 1) }
    let vertShift = knots[0].iVert + knots[0].nVert
    let triShift = knots[0].iTri + knots[0].nTri
    knots[0].iVert = 0; knots[0].nVert = 0; knots[0].iTri = 0; knots[0].nTri = 0
    for k in 1 ..< knots.count {
      knots[k].iVert -= vertShift
      knots[k].iTri -= triShift
    }
    geometry.shiftForward(verts: vertShift, tris: triShift * 3)
  }

  /// GeometryBrush.BruteForceRecomputeTangents.
  public final func bruteForceRecomputeTangents(fromKnot iKnot0: Int, uvs: [Vec2]) {
    var i = knots[iKnot0].iTri * 3
    while i < geometry.tris.count {
      let iv0 = Int(geometry.tris[i]), iv1 = Int(geometry.tris[i + 1]), iv2 = Int(geometry.tris[i + 2])
      let st = BaseBrush.computeST(geometry.vertices, uvs, base: 0, iv0, iv1, iv2)
      setTangent(0, iv0, st.s)
      setTangent(0, iv1, st.s)
      setTangent(0, iv2, st.s)
      i += 3
    }
  }

  /// GeometryBrush.ApplySmoothing: exponential pressure smoothing by distance.
  public final func applySmoothing(prev: Knot, next: inout Knot) {
    let distance = simd_distance(prev.point.position, next.point.position)
    let windowPS: Float = m11Compatibility ? 0.1 : Self.kPressureSmoothWindowMeters_PS
    let window = windowPS * TBUnits.metersToUnits * POINTER_TO_LOCAL
    // Unity Mathf.Pow evaluates in double precision.
    let k = Float(Foundation.pow(0.1 as Double, Double(distance / window)))
    next.smoothedPressure = k * prev.smoothedPressure + (1 - k) * next.point.pressure
  }

  /// Debug invariant check (GeometryBrush.CheckKnotInvariants).
  public final func knotInvariantsHold() -> Bool {
    guard let k0 = knots.first, k0.iTri == 0, k0.iVert == 0, k0.nTri == 0, k0.nVert == 0 else { return false }
    for i in 1 ..< knots.count {
      let prev = knots[i - 1], cur = knots[i]
      if !(prev.iTri <= cur.iTri && cur.iTri <= prev.iTri + prev.nTri && cur.iTri + cur.nTri >= prev.iTri + prev.nTri) { return false }
      if !(prev.iVert <= cur.iVert && cur.iVert <= prev.iVert + prev.nVert && cur.iVert + cur.nVert >= prev.iVert + prev.nVert) { return false }
    }
    return true
  }
}
