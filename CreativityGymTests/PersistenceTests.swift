// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.

import BrushKit
import PlumeMath
import PlumeRender
import StrokeKit
import TiltFormat
import XCTest
@testable import CreativityGym

@MainActor
final class PersistenceTests: XCTestCase {
  private func tempStore() throws -> SketchStore {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("plume-store-\(UUID().uuidString)", isDirectory: true)
    addTeardownBlock { try? FileManager.default.removeItem(at: dir) }
    return try SketchStore(directory: dir)
  }

  private func tempDefaults() -> UserDefaults {
    let suite = "plume.tests.\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: suite)!
    addTeardownBlock { defaults.removePersistentDomain(forName: suite) }
    return defaults
  }

  /// A stroke arrives from the render thread, as in the palette tests.
  private func paintAStroke(_ model: AppModel, key: UInt64, y: Float = 12) {
    let cps = (0 ..< 8).map { i in
      ControlPoint(position: Vec3(Float(key), y + 0.8 * Float(i), 5), orientation: .identity, pressure: 1, timestampMs: 50 * UInt32(i))
    }
    var record = StrokeRecord(brushIndex: 0, color: SIMD4(1, 0, 0, 1), brushSize: 0.5, controlPoints: cps)
    record.brushScale = 1
    model.document.committed(StrokeCommit(key: key, record: record, brushGuid: model.selectedBrush))
  }

  func testANewSketchHasNoFileUntilItHasAStroke() async throws {
    let store = try tempStore()
    let model = AppModel(defaults: tempDefaults(), store: store)
    let autosave = try XCTUnwrap(model.autosave)
    autosave.noteChange()
    await autosave.flushAndWait()
    XCTAssertTrue(store.list().isEmpty, "no empty Untitled files")

    paintAStroke(model, key: 1)
    await autosave.flushAndWait()
    XCTAssertEqual(store.list().map(\.name), ["Untitled 1"])
    XCTAssertEqual(autosave.currentURL?.lastPathComponent, "Untitled 1.tilt")
    if case .saved = autosave.status {} else { XCTFail("status \(autosave.status)") }
  }

  func testStrokesSurviveARelaunch() async throws {
    let store = try tempStore()
    let defaults = tempDefaults()
    let first = AppModel(defaults: defaults, store: store)
    paintAStroke(first, key: 1)
    paintAStroke(first, key: 2)
    await first.autosave?.flushAndWait()

    let second = AppModel(defaults: defaults, store: store)
    XCTAssertEqual(second.document.strokeCount, 0)
    let restored = await second.restoreLastSketch()
    XCTAssertTrue(restored)
    XCTAssertEqual(second.document.strokeCount, 2)
    XCTAssertEqual(second.autosave?.currentURL?.lastPathComponent, "Untitled 1.tilt", "painting on continues in the same file")
    paintAStroke(second, key: 3)
    await second.autosave?.flushAndWait()
    XCTAssertEqual(store.list().count, 1, "no second file")
    let third = AppModel(defaults: defaults, store: store)
    _ = await third.restoreLastSketch()
    XCTAssertEqual(third.document.strokeCount, 3)
  }

  func testRestoreDoesNothingWithoutASavedSketch() async throws {
    let model = AppModel(defaults: tempDefaults(), store: try tempStore())
    let restored = await model.restoreLastSketch()
    XCTAssertFalse(restored)
  }

  func testUndoneStrokesAreNotSaved() async throws {
    let store = try tempStore()
    let defaults = tempDefaults()
    let model = AppModel(defaults: defaults, store: store)
    paintAStroke(model, key: 1)
    paintAStroke(model, key: 2)
    model.document.undo()
    await model.autosave?.flushAndWait()
    let again = AppModel(defaults: defaults, store: store)
    _ = await again.restoreLastSketch()
    XCTAssertEqual(again.document.strokeCount, 1)
  }

  func testNewCanvasKeepsTheOldSketchAndStartsAFreshOne() async throws {
    let store = try tempStore()
    let model = AppModel(defaults: tempDefaults(), store: store)
    paintAStroke(model, key: 1)
    model.newCanvas()
    XCTAssertEqual(model.document.strokeCount, 0)
    XCTAssertNil(model.autosave?.currentURL)
    await model.autosave?.flushAndWait()
    XCTAssertEqual(store.list().count, 1, "the sketch left behind was written")

    paintAStroke(model, key: 1)
    await model.autosave?.flushAndWait()
    XCTAssertEqual(Set(store.list().map(\.name)), ["Untitled 1", "Untitled 2"])
  }

  func testOpeningAnotherSketchSavesTheCurrentOneFirst() async throws {
    let store = try tempStore()
    let defaults = tempDefaults()
    let model = AppModel(defaults: defaults, store: store)
    paintAStroke(model, key: 1)
    await model.autosave?.flushAndWait()
    model.newCanvas()
    paintAStroke(model, key: 1)
    paintAStroke(model, key: 2)
    await model.autosave?.flushAndWait()
    let first = try XCTUnwrap(store.list().first { $0.name == "Untitled 1" })

    paintAStroke(model, key: 3)   // unsaved change on the second sketch
    let outcome = await model.open(url: first.url, name: first.name)
    XCTAssertEqual(outcome, .loaded)
    XCTAssertEqual(model.document.strokeCount, 1)
    await model.autosave?.flushAndWait()
    let second = try XCTUnwrap(store.list().first { $0.name == "Untitled 2" })
    let doc = try TiltDocument(contentsOf: second.url)
    XCTAssertEqual(doc.sketch.strokes.count, 3, "the change was not lost when the other sketch opened")
  }

  func testTheNestIsSavedWithTheSketchAndComesBack() async throws {
    let store = try tempStore()
    let defaults = tempDefaults()
    let model = AppModel(defaults: defaults, store: store)
    paintAStroke(model, key: 1)
    let nest = try XCTUnwrap(NestSpec(map: Sim3.zoom(by: 0.25, about: SIMD3(1, 2, 3))))
    model.session.onNestChange?(nest)   // what the render thread reports when "Nest here" is tapped
    XCTAssertEqual(model.document.sketch.nest?.ratio ?? 0, 0.25, accuracy: 1e-12)
    await model.autosave?.flushAndWait()

    let again = AppModel(defaults: defaults, store: store)
    _ = await again.restoreLastSketch()
    XCTAssertEqual(again.document.sketch.nest?.ratio ?? 0, 0.25, accuracy: 1e-12)
    XCTAssertEqual(again.session.zoomNest?.ratio ?? 0, 0.25, accuracy: 1e-12, "the session hands it to the engine")

    again.newCanvas()
    XCTAssertNil(again.session.zoomNest, "a new canvas has no nest")
  }

  func testAFileFromOutsideIsCopiedAndTheOriginalIsLeftAlone() async throws {
    let store = try tempStore()
    let model = AppModel(defaults: tempDefaults(), store: store)
    paintAStroke(model, key: 1)
    paintAStroke(model, key: 2)
    let source = try XCTUnwrap(model.makeSaveDocument())
    let elsewhere = FileManager.default.temporaryDirectory.appendingPathComponent("plume-ext-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: elsewhere, withIntermediateDirectories: true)
    addTeardownBlock { try? FileManager.default.removeItem(at: elsewhere) }
    let file = elsewhere.appendingPathComponent("Garden.tilt")
    try source.write(to: file)
    let before = try Data(contentsOf: file)

    let other = AppModel(defaults: tempDefaults(), store: store)
    let outcome = await other.openExternal(file)
    XCTAssertEqual(outcome, .loaded)
    XCTAssertEqual(other.document.strokeCount, 2)
    XCTAssertEqual(store.list().map(\.name), ["Garden"])
    XCTAssertEqual(other.autosave?.currentURL?.lastPathComponent, "Garden.tilt")
    paintAStroke(other, key: 3)
    await other.autosave?.flushAndWait()
    XCTAssertEqual(try Data(contentsOf: file), before, "the original file is never changed")
    XCTAssertEqual(try TiltDocument(contentsOf: store.url(named: "Garden.tilt")).sketch.strokes.count, 3)
  }

  func testAFileThatIsNotASketchLeavesNothingBehind() async throws {
    let store = try tempStore()
    let model = AppModel(defaults: tempDefaults(), store: store)
    let junk = FileManager.default.temporaryDirectory.appendingPathComponent("notes-\(UUID().uuidString).tilt")
    try Data("this is not a sketch".utf8).write(to: junk)
    addTeardownBlock { try? FileManager.default.removeItem(at: junk) }
    let outcome = await model.openExternal(junk)
    XCTAssertEqual(outcome, .failed)
    XCTAssertTrue(store.list().isEmpty)
    if case .failed = model.loadState {} else { XCTFail("the failure shows in the Studio window") }
  }

  func testDeletingTheCurrentSketchStartsANewFileNextTime() async throws {
    let store = try tempStore()
    let model = AppModel(defaults: tempDefaults(), store: store)
    paintAStroke(model, key: 1)
    await model.autosave?.flushAndWait()
    let entry = try XCTUnwrap(store.list().first)
    model.autosave?.delete(entry)
    XCTAssertTrue(store.list().isEmpty)
    XCTAssertNil(model.autosave?.currentURL)
    XCTAssertNil(model.autosave?.lastOpenedURL)
    paintAStroke(model, key: 2)
    await model.autosave?.flushAndWait()
    XCTAssertEqual(store.list().count, 1)
  }

  // MARK: Store

  func testNamesAreUniqueAndSafe() throws {
    let store = try tempStore()
    XCTAssertEqual(store.newFileURL().lastPathComponent, "Untitled 1.tilt")
    try Data().write(to: store.url(named: "Untitled 1.tilt"))
    XCTAssertEqual(store.newFileURL().lastPathComponent, "Untitled 2.tilt")
    XCTAssertEqual(store.uniqueURL(base: "Garden").lastPathComponent, "Garden.tilt")
    try Data().write(to: store.url(named: "Garden.tilt"))
    XCTAssertEqual(store.uniqueURL(base: "Garden").lastPathComponent, "Garden 2.tilt")
    XCTAssertEqual(SketchStore.sanitized("a/b:c"), "a-b-c")
    XCTAssertEqual(SketchStore.sanitized("...hidden"), "hidden")
    XCTAssertEqual(SketchStore.sanitized("   "), "Untitled")
    XCTAssertEqual(SketchStore.sanitized(String(repeating: "x", count: 300)).count, 120)
  }

  func testTheListSkipsTemporaryAndForeignFiles() throws {
    let store = try tempStore()
    try Data().write(to: store.url(named: "Real.tilt"))
    try Data().write(to: store.url(named: ".Real.tilt.ABC.part"))
    try Data().write(to: store.url(named: "notes.txt"))
    XCTAssertEqual(store.list().map(\.name), ["Real"])
    XCTAssertTrue(store.contains(store.url(named: "Real.tilt")))
    XCTAssertFalse(store.contains(FileManager.default.temporaryDirectory.appendingPathComponent("Real.tilt")))
  }

  // MARK: Diagnostics

  func testTheDiagnosticsReportHasTheFactsAndNothingPersonal() throws {
    var s = DiagnosticsSnapshot()
    s.version = "0.1.0"; s.build = "42"; s.system = "visionOS 26.1"; s.device = "RealityDevice14,1"; s.thermal = "nominal"
    s.memoryAvailableMB = 1800
    s.spaceOpen = true; s.immersion = "Full"; s.scene = "Dress Form"; s.brush = "Light"; s.strokes = 12
    s.trigger = "system pinch"; s.paintingHand = "right"; s.tracking = "hands ok"; s.leftTracked = true; s.rightTracked = true
    s.pinchVerdict = "paint"; s.pinchesPainted = 9; s.pinchesBlocked = 2; s.pinchesFromCanvas = 11; s.confirmLagMs = 48
    s.frames = 900; s.lastFrameMs = 8.3
    s.zoomScale = 2.5; s.zoomDepth = 3; s.nestRatio = 0.25; s.levelsDrawn = 7; s.autoZoom = 0.2
    s.autosave = "saved 4 s ago"; s.load = "no sketch loading"
    let text = DiagnosticsReport.text(s)
    for expected in ["Create Brush 0.1.0 (42)", "visionOS 26.1", "RealityDevice14,1", "1800 MB free", "scene Dress Form", "brush Light",
                     "9 painted", "confirm lag 48 ms", "last frame 8.3 ms", "level 3", "nested", "7 drawn", "auto 0.20 levels/s",
                     "saved 4 s ago"] {
      XCTAssertTrue(text.contains(expected), "missing \(expected) in:\n\(text)")
    }
    XCTAssertFalse(text.contains("nil"))
    XCTAssertFalse(text.contains("Optional"))
  }

  func testTheSnapshotOfARealModelIsFilledIn() throws {
    let model = AppModel(defaults: tempDefaults(), store: nil)
    let s = model.diagnosticsSnapshot()
    XCTAssertFalse(s.version.isEmpty)
    XCTAssertTrue(s.system.hasPrefix("visionOS"))
    XCTAssertFalse(s.device.isEmpty)
    XCTAssertEqual(s.brush, "Light")
    XCTAssertEqual(s.autosave, "off")
    XCTAssertFalse(DiagnosticsReport.text(s).isEmpty)
  }
}
