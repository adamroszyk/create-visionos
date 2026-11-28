// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// The Select tool (room-and-sharing plan B1.4), fed by the render thread's `ToolProbe`s:
// - pinch and drag through strokes: they join the selection (hits along the path);
// - pinch on empty space: the selection is cleared;
// - with a selection, a pinch inside its box grabs it: it moves and turns with the hand, and when the other hand
//   pinches too, the two hands scale it (`SelectionGrab`); letting go commits one `TransformStrokesCommand`;
// - Duplicate, Delete and Select All act on it (palette Tools page, Studio Tools panel).
// The renderer draws the selection through `RenderCommand.setSelection`: its strokes at the live transform, tinted,
// with a box around them. Strokes on hidden or locked layers are never picked.

import Foundation
import Observation
import PlumeInput
import PlumeMath
import PlumeRender
import SketchModel
import simd

@Observable
final class SelectionController {
  /// The selected strokes.
  private(set) var ids: Set<StrokeID> = []

  @ObservationIgnored private weak var document: PaintDocument?
  /// Sends the selection to the renderer.
  @ObservationIgnored var post: ((SelectionSpec) -> Void)?

  private enum Gesture {
    case none
    /// Adding what the tip passes through; `last` is the previous probe centre.
    case picking(last: SIMD3<Float>)
    /// Holding the selection; `box` is its box when the grab began.
    case grabbing(SelectionGrab, box: (min: Vec3, max: Vec3)?)
  }
  @ObservationIgnored private var gesture = Gesture.none
  /// A committed move whose new geometry is still being generated: the renderer keeps drawing the old geometry with
  /// this transform (and the box before the move) until it arrives.
  @ObservationIgnored private var awaiting: (transform: TrTransform, box: (min: Vec3, max: Vec3)?)?
  @ObservationIgnored private var gestureCounter: UInt64 = 0

  init(document: PaintDocument) {
    self.document = document
  }

  var isEmpty: Bool { ids.isEmpty }
  var count: Int { ids.count }

  // MARK: Probes

  func handle(_ probe: ToolProbe) {
    guard let doc = document else { return }
    switch probe.phase {
    case .began:
      if case .grabbing = gesture { finishGesture() }   // a release that never arrived (grab, hand switch)
      if !ids.isEmpty, let box = doc.sketch.bounds(of: ids),
         Self.contains(box, probe.center, margin: max(probe.radius, 0.1)) {
        if awaiting == nil {
          gesture = .grabbing(SelectionGrab(hand: probe.pose), box: box)
          gestureCounter += 1
        } else {
          gesture = .none   // the last move's geometry is still on its way (a fraction of a second): ignore
        }
      } else {
        let hits = doc.selectableHits(along: probe.center, probe.center, radius: probe.radius)
        if hits.isEmpty {
          if !ids.isEmpty { clear() }
        } else {
          add(hits)
        }
        gesture = .picking(last: probe.center)
      }
    case .moved:
      switch gesture {
      case .picking(let last):
        let hits = doc.selectableHits(along: last, probe.center, radius: probe.radius)
        if !hits.isEmpty { add(hits) }
        gesture = .picking(last: probe.center)
      case .grabbing(var grab, let box):
        grab.update(hand: probe.pose, second: probe.secondary)
        gesture = .grabbing(grab, box: box)
        publish(transform: grab.transform, box: box)
      case .none:
        break
      }
    case .ended:
      finishGesture()
    }
  }

  /// Ends the current pinch: a grab commits its move.
  private func finishGesture() {
    defer { gesture = .none }
    guard case .grabbing(let grab, let box) = gesture, let doc = document else { return }
    let xf = grab.transform
    guard !xf.isApproximately(.identity, tolerance: 1e-5) else {
      publish()
      return
    }
    let moving = sortedIDs
    // The renderer keeps the transform until the regenerated geometry replaces the old (keysRemapped).
    awaiting = (xf, box)
    doc.transform(moving, by: xf, gestureID: gestureCounter)
    publish()
  }

  // MARK: Selection editing

  func selectAll() {
    guard let doc = document else { return }
    ids = Set(doc.sketch.editableActiveStrokes)
    publish()
  }

  func clear() {
    ids.removeAll()
    awaiting = nil
    gesture = .none
    publish()
  }

  /// Erases the selection (one undo step).
  func deleteSelection() {
    guard let doc = document, !ids.isEmpty else { return }
    doc.delete(sortedIDs)
    clear()
  }

  /// Copies the selection in place and selects the copies, so the next grab carries them away (Tilt Brush's
  /// Duplicate). The copies appear once their geometry is generated.
  func duplicateSelection() {
    guard let doc = document, !ids.isEmpty else { return }
    let copies = doc.duplicate(sortedIDs)
    guard !copies.isEmpty else { return }
    ids = Set(copies)
    publish()
  }

  private func add(_ new: [StrokeID]) {
    let before = ids.count
    ids.formUnion(new)
    if ids.count != before { publish() }
  }

  private var sortedIDs: [StrokeID] { ids.sorted() }

  // MARK: Document events

  /// Regenerated strokes draw under new keys: re-send the selection, and once a committed move has its geometry,
  /// stop moving the old drawing.
  func keysRemapped(_ remapped: [StrokeID]) {
    guard let doc = document else { return }
    if awaiting != nil, !ids.contains(where: { doc.editing.isRegenerating($0) }) { awaiting = nil }
    if !ids.isEmpty, remapped.contains(where: { ids.contains($0) }) { publish() }
  }

  /// The document changed (undo, erase, layers): strokes that are gone, undone or on a layer that cannot be edited
  /// leave the selection.
  func documentChanged() {
    guard let doc = document, !ids.isEmpty else { return }
    let blocked = doc.sketch.uneditableLayers
    let kept = ids.filter { id in
      guard let s = doc.sketch[id], s.isActive else { return false }
      return !blocked.contains(s.layer)
    }
    if kept.count != ids.count {
      ids = kept
      publish()
    } else if case .none = gesture, awaiting == nil {
      publish()   // an undone or redone move: the box follows the strokes
    }
  }

  // MARK: Renderer

  /// Sends the selection again (a new engine).
  func republish() { publish() }

  private func publish(transform: TrTransform? = nil, box: (min: Vec3, max: Vec3)? = nil) {
    guard let doc = document else { return }
    guard !ids.isEmpty else {
      post?(.none)
      return
    }
    let keys = sortedIDs.compactMap { doc.renderKey(for: $0) }
    let xf = transform ?? awaiting?.transform ?? .identity
    let b = box ?? awaiting?.box ?? doc.sketch.bounds(of: ids)
    post?(SelectionSpec(keys: keys, transform: xf, boundsMin: b?.min, boundsMax: b?.max, tint: 1))
  }

  static func contains(_ box: (min: Vec3, max: Vec3), _ p: Vec3, margin: Float) -> Bool {
    all(p .>= box.min - Vec3(repeating: margin)) && all(p .<= box.max + Vec3(repeating: margin))
  }
}
