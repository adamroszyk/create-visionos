// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// Genius particles (Bubbles, Embers, Smoke, Snow, Stars, Dots) on the Mac GPU: the vertex stage
// rebuilds a camera-facing quad (Particles.cginc), the fragment stage draws each brush's sprite
// recipe with the right blend. Two kinds of test:
//  - `ParticleHarness` renders particle vertices through the real particle pipeline with an encoder of
//    its own, so the view uniforms (centre eye position and up) and the vertex-stage material binding
//    are set explicitly and compared with a CPU reference of the billboard maths;
//  - engine tests push particle strokes through the real RenderEngine (family -> pipeline, material
//    flags, texture binding) and read the HDR scene target.

import Metal
import simd
import XCTest
import BrushKit
import PlumeShaderTypes
import StrokeKit
@testable import PlumeRender

// MARK: - Harness

/// Renders particle vertices through `PipelineCache` with hand-filled uniforms. TB room is Unity's
/// left-handed space, world is `diag(1, 1, -1) * tbRoom` (like the engine with a unit placement), the
/// eyes look along +z of TB room with +y up, like the offscreen provider's default head pose.
struct ParticleHarness {
  static let size = 256
  static let flip = simd_float4x4(diagonal: SIMD4(1, 1, -1, 1))

  let rd: RenderDevice
  let pipelines: PipelineCache
  let vertexMaterial: Bool

  init(vertexMaterial: Bool = false) throws {
    rd = try RenderDevice()
    self.vertexMaterial = vertexMaterial
    pipelines = PipelineCache(rd, vertexMaterial: vertexMaterial)
  }

  /// One eye: position in TB room, centre-eye position and (optionally) up as the engine would fill them.
  static func view(eye: SIMD3<Float>, centreEye: SIMD3<Float>? = nil, fillUp: Bool = true,
                   fovDegrees: Float = 90) -> PLViewUniforms {
    var v = PLViewUniforms()
    let eyeWorld = SIMD3(eye.x, eye.y, -eye.z)
    let viewFromWorld = RenderEngine.translation(eyeWorld).inverse
    let proj = OffscreenViewProvider.projection(fovDegrees: fovDegrees, aspect: 1)
    v.clipFromWorld = proj * viewFromWorld
    v.clipFromTbRoom = proj * viewFromWorld * flip
    v.eyePosTbRoom = SIMD4(eye, 1)
    v.centerEyePosTbRoom = SIMD4(centreEye ?? eye, 1)
    v.centerEyeUpTbRoom = fillUp ? SIMD4(0, 1, 0, 0) : .zero
    v.eyeForwardTbRoom = SIMD4(0, 0, 1, 0)
    return v
  }

  /// Vertices of one particle quad. The CPU quad is deliberately *edge-on* to the eye (it lies in the
  /// plane x = centre.x): drawn as is it would be invisible, so any area on screen is the billboard.
  /// `cpuHalf` is the half-edge of the CPU square; the billboard half-size is the same.
  static func particle(center: SIMD3<Float>, origin: SIMD3<Float>? = nil, cpuHalf: Float = 1,
                       roll: Float = 0, birth: Float = 0, rgba: (UInt8, UInt8, UInt8, UInt8) = (255, 255, 255, 255),
                       uvOrigin: SIMD2<Float> = .zero, uvSize: Float = 1) -> [PLParticleVertex] {
    // Vertex index -> (quad-space corner offset, uv) as StrokeKit GeniusParticlesBrush lays them out.
    let layout: [(SIMD2<Float>, SIMD2<Float>)] = [
      (SIMD2(+1, -1), SIMD2(0, 1)),   // 0: kBr  uv (0, 1)
      (SIMD2(-1, -1), SIMD2(0, 0)),   // 1: kBl  uv (0, 0)
      (SIMD2(+1, +1), SIMD2(1, 1)),   // 2: kFr  uv (1, 1)
      (SIMD2(-1, +1), SIMD2(1, 0)),   // 3: kFl  uv (1, 0)
    ]
    return layout.enumerated().map { i, l in
      var v = PLParticleVertex()
      let corner = center + SIMD3(0, l.0.y, l.0.x) * cpuHalf   // in the plane x = center.x, edge-on to a viewer on the z axis
      v.position = pl_packed_float3(x: corner.x, y: corner.y, z: corner.z)
      v.center = pl_packed_float3(x: center.x, y: center.y, z: center.z)
      let o = origin ?? center
      v.origin = pl_packed_float3(x: o.x, y: o.y, z: o.z)
      let uv = uvOrigin + l.1 * uvSize
      v.uv0 = pl_packed_float4(x: uv.x, y: uv.y, z: roll, w: birth)
      v.color = pl_uchar4(r: rgba.0, g: rgba.1, b: rgba.2, a: rgba.3)
      v.corner = UInt32(i)
      return v
    }
  }

  struct Options {
    var views: [PLViewUniforms]
    var eye = 0
    var material = PLMaterialUniforms()
    var texture: MTLTexture?
    var blend: BlendPreset = .additive
    var time: Float = 100          // seconds since the sketch was loaded
  }

  /// HDR scene colour (rgba, gamma space) after drawing `quads` (each four vertices) from `options.eye`.
  func render(_ quads: [[PLParticleVertex]], _ o: Options) throws -> [SIMD4<Float>] {
    let n = Self.size
    let verts = quads.flatMap { $0 }
    let indices: [UInt32] = quads.indices.flatMap { q -> [UInt32] in
      let b = UInt32(q * 4)
      return [b, b + 1, b + 2, b + 1, b + 3, b + 2]
    }
    let dev = rd.device
    let vbuf = verts.withUnsafeBytes { dev.makeBuffer(bytes: $0.baseAddress!, length: $0.count, options: .storageModeShared)! }
    let ibuf = indices.withUnsafeBytes { dev.makeBuffer(bytes: $0.baseAddress!, length: $0.count, options: .storageModeShared)! }

    var frame = PLFrameUniforms()
    frame.time = SIMD4(o.time / 20, o.time, o.time * 2, o.time * 3)
    frame.xf_CS = matrix_identity_float4x4
    frame.xf_I_CS = matrix_identity_float4x4
    var canvas = PLCanvasUniforms()
    canvas.tbRoomFromCanvas = matrix_identity_float4x4
    canvas.canvasFromTbRoom = matrix_identity_float4x4
    canvas.normalTbRoomFromCanvas = matrix_identity_float4x4
    canvas.params = SIMD4(1, 0, 0, 1)
    var material = o.material
    var viewBytes = [UInt8](repeating: 0, count: 512)
    for (i, v) in o.views.prefix(2).enumerated() {
      withUnsafeBytes(of: v) { src in viewBytes.replaceSubrange(i * 256 ..< i * 256 + 256, with: src) }
    }

    func texture(_ f: MTLPixelFormat, _ label: String) -> MTLTexture {
      let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: f, width: n, height: n, mipmapped: false)
      d.usage = [.renderTarget, .shaderRead]
      d.storageMode = f == .depth32Float ? .private : .shared
      let t = dev.makeTexture(descriptor: d)!
      t.label = label
      return t
    }
    let hdr = texture(.rgba16Float, "harness.hdr")
    let glow = texture(.r16Float, "harness.glow")
    let depth = texture(.depth32Float, "harness.depth")
    let pd = MTLRenderPassDescriptor()
    pd.colorAttachments[0].texture = hdr
    pd.colorAttachments[0].loadAction = .clear
    pd.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
    pd.colorAttachments[0].storeAction = .store
    pd.colorAttachments[1].texture = glow
    pd.colorAttachments[1].loadAction = .clear
    pd.colorAttachments[1].clearColor = MTLClearColor(red: SceneFormats.glowFar, green: 0, blue: 0, alpha: 0)
    pd.colorAttachments[1].storeAction = .store
    pd.depthAttachment.texture = depth
    pd.depthAttachment.loadAction = .clear
    pd.depthAttachment.clearDepth = 0
    pd.depthAttachment.storeAction = .dontCare

    let key = PipelineCache.BrushKey(family: .particle, blend: o.blend, amplified: false, viewCount: 1,
                                     depthFormat: .depth32Float)
    let cb = rd.queue.makeCommandBuffer()!
    let enc = cb.makeRenderCommandEncoder(descriptor: pd)!
    enc.setViewport(MTLViewport(originX: 0, originY: 0, width: Double(n), height: Double(n), znear: 0, zfar: 1))
    enc.setCullMode(.none)
    enc.setRenderPipelineState(try pipelines.brushPipeline(key))
    enc.setDepthStencilState(pipelines.brushDepthState(o.blend))
    enc.setVertexBuffer(vbuf, offset: 0, index: Int(PLBindVertices.rawValue))
    enc.setVertexBytes(&frame, length: MemoryLayout<PLFrameUniforms>.size, index: Int(PLBindFrame.rawValue))
    enc.setFragmentBytes(&frame, length: MemoryLayout<PLFrameUniforms>.size, index: Int(PLBindFrame.rawValue))
    enc.setVertexBytes(viewBytes, length: viewBytes.count, index: Int(PLBindView.rawValue))
    enc.setVertexBytes(&canvas, length: MemoryLayout<PLCanvasUniforms>.size, index: Int(PLBindCanvas.rawValue))
    var dp = PLDrawParams(sliceBase: 0, eyeBase: UInt32(o.eye), pad0: 0, pad1: 0)
    enc.setVertexBytes(&dp, length: MemoryLayout<PLDrawParams>.size, index: Int(PLBindDraw.rawValue))
    enc.setFragmentBytes(&material, length: MemoryLayout<PLMaterialUniforms>.size, index: Int(PLBindMaterial.rawValue))
    if vertexMaterial {
      enc.setVertexBytes(&material, length: MemoryLayout<PLMaterialUniforms>.size, index: Int(PLBindMaterial.rawValue))
    }
    // The vertex stage declares the FFT texture (Embers and Dots read it with AUDIO_REACTIVE; the harness
    // frame has audioFlags.x = 0, so it is never read, but a declared texture is always bound).
    let fftTexture = texture(.rgba32Float, "harness.fft")
    enc.setVertexTexture(fftTexture, index: Int(PLTexFFT.rawValue))
    enc.setVertexSamplerState(SamplerCache(device: dev).state(.clamp), index: Int(PLSamplerAudio.rawValue))
    let tex = o.texture ?? TextureLibrary(device: dev, root: nil).white
    enc.setFragmentTexture(tex, index: Int(PLTexMain.rawValue))
    enc.setFragmentSamplerState(SamplerCache(device: dev).state(.clamp), index: Int(PLSamplerMain.rawValue))
    enc.drawIndexedPrimitives(type: .triangle, indexCount: indices.count, indexType: .uint32, indexBuffer: ibuf,
                              indexBufferOffset: 0)
    enc.endEncoding()
    cb.commit()
    cb.waitUntilCompleted()
    XCTAssertEqual(cb.status, .completed, "\(String(describing: cb.error))")

    var half = [Float16](repeating: 0, count: n * n * 4)
    half.withUnsafeMutableBytes {
      hdr.getBytes($0.baseAddress!, bytesPerRow: n * 8, from: MTLRegionMake2D(0, 0, n, n), mipmapLevel: 0)
    }
    return (0 ..< n * n).map { SIMD4(Float(half[$0 * 4]), Float(half[$0 * 4 + 1]), Float(half[$0 * 4 + 2]), Float(half[$0 * 4 + 3])) }
  }

  // MARK: CPU reference

  /// The four billboard corners (index 0...3) as Particles.cginc OrientParticle_WS computes them.
  static func billboard(center: SIMD3<Float>, halfSize: Float, rotation: Float, camPos: SIMD3<Float>,
                        upIsh: SIMD3<Float> = SIMD3(0, 1, 0)) -> [SIMD3<Float>] {
    let fwd = center - camPos
    let rt = simd_normalize(simd_cross(upIsh, fwd))
    let up = simd_normalize(simd_cross(fwd, rt))
    return (0 ..< 4).map { c in
      let p = halfSize * SIMD2<Float>(c == 1 || c == 3 ? 1 : -1, c == 2 || c == 3 ? 1 : -1)
      let (cs, sn) = (cosf(rotation), sinf(rotation))
      let r = SIMD2(cs * p.x - sn * p.y, sn * p.x + cs * p.y)
      return center + r.x * rt + r.y * up
    }
  }

  /// Pixel position (x right, y down) of a TB room point.
  static func project(_ p: SIMD3<Float>, _ view: PLViewUniforms) -> SIMD2<Float> {
    let c = view.clipFromTbRoom * SIMD4(p, 1)
    let ndc = SIMD2(c.x, c.y) / c.w
    return SIMD2((ndc.x * 0.5 + 0.5) * Float(size), (1 - (ndc.y * 0.5 + 0.5)) * Float(size))
  }

  struct Box { var minX: Float, maxX: Float, minY: Float, maxY: Float
    var width: Float { maxX - minX }
    var height: Float { maxY - minY }
    var centre: SIMD2<Float> { SIMD2((minX + maxX) / 2, (minY + maxY) / 2) }
  }

  static func box(of points: [SIMD2<Float>]) -> Box {
    Box(minX: points.map(\.x).min()!, maxX: points.map(\.x).max()!, minY: points.map(\.y).min()!, maxY: points.map(\.y).max()!)
  }

  /// Bounding box (pixel edges) of the pixels whose summed colour exceeds `threshold`.
  static func litBox(_ px: [SIMD4<Float>], threshold: Float = 0.5) -> Box? {
    var b = Box(minX: .infinity, maxX: -.infinity, minY: .infinity, maxY: -.infinity)
    var any = false
    for y in 0 ..< size {
      for x in 0 ..< size where px[y * size + x].x + px[y * size + x].y + px[y * size + x].z > threshold {
        any = true
        b.minX = min(b.minX, Float(x)); b.maxX = max(b.maxX, Float(x + 1))
        b.minY = min(b.minY, Float(y)); b.maxY = max(b.maxY, Float(y + 1))
      }
    }
    return any ? b : nil
  }

  static func litCount(_ px: [SIMD4<Float>], threshold: Float = 0.5) -> Int {
    px.filter { $0.x + $0.y + $0.z > threshold }.count
  }

  /// Material block of a catalog brush (real `.mat` values and flags).
  static func material(_ name: String) throws -> PLMaterialUniforms {
    let catalog = try BrushCatalog.bundled()
    let table = BrushMaterialTable(catalog: catalog)
    let d = try XCTUnwrap(catalog.descriptor(named: name), name)
    return try XCTUnwrap(table.slot(for: d.guid), name).uniforms
  }

  /// A flat texel colour, uploaded as a texture.
  func solidTexture(_ r: UInt8, _ g: UInt8, _ b: UInt8, _ a: UInt8) -> MTLTexture {
    let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm, width: 4, height: 4, mipmapped: false)
    d.usage = .shaderRead
    let t = rd.device.makeTexture(descriptor: d)!
    var bytes = [UInt8](repeating: 0, count: 64)
    for i in 0 ..< 16 { bytes[i * 4] = r; bytes[i * 4 + 1] = g; bytes[i * 4 + 2] = b; bytes[i * 4 + 3] = a }
    t.replace(region: MTLRegionMake2D(0, 0, 4, 4), mipmapLevel: 0, withBytes: bytes, bytesPerRow: 16)
    return t
  }
}

// MARK: - Billboard maths

final class ParticleBillboardTests: XCTestCase {
  private typealias H = ParticleHarness
  private let centre = SIMD3<Float>(0, 15, 6)

  /// A flat white sprite: generic particle kind (0), no texture sampling beyond the 1x1 white.
  private func options(_ views: [PLViewUniforms], eye: Int = 0) -> H.Options {
    var o = H.Options(views: views, eye: eye)
    o.material.flags = UInt32(PLMatSkipEmpty.rawValue)
    return o
  }

  func testEdgeOnCpuQuadIsDrawnFaceOnAtTheHalfSizeOfTheCpuCorners() throws {
    // The CPU quad lies in the plane x = 0 and is edge-on to a viewer on the z axis: drawn as is it has
    // no area. The billboard must show a square of half-size length(corner - center) / sqrt(2) = 1.
    let h = try H()
    let view = H.view(eye: SIMD3(0, 15, 0))
    let px = try h.render([H.particle(center: centre, cpuHalf: 1)], options([view]))
    let box = try XCTUnwrap(H.litBox(px))
    // Half-size 1 dm at 6 dm with a 90 degree view: 256 / 2 * (1 / 6) = 21.3 px each side.
    XCTAssertEqual(box.width, 42.7, accuracy: 1.5)
    XCTAssertEqual(box.height, 42.7, accuracy: 1.5)
    XCTAssertEqual(box.centre.x, 128, accuracy: 1)
    XCTAssertEqual(box.centre.y, 128, accuracy: 1)
    // A square: nearly every pixel of the box is lit.
    XCTAssertGreaterThan(Float(H.litCount(px)) / (box.width * box.height), 0.95)
  }

  func testQuadMatchesTheCpuReferenceForTwoEyesAndFacesTheCentreEye() throws {
    // Exaggerated eye separation (+-2.5 dm, 140 degree views) so facing the centre eye and facing one's
    // own eye differ measurably. The particle sits off to the side where the difference is largest.
    let h = try H()
    let left = SIMD3<Float>(-2.5, 15, 0), right = SIMD3<Float>(2.5, 15, 0), mid = SIMD3<Float>(0, 15, 0)
    let views = [H.view(eye: left, centreEye: mid, fovDegrees: 140), H.view(eye: right, centreEye: mid, fovDegrees: 140)]
    let c = SIMD3<Float>(2.5, 15.5, 4)
    let half: Float = 1.2
    for e in 0 ..< 2 {
      let px = try h.render([H.particle(center: c, cpuHalf: half, roll: 0.3)], options(views, eye: e))
      let got = try XCTUnwrap(H.litBox(px), "eye \(e)")
      let ref = H.box(of: H.billboard(center: c, halfSize: half, rotation: 0.3, camPos: mid).map { H.project($0, views[e]) })
      XCTAssertGreaterThan(ref.minX, 1, "the reference quad must be inside the frame (eye \(e))")
      XCTAssertLessThan(ref.maxX, Float(H.size) - 1, "eye \(e)")
      XCTAssertEqual(got.minX, ref.minX, accuracy: 1.5, "eye \(e) minX")
      XCTAssertEqual(got.maxX, ref.maxX, accuracy: 1.5, "eye \(e) maxX")
      XCTAssertEqual(got.minY, ref.minY, accuracy: 1.5, "eye \(e) minY")
      XCTAssertEqual(got.maxY, ref.maxY, accuracy: 1.5, "eye \(e) maxY")
      // Negative control: a quad that faced this eye instead would be measurably different.
      let own = H.box(of: H.billboard(center: c, halfSize: half, rotation: 0.3, camPos: [left, right][e]).map { H.project($0, views[e]) })
      let delta = max(abs(own.width - ref.width), abs(own.height - ref.height), abs(own.minX - ref.minX), abs(own.maxY - ref.maxY))
      XCTAssertGreaterThan(delta, 2.5, "eye \(e): facing the centre eye must differ from facing the eye (test would not discriminate)")
    }
  }

  func testBothEyesSeeTheSameQuadForAParticleOnTheCentreAxis() throws {
    // On the axis between the eyes the two views are mirror images: equal extents, mirrored position.
    let h = try H()
    let mid = SIMD3<Float>(0, 15, 0)
    let views = [H.view(eye: SIMD3(-2.5, 15, 0), centreEye: mid, fovDegrees: 120),
                 H.view(eye: SIMD3(2.5, 15, 0), centreEye: mid, fovDegrees: 120)]
    let c = SIMD3<Float>(0, 15.5, 4)
    var boxes: [H.Box] = []
    for e in 0 ..< 2 {
      boxes.append(try XCTUnwrap(H.litBox(try h.render([H.particle(center: c, cpuHalf: 1.2)], options(views, eye: e)))))
    }
    XCTAssertEqual(boxes[0].width, boxes[1].width, accuracy: 1.2)
    XCTAssertEqual(boxes[0].height, boxes[1].height, accuracy: 1.2)
    XCTAssertEqual(boxes[0].centre.y, boxes[1].centre.y, accuracy: 1.2)
    XCTAssertEqual(boxes[0].centre.x + boxes[1].centre.x, Float(H.size), accuracy: 2, "mirrored about the middle of the frame")
  }

  func testCentreEyeUpIsDerivedFromTheClipMatrixWhenTheHostDoesNotFillIt() throws {
    // The engine currently leaves centerEyeUpTbRoom at zero: the shader derives the same up vector
    // from clipFromTbRoom, so the quad is identical.
    let h = try H()
    let c = SIMD3<Float>(-4, 16, 5)
    let filled = try h.render([H.particle(center: c, cpuHalf: 1)], options([H.view(eye: SIMD3(0, 15, 0))]))
    let derived = try h.render([H.particle(center: c, cpuHalf: 1)], options([H.view(eye: SIMD3(0, 15, 0), fillUp: false)]))
    let a = try XCTUnwrap(H.litBox(filled)), b = try XCTUnwrap(H.litBox(derived))
    XCTAssertEqual(a.minX, b.minX, accuracy: 0.6)
    XCTAssertEqual(a.maxX, b.maxX, accuracy: 0.6)
    XCTAssertEqual(a.minY, b.minY, accuracy: 0.6)
    XCTAssertEqual(a.maxY, b.maxY, accuracy: 0.6)
  }

  func testRollRotatesTheQuadInItsOwnPlane() throws {
    // 45 degrees turns the square into a diamond: the bounding box grows by sqrt(2) and the box
    // corners stay empty.
    let h = try H()
    let view = H.view(eye: SIMD3(0, 15, 0))
    let flat = try XCTUnwrap(H.litBox(try h.render([H.particle(center: centre, cpuHalf: 1)], options([view]))))
    let px = try h.render([H.particle(center: centre, cpuHalf: 1, roll: .pi / 4)], options([view]))
    let diamond = try XCTUnwrap(H.litBox(px))
    XCTAssertEqual(diamond.width / flat.width, 1.4142, accuracy: 0.05)
    XCTAssertEqual(diamond.height / flat.height, 1.4142, accuracy: 0.05)
    let n = H.size
    XCTAssertLessThan(px[Int(diamond.minY + 3) * n + Int(diamond.minX + 3)].x, 0.5, "the corner of the box is empty")
    XCTAssertGreaterThan(px[Int(diamond.centre.y) * n + Int(diamond.centre.x)].x, 0.5)
    let ref = H.box(of: H.billboard(center: centre, halfSize: 1, rotation: .pi / 4, camPos: SIMD3(0, 15, 0)).map { H.project($0, view) })
    XCTAssertEqual(diamond.width, ref.width, accuracy: 1.5)
  }

  func testPreviewParticlesShrinkAndVanish() throws {
    // Negative birth time = preview: sizeAdjust = 1 - life01^2, life01 = (t - birth) / 0.2.
    let h = try H()
    let view = H.view(eye: SIMD3(0, 15, 0))
    func width(at t: Float) throws -> Float? {
      var o = options([view])
      o.time = t
      return H.litBox(try h.render([H.particle(center: centre, cpuHalf: 1, birth: -10)], o))?.width
    }
    let born = try XCTUnwrap(width(at: 10))
    XCTAssertEqual(born, 42.7, accuracy: 1.5, "age 0: full size")
    let half = try XCTUnwrap(width(at: 10.1))
    XCTAssertEqual(half / born, 0.75, accuracy: 0.05, "life01 = 0.5: size x 0.75")
    XCTAssertNil(try width(at: 10.2), "life01 = 1: gone")
    XCTAssertNil(try width(at: 11))
  }

  func testPreviewBirthTimeIsNeverReadAsAnAge() throws {
    // The brush preview writes the birth time of preview particles as a negative number (uv0.w), as
    // upstream does. It means "preview": the size shrinks over previewDuration (0.2 s) and the spread
    // uses |birth| for the age. Read as a plain (negative) birth, the age would be time + 10 = 20 s and
    // the particle would already sit at its resting centre instead of its spawn origin.
    let h = try H()
    let view = H.view(eye: SIMD3(0, 15, 0))
    let origin = SIMD3<Float>(-3, 15, 6), rest = SIMD3<Float>(3, 15, 6)
    var o = options([view])
    o.time = 10
    let born = try XCTUnwrap(H.litBox(try h.render([H.particle(center: rest, origin: origin, cpuHalf: 0.6, birth: -10)], o)))
    XCTAssertEqual(born.centre.x, H.project(origin, view).x, accuracy: 1.2, "age 0 relative to |birth|: at the spawn origin")
    func refWidth(at p: SIMD3<Float>, size: Float) -> Float {
      H.box(of: H.billboard(center: p, halfSize: size, rotation: 0, camPos: SIMD3(0, 15, 0)).map { H.project($0, view) }).width
    }
    XCTAssertEqual(born.width, refWidth(at: origin, size: 0.6), accuracy: 1.5, "full size at age 0")
    o.time = 10.1
    let later = try XCTUnwrap(H.litBox(try h.render([H.particle(center: rest, origin: origin, cpuHalf: 0.6, birth: -10)], o)))
    let progress = 1 - expf(-1.539 * 0.1)
    XCTAssertEqual(later.centre.x, H.project(origin + (rest - origin) * progress, view).x, accuracy: 1.5)
    XCTAssertEqual(later.width, refWidth(at: origin + (rest - origin) * progress, size: 0.6 * 0.75), accuracy: 1.5,
                   "life01 = 0.5 after 0.1 s: size x 0.75")
  }

  func testSpreadFansTheParticleOutFromItsOrigin() throws {
    // SpreadProgress = 1 - exp(-1.539 * age): at age 0 the quad is at the spawn origin, later it
    // has moved most of the way to its resting centre.
    let h = try H()
    let view = H.view(eye: SIMD3(0, 15, 0))
    let origin = SIMD3<Float>(-3, 15, 6), rest = SIMD3<Float>(3, 15, 6)
    func centreX(at t: Float) throws -> Float {
      var o = options([view])
      o.time = t
      let b = try XCTUnwrap(H.litBox(try h.render([H.particle(center: rest, origin: origin, cpuHalf: 0.6, birth: 5)], o)), "t=\(t)")
      return b.centre.x
    }
    func expected(_ progress: Float) -> Float {
      H.project(origin + (rest - origin) * progress, view).x
    }
    XCTAssertEqual(try centreX(at: 5), expected(0), accuracy: 1.2)
    let p1 = 1 - expf(-1.539 * 0.5)
    XCTAssertEqual(try centreX(at: 5.5), expected(p1), accuracy: 1.5)
    let p5 = 1 - expf(-1.539 * 5)
    XCTAssertEqual(try centreX(at: 10), expected(p5), accuracy: 1.5)
    // A birth in the future does not push the particle past its origin (age is clamped at 0).
    XCTAssertEqual(try centreX(at: 1), expected(0), accuracy: 1.2)
  }

  func testAmplifiedStereoPassUsesTheSameQuadForBothEyes() throws {
    // The headset path: one layered pass with vertex amplification, both views read from the view
    // array. Run it through the real engine with a mono-offset stereo provider and compare the
    // quad's extents in the two slices.
    var settings = RenderSettings()
    settings.immersion = .full
    settings.placement = .worldOrigin
    settings.bloom.enabled = false
    let rd = try RenderDevice()
    let engine = RenderEngine(renderDevice: rd, settings: settings, textureRoot: RenderTestSupport.tempDirectory("empty"))
    engine.debugShareTransients = true
    let provider = OffscreenViewProvider(device: rd.device, width: 128, height: 128, stereo: true)
    let catalog = try BrushCatalog.bundled()
    let brush = try RenderTestSupport.guid("Smoke", catalog)
    // Canvas space (dm): the head is at (0, 15, 0) looking +z; the particle is 5 dm ahead, slightly right.
    let quad = ParticleEngineSupport.stroke(brush: brush, center: SIMD3(1.5, 15, 5), half: 1.5)
    engine.inbox.post(.resetSketch(boundsMin: .zero, boundsMax: .zero))
    engine.inbox.post(.appendStrokes([quad]))
    var frames = 0
    while (frames < 3 || engine.stats.strokes < 1) && frames < 500 {
      engine.renderOnce(on: provider)
      frames += 1
    }
    let cb = rd.queue.makeCommandBuffer()!
    cb.commit(); cb.waitUntilCompleted()
    let hdr = try XCTUnwrap(engine.debugHDR)
    XCTAssertEqual(hdr.arrayLength, 2)
    var extents: [(w: Int, h: Int, cx: Float)] = []
    for slice in 0 ..< 2 {
      var half = [Float16](repeating: 0, count: 128 * 128 * 4)
      half.withUnsafeMutableBytes {
        hdr.getBytes($0.baseAddress!, bytesPerRow: 128 * 8, bytesPerImage: 128 * 128 * 8,
                     from: MTLRegionMake2D(0, 0, 128, 128), mipmapLevel: 0, slice: slice)
      }
      var minX = 999, maxX = -1, minY = 999, maxY = -1
      var sumX = 0, count = 0
      for y in 0 ..< 128 { for x in 0 ..< 128 where Float(half[(y * 128 + x) * 4]) > 0.3 {
        minX = min(minX, x); maxX = max(maxX, x); minY = min(minY, y); maxY = max(maxY, y); sumX += x; count += 1
      } }
      XCTAssertGreaterThan(count, 100, "slice \(slice) shows the particle")
      extents.append((maxX - minX + 1, maxY - minY + 1, Float(sumX) / Float(max(count, 1))))
    }
    // Both eyes see a square of the same size; only the horizontal parallax differs.
    XCTAssertEqual(extents[0].w, extents[1].w, accuracy: 2)
    XCTAssertEqual(extents[0].h, extents[1].h, accuracy: 2)
    XCTAssertEqual(Double(extents[0].w), Double(extents[0].h), accuracy: 3, "a camera-facing quad is square on screen")
    XCTAssertGreaterThan(extents[0].cx - extents[1].cx, 0.5, "the left eye sees the particle further right: parallax")
  }
}

// MARK: - Engine support

enum ParticleEngineSupport {
  /// One particle as a stroke of `brush` (canvas space, decimetres): origin = centre, so it is at
  /// rest at any time.
  static func stroke(brush: UUID, center: SIMD3<Float>, half: Float, roll: Float = 0, key: UInt64 = 0,
                     rgba: (UInt8, UInt8, UInt8, UInt8) = (255, 255, 255, 255),
                     uvOrigin: SIMD2<Float> = .zero, uvSize: Float = 1) -> PackedStroke {
    let verts = ParticleHarness.particle(center: center, cpuHalf: half, roll: roll, rgba: rgba, uvOrigin: uvOrigin, uvSize: uvSize)
    var bytes: [UInt8] = []
    for var v in verts { withUnsafeBytes(of: &v) { bytes.append(contentsOf: $0) } }
    return PackedStroke(key: key, family: .particle, blend: .additive, brush: brush, cullBackfaces: false,
                        vertices: bytes, indices: [0, 1, 2, 1, 3, 2], vertexCount: 4,
                        boundsMin: center - SIMD3(repeating: half), boundsMax: center + SIMD3(repeating: half))
  }
}

// MARK: - Material table

final class ParticleMaterialTests: XCTestCase {
  private let catalog = try! BrushCatalog.bundled()
  private lazy var table = BrushMaterialTable(catalog: catalog)

  private func slot(_ name: String, file: StaticString = #filePath, line: UInt = #line) throws -> MaterialSlot {
    let d = try XCTUnwrap(catalog.descriptor(named: name), name, file: file, line: line)
    return try XCTUnwrap(table.slot(for: d.guid), name, file: file, line: line)
  }

  func testSixParticleBrushesHaveTheirOwnRecipeBlendAndSprite() throws {
    let expected: [(String, UInt32, BlendPreset)] = [
      ("Bubbles", PLParticleBubbles.rawValue, .additive),
      ("Embers", PLParticleEmbers.rawValue, .additive),
      ("Smoke", PLParticleSmoke.rawValue, .additiveSrcAlpha),
      ("Snow", PLParticleSnow.rawValue, .additiveSrcAlpha),
      ("Stars", PLParticleStars.rawValue, .additive),
      ("Dots", PLParticleDots.rawValue, .additive),
    ]
    for (name, kind, blend) in expected {
      let s = try slot(name)
      XCTAssertFalse(s.isFallback, name)
      XCTAssertFalse(s.isPlaceholder, "\(name): billboard, sprite and animation are ported")
      XCTAssertEqual(s.particleKind, kind, name)
      XCTAssertTrue(s.isParticle, name)
      XCTAssertEqual(s.blend, blend, "\(name): Smoke and Snow are Blend SrcAlpha One, the rest One One")
      XCTAssertTrue(s.samplesMainTexture, "\(name) draws its sprite")
      XCTAssertTrue(s.mainTexturePath?.hasSuffix("/MainTex.png") ?? false, name)
      XCTAssertFalse(s.isBloom, "\(name) has its own HDR maths, not bloomColor")
    }
    // Nothing else is a particle brush.
    for d in catalog.brushes where !["Bubbles", "Embers", "Smoke", "Snow", "Stars", "Dots"].contains(d.name) {
      XCTAssertEqual(table.slot(for: d.guid)?.particleKind ?? 0, 0, d.name)
    }
  }

  func testRealMaterialConstantsReachTheUniformBlock() throws {
    // From the .mat files (decimetres), not from exportManifest's metre values.
    let embers = try slot("Embers").uniforms
    XCTAssertEqual(embers.scrollRate, 0.6, accuracy: 1e-6)
    XCTAssertEqual(embers.scrollDistance.x, 2, accuracy: 1e-6)
    XCTAssertEqual(embers.scrollDistance.y, 6, accuracy: 1e-6)
    XCTAssertEqual(embers.scrollJitterIntensity, 0.3, accuracy: 1e-6)
    XCTAssertEqual(embers.scrollJitterFrequency, 5, accuracy: 1e-6)
    XCTAssertEqual(embers.spreadRate, 1.539, accuracy: 1e-6, "the shader default: the .mat has no _SpreadRate")
    let snow = try slot("Snow").uniforms
    XCTAssertEqual(snow.scrollDistance.y, -3, accuracy: 1e-6)
    XCTAssertEqual(snow.scrollRate, 0.2, accuracy: 1e-6)
    XCTAssertEqual(snow.scrollJitterIntensity, 0.1, accuracy: 1e-6)
    XCTAssertEqual(snow.scrollJitterFrequency, 12, accuracy: 1e-6)
    XCTAssertEqual(try slot("Stars").uniforms.sparkleRate, 5.3, accuracy: 1e-6)
    XCTAssertEqual(try slot("Bubbles").uniforms.scrollRate, 0.5, accuracy: 1e-6)
    XCTAssertEqual(try slot("Bubbles").uniforms.scrollJitterIntensity, 0.02, accuracy: 1e-6)
    let dots = try slot("Dots").uniforms
    XCTAssertEqual(dots.baseGain, 0.4, accuracy: 1e-6)
    XCTAssertEqual(dots.emissionGain, 300, accuracy: 1e-6)
    XCTAssertEqual(dots.tintColor, SIMD4<Float>(1, 1, 1, 1))
    XCTAssertEqual(try slot("Smoke").uniforms.tintColor, SIMD4<Float>(1, 1, 1, 1), "the .mat overrides the 0.5 shader default")
  }

  func testParticleFlagBitsStayOutOfTheOtherFlags() {
    XCTAssertEqual(PLMatParticleKindMask.rawValue, 0xF00)
    XCTAssertEqual(PLMatParticleKindShift.rawValue, 8)
    let others = [PLMatLit, PLMatOpaqueAlpha, PLMatPremultRGB, PLMatTextured, PLMatCutout, PLMatTint, PLMatSkipEmpty, PLMatBloom]
      .map(\.rawValue).reduce(0, |)
    XCTAssertEqual(others & PLMatParticleKindMask.rawValue, 0)
    XCTAssertLessThanOrEqual(PLParticleDots.rawValue, 0xF)
  }

  func testRuntimeSourceCompileExposesTheParticleFunctions() throws {
    // The development fallback concatenates every .metal file: the particle file must compile next
    // to the others (guarded function-constant declarations, no helper in another file).
    let pkg = RenderTestSupport.repoRoot.appendingPathComponent("Packages/PlumeRender/Sources")
    let shaders = pkg.appendingPathComponent("PlumeRender/Shaders")
    let sources = try FileManager.default.contentsOfDirectory(at: shaders, includingPropertiesForKeys: nil)
      .filter { $0.pathExtension == "metal" }
    XCTAssertTrue(sources.contains { $0.lastPathComponent == "Particles.metal" })
    let rd = try RenderDevice()
    let lib = try RenderDevice.compile(device: rd.device,
                                       header: pkg.appendingPathComponent("PlumeShaderTypes/include/PlumeShaderTypes.h"),
                                       sources: sources)
    for name in ["vs_particle", "fs_particle", "vs_brush", "fs_brush"] {
      XCTAssertTrue(lib.functionNames.contains(name), name)
    }
  }
}

// MARK: - Blend and sprites

final class ParticleSpriteTests: XCTestCase {
  private typealias H = ParticleHarness
  private let view = H.view(eye: SIMD3(0, 15, 0))
  private let centre = SIMD3<Float>(0, 15, 6)

  private func centrePixel(_ px: [SIMD4<Float>]) -> SIMD4<Float> { px[(H.size / 2) * H.size + H.size / 2] }

  func testSmokeAndSnowAddAlphaWeightedLightAndTheRestAddFullStrength() throws {
    // Smoke: SrcAlpha One. A half-transparent sprite adds half of its colour; through a `One One`
    // pipeline the same fragment would add all of it (negative control).
    let h = try H()
    var o = H.Options(views: [view])
    o.material = try H.material("Smoke")
    o.texture = h.solidTexture(255, 255, 255, 128)
    o.blend = .additiveSrcAlpha
    let particle = H.particle(center: centre, cpuHalf: 2)
    let srcAlpha = centrePixel(try h.render([particle], o))
    XCTAssertEqual(srcAlpha.x, 128.0 / 255, accuracy: 0.01)
    o.blend = .additive
    let oneOne = centrePixel(try h.render([particle], o))
    XCTAssertEqual(oneOne.x, 1.0, accuracy: 0.01, "One One adds the un-weighted fragment colour")
    // Each brush's catalog blend decides which of the two it gets.
    let catalog = try BrushCatalog.bundled()
    let table = BrushMaterialTable(catalog: catalog)
    for (name, blend) in [("Smoke", BlendPreset.additiveSrcAlpha), ("Snow", .additiveSrcAlpha), ("Bubbles", .additive),
                          ("Embers", .additive), ("Stars", .additive), ("Dots", .additive)] {
      XCTAssertEqual(table.slot(for: try XCTUnwrap(catalog.descriptor(named: name)).guid)?.blend, blend, name)
    }
  }

  func testBubblesSpriteIsASampledRingWithAGlintNotAFilledQuad() throws {
    let h = try H()
    let catalog = try BrushCatalog.bundled()
    let table = BrushMaterialTable(catalog: catalog)
    let slot = try XCTUnwrap(table.slot(for: try XCTUnwrap(catalog.descriptor(named: "Bubbles")).guid))
    let lib = TextureLibrary(device: h.rd.device, root: RenderTestSupport.brushTextures, storageMode: .shared)
    var o = H.Options(views: [view])
    o.material = slot.uniforms
    o.texture = lib.texture(path: try XCTUnwrap(slot.mainTexturePath))
    XCTAssertNotEqual(o.texture?.width, 1, "the real sprite loaded")
    let sprite = try h.render([H.particle(center: centre, cpuHalf: 2, rgba: (80, 200, 255, 255))], o)
    let box = try XCTUnwrap(H.litBox(sprite, threshold: 0.15))
    let fill = Float(H.litCount(sprite, threshold: 0.15)) / (box.width * box.height)
    XCTAssertLessThan(fill, 0.6, "a bubble is a thin ring plus a glint: far from a filled square")
    XCTAssertGreaterThan(fill, 0.02)
    // The ring takes the brush colour; the glint (texture alpha) is added untinted, so it is white.
    let brightest = sprite.max { ($0.x + $0.y + $0.z) < ($1.x + $1.y + $1.z) }!
    XCTAssertGreaterThan(brightest.x, 0.6, "the glint is not tinted by the brush colour")
    // Control: the same quad with the 1x1 white fallback texture fills the whole box.
    o.texture = nil
    let flat = try h.render([H.particle(center: centre, cpuHalf: 2, rgba: (80, 200, 255, 255))], o)
    let flatBox = try XCTUnwrap(H.litBox(flat, threshold: 0.15))
    XCTAssertGreaterThan(Float(H.litCount(flat, threshold: 0.15)) / (flatBox.width * flatBox.height), 0.95)
  }

  func testStarsSpritesAreTheFourAtlasShapesAtFullTwinkle() throws {
    let h = try H()
    let catalog = try BrushCatalog.bundled()
    let table = BrushMaterialTable(catalog: catalog)
    let slot = try XCTUnwrap(table.slot(for: try XCTUnwrap(catalog.descriptor(named: "Stars")).guid))
    let lib = TextureLibrary(device: h.rd.device, root: RenderTestSupport.brushTextures, storageMode: .shared)
    var o = H.Options(views: [view])
    o.material = slot.uniforms
    o.texture = lib.texture(path: try XCTUnwrap(slot.mainTexturePath))
    // 800 * |sin(t * sparkleRate + phase)|^20 peaks where t * 5.3 = pi / 2 (colour alpha 1 => phase 2 pi).
    o.time = Float.pi / 2 / 5.3
    var fills: [Float] = []
    for (ox, oy) in [(0, 0), (0.5, 0), (0, 0.5), (0.5, 0.5)] as [(Float, Float)] {
      let px = try h.render([H.particle(center: centre, cpuHalf: 2, uvOrigin: SIMD2(ox, oy), uvSize: 0.5)], o)
      guard let box = H.litBox(px, threshold: 0.5) else { XCTFail("quadrant \(ox),\(oy) is empty"); continue }
      fills.append(Float(H.litCount(px, threshold: 0.5)) / (box.width * box.height))
    }
    XCTAssertEqual(fills.count, 4)
    XCTAssertLessThan(fills.reduce(0, +) / 4, 0.8, "stars are shapes (X, cross, star, soft disc), not squares: \(fills)")
    XCTAssertTrue(fills.contains { $0 < 0.6 }, "at least one atlas cell is a thin shape: \(fills)")
    // Off the peak of the twinkle the stars are (nearly) dark: the brightness is animated.
    o.time = 0
    let dark = try h.render([H.particle(center: centre, cpuHalf: 2, uvOrigin: SIMD2(0.5, 0.5), uvSize: 0.5)], o)
    XCTAssertEqual(H.litCount(dark, threshold: 0.5), 0)
  }

  func testDotsEmissionBoostsOnlyTheAlphaChannelOfTheSprite() throws {
    // Dots: colour * 0.4 (alpha too), then rgb += rgb * a * 300 where a is that scaled sprite alpha.
    let h = try H()
    var o = H.Options(views: [view])
    o.material = try H.material("Dots")
    o.texture = h.solidTexture(200, 200, 200, 255)
    let px = try h.render([H.particle(center: centre, cpuHalf: 2, rgba: (255, 128, 0, 255))], o)
    let c = px[(H.size / 2) * H.size + H.size / 2]
    // c = (1, 0.502, 0, 1) * 0.4 * (200/255); a = 0.4 * 1 = 0.4; rgb *= 1 + 0.4 * 300 = 121.
    let base: Float = 0.4 * 200.0 / 255
    XCTAssertEqual(c.x, Float(Float16(base * 121)), accuracy: 1.5)
    XCTAssertEqual(c.y, Float(Float16(base * 128.0 / 255 * 121)), accuracy: 1.5)
    XCTAssertEqual(c.z, 0, accuracy: 1e-3)
  }

  func testGenericParticleKindDrawsAColouredSprite() throws {
    // A particle brush the catalog does not know (kind 0): vertex colour * sprite, billboarded.
    let h = try H()
    var o = H.Options(views: [view])
    o.material.flags = UInt32(PLMatTextured.rawValue)
    o.texture = h.solidTexture(255, 0, 0, 255)
    let c = centrePixel(try h.render([H.particle(center: centre, cpuHalf: 2, rgba: (255, 255, 255, 255))], o))
    XCTAssertEqual(c.x, 1, accuracy: 0.01)
    XCTAssertEqual(c.y, 0, accuracy: 0.01)
  }
}

// MARK: - Animation

final class ParticleAnimationTests: XCTestCase {
  private typealias H = ParticleHarness
  private let view = H.view(eye: SIMD3(0, 15, 0))
  private let centre = SIMD3<Float>(0, 15, 6)

  private func centreOfSprite(_ h: H, _ name: String, rgba: (UInt8, UInt8, UInt8, UInt8), time: Float,
                              cpuHalf: Float = 0.8) throws -> SIMD2<Float> {
    var o = H.Options(views: [view])
    o.material = try H.material(name)
    o.time = time
    let px = try h.render([H.particle(center: centre, cpuHalf: cpuHalf, rgba: rgba)], o)
    let box = try XCTUnwrap(H.litBox(px, threshold: 0.3), "\(name) at t=\(time)")
    return box.centre
  }

  func testSnowFallsAlongItsScrollDistanceWhenTheVertexStageSeesTheMaterial() throws {
    // Snow.shader: t = fmod(time * rate + alpha, 1); disp = (t - .5) * _ScrollDistance + jitter.
    let moving = try H(vertexMaterial: true)
    let still = try H(vertexMaterial: false)
    let alpha: UInt8 = 77                        // seed 0.302: t = 0.302 at time 100 (rate 0.2), fade 0.22
    let seed = Float(alpha) / 255
    let m = try H.material("Snow")
    let time: Float = 100
    let t = fmodf(time * m.scrollRate + seed, 1)
    var disp = (t - 0.5) * SIMD3(m.scrollDistance.x, m.scrollDistance.y, m.scrollDistance.z)
    disp.x += sinf(t * m.scrollJitterFrequency + time) * m.scrollJitterIntensity
    disp.z += cosf(t * m.scrollJitterFrequency * 0.5 + time) * m.scrollJitterIntensity
    XCTAssertGreaterThan(abs(disp.y), 0.5, "the test needs a visible fall")

    let atRest = H.project(centre, view)
    let expected = H.project(centre + disp, view)
    let got = try centreOfSprite(moving, "Snow", rgba: (255, 255, 255, alpha), time: time)
    XCTAssertEqual(got.x, expected.x, accuracy: 1.5)
    XCTAssertEqual(got.y, expected.y, accuracy: 1.5)
    XCTAssertGreaterThan(abs(got.y - atRest.y), 8, "it has moved well away from its resting place")
    // Without the material in the vertex stage the particle simply rests.
    let static_ = try centreOfSprite(still, "Snow", rgba: (255, 255, 255, alpha), time: time)
    XCTAssertEqual(static_.x, atRest.x, accuracy: 1.5)
    XCTAssertEqual(static_.y, atRest.y, accuracy: 1.5)
  }

  func testEmbersRiseAndDriftAsEmbersShaderComputes() throws {
    let h = try H(vertexMaterial: true)
    let alpha: UInt8 = 100
    let seed = Float(alpha) / 255
    let m = try H.material("Embers")
    let time: Float = 50.3                       // t01 = 0.1: just born, bright
    let t01 = fmodf(time * m.scrollRate + seed * 10, 1)
    var d = SIMD3(m.scrollDistance.x, m.scrollDistance.y, m.scrollDistance.z) * t01
    d.x += sinf(t01 * m.scrollJitterFrequency + seed * 100 + time + centre.z) * m.scrollJitterIntensity
    d.y += (fmodf(seed * 100, 1) - 0.5) * m.scrollDistance.y * t01
    d.z += cosf(t01 * m.scrollJitterFrequency + seed * 100 + time + centre.x) * m.scrollJitterIntensity
    let expected = H.project(centre + d, view)
    let got = try centreOfSprite(h, "Embers", rgba: (255, 200, 150, alpha), time: time)
    XCTAssertEqual(got.x, expected.x, accuracy: 2)
    XCTAssertEqual(got.y, expected.y, accuracy: 2)
  }

  func testCurlNoiseBrushesDriftSmoothlyAndBoundedly() throws {
    // Bubbles (jitter + curl) and Smoke (curl) move with time but stay near their resting place.
    let h = try H(vertexMaterial: true)
    for name in ["Bubbles", "Smoke"] {
      let rest = H.project(centre, view)
      var positions: [SIMD2<Float>] = []
      for time in stride(from: Float(40), through: 41, by: 0.25) {
        positions.append(try centreOfSprite(h, name, rgba: (255, 255, 255, 255), time: time, cpuHalf: 1.2))
      }
      for p in positions { XCTAssertLessThan(simd_length(p - rest), 90, "\(name) stays within a few decimetres") }
      let spread = positions.map { simd_length($0 - positions[0]) }.max()!
      XCTAssertGreaterThan(spread, 0.7, "\(name) is animated (moved \(spread) px in a second)")
      for (a, b) in zip(positions, positions.dropFirst()) {
        XCTAssertLessThan(simd_length(a - b), 25, "\(name) moves continuously")
      }
    }
  }

  func testStarsAndDotsDoNotMove() throws {
    let h = try H(vertexMaterial: true)
    let rest = H.project(centre, view)
    for (name, time) in [("Stars", Float.pi / 2 / 5.3), ("Dots", 7)] {
      let p = try centreOfSprite(h, name, rgba: (255, 255, 255, 255), time: time)
      XCTAssertEqual(p.x, rest.x, accuracy: 1.2, name)
      XCTAssertEqual(p.y, rest.y, accuracy: 1.2, name)
    }
  }
}

// MARK: - Through the real engine

final class ParticleEngineTests: XCTestCase {
  private typealias T = RenderTestSupport
  private var catalog: BrushCatalog!

  override func setUpWithError() throws {
    catalog = try T.catalog()
  }

  private func brush(_ name: String) throws -> UUID { try T.guid(name, catalog) }

  func testParticleFamilyDrawsASpriteBillboardNotTheCpuQuad() throws {
    // The CPU quad of the stroke lies in the plane x = 0: edge-on to the camera at the origin of the
    // offscreen head pose, so drawn as is nothing shows. Smoke in a flat white sprite adds colour only
    // through the rebuilt billboard.
    let stroke = ParticleEngineSupport.stroke(brush: try brush("Smoke"), center: SIMD3(0, 15, 5), half: 3)
    let scene = try T.render([stroke], catalog: catalog)
    let c = try T.hdrCenter(scene)
    XCTAssertGreaterThan(c.x, 0.5, "the billboard covers the centre of the view")
    let cov = try T.coverage(scene)
    // 3 dm half-size at 5 dm with a 90 degree view: (6 / 10)^2 of the frame = 36 %.
    XCTAssertEqual(cov, 0.36, accuracy: 0.04)
  }

  func testSpriteTextureShapesTheParticleThroughTheEngine() throws {
    // Half of the sprite transparent: Bubbles adds the texture alpha as a white glint, so only the
    // opaque half lights up; without the texture file the 1x1 white fallback fills the quad.
    let id = try brush("Bubbles")
    let stroke = ParticleEngineSupport.stroke(brush: id, center: SIMD3(0, 15, 5), half: 3)
    let half = try T.textureRoot(forBrush: "Bubbles", catalog: catalog) { x, _ in x < 32 ? (0, 0, 0, 0) : (255, 255, 255, 255) }
    let with = try T.coverage(T.render([stroke], textureRoot: half, catalog: catalog))
    let without = try T.coverage(T.render([stroke], catalog: catalog))
    XCTAssertEqual(without, 0.36, accuracy: 0.04)
    XCTAssertEqual(with, 0.18, accuracy: 0.04)
  }

  func testRealParticleSpritesCoverLessThanTheirQuads() throws {
    // PerfTest sketches drawn with the bundled sprites light far less of the frame than the same
    // geometry with white-filled quads (the pre-billboard look was solid squares).
    func coverage(_ file: String, textures: URL) throws -> Double {
      let sketch = try SketchLoader.load(url: T.fixtures.appendingPathComponent(file))
      var settings = RenderSettings()
      settings.immersion = .full
      settings.audio = .off   // Dots has an audio-reactive branch (AudioShaderTests); this checks the plain sprite shapes
      let rd = try RenderDevice()
      let engine = RenderEngine(renderDevice: rd, settings: settings, textureRoot: textures)
      engine.debugShareTransients = true
      let provider = OffscreenViewProvider(device: rd.device, width: 256, height: 256)
      engine.inbox.post(.resetSketch(boundsMin: sketch.boundsMin, boundsMax: sketch.boundsMax))
      engine.inbox.post(.appendStrokes(sketch.strokes))
      var frames = 0
      while (frames < 3 || engine.stats.strokes < sketch.strokes.count) && frames < 2000 {
        engine.renderOnce(on: provider)
        frames += 1
      }
      let cb = rd.queue.makeCommandBuffer()!
      cb.commit(); cb.waitUntilCompleted()
      return try T.coverage(T.Scene(rd: rd, engine: engine, provider: provider))
    }
    let none = T.tempDirectory("none")
    // Bubbles, Dots and Smoke have time-independent sprite colour (no twinkle or fade).
    // (Measured at 256 px: Bubbles 0.75, Dots 0.65, Smoke 0.93 of the white-quad coverage; the sprite shapes
    // themselves are pinned down by ParticleSpriteTests, this is the wiring check.)
    for (file, maxRatio) in [("PerfTest/Bubbles.tilt", 0.9), ("PerfTest/Dots.tilt", 0.8), ("PerfTest/Smoke.tilt", 0.98)] {
      let textured = try coverage(file, textures: T.brushTextures)
      let solid = try coverage(file, textures: none)
      XCTAssertGreaterThan(solid, 0.03, file)
      XCTAssertLessThan(textured, solid * maxRatio, "\(file): textured \(textured) vs white quads \(solid)")
    }
  }
}
