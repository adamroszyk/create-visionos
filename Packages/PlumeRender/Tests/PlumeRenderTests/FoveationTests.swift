// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// On the headset the drawable is foveated: render targets are *physical*-sized and carry a
// rasterization rate map. The composite pass reads the intermediate HDR target, so it must read
// the *physical* texel that corresponds to the fragment it is shading. This emulates the headset's
// rate map on the Mac GPU and checks the composite output pixel-for-pixel against the HDR scene
// (with bloom off: bloom is not a pure colour transform), then checks that the bloom pyramid is
// built from, and sampled in, that same physical space.

import Metal
import XCTest
@testable import PlumeRender

final class FoveationTests: XCTestCase {
  private static let fixture: URL = {
    var u = URL(fileURLWithPath: #filePath)
    for _ in 0 ..< 4 { u.deleteLastPathComponent() }
    // Ink: cut-out edges and placeholder shading give the image plenty of detail. (Marker is an
    // unlit flat colour now, which makes the misalignment negative control too weak.)
    return u.appendingPathComponent("PlumeCore/Fixtures/TiltBrush/PerfTest/Ink.tilt")
  }()

  private func srgbEOTF(_ c: Float) -> Float { c <= 0.04045 ? c / 12.92 : powf((c + 0.055) / 1.055, 2.4) }
  private func srgbOETF(_ c: Float) -> Float {
    let v = max(c, 0)
    return v <= 0.0031308 ? v * 12.92 : 1.055 * powf(v, 1 / 2.4) - 0.055
  }
  private func toP3(_ r: Float, _ g: Float, _ b: Float) -> (Float, Float, Float) {
    (0.8225 * r + 0.1774 * g, 0.0332 * r + 0.9669 * g, 0.0171 * r + 0.0724 * g + 0.9108 * b)
  }

  /// Fraction of drawn (non-background) pixels where the drawable differs from the expected
  /// transform of the HDR scene colour, plus the number of drawn pixels.
  private func mismatch(foveated: Bool, stereo: Bool = false, shiftHDRRows: Int = 0) throws -> (fraction: Double, drawn: Int, size: String) {
    let sketch = try SketchLoader.load(url: Self.fixture)
    var settings = RenderSettings()
    settings.immersion = .full
    settings.bloom.enabled = false   // this check is for the plain colour transform; bloom has its own tests below
    let rd = try RenderDevice()
    let engine = RenderEngine(renderDevice: rd, settings: settings)
    engine.debugShareTransients = true
    var fov = FoveationEmulation(); fov.edgeRate = 0.3; fov.midRate = 0.6
    let provider = OffscreenViewProvider(device: rd.device, width: 512, height: 512, stereo: stereo,
                                         foveation: foveated ? fov : nil)
    if foveated { XCTAssertNotNil(provider.rateMap, "this GPU should support rasterization rate maps") }
    engine.inbox.post(.resetSketch(boundsMin: sketch.boundsMin, boundsMax: sketch.boundsMax))
    engine.inbox.post(.appendStrokes(sketch.strokes))
    var frames = 0
    while (frames < 3 || engine.stats.strokes < sketch.strokes.count) && frames < 2000 {
      engine.renderOnce(on: provider)
      frames += 1
    }
    let cb = rd.queue.makeCommandBuffer()!
    cb.commit(); cb.waitUntilCompleted()

    let hdr = try XCTUnwrap(engine.debugHDR)
    let w = hdr.width, h = hdr.height
    if foveated { XCTAssertLessThan(w, 512, "a foveated target must be smaller than the 512 px screen size") }
    XCTAssertEqual(provider.colorTexture.width, w)
    var half = [Float16](repeating: 0, count: w * h * 4)
    half.withUnsafeMutableBytes {
      hdr.getBytes($0.baseAddress!, bytesPerRow: w * 8, bytesPerImage: w * h * 8,
                   from: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0, slice: 0)
    }
    if shiftHDRRows != 0 {   // negative control: misalign the expectation on purpose
      let rowLen = w * 4
      half = Array(half[(shiftHDRRows * rowLen)...]) + Array(half[..<(shiftHDRRows * rowLen)])
    }
    let px = provider.rawBytes(slice: 0)   // BGRA, physical layout
    let bg = settings.fullClearColor
    var drawn = 0, bad = 0
    for i in 0 ..< w * h {
      let r = Float(half[i * 4]), g = Float(half[i * 4 + 1]), b = Float(half[i * 4 + 2])
      if abs(r - bg.x) + abs(g - bg.y) + abs(b - bg.z) < 0.02 { continue }
      drawn += 1
      let (pr, pg, pb) = toP3(srgbEOTF(min(max(r, 0), 1)), srgbEOTF(min(max(g, 0), 1)), srgbEOTF(min(max(b, 0), 1)))
      let exp = [pb, pg, pr].map { Int((min(srgbOETF($0), 1) * 255).rounded()) }
      let got = [Int(px[i * 4]), Int(px[i * 4 + 1]), Int(px[i * 4 + 2])]
      if zip(exp, got).contains(where: { abs($0 - $1) > 3 }) { bad += 1 }
    }
    return (drawn == 0 ? 1 : Double(bad) / Double(drawn), drawn, "\(w)x\(h)")
  }

  func testUnfoveatedCompositeMatchesScene() throws {
    let r = try mismatch(foveated: false)
    XCTAssertGreaterThan(r.drawn, 1000)
    XCTAssertLessThan(r.fraction, 0.01, "baseline: composite should be a pure colour transform of the scene (\(r.size))")
  }

  /// Proves the comparison can fail: a misaligned expectation must be reported as a mismatch.
  func testComparisonDetectsMisalignment() throws {
    let r = try mismatch(foveated: true, shiftHDRRows: 7)
    XCTAssertGreaterThan(r.fraction, 0.05, "negative control should mismatch")
  }

  func testFoveatedCompositeMatchesScene() throws {
    let r = try mismatch(foveated: true)
    XCTAssertGreaterThan(r.drawn, 500)
    XCTAssertLessThan(r.fraction, 0.01, "foveated: composite must read the physical texel (\(r.size), \(r.drawn) drawn px, \(r.fraction) mismatched)")
  }

  func testFoveatedStereoLayeredCompositeMatchesScene() throws {
    let r = try mismatch(foveated: true, stereo: true)
    XCTAssertGreaterThan(r.drawn, 500)
    XCTAssertLessThan(r.fraction, 0.01, "foveated layered slice 0 (\(r.size), \(r.drawn) drawn px, \(r.fraction) mismatched)")
  }

  // MARK: Bloom in physical space

  /// Foveated mono: the bloom pyramid is built from the physical HDR texels and sampled by the
  /// composite at the physical position, so the drawable equals the CPU chain over the physical
  /// image (the same check the unfoveated stereo test makes) and a displaced reference fails.
  func testFoveatedBloomMatchesTheCPUChainInPhysicalSpace() throws {
    let s = try BloomScene(size: 512, foveated: true, immersion: .full)
    s.blocks = { w, h, _ in [
      .init(x: (Int(Double(w) * 0.55) / 4) * 4, y: (Int(Double(h) * 0.40) / 4) * 4, w: 16, h: 16, value: SIMD4(40, 40, 40, 1)),
      .init(x: 6, y: h - 30, w: 24, h: 12, value: SIMD4(0.5, 0.5, 0.5, 1)),
    ] }
    s.render()
    let hdr = try XCTUnwrap(s.engine.debugHDR)
    XCTAssertLessThan(hdr.width, 512, "a foveated target is physical-sized, smaller than the 512 px screen")
    let r = s.compareToReference()
    XCTAssertLessThanOrEqual(r.worst, 2, "worst byte difference (\(hdr.width)x\(hdr.height) physical)")
    XCTAssertEqual(r.bad, 0)
    XCTAssertGreaterThan(s.compareToReference(shift: (0, 9)).worst, 8, "a misaligned reference must fail")
  }

  /// The halo is centred on the bright point in physical space (not in screen space: the screen
  /// position of a physical texel is 1.5x to 3x further out, which would put it far off).
  func testFoveatedBloomHaloIsCentredOnTheLightInPhysicalSpace() throws {
    let s = try BloomScene(size: 512, foveated: true, immersion: .full)
    var light = (x: 0, y: 0)
    s.blocks = { w, h, _ in
      light = ((Int(Double(w) * 0.55) / 4) * 4 + 8, (Int(Double(h) * 0.45) / 4) * 4 + 8)   // block centre
      return [.init(x: light.x - 8, y: light.y - 8, w: 16, h: 16, value: SIMD4(40, 40, 40, 1))]
    }
    s.render()
    let p = s.pixels()
    let c = haloCentroid(p, around: light, inner: 14, outer: 44)
    XCTAssertEqual(c.x, Double(light.x), accuracy: 3, "halo centroid x (physical px)")
    XCTAssertEqual(c.y, Double(light.y), accuracy: 3, "halo centroid y (physical px)")
    // Equal reach to the left and to the right, up and down (a symmetric halo).
    func v(_ x: Int, _ y: Int) -> Int { p.px[y * p.width + x].x }
    for d in [20, 30] {
      XCTAssertEqual(v(light.x - d, light.y), v(light.x + d, light.y), accuracy: 4, "left/right at \(d) px")
      XCTAssertEqual(v(light.x, light.y - d), v(light.x, light.y + d), accuracy: 4, "up/down at \(d) px")
    }
    // The measurement can fail: against a point 20 px away the centroid is clearly off.
    XCTAssertGreaterThan(abs(c.x - Double(light.x + 20)), 10)
  }

  func testFoveatedStereoLayeredBloomMatchesTheCPUChainPerSlice() throws {
    let s = try BloomScene(size: 512, stereo: true, foveated: true, immersion: .full)
    s.blocks = { w, h, n in
      XCTAssertEqual(n, 2)
      return [.init(slice: 0, x: (Int(Double(w) * 0.3) / 4) * 4, y: (Int(Double(h) * 0.35) / 4) * 4, w: 16, h: 16, value: SIMD4(40, 40, 40, 1)),
              .init(slice: 1, x: (Int(Double(w) * 0.6) / 4) * 4, y: (Int(Double(h) * 0.6) / 4) * 4, w: 16, h: 16, value: SIMD4(40, 40, 40, 1))]
    }
    s.render()
    for slice in 0 ..< 2 {
      let r = s.compareToReference(slice: slice)
      XCTAssertLessThanOrEqual(r.worst, 2, "slice \(slice): worst byte difference")
      XCTAssertEqual(r.bad, 0, "slice \(slice)")
    }
  }

  /// Centroid of the halo around `center`: red above the local veil (the minimum on the border of
  /// the window), inside a square window of half-size `outer`, without the light itself (`inner`).
  private func haloCentroid(_ p: (px: [SIMD4<Int>], width: Int, height: Int), around center: (x: Int, y: Int),
                            inner: Int, outer: Int) -> (x: Double, y: Double) {
    func v(_ x: Int, _ y: Int) -> Double { Double(p.px[y * p.width + x].x) }
    var floor = Double.infinity
    for d in -outer ... outer {
      floor = min(floor, v(center.x + d, center.y - outer), v(center.x + d, center.y + outer),
                  v(center.x - outer, center.y + d), v(center.x + outer, center.y + d))
    }
    var sx = 0.0, sy = 0.0, m = 0.0
    for y in center.y - outer ... center.y + outer {
      for x in center.x - outer ... center.x + outer where abs(x - center.x) > inner || abs(y - center.y) > inner {
        let w = max(0, v(x, y) - floor)
        sx += w * (Double(x) + 0.5); sy += w * (Double(y) + 0.5); m += w
      }
    }
    return m > 0 ? (sx / m, sy / m) : (0, 0)
  }
}
