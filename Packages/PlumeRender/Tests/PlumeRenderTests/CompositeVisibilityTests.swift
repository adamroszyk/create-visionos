// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// A composite brush (HolidayTree) stores one record as pieces of several brushes, each with its own
// material and so its own GPU arena, all under the record's key: undo must hide every piece.

import XCTest
import BrushKit
import StrokeKit
@testable import PlumeRender

final class CompositeVisibilityTests: XCTestCase {
  private typealias T = RenderTestSupport

  func testUndoHidesEveryPieceOfACompositeStrokeAndRedoShowsThemAgain() throws {
    let catalog = try T.catalog()
    let trunk = T.quad(brush: try T.guid("Wire", catalog), blend: .opaque, rgba: (255, 255, 255, 255), half: 3, centerX: -3.5, key: 77)
    let branch = T.quad(brush: try T.guid("Light", catalog), blend: .additive, rgba: (255, 255, 255, 255), half: 3, centerX: 3.5, key: 77)
    let s = try T.render([trunk, branch], catalog: catalog)
    let shown = try T.coverage(s)
    XCTAssertGreaterThan(shown, 0.2, "both pieces draw")

    func frame() throws -> Double {
      s.engine.renderOnce(on: s.provider)
      let cb = s.rd.queue.makeCommandBuffer()!
      cb.commit(); cb.waitUntilCompleted()
      return try T.coverage(s)
    }
    s.engine.inbox.post(.setStrokesVisible([77], false))
    XCTAssertEqual(try frame(), 0, accuracy: 0.001, "the opaque piece and the additive piece are both hidden")
    s.engine.inbox.post(.setStrokesVisible([77], true))
    XCTAssertEqual(try frame(), shown, accuracy: 0.02)
  }
}
