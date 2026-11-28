// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// The bespoke surface shaders (Shaders/Surface.metal, ShaderCatalog+Surface.swift): Toon and TubeToonInverted
// (two-pass inverted-hull outlines), Faceted, Disco, Hypercolor, WigglyGraphite, DiamondHull and LightWire.
// Everything renders through the real RenderEngine on the Mac GPU; pixel values are read from the HDR scene
// target (before the composite). Tube strokes come from StrokeKit's TubeBrush through SketchLoader, so the
// geometry is the geometry of the app.

import Metal
import XCTest
import BrushKit
import PlumeMath
import PlumeShaderTypes
import StrokeKit
import TiltFormat
@testable import PlumeRender

final class SurfaceShaderTests: XCTestCase {
  private typealias T = RenderTestSupport
  private var catalog: BrushCatalog!

  override func setUpWithError() throws {
    catalog = try T.catalog()
  }

  // MARK: Harness

  /// One engine and one set of strokes, rendered at several frozen times (and with audio on or off).
  private final class Rig {
    let scene: T.Scene
    let size: Int

    init(_ strokes: [PackedStroke], catalog: BrushCatalog, size: Int = 160, clear: SIMD4<Float>? = nil,
         textureRoot: URL = T.brushTextures, bloom: Bool = false) throws {
      var settings = RenderSettings()
      settings.immersion = .full
      settings.fullImmersionDepth = true
      settings.placement = .worldOrigin
      settings.audio = .off
      settings.bloom.enabled = bloom   // BloomTests covers bloom; here the pixels are the material
      if let clear { settings.fullClearColor = clear }
      let rd = try RenderDevice()
      let engine = RenderEngine(renderDevice: rd, settings: settings, textureRoot: textureRoot, catalog: catalog)
      engine.debugShareTransients = true
      let provider = OffscreenViewProvider(device: rd.device, width: size, height: size)
      engine.inbox.post(.resetSketch(boundsMin: .zero, boundsMax: .zero))
      engine.inbox.post(.appendStrokes(strokes))
      var frames = 0
      while (frames < 3 || engine.stats.strokes < strokes.count) && frames < 500 {
        engine.renderOnce(on: provider)
        frames += 1
      }
      scene = T.Scene(rd: rd, engine: engine, provider: provider)
      self.size = size
    }

    /// HDR scene pixels (row 0 = top of the screen) with the shader clock frozen at `time`.
    func pixels(time: Float, audio: Bool = false) throws -> [SIMD4<Float>] {
      scene.engine.inbox.post(.setTimeOverride(time))
      scene.engine.inbox.post(.setAudio(audio ? .synthetic(bpm: 120) : .off))
      for _ in 0 ..< 3 { scene.engine.renderOnce(on: scene.provider) }
      let cb = scene.rd.queue.makeCommandBuffer()!
      cb.commit(); cb.waitUntilCompleted()
      return try T.hdrPixels(scene).pixels
    }

    func at(_ p: [SIMD4<Float>], _ x: Int, _ y: Int) -> SIMD4<Float> { p[y * size + x] }
  }

  private func difference(_ a: [SIMD4<Float>], _ b: [SIMD4<Float>]) -> Float {
    zip(a, b).reduce(0) { $0 + abs($1.0.x - $1.1.x) + abs($1.0.y - $1.1.y) + abs($1.0.z - $1.1.z) }
  }

  private func luma(_ c: SIMD4<Float>) -> Float { c.x + c.y + c.z }

  private let black = SIMD4<Float>(0, 0, 0, 1)

  /// Pixels that differ from the clear colour: the silhouette of whatever was drawn.
  private func covered(_ p: [SIMD4<Float>], clear: SIMD4<Float>) -> [Bool] {
    p.map { abs($0.x - clear.x) + abs($0.y - clear.y) + abs($0.z - clear.z) > 0.02 }
  }

  private func slot(_ brush: String, file: StaticString = #filePath, line: UInt = #line) throws -> MaterialSlot {
    let table = BrushMaterialTable(catalog: catalog)
    return try XCTUnwrap(table.slot(for: try T.guid(brush, catalog)), brush, file: file, line: line)
  }

  /// A real TubeBrush (or any StrokeKit brush) stroke along a straight line, regenerated like a sketch load.
  private func stroke(_ brush: String, color: SIMD4<Float>, size: Float, from a: SIMD3<Float>, to b: SIMD3<Float>,
                      points: Int = 24, guid: UUID? = nil) throws -> [PackedStroke] {
    let id = try guid ?? T.guid(brush, catalog)
    var meta = SketchMetadata()
    meta.brushIndex = [id]
    let cps = (0 ..< points).map { i -> ControlPoint in
      let t = Float(i) / Float(points - 1)
      let p = a + (b - a) * t
      return ControlPoint(position: Vec3(p.x, p.y, p.z), orientation: .identity, pressure: 1, timestampMs: UInt32(i) * 50)
    }
    var record = StrokeRecord(brushIndex: 0, color: color, brushSize: size, controlPoints: cps)
    record.seed = 7
    let doc = TiltDocument(metadata: meta, sketch: SketchBinary(strokes: [record]))
    let loaded = try SketchLoader.load(document: doc, catalog: catalog)
    XCTAssertEqual(loaded.strokes.count, 1, "\(brush) stroke")
    return loaded.strokes
  }

  /// A horizontal tube across the middle of the view (y = 15 dm is eye height, z = 5 dm in front).
  private func tube(_ brush: String, color: SIMD4<Float> = SIMD4(1, 0.5, 0, 1), size: Float = 1.0) throws -> [PackedStroke] {
    try stroke(brush, color: color, size: size, from: SIMD3(-4.5, 15, 5), to: SIMD3(4.5, 15, 5))
  }

  /// `T.quad` with its vertex z replaced (left edge `zLeft`, right edge `zRight`) and optionally reversed winding.
  private func quad(brush: UUID, blend: BlendPreset, rgba: (UInt8, UInt8, UInt8, UInt8) = (255, 255, 255, 255),
                    zLeft: Float = 5, zRight: Float = 5, reversed: Bool = false) -> PackedStroke {
    var q = T.quad(brush: brush, blend: blend, rgba: rgba)
    q.vertices.withUnsafeMutableBytes { raw in
      for (i, z) in [zLeft, zRight, zRight, zLeft].enumerated() {   // corners (0,0) (1,0) (1,1) (0,1)
        raw.storeBytes(of: z, toByteOffset: i * 56 + 8, as: Float.self)
      }
    }
    if reversed { q.indices = [0, 2, 1, 0, 3, 2] }
    return q
  }

  /// T.quad with the winding reversed: its triangles are clockwise on screen, which is a front face in Unity's winding, and its
  /// normal (0, 0, -1) points at the camera, as the geometry of a real stroke does. (T.quad's own triangles are back faces.)
  private func frontQuad(brush: UUID, blend: BlendPreset, rgba: (UInt8, UInt8, UInt8, UInt8) = (255, 255, 255, 255)) -> PackedStroke {
    quad(brush: brush, blend: blend, rgba: rgba, reversed: true)
  }

  /// A faceted sphere of the hull family (40-byte vertices, one normal per face), outward faces are front faces.
  private func hullSphere(brush: UUID, center: SIMD3<Float>, radius: Float, rgba: (UInt8, UInt8, UInt8, UInt8)) -> PackedStroke {
    let phi = (1 + Float(5).squareRoot()) / 2
    var verts: [SIMD3<Float>] = [
      SIMD3(-1, phi, 0), SIMD3(1, phi, 0), SIMD3(-1, -phi, 0), SIMD3(1, -phi, 0),
      SIMD3(0, -1, phi), SIMD3(0, 1, phi), SIMD3(0, -1, -phi), SIMD3(0, 1, -phi),
      SIMD3(phi, 0, -1), SIMD3(phi, 0, 1), SIMD3(-phi, 0, -1), SIMD3(-phi, 0, 1),
    ].map { $0 / ($0 * $0).sum().squareRoot() }
    var faces: [[Int]] = [
      [0, 11, 5], [0, 5, 1], [0, 1, 7], [0, 7, 10], [0, 10, 11], [1, 5, 9], [5, 11, 4], [11, 10, 2], [10, 7, 6], [7, 1, 8],
      [3, 9, 4], [3, 4, 2], [3, 2, 6], [3, 6, 8], [3, 8, 9], [4, 9, 5], [2, 4, 11], [6, 2, 10], [8, 6, 7], [9, 8, 1],
    ]
    // One subdivision: 80 faces.
    var subdivided: [[Int]] = []
    var midpoint: [[Int]: Int] = [:]
    func mid(_ a: Int, _ b: Int) -> Int {
      let key = [min(a, b), max(a, b)]
      if let m = midpoint[key] { return m }
      let p = verts[a] + verts[b]
      verts.append(p / (p * p).sum().squareRoot())
      midpoint[key] = verts.count - 1
      return verts.count - 1
    }
    for f in faces {
      let ab = mid(f[0], f[1]), bc = mid(f[1], f[2]), ca = mid(f[2], f[0])
      subdivided += [[f[0], ab, ca], [f[1], bc, ab], [f[2], ca, bc], [ab, bc, ca]]
    }
    faces = subdivided

    var bytes: [UInt8] = []
    var indices: [UInt32] = []
    for f in faces {
      var tri = f.map { center + verts[$0] * radius }
      let outward = (tri[0] + tri[1] + tri[2]) / 3 - center
      var n = simd_normalize(simd_cross(tri[1] - tri[0], tri[2] - tri[0]))
      // Front faces are the ones whose cross product points at the viewer (Unity's clockwise winding).
      if simd_dot(n, outward) < 0 { tri.swapAt(1, 2); n = -n }
      for p in tri {
        var v = PLHullVertex()
        v.position = pl_packed_float3(x: p.x, y: p.y, z: p.z)
        v.normal = pl_packed_float3(x: n.x, y: n.y, z: n.z)
        v.uv0 = pl_packed_float3(x: 0, y: 0, z: 0)
        v.color = pl_uchar4(r: rgba.0, g: rgba.1, b: rgba.2, a: rgba.3)
        withUnsafeBytes(of: &v) { bytes.append(contentsOf: $0) }
        indices.append(UInt32(indices.count))
      }
    }
    return PackedStroke(family: .hull, blend: .additive, brush: brush, cullBackfaces: false, vertices: bytes, indices: indices,
                        vertexCount: indices.count, boundsMin: center - SIMD3(repeating: radius), boundsMax: center + SIMD3(repeating: radius))
  }

  // MARK: Catalog

  func testEverySurfaceShaderHasARealCatalogEntryWithItsPasses() throws {
    let expected: [(String, [PassCull])] = [
      ("Toon", [.back, .front]), ("TubeToonInverted", [.back, .front]), ("FacetedTube", [.back]), ("Disco", [.back]),
      ("LightWire", [.back]), ("DiamondHull", [.none]), ("WigglyGraphite", [.none]),
    ]
    for (brush, culls) in expected {
      let s = try slot(brush)
      XCTAssertFalse(s.isPlaceholder, brush)
      XCTAssertFalse(s.isFallback, brush)
      XCTAssertEqual(s.passes.map(\.cull), culls, "\(brush): the Cull of each upstream pass")
    }
    // The single-sided variants are `Cull Back`; the double-sided ones `Cull Off`.
    for (shader, cull) in [("Brush/Special/HypercolorSingleSided", PassCull.back), ("Brush/Special/HypercolorDoubleSided", .none),
                           ("Brush/Special/WigglyGraphiteSingleSided", .back), ("Brush/Special/WigglyGraphiteDoubleSided", .none)] {
      let entry = try XCTUnwrap(ShaderCatalog.entry(forShader: shader), shader)
      XCTAssertFalse(entry.placeholder, shader)
      XCTAssertEqual(entry.passes.map(\.cull), [cull], shader)
      XCTAssertEqual(entry.blend, .cutout, shader)
    }
    XCTAssertEqual(try slot("DiamondHull").blend, .additive)
    XCTAssertEqual(try slot("Toon").uniforms.fparams.0.x, 0.005, accuracy: 1e-6, "_OutlineMax")
  }

  // MARK: Toon

  func testToonDrawsABlackOutlineRingAroundTheFill() throws {
    let clear = SIMD4<Float>(0.85, 0.85, 0.85, 1)
    let size = 512
    func column(_ brush: String) throws -> [SIMD4<Float>] {
      let rig = try Rig(try tube(brush, color: SIMD4(1, 0.5, 0.1, 1)), catalog: catalog, size: size, clear: clear)
      let p = try rig.pixels(time: 1)
      return (0 ..< size).map { rig.at(p, size / 2, $0) }
    }
    let toon = try column("Toon")
    // Rows of the fill (orange, not grey, not black) and the black pixels directly outside it.
    let fill = toon.indices.filter { toon[$0].x > 0.3 && toon[$0].x - toon[$0].z > 0.2 }
    let first = try XCTUnwrap(fill.first), last = try XCTUnwrap(fill.last)
    XCTAssertGreaterThan(last - first, 30, "the tube covers a band of the screen")
    for (edge, outside) in [(first, -1), (last, 1)] {
      var rows = 0
      var y = edge + outside
      while y >= 0, y < size, luma(toon[y]) < 0.15 { rows += 1; y += outside }
      XCTAssertGreaterThanOrEqual(rows, 1, "a black outline row sits outside the fill at the \(outside < 0 ? "top" : "bottom") edge")
      XCTAssertLessThanOrEqual(rows, 4, "_OutlineMax clamps the outline to a few pixels (unclamped it would be about 10)")
      XCTAssertEqual(toon[y].x, clear.x, accuracy: 0.01, "and background beyond it")
    }
    // Control: an unlit tube from the same geometry has no black ring.
    let wire = try column("Wire")
    let wireFill = wire.indices.filter { wire[$0].x > 0.3 && wire[$0].x - wire[$0].z > 0.2 }
    XCTAssertGreaterThan(wireFill.count, 30)
    XCTAssertEqual(wire.filter { luma($0) < 0.15 }.count, 0, "Wire has no outline")
  }

  func testToonFillIsBrightenedByTheNormalsUpComponent() throws {
    let clear = SIMD4<Float>(0.5, 0.5, 0.5, 1)
    let rig = try Rig(try tube("Toon", color: SIMD4(0.4, 0.4, 0.4, 1)), catalog: catalog, size: 256, clear: clear)
    let p = try rig.pixels(time: 1)
    let col = (0 ..< 256).map { rig.at(p, 128, $0) }
    let rows = col.indices.filter { abs(col[$0].x - clear.x) > 0.02 && luma(col[$0]) > 0.15 }
    let top = col[try XCTUnwrap(rows.first) + 4].x, bottom = col[try XCTUnwrap(rows.last) - 4].x
    // colour += 0.2 * normal.y: the upper side of the tube (normal.y > 0) is lighter than the lower one.
    XCTAssertGreaterThan(top - bottom, 0.1, "top \(top) bottom \(bottom)")
    XCTAssertEqual(rig.at(p, 128, 128).w, 1, accuracy: 1e-3)
  }

  func testToonBulgesWithTheMusic() throws {
    let clear = SIMD4<Float>(0.85, 0.85, 0.85, 1)
    let rig = try Rig(try tube("Toon"), catalog: catalog, size: 256, clear: clear)
    let plain = try rig.pixels(time: 1.0, audio: false)
    let again = try rig.pixels(time: 1.0, audio: false)
    let music = try rig.pixels(time: 1.0, audio: true)
    XCTAssertEqual(difference(plain, again), 0, "a frozen clock without audio is deterministic")
    let a = covered(plain, clear: clear).filter { $0 }.count
    let b = covered(music, clear: clear).filter { $0 }.count
    XCTAssertNotEqual(a, b, "AUDIO_REACTIVE bulges the tube along its normals with the FFT")
    XCTAssertGreaterThan(difference(plain, music), 20)
  }

  // MARK: TubeToonInverted

  func testTubeToonInvertedIsABlackTubeInsideAColouredHull() throws {
    let clear = SIMD4<Float>(0.5, 0.5, 0.5, 1)
    let size = 512
    let rig = try Rig(try tube("TubeToonInverted", color: SIMD4(1, 0.5, 0.1, 1)), catalog: catalog, size: size, clear: clear)
    let p = try rig.pixels(time: 1)
    let col = (0 ..< size).map { rig.at(p, size / 2, $0) }
    XCTAssertLessThan(luma(col[size / 2]), 0.02, "the tube itself (Cull Back pass) is black")
    let orange = col.indices.filter { col[$0].x > 0.6 && col[$0].x - col[$0].z > 0.3 }
    XCTAssertGreaterThan(orange.count, 2, "the inflated hull (Cull Front pass) shows as a coloured rim")
    XCTAssertLessThan(orange.count, 40, "and only as a rim")
    // The rim is outside the black: black rows lie between the two rims.
    let blackRows = col.indices.filter { luma(col[$0]) < 0.02 }
    XCTAssertGreaterThan(blackRows.count, 20)
    XCTAssertGreaterThan(blackRows.min()!, orange.min()!)
    XCTAssertLessThan(blackRows.max()!, orange.max()!)
  }

  // MARK: Faceted

  func testFacetedColoursEachFaceByItsFlatNormalAndCullsBackFaces() throws {
    let id = try T.guid("FacetedTube", catalog)
    // Plane z = 5 + 0.25 x: normal towards the camera (0.243, 0, -0.970): colour = max(n, 0) = (0.243, 0, 0).
    let tilted = quad(brush: id, blend: .opaque, zLeft: 3.5, zRight: 6.5, reversed: true)
    let rig = try Rig([tilted], catalog: catalog)
    let c = rig.at(try rig.pixels(time: 0), 80, 80)
    XCTAssertEqual(c.x, 0.243, accuracy: 0.03, "red = the +x component of the facet normal, which faces the camera")
    XCTAssertEqual(c.y, 0, accuracy: 0.02)
    XCTAssertEqual(c.z, 0, accuracy: 0.02, "the normal points at the viewer, not away (the blue channel would be 0.97)")
    XCTAssertEqual(c.w, 1, accuracy: 1e-3)

    // Cull Back: the quad whose triangles are counter-clockwise on screen is a back face.
    let hidden = try Rig([quad(brush: id, blend: .opaque, zLeft: 3.5, zRight: 6.5)], catalog: catalog)
    XCTAssertEqual(luma(hidden.at(try hidden.pixels(time: 0), 80, 80)), luma(SIMD4(0.03, 0.03, 0.06, 1)), accuracy: 0.02)
  }

  // MARK: Disco

  func testDiscoWavesMoveTheTubeSurfaceWithTime() throws {
    let clear = SIMD4<Float>(0.5, 0.5, 0.5, 1)
    let rig = try Rig(try tube("Disco", color: SIMD4(0.9, 0.5, 0.2, 1), size: 1.0), catalog: catalog, size: 256, clear: clear)
    let a = try rig.pixels(time: 0.0)
    let a2 = try rig.pixels(time: 0.0)
    let b = try rig.pixels(time: 1.3)
    let music = try rig.pixels(time: 1.3, audio: true)
    XCTAssertEqual(difference(a, a2), 0)
    let ma = covered(a, clear: clear), mb = covered(b, clear: clear), mm = covered(music, clear: clear)
    let moved = zip(ma, mb).filter { $0.0 != $0.1 }.count
    XCTAssertGreaterThan(moved, 60, "the silhouette follows the vertex wave (pow(1 - (sin(_Time.z + ...) + 1), 2) * radius * 0.6)")
    let musical = zip(mb, mm).filter { $0.0 != $0.1 }.count
    XCTAssertGreaterThan(musical, 60, "with AUDIO_REACTIVE the wave runs on the accumulated beat")
    XCTAssertGreaterThan(difference(b, music), 20)
  }

  func testDiscoTubeIsBlackWithColouredSpecularAndAHotSpot() throws {
    let sketch = try SketchLoader.load(url: T.fixtures.appendingPathComponent("PerfTest/Disco.tilt"))
    let rig = try Rig(sketch.strokes, catalog: catalog, size: 256)
    var hot = 0
    for t: Float in [0.5, 1.5, 2.5] {
      hot = max(hot, try rig.pixels(time: t).filter { $0.x > 1.5 || $0.y > 1.5 || $0.z > 1.5 }.count)
    }
    XCTAssertGreaterThan(hot, 0, "facets whose normal points straight up are blown out by the fake disco-ball light")
  }

  // MARK: Hypercolor

  func testHypercolorRainbowShimmersWithTime() throws {
    let id = try T.guid("Hypercolor", catalog)
    // Main texture: red = 0, opaque, so the three sines depend on _Time.z and u only (u = 0.5 in the centre):
    //   t = 0.5: tex = (2.0, 2.96, 1.5)  green leads        t = 2.6: tex = (3.7, 0.0, 3.4)  red and blue lead, green is out
    let root = try T.textureRoot(forBrush: "Hypercolor", catalog: catalog) { _, _ in (0, 0, 0, 255) }
    let rig = try Rig([frontQuad(brush: id, blend: .cutout)], catalog: catalog, size: 128, textureRoot: root)
    func centre(_ t: Float, audio: Bool = false) throws -> SIMD4<Float> { rig.at(try rig.pixels(time: t, audio: audio), 64, 64) }
    let early = try centre(0.5), late = try centre(2.6)
    XCTAssertGreaterThan(early.y, early.x, "green leads at t = 0.5: \(early)")
    XCTAssertGreaterThan(early.y, early.z)
    XCTAssertLessThan(late.y, late.x * 0.5, "green drops out at t = 2.6: \(late)")
    XCTAssertLessThan(late.y, late.z * 0.5)
    XCTAssertEqual(try centre(0.5), early, "frozen time is deterministic")
    let music = try centre(0.5, audio: true)
    XCTAssertGreaterThan(abs(music.x - early.x) + abs(music.y - early.y) + abs(music.z - early.z), 0.05, "AUDIO_REACTIVE runs its own colours")
  }

  func testHypercolorTextureRedIsAPhaseNotAColour() throws {
    let id = try T.guid("Hypercolor", catalog)
    func centre(red: UInt8) throws -> SIMD4<Float> {
      let root = try T.textureRoot(forBrush: "Hypercolor", catalog: catalog) { _, _ in (red, 0, 0, 255) }
      let rig = try Rig([frontQuad(brush: id, blend: .cutout)], catalog: catalog, size: 64, textureRoot: root)
      return rig.at(try rig.pixels(time: 0.5), 32, 32)
    }
    // A different red in the texture moves the three sines by different amounts (x2, x3.3, x4.66): another hue.
    let a = try centre(red: 0), b = try centre(red: 120)
    func share(_ c: SIMD4<Float>) -> Float { c.x / (c.x + c.y + c.z) }
    XCTAssertGreaterThan(abs(share(a) - share(b)), 0.1, "\(a) vs \(b)")
  }

  /// A catalog holding only the single-sided variant (the bundled one resolves it to the double-sided brush that
  /// supersedes it, like a sketch load does), so its own pipeline state can be rendered.
  private func catalogWithOnly(_ guid: String) throws -> (BrushCatalog, UUID) {
    let id = try XCTUnwrap(UUID(uuidString: guid))
    let d = try XCTUnwrap(catalog.brushes.first { $0.guid == id }, guid)
    return (BrushCatalog(brushes: [d]), id)
  }

  func testHypercolorCutsTheTextureAlphaAtTheCutoff() throws {
    let id = try T.guid("Hypercolor", catalog)
    func coverage(alpha: UInt8) throws -> Double {
      let root = try T.textureRoot(forBrush: "Hypercolor", catalog: catalog) { _, _ in (0, 0, 0, alpha) }
      let rig = try Rig([T.quad(brush: id, blend: .cutout)], catalog: catalog, size: 64, clear: black, textureRoot: root)
      let p = try rig.pixels(time: 1)
      return Double(p.filter { luma($0) > 0.02 }.count) / Double(p.count)
    }
    XCTAssertEqual(try coverage(alpha: 100), 0, accuracy: 0.001, "alpha 0.39 < _Cutoff 0.5")
    XCTAssertGreaterThan(try coverage(alpha: 200), 0.9, "alpha 0.78 passes")
  }

  func testSingleSidedVariantsCullBackFacesAndDoubleSidedOnesDoNot() throws {
    for (name, ds, ss) in [("Hypercolor", "dce872c2-7b49-4684-b59b-c45387949c5c", "e8ef32b1-baa8-460a-9c2c-9cf8506794f5"),
                           ("WigglyGraphite", "5347acf0-a8e2-47b6-8346-30c70719d763", "e814fef1-97fd-7194-4a2f-50c2bb918be2")] {
      func coverage(_ guid: String, reversed: Bool) throws -> Double {
        let (cat, id) = try catalogWithOnly(guid)
        let root = try T.textureRoot(forBrush: name, catalog: cat) { _, _ in (255, 255, 255, 255) }
        var q = T.quad(brush: id, blend: .cutout)
        if reversed { q.indices = [0, 2, 1, 0, 3, 2] }
        let rig = try Rig([q], catalog: cat, size: 64, clear: black, textureRoot: root)
        let p = try rig.pixels(time: 1)
        return Double(p.filter { luma($0) > 0.02 }.count) / Double(p.count)
      }
      // T.quad's triangles are counter-clockwise on screen: a back face in Unity's winding.
      XCTAssertGreaterThan(try coverage(ds, reversed: false), 0.9, "\(name) double sided draws both windings")
      XCTAssertGreaterThan(try coverage(ds, reversed: true), 0.9, name)
      XCTAssertEqual(try coverage(ss, reversed: false), 0, accuracy: 0.001, "\(name) single sided culls the back face")
      XCTAssertGreaterThan(try coverage(ss, reversed: true), 0.9, "\(name) single sided draws the front face")
    }
  }

  // MARK: WigglyGraphite

  func testWigglyGraphiteFlipBookStepsTwelveTimesASecond() throws {
    let id = try T.guid("WigglyGraphite", catalog)
    // Alpha is 255 in the left half of the texture (u < 0.5), 0 in the right half.
    let root = try T.textureRoot(forBrush: "WigglyGraphite", catalog: catalog, width: 256, height: 4) { x, _ in
      x < 128 ? (255, 255, 255, 255) : (255, 255, 255, 0)
    }
    let rig = try Rig([T.quad(brush: id, blend: .cutout)], catalog: catalog, size: 200, clear: black, textureRoot: root)
    // Pixel column of quad u: the view sees x in [-5, 5] of the quad's [-6, 6].
    func column(u: Float) -> Int { Int(((12 * u - 1) / 10) * 200) }
    func visible(_ p: [SIMD4<Float>], u: Float) -> Bool { luma(p[100 * 200 + column(u: u)]) > 0.02 }
    // frame = ceil(fmod(t * 12, 6)); the lookup is u' = (u + frame) * 1.1 (repeat wrap).
    let f1 = try rig.pixels(time: 0.01)   // frame 1: visible for u < 0.364 and u > 0.82
    let f1b = try rig.pixels(time: 0.06)  // still frame 1
    let f2 = try rig.pixels(time: 0.10)   // frame 2: visible for u < 0.273 and u > 0.727
    XCTAssertEqual(difference(f1, f1b), 0, "the frame holds for 1/12 s")
    XCTAssertTrue(visible(f1, u: 0.30)); XCTAssertFalse(visible(f1, u: 0.55)); XCTAssertFalse(visible(f1, u: 0.76)); XCTAssertTrue(visible(f1, u: 0.88))
    XCTAssertFalse(visible(f2, u: 0.30)); XCTAssertFalse(visible(f2, u: 0.55)); XCTAssertTrue(visible(f2, u: 0.76)); XCTAssertTrue(visible(f2, u: 0.88))
    XCTAssertGreaterThan(difference(f1, f2), 5, "the next frame is a different image")
    // AUDIO_REACTIVE: the frame follows the beat (ceil(fmod(t * 3 + beat * 3, 6))), not the 12 fps clock.
    var musicDifference: Float = 0
    for t: Float in [0.03, 0.13, 0.23, 0.33] {
      musicDifference = max(musicDifference, difference(try rig.pixels(time: t), try rig.pixels(time: t, audio: true)))
    }
    XCTAssertGreaterThan(musicDifference, 5, "the frame follows the beat, not the clock")
  }

  func testWigglyGraphiteIsLitLikeLambertAndCutsBelowTheCutoff() throws {
    let id = try T.guid("WigglyGraphite", catalog)
    let opaque = try T.textureRoot(forBrush: "WigglyGraphite", catalog: catalog) { _, _ in (255, 255, 255, 255) }
    func centre(_ rgba: (UInt8, UInt8, UInt8, UInt8)) throws -> SIMD4<Float> {
      let rig = try Rig([frontQuad(brush: id, blend: .cutout, rgba: rgba)], catalog: catalog, size: 64, textureRoot: opaque)
      return rig.at(try rig.pixels(time: 1), 32, 32)
    }
    // Albedo = vertex colour, specular 0 and smoothness 0: the result is the vertex colour times the light the scene
    // gives a white surface here, channel by channel (the scene light is not grey), with no highlight and no tint.
    let white = try centre((255, 255, 255, 255)), colour = try centre((200, 100, 50, 255))
    XCTAssertGreaterThan(white.x, 0.2, "the surface is lit")
    XCTAssertEqual(colour.x / white.x, 200.0 / 255, accuracy: 0.01)
    XCTAssertEqual(colour.y / white.y, 100.0 / 255, accuracy: 0.01)
    XCTAssertEqual(colour.z / white.z, 50.0 / 255, accuracy: 0.01)
    let thin = try Rig([frontQuad(brush: id, blend: .cutout, rgba: (200, 100, 50, 100))], catalog: catalog, size: 64, clear: black, textureRoot: opaque)
    XCTAssertEqual(luma(thin.at(try thin.pixels(time: 1), 32, 32)), 0, accuracy: 0.02, "vertex alpha 0.39 < _Cutoff 0.5")
  }

  // MARK: DiamondHull

  func testDiamondHullAddsThinFilmColourThatShiftsWithViewAngleAndTime() throws {
    let id = try T.guid("DiamondHull", catalog)
    let clear = SIMD4<Float>(0.03, 0.03, 0.06, 1)
    let sphere = hullSphere(brush: id, center: SIMD3(0, 15, 5), radius: 3, rgba: (130, 170, 255, 255))
    let rig = try Rig([sphere], catalog: catalog, size: 192)
    let a = try rig.pixels(time: 0)
    let a2 = try rig.pixels(time: 0)
    let b = try rig.pixels(time: 24)   // _Time.x * 0.3 slides the thickness lookup by 0.36
    XCTAssertEqual(difference(a, a2), 0)
    XCTAssertGreaterThan(difference(a, b), 5, "the film phase drifts with _Time.x")
    let lit = covered(a, clear: clear)
    XCTAssertGreaterThan(lit.filter { $0 }.count, 3000, "the hull is drawn")
    XCTAssertEqual(a[0].x, clear.x, accuracy: 1e-3, "additive: untouched pixels keep the background")
    // Colour varies across the hull (rim and facets), and is not just the vertex colour scaled.
    let px = a.indices.filter { lit[$0] }.map { a[$0] }
    let hues = px.map { c -> Float in c.x / max(c.x + c.y + c.z, 1e-3) }
    XCTAssertGreaterThan((hues.max() ?? 0) - (hues.min() ?? 0), 0.08, "red share varies: the film tints by angle")
  }

  // MARK: LightWire

  func testLightWireChaseLightMovesAndBulbsPulseWithTheMusic() throws {
    let rig = try Rig(try stroke("LightWire", color: SIMD4(1, 0.9, 0.7, 1), size: 0.06, from: SIMD3(-4.5, 15, 5), to: SIMD3(4.5, 15, 5)),
                      catalog: catalog, size: 256)
    func bright(_ p: [SIMD4<Float>]) -> [Int] { p.indices.filter { max(p[$0].x, p[$0].y, p[$0].z) > 3 } }
    var seen: [Set<Int>] = []
    for t: Float in [0.3, 0.9, 1.5, 2.1] { seen.append(Set(bright(try rig.pixels(time: t)))) }
    XCTAssertTrue(seen.contains { !$0.isEmpty }, "a bulb is lit (bloomColor makes it HDR)")
    XCTAssertGreaterThan(Set(seen.flatMap { $0 }).count, (seen.map(\.count).max() ?? 0), "the chase light moves along the wire")
    let plain = try rig.pixels(time: 0.9)
    XCTAssertGreaterThan(difference(plain, try rig.pixels(time: 0.9, audio: true)), 1, "AUDIO_REACTIVE: the chase follows the accumulated beat")
  }

  // MARK: Previews

  /// `PLUME_SURFACE_OUT=/some/dir swift test --filter SurfaceShaderTests/testWritePreviewImages` writes the composited frames
  /// (bloom on) of a DiamondHull sphere and a LightWire / Disco / Hypercolor tube, for looking at.
  func testWritePreviewImages() throws {
    guard let dir = ProcessInfo.processInfo.environment["PLUME_SURFACE_OUT"] else { throw XCTSkip("set PLUME_SURFACE_OUT to write preview images") }
    let out = URL(fileURLWithPath: dir, isDirectory: true)
    try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
    func write(_ name: String, _ strokes: [PackedStroke], times: [Float], audio: Bool = false) throws {
      let rig = try Rig(strokes, catalog: catalog, size: 640, bloom: true)
      for t in times {
        _ = try rig.pixels(time: t, audio: audio)
        try rig.scene.provider.writePNG(to: out.appendingPathComponent("\(name)_t\(t)\(audio ? "" : "_noaudio").png"), alpha: .dropped)
      }
    }
    let diamond = try T.guid("DiamondHull", catalog)
    try write("DiamondHullSphere", [hullSphere(brush: diamond, center: SIMD3(0, 15, 5), radius: 3, rgba: (130, 170, 255, 255))], times: [0, 12])
    try write("DiamondHullSphereWarm", [hullSphere(brush: diamond, center: SIMD3(0, 15, 5), radius: 3, rgba: (255, 140, 90, 255))], times: [0, 12])
  }
}
