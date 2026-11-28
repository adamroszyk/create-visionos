// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// The Sketchbook window's state: the sketches you saved, the samples, and Recently Deleted; which one is selected
// and shown as a live 3D diorama; and everything you can do to one (open, save a copy, rename, duplicate, share,
// delete, restore). Saving itself is the autosave controller's job (Persistence/): this model only asks it to write
// now, and tells it when the sketch it is writing changed name or went away.

import BrushKit
import Foundation
import Observation
import StudioKit
import SwiftUI
import TiltFormat
import UIKit
import UniformTypeIdentifiers

extension AppModel {
  /// The scene id of the Sketchbook window (PlumeApp.swift).
  static let sketchbookWindowID = "sketchbook"
}

extension Notification.Name {
  /// Posted by the hand palette's Sketchbook button; the Studio window opens the Sketchbook window.
  static let plumeOpenSketchbook = Notification.Name("plume.openSketchbook")
}

extension UTType {
  /// A Tilt Brush / Open Brush / Plume sketch (declared in Info.plist; `.tilt`).
  nonisolated static let tiltSketch = UTType(importedAs: "com.100visionapps.plume.tilt", conformingTo: .data)
}

/// A sketch file as something to share: the .tilt itself, as a file.
struct SketchFile: Transferable {
  let url: URL
  static var transferRepresentation: some TransferRepresentation {
    FileRepresentation(exportedContentType: .tiltSketch) { SentTransferredFile($0.url) }
  }
}

@MainActor
@Observable
final class SketchbookModel {
  enum Tab: String, CaseIterable, Identifiable {
    case mySketches = "My Sketches"
    case starters = "Starters"
    case samples = "Samples"
    /// Curated sketches from the Icosa Gallery (Gallery/). The only tab that reaches the network.
    case gallery = "Gallery"
    case recentlyDeleted = "Recently Deleted"
    var id: String { rawValue }
  }

  struct Item: Identifiable, Hashable {
    enum Kind { case saved, sample, trashed }
    let kind: Kind
    let name: String
    let url: URL
    let modified: Date
    let size: Int64
    /// The artist and license of a shipped sample.
    var credit: SampleCredit? = nil
    var id: String { url.path }
  }

  /// What `TiltProbe` read from the file, for the detail lines.
  struct Details: Equatable {
    var strokes: Int?
    var scene: String?
    var authors: [String]
    var app: String?
    /// The credit written inside the file (a Gallery download, a copied sample), if any.
    var credit: SketchCredit? = nil
  }

  var tab: Tab = .mySketches {
    didSet { if tab != oldValue { refresh(); select(items.first) } }
  }
  private(set) var items: [Item] = []
  private(set) var selectedID: String?
  private(set) var details: Details?
  /// A short result or error to show ("Saved a copy: Garden copy").
  var message: String?
  /// The saved sketches and the samples exist (the tab bar hides Samples when there are none).
  private(set) var hasSamples = false
  private(set) var trashCount = 0

  let diorama: DioramaController
  let thumbnails: DioramaThumbnails
  @ObservationIgnored private let model: AppModel
  @ObservationIgnored private(set) var library: SketchLibrary?
  @ObservationIgnored private var sceneNames: [UUID: String] = [:]
  @ObservationIgnored private var storedThumbnails: [String: UIImage] = [:]
  @ObservationIgnored private var detailsRequest = 0

  init(model: AppModel) {
    self.model = model
    diorama = DioramaController(catalog: model.catalog)
    thumbnails = DioramaThumbnails(catalog: model.catalog)
    if let store = model.autosave?.store {
      library = SketchLibrary(sketchesFolder: store.directory)
    } else {
      library = try? SketchLibrary.standard()
    }
    try? library?.prepare()
    library?.purgeTrash()
    for preset in (try? EnvironmentCatalog.bundled()) ?? [] { sceneNames[preset.guid] = DisplayNames.scene(preset) }
    // Launch arguments for screenshots and demos: -PlumeSketchbookTab samples|deleted, -PlumeSketchbookSelect <name>.
    let launch = UserDefaults.standard
    switch launch.string(forKey: "PlumeSketchbookTab")?.lowercased() {
    case "samples": tab = .samples
    case "starters": tab = .starters
    case "deleted": tab = .recentlyDeleted
    case "gallery": tab = .gallery
    default: break
    }
    refresh()
    if let name = launch.string(forKey: "PlumeSketchbookSelect"), let match = items.first(where: { $0.name == name }) {
      select(match)
    } else {
      select(items.first)
    }
  }

  var selected: Item? { items.first { $0.id == selectedID } }

  /// The sketch being painted is this file.
  func isCurrent(_ item: Item) -> Bool {
    guard item.kind == .saved, let current = model.autosave?.currentURL else { return false }
    return current.standardizedFileURL == item.url.standardizedFileURL
  }

  /// "Saved", "Saving…", or why it is not saved: the autosave controller's state in words.
  var saveStatus: String {
    guard let autosave = model.autosave else { return String(localized: "Not saving in this run") }
    switch autosave.status {
    case .idle: return String(localized: "Saved automatically")
    case .saving: return String(localized: "Saving…")
    case .saved: return String(localized: "Saved")
    case .failed(let message): return String(localized: "Not saved: \(message)")
    }
  }

  // MARK: Listing

  func refresh() {
    model.autosave?.refreshEntries()
    let samples = model.sketches.map { sample in
      let v = try? sample.url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
      return Item(kind: .sample, name: sample.name, url: sample.url, modified: v?.contentModificationDate ?? .distantPast,
                  size: Int64(v?.fileSize ?? 0), credit: sample.credit)
    }
    hasSamples = !samples.isEmpty
    trashCount = library?.trashedEntries().count ?? 0
    switch tab {
    case .mySketches:
      items = (library?.entries() ?? []).map { Item(kind: .saved, name: $0.name, url: $0.url, modified: $0.modified, size: $0.size) }
    case .starters:
      items = model.starters.map { s in
        let v = try? s.url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
        return Item(kind: .sample, name: s.name, url: s.url, modified: v?.contentModificationDate ?? .distantPast,
                    size: Int64(v?.fileSize ?? 0))
      }
    case .samples:
      items = samples
    case .gallery:
      items = []   // GalleryView lists the remote sketches itself
    case .recentlyDeleted:
      items = (library?.trashedEntries() ?? []).map { Item(kind: .trashed, name: $0.name, url: $0.url, modified: $0.modified, size: $0.size) }
    }
    if let selectedID, !items.contains(where: { $0.id == selectedID }) { select(items.first) }
  }

  // MARK: Selecting

  /// Shows `item` as a diorama and reads its details. A sketch being painted is written first, so the diorama is current.
  func select(_ item: Item?) {
    selectedID = item?.id
    details = nil
    guard let item else {
      diorama.clear()
      return
    }
    detailsRequest += 1
    let request = detailsRequest
    Task {
      if isCurrent(item) { await model.autosave?.flushAndWait() }
      guard request == detailsRequest else { return }
      diorama.show(url: item.url, name: item.name)
      let url = item.url
      let (summary, credit) = await Task.detached(priority: .utility) {
        (try? TiltProbe.probe(url: url), SketchCredit.read(from: url))
      }.value
      guard request == detailsRequest, let summary else { return }
      details = Details(strokes: summary.strokeCount, scene: summary.environment.flatMap { sceneNames[$0] },
                        authors: summary.authors, app: summary.applicationName, credit: credit)
    }
  }

  /// The picture stored inside the file, shown on a card until the diorama is rendered.
  func storedThumbnail(for item: Item) async -> UIImage? {
    if let hit = storedThumbnails[item.id] { return hit }
    let url = item.url
    let data = await Task.detached(priority: .utility) { (try? TiltProbe.probe(url: url))?.thumbnail }.value
    guard let data, let image = UIImage(data: data) else { return nil }
    storedThumbnails[item.id] = image
    return image
  }

  // MARK: Actions

  /// Opens the sketch for painting (a saved one, or a sample to paint over).
  func open(_ item: Item) async {
    message = nil
    switch item.kind {
    case .saved:
      let outcome = await model.open(url: item.url, name: item.name)
      if outcome == .failed { message = failureText(default: String(localized: "\(item.name) could not be opened.")) }
    case .sample:
      if let sample = (model.starters + model.sketches).first(where: { $0.url == item.url }) {
        await model.select(sample).value
        // A painting over a sample keeps the sample's credit in every save.
        if let credit = item.credit, model.selectedSketchID == sample.id { model.stampCreditOnDocument(credit.sketchCredit) }
      }
    case .trashed:
      break
    }
    refresh()
  }

  /// Writes the sketch you are painting now (it also saves by itself a few seconds after each change).
  func saveNow() async {
    guard let autosave = model.autosave else {
      message = String(localized: "Saving is off in this run.")
      return
    }
    await autosave.flushAndWait()
    if case .failed(let reason) = autosave.status {
      message = String(localized: "Not saved: \(reason)")
    } else if autosave.currentURL == nil {
      message = String(localized: "Nothing to save yet: paint something first.")
    } else {
      message = String(localized: "Saved \(autosave.currentURL.map { SketchStore.displayName(of: $0) } ?? "").")
    }
    refresh()
  }

  /// A copy of the sketch you are painting, as its own file. You keep painting the original.
  func saveCopy() async {
    guard let autosave = model.autosave, let library else { return }
    await autosave.flushAndWait()
    guard let current = autosave.currentURL else {
      message = String(localized: "Nothing to copy yet: paint something first.")
      return
    }
    do {
      let copy = try library.duplicate(current)
      message = String(localized: "Saved a copy: \(SketchStore.displayName(of: copy)).")
      refresh()
      tab = .mySketches
      select(items.first { $0.url.standardizedFileURL == copy.standardizedFileURL })
    } catch {
      message = error.localizedDescription
    }
  }

  func duplicate(_ item: Item) async {
    guard let library else { return }
    do {
      if isCurrent(item) { await model.autosave?.flushAndWait() }
      let copy = try item.kind == .sample ? library.importCopy(of: item.url) : library.duplicate(item.url)
      // A copied sample carries its credit inside the file, so it survives every later copy and save.
      if let credit = item.credit?.sketchCredit, SketchCredit.read(from: copy) == nil {
        try SketchIO.write(data: try credit.stamped(Data(contentsOf: copy)), to: copy)
      }
      message = item.kind == .sample ? String(localized: "Added to My Sketches: \(SketchStore.displayName(of: copy))")
                                      : String(localized: "Duplicated: \(SketchStore.displayName(of: copy))")
      tab = .mySketches
      refresh()
      select(items.first { $0.url.standardizedFileURL == copy.standardizedFileURL })
    } catch {
      message = error.localizedDescription
    }
  }

  func rename(_ item: Item, to name: String) async {
    guard let library, item.kind == .saved else { return }
    do {
      let wasCurrent = isCurrent(item)
      if wasCurrent { await model.autosave?.flushAndWait() }
      let renamed = try library.rename(item.url, to: name)
      model.room.sketchRenamed(from: item.url.lastPathComponent, to: renamed.lastPathComponent)
      if wasCurrent { model.autosave?.documentReplaced(url: renamed) }
      message = String(localized: "Renamed to \(SketchStore.displayName(of: renamed)).")
      refresh()
      select(items.first { $0.url.standardizedFileURL == renamed.standardizedFileURL })
    } catch {
      message = error.localizedDescription
    }
  }

  /// Moves a saved sketch to Recently Deleted (kept 30 days). If it is the one being painted, the canvas starts over.
  func moveToTrash(_ item: Item) {
    guard let library, item.kind == .saved else { return }
    do {
      let wasCurrent = isCurrent(item)
      try library.trash(item.url)
      if wasCurrent {
        model.autosave?.documentReplaced(url: nil)   // nothing left to save to; and no write of the old state
        model.newCanvas()
      }
      message = String(localized: "Moved \(item.name) to Recently Deleted. It stays there for 30 days.")
      refresh()
    } catch {
      message = error.localizedDescription
    }
  }

  func restore(_ item: Item) {
    guard let library, item.kind == .trashed else { return }
    do {
      let restored = try library.restore(item.url)
      message = String(localized: "Restored \(SketchStore.displayName(of: restored)).")
      tab = .mySketches
      select(items.first { $0.url.standardizedFileURL == restored.standardizedFileURL })
    } catch {
      message = error.localizedDescription
    }
  }

  func deleteForever(_ item: Item) {
    guard let library, item.kind == .trashed else { return }
    do {
      try library.deletePermanently(item.url)
      model.room.sketchDeleted(item.url.lastPathComponent)
      message = String(localized: "Deleted \(item.name) for good.")
      refresh()
    } catch {
      message = error.localizedDescription
    }
  }

  /// A file chosen in the Files picker (or dropped on the app): copied into My Sketches and opened.
  func importFile(_ url: URL) async {
    message = nil
    let outcome = await model.openExternal(url)
    if outcome == .failed { message = failureText(default: String(localized: "That file is not a sketch Create Brush can open.")) }
    tab = .mySketches
    refresh()
    if let current = model.autosave?.currentURL {
      select(items.first { $0.url.standardizedFileURL == current.standardizedFileURL })
    }
  }

  /// Starts a blank sketch.
  func newSketch() {
    message = nil
    model.newCanvas()
    refresh()
  }

  private func failureText(default fallback: String) -> String {
    if case .failed(let text) = model.loadState { return text }
    return fallback
  }

  func shutdown() { diorama.shutdown() }
}
