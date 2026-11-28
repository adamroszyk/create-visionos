// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// The 51 experimental descriptors under Assets/Resources/X/Brushes, the experimental-mode picker
// (Manifest.Brushes then Manifest_Experimental.Brushes, App.GetMergedManifest) and the geometry classes
// StrokeKit cannot generate yet.

import XCTest
@testable import BrushKit

final class ExperimentalBrushTests: XCTestCase {
  private static let resources = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    .deletingLastPathComponent().deletingLastPathComponent()
    .appendingPathComponent("Resources/Brushes")

  private func uuid(_ s: String) -> UUID { UUID(uuidString: s)! }

  // MARK: Catalog

  func testCatalogHoldsThe51ExperimentalDescriptorsAfterThe85Standard() throws {
    let cat = try BrushCatalog.bundled()
    XCTAssertEqual(cat.tiltBrushes.count, 136)
    let x = cat.brushes.filter { $0.folder == "X" }
    XCTAssertEqual(x.count, 51)
    // The original 85 come first (their order is part of the catalog contract), the X ones after.
    XCTAssertTrue(cat.brushes.prefix(85).allSatisfy { $0.folder != "X" })
    XCTAssertTrue(cat.tiltBrushes.suffix(51).allSatisfy { $0.folder == "X" })
    for b in x {
      XCTAssertTrue(b.path.hasPrefix("X/Brushes/"), b.path)
      XCTAssertTrue(b.experimental, b.name)
      XCTAssertFalse(b.shipping, b.name)
      XCTAssertTrue(b.hiddenInGui, b.name)
      XCTAssertNil(b.guiOrder, b.name)
      XCTAssertFalse(b.isUserVisible, b.name)
    }
    XCTAssertEqual(cat.descriptor(named: "Charcoal")?.path, "X/Brushes/Charcoal/Charcoal.asset")
    XCTAssertEqual(Set(cat.tiltBrushes.map(\.guid)).count, 136, "GUIDs are unique")
  }

  func testExperimentalGuiOrderIsTheDeduplicatedManifestPosition() throws {
    let cat = try BrushCatalog.bundled()
    let listed = cat.brushes.filter { $0.experimentalGuiOrder != nil }
      .sorted { $0.experimentalGuiOrder! < $1.experimentalGuiOrder! }
    // Manifest_Experimental has 53 entries; DoubleFlat and SingleSided are listed twice, so 51 positions 0...50.
    XCTAssertEqual(listed.map { $0.experimentalGuiOrder! }, Array(0 ..< 51))
    XCTAssertEqual(listed.prefix(5).map(\.name), ["Gouache", "MylarTube", "Rain", "DryBrush", "LeakyPen"])
    XCTAssertEqual(cat.descriptor(named: "DoubleFlat")?.experimentalGuiOrder, 30, "first occurrence wins")
    XCTAssertEqual(cat.descriptor(named: "SingleSided")?.experimentalGuiOrder, 29)
    XCTAssertEqual(listed.last?.name, "3D Printing Brush")
    // 12 older hidden brushes are in the experimental manifest too; the 39 others are X descriptors.
    let older = listed.filter { $0.folder != "X" }
    XCTAssertEqual(Set(older.map(\.name)), ["Wireframe", "TubeToonInverted", "DotMarker", "FacetedTube", "TaperedMarker_Flat",
                                            "Plasma", "WaveformParticles", "DanceFloor", "WaveformTube", "WaveformFFT",
                                            "ConcaveHull", "3D Printing Brush"])
    XCTAssertEqual(listed.count - older.count, 39)
    // The 12 X descriptors that no manifest lists stay in the catalog but out of both pickers.
    let unlisted = cat.brushes.filter { $0.folder == "X" && $0.experimentalGuiOrder == nil }
    XCTAssertEqual(Set(unlisted.map(\.name)), ["Flat Geometry", "Gouache", "Marker Geometry", "Oil Paint (Geometry)", "PaperGeo",
                                               "Slice", "TaperedMarkerGeo", "TubeDiffuse", "TubeUnlit", "Watercolor Paper",
                                               "WatercolorPaperGeo", "WetPaintGeo"])
    // No standard picker brush is in the experimental manifest.
    XCTAssertTrue(cat.pickerBrushes.allSatisfy { $0.experimentalGuiOrder == nil })
  }

  // MARK: Experimental picker

  func testStandardPickerIsUnchanged() throws {
    let cat = try BrushCatalog.bundled()
    XCTAssertEqual(cat.pickerBrushes.count, 48)
    XCTAssertEqual(cat.pickerBrushes.map(\.guiOrder), (0 ..< 48).map { $0 })
    XCTAssertEqual(cat.pickerBrushes(experimental: false).map(\.guid), cat.pickerBrushes.map(\.guid))
    XCTAssertTrue(cat.pickerBrushes.allSatisfy { !$0.experimental })
  }

  func testExperimentalPickerIsStandardOrderThenTheExperimentalManifest() throws {
    let cat = try BrushCatalog.bundled()
    let list = cat.pickerBrushes(experimental: true)
    XCTAssertEqual(list.count, 99)
    XCTAssertEqual(list.map(\.guid), cat.experimentalPickerBrushes.map(\.guid))
    XCTAssertEqual(Set(list.map(\.guid)).count, 99, "no duplicates")
    XCTAssertEqual(list.prefix(48).map(\.guid), cat.pickerBrushes.map(\.guid))
    XCTAssertEqual(list.suffix(51).map { $0.experimentalGuiOrder }, (0 ..< 51).map { $0 })
    XCTAssertEqual(list[48].name, "Gouache")
    XCTAssertEqual(list[48].path, "X/Brushes/Gouache/Gouache.asset")
    XCTAssertEqual(list.last?.name, "3D Printing Brush")
    // The brushes the mode adds are exactly the experimental manifest's.
    XCTAssertEqual(list.suffix(51).filter(\.isInExperimentalManifest).count, 51)
    XCTAssertEqual(list.prefix(48).filter(\.isInExperimentalManifest).count, 0)
  }

  func testExperimentalListMovesABrushThatBothManifestsListToTheExperimentalPosition() throws {
    // AppendUnique is `lhs.Except(rhs).Union(rhs)`: a duplicate leaves its standard position.
    let cat = try BrushCatalog.bundled()
    var brushes = cat.brushes
    let i = try XCTUnwrap(brushes.firstIndex { $0.name == "Marker" })
    brushes[i].experimentalGuiOrder = 99
    let merged = BrushCatalog(brushes: brushes)
    XCTAssertEqual(merged.pickerBrushes.count, 48)
    XCTAssertEqual(merged.pickerBrushes[4].name, "Marker")
    XCTAssertEqual(merged.experimentalPickerBrushes.count, 99)
    XCTAssertFalse(merged.experimentalPickerBrushes.prefix(47).contains { $0.name == "Marker" })
    XCTAssertEqual(merged.experimentalPickerBrushes.last?.name, "Marker")
  }

  func testPickerPagingInExperimentalMode() throws {
    let cat = try BrushCatalog.bundled()
    let standard = BrushPicker(catalog: cat, selected: BrushDefaults.brushGuid)
    XCTAssertFalse(standard.isExperimental)
    XCTAssertEqual(standard.brushes.count, 48)
    XCTAssertEqual(standard.pageCount, 4)

    var picker = BrushPicker(catalog: cat, experimental: true, selected: BrushDefaults.brushGuid)
    XCTAssertTrue(picker.isExperimental)
    XCTAssertEqual(picker.brushes.count, 99)
    XCTAssertEqual(picker.pageCount, 9, "99 brushes, 12 per page")
    XCTAssertEqual(picker.pageIndex, 1, "Light is on page 2 in both lists")
    XCTAssertEqual(picker.page(4).first?.name, "Gouache", "page 5 starts the experimental brushes")
    XCTAssertEqual(picker.page(8).count, 3)
    let flat = (0 ..< picker.pageCount).flatMap { picker.page($0) }
    XCTAssertEqual(flat.map(\.guid), cat.experimentalPickerBrushes.map(\.guid))

    // Toggling off while an experimental-only brush is selected falls back to page 2 of the standard list.
    let charcoal = try XCTUnwrap(cat.descriptor(named: "Charcoal"))
    picker.showPage(containing: charcoal.guid)
    XCTAssertEqual(picker.pageContaining(charcoal.guid), (48 + 37) / 12)
    picker.setExperimental(false, catalog: cat, selected: charcoal.guid)
    XCTAssertFalse(picker.isExperimental)
    XCTAssertEqual(picker.brushes.map(\.guid), cat.pickerBrushes.map(\.guid))
    XCTAssertEqual(picker.pageIndex, BrushPicker.defaultPageIndex)
    // Toggling on keeps the page of a selected standard brush and is a no-op when the mode is unchanged.
    let hull = try XCTUnwrap(cat.descriptor(named: "ShinyHull"))
    picker.setExperimental(true, catalog: cat, selected: hull.guid)
    XCTAssertTrue(picker.isExperimental)
    XCTAssertEqual(picker.pageIndex, 3)
    picker.goToPage(0)
    picker.setExperimental(true, catalog: cat, selected: hull.guid)
    XCTAssertEqual(picker.pageIndex, 0)
    // Opening on an experimental brush shows its page.
    XCTAssertEqual(BrushPicker(catalog: cat, experimental: true, selected: charcoal.guid).pageIndex, (48 + 37) / 12)
    // The standard picker does not list it: it opens on page 2.
    XCTAssertEqual(BrushPicker(catalog: cat, selected: charcoal.guid).pageIndex, BrushPicker.defaultPageIndex)
  }

  func testEveryExperimentalPickerBrushHasAnIconFile() throws {
    let cat = try BrushCatalog.bundled()
    for b in cat.experimentalPickerBrushes {
      let rel = try XCTUnwrap(b.iconPath, "\(b.name) has no icon")
      XCTAssertTrue(FileManager.default.fileExists(atPath: Self.resources.appendingPathComponent(rel).path), rel)
    }
  }

  func testEveryImportedTextureExists() throws {
    let cat = try BrushCatalog.bundled()
    for b in cat.brushes {
      for (slot, rel) in b.material.textures {
        XCTAssertTrue(FileManager.default.fileExists(atPath: Self.resources.appendingPathComponent(rel).path),
                      "\(b.name) missing \(slot) at \(rel)")
      }
    }
  }

  // MARK: Geometry classes

  /// Every stroke class the importer emits now has a typed config (and a StrokeKit port); only classes BrushKit has
  /// never heard of, and the Blocks/Pbr/Environment import materials, stay `.unsupported`.
  func testEveryGeometryClassDecodesToATypedConfig() throws {
    let cat = try BrushCatalog.bundled()
    let notStrokes: Set<String> = ["BlocksGem", "BlocksGlass", "BlocksBasic", "EnvironmentDiffuse", "EnvironmentDiffuseLightMap",
                                   "PbrTemplate", "PbrTransparentTemplate"]
    for b in cat.brushes {
      XCTAssertEqual(b.hasTypedGeometry, !notStrokes.contains(b.name), "\(b.name) (\(b.geometry.class ?? "nil"))")
    }
    let expected: [(String, String)] = [
      ("SquarePaper", "SquareBrush"), ("ThickGeometry", "ThickGeometryBrush"), ("Slice", "SliceBrush"),
      ("Braid3", "PlaitBrush"), ("Snowflake", "SnowflakeBrush"), ("CandyCane", "CandyCane"),
      ("HolidayTree", "HolidayTree"), ("3D Printing Brush", "Square3DPrintBrush"),
    ]
    for (name, cls) in expected {
      let b = try XCTUnwrap(cat.descriptor(named: name), name)
      XCTAssertEqual(b.geometry.class, cls, name)
      XCTAssertTrue(b.hasTypedGeometry, name)
      if case .unsupported = b.geometryConfig { XCTFail("\(name) still unsupported") }
    }
    // Unknown and missing class names never trap.
    XCTAssertEqual(GeometryConfig(className: "FutureBrush", params: [:]), .unsupported(className: "FutureBrush"))
    XCTAssertEqual(GeometryConfig(className: nil, params: [:]), .unsupported(className: "nil"))
    // Nothing in either picker is "coming soon" any more.
    XCTAssertTrue(cat.experimentalPickerBrushes.allSatisfy(\.hasTypedGeometry))
    XCTAssertTrue(cat.pickerBrushes.allSatisfy(\.hasTypedGeometry))
  }

  func testSquareSliceThickAndPrintConfigs() throws {
    let cat = try BrushCatalog.bundled()
    XCTAssertEqual(try XCTUnwrap(cat.descriptor(named: "SquarePaper")).geometryConfig, .square)
    XCTAssertEqual(try XCTUnwrap(cat.descriptor(named: "Slice")).geometryConfig, .slice)
    var thick = GeometryConfig.ThickGeometry()
    thick.textureEdgeChop = 0.1
    thick.uvStyle = .distance
    XCTAssertEqual(try XCTUnwrap(cat.descriptor(named: "ThickGeometry")).geometryConfig, .thickGeometry(thick))
    XCTAssertEqual(try XCTUnwrap(cat.descriptor(named: "3D Printing Brush")).geometryConfig,
                   .square3DPrint(debugShowSurfaceOrientation: false))
    // Defaults when the prefab does not serialize the field.
    XCTAssertEqual(GeometryConfig(className: "ThickGeometryBrush", params: [:]), .thickGeometry(GeometryConfig.ThickGeometry()))
    XCTAssertEqual(GeometryConfig(className: "Square3DPrintBrush", params: [:]), .square3DPrint(debugShowSurfaceOrientation: false))
    XCTAssertEqual(GeometryConfig(className: "SquareBrush", params: [:]), .square)
    XCTAssertEqual(GeometryConfig(className: "SliceBrush", params: [:]), .slice)
  }

  func testParentBrushConfigsDecodeReferencesColoursAndDefaults() throws {
    let cat = try BrushCatalog.bundled()
    let icing = try XCTUnwrap(cat.descriptor(named: "Icing")).guid
    let lightWire = try XCTUnwrap(cat.descriptor(named: "LightWire")).guid

    guard case .plait(let plait) = try XCTUnwrap(cat.descriptor(named: "Braid3")).geometryConfig else { return XCTFail("plait") }
    XCTAssertEqual(plait.baseBrush, icing)
    XCTAssertEqual(plait.numStrands, 5)
    XCTAssertEqual(plait.recursionLimit, 0)
    XCTAssertEqual(plait.childScaleFineTune, 1.2, accuracy: 1e-6)
    XCTAssertEqual(plait.cyclesPerMeterAtUnitSize, 3)
    XCTAssertEqual(plait.rotationsPerCycle, 0)
    XCTAssertEqual(plait.colors.count, 5)
    // Color32 is serialized as rgba = r | g << 8 | b << 16 | a << 24: every alpha is 255.
    XCTAssertTrue(plait.colors.allSatisfy { $0.w == 255 })
    let raw = try XCTUnwrap(try XCTUnwrap(cat.descriptor(named: "Braid3")).geometry.params["m_colors"]?.list?[0].object?["rgba"]?.double)
    let rgba = UInt32(raw)
    XCTAssertEqual(plait.colors[0], SIMD4<UInt8>(UInt8(rgba & 0xff), UInt8((rgba >> 8) & 0xff), UInt8((rgba >> 16) & 0xff), 255))

    guard case .snowflake(let flake) = try XCTUnwrap(cat.descriptor(named: "Snowflake")).geometryConfig else { return XCTFail("snowflake") }
    XCTAssertEqual(flake.baseBrush, icing)
    XCTAssertEqual(flake.saturationDelta, 0.1, accuracy: 1e-6)
    XCTAssertEqual(flake.hueDeltaPct, 0.2, accuracy: 1e-6)
    XCTAssertEqual(flake.numRotations, 6)

    guard case .candyCane(let cane) = try XCTUnwrap(cat.descriptor(named: "CandyCane")).geometryConfig else { return XCTFail("cane") }
    XCTAssertEqual(cane.numGrossParents, 5)
    XCTAssertEqual(cane.caneBrushes, [icing])
    XCTAssertEqual(cane.caneColors, [SIMD4(255, 30, 30, 255), SIMD4(230, 200, 200, 255), SIMD4(20, 180, 20, 255)])
    XCTAssertEqual(cane.grossRotationsPerRadian, 0.1, accuracy: 1e-6)
    XCTAssertEqual(cane.fineRotationsPerRadian, -0.01, accuracy: 1e-6)
    XCTAssertEqual(cane.caneGrossRadiusPct, 0.425, accuracy: 1e-6)
    XCTAssertEqual(cane.caneFineRadiusPct, 0.075, accuracy: 1e-6)
    XCTAssertEqual(cane.strandSizePercent, 0.5, accuracy: 1e-6)

    guard case .holidayTree(let tree) = try XCTUnwrap(cat.descriptor(named: "HolidayTree")).geometryConfig else { return XCTFail("tree") }
    XCTAssertEqual(tree.trunkBrush, icing)
    XCTAssertEqual(tree.branchBrush, icing)
    XCTAssertEqual(tree.frondBrush, icing)
    XCTAssertEqual(tree.decoBrush, lightWire)
    XCTAssertEqual(tree.trunkColor.x, 0.27205884, accuracy: 1e-6)
    XCTAssertEqual(tree.branchColor.y, 0.40349004, accuracy: 1e-6)
    XCTAssertEqual(tree.frondColor.z, 0.20490701, accuracy: 1e-6)
    XCTAssertEqual(tree.trunkColor.w, 1)
    XCTAssertEqual(tree.branchRelativeSize, 0.4, accuracy: 1e-6)
    XCTAssertEqual(tree.branchFrequency, 0.3, accuracy: 1e-6)
    XCTAssertEqual(tree.branchScale, 0.7, accuracy: 1e-6)
    XCTAssertEqual(tree.frondRelativeSize, 0.4, accuracy: 1e-6)
    XCTAssertEqual(tree.frondFrequency, 0.4, accuracy: 1e-6)
    XCTAssertEqual(tree.frondScale, 0.7, accuracy: 1e-6)
    XCTAssertEqual(tree.decoTwist, 1800)
    XCTAssertEqual(tree.decoOffset, SIMD3<Float>(0.1, 0, 0))

    // Fields the prefab leaves out take the C# initializers.
    guard case .plait(let p0) = GeometryConfig(className: "PlaitBrush", params: [:]) else { return XCTFail() }
    XCTAssertEqual(p0.numStrands, 3)
    XCTAssertNil(p0.baseBrush)
    XCTAssertEqual(p0.colors, [SIMD4(255, 30, 30, 255), SIMD4(230, 200, 200, 255), SIMD4(20, 180, 20, 255)])
    guard case .holidayTree(let t0) = GeometryConfig(className: "HolidayTree", params: [:]) else { return XCTFail() }
    XCTAssertEqual(t0.decoTwist, 1800)
    XCTAssertEqual(t0.decoOffset, SIMD3<Float>(0.1, 0, 0))
    XCTAssertNil(t0.trunkBrush)
    guard case .snowflake(let s0) = GeometryConfig(className: "SnowflakeBrush", params: [:]) else { return XCTFail() }
    XCTAssertEqual(s0.numRotations, 6)
    // The parent family flag.
    XCTAssertTrue(GeometryConfig.plait(p0).isParentBrush)
    XCTAssertFalse(GeometryConfig.square.isParentBrush)
    XCTAssertFalse(GeometryConfig.tube(GeometryConfig.Tube()).isParentBrush)
  }

  func testColor32AndColorAndVectorParamShapes() {
    func obj(_ d: [String: Double]) -> ParamValue { .object(d.mapValues { .number($0) }) }
    // Unity serializes Color32 as one packed uint: r in the low byte.
    XCTAssertEqual(GeometryConfig.color32(obj(["serializedVersion": 2, "rgba": 4280164095])), SIMD4<UInt8>(255, 30, 30, 255))
    XCTAssertEqual(GeometryConfig.color32(obj(["rgba": 0x80402010])), SIMD4<UInt8>(0x10, 0x20, 0x40, 0x80))
    XCTAssertNil(GeometryConfig.color32(.number(1)))
    XCTAssertNil(GeometryConfig.color32(obj(["rgba": -1])))
    XCTAssertEqual(GeometryConfig.color(obj(["r": 0.5, "g": 0.25, "b": 1, "a": 1])), SIMD4<Float>(0.5, 0.25, 1, 1))
    XCTAssertNil(GeometryConfig.color(.string("x")))
    XCTAssertEqual(GeometryConfig.vector3(obj(["x": 1, "y": 2, "z": 3])), SIMD3<Float>(1, 2, 3))
    XCTAssertEqual(GeometryConfig.vector3(obj(["x": 1])), SIMD3<Float>(1, 0, 0))
    XCTAssertEqual(GeometryConfig.guid(.string("2f212815-f4d3-c1a4-681a-feeaf9c6dc37")),
                   UUID(uuidString: "2f212815-f4d3-c1a4-681a-feeaf9c6dc37"))
    XCTAssertNil(GeometryConfig.guid(.string("not a guid")))
    XCTAssertNil(GeometryConfig.guid(nil))
  }

  func testParentBrushParamsDecodeWithTheirListsAndReferences() throws {
    let cat = try BrushCatalog.bundled()
    let icing = try XCTUnwrap(cat.descriptor(named: "Icing"))
    let lightWire = try XCTUnwrap(cat.descriptor(named: "LightWire"))

    let cane = try XCTUnwrap(cat.descriptor(named: "CandyCane")).geometry.params
    XCTAssertEqual(cane["m_numGrossParents"]?.int, 5)
    XCTAssertEqual(cane["m_caneGrossRadiusPct"]?.float ?? 0, 0.425, accuracy: 1e-6)
    XCTAssertEqual(cane["m_caneBrushes"]?.list?.compactMap(\.stringValue).compactMap(UUID.init(uuidString:)), [icing.guid])
    let caneColors = try XCTUnwrap(cane["kCaneColors"]?.list)
    XCTAssertEqual(caneColors.count, 3)
    XCTAssertEqual(caneColors[0].object?["rgba"]?.double, 4280164095)

    let tree = try XCTUnwrap(cat.descriptor(named: "HolidayTree")).geometry.params
    XCTAssertEqual(tree["m_trunkBrush"]?.stringValue.flatMap(UUID.init(uuidString:)), icing.guid)
    XCTAssertEqual(tree["m_decoBrush"]?.stringValue.flatMap(UUID.init(uuidString:)), lightWire.guid)
    XCTAssertEqual(tree["m_trunkColor"]?.object?["r"]?.float ?? 0, 0.27205884, accuracy: 1e-6)
    XCTAssertEqual(tree["m_decoOffset"]?.object?["x"]?.float ?? 0, 0.1, accuracy: 1e-6)
    XCTAssertEqual(tree["m_decoTwist"]?.int, 1800)

    let plait = try XCTUnwrap(cat.descriptor(named: "Braid3")).geometry.params
    XCTAssertEqual(plait["m_baseBrush"]?.stringValue.flatMap(UUID.init(uuidString:)), icing.guid)
    XCTAssertEqual(plait["m_numStrands"]?.int, 5)
    XCTAssertEqual(plait["m_colors"]?.list?.count, 5)

    let flake = try XCTUnwrap(cat.descriptor(named: "Snowflake")).geometry.params
    XCTAssertEqual(flake["m_numRotations"]?.int, 6)
    XCTAssertEqual(flake["m_baseBrush"]?.stringValue.flatMap(UUID.init(uuidString:)), icing.guid)
  }

  func testParamValueRoundTripsEveryShape() throws {
    let v: [String: ParamValue] = [
      "n": .number(1.5), "s": .string("x"), "l": .list([.number(1), .string("a"), .list([])]),
      "o": .object(["r": .number(0.25), "nested": .object(["k": .string("v")])]),
    ]
    let data = try JSONEncoder().encode(v)
    XCTAssertEqual(try JSONDecoder().decode([String: ParamValue].self, from: data), v)
    XCTAssertThrowsError(try JSONDecoder().decode([String: ParamValue].self, from: Data(#"{"a": null}"#.utf8)))
  }

  // MARK: Experimental brushes that are supported

  func testTypedExperimentalGeometryKeepsItsParams() throws {
    let cat = try BrushCatalog.bundled()
    guard case .tube(let muscle) = try XCTUnwrap(cat.descriptor(named: "Muscle")).geometryConfig else { return XCTFail() }
    XCTAssertEqual(muscle.shapeModifier, .sin)
    XCTAssertEqual(muscle.capAspect, 0, accuracy: 1e-6)
    XCTAssertEqual(muscle.taperScalar, 0.1, accuracy: 1e-6)
    guard case .tube(let rain) = try XCTUnwrap(cat.descriptor(named: "Rain")).geometryConfig else { return XCTFail() }
    XCTAssertEqual(rain.pointsInClosedCircle, 6)
    XCTAssertFalse(rain.endCaps)
    XCTAssertTrue(rain.hardEdges)
    XCTAssertEqual(rain.breakAngleMultiplier, 8, accuracy: 1e-6)
    guard case .hull(let smooth) = try XCTUnwrap(cat.descriptor(named: "SmoothHull")).geometryConfig else { return XCTFail() }
    XCTAssertFalse(smooth.faceted)
    XCTAssertEqual(try XCTUnwrap(cat.descriptor(named: "Rising Bubbles")).geometryConfig, .geniusParticles)
    XCTAssertEqual(try XCTUnwrap(cat.descriptor(named: "Leaves2")).geometryConfig, .spray)
    XCTAssertEqual(try XCTUnwrap(cat.descriptor(named: "InkGeometry")).geometryConfig,
                   .flat(uvStyle: .stretch, offsetInTexcoord1: false))
  }

  // MARK: Materials

  func testNewTextureSlotsKeepTheirUnityNames() throws {
    let cat = try BrushCatalog.bundled()
    let x = cat.brushes.filter { $0.folder == "X" }
    let slots = Set(x.flatMap { $0.material.textures.keys })
    for s in ["MainTex", "BumpMap", "AlphaMask", "SpecGlossMap", "SpecTex", "SecondaryTex", "DisplaceTex", "Side", "Icon"] {
      XCTAssertTrue(slots.contains(s), s)
    }
    XCTAssertTrue(slots.allSatisfy { !$0.hasPrefix("_") })
    XCTAssertEqual(Set(try XCTUnwrap(cat.descriptor(named: "Lacewing")).material.textures.keys),
                   ["MainTex", "BumpMap", "SpecGlossMap", "SpecTex", "Icon"])
    XCTAssertNotNil(try XCTUnwrap(cat.descriptor(named: "LeakyPen")).material.textures["SecondaryTex"])
    XCTAssertNotNil(try XCTUnwrap(cat.descriptor(named: "Fire2")).material.textures["DisplaceTex"])
    XCTAssertNotNil(try XCTUnwrap(cat.descriptor(named: "SmoothHull")).material.textures["Side"])
  }

  func testNewShadersAreRecordedAndAMissingOneIsNil() throws {
    let cat = try BrushCatalog.bundled()
    let expected: [String: String] = [
      "BubbleWand": "Brush/Special/BubbleWand", "Digital": "Brush/Special/Digital", "Drafting": "Brush/Special/Drafting",
      "Fairy": "Brush/Special/Fairy", "Fire2": "Brush/Special/Fire2", "KeijiroTube": "Brush/Special/KeijiroTube",
      "Lacewing": "Brush/Special/Lacewing", "LeakyPen": "Brush/Special/LeakyPen",
      "Lofted (Hue Shift)": "Brush/LoftedHueShift", "Marbled Rainbow": "Brush/Special/MarbledRainbow",
      "MylarTube": "Brush/Special/MylarTube", "Race": "Brush/Special/Race", "Rain": "Brush/Special/Rain",
      "Rising Bubbles": "Brush/Particle/RisingBubbles", "Slice": "Brush/Special/Slice", "Space": "Brush/Special/Space",
      "Sparks": "Brush/Special/Sparks", "TaperedHueShift": "Brush/Special/TaperedHueShift", "Wind": "Brush/Special/Wind",
    ]
    for (name, shader) in expected {
      XCTAssertEqual(try XCTUnwrap(cat.descriptor(named: name), name).material.shader, shader, name)
    }
    // TubeUnlit's material has no shader in the checkout: recorded as nil, the brush is still catalogued.
    let unlit = try XCTUnwrap(cat.descriptor(named: "TubeUnlit"))
    XCTAssertNil(unlit.material.shader)
    XCTAssertEqual(unlit.geometryConfig, GeometryConfig(className: "TubeBrush", params: unlit.geometry.params))
    XCTAssertEqual(try XCTUnwrap(cat.descriptor(named: "Fire2")).blendMode, .additive)
  }

  // MARK: Supersede chain

  func testSupersedeChainResolvesExperimentalDescriptors() throws {
    let cat = try BrushCatalog.bundled()
    let gouache = uuid("1b897b7e-9b76-425a-b031-a867c48df409")
    let singleSided = uuid("4465b5ef-3605-bec4-2b3e-6b04508ddb6b")
    let newer = try XCTUnwrap(cat.descriptor(for: gouache))
    XCTAssertEqual(newer.supersedes, singleSided)
    XCTAssertTrue(newer.looksIdentical)
    XCTAssertEqual(newer.experimentalGuiOrder, 0, "the double-sided Gouache is the listed one")
    let older = try XCTUnwrap(cat.descriptor(for: singleSided))
    XCTAssertEqual(older.name, "Gouache")
    XCTAssertNil(older.experimentalGuiOrder)
    XCTAssertEqual(cat.resolveForLoad(singleSided), gouache)
    XCTAssertEqual(cat.resolveForSave(gouache), singleSided)
    // Existing chains still resolve.
    let ink = uuid("f5c336cf-5108-4b40-ade9-c687504385ab")
    let inkSingleSided = uuid("c0012095-3ffd-4040-8ee1-fc180d346eaa")
    XCTAssertEqual(cat.resolveForLoad(inkSingleSided), ink)
    XCTAssertEqual(cat.resolveForSave(ink), inkSingleSided)
    // An experimental brush that supersedes nothing resolves to itself.
    let charcoal = try XCTUnwrap(cat.descriptor(named: "Charcoal")).guid
    XCTAssertEqual(cat.resolveForLoad(charcoal), charcoal)
    XCTAssertEqual(cat.resolveForSave(charcoal), charcoal)
  }
}
