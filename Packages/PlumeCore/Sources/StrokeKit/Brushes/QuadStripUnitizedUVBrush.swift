// Copyright 2026 100visionapps. Portions derived from Tilt Brush, Copyright 2020 Google LLC.
// Licensed under the Apache License, Version 2.0. See LICENSE and NOTICE.
//
// Port of Assets/Scripts/Brushes/QuadStripUnitizedUVBrush.cs: every quad gets the full
// 0..1 UV square (Wireframe). Tangents are recomputed eagerly on every update.

import simd
import PlumeMath
import BrushKit

public final class QuadStripUnitizedUVBrush: QuadStripBrush {
  override init(desc: BrushDescriptor, xf: TrTransform, color: SIMD4<Float>, sizePS: Float, seed: Int32,
                mode: BrushMode) {
    super.init(desc: desc, xf: xf, color: color, sizePS: sizePS, seed: seed, mode: mode)
  }

  override func updateUVs(_ iQuad0: Int, _ iQuad1: Int, _ size: Float) {
    let g = geometry
    // Recalculate UVs for newly laid or modified quads.
    let iNumQuadsCreated = iQuad1 - iQuad0
    let quadsPerSolid = enableBackfaces ? 2 : 1
    var i = iNumQuadsCreated
    while i > 0 {
      let iIndex = (iQuad1 - i) * 6
      g.uvs[iIndex] = Vec2(0, 1)
      g.uvs[iIndex + 1] = Vec2(1, 1)
      g.uvs[iIndex + 2] = Vec2(0, 0)
      g.uvs[iIndex + 3] = Vec2(0, 0)
      g.uvs[iIndex + 4] = Vec2(1, 1)
      g.uvs[iIndex + 5] = Vec2(1, 0)
      i -= quadsPerSolid
    }

    BaseBrush.computeTangentSpaceForQuads(
      vertices: g.vertices, uvs: g.uvs, normals: g.normals, tangents: &g.tangents,
      stride: quadsPerSolid * 6, iVert0: iQuad0 * 6, iVert1: iQuad1 * 6)

    if enableBackfaces {
      i = iNumQuadsCreated
      while i > 0 {
        let iIndex = (iQuad1 - i) * 6
        BaseBrush.mirrorQuadFace(&g.uvs, iIndex)
        BaseBrush.mirrorTangents(&g.tangents, iIndex)
        i -= quadsPerSolid
      }
    }
  }

  override func updateUVsForQuad(_ iQuadIndex: Int) {}
  override func updateUVsForSegment(_ iSegmentBack: Int, _ iSegmentFront: Int, _ size: Float) {}
}
