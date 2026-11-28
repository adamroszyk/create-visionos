// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// The per-shader plumbing every ported brush shader stands on: the shared Metal header and the
// runtime-compile fallback, entry points named by the catalog, material parameters, the synthetic
// audio feed and the shader clock, plus Fire (Brush/Special/Fire) as the end-to-end exemplar.

import Metal
import XCTest
import BrushKit
import PlumeShaderTypes
import StrokeKit
@testable import PlumeRender

final class ShaderProgramTests: XCTestCase {
  private typealias T = RenderTestSupport

  private var shaderSources: [URL] {
    let shaders = T.repoRoot.appendingPathComponent("Packages/PlumeRender/Sources/PlumeRender/Shaders")
    return ((try? FileManager.default.contentsOfDirectory(at: shaders, includingPropertiesForKeys: nil)) ?? [])
      .filter { $0.pathExtension == "metal" }
  }

  // MARK: Library

  func testRuntimeCompileInlinesTheSharedHeaderOnceAndExposesEveryEntryPoint() throws {
    let rd = try RenderDevice()
    let header = T.repoRoot.appendingPathComponent("Packages/PlumeRender/Sources/PlumeShaderTypes/include/PlumeShaderTypes.h")
    XCTAssertTrue(shaderSources.contains { $0.lastPathComponent == "Ribbons.metal" })
    let lib = try RenderDevice.compile(device: rd.device, header: header, sources: shaderSources)
    for name in ["vs_brush", "fs_brush", "vs_brush_ex", "vs_particle", "fs_particle", "vs_ribbon_bloom", "fs_fire"] {
      XCTAssertTrue(lib.functionNames.contains(name), name)
    }
  }

  func testEveryCatalogEntryPointExistsInTheLibrary() throws {
    let rd = try RenderDevice()
    let names = Set(rd.library.functionNames)
    for (shader, entry) in ShaderCatalog.entries {
      XCTAssertFalse(entry.passes.isEmpty, "\(shader) has no pass")
      XCTAssertLessThanOrEqual(entry.floatParams.count, 16, shader)
      XCTAssertLessThanOrEqual(entry.colorParams.count, 4, shader)
      XCTAssertLessThanOrEqual(entry.extraTextures.count, 3, shader)
      for pass in entry.passes {
        if let v = pass.vertex { XCTAssertTrue(names.contains(v), "\(shader): vertex function \(v) is not in the library") }
        if let f = pass.fragment { XCTAssertTrue(names.contains(f), "\(shader): fragment function \(f) is not in the library") }
      }
    }
  }

  /// Builds every pipeline of every catalog entry (every family it can be drawn with), so a Metal
  /// function whose signature does not match what the engine binds fails here, not on the headset.
  func testEveryCatalogPipelineBuilds() throws {
    let rd = try RenderDevice()
    let cache = PipelineCache(rd, vertexMaterial: true)
    for (shader, entry) in ShaderCatalog.entries {
      for pass in entry.passes {
        for family in VertexFamily.allCases {
          // Particle shaders only run on the particle family and vice versa.
          let isParticleEntry = pass.vertex == nil && entry.flags & UInt32(PLMatParticleKindMask.rawValue) != 0
          if isParticleEntry != (family == .particle) && pass.vertex == nil { continue }
          let key = PipelineCache.BrushKey(family: family, blend: pass.blend ?? entry.blend, vertexFunction: pass.vertex,
                                           fragmentFunction: pass.fragment, amplified: false, viewCount: 1,
                                           depthFormat: .depth32Float)
          XCTAssertNoThrow(try cache.brushPipeline(key), "\(shader) \(family)")
        }
      }
    }
  }

  // MARK: Parameters

  func testShaderParametersPackInDeclarationOrderWithDefaults() throws {
    let catalog = try T.catalog()
    let fire = try XCTUnwrap(catalog.descriptor(named: "Fire"))
    var entry = try XCTUnwrap(ShaderCatalog.entry(forShader: fire.material.shader))
    entry.floatParams = [FloatParam("Scroll1", 99), FloatParam("NotInTheMaterial", 3.5), FloatParam("Scroll2", 0)]
    entry.colorParams = [ColorParam("NotAColor", SIMD4(0.1, 0.2, 0.3, 0.4))]
    let slot = BrushMaterialTable.makeSlot(id: MaterialSlotID(7), descriptor: fire, entry: entry)
    let u = slot.uniforms
    let f = withUnsafeBytes(of: u.fparams) { Array($0.bindMemory(to: Float.self)) }
    XCTAssertEqual(f[0], fire.material.floats["Scroll1"]?.float ?? -1, "the material's value wins over the default")
    XCTAssertNotEqual(f[0], 99)
    XCTAssertEqual(f[1], 3.5, "a property the material does not set takes the entry default")
    XCTAssertEqual(f[2], fire.material.floats["Scroll2"]?.float ?? -1)
    let c = withUnsafeBytes(of: u.cparams) { Array($0.bindMemory(to: SIMD4<Float>.self)) }
    XCTAssertEqual(c[0], SIMD4(0.1, 0.2, 0.3, 0.4))
  }

  // MARK: Audio

  func testSyntheticAudioIsDeterministicAndPulsesOnTheBeat() {
    let feed = SyntheticAudioFeed(bpm: 120)
    let a = feed.frame(at: 3.25), b = feed.frame(at: 3.25)
    XCTAssertEqual(a.beatOutput, b.beatOutput)
    XCTAssertEqual(a.waveform, b.waveform)
    XCTAssertEqual(a.fft, b.fft)

    // A kick lands on every beat (0.5 s) and has decayed by half way to the next one.
    let onBeat = feed.frame(at: 4.0).beatOutput.x
    let between = feed.frame(at: 4.25).beatOutput.x
    XCTAssertGreaterThan(onBeat, 0.95)
    XCTAssertLessThan(between, 0.2)
    XCTAssertEqual(feed.frame(at: 4.0).beatPhase, 0, accuracy: 1e-4)
    // The off-beat detector peaks half a beat after the kick.
    XCTAssertGreaterThan(feed.frame(at: 4.25).beatOutput.y, feed.frame(at: 4.0).beatOutput.y)

    XCTAssertEqual(a.waveform.count, AudioFrame.waveformWidth)
    XCTAssertEqual(a.fft.count, AudioFrame.fftWidth)
    for texel in a.waveform + a.fft {
      for k in 0 ..< 4 { XCTAssertTrue((0 ... 1).contains(texel[k]), "texels are 0...1 like Unity's ARGB32") }
    }
    XCTAssertGreaterThan(zip(a.waveform, a.waveform.dropFirst()).map { abs($0.0.x - $0.1.x) }.reduce(0, +), 1, "the waveform moves")
    XCTAssertGreaterThan(a.fft.map(\.x).max() ?? 0, 0.3, "the spectrum has energy")
  }

  func testBeatAccumulatorOnlyGrowsAndMatchesTheIntegralOfTheEnvelope() {
    let feed = SyntheticAudioFeed(bpm: 120)
    var last = SIMD4<Float>(repeating: -1)
    for i in 0 ... 200 {
      let t = Double(i) * 0.031
      let acc = feed.frame(at: t).beatOutputAccum
      for k in 0 ..< 4 { XCTAssertGreaterThanOrEqual(acc[k], last[k] - 1e-5, "channel \(k) at \(t)") }
      last = acc
    }
    // Numerical check of channel x: the accumulator is `accumGain.x` x the integral of the kick envelope.
    var integral = 0.0
    let dt = 0.0005
    var t = 0.0
    while t < 2.0 { integral += Double(feed.frame(at: t + dt / 2).beatOutput.x) * dt; t += dt }
    XCTAssertEqual(Double(feed.frame(at: 2.0).beatOutputAccum.x), integral * SyntheticAudioFeed.accumGain.x, accuracy: 0.02)
    // Every detector accumulates about a unit per second, the pace the animated shaders were tuned for.
    for k in 0 ..< 4 {
      let rate = Double(feed.frame(at: 20).beatOutputAccum[k] - feed.frame(at: 10).beatOutputAccum[k]) / 10
      XCTAssertEqual(rate, 0.9, accuracy: 0.15, "channel \(k)")
    }
  }

  func testSilenceIsAFlatWaveformAndAnEmptySpectrum() {
    let s = AudioFrame.silence
    XCTAssertTrue(s.waveform.allSatisfy { $0 == SIMD4(0.5, 0.5, 0.5, 0.5) })
    XCTAssertTrue(s.fft.allSatisfy { $0 == .zero })
    XCTAssertEqual(s.beatOutput, .zero)
  }

  // MARK: Time, audio and winding through the real engine

  private func fireScene(time: Float, audio: AudioReactivity) throws -> [SIMD4<Float>] {
    let catalog = try T.catalog()
    let fire = try T.guid("Fire", catalog)
    let s = try T.render([T.quad(brush: fire, blend: .additive, rgba: (255, 120, 40, 255))],
                         textureRoot: T.brushTextures, catalog: catalog) {
      $0.timeOverride = time
      $0.audio = audio
    }
    return try T.hdrPixels(s).pixels
  }

  private func difference(_ a: [SIMD4<Float>], _ b: [SIMD4<Float>]) -> Float {
    zip(a, b).reduce(0) { $0 + abs($1.0.x - $1.1.x) + abs($1.0.y - $1.1.y) + abs($1.0.z - $1.1.z) }
  }

  func testFireIsPortedAndDrawsLight() throws {
    let catalog = try T.catalog()
    let table = BrushMaterialTable(catalog: catalog)
    let slot = try XCTUnwrap(table.slot(for: try T.guid("Fire", catalog)))
    XCTAssertFalse(slot.isPlaceholder)
    XCTAssertEqual(slot.passes, [ProgramPass(vertex: "vs_ribbon_bloom", fragment: "fs_fire")])
    let px = try fireScene(time: 0.4, audio: .off)
    XCTAssertGreaterThan(px.filter { $0.x + $0.y + $0.z > 0.5 }.count, 1000, "the flame texture lights a large part of the quad")
    XCTAssertTrue(px.contains { $0.x > 1 }, "bloomColor lifts the core above 1 (HDR)")
  }

  func testTheShaderClockMovesTheFlameAndAFrozenClockIsDeterministic() throws {
    let a = try fireScene(time: 0.2, audio: .off)
    let a2 = try fireScene(time: 0.2, audio: .off)
    let b = try fireScene(time: 1.7, audio: .off)
    XCTAssertEqual(difference(a, a2), 0, "the same frozen time renders the same image")
    XCTAssertGreaterThan(difference(a, b), 50, "Fire scrolls with _Time")
  }

  func testAudioReactiveBranchOnlyRunsWithAudioAndFollowsTheBeat() throws {
    let silent = try fireScene(time: 4.0, audio: .off)
    let onBeat = try fireScene(time: 4.0, audio: .synthetic(bpm: 120))
    let offBeat = try fireScene(time: 4.25, audio: .synthetic(bpm: 120))
    XCTAssertGreaterThan(difference(silent, onBeat), 50, "AUDIO_REACTIVE adds the waveform lines")
    XCTAssertGreaterThan(difference(onBeat, offBeat), 50, "the lines follow the audio, which changes with time")
  }

  /// `Cull Back` means upstream's winding: a triangle that is counter-clockwise on screen is a back face.
  /// The test quad's triangles (0,1,2), (0,2,3) run counter-clockwise as seen from the camera.
  func testCullBackHidesTrianglesThatAreCounterClockwiseOnScreen() throws {
    let catalog = try T.catalog()
    let marker = try T.guid("Wire", catalog)   // opaque, unlit
    func coverage(_ cull: PassCull?) throws -> Double {
      let s = try T.render([T.quad(brush: marker, blend: .opaque, rgba: (255, 255, 255, 255))], catalog: catalog) { _ in }
      s.engine.debugCullOverride = cull
      s.engine.renderOnce(on: s.provider)
      let cb = s.rd.queue.makeCommandBuffer()!
      cb.commit(); cb.waitUntilCompleted()
      return try T.coverage(s)
    }
    XCTAssertGreaterThan(try coverage(PassCull.none), 0.5)
    XCTAssertEqual(try coverage(.back), 0, accuracy: 0.001, "counter-clockwise on screen = back face")
    XCTAssertGreaterThan(try coverage(.front), 0.5)
  }
}
