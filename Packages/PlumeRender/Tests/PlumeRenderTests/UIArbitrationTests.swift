// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// "UI pinches never paint", through the real stroke controller and engine: scripted hands pinch and draw, and
// pinch events (the layer's, the Studio window's, the palette's claim) decide whether a stroke starts.

import BrushKit
import PlumeInput
import PlumeMath
import PlumeUI
import XCTest
@testable import PlumeRender

final class UIArbitrationTests: XCTestCase {
  /// The scripted circle starts pinching at 0.3 s = frame 27 (90 Hz).
  static let pinchFrame = 27

  func layerPinch(_ phase: UISignal.Phase = .began) -> UISignal { UISignal(source: .layer, phase: phase, chirality: .right) }
  func windowPinch() -> UISignal { UISignal(source: .window, phase: .began, chirality: .right) }

  /// Renders `total` frames, posting each frame's signals first.
  func run(_ rig: PaintRig, frames total: Int, signals: [Int: [UISignal]] = [:]) {
    for i in 0 ..< total {
      for s in signals[i] ?? [] { rig.controller.uiSignals.post(s) }
      rig.engine.renderOnce(on: rig.provider)
    }
    let cb = rig.engine.renderDevice.queue.makeCommandBuffer()!
    cb.commit(); cb.waitUntilCompleted()
  }

  func makeRig(_ trigger: PinchArbiter.Trigger, hands: HandSource = PaintDemo.circleHands()) throws -> PaintRig {
    try PaintRig(hands: hands, size: 0.1) { $0.paintTrigger = trigger }
  }

  // MARK: Trigger

  func testASystemConfirmedPinchPaintsAndStartsWhereTheFingersClosed() throws {
    let rig = try makeRig(.systemConfirmed)
    // The system reports the pinch 5 frames (55 ms) after the hand pinch engaged.
    run(rig, frames: 200, signals: [Self.pinchFrame + 5: [layerPinch()]])
    let commit = try XCTUnwrap(rig.commits.all.first, "the confirmed pinch painted")
    XCTAssertEqual(rig.commits.all.count, 1)
    // The stroke reaches back to the moment the pinch engaged (0.3 s), not to the confirmation (0.355 s).
    let first = try XCTUnwrap(commit.record.controlPoints.first)
    XCTAssertEqual(Double(first.timestampMs), 300, accuracy: 25, "no geometry lost to the confirmation delay")
    XCTAssertEqual(rig.controller.status.uiCounters.painted, 1)
    XCTAssertEqual(rig.controller.status.uiCounters.lastConfirmLag!, 0.055, accuracy: 0.02)
  }

  func testAPinchTheSystemNeverReportedToTheCanvasDoesNotPaint() throws {
    // A pinch on a window or a system control: the hand moves exactly like a stroke, but no layer pinch exists.
    let rig = try makeRig(.systemConfirmed)
    run(rig, frames: 200)
    XCTAssertEqual(rig.commits.all.count, 0)
    XCTAssertEqual(rig.engine.stats.strokes, 0, "nothing was drawn")
    XCTAssertEqual(rig.controller.status.uiCounters.blockedNoSystemPinch, 1)
    XCTAssertEqual(rig.controller.status.uiCounters.painted, 0)
  }

  func testNothingIsDrawnWhileTheStartWaitsForTheSystem() throws {
    let rig = try makeRig(.systemConfirmed)
    run(rig, frames: Self.pinchFrame + 4)               // pinching, confirmation not here yet
    XCTAssertEqual(rig.controller.status.pinchVerdict, .pending)
    XCTAssertEqual(rig.controller.status.drawingVertices, 0)
    XCTAssertTrue(rig.controller.status.pinching)
  }

  func testAWindowPinchBeatsALayerPinchForTheSamePress() throws {
    let rig = try makeRig(.systemConfirmed)
    run(rig, frames: 200, signals: [Self.pinchFrame + 3: [windowPinch()], Self.pinchFrame + 5: [layerPinch()]])
    XCTAssertEqual(rig.commits.all.count, 0)
    XCTAssertEqual(rig.controller.status.uiCounters.blockedWindow, 1)
  }

  func testTheHandTrackingTriggerStartsAtOnceAndDropsTheStrokeIfAWindowClaimsThePinch() throws {
    let rig = try makeRig(.handTracking)
    // Stroke under way after a few frames...
    run(rig, frames: Self.pinchFrame + 4)
    XCTAssertGreaterThan(rig.controller.status.drawingVertices, 0, "hand tracking alone starts the stroke")
    // ...then the Studio window reports the pinch (0.1 s in): the stroke is dropped, unrecorded.
    for s in [windowPinch()] { rig.controller.uiSignals.post(s) }
    run(rig, frames: 200)
    XCTAssertEqual(rig.commits.all.count, 0)
    XCTAssertEqual(rig.engine.stats.strokes, 0)
    XCTAssertEqual(rig.controller.status.uiCounters.blockedWindow, 1)
  }

  func testTheHandTrackingTriggerStillPaintsWithoutAnyEvent() throws {
    let rig = try makeRig(.handTracking)
    run(rig, frames: 200)
    XCTAssertEqual(rig.commits.all.count, 1)
  }

  func testASecondStrokeNeedsItsOwnLayerPinch() throws {
    // Two pinches: 0.3 to 0.9 s and 1.3 to 1.9 s. Only the first has a layer pinch; the second is a window click.
    let hands = PaintDemo.scriptedHand(pinches: [0.3 ... 0.9, 1.3 ... 1.9]) { t in
      Vec3(0.1 * Float(sin(t * 3)), 1.35 + 0.1 * Float(cos(t * 3)), -0.5)
    }
    let rig = try makeRig(.systemConfirmed, hands: hands)
    run(rig, frames: 200, signals: [Self.pinchFrame + 3: [layerPinch()]])
    XCTAssertEqual(rig.commits.all.count, 1)
    XCTAssertEqual(rig.controller.status.uiCounters.blockedNoSystemPinch, 1)
  }

  func testSystemConfirmedPaintingNoLongerNeedsTheHandRaisedInFront() throws {
    // With the system confirming, the resting-hand guard is not needed: a confirmed pinch low in front paints.
    let low = PaintDemo.circleHands(center: Vec3(0, 0.55, -0.2))
    let rig = try makeRig(.systemConfirmed, hands: low)
    run(rig, frames: 200, signals: [Self.pinchFrame + 4: [layerPinch()]])
    XCTAssertEqual(rig.commits.all.count, 1)
  }

  // MARK: Palette claim

  /// A hand UI that claims every pinch.
  final class ClaimingUI: HandUILayer {
    var claims = true
    func updateHandUI(_ input: PaletteFrameInput) -> PaletteFrameOutput {
      var out = PaletteFrameOutput()
      out.claimsPinch = claims
      out.signals = input.signals
      return out
    }
  }

  func testAPinchThePaletteClaimsNeverPaintsEvenWithALayerPinch() throws {
    for trigger in [PinchArbiter.Trigger.systemConfirmed, .handTracking] {
      let rig = try makeRig(trigger)
      rig.controller.handUI = ClaimingUI()
      run(rig, frames: 200, signals: [Self.pinchFrame + 3: [layerPinch()]])
      XCTAssertEqual(rig.commits.all.count, 0, "\(trigger)")
      XCTAssertEqual(rig.controller.status.uiCounters.blockedPalette, 1, "\(trigger)")
    }
  }

  func testPaintingResumesWhenThePaletteReleasesItsClaim() throws {
    let rig = try makeRig(.handTracking)
    let ui = ClaimingUI()
    ui.claims = false
    rig.controller.handUI = ui
    run(rig, frames: 200)
    XCTAssertEqual(rig.commits.all.count, 1)
  }

  // MARK: The palette end to end

  /// Left hand raised (palette), right hand hovering a brush button and pinching it: the pinch clicks the button
  /// and paints nothing, in both triggers.
  func testPinchingABrushButtonSelectsItAndLeavesNoStroke() throws {
    for trigger in [PinchArbiter.Trigger.systemConfirmed, .handTracking] {
      let catalog = try BrushCatalog.bundled()
      let brushes = catalog.pickerBrushes
      var model = PaletteModelState()
      model.brushes = brushes.map { PaletteBrush(guid: $0.guid, name: $0.displayName) }
      model.selectedBrush = brushes.first?.guid
      let modelBox = PaletteModelBox(model)

      // Where the palette will sit: the same anchor maths the palette uses, for the same static hand and head.
      let head = HeadPose(position: Vec3(0, 1.5, 0), forward: Vec3(0, 0, -1))
      let leftFrame = HandFixtures.Frame(wrist: Vec3(-0.12, 1.2, -0.32), along: Vec3(0.25, 0.15, -1), lateral: Vec3(0, 1, 0))
      let left = HandFixtures.canonical(.left, frame: leftFrame)
      let anchor = PaletteAnchor(tuning: PaletteTuning())
      let panel = anchor.targetPose(hand: try XCTUnwrap(PaletteHandFrame(left)), head: head)
      var probe = PaletteSystem()
      probe.setModel(model)
      let target = try XCTUnwrap(probe.layout.controls.first {
        if case .selectBrush(let g)? = $0.action { return g == brushes[1].guid }; return false
      })
      // The fixture's index fingertip sits 2 cm along `lateral` from the point `scriptedHand` is told to follow.
      let hoverPoint = panel.multiplyPoint(Vec3(target.rect.center.x, target.rect.center.y, 0.03)) - Vec3(0, 0.02, 0)

      // Right hand: hovers the button from 0.6 s, pinches from 1.0 to 1.4 s.
      let rightHand = PaintDemo.scriptedHand(pinches: [1.0 ... 1.4]) { _ in hoverPoint }
      let hands = ScriptedHandSource { t in
        HandPoses(left: left, right: rightHand.poses(at: t).right)
      }
      let rig = try PaintRig(hands: hands, size: 0.1) { $0.paintTrigger = trigger }
      let surface = PaletteSurfaceBox()
      let palette = HandPalette(model: modelBox, surface: surface)
      let actions = Recorded<PaletteAction>()
      palette.onActions = { actions.add($0) }
      rig.controller.handUI = palette
      rig.engine.inbox.post(.setPaletteSource(palette))

      // The system reports the pinch to the canvas too (a gaze pinch somewhere): with the palette's claim in
      // place it must still not paint.
      run(rig, frames: 200, signals: [Int(1.0 * 90) + 4: [layerPinch()]])

      XCTAssertEqual(actions.all, [.selectBrush(brushes[1].guid)], "\(trigger): the button was clicked")
      XCTAssertEqual(rig.commits.all.count, 0, "\(trigger): and nothing was painted")
      XCTAssertEqual(rig.engine.stats.strokes, 0, "\(trigger)")
      XCTAssertGreaterThanOrEqual(rig.controller.status.uiCounters.blockedPalette, 1, "\(trigger)")
    }
  }

  func testPaintingWithTheRightHandAwayFromThePaletteStillWorksWhileItIsShowing() throws {
    let catalog = try BrushCatalog.bundled()
    var model = PaletteModelState()
    model.brushes = catalog.pickerBrushes.map { PaletteBrush(guid: $0.guid, name: $0.displayName) }
    let leftFrame = HandFixtures.Frame(wrist: Vec3(-0.12, 1.2, -0.32), along: Vec3(0.25, 0.15, -1), lateral: Vec3(0, 1, 0))
    let left = HandFixtures.canonical(.left, frame: leftFrame)
    // A circle 25 cm to the right of the palette hand, at arm's length.
    let circle = PaintDemo.circleHands(center: Vec3(0.30, 1.35, -0.55), radius: 0.10)
    let hands = ScriptedHandSource { t in HandPoses(left: left, right: circle.poses(at: t).right) }
    let rig = try PaintRig(hands: hands, size: 0.1) { $0.paintTrigger = .handTracking }
    let palette = HandPalette(model: PaletteModelBox(model), surface: PaletteSurfaceBox())
    rig.controller.handUI = palette
    rig.engine.inbox.post(.setPaletteSource(palette))
    run(rig, frames: 200)
    XCTAssertEqual(palette.status.phase, .visible, "the palette is up")
    XCTAssertEqual(rig.commits.all.count, 1, "strokes elsewhere are not blocked by it")
  }
}

/// Thread-safe list for callbacks.
final class Recorded<T>: @unchecked Sendable {
  private let lock = NSLock()
  private var items: [T] = []
  func add(_ new: [T]) { lock.lock(); items += new; lock.unlock() }
  var all: [T] { lock.lock(); defer { lock.unlock() }; return items }
}
