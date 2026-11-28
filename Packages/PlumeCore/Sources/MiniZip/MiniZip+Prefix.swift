// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.

import Foundation

extension ZipReader {
  /// The first `maxBytes` bytes of a stored (uncompressed) entry, without copying the rest of it. A large
  /// `data.sketch` can be tens of megabytes: a sketchbook listing only needs its header. Nil for a
  /// compressed entry or a damaged local header.
  public func storedPrefix(_ e: ZipEntry, maxBytes: Int) -> Data? {
    guard e.compressionMethod == 0 else { return nil }
    let lho = Int(e.localHeaderOffset)
    guard data.u32(at: lho) == 0x0403_4b50,
          let nameLen = data.u16(at: lho + 26), let extraLen = data.u16(at: lho + 28) else { return nil }
    let start = lho + 30 + Int(nameLen) + Int(extraLen)
    guard e.compressedSize <= UInt64(Int.max), start >= 0, start + Int(e.compressedSize) <= data.count else { return nil }
    let length = min(maxBytes, Int(e.compressedSize))
    return data.subdata(in: start ..< start + length)
  }
}
