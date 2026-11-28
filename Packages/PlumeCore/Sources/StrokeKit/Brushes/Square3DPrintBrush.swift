// Copyright 2026 100visionapps. Portions derived from Tilt Brush, Copyright 2020 Google LLC.
// Licensed under the Apache License, Version 2.0. See LICENSE and NOTICE.
//
// Port of Assets/Scripts/Brushes/Square3DPrintBrush.cs ("3D Printing Brush"): a manifold,
// 3D printable "tube" with a rounded square cross section. The square is the pointer's
// indicator plane (oriented towards the stroke direction), so the pointer's right and
// forward axes, not the stroke curvature, give the width and thickness.
//
// The brush generates no normals, uvs or tangents (the FlatLit shader derives per-triangle
// normals), only positions and colours.

import Foundation
import simd
import PlumeMath
import BrushKit

enum Square3DPrintRegistration {
  static let maker: BrushFactory.Maker? = { desc, xf, color, sizePS, seed, mode in
    Square3DPrintBrush(desc: desc, xf: xf, color: color, sizePS: sizePS, seed: seed, mode: mode)
  }
}

/// Unity's Mathf transcendentals evaluate in double precision and round to float; Sign(0) is +1.
private enum PrintMathf {
  @inline(__always) static func sin(_ f: Float) -> Float { Float(Foundation.sin(Double(f))) }
  @inline(__always) static func cos(_ f: Float) -> Float { Float(Foundation.cos(Double(f))) }
  @inline(__always) static func sign(_ f: Float) -> Float { f >= 0 ? 1 : -1 }
}

public final class Square3DPrintBrush: GeometryBrush {
  static let kRingDenseDistanceMeters_LS: Float = 0.005
  static let kRingSparseDistanceMeters_LS: Float = 0.1
  static let kMaxCapForwardRatio: Float = 0.01
  static let kMinDistKnotsMeters_LS: Float = 0.003
  static let kSwingBreakValue: Float = 0.940            // 20 degrees
  static let kTwistBreakValue: Float = 0.940            // 20 degrees
  static let kIndicatorPlaneBreakValue: Float = 0.0087  // 89.5 degrees
  static let kNumCapVerts = 4
  static let kMaxBevelVerts = 10

  /// Defaults defined as a reminder of brush's capabilities
  static let kDefaultThickness: Float = 0.2  // Unused, thickness substituted with size (square CS)
  static let kDefaultBevelSize: Float = 0.01
  static let kDefaultBevelVerts = 2
  static let kDefaultTesselation: Float = 1
  static let kDefaultTransparency: UInt8 = 255

  /// bevelRatio is the ratio of the distance to the inset edge from the origin and the distance
  /// to the outer edge from the origin, in either the rt or up direction.
  /// bevelRatio is a float in [0, 1]
  /// bevel size increases as bevelRatio decreases,
  /// bevelRatio = 0 produces a diamond, bevelRatio = 1 produces no bevel, a rect
  private var bevelRatio: Float = 0.99
  /// Controls smoothness; must be in [1, kMaxBevelVerts]
  private var bevelVerts = 2
  private var vertsPerRing: Int { 4 * bevelVerts }
  /// Interpolation parameter between large and small ring distances in [0,1].
  /// Higher tessellation means denser geometry and vice versa.
  private var tessellation: Float = 1
  /// Alpha value of color assigned to vertices.
  private var transparency: UInt8 = 255
  /// Should be used only for debugging purposes.
  public let debugShowSurfaceOrientation: Bool

  /*
  FIGURE 1 - Elements of a stroke

  Take "n" as "bevelVerts" and "*" as symbolically denoting the vertices in
  a bevel. Strokes are comprised of 4n-vert rings and 4-vert caps as seen below.
  Their vertex numberings increase clockwise wrt stroke fwd direction.
                ________________
  [i+2n, i+3n) *                * [i+3n, i+4n)   j+2 .____________. j+3
              |                  |                   |            |
              |                  |               j+1.|____________|.j+0
  [i+1n, i+2n) *________________* [i+0n, i+1n)

  FIGURE 2 - Knot element combinations

  A knot will have one of the following combinations of rings and caps added to it.
    - no triangles are shared between knots.
    - when start is true, flip must be false. (those cases where flip is true are omitted)

  CASE    CONDITION                 KNOT'S ELEMENTS
   1   |    start, !end, !flip   |   cap  --> ring --> ring
   2   |    start,  end, !flip   |   cap  --> ring --> ring --> cap
   3   |   !start, !end, !flip   |   ring --> ring
   4   |   !start,  end, !flip   |   ring --> cap
   5   |   !start, !end,  flip   |   ring --> ring --> ring
   6   |   !start,  end,  flip   |   ring --> ring --> ring --> cap
  */

  /// Set of vectors used to define the geometry in a knot.
  private struct GeometryBasis {
    /// Unit vector in direction of stroke fwd
    let nStrokeTangent: Vec3

    /// true if stroke tangent direction and indicator plane normal are in the
    /// "same general direction", or heuristically, closer to parallel then anti-parallel.
    let strokeInlineWithPlaneNormal: Bool

    // This knot's geometry is defined by three vectors (width, thickness, csnormal) that are:
    //  - unit length
    //  - orthogonal to each other
    //  - oriented such that "width cross thickness = csnormal" (rh cross product)

    /// Orthogonal to cross section, towards (in "same general direction" as) strokeTangent
    let nCrossSectionNormal: Vec3
    /// Lies in cross section, defines direction of width, parallel to knot's m_Orient right
    let nCrossSectionTangentWidth: Vec3
    /// Lies in cross section, defines direction of thickness
    let nCrossSectionTangentThickness: Vec3

    let widthVectorToEdge: Vec3       // Centre to edge in dir of width
    let thicknessVectorToEdge: Vec3   // Centre to edge in dir of thickness
    let widthVectorToBevel: Vec3      // Centre to inset edge in dir of width
    let thicknessVectorToBevel: Vec3  // Centre to inset edge in dir of thickness
    let capNormalOffset: Vec3         // Cap offset in dir of cross section normal

    init(_ knot: Knot, _ brushInfo: Square3DPrintBrush, manuallySetStrokeTangent: Vec3? = nil) {
      nStrokeTangent = manuallySetStrokeTangent ?? knot.qFrame.rotate(.unityForward)

      // Indicator Plane is defined by tangents m_Orient-rt, m_Orient-fwd w/ normal m_Orient-up.
      let indicatorPlaneTangentRt = knot.point.orientation.rotate(.unityRight)
      let indicatorPlaneTangentFwd = knot.point.orientation.rotate(.unityForward)
      let indicatorPlaneNormal = knot.point.orientation.rotate(.unityUp)

      strokeInlineWithPlaneNormal = simd_dot(nStrokeTangent, indicatorPlaneNormal) > 0

      // The stroke cross section occupies the same area as the indicator plane but is oriented
      // towards (is in "same general direction" as) the strokeTangent.
      if strokeInlineWithPlaneNormal {
        nCrossSectionNormal = indicatorPlaneNormal
        nCrossSectionTangentWidth = indicatorPlaneTangentRt
        nCrossSectionTangentThickness = -indicatorPlaneTangentFwd  // rh system
      } else {
        nCrossSectionNormal = -indicatorPlaneNormal
        nCrossSectionTangentWidth = indicatorPlaneTangentRt
        nCrossSectionTangentThickness = indicatorPlaneTangentFwd
      }

      let halfWidth = brushInfo.pressuredSize(knot.smoothedPressure) * 0.5
      let halfThickness = brushInfo.pressuredSize(knot.smoothedPressure) * 0.5

      widthVectorToEdge = halfWidth * nCrossSectionTangentWidth
      widthVectorToBevel = widthVectorToEdge * brushInfo.bevelRatio
      thicknessVectorToEdge = halfThickness * nCrossSectionTangentThickness
      thicknessVectorToBevel = thicknessVectorToEdge * brushInfo.bevelRatio

      capNormalOffset = nStrokeTangent * min(1 - brushInfo.bevelRatio, Square3DPrintBrush.kMaxCapForwardRatio)
    }
  }

  public init(desc: BrushDescriptor, xf: TrTransform, color: SIMD4<Float>, sizePS: Float,
              seed: Int32, mode: BrushMode) {
    var debug = false
    if case .square3DPrint(let d) = desc.geometryConfig { debug = d }
    debugShowSurfaceOrientation = debug
    super.init(desc: desc, canBatch: true, upperBoundVertsPerKnot: 2 * 4 * Self.kMaxBevelVerts, doubleSided: false,
               layout: Self.makeVertexLayout(), xf: xf, color: color, sizePS: sizePS, seed: seed, mode: mode)
    // Square3DPrintBrush.InitBrush
    bevelRatio = 1 - Self.kDefaultBevelSize
    bevelVerts = Self.kDefaultBevelVerts
    tessellation = Self.kDefaultTesselation
    transparency = Self.kDefaultTransparency
  }

  // MARK: GeometryBrush API

  /// Custom layout based on TubeBrush's without UVs, normals or tangents.
  static func makeVertexLayout() -> VertexLayout {
    var l = VertexLayout()
    l.useColors = true
    l.useNormals = false
    l.useTangents = false
    l.texcoord0 = TexcoordInfo(size: 0)
    l.texcoord1 = TexcoordInfo(size: 0)
    return l
  }

  public override var vertexLayout: VertexLayout { Self.makeVertexLayout() }

  public override func controlPointsChanged(_ iKnot0: Int) {
    // Updating a control point affects geometry generated by previous knot (if there is any).
    // The HasGeometry check also keeps us from backing up past knot 0.
    var start = knots[iKnot0 - 1].hasGeometry ? iKnot0 - 1 : iKnot0

    // Frames knots, determines how much geometry each knot should get.
    if onChangedFrameKnots(start) {
      // If we were notified that the beginning knot turned into a break, step back a knot.
      // Note that OnChanged_MakeGeometry requires our specified knot has a previous.
      start = max(1, start - 1)
    }
    onChangedMakeGeometry(start)
    resizeGeometry()
  }

  func onChangedFrameKnots(_ iKnot0: Int) -> Bool {
    var initialKnotContainsBreak = false

    var prev = knots[iKnot0 - 1]
    for iKnot in iKnot0 ..< knots.count {
      var cur = knots[iKnot]

      let vStroke = cur.smoothedPos - prev.smoothedPos
      cur.length = vStroke.magnitude

      let prevPlaneNormal = prev.point.orientation.rotate(.unityUp)
      let prevPlaneTangent = prev.point.orientation.rotate(.unityRight)
      let curPlaneNormal = cur.point.orientation.rotate(.unityUp)
      let curPlaneTangent = cur.point.orientation.rotate(.unityRight)

      let curStrokeTangent = vStroke / cur.length

      // Measure of similarity between current stroke tangent and plane normal
      let curNormalStrokeAlignment = simd_dot(curStrokeTangent, curPlaneNormal)

      let inPlane = abs(curNormalStrokeAlignment) < Self.kIndicatorPlaneBreakValue
      let closeToPrev = cur.length < Self.kMinDistKnotsMeters_LS * TBUnits.metersToUnits
      var largeSwing = false  // Rotation around pointer forward/back axis
      var largeTwist = false  // Rotation around pointer up/down axis
      if prev.hasGeometry {
        // Decompose rotation from prev to cur knot as swing and twist
        largeSwing = simd_dot(prevPlaneNormal, curPlaneNormal) < Self.kSwingBreakValue
        largeTwist = simd_dot(prevPlaneTangent, curPlaneTangent) < Self.kTwistBreakValue
      }

      if largeSwing || largeTwist || closeToPrev || inPlane {
        if iKnot == iKnot0 {
          initialKnotContainsBreak = true
        }
        cur.qFrame = Quat(vector: .zero)
        cur.nRight = .zero
        cur.nSurface = .zero
        cur.nTri = 0
        cur.nVert = 0
      } else {
        // Purely used to store stroke-forward direction
        cur.qFrame = Quat.lookRotation(forward: curStrokeTangent)
        cur.nRight = .zero
        cur.nSurface = .zero
        cur.nTri = 1
        cur.nVert = 1
      }

      knots[iKnot] = cur
      prev = cur
    }
    return initialKnotContainsBreak
  }

  func onChangedMakeGeometry(_ iKnot0: Int) {
    color.w = transparency
    var prev = knots[iKnot0 - 1]

    for iKnot in iKnot0 ..< knots.count {
      var cur = knots[iKnot]
      cur.iTri = prev.iTri + prev.nTri
      cur.iVert = prev.iVert + prev.nVert

      if cur.hasGeometry {
        cur.nVert = 0
        cur.nTri = 0
        let curBasis = GeometryBasis(cur, self)

        let isStart = !prev.hasGeometry
        let isEnd = isPenultimate(iKnot)
        let isFlip = alignmentParityReverses(cur, prev)

        // Stroke starting, see CASE 1
        if isStart {
          let startCap = 0
          let ring0 = startCap + Self.kNumCapVerts

          // Add a start cap at the prev knot's pos
          addStartCapVerts(&cur, prev.smoothedPos, curBasis)
          addStartCapTris(&cur, startCap)

          // Add a ring at the prev knot's pos
          addRingVerts(&cur, prev.smoothedPos, curBasis)
          addCapToRingTris(&cur, ring0, startCap)

          // Add a ring at the cur knot's pos
          addRingVerts(&cur, cur.smoothedPos, curBasis)
          addMiddleRingTris(&cur, ring0)

          // Stroke starting and ending, see CASE 2
          if isEnd {
            let ring1 = ring0 + vertsPerRing
            let endCap = ring1 + vertsPerRing

            // Add an end cap at the cur knot's pos
            addEndCapVerts(&cur, cur.smoothedPos, curBasis)
            addCapToRingTris(&cur, ring1, endCap)
            addEndCapTris(&cur, endCap)
          }
        } else {  // !start
          let sharedRing = 0

          // Add a ring at the prev knot's pos, albeit virutally (by rewinding to last ring)
          cur.iVert -= vertsPerRing
          cur.nVert += vertsPerRing

          // Stroke continuing and flipping, see CASE 5
          if isFlip {
            let prevBasisCurStrokeTangent = GeometryBasis(prev, self, manuallySetStrokeTangent: curBasis.nStrokeTangent)

            // Close off end-face of approaching segment
            addRingFaceTris(&cur, sharedRing, true)

            // Add a degenerate ring at the prev knot's pos in the cur orientation
            addRingVerts(&cur, prev.smoothedPos, prevBasisCurStrokeTangent)
            let ring0 = sharedRing + vertsPerRing

            // Add a ring at the cur knot's pos in the cur orientation (a normal ring)
            addRingVerts(&cur, cur.smoothedPos, curBasis)
            addMiddleRingTris(&cur, ring0)

            // Stroke ending, see CASE 6
            if isEnd {
              let ring1 = ring0 + vertsPerRing
              let endCap = ring1 + vertsPerRing

              // Add an end cap at the cur knot's pos
              addEndCapVerts(&cur, cur.smoothedPos, curBasis)
              addCapToRingTris(&cur, ring1, endCap)
              addEndCapTris(&cur, endCap)
            }

            // Stroke continuing, see CASE 3
          } else {  // !flip

            // Add a ring at the cur knot's pos
            addRingVerts(&cur, cur.smoothedPos, curBasis)
            addMiddleRingTris(&cur, sharedRing)

            // Stroke ending, see CASE 4
            if isEnd {
              let ring0 = sharedRing + vertsPerRing
              let endCap = ring0 + vertsPerRing

              // Add an end cap at the cur knot's pos
              addEndCapVerts(&cur, cur.smoothedPos, curBasis)
              addCapToRingTris(&cur, ring0, endCap)
              addEndCapTris(&cur, endCap)
            }
          }
        }
      }
      knots[iKnot] = cur
      prev = cur
    }
  }

  // MARK: VERTS

  private func addStartCapVerts(_ cur: inout Knot, _ pos: Vec3, _ gb: GeometryBasis) {
    appendVertSquare(&cur, pos + gb.widthVectorToBevel - gb.thicknessVectorToBevel - gb.capNormalOffset, color)
    appendVertSquare(&cur, pos - gb.widthVectorToBevel - gb.thicknessVectorToBevel - gb.capNormalOffset, color)
    appendVertSquare(&cur, pos - gb.widthVectorToBevel + gb.thicknessVectorToBevel - gb.capNormalOffset, color)
    appendVertSquare(&cur, pos + gb.widthVectorToBevel + gb.thicknessVectorToBevel - gb.capNormalOffset, color)
  }

  private func addEndCapVerts(_ cur: inout Knot, _ pos: Vec3, _ gb: GeometryBasis) {
    appendVertSquare(&cur, pos + gb.widthVectorToBevel - gb.thicknessVectorToBevel + gb.capNormalOffset, color)
    appendVertSquare(&cur, pos - gb.widthVectorToBevel - gb.thicknessVectorToBevel + gb.capNormalOffset, color)
    appendVertSquare(&cur, pos - gb.widthVectorToBevel + gb.thicknessVectorToBevel + gb.capNormalOffset, color)
    appendVertSquare(&cur, pos + gb.widthVectorToBevel + gb.thicknessVectorToBevel + gb.capNormalOffset, color)
  }

  private func addRingVerts(_ cur: inout Knot, _ pos: Vec3, _ gb: GeometryBasis) {
    var c1 = color
    var c2 = color
    if debugShowSurfaceOrientation {
      c1 = unityColor32(SIMD4(0, 0, 1, 1))  // Color.blue
      c2 = unityColor32(SIMD4(1, 0, 0, 1))  // Color.red
    }
    addBevelVerts(&cur, pos, 360, 270, gb, c1)
    addBevelVerts(&cur, pos, 270, 180, gb, c1)
    addBevelVerts(&cur, pos, 180, 90, gb, c2)
    addBevelVerts(&cur, pos, 90, 0, gb, c2)
  }

  /// Adds vertices to a specified bevel (corner) based on number of bevelSegments
  private func addBevelVerts(_ cur: inout Knot, _ pos: Vec3, _ startAngle: Float, _ stopAngle: Float,
                             _ gb: GeometryBasis, _ c: SIMD4<UInt8>) {
    let midAngle = (startAngle + stopAngle) / 2
    let bevelOrigin = pos
      + PrintMathf.sign(PrintMathf.cos(midAngle * Mathf.deg2Rad)) * gb.widthVectorToBevel
      + PrintMathf.sign(PrintMathf.sin(midAngle * Mathf.deg2Rad)) * gb.thicknessVectorToBevel

    // Distance between outer and inset edges
    let rtInsetOuterDist = (gb.widthVectorToEdge - gb.widthVectorToBevel).magnitude
    let upInsetOuterDist = (gb.thicknessVectorToEdge - gb.thicknessVectorToBevel).magnitude

    for i in 0 ..< bevelVerts {
      let dt = 1 / Float(bevelVerts - 1)
      // in BevelVerts = 1 case, cannot place a vert at startAngle and stopAngle,
      // so opt for a single vert (angle-wise) equally between them.
      let t: Float = (bevelVerts == 1) ? 0.5 : Float(i) * dt
      let offset = Self.ellipseOffset(gb.nCrossSectionTangentWidth, rtInsetOuterDist,
                                      gb.nCrossSectionTangentThickness, upInsetOuterDist,
                                      Mathf.lerp(startAngle, stopAngle, t))
      appendVertSquare(&cur, bevelOrigin + offset, c)
    }
  }

  // MARK: TRIS
  // See FIGURE 2 for details

  private func addStartCapTris(_ cur: inout Knot, _ cap: Int) {
    appendTri(&cur, cap + 2, cap + 3, cap + 1)
    appendTri(&cur, cap + 1, cap + 3, cap + 0)
  }

  private func addEndCapTris(_ cur: inout Knot, _ cap: Int) {
    appendTri(&cur, cap + 1, cap + 0, cap + 2)
    appendTri(&cur, cap + 2, cap + 0, cap + 3)
  }

  /// "cw" indicates if triangle orientation goes clockwise wrt stroke fwd
  private func addRingFaceTris(_ cur: inout Knot, _ ring: Int, _ cw: Bool) {
    if cw {
      var i = 2
      while i < vertsPerRing {
        appendTri(&cur, i + ring, i - 1 + ring, ring)
        i += 1
      }
    } else {
      var i = 1
      while i < vertsPerRing - 1 {
        appendTri(&cur, i + ring, i + 1 + ring, ring)
        i += 1
      }
    }
  }

  private func addMiddleRingTris(_ cur: inout Knot, _ ring: Int) {
    // Adds quads across the two rings
    for i in 0 ..< vertsPerRing {
      let i0 = i + ring
      let i1 = (i + 1) % vertsPerRing + ring  // clockwise-adjacent vert to i0
      let j0 = i0 + vertsPerRing              // i0's corresponding vert on next ring
      let j1 = i1 + vertsPerRing              // i1's coorrespoding vert on next ring
      appendQuad(&cur, i1, i0, j0, j1)
    }
  }

  /// Assume rings have "reversed" numbering, that is:
  ///  - ring1 winds the opposite direction of ring0 (cw -> ccw and ccw -> cw)
  ///  - ring0's first vertex is "across" from ring1's last vertex
  ///  - ring0's last vertex is "across" from ring1's first vertex
  /// (Unused by the original too.)
  private func addMiddleRingTrisAcrossFlip(_ cur: inout Knot, _ ring: Int) {
    let lastVertFlippedRing = ring + 2 * vertsPerRing - 1
    let firstVertFlippedRing = ring + 1 * vertsPerRing
    for i in 0 ..< vertsPerRing {
      let i0 = i + ring
      let i1 = (i + 1) % vertsPerRing + ring  // clockwise-adjacent vert to i0
      let j0 = lastVertFlippedRing - i        // i0's corresponding vert on next ring
      var j1 = j0 - 1                         // i1's corresponding vert on next ring
      j1 = (j1 < firstVertFlippedRing) ? lastVertFlippedRing : j1  // Wrap j1 to last vert
      appendQuad(&cur, i0, i1, j1, j0)
    }
  }

  private func addCapToRingTris(_ cur: inout Knot, _ ring: Int, _ cap: Int) {
    // Check if rings are further forward (higher starting index) than cap's
    let starting = ring > cap
    let n = bevelVerts
    let numCorners = 4
    for i in 0 ..< numCorners {
      let inner = cap + i
      let fanStart0 = ring + i * n
      let fanEnd0 = fanStart0 + (n - 1)
      let inner1 = cap + (i + 1) % numCorners
      let fanStart1 = ring + (i + 1) % numCorners * n
      if starting {  // stitch start cap to first ring
        appendFan(&cur, inner, fanStart0, fanEnd0)
        appendQuad(&cur, inner, fanEnd0, fanStart1, inner1)
      } else {       // stitch last ring to end cap
        appendFan(&cur, inner, fanEnd0, fanStart0)
        appendQuad(&cur, fanEnd0, inner, inner1, fanStart1)
      }
    }
  }

  /// Takes quad verts v0, v1, v2, v3 arranged clockwise as seen from the front.
  private func appendQuad(_ cur: inout Knot, _ v0: Int, _ v1: Int, _ v2: Int, _ v3: Int) {
    appendTri(&cur, v0, v1, v3)
    appendTri(&cur, v3, v1, v2)
  }

  /// Creates a fan of triangles by:
  ///   - setting rivet at vert "pivot"
  ///   - setting leaves at contiguous vert pairs in range ["start", "end"]
  /// Verts are specified clockwise as seen from the front.
  /// ["start", "end"] can be increasing or decreasing ("start" > "end").
  /// "start" == "end" indicates a degenerate fan and no geometry added.
  private func appendFan(_ cur: inout Knot, _ pivot: Int, _ start: Int, _ end: Int) {
    let numTris = abs(end - start)
    let dv = end > start ? 1 : -1
    for i in 0 ..< numTris {
      let v0 = start + i * dv
      let v1 = v0 + dv
      appendTri(&cur, pivot, v0, v1)
    }
  }

  /// rt, up - define the ellipse plane. They are orthogonal and unit length.
  /// halfRt, halfUp - length of ellipse half-axes in the right and up directions.
  /// theta - ellipse angle in degrees. rt is theta=0. up is theta=90.
  static func ellipseOffset(_ rt: Vec3, _ halfRt: Float, _ up: Vec3, _ halfUp: Float, _ theta: Float) -> Vec3 {
    halfRt * PrintMathf.cos(Mathf.deg2Rad * theta) * rt
      + halfUp * PrintMathf.sin(Mathf.deg2Rad * theta) * up
  }

  /// Simplified version of AppendVert() that does not require tangents or UVs. Increments Knot
  /// k's nVert count by 1 and adds a new vert with its colour to the pool.
  private func appendVertSquare(_ k: inout Knot, _ v: Vec3, _ c: SIMD4<UInt8>) {
    let i = k.iVert + k.nVert
    k.nVert += 1
    if i == geometry.vertices.count {
      geometry.vertices.append(v)
      geometry.colors.append(c)
    } else {
      geometry.vertices[i] = v
      geometry.colors[i] = c
    }
  }

  /// Sets control points and hence rings, at a minimum distance in local space.
  public override func spawnInterval(pressure01: Float) -> Float {
    let ringDistMetres_LS = Mathf.lerp(Self.kRingSparseDistanceMeters_LS, Self.kRingDenseDistanceMeters_LS, tessellation)
    // Prevents artefacts caused by VR sensor accuracy limits.
    let minKnotDistMetres_PS: Float = 0.001
    // Prevents inverted geometry from being created at small scale perspectives.
    let maxKnotDistMetres_PS: Float = 0.05
    let ringDistMin_LS = minKnotDistMetres_PS * POINTER_TO_LOCAL * TBUnits.metersToUnits
    let ringDistMax_LS = maxKnotDistMetres_PS * POINTER_TO_LOCAL * TBUnits.metersToUnits
    let ringDist_LS = ringDistMetres_LS * TBUnits.metersToUnits
    return Mathf.clamp(ringDist_LS, ringDistMin_LS, ringDistMax_LS)
  }

  private func appendTri(_ k: inout Knot, _ t0: Int, _ t1: Int, _ t2: Int) {
    let i = (k.iTri + k.nTri) * 3
    k.nTri += 1
    if i == geometry.tris.count {
      geometry.tris.append(Int32(k.iVert + t0))
      geometry.tris.append(Int32(k.iVert + t1))
      geometry.tris.append(Int32(k.iVert + t2))
    } else {
      geometry.tris[i + 0] = Int32(k.iVert + t0)
      geometry.tris[i + 1] = Int32(k.iVert + t1)
      geometry.tris[i + 2] = Int32(k.iVert + t2)
    }
  }

  private func isPenultimate(_ iKnot: Int) -> Bool {
    iKnot + 1 == knots.count || !knots[iKnot + 1].hasGeometry
  }

  /// Evaluates if the previous knot's alignment parity is opposite the current's.
  private func alignmentParityReverses(_ cur: Knot, _ prev: Knot) -> Bool {
    let indicatorPlaneNormalPrev = prev.point.orientation.rotate(.unityUp)
    let nStrokeTangentPrev = prev.qFrame.rotate(.unityForward)

    let indicatorPlaneNormalCur = cur.point.orientation.rotate(.unityUp)
    let nStrokeTangentCur = cur.qFrame.rotate(.unityForward)

    let prevStrokeInlineWithPlaneNormal = simd_dot(indicatorPlaneNormalPrev, nStrokeTangentPrev) > 0
    let curStrokeInlineWithPlaneNormal = simd_dot(indicatorPlaneNormalCur, nStrokeTangentCur) > 0

    return prevStrokeInlineWithPlaneNormal != curStrokeInlineWithPlaneNormal
  }
}
