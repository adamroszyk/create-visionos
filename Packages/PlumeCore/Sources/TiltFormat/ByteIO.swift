// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// Bounds-checked little-endian readers/writers for the data.sketch codec.

import Foundation

public enum TiltError: Error, Equatable, Sendable {
  case notATiltFile(String)
  case unsupportedHeaderVersion(UInt16)
  case missingEntry(String)
  case badSketchSentinel(UInt32)
  case unsupportedSketchVersion(Int32)
  case truncated(at: Int)
  case corrupt(String)
  case invalidMetadata(String)
}

/// Sequential little-endian reader over a byte buffer. Never reads out of bounds.
public struct ByteReader {
  public let data: Data
  public private(set) var offset: Int

  public init(_ data: Data) {
    self.data = data.startIndex == 0 ? data : Data(data)
    self.offset = 0
  }

  public var remaining: Int { data.count - offset }
  public var isAtEnd: Bool { offset >= data.count }

  @inline(__always) mutating func need(_ n: Int) throws {
    guard n >= 0, offset <= data.count - n else { throw TiltError.truncated(at: offset) }
  }

  public mutating func u32() throws -> UInt32 {
    try need(4)
    let v = data.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: offset, as: UInt32.self) }
    offset += 4
    return UInt32(littleEndian: v)
  }

  public mutating func i32() throws -> Int32 { Int32(bitPattern: try u32()) }
  public mutating func f32() throws -> Float { Float(bitPattern: try u32()) }

  public mutating func bytes(_ n: Int) throws -> Data {
    try need(n)
    defer { offset += n }
    return data.subdata(in: offset ..< offset + n)
  }

  public mutating func skip(_ n: Int) throws {
    try need(n)
    offset += n
  }

  /// Bulk-copies `count` trivially-copyable values (little-endian host only).
  public mutating func array<T>(of _: T.Type, count: Int) throws -> [T] {
    let size = MemoryLayout<T>.stride * count
    try need(size)
    let out = [T](unsafeUninitializedCapacity: count) { buf, initialized in
      data.withUnsafeBytes { src in
        UnsafeMutableRawBufferPointer(buf).copyMemory(
          from: UnsafeRawBufferPointer(rebasing: src[offset ..< offset + size]))
      }
      initialized = count
    }
    offset += size
    return out
  }
}

/// Little-endian appender.
public struct ByteWriter {
  public private(set) var data: Data

  public init(capacity: Int = 0) {
    data = Data()
    data.reserveCapacity(capacity)
  }

  public mutating func u32(_ v: UInt32) {
    var le = v.littleEndian
    withUnsafeBytes(of: &le) { data.append(contentsOf: $0) }
  }

  public mutating func i32(_ v: Int32) { u32(UInt32(bitPattern: v)) }
  public mutating func f32(_ v: Float) { u32(v.bitPattern) }
  public mutating func bytes(_ d: Data) { data.append(d) }

  public mutating func array<T>(_ values: [T]) {
    values.withUnsafeBytes { data.append(contentsOf: $0) }
  }
}
