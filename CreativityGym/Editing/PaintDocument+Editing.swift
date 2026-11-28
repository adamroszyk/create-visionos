// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// Editing what is already painted (room-and-sharing plan B1, B2): moving, duplicating and layering strokes.
//
// - A stroke whose control points changed (`.strokesModified`: a move, an undo of one, a layer transform) gets new
//   geometry: it is regenerated off the main actor (`SketchLoader.regenerate`, as a loaded stroke is), appended under
//   a new render key, the old key is hidden and the maps point at the new one. The hit index forgets the stroke at
//   once. Only the newest regeneration of a stroke is used; a document replaced meanwhile drops it.
// - A stroke is drawn when it is active and its layer is shown (`Sketch.isStrokeShown`); every visibility change goes
//   through `postVisibility`.
// - Duplicates are new strokes, generated the same way.

import BrushKit
import Foundation
import PlumeMath
import PlumeRender
import SketchModel
import TiltFormat

/// The document's editing state and the hooks the app wires (AppModel+Editing.swift).
final class DocumentEditing {
  /// Posts geometry to the renderer (`RenderCommand.appendStrokes`).
  var appendGeometry: (([PackedStroke]) -> Void)?
  /// After any change to the document (undo availability, strokes, layers).
  var changed: (() -> Void)?
  /// The sketch was replaced (load, new canvas): selections must go.
  var replaced: (() -> Void)?
  /// These strokes now draw under new render keys (their regenerated geometry was posted).
  var keysRemapped: (([StrokeID]) -> Void)?

  fileprivate var pendingModified = Set<StrokeID>()
  fileprivate var flushScheduled = false
  fileprivate var request = 0
  /// The newest regeneration request of each stroke still being generated.
  fileprivate var latest: [StrokeID: Int] = [:]
  fileprivate var generation = 0
  fileprivate var nextKey: UInt64 = SketchLoader.regeneratedKeyBase

  /// The document is being replaced: pending regenerations are dropped.
  func reset() {
    generation += 1
    pendingModified.removeAll()
    latest.removeAll()
    replaced?()
  }

  /// True while a stroke's new geometry is being generated (or waits to be).
  func isRegenerating(_ id: StrokeID) -> Bool { latest[id] != nil || pendingModified.contains(id) }
}

extension PaintDocument {
  // MARK: Visibility

  /// Shows the strokes that are active on a shown layer and hides the others (renderer keys only).
  func postVisibility(_ ids: some Sequence<StrokeID>) {
    var show: [UInt64] = [], hide: [UInt64] = []
    for id in ids {
      guard let key = renderKey[id] else { continue }
      if sketch.isStrokeShown(id) { show.append(key) } else { hide.append(key) }
    }
    if !show.isEmpty { onVisibilityChange?(show, true) }
    if !hide.isEmpty { onVisibilityChange?(hide, false) }
  }

  /// After a sketch with hidden layers is shown: hides their strokes (`AppModel.finishOpen`).
  func applyLayerVisibility() {
    let hidden = Set(sketch.layers.indices.filter { !sketch.layers[$0].visible })
    guard !hidden.isEmpty else { return }
    postVisibility(sketch.order.filter { sketch[$0].map { hidden.contains($0.layer) } ?? false })
  }

  func layersChanged() {
    layersVersion += 1
    postVisibility(Array(renderKey.keys))
    onChange?()
    editing.changed?()
  }

  // MARK: Regeneration

  func strokesModified(_ ids: [StrokeID]) {
    hitIndex.invalidate(ids)
    editing.pendingModified.formUnion(ids)
    guard !editing.flushScheduled else { return }
    editing.flushScheduled = true
    // One regeneration for everything a command changed (a move updates its strokes one by one).
    Task { @MainActor [weak self] in self?.flushModified() }
  }

  private func flushModified() {
    editing.flushScheduled = false
    let pending = editing.pendingModified
    editing.pendingModified.removeAll()
    regenerate(sketch.order.filter { pending.contains($0) })
  }

  /// Generates new geometry for `ids` from their current records (off the main actor) and swaps it in.
  func regenerate(_ ids: [StrokeID]) {
    editing.request += 1
    let request = editing.request
    let generation = editing.generation
    var items: [SketchLoader.Regeneration] = []
    var keyFor: [StrokeID: UInt64] = [:]
    for id in ids {
      guard let st = sketch[id] else { continue }
      let key = editing.nextKey
      editing.nextKey += 1
      keyFor[id] = key
      editing.latest[id] = request
      items.append(SketchLoader.Regeneration(record: st.record, brush: st.brushGuid, key: key))
    }
    guard !items.isEmpty else { return }
    let catalog = self.catalog
    let work = items
    Task { @MainActor [weak self] in
      let parts = await Task.detached(priority: .userInitiated) {
        SketchLoader.regenerate(work, catalog: catalog ?? (try? BrushCatalog.bundled()) ?? BrushCatalog(brushes: []))
      }.value
      self?.finishRegeneration(parts, keyFor: keyFor, request: request, generation: generation)
    }
  }

  private func finishRegeneration(_ parts: [PackedStroke], keyFor: [StrokeID: UInt64], request: Int, generation: Int) {
    guard generation == editing.generation else { return }
    // Only strokes whose newest request this is (and that still exist) take the new geometry.
    var current: [StrokeID: UInt64] = [:]
    for (id, key) in keyFor where editing.latest[id] == request && sketch[id] != nil {
      current[id] = key
      editing.latest[id] = nil
    }
    guard !current.isEmpty else { return }
    let keys = Set(current.values)
    editing.appendGeometry?(parts.filter { keys.contains($0.key) })
    var old: [UInt64] = []
    for (id, key) in current {
      if let previous = renderKey[id] {
        strokeForKey[previous] = nil
        old.append(previous)
      }
      map(id, to: key)
    }
    if !old.isEmpty { onVisibilityChange?(old, false) }
    let ids = sketch.order.filter { current[$0] != nil }
    // New geometry is visible when appended: hide what is undone, erased or on a hidden layer.
    let hide = ids.filter { !sketch.isStrokeShown($0) }.compactMap { renderKey[$0] }
    if !hide.isEmpty { onVisibilityChange?(hide, false) }
    editing.keysRemapped?(ids)
  }

  // MARK: Selection editing

  /// Active strokes on editable layers that the segment `from`-`to` passes within `radius` of (canvas space).
  func selectableHits(along from: SIMD3<Float>, _ to: SIMD3<Float>, radius: Float) -> [StrokeID] {
    hitIndex.hits(in: sketch, along: from, to, radius: radius, floor: 0.025, excludingLayers: sketch.uneditableLayers)
  }

  /// Moves, turns and scales strokes as one undoable step (`TransformStrokesCommand`); their geometry follows.
  func transform(_ ids: [StrokeID], by xf: TrTransform, gestureID: UInt64 = 0) {
    let live = ids.filter { sketch[$0]?.isActive == true }
    guard !live.isEmpty, xf.isFinite, !xf.isApproximately(.identity, tolerance: 1e-6) else { return }
    undoStack.perform(TransformStrokesCommand(strokes: live, transform: xf, gestureID: gestureID), on: sketch)
    refresh()
  }

  /// Copies strokes (`DuplicateStrokesCommand`), moved by `offset`. Returns the copies; their geometry follows.
  @discardableResult
  func duplicate(_ ids: [StrokeID], offset: TrTransform = .identity) -> [StrokeID] {
    let live = ids.filter { sketch[$0]?.isActive == true }
    guard !live.isEmpty else { return [] }
    let command = DuplicateStrokesCommand(strokes: live, offset: offset)
    undoStack.perform(command, on: sketch)
    regenerate(command.copies)
    refresh()
    return command.copies
  }

  // MARK: Layers

  private func performLayer(_ command: SketchCommand) {
    undoStack.perform(command, on: sketch)
    refresh()
  }

  func addLayer(name: String? = nil) {
    performLayer(AddLayerCommand(name: name ?? String(localized: "Layer \(sketch.layers.count)")))
  }

  func renameLayer(_ index: Int, to name: String) {
    let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
    guard sketch.layers.indices.contains(index), !trimmed.isEmpty, trimmed != sketch.layers[index].name else { return }
    performLayer(RenameLayerCommand(index: index, name: trimmed))
  }

  /// Deletes a layer (never the main one): its strokes move to the main layer, or are erased with it.
  func deleteLayer(_ index: Int, eraseStrokes: Bool) {
    guard index > 0, sketch.layers.indices.contains(index) else { return }
    performLayer(DeleteLayerCommand(index: index, strokesTo: eraseStrokes ? nil : 0))
  }

  func mergeLayerDown(_ index: Int) {
    guard index > 0, sketch.layers.indices.contains(index) else { return }
    performLayer(DeleteLayerCommand(mergeDown: index))
  }

  func moveLayer(from: Int, to: Int) {
    guard from > 0, to > 0, from != to, sketch.layers.indices.contains(from), sketch.layers.indices.contains(to) else { return }
    performLayer(MoveLayerCommand(from: from, to: to))
  }

  func setLayerVisible(_ index: Int, _ visible: Bool) {
    guard sketch.layers.indices.contains(index), sketch.layers[index].visible != visible else { return }
    performLayer(SetLayerVisibleCommand(index: index, visible: visible))
  }

  func setLayerLocked(_ index: Int, _ locked: Bool) {
    guard sketch.layers.indices.contains(index), sketch.layers[index].locked != locked else { return }
    performLayer(SetLayerLockedCommand(index: index, locked: locked))
  }

  func moveStrokes(_ ids: [StrokeID], toLayer layer: Int) {
    guard sketch.layers.indices.contains(layer), !ids.isEmpty else { return }
    performLayer(MoveStrokesToLayerCommand(strokes: ids, layer: layer))
  }

  /// The layer new strokes go to (not an undo step).
  func setActiveLayer(_ index: Int) {
    guard sketch.layers.indices.contains(index) else { return }
    sketch.setActiveLayer(index)
    refresh()
  }
}
