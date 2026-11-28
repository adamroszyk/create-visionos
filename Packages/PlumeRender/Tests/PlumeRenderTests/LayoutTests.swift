// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// The GPU structs in PlumeShaderTypes.h must match the CPU packer (StrokeKit.VertexPacker) and
// the normative sizes in docs/specs/renderer-spec.md section 2.3.

import XCTest
import PlumeShaderTypes
import StrokeKit
@testable import PlumeRender

final class LayoutTests: XCTestCase {
  func testVertexFamilyStridesMatchPacker() {
    XCTAssertEqual(MemoryLayout<PLStrokeVertex>.stride, VertexFamily.stroke.stride)
    XCTAssertEqual(MemoryLayout<PLStrokeOffsetVertex>.stride, VertexFamily.strokeOffset.stride)
    XCTAssertEqual(MemoryLayout<PLLifetimeQuadVertex>.stride, VertexFamily.lifetimeQuad.stride)
    XCTAssertEqual(MemoryLayout<PLParticleVertex>.stride, VertexFamily.particle.stride)
    XCTAssertEqual(MemoryLayout<PLHullVertex>.stride, VertexFamily.hull.stride)
  }

  func testFamilyRawValuesMatchHeader() {
    XCTAssertEqual(VertexFamily.stroke.rawValue, Int(PLFamilyStroke.rawValue))
    XCTAssertEqual(VertexFamily.strokeOffset.rawValue, Int(PLFamilyStrokeOffset.rawValue))
    XCTAssertEqual(VertexFamily.lifetimeQuad.rawValue, Int(PLFamilyLifetimeQuad.rawValue))
    XCTAssertEqual(VertexFamily.particle.rawValue, Int(PLFamilyParticle.rawValue))
    XCTAssertEqual(VertexFamily.hull.rawValue, Int(PLFamilyHull.rawValue))
  }

  func testUniformBlockSizes() {
    XCTAssertEqual(MemoryLayout<PLFrameUniforms>.size, 384)
    XCTAssertEqual(MemoryLayout<PLViewUniforms>.size, 256)
    XCTAssertEqual(MemoryLayout<PLCanvasUniforms>.size, 208)
    XCTAssertEqual(MemoryLayout<PLMaterialUniforms>.size, 304)
    XCTAssertEqual(MemoryLayout<PLCompositeUniforms>.size, 96)
    XCTAssertEqual(MemoryLayout<PLDrawParams>.size, 16)
  }

  /// Texture, sampler and material-flag indices are shared with Brush.metal.
  func testBrushBindingIndicesAndMaterialFlags() {
    XCTAssertEqual(PLTexMain.rawValue, 2)
    XCTAssertEqual(PLTexBump.rawValue, 3)
    XCTAssertEqual(PLTexMask.rawValue, 4)
    XCTAssertEqual(PLSamplerMain.rawValue, 0)
    XCTAssertEqual(PLSamplerBump.rawValue, 1)
    XCTAssertEqual(PLSamplerMask.rawValue, 2)
    // The first three flags keep the meaning they had before the material table (lit, opaque alpha, premultiply).
    XCTAssertEqual(PLMatLit.rawValue, 1)
    XCTAssertEqual(PLMatOpaqueAlpha.rawValue, 2)
    XCTAssertEqual(PLMatPremultRGB.rawValue, 4)
    let flags = [PLMatLit, PLMatOpaqueAlpha, PLMatPremultRGB, PLMatTextured, PLMatCutout, PLMatTint, PLMatSkipEmpty, PLMatBloom].map(\.rawValue)
    XCTAssertEqual(flags.reduce(0, |), 255, "eight distinct bits")
    // Bits 8...11 carry the genius-particle recipe (PLParticleKind), clear of the flags above.
    XCTAssertEqual(PLMatParticleKindShift.rawValue, 8)
    XCTAssertEqual(PLMatParticleKindMask.rawValue, 0xF00)
    XCTAssertEqual(PLFCVertexMaterial.rawValue, 15)
    XCTAssertEqual(MemoryLayout<PLMaterialUniforms>.offset(of: \.flags), 156)
    XCTAssertEqual(MemoryLayout<PLMaterialUniforms>.offset(of: \.cutoff), 84)
    XCTAssertEqual(MemoryLayout<PLMaterialUniforms>.offset(of: \.color), 0)
    XCTAssertEqual(MemoryLayout<PLMaterialUniforms>.offset(of: \.fparams), 176)
    XCTAssertEqual(MemoryLayout<PLMaterialUniforms>.offset(of: \.cparams), 240)
    XCTAssertEqual(MemoryLayout<PLFrameUniforms>.offset(of: \.audioFlags), 368)
    XCTAssertLessThanOrEqual(MemoryLayout<PLMaterialUniforms>.size, BrushMaterialTable.uniformStride)
    // Audio, extra-texture and sampler indices shared with PlumeBrushCommon.h.
    XCTAssertEqual(PLTexWaveform.rawValue, 9)
    XCTAssertEqual(PLTexFFT.rawValue, 10)
    XCTAssertEqual(PLTexExtra0.rawValue, 11)
    XCTAssertEqual(PLSamplerAudio.rawValue, 3)
    XCTAssertEqual(PLSamplerExtra0.rawValue, 4)
  }

  func testKeyOffsets() {
    XCTAssertEqual(MemoryLayout<PLStrokeVertex>.offset(of: \.color), 52)
    XCTAssertEqual(MemoryLayout<PLHullVertex>.offset(of: \.color), 36)
    XCTAssertEqual(MemoryLayout<PLFrameUniforms>.offset(of: \.xf_CS), 80)
    XCTAssertEqual(MemoryLayout<PLViewUniforms>.offset(of: \.depthParams), 208)
    XCTAssertEqual(MemoryLayout<PLCompositeUniforms>.offset(of: \.projZ), 48)
  }
}
