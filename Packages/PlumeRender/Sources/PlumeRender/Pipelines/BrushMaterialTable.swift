// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// BrushDescriptor -> MaterialSlot (renderer-spec 2.4 `BrushMaterialTable`): the GPU state of a
// brush (blend preset, fragment flags), its PLMaterialUniforms block and its texture paths.
//
// Parameter resolution order (renderer-spec 3): `material.floats/colors` (the real `.mat`), then
// `export.floatParams/vectorParams/colorParams`, then the shader's declared default.
//
// One slot per descriptor that the ShaderCatalog knows; descriptors with an unknown shader share
// three fallback slots (today's behaviour: vertex colour, placeholder light, descriptor blend).
// The uniform blocks live in one immutable buffer, 256 bytes apart, so a draw binds its material
// with a buffer offset.

import Foundation
import Metal
import BrushKit
import PlumeShaderTypes

/// Index into the material table. Fallback slots come first.
public struct MaterialSlotID: Hashable, Sendable, Comparable {
  public let index: Int
  public init(_ index: Int) { self.index = index }
  public static func < (a: MaterialSlotID, b: MaterialSlotID) -> Bool { a.index < b.index }

  public static let fallbackOpaque = MaterialSlotID(0)
  public static let fallbackPremultiplied = MaterialSlotID(1)
  public static let fallbackAdditive = MaterialSlotID(2)
  static let fallbackCount = 3
}

/// A texture a shader reads beyond `_MainTex`, `_BumpMap` and `_AlphaMask`.
public struct ExtraTexture: Sendable, Equatable {
  public var name: String
  public var path: String?
  public var sampler: SamplerSettings
}

public struct MaterialSlot: @unchecked Sendable {
  public let id: MaterialSlotID
  /// Descriptor name, or "fallback.<blend>".
  public let name: String
  /// Unity shader name of the descriptor (nil for the shared fallback slots).
  public let unityShader: String?
  /// GPU blend and depth state.
  public let blend: BlendPreset
  public let uniforms: PLMaterialUniforms
  /// Descriptor texture paths (relative to the texture root), for the slots the shader reads.
  public let textures: [TextureSlot: String]
  public let samplers: [TextureSlot: SamplerSettings]
  /// The shader's extra textures (`ShaderCatalog.Entry.extraTextures`), bound at PLTexExtra0...2. A name
  /// the descriptor does not carry has no path: the engine binds 1x1 white.
  public let extraTextures: [ExtraTexture]
  /// Draw passes in order (`ShaderCatalog.Entry.passes`; fallback slots draw one generic pass).
  public let passes: [ProgramPass]
  /// True for the three shared fallback slots (also what unknown shaders resolve to).
  public let isFallback: Bool
  /// The shader's fragment is not fully ported: it draws as vertex colour with corrected state.
  public let isPlaceholder: Bool

  public var flags: UInt32 { uniforms.flags }
  public var isLit: Bool { flags & UInt32(PLMatLit.rawValue) != 0 }
  public var isUnlit: Bool { !isLit }
  public var isCutout: Bool { flags & UInt32(PLMatCutout.rawValue) != 0 }
  public var cutoff: Float { uniforms.cutoff }
  public var samplesMainTexture: Bool { flags & UInt32(PLMatTextured.rawValue) != 0 }
  public var mainTexturePath: String? { samplesMainTexture ? textures[.main] : nil }
  /// The fragment runs `bloomColor(vertex colour, emissionGain)`: an HDR emissive boost (Light).
  public var isBloom: Bool { flags & UInt32(PLMatBloom.rawValue) != 0 }
  /// `PLParticleKind` of a genius-particle brush (0 for every other brush).
  public var particleKind: UInt32 {
    (flags & UInt32(PLMatParticleKindMask.rawValue)) >> UInt32(PLMatParticleKindShift.rawValue)
  }
  public var isParticle: Bool { particleKind != 0 }
}

public final class BrushMaterialTable: @unchecked Sendable {
  public let slots: [MaterialSlot]
  /// Bytes between two uniform blocks in `makeUniformBuffer` (PLMaterialUniforms is 304 bytes).
  public static let uniformStride = 512

  private let catalog: BrushCatalog
  private let slotByGuid: [UUID: MaterialSlotID]

  public init(catalog: BrushCatalog) {
    self.catalog = catalog
    var slots = Self.fallbackSlots()
    var map: [UUID: MaterialSlotID] = [:]
    for d in catalog.brushes {
      guard let entry = ShaderCatalog.entry(forShader: d.material.shader) else {
        map[d.guid] = Self.fallbackID(for: BlendPreset(d.blendMode))
        continue
      }
      let id = MaterialSlotID(slots.count)
      slots.append(Self.makeSlot(id: id, descriptor: d, entry: entry))
      map[d.guid] = id
    }
    self.slots = slots
    self.slotByGuid = map
  }

  public subscript(id: MaterialSlotID) -> MaterialSlot { slots[id.index] }

  /// Slot for a brush GUID, following the supersede chain like a sketch load does. Unknown GUIDs
  /// (not in the catalog) resolve to nil; callers use `resolve(brush:fallback:)`.
  public func slotID(for guid: UUID) -> MaterialSlotID? {
    slotByGuid[catalog.resolveForLoad(guid)] ?? slotByGuid[guid]
  }

  public func slot(for guid: UUID) -> MaterialSlot? {
    slotID(for: guid).map { slots[$0.index] }
  }

  /// The slot a stroke draws with: its brush's material, else the fallback for `fallback`.
  public func resolve(brush: UUID?, fallback: BlendPreset) -> MaterialSlotID {
    if let b = brush, let id = slotID(for: b) { return id }
    return Self.fallbackID(for: fallback)
  }

  public static func fallbackID(for blend: BlendPreset) -> MaterialSlotID {
    switch blend {
    case .opaque, .cutout: return .fallbackOpaque
    case .premultipliedAlpha, .alphaBlend, .oneSrcAlpha, .multiply: return .fallbackPremultiplied
    case .additive, .additiveSrcAlpha: return .fallbackAdditive
    }
  }

  /// Texture descriptor paths that drawing `ids` will sample (for prefetching).
  public func texturePaths(for ids: some Sequence<MaterialSlotID>) -> [String] {
    ids.flatMap { id -> [String] in
      let s = slots[id.index]
      return [s.mainTexturePath, s.textures[.bump], s.textures[.mask]].compactMap { $0 } + s.extraTextures.compactMap(\.path)
    }
  }

  /// One immutable buffer with every slot's PLMaterialUniforms at `index * uniformStride`.
  public func makeUniformBuffer(device: MTLDevice) -> MTLBuffer {
    let b = device.makeBuffer(length: max(slots.count, 1) * Self.uniformStride, options: .storageModeShared)!
    b.label = "Plume.MaterialTable"
    for s in slots {
      (b.contents() + s.id.index * Self.uniformStride).storeBytes(of: s.uniforms, as: PLMaterialUniforms.self)
    }
    return b
  }

  // MARK: Construction

  private static func fallbackSlots() -> [MaterialSlot] {
    func make(_ i: MaterialSlotID, _ name: String, _ blend: BlendPreset, flags: PLMaterialFlags...) -> MaterialSlot {
      var u = defaultUniforms()
      u.flags = flags.reduce(0) { $0 | UInt32($1.rawValue) }
      return MaterialSlot(id: i, name: name, unityShader: nil, blend: blend, uniforms: u, textures: [:],
                          samplers: [:], extraTextures: [], passes: [ProgramPass()], isFallback: true, isPlaceholder: true)
    }
    return [
      make(.fallbackOpaque, "fallback.opaque", .opaque, flags: PLMatLit, PLMatOpaqueAlpha),
      make(.fallbackPremultiplied, "fallback.premultiplied", .premultipliedAlpha, flags: PLMatLit, PLMatPremultRGB),
      make(.fallbackAdditive, "fallback.additive", .additive),
    ]
  }

  /// Shader `Properties` defaults for values a material does not set.
  private static func defaultUniforms() -> PLMaterialUniforms {
    var u = PLMaterialUniforms()
    u.color = SIMD4(1, 1, 1, 1)
    u.specColor = SIMD4(0.5, 0.5, 0.5, 0)
    u.tintColor = SIMD4(1, 1, 1, 1)
    u.shininess = 0.078125
    u.cutoff = 0.5
    u.emissionGain = 0.5
    u.spreadRate = 1.539
    return u
  }

  static func makeSlot(id: MaterialSlotID, descriptor d: BrushDescriptor, entry: ShaderCatalog.Entry) -> MaterialSlot {
    let m = d.material
    let export = d.export
    func float(_ key: String) -> Float? {
      m.floats[key]?.float ?? export?.floatParams?[key]
    }
    func color(_ key: String) -> SIMD4<Float>? {
      guard let c = m.colors[key] ?? export?.colorParams?[key] ?? export?.vectorParams?[key], c.count >= 3 else { return nil }
      return SIMD4(c[0], c[1], c[2], c.count > 3 ? c[3] : 1)
    }

    var u = defaultUniforms()
    // Shaders that never read `_Color` (Unlit, CelVinyl, the additive family) are not tinted even
    // if the material carries a colour: the PLMatTint flag decides, the value is always recorded.
    if let v = color("Color") { u.color = v }
    if let v = color("SpecColor") { u.specColor = v }
    if let v = color("TintColor") { u.tintColor = v }
    if let v = color("ScrollDistance") { u.scrollDistance = v }
    if let v = color("WaveformIntensity") { u.waveformIntensity = v }
    if let v = float("Shininess") { u.shininess = v }
    if let v = float("Cutoff") { u.cutoff = v }
    if let v = float("EmissionGain") { u.emissionGain = v }
    if let v = float("Scroll1") { u.scroll1 = v }
    if let v = float("Scroll2") { u.scroll2 = v }
    if let v = float("EmissionScroll1") { u.emissionScroll1 = v }
    if let v = float("EmissionScroll2") { u.emissionScroll2 = v }
    if let v = float("DisplacementIntensity") { u.displacementIntensity = v }
    if let v = float("ScrollRate") { u.scrollRate = v }
    if let v = float("ScrollJitterIntensity") { u.scrollJitterIntensity = v }
    if let v = float("ScrollJitterFrequency") { u.scrollJitterFrequency = v }
    if let v = float("SpreadRate") { u.spreadRate = v }
    if let v = float("SparkleRate") { u.sparkleRate = v }
    if let v = float("Speed") { u.speed = v }
    if let v = float("WaveformFreq") { u.waveformFreq = v }
    if let v = float("BaseGain") { u.baseGain = v }
    if let v = float("OutlineMax") { u.outlineMax = v }
    u.mipScale = 0   // upstream's `_MipScale` is never declared or set, so it is 0 (01a 4.4)

    // Per-shader parameters (matF / matC in the shader), in the order the catalog entry declares them.
    precondition(entry.floatParams.count <= 16 && entry.colorParams.count <= 4, "\(m.shader ?? "?"): too many shader parameters")
    withUnsafeMutableBytes(of: &u.fparams) { raw in
      let f = raw.bindMemory(to: Float.self)
      for (i, p) in entry.floatParams.enumerated() { f[i] = float(p.name) ?? p.value }
    }
    withUnsafeMutableBytes(of: &u.cparams) { raw in
      let c = raw.bindMemory(to: SIMD4<Float>.self)
      for (i, p) in entry.colorParams.enumerated() { c[i] = color(p.name) ?? p.value }
    }

    var textures: [TextureSlot: String] = [:]
    var samplers: [TextureSlot: SamplerSettings] = [:]
    for slot in TextureSlot.allCases {
      guard let path = m.textures[slot.rawValue] else { continue }
      textures[slot] = path
      samplers[slot] = TextureImportTable.settings(forPath: path).sampler
    }

    precondition(entry.extraTextures.count <= 3, "\(m.shader ?? "?"): at most three extra textures")
    let extras = entry.extraTextures.map { name -> ExtraTexture in
      let path = m.textures[name]
      return ExtraTexture(name: name, path: path, sampler: path.map { TextureImportTable.settings(forPath: $0).sampler } ?? .default)
    }

    var flags = entry.flags
    if entry.samplesMain, textures[.main] != nil { flags |= UInt32(PLMatTextured.rawValue) }
    u.flags = flags

    return MaterialSlot(id: id, name: d.name, unityShader: m.shader, blend: entry.blend, uniforms: u,
                        textures: textures, samplers: samplers, extraTextures: extras, passes: entry.passes,
                        isFallback: false, isPlaceholder: entry.placeholder)
  }
}
