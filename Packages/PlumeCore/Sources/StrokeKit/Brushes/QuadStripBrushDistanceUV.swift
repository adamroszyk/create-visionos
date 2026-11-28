// Copyright 2026 100visionapps. Portions derived from Tilt Brush, Copyright 2020 Google LLC.
// Licensed under the Apache License, Version 2.0. See LICENSE and NOTICE.
//
// Port of Assets/Scripts/Brushes/QuadStripBrushDistanceUV.cs: u advances with distance
// (tileRate * length / size) from a random start per segment; vertex alpha is replaced by a
// distance fade that is 0 at the segment start and at the live tip. The pressured opacity
// written by AppendLeadingQuad is therefore overwritten for these brushes.

import simd
import PlumeMath
import BrushKit

public final class QuadStripBrushDistanceUV: QuadStripBrush {
  static let kOpacityFadeDistanceMeters_PS: Float = 0.025

  private struct UpdateTangentRequest {
    var back = -1
    var front = -1
    var isValid: Bool { back != -1 }
    mutating func clear() { back = -1; front = -1 }
    mutating func set(_ back: Int, _ front: Int) { self.back = back; self.front = front }
  }

  private var updateTangentRequest = UpdateTangentRequest()

  override init(desc: BrushDescriptor, xf: TrTransform, color: SIMD4<Float>, sizePS: Float, seed: Int32,
                mode: BrushMode) {
    super.init(desc: desc, xf: xf, color: color, sizePS: sizePS, seed: seed, mode: mode)
    updateTangentRequest.clear()
  }

  public override func resetBrushForPreview(_ localPointerXf: TrTransform) {
    super.resetBrushForPreview(localPointerXf)
    updateTangentRequest.clear()
  }

  override func updateUVsForSegment(_ iQuad0: Int, _ iQuad1: Int, _ size: Float) {
    let g = geometry
    let fadeDistance = Self.kOpacityFadeDistanceMeters_PS * TBUnits.metersToUnits * POINTER_TO_LOCAL
    let stride = self.stride
    let quadsPerSolid = enableBackfaces ? 2 : 1
    let iSolid0 = iQuad0 / quadsPerSolid
    let iSolid1 = iQuad1 / quadsPerSolid

    // UVs: the most recent solid plus the 2 before it, whose lengths may have changed during
    // stitching.
    var iSolid = max(iSolid0, iSolid1 - 3)
    while iSolid < iSolid1 {
      let iVert = iSolid * stride
      let prevU: Float
      let prevV0: Float
      let prevV1: Float
      if iSolid == iSolid0 {
        let random01 = rng.in01(Int32(iSolid0 * stride))
        prevU = random01
        let numV = desc.atlasV
        // Atlas row differs from StretchUV's (int)(r * numV).
        let iAtlas = Int(random01 * 3331) % numV
        prevV0 = Float(iAtlas) / Float(numV)
        prevV1 = Float(iAtlas + 1) / Float(numV)
      } else {
        prevU = g.uvs[iVert - stride + 4].x
        prevV0 = g.uvs[iVert - stride + 4].y
        prevV1 = g.uvs[iVert - stride + 5].y
      }
      let length = solidLength(g.vertices, iSolid)
      let nextU = prevU + desc.tile * (length / size)

      g.uvs[iVert + 0] = Vec2(prevU, prevV0)
      g.uvs[iVert + 2] = Vec2(prevU, prevV1)
      g.uvs[iVert + 3] = Vec2(prevU, prevV1)
      g.uvs[iVert + 1] = Vec2(nextU, prevV0)
      g.uvs[iVert + 4] = Vec2(nextU, prevV0)
      g.uvs[iVert + 5] = Vec2(nextU, prevV1)
      if enableBackfaces {
        BaseBrush.mirrorQuadFace(&g.uvs, iVert)
      }
      iSolid += 1
    }

    // Opacity: 0 at the leading edge, ramping linearly with distance and clamping at 1.
    // Exception: the segment's first solid also starts at 0.
    var totalDist: Float = 0
    iSolid = iSolid1 - 1
    while iSolid >= iSolid0 {
      let leadingA = Self.csByte(255 * Self.unityMin(1, totalDist / fadeDistance))
      totalDist += solidLength(g.vertices, iSolid)
      var trailingA = Self.csByte(255 * Self.unityMin(1, totalDist / fadeDistance))
      if iSolid == iSolid0 {
        trailingA = 0
      }

      let iVert = iSolid * stride
      g.colors[iVert + 0].w = trailingA
      g.colors[iVert + 2].w = trailingA
      g.colors[iVert + 3].w = trailingA
      g.colors[iVert + 1].w = leadingA
      g.colors[iVert + 4].w = leadingA
      g.colors[iVert + 5].w = leadingA
      if enableBackfaces {
        BaseBrush.mirrorQuadFace(&g.colors, iVert)
      }

      // Early out if the previous solid already matches. Note the offset is -6, not -stride:
      // with backfaces this reads the previous *back* quad's vertex 5 (= front vertex 4).
      if iSolid != iSolid0 {
        if g.colors[iVert - 6 + 5].w == trailingA {
          break
        }
      }
      iSolid -= 1
    }

    lazyUpdateTangentsForSegment(iQuad0, iQuad1)
  }

  public override func applyChangesToVisuals() {
    flushUpdateTangentRequest()
    super.applyChangesToVisuals()
  }

  private func lazyUpdateTangentsForSegment(_ iQuad0: Int, _ iQuad1: Int) {
    var iQuad1 = iQuad1
    if updateTangentRequest.isValid && updateTangentRequest.back != iQuad0 {
      flushUpdateTangentRequest()
    }
    if updateTangentRequest.isValid {
      // Union of the two requests.
      iQuad1 = max(iQuad1, updateTangentRequest.front)
    }
    updateTangentRequest.set(iQuad0, iQuad1)
  }

  private func flushUpdateTangentRequest() {
    let g = geometry
    guard updateTangentRequest.isValid else { return }
    let quadsPerSolid = enableBackfaces ? 2 : 1
    let iSolid0 = updateTangentRequest.back / quadsPerSolid
    let iSolid1 = updateTangentRequest.front / quadsPerSolid
    updateTangentRequest.clear()

    // Recomputes all the way back to iSolid0 because ComputeTangentSpaceForQuads assumes
    // iVert0 is also the segment start.
    BaseBrush.computeTangentSpaceForQuads(
      vertices: g.vertices, uvs: g.uvs, normals: g.normals, tangents: &g.tangents,
      stride: stride, iVert0: iSolid0 * stride, iVert1: iSolid1 * stride)
    if enableBackfaces {
      var iSolid = iSolid0
      while iSolid < iSolid1 {
        BaseBrush.mirrorTangents(&g.tangents, iSolid * stride)
        iSolid += 1
      }
    }
  }

  override func updateUVs(_ iQuad0: Int, _ iQuad1: Int, _ size: Float) {
    // Always from the current segment start; iQuad0 is ignored.
    updateUVsForSegment(initialQuadIndex, iQuad1, size)
  }

  override func updateUVsForQuad(_ iQuadIndex: Int) {}

  // Note: unlike StretchUV, FinalizeBatchedBrush does not flush the lazy tangent request; the
  // load path's ApplyChangesToVisuals does.
}
