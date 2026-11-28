// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// A tiny order-preserving JSON model. Tilt Brush and Open Brush keep adding metadata keys
// we don't understand yet; to save those files without losing data we keep the original
// tree (with key order and number lexemes) and only overwrite the keys we own.

import Foundation

public enum JSONValue: Equatable, Sendable {
  case null
  case bool(Bool)
  /// Numbers keep their original lexeme so unknown values round-trip byte-for-byte.
  case number(String)
  case string(String)
  case array([JSONValue])
  /// Ordered members. Duplicate keys are kept (last one wins on lookup, like Newtonsoft).
  case object([(key: String, value: JSONValue)])

  public static func == (a: JSONValue, b: JSONValue) -> Bool {
    switch (a, b) {
    case (.null, .null): return true
    case let (.bool(x), .bool(y)): return x == y
    case let (.number(x), .number(y)): return x == y || Double(x) == Double(y)
    case let (.string(x), .string(y)): return x == y
    case let (.array(x), .array(y)): return x == y
    case let (.object(x), .object(y)):
      return x.count == y.count && zip(x, y).allSatisfy { $0.key == $1.key && $0.value == $1.value }
    default: return false
    }
  }

  // MARK: Construction helpers

  public static func float(_ f: Float) -> JSONValue { .number(formatFloat(f)) }
  public static func double(_ d: Double) -> JSONValue { .number(d.isFinite ? "\(d)" : "0") }
  public static func int<T: BinaryInteger>(_ i: T) -> JSONValue { .number(String(i)) }

  static func formatFloat(_ f: Float) -> String {
    guard f.isFinite else { return "0.0" }
    var s = "\(f)"
    if !s.contains(".") && !s.contains("e") { s += ".0" }
    return s
  }

  // MARK: Accessors

  public var doubleValue: Double? { if case .number(let s) = self { return Double(s) }; return nil }
  public var floatValue: Float? { doubleValue.map { Float($0) } }
  public var intValue: Int? {
    guard case .number(let s) = self else { return nil }
    if let i = Int(s) { return i }
    return Double(s).flatMap { $0.isFinite ? Int(exactly: $0.rounded(.towardZero)) : nil }
  }
  public var boolValue: Bool? { if case .bool(let b) = self { return b }; return nil }
  public var stringValue: String? { if case .string(let s) = self { return s }; return nil }
  public var arrayValue: [JSONValue]? { if case .array(let a) = self { return a }; return nil }
  public var objectValue: [(key: String, value: JSONValue)]? { if case .object(let o) = self { return o }; return nil }

  /// Case-insensitive member lookup (Newtonsoft's default matching).
  public subscript(key: String) -> JSONValue? {
    guard case .object(let members) = self else { return nil }
    if let exact = members.last(where: { $0.key == key }) { return exact.value }
    let lower = key.lowercased()
    return members.last(where: { $0.key.lowercased() == lower })?.value
  }

  /// Sets or replaces a member (case-insensitively), keeping its position.
  public mutating func set(_ key: String, _ value: JSONValue?) {
    guard case .object(var members) = self else { return }
    let lower = key.lowercased()
    let idx = members.indices.filter { members[$0].key.lowercased() == lower }
    if let v = value {
      if let first = idx.first {
        members[first] = (key, v)
        for i in idx.dropFirst().reversed() { members.remove(at: i) }
      } else {
        members.append((key, v))
      }
    } else {
      for i in idx.reversed() { members.remove(at: i) }
    }
    self = .object(members)
  }
}

// MARK: - Parser

public enum JSONParseError: Error, Equatable {
  case unexpected(Character?, at: Int)
  case invalidNumber(at: Int)
  case invalidString(at: Int)
}

public struct JSONParser {
  private let s: [UInt8]
  private var i = 0

  public static func parse(_ data: Data) throws -> JSONValue {
    var bytes = [UInt8](data)
    if bytes.starts(with: [0xEF, 0xBB, 0xBF]) { bytes.removeFirst(3) }  // UTF-8 BOM
    var p = JSONParser(s: bytes)
    p.ws()
    let v = try p.value()
    p.ws()
    guard p.i == p.s.count else { throw JSONParseError.unexpected(p.peekChar, at: p.i) }
    return v
  }

  private init(s: [UInt8]) { self.s = s }

  private var peekChar: Character? { i < s.count ? Character(UnicodeScalar(s[i])) : nil }

  private mutating func ws() {
    while i < s.count, s[i] == 0x20 || s[i] == 0x0A || s[i] == 0x0D || s[i] == 0x09 { i += 1 }
  }

  private mutating func expect(_ c: UInt8) throws {
    guard i < s.count, s[i] == c else { throw JSONParseError.unexpected(peekChar, at: i) }
    i += 1
  }

  private mutating func literal(_ word: String) -> Bool {
    let w = Array(word.utf8)
    guard i + w.count <= s.count, Array(s[i ..< i + w.count]) == w else { return false }
    i += w.count
    return true
  }

  private mutating func value() throws -> JSONValue {
    guard i < s.count else { throw JSONParseError.unexpected(nil, at: i) }
    switch s[i] {
    case UInt8(ascii: "{"): return try object()
    case UInt8(ascii: "["): return try array()
    case UInt8(ascii: "\""): return .string(try string())
    case UInt8(ascii: "t") where literal("true"): return .bool(true)
    case UInt8(ascii: "f") where literal("false"): return .bool(false)
    case UInt8(ascii: "n") where literal("null"): return .null
    // Newtonsoft can emit NaN/Infinity for floats; accept them leniently.
    case UInt8(ascii: "N") where literal("NaN"): return .number("NaN")
    case UInt8(ascii: "I") where literal("Infinity"): return .number("Infinity")
    default: return .number(try number())
    }
  }

  private mutating func object() throws -> JSONValue {
    try expect(UInt8(ascii: "{"))
    var members: [(key: String, value: JSONValue)] = []
    ws()
    if i < s.count, s[i] == UInt8(ascii: "}") { i += 1; return .object(members) }
    while true {
      ws()
      let k = try string()
      ws()
      try expect(UInt8(ascii: ":"))
      ws()
      members.append((k, try value()))
      ws()
      if i < s.count, s[i] == UInt8(ascii: ",") { i += 1; continue }
      try expect(UInt8(ascii: "}"))
      return .object(members)
    }
  }

  private mutating func array() throws -> JSONValue {
    try expect(UInt8(ascii: "["))
    var items: [JSONValue] = []
    ws()
    if i < s.count, s[i] == UInt8(ascii: "]") { i += 1; return .array(items) }
    while true {
      ws()
      items.append(try value())
      ws()
      if i < s.count, s[i] == UInt8(ascii: ",") { i += 1; continue }
      try expect(UInt8(ascii: "]"))
      return .array(items)
    }
  }

  private mutating func number() throws -> String {
    let start = i
    if i < s.count, s[i] == UInt8(ascii: "-") { i += 1 }
    if literal("Infinity") { return String(decoding: s[start ..< i], as: UTF8.self) }
    while i < s.count, (0x30 ... 0x39).contains(s[i]) || s[i] == UInt8(ascii: ".")
      || s[i] == UInt8(ascii: "e") || s[i] == UInt8(ascii: "E")
      || s[i] == UInt8(ascii: "+") || s[i] == UInt8(ascii: "-") { i += 1 }
    let lexeme = String(decoding: s[start ..< i], as: UTF8.self)
    guard !lexeme.isEmpty, Double(lexeme) != nil else { throw JSONParseError.invalidNumber(at: start) }
    return lexeme
  }

  private mutating func string() throws -> String {
    try expect(UInt8(ascii: "\""))
    var out = [UInt8]()
    while i < s.count {
      let c = s[i]
      i += 1
      if c == UInt8(ascii: "\"") { return String(decoding: out, as: UTF8.self) }
      if c != UInt8(ascii: "\\") { out.append(c); continue }
      guard i < s.count else { break }
      let e = s[i]
      i += 1
      switch e {
      case UInt8(ascii: "\""): out.append(0x22)
      case UInt8(ascii: "\\"): out.append(0x5C)
      case UInt8(ascii: "/"): out.append(0x2F)
      case UInt8(ascii: "b"): out.append(0x08)
      case UInt8(ascii: "f"): out.append(0x0C)
      case UInt8(ascii: "n"): out.append(0x0A)
      case UInt8(ascii: "r"): out.append(0x0D)
      case UInt8(ascii: "t"): out.append(0x09)
      case UInt8(ascii: "u"):
        var code = try hex4()
        if (0xD800 ..< 0xDC00).contains(code), i + 1 < s.count, s[i] == UInt8(ascii: "\\"), s[i + 1] == UInt8(ascii: "u") {
          i += 2
          let low = try hex4()
          code = 0x10000 + ((code - 0xD800) << 10) + (low - 0xDC00)
        }
        let scalar = UnicodeScalar(code) ?? "\u{FFFD}"
        out.append(contentsOf: Array(String(Character(scalar)).utf8))
      default: throw JSONParseError.invalidString(at: i)
      }
    }
    throw JSONParseError.invalidString(at: i)
  }

  private mutating func hex4() throws -> UInt32 {
    guard i + 4 <= s.count, let v = UInt32(String(decoding: s[i ..< i + 4], as: UTF8.self), radix: 16) else {
      throw JSONParseError.invalidString(at: i)
    }
    i += 4
    return v
  }
}

// MARK: - Writer

public enum JSONWriter {
  /// Pretty-prints like Tilt Brush's CustomJsonWriter: 2-space indent, arrays that only
  /// contain numbers on one line, trailing newline.
  public static func write(_ v: JSONValue) -> Data {
    var out = ""
    emit(v, indent: 0, into: &out)
    out += "\n"
    return Data(out.utf8)
  }

  private static func emit(_ v: JSONValue, indent: Int, into out: inout String) {
    let pad = String(repeating: "  ", count: indent)
    switch v {
    case .null: out += "null"
    case .bool(let b): out += b ? "true" : "false"
    case .number(let n):
      // Never write NaN/Infinity: they are not JSON (Tilt Brush would reject them anyway).
      out += Double(n)?.isFinite == true ? n : "0"
    case .string(let s): out += quote(s)
    case .array(let items):
      if items.isEmpty { out += "[]"; return }
      if items.allSatisfy(isScalar) {
        out += "[" + items.map { item -> String in var t = ""; emit(item, indent: 0, into: &t); return t }.joined(separator: ", ") + "]"
        return
      }
      if items.allSatisfy({ if case .array(let a) = $0 { return a.allSatisfy(isScalar) } else { return isScalar($0) } }) {
        // e.g. TrTransform [[x,y,z],[x,y,z,w],s]: keep on one line.
        out += "[" + items.map { item -> String in var t = ""; emit(item, indent: 0, into: &t); return t }.joined(separator: ", ") + "]"
        return
      }
      out += "[\n"
      for (k, item) in items.enumerated() {
        out += pad + "  "
        emit(item, indent: indent + 1, into: &out)
        out += k == items.count - 1 ? "\n" : ",\n"
      }
      out += pad + "]"
    case .object(let members):
      if members.isEmpty { out += "{}"; return }
      out += "{\n"
      for (k, m) in members.enumerated() {
        out += pad + "  " + quote(m.key) + ": "
        emit(m.value, indent: indent + 1, into: &out)
        out += k == members.count - 1 ? "\n" : ",\n"
      }
      out += pad + "}"
    }
  }

  private static func isScalar(_ v: JSONValue) -> Bool {
    switch v {
    case .array, .object: return false
    default: return true
    }
  }

  static func quote(_ s: String) -> String {
    var r = "\""
    for u in s.unicodeScalars {
      switch u {
      case "\"": r += "\\\""
      case "\\": r += "\\\\"
      case "\n": r += "\\n"
      case "\r": r += "\\r"
      case "\t": r += "\\t"
      default:
        if u.value < 0x20 { r += String(format: "\\u%04x", u.value) } else { r.unicodeScalars.append(u) }
      }
    }
    return r + "\""
  }
}
