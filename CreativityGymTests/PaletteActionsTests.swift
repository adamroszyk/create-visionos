// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.

import BrushKit
import PlumeMath
import PlumeRender
import PlumeUI
import TiltFormat
import XCTest
@testable import CreativityGym

/// What the hand palette does to the app model, and what the model tells it (input-ui-tools-spec 4.8).
@MainActor
final class PaletteActionsTests: XCTestCase {
  func testPublishedStateMirrorsTheModel() throws {
    let model = AppModel()
    let state = model.paletteHost.model.value
    XCTAssertEqual(state.selectedBrush, model.selectedBrush)
    XCTAssertEqual(state.color, model.color)
    XCTAssertEqual(state.size01, Float(model.size01), accuracy: 1e-6)
    XCTAssertFalse(state.brushes.isEmpty)
    XCTAssertTrue(state.brushes.allSatisfy { b in model.brushes.contains { $0.guid == b.guid && model.isPaintable($0) } },
                  "only brushes that can paint are on the palette")
    XCTAssertFalse(state.canUndo)
    XCTAssertFalse(state.unavailable.contains(.setTool(.erase)), "the eraser works")
    XCTAssertFalse(state.unavailable.contains(.toggleMirror), "so does the mirror")
    XCTAssertEqual(state.environments.count, model.environments.presets.count, "every scene is on the Scene page")
    XCTAssertEqual(state.selectedEnvironment, model.environments.selected)
    XCTAssertEqual(state.swatches, model.recentColors)
    XCTAssertEqual(state.alwaysShown, model.paletteAlwaysShown)
    XCTAssertFalse(state.unavailable.contains(.setTool(.paint)), "Paint is the current tool and stays enabled")
    XCTAssertTrue(state.enabled)
  }

  func testSelectingABrushOnThePaletteChangesTheModelAndRepublishes() throws {
    let model = AppModel()
    let marker = try XCTUnwrap(model.brushes.first { $0.name == "Marker" })
    model.apply(.selectBrush(marker.guid))
    XCTAssertEqual(model.selectedBrush, marker.guid)
    XCTAssertEqual(model.paletteHost.model.value.selectedBrush, marker.guid)
    XCTAssertEqual(model.session.paintSettings.value.brush, marker.guid)
  }

  func testSizeAndColourFromThePalette() {
    let model = AppModel()
    model.apply(.setSize01(0.8))
    XCTAssertEqual(model.size01, 0.8, accuracy: 1e-5)
    XCTAssertEqual(model.paletteHost.model.value.size01, 0.8, accuracy: 1e-5)
    model.apply(.setColor(SIMD4(255, 0, 0, 255)))
    XCTAssertGreaterThan(model.color.x, 0.9, "a saturated red, within the brush's colour limits")
    model.apply(.pickSwatch(1))
    XCTAssertEqual(model.color, model.colorLimits.constrainPicked(Swatches.all[1]))
    model.apply(.stepSize(1))
    XCTAssertEqual(model.size01, 0.85, accuracy: 1e-5)
  }

  func testUndoAndRedoFromThePaletteAndTheirAvailability() throws {
    let model = AppModel()
    XCTAssertFalse(model.paletteHost.model.value.canUndo)
    // A finished stroke arrives from the render thread.
    let cps = (0 ..< 8).map { i in
      ControlPoint(position: Vec3(0, 12 + 0.8 * Float(i), 5), orientation: .identity, pressure: 1, timestampMs: 50 * UInt32(i))
    }
    var record = StrokeRecord(brushIndex: 0, color: SIMD4(1, 0, 0, 1), brushSize: 0.5, controlPoints: cps)
    record.brushScale = 1
    let guid = model.selectedBrush
    model.document.committed(StrokeCommit(key: 1, record: record, brushGuid: guid))
    XCTAssertTrue(model.paletteHost.model.value.canUndo, "the palette's Undo lights up")
    model.apply(.undo)
    XCTAssertEqual(model.document.strokeCount, 0)
    XCTAssertTrue(model.paletteHost.model.value.canRedo)
    model.apply(.redo)
    XCTAssertEqual(model.document.strokeCount, 1)
  }

  func testPaintTriggerAndPaletteSwitchesReachTheRenderThread() {
    let model = AppModel()
    XCTAssertEqual(model.session.paintSettings.value.paintTrigger, .handTracking, "settings default until applied")
    model.applyPaintSettings()
    XCTAssertEqual(model.session.paintSettings.value.paintTrigger, .systemConfirmed, "the app default")
    model.paintTrigger = .handTracking
    model.applyPaintSettings()
    XCTAssertEqual(model.session.paintSettings.value.paintTrigger, .handTracking)
    model.paletteEnabled = false
    model.publishPalette()
    XCTAssertFalse(model.paletteHost.model.value.enabled)
  }

  func testToolsAndTogglesFromThePaletteReachTheRenderThread() {
    let model = AppModel()
    let before = model.size01
    model.apply(.setTool(.erase))
    XCTAssertEqual(model.tool, .erase)
    XCTAssertEqual(model.session.paintSettings.value.tool, .erase)
    XCTAssertEqual(model.paletteHost.model.value.tool, .erase)
    model.apply(.setTool(.straightEdge))
    XCTAssertTrue(model.straightEdge)
    XCTAssertEqual(model.tool, .paint, "a straight line is painted: the brush is back in hand")
    model.apply(.toggleMirror)
    XCTAssertTrue(model.session.paintSettings.value.mirror)
    let placement = model.session.paintSettings.value.mirrorPlacement
    model.apply(.toggleMirror)
    model.apply(.toggleMirror)
    XCTAssertGreaterThan(model.session.paintSettings.value.mirrorPlacement, placement, "turning it on again brings it back in front")
    model.apply(.setImmersion(.environment))
    XCTAssertEqual(model.immersion, .full)
    XCTAssertTrue(model.paletteHost.model.value.immersive)
    model.apply(.setImmersion(.passthrough))
    XCTAssertEqual(model.immersion, .mixed)
    for action: PaletteAction in [.recenter, .exitPainting, .save] { model.apply(action) }
    XCTAssertEqual(model.size01, before)
  }

  func testRecentColoursFollowTheStrokes() {
    let model = AppModel()
    var record = StrokeRecord(brushIndex: 0, color: SIMD4(0.1, 0.7, 0.3, 1), brushSize: 0.5, controlPoints: [
      ControlPoint(position: Vec3(0, 12, 5), orientation: .identity, pressure: 1, timestampMs: 0),
      ControlPoint(position: Vec3(0, 13, 5), orientation: .identity, pressure: 1, timestampMs: 50),
    ])
    record.brushScale = 1
    model.noteColorUsed(record.color)
    XCTAssertEqual(model.recentColors.first, SIMD4(0.1, 0.7, 0.3, 1))
    XCTAssertEqual(model.paletteHost.model.value.swatches.first, SIMD4(0.1, 0.7, 0.3, 1))
    XCTAssertEqual(model.recentColors.count, Swatches.all.count)
    model.noteColorUsed(Swatches.all[3])
    model.noteColorUsed(record.color)
    XCTAssertEqual(model.recentColors.filter { $0 == record.color }.count, 1, "no duplicates")
  }

  func testEraserAndDropperProbes() {
    let model = AppModel()
    let cps = (0 ..< 4).map { i in
      ControlPoint(position: Vec3(Float(i), 12, 5), orientation: .identity, pressure: 1, timestampMs: 50 * UInt32(i))
    }
    var record = StrokeRecord(brushIndex: 0, color: SIMD4(0.9, 0.2, 0.6, 1), brushSize: 0.5, controlPoints: cps)
    record.brushScale = 1
    model.document.committed(StrokeCommit(key: 1, record: record, brushGuid: model.selectedBrush))
    model.setTool(.dropper)
    model.handle(ToolProbe(tool: .dropper, center: SIMD3(1.5, 12.1, 5), radius: 0.2, began: true))
    XCTAssertEqual(model.tool, .paint, "the dropper hands the brush back")
    XCTAssertEqual(model.color, model.colorLimits.constrainPicked(record.color))
    model.handle(ToolProbe(tool: .erase, center: SIMD3(9, 12, 5), radius: 0.2, began: true))
    XCTAssertEqual(model.document.strokeCount, 1, "nothing there")
    model.handle(ToolProbe(tool: .erase, center: SIMD3(2, 12.1, 5), radius: 0.2, began: true))
    XCTAssertEqual(model.document.strokeCount, 0)
    model.apply(.undo)
    XCTAssertEqual(model.document.strokeCount, 1, "erasing is undoable")
  }
}
