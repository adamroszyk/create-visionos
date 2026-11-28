// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// The room (features 1 and 2): the "Hide paint behind real objects" setting, and Pin to room (APP-25): a saved sketch can be pinned where it is in your room. Pinning creates an ARKit
// WorldAnchor at the painting's place and writes the anchor's id plus where the painting sits relative to it into
// `placements.json` (StudioKit `PlacementBook`, device-local, keyed by the sketch's file name, never in the `.tilt`).
// When that sketch opens again, or the painting space opens with it, and the anchor is tracked in this room, the
// painting goes back exactly there; if ARKit has not found the anchor about 2 s after tracking runs, it opens in front
// of you as before. A two-fist grab that moves a pinned painting re-pins it; Recenter un-pins it.
// WorldAnchor persistence, relocalisation and accuracy are device-only (docs/device-testing.md, "Room").

import Foundation
import Observation
import PlumeRender
import StudioKit
import simd

private let log = PlumeLogger("pins")

@MainActor
@Observable
final class RoomModel {
  enum Status: Equatable {
    /// The open sketch is not pinned.
    case unpinned
    case pinning
    /// Pinned, and the painting is at its pinned place.
    case pinned
    /// Pinned; looking for the anchor in this room.
    case looking
    /// Pinned, but the anchor was not found here (another room, or not relocalised yet): placed in front of you.
    case notHere
    case failed(String)
  }

  /// Settings "Hide paint behind real objects" (feature 1): the room mesh occludes paint in passthrough.
  var occlusion = RoomDefaults.occlusionEnabled {
    didSet {
      UserDefaults.standard.set(occlusion, forKey: RoomDefaults.occlusionKey)
      model?.session.engine?.inbox.post(.setRoomOcclusion(occlusion))
    }
  }

  private(set) var status: Status = .unpinned
  private(set) var book: PlacementBook
  /// Bumped about once a second while the space is open, so views that show which pins are tracked refresh.
  private(set) var trackingTick = 0

  @ObservationIgnored private weak var model: AppModel?
  @ObservationIgnored private let bookURL: URL?
  @ObservationIgnored private var restoreTask: Task<Void, Never>?
  @ObservationIgnored private var followTask: Task<Void, Never>?
  @ObservationIgnored private var grabsSeen = 0
  @ObservationIgnored private var zoomSeen: simd_float4x4?
  @ObservationIgnored private var zoomSettled: Date?

  /// How long after tracking runs a pinned anchor may take to show up before the sketch opens in front of you.
  nonisolated static let findTimeout: Double = 2
  /// Pins of sketches untouched for a year are dropped (their anchors removed when the space next runs).
  nonisolated static let maxAge: TimeInterval = 365 * 86400

  init(model: AppModel, persist: Bool) {
    self.model = model
    let url = persist ? Self.defaultBookURL() : nil
    bookURL = url
    book = url.map(PlacementBook.load(from:)) ?? PlacementBook()
  }

  static func defaultBookURL() -> URL? {
    FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?
      .appendingPathComponent("Plume", isDirectory: true).appendingPathComponent(PlacementBook.fileName)
  }

  // MARK: What the UI reads

  /// The open sketch's key: its library file name (nil until it has a file).
  var currentKey: String? { model?.autosave?.currentURL?.lastPathComponent }

  var isCurrentPinned: Bool { currentKey.flatMap { book.pin(for: $0) } != nil }

  /// Pinning needs the painting space open, ARKit world tracking, a placed painting and a sketch with a file.
  var canPin: Bool {
    guard let model, model.spaceState == .open, currentKey != nil, model.session.tracking != nil else { return false }
    return model.session.sharedPlacement == nil
  }

  /// The sketch with this file name is pinned and its anchor is tracked in this room right now.
  func isPinnedHere(_ fileName: String) -> Bool {
    _ = trackingTick
    guard let pin = book.pin(for: fileName), let room = model?.session.tracking?.room else { return false }
    return room.anchor(pin.anchorID)?.isTracked == true
  }

  // MARK: Actions

  /// Pins the open sketch where it is now (re-pins if it was pinned: the old anchor is removed).
  func pin() async {
    guard canPin, let key = currentKey, let model, let room = model.session.tracking?.room,
          let engine = model.session.engine else { return }
    let snap = engine.placementProbe.snapshot
    guard snap.placed else { return }
    status = .pinning
    let (worldFromAnchor, anchorFromScene) = PlacementBook.anchorPose(forScene: snap.worldFromCanvas)
    do {
      let id = try await room.addAnchor(worldFromAnchor: worldFromAnchor)
      let old = book.setPin(.init(anchorID: id, anchorFromScene: anchorFromScene, savedAt: Date()), for: key)
      save()
      if let old { await room.removeAnchor(old.anchorID) }
      grabsSeen = snap.grabsEnded
      status = .pinned
      log.info("pinned \(key) to anchor \(id)")
      followGrabs()
    } catch {
      status = .failed(error.localizedDescription)
      log.error("pin failed: \(String(describing: error))")
    }
  }

  /// Un-pins the open sketch (Recenter, or the Pin button again).
  func unpin() {
    restoreTask?.cancel()
    followTask?.cancel()
    guard let key = currentKey, let pin = book.removePin(for: key) else {
      status = .unpinned
      return
    }
    save()
    status = .unpinned
    if let room = model?.session.tracking?.room { Task { await room.removeAnchor(pin.anchorID) } }
    log.info("unpinned \(key)")
  }

  func toggle() async {
    if isCurrentPinned { unpin() } else { await pin() }
  }

  // MARK: Events

  /// Another sketch is open (or a new canvas): put it back where it was pinned, if it was. Its zoom starts at 1.
  func documentChanged() {
    restore(zoomInverse: matrix_identity_float4x4)
  }

  /// The painting space opened (ARKit starts over with a new world origin): put a pinned sketch back. The engine may
  /// have kept the sketch's zoom while the space was closed, so the zoom is taken out of the pinned frame.
  func spaceOpened() {
    let zoom = model?.session.engine?.placementProbe.snapshot.zoomView ?? matrix_identity_float4x4
    restore(zoomInverse: zoom.inverse)
    tickWhileOpen()
  }

  func spaceClosed() {
    restoreTask?.cancel()
    followTask?.cancel()
  }

  /// Sketch files renamed or deleted: pins follow or go.
  func pruneAfterLibraryChange(existing: Set<String>) {
    let dropped = book.prune(existing: existing, maxAge: Self.maxAge)
    guard !dropped.isEmpty else { return }
    save()
    if let room = model?.session.tracking?.room {
      Task { for pin in dropped { await room.removeAnchor(pin.anchorID) } }
    }
  }

  // MARK: Private

  private func restore(zoomInverse: simd_float4x4) {
    restoreTask?.cancel()
    followTask?.cancel()
    guard let model, model.session.sharedPlacement == nil, let key = currentKey, let pin = book.pin(for: key) else {
      status = .unpinned
      return
    }
    status = .looking
    restoreTask = Task { [weak self] in
      let started = Date()
      var deadline: Date?
      while !Task.isCancelled {
        guard let self, let model = self.model, model.spaceState != .closed else { return }
        if let tracking = model.session.tracking {
          if let a = tracking.room.anchor(pin.anchorID), a.isTracked, let engine = model.session.engine {
            engine.inbox.post(.setPlacement(.fixed(a.worldFromAnchor * pin.anchorFromSceneMatrix * zoomInverse)))
            self.grabsSeen = engine.placementProbe.snapshot.grabsEnded
            self.status = .pinned
            log.info("restored \(key) at its pin")
            self.followGrabs()
            return
          }
          if deadline == nil, tracking.status.running { deadline = Date().addingTimeInterval(Self.findTimeout) }
        }
        if let d = deadline, Date() > d { self.status = .notHere; return }
        if Date().timeIntervalSince(started) > 20 { self.status = .notHere; return }
        try? await Task.sleep(for: .milliseconds(100))
      }
    }
  }

  /// While a pinned sketch is shown, a two-fist grab that moved it re-pins it when the hands let go.
  private func followGrabs() {
    followTask?.cancel()
    zoomSeen = nil
    zoomSettled = nil
    followTask = Task { [weak self] in
      while !Task.isCancelled {
        try? await Task.sleep(for: .milliseconds(250))
        guard let self, let model = self.model, model.spaceState == .open, self.status == .pinned,
              let engine = model.session.engine else { return }
        let snap = engine.placementProbe.snapshot
        if snap.grabsEnded != self.grabsSeen, !snap.grabbing {
          self.grabsSeen = snap.grabsEnded
          await self.pin()
          return   // pin() starts a new follower
        }
        // A zoom also moves the painting (the pin holds placement times zoom): re-pin once it has settled for 1 s.
        if snap.zoomView != zoomSeen ?? snap.zoomView, !snap.grabbing {
          if zoomSeen != nil { zoomSeen = snap.zoomView; zoomSettled = Date().addingTimeInterval(1) }
        }
        if zoomSeen == nil { zoomSeen = snap.zoomView }
        if let t = zoomSettled, Date() > t {
          zoomSettled = nil
          await self.pin()
          return
        }
      }
    }
  }

  /// A sketch file was renamed in the Sketchbook: its pin follows.
  func sketchRenamed(from old: String, to new: String) {
    guard old != new, book.pin(for: old) != nil else { return }
    book.rename(old, to: new)
    save()
  }

  /// A sketch file was deleted for good: its pin and anchor go.
  func sketchDeleted(_ fileName: String) {
    guard let pin = book.removePin(for: fileName) else { return }
    save()
    if let room = model?.session.tracking?.room { Task { await room.removeAnchor(pin.anchorID) } }
  }

  private func tickWhileOpen() {
    Task { [weak self] in
      while let self = self, self.model?.spaceState != .closed {
        self.trackingTick &+= 1
        try? await Task.sleep(for: .seconds(1))
      }
    }
  }

  private func save() {
    guard let bookURL else { return }
    do { try book.save(to: bookURL) } catch { log.error("placements.json not saved: \(String(describing: error))") }
  }
}

/// Launch argument and setting for room occlusion (`RenderSettings.roomOcclusion`).
enum RoomDefaults {
  /// Settings "Hide paint behind real objects" (on by default). Launch argument `-PlumeRoomOcclusion NO`.
  static let occlusionKey = "PlumeRoomOcclusion"

  static var occlusionEnabled: Bool {
    // `bool(forKey:)` also reads the launch argument's "NO" / "YES" strings.
    UserDefaults.standard.object(forKey: occlusionKey) == nil ? true : UserDefaults.standard.bool(forKey: occlusionKey)
  }
}
