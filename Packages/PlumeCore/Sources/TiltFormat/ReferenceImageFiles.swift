// Copyright 2026 100visionapps. Portions derived from Tilt Brush, Copyright 2020 Google LLC.
// Licensed under the Apache License, Version 2.0. See LICENSE and NOTICE.
//
// Reference images inside a .tilt (TLS-27, FR-FIL-08). Tilt Brush and Open Brush reference an image by name only
// (`ImageIndex[].FileName`, plus Open Brush's `FilePath` relative to `Media Library/Images`; ImageWidget.cs:175-203),
// and the file itself lives in the user's Media Library. Plume also writes the image into the .tilt zip at the same
// relative path, `Media Library/Images/<FilePath>`, so a sketch carries its photos and unzipping it next to an
// Open Brush Media Library puts each file where Open Brush looks for it. Open Brush and Tilt Brush ignore zip
// entries they do not know, and read the ImageIndex exactly as they wrote it.
//
// Plume-only per-instance values ride in the ImageIndex entry under keys the upstream readers ignore
// (`PlumeOpacities`).

import Foundation
import MiniZip

public enum ReferenceImageFiles {
  /// Zip folder the image files are written to (the Media Library layout).
  public static let zipFolder = "Media Library/Images/"
  /// Image types Tilt Brush's ReferenceImageCatalog scans for (ReferenceImageCatalog.cs:301).
  public static let upstreamExtensions: Set<String> = ["jpg", "jpeg", "png"]

  /// Zip path of an image file (its `FilePath`, or `FileName`, relative to `Media Library/Images`).
  public static func zipPath(for relativePath: String) -> String {
    zipFolder + relativePath.replacingOccurrences(of: "\\", with: "/")
  }

  /// A file name that is not in `taken` (case-insensitive): "Photo.jpg", then "Photo 2.jpg", "Photo 3.jpg", ...
  /// Characters that are awkward in paths are replaced.
  public static func uniqueFileName(base: String, ext: String, taken: Set<String>) -> String {
    let bad = CharacterSet(charactersIn: "/\\:?*\"<>|").union(.controlCharacters)
    var clean = String(base.unicodeScalars.map { bad.contains($0) ? "_" : Character($0) })
      .trimmingCharacters(in: .whitespaces)
    if clean.isEmpty { clean = "Image" }
    let lower = Set(taken.map { $0.lowercased() })
    var n = 1
    while true {
      let name = n == 1 ? "\(clean).\(ext)" : "\(clean) \(n).\(ext)"
      if !lower.contains(name.lowercased()) { return name }
      n += 1
    }
  }
}

extension TiltImage {
  static let opacitiesKey = "PlumeOpacities"

  /// The path the image is found at, relative to `Media Library/Images`: Open Brush's `FilePath` first, then the
  /// Tilt Brush `FileName` (research 03 section 5.1).
  public var relativePath: String? { filePath ?? fileName }

  /// Plume's opacity per instance (parallel to `transforms`, 1 where missing). Upstream readers ignore the key.
  public var opacities: [Float] {
    get {
      let stored = raw[Self.opacitiesKey]?.arrayValue?.compactMap(\.floatValue) ?? []
      return transforms.indices.map { $0 < stored.count ? min(max(stored[$0], 0), 1) : 1 }
    }
    set {
      raw.set(Self.opacitiesKey, newValue.allSatisfy { $0 >= 1 } ? nil : .array(newValue.map(JSONValue.float)))
    }
  }
}

extension TiltDocument {
  /// The bytes of `image`'s file embedded in this .tilt, if any (`FilePath`, then `FileName`).
  public func embeddedImageData(for image: TiltImage) -> Data? {
    for path in [image.filePath, image.fileName].compactMap({ $0 }) {
      if let d = extraFiles[ReferenceImageFiles.zipPath(for: path)] { return d }
    }
    return nil
  }

  /// Embeds an image file at `relativePath` (relative to `Media Library/Images`).
  public mutating func embedImage(_ data: Data, relativePath: String) {
    extraFiles[ReferenceImageFiles.zipPath(for: relativePath)] = data
  }

  /// Drops embedded images no ImageIndex entry refers to any more.
  public mutating func pruneUnreferencedImages() {
    let used = Set(metadata.images.compactMap(\.relativePath).map(ReferenceImageFiles.zipPath(for:)))
    for path in extraFiles.keys where path.hasPrefix(ReferenceImageFiles.zipFolder) && !used.contains(path) {
      extraFiles[path] = nil
    }
  }
}

extension TiltFile {
  /// Zip entries that are not the three standard files, for `TiltDocument.extraFiles`.
  static func extraFiles(in zip: ZipReader) -> [String: Data] {
    let known: Set<String> = [Entry.metadata, Entry.legacyMetadata, Entry.sketch, Entry.thumbnail]
    var out: [String: Data] = [:]
    for e in zip.entries where !e.isDirectory && !known.contains(e.path) && out[e.path] == nil {
      if let d = try? zip.extract(e) { out[e.path] = d }
    }
    return out
  }
}
