// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.

import XCTest
@testable import BrushKit

final class PaletteOrderTests: XCTestCase {
  func testTopPagesComeFirstThenProceduralThenRegular() throws {
    let catalog = try BrushCatalog.bundled()
    let brushes = catalog.appBrushes(experimental: false)
    let sections = PaletteOrder.sections(brushes, recent: [])
    // Both top pages are full (every pick resolves) and fill exactly one 4 x 2 page.
    XCTAssertEqual(sections[0].title, "Top Brushes")
    XCTAssertEqual(sections[0].brushes.map(\.displayName), PaletteOrder.topBrushNames)
    XCTAssertTrue(sections[0].brushes.allSatisfy { $0.craftKind == nil && $0.kitSpec == nil })
    XCTAssertEqual(sections[1].title, "Top Procedural")
    XCTAssertEqual(sections[1].brushes.compactMap(\.craftKind), PaletteOrder.topProcedural)
    XCTAssertEqual(PaletteOrder.topBrushNames.count, 8)
    XCTAssertEqual(PaletteOrder.topProcedural.count, 8)
    // No Recent page until something was painted.
    XCTAssertFalse(sections.contains { $0.title == "Recent" })

    // After the top pages: every procedural page, then every regular one.
    let rest = sections.dropFirst(2)
    let firstRegular = try XCTUnwrap(rest.firstIndex { s in s.brushes.contains { $0.craftKind == nil && $0.kitSpec == nil } })
    XCTAssertTrue(rest[..<firstRegular].allSatisfy { $0.brushes.allSatisfy { $0.craftKind != nil || $0.kitSpec != nil } })
    XCTAssertTrue(rest[firstRegular...].allSatisfy { $0.brushes.allSatisfy { $0.craftKind == nil && $0.kitSpec == nil } })

    // Every brush keeps a page of its own family.
    let listed = Set(rest.flatMap { $0.brushes.map(\.guid) })
    XCTAssertEqual(listed, Set(brushes.map(\.guid)))
    XCTAssertEqual(Set(PaletteOrder.families), Set(BrushCategory.allCases))
  }

  func testRecentFollowsTheTopPages() throws {
    let brushes = try BrushCatalog.bundled().appBrushes(experimental: false)
    let recent = Array(brushes.suffix(3))
    let titles = PaletteOrder.sections(brushes, recent: recent).map(\.title)
    XCTAssertEqual(Array(titles.prefix(4)), ["Top Brushes", "Top Procedural", "Recent", "Garden"])
  }
}
