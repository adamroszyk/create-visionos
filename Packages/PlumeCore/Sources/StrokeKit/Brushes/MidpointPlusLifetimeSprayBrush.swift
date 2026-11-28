// Copyright 2026 100visionapps. Portions derived from Tilt Brush, Copyright 2020 Google LLC.
// Licensed under the Apache License, Version 2.0. See LICENSE and NOTICE.
//
// Port of Assets/Scripts/Brushes/MidpointPlusLifetimeSprayBrush.cs (HyperGrid, DanceFloor,
// WaveformParticles). Same scatter as SprayBrush, plus texcoord1 = (corner - centre, birth
// time) so the shader can grow and shrink each quad about its centre over its lifetime.
// Registered through SprayRegistration (SprayBrush.swift).
//
// Upstream quirks kept on purpose (they decide RNG salts or pressure, so they change output):
// - Always single-sided: no SetDoubleSided(desc) call, unlike SprayBrush.
// - The base constructor is called without bSmoothPositions, so position *and pressure*
//   smoothing are ON here (SprayBrush turns them off).
// - Salt is 10 * (knot * 5 + quad) with no modulo and no decayed-knot offset, so a knot with
//   more than 5 quads reuses the next knot's random numbers.
// - No preview decay (GeometryBrush defaults: the preview is rebuilt every frame).

import simd
import PlumeMath
import BrushKit
import TiltFormat

public final class MidpointPlusLifetimeSprayBrush: GeometryBrush {
  static let kVertsInSolid = 4
  static let kTrisInSolid = 2
  static let kMaxQuadsPerKnot = 500

  static let kSaltMaxQuadsPerKnot = 5
  static let kSaltMaxSaltsPerQuad = 10
  static let kSaltPressure: Int32 = 0
  static let kSaltRotation: Int32 = kSaltPressure + 1
  static let kSaltPosition: Int32 = kSaltRotation + 1
  static let kSaltAlpha: Int32 = kSaltPosition + 3
  static let kSaltAtlas: Int32 = kSaltAlpha + 1
  // next is kSaltAtlas + 1 (total used is 7)

  static let BR = 0  // back right  (top)
  static let BL = 1  // back left   (top)
  static let FR = 2  // front right (top)
  static let FL = 3  // front left  (top)

  static let textureAtlas00 = Vec2(0.0, 0.0)
  static let textureAtlas05 = Vec2(0.0, 0.5)
  static let textureAtlas50 = Vec2(0.5, 0.0)
  static let textureAtlas55 = Vec2(0.5, 0.5)

  /// Converts knot timestamps to the birth times stored in texcoord1.w.
  public var birthTimeClock = BirthTimeClock()

  public init(desc: BrushDescriptor, xf: TrTransform, color: SIMD4<Float>, sizePS: Float,
              seed: Int32, mode: BrushMode) {
    // Double Side OFF
    super.init(desc: desc, canBatch: true, upperBoundVertsPerKnot: Self.kVertsInSolid,
               doubleSided: false, layout: Self.makeVertexLayout(),
               xf: xf, color: color, sizePS: sizePS, seed: seed, mode: mode)
  }

  static func makeVertexLayout() -> VertexLayout {
    var layout = VertexLayout()
    layout.texcoord0 = TexcoordInfo(size: 2, semantic: .xyIsUv)
    // xyz needs to transform like a vector; w (birth time) should be left alone.
    layout.texcoord1 = TexcoordInfo(size: 4, semantic: .vector)
    layout.useNormals = true
    layout.useColors = true
    layout.useTangents = true
    return layout
  }

  public override var vertexLayout: VertexLayout { geometry.layout }

  func calculateSalt(_ knotIndex: Int, _ quadIndex: Int) -> Int32 {
    Int32(truncatingIfNeeded: Self.kSaltMaxSaltsPerQuad * (knotIndex * Self.kSaltMaxQuadsPerKnot + quadIndex))
  }

  public override func spawnInterval(pressure01: Float) -> Float {
    pressuredSize(pressure01) / (desc.sprayRateMultiplier ?? 1)
  }

  public override func controlPointsChanged(_ iKnot0: Int) {
    // Frames knots, determines how much geometry each knot should get
    onChangedFrameKnots(iKnot0)
    resizeGeometry()
    onChangedMakeGeometry(iKnot0)
    onChangedUVs(iKnot0)
    onChangedTangents(iKnot0)
  }

  private func onChangedFrameKnots(_ iKnot0: Int) {
    var prev = knots[iKnot0 - 1]
    for iKnot in iKnot0 ..< knots.count {
      var cur = knots[iKnot]
      cur.iTri = prev.iTri + prev.nTri
      cur.iVert = prev.iVert + prev.nVert

      let vMove = cur.point.position - prev.point.position
      cur.length = vMove.magnitude
      let fMinDistanceToSpawn = spawnInterval(pressure01: cur.smoothedPressure)

      if cur.length < fMinDistanceToSpawn {
        cur.nTri = 0
        cur.nVert = 0
        cur.nRight = .zero
        cur.nSurface = .zero
      } else {
        let vFacing = vMove.unityNormalized
        let frame = BaseBrush.computeSurfaceFrameNew(preferredRight: .zero, nMove: vFacing,
                                                     ori: cur.point.orientation)
        cur.nRight = frame.nRight
        cur.nSurface = frame.nNormal

        let iNumQuads = min(SprayMath.csharpInt(cur.length / fMinDistanceToSpawn), numQuadsAllowed())
        cur.nTri = SprayMath.ushort(iNumQuads * Self.kTrisInSolid * NS)
        cur.nVert = SprayMath.ushort(iNumQuads * Self.kVertsInSolid * NS)
      }

      knots[iKnot] = cur
      prev = cur
    }
  }

  private func onChangedMakeGeometry(_ iKnot0: Int) {
    let rotationVariance = desc.rotationVariance ?? 0
    let positionVariance = desc.positionVariance ?? 0
    let sizeRatio = SprayMath.sizeRatio(desc)
    var prev = knots[iKnot0 - 1]
    for iKnot in iKnot0 ..< knots.count {
      let cur = knots[iKnot]

      if cur.hasGeometry {
        let iNumQuads = cur.nTri / (Self.kTrisInSolid * NS)

        let vMoveDirection = (cur.point.position - prev.point.position).unityNormalized
        let fMinDistanceToSpawn = spawnInterval(pressure01: cur.smoothedPressure)

        var vLastSpawnPos = prev.point.position

        var iVertIndex = cur.iVert
        var iTriIndex = cur.iTri
        var alpha = pressuredOpacity(cur.smoothedPressure)

        for i in 0 ..< iNumQuads {
          let salt = calculateSalt(iKnot, i)
          var vCenter = vLastSpawnPos
          var vRight = cur.nRight
          var vFacing = vMoveDirection

          if rotationVariance > 0.0001 {
            let qRotate = Quat.angleAxis(
              degrees: rng.inRange(salt &+ Self.kSaltRotation, -rotationVariance, rotationVariance),
              axis: cur.nSurface)
            vRight = qRotate.rotate(vRight)
            vFacing = qRotate.rotate(vFacing)
          }

          let fSize = pressuredRandomSize(cur.smoothedPressure, salt: salt &+ Self.kSaltPressure)
          // Unlike SprayBrush, the scalar product is formed first: v * (size * ratio * 0.5).
          let vForwardOffset = vFacing * (fSize * sizeRatio.x * 0.5)
          let vRightOffset = vRight * (fSize * sizeRatio.y * 0.5)
          vCenter += fSize * positionVariance * rng.inUnitSphere(salt &+ Self.kSaltPosition)

          setTri(iTriIndex, iVertIndex, 0, Self.BR, Self.BL, Self.FL)
          setTri(iTriIndex, iVertIndex, 1, Self.BR, Self.FL, Self.FR)

          if desc.randomizeAlpha {
            alpha = rng.inRange(salt &+ Self.kSaltAlpha, 0, 1)
          }

          let knotCreationTimeSinceLevelLoad = birthTimeClock.birthTime(timestampMs: cur.point.timestampMs)
          var tmp: Vec3

          setVert(iVertIndex, Self.BR, vCenter - vForwardOffset + vRightOffset, cur.nSurface, color, alpha)
          tmp = -vForwardOffset + vRightOffset
          setUv1(iVertIndex, Self.BR, Vec4(tmp, knotCreationTimeSinceLevelLoad))

          setVert(iVertIndex, Self.BL, vCenter - vForwardOffset - vRightOffset, cur.nSurface, color, alpha)
          tmp = -vForwardOffset - vRightOffset
          setUv1(iVertIndex, Self.BL, Vec4(tmp, knotCreationTimeSinceLevelLoad))

          setVert(iVertIndex, Self.FR, vCenter + vForwardOffset + vRightOffset, cur.nSurface, color, alpha)
          tmp = vForwardOffset + vRightOffset
          setUv1(iVertIndex, Self.FR, Vec4(tmp, knotCreationTimeSinceLevelLoad))

          setVert(iVertIndex, Self.FL, vCenter + vForwardOffset - vRightOffset, cur.nSurface, color, alpha)
          tmp = vForwardOffset - vRightOffset
          setUv1(iVertIndex, Self.FL, Vec4(tmp, knotCreationTimeSinceLevelLoad))

          iTriIndex += Self.kTrisInSolid * NS
          iVertIndex += Self.kVertsInSolid * NS

          vLastSpawnPos += vMoveDirection * fMinDistanceToSpawn
        }
      }
      prev = cur
    }
  }

  private func onChangedUVs(_ iKnot0: Int) {
    for iKnot in iKnot0 ..< knots.count {
      let cur = knots[iKnot]
      guard cur.hasGeometry else { continue }
      var iQuad = 0
      var iVertIndex = cur.iVert
      while iVertIndex < cur.iVert + cur.nVert {
        let salt = calculateSalt(iKnot, iQuad)
        // XXX (upstream): ignores the actual value of m_TextureAtlasV; any value > 1 means 2x2.
        if (desc.textureAtlasV ?? 0) > 1 {
          let rand = rng.inIntRange(salt &+ Self.kSaltAtlas, 0, 4)
          var offset = Self.textureAtlas00
          if rand == 1 { offset = Self.textureAtlas50 }
          else if rand == 2 { offset = Self.textureAtlas05 }
          else if rand == 3 { offset = Self.textureAtlas55 }

          setUv0(iVertIndex, Self.BL, Self.textureAtlas00 + offset)
          setUv0(iVertIndex, Self.FL, Self.textureAtlas50 + offset)
          setUv0(iVertIndex, Self.BR, Self.textureAtlas05 + offset)
          setUv0(iVertIndex, Self.FR, Self.textureAtlas55 + offset)
        } else {
          setUv0(iVertIndex, Self.BL, Vec2(0, 0))
          setUv0(iVertIndex, Self.FL, Vec2(1, 0))
          setUv0(iVertIndex, Self.BR, Vec2(0, 1))
          setUv0(iVertIndex, Self.FR, Vec2(1, 1))
        }
        iQuad += 1
        iVertIndex += Self.kVertsInSolid * NS
      }
    }
  }

  private func onChangedTangents(_ iKnot0: Int) {
    for iKnot in iKnot0 ..< knots.count {
      let cur = knots[iKnot]
      guard cur.hasGeometry else { continue }
      var iVertIndex = cur.iVert
      while iVertIndex < cur.iVert + cur.nVert {
        let vBL = geometry.vertices[iVertIndex + Self.BL * NS]
        let vFL = geometry.vertices[iVertIndex + Self.FL * NS]
        let vFacing = vFL - vBL

        setTangent(iVertIndex, Self.BL, vFacing)
        setTangent(iVertIndex, Self.BR, vFacing)
        setTangent(iVertIndex, Self.FL, vFacing)
        setTangent(iVertIndex, Self.FR, vFacing)
        iVertIndex += Self.kVertsInSolid * NS
      }
    }
  }

  private func numQuadsAllowed() -> Int {
    // Check if we have room for one more stride's worth of verts.
    // The maximum index in Unity is 0xfffe.
    let maxNumVerts = 0xffff
    let allowed = (maxNumVerts - numUsedVerts()) / (Self.kVertsInSolid * NS)
    return min(allowed, Self.kMaxQuadsPerKnot)
  }
}
