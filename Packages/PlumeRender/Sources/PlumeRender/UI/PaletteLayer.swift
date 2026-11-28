// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// Hand palette drawing (input-ui-tools-spec 4.6, 5.4). The palette's logic (PlumeUI) produces a `PaletteScene` every
// frame; this turns it into quads in world space and draws them after the composite pass, with depth, so strokes in
// front of the palette hide it and the compositor can reproject it. The panel itself is one texture that the app
// rasterizes from SwiftUI (icons, labels, SF Symbols, native text) whenever its content changes; everything that
// moves faster than that is drawn here on top of it from the live scene: hover and press highlights, the slider
// knob, the colour tab's saturation/value field and hue strip (procedural), and a ring where the fingertip is.

import Foundation
import Metal
import simd
import PlumeMath
import PlumeShaderTypes
import PlumeUI

/// A text label floating beside the panel (panel-local metres, on the panel plane).
public struct PaletteLabelQuad {
  public var texture: MTLTexture
  public var center: SIMD2<Float>
  public var size: SIMD2<Float>
}

/// What the palette draws this frame: the scene from the palette logic and the panel texture the app made for it.
public struct PaletteDrawData {
  /// Labels beside the panel, each drawn with its own texture.
  public var labels: [PaletteLabelQuad] = []
  public var scene: PaletteScene
  /// The rasterized panel (rgba8, premultiplied, mipmapped, row 0 at the top). nil until the app delivers one:
  /// the panel is then a plain dark card.
  public var surface: MTLTexture?
  /// How the palette moves this frame (`PaletteMotion`): panel spring, eased hover and press, accent colour. nil
  /// draws the scene as it is, with no easing.
  public var motion: PaletteMotionFrame?
  public init(scene: PaletteScene, surface: MTLTexture? = nil, motion: PaletteMotionFrame? = nil) {
    self.scene = scene
    self.surface = surface
    self.motion = motion
  }
}

/// Render-thread source of the palette's draw data; read once per frame after the live strokes updated.
public protocol PaletteDrawSource: AnyObject {
  func paletteDrawData() -> PaletteDrawData?
}

// MARK: - Quads

/// The palette as quads (six vertices each, world space). Pure: no GPU, so tests can read the result.
enum PaletteQuads {
  /// Offsets in front of the panel plane (m); later layers sit nearer, so depth keeps them in order.
  static let zHighlight: Float = 0.0004
  static let zControl: Float = 0.0007
  static let zKnob: Float = 0.0011
  static let zCursor: Float = 0.0017

  static let accent = PaletteAccent.fallback

  static func vertices(for scene: PaletteScene, hasSurface: Bool, motion: PaletteMotionFrame? = nil) -> [PLPaletteVertex] {
    let motion = motion ?? .instant(for: scene)
    let accent = motion.accent
    var w = QuadWriter(pose: scene.pose, fade: scene.alpha, scale: motion.scale, lift: motion.lift)
    let layout = scene.layout

    // The panel body.
    if hasSurface {
      w.add(PLPalTexture, center: .zero, size: layout.size, z: 0, color: SIMD4(1, 1, 1, 1))
    } else {
      w.add(PLPalSolid, center: .zero, size: layout.size, z: 0, color: SIMD4(0.09, 0.09, 0.11, 0.94),
            radius: PaletteVisuals.panelCornerRadius)
    }
    guard scene.alpha > 0.01 else { return w.out }

    // Hover and press highlights. The glow grows out of the control as the finger arrives and a press sinks into it;
    // both ease (PaletteMotion), and a press that is still springing back keeps the control lit for a moment.
    for c in layout.controls where c.kind != .background && c.isEnabled {
      let hover = min(motion.hoverAmount(c.id), 1), press = min(motion.pressAmount(c.id), 1.25)
      if press > 0.004 {
        let sink = -0.0005 * min(press, 1)
        w.add(PLPalSolid, center: c.rect.center, size: c.rect.size + Vec2(sink, sink) * 2, z: zHighlight,
              color: SIMD4(accent.x, accent.y, accent.z, min(0.50 * press, 0.62)),
              radius: PaletteVisuals.highlightRadius(for: c))
      } else if hover > 0.004 {
        let grow = 0.001 * hover
        w.add(PLPalSolid, center: c.rect.center, size: c.rect.size + Vec2(grow, grow) * 2, z: zHighlight,
              color: SIMD4(1, 1, 1, 0.16 * hover), radius: PaletteVisuals.highlightRadius(for: c))
      }
    }

    let brushRGB = PaletteColor.rgb(fromHSV: scene.hsv)

    // The size slider: filled track and knob (the empty track is in the texture).
    if let slider = layout.controls.first(where: { if case .slider(horizontal: true) = $0.kind { return true }; return false }) {
      let travel = PaletteVisuals.sliderTravel(slider.rect)
      let knobX = PaletteVisuals.sliderKnobX(slider.rect, value: scene.sizeKnob)
      let fillW = max(knobX - (travel.lowerBound - PaletteVisuals.knobRadius), 0.001)
      let fillLeft = travel.lowerBound - PaletteVisuals.knobRadius
      w.add(PLPalSolid, center: Vec2(fillLeft + fillW / 2, slider.rect.center.y),
            size: Vec2(fillW, PaletteVisuals.trackHeight), z: zControl, color: SIMD4(1, 1, 1, 0.55),
            radius: PaletteVisuals.trackHeight / 2)
      knob(&w, at: Vec2(knobX, slider.rect.center.y), rgb: brushRGB, dimmed: !slider.isEnabled)
    }

    // The colour tab: the field and the strip are drawn here.
    if scene.tab == .color {
      for c in layout.controls {
        switch c.kind {
        case .colorField:
          w.add(PLPalField, center: c.rect.center, size: c.rect.size, z: zControl, color: SIMD4(1, 1, 1, 1),
                radius: PaletteVisuals.highlightRadius(for: c), extra: SIMD4(scene.hsv.x, 0, 0, 0))
          let p = Vec2(c.rect.center.x - c.rect.size.x / 2 + scene.hsv.y * c.rect.size.x,
                       c.rect.center.y - c.rect.size.y / 2 + scene.hsv.z * c.rect.size.y)
          ring(&w, at: p)
        case .slider(horizontal: false):
          w.add(PLPalHue, center: c.rect.center, size: c.rect.size, z: zControl, color: SIMD4(1, 1, 1, 1),
                radius: c.rect.size.x / 2)
          let y = c.rect.center.y + c.rect.size.y / 2 - min(max(scene.hsv.x, 0), 1) * c.rect.size.y
          let bar = Vec2(c.rect.size.x + 0.004, 0.0035)
          w.add(PLPalSolid, center: Vec2(c.rect.center.x, y), size: bar + Vec2(0.0016, 0.0016), z: zKnob,
                color: SIMD4(0.05, 0.05, 0.07, 0.9), radius: 0.002)
          w.add(PLPalSolid, center: Vec2(c.rect.center.x, y), size: bar, z: zKnob + 0.0002,
                color: SIMD4(1, 1, 1, 1), radius: 0.0017)
        default:
          break
        }
      }
    }

    // Where the fingertip is: a ring that closes in as it nears the panel, a dot once it presses.
    if scene.interactive, let cursor = scene.cursor {
      let near = min(max(1 - cursor.depth / PaletteVisuals.cursorReach, 0), 1)
      let radius = 0.0095 - 0.0045 * near
      if cursor.pressing {
        w.add(PLPalSolid, center: cursor.local, size: Vec2(0.0075, 0.0075), z: zCursor,
              color: SIMD4(accent.x, accent.y, accent.z, 0.95), radius: 0.00375)
      } else {
        w.add(PLPalRing, center: cursor.local, size: Vec2(radius * 2 + 0.004, radius * 2 + 0.004), z: zCursor,
              color: SIMD4(1, 1, 1, 0.25 + 0.65 * near), radius: radius, extra: SIMD4(0.0016, 0, 0, 0))
      }
    }
    return w.out
  }

  private static func knob(_ w: inout QuadWriter, at p: Vec2, rgb: SIMD3<Float>, dimmed: Bool) {
    let r = PaletteVisuals.knobRadius
    let a: Float = dimmed ? 0.4 : 1
    w.add(PLPalSolid, center: p, size: Vec2(r * 2 + 0.0016, r * 2 + 0.0016), z: zKnob,
          color: SIMD4(0.05, 0.05, 0.07, 0.9 * a), radius: r + 0.0008)
    w.add(PLPalSolid, center: p, size: Vec2(r * 2, r * 2), z: zKnob + 0.0002, color: SIMD4(1, 1, 1, a), radius: r)
    // The inner dot previews the brush colour.
    w.add(PLPalSolid, center: p, size: Vec2(r * 1.05, r * 1.05), z: zKnob + 0.0004,
          color: SIMD4(rgb.x, rgb.y, rgb.z, a), radius: r * 0.525)
  }

  private static func ring(_ w: inout QuadWriter, at p: Vec2) {
    let r: Float = 0.0048
    w.add(PLPalRing, center: p, size: Vec2(r * 2 + 0.008, r * 2 + 0.008), z: zKnob, color: SIMD4(0.05, 0.05, 0.07, 0.9),
          radius: r, extra: SIMD4(0.0034, 0, 0, 0))
    w.add(PLPalRing, center: p, size: Vec2(r * 2 + 0.008, r * 2 + 0.008), z: zKnob + 0.0002, color: SIMD4(1, 1, 1, 1),
          radius: r, extra: SIMD4(0.0018, 0, 0, 0))
  }
}

/// Collects quads in panel-local coordinates and writes them out in world space.
struct QuadWriter {
  var out: [PLPaletteVertex] = []
  let pose: TrTransform
  let fade: Float
  /// Scale about the panel centre and rise along the panel's up (`PaletteMotionFrame`): applied to every quad, so
  /// the texture, the highlights, the knob and the cursor ring move as one.
  let scale: Float
  let lift: Float

  init(pose: TrTransform, fade: Float, scale: Float = 1, lift: Float = 0) {
    self.pose = pose
    self.fade = fade
    self.scale = scale
    self.lift = lift
  }

  /// A quad `size` wide and tall, centred at `center` and `z` in front of the panel plane. `color` is straight
  /// sRGB; its alpha is scaled by the palette fade. For ring quads `radius` is the ring radius and `extra.x` its
  /// thickness; for fields `extra.x` is the hue.
  mutating func add(_ mode: PLPaletteMode, center: Vec2, size: Vec2, z: Float, color: SIMD4<Float>,
                    radius: Float = 0, extra: SIMD4<Float> = .zero) {
    let hx = size.x * scale / 2, hy = size.y * scale / 2
    let center = Vec2(center.x * scale, center.y * scale + lift)
    let radius = radius * scale
    var extra = extra
    if mode == PLPalRing { extra.x *= scale }     // a ring's thickness; a field's `extra.x` is a hue
    let corners: [(Vec2, Vec2)] = [        // (local offset, uv), v = 0 at the top
      (Vec2(-hx, hy), Vec2(0, 0)), (Vec2(hx, hy), Vec2(1, 0)),
      (Vec2(-hx, -hy), Vec2(0, 1)), (Vec2(hx, -hy), Vec2(1, 1)),
    ]
    let order = [0, 2, 3, 0, 3, 1]
    let c = SIMD4<Float>(color.x, color.y, color.z, color.w * fade)
    for i in order {
      let (off, uv) = corners[i]
      let p = pose.multiplyPoint(Vec3(center.x + off.x, center.y + off.y, z))
      out.append(PLPaletteVertex(
        position: pl_packed_float3(x: p.x, y: p.y, z: p.z),
        uv: pl_packed_float2(x: uv.x, y: uv.y),
        color: pl_packed_float4(x: c.x, y: c.y, z: c.z, w: c.w),
        params: pl_packed_float4(x: Float(mode.rawValue), y: radius, z: hx, w: hy),
        extra: pl_packed_float4(x: extra.x, y: extra.y, z: extra.z, w: extra.w)))
    }
  }
}

// MARK: - Layer

/// The engine's palette stage: asks the source once per frame, writes the quads to a per-slot buffer and draws
/// them inside the composite pass's encoder, after the composite and glow draws.
final class PaletteLayer {
  var source: PaletteDrawSource?

  private let rd: RenderDevice
  private var pipelines: [Key: MTLRenderPipelineState] = [:]
  private lazy var depthState: MTLDepthStencilState = {
    let d = MTLDepthStencilDescriptor()
    d.depthCompareFunction = .greaterEqual      // reverse-Z: nearer is greater
    d.isDepthWriteEnabled = true
    d.label = "Plume.Palette.depth"
    return rd.device.makeDepthStencilState(descriptor: d)!
  }()
  private lazy var white: MTLTexture = {
    let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm, width: 1, height: 1, mipmapped: false)
    d.usage = .shaderRead
    let t = rd.device.makeTexture(descriptor: d)!
    t.label = "Plume.Palette.white"
    var px: [UInt8] = [255, 255, 255, 255]
    t.replace(region: MTLRegionMake2D(0, 0, 1, 1), mipmapLevel: 0, withBytes: &px, bytesPerRow: 4)
    return t
  }()
  private var buffers: [MTLBuffer?] = [nil, nil, nil]
  private var frame: (buffer: MTLBuffer, count: Int, texture: MTLTexture, labels: [(texture: MTLTexture, start: Int)])?
  private var failed = false
  private(set) var lastQuadVertexCount = 0

  private struct Key: Hashable {
    var colorFormat: MTLPixelFormat
    var depthFormat: MTLPixelFormat
    var amplified: Bool
    var viewCount: Int
  }

  init(renderDevice: RenderDevice) { rd = renderDevice }

  /// Call after the in-flight semaphore (the GPU is done with this slot's buffer).
  func beginFrame(slot: Int) {
    frame = nil
    guard !failed, let data = source?.paletteDrawData() else { lastQuadVertexCount = 0; return }
    var verts = PaletteQuads.vertices(for: data.scene, hasSurface: data.surface != nil, motion: data.motion)
    let mainCount = verts.count
    var labelRanges: [(texture: MTLTexture, start: Int)] = []
    if data.scene.alpha > 0.01 {
      let motion = data.motion ?? .instant(for: data.scene)
      for label in data.labels {
        var w = QuadWriter(pose: data.scene.pose, fade: data.scene.alpha, scale: motion.scale, lift: motion.lift)
        w.add(PLPalTexture, center: label.center, size: label.size, z: PaletteQuads.zControl, color: SIMD4(1, 1, 1, 1))
        labelRanges.append((label.texture, verts.count))
        verts += w.out
      }
    }
    lastQuadVertexCount = verts.count
    guard !verts.isEmpty else { return }
    let bytes = verts.count * MemoryLayout<PLPaletteVertex>.stride
    var buffer = buffers[slot]
    if buffer == nil || buffer!.length < bytes {
      var size = 16 * 1024
      while size < bytes { size *= 2 }
      buffer = rd.device.makeBuffer(length: size, options: .storageModeShared)
      buffer?.label = "Plume.Palette.vertices\(slot)"
      buffers[slot] = buffer
    }
    guard let buffer else { return }
    verts.withUnsafeBytes { buffer.contents().copyMemory(from: $0.baseAddress!, byteCount: bytes) }
    frame = (buffer, mainCount, data.surface ?? white, labelRanges)
  }

  /// Draws this frame's quads. `viewUniforms`/`viewOffset` are the engine's per-eye `PLViewUniforms` (256-byte stride).
  func encode(_ enc: MTLRenderCommandEncoder, target t: RenderTarget, amplified: Bool, layered: Bool, eye: Int,
              viewUniforms: MTLBuffer, viewOffset: Int) {
    guard let frame, !failed else { return }
    let key = Key(colorFormat: t.colorFormat, depthFormat: t.depthFormat, amplified: amplified, viewCount: t.views.count)
    guard let pso = pipeline(key) else { return }
    enc.setRenderPipelineState(pso)
    enc.setDepthStencilState(depthState)
    enc.setCullMode(.none)
    enc.setVertexBuffer(frame.buffer, offset: 0, index: Int(PLBindVertices.rawValue))
    enc.setVertexBuffer(viewUniforms, offset: viewOffset, index: Int(PLBindView.rawValue))
    var dp = PLDrawParams(sliceBase: 0, eyeBase: layered ? 0 : UInt32(eye), pad0: 0, pad1: 0)
    enc.setVertexBytes(&dp, length: MemoryLayout<PLDrawParams>.size, index: Int(PLBindDraw.rawValue))
    enc.setFragmentTexture(frame.texture, index: Int(PLTexMain.rawValue))
    enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: frame.count)
    for label in frame.labels {
      enc.setFragmentTexture(label.texture, index: Int(PLTexMain.rawValue))
      enc.drawPrimitives(type: .triangle, vertexStart: label.start, vertexCount: 6)
    }
  }

  private func pipeline(_ k: Key) -> MTLRenderPipelineState? {
    if let p = pipelines[k] { return p }
    do {
      let fc = MTLFunctionConstantValues()
      var amplified = k.amplified
      var manual = PipelineCache.needsManualOETF(k.colorFormat)
      fc.setConstantValue(&amplified, type: .bool, index: Int(PLFCAmplified.rawValue))
      fc.setConstantValue(&manual, type: .bool, index: Int(PLFCPaletteOETF.rawValue))
      let d = MTLRenderPipelineDescriptor()
      d.label = "Plume.Palette\(k.amplified ? ".amp" : "")"
      d.vertexFunction = try rd.library.makeFunction(name: "vs_palette", constantValues: fc)
      d.fragmentFunction = try rd.library.makeFunction(name: "fs_palette", constantValues: fc)
      d.depthAttachmentPixelFormat = k.depthFormat
      if k.depthFormat == .depth32Float_stencil8 { d.stencilAttachmentPixelFormat = k.depthFormat }
      if k.amplified { d.maxVertexAmplificationCount = k.viewCount }
      let c = d.colorAttachments[0]!
      c.pixelFormat = k.colorFormat
      c.isBlendingEnabled = true
      c.rgbBlendOperation = .add
      c.alphaBlendOperation = .add
      c.sourceRGBBlendFactor = .one
      c.destinationRGBBlendFactor = .oneMinusSourceAlpha
      c.sourceAlphaBlendFactor = .one
      c.destinationAlphaBlendFactor = .oneMinusSourceAlpha
      let p = try rd.device.makeRenderPipelineState(descriptor: d)
      pipelines[k] = p
      return p
    } catch {
      // A palette that cannot draw must not take the frame down with it.
      failed = true
      PlumeLogger("palette").error("palette pipeline failed, the palette is off: \(error)")
      return nil
    }
  }
}
