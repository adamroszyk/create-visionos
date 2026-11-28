// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.

import XCTest
@testable import BrushKit

final class EnvironmentPickerTests: XCTestCase {
  func testPickerOffersTheTwelveShippedEnvironmentsInManifestOrder() throws {
    let all = try EnvironmentCatalog.bundled()
    let picker = EnvironmentCatalog.pickerPresets(from: all)
    XCTAssertEqual(picker.map(\.name), EnvironmentCatalog.pickerNames)
    XCTAssertEqual(picker.count, 12)
    XCTAssertEqual(picker.first?.guid, EnvironmentCatalog.standardGuid, "Standard is first and the default")
    XCTAssertEqual(Set(picker.map(\.guid)).count, 12, "GUIDs are unique")
  }

  func testUnofferedPresetsAreLoadableButNotSelectable() throws {
    let all = try EnvironmentCatalog.bundled()
    for name in ["Hot", "NoLights", "Example"] {
      let preset = try XCTUnwrap(all.first { $0.name == name })
      XCTAssertFalse(EnvironmentCatalog.pickerNames.contains(name))
      XCTAssertNil(EnvironmentCatalog.selectablePreset(guid: preset.guid, in: all), "\(name) is not in any manifest")
    }
    XCTAssertNil(EnvironmentCatalog.selectablePreset(guid: UUID(), in: all), "an unknown GUID keeps the current environment")
  }

  func testDisplayNamesAreTheReadableOnes() throws {
    let all = try EnvironmentCatalog.bundled()
    let dress = try XCTUnwrap(all.first { $0.name == "DressForm" })
    XCTAssertEqual(dress.displayName, "Dress Form")
    XCTAssertEqual(try XCTUnwrap(all.first { $0.name == "NightSky" }).displayName, "Night Sky")
    XCTAssertEqual(try XCTUnwrap(all.first { $0.name == "Pedestal" }).displayName, "Pedestal")
  }
}
