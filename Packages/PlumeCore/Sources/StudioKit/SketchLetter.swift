// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// A spatial letter (plan C2): an ordinary `.tilt` with a short message, shared with the `.plumeletter` extension so
// Plume opens it as a letter (the type conforms to the Tilt type, so anything that opens a .tilt still opens it).
// There is no server: the file is the letter. Stored as `PlumeExtras.Letter` =
// {From, Message, CreatedAt (ISO 8601), Replay: "timestamps"}.

import Foundation
import TiltFormat

public struct SketchLetter: Equatable, Sendable {
  public static let key = "Letter"
  public static let fileExtension = "plumeletter"
  public static let maxMessageLength = 280
  public static let maxFromLength = 40

  /// How the receiver plays the sketch. Only "timestamps" exists: strokes in the order and rhythm they were painted.
  public enum Replay: String, Sendable { case timestamps }

  public var from: String?
  public var message: String
  public var createdAt: Date
  public var replay: Replay

  /// Trims both texts and cuts them to their limits; an empty "from" becomes nil.
  public init(from: String?, message: String, createdAt: Date = Date(), replay: Replay = .timestamps) {
    let f = from?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    self.from = f.isEmpty ? nil : String(f.prefix(Self.maxFromLength))
    self.message = String(message.trimmingCharacters(in: .whitespacesAndNewlines).prefix(Self.maxMessageLength))
    self.createdAt = Date(timeIntervalSince1970: createdAt.timeIntervalSince1970.rounded(.down))
    self.replay = replay
  }

  private static func iso() -> ISO8601DateFormatter {
    let f = ISO8601DateFormatter()
    f.formatOptions = [.withInternetDateTime]
    return f
  }

  public var json: JSONValue {
    var members: [(key: String, value: JSONValue)] = []
    if let from { members.append(("From", .string(from))) }
    members.append(("Message", .string(message)))
    members.append(("CreatedAt", .string(Self.iso().string(from: createdAt))))
    members.append(("Replay", .string(replay.rawValue)))
    return .object(members)
  }

  public init?(json: JSONValue) {
    guard case .object = json else { return nil }
    let created = json["CreatedAt"]?.stringValue.flatMap { Self.iso().date(from: $0) } ?? Date(timeIntervalSince1970: 0)
    let replay = json["Replay"]?.stringValue.flatMap(Replay.init(rawValue:)) ?? .timestamps
    self.init(from: json["From"]?.stringValue, message: json["Message"]?.stringValue ?? "", createdAt: created,
              replay: replay)
  }

  public static func read(fromMetadata raw: JSONValue) -> SketchLetter? {
    raw[PlumeExtras.key]?[key].flatMap(SketchLetter.init(json:))
  }

  public static func read(from url: URL) -> SketchLetter? {
    (try? TiltMetadataEditor.metadata(of: url)).flatMap(read(fromMetadata:))
  }

  public func write(into raw: inout JSONValue) {
    if case .object = raw {} else { raw = .object([]) }
    PlumeExtras.set(Self.key, json, in: &raw)
  }

  /// `.tilt` bytes made into this letter; the rest of the file is kept.
  public func stamped(_ tilt: Data) throws -> Data {
    try TiltMetadataEditor.rewritingMetadata(of: tilt) { write(into: &$0) }
  }

  /// A file name for the letter: "<name>.plumeletter", with characters a file name cannot hold replaced.
  public static func fileName(for sketchName: String) -> String {
    let bad = CharacterSet(charactersIn: "/\\:?%*|\"<>").union(.controlCharacters).union(.newlines)
    var stem = String(String.UnicodeScalarView(sketchName.unicodeScalars.map { bad.contains($0) ? "-" : $0 }))
    stem = stem.trimmingCharacters(in: .whitespaces)
    if stem.isEmpty || stem.hasPrefix(".") { stem = "Letter" }
    return String(stem.prefix(80)) + "." + fileExtension
  }
}
