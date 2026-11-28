// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// Writing a sketch to disk without ever leaving a half-written file (app-model-persistence-spec 4.3): encode,
// check there is room, write a hidden temp file next to the target, flush it, then swap it in. A failure at any
// point removes the temp file and leaves the previous sketch untouched. The swap runs under file coordination,
// because the Files app can touch the same folder.

import Foundation
import TiltFormat

public enum SketchIOError: Error, Equatable, LocalizedError {
  /// Not enough free space: `needed` bytes wanted, `available` free.
  case diskFull(needed: Int64, available: Int64)
  /// The target is a Tilt Brush directory-form sketch (a folder), which Plume does not overwrite with a file.
  case targetIsDirectory

  public var errorDescription: String? {
    switch self {
    case .diskFull(let needed, let available):
      let f = ByteCountFormatter()
      return "There is not enough storage to save this sketch (\(f.string(fromByteCount: needed)) needed, \(f.string(fromByteCount: available)) free)."
    case .targetIsDirectory:
      return "This sketch is stored as a folder and cannot be overwritten. Save a copy instead."
    }
  }
}

public enum SketchIO {
  /// Free space needed on top of the sketch's size (the previous file stays until the swap).
  static let headroom: Int64 = 16 * 1024 * 1024

  /// Encodes `document` and writes it to `url` atomically. Returns the size written.
  @discardableResult
  public static func write(_ document: TiltDocument, to url: URL, applicationVersion: String? = nil) throws -> Int64 {
    let data = try document.encoded(applicationVersion: applicationVersion)
    try write(data: data, to: url)
    return Int64(data.count)
  }

  /// Writes already-encoded .tilt bytes to `url` atomically.
  public static func write(data: Data, to url: URL) throws {
    let fm = FileManager.default
    var isDir: ObjCBool = false
    if fm.fileExists(atPath: url.path, isDirectory: &isDir), isDir.boolValue { throw SketchIOError.targetIsDirectory }
    let directory = url.deletingLastPathComponent()
    try fm.createDirectory(at: directory, withIntermediateDirectories: true)
    if let available = availableCapacity(at: directory) {
      let needed = Int64(data.count) * 2 + headroom
      if available < needed { throw SketchIOError.diskFull(needed: needed, available: available) }
    }

    var coordinationError: NSError?
    var failure: Error?
    NSFileCoordinator(filePresenter: nil).coordinate(writingItemAt: url, options: .forReplacing, error: &coordinationError) { target in
      do { try swapIn(data, at: target) } catch { failure = error }
    }
    if let failure { throw failure }
    if let coordinationError { throw coordinationError }
  }

  private static func swapIn(_ data: Data, at url: URL) throws {
    let fm = FileManager.default
    let temp = url.deletingLastPathComponent().appendingPathComponent(".\(url.lastPathComponent).\(UUID().uuidString).part")
    do {
      try data.write(to: temp)
      if let handle = try? FileHandle(forWritingTo: temp) {
        try? handle.synchronize()
        try? handle.close()
      }
      if fm.fileExists(atPath: url.path) {
        _ = try fm.replaceItemAt(url, withItemAt: temp)
      } else {
        try fm.moveItem(at: temp, to: url)
      }
    } catch {
      try? fm.removeItem(at: temp)
      throw error
    }
  }

  /// Bytes the volume of `directory` can still give this app, nil when the system does not say.
  static func availableCapacity(at directory: URL) -> Int64? {
    let values = try? directory.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
    return values?.volumeAvailableCapacityForImportantUsage
  }
}
