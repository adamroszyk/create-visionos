// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// Layers (room-and-sharing plan B2): the Open Brush layer model (`SketchLayer`, the stroke `layer` extension and
// `metadata.Layers`, which already round-trip) plus the editing commands and two Plume extras Open Brush lacks: a
// layer lock and the active layer, both in the private `PlumeExtras` key, so Open Brush and Tilt Brush ignore them.
//
// Layer 0 is the main canvas: it cannot be deleted, merged down or moved. Saving compacts layers (empty ones other
// than 0 are dropped, `Sketch.makeDocument`); the extras are written with the compacted indices.
//
// Open Brush layer transforms are baked into the control points on load (ADR 0015): a stroke's points are moved into
// the main canvas's frame and every layer's transform becomes the main canvas's, so the renderer never needs a
// per-layer matrix.

import Foundation
import PlumeMath
import TiltFormat

// MARK: - Queries and persistence

extension Sketch {
  static let lockedLayersKey = "LockedLayers"
  static let activeLayerKey = "ActiveLayer"
  static let layerExtraKeys: Set<String> = [lockedLayersKey, activeLayerKey]

  /// True when strokes on `layer` are drawn (an unknown layer counts as visible).
  public func isLayerVisible(_ layer: Int) -> Bool { layers.indices.contains(layer) ? layers[layer].visible : true }

  /// True when strokes on `layer` can be hit by the eraser, the dropper and the select tool: visible and unlocked.
  public func isLayerEditable(_ layer: Int) -> Bool {
    guard layers.indices.contains(layer) else { return true }
    return layers[layer].visible && !layers[layer].locked
  }

  /// Layers whose strokes tools must not touch (hidden or locked).
  public var uneditableLayers: Set<Int> { Set(layers.indices.filter { !isLayerEditable($0) }) }

  /// A stroke is drawn when it is active and its layer is visible.
  public func isStrokeShown(_ id: StrokeID) -> Bool {
    guard let s = self[id], s.isActive else { return false }
    return isLayerVisible(s.layer)
  }

  /// Every stroke (active or not) on `layer`, in order.
  public func strokes(onLayer layer: Int) -> [StrokeID] {
    order.filter { self[$0]?.layer == layer }
  }

  /// The active strokes on `layer`.
  public func activeStrokes(onLayer layer: Int) -> [StrokeID] {
    order.filter { self[$0]?.layer == layer && self[$0]?.isActive == true }
  }

  /// The layer indices `makeDocument` keeps, in order (0 and every layer an active stroke uses).
  func keptLayerIndices() -> [Int] {
    var used = Set<Int>([0])
    for s in activeStrokes { used.insert(s.layer) }
    return layers.indices.filter { used.contains($0) }
  }

  /// `LockedLayers` (compacted indices, omitted when none) and `ActiveLayer` (omitted when 0).
  func layerExtras() -> [(key: String, value: JSONValue)] {
    let kept = keptLayerIndices()
    var newIndex: [Int: Int] = [:]
    for (n, old) in kept.enumerated() { newIndex[old] = n }
    var out: [(key: String, value: JSONValue)] = []
    let locked = kept.filter { layers[$0].locked }.compactMap { newIndex[$0] }
    if !locked.isEmpty { out.append((Self.lockedLayersKey, .array(locked.map { .int($0) }))) }
    let active = newIndex[activeLayer] ?? 0
    if active != 0 { out.append((Self.activeLayerKey, .int(active))) }
    return out
  }

  /// Reads `LockedLayers` and `ActiveLayer` of a loaded document (after its layers exist).
  func readLayerExtras(_ raw: JSONValue) {
    guard let extras = raw[Self.privateMetadataKey] else { return }
    for v in extras[Self.lockedLayersKey]?.arrayValue ?? [] {
      if let i = v.intValue, layers.indices.contains(i) { layers[i].locked = true }
    }
    if let a = extras[Self.activeLayerKey]?.intValue, layers.indices.contains(a) { activeLayer = a }
  }

  /// Bakes Open Brush layer transforms into the control points (ADR 0015): a point on layer i moves by
  /// `L0^-1 * Li`, and every layer then carries layer 0's transform. Layers that already match are untouched, so a
  /// sketch without layer transforms (nearly all of them) is not modified.
  func bakeLayerTransforms() {
    guard layers.count > 1 else { return }
    let main = layers[0].transform
    for i in 1 ..< layers.count where !layers[i].transform.isApproximately(main, tolerance: 1e-6) {
      let xf = main.inverse * layers[i].transform
      for id in strokes(onLayer: i) { update(id) { Self.transform(&$0, by: xf) } }
      layers[i].transform = main
    }
  }

  /// Moves a stroke's control points by `xf` (left-multiplied, as `Stroke.SetParentKeepWorldPosition`) and scales its
  /// brush by `xf.scale`.
  static func transform(_ st: inout Stroke, by xf: TrTransform) {
    for i in st.record.controlPoints.indices {
      var cp = st.record.controlPoints[i]
      let pose = xf * TrTransform.TR(cp.position, cp.orientation)
      cp.position = pose.translation
      cp.orientation = pose.rotation.normalized
      st.record.controlPoints[i] = cp
    }
    st.record.brushScale *= xf.scale
  }

  /// Sets the layer new strokes go to (not undoable: it changes no strokes; saved in `PlumeExtras.ActiveLayer`).
  public func setActiveLayer(_ index: Int) {
    guard layers.indices.contains(index), index != activeLayer else { return }
    activeLayer = index
    notifyLayersChanged()
  }
}

// MARK: - Commands

/// Adds a layer at the end and makes it active (Open Brush `AddLayerCommand`).
public final class AddLayerCommand: SketchCommand {
  let name: String
  private var previousActive = 0
  private var index: Int?

  public init(name: String, parent: SketchCommand? = nil) {
    self.name = name
    super.init(parent: parent)
  }

  public override var needsSave: Bool { true }
  public override var actionName: String { "Add Layer" }

  public override func onRedo(_ s: Sketch) {
    previousActive = s.activeLayer
    s.layers.append(SketchLayer(name: name))
    index = s.layers.count - 1
    s.activeLayer = s.layers.count - 1
    s.notifyLayersChanged()
  }

  public override func onUndo(_ s: Sketch) {
    // Strokes painted on the new layer were undone first (they are later on the stack).
    if let index, index == s.layers.count - 1, index > 0 { s.layers.removeLast() }
    s.activeLayer = min(previousActive, s.layers.count - 1)
    s.notifyLayersChanged()
  }
}

public final class RenameLayerCommand: SketchCommand {
  let index: Int
  let newName: String
  private var oldName: String?

  public init(index: Int, name: String, parent: SketchCommand? = nil) {
    self.index = index
    self.newName = name
    super.init(parent: parent)
  }

  public override var needsSave: Bool { true }
  public override var actionName: String { "Rename Layer" }

  public override func onRedo(_ s: Sketch) {
    guard s.layers.indices.contains(index) else { return }
    oldName = s.layers[index].name
    s.layers[index].name = newName
    s.notifyLayersChanged()
  }

  public override func onUndo(_ s: Sketch) {
    guard s.layers.indices.contains(index), let oldName else { return }
    s.layers[index].name = oldName
    s.notifyLayersChanged()
  }
}

/// Shows or hides a layer. Hidden strokes stay in the sketch and are saved; tools ignore them.
public final class SetLayerVisibleCommand: SketchCommand {
  let index: Int
  let visible: Bool
  private var old: Bool?

  public init(index: Int, visible: Bool, parent: SketchCommand? = nil) {
    self.index = index
    self.visible = visible
    super.init(parent: parent)
  }

  public override var needsSave: Bool { true }
  public override var actionName: String { visible ? "Show Layer" : "Hide Layer" }

  public override func onRedo(_ s: Sketch) {
    guard s.layers.indices.contains(index) else { return }
    old = s.layers[index].visible
    s.layers[index].visible = visible
    s.notifyLayersChanged()
  }

  public override func onUndo(_ s: Sketch) {
    guard s.layers.indices.contains(index), let old else { return }
    s.layers[index].visible = old
    s.notifyLayersChanged()
  }
}

/// Locks or unlocks a layer (Plume extra).
public final class SetLayerLockedCommand: SketchCommand {
  let index: Int
  let locked: Bool
  private var old: Bool?

  public init(index: Int, locked: Bool, parent: SketchCommand? = nil) {
    self.index = index
    self.locked = locked
    super.init(parent: parent)
  }

  public override var needsSave: Bool { true }
  public override var actionName: String { locked ? "Lock Layer" : "Unlock Layer" }

  public override func onRedo(_ s: Sketch) {
    guard s.layers.indices.contains(index) else { return }
    old = s.layers[index].locked
    s.layers[index].locked = locked
    s.notifyLayersChanged()
  }

  public override func onUndo(_ s: Sketch) {
    guard s.layers.indices.contains(index), let old else { return }
    s.layers[index].locked = old
    s.notifyLayersChanged()
  }
}

/// Moves strokes to another layer (Open Brush `MoveStrokesToLayerCommand`... as `ReparentStroke`).
public final class MoveStrokesToLayerCommand: SketchCommand {
  public let strokes: [StrokeID]
  let layer: Int
  private var old: [StrokeID: Int] = [:]

  public init(strokes: [StrokeID], layer: Int, parent: SketchCommand? = nil) {
    self.strokes = strokes
    self.layer = layer
    super.init(parent: parent)
  }

  public override var needsSave: Bool { true }
  public override var actionName: String { "Move to Layer" }

  public override func onRedo(_ s: Sketch) {
    guard s.layers.indices.contains(layer) else { return }
    old = [:]
    for id in strokes { if let st = s[id] { old[id] = st.layer } }
    s.setStrokeLayers(Dictionary(uniqueKeysWithValues: old.keys.map { ($0, layer) }))
  }

  public override func onUndo(_ s: Sketch) { s.setStrokeLayers(old) }
}

/// Deletes a layer (not the main one). Its strokes move to `strokesTo` (layer 0 by default; merge down passes the
/// layer below), or are erased with it when `strokesTo` is nil. Strokes on the layers above shift down one index.
public final class DeleteLayerCommand: SketchCommand {
  let index: Int
  let strokesTo: Int?
  private var removed: SketchLayer?
  private var oldLayers: [StrokeID: Int] = [:]
  private var erased: [StrokeID] = []
  private var previousActive = 0
  private let merge: Bool

  public init(index: Int, strokesTo: Int? = 0, parent: SketchCommand? = nil) {
    self.index = index
    self.strokesTo = strokesTo
    self.merge = false
    super.init(parent: parent)
  }

  /// Merge down: the layer's strokes join the layer below, then the layer goes.
  public init(mergeDown index: Int, parent: SketchCommand? = nil) {
    self.index = index
    self.strokesTo = index - 1
    self.merge = true
    super.init(parent: parent)
  }

  public override var needsSave: Bool { true }
  public override var isNoop: Bool { index <= 0 }
  public override var actionName: String { merge ? "Merge Layer" : "Delete Layer" }

  public override func onRedo(_ s: Sketch) {
    guard index > 0, s.layers.indices.contains(index) else { return }
    previousActive = s.activeLayer
    oldLayers = [:]
    erased = []
    var changes: [StrokeID: Int] = [:]
    for id in s.order {
      guard let st = s[id], st.layer >= index else { continue }
      oldLayers[id] = st.layer
      if st.layer == index {
        if let dest = strokesTo {
          changes[id] = dest
        } else {
          if st.isActive { erased.append(id) }
          changes[id] = 0
        }
      } else {
        changes[id] = st.layer - 1
      }
    }
    s.setActive(erased, false)
    removed = s.layers.remove(at: index)
    if s.activeLayer == index { s.activeLayer = strokesTo ?? max(index - 1, 0) } else if s.activeLayer > index { s.activeLayer -= 1 }
    s.activeLayer = min(s.activeLayer, s.layers.count - 1)
    s.setStrokeLayers(changes)
    s.notifyLayersChanged()
  }

  public override func onUndo(_ s: Sketch) {
    guard let removed, index <= s.layers.count else { return }
    s.layers.insert(removed, at: index)
    s.setStrokeLayers(oldLayers)
    s.setActive(erased, true)
    s.activeLayer = min(previousActive, s.layers.count - 1)
    s.notifyLayersChanged()
  }

  public override func onDispose(_ s: Sketch, _ reason: DisposeReason) {
    // Never undone again: strokes erased with the layer can be freed.
    if reason == .historyTrimmed, !erased.isEmpty { s.remove(erased) }
  }
}

/// Moves a layer to another position (the Layers sheet's drag reorder). Layer 0 stays the main canvas.
public final class MoveLayerCommand: SketchCommand {
  let from: Int
  let to: Int

  public init(from: Int, to: Int, parent: SketchCommand? = nil) {
    self.from = from
    self.to = to
    super.init(parent: parent)
  }

  public override var needsSave: Bool { true }
  public override var isNoop: Bool { from == to || from <= 0 || to <= 0 }
  public override var actionName: String { "Move Layer" }

  public override func onRedo(_ s: Sketch) { move(s, from, to) }
  public override func onUndo(_ s: Sketch) { move(s, to, from) }

  private func move(_ s: Sketch, _ a: Int, _ b: Int) {
    guard a > 0, b > 0, s.layers.indices.contains(a), s.layers.indices.contains(b), a != b else { return }
    // The permutation old index -> new index.
    var perm = Array(s.layers.indices)
    let moved = perm.remove(at: a)
    perm.insert(moved, at: b)
    var newIndex = [Int](repeating: 0, count: perm.count)
    for (n, old) in perm.enumerated() { newIndex[old] = n }
    s.layers = perm.map { s.layers[$0] }
    var changes: [StrokeID: Int] = [:]
    for id in s.order {
      if let st = s[id], s.layers.indices.contains(st.layer), newIndex[st.layer] != st.layer { changes[id] = newIndex[st.layer] }
    }
    if s.layers.indices.contains(s.activeLayer) { s.activeLayer = newIndex[s.activeLayer] }
    s.setStrokeLayers(changes)
    s.notifyLayersChanged()
  }
}
