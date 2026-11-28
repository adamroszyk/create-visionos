// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.

import XCTest
@testable import BrushKit

final class BrushCategoryTests: XCTestCase {
  private func categories() throws -> [String: BrushCategory] {
    let catalog = try BrushCatalog.bundled()
    var out: [String: BrushCategory] = [:]
    for b in catalog.pickerBrushes { out[b.displayName] = BrushCategory.of(b) }
    return out
  }

  func testFamiliesOfWellKnownBrushes() throws {
    let c = try categories()
    XCTAssertEqual(c["Oil Paint"], .paint)
    XCTAssertEqual(c["Ink"], .paint)
    XCTAssertEqual(c["Duct Tape"], .paint)
    XCTAssertEqual(c["Light"], .light)
    XCTAssertEqual(c["Fire"], .light)
    XCTAssertEqual(c["Rainbow"], .light)
    XCTAssertEqual(c["Embers"], .particles)
    XCTAssertEqual(c["Smoke"], .particles)
    XCTAssertEqual(c["Stars"], .particles)
    XCTAssertEqual(c["Hyper Grid"], .particles)
    XCTAssertEqual(c["Toon"], .shapes)
    XCTAssertEqual(c["Shiny Hull"], .shapes)
    XCTAssertEqual(c["Petal"], .shapes)
  }

  func testEveryFamilyHasBrushesAndNoneIsHuge() throws {
    let c = try categories()
    XCTAssertEqual(c.count, 48)
    // Castle, Craft and the nature pages are Plume's own and live outside the Tilt Brush picker (CastleBrushTests and
    // CraftBrushTests cover them).
    for family in BrushCategory.allCases where !([.castle, .craft] + CraftKind.Family.allCases.map(\.category)).contains(family) {
      let n = c.values.filter { $0 == family }.count
      XCTAssertGreaterThan(n, 3, family.title)
      XCTAssertLessThan(n, 24, family.title)
    }
  }
}
