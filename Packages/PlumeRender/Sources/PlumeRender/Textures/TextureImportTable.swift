// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// Per-texture sampler needs (wrap, filter, anisotropy, mips), a small table next to the material
// table (BRR-30). The values come from the texture inventory of
// docs/gap-analysis/01a-brush-materials-sprites.md section 1.6 (upstream `.png.meta` import
// settings summarised by brush name), not from the `.meta` files themselves: importing those
// belongs to the content importer (Tools/import_upstream.py), which will replace this table.
//
// Why it matters: the 17 clamp textures include the stretched-UV strokes (TaperedMarker,
// CelVinyl, SoftHighlighter, TaperedFlat, Taffy), where repeat wrapping would bleed the opposite
// edge of the sprite into the stroke border; the 10 repeat textures are tiling strips.
//
// Normal maps (BRR-09): Tilt Brush's `_BumpMap` files are not what the Standard shaders read. Unity imported them with
// `textureType: NormalMap`; 33 of the 36 shipped files are grey HEIGHT maps with `convertToNormalMap: 1`
// (a per-texture `heightScale` and a Sobel or "standard" filter), so Unity turned them into tangent-space normals
// at import. Plume does the same at load (`NormalMapImport.heightMap`, converted in TextureLibrary) for every brush
// whose shader reads a tangent-space normal map (StandardDoubleSided / StandardSingleSided). Guts, Muscle and
// SquarePaper are authored RGB normal maps (`convertToNormalMap: 0`) and are sampled as they are.
// A `_BumpMap` that has no entry stays exactly as authored (a raw grey height map) for the shaders whose ports derive
// the normal themselves (Hypercolor's `surfHeightNormal`); see `normalMaps` for the Unity import values of those.

import Foundation

public struct SamplerSettings: Hashable, Sendable {
  public enum Wrap: Sendable { case `repeat`, clamp, mirror }
  public var wrapU: Wrap = .repeat
  public var wrapV: Wrap = .repeat
  /// Trilinear (linear mip blend); false = bilinear with the nearest mip.
  public var trilinear = true
  /// 1 ... 16.
  public var anisotropy = 4

  public init(wrapU: Wrap = .repeat, wrapV: Wrap = .repeat, trilinear: Bool = true, anisotropy: Int = 4) {
    self.wrapU = wrapU
    self.wrapV = wrapV
    self.trilinear = trilinear
    self.anisotropy = anisotropy
  }

  /// Repeat, trilinear, anisotropy 4: the renderer-spec default for textures without data.
  public static let `default` = SamplerSettings()
  public static let clamp = SamplerSettings(wrapU: .clamp, wrapV: .clamp)
}

/// Texture slot of a brush material (keys of `BrushMaterial.textures`).
public enum TextureSlot: String, Sendable, CaseIterable {
  case main = "MainTex"
  case bump = "BumpMap"
  case mask = "AlphaMask"
}

/// What a `_BumpMap` file holds and how it becomes the tangent-space normal map the shaders read.
public enum NormalMapImport: Hashable, Sendable {
  /// An authored tangent-space normal map (rg = xy, Unity `convertToNormalMap: 0`): sampled as it is.
  case normalMap
  /// A grey height map Unity converted at import (`convertToNormalMap: 1`). `heightScale` is the importer's "Bumpiness"
  /// (0.011 ... 0.1 here), `sobel` its filter (`normalMapFilter: 1` = Sobel, 0 = the plain 3-tap difference).
  case heightMap(heightScale: Float, sobel: Bool)
}

/// Import settings of one texture: its sampler, whether it has a mip chain and, for a `_BumpMap`, how to read it.
public struct TextureImportSettings: Hashable, Sendable {
  public var sampler: SamplerSettings
  public var mipmaps: Bool
  /// nil for every texture that is not a `_BumpMap`.
  public var normalMap: NormalMapImport?
  public init(sampler: SamplerSettings = .default, mipmaps: Bool = true, normalMap: NormalMapImport? = nil) {
    self.sampler = sampler
    self.mipmaps = mipmaps
    self.normalMap = normalMap
  }
}

public enum TextureImportTable {
  /// Textures whose wrap mode is Clamp (`wrapU = wrapV = 1`), as "<Brush>/<Slot>" (01a 1.6).
  static let clamp: Set<String> = [
    "Bubbles/MainTex", "CelVinyl/MainTex", "Comet/AlphaMask", "Dots/MainTex", "Stars/MainTex",
    "HyperGrid/MainTex", "Hypercolor/MainTex", "OilPaint/MainTex", "Felt/MainTex",
    "SoftHighlighter/MainTex", "Splatter/MainTex", "Taffy/MainTex", "TaperedFlat/MainTex",
    "TaperedMarker/MainTex", "TaperedHighlighter/MainTex", "DanceFloor/MainTex",
    "WaveformParticles/MainTex",
  ]

  /// Textures that are explicitly Repeat (`wrapU = wrapV = 0`). Everything not listed in either
  /// set is Unity's default (-1), which is Repeat too; the set documents the inventory.
  static let explicitRepeat: Set<String> = [
    "DuctTape/MainTex", "DuctTape/BumpMap", "Paper/MainTex", "Paper/BumpMap", "Felt/BumpMap",
    "OilPaint/BumpMap", "Comet/MainTex", "WigglyGraphite/MainTex", "Waveform/MainTex",
    "WaveformTube/MainTex",
  ]

  /// Anisotropy where the inventory states a level; other textures use the default of 4.
  static let anisotropy: [String: Int] = [
    "Fire/MainTex": 3, "Streamers/MainTex": 5, "TaperedFlat/MainTex": 4, "TaperedMarker/MainTex": 4,
    "WigglyGraphite/MainTex": 4,
  ]

  /// No mip chain upstream (LightWire, Plasma, the Waveform family and NeonPulse). A mip-less
  /// texture is also sampled without mip blending.
  static let noMipmaps: Set<String> = [
    "LightWire/MainTex", "Plasma/MainTex", "Waveform/MainTex", "WaveformFFT/MainTex",
    "WaveformTube/MainTex", "WaveformParticles/MainTex", "NeonPulse/MainTex",
  ]

  /// How each `<Brush>/BumpMap` was imported by Unity (`.png.meta` / `.jpg.meta` of the upstream file the shipped PNG is a copy of,
  /// matched by file hash): `heightScale`, `normalMapFilter` (1 = Sobel) and `convertToNormalMap`.
  static let normalMaps: [String: NormalMapImport] = {
    func h(_ scale: Float, sobel: Bool = true) -> NormalMapImport { .heightMap(heightScale: scale, sobel: sobel) }
    return [
      // Standard-shader brushes (Resources/Brushes/Basic).
      "DuctTape/BumpMap": h(0.011), "DuctTapeGeometry/BumpMap": h(0.011), "ThickGeometry/BumpMap": h(0.011),
      "OilPaint/BumpMap": h(0.018), "Oil Paint (Geometry)/BumpMap": h(0.018),
      "Felt/BumpMap": h(0.018),
      "Icing/BumpMap": h(0.02),
      "Ink/BumpMap": h(0.089), "InkGeometry/BumpMap": h(0.089),
      "Paper/BumpMap": h(0.05), "PaperGeo/BumpMap": h(0.05),
      "ThickPaint/BumpMap": h(0.1),
      "WetPaint/BumpMap": h(0.03, sobel: false), "WetPaintGeo/BumpMap": h(0.03, sobel: false),
      "Leaves/BumpMap": h(0.046, sobel: false), "Leaves2/BumpMap": h(0.046, sobel: false),
      // Experimental Standard-shader brushes (Resources/X/Brushes).
      "Charcoal/BumpMap": h(0.02, sobel: false),
      "DryBrush/BumpMap": h(0.015),
      "Gouache/BumpMap": h(0.03),
      "Watercolor Paper/BumpMap": h(0.02), "WatercolorPaperGeo/BumpMap": h(0.02),
      // Authored RGB normal maps (`convertToNormalMap: 0`).
      "Guts/BumpMap": .normalMap, "Muscle/BumpMap": .normalMap, "SquarePaper/BumpMap": .normalMap,
    ]
  }()

  /// Unity import values of the height maps that are NOT converted here because their shader ports read the raw height
  /// (Hypercolor derives its normal in the fragment; Lacewing and MarbledRainbow are experimental): `heightScale` /
  /// Sobel. Adding a key to `normalMaps` with these values switches that brush to the converted normal map.
  static let unconvertedHeightMaps: [String: NormalMapImport] = [
    "Hypercolor/BumpMap": .heightMap(heightScale: 0.066, sobel: true),
    "Lacewing/BumpMap": .heightMap(heightScale: 0.015, sobel: true),
    "Marbled Rainbow/BumpMap": .heightMap(heightScale: 0.015, sobel: true),
  ]

  /// "<Brush>/<Slot>" from a descriptor texture path such as
  /// "Marker-429ed64a-4e97-4466-84d3-145a861ef684/MainTex.png" (nil when it does not parse).
  public static func key(forPath path: String) -> String? {
    let parts = path.split(separator: "/")
    guard parts.count >= 2 else { return nil }
    let folder = String(parts[parts.count - 2])
    let stem = String((parts.last ?? "").split(separator: ".").first ?? "")
    // Folder = "<Name>-<guid>"; names may contain dashes only before the guid, never inside it.
    let name = folder.count > 37 && folder[folder.index(folder.endIndex, offsetBy: -37)] == "-"
      ? String(folder.dropLast(37)) : folder
    return stem.isEmpty ? nil : "\(name)/\(stem)"
  }

  public static func settings(forPath path: String) -> TextureImportSettings {
    guard let key = key(forPath: path) else { return TextureImportSettings() }
    var s = SamplerSettings.default
    if clamp.contains(key) { s.wrapU = .clamp; s.wrapV = .clamp }
    if let a = anisotropy[key] { s.anisotropy = a }
    let mips = !noMipmaps.contains(key)
    if !mips { s.trilinear = false }
    let normal = normalMaps[key]
    return TextureImportSettings(sampler: s, mipmaps: mips, normalMap: normal)
  }
}
