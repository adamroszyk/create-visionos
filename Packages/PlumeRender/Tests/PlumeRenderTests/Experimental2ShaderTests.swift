// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// The second half of the experimental brushes (Assets/Resources/X): Race, Rain, RisingBubbles, Slice, Space,
// Sparks, TaperedHueShift, Wind, BubbleWand, and the shader-less TubeUnlit. Every test draws through the real
// RenderEngine (family -> pipeline, material parameters, textures) and reads the HDR scene target. Without
// the catalog entries these brushes fall back to a flat vertex-colour draw, so each test would fail.
//
// None of these upstream shaders has an AUDIO_REACTIVE branch (only the multi_compile pragma), so the audio
// test below pins down that `.synthetic` changes nothing.

import Metal
import simd
import XCTest
import BrushKit
import PlumeShaderTypes
import StrokeKit
@testable import PlumeRender

private typealias T = RenderTestSupport

/// Quad builder and image statistics shared by the tests of this file.
private enum X2 {
  static let size = 128

  /// A camera-facing quad in canvas space (decimetres) with explicit uv0 (including z), normal and colour.
  /// At z = 5 the view sees +-5 dm, so the default half-size of 4 leaves a 1 dm margin: v = 0 is at row
  /// 128 * 0.9 / 2 ... (`rowOf`).
  static func quad(brush: UUID, blend: BlendPreset, rgba: (UInt8, UInt8, UInt8, UInt8) = (255, 255, 255, 255),
                   uvMin: SIMD2<Float> = SIMD2(0, 0), uvMax: SIMD2<Float> = SIMD2(1, 1), uvZ: Float = 0,
                   normal: SIMD3<Float> = SIMD3(0, 0, -1), z: Float = 5, half: Float = 4,
                   centerX: Float = 0, key: UInt64 = 0) -> PackedStroke {
    var bytes: [UInt8] = []
    for (u, v) in [(Float(0), Float(0)), (1, 0), (1, 1), (0, 1)] {
      var vert = PLStrokeVertex()
      vert.position = pl_packed_float3(x: centerX + (u * 2 - 1) * half, y: 15 + (v * 2 - 1) * half, z: z)
      vert.normal = pl_packed_float3(x: normal.x, y: normal.y, z: normal.z)
      vert.tangent = pl_packed_float4(x: 1, y: 0, z: 0, w: 1)
      vert.uv0 = pl_packed_float3(x: uvMin.x + (uvMax.x - uvMin.x) * u, y: uvMin.y + (uvMax.y - uvMin.y) * v, z: uvZ)
      vert.color = pl_uchar4(r: rgba.0, g: rgba.1, b: rgba.2, a: rgba.3)
      withUnsafeBytes(of: &vert) { bytes.append(contentsOf: $0) }
    }
    return PackedStroke(key: key, family: .stroke, blend: blend, brush: brush, cullBackfaces: false,
                        vertices: bytes, indices: [0, 1, 2, 0, 2, 3], vertexCount: 4,
                        boundsMin: SIMD3(centerX - half, 15 - half, z), boundsMax: SIMD3(centerX + half, 15 + half, z))
  }

  /// The empty scene: full immersion clears the HDR target to a dim blue-grey, not black.
  static let background: [SIMD4<Float>] = {
    guard let scene = try? T.render([]), let px = try? T.hdrPixels(scene).pixels else { return [] }
    return px
  }()

  /// HDR scene colour at a frozen clock, with the empty-scene background removed (additive and blended draws
  /// add to it; pass `subtractBackground: false` for opaque draws, which replace it).
  static func pixels(_ strokes: [PackedStroke], catalog: BrushCatalog, textureRoot: URL? = T.brushTextures,
                     time: Float = 0, audio: AudioReactivity = .off, subtractBackground: Bool = true,
                     configure: ((inout RenderSettings) -> Void)? = nil) throws -> [SIMD4<Float>] {
    let scene = try T.render(strokes, textureRoot: textureRoot, catalog: catalog) {
      $0.timeOverride = time
      $0.audio = audio
      configure?(&$0)
    }
    let px = try T.hdrPixels(scene).pixels
    guard subtractBackground, background.count == px.count else { return px }
    return zip(px, background).map { SIMD4($0.x - $1.x, $0.y - $1.y, $0.z - $1.z, $0.w) }
  }

  /// The brightest pixel (by rgb sum).
  static func peak(_ px: [SIMD4<Float>]) -> SIMD4<Float> { px.max { brightness($0) < brightness($1) }! }

  static func at(_ px: [SIMD4<Float>], _ x: Int, _ y: Int) -> SIMD4<Float> { px[y * size + x] }
  static func centre(_ px: [SIMD4<Float>]) -> SIMD4<Float> { at(px, size / 2, size / 2) }

  static func brightness(_ p: SIMD4<Float>) -> Float { p.x + p.y + p.z }
  static func litCount(_ px: [SIMD4<Float>], _ threshold: Float = 0.02) -> Int { px.filter { brightness($0) > threshold }.count }

  /// Sum of absolute rgb differences.
  static func difference(_ a: [SIMD4<Float>], _ b: [SIMD4<Float>]) -> Float {
    zip(a, b).reduce(0) { $0 + abs($1.0.x - $1.1.x) + abs($1.0.y - $1.1.y) + abs($1.0.z - $1.1.z) }
  }

  /// Brightness-weighted centroid (x right, y down in pixels) of the pixels in `columns`.
  static func centroid(_ px: [SIMD4<Float>], columns: Range<Int> = 0 ..< size, rows: Range<Int> = 0 ..< size) -> SIMD2<Float>? {
    var sum = SIMD2<Float>(0, 0), weight: Float = 0
    for y in rows {
      for x in columns {
        let w = brightness(at(px, x, y))
        if w > 0.05 { sum += SIMD2(Float(x), Float(y)) * w; weight += w }
      }
    }
    return weight > 0 ? sum / weight : nil
  }

  /// A texture root with the brush's MainTex replaced by `pixel(x, y)` (64 x 64).
  static func textureRoot(_ brush: String, catalog: BrushCatalog,
                          _ pixel: (Int, Int) -> (UInt8, UInt8, UInt8, UInt8)) throws -> URL {
    try T.textureRoot(forBrush: brush, catalog: catalog, pixel)
  }

  static func solid(_ rgba: (UInt8, UInt8, UInt8, UInt8)) -> (Int, Int) -> (UInt8, UInt8, UInt8, UInt8) { { _, _ in rgba } }
}

// MARK: - Catalog and material table

final class Experimental2CatalogTests: XCTestCase {
  private var catalog: BrushCatalog!
  private var table: BrushMaterialTable!

  override func setUpWithError() throws {
    catalog = try T.catalog()
    table = BrushMaterialTable(catalog: catalog)
  }

  private func slot(_ name: String) throws -> MaterialSlot {
    let d = try XCTUnwrap(catalog.descriptor(named: name), name)
    return try XCTUnwrap(table.slot(for: d.guid), "\(name) has no slot")
  }

  func testEveryShaderHasItsOwnProgramAndBlend() throws {
    let expected: [(brush: String, vs: String, fs: String, blend: BlendPreset)] = [
      ("Race", "vs_brush_ex", "fs_race", .additive),
      ("Rain", "vs_rain", "fs_rain", .additive),
      ("Rising Bubbles", "vs_risingbubbles", "fs_risingbubbles", .additive),
      ("Slice", "vs_brush_ex", "fs_slice", .alphaBlend),
      ("Space", "vs_brush_ex", "fs_space", .additive),
      ("Sparks", "vs_sparks", "fs_sparks", .additive),
      ("TaperedHueShift", "vs_brush_ex", "fs_taperedhueshift", .cutout),
      ("Wind", "vs_brush_ex", "fs_wind", .additive),
      ("BubbleWand", "vs_bubblewand", "fs_bubblewand", .additive),
    ]
    for e in expected {
      let s = try slot(e.brush)
      XCTAssertFalse(s.isPlaceholder, e.brush)
      XCTAssertFalse(s.isFallback, e.brush)
      XCTAssertEqual(s.passes, [ProgramPass(vertex: e.vs, fragment: e.fs)], e.brush)
      XCTAssertEqual(s.blend, e.blend, e.brush)
    }
  }

  func testRealMaterialConstantsReachTheShaders() throws {
    func floats(_ s: MaterialSlot) -> [Float] { withUnsafeBytes(of: s.uniforms.fparams) { Array($0.bindMemory(to: Float.self)) } }
    // Rain: NumSides 6 and Speed 4 are set by the material (the shader defaults are 5 and 1).
    XCTAssertEqual(Array(floats(try slot("Rain")).prefix(2)), [6, 4])
    // Sparks: DisplacementAmount, DisplacementExponent, StretchDistortionExponent, NumSides, Speed.
    XCTAssertEqual(Array(floats(try slot("Sparks")).prefix(5)), [1.45, 2.84, 1.73, 4, 11.78])
    // Wind: Speed 1.
    XCTAssertEqual(floats(try slot("Wind"))[0], 1)
    // BubbleWand: ScrollRate, ScrollJitterIntensity, ScrollJitterFrequency.
    XCTAssertEqual(Array(floats(try slot("BubbleWand")).prefix(3)), [-0.54, 3, 1])
    // Rising Bubbles reads the named fields.
    let rb = try slot("Rising Bubbles").uniforms
    XCTAssertEqual(rb.scrollRate, 0.1, accuracy: 1e-6)
    XCTAssertEqual(rb.spreadRate, 1.25, accuracy: 1e-6)
    XCTAssertEqual(rb.scrollDistance.y, 5, accuracy: 1e-6)
  }

  func testTextureSlotsOfTheBrushesAreBound() throws {
    for name in ["Rain", "Sparks", "Wind", "BubbleWand", "TaperedHueShift", "Rising Bubbles"] {
      XCTAssertNotNil(try slot(name).mainTexturePath, "\(name) samples its MainTex")
    }
    for name in ["Race", "Space", "Slice"] { XCTAssertNil(try slot(name).mainTexturePath, "\(name) has no texture") }
  }

  func testTubeUnlitHasAnUnlitVertexColourEntry() throws {
    // The brush has no material upstream (shader nil), so the catalog keys it under "".
    let entry = try XCTUnwrap(ShaderCatalog.entries[""], "the nil-shader entry")
    XCTAssertFalse(entry.placeholder)
    XCTAssertEqual(entry.blend, .opaque)
    XCTAssertEqual(entry.flags & UInt32(PLMatLit.rawValue), 0, "unlit")
    XCTAssertNotEqual(entry.flags & UInt32(PLMatOpaqueAlpha.rawValue), 0)
    let d = try XCTUnwrap(catalog.descriptor(named: "TubeUnlit"))
    XCTAssertNil(d.material.shader)
    let s = BrushMaterialTable.makeSlot(id: MaterialSlotID(9), descriptor: d, entry: entry)
    XCTAssertFalse(s.isLit)
    XCTAssertFalse(s.isPlaceholder)
    XCTAssertFalse(s.samplesMainTexture)
  }

  /// `ShaderCatalog.entry(forShader:)` resolves a nil shader to the "" entry: TubeUnlit draws unlit.
  func testTubeUnlitDrawsUnlitWhenTheCatalogResolvesNil() throws {
    XCTAssertNotNil(ShaderCatalog.entry(forShader: nil))
    let s = try slot("TubeUnlit")
    XCTAssertFalse(s.isLit)
    XCTAssertFalse(s.isFallback)
    let id = try T.guid("TubeUnlit", catalog)
    let c = X2.centre(try X2.pixels([X2.quad(brush: id, blend: .opaque, rgba: (200, 100, 50, 255))], catalog: catalog,
                                    subtractBackground: false))   // an opaque draw replaces the background
    XCTAssertEqual(c.x, 200.0 / 255, accuracy: 0.01)
    XCTAssertEqual(c.y, 100.0 / 255, accuracy: 0.01)
  }

  func testNoShaderHasAnAudioBranchSoAudioChangesNothing() throws {
    // Upstream has only the `multi_compile AUDIO_REACTIVE` pragma in these files, no `#ifdef AUDIO_REACTIVE`.
    for (name, blend) in [("Race", BlendPreset.additive), ("Space", .additive), ("Wind", .additive), ("TaperedHueShift", .cutout)] {
      let id = try T.guid(name, catalog)
      XCTAssertFalse(try XCTUnwrap(BrushMaterialTable(catalog: catalog).slot(for: id)).isPlaceholder, name)
      let stroke = X2.quad(brush: id, blend: blend, rgba: (200, 120, 60, 255))
      let off = try X2.pixels([stroke], catalog: catalog, time: 4.0, audio: .off)
      let on = try X2.pixels([stroke], catalog: catalog, time: 4.0, audio: .synthetic(bpm: 120))
      XCTAssertGreaterThan(X2.litCount(off), 100, name)
      XCTAssertEqual(X2.difference(off, on), 0, accuracy: 1e-3, name)
    }
  }
}

// MARK: - Race, Space, Slice (procedural, no texture)

final class Experimental2ProceduralTests: XCTestCase {
  private var catalog: BrushCatalog!

  override func setUpWithError() throws { catalog = try T.catalog() }

  // MARK: Race

  func testRaceDrawsACircuitLineInTheFirstTileOnlyWithAnHdrBoost() throws {
    let id = try T.guid("Race", catalog)
    // u, v = 0...1: the first tile. Upstream reads the unscaled texcoord, so the only tile with lines is
    // rc = (0, 0): a bar along v = 0 (see the shader comment). Everything else stays black.
    let px = try X2.pixels([X2.quad(brush: id, blend: .additive, rgba: (255, 40, 40, 255))], catalog: catalog)
    let lit = X2.litCount(px)
    XCTAssertGreaterThan(lit, 200, "a line is drawn")
    XCTAssertLessThan(Double(lit) / Double(px.count), 0.2, "it is a thin line, not the flat quad of the fallback")
    // The quad spans rows 13 ... 115 (4 dm of the 5 dm half-view); v = 0 is its bottom edge: the line sits there.
    let rows = px.indices.filter { X2.brightness(px[$0]) > 0.05 }.map { $0 / X2.size }
    XCTAssertGreaterThan(rows.min() ?? 0, 90, "lit rows are the bottom strip of the quad")
    // bloomColor lifts the colour far above 1 and keeps the brush hue (red).
    let brightest = px.max { X2.brightness($0) < X2.brightness($1) }!
    XCTAssertGreaterThan(brightest.x, 10)
    XCTAssertGreaterThan(brightest.x, brightest.y * 1.5)
  }

  func testRaceHasNothingBeyondTheFirstTileLikeUpstream() throws {
    let id = try T.guid("Race", catalog)
    let px = try X2.pixels([X2.quad(brush: id, blend: .additive, uvMin: SIMD2(3, 1), uvMax: SIMD2(4, 2))], catalog: catalog)
    XCTAssertEqual(X2.litCount(px), 0)
  }

  // MARK: Space

  func testSpaceAnimatesWithTimeAndTakesTheBrushHue() throws {
    let id = try T.guid("Space", catalog)
    let red = X2.quad(brush: id, blend: .additive, rgba: (255, 30, 30, 255), uvMax: SIMD2(2, 1))
    let a = try X2.pixels([red], catalog: catalog, time: 3)
    let a2 = try X2.pixels([red], catalog: catalog, time: 3)
    let b = try X2.pixels([red], catalog: catalog, time: 40)
    XCTAssertGreaterThan(X2.litCount(a), 1000, "a flat quad of the brush colour would also light the frame; see the hue test")
    XCTAssertEqual(X2.difference(a, a2), 0, "a frozen clock is deterministic")
    XCTAssertGreaterThan(X2.difference(a, b), 300, "the fbm field drifts with _Time.x")
    // Hue: a grey brush colour (saturation 0) cannot produce a coloured pixel; a saturated one does.
    let grey = try X2.pixels([X2.quad(brush: id, blend: .additive, rgba: (150, 150, 150, 255), uvMax: SIMD2(2, 1))],
                             catalog: catalog, time: 3)
    func spread(_ px: [SIMD4<Float>]) -> Float {
      px.map { max($0.x, max($0.y, $0.z)) - min($0.x, min($0.y, $0.z)) }.reduce(0, +) / Float(max(X2.litCount(px), 1))
    }
    XCTAssertLessThan(spread(grey), spread(a) * 0.3, "grey input stays grey, a red input does not")
  }

  func testSpaceShapesTheStrokeAcrossItsWidth() throws {
    // lum = (1 - r) * step(r, rfbm) ..., r = |2v - 1|: the middle of the stroke is the bright part.
    let id = try T.guid("Space", catalog)
    let px = try X2.pixels([X2.quad(brush: id, blend: .additive, rgba: (255, 80, 200, 255), uvMax: SIMD2(2, 1))],
                           catalog: catalog, time: 3)
    func band(_ y0: Int, _ y1: Int) -> Float {
      var s: Float = 0
      for y in y0 ..< y1 { for x in 10 ..< 118 { s += X2.brightness(X2.at(px, x, y)) } }
      return s
    }
    // Rows 13...115 span v = 1 ... 0; the centre band is 60...68, the outer bands 13...21 and 107...115.
    XCTAssertGreaterThan(band(60, 68), 0)
    XCTAssertNotEqual(band(60, 68), band(13, 21), accuracy: 1e-3 * band(60, 68), "the centre and the edge are shaded differently")
  }

  // MARK: Slice

  func testSliceIsAConstantAlphaColourSliceDrivenByItsUv() throws {
    let id = try T.guid("Slice", catalog)
    let slot = try XCTUnwrap(BrushMaterialTable(catalog: catalog).slot(for: id))
    XCTAssertEqual(slot.blend, .alphaBlend)
    // The background without the stroke: Slice blends 0.3 of its colour over it.
    let bg = X2.centre(X2.background)
    // uv0 = (chroma, luma, hue): hue = fmod(z * 5, 6) = 0.5, chroma 0.5, luma 0.6 -> (0.8, 0.5546, 0.3092).
    let px = try X2.pixels([X2.quad(brush: id, blend: .alphaBlend, uvMin: SIMD2(0.5, 0.6), uvMax: SIMD2(0.5, 0.6), uvZ: 0.1)],
                           catalog: catalog, subtractBackground: false)
    let c = X2.centre(px)
    let expected = SIMD3<Float>(0.8, 0.5546, 0.3092)
    for k in 0 ..< 3 {
      XCTAssertEqual(c[k], 0.3 * expected[k] + 0.7 * bg[k], accuracy: 0.01, "channel \(k): 0.3 * slice + 0.7 * background")
    }
    // The vertex colour is ignored: the same slice drawn with a black vertex colour is identical.
    let black = try X2.pixels([X2.quad(brush: id, blend: .alphaBlend, rgba: (0, 0, 0, 255), uvMin: SIMD2(0.5, 0.6),
                                       uvMax: SIMD2(0.5, 0.6), uvZ: 0.1)], catalog: catalog, subtractBackground: false)
    XCTAssertEqual(X2.difference(px, black), 0, accuracy: 1e-3)
    // uv.z picks the hue: another z gives another colour; luma and chroma move it along the slice.
    let other = X2.centre(try X2.pixels([X2.quad(brush: id, blend: .alphaBlend, uvMin: SIMD2(0.5, 0.6), uvMax: SIMD2(0.5, 0.6),
                                                 uvZ: 0.7)], catalog: catalog, subtractBackground: false))   // hue 3.5 (cyan-blue)
    XCTAssertGreaterThan(other.z, other.x + 0.1)
    XCTAssertGreaterThan(c.x, c.z + 0.1)
    let dark = X2.centre(try X2.pixels([X2.quad(brush: id, blend: .alphaBlend, uvMin: SIMD2(0.5, 0.2), uvMax: SIMD2(0.5, 0.2),
                                                uvZ: 0.1)], catalog: catalog, subtractBackground: false))
    XCTAssertLessThan(X2.brightness(dark), X2.brightness(c), "a lower luma is darker")
  }
}

// MARK: - Textured scrolling brushes

final class Experimental2ScrollTests: XCTestCase {
  private var catalog: BrushCatalog!

  override func setUpWithError() throws { catalog = try T.catalog() }

  // MARK: Wind

  func testWindScrollsTheTextureAlongTheStrokeAtHalfTheSpeed() throws {
    // A horizontal gradient texture (red = x / 64 * 4 per texel => ~u): the pixel at u = 0.5 shows the texture
    // at 0.5 + t / 2 (Speed 1), wrapped.
    let id = try T.guid("Wind", catalog)
    let root = try X2.textureRoot("Wind", catalog: catalog) { x, _ in (UInt8(min(255, x * 4)), 0, 0, 255) }
    func centreRed(_ t: Float) throws -> Float {
      X2.centre(try X2.pixels([X2.quad(brush: id, blend: .additive)], catalog: catalog, textureRoot: root, time: t)).x
    }
    XCTAssertEqual(try centreRed(0), 0.5, accuracy: 0.03)
    XCTAssertEqual(try centreRed(0.5), 0.75, accuracy: 0.03)
    XCTAssertEqual(try centreRed(1.4), 0.2, accuracy: 0.03, "wraps: 0.5 + 0.7 = 1.2")
  }

  func testWindMultipliesTheVertexColourAndItsAlphaAndIgnoresTheTextureAlpha() throws {
    let id = try T.guid("Wind", catalog)
    let root = try X2.textureRoot("Wind", catalog: catalog, X2.solid((255, 255, 255, 10)))
    let c = X2.centre(try X2.pixels([X2.quad(brush: id, blend: .additive, rgba: (200, 100, 50, 128))], catalog: catalog,
                                    textureRoot: root))
    // rgb = tex.rgb * color.rgb * color.a (upstream `tex * i.color.rgb * i.color.a`: tex.a unused)
    XCTAssertEqual(c.x, 200.0 / 255 * 128.0 / 255, accuracy: 0.01)
    XCTAssertEqual(c.y, 100.0 / 255 * 128.0 / 255, accuracy: 0.01)
    XCTAssertEqual(c.z, 50.0 / 255 * 128.0 / 255, accuracy: 0.01)
  }

  // MARK: Rain

  /// Solid white texture: lit wherever the scrolling strip covers the pixel.
  private func rainPixels(radius: Float = 0, normal: SIMD3<Float> = SIMD3(0, 0, -1), time: Float,
                          uvMin: SIMD2<Float> = SIMD2(0, 0), uvMax: SIMD2<Float> = SIMD2(1, 1),
                          rgba: (UInt8, UInt8, UInt8, UInt8) = (255, 255, 255, 255),
                          texture: (Int, Int) -> (UInt8, UInt8, UInt8, UInt8) = X2.solid((255, 255, 255, 255))) throws -> [SIMD4<Float>] {
    let id = try T.guid("Rain", catalog)
    let root = try X2.textureRoot("Rain", catalog: catalog, texture)
    return try X2.pixels([X2.quad(brush: id, blend: .additive, rgba: rgba, uvMin: uvMin, uvMax: uvMax, uvZ: radius,
                                  normal: normal, half: 2)], catalog: catalog, textureRoot: root, time: time)
  }

  func testRainStripsScrollAtTheirOwnSpeeds() throws {
    let a = try rainPixels(time: 0.3)
    let a2 = try rainPixels(time: 0.3)
    let b = try rainPixels(time: 1.1)
    XCTAssertEqual(X2.difference(a, a2), 0, "deterministic at a frozen time")
    XCTAssertGreaterThan(X2.litCount(a), 300, "some strips cover the quad")
    XCTAssertLessThan(Double(X2.litCount(a)) / Double(a.count), 0.2, "the 4x4 dm quad is only 16 % of the view anyway; strips leave gaps")
    XCTAssertGreaterThan(X2.difference(a, b), 100, "the strips move with _Time")
    // Six sides (the material's NumSides): lit pixels of one time group into horizontal bands of the six v ranges.
    let rowsLit = Set(a.indices.filter { X2.brightness(a[$0]) > 0.05 }.map { $0 / X2.size })
    XCTAssertGreaterThan(rowsLit.count, 10)
  }

  func testRainSamplesItsTextureAndMultipliesTheVertexColour() throws {
    // A red texture and a green vertex colour multiply to black; red texture with a white vertex colour is red.
    let red = try rainPixels(time: 0.3, texture: X2.solid((255, 0, 0, 255)))
    let lit = red.filter { X2.brightness($0) > 0.05 }
    XCTAssertGreaterThan(lit.count, 100)
    XCTAssertTrue(lit.allSatisfy { $0.y < 0.02 && $0.z < 0.02 && $0.x > 0.5 }, "the texture colour reaches the pixels")
    let black = try rainPixels(time: 0.3, rgba: (0, 255, 0, 255), texture: X2.solid((255, 0, 0, 255)))
    XCTAssertEqual(X2.litCount(black), 0, "vertex colour (0,1,0) times texture (1,0,0)")
  }

  func testRainFadesOutAtTheFarEndOfTheStroke() throws {
    // fade = (u / 4)^9: nothing is left from u = 4 on (upstream: `pow(abs(texcoord.x * 0.25), 9)`).
    let near = try rainPixels(time: 0.3, uvMin: SIMD2(0, 0), uvMax: SIMD2(0.5, 1))
    let far = try rainPixels(time: 0.3, uvMin: SIMD2(4.0, 0), uvMax: SIMD2(4.1, 1))
    XCTAssertGreaterThan(X2.litCount(near), 100)
    XCTAssertEqual(X2.litCount(far), 0)
  }

  func testRainInflatesTheTubeAlongItsNormalByTwoAndAQuarterRadii() throws {
    // Vertex stage: position += normal * 2.25 * radius (uv0.z). Normal +y, radius 1 => 2.25 dm up = 28.8 px at z = 5.
    let flat = try rainPixels(radius: 0, normal: SIMD3(0, 1, 0), time: 0.3)
    let bulged = try rainPixels(radius: 1, normal: SIMD3(0, 1, 0), time: 0.3)
    let a = try XCTUnwrap(X2.centroid(flat)), b = try XCTUnwrap(X2.centroid(bulged))
    XCTAssertEqual(a.y - b.y, 2.25 * Float(X2.size) / 10, accuracy: 3, "moves up the screen by 2.25 dm")
    XCTAssertEqual(a.x, b.x, accuracy: 1)
  }

  // MARK: Sparks

  /// One row (v in 0 ..< 0.25 of 4 sides) of the right end of the stroke, with the clock chosen so that the
  /// scrolling streak covers the whole quad: u = x^1.73 * 11.78 - fmod(3t * 11.78, 11.78) lies in 0.05 ... 0.62
  /// for x = 0.90 ... 0.93 at t = 0.2765.
  private func sparksPixels(normal: SIMD3<Float>, time: Float = 0.2765, rgba: (UInt8, UInt8, UInt8, UInt8) = (255, 255, 255, 255),
                            texture: (Int, Int) -> (UInt8, UInt8, UInt8, UInt8) = X2.solid((255, 255, 255, 255)),
                            uvMin: SIMD2<Float> = SIMD2(0.9, 0), uvMax: SIMD2<Float> = SIMD2(0.93, 0.2)) throws -> [SIMD4<Float>] {
    let id = try T.guid("Sparks", catalog)
    let root = try X2.textureRoot("Sparks", catalog: catalog, texture)
    return try X2.pixels([X2.quad(brush: id, blend: .additive, rgba: rgba, uvMin: uvMin, uvMax: uvMax,
                                  normal: normal, half: 2)], catalog: catalog, textureRoot: root, time: time)
  }

  func testSparksFlareTheTubeAlongItsNormalByUToTheExponent() throws {
    // position += normal * u^2.84 * 1.45; at u = 0.90 ... 0.93 that is 1.075 ... 1.18 dm => 13.8 ... 15.1 px up.
    let rest = try sparksPixels(normal: SIMD3(0, 0, 0))
    let flared = try sparksPixels(normal: SIMD3(0, 1, 0))
    XCTAssertGreaterThan(X2.litCount(rest), 300, "the streak covers the quad at this time")
    let a = try XCTUnwrap(X2.centroid(rest)), b = try XCTUnwrap(X2.centroid(flared))
    XCTAssertEqual(a.y - b.y, 14.4, accuracy: 3)
    // Without displacement the quad is where it was drawn: centred.
    XCTAssertEqual(a.y, 64, accuracy: 3)
  }

  func testSparksStreaksSlideAlongTheStroke() throws {
    let a = try sparksPixels(normal: SIMD3(0, 0, 0), time: 0.31, uvMin: SIMD2(0.3, 0), uvMax: SIMD2(1, 1))
    let a2 = try sparksPixels(normal: SIMD3(0, 0, 0), time: 0.31, uvMin: SIMD2(0.3, 0), uvMax: SIMD2(1, 1))
    let b = try sparksPixels(normal: SIMD3(0, 0, 0), time: 0.5, uvMin: SIMD2(0.3, 0), uvMax: SIMD2(1, 1))
    XCTAssertEqual(X2.difference(a, a2), 0)
    XCTAssertGreaterThan(X2.difference(a, b), 100, "the streaks move with _Time.w")
  }

  func testSparksFadeDownTheStrokeAndTakeTheTextureColour() throws {
    // bloom = exp(gain * 5) * (1 - u^1.73): brighter at the start than near the end.
    let red = (255, 0, 0, 255) as (UInt8, UInt8, UInt8, UInt8)
    let early = try sparksPixels(normal: SIMD3(0, 0, 0), time: 0, texture: X2.solid(red), uvMin: SIMD2(0.02, 0), uvMax: SIMD2(0.1, 0.2))
    let late = try sparksPixels(normal: SIMD3(0, 0, 0), texture: X2.solid(red))
    let e = X2.centre(early), l = X2.centre(late)
    XCTAssertGreaterThan(e.x, 5, "an HDR streak near the start")
    XCTAssertEqual(e.y, 0, accuracy: 1e-3)
    XCTAssertGreaterThan(e.x, l.x * 2, "later in the stroke the same streak is dimmer")
    XCTAssertGreaterThan(l.x, 0.1)
  }
}

// MARK: - TaperedHueShift

final class Experimental2TaperedHueShiftTests: XCTestCase {
  private var catalog: BrushCatalog!

  override func setUpWithError() throws { catalog = try T.catalog() }

  private func pixels(rgba: (UInt8, UInt8, UInt8, UInt8), texture: (Int, Int) -> (UInt8, UInt8, UInt8, UInt8),
                      configure: ((inout RenderSettings) -> Void)? = nil) throws -> [SIMD4<Float>] {
    let id = try T.guid("TaperedHueShift", catalog)
    let root = try X2.textureRoot("TaperedHueShift", catalog: catalog, texture)
    return try X2.pixels([X2.quad(brush: id, blend: .cutout, rgba: rgba, half: 5)], catalog: catalog, textureRoot: root,
                         subtractBackground: false, configure: configure)
  }

  func testTheEndsShiftTowardsAHueDerivedFromTheVertexColour() throws {
    // colour (0.2, 0.8, 1): hue06 = r * (5 + r) = 1.04 -> base rgb (0.96, 1, 0). At u = 0.5 the colour is
    // texture * vertex colour; at the ends it is the hue colour (vignette = (2|u - 0.5|)^2).
    let px = try pixels(rgba: (51, 204, 255, 255), texture: X2.solid((255, 255, 255, 255)))
    let mid = X2.centre(px)
    XCTAssertEqual(mid.x, 0.2, accuracy: 0.03)
    XCTAssertEqual(mid.y, 0.8, accuracy: 0.03)
    XCTAssertEqual(mid.z, 1.0, accuracy: 0.03)
    XCTAssertEqual(mid.w, 1.0, accuracy: 0.01, "opaque")
    let left = X2.at(px, 0, 64), right = X2.at(px, 127, 64)
    for end in [left, right] {
      XCTAssertEqual(end.x, 0.96, accuracy: 0.08)
      XCTAssertEqual(end.y, 1.0, accuracy: 0.08)
      XCTAssertEqual(end.z, 0.0, accuracy: 0.1)
    }
    // A quarter of the way along the vignette is (2 * 0.25)^2 = 0.25: a blend of both colours.
    let quarter = X2.at(px, 32, 64)
    XCTAssertEqual(quarter.z, 0.75 * 1.0, accuracy: 0.12)
  }

  func testTransparentTexelsAreCutOutAndDepthIsWritten() throws {
    // Left half of the texture transparent: those pixels are discarded (alpha < _Cutoff 0.5), the rest opaque.
    let bg = X2.brightness(X2.background[64 * X2.size + 20])
    let px = try pixels(rgba: (255, 255, 255, 255), texture: { x, _ in (255, 255, 255, x < 32 ? 0 : 255) })
    XCTAssertEqual(X2.brightness(X2.at(px, 20, 64)), bg, accuracy: 1e-3, "cut out: the background shows through")
    XCTAssertGreaterThan(X2.brightness(X2.at(px, 100, 64)), 1)
    // A vertex alpha below the cutoff also cuts: colour * texture alpha is what is tested.
    let faded = try pixels(rgba: (255, 255, 255, 100), texture: X2.solid((255, 255, 255, 255)))
    XCTAssertEqual(X2.brightness(X2.centre(faded)), bg, accuracy: 1e-3)
  }

  func testFogIsAppliedToTheVertexColourBeforeTheHueShift() throws {
    let clear = try pixels(rgba: (51, 204, 255, 255), texture: X2.solid((255, 255, 255, 255)))
    // Thick red fog at the quad's distance: the colour (and so the hue) is replaced by the fog colour.
    let fogged = try pixels(rgba: (51, 204, 255, 255), texture: X2.solid((255, 255, 255, 255))) {
      $0.lighting.fogColor = SIMD4(1, 0, 0, 1)
      $0.lighting.fogParams = SIMD4(50, 0, 0, 0)
    }
    let c = X2.centre(clear), f = X2.centre(fogged)
    XCTAssertEqual(f.x, 1.0, accuracy: 0.05)
    XCTAssertEqual(f.y, 0.0, accuracy: 0.05)
    XCTAssertGreaterThan(c.y, 0.6)
  }
}

// MARK: - BubbleWand

final class Experimental2BubbleWandTests: XCTestCase {
  private var catalog: BrushCatalog!

  override func setUpWithError() throws { catalog = try T.catalog() }

  /// The vertex normal of a quad that faces the camera at 53 degrees to the view ray: rim = 1 - 0.8 = 0.2.
  private let tilted = SIMD3<Float>(0.6, 0, -0.8)

  private func pixels(radius: Float = 0, normal: SIMD3<Float>? = nil, uvX: Float = 0.5, time: Float = 0,
                      rgba: (UInt8, UInt8, UInt8, UInt8) = (255, 255, 255, 255),
                      texture: ((Int, Int) -> (UInt8, UInt8, UInt8, UInt8))? = X2.solid((255, 255, 255, 255)),
                      half: Float = 2, configure: ((inout RenderSettings) -> Void)? = nil) throws -> [SIMD4<Float>] {
    let id = try T.guid("BubbleWand", catalog)
    let root = try texture.map { try X2.textureRoot("BubbleWand", catalog: catalog, $0) } ?? T.brushTextures
    return try X2.pixels([X2.quad(brush: id, blend: .additive, rgba: rgba, uvMin: SIMD2(uvX, 0), uvMax: SIMD2(uvX, 1), uvZ: radius,
                                  normal: normal ?? tilted, half: half)],
                         catalog: catalog, textureRoot: root, time: time, configure: configure)
  }

  func testRimLightsTheGrazingPartsAndLeavesFacingOnesDark() throws {
    // Facing the camera (normal = view direction): rim = 0 at the centre of the view.
    let dark: (inout RenderSettings) -> Void = {
      $0.lighting.light0Color = .zero
      $0.lighting.light1Color = .zero
      $0.lighting.ambientColor = .zero
    }
    let facing = try pixels(normal: SIMD3(0, 0, -1), configure: dark)
    XCTAssertLessThan(X2.brightness(X2.centre(facing)), 0.02, "no rim at the centre of a quad that faces the eye")
    // 53 degrees: rim = 0.2 * (1 - 0.2^5) lights the quad with colour 0.2 * (0.25 * 0.2 + 0.75) = 0.16 (white texture, white colour);
    // the curl noise perturbs the normals, so only the range is pinned down.
    let lit = try pixels(configure: dark)
    XCTAssertGreaterThan(X2.litCount(lit), 1000)
    let c = X2.centre(lit)
    XCTAssertGreaterThan(c.x, 0.04)
    XCTAssertLessThan(c.x, 0.5)
    XCTAssertEqual(c.x, c.y, accuracy: 0.01, "white texture and colour: grey")
    // The emission is tinted by the brush colour (but the 0.25 part is not).
    let red = X2.centre(try pixels(rgba: (255, 0, 0, 255), configure: dark))
    XCTAssertGreaterThan(red.x, red.y * 3)
  }

  func testTheDiffractionRampMovesWithTime() throws {
    // The ramp lookup is (rim + _Time.x, rim): with the real texture the colour of the film changes over time.
    let a = try pixels(time: 0, texture: nil)
    let b = try pixels(time: 12, texture: nil)
    XCTAssertGreaterThan(X2.litCount(a), 1000)
    XCTAssertGreaterThan(X2.difference(a, b), 20, "the film colour cycles with _Time.x")
  }

  func testTheTubeBulgesAlongItsNormalByRadiusTimesTheWave() throws {
    // wave = sin(u * pi) = 1 at u = 0.5: position += radius * normal => 2 * (0.6, 0, -0.8) dm: the quad moves 1.2 dm
    // right and 1.6 dm towards the eye (z = 3.4): its centre is 64 * 1.2 / 3.4 = 22.6 px right of the view centre.
    let flat = try pixels(radius: 0)
    let bulged = try pixels(radius: 2)
    let a = try XCTUnwrap(X2.centroid(flat)), b = try XCTUnwrap(X2.centroid(bulged))
    XCTAssertEqual(b.x - a.x, 64 * 1.2 / 3.4, accuracy: 6)
    XCTAssertEqual(a.y, b.y, accuracy: 4)
    // At u = 0 the sine is zero: no bulge.
    let edge = try pixels(radius: 2, uvX: 0)
    let c = try XCTUnwrap(X2.centroid(edge))
    XCTAssertEqual(c.x, a.x, accuracy: 3)
  }

  func testCurlNoiseWobblesTheGeometryOverTime() throws {
    // The same quad (radius 0, so no bulge) at two frozen times: the displaced vertices (and perturbed
    // normals) differ, so the lit pixels move, even with a texture that has no animation.
    let a = try pixels(time: 2, half: 4)
    let a2 = try pixels(time: 2, half: 4)
    let b = try pixels(time: 17, half: 4)
    XCTAssertEqual(X2.difference(a, a2), 0)
    let ca = try XCTUnwrap(X2.centroid(a)), cb = try XCTUnwrap(X2.centroid(b))
    XCTAssertGreaterThan(simd_length(ca - cb), 0.1, "the quad has moved")
    XCTAssertGreaterThan(X2.difference(a, b), 5)
  }

  func testTheTwoSceneLightsAddASpecularGlint() throws {
    // A mirror-like quad (smoothness 0.9) facing the camera with a light behind the viewer: the GGX lobe is
    // centred on the view ray, so the centre of the quad is hot; with the light switched off it is dark.
    func centre(_ light: SIMD4<Float>) throws -> SIMD4<Float> {
      X2.centre(try pixels(normal: SIMD3(0, 0, -1), half: 4) {
        $0.lighting.light0Dir = SIMD4(0, 0, -1, 0)
        $0.lighting.light0Color = light
        $0.lighting.light1Color = .zero
        $0.lighting.ambientColor = .zero
      })
    }
    let on = try centre(SIMD4(1, 1, 1, 0))
    XCTAssertGreaterThan(on.x, 0.5, "specular peak: sqrt(V * D * pi) * Fresnel(0.6)")
    XCTAssertLessThan(try centre(.zero).x, 0.01, "no light, no glint (only the rim of the perturbed normal)")
    // Light 1 does the same.
    let second = X2.centre(try pixels(normal: SIMD3(0, 0, -1), half: 4) {
      $0.lighting.light0Color = .zero
      $0.lighting.light1Dir = SIMD4(0, 0, -1, 0)
      $0.lighting.light1Color = SIMD4(1, 1, 1, 0)
      $0.lighting.ambientColor = .zero
    })
    XCTAssertGreaterThan(second.x, 0.5)
  }
}

// MARK: - Rising Bubbles (particles)

final class Experimental2RisingBubblesTests: XCTestCase {
  private var catalog: BrushCatalog!

  override func setUpWithError() throws { catalog = try T.catalog() }

  private let centre = SIMD3<Float>(0, 15, 6)

  /// One particle (edge-on CPU quad, so only the rebuilt billboard shows) with vertex alpha = `seed`.
  private func pixels(time: Float, seed: UInt8 = 0, rgba: (UInt8, UInt8, UInt8) = (255, 255, 255),
                      texture: ((Int, Int) -> (UInt8, UInt8, UInt8, UInt8))? = X2.solid((255, 255, 255, 0)),
                      half: Float = 1) throws -> [SIMD4<Float>] {
    let id = try T.guid("Rising Bubbles", catalog)
    let root = try texture.map { try X2.textureRoot("Rising Bubbles", catalog: catalog, $0) } ?? T.brushTextures
    let stroke = ParticleEngineSupport.stroke(brush: id, center: centre, half: half, rgba: (rgba.0, rgba.1, rgba.2, seed))
    return try X2.pixels([stroke], catalog: catalog, textureRoot: root, time: time)
  }

  func testTheParticleIsABillboardNotTheEdgeOnCpuQuad() throws {
    let px = try pixels(time: 0)
    // Half-size 1 dm at 6 dm in a 90 degree view: (2 / 12)^2 = 2.8 % of the frame.
    XCTAssertEqual(Double(X2.litCount(px)) / Double(px.count), 0.028, accuracy: 0.008)
  }

  func testColourDimsOverTheLoopingLifetime() throws {
    // seed 0, ScrollRate 0.1: t01 = 0.1 t, colour *= (1 - t01) * 5. White-with-alpha-0 texture: rgb = vertex colour.
    func centreRed(_ t: Float) throws -> Float { X2.peak(try pixels(time: t, rgba: (51, 51, 51))).x }
    XCTAssertEqual(try centreRed(0), 0.2 * 5.0, accuracy: 0.02)
    XCTAssertEqual(try centreRed(5), 0.2 * 2.5, accuracy: 0.02)
    XCTAssertEqual(try centreRed(9), 0.2 * 0.5, accuracy: 0.02)
    // The vertex alpha seeds the phase: seed 0.5 shifts t01 by 5 => at t = 0, (1 - 0) with fmod(5, 1) = 0: same;
    // seed 0.55 => t01 = 0.5 at t = 0.
    let shifted = X2.peak(try pixels(time: 0, seed: 140, rgba: (51, 51, 51))).x   // 140 / 255 = 0.549 -> t01 = 0.49
    XCTAssertEqual(shifted, 0.2 * 5 * (1 - 0.490196), accuracy: 0.03)
  }

  func testTheTextureAlphaIsAnUntintedHighlightAndTheRgbIsTinted() throws {
    // rgb = colour * tex.rgb + tex.a: colour (0.2, 0.2, 0.2) * 5 = 1 at t = 0.
    let tinted = X2.peak(try pixels(time: 0, rgba: (51, 51, 51), texture: X2.solid((255, 0, 0, 0))))
    XCTAssertEqual(tinted.x, 1.0, accuracy: 0.03)
    XCTAssertEqual(tinted.y, 0.0, accuracy: 0.01)
    let glint = X2.peak(try pixels(time: 0, rgba: (51, 51, 51), texture: X2.solid((0, 0, 0, 255))))
    XCTAssertEqual(glint.x, 1.0, accuracy: 0.03, "tex.a is added to every channel, untinted")
    XCTAssertEqual(glint.z, 1.0, accuracy: 0.03)
  }

  func testBubblesRiseAlongScrollDistanceAndDriftSideways() throws {
    // seed 0 => dispVec.y = 5 * t01 - 0.5 * 5 * t01 = 2.5 * t01 dm (ScrollDistance.y = 5), t01 = 0.1 t.
    // Between t = 0 and t = 6 (spread has converged: progress 1 - e^-7.5) the centre rises by 1.5 dm.
    let a = try XCTUnwrap(X2.centroid(try pixels(time: 0, rgba: (51, 51, 51))))
    let b = try XCTUnwrap(X2.centroid(try pixels(time: 6, rgba: (255, 255, 255))))
    let pixelsPerDm = Float(X2.size) / 12
    XCTAssertEqual(a.y - b.y, 1.5 * pixelsPerDm, accuracy: 2.5, "up the screen")
    // Sideways: sin(t01 * 5 + t/3 + z) * 0.2 and ... bounded by the jitter intensity (0.2 dm).
    XCTAssertEqual(a.x, b.x, accuracy: 0.45 * pixelsPerDm)
  }
}
