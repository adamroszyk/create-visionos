// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.

import XCTest
@testable import BrushKit

final class BrushPickerTests: XCTestCase {
  /// Assets/Manifest.asset `Brushes` order, as `m_Description` labels (c5fb867).
  private let expectedLabels = [
    "Oil Paint", "Ink", "Thick Paint", "Wet Paint", "Marker", "Tapered Marker", "Pinched Marker", "Highlighter",
    "Flat", "Tapered Flat", "Pinched Flat", "Soft Highlighter",
    "Light", "Fire", "Embers", "Smoke", "Snow", "Rainbow", "Stars", "Velvet Ink", "Waveform", "Splatter",
    "Duct Tape", "Paper",
    "Coarse Bristles", "Dr. Wigglez", "Electricity", "Streamers", "Hypercolor", "Bubbles", "Neon Pulse",
    "Cel Vinyl", "Hyper Grid", "Light Wire", "Chromatic Wave", "Dots",
    "Petal", "Icing", "Toon", "Wire", "Spikes", "Lofted", "Disco", "Comet", "Shiny Hull", "Matte Hull",
    "Unlit Hull", "Diamond",
  ]

  func testPickerHasTheFortyEightManifestBrushesInManifestOrder() throws {
    let cat = try BrushCatalog.bundled()
    let picker = cat.pickerBrushes
    XCTAssertEqual(picker.count, 48)
    XCTAssertEqual(picker.map(\.displayName), expectedLabels)
    XCTAssertEqual(picker.map { $0.guiOrder }, Array(0 ..< 48))
    // The first twelve, by durable name, as the 04 report lists them.
    XCTAssertEqual(picker.prefix(7).map(\.name),
                   ["OilPaint", "Ink", "ThickPaint", "WetPaint", "Marker", "TaperedMarker", "DoubleTaperedMarker"])
    XCTAssertEqual(Set(picker.map(\.guid)).count, 48)
    XCTAssertTrue(picker.allSatisfy { !$0.hiddenInGui && !$0.compatOnly && !$0.experimental })
  }

  func testCompatBrushesAreNotInThePicker() throws {
    let cat = try BrushCatalog.bundled()
    let names = Set(cat.pickerBrushes.map(\.name))
    for hidden in ["DotMarker", "Plasma", "Taffy", "FlatDeprecated", "TaperedMarker_Flat"] {
      XCTAssertFalse(names.contains(hidden), hidden)
      let d = try XCTUnwrap(cat.descriptor(named: hidden), hidden)
      XCTAssertTrue(d.hiddenInGui, hidden)
      XCTAssertTrue(d.compatOnly, hidden)
      XCTAssertNil(d.guiOrder, hidden)
    }
    // Superseded older versions are hidden too, but not listed as compat-only brushes.
    let inkSingleSided = try XCTUnwrap(cat.descriptor(for: UUID(uuidString: "c0012095-3ffd-4040-8ee1-fc180d346eaa")!))
    XCTAssertTrue(inkSingleSided.hiddenInGui)
    XCTAssertFalse(cat.pickerBrushes.contains { $0.guid == inkSingleSided.guid })
    // The importer data shows no Blocks, Environment or Pbr descriptors either.
    XCTAssertTrue(cat.pickerBrushes.allSatisfy { if case .unsupported = $0.geometryConfig { return false }; return true })
  }

  func testDisplayNamesAreDescriptionsNotDurableNames() throws {
    let cat = try BrushCatalog.bundled()
    XCTAssertEqual(cat.descriptor(named: "DoubleTaperedMarker")?.displayName, "Pinched Marker")
    XCTAssertEqual(cat.descriptor(named: "WigglyGraphite")?.displayName, "Dr. Wigglez")
    XCTAssertEqual(cat.descriptor(named: "DiamondHull")?.displayName, "Diamond")
    XCTAssertEqual(cat.descriptor(named: "NeonPulse")?.displayName, "Neon Pulse")
    // Blocks brushes carry no description: fall back to the durable name.
    XCTAssertEqual(cat.descriptor(named: "BlocksBasic")?.displayName, "BlocksBasic")
  }

  func testEveryPickerBrushHasAnIconFile() throws {
    let cat = try BrushCatalog.bundled()
    let resources = URL(fileURLWithPath: #filePath)
      .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
      .deletingLastPathComponent().deletingLastPathComponent()
      .appendingPathComponent("Resources/Brushes")
    for b in cat.pickerBrushes {
      let rel = try XCTUnwrap(b.iconPath, "\(b.name) has no icon")
      XCTAssertTrue(rel.hasSuffix("/icon.png"), rel)
      XCTAssertTrue(FileManager.default.fileExists(atPath: resources.appendingPathComponent(rel).path), rel)
    }
  }

  // MARK: Paging

  func testLightIsOnPageTwoOfAFourByThreeGrid() throws {
    let cat = try BrushCatalog.bundled()
    var picker = BrushPicker(brushes: cat.pickerBrushes, selected: BrushDefaults.brushGuid)
    XCTAssertEqual(BrushPicker.columns, 4)
    XCTAssertEqual(BrushPicker.rows, 3)
    XCTAssertEqual(BrushPicker.pageSize, 12)
    XCTAssertEqual(picker.pageCount, 4)
    XCTAssertEqual(picker.pageContaining(BrushDefaults.brushGuid), 1)
    XCTAssertEqual(picker.pageIndex, 1, "opens on the page that holds the selected brush: page 2")
    XCTAssertEqual(picker.currentPage.first?.name, "Light")
    XCTAssertEqual(picker.currentPage.count, 12)
    XCTAssertEqual(picker.currentRows.map(\.count), [4, 4, 4])
    XCTAssertEqual(picker.currentRows[0].map(\.displayName), ["Light", "Fire", "Embers", "Smoke"])
    XCTAssertTrue(picker.canGoPrevious)
    XCTAssertTrue(picker.canGoNext)
    // Walk to both ends: no wrap, buttons disappear at the ends (BrushGrid.RefreshNavigationButtons).
    XCTAssertTrue(picker.nextPage()); XCTAssertTrue(picker.nextPage())
    XCTAssertEqual(picker.pageIndex, 3)
    XCTAssertFalse(picker.canGoNext)
    XCTAssertFalse(picker.nextPage())
    XCTAssertEqual(picker.currentPage.last?.displayName, "Diamond")
    picker.goToPage(-5)
    XCTAssertEqual(picker.pageIndex, 0)
    XCTAssertFalse(picker.canGoPrevious)
    XCTAssertFalse(picker.previousPage())
    XCTAssertEqual(picker.currentPage.first?.displayName, "Oil Paint")
    picker.goToPage(99)
    XCTAssertEqual(picker.pageIndex, 3)
  }

  func testPagesPartitionThePickerList() throws {
    let cat = try BrushCatalog.bundled()
    let picker = BrushPicker(brushes: cat.pickerBrushes)
    XCTAssertEqual(picker.pageIndex, BrushPicker.defaultPageIndex)
    let flat = (0 ..< picker.pageCount).flatMap { picker.page($0) }
    XCTAssertEqual(flat.map(\.guid), cat.pickerBrushes.map(\.guid))
    XCTAssertTrue(picker.page(-1).isEmpty)
    XCTAssertTrue(picker.page(4).isEmpty)
  }

  func testOpensOnTheSelectedBrushPageAndCanReset() throws {
    let cat = try BrushCatalog.bundled()
    var picker = BrushPicker(brushes: cat.pickerBrushes)
    let hull = try XCTUnwrap(cat.descriptor(named: "ShinyHull"))
    XCTAssertEqual(BrushPicker(brushes: cat.pickerBrushes, selected: hull.guid).pageIndex, 3)
    let marker = try XCTUnwrap(cat.descriptor(named: "Marker"))
    picker.showPage(containing: marker.guid)
    XCTAssertEqual(picker.pageIndex, 0)
    picker.showPage(containing: UUID())  // unlisted brush: stays
    XCTAssertEqual(picker.pageIndex, 0)
    picker.resetToDefaultPage()
    XCTAssertEqual(picker.pageIndex, 1)
    // A selected brush that is not listed opens on the default page.
    XCTAssertEqual(BrushPicker(brushes: cat.pickerBrushes, selected: UUID()).pageIndex, 1)
  }

  func testShortListsClampTheStartPage() throws {
    let cat = try BrushCatalog.bundled()
    let five = Array(cat.pickerBrushes.prefix(5))
    var picker = BrushPicker(brushes: five)
    XCTAssertEqual(picker.pageCount, 1)
    XCTAssertEqual(picker.pageIndex, 0)
    XCTAssertFalse(picker.canGoNext)
    XCTAssertEqual(picker.currentRows.map(\.count), [4, 1])
    picker.resetToDefaultPage()
    XCTAssertEqual(picker.pageIndex, 0)
    XCTAssertEqual(BrushPicker(brushes: []).pageCount, 1)
    XCTAssertTrue(BrushPicker(brushes: []).currentPage.isEmpty)
    // 13 brushes: a second page with one entry.
    let thirteen = Array(cat.pickerBrushes.prefix(13))
    let p13 = BrushPicker(brushes: thirteen)
    XCTAssertEqual(p13.pageCount, 2)
    XCTAssertEqual(p13.pageIndex, 1)
    XCTAssertEqual(p13.currentPage.map(\.name), ["Light"])
  }

  func testDefaultBrushIsLight() throws {
    let cat = try BrushCatalog.bundled()
    XCTAssertEqual(cat.defaultBrush?.name, "Light")
    XCTAssertEqual(BrushDefaults.size01, 0.5)
    XCTAssertEqual(BrushDefaults.color.x, 0.2, accuracy: 1e-7)
    XCTAssertEqual(BrushDefaults.color.y, 0.2, accuracy: 1e-7)
    XCTAssertEqual(BrushDefaults.color.z, 0.902, accuracy: 1e-3)
    XCTAssertEqual(BrushDefaults.color.w, 1)
  }
}
