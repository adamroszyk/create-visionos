// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.

import MiniZip
import PlumeMath
import TiltFormat
import XCTest
@testable import StudioKit

private let fixtures = URL(fileURLWithPath: #filePath)
  .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
  .appendingPathComponent("Fixtures/TiltBrush")

private func makeLibrary(_ test: XCTestCase) throws -> SketchLibrary {
  let dir = FileManager.default.temporaryDirectory.appendingPathComponent("plume-studiokit-\(UUID().uuidString)")
  try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
  test.addTeardownBlock { try? FileManager.default.removeItem(at: dir) }
  let library = SketchLibrary(documents: dir)
  try library.prepare()
  return library
}

/// Tilt Brush's Marker brush.
private let markerGuid = UUID(uuidString: "429ed64a-4e97-4466-84d3-145a861ab684")!

/// A small sketch file-level document: `strokes` vertical ribbons.
private func makeSketchDocument(strokes: Int, environment: UUID? = nil) throws -> TiltDocument {
  var meta = SketchMetadata()
  meta.brushIndex = [markerGuid]
  if let environment { meta.environmentPreset = environment }
  let records = (0 ..< strokes).map { i -> StrokeRecord in
    let cps = (0 ..< 6).map { k in
      ControlPoint(position: Vec3(Float(i) * 2, 10 + Float(k), 4), orientation: .identity, pressure: 1,
                   timestampMs: UInt32(i * 400 + k * 50))
    }
    var r = StrokeRecord(brushIndex: 0, color: SIMD4(1, 0.4, 0.2, 1), brushSize: 0.4, controlPoints: cps)
    r.seed = Int32(i + 1)
    return r
  }
  return TiltDocument(metadata: meta, sketch: SketchBinary(strokes: records))
}

final class SketchNamingTests: XCTestCase {
  func testSanitizeRemovesPathCharactersAndLeadingDots() {
    XCTAssertEqual(SketchNaming.sanitize("My Garden"), "My Garden")
    XCTAssertEqual(SketchNaming.sanitize("a/b:c\\d"), "a-b-c-d")
    XCTAssertEqual(SketchNaming.sanitize("..hidden"), "hidden")
    XCTAssertEqual(SketchNaming.sanitize("   "), "Untitled")
    XCTAssertEqual(SketchNaming.sanitize(""), "Untitled")
    XCTAssertEqual(SketchNaming.sanitize("tab\there"), "tab-here")
    XCTAssertEqual(SketchNaming.sanitize(String(repeating: "x", count: 300)).count, SketchNaming.maxLength)
  }

  func testUniqueAppendsNumbersAndIgnoresCase() {
    XCTAssertEqual(SketchNaming.unique("Tree", avoiding: []), "Tree")
    XCTAssertEqual(SketchNaming.unique("Tree", avoiding: ["tree"]), "Tree 2")
    XCTAssertEqual(SketchNaming.unique("Tree", avoiding: ["Tree", "Tree 2"]), "Tree 3")
  }

  func testNextUntitledFillsTheLowestGap() {
    XCTAssertEqual(SketchNaming.nextUntitled(avoiding: []), "Untitled 1")
    XCTAssertEqual(SketchNaming.nextUntitled(avoiding: ["Untitled 1", "Untitled 3"]), "Untitled 2")
  }
}

final class SketchIOTests: XCTestCase {
  func testWriteThenReadBackKeepsEveryStroke() throws {
    let library = try makeLibrary(self)
    let url = library.newUntitledURL()
    let doc = try makeSketchDocument(strokes: 5)
    try SketchIO.write(doc, to: url)
    let back = try TiltDocument(contentsOf: url)
    XCTAssertEqual(back.sketch.strokes.count, 5)
    XCTAssertEqual(back.metadata.applicationName, "Plume")
  }

  func testOverwriteReplacesAndLeavesNoTempFiles() throws {
    let library = try makeLibrary(self)
    let url = library.newUntitledURL()
    try SketchIO.write(try makeSketchDocument(strokes: 2), to: url)
    try SketchIO.write(try makeSketchDocument(strokes: 7), to: url)
    XCTAssertEqual(try TiltDocument(contentsOf: url).sketch.strokes.count, 7)
    let names = try FileManager.default.contentsOfDirectory(atPath: library.sketches.path)
    XCTAssertEqual(names.filter { $0.hasSuffix(".part") }, [], "no leftover temp file")
    XCTAssertEqual(library.entries().count, 1)
  }

  func testAFailedWriteKeepsThePreviousSketch() throws {
    let library = try makeLibrary(self)
    let url = library.newUntitledURL()
    try SketchIO.write(try makeSketchDocument(strokes: 3), to: url)
    // A directory in the way of the temp swap is not reachable, so make the target unwritable instead:
    // writing into a folder that has no write permission fails after the encode and must leave the file alone.
    let before = try Data(contentsOf: url)
    try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: library.sketches.path)
    defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: library.sketches.path) }
    XCTAssertThrowsError(try SketchIO.write(try makeSketchDocument(strokes: 9), to: url))
    XCTAssertEqual(try Data(contentsOf: url), before)
  }

  func testRefusesToOverwriteADirectoryFormSketch() throws {
    let library = try makeLibrary(self)
    let dir = library.sketches.appendingPathComponent("Folder.tilt", isDirectory: true)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    XCTAssertThrowsError(try SketchIO.write(try makeSketchDocument(strokes: 1), to: dir)) {
      XCTAssertEqual($0 as? SketchIOError, .targetIsDirectory)
    }
  }
}

final class TiltProbeTests: XCTestCase {
  func testProbeReadsStrokeCountThumbnailAndSceneFromAFixture() throws {
    let url = fixtures.appendingPathComponent("PerfTest/Marker.tilt")
    let summary = try TiltProbe.probe(url: url)
    let doc = try TiltDocument(contentsOf: url)
    XCTAssertEqual(summary.strokeCount, doc.sketch.strokes.count)
    XCTAssertEqual(summary.thumbnail, doc.thumbnail)
    XCTAssertNotNil(summary.thumbnail)
    XCTAssertEqual(summary.environment, doc.metadata.environmentPreset)
  }

  func testProbeAgreesWithAFullLoadOnEveryFixture() throws {
    let urls = try FileManager.default.contentsOfDirectory(at: fixtures.appendingPathComponent("PerfTest"), includingPropertiesForKeys: nil)
      .filter { $0.pathExtension == "tilt" }
    XCTAssertGreaterThan(urls.count, 30)
    for url in urls {
      let summary = try TiltProbe.probe(url: url)
      XCTAssertEqual(summary.strokeCount, try TiltDocument(contentsOf: url).sketch.strokes.count, url.lastPathComponent)
    }
  }

  func testProbeRejectsAFileThatIsNotASketch() throws {
    let library = try makeLibrary(self)
    let url = library.documents.appendingPathComponent("notes.tilt")
    try Data("hello".utf8).write(to: url)
    XCTAssertThrowsError(try TiltProbe.probe(url: url))
    XCTAssertThrowsError(try TiltProbe.probe(url: library.documents.appendingPathComponent("missing.tilt")))
  }

  func testProbeReadsADirectoryFormSketch() throws {
    let library = try makeLibrary(self)
    let doc = try makeSketchDocument(strokes: 4)
    let folder = library.documents.appendingPathComponent("Dir.tilt", isDirectory: true)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    // Unpack a saved file the way Tilt Brush's directory form lays it out.
    let zipURL = library.documents.appendingPathComponent("Zip.tilt")
    try SketchIO.write(doc, to: zipURL)
    let reader = try ZipReader(url: zipURL)
    for name in ["metadata.json", "data.sketch"] { try reader.extract(name).write(to: folder.appendingPathComponent(name)) }
    XCTAssertEqual(try TiltProbe.probe(url: folder).strokeCount, 4)
  }
}

final class SketchLibraryTests: XCTestCase {
  func testPrepareCreatesTheFoldersAndAReadme() throws {
    let library = try makeLibrary(self)
    var isDir: ObjCBool = false
    XCTAssertTrue(FileManager.default.fileExists(atPath: library.sketches.path, isDirectory: &isDir) && isDir.boolValue)
    XCTAssertTrue(FileManager.default.fileExists(atPath: library.recentlyDeleted.path))
    XCTAssertTrue(FileManager.default.fileExists(atPath: library.sketches.appendingPathComponent("README.txt").path))
  }

  func testALibraryCanLiveInAnyFolder() throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("plume-any-\(UUID().uuidString)", isDirectory: true)
    addTeardownBlock { try? FileManager.default.removeItem(at: dir) }
    let library = SketchLibrary(sketchesFolder: dir)
    try library.prepare()
    try SketchIO.write(try makeSketchDocument(strokes: 1), to: library.newUntitledURL())
    XCTAssertEqual(library.sketches.path, dir.standardizedFileURL.path)
    XCTAssertEqual(library.entries().map(\.name), ["Untitled 1"])
    XCTAssertTrue(library.recentlyDeleted.path.hasPrefix(dir.standardizedFileURL.path))
  }

  func testEntriesListSketchesNewestFirstAndSkipOtherFiles() throws {
    let library = try makeLibrary(self)
    let a = library.uniqueURL(for: "A"), b = library.uniqueURL(for: "B")
    try SketchIO.write(try makeSketchDocument(strokes: 1), to: a)
    try SketchIO.write(try makeSketchDocument(strokes: 1), to: b)
    try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSinceNow: -3600)], ofItemAtPath: a.path)
    try Data().write(to: library.sketches.appendingPathComponent("readme.txt"))
    try Data().write(to: library.sketches.appendingPathComponent(".hidden.tilt"))
    XCTAssertEqual(library.entries().map(\.name), ["B", "A"])
  }

  func testNewUntitledAndUniqueURLs() throws {
    let library = try makeLibrary(self)
    XCTAssertEqual(library.newUntitledURL().lastPathComponent, "Untitled 1.tilt")
    try SketchIO.write(try makeSketchDocument(strokes: 1), to: library.newUntitledURL())
    XCTAssertEqual(library.newUntitledURL().lastPathComponent, "Untitled 2.tilt")
    XCTAssertEqual(library.uniqueURL(for: "untitled 1").lastPathComponent, "untitled 1 2.tilt")
    XCTAssertEqual(library.uniqueURL(for: "a/b").lastPathComponent, "a-b.tilt")
  }

  func testImportCopiesAValidSketchUnderAFreeName() throws {
    let library = try makeLibrary(self)
    let source = fixtures.appendingPathComponent("PerfTest/Light.tilt")
    let first = try library.importCopy(of: source)
    let second = try library.importCopy(of: source)
    XCTAssertEqual(first.lastPathComponent, "Light.tilt")
    XCTAssertEqual(second.lastPathComponent, "Light 2.tilt")
    XCTAssertEqual(try Data(contentsOf: first), try Data(contentsOf: source), "a plain copy is byte-identical")
  }

  func testImportRefusesANonSketchAndWritesNothing() throws {
    let library = try makeLibrary(self)
    let bogus = library.documents.appendingPathComponent("bogus.tilt")
    try Data("not a sketch".utf8).write(to: bogus)
    XCTAssertThrowsError(try library.importCopy(of: bogus)) {
      guard case SketchLibraryError.notASketch = $0 else { return XCTFail("\($0)") }
    }
    XCTAssertTrue(library.entries().isEmpty)
  }

  func testImportTurnsADirectoryFormIntoOneFile() throws {
    let library = try makeLibrary(self)
    let zipURL = library.documents.appendingPathComponent("Zip.tilt")
    try SketchIO.write(try makeSketchDocument(strokes: 3), to: zipURL)
    let folder = library.documents.appendingPathComponent("Folder.tilt", isDirectory: true)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let reader = try ZipReader(url: zipURL)
    for name in ["metadata.json", "data.sketch"] { try reader.extract(name).write(to: folder.appendingPathComponent(name)) }
    let imported = try library.importCopy(of: folder)
    var isDir: ObjCBool = true
    XCTAssertTrue(FileManager.default.fileExists(atPath: imported.path, isDirectory: &isDir))
    XCTAssertFalse(isDir.boolValue)
    XCTAssertEqual(try TiltDocument(contentsOf: imported).sketch.strokes.count, 3)
  }

  func testDuplicateAndRename() throws {
    let library = try makeLibrary(self)
    let url = library.uniqueURL(for: "Tree")
    try SketchIO.write(try makeSketchDocument(strokes: 2), to: url)
    let copy = try library.duplicate(url)
    XCTAssertEqual(copy.lastPathComponent, "Tree copy.tilt")
    let renamed = try library.rename(copy, to: "Oak/1")
    XCTAssertEqual(renamed.lastPathComponent, "Oak-1.tilt")
    XCTAssertEqual(try TiltDocument(contentsOf: renamed).sketch.strokes.count, 2)
    // Renaming onto a taken name makes it unique; renaming to the same name changes nothing.
    XCTAssertEqual(try library.rename(renamed, to: "Tree").lastPathComponent, "Tree 2.tilt")
    XCTAssertEqual(try library.rename(url, to: "Tree"), url)
    XCTAssertThrowsError(try library.rename(library.sketches.appendingPathComponent("nope.tilt"), to: "x"))
  }

  func testTrashRestoreAndPurge() throws {
    let library = try makeLibrary(self)
    let url = library.uniqueURL(for: "Keep")
    try SketchIO.write(try makeSketchDocument(strokes: 2), to: url)
    let trashed = try library.trash(url)
    XCTAssertEqual(library.entries().count, 0)
    XCTAssertEqual(library.trashedEntries().map(\.name), ["Keep"])
    XCTAssertTrue(trashed.path.contains("Recently Deleted"))

    // A new sketch with the same name takes the name; the restored one is numbered.
    try SketchIO.write(try makeSketchDocument(strokes: 1), to: url)
    let restored = try library.restore(trashed)
    XCTAssertEqual(restored.lastPathComponent, "Keep 2.tilt")
    XCTAssertEqual(library.trashedEntries().count, 0)

    // Purge removes only what has waited longer than the retention.
    let t1 = try library.trash(restored)
    XCTAssertEqual(library.purgeTrash(now: Date()), 0)
    XCTAssertEqual(library.purgeTrash(now: Date().addingTimeInterval(SketchLibrary.trashRetention + 60)), 1)
    XCTAssertFalse(FileManager.default.fileExists(atPath: t1.path))
  }

  func testDeletePermanentlyRefusesFilesOutsideRecentlyDeleted() throws {
    let library = try makeLibrary(self)
    let url = library.uniqueURL(for: "Safe")
    try SketchIO.write(try makeSketchDocument(strokes: 1), to: url)
    XCTAssertThrowsError(try library.deletePermanently(url))
    XCTAssertTrue(FileManager.default.fileExists(atPath: url.path))
  }

  func testContainsOnlyTheSketchbookFolder() throws {
    let library = try makeLibrary(self)
    let url = library.uniqueURL(for: "In")
    XCTAssertTrue(library.contains(url))
    XCTAssertFalse(library.contains(library.recentlyDeleted.appendingPathComponent("In.tilt")))
    XCTAssertFalse(library.contains(fixtures.appendingPathComponent("PerfTest/Light.tilt")))
  }

  func testStaleTempFilesAreSweptOnPrepare() throws {
    let library = try makeLibrary(self)
    let stale = library.sketches.appendingPathComponent(".Old.tilt.\(UUID().uuidString).part")
    let fresh = library.sketches.appendingPathComponent(".New.tilt.\(UUID().uuidString).part")
    try Data("x".utf8).write(to: stale)
    try Data("x".utf8).write(to: fresh)
    try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSinceNow: -3 * 24 * 3600)], ofItemAtPath: stale.path)
    try library.prepare()
    XCTAssertFalse(FileManager.default.fileExists(atPath: stale.path))
    XCTAssertTrue(FileManager.default.fileExists(atPath: fresh.path), "a temp file from a save in progress is left alone")
  }
}
