// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// Who made a sketch that came from somewhere else (an Icosa Gallery download or a bundled sample), kept inside the
// file so the credit travels with every copy: duplicates, autosaves of a painting over it, shares. CC BY requires
// showing the title, the artist, the source and the licence with the work.
//
// Where it is written in metadata.json:
// - `PlumeExtras.Credit` = {Title, Artist, License, LicenseUrl, Source, AssetId, Retrieved} (Plume-private; Tilt
//   Brush and Open Brush ignore it);
// - top-level `SourceId` = the Icosa asset id: Tilt Brush's own "this sketch came from that Poly asset" key. The
//   top-level `AssetId` is not written: in Tilt Brush it means "I uploaded this as that asset", which a download is not;
// - top-level `Authors` gets the artist when the file names nobody.

import Foundation
import MiniZip
import TiltFormat

public struct SketchCredit: Equatable, Hashable, Sendable {
  public var title: String
  public var artist: String
  /// "CC BY 3.0", "CC BY 4.0", "CC0 1.0".
  public var license: String
  public var licenseURL: URL?
  /// The sketch's page (icosa.gallery/view/<id>).
  public var source: URL?
  public var assetID: String?
  /// When it was downloaded, "yyyy-MM-dd".
  public var retrieved: String?

  public init(title: String, artist: String, license: String, licenseURL: URL? = nil, source: URL? = nil,
              assetID: String? = nil, retrieved: String? = nil) {
    self.title = title
    self.artist = artist
    self.license = license
    self.licenseURL = licenseURL
    self.source = source
    self.assetID = assetID
    self.retrieved = retrieved
  }

  /// The credit for an Icosa asset downloaded `now`. Nil for a licence the Gallery does not list.
  public init?(asset: IcosaAsset, now: Date = Date()) {
    guard let name = asset.licenseName else { return nil }
    let day = DateFormatter()
    day.locale = Locale(identifier: "en_US_POSIX")
    day.timeZone = TimeZone(identifier: "UTC")
    day.dateFormat = "yyyy-MM-dd"
    self.init(title: asset.title, artist: asset.artist, license: name, licenseURL: asset.licenseURL,
              source: asset.pageURL, assetID: asset.assetId, retrieved: day.string(from: now))
  }

  /// "“Ronin” by Joshua, CC BY 3.0".
  public var line: String { "“\(title)” by \(artist), \(license)" }

  // MARK: JSON

  public static let key = "Credit"

  public var json: JSONValue {
    var members: [(key: String, value: JSONValue)] = [
      ("Title", .string(title)), ("Artist", .string(artist)), ("License", .string(license)),
    ]
    if let licenseURL { members.append(("LicenseUrl", .string(licenseURL.absoluteString))) }
    if let source { members.append(("Source", .string(source.absoluteString))) }
    if let assetID { members.append(("AssetId", .string(assetID))) }
    if let retrieved { members.append(("Retrieved", .string(retrieved))) }
    return .object(members)
  }

  public init?(json: JSONValue) {
    guard let title = json["Title"]?.stringValue, let artist = json["Artist"]?.stringValue,
          let license = json["License"]?.stringValue else { return nil }
    self.init(title: title, artist: artist, license: license,
              licenseURL: json["LicenseUrl"]?.stringValue.flatMap(URL.init(string:)),
              source: json["Source"]?.stringValue.flatMap(URL.init(string:)),
              assetID: json["AssetId"]?.stringValue, retrieved: json["Retrieved"]?.stringValue)
  }

  /// The credit in a metadata.json object, if any.
  public static func read(fromMetadata raw: JSONValue) -> SketchCredit? {
    raw[PlumeExtras.key]?[key].flatMap(SketchCredit.init(json:))
  }

  /// Writes the credit into a metadata.json object (see the file header for the keys).
  public func write(into raw: inout JSONValue) {
    if case .object = raw {} else { raw = .object([]) }
    PlumeExtras.set(Self.key, json, in: &raw)
    if let assetID { raw.set("SourceId", .string(assetID)) }
    let authors = raw["Authors"]?.arrayValue?.compactMap(\.stringValue) ?? []
    if authors.isEmpty { raw.set("Authors", .array([.string(artist)])) }
  }

  /// The credit inside a `.tilt` file, if any (reads only metadata.json).
  public static func read(from url: URL) -> SketchCredit? {
    (try? TiltMetadataEditor.metadata(of: url)).flatMap(read(fromMetadata:))
  }

  /// `.tilt` bytes with this credit written in; everything else in the file is kept byte for byte.
  public func stamped(_ tilt: Data) throws -> Data {
    try TiltMetadataEditor.rewritingMetadata(of: tilt) { write(into: &$0) }
  }
}

/// The `PlumeExtras` object in metadata.json (`Sketch.privateMetadataKey`), which the editable model keeps on save.
public enum PlumeExtras {
  public static let key = "PlumeExtras"

  /// Sets (or with nil removes) one member of `PlumeExtras`, keeping the others.
  public static func set(_ member: String, _ value: JSONValue?, in raw: inout JSONValue) {
    var extras = raw[key] ?? .object([])
    if case .object = extras {} else { extras = .object([]) }
    extras.set(member, value)
    raw.set(key, extras)
  }
}

/// Reads or rewrites only metadata.json of a `.tilt`; the header, data.sketch, the thumbnail and any other entry
/// are copied unchanged (re-stored, uncompressed, as Plume writes every zip).
public enum TiltMetadataEditor {
  static func metadataEntryName(_ zip: ZipReader) throws -> String {
    if zip.contains(TiltFile.Entry.metadata) { return TiltFile.Entry.metadata }
    if zip.contains(TiltFile.Entry.legacyMetadata) { return TiltFile.Entry.legacyMetadata }
    throw TiltError.missingEntry(TiltFile.Entry.metadata)
  }

  public static func metadata(of data: Data) throws -> JSONValue {
    let zip = try ZipReader(data: data)
    return try JSONParser.parse(zip.extract(metadataEntryName(zip)))
  }

  public static func metadata(of url: URL) throws -> JSONValue {
    try metadata(of: Data(contentsOf: url, options: .mappedIfSafe))
  }

  public static func rewritingMetadata(of data: Data, _ edit: (inout JSONValue) throws -> Void) throws -> Data {
    let zip = try ZipReader(data: data)
    let metaName = try metadataEntryName(zip)
    var raw = try JSONParser.parse(zip.extract(metaName))
    try edit(&raw)
    var writer = ZipWriter(prefix: data.prefix(zip.prefixLength))
    var written = Set<String>()
    for entry in zip.entries where !entry.isDirectory && written.insert(entry.path).inserted {
      try writer.add(path: entry.path, data: entry.path == metaName ? JSONWriter.write(raw) : zip.extract(entry))
    }
    return writer.finalize()
  }
}
