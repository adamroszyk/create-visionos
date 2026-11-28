// Copyright 2026 100visionapps. Portions derived from Tilt Brush, Copyright 2020 Google LLC.
// Licensed under the Apache License, Version 2.0. See LICENSE and NOTICE.
//
// Port of Assets/Scripts/Brushes/QuadStripBrush.cs: flat ribbons of connected quads
// (Ink, Light, Fire, Flat, Marker, Paper, OilPaint, Highlighter, Hypercolor...).
//
// Unlike GeometryBrush, QuadStrip is *stateful and incremental*: each control point lays or
// rewrites a "leading" quad and touches up the previous ones. Geometry is therefore a function
// of the exact call sequence, which StrokeGenerator.regenerate reproduces (every CP, one
// ApplyChangesToVisuals, one FinalizeBatchedBrush).
//
// Terminology (from the original):
//   "strip"   the entire set of geometry
//   "segment" the geometry since the most recent break
//   "solid"   a front quad plus, if backfaces are enabled, its back quad
//
// Vertex order of a front quad (6 unshared verts, identity indices):
//             0--1  4
// trailing    |,' ,'|     leading
//             2  3--5
//      --stroke direction-->
// With backfaces, quads and their mirrors interleave: Q0 P0 Q1 P1 ..., so Stride is 12.
// Back quad vertex i sits at the position of front vertex (0 2 1 3 5 4)[i].

import Foundation
import simd
import PlumeMath
import BrushKit

enum QuadStripRegistration {
  static let maker: BrushFactory.Maker? = { desc, xf, color, sizePS, seed, mode in
    switch desc.geometryConfig {
    case .quadStrip(.stretch(let storeWidth)):
      return QuadStripBrushStretchUV(storeWidthInTexcoord0Z: storeWidth, desc: desc, xf: xf, color: color,
                                     sizePS: sizePS, seed: seed, mode: mode)
    case .quadStrip(.distance):
      return QuadStripBrushDistanceUV(desc: desc, xf: xf, color: color, sizePS: sizePS, seed: seed, mode: mode)
    case .quadStrip(.unitized):
      return QuadStripUnitizedUVBrush(desc: desc, xf: xf, color: color, sizePS: sizePS, seed: seed, mode: mode)
    default:
      preconditionFailure("QuadStripRegistration called for \(desc.geometryConfig)")
    }
  }
}

/// Abstract base of the three QuadStrip UV variants. Subclasses implement
/// `updateUVsForQuad`, `updateUVsForSegment` and `updateUVs`.
public class QuadStripBrush: BaseBrush {
  /// Distance for pressure to lerp to ~90% of its instantaneous value (meters).
  static let kPressureSmoothWindowMeters_PS: Float = 0.20
  static let kSolidMinLengthMeters_PS: Float = 0.0015
  static let kMinimumMoveLengthMeters_PS: Float = 5e-4
  static let kSolidAspectRatio: Float = 0.2
  /// DevOptions.I.AllowStripBreak; true in every Tilt Brush build.
  static let allowStripBreak = true

  var geometry: MasterBrush
  private var isFinalized = false

  // "Last" in the sense of "previous", not "ultimate".
  var lastFacing: Vec3 = .zero
  var lastQuadCenter: Vec3 = .zero
  var lastQuadForward: Vec3 = .zero
  var lastQuadRight: Vec3 = .zero
  var lastQuadNormal: Vec3 = .zero
  var lastSegmentLengthSolids = 0
  var lastSpawnPressure: Float = 0
  var lastSizeShrink: Float = 0

  var numQuads = 0

  // [initialQuadIndex, leadingQuadIndex) is the half-open range of quads (not solids) of the
  // current break-free segment, all properly sized. There may also be one solid at
  // leadingQuadIndex that is shorter than allowed (the "leading edge"); it exists iff
  // leadingSegmentInitialQuadIndex != nil.
  var leadingQuadIndex = 0
  var initialQuadIndex = 0
  var leadingSegmentInitialQuadIndex: Int?

  var stride: Int { 6 * (enableBackfaces ? 2 : 1) }

  init(desc: BrushDescriptor, xf: TrTransform, color: SIMD4<Float>, sizePS: Float, seed: Int32, mode: BrushMode) {
    geometry = MasterBrush()  // MasterBrush.Pool.Get()
    super.init(desc: desc, canBatch: true, xf: xf, color: color, sizePS: sizePS, seed: seed, mode: mode)
    lastQuadRight = .zero
    numQuads = geometry.numVerts / 6
  }

  // MARK: BaseBrush overrides

  public override var vertexLayout: VertexLayout {
    var layout = VertexLayout()
    layout.texcoord0 = TexcoordInfo(size: 2, semantic: .xyIsUv)
    layout.texcoord1 = TexcoordInfo(size: 0)
    layout.useNormals = true
    layout.useColors = true
    layout.useTangents = true
    return layout
  }

  public override func spawnInterval(pressure01: Float) -> Float {
    Self.kSolidMinLengthMeters_PS * TBUnits.metersToUnits * POINTER_TO_LOCAL
      + (pressuredSize(pressure01) * Self.kSolidAspectRatio)
  }

  public override func numUsedVerts() -> Int {
    let nQuadsPerSolid = enableBackfaces ? 2 : 1

    // No leading segment if we just created a quad: pretend its length is 0, so it is dropped.
    let iLeadingSegmentLength = leadingSegmentInitialQuadIndex.map { leadingQuadIndex - $0 } ?? 0

    // By default the leading edge is attached to a segment of reasonable length: include it.
    var iSolidAdjustmentAmount = 1
    if iLeadingSegmentLength == 0 {
      // Leading edge not attached to a segment: drop it, and also drop the previous segment
      // if it was a lone solid.
      iSolidAdjustmentAmount = 0
      if lastSegmentLengthSolids == 1 {
        iSolidAdjustmentAmount = -1
      }
    } else if iLeadingSegmentLength == nQuadsPerSolid {
      // Leading edge attached to a single solid: drop both.
      iSolidAdjustmentAmount = -1
    }
    let iQuadAdjustmentAmount = iSolidAdjustmentAmount * nQuadsPerSolid
    return (leadingQuadIndex + iQuadAdjustmentAmount) * 6
  }

  public override func alwaysRebuildPreviewBrush() -> Bool { true }

  public override func resetBrushForPreview(_ localPointerXf: TrTransform) {
    super.resetBrushForPreview(localPointerXf)
    let nQuadsPerSolid = enableBackfaces ? 2 : 1
    geometry.reset((leadingQuadIndex + nQuadsPerSolid) * 6)
    leadingQuadIndex = 0
    initialQuadIndex = 0
    lastQuadRight = .zero
  }

  public override func shouldDiscard() -> Bool { numUsedVerts() <= 0 }

  public override func isOutOfVerts() -> Bool {
    let iIndexingOffset = enableBackfaces ? 2 : 1
    return leadingQuadIndex >= numQuads - iIndexingOffset
  }

  /// QuadStrip's mesh upload has no side effects on geometry (subclasses flush lazy work).
  public override func applyChangesToVisuals() {}

  /// The live (unwelded) strip including the leading quad, for drawing an active stroke.
  public override var currentGeometry: GeometryPool? {
    guard !isFinalized else { return nil }
    let n = min(geometry.numVerts, (leadingQuadIndex + (enableBackfaces ? 2 : 1)) * 6)
    return makeGeometryPool(layout: vertexLayout, numVerts: n, numTris: n)
  }

  public override func finalizeBatchedBrush() -> GeometryPool {
    precondition(!isFinalized, "finalizeBatchedBrush called twice")
    isFinalized = true
    let numVerts = max(0, numUsedVerts())
    let numTris = numVerts
    let layout = vertexLayout

    // The weld only supports single-sided geometry. Double-sided strips (old compat brushes
    // such as FlatDeprecated) stay at 6 unshared verts per quad.
    if !enableBackfaces {
      let welded = Self.weldSingleSidedQuadStrip(layout: layout, geometry: geometry, numVerts: numVerts)
      let ret = makeGeometryPool(layout: layout, numVerts: welded.newNumVerts, numTris: welded.newNumTris)
      // Put the identity triangles back, as the original does for the pooled MasterBrush.
      for i in 0 ..< numVerts { geometry.tris[i] = Int32(i) }
      return ret
    }
    return makeGeometryPool(layout: layout, numVerts: numVerts, numTris: numTris)
  }

  /// BatchManager.CreateSubset(desc, nVerts, nTris, MasterBrush): copies the prefix of each
  /// array; uv0 comes from the 2- or 3-component array according to the layout.
  func makeGeometryPool(layout: VertexLayout, numVerts: Int, numTris: Int) -> GeometryPool {
    let g = geometry
    var pool = GeometryPool(layout: layout)
    pool.vertices = Array(g.vertices[0 ..< numVerts])
    pool.normals = Array(g.normals[0 ..< numVerts])
    pool.colors = Array(g.colors[0 ..< numVerts])
    pool.tangents = Array(g.tangents[0 ..< numVerts])
    if layout.texcoord0.size == 2 {
      pool.texcoord0 = g.uvs[0 ..< numVerts].map { Vec4($0.x, $0.y, 0, 0) }
    } else if layout.texcoord0.size == 3 {
      pool.texcoord0 = g.uvws[0 ..< numVerts].map { Vec4($0, 0) }
    }
    pool.tris = Array(g.tris[0 ..< numTris])
    return pool
  }

  // MARK: Weld

  /// WeldSingleSidedQuadStrip: rewrites verts and indices in place, welding the shared edge of
  /// consecutive quads. Output topology is FlatGeometryBrush's: 4 verts for the first quad of a
  /// connected run, +2 per continuing quad, tris (BR, BL, FL) (BR, FL, FR).
  ///
  ///     0--1  4      keep 2, 0, 5, 1      0--1
  ///     |,' ,'|  ->  ignore 3, 4      ->  |,'|
  ///     2  3--5                           2--5
  static func weldSingleSidedQuadStrip(layout: VertexLayout, geometry g: MasterBrush,
                                       numVerts: Int) -> (newNumVerts: Int, newNumTris: Int) {
    // QuadStrip-style offsets. Where several are equivalent, these make in-place reordering safe.
    let kBrOld = 2  // also -S+5, 3
    let kBlOld = 0  // also -S+1, -S+4
    let kFrOld = 5  // also S+2, S+3
    let kFlOld = 1  // also 4, S+0
    // FlatGeometry-style offsets.
    let kBrNew = 0
    let kBlNew = 1
    let kFrNew = 2
    let kFlNew = 3

    let uvSize2 = layout.texcoord0.size == 2
    // Copies one vertex. Each attribute array sees the same copy order as the original
    // (Fl, Bl, Br, Fr), which is what makes the overlapping in-place copy safe for quads 0, 1:
    //   Quad #0: write [0, 4) read [0, 6);  Quad #1: write [4, 8) read [6, 12).
    func copyVert(_ dst: Int, _ src: Int) {
      g.vertices[dst] = g.vertices[src]
      g.normals[dst] = g.normals[src]
      g.colors[dst] = g.colors[src]
      g.tangents[dst] = g.tangents[src]
      if uvSize2 { g.uvs[dst] = g.uvs[src] } else { g.uvws[dst] = g.uvws[src] }
    }
    func writeTris(_ triWrite: Int, _ vertWrite: Int) {
      // FlatGeometryBrush: SetTri(0, BR, BL, FL); SetTri(1, BR, FL, FR)
      g.tris[triWrite + 0] = Int32(vertWrite + kBrNew)
      g.tris[triWrite + 1] = Int32(vertWrite + kBlNew)
      g.tris[triWrite + 2] = Int32(vertWrite + kFlNew)
      g.tris[triWrite + 3] = Int32(vertWrite + kBrNew)
      g.tris[triWrite + 4] = Int32(vertWrite + kFlNew)
      g.tris[triWrite + 5] = Int32(vertWrite + kFrNew)
    }

    var vertRead = 0
    var vertWrite = 0
    var triWrite = 0
    while vertRead < numVerts {
      // First quad of a connected run: no previous quad to share verts with.
      copyVert(vertWrite + kFlNew, vertRead + kFlOld)  // 3 <- 1   7 <- 7
      copyVert(vertWrite + kBlNew, vertRead + kBlOld)  // 1 <- 0   5 <- 6
      copyVert(vertWrite + kBrNew, vertRead + kBrOld)  // 0 <- 2   4 <- 8
      copyVert(vertWrite + kFrNew, vertRead + kFrOld)  // 2 <- 5   6 <- 11
      writeTris(triWrite, vertWrite)
      vertWrite += 4
      vertRead += 6
      triWrite += 6

      // Continuation is detected from a single vertex position using Unity's Vector3 ==,
      // which is *approximate* (squared distance < 1e-10), not bitwise equality.
      while vertRead < numVerts
              && unityVector3Equals(g.vertices[vertRead + kBrOld], g.vertices[vertWrite - 4 + kFrNew]) {
        vertWrite -= 2  // share 2 verts with the previous quad
        // Read range is provably ahead of the write range from here on.
        copyVert(vertWrite + kFlNew, vertRead + kFlOld)
        copyVert(vertWrite + kFrNew, vertRead + kFrOld)
        writeTris(triWrite, vertWrite)
        vertWrite += 4
        vertRead += 6
        triWrite += 6
      }
    }
    return (vertWrite, triWrite)
  }

  // MARK: Geometry helpers

  /// Lays the leading quad and smooths the previous ones. Unconditionally advances
  /// leadingQuadIndex by 1 or 2. Returns earliestChangedQuad.
  private func appendLeadingQuad(bGenerateNew: Bool, opacity01: Float, vCenter: Vec3, vForward: Vec3,
                                 vNormal: Vec3, vRight: Vec3) -> Int {
    let g = geometry
    let stride = self.stride
    let iVertIndex = leadingQuadIndex * 6
    Self.positionQuad(&g.vertices, iVertIndex, vCenter, vForward, vRight)
    for i in 0 ..< 6 { g.normals[iVertIndex + i] = vNormal }

    var earliestChangedQuad = leadingQuadIndex

    var cColor = color
    cColor.w = Self.csByte(opacity01 * 255)
    // Trailing verts inherit the previous quad's leading color (including any alpha that
    // DistanceUV has since rewritten).
    let cLastColor = (iVertIndex - stride >= 0) ? g.colors[iVertIndex - stride + 4] : cColor
    g.colors[iVertIndex] = cLastColor
    g.colors[iVertIndex + 1] = cColor
    g.colors[iVertIndex + 2] = cLastColor
    g.colors[iVertIndex + 3] = cLastColor
    g.colors[iVertIndex + 4] = cColor
    g.colors[iVertIndex + 5] = cColor

    leadingQuadIndex += 1

    if enableBackfaces {
      let iCurrVertIndex = leadingQuadIndex * 6
      Self.createDuplicateQuad(&g.vertices, &g.normals, leadingQuadIndex, vNormal)

      let backColor: SIMD4<UInt8>
      let lastBackColor: SIMD4<UInt8>
      let hueShift = desc.backfaceHueShift ?? 0
      if hueShift == 0 {
        backColor = cColor
        lastBackColor = cLastColor
      } else {
        // Quirk: the shifted color is derived from m_Color, so it keeps the stroke's alpha
        // rather than the pressured opacity.
        var hsl = HSLColor(color32: color)
        hsl.hueDegrees += hueShift
        backColor = unityColor32(hsl.color)
        lastBackColor = (iCurrVertIndex - stride >= 0) ? g.colors[iCurrVertIndex - stride + 4] : backColor
      }
      g.colors[iCurrVertIndex] = lastBackColor
      g.colors[iCurrVertIndex + 1] = lastBackColor
      g.colors[iCurrVertIndex + 2] = backColor
      g.colors[iCurrVertIndex + 3] = lastBackColor
      g.colors[iCurrVertIndex + 4] = backColor
      g.colors[iCurrVertIndex + 5] = backColor

      leadingQuadIndex += 1
    }

    // Walk backward and smooth out previous quads.
    var iStripLength = leadingQuadIndex  // in solids
    var iSegmentLength = leadingQuadIndex - initialQuadIndex  // in solids
    if enableBackfaces {
      iStripLength /= 2
      iSegmentLength /= 2
    }

    if iStripLength > 1 {
      let iIndexingOffset = enableBackfaces ? 2 : 1
      let iBackQuadIndex = leadingQuadIndex - (3 * iIndexingOffset)
      let iBackQuadVert = iBackQuadIndex * 6
      let iMidQuadIndex = leadingQuadIndex - (2 * iIndexingOffset)
      let iMidQuadVert = iMidQuadIndex * 6
      let iFrontQuadIndex = leadingQuadIndex - iIndexingOffset
      let iFrontQuadVert = iFrontQuadIndex * 6

      if iSegmentLength == 1 {
        // Long strip but a 1-quad segment (just after a break): re-lay the previous quad from
        // the saved state, undoing what the leading-edge calls did to it.
        Self.positionQuad(&g.vertices, iMidQuadVert, lastQuadCenter, lastQuadForward, lastQuadRight)
        earliestChangedQuad = min(earliestChangedQuad, iMidQuadIndex)

        if iStripLength > 2 && lastSegmentLengthSolids > 1 {
          // Fuse back to mid if they used to be fused.
          Self.fuseQuads(&g.vertices, &g.normals, iBackQuadVert, iMidQuadVert, bGenerateNew)
          if enableBackfaces {
            Self.makeConsistentBacksideQuad(&g.vertices, &g.normals, iBackQuadVert)
          }
        } else if bGenerateNew && lastSegmentLengthSolids == 1 {
          // Starting a new segment after a one-quad segment: squash that quad (it is also
          // dropped by numUsedVerts if it ends the stroke).
          Self.positionQuad(&g.vertices, iMidQuadVert, lastQuadCenter, .zero, .zero)
        }
        if enableBackfaces {
          Self.makeConsistentBacksideQuad(&g.vertices, &g.normals, iMidQuadVert)
        }
      } else if iSegmentLength == 2 {
        Self.fuseQuads(&g.vertices, &g.normals, iMidQuadVert, iFrontQuadVert, bGenerateNew)
        if enableBackfaces {
          Self.makeConsistentBacksideQuad(&g.vertices, &g.normals, iMidQuadVert)
          Self.makeConsistentBacksideQuad(&g.vertices, &g.normals, iFrontQuadVert)
        }
      } else {
        // Mid quad = average of back and front quads (all 6 verts), then close the gaps.
        for i in 0 ..< 6 {
          g.vertices[iMidQuadVert + i] = (g.vertices[iBackQuadVert + i] + g.vertices[iFrontQuadVert + i]) * 0.5
        }
        Self.fuseQuads(&g.vertices, &g.normals, iBackQuadVert, iMidQuadVert, bGenerateNew)
        Self.fuseQuads(&g.vertices, &g.normals, iMidQuadVert, iFrontQuadVert, bGenerateNew)
        if enableBackfaces {
          Self.makeConsistentBacksideQuad(&g.vertices, &g.normals, iBackQuadVert)
          Self.makeConsistentBacksideQuad(&g.vertices, &g.normals, iMidQuadVert)
          Self.makeConsistentBacksideQuad(&g.vertices, &g.normals, iFrontQuadVert)
        }
        updateUVsForQuad(iMidQuadIndex)
      }
    }
    return earliestChangedQuad
  }

  /// Quad centered on vCenter; vForward and vRight point from the center to two edges.
  static func positionQuad(_ v: inout [Vec3], _ i: Int, _ vCenter: Vec3, _ vForward: Vec3, _ vRight: Vec3) {
    v[i] = vCenter - vForward - vRight
    v[i + 1] = vCenter + vForward - vRight
    v[i + 2] = vCenter - vForward + vRight
    v[i + 3] = vCenter - vForward + vRight
    v[i + 4] = vCenter + vForward - vRight
    v[i + 5] = vCenter + vForward + vRight
  }

  /// Rebuilds the back quad (at +6) from the front quad with reversed winding, negated normals.
  static func makeConsistentBacksideQuad(_ v: inout [Vec3], _ n: inout [Vec3], _ iFront: Int) {
    let iBack = iFront + 6
    v[iBack] = v[iFront]
    v[iBack + 1] = v[iFront + 2]
    v[iBack + 2] = v[iFront + 1]
    v[iBack + 3] = v[iFront + 3]
    v[iBack + 4] = v[iFront + 5]
    v[iBack + 5] = v[iFront + 4]
    n[iBack] = -n[iFront]
    n[iBack + 1] = -n[iFront + 2]
    n[iBack + 2] = -n[iFront + 1]
    n[iBack + 3] = -n[iFront + 3]
    n[iBack + 4] = -n[iFront + 5]
    n[iBack + 5] = -n[iFront + 4]
  }

  /// BaseBrushScript.CreateDuplicateQuad: mirror the previous quad's positions into quad
  /// `iQuadIndex` and give it the negated normal.
  static func createDuplicateQuad(_ v: inout [Vec3], _ n: inout [Vec3], _ iQuadIndex: Int, _ vQuadNormal: Vec3) {
    let iPrevVertIndex = (iQuadIndex - 1) * 6
    let iCurrVertIndex = iQuadIndex * 6
    BaseBrush.mirrorQuadFace(&v, iPrevVertIndex)
    for i in 0 ..< 6 { n[iCurrVertIndex + i] = -vQuadNormal }
  }

  /// Connects two adjacent quads. With alterBackQuad the shared edge is the average of both
  /// quads' edges, otherwise the front quad snaps onto the back quad. Edge normals are
  /// slerp-averaged (Slerp, not Lerp, so that opposite normals don't average to zero).
  static func fuseQuads(_ v: inout [Vec3], _ n: inout [Vec3], _ iBack: Int, _ iFront: Int, _ alterBackQuad: Bool) {
    let vTopPos = alterBackQuad ? (v[iBack + 1] + v[iFront]) * 0.5 : v[iBack + 1]
    let vBottomPos = alterBackQuad ? (v[iBack + 5] + v[iFront + 2]) * 0.5 : v[iBack + 5]
    v[iBack + 1] = vTopPos
    v[iBack + 4] = vTopPos
    v[iBack + 5] = vBottomPos
    v[iFront] = vTopPos
    v[iFront + 2] = vBottomPos
    v[iFront + 3] = vBottomPos

    let vNormalAvg = alterBackQuad
      ? BrushMath.vectorSlerp(n[iBack + 1], n[iFront], 0.5).unityNormalized
      : n[iBack + 1]
    n[iBack + 1] = vNormalAvg
    n[iBack + 4] = vNormalAvg
    n[iBack + 5] = vNormalAvg
    n[iFront] = vNormalAvg
    n[iFront + 2] = vNormalAvg
    n[iFront + 3] = vNormalAvg
  }

  /// Exponentially smoothed pressure. Requires lastSpawnPressure to move with lastSpawnPos.
  /// Note the window is in meters here but in units in GeometryBrush (same value either way).
  func smoothedPressure(_ pressure01: Float, _ pos: Vec3) -> Float {
    if previewMode { return pressure01 }
    if leadingQuadIndex == 0 { return pressure01 }  // initial condition
    let distanceM = simd_distance(lastSpawnPos, pos) * TBUnits.unitsToMeters
    let windowM = Self.kPressureSmoothWindowMeters_PS * POINTER_TO_LOCAL
    // Mathf.Pow is (float)Math.Pow(double, double).
    let k = Float(pow(Double(Float(0.1)), Double(distanceM / windowM)))
    return k * lastSpawnPressure + (1 - k) * pressure01
  }

  // MARK: UpdatePositionImpl

  public override func updatePositionImpl(pos vPos: Vec3, ori: Quat, pressure fPressure: Float) -> Bool {
    // This method MUST NOT modify any significant state if a quad is not generated, otherwise
    // playback would not match the original drawing.
    let fSmoothedPressure = smoothedPressure(fPressure, vPos)
    let fSpawnInterval = spawnInterval(pressure01: fSmoothedPressure)

    var vFacing = vPos - lastSpawnPos
    var moveLength = simd_length(vFacing)
    if moveLength < Self.kMinimumMoveLengthMeters_PS * TBUnits.metersToUnits * POINTER_TO_LOCAL {
      return false
    }
    vFacing /= moveLength

    let bGenerateNewQuad = moveLength >= fSpawnInterval
    let iNumQuadsPer = enableBackfaces ? 2 : 1

    // Surface basis.
    let vRight: Vec3
    let vSurfaceNormal: Vec3
    do {
      // If single-sided, always point the front side towards the brush. Causes twisting.
      let vPreferredRight = desc.backIsInvisible
        ? simd_cross(ori.rotate(.unityForward), vFacing)
        : lastQuadRight.unityNormalized
      let frame = BaseBrush.computeSurfaceFrameNew(preferredRight: vPreferredRight, nMove: vFacing, ori: ori)
      vRight = frame.nRight
      vSurfaceNormal = frame.nNormal
    }

    if !bGenerateNewQuad {
      // Not making a new quad: smooth the facing vector. Note this happens *after* the
      // surface frame was computed from the unsmoothed facing.
      let fRatio = moveLength / fSpawnInterval
      vFacing = BrushMath.vectorSlerp(lastFacing, vFacing, fRatio)
    }

    var pressuredSize = self.pressuredSize(fSmoothedPressure) - lastSizeShrink

    let vQuadCenter = (vPos + lastSpawnPos) * 0.5
    var vQuadForward = vFacing * moveLength * 0.5
    var vQuadRight = vRight * pressuredSize * 0.5
    let iPrevInitialIndex = initialQuadIndex
    var sizeShrink = lastSizeShrink

    // Check for a sharp bend.
    var bIsBreak = false
    if Self.allowStripBreak && !previewMode {
      let segmentLength = leadingQuadIndex - initialQuadIndex
      if segmentLength >= iNumQuadsPer {
        let dotRight = simd_dot(lastQuadForward, vQuadCenter + vQuadRight - lastQuadCenter)
        let dotLeft = simd_dot(lastQuadForward, vQuadCenter - vQuadRight - lastQuadCenter)
        if simd_dot(lastQuadForward, vQuadCenter - lastSpawnPos) <= 0 {
          // Moving backwards: start a new segment.
          bIsBreak = true
          updateUVsForSegment(initialQuadIndex, leadingQuadIndex, pressuredSize)
          initialQuadIndex = leadingQuadIndex
        } else if (dotLeft < 0 && dotRight > 0) || (dotLeft > 0 && dotRight < 0) {
          // One edge would cross behind the previous quad: shrink the brush so the ribbon
          // doesn't self-intersect. The near edge is clamped to the previous quad's endpoint.
          let vEndPointLeft = lastQuadCenter - lastQuadRight
          let vEndPointRight = lastQuadCenter + lastQuadRight
          if dotLeft < 0 {
            // Turning towards the left side.
            moveLength = simd_length(vQuadCenter + vQuadRight - vEndPointRight)
            vQuadRight = vQuadCenter - vEndPointLeft
          } else {
            // Turning towards the right side.
            moveLength = simd_length(vQuadCenter - vQuadRight - vEndPointLeft)
            vQuadRight = vEndPointRight - vQuadCenter
          }
          // (moveLength is recomputed but, as in the original, not used afterwards.)
          let newPressuredSize = 2 * simd_length(vQuadRight)
          sizeShrink = lastSizeShrink + (pressuredSize - newPressuredSize)
          pressuredSize = newPressuredSize
          let vPreferredForward = vQuadCenter - lastSpawnPos
          vQuadForward = simd_cross(vQuadRight, simd_cross(vPreferredForward, vQuadRight))
          vQuadForward = vQuadForward.unityNormalized * simd_length(vQuadCenter - lastQuadCenter) * 0.5
        } else if bGenerateNewQuad {
          // Recover from an earlier shrink with distance.
          sizeShrink = lastSizeShrink - Self.unityMin(lastSizeShrink, 1 * moveLength)
        }
      }
    }

    // Back up the current index and lay down the leading quad.
    let iPrevLeadingIndex = leadingQuadIndex
    let earliestQuad = appendLeadingQuad(
      bGenerateNew: bGenerateNewQuad, opacity01: pressuredOpacity(fSmoothedPressure),
      vCenter: vQuadCenter, vForward: vQuadForward, vNormal: vSurfaceNormal, vRight: vQuadRight)
    assert(leadingQuadIndex == iPrevLeadingIndex + iNumQuadsPer)

    updateUVs(min(iPrevInitialIndex, earliestQuad), leadingQuadIndex, pressuredSize)

    if bGenerateNewQuad {
      lastFacing = vFacing
      lastQuadCenter = vQuadCenter
      lastQuadForward = vQuadForward
      lastQuadRight = vQuadRight
      lastQuadNormal = vSurfaceNormal
      lastSegmentLengthSolids = (leadingQuadIndex - initialQuadIndex) / iNumQuadsPer
      lastSpawnPressure = fSmoothedPressure
      lastSizeShrink = sizeShrink
      leadingSegmentInitialQuadIndex = nil  // no leading segment
    } else {
      // No quad laid: roll the indices back; the leading quad stays drawn and is overwritten
      // by the next call. leadingSegmentInitialQuadIndex is leadingQuadIndex after a break,
      // initialQuadIndex otherwise.
      leadingSegmentInitialQuadIndex = initialQuadIndex
      initialQuadIndex = iPrevInitialIndex
      leadingQuadIndex = iPrevLeadingIndex
      assert(leadingSegmentInitialQuadIndex == (bIsBreak ? leadingQuadIndex : initialQuadIndex))
    }
    return bGenerateNewQuad
  }

  // MARK: Subclass API

  /// Pass a quad index (not a solid index); only called for the first quad of each solid.
  func updateUVsForQuad(_ iQuadIndex: Int) { fatalError("subclass must implement updateUVsForQuad") }

  /// Called when a segment is broken.
  func updateUVsForSegment(_ iSegmentBack: Int, _ iSegmentFront: Int, _ size: Float) {
    fatalError("subclass must implement updateUVsForSegment")
  }

  /// Called every time the leading position changes. [iQuad0, iQuad1) is a half-open range of
  /// quads (not solids); size is the brush size.
  func updateUVs(_ iQuad0: Int, _ iQuad1: Int, _ size: Float) { fatalError("subclass must implement updateUVs") }

  /// Mean of the solid's trailing-left->leading-left and trailing-right->leading-right lengths.
  func solidLength(_ v: [Vec3], _ iSolid: Int) -> Float {
    let quadsPerSolid = enableBackfaces ? 2 : 1
    let iVert = iSolid * quadsPerSolid * 6
    let lengthA = simd_distance(v[iVert], v[iVert + 1])
    let lengthB = simd_distance(v[iVert + 3], v[iVert + 5])
    return Mathf.lerp(lengthA, lengthB, 0.5)
  }

  func quadLength(_ v: [Vec3], _ iQuad: Int) -> Float {
    let quadsPerSolid = enableBackfaces ? 2 : 1
    return solidLength(v, iQuad / quadsPerSolid)
  }

  // MARK: Unity/C# scalar semantics

  /// C# unchecked `(byte)f`: truncate toward zero, keep the low 8 bits. Exact for [0, 256).
  @inline(__always) static func csByte(_ f: Float) -> UInt8 {
    guard f.isFinite, abs(f) < 2_147_483_648 else { return 0 }
    return UInt8(truncatingIfNeeded: Int32(f))
  }

  /// Unity `Mathf.Min(float, float)`: `a < b ? a : b`.
  @inline(__always) static func unityMin(_ a: Float, _ b: Float) -> Float { a < b ? a : b }

  /// Unity `Vector3 ==`: squared distance below kEpsilon^2 (1e-5 squared), false for NaN.
  @inline(__always) static func unityVector3Equals(_ a: Vec3, _ b: Vec3) -> Bool {
    let kEpsilon: Float = 0.00001
    let d = a - b
    let sqrmag = d.x * d.x + d.y * d.y + d.z * d.z
    return sqrmag < kEpsilon * kEpsilon
  }
}
