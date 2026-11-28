// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.

import Foundation
import simd
import BrushKit
import StrokeKit

/// Fixed-function blend behaviour of a material (renderer-spec 2.4 `BlendPreset`). Chosen by the
/// brush's Unity shader (`ShaderCatalog`), which is what upstream's GPU state really follows; the
/// descriptor's `BrushBlendMode` is only the fallback when a brush has no material entry.
public enum BlendPreset: Int, Sendable, Hashable, CaseIterable {
  /// No blending, depth write.
  case opaque
  /// Alpha-test (`discard` below `_Cutoff`), no blending, depth write. Drawn after opaque, like
  /// Unity's AlphaTest queue.
  case cutout
  /// Pre-multiplied alpha: `One, OneMinusSrcAlpha`.
  case premultipliedAlpha
  /// Additive `One One`: the fragment multiplies rgb by alpha (Light/Bloom, Additive, ...).
  case additive
  /// Additive `SrcAlpha One`: Highlighter, SoftHighlighter, VelvetInk, Smoke, Snow.
  case additiveSrcAlpha
  /// Straight alpha `SrcAlpha, OneMinusSrcAlpha` (upstream `Blend SrcAlpha OneMinusSrcAlpha`).
  case alphaBlend
  /// `One, SrcAlpha` (BlocksGem, BlocksGlass: upstream `Blend One SrcAlpha`).
  case oneSrcAlpha
  /// `DstColor, Zero` (upstream Multiplicative.shader).
  case multiply

  /// Blend preset for a descriptor whose Unity shader is unknown (the fallback materials).
  init(_ mode: BrushBlendMode) {
    switch mode {
    case .opaque: self = .opaque
    case .alphaMask: self = .cutout
    case .alphaBlend: self = .premultipliedAlpha
    case .additive: self = .additive
    }
  }

  /// Draw order: opaque, cut-out, alpha-blended, additive (renderer-spec 4.4 buckets).
  var bucket: Int {
    switch self {
    case .opaque: return 0
    case .cutout: return 1
    case .premultipliedAlpha, .alphaBlend, .oneSrcAlpha, .multiply: return 2
    case .additive, .additiveSrcAlpha: return 3
    }
  }

  /// Opaque and cut-out geometry writes depth; blended and additive geometry only tests.
  var writesDepth: Bool { self == .opaque || self == .cutout }

  /// Additive pipelines also write the glow distance (composite / mixed immersion contract).
  public var isAdditive: Bool { self == .additive || self == .additiveSrcAlpha }

  /// Pipelines that write the glow distance (nearest wins): additive ones, and the see-through blends. In mixed
  /// immersion a see-through pixel otherwise has alpha but no depth of its own, so `fs_glow_depth` could only give
  /// it a blocky guess from the halo pyramid and the compositor dropped the rest: the ghost-with-staircase-edges
  /// smudge around the Castle preview and the cursor rings.
  public var writesGlowDistance: Bool { isAdditive || self == .premultipliedAlpha || self == .alphaBlend }
}

/// One regenerated stroke, packed for the GPU (canvas space, Unity left-handed decimetres).
public struct PackedStroke: @unchecked Sendable {
  /// Identifies the stroke for visibility changes (undo/redo/hide). 0 = assign on append.
  public var key: UInt64 = 0
  public var family: VertexFamily
  /// Blend preset of the brush descriptor. Only used to pick a fallback material when `brush` is
  /// nil or unknown to the material table.
  public var blend: BlendPreset
  /// Brush (descriptor GUID) whose material draws this stroke. Strokes of different brushes are
  /// never merged into one draw because their textures and parameters differ.
  public var brush: UUID?
  public var cullBackfaces: Bool
  /// Interleaved family structs (StrokeKit.VertexPacker).
  public var vertices: [UInt8]
  /// Triangle indices, local (0-based).
  public var indices: [UInt32]
  public var vertexCount: Int
  public var boundsMin: SIMD3<Float>
  public var boundsMax: SIMD3<Float>

  public init(key: UInt64 = 0, family: VertexFamily, blend: BlendPreset, brush: UUID? = nil,
              cullBackfaces: Bool, vertices: [UInt8], indices: [UInt32], vertexCount: Int,
              boundsMin: SIMD3<Float>, boundsMax: SIMD3<Float>) {
    self.key = key
    self.family = family
    self.blend = blend
    self.brush = brush
    self.cullBackfaces = cullBackfaces
    self.vertices = vertices
    self.indices = indices
    self.vertexCount = vertexCount
    self.boundsMin = boundsMin
    self.boundsMax = boundsMax
  }
}

/// Draw-state key. One GPU arena (vertex + index buffer, one draw) per key: strokes that share
/// a vertex family, a material slot (so the same textures and parameters) and a cull mode.
struct BrushGroupKey: Hashable {
  var family: VertexFamily
  var material: MaterialSlotID
  var cullBackfaces: Bool
}

/// A loaded sketch ready to hand to the engine.
public struct LoadedSketch: @unchecked Sendable {
  /// The strokes that produced geometry, in file order. Each has a render key from
  /// `SketchLoader.renderKey(forRecordAt:)`. Skipped strokes (unknown brush, unsupported geometry,
  /// nothing to draw) are absent, so this array is shorter than the file's stroke list when
  /// `stats.strokesSkipped > 0`: use `keys` to relate a record to its geometry.
  public var strokes: [PackedStroke]
  public var boundsMin: SIMD3<Float>
  public var boundsMax: SIMD3<Float>
  public var stats: LoadStats
  /// Render key of every record of the file, in file order: `keys[i]` belongs to the `i`-th stroke
  /// record, nil where that stroke was skipped. `keys.count == stats.strokeRecords`.
  public var keys: [UInt64?] = []
  /// The largest control-point timestamp in the file (milliseconds of sketch time; 0 with no
  /// control points), over every record including skipped ones.
  public var maxTimestampMs: UInt32 = 0

  /// The sketch time a stroke painted over this sketch must start at or after: one millisecond past
  /// every loaded timestamp, so new strokes sort after the loaded ones (0 for a sketch without
  /// strokes). Pass it to `StrokeController.setSketchClock(offsetMs:)`.
  public var nextTimestampMs: UInt32 {
    stats.strokeRecords == 0 ? 0 : (maxTimestampMs == .max ? maxTimestampMs : maxTimestampMs + 1)
  }

  public struct LoadStats: Sendable {
    public var strokeRecords = 0
    public var strokesGenerated = 0
    public var strokesSkipped = 0
    public var vertexCount = 0
    public var triangleCount = 0
    /// Skipped strokes by reason (e.g. "unsupportedGeometry(...)"), for logging.
    public var skippedReasons: [String: Int] = [:]
    public var seconds: Double = 0
  }

  public var center: SIMD3<Float> { (boundsMin + boundsMax) * 0.5 }
  public var extent: SIMD3<Float> { boundsMax - boundsMin }
}
