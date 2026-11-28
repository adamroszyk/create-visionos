// Copyright 2026 100visionapps. Portions derived from Tilt Brush, Copyright 2020 Google LLC.
// Licensed under the Apache License, Version 2.0. See LICENSE and NOTICE.
//
// .tilt container: a 16-byte "tilT" header followed by a stored ZIP, or a directory with
// the same subfiles (Assets/Scripts/Save/TiltFile.cs). Plus `TiltDocument`, which
// assembles header + metadata + strokes + thumbnail.

import Foundation
import MiniZip

public enum TiltFile {
  public static let headerSentinel: UInt32 = 0x546C_6974  // "tilT"
  public static let headerSize: UInt16 = 16
  public static let headerVersion: UInt16 = 1
  public static let mimeType = "application/vnd.google-tiltbrush.tilt"

  public enum Entry {
    public static let metadata = "metadata.json"
    public static let legacyMetadata = "main.json"
    public static let sketch = "data.sketch"
    public static let thumbnail = "thumbnail.png"
  }

  static func header() -> Data {
    var w = ByteWriter(capacity: 16)
    w.u32(headerSentinel)
    w.u32(UInt32(headerSize) | UInt32(headerVersion) << 16)
    w.u32(0)
    w.u32(0)
    return w.data
  }

  /// Validates the header; returns the header size (offset of the zip).
  static func validateHeader(_ d: Data) throws -> Int {
    var r = ByteReader(d)
    guard (try? r.u32()) == headerSentinel else { throw TiltError.notATiltFile("bad sentinel") }
    let sizeAndVersion = try r.u32()
    let size = UInt16(truncatingIfNeeded: sizeAndVersion)
    let version = UInt16(truncatingIfNeeded: sizeAndVersion >> 16)
    guard version == headerVersion else { throw TiltError.unsupportedHeaderVersion(version) }
    guard size >= headerSize, Int(size) + 4 <= d.count else { throw TiltError.notATiltFile("bad header size") }
    var z = ByteReader(d.subdata(in: Int(size) ..< Int(size) + 4))
    guard try z.u32() == 0x0403_4B50 else { throw TiltError.notATiltFile("no zip after header") }
    return Int(size)
  }
}

/// A loaded or new sketch, file-level (no runtime state).
public struct TiltDocument: Equatable, Sendable {
  public var metadata: SketchMetadata
  public var sketch: SketchBinary
  public var thumbnail: Data?
  /// Raw bytes of data.sketch as loaded, for byte-identical re-save checks.
  public var sourceSketchData: Data?
  /// How stroke extension masks are chosen when encoding.
  public var maskPolicy: SketchBinary.MaskPolicy = .standard(includeLayers: true)
  /// Every other file in the zip (path -> bytes), kept so a re-save loses nothing: embedded reference images
  /// (`Media Library/Images/...`, ReferenceImageFiles.swift) and anything another app wrote. Written sorted by path.
  public var extraFiles: [String: Data] = [:]

  public init(metadata: SketchMetadata = SketchMetadata(), sketch: SketchBinary = SketchBinary(), thumbnail: Data? = nil) {
    self.metadata = metadata
    self.sketch = sketch
    self.thumbnail = thumbnail
  }

  // MARK: Load

  public init(contentsOf url: URL) throws {
    var isDir: ObjCBool = false
    if FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir), isDir.boolValue {
      let meta = (try? Data(contentsOf: url.appendingPathComponent(TiltFile.Entry.metadata)))
        ?? (try? Data(contentsOf: url.appendingPathComponent(TiltFile.Entry.legacyMetadata)))
      guard let meta else { throw TiltError.missingEntry(TiltFile.Entry.metadata) }
      let sk = try Data(contentsOf: url.appendingPathComponent(TiltFile.Entry.sketch))
      let thumb = try? Data(contentsOf: url.appendingPathComponent(TiltFile.Entry.thumbnail))
      try self.init(metadataJSON: meta, sketchData: sk, thumbnail: thumb)
    } else {
      try self.init(data: Data(contentsOf: url, options: .mappedIfSafe))
    }
  }

  public init(data: Data) throws {
    _ = try TiltFile.validateHeader(data)
    let zip: ZipReader
    do { zip = try ZipReader(data: data) } catch { throw TiltError.notATiltFile("zip: \(error)") }
    // Duplicate names are possible (Tilt Brush's hi-res thumbnail bug): take the first.
    func first(_ name: String) -> ZipEntry? { zip.entries.first { $0.path == name } }
    guard let metaEntry = first(TiltFile.Entry.metadata) ?? first(TiltFile.Entry.legacyMetadata) else {
      throw TiltError.missingEntry(TiltFile.Entry.metadata)
    }
    guard let skEntry = first(TiltFile.Entry.sketch) else { throw TiltError.missingEntry(TiltFile.Entry.sketch) }
    let meta = try zip.extract(metaEntry)
    let sk = try zip.extract(skEntry)
    let thumb = try first(TiltFile.Entry.thumbnail).map { try zip.extract($0) }
    try self.init(metadataJSON: meta, sketchData: sk, thumbnail: thumb)
    extraFiles = TiltFile.extraFiles(in: zip)
  }

  public init(metadataJSON: Data, sketchData: Data, thumbnail: Data?) throws {
    let meta = try SketchMetadata(json: metadataJSON)
    let guids = meta.brushIndex.map { $0 ?? UUID(uuid: (0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0)) }
    self.metadata = meta
    self.sketch = try SketchBinary.read(sketchData, brushGuids: guids)
    self.thumbnail = thumbnail
    self.sourceSketchData = sketchData
  }

  // MARK: Save

  /// Serializes to .tilt bytes: header + stored zip with thumbnail, data.sketch, metadata.json
  /// (in that order, like Tilt Brush).
  public func encoded(applicationVersion: String? = nil) throws -> Data {
    var zip = ZipWriter(prefix: TiltFile.header())
    if let thumbnail { try zip.add(path: TiltFile.Entry.thumbnail, data: thumbnail) }
    try zip.add(path: TiltFile.Entry.sketch, data: sketch.write(policy: maskPolicy))
    try zip.add(path: TiltFile.Entry.metadata, data: metadata.encoded(applicationVersion: applicationVersion))
    for path in extraFiles.keys.sorted() { try zip.add(path: path, data: extraFiles[path]!) }
    return zip.finalize()
  }

  /// Atomic write: temp file in the same directory, then replace.
  public func write(to url: URL, applicationVersion: String? = nil) throws {
    let data = try encoded(applicationVersion: applicationVersion)
    let tmp = url.deletingLastPathComponent()
      .appendingPathComponent(".\(url.lastPathComponent).\(UUID().uuidString).part")
    try data.write(to: tmp, options: .atomic)
    if FileManager.default.fileExists(atPath: url.path) {
      _ = try FileManager.default.replaceItemAt(url, withItemAt: tmp)
    } else {
      try FileManager.default.moveItem(at: tmp, to: url)
    }
  }

  /// Brush GUID for a stroke, if its index is valid.
  public func brushGuid(for stroke: StrokeRecord) -> UUID? {
    let i = Int(stroke.brushIndex)
    return i >= 0 && i < metadata.brushIndex.count ? metadata.brushIndex[i] : nil
  }
}
