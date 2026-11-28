// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// Brush textures and samplers (renderer-spec 6.5 `TextureLibrary` / `SamplerCache`, v1).
//
// Textures are PNGs under a pluggable root (the app bundle's `Brushes` folder, or the repo's
// `Resources/Brushes` for the CLI and tests). Descriptor paths ("Marker-<guid>/MainTex.png") are
// relative to that root. The gamma rule (ADR 0006): Tilt Brush runs in a Gamma colour-space
// project, so textures are sampled raw. They are loaded with `.SRGB: false` and are never an
// `_srgb` format. Alpha stays straight (not premultiplied): cut-outs test the raw alpha.
//
// A missing file never breaks drawing: it is replaced by a 1x1 white texture and one log line.
//
// `_BumpMap` files are loaded as tangent-space normal maps (TextureImportTable.NormalMapImport): the shipped height
// maps are converted on the CPU at load, the way Unity's importer did (`NormalMapConverter`).

import CoreGraphics
import Foundation
import Metal
import MetalKit
import QuartzCore

private let log = PlumeLogger("textures")

public final class TextureLibrary: @unchecked Sendable {
  /// Folder that descriptor texture paths are relative to. nil: nothing is ever found (all white).
  public let root: URL?
  private let device: MTLDevice
  private let loader: MTKTextureLoader
  private let storageMode: MTLStorageMode
  private let lock = NSLock()
  private var cache: [String: MTLTexture] = [:]
  private var missingPaths: Set<String> = []
  private var loads = 0
  private var loadSeconds = 0.0
  /// 1x1 opaque white (the stand-in for missing and unset textures).
  public let white: MTLTexture
  /// 1x1 flat tangent-space normal (0.5, 0.5, 1): the stand-in for an unset `_BumpMap`.
  public let flatNormal: MTLTexture

  /// - Parameter storageMode: `.private` on the headset. Tests pass `.shared` to read texels back.
  public init(device: MTLDevice, root: URL?, storageMode: MTLStorageMode = .private) {
    self.device = device
    self.root = root
    self.storageMode = storageMode
    self.loader = MTKTextureLoader(device: device)
    let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm, width: 1, height: 1, mipmapped: false)
    d.usage = .shaderRead
    d.storageMode = .shared
    white = device.makeTexture(descriptor: d)!
    white.label = "Plume.Texture.white1x1"
    var px: [UInt8] = [255, 255, 255, 255]
    white.replace(region: MTLRegionMake2D(0, 0, 1, 1), mipmapLevel: 0, withBytes: &px, bytesPerRow: 4)
    flatNormal = device.makeTexture(descriptor: d)!
    flatNormal.label = "Plume.Texture.flatNormal1x1"
    var n: [UInt8] = [128, 128, 255, 255]
    flatNormal.replace(region: MTLRegionMake2D(0, 0, 1, 1), mipmapLevel: 0, withBytes: &n, bytesPerRow: 4)
  }

  /// Where textures are looked for when nobody injects a root: `$PLUME_BRUSH_TEXTURES`, then the
  /// app bundle's `Brushes` folder, then (source checkouts only) the repo's `Resources/Brushes`.
  public static func defaultRoot() -> URL? {
    let fm = FileManager.default
    if let env = ProcessInfo.processInfo.environment["PLUME_BRUSH_TEXTURES"], fm.fileExists(atPath: env) {
      return URL(fileURLWithPath: env, isDirectory: true)
    }
    if let bundled = Bundle.main.resourceURL?.appendingPathComponent("Brushes", isDirectory: true),
       fm.fileExists(atPath: bundled.path) {
      return bundled
    }
    // .../Packages/PlumeRender/Sources/PlumeRender/Textures/TextureLibrary.swift
    var u = URL(fileURLWithPath: #filePath)
    for _ in 0 ..< 6 { u.deleteLastPathComponent() }
    let repo = u.appendingPathComponent("Resources/Brushes", isDirectory: true)
    return fm.fileExists(atPath: repo.path) ? repo : nil
  }

  /// The texture for a descriptor path, loading it on first use. Thread-safe; loads are
  /// serialised. A missing or undecodable file returns `white` and logs once.
  public func texture(path: String) -> MTLTexture {
    lock.lock(); defer { lock.unlock() }
    if let t = cache[path] { return t }
    guard let url = root?.appendingPathComponent(path), FileManager.default.fileExists(atPath: url.path) else {
      return noteMissing(path, reason: root == nil ? "no texture root" : "file not found")
    }
    let settings = TextureImportTable.settings(forPath: path)
    let t0 = CACurrentMediaTime()
    do {
      let options = loaderOptions(mipmaps: settings.mipmaps, storageMode: storageMode)
      var loaded: MTLTexture?
      if let normal = settings.normalMap, normal != .normalMap {
        loaded = try convertedNormalMap(url: url, import: normal, settings: settings, options: options)
      }
      let t = try loaded ?? loader.newTexture(URL: url, options: options)
      t.label = "Plume.Texture.\(path)"
      cache[path] = t
      loads += 1
      loadSeconds += CACurrentMediaTime() - t0
      return t
    } catch {
      return noteMissing(path, reason: "decode failed: \(error.localizedDescription)")
    }
  }

  private func loaderOptions(mipmaps: Bool, storageMode: MTLStorageMode) -> [MTKTextureLoader.Option: Any] {
    [
      .SRGB: false,                                   // gamma data: never decode sRGB
      .generateMipmaps: mipmaps,
      .allocateMipmaps: mipmaps,
      .textureUsage: MTLTextureUsage.shaderRead.rawValue,
      .textureStorageMode: storageMode.rawValue,
    ]
  }

  /// The tangent-space normal map of a grey height file (nil when the file cannot be read back: the caller then loads
  /// it as it is).
  private func convertedNormalMap(url: URL, import normal: NormalMapImport, settings: TextureImportSettings,
                                  options: [MTKTextureLoader.Option: Any]) throws -> MTLTexture? {
    guard case .heightMap(let scale, let sobel) = normal else { return nil }
    // Read the file's texels back through a CPU-visible, mip-less copy (straight alpha, no sRGB decode).
    let source = try loader.newTexture(URL: url, options: loaderOptions(mipmaps: false, storageMode: .shared))
    guard let heights = NormalMapConverter.heights(of: source) else { return nil }
    let rgba = NormalMapConverter.normalMap(heights: heights.values, width: source.width, height: source.height,
                                            heightScale: scale, sobel: sobel,
                                            wrapU: settings.sampler.wrapU != .clamp, wrapV: settings.sampler.wrapV != .clamp)
    return try loader.newTexture(cgImage: NormalMapConverter.image(rgba: rgba, width: source.width, height: source.height),
                                 options: options)
  }

  /// Loads textures on a background queue so the first stroke of a brush does not hitch the
  /// render thread. Safe to call repeatedly.
  public func prefetch(paths: [String]) {
    let unique = Array(Set(paths))
    guard !unique.isEmpty else { return }
    DispatchQueue.global(qos: .userInitiated).async { [self] in
      for p in unique { _ = texture(path: p) }
    }
  }

  /// Descriptor paths that could not be loaded (each was logged once).
  public var missing: Set<String> { lock.lock(); defer { lock.unlock() }; return missingPaths }
  /// Number of textures decoded from disk (stand-ins excluded).
  public var loadedCount: Int { lock.lock(); defer { lock.unlock() }; return loads }
  public var totalLoadSeconds: Double { lock.lock(); defer { lock.unlock() }; return loadSeconds }

  private func noteMissing(_ path: String, reason: String) -> MTLTexture {
    // A missing normal map is a flat one: white would decode to a surface tilted 90 degrees.
    let isBump = TextureImportTable.key(forPath: path)?.hasSuffix("/BumpMap") == true
    let stand = isBump ? flatNormal : white
    cache[path] = stand
    missingPaths.insert(path)
    log.error("texture \(path): \(reason); using a 1x1 \(isBump ? "flat normal" : "white") texture")
    return stand
  }
}

/// Height map -> tangent-space normal map, what Unity's importer does for `convertToNormalMap: 1`.
///
/// Unity does not record its algorithm; this is the standard one with a calibrated strength. The height `h` (grey
/// 0...1, white = high) is differentiated with the plain central difference or a Sobel kernel, both normalised to the
/// per-pixel gradient `g`. `heightScale` is the importer's "Bumpiness", taken relative to the image size: the surface
/// is `z = heightScale * max(width, height) * h` in pixel units, so the slope is `heightScale * max(w, h) * g`. (Across the
/// ten picker height maps `heightScale * width * rms(g)` is 0.5 ... 2.8, where a fixed multiplier would span 20x: the
/// artists dialled each brush to a similar visible strength, which only a size-relative model reproduces.)
/// Output convention is Unity's (and what `UnpackNormal` expects): x = +u (right), y = +v (up in the image), the
/// normal `normalize(-dz/du, -dz/dv, 1)` stored as `n * 0.5 + 0.5` in rgb with alpha 255.
enum NormalMapConverter {
  struct Heights {
    var values: [Float]
  }

  /// Grey height (mean of r, g, b) of a CPU-readable 8-bit texture; nil for a format it cannot read.
  static func heights(of t: MTLTexture) -> Heights? {
    let w = t.width, h = t.height
    let channels: Int, bgr: Bool
    switch t.pixelFormat {
    case .rgba8Unorm: channels = 4; bgr = false
    case .bgra8Unorm: channels = 4; bgr = true
    case .r8Unorm: channels = 1; bgr = false
    default: return nil
    }
    var bytes = [UInt8](repeating: 0, count: w * h * channels)
    bytes.withUnsafeMutableBytes {
      t.getBytes($0.baseAddress!, bytesPerRow: w * channels, from: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0)
    }
    var values = [Float](repeating: 0, count: w * h)
    bytes.withUnsafeBufferPointer { src in
      values.withUnsafeMutableBufferPointer { dst in
        for i in 0 ..< w * h {
          if channels == 1 {
            dst[i] = Float(src[i]) * (1.0 / 255.0)
          } else {
            let r = Int(src[i * 4 + (bgr ? 2 : 0)]), g = Int(src[i * 4 + 1]), b = Int(src[i * 4 + (bgr ? 0 : 2)])
            dst[i] = Float(r + g + b) * (1.0 / 765.0)
          }
        }
      }
    }
    return Heights(values: values)
  }

  /// RGBA8 tangent-space normal map of `heights` (row 0 = top of the image = v 1).
  static func normalMap(heights: [Float], width w: Int, height h: Int, heightScale: Float, sobel: Bool,
                        wrapU: Bool, wrapV: Bool) -> [UInt8] {
    let strength = heightScale * Float(max(w, h))
    var out = [UInt8](repeating: 255, count: w * h * 4)
    heights.withUnsafeBufferPointer { hp in
      out.withUnsafeMutableBufferPointer { op in
        @inline(__always) func at(_ x: Int, _ y: Int) -> Float {
          var xx = x, yy = y
          if wrapU { xx = ((xx % w) + w) % w } else { xx = min(max(xx, 0), w - 1) }
          if wrapV { yy = ((yy % h) + h) % h } else { yy = min(max(yy, 0), h - 1) }
          return hp[yy * w + xx]
        }
        for y in 0 ..< h {
          for x in 0 ..< w {
            var gx: Float, gy: Float
            if sobel {
              gx = (at(x + 1, y - 1) + 2 * at(x + 1, y) + at(x + 1, y + 1)
                  - at(x - 1, y - 1) - 2 * at(x - 1, y) - at(x - 1, y + 1)) * 0.125
              gy = (at(x - 1, y + 1) + 2 * at(x, y + 1) + at(x + 1, y + 1)
                  - at(x - 1, y - 1) - 2 * at(x, y - 1) - at(x + 1, y - 1)) * 0.125
            } else {
              gx = (at(x + 1, y) - at(x - 1, y)) * 0.5
              gy = (at(x, y + 1) - at(x, y - 1)) * 0.5
            }
            // dz/du = strength * gx; image rows run down while v runs up, so dz/dv = -strength * gy.
            let nx = -strength * gx, ny = strength * gy
            let inv = 1 / (nx * nx + ny * ny + 1).squareRoot()
            let o = (y * w + x) * 4
            op[o] = UInt8(max(0, min(255, (nx * inv * 0.5 + 0.5) * 255 + 0.5)))
            op[o + 1] = UInt8(max(0, min(255, (ny * inv * 0.5 + 0.5) * 255 + 0.5)))
            op[o + 2] = UInt8(max(0, min(255, (inv * 0.5 + 0.5) * 255 + 0.5)))
          }
        }
      }
    }
    return out
  }

  /// An opaque RGBA8 image for MTKTextureLoader (alpha is 255, so premultiplication changes nothing).
  static func image(rgba: [UInt8], width: Int, height: Int) -> CGImage {
    let provider = CGDataProvider(data: Data(rgba) as CFData)!
    return CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4,
                   space: CGColorSpaceCreateDeviceRGB(),
                   bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                   provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)!
  }
}

/// One sampler state per distinct `SamplerSettings` (renderer-spec 6.5 `SamplerCache`).
public final class SamplerCache: @unchecked Sendable {
  private let device: MTLDevice
  private let lock = NSLock()
  private var states: [SamplerSettings: MTLSamplerState] = [:]

  public init(device: MTLDevice) { self.device = device }

  public func state(_ s: SamplerSettings) -> MTLSamplerState {
    lock.lock(); defer { lock.unlock() }
    if let st = states[s] { return st }
    func mode(_ w: SamplerSettings.Wrap) -> MTLSamplerAddressMode {
      switch w {
      case .repeat: return .repeat
      case .clamp: return .clampToEdge
      case .mirror: return .mirrorRepeat
      }
    }
    let d = MTLSamplerDescriptor()
    d.sAddressMode = mode(s.wrapU)
    d.tAddressMode = mode(s.wrapV)
    d.minFilter = .linear
    d.magFilter = .linear
    d.mipFilter = s.trilinear ? .linear : .nearest
    d.maxAnisotropy = max(1, min(16, s.anisotropy))
    d.label = "Plume.Sampler.\(s.wrapU)\(s.wrapV).a\(d.maxAnisotropy)\(s.trilinear ? "" : ".bilinear")"
    let st = device.makeSamplerState(descriptor: d)!
    states[s] = st
    return st
  }

  public var count: Int { lock.lock(); defer { lock.unlock() }; return states.count }
}
