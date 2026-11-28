// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// The audio-reactive brushes through the real engine: the visualizer family (Waveform, WaveformFFT,
// WaveformTube, WaveformParticles, NeonPulse, ChromaticWave), the music-reactive vertex stages
// (Light, TaperedHighlighter, SoftHighlighter, VelvetInk) and the audio branches of the genius
// particles (Embers, Snow, Stars, Dots).
//
// Most tests pin the audio inputs exactly with `FixedAudioFeed` (a constant `AudioFrame`: the waveform
// texture, the FFT texture, `_BeatOutput`, `_BeatOutputAccum`), freeze the shader clock with
// `timeOverride` and read the HDR scene target, so each assertion names the shader term it tests.
// A few use the synthetic groove (`.synthetic`) at a beat (t = 4.0: the kick lands on every half
// second) and between beats (t = 4.25) to show that the default look pulses with it.
//
// Pixel conventions: the test quad of RenderTestSupport at z = 5 with half = 5 fills the 128 x 128
// frame exactly, so column c is u = (c + 0.5) / 128 and row r is v = 1 - (r + 0.5) / 128; at that
// depth one decimetre is 12.8 pixels.

import Metal
import simd
import XCTest
import BrushKit
import PlumeShaderTypes
import StrokeKit
@testable import PlumeRender

// MARK: - Support

/// A feed that returns one fixed analysis frame whatever the time: pins each audio input exactly.
final class FixedAudioFeed: AudioFeed, @unchecked Sendable {
  let value: AudioFrame
  init(_ value: AudioFrame) { self.value = value }
  func frame(at seconds: Double) -> AudioFrame { value }
}

extension AudioFrame {
  /// A flat analysis: every waveform texel is `wave` (0.5 = silence), every FFT `.b` texel is `fftB`.
  static func flat(wave: Float = 0.5, fftB: Float = 0, beat: SIMD4<Float> = .zero, accum: SIMD4<Float> = .zero) -> AudioFrame {
    var f = AudioFrame()
    f.beatOutput = beat
    f.beatOutputAccum = accum
    f.waveform = [SIMD4<Float>](repeating: SIMD4(wave, wave, wave, wave), count: AudioFrame.waveformWidth)
    f.fft = [SIMD4<Float>](repeating: SIMD4(0, 0, fftB, 0), count: AudioFrame.fftWidth)
    return f
  }
}

/// One vertex of a hand-built stroke.
struct AudioTestVertex {
  var position: SIMD3<Float>
  var uv: SIMD3<Float>
  var normal = SIMD3<Float>(0, 0, -1)
  var uv1 = SIMD4<Float>.zero
}

class AudioShaderCase: XCTestCase {
  typealias T = RenderTestSupport
  static let size = 128
  let catalog = try! BrushCatalog.bundled()

  func brush(_ name: String) throws -> UUID { try T.guid(name, catalog) }

  /// The synthetic groove at 120 bpm.
  var groove: AudioReactivity { .synthetic(bpm: 120) }
  func pinned(_ f: AudioFrame) -> AudioReactivity { .custom(FixedAudioFeed(f)) }

  /// Renders `strokes` through the real engine with the shader clock frozen at `time`; HDR pixels, row-major.
  func render(_ strokes: [PackedStroke], time: Float = 4.0, audio: AudioReactivity, textureRoot: URL? = nil,
              configure: ((inout RenderSettings) -> Void)? = nil) throws -> [SIMD4<Float>] {
    let s = try T.render(strokes, textureRoot: textureRoot, catalog: catalog) {
      $0.timeOverride = time
      $0.audio = audio
      configure?(&$0)
    }
    return try T.hdrPixels(s).pixels
  }

  /// A full-frame quad of `brush` (u 0...1 left to right, v 0...1 bottom to top).
  func quad(_ name: String, rgba: (UInt8, UInt8, UInt8, UInt8) = (255, 255, 255, 255)) throws -> PackedStroke {
    T.quad(brush: try brush(name), blend: .additive, rgba: rgba, z: 5, half: 5)
  }

  /// A hand-built stroke (family A, or C when the vertices carry uv1) facing the camera.
  func stroke(_ name: String, family: VertexFamily = .stroke, rgba: (UInt8, UInt8, UInt8, UInt8) = (255, 255, 255, 255),
              _ verts: [AudioTestVertex], _ indices: [UInt32]) throws -> PackedStroke {
    var bytes: [UInt8] = []
    for v in verts {
      var base = PLStrokeVertex()
      base.position = pl_packed_float3(x: v.position.x, y: v.position.y, z: v.position.z)
      base.normal = pl_packed_float3(x: v.normal.x, y: v.normal.y, z: v.normal.z)
      base.tangent = pl_packed_float4(x: 1, y: 0, z: 0, w: 1)
      base.uv0 = pl_packed_float3(x: v.uv.x, y: v.uv.y, z: v.uv.z)
      base.color = pl_uchar4(r: rgba.0, g: rgba.1, b: rgba.2, a: rgba.3)
      if family == .lifetimeQuad {
        var q = PLLifetimeQuadVertex(base: base, uv1: pl_packed_float4(x: v.uv1.x, y: v.uv1.y, z: v.uv1.z, w: v.uv1.w))
        withUnsafeBytes(of: &q) { bytes.append(contentsOf: $0) }
      } else {
        withUnsafeBytes(of: &base) { bytes.append(contentsOf: $0) }
      }
    }
    let lo = verts.reduce(SIMD3<Float>(repeating: .greatestFiniteMagnitude)) { simd_min($0, $1.position) }
    let hi = verts.reduce(SIMD3<Float>(repeating: -.greatestFiniteMagnitude)) { simd_max($0, $1.position) }
    return PackedStroke(key: 0, family: family, blend: .additive, brush: try brush(name), cullBackfaces: false,
                        vertices: bytes, indices: indices, vertexCount: verts.count, boundsMin: lo, boundsMax: hi)
  }

  // MARK: Pixels

  func column(_ u: Float) -> Int { Int(u * Float(Self.size)) }
  func row(_ v: Float) -> Int { Int((1 - v) * Float(Self.size)) }
  func at(_ p: [SIMD4<Float>], u: Float, v: Float) -> SIMD4<Float> { p[row(v) * Self.size + column(u)] }
  func luma(_ c: SIMD4<Float>) -> Float { c.x + c.y + c.z }
  /// The cleared background (no test quad reaches the first pixel unless it fills the frame; callers that
  /// fill it use `background()` instead).
  func background() throws -> SIMD4<Float> { try render([], audio: .off)[0] }

  /// Sum of absolute RGB differences.
  func difference(_ a: [SIMD4<Float>], _ b: [SIMD4<Float>]) -> Float {
    zip(a, b).reduce(0) { $0 + abs($1.0.x - $1.1.x) + abs($1.0.y - $1.1.y) + abs($1.0.z - $1.1.z) }
  }

  /// v of the brightest pixel of column `col` (a one-pixel-wide ribbon line).
  func lineV(_ p: [SIMD4<Float>], col: Int) -> Float {
    var best = 0, bestLuma = -Float.infinity
    for r in 0 ..< Self.size {
      let l = luma(p[r * Self.size + col])
      if l > bestLuma { bestLuma = l; best = r }
    }
    return 1 - (Float(best) + 0.5) / Float(Self.size)
  }

  /// Standard deviation of the line position over the columns 8...119.
  func lineSpread(_ p: [SIMD4<Float>]) -> Float {
    let v = (8 ... 119).map { lineV(p, col: $0) }
    let mean = v.reduce(0, +) / Float(v.count)
    return sqrt(v.reduce(0) { $0 + ($1 - mean) * ($1 - mean) } / Float(v.count))
  }

  /// Pixels lighter than the background by more than `margin` (summed RGB).
  func litMask(_ p: [SIMD4<Float>], background bg: SIMD4<Float>, margin: Float = 0.05) -> [Bool] {
    p.map { luma($0) - luma(bg) > margin }
  }

  /// Centroid (column, row) of the lit pixels, and their count.
  func centroid(_ p: [SIMD4<Float>], background bg: SIMD4<Float>, margin: Float = 0.05) -> (x: Float, y: Float, count: Int) {
    var sx: Float = 0, sy: Float = 0, n = 0
    for (i, m) in litMask(p, background: bg, margin: margin).enumerated() where m {
      sx += Float(i % Self.size) + 0.5; sy += Float(i / Self.size) + 0.5; n += 1
    }
    return n == 0 ? (0, 0, 0) : (sx / Float(n), sy / Float(n), n)
  }

  /// Brush.cginc `musicReactiveColor` factor for a colour: color * (0.5 + saturate(sin(beat pi + offset))).
  func reactiveFactor(rgb: SIMD3<Float>, beat: Float) -> Float {
    let val = (3 * rgb.x + 2 * rgb.y + rgb.z) * 1000
    let offset = 2 * Float.pi * fmodf(val, 1)
    return 0.5 + min(max(sinf(beat * 3.14159 + offset), 0), 1)
  }
}

// MARK: - Catalog

final class AudioCatalogTests: AudioShaderCase {
  func testVisualizerBrushesAreRealShadersWithTheirOwnEntryPoints() throws {
    let table = BrushMaterialTable(catalog: catalog)
    let expected: [(brush: String, shader: String, vertex: String, fragment: String, textured: Bool)] = [
      ("Waveform", "Brush/Visualizer/Waveform", "vs_audio_ribbon", "fs_waveform", false),
      ("WaveformFFT", "Brush/Visualizer/WaveformFFT", "vs_audio_ribbon", "fs_waveformfft", false),
      ("WaveformTube", "Brush/Visualizer/WaveformTube", "vs_audio_ribbon", "fs_waveformtube", true),
      ("WaveformParticles", "Brush/Visualizer/WaveformParticles", "vs_waveformparticles", "fs_waveformparticles", true),
      ("NeonPulse", "Brush/Visualizer/WaveformPulse", "vs_audio_ribbon", "fs_waveformpulse", false),
      ("ChromaticWave", "Brush/Visualizer/RainbowTube", "vs_audio_ribbon", "fs_rainbowtube", false),
    ]
    for e in expected {
      let d = try XCTUnwrap(catalog.descriptor(named: e.brush), e.brush)
      XCTAssertEqual(d.material.shader, e.shader, e.brush)
      let slot = try XCTUnwrap(table.slot(for: d.guid), e.brush)
      XCTAssertFalse(slot.isPlaceholder, "\(e.brush) is ported")
      XCTAssertEqual(slot.blend, .additive, "\(e.brush): Blend One One")
      XCTAssertEqual(slot.passes, [ProgramPass(vertex: e.vertex, fragment: e.fragment)], e.brush)
      XCTAssertEqual(slot.uniforms.flags & UInt32(PLMatTextured.rawValue) != 0, e.textured,
                     "\(e.brush): the texture is bound only where the upstream shader samples it")
    }
  }

  func testMusicReactiveBrushesFollowTheirBeatChannel() throws {
    let table = BrushMaterialTable(catalog: catalog)
    // Brush.cginc users: Bloom .y, Additive .w, SoftHighlighter .z, VelvetInk .w (the channel is flag bits 12-13).
    for (brush, channel) in [("TaperedHighlighter", 3), ("SoftHighlighter", 2), ("VelvetInk", 3)] {
      let slot = try XCTUnwrap(table.slot(for: try self.brush(brush)), brush)
      XCTAssertFalse(slot.isPlaceholder, brush)
      XCTAssertEqual(slot.passes, [ProgramPass(vertex: "vs_music_reactive", fragment: "fs_brush")], brush)
      XCTAssertEqual((slot.uniforms.flags >> 12) & 3, UInt32(channel), brush)
    }
    let light = try XCTUnwrap(table.slot(for: try brush("Light")))
    XCTAssertEqual(light.passes, [ProgramPass(vertex: "vs_bloom_audio", fragment: "fs_bloom_audio")])
    XCTAssertNotEqual(light.uniforms.flags & UInt32(PLMatBloom.rawValue), 0, "the Bloom flag stays")
  }
}

// MARK: - Visualizer ribbons

final class VisualizerRibbonTests: AudioShaderCase {
  // Waveform

  func testWaveformLineIsDrawnAtTheLiveWaveformAndPinchedAtTheEnds() throws {
    let q = try quad("Waveform")
    let up = try render([q], audio: pinned(.flat(wave: 0.7)))     // waveform texel r = 0.7 -> waveform = +0.2
    let flat = try render([q], audio: pinned(.flat(wave: 0.5)))   // silence
    XCTAssertEqual(lineV(flat, col: column(0.5)), 0.5, accuracy: 0.03, "a silent waveform is a straight line")
    XCTAssertEqual(lineV(up, col: column(0.5)), 0.7, accuracy: 0.03, "the line is displaced by waveform * envelope")
    // The envelope sin(pi u) holds the ends still: at u = 0.1 the offset is 0.2 * sin(0.1 pi).
    XCTAssertEqual(lineV(up, col: column(0.1)), 0.5 + 0.2 * sin(0.1 * Float.pi), accuracy: 0.03)
    XCTAssertEqual(lineV(up, col: column(0.9)), 0.5 + 0.2 * sin(0.9 * Float.pi), accuracy: 0.03)
  }

  func testWaveformWithoutAudioRipplesWithTheStrokeColour() throws {
    let q = try quad("Waveform", rgba: (255, 120, 40, 255))
    let off = try render([q], audio: .off)
    let silent = try render([q], audio: pinned(.flat()))
    XCTAssertLessThan(lineSpread(silent), 0.012, "AUDIO_REACTIVE with silence is a flat line")
    XCTAssertGreaterThan(lineSpread(off), 0.04, "without audio the line ripples with sin(-30 r _Time.w + ...)")
    // The ripple is the plain animation: it moves with the clock, not with the beat.
    let later = try render([q], time: 4.7, audio: .off)
    XCTAssertGreaterThan(difference(off, later), 50)
  }

  func testWaveformSwingsWiderOnTheBeatThanBetweenBeats() throws {
    let q = try quad("Waveform", rgba: (255, 120, 40, 255))
    let onBeat = try render([q], time: 4.0, audio: groove)
    let between = try render([q], time: 4.25, audio: groove)
    let off = try render([q], time: 4.0, audio: .off)
    XCTAssertGreaterThan(lineSpread(onBeat), 1.4 * lineSpread(between), "the synthetic kick swells the bass waveform")
    XCTAssertGreaterThan(difference(onBeat, off), 200, "AUDIO_REACTIVE changes the look")
  }

  // WaveformFFT

  func testWaveformFFTBarIsAsTallAsTheMirroredSpectrum() throws {
    let q = try quad("WaveformFFT")
    var f = AudioFrame.flat()
    for i in 0 ... 40 { f.fft[i].z = 0.2 }   // texels 0...40: x in [0, 0.16], sampled at x = 0.5 - u
    let p = try render([q], audio: pinned(f))
    let bg = try background()
    func lit(_ u: Float, _ v: Float) -> Bool { luma(at(p, u: u, v: v)) - luma(bg) > 1 }
    XCTAssertTrue(lit(0.45, 0.5), "x = 0.05")
    XCTAssertTrue(lit(0.45, 0.67) && lit(0.45, 0.33), "the bar reaches |v - 0.5| = b = 0.2 ...")
    XCTAssertFalse(lit(0.45, 0.78) || lit(0.45, 0.22), "... and no further")
    XCTAssertFalse(lit(0.2, 0.5), "x = 0.3 has no energy")
    XCTAssertFalse(lit(0.7, 0.5), "x = -0.2 wraps to 0.8: no energy")
    XCTAssertFalse(lit(0.55, 0.5), "the texture is not mirrored: u = 0.55 is x = -0.05 -> 0.95")
    let rows = (0 ..< Self.size).filter { luma(p[$0 * Self.size + column(0.45)]) - luma(bg) > 1 }.count
    XCTAssertEqual(Double(rows), 0.4 * Double(Self.size), accuracy: 4, "bar height = 2 * b of the ribbon")
  }

  func testWaveformFFTInSilenceDrawsNothingAndWithoutAudioTheRipple() throws {
    let q = try quad("WaveformFFT", rgba: (255, 120, 40, 255))
    let bg = try background()
    let silent = try render([q], audio: pinned(.flat()))
    XCTAssertEqual(litMask(silent, background: bg, margin: 0.01).filter { $0 }.count, 0, "no spectrum: no bar")
    let off = try render([q], audio: .off)
    XCTAssertGreaterThan(litMask(off, background: bg).filter { $0 }.count, 300, "the plain look is the colour ripple")
    let onBeat = try render([q], time: 4.0, audio: groove)
    XCTAssertGreaterThan(litMask(onBeat, background: bg).filter { $0 }.count, 100, "the groove has a spectrum")
    XCTAssertGreaterThan(difference(onBeat, off), 200)
  }

  // WaveformTube

  /// Texture whose red channel falls linearly with the row (0 at the top): the sampled value is the sample height.
  private func gradientRoot() throws -> URL {
    try T.textureRoot(forBrush: "WaveformTube", catalog: catalog, width: 8, height: 64) { _, y in (UInt8(y * 4), 255, 255, 255) }
  }
  private func tubeRed(_ p: [SIMD4<Float>]) throws -> Float {
    let gain = try XCTUnwrap(catalog.descriptor(named: "WaveformTube")?.material.floats["EmissionGain"]?.float)
    let boost = 2 * expf(gain * 10)   // bloomColor of white
    return p[row(0.25) * Self.size + column(0.5)].x / boost
  }
  /// What the gradient returns for the Unity texcoord v = `tcY` (inside 0...1): sampled at 1 - v.
  private func gradient(_ tcY: Float) -> Float { ((1 - tcY) * 64 - 0.5) * 4 / 255 }

  func testWaveformTubeScrollsWithTheAccumulatedBeatAndShiftsWithTheWaveform() throws {
    let root = try gradientRoot()
    let q = try quad("WaveformTube")
    // tc.y = v + (u - accum) + (waveform - 0.5) at u = 0.5, v = 0.25.
    let still = try tubeRed(try render([q], audio: pinned(.flat()), textureRoot: root))
    let scrolled = try tubeRed(try render([q], audio: pinned(.flat(accum: SIMD4(0.1, 0, 0, 0))), textureRoot: root))
    let pushed = try tubeRed(try render([q], audio: pinned(.flat(wave: 0.6)), textureRoot: root))
    XCTAssertEqual(still, gradient(0.75), accuracy: 0.02)
    XCTAssertEqual(scrolled, gradient(0.65), accuracy: 0.02, "_BeatOutputAccum.x scrolls the texture along the tube")
    XCTAssertEqual(pushed, gradient(0.85), accuracy: 0.02, "the waveform shifts the texture across it")
    // No AUDIO_REACTIVE branch upstream: silence (and `.off`) show the unshifted texture.
    let off = try tubeRed(try render([q], audio: .off, textureRoot: root))
    XCTAssertEqual(off, still, accuracy: 0.005)
    let moving = try tubeRed(try render([q], time: 4.0, audio: groove, textureRoot: root))
    XCTAssertNotEqual(moving, still, accuracy: 0.02, "the groove moves it")
  }

  // ChromaticWave (RainbowTube)

  func testRainbowTubeSilenceDrawsOneWhiteLineAndTheGrooveSeparatesTheColours() throws {
    let q = try quad("ChromaticWave")
    let bg = try background()
    let silent = try render([q], audio: pinned(.flat()))
    let lit = silent.filter { luma($0) - luma(bg) > 5 }
    XCTAssertGreaterThan(lit.count, 200, "the lines are drawn")
    for c in lit {
      let m = max(c.x, c.y, c.z)
      XCTAssertLessThan(m - min(c.x, c.y, c.z), 0.06 * m + 0.2, "a flat waveform leaves the red, green and blue lines on top of each other")
    }
    let moving = try render([q], audio: groove)
    let separated = moving.filter { max($0.x, $0.y, $0.z) > 20 && min($0.x, $0.y, $0.z) < 0.2 * max($0.x, $0.y, $0.z) }
    XCTAssertGreaterThan(separated.count, 100, "three zooms of the waveform wobble the lines apart: coloured fringes")
    let off = try render([q], audio: .off)
    XCTAssertGreaterThan(off.filter { max($0.x, $0.y, $0.z) > 20 && min($0.x, $0.y, $0.z) < 0.2 * max($0.x, $0.y, $0.z) }.count, 100)
    XCTAssertGreaterThan(difference(moving, off), 500)
  }

  func testRainbowTubeSpinsWithTheAccumulatedBeat() throws {
    let q = try quad("ChromaticWave")
    // y = fmod(v + 4u + 3 accum, 1) = 0.5 -> v = 0.5 - 4u - 3 accum (mod 1); at u = 0.2: v = 0.7 - 3 accum.
    for (accum, expectedV) in [(0.0, 0.7), (0.05, 0.55), (0.1, 0.4)] as [(Float, Float)] {
      let p = try render([q], audio: pinned(.flat(accum: SIMD4(0, 0, accum, 0))))
      XCTAssertEqual(lineV(p, col: column(0.2)), expectedV, accuracy: 0.03, "accum.z = \(accum)")
    }
  }
}

// MARK: - NeonPulse

final class NeonPulseTests: AudioShaderCase {
  /// bloomColor(white, 0.5) = 2 exp(5)
  private let white = 2 * expf(5)

  private func pulseQuad(normal: SIMD3<Float> = SIMD3(0, 0, -1)) throws -> PackedStroke {
    let c: [(Float, Float)] = [(0, 0), (1, 0), (1, 1), (0, 1)]
    return try stroke("NeonPulse", rgba: (255, 255, 255, 255),
                      c.map { AudioTestVertex(position: SIMD3(($0.0 * 2 - 1) * 5, 15 + ($0.1 * 2 - 1) * 5, 5), uv: SIMD3($0.0, $0.1, 0), normal: normal) },
                      [0, 1, 2, 0, 2, 3])
  }
  /// n . v of the flat quad at (u, v): upstream's `pow(1 - rim, 5)` is its fifth power.
  private func rim(_ u: Float, _ v: Float) -> Float {
    let x = (u - 0.5) * 10, y = (v - 0.5) * 10
    return powf(5 / sqrtf(25 + x * x + y * y), 5)
  }
  private func neon(_ x: Float, mult: Float = 1) -> Float { min(max(powf(10 * min(max(0.2 - x, 0), 1), 5) * mult, 0), 1) }

  func testPulseTravelsWithTheAccumulatedBeat() throws {
    let q = try pulseQuad()
    let bg = try background()
    for accum in [Float(0.5), 0.3] {
      let p = try render([q], audio: pinned(.flat(accum: SIMD4(0, 0, accum, 0))))
      // x = |u - accum|: the pulse is a symmetric bump around u = accum.
      let core = luma(at(p, u: accum, v: 0.5)) / 3
      XCTAssertEqual(core, white * rim(accum, 0.5), accuracy: 0.08 * white, "accum \(accum): bright core")
      XCTAssertGreaterThan(luma(at(p, u: accum + 0.05, v: 0.5)) / 3, 0.5 * white * rim(accum + 0.05, 0.5))
      XCTAssertLessThan(luma(at(p, u: accum + 0.3, v: 0.5)) - luma(bg), 0.5, "accum \(accum): dark outside |u - accum| < 0.2")
      XCTAssertLessThan(luma(at(p, u: accum - 0.3 < 0 ? accum + 0.45 : accum - 0.3, v: 0.5)) - luma(bg), 0.5)
    }
  }

  func testWithoutAudioThePulseRunsOnTheShaderClock() throws {
    let q = try pulseQuad()
    let bg = try background()
    // x = u - 0.75 t: at t = 0.4 the pulse is at u = 0.3; at t = 0.8 at u = 0.6.
    let a = try render([q], time: 0.4, audio: .off)
    let b = try render([q], time: 0.8, audio: .off)
    XCTAssertGreaterThan(luma(at(a, u: 0.3, v: 0.5)) / 3, 0.6 * white * rim(0.3, 0.5))
    XCTAssertLessThan(luma(at(a, u: 0.6, v: 0.5)) - luma(bg), 0.5)
    XCTAssertGreaterThan(luma(at(b, u: 0.6, v: 0.5)) / 3, 0.6 * white * rim(0.6, 0.5))
    XCTAssertLessThan(luma(at(b, u: 0.3, v: 0.5)) - luma(bg), 0.5)
  }

  func testKickWidensTheCoreAndHighPassBrightensIt() throws {
    let q = try pulseQuad()
    let bg = try background()
    // At |u - a| = 0.1133 the unboosted pulse is 0.4853 of full; the kick (_BeatOutput.x = 1) doubles it (saturating).
    let a: Float = 0.5, u: Float = 0.6133
    let quiet = try render([q], audio: pinned(.flat(accum: SIMD4(0, 0, a, 0))))
    let kick = try render([q], audio: pinned(.flat(beat: SIMD4(1, 0, 0, 0), accum: SIMD4(0, 0, a, 0))))
    let x = abs(u - a)
    XCTAssertEqual((luma(at(quiet, u: u, v: 0.5)) - luma(bg)) / 3, white * rim(u, 0.5) * neon(x), accuracy: 0.06 * white)
    XCTAssertEqual((luma(at(kick, u: u, v: 0.5)) - luma(bg)) / 3, white * rim(u, 0.5) * neon(x, mult: 2), accuracy: 0.06 * white)
    XCTAssertGreaterThan(luma(at(kick, u: u, v: 0.5)), 1.5 * luma(at(quiet, u: u, v: 0.5)))
    // _BeatOutput.w = 1 brightens the colour by 1.25 before bloomColor: 1.25^2.2 at the core.
    let hat = try render([q], audio: pinned(.flat(beat: SIMD4(0, 0, 0, 1), accum: SIMD4(0, 0, a, 0))))
    let ratio = (luma(at(hat, u: a, v: 0.5)) - luma(bg)) / (luma(at(quiet, u: a, v: 0.5)) - luma(bg))
    XCTAssertEqual(ratio, powf(1.25, 2.2), accuracy: 0.08)
  }

  func testPulseFadesTowardsTheSilhouette() throws {
    let bg = try background()
    let a: Float = 0.5
    let feed = pinned(.flat(accum: SIMD4(0, 0, a, 0)))
    let facing = try render([try pulseQuad()], audio: feed)
    // Tilt the normal 60 degrees away from the eye: n . v = 0.5, so the emission falls to 0.5^5.
    let tilted = try render([try pulseQuad(normal: SIMD3(0, sinf(.pi / 3), -cosf(.pi / 3)))], audio: feed)
    let dark = try render([try pulseQuad()], audio: pinned(.flat(accum: SIMD4(0, 0, 0.5 + 0.45, 0))))
    let lit = luma(at(facing, u: a, v: 0.5)) - luma(at(dark, u: a, v: 0.5))
    let rimmed = luma(at(tilted, u: a, v: 0.5)) - luma(bg)
    XCTAssertEqual(rimmed / lit, 1.0 / 32.0, accuracy: 0.012)
    // Back faces (normal away from the eye) add nothing: Cull Off without a normal flip.
    let away = try render([try pulseQuad(normal: SIMD3(0, 0, 1))], audio: feed)
    XCTAssertLessThan(luma(at(away, u: a, v: 0.5)) - luma(bg), 0.5)
  }

  func testTheSceneLightsAddASpecularHighlightToTheDarkTube() throws {
    let bg = try background()
    // The pulse is far away; a light straight behind the eye puts the half vector on the normal at the centre.
    let feed = pinned(.flat(accum: SIMD4(0, 0, 0.95, 0)))
    func centre(_ lightColor: SIMD4<Float>) throws -> Float {
      let p = try render([try pulseQuad()], audio: feed) {
        $0.lighting.light0Dir = SIMD4(0, 0, -1, 0)
        $0.lighting.light0Color = lightColor
        $0.lighting.light1Color = .zero
      }
      return luma(at(p, u: 0.5, v: 0.5)) - luma(bg)
    }
    XCTAssertEqual(try centre(.zero), 0, accuracy: 0.02)
    XCTAssertGreaterThan(try centre(SIMD4(1, 1, 1, 1)), 0.5, "smoothness 0.8, specular 0.05, light colour 1")
  }
}

// MARK: - WaveformParticles

final class WaveformParticlesTests: AudioShaderCase {
  /// A 3 dm square sprite at (0, 15, 5) born at `birth` (seconds on the shader clock).
  private func sprite(birth: Float) throws -> PackedStroke {
    let c = SIMD3<Float>(0, 15, 5)
    let o: [(Float, Float)] = [(-1.5, -1.5), (1.5, -1.5), (1.5, 1.5), (-1.5, 1.5)]
    let uv: [(Float, Float)] = [(0, 0), (1, 0), (1, 1), (0, 1)]
    return try stroke("WaveformParticles", family: .lifetimeQuad,
                      o.indices.map { AudioTestVertex(position: c + SIMD3(o[$0].0, o[$0].1, 0), uv: SIMD3(uv[$0].0, uv[$0].1, 0),
                                                       uv1: SIMD4(o[$0].0, o[$0].1, 0, birth)) },
                      [0, 1, 2, 0, 2, 3])
  }

  func testNewParticlesHoldStillAndOldOnesCurlWithTheBeat() throws {
    let bg = try background()
    let time: Float = 12
    // Born now: release = saturate(lifetime * 0.1) = 0, so no displacement whatever the audio does.
    let fresh = try sprite(birth: time)
    let rest = centroid(try render([fresh], time: time, audio: .off), background: bg)
    XCTAssertEqual(rest.x, 64, accuracy: 1)
    XCTAssertEqual(rest.y, 64, accuracy: 1)
    XCTAssertEqual(Double(rest.count), 38.4 * 38.4, accuracy: 120, "a 3 dm square")
    for accum in [Float(0), 1.7] {
      let c = centroid(try render([fresh], time: time, audio: pinned(.flat(accum: SIMD4(accum, 0, 0, 0)))), background: bg)
      XCTAssertEqual(c.x, rest.x, accuracy: 0.6, "accum \(accum)")
      XCTAssertEqual(c.y, rest.y, accuracy: 0.6, "accum \(accum)")
    }
    // Ten seconds old: fully released; the curl noise carries it away, and with audio the noise time is
    // -lifetime * 0.1 + _BeatOutputAccum.x, so it keeps moving with the music.
    let old = try sprite(birth: time - 10)
    var spots: [(Float, Float)] = []
    for audio in [AudioReactivity.off, pinned(.flat()), pinned(.flat(accum: SIMD4(1.1, 0, 0, 0))), pinned(.flat(accum: SIMD4(2.3, 0, 0, 0)))] {
      let c = centroid(try render([old], time: time, audio: audio), background: bg)
      XCTAssertEqual(Double(c.count), 38.4 * 38.4, accuracy: 150, "the quad keeps its size: only its midpoint moves")
      spots.append((c.x, c.y))
    }
    XCTAssertGreaterThan(spots.map { hypotf($0.0 - rest.x, $0.1 - rest.y) }.max() ?? 0, 3, "released particles drift")
    var farthest: Float = 0
    for i in 1 ..< spots.count { for j in 1 ..< spots.count { farthest = max(farthest, hypotf(spots[i].0 - spots[j].0, spots[i].1 - spots[j].1)) } }
    XCTAssertGreaterThan(farthest, 2, "the accumulated beat moves the noise field")
  }
}

// MARK: - Music-reactive vertex stages (Light, TaperedHighlighter, SoftHighlighter, VelvetInk)

final class MusicReactiveBrushTests: AudioShaderCase {
  // fmod((3 r + 2 g + b) * 1000, 1) = 0.255: randomizeByColor puts sin(offset) at 1, so the pulse swings 1.5 -> 0.5.
  private let rgba: (UInt8, UInt8, UInt8, UInt8) = (180, 110, 40, 255)
  private var rgb: SIMD3<Float> { SIMD3(180, 110, 40) / 255 }

  /// (brush, beat channel, expected non-bloom colour of an untextured fragment)
  private let reactive: [(name: String, channel: Int)] = [("TaperedHighlighter", 3), ("SoftHighlighter", 2), ("VelvetInk", 3)]

  private func beat(_ channel: Int, _ value: Float) -> SIMD4<Float> {
    var b = SIMD4<Float>.zero
    b[channel] = value
    return b
  }

  func testWithoutAudioTheBrushesAreUnchanged() throws {
    let bg = try background()
    for (name, _) in reactive {
      let p = try render([try quad(name, rgba: rgba)], audio: .off)
      let c = at(p, u: 0.5, v: 0.5)
      XCTAssertEqual(c.x - bg.x, rgb.x, accuracy: 0.02, name)
      XCTAssertEqual(c.y - bg.y, rgb.y, accuracy: 0.02, name)
      XCTAssertEqual(c.z - bg.z, rgb.z, accuracy: 0.02, name)
    }
    // Light: bloomColor(white, 0.45) = 2 exp(4.5), clipped nowhere.
    let light = try render([try quad("Light")], audio: .off)
    XCTAssertEqual(at(light, u: 0.5, v: 0.5).x - bg.x, 2 * expf(4.5), accuracy: 2)
  }

  func testColourPulsesWithTheBeatChannelOfTheShader() throws {
    let bg = try background()
    for (name, channel) in reactive {
      let q = try quad(name, rgba: rgba)
      let still = at(try render([q], audio: pinned(.flat(beat: beat(channel, 0)))), u: 0.5, v: 0.5) - bg
      let hit = at(try render([q], audio: pinned(.flat(beat: beat(channel, 1)))), u: 0.5, v: 0.5) - bg
      // color * (0.5 + saturate(sin(beat pi + offset))), offset seeded by the colour (Brush.cginc).
      let f0 = reactiveFactor(rgb: rgb, beat: 0), f1 = reactiveFactor(rgb: rgb, beat: 1)
      XCTAssertGreaterThan(abs(f1 - f0), 0.2, "the test colour must make the pulse visible")
      XCTAssertEqual(still.x, rgb.x * f0, accuracy: 0.03, "\(name) beat 0")
      XCTAssertEqual(hit.x, rgb.x * f1, accuracy: 0.03, "\(name) beat 1")
      XCTAssertEqual(hit.y / still.y, f1 / f0, accuracy: 0.05, "\(name): every channel scales together")
      // Only that channel drives the brush: the other three at 1 leave the picture as at rest.
      var others = SIMD4<Float>(repeating: 1)
      others[channel] = 0
      let wrong = at(try render([q], audio: pinned(.flat(beat: others))), u: 0.5, v: 0.5) - bg
      XCTAssertEqual(wrong.x, still.x, accuracy: 0.005, "\(name) ignores the other beat channels")
    }
  }

  func testStrokeVibratesLikeAPluckedString() throws {
    let bg = try background()
    // A strip with a middle column (u = 0.5): sin(u pi) leaves the end columns still and swings the middle.
    func strip(_ name: String) throws -> PackedStroke {
      var verts: [AudioTestVertex] = []
      for (i, x) in [Float(-4), 0, 4].enumerated() {
        let u = Float(i) / 2
        verts.append(AudioTestVertex(position: SIMD3(x, 13, 5), uv: SIMD3(u, 0, 0)))
        verts.append(AudioTestVertex(position: SIMD3(x, 17, 5), uv: SIMD3(u, 1, 0)))
      }
      return try stroke(name, rgba: rgba, verts, [0, 2, 1, 1, 2, 3, 2, 4, 3, 3, 4, 5])
    }
    // Pick the clock so that sin(randomOffset) = 1 at the middle column (z = 5): offset = 2 pi rnd + 3 t + z.
    let val = (3 * rgb.x + 2 * rgb.y + rgb.z) * 1000
    let rnd = 2 * Float.pi * fmodf(val, 1)
    var time = (Float.pi / 2 - 5 - 2 * Float.pi * rnd) / 3
    while time < 3 { time += 2 * Float.pi / 3 }
    for (name, channel) in reactive + [("Light", 1)] {
      let s = try strip(name)
      let still = litMask(try render([s], time: time, audio: pinned(.flat(beat: beat(channel, 0)))), background: bg, margin: 0.02)
      let hit = litMask(try render([s], time: time, audio: pinned(.flat(beat: beat(channel, 1)))), background: bg, margin: 0.02)
      let moved = zip(still, hit).filter { $0 != $1 }.count
      XCTAssertGreaterThan(still.filter { $0 }.count, 3000, "\(name): the strip is drawn")
      XCTAssertGreaterThan(moved, 12, "\(name): the middle of the strip moves with the beat")
      XCTAssertLessThan(moved, 600, "\(name): by at most 0.15 dm")
    }
  }

  func testLightBoostsInTheVertexStageWithAudioAndKeepsTheFragmentBoostWithout() throws {
    let bg = try background()
    let q = try quad("Light")
    let off = at(try render([q], audio: .off), u: 0.5, v: 0.5).x - bg.x
    let still = at(try render([q], audio: pinned(.flat())), u: 0.5, v: 0.5).x - bg.x
    XCTAssertEqual(off, 2 * expf(4.5), accuracy: 2)
    // musicReactiveColor scales the boosted colour by 0.5 ... 1.5.
    XCTAssertGreaterThan(still / off, 0.499)
    XCTAssertLessThan(still / off, 1.501)
    // _BeatOutput.y drives Light (and only .y). The phase is seeded by the boosted colour, so look at several colours.
    var swung = 0
    for c in [(255, 120, 40), (40, 200, 255), (255, 255, 255), (180, 110, 40)] as [(UInt8, UInt8, UInt8)] {
      let s = try quad("Light", rgba: (c.0, c.1, c.2, 255))
      let rest = at(try render([s], audio: pinned(.flat())), u: 0.5, v: 0.5).x - bg.x
      let hit = at(try render([s], audio: pinned(.flat(beat: SIMD4(0, 1, 0, 0)))), u: 0.5, v: 0.5).x - bg.x
      let wrong = at(try render([s], audio: pinned(.flat(beat: SIMD4(1, 0, 1, 1)))), u: 0.5, v: 0.5).x - bg.x
      if abs(hit - rest) > 0.05 * rest { swung += 1 }
      XCTAssertEqual(wrong, rest, accuracy: 0.002 * rest, "\(c): only _BeatOutput.y drives Light")
    }
    XCTAssertGreaterThanOrEqual(swung, 2, "the colour pulses with _BeatOutput.y")
  }
}

// MARK: - Genius particles

final class ParticleAudioTests: AudioShaderCase {
  private func particle(_ name: String, center: SIMD3<Float> = SIMD3(0, 15, 5), half: Float = 1.5,
                        rgba: (UInt8, UInt8, UInt8, UInt8) = (255, 200, 100, 255)) throws -> PackedStroke {
    ParticleEngineSupport.stroke(brush: try brush(name), center: center, half: half, rgba: rgba)
  }
  private func total(_ p: [SIMD4<Float>], _ bg: SIMD4<Float>) -> Float { p.reduce(0) { $0 + max(luma($1) - luma(bg), 0) } }

  // Embers

  func testEmbersBrightenOnTheKickAndRiseWithTheSpectrum() throws {
    let bg = try background()
    let time: Float = 1.8333   // t01 = fmod(0.6 t + 10 seed, 1) = 0.1: a bright young ember
    let e = try particle("Embers")
    let rest = try render([e], time: time, audio: pinned(.flat()))
    let kick = try render([e], time: time, audio: pinned(.flat(beat: SIMD4(1, 0, 0, 0))))
    // v.color.rgb * .5 + 2 * beat.x * v.color.rgb before the lifetime dimming: x0.5 at rest, x2.5 on the kick.
    XCTAssertEqual(total(kick, bg) / total(rest, bg), 5, accuracy: 0.3)

    // dispVec.y += tex2Dlod(_FFTTex, pos.y).b * 2 + .1: a flat spectrum of 0.5 lifts by 1.1 dm instead of 0.1 dm.
    let loud = try render([e], time: time, audio: pinned(.flat(fftB: 0.5)))
    let c0 = centroid(rest, background: bg), c1 = centroid(loud, background: bg)
    XCTAssertEqual(c0.y - c1.y, 1.0 * 12.8, accuracy: 1.6, "the ember is 1 dm higher on screen")
    XCTAssertEqual(c1.x, c0.x, accuracy: 0.6)
    // Without audio there is neither the boost nor the lift.
    let off = try render([e], time: time, audio: .off)
    XCTAssertEqual(total(off, bg) / total(rest, bg), 1 / 0.5, accuracy: 0.15, "no x0.5 at rest")
    XCTAssertEqual(centroid(off, background: bg).y - c0.y, 0.1 * 12.8, accuracy: 1.6, "the lift is 0.1 dm in silence, 0 without audio")
  }

  // Snow

  func testSnowPulsesAndShiversWithTheHighPassBeat() throws {
    let bg = try background()
    let time: Float = 2.5   // t = fmod(0.2 t + seed, 1) = 0.5: fully faded in
    let s = try particle("Snow")
    let rgb = SIMD3<Float>(255, 200, 100) / 255
    let still = try render([s], time: time, audio: pinned(.flat()))
    let hit = try render([s], time: time, audio: pinned(.flat(beat: SIMD4(0, 0, 0, 1))))
    XCTAssertEqual(total(hit, bg) / total(still, bg), reactiveFactor(rgb: rgb, beat: 1) / reactiveFactor(rgb: rgb, beat: 0), accuracy: 0.08)
    let wrong = try render([s], time: time, audio: pinned(.flat(beat: SIMD4(1, 1, 1, 0))))
    XCTAssertEqual(difference(wrong, still), 0, accuracy: 0.5, "only _BeatOutput.w drives Snow")
    // The corners move apart (each uses its own height as t): the silhouette changes.
    let moved = zip(litMask(still, background: bg, margin: 0.01), litMask(hit, background: bg, margin: 0.01)).filter { $0 != $1 }.count
    XCTAssertGreaterThan(moved, 8)
  }

  // Stars

  func testStarsTwinkleOnTheAccumulatedBeatAndFlareOnTheHighPassBeat() throws {
    let bg = try background()
    let star = try particle("Stars", rgba: (255, 255, 255, 64))   // phase = 64/255 * 2 pi: sin(phase) = 1 at accum 0
    let on = try render([star], audio: pinned(.flat()))
    let off0 = try render([star], audio: pinned(.flat(accum: SIMD4(0, 0, 0, 0.3))))
    XCTAssertGreaterThan(total(on, bg), 100, "|sin|^20 = 1 at the peak")
    XCTAssertLessThan(total(off0, bg), 0.001 * total(on, bg), "accum.w * 5.3 moves the phase off the peak")
    let flare = try render([star], audio: pinned(.flat(beat: SIMD4(0, 0, 0, 1))))
    // brightness * .25 + 2 * brightness * beat.w: x0.25 at rest, x2.25 on the hat.
    XCTAssertEqual(total(flare, bg) / total(on, bg), 2.25 / 0.25, accuracy: 0.5)
    // Without audio the twinkle runs on _Time.y and the beat does nothing.
    let a = try render([star], time: 1.0, audio: .off), b = try render([star], time: 1.2, audio: .off)
    XCTAssertNotEqual(total(a, bg), total(b, bg), accuracy: 1)
  }

  // Dots

  func testDotsRideTheSpectrumAtTheirWorldPosition() throws {
    let bg = try background()
    // _WaveformIntensity (0, 15, 0): a sprite is lifted by fft.b * 0.25 * 15 dm, sampled at world x * 0.1.
    // Texels in the right half of the texture are 0.4 (-> 1.5 dm), the left half 0.
    var f = AudioFrame.flat()
    for i in 128 ..< AudioFrame.fftWidth { f.fft[i].z = 0.4 }
    let left = try particle("Dots", center: SIMD3(-3, 15, 5), half: 1)     // x = -3 -> -0.3 -> wraps to 0.7: loud
    let right = try particle("Dots", center: SIMD3(3, 15, 5), half: 1)     // x = +3 -> 0.3: silent
    let base = try render([left, right], audio: pinned(.flat()))
    let moved = try render([left, right], audio: pinned(f))
    func halves(_ p: [SIMD4<Float>]) -> (l: (x: Float, y: Float, count: Int), r: (x: Float, y: Float, count: Int)) {
      let lp = p.enumerated().map { ($0.offset % Self.size < 64) ? $0.element : bg }
      let rp = p.enumerated().map { ($0.offset % Self.size >= 64) ? $0.element : bg }
      return (centroid(lp, background: bg), centroid(rp, background: bg))
    }
    let b = halves(base), m = halves(moved)
    XCTAssertGreaterThan(b.l.count, 100)
    XCTAssertEqual(b.l.y - m.l.y, 1.5 * 12.8, accuracy: 2.0, "the sprite over the loud texels rises 1.5 dm")
    XCTAssertEqual(b.r.y - m.r.y, 0, accuracy: 0.6, "the one over the silent texels stays")
    // Without audio they do not move at all.
    let off = halves(try render([left, right], audio: .off))
    XCTAssertEqual(off.l.y, b.l.y, accuracy: 0.6)
    XCTAssertEqual(off.r.y, b.r.y, accuracy: 0.6)
  }

  func testDotsStretchTheSpriteVerticallyByTheSpectrumDisplacement() throws {
    let bg = try background()
    // A texture whose red falls linearly with the row: the sampled value says which v the sprite sampled.
    let root = try T.textureRoot(forBrush: "Dots", catalog: catalog, width: 8, height: 64) { _, y in (UInt8(y * 4), 255, 255, 255) }
    let dot = try particle("Dots", half: 1.5, rgba: (255, 255, 255, 255))
    // c.rgb = 0.4 tex.r; c.rgb += c.rgb * 0.4 * 300 (BaseGain, then the emission boost of the alpha channel).
    let boost: Float = 0.4 * (1 + 0.4 * 300)
    // The particle quads of StrokeKit run u up and v right to left on screen (corner 0 = (-1, -1) has uv (0, 1)).
    func red(_ audio: AudioReactivity, localV: Float) throws -> Float {
      let p = try render([dot], audio: audio, textureRoot: root)
      var litRows: [Int] = [], litColumns: [Int] = []
      for r in 0 ..< Self.size {
        for c in 0 ..< Self.size where luma(p[r * Self.size + c]) - luma(bg) > 1 { litRows.append(r); litColumns.append(c) }
      }
      let left = Float(litColumns.min() ?? 0), right = Float(litColumns.max() ?? 0) + 1
      let middle = ((litRows.min() ?? 0) + (litRows.max() ?? 0)) / 2
      let col = Int(right - localV * (right - left))
      let value: Float = p[middle * Self.size + col].x - bg.x
      return value / boost
    }
    // fft.b = 0.1 -> waveform = 0.025 -> o.waveform = 0.375: vStretched = (v - .5) * (.5 - .375) * 2 + .5, then
    // lerp(vStretched, v, |v - .5| * 2). At v = 0.3 the sprite samples v' = 0.39 instead of 0.3.
    func gradient(_ v: Float) -> Float { ((1 - v) * 64 - 0.5) * 4 / 255 }
    let v: Float = 0.3
    let vStretched = (v - 0.5) * 0.25 + 0.5
    let sampled = vStretched + (v - vStretched) * (abs(v - 0.5) * 2)
    XCTAssertEqual(try red(.off, localV: v), gradient(v), accuracy: 0.03, "no audio: the plain sprite")
    XCTAssertEqual(try red(pinned(.flat(fftB: 0.1)), localV: v), gradient(sampled), accuracy: 0.03)
    XCTAssertGreaterThan(abs(gradient(v) - gradient(sampled)), 0.08, "the effect is big enough to measure")
  }

  func testDotsAccumulatedBeatScrollsTheSpectrumLookup() throws {
    let bg = try background()
    var f = AudioFrame.flat()
    for i in 128 ..< AudioFrame.fftWidth { f.fft[i].z = 0.4 }
    let dot = try particle("Dots", center: SIMD3(3, 15, 5), half: 1)       // x * 0.1 = 0.3: the silent half
    let silent = centroid(try render([dot], audio: pinned(f)), background: bg)
    f.beatOutputAccum = SIMD4(0, 0, 0.8, 0)                                  // + accum.z * 0.5 = 0.4: u = 0.7, loud
    let scrolled = centroid(try render([dot], audio: pinned(f)), background: bg)
    XCTAssertEqual(silent.y - scrolled.y, 1.5 * 12.8, accuracy: 2.0)
  }
}

// MARK: - The default groove

final class GrooveTests: AudioShaderCase {
  func testEveryAudioBrushLooksDifferentWithTheGrooveThanWithout() throws {
    let bg = try background()
    let quads: [(String, PackedStroke)] = try [
      "Waveform", "WaveformFFT", "WaveformTube", "NeonPulse", "ChromaticWave", "Light", "TaperedHighlighter", "SoftHighlighter", "VelvetInk",
    ].map { ($0, try quad($0, rgba: (255, 120, 40, 255))) }
    let sprites: [(String, PackedStroke)] = try ["Embers", "Snow", "Stars", "Dots"].map {
      ($0, ParticleEngineSupport.stroke(brush: try brush($0), center: SIMD3(0, 15, 5), half: 3, rgba: (255, 200, 100, 200)))
    }
    for (name, s) in quads + sprites {
      for t: Float in [4.0, 4.25] {
        let on = try render([s], time: t, audio: groove, textureRoot: T.brushTextures)
        let off = try render([s], time: t, audio: .off, textureRoot: T.brushTextures)
        XCTAssertGreaterThan(difference(on, off), 5, "\(name) at t = \(t)")
        // A star only twinkles at some phases.
        if name != "Stars" { XCTAssertGreaterThan(on.filter { luma($0) - luma(bg) > 0.02 }.count, 20, "\(name) draws something at t = \(t)") }
      }
    }
  }

  /// The headset path: one layered pass with vertex amplification, both eyes from one draw. Every audio brush
  /// must build its amplified pipeline and light both slices.
  func testAudioBrushesDrawInBothEyesOfTheAmplifiedStereoPass() throws {
    let rgba: (UInt8, UInt8, UInt8, UInt8) = (255, 160, 80, 255)
    func slab(_ name: String) throws -> PackedStroke { T.quad(brush: try brush(name), blend: .additive, rgba: rgba, z: 5, half: 3) }
    func sprite(_ name: String) throws -> PackedStroke { ParticleEngineSupport.stroke(brush: try brush(name), center: SIMD3(0, 15, 5), half: 3, rgba: rgba) }
    var spectrum = AudioFrame.flat(fftB: 0.2, accum: SIMD4(0, 0, 0.5, 0))
    spectrum.beatOutput = SIMD4(0.5, 0.5, 0.5, 0.5)
    let cases: [(String, PackedStroke, AudioReactivity, Float)] = [
      ("Waveform", try slab("Waveform"), groove, 4.0),
      ("WaveformFFT", try slab("WaveformFFT"), pinned(spectrum), 4.0),
      ("WaveformTube", try slab("WaveformTube"), groove, 4.0),
      ("NeonPulse", try slab("NeonPulse"), pinned(spectrum), 4.0),
      ("ChromaticWave", try slab("ChromaticWave"), groove, 4.0),
      ("Light", try slab("Light"), groove, 4.0),
      ("TaperedHighlighter", try slab("TaperedHighlighter"), groove, 4.0),
      ("SoftHighlighter", try slab("SoftHighlighter"), groove, 4.0),
      ("VelvetInk", try slab("VelvetInk"), groove, 4.0),
      ("Embers", try sprite("Embers"), groove, 1.8333),
      ("Snow", try sprite("Snow"), groove, 2.5),
      ("Dots", try sprite("Dots"), groove, 4.0),
    ]
    let clear = RenderSettings().fullClearColor
    for (name, stroke, audio, time) in cases {
      var settings = RenderSettings()
      settings.immersion = .full
      settings.placement = .worldOrigin
      settings.bloom.enabled = false
      settings.audio = audio
      settings.timeOverride = time
      let rd = try RenderDevice()
      let engine = RenderEngine(renderDevice: rd, settings: settings, textureRoot: T.tempDirectory("empty"), catalog: catalog)
      engine.debugShareTransients = true
      let provider = OffscreenViewProvider(device: rd.device, width: 128, height: 128, stereo: true)
      engine.inbox.post(.resetSketch(boundsMin: .zero, boundsMax: .zero))
      engine.inbox.post(.appendStrokes([stroke]))
      var frames = 0
      while (frames < 3 || engine.stats.strokes < 1) && frames < 500 {
        engine.renderOnce(on: provider)
        frames += 1
      }
      let cb = rd.queue.makeCommandBuffer()!
      cb.commit(); cb.waitUntilCompleted()
      let hdr = try XCTUnwrap(engine.debugHDR, name)
      XCTAssertEqual(hdr.arrayLength, 2, name)
      for slice in 0 ..< 2 {
        var half = [Float16](repeating: 0, count: 128 * 128 * 4)
        half.withUnsafeMutableBytes {
          hdr.getBytes($0.baseAddress!, bytesPerRow: 128 * 8, bytesPerImage: 128 * 128 * 8,
                       from: MTLRegionMake2D(0, 0, 128, 128), mipmapLevel: 0, slice: slice)
        }
        var lit = 0
        for i in 0 ..< 128 * 128 {
          let sum = Float(half[i * 4]) + Float(half[i * 4 + 1]) + Float(half[i * 4 + 2])
          if sum - (clear.x + clear.y + clear.z) > 0.02 { lit += 1 }
        }
        XCTAssertGreaterThan(lit, 100, "\(name) slice \(slice)")
      }
    }
  }

  func testNothingIsReactiveWithoutAudioBeyondTheClock() throws {
    // `.off` leaves AUDIO_REACTIVE off: two frozen frames of the same time are identical, and the beat envelopes are 0.
    let q = try quad("NeonPulse", rgba: (255, 120, 40, 255))
    XCTAssertEqual(difference(try render([q], time: 4.0, audio: .off), try render([q], time: 4.0, audio: .off)), 0)
  }
}
