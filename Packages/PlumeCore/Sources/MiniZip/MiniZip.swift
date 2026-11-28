// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// MiniZip: just enough ZIP to read and write .tilt files, with no third-party dependency.
//
// Reading supports:
//   - arbitrary prefix data before the archive (a .tilt has a 16-byte header first),
//     detected the same way Python's zipfile does: compare where the central directory
//     *should* be with where the end-of-central-directory record actually is;
//   - methods 0 (stored) and 8 (deflate, via Apple's Compression framework, raw DEFLATE);
//   - entries written with data descriptors (general-purpose flag bit 3);
//   - ZIP64 end-of-central-directory records and ZIP64 extra fields.
// Writing produces stored (uncompressed) entries, which is what Tilt Brush writes
// (Assets/Scripts/Save/TiltFile.cs: CompressionMethod.None, Zip64 off).

import Foundation
#if canImport(Compression)
import Compression
#endif

public enum ZipError: Error, Equatable, Sendable {
  case notAZipFile
  case truncated(String)
  case unsupportedCompression(UInt16)
  case encryptedEntry(String)
  case corruptEntry(String)
  case crcMismatch(String)
  case decompressionFailed(String)
  case entryNotFound(String)
  case tooLarge
}

public struct ZipEntry: Sendable, Equatable {
  public var path: String
  public var compressionMethod: UInt16
  public var crc32: UInt32
  public var compressedSize: UInt64
  public var uncompressedSize: UInt64
  /// Offset of the local file header, already corrected for any prefix data.
  public var localHeaderOffset: UInt64
  public var flags: UInt16
  public var isDirectory: Bool { path.hasSuffix("/") }
}

// MARK: - Reader

public struct ZipReader: Sendable {
  public let data: Data
  public let entries: [ZipEntry]
  /// Number of bytes of non-zip data in front of the archive (16 for a .tilt).
  public let prefixLength: Int

  public init(data: Data) throws {
    // Normalize indices so slices behave like 0-based buffers.
    let data = data.startIndex == 0 ? data : Data(data)
    self.data = data
    let (entries, prefix) = try Self.parseCentralDirectory(data)
    self.entries = entries
    self.prefixLength = prefix
  }

  public init(url: URL) throws {
    try self.init(data: Data(contentsOf: url, options: .mappedIfSafe))
  }

  public func entry(named path: String) -> ZipEntry? {
    entries.first { $0.path == path }
  }

  public func contains(_ path: String) -> Bool { entry(named: path) != nil }

  public func extract(_ path: String, verifyCRC: Bool = true) throws -> Data {
    guard let e = entry(named: path) else { throw ZipError.entryNotFound(path) }
    return try extract(e, verifyCRC: verifyCRC)
  }

  public func extract(_ e: ZipEntry, verifyCRC: Bool = true) throws -> Data {
    let lho = Int(e.localHeaderOffset)
    guard data.u32(at: lho) == 0x0403_4b50 else { throw ZipError.corruptEntry(e.path) }
    guard let nameLen = data.u16(at: lho + 26), let extraLen = data.u16(at: lho + 28) else {
      throw ZipError.truncated(e.path)
    }
    let start = lho + 30 + Int(nameLen) + Int(extraLen)
    guard e.compressedSize <= UInt64(Int.max), start + Int(e.compressedSize) <= data.count else {
      throw ZipError.truncated(e.path)
    }
    let raw = data.subdata(in: start ..< start + Int(e.compressedSize))
    let out: Data
    switch e.compressionMethod {
    case 0:
      out = raw
    case 8:
      out = try Inflate.rawInflate(raw, expectedSize: Int(e.uncompressedSize), name: e.path)
    default:
      throw ZipError.unsupportedCompression(e.compressionMethod)
    }
    if verifyCRC, CRC32.checksum(out) != e.crc32 { throw ZipError.crcMismatch(e.path) }
    return out
  }

  // MARK: Parsing

  static func parseCentralDirectory(_ d: Data) throws -> ([ZipEntry], Int) {
    guard d.count >= 22 else { throw ZipError.notAZipFile }
    // Find the end-of-central-directory record by scanning backwards (comment <= 64 KiB).
    let minPos = max(0, d.count - 22 - 0xFFFF)
    var eocd = -1
    var p = d.count - 22
    while p >= minPos {
      if d.u32(at: p) == 0x0605_4b50 { eocd = p; break }
      p -= 1
    }
    guard eocd >= 0 else { throw ZipError.notAZipFile }

    var count = UInt64(d.u16(at: eocd + 10) ?? 0)
    var cdSize = UInt64(d.u32(at: eocd + 12) ?? 0)
    var cdOffset = UInt64(d.u32(at: eocd + 16) ?? 0)
    var expectedCDEnd = eocd  // where the central directory should end

    // ZIP64: a locator sits immediately before the EOCD record.
    let locator = eocd - 20
    if locator >= 0, d.u32(at: locator) == 0x0706_4b50, let z64Off = d.u64(at: locator + 8) {
      // The recorded offset may be off by the prefix length; search near it.
      var z64 = Int(clamping: z64Off)
      if d.u32(at: z64) != 0x0606_4b50 {
        // Scan backwards from the locator for the record signature.
        var q = locator - 56
        while q >= 0 && d.u32(at: q) != 0x0606_4b50 { q -= 1 }
        z64 = q
      }
      if z64 >= 0, d.u32(at: z64) == 0x0606_4b50 {
        count = d.u64(at: z64 + 32) ?? count
        cdSize = d.u64(at: z64 + 40) ?? cdSize
        cdOffset = d.u64(at: z64 + 48) ?? cdOffset
        expectedCDEnd = z64
      }
    }

    // Prefix detection: actual CD start minus recorded CD start.
    let actualCDStart = expectedCDEnd - Int(clamping: cdSize)
    guard actualCDStart >= 0 else { throw ZipError.truncated("central directory") }
    let prefix = actualCDStart - Int(clamping: cdOffset)
    guard prefix >= 0 else { throw ZipError.truncated("central directory offset") }

    var entries: [ZipEntry] = []
    entries.reserveCapacity(Int(clamping: count))
    var q = actualCDStart
    for _ in 0 ..< count {
      guard d.u32(at: q) == 0x0201_4b50,
            let flags = d.u16(at: q + 8),
            let method = d.u16(at: q + 10),
            let crc = d.u32(at: q + 16),
            let csize32 = d.u32(at: q + 20),
            let usize32 = d.u32(at: q + 24),
            let nameLen = d.u16(at: q + 28),
            let extraLen = d.u16(at: q + 30),
            let commentLen = d.u16(at: q + 32),
            let lho32 = d.u32(at: q + 42)
      else { throw ZipError.truncated("central directory entry") }
      let nameStart = q + 46
      guard nameStart + Int(nameLen) + Int(extraLen) <= d.count else { throw ZipError.truncated("entry name") }
      let nameData = d.subdata(in: nameStart ..< nameStart + Int(nameLen))
      // Bit 11 = UTF-8; otherwise CP437. Tilt files only use ASCII names.
      let name = String(data: nameData, encoding: (flags & 0x0800) != 0 ? .utf8 : .isoLatin1) ?? ""
      if (flags & 0x0001) != 0 { throw ZipError.encryptedEntry(name) }

      var csize = UInt64(csize32), usize = UInt64(usize32), lho = UInt64(lho32)
      // ZIP64 extra field (id 0x0001): fields present only for values saturated at 0xFFFFFFFF.
      var e = nameStart + Int(nameLen)
      let extraEnd = e + Int(extraLen)
      while e + 4 <= extraEnd {
        let id = d.u16(at: e) ?? 0
        let len = Int(d.u16(at: e + 2) ?? 0)
        if id == 0x0001 {
          var f = e + 4
          if usize32 == 0xFFFF_FFFF { usize = d.u64(at: f) ?? usize; f += 8 }
          if csize32 == 0xFFFF_FFFF { csize = d.u64(at: f) ?? csize; f += 8 }
          if lho32 == 0xFFFF_FFFF { lho = d.u64(at: f) ?? lho }
        }
        e += 4 + len
      }

      entries.append(ZipEntry(path: name, compressionMethod: method, crc32: crc,
                              compressedSize: csize, uncompressedSize: usize,
                              localHeaderOffset: lho + UInt64(prefix), flags: flags))
      q = extraEnd + Int(commentLen)
    }
    return (entries, prefix)
  }
}

// MARK: - Writer

/// Builds a ZIP archive in memory with stored entries. Optionally prepends a raw prefix
/// (the .tilt header). Offsets are written relative to the start of the *zip* part,
/// which is what Tilt Brush's writers produce and what every reader we care about accepts.
public struct ZipWriter {
  private var body = Data()
  private var central = Data()
  private var count: UInt16 = 0
  private let prefix: Data

  /// DOS date/time for all entries (Jan 1 2026, 00:00) so output is reproducible.
  public var dosTime: UInt16 = 0
  public var dosDate: UInt16 = UInt16(((2026 - 1980) << 9) | (1 << 5) | 1)

  public init(prefix: Data = Data()) { self.prefix = prefix }

  public mutating func add(path: String, data: Data) throws {
    guard data.count < Int(UInt32.max), body.count < Int(UInt32.max), count < UInt16.max else {
      throw ZipError.tooLarge
    }
    let name = Data(path.utf8)
    let crc = CRC32.checksum(data)
    let offset = UInt32(body.count)
    let size = UInt32(data.count)
    let utf8Flag: UInt16 = path.utf8.contains(where: { $0 >= 0x80 }) ? 0x0800 : 0

    var local = Data()
    local.appendLE(UInt32(0x0403_4b50))
    local.appendLE(UInt16(20))       // version needed
    local.appendLE(utf8Flag)         // flags
    local.appendLE(UInt16(0))        // method: stored
    local.appendLE(dosTime)
    local.appendLE(dosDate)
    local.appendLE(crc)
    local.appendLE(size)             // compressed
    local.appendLE(size)             // uncompressed
    local.appendLE(UInt16(name.count))
    local.appendLE(UInt16(0))        // extra length
    local.append(name)
    body.append(local)
    body.append(data)

    var cd = Data()
    cd.appendLE(UInt32(0x0201_4b50))
    cd.appendLE(UInt16(0x031E))      // version made by: Unix, 3.0
    cd.appendLE(UInt16(20))
    cd.appendLE(utf8Flag)
    cd.appendLE(UInt16(0))
    cd.appendLE(dosTime)
    cd.appendLE(dosDate)
    cd.appendLE(crc)
    cd.appendLE(size)
    cd.appendLE(size)
    cd.appendLE(UInt16(name.count))
    cd.appendLE(UInt16(0))           // extra
    cd.appendLE(UInt16(0))           // comment
    cd.appendLE(UInt16(0))           // disk number start
    cd.appendLE(UInt16(0))           // internal attrs
    cd.appendLE(UInt32(0o100644) << 16) // external attrs: regular file rw-r--r--
    cd.appendLE(offset)
    cd.append(name)
    central.append(cd)
    count += 1
  }

  public func finalize() -> Data {
    var out = prefix
    out.append(body)
    out.append(central)
    out.appendLE(UInt32(0x0605_4b50))
    out.appendLE(UInt16(0))          // disk
    out.appendLE(UInt16(0))          // disk with CD
    out.appendLE(count)
    out.appendLE(count)
    out.appendLE(UInt32(central.count))
    out.appendLE(UInt32(body.count)) // CD offset relative to zip start
    out.appendLE(UInt16(0))          // comment length
    return out
  }
}

// MARK: - CRC32 (IEEE 802.3, as used by ZIP)

public enum CRC32 {
  static let table: [UInt32] = (0 ..< 256).map { i -> UInt32 in
    var c = UInt32(i)
    for _ in 0 ..< 8 { c = (c & 1) != 0 ? 0xEDB8_8320 ^ (c >> 1) : c >> 1 }
    return c
  }

  public static func checksum(_ data: Data, seed: UInt32 = 0) -> UInt32 {
    var crc = ~seed
    data.withUnsafeBytes { (buf: UnsafeRawBufferPointer) in
      for b in buf { crc = table[Int((crc ^ UInt32(b)) & 0xFF)] ^ (crc >> 8) }
    }
    return ~crc
  }
}

// MARK: - Inflate

enum Inflate {
  static func rawInflate(_ input: Data, expectedSize: Int, name: String) throws -> Data {
    #if canImport(Compression)
    if expectedSize == 0 { return Data() }
    var output = Data(count: expectedSize)
    let written = output.withUnsafeMutableBytes { (dst: UnsafeMutableRawBufferPointer) -> Int in
      input.withUnsafeBytes { (src: UnsafeRawBufferPointer) -> Int in
        guard let d = dst.bindMemory(to: UInt8.self).baseAddress,
              let s = src.bindMemory(to: UInt8.self).baseAddress else { return 0 }
        // COMPRESSION_ZLIB is raw DEFLATE (RFC 1951), exactly what ZIP method 8 stores.
        return compression_decode_buffer(d, expectedSize, s, input.count, nil, COMPRESSION_ZLIB)
      }
    }
    guard written == expectedSize else { throw ZipError.decompressionFailed(name) }
    return output
    #else
    throw ZipError.unsupportedCompression(8)
    #endif
  }
}

// MARK: - Little-endian helpers

extension Data {
  @inlinable func u16(at i: Int) -> UInt16? {
    guard i >= 0, i + 2 <= count else { return nil }
    return UInt16(self[i]) | UInt16(self[i + 1]) << 8
  }

  @inlinable func u32(at i: Int) -> UInt32? {
    guard i >= 0, i + 4 <= count else { return nil }
    return UInt32(self[i]) | UInt32(self[i + 1]) << 8 | UInt32(self[i + 2]) << 16 | UInt32(self[i + 3]) << 24
  }

  @inlinable func u64(at i: Int) -> UInt64? {
    guard let lo = u32(at: i), let hi = u32(at: i + 4) else { return nil }
    return UInt64(lo) | UInt64(hi) << 32
  }

  @inlinable mutating func appendLE<T: FixedWidthInteger>(_ v: T) {
    var le = v.littleEndian
    Swift.withUnsafeBytes(of: &le) { append(contentsOf: $0) }
  }
}
