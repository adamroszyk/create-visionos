// Copyright 2026 100visionapps. Portions derived from Tilt Brush, Copyright 2020 Google LLC.
// Licensed under the Apache License, Version 2.0. See LICENSE and NOTICE.
//
// Port of Assets/Scripts/Brushes/SprayBrush.cs (CoarseBristles, Leaves, Splatter, DotMarker).
// MidpointPlusLifetimeSprayBrush.cs lives next door in MidpointPlusLifetimeSprayBrush.swift.
//
// Every knot scatters randomly rotated, sized and jittered quads along the segment from the
// previous knot. All randomness comes from StatelessRng keyed by (knot, quad) salts, so knot
// and quad counts must match Tilt Brush exactly for the scatter to match.

import simd
import PlumeMath
import BrushKit
import TiltFormat

/// Registers both spray families (`.spray` and `.lifetimeSpray`) with BrushFactory.
enum SprayRegistration {
  static let maker: BrushFactory.Maker? = { desc, xf, color, sizePS, seed, mode in
    if case .lifetimeSpray = desc.geometryConfig {
      return MidpointPlusLifetimeSprayBrush(desc: desc, xf: xf, color: color, sizePS: sizePS, seed: seed, mode: mode)
    }
    return SprayBrush(desc: desc, xf: xf, color: color, sizePS: sizePS, seed: seed, mode: mode)
  }
}

/// Birth time of time-animated geometry (lifetime spray and genius particles):
/// `App.SketchTimeToLevelLoadTime(knot.m_TimestampMs * .001)`, or 0 when
/// `App.Config.m_ForceDeterministicBirthTimeForExport` is set.
///
/// Tilt Brush shaders compare birth times with `_Time.y` (seconds since level load), so the
/// renderer must feed its time uniform from the same clock: with the default
/// `sketchTimeBase = 0` that clock is sketch time (BaseBrush.sketchTime).
public struct BirthTimeClock: Sendable, Equatable {
  /// App.m_sketchTimeBase: level-load time minus sketch time.
  public var sketchTimeBase: Double
  /// App.Config.m_ForceDeterministicBirthTimeForExport.
  public var forceDeterministic: Bool

  public init(sketchTimeBase: Double = 0, forceDeterministic: Bool = false) {
    self.sketchTimeBase = sketchTimeBase
    self.forceDeterministic = forceDeterministic
  }

  public func birthTime(timestampMs: UInt32) -> Float {
    forceDeterministic ? 0 : Float(Double(timestampMs) * 0.001 + sketchTimeBase)
  }
}

public final class SprayBrush: GeometryBrush {
  static let kVertsInSolid = 4
  static let kTrisInSolid = 2
  static let kMaxQuadsPerKnot = 500

  // Values used to compute "salt"; see StatelessRng docs for more detail.
  static let kSaltMaxQuadsPerKnot = 12
  static let kSaltMaxSaltsPerQuad = 10
  static let kSaltPressure: Int32 = 0
  static let kSaltRotation: Int32 = kSaltPressure + 1
  static let kSaltPosition: Int32 = kSaltRotation + 1  // InUnitSphere uses 3 salts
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

  private var decayTimers: [Float] = []
  /// Number of knots popped off the front by decayBrush(); keeps RNG values from being reused.
  public private(set) var decayedKnots = 0
  /// Frame time used by `decayBrush()` (Unity's Time.deltaTime). Set it per frame in preview.
  public var decayDeltaTime: Float = 1.0 / 90.0

  public init(desc: BrushDescriptor, xf: TrTransform, color: SIMD4<Float>, sizePS: Float,
              seed: Int32, mode: BrushMode) {
    super.init(desc: desc, canBatch: true, upperBoundVertsPerKnot: Self.kVertsInSolid,
               doubleSided: true, smoothPositions: false, layout: Self.makeVertexLayout(),
               xf: xf, color: color, sizePS: sizePS, seed: seed, mode: mode)
    // SprayBrush.InitBrush
    setDoubleSided(desc.renderBackfaces)
  }

  static func makeVertexLayout() -> VertexLayout {
    var layout = VertexLayout()
    layout.texcoord0 = TexcoordInfo(size: 2, semantic: .xyIsUv)
    layout.texcoord1 = TexcoordInfo(size: 0)
    layout.useNormals = true
    layout.useColors = true
    layout.useTangents = true
    return layout
  }

  public override var vertexLayout: VertexLayout { geometry.layout }

  func calculateSalt(_ knotIndex: Int, _ quadIndex: Int) -> Int32 {
    // Act as if the preview stroke is one very long stroke, and we're only generating
    // the geometry for the very tail end of it.
    let pretendKnotIndex = knotIndex + decayedKnots
    // If there are lots of quads in this knot, don't take random numbers from
    // adjacent knots; cycle around and reuse this knot's random numbers.
    return Int32(truncatingIfNeeded: Self.kSaltMaxSaltsPerQuad * (
      pretendKnotIndex * Self.kSaltMaxQuadsPerKnot + quadIndex % Self.kSaltMaxQuadsPerKnot))
  }

  public override func spawnInterval(pressure01: Float) -> Float {
    pressuredSize(pressure01) / (desc.sprayRateMultiplier ?? 1)
  }

  public override func alwaysRebuildPreviewBrush() -> Bool { false }
  public override func needsStraightEdgeProxy() -> Bool { true }

  // MARK: Preview decay

  public override func decayBrush() { decayBrush(deltaTime: decayDeltaTime) }

  public func decayBrush(deltaTime: Float) {
    var knotsToShift = 0
    // Decay the preview by counting the number of decay timers that have expired
    // and deleting that many knots from the beginning.
    for i in decayTimers.indices {
      decayTimers[i] += deltaTime
      if decayTimers[i] > BaseBrush.previewDuration { knotsToShift += 1 }
    }
    // C# Debug.Asserts knots.count - 2 == timers.count; clamp instead of trapping.
    knotsToShift = min(knotsToShift, max(knots.count - 2, 0))
    decayTimers.removeFirst(knotsToShift)
    removeInitialKnots(knotsToShift)
    decayedKnots += knotsToShift
  }

  public override func resetBrushForPreview(_ localPointerXf: TrTransform) {
    super.resetBrushForPreview(localPointerXf)
    decayTimers.removeAll()
  }

  public override func updatePositionImpl(pos: Vec3, ori: Quat, pressure: Float) -> Bool {
    let keep = super.updatePositionImpl(pos: pos, ori: ori, pressure: pressure)
    if keep && previewMode { decayTimers.append(0) }
    return keep
  }

  // MARK: Geometry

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

        // Geometry is sized against the vertex count *before* this pass's resizeGeometry().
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
          // Evaluation order matches C#: ((v * size) * ratio) * 0.5.
          let vForwardOffset = vFacing * fSize * sizeRatio.x * 0.5
          let vRightOffset = vRight * fSize * sizeRatio.y * 0.5
          vCenter += fSize * positionVariance * rng.inUnitSphere(salt &+ Self.kSaltPosition)

          setTri(iTriIndex, iVertIndex, 0, Self.BR, Self.BL, Self.FL)
          setTri(iTriIndex, iVertIndex, 1, Self.BR, Self.FL, Self.FR)

          if desc.randomizeAlpha {
            alpha = rng.inRange(salt &+ Self.kSaltAlpha, 0, 1)
          }

          setVert(iVertIndex, Self.BR, vCenter - vForwardOffset + vRightOffset, cur.nSurface, color, alpha)
          setVert(iVertIndex, Self.BL, vCenter - vForwardOffset - vRightOffset, cur.nSurface, color, alpha)
          setVert(iVertIndex, Self.FR, vCenter + vForwardOffset + vRightOffset, cur.nSurface, color, alpha)
          setVert(iVertIndex, Self.FL, vCenter + vForwardOffset - vRightOffset, cur.nSurface, color, alpha)

          iTriIndex += Self.kTrisInSolid * NS
          iVertIndex += Self.kVertsInSolid * NS

          // Accumulated (not i * interval), as in C#.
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

/// Small C#-semantics helpers shared by the spray and particle ports.
enum SprayMath {
  /// C# `(int)f` on x86/x64 (cvttss2si): truncates; NaN and out-of-range give int.MinValue.
  /// Spray then computes `(ushort)(int.MinValue * k)`, which is 0 quads, so a degenerate
  /// spawn interval (0 or NaN) yields no geometry instead of a trap.
  static func csharpInt(_ f: Float) -> Int {
    guard f.isFinite, f >= -2_147_483_648, f < 2_147_483_648 else { return Int(Int32.min) }
    return Int(f)
  }

  /// C# `Mathf.FloorToInt(f)` = `(int)Math.Floor(f)`, with the same out-of-range behaviour.
  static func floorToInt(_ f: Float) -> Int {
    csharpInt(f.rounded(.down))
  }

  /// C# `(ushort)(int expression)`: wraps modulo 2^16 (unchecked int arithmetic first).
  static func ushort(_ v: Int) -> Int {
    Int(UInt16(truncatingIfNeeded: Int32(truncatingIfNeeded: v)))
  }

  static func sizeRatio(_ desc: BrushDescriptor) -> Vec2 {
    guard let r = desc.sizeRatio, r.count >= 2 else { return Vec2(1, 1) }
    return Vec2(r[0], r[1])
  }
}
