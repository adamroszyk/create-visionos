// Copyright 2026 100visionapps. Portions derived from Tilt Brush, Copyright 2020 Google LLC.
// Licensed under the Apache License, Version 2.0. See LICENSE and NOTICE.
//
// Port of Assets/Scripts/Brushes/FlatGeometryBrush.cs (Pinched Flat, Pinched Marker,
// Electricity, TaperedMarker_Flat).

import Foundation
import simd
import PlumeMath
import BrushKit

enum FlatRegistration {
  static let maker: BrushFactory.Maker? = { desc, xf, color, sizePS, seed, mode in
    FlatGeometryBrush(desc: desc, xf: xf, color: color, sizePS: sizePS, seed: seed, mode: mode)
  }
}

/// Unity's Mathf transcendentals evaluate in double precision and round to float.
private enum FlatMathf {
  @inline(__always) static func atan(_ f: Float) -> Float { Float(Foundation.atan(Double(f))) }
}

public final class FlatGeometryBrush: GeometryBrush {
  static let kVertsInSolid = 4
  static let kSharedVertsInSolidPair = 2
  static let kTrisInSolid = 2
  static let kSharedTrisInSolidPair = 0
  /// Shortest stroke allowed after a break, in knots.
  static let kMinimumKnotsAfterBreak = 6

  /// Back right (top)
  static let BR = 0
  /// Back left (top)
  static let BL = 1
  /// Front right (top)
  static let FR = 2
  /// Front left (top)
  static let FL = 3

  static let kSolidMinLengthMeters_PS: Float = 0.002
  static let kMinMoveLengthMeters_PS: Float = 5e-4
  static let kBreakAngleScalar: Float = 2.0
  static let kSolidAspectRatio: Float = 0.2
  static let kSmoothingWindow = 1

  public let uvStyle: GeometryConfig.UVStyle
  public let offsetInTexcoord1: Bool
  /// m_sizes: per-knot (clipped) widths, non-M11 path only. Never shrinks, like the original.
  var sizes: [Float] = []

  public init(desc: BrushDescriptor, xf: TrTransform, color: SIMD4<Float>, sizePS: Float,
              seed: Int32, mode: BrushMode) {
    var style = GeometryConfig.UVStyle.distance
    var offset = false
    if case .flat(let s, let o) = desc.geometryConfig { style = s; offset = o }
    uvStyle = style
    offsetInTexcoord1 = offset
    super.init(desc: desc, canBatch: true, upperBoundVertsPerKnot: Self.kVertsInSolid, doubleSided: true,
               layout: Self.makeVertexLayout(offsetInTexcoord1: offset),
               xf: xf, color: color, sizePS: sizePS, seed: seed, mode: mode)
    // FlatGeometryBrush.InitBrush
    setDoubleSided(desc.renderBackfaces)
  }

  // MARK: GeometryBrush API

  static func makeVertexLayout(offsetInTexcoord1: Bool) -> VertexLayout {
    var l = VertexLayout()
    l.useColors = true
    l.useNormals = true
    l.useTangents = true
    l.texcoord0 = TexcoordInfo(size: 2, semantic: .xyIsUv)
    l.texcoord1 = offsetInTexcoord1 ? TexcoordInfo(size: 3, semantic: .vector)
                                    : TexcoordInfo(size: 0, semantic: .unspecified)
    return l
  }

  public override var vertexLayout: VertexLayout { Self.makeVertexLayout(offsetInTexcoord1: offsetInTexcoord1) }

  public override func spawnInterval(pressure01: Float) -> Float {
    Self.kSolidMinLengthMeters_PS * POINTER_TO_LOCAL * TBUnits.metersToUnits
      + (pressuredSize(pressure01) * Self.kSolidAspectRatio)
  }

  public override func controlPointsChanged(_ iKnot0: Int) {
    // Frames knots, determines how much geometry each knot should get
    onChangedFrameKnots(iKnot0)
    resizeGeometry()

    // Vertices within a window of iKnot0 are affected. Walk backwards to find the first affected
    // index. Also go back one extra because the tangent at a knot depends on its previous knot.
    do {
      var iKnotStart = iKnot0
      var iKnotStartTest = iKnotStart - 1
      while iKnotStartTest >= iKnot0 - Self.kSmoothingWindow - 1 {
        if iKnotStartTest < 0 || !knots[iKnotStartTest].hasGeometry { break }
        iKnotStart = iKnotStartTest
        iKnotStartTest -= 1
      }
      onChangedMakeVertsAndNormals(iKnotStart)
    }

    if uvStyle == .stretch {
      // Fix up the terminating UVs of the previous segment if we've just started a new segment.
      let start = (iKnot0 > 2 && !knots[iKnot0 - 1].hasGeometry) ? iKnot0 - 2 : iKnot0
      onChangedStretchUVs(start)
    } else {
      onChangedDistanceUVs(iKnot0)
    }

    do {
      let start = knots[iKnot0 - 1].hasGeometry ? iKnot0 - 1 : iKnot0
      onChangedTangents(start)
    }
  }

  /// Goes backwards looking for a break; if the stroke after it is short, deletes those knots
  /// and resizes the geometry. The control points for the invisible bit still exist.
  /// Quirk: when the last control point was a keeper, the final knot is a zero-length dupe
  /// with no geometry, so nothing is ever trimmed in that case.
  func trimShortStrokeAfterBreak() {
    if !m11Compatibility {
      var lastIndex = knots.count - 1
      while lastIndex > 0 && knots[lastIndex].hasGeometry {
        lastIndex -= 1
      }
      if lastIndex > 1 && (knots.count - lastIndex) < Self.kMinimumKnotsAfterBreak {
        knots.removeSubrange((lastIndex + 1) ..< knots.count)
        resizeGeometry()
      }
    }
  }

  public override func finalizeBatchedBrush() -> GeometryPool {
    trimShortStrokeAfterBreak()
    return super.finalizeBatchedBrush()
  }

  // MARK: Generation

  /// Fills in length, nRight, nSurface, iVert, iTri and computes strip-break points.
  func onChangedFrameKnots(_ iKnot0: Int) {
    let minMove = Self.kMinMoveLengthMeters_PS * TBUnits.metersToUnits * POINTER_TO_LOCAL

    // A knot's tangent depends on the previous and next knot positions, so start at iKnot0-1
    // if possible.
    let iKnotStart = knots[iKnot0 - 1].hasGeometry ? iKnot0 - 1 : iKnot0
    var prev = knots[iKnotStart - 1]
    for iKnot in iKnotStart ..< knots.count {
      var cur = knots[iKnot]

      var shouldBreak = false

      let vMove = cur.point.position - prev.point.position
      cur.length = vMove.magnitude

      // Rather than use unstable math, just bail and don't change the geometry.
      if cur.length < minMove {
        shouldBreak = true
      }

      // invariant: nSurface = nMove x nRight
      var nTangent = vMove / cur.length
      if !m11Compatibility && iKnot < knots.count - 1 {
        // Smoother tangent from the neighbours.
        let next = knots[iKnot + 1]
        nTangent = (next.point.position - prev.point.position).unityNormalized

        if simd_dot(vMove, next.point.position - cur.point.position) < 0 {
          shouldBreak = true
        }
      }
      let vPreferredRight = desc.backIsInvisible
        ? simd_cross(cur.point.orientation.rotate(.unityForward), nTangent)
        : prev.nRight
      let frame = BaseBrush.computeSurfaceFrameNew(preferredRight: vPreferredRight, nMove: nTangent,
                                                   ori: cur.point.orientation)
      cur.nRight = frame.nRight
      cur.nSurface = frame.nNormal

      // More break checking; replicates previous logic
      if m11Compatibility && prev.hasGeometry {
        let fWidthHeightRatio = cur.length / pressuredSize(cur.smoothedPressure)
        let fBreakAngle = FlatMathf.atan(fWidthHeightRatio) * Mathf.rad2Deg * Self.kBreakAngleScalar
        let vPrevMove = prev.point.position - knots[iKnot - 2].point.position
        if BrushMath.vectorAngle(vPrevMove, vMove) > fBreakAngle {
          shouldBreak = true
        }
      }

      if shouldBreak {
        // End of strip
        cur.iTri = prev.iTri + prev.nTri
        cur.nTri = 0
        cur.iVert = prev.iVert + prev.nVert
        cur.nVert = 0
        cur.nRight = .zero
        cur.nSurface = .zero
      } else {
        // Beginning or middle of strip
        cur.iTri = prev.iTri + prev.nTri
        cur.iVert = prev.iVert + prev.nVert
        if prev.hasGeometry {
          // Middle of strip: back up and share geometry
          cur.iTri -= Self.kSharedTrisInSolidPair * NS
          cur.iVert -= Self.kSharedVertsInSolidPair * NS
        }
        cur.nTri = Self.kTrisInSolid * NS
        cur.nVert = Self.kVertsInSolid * NS
      }

      knots[iKnot] = cur
      prev = cur
    }
  }

  func onChangedMakeVertsAndNormals(_ iKnot0: Int) {
    let BR = Self.BR, BL = Self.BL, FR = Self.FR, FL = Self.FL
    // m_sizes parallels m_knots; pad with any value, it is overwritten below.
    while sizes.count < knots.count {
      sizes.append(0)
    }

    // Invariant: there is a previous knot.
    var prev = knots[iKnot0 - 1]
    var sizePrev = sizes[iKnot0 - 1]

    for iKnot in iKnot0 ..< knots.count {
      // Invariant: all of prev's geometry (if any) is correct and up to date.
      let cur = knots[iKnot]

      if cur.hasGeometry {
        setTri(cur.iTri, cur.iVert, 0, BR, BL, FL)
        setTri(cur.iTri, cur.iVert, 1, BR, FL, FR)

        if !prev.hasGeometry {
          // Can't use prev.nRight, prev.nSurface; they're invalid if no geometry
          let size = pressuredSize(prev.smoothedPressure)
          let alpha = pressuredOpacity(prev.smoothedPressure)
          let halfRight = cur.nRight * (size / 2)
          setVert(cur.iVert, BR, prev.point.position + halfRight, cur.nSurface, color, alpha)
          setVert(cur.iVert, BL, prev.point.position - halfRight, cur.nSurface, color, alpha)
          if offsetInTexcoord1 {
            setUv1(cur.iVert, BR, halfRight)
            setUv1(cur.iVert, BL, -halfRight)
          }
          sizes[iKnot - 1] = size
          sizePrev = size
        }

        if m11Compatibility {
          let size = pressuredSize(cur.smoothedPressure)
          let alpha = pressuredOpacity(cur.smoothedPressure)
          let halfRight = cur.nRight * (size / 2)
          setVert(cur.iVert, FR, cur.point.position + halfRight, cur.nSurface, color, alpha)
          setVert(cur.iVert, FL, cur.point.position - halfRight, cur.nSurface, color, alpha)
          if offsetInTexcoord1 {
            setUv1(cur.iVert, FR, halfRight)
            setUv1(cur.iVert, FL, -halfRight)
          }
        } else {
          var size = pressuredSize(cur.smoothedPressure)

          // Shrink the widths so that they don't self-intersect.
          let prevForward = simd_cross(prev.nRight, prev.nSurface)
          let dotRight = simd_dot(prevForward, cur.point.position + 0.5 * size * cur.nRight - prev.point.position)
          let dotLeft = simd_dot(prevForward, cur.point.position - 0.5 * size * cur.nRight - prev.point.position)
          if (dotLeft < 0 && dotRight > 0) || (dotLeft > 0 && dotRight < 0) {
            let vEndPointLeft = prev.point.position - 0.5 * sizePrev * prev.nRight
            let vEndPointRight = prev.point.position + 0.5 * sizePrev * prev.nRight
            let clippedRight: Vec3
            if dotLeft < 0 {
              // Turning towards left side.
              clippedRight = cur.point.position - vEndPointLeft
            } else {
              // Turning towards right side.
              clippedRight = vEndPointRight - cur.point.position
            }
            size = clippedRight.magnitude
          }

          // Make sure that size doesn't grow too quickly.
          let moveLength = simd_distance(cur.point.position, prev.point.position)
          if size > sizePrev + moveLength {
            size = sizePrev + moveLength
          }

          sizes[iKnot] = size
          sizePrev = size
        }
      }

      prev = cur
    }

    if !m11Compatibility {
      // Second pass: place the front verts from the knots and the size array, blending
      // positions and half-widths with a (0.3, 0.4, 0.3) kernel.
      // Quirk: halfRightPrev falls back to halfRightCur only at the pass start. A break knot met
      // inside the loop contributes zero (its nRight is zero), so the first front edge after a
      // mid-stroke break differs between one-shot (load) and incremental (live) generation.
      var halfRightPrev = knots[iKnot0 - 1].nRight * sizes[iKnot0 - 1] / 2
      var knotPointPrev = knots[iKnot0 - 1].point.position
      var halfRightCur = knots[iKnot0].nRight * sizes[iKnot0] / 2
      var knotPointCur = knots[iKnot0].point.position
      if !knots[iKnot0 - 1].hasGeometry {
        // Can't use prev.nRight, prev.nSurface; they're invalid if no geometry
        halfRightPrev = halfRightCur
      }
      for iKnot in iKnot0 ..< knots.count {
        let cur = knots[iKnot]
        let iNext = iKnot < knots.count - 1 ? iKnot + 1 : iKnot
        let halfRightNext = knots[iNext].nRight * sizes[iNext] / 2
        let knotPointNext = knots[iNext].point.position

        if cur.hasGeometry {
          let alpha = pressuredOpacity(cur.smoothedPressure)
          let surface = cur.nSurface
          let knotPoint = 0.3 * knotPointPrev + 0.4 * knotPointCur + 0.3 * knotPointNext
          var halfRight = 0.3 * halfRightPrev + 0.4 * halfRightCur + 0.3 * halfRightNext
          // The last nRight is very jittery, so don't interpolate at the end of a strip.
          if !knots[iNext].hasGeometry {
            halfRight = halfRightCur
          }
          setVert(cur.iVert, FL, knotPoint - halfRight, surface, color, alpha)
          setVert(cur.iVert, FR, knotPoint + halfRight, surface, color, alpha)
          if offsetInTexcoord1 {
            // Quirk: uv1 stores the unblended half-width.
            setUv1(cur.iVert, FR, halfRightCur)
            setUv1(cur.iVert, FL, -halfRightCur)
          }
        }

        halfRightPrev = halfRightCur
        halfRightCur = halfRightNext
        knotPointPrev = knotPointCur
        knotPointCur = knotPointNext
      }
    }
  }

  /// Texture atlas row: `(int)(random01 * 3331) % atlasV`.
  private func atlasRow(_ random01: Float) -> (v0: Float, v1: Float) {
    let numV = desc.atlasV
    let iAtlas = Int(random01 * 3331) % numV
    return (Float(iAtlas) / Float(numV), Float(iAtlas + 1) / Float(numV))
  }

  func onChangedStretchUVs(_ iChangedKnot: Int) {
    let BL = Self.BL, BR = Self.BR, FL = Self.FL, FR = Self.FR
    // Back up to the start of the segment. Invariant: knot 0 never has geometry.
    var iKnot0 = iChangedKnot
    while knots[iKnot0 - 1].hasGeometry {
      iKnot0 -= 1
    }

    while iKnot0 < knots.count {
      // Invariant: if iKnot0-1 exists it has no geometry (iKnot0 is not mid-strip).
      var totalLength: Float = 0
      var iKnot1 = iKnot0
      while iKnot1 < knots.count {
        let cur = knots[iKnot1]
        if !cur.hasGeometry { break }
        totalLength += cur.length
        iKnot1 += 1
      }

      // Invariant: all knots in [iKnot0, iKnot1) have geometry.
      let random01 = rng.in01(Int32(knots[iKnot0].iVert - 1))
      let (v0, v1) = atlasRow(random01)

      var distance: Float = 0
      for iKnot in iKnot0 ..< iKnot1 {
        let cur = knots[iKnot]
        distance += cur.length
        let u = distance / totalLength
        if iKnot == iKnot0 {
          setUv0(cur.iVert, BL, Vec2(0, v0))
          setUv0(cur.iVert, BR, Vec2(0, v1))
        }
        setUv0(cur.iVert, FL, Vec2(u, v0))
        setUv0(cur.iVert, FR, Vec2(u, v1))
      }

      iKnot0 = iKnot1 + 1
    }
  }

  func onChangedDistanceUVs(_ iKnot0: Int) {
    let BL = Self.BL, BR = Self.BR, FL = Self.FL, FR = Self.FR
    var prev = knots[iKnot0 - 1]
    for iKnot in iKnot0 ..< knots.count {
      let cur = knots[iKnot]

      if cur.hasGeometry {
        // u goes along the strip, v across it (left to right).
        let u0: Float, v0: Float, v1: Float
        if prev.hasGeometry {
          // Middle of strip
          let u0v0 = geometry.texcoord0[prev.iVert + FL * NS]
          u0 = u0v0.x
          v0 = u0v0.y
          v1 = geometry.texcoord0[prev.iVert + FR * NS].y
        } else {
          // Beginning of strip.
          let random01 = rng.in01(Int32(cur.iVert - 1))
          u0 = random01
          (v0, v1) = atlasRow(random01)
          setUv0(cur.iVert, BL, Vec2(u0, v0))
          setUv0(cur.iVert, BR, Vec2(u0, v1))
        }

        let length = knots[iKnot].length
        // Quirk: uses the unclipped pressured size, not m_sizes.
        let size = pressuredSize(knots[iKnot].smoothedPressure)
        let u1 = u0 + desc.tile * (length / size)
        setUv0(cur.iVert, FL, Vec2(u1, v0))
        setUv0(cur.iVert, FR, Vec2(u1, v1))
      }

      prev = cur
    }
  }

  func onChangedTangents(_ iKnot0: Int) {
    let BL = Self.BL, BR = Self.BR, FL = Self.FL, FR = Self.FR
    // UVs are not modified below, so one xy snapshot serves every ComputeST call.
    let uvs = geometry.texcoord0.map { Vec2($0.x, $0.y) }
    var prev = knots[iKnot0 - 1]
    for iKnot in iKnot0 ..< knots.count {
      let cur = knots[iKnot]
      if cur.hasGeometry {
        // ComputeST takes vert indices, not vert-pair indices.
        let vS_BR_BL_FL = BaseBrush.computeST(geometry.vertices, uvs, base: cur.iVert,
                                              BR * NS, BL * NS, FL * NS).s
        let vS_BR_FL_FR = BaseBrush.computeST(geometry.vertices, uvs, base: cur.iVert,
                                              BR * NS, FL * NS, FR * NS).s

        if !prev.hasGeometry {
          setTangent(cur.iVert, BL, vS_BR_BL_FL)
          setTangent(cur.iVert, BR, vS_BR_BL_FL + vS_BR_FL_FR)
        }

        setTangent(cur.iVert, FL, vS_BR_BL_FL + vS_BR_FL_FR)
        setTangent(cur.iVert, FR, vS_BR_FL_FR)
      }

      prev = cur
    }
  }
}
