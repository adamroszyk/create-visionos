// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// Helpers for the brush-material tests: synthetic PNGs and quads, an offscreen scene that renders
// them through the real RenderEngine, and HDR scene readback (the pre-composite colour).

import CoreGraphics
import Foundation
import ImageIO
import Metal
import UniformTypeIdentifiers
import XCTest
import BrushKit
import PlumeShaderTypes
import StrokeKit
@testable import PlumeRender

enum RenderTestSupport {
  /// .../plume-visionos (this file is Packages/PlumeRender/Tests/PlumeRenderTests/<file>).
  static let repoRoot: URL = {
    var u = URL(fileURLWithPath: #filePath)
    for _ in 0 ..< 5 { u.deleteLastPathComponent() }
    return u
  }()
  static let brushTextures = repoRoot.appendingPathComponent("Resources/Brushes", isDirectory: true)
  static let fixtures = repoRoot.appendingPathComponent("Packages/PlumeCore/Fixtures/TiltBrush", isDirectory: true)

  static func tempDirectory(_ label: String) -> URL {
    let u = FileManager.default.temporaryDirectory
      .appendingPathComponent("plume-render-tests-\(label)-\(UUID().uuidString)", isDirectory: true)
    try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
    return u
  }

  /// Writes an RGBA8 PNG with straight (non-premultiplied) alpha.
  static func writePNG(_ url: URL, width: Int, height: Int, _ pixel: (_ x: Int, _ y: Int) -> (UInt8, UInt8, UInt8, UInt8)) {
    try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    var bytes = [UInt8](repeating: 0, count: width * height * 4)
    for y in 0 ..< height {
      for x in 0 ..< width {
        let (r, g, b, a) = pixel(x, y)
        let i = (y * width + x) * 4
        bytes[i] = r; bytes[i + 1] = g; bytes[i + 2] = b; bytes[i + 3] = a
      }
    }
    let provider = CGDataProvider(data: Data(bytes) as CFData)!
    let img = CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4,
                      space: CGColorSpaceCreateDeviceRGB(),
                      bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.last.rawValue),
                      provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)!
    let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)!
    CGImageDestinationAddImage(dest, img, nil)
    precondition(CGImageDestinationFinalize(dest), "PNG write failed")
  }

  /// A uniform-colour PNG at the descriptor's main texture path, under a fresh texture root.
  static func textureRoot(forBrush name: String, catalog: BrushCatalog, width: Int = 64, height: Int = 64,
                          _ pixel: (_ x: Int, _ y: Int) -> (UInt8, UInt8, UInt8, UInt8)) throws -> URL {
    let table = BrushMaterialTable(catalog: catalog)
    let d = try XCTUnwrap(catalog.descriptor(named: name), "brush \(name)")
    let path = try XCTUnwrap(table.slot(for: d.guid)?.mainTexturePath, "\(name) has no sampled main texture")
    let root = tempDirectory("tex")
    writePNG(root.appendingPathComponent(path), width: width, height: height, pixel)
    return root
  }

  /// A quad in canvas space (Unity left-handed decimetres) facing the camera at the default
  /// offscreen head pose (0, 1.5, 0) with `.worldOrigin` placement. At z = 5 (0.5 m away) the 90
  /// degree view sees +-5 dm, so the default half-size of 6 dm fills the frame (and a little more
  /// up to z = 6). u runs left to right, v bottom to top, both 0 ... 1.
  static func quad(brush: UUID?, blend: BlendPreset = .opaque, rgba: (UInt8, UInt8, UInt8, UInt8) = (255, 255, 255, 255),
                   z: Float = 5, half: Float = 6, centerX: Float = 0, key: UInt64 = 0) -> PackedStroke {
    var bytes: [UInt8] = []
    let corners: [(Float, Float)] = [(0, 0), (1, 0), (1, 1), (0, 1)]
    for (u, v) in corners {
      var vert = PLStrokeVertex()
      vert.position = pl_packed_float3(x: centerX + (u * 2 - 1) * half, y: 15 + (v * 2 - 1) * half, z: z)
      vert.normal = pl_packed_float3(x: 0, y: 0, z: -1)
      vert.tangent = pl_packed_float4(x: 1, y: 0, z: 0, w: 1)
      vert.uv0 = pl_packed_float3(x: u, y: v, z: 0)
      vert.color = pl_uchar4(r: rgba.0, g: rgba.1, b: rgba.2, a: rgba.3)
      withUnsafeBytes(of: &vert) { bytes.append(contentsOf: $0) }
    }
    return PackedStroke(key: key, family: .stroke, blend: blend, brush: brush, cullBackfaces: false,
                        vertices: bytes, indices: [0, 1, 2, 0, 2, 3], vertexCount: 4,
                        boundsMin: SIMD3(-half, 15 - half, z), boundsMax: SIMD3(half, 15 + half, z))
  }

  struct Scene {
    let rd: RenderDevice
    let engine: RenderEngine
    let provider: OffscreenViewProvider
  }

  /// Renders `strokes` offscreen through the real engine (square target, mono, `.worldOrigin`).
  static func render(_ strokes: [PackedStroke], textureRoot: URL? = nil, catalog: BrushCatalog? = nil,
                     immersion: ImmersionMode = .full, size: Int = 128, fullImmersionDepth: Bool = true,
                     bloom: Bool = false, configure: ((inout RenderSettings) -> Void)? = nil) throws -> Scene {
    var settings = RenderSettings()
    settings.immersion = immersion
    settings.fullImmersionDepth = fullImmersionDepth
    settings.placement = .worldOrigin
    // Audio-reactive brushes animate with the synthetic groove by default; tests freeze the clock
    // (`timeOverride`) and opt in to audio (`$0.audio = .synthetic(bpm: 120)`) explicitly.
    settings.audio = .off
    configure?(&settings)
    // Bloom adds a sub-LSB veil, so empty pixels are no longer exactly zero; these tests check
    // material behaviour, and BloomTests covers bloom itself.
    settings.bloom.enabled = bloom
    let rd = try RenderDevice()
    // A texture root that does not exist keeps `nil` from falling back to the repo's textures.
    let root = textureRoot ?? tempDirectory("empty")
    let engine = RenderEngine(renderDevice: rd, settings: settings, textureRoot: root, catalog: catalog)
    engine.debugShareTransients = true
    let provider = OffscreenViewProvider(device: rd.device, width: size, height: size)
    engine.inbox.post(.resetSketch(boundsMin: .zero, boundsMax: .zero))
    engine.inbox.post(.appendStrokes(strokes))
    var frames = 0
    while (frames < 3 || engine.stats.strokes < strokes.count) && frames < 500 {
      engine.renderOnce(on: provider)
      frames += 1
    }
    let cb = rd.queue.makeCommandBuffer()!
    cb.commit(); cb.waitUntilCompleted()
    return Scene(rd: rd, engine: engine, provider: provider)
  }

  /// HDR scene colour (gamma space, before the composite pass) of the last frame, row-major RGBA.
  static func hdrPixels(_ s: Scene) throws -> (pixels: [SIMD4<Float>], width: Int, height: Int) {
    let hdr = try XCTUnwrap(s.engine.debugHDR)
    let w = hdr.width, h = hdr.height
    var half = [Float16](repeating: 0, count: w * h * 4)
    half.withUnsafeMutableBytes {
      hdr.getBytes($0.baseAddress!, bytesPerRow: w * 8, bytesPerImage: w * h * 8,
                   from: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0, slice: 0)
    }
    var out = [SIMD4<Float>](repeating: .zero, count: w * h)
    for i in 0 ..< w * h {
      out[i] = SIMD4(Float(half[i * 4]), Float(half[i * 4 + 1]), Float(half[i * 4 + 2]), Float(half[i * 4 + 3]))
    }
    return (out, w, h)
  }

  static func hdrCenter(_ s: Scene) throws -> SIMD4<Float> {
    let (p, w, h) = try hdrPixels(s)
    return p[(h / 2) * w + w / 2]
  }

  /// Fraction of pixels whose HDR colour is clearly brighter than the cleared background.
  static func coverage(_ s: Scene) throws -> Double {
    let (p, _, _) = try hdrPixels(s)
    let lit = p.filter { $0.x + $0.y + $0.z > 0.3 }.count
    return Double(lit) / Double(p.count)
  }

  static func catalog() throws -> BrushCatalog { try BrushCatalog.bundled() }

  static func guid(_ name: String, _ catalog: BrushCatalog) throws -> UUID {
    try XCTUnwrap(catalog.descriptor(named: name), "brush \(name)").guid
  }
}
