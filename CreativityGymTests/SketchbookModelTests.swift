// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// The Sketchbook window's model: listing, opening, saving now, copying, renaming, deleting to Recently Deleted and
// restoring, importing from Files. They run against a temporary sketches folder, so nothing touches the app's own.

import BrushKit
import PlumeMath
import PlumeRender
import StrokeKit
import TiltFormat
import XCTest
@testable import CreativityGym

@MainActor
final class SketchbookModelTests: XCTestCase {
  private func tempStore() throws -> SketchStore {
    let dir = FileManager.default.temporaryDirectory
      .appendingPathComponent("plume-book-\(UUID().uuidString)", isDirectory: true)
      .appendingPathComponent("Sketches", isDirectory: true)
    addTeardownBlock { try? FileManager.default.removeItem(at: dir.deletingLastPathComponent()) }
    return try SketchStore(directory: dir)
  }

  private func tempDefaults() -> UserDefaults {
    let suite = "plume.tests.\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: suite)!
    addTeardownBlock { defaults.removePersistentDomain(forName: suite) }
    return defaults
  }

  private func paintAStroke(_ model: AppModel, key: UInt64) {
    let cps = (0 ..< 8).map { i in
      ControlPoint(position: Vec3(Float(key), 12 + 0.8 * Float(i), 5), orientation: .identity, pressure: 1, timestampMs: 50 * UInt32(i))
    }
    var record = StrokeRecord(brushIndex: 0, color: SIMD4(1, 0, 0, 1), brushSize: 0.5, controlPoints: cps)
    record.brushScale = 1
    model.document.committed(StrokeCommit(key: key, record: record, brushGuid: model.selectedBrush))
  }

  private func makeBook(strokes: Int = 0) async throws -> (SketchbookModel, AppModel, SketchStore) {
    let store = try tempStore()
    let model = AppModel(defaults: tempDefaults(), store: store)
    for i in 0 ..< strokes { paintAStroke(model, key: UInt64(i + 1)) }
    await model.autosave?.flushAndWait()
    return (SketchbookModel(model: model), model, store)
  }

  func testTheListShowsSavedSketchesNewestFirst() async throws {
    let (book, model, store) = try await makeBook(strokes: 1)
    XCTAssertEqual(book.items.map(\.name), ["Untitled 1"])
    XCTAssertEqual(book.selected?.name, "Untitled 1", "the first sketch is selected, so its diorama shows")
    model.newCanvas()
    paintAStroke(model, key: 1)
    await model.autosave?.flushAndWait()
    try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSinceNow: -600)],
                                          ofItemAtPath: store.url(named: "Untitled 1.tilt").path)
    book.refresh()
    XCTAssertEqual(book.items.map(\.name), ["Untitled 2", "Untitled 1"])
  }

  func testTheSamplesTabListsTheBundledSketches() async throws {
    let (book, model, _) = try await makeBook()
    XCTAssertEqual(book.hasSamples, !model.sketches.isEmpty)
    guard book.hasSamples else { return }
    book.tab = .samples
    XCTAssertEqual(book.items.map(\.name), model.sketches.map(\.name))
    XCTAssertTrue(book.items.allSatisfy { $0.kind == .sample })
  }

  func testOpeningASavedSketchLoadsItAndMakesItCurrent() async throws {
    let (book, model, store) = try await makeBook(strokes: 3)
    model.newCanvas()
    XCTAssertEqual(model.document.strokeCount, 0)
    book.refresh()
    let item = try XCTUnwrap(book.items.first)
    await book.open(item)
    XCTAssertEqual(model.document.strokeCount, 3)
    XCTAssertEqual(model.autosave?.currentURL?.lastPathComponent, store.list().first?.url.lastPathComponent)
    XCTAssertTrue(book.isCurrent(item))
  }

  func testSaveNowWritesTheSketchBeingPainted() async throws {
    let (book, model, store) = try await makeBook()
    await book.saveNow()
    XCTAssertEqual(book.message, "Nothing to save yet: paint something first.")
    paintAStroke(model, key: 1)
    await book.saveNow()
    XCTAssertEqual(store.list().count, 1)
    XCTAssertEqual(book.message, "Saved Untitled 1.")
    XCTAssertEqual(book.items.count, 1)
  }

  func testSaveACopyLeavesTheCurrentSketchOpenAndWritesAnotherFile() async throws {
    let (book, model, store) = try await makeBook(strokes: 2)
    paintAStroke(model, key: 9)   // an unsaved change: the copy must include it
    await book.saveCopy()
    XCTAssertEqual(Set(store.list().map(\.name)), ["Untitled 1", "Untitled 1 copy"])
    XCTAssertEqual(model.autosave?.currentURL?.lastPathComponent, "Untitled 1.tilt", "you keep painting the original")
    let copy = try TiltDocument(contentsOf: store.url(named: "Untitled 1 copy.tilt"))
    XCTAssertEqual(copy.sketch.strokes.count, 3)
    XCTAssertEqual(book.selected?.name, "Untitled 1 copy")
  }

  func testRenamingTheCurrentSketchKeepsSavingToTheNewName() async throws {
    let (book, model, store) = try await makeBook(strokes: 1)
    let item = try XCTUnwrap(book.items.first)
    await book.rename(item, to: "My/Garden")
    XCTAssertEqual(model.autosave?.currentURL?.lastPathComponent, "My-Garden.tilt")
    paintAStroke(model, key: 2)
    await model.autosave?.flushAndWait()
    XCTAssertEqual(store.list().map(\.name), ["My-Garden"], "no stray file under the old name")
    XCTAssertEqual(try TiltDocument(contentsOf: store.url(named: "My-Garden.tilt")).sketch.strokes.count, 2)
  }

  func testDeletingMovesToRecentlyDeletedAndRestoreBringsItBack() async throws {
    let (book, model, store) = try await makeBook(strokes: 2)
    let item = try XCTUnwrap(book.items.first)
    book.moveToTrash(item)
    XCTAssertTrue(store.list().isEmpty)
    XCTAssertEqual(book.trashCount, 1)
    XCTAssertEqual(model.document.strokeCount, 0, "deleting the open sketch starts a blank canvas")
    XCTAssertNil(model.autosave?.currentURL)
    // Nothing is written back to the deleted name, even after the autosave timer would have fired.
    await model.autosave?.flushAndWait()
    XCTAssertTrue(store.list().isEmpty)

    book.tab = .recentlyDeleted
    let trashed = try XCTUnwrap(book.items.first)
    XCTAssertEqual(trashed.kind, .trashed)
    book.restore(trashed)
    XCTAssertEqual(book.tab, .mySketches)
    XCTAssertEqual(book.items.map(\.name), ["Untitled 1"])
    XCTAssertEqual(try TiltDocument(contentsOf: store.url(named: "Untitled 1.tilt")).sketch.strokes.count, 2)
  }

  func testDeleteForGoodOnlyWorksOnDeletedSketches() async throws {
    let (book, _, store) = try await makeBook(strokes: 1)
    let saved = try XCTUnwrap(book.items.first)
    book.deleteForever(saved)   // not in Recently Deleted: refused
    XCTAssertEqual(store.list().count, 1)
    book.moveToTrash(saved)
    book.tab = .recentlyDeleted
    let trashed = try XCTUnwrap(book.items.first)
    book.deleteForever(trashed)
    XCTAssertTrue(book.items.isEmpty)
    XCTAssertEqual(book.trashCount, 0)
  }

  func testDuplicateAddsACopyAndSamplesCanBeAddedToMySketches() async throws {
    let (book, model, store) = try await makeBook(strokes: 1)
    let item = try XCTUnwrap(book.items.first)
    await book.duplicate(item)
    XCTAssertEqual(Set(store.list().map(\.name)), ["Untitled 1", "Untitled 1 copy"])
    guard let sample = model.sketches.first else { return }
    book.tab = .samples
    await book.duplicate(try XCTUnwrap(book.items.first { $0.name == sample.name }))
    XCTAssertTrue(store.list().contains { $0.name == sample.name })
    XCTAssertEqual(book.tab, .mySketches)
  }

  func testImportingAFileCopiesItIntoMySketchesAndOpensIt() async throws {
    let (book, model, store) = try await makeBook()
    // A sketch from "Files": one of the bundled samples, copied out of the bundle first.
    guard let sample = model.sketches.first else { return }
    let outside = FileManager.default.temporaryDirectory.appendingPathComponent("plume-import-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: outside, withIntermediateDirectories: true)
    addTeardownBlock { try? FileManager.default.removeItem(at: outside) }
    let source = outside.appendingPathComponent("From Files.tilt")
    try FileManager.default.copyItem(at: sample.url, to: source)
    await book.importFile(source)
    XCTAssertEqual(store.list().map(\.name), ["From Files"])
    XCTAssertGreaterThan(model.document.strokeCount, 0)
    XCTAssertEqual(book.selected?.name, "From Files")
    XCTAssertTrue(FileManager.default.fileExists(atPath: source.path), "the original is never changed")

    // Something that is not a sketch is refused with a message and leaves nothing behind.
    let bogus = outside.appendingPathComponent("notes.tilt")
    try Data("not a sketch".utf8).write(to: bogus)
    await book.importFile(bogus)
    XCTAssertNotNil(book.message)
    XCTAssertEqual(store.list().map(\.name), ["From Files"])
  }

  func testNewSketchStartsABlankCanvasAndKeepsTheOldOne() async throws {
    let (book, model, store) = try await makeBook(strokes: 2)
    book.newSketch()
    XCTAssertEqual(model.document.strokeCount, 0)
    XCTAssertEqual(store.list().count, 1)
    XCTAssertEqual(book.items.count, 1)
  }

  func testTheDioramaPicturesAreCachedPerVersionOfTheFile() throws {
    let a = FileManager.default.temporaryDirectory.appendingPathComponent("Key Test \(UUID().uuidString).tilt")
    try Data("one".utf8).write(to: a)
    addTeardownBlock { try? FileManager.default.removeItem(at: a) }
    let first = DioramaThumbnails.key(for: a)
    XCTAssertEqual(first, DioramaThumbnails.key(for: a), "stable for an unchanged file")
    try Data("two two".utf8).write(to: a)
    try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSinceNow: 60)], ofItemAtPath: a.path)
    XCTAssertNotEqual(first, DioramaThumbnails.key(for: a), "a changed sketch gets a new picture")
    XCTAssertFalse(first.contains(" "), "safe as a file name")
  }
}
