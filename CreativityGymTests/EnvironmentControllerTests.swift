// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// The scene picker's model (Environments.swift): the 12 Tilt Brush environments, an undoable choice that
// is saved in the sketch and reaches the render session, adopting the environment of an opened sketch,
// and the return to Standard on a new canvas.

import BrushKit
import XCTest
@testable import CreativityGym

@MainActor
final class EnvironmentControllerTests: XCTestCase {
  private func makeModel() -> AppModel {
    let suite = "plume.tests.\(UUID().uuidString)"
    let store = UserDefaults(suiteName: suite)!
    addTeardownBlock { store.removePersistentDomain(forName: suite) }
    return AppModel(defaults: store)
  }

  private func guid(_ model: AppModel, _ name: String) throws -> UUID {
    try XCTUnwrap(model.environments.presets.first { $0.name == name }, name).guid
  }

  func testStartsInStandardWithTheTwelveSceneIcons() throws {
    let model = makeModel()
    let env = model.environments
    XCTAssertEqual(env.presets.count, 12)
    XCTAssertEqual(env.selected, EnvironmentCatalog.standardGuid)
    XCTAssertEqual(model.session.environmentSelection?.preset.name, "Standard", "the renderer starts in the same scene")
    XCTAssertTrue(env.hasRoomProps(try XCTUnwrap(env.presets.first { $0.name == "DressForm" })))
    XCTAssertFalse(env.hasRoomProps(try XCTUnwrap(env.presets.first { $0.name == "Standard" })))
    for name in ["Pedestal", "Snowman", "Space"] {
      XCTAssertTrue(env.hasRoomProps(try XCTUnwrap(env.presets.first { $0.name == name })), "\(name) has props for passthrough")
    }
    // The picker icons ship in the app bundle (Resources/Environments/Icons).
    let bundle = Bundle(for: AppModel.self)
    for preset in env.presets {
      XCTAssertNotNil(env.icon(for: preset, in: bundle), "icon for \(preset.name)")
    }
  }

  func testChoosingASceneIsOneUndoStepSavedInTheSketchAndShownByTheRenderer() throws {
    let model = makeModel()
    let dress = try guid(model, "DressForm")
    XCTAssertFalse(model.document.canUndo)

    model.environments.choose(dress)
    XCTAssertEqual(model.environments.selected, dress)
    XCTAssertEqual(model.document.sketch.metadata.environmentPreset, dress, "saved in the .tilt metadata")
    XCTAssertEqual(model.session.environmentSelection?.preset.name, "DressForm")
    XCTAssertTrue(model.document.canUndo)

    model.document.undo()
    XCTAssertEqual(model.environments.selected, EnvironmentCatalog.standardGuid)
    XCTAssertEqual(model.session.environmentSelection?.preset.name, "Standard")
    model.document.redo()
    XCTAssertEqual(model.environments.selected, dress)
    XCTAssertEqual(model.session.environmentSelection?.preset.name, "DressForm")
  }

  func testChoosingTheShownOrAnUnselectableSceneDoesNothing() throws {
    let model = makeModel()
    model.environments.choose(EnvironmentCatalog.standardGuid)
    XCTAssertFalse(model.document.canUndo, "already in Standard")
    model.environments.choose(UUID())
    XCTAssertEqual(model.environments.selected, EnvironmentCatalog.standardGuid)
    let hot = try XCTUnwrap(try EnvironmentCatalog.bundled().first { $0.name == "Hot" })
    model.environments.choose(hot.guid)
    XCTAssertEqual(model.environments.selected, EnvironmentCatalog.standardGuid, "Hot is in no manifest")
    XCTAssertFalse(model.document.canUndo)
  }

  func testLaunchArgumentNamesWork() throws {
    let model = makeModel()
    XCTAssertFalse(model.environments.choose(named: "Nowhere"))
    XCTAssertTrue(model.environments.choose(named: "Dress Form"))
    XCTAssertEqual(model.session.environmentSelection?.preset.name, "DressForm")
    XCTAssertTrue(model.environments.choose(named: "Pedestal"))
    XCTAssertEqual(model.session.environmentSelection?.preset.name, "Pedestal")
  }

  func testOpeningASketchAdoptsItsEnvironmentWithoutAFade() throws {
    let model = makeModel()
    let blue = try guid(model, "PinkLemonade")
    // `finishOpen` loads the document, then calls `adopt()`: stand in for a file that names this scene.
    model.document.sketch.metadata.environmentPreset = blue
    model.environments.adopt()
    XCTAssertEqual(model.environments.selected, blue)
    XCTAssertEqual(model.session.environmentSelection?.instant, true)

    // A file naming a scene we do not offer keeps the current one (SaveLoadScript.cs "Unknown preset").
    model.document.sketch.metadata.environmentPreset = UUID()
    model.environments.adopt()
    XCTAssertEqual(model.environments.selected, blue)
  }

  func testNewCanvasReturnsToStandardAndForgetsTheUndoStep() throws {
    let model = makeModel()
    model.environments.choose(try guid(model, "Pedestal"))
    model.newCanvas()
    XCTAssertEqual(model.environments.selected, EnvironmentCatalog.standardGuid)
    XCTAssertEqual(model.session.environmentSelection?.preset.name, "Standard")
    XCTAssertFalse(model.document.canUndo)
    // The fresh sketch is observed too: choosing again after a reset still works and undoes.
    model.environments.choose(try guid(model, "DressForm"))
    XCTAssertEqual(model.session.environmentSelection?.preset.name, "DressForm")
    model.document.undo()
    XCTAssertEqual(model.environments.selected, EnvironmentCatalog.standardGuid)
  }
}
