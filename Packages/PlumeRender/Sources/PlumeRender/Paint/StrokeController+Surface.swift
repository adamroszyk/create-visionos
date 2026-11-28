// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// Surface paint (feature 3, `PaintSettings.surfacePaint`): a stroke that starts within reach of a real surface is drawn
// onto it. Every point is projected onto the surface (`SurfaceProjection`, which keeps the stroke on the surface it
// started on), lifted 2 mm along the normal, and the brush's forward axis is turned along the normal so ribbons lie
// flat on it (a ribbon's face follows the pointer's forward, BaseBrush.computeSurfaceFrameNew). A stroke that starts
// in the air stays free. Castle brushes keep their own grounding (SurfaceSnap). While idle, a ring lies on the
// surface the tip would land on.

import Foundation
import PlumeInput
import PlumeMath
import simd

extension StrokeController {
  /// Surface paint applies to this stroke's settings.
  func surfacePaintApplies(_ s: PaintSettings) -> Bool {
    s.surfacePaint && s.tool == .paint && !s.straightEdge && room != nil && castlePiece(s) == nil
  }

  /// The first tip pose of a stroke: on the surface in reach (which the stroke then keeps), else unchanged and free.
  func surfaceBegin(_ tip: TrTransform, settings s: PaintSettings) -> TrTransform {
    surfaceProjection.reset()
    surfaceNormalWorld = nil
    guard surfacePaintApplies(s), let room = room?(), !room.isEmpty,
          let hit = surfaceProjection.project(tip.translation, in: room) else { return tip }
    surfaceNormalWorld = hit.normal
    var t = tip
    t.translation = hit.point + hit.normal * SurfaceProjection.lift
    return t
  }

  /// A later tip pose of a stroke that started on a surface: projected while a surface holds it.
  func surfaceFeed(_ tip: TrTransform, settings s: PaintSettings) -> TrTransform {
    guard surfaceNormalWorld != nil, surfacePaintApplies(s), let room = room?() else { return tip }
    guard let hit = surfaceProjection.project(tip.translation, in: room) else {
      // The hand left the surface: the rest of the stroke is free, facing as it last did.
      return tip
    }
    surfaceNormalWorld = hit.normal
    var t = tip
    t.translation = hit.point + hit.normal * SurfaceProjection.lift
    return t
  }

  /// The brush pose for a stroke on a surface: forward along the surface normal (canvas space), up kept as close to
  /// the hand's as it can be. Unchanged for a free stroke.
  func surfacePointer(_ pointer: TrTransform, ctx: LiveFrameContext) -> TrTransform {
    guard let n = surfaceNormalWorld else { return pointer }
    return Self.flatPointer(pointer, normalWorld: n, tbRoomFromWorld: ctx.tbRoomFromWorld)
  }

  static func flatPointer(_ pointer: TrTransform, normalWorld n: Vec3, tbRoomFromWorld m: simd_float4x4) -> TrTransform {
    let nc4 = m * SIMD4(n, 0)
    var forward = Vec3(nc4.x, nc4.y, nc4.z)
    guard simd_length(forward) > 1e-6 else { return pointer }
    forward = simd_normalize(forward)
    var up = pointer.rotation.act(Vec3(0, 1, 0))
    up -= forward * simd_dot(up, forward)
    if simd_length(up) < 1e-3 {
      up = pointer.rotation.act(Vec3(1, 0, 0))
      up -= forward * simd_dot(up, forward)
    }
    var out = pointer
    out.rotation = Quat.lookRotation(forward: forward, up: simd_normalize(up))
    return out
  }

  /// Idle: a ring lying on the surface the tip would land on, joined to the fingertip by a dashed line.
  func appendSurfaceRing(tip: TrTransform, settings s: PaintSettings, ctx: LiveFrameContext, color: SIMD4<Float>,
                         size: Float, out: inout LiveFrameOutput) {
    guard surfacePaintApplies(s), let room = room?(), !room.isEmpty,
          let hit = SurfaceProjection().nearest(to: tip.translation, in: room) else { return }
    let center = hit.point + hit.normal * SurfaceProjection.lift
    out.meshes.append(CursorMesh.ring(centerWorld: center, facing: hit.normal, size: size * 1.4,
                                      color: SIMD4(color.x, color.y, color.z, 0.8), canvasFromWorld: ctx.tbRoomFromWorld))
    if hit.distance > 0.004 {
      var g = GizmoMesh()
      g.dashed(tip.translation, center, radius: 0.0006, dash: 0.004, gap: 0.003, color: SIMD4(1, 1, 1, 0.8))
      if let mesh = g.liveMesh(canvasFromWorld: ctx.tbRoomFromWorld) { out.meshes.append(mesh) }
    }
  }
}
