// Copyright 2026 100visionapps. Portions derived from Tilt Brush, Copyright 2020 Google LLC.
// Licensed under the Apache License, Version 2.0. See LICENSE and NOTICE.
//
// Brush catalog (port of Assets/Scripts/BrushCatalog.cs) plus the load/save GUID
// resolution from SaveLoadScript.GetForceSupersededBy / SketchSnapshot.GetForcePrecededBy.

import Foundation

public final class BrushCatalog: Sendable {
  public let brushes: [BrushDescriptor]
  /// The brush picker list: the brushes in `Manifest.asset` `Brushes` in GUI order, compat brushes excluded
  /// (BrushCatalog.cs:107-157). 48 brushes for the bundled catalog.
  public let pickerBrushes: [BrushDescriptor]
  /// The experimental-mode picker list (`App.GetMergedManifest`: `manifest.AppendFrom(m_ManifestExperimental)`,
  /// i.e. `Brushes.Except(rhs).Union(rhs)`): `pickerBrushes` without the brushes the experimental manifest also
  /// lists, then the experimental manifest in `experimentalGuiOrder` order. 99 brushes for the bundled catalog
  /// (48 standard, then Manifest_Experimental's 51, 12 of which are older hidden brushes).
  public let experimentalPickerBrushes: [BrushDescriptor]
  /// Plume's own brushes (`folder == "Plume"`, from plume_brushes.json), in file order. Tilt Brush has no GUI order
  /// for them, so they are not in `pickerBrushes`; `appBrushes(experimental:)` appends them.
  public let plumeBrushes: [BrushDescriptor]
  private let byGuid: [UUID: Int]
  /// Reverse of `supersedes`: older brush GUID -> newer brush GUID.
  private let supersededBy: [UUID: UUID]

  public init(brushes input: [BrushDescriptor]) {
    var list = input
    var map: [UUID: Int] = [:]
    for (i, b) in list.enumerated() { map[b.guid] = i }
    var rev: [UUID: UUID] = [:]
    for b in list { if let older = b.supersedes { rev[older] = b.guid } }
    // Hidden: superseded compat versions and anything not shipping or not a stroke brush.
    for i in list.indices {
      let b = list[i]
      let isStroke: Bool
      if case .unsupported = b.geometryConfig { isStroke = false } else { isStroke = true }
      list[i].isUserVisible = b.shipping && rev[b.guid] == nil && isStroke && !b.experimental
    }
    brushes = list
    let standard = list.filter { $0.guiOrder != nil && !$0.hiddenInGui }
      .sorted { ($0.guiOrder ?? 0) < ($1.guiOrder ?? 0) }
    pickerBrushes = standard
    let appended = list.filter { $0.experimentalGuiOrder != nil }
      .sorted { ($0.experimentalGuiOrder ?? 0) < ($1.experimentalGuiOrder ?? 0) }
    let appendedGuids = Set(appended.map(\.guid))
    experimentalPickerBrushes = standard.filter { !appendedGuids.contains($0.guid) } + appended
    plumeBrushes = list.filter { $0.folder == Self.plumeFolder && $0.isUserVisible }
    byGuid = map
    supersededBy = rev
  }

  /// The picker list for the "Experimental brushes" setting: `pickerBrushes` (48) when off, `experimentalPickerBrushes`
  /// when on.
  public func pickerBrushes(experimental: Bool) -> [BrushDescriptor] {
    experimental ? experimentalPickerBrushes : pickerBrushes
  }

  /// The app's whole brush list: the Tilt Brush picker list for the setting, then Plume's own brushes.
  public func appBrushes(experimental: Bool) -> [BrushDescriptor] {
    pickerBrushes(experimental: experimental) + plumeBrushes
  }

  /// The descriptors imported from Tilt Brush (everything but Plume's own).
  public var tiltBrushes: [BrushDescriptor] { brushes.filter { $0.folder != Self.plumeFolder } }

  /// `BrushDescriptor.folder` of Plume's own brushes.
  public static let plumeFolder = "Plume"

  /// Loads Resources/brushes.json (imported from Tilt Brush) and Resources/plume_brushes.json (Plume's own,
  /// hand-written) from this package's bundle.
  public static func bundled() throws -> BrushCatalog {
    guard let url = Bundle.module.url(forResource: "brushes", withExtension: "json") else {
      throw CocoaError(.fileNoSuchFile)
    }
    var list = try descriptors(from: url)
    if let own = Bundle.module.url(forResource: "plume_brushes", withExtension: "json") {
      list += try descriptors(from: own)
    }
    list += KitCatalog.synthesized(existing: list)
    list += CraftCatalog.synthesized(existing: list)
    return BrushCatalog(brushes: list)
  }

  public static func load(from url: URL) throws -> BrushCatalog {
    BrushCatalog(brushes: try descriptors(from: url))
  }

  static func descriptors(from url: URL) throws -> [BrushDescriptor] {
    struct File: Decodable { var brushes: [BrushDescriptor] }
    return try JSONDecoder().decode(File.self, from: Data(contentsOf: url)).brushes
  }

  public func descriptor(for guid: UUID) -> BrushDescriptor? {
    byGuid[guid].map { brushes[$0] }
  }

  public func descriptor(named name: String) -> BrushDescriptor? {
    brushes.first { $0.name == name }
  }

  /// Shipped, non-superseded stroke brushes in catalog (path) order. Includes compat-only brushes: the picker
  /// is `pickerBrushes`.
  public var userVisible: [BrushDescriptor] { brushes.filter(\.isUserVisible) }

  /// The default brush (`m_DefaultBrush`, Light), nil if the catalog does not contain it.
  public var defaultBrush: BrushDescriptor? { descriptor(for: BrushDefaults.brushGuid) }

  /// Load-time upgrade: follow "superseded by" while the newer brush looks identical.
  public func resolveForLoad(_ guid: UUID) -> UUID {
    var current = guid
    var guardCount = 0
    while let newer = supersededBy[current], let d = descriptor(for: newer), d.looksIdentical, guardCount < 32 {
      current = newer
      guardCount += 1
    }
    return current
  }

  /// Save-time downgrade to the maximally backwards-compatible brush.
  public func resolveForSave(_ guid: UUID) -> UUID {
    var current = guid
    var guardCount = 0
    while let d = descriptor(for: current), let older = d.supersedes, d.looksIdentical, guardCount < 32 {
      current = older
      guardCount += 1
    }
    return current
  }
}

// MARK: - Environments

/// Environment preset (port of Assets/Scripts/Environment.cs data), from environments.json.
public struct EnvironmentPreset: Codable, Sendable, Identifiable, Equatable {
  public struct Fog: Codable, Sendable, Equatable {
    public var enabled: Bool
    public var color: [Float]?
    /// Exponential density in Tilt Brush units (divide by scene scale at render time).
    public var density: Float?
  }

  public struct Skybox: Codable, Sendable, Equatable {
    public var exposure: Float?
    public var tint: [Float]?
    public var cubemap: String?
    /// Gradient sky colors (LinearGradient.shader).
    public var colorA: [Float]?
    public var colorB: [Float]?
  }

  public struct Reflection: Codable, Sendable, Equatable {
    public var intensity: Float?
    public var cubemap: String?
  }

  public struct Light: Codable, Sendable, Equatable {
    public var color: [Float]?
    public var intensity: Float?
    /// Scene-space rotation (Unity xyzw). The light points along rotation * +Z.
    public var rotation: [Float]?
    /// UnityEngine.LightType (1 = Directional).
    public var type: Int?
    public var shadows: Bool

    /// HDR color = color * intensity, alpha 1 (Environment.Light.Color).
    public var hdrColor: SIMD4<Float> {
      let c = color ?? [1, 1, 1, 1]
      let k = intensity ?? 1
      return SIMD4(c[0] * k, c[1] * k, c[2] * k, 1)
    }
  }

  public var name: String
  public var guid: UUID
  public var description: String?
  public var fog: Fog
  public var clearColor: [Float]?
  public var ambientColor: [Float]?
  public var skybox: Skybox
  public var environmentPrefab: String?
  public var reflection: Reflection
  public var lights: [Light]
  public var teleportBoundsHalfWidth: Float?

  public var id: UUID { guid }
}

public enum EnvironmentCatalog {
  public static func bundled() throws -> [EnvironmentPreset] {
    struct File: Decodable { var environments: [EnvironmentPreset] }
    guard let url = Bundle.module.url(forResource: "environments", withExtension: "json") else {
      throw CocoaError(.fileNoSuchFile)
    }
    return try JSONDecoder().decode(File.self, from: Data(contentsOf: url)).environments
  }

  /// Tilt Brush "Standard" environment GUID (the default for new sketches).
  public static let standardGuid = UUID(uuidString: "ab080599-e465-4a6d-8587-43bf495af68b")!
}
