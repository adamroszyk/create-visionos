// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// Opening a .tilt for editing (gap rows SAV-29, SAV-32): every generated stroke gets a stable render
// key that lines up with its source record, the file's last timestamp is reported, the engine honours
// the keys, and strokes painted over the loaded sketch continue its clock.

import BrushKit
import PlumeInput
import PlumeMath
import StrokeKit
import TiltFormat
import XCTest
import simd
@testable import PlumeRender

final class SketchLoaderTests: XCTestCase {
  // MARK: Fixtures

  private let unknownBrush = UUID(uuidString: "deadbeef-dead-beef-dead-beefdeadbeef")!

  /// A vertical stroke (a ribbon facing the viewer when the brush orientation is the identity) at canvas
  /// x (decimetres), one control point every 50 ms from `startMs`.
  private func stroke(brushIndex: Int32, x: Float, startMs: UInt32, points: Int = 8) -> StrokeRecord {
    let cps = (0 ..< points).map { i in
      ControlPoint(position: Vec3(x, 12 + 0.8 * Float(i), 5), orientation: .identity, pressure: 1,
                   timestampMs: startMs + 50 * UInt32(i))
    }
    var r = StrokeRecord(brushIndex: brushIndex, color: SIMD4(1, 0, 0, 1), brushSize: 0.5, controlPoints: cps)
    r.seed = 7
    return r
  }

  /// Record 0 and 3 draw, record 1 has an unknown brush, record 2 has no control points at all, record
  /// 4 is a single control point (discarded as a tap). The largest timestamp is in the skipped record 1.
  private func document(catalog: BrushCatalog) throws -> TiltDocument {
    let marker = try XCTUnwrap(catalog.descriptor(named: "Marker")).guid
    var meta = SketchMetadata()
    meta.brushIndex = [marker, unknownBrush]
    var empty = stroke(brushIndex: 0, x: 0, startMs: 0)
    empty.controlPoints = []
    var tap = stroke(brushIndex: 0, x: 1, startMs: 400)
    tap.controlPoints = [tap.controlPoints[0]]
    let records = [
      stroke(brushIndex: 0, x: -2, startMs: 100),
      stroke(brushIndex: 1, x: 0, startMs: 4_000),
      empty,
      stroke(brushIndex: 0, x: 2, startMs: 700),
      tap,
    ]
    return TiltDocument(metadata: meta, sketch: SketchBinary(strokes: records))
  }

  // MARK: Keys (SAV-29)

  func testKeysAreAlignedWithRecordsAndNilWhereAStrokeWasSkipped() throws {
    let catalog = try BrushCatalog.bundled()
    let loaded = try SketchLoader.load(document: document(catalog: catalog), catalog: catalog)

    XCTAssertEqual(loaded.stats.strokeRecords, 5)
    XCTAssertEqual(loaded.stats.strokesGenerated, 2)
    XCTAssertEqual(loaded.stats.strokesSkipped, 3)
    XCTAssertEqual(loaded.keys.count, 5, "one entry per record")
    XCTAssertEqual(loaded.keys[0], SketchLoader.renderKey(forRecordAt: 0))
    XCTAssertNil(loaded.keys[1], "unknown brush")
    XCTAssertNil(loaded.keys[2], "no control points")
    XCTAssertEqual(loaded.keys[3], SketchLoader.renderKey(forRecordAt: 3), "the key follows the record, not the position among the generated strokes")
    XCTAssertNil(loaded.keys[4], "a single control point is discarded")
    // The generated strokes carry exactly those keys, in file order.
    XCTAssertEqual(loaded.strokes.map(\.key), loaded.keys.compactMap { $0 })
    XCTAssertEqual(loaded.strokes.count, 2)
  }

  func testKeysAreDeterministicDistinctAndOutsideEveryOtherKeyRange() throws {
    let catalog = try BrushCatalog.bundled()
    let doc = try document(catalog: catalog)
    let a = try SketchLoader.load(document: doc, catalog: catalog)
    let b = try SketchLoader.load(document: doc, catalog: catalog)
    XCTAssertEqual(a.keys, b.keys, "the same file opens with the same keys")

    let keys = a.keys.compactMap { $0 }
    XCTAssertEqual(Set(keys).count, keys.count)
    for k in keys {
      XCTAssertGreaterThanOrEqual(k, 1 << 48, "above the engine's own loaded range (1 << 40 ..< 1 << 48)")
      XCTAssertGreaterThan(k, 1 << 40)
    }
    XCTAssertEqual(SketchLoader.keyBase, 1 << 48)

    // A real sketch: every record produced a stroke and the keys are consecutive record indices.
    let url = RenderTestSupport.fixtures.appendingPathComponent("PerfTest/Marker.tilt")
    let real = try SketchLoader.load(url: url, catalog: catalog)
    XCTAssertEqual(real.keys.count, real.stats.strokeRecords)
    XCTAssertEqual(real.keys.compactMap { $0 }.count, real.stats.strokesGenerated)
    for (i, k) in real.keys.enumerated() { if let k { XCTAssertEqual(k, SketchLoader.renderKey(forRecordAt: i)) } }
  }

  // MARK: Timestamps (SAV-32)

  func testMaxTimestampCoversEveryRecordIncludingSkippedOnes() throws {
    let catalog = try BrushCatalog.bundled()
    let loaded = try SketchLoader.load(document: document(catalog: catalog), catalog: catalog)
    // Record 1 (unknown brush, skipped) ends at 4000 + 7 * 50.
    XCTAssertEqual(loaded.maxTimestampMs, 4_350)
    XCTAssertEqual(loaded.nextTimestampMs, 4_351, "new strokes start one millisecond after the last loaded point")
  }

  func testMaxTimestampOfARealSketchIsItsLargestControlPointTimestamp() throws {
    let catalog = try BrushCatalog.bundled()
    let url = RenderTestSupport.fixtures.appendingPathComponent("PerfTest/Marker.tilt")
    let doc = try TiltDocument(contentsOf: url)
    let expected = doc.sketch.strokes.flatMap(\.controlPoints).map(\.timestampMs).max() ?? 0
    let loaded = try SketchLoader.load(document: doc, catalog: catalog)
    XCTAssertEqual(loaded.maxTimestampMs, expected)
    XCTAssertGreaterThan(expected, 0)
  }

  func testAnEmptySketchStartsTheClockAtZero() throws {
    let catalog = try BrushCatalog.bundled()
    let loaded = try SketchLoader.load(document: TiltDocument(), catalog: catalog)
    XCTAssertTrue(loaded.keys.isEmpty)
    XCTAssertEqual(loaded.maxTimestampMs, 0)
    XCTAssertEqual(loaded.nextTimestampMs, 0)
  }

  func testNextTimestampSaturatesInsteadOfWrapping() {
    var s = LoadedSketch(strokes: [], boundsMin: .zero, boundsMax: .zero, stats: .init())
    s.stats.strokeRecords = 1
    s.maxTimestampMs = .max
    XCTAssertEqual(s.nextTimestampMs, .max)
  }

  // MARK: The engine honours the keys

  private func render(_ engine: RenderEngine, _ provider: OffscreenViewProvider, frames: Int = 6) {
    for _ in 0 ..< frames { engine.renderOnce(on: provider) }
    let cb = engine.renderDevice.queue.makeCommandBuffer()!
    cb.commit(); cb.waitUntilCompleted()
  }

  /// The most red-dominant pixel of a window.
  private func maxRed(_ provider: OffscreenViewProvider, x: Int, y: Int, radius: Int = 14) -> Int {
    let px = provider.rawBytes()
    let w = provider.colorTexture.width
    var best = 0
    for yy in max(0, y - radius) ... min(provider.colorTexture.height - 1, y + radius) {
      for xx in max(0, x - radius) ... min(w - 1, x + radius) {
        let i = (yy * w + xx) * 4
        best = max(best, Int(px[i + 2]) - max(Int(px[i + 1]), Int(px[i])))
      }
    }
    return best
  }

  func testEngineHidesAndRestoresALoadedStrokeByItsKey() throws {
    let catalog = try BrushCatalog.bundled()
    let loaded = try SketchLoader.load(document: document(catalog: catalog), catalog: catalog)
    var rs = RenderSettings()
    rs.immersion = .full
    rs.placement = .worldOrigin
    let rd = try RenderDevice()
    let engine = RenderEngine(renderDevice: rd, settings: rs)
    let provider = OffscreenViewProvider(device: rd.device, width: 400, height: 400)
    engine.inbox.post(.resetSketch(boundsMin: .zero, boundsMax: .zero))
    engine.inbox.post(.setPlacement(.worldOrigin))
    engine.inbox.post(.appendStrokes(loaded.strokes))
    render(engine, provider)
    XCTAssertEqual(engine.stats.strokes, 2)

    // Head at (0, 1.5, 0), 90 degree FOV, 400 px; the strokes stand 0.5 m ahead at x = -0.2 m and +0.2 m,
    // so they cross the picture at about x = 120 and 280, centred vertically.
    let left = (x: 120, y: 200), right = (x: 280, y: 200)
    XCTAssertGreaterThan(maxRed(provider, x: left.x, y: left.y), 80, "record 0 is drawn")
    XCTAssertGreaterThan(maxRed(provider, x: right.x, y: right.y), 80, "record 3 is drawn")

    let first = try XCTUnwrap(loaded.keys[0])
    engine.inbox.post(.setStrokesVisible([first], false))
    render(engine, provider, frames: 2)
    XCTAssertLessThan(maxRed(provider, x: left.x, y: left.y), 40, "hiding record 0's key removes only that stroke")
    XCTAssertGreaterThan(maxRed(provider, x: right.x, y: right.y), 80)

    engine.inbox.post(.setStrokesVisible([first], true))
    render(engine, provider, frames: 2)
    XCTAssertGreaterThan(maxRed(provider, x: left.x, y: left.y), 80, "undo brings it back")
  }

  // MARK: Painting over a loaded sketch (SAV-32)

  func testStrokesPaintedOverALoadedSketchSortAfterIt() throws {
    let catalog = try BrushCatalog.bundled()
    let loaded = try SketchLoader.load(document: document(catalog: catalog), catalog: catalog)
    let hands = PaintDemo.scriptedHand(pinches: [0.3 ... 0.8, 1.2 ... 1.7]) { t in
      Vec3(-0.5 + 0.2 * Float(t), 1.35, -0.5)
    }
    let rig = try PaintRig(hands: hands, size: 0.2)
    rig.controller.setSketchClock(offsetMs: loaded.nextTimestampMs)
    rig.run(seconds: 2.2)
    let strokes = rig.commits.all
    XCTAssertEqual(strokes.count, 2)
    for s in strokes {
      let head = s.record.controlPoints.first!.timestampMs
      XCTAssertGreaterThan(head, loaded.maxTimestampMs, "painted head timestamps follow the loaded sketch")
    }
    XCTAssertEqual(Int(strokes[0].record.controlPoints.first!.timestampMs), 4_351 + 300, accuracy: 25)
    XCTAssertEqual(Int(strokes[1].record.controlPoints.first!.timestampMs), 4_351 + 1_200, accuracy: 25)
    // Without the offset they would have started at 0.3 s, below the loaded strokes.
    let plain = try PaintRig(hands: hands, size: 0.2)
    plain.run(seconds: 1.0)
    XCTAssertLessThan(Int(try XCTUnwrap(plain.commits.all.first).record.controlPoints.first!.timestampMs),
                      Int(loaded.maxTimestampMs))
  }
}
