// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// Geometry for strokes whose control points changed after they were drawn (a selection moved, rotated or scaled; a
// duplicate). The app regenerates them off the main actor, appends the result under new render keys and hides the
// old keys (room-and-sharing plan B1.2), exactly as a loaded stroke is generated (ADR 0009).
//
// Render key space (see SketchLoader.swift): regenerated strokes use `1 << 56 + n`, above the loaded-sketch range.

import Foundation
import BrushKit
import StrokeKit
import TiltFormat

extension SketchLoader {
  /// First render key of regenerated strokes (`1 << 56`).
  public static let regeneratedKeyBase: UInt64 = 1 << 56

  /// One stroke to regenerate: its record (canvas space), its brush and the render key its pieces get.
  public struct Regeneration: Sendable {
    public var record: StrokeRecord
    public var brush: UUID?
    public var key: UInt64
    public init(record: StrokeRecord, brush: UUID?, key: UInt64) {
      self.record = record
      self.brush = brush
      self.key = key
    }
  }

  /// Regenerates the strokes in parallel and packs their pieces, each keyed with its stroke's `key`. A stroke that is
  /// discarded or fails produces no pieces (its key then draws nothing). Call off the main actor.
  public static func regenerate(_ items: [Regeneration], catalog: BrushCatalog) -> [PackedStroke] {
    let n = items.count
    guard n > 0 else { return [] }
    let results = UnsafeMutableBufferPointer<[PackedStroke]>.allocate(capacity: n)
    results.initialize(repeating: [])
    defer { results.deallocate() }
    nonisolated(unsafe) let out = results
    let chunk = 16
    DispatchQueue.concurrentPerform(iterations: (n + chunk - 1) / chunk) { c in
      for i in (c * chunk) ..< min(n, c * chunk + chunk) {
        let item = items[i]
        let parts = (try? generateParts(item.record, guid: item.brush, catalog: catalog)) ?? []
        out[i] = parts.map { var s = $0; s.key = item.key; return s }
      }
    }
    return results.flatMap { $0 }
  }
}
