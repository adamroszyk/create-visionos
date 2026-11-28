// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// Selection editing and layers (room-and-sharing plan B1, B2): duplicate, merged moves, hit-index invalidation, the
// layer commands, and a round trip of an Open Brush-style layered sketch built here.

import XCTest
import simd
@testable import SketchModel
import TiltFormat
import BrushKit
import PlumeMath

final class EditingTests: XCTestCase {
  let ink = UUID(uuidString: "f5c336cf-5108-4b40-ade9-c687504385ab")!

  func record(_ x: Float, y: Float = 1, layer: UInt32 = 0, flags: StrokeFlags = [], time: UInt32 = 10) -> StrokeRecord {
    var r = StrokeRecord(brushIndex: 0, color: [1, 0, 0, 1], brushSize: 0.5, controlPoints: [
      ControlPoint(position: Vec3(x, y, 0), orientation: .identity, pressure: 1, timestampMs: time),
      ControlPoint(position: Vec3(x + 1, y, 0), orientation: .identity, pressure: 1, timestampMs: time + 10),
    ])
    r.layer = layer
    r.flags = flags
    return r
  }

  // MARK: Duplicate

  func testDuplicateInsertsCopiesAndUndoHidesThem() {
    let s = Sketch()
    let stack = UndoStack()
    let a = s.insert(record(0), brushGuid: ink)
    let b = s.insert(record(5, flags: .isGroupContinue), brushGuid: ink)
    var added: [StrokeID] = []
    s.observe { if case .strokesAdded(let ids) = $0 { added += ids } }

    let dup = DuplicateStrokesCommand(strokes: [a, b], offset: .T(Vec3(0, 0, 2)))
    stack.perform(dup, on: s)
    XCTAssertEqual(dup.copies.count, 2)
    XCTAssertEqual(added, dup.copies)
    XCTAssertEqual(s.activeStrokeCount, 4)
    let copy = s[dup.copies[1]]!
    XCTAssertEqual(copy.record.controlPoints[0].position, Vec3(5, 1, 2))
    XCTAssertFalse(copy.isGroupContinue, "a copy starts its own undo group")
    XCTAssertEqual(copy.brushGuid, ink)
    XCTAssertEqual(s[a]!.record.controlPoints[0].position, Vec3(0, 1, 0), "the original stays put")

    stack.undo(s)
    XCTAssertEqual(s.activeStrokeCount, 2)
    stack.redo(s)
    XCTAssertEqual(s.activeStrokeCount, 4)
    XCTAssertEqual(s.order.count, 4, "redo shows the same copies again")

    // Undone and then replaced: the copies are removed for good.
    stack.undo(s)
    stack.perform(DeleteStrokesCommand(strokes: [a]), on: s)
    XCTAssertNil(s[dup.copies[0]])
    XCTAssertEqual(s.order.count, 2)
  }

  func testDuplicateSkipsErasedStrokesAndCanTargetALayer() {
    let s = Sketch()
    s.layers.append(SketchLayer(name: "Two"))
    let a = s.insert(record(0), brushGuid: ink)
    let b = s.insert(record(3), brushGuid: ink)
    s.setActive([b], false)
    let dup = DuplicateStrokesCommand(strokes: [a, b], layer: 1)
    UndoStack().perform(dup, on: s)
    XCTAssertEqual(dup.copies.count, 1)
    XCTAssertEqual(s[dup.copies[0]]?.layer, 1)
  }

  // MARK: Move

  func testMovesOfOneGestureMergeIntoOneUndo() {
    let s = Sketch()
    let stack = UndoStack()
    let a = s.insert(record(0), brushGuid: ink)
    stack.perform(TransformStrokesCommand(strokes: [a], transform: .T(Vec3(1, 0, 0)), gestureID: 7), on: s)
    stack.perform(TransformStrokesCommand(strokes: [a], transform: .R(degrees: 90, axis: Vec3(0, 1, 0)), gestureID: 7), on: s)
    stack.perform(TransformStrokesCommand(strokes: [a], transform: .S(2), gestureID: 7), on: s)
    XCTAssertEqual(stack.done.count, 1)
    let moved = s[a]!.record
    let expected = (TrTransform.S(2) * TrTransform.R(degrees: 90, axis: Vec3(0, 1, 0)) * TrTransform.T(Vec3(1, 0, 0)))
      .multiplyPoint(Vec3(0, 1, 0))
    XCTAssertLessThan(simd_distance(moved.controlPoints[0].position, expected), 1e-4)
    XCTAssertEqual(moved.brushScale, 2, accuracy: 1e-5)

    stack.undo(s)
    XCTAssertLessThan(simd_distance(s[a]!.record.controlPoints[0].position, Vec3(0, 1, 0)), 1e-4)
    XCTAssertEqual(s[a]!.record.brushScale, 1, accuracy: 1e-5)

    // A different gesture is its own step; an identity move is swallowed.
    stack.redo(s)
    stack.perform(TransformStrokesCommand(strokes: [a], transform: .T(Vec3(0, 1, 0)), gestureID: 8), on: s)
    stack.perform(TransformStrokesCommand(strokes: [a], transform: .identity, gestureID: 9), on: s)
    XCTAssertEqual(stack.done.count, 2)
  }

  func testMoveEmitsStrokesModified() {
    let s = Sketch()
    let a = s.insert(record(0), brushGuid: ink)
    var modified: [StrokeID] = []
    s.observe { if case .strokesModified(let ids) = $0 { modified += ids } }
    UndoStack().perform(TransformStrokesCommand(strokes: [a], transform: .T(Vec3(0, 0, 1))), on: s)
    XCTAssertEqual(modified, [a])
  }

  // MARK: Hit index

  func testHitIndexInvalidationFollowsAMove() {
    let s = Sketch()
    let a = s.insert(record(0), brushGuid: ink)
    var index = StrokeHitIndex()
    XCTAssertEqual(index.hits(in: s, center: Vec3(0.5, 1, 0), radius: 0.1).map(\.id), [a])
    UndoStack().perform(TransformStrokesCommand(strokes: [a], transform: .T(Vec3(0, 0, 10))), on: s)
    // Stale box: still found at the old place until invalidated.
    XCTAssertEqual(index.hits(in: s, center: Vec3(0.5, 1, 0), radius: 0.1).map(\.id), [a])
    index.invalidate([a])
    XCTAssertTrue(index.hits(in: s, center: Vec3(0.5, 1, 0), radius: 0.1).isEmpty)
    XCTAssertEqual(index.hits(in: s, center: Vec3(0.5, 1, 10), radius: 0.1).map(\.id), [a])
  }

  func testPathSelectFindsStrokesAlongTheDrag() {
    let s = Sketch()
    let a = s.insert(record(0, y: 0), brushGuid: ink)
    let b = s.insert(record(0, y: 3), brushGuid: ink)
    let c = s.insert(record(0, y: 9), brushGuid: ink)
    var index = StrokeHitIndex()
    // A fast drag from y = -1 to y = 4 in one step passes through a and b, not c.
    let found = Set(index.hits(in: s, along: Vec3(0.5, -1, 0), Vec3(0.5, 4, 0), radius: 0.1))
    XCTAssertEqual(found, [a, b])
    XCTAssertFalse(found.contains(c))
    let box = s.bounds(of: [a, b])!
    XCTAssertEqual(box.min.y, -0.25, accuracy: 1e-5)
    XCTAssertEqual(box.max.y, 3.25, accuracy: 1e-5)
  }

  // MARK: Layers

  func testAddRenameHideLockAndActiveLayer() {
    let s = Sketch()
    let stack = UndoStack()
    var changes = 0
    s.observe { if $0 == .layersChanged { changes += 1 } }
    stack.perform(AddLayerCommand(name: "Sky"), on: s)
    XCTAssertEqual(s.layers.map(\.name), ["Main", "Sky"])
    XCTAssertEqual(s.activeLayer, 1)
    stack.perform(RenameLayerCommand(index: 1, name: "Clouds"), on: s)
    stack.perform(SetLayerVisibleCommand(index: 1, visible: false), on: s)
    stack.perform(SetLayerLockedCommand(index: 0, locked: true), on: s)
    XCTAssertEqual(s.layers[1].name, "Clouds")
    XCTAssertEqual(s.uneditableLayers, [0, 1])
    XCTAssertGreaterThanOrEqual(changes, 4)
    stack.undo(s); stack.undo(s); stack.undo(s)
    XCTAssertEqual(s.layers[1].name, "Sky")
    XCTAssertTrue(s.uneditableLayers.isEmpty)
    stack.undo(s)
    XCTAssertEqual(s.layers.count, 1)
    XCTAssertEqual(s.activeLayer, 0)
  }

  func testDeleteLayerMovesOrErasesItsStrokesAndShiftsTheRest() {
    let s = Sketch()
    s.layers += [SketchLayer(name: "A"), SketchLayer(name: "B")]
    let on0 = s.insert(record(0, layer: 0), brushGuid: ink)
    let on1 = s.insert(record(1, layer: 1), brushGuid: ink)
    let on2 = s.insert(record(2, layer: 2), brushGuid: ink)
    s.activeLayer = 2
    let stack = UndoStack()

    stack.perform(DeleteLayerCommand(index: 1), on: s)          // strokes go to layer 0
    XCTAssertEqual(s.layers.map(\.name), ["Main", "B"])
    XCTAssertEqual(s[on1]?.layer, 0)
    XCTAssertEqual(s[on2]?.layer, 1)
    XCTAssertEqual(s.activeLayer, 1)
    stack.undo(s)
    XCTAssertEqual(s.layers.map(\.name), ["Main", "A", "B"])
    XCTAssertEqual([s[on0]!.layer, s[on1]!.layer, s[on2]!.layer], [0, 1, 2])
    XCTAssertEqual(s.activeLayer, 2)

    stack.perform(DeleteLayerCommand(index: 1, strokesTo: nil), on: s)   // strokes deleted with it
    XCTAssertEqual(s[on1]?.isActive, false)
    XCTAssertEqual(s.activeStrokeCount, 2)
    stack.undo(s)
    XCTAssertEqual(s[on1]?.isActive, true)
    XCTAssertEqual(s[on1]?.layer, 1)

    let main = DeleteLayerCommand(index: 0)
    XCTAssertTrue(main.isNoop, "the main canvas cannot be deleted")
  }

  func testMergeDownMoveStrokesAndReorder() {
    let s = Sketch()
    s.layers += [SketchLayer(name: "A"), SketchLayer(name: "B")]
    let on1 = s.insert(record(1, layer: 1), brushGuid: ink)
    let on2 = s.insert(record(2, layer: 2), brushGuid: ink)
    let stack = UndoStack()

    stack.perform(MoveLayerCommand(from: 2, to: 1), on: s)
    XCTAssertEqual(s.layers.map(\.name), ["Main", "B", "A"])
    XCTAssertEqual(s[on2]?.layer, 1)
    XCTAssertEqual(s[on1]?.layer, 2)
    stack.undo(s)
    XCTAssertEqual(s.layers.map(\.name), ["Main", "A", "B"])
    XCTAssertEqual(s[on1]?.layer, 1)

    stack.perform(DeleteLayerCommand(mergeDown: 2), on: s)
    XCTAssertEqual(s.layers.map(\.name), ["Main", "A"])
    XCTAssertEqual(s[on2]?.layer, 1)
    stack.undo(s)
    XCTAssertEqual(s[on2]?.layer, 2)

    var modified = 0
    s.observe { if case .strokesModified = $0 { modified += 1 } }
    stack.perform(MoveStrokesToLayerCommand(strokes: [on1, on2], layer: 0), on: s)
    XCTAssertEqual([s[on1]!.layer, s[on2]!.layer], [0, 0])
    XCTAssertEqual(modified, 0, "moving between layers does not touch geometry")
    stack.undo(s)
    XCTAssertEqual([s[on1]!.layer, s[on2]!.layer], [1, 2])
  }

  func testHiddenAndLockedLayersAreSkippedByHitTests() {
    let s = Sketch()
    s.layers += [SketchLayer(name: "Hidden"), SketchLayer(name: "Locked")]
    let visible = s.insert(record(0, layer: 0), brushGuid: ink)
    _ = s.insert(record(0, layer: 1), brushGuid: ink)
    _ = s.insert(record(0, layer: 2), brushGuid: ink)
    s.layers[1].visible = false
    s.layers[2].locked = true
    var index = StrokeHitIndex()
    let hits = index.hits(in: s, center: Vec3(0.5, 1, 0), radius: 0.1, excludingLayers: s.uneditableLayers)
    XCTAssertEqual(hits.map(\.id), [visible])
    XCTAssertEqual(s.editableActiveStrokes, [visible])
    XCTAssertFalse(s.isStrokeShown(s.order[1]))
    XCTAssertTrue(s.isStrokeShown(s.order[2]), "locked strokes still show")
  }

  // MARK: Open Brush layered round trip

  /// An Open Brush-style layered sketch: three layers (one hidden, one with a canvas transform), strokes carrying the
  /// layer extension, written to bytes and read back.
  func layeredDocument() throws -> TiltDocument {
    var doc = TiltDocument()
    doc.metadata.brushIndex = [ink]
    doc.metadata.layers = [
      LayerInfo(name: "Main canvas"),
      LayerInfo(name: "Layer 1", visible: false),
      LayerInfo(name: "Layer 2", visible: true, transform: TrTransform.T(Vec3(0, 0, 5))),
    ]
    doc.sketch = SketchBinary(strokes: [record(0, layer: 0, time: 10), record(0, layer: 1, time: 20),
                                        record(0, layer: 2, time: 30)])
    return try TiltDocument(data: try doc.encoded())
  }

  func testOpenBrushLayeredSketchRoundTrips() throws {
    let catalog = try BrushCatalog.bundled()
    let s = Sketch(document: try layeredDocument(), catalog: catalog)
    XCTAssertEqual(s.layers.map(\.name), ["Main canvas", "Layer 1", "Layer 2"])
    XCTAssertEqual(s.layers.map(\.visible), [true, false, true])
    XCTAssertEqual(s.order.map { s[$0]!.layer }, [0, 1, 2])
    // Layer 2's transform was baked into its stroke (ADR 0015).
    XCTAssertEqual(s[s.order[2]]!.record.controlPoints[0].position, Vec3(0, 1, 5))
    XCTAssertTrue(s.layers[2].transform.isApproximately(.identity))

    // Erasing on the hidden layer is a no-op: the eraser only ever sees editable layers.
    var index = StrokeHitIndex()
    let hits = index.hits(in: s, center: Vec3(0.5, 1, 0), radius: 0.1, excludingLayers: s.uneditableLayers)
    XCTAssertEqual(hits.map(\.id), [s.order[0]])

    // Plume extras: lock layer 2 and make it active, then save and load again.
    s.layers[2].locked = true
    s.setActiveLayer(2)
    let back = Sketch(document: try TiltDocument(data: try s.makeDocument(catalog: catalog).encoded()), catalog: catalog)
    XCTAssertEqual(back.layers.map(\.name), ["Main canvas", "Layer 1", "Layer 2"])
    XCTAssertEqual(back.layers.map(\.visible), [true, false, true], "visibility survives the save")
    XCTAssertEqual(back.layers.map(\.locked), [false, false, true])
    XCTAssertEqual(back.activeLayer, 2, "the active layer is honoured")
    XCTAssertEqual(back.order.map { back[$0]!.layer }, [0, 1, 2])
    XCTAssertEqual(back[back.order[2]]!.record.controlPoints[0].position, Vec3(0, 1, 5))
  }

  func testExtrasUseCompactedLayerIndices() throws {
    let catalog = try BrushCatalog.bundled()
    let s = Sketch()
    s.layers += [SketchLayer(name: "Empty"), SketchLayer(name: "Used")]
    _ = s.insert(record(0, layer: 2), brushGuid: ink)
    s.layers[2].locked = true
    s.activeLayer = 2
    let doc = s.makeDocument(catalog: catalog)
    XCTAssertEqual(doc.metadata.layers?.map(\.name), ["Main", "Used"])
    let back = Sketch(document: try TiltDocument(data: try doc.encoded()), catalog: catalog)
    XCTAssertEqual(back.layers.map(\.locked), [false, true])
    XCTAssertEqual(back.activeLayer, 1)
  }
}
