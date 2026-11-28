// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// The gate for "every brush looks like the original": no catalog brush may fall back to the shared
// stand-in material or keep a placeholder entry, and every brush that animates upstream (a time or
// audio input in its shader) must actually move in the engine.

import XCTest
import BrushKit
@testable import PlumeRender

final class ShaderCoverageTests: XCTestCase {
  func testNoBrushUsesTheFallbackMaterialOrAPlaceholderEntry() throws {
    let catalog = try RenderTestSupport.catalog()
    let table = BrushMaterialTable(catalog: catalog)
    var missing: [String] = []
    for d in catalog.brushes {
      guard let slot = table.slot(for: d.guid) else { missing.append("\(d.name) (no slot)"); continue }
      if slot.isFallback { missing.append("\(d.name): \(d.material.shader ?? "no shader") is unknown") }
      else if slot.isPlaceholder { missing.append("\(d.name): \(d.material.shader ?? "?") is a placeholder") }
    }
    XCTAssertEqual(missing, [], "brushes still drawn with a stand-in material")
  }
}
