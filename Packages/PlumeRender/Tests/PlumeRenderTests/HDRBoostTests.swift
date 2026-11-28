// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// HDR emissive boost (RPL-02, BRR-19): the Bloom shader (Light) turns its colour into values far above 1
// with upstream's `bloomColor` (Brush.cginc:26-37), so the core of a stroke goes white-hot once the
// composite clips it. Checked in the rgba16Float scene target (before the composite), plus what the
// boost does to the mixed-immersion alpha policy (`glowAlpha` clamps before it takes the luminance).

import Metal
import simd
import XCTest
import BrushKit
@testable import PlumeRender

final class HDRBoostTests: XCTestCase {
  private typealias T = RenderTestSupport
  private var catalog: BrushCatalog!

  override func setUpWithError() throws {
    catalog = try T.catalog()
  }

  private func brush(_ name: String) throws -> UUID { try T.guid(name, catalog) }

  /// Upstream `bloomColor` in Swift (Brush.cginc:26-37), the oracle for the shader.
  private func bloomColor(_ c: SIMD4<Float>, gain: Float) -> SIMD4<Float> {
    let cmin = simd_length(SIMD3(c.x, c.y, c.z)) * 0.05
    var r = SIMD4(max(c.x, cmin), max(c.y, cmin), max(c.z, cmin), c.w)
    r = SIMD4(powf(r.x, 2.2), powf(r.y, 2.2), powf(r.z, 2.2), powf(r.w, 2.2))
    let k = 2 * expf(gain * 10)
    return SIMD4(r.x * k, r.y * k, r.z * k, r.w)
  }

  private func render(_ strokes: [PackedStroke], immersion: ImmersionMode = .mixed, bloom: Bool = false,
                      size: Int = 64) throws -> T.Scene {
    var settings = RenderSettings()
    settings.audio = .off   // Light and SoftHighlighter have audio-reactive branches (AudioShaderTests); these pin the plain boost
    settings.immersion = immersion
    settings.placement = .worldOrigin
    settings.bloom.enabled = bloom
    let rd = try RenderDevice()
    let engine = RenderEngine(renderDevice: rd, settings: settings, textureRoot: T.tempDirectory("empty"), catalog: catalog)
    engine.debugShareTransients = true
    let provider = OffscreenViewProvider(device: rd.device, width: size, height: size)
    engine.inbox.post(.resetSketch(boundsMin: .zero, boundsMax: .zero))
    engine.inbox.post(.appendStrokes(strokes))
    var frames = 0
    while (frames < 3 || engine.stats.strokes < strokes.count) && frames < 500 {
      engine.renderOnce(on: provider)
      frames += 1
    }
    let cb = rd.queue.makeCommandBuffer()!
    cb.commit(); cb.waitUntilCompleted()
    return T.Scene(rd: rd, engine: engine, provider: provider)
  }

  private func quad(_ name: String, blend: BlendPreset, rgba: (UInt8, UInt8, UInt8, UInt8), key: UInt64 = 0) throws -> PackedStroke {
    T.quad(brush: try brush(name), blend: blend, rgba: rgba, key: key)
  }

  // Light's example colour from the gap analysis (0.3, 0.8, 1.0).
  private let lightColor: (UInt8, UInt8, UInt8, UInt8) = (77, 204, 255, 255)

  func testLightColourBecomesTheUpstreamHDRValue() throws {
    let scene = try render([try quad("Light", blend: .additive, rgba: lightColor)])
    let c = try T.hdrCenter(scene)
    let input = SIMD4<Float>(77.0 / 255, 204.0 / 255, 1, 1)
    let want = bloomColor(input, gain: 0.45)
    XCTAssertEqual(c.x, want.x, accuracy: want.x * 0.01)
    XCTAssertEqual(c.y, want.y, accuracy: want.y * 0.01)
    XCTAssertEqual(c.z, want.z, accuracy: want.z * 0.01)
    // The documented upstream numbers for (0.3, 0.8, 1.0): (12.7, 110.2, 180.0).
    XCTAssertEqual(c.x, 12.7, accuracy: 12.7 * 0.04)
    XCTAssertEqual(c.y, 110.2, accuracy: 110.2 * 0.02)
    XCTAssertEqual(c.z, 180.0, accuracy: 180.0 * 0.02)
    XCTAssertGreaterThan(c.z, 100, "values far above 1 reach the HDR scene target")
  }

  func testMarkerIsNotBoosted() throws {
    // Marker (Unlit, cut-out) keeps its plain gamma colour: nothing above 1 is written.
    let scene = try render([try quad("Marker", blend: .cutout, rgba: lightColor)])
    let c = try T.hdrCenter(scene)
    XCTAssertEqual(c.x, 77.0 / 255, accuracy: 0.004)
    XCTAssertEqual(c.y, 204.0 / 255, accuracy: 0.004)
    XCTAssertEqual(c.z, 1.0, accuracy: 0.004)
    let (px, _, _) = try T.hdrPixels(scene)
    XCTAssertLessThanOrEqual(px.map { max($0.x, $0.y, $0.z) }.max() ?? 0, 1.001)
    // Same for an additive brush without bloomColor in its shader (Highlighter, SoftHighlighter).
    for name in ["Highlighter", "SoftHighlighter"] {
      let s = try render([try quad(name, blend: .additive, rgba: lightColor)])
      let v = try T.hdrCenter(s)
      XCTAssertLessThanOrEqual(max(v.x, v.y, v.z), 1.001, name)
    }
  }

  func testGainComesFromTheMaterialAndAlphaIsPowedLikeUpstream() throws {
    // Light's _EmissionGain is 0.45 (2 * exp(4.5) = 180.03). A pressure alpha of 128/255 is raised to
    // 2.2 as well ("looks better as-is", Brush.cginc:33-34): the premultiplied blue is 180 * 0.2186.
    let table = BrushMaterialTable(catalog: catalog)
    let slot = try XCTUnwrap(table.slot(for: try brush("Light")))
    XCTAssertEqual(slot.uniforms.emissionGain, 0.45, accuracy: 1e-6)
    XCTAssertTrue(slot.isBloom)
    let scene = try render([try quad("Light", blend: .additive, rgba: (255, 255, 255, 128))])
    let c = try T.hdrCenter(scene)
    let a = powf(128.0 / 255, 2.2)
    XCTAssertEqual(c.z, 2 * expf(4.5) * a, accuracy: 2 * expf(4.5) * a * 0.01)
    XCTAssertEqual(c.x, c.z, accuracy: 0.01 * c.z, "white stays white")
  }

  func testOnlyShadersThatCallBloomColorAreFlagged() throws {
    // Brush/Bloom (Light) is the one ported fragment that calls bloomColor. Fire, Waveform,
    // ChromaticWave, NeonPulse, Electricity and LightWire also do, but their procedural fragments
    // multiply the boost (wave 2/3): flagging their flat placeholder would blow them out to white.
    let table = BrushMaterialTable(catalog: catalog)
    let flagged = catalog.brushes.filter { table.slot(for: $0.guid)?.isBloom == true }.map(\.name)
    XCTAssertEqual(flagged, ["Light"])
  }

  func testMixedImmersionAlphaStaysWithinThePolicyWhenTheBoostClips() throws {
    // glowAlpha clamps the colour to 1 *before* it takes the luminance and caps at glowAlphaMax, so the
    // boost cannot push alpha past the policy: the core of a boosted stroke gets min(0.6 * 1, 0.85)
    // regardless of how far above 1 it is, an unboosted (0.3, 0.8, 1.0) additive stroke gets 0.6 * 0.708.
    let boosted = try render([try quad("Light", blend: .additive, rgba: lightColor)])
    let plain = try render([try quad("TaperedHighlighter", blend: .additive, rgba: lightColor)])   // Brush/Additive, alpha 1: the raw colour, no boost
    func centreBGRA(_ s: T.Scene) -> [UInt8] {
      let p = s.provider.rawBytes()
      let w = s.provider.colorTexture.width, h = s.provider.colorTexture.height
      let i = ((h / 2) * w + w / 2) * 4
      return Array(p[i ..< i + 4])
    }
    let b = centreBGRA(boosted), p = centreBGRA(plain)
    let aBoosted = Float(b[3]) / 255, aPlain = Float(p[3]) / 255
    XCTAssertEqual(aBoosted, 0.6, accuracy: 0.01, "white-hot core: alpha = glowAlphaGain * luma(1)")
    XCTAssertEqual(aPlain, 0.6 * (0.2126 * 77 / 255 + 0.7152 * 204 / 255 + 0.0722), accuracy: 0.01)
    XCTAssertGreaterThan(aBoosted, aPlain + 0.1, "the boosted core shows more strongly over passthrough")
    XCTAssertLessThanOrEqual(aBoosted, 0.85 + 1.0 / 255, "never above glowAlphaMax")
    // The clipped core is white; the unboosted stroke keeps its (gamma) colour.
    XCTAssertGreaterThan(Int(b[0]), 245, "blue")
    XCTAssertGreaterThan(Int(b[1]), 245, "green")
    XCTAssertGreaterThan(Int(b[2]), 245, "red")
    XCTAssertLessThan(Int(p[2]), 200, "the unboosted stroke is not white")
  }

  func testHeavyOverdrawOfBoostedStrokesStaysFiniteInTheComposite() throws {
    // 400 layers of 180x light overflow half-float range (inf) in the scene target: the composite's
    // saturate() must turn that into plain white, not black or NaN.
    let strokes = try (0 ..< 400).map { try quad("Light", blend: .additive, rgba: lightColor, key: UInt64($0 + 1)) }
    let scene = try render(strokes)
    let (px, _, _) = try T.hdrPixels(scene)
    XCTAssertTrue(px.contains { $0.x.isInfinite || $0.z.isInfinite } || px.allSatisfy { $0.z > 1000 },
                  "the test must actually overdraw beyond 1000x")
    let p = scene.provider.rawBytes()
    let w = scene.provider.colorTexture.width, h = scene.provider.colorTexture.height
    let i = ((h / 2) * w + w / 2) * 4
    XCTAssertGreaterThan(Int(p[i]), 245)
    XCTAssertGreaterThan(Int(p[i + 1]), 245)
    XCTAssertGreaterThan(Int(p[i + 2]), 245)
    XCTAssertEqual(Float(p[i + 3]) / 255, 0.6, accuracy: 0.01)
  }

  func testHeavyOverdrawWithBloomOnLeavesNoBlackHoles() throws {
    // Same overdraw with the bloom pyramid running: an inf in the scene target must not spread NaN
    // (black pixels) through the blur.
    let strokes = try (0 ..< 400).map { try quad("Light", blend: .additive, rgba: lightColor, key: UInt64($0 + 1)) }
    let scene = try render(strokes, bloom: true)
    let p = scene.provider.rawBytes()
    let w = scene.provider.colorTexture.width, h = scene.provider.colorTexture.height
    var dark = 0, lit = 0
    for y in h / 4 ..< 3 * h / 4 {
      for x in w / 4 ..< 3 * w / 4 {
        let i = (y * w + x) * 4
        if p[i] > 200 && p[i + 1] > 200 && p[i + 2] > 200 { lit += 1 } else { dark += 1 }
      }
    }
    XCTAssertEqual(dark, 0, "\(dark) of \(dark + lit) central pixels are not white")
  }

  func testAdditiveBoostStillWritesGlowDepthOnlyWhereLightIsAdded() throws {
    // The glow-distance contract is independent of the colour range: a boosted fragment writes its view
    // depth, a fragment that adds nothing (texture alpha 0) does not (PLMatSkipEmpty), so the
    // composite never derives alpha or depth for empty texels.
    let root = try T.textureRoot(forBrush: "Light", catalog: catalog) { x, _ in x < 32 ? (255, 255, 255, 0) : (255, 255, 255, 255) }
    var settings = RenderSettings()
    settings.immersion = .mixed
    settings.placement = .worldOrigin
    settings.bloom.enabled = false
    let rd = try RenderDevice()
    let engine = RenderEngine(renderDevice: rd, settings: settings, textureRoot: root, catalog: catalog)
    engine.debugShareTransients = true
    let provider = OffscreenViewProvider(device: rd.device, width: 64, height: 64)
    engine.inbox.post(.resetSketch(boundsMin: .zero, boundsMax: .zero))
    engine.inbox.post(.appendStrokes([try quad("Light", blend: .additive, rgba: lightColor)]))
    var frames = 0
    while (frames < 3 || engine.stats.strokes < 1) && frames < 500 { engine.renderOnce(on: provider); frames += 1 }
    let cb = rd.queue.makeCommandBuffer()!
    cb.commit(); cb.waitUntilCompleted()
    let scene = T.Scene(rd: rd, engine: engine, provider: provider)
    let p = provider.rawBytes()
    func alpha(_ x: Int, _ y: Int) -> Int { Int(p[(y * 64 + x) * 4 + 3]) }
    XCTAssertEqual(alpha(16, 32), 0, "texture alpha 0: nothing added, no coverage")
    XCTAssertGreaterThan(alpha(48, 32), 140, "boosted core: coverage")
    _ = scene
  }
}
