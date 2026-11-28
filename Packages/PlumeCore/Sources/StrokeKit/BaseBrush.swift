// Copyright 2026 100visionapps. Portions derived from Tilt Brush, Copyright 2020 Google LLC.
// Licensed under the Apache License, Version 2.0. See LICENSE and NOTICE.
//
// Port of Assets/Scripts/Brushes/BaseBrushScript.cs.
//
// COORDINATE SYSTEMS (from the original): brushes work in their parent's local space
// ("Local" ~= Canvas) and use the Pointer space ("_PS" suffix, ~= Room) only for density:
// POINTER_TO_LOCAL = m_LastSpawnXf.scale (the stroke's brushScale). Everything here is in
// Unity left-handed axes and Tilt Brush units (1 unit = 10 cm). See ADR 0003.
//
// Swift notes: brushes are classes (non-Sendable) confined to one thread or task, mirroring
// Unity's MonoBehaviour hierarchy so subclasses port line by line.

import simd
import PlumeMath
import BrushKit

/// Tilt Brush units.
public enum TBUnits {
  /// App.METERS_TO_UNITS
  public static let metersToUnits: Float = 10
  public static let unitsToMeters: Float = 0.1
}

/// How a brush is being driven.
public enum BrushMode: Sendable, Equatable {
  /// Live user input.
  case interactive
  /// Regenerating a saved stroke (BaseBrushScript.SetIsLoading).
  case loading
  /// Hover preview stroke (BaseBrushScript.SetPreviewMode).
  case preview
}

/// Converts a Unity `Color` (float, gamma space) to `Color32` the way Unity 2018.4 does:
/// truncation of clamp01(c) * 255. VERIFY against Unity (task GEO-COLOR-01).
@inlinable public func unityColor32(_ c: SIMD4<Float>) -> SIMD4<UInt8> {
  SIMD4(UInt8(Mathf.clamp01(c.x) * 255), UInt8(Mathf.clamp01(c.y) * 255),
        UInt8(Mathf.clamp01(c.z) * 255), UInt8(Mathf.clamp01(c.w) * 255))
}

/// One piece of a stroke's geometry together with the brush (descriptor) whose material draws it.
/// Brushes made of child brushes (ParentBrush) produce several of these per stroke.
public struct GeometryPart: Sendable, Equatable {
  public var brush: BrushDescriptor
  public var geometry: GeometryPool
  public init(brush: BrushDescriptor, geometry: GeometryPool) {
    self.brush = brush
    self.geometry = geometry
  }
}

open class BaseBrush {
  public static let previewDuration: Float = 0.2

  // MARK: State (names follow the C# fields)

  public let desc: BrushDescriptor
  public let canBatch: Bool
  public var enableBackfaces: Bool
  public internal(set) var previewMode = false
  public internal(set) var isLoading = false
  public var color: SIMD4<UInt8>
  public var lastSpawnXf: TrTransform
  public var lastSpawnPos: Vec3 { lastSpawnXf.translation }
  public var baseSizePS: Float
  public var rng: StatelessRng
  /// Supplies CurrentSketchTime (seconds) for timestamps and particle birth times.
  public var sketchTime: () -> Double = { 0 }

  /// - Parameters:
  ///   - xf: initial pointer transform in canvas space; `xf.scale` is the stroke's brushScale.
  ///   - color: stroke color as stored in the file (gamma floats).
  ///   - sizePS: brush size in pointer space (StrokeRecord.brushSize).
  public init(desc: BrushDescriptor, canBatch: Bool, xf: TrTransform, color: SIMD4<Float>,
              sizePS: Float, seed: Int32, mode: BrushMode) {
    precondition(sizePS != 0, "Set size and color first")
    self.desc = desc
    self.canBatch = canBatch
    self.enableBackfaces = desc.renderBackfaces
    self.color = unityColor32(color)
    self.baseSizePS = sizePS
    self.lastSpawnXf = xf
    self.rng = StatelessRng(seed: seed)
    switch mode {
    case .interactive: break
    case .loading: isLoading = true
    case .preview: previewMode = true
    }
  }

  // MARK: Accessors

  /// Pointer-to-local scale (the stroke's brushScale).
  public var strokeScale: Float { lastSpawnXf.scale }
  public var LOCAL_TO_POINTER: Float { 1 / lastSpawnXf.scale }
  public var POINTER_TO_LOCAL: Float { lastSpawnXf.scale }
  public var baseSizeLS: Float { baseSizePS * POINTER_TO_LOCAL }
  public var randomSeed: Int32 {
    get { rng.seed }
    set { rng = StatelessRng(seed: newValue) }
  }

  // MARK: Driving

  /// BaseBrushScript.UpdatePosition_LS. Returns true if permanent geometry was generated.
  @discardableResult
  public final func updatePositionLS(_ xf: TrTransform, pressure: Float) -> Bool {
    if isOutOfVerts() { return false }
    let ret = updatePositionImpl(pos: xf.translation, ori: xf.rotation, pressure: pressure)
    if ret { lastSpawnXf = xf }
    return ret
  }

  // MARK: To override

  open func resetBrushForPreview(_ localPointerXf: TrTransform) { lastSpawnXf = localPointerXf }
  open var vertexLayout: VertexLayout { fatalError("subclass must implement vertexLayout") }
  open func applyChangesToVisuals() {}
  open func numUsedVerts() -> Int { 0 }
  open func spawnInterval(pressure01: Float) -> Float { fatalError("subclass must implement spawnInterval") }
  open func alwaysRebuildPreviewBrush() -> Bool { false }
  open func decayBrush() {}
  open func needsStraightEdgeProxy() -> Bool { false }
  open func updatePositionImpl(pos: Vec3, ori: Quat, pressure: Float) -> Bool { fatalError("subclass must implement updatePositionImpl") }
  open func isOutOfVerts() -> Bool { false }
  open func shouldCurrentLineEnd() -> Bool { isOutOfVerts() }
  open func shouldDiscard() -> Bool { false }
  /// Geometry for batching (BaseBrushScript.FinalizeBatchedBrush). The live geometry, if any,
  /// may be reused afterwards only by calling a new stroke.
  open func finalizeBatchedBrush() -> GeometryPool { fatalError("subclass must implement finalizeBatchedBrush") }
  /// Geometry as it stands right now (for live-stroke rendering).
  open var currentGeometry: GeometryPool? { nil }

  /// `finalizeBatchedBrush` split by the brush whose material draws each piece. An ordinary brush draws
  /// everything with its own descriptor, so this is one part; a ParentBrush returns one part per distinct
  /// child brush. Callers that can draw several materials per stroke use this instead of
  /// `finalizeBatchedBrush`.
  open func finalizeParts() -> [GeometryPart] {
    [GeometryPart(brush: desc, geometry: finalizeBatchedBrush())]
  }

  /// `currentGeometry` split by drawing brush (see `finalizeParts`); empty while there is no geometry.
  open var currentParts: [GeometryPart] {
    currentGeometry.map { [GeometryPart(brush: desc, geometry: $0)] } ?? []
  }

  // MARK: Helpers for subclasses

  /// Brush size in local (canvas) space with pressure factored in.
  public final func pressuredSize(_ pressure01: Float) -> Float {
    let pmin = previewMode ? (desc.previewPressureSizeMin ?? 0.001) : desc.pressureSizeMin
    let multiplier = Mathf.lerp(pmin, 1, pressure01)
    return baseSizePS * POINTER_TO_LOCAL * multiplier
  }

  /// Brush size in local space with pressure and variance factored in.
  public final func pressuredRandomSize(_ pressure01: Float, salt: Int32) -> Float {
    let randomness = 1 + rng.in01(salt) * (desc.sizeVariance ?? 0)
    return pressuredSize(pressure01) * randomness
  }

  /// Opacity with pressure factored in, in [0, 1].
  public final func pressuredOpacity(_ pressure01: Float) -> Float {
    let range = desc.pressureOpacity
    let multiplier = Mathf.lerp(range.x, range.y, pressure01)
    return Mathf.clamp01(desc.opacityValue * multiplier)
  }

  // MARK: Static helpers

  /// Returns v flipped so it points in the same direction as `desired`.
  @inlinable public static func inDirectionOf(_ desired: Vec3, _ v: Vec3) -> Vec3 {
    simd_dot(v, desired) >= 0 ? v : -v
  }

  /// BaseBrushScript.ComputeSurfaceFrameNew. Always returns a left-handed frame.
  public static func computeSurfaceFrameNew(preferredRight vPreferredR: Vec3, nMove: Vec3, ori: Quat)
    -> (nRight: Vec3, nNormal: Vec3) {
    let nPointerF = ori.rotate(.unityForward)
    let nPointerU = ori.rotate(.unityUp)
    let vRight1 = inDirectionOf(vPreferredR, simd_cross(nPointerF, nMove))
    var vRight2 = inDirectionOf(vPreferredR, simd_cross(nPointerU, nMove))
    vRight2 *= abs(simd_dot(nPointerF, nMove))
    let nRight = (vRight1 + vRight2).unityNormalized
    let nNormal = simd_cross(nMove, nRight)
    return (nRight, nNormal)
  }

  /// BaseBrushScript.HashFloat01: hash a float into [0, 1).
  public static func hashFloat01(_ f: Float) -> Float {
    let K = 0.6180339887498949
    let val = K * Double(f)
    // Set the IEEE-754 exponent to 23 (shift away 23 bits of mantissa), drop the sign.
    let expMask: UInt64 = ((1 << 11) - 1) << 52
    let expBits: UInt64 = (UInt64(23 + 1023) << 52) & expMask
    let bits = (val.bitPattern & ~expMask) | expBits
    let shifted = Double(bitPattern: bits)
    return Float(abs(shifted.truncatingRemainder(dividingBy: 1)))
  }

  /// Copies the 6 vertices of a quad to the next 6 slots, reversing winding.
  public static func mirrorQuadFace<T>(_ a: inout [T], _ index: Int) {
    let d = index + 6
    a[d] = a[index]
    a[d + 1] = a[index + 2]
    a[d + 2] = a[index + 1]
    a[d + 3] = a[index + 3]
    a[d + 4] = a[index + 5]
    a[d + 5] = a[index + 4]
  }

  /// Mirrors tangents for a back quad (handedness flips).
  public static func mirrorTangents(_ a: inout [Vec4], _ index: Int) {
    mirrorQuadFace(&a, index)
    for i in 0 ..< 6 { a[index + 6 + i].w *= -1 }
  }

  /// ComputeST over three vertices given by explicit indices.
  public static func computeST(_ v: [Vec3], _ uv: [Vec2], base: Int, _ i0: Int, _ i1: Int, _ i2: Int)
    -> (s: Vec3, t: Vec3) {
    let v1 = v[base + i0], v2 = v[base + i1], v3 = v[base + i2]
    let w1 = uv[base + i0], w2 = uv[base + i1], w3 = uv[base + i2]
    let x1 = v2.x - v1.x, x2 = v3.x - v1.x
    let y1 = v2.y - v1.y, y2 = v3.y - v1.y
    let z1 = v2.z - v1.z, z2 = v3.z - v1.z
    let s1 = w2.x - w1.x, s2 = w3.x - w1.x
    let t1 = w2.y - w1.y, t2 = w3.y - w1.y
    let r: Float = 1 / (s1 * t2 - s2 * t1)
    let vS = Vec3(r * (t2 * x1 - t1 * x2), r * (t2 * y1 - t1 * y2), r * (t2 * z1 - t1 * z2))
    let vT = Vec3(r * (s1 * x2 - s2 * x1), r * (s1 * y2 - s2 * y1), r * (s1 * z2 - s2 * z1))
    return (vS, vT)
  }

  /// ComputeST for consecutive vertices base, base+1, base+2.
  public static func computeST(_ v: [Vec3], _ uv: [Vec2], base: Int) -> (s: Vec3, t: Vec3) {
    computeST(v, uv, base: base, 0, 1, 2)
  }

  /// ComputeTangentSpaceForQuads (see BaseBrushScript.cs for the vertex ordering diagram).
  /// `stride` is the vertex stride between front-facing quads; range is [iVert0, iVert1).
  public static func computeTangentSpaceForQuads(vertices: [Vec3], uvs: [Vec2], normals: [Vec3],
                                                 tangents: inout [Vec4], stride: Int,
                                                 iVert0: Int, iVert1: Int) {
    precondition((iVert1 - iVert0) % stride == 0)
    var iCur = iVert0
    while iCur < iVert1 {
      let n023 = normals[iCur]
      let n145 = normals[iCur + 1]
      let iPrev = iCur - stride
      let bHavePreviousQuad = iPrev >= iVert0
      let bHaveNextQuad = (iCur + stride) < iVert1

      let vS_012: Vec3
      let w: Float
      if bHavePreviousQuad {
        vS_012 = computeST(vertices, uvs, base: iCur).s
        w = tangents[iPrev].w
      } else {
        let st = computeST(vertices, uvs, base: iCur)
        vS_012 = st.s
        w = simd_dot(simd_cross(n023, vS_012), st.t) < 0 ? -1 : 1
      }
      let vS_345 = vS_012

      // Trailing edge: 0, 2, 3 (and previous quad's 1, 4, 5)
      do {
        var t02 = vS_012 - simd_dot(vS_012, n023) * n023
        let t3 = vS_345 - simd_dot(vS_345, n023) * n023
        let tmp = (t02 + t3).unityNormalized
        tangents[iCur + 2] = Vec4(tmp, w)
        tangents[iCur + 3] = tangents[iCur + 2]
        t02 = t02.unityNormalized
        tangents[iCur] = Vec4(t02, w)
        if bHavePreviousQuad {
          tangents[iPrev + 1] = tangents[iCur]
          tangents[iPrev + 4] = tangents[iCur]
          tangents[iPrev + 5] = tangents[iCur + 2]
        }
      }
      // Leading edge: 1, 4, 5
      if !bHaveNextQuad {
        let t1 = vS_012 - simd_dot(vS_012, n145) * n145
        var t45 = vS_345 - simd_dot(vS_345, n145) * n145
        let tmp = (t1 + t45).unityNormalized
        tangents[iCur + 1] = Vec4(tmp, w)
        tangents[iCur + 4] = tangents[iCur + 1]
        t45 = t45.unityNormalized
        tangents[iCur + 5] = Vec4(t45, w)
      }
      iCur += stride
    }
  }
}

// MARK: - MathUtils helpers used by brushes

public enum BrushMath {
  /// MathUtils.ComputeMinimalRotationFrame, including the original's collinearity check
  /// (`Dot(up, tangent) < .01`, not `abs(dot) > .99`), which must be replicated verbatim
  /// because it decides the starting twist of every tube.
  public static func computeMinimalRotationFrame(tangent: Vec3, previousFrame: Quat?, bootstrap: Quat) -> Quat {
    guard let prev = previousFrame else {
      var desiredUp = bootstrap.rotate(.unityUp)
      if simd_dot(desiredUp, tangent) < 0.01 {
        desiredUp = bootstrap.rotate(.unityRight)
      }
      return Quat.lookRotation(forward: tangent, up: desiredUp)
    }
    let nPrevTangent = prev.rotate(.unityForward)
    let minimal = Quat.fromToRotation(from: nPrevTangent, to: tangent)
    return minimal * prev
  }

  /// Unity `Vector3.Angle` in degrees.
  public static func vectorAngle(_ from: Vec3, _ to: Vec3) -> Float {
    let denom = (simd_length_squared(from) * simd_length_squared(to)).squareRoot()
    if denom < 1e-15 { return 0 }
    let d = Mathf.clamp(simd_dot(from, to) / denom, -1, 1)
    return acos(d) * Mathf.rad2Deg
  }

  /// Unity `Vector3.Slerp` (t clamped): interpolates direction and magnitude.
  public static func vectorSlerp(_ a: Vec3, _ b: Vec3, _ t: Float) -> Vec3 {
    let t = Mathf.clamp01(t)
    let la = simd_length(a), lb = simd_length(b)
    if la < 1e-6 || lb < 1e-6 { return Vec3.lerp(a, b, t) }
    let na = a / la, nb = b / lb
    let d = Mathf.clamp(simd_dot(na, nb), -1, 1)
    let theta = acos(d)
    let len = Mathf.lerpUnclamped(la, lb, t)
    if theta < 1e-5 { return Vec3.lerp(a, b, t) }
    if theta > .pi - 1e-5 {
      // Opposite vectors: rotate around any perpendicular axis.
      var axis = simd_cross(na, Vec3(1, 0, 0))
      if simd_length_squared(axis) < 1e-6 { axis = simd_cross(na, Vec3(0, 1, 0)) }
      let q = simd_quatf(angle: theta * t, axis: simd_normalize(axis))
      return q.act(na) * len
    }
    let s = sin(theta)
    let dir = (sin((1 - t) * theta) / s) * na + (sin(t * theta) / s) * nb
    return simd_normalize(dir) * len
  }
}
