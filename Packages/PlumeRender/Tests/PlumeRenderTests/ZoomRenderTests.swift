// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// Zoom and nesting through the real engine (offscreen, Mac GPU): the painting scales about a point while the room does
// not, a nest draws the same buffers again at smaller scales, and the UI readout follows.

import XCTest
import simd
import BrushKit
import PlumeMath
import StrokeKit
@testable import PlumeRender

final class ZoomRenderTests: XCTestCase {
  private typealias T = RenderTestSupport

  /// Renders one more frame and waits for the GPU.
  private func frame(_ s: T.Scene, times: Int = 1) {
    for _ in 0 ..< times { s.engine.renderOnce(on: s.provider) }
    let cb = s.rd.queue.makeCommandBuffer()!
    cb.commit(); cb.waitUntilCompleted()
  }

  /// A flat opaque quad of half-size `half` dm centred at `x` (the default camera sees +-5 dm at z = 5).
  private func square(half: Float, x: Float = 0) -> PackedStroke {
    T.quad(brush: nil, blend: .opaque, rgba: (255, 255, 255, 255), z: 5, half: half, centerX: x, key: 1)
  }

  func testZoomingInEnlargesThePaintingAboutItsCentre() throws {
    let s = try T.render([square(half: 1.5)])
    let before = try T.coverage(s)
    XCTAssertEqual(before, 0.09, accuracy: 0.01, "a 3 dm square in a 10 dm view")

    s.engine.inbox.post(.zoom(.zoom(factor: 2, pivot: .content)))
    frame(s)
    XCTAssertEqual(try T.coverage(s), before * 4, accuracy: 0.02, "twice as big in both directions")
    XCTAssertEqual(s.engine.zoom.status.scale, 2, accuracy: 1e-9)

    s.engine.inbox.post(.zoom(.resetView))
    frame(s)
    XCTAssertEqual(try T.coverage(s), before, accuracy: 0.005)
    XCTAssertEqual(s.engine.zoom.status.scale, 1, accuracy: 1e-9)
  }

  func testZoomingOutShrinksIt() throws {
    let s = try T.render([square(half: 3)])
    let before = try T.coverage(s)
    s.engine.inbox.post(.zoom(.zoom(factor: 0.5, pivot: .content)))
    frame(s)
    XCTAssertEqual(try T.coverage(s), before / 4, accuracy: 0.02)
  }

  func testANestDrawsTheSameStrokesAgainAtSmallerScales() throws {
    // A square off to one side; copies shrink toward the middle of the view, so they sit side by side.
    let s = try T.render([square(half: 1, x: 3)])
    let plain = try T.coverage(s)
    XCTAssertEqual(plain, 0.04, accuracy: 0.01)

    let toward = SIMD3<Double>(0, 15, 5)
    s.engine.inbox.post(.zoom(.setNest(NestSpec(map: Sim3.zoom(by: 0.5, about: toward)))))
    frame(s, times: 2)
    XCTAssertGreaterThan(s.engine.zoom.status.levelsDrawn, 4, "inner copies of 1, 1/2, 1/4... drawn")
    XCTAssertGreaterThan(try T.coverage(s), plain * 1.3, "1 + 1/4 + 1/16 ... of the original, and the bigger outer copy")

    s.engine.inbox.post(.zoom(.clearNest))
    frame(s)
    XCTAssertEqual(try T.coverage(s), plain, accuracy: 0.005)
    XCTAssertEqual(s.engine.zoom.status.levelsDrawn, 1)
  }

  func testNestHereMakesTheZoomedViewTheCopyAndReportsIt() throws {
    let s = try T.render([square(half: 2)])
    final class Reports: @unchecked Sendable {
      private let lock = NSLock()
      private var items: [NestSpec?] = []
      func add(_ n: NestSpec?) { lock.lock(); items.append(n); lock.unlock() }
      var all: [NestSpec?] { lock.lock(); defer { lock.unlock() }; return items }
    }
    let reports = Reports()
    s.engine.zoom.onNestChanged = { reports.add($0) }

    s.engine.inbox.post(.zoom(.nestHere))
    frame(s)
    XCTAssertNil(s.engine.zoom.status.nest, "no zoom yet: refused")
    XCTAssertFalse(s.engine.zoom.status.canNest)

    s.engine.inbox.post(.zoom(.zoom(factor: 4, pivot: .content)))
    frame(s)
    XCTAssertTrue(s.engine.zoom.status.canNest)
    s.engine.inbox.post(.zoom(.nestHere))
    frame(s, times: 2)
    let st = s.engine.zoom.status
    XCTAssertEqual(st.nest?.ratio ?? 0, 0.25, accuracy: 1e-9)
    XCTAssertEqual(st.scale, 1, accuracy: 1e-9, "the view returns to the picture as painted")
    XCTAssertEqual(reports.all.count, 1)
    XCTAssertEqual(reports.all.first??.ratio ?? 0, 0.25, accuracy: 1e-9)
  }

  func testAutoZoomAdvancesAlongTheNestAndKeepsTheViewNearOne() throws {
    let s = try T.render([square(half: 2)])
    s.engine.inbox.post(.zoom(.zoom(factor: 2, pivot: .content)))
    s.engine.inbox.post(.zoom(.nestHere))
    s.engine.inbox.post(.zoom(.setAutoZoom(periodsPerSecond: 1)))
    frame(s)
    XCTAssertEqual(s.engine.zoom.status.autoPeriodsPerSecond, 1)
    var wrapped = false
    for _ in 0 ..< 400 {
      frame(s)
      let st = s.engine.zoom.status
      XCTAssertLessThan(st.scale, 1 / 0.5 * 1.01)
      XCTAssertGreaterThan(st.scale, 0.5 * 0.99)
      if st.depth > 0 { wrapped = true; break }
      usleep(2000)
    }
    XCTAssertTrue(wrapped, "a level boundary was crossed")
  }

  func testNewDocumentClearsTheZoomAndTheNest() throws {
    let s = try T.render([square(half: 2)])
    s.engine.inbox.post(.zoom(.zoom(factor: 3, pivot: .content)))
    s.engine.inbox.post(.zoom(.nestHere))
    frame(s)
    XCTAssertNotNil(s.engine.zoom.status.nest)
    s.engine.inbox.post(.resetSketch(boundsMin: .zero, boundsMax: .zero))
    frame(s)
    XCTAssertNil(s.engine.zoom.status.nest)
    XCTAssertEqual(s.engine.zoom.status.scale, 1)
  }

  func testFrustumTestKeepsWhatIsInViewAndDropsWhatIsBehindOrFarToTheSide() {
    // A symmetric reverse-Z style projection with a 90 degree field of view, eye at the origin looking down -Z.
    let p = simd_float4x4(columns: (SIMD4(1, 0, 0, 0), SIMD4(0, 1, 0, 0), SIMD4(0, 0, 0, -1), SIMD4(0, 0, 0.1, 0)))
    XCTAssertTrue(FrustumTest.sphereVisible(clipFromRoom: p, center: SIMD3(0, 0, -5), radius: 1))
    XCTAssertTrue(FrustumTest.sphereVisible(clipFromRoom: p, center: SIMD3(4.5, 0, -5), radius: 1), "straddles the edge")
    XCTAssertFalse(FrustumTest.sphereVisible(clipFromRoom: p, center: SIMD3(20, 0, -5), radius: 1))
    XCTAssertFalse(FrustumTest.sphereVisible(clipFromRoom: p, center: SIMD3(0, 0, 5), radius: 1), "behind the eye")
    XCTAssertTrue(FrustumTest.sphereVisible(clipFromRoom: p, center: SIMD3(0, 0, 0), radius: 5), "the eye is inside")
  }
}
