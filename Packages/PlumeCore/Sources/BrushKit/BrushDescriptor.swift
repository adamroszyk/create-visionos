// Copyright 2026 100visionapps. Portions derived from Tilt Brush, Copyright 2020 Google LLC.
// Licensed under the Apache License, Version 2.0. See LICENSE and NOTICE.
//
// Brush descriptors (port of Assets/Scripts/Brushes/BrushDescriptor.cs), loaded from
// Resources/brushes.json, which Tools/import_upstream.py generates from the Tilt Brush
// checkout (descriptor .asset + brush prefab + material + exportManifest.json).

import Foundation
import PlumeMath

/// How a brush blends (BrushDescriptor.m_BlendMode / IExportableMaterial.ExportableMaterialBlendMode).
public enum BrushBlendMode: String, Codable, Sendable {
  case opaque, alphaMask, additive, alphaBlend
}

/// A serialized prefab parameter: a number or a string for the stroke brushes, and also a list or a mapping for the
/// experimental ParentBrush classes (CandyCane, HolidayTree, PlaitBrush, SnowflakeBrush: brush references, colours,
/// vectors; see `Tools/import_upstream.py`).
public enum ParamValue: Codable, Sendable, Equatable {
  case number(Double)
  case string(String)
  case list([ParamValue])
  case object([String: ParamValue])

  public init(from decoder: Decoder) throws {
    let c = try decoder.singleValueContainer()
    if let d = try? c.decode(Double.self) { self = .number(d) }
    else if let s = try? c.decode(String.self) { self = .string(s) }
    else if let l = try? c.decode([ParamValue].self) { self = .list(l) }
    else { self = .object(try c.decode([String: ParamValue].self)) }
  }

  public func encode(to encoder: Encoder) throws {
    var c = encoder.singleValueContainer()
    switch self {
    case .number(let d): try c.encode(d)
    case .string(let s): try c.encode(s)
    case .list(let l): try c.encode(l)
    case .object(let o): try c.encode(o)
    }
  }

  public var double: Double? { if case .number(let d) = self { return d }; return nil }
  public var stringValue: String? { if case .string(let s) = self { return s }; return nil }
  public var list: [ParamValue]? { if case .list(let l) = self { return l }; return nil }
  public var object: [String: ParamValue]? { if case .object(let o) = self { return o }; return nil }
  public var float: Float? { double.map(Float.init) }
  public var int: Int? { double.map { Int($0) } }
  public var bool: Bool? { double.map { $0 != 0 } }
}

/// Typed geometry configuration derived from the prefab's brush class and serialized params.
public enum GeometryConfig: Sendable, Equatable {
  public enum UVStyle: Int, Sendable, Codable { case distance = 0, stretch = 1 }

  public enum QuadStripUV: Sendable, Equatable {
    case stretch(storeWidthInTexcoord0Z: Bool)
    case distance
    case unitized
  }

  /// TubeBrush.ShapeModifier (Assets/Scripts/Brushes/TubeBrush.cs).
  public enum TubeShapeModifier: Int, Sendable, Codable {
    case none = 0, doubleSidedTaper = 1, sin = 2, comet = 3, taper = 4, petal = 5
  }

  public struct Tube: Sendable, Equatable {
    public var capAspect: Float = 0.8
    public var pointsInClosedCircle: Int = 8
    public var endCaps = true
    public var hardEdges = false
    public var uvStyle: UVStyle = .distance
    public var shapeModifier: TubeShapeModifier = .none
    public var taperScalar: Float = 1
    public var petalDisplacementAmt: Float = 0.5
    public var petalDisplacementExp: Float = 3
    public var breakAngleMultiplier: Float = 2
    public init() {}
  }

  public struct Hull: Sendable, Equatable {
    public var faceted = true
    public var trackInterior = true
    /// HullBrush.KnotConversion raw value.
    public var knotConversion = 2
    public var simplificationPS: Float = 0.001
    public var simplifyMode = 0
    public init() {}
  }

  public struct ConcaveHull: Sendable, Equatable {
    public var knotsInHull = 5
    public var faceted = true
    public var knotConversion = 1
    public init() {}
  }

  /// ThickGeometryBrush.cs serialized fields.
  public struct ThickGeometry: Sendable, Equatable {
    /// Amount of texture to chop off the left and right edges.
    public var textureEdgeChop: Float = 0.1
    public var uvStyle: UVStyle = .distance
    public init() {}
  }

  /// PlaitBrush.cs serialized fields: N strands of one base brush that follow the same periodic path.
  /// Brush references are brush GUIDs (the importer resolves the descriptor asset to its `m_Guid`).
  public struct Plait: Sendable, Equatable {
    public var baseBrush: UUID?
    /// A float in the original ([Range(3, 9)]); the strand loop and the parity test use it as is.
    public var numStrands: Float = 3
    public var recursionLimit = 0
    /// Unity `Color32` (r, g, b, a).
    public var colors: [SIMD4<UInt8>] = [SIMD4(255, 30, 30, 255), SIMD4(230, 200, 200, 255), SIMD4(20, 180, 20, 255)]
    public var childScaleFineTune: Float = 1
    public var cyclesPerMeterAtUnitSize: Float = 3
    public var rotationsPerCycle: Float = 0
    public init() {}
  }

  /// SnowflakeBrush.cs serialized fields: 6-fold symmetry from a mirror and `numRotations` rotations.
  public struct Snowflake: Sendable, Equatable {
    public var baseBrush: UUID?
    public var saturationDelta: Float = 0.1
    public var hueDeltaPct: Float = 0.2
    public var numRotations = 6
    public init() {}
  }

  /// CandyCane.cs serialized fields: `numGrossParents` twisting parents, each with one fine strand per cane colour.
  public struct CandyCane: Sendable, Equatable {
    public var numGrossParents = 5
    /// Unity `Color32`; the number of entries is the number of fine strands.
    public var caneColors: [SIMD4<UInt8>] = [SIMD4(255, 30, 30, 255), SIMD4(230, 200, 200, 255), SIMD4(20, 180, 20, 255)]
    public var caneBrushes: [UUID] = []
    public var grossRotationsPerRadian: Float = 0.1
    public var fineRotationsPerRadian: Float = -0.01
    public var caneGrossRadiusPct: Float = 0.425
    public var caneFineRadiusPct: Float = 0.075
    public var strandSizePercent: Float = 0.5
    public init() {}
  }

  /// HolidayTree.cs serialized fields: trunk, branches (recursion), fronds and decorations.
  public struct HolidayTree: Sendable, Equatable {
    public var trunkBrush: UUID?
    /// Unity `Color` (r, g, b, a floats).
    public var trunkColor = SIMD4<Float>(0, 0, 0, 0)
    public var branchBrush: UUID?
    public var branchColor = SIMD4<Float>(0, 0, 0, 0)
    public var branchRelativeSize: Float = 0
    public var branchFrequency: Float = 0
    public var branchScale: Float = 0
    public var frondBrush: UUID?
    public var frondColor = SIMD4<Float>(0, 0, 0, 0)
    public var frondRelativeSize: Float = 0
    public var frondFrequency: Float = 0
    public var frondScale: Float = 0
    public var decoBrush: UUID?
    public var decoTwist: Float = 1800
    public var decoOffset = SIMD3<Float>(0.1, 0, 0)
    public init() {}
  }

  case quadStrip(QuadStripUV)
  case flat(uvStyle: UVStyle, offsetInTexcoord1: Bool)
  case tube(Tube)
  case spray
  case lifetimeSpray
  case geniusParticles
  case hull(Hull)
  case concaveHull(ConcaveHull)
  /// SquareBrush (SquarePaper): square-section tube with hard edges.
  case square
  /// SliceBrush (Slice): a stack of cross-section quads.
  case slice
  case thickGeometry(ThickGeometry)
  /// Square3DPrintBrush ("3D Printing Brush"); `debugShowSurfaceOrientation` is the prefab's debug flag.
  case square3DPrint(debugShowSurfaceOrientation: Bool)
  /// ParentBrush family: no geometry of their own, they drive child brushes (other descriptors, or themselves).
  case plait(Plait)
  case snowflake(Snowflake)
  case candyCane(CandyCane)
  case holidayTree(HolidayTree)
  /// Plume's own procedural structures (`PlumeCastle`): the stroke is a path or a height and a whole piece
  /// (wall, tower, bridge...) is built from it. Not a Tilt Brush class; see `CastlePiece`.
  case castle(CastlePiece)
  /// Plume's procedural stroke brushes (ivy, rope, chain, pearls...), built along the stroke. See `CraftKind`.
  case craft(CraftKind)
  /// Not a stroke brush (Blocks/Pbr/Environment import materials) or a dropped class.
  case unsupported(className: String)

  /// True for the ParentBrush family (PlaitBrush, SnowflakeBrush, CandyCane, HolidayTree).
  public var isParentBrush: Bool {
    switch self {
    case .plait, .snowflake, .candyCane, .holidayTree: return true
    default: return false
    }
  }

  // MARK: Serialized-parameter decoding (Tools/import_upstream.py writes Unity YAML values as JSON)

  /// A brush reference: the descriptor's brush GUID string.
  static func guid(_ v: ParamValue?) -> UUID? { v?.stringValue.flatMap { UUID(uuidString: $0) } }

  /// Unity `Color32` serialized as `{serializedVersion, rgba}` with rgba = r | g << 8 | b << 16 | a << 24.
  static func color32(_ v: ParamValue?) -> SIMD4<UInt8>? {
    guard let d = v?.object?["rgba"]?.double, let rgba = UInt32(exactly: d) else { return nil }
    return SIMD4(UInt8(rgba & 0xff), UInt8((rgba >> 8) & 0xff), UInt8((rgba >> 16) & 0xff), UInt8(rgba >> 24))
  }

  /// Unity `Color` serialized as `{r, g, b, a}`.
  static func color(_ v: ParamValue?) -> SIMD4<Float>? {
    guard let o = v?.object else { return nil }
    return SIMD4(o["r"]?.float ?? 0, o["g"]?.float ?? 0, o["b"]?.float ?? 0, o["a"]?.float ?? 0)
  }

  /// Unity `Vector3` serialized as `{x, y, z}`.
  static func vector3(_ v: ParamValue?) -> SIMD3<Float>? {
    guard let o = v?.object else { return nil }
    return SIMD3(o["x"]?.float ?? 0, o["y"]?.float ?? 0, o["z"]?.float ?? 0)
  }

  /// Builds the config from the importer's `{class, params}` record.
  public init(className: String?, params: [String: ParamValue]) {
    func f(_ k: String, _ d: Float) -> Float { params[k]?.float ?? d }
    func i(_ k: String, _ d: Int) -> Int { params[k]?.int ?? d }
    func b(_ k: String, _ d: Bool) -> Bool { params[k]?.bool ?? d }
    switch className ?? "" {
    case "QuadStripBrushStretchUV":
      self = .quadStrip(.stretch(storeWidthInTexcoord0Z: b("m_StoreWidthInTexcoord0Z", false)))
    case "QuadStripBrushDistanceUV": self = .quadStrip(.distance)
    case "QuadStripUnitizedUVBrush": self = .quadStrip(.unitized)
    case "FlatGeometryBrush":
      self = .flat(uvStyle: UVStyle(rawValue: i("m_uvStyle", 0)) ?? .distance,
                   offsetInTexcoord1: b("m_bOffsetInTexcoord1", false))
    case "TubeBrush":
      var t = Tube()
      t.capAspect = f("m_CapAspect", t.capAspect)
      t.pointsInClosedCircle = i("m_PointsInClosedCircle", t.pointsInClosedCircle)
      t.endCaps = b("m_EndCaps", t.endCaps)
      t.hardEdges = b("m_HardEdges", t.hardEdges)
      t.uvStyle = UVStyle(rawValue: i("m_uvStyle", 0)) ?? .distance
      t.shapeModifier = TubeShapeModifier(rawValue: i("m_ShapeModifier", 0)) ?? .none
      t.taperScalar = f("m_TaperScalar", t.taperScalar)
      t.petalDisplacementAmt = f("m_PetalDisplacementAmt", t.petalDisplacementAmt)
      t.petalDisplacementExp = f("m_PetalDisplacementExp", t.petalDisplacementExp)
      t.breakAngleMultiplier = f("m_BreakAngleMultiplier", t.breakAngleMultiplier)
      self = .tube(t)
    case "SprayBrush": self = .spray
    case "MidpointPlusLifetimeSprayBrush": self = .lifetimeSpray
    case "GeniusParticlesBrush": self = .geniusParticles
    case "HullBrush":
      var h = Hull()
      h.faceted = b("m_Faceted", h.faceted)
      h.trackInterior = b("m_TrackInterior", h.trackInterior)
      h.knotConversion = i("m_KnotConversion", h.knotConversion)
      h.simplificationPS = f("m_Simplification_PS", h.simplificationPS)
      h.simplifyMode = i("m_SimplifyMode", h.simplifyMode)
      self = .hull(h)
    case "ConcaveHullBrush":
      var h = ConcaveHull()
      h.knotsInHull = i("m_KnotsInHull", h.knotsInHull)
      h.faceted = b("m_Faceted", h.faceted)
      h.knotConversion = i("m_KnotConversion", h.knotConversion)
      self = .concaveHull(h)
    case "SquareBrush": self = .square
    case "SliceBrush": self = .slice
    case "ThickGeometryBrush":
      var t = ThickGeometry()
      t.textureEdgeChop = f("m_TextureEdgeChop", t.textureEdgeChop)
      t.uvStyle = UVStyle(rawValue: i("m_uvStyle", 0)) ?? .distance
      self = .thickGeometry(t)
    case "Square3DPrintBrush":
      self = .square3DPrint(debugShowSurfaceOrientation: b("m_debugShowSurfaceOrientation", false))
    case "PlaitBrush":
      var p = Plait()
      p.baseBrush = Self.guid(params["m_baseBrush"])
      p.numStrands = f("m_numStrands", p.numStrands)
      p.recursionLimit = i("m_recursionLimit", p.recursionLimit)
      if let l = params["m_colors"]?.list { p.colors = l.compactMap { Self.color32($0) } }
      p.childScaleFineTune = f("m_childScaleFineTune", p.childScaleFineTune)
      p.cyclesPerMeterAtUnitSize = f("m_cyclesPerMeterAtUnitSize", p.cyclesPerMeterAtUnitSize)
      p.rotationsPerCycle = f("m_rotationsPerCycle", p.rotationsPerCycle)
      self = .plait(p)
    case "SnowflakeBrush":
      var s = Snowflake()
      s.baseBrush = Self.guid(params["m_baseBrush"])
      s.saturationDelta = f("m_saturationDelta", s.saturationDelta)
      s.hueDeltaPct = f("m_hueDeltaPct", s.hueDeltaPct)
      s.numRotations = i("m_numRotations", s.numRotations)
      self = .snowflake(s)
    case "CandyCane":
      var c = CandyCane()
      c.numGrossParents = i("m_numGrossParents", c.numGrossParents)
      if let l = params["kCaneColors"]?.list { c.caneColors = l.compactMap { Self.color32($0) } }
      if let l = params["m_caneBrushes"]?.list { c.caneBrushes = l.compactMap { Self.guid($0) } }
      c.grossRotationsPerRadian = f("m_grossRotationsPerRadian", c.grossRotationsPerRadian)
      c.fineRotationsPerRadian = f("m_fineRotationsPerRadian", c.fineRotationsPerRadian)
      c.caneGrossRadiusPct = f("m_caneGrossRadiusPct", c.caneGrossRadiusPct)
      c.caneFineRadiusPct = f("m_caneFineRadiusPct", c.caneFineRadiusPct)
      c.strandSizePercent = f("m_strandSizePercent", c.strandSizePercent)
      self = .candyCane(c)
    case "HolidayTree":
      var h = HolidayTree()
      h.trunkBrush = Self.guid(params["m_trunkBrush"])
      h.trunkColor = Self.color(params["m_trunkColor"]) ?? h.trunkColor
      h.branchBrush = Self.guid(params["m_branchBrush"])
      h.branchColor = Self.color(params["m_branchColor"]) ?? h.branchColor
      h.branchRelativeSize = f("m_branchRelativeSize", h.branchRelativeSize)
      h.branchFrequency = f("m_branchFrequency", h.branchFrequency)
      h.branchScale = f("m_branchScale", h.branchScale)
      h.frondBrush = Self.guid(params["m_frondBrush"])
      h.frondColor = Self.color(params["m_frondColor"]) ?? h.frondColor
      h.frondRelativeSize = f("m_frondRelativeSize", h.frondRelativeSize)
      h.frondFrequency = f("m_frondFrequency", h.frondFrequency)
      h.frondScale = f("m_frondScale", h.frondScale)
      h.decoBrush = Self.guid(params["m_decoBrush"])
      h.decoTwist = f("m_decoTwist", h.decoTwist)
      h.decoOffset = Self.vector3(params["m_decoOffset"]) ?? h.decoOffset
      self = .holidayTree(h)
    case "PlumeCastle":
      self = params["piece"]?.stringValue.flatMap(CastlePiece.init(rawValue:)).map { .castle($0) }
        ?? .unsupported(className: "PlumeCastle")
    case "PlumeCraft":
      self = params["kind"]?.stringValue.flatMap(CraftKind.init(rawValue:)).map { .craft($0) }
        ?? .unsupported(className: "PlumeCraft")
    default:
      self = .unsupported(className: className ?? "nil")
    }
  }
}

public struct BrushMaterial: Codable, Sendable, Equatable {
  /// Unity shader name, e.g. "Brush/StandardDoubleSided". Used as the Metal pipeline key.
  public var shader: String?
  public var shaderFile: String?
  public var keywords: [String]
  /// Slot ("MainTex", "BumpMap", "AlphaMask", "Icon"...) -> path under Resources/Brushes.
  public var textures: [String: String]
  public var floats: [String: ParamValue]
  public var colors: [String: [Float]]
}

public struct BrushExportParams: Codable, Sendable, Equatable {
  public var blendMode: Int?
  public var enableCull: Bool?
  public var floatParams: [String: Float]?
  public var vectorParams: [String: [Float]]?
  public var colorParams: [String: [Float]]?
  public var shaderVersion: String?
}

/// One brush. Field names follow BrushDescriptor.cs without the `m_` prefix.
public struct BrushDescriptor: Codable, Sendable, Identifiable, Equatable {
  public struct GeometryRecord: Codable, Sendable, Equatable {
    public var `class`: String?
    public var params: [String: ParamValue]
  }

  public var guid: UUID
  /// Durable name (stable across renames). Shown in UI via `description`.
  public var name: String
  public var description: String?
  /// "Basic", "Blocks", "Poly", ...
  public var folder: String
  public var path: String
  public var experimental: Bool
  /// Present in exportManifest.json (i.e. was in a Tilt Brush release). This is **not** "in the picker": the
  /// compat brushes DotMarker, Plasma and Taffy shipped too. The picker is `guiOrder != nil`.
  public var shipping: Bool
  /// Index in `Assets/Manifest.asset` `Brushes`, the GUI list (BrushCatalog.cs:107-157); nil when the brush
  /// is not in that list. Imported by `Tools/import_upstream.py`.
  public var guiOrder: Int?
  /// Index in `Assets/Manifest_Experimental.asset` `Brushes` (duplicates removed), the list appended to the GUI
  /// list in experimental mode (`App.GetMergedManifest`); nil when the brush is not in it. 12 of the 51 entries are
  /// older brushes (Wireframe, DotMarker, Plasma, ...) that are hidden in the standard picker.
  public var experimentalGuiOrder: Int?
  /// Not shown in the GUI: absent from `Manifest.Brushes` (BrushCatalog.cs sets `m_HiddenInGui`).
  public var hiddenInGui: Bool
  /// Listed only in `Manifest.CompatibilityBrushes` (DotMarker, Plasma, Taffy, FlatDeprecated, ...).
  public var compatOnly: Bool
  /// GUID of the older brush this one replaces.
  public var supersedes: UUID?
  /// If true, strokes saved with `supersedes` are upgraded to this brush on load.
  public var looksIdentical: Bool
  public var nondeterministic: Bool
  public var geometry: GeometryRecord
  public var material: BrushMaterial
  public var blendMode: BrushBlendMode
  public var renderBackfaces: Bool
  public var backIsInvisible: Bool
  public var backfaceHueShift: Float?
  public var audioReactive: Bool
  /// Pointer-space units (1 unit = 10 cm).
  public var brushSizeRange: [Float]?
  public var pressureSizeRange: [Float]?
  public var pressureOpacityRange: [Float]?
  public var sizeVariance: Float?
  public var previewPressureSizeMin: Float?
  public var opacity: Float?
  public var colorLuminanceMin: Float?
  public var colorSaturationMax: Float?
  public var particleSpeed: Float?
  public var particleRate: Float?
  public var particleInitialRotationRange: Float?
  public var randomizeAlpha: Bool
  public var sprayRateMultiplier: Float?
  public var rotationVariance: Float?
  public var positionVariance: Float?
  public var sizeRatio: [Float]?
  public var m11Compatibility: Bool
  public var solidMinLengthMeters: Float?
  public var tubeStoreRadiusInTexcoord0Z: Bool
  public var textureAtlasV: Int?
  public var tileRate: Float?
  public var useBloomSwatchOnColorPicker: Bool
  public var emissiveFactor: Float?
  public var boundsPadding: Float?
  public var supportsSimplification: Bool
  public var headMinPoints: Int?
  public var headPointStep: Int?
  public var tailMinPoints: Int?
  public var tailPointStep: Int?
  public var middlePointStep: Int?
  public var export: BrushExportParams?

  public var id: UUID { guid }

  /// Typed geometry configuration.
  public var geometryConfig: GeometryConfig {
    GeometryConfig(className: geometry.class, params: geometry.params)
  }

  /// False for geometry classes BrushKit does not type (`GeometryConfig.unsupported`): the Blocks/Pbr/Environment
  /// import materials, and any class the importer adds that BrushKit has not been taught. StrokeKit's `BrushFactory`
  /// decides what can paint.
  public var hasTypedGeometry: Bool {
    if case .unsupported = geometryConfig { return false }
    return true
  }

  /// Listed in `Manifest_Experimental` (`experimentalGuiOrder != nil`): the entries the experimental picker adds.
  public var isInExperimentalManifest: Bool { experimentalGuiOrder != nil }

  // Convenience accessors with Tilt Brush defaults.
  public var sizeMin: Float { brushSizeRange?.first ?? 0.1 }
  public var sizeMax: Float { brushSizeRange?.last ?? 1 }
  /// `m_BrushSizeRange` as (min, max), pointer-space units.
  public var sizeRange: SIMD2<Float> { SIMD2(sizeMin, sizeMax) }
  /// Picker label: `m_Description` ("Pinched Marker", "Dr. Wigglez"), else the durable name
  /// (GUI/BrushTypeButton.cs:81-84 shows `m_Description`).
  public var displayName: String {
    if let d = description, !d.isEmpty { return d }
    return name
  }
  /// Brush button icon, relative to `Resources/Brushes` (`<folder>/icon.png`; upstream `m_ButtonTexture`).
  public var iconPath: String? { material.textures["Icon"] }
  /// `m_ColorLuminanceMin` / `m_ColorSaturationMax` (defaults 0 and 1).
  public var colorLimits: BrushColorLimits {
    BrushColorLimits(luminanceMin: colorLuminanceMin ?? 0, saturationMax: colorSaturationMax ?? 1)
  }
  public var pressureSizeMin: Float { pressureSizeRange?.first ?? 0.1 }
  public var opacityValue: Float { opacity ?? 1 }
  public var pressureOpacity: SIMD2<Float> {
    SIMD2(pressureOpacityRange?.first ?? 1, pressureOpacityRange?.last ?? 1)
  }
  public var atlasV: Int { max(textureAtlasV ?? 1, 1) }
  public var tile: Float { tileRate ?? 1 }

  /// Shipped, stroke-producing and not superseded. Includes compat-only brushes (DotMarker, Plasma, Taffy), so
  /// it is **not** the picker list: use `BrushCatalog.pickerBrushes` for that.
  public var isUserVisible: Bool = true

  enum CodingKeys: String, CodingKey {
    case guid, name, description, folder, path, experimental, shipping, guiOrder, experimentalGuiOrder, hiddenInGui, compatOnly
    case supersedes, looksIdentical
    case nondeterministic, geometry, material, blendMode, renderBackfaces, backIsInvisible
    case backfaceHueShift, audioReactive, brushSizeRange, pressureSizeRange, pressureOpacityRange
    case sizeVariance, previewPressureSizeMin, opacity, colorLuminanceMin, colorSaturationMax
    case particleSpeed, particleRate, particleInitialRotationRange, randomizeAlpha
    case sprayRateMultiplier, rotationVariance, positionVariance, sizeRatio, m11Compatibility
    case solidMinLengthMeters, tubeStoreRadiusInTexcoord0Z, textureAtlasV, tileRate
    case useBloomSwatchOnColorPicker, emissiveFactor, boundsPadding, supportsSimplification
    case headMinPoints, headPointStep, tailMinPoints, tailPointStep, middlePointStep, export
  }
}
