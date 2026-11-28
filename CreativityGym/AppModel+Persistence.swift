// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// Saving, reopening and opening files, on the app model's side (Persistence/ has the store and the autosave timer).

import Foundation
import SketchModel
import TiltFormat

extension AppModel {
  /// The store for a real run. Unit tests and scripted launches paint scratch content and never save or restore.
  static func defaultStore() -> SketchStore? {
    isAutomatedRun ? nil : SketchStore.standard()
  }

  static var isAutomatedRun: Bool {
    let env = ProcessInfo.processInfo.environment
    if env["XCTestConfigurationFilePath"] != nil || env["XCTestBundlePath"] != nil { return true }
    let d = UserDefaults.standard
    return d.bool(forKey: "PlumeNoAutosave") || d.bool(forKey: "PlumeAutoEnter") || d.bool(forKey: "PlumeSkipOnboarding")
      || d.string(forKey: "PlumeSketch") != nil
  }

  /// Connects the document to the autosave timer. Call once, after `wirePalette()` (which owns `document.onChange`).
  func wireAutosave() {
    guard let autosave else { return }
    autosave.snapshot = { [weak self] in self?.makeSaveDocument() }
    let previous = document.onChange
    document.onChange = { [weak self] in
      previous?()
      self?.autosave?.noteChange()
    }
    session.onNestChange = { [weak self] nest in
      guard let self else { return }
      self.document.sketch.nest = nest
      self.autosave?.noteChange()
    }
  }

  /// The sketch as a file, nil while there is nothing worth saving: a new sketch gets its file with its first stroke
  /// or its first reference image.
  func makeSaveDocument() -> TiltDocument? {
    let sketch = document.sketch
    guard autosave?.currentURL != nil || sketch.activeStrokeCount > 0 || !sketch.metadata.images.isEmpty else { return nil }
    return sketch.makeDocument(catalog: catalog)
  }

  /// Reopens the sketch the last session ended on. False if there is none (the caller starts a blank canvas).
  func restoreLastSketch() async -> Bool {
    if await openPendingWidgetLink() == true { return true }   // a widget tap launched the app (Widget/)
    guard let url = autosave?.lastOpenedURL else { return false }
    return await open(url: url, name: SketchStore.displayName(of: url)) == .loaded
  }

  func openSaved(_ entry: SketchStore.Entry) {
    Task { await open(url: entry.url, name: entry.name) }
  }

  /// A `.tilt` handed to the app (Files, Share, "Open in"): copied into the sketch folder, then opened. The original
  /// is never changed.
  @discardableResult
  func openExternal(_ url: URL) async -> OpenOutcome {
    let name = SketchStore.displayName(of: url)
    guard let store = autosave?.store else { return await open(url: url, name: name) }
    let copied = !store.contains(url)
    do {
      let target = try store.importCopy(of: url)
      let outcome = await open(url: target, name: name)
      if outcome == .failed, copied { try? store.delete(target) }   // not a sketch: leave no stray file
      autosave?.refreshEntries()
      return outcome
    } catch {
      loadState = .failed("\(name): \(error.localizedDescription)")
      return .failed
    }
  }
}
