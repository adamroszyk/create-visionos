// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// The palette panel's look, in SwiftUI (ADR 0008: "icons and labels are rasterized from SwiftUI via ImageRenderer").
// A CompositorServices space cannot host SwiftUI views, so the panel is drawn once into an image with `ImageRenderer`
// and uploaded as the texture the palette pass draws: native text, SF Symbols and the brush icons, with a
// layout that is exactly `PaletteLayout`'s (panel-local metres), so what you see is what the hand hits.
//
// Only content that changes at human pace is in here (tab, page, selection, colours, undo availability). Hover and
// press highlights, the size knob and the colour tab's field and strip are drawn live by the Metal pass.
//
// One point is half a millimetre: the 140 x 204 mm panel is 280 x 408 pt, rasterized at 4x (8 px per mm).

#if canImport(SwiftUI)
import CoreGraphics
import Foundation
import Metal
import PlumeUI
import SwiftUI

/// UIKit's `UIControl` is in scope on visionOS, so the palette's control type is named through its module.
private typealias Control = PlumeUI.UIControl

/// The words on the panel, translated where they are drawn: labels, brush and scene names stay English in the palette
/// model (they are compared and looked up by those names), and the app's String Catalog carries their translations.
/// Outside the app (the `plume-render` CLI, tests) there is no catalog and the English shows.
func paletteText(_ english: String) -> String {
  english.isEmpty ? english : Bundle.main.localizedString(forKey: english, value: english, table: nil)
}

@MainActor
public enum PaletteSurfaceRasterizer {
  /// Points per metre of panel (1 pt = 0.5 mm).
  static let pointsPerMeter: CGFloat = 2000
  /// Raster scale: 8 pixels per millimetre.
  static let scale: CGFloat = 4

  /// The panel as an image (premultiplied alpha, 8 px/mm, row 0 at the top).
  public static func image(for spec: PaletteSurfaceSpec, icon: @escaping (UUID) -> CGImage?) -> CGImage? {
    let renderer = ImageRenderer(content: PaletteSurfaceView(spec: spec, icon: icon))
    renderer.scale = scale
    renderer.isOpaque = false
    return renderer.cgImage
  }

  /// Renders the panel and uploads it as a mipmapped rgba8 texture (the palette shader undoes the premultiplication).
  /// The blit that builds the mip chain is committed before this returns, ahead of any frame that uses the texture.
  public static func texture(for spec: PaletteSurfaceSpec, icon: @escaping (UUID) -> CGImage?,
                             device: MTLDevice, queue: MTLCommandQueue) -> MTLTexture? {
    guard let image = image(for: spec, icon: icon) else { return nil }
    return upload(image, device: device, queue: queue, label: "Plume.Palette.panel.\(spec.revision)")
  }

  /// A floating label (page title or hover name tag) as a texture, with its size in metres. `title` draws the larger,
  /// lighter page-title style; otherwise a dark name tag.
  public static func label(_ text: String, title: Bool, device: MTLDevice, queue: MTLCommandQueue)
    -> (texture: MTLTexture, size: SIMD2<Float>)? {
    let view = PaletteLabelView(text: text, title: title)
    let renderer = ImageRenderer(content: view)
    renderer.scale = scale
    renderer.isOpaque = false
    guard let image = renderer.cgImage,
          let texture = upload(image, device: device, queue: queue, label: "Plume.Palette.label") else { return nil }
    let metres = SIMD2(Float(image.width), Float(image.height)) / Float(pointsPerMeter * scale)
    return (texture, metres)
  }

  static func upload(_ image: CGImage, device: MTLDevice, queue: MTLCommandQueue, label: String) -> MTLTexture? {
    let w = image.width, h = image.height
    guard w > 0, h > 0, let space = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
    var bytes = [UInt8](repeating: 0, count: w * h * 4)
    let drawn = bytes.withUnsafeMutableBytes { p -> Bool in
      guard let ctx = CGContext(data: p.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                space: space,
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue)
      else { return false }
      ctx.clear(CGRect(x: 0, y: 0, width: w, height: h))
      ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
      return true
    }
    guard drawn else { return nil }
    let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm, width: w, height: h, mipmapped: true)
    d.usage = .shaderRead
    d.storageMode = .shared
    guard let texture = device.makeTexture(descriptor: d) else { return nil }
    texture.label = label
    bytes.withUnsafeBytes {
      texture.replace(region: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0, withBytes: $0.baseAddress!, bytesPerRow: w * 4)
    }
    if let cb = queue.makeCommandBuffer(), let blit = cb.makeBlitCommandEncoder() {
      blit.generateMipmaps(for: texture)
      blit.endEncoding()
      cb.commit()
    }
    return texture
  }
}

/// A label beside the panel. Titles are large light type with a soft shadow (Tilt Brush floats each page's name beside
/// its panel); name tags are a dark pill, so they read over passthrough and bright skies alike.
struct PaletteLabelView: View {
  let text: String
  let title: Bool

  var body: some View {
    if title {
      Text(text)
        .font(.system(size: 26, weight: .light, design: .rounded))
        .foregroundStyle(Color.white.opacity(0.95))
        .shadow(color: .black.opacity(0.55), radius: 3)
        .padding(.horizontal, 4)
        .padding(.vertical, 2)
        .fixedSize()
    } else {
      Text(text)
        .font(.system(size: 15, weight: .semibold, design: .rounded))
        .foregroundStyle(Color.white)
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(Capsule().fill(Color(.sRGB, red: 0.07, green: 0.07, blue: 0.09, opacity: 0.92)))
        .overlay(Capsule().strokeBorder(Color.white.opacity(0.25), lineWidth: 1))
        .fixedSize()
    }
  }
}

struct PaletteSurfaceView: View {
  let spec: PaletteSurfaceSpec
  let icon: (UUID) -> CGImage?

  private static let k = PaletteSurfaceRasterizer.pointsPerMeter
  /// Metres to points, rounded to 0.01 pt: a Float like 0.14 would otherwise make the panel 280.000001 pt wide and the
  /// raster one pixel wider than the texture the renderer expects.
  private func pt(_ meters: Float) -> CGFloat { (CGFloat(meters) * Self.k * 100).rounded() / 100 }

  var body: some View {
    let size = spec.layout.size
    ZStack(alignment: .topLeading) {
      panelBody
      ForEach(spec.layout.controls.filter { $0.kind != .background }) { c in
        content(c)
          .frame(width: pt(c.rect.size.x), height: pt(c.rect.size.y))
          .position(x: pt(c.rect.center.x + size.x / 2), y: pt(size.y / 2 - c.rect.center.y))
      }
      if let readout = brushReadoutCenterY {
        brushReadout
          .frame(width: pt(0.058), height: pt(0.028))
          .position(x: pt(size.x / 2), y: pt(size.y / 2 - readout))
      }
    }
    .frame(width: pt(size.x), height: pt(size.y))
  }

  /// The panel body: dark glass, a touch lighter at the top where a lamp would hit it, and a rim that catches that
  /// light along the upper edge and lets go of it toward the bottom. Opaque enough that the compositor keeps it
  /// crisp over passthrough.
  private var panelBody: some View {
    let shape = RoundedRectangle(cornerRadius: pt(PaletteVisuals.panelCornerRadius), style: .continuous)
    return ZStack {
      shape.fill(LinearGradient(colors: [Color(.sRGB, red: 0.118, green: 0.118, blue: 0.146, opacity: 0.95),
                                         Color(.sRGB, red: 0.062, green: 0.062, blue: 0.080, opacity: 0.95)],
                                startPoint: .top, endPoint: .bottom))
      shape.fill(RadialGradient(colors: [Color.white.opacity(0.075), Color.white.opacity(0)],
                                center: UnitPoint(x: 0.5, y: 0), startRadius: 0, endRadius: pt(0.13)))
      shape.strokeBorder(LinearGradient(colors: [Color.white.opacity(0.36), Color.white.opacity(0.08), Color.white.opacity(0.15)],
                                        startPoint: .top, endPoint: .bottom), lineWidth: 1.5)
    }
  }

  /// A paged grid's chevron row has room between the chevrons: the chosen brush's (or scene's) name and the page dots
  /// go there.
  private var brushReadoutCenterY: Float? {
    guard spec.tab == .brushes || spec.tab == .scene, spec.layout.brushPageCount > 1 || spec.brushSectionTitle != nil,
          let chevron = spec.layout.controls.first(where: { $0.icon == "ui.page.next" }) else { return nil }
    return chevron.rect.center.y
  }

  private var readoutName: String {
    if spec.tab == .scene {
      guard let env = spec.selectedEnvironment else { return paletteText("No scene") }
      return paletteText(spec.layout.controls.first { $0.icon == "env.\(env.uuidString.lowercased())" }?.accessibilityLabel ?? "")
    }
    return paletteText(spec.selectedBrush.flatMap { spec.brushNames[$0] } ?? "")
  }

  private var readoutPage: Int { spec.tab == .scene ? spec.scenePage : spec.brushPage }

  /// With named brush sections the readout is the section (Recent, Paint, ...) and its own pages; otherwise the chosen
  /// name and every page.
  private var readoutSection: String? { spec.tab == .brushes ? spec.brushSectionTitle : nil }

  private var brushReadout: some View {
    VStack(spacing: 4) {
      if let section = readoutSection {
        Text(paletteText(section).uppercased())
          .font(.system(size: 10.5, weight: .bold, design: .rounded))
          .tracking(0.8)
          .foregroundStyle(Color.white.opacity(0.92))
          .lineLimit(1)
          .minimumScaleFactor(0.6)
      }
      Text(readoutName)
        .font(.system(size: readoutSection == nil ? 12 : 10, weight: .semibold, design: .rounded))
        .foregroundStyle(Color.white.opacity(readoutSection == nil ? 0.85 : 0.6))
        .lineLimit(1)
        .minimumScaleFactor(0.7)
      let dots = readoutSection == nil ? spec.layout.brushPageCount : spec.brushSectionPages
      let current = readoutSection == nil ? readoutPage : spec.brushSectionPage
      if dots > 1 && dots <= 12 {
        HStack(spacing: 4) {
          ForEach(0 ..< dots, id: \.self) { i in
            Circle().fill(Color.white.opacity(i == current ? 0.95 : 0.28)).frame(width: 5, height: 5)
          }
        }
      }
    }
  }

  // MARK: Controls

  @ViewBuilder private func content(_ c: Control) -> some View {
    switch c.kind {
    case .tab(let tab): tabView(c, selected: spec.tab == tab)
    case .slider(horizontal: true): sizeTrack(c)
    case .slider, .colorField, .background: Color.clear
    case .button, .toggle: button(c)
    }
  }

  private var corner: CGFloat { pt(PaletteVisuals.buttonCornerRadius) }

  /// A tab button that also says what is set on that page, so the panel shows your brush, colour, tool and scene at a
  /// glance without opening them: the brush's icon in your ink, the ink itself, the tool in hand, the scene's symbol.
  private func tabView(_ c: Control, selected: Bool) -> some View {
    let shape = RoundedRectangle(cornerRadius: corner, style: .continuous)
    let tab: PaletteTab? = { if case .tab(let t) = c.kind { return t } else { return nil } }()
    return VStack(spacing: 2) {
      tabGlyph(tab)
        .frame(width: 22, height: 22)
      Text(paletteText(c.accessibilityLabel))
        .font(.system(size: 9.5, weight: .semibold, design: .rounded))
        .minimumScaleFactor(0.7)
        .lineLimit(1)
        .foregroundStyle(Color.white.opacity(selected ? 0.95 : 0.62))
    }
    .padding(.horizontal, 2)
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    .background(shape.fill(Color.white.opacity(selected ? 0.20 : 0.07)))
    .overlay(shape.strokeBorder(Color.white.opacity(selected ? 0.85 : 0), lineWidth: 2))
  }

  @ViewBuilder private func tabGlyph(_ tab: PaletteTab?) -> some View {
    switch tab {
    case .brushes:
      if let guid = spec.selectedBrush, let image = icon(guid) {
        inkIcon(image).clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
      } else {
        Image(systemName: "paintbrush.pointed.fill").font(.system(size: 16, weight: .semibold)).foregroundStyle(inkTint)
      }
    case .color:
      Circle().fill(inkColor).overlay(Circle().strokeBorder(Color.white.opacity(0.9), lineWidth: 1.5))
    case .tools:
      Image(systemName: Self.symbol(for: toolIcon)).font(.system(size: 16, weight: .semibold)).foregroundStyle(Color.white)
    case .scene:
      Image(systemName: sceneSymbol).font(.system(size: 16, weight: .semibold)).foregroundStyle(Color.white)
    case .none:
      EmptyView()
    }
  }

  private var toolIcon: String {
    switch spec.tool {
    case .erase: return "ui.tool.erase"
    case .dropper: return "ui.tool.dropper"
    case .select: return "ui.tool.select"
    case .scale: return "ui.tool.scale"
    default: return spec.straightEdge ? "ui.tool.straight" : "ui.tool.paint"
    }
  }

  private var sceneSymbol: String {
    guard let env = spec.selectedEnvironment,
          let name = spec.layout.controls.first(where: { $0.icon == "env.\(env.uuidString.lowercased())" })?.accessibilityLabel
    else { return spec.immersive ? "mountain.2.fill" : "eye.fill" }
    return Self.environmentLook(name).symbol
  }

  /// The ink as it is.
  private var inkColor: Color {
    Color(.sRGB, red: Double(spec.color.x), green: Double(spec.color.y), blue: Double(spec.color.z))
  }

  /// The ink made readable on the dark panel: its hue and saturation, never darker than mid value, so a navy or
  /// black ink still shows on the brush icons.
  private var inkTint: Color {
    var hsv = PaletteColor.hsv(fromRGB: SIMD3(spec.color.x, spec.color.y, spec.color.z))
    hsv.z = max(hsv.z, 0.62)
    let c = PaletteColor.rgb(fromHSV: hsv)
    return Color(.sRGB, red: Double(c.x), green: Double(c.y), blue: Double(c.z))
  }

  /// A brush icon (white glyph on black) in the ink: multiplied by it, then screened over the tile so the black drops
  /// out and only the inked glyph shows.
  private func inkIcon(_ image: CGImage) -> some View {
    Image(decorative: image, scale: 1).resizable().interpolation(.high).scaledToFit()
      .colorMultiply(inkTint)
      .blendMode(.screen)
  }

  private func sizeTrack(_ c: Control) -> some View {
    // The knob travels over the track inset by its radius (PaletteVisuals.sliderTravel); the track fills the control.
    Capsule()
      .fill(Color.white.opacity(0.20))
      .frame(height: pt(PaletteVisuals.trackHeight))
      .frame(maxWidth: .infinity, maxHeight: .infinity)
  }

  @ViewBuilder private func button(_ c: Control) -> some View {
    let dim: Double = c.isEnabled ? 1 : 0.32
    if c.icon.hasPrefix("brush.") {
      brushButton(c)
    } else if c.icon.hasPrefix("env.") {
      environmentButton(c)
    } else if c.icon.hasPrefix("ui.swatch.") {
      swatch(c)
    } else {
      let enabledByModel = !(c.icon == "ui.undo" && !spec.canUndo) && !(c.icon == "ui.redo" && !spec.canRedo)
      let selectedTool = isOn(c.icon)
      VStack(spacing: 3) {
        Image(systemName: Self.symbol(for: c.icon))
          .font(.system(size: c.icon.hasPrefix("ui.page") || c.icon == "ui.undo" || c.icon == "ui.redo" ? 22 : 24,
                        weight: .semibold))
        if Self.showsLabel(c.icon) {
          Text(paletteText(c.accessibilityLabel)).font(.system(size: 11, weight: .semibold, design: .rounded)).lineLimit(1)
            .minimumScaleFactor(0.7)
        }
      }
      .foregroundStyle(selectedTool ? Color.black.opacity(0.85) : Color.white)
      .opacity(dim * (enabledByModel ? 1 : 0.38))
      .frame(maxWidth: .infinity, maxHeight: .infinity)
      .background(RoundedRectangle(cornerRadius: corner, style: .continuous)
        .fill(selectedTool ? Color.white.opacity(0.92) : Color.white.opacity(c.isEnabled ? 0.11 : 0.05)))
    }
  }

  /// Whether a tool button or toggle shows as on: the tool in hand, and the drawing aids and view that are on.
  private func isOn(_ icon: String) -> Bool {
    switch icon {
    case "ui.tool.paint": return spec.paintingEnabled && spec.tool == .paint
    case "ui.tool.erase": return spec.tool == .erase
    case "ui.tool.dropper": return spec.tool == .dropper
    case "ui.tool.select": return spec.tool == .select
    case "ui.tool.scale": return spec.tool == .scale
    case "ui.layer.visible": return true
    case "ui.tool.straight": return spec.straightEdge
    case "ui.mirror": return spec.mirror
    case "ui.view.immersive": return spec.immersive
    default: return false
    }
  }

  /// A Scene tile: the environment's colours and a symbol for it, its name underneath.
  private func environmentButton(_ c: Control) -> some View {
    let guid = UUID(uuidString: String(c.icon.dropFirst("env.".count)))
    let selected = guid != nil && guid == spec.selectedEnvironment
    let look = Self.environmentLook(c.accessibilityLabel)
    return ZStack {
      RoundedRectangle(cornerRadius: corner, style: .continuous)
        .fill(LinearGradient(colors: look.colors, startPoint: .top, endPoint: .bottom))
      VStack(spacing: 2) {
        Image(systemName: look.symbol).font(.system(size: 17, weight: .semibold))
        Text(paletteText(c.accessibilityLabel)).font(.system(size: 8.5, weight: .semibold, design: .rounded))
          .lineLimit(1).minimumScaleFactor(0.6).padding(.horizontal, 2)
      }
      .foregroundStyle(look.dark ? Color.black.opacity(0.8) : Color.white)
      if selected {
        RoundedRectangle(cornerRadius: corner, style: .continuous).strokeBorder(Color.white, lineWidth: 3)
      }
    }
    .clipShape(RoundedRectangle(cornerRadius: corner, style: .continuous))
  }

  /// Colours and symbol of a Scene tile, by the environment's name (Tilt Brush's twelve; anything else is neutral).
  static func environmentLook(_ name: String) -> (colors: [Color], symbol: String, dark: Bool) {
    func c(_ r: Double, _ g: Double, _ b: Double) -> Color { Color(.sRGB, red: r, green: g, blue: b) }
    switch name.lowercased() {
    case "standard": return ([c(0.36, 0.38, 0.44), c(0.16, 0.17, 0.20)], "square.grid.3x3", false)
    case "night sky": return ([c(0.08, 0.12, 0.32), c(0.02, 0.03, 0.10)], "moon.stars.fill", false)
    case "space": return ([c(0.20, 0.10, 0.30), c(0.02, 0.01, 0.05)], "sparkles", false)
    case "dress form": return ([c(0.62, 0.55, 0.50), c(0.32, 0.27, 0.24)], "figure.stand", false)
    case "pedestal": return ([c(0.55, 0.56, 0.60), c(0.26, 0.27, 0.30)], "cylinder.fill", false)
    case "snowman": return ([c(0.86, 0.91, 0.98), c(0.62, 0.72, 0.86)], "snowflake", true)
    case "pink lemonade": return ([c(1.00, 0.72, 0.80), c(0.93, 0.45, 0.60)], "cup.and.saucer.fill", true)
    case "pistachio": return ([c(0.78, 0.90, 0.62), c(0.48, 0.68, 0.38)], "leaf.fill", true)
    case "illustrative": return ([c(0.98, 0.95, 0.86), c(0.84, 0.80, 0.70)], "pencil.and.scribble", true)
    case "black": return ([c(0.06, 0.06, 0.07), c(0, 0, 0)], "circle.fill", false)
    case "white": return ([c(1, 1, 1), c(0.86, 0.86, 0.88)], "circle", true)
    case "blue": return ([c(0.30, 0.52, 0.95), c(0.12, 0.26, 0.70)], "circle.fill", false)
    default: return ([c(0.30, 0.30, 0.34), c(0.14, 0.14, 0.16)], "globe", false)
    }
  }

  /// A brush tile shows the brush in your ink, so the page reads as "what comes out of the tip"; the chosen one sits on
  /// a lit tile with a white rim.
  private func brushButton(_ c: Control) -> some View {
    let guid = UUID(uuidString: String(c.icon.dropFirst("brush.".count)))
    let selected = guid != nil && guid == spec.selectedBrush
    let shape = RoundedRectangle(cornerRadius: corner, style: .continuous)
    return ZStack {
      shape.fill(selected ? Color.white.opacity(0.22) : Color.black.opacity(0.30))
      if let guid, let image = icon(guid) {
        inkIcon(image).padding(pt(selected ? 0.0016 : 0.0008))
      } else {
        Text(String(c.accessibilityLabel.prefix(2)))
          .font(.system(size: 16, weight: .bold, design: .rounded)).foregroundStyle(inkTint)
      }
      if selected { shape.strokeBorder(Color.white.opacity(0.95), lineWidth: 2.5) }
    }
    .clipShape(shape)
  }

  private func swatch(_ c: Control) -> some View {
    let index = Int(c.icon.dropFirst("ui.swatch.".count)) ?? 0
    let color = index < spec.swatches.count ? spec.swatches[index] : SIMD4<Float>(0.5, 0.5, 0.5, 1)
    let selected = index < spec.swatches.count && Self.same(color, spec.color)
    return ZStack {
      RoundedRectangle(cornerRadius: corner, style: .continuous).fill(Color.white.opacity(0.08))
      Circle().fill(Color(.sRGB, red: Double(color.x), green: Double(color.y), blue: Double(color.z)))
        .padding(selected ? pt(0.0045) : pt(0.0035))
      if selected { Circle().strokeBorder(Color.white, lineWidth: 2.5).padding(pt(0.0022)) }
    }
  }

  private static func same(_ a: SIMD4<Float>, _ b: SIMD4<Float>) -> Bool {
    abs(a.x - b.x) < 0.006 && abs(a.y - b.y) < 0.006 && abs(a.z - b.z) < 0.006
  }

  static func symbol(for icon: String) -> String {
    switch icon {
    case "ui.undo": return "arrow.uturn.backward"
    case "ui.redo": return "arrow.uturn.forward"
    case "ui.detach": return "pin"
    case "ui.page.prev": return "chevron.left"
    case "ui.page.next": return "chevron.right"
    case "ui.tool.paint": return "paintbrush.pointed.fill"
    case "ui.tool.erase": return "eraser.fill"
    case "ui.tool.select": return "rectangle.dashed"
    case "ui.tool.scale": return "arrow.up.left.and.arrow.down.right"
    case "ui.tool.straight": return "line.diagonal"
    case "ui.tool.dropper": return "eyedropper"
    case "ui.view.immersive": return "mountain.2.fill"
    case "ui.mirror": return "arrow.left.and.right.righttriangle.left.righttriangle.right.fill"
    case "ui.recenter": return "scope"
    case "ui.zoom.in": return "plus.magnifyingglass"
    case "ui.zoom.out": return "minus.magnifyingglass"
    case "ui.zoom.reset": return "arrow.counterclockwise"
    case "ui.save": return "square.and.arrow.down.fill"
    case "ui.sketchbook": return "square.grid.2x2.fill"
    case "ui.duplicate": return "plus.square.on.square"
    case "ui.delete": return "trash"
    case "ui.selectall": return "checkmark.rectangle.stack"
    case "ui.layer.visible": return "eye"
    case "ui.layer.hidden": return "eye.slash"
    case "ui.layer.prev": return "chevron.left"
    case "ui.layer.next": return "chevron.right"
    case "ui.view.passthrough": return "eye.fill"
    case "ui.view.blended": return "circle.lefthalf.filled"
    case "ui.view.environment": return "mountain.2.fill"
    default: return "circle"
    }
  }

  static func showsLabel(_ icon: String) -> Bool {
    switch icon {
    case "ui.undo", "ui.redo", "ui.detach", "ui.page.prev", "ui.page.next", "ui.layer.prev", "ui.layer.next": return false
    default: return true
    }
  }
}
#endif
