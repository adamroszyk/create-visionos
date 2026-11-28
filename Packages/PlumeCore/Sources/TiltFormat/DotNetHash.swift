// Copyright 2026 100visionapps. Portions derived from Tilt Brush, Copyright 2020 Google LLC.
// Licensed under the Apache License, Version 2.0. See LICENSE and NOTICE.
//
// Seed backfill for old .tilt files saved without the Seed stroke extension
// (Assets/Scripts/Save/SketchWriter.cs:321-331):
//
//   unchecked {
//     int seed = i;
//     seed = (seed * 397) ^ stroke.m_BrushGuid.GetHashCode();
//     seed = (seed * 397) ^ stroke.m_Color.GetHashCode();
//     seed = (seed * 397) ^ stroke.m_BrushSize.GetHashCode();
//   }
//
// This needs the .NET Framework / Unity hash functions below. VERIFY (task FMT-SEED-01):
// compare against a C# run under Unity 2018.4's Mono (.NET 4.x profile). Only old files
// and brushes that use randomness are affected; a mismatch changes the random pattern of
// spray/particle brushes, not the stroke's shape.

import Foundation

public enum DotNetHash {
  /// .NET Framework (referencesource) `float.GetHashCode`: 0 for +/-0, else the raw bits.
  public static func float(_ f: Float) -> Int32 {
    f == 0 ? 0 : Int32(bitPattern: f.bitPattern)
  }

  /// Unity `Vector4.GetHashCode` (also used by `Color.GetHashCode`):
  /// x ^ (y << 2) ^ (z >> 2) ^ (w >> 1), with arithmetic shifts on Int32.
  public static func vector4(_ v: SIMD4<Float>) -> Int32 {
    float(v.x) ^ (float(v.y) << 2) ^ (float(v.z) >> 2) ^ (float(v.w) >> 1)
  }

  /// .NET Framework (referencesource) `Guid.GetHashCode`:
  /// _a ^ ((_b << 16) | (ushort)_c) ^ ((_f << 24) | _k)
  /// where the GUID string is aaaaaaaa-bbbb-cccc-ddee-ffgghhiijjkk.
  public static func guid(_ u: UUID) -> Int32 {
    let b = u.uuid  // big-endian byte order as written in the string form
    let a = Int32(bitPattern: UInt32(b.0) << 24 | UInt32(b.1) << 16 | UInt32(b.2) << 8 | UInt32(b.3))
    let bb = Int32(Int16(bitPattern: UInt16(b.4) << 8 | UInt16(b.5)))
    let cc = Int32(UInt16(b.6) << 8 | UInt16(b.7))
    let f = Int32(b.10)
    let k = Int32(b.15)
    return a ^ ((bb << 16) | cc) ^ ((f << 24) | k)
  }

  /// Tilt Brush's backfill formula. `brushGuid == nil` hashes like `Guid.Empty` (0).
  public static func backfillSeed(strokeIndex i: Int32, brushGuid: UUID?, color: SIMD4<Float>,
                                  brushSize: Float) -> Int32 {
    var seed = i
    seed = (seed &* 397) ^ (brushGuid.map(guid) ?? 0)
    seed = (seed &* 397) ^ vector4(color)
    seed = (seed &* 397) ^ float(brushSize)
    return seed
  }
}
