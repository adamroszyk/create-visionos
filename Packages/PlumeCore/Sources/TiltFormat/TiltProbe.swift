// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// A cheap look inside a .tilt for a sketchbook listing: the stored thumbnail, the stroke count, the scene
// and the authors, without decoding the strokes (app-model-persistence-spec 4.6). The file is memory-mapped
// and only the zip directory, the thumbnail, the metadata and the first bytes of data.sketch are touched,
// so a 100 MB sketch lists as fast as a small one.

import Foundation
import MiniZip

/// What `TiltProbe` found. Every field is nil or empty when the file does not say.
public struct TiltSummary: Sendable, Equatable {
  /// Number of stroke records in data.sketch (the file's count: erased strokes are not in a saved file).
  public var strokeCount: Int?
  /// The stored `thumbnail.png`, as is.
  public var thumbnail: Data?
  /// The scene the sketch was saved in (metadata `EnvironmentPreset`).
  public var environment: UUID?
  public var authors: [String] = []
  public var applicationName: String?
  public var applicationVersion: String?

  public init() {}
}

public enum TiltProbe {
  /// The summary of the sketch at `url` (a .tilt file, or the directory form). Throws when it is not a sketch
  /// at all (no header, no zip, no data.sketch); a missing thumbnail or unreadable metadata is not an error.
  public static func probe(url: URL) throws -> TiltSummary {
    var isDir: ObjCBool = false
    guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir) else {
      throw TiltError.notATiltFile("no such file")
    }
    if isDir.boolValue { return try probeDirectory(url) }
    return try probe(data: Data(contentsOf: url, options: .mappedIfSafe))
  }

  /// The summary of in-memory .tilt bytes.
  public static func probe(data: Data) throws -> TiltSummary {
    _ = try TiltFile.validateHeader(data)
    let zip: ZipReader
    do { zip = try ZipReader(data: data) } catch { throw TiltError.notATiltFile("zip: \(error)") }
    func first(_ name: String) -> ZipEntry? { zip.entries.first { $0.path == name } }
    guard let sketch = first(TiltFile.Entry.sketch) else { throw TiltError.missingEntry(TiltFile.Entry.sketch) }
    var s = TiltSummary()
    s.strokeCount = strokeCount(inSketchHeader: zip.storedPrefix(sketch, maxBytes: 4096)
      ?? (try? zip.extract(sketch, verifyCRC: false)))
    s.thumbnail = first(TiltFile.Entry.thumbnail).flatMap { try? zip.extract($0, verifyCRC: false) }
    if let entry = first(TiltFile.Entry.metadata) ?? first(TiltFile.Entry.legacyMetadata),
       let json = try? zip.extract(entry, verifyCRC: false) {
      s.apply(metadata: json)
    }
    return s
  }

  private static func probeDirectory(_ url: URL) throws -> TiltSummary {
    let sketchURL = url.appendingPathComponent(TiltFile.Entry.sketch)
    guard let handle = try? FileHandle(forReadingFrom: sketchURL) else { throw TiltError.missingEntry(TiltFile.Entry.sketch) }
    defer { try? handle.close() }
    var s = TiltSummary()
    s.strokeCount = strokeCount(inSketchHeader: try? handle.read(upToCount: 4096))
    s.thumbnail = try? Data(contentsOf: url.appendingPathComponent(TiltFile.Entry.thumbnail))
    if let json = (try? Data(contentsOf: url.appendingPathComponent(TiltFile.Entry.metadata)))
      ?? (try? Data(contentsOf: url.appendingPathComponent(TiltFile.Entry.legacyMetadata))) {
      s.apply(metadata: json)
    }
    return s
  }

  /// `numStrokes` of a data.sketch header: sentinel, version, reserved, extra-header size, the extra header, the count.
  static func strokeCount(inSketchHeader head: Data?) -> Int? {
    guard let head else { return nil }
    var r = ByteReader(head)
    guard let sentinel = try? r.u32(), sentinel == SketchBinary.sentinel,
          (try? r.i32()) != nil, (try? r.i32()) != nil,
          let extra = try? r.u32(), (try? r.bytes(Int(min(extra, 1 << 20)))) != nil,
          let n = try? r.i32(), n >= 0 else { return nil }
    return Int(n)
  }
}

extension TiltSummary {
  mutating func apply(metadata json: Data) {
    guard let meta = try? SketchMetadata(json: json) else { return }
    environment = meta.environmentPreset
    authors = meta.authors ?? []
    applicationName = meta.applicationName
    applicationVersion = meta.applicationVersion
  }
}
