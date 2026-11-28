// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// The finish pass on the app side: sound and taper settings (defaults, memory, reaching the renderer), Reduce Motion
// reaching the palette, the draw-in staying out of scripted runs, and the brush warm-up order.

import BrushKit
import PlumeInput
import PlumeUI
import UIKit
import XCTest
@testable import CreativityGym

@MainActor
final class FinishSettingsTests: XCTestCase {
  private func suite() -> UserDefaults {
    let name = "plume.tests.finish.\(UUID().uuidString)"
    let store = UserDefaults(suiteName: name)!
    addTeardownBlock { store.removePersistentDomain(forName: name) }
    return store
  }

  func testSoundAndTaperAreOnByDefaultAndTaperReachesTheRenderer() {
    let model = AppModel(defaults: suite())
    XCTAssertTrue(model.soundEffects)
    XCTAssertTrue(model.strokeTaper)
    XCTAssertTrue(model.session.soundEnabled)
    XCTAssertEqual(model.session.paintSettings.value.taper, .soft)
  }

  func testTurningThemOffIsRememberedAndReachesTheRenderer() {
    let defaults = suite()
    let model = AppModel(defaults: defaults)
    model.setSoundEffects(false)
    model.setStrokeTaper(false)
    XCTAssertFalse(model.session.soundEnabled)
    XCTAssertEqual(model.session.paintSettings.value.taper, .off, "constant width, as Tilt Brush")
    // The next launch starts the way it was left.
    let next = AppModel(defaults: defaults)
    XCTAssertFalse(next.soundEffects)
    XCTAssertFalse(next.strokeTaper)
    XCTAssertEqual(next.session.paintSettings.value.taper, .off)
    next.setStrokeTaper(true)
    XCTAssertEqual(next.session.paintSettings.value.taper, .soft)
  }

  func testTheTaperSurvivesAChangeOfBrushAndColour() throws {
    let model = AppModel(defaults: suite())
    let marker = try XCTUnwrap(model.brushes.first { $0.name == "Marker" })
    model.selectBrush(marker.guid)
    model.setColor(SIMD4(1, 0.25, 0.25, 1))
    XCTAssertEqual(model.session.paintSettings.value.taper, .soft)
  }

  func testReduceMotionIsPublishedToThePalette() {
    let model = AppModel(defaults: suite())
    model.publishPalette()
    XCTAssertEqual(model.paletteHost.model.value.reduceMotion, UIAccessibility.isReduceMotionEnabled)
  }

  func testScriptedRunsNeverDrawASketchInOverTime() {
    // Under XCTest the run is automated: simulator screenshots expect the whole painting at once.
    XCTAssertTrue(AppModel.isAutomatedRun)
    let model = AppModel(defaults: suite())
    XCTAssertFalse(model.session.shouldRevealOnOpen)
  }

  func testTheHeldBrushIsWarmedFirstAndEveryPaintableBrushIsListedOnce() throws {
    let model = AppModel(defaults: suite())
    let order = model.session.prewarmOrder
    XCTAssertEqual(order.first, model.selectedBrush)
    XCTAssertEqual(Set(order).count, order.count, "no brush twice")
    XCTAssertEqual(Set(order), Set(model.brushes.filter(model.isPaintable).map(\.guid)))
    // Picking another brush puts it first.
    let other = try XCTUnwrap(model.brushes.first { $0.guid != model.selectedBrush && model.isPaintable($0) })
    model.selectBrush(other.guid)
    XCTAssertEqual(model.session.prewarmOrder.first, other.guid)
    XCTAssertEqual(model.session.warmedBrush, other.guid)
  }

  func testTheStudioAccentFollowsThePaintAndFallsBackForGreys() {
    // Red paint: a red-ish accent; white paint: the usual blue.
    let red = PaletteAccent.color(forBrushHSV: PaletteColor.hsv(fromRGB: SIMD3(1, 0.25, 0.25)))
    XCTAssertGreaterThan(red.x, red.z)
    let white = PaletteAccent.color(forBrushHSV: PaletteColor.hsv(fromRGB: SIMD3(1, 1, 1)))
    XCTAssertEqual(white, PaletteAccent.fallback)
    // And the SwiftUI side builds without trapping for every swatch.
    for swatch in Swatches.all { _ = StudioAccent.color(forBrush: swatch); _ = StudioAccent.partner(forBrush: swatch) }
  }
}
