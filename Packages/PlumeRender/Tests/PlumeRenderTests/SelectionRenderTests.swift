// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// The selection through the real engine (offscreen, Mac GPU; room-and-sharing plan B1.3): a selected stroke is drawn
// once, through the selection's uniform block, at the selection's transform and with the tint; clearing the
// selection puts it back; the box draws around it; strokes that arrive after the selection names them are selected.

import XCTest
import simd
import PlumeMath
import StrokeKit
@testable import PlumeRender

final class SelectionRenderTests: XCTestCase {
  private typealias T = RenderTestSupport

  private func frame(_ s: T.Scene, times: Int = 1) {
    for _ in 0 ..< times { s.engine.renderOnce(on: s.provider) }
    let cb = s.rd.queue.makeCommandBuffer()!
    cb.commit(); cb.waitUntilCompleted()
  }

  /// Mean column of the lit pixels, and how many there are.
  private func litColumn(_ s: T.Scene) throws -> (x: Double, count: Int) {
    let (p, w, _) = try T.hdrPixels(s)
    var sum = 0.0, n = 0
    for (i, c) in p.enumerated() where c.x + c.y + c.z > 0.3 {
      sum += Double(i % w)
      n += 1
    }
    return (n > 0 ? sum / Double(n) : -1, n)
  }

  /// The brightest pixel's colour.
  private func brightest(_ s: T.Scene) throws -> SIMD4<Float> {
    try T.hdrPixels(s).pixels.max { $0.x + $0.y + $0.z < $1.x + $1.y + $1.z }!
  }

  private func square(key: UInt64) -> PackedStroke {
    T.quad(brush: nil, blend: .opaque, rgba: (255, 255, 255, 255), z: 5, half: 1, centerX: -3, key: key)
  }

  func testASelectedStrokeDrawsAtTheSelectionTransformWithTheTint() throws {
    let s = try T.render([square(key: 1)])
    let before = try litColumn(s)
    XCTAssertGreaterThan(before.count, 0)
    let white = try brightest(s)
    XCTAssertEqual(white.x, white.z, accuracy: 0.01, "grey before selection")

    s.engine.inbox.post(.setSelection(SelectionSpec(keys: [1], transform: .T(SIMD3(6, 0, 0)))))
    frame(s)
    let moved = try litColumn(s)
    XCTAssertEqual(moved.count, before.count, accuracy: before.count / 10, "drawn once, same size")
    XCTAssertGreaterThan(abs(moved.x - before.x), Double(s.provider.width) * 0.4, "moved 6 dm of a 10 dm view")
    let tinted = try brightest(s)
    XCTAssertLessThan(tinted.x, white.x - 0.05, "tinted toward blue")
    XCTAssertGreaterThan(tinted.z, tinted.x + 0.05)

    // A transform that only scales: twice as big about the canvas origin.
    s.engine.inbox.post(.setSelection(SelectionSpec(keys: [1], transform: .TRS(SIMD3(-3, 15, 5), .identity, 2)
      * .T(SIMD3(3, -15, -5)), tint: 0)))
    frame(s)
    let scaled = try litColumn(s)
    XCTAssertEqual(Double(scaled.count), Double(before.count) * 4, accuracy: Double(before.count) * 0.4)
    XCTAssertEqual(try brightest(s), white, "tint 0 keeps the colour")

    s.engine.inbox.post(.setSelection(.none))
    frame(s)
    let back = try litColumn(s)
    XCTAssertEqual(back.x, before.x, accuracy: 0.5)
    XCTAssertEqual(back.count, before.count)
  }

  func testUnselectedStrokesAreUntouchedAndHiddenOnesStayHidden() throws {
    let s = try T.render([square(key: 1), T.quad(brush: nil, rgba: (255, 255, 255, 255), z: 5, half: 1, centerX: 3, key: 2)])
    let both = try litColumn(s)
    s.engine.inbox.post(.setSelection(SelectionSpec(keys: [1], transform: .T(SIMD3(0, 3, 0)))))
    frame(s)
    XCTAssertEqual(try litColumn(s).count, both.count, accuracy: both.count / 10)
    // Hiding a selected stroke (undo, erase) hides its selection draw too.
    s.engine.inbox.post(.setStrokesVisible([1], false))
    frame(s)
    XCTAssertEqual(Double(try litColumn(s).count), Double(both.count) / 2, accuracy: Double(both.count) * 0.1)
  }

  func testTheBoxDrawsAroundTheSelection() throws {
    // Large enough that the 2.4 mm edges cover whole pixels (a pixel is about 2 mm here).
    let s = try T.render([square(key: 1)], size: 512)
    let plain = try litColumn(s).count
    s.engine.inbox.post(.setSelection(SelectionSpec(keys: [1], boundsMin: SIMD3(-5, 12, 4), boundsMax: SIMD3(-1, 18, 6))))
    frame(s)
    XCTAssertGreaterThan(try litColumn(s).count, plain + 300, "the box's edges add pixels")
    s.engine.inbox.post(.setSelection(.none))
    frame(s)
    XCTAssertEqual(try litColumn(s).count, plain, "no selection, no box")
  }

  func testStrokesAppendedAfterTheSelectionAreSelected() throws {
    let s = try T.render([])
    s.engine.inbox.post(.setSelection(SelectionSpec(keys: [7], transform: .T(SIMD3(6, 0, 0)))))
    frame(s)
    s.engine.inbox.post(.appendStrokes([square(key: 7)]))
    frame(s, times: 3)
    let lit = try litColumn(s)
    XCTAssertGreaterThan(lit.count, 0)
    XCTAssertGreaterThan(lit.x, Double(s.provider.width) * 0.6, "drawn where the selection moved it (right of centre)")
  }
}
