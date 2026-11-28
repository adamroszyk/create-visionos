// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// `plume-render --palette out.png`: the hand palette drawn offscreen on the Mac GPU through the real renderer pass,
// with the panel texture rasterized from the real SwiftUI view. Lets the palette's look be checked without a headset.
//
//   plume-render --palette out.png [--tab brushes|color|tools] [--page N] [--hover N] [--press N] [--cursor]
//                                  [--size 0.5] [--hsv h,s,v] [--left-handed] [--large] [--mixed] [--checker]
//                                  [--textures DIR] [--no-surface] [--fade 1] [--motion SECONDS]
//
//   --hover N / --press N   highlight the Nth control of the layout (see the list printed on stdout)
//   --cursor                a fingertip ring over the hovered or pressed control
//   --no-surface            skip the SwiftUI texture (the plain card the palette shows before the app delivers one)
//   --motion SECONDS        the frame this long after the palette showed (or was hovered / pressed): the panel's
//                           spring, the eased glow, with the same `PaletteMotion` the headset runs

import BrushKit
import CoreGraphics
import Foundation
import ImageIO
import Metal
import PlumeMath
import PlumeRender
import PlumeUI

private final class DemoSource: PaletteDrawSource {
  var data: PaletteDrawData?
  func paletteDrawData() -> PaletteDrawData? { data }
}

/// Quick colours as the app lists them.
private let demoSwatches: [SIMD4<Float>] = [
  SIMD4(1.00, 1.00, 1.00, 1), SIMD4(1.00, 0.25, 0.25, 1), SIMD4(1.00, 0.60, 0.15, 1),
  SIMD4(1.00, 0.90, 0.20, 1), SIMD4(0.30, 0.90, 0.35, 1), SIMD4(0.20, 0.85, 1.00, 1),
  SIMD4(0.25, 0.40, 1.00, 1), SIMD4(0.65, 0.35, 1.00, 1), SIMD4(1.00, 0.45, 0.85, 1),
]

@MainActor
func paletteDemo(_ rest: [String]) throws {
  var args = rest
  guard !args.isEmpty else { usage() }
  let output = URL(fileURLWithPath: args.removeFirst())
  var tab = PaletteTab.brushes, page = 1
  var hover: Int?, press: Int?, cursor = false
  var size: Float = 0.5
  var hsv: SIMD3<Float>?
  var leftHanded = false, large = false, mixed = false, checker = false, noSurface = false
  var fade: Float = 1
  var motionTime: Double?
  var textures: URL?
  while !args.isEmpty {
    switch args.removeFirst() {
    case "--tab":
      let name = args.isEmpty ? "" : args.removeFirst()
      tab = ["brushes": .brushes, "color": .color, "tools": .tools][name] ?? .brushes
    case "--page": page = Int(args.isEmpty ? "" : args.removeFirst()) ?? page
    case "--hover": hover = Int(args.isEmpty ? "" : args.removeFirst())
    case "--press": press = Int(args.isEmpty ? "" : args.removeFirst())
    case "--cursor": cursor = true
    case "--size": size = Float(args.isEmpty ? "" : args.removeFirst()) ?? size
    case "--hsv":
      let c = (args.isEmpty ? "" : args.removeFirst()).split(separator: ",").compactMap { Float($0) }
      if c.count == 3 { hsv = SIMD3(c[0], c[1], c[2]) }
    case "--left-handed": leftHanded = true
    case "--large": large = true
    case "--mixed": mixed = true
    case "--checker": checker = true
    case "--no-surface": noSurface = true
    case "--fade": fade = Float(args.isEmpty ? "" : args.removeFirst()) ?? 1
    case "--motion": motionTime = Double(args.isEmpty ? "" : args.removeFirst())
    case "--textures": textures = args.isEmpty ? nil : URL(fileURLWithPath: args.removeFirst(), isDirectory: true)
    default: usage()
    }
  }

  let catalog = try BrushCatalog.bundled()
  let brushes = catalog.appBrushes(experimental: false)
  var model = PaletteModelState()
  // The app's pages (BrushKit.PaletteOrder), with nothing painted yet so no Recent page.
  let sections = PaletteOrder.sections(brushes, recent: [])
  let listed = sections.flatMap(\.brushes)
  model.brushes = listed.map { PaletteBrush(guid: $0.guid, name: $0.displayName) }
  model.brushSections = sections.map { PaletteBrushSection(title: $0.title, count: $0.brushes.count) }
  model.selectedBrush = BrushDefaults.brushGuid
  model.color = BrushDefaults.color
  model.size01 = size
  model.canUndo = true
  model.swatches = demoSwatches
  model.leftHanded = leftHanded
  model.largeTargets = large
  model.unavailable = [.setTool(.erase), .toggleMirror, .recenter, .setImmersion(.passthrough), .setImmersion(.blended),
                       .setImmersion(.environment), .setPaletteAttachment(.pinned)]
  var system = PaletteSystem()
  system.setModel(model)
  system.show(tab: tab, brushPage: page - 1)
  let layout = system.layout
  for c in layout.controls {
    print(String(format: "%2d  %@ %@", c.id, "\(c.kind)".padding(toLength: 22, withPad: " ", startingAt: 0), c.accessibilityLabel))
  }

  let rd = try RenderDevice(textureRoot: textures)
  var settings = RenderSettings()
  settings.immersion = mixed ? .mixed : .full
  settings.bloom.enabled = false
  settings.placement = .worldOrigin
  let engine = RenderEngine(renderDevice: rd, settings: settings)
  let root = textures ?? TextureLibrary.defaultRoot()
  func icon(_ guid: UUID) -> CGImage? {
    guard let path = catalog.descriptor(for: guid)?.iconPath, let root,
          let src = CGImageSourceCreateWithURL(root.appendingPathComponent(path) as CFURL, nil) else { return nil }
    return CGImageSourceCreateImageAtIndex(src, 0, nil)
  }
  var surface: MTLTexture?
  if !noSurface {
    surface = PaletteSurfaceRasterizer.texture(for: system.surfaceSpec, icon: icon, device: rd.device, queue: rd.queue)
    if surface == nil { print("warning: the SwiftUI panel could not be rendered; drawing the plain card") }
  }

  let center = Vec3(0, 1.5, -0.5)
  let pose = TrTransform.TR(center, .identity)
  var cursorState: PaletteScene.Cursor?
  if cursor, let id = press ?? hover, let c = layout.control(id) {
    cursorState = PaletteScene.Cursor(local: c.rect.center + Vec2(0.004, -0.003), depth: press != nil ? 0.002 : 0.02,
                                      pressing: press != nil)
  }
  let color = SIMD3(model.color.x, model.color.y, model.color.z)
  var scene = PaletteScene(pose: pose, alpha: fade, layout: layout, surfaceRevision: system.surfaceRevision, tab: tab,
                           hover: hover, pressed: press, sizeKnob: size, hsv: hsv ?? PaletteColor.hsv(fromRGB: color),
                           cursor: cursorState, interactive: true)
  // --motion T: run the headset's motion model for T seconds from the moment the palette showed (its alpha ramps in
  // over 0.16 s as PaletteSystem's does) with the hover and press held from the start.
  var motion: PaletteMotionFrame?
  if let T = motionTime {
    var m = PaletteMotion()
    var t = 0.0
    var latest = PaletteMotionFrame()
    while t <= T + 1e-9 {
      var s = scene
      s.alpha = fade * min(1, Float(t / 0.16))
      latest = m.step(scene: s, time: t)
      t += 1.0 / 90
    }
    motion = latest
    scene.alpha = fade * min(1, Float(T / 0.16))
    print(String(format: "motion at %.3f s: scale %.4f, lift %.2f mm", T, latest.scale, latest.lift * 1000))
  }
  let source = DemoSource()
  source.data = PaletteDrawData(scene: scene, surface: surface, motion: motion)
  engine.inbox.post(.setPaletteSource(source))
  engine.inbox.post(.setPlacement(.worldOrigin))
  engine.inbox.post(.resetSketch(boundsMin: .zero, boundsMax: .zero))
  let provider = OffscreenViewProvider(device: rd.device, width: 900, height: 1100, fovDegrees: 34)
  for _ in 0 ..< 3 { engine.renderOnce(on: provider) }
  rd.queue.makeCommandBuffer().map { $0.commit(); $0.waitUntilCompleted() }
  try provider.writePNG(to: output, alpha: checker ? .overCheckerboard(tile: 16) : .dropped)
  print("wrote \(output.path)")
}
