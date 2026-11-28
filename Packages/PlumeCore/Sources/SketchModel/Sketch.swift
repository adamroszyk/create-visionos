// Copyright 2026 100visionapps. Portions derived from Tilt Brush, Copyright 2020 Google LLC.
// Licensed under the Apache License, Version 2.0. See LICENSE and NOTICE.
//
// The scene model: strokes (with stable IDs and active/inactive state for undo), layers,
// and the document-level state carried in metadata.json. Conversion to and from
// TiltDocument applies Tilt Brush's brush supersede rules (upgrade on load, downgrade on
// save), group-ID remapping, IsGroupContinue fix-ups and Open Brush layer compaction.
//
// All geometry-relevant data is in canvas space (Unity left-handed, decimeters); see ADR 0003.
// The model is a plain class to be confined to the main actor (the app marks its owner
// @MainActor). The renderer observes `changes` and reads immutable `Stroke` values.

import Foundation
import PlumeMath
import TiltFormat
import BrushKit

public struct StrokeID: Hashable, Sendable, Comparable, CustomStringConvertible {
  public let raw: UInt32
  public init(raw: UInt32) { self.raw = raw }
  public static func < (a: StrokeID, b: StrokeID) -> Bool { a.raw < b.raw }
  public var description: String { "s\(raw)" }
}

public struct GroupID: Hashable, Sendable {
  public let raw: UInt32
  public init(raw: UInt32) { self.raw = raw }
  public static let none = GroupID(raw: 0)
}

/// One stroke in the scene. `record` is exactly what is saved (canvas space, file GUID
/// index resolved separately); `brushGuid` is the *upgraded* (load-time) brush.
public struct Stroke: Sendable, Equatable {
  public let id: StrokeID
  public var brushGuid: UUID?
  public var record: StrokeRecord
  /// False while undone or erased (kept for redo and playback; not saved).
  public var isActive: Bool = true

  public var layer: Int {
    get { Int(record.layer) }
    set { record.layer = UInt32(newValue) }
  }

  public var group: GroupID {
    get { GroupID(raw: record.group) }
    set { record.group = newValue.raw }
  }

  public var isGroupContinue: Bool { record.flags.contains(.isGroupContinue) }
}

/// Open Brush-compatible layer. Index 0 is the main canvas.
public struct SketchLayer: Sendable, Equatable {
  public var name: String
  public var visible: Bool = true
  /// Canvas pose relative to the scene (Unity space).
  public var transform: TrTransform = .identity
  /// Plume extra (Open Brush has no lock): a locked layer's strokes cannot be erased, picked or selected. Saved in
  /// `PlumeExtras.LockedLayers` (SketchLayers.swift).
  public var locked = false
  public init(name: String, visible: Bool = true, transform: TrTransform = .identity) {
    self.name = name
    self.visible = visible
    self.transform = transform
  }
}

/// How the sketch is viewed (Plume-only; persisted in a private metadata key that Tilt
/// Brush and Open Brush ignore).
public enum ImmersionMode: String, Sendable, Codable, CaseIterable {
  /// Passthrough ("MR") -> ImmersionStyle .mixed.
  case passthrough
  /// Portal into the environment, Digital Crown controlled -> .progressive.
  case blended
  /// Fully immersive environment ("VR") -> .full.
  case environment
}

/// Change notifications for observers (renderer, UI).
public enum SketchChange: Sendable, Equatable {
  case strokesAdded([StrokeID])
  case strokesActivated([StrokeID], active: Bool)
  case strokesRemoved([StrokeID])
  case strokesModified([StrokeID])
  case layersChanged
  case sceneChanged
  case reset
}

public final class Sketch {
  public static let privateMetadataKey = "PlumeExtras"

  public private(set) var strokes: [StrokeID: Stroke] = [:]
  /// Stroke order (file order: ascending head timestamp, groups contiguous).
  public private(set) var order: [StrokeID] = []
  public var layers: [SketchLayer] = [SketchLayer(name: "Main")]
  /// The layer new strokes go to (Plume extra, `PlumeExtras.ActiveLayer`; see SketchLayers.swift).
  public var activeLayer: Int = 0
  /// Everything in metadata.json that isn't a stroke (lossless; see SketchMetadata).
  public var metadata = SketchMetadata()
  public var thumbnail: Data?
  public var immersionMode: ImmersionMode = .passthrough
  /// The infinite-zoom nesting (Plume-private; see SketchNest.swift). Nil = the plain picture.
  public var nest: NestSpec?
  /// The .tilt's other zip files (embedded reference images and anything else), carried to the next save.
  public var extraFiles: [String: Data] = [:]

  private var nextID: UInt32 = 1
  private var observers: [(SketchChange) -> Void] = []

  public init() {}

  // MARK: Observation

  /// Registers a change observer (called synchronously on the model's actor).
  public func observe(_ f: @escaping (SketchChange) -> Void) { observers.append(f) }

  private func emit(_ c: SketchChange) { for o in observers { o(c) } }

  // MARK: Queries

  public var activeStrokes: [Stroke] { order.compactMap { strokes[$0] }.filter(\.isActive) }
  public var activeStrokeCount: Int { order.reduce(0) { $0 + (strokes[$1]?.isActive == true ? 1 : 0) } }
  public subscript(id: StrokeID) -> Stroke? { strokes[id] }

  /// Strokes sharing an undo group with `id` (the lead plus its IsGroupContinue followers).
  public func undoGroup(containing id: StrokeID) -> [StrokeID] {
    guard var i = order.firstIndex(of: id) else { return [] }
    while i > 0, strokes[order[i]]?.isGroupContinue == true { i -= 1 }
    var out = [order[i]]
    var j = i + 1
    while j < order.count, strokes[order[j]]?.isGroupContinue == true { out.append(order[j]); j += 1 }
    return out
  }

  // MARK: Mutation (used by commands; not undoable on their own)

  /// Inserts a new stroke at the end (strokes are created in time order).
  @discardableResult
  public func insert(_ record: StrokeRecord, brushGuid: UUID?) -> StrokeID {
    let id = StrokeID(raw: nextID)
    nextID += 1
    strokes[id] = Stroke(id: id, brushGuid: brushGuid, record: record)
    order.append(id)
    emit(.strokesAdded([id]))
    return id
  }

  public func setActive(_ ids: [StrokeID], _ active: Bool) {
    var changed: [StrokeID] = []
    for id in ids where strokes[id]?.isActive != active {
      strokes[id]?.isActive = active
      changed.append(id)
    }
    if !changed.isEmpty { emit(.strokesActivated(changed, active: active)) }
  }

  /// Permanently removes strokes (when commands are disposed).
  public func remove(_ ids: [StrokeID]) {
    let set = Set(ids)
    for id in ids { strokes[id] = nil }
    order.removeAll { set.contains($0) }
    if !ids.isEmpty { emit(.strokesRemoved(ids)) }
  }

  /// Replaces stroke data (recolor, rebrush, transform). Geometry must be regenerated.
  public func update(_ id: StrokeID, _ body: (inout Stroke) -> Void) {
    guard var s = strokes[id] else { return }
    body(&s)
    // Edited strokes no longer re-save with their source masks (spec 2.2 editRecord).
    s.record.sourceStrokeMask = nil
    strokes[id] = s
    emit(.strokesModified([id]))
  }

  /// Moves strokes between layers (layer commands, SketchLayers.swift). Geometry is unchanged, so this emits
  /// `.layersChanged`, not `.strokesModified`.
  public func setStrokeLayers(_ changes: [StrokeID: Int]) {
    var changed = false
    for (id, layer) in changes where strokes[id] != nil && strokes[id]?.layer != layer {
      strokes[id]?.layer = layer
      strokes[id]?.record.sourceStrokeMask = nil
      changed = true
    }
    if changed { emit(.layersChanged) }
  }

  public func notifyLayersChanged() { emit(.layersChanged) }
  public func notifySceneChanged() { emit(.sceneChanged) }

  // MARK: TiltDocument conversion

  /// Builds a sketch from a loaded document, upgrading brush GUIDs (SaveLoadScript
  /// GetForceSupersededBy) and creating layers referenced by strokes.
  public convenience init(document doc: TiltDocument, catalog: BrushCatalog?) {
    self.init()
    metadata = doc.metadata
    thumbnail = doc.thumbnail
    extraFiles = doc.extraFiles
    if let ls = doc.metadata.layers, !ls.isEmpty {
      layers = ls.map { SketchLayer(name: $0.name, visible: $0.visible, transform: $0.transform) }
    }
    readPrivateExtras(doc.metadata.raw)
    for record in doc.sketch.strokes {
      let fileGuid = doc.brushGuid(for: record)
      let guid = fileGuid.map { catalog?.resolveForLoad($0) ?? $0 }
      // Strokes referencing missing layers get layers created on demand (Open Brush GetOrCreateLayer).
      while Int(record.layer) >= layers.count { layers.append(SketchLayer(name: "Layer \(layers.count)")) }
      let id = StrokeID(raw: nextID)
      nextID += 1
      strokes[id] = Stroke(id: id, brushGuid: guid, record: record)
      order.append(id)
    }
    bakeLayerTransforms()
    readLayerExtras(doc.metadata.raw)
    emit(.reset)
  }

  /// Produces a document for saving (writer checklist, research/03 section 1.8):
  /// only active strokes; brush GUIDs downgraded to their oldest look-identical ancestor;
  /// BrushIndex built in order of first use; IsGroupContinue cleared on a stroke whose lead
  /// was erased; layer indices compacted with layer 0 = main.
  /// Group IDs are preserved as-is (unlike Tilt Brush, which renumbers them together with
  /// widget group IDs): widgets we don't model keep their raw GroupIds in metadata, so
  /// renumbering only the strokes would break the links (app-model-persistence-spec).
  public func makeDocument(catalog: BrushCatalog?) -> TiltDocument {
    var meta = metadata
    var brushIndex: [UUID?] = []
    var brushSlot: [UUID: Int32] = [:]
    var out: [StrokeRecord] = []
    // Port of SketchWriter.EnumerateAdjustedSnapshots (SketchWriter.cs:118-143): if an erased
    // stroke was the lead of an undo group, the next stroke loses IsGroupContinue.
    var resetNextContinue = false

    // Layer compaction: only layers that are referenced or are layer 0 are kept, in order.
    var usedLayers = Set<Int>([0])
    for id in order { if let s = strokes[id], s.isActive { usedLayers.insert(s.layer) } }
    let keptLayers = layers.indices.filter { usedLayers.contains($0) }
    var layerRemap: [Int: UInt32] = [:]
    for (newIndex, old) in keptLayers.enumerated() { layerRemap[old] = UInt32(newIndex) }

    for id in order {
      guard let s = strokes[id] else { continue }
      var r = s.record
      if resetNextContinue {
        r.flags.remove(.isGroupContinue)
        if r.flags != s.record.flags { r.sourceStrokeMask = nil }
        resetNextContinue = false
      }
      guard s.isActive else {
        // Note: uses the flags *after* the reset above, exactly like the C#.
        resetNextContinue = !r.flags.contains(.isGroupContinue)
        continue
      }
      // Brush index (unknown brushes keep their GUID string via metadata raw fallback).
      let saveGuid = s.brushGuid.map { catalog?.resolveForSave($0) ?? $0 }
      if let g = saveGuid {
        if let slot = brushSlot[g] {
          r.brushIndex = slot
        } else {
          r.brushIndex = Int32(brushIndex.count)
          brushSlot[g] = r.brushIndex
          brushIndex.append(g)
        }
      } else {
        r.brushIndex = Int32(brushIndex.count)
        brushIndex.append(nil)
      }
      let newLayer = layerRemap[s.layer] ?? 0
      if newLayer != r.layer { r.sourceStrokeMask = nil }
      r.layer = newLayer
      out.append(r)
    }
    meta.brushIndex = brushIndex
    if layers.count > 1 || meta.layers != nil {
      meta.layers = keptLayers.map { i in
        LayerInfo(name: layers[i].name, visible: layers[i].visible, transform: layers[i].transform)
      }
    }
    var raw = meta.raw
    if case .object = raw {} else { raw = .object([]) }
    raw.set(Self.privateMetadataKey, privateExtras(keeping: raw))
    meta.raw = raw
    var doc = TiltDocument(metadata: meta, sketch: SketchBinary(strokes: out), thumbnail: thumbnail)
    doc.sourceSketchData = nil
    doc.extraFiles = extraFiles
    doc.pruneUnreferencedImages()
    doc.maskPolicy = .perStroke(includeLayers: true)
    return doc
  }
}
