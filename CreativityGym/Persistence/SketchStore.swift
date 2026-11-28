// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// The saved sketches: `Documents/Sketches/*.tilt`, one zip-form file per sketch (app-model-persistence-spec 4.1).
// `UIFileSharingEnabled` puts the folder in the Files app ("On My Apple Vision Pro > Plume"), so a sketch can be
// copied out, and a `.tilt` from Tilt Brush or Open Brush copied in.

import Foundation
import TiltFormat

struct SketchStore: Sendable {
  let directory: URL

  struct Entry: Identifiable, Equatable, Sendable {
    var id: String { url.lastPathComponent }
    let url: URL
    let name: String
    let modified: Date
    let bytes: Int
  }

  init(directory: URL) throws {
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    self.directory = directory.standardizedFileURL
  }

  /// `<Documents>/Sketches`, or nil if it cannot be created.
  static func standard() -> SketchStore? {
    guard let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first else { return nil }
    return try? SketchStore(directory: docs.appendingPathComponent("Sketches", isDirectory: true))
  }

  // MARK: Listing

  /// Saved sketches, newest first. Hidden files (the temporary `.part` files of a write in progress) are skipped.
  func list() -> [Entry] {
    let keys: [URLResourceKey] = [.contentModificationDateKey, .fileSizeKey]
    let urls = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: keys,
                                                              options: [.skipsHiddenFiles])) ?? []
    return urls.filter { $0.pathExtension.lowercased() == "tilt" }.map { url in
      let v = try? url.resourceValues(forKeys: Set(keys))
      return Entry(url: url, name: Self.displayName(of: url), modified: v?.contentModificationDate ?? .distantPast,
                   bytes: v?.fileSize ?? 0)
    }.sorted { $0.modified > $1.modified }
  }

  static func displayName(of url: URL) -> String { url.deletingPathExtension().lastPathComponent }

  func contains(_ url: URL) -> Bool {
    url.standardizedFileURL.deletingLastPathComponent().path == directory.path
  }

  func url(named fileName: String) -> URL { directory.appendingPathComponent(fileName) }

  // MARK: Names

  /// "Untitled 1.tilt", "Untitled 2.tilt", ... the first that is free.
  func newFileURL() -> URL { uniqueURL(base: "Untitled", numbered: true) }

  /// `<base>.tilt`, then `<base> 2.tilt`, `<base> 3.tilt`, ...
  func uniqueURL(base: String, numbered: Bool = false) -> URL {
    let clean = Self.sanitized(base)
    var n = numbered ? 1 : 0   // 0 is the bare name; numbering otherwise starts at " 2"
    while n < 10_000 {
      let name = n == 0 ? clean : "\(clean) \(n)"
      let url = directory.appendingPathComponent(name).appendingPathExtension("tilt")
      if !FileManager.default.fileExists(atPath: url.path) { return url }
      n = n == 0 ? 2 : n + 1
    }
    return directory.appendingPathComponent("\(UUID().uuidString).tilt")
  }

  /// No path separators or colons, no leading dots, at most 120 characters (spec 4.1).
  static func sanitized(_ name: String) -> String {
    var s = name.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-")
    while s.hasPrefix(".") { s.removeFirst() }
    s = s.trimmingCharacters(in: .whitespacesAndNewlines)
    if s.count > 120 { s = String(s.prefix(120)) }
    return s.isEmpty ? "Untitled" : s
  }

  // MARK: Reading and writing

  /// Copies a file the user opened (from Files, Share, "Open in") into the folder under a free name, which is the
  /// copy the app then edits. A file already inside the folder is returned as it is.
  func importCopy(of source: URL) throws -> URL {
    if contains(source) { return source }
    let scoped = source.startAccessingSecurityScopedResource()
    defer { if scoped { source.stopAccessingSecurityScopedResource() } }
    let destination = uniqueURL(base: Self.displayName(of: source))
    var coordinationError: NSError?
    var copyError: Error?
    NSFileCoordinator().coordinate(readingItemAt: source, options: .withoutChanges, error: &coordinationError) { readable in
      do { try FileManager.default.copyItem(at: readable, to: destination) } catch { copyError = error }
    }
    if let error = coordinationError ?? copyError { throw error }
    return destination
  }

  func delete(_ url: URL) throws {
    guard contains(url) else { return }
    try FileManager.default.removeItem(at: url)
  }
}
