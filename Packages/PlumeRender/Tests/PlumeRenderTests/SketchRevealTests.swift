// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// A sketch drawing itself in: the pacing maths, and the engine adding strokes as the reveal reaches them.

import Foundation
import XCTest
@testable import PlumeRender

final class SketchRevealMathTests: XCTestCase {
  func testTheDurationGrowsWithTheSketchButNeverPastTwoPointTwoSeconds() {
    XCTAssertEqual(SketchReveal.duration(forStrokes: 0), 0.7, accuracy: 1e-9)
    XCTAssertEqual(SketchReveal.duration(forStrokes: 10), 0.8, accuracy: 1e-9)
    XCTAssertEqual(SketchReveal.duration(forStrokes: 100), 1.7, accuracy: 1e-9)
    XCTAssertEqual(SketchReveal.duration(forStrokes: 100_000), 2.2, accuracy: 1e-9)
    var last = 0.0
    for n in stride(from: 0, through: 400, by: 5) {
      let d = SketchReveal.duration(forStrokes: n)
      XCTAssertGreaterThanOrEqual(d, last)
      last = d
    }
  }

  func testTheTargetRunsFromNothingToEverythingAndNeverBackwards() {
    var r = SketchReveal(total: 200, duration: 2)
    XCTAssertEqual(r.target(now: 50), 0, "the first call starts the clock at nothing")
    XCTAssertEqual(r.startedAt, 50)
    var last = 0
    for i in 1 ... 40 {
      let n = r.target(now: 50 + Double(i) * 0.05)
      XCTAssertGreaterThanOrEqual(n, last)
      last = n
    }
    XCTAssertEqual(last, 200)
    XCTAssertTrue(r.isComplete(last))
    XCTAssertEqual(r.target(now: 500), 200, "stays complete")
  }

  func testItIsSlowAtBothEndsAndHalfwayAtTheMiddle() {
    var r = SketchReveal(total: 1000, duration: 2)
    _ = r.target(now: 0)
    XCTAssertEqual(r.target(now: 1), 500, accuracy: 2)
    XCTAssertLessThan(r.target(now: 0.2), 60, "10 percent of the time is under 3 percent of the strokes")
    XCTAssertGreaterThan(r.target(now: 1.8), 940)
    XCTAssertLessThan(r.target(now: 1.8), 1000)
  }

  func testNothingToReveal() {
    var r = SketchReveal(total: 0, duration: 1)
    XCTAssertEqual(r.target(now: 0), 0)
    XCTAssertTrue(r.isComplete(0))
    XCTAssertEqual(SketchReveal(total: -5).total, 0)
  }

  func testAZeroDurationRevealIsImmediate() {
    var r = SketchReveal(total: 30, duration: 0)
    XCTAssertEqual(r.target(now: 0), 30)
  }
}

final class SketchRevealEngineTests: XCTestCase {
  private func strokes(_ n: Int) -> [PackedStroke] {
    (0 ..< n).map { RenderTestSupport.quad(brush: nil, z: 5, half: 0.3, centerX: Float($0) * 0.4 - 2, key: UInt64($0) + 1) }
  }

  private func engine() throws -> (RenderEngine, OffscreenViewProvider) {
    var settings = RenderSettings()
    settings.immersion = .full
    settings.placement = .worldOrigin
    settings.audio = .off
    let rd = try RenderDevice()
    let engine = RenderEngine(renderDevice: rd, settings: settings, textureRoot: RenderTestSupport.tempDirectory("empty"))
    return (engine, OffscreenViewProvider(device: rd.device, width: 64, height: 64))
  }

  func testStrokesAppearOverTheRevealInsteadOfAllAtOnce() throws {
    let (engine, provider) = try engine()
    engine.inbox.post(.resetSketch(boundsMin: .zero, boundsMax: .zero))
    engine.inbox.post(.appendStrokes(strokes(12)))
    engine.inbox.post(.revealSketch(duration: 0.8))
    var seen: [Int] = []
    let t0 = Date()
    while seen.last != 12, Date().timeIntervalSince(t0) < 3 {
      engine.renderOnce(on: provider)
      seen.append(engine.stats.strokes)
      Thread.sleep(forTimeInterval: 0.012)
    }
    XCTAssertEqual(seen.last, 12, "the whole sketch is there at the end")
    XCTAssertEqual(seen, seen.sorted(), "strokes only ever get added")
    XCTAssertEqual(seen.first, 0, "the first frames show an empty room")
    XCTAssertGreaterThanOrEqual(Set(seen).count, 3, "it passes through intermediate counts: \(seen)")
    XCTAssertGreaterThan(Date().timeIntervalSince(t0), 0.3, "and takes its time")
  }

  func testWithoutARevealEverythingStreamsInAtOnce() throws {
    let (engine, provider) = try engine()
    engine.inbox.post(.resetSketch(boundsMin: .zero, boundsMax: .zero))
    engine.inbox.post(.appendStrokes(strokes(12)))
    for _ in 0 ..< 6 { engine.renderOnce(on: provider) }
    XCTAssertEqual(engine.stats.strokes, 12)
  }

  func testAResetCancelsTheRevealAndTheNextSketchStreamsNormally() throws {
    let (engine, provider) = try engine()
    engine.inbox.post(.resetSketch(boundsMin: .zero, boundsMax: .zero))
    engine.inbox.post(.appendStrokes(strokes(12)))
    engine.inbox.post(.revealSketch(duration: 60))
    for _ in 0 ..< 4 { engine.renderOnce(on: provider) }
    XCTAssertLessThan(engine.stats.strokes, 12, "still revealing")
    engine.inbox.post(.resetSketch(boundsMin: .zero, boundsMax: .zero))
    engine.inbox.post(.appendStrokes(strokes(7)))
    for _ in 0 ..< 6 { engine.renderOnce(on: provider) }
    XCTAssertEqual(engine.stats.strokes, 7)
  }
}
