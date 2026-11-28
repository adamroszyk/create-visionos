// Copyright 2026 100visionapps. Portions derived from Tilt Brush, Copyright 2020 Google LLC.
// Licensed under the Apache License, Version 2.0. See LICENSE and NOTICE.
//
// Port of Assets/Scripts/Brushes/GeniusParticlesBrush.cs (Bubbles, Dots, Embers, Smoke, Snow,
// Stars). Particles are evenly spaced by arc length along the raw knot polyline; each is a
// randomly oriented CPU quad that the vertex shader re-billboards about its centre
// (Assets/Shaders/Include/Particles.cginc).
//
// Vertex data contract (per particle: 4 vertices, 2 triangles, single-sided):
//   position   corner of a randomly rotated quad (only |corner - centre| matters to shaders)
//   normal     particle centre, a *position* (normalSemantic = .position)
//   texcoord0  (u, v, roll in radians, birth time); birth time < 0 marks preview particles
//   texcoord1  xyz = origin (knot-interpolated spawn point), a position
//              w   = PLUME EXTENSION: corner index 0...3 in build order (BR, BL, FR, FL).
//                    Unity's uv1 is float3, so .w is unused upstream; the shader used
//                    SV_VertexID % 4 instead (bUseVertexIds), which Metal cannot provide
//                    reliably for batched draws. The layout still declares size 3 to match
//                    Tilt Brush; packers must read .w for the corner, and anything that
//                    transforms texcoord1 must leave .w alone.

import simd
import PlumeMath
import BrushKit
import TiltFormat

enum ParticlesRegistration {
  static let maker: BrushFactory.Maker? = { desc, xf, color, sizePS, seed, mode in
    GeniusParticlesBrush(desc: desc, xf: xf, color: color, sizePS: sizePS, seed: seed, mode: mode)
  }
}

public final class GeniusParticlesBrush: GeometryBrush {
  static let kSpawnInterval_PS: Float = 0.0025 * TBUnits.metersToUnits
  static let kSingleParticleTriggerPressure: Float = 0.8
  static let kVertsInSolid = 4
  static let kTrisInSolid = 2

  // Values used to compute "salt"; see StatelessRng docs for more detail.
  static let kSaltMaxParticlesPerKnot = 16
  static let kSaltMaxSaltsPerParticle = 16
  static let kSaltPressure: Int32 = 0
  static let kSaltAlpha: Int32 = kSaltPressure + 1
  static let kSaltOnSphere: Int32 = kSaltAlpha + 1    // OnUnitSphere uses 2 salts
  static let kSaltRotation: Int32 = kSaltOnSphere + 2 // Rotation uses 3 salts
  static let kSaltRoll: Int32 = kSaltRotation + 3
  static let kSaltAtlas: Int32 = kSaltRoll + 1
  // next is kSaltAtlas + 1 (total used is 9)

  static let kBr = 0  // back right  (top)
  static let kBl = 1  // back left   (top)
  static let kFr = 2  // front right (top)
  static let kFl = 3  // front left  (top)

  static let textureAtlas00 = Vec4(0.0, 0.0, 0.0, 0.0)
  static let textureAtlas05 = Vec4(0.0, 0.5, 0.0, 0.0)
  static let textureAtlas50 = Vec4(0.5, 0.0, 0.0, 0.0)
  static let textureAtlas55 = Vec4(0.5, 0.5, 0.0, 0.0)

  private var decayTimers: [Float] = []
  /// Number of knots popped off the front by decayBrush(); keeps RNG values from being reused.
  public private(set) var decayedKnots = 0
  /// Total pointer path length since the stroke started (-1 before the first update).
  private var distancePointerTravelled: Float = -1
  private var lastPos: Vec3 = .zero
  /// Cache of the stroke length at each knot; [0] is always 0.
  private var lengthsAtKnot: [Float] = [0]
  /// Arc-length spacing between particles (local units). Fixed for the stroke.
  public let particleSpawnInterval: Float
  private let particleSizeScale: Float
  private var particleMeshFinalized = false

  /// Frame time used by `decayBrush()` (Unity's Time.deltaTime). Set it per frame in preview.
  public var decayDeltaTime: Float = 1.0 / 90.0
  /// Converts knot timestamps to the birth times stored in texcoord0.w.
  /// Shaders also need `_GeniusParticlePreviewLifetime = BaseBrush.previewDuration`.
  public var birthTimeClock = BirthTimeClock()

  public init(desc: BrushDescriptor, xf: TrTransform, color: SIMD4<Float>, sizePS: Float,
              seed: Int32, mode: BrushMode) {
    // GeniusParticlesBrush.InitBrush; POINTER_TO_LOCAL is xf.scale (BaseBrush.lastSpawnXf).
    particleSpawnInterval = (Self.kSpawnInterval_PS * xf.scale) / (desc.particleRate ?? 1)
    particleSizeScale = (desc.particleSpeed ?? 0) / desc.sizeMin
    super.init(desc: desc, canBatch: true, upperBoundVertsPerKnot: Self.kVertsInSolid,
               doubleSided: false, smoothPositions: false, layout: Self.makeVertexLayout(),
               xf: xf, color: color, sizePS: sizePS, seed: seed, mode: mode)
  }

  static func makeVertexLayout() -> VertexLayout {
    var layout = VertexLayout()
    layout.texcoord0 = TexcoordInfo(size: 4, semantic: .xyIsUv)
    layout.texcoord1 = TexcoordInfo(size: 3, semantic: .position)  // .w = corner index, see header
    layout.useNormals = true
    layout.normalSemantic = .position
    layout.useColors = true
    layout.useTangents = false
    // bUseVertexIds -> texcoord1.w; bFbxExportNormalAsTexcoord1 is an exporter concern.
    return layout
  }

  public override var vertexLayout: VertexLayout { geometry.layout }

  func calculateSalt(_ knotIndex: Int, _ particleIndex: Int) -> Int32 {
    // Act as if the preview stroke is one very long stroke, and we're only generating
    // the geometry for the very tail end of it.
    let pretendKnotIndex = knotIndex + decayedKnots
    return Int32(truncatingIfNeeded: Self.kSaltMaxSaltsPerParticle * (
      pretendKnotIndex * Self.kSaltMaxParticlesPerKnot + particleIndex))
  }

  public override func spawnInterval(pressure01: Float) -> Float { particleSpawnInterval }

  /// The most recent knot's distance is the total pointer path length (lagging one update),
  /// so once the stroke is longer than one interval every update is kept.
  public override func distanceFromKnot(_ knotIndex: Int, _ pos: Vec3) -> Float {
    var distance = super.distanceFromKnot(knotIndex, pos)
    if knotIndex == knots.count - 2 {
      distance = distancePointerTravelled
    }
    return distance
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

    if knotsToShift > 0 {
      if knotsToShift < lengthsAtKnot.count {
        // Reduce the calculated length cache only by multiples of the spawn interval.
        let lengthReduction = (lengthsAtKnot[knotsToShift] / particleSpawnInterval).rounded(.down)
          * particleSpawnInterval
        let newCount = lengthsAtKnot.count - knotsToShift
        for i in 1 ..< max(newCount, 1) {
          lengthsAtKnot[i] = lengthsAtKnot[i + knotsToShift] - lengthReduction
        }
        Self.setCount(&lengthsAtKnot, max(newCount, 1))
      } else {
        lengthsAtKnot = [0]  // Cache never covered these knots; rebuild lazily.
      }
    }

    decayedKnots += knotsToShift
  }

  public override func updatePositionImpl(pos: Vec3, ori: Quat, pressure: Float) -> Bool {
    let result = super.updatePositionImpl(pos: pos, ori: ori, pressure: pressure)
    if distancePointerTravelled < 0 {
      distancePointerTravelled = 0
    } else {
      distancePointerTravelled += (pos - lastPos).magnitude
    }
    lastPos = pos

    if previewMode && result { decayTimers.append(0) }
    return result
  }

  public override func resetBrushForPreview(_ localPointerXf: TrTransform) {
    super.resetBrushForPreview(localPointerXf)
    decayTimers.removeAll()
  }

  // MARK: Geometry

  /// Particles are evenly spaced along the stroke (dist = n * spacing) and placed by
  /// interpolating between the knots that bracket that distance. The last knot gets one
  /// extra "hanging" particle at the pointer while drawing; finalize removes it.
  public override func controlPointsChanged(_ firstKnotIndex: Int) {
    let numKnots = knots.count
    let previousIndex = firstKnotIndex == 0 ? 0 : firstKnotIndex - 1

    invalidateLengthsFromKnot(firstKnotIndex)

    // Set up the space in the mesh for the particles for each knot
    var particlesAtPrev = totalParticlesAtKnot(previousIndex)
    for knotIndex in firstKnotIndex ..< numKnots {
      let particlesAtCur = totalParticlesAtKnot(knotIndex)
      var particlesForKnot = particlesAtCur - particlesAtPrev
      // The hanging particle on the user's pointer.
      if knotIndex == numKnots - 1 {
        particlesForKnot += 1
      }
      setGeometrySpaceForKnot(knotIndex, particlesForKnot)
      particlesAtPrev = particlesAtCur
    }

    // Allocate space in the geometry for the particles
    resizeGeometry()

    var prev = knots[previousIndex]
    particlesAtPrev = totalParticlesAtKnot(previousIndex)
    var prevLength = strokeLengthAtKnot(previousIndex)
    // Generate the geometry for the particles for each knot
    for knotIndex in firstKnotIndex ..< numKnots {
      let cur = knots[knotIndex]
      let particlesForKnot = cur.nTri / Self.kTrisInSolid
      let curLength = strokeLengthAtKnot(knotIndex)

      for i in 0 ..< particlesForKnot {
        // Work out position of particle by interpolating between previous and current knot.
        let particleDistOnStroke = Float(particlesAtPrev + i) * particleSpawnInterval
        let lerpRatio = Mathf.inverseLerp(prevLength, curLength, particleDistOnStroke)
        var particlePos = Vec3.lerp(prev.point.position, cur.point.position, lerpRatio)
        // Creating the extra hanging particle on the user's pointer.
        if knotIndex == numKnots - 1 && i == particlesForKnot - 1 {
          particlePos = cur.point.position
        }
        let salt = calculateSalt(knotIndex, i)
        let size = pressuredRandomSize(cur.smoothedPressure, salt: salt &+ Self.kSaltPressure)
        createParticleGeometry(knotIndex, i, particlePos, size)
      }

      // Not totalParticlesAtKnot(): differs only for knot 0, which is never iterated here.
      particlesAtPrev = SprayMath.floorToInt(curLength / particleSpawnInterval) + 1
      prevLength = curLength
      prev = cur
    }
  }

  public override func finalizeBatchedBrush() -> GeometryPool {
    finalizeParticleMesh()
    return super.finalizeBatchedBrush()
  }

  /// Length of the stroke at a knot, cached after the first computation.
  private func strokeLengthAtKnot(_ knotIndex: Int) -> Float {
    let numLengths = lengthsAtKnot.count
    if knotIndex < numLengths {
      return lengthsAtKnot[knotIndex]
    }
    precondition(knotIndex != 0 && numLengths > 0)  // lengthsAtKnot[0] is always set to 0.
    var prev = knots[numLengths - 1]
    var length = lengthsAtKnot[numLengths - 1]
    for i in numLengths ... knotIndex {
      let cur = knots[i]
      let interKnot = (cur.point.position - prev.point.position).magnitude
      length += interKnot
      lengthsAtKnot.append(length)
      prev = cur
    }
    return length
  }

  /// Invalidates the length cache from a specific knot onwards (List.SetCount semantics).
  private func invalidateLengthsFromKnot(_ knotIndex: Int) {
    Self.setCount(&lengthsAtKnot, max(knotIndex, 1))
  }

  /// How many particles the stroke has once it reaches a knot.
  private func totalParticlesAtKnot(_ knotIndex: Int) -> Int {
    // The particle for knot 0 is actually attached to knot 1, so knot 0 always returns 0.
    if knotIndex == 0 { return 0 }
    return SprayMath.floorToInt(strokeLengthAtKnot(knotIndex) / particleSpawnInterval) + 1
  }

  private func finalizeParticleMesh() {
    // Not guarded upstream (called exactly once there); a second call would drop another particle.
    guard !particleMeshFinalized else { return }
    particleMeshFinalized = true

    // Remove the last particle, as it is only there to hang on the user's pointer as they draw.
    do {
      var final = knots[knots.count - 1]
      if final.nTri <= Self.kTrisInSolid * NS {
        knots.removeLast()
      } else {
        final.nTri -= Self.kTrisInSolid * NS
        final.nVert -= Self.kVertsInSolid * NS
        knots[knots.count - 1] = final
      }
      resizeGeometry()
    }

    // If there's only one particle, make sure the pressure is of at least a minimum value.
    if knots.count == 2 {
      let final = knots[1]
      let lastParticle = (final.nTri / Self.kTrisInSolid) - 1
      guard lastParticle >= 0 else { return }  // unreachable: knot 1 always owns >= 1 particle
      let pressure = max(Self.kSingleParticleTriggerPressure, final.smoothedPressure)
      let salt = calculateSalt(1, lastParticle)
      let size = pressuredRandomSize(pressure, salt: salt)
      // Use knot 0's position: that is where the particle was placed, whereas the pointer may
      // have moved for knot 1, which is the one the original particle was attached to.
      let pos = knots[0].point.position
      createParticleGeometry(1, lastParticle, pos, size)
    }
  }

  private func setGeometrySpaceForKnot(_ knotIndex: Int, _ particleCount: Int) {
    var cur = knots[knotIndex]
    // C# uses `new Knot()` (all zero) as the predecessor of knot 0.
    let prev: (iTri: Int, nTri: Int, iVert: Int, nVert: Int, pos: Vec3) = knotIndex > 0
      ? (knots[knotIndex - 1].iTri, knots[knotIndex - 1].nTri, knots[knotIndex - 1].iVert,
         knots[knotIndex - 1].nVert, knots[knotIndex - 1].point.position)
      : (0, 0, 0, 0, .zero)
    cur.iTri = prev.iTri + prev.nTri
    cur.iVert = prev.iVert + prev.nVert
    cur.length = (cur.point.position - prev.pos).magnitude
    cur.nRight = Vec3(1, 0, 0)  // Vector2.right widened to Vector3
    cur.nTri = SprayMath.ushort(Self.kTrisInSolid * particleCount)
    cur.nVert = SprayMath.ushort(Self.kVertsInSolid * particleCount)
    knots[knotIndex] = cur
  }

  /// The particle centre goes in the vertex normal so the shader can align the quad with
  /// the camera.
  private func createParticleGeometry(_ knotIndex: Int, _ particleIndex: Int, _ pos: Vec3, _ size: Float) {
    let cur = knots[knotIndex]
    let vertIndex = cur.iVert + particleIndex * Self.kVertsInSolid * NS
    let triIndex = cur.iTri + particleIndex * Self.kTrisInSolid * NS
    let salt = calculateSalt(knotIndex, particleIndex)

    let alpha: Float
    if desc.randomizeAlpha {
      alpha = rng.in01(salt &+ Self.kSaltAlpha)
    } else {
      // Not PressuredOpacity(): no clamp here.
      let range = desc.pressureOpacity
      alpha = desc.opacityValue * Mathf.lerp(range.x, range.y, cur.smoothedPressure)
    }

    let randomOffset = rng.onUnitSphere(salt &+ Self.kSaltOnSphere) * size * particleSizeScale
    let center = pos + randomOffset
    let randomDirection = rng.rotation(salt &+ Self.kSaltRotation)

    let upOffset = randomDirection.rotate(Vec3.unityUp * size * 0.5)
    let rightOffset = randomDirection.rotate(Vec3.unityRight * size * 0.5)

    setTri(triIndex, vertIndex, 0, Self.kBr, Self.kBl, Self.kFl)
    setTri(triIndex, vertIndex, 1, Self.kBr, Self.kFl, Self.kFr)

    setVert(vertIndex, Self.kBr, center - upOffset + rightOffset, center, color, alpha)
    setVert(vertIndex, Self.kBl, center - upOffset - rightOffset, center, color, alpha)
    setVert(vertIndex, Self.kFr, center + upOffset + rightOffset, center, color, alpha)
    setVert(vertIndex, Self.kFl, center + upOffset - rightOffset, center, color, alpha)

    // Loaded strokes get timestamps from the current sketch time, not the file, so birth
    // times are never in the future.
    let knotCreationTimeSinceLevelLoad = birthTimeClock.birthTime(timestampMs: cur.point.timestampMs)
    // Time is negative in preview mode to tell the shader to shrink the particle away.
    let time = previewMode ? -knotCreationTimeSinceLevelLoad : knotCreationTimeSinceLevelLoad
    let halfRotateRange = (desc.particleInitialRotationRange ?? 0) / 2
    let rotation = rng.inRange(salt &+ Self.kSaltRoll, -halfRotateRange, halfRotateRange) * Mathf.deg2Rad

    // Time and rotation are packed into texcoord0, the spawn origin into texcoord1.
    let uv0 = Vec4(0, 0, rotation, time)
    let uv1 = pos

    if (desc.textureAtlasV ?? 0) > 1 {
      let rand = rng.inIntRange(salt &+ Self.kSaltAtlas, 0, 4)
      var offset = Self.textureAtlas00
      if rand == 1 { offset = Self.textureAtlas50 }
      else if rand == 2 { offset = Self.textureAtlas05 }
      else if rand == 3 { offset = Self.textureAtlas55 }

      setUv0(vertIndex, Self.kBl, Self.textureAtlas00 + offset + uv0)
      setUv0(vertIndex, Self.kFl, Self.textureAtlas50 + offset + uv0)
      setUv0(vertIndex, Self.kBr, Self.textureAtlas05 + offset + uv0)
      setUv0(vertIndex, Self.kFr, Self.textureAtlas55 + offset + uv0)
    } else {
      setUv0(vertIndex, Self.kBl, uv0 + (Self.textureAtlas00 * 2))
      setUv0(vertIndex, Self.kFl, uv0 + (Self.textureAtlas50 * 2))
      setUv0(vertIndex, Self.kBr, uv0 + (Self.textureAtlas05 * 2))
      setUv0(vertIndex, Self.kFr, uv0 + (Self.textureAtlas55 * 2))
    }
    // PLUME EXTENSION: texcoord1.w = corner index (Unity SV_VertexID % 4); see file header.
    setUv1(vertIndex, Self.kBl, Vec4(uv1, Float(Self.kBl)))
    setUv1(vertIndex, Self.kFl, Vec4(uv1, Float(Self.kFl)))
    setUv1(vertIndex, Self.kBr, Vec4(uv1, Float(Self.kBr)))
    setUv1(vertIndex, Self.kFr, Vec4(uv1, Float(Self.kFr)))
  }

  /// C# List<T>.SetCount: truncate, or pad with zeros.
  private static func setCount(_ a: inout [Float], _ n: Int) {
    if n < a.count { a.removeLast(a.count - n) } else if n > a.count { a.append(contentsOf: repeatElement(0, count: n - a.count)) }
  }
}
