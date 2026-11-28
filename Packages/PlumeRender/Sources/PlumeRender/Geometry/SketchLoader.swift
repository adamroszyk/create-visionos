// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// .tilt -> packed strokes. Regenerates every stroke exactly like Tilt Brush does on load
// (StrokeGenerator.regenerate, ADR 0009), in parallel, and packs it for the GPU.
// Runs off the render thread (renderer-spec 2.5 "load tasks").

import Foundation
import simd
import BrushKit
import StrokeKit
import TiltFormat

public enum SketchLoader {
  // MARK: Render key space
  //
  // `PackedStroke.key` identifies a stroke for visibility changes (undo, erase). One engine holds
  // strokes from three sources, so their keys live in disjoint ranges:
  //
  //   0                       unassigned: `RenderEngine` gives the stroke a key of its own
  //   1 ..< 1 << 40           strokes painted with `StrokeController` (a counter from 1 per controller)
  //   1 << 40 ..< 1 << 48     the engine's anonymous range for loaded strokes that arrive with key 0
  //   1 << 48 + i             record `i` of a sketch opened with `SketchLoader` (this file)
  //
  // The key of a loaded stroke is a pure function of its record index, so the editable document can
  // map its strokes to render keys before or after the geometry exists, and the same sketch opened
  // twice produces the same keys.

  /// First render key of the loaded-sketch range (`1 << 48`).
  public static let keyBase: UInt64 = 1 << 48

  /// The render key of record `index` of an opened sketch.
  public static func renderKey(forRecordAt index: Int) -> UInt64 { keyBase + UInt64(index) }

  public static func load(url: URL, catalog: BrushCatalog? = nil) throws -> LoadedSketch {
    let doc = try TiltDocument(contentsOf: url)
    return try load(document: doc, catalog: catalog)
  }

  public static func load(document doc: TiltDocument, catalog: BrushCatalog? = nil) throws -> LoadedSketch {
    let t0 = Date()
    let catalog = try catalog ?? BrushCatalog.bundled()
    let records = doc.sketch.strokes
    let n = records.count

    // Chunked parallel regeneration. Brush builders are non-Sendable classes confined to the
    // task that creates them; results land in distinct slots.
    let results = UnsafeMutableBufferPointer<Result<[PackedStroke], Error>?>.allocate(capacity: n)
    results.initialize(repeating: nil)
    defer { results.deallocate() }
    let chunk = 64
    let chunks = (n + chunk - 1) / chunk
    nonisolated(unsafe) let out = results
    DispatchQueue.concurrentPerform(iterations: chunks) { c in
      let lo = c * chunk
      let hi = min(n, lo + chunk)
      for i in lo ..< hi {
        let rec = records[i]
        do {
          out[i] = .success(try generateParts(rec, guid: doc.brushGuid(for: rec), catalog: catalog))
        } catch {
          out[i] = .failure(error)
        }
      }
    }

    var stats = LoadedSketch.LoadStats()
    stats.strokeRecords = n
    var strokes: [PackedStroke] = []
    strokes.reserveCapacity(n)
    var keys = [UInt64?](repeating: nil, count: n)
    var maxTimestampMs: UInt32 = 0
    var lo = SIMD3<Float>(repeating: .infinity)
    var hi = SIMD3<Float>(repeating: -.infinity)
    for i in 0 ..< n {
      for cp in records[i].controlPoints { maxTimestampMs = max(maxTimestampMs, cp.timestampMs) }
      switch results[i]! {
      case .success(let parts) where !parts.isEmpty:
        // Every piece of a record shares the record's render key (a composite brush such as Braid3 or
        // HolidayTree draws its child brushes' pieces with their own materials: see `generateParts`).
        keys[i] = renderKey(forRecordAt: i)
        stats.strokesGenerated += 1
        for var s in parts {
          s.key = renderKey(forRecordAt: i)
          strokes.append(s)
          stats.vertexCount += s.vertexCount
          stats.triangleCount += s.indices.count / 3
          lo = simd_min(lo, s.boundsMin)
          hi = simd_max(hi, s.boundsMax)
        }
      case .success:
        stats.strokesSkipped += 1
        stats.skippedReasons["discarded", default: 0] += 1
      case .failure(let e):
        stats.strokesSkipped += 1
        stats.skippedReasons[String(describing: e), default: 0] += 1
      }
    }
    if strokes.isEmpty { lo = .zero; hi = .zero }
    stats.seconds = Date().timeIntervalSince(t0)
    return LoadedSketch(strokes: strokes, boundsMin: lo, boundsMax: hi, stats: stats,
                        keys: keys, maxTimestampMs: maxTimestampMs)
  }

  /// The first piece of the stroke `generateParts` returns (the only one for every brush but a composite one).
  static func generate(_ rec: StrokeRecord, guid: UUID?, catalog: BrushCatalog) throws -> PackedStroke? {
    try generateParts(rec, guid: guid, catalog: catalog).first
  }

  /// Regenerates one stroke and packs each piece of its geometry. An ordinary brush gives one piece; a
  /// composite brush (Braid3, Snowflake, CandyCane, HolidayTree) gives one per child brush it draws with, in
  /// first-use order, because the pieces use different materials. Empty when the stroke is discarded or has
  /// nothing to draw.
  static func generateParts(_ rec: StrokeRecord, guid: UUID?, catalog: BrushCatalog) throws -> [PackedStroke] {
    guard let g = try StrokeGenerator.regenerate(rec, brushGuid: guid, catalog: catalog) else { return [] }
    return g.parts.compactMap { packed($0.brush, $0.geometry) }
  }

  private static func packed(_ brush: BrushDescriptor, _ pool: GeometryPool) -> PackedStroke? {
    guard let family = brush.geometryConfig.vertexFamily, pool.numVerts > 0, pool.tris.count >= 3,
          pool.verifySizes(), let b = pool.bounds else { return nil }
    return PackedStroke(
      family: family,
      blend: BlendPreset(brush.blendMode),
      brush: brush.guid,
      // Double-sided for now: the winding convention (ADR 0003 vs renderer-spec 1.3) is decided
      // by golden RND-22. Single-sided brushes switch on `!renderBackfaces` after that.
      cullBackfaces: false,
      vertices: VertexPacker.pack(pool, as: family),
      indices: VertexPacker.indices(pool),
      vertexCount: pool.numVerts,
      boundsMin: b.min,
      boundsMax: b.max)
  }
}
