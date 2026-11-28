// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// RPL-03: the Sonic Ether "low quality" bloom chain Tilt Brush ships. The pyramid is checked
// against a CPU reference (an impulse reproduces the octave weights, a uniform field the 1.4 %
// dimming, NaN/Inf stay put) and the composite is checked through the real engine, mono and
// layered stereo, with exact HDR values injected between the scene pass and bloom.

import Metal
import PlumeShaderTypes
import XCTest
@testable import PlumeRender

// MARK: - CPU reference

/// One slice of an RGB image with clamp-to-edge reads, in Double.
struct BloomRefImage {
  var width: Int
  var height: Int
  var pixels: [SIMD3<Double>]

  init(width: Int, height: Int, fill: SIMD3<Double> = .zero) {
    self.width = width
    self.height = height
    pixels = [SIMD3<Double>](repeating: fill, count: width * height)
  }

  subscript(x: Int, y: Int) -> SIMD3<Double> {
    get { pixels[min(max(y, 0), height - 1) * width + min(max(x, 0), width - 1)] }
    set { pixels[y * width + x] = newValue }
  }
}

enum BloomRef {
  static func sanitize(_ c: SIMD3<Double>) -> SIMD3<Double> {
    func f(_ v: Double) -> Double { v.isFinite ? min(max(v, 0), Double(BloomPass.clampMax)) : 0 }
    return SIMD3(f(c.x), f(c.y), f(c.z))
  }

  /// `bloom_downsample`: one bilinear tap at uv + 0.5 source texel, each texel sanitised first.
  static func downsample(_ s: BloomRefImage, width w: Int, height h: Int) -> BloomRefImage {
    var out = BloomRefImage(width: w, height: h)
    for y in 0 ..< h {
      for x in 0 ..< w {
        let nx = (2 * x + 1) * s.width, ny = (2 * y + 1) * s.height
        let ix = nx / (2 * w), iy = ny / (2 * h)
        let fx = Double(nx - ix * 2 * w) / Double(2 * w), fy = Double(ny - iy * 2 * h) / Double(2 * h)
        let c00 = sanitize(s[ix, iy]), c10 = sanitize(s[ix + 1, iy])
        let c01 = sanitize(s[ix, iy + 1]), c11 = sanitize(s[ix + 1, iy + 1])
        out[x, y] = (c00 * (1 - fx) + c10 * fx) * (1 - fy) + (c01 * (1 - fx) + c11 * fx) * fy
      }
    }
    return out
  }

  static func bilinear(_ s: BloomRefImage, _ px: Double, _ py: Double) -> SIMD3<Double> {
    let x0 = px.rounded(.down), y0 = py.rounded(.down)
    let fx = px - x0, fy = py - y0
    let ix = Int(x0), iy = Int(y0)
    return (s[ix, iy] * (1 - fx) + s[ix + 1, iy] * fx) * (1 - fy) + (s[ix, iy + 1] * (1 - fx) + s[ix + 1, iy + 1] * fx) * fy
  }

  /// `bloom_blur_v/h`: five bilinear taps along one axis, offsets in texels.
  static func blur(_ s: BloomRefImage, axisX: Bool) -> BloomRefImage {
    var out = BloomRefImage(width: s.width, height: s.height)
    let o = BloomPass.blurOffsets.map(Double.init), wts = BloomPass.blurWeights.map(Double.init)
    for y in 0 ..< s.height {
      for x in 0 ..< s.width {
        var c = s[x, y] * wts[0]
        for l in 1 ... 2 {
          for sign in [1.0, -1.0] {
            let d = sign * o[l]
            c += bilinear(s, Double(x) + (axisX ? d : 0), Double(y) + (axisX ? 0 : d)) * wts[l]
          }
        }
        out[x, y] = c
      }
    }
    return out
  }

  /// The four octaves of the whole chain.
  static func chain(_ source: BloomRefImage) -> [BloomRefImage] {
    let sizes = BloomPass.levelSizes(width: source.width, height: source.height)
    var input = source
    var levels: [BloomRefImage] = []
    for i in 0 ..< BloomPass.octaveCount {
      var level = downsample(input, width: sizes[i].width, height: sizes[i].height)
      for _ in 0 ..< BloomPass.iterations[i] {
        level = blur(blur(level, axisX: false), axisX: true)
      }
      levels.append(level)
      input = level
    }
    return levels
  }

  /// The 5 bilinear taps expressed as the 9 texel weights they reduce to (index = |offset|).
  static func effectiveKernel() -> [Double] {
    var k = [Double](repeating: 0, count: 5)
    k[0] = Double(BloomPass.blurWeights[0])
    for l in 1 ... 2 {
      let o = Double(BloomPass.blurOffsets[l]), w = Double(BloomPass.blurWeights[l])
      let whole = Int(o.rounded(.down)), frac = o - Double(whole)
      k[whole] += w * (1 - frac)
      k[whole + 1] += w * frac
    }
    return k
  }
}

// MARK: - GPU helpers

enum BloomTestGPU {
  /// An rgba16Float array filled from `pixels[slice]` (row-major, `width * height` each).
  static func texture(device: MTLDevice, width: Int, height: Int, slices: [[SIMD3<Float>]],
                      storage: MTLStorageMode = .shared) -> MTLTexture {
    let d = MTLTextureDescriptor()
    d.textureType = .type2DArray
    d.pixelFormat = .rgba16Float
    d.width = width
    d.height = height
    d.arrayLength = slices.count
    d.usage = [.shaderRead]
    d.storageMode = storage
    let t = device.makeTexture(descriptor: d)!
    for (s, px) in slices.enumerated() {
      var half = [Float16](repeating: 0, count: width * height * 4)
      for i in 0 ..< width * height {
        half[i * 4] = Float16(px[i].x); half[i * 4 + 1] = Float16(px[i].y)
        half[i * 4 + 2] = Float16(px[i].z); half[i * 4 + 3] = 1
      }
      half.withUnsafeBytes {
        t.replace(region: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0, slice: s,
                  withBytes: $0.baseAddress!, bytesPerRow: width * 8, bytesPerImage: width * height * 8)
      }
    }
    return t
  }

  static func read(_ t: MTLTexture, slice: Int) -> BloomRefImage {
    let w = t.width, h = t.height
    var half = [Float16](repeating: 0, count: w * h * 4)
    half.withUnsafeMutableBytes {
      t.getBytes($0.baseAddress!, bytesPerRow: w * 8, bytesPerImage: w * h * 8,
                 from: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0, slice: slice)
    }
    var img = BloomRefImage(width: w, height: h)
    for i in 0 ..< w * h { img.pixels[i] = SIMD3(Double(half[i * 4]), Double(half[i * 4 + 1]), Double(half[i * 4 + 2])) }
    return img
  }

  /// Runs the pyramid on `source` and returns its four octaves (CPU-readable).
  static func runPyramid(_ rd: RenderDevice, source: MTLTexture) throws -> [MTLTexture] {
    let pass = try BloomPass(renderDevice: rd)
    pass.debugShare = true
    let cb = rd.queue.makeCommandBuffer()!
    let p = pass.encode(into: cb, source: source)
    cb.commit(); cb.waitUntilCompleted()
    XCTAssertEqual(cb.status, .completed, "\(String(describing: cb.error))")
    return p.levels
  }
}

/// A full engine on an offscreen target, with exact HDR values written into the scene target
/// after the scene pass (so bloom and the composite see them). Pixel coordinates are physical.
final class BloomScene {
  struct Block {
    var slice = 0
    var x: Int, y: Int, w: Int, h: Int
    var value: SIMD4<Float>
  }

  let rd: RenderDevice
  let engine: RenderEngine
  let provider: OffscreenViewProvider
  let bloom: BloomSettings
  let immersion: ImmersionMode
  /// Called once the HDR size is known (first frame); returns the blocks to write that frame.
  var blocks: (_ width: Int, _ height: Int, _ slices: Int) -> [Block] = { _, _, _ in [] }

  init(size: Int = 256, stereo: Bool = false, foveated: Bool = false, immersion: ImmersionMode = .full,
       bloom: BloomSettings = BloomSettings()) throws {
    var settings = RenderSettings()
    settings.immersion = immersion
    settings.placement = .worldOrigin
    settings.bloom = bloom
    self.bloom = bloom
    self.immersion = immersion
    rd = try RenderDevice()
    engine = RenderEngine(renderDevice: rd, settings: settings, textureRoot: RenderTestSupport.tempDirectory("empty"))
    engine.debugShareTransients = true
    var fov = FoveationEmulation(); fov.edgeRate = 0.3; fov.midRate = 0.6
    provider = OffscreenViewProvider(device: rd.device, width: size, height: size, stereo: stereo,
                                     foveation: foveated ? fov : nil)
    if foveated { XCTAssertNotNil(provider.rateMap, "this GPU should support rasterization rate maps") }
    engine.debugAfterScene = { [unowned self] cb, hdr in self.inject(cb, hdr) }
    engine.inbox.post(.resetSketch(boundsMin: .zero, boundsMax: .zero))
    engine.inbox.post(.setPlacement(.worldOrigin))
  }

  private var cache: [MTLBuffer] = []

  private func inject(_ cb: MTLCommandBuffer, _ hdr: MTLTexture) {
    let list = blocks(hdr.width, hdr.height, hdr.arrayLength)
    guard !list.isEmpty, let blit = cb.makeBlitCommandEncoder() else { return }
    cache.removeAll()   // the command buffer retains what it uses
    for b in list {
      var half = [Float16](repeating: 0, count: b.w * b.h * 4)
      for i in 0 ..< b.w * b.h {
        for c in 0 ..< 4 { half[i * 4 + c] = Float16(b.value[c]) }
      }
      let buf = half.withUnsafeBytes { rd.device.makeBuffer(bytes: $0.baseAddress!, length: $0.count, options: .storageModeShared)! }
      cache.append(buf)
      blit.copy(from: buf, sourceOffset: 0, sourceBytesPerRow: b.w * 8, sourceBytesPerImage: b.w * b.h * 8,
                sourceSize: MTLSize(width: b.w, height: b.h, depth: 1), to: hdr, destinationSlice: b.slice,
                destinationLevel: 0, destinationOrigin: MTLOrigin(x: b.x, y: b.y, z: 0))
    }
    blit.endEncoding()
  }

  func render(frames: Int = 3) {
    for _ in 0 ..< frames { engine.renderOnce(on: provider) }
    let cb = rd.queue.makeCommandBuffer()!
    cb.commit(); cb.waitUntilCompleted()
  }

  /// Drawable pixels of a slice as (r, g, b, a) bytes (RGB order), row-major.
  func pixels(slice: Int = 0) -> (px: [SIMD4<Int>], width: Int, height: Int) {
    let raw = provider.rawBytes(slice: slice)
    let w = provider.colorTexture.width, h = provider.colorTexture.height
    var out = [SIMD4<Int>](repeating: .zero, count: w * h)
    for i in 0 ..< w * h {
      out[i] = SIMD4(Int(raw[i * 4 + 2]), Int(raw[i * 4 + 1]), Int(raw[i * 4]), Int(raw[i * 4 + 3]))
    }
    return (out, w, h)
  }

  /// The gray HDR image the blocks of `slice` produce (later blocks win), for the CPU reference.
  func referenceScene(slice: Int, width: Int, height: Int, slices: Int) -> BloomRefImage {
    // The scene pass clears to the clear colour in full immersion, to transparent black otherwise.
    var img = BloomRefImage(width: width, height: height,
                            fill: SIMD3(repeating: immersion == .full ? Double(RenderSettings().fullClearColor.x) : 0))
    for b in blocks(width, height, slices) where b.slice == slice {
      for y in b.y ..< b.y + b.h { for x in b.x ..< b.x + b.w { img[x, y] = SIMD3(repeating: Double(b.value.x)) } }
    }
    return img
  }

  /// Runs the CPU chain over the injected scene and compares the drawable with it: the worst byte
  /// difference over all pixels, and how many differ by more than `tolerance`. `shift` displaces
  /// the reference (negative control: a misaligned expectation must fail).
  func compareToReference(slice: Int = 0, tolerance: Int = 2, shift: (x: Int, y: Int) = (0, 0))
    -> (worst: Int, bad: Int, total: Int) {
    let hdr = engine.debugHDR!
    let scene = referenceScene(slice: slice, width: hdr.width, height: hdr.height, slices: hdr.arrayLength)
    let k = Double(bloom.lerpFactor(for: immersion))
    let levels = k > 0 ? BloomRef.chain(scene) : []
    let cw = BloomPass.compositeWeights
    let w = [Double(cw.x), Double(cw.y), Double(cw.z), Double(cw.w)]
    let p = pixels(slice: slice)
    XCTAssertEqual(p.width, hdr.width); XCTAssertEqual(p.height, hdr.height)
    var worst = 0, bad = 0
    for y in 0 ..< p.height {
      for x in 0 ..< p.width {
        let sx = x + shift.x, sy = y + shift.y
        var c = BloomRef.sanitize(scene[sx, sy]).x
        if k > 0 {
          let u = (Double(sx) + 0.5) / Double(p.width), v = (Double(sy) + 0.5) / Double(p.height)
          var b = 0.0
          for i in 0 ..< 4 {
            b += w[i] * BloomRef.bilinear(levels[i], u * Double(levels[i].width) - 0.5, v * Double(levels[i].height) - 0.5).x
          }
          c = c * (1 - k) + b * k
        }
        let d = abs(p.px[y * p.width + x].x - grayByte(c))
        worst = max(worst, d)
        if d > tolerance { bad += 1 }
      }
    }
    return (worst, bad, p.width * p.height)
  }
}

private func srgbEOTF(_ c: Double) -> Double { c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4) }
private func srgbOETF(_ c: Double) -> Double { c <= 0.0031308 ? c * 12.92 : 1.055 * pow(c, 1 / 2.4) - 0.055 }

/// The byte the composite writes for a gray scene value (the P3 matrix rows sum to 1.0000-1.0003).
func grayByte(_ v: Double) -> Int {
  let lin = srgbEOTF(min(max(v, 0), 1))
  return Int((min(srgbOETF(lin * 1.0001), 1) * 255).rounded())
}

// MARK: - Tests

final class BloomTests: XCTestCase {
  // MARK: Constants

  func testBlurKernelWeightsAndOffsetsMatchUpstream() {
    XCTAssertEqual(BloomPass.blurOffsets, [0, 1.38461, 3.23076])
    XCTAssertEqual(BloomPass.blurWeights, [0.22702, 0.31624, 0.07087])
    // centre once, the other two mirrored: the sum is 1.00124, not 1: every pass gains 0.12 %
    // (upstream's constants, kept).
    let sum = Double(BloomPass.blurWeights[0]) + 2 * Double(BloomPass.blurWeights[1]) + 2 * Double(BloomPass.blurWeights[2])
    XCTAssertEqual(sum, 1.00124, accuracy: 1e-5)
    // The bilinear taps reduce to a 9-texel kernel with the same total and a symmetric shape.
    let k = BloomRef.effectiveKernel()
    XCTAssertEqual(k[0] + 2 * k.dropFirst().reduce(0, +), sum, accuracy: 1e-9)
    XCTAssertEqual(k[1], 0.31624 * (1 - 0.38461), accuracy: 1e-6)
    XCTAssertEqual(k[2], 0.31624 * 0.38461, accuracy: 1e-6)
    XCTAssertEqual(k[3], 0.07087 * (1 - 0.23076), accuracy: 1e-6)
    XCTAssertEqual(k[4], 0.07087 * 0.23076, accuracy: 1e-6)
    XCTAssertTrue(k[0] > k[1] && k[1] > k[2] && k[2] > k[3] && k[3] > k[4], "bell shaped")
  }

  func testCompositeWeightsAndLerpFactor() {
    let w = BloomPass.compositeWeights
    XCTAssertEqual(w.x, 0.5 * 0.3401, accuracy: 1e-6)
    XCTAssertEqual(w.y, 0.6 * 0.3401, accuracy: 1e-6)
    XCTAssertEqual(w.z, 0.6 * 0.3401, accuracy: 1e-6)
    XCTAssertEqual(w.w, 0.45 * 0.3401, accuracy: 1e-6)
    // The fifth octave reads black: three tenths of the nominal 2.5 weight sum is missing.
    XCTAssertEqual(w.x + w.y + w.z + w.w, 0.3401 * 2.15, accuracy: 1e-5)
    var s = BloomSettings()
    XCTAssertEqual(s.lerpFactor(for: .full), expf(0.05) - 1, accuracy: 1e-7)
    XCTAssertEqual(s.lerpFactor(for: .full), 0.051271, accuracy: 1e-5)
    XCTAssertEqual(s.lerpFactor(for: .mixed), 0.5 * s.lerpFactor(for: .full), accuracy: 1e-9, "bloomScale 0.5 mixed")
    s.enabled = false
    XCTAssertEqual(s.lerpFactor(for: .full), 0)
  }

  func testOctaveSizes() {
    let s = BloomPass.levelSizes(width: 1920, height: 1824).map { "\($0.width)x\($0.height)" }
    XCTAssertEqual(s, ["480x456", "160x152", "53x50", "17x16"])
    let tiny = BloomPass.levelSizes(width: 6, height: 3).map { "\($0.width)x\($0.height)" }
    XCTAssertEqual(tiny, ["1x1", "1x1", "1x1", "1x1"], "sizes never drop below one texel")
  }

  /// The development fallback (no metallib: every bundled .metal file concatenated into one
  /// library) still builds with the bloom kernels in it, so no helper or constant name collides.
  func testBloomKernelsCompileFromSource() throws {
    let rd = try RenderDevice()
    // SwiftPM builds a metallib and does not copy the sources into the bundle, so feed the
    // fallback's compiler the source tree directly.
    var pkg = URL(fileURLWithPath: #filePath)
    for _ in 0 ..< 3 { pkg.deleteLastPathComponent() }   // .../Packages/PlumeRender
    let shaders = pkg.appendingPathComponent("Sources/PlumeRender/Shaders")
    let sources = try FileManager.default.contentsOfDirectory(at: shaders, includingPropertiesForKeys: nil)
      .filter { $0.pathExtension == "metal" }
    XCTAssertTrue(sources.contains { $0.lastPathComponent == "Bloom.metal" })
    let lib = try RenderDevice.compile(device: rd.device,
                                       header: pkg.appendingPathComponent("Sources/PlumeShaderTypes/include/PlumeShaderTypes.h"),
                                       sources: sources)
    for name in ["bloom_downsample", "bloom_blur_v", "bloom_blur_h", "fs_composite", "vs_brush"] {
      XCTAssertTrue(lib.functionNames.contains(name), "\(name) missing from the runtime-compiled library")
    }
    for name in ["bloom_downsample", "bloom_blur_v", "bloom_blur_h"] {
      let f = try XCTUnwrap(lib.makeFunction(name: name))
      let pso = try rd.device.makeComputePipelineState(function: f)
      XCTAssertGreaterThanOrEqual(pso.maxTotalThreadsPerThreadgroup, pso.threadExecutionWidth)
    }
  }

  func testCompositeBloomTextureBindingsAreContiguous() {
    XCTAssertEqual(PLTexBloom0.rawValue, 5)
    XCTAssertEqual(PLTexBloom1.rawValue, 6)
    XCTAssertEqual(PLTexBloom2.rawValue, 7)
    XCTAssertEqual(PLTexBloom3.rawValue, 8)
  }

  // MARK: Pyramid against the CPU reference

  /// A single bright pixel reproduces the blur kernel in octave 0 (analytically) and the whole
  /// four-octave chain (against the CPU reference), channels independently.
  func testImpulseReproducesOctaveWeights() throws {
    let rd = try RenderDevice()
    let (w, h) = (256, 256)
    // 4 * 30 + 2: the texel octave 0 point-samples for destination texel 30.
    let (x0, y0) = (122, 114)
    let value = SIMD3<Float>(100, 50, 25)
    var px = [SIMD3<Float>](repeating: .zero, count: w * h)
    px[y0 * w + x0] = value
    let levels = try BloomTestGPU.runPyramid(rd, source: BloomTestGPU.texture(device: rd.device, width: w, height: h, slices: [px]))

    // Octave 0: V then H blur of an impulse = the 9-texel kernel squared (separable).
    let k = BloomRef.effectiveKernel()
    let b0 = BloomTestGPU.read(levels[0], slice: 0)
    XCTAssertEqual(b0.width, 64); XCTAssertEqual(b0.height, 64)
    let peak = Double(value.x) * k[0] * k[0]
    XCTAssertEqual(peak, 5.1537, accuracy: 1e-3, "100 * 0.22702^2")
    func tap(_ d: Int) -> Double { abs(d) < k.count ? k[abs(d)] : 0 }   // the kernel reaches 4 texels
    for dy in -6 ... 6 {
      for dx in -6 ... 6 {
        let expect = SIMD3<Double>(Double(value.x), Double(value.y), Double(value.z)) * (tap(dx) * tap(dy))
        let got = b0[30 + dx, 28 + dy]
        XCTAssertEqual(got.x, expect.x, accuracy: 0.012 * peak, "b0 r at (\(dx), \(dy))")
        XCTAssertEqual(got.y, expect.y, accuracy: 0.012 * peak, "b0 g at (\(dx), \(dy))")
        XCTAssertEqual(got.z, expect.z, accuracy: 0.012 * peak, "b0 b at (\(dx), \(dy))")
      }
    }

    // All octaves against the reference chain.
    var src = BloomRefImage(width: w, height: h)
    src[x0, y0] = SIMD3(Double(value.x), Double(value.y), Double(value.z))
    let ref = BloomRef.chain(src)
    for i in 0 ..< BloomPass.octaveCount {
      let got = BloomTestGPU.read(levels[i], slice: 0)
      XCTAssertEqual(got.width, ref[i].width); XCTAssertEqual(got.height, ref[i].height)
      let top = ref[i].pixels.map(\.x).max()!
      XCTAssertGreaterThan(top, 0.01, "octave \(i) carries energy")
      var worst = 0.0
      for j in 0 ..< got.pixels.count {
        let d = got.pixels[j] - ref[i].pixels[j]
        worst = max(worst, abs(d.x), abs(d.y) * 2, abs(d.z) * 4)   // channels scaled to the same peak
      }
      XCTAssertLessThan(worst, 0.02 * top, "octave \(i): worst deviation \(worst) of peak \(top)")
    }
  }

  /// A uniform field passes through the pyramid scaled by the kernel gain (1.00124 per blur pass:
  /// 2, 6, 10, 14 passes by octave), and the composite weights then sum to 0.7384, not 0.7312.
  func testUniformFieldGainThroughThePyramid() throws {
    let rd = try RenderDevice()
    let v: Float = 0.5
    let tex = BloomTestGPU.texture(device: rd.device, width: 192, height: 160,
                                   slices: [[SIMD3<Float>](repeating: SIMD3(v, v, v), count: 192 * 160)])
    let levels = try BloomTestGPU.runPyramid(rd, source: tex)
    let g = 1.00124
    let passes = [2, 6, 10, 14]
    for i in 0 ..< 4 {
      let img = BloomTestGPU.read(levels[i], slice: 0)
      let expect = Double(v) * pow(g, Double(passes[i]))
      for p in img.pixels where abs(p.x - expect) > 0.004 * expect || abs(p.y - expect) > 0.004 * expect {
        XCTFail("octave \(i): \(p) vs \(expect)"); break
      }
    }
    let b = (0 ..< 4).map { Double(BloomTestGPU.read(levels[$0], slice: 0).pixels[0].x) }
    let w = BloomPass.compositeWeights
    let bloom = Double(w.x) * b[0] + Double(w.y) * b[1] + Double(w.z) * b[2] + Double(w.w) * b[3]
    XCTAssertEqual(bloom / Double(v), 0.7384, accuracy: 0.003)
  }

  func testNaNAndInfDoNotLeakIntoTheirNeighbours() throws {
    let rd = try RenderDevice()
    let (w, h) = (128, 128)
    // Texels the first octave actually samples (4i + 2), plus one it never reads.
    let a = (42, 42), nan = (82, 42), inf = (42, 82), ninf = (82, 82), unread = (83, 43)
    func image(poisoned: Bool) -> MTLTexture {
      var px = [SIMD3<Float>](repeating: .zero, count: w * h)
      px[a.1 * w + a.0] = SIMD3(100, 100, 100)
      // Bad channels read as 0 (per channel: the finite ones are real light and stay).
      px[nan.1 * w + nan.0] = poisoned ? SIMD3(.nan, 5, .nan) : SIMD3(0, 5, 0)
      px[inf.1 * w + inf.0] = poisoned ? SIMD3(.infinity, .infinity, 3) : SIMD3(0, 0, 3)
      px[ninf.1 * w + ninf.0] = poisoned ? SIMD3(-.infinity, 1, 1) : SIMD3(0, 1, 1)
      px[unread.1 * w + unread.0] = poisoned ? SIMD3(.nan, .nan, .nan) : .zero
      return BloomTestGPU.texture(device: rd.device, width: w, height: h, slices: [px])
    }
    let clean = try BloomTestGPU.runPyramid(rd, source: image(poisoned: false))
    let dirty = try BloomTestGPU.runPyramid(rd, source: image(poisoned: true))
    for i in 0 ..< 4 {
      let c = BloomTestGPU.read(clean[i], slice: 0), d = BloomTestGPU.read(dirty[i], slice: 0)
      for j in 0 ..< c.pixels.count {
        XCTAssertTrue(d.pixels[j].x.isFinite && d.pixels[j].y.isFinite && d.pixels[j].z.isFinite, "octave \(i) texel \(j) is not finite")
        XCTAssertEqual(d.pixels[j], c.pixels[j], "octave \(i) texel \(j): a bad texel must act as black, not leak")
        if d.pixels[j] != c.pixels[j] { return }
      }
    }
  }

  func testValuesAreClampedBeforeFilteringAndNegativesAreBlack() throws {
    let rd = try RenderDevice()
    let (w, h) = (64, 64)
    func level0(_ v: Float) throws -> BloomRefImage {
      var px = [SIMD3<Float>](repeating: .zero, count: w * h)
      px[18 * w + 18] = SIMD3(v, v, v)   // 4 * 4 + 2
      let levels = try BloomTestGPU.runPyramid(rd, source: BloomTestGPU.texture(device: rd.device, width: w, height: h, slices: [px]))
      return BloomTestGPU.read(levels[0], slice: 0)
    }
    let huge = try level0(60000)       // above the 30001 ceiling, still a finite half
    let ceiling = try level0(30000)
    let centre = huge[4, 4].x
    XCTAssertEqual(centre, 30001 * 0.22702 * 0.22702, accuracy: 30001 * 0.0003, "60000 is clamped to 30001 before filtering")
    XCTAssertEqual(centre / ceiling[4, 4].x, 30001.0 / 30000.0, accuracy: 3e-3)
    let negative = try level0(-5)
    XCTAssertTrue(negative.pixels.allSatisfy { $0 == .zero }, "negative light is black")
  }

  // MARK: Composite through the engine

  /// Full-frame gray value `v` (alpha 1) injected into every slice.
  private func uniformScene(_ v: Float, immersion: ImmersionMode, bloom: BloomSettings = BloomSettings()) throws -> BloomScene {
    let s = try BloomScene(size: 128, immersion: immersion, bloom: bloom)
    s.blocks = { w, h, n in (0 ..< n).map { .init(slice: $0, x: 0, y: 0, w: w, h: h, value: SIMD4(v, v, v, 1)) } }
    s.render()
    return s
  }

  /// The upstream fact (01b section 4.3): the fifth bloom texture is black, so a uniform field
  /// comes out darker by 0.05127 * (1 - 0.7384) = 1.34 % (1.38 % with an ideal unit-gain kernel).
  func testUniformFieldComesOutAboutOnePointFourPercentDarker() throws {
    let v = 0.9
    let on = try uniformScene(Float(v), immersion: .full)
    let off = try uniformScene(Float(v), immersion: .full, bloom: { var b = BloomSettings(); b.enabled = false; return b }())
    let pOn = on.pixels(), pOff = off.pixels()
    let centre = 64 * pOn.width + 64
    XCTAssertEqual(pOff.px[centre].x, grayByte(v), accuracy: 1, "without bloom the composite is the plain colour transform")
    let ratio = 1 - 0.05127 * (1 - 0.7384)   // 0.98659
    XCTAssertEqual(pOn.px[centre].x, grayByte(v * ratio), accuracy: 1)
    XCTAssertEqual(pOn.px[centre].y, grayByte(v * ratio), accuracy: 1)
    let darker = 1 - Double(pOn.px[centre].x) / Double(pOff.px[centre].x)
    XCTAssertEqual(darker, 0.0134, accuracy: 0.004, "about 1.4 % darker")
    // Uniform everywhere, edges included (clamp-to-edge sampling).
    for p in pOn.px { XCTAssertEqual(p.x, pOn.px[centre].x, accuracy: 1); if abs(p.x - pOn.px[centre].x) > 1 { break } }
  }

  func testMixedImmersionHalvesTheBloomLerp() throws {
    let v = 0.9
    let full = try uniformScene(Float(v), immersion: .full).pixels().px[64 * 128 + 64].x
    let mixed = try uniformScene(Float(v), immersion: .mixed).pixels().px[64 * 128 + 64].x
    // Full dims by 1.34 %, mixed by 0.67 %: half of the byte difference to the undimmed value.
    let plain = Double(grayByte(v))
    XCTAssertEqual(plain - Double(mixed), 0.5 * (plain - Double(full)), accuracy: 1.0)
    XCTAssertGreaterThan(mixed, full, "less dimming in mixed immersion")
  }

  func testBloomOffSkipsThePyramidAndNeverSamplesIt() throws {
    var off = BloomSettings(); off.enabled = false
    let s = try BloomScene(size: 128, immersion: .full, bloom: off)
    s.blocks = { w, h, _ in [.init(x: 0, y: 0, w: w, h: h, value: SIMD4(0, 0, 0, 1)), .init(x: 60, y: 60, w: 8, h: 8, value: SIMD4(40, 40, 40, 1))] }
    s.render()
    let p = s.pixels()
    XCTAssertEqual(p.px[64 * 128 + 64].x, 255)
    XCTAssertEqual(p.px[64 * 128 + 80].x, 0, "no halo without bloom")
  }

  /// A bright block, a dim wide block and a hot pixel: the drawable equals the CPU chain
  /// (pyramid, bilinear upsample in the composite, lerp, clip, transfer curve) texel for texel.
  func testCompositeMatchesTheCPUReference() throws {
    let s = try BloomScene(size: 256, immersion: .full)
    s.blocks = { _, _, _ in [
      .init(x: 120, y: 104, w: 16, h: 16, value: SIMD4(40, 40, 40, 1)),
      .init(x: 30, y: 180, w: 40, h: 24, value: SIMD4(0.4, 0.4, 0.4, 1)),
      .init(x: 200, y: 60, w: 1, h: 1, value: SIMD4(300, 300, 300, 1)),
    ] }
    s.render()
    let cmp = s.compareToReference()
    XCTAssertLessThanOrEqual(cmp.worst, 2, "worst byte difference")
    XCTAssertEqual(cmp.bad, 0)
    // Negative control: a reference displaced by 6 px is clearly different.
    XCTAssertGreaterThan(s.compareToReference(shift: (6, 0)).worst, 8, "the comparison can fail")
    // And the halo is really there: it dims nothing and lights the neighbourhood.
    let p = s.pixels()
    func r(_ x: Int, _ y: Int) -> Int { p.px[y * p.width + x].x }
    XCTAssertGreaterThan(r(144, 112), 15, "halo beside the 40x block")
    XCTAssertGreaterThan(r(144, 112), r(170, 112))
    XCTAssertGreaterThan(r(170, 112), r(235, 112))
    XCTAssertGreaterThan(r(235, 112), 0, "the wide octaves reach far")
  }

  /// Layered stereo: each slice blooms around its own light, from its own slice of the pyramid.
  func testStereoLayeredBloomsEachSliceAroundItsOwnLight() throws {
    let s = try BloomScene(size: 256, stereo: true, immersion: .full)
    let a = (x: 80, y: 88), b = (x: 176, y: 160)
    s.blocks = { _, _, n in
      XCTAssertEqual(n, 2, "layered stereo has two slices")
      return [.init(slice: 0, x: a.x, y: a.y, w: 16, h: 16, value: SIMD4(40, 40, 40, 1)),
              .init(slice: 1, x: b.x, y: b.y, w: 16, h: 16, value: SIMD4(40, 40, 40, 1))]
    }
    s.render()
    for slice in 0 ..< 2 {
      let r = s.compareToReference(slice: slice)
      XCTAssertLessThanOrEqual(r.worst, 2, "slice \(slice): worst byte difference")
      XCTAssertEqual(r.bad, 0, "slice \(slice)")
    }
    // No cross-talk: next to its own light a slice is bright, at the other slice's light it is not.
    let p0 = s.pixels(slice: 0), p1 = s.pixels(slice: 1)
    func r(_ p: (px: [SIMD4<Int>], width: Int, height: Int), _ x: Int, _ y: Int) -> Int { p.px[y * p.width + x].x }
    XCTAssertGreaterThan(r(p0, a.x + 24, a.y + 8), r(p1, a.x + 24, a.y + 8) + 6)
    XCTAssertGreaterThan(r(p1, b.x + 24, b.y + 8), r(p0, b.x + 24, b.y + 8) + 6)
  }

  /// A NaN or Inf scene texel acts as black everywhere: the drawable equals the one rendered
  /// with those texels set to 0, bit for bit, so nothing leaks into neighbouring pixels.
  func testSceneNaNAndInfActAsBlack() throws {
    func render(poisoned: Bool) throws -> [SIMD4<Int>] {
      let s = try BloomScene(size: 128, immersion: .full)
      s.blocks = { w, h, _ in
        let bad: [(x: Int, y: Int, v: Float)] = [(82, 42, .nan), (42, 82, .infinity), (82, 82, -.infinity)]
        return [.init(x: 40, y: 40, w: 8, h: 8, value: SIMD4(30, 30, 30, 1))]
          + bad.map { .init(x: $0.x, y: $0.y, w: 1, h: 1, value: poisoned ? SIMD4($0.v, $0.v, $0.v, 1) : SIMD4(0, 0, 0, 1)) }
      }
      s.render()
      return s.pixels().px
    }
    let clean = try render(poisoned: false), dirty = try render(poisoned: true)
    let differing = zip(dirty, clean).filter { $0 != $1 }.count
    XCTAssertEqual(differing, 0, "pixels that differ from the render with the bad texels set to black")
    XCTAssertLessThanOrEqual(dirty[42 * 128 + 82].x, 3, "a bad texel is black (plus a little halo), not garbage")
  }

  // MARK: Mixed immersion alpha for halo pixels

  /// Halo pixels have alpha from the final (post-bloom) colour, so the compositor invariant half
  /// holds; their glow depth does not exist yet (RPL-08): see the report.
  func testMixedHaloPixelsCarryAlphaFromTheFinalColour() throws {
    let s = try BloomScene(size: 256, immersion: .mixed)
    let cx = 128, cy = 128
    s.blocks = { _, _, _ in [.init(x: cx - 8, y: cy - 8, w: 16, h: 16, value: SIMD4(40, 40, 40, 0))] }   // alpha 0: pure glow
    s.render()
    let p = s.pixels()
    var lit = 0, litNoAlpha = 0
    for q in p.px where q.x + q.y + q.z > 12 {
      lit += 1
      if q.w == 0 { litNoAlpha += 1 }
    }
    XCTAssertGreaterThan(lit, 16 * 16 + 400, "the halo lights far more than the block itself")
    XCTAssertEqual(litNoAlpha, 0)
    let halo = p.px[cy * p.width + cx + 14]
    XCTAssertGreaterThan(halo.w, 0, "alpha follows the post-bloom luminance")
    XCTAssertEqual(Double(halo.w), 0.6 * Double(halo.x), accuracy: 1.5, "gain 0.6 of luma, gray here")
  }

  // MARK: Looking at it

  /// Opt-in (PLUME_BLOOM_DUMP=<dir>): writes PNGs of a synthetic scene (a 100x block, a 20x ring
  /// of dots, a dim gradient) with bloom off and on, mono, foveated and layered stereo, for eyeballing.
  func testDumpSyntheticViews() throws {
    guard let dir = ProcessInfo.processInfo.environment["PLUME_BLOOM_DUMP"] else { throw XCTSkip("set PLUME_BLOOM_DUMP=<dir>") }
    let out = URL(fileURLWithPath: dir, isDirectory: true)
    try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
    func blocks(_ w: Int, _ h: Int, _ n: Int) -> [BloomScene.Block] {
      var list: [BloomScene.Block] = [.init(x: w / 2 - 20, y: h / 2 - 20, w: 40, h: 40, value: SIMD4(100, 100, 100, 1))]
      for i in 0 ..< 24 {
        let a = Double(i) / 24 * 2 * .pi
        list.append(.init(x: w / 2 + Int(cos(a) * Double(w) * 0.32), y: h / 2 + Int(sin(a) * Double(h) * 0.32), w: 3, h: 3, value: SIMD4(20, 8, 2, 1)))
      }
      for x in stride(from: 0, to: w, by: 2) { list.append(.init(x: x, y: h - 24, w: 2, h: 8, value: SIMD4(Float(x) / Float(w), Float(x) / Float(w), Float(x) / Float(w), 1))) }
      return list
    }
    for (name, stereo, foveated) in [("mono", false, false), ("foveated", false, true), ("stereo", true, false)] {
      for on in [false, true] {
        var b = BloomSettings(); b.enabled = on
        let s = try BloomScene(size: 600, stereo: stereo, foveated: foveated, immersion: .full, bloom: b)
        s.blocks = blocks
        s.render()
        try s.provider.writePNG(to: out.appendingPathComponent("synthetic_\(name)_\(on ? "bloom" : "nobloom").png"))
      }
    }
  }

  // MARK: Cost

  /// Measures the pyramid at the headset's drawable size (2 slices of 1920x1824). Opt in with
  /// PLUME_PERF=1; prints GPU milliseconds per frame.
  func testPyramidGPUCostAtHeadsetResolution() throws {
    guard ProcessInfo.processInfo.environment["PLUME_PERF"] == "1" else { throw XCTSkip("set PLUME_PERF=1") }
    let rd = try RenderDevice()
    let pass = try BloomPass(renderDevice: rd)
    let d = MTLTextureDescriptor()
    d.textureType = .type2DArray; d.pixelFormat = .rgba16Float; d.width = 1920; d.height = 1824; d.arrayLength = 2
    d.usage = [.shaderRead, .renderTarget]; d.storageMode = .private
    let src = rd.device.makeTexture(descriptor: d)!
    func gpuMs(_ frames: Int) -> Double {
      let cb = rd.queue.makeCommandBuffer()!
      for _ in 0 ..< frames { _ = pass.encode(into: cb, source: src) }
      cb.commit(); cb.waitUntilCompleted()
      return (cb.gpuEndTime - cb.gpuStartTime) * 1000 / Double(frames)
    }
    _ = gpuMs(5)
    let runs = (0 ..< 5).map { _ in gpuMs(20) }
    print("bloom pyramid, 2 x 1920x1824, \(rd.device.name): GPU ms per frame \(runs.map { String(format: "%.3f", $0) })")
    XCTAssertLessThan(runs.min()!, 5)
  }

  /// Whole-frame GPU time on a headset-sized layered stereo target (2 x 1920x1824) with a real
  /// sketch, bloom on versus off: the difference is the bloom cost (pyramid plus the composite's
  /// four extra taps). Opt in with PLUME_PERF=1.
  func testFrameGPUCostWithAndWithoutBloom() throws {
    guard ProcessInfo.processInfo.environment["PLUME_PERF"] == "1" else { throw XCTSkip("set PLUME_PERF=1") }
    let sketch = try SketchLoader.load(url: RenderTestSupport.fixtures.appendingPathComponent("PerfTest/Light.tilt"))
    func frameMs(bloom: Bool) throws -> (median: Double, min: Double) {
      var settings = RenderSettings()
      settings.immersion = .mixed
      settings.bloom.enabled = bloom
      let rd = try RenderDevice()
      let engine = RenderEngine(renderDevice: rd, settings: settings)
      let provider = OffscreenViewProvider(device: rd.device, width: 1920, height: 1824, stereo: true)
      let times = Box()
      engine.debugFrameCompleted = { times.add(($0.gpuEndTime - $0.gpuStartTime) * 1000) }
      engine.inbox.post(.resetSketch(boundsMin: sketch.boundsMin, boundsMax: sketch.boundsMax))
      engine.inbox.post(.appendStrokes(sketch.strokes))
      while engine.stats.strokes < sketch.strokes.count { engine.renderOnce(on: provider) }
      times.clear()
      for _ in 0 ..< 60 { engine.renderOnce(on: provider) }
      rd.queue.makeCommandBuffer().map { $0.commit(); $0.waitUntilCompleted() }
      let t = times.values.sorted()
      return (t[t.count / 2], t[0])
    }
    let off = try frameMs(bloom: false), on = try frameMs(bloom: true)
    print("frame GPU ms (2 x 1920x1824 layered, Light.tilt, mixed): bloom off median \(String(format: "%.3f", off.median)) min \(String(format: "%.3f", off.min)); bloom on median \(String(format: "%.3f", on.median)) min \(String(format: "%.3f", on.min)); delta median \(String(format: "%.3f", on.median - off.median))")
  }
}

private final class Box: @unchecked Sendable {
  private let lock = NSLock()
  private var v: [Double] = []
  func add(_ x: Double) { lock.lock(); v.append(x); lock.unlock() }
  func clear() { lock.lock(); v.removeAll(); lock.unlock() }
  var values: [Double] { lock.lock(); defer { lock.unlock() }; return v }
}
