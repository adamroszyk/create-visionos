// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// The Tools page's fourth row (Select, Duplicate, Delete, Select All) and the Scene tab's layer row
// (room-and-sharing plan B1.5, B2.3): present, inside the taller panel, not overlapping, and in large-target mode too.

import XCTest
import simd
@testable import PlumeUI
import PlumeMath

final class PaletteEditingLayoutTests: XCTestCase {
  private func input(_ tab: PaletteTab, large: Bool = false) -> PaletteLayoutInput {
    var i = PaletteLayoutInput()
    i.tab = tab
    i.largeTargets = large
    i.brushes = (0 ..< 30).map { (UUID(), "Brush \($0)") }
    i.environments = (0 ..< 12).map { (UUID(), "Scene \($0)") }
    return i
  }

  private func assertFits(_ l: PaletteLayout, file: StaticString = #filePath, line: UInt = #line) {
    let cs = l.controls.filter { $0.kind != .background }
    for c in cs {
      XCTAssertLessThanOrEqual(abs(c.rect.center.y) + c.rect.size.y / 2, l.size.y / 2 + 1e-4, c.accessibilityLabel, file: file, line: line)
      XCTAssertLessThanOrEqual(abs(c.rect.center.x) + c.rect.size.x / 2, l.size.x / 2 + 1e-4, c.accessibilityLabel, file: file, line: line)
    }
    for (i, a) in cs.enumerated() {
      for b in cs[(i + 1)...] {
        let ox = abs(a.rect.center.x - b.rect.center.x) < (a.rect.size.x + b.rect.size.x) / 2 - 1e-4
        let oy = abs(a.rect.center.y - b.rect.center.y) < (a.rect.size.y + b.rect.size.y) / 2 - 1e-4
        XCTAssertFalse(ox && oy, "\(a.accessibilityLabel) overlaps \(b.accessibilityLabel)", file: file, line: line)
      }
    }
  }

  func testToolsPageHasTheSelectionRowInATallerPanel() {
    for large in [false, true] {
      let l = PaletteLayout.build(input(.tools, large: large), tuning: large ? .largeTargets : PaletteTuning())
      let actions = l.controls.compactMap(\.action)
      for a: PaletteAction in [.setTool(.select), .duplicateSelection, .deleteSelection, .selectAll] {
        XCTAssertTrue(actions.contains(a), "\(a) large=\(large)")
      }
      assertFits(l)
    }
    let normal = PaletteLayout.build(input(.tools), tuning: PaletteTuning())
    XCTAssertGreaterThan(normal.size.y, 0.176, "the panel grew to fit a fourth row")
    // The selection row is the bottom row of tools, below Save.
    let save = normal.controls.first { $0.action == .save }!
    let select = normal.controls.first { $0.action == .setTool(.select) }!
    XCTAssertLessThan(select.rect.center.y, save.rect.center.y)
  }

  func testSceneTabHasALayerRow() {
    var i = input(.scene)
    i.layer = PaletteLayerState(name: "Sky", index: 1, count: 3, visible: false)
    let l = PaletteLayout.build(i, tuning: PaletteTuning())
    let toggle = l.controls.first { $0.action == .toggleLayerVisible }
    XCTAssertEqual(toggle?.accessibilityLabel, "Sky")
    XCTAssertEqual(toggle?.icon, "ui.layer.hidden")
    XCTAssertEqual(l.controls.first { $0.action == .stepLayer(.previous) }?.isEnabled, true)
    XCTAssertEqual(l.controls.first { $0.action == .stepLayer(.next) }?.isEnabled, true)
    assertFits(l)

    i.layer = PaletteLayerState()   // only the main layer: both steps inert
    let only = PaletteLayout.build(i, tuning: PaletteTuning())
    XCTAssertEqual(only.controls.first { $0.action == .stepLayer(.previous) }?.isEnabled, false)
    XCTAssertEqual(only.controls.first { $0.action == .stepLayer(.next) }?.isEnabled, false)
    XCTAssertEqual(only.controls.first { $0.action == .toggleLayerVisible }?.icon, "ui.layer.visible")

    let large = PaletteLayout.build(input(.scene, large: true), tuning: .largeTargets)
    XCTAssertNotNil(large.controls.first { $0.action == .toggleLayerVisible })
    assertFits(large)
  }

  func testLayerChangeRebuildsTheLayout() {
    var system = PaletteSystem()
    system.show(tab: .scene)
    var m = PaletteModelState()
    m.environments = (0 ..< 3).map { PaletteBrush(guid: UUID(), name: "Scene \($0)") }
    system.setModel(m)
    let before = system.surfaceSpec.revision
    m.layer = PaletteLayerState(name: "Two", index: 1, count: 2)
    system.setModel(m)
    XCTAssertGreaterThan(system.surfaceSpec.revision, before)
    XCTAssertEqual(system.surfaceSpec.layout.controls.first { $0.action == .toggleLayerVisible }?.accessibilityLabel, "Two")
  }
}
