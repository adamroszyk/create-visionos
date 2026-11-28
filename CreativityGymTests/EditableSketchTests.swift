// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// A sketch opened from a .tilt is part of the editable document (gap rows SAV-29, SAV-28, SAV-32): its
// strokes are in the model with their render keys, erase/undo/redo reach the renderer, a new canvas clears
// everything, and strokes painted over it continue its sketch clock.

import BrushKit
import PlumeInput
import PlumeMath
import PlumeRender
import SketchModel
import StrokeKit
import TiltFormat
import XCTest
@testable import CreativityGym

// MARK: - Fixtures

private let markerGuid = (try? BrushCatalog.bundled())?.descriptor(named: "Marker")?.guid ?? UUID()
private let unknownBrush = UUID(uuidString: "deadbeef-dead-beef-dead-beefdeadbeef")!

/// A vertical ribbon stroke (the brush orientation is the identity) at canvas x (decimetres), one control
/// point every 50 ms from `startMs`.
private func stroke(brushIndex: Int32, x: Float, startMs: UInt32, points: Int = 8) -> StrokeRecord {
  let cps = (0 ..< points).map { i in
    ControlPoint(position: Vec3(x, 12 + 0.8 * Float(i), 5), orientation: .identity, pressure: 1,
                 timestampMs: startMs + 50 * UInt32(i))
  }
  var r = StrokeRecord(brushIndex: brushIndex, color: SIMD4(1, 0, 0, 1), brushSize: 0.5, controlPoints: cps)
  r.seed = 3
  return r
}

/// Four records in non-decreasing time order: 0, 1 and 3 draw; 2 has an unknown brush and is skipped by the
/// renderer's loader. The largest timestamp is 5350 (record 3).
private func document() -> TiltDocument {
  var meta = SketchMetadata()
  meta.brushIndex = [markerGuid, unknownBrush]
  let records = [
    stroke(brushIndex: 0, x: -2, startMs: 100),
    stroke(brushIndex: 0, x: 0, startMs: 700),
    stroke(brushIndex: 1, x: 1, startMs: 4_000),
    stroke(brushIndex: 0, x: 2, startMs: 5_000),
  ]
  return TiltDocument(metadata: meta, sketch: SketchBinary(strokes: records))
}

private func writeDocument(_ doc: TiltDocument) throws -> URL {
  let dir = FileManager.default.temporaryDirectory.appendingPathComponent("plume-editable-\(UUID().uuidString)")
  try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
  let url = dir.appendingPathComponent("Synthetic.tilt")
  try doc.write(to: url)
  return url
}

/// Collects what the document tells the renderer.
@MainActor
private final class VisibilityLog {
  var events: [(keys: [UInt64], visible: Bool)] = []
  func attach(to document: PaintDocument) {
    document.onVisibilityChange = { [self] keys, visible in events.append((keys, visible)) }
  }
}

/// Thread-safe list of the strokes a controller commits.
private final class CommitLog: @unchecked Sendable {
  private let lock = NSLock()
  private var items: [StrokeCommit] = []
  func add(_ c: StrokeCommit) { lock.lock(); items.append(c); lock.unlock() }
  var all: [StrokeCommit] { lock.lock(); defer { lock.unlock() }; return items }
}

/// An offscreen engine that runs a controller against a scripted hand, like the headset's render loop.
private final class OffscreenRig {
  let engine: RenderEngine
  let provider: OffscreenViewProvider

  init(controller: StrokeController, catalog: BrushCatalog) throws {
    var rs = RenderSettings()
    rs.immersion = .full
    rs.placement = .worldOrigin
    let textures = Bundle.main.resourceURL?.appendingPathComponent("Brushes", isDirectory: true)
    let rd = try RenderDevice(textureRoot: textures)
    engine = RenderEngine(renderDevice: rd, settings: rs, catalog: catalog)
    engine.inbox.post(.resetSketch(boundsMin: .zero, boundsMax: .zero))
    engine.inbox.post(.setPlacement(.worldOrigin))
    engine.inbox.post(.setLiveStrokeSource(controller))
    provider = OffscreenViewProvider(device: rd.device, width: 64, height: 64)
  }

  func run(seconds: Double) {
    for _ in 0 ..< Int((seconds * 90).rounded()) { engine.renderOnce(on: provider) }
    let cb = engine.renderDevice.queue.makeCommandBuffer()!
    cb.commit(); cb.waitUntilCompleted()
  }
}

// MARK: - The document

@MainActor
final class PaintDocumentTests: XCTestCase {
  private let catalog = try! BrushCatalog.bundled()

  private func loadedDocument() throws -> (doc: PaintDocument, keys: [UInt64?], log: VisibilityLog) {
    let tilt = document()
    let loaded = try SketchLoader.load(document: tilt, catalog: catalog)
    let doc = PaintDocument(catalog: catalog)
    let log = VisibilityLog()
    log.attach(to: doc)
    doc.load(document: tilt, keys: loaded.keys)
    return (doc, loaded.keys, log)
  }

  func testLoadPutsEveryRecordInTheModelAndStartsClean() throws {
    let (doc, keys, log) = try loadedDocument()
    XCTAssertEqual(keys.map { $0 != nil }, [true, true, false, true], "record 2 has no geometry")
    XCTAssertEqual(doc.strokeCount, 4, "all four records are strokes of the document, drawable or not")
    XCTAssertEqual(doc.sketch.order.count, 4)
    XCTAssertFalse(doc.canUndo)
    XCTAssertFalse(doc.canRedo)
    XCTAssertFalse(doc.undoStack.hasUnsavedChanges)
    XCTAssertTrue(log.events.isEmpty, "loading changes nothing in the renderer: the loaded geometry is already visible")
    // Every drawable record is mapped to the render key the loader gave it, in file order.
    for (id, key) in zip(doc.sketch.order, keys) {
      XCTAssertEqual(doc.renderKey(for: id), key)
      if let key { XCTAssertEqual(doc.strokeID(forRenderKey: key), id) }
    }
    // The model keeps the file's data: a later save would write the same strokes.
    XCTAssertEqual(doc.sketch.makeDocument(catalog: catalog).sketch.strokes.count, 4)
  }

  func testErasingALoadedStrokeHidesItUndoRestoresItAndRedoHidesItAgain() throws {
    let (doc, keys, log) = try loadedDocument()
    let key = try XCTUnwrap(keys[1])

    let erased = doc.delete(renderKeys: [key])
    XCTAssertEqual(erased, [doc.sketch.order[1]])
    XCTAssertEqual(doc.strokeCount, 3)
    XCTAssertTrue(doc.canUndo)
    XCTAssertTrue(doc.undoStack.hasUnsavedChanges)
    XCTAssertEqual(log.events.count, 1)
    XCTAssertEqual(log.events.last?.keys, [key])
    XCTAssertEqual(log.events.last?.visible, false)
    XCTAssertEqual(doc.undoStack.undoActionName, "Erase")

    doc.undo()
    XCTAssertEqual(doc.strokeCount, 4)
    XCTAssertEqual(log.events.count, 2)
    XCTAssertEqual(log.events.last?.keys, [key])
    XCTAssertEqual(log.events.last?.visible, true, "undo brings the loaded stroke back in the renderer")
    XCTAssertTrue(doc.canRedo)
    XCTAssertFalse(doc.undoStack.hasUnsavedChanges)

    doc.redo()
    XCTAssertEqual(doc.strokeCount, 3)
    XCTAssertEqual(log.events.count, 3)
    XCTAssertEqual(log.events.last?.keys, [key])
    XCTAssertEqual(log.events.last?.visible, false, "redo hides it again")
    XCTAssertFalse(doc.canRedo)
  }

  func testSeveralStrokesErasedTogetherAreOneUndoStep() throws {
    let (doc, keys, log) = try loadedDocument()
    let ids = [doc.sketch.order[0], doc.sketch.order[3]]
    XCTAssertEqual(doc.delete(ids), ids)
    XCTAssertEqual(doc.undoStack.done.count, 1)
    XCTAssertEqual(log.events.last?.keys.sorted(), [keys[0]!, keys[3]!].sorted())
    doc.undo()
    XCTAssertEqual(doc.strokeCount, 4)
    XCTAssertEqual(log.events.last?.keys.sorted(), [keys[0]!, keys[3]!].sorted())
    XCTAssertEqual(log.events.last?.visible, true)
  }

  func testErasingAStrokeWithoutGeometryIsUndoableButHidesNothing() throws {
    let (doc, _, log) = try loadedDocument()
    XCTAssertEqual(doc.delete([doc.sketch.order[2]]).count, 1)
    XCTAssertEqual(doc.strokeCount, 3)
    XCTAssertTrue(doc.canUndo)
    XCTAssertTrue(log.events.isEmpty, "there is nothing in the renderer to hide")
    doc.undo()
    XCTAssertEqual(doc.strokeCount, 4)
  }

  func testEraseIgnoresUnknownKeysAndStrokesThatAreAlreadyErased() throws {
    let (doc, keys, log) = try loadedDocument()
    XCTAssertTrue(doc.delete(renderKeys: [12345]).isEmpty)
    XCTAssertFalse(doc.canUndo, "no command is recorded for nothing")
    let id = doc.sketch.order[0]
    XCTAssertEqual(doc.delete([id, id]), [id], "a stroke listed twice is erased once")
    XCTAssertTrue(doc.delete([id]).isEmpty, "already erased")
    XCTAssertEqual(doc.undoStack.done.count, 1)
    XCTAssertEqual(log.events.count, 1)
    XCTAssertEqual(log.events.first?.keys, [try XCTUnwrap(keys[0])])
  }

  func testLoadReplacesWhatWasThereAndClearsUndoAndRedo() throws {
    let (doc, keys, _) = try loadedDocument()
    doc.delete(renderKeys: [keys[0]!])
    doc.undo()
    XCTAssertTrue(doc.canRedo)
    XCTAssertFalse(doc.canUndo)
    doc.delete(renderKeys: [keys[1]!])
    XCTAssertTrue(doc.canUndo)

    let tilt = document()
    var smaller = tilt
    smaller.sketch.strokes.removeLast(2)
    let loaded = try SketchLoader.load(document: smaller, catalog: catalog)
    doc.load(document: smaller, keys: loaded.keys)
    XCTAssertEqual(doc.strokeCount, 2)
    XCTAssertEqual(doc.sketch.order.count, 2)
    XCTAssertFalse(doc.canUndo, "loading clears undo")
    XCTAssertFalse(doc.canRedo, "loading clears redo")
    XCTAssertFalse(doc.undoStack.hasUnsavedChanges)
    XCTAssertNil(doc.strokeID(forRenderKey: try XCTUnwrap(keys[3])), "keys of the previous sketch are forgotten")
  }

  func testResetClearsEverythingTheSketchCarried() throws {
    var tilt = document()
    tilt.metadata.environmentPreset = UUID()
    tilt.thumbnail = Data([1, 2, 3])
    tilt.metadata.layers = [LayerInfo(name: "Main", visible: true, transform: .identity),
                            LayerInfo(name: "Extra", visible: false, transform: .identity)]
    let loaded = try SketchLoader.load(document: tilt, catalog: catalog)
    let doc = PaintDocument(catalog: catalog)
    doc.load(document: tilt, keys: loaded.keys)
    doc.delete(renderKeys: [loaded.keys[0]!])
    XCTAssertEqual(doc.sketch.layers.count, 2)
    XCTAssertNotNil(doc.sketch.thumbnail)

    doc.reset()
    XCTAssertEqual(doc.strokeCount, 0)
    XCTAssertTrue(doc.sketch.order.isEmpty)
    XCTAssertTrue(doc.sketch.strokes.isEmpty)
    XCTAssertEqual(doc.sketch.layers.count, 1)
    XCTAssertNil(doc.sketch.thumbnail)
    XCTAssertEqual(doc.sketch.metadata.environmentPreset, SketchMetadata().environmentPreset, "back to the new-sketch environment")
    XCTAssertNotEqual(tilt.metadata.environmentPreset, SketchMetadata().environmentPreset)
    XCTAssertTrue(doc.sketch.metadata.brushIndex.isEmpty)
    XCTAssertFalse(doc.canUndo)
    XCTAssertFalse(doc.canRedo)
    XCTAssertFalse(doc.undoStack.hasUnsavedChanges)
    XCTAssertNil(doc.strokeID(forRenderKey: loaded.keys[0]!))
    XCTAssertTrue(doc.delete(renderKeys: [loaded.keys[1]!]).isEmpty, "nothing left to erase")
    XCTAssertTrue(doc.sketch.makeDocument(catalog: catalog).sketch.strokes.isEmpty)
  }
}

// MARK: - The app model and the session

@MainActor
final class EditableSketchTests: XCTestCase {
  /// Waits for strokes the render thread committed to reach the document (they hop to the main actor).
  private func waitUntil(_ what: String, timeout: Double = 5, _ condition: () -> Bool) async throws {
    let deadline = Date().addingTimeInterval(timeout)
    while !condition() {
      if Date() > deadline { XCTFail("timed out waiting for \(what)"); return }
      try await Task.sleep(for: .milliseconds(10))
    }
  }

  /// A hand that sweeps along +X pinching during each interval, 20 cm in 1 s.
  private func sweepingHand(pinches: [ClosedRange<Double>]) -> HandSource {
    PaintDemo.scriptedHand(pinches: pinches) { t in Vec3(-0.5 + 0.2 * Float(t), 1.35, -0.5) }
  }

  private func paintSettings(for model: AppModel, size: Float = 0.2) throws -> PaintSettings {
    let marker = try XCTUnwrap(model.catalog.descriptor(named: "Marker"))
    var s = PaintSettings(brush: marker.guid, color: SIMD4(1, 0.15, 0.15, 1), size: size)
    s.paintingEnabled = true
    return s
  }

  // MARK: Loading (SAV-29)

  func testOpenFeedsTheRendererAndTheEditableModelFromOneFile() async throws {
    let model = AppModel()
    let url = try writeDocument(document())
    let outcome = await model.open(url: url, name: "Synthetic")
    XCTAssertEqual(outcome, .loaded)
    guard case .loaded(let name, let strokes, _, _, let skipped) = model.loadState else {
      return XCTFail("loadState is \(model.loadState)")
    }
    XCTAssertEqual(name, "Synthetic")
    XCTAssertEqual(strokes, 3, "geometry for three of the four records")
    XCTAssertEqual(skipped, 1)
    XCTAssertEqual(model.document.strokeCount, 4, "the model holds every record, including the one without geometry")
    XCTAssertFalse(model.document.canUndo)
    XCTAssertEqual(model.session.contentName, "Synthetic")
  }

  func testAFixtureLoadsEveryGeneratedStrokeIntoTheModel() async throws {
    let model = AppModel()
    let sample = try XCTUnwrap(model.sketches.first { $0.name == "Marker" } ?? model.sketches.first)
    await model.select(sample).value
    guard case .loaded(_, let strokes, _, _, let skipped) = model.loadState else {
      return XCTFail("loadState is \(model.loadState)")
    }
    XCTAssertGreaterThan(strokes, 0)
    XCTAssertEqual(model.document.strokeCount, strokes + skipped, "every record is a model stroke")
    if skipped == 0 { XCTAssertEqual(model.document.strokeCount, strokes) }
    XCTAssertEqual(model.selectedSketchID, sample.id)
    // Every loaded stroke can be erased by its render key, one undo step each.
    let id = try XCTUnwrap(model.document.sketch.order.first { model.document.renderKey(for: $0) != nil })
    let key = try XCTUnwrap(model.document.renderKey(for: id))
    XCTAssertEqual(model.document.delete(renderKeys: [key]), [id])
    XCTAssertEqual(model.document.strokeCount, strokes + skipped - 1)
    model.document.undo()
    XCTAssertEqual(model.document.strokeCount, strokes + skipped)
  }

  func testALoadFailureShowsInLoadStateAndLeavesTheCurrentSketchAlone() async throws {
    let model = AppModel()
    await model.open(url: try writeDocument(document()), name: "Synthetic")
    XCTAssertEqual(model.document.strokeCount, 4)
    let missing = FileManager.default.temporaryDirectory.appendingPathComponent("does-not-exist-\(UUID()).tilt")
    let outcome = await model.open(url: missing, name: "Missing")
    XCTAssertEqual(outcome, .failed)
    guard case .failed(let message) = model.loadState else { return XCTFail("loadState is \(model.loadState)") }
    XCTAssertTrue(message.hasPrefix("Missing: "), message)
    XCTAssertEqual(model.document.strokeCount, 4, "the open sketch is still the document")
    XCTAssertEqual(model.session.contentName, "Synthetic")
  }

  func testAFailedSelectRestoresTheSelection() async throws {
    let model = AppModel()
    let first = try XCTUnwrap(model.sketches.first)
    await model.select(first).value
    XCTAssertEqual(model.selectedSketchID, first.id)
    let bad = BundledSketch(id: "bad", name: "Bad", url: FileManager.default.temporaryDirectory.appendingPathComponent("nope-\(UUID()).tilt"))
    await model.select(bad).value
    guard case .failed = model.loadState else { return XCTFail("loadState is \(model.loadState)") }
    XCTAssertEqual(model.selectedSketchID, first.id)
  }

  func testANewCanvasWhileASketchIsLoadingWins() async throws {
    let model = AppModel()
    let sample = try XCTUnwrap(model.sketches.first)
    let task = model.select(sample)
    XCTAssertEqual(model.loadState, .loading(sample.name), "the state changes at once, not when the task starts")
    model.newCanvas()
    await task.value
    XCTAssertEqual(model.loadState, .idle)
    XCTAssertEqual(model.document.strokeCount, 0)
    XCTAssertNil(model.selectedSketchID)
    XCTAssertEqual(model.session.contentName, "Blank canvas")
  }

  func testTheLastOpenWins() async throws {
    let model = AppModel()
    var small = document()
    small.sketch.strokes.removeLast(3)
    let a = BundledSketch(id: "a", name: "A", url: try writeDocument(document()))
    let b = BundledSketch(id: "b", name: "B", url: try writeDocument(small))
    let first = model.select(a)
    let second = model.select(b)
    await first.value
    await second.value
    XCTAssertEqual(model.selectedSketchID, "b")
    XCTAssertEqual(model.document.strokeCount, 1, "B has one stroke; A, slower or not, did not replace it")
    XCTAssertEqual(model.session.contentName, "B")
    guard case .loaded(let name, _, _, _, _) = model.loadState else { return XCTFail("loadState is \(model.loadState)") }
    XCTAssertEqual(name, "B")
  }

  // MARK: Sketch clock (SAV-32)

  func testOpeningASketchContinuesTheClockAfterItsLastTimestamp() async throws {
    let model = AppModel()
    XCTAssertEqual(model.session.sketchClock.offsetMs, 0)
    await model.open(url: try writeDocument(document()), name: "Synthetic")
    XCTAssertEqual(model.session.sketchClock.offsetMs, 5_351, "last control point is 5350 ms")
  }

  func testNewCanvasResetsDocumentRendererContentAndClock() async throws {
    let model = AppModel()
    await model.open(url: try writeDocument(document()), name: "Synthetic")
    model.document.delete([model.document.sketch.order[0]])
    XCTAssertTrue(model.document.canUndo)
    XCTAssertGreaterThan(model.session.sketchClock.offsetMs, 0)

    model.newCanvas()
    XCTAssertEqual(model.document.strokeCount, 0)
    XCTAssertTrue(model.document.sketch.order.isEmpty)
    XCTAssertFalse(model.document.canUndo)
    XCTAssertFalse(model.document.canRedo)
    XCTAssertEqual(model.session.sketchClock.offsetMs, 0)
    XCTAssertEqual(model.session.contentName, "Blank canvas")
    XCTAssertEqual(model.loadState, .idle)
    XCTAssertNil(model.selectedSketchID)
  }

  func testStrokesPaintedOverALoadedSketchSortAfterItAndSaveInFileOrder() async throws {
    let model = AppModel()
    await model.open(url: try writeDocument(document()), name: "Synthetic")
    model.session.paintSettings.value = try paintSettings(for: model)
    let commits = CommitLog()
    let forward = model.session.strokeSink.handler
    model.session.strokeSink.handler = { commit in commits.add(commit); forward?(commit) }

    let controller = model.session.makeController(hands: sweepingHand(pinches: [0.3 ... 0.8, 1.2 ... 1.7]))
    let rig = try OffscreenRig(controller: controller, catalog: model.catalog)
    rig.run(seconds: 2.2)
    try await waitUntil("two painted strokes in the document") { model.document.strokeCount == 6 }

    XCTAssertEqual(commits.all.count, 2)
    for c in commits.all {
      XCTAssertGreaterThan(c.record.controlPoints[0].timestampMs, 5_350, "after every loaded timestamp")
    }
    XCTAssertEqual(Int(commits.all[0].record.controlPoints[0].timestampMs), 5_351 + 300, accuracy: 25)
    XCTAssertEqual(model.document.undoStack.done.count, 2, "the loaded strokes are not undo steps, the painted ones are")

    // What a save would write: head timestamps never go back, loaded strokes first, painted ones after.
    let saved = model.document.sketch.makeDocument(catalog: model.catalog)
    let heads = saved.sketch.strokes.map(\.headTimestampMs)
    XCTAssertEqual(heads.count, 6)
    XCTAssertEqual(heads, heads.sorted(), "TB would log \"Bad timing data\" and re-sort a sketch that is out of order")
    XCTAssertEqual(Array(heads.prefix(4)), [100, 700, 4_000, 5_000])

    // An erased loaded stroke is not saved; undo of the erase puts it back.
    let id = model.document.sketch.order[1]
    model.document.delete([id])
    XCTAssertEqual(model.document.sketch.makeDocument(catalog: model.catalog).sketch.strokes.count, 5)
    model.document.undo()
    XCTAssertEqual(model.document.sketch.makeDocument(catalog: model.catalog).sketch.strokes.count, 6)
  }

  func testOpeningASketchWhileTheSpaceIsOpenMovesTheRunningControllersClock() async throws {
    let model = AppModel()
    model.session.paintSettings.value = try paintSettings(for: model)
    let commits = CommitLog()
    let controller = model.session.makeController(hands: sweepingHand(pinches: [1.3 ... 1.8]))
    let forward = controller.onStrokeCommitted
    controller.onStrokeCommitted = { commit in commits.add(commit); forward?(commit) }
    let rig = try OffscreenRig(controller: controller, catalog: model.catalog)
    rig.run(seconds: 1.0)                      // the controller's clock is running, no stroke yet
    await model.open(url: try writeDocument(document()), name: "Synthetic")
    rig.run(seconds: 1.2)
    let head = Int(try XCTUnwrap(commits.all.first).record.controlPoints[0].timestampMs)
    // The clock was set to 5351 ms at the first frame after the load (about 1.01 s), so 1.3 s is about 5640.
    XCTAssertEqual(head, 5_351 + 290, accuracy: 40)
  }

  func testTheClockSurvivesTheSpaceReopeningAndANewController() async throws {
    // The immersive space creates a new StrokeController each time it opens; the document's clock must not restart.
    let model = AppModel()
    model.session.paintSettings.value = try paintSettings(for: model)

    let first = model.session.makeController(hands: sweepingHand(pinches: [0.3 ... 0.8]))
    OffscreenRigRunner.run(first, model: model, seconds: 1.2)
    try await waitUntil("the first stroke") { model.document.strokeCount == 1 }
    XCTAssertEqual(Int(model.session.sketchClock.offsetMs), 801, accuracy: 25, "one past the first stroke's last point")

    let second = model.session.makeController(hands: sweepingHand(pinches: [0.3 ... 0.8]))
    let commits = CommitLog()
    second.onStrokeCommitted = { commits.add($0) }
    OffscreenRigRunner.run(second, model: model, seconds: 1.2)
    let head = Int(try XCTUnwrap(commits.all.first).record.controlPoints[0].timestampMs)
    XCTAssertEqual(head, 801 + 300, accuracy: 30, "the new controller continues after the first stroke")

    model.newCanvas()
    XCTAssertEqual(model.session.sketchClock.offsetMs, 0)
    let third = model.session.makeController(hands: sweepingHand(pinches: [0.3 ... 0.8]))
    let again = CommitLog()
    third.onStrokeCommitted = { again.add($0) }
    OffscreenRigRunner.run(third, model: model, seconds: 1.2)
    XCTAssertEqual(Int(try XCTUnwrap(again.all.first).record.controlPoints[0].timestampMs), 300, accuracy: 25,
                   "a new canvas starts the clock over")
  }

  // MARK: Undo grouping

  func testAStrokeSplitAtTheVertexLimitUndoesTogetherWithItsFirstPart() async throws {
    let model = AppModel()
    let marker = try XCTUnwrap(model.catalog.descriptor(named: "Marker"))
    var s = PaintSettings(brush: marker.guid, color: SIMD4(1, 0.15, 0.15, 1), size: 0.05)
    s.paintingEnabled = true
    model.session.paintSettings.value = s
    let commits = CommitLog()
    let forward = model.session.strokeSink.handler
    model.session.strokeSink.handler = { commit in commits.add(commit); forward?(commit) }

    // 20 turns at 1.5 m/s with a thin Marker overflow the quad strip once.
    let hands = PaintDemo.circleHands(radius: 0.15, pinchFrom: 0.3, pinchTo: 12.3, turns: 20)
    let controller = model.session.makeController(hands: hands)
    let rig = try OffscreenRig(controller: controller, catalog: model.catalog)
    rig.run(seconds: 12.6)
    let pieces = commits.all.count
    XCTAssertGreaterThanOrEqual(pieces, 2, "the stroke was split at the vertex limit")
    try await waitUntil("every piece in the document") { model.document.strokeCount == pieces }

    XCTAssertEqual(model.document.undoStack.done.count, 1, "one step for the whole pinch")
    model.document.undo()
    XCTAssertEqual(model.document.strokeCount, 0, "the continuation went with the first part")
    model.document.redo()
    XCTAssertEqual(model.document.strokeCount, pieces)
  }
}

/// Runs a controller for a while against an offscreen engine.
@MainActor
private enum OffscreenRigRunner {
  static func run(_ controller: StrokeController, model: AppModel, seconds: Double) {
    guard let rig = try? OffscreenRig(controller: controller, catalog: model.catalog) else {
      return XCTFail("no Metal device or shader library")
    }
    rig.run(seconds: seconds)
  }
}
