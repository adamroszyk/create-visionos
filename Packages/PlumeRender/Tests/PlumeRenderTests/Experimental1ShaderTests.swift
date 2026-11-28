// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// The first half of the experimental brushes (Shaders/Experimental1.metal): Digital, Drafting, Fairy,
// Fire 2, Keijiro Tube, Lacewing, Leaky Pen, Lofted (Hue Shift), Marbled Rainbow, Mylar Tube. Every test
// renders through the real engine with a frozen clock (`timeOverride`) and reads the HDR scene colour,
// and would fail with the generic fallback material these brushes had before they were ported.

import Metal
import XCTest
import simd
import BrushKit
import PlumeShaderTypes
import StrokeKit
@testable import PlumeRender

final class Experimental1ShaderTests: XCTestCase {
  private typealias T = RenderTestSupport
  private typealias Pixel = (UInt8, UInt8, UInt8, UInt8)

  // MARK: Scene helpers

  /// One vertex of a test grid: everything the vertex stage reads.
  private struct Corner {
    var normal = SIMD3<Float>(0, 0, -1)
    var tangent = SIMD4<Float>(1, 0, 0, 1)
    var uv = SIMD3<Float>(0, 0, 0)
    var rgba: Pixel = (255, 255, 255, 255)
  }

  /// A grid of `columns` x `rows` quads facing the camera, wound clockwise on screen: the front face of
  /// Unity's `Cull Back` (RenderTestSupport.quad is counter-clockwise, which `Cull Back` hides).
  private func grid(brush: UUID, blend: BlendPreset, columns: Int = 1, rows: Int = 1, z: Float = 5, half: Float = 6,
                    corner: (_ u: Float, _ v: Float) -> Corner) -> PackedStroke {
    var bytes: [UInt8] = []
    for iy in 0 ... rows {
      for ix in 0 ... columns {
        let u = Float(ix) / Float(columns), v = Float(iy) / Float(rows)
        let c = corner(u, v)
        var vert = PLStrokeVertex()
        vert.position = pl_packed_float3(x: (u * 2 - 1) * half, y: 15 + (v * 2 - 1) * half, z: z)
        vert.normal = pl_packed_float3(x: c.normal.x, y: c.normal.y, z: c.normal.z)
        vert.tangent = pl_packed_float4(x: c.tangent.x, y: c.tangent.y, z: c.tangent.z, w: c.tangent.w)
        vert.uv0 = pl_packed_float3(x: c.uv.x, y: c.uv.y, z: c.uv.z)
        vert.color = pl_uchar4(r: c.rgba.0, g: c.rgba.1, b: c.rgba.2, a: c.rgba.3)
        withUnsafeBytes(of: &vert) { bytes.append(contentsOf: $0) }
      }
    }
    var indices: [UInt32] = []
    func index(_ x: Int, _ y: Int) -> UInt32 { UInt32(y * (columns + 1) + x) }
    for iy in 0 ..< rows {
      for ix in 0 ..< columns {
        let bl = index(ix, iy), br = index(ix + 1, iy), tl = index(ix, iy + 1), tr = index(ix + 1, iy + 1)
        indices += [bl, tr, br, bl, tl, tr]
      }
    }
    return PackedStroke(family: .stroke, blend: blend, brush: brush, cullBackfaces: false, vertices: bytes,
                        indices: indices, vertexCount: (columns + 1) * (rows + 1),
                        boundsMin: SIMD3(-half, 15 - half, z), boundsMax: SIMD3(half, 15 + half, z))
  }

  /// A catalog whose `name` brush has the given material values (floats and colours) replaced.
  private func variant(_ name: String, floats: [String: Double] = [:], colors: [String: [Float]] = [:]) throws -> BrushCatalog {
    var list = try T.catalog().brushes
    let i = try XCTUnwrap(list.firstIndex { $0.name == name }, name)
    for (k, v) in floats { list[i].material.floats[k] = .number(v) }
    for (k, v) in colors { list[i].material.colors[k] = v }
    return BrushCatalog(brushes: list)
  }

  private func slot(_ name: String, _ catalog: BrushCatalog) throws -> MaterialSlot {
    try XCTUnwrap(BrushMaterialTable(catalog: catalog).slot(for: try T.guid(name, catalog)), name)
  }

  /// A texture root with synthetic PNGs at the paths the brush's descriptor names: "MainTex", "BumpMap" or an extra texture name.
  private func textureRoot(_ name: String, _ catalog: BrushCatalog, size: Int = 64,
                           _ images: [String: (_ x: Int, _ y: Int) -> Pixel]) throws -> URL {
    let s = try slot(name, catalog)
    let root = T.tempDirectory("exp1")
    for (key, pixel) in images {
      let path: String?
      switch key {
      case "MainTex": path = s.textures[.main]
      case "BumpMap": path = s.textures[.bump]
      default: path = s.extraTextures.first { $0.name == key }?.path
      }
      T.writePNG(root.appendingPathComponent(try XCTUnwrap(path, "\(name) has no \(key) texture")), width: size, height: size, pixel)
    }
    return root
  }

  private func render(_ name: String, _ catalog: BrushCatalog, textures: URL? = T.brushTextures, time: Float,
                      audio: AudioReactivity = .off, size: Int = 128, blend: BlendPreset = .opaque,
                      columns: Int = 1, rows: Int = 1, half: Float = 6,
                      corner: (_ u: Float, _ v: Float) -> Corner) throws -> [SIMD4<Float>] {
    let stroke = grid(brush: try T.guid(name, catalog), blend: blend, columns: columns, rows: rows, half: half, corner: corner)
    let s = try T.render([stroke], textureRoot: textures, catalog: catalog, immersion: .mixed, size: size) {
      $0.timeOverride = time
      $0.audio = audio
    }
    return try T.hdrPixels(s).pixels
  }

  private let groove = AudioReactivity.synthetic(bpm: 120)

  private func difference(_ a: [SIMD4<Float>], _ b: [SIMD4<Float>]) -> Float {
    zip(a, b).reduce(0) { $0 + abs($1.0.x - $1.1.x) + abs($1.0.y - $1.1.y) + abs($1.0.z - $1.1.z) }
  }

  private func lit(_ px: [SIMD4<Float>], above threshold: Float = 0.05) -> Int { px.filter { $0.x + $0.y + $0.z > threshold }.count }

  private func mean(_ px: [SIMD4<Float>]) -> SIMD3<Float> {
    guard !px.isEmpty else { return .zero }
    return px.reduce(SIMD3<Float>.zero) { $0 + SIMD3($1.x, $1.y, $1.z) } / Float(px.count)
  }

  /// Rows (top, bottom) and columns of an image holding lit pixels, in a square `size` image.
  private func extent(_ px: [SIMD4<Float>], size: Int, above threshold: Float = 0.02) -> (top: Int, bottom: Int)? {
    var top = Int.max, bottom = -1
    for y in 0 ..< size {
      for x in 0 ..< size where px[y * size + x].x + px[y * size + x].y + px[y * size + x].z > threshold {
        top = min(top, y); bottom = max(bottom, y)
      }
    }
    return bottom < 0 ? nil : (top, bottom)
  }

  /// Number of lit pixels in image column `x`.
  private func columnHeight(_ px: [SIMD4<Float>], size: Int, x: Int, above threshold: Float = 0.02) -> Int {
    (0 ..< size).filter { px[$0 * size + x].x + px[$0 * size + x].y + px[$0 * size + x].z > threshold }.count
  }

  private let orange: Pixel = (255, 120, 40, 255)

  // MARK: Catalog

  func testEveryShaderIsPortedWithItsPassesParametersAndExtraTextures() throws {
    let catalog = try T.catalog()
    let table = BrushMaterialTable(catalog: catalog)
    struct Expect { var brush: String; var vs: String; var fs: String; var blend: BlendPreset; var cull: PassCull; var extras: [String] }
    let expected = [
      Expect(brush: "Digital", vs: "vs_brush_ex", fs: "fs_digital", blend: .additive, cull: .none, extras: []),
      Expect(brush: "Drafting", vs: "vs_drafting", fs: "fs_drafting", blend: .additive, cull: .none, extras: []),
      Expect(brush: "Fairy", vs: "vs_brush_ex", fs: "fs_fairy", blend: .additive, cull: .none, extras: []),
      Expect(brush: "Fire2", vs: "vs_exp1_bloom", fs: "fs_fire2", blend: .additive, cull: .none, extras: ["DisplaceTex"]),
      Expect(brush: "KeijiroTube", vs: "vs_keijirotube", fs: "fs_keijirotube", blend: .opaque, cull: .back, extras: []),
      Expect(brush: "Lacewing", vs: "vs_wingwave", fs: "fs_lacewing", blend: .cutout, cull: .back, extras: ["SpecTex"]),
      Expect(brush: "LeakyPen", vs: "vs_brush_ex", fs: "fs_leakypen", blend: .cutout, cull: .back, extras: ["SecondaryTex"]),
      Expect(brush: "Lofted (Hue Shift)", vs: "vs_brush_ex", fs: "fs_loftedhueshift", blend: .opaque, cull: .back, extras: []),
      Expect(brush: "Marbled Rainbow", vs: "vs_wingwave", fs: "fs_marbledrainbow", blend: .cutout, cull: .back, extras: ["SpecTex"]),
      Expect(brush: "MylarTube", vs: "vs_mylartube", fs: "fs_mylartube", blend: .opaque, cull: .back, extras: []),
    ]
    for e in expected {
      let s = try XCTUnwrap(table.slot(for: try T.guid(e.brush, catalog)), e.brush)
      XCTAssertFalse(s.isPlaceholder, e.brush)
      XCTAssertFalse(s.isFallback, e.brush)
      XCTAssertEqual(s.passes, [ProgramPass(vertex: e.vs, fragment: e.fs, cull: e.cull)], e.brush)
      XCTAssertEqual(s.blend, e.blend, e.brush)
      XCTAssertEqual(s.extraTextures.map(\.name), e.extras, e.brush)
      for t in s.extraTextures { XCTAssertNotNil(t.path, "\(e.brush) \(t.name) texture path") }
    }
    func fparams(_ name: String) throws -> [Float] {
      let u = try slot(name, catalog).uniforms
      return withUnsafeBytes(of: u.fparams) { Array($0.bindMemory(to: Float.self)) }
    }
    XCTAssertEqual(Array(try fparams("Fire2")[0 ... 1]), [8.53, 30], "FlameFadeMin / FlameFadeMax come from the material")
    XCTAssertEqual(try fparams("MylarTube")[0], 0.873, accuracy: 1e-6, "SqueezeAmount comes from the material")
    XCTAssertEqual(try fparams("Drafting")[0], 1, "Visibility01")
    XCTAssertEqual(try fparams("Digital")[0], 1, "GridFix defaults to the repaired grid")
  }

  // MARK: Fairy

  func testFairyDrawsFadingDotsThatMoveWithTheClock() throws {
    let catalog = try T.catalog()
    func scene(_ t: Float, _ audio: AudioReactivity = .off) throws -> [SIMD4<Float>] {
      try render("Fairy", catalog, time: t, audio: audio, size: 256, blend: .additive, half: 5) { u, v in
        Corner(uv: SIMD3(u * 0.5, v, 0), rgba: orange)
      }
    }
    let a = try scene(0.3)
    let n = 256 * 256
    XCTAssertGreaterThan(lit(a), n / 100, "dots light a few percent of the quad at least")
    XCTAssertLessThan(lit(a), n / 2 - 1, "and the rest stays dark: a pattern, not a flat colour")
    XCTAssertTrue(a.contains { $0.x > 1 }, "bloomColor lifts the dot cores above 1 (HDR)")
    let hot = a.filter { $0.x + $0.y + $0.z > 0.5 }
    XCTAssertGreaterThan(mean(hot).x, mean(hot).z * 2, "the dots keep the stroke colour (orange)")

    XCTAssertEqual(difference(a, try scene(0.3)), 0, "a frozen clock renders the same image")
    XCTAssertGreaterThan(difference(a, try scene(1.3)), 200, "every dot fades in and out on its own sin(_Time.z) clock")
    XCTAssertEqual(difference(a, try scene(0.3, groove)), 0, "upstream Fairy has no AUDIO_REACTIVE code: the audio changes nothing")
  }

  // MARK: Digital

  func testDigitalDrawsCircuitTracesOnTheScaledGridAndTheLiteralUpstreamFragmentDrawsNothing() throws {
    let catalog = try T.catalog()
    func scene(_ catalog: BrushCatalog, t: Float = 0.5, audio: AudioReactivity = .off) throws -> [SIMD4<Float>] {
      // 10 columns x 5 rows of the 25 x 5 tile grid.
      try render("Digital", catalog, time: t, audio: audio, size: 256, blend: .additive, half: 5) { u, v in
        Corner(uv: SIMD3(u * 0.4, v, 0), rgba: orange)
      }
    }
    let a = try scene(catalog)
    let n = 256 * 256
    XCTAssertGreaterThan(lit(a), n / 50, "traces cover a few percent of the quad")
    XCTAssertLessThan(lit(a), n * 6 / 10, "and most of it stays dark")
    XCTAssertTrue(a.contains { $0.x > 1 }, "the traces are HDR (bloomColor)")
    let hot = a.filter { $0.x + $0.y + $0.z > 0.5 }
    XCTAssertGreaterThan(mean(hot).x, mean(hot).z * 2, "orange traces")
    // No time or audio code upstream.
    XCTAssertEqual(difference(a, try scene(catalog, t: 2.0)), 0)
    XCTAssertEqual(difference(a, try scene(catalog, audio: groove)), 0)

    // GridFix = 0 is the fragment as shipped upstream (it reads i.texcoord, not the scaled i.st): no traces.
    let literal = try variant("Digital", floats: ["GridFix": 0])
    XCTAssertEqual(lit(try scene(literal)), 0, "literal upstream Digital draws nothing on a stroke")
  }

  // MARK: Drafting

  func testDraftingIsATexturedAdditiveRibbonFadedByTheVisibilityOption() throws {
    func scene(_ visibility: Double?) throws -> [SIMD4<Float>] {
      let catalog = try visibility.map { try self.variant("Drafting", floats: ["Visibility01": $0]) } ?? T.catalog()
      return try render("Drafting", catalog, time: 0.5, blend: .additive) { u, v in
        Corner(uv: SIMD3(u, v, 0), rgba: (255, 255, 255, 255))
      }
    }
    let visible = try scene(nil)
    let n = 128 * 128
    XCTAssertGreaterThan(lit(visible), n / 20, "the texture's alpha lights part of the quad")
    XCTAssertLessThan(lit(visible), n * 19 / 20, "and its transparent parts stay dark: it is not a flat quad")
    XCTAssertEqual(lit(try scene(0)), 0, "Hidden (0): nothing")
    // v.color * visibility scales the alpha as well, and the fragment returns rgb * a: brightness goes with visibility squared.
    let half = mean(try scene(0.5)).x / mean(visible).x
    XCTAssertEqual(half, 0.25, accuracy: 0.02, "Transparent (0.5): a quarter of the light")
    let withAudio = try render("Drafting", try T.catalog(), time: 0.5, audio: groove, blend: .additive) { u, v in
      Corner(uv: SIMD3(u, v, 0), rgba: (255, 255, 255, 255))
    }
    XCTAssertEqual(difference(visible, withAudio), 0, "upstream Drafting has no AUDIO_REACTIVE code")
  }

  // MARK: Fire 2

  private func fire2Scene(_ t: Float, _ audio: AudioReactivity = .off, catalog: BrushCatalog? = nil,
                          textures: URL = T.brushTextures) throws -> [SIMD4<Float>] {
    try render("Fire2", try catalog ?? T.catalog(), textures: textures, time: t, audio: audio, size: 128,
               blend: .additive, half: 5) { u, v in
      Corner(uv: SIMD3(u, v, 0), rgba: orange)
    }
  }

  func testFire2IsAFlameThatBurnsBrightestAtTheStartAndScrollsWithTime() throws {
    let a = try fire2Scene(0.3)
    XCTAssertTrue(a.contains { $0.x > 1 }, "bloomColor lifts the core above 1 (HDR)")
    func columns(_ range: Range<Int>) -> Float {
      var sum: Float = 0
      for y in 0 ..< 128 { for x in range { let p = a[y * 128 + x]; sum += p.x + p.y + p.z } }
      return sum
    }
    let head = columns(0 ..< 40), tail = columns(88 ..< 128)
    XCTAssertGreaterThan(head, 8 * tail, "pow(1 - u, flame_fade) lets the flame die out along the stroke")
    XCTAssertEqual(difference(a, try fire2Scene(0.3)), 0, "a frozen clock renders the same image")
    XCTAssertGreaterThan(difference(a, try fire2Scene(1.1)), 100, "both flame samples scroll with _Time")
  }

  func testFire2FlameLengthFollowsTheHiHatWhenAudioIsOn() throws {
    let silent = try fire2Scene(4.0)
    let onBeat = try fire2Scene(4.0, groove)      // hi-hat envelope at its peak: flame_fade_mix 0.3
    let offBeat = try fire2Scene(4.0625, groove)   // half a sixteenth later: the envelope has decayed, mix about 1
    XCTAssertGreaterThan(difference(silent, onBeat), 100, "AUDIO_REACTIVE changes the flame fade")
    XCTAssertGreaterThan(difference(onBeat, offBeat), 100, "and follows _BeatOutput.w, which changes with time")
  }

  func testFire2SamplesTheDisplacementTexture() throws {
    let catalog = try T.catalog()
    func root(displace: UInt8) throws -> URL {
      try textureRoot("Fire2", catalog, size: 64, [
        "MainTex": { x, _ in let v: UInt8 = (x / 4) % 2 == 0 ? 255 : 40; return (v, v, v, 255) },   // vertical bars
        "DisplaceTex": { _, _ in (displace, displace, displace, 255) },
      ])
    }
    let still = try fire2Scene(0.3, catalog: catalog, textures: try root(displace: 128))
    let pushed = try fire2Scene(0.3, catalog: catalog, textures: try root(displace: 255))
    XCTAssertGreaterThan(lit(still), 200)
    XCTAssertGreaterThan(difference(still, pushed), 20, "DisplaceTex moves the flame lookup (extra texture 0)")
  }

  // MARK: Keijiro Tube

  /// A pillow quad whose normals point outwards (a stand-in for a tube cross-section) and whose radius is stored in uv0.z.
  private func pillow(_ u: Float, _ v: Float, radius: Float, rgba: Pixel = (255, 255, 255, 255)) -> Corner {
    let n = SIMD3<Float>(u * 2 - 1, v * 2 - 1, 0) * 0.5 + SIMD3(0, 0, -0.7)
    return Corner(normal: simd_normalize(n), uv: SIMD3(u, v, radius), rgba: rgba)
  }

  func testKeijiroTubeIsBlackWithAColourTintedSpecularAndPinchesWithATravellingWave() throws {
    // Colour reaches the surface only through the specular term (the material's _Color is black).
    let catalog = try T.catalog()
    let red = try render("KeijiroTube", catalog, time: 0.5, half: 5) { u, v in pillow(u, v, radius: 0, rgba: (255, 0, 0, 255)) }
    // The middle of the quad, where the surface faces the eye (the Fresnel term turns every colour white at grazing angles).
    let centre = (48 ..< 80).flatMap { y in (48 ..< 80).map { red[y * 128 + $0] } }
    let m = mean(centre)
    XCTAssertGreaterThan(m.x, 0.1, "a red stroke has a red specular sheen")
    XCTAssertGreaterThan(m.x, 100 * max(m.y, m.z), "and no diffuse colour of any other hue")

    // Vertex stage: the surface is pulled in by `pulse * radius` where sin(u - _Time.z) crests. A white material shows the shape.
    let white = try self.variant("KeijiroTube", colors: ["Color": [1, 1, 1, 1]])
    func coverage(_ t: Float, _ audio: AudioReactivity = .off) throws -> Int {
      lit(try render("KeijiroTube", white, time: t, audio: audio, half: 5) { u, v in pillow(u, v, radius: 3) }, above: 0.02)
    }
    let relaxed = try coverage(0.785)   // sin(u - 2t) < 0.5 at every corner: no pulse
    let pinched = try coverage(2.356)   // sin(u - 2t) >= 0.5 at every corner: all four pulled in by the radius
    XCTAssertGreaterThan(relaxed, 128 * 128 / 3)
    XCTAssertLessThan(Double(pinched), Double(relaxed) * 0.7, "the pulse shrinks the surface towards its axis")
    let withAudio = try coverage(2.356, groove)
    XCTAssertEqual(withAudio, pinched, "upstream KeijiroTube has no AUDIO_REACTIVE code")
  }

  // MARK: Lacewing and Marbled Rainbow (StandardSpecular + normal map + alpha test + audio ripple)

  private func wingRoot(_ name: String, catalog: BrushCatalog, alpha: UInt8 = 255, spec: UInt8 = 128,
                        bump: @escaping (Int, Int) -> UInt8 = { _, _ in 128 }) throws -> URL {
    try textureRoot(name, catalog, size: 64, [
      "MainTex": { _, _ in (255, 255, 255, alpha) },
      "BumpMap": { x, y in let h = bump(x, y); return (h, h, h, 255) },
      "SpecTex": { _, _ in (spec, spec, spec, 255) },
    ])
  }

  private func wing(_ name: String, _ catalog: BrushCatalog, textures: URL, t: Float, audio: AudioReactivity = .off,
                    rgba: Pixel = (255, 200, 120, 255), z: Float = 0, half: Float = 5,
                    tangent: SIMD4<Float> = SIMD4(1, 0, 0, 1)) throws -> [SIMD4<Float>] {
    try render(name, catalog, textures: textures, time: t, audio: audio, blend: .cutout, half: half) { u, v in
      Corner(tangent: tangent, uv: SIMD3(u, v, z), rgba: rgba)
    }
  }

  func testWingBrushesAlphaTestAtTheirCutoff() throws {
    let catalog = try T.catalog()
    for name in ["Lacewing", "Marbled Rainbow"] {
      // Lacewing's cutoff is 0.9, Marbled Rainbow's 0.5: tex.a * vertex alpha below it is discarded.
      let opaque = try wingRoot(name, catalog: catalog, alpha: 255)
      XCTAssertGreaterThan(lit(try wing(name, catalog, textures: opaque, t: 0.5)), 128 * 128 / 2, "\(name) opaque")
      XCTAssertEqual(lit(try wing(name, catalog, textures: opaque, t: 0.5, rgba: (255, 200, 120, 90))), 0, "\(name) vertex alpha 0.35")
      let holey = try wingRoot(name, catalog: catalog, alpha: 60)
      XCTAssertEqual(lit(try wing(name, catalog, textures: holey, t: 0.5)), 0, "\(name) texture alpha 0.24")
    }
  }

  func testWingBrushesReadTheirSpecularAndNormalMaps() throws {
    let catalog = try T.catalog()
    for name in ["Lacewing", "Marbled Rainbow"] {
      let base = try wing(name, catalog, textures: try wingRoot(name, catalog: catalog, spec: 0), t: 0.5)
      let bright = try wing(name, catalog, textures: try wingRoot(name, catalog: catalog, spec: 255), t: 0.5)
      XCTAssertGreaterThan(difference(base, bright), 5, "\(name): SpecTex (extra texture 0) tints the specular")
      // A height ramp along u tilts the normal; a flat height field leaves it alone.
      let ramp = try wing(name, catalog, textures: try wingRoot(name, catalog: catalog, bump: { x, _ in UInt8(min(255, x * 4)) }), t: 0.5)
      let flat = try wing(name, catalog, textures: try wingRoot(name, catalog: catalog), t: 0.5)
      XCTAssertGreaterThan(difference(ramp, flat), 20, "\(name): BumpMap (a height field) shades the surface")
    }
  }

  func testLacewingSpecularRainbowScrollsWithTimeAndTheBeat() throws {
    let catalog = try T.catalog()
    let root = try wingRoot("Lacewing", catalog: catalog, spec: 90)
    let a = try wing("Lacewing", catalog, textures: root, t: 0.2)
    XCTAssertEqual(difference(a, try wing("Lacewing", catalog, textures: root, t: 0.2)), 0)
    XCTAssertGreaterThan(difference(a, try wing("Lacewing", catalog, textures: root, t: 2.9)), 10, "scroll = _Time.z")
    // AUDIO_REACTIVE: the scroll follows the accumulated mid beat and the wing glows.
    let t0 = try wing("Lacewing", catalog, textures: root, t: 4.0, audio: groove)
    let t1 = try wing("Lacewing", catalog, textures: root, t: 4.3, audio: groove)
    XCTAssertGreaterThan(difference(t0, try wing("Lacewing", catalog, textures: root, t: 4.0)), 100, "audio on vs off")
    XCTAssertGreaterThan(difference(t0, t1), 5, "the groove moves the pattern")
  }

  func testWingBrushesGlowWithTheMusicAndRippleTheirVertices() throws {
    let catalog = try T.catalog()
    for name in ["Lacewing", "Marbled Rainbow"] {
      let root = try wingRoot(name, catalog: catalog)
      let off = try wing(name, catalog, textures: root, t: 4.0)
      let on = try wing(name, catalog, textures: root, t: 4.0, audio: groove)
      XCTAssertGreaterThan(difference(off, on), 100, "\(name): AUDIO_REACTIVE turns the albedo into emission")
      XCTAssertEqual(difference(on, try wing(name, catalog, textures: root, t: 4.0, audio: groove)), 0, "deterministic")

      // Vertex ripple: strokeWidth = |uv0.z| * 1.2 scales a sin^2 wave along cross(tangent, normal) = +y.
      let silent = try wing(name, catalog, textures: root, t: 4.0, z: 20, half: 3)
      let rippling = try wing(name, catalog, textures: root, t: 4.0, audio: groove, z: 20, half: 3)
      let a = try XCTUnwrap(extent(silent, size: 128)), b = try XCTUnwrap(extent(rippling, size: 128))
      XCTAssertGreaterThan(abs(a.top - b.top) + abs(a.bottom - b.bottom), 6, "\(name): the ribbon edges move with the bass beat")
      // ...and with no stored stroke width (z = 0, what the DistanceUV ribbons these brushes use write) nothing moves.
      let flatOff = try wing(name, catalog, textures: root, t: 4.0, half: 3)
      let flatOn = try wing(name, catalog, textures: root, t: 4.0, audio: groove, half: 3)
      let c = try XCTUnwrap(extent(flatOff, size: 128)), d = try XCTUnwrap(extent(flatOn, size: 128))
      XCTAssertEqual(c.top, d.top, name)
      XCTAssertEqual(c.bottom, d.bottom, name)
    }
  }

  // MARK: Leaky Pen

  func testLeakyPenCutsItsAlphaFromBothMasksAndShadesMatte() throws {
    let catalog = try T.catalog()
    func scene(secondary: UInt8, mainAlpha: UInt8 = 255, vertexAlpha: UInt8 = 255, leftHalfOnly: Bool = false,
               audio: AudioReactivity = .off) throws -> [SIMD4<Float>] {
      let root = try textureRoot("LeakyPen", catalog, size: 64, [
        "MainTex": { x, _ in (255, 255, 255, leftHalfOnly && x >= 32 ? 0 : mainAlpha) },
        "SecondaryTex": { _, _ in (secondary, secondary, secondary, 255) },
      ])
      return try render("LeakyPen", catalog, textures: root, time: 0.5, audio: audio, blend: .cutout, half: 5) { u, v in
        Corner(uv: SIMD3(u, v, 0), rgba: (255, 120, 40, vertexAlpha))
      }
    }
    let solid = try scene(secondary: 255)
    XCTAssertGreaterThan(lit(solid), 128 * 128 * 6 / 10)
    XCTAssertEqual(lit(try scene(secondary: 0)), 0, "SecondaryTex (extra texture 0) is the colour mask: black masks everything")
    XCTAssertEqual(lit(try scene(secondary: 255, vertexAlpha: 100)), 0, "vertex alpha below the cutoff 0.5")
    let half = lit(try scene(secondary: 255, leftHalfOnly: true))
    XCTAssertEqual(Double(half) / Double(lit(solid)), 0.5, accuracy: 0.06, "MainTex alpha is the other mask")
    // No specular and no smoothness: matte, in the stroke colour.
    let m = mean(solid.filter { $0.x + $0.y + $0.z > 0.01 })
    XCTAssertGreaterThan(m.x, m.y * 1.5)
    XCTAssertGreaterThan(m.y, m.z * 1.5)
    XCTAssertEqual(difference(solid, try scene(secondary: 255, audio: groove)), 0, "upstream LeakyPen has no AUDIO_REACTIVE code")
  }

  // MARK: Lofted (Hue Shift)

  func testLoftedHueShiftBlendsTheStrokeColourIntoAHueTowardsBothEnds() throws {
    let catalog = try T.catalog()
    func scene(_ audio: AudioReactivity = .off, t: Float = 0.5) throws -> [SIMD4<Float>] {
      try render("Lofted (Hue Shift)", catalog, time: t, audio: audio, half: 5) { u, v in
        Corner(uv: SIMD3(u, v, 0), rgba: (128, 128, 128, 255))
      }
    }
    let a = try scene()
    func pixel(_ x: Int) -> SIMD4<Float> { a[64 * 128 + x] }
    let middle = pixel(64), edge = pixel(6)   // u = 0.5 and u = 0.05 inside the +-5 dm view
    XCTAssertEqual(middle.x / middle.y, 1, accuracy: 0.15, "grey stroke colour in the middle of the loft")
    // hue06 = r * (5 + r) = 2.75: base rgb (0, 1, 0.75), blended in by pow(|u - 0.5| * 2, 2).
    XCTAssertGreaterThan(edge.y, 4 * edge.x, "towards the end the hue-shifted green-cyan takes over")
    XCTAssertGreaterThan(edge.y, edge.z * 1.05)
    XCTAssertGreaterThan(pixel(121).y, 4 * pixel(121).x, "and at the other end")
    XCTAssertEqual(difference(a, try scene(groove)), 0, "upstream has no AUDIO_REACTIVE code")
    XCTAssertEqual(difference(a, try scene(t: 2.0)), 0, "and no time dependence")
  }

  // MARK: Mylar Tube

  func testMylarTubeSqueezesTowardsItsAxisInTheMiddleOfTheStroke() throws {
    // A strip with three columns; the bottom row's normals point down and the top row's up, radius 2.
    func heights(squeeze: Double?) throws -> (edge: Int, middle: Int) {
      let catalog = try self.variant("MylarTube", floats: squeeze.map { ["SqueezeAmount": $0] } ?? [:], colors: ["Color": [1, 1, 1, 1]])
      let px = try render("MylarTube", catalog, time: 0.5, columns: 2, half: 3) { u, v in
        Corner(normal: simd_normalize(SIMD3<Float>(0, v < 0.5 ? -1 : 1, -0.2)), uv: SIMD3(u, v, 2))
      }
      return (columnHeight(px, size: 128, x: 64 - 28), columnHeight(px, size: 128, x: 64))
    }
    let squeezed = try heights(squeeze: nil)          // material value 0.873
    XCTAssertGreaterThan(squeezed.edge, 30)
    XCTAssertLessThan(Double(squeezed.middle), Double(squeezed.edge) * 0.55, "sin(u pi) * radius * _SqueezeAmount pulls the surface in")
    let free = try heights(squeeze: 0)
    XCTAssertGreaterThan(Double(free.middle), Double(free.edge) * 0.9, "SqueezeAmount is read from the material (float parameter 0)")
  }

  func testMylarTubeRimShimmersThroughTheDiffractionRampAsTimePasses() throws {
    let catalog = try T.catalog()
    // A diffraction ramp that is red on the left and blue on the right; surfaces tilted away from the camera have a rim.
    let ramp = try textureRoot("MylarTube", catalog, size: 64, ["MainTex": { x, _ in (UInt8(255 - x * 4), 60, UInt8(x * 4), 255) }])
    func scene(_ t: Float, texture: URL, audio: AudioReactivity = .off) throws -> [SIMD4<Float>] {
      try render("MylarTube", catalog, textures: texture, time: t, audio: audio, half: 5) { u, v in
        Corner(normal: SIMD3<Float>(0.8, 0, -0.6), uv: SIMD3(u, v, 0), rgba: (255, 255, 255, 255))
      }
    }
    let a = try scene(0.2, texture: ramp)
    XCTAssertGreaterThan(lit(a), 128 * 128 / 2, "the rim emission and the tinted specular light the surface")
    XCTAssertGreaterThan(difference(a, try scene(9.0, texture: ramp)), 30, "the lookup is (rim + _Time.x, rim): the colours drift")
    let black = try textureRoot("MylarTube", catalog, size: 64, ["MainTex": { _, _ in (0, 0, 0, 255) }])
    XCTAssertGreaterThan(difference(a, try scene(0.2, texture: black)), 30, "the diffraction texture is the emission colour")
    XCTAssertEqual(difference(a, try scene(0.2, texture: ramp, audio: groove)), 0, "upstream MylarTube has no AUDIO_REACTIVE code")
  }
}
