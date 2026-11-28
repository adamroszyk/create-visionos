import XCTest
import simd
@testable import SketchModel
import TiltFormat
import BrushKit
import PlumeMath

final class SketchModelTests: XCTestCase {
  static let fixtures = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    .appendingPathComponent("Fixtures/TiltBrush")

  func record(_ x: Float, flags: StrokeFlags = [], group: UInt32 = 0, layer: UInt32 = 0) -> StrokeRecord {
    var r = StrokeRecord(brushIndex: 0, color: [1, 0, 0, 1], brushSize: 0.5, controlPoints: [
      ControlPoint(position: Vec3(x, 1, 0), orientation: .identity, pressure: 1, timestampMs: 10),
      ControlPoint(position: Vec3(x + 1, 1, 0), orientation: .identity, pressure: 1, timestampMs: 20),
    ])
    r.flags = flags
    r.group = group
    r.layer = layer
    return r
  }

  let ink = UUID(uuidString: "f5c336cf-5108-4b40-ade9-c687504385ab")!
  let inkSingleSided = UUID(uuidString: "c0012095-3ffd-4040-8ee1-fc180d346eaa")!

  func testStrokeUndoRedoAndDisposeOnRedoClear() {
    let s = Sketch()
    let stack = UndoStack()
    let id = s.insert(record(0), brushGuid: ink)
    stack.perform(BrushStrokeCommand(stroke: id), on: s, execute: false)
    XCTAssertTrue(stack.hasUnsavedChanges)
    stack.undo(s)
    XCTAssertEqual(s[id]?.isActive, false)
    stack.redo(s)
    XCTAssertEqual(s[id]?.isActive, true)
    stack.undo(s)
    // A new command clears redo -> the undone stroke is disposed and removed.
    let id2 = s.insert(record(2), brushGuid: ink)
    stack.perform(BrushStrokeCommand(stroke: id2), on: s, execute: false)
    XCTAssertNil(s[id])
    XCTAssertEqual(s.activeStrokeCount, 1)
  }

  func testGroupContinueStrokesMergeIntoOneUndo() {
    let s = Sketch()
    let stack = UndoStack()
    let a = s.insert(record(0), brushGuid: ink)
    stack.perform(BrushStrokeCommand(stroke: a), on: s, execute: false)
    let b = s.insert(record(0, flags: .isGroupContinue), brushGuid: ink)
    let cmd = BrushStrokeCommand(stroke: b)
    cmd.isGroupContinue = true
    stack.perform(cmd, on: s, execute: false)
    XCTAssertEqual(stack.done.count, 1)
    stack.undo(s)
    XCTAssertEqual(s.activeStrokeCount, 0)
    XCTAssertEqual(s.undoGroup(containing: b), [a, b])
  }

  func testEraseGestureMergesAndHistoryTrimFreesStrokes() {
    let s = Sketch()
    let stack = UndoStack(maxDepth: 2)
    let ids = (0 ..< 3).map { s.insert(record(Float($0)), brushGuid: ink) }
    let e1 = DeleteStrokesCommand(strokes: [ids[0]]); e1.gestureID = 7
    let e2 = DeleteStrokesCommand(strokes: [ids[1]]); e2.gestureID = 7
    stack.perform(e1, on: s)
    stack.perform(e2, on: s)
    XCTAssertEqual(stack.done.count, 1)
    XCTAssertEqual(s.activeStrokeCount, 1)
    stack.undo(s)
    XCTAssertEqual(s.activeStrokeCount, 3)
    stack.redo(s)
    // Push two more commands past maxDepth: the erase is trimmed and its strokes freed.
    stack.perform(DeleteStrokesCommand(strokes: [ids[2]]), on: s)
    stack.perform(SwitchEnvironmentCommand(oldEnvironment: SketchMetadata.defaultEnvironment,
                                           newEnvironment: UUID(), oldMode: .passthrough, newMode: .environment), on: s)
    XCTAssertNil(s[ids[0]])
    XCTAssertNil(s[ids[1]])
    XCTAssertEqual(s.immersionMode, .environment)
  }

  func testNoopEnvironmentSwitchIsSwallowed() {
    let s = Sketch()
    let stack = UndoStack()
    let env = SketchMetadata.defaultEnvironment
    stack.perform(SwitchEnvironmentCommand(oldEnvironment: env, newEnvironment: env, oldMode: .passthrough, newMode: .passthrough),
                  on: s, discardIfNotMerged: false)
    XCTAssertFalse(stack.hasUnsavedChanges)
  }

  func testTransformBakesIntoControlPoints() {
    let s = Sketch()
    let stack = UndoStack()
    let id = s.insert(record(0), brushGuid: ink)
    let xf = TrTransform.TRS(Vec3(0, 2, 0), .angleAxis(degrees: 90, axis: .unityUp), 2)
    stack.perform(TransformStrokesCommand(strokes: [id], transform: xf), on: s)
    XCTAssertEqual(s[id]!.record.brushScale, 2, accuracy: 1e-6)
    XCTAssertEqual(simd_distance(s[id]!.record.controlPoints[0].position, xf * Vec3(0, 1, 0)), 0, accuracy: 1e-5)
    stack.undo(s)
    XCTAssertEqual(simd_distance(s[id]!.record.controlPoints[0].position, Vec3(0, 1, 0)), 0, accuracy: 1e-5)
    XCTAssertEqual(s[id]!.record.brushScale, 1, accuracy: 1e-6)
  }

  func testDocumentRoundTripUpgradesAndDowngradesBrushes() throws {
    let catalog = try BrushCatalog.bundled()
    var doc = TiltDocument()
    doc.metadata.brushIndex = [inkSingleSided]
    doc.sketch = SketchBinary(strokes: [record(0), record(1, flags: .isGroupContinue, group: 42), record(2, group: 42, layer: 3)])
    let s = Sketch(document: doc, catalog: catalog)
    XCTAssertEqual(s.activeStrokes.first?.brushGuid, ink)          // upgraded on load
    XCTAssertEqual(s.layers.count, 4)                               // layers created on demand
    s.immersionMode = .environment

    // Erase the lead of the group: the follower must lose IsGroupContinue on save.
    s.setActive([s.order[0]], false)
    let out = s.makeDocument(catalog: catalog)
    XCTAssertEqual(out.metadata.brushIndex, [inkSingleSided])      // downgraded on save
    XCTAssertEqual(out.sketch.strokes.count, 2)
    XCTAssertFalse(out.sketch.strokes[0].flags.contains(.isGroupContinue))
    XCTAssertEqual(out.sketch.strokes[0].group, 42)                // preserved (widget links)
    XCTAssertEqual(out.sketch.strokes[1].group, 42)
    XCTAssertEqual(out.sketch.strokes[1].layer, 1)                 // compacted (layer 3 -> 1)
    XCTAssertEqual(out.metadata.layers?.count, 2)

    // Plume-private immersion mode survives a full save/load cycle and is ignorable by others.
    let bytes = try out.encoded()
    let back = Sketch(document: try TiltDocument(data: bytes), catalog: catalog)
    XCTAssertEqual(back.immersionMode, .environment)
  }

  func testLoadsFixtureAndSavesEquivalentStrokes() throws {
    let catalog = try BrushCatalog.bundled()
    let doc = try TiltDocument(contentsOf: Self.fixtures.appendingPathComponent("PerfTest/Ink.tilt"))
    let s = Sketch(document: doc, catalog: catalog)
    XCTAssertEqual(s.activeStrokeCount, doc.sketch.strokes.count)
    let out = s.makeDocument(catalog: catalog)
    XCTAssertEqual(out.sketch.strokes.map(\.controlPoints), doc.sketch.strokes.map(\.controlPoints))
    XCTAssertEqual(out.metadata.brushIndex.compactMap { $0 }, doc.metadata.brushIndex.compactMap { $0 })
  }

  /// The exact table from app-model-persistence-spec 2.5 (x = inactive, C = continue).
  func testGroupContinueNormalizationMatchesTiltBrush() throws {
    func run(_ spec: [(active: Bool, cont: Bool)]) -> [(Int, Bool)] {
      let s = Sketch()
      var ids: [StrokeID] = []
      for (i, e) in spec.enumerated() {
        ids.append(s.insert(record(Float(i), flags: e.cont ? .isGroupContinue : []), brushGuid: ink))
      }
      for (i, e) in spec.enumerated() where !e.active { s.setActive([ids[i]], false) }
      return s.makeDocument(catalog: nil).sketch.strokes.map { (Int($0.controlPoints[0].position.x), $0.flags.contains(.isGroupContinue)) }
    }
    func eq(_ a: [(Int, Bool)], _ b: [(Int, Bool)]) -> Bool { a.count == b.count && zip(a, b).allSatisfy { $0 == $1 } }
    XCTAssertTrue(eq(run([(true, false), (true, true), (true, true)]), [(0, false), (1, true), (2, true)]))
    XCTAssertTrue(eq(run([(false, false), (true, true), (true, true)]), [(1, false), (2, true)]))
    XCTAssertTrue(eq(run([(true, false), (false, true), (true, true)]), [(0, false), (2, true)]))
    XCTAssertTrue(eq(run([(true, false), (false, true), (false, true)]), [(0, false)]))
    XCTAssertTrue(eq(run([(false, false), (false, true), (true, true)]), [(2, false)]))
  }

  func testUneditedLoadedSketchResavesByteIdentically() throws {
    let catalog = try BrushCatalog.bundled()
    let doc = try TiltDocument(contentsOf: Self.fixtures.appendingPathComponent("PerfTest/Flat.tilt"))
    let s = Sketch(document: doc, catalog: catalog)
    let out = s.makeDocument(catalog: catalog)
    XCTAssertEqual(out.sketch.write(policy: out.maskPolicy), doc.sourceSketchData)   // invariant I10
    // Editing one stroke switches only that stroke to standard masks.
    let first = s.order[0]
    s.update(first) { $0.record.color = [0, 1, 0, 1] }
    let edited = s.makeDocument(catalog: catalog).sketch.write(policy: .perStroke(includeLayers: true))
    XCTAssertNotEqual(edited, doc.sourceSketchData)
    let back = try SketchBinary.read(edited)
    XCTAssertEqual(back.strokes[0].color, [0, 1, 0, 1])
    XCTAssertEqual(back.strokes[1].sourceStrokeMask, doc.sketch.strokes[1].sourceStrokeMask)
  }

  func testChangeNotifications() {
    let s = Sketch()
    var log: [SketchChange] = []
    s.observe { log.append($0) }
    let id = s.insert(record(0), brushGuid: ink)
    s.setActive([id], false)
    s.setActive([id], false)  // no duplicate notification
    s.remove([id])
    XCTAssertEqual(log, [.strokesAdded([id]), .strokesActivated([id], active: false), .strokesRemoved([id])])
  }
}
