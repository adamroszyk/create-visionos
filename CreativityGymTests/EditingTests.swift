// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// Select, move, duplicate, delete and layers through the app model (room-and-sharing plan B1, B2), with probes as the
// render thread would send them. Geometry regeneration is checked through the document's hooks (no engine here).

import BrushKit
import PlumeMath
import PlumeRender
import PlumeUI
import SketchModel
import TiltFormat
import XCTest
@testable import CreativityGym

@MainActor
final class EditingTests: XCTestCase {
  private func stroke(_ model: AppModel, x: Float, key: UInt64) {
    let cps = (0 ..< 4).map { i in
      ControlPoint(position: Vec3(x + Float(i), 12, 5), orientation: .identity, pressure: 1, timestampMs: 50 * UInt32(i))
    }
    let record = StrokeRecord(brushIndex: 0, color: SIMD4(0.9, 0.2, 0.6, 1), brushSize: 0.5, controlPoints: cps)
    model.document.committed(StrokeCommit(key: key, record: record, brushGuid: model.selectedBrush))
  }

  private func probe(_ phase: ToolProbe.Phase, _ p: SIMD3<Float>, second: SIMD3<Float>? = nil) -> ToolProbe {
    ToolProbe(tool: .select, center: p, radius: 0.2, began: phase == .began, phase: phase, pose: .T(p), secondary: second)
  }

  func testPathSelectGrabAndCommitOneMove() async throws {
    let model = AppModel()
    stroke(model, x: 0, key: 1)
    stroke(model, x: 10, key: 2)
    model.setTool(.select)
    XCTAssertEqual(model.tool, .select)
    var posted: [SelectionSpec] = []
    model.selection.post = { posted.append($0) }

    model.handle(probe(.began, SIMD3(1, 12, 5)))
    model.handle(probe(.ended, SIMD3(1, 12, 5)))
    XCTAssertEqual(model.selection.count, 1)
    XCTAssertEqual(posted.last?.keys, [1])

    // Grab inside the box and move 1 dm up: the renderer follows the hand, nothing is committed until release.
    let remapped = expectation(description: "new geometry")
    var appended: [PackedStroke] = []
    model.document.editing.appendGeometry = { appended += $0 }
    model.document.editing.keysRemapped = { ids in model.selection.keysRemapped(ids); remapped.fulfill() }
    let undoBefore = model.document.undoStack.done.count
    model.handle(probe(.began, SIMD3(2, 12, 5)))
    model.handle(probe(.moved, SIMD3(2, 13, 5)))
    XCTAssertEqual(posted.last?.transform.translation ?? .zero, SIMD3(0, 1, 0))
    XCTAssertEqual(model.document.undoStack.done.count, undoBefore)
    model.handle(probe(.ended, SIMD3(2, 13, 5)))
    XCTAssertEqual(model.document.undoStack.done.count, undoBefore + 1, "one undo step per grab")
    XCTAssertEqual(model.document.undoStack.undoActionName, "Move")
    let moved = try XCTUnwrap(model.document.sketch.activeStrokes.first { $0.record.controlPoints[0].position.x < 5 })
    XCTAssertEqual(moved.record.controlPoints[0].position.y, 13, accuracy: 1e-4)
    XCTAssertEqual(posted.last?.transform.translation ?? .zero, SIMD3(0, 1, 0), "old drawing moved until the new arrives")

    await fulfillment(of: [remapped], timeout: 10)
    XCTAssertFalse(appended.isEmpty)
    let newKey = try XCTUnwrap(model.document.renderKey(for: moved.id))
    XCTAssertGreaterThanOrEqual(newKey, SketchLoader.regeneratedKeyBase)
    XCTAssertEqual(posted.last?.keys, [newKey])
    XCTAssertTrue(posted.last?.transform.isApproximately(.identity) ?? false)
    // The eraser finds the stroke where it now is.
    model.setTool(.erase)
    model.handle(ToolProbe(tool: .erase, center: SIMD3(1, 13, 5), radius: 0.2, began: true))
    XCTAssertEqual(model.document.strokeCount, 1)
  }

  func testPinchOnEmptySpaceClearsAndPaletteActions() {
    let model = AppModel()
    stroke(model, x: 0, key: 1)
    stroke(model, x: 10, key: 2)
    model.apply(.selectAll)
    XCTAssertEqual(model.tool, .select)
    XCTAssertEqual(model.selection.count, 2)
    model.handle(probe(.began, SIMD3(50, 50, 50)))
    model.handle(probe(.ended, SIMD3(50, 50, 50)))
    XCTAssertTrue(model.selection.isEmpty)

    model.apply(.selectAll)
    model.apply(.duplicateSelection)
    XCTAssertEqual(model.document.strokeCount, 4)
    XCTAssertEqual(model.selection.count, 2, "the copies are selected")
    model.apply(.deleteSelection)
    XCTAssertEqual(model.document.strokeCount, 2)
    XCTAssertTrue(model.selection.isEmpty)
    model.apply(.undo)
    XCTAssertEqual(model.document.strokeCount, 4)
  }

  func testLayersFromThePalette() {
    let model = AppModel()
    stroke(model, x: 0, key: 1)
    model.document.addLayer(name: "Sky")
    XCTAssertEqual(model.paletteLayerState.name, "Sky")
    XCTAssertEqual(model.paletteHost.model.value.layer.index, 1, "the palette shows the new active layer")
    stroke(model, x: 10, key: 2)
    XCTAssertEqual(model.document.sketch.activeStrokes.last?.layer, 1, "new strokes go to the active layer")

    var hidden: [UInt64] = []
    model.document.onVisibilityChange = { keys, visible in if !visible { hidden += keys } }
    model.apply(.toggleLayerVisible)
    XCTAssertEqual(hidden, [2])
    XCTAssertFalse(model.paletteLayerState.visible)
    // Erasing on a hidden layer does nothing.
    model.handle(ToolProbe(tool: .erase, center: SIMD3(11, 12, 5), radius: 0.2, began: true))
    XCTAssertEqual(model.document.strokeCount, 2)
    model.apply(.stepLayer(.previous))
    XCTAssertEqual(model.document.sketch.activeLayer, 0)
    model.apply(.selectAll)
    XCTAssertEqual(model.selection.count, 1, "hidden strokes are never selected")
  }
}
