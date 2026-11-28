// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// Paint Together (SharePlay), the shared canvas as one participant sees it: who has which strokes, which are shown,
// which canvas is current, and how a newcomer catches up. Pure and synchronous: it takes local actions and received
// messages and returns `Effect`s (messages to send, strokes to add, show or hide, a canvas to replace). The app side
// (PaintTogether.swift) carries the effects out on the document and the renderer. Unit-tested in
// PlumeTests/PaintTogetherTests.swift.
//
// Rules (docs/shareplay.md):
// - Every change carries a Lamport stamp (`ShareStamp`). A stroke's shown/hidden state is last-writer-wins by stamp,
//   so participants converge whatever order messages arrive in. A change about a stroke not received yet is kept
//   and applied when the stroke arrives.
// - Every stroke message names its canvas. A message for an older canvas is dropped; one for a newer canvas than
//   ours means we missed a "new canvas" or "opened a sketch": we ask the sender for the whole canvas again.
// - The participant who started the activity has the canvas. A newcomer says hello, everyone with the canvas answers,
//   the newcomer asks one of them for a snapshot and buffers live messages until it arrives. Strokes it painted while
//   waiting are put back on the shared canvas afterwards.

import Foundation

nonisolated struct PaintTogetherState {
  /// Who a message goes to.
  enum Recipient: Equatable { case all, only(UUID) }

  enum Effect: Equatable {
    case send(PaintMessage, to: Recipient)
    /// Drop the local sketch and show these strokes instead (hidden ones included, `active` false).
    case replaceCanvas([WireStroke])
    /// Strokes to add to the local sketch (`active` says whether they show).
    case add([WireStroke])
    /// Strokes already known to show or hide.
    case setActive([ShareStrokeID], Bool)
  }

  enum Phase: Equatable {
    /// Waiting for the canvas from someone who has it; `asked` is who we asked.
    case syncing(asked: UUID?)
    case established
  }

  /// A stroke in the local sketch when the session starts or a sketch is opened.
  struct LocalStroke {
    var record: Data
    var brush: UUID?
    var active: Bool
  }

  let me: UUID
  private(set) var phase: Phase
  private(set) var canvas: ShareStamp
  private(set) var clock: UInt64 = 0
  /// Every stroke of the current canvas, shown or hidden.
  private(set) var strokes: [ShareStrokeID: WireStroke] = [:]
  /// `strokes` in the order they joined the canvas (snapshots keep it, so everyone draws in the same order).
  private(set) var order: [ShareStrokeID] = []
  /// Peers who said they have the canvas.
  private(set) var establishedPeers: [UUID] = []
  private var asked: Set<UUID> = []
  private var nextSerial: UInt32 = 1
  /// Visibility changes for strokes not received yet (newest per stroke).
  private var pendingVisibility: [ShareStrokeID: VisibilityChange] = [:]
  /// Messages that arrived while syncing, replayed once the snapshot is in.
  private var buffered: [(PaintMessage, UUID)] = []
  /// Strokes painted here while syncing: they join the shared canvas once it arrives.
  private var unsynced: [ShareStrokeID] = []

  /// `initiator`: this device started the activity, so its sketch is the shared canvas.
  init(me: UUID, initiator: Bool) {
    self.me = me
    phase = initiator ? .established : .syncing(asked: nil)
    canvas = .zero
  }

  var isEstablished: Bool { phase == .established }

  func stroke(_ id: ShareStrokeID) -> WireStroke? { strokes[id] }

  /// The current canvas in order (a snapshot).
  var snapshotStrokes: [WireStroke] { order.compactMap { strokes[$0] } }

  private mutating func tick() -> ShareStamp {
    clock += 1
    return ShareStamp(time: clock, peer: me)
  }

  private mutating func see(_ s: ShareStamp) { clock = max(clock, s.time) }

  private mutating func newID() -> ShareStrokeID {
    defer { nextSerial += 1 }
    return ShareStrokeID(origin: me, serial: nextSerial)
  }

  // MARK: Local actions

  /// The session began: the local sketch gets stroke IDs (it is the shared canvas if we started the activity, and our
  /// fallback if nobody answers), and we say hello. Returns the IDs in the order given.
  mutating func begin(local: [LocalStroke]) -> (ids: [ShareStrokeID], effects: [Effect]) {
    canvas = tick()
    let ids = adopt(local)
    if case .syncing = phase { unsynced = [] }
    return (ids, [.send(.hello(established: isEstablished, reply: false), to: .all)])
  }

  private mutating func adopt(_ local: [LocalStroke]) -> [ShareStrokeID] {
    strokes = [:]
    order = []
    pendingVisibility = [:]
    let stamp = canvas
    return local.map { l in
      let id = newID()
      strokes[id] = WireStroke(id: id, brush: l.brush, record: l.record, active: l.active, stamp: stamp)
      order.append(id)
      return id
    }
  }

  /// A stroke was painted here.
  mutating func localStrokeCommitted(record: Data, brush: UUID?) -> (id: ShareStrokeID, effects: [Effect]) {
    let id = newID()
    let w = WireStroke(id: id, brush: brush, record: record, active: true, stamp: tick())
    strokes[id] = w
    order.append(id)
    guard isEstablished else {
      unsynced.append(id)
      return (id, [])
    }
    return (id, [.send(.strokes(canvas: canvas, strokes: [w]), to: .all)])
  }

  /// Strokes were shown or hidden here (undo, redo, erase). Unknown IDs are ignored.
  mutating func localVisibility(_ ids: [ShareStrokeID], active: Bool) -> [Effect] {
    let stamp = tick()
    var changes: [VisibilityChange] = []
    for id in ids where strokes[id] != nil {
      strokes[id]!.active = active
      strokes[id]!.stamp = stamp
      changes.append(VisibilityChange(id: id, active: active, stamp: stamp))
    }
    guard isEstablished, !changes.isEmpty else { return [] }
    return [.send(.visibility(canvas: canvas, changes: changes), to: .all)]
  }

  /// "New canvas" here: everyone starts over.
  mutating func localNewCanvas() -> [Effect] {
    canvas = tick()
    _ = adopt([])
    unsynced = []
    guard isEstablished else { return [] }
    return [.send(.newCanvas(canvas: canvas), to: .all)]
  }

  /// A sketch was opened here: it becomes everyone's canvas. Returns its stroke IDs in order.
  mutating func localOpened(_ local: [LocalStroke]) -> (ids: [ShareStrokeID], effects: [Effect]) {
    canvas = tick()
    let ids = adopt(local)
    unsynced = []
    guard isEstablished else { return (ids, []) }
    return (ids, [.send(.snapshot(canvas: canvas, strokes: snapshotStrokes), to: .all)])
  }

  /// Nobody sent the canvas in time: ask the next participant who has it, or (nobody has, or all failed) keep our own
  /// sketch as the canvas. Our canvas then has the oldest possible stamp, so the first message from anyone else's
  /// canvas makes us ask them for it instead of overwriting them.
  mutating func syncTimedOut() -> [Effect] {
    guard case .syncing = phase else { return [] }
    if let next = establishedPeers.first(where: { !asked.contains($0) }) { return ask(next) }
    phase = .established
    canvas = ShareStamp(time: 0, peer: me)
    for id in order { strokes[id]?.stamp = canvas }
    var effects: [Effect] = [.send(.hello(established: true, reply: false), to: .all)]
    effects += replayBuffered()
    return effects
  }

  /// A participant left.
  mutating func peerLeft(_ peer: UUID) -> [Effect] {
    establishedPeers.removeAll { $0 == peer }
    if case .syncing(let a) = phase, a == peer {
      phase = .syncing(asked: nil)
      if let next = establishedPeers.first(where: { !asked.contains($0) }) { return ask(next) }
    }
    return []
  }

  private mutating func ask(_ peer: UUID) -> [Effect] {
    asked.insert(peer)
    phase = .syncing(asked: peer)
    return [.send(.requestSnapshot, to: .only(peer))]
  }

  // MARK: Received

  mutating func receive(_ message: PaintMessage, from peer: UUID) -> [Effect] {
    guard peer != me else { return [] }
    switch message {
    case .hello(let established, let reply):
      var effects: [Effect] = []
      if established, !establishedPeers.contains(peer) { establishedPeers.append(peer) }
      if !reply, isEstablished { effects.append(.send(.hello(established: true, reply: true), to: .only(peer))) }
      if established, case .syncing(asked: nil) = phase { effects += ask(peer) }
      return effects

    case .requestSnapshot:
      guard isEstablished else { return [] }
      return [.send(.snapshot(canvas: canvas, strokes: snapshotStrokes), to: .only(peer))]

    case .snapshot(let c, let list):
      list.forEach { see($0.stamp) }
      see(c)
      if case .syncing = phase { return adoptSnapshot(c, list, from: peer) }
      guard c > canvas else { return [] }
      return adoptSnapshot(c, list, from: peer)

    case .newCanvas(let c):
      see(c)
      if case .syncing = phase {
        buffered.append((message, peer))
        return []
      }
      guard c > canvas else { return [] }
      canvas = c
      _ = adopt([])
      return [.replaceCanvas([])]

    case .strokes(let c, let list):
      list.forEach { see($0.stamp) }
      see(c)
      if let early = gate(message, canvas: c, from: peer) { return early }
      return merge(list)

    case .visibility(let c, let changes):
      changes.forEach { see($0.stamp) }
      see(c)
      if let early = gate(message, canvas: c, from: peer) { return early }
      return apply(changes)
    }
  }

  /// Buffers while syncing, drops an older canvas, re-syncs on a newer one. Nil: the message is for our canvas.
  private mutating func gate(_ message: PaintMessage, canvas c: ShareStamp, from peer: UUID) -> [Effect]? {
    if case .syncing = phase {
      buffered.append((message, peer))
      return []
    }
    if c < canvas { return [] }
    if c > canvas {
      // We missed the start of the sender's canvas: ask them for all of it, and keep this for after.
      buffered.append((message, peer))
      if !establishedPeers.contains(peer) { establishedPeers.insert(peer, at: 0) }
      asked = []
      return ask(peer)
    }
    return nil
  }

  private mutating func adoptSnapshot(_ c: ShareStamp, _ list: [WireStroke], from peer: UUID) -> [Effect] {
    let wasSyncing = !isEstablished
    phase = .established
    asked = []
    if !establishedPeers.contains(peer) { establishedPeers.append(peer) }
    // Strokes painted here while waiting (still in `strokes` until the canvas is replaced).
    let mine = wasSyncing ? unsynced.compactMap { strokes[$0] } : []
    unsynced = []
    canvas = c
    strokes = [:]
    order = []
    for w in list where strokes[w.id] == nil {
      strokes[w.id] = w
      order.append(w.id)
    }
    // Changes that arrived before their strokes.
    var replaced = snapshotStrokes
    for (i, w) in replaced.enumerated() {
      if let p = pendingVisibility.removeValue(forKey: w.id), p.stamp > w.stamp {
        replaced[i].active = p.active
        replaced[i].stamp = p.stamp
        strokes[w.id] = replaced[i]
      }
    }
    var effects: [Effect] = [.replaceCanvas(replaced)]
    effects += replayBuffered()
    if !mine.isEmpty {
      var rejoined: [WireStroke] = []
      for var w in mine {
        w.stamp = tick()
        strokes[w.id] = w
        order.append(w.id)
        rejoined.append(w)
      }
      effects.append(.add(rejoined))
      effects.append(.send(.strokes(canvas: canvas, strokes: rejoined), to: .all))
    }
    return effects
  }

  private mutating func replayBuffered() -> [Effect] {
    let queue = buffered
    buffered = []
    var effects: [Effect] = []
    for (m, p) in queue { effects += receive(m, from: p) }
    return effects
  }

  private mutating func merge(_ list: [WireStroke]) -> [Effect] {
    var added: [WireStroke] = []
    var shown: [ShareStrokeID] = [], hidden: [ShareStrokeID] = []
    for var w in list {
      if let known = strokes[w.id] {
        // Already have it (a snapshot and a live message crossed): only a newer visibility matters.
        if w.stamp > known.stamp, w.active != known.active {
          strokes[w.id]!.active = w.active
          strokes[w.id]!.stamp = w.stamp
          if w.active { shown.append(w.id) } else { hidden.append(w.id) }
        }
        continue
      }
      if let p = pendingVisibility.removeValue(forKey: w.id), p.stamp > w.stamp {
        w.active = p.active
        w.stamp = p.stamp
      }
      strokes[w.id] = w
      order.append(w.id)
      added.append(w)
    }
    var effects: [Effect] = []
    if !added.isEmpty { effects.append(.add(added)) }
    if !shown.isEmpty { effects.append(.setActive(shown, true)) }
    if !hidden.isEmpty { effects.append(.setActive(hidden, false)) }
    return effects
  }

  private mutating func apply(_ changes: [VisibilityChange]) -> [Effect] {
    var shown: [ShareStrokeID] = [], hidden: [ShareStrokeID] = []
    for c in changes {
      guard let known = strokes[c.id] else {
        if pendingVisibility[c.id].map({ c.stamp > $0.stamp }) ?? true { pendingVisibility[c.id] = c }
        continue
      }
      guard c.stamp > known.stamp else { continue }
      strokes[c.id]!.stamp = c.stamp
      guard c.active != known.active else { continue }
      strokes[c.id]!.active = c.active
      if c.active { shown.append(c.id) } else { hidden.append(c.id) }
    }
    var effects: [Effect] = []
    if !shown.isEmpty { effects.append(.setActive(shown, true)) }
    if !hidden.isEmpty { effects.append(.setActive(hidden, false)) }
    return effects
  }
}
