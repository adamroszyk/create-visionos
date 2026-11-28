// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// Reference images (UI/ReferenceImageLayer.swift, Paint/ReferenceImageGrab.swift) on the Mac GPU: the quad lands
// where its canvas pose says, upright and unmirrored, with its opacity; strokes in front hide it; it moves with the
// canvas; and the grab places, moves and two-hand scales it.

import CoreGraphics
import Metal
import PlumeInput
import PlumeMath
import simd
import XCTest
@testable import PlumeRender

final class ReferenceImageRenderTests: XCTestCase {
  private typealias T = RenderTestSupport
  static let size = 512

  /// 64 x 64: top-left red, top-right blue, bottom half green.
  static func quadrantImage() -> CGImage {
    let w = 64, h = 64
    let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                        space: CGColorSpace(name: CGColorSpace.sRGB)!,
                        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    // CGContext's origin is bottom-left.
    ctx.setFillColor(CGColor(srgbRed: 0, green: 1, blue: 0, alpha: 1)); ctx.fill(CGRect(x: 0, y: 0, width: 64, height: 32))
    ctx.setFillColor(CGColor(srgbRed: 1, green: 0, blue: 0, alpha: 1)); ctx.fill(CGRect(x: 0, y: 32, width: 32, height: 32))
    ctx.setFillColor(CGColor(srgbRed: 0, green: 0, blue: 1, alpha: 1)); ctx.fill(CGRect(x: 32, y: 32, width: 32, height: 32))
    return ctx.makeImage()!
  }

  /// `.worldOrigin` placement on the offscreen floor: canvas (x, y, z) dm -> world (0.1 x, 0.1 y, -0.1 z).
  static let worldFromCanvas = simd_float4x4(diagonal: SIMD4(0.1, 0.1, -0.1, 1))

  /// An image facing the default offscreen head (0, 1.5, 0), `z` dm ahead, `size` dm tall.
  static func spec(z: Float, size: Float = 4, aspect: Float = 1, opacity: Float = 1, image: CGImage = quadrantImage())
    -> ReferenceImageSpec {
    // Facing the viewer: image +X to the viewer's right (world +X), +Y up, the widget's +Z away from the viewer.
    ReferenceImageSpec(id: UUID(), image: image, canvasTransform: TrTransform(translation: Vec3(0, 15, z), scale: size),
                       aspect: aspect, opacity: opacity)
  }

  func px(_ x: Float, _ y: Float, d: Float) -> (Int, Int) {
    let h = Float(Self.size) / 2
    return (Int(h + h * x / d), Int(h + h * (1.5 - y) / d))
  }

  func pixel(_ p: OffscreenViewProvider, _ xy: (Int, Int)) -> (r: Int, g: Int, b: Int, a: Int) {
    let px = p.rawBytes()
    let i = (xy.1 * p.colorTexture.width + xy.0) * 4
    return (Int(px[i + 2]), Int(px[i + 1]), Int(px[i]), Int(px[i + 3]))
  }

  private func render(_ specs: [ReferenceImageSpec], wall: Bool, immersion: ImmersionMode = .full,
                      after: ((T.Scene) -> Void)? = nil) throws -> T.Scene {
    let s = try T.render(wall ? [T.quad(brush: nil)] : [], immersion: immersion, size: Self.size)
    s.engine.inbox.post(.setReferenceImages(specs))
    after?(s)
    for _ in 0 ..< 3 { s.engine.renderOnce(on: s.provider) }
    let cb = s.rd.queue.makeCommandBuffer()!
    cb.commit(); cb.waitUntilCompleted()
    return s
  }

  // MARK: Geometry

  func testCornersFollowTheTiltBrushSizeRule() {
    // Size 4 dm tall, aspect 1.5: 0.6 m x 0.4 m around (0, 1.5, -0.5).
    let c = ReferenceImageGeometry.worldCorners(TrTransform(translation: Vec3(0, 15, 5), scale: 4), aspect: 1.5,
                                                worldFromCanvas: Self.worldFromCanvas)
    XCTAssertEqual(c[0].x, -0.3, accuracy: 1e-5); XCTAssertEqual(c[0].y, 1.7, accuracy: 1e-5)
    XCTAssertEqual(c[3].x, 0.3, accuracy: 1e-5); XCTAssertEqual(c[3].y, 1.3, accuracy: 1e-5)
    XCTAssertTrue(c.allSatisfy { abs($0.z + 0.5) < 1e-5 })
    // A negative size mirrors left and right.
    let m = ReferenceImageGeometry.worldCorners(TrTransform(translation: Vec3(0, 15, 5), scale: -4), aspect: 1.5,
                                                worldFromCanvas: Self.worldFromCanvas)
    XCTAssertEqual(m[0].x, 0.3, accuracy: 1e-5)
    XCTAssertEqual(ReferenceImageGeometry.distance(from: Vec3(0, 1.5, -0.45), toQuad: c), 0.05, accuracy: 1e-5)
    XCTAssertEqual(ReferenceImageGeometry.distance(from: Vec3(0.4, 1.5, -0.5), toQuad: c), 0.1, accuracy: 1e-5)
  }

  func testWorldFrameRoundTripsThroughCanvasTransform() {
    let t = TrTransform(translation: Vec3(1, 14, 6), rotation: simd_quatf(angle: 0.7, axis: simd_normalize(Vec3(0.2, 1, 0.1))), scale: -3)
    let f = ReferenceImageGeometry.worldFrame(t, aspect: 0.8, worldFromCanvas: Self.worldFromCanvas)
    let back = ReferenceImageGeometry.canvasTransform(centerWorld: f.center, rightWorld: f.right, upWorld: f.up,
                                                      heightWorld: f.height, mirrored: f.mirrored,
                                                      canvasFromWorld: Self.worldFromCanvas.inverse)
    let a = ReferenceImageGeometry.worldCorners(t, aspect: 0.8, worldFromCanvas: Self.worldFromCanvas)
    let b = ReferenceImageGeometry.worldCorners(back, aspect: 0.8, worldFromCanvas: Self.worldFromCanvas)
    for (p, q) in zip(a, b) { XCTAssertLessThan(simd_distance(p, q), 1e-4) }
    XCTAssertEqual(back.scale, -3, accuracy: 1e-4)
  }

  // MARK: Pixels

  func testImageAppearsUprightUnmirroredWhereItsPoseSays() throws {
    let s = try render([Self.spec(z: 5)], wall: false)
    // 0.4 m square at 0.5 m: quadrants at +-0.1 m.
    let tl = pixel(s.provider, px(-0.1, 1.6, d: 0.5)), tr = pixel(s.provider, px(0.1, 1.6, d: 0.5))
    let bottom = pixel(s.provider, px(0, 1.4, d: 0.5))
    // The target is Display P3, so pure sRGB primaries carry a little of the other channels.
    XCTAssertGreaterThan(tl.r, 200); XCTAssertGreaterThan(tl.r, tl.b + 120); XCTAssertGreaterThan(tl.r, tl.g + 120)
    XCTAssertGreaterThan(tr.b, 200); XCTAssertGreaterThan(tr.b, tr.r + 120)
    XCTAssertGreaterThan(bottom.g, 200); XCTAssertGreaterThan(bottom.g, bottom.r + 60); XCTAssertGreaterThan(bottom.g, bottom.b + 60)
    try assertBackground(s, px(0.3, 1.5, d: 0.5), "nothing drawn outside the quad")
  }

  func testOpacityBlendsOverTheScene() throws {
    // Red over a white wall behind it (wall at 0.5 m, image at 0.4 m).
    let opaque = try render([Self.spec(z: 4)], wall: true)
    let half = try render([Self.spec(z: 4, opacity: 0.5)], wall: true)
    let p = px(-0.08, 1.58, d: 0.4)
    let og = pixel(opaque.provider, p).g
    XCTAssertLessThan(og, 70, "opaque red")
    let g = pixel(half.provider, p).g
    XCTAssertGreaterThan(g, og + 50, "half the white wall shows through")
    XCTAssertLessThan(g, 235)
    XCTAssertGreaterThan(pixel(half.provider, p).r, 225)
  }

  func testMixedImmersionAlphaFollowsOpacity() throws {
    let s = try render([Self.spec(z: 5, opacity: 0.5)], wall: false, immersion: .mixed)
    XCTAssertEqual(Double(pixel(s.provider, px(-0.1, 1.6, d: 0.5)).a), 127.5, accuracy: 12)
    XCTAssertEqual(pixel(s.provider, px(0.3, 1.5, d: 0.5)).a, 0)
  }

  func testAStrokeInFrontHidesTheImage() throws {
    let s = try render([Self.spec(z: 7)], wall: true)       // image 0.7 m, wall 0.5 m
    let p = pixel(s.provider, px(-0.05, 1.55, d: 0.5))
    XCTAssertGreaterThan(p.g, 200, "the white wall, not the red image")
  }

  func testImageMovesWithTheCanvas() throws {
    // The canvas moved 0.2 m to the right: the image goes with it.
    var moved = Self.worldFromCanvas
    moved.columns.3 = SIMD4(0.2, 0, 0, 1)
    let s = try render([Self.spec(z: 5)], wall: false) { s in s.engine.inbox.post(.setPlacement(.fixed(moved))) }
    try assertBackground(s, px(-0.15, 1.6, d: 0.5), "nothing left where the image was")
    let nowTL = pixel(s.provider, px(0.1, 1.6, d: 0.5))
    XCTAssertGreaterThan(nowTL.r, 200, "the red quadrant moved 0.2 m right")
  }

  func testHiddenWhenTransparentOrUnplaced() throws {
    var unplaced = Self.spec(z: 5)
    unplaced.canvasTransform = nil
    let s = try render([unplaced, Self.spec(z: 5, opacity: 0)], wall: false)
    try assertBackground(s, px(-0.1, 1.6, d: 0.5), "neither image draws")
  }

  /// The pixel is what an empty scene shows there (the full-immersion backdrop).
  private func assertBackground(_ s: T.Scene, _ xy: (Int, Int), _ message: String, line: UInt = #line) throws {
    let empty = try render([], wall: false)
    let a = pixel(s.provider, xy), b = pixel(empty.provider, xy)
    XCTAssertLessThanOrEqual(abs(a.r - b.r) + abs(a.g - b.g) + abs(a.b - b.b), 6, message, line: line)
  }

  // MARK: Grab

  private func ctx(time: Double) -> LiveFrameContext {
    var head = matrix_identity_float4x4
    head.columns.3 = SIMD4(0, 1.5, 0, 1)
    return LiveFrameContext(time: time, frameIndex: 0, headPose: head, tbRoomFromWorld: Self.worldFromCanvas.inverse,
                            worldFromTbRoom: Self.worldFromCanvas, placed: true)
  }

  private func otherHand(_ center: Vec3, pinching: Bool) -> HandPose {
    let gap: Float = pinching ? 0.005 : 0.06
    return HandPose(chirality: .left, isTracked: true,
                    joints: [.thumbTip: center - Vec3(0, gap / 2, 0), .indexTip: center + Vec3(0, gap / 2, 0)])
  }

  func testNewImagePlacesInFrontAndAPinchMovesAndScalesIt() throws {
    let grab = ReferenceImageGrab()
    var reported: [UUID: TrTransform] = [:]
    grab.onPosesChanged = { reported.merge($0) { $1 } }
    var spec = Self.spec(z: 0)
    spec.canvasTransform = nil
    grab.setImages([spec])

    // Placed 0.8 m ahead at eye height, 0.4 m tall, facing the user.
    XCTAssertFalse(grab.update(phase: .inactive, tip: nil, other: nil, ctx: ctx(time: 0), canClaim: true))
    let placed = try XCTUnwrap(reported[spec.id])
    let c = ReferenceImageGeometry.worldCorners(placed, aspect: 1, worldFromCanvas: Self.worldFromCanvas)
    XCTAssertEqual(((c[0] + c[3]) / 2).z, -0.8, accuracy: 1e-4)
    XCTAssertEqual(((c[0] + c[3]) / 2).y, 1.5, accuracy: 1e-4)
    XCTAssertLessThan(c[0].x, c[1].x, "unmirrored: its left is the user's left")
    XCTAssertGreaterThan(c[0].y, c[2].y, "upright")
    XCTAssertEqual(grab.liveState().poses[spec.id], placed, "drawn from here until the app echoes it")

    // A pinch on it holds it; moving the hand 10 cm right moves it 10 cm right.
    spec.canvasTransform = placed
    grab.setImages([spec])
    let tip0 = TrTransform(translation: Vec3(0.05, 1.5, -0.79))
    XCTAssertTrue(grab.update(phase: .began, tip: tip0, other: nil, ctx: ctx(time: 1), canClaim: true))
    XCTAssertTrue(grab.liveState().highlighted.contains(spec.id))
    let tip1 = TrTransform(translation: tip0.translation + Vec3(0.1, 0, 0))
    XCTAssertTrue(grab.update(phase: .active, tip: tip1, other: nil, ctx: ctx(time: 1.1), canClaim: false))
    let held = try XCTUnwrap(grab.liveState().poses[spec.id])
    let hc = ReferenceImageGeometry.worldCorners(held, aspect: 1, worldFromCanvas: Self.worldFromCanvas)
    XCTAssertEqual(((hc[0] + hc[3]) / 2).x, 0.1, accuracy: 1e-4)

    // The other hand pinches 20 cm away, then moves to 40 cm: twice the size.
    let o0 = tip1.translation - Vec3(0.2, 0, 0)
    _ = grab.update(phase: .active, tip: tip1, other: otherHand(o0, pinching: true), ctx: ctx(time: 1.2), canClaim: false)
    _ = grab.update(phase: .active, tip: tip1, other: otherHand(o0 - Vec3(0.2, 0, 0), pinching: true), ctx: ctx(time: 1.3),
                    canClaim: false)
    let scaled = try XCTUnwrap(grab.liveState().poses[spec.id])
    XCTAssertEqual(scaled.scale, placed.scale * 2, accuracy: 1e-3)

    // Release: the pose is reported.
    reported = [:]
    XCTAssertFalse(grab.update(phase: .ended, tip: tip1, other: nil, ctx: ctx(time: 1.4), canClaim: true))
    XCTAssertEqual(reported[spec.id]?.scale ?? 0, placed.scale * 2, accuracy: 1e-3)
  }

  func testPinnedOrFarImagesAreNotGrabbed() {
    let grab = ReferenceImageGrab()
    var pinned = Self.spec(z: 8)          // 0.8 m ahead
    pinned.pinned = true
    grab.setImages([pinned])
    XCTAssertFalse(grab.update(phase: .began, tip: TrTransform(translation: Vec3(0, 1.5, -0.79)), other: nil, ctx: ctx(time: 0), canClaim: true))
    var free = Self.spec(z: 8)
    free.pinned = false
    grab.setImages([free])
    XCTAssertFalse(grab.update(phase: .began, tip: TrTransform(translation: Vec3(0, 1.5, -0.6)), other: nil, ctx: ctx(time: 1), canClaim: true),
                   "20 cm away is out of reach")
    XCTAssertFalse(grab.update(phase: .began, tip: TrTransform(translation: Vec3(0, 1.5, -0.79)), other: nil, ctx: ctx(time: 2), canClaim: false),
                   "a pinch someone else owns is not taken")
  }
}
