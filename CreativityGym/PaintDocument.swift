// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// The painting document: the SketchModel sketch plus its undo stack, mirrored into the renderer.
// A sketch opened from a .tilt is loaded into the model (`load`), every stroke mapped to the render key
// the loader gave its geometry, so loaded strokes can be erased and undone like painted ones. A finished
// stroke arrives from the render thread (`committed`), is inserted into the sketch and recorded on the
// undo stack (the stroke is already on screen, so the command is not executed). Undo, redo and erase flip
// the stroke's active flag; the sketch's change events turn that into `setStrokesVisible` for the
// renderer (app-model-persistence-spec sections 2 and 3).

import BrushKit
import Foundation
import Observation
import PlumeRender
import SketchModel
import TiltFormat

@Observable
final class PaintDocument {
  private(set) var canUndo = false
  private(set) var canRedo = false
  /// Active strokes in the model: loaded (including any that produced no geometry) plus painted.
  private(set) var strokeCount = 0

  @ObservationIgnored private(set) var sketch = Sketch()
  @ObservationIgnored let undoStack = UndoStack()
  /// Brush catalog used to upgrade the brush of a loaded stroke (`Sketch(document:catalog:)`).
  @ObservationIgnored let catalog: BrushCatalog?
  @ObservationIgnored var renderKey: [StrokeID: UInt64] = [:]
  @ObservationIgnored var strokeForKey: [UInt64: StrokeID] = [:]
  /// Stroke bounds for the eraser and the dropper (built lazily; reset with the sketch).
  @ObservationIgnored var hitIndex = StrokeHitIndex()
  /// Renderer hook: (render keys, visible).
  @ObservationIgnored var onVisibilityChange: (([UInt64], Bool) -> Void)?
  /// Called after undo availability or the stroke count changed (the hand palette mirrors them).
  @ObservationIgnored var onChange: (() -> Void)?
  /// Paint Together (SharePlay/): a stroke painted here entered the model; strokes were shown or hidden (undo, redo,
  /// erase, or a change someone else made); the whole sketch was replaced (`load` or `reset`).
  @ObservationIgnored var onStrokeCommitted: ((StrokeID, StrokeCommit) -> Void)?
  @ObservationIgnored var onStrokesActivated: (([StrokeID], Bool) -> Void)?
  @ObservationIgnored var onReplaced: (() -> Void)?
  /// Selection, layers and geometry regeneration (PaintDocument+Editing.swift).
  @ObservationIgnored let editing = DocumentEditing()
  /// Bumped whenever the layers change (the Layers sheet and the palette's layer row follow it).
  var layersVersion = 0

  init(catalog: BrushCatalog? = nil) {
    self.catalog = catalog
    observe(sketch)
    undoStack.onChange = { [weak self] in self?.refresh() }
  }

  /// Mirrors visibility and removal of `sketch`'s strokes into the renderer hook and the key maps.
  private func observe(_ sketch: Sketch) {
    sketch.observe { [weak self] change in
      guard let self else { return }
      switch change {
      case .strokesActivated(let ids, let active):
        // Shown only where the layer is shown too (PaintDocument+Editing.swift).
        self.postVisibility(ids)
        self.onStrokesActivated?(ids, active)
      case .strokesModified(let ids):
        self.strokesModified(ids)
      case .layersChanged:
        self.layersChanged()
      case .strokesRemoved(let ids):
        // A command was disposed (redo discarded, history trimmed): the stroke is gone for good.
        for id in ids { if let key = self.renderKey.removeValue(forKey: id) { self.strokeForKey[key] = nil } }
      default:
        break
      }
    }
  }

  func map(_ id: StrokeID, to key: UInt64) {
    renderKey[id] = key
    strokeForKey[key] = id
  }

  // MARK: Loading and clearing

  /// Replaces the model with a loaded sketch (`SaveLoadScript.LoadAdvanced`): every record becomes a
  /// stroke, the undo and redo stacks start empty and the document is clean. `keys` are the render keys of
  /// the document's stroke records in file order, nil where a record has no geometry
  /// (`LoadedSketch.keys`); the strokes of such records stay in the model, so a later save keeps them.
  func load(document: TiltDocument, keys: [UInt64?]) {
    undoStack.reset(sketch)
    hitIndex.reset()
    editing.reset()
    renderKey.removeAll()
    strokeForKey.removeAll()
    let loaded = Sketch(document: document, catalog: catalog)
    // `Sketch(document:)` creates one stroke per record, in file order.
    assert(loaded.order.count == keys.count, "keys must line up with the document's stroke records")
    for (id, key) in zip(loaded.order, keys) {
      if let key { map(id, to: key) }
    }
    observe(loaded)
    sketch = loaded
    refresh()
    onReplaced?()
  }

  /// New canvas: forget every stroke, the history and everything else the sketch carried (metadata,
  /// layers, thumbnail), as a freshly created document.
  func reset() {
    undoStack.reset(sketch)
    hitIndex.reset()
    editing.reset()
    renderKey.removeAll()
    strokeForKey.removeAll()
    let fresh = Sketch()
    observe(fresh)
    sketch = fresh
    refresh()
    onReplaced?()
  }

  // MARK: Painting

  /// A stroke the user just finished painting.
  func committed(_ commit: StrokeCommit) {
    // New strokes go to the active layer. Painting on a hidden layer shows it: a stroke that vanished as it was
    // drawn would read as a bug.
    if !sketch.isLayerVisible(sketch.activeLayer) { setLayerVisible(sketch.activeLayer, true) }
    var record = commit.record
    record.layer = UInt32(max(sketch.activeLayer, 0))
    let id = sketch.insert(record, brushGuid: commit.brushGuid)
    map(id, to: commit.key)
    let command = BrushStrokeCommand(stroke: id)
    // A stroke split at the vertex limit undoes together with its first part (upstream groups those by
    // the file flag, which Plume does not write for them, so the commit carries the grouping).
    command.isGroupContinue = commit.record.flags.contains(.isGroupContinue) || commit.continuesPreviousStroke
    undoStack.perform(command, on: sketch, execute: false)
    refresh()
    onStrokeCommitted?(id, commit)
  }

  // MARK: Painting together

  /// A stroke someone else painted (SharePlay/PaintTogether.swift): in the model, so it is saved, and drawn under
  /// `key`, but on no undo stack, so your undo only ever takes back your own strokes.
  @discardableResult
  func insertShared(_ record: StrokeRecord, brushGuid: UUID?, key: UInt64, active: Bool = true) -> StrokeID {
    let id = sketch.insert(record, brushGuid: brushGuid)
    map(id, to: key)
    if !active { sketch.setActive([id], false) }
    refresh()
    return id
  }

  /// Shows or hides strokes because someone else undid, redid or erased them: not recorded on your undo stack.
  func setSharedActive(_ ids: [StrokeID], _ active: Bool) {
    sketch.setActive(ids, active)
    refresh()
  }

  // MARK: Editing

  /// Erases strokes as one undoable step (`DeleteStrokeCommand` under one parent, executed at once): the
  /// renderer hides them through `onVisibilityChange`, undo shows them again, redo hides them again.
  /// Strokes that are unknown or already erased are ignored. Returns the strokes that were erased; no
  /// command is recorded when there are none.
  @discardableResult
  func delete(_ ids: [StrokeID]) -> [StrokeID] {
    var seen = Set<StrokeID>()
    let live = ids.filter { sketch[$0]?.isActive == true && seen.insert($0).inserted }
    guard !live.isEmpty else { return [] }
    undoStack.perform(DeleteStrokesCommand(strokes: live), on: sketch)
    refresh()
    return live
  }

  /// Erases the strokes the renderer knows by these keys (what an eraser that hit-tests the rendered
  /// geometry gets back). Keys that belong to no stroke are ignored.
  @discardableResult
  func delete(renderKeys keys: [UInt64]) -> [StrokeID] {
    delete(keys.compactMap { strokeForKey[$0] })
  }

  /// The eraser: erases every stroke within `radius` of `center` (canvas space) as one undoable step. Strokes count
  /// with their width, never thinner than 5 mm at brush scale 1 so a hairline can still be caught.
  @discardableResult
  func erase(at center: SIMD3<Float>, radius: Float) -> [StrokeID] {
    let hits = hitIndex.hits(in: sketch, center: center, radius: radius, floor: 0.025,
                             excludingLayers: sketch.uneditableLayers)
    return delete(hits.map(\.id))
  }

  /// The dropper: the colour of the stroke nearest `center` within `radius` (canvas space), nil when none is.
  func color(at center: SIMD3<Float>, radius: Float) -> SIMD4<Float>? {
    guard let hit = hitIndex.hits(in: sketch, center: center, radius: radius, floor: 0.025,
                                  excludingLayers: sketch.uneditableLayers).first else { return nil }
    return sketch[hit.id]?.record.color
  }

  /// The model stroke a render key belongs to (loaded and painted strokes alike).
  func strokeID(forRenderKey key: UInt64) -> StrokeID? { strokeForKey[key] }

  /// The render key of a stroke, nil for a loaded record that produced no geometry.
  func renderKey(for id: StrokeID) -> UInt64? { renderKey[id] }

  func undo() { undoStack.undo(sketch) }
  func redo() { undoStack.redo(sketch) }

  func refresh() {
    canUndo = undoStack.canUndo
    canRedo = undoStack.canRedo
    strokeCount = sketch.activeStrokeCount
    onChange?()
    editing.changed?()
  }
}
