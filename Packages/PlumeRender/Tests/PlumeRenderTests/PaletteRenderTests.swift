// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// The hand palette's render pass on the Mac GPU: quads in the right place, drawn over the composite with depth
// (strokes in front hide it), alpha where the compositor needs it, and the SwiftUI panel texture.

import BrushKit
import CoreGraphics
import Metal
import PlumeMath
import PlumeShaderTypes
import PlumeUI
import XCTest
@testable import PlumeRender

final class PaletteRenderTests: XCTestCase {
  private typealias T = RenderTestSupport

  final class Source: PaletteDrawSource {
    var data: PaletteDrawData?
    func paletteDrawData() -> PaletteDrawData? { data }
  }

  func layout(tab: PaletteTab = .brushes) -> PaletteLayout {
    var input = PaletteLayoutInput()
    input.tab = tab
    input.brushes = (0 ..< 20).map { (UUID(), "Brush \($0)") }
    input.swatches = 6
    return PaletteLayout.build(input, tuning: PaletteTuning())
  }

  func scene(z: Float = -0.3, alpha: Float = 1, tab: PaletteTab = .brushes, hover: Int? = nil, pressed: Int? = nil,
             cursor: PaletteScene.Cursor? = nil) -> PaletteScene {
    PaletteScene(pose: TrTransform.TR(Vec3(0, 1.5, z), .identity), alpha: alpha, layout: layout(tab: tab), surfaceRevision: 1,
                 tab: tab, hover: hover, pressed: pressed, sizeKnob: 0.4, hsv: SIMD3(0.6, 0.8, 0.9), cursor: cursor,
                 interactive: true)
  }

  // MARK: Quads

  func testQuadsAreWholeFiniteAndLieOnThePanelPlane() {
    let verts = PaletteQuads.vertices(for: scene(), hasSurface: true)
    XCTAssertEqual(verts.count % 6, 0, "six vertices per quad")
    XCTAssertGreaterThan(verts.count, 12)
    for v in verts {
      XCTAssertTrue(v.position.x.isFinite && v.position.y.isFinite && v.position.z.isFinite)
      XCTAssertTrue(v.color.w >= 0 && v.color.w <= 1)
    }
    // The first quad is the panel texture: 140 x 204 mm around (0, 1.5, -0.3) (four rows of tools).
    let panel = verts.prefix(6)
    XCTAssertEqual(Float(PLPalTexture.rawValue), panel.first!.params.x)
    XCTAssertEqual(panel.map { $0.position.x }.max()!, 0.07, accuracy: 1e-4)
    XCTAssertEqual(panel.map { $0.position.y }.max()!, 1.5 + 0.102, accuracy: 1e-4)
    XCTAssertTrue(panel.allSatisfy { abs($0.position.z - -0.3) < 1e-5 })
    // Uv runs 0...1 with v = 0 at the top.
    let top = panel.filter { abs($0.position.y - (1.5 + 0.102)) < 1e-4 }
    XCTAssertTrue(top.allSatisfy { $0.uv.y == 0 })
  }

  func testWithoutASurfaceThePanelIsADarkCard() {
    let verts = PaletteQuads.vertices(for: scene(), hasSurface: false)
    XCTAssertEqual(Float(PLPalSolid.rawValue), verts.first!.params.x)
    XCTAssertEqual(verts.first!.color.w, 0.94, accuracy: 1e-5, "opaque enough that the compositor shows it")
  }

  func testHoverAndPressAddHighlights() throws {
    let base = PaletteQuads.vertices(for: scene(), hasSurface: true).count
    let l = layout()
    let button = try XCTUnwrap(l.controls.first { $0.kind == .button && $0.isEnabled })
    let hovered = PaletteQuads.vertices(for: scene(hover: button.id), hasSurface: true)
    let pressed = PaletteQuads.vertices(for: scene(pressed: button.id), hasSurface: true)
    XCTAssertEqual(hovered.count, base + 6)
    XCTAssertEqual(pressed.count, base + 6)
    // A highlight sits in front of the panel, on the control.
    let h = hovered.filter { abs($0.position.z - (-0.3 + PaletteQuads.zHighlight)) < 1e-6 }
    XCTAssertEqual(h.count, 6, "one highlight quad, in front of the panel")
    XCTAssertEqual(h.map(\.position.x).reduce(0, +) / 6, button.rect.center.x, accuracy: 2e-3)
    XCTAssertEqual(h.map(\.position.y).reduce(0, +) / 6, 1.5 + button.rect.center.y, accuracy: 2e-3)
    // The cursor ring and, when pressing, a dot.
    let cursor = PaletteScene.Cursor(local: button.rect.center, depth: 0.02, pressing: false)
    XCTAssertEqual(PaletteQuads.vertices(for: scene(cursor: cursor), hasSurface: true).count, base + 6)
  }

  func testTheColourTabDrawsTheFieldAndTheHueStrip() {
    let verts = PaletteQuads.vertices(for: scene(tab: .color), hasSurface: true)
    let modes = Set(verts.map { UInt32($0.params.x) })
    XCTAssertTrue(modes.contains(PLPalField.rawValue))
    XCTAssertTrue(modes.contains(PLPalHue.rawValue))
    XCTAssertTrue(modes.contains(PLPalRing.rawValue), "the field's knob")
    XCTAssertEqual(verts.first { $0.params.x == Float(PLPalField.rawValue) }!.extra.x, 0.6, accuracy: 1e-5, "hue of the field")
    // The brushes tab draws neither.
    let brushes = Set(PaletteQuads.vertices(for: scene(tab: .brushes), hasSurface: true).map { UInt32($0.params.x) })
    XCTAssertFalse(brushes.contains(PLPalField.rawValue))
  }

  func testFadeScalesEveryQuadsAlpha() {
    let full = PaletteQuads.vertices(for: scene(alpha: 1), hasSurface: true)
    let half = PaletteQuads.vertices(for: scene(alpha: 0.5), hasSurface: true)
    XCTAssertEqual(full.count, half.count)
    for (a, b) in zip(full, half) { XCTAssertEqual(b.color.w, a.color.w * 0.5, accuracy: 1e-5) }
  }

  func testNearlyInvisiblePalettesDrawOnlyThePanel() {
    XCTAssertEqual(PaletteQuads.vertices(for: scene(alpha: 0.005, hover: 5), hasSurface: true).count, 6)
  }

  // MARK: Pixels

  /// Pixel (BGRA) of the provider's colour texture.
  func pixel(_ p: OffscreenViewProvider, _ x: Int, _ y: Int) -> (b: Int, g: Int, r: Int, a: Int) {
    let px = p.rawBytes()
    let i = (y * p.colorTexture.width + x) * 4
    return (Int(px[i]), Int(px[i + 1]), Int(px[i + 2]), Int(px[i + 3]))
  }

  /// Renders the palette (and optionally a white wall at z = -0.5 m) and returns the offscreen target.
  private func render(_ scene: PaletteScene, surface: MTLTexture? = nil, wall: Bool, immersion: ImmersionMode = .full) throws
    -> (T.Scene, Source) {
    let strokes = wall ? [T.quad(brush: nil)] : []
    let s = try T.render(strokes, immersion: immersion, size: Self.size)
    let source = Source()
    source.data = PaletteDrawData(scene: scene, surface: surface)
    s.engine.inbox.post(.setPaletteSource(source))
    for _ in 0 ..< 3 { s.engine.renderOnce(on: s.provider) }
    let cb = s.rd.queue.makeCommandBuffer()!
    cb.commit(); cb.waitUntilCompleted()
    return (s, source)
  }

  static let size = 512
  /// 512 px, 90 degrees, head at (0, 1.5, 0): a point (x, y, -d) lands on (256 + 256 x / d, 256 + 256 (1.5 - y) / d).
  func px(_ x: Float, _ y: Float, d: Float) -> (Int, Int) {
    let h = Float(Self.size) / 2
    return (Int(h + h * x / d), Int(h + h * (1.5 - y) / d))
  }

  /// A point in the panel's margin: 4.5 mm in from the left edge, halfway up (no control is within 8 mm of the edge).
  var marginPoint: (x: Float, y: Float) { (-0.0655, 1.5) }

  func testThePanelIsDrawnOverTheScene() throws {
    let (s, _) = try render(scene(z: -0.3), wall: true)
    // 4 mm inside the panel's top-left corner: body colour, not the white wall behind.
    let (x, y) = px(marginPoint.x, marginPoint.y, d: 0.3)
    let inside = pixel(s.provider, x, y)
    XCTAssertLessThan(inside.r, 90, "dark panel body (94% opaque: a little of the wall shows through)")
    let (ox, oy) = px(0.2, 1.5, d: 0.3)
    XCTAssertGreaterThan(pixel(s.provider, ox, oy).r, 200, "the wall around it is untouched")
  }

  func testAStrokeInFrontOfThePanelHidesIt() throws {
    // The wall is at 0.5 m; a panel at 0.7 m is behind it and must not show.
    let (s, _) = try render(scene(z: -0.7), wall: true)
    let (x, y) = px(marginPoint.x, marginPoint.y, d: 0.7)
    XCTAssertGreaterThan(pixel(s.provider, x, y).r, 200, "the palette is behind the wall")
  }

  func testMixedImmersionGivesThePanelAlphaAndNothingElse() throws {
    let (s, _) = try render(scene(z: -0.3), wall: false, immersion: .mixed)
    let (x, y) = px(marginPoint.x, marginPoint.y, d: 0.3)
    XCTAssertGreaterThan(pixel(s.provider, x, y).a, 230, "the panel body is opaque enough for valid depth")
    let (ox, oy) = px(0.2, 1.5, d: 0.3)
    XCTAssertEqual(pixel(s.provider, ox, oy).a, 0, "no alpha, so passthrough shows around it")
  }

  func testFadingPaletteIsTranslucent() throws {
    let (s, _) = try render(scene(z: -0.3, alpha: 0.5), wall: false, immersion: .mixed)
    let (x, y) = px(marginPoint.x, marginPoint.y, d: 0.3)
    let a = pixel(s.provider, x, y).a
    XCTAssertEqual(Double(a), 0.5 * 0.94 * 255, accuracy: 12)
  }

  func testHighlightLightensTheControlUnderTheFingertip() throws {
    let l = layout()
    let button = try XCTUnwrap(l.controls.first { $0.kind == .button && $0.isEnabled })
    let (plain, _) = try render(scene(z: -0.3), wall: false)
    let (lit, _) = try render(scene(z: -0.3, hover: button.id), wall: false)
    // Just inside the button's corner, away from the icon: the highlight lightens it.
    let (x, y) = px(button.rect.center.x - button.rect.size.x * 0.42, 1.5 + button.rect.center.y + button.rect.size.y * 0.42, d: 0.3)
    XCTAssertGreaterThan(pixel(lit.provider, x, y).r, pixel(plain.provider, x, y).r + 10)
  }

  #if canImport(SwiftUI)
  // MARK: The SwiftUI panel

  @MainActor
  func testThePanelTextureRendersFromSwiftUIAndDrawsOnTheQuad() throws {
    let rd = try RenderDevice()
    var spec = PaletteSurfaceSpec(revision: 7, layout: layout(), tab: .brushes, selectedBrush: nil,
                                  color: SIMD4(0.2, 0.2, 0.9, 1), swatches: [], canUndo: true, canRedo: false,
                                  paintingEnabled: true, brushNames: [:])
    spec.brushPage = 0
    let image = try XCTUnwrap(PaletteSurfaceRasterizer.image(for: spec, icon: { _ in nil }))
    XCTAssertEqual(image.width, 1120, "8 px per mm over 140 mm")
    XCTAssertEqual(image.height, 1632)
    let texture = try XCTUnwrap(PaletteSurfaceRasterizer.texture(for: spec, icon: { _ in nil }, device: rd.device, queue: rd.queue))
    XCTAssertEqual(texture.mipmapLevelCount, Int(log2(Double(1632))) + 1)
    rd.queue.makeCommandBuffer().map { $0.commit(); $0.waitUntilCompleted() }

    // Corner of the panel: transparent outside the rounded rectangle, body inside.
    var corner = [UInt8](repeating: 0, count: 4), body = [UInt8](repeating: 0, count: 4)
    texture.getBytes(&corner, bytesPerRow: 4, from: MTLRegionMake2D(0, 0, 1, 1), mipmapLevel: 0)
    texture.getBytes(&body, bytesPerRow: 4, from: MTLRegionMake2D(560, 12, 1, 1), mipmapLevel: 0)
    XCTAssertEqual(corner[3], 0, "outside the rounded corner")
    XCTAssertGreaterThan(body[3], 200, "the body is opaque enough")
  }
  #endif
}
