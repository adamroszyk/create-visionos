// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// The light-ribbon shaders of Ribbons.metal through the real engine on the Mac GPU: Streamers, Rainbow,
// Comet, Plasma, Electricity, HyperGrid, DanceFloor and Wireframe. Pixel values come from the HDR scene
// target. Every test freezes the shader clock (`timeOverride`) so the groove and the scrolling are
// deterministic; `.off` is the plain look, `.synthetic` runs the AUDIO_REACTIVE branch. Expected values
// are written from the upstream formulas (Assets/Resources/Brushes/Basic/<Name>/<Name>.shader), not read
// back from the renderer.

import Metal
import XCTest
import simd
import BrushKit
import PlumeShaderTypes
import StrokeKit
@testable import PlumeRender

final class RibbonShaderTests: XCTestCase {
  private typealias T = RenderTestSupport
  private var catalog: BrushCatalog!
  private let groove = AudioReactivity.synthetic(bpm: 120)
  private let feed = SyntheticAudioFeed(bpm: 120)

  override func setUpWithError() throws {
    catalog = try T.catalog()
  }

  // MARK: Helpers

  private func brush(_ name: String) throws -> UUID { try T.guid(name, catalog) }

  private func slot(_ name: String) throws -> MaterialSlot {
    try XCTUnwrap(BrushMaterialTable(catalog: catalog).slot(for: try brush(name)), name)
  }

  /// One vertex of a hand-built stroke (any of the stroke families).
  private struct V {
    var p: SIMD3<Float>
    var uv: SIMD3<Float>
    var normal = SIMD3<Float>(0, 0, -1)
    var rgba: (UInt8, UInt8, UInt8, UInt8) = (255, 255, 255, 255)
    var uv1 = SIMD4<Float>(0, 0, 0, 0)
  }

  private func pack(_ verts: [V], family: VertexFamily, indices: [UInt32], brush: UUID, blend: BlendPreset) -> PackedStroke {
    var bytes: [UInt8] = []
    for v in verts {
      var base = PLStrokeVertex()
      base.position = pl_packed_float3(x: v.p.x, y: v.p.y, z: v.p.z)
      base.normal = pl_packed_float3(x: v.normal.x, y: v.normal.y, z: v.normal.z)
      base.tangent = pl_packed_float4(x: 1, y: 0, z: 0, w: 1)
      base.uv0 = pl_packed_float3(x: v.uv.x, y: v.uv.y, z: v.uv.z)
      base.color = pl_uchar4(r: v.rgba.0, g: v.rgba.1, b: v.rgba.2, a: v.rgba.3)
      switch family {
      case .strokeOffset:
        var o = PLStrokeOffsetVertex()
        o.base = base
        o.offset = pl_packed_float3(x: v.uv1.x, y: v.uv1.y, z: v.uv1.z)
        withUnsafeBytes(of: &o) { bytes.append(contentsOf: $0) }
      case .lifetimeQuad:
        var q = PLLifetimeQuadVertex()
        q.base = base
        q.uv1 = pl_packed_float4(x: v.uv1.x, y: v.uv1.y, z: v.uv1.z, w: v.uv1.w)
        withUnsafeBytes(of: &q) { bytes.append(contentsOf: $0) }
      default:
        withUnsafeBytes(of: &base) { bytes.append(contentsOf: $0) }
      }
    }
    let lo = verts.reduce(SIMD3<Float>(repeating: .infinity)) { simd_min($0, $1.p) }
    let hi = verts.reduce(SIMD3<Float>(repeating: -.infinity)) { simd_max($0, $1.p) }
    return PackedStroke(key: 1, family: family, blend: blend, brush: brush, cullBackfaces: false, vertices: bytes,
                        indices: indices, vertexCount: verts.count, boundsMin: lo - 1, boundsMax: hi + 1)
  }

  /// A camera-facing quad of any family, u running left to right and v bottom to top (both 0...1). At z = 5 the
  /// view sees +-5 dm, so `halfX = halfY = 5` fills the frame exactly. Lifetime quads get uv1 = corner - centre and the birth
  /// time, offset quads the offset to the vertex from the midline (here: vertical).
  private func quad(_ name: String, family: VertexFamily = .stroke, blend: BlendPreset = .additive,
                    rgba: (UInt8, UInt8, UInt8, UInt8) = (255, 255, 255, 255), halfX: Float = 4, halfY: Float = 5,
                    centre: SIMD2<Float> = SIMD2(0, 15), birth: Float = 0, radius: Float = 0,
                    normal: SIMD3<Float> = SIMD3(0, 0, -1)) throws -> PackedStroke {
    var verts: [V] = []
    for (u, v) in [(Float(0), Float(0)), (1, 0), (1, 1), (0, 1)] {
      let p = SIMD3<Float>(centre.x + (u * 2 - 1) * halfX, centre.y + (v * 2 - 1) * halfY, 5)
      var vert = V(p: p, uv: SIMD3(u, v, radius), normal: normal, rgba: rgba)
      let corner = SIMD3<Float>(p.x - centre.x, p.y - centre.y, 0)
      vert.uv1 = family == .strokeOffset ? SIMD4(0, corner.y, 0, 0) : SIMD4(corner, birth)
      verts.append(vert)
    }
    return pack(verts, family: family, indices: [0, 1, 2, 0, 2, 3], brush: try brush(name), blend: blend)
  }

  private struct Image {
    var px: [SIMD4<Float>]
    var w: Int
    var h: Int
    /// The cleared background (the corner pixel: every test leaves the corners empty).
    var background: SIMD3<Float> { SIMD3(px[0].x, px[0].y, px[0].z) }
    func at(_ col: Int, _ row: Int) -> SIMD3<Float> { let p = px[row * w + col]; return SIMD3(p.x, p.y, p.z) }
    /// The colour a pixel gained over the background (the scene clears to a dark blue, not black).
    func light(_ col: Int, _ row: Int) -> SIMD3<Float> { at(col, row) - background }
    /// Light added over the background, summed over the channels.
    func energy(_ col: Int, _ row: Int) -> Float { let d = at(col, row) - background; return d.x + d.y + d.z }
    func isLit(_ col: Int, _ row: Int, _ threshold: Float = 0.3) -> Bool { energy(col, row) > threshold }
    var totalEnergy: Float { (0 ..< w * h).reduce(0) { $0 + energy($1 % w, $1 / w) } }
    /// The view is 10 dm wide and tall at the quad's depth, centred on (0, 15).
    func col(forX x: Float) -> Int { max(0, min(w - 1, Int(((x + 5) / 10 * Float(w)).rounded(.down)))) }
    func row(forY y: Float) -> Int { max(0, min(h - 1, Int(((20 - y) / 10 * Float(h)).rounded(.down)))) }
    /// Pixel row of v (0 bottom ... 1 top) when the quad spans the frame vertically (halfY = 5).
    func row(forV v: Float) -> Int { row(forY: 10 + 10 * v) }
    /// Pixel column of u for a quad centred at x = 0 with half-width `halfX`.
    func col(forU u: Float, halfX: Float) -> Int { col(forX: -halfX + 2 * halfX * u) }
  }

  private func render(_ strokes: [PackedStroke], time: Float, audio: AudioReactivity = .off, size: Int = 128,
                      textureRoot: URL? = T.brushTextures) throws -> Image {
    let s = try T.render(strokes, textureRoot: textureRoot, catalog: catalog, size: size) {
      $0.timeOverride = time
      $0.audio = audio
    }
    let (px, w, h) = try T.hdrPixels(s)
    return Image(px: px, w: w, h: h)
  }

  private func difference(_ a: Image, _ b: Image) -> Float {
    zip(a.px, b.px).reduce(0) { $0 + abs($1.0.x - $1.1.x) + abs($1.0.y - $1.1.y) + abs($1.0.z - $1.1.z) }
  }

  /// A texture root where the brush's MainTex (and AlphaMask, if given) are generated.
  private func textureRoot(_ name: String, main: ((Int, Int) -> (UInt8, UInt8, UInt8, UInt8))? = nil,
                           mask: ((Int, Int) -> (UInt8, UInt8, UInt8, UInt8))? = nil, maskWidth: Int = 64) throws -> URL {
    let s = try slot(name)
    let root = T.tempDirectory("ribbon")
    if let main { T.writePNG(root.appendingPathComponent(try XCTUnwrap(s.textures[.main])), width: 64, height: 64, main) }
    if let mask { T.writePNG(root.appendingPathComponent(try XCTUnwrap(s.textures[.mask])), width: maskWidth, height: 1, mask) }
    return root
  }

  private func uniformTexture(_ name: String, _ c: (UInt8, UInt8, UInt8, UInt8)) throws -> URL {
    try textureRoot(name, main: { _, _ in c })
  }

  // MARK: Catalog

  func testEveryRibbonShaderIsPortedWithItsUpstreamPasses() throws {
    let expected: [(name: String, blend: BlendPreset, vertex: [String], fragment: [String])] = [
      ("Streamers", .additive, ["vs_brush_ex"], ["fs_streamers"]),
      ("Rainbow", .additive, ["vs_brush_ex"], ["fs_rainbow"]),
      ("Comet", .additive, ["vs_comet"], ["fs_comet"]),
      ("Plasma", .additive, ["vs_brush_ex"], ["fs_plasma"]),
      ("Electricity", .additive, ["vs_electricity_1", "vs_electricity_2", "vs_electricity_3"],
       ["fs_electricity", "fs_electricity", "fs_electricity"]),
      ("HyperGrid", .additive, ["vs_hypergrid"], ["fs_hypergrid"]),
      ("DanceFloor", .opaque, ["vs_dancefloor"], ["fs_dancefloor"]),   // the Category state is commented out upstream
      ("Wireframe", .additive, ["vs_brush_ex"], ["fs_wireframe"]),
    ]
    for e in expected {
      let s = try slot(e.name)
      XCTAssertFalse(s.isPlaceholder, e.name)
      XCTAssertEqual(s.blend, e.blend, e.name)
      XCTAssertEqual(s.passes.compactMap(\.vertex), e.vertex, e.name)
      XCTAssertEqual(s.passes.compactMap(\.fragment), e.fragment, e.name)
    }
    XCTAssertEqual(try slot("Plasma").uniforms.fparams.0.x, 0.5, "Plasma.mat tiles _MainTex (0.5, 1)")
  }

  func testRibbonPipelinesBuildForStereoAmplificationAndEveryStrokeFamily() throws {
    // visionOS draws both eyes in one amplified pass: the vertex functions take `amplification_id` like the template.
    let rd = try RenderDevice()
    let cache = PipelineCache(rd, vertexMaterial: true)
    let names = ["Fire", "Streamers", "Rainbow", "Comet", "Plasma", "Electricity", "HyperGrid", "DanceFloor", "Wireframe"]
    for name in names {
      let s = try slot(name)
      for pass in s.passes {
        for family in [VertexFamily.stroke, .strokeOffset, .lifetimeQuad] {
          let key = PipelineCache.BrushKey(family: family, blend: pass.blend ?? s.blend, vertexFunction: pass.vertex,
                                           fragmentFunction: pass.fragment, amplified: true, viewCount: 2,
                                           depthFormat: .depth32Float)
          XCTAssertNoThrow(try cache.brushPipeline(key), "\(name) \(family)")
        }
      }
    }
  }

  // MARK: Fire (ported earlier; the v direction of its displacement is fixed here)

  func testFireDisplacesTheSecondSampleDownInUnityV() throws {
    // Fire.shader: tex2D(_MainTex, uv + (scroll, 0) - displacement * _DisplacementIntensity): both u and Unity's v move
    // by -d * 0.1. A texture whose red channel is Unity's v and whose alpha is a constant 0.502 must therefore show
    // red = v - 0.0502. (Metal's v runs the other way: adding the offset unchanged would give v + 0.0502.)
    let root = try T.textureRoot(forBrush: "Fire", catalog: catalog) { _, y in
      (UInt8((255 * (1 - (Float(y) + 0.5) / 64)).rounded()), 0, 0, 128)
    }
    let img = try render([try quad("Fire")], time: 0.3, size: 200, textureRoot: root)
    let boost = 2 * expf(try slot("Fire").uniforms.emissionGain * 10)
    let d = Float(128) / 255 * (try slot("Fire").uniforms.displacementIntensity)
    for v: Float in [0.3, 0.5, 0.7] {
      let got = img.light(img.w / 2, img.row(forV: v)).x
      XCTAssertEqual(got, boost * (v - d) * Float(128) / 255, accuracy: boost * 0.03, "v = \(v)")
    }
  }

  // MARK: Streamers

  /// Streamers: five rows of the texture, the hot spot boosted by `tex += tex^2 * 55`, row borders faded by
  /// `fmod(uvs.y, 1)^2 * (1 - fmod(uvs.y, 1))^2` (so each row is brightest in its middle and black at its edge).
  func testStreamersDrawFiveRowsThatFadeAtTheirBorders() throws {
    let white = try uniformTexture("Streamers", (255, 255, 255, 255))
    let img = try render([try quad("Streamers")], time: 0.3, size: 256, textureRoot: white)
    // Mean light per pixel row over the columns the quad covers.
    let cols = img.w / 4 ... 3 * img.w / 4
    func rowLight(_ r: Int) -> Float { cols.reduce(0) { $0 + img.energy($1, r) } / Float(cols.count) }
    var peaks: [Float] = [], borders: [Float] = []
    for k in 0 ..< 5 {
      let centre = img.row(forV: (Float(k) + 0.5) / 5)
      peaks.append((centre - 6 ... centre + 6).map(rowLight).max() ?? 0)
    }
    for k in 1 ..< 5 {
      let border = img.row(forV: Float(k) / 5)
      borders.append((border - 2 ... border + 2).map(rowLight).min() ?? 0)
    }
    for (k, peak) in peaks.enumerated() { XCTAssertGreaterThan(peak, 20, "row \(k) carries a bright streamer") }
    for (k, b) in borders.enumerated() {
      XCTAssertLessThan(b, 0.15 * (peaks.min() ?? 0), "the border between rows \(k) and \(k + 1) is dark")
    }
  }

  func testStreamersBoostTheHotSpotAndScaleWithEmissionGain() throws {
    // tex = g + 55 g^2 for rgb and alpha alike; the colour is rgb * a: (g + 55 g^2)^2. The same pixels are lit in both
    // images (same uvs), so the ratio of the total light is exact.
    func total(_ grey: UInt8) throws -> Float {
      try render([try quad("Streamers")], time: 0.3, textureRoot: try uniformTexture("Streamers", (grey, grey, grey, grey))).totalEnergy
    }
    let g = Float(128) / 255
    let expectedRatio = powf((g + 55 * g * g) / 56, 2)
    XCTAssertEqual(try total(128) / total(255), expectedRatio, accuracy: expectedRatio * 0.02)
    // exp(_EmissionGain * 5) = exp(0.4 * 5) = 7.39 multiplies the whole float4, alpha included, so it enters the
    // rgb * a product squared: the brightest pixel of a white texture is at most 7.39^2 * (56 * (0.5 * 0.5)^2)^2
    // (a row's middle; the wobble moves the middle by at most 0.1 of a row).
    XCTAssertEqual(try slot("Streamers").uniforms.emissionGain, 0.4, accuracy: 1e-6)
    let img = try render([try quad("Streamers")], time: 0.3, textureRoot: try uniformTexture("Streamers", (255, 255, 255, 255)))
    let brightest = (0 ..< img.w * img.h).map { img.energy($0 % img.w, $0 / img.w) / 3 }.max() ?? 0
    let ceiling = powf(expf(0.4 * 5), 2) * powf(56 * powf(0.25, 2), 2)
    XCTAssertGreaterThan(brightest, 0.5 * ceiling)
    XCTAssertLessThanOrEqual(brightest, ceiling * 1.01)
  }

  func testStreamersFlowWithTimeAndFollowTheBeatWithMusic() throws {
    let s = [try quad("Streamers", halfX: 4.9, halfY: 4.9)]
    let a = try render(s, time: 0.2)
    let a2 = try render(s, time: 0.2)
    let b = try render(s, time: 1.7)
    XCTAssertEqual(difference(a, a2), 0, "the same frozen time renders the same image")
    XCTAssertGreaterThan(difference(a, b), 0.1 * a.totalEnergy, "the rows scroll with _Time.y")
    // AUDIO_REACTIVE: the scroll follows _BeatOutputAccum.x and the light pulses with _BeatOutput.x.
    let silent = try render(s, time: 4.0)
    let onBeat = try render(s, time: 4.0, audio: groove)
    let offBeat = try render(s, time: 4.25, audio: groove)
    XCTAssertGreaterThan(difference(silent, onBeat), 0.1 * silent.totalEnergy)
    XCTAssertGreaterThan(difference(onBeat, offBeat), 0.1 * onBeat.totalEnergy)
  }

  // MARK: Rainbow

  private static let rainbowRows: [SIMD3<Float>] = [SIMD3(1, 0, 0), SIMD3(0.7, 0.3, 0), SIMD3(0, 1, 0), SIMD3(0, 0.2, 1), SIMD3(0.4, 0, 1.2)]

  /// Upstream GetRainbowColor at the middle of band `band` (row_y = 0.5: the line is at full width): the colour of row
  /// (band + floor(frac(_Time.z * 0.2) * 5)) mod 5, pulsed by ((sin(row + _Time.z) + 1) / 2)^5, times exp(_EmissionGain * 3).
  private func expectedRainbow(band: Int, time: Float, gain: Float) -> SIMD3<Float> {
    let z = 2 * time   // _Time.z
    let offset = Int((z * 0.2 - floor(z * 0.2)) * 5)
    let row = (band + offset) % 5
    let pulse = (sin(Float(row) + z) + 1) / 2
    return Self.rainbowRows[row] * powf(pulse, 5) * expf(gain * 3)
  }

  func testRainbowDrawsFiveColouredPulsingRowsThatCycleWithTime() throws {
    let gain = try slot("Rainbow").uniforms.emissionGain
    XCTAssertEqual(gain, 0.65, accuracy: 1e-6)
    for time: Float in [0, 0.75, 1.25] {   // row offsets 0, 1, 2 (away from the floor() boundaries)
      let img = try render([try quad("Rainbow")], time: time, size: 200)
      for band in 0 ..< 5 {
        let got = img.light(img.w / 2, img.row(forV: (Float(band) + 0.5) / 5))
        let want = expectedRainbow(band: band, time: time, gain: gain)
        XCTAssertEqual(got.x, want.x, accuracy: 0.03 + 0.02 * want.x, "t=\(time) band \(band) red")
        XCTAssertEqual(got.y, want.y, accuracy: 0.03 + 0.02 * want.y, "t=\(time) band \(band) green")
        XCTAssertEqual(got.z, want.z, accuracy: 0.03 + 0.02 * want.z, "t=\(time) band \(band) blue")
      }
    }
  }

  func testRainbowLinesAreThinAndTintedByTheVertexColour() throws {
    // saturate(pow(row_y * (1 - row_y) * 5, 50)): full at the middle of a row, gone towards its edges.
    let img = try render([try quad("Rainbow", rgba: (255, 255, 255, 255))], time: 0, size: 200)
    let c = img.w / 2
    let band = 2   // green at t = 0, pulse ((sin 2 + 1) / 2)^5 = 0.62
    let mid = img.light(c, img.row(forV: (Float(band) + 0.5) / 5)).y
    let nearEdge = img.light(c, img.row(forV: (Float(band) + 0.12) / 5)).y
    XCTAssertGreaterThan(mid, 1)
    XCTAssertLessThan(nearEdge, 0.01 * mid)
    // The vertex colour multiplies the row colour (alpha is ignored): an orange stroke drops the blue.
    let orange = try render([try quad("Rainbow", rgba: (255, 128, 0, 40))], time: 0, size: 200)
    let blueRow = orange.light(c, orange.row(forV: (3 + 0.5) / 5))
    let whiteBlueRow = img.light(c, img.row(forV: (3 + 0.5) / 5))
    XCTAssertEqual(blueRow.z, 0, accuracy: 1e-4, "blue row (0, 0.2, 1) * orange (1, 0.5, 0) has no blue")
    XCTAssertEqual(blueRow.y, whiteBlueRow.y * 128 / 255, accuracy: 0.02 * whiteBlueRow.y + 0.01)
  }

  func testRainbowWithMusicShowsFftBarsDrivenByTheBeat() throws {
    let s = [try quad("Rainbow")]
    let silent = try render(s, time: 4.0, size: 200)
    let onBeat = try render(s, time: 4.0, audio: groove, size: 200)
    let offBeat = try render(s, time: 4.25, audio: groove, size: 200)
    XCTAssertGreaterThan(difference(silent, onBeat), 0.1 * silent.totalEnergy)
    XCTAssertGreaterThan(difference(onBeat, offBeat), 0.1 * onBeat.totalEnergy)
    // The bars (GetAudioReactiveColor): their width across the stroke is the FFT level of their band, so it
    // differs from band to band along the stroke, which the plain rows do not.
    func widths(_ img: Image) -> [Int] {
      (0 ..< 24).map { band in
        let col = img.col(forU: (Float(band) + 0.5) / 24, halfX: 4)
        return (0 ..< img.h).filter { img.isLit(col, $0, 0.05) }.count
      }
    }
    let w = widths(onBeat)
    XCTAssertGreaterThan(Set(w).count, 3, "bar widths vary band to band: \(w)")
  }

  // MARK: Comet

  /// A white main texture (r = g = b = 1 at every scroll) and a ramp that returns its own coordinate, so the output
  /// is the lookup value: ((1 - u)^2 + 0.125) * 3 + max((0.2 - u) * 5, 0), saturated. The ramp has 64 texels.
  func testCometMapsTheNoiseThroughTheGradientRamp() throws {
    let root = try textureRoot("Comet", main: { _, _ in (255, 255, 255, 255) },
                               mask: { x, _ in let v = UInt8((Float(x) / 63 * 255).rounded()); return (v, v, v, 255) })
    let img = try render([try quad("Comet", rgba: (255, 255, 255, 255))], time: 0.7, size: 200, textureRoot: root)
    func expected(_ u: Float) -> Float {
      let g = (powf(1 - u, 2) + 0.125) * 3 + max((0.2 - u) * 5, 0)
      let c = min(max(g, 0), 1)
      return min(max((c * 64 - 0.5) / 63, 0), 1)
    }
    for u: Float in [0.1, 0.3, 0.6, 0.8, 0.9, 0.95] {
      let col = img.col(forU: u, halfX: 4)
      let uu = ((Float(col) + 0.5) / Float(img.w) * 10 - 5 + 4) / 8
      let got = img.light(col, img.h / 2)
      XCTAssertEqual(got.x, expected(uu), accuracy: 0.03, "u = \(uu)")
      XCTAssertEqual(got.y, got.x, accuracy: 1e-3)
    }
    XCTAssertGreaterThan(expected(0.3), 0.95, "the head end is the top of the ramp")
    XCTAssertLessThan(expected(0.95), 0.4, "the tail end is low on the ramp")
  }

  func testCometScrollsItsNoiseWithTimeAndWithTheBeat() throws {
    let s = [try quad("Comet", rgba: (80, 180, 255, 255))]
    let a = try render(s, time: 0.2)
    let a2 = try render(s, time: 0.2)
    let b = try render(s, time: 0.9)
    XCTAssertEqual(difference(a, a2), 0)
    XCTAssertGreaterThan(difference(a, b), 0.03 * a.totalEnergy, "three channels scroll at different rates with _Time.y * -_Speed")
    // AUDIO_REACTIVE: time = (_Time.x * 2 + _BeatOutputAccum.w) * -_Speed.
    let silent = try render(s, time: 4.0)
    let music = try render(s, time: 4.0, audio: groove)
    let later = try render(s, time: 4.5, audio: groove)
    XCTAssertGreaterThan(difference(silent, music), 0.03 * silent.totalEnergy)
    XCTAssertGreaterThan(difference(music, later), 0.03 * music.totalEnergy)
  }

  func testCometHeadBulgesWithTheOffBeatDetectorOnlyWithMusic() throws {
    // displacement = _BeatOutput.y * normal * saturate((1 - smoothstep(0, 0.3, u)) * radius): about 0.8 dm at the head
    // (u = 0) at t = 0.25 (the off-beat detector peaks half a beat after the kick), nothing beyond u = 0.3.
    let root = try textureRoot("Comet", main: { _, _ in (255, 255, 255, 255) }, mask: { _, _ in (255, 255, 255, 255) })
    let bulging = try quad("Comet", halfX: 4, halfY: 3, radius: 1, normal: SIMD3(0, 1, 0))
    let plain = try render([bulging], time: 0.25, size: 200, textureRoot: root)
    let music = try render([bulging], time: 0.25, audio: groove, size: 200, textureRoot: root)
    func topRow(_ img: Image, col: Int) -> Int? { (0 ..< img.h).first { img.isLit(col, $0, 0.5) } }
    let headCol = plain.col(forX: -3.95), tailCol = plain.col(forX: 3.8)
    let beat = feed.frame(at: 0.25).beatOutput.y
    XCTAssertGreaterThan(beat, 0.7)
    let rise = Float(try XCTUnwrap(topRow(plain, col: headCol)) - (try XCTUnwrap(topRow(music, col: headCol))))
    XCTAssertEqual(rise, beat * 20 * 0.99, accuracy: 3, "the head rises by about _BeatOutput.y = \(beat) dm (20 px per dm)")
    XCTAssertEqual(topRow(plain, col: tailCol), topRow(music, col: tailCol), "the tail does not move")
  }

  // MARK: Plasma

  /// Upstream Plasma maths with a = 1 (full pressure): where line `k` crosses column `u` (u as stored; the material
  /// tiles u by 0.5), solved from `vs = v + 0.4 * a * (1, -1, 1) * |frac(M * A * u - bRate * t) - 0.5| = LINE_POS`.
  private func plasmaLine(_ k: Int, u: Float, t: Float, shift: Float = 0) -> Float {
    let A: [Float] = [0.55, 0.3, 0.7], aRate: [Float] = [1.2, 1.0, 1.33], M: [Float] = [1.0, 2.2, 1.5]
    let bRate = (0 ..< 3).map { [Float(1.5), 3.0, 2.25][$0] + M[$0] * aRate[$0] }
    let x = u * 0.5
    let tmp = M[k] * A[k] * x - bRate[k] * t
    let tri = abs(tmp - floor(tmp) - 0.5)
    return 0.5 - shift - 0.4 * [Float(1), -1, 1][k] * tri
  }

  /// A transparent black texture: the colour is the three procedural lines alone.
  private func plasmaScene(time: Float, audio: AudioReactivity = .off) throws -> Image {
    let black = try uniformTexture("Plasma", (0, 0, 0, 0))
    return try render([try quad("Plasma", halfX: 4.9, halfY: 5)], time: time, audio: audio, size: 256, textureRoot: black)
  }

  /// Columns whose three lines are well separated and inside the quad: (col, u, v of the three lines).
  private func plasmaColumns(_ img: Image, time: Float, shift: (Float) -> Float = { _ in 0 }) -> [(Int, Float, [Float])] {
    (0 ..< img.w).compactMap { col in
      let x = -5 + 10 * (Float(col) + 0.5) / Float(img.w)
      let u = (x + 4.9) / 9.8
      guard u > 0.02, u < 0.98 else { return nil }
      let vs = (0 ..< 3).map { plasmaLine($0, u: u, t: time, shift: shift(u)) }.sorted()
      guard vs[0] > 0.2, vs[2] < 0.8, vs[1] - vs[0] > 0.1, vs[2] - vs[1] > 0.1 else { return nil }
      return (col, u, vs)
    }
  }

  func testPlasmaDrawsThreeWovenLinesAndTheyMoveWithTime() throws {
    for time: Float in [0.3, 1.1] {
      let img = try plasmaScene(time: time)
      let cols = plasmaColumns(img, time: time)
      XCTAssertGreaterThan(cols.count, 8, "t=\(time): enough columns to test")
      var checked = 0
      for (col, _, lines) in cols.striding(by: 3) {
        for v in lines {
          let on = img.energy(col, img.row(forV: v))
          let off = [-0.03, 0.03].map { img.energy(col, img.row(forV: v + Float($0))) }.max() ?? 0
          XCTAssertGreaterThan(on, 0.3, "t=\(time) col \(col): a line at v=\(v)")
          XCTAssertLessThan(off, 0.05 * on, "t=\(time) col \(col): dark beside the line at v=\(v)")
          checked += 1
        }
      }
      XCTAssertGreaterThan(checked, 9)
    }
    // The pattern at two times differs: the lines have crawled.
    XCTAssertGreaterThan(difference(try plasmaScene(time: 0.3), try plasmaScene(time: 1.1)), 5)
  }

  func testPlasmaWithMusicBendsTheLinesWithTheWaveform() throws {
    // texcoord.y += (waveform.r - 0.5) * sin(pi * 0.2 * x) * 0.5, x the (tiled) u: the lines move by that, the
    // expected positions come from the groove's own waveform at the frozen time.
    func shift(_ u: Float, _ time: Float) -> Float {
      let wave = feed.frame(at: Double(time)).waveform
      let n = AudioFrame.waveformWidth
      let wc = u * 0.5 * 0.2
      let f = wc * Float(n) - 0.5
      let i = Int(floor(f)), t = f - floor(f)
      let a = wave[(i + n) % n].x, b = wave[(i + 1) % n].x
      return (a + (b - a) * t - 0.5) * sin(Float.pi * wc) * 0.5
    }
    // Pick a time whose columns have well separated lines that the waveform visibly moves (> 0.03 of the height).
    var tested = false
    for time: Float in [1.3, 1.9, 2.3, 3.1, 3.7, 4.3, 5.1] where !tested {
      let blank = try plasmaScene(time: time)
      let img = try plasmaScene(time: time, audio: groove)
      let cols = plasmaColumns(img, time: time, shift: { shift($0, time) }).filter { abs(shift($0.1, time)) > 0.03 }
      guard cols.count >= 4 else { continue }
      tested = true
      for (col, _, lines) in cols {
        for v in lines {
          XCTAssertGreaterThan(img.energy(col, img.row(forV: v)), 0.3, "t=\(time) col \(col): the line follows the waveform (v=\(v))")
        }
      }
      XCTAssertGreaterThan(difference(img, blank), 5)
    }
    XCTAssertTrue(tested, "a time with bent, separated lines")
  }

  func testPlasmaDimsAndBrightensLowPressureStrokes() throws {
    // tex *= 0.8 * (1 + 30 * (1 - a)^5): a pressure of 0.5 is 1.92x as bright before the colour * alpha product.
    let black = try uniformTexture("Plasma", (0, 0, 0, 0))
    func peak(_ alpha: UInt8) throws -> Float {
      let img = try render([try quad("Plasma", rgba: (255, 255, 255, alpha), halfX: 4.9)], time: 0.3, size: 256, textureRoot: black)
      return (0 ..< img.w * img.h).map { img.energy($0 % img.w, $0 / img.w) }.max() ?? 0
    }
    let full = try peak(255), half = try peak(128)
    XCTAssertGreaterThan(full, 0.5)
    XCTAssertGreaterThan(half, 2 * full, "pow(1 - a, 5) lifts the low-pressure line: \(half) vs \(full)")
  }

  // MARK: Electricity

  /// A ribbon along x made of `segments` quads: u 0...1 along it, v 0 / 1 across, uv1 = offset from the midline.
  private func ribbon(_ name: String, halfWidth: Float, segments: Int = 60, halfLength: Float = 4.5) throws -> PackedStroke {
    var verts: [V] = []
    var indices: [UInt32] = []
    for i in 0 ... segments {
      let u = Float(i) / Float(segments)
      let x = -halfLength + 2 * halfLength * u
      for side in [Float(-1), 1] {
        var v = V(p: SIMD3(x, 15 + side * halfWidth, 5), uv: SIMD3(u, side < 0 ? 0 : 1, 0))
        v.uv1 = SIMD4(0, side * halfWidth, 0, 0)
        verts.append(v)
      }
      if i > 0 {
        let a = UInt32(2 * (i - 1))
        indices += [a, a + 2, a + 3, a, a + 3, a + 1]
      }
    }
    return pack(verts, family: .strokeOffset, indices: indices, brush: try brush(name), blend: .additive)
  }

  /// Per-column mean row of the lit pixels (nil where the column is dark) and the number of lit pixels.
  private func profile(_ img: Image) -> [(centre: Float, count: Int)?] {
    (0 ..< img.w).map { col in
      let rows = (0 ..< img.h).filter { img.isLit(col, $0, 0.5) }
      return rows.isEmpty ? nil : (Float(rows.reduce(0, +)) / Float(rows.count), rows.count)
    }
  }

  /// The ribbons of these tests are 0.05 dm half-width: the shader normalises the noise by `length(offset) / 0.02`, so a
  /// brush this thin (about 2.5x Electricity's typical width) wanders a few tenths of a decimetre.
  private func wire(halfWidth: Float = 0.05, segments: Int = 90) throws -> [PackedStroke] {
    [try ribbon("Electricity", halfWidth: halfWidth, segments: segments)]
  }

  func testElectricityRibbonWandersOnCurlNoiseAndMovesWithTime() throws {
    let strip = try wire()
    let a = try render(strip, time: 0.2, size: 512)
    let a2 = try render(strip, time: 0.2, size: 512)
    let b = try render(strip, time: 1.4, size: 512)
    XCTAssertEqual(difference(a, a2), 0)
    let pa = profile(a), pb = profile(b)
    let both = zip(pa, pb).compactMap { x, y -> Float? in
      guard let x, let y else { return nil }
      return abs(x.centre - y.centre)
    }
    XCTAssertGreaterThan(both.count, 300)
    XCTAssertGreaterThan(both.reduce(0, +) / Float(both.count), 2, "the noise advances with _Time.w: the line is elsewhere")
    // A plain band would be dead straight at the strip's row; the noise bends it.
    let centres = pa.compactMap { $0?.centre }
    let mean = centres.reduce(0, +) / Float(centres.count)
    let spread = sqrtf(centres.reduce(0) { $0 + ($1 - mean) * ($1 - mean) } / Float(centres.count))
    XCTAssertGreaterThan(spread, 2.5, "the ribbon is displaced by curl noise (std \(spread) px)")
  }

  func testElectricityPinchesBothEndsOfTheRibbon() throws {
    // envelopePow = 1 - (1 - sin(pi u))^10 scales both the width and the displacement: the ribbon is a point at each end
    // (the two vertices of the first and last pair meet at the midline) and fills out towards the middle.
    for time: Float in [0.2, 1.4, 2.6] {
      let p = profile(try render(try wire(segments: 120), time: time, size: 512))
      let lit = p.indices.filter { p[$0] != nil }
      let first = try XCTUnwrap(lit.first), last = try XCTUnwrap(lit.last)
      func mean(_ r: ClosedRange<Int>) -> Float { Float(r.compactMap { p[$0]?.count }.reduce(0, +)) / Float(r.count) }
      let ends = (mean(first ... first + 5) + mean(last - 5 ... last)) / 2
      let middle = mean(240 ... 270)
      XCTAssertLessThan(ends, 0.6 * middle, "t=\(time): \(ends) lit pixels per column at the ends, \(middle) in the middle")
    }
  }

  func testElectricityCoreIsThreeTimesBrighterBeforeTheSquareAndBloomed() throws {
    // Fragment alone (a stroke without offsets does not move): colour * (3 in |v - 0.5| < 0.1, else 1)^2 times the
    // bloomColor boost 2 * exp(_EmissionGain * 10) = 14.78, summed over the three passes.
    let img = try render([try quad("Electricity", halfX: 4.9, halfY: 4.9)], time: 0.5, size: 200)
    let col = img.w / 2
    let core = img.light(col, img.row(forY: 15)).x
    let edge = img.light(col, img.row(forY: 18)).x
    let boost = 2 * expf(0.2 * 10)
    XCTAssertEqual(edge, 3 * boost, accuracy: 3 * boost * 0.03, "three passes of colour * 1 * boost")
    XCTAssertEqual(core, 3 * boost * 9, accuracy: 3 * boost * 9 * 0.03, "the core is (3)^2 brighter")
    XCTAssertGreaterThan(core, 1, "HDR: above 1 for the composite to bloom")
  }

  func testElectricityWithMusicGrowsWithTheKickAndBrightensWithTheBassSwell() throws {
    // colour = c * 0.5 + c * _BeatOutput.z * 0.5 before bloomColor (pow 2.2), and the displacement is scaled by
    // _BeatOutput.x + 0.5.
    func edge(_ time: Float, _ audio: AudioReactivity) throws -> Float {
      let img = try render([try quad("Electricity", halfX: 4.9, halfY: 4.9)], time: time, audio: audio, size: 200)
      return img.light(img.w / 2, img.row(forY: 18)).x
    }
    let boost = 2 * expf(0.2 * 10)
    XCTAssertEqual(try edge(0.5, .off), 3 * boost, accuracy: 3 * boost * 0.03)
    for time: Float in [0.0, 0.5, 0.75] {
      let z = feed.frame(at: Double(time)).beatOutput.z
      let want = 3 * boost * powf(0.5 + 0.5 * z, 2.2)
      XCTAssertEqual(try edge(time, groove), want, accuracy: want * 0.04 + 0.05, "t=\(time) _BeatOutput.z=\(z)")
    }
    let strip = try wire()
    let silent = profile(try render(strip, time: 0.0, size: 512))
    let kick = profile(try render(strip, time: 0.0, audio: groove, size: 512))
    let moved = zip(silent, kick).compactMap { s, k -> Float? in s.flatMap { s in k.map { abs(s.centre - $0.centre) } } }
    XCTAssertGreaterThan(moved.reduce(0, +) / Float(max(moved.count, 1)), 2, "the kick scales the displacement and the waveform bends it")
  }

  // MARK: HyperGrid

  /// The lit bounding box of a quad in pixels (min col, max col, min row, max row).
  private func bounds(_ img: Image, _ threshold: Float = 0.3) -> (Int, Int, Int, Int)? {
    var b = (Int.max, Int.min, Int.max, Int.min)
    for r in 0 ..< img.h {
      for c in 0 ..< img.w where img.isLit(c, r, threshold) {
        b = (min(b.0, c), max(b.1, c), min(b.2, r), max(b.3, r))
      }
    }
    return b.0 == Int.max ? nil : b
  }

  func testHyperGridColourIsTwiceTheVertexColourPlusTheKick() throws {
    // c = 2 * v.color + v.color.yzxw * _BeatOutput.x; the fragment returns c.rgb * c.a * tint * texture.
    let white = try uniformTexture("HyperGrid", (255, 255, 255, 255))
    let red = try quad("HyperGrid", family: .lifetimeQuad, rgba: (255, 0, 0, 255), halfX: 1, halfY: 1, birth: -10)
    let still = try render([red], time: 4.0, size: 64, textureRoot: white).light(32, 32)
    XCTAssertEqual(still.x, 4, accuracy: 0.05, "rgb 2 * alpha 2")
    XCTAssertEqual(still.y, 0, accuracy: 0.01)
    let kick = feed.frame(at: 4.0).beatOutput.x
    XCTAssertGreaterThan(kick, 0.95)
    // The accumulators are pinned to 0: HyperGrid rains its quads down with `_BeatOutputAccum` (the groove's grows
    // about a unit per second), which would move this 2 dm quad out of the frame at t = 4.
    let pinned = AudioReactivity.custom(FixedAudioFeed(.flat(beat: SIMD4(kick, 0, 0, 0))))
    let pulsed = try render([red], time: 4.0, audio: pinned, size: 64, textureRoot: white).light(32, 32)
    // red = (1, 0, 0, 1): yzxw = (0, 0, 1, 1): rgb = (2, 0, kick), alpha = 2 + kick.
    XCTAssertEqual(pulsed.x, 2 * (2 + kick), accuracy: 0.1)
    XCTAssertEqual(pulsed.z, kick * (2 + kick), accuracy: 0.1, "the kick adds the rotated colour (blue)")
  }

  /// Upstream: q = 0.5 / size + 5 * saturate(1 - 10 * saturate(lifetime)); p = ceil(p * q) / q.
  private func snapped(_ p: Float, size: Float, lifetime: Float) -> Float {
    let q = 0.5 / size + 5 * min(max(1 - 10 * min(max(lifetime, 0), 1), 0), 1)
    return ceil(p * q) / q
  }

  func testHyperGridSnapsFreshQuadsToAFineGridAndSettledOnesToACoarseGrid() throws {
    let white = try uniformTexture("HyperGrid", (255, 255, 255, 255))
    // A quad centred at x = 0.37, y = 15.2 with half-size 1.3 (corner distance 1.84).
    let half: Float = 1.3, size = half * Float(2).squareRoot()
    let centre = SIMD2<Float>(0.37, 15.2)
    func edges(lifetime: Float) throws -> (Int, Int, Int, Int) {
      let q = try quad("HyperGrid", family: .lifetimeQuad, halfX: half, halfY: half, centre: centre, birth: 4.0 - lifetime)
      return try XCTUnwrap(bounds(try render([q], time: 4.0, size: 256, textureRoot: white)))
    }
    func expectedEdges(lifetime: Float) -> (Int, Int, Int, Int) {
      // The shader snaps x, y and z alike, so a coarse grid also moves the quad away from the camera (z = 5 -> 7.35).
      func snap(_ p: Float) -> Float { snapped(p, size: size, lifetime: lifetime) }
      let z = snap(5)
      func col(_ x: Float) -> Int { Int((snap(x) * 5 / z + 5) / 10 * 256) }
      func row(_ y: Float) -> Int { Int((20 - (15 + (snap(y) - 15) * 5 / z)) / 10 * 256) }
      return (col(centre.x - half), col(centre.x + half), row(centre.y + half), row(centre.y - half))
    }
    let fresh = try edges(lifetime: 0), settled = try edges(lifetime: 5)
    let wantFresh = expectedEdges(lifetime: 0), wantSettled = expectedEdges(lifetime: 5)
    for (got, want, label) in [(fresh, wantFresh, "fresh"), (settled, wantSettled, "settled")] {
      XCTAssertEqual(got.0, want.0, accuracy: 3, "\(label) left")
      XCTAssertEqual(got.1, want.1, accuracy: 3, "\(label) right")
      XCTAssertEqual(got.2, want.2, accuracy: 3, "\(label) top")
      XCTAssertEqual(got.3, want.3, accuracy: 3, "\(label) bottom")
    }
    // The coarse grid really moves the quad (by more than the fine grid's 0.2 dm).
    let move = abs(settled.0 - fresh.0) + abs(settled.1 - fresh.1) + abs(settled.2 - fresh.2) + abs(settled.3 - fresh.3)
    XCTAssertGreaterThan(move, 12, "fresh \(fresh), settled \(settled)")
  }

  func testHyperGridWithMusicDropsTheQuadsWithTheAccumulatedBeat() throws {
    // p.y -= release * fmod(_BeatOutputAccum.x - birth, 5): at t = 4 the accumulator is about 1.4 dm.
    let white = try uniformTexture("HyperGrid", (255, 255, 255, 255))
    let s = [try quad("HyperGrid", family: .lifetimeQuad, halfX: 0.6, halfY: 0.6, centre: SIMD2(0, 15), birth: -10)]
    func bottom(_ audio: AudioReactivity) throws -> Int {
      try XCTUnwrap(bounds(try render(s, time: 4.0, audio: audio, size: 256, textureRoot: white))).3
    }
    let drop = Float(try bottom(groove) - (try bottom(.off)))
    let accum = feed.frame(at: 4.0).beatOutputAccum.x
    XCTAssertGreaterThan(accum, 1)
    // The coarse grid (cells of 2 * size = 1.7 dm) quantises the result; the drop is still about the accumulator (25.6 px / dm).
    XCTAssertGreaterThan(drop, 0.3 * accum * 25.6, "dropped \(drop) px, accum \(accum)")
  }

  // MARK: DanceFloor

  func testDanceFloorBrightnessIsTheCubeOfAOneSecondSawtooth() throws {
    // v.color.rgb *= saw^3, c = 2 * v.color + v.color.yzxw * _BeatOutput.x, rgb * alpha out; opaque. With white:
    // rgb = 2 saw^3 and alpha = 2: 4 saw^3.
    let white = try uniformTexture("DanceFloor", (255, 255, 255, 255))
    let s = [try quad("DanceFloor", family: .lifetimeQuad, blend: .opaque, halfX: 1, halfY: 1, birth: 0)]
    for time: Float in [0.25, 0.5, 0.75, 0.95, 1.25] {
      let saw = time - floor(time)
      let got = try render(s, time: time, size: 64, textureRoot: white).at(32, 32)
      XCTAssertEqual(got.x, 4 * powf(saw, 3), accuracy: 0.03 + 0.02 * 4 * powf(saw, 3), "t=\(time)")
      XCTAssertEqual(got.x, got.y, accuracy: 1e-3)
    }
    XCTAssertEqual(try slot("DanceFloor").blend, .opaque)
  }

  func testDanceFloorWithMusicRunsOnTheBeatAccumulator() throws {
    // lifetime = birth * 10 + _BeatOutputAccum.x; the beat adds yzxw * _BeatOutput.x: rgb = saw^3 (2 + k), a = 2 + k.
    let white = try uniformTexture("DanceFloor", (255, 255, 255, 255))
    let birth: Float = 0.2
    let s = [try quad("DanceFloor", family: .lifetimeQuad, blend: .opaque, halfX: 1, halfY: 1, birth: birth)]
    var seen = Set<Int>()
    for time: Float in [0.6, 1.3, 2.1, 4.0] {
      let f = feed.frame(at: Double(time))
      let life = birth * 10 + f.beatOutputAccum.x
      let saw = life - floor(life)
      let k = f.beatOutput.x
      let want = powf(saw, 3) * (2 + k) * (2 + k)
      let got = try render(s, time: time, audio: groove, size: 64, textureRoot: white).at(32, 32).x
      XCTAssertEqual(got, want, accuracy: 0.04 + 0.03 * want, "t=\(time) saw=\(saw) kick=\(k)")
      seen.insert(Int(want * 10))
    }
    XCTAssertGreaterThan(seen.count, 2, "the tile flashes at different levels over the groove")
  }

  func testDanceFloorSnapsToAFixedGridAndRisesAlongItsNormal() throws {
    let white = try uniformTexture("DanceFloor", (255, 255, 255, 255))
    // Corner x = +-2.013: quantised in TB room space on 0.2 dm cells (ceil): right edge 2.2, left edge -2.0.
    // The normal (a deliberately long (10, 0, 0)) adds saw^3 * 0.1 * 10 along x.
    func extent(_ time: Float, normal: SIMD3<Float>) throws -> (Int, Int) {
      let q = try quad("DanceFloor", family: .lifetimeQuad, blend: .opaque, halfX: 2.013, halfY: 2, birth: 0, normal: normal)
      let img = try render([q], time: time, size: 256, textureRoot: white)
      // Opaque black tiles are not "lit": look for pixels that differ from the background.
      let xs = (0 ..< img.w).filter { c in (0 ..< img.h).contains { abs(img.energy(c, $0)) > 0.05 } }
      return (try XCTUnwrap(xs.first), try XCTUnwrap(xs.last))
    }
    let flat = try extent(0.5, normal: SIMD3(0, 0, -1))
    func col(_ x: Float) -> Float { (x + 5) / 10 * 256 }
    XCTAssertEqual(Float(flat.0), col(-2.0), accuracy: 2, "left edge snapped to -2.0")
    XCTAssertEqual(Float(flat.1), col(2.2), accuracy: 2, "right edge snapped up to 2.2")
    let saw3 = powf(0.75, 3)
    let risen = try extent(0.75, normal: SIMD3(10, 0, 0))
    XCTAssertEqual(Float(risen.0), col(-2.0 + saw3), accuracy: 2.5, "the whole quad moves by saw^3 * 0.1 * |normal|")
    XCTAssertEqual(Float(risen.1), col(2.2 + saw3), accuracy: 2.5)
  }

  // MARK: Wireframe

  func testWireframeOutlinesTheQuadAndDoublesTheCorners() throws {
    // w = (|u - .5| > .45) + (|v - .5| > .45), colour * w (not multiplied by alpha: Blend One One).
    let img = try render([try quad("Wireframe", rgba: (60, 255, 128, 90))], time: 0.5, size: 200)
    let c = img.w / 2, r = img.h / 2
    XCTAssertFalse(img.isLit(c, r), "the interior is empty")
    let top = img.row(forV: 0.97), side = img.col(forU: 0.03, halfX: 4)
    XCTAssertEqual(img.light(c, top).y, 1, accuracy: 0.01, "green 255 * w 1 (alpha 90 does not dim it)")
    XCTAssertEqual(img.light(side, r).y, 1, accuracy: 0.01)
    XCTAssertEqual(img.light(side, top).y, 2, accuracy: 0.02, "both conditions in the corner: w = 2")
    let sideWidth = (0 ..< img.w).filter { img.isLit($0, r) }.count
    XCTAssertEqual(Float(sideWidth), 2 * 0.05 * 8 / 10 * 200, accuracy: 6, "5% of the width on each side")
  }

  func testWireframeWithMusicRidesTheWaveformAlongItsSides() throws {
    // |u + waveform(v) * sin(pi v) - 0.5| > 0.5: only the sides remain and they wobble; no top / bottom outline.
    let time: Float = 1.3
    let s = [try quad("Wireframe", halfX: 4.9, halfY: 4.9)]
    let plain = try render(s, time: time, size: 200)
    let music = try render(s, time: time, audio: groove, size: 200)
    let top = plain.row(forY: 19.7)
    XCTAssertTrue(plain.isLit(plain.w / 2, top), "the plain look outlines the top edge")
    XCTAssertFalse(music.isLit(music.w / 2, top), "the music look does not")
    XCTAssertFalse(music.isLit(music.w / 2, music.h / 2))
    // The right side line is bent by the waveform (the plain look keeps it at one column).
    func sideColumns(_ img: Image) -> Set<Int> {
      Set(stride(from: 20, to: 180, by: 8).compactMap { r in (img.w / 2 ..< img.w).first { img.isLit($0, r) } })
    }
    XCTAssertEqual(sideColumns(plain).count, 1, "straight without music")
    XCTAssertGreaterThan(sideColumns(music).count, 2, "wobbling with the waveform")
  }
}

private extension Array {
  func striding(by step: Int) -> [Element] { stride(from: 0, to: count, by: step).map { self[$0] } }
}
