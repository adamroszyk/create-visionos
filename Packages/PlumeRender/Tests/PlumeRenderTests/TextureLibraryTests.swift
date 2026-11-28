// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// Brush textures are gamma data (ADR 0006): loaded without sRGB decode, mip-mapped, straight
// alpha, cached by path; a missing file becomes a 1x1 white texture. Plus the per-texture sampler
// table (BRR-30) and the sampler cache.

import Metal
import XCTest
import BrushKit
@testable import PlumeRender

final class TextureLibraryTests: XCTestCase {
  private func library(root: URL?) throws -> TextureLibrary {
    let rd = try RenderDevice()
    return TextureLibrary(device: rd.device, root: root, storageMode: .shared)
  }

  private func texel(_ t: MTLTexture, _ x: Int, _ y: Int) -> [UInt8] {
    var px = [UInt8](repeating: 0, count: 4)
    t.getBytes(&px, bytesPerRow: 4, from: MTLRegionMake2D(x, y, 1, 1), mipmapLevel: 0)
    return px
  }

  private func isSRGB(_ f: MTLPixelFormat) -> Bool {
    f == .bgra8Unorm_srgb || f == .rgba8Unorm_srgb
  }

  func testGreyPNGIsLoadedAsGammaDataNotDecodedAsSRGB() throws {
    let root = RenderTestSupport.tempDirectory("grey")
    RenderTestSupport.writePNG(root.appendingPathComponent("grey.png"), width: 8, height: 8) { _, _ in (128, 128, 128, 255) }
    let lib = try library(root: root)
    let t = lib.texture(path: "grey.png")
    XCTAssertFalse(isSRGB(t.pixelFormat), "an _srgb view would decode 50 % grey to 0.216 when sampled (got \(t.pixelFormat))")
    let px = texel(t, 3, 3)
    XCTAssertEqual(Int(px[0]), 128); XCTAssertEqual(Int(px[1]), 128); XCTAssertEqual(Int(px[2]), 128)
    XCTAssertEqual(Double(px[0]) / 255, 0.5, accuracy: 1.0 / 255)
    XCTAssertEqual(lib.loadedCount, 1)
  }

  func testAlphaStaysStraightNotPremultiplied() throws {
    let root = RenderTestSupport.tempDirectory("alpha")
    RenderTestSupport.writePNG(root.appendingPathComponent("a.png"), width: 4, height: 4) { _, _ in (255, 200, 100, 128) }
    let t = try library(root: root).texture(path: "a.png")
    var px = texel(t, 1, 1)
    if t.pixelFormat == .bgra8Unorm { px.swapAt(0, 2) }   // BGRA -> RGBA
    XCTAssertEqual(px.map(Int.init), [255, 200, 100, 128], "cut-outs test the raw alpha: colour must not be premultiplied")
  }

  func testMipmapsAreGeneratedAndTexturesAreCachedByPath() throws {
    let root = RenderTestSupport.tempDirectory("mips")
    RenderTestSupport.writePNG(root.appendingPathComponent("Marker-x/MainTex.png"), width: 64, height: 64) { _, _ in (255, 255, 255, 255) }
    let lib = try library(root: root)
    let a = lib.texture(path: "Marker-x/MainTex.png")
    XCTAssertEqual(a.mipmapLevelCount, 7, "64 x 64 has 7 levels")
    let b = lib.texture(path: "Marker-x/MainTex.png")
    XCTAssertTrue(a === b, "cached by path")
    XCTAssertEqual(lib.loadedCount, 1)
  }

  func testMissingTextureIsOneByOneWhiteAndRecordedOnce() throws {
    let root = RenderTestSupport.tempDirectory("missing")
    let lib = try library(root: root)
    let t = lib.texture(path: "Nope-0000/MainTex.png")
    XCTAssertTrue(t === lib.white)
    XCTAssertEqual(t.width, 1); XCTAssertEqual(t.height, 1)
    XCTAssertEqual(texel(t, 0, 0), [255, 255, 255, 255])
    _ = lib.texture(path: "Nope-0000/MainTex.png")
    XCTAssertEqual(lib.missing, ["Nope-0000/MainTex.png"], "logged and recorded once")
    XCTAssertEqual(lib.loadedCount, 0)
    // No root at all behaves the same.
    let none = try library(root: nil)
    XCTAssertTrue(none.texture(path: "x/MainTex.png") === none.white)
  }

  func testRepoBrushTexturesLoadThroughTheDefaultRoot() throws {
    let root = try XCTUnwrap(TextureLibrary.defaultRoot(), "Resources/Brushes should be found in a source checkout")
    let catalog = try RenderTestSupport.catalog()
    let table = BrushMaterialTable(catalog: catalog)
    let lib = try library(root: root)
    var loaded = 0
    for slot in table.slots {
      guard let path = slot.mainTexturePath else { continue }
      let t = lib.texture(path: path)
      if t !== lib.white { loaded += 1 }
    }
    XCTAssertTrue(lib.missing.isEmpty, "every sampled main texture exists in Resources/Brushes: \(lib.missing)")
    XCTAssertGreaterThan(loaded, 15)
  }

  func testTextureRootIsInjectableIntoEngineAndDevice() throws {
    let a = RenderTestSupport.tempDirectory("rootA"), b = RenderTestSupport.tempDirectory("rootB")
    // Explicit engine argument wins.
    let rd = try RenderDevice(textureRoot: a)
    XCTAssertEqual(rd.textureRoot, a)
    XCTAssertEqual(RenderEngine(renderDevice: rd, textureRoot: b).textureLibrary.root, b)
    // Otherwise the device's root; otherwise the default lookup (the repo's Resources/Brushes here).
    XCTAssertEqual(RenderEngine(renderDevice: rd).textureLibrary.root, a)
    let plain = try RenderDevice()
    XCTAssertEqual(RenderEngine(renderDevice: plain).textureLibrary.root, TextureLibrary.defaultRoot())
    XCTAssertEqual(TextureLibrary.defaultRoot()?.lastPathComponent, "Brushes")
  }

  // MARK: Samplers and import table (BRR-30)

  func testSamplerCacheSharesStatesAndDistinguishesWrapModes() throws {
    let rd = try RenderDevice()
    let cache = SamplerCache(device: rd.device)
    let a = cache.state(.default), b = cache.state(SamplerSettings())
    XCTAssertTrue(a === b)
    XCTAssertFalse(cache.state(.clamp) === a)
    XCTAssertFalse(cache.state(SamplerSettings(anisotropy: 1)) === a)
    XCTAssertEqual(cache.count, 3)
  }

  func testImportTableMatchesTheInventory() {
    func s(_ brush: String, _ slot: String = "MainTex") -> TextureImportSettings {
      TextureImportTable.settings(forPath: "\(brush)-00000000-1111-2222-3333-444444444444/\(slot).png")
    }
    XCTAssertEqual(TextureImportTable.key(forPath: "Marker-429ed64a-4e97-4466-84d3-145a861ef684/MainTex.png"), "Marker/MainTex")
    XCTAssertEqual(TextureImportTable.key(forPath: "3D Printing Brush-d3f3b18a-da03-f694-b838-28ba8e749a98/MainTex.png"),
                   "3D Printing Brush/MainTex")
    // 17 clamp, 10 explicit repeat (01a 1.6).
    XCTAssertEqual(TextureImportTable.clamp.count, 17)
    XCTAssertEqual(TextureImportTable.explicitRepeat.count, 10)
    XCTAssertTrue(TextureImportTable.clamp.isDisjoint(with: TextureImportTable.explicitRepeat))
    // Stretched-UV strokes clamp (repeat would bleed the opposite edge into the border).
    for brush in ["TaperedMarker", "CelVinyl", "SoftHighlighter", "TaperedFlat", "Splatter", "OilPaint"] {
      XCTAssertEqual(s(brush).sampler.wrapU, .clamp, brush)
      XCTAssertEqual(s(brush).sampler.wrapV, .clamp, brush)
    }
    // Tiling strips and Unity's default (-1) repeat.
    for brush in ["DuctTape", "Paper", "Marker", "Ink", "Light", "Highlighter", "VelvetInk", "Comet"] {
      XCTAssertEqual(s(brush).sampler.wrapU, .repeat, brush)
    }
    XCTAssertEqual(s("OilPaint", "BumpMap").sampler.wrapU, .repeat, "OilPaint's normal map repeats, its main texture clamps")
    XCTAssertEqual(s("Comet", "AlphaMask").sampler.wrapU, .clamp, "the gradient ramp must not wrap")
    XCTAssertEqual(s("Streamers").sampler.anisotropy, 5)
    XCTAssertEqual(s("Fire").sampler.anisotropy, 3)
    XCTAssertEqual(s("Marker").sampler.anisotropy, 4, "default")
    XCTAssertFalse(s("Waveform").mipmaps)
    XCTAssertFalse(s("NeonPulse").mipmaps)
    XCTAssertTrue(s("Ink").mipmaps)
  }

  func testMaterialSlotsCarryTheImportSamplers() throws {
    let catalog = try RenderTestSupport.catalog()
    let table = BrushMaterialTable(catalog: catalog)
    let tapered = try XCTUnwrap(table.slot(for: try RenderTestSupport.guid("TaperedMarker", catalog)))
    XCTAssertEqual(tapered.samplers[.main]?.wrapU, .clamp)
    let marker = try XCTUnwrap(table.slot(for: try RenderTestSupport.guid("Marker", catalog)))
    XCTAssertEqual(marker.samplers[.main]?.wrapU, .repeat)
  }
}
