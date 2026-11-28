// Copyright 2026 100visionapps. Portions derived from Tilt Brush, Copyright 2020 Google LLC.
// Licensed under the Apache License, Version 2.0. See LICENSE and NOTICE.
//
// The preview line: the brush that is selected, drawn by the real brush class in preview mode as a
// short tapering trail behind the idle pointer, so the user sees what brush and size they hold
// before painting. Port of PointerScript.CreatePreviewLine, RebuildPreviewLine and the preview
// branch of UpdatePointer (PointerScript.cs:343-431, 536-582), with the prefab constants of
// Pointer_Main.prefab (`m_PreviewLineControlPointLife` 0.2, `m_PreviewLineIdealLength` 1).
//
// Two kinds of brush, as upstream:
//  - `alwaysRebuildPreviewBrush()` (every geometry, quad-strip, tube and hull brush): a FIFO of the
//    last 0.2 s of pointer poses is replayed into the freshly reset brush every frame, with a
//    pressure that grows toward the head and with the length of the trail, so the tail tapers to
//    nothing and a hand at rest leaves no line.
//  - the others (Spray, GeniusParticles: Smoke, Snow, Embers, Bubbles, Stars, Splatter, ...):
//    one pose per frame at pressure 1, and `decayBrush()` drops the knots older than 0.2 s.
//
// Runs on the render thread; the brush is not thread safe and never leaves it.

import Foundation
import PlumeMath
import simd
import StrokeKit
import BrushKit

final class PreviewLine {
  /// What a rebuild depends on: the brush, and everything baked into the preview brush when it is made.
  struct Key: Equatable {
    var brush: UUID
    var size: Float
    var color: SIMD4<Float>
    /// Brush scale (the pointer pose's scale): the preview brush's POINTER_TO_LOCAL.
    var scale: Float

    init(brush: UUID, size: Float, color: SIMD4<Float>, scale: Float) {
      self.brush = brush
      self.size = size
      self.color = color
      self.scale = scale
    }
  }

  struct Point {
    var time: Double
    var xf: TrTransform
  }

  /// `m_PreviewLineControlPointLife` (Pointer_Main.prefab): how long a pose stays in the trail.
  static let controlPointLife = Double(BaseBrush.previewDuration)
  /// `m_PreviewLineIdealLength` (room units, 1 = 10 cm): the trail length at which the brush is
  /// drawn at full width.
  static let idealLength: Float = 1
  /// `PointerScript.SetPreviewLineDelayTimer`: a preview line appears this long after the pointer
  /// becomes available again, so a flick or a tracking blip does not flash one.
  static let creationDelay = 0.25

  let key: Key
  let desc: BrushDescriptor
  let family: VertexFamily
  let brush: BaseBrush
  /// The pose FIFO of `RebuildPreviewLine` (`m_PreviewControlPoints`), canvas space.
  private(set) var points: [Point]
  /// Sketch time (seconds) of the pose being fed: what the brush's `sketchTime` closure returns.
  private var sketchSeconds: Double = 0
  private var lastTime: Double?

  /// A preview brush at `xf` (canvas space, `scale` = brush scale), or nil for a brush whose
  /// geometry family has no port yet. `carrying` keeps the trail across a rebuild for a changed
  /// size or colour; pass nothing when the brush itself changed (`CreatePreviewLine` clears it).
  init?(desc: BrushDescriptor, xf: TrTransform, color: SIMD4<Float>, size: Float,
        carrying points: [Point] = []) {
    guard size > 0, let family = desc.geometryConfig.vertexFamily else { return nil }
    // The seed only decides the random scatter of the spray and particle brushes. A seed derived
    // from the brush keeps that scatter still while the size or colour is being dragged.
    let seed = Self.seed(for: desc.guid)
    guard let brush = BrushFactory.make(desc, xf: xf, color: color, sizePS: size, seed: seed, mode: .preview) else {
      return nil
    }
    self.key = Key(brush: desc.guid, size: size, color: color, scale: xf.scale)
    self.desc = desc
    self.family = family
    self.brush = brush
    self.points = points
    brush.sketchTime = { [unowned self] in self.sketchSeconds }
  }

  private static func seed(for guid: UUID) -> Int32 {
    let b = guid.uuid
    return Int32(bitPattern: UInt32(b.0) << 24 | UInt32(b.1) << 16 | UInt32(b.2) << 8 | UInt32(b.3))
  }

  /// Feeds one frame: the pointer pose `xf` (canvas space) at frame time `time` (seconds), with
  /// `sketchSeconds` the sketch clock for knot timestamps.
  func update(xf: TrTransform, time: Double, sketchSeconds: Double) {
    self.sketchSeconds = sketchSeconds
    let dt = Float(min(max(time - (lastTime ?? time), 0), 0.1))
    lastTime = time

    if brush.alwaysRebuildPreviewBrush() {
      rebuild(head: xf, time: time)
    } else {
      // PointerScript.UpdatePointer, the DecayBrush branch.
      (brush as? SprayBrush)?.decayDeltaTime = dt
      (brush as? GeniusParticlesBrush)?.decayDeltaTime = dt
      brush.decayBrush()
      brush.updatePositionLS(xf, pressure: 1)
    }
    brush.applyChangesToVisuals()
  }

  /// `PointerScript.RebuildPreviewLine`.
  private func rebuild(head: TrTransform, time: Double) {
    points.append(Point(time: time, xf: head))

    // Trim old points from the start, keeping two: geometry needs at least two points.
    var drop = 0
    while drop < points.count - 2, time - points[drop].time >= Self.controlPointLife { drop += 1 }
    points.removeFirst(drop)

    // Length in room units: canvas length times the canvas-to-room scale, which is 1 / brushScale.
    var lengthCanvas: Float = 0
    for i in 1 ..< points.count {
      lengthCanvas += simd_length(points[i].xf.translation - points[i - 1].xf.translation)
    }
    let scale = head.scale > 0 ? head.scale : 1
    let lengthRoom = lengthCanvas / scale

    brush.resetBrushForPreview(points[0].xf)

    // Size is: original size * position along the trail * length of the trail over the ideal length.
    let lengthScale01 = min(1, lengthRoom / Self.idealLength)
    // Emphasis on the front: the last two segments are at full width.
    let fullWidthSegment = max(1, points.count - 1 - 2)
    for i in 1 ..< points.count {
      let segmentScale01 = min(1, Float(i - 1) / Float(fullWidthSegment))
      brush.updatePositionLS(points[i].xf, pressure: segmentScale01 * lengthScale01)
    }
  }

  /// The preview as it stands now, ready to draw with the brush's own material; nil while the
  /// brush has no geometry (a hand at rest, a trail too short to spawn a quad).
  func mesh() -> (mesh: LiveMesh, vertices: Int)? {
    guard let g = brush.currentGeometry, g.numVerts > 0, g.tris.count >= 3, g.verifySizes() else { return nil }
    let mesh = LiveMesh(family: family, blend: BlendPreset(desc.blendMode), brush: desc.guid,
                        vertices: VertexPacker.pack(g, as: family), indices: VertexPacker.indices(g))
    return (mesh, g.numVerts)
  }
}
