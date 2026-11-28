// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// Spatial letters (docs/room-and-sharing-plan.md C2). Sending: a sketch plus a short message and an optional "from"
// becomes a `.plumeletter` (a .tilt with `PlumeExtras.Letter`) in a scratch folder, shared through the share sheet.
// Receiving: a letter handed to the app (Messages, AirDrop, Mail, Files) is copied to a scratch folder, opened like
// a sample (nothing is saved until you keep it or paint on it), the painting space opens, the card with the
// message shows above the main window, and the sketch replays in the rhythm it was painted (`ReplaySchedule`).
// "Keep" copies it into My Sketches. There is no server.

import Foundation
import Observation
import PlumeRender
import StudioKit
import TiltFormat

@MainActor
@Observable
final class LetterCenter {
  static let shared = LetterCenter()

  /// A letter that arrived: what the card shows.
  struct Received: Equatable {
    var letter: SketchLetter
    var name: String
    /// The scratch copy that is open.
    var file: URL
    /// Set once "Keep" copied it into My Sketches.
    var kept: URL?
  }

  private(set) var received: Received?
  /// The host opens the painting space when this turns true (LetterHost).
  var wantsSpace = false
  /// The card above the main window.
  var showsCard = false
  private(set) var isReplaying = false
  var message: String?

  /// Remembered "from" name for the next letter you send (this device only).
  static let fromKey = "PlumeLetterFrom"

  static func isLetter(_ url: URL) -> Bool { url.pathExtension.lowercased() == SketchLetter.fileExtension }

  // MARK: Sending

  /// Writes `source` (a .tilt) as a letter in a scratch folder and returns it, ready for the share sheet. A sample's
  /// credit is written in too.
  func makeLetter(from source: URL, name: String, letter: SketchLetter, credit: SketchCredit?) async throws -> URL {
    UserDefaults.standard.set(letter.from, forKey: Self.fromKey)
    let folder = try SharingFolders.scratch("LettersOut")
    let out = folder.appendingPathComponent(SketchLetter.fileName(for: name))
    try await Task.detached(priority: .userInitiated) {
      var data = try Data(contentsOf: source)
      if let credit, SketchCredit.read(fromMetadata: try TiltMetadataEditor.metadata(of: data)) == nil {
        data = try credit.stamped(data)
      }
      try letter.stamped(data).write(to: out, options: .atomic)
    }.value
    return out
  }

  // MARK: Receiving

  /// A letter was opened with the app. Waits for the launch to settle (a cold launch reopens the last sketch first),
  /// copies it out of the inbox, opens it and asks for the painting space.
  func receive(_ url: URL, model: AppModel) async {
    for _ in 0 ..< 60 {
      if WidgetLinks.launchSettled, !model.isLoadingSketch { break }
      try? await Task.sleep(for: .milliseconds(100))
    }
    do {
      let folder = try SharingFolders.scratch("Letters")
      let copy = folder.appendingPathComponent(url.lastPathComponent)
      let scoped = url.startAccessingSecurityScopedResource()
      defer { if scoped { url.stopAccessingSecurityScopedResource() } }
      try FileManager.default.copyItem(at: url, to: copy)
      let letter = SketchLetter.read(from: copy) ?? SketchLetter(from: nil, message: "")
      let name = url.deletingPathExtension().lastPathComponent
      received = Received(letter: letter, name: name, file: copy)
      message = nil
      model.studioTab = .home
      guard await model.open(url: copy, name: name) == .loaded else {
        message = String(localized: "This letter could not be opened.")
        showsCard = true
        return
      }
      showsCard = true
      if model.spaceState == .open { await replay(model: model) } else { wantsSpace = true }
    } catch {
      message = error.localizedDescription
      showsCard = true
    }
  }

  /// The space opened for a letter: play it.
  func spaceOpened(model: AppModel) {
    guard wantsSpace else { return }
    wantsSpace = false
    Task { await replay(model: model) }
  }

  /// Plays the letter from the start: it is shown again (what you painted over it since stays only if you kept it),
  /// then drawn in by its timestamps.
  func replay(model: AppModel) async {
    guard let received else { return }
    let url = received.kept ?? received.file
    isReplaying = true
    defer { isReplaying = false }
    let catalog = model.catalog
    guard let times = try? await Task.detached(priority: .userInitiated, operation: {
      try OpenedSketch.read(url: url, catalog: catalog).replayTimes()
    }).value else { return }
    guard await model.open(url: url, name: received.name) == .loaded else { return }
    if !AppModel.isAutomatedRun { model.session.engine?.inbox.post(.revealSketchTimed(times)) }
  }

  /// Copies the letter into My Sketches; painting on it from now on saves there.
  func keep(model: AppModel) async {
    guard var received, received.kept == nil, let library = model.sketchLibrary else { return }
    do {
      await model.autosave?.flushAndWait()
      let kept = try library.importCopy(of: received.file)
      received.kept = kept
      self.received = received
      if let autosave = model.autosave, autosave.store.contains(kept) {
        autosave.documentReplaced(url: kept)
      }
      model.autosave?.refreshEntries()
      message = String(localized: "Kept in My Sketches as \(kept.deletingPathExtension().lastPathComponent).")
    } catch {
      message = error.localizedDescription
    }
  }

  func dismiss() {
    showsCard = false
    message = nil
  }
}

extension AppModel {
  var letters: LetterCenter { LetterCenter.shared }

  var isLoadingSketch: Bool {
    if case .loading = loadState { return true }
    return false
  }
}

extension OpenedSketch {
  /// When each of the renderer's strokes appears in the letter replay, in the order they are added (the file order):
  /// every piece of a record shares the record's time.
  nonisolated func replayTimes() -> [Double] {
    let schedule = ReplaySchedule(strokes: document.sketch.strokes)
    var recordOfKey: [UInt64: Int] = [:]
    for (i, key) in loaded.keys.enumerated() { if let key { recordOfKey[key] = i } }
    return loaded.strokes.map { s in recordOfKey[s.key].map { schedule.startTimes[$0] } ?? 0 }
  }
}
