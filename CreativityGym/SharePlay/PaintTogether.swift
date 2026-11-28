// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// Paint Together (SharePlay): two to five people on a FaceTime call paint one canvas in one shared immersive space.
// This file is the app side: the GroupSession and its SystemCoordinator, the messenger, and carrying out
// `PaintTogetherState`'s effects on the document and the renderer. The rules and the wire format are pure code
// (PaintTogetherState.swift, PaintTogetherWire.swift); the design, including the coordinate scheme, is in
// docs/shareplay.md.
//
// Coordinates. Strokes are stored in canvas space (Unity left-handed decimetres, ADR 0003) and each device draws
// them through its own canvas placement and zoom. While a session runs every participant uses the same placement,
// `sharedWorldFromCanvas` (the canvas origin at the immersive space's origin, 1 unit = 10 cm, no fit, no floor
// offset), and the view is locked (`ZoomCommand.lockView`: two-fist grabs and zoom are ignored). The system puts every
// participant's immersive space origin in the same place in the shared space (SystemCoordinator with
// `supportsGroupImmersiveSpace`), so the same canvas coordinates land in the same spot for everyone.
//
// Attribution. Strokes from others enter the document through `PaintDocument.insertShared` (saved, never on the
// local undo stack), so undo takes back only your own strokes; undoing, redoing or erasing any stroke is shared as a
// visibility change.

import Combine
import Foundation
@preconcurrency import GroupActivities
import os
import PlumeMath
import PlumeRender
import SketchModel
import SwiftUI
import TiltFormat

nonisolated private let log = Logger(subsystem: "com.100visionapps.plume", category: "sharePlay")

@Observable
final class PaintTogether {
  enum Status: Equatable {
    /// No session.
    case off
    /// Joined, waiting for the canvas from someone who has it.
    case syncing
    /// Painting together.
    case live
  }

  private(set) var status: Status = .off
  /// People in the session, you included.
  private(set) var participantCount = 0
  /// Something to tell the user (SharePlay off, a participant on another version of Plume, ...). Nil when all is well.
  var notice: String?
  /// The session wants the painting space open; the host view (PaintTogetherViews.swift) opens it.
  private(set) var wantsSpace = false

  /// Render keys of strokes from others: above the painted, anonymous and loaded ranges (`SketchLoader` key space).
  static let remoteKeyBase: UInt64 = 1 << 60

  /// The canvas placement every participant uses while painting together: canvas origin at the space origin,
  /// Unity -> visionOS axes, 1 canvas unit = 10 cm.
  static let sharedWorldFromCanvas: simd_float4x4 =
    AxisConvention.unityToRealityKit * simd_float4x4(diagonal: SIMD4<Float>(0.1, 0.1, 0.1, 1))

  @ObservationIgnored private weak var model: AppModel?
  @ObservationIgnored private var session: GroupSession<PaintTogetherActivity>?
  @ObservationIgnored private var messenger: GroupSessionMessenger?
  @ObservationIgnored private var state: PaintTogetherState?
  @ObservationIgnored private var reassembler = PaintReassembler()
  @ObservationIgnored private var participants: [UUID: Participant] = [:]
  @ObservationIgnored private var tasks: [Task<Void, Never>] = []
  @ObservationIgnored private var started = false
  /// True while a received change is being applied to the document, so its callbacks are not sent back out.
  @ObservationIgnored private var applyingRemote = false
  @ObservationIgnored private var toLocal: [ShareStrokeID: StrokeID] = [:]
  @ObservationIgnored private var toShare: [StrokeID: ShareStrokeID] = [:]
  @ObservationIgnored private var nextRemoteKey = PaintTogether.remoteKeyBase
  /// Bumped whenever the canvas is replaced: geometry generated for an older canvas is dropped.
  @ObservationIgnored private var generation = 0
  /// Geometry reaches the renderer in the order it was asked for (a snapshot before the strokes that follow it).
  @ObservationIgnored private var geometryTail: Task<Void, Never>?
  /// Geometry that arrived before the renderer existed; posted when the space opens.
  @ObservationIgnored private var deferredGeometry: [PackedStroke] = []

  init(model: AppModel) {
    self.model = model
  }

  var isActive: Bool { status != .off }

  // MARK: Starting and ending

  /// Offers the activity to the FaceTime call (the system asks the local user first).
  func start() async {
    let activity = PaintTogetherActivity()
    switch await activity.prepareForActivation() {
    case .activationPreferred:
      do {
        _ = try await activity.activate()
      } catch {
        notice = String(localized: "Could not start SharePlay: \(error.localizedDescription)")
      }
    case .activationDisabled:
      notice = String(localized: "SharePlay is turned off. Turn it on in Settings > Apps > FaceTime > SharePlay.")
    case .cancelled:
      break
    @unknown default:
      break
    }
  }

  /// Leaves the session (the others carry on). Your copy of the painting stays and is saved.
  func leave() {
    session?.leave()
    end()
  }

  /// Receives sessions for this app's activity for as long as the app runs (the host view's task).
  func observeSessions() async {
    for await session in PaintTogetherActivity.sessions() {
      configure(session)
    }
  }

  private func configure(_ session: GroupSession<PaintTogetherActivity>) {
    end()
    self.session = session
    notice = nil
    let messenger = GroupSessionMessenger(session: session, deliveryMode: .reliable)
    self.messenger = messenger
    status = .syncing

    tasks.append(Task { [weak self] in
      // One shared immersive space, people placed around the painting.
      guard let coordinator = await session.systemCoordinator else { return }
      var c = coordinator.configuration
      c.supportsGroupImmersiveSpace = true
      c.spatialTemplatePreference = .surround
      coordinator.configuration = c
      for await style in coordinator.groupImmersionStyle {
        self?.followImmersion(style)
      }
    })
    tasks.append(Task { [weak self] in
      for await (data, context) in messenger.messages(of: Data.self) {
        self?.received(data, from: context.source)
      }
    })
    tasks.append(Task { [weak self] in
      for await s in session.$state.values {
        guard let self else { return }
        switch s {
        case .joined:
          self.beginSharing(session)
        case .invalidated(let reason):
          log.info("session ended: \(String(describing: reason), privacy: .public)")
          self.end()
          return
        default:
          break
        }
      }
    })
    tasks.append(Task { [weak self] in
      for await set in session.$activeParticipants.values {
        self?.participantsChanged(set)
      }
    })
    session.join()
  }

  /// The session is joined: our sketch gets shared IDs, the canvas is locked in place, and we say hello.
  private func beginSharing(_ session: GroupSession<PaintTogetherActivity>) {
    guard !started, let model else { return }
    started = true
    var st = PaintTogetherState(me: session.localParticipant.id, initiator: session.isLocallyInitiated)
    let local = localStrokes()
    let (ids, effects) = st.begin(local: local.map(\.stroke))
    state = st
    for (sid, id) in zip(local.map(\.id), ids) { map(id, sid) }

    let doc = model.document
    doc.onStrokeCommitted = { [weak self] id, commit in self?.localCommitted(id, commit) }
    doc.onStrokesActivated = { [weak self] ids, active in self?.localActivated(ids, active) }
    doc.onReplaced = { [weak self] in self?.localReplaced() }

    model.session.sharedPlacement = .fixed(Self.sharedWorldFromCanvas)
    lockCanvas()
    wantsSpace = true
    perform(effects)
    refreshStatus()

    // Nobody sent the canvas: ask the next participant who has it, and in the end keep our own.
    tasks.append(Task { [weak self] in
      for _ in 0 ..< 6 {
        try? await Task.sleep(for: .seconds(5))
        guard let self, !Task.isCancelled, self.state?.isEstablished == false else { return }
        if let effects = self.state?.syncTimedOut() { self.perform(effects) }
        self.refreshStatus()
      }
    })
  }

  /// Back to painting alone. Strokes from others stay in your sketch, as ordinary strokes.
  private func end() {
    tasks.forEach { $0.cancel() }
    tasks = []
    session = nil
    messenger = nil
    state = nil
    started = false
    reassembler = PaintReassembler()
    participants = [:]
    toLocal = [:]
    toShare = [:]
    deferredGeometry = []
    if let model {
      let doc = model.document
      doc.onStrokeCommitted = nil
      doc.onStrokesActivated = nil
      doc.onReplaced = nil
      if model.session.sharedPlacement != nil {
        model.session.sharedPlacement = nil
        model.session.zoom(.lockView(false))
      }
    }
    status = .off
    participantCount = 0
    wantsSpace = false
  }

  /// The painting space opened (or reopened): the shared placement and the lock apply to its renderer, and strokes
  /// that arrived while it was closed are drawn.
  func spaceOpened() {
    guard isActive, let engine = model?.session.engine else { return }
    lockCanvas()
    if !deferredGeometry.isEmpty {
      engine.inbox.post(.appendStrokes(deferredGeometry))
      deferredGeometry = []
    }
  }

  private func lockCanvas() {
    guard let session = model?.session else { return }
    session.engine?.inbox.post(.setPlacement(.fixed(Self.sharedWorldFromCanvas)))
    session.zoom(.lockView(true))
  }

  private func followImmersion(_ style: (any ImmersionStyle)?) {
    guard let model, let style else { return }
    if style is FullImmersionStyle, model.immersion != .full { model.setImmersion(.full) }
    if style is MixedImmersionStyle, model.immersion != .mixed { model.setImmersion(.mixed) }
  }

  private func participantsChanged(_ set: Set<Participant>) {
    let now = Dictionary(set.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
    let gone = participants.keys.filter { now[$0] == nil }
    participants.merge(now) { _, new in new }
    for id in gone {
      participants[id] = nil
      reassembler.forget(peer: id)
      if let effects = state?.peerLeft(id) { perform(effects) }
    }
    participantCount = set.count
  }

  private func refreshStatus() {
    guard let state else { return }
    status = state.isEstablished ? .live : .syncing
  }

  // MARK: Local changes -> everyone

  private func localCommitted(_ id: StrokeID, _ commit: StrokeCommit) {
    guard !applyingRemote, state != nil else { return }
    let data = PaintTogetherStrokes.encode(commit.record)
    guard let (sid, effects) = state?.localStrokeCommitted(record: data, brush: commit.brushGuid) else { return }
    map(sid, id)
    perform(effects)
  }

  private func localActivated(_ ids: [StrokeID], _ active: Bool) {
    guard !applyingRemote else { return }
    let sids = ids.compactMap { toShare[$0] }
    guard !sids.isEmpty, let effects = state?.localVisibility(sids, active: active) else { return }
    perform(effects)
  }

  /// "New canvas" or an opened sketch, here: it becomes everyone's canvas.
  private func localReplaced() {
    guard !applyingRemote, state != nil, let model else { return }
    newGeneration()
    if model.document.sketch.order.isEmpty {
      if let effects = state?.localNewCanvas() { perform(effects) }
      return
    }
    let local = localStrokes()
    guard let (ids, effects) = state?.localOpened(local.map(\.stroke)) else { return }
    for (sid, id) in zip(local.map(\.id), ids) { map(id, sid) }
    perform(effects)
  }

  private func localStrokes() -> [(id: StrokeID, stroke: PaintTogetherState.LocalStroke)] {
    guard let sketch = model?.document.sketch else { return [] }
    return sketch.order.compactMap { id in
      guard let s = sketch[id] else { return nil }
      return (id, .init(record: PaintTogetherStrokes.encode(s.record), brush: s.brushGuid, active: s.isActive))
    }
  }

  // MARK: Messages

  private func received(_ data: Data, from participant: Participant) {
    participants[participant.id] = participant
    do {
      guard let whole = try reassembler.accept(data, from: participant.id) else { return }
      let message = try PaintWire.decode(whole)
      guard let effects = state?.receive(message, from: participant.id) else { return }
      perform(effects)
      refreshStatus()
    } catch PaintWireError.unsupportedVersion(let v) {
      notice = String(localized: "Someone in this SharePlay has a different version of Create Brush. Update Create Brush on every Apple Vision Pro to paint together.")
      log.error("unsupported wire version \(v)")
    } catch {
      log.error("dropped a message: \(String(describing: error), privacy: .public)")
    }
  }

  private func send(_ message: PaintMessage, to recipient: PaintTogetherState.Recipient) {
    guard let messenger else { return }
    let to: Participants
    switch recipient {
    case .all:
      to = .all
    case .only(let id):
      guard let p = participants[id] else { return }
      to = .only(p)
    }
    do {
      for envelope in try PaintWire.envelopes(for: message) {
        messenger.send(envelope, to: to) { @Sendable error in
          if let error { log.error("send failed: \(String(describing: error), privacy: .public)") }
        }
      }
    } catch {
      log.error("could not encode a message: \(String(describing: error), privacy: .public)")
    }
  }

  // MARK: Effects -> the document and the renderer

  private func perform(_ effects: [PaintTogetherState.Effect]) {
    for effect in effects {
      switch effect {
      case .send(let message, let recipient):
        send(message, to: recipient)
      case .replaceCanvas(let strokes):
        replaceCanvas(strokes)
      case .add(let strokes):
        // A hidden stroke stays out of the document until someone shows it (the state keeps its data).
        for w in strokes where w.active { materialize(w) }
      case .setActive(let ids, let active):
        setActive(ids, active)
      }
    }
  }

  private func map(_ sid: ShareStrokeID, _ id: StrokeID) {
    toLocal[sid] = id
    toShare[id] = sid
  }

  private func newGeneration() {
    generation += 1
    toLocal = [:]
    toShare = [:]
    deferredGeometry = []
    nextRemoteKey = Self.remoteKeyBase
  }

  /// Someone else's stroke joins the document (not undoable here) and the renderer.
  private func materialize(_ w: WireStroke) {
    guard let model, let record = PaintTogetherStrokes.decode(w.record) else { return }
    let key = nextRemoteKey
    nextRemoteKey += 1
    applyingRemote = true
    let id = model.document.insertShared(record, brushGuid: w.brush, key: key)
    applyingRemote = false
    map(w.id, id)
    queueGeometry(PaintTogetherStrokes.document([(record, w.brush)])) { loaded in
      loaded.strokes.map { var s = $0; s.key = key; return s }
    }
  }

  private func setActive(_ ids: [ShareStrokeID], _ active: Bool) {
    guard let model else { return }
    var known: [StrokeID] = []
    for sid in ids {
      if let id = toLocal[sid], model.document.sketch[id] != nil {
        known.append(id)
      } else if active, let w = state?.stroke(sid) {
        // Never drawn here (it arrived hidden), or dropped from the history: draw it now.
        materialize(w)
      }
    }
    guard !known.isEmpty else { return }
    applyingRemote = true
    model.document.setSharedActive(known, active)
    applyingRemote = false
  }

  /// The canvas from someone else (a newcomer's catch-up, a "new canvas" or an opened sketch): the local sketch is
  /// saved, then replaced. The document changes at once; the geometry follows when generated.
  private func replaceCanvas(_ strokes: [WireStroke]) {
    guard let model else { return }
    newGeneration()
    let shown = strokes.compactMap { w -> (WireStroke, StrokeRecord)? in
      guard w.active, let r = PaintTogetherStrokes.decode(w.record) else { return nil }
      return (w, r)
    }
    model.autosave?.flush()   // the sketch being left keeps its file
    model.selectedSketchID = nil
    model.session.zoomNest = nil
    let doc = model.document
    if shown.isEmpty {
      applyingRemote = true
      doc.reset()
      applyingRemote = false
      model.session.showBlankCanvas()
      model.loadState = .idle
    } else {
      let tilt = PaintTogetherStrokes.document(shown.map { ($0.1, $0.0.brush) })
      // `SketchLoader` keys are a function of the record index, so the document maps them before the geometry exists.
      let keys = (0 ..< shown.count).map { Optional(SketchLoader.renderKey(forRecordAt: $0)) }
      applyingRemote = true
      doc.load(document: tilt, keys: keys)
      applyingRemote = false
      for (w, id) in zip(shown.map(\.0), doc.sketch.order) { map(w.id, id) }
      let name = String(localized: "Shared canvas")
      model.loadState = .loading(name)
      let catalog = model.catalog
      let gen = generation
      let previous = geometryTail
      geometryTail = Task { [weak self] in
        let loaded = await Task.detached(priority: .userInitiated) {
          try? SketchLoader.load(document: tilt, catalog: catalog)
        }.value
        await previous?.value
        guard let self, let model = self.model, gen == self.generation, let loaded else { return }
        model.session.show(OpenedSketch(document: tilt, loaded: loaded), name: name)
        let s = loaded.stats
        model.loadState = .loaded(name: name, strokes: s.strokesGenerated, vertices: s.vertexCount,
                                  seconds: s.seconds, skipped: s.strokesSkipped)
      }
    }
    model.autosave?.documentReplaced(url: nil)
  }

  /// Generates geometry off the main actor and posts it after everything queued before it, unless the canvas was
  /// replaced meanwhile.
  private func queueGeometry(_ tilt: TiltDocument, keyed: @escaping @Sendable (LoadedSketch) -> [PackedStroke]) {
    guard let model else { return }
    let catalog = model.catalog
    let gen = generation
    let previous = geometryTail
    geometryTail = Task { [weak self] in
      let parts = await Task.detached(priority: .userInitiated) {
        (try? SketchLoader.load(document: tilt, catalog: catalog)).map(keyed) ?? []
      }.value
      await previous?.value
      guard let self, let model = self.model, gen == self.generation, !parts.isEmpty else { return }
      guard let engine = model.session.engine else {
        self.deferredGeometry += parts
        return
      }
      engine.inbox.post(.appendStrokes(parts))
      // Hidden again before its geometry was ready.
      let keys = Set(parts.map(\.key))
      for key in keys {
        if let id = model.document.strokeID(forRenderKey: key), model.document.sketch[id]?.isActive == false {
          engine.inbox.post(.setStrokesVisible([key], false))
        }
      }
    }
  }
}

/// Strokes <-> the bytes on the wire: Tilt Brush's own `data.sketch` encoding of one stroke (brush index 0), so a
/// stroke arrives exactly as painted (seed, flags, colour, size, control points with pressure and time).
nonisolated enum PaintTogetherStrokes {
  static func encode(_ record: StrokeRecord) -> Data {
    var r = record
    r.brushIndex = 0
    r.sourceStrokeMask = nil
    return SketchBinary(strokes: [r]).write(policy: .standard(includeLayers: true))
  }

  static func decode(_ data: Data) -> StrokeRecord? {
    guard let sketch = try? SketchBinary.read(data), sketch.strokes.count == 1 else { return nil }
    return sketch.strokes[0]
  }

  /// A document of these strokes in order, with a brush index built from their GUIDs (what `SketchLoader` and
  /// `Sketch(document:)` read).
  static func document(_ strokes: [(record: StrokeRecord, brush: UUID?)]) -> TiltDocument {
    var meta = SketchMetadata()
    var slot: [UUID: Int32] = [:]
    var records: [StrokeRecord] = []
    records.reserveCapacity(strokes.count)
    for (record, brush) in strokes {
      var r = record
      if let brush, let s = slot[brush] {
        r.brushIndex = s
      } else {
        r.brushIndex = Int32(meta.brushIndex.count)
        meta.brushIndex.append(brush)
        if let brush { slot[brush] = r.brushIndex }
      }
      records.append(r)
    }
    return TiltDocument(metadata: meta, sketch: SketchBinary(strokes: records))
  }
}
