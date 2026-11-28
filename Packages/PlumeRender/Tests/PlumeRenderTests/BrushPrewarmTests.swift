// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// Brush warm-up: pipelines and textures are built ahead of use on a background queue, so the first stroke of a brush
// compiles nothing on the render thread.

import BrushKit
import Foundation
import Metal
import StrokeKit
import XCTest
@testable import PlumeRender

final class BrushPrewarmTests: XCTestCase {
  /// A representative spread of geometry families and shaders.
  private let names = ["Marker", "Light", "Fire", "Smoke", "Snow", "Wire", "DiamondHull", "Rainbow", "ThickPaint", "Ink"]

  private func scene() throws -> (RenderTestSupport.Scene, BrushCatalog) {
    let catalog = try BrushCatalog.bundled()
    // Frames with nothing in them: the first frame reports the target's formats, which starts the warm-up.
    return (try RenderTestSupport.render([], catalog: catalog), catalog)
  }

  private func guids(_ catalog: BrushCatalog) -> [UUID] { names.compactMap { catalog.descriptor(named: $0)?.guid } }

  func testTheKeysAreOnePerPassAndNothingForAnUnknownBrush() throws {
    let (s, catalog) = try scene()
    let formats = try XCTUnwrap(s.engine.prewarmer.knownFormats, "the first frame reported the target's formats")
    let marker = try XCTUnwrap(catalog.descriptor(named: "Marker"))
    let keys = s.engine.prewarmer.keys(forBrush: marker.guid, formats: formats)
    XCTAssertFalse(keys.isEmpty)
    XCTAssertTrue(keys.allSatisfy { $0.viewCount == formats.viewCount && $0.amplified == formats.amplified && $0.depthFormat == formats.depthFormat })
    XCTAssertTrue(s.engine.prewarmer.keys(forBrush: UUID(), formats: formats).isEmpty)
  }

  func testWarmedBrushesCompileNothingWhenTheyAreFirstDrawn() throws {
    let (s, catalog) = try scene()
    // The test strokes are quads in the plain stroke layout, so draw them with brushes of that vertex family: a real
    // stroke always has its brush's own family, which is what the warm-up keys on.
    let brushes = Array(catalog.brushes.filter { $0.geometryConfig.vertexFamily == .stroke }.prefix(8).map(\.guid))
    XCTAssertGreaterThanOrEqual(brushes.count, 4)
    s.engine.prewarm(brushes: brushes)
    XCTAssertTrue(s.engine.prewarmer.waitUntilIdle(), "the warm-up finished")
    XCTAssertEqual(s.engine.prewarmer.builtBrushes, brushes.count)
    XCTAssertGreaterThan(s.engine.prewarmer.builtPipelines, 0)
    let before = s.engine.debugBrushPipelineCount
    XCTAssertGreaterThan(before, 0)

    // Draw a stroke in each of them: no new pipeline is needed.
    let strokes = brushes.enumerated().map { RenderTestSupport.quad(brush: $1, z: 5, half: 0.3, centerX: Float($0) * 0.5 - 2, key: UInt64($0) + 1) }
    s.engine.inbox.post(.appendStrokes(strokes))
    for _ in 0 ..< 8 { s.engine.renderOnce(on: s.provider) }
    XCTAssertEqual(s.engine.stats.strokes, brushes.count)
    XCTAssertEqual(s.engine.debugBrushPipelineCount, before, "drawing a warmed brush built no pipeline")
  }

  func testEveryFamilyAndPassHasKeysAndTheyBuild() throws {
    let (s, catalog) = try scene()
    let formats = try XCTUnwrap(s.engine.prewarmer.knownFormats)
    var families = Set<Int>()
    for name in names {
      guard let d = catalog.descriptor(named: name), let f = d.geometryConfig.vertexFamily else { continue }
      families.insert(f.rawValue)
      let keys = s.engine.prewarmer.keys(forBrush: d.guid, formats: formats)
      XCTAssertFalse(keys.isEmpty, "\(name) has pipeline keys")
      s.engine.prewarmer.build(d.guid, formats: formats)
      XCTAssertTrue(keys.allSatisfy { s.engine.debugHasBrushPipeline($0) }, "\(name): every pass is built")
    }
    XCTAssertGreaterThanOrEqual(families.count, 3, "the sample spans several vertex families")
  }

  func testAskingAgainForABrushAlreadyBuiltCostsNothing() throws {
    let (s, catalog) = try scene()
    let marker = try XCTUnwrap(catalog.descriptor(named: "Marker")).guid
    s.engine.prewarm(brushes: [marker])
    XCTAssertTrue(s.engine.prewarmer.waitUntilIdle())
    let built = s.engine.prewarmer.builtBrushes, pipelines = s.engine.prewarmer.builtPipelines
    s.engine.prewarm(brushes: [marker, marker])
    s.engine.prewarm(brushes: [marker], urgent: true)
    XCTAssertTrue(s.engine.prewarmer.waitUntilIdle())
    XCTAssertEqual(s.engine.prewarmer.builtBrushes, built)
    XCTAssertEqual(s.engine.prewarmer.builtPipelines, pipelines)
    // Built again directly, nothing is compiled: the cache answers.
    let formats = try XCTUnwrap(s.engine.prewarmer.knownFormats)
    XCTAssertEqual(s.engine.prewarmer.build(marker, formats: formats), 0)
  }

  func testTheWarmPathIsFarFasterThanTheColdOne() throws {
    let (s, catalog) = try scene()
    let formats = try XCTUnwrap(s.engine.prewarmer.knownFormats)
    var cold = 0.0, warm = 0.0
    var compiled = 0
    for g in guids(catalog).prefix(5) {
      let t0 = CFAbsoluteTimeGetCurrent()
      compiled += s.engine.prewarmer.build(g, formats: formats)
      let t1 = CFAbsoluteTimeGetCurrent()
      _ = s.engine.prewarmer.build(g, formats: formats)
      let t2 = CFAbsoluteTimeGetCurrent()
      cold += t1 - t0
      warm += t2 - t1
    }
    print("brush prewarm: \(compiled) pipelines in \(String(format: "%.0f", cold * 1000)) ms cold, \(String(format: "%.2f", warm * 1000)) ms warm")
    XCTAssertGreaterThan(compiled, 0)
    XCTAssertLessThan(warm * 20, cold, "a warm lookup is at least 20x quicker than compiling")
  }

  /// Every brush in the catalog builds all of its passes (a missing entry point or a bad key would throw here, not on
  /// the headset at the first stroke), and what it costs is on record.
  func testTheWholeCatalogWarmsUp() throws {
    let (s, catalog) = try scene()
    let formats = try XCTUnwrap(s.engine.prewarmer.knownFormats)
    var failed: [String] = []
    var made = 0
    let t0 = CFAbsoluteTimeGetCurrent()
    for d in catalog.brushes where d.geometryConfig.vertexFamily != nil {
      let keys = s.engine.prewarmer.keys(forBrush: d.guid, formats: formats)
      for key in keys where !s.engine.debugHasBrushPipeline(key) {
        do { _ = try s.engine.debugBuildBrushPipeline(key); made += 1 } catch { failed.append("\(d.name): \(error)") }
      }
    }
    let ms = (CFAbsoluteTimeGetCurrent() - t0) * 1000
    print("brush prewarm, whole catalog: \(made) pipelines in \(String(format: "%.0f", ms)) ms (\(String(format: "%.1f", ms / Double(max(made, 1)))) ms each) on this Mac")
    XCTAssertEqual(failed, [], "every brush builds")
    // 136 brushes share their shaders: this many distinct (vertex family, blend, entry points) combinations exist.
    XCTAssertGreaterThan(made, 40)
  }
}
