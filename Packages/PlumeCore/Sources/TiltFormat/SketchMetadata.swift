// Copyright 2026 100visionapps. Portions derived from Tilt Brush, Copyright 2020 Google LLC.
// Licensed under the Apache License, Version 2.0. See LICENSE and NOTICE.
//
// metadata.json model. Port of Assets/Scripts/Save/SketchMetadata.cs and the upgrade
// pipeline in MetadataUtils.cs:213-318, plus the Open Brush additions we understand.
//
// Design: decoding is lenient and case-insensitive (Newtonsoft defaults). Every typed
// field is decoded from the original JSON tree, and encoding starts from that same tree,
// overwriting only the keys we own. Unknown keys, including Open Brush features we don't
// render yet (TextWidgets, LightIndex, SoundClips, Portals, ...), round-trip untouched.

import Foundation
import simd
import PlumeMath

// MARK: - JSON <-> math helpers

extension JSONValue {
  var vec3: Vec3? {
    guard let a = arrayValue, a.count >= 3, let x = a[0].floatValue, let y = a[1].floatValue, let z = a[2].floatValue else { return nil }
    return Vec3(x, y, z)
  }

  var quat: Quat? {
    guard let a = arrayValue, a.count >= 4, let x = a[0].floatValue, let y = a[1].floatValue,
          let z = a[2].floatValue, let w = a[3].floatValue else { return nil }
    return Quat(ix: x, iy: y, iz: z, r: w)
  }

  /// `[[tx,ty,tz],[qx,qy,qz,qw],scale]`
  var trTransform: TrTransform? {
    guard let a = arrayValue, a.count >= 3, let t = a[0].vec3, let r = a[1].quat, let s = a[2].floatValue else { return nil }
    let xf = TrTransform(translation: t, rotation: r, scale: s)
    return xf.isFinite ? xf : nil
  }

  var color32: SIMD4<UInt8>? {
    guard let a = arrayValue, a.count >= 4 else { return nil }
    let c = a.prefix(4).compactMap { $0.doubleValue }.map { UInt8(clamping: Int($0)) }
    return c.count == 4 ? SIMD4(c[0], c[1], c[2], c[3]) : nil
  }

  var colorF: SIMD4<Float>? {
    guard let a = arrayValue, a.count >= 4 else { return nil }
    let c = a.prefix(4).compactMap { $0.floatValue }
    return c.count == 4 ? SIMD4(c[0], c[1], c[2], c[3]) : nil
  }

  static func vec3(_ v: Vec3) -> JSONValue { .array([.float(v.x), .float(v.y), .float(v.z)]) }
  static func quat(_ q: Quat) -> JSONValue { .array([.float(q.imag.x), .float(q.imag.y), .float(q.imag.z), .float(q.real)]) }
  static func trTransform(_ x: TrTransform) -> JSONValue { .array([.vec3(x.translation), .quat(x.rotation), .float(x.scale)]) }
  static func color32(_ c: SIMD4<UInt8>) -> JSONValue { .array([.int(c.x), .int(c.y), .int(c.z), .int(c.w)]) }
  static func colorF(_ c: SIMD4<Float>) -> JSONValue { .array([.float(c.x), .float(c.y), .float(c.z), .float(c.w)]) }
  static func guid(_ u: UUID) -> JSONValue { .string(u.uuidString.lowercased()) }
  static let emptyObject = JSONValue.object([])
}

// MARK: - Nested types

/// A model reference (`ModelIndex[]` entry, TiltModels75).
public struct TiltModel: Equatable, Sendable {
  public var raw: JSONValue = .emptyObject
  public var filePath: String?
  public var assetId: String?
  public var inSet = false
  public var pinStates: [Bool] = []
  /// Pre-M13 transforms (translation = mesh bounds center). Read-only legacy.
  public var legacyTransforms: [TrTransform]?
  /// M13+ pivot-based transforms (scale = signed widget size).
  public var rawTransforms: [TrTransform]?
  public var groupIds: [UInt32] = []
  public var layerIds: [Int] = []

  public init() {}

  init(_ j: JSONValue) {
    raw = j
    filePath = j["FilePath"]?.stringValue?.replacingOccurrences(of: "\\", with: "/")
    assetId = j["AssetId"]?.stringValue
    inSet = j["InSet"]?.boolValue ?? false
    pinStates = j["PinStates"]?.arrayValue?.compactMap(\.boolValue) ?? []
    legacyTransforms = j["Transforms"]?.arrayValue?.compactMap(\.trTransform)
    rawTransforms = j["RawTransforms"]?.arrayValue?.compactMap(\.trTransform)
    groupIds = j["GroupIds"]?.arrayValue?.compactMap { $0.intValue.map { UInt32(clamping: $0) } } ?? []
    layerIds = j["LayerIds"]?.arrayValue?.compactMap(\.intValue) ?? []
  }

  var json: JSONValue {
    var j = raw
    j.set("FilePath", filePath.map(JSONValue.string))
    j.set("AssetId", assetId.map(JSONValue.string))
    j.set("InSet", inSet ? .bool(true) : nil)
    j.set("PinStates", .array(pinStates.map(JSONValue.bool)))
    j.set("Transforms", legacyTransforms.map { .array($0.map(JSONValue.trTransform)) })
    j.set("RawTransforms", rawTransforms.map { .array($0.map(JSONValue.trTransform)) })
    j.set("GroupIds", groupIds.isEmpty ? nil : .array(groupIds.map(JSONValue.int)))
    j.set("LayerIds", layerIds.isEmpty ? nil : .array(layerIds.map(JSONValue.int)))
    return j
  }

  var instanceCount: Int { rawTransforms?.count ?? legacyTransforms?.count ?? 0 }
}

/// An image reference (`ImageIndex[]` entry, TiltImages75 + Open Brush extras in `raw`).
public struct TiltImage: Equatable, Sendable {
  public var raw: JSONValue = .emptyObject
  public var fileName: String?
  /// Open Brush: relative path, may contain subfolders.
  public var filePath: String?
  public var aspectRatio: Float = 1
  public var pinStates: [Bool] = []
  public var tintStates: [Bool] = []
  public var transforms: [TrTransform] = []
  public var groupIds: [UInt32] = []
  public var layerIds: [Int] = []

  public init() {}

  init(_ j: JSONValue) {
    raw = j
    fileName = j["FileName"]?.stringValue
    filePath = j["FilePath"]?.stringValue?.replacingOccurrences(of: "\\", with: "/")
    aspectRatio = j["AspectRatio"]?.floatValue ?? 1
    pinStates = j["PinStates"]?.arrayValue?.compactMap(\.boolValue) ?? []
    tintStates = j["TintStates"]?.arrayValue?.compactMap(\.boolValue) ?? []
    transforms = j["Transforms"]?.arrayValue?.compactMap(\.trTransform) ?? []
    groupIds = j["GroupIds"]?.arrayValue?.compactMap { $0.intValue.map { UInt32(clamping: $0) } } ?? []
    layerIds = j["LayerIds"]?.arrayValue?.compactMap(\.intValue) ?? []
  }

  var json: JSONValue {
    var j = raw
    let n = transforms.count
    // Tilt Brush indexes PinStates/TintStates without null checks: always write full arrays.
    func padded<T>(_ a: [T], _ fill: T) -> [T] { a.count >= n ? Array(a.prefix(n)) : a + Array(repeating: fill, count: n - a.count) }
    j.set("FileName", fileName.map(JSONValue.string))
    j.set("FilePath", filePath.map(JSONValue.string))
    j.set("AspectRatio", .float(aspectRatio))
    j.set("PinStates", .array(padded(pinStates, true).map(JSONValue.bool)))
    j.set("TintStates", .array(padded(tintStates, false).map(JSONValue.bool)))
    j.set("Transforms", .array(transforms.map(JSONValue.trTransform)))
    j.set("GroupIds", .array(padded(groupIds, 0).map(JSONValue.int)))
    j.set("LayerIds", layerIds.isEmpty ? nil : .array(padded(layerIds, 0).map(JSONValue.int)))
    return j
  }
}

/// Stencil type names (WidgetManager.cs:25-35). Hashed 8.x names are mapped on read.
public enum StencilType: String, Sendable, CaseIterable {
  case plane = "Plane", cube = "Cube", sphere = "Sphere", capsule = "Capsule", cone = "Cone"
  case cylinder = "Cylinder", interiorDome = "InteriorDome", pyramid = "Pyramid", ellipsoid = "Ellipsoid"

  init(fileValue: String) {
    switch fileValue.lowercased() {
    case "ldeocipaedc": self = .cube
    case "jminadgooco": self = .sphere
    case "pmhghhkcdmp": self = .capsule
    default: self = StencilType.allCases.first { $0.rawValue.lowercased() == fileValue.lowercased() } ?? .cube
    }
  }
}

/// `GuideIndex[]` entry.
public struct TiltGuide: Equatable, Sendable {
  public struct State: Equatable, Sendable {
    public var raw: JSONValue = .emptyObject
    public var transform: TrTransform = .identity
    public var extents: Vec3 = .one
    public var pinned = false
    public var groupId: UInt32 = 0
    public var layerId: Int?

    public init() {}

    init(_ j: JSONValue) {
      raw = j
      transform = j["Transform"]?.trTransform ?? .identity
      extents = j["Extents"]?.vec3 ?? .one
      pinned = j["Pinned"]?.boolValue ?? false
      groupId = j["GroupId"]?.intValue.map { UInt32(clamping: $0) } ?? 0
      layerId = j["LayerId"]?.intValue
    }

    var json: JSONValue {
      var j = raw
      // Tilt Brush writes stencil transforms with scale 0 (extents carry the size).
      j.set("Transform", .trTransform(TrTransform(translation: transform.translation, rotation: transform.rotation, scale: 0)))
      j.set("Extents", .vec3(extents))
      j.set("Pinned", .bool(pinned))
      j.set("GroupId", .int(groupId))
      j.set("LayerId", layerId.map(JSONValue.int))
      return j
    }
  }

  public var raw: JSONValue = .emptyObject
  public var type: StencilType = .cube
  public var states: [State] = []

  public init() {}

  init(_ j: JSONValue) {
    raw = j
    type = StencilType(fileValue: j["Type"]?.stringValue ?? "Cube")
    states = j["States"]?.arrayValue?.map(State.init) ?? []
  }

  var json: JSONValue {
    var j = raw
    j.set("Type", .string(type.rawValue))
    j.set("States", .array(states.map(\.json)))
    return j
  }
}

public struct CustomLights: Equatable, Sendable {
  public struct Directional: Equatable, Sendable {
    /// Scene-space orientation.
    public var orientation: Quat
    /// HDR color (gamma space floats).
    public var color: SIMD4<Float>
    public init(orientation: Quat, color: SIMD4<Float>) { self.orientation = orientation; self.color = color }
  }

  public var raw: JSONValue = .emptyObject
  public var ambient: SIMD4<UInt8>?
  public var shadow: Directional?
  public var noShadow: Directional?

  public init() {}

  init(_ j: JSONValue) {
    raw = j
    ambient = j["Ambient"]?.color32
    func dir(_ k: String) -> Directional? {
      guard let d = j[k], let o = d["Orientation"]?.quat, let c = d["Color"]?.colorF else { return nil }
      return Directional(orientation: o, color: c)
    }
    shadow = dir("Shadow")
    noShadow = dir("NoShadow")
  }

  var json: JSONValue {
    var j = raw
    j.set("Ambient", ambient.map(JSONValue.color32))
    func dir(_ d: Directional?) -> JSONValue? {
      d.map { .object([("Orientation", .quat($0.orientation)), ("Color", .colorF($0.color))]) }
    }
    j.set("Shadow", dir(shadow))
    j.set("NoShadow", dir(noShadow))
    return j
  }
}

public struct CustomEnvironment: Equatable, Sendable {
  public var raw: JSONValue = .emptyObject
  public var gradientColors: [SIMD4<UInt8>]?
  public var gradientSkew: Quat?
  public var fogColor: SIMD4<UInt8>?
  public var fogDensity: Float?
  public var reflectionIntensity: Float?
  /// Open Brush custom skybox reference.
  public var skybox: String?

  public init() {}

  init(_ j: JSONValue) {
    raw = j
    gradientColors = j["GradientColors"]?.arrayValue?.compactMap(\.color32)
    gradientSkew = j["GradientSkew"]?.quat
    fogColor = j["FogColor"]?.color32
    fogDensity = j["FogDensity"]?.floatValue
    reflectionIntensity = j["ReflectionIntensity"]?.floatValue
    skybox = j["Skybox"]?.stringValue
  }

  var json: JSONValue {
    var j = raw
    j.set("GradientColors", gradientColors.map { .array($0.map(JSONValue.color32)) })
    j.set("GradientSkew", gradientSkew.map(JSONValue.quat))
    j.set("FogColor", fogColor.map(JSONValue.color32))
    j.set("FogDensity", fogDensity.map(JSONValue.float))
    j.set("ReflectionIntensity", reflectionIntensity.map(JSONValue.float))
    j.set("Skybox", skybox.map(JSONValue.string))
    return j
  }
}

/// Open Brush layer (`Layers[]`). Index 0 is the main canvas.
public struct LayerInfo: Equatable, Sendable {
  public var raw: JSONValue = .emptyObject
  public var name: String
  public var visible: Bool
  /// Canvas pose relative to the scene.
  public var transform: TrTransform

  public init(name: String, visible: Bool = true, transform: TrTransform = .identity) {
    self.name = name
    self.visible = visible
    self.transform = transform
  }

  init(_ j: JSONValue) {
    raw = j
    name = j["Name"]?.stringValue ?? "Layer"
    visible = j["Visible"]?.boolValue ?? true
    var xf = j["Transform"]?.trTransform ?? .identity
    if xf.scale == 0 { xf.scale = 1 }  // Open Brush coerces 0 -> 1
    transform = xf
  }

  var json: JSONValue {
    var j = raw
    j.set("Name", .string(name))
    j.set("Visible", .bool(visible))
    j.set("Transform", .trTransform(transform))
    return j
  }
}

// MARK: - SketchMetadata

public struct SketchMetadata: Equatable, Sendable {
  /// The original JSON object (or an empty object for new sketches).
  public var raw: JSONValue = .emptyObject

  /// Default environment: Tilt Brush "Standard". Must always be a parseable GUID.
  public static let defaultEnvironment = UUID(uuidString: "ab080599-e465-4a6d-8587-43bf495af68b")!
  public static let currentSchemaVersion = 3

  public var environmentPreset: UUID = defaultEnvironment
  public var authors: [String]?
  /// `data.sketch` brush index -> brush GUID. Unparseable entries become nil (and are kept as text in `raw`).
  public var brushIndex: [UUID?] = []
  public var thumbnailCameraTransformInRoomSpace: TrTransform = .identity
  public var sceneTransformInRoomSpace: TrTransform = .identity
  public var canvasTransformInSceneSpace: TrTransform = .identity
  public var schemaVersion = currentSchemaVersion
  public var models: [TiltModel] = []
  public var images: [TiltImage] = []
  public var mirror: TrTransform?
  public var guides: [TiltGuide] = []
  public var palette: [SIMD4<UInt8>]?
  public var lights: CustomLights?
  public var environment: CustomEnvironment?
  /// Open Brush layers; nil for Tilt Brush files.
  public var layers: [LayerInfo]?
  public var applicationName: String?
  public var applicationVersion: String?

  public init() {}

  // MARK: Decode

  public init(json data: Data) throws {
    let j: JSONValue
    do { j = try JSONParser.parse(data) } catch { throw TiltError.invalidMetadata("\(error)") }
    guard case .object = j else { throw TiltError.invalidMetadata("not an object") }
    self.init(parsed: j)
  }

  public init(parsed j: JSONValue) {
    raw = j
    if let s = j["EnvironmentPreset"]?.stringValue, let u = UUID(uuidString: s) { environmentPreset = u }
    authors = j["Authors"]?.arrayValue?.compactMap(\.stringValue)
    brushIndex = j["BrushIndex"]?.arrayValue?.map { $0.stringValue.flatMap(UUID.init(uuidString:)) } ?? []
    if let t = j["ThumbnailCameraTransformInRoomSpace"]?.trTransform {
      thumbnailCameraTransformInRoomSpace = t
    } else if let legacy = j["ThumbnailCameraTransform"], let p = legacy["position"]?.vec3, let o = legacy["orientation"]?.quat {
      thumbnailCameraTransformInRoomSpace = .TR(p, o)
    }
    sceneTransformInRoomSpace = j["SceneTransformInRoomSpace"]?.trTransform ?? .identity
    canvasTransformInSceneSpace = j["CanvasTransformInSceneSpace"]?.trTransform ?? .identity
    schemaVersion = j["SchemaVersion"]?.intValue ?? 0

    if let idx = j["ModelIndex"]?.arrayValue {
      models = idx.map(TiltModel.init)
    } else if let m70 = j["Models"]?.arrayValue {
      // v7.0: {FilePath, Position, Rotation, Scale} -> ModelIndex
      models = m70.map { m in
        var t = TiltModel()
        t.filePath = m["FilePath"]?.stringValue
        t.pinStates = [true]
        t.legacyTransforms = [.TRS(m["Position"]?.vec3 ?? .zero, m["Rotation"]?.quat ?? .identity, m["Scale"]?.vec3?.x ?? 1)]
        return t
      }
    }
    if let idx = j["ImageIndex"]?.arrayValue {
      images = idx.map(TiltImage.init)
    } else if let i75b = j["Images"]?.arrayValue {
      // 7.5b: {FilePath (absolute), Transform, AspectRatio} -> ImageIndex
      images = i75b.map { im in
        var t = TiltImage()
        t.fileName = im["FilePath"]?.stringValue.map { ($0.replacingOccurrences(of: "\\", with: "/") as NSString).lastPathComponent }
        t.aspectRatio = im["AspectRatio"]?.floatValue ?? 1
        t.pinStates = [true]
        t.tintStates = [true]
        t.transforms = [im["Transform"]?.trTransform ?? .identity]
        t.groupIds = [0]
        return t
      }
    }
    mirror = j["Mirror"]?["Transform"]?.trTransform
    guides = j["GuideIndex"]?.arrayValue?.map(TiltGuide.init) ?? []
    if let entries = j["Palette"]?["Entries"]?.arrayValue {
      palette = entries.compactMap(\.color32).map { SIMD4($0.x, $0.y, $0.z, 255) }  // alpha forced to 255
    }
    lights = j["Lights"].map(CustomLights.init)
    environment = j["Environment"].map(CustomEnvironment.init)
    layers = j["Layers"]?.arrayValue?.map(LayerInfo.init)
    applicationName = j["ApplicationName"]?.stringValue
    applicationVersion = j["ApplicationVersion"]?.stringValue

    upgrade(legacySet: j["Set"]?.arrayValue?.compactMap(\.stringValue))
  }

  /// Port of MetadataUtils.VerifyMetadataVersion.
  mutating func upgrade(legacySet: [String]?) {
    // Set (v12) -> ModelIndex[].InSet
    if let set = legacySet {
      var setOnly = set
      for i in models.indices where models[i].filePath.map(set.contains) == true {
        models[i].inSet = true
        setOnly.removeAll { $0 == models[i].filePath }
      }
      for path in setOnly {
        var m = TiltModel()
        m.filePath = path
        m.inSet = true
        models.append(m)
      }
    }
    if schemaVersion < 1 {
      for g in guides.indices { for s in guides[g].states.indices { guides[g].states[s].pinned = true } }
      for i in images.indices {
        let n = images[i].transforms.count
        images[i].pinStates = Array(repeating: true, count: n)
        images[i].tintStates = Array(repeating: true, count: n)
        images[i].groupIds = Array(repeating: 0, count: n)
      }
      for i in models.indices {
        let n = models[i].instanceCount
        // Local models default to pinned; Poly assets (asset id, no file) to unpinned.
        let isPoly = models[i].assetId != nil
        models[i].pinStates = Array(repeating: !isPoly, count: max(n, models[i].pinStates.count))
      }
      schemaVersion = 1
    }
    if schemaVersion < 2 {
      for i in models.indices where models[i].inSet {
        guard models[i].legacyTransforms == nil else { continue }  // cannot upgrade
        models[i].inSet = false
        models[i].rawTransforms = (models[i].rawTransforms ?? []) + [.identity]
        models[i].pinStates.append(true)
      }
      schemaVersion = 2
    }
  }

  // MARK: Encode

  /// Encodes to JSON following the writer checklist (spec section 1.8).
  public func encoded(applicationName: String = "Plume", applicationVersion: String? = nil) -> Data {
    var j = raw
    if case .object = j {} else { j = .emptyObject }
    j.set("EnvironmentPreset", .guid(environmentPreset))
    j.set("Authors", authors.map { .array($0.map(JSONValue.string)) })
    // Unparseable GUIDs are written back as the original text when we still have it.
    let originalBrushIndex = raw["BrushIndex"]?.arrayValue
    j.set("BrushIndex", .array(brushIndex.enumerated().map { i, u in
      if let u { return .guid(u) }
      return originalBrushIndex.flatMap { i < $0.count ? $0[i] : nil } ?? .guid(UUID(uuid: UUID_NULL))
    }))
    j.set("RequiredCapabilities", nil)  // never write: Tilt Brush refuses to load unknown capabilities
    j.set("ThumbnailCameraTransformInRoomSpace", .trTransform(thumbnailCameraTransformInRoomSpace))
    j.set("ThumbnailCameraTransform", nil)
    j.set("SceneTransformInRoomSpace", sceneTransformInRoomSpace == .identity ? nil : .trTransform(sceneTransformInRoomSpace))
    j.set("CanvasTransformInSceneSpace", canvasTransformInSceneSpace == .identity ? nil : .trTransform(canvasTransformInSceneSpace))
    j.set("SchemaVersion", .int(max(schemaVersion, Self.currentSchemaVersion)))
    j.set("Models", nil)
    j.set("Images", nil)
    j.set("Set", nil)
    j.set("ModelIndex", models.isEmpty ? nil : .array(models.map(\.json)))
    j.set("ImageIndex", images.isEmpty ? nil : .array(images.map(\.json)))
    j.set("Mirror", mirror.map { .object([("Transform", .trTransform($0))]) })
    j.set("GuideIndex", guides.isEmpty ? nil : .array(guides.map(\.json)))
    j.set("Palette", palette.map { .object([("Entries", .array($0.map(JSONValue.color32)))]) })
    j.set("Lights", lights?.json)
    j.set("Environment", environment?.json)
    j.set("Layers", layers.map { .array($0.map(\.json)) })
    if j["Videos"] == nil { j.set("Videos", .array([])) }
    if j["CameraPaths"] == nil { j.set("CameraPaths", .array([])) }
    j.set("ApplicationName", .string(applicationName))
    j.set("ApplicationVersion", applicationVersion.map(JSONValue.string) ?? self.applicationVersion.map(JSONValue.string))
    return JSONWriter.write(j)
  }
}

private let UUID_NULL: uuid_t = (0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0)
