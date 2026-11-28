// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// Renders fixture sketches offscreen on the Mac GPU through the same RenderEngine the headset
// uses. Smoke level: strokes arrive on the GPU, pixels are drawn, mono and stereo (layered,
// vertex-amplified) paths both work. Golden-image comparison arrives with QA-06/QA-07.

import Metal
import XCTest
@testable import PlumeRender

final class OffscreenSmokeTests: XCTestCase {
  private static let fixtures: URL = {
    // .../Packages/PlumeRender/Tests/PlumeRenderTests/<this file>
    var u = URL(fileURLWithPath: #filePath)
    for _ in 0 ..< 4 { u.deleteLastPathComponent() }
    return u.appendingPathComponent("PlumeCore/Fixtures/TiltBrush")
  }()

  private func render(_ name: String, stereo: Bool, immersion: ImmersionMode = .full, bloom: Bool = true) throws
    -> (provider: OffscreenViewProvider, engine: RenderEngine, sketch: LoadedSketch) {
    let url = Self.fixtures.appendingPathComponent(name)
    let sketch = try SketchLoader.load(url: url)
    var settings = RenderSettings()
    settings.immersion = immersion
    settings.bloom.enabled = bloom
    let rd = try RenderDevice()
    let engine = RenderEngine(renderDevice: rd, settings: settings)
    let provider = OffscreenViewProvider(device: rd.device, width: 256, height: 256, stereo: stereo)
    engine.inbox.post(.resetSketch(boundsMin: sketch.boundsMin, boundsMax: sketch.boundsMax))
    engine.inbox.post(.appendStrokes(sketch.strokes))
    var frames = 0
    while (frames < 3 || engine.stats.strokes < sketch.strokes.count) && frames < 2000 {
      engine.renderOnce(on: provider)
      frames += 1
    }
    let cb = rd.queue.makeCommandBuffer()!
    cb.commit()
    cb.waitUntilCompleted()
    return (provider, engine, sketch)
  }

  /// Fraction of pixels that differ from the first pixel (the cleared background).
  private func coverage(_ img: CGImage) -> Double {
    guard let data = img.dataProvider?.data, let p = CFDataGetBytePtr(data) else { return 0 }
    let n = img.width * img.height
    let bpp = img.bitsPerPixel / 8
    var different = 0
    for i in 0 ..< n {
      let o = i * bpp
      if abs(Int(p[o]) - Int(p[0])) + abs(Int(p[o + 1]) - Int(p[1])) + abs(Int(p[o + 2]) - Int(p[2])) > 12 { different += 1 }
    }
    return Double(different) / Double(n)
  }

  func testMonoRenderDrawsStrokes() throws {
    let r = try render("PerfTest/Marker.tilt", stereo: false)
    XCTAssertEqual(r.engine.stats.strokes, r.sketch.strokes.count)
    XCTAssertGreaterThan(r.sketch.stats.strokesGenerated, 0)
    let img = try XCTUnwrap(r.provider.readback())
    XCTAssertGreaterThan(coverage(img), 0.02, "strokes should cover part of the frame")
  }

  func testStereoLayeredRenderDrawsBothEyes() throws {
    let r = try render("PerfTest/Light.tilt", stereo: true)
    let left = try XCTUnwrap(r.provider.readback(slice: 0))
    let right = try XCTUnwrap(r.provider.readback(slice: 1))
    XCTAssertGreaterThan(coverage(left), 0.01)
    XCTAssertGreaterThan(coverage(right), 0.01)
    XCTAssertNotEqual(left.dataProvider?.data as Data?, right.dataProvider?.data as Data?, "eyes should differ")
  }

  /// ADR 0006 invariant for mixed immersion: wherever the composite draws light, alpha must be > 0
  /// (otherwise glow vanishes over passthrough). Full immersion is fully opaque. Without bloom
  /// the empty space stays at alpha 0; with bloom every pixel carries the veil's alpha (see
  /// `testMixedImmersionAlphaCoversEveryLitPixelWithBloom`).
  func testMixedImmersionAlphaCoversEveryLitPixel() throws {
    let r = try render("PerfTest/Light.tilt", stereo: false, immersion: .mixed, bloom: false)
    XCTAssertEqual(r.engine.stats.strokes, r.sketch.strokes.count)
    XCTAssertTrue(r.engine.stats.placed)
    let px = r.provider.rawBytes()          // BGRA
    var lit = 0, litWithoutAlpha = 0, transparent = 0
    for i in stride(from: 0, to: px.count, by: 4) {
      let rgbSum = Int(px[i]) + Int(px[i + 1]) + Int(px[i + 2])
      let a = px[i + 3]
      if a == 0 { transparent += 1 }
      if rgbSum > 6 {
        lit += 1
        if a == 0 { litWithoutAlpha += 1 }
      }
    }
    XCTAssertGreaterThan(lit, 500, "the sketch should light some pixels")
    XCTAssertEqual(litWithoutAlpha, 0, "lit pixels with alpha 0 would be invisible in passthrough")
    XCTAssertGreaterThan(transparent, 0, "empty space must stay transparent so passthrough shows")
  }

  /// Same invariant with bloom on: the halo is light too, so its pixels must carry alpha (alpha
  /// follows the post-bloom colour). The far field is only the 1 LSB veil of the widest octave.
  func testMixedImmersionAlphaCoversEveryLitPixelWithBloom() throws {
    let r = try render("PerfTest/Light.tilt", stereo: false, immersion: .mixed, bloom: true)
    let px = r.provider.rawBytes()          // BGRA
    var lit = 0, litWithoutAlpha = 0, maxEmptyAlpha = 0
    for i in stride(from: 0, to: px.count, by: 4) {
      let rgbSum = Int(px[i]) + Int(px[i + 1]) + Int(px[i + 2])
      if rgbSum > 6 {
        lit += 1
        if px[i + 3] == 0 { litWithoutAlpha += 1 }
      } else {
        maxEmptyAlpha = max(maxEmptyAlpha, Int(px[i + 3]))
      }
    }
    XCTAssertGreaterThan(lit, 500)
    XCTAssertEqual(litWithoutAlpha, 0, "lit pixels (halo included) with alpha 0 would be invisible in passthrough")
    XCTAssertLessThanOrEqual(maxEmptyAlpha, 3, "where nothing is lit the veil's alpha stays at the quantisation floor")
  }

  func testFullImmersionIsOpaque() throws {
    let r = try render("PerfTest/Light.tilt", stereo: false, immersion: .full)
    let px = r.provider.rawBytes()
    for i in stride(from: 3, to: px.count, by: 4) { XCTAssertEqual(px[i], 255); if px[i] != 255 { break } }
  }

  func testEveryFixtureLoadsEveryStroke() throws {
    let dir = Self.fixtures.appendingPathComponent("PerfTest")
    let files = try FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)
      .filter { $0.pathExtension == "tilt" }
    XCTAssertGreaterThanOrEqual(files.count, 30)
    for f in files {
      let s = try SketchLoader.load(url: f)
      XCTAssertEqual(s.stats.strokesSkipped, 0, "\(f.lastPathComponent) skipped \(s.stats.skippedReasons)")
      XCTAssertGreaterThan(s.stats.vertexCount, 0, f.lastPathComponent)
    }
  }
}
