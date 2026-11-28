// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// Paint Together (SharePlay), the wire format. Pure: no GroupActivities, no renderer, so it is unit-tested on its own
// (PlumeTests/PaintTogetherTests.swift). The design is in docs/shareplay.md.
//
// A message is a `PaintMessage` inside a versioned `PaintWireFrame`, encoded as a binary property list, then cut into
// envelopes of at most `PaintWire.maxChunkBytes` (GroupSessionMessenger limits the size of one message), each with a
// small binary header so the receiver can put a long message (a whole sketch) back together whatever order the
// pieces arrive in.
//
// A stroke travels as the bytes Tilt Brush itself stores it as: a one-stroke `data.sketch` (TiltFormat
// `SketchBinary`, brush index 0) plus the brush GUID. Seed, flags, colour, size, scale, control points with pressure
// and time, and any extension all round-trip exactly, so every participant regenerates the same geometry
// (ADR 0009). That encoding is done by the app side (PaintTogether+Strokes.swift); here a stroke is opaque `Data`.

import Foundation

/// A Lamport timestamp: orders every change in the session the same way on every device. Compared by `time`, then
/// by the peer's UUID string, so two changes never tie.
nonisolated struct ShareStamp: Codable, Hashable, Comparable, Sendable, CustomStringConvertible {
  var time: UInt64
  var peer: UUID

  static func < (a: ShareStamp, b: ShareStamp) -> Bool {
    a.time != b.time ? a.time < b.time : a.peer.uuidString < b.peer.uuidString
  }

  /// Older than any real stamp (`time` 0 is never issued).
  static let zero = ShareStamp(time: 0, peer: UUID(uuid: (0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0)))

  var description: String { "\(time)@\(peer.uuidString.prefix(4))" }
}

/// A stroke's identity in the session: who first put it on the shared canvas, and their running number.
nonisolated struct ShareStrokeID: Codable, Hashable, Sendable, CustomStringConvertible {
  var origin: UUID
  var serial: UInt32

  var description: String { "\(origin.uuidString.prefix(4))#\(serial)" }
}

/// One stroke on the wire.
nonisolated struct WireStroke: Codable, Equatable, Sendable {
  var id: ShareStrokeID
  /// Brush descriptor GUID (nil for a stroke whose brush the sender did not know).
  var brush: UUID?
  /// The stroke as a one-record Tilt `data.sketch` (brush index 0).
  var record: Data
  /// Shown (true) or undone / erased (false), as of `stamp`.
  var active: Bool
  /// When `active` was last set.
  var stamp: ShareStamp
}

/// A stroke shown or hidden: an undo, a redo or an erase, by anyone, of anyone's stroke.
nonisolated struct VisibilityChange: Codable, Equatable, Sendable {
  var id: ShareStrokeID
  var active: Bool
  var stamp: ShareStamp
}

/// What participants tell each other. Every message about strokes names the canvas it belongs to (the stamp of the
/// "new canvas" or "opened a sketch" that began it), so a late stroke from a canvas that has since been cleared is
/// dropped instead of reappearing.
nonisolated enum PaintMessage: Codable, Equatable, Sendable {
  /// Sent once on joining (`reply` false), and back to a newcomer by everyone who already has the canvas
  /// (`established` true, `reply` true).
  case hello(established: Bool, reply: Bool)
  /// A newcomer asks one established participant for the whole canvas.
  case requestSnapshot
  /// The whole canvas: to a newcomer that asked, or to everyone when someone opens a sketch. Includes hidden strokes
  /// (their owner can still redo them).
  case snapshot(canvas: ShareStamp, strokes: [WireStroke])
  /// Strokes just painted.
  case strokes(canvas: ShareStamp, strokes: [WireStroke])
  /// Strokes shown or hidden.
  case visibility(canvas: ShareStamp, changes: [VisibilityChange])
  /// Someone started a new, empty canvas.
  case newCanvas(canvas: ShareStamp)
}

/// The versioned frame around a message. A participant ignores (and reports) a frame whose version it does not
/// speak, so a future format change cannot corrupt anyone's sketch.
nonisolated struct PaintWireFrame: Codable, Equatable, Sendable {
  static let currentVersion = 1
  var version: Int
  var message: PaintMessage

  init(_ message: PaintMessage, version: Int = PaintWireFrame.currentVersion) {
    self.version = version
    self.message = message
  }
}

nonisolated enum PaintWireError: Error, Equatable {
  case unsupportedVersion(Int)
  case badEnvelope
  case tooLarge
}

nonisolated enum PaintWire {
  /// Payload bytes per envelope. GroupSessionMessenger rejects large messages (the documented guidance is to keep
  /// them small and to use GroupSessionJournal for files); 32 000 bytes stays well under any limit seen in practice.
  /// VERIFY(device): the real limit on visionOS 26.
  static let maxChunkBytes = 32_000
  /// The largest message accepted from a peer (a 64 MB sketch is far beyond anything painted by hand).
  static let maxMessageBytes = 64 << 20

  static func encode(_ message: PaintMessage) throws -> Data {
    let encoder = PropertyListEncoder()
    encoder.outputFormat = .binary
    return try encoder.encode(PaintWireFrame(message))
  }

  static func decode(_ data: Data) throws -> PaintMessage {
    struct VersionOnly: Decodable { var version: Int }
    let decoder = PropertyListDecoder()
    let version = try decoder.decode(VersionOnly.self, from: data).version
    guard version == PaintWireFrame.currentVersion else { throw PaintWireError.unsupportedVersion(version) }
    return try decoder.decode(PaintWireFrame.self, from: data).message
  }

  /// The envelopes that carry `message`, in order.
  static func envelopes(for message: PaintMessage, transfer: UUID = UUID(),
                        maxChunk: Int = PaintWire.maxChunkBytes) throws -> [Data] {
    PaintEnvelope.split(try encode(message), transfer: transfer, maxChunk: maxChunk)
  }
}

/// The binary header of one piece of a message:
///
///     "PLTG" | envelope version (1 byte) | transfer UUID (16) | index (u32 LE) | count (u32 LE) | payload
///
/// Every piece of one message shares the transfer UUID; `count` is the number of pieces.
nonisolated enum PaintEnvelope {
  static let magic: [UInt8] = Array("PLTG".utf8)
  static let version: UInt8 = 1
  static let headerBytes = 4 + 1 + 16 + 4 + 4

  struct Piece: Equatable {
    var transfer: UUID
    var index: Int
    var count: Int
    var payload: Data
  }

  static func split(_ data: Data, transfer: UUID, maxChunk: Int) -> [Data] {
    precondition(maxChunk > 0)
    let count = max(1, (data.count + maxChunk - 1) / maxChunk)
    var out: [Data] = []
    out.reserveCapacity(count)
    for i in 0 ..< count {
      let lo = data.startIndex + i * maxChunk
      let hi = min(data.endIndex, lo + maxChunk)
      out.append(make(Piece(transfer: transfer, index: i, count: count, payload: data[lo ..< hi])))
    }
    return out
  }

  static func make(_ p: Piece) -> Data {
    var d = Data(capacity: headerBytes + p.payload.count)
    d.append(contentsOf: magic)
    d.append(version)
    withUnsafeBytes(of: p.transfer.uuid) { d.append(contentsOf: $0) }
    for v in [UInt32(p.index), UInt32(p.count)] { withUnsafeBytes(of: v.littleEndian) { d.append(contentsOf: $0) } }
    d.append(p.payload)
    return d
  }

  static func parse(_ data: Data) throws -> Piece {
    let b = [UInt8](data.prefix(headerBytes))
    guard b.count == headerBytes, Array(b[0 ..< 4]) == magic, b[4] == version else { throw PaintWireError.badEnvelope }
    let t = Array(b[5 ..< 21])
    let uuid = UUID(uuid: (t[0], t[1], t[2], t[3], t[4], t[5], t[6], t[7], t[8], t[9], t[10], t[11], t[12], t[13], t[14], t[15]))
    func u32(_ at: Int) -> Int { Int(UInt32(b[at]) | UInt32(b[at + 1]) << 8 | UInt32(b[at + 2]) << 16 | UInt32(b[at + 3]) << 24) }
    let index = u32(21), count = u32(25)
    guard count >= 1, index < count else { throw PaintWireError.badEnvelope }
    return Piece(transfer: uuid, index: index, count: count, payload: Data(data.dropFirst(headerBytes)))
  }
}

/// Puts messages back together from their envelopes, per sender. Pieces may arrive in any order; a duplicate piece
/// is ignored. A sender has at most `maxOpenTransfers` messages in flight; beyond that the oldest unfinished one is
/// dropped.
nonisolated struct PaintReassembler {
  static let maxOpenTransfers = 8
  /// More pieces than any message within `PaintWire.maxMessageBytes` needs, even in small envelopes.
  static let maxPieces = 1 << 16

  private struct Key: Hashable { var peer: UUID; var transfer: UUID }
  private struct Partial {
    var count: Int
    var pieces: [Int: Data] = [:]
    var bytes = 0
    var opened: Int
  }
  private var open: [Key: Partial] = [:]
  private var opened = 0

  init() {}

  /// Number of unfinished messages (for tests).
  var openTransfers: Int { open.count }

  /// The whole message once `envelope` completes it, else nil.
  mutating func accept(_ envelope: Data, from peer: UUID) throws -> Data? {
    let piece = try PaintEnvelope.parse(envelope)
    if piece.count == 1 { return piece.payload }
    guard piece.count <= Self.maxPieces else { throw PaintWireError.tooLarge }
    let key = Key(peer: peer, transfer: piece.transfer)
    var partial = open[key] ?? {
      opened += 1
      return Partial(count: piece.count, opened: opened)
    }()
    guard partial.count == piece.count else { throw PaintWireError.badEnvelope }
    if partial.pieces[piece.index] == nil {
      partial.pieces[piece.index] = piece.payload
      partial.bytes += piece.payload.count
    }
    guard partial.bytes <= PaintWire.maxMessageBytes else {
      open[key] = nil
      throw PaintWireError.tooLarge
    }
    if partial.pieces.count == partial.count {
      open[key] = nil
      var whole = Data(capacity: partial.bytes)
      for i in 0 ..< partial.count { whole.append(partial.pieces[i]!) }
      return whole
    }
    open[key] = partial
    let mine = open.filter { $0.key.peer == peer }
    if mine.count > Self.maxOpenTransfers, let oldest = mine.min(by: { $0.value.opened < $1.value.opened }) {
      open[oldest.key] = nil
    }
    return nil
  }

  /// A participant left: drop what they had in flight.
  mutating func forget(peer: UUID) {
    open = open.filter { $0.key.peer != peer }
  }
}
