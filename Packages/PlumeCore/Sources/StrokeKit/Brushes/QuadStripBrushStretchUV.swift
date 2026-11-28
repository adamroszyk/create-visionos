// Copyright 2026 100visionapps. Portions derived from Tilt Brush, Copyright 2020 Google LLC.
// Licensed under the Apache License, Version 2.0. See LICENSE and NOTICE.
//
// Port of Assets/Scripts/Brushes/QuadStripBrushStretchUV.cs: u runs 0..1 over each segment
// (stretched by cumulative quad length), v selects a random texture-atlas row per segment.
//
// UV work is lazy: requests for the same segment are unioned and flushed when a request for a
// different segment arrives, in ApplyChangesToVisuals, or at finalize. Quad lengths are cached
// in quadLengths and only refreshed for the quads passed to updateUVs / updateUVsForQuad, so a
// flush can see stale lengths for quads touched up after their last refresh. That is part of
// Tilt Brush's output and is reproduced, not fixed.

import simd
import PlumeMath
import BrushKit

public final class QuadStripBrushStretchUV: QuadStripBrush {
  private struct UpdateUVRequest {
    var back = -1
    var front = -1
    var isValid: Bool { back != -1 }
    mutating func clear() { back = -1; front = -1 }
    mutating func set(_ back: Int, _ front: Int) { self.back = back; self.front = front }
  }

  /// Store the trailing width in uv0.z (prefab field; only Hypercolor sets it).
  public let storeWidthInTexcoord0Z: Bool
  private var quadLengths: [Float] = []
  private var updateUVRequest = UpdateUVRequest()

  init(storeWidthInTexcoord0Z: Bool, desc: BrushDescriptor, xf: TrTransform, color: SIMD4<Float>,
       sizePS: Float, seed: Int32, mode: BrushMode) {
    self.storeWidthInTexcoord0Z = storeWidthInTexcoord0Z
    super.init(desc: desc, xf: xf, color: color, sizePS: sizePS, seed: seed, mode: mode)
    quadLengths = Array(repeating: 0, count: numQuads)
    updateUVRequest.clear()
  }

  public override var vertexLayout: VertexLayout {
    var layout = VertexLayout()
    layout.useColors = true
    layout.useNormals = true
    layout.useTangents = true
    layout.texcoord0 = storeWidthInTexcoord0Z
      ? TexcoordInfo(size: 3, semantic: .xyIsUvZIsDistance)
      : TexcoordInfo(size: 2, semantic: .xyIsUv)
    layout.texcoord1 = TexcoordInfo(size: 0)
    return layout
  }

  /// Only called for the first quad of each solid.
  override func updateUVsForQuad(_ iQuadIndex: Int) {
    let fQuadLength = quadLength(geometry.vertices, iQuadIndex)
    quadLengths[iQuadIndex] = fQuadLength
    // Backface length is stored too (never summed).
    if enableBackfaces {
      assert(iQuadIndex % 2 == 0)
      quadLengths[iQuadIndex + 1] = fQuadLength
    }
  }

  override func updateUVsForSegment(_ iSegmentBack: Int, _ iSegmentFront: Int, _ size: Float) {
    var iSegmentFront = iSegmentFront
    if updateUVRequest.isValid && updateUVRequest.back != iSegmentBack {
      flushUpdateUVRequest()
    }
    if updateUVRequest.isValid {
      // Union of the two requests.
      iSegmentFront = max(iSegmentFront, updateUVRequest.front)
    }
    updateUVRequest.set(iSegmentBack, iSegmentFront)
  }

  public override func applyChangesToVisuals() {
    flushUpdateUVRequest()
    super.applyChangesToVisuals()
  }

  /// Computes UVs, tangents (and uv0.z) for the pending segment request.
  private func flushUpdateUVRequest() {
    let g = geometry
    guard updateUVRequest.isValid else { return }
    let iSegmentBack = updateUVRequest.back
    let iSegmentFront = updateUVRequest.front
    updateUVRequest.clear()

    let quadsPerSolid = enableBackfaces ? 2 : 1
    let numSolids = (iSegmentFront - iSegmentBack) / quadsPerSolid

    // Atlas row: (int)(r * numV). DistanceUV uses (int)(r * 3331) % numV instead.
    let fYStart: Float
    let fYEnd: Float
    do {
      let random01 = rng.in01(Int32(iSegmentBack * 6))
      let numV = desc.atlasV
      let iAtlas = Int(random01 * Float(numV))
      fYStart = Float(iAtlas) / Float(numV)
      fYEnd = Float(iAtlas + 1) / Float(numV)
    }

    var fSegmentLength: Float = 0
    var iSolid = 0
    while iSolid < numSolids {
      fSegmentLength += quadLengths[iSegmentBack + (iSolid * quadsPerSolid)]
      iSolid += 1
    }
    // Just enough to avoid NaNs; with zero length the UVs don't matter.
    if fSegmentLength == 0 { fSegmentLength = 1 }

    var fRunningLength: Float = 0
    iSolid = 0
    while iSolid < numSolids {
      let iQuadIndex = iSegmentBack + (iSolid * quadsPerSolid)
      let iVertIndex = iQuadIndex * 6
      let thisSolidLength = quadLengths[iQuadIndex]  // assumes frontface == backface length
      let fXStart = fRunningLength / fSegmentLength
      let fXEnd = (fRunningLength + thisSolidLength) / fSegmentLength
      fRunningLength += thisSolidLength

      g.uvs[iVertIndex] = Vec2(fXStart, fYStart)
      g.uvs[iVertIndex + 1] = Vec2(fXEnd, fYStart)
      g.uvs[iVertIndex + 2] = Vec2(fXStart, fYEnd)
      g.uvs[iVertIndex + 3] = Vec2(fXStart, fYEnd)
      g.uvs[iVertIndex + 4] = Vec2(fXEnd, fYStart)
      g.uvs[iVertIndex + 5] = Vec2(fXEnd, fYEnd)

      if storeWidthInTexcoord0Z {
        for i in 0 ..< 6 {
          g.uvws[iVertIndex + i] = Vec3(g.uvs[iVertIndex + i].x, g.uvs[iVertIndex + i].y, 0)
        }
      }
      iSolid += 1
    }

    BaseBrush.computeTangentSpaceForQuads(
      vertices: g.vertices, uvs: g.uvs, normals: g.normals, tangents: &g.tangents,
      stride: quadsPerSolid * 6, iVert0: iSegmentBack * 6, iVert1: iSegmentFront * 6)

    if storeWidthInTexcoord0Z {
      // uv0.z = trailing-edge width |v0 - v2|, the same for all 6 verts of the quad.
      iSolid = 0
      while iSolid < numSolids {
        let iVertIndex = (iSegmentBack + (iSolid * quadsPerSolid)) * 6
        let width = simd_length(g.vertices[iVertIndex + 0] - g.vertices[iVertIndex + 2])
        for i in 0 ..< 6 { g.uvws[iVertIndex + i].z = width }
        iSolid += 1
      }
    }

    if enableBackfaces {
      iSolid = 0
      while iSolid < numSolids {
        let iVertIndex = (iSegmentBack + (iSolid * quadsPerSolid)) * 6
        if storeWidthInTexcoord0Z {
          BaseBrush.mirrorQuadFace(&g.uvws, iVertIndex)
        } else {
          BaseBrush.mirrorQuadFace(&g.uvs, iVertIndex)
        }
        BaseBrush.mirrorTangents(&g.tangents, iVertIndex)
        iSolid += 1
      }
    }
  }

  override func updateUVs(_ iQuad0: Int, _ iQuad1: Int, _ size: Float) {
    // Store the lengths of the quads just created; this doesn't update UVs.
    let iNumQuadsPer = enableBackfaces ? 2 : 1
    var i = iQuad0
    while i < iQuad1 {
      updateUVsForQuad(i)
      i += iNumQuadsPer
    }
    // This is what (lazily) modifies the UVs.
    updateUVsForSegment(initialQuadIndex, iQuad1, size)
  }

  public override func finalizeBatchedBrush() -> GeometryPool {
    flushUpdateUVRequest()
    return super.finalizeBatchedBrush()
  }
}
