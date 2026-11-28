// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// The Sketchbook's Gallery tab (docs/room-and-sharing-plan.md C1, app-model-persistence-spec 6.3): curated Creative
// Commons sketches from the Icosa Gallery to open or keep, each with its credit written into the file. This model is
// created when the tab opens, and nothing reaches the network before that. Anonymous and read-only: no sign-in, no
// upload. Safeguards (App Review 1.2): curated-only listing, a Report link per sketch, artists you hide (kept on this
// device), and a brand / franchise filter (`GallerySafety`).

import Foundation
import Observation
import StudioKit
import TiltFormat

@MainActor
@Observable
final class GalleryModel {
  enum Phase: Equatable { case idle, loading, loaded, failed(String) }

  static let hiddenAuthorsKey = "PlumeGalleryHiddenAuthors"
  static let brandFilterKey = "PlumeGalleryBrandFilter"

  var query = ""
  var order: IcosaClient.Order = .mostLiked {
    didSet { if order != oldValue { reload() } }
  }
  private(set) var phase: Phase = .idle
  /// What the grid shows: the pages loaded so far, minus what the safeguards hide.
  private(set) var assets: [IcosaAsset] = []
  private(set) var hasMore = false
  var selectedID: String?
  /// The sketch being downloaded (its buttons show progress).
  private(set) var busyAssetID: String?
  /// A short result or error ("Saved to My Sketches: Ronin").
  var message: String?
  var filtersBrands: Bool {
    didSet {
      UserDefaults.standard.set(filtersBrands, forKey: Self.brandFilterKey)
      applySafety()
    }
  }
  private(set) var hiddenAuthors: Set<String>

  @ObservationIgnored private let model: AppModel
  @ObservationIgnored private let client: IcosaClient
  @ObservationIgnored private var loaded: [IcosaAsset] = []
  @ObservationIgnored private var nextPageToken: String?
  @ObservationIgnored private var generation = 0

  init(model: AppModel, client: IcosaClient = IcosaClient()) {
    self.model = model
    self.client = client
    let d = UserDefaults.standard
    hiddenAuthors = Set(d.stringArray(forKey: Self.hiddenAuthorsKey) ?? [])
    filtersBrands = d.object(forKey: Self.brandFilterKey) as? Bool ?? true
  }

  var selected: IcosaAsset? { assets.first { $0.id == selectedID } }
  var safety: GallerySafety { GallerySafety(hiddenAuthors: hiddenAuthors, filtersBrands: filtersBrands) }

  // MARK: Browsing

  /// The first page for the current search and order (the tab opening, a search, a new order).
  func reload() {
    generation += 1
    loaded = []
    nextPageToken = nil
    assets = []
    hasMore = false
    Task { await loadPage() }
  }

  /// The next page, appended.
  func loadMore() {
    guard hasMore, phase != .loading else { return }
    Task { await loadPage() }
  }

  private func loadPage() async {
    let request = generation
    phase = .loading
    do {
      let page = try await client.list(query: query, pageToken: nextPageToken, orderBy: order)
      guard request == generation else { return }
      let known = Set(loaded.map(\.id))
      loaded += page.assets.filter { !known.contains($0.id) }
      nextPageToken = page.nextPageToken
      hasMore = page.hasMore
      phase = .loaded
      applySafety()
      if selectedID == nil { selectedID = assets.first?.id }
    } catch {
      guard request == generation else { return }
      phase = .failed(error.localizedDescription)
    }
  }

  private func applySafety() {
    assets = safety.visible(loaded)
    if let selectedID, !assets.contains(where: { $0.id == selectedID }) { self.selectedID = assets.first?.id }
  }

  /// Hides every sketch by this artist, on this device, from now on (Settings has no list yet: "Show hidden artists
  /// again" undoes all of them).
  func hideAuthor(of asset: IcosaAsset) {
    guard let key = GallerySafety.authorKey(asset) else { return }
    hiddenAuthors.insert(key)
    UserDefaults.standard.set(Array(hiddenAuthors).sorted(), forKey: Self.hiddenAuthorsKey)
    applySafety()
    message = String(localized: "Hidden: sketches by \(asset.artist).")
  }

  func showHiddenAuthors() {
    hiddenAuthors = []
    UserDefaults.standard.removeObject(forKey: Self.hiddenAuthorsKey)
    applySafety()
  }

  // MARK: Getting a sketch

  /// Downloads the sketch, writes its credit in, and leaves it in a scratch folder.
  private func download(_ asset: IcosaAsset) async throws -> URL {
    guard let credit = SketchCredit(asset: asset) else { throw IcosaError.noTiltFile }
    let data = try await client.downloadTilt(asset)
    let stamped = try await Task.detached(priority: .userInitiated) { try credit.stamped(data) }.value
    let folder = try SharingFolders.scratch("Gallery")
    let file = folder.appendingPathComponent(SketchNaming.sanitize(asset.title)).appendingPathExtension("tilt")
    try stamped.write(to: file, options: .atomic)
    return file
  }

  /// "Save to My Sketches": a credited copy in the Sketchbook.
  func save(_ asset: IcosaAsset) async {
    guard busyAssetID == nil else { return }
    busyAssetID = asset.id
    defer { busyAssetID = nil }
    message = nil
    do {
      let file = try await download(asset)
      defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
      guard let library = model.sketchLibrary else { return }
      let saved = try library.importCopy(of: file)
      model.autosave?.refreshEntries()
      message = String(localized: "Saved to My Sketches: \(saved.deletingPathExtension().lastPathComponent).")
    } catch {
      message = error.localizedDescription
    }
  }

  /// "Open": paints over the sketch like a sample. It joins My Sketches (with its credit) once you change it.
  func open(_ asset: IcosaAsset) async {
    guard busyAssetID == nil else { return }
    busyAssetID = asset.id
    defer { busyAssetID = nil }
    message = nil
    do {
      let file = try await download(asset)
      let outcome = await model.open(url: file, name: asset.title)
      if outcome == .failed {
        if case .failed(let text) = model.loadState { message = text } else {
          message = String(localized: "\(asset.title) could not be opened.")
        }
      }
    } catch {
      message = error.localizedDescription
    }
  }
}
