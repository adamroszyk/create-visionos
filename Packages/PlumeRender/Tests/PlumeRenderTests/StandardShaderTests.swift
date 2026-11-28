// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// Brush/StandardDoubleSided and Brush/StandardSingleSided end to end through the real RenderEngine (the StandardSpecular
// lighting of Ink, OilPaint, WetPaint, ...): the light rig darkens and lights the surface, the specular highlight follows
// the light, a normal map changes the shading, the cut-out discards, the double-sided variant flips the normal of back
// faces and the single-sided one culls them, fog mixes in. Plus the height-map -> normal-map import of `_BumpMap`.

import Metal
import MetalKit
import simd
import XCTest
import BrushKit
import PlumeShaderTypes
import StrokeKit
@testable import PlumeRender

final class StandardShaderTests: XCTestCase {
  private typealias T = RenderTestSupport
  private var catalog: BrushCatalog!
  private var table: BrushMaterialTable!

  // Descriptor GUIDs (brushes.json). Ink and WetPaint are StandardDoubleSided, SquarePaper (an authored RGB normal map,
  // spec colour black) and Ink's single-sided twin are StandardSingleSided.
  private let inkDS = UUID(uuidString: "F5C336CF-5108-4B40-ADE9-C687504385AB")!
  private let inkSS = UUID(uuidString: "C0012095-3FFD-4040-8EE1-FC180D346EAA")!
  private let wetPaintDS = UUID(uuidString: "B67C0E81-CE6D-40A8-AEB0-EF036B081AA3")!
  private let squarePaperSS = UUID(uuidString: "2E03B1BF-3EBD-4609-9D7E-F4CAFADC4DFA")!

  override func setUpWithError() throws {
    catalog = try T.catalog()
    table = BrushMaterialTable(catalog: catalog)
  }

  // MARK: Helpers

  private typealias Texel = (UInt8, UInt8, UInt8, UInt8)
  private static let white: (Int, Int) -> Texel = { _, _ in (255, 255, 255, 255) }

  /// A texture root with synthetic main and/or bump files at the brush's descriptor paths (a missing file is white, a
  /// missing bump file a flat normal).
  private func root(_ brush: UUID, main: ((Int, Int) -> Texel)? = StandardShaderTests.white,
                    bump: ((Int, Int) -> Texel)? = nil) throws -> URL {
    let slot = try XCTUnwrap(table.slot(for: brush))
    let root = T.tempDirectory("standard")
    if let main, let path = slot.textures[.main] { T.writePNG(root.appendingPathComponent(path), width: 64, height: 64, main) }
    if let bump, let path = slot.textures[.bump] { T.writePNG(root.appendingPathComponent(path), width: 64, height: 64, bump) }
    return root
  }

  /// A rig with only the named lights (TB room, directions are towards the light). Ambient, reflection and fog are off
  /// unless given.
  private func rig(light0: SIMD3<Float>? = nil, light1: SIMD3<Float>? = nil, color0: Float = 1, color1: Float = 1,
                   ambient: Float = 0, reflection: Float = 0, fog: (color: SIMD3<Float>, density: Float)? = nil) -> SceneLighting {
    var l = SceneLighting()
    l.light0Dir = SIMD4(simd_normalize(light0 ?? SIMD3(0, 1, 0)), 0)
    l.light0Color = light0 == nil ? .zero : SIMD4(repeating: color0)
    l.light1Dir = SIMD4(simd_normalize(light1 ?? SIMD3(0, 1, 0)), 0)
    l.light1Color = light1 == nil ? .zero : SIMD4(repeating: color1)
    l.ambientColor = SIMD4(repeating: ambient)
    l.reflection = SIMD4(reflection, 0, 0, 0)
    if let fog {
      l.fogColor = SIMD4(fog.color, 1)
      l.fogParams = SIMD4(fog.density, 0, 0, 0)
    } else {
      l.fogColor = .zero
      l.fogParams = .zero
    }
    return l
  }

  /// The test quad with Unity's tangent convention (w = -1 for a normal towards -z) and the requested winding. The default
  /// `RenderTestSupport.quad` winding is counter-clockwise on screen, which is a BACK face (ShaderProgramTests).
  private func quad(_ brush: UUID, front: Bool = true, rgba: (UInt8, UInt8, UInt8, UInt8) = (255, 255, 255, 255)) -> PackedStroke {
    var s = T.quad(brush: brush, blend: .cutout, rgba: rgba)
    s.vertices.withUnsafeMutableBytes { raw in
      for i in 0 ..< 4 { raw.storeBytes(of: Float(-1), toByteOffset: i * 56 + 36, as: Float.self) }
    }
    if front { s.indices = [0, 2, 1, 0, 3, 2] }
    return s
  }

  private func render(_ stroke: PackedStroke, root: URL, lighting: SceneLighting? = nil) throws -> (pixels: [SIMD4<Float>], w: Int, h: Int) {
    let scene = try T.render([stroke], textureRoot: root, catalog: catalog) { s in
      if let lighting { s.lighting = lighting }
    }
    let (p, w, h) = try T.hdrPixels(scene)
    return (p, w, h)
  }

  private func luminance(_ c: SIMD4<Float>) -> Float { 0.299 * c.x + 0.587 * c.y + 0.114 * c.z }

  private func centerLuminance(_ r: (pixels: [SIMD4<Float>], w: Int, h: Int)) -> Float {
    luminance(r.pixels[(r.h / 2) * r.w + r.w / 2])
  }

  private func coverage(_ r: (pixels: [SIMD4<Float>], w: Int, h: Int)) -> Double {
    Double(r.pixels.filter { $0.x + $0.y + $0.z > 0.3 }.count) / Double(r.pixels.count)
  }

  // MARK: Catalog

  func testStandardShadersAreRealAndCullLikeUpstream() throws {
    // Ink's old single-sided guid resolves to the double-sided brush (`m_Supersedes`, looks identical): its slot is DS.
    XCTAssertEqual(table.slot(for: inkSS)?.unityShader, "Brush/StandardDoubleSided")
    for (guid, shader, fragment, cull) in [
      (inkDS, "Brush/StandardDoubleSided", "fs_standard_double", PassCull.none),
      (squarePaperSS, "Brush/StandardSingleSided", "fs_standard_single", PassCull.back),
    ] {
      let slot = try XCTUnwrap(table.slot(for: guid))
      XCTAssertEqual(slot.unityShader, shader)
      XCTAssertFalse(slot.isPlaceholder)
      XCTAssertEqual(slot.passes, [ProgramPass(vertex: "vs_brush_ex", fragment: fragment, cull: cull)])
      XCTAssertEqual(slot.blend, .cutout, "AlphaTest queue: depth is written")
      XCTAssertTrue(slot.isLit && slot.isCutout)
    }
    // Every brush on either shader (the picker's ten and the experimental ones) is ported.
    var count = 0
    for d in catalog.brushes {
      let slot = try XCTUnwrap(table.slot(for: d.guid), d.name)
      guard let shader = slot.unityShader, ["Brush/StandardDoubleSided", "Brush/StandardSingleSided"].contains(shader) else { continue }
      count += 1
      XCTAssertFalse(slot.isPlaceholder, d.name)
      let double = shader == "Brush/StandardDoubleSided"
      XCTAssertEqual(slot.passes.first?.fragment, double ? "fs_standard_double" : "fs_standard_single", d.name)
      XCTAssertEqual(slot.passes.first?.cull, double ? PassCull.none : PassCull.back, d.name)
    }
    XCTAssertGreaterThan(count, 25)
  }

  // MARK: Lighting

  func testLitSurfaceDarkensAwayFromTheLight() throws {
    let r = try root(inkDS)
    func lum(_ toward: SIMD3<Float>) throws -> Float {
      centerLuminance(try render(quad(inkDS), root: r, lighting: rig(light0: toward, ambient: 0.2)))
    }
    let facing = try lum(SIMD3(0, 0, -1)), oblique = try lum(SIMD3(0.866, 0, -0.5))
    let grazing = try lum(SIMD3(1, 0, 0)), behind = try lum(SIMD3(0, 0, 1))
    XCTAssertGreaterThan(facing, oblique + 0.05)
    XCTAssertGreaterThan(oblique, grazing + 0.05)
    XCTAssertGreaterThanOrEqual(grazing, behind - 0.005)
    // A surface turned away from its only light keeps just the ambient (the old half-Lambert left 55 %).
    XCTAssertLessThan(behind, facing * 0.4, "away \(behind) vs facing \(facing)")
    XCTAssertGreaterThan(behind, 0.05, "ambient still lights it")
  }

  func testTheSecondLightAddsDiffuseLight() throws {
    let r = try root(inkDS)
    let none = centerLuminance(try render(quad(inkDS), root: r, lighting: rig(ambient: 0.2)))
    let lit = centerLuminance(try render(quad(inkDS), root: r, lighting: rig(light1: SIMD3(0, 0, -1), ambient: 0.2)))
    let away = centerLuminance(try render(quad(inkDS), root: r, lighting: rig(light1: SIMD3(0, 0, 1), ambient: 0.2)))
    XCTAssertGreaterThan(lit, none + 0.15)
    XCTAssertEqual(away, none, accuracy: 0.01, "light 1 is N.L diffuse: nothing from behind")
  }

  func testSpecularHighlightMovesWithTheLight() throws {
    // WetPaint is glossy (_Shininess 0.85). A flat quad seen by a perspective camera has its highlight where the half vector
    // meets the normal: for a light towards +x at 30 degrees that is on the +x side of the frame (about column 101 of 128).
    let r = try root(wetPaintDS)
    func brightestColumn(_ toward: SIMD3<Float>) throws -> (column: Int, peak: Float, median: Float) {
      let img = try render(quad(wetPaintDS), root: r, lighting: rig(light0: toward))
      var column = [Float](repeating: 0, count: img.w)
      for x in 0 ..< img.w {
        for y in 60 ..< 68 { column[x] += luminance(img.pixels[y * img.w + x]) / 8 }
      }
      let peak = column.max() ?? 0
      return (column.firstIndex(of: peak) ?? 0, peak, column.sorted()[column.count / 2])
    }
    let right = try brightestColumn(SIMD3(0.5, 0, -0.866))
    let left = try brightestColumn(SIMD3(-0.5, 0, -0.866))
    XCTAssertEqual(right.column, 101, accuracy: 10, "highlight of a light towards +x")
    XCTAssertEqual(left.column, 26, accuracy: 10, "highlight of a light towards -x")
    XCTAssertGreaterThan(right.peak, right.median * 1.5, "a real highlight stands out of the diffuse floor")
    XCTAssertGreaterThan(left.peak, left.median * 1.5)
  }

  func testGlossierMaterialsHaveATighterHighlight() throws {
    // WetPaint (smoothness 0.85) versus Ink (0.4) under the same light: the share of the frame close to the peak is smaller.
    func widthNearPeak(_ brush: UUID) throws -> Int {
      let img = try render(quad(brush), root: try root(brush), lighting: rig(light0: SIMD3(0.5, 0, -0.866)))
      let row = (0 ..< img.w).map { luminance(img.pixels[64 * img.w + $0]) }
      let floor = row.sorted()[row.count / 2], peak = row.max() ?? 0
      return row.filter { $0 > floor + (peak - floor) * 0.5 }.count
    }
    XCTAssertLessThan(try widthNearPeak(wetPaintDS), try widthNearPeak(inkDS))
  }

  func testReflectionIntensityBrightensTheSurface() throws {
    let r = try root(wetPaintDS)
    let off = centerLuminance(try render(quad(wetPaintDS), root: r, lighting: rig(ambient: 0.5, reflection: 0)))
    let on = centerLuminance(try render(quad(wetPaintDS), root: r, lighting: rig(ambient: 0.5, reflection: 3)))
    XCTAssertGreaterThan(on, off + 0.02, "the reflection term is part of the shading")
  }

  // MARK: Normal map

  func testNormalMapChangesTheShading() throws {
    // SquarePaper has no specular and an authored RGB normal map, sampled as it is. A uniform map tilted towards +u makes a
    // light on that side brighter and one on the other side darker; flat normals light both sides the same.
    func lum(bump: Texel, toward: SIMD3<Float>) throws -> Float {
      let r = try root(squarePaperSS, bump: { _, _ in bump })
      return centerLuminance(try render(quad(squarePaperSS), root: r, lighting: rig(light0: toward)))
    }
    let flat: Texel = (128, 128, 255, 255)
    let tiltedU: Texel = (200, 128, 255, 255), tiltedV: Texel = (128, 200, 255, 255)
    let plusX = SIMD3<Float>(0.866, 0, -0.5), minusX = SIMD3<Float>(-0.866, 0, -0.5), plusY = SIMD3<Float>(0, 0.866, -0.5)
    let flatPlus = try lum(bump: flat, toward: plusX), flatMinus = try lum(bump: flat, toward: minusX)
    XCTAssertEqual(flatPlus, flatMinus, accuracy: 0.01, "symmetric without a normal map")
    XCTAssertGreaterThan(try lum(bump: tiltedU, toward: plusX), flatPlus + 0.15, "tilted towards the light")
    XCTAssertLessThan(try lum(bump: tiltedU, toward: minusX), flatMinus - 0.15, "tilted away from the light")
    // Green is +v (up on screen): the same tilt along v.
    XCTAssertGreaterThan(try lum(bump: tiltedV, toward: plusY), try lum(bump: flat, toward: plusY) + 0.15)
  }

  func testAMissingBumpMapIsAFlatNormal() throws {
    // Without a bump file the shading is the one of the explicit flat normal (white would tilt the surface 90 degrees).
    let withFile = try root(inkDS, bump: { _, _ in (128, 128, 255, 255) })
    let without = try root(inkDS)
    let lighting = rig(light0: SIMD3(0.5, 0.3, -0.8), ambient: 0.1)
    XCTAssertEqual(centerLuminance(try render(quad(inkDS), root: withFile, lighting: lighting)),
                   centerLuminance(try render(quad(inkDS), root: without, lighting: lighting)), accuracy: 0.01)
  }

  // MARK: Cut-out, faces, fog

  func testCutoutStillDiscardsAndWritesOpaqueColour() throws {
    // Texture alpha: left half transparent. Vertex alpha scales it; Ink's cutoff is 0.5.
    let half = try root(inkDS, main: { x, _ in x < 32 ? (255, 255, 255, 0) : (255, 255, 255, 255) })
    let img = try render(quad(inkDS), root: half, lighting: rig(light0: SIMD3(0, 0, -1), ambient: 0.2))
    let left = img.pixels[(img.h / 2) * img.w + img.w / 4], right = img.pixels[(img.h / 2) * img.w + 3 * img.w / 4]
    XCTAssertLessThan(left.x + left.y + left.z, 0.3, "discarded: the clear colour shows")
    XCTAssertGreaterThan(luminance(right), 0.3)
    XCTAssertEqual(right.w, 1, accuracy: 0.001)
    let thin = try render(quad(inkDS, rgba: (255, 255, 255, 100)), root: try root(inkDS), lighting: rig(light0: SIMD3(0, 0, -1)))
    XCTAssertEqual(coverage(thin), 0, accuracy: 0.001, "vertex alpha 0.39 is below the cutoff")
    let thick = try render(quad(inkDS, rgba: (255, 255, 255, 140)), root: try root(inkDS), lighting: rig(light0: SIMD3(0, 0, -1)))
    XCTAssertEqual(coverage(thick), 1, accuracy: 0.001)
  }

  func testDoubleSidedFlipsTheNormalOfBackFaces() throws {
    // The same vertex normal, the same light: seen from the front it faces the light, seen from the back the shading normal is
    // flipped and faces away from it.
    let r = try root(inkDS)
    let lighting = rig(light0: SIMD3(0, 0, -1), ambient: 0.1)
    let front = centerLuminance(try render(quad(inkDS, front: true), root: r, lighting: lighting))
    let back = centerLuminance(try render(quad(inkDS, front: false), root: r, lighting: lighting))
    XCTAssertGreaterThan(back, 0.02, "double-sided: the back face is drawn")
    XCTAssertGreaterThan(front, back * 3, "front \(front) back \(back)")
  }

  func testSingleSidedCullsTheBackFace() throws {
    let lighting = rig(light0: SIMD3(0, 0, -1), ambient: 0.3)
    let r = try root(squarePaperSS)
    XCTAssertGreaterThan(coverage(try render(quad(squarePaperSS, front: true), root: r, lighting: lighting)), 0.9)
    XCTAssertEqual(coverage(try render(quad(squarePaperSS, front: false), root: r, lighting: lighting)), 0, accuracy: 0.001,
                   "Cull Back hides the face that turns its back to the camera")
    // The double-sided shader draws both.
    let rd = try root(inkDS)
    XCTAssertGreaterThan(coverage(try render(quad(inkDS, front: false), root: rd, lighting: lighting)), 0.9)
  }

  func testFogMixesTowardsTheFogColour() throws {
    let r = try root(inkDS)
    let base = rig(light0: SIMD3(0, 0, -1), ambient: 0.2)
    let clear = try render(quad(inkDS), root: r, lighting: base)
    let thick = try render(quad(inkDS), root: r, lighting: rig(light0: SIMD3(0, 0, -1), ambient: 0.2, fog: (SIMD3(1, 0, 0), 0.5)))
    let c0 = clear.pixels[(clear.h / 2) * clear.w + clear.w / 2], c1 = thick.pixels[(thick.h / 2) * thick.w + thick.w / 2]
    XCTAssertGreaterThan(c0.y, 0.1)
    XCTAssertGreaterThan(c1.x, 0.95, "dense fog: the fog colour")
    XCTAssertLessThan(c1.y, 0.05)
    // Exp2: density 0.1 at 0.5 m (5 Tilt Brush units) mixes 1 - 2^-(0.1 * 5 * 1.2011)^2 = 22 %.
    let mid = try render(quad(inkDS), root: r, lighting: rig(light0: SIMD3(0, 0, -1), ambient: 0.2, fog: (SIMD3(1, 0, 0), 0.1)))
    let c2 = mid.pixels[(mid.h / 2) * mid.w + mid.w / 2]
    let k: Float = 1 - exp2(-powf(0.1 * 5 * 1.2011224, 2))
    XCTAssertEqual(c2.x, c0.x + (1 - c0.x) * k, accuracy: 0.02)
    XCTAssertEqual(c2.y, c0.y * (1 - k), accuracy: 0.02)
  }

  func testBrushGeometryTangentsFollowUnitysConvention() throws {
    // Standard.metal builds the bitangent like Unity's surface shaders: cross(normal, tangent) * tangent.w. For the real brush
    // geometry (Ink fixture) that must be the direction of increasing v, and the tangent the direction of increasing u, or the
    // relief of a normal map would be lit from the wrong side.
    let sketch = try SketchLoader.load(url: T.fixtures.appendingPathComponent("PerfTest/Ink.tilt"))
    var checked = 0, tangentOK = 0, bitangentOK = 0
    for s in sketch.strokes where s.family == .stroke {
      func v(_ i: Int) -> (p: SIMD3<Float>, n: SIMD3<Float>, t: SIMD4<Float>, uv: SIMD2<Float>) {
        s.vertices.withUnsafeBytes { raw in
          let base = i * 56
          func f(_ o: Int) -> Float { raw.loadUnaligned(fromByteOffset: base + o, as: Float.self) }
          return (SIMD3(f(0), f(4), f(8)), SIMD3(f(12), f(16), f(20)), SIMD4(f(24), f(28), f(32), f(36)), SIMD2(f(40), f(44)))
        }
      }
      for tri in stride(from: 0, to: s.indices.count - 2, by: 3) {
        let a = v(Int(s.indices[tri])), b = v(Int(s.indices[tri + 1])), c = v(Int(s.indices[tri + 2]))
        let e1 = b.p - a.p, e2 = c.p - a.p, d1 = b.uv - a.uv, d2 = c.uv - a.uv
        let det = d1.x * d2.y - d2.x * d1.y
        guard abs(det) > 1e-6, simd_length(simd_cross(e1, e2)) > 1e-6 else { continue }
        let dpdu = (e1 * d2.y - e2 * d1.y) / det, dpdv = (e2 * d1.x - e1 * d2.x) / det
        let n = simd_normalize(a.n), t = SIMD3(a.t.x, a.t.y, a.t.z)
        guard simd_length(t) > 0.5, simd_length(dpdu) > 1e-6, simd_length(dpdv) > 1e-6 else { continue }
        let bitangent = simd_cross(n, t) * a.t.w
        checked += 1
        if simd_dot(simd_normalize(t), simd_normalize(dpdu)) > 0 { tangentOK += 1 }
        if simd_dot(simd_normalize(bitangent), simd_normalize(dpdv)) > 0 { bitangentOK += 1 }
      }
    }
    XCTAssertGreaterThan(checked, 200)
    XCTAssertGreaterThan(Double(tangentOK) / Double(checked), 0.95, "tangent points along +u")
    XCTAssertGreaterThan(Double(bitangentOK) / Double(checked), 0.95, "cross(N, T) * w points along +v: \(bitangentOK) of \(checked)")
  }

  // MARK: Normal map import (BRR-09)

  private func library(root: URL? = T.brushTextures) throws -> TextureLibrary {
    TextureLibrary(device: try RenderDevice().device, root: root, storageMode: .shared)
  }

  private func texel(_ t: MTLTexture, _ x: Int, _ y: Int) -> [UInt8] {
    var px = [UInt8](repeating: 0, count: 4)
    t.getBytes(&px, bytesPerRow: 4, from: MTLRegionMake2D(x, y, 1, 1), mipmapLevel: 0)
    return t.pixelFormat == .bgra8Unorm ? [px[2], px[1], px[0], px[3]] : px
  }

  func testRampsBecomeTiltedNormalsInUnitysConvention() {
    let w = 32, h = 32
    // Height rising to the right (+u): the surface slopes up towards +u, so the normal leans to -u: x < 0.5.
    let risingU = (0 ..< w * h).map { Float($0 % w) / Float(w - 1) }
    let a = NormalMapConverter.normalMap(heights: risingU, width: w, height: h, heightScale: 0.5, sobel: true, wrapU: false, wrapV: false)
    let mid = (16 * w + 16) * 4
    XCTAssertLessThan(a[mid], 100)
    XCTAssertEqual(Int(a[mid + 1]), 128, accuracy: 1)
    XCTAssertGreaterThan(a[mid + 2], 200)
    XCTAssertEqual(a[mid + 3], 255)
    // Height rising upwards: image rows run down, so heights fall with the row index; v runs up, so the normal leans to -v.
    let risingV = (0 ..< w * h).map { 1 - Float($0 / w) / Float(h - 1) }
    let b = NormalMapConverter.normalMap(heights: risingV, width: w, height: h, heightScale: 0.5, sobel: false, wrapU: false, wrapV: false)
    XCTAssertEqual(Int(b[mid]), 128, accuracy: 1)
    XCTAssertLessThan(b[mid + 1], 100)
    // Flat stays flat (0.5, 0.5, 1) and the normals are unit length.
    let flat = NormalMapConverter.normalMap(heights: [Float](repeating: 0.3, count: w * h), width: w, height: h, heightScale: 0.1,
                                            sobel: true, wrapU: true, wrapV: true)
    XCTAssertEqual(Array(flat[0 ..< 4]), [128, 128, 255, 255])
    for i in stride(from: 0, to: a.count, by: 4) {
      let n = SIMD3(Float(a[i]), Float(a[i + 1]), Float(a[i + 2])) / 255 * 2 - 1
      XCTAssertEqual(simd_length(n), 1, accuracy: 0.02)
    }
  }

  func testHeightScaleControlsTheTiltAndWrapClosesTheSeam() {
    let w = 32, h = 8
    let ramp = (0 ..< w * h).map { Float($0 % w) / Float(w - 1) }
    func tilt(_ scale: Float, wrap: Bool, x: Int = 16) -> Int {
      let m = NormalMapConverter.normalMap(heights: ramp, width: w, height: h, heightScale: scale, sobel: true, wrapU: wrap, wrapV: wrap)
      return 128 - Int(m[(4 * w + x) * 4])
    }
    XCTAssertGreaterThan(tilt(0.1, wrap: false), tilt(0.05, wrap: false) + 5, "a larger heightScale tilts more")
    // At the first column a repeating texture sees the last column's height (the ramp's top): a huge downhill gradient.
    XCTAssertLessThan(tilt(0.05, wrap: true, x: 0), 0, "wrapped: the seam is a step down")
    XCTAssertGreaterThan(tilt(0.05, wrap: false, x: 0), 0, "clamped: the ramp continues")
  }

  func testShippedHeightMapsAreConvertedAndAuthoredNormalMapsAreNot() throws {
    let lib = try library()
    let ink = try XCTUnwrap(table.slot(for: inkDS)?.textures[.bump])
    XCTAssertEqual(TextureImportTable.settings(forPath: ink).normalMap, .heightMap(heightScale: 0.089, sobel: true))
    let t = lib.texture(path: ink)
    XCTAssertNotEqual(t.width, 1)
    // A grey height map has r = g = b; the converted map is a bluish tangent-space normal map: mostly z, xy around 0.5.
    var sum = SIMD3<Float>(0, 0, 0), n = 0
    for y in stride(from: 0, to: t.height, by: 37) {
      for x in stride(from: 0, to: t.width, by: 41) {
        let p = texel(t, x, y)
        sum += SIMD3(Float(p[0]), Float(p[1]), Float(p[2])); n += 1
      }
    }
    let mean = sum / Float(n)
    XCTAssertEqual(mean.x, 128, accuracy: 8)
    XCTAssertEqual(mean.y, 128, accuracy: 8)
    XCTAssertGreaterThan(mean.z, 200, "normals point mostly out of the surface")

    // SquarePaper's normal map is authored (convertToNormalMap 0): the file's texels are used as they are.
    let sq = try XCTUnwrap(table.slot(for: squarePaperSS)?.textures[.bump])
    XCTAssertEqual(TextureImportTable.settings(forPath: sq).normalMap, .normalMap)
    let raw = lib.texture(path: sq)
    let ref = try MTKTextureLoaderForTests.load(root: T.brushTextures, path: sq, device: lib.white.device)
    for (x, y) in [(5, 5), (700, 100), (1500, 200)] {
      XCTAssertEqual(texel(raw, x, y), texel(ref, x, y), "authored normal map texel (\(x), \(y))")
    }
  }

  func testTheConvertedTextureReachesTheGPUByteForByte() throws {
    // A synthetic height map under an Ink path goes through the table, the CPU conversion, MTKTextureLoader and mip allocation:
    // level 0 must hold exactly the converter's bytes (no colour management, no premultiplication).
    let root = T.tempDirectory("convert")
    let path = "Ink-00000000-1111-2222-3333-444444444444/BumpMap.png"
    let w = 64, h = 32
    func height(_ x: Int, _ y: Int) -> UInt8 { UInt8((x * 7 + y * 13 + (x / 8 + y / 8) % 2 * 90) % 256) }
    T.writePNG(root.appendingPathComponent(path), width: w, height: h) { x, y in (height(x, y), height(x, y), height(x, y), 255) }
    guard case .heightMap(let scale, let sobel)? = TextureImportTable.settings(forPath: path).normalMap else { return XCTFail("Ink has a height map entry") }
    let wrap = TextureImportTable.settings(forPath: path).sampler
    let heights = (0 ..< w * h).map { Float(height($0 % w, $0 / w)) / 255 }
    let expected = NormalMapConverter.normalMap(heights: heights, width: w, height: h, heightScale: scale, sobel: sobel,
                                                wrapU: wrap.wrapU != .clamp, wrapV: wrap.wrapV != .clamp)
    let t = try library(root: root).texture(path: path)
    XCTAssertEqual(t.width, w); XCTAssertEqual(t.height, h)
    XCTAssertGreaterThan(t.mipmapLevelCount, 1)
    for (x, y) in [(0, 0), (5, 3), (31, 16), (63, 31), (40, 9)] {
      let got = texel(t, x, y), want = Array(expected[(y * w + x) * 4 ..< (y * w + x) * 4 + 4])
      for k in 0 ..< 4 { XCTAssertEqual(Int(got[k]), Int(want[k]), accuracy: 1, "texel (\(x), \(y)) channel \(k)") }
    }
  }

  func testEveryStandardBumpMapHasAnImportDecisionAndOthersStayRaw() throws {
    // Every BumpMap.png a Standard-shader brush reads is in the import table; the bump maps of other shaders (Hypercolor's
    // own fragment derives its normal from the raw height) are left as authored.
    var standardKeys = Set<String>(), otherKeys = Set<String>()
    for d in catalog.brushes {
      guard let p = d.material.textures["BumpMap"], let key = TextureImportTable.key(forPath: p) else { continue }
      if ["Brush/StandardDoubleSided", "Brush/StandardSingleSided"].contains(d.material.shader ?? "") {
        standardKeys.insert(key)
        XCTAssertNotNil(TextureImportTable.settings(forPath: p).normalMap, "\(key) has no normal-map import entry")
      } else {
        otherKeys.insert(key)
        XCTAssertNil(TextureImportTable.settings(forPath: p).normalMap, "\(key): its shader reads the raw height")
      }
    }
    XCTAssertGreaterThan(standardKeys.count, 20)
    XCTAssertTrue(otherKeys.contains("Hypercolor/BumpMap"))
    for key in TextureImportTable.normalMaps.keys { XCTAssertTrue(standardKeys.contains(key), "\(key) is in the table but no Standard brush has it") }
    for key in TextureImportTable.unconvertedHeightMaps.keys { XCTAssertTrue(otherKeys.contains(key), key) }
    XCTAssertNil(TextureImportTable.settings(forPath: "Ink-00000000-1111-2222-3333-444444444444/MainTex.png").normalMap)
  }

  func testAMissingBumpFileIsAFlatNormalTexture() throws {
    let lib = try library(root: T.tempDirectory("empty"))
    XCTAssertTrue(lib.texture(path: "Ink-00000000-1111-2222-3333-444444444444/BumpMap.png") === lib.flatNormal)
    XCTAssertTrue(lib.texture(path: "Ink-00000000-1111-2222-3333-444444444444/MainTex.png") === lib.white)
  }
}

/// A plain MTKTextureLoader read of a texture file (gamma data), the reference for "loaded as authored".
private enum MTKTextureLoaderForTests {
  static func load(root: URL, path: String, device: MTLDevice) throws -> MTLTexture {
    let loader = MTKTextureLoader(device: device)
    return try loader.newTexture(URL: root.appendingPathComponent(path), options: [
      .SRGB: false, .generateMipmaps: false, .allocateMipmaps: false,
      .textureUsage: MTLTextureUsage.shaderRead.rawValue, .textureStorageMode: MTLStorageMode.shared.rawValue,
    ])
  }
}
