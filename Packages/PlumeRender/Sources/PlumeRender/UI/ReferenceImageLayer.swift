// Copyright 2026 100visionapps. Portions derived from Tilt Brush, Copyright 2020 Google LLC.
// Licensed under the Apache License, Version 2.0. See LICENSE and NOTICE.
//
// Reference images (TLS-27, FR-FIL-08; Tilt Brush Widgets/ImageWidget.cs, Media2dWidget.cs): photos to trace,
// drawn as textured quads in canvas space, so they move with the painting when it is grabbed, scaled or zoomed. Like
// the hand palette (PaletteLayer.swift) they draw after the composite with a depth test, so they never bloom, strokes
// in front of them hide them, and the compositor gets depth for them; they reuse the palette's shader
// (`vs_palette` / `fs_palette`, texture mode), whose premultiplied output also carries the image's opacity.
//
// Size (Media2dWidget.UpdateScale): the image quad is the prefab's unit quad (ImageWidget.prefab, `Image` at scale
// 1) times the widget size, with its width times the aspect ratio. The saved transform's scale is that signed size
// (`SaveTransform`), so a quad is |size| canvas units tall and size * aspect wide; a negative size mirrors it.
// Unity's quad faces -Z: the viewer stands on the widget's -Z side, image +X to their right, +Y up.

import CoreGraphics
import Foundation
import Metal
import simd
import PlumeMath
import PlumeShaderTypes

/// One reference image as the app hands it to the renderer.
public struct ReferenceImageSpec: @unchecked Sendable, Equatable {
  public var id: UUID
  /// The picture (any CGImage; uploaded once per `id` and `revision`).
  public var image: CGImage
  /// Bump when `image` changes for the same id.
  public var revision: Int
  /// Canvas-space pose; scale is the signed size (canvas units tall). Nil: not placed yet. The input side
  /// (`ReferenceImageGrab`) places it in front of the user on the next frame and reports the pose.
  public var canvasTransform: TrTransform?
  /// Width / height.
  public var aspect: Float
  /// 0 ... 1.
  public var opacity: Float
  /// Pinned images cannot be grabbed (Tilt Brush's pin).
  public var pinned: Bool

  public init(id: UUID, image: CGImage, revision: Int = 0, canvasTransform: TrTransform?, aspect: Float,
              opacity: Float = 1, pinned: Bool = false) {
    self.id = id
    self.image = image
    self.revision = revision
    self.canvasTransform = canvasTransform
    self.aspect = aspect
    self.opacity = opacity
    self.pinned = pinned
  }

  public static func == (a: Self, b: Self) -> Bool {
    a.id == b.id && a.image === b.image && a.revision == b.revision && a.canvasTransform == b.canvasTransform
      && a.aspect == b.aspect && a.opacity == b.opacity && a.pinned == b.pinned
  }
}

/// What the input side is doing to the images this frame: poses that override the specs (a drag in progress, or a
/// placement the app has not echoed back yet) and the images to draw highlighted (under the fingertip or held).
public struct ReferenceImageLiveState: Sendable, Equatable {
  public var poses: [UUID: TrTransform] = [:]
  public var highlighted: Set<UUID> = []
  public init(poses: [UUID: TrTransform] = [:], highlighted: Set<UUID> = []) {
    self.poses = poses
    self.highlighted = highlighted
  }
}

/// Render-thread source of the live state (the stroke controller, through its `ReferenceImageGrab`).
public protocol ReferenceImageLiveSource: AnyObject {
  func referenceImageLiveState() -> ReferenceImageLiveState
}

// MARK: - Geometry

/// Pure geometry of an image quad: no GPU, so tests and the grab code share it.
public enum ReferenceImageGeometry {
  /// Corner offsets in the widget's local frame (canvas units), in the order top-left, top-right, bottom-left,
  /// bottom-right (image orientation, as the viewer sees it).
  static func localCorners(size: Float, aspect: Float) -> [Vec3] {
    let hx = size * aspect / 2, hy = abs(size) / 2
    return [Vec3(-hx, hy, 0), Vec3(hx, hy, 0), Vec3(-hx, -hy, 0), Vec3(hx, -hy, 0)]
  }

  /// The quad's corners in world space (top-left, top-right, bottom-left, bottom-right).
  public static func worldCorners(_ canvasTransform: TrTransform, aspect: Float, worldFromCanvas: simd_float4x4) -> [Vec3] {
    localCorners(size: canvasTransform.scale, aspect: aspect).map { local in
      let c = canvasTransform.translation + canvasTransform.rotation.act(local)
      let w = worldFromCanvas * SIMD4(c, 1)
      return Vec3(w.x, w.y, w.z)
    }
  }

  /// World-space distance from `point` to the quad (0 on it).
  public static func distance(from point: Vec3, toQuad corners: [Vec3]) -> Float {
    let o = corners[2], ex = corners[3] - corners[2], ey = corners[0] - corners[2]
    let lx = simd_length(ex), ly = simd_length(ey)
    guard lx > 1e-6, ly > 1e-6 else { return simd_distance(point, o) }
    let ux = ex / lx, uy = ey / ly
    let d = point - o
    let px = min(max(simd_dot(d, ux), 0), lx), py = min(max(simd_dot(d, uy), 0), ly)
    return simd_distance(point, o + ux * px + uy * py)
  }

  /// The canvas pose of an image whose centre, right (image +X) and up (image +Y) directions are given in world
  /// space, `heightWorld` metres tall. `mirrored` keeps a negative size.
  public static func canvasTransform(centerWorld: Vec3, rightWorld: Vec3, upWorld: Vec3, heightWorld: Float,
                                     mirrored: Bool, canvasFromWorld m: simd_float4x4) -> TrTransform {
    let linear = simd_float3x3(Vec3(m.columns.0.x, m.columns.0.y, m.columns.0.z),
                               Vec3(m.columns.1.x, m.columns.1.y, m.columns.1.z),
                               Vec3(m.columns.2.x, m.columns.2.y, m.columns.2.z))
    let unitsPerMetre = simd_length(linear.columns.0)
    let p = m * SIMD4(centerWorld, 1)
    // A mirrored image's +X runs opposite its visual right.
    var x = simd_normalize(linear * (mirrored ? -rightWorld : rightWorld))
    if !x.x.isFinite { x = Vec3(1, 0, 0) }
    var y = linear * upWorld
    y -= simd_dot(y, x) * x
    y = simd_length(y) < 1e-6 ? Vec3(0, 1, 0) : simd_normalize(y)
    let z = simd_cross(x, y)
    let q = simd_quatf(simd_float3x3(columns: (x, y, z))).normalized
    let size = heightWorld * unitsPerMetre
    return TrTransform(translation: Vec3(p.x, p.y, p.z), rotation: q, scale: mirrored ? -size : size)
  }

  /// Centre, right, up (unit, as seen) and height (m) of an image in world space.
  public static func worldFrame(_ t: TrTransform, aspect: Float, worldFromCanvas: simd_float4x4)
    -> (center: Vec3, right: Vec3, up: Vec3, height: Float, mirrored: Bool) {
    let c = worldCorners(t, aspect: aspect, worldFromCanvas: worldFromCanvas)
    let center = (c[0] + c[3]) / 2
    let right = c[1] - c[0], up = c[0] - c[2]
    let h = simd_length(up)
    // `right` here already includes the mirror (corners are in viewing order), so report the unmirrored axis.
    let r = simd_length(right) > 1e-9 ? simd_normalize(right) : Vec3(1, 0, 0)
    return (center, r, h > 1e-9 ? up / h : Vec3(0, 1, 0), h, t.scale < 0)
  }

  /// Six vertices (two triangles) per image in world space for the palette shader's texture mode, plus a frame
  /// quad (solid, slightly larger) before each highlighted image.
  static func vertices(_ t: TrTransform, aspect: Float, opacity: Float, worldFromCanvas: simd_float4x4,
                       mode: PLPaletteMode, color: SIMD4<Float>, grow: Float = 0) -> [PLPaletteVertex] {
    var local = localCorners(size: t.scale, aspect: aspect)
    if grow != 0 {
      local = local.map { Vec3($0.x + ($0.x < 0 ? -grow : grow) * (t.scale < 0 ? -1 : 1), $0.y + ($0.y < 0 ? -grow : grow), 0) }
    }
    let world = local.map { l -> Vec3 in
      let c = t.translation + t.rotation.act(l)
      let w = worldFromCanvas * SIMD4(c, 1)
      return Vec3(w.x, w.y, w.z)
    }
    let uvs = [Vec2(0, 0), Vec2(1, 0), Vec2(0, 1), Vec2(1, 1)]
    let hx = simd_distance(world[0], world[1]) / 2, hy = simd_distance(world[0], world[2]) / 2
    let radius = min(hx, hy) * 0.03
    let c = SIMD4(color.x, color.y, color.z, color.w * opacity)
    return [0, 2, 3, 0, 3, 1].map { i in
      PLPaletteVertex(position: pl_packed_float3(x: world[i].x, y: world[i].y, z: world[i].z),
                      uv: pl_packed_float2(x: uvs[i].x, y: uvs[i].y),
                      color: pl_packed_float4(x: c.x, y: c.y, z: c.z, w: c.w),
                      params: pl_packed_float4(x: Float(mode.rawValue), y: radius, z: hx, w: hy),
                      extra: pl_packed_float4(x: 0, y: 0, z: 0, w: 0))
    }
  }
}

// MARK: - Layer

/// The engine's reference-image stage. Render-thread confined: `specs` is set from the inbox, `beginFrame` writes
/// this frame's quads, `encode` draws them inside the composite encoder before the palette.
final class ReferenceImageLayer {
  var specs: [ReferenceImageSpec] = [] {
    didSet {
      let live = Set(specs.map(\.id))
      textures = textures.filter { live.contains($0.key) }
    }
  }

  private let rd: RenderDevice
  private var textures: [UUID: (revision: Int, image: CGImage, texture: MTLTexture)] = [:]
  private var pipelines: [Key: MTLRenderPipelineState] = [:]
  private lazy var depthState: MTLDepthStencilState = makeDepth(write: true, label: "Plume.RefImage.depth")
  private lazy var frameDepthState: MTLDepthStencilState = makeDepth(write: false, label: "Plume.RefImage.frameDepth")
  private lazy var white: MTLTexture = {
    let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm, width: 1, height: 1, mipmapped: false)
    d.usage = .shaderRead
    let t = rd.device.makeTexture(descriptor: d)!
    var px: [UInt8] = [255, 255, 255, 255]
    t.replace(region: MTLRegionMake2D(0, 0, 1, 1), mipmapLevel: 0, withBytes: &px, bytesPerRow: 4)
    return t
  }()
  private var buffers: [MTLBuffer?] = [nil, nil, nil]
  /// This frame's draws: (first vertex, texture or nil for a frame quad drawn without depth writes).
  private var frame: (buffer: MTLBuffer, draws: [(start: Int, texture: MTLTexture?)])?
  private var failed = false
  /// Images drawn last frame (tests, diagnostics).
  private(set) var lastDrawnCount = 0

  private struct Key: Hashable {
    var colorFormat: MTLPixelFormat
    var depthFormat: MTLPixelFormat
    var amplified: Bool
    var viewCount: Int
  }

  init(renderDevice: RenderDevice) { rd = renderDevice }

  /// Highlight frame: 4 mm (in canvas units at the image's scale) of light blue around the image.
  static let frameColor = SIMD4<Float>(0.55, 0.85, 1, 0.9)

  /// Call after the in-flight semaphore. `worldFromCanvas` is placement times zoom (what strokes draw through).
  func beginFrame(slot: Int, worldFromCanvas: simd_float4x4, live: ReferenceImageLiveState?) {
    frame = nil
    lastDrawnCount = 0
    guard !failed, !specs.isEmpty else { return }
    var verts: [PLPaletteVertex] = []
    var draws: [(start: Int, texture: MTLTexture?)] = []
    let unitsPerMetre = 1 / max(simd_length(SIMD3(worldFromCanvas.columns.0.x, worldFromCanvas.columns.0.y,
                                                  worldFromCanvas.columns.0.z)), 1e-9)
    for spec in specs {
      guard let t = live?.poses[spec.id] ?? spec.canvasTransform, t.isFinite, abs(t.scale) > 1e-6,
            spec.opacity > 0.002, let texture = texture(for: spec) else { continue }
      if live?.highlighted.contains(spec.id) == true {
        draws.append((verts.count, nil))
        verts += ReferenceImageGeometry.vertices(t, aspect: spec.aspect, opacity: 1, worldFromCanvas: worldFromCanvas,
                                                 mode: PLPalSolid, color: Self.frameColor, grow: 0.004 * unitsPerMetre)
      }
      draws.append((verts.count, texture))
      verts += ReferenceImageGeometry.vertices(t, aspect: spec.aspect, opacity: min(max(spec.opacity, 0), 1),
                                               worldFromCanvas: worldFromCanvas, mode: PLPalTexture,
                                               color: SIMD4(1, 1, 1, 1))
      lastDrawnCount += 1
    }
    guard !verts.isEmpty else { return }
    let bytes = verts.count * MemoryLayout<PLPaletteVertex>.stride
    var buffer = buffers[slot]
    if buffer == nil || buffer!.length < bytes {
      var size = 4 * 1024
      while size < bytes { size *= 2 }
      buffer = rd.device.makeBuffer(length: size, options: .storageModeShared)
      buffer?.label = "Plume.RefImage.vertices\(slot)"
      buffers[slot] = buffer
    }
    guard let buffer else { return }
    verts.withUnsafeBytes { buffer.contents().copyMemory(from: $0.baseAddress!, byteCount: bytes) }
    frame = (buffer, draws)
  }

  func encode(_ enc: MTLRenderCommandEncoder, target t: RenderTarget, amplified: Bool, layered: Bool, eye: Int,
              viewUniforms: MTLBuffer, viewOffset: Int) {
    guard let frame, !failed else { return }
    let key = Key(colorFormat: t.colorFormat, depthFormat: t.depthFormat, amplified: amplified, viewCount: t.views.count)
    guard let pso = pipeline(key) else { return }
    enc.setRenderPipelineState(pso)
    enc.setCullMode(.none)
    enc.setVertexBuffer(frame.buffer, offset: 0, index: Int(PLBindVertices.rawValue))
    enc.setVertexBuffer(viewUniforms, offset: viewOffset, index: Int(PLBindView.rawValue))
    var dp = PLDrawParams(sliceBase: 0, eyeBase: layered ? 0 : UInt32(eye), pad0: 0, pad1: 0)
    enc.setVertexBytes(&dp, length: MemoryLayout<PLDrawParams>.size, index: Int(PLBindDraw.rawValue))
    for d in frame.draws {
      enc.setDepthStencilState(d.texture == nil ? frameDepthState : depthState)
      enc.setFragmentTexture(d.texture ?? white, index: Int(PLTexMain.rawValue))
      enc.drawPrimitives(type: .triangle, vertexStart: d.start, vertexCount: 6)
    }
  }

  // MARK: Textures

  private func texture(for spec: ReferenceImageSpec) -> MTLTexture? {
    if let t = textures[spec.id], t.revision == spec.revision, t.image === spec.image { return t.texture }
    guard let texture = Self.upload(spec.image, device: rd.device, queue: rd.queue) else { return nil }
    textures[spec.id] = (spec.revision, spec.image, texture)
    return texture
  }

  /// Draws the image into premultiplied rgba8 (sRGB-encoded values, as the palette shader expects) and builds mips.
  static func upload(_ image: CGImage, device: MTLDevice, queue: MTLCommandQueue) -> MTLTexture? {
    let w = image.width, h = image.height
    guard w > 0, h > 0, let space = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
    let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm, width: w, height: h, mipmapped: true)
    d.usage = .shaderRead
    d.storageMode = .shared
    guard let texture = device.makeTexture(descriptor: d) else { return nil }
    texture.label = "Plume.RefImage"
    var bytes = [UInt8](repeating: 0, count: w * h * 4)
    let drawn = bytes.withUnsafeMutableBytes { p -> Bool in
      guard let ctx = CGContext(data: p.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                space: space,
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue)
      else { return false }
      ctx.interpolationQuality = .high
      ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
      return true
    }
    guard drawn else { return nil }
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

  // MARK: Pipelines

  private func makeDepth(write: Bool, label: String) -> MTLDepthStencilState {
    let d = MTLDepthStencilDescriptor()
    d.depthCompareFunction = .greaterEqual      // reverse-Z: nearer is greater
    d.isDepthWriteEnabled = write
    d.label = label
    return rd.device.makeDepthStencilState(descriptor: d)!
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
      d.label = "Plume.RefImage\(k.amplified ? ".amp" : "")"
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
      c.sourceRGBBlendFactor = .one                 // premultiplied
      c.destinationRGBBlendFactor = .oneMinusSourceAlpha
      c.sourceAlphaBlendFactor = .one
      c.destinationAlphaBlendFactor = .oneMinusSourceAlpha
      let p = try rd.device.makeRenderPipelineState(descriptor: d)
      pipelines[k] = p
      return p
    } catch {
      failed = true
      PlumeLogger("refimage").error("reference image pipeline failed, images are off: \(error)")
      return nil
    }
  }
}
