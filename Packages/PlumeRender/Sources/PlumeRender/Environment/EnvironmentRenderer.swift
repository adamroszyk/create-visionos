// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// Tilt Brush environments (renderer-spec section 6): the sky, the baked stage and props, the dust
// motes and the scene lights of a preset such as DressForm (a dress form on a stage).
//
// What shows depends on the immersion style:
//   .full   everything: gradient sky, stage, floor, backdrop, props, dust, fog and the preset's lights;
//   .mixed  only the *props* (the dress form), lit by the preset's lights, no sky, no fog: the real room
//           stays visible and the mannequin stands in it.
//
// Switching environments fades through black over 0.5 s + 0.5 s like `SceneSettings.cs` (the lights,
// ambient and fog colour fade with it, so strokes darken and relight too). Over passthrough there is no
// fade: the props swap at once.
//
// Threading: everything here runs on the render thread except the asset loads, which run on a
// background queue and hand their result over under a lock.

import Foundation
import Metal
import MetalKit
import QuartzCore
import simd
import BrushKit
import PlumeShaderTypes

private let log = PlumeLogger("environment")

// MARK: - Public selection

/// An environment to show (nil in `RenderCommand.setEnvironment` removes it).
public struct EnvironmentSelection: Sendable {
  public var preset: EnvironmentPreset
  /// Skip the fade through black (opening a sketch, tests, the CLI).
  public var instant: Bool

  public init(preset: EnvironmentPreset, instant: Bool = false) {
    self.preset = preset
    self.instant = instant
  }

  /// The panorama file ("nightsky" for `Skies/nightsky.jpg`) of a cubemap sky, nil for gradient skies.
  /// "Assets/Resources/Cubemaps/milkyway_PNG.png" -> "milkyway".
  public var skyName: String? {
    guard let cube = preset.skybox.cubemap, !cube.isEmpty else { return nil }
    var base = ((cube as NSString).lastPathComponent as NSString).deletingPathExtension
    if base.hasSuffix("_PNG") { base.removeLast(4) }
    return base
  }

  /// The `Resources/Environments` folder name of the preset's content ("DressForm"), nil for presets
  /// without geometry (the colour and gradient presets).
  public var contentName: String? {
    // "EnvironmentPrefabs/DressForm" -> "DressForm"; Hot and NoLights name "EnvironmentPrefabs/" (no content).
    guard let prefab = preset.environmentPrefab,
          let name = prefab.split(separator: "/", omittingEmptySubsequences: false).last, !name.isEmpty
    else { return nil }
    return String(name)
  }
}

// MARK: - Constant blocks (mirrors of Environment.metal; float4 members only, so no padding)

struct EnvMaterialUniforms {
  var color = SIMD4<Float>(1, 1, 1, 1)
  var uvAdjust = SIMD4<Float>(1, 1, 0, 0)
  /// x kind (0 diffuse, 1 diffuse x lightmap, 2 flat colour, 3 emissive), y fog, z fade, w reserved.
  var params = SIMD4<Float>(0, 1, 1, 0)
  var spec = SIMD4<Float>(0, 0, 0, 0)
}

struct EnvSkyUniforms {
  var colorA = SIMD4<Float>(0, 0, 0, 1)
  var colorB = SIMD4<Float>(0, 0, 0, 1)
  /// xyz gradient direction, w fade.
  var direction = SIMD4<Float>(0, 1, 0, 1)
}

struct EnvPanoSkyUniforms {
  /// rgb tint * exposure, w fade.
  var tint = SIMD4<Float>(1, 1, 1, 1)
}

struct EnvDustUniforms {
  var center = SIMD4<Float>(0, 15, 0, 15)
  var box = SIMD4<Float>(60, 60, 45, 225)
  var look = SIMD4<Float>(0.1, 0, 20, 0.5)
  var color = SIMD4<Float>(0.15, 0.15, 0.15, 1)
  var curveT = SIMD4<Float>(0, 0.09, 0.9, 1)
  var curveV = SIMD4<Float>(0, 1, 1, 0)
  /// xyz emission direction, w drift speed (dm/s).
  var drift = SIMD4<Float>(0, 1, 0, 0.05)
}

struct EnvShadowUniforms {
  /// x centre x, y centre z, z radius (dm), w opacity.
  var params = SIMD4<Float>(0, 0, 3, 0.45)
}

struct EnvParticleUniforms {
  var center = SIMD4<Float>(0, 0, 0, 10)
  /// x 0 box / 1 sphere shell / 2 sphere volume, y count, z radius, w spin.
  var shape = SIMD4<Float>(0, 0, 0, 0)
  /// xyz box size along the world axes, w random start roll.
  var box = SIMD4<Float>(1, 1, 1, 0)
  /// x fall speed, y sway amplitude, z sway period.
  var motion = SIMD4<Float>(0, 0, 0, 0)
  /// x min size, y max size, z tint alpha.
  var size = SIMD4<Float>(1, 1, 0.5, 0)
  var colorA = SIMD4<Float>(1, 1, 1, 1)
  var colorB = SIMD4<Float>(1, 1, 1, 1)
  /// rgb _TintColor, w fade.
  var tint = SIMD4<Float>(0.5, 0.5, 0.5, 1)
  var curveT = SIMD4<Float>(0, 1, 1, 1)
  var curveV = SIMD4<Float>(1, 1, 1, 1)
}

// MARK: - GPU content

/// One environment's geometry and textures, resident on the GPU.
final class EnvironmentContent {
  struct Draw {
    var firstIndex: Int
    var indexCount: Int
    var isProp: Bool
    var material: EnvMaterialUniforms
    var baseTexture: MTLTexture
    var lightTexture: MTLTexture
  }

  struct Dust {
    var uniforms: EnvDustUniforms
    var count: Int
    var texture: MTLTexture
  }

  struct Particles {
    var uniforms: EnvParticleUniforms
    var count: Int
    var texture: MTLTexture
  }

  let name: String
  let mesh: PlumeMesh
  let vertexBuffer: MTLBuffer
  let indexBuffer: MTLBuffer
  private(set) var draws: [Draw] = []
  private(set) var dust: [Dust] = []
  private(set) var particles: [Particles] = []
  private(set) var shadow: EnvShadowUniforms?

  var hasProps: Bool { draws.contains { $0.isProp } }
  var triangleCount: Int { mesh.triangleCount }

  init(mesh: PlumeMesh, device: MTLDevice, textures: TextureLibrary) throws {
    self.name = mesh.name
    self.mesh = mesh
    guard let vb = mesh.vertexData.withUnsafeBytes({ device.makeBuffer(bytes: $0.baseAddress!, length: max($0.count, 4), options: .storageModeShared) }),
          let ib = mesh.indexData.withUnsafeBytes({ device.makeBuffer(bytes: $0.baseAddress!, length: max($0.count, 4), options: .storageModeShared) })
    else { throw RenderError.pipeline("could not allocate environment buffers for \(mesh.name)") }
    vb.label = "Plume.Environment.\(mesh.name).vertices"
    ib.label = "Plume.Environment.\(mesh.name).indices"
    vertexBuffer = vb
    indexBuffer = ib

    for s in mesh.submeshes where s.lod != "low" {
      var m = EnvMaterialUniforms()
      let c = s.material.color
      m.color = SIMD4(c.count > 0 ? c[0] : 1, c.count > 1 ? c[1] : 1, c.count > 2 ? c[2] : 1, 1)
      if let u = s.material.uvAdjust, u.count == 4 { m.uvAdjust = SIMD4(u[0], u[1], u[2], u[3]) }
      switch s.material.kind {
      case "diffuseLightmap": m.params.x = 1
      case "black": m.params.x = 2; m.params.y = 0
      case "emissive": m.params.x = 3; m.params.y = 0
      default: m.params.x = 0
      }
      if let sc = s.material.specColor, sc.count >= 3 { m.spec = SIMD4(sc[0], sc[1], sc[2], s.material.gloss ?? 0) }
      let base = s.material.baseColorTex.map { textures.texture(path: $0) } ?? textures.white
      let light = s.material.lightMapTex.map { textures.texture(path: $0) } ?? textures.white
      draws.append(Draw(firstIndex: s.firstIndex, indexCount: s.indexCount, isProp: s.isProp, material: m,
                        baseTexture: base, lightTexture: light))
    }

    if let sh = mesh.shadow, sh.center.count == 2 {
      shadow = EnvShadowUniforms(params: SIMD4(sh.center[0], sh.center[1], sh.radius, sh.opacity))
    }

    for p in mesh.particles where p.lod != "low" {
      func v3(_ a: [Float], _ fallback: SIMD3<Float>) -> SIMD3<Float> { a.count >= 3 ? SIMD3(a[0], a[1], a[2]) : fallback }
      func rgba(_ a: [Float]) -> SIMD4<Float> { a.count >= 4 ? SIMD4(a[0], a[1], a[2], a[3]) : (a.count == 3 ? SIMD4(a[0], a[1], a[2], 1) : SIMD4(1, 1, 1, 1)) }
      var keys = (p.sizeCurve ?? [[0, 1], [1, 1]]).filter { $0.count == 2 }
      if keys.isEmpty { keys = [[0, 1], [1, 1]] }
      while keys.count < 4 { keys.append(keys[keys.count - 1]) }
      let curveT = SIMD4<Float>(keys[0][0], keys[1][0], keys[2][0], keys[3][0])
      let curveV = SIMD4<Float>(keys[0][1], keys[1][1], keys[2][1], keys[3][1])
      let tint = (p.tint?.count ?? 0) >= 3 ? p.tint! : [0.5, 0.5, 0.5, 0.5]
      let pos = v3(p.position, .zero)
      let tex = p.texture.map { textures.texture(path: $0) } ?? textures.white
      let count = max(0, min(p.maxParticles, p.count))
      if p.kind == "dust" {
        var d = EnvDustUniforms()
        let box = v3(p.boxSize, SIMD3(1, 1, 1))
        d.center = SIMD4(pos, p.lifetime)
        d.box = SIMD4(box, Float(count))
        d.look = SIMD4(p.sizeMax, 0, p.bokehDistance ?? 20, 0.5)   // near plane: 0.05 m = 0.5 dm
        let col = rgba(p.colorA)
        d.color = SIMD4(col.x * tint[0], col.y * tint[1], col.z * tint[2], 1)
        d.curveT = curveT
        d.curveV = curveV
        let dir = v3(p.direction, SIMD3(0, 1, 0))
        d.drift = SIMD4(dir, p.speed)
        dust.append(Dust(uniforms: d, count: count, texture: tex))
      } else {
        var u = EnvParticleUniforms()
        u.center = SIMD4(pos, p.lifetime)
        let shape: Float = p.shape == "box" ? 0 : (p.shape == "sphere" ? 2 : 1)
        u.shape = SIMD4(shape, Float(count), p.radius, p.spin)
        u.box = SIMD4(v3(p.boxSize, SIMD3(1, 1, 1)), p.rollStart)
        u.motion = SIMD4(p.fall, p.sway, p.swayPeriod, 0)
        u.size = SIMD4(p.sizeMin, p.sizeMax, tint.count > 3 ? tint[3] : 0.5, 0)
        u.colorA = rgba(p.colorA)
        u.colorB = rgba(p.colorB)
        u.tint = SIMD4(tint[0], tint[1], tint[2], 1)
        u.curveT = curveT
        u.curveV = curveV
        particles.append(Particles(uniforms: u, count: count, texture: tex))
      }
    }
  }
}

// MARK: - Pipelines

final class EnvironmentPipelines {
  enum Kind: Hashable { case mesh, sky, skyPano, dust, particle, shadow }

  struct Key: Hashable {
    var kind: Kind
    var amplified: Bool
    var viewCount: Int
    var depthFormat: MTLPixelFormat
  }

  private let rd: RenderDevice
  private var cache: [Key: MTLRenderPipelineState] = [:]
  private var depthStates: [String: MTLDepthStencilState] = [:]

  init(_ rd: RenderDevice) { self.rd = rd }

  func pipeline(_ k: Key) throws -> MTLRenderPipelineState {
    if let p = cache[k] { return p }
    let fc = MTLFunctionConstantValues()
    var amplified = k.amplified
    fc.setConstantValue(&amplified, type: .bool, index: Int(PLFCAmplified.rawValue))
    let (vs, fs): (String, String)
    switch k.kind {
    case .mesh: (vs, fs) = ("vs_env", "fs_env")
    case .sky: (vs, fs) = ("vs_env_sky", "fs_env_sky")
    case .skyPano: (vs, fs) = ("vs_env_sky", "fs_env_sky_pano")
    case .dust: (vs, fs) = ("vs_env_dust", "fs_env_dust")
    case .particle: (vs, fs) = ("vs_env_particle", "fs_env_particle")
    case .shadow: (vs, fs) = ("vs_env_shadow", "fs_env_shadow")
    }
    let d = MTLRenderPipelineDescriptor()
    d.label = "Plume.Environment.\(k.kind)\(k.amplified ? ".amp" : "")"
    d.vertexFunction = try rd.library.makeFunction(name: vs, constantValues: fc)
    d.fragmentFunction = try rd.library.makeFunction(name: fs, constantValues: fc)
    d.depthAttachmentPixelFormat = k.depthFormat
    if k.depthFormat == .depth32Float_stencil8 { d.stencilAttachmentPixelFormat = k.depthFormat }
    if k.amplified { d.maxVertexAmplificationCount = k.viewCount }
    let c0 = d.colorAttachments[0]!
    c0.pixelFormat = SceneFormats.hdr
    if k.kind == .dust {
      // Additive (`Blend One One`): adds light, leaves the destination alpha alone.
      c0.isBlendingEnabled = true
      c0.rgbBlendOperation = .add
      c0.alphaBlendOperation = .add
      c0.sourceRGBBlendFactor = .one
      c0.destinationRGBBlendFactor = .one
      c0.sourceAlphaBlendFactor = .zero
      c0.destinationAlphaBlendFactor = .one
    }
    if k.kind == .shadow {
      // Premultiplied alpha over whatever is behind (the real room): black with coverage.
      c0.isBlendingEnabled = true
      c0.rgbBlendOperation = .add
      c0.alphaBlendOperation = .add
      c0.sourceRGBBlendFactor = .one
      c0.destinationRGBBlendFactor = .oneMinusSourceAlpha
      c0.sourceAlphaBlendFactor = .one
      c0.destinationAlphaBlendFactor = .oneMinusSourceAlpha
    }
    if k.kind == .particle {
      // Legacy `Particles/Additive`: `Blend SrcAlpha One`; the destination alpha is left alone.
      c0.isBlendingEnabled = true
      c0.rgbBlendOperation = .add
      c0.alphaBlendOperation = .add
      c0.sourceRGBBlendFactor = .sourceAlpha
      c0.destinationRGBBlendFactor = .one
      c0.sourceAlphaBlendFactor = .zero
      c0.destinationAlphaBlendFactor = .one
    }
    let c1 = d.colorAttachments[1]!
    c1.pixelFormat = SceneFormats.glow
    c1.writeMask = []   // the environment never claims glow distance
    let p = try rd.device.makeRenderPipelineState(descriptor: d)
    cache[k] = p
    return p
  }

  /// Reverse-Z: nearer = greater.
  func depthState(write: Bool) -> MTLDepthStencilState {
    let name = write ? "write" : "test"
    if let s = depthStates[name] { return s }
    let d = MTLDepthStencilDescriptor()
    d.depthCompareFunction = .greaterEqual
    d.isDepthWriteEnabled = write
    d.label = "Plume.Environment.Depth.\(name)"
    let s = rd.device.makeDepthStencilState(descriptor: d)!
    depthStates[name] = s
    return s
  }
}

// MARK: - Renderer

final class EnvironmentRenderer {
  /// One half of the fade through black (`SceneSettings.m_TransitionSpeed = 2`).
  static let fadeSeconds = 0.5

  private let rd: RenderDevice
  let root: URL?
  private let textures: TextureLibrary
  private let samplers: SamplerCache
  private let pipelines: EnvironmentPipelines
  private let loadQueue = DispatchQueue(label: "Plume.EnvironmentLoad", qos: .userInitiated)
  private let lock = NSLock()
  private var ready: [String: EnvironmentContent] = [:]
  private var failed: Set<String> = []
  /// Presets with no baked file: sky and lights only, by design (not an error).
  private var noContent: Set<String> = []
  private var loading: Set<String> = []
  /// Sky panoramas by name ("nightsky"), loaded on `loadQueue`.
  private var skies: [String: MTLTexture] = [:]
  private var skiesLoading: Set<String> = []
  private var skiesFailed: Set<String> = []
  private lazy var skyLoader = MTKTextureLoader(device: rd.device)

  private struct Shown {
    var preset: EnvironmentPreset
    var contentName: String?
    var content: EnvironmentContent?
  }
  private var shown: Shown?
  private var desired: EnvironmentSelection?
  private var fadeStart = 0.0
  private enum Fade { case steady, out, `in` }
  private var fade = Fade.steady
  /// 0...1: how much of the environment shows (the fade through black).
  private(set) var level: Float = 1

  /// Debug: `PLUME_ENV_CULL` = none | back | front.
  private let cull: MTLCullMode = {
    switch ProcessInfo.processInfo.environment["PLUME_ENV_CULL"] {
    case "none": return .none
    case "front": return .front
    default: return .back
    }
  }()

  init(renderDevice: RenderDevice, brushTextureRoot: URL?) {
    rd = renderDevice
    root = Self.defaultRoot(brushRoot: brushTextureRoot)
    textures = TextureLibrary(device: renderDevice.device, root: root)
    samplers = SamplerCache(device: renderDevice.device)
    pipelines = EnvironmentPipelines(renderDevice)
  }

  /// `$PLUME_ENVIRONMENTS`, the folder next to the brush textures (`Brushes/../Environments`, the app
  /// bundle and the repo's `Resources` both have that shape), the app bundle, then a source checkout.
  static func defaultRoot(brushRoot: URL?) -> URL? {
    let fm = FileManager.default
    if let env = ProcessInfo.processInfo.environment["PLUME_ENVIRONMENTS"], fm.fileExists(atPath: env) {
      return URL(fileURLWithPath: env, isDirectory: true)
    }
    if let sibling = brushRoot?.deletingLastPathComponent().appendingPathComponent("Environments", isDirectory: true),
       fm.fileExists(atPath: sibling.path) {
      return sibling
    }
    if let bundled = Bundle.main.resourceURL?.appendingPathComponent("Environments", isDirectory: true),
       fm.fileExists(atPath: bundled.path) {
      return bundled
    }
    var u = URL(fileURLWithPath: #filePath)
    for _ in 0 ..< 6 { u.deleteLastPathComponent() }
    let repo = u.appendingPathComponent("Resources/Environments", isDirectory: true)
    return fm.fileExists(atPath: repo.path) ? repo : nil
  }

  // MARK: State

  var isActive: Bool { shown != nil }
  var activePreset: EnvironmentPreset? { shown?.preset }
  var activeContent: EnvironmentContent? { shown?.content }
  /// The texture library the environment textures are read from (tests).
  var textureLibrary: TextureLibrary { textures }

  /// Chooses the environment to show. nil removes it (after a fade). Selecting the environment that is
  /// already shown, or already on its way, is a no-op.
  func select(_ selection: EnvironmentSelection?, now: Double) {
    if selection?.preset.guid == desired?.preset.guid { return }
    desired = selection
    if selection?.instant == true || shown == nil {
      swapToDesired(now: now, fadeIn: selection?.instant != true)
    } else {
      // Fade out from wherever the level is now (a switch can arrive mid fade-in).
      fade = .out
      fadeStart = now - Double(1 - level) * Self.fadeSeconds
    }
  }

  private func swapToDesired(now: Double, fadeIn: Bool) {
    if let d = desired {
      shown = Shown(preset: d.preset, contentName: d.contentName, content: nil)
      if let name = d.contentName { requestContent(name) }
      if let sky = d.skyName { requestSky(sky) }
      adoptReadyContent()
    } else {
      shown = nil
    }
    fade = fadeIn && shown != nil ? .in : .steady
    fadeStart = now
    level = fade == .in ? 0 : 1
  }

  /// Advances the fade and picks up finished loads. Returns the lighting strokes should use while an
  /// environment is shown (nil: leave `RenderSettings.lighting` alone). Full immersion always uses the
  /// preset's rig; passthrough only when the environment has props in the room.
  func advance(now: Double, immersion: ImmersionMode) -> SceneLighting? {
    adoptReadyContent()
    if immersion != .full, fade != .steady {
      // Over passthrough nothing fades: complete any transition now.
      if fade == .out { swapToDesired(now: now, fadeIn: false) }
      fade = .steady
      level = 1
    }
    switch fade {
    case .steady:
      level = 1
    case .out:
      let t = Float((now - fadeStart) / Self.fadeSeconds)
      level = max(0, 1 - t)
      if t >= 1 { swapToDesired(now: now, fadeIn: true) }
    case .in:
      let t = Float((now - fadeStart) / Self.fadeSeconds)
      level = min(1, t)
      if t >= 1 { fade = .steady; level = 1 }
    }
    guard let preset = shown?.preset else { return nil }
    // Over passthrough only an environment that puts something in the room (a dress form) lights the
    // strokes; Standard and the colour presets leave the rig alone, so a plain room is lit as before.
    if immersion != .full, shown?.content?.hasProps != true { return nil }
    var l = SceneLighting(environment: preset)
    let k = level
    l.light0Color = SIMD4(l.light0Color.x * k, l.light0Color.y * k, l.light0Color.z * k, l.light0Color.w)
    l.light1Color = SIMD4(l.light1Color.x * k, l.light1Color.y * k, l.light1Color.z * k, l.light1Color.w)
    l.ambientColor = SIMD4(l.ambientColor.x * k, l.ambientColor.y * k, l.ambientColor.z * k, l.ambientColor.w)
    l.fogColor = SIMD4(l.fogColor.x * k, l.fogColor.y * k, l.fogColor.z * k, l.fogColor.w)
    l.reflection = SIMD4(l.reflection.x * k, l.reflection.y, l.reflection.z, l.reflection.w)
    if immersion != .full { l = Self.passthroughRig(l) }
    return l
  }

  /// The light rig over passthrough: the scene's light *directions* (so the props are lit from where the
  /// scene lights them) but neutral colours, a dim even fill and no fog. The scenes' own colours are dusk
  /// purples and snow blues that would tint a prop standing in a real room.
  static func passthroughRig(_ scene: SceneLighting) -> SceneLighting {
    var l = scene
    l.light0Color = SIMD4(1.8, 1.76, 1.7, 1)       // as strong as DressForm's own key (1.8)
    l.light1Color = SIMD4(0.40, 0.41, 0.43, 1)
    l.ambientColor = SIMD4(0.45, 0.45, 0.47, 1)
    l.fogColor = .zero
    l.fogParams = .zero
    return l
  }

  // MARK: Loading

  private func requestContent(_ name: String) {
    lock.lock()
    let known = ready[name] != nil || failed.contains(name) || noContent.contains(name) || loading.contains(name)
    if !known { loading.insert(name) }
    lock.unlock()
    guard !known, let root else {
      if root == nil { log.error("environment \(name): no Environments folder found (set PLUME_ENVIRONMENTS)") }
      return
    }
    let url = root.appendingPathComponent(name).appendingPathComponent(name.lowercased() + ".plumemesh")
    guard FileManager.default.fileExists(atPath: url.path) else {
      lock.lock(); noContent.insert(name); loading.remove(name); lock.unlock()
      log.info("environment \(name): no baked meshes (sky and lights only)")
      return
    }
    loadQueue.async { [self] in
      let t0 = CACurrentMediaTime()
      do {
        let mesh = try PlumeMesh.load(url: url)
        let content = try EnvironmentContent(mesh: mesh, device: rd.device, textures: textures)
        lock.lock(); ready[name] = content; loading.remove(name); lock.unlock()
        log.info("environment \(name) ready: \(mesh.triangleCount) tris, \(content.draws.count) meshes, \(content.dust.count) dust systems, \(String(format: "%.0f", (CACurrentMediaTime() - t0) * 1000)) ms")
      } catch {
        lock.lock(); failed.insert(name); loading.remove(name); lock.unlock()
        log.error("environment \(name): \(error) (\(url.path)); showing sky and lights only")
      }
    }
  }

  private func requestSky(_ name: String) {
    lock.lock()
    let known = skies[name] != nil || skiesFailed.contains(name) || skiesLoading.contains(name)
    if !known { skiesLoading.insert(name) }
    lock.unlock()
    guard !known, let root else { return }
    let url = root.appendingPathComponent("Skies/\(name).jpg")
    loadQueue.async { [self] in
      do {
        let texture = try skyLoader.newTexture(URL: url, options: [
          .SRGB: false,                                    // gamma data (ADR 0006)
          .generateMipmaps: false,
          .allocateMipmaps: false,
          .textureUsage: MTLTextureUsage.shaderRead.rawValue,
          .textureStorageMode: MTLStorageMode.private.rawValue,
        ])
        texture.label = "Plume.Sky.\(name)"
        lock.lock(); skies[name] = texture; skiesLoading.remove(name); lock.unlock()
        log.info("sky \(name) ready: \(texture.width)x\(texture.height)")
      } catch {
        lock.lock(); skiesFailed.insert(name); skiesLoading.remove(name); lock.unlock()
        log.error("sky \(name): \(error) (\(url.path)); using the gradient")
      }
    }
  }

  private func skyTexture(_ name: String?) -> MTLTexture? {
    guard let name else { return nil }
    lock.lock(); defer { lock.unlock() }
    return skies[name]
  }

  private func adoptReadyContent() {
    guard var s = shown, s.content == nil, let name = s.contentName else { return }
    lock.lock(); let c = ready[name]; lock.unlock()
    if let c {
      s.content = c
      shown = s
    }
  }

  /// Blocks until the shown environment's content has loaded or failed (tests, the CLI).
  func waitForContent(timeout: TimeInterval = 20) -> Bool {
    let deadline = CACurrentMediaTime() + timeout
    while CACurrentMediaTime() < deadline {
      adoptReadyContent()
      guard let s = shown else { return true }
      var pending = false, bad = false
      lock.lock()
      if let name = s.contentName {
        if s.content == nil, !noContent.contains(name) { if failed.contains(name) { bad = true } else { pending = true } }
      }
      if let sky = desired?.skyName, skies[sky] == nil {
        if skiesFailed.contains(sky) { bad = true } else if skiesLoading.contains(sky) { pending = true }
      }
      lock.unlock()
      if bad { return false }
      if !pending { return true }
      Thread.sleep(forTimeInterval: 0.01)
    }
    return false
  }

  // MARK: Drawing

  /// Draws the environment into the open scene encoder, before the strokes. The engine has bound the
  /// frame, view and draw-parameter blocks; this leaves the cull mode set for meshes (the stroke loop
  /// sets its own per pass).
  func encode(_ enc: MTLRenderCommandEncoder, immersion: ImmersionMode, amplified: Bool, viewCount: Int,
              depthFormat: MTLPixelFormat) {
    guard let s = shown, level > 0 else { return }
    let full = immersion == .full
    func key(_ k: EnvironmentPipelines.Kind) -> EnvironmentPipelines.Key {
      .init(kind: k, amplified: amplified, viewCount: viewCount, depthFormat: depthFormat)
    }

    if full {
      do {
        let pano = skyTexture(EnvironmentSelection(preset: s.preset).skyName)
        enc.setRenderPipelineState(try pipelines.pipeline(key(pano == nil ? .sky : .skyPano)))
        enc.setDepthStencilState(pipelines.depthState(write: true))
        enc.setCullMode(.none)
        if let pano {
          // `Skybox.shader`: texture * _Tint * _Exposure.
          let t = s.preset.skybox.tint ?? [1, 1, 1, 1]
          let e = s.preset.skybox.exposure ?? 1
          var sky = EnvPanoSkyUniforms(tint: SIMD4(t[0] * e, t[1] * e, t[2] * e, level))
          enc.setFragmentBytes(&sky, length: MemoryLayout<EnvPanoSkyUniforms>.stride, index: Int(PLBindMaterial.rawValue))
          enc.setFragmentTexture(pano, index: Int(PLTexMain.rawValue))
          enc.setFragmentSamplerState(samplers.state(SamplerSettings(wrapU: .repeat, wrapV: .clamp, trilinear: false, anisotropy: 1)),
                                      index: Int(PLSamplerMain.rawValue))
        } else {
          var sky = EnvSkyUniforms()
          let a = s.preset.skybox.colorA ?? s.preset.clearColor ?? [0, 0, 0, 1]
          let b = s.preset.skybox.colorB ?? s.preset.clearColor ?? [0, 0, 0, 1]
          sky.colorA = SIMD4(a[0], a[1], a[2], 1)
          sky.colorB = SIMD4(b[0], b[1], b[2], 1)
          sky.direction = SIMD4(0, 1, 0, level)
          enc.setFragmentBytes(&sky, length: MemoryLayout<EnvSkyUniforms>.stride, index: Int(PLBindMaterial.rawValue))
        }
        enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 36)
      } catch {
        log.error("environment sky pipeline failed: \(error)")
      }
    }

    guard let content = s.content else { return }

    if !full, let shadow = content.shadow {
      do {
        enc.setRenderPipelineState(try pipelines.pipeline(key(.shadow)))
        // Writes depth although it is translucent: the compositor drops pixels without valid depth, even
        // at partial alpha (the same rule behind `fullImmersionDepth`). On the floor, nothing sits below it.
        enc.setDepthStencilState(pipelines.depthState(write: true))
        enc.setCullMode(.none)
        var u = shadow
        u.params.w *= level
        enc.setVertexBytes(&u, length: MemoryLayout<EnvShadowUniforms>.stride, index: Int(PLBindMaterial.rawValue))
        enc.setFragmentBytes(&u, length: MemoryLayout<EnvShadowUniforms>.stride, index: Int(PLBindMaterial.rawValue))
        enc.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
      } catch {
        log.error("environment shadow pipeline failed: \(error)")
      }
    }

    do {
      enc.setRenderPipelineState(try pipelines.pipeline(key(.mesh)))
      enc.setDepthStencilState(pipelines.depthState(write: true))
      enc.setCullMode(cull)
      enc.setVertexBuffer(content.vertexBuffer, offset: 0, index: Int(PLBindVertices.rawValue))
      let sampler = samplers.state(SamplerSettings(anisotropy: 8))
      enc.setFragmentSamplerState(sampler, index: Int(PLSamplerMain.rawValue))
      enc.setFragmentSamplerState(sampler, index: Int(PLSamplerBump.rawValue))
      for d in content.draws where full || d.isProp {
        var m = d.material
        m.params.z = level
        if !full { m.params.y = 0 }   // no fog over passthrough
        enc.setFragmentBytes(&m, length: MemoryLayout<EnvMaterialUniforms>.stride, index: Int(PLBindMaterial.rawValue))
        enc.setFragmentTexture(d.baseTexture, index: Int(PLTexMain.rawValue))
        enc.setFragmentTexture(d.lightTexture, index: Int(PLTexBump.rawValue))
        enc.drawIndexedPrimitives(type: .triangle, indexCount: d.indexCount, indexType: .uint32,
                                  indexBuffer: content.indexBuffer, indexBufferOffset: d.firstIndex * 4)
      }
    } catch {
      log.error("environment mesh pipeline failed: \(error)")
    }

    if full, !content.dust.isEmpty {
      do {
        enc.setRenderPipelineState(try pipelines.pipeline(key(.dust)))
        enc.setDepthStencilState(pipelines.depthState(write: false))
        enc.setCullMode(.none)
        let sampler = samplers.state(SamplerSettings(wrapU: .clamp, wrapV: .clamp, anisotropy: 1))
        enc.setFragmentSamplerState(sampler, index: Int(PLSamplerMain.rawValue))
        for d in content.dust where d.count > 0 {
          var u = d.uniforms
          u.color.w = level
          enc.setVertexBytes(&u, length: MemoryLayout<EnvDustUniforms>.stride, index: Int(PLBindMaterial.rawValue))
          enc.setFragmentBytes(&u, length: MemoryLayout<EnvDustUniforms>.stride, index: Int(PLBindMaterial.rawValue))
          enc.setFragmentTexture(d.texture, index: Int(PLTexMain.rawValue))
          enc.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4, instanceCount: d.count)
        }
      } catch {
        log.error("environment dust pipeline failed: \(error)")
      }
    }
    if full, !content.particles.isEmpty {
      do {
        enc.setRenderPipelineState(try pipelines.pipeline(key(.particle)))
        enc.setDepthStencilState(pipelines.depthState(write: false))
        enc.setCullMode(.none)
        let sampler = samplers.state(SamplerSettings(wrapU: .clamp, wrapV: .clamp, anisotropy: 1))
        enc.setFragmentSamplerState(sampler, index: Int(PLSamplerMain.rawValue))
        for p in content.particles where p.count > 0 {
          var u = p.uniforms
          u.tint.w = level
          enc.setVertexBytes(&u, length: MemoryLayout<EnvParticleUniforms>.stride, index: Int(PLBindMaterial.rawValue))
          enc.setFragmentBytes(&u, length: MemoryLayout<EnvParticleUniforms>.stride, index: Int(PLBindMaterial.rawValue))
          enc.setFragmentTexture(p.texture, index: Int(PLTexMain.rawValue))
          enc.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4, instanceCount: p.count)
        }
      } catch {
        log.error("environment particle pipeline failed: \(error)")
      }
    }
    enc.setCullMode(.none)
  }
}
