// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// RPL-50: the offscreen tooling can show the alpha that the mixed-immersion policy decides. The
// raw readback keeps alpha, the PNG writer can keep it (premultiplied RGBA) or composite it over a
// checkerboard so coverage over passthrough can be inspected without a headset.

import CoreGraphics
import ImageIO
import XCTest
@testable import PlumeRender

final class OffscreenAlphaTests: XCTestCase {
  private typealias T = RenderTestSupport

  /// Light.tilt in mixed immersion: pure additive strokes, so the composite alpha comes only from
  /// the glow policy (luminance * gain, capped), never from geometry. Bloom is off by default here:
  /// these tests are about the glow-alpha mechanics, and the bloom veil (a sub-LSB wash of the
  /// wide octaves) puts alpha 1 on every pixel; the bloom-on alpha behaviour has its own tests at the end.
  private func mixedLight(_ fixture: String = "Light", bloom: Bool = false) throws -> OffscreenViewProvider {
    let sketch = try SketchLoader.load(url: T.fixtures.appendingPathComponent("PerfTest/\(fixture).tilt"))
    var settings = RenderSettings()
    settings.immersion = .mixed
    settings.bloom.enabled = bloom
    let rd = try RenderDevice()
    let engine = RenderEngine(renderDevice: rd, settings: settings)
    let provider = OffscreenViewProvider(device: rd.device, width: 192, height: 192)
    engine.inbox.post(.resetSketch(boundsMin: sketch.boundsMin, boundsMax: sketch.boundsMax))
    engine.inbox.post(.appendStrokes(sketch.strokes))
    var frames = 0
    while (frames < 3 || engine.stats.strokes < sketch.strokes.count) && frames < 2000 {
      engine.renderOnce(on: provider)
      frames += 1
    }
    let cb = rd.queue.makeCommandBuffer()!
    cb.commit(); cb.waitUntilCompleted()
    return provider
  }

  func testMixedPolicyKeepsAlphaInRawBytes() throws {
    let provider = try mixedLight()
    let px = provider.rawBytes()   // BGRA, the compositor's coverage in the 4th byte
    var transparent = 0, partial = 0, maxAlpha = 0
    for i in stride(from: 3, to: px.count, by: 4) {
      let a = Int(px[i])
      maxAlpha = max(maxAlpha, a)
      if a == 0 { transparent += 1 } else if a < 255 { partial += 1 }
    }
    XCTAssertGreaterThan(transparent, px.count / 8, "empty space stays transparent so passthrough shows")
    XCTAssertGreaterThan(partial, 200, "glow pixels carry partial alpha from the luminance policy")
    XCTAssertLessThanOrEqual(maxAlpha, Int((0.85 * 255).rounded(.up)) + 1, "alpha is capped by glowAlphaMax (0.85)")
  }

  /// The glow-depth contract (ADR 0006) holds for both additive blend presets: `One One` (Light)
  /// and `SrcAlpha One` (Highlighter, SoftHighlighter, VelvetInk) write the glow distance, so every
  /// pixel that shows light over passthrough has alpha.
  func testEveryLitPixelHasAlphaForBothAdditivePresets() throws {
    for fixture in ["Light", "SoftHighlighter", "Highlighter", "Velvet"] {
      let provider = try mixedLight(fixture)
      let px = provider.rawBytes()
      var lit = 0, litWithoutAlpha = 0
      for i in stride(from: 0, to: px.count, by: 4) where Int(px[i]) + Int(px[i + 1]) + Int(px[i + 2]) > 6 {
        lit += 1
        if px[i + 3] == 0 { litWithoutAlpha += 1 }
      }
      XCTAssertGreaterThan(lit, 300, fixture)
      XCTAssertEqual(litWithoutAlpha, 0, "\(fixture): lit pixels with alpha 0 would be invisible in passthrough")
    }
  }

  func testCheckerboardCompositeShowsTransparencyAndAddsLight() throws {
    let provider = try mixedLight()
    let raw = provider.rawBytes()
    let img = try XCTUnwrap(provider.readback(alpha: .overCheckerboard(tile: 8)))
    let data = try XCTUnwrap(img.dataProvider?.data)
    let p = try XCTUnwrap(CFDataGetBytePtr(data))
    let w = img.width
    func rgb(_ x: Int, _ y: Int) -> [Int] { (0 ..< 3).map { Int(p[(y * w + x) * 4 + $0]) } }
    func rawBGRA(_ x: Int, _ y: Int) -> [Int] { (0 ..< 4).map { Int(raw[(y * w + x) * 4 + $0]) } }
    // The corner is empty: the pixel is the backdrop, alternating per 8 px tile.
    XCTAssertEqual(rawBGRA(0, 0)[3], 0)
    XCTAssertEqual(rgb(0, 0), [204, 204, 204])
    XCTAssertEqual(rgb(8, 0), [140, 140, 140])
    XCTAssertEqual(rgb(8, 8), [204, 204, 204])
    // Where light was drawn the result is the (premultiplied) light plus what shows through.
    var checked = 0
    for y in stride(from: 0, to: img.height, by: 3) {
      for x in stride(from: 0, to: w, by: 3) {
        let r = rawBGRA(x, y)
        guard r[3] > 0 else { continue }
        let backdrop = ((x / 8 + y / 8) & 1) == 0 ? 204 : 140
        // RGBA output vs BGRA raw: red = raw[2], blue = raw[0].
        let expectedR = min(255, r[2] + (255 - r[3]) * backdrop / 255)
        XCTAssertEqual(rgb(x, y)[0], expectedR, accuracy: 1)
        checked += 1
      }
    }
    XCTAssertGreaterThan(checked, 100)
  }

  func testPNGWritersKeepOrDropAlpha() throws {
    let provider = try mixedLight()
    let dir = T.tempDirectory("png")
    let kept = dir.appendingPathComponent("alpha.png")
    let dropped = dir.appendingPathComponent("noalpha.png")
    let checker = dir.appendingPathComponent("checker.png")
    try provider.writePNG(to: kept, alpha: .premultipliedRGBA)
    try provider.writePNG(to: dropped)
    try provider.writePNG(to: checker, alpha: .overCheckerboard(tile: 16))

    func load(_ u: URL) throws -> CGImage {
      let src = try XCTUnwrap(CGImageSourceCreateWithURL(u as CFURL, nil))
      return try XCTUnwrap(CGImageSourceCreateImageAtIndex(src, 0, nil))
    }
    func alphaBytes(_ img: CGImage) throws -> [UInt8] {
      // Redraw into RGBA8 premultiplied to read alpha regardless of the file's own layout.
      var out = [UInt8](repeating: 0, count: img.width * img.height * 4)
      let ctx = try XCTUnwrap(CGContext(data: &out, width: img.width, height: img.height, bitsPerComponent: 8,
                                        bytesPerRow: img.width * 4, space: CGColorSpaceCreateDeviceRGB(),
                                        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
      ctx.draw(img, in: CGRect(x: 0, y: 0, width: img.width, height: img.height))
      return stride(from: 3, to: out.count, by: 4).map { out[$0] }
    }
    let a = try alphaBytes(try load(kept))
    XCTAssertEqual(a[0], 0, "empty corner is transparent in the alpha PNG")
    XCTAssertTrue(a.contains { $0 > 0 }, "lit pixels have alpha")
    XCTAssertTrue(a.contains { $0 == 0 })
    XCTAssertTrue(try alphaBytes(try load(dropped)).allSatisfy { $0 == 255 }, "the default writer drops alpha (opaque PNG)")
    XCTAssertTrue(try alphaBytes(try load(checker)).allSatisfy { $0 == 255 }, "the checkerboard composite is opaque")
  }

  // MARK: Bloom halo in mixed immersion (ADR 0006 invariant, RPL-07 / RPL-08)

  /// Reverse-Z depth of the offscreen drawable (0 = far plane / nothing), row-major.
  private func depthPixels(_ s: BloomScene) throws -> [Float] {
    let tex = s.provider.depthTexture
    let w = tex.width, h = tex.height
    let buf = try XCTUnwrap(s.rd.device.makeBuffer(length: w * h * 4, options: .storageModeShared))
    let cb = s.rd.queue.makeCommandBuffer()!
    let blit = cb.makeBlitCommandEncoder()!
    blit.copy(from: tex, sourceSlice: 0, sourceLevel: 0, sourceOrigin: MTLOrigin(x: 0, y: 0, z: 0),
              sourceSize: MTLSize(width: w, height: h, depth: 1), to: buf, destinationOffset: 0,
              destinationBytesPerRow: w * 4, destinationBytesPerImage: w * h * 4)
    blit.endEncoding()
    cb.commit(); cb.waitUntilCompleted()
    return Array(UnsafeBufferPointer(start: buf.contents().assumingMemoryBound(to: Float.self), count: w * h))
  }

  /// RPL-08 (GlowHaloPass): a halo pixel has alpha from the post-bloom luminance and, since the halo min-pyramid,
  /// the glow depth of the stroke it glows from. By the ADR 0006 invariant (alpha > 0 exactly where a valid depth is
  /// written) the compositor then shows it over passthrough; before, the halo was cut off at the stroke's own quads.
  func testBloomHaloOutsideTheStrokeHasAlphaAndTheStrokesDepth() throws {
    let s = try BloomScene(size: 256, immersion: .mixed)
    // A 20 cm-wide... a 2 dm additive quad at 0.5 m (about 51 px wide, centred), plus 100x light in
    // its middle: the brush shader does not boost HDR yet, so the test supplies the boost.
    s.engine.inbox.post(.appendStrokes([T.quad(brush: nil, blend: .additive, rgba: (255, 255, 255, 255), z: 5, half: 1)]))
    s.blocks = { _, _, _ in [.init(x: 112, y: 112, w: 32, h: 32, value: SIMD4(100, 100, 100, 0))] }
    s.render(frames: 4)
    let p = s.pixels()
    let depth = try depthPixels(s)
    func at(_ x: Int, _ y: Int) -> (a: Int, rgb: Int, depth: Float) {
      let q = p.px[y * p.width + x]
      return (q.w, q.x + q.y + q.z, depth[y * p.width + x])
    }
    let core = at(128, 128), edge = at(106, 128), halo = at(128, 90)
    XCTAssertGreaterThan(core.a, 0); XCTAssertGreaterThan(core.depth, 0, "the stroke's own pixels get glow depth")
    XCTAssertGreaterThan(edge.a, 0); XCTAssertGreaterThan(edge.depth, 0)
    XCTAssertGreaterThan(halo.rgb, 30, "a visible halo 12 px above the stroke")
    XCTAssertGreaterThan(halo.a, 0, "alpha follows the post-bloom colour")
    XCTAssertEqual(halo.depth, core.depth, accuracy: 0.01, "the halo takes the stroke's glow depth (RPL-08)")
    var litNoDepth = 0, lit = 0
    for i in 0 ..< p.px.count where p.px[i].w > 0 {
      lit += 1
      if depth[i] == 0 { litNoDepth += 1 }
    }
    XCTAssertGreaterThan(lit, 2000, "most of the lit area is halo")
    XCTAssertEqual(litNoDepth, 0, "no pixel with alpha lacks a depth (\(litNoDepth) of \(lit))")
  }
}
