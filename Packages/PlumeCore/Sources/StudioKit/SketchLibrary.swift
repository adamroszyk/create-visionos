// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// The Sketchbook on disk (app-model-persistence-spec 4.1):
//
//   <Documents>/Sketches/Untitled 1.tilt, My Garden.tilt, ...    visible in Files (UIFileSharingEnabled)
//   <Documents>/Sketches/Recently Deleted/                       a deleted sketch waits here for 30 days
//
// Pure Foundation, so it runs and is tested on the Mac. Listing is cheap (file attributes only); what is
// inside a sketch (thumbnail, stroke count) comes from `TiltProbe` when a card needs it.

import Foundation
import TiltFormat

/// One sketch file or folder in the Sketchbook (or in Recently Deleted).
public struct SketchEntry: Identifiable, Hashable, Sendable {
  public var url: URL
  /// File name without the extension: what the Sketchbook shows.
  public var name: String
  public var modified: Date
  public var size: Int64
  /// Tilt Brush's directory form (a folder with the three files), kept as found.
  public var isDirectoryForm: Bool

  public var id: String { url.path }

  public init(url: URL, name: String, modified: Date, size: Int64, isDirectoryForm: Bool) {
    self.url = url
    self.name = name
    self.modified = modified
    self.size = size
    self.isDirectoryForm = isDirectoryForm
  }
}

public enum SketchLibraryError: Error, Equatable, LocalizedError {
  /// The file is not a Tilt Brush or Open Brush sketch.
  case notASketch(String)
  case missing(String)

  public var errorDescription: String? {
    switch self {
    case .notASketch(let name): return "\u{201C}\(name)\u{201D} is not a Tilt Brush sketch."
    case .missing(let name): return "\u{201C}\(name)\u{201D} is no longer there."
    }
  }
}

public struct SketchLibrary: Sendable {
  public static let fileExtension = "tilt"
  /// How long a deleted sketch stays in Recently Deleted.
  public static let trashRetention: TimeInterval = 30 * 24 * 3600

  /// The folder the sketches live in: `<Documents>/Sketches`.
  public let sketches: URL
  /// The folder above it (the app's Documents folder).
  public var documents: URL { sketches.deletingLastPathComponent() }
  public var recentlyDeleted: URL { sketches.appendingPathComponent("Recently Deleted", isDirectory: true) }

  /// The library whose sketches are in `<documents>/Sketches`.
  public init(documents: URL) { sketches = documents.appendingPathComponent("Sketches", isDirectory: true) }

  /// The library whose sketches are in `sketchesFolder` (wherever the app keeps them).
  public init(sketchesFolder: URL) { sketches = sketchesFolder.standardizedFileURL }

  /// The library in the app's Documents folder.
  public static func standard() throws -> SketchLibrary {
    let docs = try FileManager.default.url(for: .documentDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
    return SketchLibrary(documents: docs)
  }

  /// Creates the folders (and a short README for people who find them in Files). Safe to call again.
  public func prepare() throws {
    let fm = FileManager.default
    try fm.createDirectory(at: sketches, withIntermediateDirectories: true)
    try fm.createDirectory(at: recentlyDeleted, withIntermediateDirectories: true)
    let readme = sketches.appendingPathComponent("README.txt")
    if !fm.fileExists(atPath: readme.path) {
      let text = """
        Plume keeps your sketches here.

        *.tilt              your sketches; they open in Tilt Brush and Open Brush too
        Recently Deleted/   deleted sketches wait here for 30 days, then they are removed

        You can copy sketches in and out with the Files app. Plume lists every .tilt in this folder.
        """
      try? text.write(to: readme, atomically: true, encoding: .utf8)
    }
    removeStaleTempFiles()
  }

  // MARK: Listing

  /// The sketches, most recently modified first.
  public func entries() -> [SketchEntry] { list(sketches, includeTrash: false) }

  /// Deleted sketches, most recently deleted first.
  public func trashedEntries() -> [SketchEntry] { list(recentlyDeleted, includeTrash: true) }

  public func entry(for url: URL) -> SketchEntry? { Self.makeEntry(url) }

  /// Whether `url` is inside the Sketchbook folder (not Recently Deleted).
  public func contains(_ url: URL) -> Bool {
    let parent = url.standardizedFileURL.deletingLastPathComponent().path
    return parent == sketches.standardizedFileURL.path
  }

  private func list(_ folder: URL, includeTrash: Bool) -> [SketchEntry] {
    let urls = (try? FileManager.default.contentsOfDirectory(
      at: folder, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])) ?? []
    let found = urls.compactMap { Self.makeEntry($0) }
    if includeTrash {
      return found.sorted { Self.trashDate($0.url) ?? $0.modified > Self.trashDate($1.url) ?? $1.modified }
    }
    return found.sorted { ($0.modified, $0.name) > ($1.modified, $1.name) }
  }

  static func makeEntry(_ url: URL) -> SketchEntry? {
    guard url.pathExtension.lowercased() == fileExtension else { return nil }
    let keys: Set<URLResourceKey> = [.isDirectoryKey, .contentModificationDateKey, .fileSizeKey]
    guard let v = try? url.resourceValues(forKeys: keys) else { return nil }
    let isDir = v.isDirectory ?? false
    if isDir, !FileManager.default.fileExists(atPath: url.appendingPathComponent(TiltFile.Entry.sketch).path) { return nil }
    return SketchEntry(url: url, name: url.deletingPathExtension().lastPathComponent,
                       modified: v.contentModificationDate ?? .distantPast,
                       size: Int64(v.fileSize ?? 0), isDirectoryForm: isDir)
  }

  /// When a sketch moved into Recently Deleted.
  static func trashDate(_ url: URL) -> Date? {
    (try? url.resourceValues(forKeys: [.addedToDirectoryDateKey]))?.addedToDirectoryDate
  }

  // MARK: Names

  /// File names (without extension) in the Sketchbook, lower-cased input for `SketchNaming`.
  public func existingNames() -> Set<String> {
    Set(entries().map(\.name))
  }

  /// A free URL in the Sketchbook for a name the user chose ("My Garden", then "My Garden 2").
  public func uniqueURL(for name: String) -> URL {
    let base = SketchNaming.sanitize(name)
    return sketches.appendingPathComponent(SketchNaming.unique(base, avoiding: existingNames()))
      .appendingPathExtension(Self.fileExtension)
  }

  /// A free "Untitled n" URL for a new sketch.
  public func newUntitledURL() -> URL {
    sketches.appendingPathComponent(SketchNaming.nextUntitled(avoiding: existingNames()))
      .appendingPathExtension(Self.fileExtension)
  }

  // MARK: Operations

  /// Copies a sketch from anywhere (Files, "Open in", a share) into the Sketchbook under a free name and returns
  /// the copy. The source is validated first: a file that is not a sketch is refused and nothing is written.
  /// A Tilt Brush directory-form source becomes a single file. The caller holds the security scope of `source`.
  @discardableResult
  public func importCopy(of source: URL) throws -> URL {
    try prepare()
    let name = source.deletingPathExtension().lastPathComponent
    do { _ = try TiltProbe.probe(url: source) } catch { throw SketchLibraryError.notASketch(source.lastPathComponent) }
    let destination = uniqueURL(for: name)
    var isDir: ObjCBool = false
    FileManager.default.fileExists(atPath: source.path, isDirectory: &isDir)

    var coordinationError: NSError?
    var failure: Error?
    NSFileCoordinator(filePresenter: nil).coordinate(readingItemAt: source, options: [], error: &coordinationError) { readable in
      do {
        if isDir.boolValue {
          try SketchIO.write(try TiltDocument(contentsOf: readable), to: destination)
        } else {
          try FileManager.default.copyItem(at: readable, to: destination)
        }
      } catch { failure = error }
    }
    if let failure { throw failure }
    if let coordinationError { throw coordinationError }
    return destination
  }

  /// "<name> copy" next to the original.
  @discardableResult
  public func duplicate(_ url: URL) throws -> URL {
    guard FileManager.default.fileExists(atPath: url.path) else { throw SketchLibraryError.missing(url.lastPathComponent) }
    let destination = uniqueURL(for: url.deletingPathExtension().lastPathComponent + " copy")
    try FileManager.default.copyItem(at: url, to: destination)
    return destination
  }

  /// Renames a sketch (the name is sanitized; a taken name gets " 2"). Returns the new URL.
  @discardableResult
  public func rename(_ url: URL, to newName: String) throws -> URL {
    guard FileManager.default.fileExists(atPath: url.path) else { throw SketchLibraryError.missing(url.lastPathComponent) }
    let stem = SketchNaming.sanitize(newName)
    if stem.lowercased() == url.deletingPathExtension().lastPathComponent.lowercased(), stem == url.deletingPathExtension().lastPathComponent {
      return url
    }
    let others = existingNames().subtracting([url.deletingPathExtension().lastPathComponent])
    let destination = sketches.appendingPathComponent(SketchNaming.unique(stem, avoiding: others))
      .appendingPathExtension(Self.fileExtension)
    try FileManager.default.moveItem(at: url, to: destination)
    return destination
  }

  /// Moves a sketch to Recently Deleted. Returns where it went.
  @discardableResult
  public func trash(_ url: URL) throws -> URL {
    let fm = FileManager.default
    guard fm.fileExists(atPath: url.path) else { throw SketchLibraryError.missing(url.lastPathComponent) }
    try prepare()
    let taken = Set(trashedEntries().map(\.name))
    let name = SketchNaming.unique(url.deletingPathExtension().lastPathComponent, avoiding: taken)
    let destination = recentlyDeleted.appendingPathComponent(name).appendingPathExtension(Self.fileExtension)
    try fm.moveItem(at: url, to: destination)
    return destination
  }

  /// Puts a deleted sketch back into the Sketchbook (under a free name). Returns the restored URL.
  @discardableResult
  public func restore(_ trashed: URL) throws -> URL {
    guard FileManager.default.fileExists(atPath: trashed.path) else { throw SketchLibraryError.missing(trashed.lastPathComponent) }
    let destination = uniqueURL(for: trashed.deletingPathExtension().lastPathComponent)
    try FileManager.default.moveItem(at: trashed, to: destination)
    return destination
  }

  /// Removes a sketch from Recently Deleted for good. Refuses anything outside that folder.
  public func deletePermanently(_ trashed: URL) throws {
    guard trashed.standardizedFileURL.deletingLastPathComponent().path == recentlyDeleted.standardizedFileURL.path else {
      throw SketchLibraryError.notASketch(trashed.lastPathComponent)
    }
    try FileManager.default.removeItem(at: trashed)
  }

  /// Removes what has been in Recently Deleted longer than `retention`. Returns how many went.
  @discardableResult
  public func purgeTrash(retention: TimeInterval = SketchLibrary.trashRetention, now: Date = Date()) -> Int {
    var removed = 0
    for entry in trashedEntries() {
      let deleted = Self.trashDate(entry.url) ?? entry.modified
      if now.timeIntervalSince(deleted) > retention, (try? deletePermanently(entry.url)) != nil { removed += 1 }
    }
    return removed
  }

  /// Hidden `.part` files a crash can leave behind (SketchIO's temp files), older than a day.
  private func removeStaleTempFiles(now: Date = Date()) {
    let fm = FileManager.default
    guard let names = try? fm.contentsOfDirectory(atPath: sketches.path) else { return }
    for name in names where name.hasPrefix(".") && name.hasSuffix(".part") {
      let url = sketches.appendingPathComponent(name)
      let modified = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? now
      if now.timeIntervalSince(modified) > 24 * 3600 { try? fm.removeItem(at: url) }
    }
  }
}
