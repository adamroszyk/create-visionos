// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// Holding reference images (TLS-27; Tilt Brush grabs widgets through its widget framework, TLS-19). The stroke
// controller asks this once per frame, after the palette and the mirror widget had their say:
// - a new image (no pose yet) is placed 0.8 m in front of the head at eye height, facing the user;
// - a pinch that starts within 6 cm of an unpinned image (the mirror widget's grab radius) holds it instead of
//   painting: the image follows the pinching hand, position and rotation, like the mirror widget;
// - while it is held, a pinch with the other hand scales it by the change in distance between the two hands.
// When the hold ends the new pose is reported to the app (`onPosesChanged`), which saves it and posts the specs back;
// until then the pose is drawn from here (`referenceImageLiveState`), so the image never jumps back for a frame.
//
// Threads: `setImages` is called on the main actor; everything else runs on the render thread. The lock only guards
// the hand-off of the image list and the reported poses.

import Foundation
import simd
import PlumeInput
import PlumeMath

public final class ReferenceImageGrab: @unchecked Sendable {
  /// How close (m) a pinch must start to an image to hold it (the mirror widget's `mirrorGrabRadius`).
  public static let grabRadius: Float = 0.06
  /// Where a new image appears: metres in front of the head, and its height in metres.
  public static let placeDistance: Float = 0.8
  public static let placeHeight: Float = 0.4
  /// Two-hand scale limits (image height, metres in the room).
  public static let minHeight: Float = 0.05
  public static let maxHeight: Float = 6

  /// Render thread: images placed or moved, with their new canvas poses. The app saves them and posts new specs.
  public var onPosesChanged: (@Sendable ([UUID: TrTransform]) -> Void)?

  private let lock = NSLock()
  private var images: [ReferenceImageSpec] = []
  /// Poses reported to the app but maybe not yet echoed back in the renderer's specs. Cleared one query after the
  /// app hands over a new list (`setImages`): by then the engine has drained the specs posted with it.
  private var settled: [UUID: TrTransform] = [:]
  private var clearAfterNextQuery: Set<UUID> = []

  // Render thread.
  private struct Hold {
    var id: UUID
    var startTip: TrTransform
    var center: Vec3, right: Vec3, up: Vec3, height: Float, mirrored: Bool, aspect: Float
    /// Two-hand scale: ratio applied to the size and to the hand-to-centre offset.
    var ratio: Float = 1
    var scaleStart: (distance: Float, ratio: Float)?
    var pose: TrTransform
  }
  private var hold: Hold?
  private var hovered: UUID?
  private var otherPinch = HysteresisDetector(config: .pinch, lowerEngages: true)

  public init() {}

  /// Main actor: the current images (the same list posted to the engine with `RenderCommand.setReferenceImages`).
  public func setImages(_ specs: [ReferenceImageSpec]) {
    lock.lock()
    images = specs
    clearAfterNextQuery.formUnion(settled.keys)
    lock.unlock()
  }

  public var isHolding: Bool { hold != nil }

  private func snapshot() -> [ReferenceImageSpec] {
    lock.lock(); defer { lock.unlock() }
    return images.map { s in
      var s = s
      if let p = settled[s.id] { s.canvasTransform = p }
      return s
    }
  }

  private func settle(_ poses: [UUID: TrTransform]) {
    guard !poses.isEmpty else { return }
    lock.lock()
    for (id, p) in poses { settled[id] = p; clearAfterNextQuery.remove(id) }
    lock.unlock()
    onPosesChanged?(poses)
  }

  /// One frame. `phase`/`tip` are the painting hand's pinch and pointer pose (world), `other` the other hand.
  /// `canClaim`: no stroke, palette control or mirror drag owns this pinch. Returns true while an image is held
  /// (the caller then neither paints nor starts a tool).
  public func update(phase: GesturePhase, tip: TrTransform?, other: HandPose?, ctx: LiveFrameContext, canClaim: Bool) -> Bool {
    let images = snapshot()
    if images.isEmpty { hold = nil; hovered = nil; return false }

    // New images: in front of the user, facing them.
    if let head = ctx.headPose {
      var placed: [UUID: TrTransform] = [:]
      for s in images where s.canvasTransform == nil {
        placed[s.id] = Self.placement(head: head, aspect: s.aspect, canvasFromWorld: ctx.tbRoomFromWorld)
      }
      settle(placed)
    }

    let worldFromCanvas = ctx.worldFromTbRoom
    let otherPhase = otherPinch.update(value: other?.isTracked == true ? other?.pinchDistance : nil, time: ctx.time)

    if var h = hold {
      guard phase.isDown, let tip, images.contains(where: { $0.id == h.id && !$0.pinned }) else {
        let pose = h.pose
        hold = nil
        settle([h.id: pose])
        return false
      }
      // Two-hand scale.
      if otherPhase.isDown, let o = other.flatMap(Self.pinchPoint) {
        let d = max(simd_distance(o, tip.translation), 0.01)
        if h.scaleStart == nil { h.scaleStart = (d, h.ratio) }
        if let s = h.scaleStart {
          let lo = Self.minHeight / h.height, hi = Self.maxHeight / h.height
          h.ratio = min(max(s.ratio * d / s.distance, lo), hi)
        }
      } else {
        h.scaleStart = nil
      }
      let dq = (tip.rotation * h.startTip.rotation.inverse).normalized
      let center = tip.translation + dq.act(h.center - h.startTip.translation) * h.ratio
      h.pose = ReferenceImageGeometry.canvasTransform(centerWorld: center, rightWorld: dq.act(h.right), upWorld: dq.act(h.up),
                                                      heightWorld: h.height * h.ratio, mirrored: h.mirrored,
                                                      canvasFromWorld: ctx.tbRoomFromWorld)
      hold = h
      hovered = h.id
      return true
    }

    // Hover and grab start: the nearest unpinned image within reach of the fingertip.
    hovered = nil
    guard let tip else { return false }
    var best: (spec: ReferenceImageSpec, pose: TrTransform, distance: Float)?
    for s in images where !s.pinned {
      guard let t = s.canvasTransform else { continue }
      let corners = ReferenceImageGeometry.worldCorners(t, aspect: s.aspect, worldFromCanvas: worldFromCanvas)
      let d = ReferenceImageGeometry.distance(from: tip.translation, toQuad: corners)
      if d < Self.grabRadius, d < (best?.distance ?? .infinity) { best = (s, t, d) }
    }
    guard let best, canClaim || phase == .inactive || phase == .ended else { return false }
    hovered = best.spec.id
    guard phase == .began, canClaim else { return false }
    let f = ReferenceImageGeometry.worldFrame(best.pose, aspect: best.spec.aspect, worldFromCanvas: worldFromCanvas)
    hold = Hold(id: best.spec.id, startTip: tip, center: f.center, right: f.right, up: f.up, height: f.height,
                mirrored: f.mirrored, aspect: best.spec.aspect, pose: best.pose)
    return true
  }

  /// Drops any hold (the space closed, the hands were lost, the two-fist grab took over).
  public func cancel() {
    if let h = hold { settle([h.id: h.pose]) }
    hold = nil
    hovered = nil
  }

  /// Render thread, once per frame (the engine, through the stroke controller).
  public func liveState() -> ReferenceImageLiveState {
    var state = ReferenceImageLiveState()
    lock.lock()
    state.poses = settled
    for id in clearAfterNextQuery { settled[id] = nil }
    clearAfterNextQuery.removeAll()
    lock.unlock()
    if let h = hold { state.poses[h.id] = h.pose }
    if let hovered { state.highlighted.insert(hovered) }
    return state
  }

  // MARK: Helpers

  /// The midpoint of thumb tip and index tip (where a pinch holds).
  static func pinchPoint(_ hand: HandPose) -> Vec3? {
    guard let t = hand[.thumbTip], let i = hand[.indexTip] else { return nil }
    return (t + i) / 2
  }

  /// A new image's pose: `placeDistance` in front of the head (level), at eye height, upright, facing the user.
  public static func placement(head: simd_float4x4, aspect: Float, canvasFromWorld: simd_float4x4) -> TrTransform {
    let hp = Vec3(head.columns.3.x, head.columns.3.y, head.columns.3.z)
    var fwd = -Vec3(head.columns.2.x, head.columns.2.y, head.columns.2.z)
    fwd.y = 0
    fwd = simd_length(fwd) < 1e-3 ? Vec3(0, 0, -1) : simd_normalize(fwd)
    let right = simd_normalize(simd_cross(fwd, Vec3(0, 1, 0)))
    return ReferenceImageGeometry.canvasTransform(centerWorld: hp + fwd * placeDistance, rightWorld: right,
                                                  upWorld: Vec3(0, 1, 0), heightWorld: placeHeight, mirrored: false,
                                                  canvasFromWorld: canvasFromWorld)
  }
}

extension StrokeController: ReferenceImageLiveSource {
  public func referenceImageLiveState() -> ReferenceImageLiveState {
    referenceGrab?.liveState() ?? ReferenceImageLiveState()
  }
}
