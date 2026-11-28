// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// Environments (renderer-spec section 6): the baked DressForm scene parses, draws its props over
// transparency in mixed immersion and the whole scene in full immersion, fades through black when
// switched, and owns the scene lights while it is shown.

import Metal
import XCTest
import BrushKit
import simd
@testable import PlumeRender

final class EnvironmentTests: XCTestCase {
  static let environments = RenderTestSupport.repoRoot.appendingPathComponent("Resources/Environments", isDirectory: true)

  func dressFormPreset() throws -> EnvironmentPreset {
    try XCTUnwrap(try EnvironmentCatalog.bundled().first { $0.name == "DressForm" })
  }

  func loadDressForm() throws -> PlumeMesh {
    let url = Self.environments.appendingPathComponent("DressForm/dressform.plumemesh")
    try XCTSkipUnless(FileManager.default.fileExists(atPath: url.path), "run `make import-upstream` to create the environment content")
    return try PlumeMesh.load(url: url)
  }

  // MARK: Format

  func testDressFormMeshParsesAndHasTheMannequin() throws {
    let mesh = try loadDressForm()
    XCTAssertEqual(mesh.name, "DressForm")
    XCTAssertGreaterThan(mesh.triangleCount, 15_000)
    XCTAssertLessThan(mesh.triangleCount, 25_000, "the whole scene is about 20k triangles")
    XCTAssertEqual(Set(mesh.propSubmeshes.map(\.name)), ["Geo_Form", "Geo_Metal"])
    XCTAssertEqual(mesh.vertexData.count, mesh.vertexCount * PlumeMesh.vertexStride)
    XCTAssertEqual(mesh.indexData.count, mesh.indexCount * 4)
    XCTAssertEqual(mesh.particles.count, 1)
    XCTAssertEqual(mesh.particles.first?.kind, "dust")

    // The props stand 0.5 m in front of the room origin, centred on z = 5 dm. The torso sits on its pole, so
    // the whole thing is as tall as the stand's neck cap (about 1.64 m), not floating above it.
    var lo = SIMD3<Float>(repeating: .infinity), hi = SIMD3<Float>(repeating: -.infinity)
    mesh.vertexData.withUnsafeBytes { raw in
      for s in mesh.propSubmeshes {
        for i in s.firstIndex ..< s.firstIndex + s.indexCount {
          let v = Int(mesh.indexData.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: i * 4, as: UInt32.self) })
          let p = SIMD3<Float>(raw.loadUnaligned(fromByteOffset: v * 44, as: Float.self),
                               raw.loadUnaligned(fromByteOffset: v * 44 + 4, as: Float.self),
                               raw.loadUnaligned(fromByteOffset: v * 44 + 8, as: Float.self))
          lo = simd_min(lo, p); hi = simd_max(hi, p)
        }
      }
    }
    XCTAssertEqual(lo.y, 0, accuracy: 0.2, "the stand sits on the floor")
    XCTAssertEqual(hi.y, 16.4, accuracy: 0.3, "the torso sits on the pole: the neck cap is the top at about 1.64 m")
    XCTAssertNotNil(mesh.shadow, "a soft contact shadow for passthrough")
    XCTAssertEqual((lo.z + hi.z) / 2, 5, accuracy: 0.2)
    XCTAssertEqual((lo.x + hi.x) / 2, 0, accuracy: 0.2)
  }

  func testRejectsBrokenFiles() throws {
    XCTAssertThrowsError(try PlumeMesh.parse(Data("nope".utf8)))
    XCTAssertThrowsError(try PlumeMesh.parse(Data(count: 100)))
    var data = Data("PLMS".utf8)
    for v: UInt32 in [1, 0, 1000, 0, 0] { withUnsafeBytes(of: v.littleEndian) { data.append(contentsOf: $0) } }
    XCTAssertThrowsError(try PlumeMesh.parse(data), "vertex data is missing")
    var wrongVersion = Data("PLMS".utf8)
    for v: UInt32 in [9, 0, 0, 0, 0] { withUnsafeBytes(of: v.littleEndian) { wrongVersion.append(contentsOf: $0) } }
    XCTAssertThrowsError(try PlumeMesh.parse(wrongVersion)) {
      guard case PlumeMeshError.unsupportedVersion(9) = $0 else { return XCTFail("\($0)") }
    }
  }

  // MARK: Shader interface

  /// The Swift mirrors of the Metal constant blocks must be exactly as large as the shader's structs,
  /// or the draws would read garbage.
  func testConstantBlockMirrorsMatchTheShaderStructs() throws {
    let rd = try RenderDevice()
    func reflect(_ kind: EnvironmentPipelines.Kind, _ fragment: Bool, argument: String) throws -> Int {
      let fc = MTLFunctionConstantValues()
      var amplified = false
      fc.setConstantValue(&amplified, type: .bool, index: 14)
      let names: [EnvironmentPipelines.Kind: (String, String)] = [
        .mesh: ("vs_env", "fs_env"), .sky: ("vs_env_sky", "fs_env_sky"), .dust: ("vs_env_dust", "fs_env_dust"),
        .skyPano: ("vs_env_sky", "fs_env_sky_pano"), .particle: ("vs_env_particle", "fs_env_particle"),
      ]
      let (vs, fs) = names[kind]!
      let d = MTLRenderPipelineDescriptor()
      d.vertexFunction = try rd.library.makeFunction(name: vs, constantValues: fc)
      d.fragmentFunction = try rd.library.makeFunction(name: fs, constantValues: fc)
      d.colorAttachments[0].pixelFormat = SceneFormats.hdr
      d.colorAttachments[1].pixelFormat = SceneFormats.glow
      d.depthAttachmentPixelFormat = .depth32Float
      var reflection: MTLRenderPipelineReflection?
      _ = try rd.device.makeRenderPipelineState(descriptor: d, options: [.bufferTypeInfo], reflection: &reflection)
      let args = fragment ? reflection?.fragmentBindings : reflection?.vertexBindings
      let binding = try XCTUnwrap(args?.first { $0.name == argument } as? MTLBufferBinding, "\(argument) of \(fs)")
      return binding.bufferDataSize
    }
    XCTAssertEqual(try reflect(.mesh, true, argument: "mat"), MemoryLayout<EnvMaterialUniforms>.stride)
    XCTAssertEqual(try reflect(.sky, true, argument: "sky"), MemoryLayout<EnvSkyUniforms>.stride)
    XCTAssertEqual(try reflect(.skyPano, true, argument: "sky"), MemoryLayout<EnvPanoSkyUniforms>.stride)
    XCTAssertEqual(try reflect(.particle, true, argument: "p"), MemoryLayout<EnvParticleUniforms>.stride)
    XCTAssertEqual(try reflect(.particle, false, argument: "p"), MemoryLayout<EnvParticleUniforms>.stride)
    XCTAssertEqual(try reflect(.dust, true, argument: "dust"), MemoryLayout<EnvDustUniforms>.stride)
    XCTAssertEqual(try reflect(.dust, false, argument: "dust"), MemoryLayout<EnvDustUniforms>.stride)
  }

  // MARK: Rendering

  struct EnvScene {
    let engine: RenderEngine
    let provider: OffscreenViewProvider
    let rd: RenderDevice
  }

  func render(_ preset: EnvironmentPreset?, immersion: ImmersionMode, size: Int = 160, frames: Int = 4,
              time: Float = 3.0, requireContent: Bool = true, headY: Float = 1.5,
              headPose: simd_float4x4? = nil) throws -> EnvScene {
    var settings = RenderSettings()
    settings.immersion = immersion
    settings.placement = .worldOrigin
    settings.audio = .off
    settings.timeOverride = time
    settings.bloom.enabled = false
    let rd = try RenderDevice()
    let engine = RenderEngine(renderDevice: rd, settings: settings, textureRoot: RenderTestSupport.tempDirectory("empty"))
    engine.debugShareTransients = true
    let provider = OffscreenViewProvider(device: rd.device, width: size, height: size,
                                         headPose: headPose ?? RenderEngine.translation(SIMD3(0, headY, 0)))
    engine.inbox.post(.resetSketch(boundsMin: .zero, boundsMax: .zero))
    engine.inbox.post(.setPlacement(.worldOrigin))
    if let preset { engine.inbox.post(.setEnvironment(EnvironmentSelection(preset: preset, instant: true))) }
    engine.renderOnce(on: provider)
    let loaded = engine.waitForEnvironmentContent()
    if requireContent { XCTAssertTrue(loaded, "environment content did not load") }
    for _ in 0 ..< frames { engine.renderOnce(on: provider) }
    let cb = rd.queue.makeCommandBuffer()!
    cb.commit(); cb.waitUntilCompleted()
    return EnvScene(engine: engine, provider: provider, rd: rd)
  }

  func alphaAt(_ s: EnvScene, x: Int, y: Int) -> UInt8 {
    let w = s.provider.width
    return s.provider.rawBytes()[(y * w + x) * 4 + 3]
  }

  func testMixedImmersionShowsOnlyTheMannequinOverTransparency() throws {
    _ = try loadDressForm()
    let s = try render(try dressFormPreset(), immersion: .mixed)
    XCTAssertTrue(s.engine.environmentStatus.hasProps)
    let hdr = try RenderTestSupport.hdrPixels(RenderTestSupport.Scene(rd: s.rd, engine: s.engine, provider: s.provider))
    let w = hdr.width, h = hdr.height
    // The default camera (head 1.5 m up, looking along the room +Z) sees the torso at the centre.
    let centre = hdr.pixels[(h / 2) * w + w / 2]
    XCTAssertGreaterThan(centre.x + centre.y + centre.z, 0.15, "the torso is lit")
    XCTAssertEqual(alphaAt(s, x: w / 2, y: h / 2), 255, "props are opaque over passthrough")
    // Corners see no prop and no sky, floor or stage: fully transparent.
    for (x, y) in [(2, 2), (w - 3, 2), (2, h / 3), (w - 3, h / 3)] {
      XCTAssertEqual(alphaAt(s, x: x, y: y), 0, "pixel (\(x), \(y)) must stay transparent")
    }
    let lit = hdr.pixels.filter { $0.w > 0.5 }.count
    XCTAssertGreaterThan(lit, w * h / 20)
    XCTAssertLessThan(lit, w * h * 3 / 4, "only the props, not a backdrop")
  }

  func testFullImmersionDrawsSkyStageAndProps() throws {
    _ = try loadDressForm()
    let preset = try dressFormPreset()
    let s = try render(preset, immersion: .full)
    let hdr = try RenderTestSupport.hdrPixels(RenderTestSupport.Scene(rd: s.rd, engine: s.engine, provider: s.provider))
    let w = hdr.width, h = hdr.height
    // Every pixel is covered: sky above the horizon, floor below.
    XCTAssertTrue(hdr.pixels.allSatisfy { $0.x + $0.y + $0.z > 0.02 }, "no black holes in full immersion")
    // The sky near the top is between the preset's gradient colours.
    let a = try XCTUnwrap(preset.skybox.colorA), b = try XCTUnwrap(preset.skybox.colorB)
    let top = hdr.pixels[2 * w + w - 3]
    for c in 0 ..< 3 {
      XCTAssertGreaterThanOrEqual(top[c], min(a[c], b[c]) - 0.02)
      XCTAssertLessThanOrEqual(top[c], max(a[c], b[c]) + 0.02)
    }
    // The torso at the centre is brighter than the dusk sky and floor around it.
    let centre = hdr.pixels[(h / 2) * w + w / 2]
    XCTAssertGreaterThan(centre.x + centre.y + centre.z, top.x + top.y + top.z)
    XCTAssertEqual(s.engine.environmentStatus.presetName, "DressForm")
  }

  /// NightSky, Snowman, Space and Blue use panoramas: stars and clouds, not a smooth gradient.
  func testCubemapSkiesShowTheirPanorama() throws {
    let all = try EnvironmentCatalog.bundled()
    let space = try XCTUnwrap(all.first { $0.name == "Space" })
    let sky = Self.environments.appendingPathComponent("Skies/milkyway.jpg")
    try XCTSkipUnless(FileManager.default.fileExists(atPath: sky.path), "run `make import-upstream` to create the environment content")
    XCTAssertEqual(EnvironmentSelection(preset: space).skyName, "milkyway", "milkyway_PNG.png -> milkyway")
    XCTAssertEqual(EnvironmentSelection(preset: try XCTUnwrap(all.first { $0.name == "NightSky" })).skyName, "nightsky")
    XCTAssertNil(EnvironmentSelection(preset: try XCTUnwrap(all.first { $0.name == "DressForm" })).skyName, "gradient sky")

    let s = try render(space, immersion: .full, size: 384, requireContent: false)
    XCTAssertEqual(s.engine.environmentStatus.presetName, "Space")
    let hdr = try RenderTestSupport.hdrPixels(RenderTestSupport.Scene(rd: s.rd, engine: s.engine, provider: s.provider))
    let bright = hdr.pixels.filter { max($0.x, $0.y, $0.z) > 0.25 }.count
    let dark = hdr.pixels.filter { max($0.x, $0.y, $0.z) < 0.08 }.count
    XCTAssertGreaterThan(bright, 3, "stars: a gradient sky of Space's colours has none")
    XCTAssertGreaterThan(dark, hdr.pixels.count / 2, "mostly deep space")
  }

  func testSnowmanAndSpaceBakeTheirPropsAndParticles() throws {
    let root = Self.environments
    let snowURL = root.appendingPathComponent("Snowman/snowman.plumemesh")
    let spaceURL = root.appendingPathComponent("Space/space.plumemesh")
    try XCTSkipUnless(FileManager.default.fileExists(atPath: snowURL.path) && FileManager.default.fileExists(atPath: spaceURL.path),
                      "run `make import-upstream` to create the environment content")
    let snow = try PlumeMesh.load(url: snowURL)
    XCTAssertEqual(snow.propSubmeshes.map(\.name), ["Geo_Snowman"])
    XCTAssertGreaterThan(snow.triangleCount, 30_000, "snowman plus the snowy hills")
    XCTAssertEqual(snow.particles.map(\.kind), ["additive", "additive"], "Snow and SnowFiller")
    XCTAssertEqual(snow.particles.map(\.shape), ["box", "box"])
    let flakes = try XCTUnwrap(snow.particles.first)
    XCTAssertEqual(flakes.fall, 2.18, accuracy: 0.1, "gravity against the 0.05 velocity damping at 90 fps")
    XCTAssertEqual(flakes.count, 750, "25 per second for 30 seconds")
    XCTAssertNotNil(snow.shadow)

    let space = try PlumeMesh.load(url: spaceURL)
    XCTAssertEqual(space.propSubmeshes.map(\.name), ["Moon"], "the moon is the prop; the sun is far away")
    XCTAssertEqual(space.submeshes.first { $0.name == "Sun_HighLOD" }?.material.kind, "emissive")
    XCTAssertEqual(space.particles.count, 6, "six star systems")
    XCTAssertTrue(space.particles.allSatisfy { $0.shape == "sphereShell" })
    XCTAssertNil(space.shadow, "the moon floats: no floor shadow")
  }

  func testSnowFallsOverTime() throws {
    let all = try EnvironmentCatalog.bundled()
    let snowman = try XCTUnwrap(all.first { $0.name == "Snowman" })
    try XCTSkipUnless(FileManager.default.fileExists(atPath: Self.environments.appendingPathComponent("Snowman/snowman.plumemesh").path),
                      "run `make import-upstream` to create the environment content")
    let a = try render(snowman, immersion: .full, size: 160, time: 2.0)
    let b = try render(snowman, immersion: .full, size: 160, time: 9.0)
    XCTAssertNotEqual(a.provider.rawBytes(), b.provider.rawBytes(), "flakes move")
    XCTAssertEqual(a.engine.environmentStatus.hasProps, true)
  }

  /// A prop standing on the floor gets a soft shadow over passthrough: partly transparent pixels around
  /// the base (the props themselves are opaque, the background is clear).
  func testPassthroughPropsHaveASoftContactShadow() throws {
    _ = try loadDressForm()
    var settings = RenderSettings()
    settings.immersion = .mixed
    settings.placement = .worldOrigin
    settings.audio = .off
    settings.timeOverride = 3
    settings.bloom.enabled = false
    let rd = try RenderDevice()
    let engine = RenderEngine(renderDevice: rd, settings: settings, textureRoot: RenderTestSupport.tempDirectory("empty"))
    engine.debugShareTransients = true
    // Look straight down at the base of the stand from 1.2 m above the floor.
    let pose = simd_float4x4(columns: (SIMD4(1, 0, 0, 0), SIMD4(0, 0, -1, 0), SIMD4(0, 1, 0, 0), SIMD4(0, 1.2, -0.5, 1)))
    let provider = OffscreenViewProvider(device: rd.device, width: 256, height: 256, headPose: pose, fovDegrees: 70)
    engine.inbox.post(.resetSketch(boundsMin: .zero, boundsMax: .zero))
    engine.inbox.post(.setPlacement(.worldOrigin))
    engine.inbox.post(.setEnvironment(EnvironmentSelection(preset: try dressFormPreset(), instant: true)))
    engine.renderOnce(on: provider)
    XCTAssertTrue(engine.waitForEnvironmentContent())
    for _ in 0 ..< 3 { engine.renderOnce(on: provider) }
    let cb = rd.queue.makeCommandBuffer()!
    cb.commit(); cb.waitUntilCompleted()
    let hdr = try RenderTestSupport.hdrPixels(RenderTestSupport.Scene(rd: rd, engine: engine, provider: provider))
    let soft = hdr.pixels.filter { $0.w > 0.04 && $0.w < 0.9 }.count
    let opaque = hdr.pixels.filter { $0.w >= 0.99 }.count
    XCTAssertGreaterThan(opaque, 300, "the base disc and pole")
    XCTAssertGreaterThan(soft, 1500, "a soft shadow pool around the base (\(soft) partly transparent pixels)")
    // The shadow is dark: it adds no light.
    for p in hdr.pixels where p.w > 0.04 && p.w < 0.9 { XCTAssertEqual(p.x + p.y + p.z, 0, accuracy: 0.01); break }
  }

  /// Every scene, both immersion modes: clean pixels, props only over passthrough, full coverage in Full.
  func testEveryScenePresentsCleanlyInBothImmersionModes() throws {
    _ = try loadDressForm()
    // A user 1.3 m from the props, eyes at 1.6 m, looking at them.
    let eye = SIMD3<Float>(0, 1.6, 1.3), target = SIMD3<Float>(0, 0.9, -0.5)
    let z = simd_normalize(eye - target), x = simd_normalize(simd_cross(SIMD3(0, 1, 0), z)), y = simd_cross(z, x)
    let pose = simd_float4x4(columns: (SIMD4(x, 0), SIMD4(y, 0), SIMD4(z, 0), SIMD4(eye, 1)))
    let withProps: Set<String> = ["DressForm", "Pedestal", "Snowman", "Space"]
    for preset in EnvironmentCatalog.pickerPresets(from: try EnvironmentCatalog.bundled()) {
      for mode in [ImmersionMode.mixed, .full] {
        let label = "\(preset.name) (\(mode == .mixed ? "passthrough" : "full"))"
        let s = try render(preset, immersion: mode, size: 96, requireContent: false, headPose: pose)
        let hdr = try RenderTestSupport.hdrPixels(RenderTestSupport.Scene(rd: s.rd, engine: s.engine, provider: s.provider))
        XCTAssertTrue(hdr.pixels.allSatisfy { $0.x.isFinite && $0.y.isFinite && $0.z.isFinite && $0.w.isFinite && $0.x >= 0 && $0.y >= 0 && $0.z >= 0 },
                      "\(label): finite, non-negative pixels")
        let opaque = hdr.pixels.filter { $0.w >= 0.99 }.count
        if mode == .mixed {
          if withProps.contains(preset.name) {
            XCTAssertGreaterThan(opaque, 40, "\(label): the props stand in the room")
            XCTAssertLessThan(opaque, hdr.pixels.count / 2, "\(label): only the props, the room stays visible")
          } else {
            XCTAssertEqual(hdr.pixels.filter { $0.w > 0 }.count, 0, "\(label): nothing over passthrough, the room stays as it is")
          }
        } else {
          XCTAssertEqual(opaque, hdr.pixels.count, "\(label): the scene fills the view")
        }
      }
    }
  }

  func testEnvironmentRenderingIsDeterministic() throws {
    _ = try loadDressForm()
    let preset = try dressFormPreset()
    let a = try render(preset, immersion: .full, size: 96)
    let b = try render(preset, immersion: .full, size: 96)
    XCTAssertEqual(a.provider.rawBytes(), b.provider.rawBytes(), "dust is stateless: the same clock gives the same frame")
  }

  func testDustMotesMoveWithTheClock() throws {
    _ = try loadDressForm()
    let preset = try dressFormPreset()
    let a = try render(preset, immersion: .full, size: 128, time: 1.0)
    let b = try render(preset, immersion: .full, size: 128, time: 6.5)
    XCTAssertNotEqual(a.provider.rawBytes(), b.provider.rawBytes(), "particles drift over time")
  }

  // MARK: Switching and lighting (EnvironmentRenderer state, no GPU frames needed)

  func makeRenderer() throws -> EnvironmentRenderer {
    EnvironmentRenderer(renderDevice: try RenderDevice(), brushTextureRoot: RenderTestSupport.tempDirectory("empty"))
  }

  func testFadesThroughBlackWhenSwitching() throws {
    let all = try EnvironmentCatalog.bundled()
    let dress = try XCTUnwrap(all.first { $0.name == "DressForm" })
    let blue = try XCTUnwrap(all.first { $0.name == "Blue" })
    let r = try makeRenderer()
    XCTAssertNil(r.advance(now: 0, immersion: .full), "no environment: the lighting is left alone")

    r.select(EnvironmentSelection(preset: dress), now: 10)
    _ = r.advance(now: 10, immersion: .full)
    XCTAssertEqual(r.level, 0, accuracy: 1e-4)
    var l = try XCTUnwrap(r.advance(now: 10.25, immersion: .full))
    XCTAssertEqual(r.level, 0.5, accuracy: 1e-3)
    XCTAssertEqual(l.light0Color.x, SceneLighting(environment: dress).light0Color.x * 0.5, accuracy: 1e-4,
                   "lights fade with the environment")
    _ = r.advance(now: 10.6, immersion: .full)
    XCTAssertEqual(r.level, 1, accuracy: 1e-4)

    // Switch: fade out over 0.5 s, swap, fade in over 0.5 s.
    r.select(EnvironmentSelection(preset: blue), now: 20)
    _ = r.advance(now: 20.25, immersion: .full)
    XCTAssertEqual(r.activePreset?.name, "DressForm")
    XCTAssertEqual(r.level, 0.5, accuracy: 1e-3)
    _ = r.advance(now: 20.5, immersion: .full)
    XCTAssertEqual(r.activePreset?.name, "Blue", "swapped at black")
    XCTAssertEqual(r.level, 0, accuracy: 1e-3)
    l = try XCTUnwrap(r.advance(now: 21.1, immersion: .full))
    XCTAssertEqual(r.level, 1, accuracy: 1e-4)
    XCTAssertEqual(l.light0Color, SceneLighting(environment: blue).light0Color)

    // Selecting what is shown again changes nothing; nil fades out and removes it.
    r.select(EnvironmentSelection(preset: blue), now: 22)
    XCTAssertEqual(r.advance(now: 22, immersion: .full) != nil, true)
    XCTAssertEqual(r.level, 1, accuracy: 1e-4)
    r.select(nil, now: 30)
    _ = r.advance(now: 30.25, immersion: .full)
    XCTAssertTrue(r.isActive)
    XCTAssertNil(r.advance(now: 30.6, immersion: .full))
    XCTAssertFalse(r.isActive)
  }

  func testInstantSelectionAndPassthroughSkipTheFade() throws {
    let all = try EnvironmentCatalog.bundled()
    let dress = try XCTUnwrap(all.first { $0.name == "DressForm" })
    let blue = try XCTUnwrap(all.first { $0.name == "Blue" })
    let r = try makeRenderer()
    r.select(EnvironmentSelection(preset: dress, instant: true), now: 0)
    XCTAssertNotNil(r.advance(now: 0, immersion: .full))
    XCTAssertEqual(r.level, 1)
    // Over passthrough a switch is immediate: there is no black to fade through.
    r.select(EnvironmentSelection(preset: blue), now: 5)
    _ = r.advance(now: 5.01, immersion: .mixed)
    XCTAssertEqual(r.activePreset?.name, "Blue")
    XCTAssertEqual(r.level, 1)
  }

  func testPassthroughLightingKeepsTheSceneLightsButDropsFog() throws {
    let dress = try dressFormPreset()
    let r = try makeRenderer()
    r.select(EnvironmentSelection(preset: dress, instant: true), now: 0)
    try XCTSkipUnless(r.waitForContent(), "run `make import-upstream` to create the environment content")
    let full = try XCTUnwrap(r.advance(now: 1, immersion: .full))
    XCTAssertEqual(full.fogColor.w, 1, "DressForm has fog")
    XCTAssertGreaterThan(full.fogParams.x, 0)
    let mixed = try XCTUnwrap(r.advance(now: 1, immersion: .mixed))
    XCTAssertEqual(mixed.fogColor, .zero, "the real room has no fog")
    XCTAssertEqual(mixed.light0Dir, full.light0Dir, "lit from where the scene lights it")
    XCTAssertEqual(mixed.light1Dir, full.light1Dir)
    // Over passthrough the colours are neutral (the scene's dusk purples would tint a prop in a real room).
    for c in [mixed.light0Color, mixed.light1Color, mixed.ambientColor] {
      XCTAssertEqual(c.x, c.z, accuracy: 0.1 * c.x, "neutral: r and b agree")
      XCTAssertGreaterThan(c.x, 0.2)
    }
    XCTAssertGreaterThan(mixed.light0Color.x, mixed.ambientColor.x * 2, "a key light with form, not flat ambient")
    XCTAssertNotEqual(mixed.ambientColor, full.ambientColor, "DressForm's own ambient is purple")
    // Directions come from the preset (DressForm main light, see gap analysis 09 section 1.1.4).
    XCTAssertEqual(full.light0Dir.x, -0.43, accuracy: 0.02)
    XCTAssertEqual(full.light0Dir.y, 0.766, accuracy: 0.02)
  }

  func testPassthroughKeepsItsOwnLightingUnlessTheEnvironmentHasProps() throws {
    let all = try EnvironmentCatalog.bundled()
    let standard = try XCTUnwrap(all.first { $0.guid == EnvironmentCatalog.standardGuid })
    let r = try makeRenderer()
    r.select(EnvironmentSelection(preset: standard, instant: true), now: 0)
    _ = r.waitForContent()
    XCTAssertNotNil(r.advance(now: 1, immersion: .full), "full immersion uses Standard's sky and lights")
    XCTAssertNil(r.advance(now: 1, immersion: .mixed), "no props: the plain room keeps the existing rig")
  }

  // MARK: Floor

  func testFloorIsMeasuredWhenKnownAndEstimatedFromTheEyesOtherwise() {
    var f = EnvironmentFloor()
    XCTAssertEqual(f.y, 0, "nothing known yet: the world origin")
    f.observe(measured: nil, eyeY: 1.55)
    XCTAssertEqual(f.y, 0, "eyes 1.55 m above the origin: the origin is on the floor")
    f.observe(measured: nil, eyeY: 1.1)
    XCTAssertEqual(f.y, 0, "a seated user is still above the threshold")
    f.observe(measured: nil, eyeY: 0.02)
    XCTAssertEqual(f.y, 0.02 - EnvironmentFloor.standingEyeHeight, accuracy: 1e-5, "origin at head height: the floor is below")
    XCTAssertFalse(f.isMeasured)
    f.observe(measured: -0.04, eyeY: 0.02)
    XCTAssertEqual(f.y, -0.04, "a measured floor wins")
    XCTAssertTrue(f.isMeasured)
    XCTAssertTrue(f.differs(from: 0))
    XCTAssertFalse(f.differs(from: -0.05))
  }

  /// The simulator puts the world origin at head height. A room placed on the estimated floor must look
  /// exactly like the same room seen from the same height above a floor-level origin.
  func testRoomStandsOnTheFloorWhenTheOriginIsAtHeadHeight() throws {
    _ = try loadDressForm()
    let preset = try dressFormPreset()
    let floorOrigin = try render(preset, immersion: .mixed, size: 128, headY: 1.6)
    let headOrigin = try render(preset, immersion: .mixed, size: 128, headY: 0.0)
    let a = try RenderTestSupport.hdrPixels(RenderTestSupport.Scene(rd: floorOrigin.rd, engine: floorOrigin.engine, provider: floorOrigin.provider))
    let b = try RenderTestSupport.hdrPixels(RenderTestSupport.Scene(rd: headOrigin.rd, engine: headOrigin.engine, provider: headOrigin.provider))
    XCTAssertGreaterThan(a.pixels.filter { $0.w > 0.5 }.count, 500, "the form is in view")
    var worst: Float = 0
    for (p, q) in zip(a.pixels, b.pixels) { worst = max(worst, simd_reduce_max(simd_abs(p - q))) }
    XCTAssertLessThan(worst, 0.01, "same view of the room whether the origin is at the floor or at the head")
  }

  // MARK: Placement


  func testRoomInFrontOfUserPutsThePropsAheadOfTheUserOnTheFloor() {
    func world(_ m: simd_float4x4, _ tb: SIMD3<Float>) -> SIMD3<Float> {
      let p = m * SIMD4(tb, 1)
      return SIMD3(p.x, p.y, p.z)
    }
    // Facing world -Z (the default): the dress form (room z = 5 dm) is `propDistance` ahead of the head.
    let ahead = SketchPlacement.worldFromRoomInFrontOfUser(head: RenderEngine.translation(SIMD3(0.3, 1.6, 0.2)), propDistance: 1.2)
    let prop = world(ahead, SIMD3(0, 0, 5))
    XCTAssertEqual(prop.x, 0.3, accuracy: 1e-4)
    XCTAssertEqual(prop.y, 0, accuracy: 1e-4)
    XCTAssertEqual(prop.z, 0.2 - 1.2, accuracy: 1e-4)
    XCTAssertEqual(world(ahead, SIMD3(0, 10, 0)).y, 1.0, accuracy: 1e-4, "10 dm above the room origin is 1 m up")

    // Facing +X (a quarter turn): the room turns with the user and the props stay straight ahead.
    let turn = simd_float4x4(simd_quatf(angle: -.pi / 2, axis: SIMD3(0, 1, 0)))
    let east = SketchPlacement.worldFromRoomInFrontOfUser(head: RenderEngine.translation(SIMD3(1, 1.6, 2)) * turn, propDistance: 1.2)
    let propEast = world(east, SIMD3(0, 0, 5))
    XCTAssertEqual(propEast.x, 2.2, accuracy: 1e-4)
    XCTAssertEqual(propEast.z, 2.0, accuracy: 1e-4)
    // The front of the form (room -Z) points back at the user.
    let toUser = world(east, SIMD3(0, 0, 4)) - propEast
    XCTAssertLessThan(toUser.x, 0, "the form faces the user, who stands at smaller x")

    // Looking straight down (no usable horizontal forward) falls back to world -Z instead of NaNs.
    let down = simd_float4x4(simd_quatf(angle: -.pi / 2, axis: SIMD3(1, 0, 0)))
    let fallback = SketchPlacement.worldFromRoomInFrontOfUser(head: RenderEngine.translation(SIMD3(0, 1.6, 0)) * down, propDistance: 1.0)
    XCTAssertFalse(world(fallback, SIMD3(0, 0, 5)).x.isNaN)
  }

  func testRoomPlacementDrawsThePropsWhereTheMathSays() throws {
    _ = try loadDressForm()
    // Head at the origin facing -Z; room placed so the form is 1.0 m ahead instead of 0.5 m.
    var settings = RenderSettings()
    settings.immersion = .mixed
    settings.audio = .off
    settings.timeOverride = 3
    settings.bloom.enabled = false
    func coverage(_ placement: SketchPlacement) throws -> Int {
      var st = settings
      st.placement = placement
      let rd = try RenderDevice()
      let engine = RenderEngine(renderDevice: rd, settings: st, textureRoot: RenderTestSupport.tempDirectory("empty"))
      engine.debugShareTransients = true
      let provider = OffscreenViewProvider(device: rd.device, width: 160, height: 160)
      engine.inbox.post(.resetSketch(boundsMin: .zero, boundsMax: .zero))
      engine.inbox.post(.setPlacement(placement))
      engine.inbox.post(.setEnvironment(EnvironmentSelection(preset: try dressFormPreset(), instant: true)))
      engine.renderOnce(on: provider)
      XCTAssertTrue(engine.waitForEnvironmentContent())
      for _ in 0 ..< 3 { engine.renderOnce(on: provider) }
      let cb = rd.queue.makeCommandBuffer()!
      cb.commit(); cb.waitUntilCompleted()
      let hdr = try RenderTestSupport.hdrPixels(RenderTestSupport.Scene(rd: rd, engine: engine, provider: provider))
      return hdr.pixels.filter { $0.w > 0.5 }.count
    }
    let near = try coverage(.worldOrigin)
    let far = try coverage(.roomInFrontOfUser(propDistance: 1.0))
    XCTAssertGreaterThan(near, 0)
    XCTAssertGreaterThan(far, 0, "the form is still in view")
    XCTAssertGreaterThan(near, far * 3 / 2, "twice as far away covers clearly fewer pixels (\(near) vs \(far))")
  }

  func testPresetsWithoutContentStillGiveSkyAndLights() throws {
    let all = try EnvironmentCatalog.bundled()
    let hot = try XCTUnwrap(all.first { $0.name == "Hot" })
    XCTAssertNil(EnvironmentSelection(preset: hot).contentName)
    // Whether or not its dust file exists, the sky and lights still show.
    let s = try render(all.first { $0.name == "PinkLemonade" }, immersion: .full, size: 64, requireContent: false)
    let hdr = try RenderTestSupport.hdrPixels(RenderTestSupport.Scene(rd: s.rd, engine: s.engine, provider: s.provider))
    XCTAssertTrue(hdr.pixels.allSatisfy { $0.x + $0.y + $0.z > 0.1 }, "the gradient sky fills the view")
  }
}
