// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// The textured brush fragment, end to end through the real RenderEngine on the Mac GPU: textures
// are sampled as gamma data, cut-outs discard at the per-brush `_Cutoff`, unlit brushes are not
// darkened, and the additive blend factors differ per shader. Pixel values come from the HDR
// scene target (before the composite pass).

import Metal
import XCTest
import BrushKit
@testable import PlumeRender

final class BrushRenderTests: XCTestCase {
  private typealias T = RenderTestSupport
  private var catalog: BrushCatalog!

  override func setUpWithError() throws {
    catalog = try T.catalog()
  }

  private func brush(_ name: String) throws -> UUID { try T.guid(name, catalog) }

  // MARK: Textures

  func testGreyTextureIsSampledAsHalfInTheScenePass() throws {
    // 50 % grey, opaque, in Marker's main texture slot; Marker is unlit, so the scene colour is
    // exactly vertex colour * texture. An sRGB-decoded texture would give 0.216.
    let root = try T.textureRoot(forBrush: "Marker", catalog: catalog) { _, _ in (128, 128, 128, 255) }
    let scene = try T.render([T.quad(brush: try brush("Marker"), blend: .cutout)], textureRoot: root, catalog: catalog)
    let c = try T.hdrCenter(scene)
    XCTAssertEqual(c.x, 128.0 / 255, accuracy: 0.004)
    XCTAssertEqual(c.y, 128.0 / 255, accuracy: 0.004)
    XCTAssertEqual(c.z, 128.0 / 255, accuracy: 0.004)
    XCTAssertEqual(c.w, 1, accuracy: 0.001, "cut-outs output alpha 1")
  }

  func testTextureCoordinatesAreNotFlippedVersusUnity() throws {
    // Unity v runs bottom to top; the quad has v = 1 at the top of the screen. A texture that is
    // opaque only in its top half (PNG rows 0 ..< 32, Unity v > 0.5) must cover the top half.
    let root = try T.textureRoot(forBrush: "Marker", catalog: catalog) { _, y in y < 32 ? (255, 255, 255, 255) : (255, 255, 255, 0) }
    let scene = try T.render([T.quad(brush: try brush("Marker"), blend: .cutout)], textureRoot: root, catalog: catalog)
    let (p, w, h) = try T.hdrPixels(scene)
    func lit(_ x: Int, _ y: Int) -> Bool { p[y * w + x].x > 0.5 }
    XCTAssertTrue(lit(w / 2, h / 4), "top of the screen shows the top of the image")
    XCTAssertFalse(lit(w / 2, 3 * h / 4), "bottom of the screen shows the transparent bottom rows")
  }

  // MARK: Cut-out

  func testCutoutDiscardsBelowThePerBrushCutoff() throws {
    // Marker's cutoff is 0.067 (17 / 255): alpha 12 (0.047) is discarded, alpha 26 (0.102) is kept.
    let id = try brush("Marker")
    let below = try T.render([T.quad(brush: id, blend: .cutout)], textureRoot:
      try T.textureRoot(forBrush: "Marker", catalog: catalog) { _, _ in (255, 255, 255, 12) }, catalog: catalog)
    XCTAssertEqual(try T.coverage(below), 0, accuracy: 0.001)
    let above = try T.render([T.quad(brush: id, blend: .cutout)], textureRoot:
      try T.textureRoot(forBrush: "Marker", catalog: catalog) { _, _ in (255, 255, 255, 26) }, catalog: catalog)
    XCTAssertEqual(try T.coverage(above), 1, accuracy: 0.001)
    // Another brush, another cutoff: CelVinyl keeps alpha 120 (0.47) only below 0.554, so it drops it.
    let cel = try T.render([T.quad(brush: try brush("CelVinyl"), blend: .cutout)], textureRoot:
      try T.textureRoot(forBrush: "CelVinyl", catalog: catalog) { _, _ in (255, 255, 255, 120) }, catalog: catalog)
    XCTAssertEqual(try T.coverage(cel), 0, accuracy: 0.001)
  }

  func testCutoutTestsVertexAlphaTimesTextureAlpha() throws {
    // Ink: cutoff 0.5. Opaque texture, vertex alpha 100 (0.39) is discarded, 140 (0.55) is kept.
    let id = try brush("Ink")
    let root = try T.textureRoot(forBrush: "Ink", catalog: catalog) { _, _ in (255, 255, 255, 255) }
    let thin = try T.render([T.quad(brush: id, blend: .cutout, rgba: (255, 255, 255, 100))], textureRoot: root, catalog: catalog)
    XCTAssertEqual(try T.coverage(thin), 0, accuracy: 0.001)
    let thick = try T.render([T.quad(brush: id, blend: .cutout, rgba: (255, 255, 255, 140))], textureRoot: root, catalog: catalog)
    XCTAssertEqual(try T.coverage(thick), 1, accuracy: 0.001)
    XCTAssertEqual(try T.hdrCenter(thick).w, 1, accuracy: 0.001, "kept fragments are opaque")
  }

  func testHalfTransparentTextureCutsAboutHalfTheQuad() throws {
    // Left half of the texture transparent, right half opaque: with the texture the quad covers
    // about half the frame; without any texture (missing file -> white) it covers all of it.
    let id = try brush("Ink")
    let half = try T.textureRoot(forBrush: "Ink", catalog: catalog) { x, _ in x < 32 ? (255, 255, 255, 0) : (255, 255, 255, 255) }
    let with = try T.coverage(T.render([T.quad(brush: id, blend: .cutout)], textureRoot: half, catalog: catalog))
    let without = try T.coverage(T.render([T.quad(brush: id, blend: .cutout)], catalog: catalog))
    XCTAssertEqual(without, 1, accuracy: 0.001)
    XCTAssertEqual(with, 0.5, accuracy: 0.06)
  }

  func testRealBrushTexturesShapeTheStroke() throws {
    // PerfTest sketches drawn with the bundled textures cover less of the frame than the same
    // geometry without textures (the cut-out edges, bristles and splats), and they used to be solid.
    func coverage(_ file: String, textures: URL) throws -> Double {
      let sketch = try SketchLoader.load(url: T.fixtures.appendingPathComponent(file))
      var settings = RenderSettings()
      settings.immersion = .full
      let rd = try RenderDevice()
      let engine = RenderEngine(renderDevice: rd, settings: settings, textureRoot: textures)
      engine.debugShareTransients = true
      let provider = OffscreenViewProvider(device: rd.device, width: 256, height: 256)
      engine.inbox.post(.resetSketch(boundsMin: sketch.boundsMin, boundsMax: sketch.boundsMax))
      engine.inbox.post(.appendStrokes(sketch.strokes))
      var frames = 0
      while (frames < 3 || engine.stats.strokes < sketch.strokes.count) && frames < 2000 {
        engine.renderOnce(on: provider)
        frames += 1
      }
      let cb = rd.queue.makeCommandBuffer()!
      cb.commit(); cb.waitUntilCompleted()
      return try T.coverage(T.Scene(rd: rd, engine: engine, provider: provider))
    }
    let none = T.tempDirectory("none")
    // Measured at 256 px: Splatter 0.85, Bristles 0.54, Ink 0.82, OilPaint 0.85 (limits leave margin).
    for (file, maxRatio) in [("PerfTest/Splatter.tilt", 0.93), ("PerfTest/Bristles.tilt", 0.75),
                             ("PerfTest/Ink.tilt", 0.93), ("PerfTest/OilPaint.tilt", 0.93)] {
      let textured = try coverage(file, textures: T.brushTextures)
      let solid = try coverage(file, textures: none)
      XCTAssertGreaterThan(solid, 0.05, file)
      XCTAssertLessThan(textured, solid * maxRatio, "\(file): textured \(textured) vs untextured \(solid)")
    }
  }

  func testCutoutWritesDepth() throws {
    // Near red quad appended first, far green quad second, same brush and arena. Depth writes keep
    // red in front; without them the later (far) quad would overwrite it.
    let id = try brush("Marker")
    let near = T.quad(brush: id, blend: .cutout, rgba: (255, 0, 0, 255), z: 4)
    let far = T.quad(brush: id, blend: .cutout, rgba: (0, 255, 0, 255), z: 6)
    let root = try T.textureRoot(forBrush: "Marker", catalog: catalog) { _, _ in (255, 255, 255, 255) }
    let c = try T.hdrCenter(try T.render([near, far], textureRoot: root, catalog: catalog))
    XCTAssertGreaterThan(c.x, 0.9)
    XCTAssertLessThan(c.y, 0.05)
  }

  func testCutoutOutputsOpaqueAlphaInMixedImmersion() throws {
    // Vertex alpha 0.55 passes Ink's cutoff; the fragment still writes alpha 1, so the compositor
    // sees a fully opaque pixel, and untouched pixels keep alpha 0.
    let id = try brush("Ink")
    let root = try T.textureRoot(forBrush: "Ink", catalog: catalog) { x, _ in x < 32 ? (255, 255, 255, 0) : (255, 255, 255, 255) }
    let scene = try T.render([T.quad(brush: id, blend: .cutout, rgba: (255, 255, 255, 140))], textureRoot: root,
                             catalog: catalog, immersion: .mixed)
    let px = scene.provider.rawBytes()   // BGRA
    let w = scene.provider.colorTexture.width, h = scene.provider.colorTexture.height
    func alpha(_ x: Int, _ y: Int) -> UInt8 { px[(y * w + x) * 4 + 3] }
    XCTAssertEqual(alpha(3 * w / 4, h / 2), 255)
    XCTAssertEqual(alpha(w / 4, h / 2), 0)
  }

  // MARK: Unlit versus lit

  func testUnlitBrushIsNotDarkenedByThePlaceholderLight() throws {
    let root = try T.textureRoot(forBrush: "Marker", catalog: catalog) { _, _ in (255, 255, 255, 255) }
    let quad = T.quad(brush: try brush("Marker"), blend: .cutout)
    let unlit = try T.hdrCenter(try T.render([quad], textureRoot: root, catalog: catalog))
    XCTAssertEqual(unlit.x, 1, accuracy: 0.003)
    XCTAssertEqual(unlit.y, 1, accuracy: 0.003)
    // The same stroke through the fallback material (the old behaviour) is shaded by the half-Lambert key light.
    let lit = try T.hdrCenter(try T.render([quad], textureRoot: root, catalog: BrushCatalog(brushes: [])))
    XCTAssertLessThan(lit.x, 0.95)
    XCTAssertGreaterThan(lit.x, 0.5)
    // A lit cut-out (Ink: Standard shader, placeholder light) still reads as shaded.
    let inkRoot = try T.textureRoot(forBrush: "Ink", catalog: catalog) { _, _ in (255, 255, 255, 255) }
    let ink = try T.hdrCenter(try T.render([T.quad(brush: try brush("Ink"), blend: .cutout)], textureRoot: inkRoot, catalog: catalog))
    XCTAssertLessThan(ink.x, 0.95)
  }

  func testMaterialTintMultipliesTheTexture() throws {
    // DuctTape: Standard shader with _Color 0.706 grey.
    let root = try T.textureRoot(forBrush: "DuctTape", catalog: catalog) { _, _ in (255, 255, 255, 255) }
    let tape = try T.hdrCenter(try T.render([T.quad(brush: try brush("DuctTape"), blend: .cutout)], textureRoot: root, catalog: catalog))
    let inkRoot = try T.textureRoot(forBrush: "Ink", catalog: catalog) { _, _ in (255, 255, 255, 255) }
    let ink = try T.hdrCenter(try T.render([T.quad(brush: try brush("Ink"), blend: .cutout)], textureRoot: inkRoot, catalog: catalog))
    // StandardSpecular lighting: diffuse = albedo * (1 - max(spec)), so the ratio is 0.706 * (1 - 0.537) / (1 - 0.235) = 0.43
    // plus the highlights (the lighting port replaced the placeholder light, under which it was the plain 0.706).
    XCTAssertEqual(tape.x / ink.x, 0.466, accuracy: 0.02)
  }

  // MARK: Blend factors

  /// Centre HDR colour of one white quad with vertex alpha 128 drawn by `name` (no texture file,
  /// so the texture is 1x1 white).
  private func additive(_ name: String, alpha: UInt8 = 128, quads: Int = 1) throws -> SIMD4<Float> {
    let id = try brush(name)
    let strokes = (0 ..< quads).map { T.quad(brush: id, blend: .additive, rgba: (255, 255, 255, alpha), key: UInt64($0 + 1)) }
    // Additive light lands on the cleared background (0.03, 0.03, 0.06): report what was added.
    return try T.hdrCenter(try T.render(strokes, catalog: catalog)) - SIMD4(0.03, 0.03, 0.06, 0)
  }

  func testSrcAlphaOneWeightsColourByAlphaInTheBlender() throws {
    // SoftHighlighter: Blend SrcAlpha One, fragment outputs tex * vertex colour (rgb 1, a 0.5).
    XCTAssertEqual(try additive("SoftHighlighter").x, 0.5, accuracy: 0.01)
    XCTAssertEqual(try additive("VelvetInk").x, 0.5, accuracy: 0.01)
    // Two layers add.
    XCTAssertEqual(try additive("SoftHighlighter", quads: 2).x, 1.0, accuracy: 0.02)
  }

  func testOneOneBrushesPremultiplyInTheFragmentWhereUpstreamDoes() throws {
    // Light (Bloom.shader): Blend One One with rgb * a in the fragment, after bloomColor boosted the
    // colour: white at gain 0.45 is 2 * exp(4.5) = 180 and the alpha 128/255 is raised to 2.2 as well
    // (upstream), so 180 * 0.2186 is added instead of the plain 0.5 (HDRBoostTests has the details).
    XCTAssertEqual(try additive("Light").x, 2 * expf(4.5) * powf(128.0 / 255, 2.2), accuracy: 0.5)
    // Brush/Additive (TaperedHighlighter) has no bloomColor: rgb * a is exactly 0.5.
    XCTAssertEqual(try additive("TaperedHighlighter").x, 0.5, accuracy: 0.01)
  }

  func testAdditiveCutoutThresholdsAlphaToZeroOrOne() throws {
    // Highlighter: alpha 0.5 >= cutoff 0.12 -> weight 1 (full colour); alpha 0.05 -> nothing.
    XCTAssertEqual(try additive("Highlighter", alpha: 128).x, 1.0, accuracy: 0.01)
    XCTAssertEqual(try additive("Highlighter", alpha: 12).x, 0, accuracy: 0.002, "below the cutoff nothing is added")
  }

  func testAdditiveBrushesDoNotWriteDepth() throws {
    // A near additive red quad drawn first and a far additive green quad drawn second, same brush
    // and arena. Both add up (yellow); if additive geometry wrote depth the far one would be culled.
    let light = try brush("Light")
    let near = T.quad(brush: light, blend: .additive, rgba: (255, 0, 0, 255), z: 3, key: 1)
    let far = T.quad(brush: light, blend: .additive, rgba: (0, 255, 0, 255), z: 6, key: 2)
    let c = try T.hdrCenter(try T.render([near, far], catalog: catalog))
    XCTAssertGreaterThan(c.x, 0.9, "near additive red")
    XCTAssertGreaterThan(c.y, 0.9, "far additive green is still drawn")
  }
}

final class ShaderLibraryTests: XCTestCase {
  /// Some toolchains do not compile Metal for command-line SwiftPM, so RenderDevice can build the
  /// shader library from the bundled sources (development fallback). The brush shader must keep
  /// compiling that way: sources are concatenated and `#include "..."` lines are dropped, so no
  /// helper may live in another file.
  func testRuntimeSourceFallbackCompilesAndExposesTheBrushFunctions() throws {
    let pkg = RenderTestSupport.repoRoot.appendingPathComponent("Packages/PlumeRender/Sources")
    let shaders = pkg.appendingPathComponent("PlumeRender/Shaders")
    let sources = try FileManager.default.contentsOfDirectory(at: shaders, includingPropertiesForKeys: nil)
      .filter { $0.pathExtension == "metal" }
    XCTAssertGreaterThanOrEqual(sources.count, 2)
    let rd = try RenderDevice()
    let lib = try RenderDevice.compile(device: rd.device,
                                       header: pkg.appendingPathComponent("PlumeShaderTypes/include/PlumeShaderTypes.h"),
                                       sources: sources)
    for name in ["vs_brush", "fs_brush", "vs_fullscreen", "fs_composite", "fs_glow_depth"] {
      XCTAssertTrue(lib.functionNames.contains(name), name)
    }
  }
}
