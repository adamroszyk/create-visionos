// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// The Lambert family (Diffuse double/single sided, opaque, FlatLit), the width-pinched markers
// (DoubleTaperedMarker, DoubleTaperedFlat), Petal, Blocks, Poly and the fogged unlit cut-outs
// (Unlit, CelVinyl), through the real engine (gap rows BRR-07, BRR-10, BRR-11, BRR-20, BRR-29, RPL-12).

import BrushKit
import Foundation
import Metal
import PlumeMath
import PlumeShaderTypes
import StrokeKit
import TiltFormat
import XCTest
import simd
@testable import PlumeRender

final class DiffuseShaderTests: XCTestCase {
  private typealias T = RenderTestSupport
  private var catalog: BrushCatalog!

  override func setUpWithError() throws { catalog = try T.catalog() }

  // MARK: Helpers

  /// Quad facing the camera like `RenderTestSupport.quad`, with a chosen normal, tangent and winding.
  /// `front: true` winds clockwise on screen (a Unity front face); `false` is the counter-clockwise
  /// winding of `RenderTestSupport.quad`, which upstream culls with `Cull Back`.
  private func quad(brush name: String, blend: BlendPreset = .opaque, rgba: (UInt8, UInt8, UInt8, UInt8) = (255, 255, 255, 255),
                    normal: SIMD3<Float> = SIMD3(0, 0, -1), front: Bool = true, z: Float = 5, half: Float = 6,
                    key: UInt64 = 0) throws -> PackedStroke {
    var bytes: [UInt8] = []
    for (u, v) in [(Float(0), Float(0)), (1, 0), (1, 1), (0, 1)] {
      var vert = PLStrokeVertex()
      vert.position = pl_packed_float3(x: (u * 2 - 1) * half, y: 15 + (v * 2 - 1) * half, z: z)
      vert.normal = pl_packed_float3(x: normal.x, y: normal.y, z: normal.z)
      vert.tangent = pl_packed_float4(x: 1, y: 0, z: 0, w: 1)
      vert.uv0 = pl_packed_float3(x: u, y: v, z: 0)
      vert.color = pl_uchar4(r: rgba.0, g: rgba.1, b: rgba.2, a: rgba.3)
      withUnsafeBytes(of: &vert) { bytes.append(contentsOf: $0) }
    }
    return PackedStroke(key: key, family: .stroke, blend: blend, brush: try T.guid(name, catalog), cullBackfaces: false,
                        vertices: bytes, indices: front ? [0, 2, 1, 0, 3, 2] : [0, 1, 2, 0, 2, 3], vertexCount: 4,
                        boundsMin: SIMD3(-half, 15 - half, z), boundsMax: SIMD3(half, 15 + half, z))
  }

  /// The scene light rig of a test: light 0 white towards the camera (TB room == canvas in the offscreen
  /// scene, the camera looks along +z), nothing else unless asked.
  private func rig(light0: Float = 1, dir0: SIMD3<Float> = SIMD3(0, 0, -1), light1: Float = 0,
                   dir1: SIMD3<Float> = SIMD3(0, 0, -1), ambient: Float = 0,
                   fog: (density: Float, color: Float)? = nil) -> (inout RenderSettings) -> Void {
    return { s in
      s.audio = .off
      s.lighting.light0Dir = SIMD4(dir0, 0)
      s.lighting.light0Color = SIMD4(light0, light0, light0, 0)
      s.lighting.light1Dir = SIMD4(dir1, 0)
      s.lighting.light1Color = SIMD4(light1, light1, light1, 0)
      s.lighting.ambientColor = SIMD4(ambient, ambient, ambient, 1)
      if let fog {
        s.lighting.fogColor = SIMD4(fog.color, fog.color, fog.color, 1)
        s.lighting.fogParams = SIMD4(fog.density, 0, 0, 0)
      }
    }
  }

  private func centre(_ strokes: [PackedStroke], textureRoot: URL? = nil, catalog: BrushCatalog? = nil, size: Int = 64,
                      configure: @escaping (inout RenderSettings) -> Void) throws -> SIMD4<Float> {
    try T.hdrCenter(T.render(strokes, textureRoot: textureRoot, catalog: catalog ?? self.catalog, size: size, configure: configure))
  }

  private func slot(_ name: String) throws -> MaterialSlot {
    try XCTUnwrap(BrushMaterialTable(catalog: catalog).slot(for: try T.guid(name, catalog)), name)
  }

  /// A catalog where the descriptor `name` carries `edit` (the engine builds its material table from it).
  private func catalog(editing name: String, _ edit: (inout BrushDescriptor) -> Void) throws -> BrushCatalog {
    var d = try XCTUnwrap(catalog.descriptor(named: name))
    edit(&d)
    return BrushCatalog(brushes: catalog.brushes.map { $0.guid == d.guid ? d : $0 })
  }

  // MARK: Catalog

  func testEveryShaderOfTheFamilyIsPortedWithTheCullModeUpstreamUses() throws {
    // Shader name: (blend, culling of its only pass). `Cull Back` exactly where the .shader says so.
    let expected: [String: (BlendPreset, PassCull)] = [
      "Brush/DiffuseDoubleSided": (.cutout, .none),
      "Brush/DiffuseSingleSided": (.cutout, .back),
      "Brush/DiffuseOpaqueDoubleSided": (.opaque, .none),
      "Brush/DiffuseOpaqueSingleSided": (.opaque, .back),
      "Brush/FlatLit": (.opaque, .back),
      "Brush/Special/DiffuseNoTextureDoubleSided": (.opaque, .none),
      "Brush/Special/DoubleTaperedMarker": (.opaque, .none),
      "Brush/Special/Petal": (.opaque, .none),
      "Blocks/Basic": (.opaque, .back),
      "Blocks/BlocksGem": (.oneSrcAlpha, .back),
      "Blocks/BlocksGlass": (.oneSrcAlpha, .none),
      "Poly/PbrOpaqueDoubleSided": (.opaque, .none),
      "Poly/PbrBlendDoubleSided": (.alphaBlend, .none),
      "Brush/Special/Unlit": (.cutout, .none),
      "Brush/Special/CelVinyl": (.cutout, .none),
    ]
    for (shader, (blend, cull)) in expected {
      let e = try XCTUnwrap(ShaderCatalog.entry(forShader: shader), shader)
      XCTAssertFalse(e.placeholder, shader)
      XCTAssertEqual(e.blend, blend, shader)
      XCTAssertEqual(e.passes.count, 1, shader)
      XCTAssertNotNil(e.passes[0].fragment, "\(shader) has its own fragment")
      XCTAssertEqual(e.passes[0].cull, cull, "\(shader) culling")
    }
    XCTAssertEqual(Set(ShaderCatalog.entries.filter { $0.value.passes.contains { $0.cull == .back } }.keys).intersection(expected.keys),
                   ["Brush/DiffuseSingleSided", "Brush/DiffuseOpaqueSingleSided", "Brush/FlatLit", "Blocks/Basic", "Blocks/BlocksGem"])
  }

  func testBrushesResolveToThePortedShaders() throws {
    // The pinched markers are no longer the `unlitOpaque` placeholder.
    for name in ["DoubleTaperedMarker", "DoubleTaperedFlat", "Flat", "Lofted", "Spikes", "MatteHull", "Splatter", "TaperedFlat", "Petal"] {
      let s = try slot(name)
      XCTAssertFalse(s.isPlaceholder, name)
      XCTAssertNotEqual(s.passes.first?.fragment, nil, name)
    }
    XCTAssertEqual(try slot("DoubleTaperedMarker").passes, [ProgramPass(vertex: "vs_diffuse_taper", fragment: "fs_doubletaperedmarker")])
    XCTAssertEqual(try slot("DoubleTaperedFlat").passes, [ProgramPass(vertex: "vs_diffuse_taper", fragment: "fs_diffuse")])
    XCTAssertTrue(try slot("DoubleTaperedMarker").isUnlit, "no scene light reaches the marker")
    XCTAssertEqual(try slot("Lofted").passes.first?.cull, .back, "Lofted and Spikes use DiffuseOpaqueSingleSided (Cull Back)")
    XCTAssertEqual(try slot("Spikes").passes.first?.cull, .back)
    XCTAssertEqual(try slot("Flat").passes.first?.cull, PassCull.none, "the current Flat is DiffuseOpaqueDoubleSided")
    XCTAssertEqual(try slot("Petal").uniforms.shininess, 0.01, "the material's Shininess wins")
    let petal = try slot("Petal")
    let f = withUnsafeBytes(of: petal.uniforms.fparams) { Array($0.bindMemory(to: Float.self)) }
    XCTAssertEqual(f[0], 0.01, accuracy: 1e-6, "Petal's Shininess parameter is the material value")
  }

  // MARK: Lambert (BRR-07)

  func testLambertFallsOffWithTheAngleBetweenNormalAndLight() throws {
    // Light 0 straight at the quad, no ambient: the colour is N.L clamped at 0, not the placeholder half-Lambert
    // (which would still show 0.78 at a right angle).
    for degrees: Float in [0, 30, 60, 80, 90, 120] {
      let a = degrees * .pi / 180
      let q = try quad(brush: "Flat", normal: SIMD3(sin(a), 0, -cos(a)))
      let c = try centre([q], configure: rig())
      XCTAssertEqual(c.x, max(0, cos(a)), accuracy: 0.02, "\(degrees) degrees")
      XCTAssertEqual(c.w, 1, accuracy: 0.001)
    }
  }

  func testBothSceneLightsAndTheAmbientAreAddedAndTintedByTheVertexColour() throws {
    let q = try quad(brush: "Flat", rgba: (128, 255, 64, 255))
    let c = try centre([q], configure: rig(light0: 0.3, light1: 0.2, ambient: 0.1))
    XCTAssertEqual(c.x, 0.6 * 128 / 255, accuracy: 0.01)
    XCTAssertEqual(c.y, 0.6, accuracy: 0.01)
    XCTAssertEqual(c.z, 0.6 * 64 / 255, accuracy: 0.01)
    // Light 1 alone (light 0 turned away) still reaches the surface.
    let only1 = try centre([q], configure: rig(light0: 1, dir0: SIMD3(0, 0, 1), light1: 0.5))
    XCTAssertEqual(only1.y, 0.5, accuracy: 0.01)
  }

  func testMaterialColourTintsTheAlbedo() throws {
    let tinted = try catalog(editing: "TaperedFlat") { $0.material.colors["Color"] = [0.5, 0.25, 1, 1] }
    let root = try T.textureRoot(forBrush: "TaperedFlat", catalog: tinted) { _, _ in (255, 255, 255, 255) }
    let c = try centre([try quad(brush: "TaperedFlat", blend: .cutout)], textureRoot: root, catalog: tinted, configure: rig())
    XCTAssertEqual(c.x, 0.5, accuracy: 0.01)
    XCTAssertEqual(c.y, 0.25, accuracy: 0.01)
    XCTAssertEqual(c.z, 1.0, accuracy: 0.01)
  }

  func testMatteHullAndSplatterUseTheSameLambertAsFlat() throws {
    for name in ["MatteHull", "Splatter", "TaperedFlat", "CoarseBristles"] {
      let q = try quad(brush: name, blend: .cutout, normal: SIMD3(sin(0.9), 0, -cos(0.9)))
      let c = try centre([q], configure: rig())
      XCTAssertEqual(c.x, cos(0.9), accuracy: 0.02, name)
    }
  }

  // MARK: Double and single sided (BRR-10, BRR-11, RPL-12)

  func testDoubleSidedShadersFlipTheNormalOnBackFaces() throws {
    // The same normal and the same light: the front face is lit, the back face sees the flipped normal (unlit).
    for name in ["Flat", "TaperedFlat", "DoubleTaperedFlat"] {
      let front = try centre([try quad(brush: name, front: true)], configure: rig())
      let back = try centre([try quad(brush: name, front: false)], configure: rig())
      XCTAssertEqual(front.x, 1, accuracy: 0.02, "\(name) front face")
      XCTAssertEqual(back.x, 0, accuracy: 0.02, "\(name) back face (flipped normal faces away from the light)")
      // Ambient still lights both.
      let backAmbient = try centre([try quad(brush: name, front: false)], configure: rig(ambient: 0.2))
      XCTAssertEqual(backAmbient.x, 0.2, accuracy: 0.02, name)
    }
    // A light on the other side of the surface lights the back face through the flipped normal.
    let lit = try centre([try quad(brush: "Flat", front: false)], configure: rig(dir0: SIMD3(0, 0, 1)))
    XCTAssertEqual(lit.x, 1, accuracy: 0.02)
  }

  func testSingleSidedShadersCullBackFacesAndDoNotFlip() throws {
    for name in ["Lofted", "Spikes"] {
      let front = try centre([try quad(brush: name, front: true)], configure: rig())
      XCTAssertEqual(front.x, 1, accuracy: 0.02, "\(name) front face")
      let backScene = try T.render([try quad(brush: name, front: false)], catalog: catalog, configure: rig())
      XCTAssertEqual(try T.coverage(backScene), 0, accuracy: 0.001, "\(name): Cull Back removes the back face")
    }
    // The double-sided Flat draws both.
    let both = try T.render([try quad(brush: "Flat", front: false)], catalog: catalog, configure: rig(ambient: 0.5))
    XCTAssertGreaterThan(try T.coverage(both), 0.9)
    // DiffuseSingleSided (cut-out, `Cull Back`): the same brush with the single-sided shader loses its back face.
    let single = try catalog(editing: "TaperedFlat") { $0.material.shader = "Brush/DiffuseSingleSided" }
    let root = try T.textureRoot(forBrush: "TaperedFlat", catalog: single) { _, _ in (255, 255, 255, 255) }
    let gone = try T.render([try quad(brush: "TaperedFlat", blend: .cutout, front: false)], textureRoot: root, catalog: single, configure: rig(ambient: 1))
    XCTAssertEqual(try T.coverage(gone), 0, accuracy: 0.001)
    let kept = try centre([try quad(brush: "TaperedFlat", blend: .cutout, front: true)], textureRoot: root, catalog: single, configure: rig())
    XCTAssertEqual(kept.x, 1, accuracy: 0.02)
  }

  /// The real StrokeKit geometry against the culling and flipping above: tubes wind clockwise outwards, so
  /// `Cull Back` keeps the outside of Lofted and Spikes (lit by a light at the camera); reversing the winding shows
  /// the inside, which the outward normals leave dark. Flat ribbons are lit from either side.
  func testRealGeometryWindingAgreesWithCullBackAndTheNormalFlip() throws {
    func centreRed(_ name: String, reversed: Bool, orientation: Quat = .identity) throws -> Float {
      var s = try stroke(name, size: 4, orientation: orientation, catalog: catalog)
      if reversed {
        for i in stride(from: 0, to: s.indices.count, by: 3) { s.indices.swapAt(i + 1, i + 2) }
      }
      let scene = try T.render([s], catalog: catalog, size: 128, configure: rig())
      let (px, w, h) = try T.hdrPixels(scene)
      return px[(h / 2) * w + w / 2].x
    }
    XCTAssertGreaterThan(try centreRed("Lofted", reversed: false), 0.55, "the outside of the square tube faces the light")
    XCTAssertLessThan(try centreRed("Lofted", reversed: true), 0.15, "with the winding reversed Cull Back shows the unlit inside")
    XCTAssertGreaterThan(try centreRed("Spikes", reversed: false), 0.4)
    XCTAssertLessThan(try centreRed("Spikes", reversed: true), 0.15)
    // Double sided: the ribbon is lit whichever side the camera sees, because the normal follows the facing
    // (the pointer turned half way round shows the other side of the strip, a back face with its normal away).
    XCTAssertGreaterThan(try centreRed("Flat", reversed: false), 0.9)
    XCTAssertGreaterThan(try centreRed("Flat", reversed: false, orientation: Quat.angleAxis(degrees: 180, axis: Vec3(0, 1, 0))), 0.9)
  }

  // MARK: Cut-out

  func testCutoutShadersStillDiscardByTextureAlphaTimesVertexAlpha() throws {
    // TaperedFlat (DiffuseDoubleSided, cutoff 0.067): left half transparent.
    let root = try T.textureRoot(forBrush: "TaperedFlat", catalog: catalog) { x, _ in x < 32 ? (255, 255, 255, 0) : (255, 255, 255, 255) }
    let half = try T.render([try quad(brush: "TaperedFlat", blend: .cutout)], textureRoot: root, catalog: catalog, configure: rig(ambient: 1))
    XCTAssertEqual(try T.coverage(half), 0.5, accuracy: 0.06)
    // Vertex alpha thins the stroke through the cutoff: 0.047 is dropped, 0.102 survives.
    let opaque = try T.textureRoot(forBrush: "TaperedFlat", catalog: catalog) { _, _ in (255, 255, 255, 255) }
    let thin = try T.render([try quad(brush: "TaperedFlat", blend: .cutout, rgba: (255, 255, 255, 12))], textureRoot: opaque,
                            catalog: catalog, configure: rig(ambient: 1))
    XCTAssertEqual(try T.coverage(thin), 0, accuracy: 0.001)
    let thick = try T.render([try quad(brush: "TaperedFlat", blend: .cutout, rgba: (255, 255, 255, 26))], textureRoot: opaque,
                             catalog: catalog, configure: rig(ambient: 1))
    XCTAssertEqual(try T.coverage(thick), 1, accuracy: 0.001)
    XCTAssertEqual(try T.hdrCenter(thick).w, 1, accuracy: 0.001, "kept fragments are opaque")
    // The opaque Lambert shaders ignore vertex alpha entirely.
    let flat = try centre([try quad(brush: "Flat", rgba: (255, 255, 255, 10))], configure: rig())
    XCTAssertEqual(flat.x, 1, accuracy: 0.02)
  }

  // MARK: Width pinch (BRR-20)

  /// A straight stroke of `name` along canvas x = -4 ... 4 at y = 15, z = 5 (in front of the camera), generated by
  /// the real StrokeKit brush.
  private func stroke(_ name: String, size: Float = 2, orientation: Quat = .identity, catalog: BrushCatalog) throws -> PackedStroke {
    let d = try XCTUnwrap(catalog.descriptor(named: name))
    let cps = (0 ..< 24).map { i in
      ControlPoint(position: Vec3(-4 + 8 * Float(i) / 23, 15, 5), orientation: orientation, pressure: 1, timestampMs: UInt32(i * 20))
    }
    var r = StrokeRecord(brushIndex: 0, color: SIMD4(1, 0.5, 0.2, 1), brushSize: size, controlPoints: cps)
    r.seed = 7
    var s = try XCTUnwrap(SketchLoader.generate(r, guid: d.guid, catalog: catalog))
    s.key = 1
    return s
  }

  /// Number of lit rows in the image column at fraction `u` of the stroke (x = -4 + 8u canvas decimetres).
  private func litRows(_ pixels: [SIMD4<Float>], width: Int, height: Int, u: Float) -> Int {
    let col = Int(((-4 + 8 * u) / 5 + 1) / 2 * Float(width))
    return (0 ..< height).filter { pixels[$0 * width + col].x > 0.3 }.count
  }

  func testDoubleTaperedMarkerPinchesToAPointAtBothEnds() throws {
    let marker = try stroke("DoubleTaperedMarker", catalog: catalog)
    XCTAssertEqual(marker.family, .strokeOffset, "the geometry carries the offset in uv1")
    let scene = try T.render([marker], catalog: catalog, size: 256) { $0.audio = .off }
    let (px, w, h) = try T.hdrPixels(scene)
    let mid = litRows(px, width: w, height: h, u: 0.5)
    XCTAssertGreaterThan(mid, 12, "the middle of the stroke has width")

    // Control: the same geometry through a shader without the vertex stage (the brush's own width profile, which
    // already grows from nothing at the start of a stroke). The ratio of the two is the pinch.
    let flat = try catalog(editing: "DoubleTaperedMarker") { $0.material.shader = "Brush/Special/Unlit" }
    let plain = try T.render([try stroke("DoubleTaperedMarker", catalog: flat)], catalog: flat, size: 256) { $0.audio = .off }
    let (ppx, pw, ph) = try T.hdrPixels(plain)
    for u: Float in [0.06, 0.25, 0.5, 0.75, 0.94] {
      let pinched = Double(litRows(px, width: w, height: h, u: u)), full = Double(litRows(ppx, width: pw, height: ph, u: u))
      XCTAssertGreaterThan(full, 8, "u = \(u): the unpinched strip is wide enough to measure")
      XCTAssertEqual(pinched / full, sin(Double(u) * Double.pi), accuracy: 0.14, "u = \(u): width follows sin(u * pi)")
    }
    // Both ends are points: a few pixels at most.
    XCTAssertLessThan(Double(litRows(px, width: w, height: h, u: 0.06)), 0.3 * Double(mid))
    XCTAssertLessThan(Double(litRows(px, width: w, height: h, u: 0.94)), 0.3 * Double(mid))
    // The colour is the vertex colour (unlit), alpha 1.
    let c = px[(h / 2) * w + w / 2]
    XCTAssertEqual(c.x, 1, accuracy: 0.01)
    XCTAssertEqual(c.y, 0.5, accuracy: 0.01)
    XCTAssertEqual(c.w, 1, accuracy: 0.001)
  }

  func testDoubleTaperedFlatPinchesAndIsLit() throws {
    let flat = try stroke("DoubleTaperedFlat", catalog: catalog)
    let lit = try T.render([flat], catalog: catalog, size: 256, configure: rig(light0: 0.5, ambient: 0.1))
    let (px, w, h) = try T.hdrPixels(lit)
    let mid = litRows(px, width: w, height: h, u: 0.5)
    XCTAssertGreaterThan(mid, 8)
    XCTAssertLessThan(Double(litRows(px, width: w, height: h, u: 0.06)), 0.4 * Double(mid))
    XCTAssertLessThan(Double(litRows(px, width: w, height: h, u: 0.94)), 0.4 * Double(mid))
    // Lambert: the colour is albedo * (ambient + 0.5 * N.L) with the strip facing the viewer, never the raw vertex colour.
    let c = px[(h / 2) * w + w / 2]
    XCTAssertEqual(c.x, 0.1 + 0.5 * abs(simd_dot(SIMD3<Float>(0, 0, -1), SIMD3<Float>(0, 0, -1))), accuracy: 0.12, "lit by the rig, tinted red")
    XCTAssertEqual(c.y / c.x, 0.5, accuracy: 0.02, "albedo is the vertex colour (1, 0.5, 0.2)")
    XCTAssertEqual(c.z / c.x, 0.2, accuracy: 0.02)
  }

  // MARK: Petal (BRR-10)

  func testPetalFadesTowardsTheCentreLineAndDarkensItsInside() throws {
    // x = 4.5 dm and -4.5 dm on the quad are u = 0.875 and 0.125 (the quad is 6 dm wide on each side of the centre).
    func petal(front: Bool) throws -> (left: SIMD4<Float>, right: SIMD4<Float>) {
      let s = try T.render([try quad(brush: "Petal", front: front)], catalog: catalog, size: 128, configure: rig())
      let (px, w, h) = try T.hdrPixels(s)
      let row = h / 2
      return (px[row * w + Int(Float(w) * 0.05)], px[row * w + Int(Float(w) * 0.95)])
    }
    // 5% and 95% of the image are x = -4.5 and 4.5 dm of the 10 dm view, u = (x / 6 + 1) / 2.
    let uLeft: Float = (-4.5 / 6 + 1) / 2, uRight: Float = (4.5 / 6 + 1) / 2
    let front = try petal(front: true)
    XCTAssertEqual(front.left.x, 1 * (0.6 + 0.4 * uLeft), accuracy: 0.04, "colour * lerp(1, 0.6, 1 - u)")
    XCTAssertEqual(front.right.x, 1 * (0.6 + 0.4 * uRight), accuracy: 0.04)
    XCTAssertGreaterThan(front.right.x, front.left.x + 0.1)
    // Back faces: the same fade times fAO = 0.5 * u, with the unflipped normal (so the same light still reaches it).
    let back = try petal(front: false)
    XCTAssertEqual(back.left.x, front.left.x * 0.5 * uLeft, accuracy: 0.03)
    XCTAssertEqual(back.right.x, front.right.x * 0.5 * uRight, accuracy: 0.03)
    XCTAssertLessThan(back.right.x, 0.5 * front.right.x, "the inside is darker")
  }

  // MARK: Blocks

  func testBlocksGlassAddsToWhatIsBehindItInsteadOfReplacingIt() throws {
    // Blend One SrcAlpha with the final alpha forced to 1 adds the glass to the framebuffer. With no specular
    // colour and no rim the glass adds nothing and the background survives untouched.
    let invisible = try catalog(editing: "BlocksGlass") {
      $0.material.colors["Color"] = [0, 0, 0, 1]
      $0.material.floats["RimIntensity"] = .number(0)
    }
    let background = try T.guid("Marker", invisible)
    func backdrop() -> PackedStroke {
      T.quad(brush: background, blend: .cutout, rgba: (128, 128, 128, 255), z: 6, key: 1)
    }
    func glass(_ cat: BrushCatalog) throws -> PackedStroke {
      var q = try quad(brush: "BlocksGlass", blend: .oneSrcAlpha, key: 2)
      q.brush = try T.guid("BlocksGlass", cat)
      return q
    }
    let behind = try centre([backdrop()], catalog: invisible, configure: rig())
    XCTAssertEqual(behind.x, 128.0 / 255, accuracy: 0.01)
    let through = try centre([backdrop(), try glass(invisible)], catalog: invisible, configure: rig())
    XCTAssertEqual(through.x, behind.x, accuracy: 0.01, "nothing added, nothing removed")
    // The shipped glass (specular = _Color, light straight at it) adds a highlight on top.
    let shiny = try centre([backdrop(), try glass(catalog)], configure: rig())
    XCTAssertGreaterThan(shiny.x, behind.x + 0.05)
    // Back faces are dimmed to a quarter.
    // (A back face of a real mesh has its normal pointing away from the viewer; the shader flips it back.)
    let faceFront = try centre([try quad(brush: "BlocksGlass", blend: .oneSrcAlpha, normal: SIMD3(0, 0, -1), front: true)], configure: rig())
    let faceBack = try centre([try quad(brush: "BlocksGlass", blend: .oneSrcAlpha, normal: SIMD3(0, 0, 1), front: false)], configure: rig())
    XCTAssertGreaterThan(faceFront.x, 0.05)
    XCTAssertEqual(faceBack.x / faceFront.x, 0.25, accuracy: 0.05, "backfaceDimming")
  }

  func testBlocksGemIsCulledBackAndLitBySpecularOnly() throws {
    let front = try centre([try quad(brush: "BlocksGem", blend: .oneSrcAlpha, front: true)], configure: rig())
    XCTAssertGreaterThan(front.x + front.y + front.z, 0.05, "specular and rim light the front face")
    let backScene = try T.render([try quad(brush: "BlocksGem", blend: .oneSrcAlpha, front: false)], catalog: catalog, configure: rig())
    XCTAssertEqual(try T.coverage(backScene), 0, accuracy: 0.001, "Cull Back")
    // No ambient or diffuse term: with the lights off the gem adds nothing except the rim.
    let dark = try centre([try quad(brush: "BlocksGem", blend: .oneSrcAlpha, front: true)], configure: rig(light0: 0, ambient: 1))
    XCTAssertLessThan(dark.x + dark.y + dark.z, 0.2 * 3 * 0.5, "albedo is 0: ambient light does not light a gem")
  }

  func testBlocksBasicIsStandardSpecularWithItsSpecColour() throws {
    let q = try quad(brush: "BlocksBasic")
    let rough = try centre([q], configure: rig())
    // diffuse 1 - 0.196 plus the GGX highlight of a 0.196 specular colour at smoothness 0.2: 0.804 + 0.153.
    XCTAssertEqual(rough.x, 0.957, accuracy: 0.03)
    let off = try catalog(editing: "BlocksBasic") { $0.material.colors["SpecColor"] = [0, 0, 0, 0] }
    let noSpec = try centre([q], catalog: off, configure: rig())
    XCTAssertEqual(noSpec.x, 1, accuracy: 0.02, "without specular the surface is plain Lambert")
    XCTAssertGreaterThan(rough.x, 0.1)
  }

  // MARK: Poly

  func testPbrFollowsMetallicAndRoughnessFactors() throws {
    func pbr(metallic: Float, roughness: Float) throws -> SIMD4<Float> {
      let cat = try catalog(editing: "PbrTemplate") {
        $0.material.floats["MetallicFactor"] = .number(Double(metallic))
        $0.material.floats["RoughnessFactor"] = .number(Double(roughness))
      }
      return try centre([try quad(brush: "PbrTemplate")], catalog: cat, configure: rig())
    }
    // Light, normal and view all aligned. Rough dielectric: 0.779 diffuse + a faint specular; a rough full metal has
    // no diffuse and only specular, so it is much darker.
    let dielectric = try pbr(metallic: 0, roughness: 1)
    XCTAssertEqual(dielectric.x, 0.89, accuracy: 0.04)
    let metal = try pbr(metallic: 1, roughness: 1)
    XCTAssertEqual(metal.x, 0.5, accuracy: 0.05)
    XCTAssertGreaterThan(dielectric.x, metal.x + 0.2)
    // A mirror-like dielectric concentrates the highlight: with the light along the view the peak is much brighter.
    let glossy = try pbr(metallic: 0, roughness: 0.2)
    XCTAssertGreaterThan(glossy.x, 1.2)
    // The default template (Metallic 1, Roughness 1) matches the explicit metal.
    let template = try centre([try quad(brush: "PbrTemplate")], configure: rig())
    XCTAssertEqual(template.x, metal.x, accuracy: 0.01)
    XCTAssertEqual(template.w, 1, accuracy: 0.001)
  }

  func testPbrBlendUsesBaseColourAlphaWithStraightAlphaBlending() throws {
    let half = try catalog(editing: "PbrTransparentTemplate") {
      $0.material.colors["BaseColorFactor"] = [1, 1, 1, 0.5]
      $0.material.floats["MetallicFactor"] = .number(0)
    }
    func backdrop() -> PackedStroke { T.quad(brush: try! T.guid("Marker", half), blend: .cutout, rgba: (0, 0, 0, 255), z: 6, key: 1) }
    var glass = try quad(brush: "PbrTransparentTemplate", blend: .alphaBlend, key: 2)
    glass.brush = try T.guid("PbrTransparentTemplate", half)
    let over = try centre([backdrop(), glass], catalog: half, configure: rig())
    // SrcAlpha / OneMinusSrcAlpha over black: half of the lit colour (0.89 for a rough dielectric).
    XCTAssertEqual(over.x, 0.5 * 0.89, accuracy: 0.05)
    // The opaque template ignores the alpha.
    let opaque = try catalog(editing: "PbrTemplate") {
      $0.material.colors["BaseColorFactor"] = [1, 1, 1, 0.5]
      $0.material.floats["MetallicFactor"] = .number(0)
    }
    let solid = try centre([try quad(brush: "PbrTemplate")], catalog: opaque, configure: rig())
    XCTAssertEqual(solid.x, 0.89, accuracy: 0.04)
  }

  // MARK: FlatLit

  func testFlatLitShadesEachTriangleWithItsOwnNormal() throws {
    // The vertex normals point sideways: the facet normal (from the position derivatives) faces the light instead.
    let q = try quad(brush: "3D Printing Brush", normal: SIMD3(1, 0, 0), front: true)
    let c = try centre([q], configure: rig(ambient: 0))
    XCTAssertEqual(c.x, 1, accuracy: 0.03, "N.L of the triangle normal, albedo 1")
    // A quad tilted about the vertical axis: the facet normal follows the geometry, so the light at the camera
    // darkens it by cos(tilt) regardless of the (wrong) vertex normal.
    let tilt: Float = 0.9
    var bytes: [UInt8] = []
    for (u, v) in [(Float(0), Float(0)), (1, 0), (1, 1), (0, 1)] {
      var vert = PLStrokeVertex()
      let x = (u * 2 - 1) * 2
      vert.position = pl_packed_float3(x: x * cos(tilt), y: 15 + (v * 2 - 1) * 2, z: 5 - x * sin(tilt))   // rotated about y
      vert.normal = pl_packed_float3(x: 0, y: 0, z: -1)
      vert.tangent = pl_packed_float4(x: 1, y: 0, z: 0, w: 1)
      vert.uv0 = pl_packed_float3(x: u, y: v, z: 0)
      vert.color = pl_uchar4(r: 255, g: 255, b: 255, a: 255)
      withUnsafeBytes(of: &vert) { bytes.append(contentsOf: $0) }
    }
    var tilted = q
    tilted.vertices = bytes
    tilted.boundsMin = SIMD3(-2, 13, 3); tilted.boundsMax = SIMD3(2, 17, 7)
    let t = try centre([tilted], configure: rig(ambient: 0))
    XCTAssertEqual(t.x, cos(tilt), accuracy: 0.05, "facet normal, not the vertex normal")
    // Specular is off for the default Metallic 0 and the SH part adds half the ambient.
    let amb = try centre([q], configure: rig(light0: 0, ambient: 0.5))
    XCTAssertEqual(amb.x, 0.25, accuracy: 0.02, "ShadeSH9 * 0.5")
    // Cull Back: the other winding draws nothing.
    let back = try T.render([try quad(brush: "3D Printing Brush", front: false)], catalog: catalog, configure: rig())
    XCTAssertEqual(try T.coverage(back), 0, accuracy: 0.001)
  }

  // MARK: Unlit and CelVinyl

  func testCelVinylCutsAtItsCutoffOfPoint554() throws {
    func coverage(_ alpha: UInt8) throws -> Double {
      let root = try T.textureRoot(forBrush: "CelVinyl", catalog: catalog) { _, _ in (255, 255, 255, alpha) }
      return try T.coverage(T.render([try quad(brush: "CelVinyl", blend: .cutout)], textureRoot: root, catalog: catalog))
    }
    XCTAssertEqual(try coverage(140), 0, accuracy: 0.001, "0.549 is below 0.554")
    XCTAssertEqual(try coverage(145), 1, accuracy: 0.001, "0.569 is above it")
    // _Color is declared but never read: a tinted material does not tint the stroke.
    let tinted = try catalog(editing: "CelVinyl") { $0.material.colors["Color"] = [0, 0, 0, 1] }
    let root = try T.textureRoot(forBrush: "CelVinyl", catalog: tinted) { _, _ in (255, 255, 255, 255) }
    let c = try centre([try quad(brush: "CelVinyl", blend: .cutout)], textureRoot: root, catalog: tinted, configure: rig())
    XCTAssertEqual(c.x, 1, accuracy: 0.01)
    XCTAssertEqual(c.w, 1, accuracy: 0.001)
  }

  func testUnlitFogsTheVertexColourBeforeTheTextureAndCelVinylFogsTheTexturedColour() throws {
    // White fog, 50 percent at the quad (0.5 m away): density d gives x = d * 5 * 1.2011224 and f = 1 - 2^(-x^2).
    let density: Float = 1 / (5 * 1.2011224)
    let fog = rig(fog: (density: density, color: 1))
    let grey = 128.0 / 255
    func render(_ name: String) throws -> SIMD4<Float> {
      let root = try T.textureRoot(forBrush: name, catalog: catalog) { _, _ in (128, 128, 128, 255) }
      return try centre([try quad(brush: name, blend: .cutout)], textureRoot: root, configure: fog)
    }
    XCTAssertEqual(try render("Marker").x, Float(grey), accuracy: 0.01, "Unlit: mix(vertex colour 1, fog 1) * texture 0.5")
    XCTAssertEqual(try render("CelVinyl").x, Float(grey + (1 - grey) * 0.5), accuracy: 0.015, "CelVinyl: mix(texture * colour, fog)")
    // No fog in the environment: both are the plain textured colour again.
    XCTAssertEqual(try render("Marker").x, try { () -> Float in
      let root = try T.textureRoot(forBrush: "Marker", catalog: catalog) { _, _ in (128, 128, 128, 255) }
      return try centre([try quad(brush: "Marker", blend: .cutout)], textureRoot: root, configure: rig(fog: (density: 0, color: 1))).x
    }(), accuracy: 0.01)
  }

  func testLitShadersFadeIntoTheSceneFog() throws {
    let density: Float = 1 / (5 * 1.2011224)   // 50 percent at the quad
    let q = try quad(brush: "Flat", rgba: (255, 0, 0, 255))
    let foggy = try centre([q], configure: rig(fog: (density: density, color: 1)))
    XCTAssertEqual(foggy.x, 1, accuracy: 0.01)
    XCTAssertEqual(foggy.y, 0.5, accuracy: 0.02, "half way to the white fog")
    let clear = try centre([q], configure: rig())
    XCTAssertEqual(clear.y, 0, accuracy: 0.01)
  }

  func testDoubleTaperedMarkerFogsTowardsTheFogColour() throws {
    let density: Float = 1 / (5 * 1.2011224)
    let q = try quad(brush: "DoubleTaperedMarker", rgba: (255, 0, 0, 255))
    let c = try centre([q], configure: rig(fog: (density: density, color: 1)))
    XCTAssertEqual(c.y, 0.5, accuracy: 0.02)
    XCTAssertEqual(c.w, 1, accuracy: 0.001)
  }

  // MARK: Pipelines

  func testEveryPipelineOfTheFamilyBuildsForEveryVertexFamily() throws {
    let rd = try RenderDevice()
    let cache = PipelineCache(rd, vertexMaterial: true)
    for (shader, entry) in ShaderCatalog.entries where entry.passes.contains(where: { ($0.vertex ?? "").hasPrefix("vs_diffuse") || $0.vertex == "vs_blocks_gem" }) {
      for pass in entry.passes {
        for family in VertexFamily.allCases {
          for amplified in [false, true] {
            let key = PipelineCache.BrushKey(family: family, blend: pass.blend ?? entry.blend, vertexFunction: pass.vertex,
                                             fragmentFunction: pass.fragment, amplified: amplified, viewCount: amplified ? 2 : 1,
                                             depthFormat: .depth32Float)
            XCTAssertNoThrow(try cache.brushPipeline(key), "\(shader) \(family) amplified \(amplified)")
          }
        }
      }
    }
  }
}
