// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// Automatic saving (app-model-persistence-spec 4.2, first cut): the sketch is written to its file a few seconds after
// the last change, when the app goes to the background, when the space closes and before another sketch replaces it.
// A new sketch has no file until it has a stroke, so no empty "Untitled" files pile up. The next launch reopens the
// sketch you were on (`lastOpenedURL`).
//
// The snapshot (`TiltDocument`, a value) is taken on the main actor, the zip and the atomic write run off it. Writes
// are chained per controller so an older one can never land after a newer one.

import Foundation
import Observation
import TiltFormat

@MainActor
@Observable
final class AutosaveController {
  enum Status: Equatable {
    case idle
    case saving
    case saved(Date)
    case failed(String)
  }

  private(set) var status: Status = .idle
  /// The file the current sketch saves to; nil until the first save of a new sketch.
  private(set) var currentURL: URL?
  /// Saved sketches, newest first (refreshed after every save and when the sketch changes).
  private(set) var entries: [SketchStore.Entry] = []

  /// Seconds after the last change before it is written.
  nonisolated static let delay: Double = 3
  nonisolated static let lastSketchKey = "PlumeLastSketch"

  @ObservationIgnored let store: SketchStore
  @ObservationIgnored private let defaults: UserDefaults
  @ObservationIgnored private let version: String
  /// Makes the document to save from the live sketch, nil when there is nothing worth a file yet.
  @ObservationIgnored var snapshot: (() -> TiltDocument?)?
  @ObservationIgnored private var dirty = false
  @ObservationIgnored private var timer: Task<Void, Never>?
  @ObservationIgnored private var inFlight: Task<Result<Void, Error>, Never>?

  init(store: SketchStore, defaults: UserDefaults, version: String = ReleaseInfo.version) {
    self.store = store
    self.defaults = defaults
    self.version = version
    entries = store.list()
  }

  // MARK: What the model tells it

  /// The sketch changed (a stroke, an undo, a scene, the nest): write it soon.
  func noteChange() {
    dirty = true
    timer?.cancel()
    timer = Task { [weak self] in
      try? await Task.sleep(for: .seconds(Self.delay))
      guard !Task.isCancelled else { return }
      self?.beginSave()
    }
  }

  /// A different sketch is now the current one (opened, or a new canvas): `url` is its file, nil if it has none yet.
  /// Call `flush()` first to keep what the old one had.
  func documentReplaced(url: URL?) {
    timer?.cancel()
    dirty = false
    currentURL = url
    if let url, store.contains(url) {
      defaults.set(url.lastPathComponent, forKey: Self.lastSketchKey)
    } else {
      defaults.removeObject(forKey: Self.lastSketchKey)
    }
    entries = store.list()
  }

  /// Writes pending changes now, without waiting for the write. Returns at once.
  func flush() {
    timer?.cancel()
    beginSave()
  }

  /// Writes pending changes and waits until every write has landed.
  func flushAndWait() async {
    timer?.cancel()
    await beginSave()?.value
    _ = await inFlight?.value
  }

  /// The sketch to reopen at launch: the one the last session ended on, if its file is still there.
  var lastOpenedURL: URL? {
    guard let name = defaults.string(forKey: Self.lastSketchKey) else { return nil }
    let url = store.url(named: name)
    return FileManager.default.fileExists(atPath: url.path) ? url : nil
  }

  func refreshEntries() { entries = store.list() }

  /// Deletes a saved sketch from the list. The current sketch loses its file (it saves to a new one if it changes).
  func delete(_ entry: SketchStore.Entry) {
    try? store.delete(entry.url)
    if currentURL?.standardizedFileURL == entry.url.standardizedFileURL { documentReplaced(url: nil) }
    entries = store.list()
  }

  // MARK: Writing

  /// Takes the snapshot now and writes it in the background. Nil when nothing was pending.
  @discardableResult
  private func beginSave() -> Task<Void, Never>? {
    guard dirty, let document = snapshot?() else {
      if dirty, snapshot != nil { dirty = false }   // nothing worth saving yet (a new, empty sketch)
      return nil
    }
    dirty = false
    let target = currentURL ?? store.newFileURL()
    currentURL = target
    status = .saving
    let prior = inFlight
    let version = version
    let work = Task.detached(priority: .utility) { () -> Result<Void, Error> in
      _ = await prior?.value
      do {
        try document.write(to: target, applicationVersion: version)
        return .success(())
      } catch {
        return .failure(error)
      }
    }
    inFlight = work
    return Task { [weak self] in
      let result = await work.value
      guard let self else { return }
      switch result {
      case .success:
        // A newer change may have arrived meanwhile; its own save follows. Only the sketch we wrote is "the last one".
        if self.currentURL == target { self.defaults.set(target.lastPathComponent, forKey: Self.lastSketchKey) }
        if !self.dirty { self.status = .saved(Date()) }
      case .failure(let error):
        self.dirty = true   // retried with the next change
        self.status = .failed(error.localizedDescription)
      }
      self.entries = self.store.list()
    }
  }
}
