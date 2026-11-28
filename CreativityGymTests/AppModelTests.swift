// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.

import BrushKit
import StrokeKit
import XCTest
@testable import CreativityGym

@MainActor
final class AppModelTests: XCTestCase {
  /// A model with its own settings store, so the saved "Experimental brushes" setting of the simulator never leaks in.
  private func makeModel(experimental: Bool = false, defaults: UserDefaults? = nil) -> AppModel {
    let store: UserDefaults
    if let defaults {
      store = defaults
    } else {
      let suite = "plume.tests.\(UUID().uuidString)"
      store = UserDefaults(suiteName: suite)!
      addTeardownBlock { store.removePersistentDomain(forName: suite) }
    }
    if experimental { store.set(true, forKey: AppDefaults.experimentalBrushesKey) }
    return AppModel(defaults: store)
  }

  func testImmersionChoicesMapToRendererModes() {
    XCTAssertEqual(ImmersionChoice.allCases.count, 2)
    XCTAssertEqual(Set(ImmersionChoice.allCases.map { $0.mode.rawValue }).count, 2)
  }

  func testBundledSketchesAreDiscovered() {
    // The fixtures are copied into the app bundle by project.yml.
    XCTAssertFalse(BundledSketch.discover().isEmpty)
  }

  // MARK: Defaults (BRG-13, PAN-15)

  func testStartupStateIsLightHalfSizeAndTheDefaultBlue() throws {
    let model = makeModel()
    XCTAssertEqual(model.brush?.name, "Light")
    XCTAssertEqual(model.selectedBrush, BrushDefaults.brushGuid)
    XCTAssertEqual(model.size01, 0.5, accuracy: 1e-5)
    XCTAssertEqual(model.sizeAbsolute, 0.1125, accuracy: 1e-6)
    XCTAssertEqual(model.color.x, 0.2, accuracy: 1e-6)
    XCTAssertEqual(model.color.y, 0.2, accuracy: 1e-6)
    XCTAssertEqual(model.color.z, 0.902, accuracy: 1e-3)
    XCTAssertEqual(model.color.w, 1)
    XCTAssertEqual(model.picker.pageIndex, 1, "opens on page 2, which holds Light")
    // The render thread starts from the same state, with the absolute pointer-space size.
    let s = model.session.paintSettings.value
    XCTAssertEqual(s.brush, BrushDefaults.brushGuid)
    XCTAssertEqual(s.size, 0.1125, accuracy: 1e-6)
    XCTAssertEqual(s.color, model.color)
  }

  func testNewCanvasResetsBrushSizeColourAndPage() throws {
    let model = makeModel()
    let marker = try XCTUnwrap(model.brushes.first { $0.name == "Marker" })
    model.selectBrush(marker.guid)
    model.size01 = 0.9
    model.setColor(SIMD4(1, 0.25, 0.25, 1))
    model.picker.goToPage(3)
    XCTAssertNotEqual(model.selectedBrush, BrushDefaults.brushGuid)

    model.newCanvas()
    XCTAssertEqual(model.selectedBrush, BrushDefaults.brushGuid)
    XCTAssertEqual(model.size01, 0.5, accuracy: 1e-5)
    XCTAssertEqual(model.sizeAbsolute, 0.1125, accuracy: 1e-6)
    XCTAssertEqual(model.color.z, 0.902, accuracy: 1e-3)
    XCTAssertEqual(model.color.x, 0.2, accuracy: 1e-6)
    XCTAssertEqual(model.picker.pageIndex, 1)
    XCTAssertNil(model.selectedSketchID)
    let s = model.session.paintSettings.value
    XCTAssertEqual(s.brush, BrushDefaults.brushGuid)
    XCTAssertEqual(s.size, 0.1125, accuracy: 1e-6)
  }

  // MARK: Picker (BRG-15/16/17)

  func testPickerListsTheFortyEightTiltBrushBrushesInOrder() throws {
    let model = makeModel()
    XCTAssertEqual(model.brushes.count, 48)
    XCTAssertEqual(model.brushes.map(\.guiOrder), (0 ..< 48).map { $0 })
    XCTAssertEqual(model.brushes.prefix(4).map(\.displayName), ["Oil Paint", "Ink", "Thick Paint", "Wet Paint"])
    XCTAssertEqual(model.picker.brushes.map(\.guid), model.brushes.map(\.guid))
    let names = Set(model.brushes.map(\.name))
    XCTAssertTrue(names.isDisjoint(with: ["DotMarker", "Plasma", "Taffy"]))
    // Every picker brush can be painted by the renderer.
    for b in model.brushes { XCTAssertNotNil(b.geometryConfig.vertexFamily, b.name) }
  }

  // MARK: Experimental brushes

  func testTheExperimentalToggleSwitchesBetweenTheTwoPickerListsAndIsSaved() throws {
    let suite = "plume.tests.\(UUID().uuidString)"
    let store = try XCTUnwrap(UserDefaults(suiteName: suite))
    addTeardownBlock { store.removePersistentDomain(forName: suite) }
    let model = makeModel(defaults: store)
    XCTAssertFalse(model.experimentalBrushes)
    XCTAssertEqual(model.brushes.count, 48)
    XCTAssertFalse(model.picker.isExperimental)

    model.setExperimentalBrushes(true)
    XCTAssertTrue(model.experimentalBrushes)
    XCTAssertEqual(model.brushes.count, 99, "the 48 Tilt Brush brushes, then Manifest_Experimental")
    XCTAssertEqual(model.brushes.prefix(48).map(\.guid), model.catalog.pickerBrushes.map(\.guid))
    XCTAssertEqual(model.brushes[48].name, "Gouache")
    XCTAssertTrue(model.picker.isExperimental)
    XCTAssertEqual(model.picker.brushes.map(\.guid), model.brushes.map(\.guid))
    XCTAssertEqual(model.picker.pageCount, 9)
    XCTAssertEqual(model.picker.pageIndex, 1, "still on Light's page")
    XCTAssertEqual(model.selectedBrush, BrushDefaults.brushGuid)
    XCTAssertTrue(store.bool(forKey: AppDefaults.experimentalBrushesKey))

    // The setting is persisted: a new model with the same store starts in experimental mode.
    XCTAssertTrue(makeModel(defaults: store).experimentalBrushes)
    XCTAssertEqual(makeModel(defaults: store).brushes.count, 99)

    model.setExperimentalBrushes(false)
    XCTAssertEqual(model.brushes.count, 48)
    XCTAssertFalse(model.picker.isExperimental)
    XCTAssertFalse(store.bool(forKey: AppDefaults.experimentalBrushesKey))
    XCTAssertFalse(makeModel(defaults: store).experimentalBrushes)

    // A launch argument must not change the saved setting.
    model.setExperimentalBrushes(true, persist: false)
    XCTAssertTrue(model.experimentalBrushes)
    XCTAssertFalse(store.bool(forKey: AppDefaults.experimentalBrushesKey))
  }

  func testExperimentalBrushesAreSelectableWhenTheirGeometryIsPorted() throws {
    let model = makeModel(experimental: true)
    let charcoal = try XCTUnwrap(model.brushes.first { $0.name == "Charcoal" })
    XCTAssertTrue(charcoal.isInExperimentalManifest)
    XCTAssertTrue(model.isPaintable(charcoal))
    model.selectBrush(charcoal.guid)
    XCTAssertEqual(model.selectedBrush, charcoal.guid)
    XCTAssertEqual(model.session.paintSettings.value.brush, charcoal.guid)
    // Older hidden brushes the experimental manifest brings back are selectable too.
    let dot = try XCTUnwrap(model.catalog.descriptor(named: "DotMarker"))
    model.selectBrush(dot.guid)
    XCTAssertEqual(model.selectedBrush, dot.guid)
    for name in ["Rain", "Sparks", "Rising Bubbles", "Leaves2", "SmoothHull", "Fire2", "Lacewing"] {
      let b = try XCTUnwrap(model.brushes.first { $0.name == name }, name)
      XCTAssertTrue(model.isPaintable(b), name)
    }
  }

  func testEveryListedBrushHasAGeometryPortAndIsSelectable() throws {
    // SquarePaper, ThickGeometry, Braid3, Snowflake, CandyCane, HolidayTree and the 3D Printing Brush used to be
    // "Coming soon"; StrokeKit ports them all now (composite brushes spawn child brushes).
    let model = makeModel(experimental: true)
    XCTAssertEqual(model.brushes.count, 99)
    XCTAssertTrue(model.brushes.allSatisfy { model.isPaintable($0) }, "every brush of the experimental list paints")
    for name in ["SquarePaper", "ThickGeometry", "CandyCane", "HolidayTree", "Snowflake", "Braid3", "3D Printing Brush"] {
      let b = try XCTUnwrap(model.brushes.first { $0.name == name }, name)
      model.selectBrush(b.guid)
      XCTAssertEqual(model.selectedBrush, b.guid, "\(name) becomes the active brush")
    }
    let standard = makeModel()
    XCTAssertTrue(standard.brushes.allSatisfy { standard.isPaintable($0) }, "the 48 standard brushes all paint")
  }

  func testTurningExperimentalOffReplacesAnExperimentalBrushWithLight() throws {
    let model = makeModel(experimental: true)
    let charcoal = try XCTUnwrap(model.brushes.first { $0.name == "Charcoal" })
    model.selectBrush(charcoal.guid)
    model.size01 = 0.8
    model.picker.showPage(containing: charcoal.guid)
    XCTAssertEqual(model.picker.pageIndex, (48 + 37) / 12)
    model.setExperimentalBrushes(false)
    XCTAssertEqual(model.selectedBrush, BrushDefaults.brushGuid)
    XCTAssertEqual(model.session.paintSettings.value.brush, BrushDefaults.brushGuid)
    XCTAssertEqual(model.brush?.name, "Light")
    XCTAssertEqual(model.picker.pageIndex, 1)
    XCTAssertEqual(model.brushes.count, 48)
    // A standard brush stays selected, and its page stays shown, when the mode changes.
    let hull = try XCTUnwrap(model.brushes.first { $0.name == "ShinyHull" })
    model.selectBrush(hull.guid)
    model.setExperimentalBrushes(true)
    XCTAssertEqual(model.selectedBrush, hull.guid)
    XCTAssertEqual(model.picker.pageIndex, 3)
  }

  func testEveryExperimentalPickerBrushIconIsBundled() throws {
    let model = makeModel(experimental: true)
    XCTAssertEqual(model.brushes.count, 99)
    for b in model.brushes {
      let image = try XCTUnwrap(BrushIcons.image(for: b), "no icon bundled for \(b.name)")
      XCTAssertGreaterThan(image.size.width, 0, b.name)
    }
  }

  func testEveryPickerBrushIconIsBundled() throws {
    let model = makeModel()
    for b in model.brushes {
      let image = try XCTUnwrap(BrushIcons.image(for: b), "no icon bundled for \(b.name)")
      XCTAssertGreaterThan(image.size.width, 0, b.name)
    }
  }

  // MARK: Size (BRG-03/04, PAN-39, TIN-12)

  func testSizeIsCarriedAcrossBrushChangesInAbsoluteUnits() throws {
    let model = makeModel()
    let marker = try XCTUnwrap(model.brushes.first { $0.name == "Marker" })
    let light = try XCTUnwrap(model.brushes.first { $0.name == "Light" })
    model.selectBrush(marker.guid)
    // Light's 0.1125 is inside Marker's range (0.05 to 3): carried over, so the slider moves instead.
    XCTAssertEqual(model.sizeAbsolute, 0.1125, accuracy: 1e-6)
    XCTAssertEqual(Float(model.size01), BrushSize01.value(forSize: 0.1125, range: marker.sizeRange), accuracy: 1e-5)
    model.size01 = 0.935  // a fat Marker stroke, 2.67 units
    XCTAssertEqual(model.sizeAbsolute, 2.66996, accuracy: 1e-4)
    XCTAssertEqual(model.session.paintSettings.value.size, 2.66996, accuracy: 1e-4)
    model.selectBrush(light.guid)
    XCTAssertEqual(model.sizeAbsolute, 0.2, accuracy: 1e-7, "clamped to Light's maximum, not rescaled by the ratio of ranges")
    XCTAssertEqual(model.session.paintSettings.value.size, 0.2, accuracy: 1e-7)
    model.selectBrush(marker.guid)
    XCTAssertEqual(model.sizeAbsolute, 0.2, accuracy: 1e-7, "the clamped size is the one remembered")
  }

  func testSelectingTheActiveBrushOrAnUnknownOneChangesNothing() throws {
    let model = makeModel()
    model.size01 = 0.8
    let size = model.sizeAbsolute
    model.selectBrush(BrushDefaults.brushGuid)
    XCTAssertEqual(model.sizeAbsolute, size)
    model.selectBrush(UUID())
    XCTAssertEqual(model.selectedBrush, BrushDefaults.brushGuid)
    // A compat brush is not selectable from the app.
    let dot = try XCTUnwrap(model.catalog.descriptor(named: "DotMarker"))
    model.selectBrush(dot.guid)
    XCTAssertEqual(model.selectedBrush, BrushDefaults.brushGuid)
  }

  // MARK: Colour limits (PAN-07)

  func testChosenColoursRespectTheBrushLimits() throws {
    let model = makeModel()  // Light: luminance min 0.04
    model.setColor(SIMD4(0, 0, 0, 1))
    XCTAssertEqual(model.color.x, 0.04, accuracy: 1e-5)
    XCTAssertEqual(model.color.w, 1)
    XCTAssertEqual(model.session.paintSettings.value.color, model.color)
    let marker = try XCTUnwrap(model.brushes.first { $0.name == "Marker" })
    model.selectBrush(marker.guid)
    model.setColor(SIMD4(0, 0, 0, 1))
    XCTAssertEqual(model.color, SIMD4(0, 0, 0, 1), "Marker has no limit")
    // Hypercolor also caps saturation at 0.98: a pure red pick lands on the rim.
    let hyper = try XCTUnwrap(model.brushes.first { $0.name == "Hypercolor" })
    model.selectBrush(hyper.guid)
    XCTAssertEqual(model.color.x, 0.04, accuracy: 1e-5, "black from Marker is lifted by the new brush")
    model.setColor(SIMD4(1, 0, 0, 1))
    XCTAssertEqual(model.color.x, 0.99, accuracy: 1e-5)
    XCTAssertEqual(model.color.y, 0.01, accuracy: 1e-5)
  }

  func testBrushChangeKeepsAnOverSaturatedColour() throws {
    // BrushColorController re-clamps luminance only: red survives a switch to a 0.98 saturation brush.
    let model = makeModel()
    let marker = try XCTUnwrap(model.brushes.first { $0.name == "Marker" })
    model.selectBrush(marker.guid)
    model.setColor(SIMD4(1, 0, 0, 1))
    let hyper = try XCTUnwrap(model.brushes.first { $0.name == "Hypercolor" })
    model.selectBrush(hyper.guid)
    XCTAssertEqual(model.color, SIMD4(1, 0, 0, 1))
  }

  // MARK: Privacy strings (PNL-45, ENV-65)

  func testPrivacyManifestIsBundledAndDeclaresExactlyTheAPIsTheAppUses() throws {
    let url = try XCTUnwrap(Bundle(for: AppModel.self).url(forResource: "PrivacyInfo", withExtension: "xcprivacy"))
    let plist = try XCTUnwrap(PropertyListSerialization.propertyList(from: Data(contentsOf: url), format: nil) as? [String: Any])
    XCTAssertEqual(plist["NSPrivacyTracking"] as? Bool, false)
    XCTAssertEqual((plist["NSPrivacyCollectedDataTypes"] as? [Any])?.count, 0)
    let apis = try XCTUnwrap(plist["NSPrivacyAccessedAPITypes"] as? [[String: Any]])
    var reasons: [String: [String]] = [:]
    for api in apis {
      reasons[try XCTUnwrap(api["NSPrivacyAccessedAPIType"] as? String)] = api["NSPrivacyAccessedAPITypeReasons"] as? [String]
    }
    // UserDefaults (settings), file timestamps (the Sketchbook lists sketches by date) and free disk space (a save
    // checks there is room first), all for files in the app's own container.
    XCTAssertEqual(reasons, [
      "NSPrivacyAccessedAPICategoryUserDefaults": ["CA92.1"],
      "NSPrivacyAccessedAPICategoryFileTimestamp": ["C617.1"],
      "NSPrivacyAccessedAPICategoryDiskSpace": ["E174.1"],
    ])
  }

  func testNoMicrophoneUsageStringIsDeclared() {
    let info = Bundle(for: AppModel.self).infoDictionary ?? [:]
    XCTAssertNil(info["NSMicrophoneUsageDescription"])
    XCTAssertNotNil(info["NSHandsTrackingUsageDescription"])
    XCTAssertNotNil(info["NSWorldSensingUsageDescription"])
  }
}
