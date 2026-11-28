// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// BrushDescriptor -> MaterialSlot (BRR-01, RPL-31): every one of the 136 descriptors resolves, the
// Unity shader decides blend factors and the unlit/lit flag (not the blend mode), strokes carry
// their brush, and strokes of different brushes are never merged into one draw.

import Metal
import XCTest
import BrushKit
import PlumeShaderTypes
import StrokeKit
@testable import PlumeRender

final class MaterialTableTests: XCTestCase {
  private var catalog: BrushCatalog!
  private var table: BrushMaterialTable!

  override func setUpWithError() throws {
    catalog = try RenderTestSupport.catalog()
    table = BrushMaterialTable(catalog: catalog)
  }

  private func slot(_ name: String, file: StaticString = #filePath, line: UInt = #line) throws -> MaterialSlot {
    let d = try XCTUnwrap(catalog.descriptor(named: name), "brush \(name)", file: file, line: line)
    return try XCTUnwrap(table.slot(for: d.guid), "slot for \(name)", file: file, line: line)
  }

  private func has(_ s: MaterialSlot, _ f: PLMaterialFlags) -> Bool { s.flags & UInt32(f.rawValue) != 0 }

  func testAll136DescriptorsResolve() throws {
    XCTAssertEqual(catalog.tiltBrushes.count, 136)
    // Plume's own Castle brushes resolve too, to the lit vertex-colour Diffuse material.
    for d in catalog.plumeBrushes { XCTAssertFalse(table[try XCTUnwrap(table.slotID(for: d.guid))].isFallback, d.name) }
    for d in catalog.brushes {
      let id = try XCTUnwrap(table.slotID(for: d.guid), "\(d.name) \(d.guid)")
      XCTAssertTrue(table.slots.indices.contains(id.index), d.name)
      let s = table[id]
      XCTAssertEqual(s.id, id)
      if s.isFallback { XCTAssertTrue(id.index < MaterialSlotID.fallbackCount, d.name) }
      // A textured slot always knows where its texture lives.
      if s.samplesMainTexture { XCTAssertNotNil(s.mainTexturePath, d.name) }
    }
    // The uniform buffer holds one 256-byte block per slot, round-tripping the values.
    let rd = try RenderDevice()
    let buf = table.makeUniformBuffer(device: rd.device)
    XCTAssertEqual(buf.length, table.slots.count * BrushMaterialTable.uniformStride)
    let marker = try slot("Marker")
    let stored = (buf.contents() + marker.id.index * BrushMaterialTable.uniformStride)
      .load(as: PLMaterialUniforms.self)
    XCTAssertEqual(stored.cutoff, marker.cutoff)
    XCTAssertEqual(stored.flags, marker.flags)
  }

  func testUnknownShaderResolvesToTheFallbackSlot() throws {
    var cutout = try XCTUnwrap(catalog.descriptor(named: "Marker"))
    cutout.material.shader = "Brush/NoSuchShader"
    var additive = try XCTUnwrap(catalog.descriptor(named: "Light"))
    additive.material.shader = "Brush/NoSuchShaderEither"   // (a nil shader resolves to TubeUnlit's unlit entry)
    var alpha = try XCTUnwrap(catalog.descriptor(named: "Fire"))
    alpha.material.shader = "Whatever"
    alpha.blendMode = .alphaBlend
    let t = BrushMaterialTable(catalog: BrushCatalog(brushes: [cutout, additive, alpha]))

    let c = try XCTUnwrap(t.slot(for: cutout.guid))
    XCTAssertTrue(c.isFallback)
    XCTAssertEqual(c.id, .fallbackOpaque, "an unknown cut-out draws solid, like before the table existed")
    XCTAssertEqual(c.blend, .opaque)
    XCTAssertTrue(has(c, PLMatLit) && has(c, PLMatOpaqueAlpha) && !has(c, PLMatCutout) && !has(c, PLMatTextured))
    XCTAssertNil(c.mainTexturePath)

    let a = try XCTUnwrap(t.slot(for: additive.guid))
    XCTAssertEqual(a.id, .fallbackAdditive)
    XCTAssertEqual(a.blend, .additive)
    XCTAssertEqual(a.flags, 0)

    XCTAssertEqual(try XCTUnwrap(t.slot(for: alpha.guid)).id, .fallbackPremultiplied)

    // A GUID the catalog does not know (and a stroke without a brush) use the fallback of their blend.
    XCTAssertNil(t.slot(for: UUID()))
    XCTAssertEqual(t.resolve(brush: UUID(), fallback: .additive), .fallbackAdditive)
    XCTAssertEqual(t.resolve(brush: nil, fallback: .cutout), .fallbackOpaque)
    XCTAssertEqual(t.resolve(brush: nil, fallback: .premultipliedAlpha), .fallbackPremultiplied)
  }

  func testMarkerIsCutoutAndUnlit() throws {
    let m = try slot("Marker")
    XCTAssertFalse(m.isFallback)
    XCTAssertEqual(m.blend, .cutout)
    XCTAssertTrue(m.isCutout)
    XCTAssertTrue(m.isUnlit, "Brush/Special/Unlit has no lighting: the placeholder light must not darken Marker (BRR-06)")
    XCTAssertEqual(m.cutoff, 0.067, accuracy: 1e-6)
    XCTAssertTrue(m.samplesMainTexture)
    XCTAssertTrue(m.mainTexturePath?.hasSuffix("/MainTex.png") ?? false)
    XCTAssertTrue(has(m, PLMatOpaqueAlpha), "cut-outs output alpha 1")
    XCTAssertFalse(has(m, PLMatTint), "Unlit.shader has no _Color")
    XCTAssertEqual(m.unityShader, "Brush/Special/Unlit")
  }

  func testLightIsAdditiveOneOneAndSmokeIsSrcAlphaOne() throws {
    let light = try slot("Light")
    XCTAssertEqual(light.blend, .additive, "Bloom.shader: Blend One One")
    XCTAssertTrue(has(light, PLMatPremultRGB), "Bloom.shader:64 multiplies rgb by alpha in the fragment")
    XCTAssertTrue(light.samplesMainTexture)
    XCTAssertTrue(light.isUnlit)
    XCTAssertFalse(light.isCutout)

    let smoke = try slot("Smoke")
    XCTAssertEqual(smoke.blend, .additiveSrcAlpha, "Smoke.shader:24: Blend SrcAlpha One")
    XCTAssertFalse(smoke.isFallback)
    XCTAssertFalse(smoke.isPlaceholder, "the particle billboard, sprite and animation are ported (Particles.metal)")
    XCTAssertEqual(smoke.particleKind, PLParticleSmoke.rawValue)

    let highlighter = try slot("Highlighter")
    XCTAssertEqual(highlighter.blend, .additiveSrcAlpha)
    XCTAssertEqual(highlighter.cutoff, 0.12, accuracy: 1e-6)
    XCTAssertTrue(highlighter.isCutout, "AdditiveCutout thresholds alpha at _Cutoff")
    XCTAssertEqual(try slot("SoftHighlighter").blend, .additiveSrcAlpha)
    XCTAssertEqual(try slot("VelvetInk").blend, .additiveSrcAlpha)
  }

  func testExactlyFivePickerBrushesUseSrcAlphaOneAndTheRestOfTheAdditiveOnesOneOne() throws {
    var srcAlpha: Set<String> = []
    for d in catalog.userVisible where d.blendMode == .additive {
      let s = try XCTUnwrap(table.slot(for: d.guid), d.name)
      switch s.blend {
      case .additiveSrcAlpha: srcAlpha.insert(d.name)
      case .additive: break
      default: XCTFail("\(d.name) is additive but resolved to \(s.blend)")
      }
    }
    // Includes the compat-only Plasma/Taffy-style entries that the picker model still lists; the
    // five 01a names must be there and nothing else.
    XCTAssertEqual(srcAlpha, ["Highlighter", "SoftHighlighter", "VelvetInk", "Smoke", "Snow"])
  }

  func testUnlitFlagFollowsTheShaderNotTheBlendMode() throws {
    for name in ["Marker", "TaperedMarker", "CelVinyl", "Wire", "UnlitHull", "DoubleTaperedMarker", "Light", "Highlighter"] {
      XCTAssertTrue(try slot(name).isUnlit, "\(name) must not be lit")
    }
    // Lit cut-outs keep the placeholder light until the lighting port.
    for name in ["Ink", "OilPaint", "ThickPaint", "WetPaint", "DuctTape", "Paper", "TaperedFlat", "Splatter", "CoarseBristles"] {
      let s = try slot(name)
      XCTAssertTrue(s.isLit, name)
      XCTAssertTrue(s.isCutout, name)
      XCTAssertTrue(has(s, PLMatTint), "\(name): Diffuse/Standard multiply by _Color")
    }
    // Opaque Lambert brushes without a ported shader stay on the fallback (placeholder light).
    XCTAssertTrue(try slot("Flat").isLit)
    XCTAssertTrue(try slot("Spikes").isLit)
  }

  func testWaveZeroBrushesAreTexturedWithTheirCutoffs() throws {
    let cutoffs: [String: Float] = [
      "Marker": 0.067, "TaperedMarker": 0.067, "CelVinyl": 0.554, "Ink": 0.5, "OilPaint": 0.5, "ThickPaint": 0.5,
      "WetPaint": 0.3, "DuctTape": 0.2, "Paper": 0.16, "TaperedFlat": 0.067, "Splatter": 0.2, "CoarseBristles": 0.25,
      "Highlighter": 0.12,
    ]
    for (name, cutoff) in cutoffs {
      let s = try slot(name)
      XCTAssertTrue(s.isCutout, name)
      XCTAssertTrue(s.samplesMainTexture, name)
      XCTAssertFalse(s.isPlaceholder, name)
      XCTAssertEqual(s.cutoff, cutoff, accuracy: 1e-6, name)
    }
    for name in ["Light", "SoftHighlighter", "VelvetInk"] {
      let s = try slot(name)
      XCTAssertTrue(s.samplesMainTexture, name)
      XCTAssertFalse(s.isCutout, name)
    }
    // Wire and UnlitHull use Unlit.shader without a texture: the cut-out test still runs on vertex alpha.
    for name in ["Wire", "UnlitHull"] {
      let s = try slot(name)
      XCTAssertFalse(s.samplesMainTexture, name)
      XCTAssertTrue(s.isCutout, name)
      XCTAssertTrue(s.isUnlit, name)
    }
    // _Color tint (DuctTape is 0.706 grey) reaches the uniform block.
    XCTAssertEqual(try slot("DuctTape").uniforms.color.x, 0.7058824, accuracy: 1e-5)
    XCTAssertEqual(try slot("Ink").uniforms.color, SIMD4<Float>(1, 1, 1, 1))
    // Orphan textures are not bound (hull `Side`), the bump map is recorded for the lighting wave.
    XCTAssertNil(try slot("ShinyHull").mainTexturePath)
    XCTAssertNotNil(try slot("Ink").textures[.bump])
    XCTAssertEqual(try slot("Light").uniforms.emissionGain, 0.45, accuracy: 1e-6)
  }

  func testSuperseededSingleSidedBrushesShareTheDoubleSidedMaterial() throws {
    // c0012095 is Ink's single-sided original; it renders with the upgraded (looks identical) material.
    let ss = try XCTUnwrap(catalog.brushes.first { $0.name == "Ink" && $0.guid.uuidString.lowercased().hasPrefix("c0012095") })
    let ds = try XCTUnwrap(catalog.descriptor(named: "Ink"))
    XCTAssertEqual(table.slotID(for: ss.guid), table.slotID(for: ds.guid))
  }

  // MARK: Batching

  func testSketchLoaderTagsStrokesWithTheirBrush() throws {
    let sketch = try SketchLoader.load(url: RenderTestSupport.fixtures.appendingPathComponent("PerfTest/Marker.tilt"))
    let marker = try XCTUnwrap(catalog.descriptor(named: "Marker")).guid
    XCTAssertFalse(sketch.strokes.isEmpty)
    for s in sketch.strokes {
      XCTAssertEqual(s.brush, marker)
      XCTAssertEqual(s.blend, .cutout)
    }
  }

  func testStrokesOfDifferentBrushesAreNotMergedIntoOneDraw() throws {
    let rd = try RenderDevice()
    let store = GPUBatchStore(device: rd.device, materials: table)
    let marker = try RenderTestSupport.guid("Marker", catalog)
    let tapered = try RenderTestSupport.guid("TaperedMarker", catalog)
    store.append(RenderTestSupport.quad(brush: marker, blend: .cutout, key: 1))
    store.append(RenderTestSupport.quad(brush: marker, blend: .cutout, key: 2))
    XCTAssertEqual(store.arenas.count, 1, "same brush, same family: one arena")
    store.append(RenderTestSupport.quad(brush: tapered, blend: .cutout, key: 3))
    XCTAssertEqual(store.arenas.count, 2, "another brush has other textures: its own arena even with the same blend and family")
    // Strokes without a brush share the fallback arena of their blend preset.
    store.append(RenderTestSupport.quad(brush: nil, blend: .opaque, key: 4))
    store.append(RenderTestSupport.quad(brush: nil, blend: .cutout, key: 5))
    XCTAssertEqual(store.arenas.count, 3)
    // Draw order: opaque fallback, then the cut-out arenas.
    XCTAssertEqual(store.orderedArenas.map(\.blend), [.opaque, .cutout, .cutout])
  }

  func testUndoRedoVisibilityRunsStillWorkAcrossBrushArenas() throws {
    let rd = try RenderDevice()
    let store = GPUBatchStore(device: rd.device, materials: table)
    let marker = try RenderTestSupport.guid("Marker", catalog)
    let ink = try RenderTestSupport.guid("Ink", catalog)
    for k in 1 ... 3 { store.append(RenderTestSupport.quad(brush: marker, blend: .cutout, key: UInt64(k))) }
    store.append(RenderTestSupport.quad(brush: ink, blend: .cutout, key: 4))
    func runs(_ b: UUID) -> [IndexRun] {
      store.orderedArenas.first { table.slot(for: b)?.id == $0.key.material }?.visibleRuns ?? []
    }
    XCTAssertEqual(runs(marker), [IndexRun(first: 0, count: 18)])
    store.setVisible([2], false)
    XCTAssertEqual(runs(marker), [IndexRun(first: 0, count: 6), IndexRun(first: 12, count: 6)])
    XCTAssertEqual(runs(ink), [IndexRun(first: 0, count: 6)], "other arenas are untouched")
    store.setVisible([4], false)
    XCTAssertTrue(runs(ink).isEmpty)
    store.setVisible([2, 4], true)
    XCTAssertEqual(runs(marker), [IndexRun(first: 0, count: 18)])
    XCTAssertEqual(runs(ink), [IndexRun(first: 0, count: 6)])
  }
}
