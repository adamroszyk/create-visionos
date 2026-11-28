// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// End-to-end painting without a headset: a scripted hand pinches and draws a circle in the air;
// the stroke controller turns it into brush geometry, the engine draws it, and we read the pixels.

import BrushKit
import Metal
import PlumeInput
import PlumeMath
import XCTest
@testable import PlumeRender

final class PaintingTests: XCTestCase {
  private struct Rig {
    let engine: RenderEngine
    let provider: OffscreenViewProvider
    let controller: StrokeController
    let settings: PaintSettingsBox
    let commits: Commits
  }

  private final class Commits: @unchecked Sendable {
    private let lock = NSLock()
    private var items: [StrokeCommit] = []
    func add(_ c: StrokeCommit) { lock.lock(); items.append(c); lock.unlock() }
    var all: [StrokeCommit] { lock.lock(); defer { lock.unlock() }; return items }
  }

  private func makeRig(hands: HandSource, brushName: String = "Marker", color: SIMD4<Float> = SIMD4(1, 0.15, 0.15, 1),
                       size: Float = 0.4) throws -> Rig {
    let catalog = try BrushCatalog.bundled()
    let brush = try XCTUnwrap(catalog.descriptor(named: brushName), "brush \(brushName)")
    var s = PaintSettings(brush: brush.guid, color: color, size: size)
    s.paintingEnabled = true
    let box = PaintSettingsBox(s)
    var rs = RenderSettings()
    rs.immersion = .full
    rs.placement = .worldOrigin
    let rd = try RenderDevice()
    let engine = RenderEngine(renderDevice: rd, settings: rs)
    let controller = StrokeController(catalog: catalog, hands: hands, settings: box)
    let commits = Commits()
    controller.onStrokeCommitted = { commits.add($0) }
    engine.inbox.post(.resetSketch(boundsMin: .zero, boundsMax: .zero))
    engine.inbox.post(.setPlacement(.worldOrigin))
    engine.inbox.post(.setLiveStrokeSource(controller))
    let provider = OffscreenViewProvider(device: rd.device, width: 400, height: 400)
    return Rig(engine: engine, provider: provider, controller: controller, settings: box, commits: commits)
  }

  private func run(_ rig: Rig, seconds: Double) {
    let frames = Int(seconds * 90)
    for _ in 0 ..< frames { rig.engine.renderOnce(on: rig.provider) }
    let cb = rig.engine.renderDevice.queue.makeCommandBuffer()!
    cb.commit(); cb.waitUntilCompleted()
  }

  /// Pixel (BGRA) at x, y.
  private func pixel(_ rig: Rig, _ x: Int, _ y: Int) -> (r: Int, g: Int, b: Int) {
    let px = rig.provider.rawBytes()
    let i = (y * rig.provider.colorTexture.width + x) * 4
    return (Int(px[i + 2]), Int(px[i + 1]), Int(px[i]))
  }

  /// Most "red" pixel in a small window around (x, y): robust to the ring's exact position.
  private func maxRed(_ rig: Rig, around x: Int, _ y: Int, radius: Int = 10) -> Int {
    let px = rig.provider.rawBytes()
    let w = rig.provider.colorTexture.width
    var best = 0
    for yy in max(0, y - radius) ... min(rig.provider.colorTexture.height - 1, y + radius) {
      for xx in max(0, x - radius) ... min(w - 1, x + radius) {
        let i = (yy * w + xx) * 4
        best = max(best, Int(px[i + 2]) - max(Int(px[i + 1]), Int(px[i])))
      }
    }
    return best
  }

  // Head at (0, 1.5, 0), 90 degree FOV, 400 px. A point (x, y, z=-d) projects to
  // (200 + x/d * 200, 200 + (1.5 - y)/d * 200). The demo ring is at z ~ -0.515, centre (0.02, 1.35).
  private let ringCenterPx = (x: 208, y: 258)
  private let ringRightPx = (x: 266, y: 258)   // ring point at angle 0 (+0.15 m in x): where the hand rests
  private let ringLeftPx = (x: 150, y: 258)    // ring point at angle pi: no cursor there afterwards

  func testPinchDrawsACircleAndCommitsOneStroke() throws {
    let rig = try makeRig(hands: PaintDemo.circleHands())
    run(rig, seconds: 2.2)
    let commits = rig.commits.all
    XCTAssertEqual(commits.count, 1, "one pinch = one stroke")
    XCTAssertEqual(rig.engine.stats.strokes, 1)
    let c = try XCTUnwrap(commits.first)
    XCTAssertGreaterThan(c.record.controlPoints.count, 10)
    XCTAssertEqual(c.record.brushScale, 1, accuracy: 1e-3, "world-origin canvas has unit brush scale")
    XCTAssertEqual(c.record.color, SIMD4<Float>(1, 0.15, 0.15, 1))
    // The stroke is where the hand went: red on the ring, empty inside it.
    XCTAssertGreaterThan(maxRed(rig, around: ringRightPx.x, ringRightPx.y), 80, "ring should be red")
    XCTAssertLessThan(maxRed(rig, around: ringCenterPx.x, ringCenterPx.y, radius: 6), 40, "inside the ring is empty")
  }

  func testCommittedGeometryEqualsRegeneratedGeometry() throws {
    // A saved stroke must reload to exactly what was drawn: regenerate from the control points and
    // compare the vertex counts, the indices and the vertex data (not only the counts).
    let rig = try PaintRig(hands: PaintDemo.circleHands(), size: 0.4)
    rig.run(seconds: 2.2)
    let c = try XCTUnwrap(rig.commits.all.first)
    let regenerated = try rig.regenerated(c)
    XCTAssertGreaterThan(regenerated.vertexCount, 0)
    XCTAssertEqual(regenerated.vertexCount, rig.engine.stats.vertices, "reload must reproduce the live vertex count")
    assertSameGeometry(try XCTUnwrap(rig.recorder.packed.first), regenerated, "Marker circle")
  }

  func testUndoHidesTheStrokeAndRedoBringsItBack() throws {
    let rig = try makeRig(hands: PaintDemo.circleHands())
    run(rig, seconds: 2.2)
    let key = try XCTUnwrap(rig.commits.all.first).key
    XCTAssertGreaterThan(maxRed(rig, around: ringLeftPx.x, ringLeftPx.y), 80)

    rig.engine.inbox.post(.setStrokesVisible([key], false))
    run(rig, seconds: 0.05)
    XCTAssertLessThan(maxRed(rig, around: ringLeftPx.x, ringLeftPx.y), 40, "undo removes the stroke")

    rig.engine.inbox.post(.setStrokesVisible([key], true))
    run(rig, seconds: 0.05)
    XCTAssertGreaterThan(maxRed(rig, around: ringLeftPx.x, ringLeftPx.y), 80, "redo restores it")
  }

  func testOnlyTheDominantHandPaints() throws {
    // A left-hand pinch must not paint while the right hand is dominant.
    let rig = try makeRig(hands: PaintDemo.circleHands(chirality: .left))
    run(rig, seconds: 2.2)
    XCTAssertEqual(rig.commits.all.count, 0)
    rig.settings.value.dominant = .left
    // Replay with the left hand now dominant.
    let rig2 = try makeRig(hands: PaintDemo.circleHands(chirality: .left))
    rig2.settings.value.dominant = .left
    run(rig2, seconds: 2.2)
    XCTAssertEqual(rig2.commits.all.count, 1)
  }

  func testPinchWithTheHandInTheLapDoesNotPaint() throws {
    // Gaze-and-pinch UI clicks happen with the hand resting low; they must not leave strokes.
    let rig = try makeRig(hands: PaintDemo.circleHands(center: Vec3(0, 0.55, -0.2)))
    run(rig, seconds: 2.2)
    XCTAssertEqual(rig.commits.all.count, 0)
  }

  func testPaintingDisabledDrawsNothing() throws {
    let rig = try makeRig(hands: PaintDemo.circleHands())
    rig.settings.value.paintingEnabled = false
    run(rig, seconds: 2.2)
    XCTAssertEqual(rig.commits.all.count, 0)
  }

  func testCursorFollowsTheHandBeforeAnyPinch() throws {
    // Hand hovering, never pinching: no stroke, but the size ring is drawn at the tip
    // (BrushFeedbackTests covers the ring's size and orientation).
    let rig = try makeRig(hands: PaintDemo.circleHands(pinchFrom: 100, pinchTo: 101))
    run(rig, seconds: 0.1)
    XCTAssertEqual(rig.commits.all.count, 0)
    XCTAssertTrue(rig.controller.status.rightTracked)
    XCTAssertFalse(rig.controller.status.pinching)
    XCTAssertGreaterThan(maxRed(rig, around: ringRightPx.x, ringRightPx.y, radius: 14), 60, "cursor should be visible")
  }

  func testAdditiveBrushPaintsToo() throws {
    let rig = try makeRig(hands: PaintDemo.circleHands(), brushName: "Light", color: SIMD4(0.2, 0.8, 1, 1), size: 0.2)
    run(rig, seconds: 2.2)
    XCTAssertEqual(rig.commits.all.count, 1)
    XCTAssertGreaterThan(rig.engine.stats.vertices, 0)
  }
}
