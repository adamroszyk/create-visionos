// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// Glue shared by the Gallery tab and spatial letters (docs/room-and-sharing-plan.md workstream C): the sketch library
// on disk, the credit of a shipped sample as the in-file credit, and the scratch folders downloads and letters use.

import Foundation
import StudioKit
import TiltFormat
import UniformTypeIdentifiers

extension AppModel {
  /// The Sketchbook folder as a `SketchLibrary` (the autosave store's folder; the standard one in a run without saving).
  var sketchLibrary: SketchLibrary? {
    if let store = autosave?.store { return SketchLibrary(sketchesFolder: store.directory) }
    return try? SketchLibrary.standard()
  }

  /// Writes `credit` into the sketch being painted, so every save of a painting over a credited sketch keeps it.
  func stampCreditOnDocument(_ credit: SketchCredit) {
    var raw = document.sketch.metadata.raw
    credit.write(into: &raw)
    document.sketch.metadata.raw = raw
  }
}

extension SampleCredit {
  /// The same credit in the form written into files (`PlumeExtras.Credit`).
  var sketchCredit: SketchCredit {
    SketchCredit(title: title, artist: artist, license: license, licenseURL: licenseURL, source: source,
                 assetID: assetID, retrieved: retrieved)
  }
}

enum SharingFolders {
  /// A fresh, empty scratch folder under Caches (`Gallery`, `Letters`, `LettersOut`), cleared of older runs' files.
  static func scratch(_ name: String) throws -> URL {
    let root = try FileManager.default.url(for: .cachesDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
      .appendingPathComponent("Plume-\(name)", isDirectory: true)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    // Anything a day old is left over from an earlier run.
    let old = Date().addingTimeInterval(-24 * 3600)
    for url in (try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: [.contentModificationDateKey])) ?? [] {
      let modified = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast
      if modified < old { try? FileManager.default.removeItem(at: url) }
    }
    let folder = root.appendingPathComponent(UUID().uuidString, isDirectory: true)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    return folder
  }
}

extension UTType {
  /// A spatial letter (`.plumeletter`, exported in Info.plist; conforms to the Tilt type).
  nonisolated static let plumeLetter = UTType(exportedAs: "com.100visionapps.plume.letter", conformingTo: .tiltSketch)
}
