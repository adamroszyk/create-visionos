// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// Paint Together (SharePlay): the wire format, envelopes, the stroke codec and the shared-canvas rules, with a small
// in-memory network standing in for FaceTime. A real GroupSession cannot run in the simulator; see docs/shareplay.md
// for what only a headset can show.

import BrushKit
import PlumeMath
import PlumeRender
import SketchModel
import TiltFormat
import XCTest
@testable import CreativityGym

@MainActor
final class PaintTogetherTests: XCTestCase {
  private let a = UUID(uuidString: "00000000-0000-0000-0000-00000000000A")!
  private let b = UUID(uuidString: "00000000-0000-0000-0000-00000000000B")!
  private let c = UUID(uuidString: "00000000-0000-0000-0000-00000000000C")!

  private func record(_ seed: Int32, points: Int = 6) -> StrokeRecord {
    let cps = (0 ..< points).map { i in
      ControlPoint(position: Vec3(Float(seed), 1 + 0.25 * Float(i), -3.5), orientation: .identity,
                   pressure: 0.5 + Float(i) / Float(2 * points), timestampMs: 1000 + 17 * UInt32(i))
    }
    var r = StrokeRecord(brushIndex: 3, color: SIMD4(0.9, 0.2, 0.4, 1), brushSize: 0.35, controlPoints: cps)
    r.seed = seed
    r.brushScale = 1.5
    r.group = 7
    r.flags = [.isGroupContinue]
    return r
  }

  private func wire(_ id: ShareStrokeID, active: Bool = true, time: UInt64 = 1) -> WireStroke {
    WireStroke(id: id, brush: UUID(), record: PaintTogetherStrokes.encode(record(Int32(id.serial))), active: active,
               stamp: ShareStamp(time: time, peer: id.origin))
  }

  // MARK: Wire

  func testEveryMessageRoundTripsThroughTheVersionedFrame() throws {
    let id = ShareStrokeID(origin: a, serial: 4)
    let stamp = ShareStamp(time: 9, peer: b)
    let messages: [PaintMessage] = [
      .hello(established: true, reply: false),
      .requestSnapshot,
      .snapshot(canvas: stamp, strokes: [wire(id), wire(ShareStrokeID(origin: b, serial: 1), active: false)]),
      .strokes(canvas: stamp, strokes: [wire(id)]),
      .visibility(canvas: stamp, changes: [VisibilityChange(id: id, active: false, stamp: stamp)]),
      .newCanvas(canvas: stamp),
    ]
    for m in messages {
      XCTAssertEqual(try PaintWire.decode(PaintWire.encode(m)), m)
    }
  }

  func testAFrameFromAnotherVersionIsRefused() throws {
    let encoder = PropertyListEncoder()
    encoder.outputFormat = .binary
    let future = try encoder.encode(PaintWireFrame(.requestSnapshot, version: 2))
    XCTAssertThrowsError(try PaintWire.decode(future)) { error in
      XCTAssertEqual(error as? PaintWireError, .unsupportedVersion(2))
    }
  }

  func testStampsOrderByTimeThenPeer() {
    XCTAssertLessThan(ShareStamp(time: 1, peer: b), ShareStamp(time: 2, peer: a))
    XCTAssertLessThan(ShareStamp(time: 2, peer: a), ShareStamp(time: 2, peer: b))
    XCTAssertLessThan(ShareStamp.zero, ShareStamp(time: 0, peer: a))
  }

  // MARK: Envelopes

  func testALongMessageIsCutAndPutBackTogetherInAnyOrder() throws {
    let strokes = (1 ... 40).map { wire(ShareStrokeID(origin: a, serial: UInt32($0))) }
    let message = PaintMessage.snapshot(canvas: ShareStamp(time: 3, peer: a), strokes: strokes)
    let pieces = try PaintWire.envelopes(for: message, maxChunk: 997)
    XCTAssertGreaterThan(pieces.count, 5)
    XCTAssertTrue(pieces.allSatisfy { $0.count <= 997 + PaintEnvelope.headerBytes })

    var r = PaintReassembler()
    var out: Data?
    // Reversed, with a duplicate, interleaved with another sender's single-piece message.
    for (i, p) in pieces.reversed().enumerated() {
      if i == 2 { XCTAssertNil(try r.accept(p, from: a)) }   // the duplicate
      if i == 3 {
        let other = try XCTUnwrap(try r.accept(try PaintWire.envelopes(for: .requestSnapshot)[0], from: b))
        XCTAssertEqual(try PaintWire.decode(other), .requestSnapshot)
      }
      if let whole = try r.accept(p, from: a) {
        XCTAssertNil(out)
        out = whole
      }
    }
    XCTAssertEqual(try PaintWire.decode(XCTUnwrap(out)), message)
    XCTAssertEqual(r.openTransfers, 0)
  }

  func testPiecesOfTheSameTransferFromTwoSendersStayApart() throws {
    let transfer = UUID()
    let one = PaintEnvelope.split(Data(repeating: 1, count: 30), transfer: transfer, maxChunk: 10)
    let two = PaintEnvelope.split(Data(repeating: 2, count: 30), transfer: transfer, maxChunk: 10)
    var r = PaintReassembler()
    XCTAssertNil(try r.accept(one[0], from: a))
    XCTAssertNil(try r.accept(two[0], from: b))
    XCTAssertNil(try r.accept(one[1], from: a))
    XCTAssertNil(try r.accept(two[1], from: b))
    XCTAssertEqual(try r.accept(two[2], from: b), Data(repeating: 2, count: 30))
    XCTAssertEqual(try r.accept(one[2], from: a), Data(repeating: 1, count: 30))
    r.forget(peer: a)
  }

  func testAnythingButAnEnvelopeIsRejected() {
    var r = PaintReassembler()
    XCTAssertThrowsError(try r.accept(Data("hello".utf8), from: a))
    var bad = PaintEnvelope.split(Data([1, 2, 3]), transfer: UUID(), maxChunk: 10)[0]
    bad[0] = 0
    XCTAssertThrowsError(try r.accept(bad, from: a))
  }

  func testUnfinishedTransfersArePrunedPerSender() throws {
    var r = PaintReassembler()
    for _ in 0 ..< PaintReassembler.maxOpenTransfers + 3 {
      XCTAssertNil(try r.accept(PaintEnvelope.split(Data(count: 20), transfer: UUID(), maxChunk: 10)[0], from: a))
    }
    XCTAssertEqual(r.openTransfers, PaintReassembler.maxOpenTransfers)
  }

  // MARK: Strokes on the wire

  func testAStrokeArrivesExactlyAsPainted() throws {
    let original = record(1234, points: 50)
    let back = try XCTUnwrap(PaintTogetherStrokes.decode(PaintTogetherStrokes.encode(original)))
    XCTAssertEqual(back.controlPoints, original.controlPoints)
    XCTAssertEqual(back.seed, original.seed)
    XCTAssertFalse(back.seedWasBackfilled)
    XCTAssertEqual(back.flags, original.flags)
    XCTAssertEqual(back.color, original.color)
    XCTAssertEqual(back.brushSize, original.brushSize)
    XCTAssertEqual(back.brushScale, original.brushScale)
    XCTAssertEqual(back.group, original.group)
    XCTAssertEqual(back.brushIndex, 0)
  }

  func testSharedStrokesBecomeADocumentWithTheirBrushes() throws {
    let catalog = try BrushCatalog.bundled()
    let light = try XCTUnwrap(catalog.pickerBrushes.first)
    let other = try XCTUnwrap(catalog.pickerBrushes.dropFirst().first)
    let doc = PaintTogetherStrokes.document([(record(1), light.guid), (record(2), other.guid), (record(3), light.guid)])
    XCTAssertEqual(doc.sketch.strokes.map(\.brushIndex), [0, 1, 0])
    XCTAssertEqual(doc.sketch.strokes.map { doc.brushGuid(for: $0) }, [light.guid, other.guid, light.guid])
    let loaded = try SketchLoader.load(document: doc, catalog: catalog)
    XCTAssertEqual(loaded.keys.count, 3)
    XCTAssertGreaterThan(loaded.strokes.count, 0)
  }

  // MARK: The document

  func testStrokesFromOthersAreSavedButNeverOnYourUndoStack() {
    let doc = PaintDocument()
    var visible: [UInt64: Bool] = [:]
    doc.onVisibilityChange = { keys, v in keys.forEach { visible[$0] = v } }
    doc.committed(StrokeCommit(key: 1, record: record(1), brushGuid: UUID()))
    let theirs = doc.insertShared(record(2), brushGuid: UUID(), key: PaintTogether.remoteKeyBase)
    XCTAssertEqual(doc.strokeCount, 2)
    doc.undo()
    XCTAssertEqual(doc.strokeCount, 1, "undo takes back your stroke")
    XCTAssertEqual(doc.sketch[theirs]?.isActive, true, "never someone else's")
    XCTAssertFalse(doc.canUndo)
    doc.setSharedActive([theirs], false)
    XCTAssertEqual(visible[PaintTogether.remoteKeyBase], false)
    XCTAssertEqual(doc.strokeCount, 0)
    XCTAssertTrue(doc.canRedo, "a shared change leaves your redo alone")
  }

  func testTheDocumentReportsCommitsVisibilityAndReplacement() {
    let doc = PaintDocument()
    var events: [String] = []
    doc.onStrokeCommitted = { _, _ in events.append("commit") }
    doc.onStrokesActivated = { ids, active in events.append("\(ids.count) \(active)") }
    doc.onReplaced = { events.append("replaced") }
    doc.committed(StrokeCommit(key: 1, record: record(1), brushGuid: UUID()))
    doc.undo()
    doc.redo()
    doc.reset()
    XCTAssertEqual(events, ["commit", "1 false", "1 true", "replaced"])
  }

  // MARK: The shared canvas

  func testANewcomerGetsTheCanvasAndPaintingFlowsBothWays() throws {
    let net = Net()
    let ids = net.join(a, initiator: true, local: [stroke(1), stroke(2), stroke(3, active: false)])
    net.join(b, initiator: false, local: [stroke(99)])
    net.run()
    XCTAssertTrue(net.peers[b]!.state.isEstablished)
    XCTAssertEqual(net.visible(b), Set(ids.prefix(2)), "B's own sketch was replaced by A's; the hidden stroke stays hidden")

    let fromB = net.paint(b, seed: 10)
    let fromA = net.paint(a, seed: 11)
    net.run()
    XCTAssertEqual(net.visible(a), Set(ids.prefix(2) + [fromA, fromB]))
    net.assertConverged()

    // B erases one of A's strokes; A brings back the stroke that was hidden when B joined (a redo).
    net.setActive(b, [ids[0]], false)
    net.setActive(a, [ids[2]], true)
    net.run()
    XCTAssertEqual(net.visible(b), Set([ids[1], ids[2], fromA, fromB]))
    net.assertConverged()
  }

  func testStrokesPaintedWhileJoiningAreKept() {
    let net = Net()
    let ids = net.join(a, initiator: true, local: [stroke(1)])
    net.join(b, initiator: false, local: [])
    let early = net.paint(b, seed: 5)   // before any message is delivered
    net.run()
    XCTAssertEqual(net.visible(a), Set([ids[0], early]))
    XCTAssertEqual(net.visible(b), Set([ids[0], early]))
    net.assertConverged()
  }

  func testConcurrentChangesToOneStrokeConvergeOnTheLatest() {
    let net = Net()
    let ids = net.join(a, initiator: true, local: [stroke(1)])
    net.join(b, initiator: false, local: [])
    net.join(c, initiator: false, local: [])
    net.run()
    // A hides and B shows the same stroke without seeing each other's change first; deliveries interleave at random.
    // Whichever stamp is later wins, on every device.
    net.setActive(a, ids, false)
    net.setActive(b, ids, true)
    net.run(shuffled: true)
    net.assertConverged()
  }

  func testAChangeThatOvertakesItsStrokeIsKeptUntilTheStrokeArrives() {
    var s = PaintTogetherState(me: b, initiator: true)
    _ = s.begin(local: [])
    let canvas = s.canvas
    let id = ShareStrokeID(origin: c, serial: 1)
    XCTAssertEqual(s.receive(.visibility(canvas: canvas, changes: [VisibilityChange(id: id, active: false, stamp: ShareStamp(time: 50, peer: a))]), from: a), [])
    let effects = s.receive(.strokes(canvas: canvas, strokes: [wire(id, time: 40)]), from: c)
    guard case .add(let added) = effects.first else { return XCTFail("\(effects)") }
    XCTAssertEqual(added.first?.active, false)
  }

  func testANewCanvasClearsEveryoneAndLateStrokesFromTheOldOneAreDropped() {
    let net = Net()
    let ids = net.join(a, initiator: true, local: [stroke(1)])
    net.join(b, initiator: false, local: [])
    net.run()
    let oldCanvas = net.peers[b]!.state.canvas
    net.newCanvas(a)
    net.run()
    XCTAssertEqual(net.visible(b), [])
    let late = WireStroke(id: ShareStrokeID(origin: c, serial: 1), brush: nil, record: Data(), active: true,
                          stamp: ShareStamp(time: 2, peer: c))
    XCTAssertEqual(net.peers[b]!.state.receive(.strokes(canvas: oldCanvas, strokes: [late]), from: c), [])
    XCTAssertFalse(net.visible(b).contains(ids[0]))
    net.assertConverged()
  }

  func testOpeningASketchSendsItToEveryone() {
    let net = Net()
    net.join(a, initiator: true, local: [stroke(1)])
    net.join(b, initiator: false, local: [])
    net.run()
    let opened = net.open(b, [stroke(7), stroke(8)])
    net.run()
    XCTAssertEqual(net.visible(a), Set(opened))
    net.assertConverged()
  }

  func testAStrokeFromACanvasWeMissedMakesUsAskForIt() {
    var s = PaintTogetherState(me: b, initiator: true)
    _ = s.begin(local: [])
    let newer = ShareStamp(time: 100, peer: a)
    let effects = s.receive(.strokes(canvas: newer, strokes: [wire(ShareStrokeID(origin: a, serial: 3))]), from: a)
    XCTAssertEqual(effects, [.send(.requestSnapshot, to: .only(a))])
    XCTAssertFalse(s.isEstablished)
  }

  func testWithNobodyToAskTheNewcomerKeepsItsOwnCanvas() {
    var s = PaintTogetherState(me: b, initiator: false)
    let (ids, _) = s.begin(local: [stroke(1)])
    let effects = s.syncTimedOut()
    XCTAssertTrue(s.isEstablished)
    XCTAssertEqual(effects, [.send(.hello(established: true, reply: false), to: .all)])
    XCTAssertEqual(s.snapshotStrokes.map(\.id), ids)
  }

  func testASilentPeerIsReplacedByTheNextOneThatHasTheCanvas() {
    var s = PaintTogetherState(me: c, initiator: false)
    _ = s.begin(local: [])
    XCTAssertEqual(s.receive(.hello(established: true, reply: true), from: a), [.send(.requestSnapshot, to: .only(a))])
    XCTAssertEqual(s.receive(.hello(established: true, reply: true), from: b), [])
    XCTAssertEqual(s.syncTimedOut(), [.send(.requestSnapshot, to: .only(b))])
    XCTAssertEqual(s.peerLeft(b), [])
    XCTAssertFalse(s.isEstablished)
  }

  private func stroke(_ seed: Int32, active: Bool = true) -> PaintTogetherState.LocalStroke {
    .init(record: PaintTogetherStrokes.encode(record(seed)), brush: UUID(), active: active)
  }
}

/// FaceTime in memory: every message goes through the real encoder, envelopes and reassembler, and each peer's
/// effects are applied to a stand-in document (stroke ID -> shown).
@MainActor
private final class Net {
  struct Peer {
    var state: PaintTogetherState
    var reassembler = PaintReassembler()
    var doc: [ShareStrokeID: Bool] = [:]
  }

  var peers: [UUID: Peer] = [:]
  private var queue: [(from: UUID, to: UUID, data: Data)] = []

  @discardableResult
  func join(_ id: UUID, initiator: Bool, local: [PaintTogetherState.LocalStroke]) -> [ShareStrokeID] {
    var p = Peer(state: PaintTogetherState(me: id, initiator: initiator))
    let (ids, effects) = p.state.begin(local: local)
    for (sid, l) in zip(ids, local) { p.doc[sid] = l.active }
    peers[id] = p
    apply(effects, at: id)
    return ids
  }

  func paint(_ id: UUID, seed: Int32) -> ShareStrokeID {
    let r = StrokeRecord(brushIndex: 0, color: SIMD4(1, 1, 1, 1), brushSize: 0.1,
                         controlPoints: [ControlPoint(position: Vec3(Float(seed), 0, 0), orientation: .identity)])
    let (sid, effects) = peers[id]!.state.localStrokeCommitted(record: PaintTogetherStrokes.encode(r), brush: nil)
    peers[id]!.doc[sid] = true
    apply(effects, at: id)
    return sid
  }

  func setActive(_ id: UUID, _ ids: [ShareStrokeID], _ active: Bool) {
    for s in ids { peers[id]!.doc[s] = active }
    apply(peers[id]!.state.localVisibility(ids, active: active), at: id)
  }

  func newCanvas(_ id: UUID) {
    peers[id]!.doc = [:]
    apply(peers[id]!.state.localNewCanvas(), at: id)
  }

  func open(_ id: UUID, _ local: [PaintTogetherState.LocalStroke]) -> [ShareStrokeID] {
    let (ids, effects) = peers[id]!.state.localOpened(local)
    peers[id]!.doc = Dictionary(uniqueKeysWithValues: zip(ids, local.map(\.active)))
    apply(effects, at: id)
    return ids
  }

  /// Delivers until quiet. Shuffled delivery keeps each sender's own messages in order, as GroupSessionMessenger's
  /// reliable mode is expected to.
  func run(shuffled: Bool = false) {
    var rng = SystemRandomNumberGenerator()
    var guardCount = 0
    while !queue.isEmpty {
      guardCount += 1
      precondition(guardCount < 10_000, "the protocol does not settle")
      var index = 0
      if shuffled {
        let senders = Array(Set(queue.map(\.from)))
        let pick = senders.randomElement(using: &rng)!
        index = queue.firstIndex { $0.from == pick }!
      }
      let m = queue.remove(at: index)
      guard var p = peers[m.to] else { continue }
      if let whole = try! p.reassembler.accept(m.data, from: m.from) {
        let effects = p.state.receive(try! PaintWire.decode(whole), from: m.from)
        peers[m.to] = p
        apply(effects, at: m.to)
      } else {
        peers[m.to] = p
      }
    }
  }

  func visible(_ id: UUID) -> Set<ShareStrokeID> {
    Set(peers[id]!.doc.filter(\.value).keys)
  }

  func assertConverged(file: StaticString = #filePath, line: UInt = #line) {
    let sets = peers.keys.map(visible)
    XCTAssertEqual(Set(sets).count, 1, "peers disagree: \(sets)", file: file, line: line)
    for (id, p) in peers {
      let truth = Set(p.state.snapshotStrokes.filter(\.active).map(\.id))
      XCTAssertEqual(visible(id), truth, "the document drifted from the shared state", file: file, line: line)
    }
  }

  private func apply(_ effects: [PaintTogetherState.Effect], at id: UUID) {
    for e in effects {
      switch e {
      case .send(let message, let to):
        let targets: [UUID] = switch to {
        case .all: peers.keys.filter { $0 != id }
        case .only(let p): [p]
        }
        for t in targets {
          for env in try! PaintWire.envelopes(for: message, maxChunk: 700) { queue.append((id, t, env)) }
        }
      case .replaceCanvas(let list):
        peers[id]!.doc = Dictionary(list.map { ($0.id, $0.active) }, uniquingKeysWith: { _, b in b })
      case .add(let list):
        for w in list { peers[id]!.doc[w.id] = w.active }
      case .setActive(let ids, let active):
        for s in ids { peers[id]!.doc[s] = active }
      }
    }
  }
}
