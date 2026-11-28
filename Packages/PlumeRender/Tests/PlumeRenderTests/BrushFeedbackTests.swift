// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// Brush feedback (BRG-07, BRG-09): what the user sees of the brush and size they hold before they
// paint. A size ring whose diameter is the brush width in the room, facing the viewer, and a
// preview line drawn by the real brush in preview mode. The controller tests drive
// `StrokeController` directly at 90 Hz with a scripted hand (no GPU); the render tests go through
// the engine and read pixels.

import BrushKit
import Metal
import PlumeInput
import PlumeMath
import simd
import StrokeKit
import XCTest
@testable import PlumeRender

// MARK: - Harness

/// A stroke controller driven frame by frame, without an engine: what the engine would do each frame
/// is build the context and call `updateLiveStrokes`.
private final class Harness {
  let catalog: BrushCatalog
  let controller: StrokeController
  let settings: PaintSettingsBox
  var head: simd_float4x4? = RenderEngine.translation(SIMD3(0, 1.5, 0))
  let worldFromTbRoom = AxisConvention.unityToRealityKit * RenderEngine.scale(0.1)
  private(set) var time = 0.0
  private var frame = 0
  private(set) var last = LiveFrameOutput()
  private(set) var commits: [PackedStroke] = []

  init(hands: HandSource, brush: String = "Marker", size: Float = 0.4,
       color: SIMD4<Float> = SIMD4(1, 0.15, 0.15, 1)) throws {
    catalog = try BrushCatalog.bundled()
    let desc = try XCTUnwrap(catalog.descriptor(named: brush), "brush \(brush)")
    settings = PaintSettingsBox(PaintSettings(brush: desc.guid, color: color, size: size))
    controller = StrokeController(catalog: catalog, hands: hands, settings: settings)
  }

  var status: PaintStatus { controller.status }

  func descriptor(_ name: String) -> BrushDescriptor { catalog.descriptor(named: name)! }

  func use(brush name: String, size: Float? = nil, color: SIMD4<Float>? = nil) {
    var s = settings.value
    s.brush = descriptor(name).guid
    if let size { s.size = size }
    if let color { s.color = color }
    settings.value = s
  }

  /// Steps until `seconds` of frame time have passed since the start; returns the last output.
  @discardableResult
  func run(until seconds: Double) -> LiveFrameOutput {
    while time < seconds - 1e-9 { step() }
    return last
  }

  @discardableResult
  func run(for seconds: Double) -> LiveFrameOutput { run(until: time + seconds) }

  @discardableResult
  func step() -> LiveFrameOutput {
    let ctx = LiveFrameContext(time: time, frameIndex: frame, headPose: head,
                               tbRoomFromWorld: worldFromTbRoom.inverse, worldFromTbRoom: worldFromTbRoom,
                               placed: true)
    last = controller.updateLiveStrokes(ctx)
    commits += last.commits
    time += 1.0 / 90
    frame += 1
    return last
  }

  /// The meshes of the last frame: the size ring (no brush), and the ones drawn with a brush
  /// material (the stroke or the preview line).
  var cursor: LiveMesh? { last.meshes.first { $0.brush == nil } }
  var brushMeshes: [LiveMesh] { last.meshes.filter { $0.brush != nil } }
  var preview: LiveMesh? { status.previewActive && !status.pinching ? brushMeshes.first : nil }

  /// World position (metres) of every vertex of a mesh.
  func worldPositions(_ mesh: LiveMesh) -> [Vec3] {
    positions(of: mesh).map { p in
      let w = worldFromTbRoom * SIMD4<Float>(p, 1)
      return Vec3(w.x, w.y, w.z)
    }
  }
}

/// Canvas-space positions of a packed mesh (every family stores the position at offset 0).
private func positions(of mesh: LiveMesh) -> [Vec3] {
  let stride = mesh.family.stride
  let count = mesh.vertices.count / stride
  return mesh.vertices.withUnsafeBytes { raw in
    (0 ..< count).map { i in
      let base = i * stride
      return Vec3(raw.load(fromByteOffset: base, as: Float.self), raw.load(fromByteOffset: base + 4, as: Float.self),
                  raw.load(fromByteOffset: base + 8, as: Float.self))
    }
  }
}

/// Canvas-space normals of a mesh in a family that stores them at offset 12.
private func normals(of mesh: LiveMesh) -> [Vec3] {
  let stride = mesh.family.stride
  let count = mesh.vertices.count / stride
  return mesh.vertices.withUnsafeBytes { raw in
    (0 ..< count).map { i in
      let base = i * stride + 12
      return Vec3(raw.load(fromByteOffset: base, as: Float.self), raw.load(fromByteOffset: base + 4, as: Float.self),
                  raw.load(fromByteOffset: base + 8, as: Float.self))
    }
  }
}

/// A hand whose index tip circles at 0.5 m/s and pinches during `pinches` (seconds), `nil` outside
/// `present` (a hand lost from tracking).
private func circlingHand(pinches: [ClosedRange<Double>] = [], present: ClosedRange<Double>? = nil,
                          center: Vec3 = Vec3(0, 1.35, -0.5), radius: Float = 0.15,
                          speed: Float = 0.5) -> ScriptedHandSource {
  let inner = PaintDemo.scriptedHand(pinches: pinches) { t in
    let a = Float(t) * speed / radius
    return center + Vec3(radius * cos(a), radius * sin(a), 0)
  }
  return ScriptedHandSource { t in
    if let present, !present.contains(t) { return HandPoses() }
    return inner.poses(at: t)
  }
}

/// The ring's centre and mean radius, from the first `ringSegments` vertices (the outer loop) and
/// the next `ringSegments` (the inner loop) of a cursor mesh, in world metres.
private func ringGeometry(_ h: Harness, _ mesh: LiveMesh) -> (center: Vec3, radius: Float, band: Float, normal: Vec3) {
  let p = h.worldPositions(mesh)
  let n = CursorMesh.ringSegments
  let outer = Array(p[0 ..< n]), inner = Array(p[n ..< 2 * n])
  let center = outer.reduce(Vec3.zero, +) / Float(n)
  let ro = outer.map { simd_length($0 - center) }.reduce(0, +) / Float(n)
  let ri = inner.map { simd_length($0 - center) }.reduce(0, +) / Float(n)
  // The plane normal from three well separated outer vertices.
  let normal = simd_normalize(simd_cross(outer[n / 4] - outer[0], outer[n / 2] - outer[0]))
  return (center, (ro + ri) / 2, ro - ri, normal)
}

// MARK: - Tests

final class BrushFeedbackTests: XCTestCase {
  // MARK: Size ring

  func testRingDiameterIsProportionalToSize() throws {
    var diameters: [Float: Float] = [:]
    for size: Float in [0.4, 1.5, 3.0] {
      let h = try Harness(hands: PaintDemo.hoverHands(speed: 0), size: size)
      h.run(until: 0.2)
      let ring = ringGeometry(h, try XCTUnwrap(h.cursor, "ring at size \(size)"))
      diameters[size] = ring.radius * 2
      // A stroke of this size is size * 0.1 m wide in the room; the ring is that wide.
      XCTAssertEqual(ring.radius * 2, size * 0.1, accuracy: 1e-4, "ring diameter at size \(size)")
      XCTAssertEqual(h.status.cursorDiameter, size * 0.1, accuracy: 1e-6)
      // And it is thin, not a disc.
      XCTAssertLessThan(ring.band, ring.radius * 2 * 0.06)
    }
    // The measured bug: sizes 1.5 and 3.0 gave the same cursor.
    let d15 = try XCTUnwrap(diameters[1.5]), d30 = try XCTUnwrap(diameters[3.0]), d04 = try XCTUnwrap(diameters[0.4])
    XCTAssertNotEqual(d15, d30, accuracy: 0.01)
    XCTAssertEqual(d30 / d15, 2, accuracy: 0.01, "twice the size, twice the ring")
    XCTAssertEqual(d15 / d04, 1.5 / 0.4, accuracy: 0.05)
  }

  func testRingHasNoUpperClampAndAMinimum() throws {
    // Upstream shows the real width, up to 30 cm for the biggest Marker; the old sphere stopped at 6 cm.
    let big = try Harness(hands: PaintDemo.hoverHands(speed: 0), size: 3.0)
    big.run(until: 0.1)
    XCTAssertEqual(ringGeometry(big, try XCTUnwrap(big.cursor)).radius, 0.15, accuracy: 1e-4)

    // Very small brushes (Marker's minimum is 0.05 = 5 mm; Electricity's 0.02 = 2 mm) get the minimum.
    for size: Float in [0.02, 0.05, 0.1] {
      let small = try Harness(hands: PaintDemo.hoverHands(speed: 0), size: size)
      small.run(until: 0.1)
      let d = ringGeometry(small, try XCTUnwrap(small.cursor)).radius * 2
      XCTAssertEqual(d, CursorMesh.minimumDiameter, accuracy: 1e-4, "size \(size) shows the minimum ring")
    }
    XCTAssertEqual(CursorMesh.minimumDiameter, 0.010, "documented minimum: 1 cm")
    // Just above the minimum the ring is the real width again.
    XCTAssertEqual(CursorMesh.diameter(forSize: 0.15), 0.015, accuracy: 1e-6)
  }

  func testRingIsCenteredOnTheTipAndKeepsADot() throws {
    let h = try Harness(hands: PaintDemo.hoverHands(speed: 0), size: 1.0)
    h.run(until: 0.1)
    let mesh = try XCTUnwrap(h.cursor)
    let ring = ringGeometry(h, mesh)
    // The dot: the vertices after the ring are within 2 mm of the centre.
    let p = h.worldPositions(mesh)
    let dot = p[(2 * CursorMesh.ringSegments)...]
    XCTAssertFalse(dot.isEmpty)
    let dotCenter = dot.reduce(Vec3.zero, +) / Float(dot.count)
    XCTAssertLessThan(simd_length(dotCenter - ring.center), 1e-3, "dot sits in the ring's centre")
    XCTAssertLessThanOrEqual(dot.map { simd_length($0 - ring.center) }.max() ?? 1, CursorMesh.dotRadius + 1e-5)
    // The demo hand's index tip rests at (0.15, 1.35, -0.5); the brush tip is the pinch point,
    // a few centimetres from it, and it follows the hand.
    XCTAssertLessThan(simd_length(ring.center - Vec3(0.15, 1.35, -0.5)), 0.08, "centred on the pinch tip")
    let moving = try Harness(hands: circlingHand(), size: 1.0)
    moving.run(until: 0.5)
    let c0 = ringGeometry(moving, try XCTUnwrap(moving.cursor)).center
    moving.run(until: 0.6)
    let c1 = ringGeometry(moving, try XCTUnwrap(moving.cursor)).center
    XCTAssertEqual(simd_length(c1 - c0), 0.05, accuracy: 0.015, "0.1 s of 0.5 m/s motion")
  }

  func testRingFacesTheViewer() throws {
    let h = try Harness(hands: PaintDemo.hoverHands(speed: 0), size: 2.0)
    for headPosition in [Vec3(0, 1.5, 0), Vec3(1.0, 1.1, 0.6), Vec3(-0.8, 1.9, -0.9)] {
      h.head = RenderEngine.translation(headPosition)
      h.step()
      let mesh = try XCTUnwrap(h.cursor)
      let ring = ringGeometry(h, mesh)
      let toHead = simd_normalize(headPosition - ring.center)
      XCTAssertEqual(abs(simd_dot(ring.normal, toHead)), 1, accuracy: 1e-3, "ring plane faces the head at \(headPosition)")
      // Vertex normals point at the viewer too (they light the ring as seen).
      let n = normals(of: mesh)[0]
      let nWorld = simd_normalize(Vec3((h.worldFromTbRoom * SIMD4<Float>(n, 0)).x, (h.worldFromTbRoom * SIMD4<Float>(n, 0)).y,
                                       (h.worldFromTbRoom * SIMD4<Float>(n, 0)).z))
      XCTAssertGreaterThan(simd_dot(nWorld, toHead), 0.999)
    }
    // Without a head pose it faces world +Z, toward a viewer looking along -Z.
    h.head = nil
    h.step()
    let ring = ringGeometry(h, try XCTUnwrap(h.cursor))
    XCTAssertEqual(abs(ring.normal.z), 1, accuracy: 1e-3)
  }

  func testRingColorIsTheBrushColorAndGreyWhenPaintingIsOff() throws {
    let red = SIMD4<Float>(1, 0.15, 0.15, 1)
    let h = try Harness(hands: PaintDemo.hoverHands(speed: 0), size: 1.0, color: red)
    h.run(until: 0.1)
    func firstColor(_ mesh: LiveMesh) -> (UInt8, UInt8, UInt8) {
      mesh.vertices.withUnsafeBytes { raw in
        (raw.load(fromByteOffset: 52, as: UInt8.self), raw.load(fromByteOffset: 53, as: UInt8.self),
         raw.load(fromByteOffset: 54, as: UInt8.self))
      }
    }
    let c = firstColor(try XCTUnwrap(h.cursor))
    XCTAssertEqual(c.0, 255)
    XCTAssertEqual(c.1, UInt8(0.15 * 255))
    h.settings.value.paintingEnabled = false
    h.step()
    let grey = firstColor(try XCTUnwrap(h.cursor, "the ring stays while painting is off"))
    XCTAssertEqual(grey.0, 127)
    XCTAssertEqual(grey.1, 127)
    XCTAssertEqual(grey.2, 127)
  }

  func testRingWidthEqualsTheStrokeWidth() throws {
    // Paint a Marker stroke of size 1.5 and measure the ribbon across: it is the ring's diameter.
    let h = try Harness(hands: PaintDemo.circleHands(), size: 1.5)
    h.run(until: 1.2)
    XCTAssertTrue(h.status.pinching)
    let ring = ringGeometry(h, try XCTUnwrap(h.cursor))
    let stroke = try XCTUnwrap(h.brushMeshes.first, "the stroke being drawn")
    let width = leadingEdgeWidths(stroke, h).max() ?? 0   // metres
    XCTAssertEqual(width, ring.radius * 2, accuracy: 3e-3, "ring diameter = stroke width in the room")
    XCTAssertEqual(width, 0.15, accuracy: 3e-3)
  }

  // MARK: Preview line

  func testPreviewIsPresentWhileHoveringAndAbsentWhilePinchingOrPaintingIsOff() throws {
    // Moves all the time; pinches between 1.5 s and 2.2 s.
    let h = try Harness(hands: circlingHand(pinches: [1.5 ... 2.2]), size: 1.0)
    let marker = h.descriptor("Marker")

    // Hovering: after the 0.25 s delay the line exists and is drawn with the brush's material.
    h.run(until: 1.0)
    XCTAssertTrue(h.status.previewActive)
    XCTAssertFalse(h.status.pinching)
    XCTAssertGreaterThan(h.status.previewVertices, 0)
    let preview = try XCTUnwrap(h.preview, "preview mesh while hovering")
    XCTAssertEqual(preview.brush, marker.guid, "the preview carries the brush guid (material table lookup)")
    XCTAssertNotNil(h.cursor, "the ring is drawn with it")

    // Pinching: the stroke is drawn, the preview is gone.
    h.run(until: 1.9)
    XCTAssertTrue(h.status.pinching)
    XCTAssertFalse(h.status.previewActive)
    XCTAssertEqual(h.status.previewVertices, 0)
    XCTAssertGreaterThan(h.status.drawingVertices, 0)
    XCTAssertEqual(h.brushMeshes.count, 1, "only the stroke carries the brush; no preview line next to it")
    XCTAssertNotNil(h.cursor, "the ring stays while painting")

    // Released: the stroke commits, the preview returns after the delay, not at once.
    h.run(until: 2.35)
    XCTAssertFalse(h.status.pinching)
    XCTAssertFalse(h.status.previewActive, "still inside the 0.25 s delay after the pinch")
    h.run(until: 2.8)
    XCTAssertTrue(h.status.previewActive)
    XCTAssertGreaterThan(h.status.previewVertices, 0)

    // Painting turned off: no preview, the ring stays (grey). Back on: the delay, then the preview.
    h.settings.value.paintingEnabled = false
    h.run(until: 3.2)
    XCTAssertFalse(h.status.previewActive)
    XCTAssertNil(h.preview)
    XCTAssertTrue(h.brushMeshes.isEmpty)
    XCTAssertNotNil(h.cursor)
    h.settings.value.paintingEnabled = true
    h.run(until: 3.35)
    XCTAssertFalse(h.status.previewActive)
    h.run(until: 3.8)
    XCTAssertTrue(h.status.previewActive)
  }

  func testPreviewAppearsAfterTheQuarterSecondDelay() throws {
    // PointerScript.SetPreviewLineDelayTimer: 0.25 s after the pointer becomes available. The ring is
    // there from the first frame.
    let h = try Harness(hands: circlingHand(), size: 1.0)
    h.run(until: 0.2)
    XCTAssertFalse(h.status.previewActive)
    XCTAssertNotNil(h.cursor)
    XCTAssertEqual(PreviewLine.creationDelay, 0.25)
    h.run(until: 0.3)
    XCTAssertTrue(h.status.previewActive)
    // A brush change rebuilds at once: no second delay, and the new brush draws.
    h.use(brush: "Ink")
    h.run(for: 0.1)
    XCTAssertTrue(h.status.previewActive)
    XCTAssertEqual(h.preview?.brush, h.descriptor("Ink").guid)
  }

  func testPreviewEndsWhenTheHandIsLost() throws {
    let h = try Harness(hands: circlingHand(present: 0 ... 1.0), size: 1.0)
    h.run(until: 0.9)
    XCTAssertTrue(h.status.previewActive)
    h.run(until: 1.2)
    XCTAssertFalse(h.status.previewActive)
    XCTAssertTrue(h.last.meshes.isEmpty, "no hand: no ring, no preview")
    XCTAssertEqual(h.status.cursorDiameter, 0)
  }

  func testNoPreviewForAHandInTheLapButTheRingStays() throws {
    // Same gate as painting: a hand resting low is clicking the Studio window, not painting.
    let h = try Harness(hands: PaintDemo.scriptedHand(pinches: []) { t in
      Vec3(0.1 * cos(Float(t) * 3), 0.55 + 0.1 * sin(Float(t) * 3), -0.2)
    }, size: 1.0)
    h.run(until: 1.0)
    XCTAssertFalse(h.status.previewActive)
    XCTAssertNotNil(h.cursor)
  }

  func testPreviewNeverCommitsAStroke() throws {
    for name in ["Marker", "Smoke", "ShinyHull", "Splatter"] {
      let h = try Harness(hands: circlingHand(), brush: name, size: 1.0)
      var total = 0
      while h.time < 2.5 {
        total += h.step().commits.count
      }
      XCTAssertEqual(total, 0, "\(name): preview must not commit")
      XCTAssertEqual(h.status.strokesCommitted, 0)
      XCTAssertTrue(h.commits.isEmpty)
      XCTAssertTrue(h.status.previewActive, "\(name) previews")
    }
  }

  func testPreviewDiffersBetweenMarkerAndSmoke() throws {
    let h = try Harness(hands: circlingHand(), size: 1.0)
    h.run(until: 1.5)
    let marker = try XCTUnwrap(h.preview)
    let markerBounds = bounds(h.worldPositions(marker))

    h.use(brush: "Smoke", size: 1.0)
    h.run(until: 1.6)
    let smoke = try XCTUnwrap(h.preview, "Smoke previews")
    XCTAssertEqual(smoke.brush, h.descriptor("Smoke").guid, "the preview follows the brush change")
    XCTAssertNotEqual(smoke.brush, marker.brush)
    XCTAssertEqual(marker.family, .stroke)
    XCTAssertEqual(smoke.family, .particle, "Smoke is a particle brush: scattered quads, not a ribbon")
    XCTAssertNotEqual(smoke.vertices.count / smoke.family.stride, marker.vertices.count / marker.family.stride)
    XCTAssertNotEqual(markerBounds.size, bounds(h.worldPositions(smoke)).size)
  }

  func testPreviewFollowsBrushSizeAndColorChanges() throws {
    // A wide circle: a ribbon wider than the turning radius would narrow (upstream QuadStrip).
    let h = try Harness(hands: circlingHand(radius: 0.4), size: 0.5)
    h.run(until: 1.5)
    let thin = try XCTUnwrap(h.preview)
    let thinWidth = crossSectionWidth(thin, h)
    XCTAssertEqual(thinWidth, 0.5 * 0.1, accuracy: 0.005, "head of the trail is the full brush width")

    h.use(brush: "Marker", size: 2.0)
    h.run(for: 0.1)
    let fat = try XCTUnwrap(h.preview, "the preview is rebuilt for the new size without a gap")
    let fatWidth = crossSectionWidth(fat, h)
    XCTAssertGreaterThan(fatWidth, thinWidth * 3, "four times the size, a much wider preview")
    XCTAssertEqual(fatWidth, 2.0 * 0.1, accuracy: 0.02, "head of the trail is the full brush width")

    // Colour: the vertex colours of the rebuilt preview follow.
    func firstColor(_ mesh: LiveMesh) -> (UInt8, UInt8, UInt8) {
      mesh.vertices.withUnsafeBytes { (raw: UnsafeRawBufferPointer) -> (UInt8, UInt8, UInt8) in
        (raw.load(fromByteOffset: 52, as: UInt8.self), raw.load(fromByteOffset: 53, as: UInt8.self),
         raw.load(fromByteOffset: 54, as: UInt8.self))
      }
    }
    h.use(brush: "Marker", color: SIMD4(0, 1, 0, 1))
    h.run(for: 0.1)
    let green = firstColor(try XCTUnwrap(h.preview))
    XCTAssertEqual(green.0, 0)
    XCTAssertEqual(green.1, 255)
    XCTAssertEqual(green.2, 0)
  }

  func testPreviewTapersTowardTheTail() throws {
    let h = try Harness(hands: circlingHand(radius: 0.4), size: 1.0)
    h.run(until: 1.5)
    let mesh = try XCTUnwrap(h.preview)
    let p = h.worldPositions(mesh)
    // The first quad is the tail of the trail, the last the head at the hand.
    let widths = leadingEdgeWidths(mesh, h)
    XCTAssertGreaterThan(widths.count, 4)
    XCTAssertLessThan(widths[0], widths[widths.count - 1] * 0.3, "tail \(widths[0]) vs head \(widths[widths.count - 1])")
    XCTAssertEqual(widths.max() ?? 0, 0.1, accuracy: 0.01, "the head is the full brush width")
    XCTAssertEqual(widths, widths.sorted(), "the ribbon only widens toward the head")
    // The trail is about 0.2 s of motion at 0.5 m/s long, ending at the tip.
    let ring = ringGeometry(h, try XCTUnwrap(h.cursor))
    let farthest = p.map { simd_length($0 - ring.center) }.max() ?? 0
    XCTAssertEqual(farthest, 0.1, accuracy: 0.045, "trail length behind the tip")
  }

  func testPreviewWidthGrowsWithTheLengthOfTheTrail() throws {
    // PointerScript.RebuildPreviewLine: the pressure is scaled by trail length over the ideal length
    // (1 unit = 10 cm), so a slow hand leaves a thin line and a fast one the full brush width.
    var heads: [Float] = []
    for speed: Float in [0.1, 0.25, 0.5] {
      let h = try Harness(hands: circlingHand(radius: 0.4, speed: speed), size: 1.0)
      h.run(until: 1.5)
      let widths = leadingEdgeWidths(try XCTUnwrap(h.preview, "preview at \(speed) m/s"), h)
      heads.append(widths.max() ?? 0)
    }
    XCTAssertEqual(heads[0], 0.1 * 0.2, accuracy: 0.008, "0.1 m/s: a 2 cm trail is 0.2 of the width")
    XCTAssertEqual(heads[1], 0.1 * 0.5, accuracy: 0.012, "0.25 m/s: a 5 cm trail is 0.5 of the width")
    XCTAssertEqual(heads[2], 0.1 * 0.94, accuracy: 0.01, "0.5 m/s: a 10 cm trail is the full width")
    XCTAssertLessThan(heads[0], heads[1])
    XCTAssertLessThan(heads[1], heads[2])
  }

  func testAHandAtRestLeavesNoTrail() throws {
    // Upstream: pressure is scaled by the trail length, so a stationary pointer draws nothing.
    let h = try Harness(hands: PaintDemo.hoverHands(speed: 0), size: 2.0)
    h.run(until: 1.0)
    XCTAssertTrue(h.status.previewActive, "the line exists")
    if let mesh = h.preview {
      let b = bounds(h.worldPositions(mesh))
      XCTAssertLessThan(b.size.x + b.size.y + b.size.z, 0.01, "at most a speck")
    }
  }

  func testPreviewLineExistsForEveryPickerBrush() throws {
    let catalog = try BrushCatalog.bundled()
    var withoutPreview: [String] = []
    for desc in catalog.pickerBrushes {
      let size = max(desc.sizeMin, 0.5 * (desc.sizeMin + desc.sizeMax))
      let h = try Harness(hands: circlingHand(), brush: desc.name, size: size)
      h.run(until: 0.9)
      if !h.status.previewActive { withoutPreview.append(desc.name); continue }
      let mesh = try XCTUnwrap(h.preview, "\(desc.name): no preview geometry after 0.9 s of motion")
      XCTAssertEqual(mesh.brush, desc.guid, desc.name)
      XCTAssertGreaterThan(mesh.vertices.count, 0, desc.name)
      XCTAssertEqual(h.status.strokesCommitted, 0, desc.name)
    }
    XCTAssertEqual(withoutPreview, [], "every picker brush has a StrokeKit family that supports preview mode")
  }

  // MARK: Helpers

  private func bounds(_ p: [Vec3]) -> (min: Vec3, max: Vec3, size: Vec3) {
    var lo = p[0], hi = p[0]
    for v in p { lo = simd_min(lo, v); hi = simd_max(hi, v) }
    return (lo, hi, hi - lo)
  }

  /// Width (metres) of the leading edge of every quad of an unwelded quad strip. A quad is 6
  /// vertices: 0 is the trailing-right corner, 1 the leading-right, 2 and 3 the trailing-left,
  /// 4 the leading-right again and 5 the leading-left.
  private func leadingEdgeWidths(_ mesh: LiveMesh, _ h: Harness) -> [Float] {
    let p = h.worldPositions(mesh)
    return (0 ..< p.count / 6).map { q in simd_length(p[q * 6 + 1] - p[q * 6 + 5]) }
  }

  /// Largest cross-section width of a quad-strip preview (metres).
  private func crossSectionWidth(_ mesh: LiveMesh, _ h: Harness) -> Float {
    leadingEdgeWidths(mesh, h).max() ?? 0
  }
}

// MARK: - Through the engine

/// The same feedback seen through the renderer: pixels of the size ring and of the preview line.
final class BrushFeedbackRenderTests: XCTestCase {
  /// Bounding box and count of the pixels that are clearly the cursor red (ring colour 1, 0.15, 0.15).
  private func redBox(_ rig: PaintRig) -> (width: Int, height: Int, count: Int) {
    let px = rig.provider.rawBytes()
    let w = rig.provider.colorTexture.width, h = rig.provider.colorTexture.height
    var minX = w, maxX = -1, minY = h, maxY = -1, count = 0
    for y in 0 ..< h {
      for x in 0 ..< w {
        let i = (y * w + x) * 4
        let b = Int(px[i]), g = Int(px[i + 1]), r = Int(px[i + 2])
        if r > 110, g < 90, b < 90, r - max(g, b) > 60 {
          count += 1
          minX = min(minX, x); maxX = max(maxX, x); minY = min(minY, y); maxY = max(maxY, y)
        }
      }
    }
    return count == 0 ? (0, 0, 0) : (maxX - minX + 1, maxY - minY + 1, count)
  }

  func testRenderedRingGrowsWithBrushSize() throws {
    // The measured bug: the cursor at sizes 1.5 and 3.0 had the same pixels and bounding box.
    var widths: [Float: Int] = [:]
    var counts: [Float: Int] = [:]
    for size: Float in [0.4, 1.5, 3.0] {
      let rig = try PaintRig(hands: PaintDemo.hoverHands(speed: 0), size: size)
      rig.run(seconds: 0.4)
      let box = redBox(rig)
      widths[size] = box.width
      counts[size] = box.count
      XCTAssertEqual(rig.commits.all.count, 0)
    }
    let w04 = try XCTUnwrap(widths[0.4]), w15 = try XCTUnwrap(widths[1.5]), w30 = try XCTUnwrap(widths[3.0])
    XCTAssertGreaterThan(w04, 6, "the 4 cm ring is visible")
    XCTAssertNotEqual(w15, w30, "sizes 1.5 and 3.0 must not look the same")
    XCTAssertEqual(Double(w30) / Double(w15), 2, accuracy: 0.3, "ring width on screen \(w15) -> \(w30)")
    XCTAssertEqual(Double(w15) / Double(w04), 3.75, accuracy: 0.9, "ring width on screen \(w04) -> \(w15)")
    XCTAssertGreaterThan(w30, 100, "the 30 cm ring is not clamped to 6 cm")
    XCTAssertNotEqual(counts[1.5], counts[3.0])
  }

  func testRenderedPreviewTrailIsVisibleBehindAMovingHandAndAbsentWhenStill() throws {
    let still = try PaintRig(hands: PaintDemo.hoverHands(speed: 0), size: 1.0)
    still.run(seconds: 1.0)
    let moving = try PaintRig(hands: PaintDemo.hoverHands(speed: 0.5), size: 1.0)
    moving.run(seconds: 1.0)
    XCTAssertTrue(moving.controller.status.previewActive)
    XCTAssertGreaterThan(moving.controller.status.previewVertices, 0)
    XCTAssertEqual(moving.commits.all.count, 0, "the preview paints nothing into the sketch")
    XCTAssertEqual(moving.engine.stats.strokes, 0)
    let a = redBox(still), b = redBox(moving)
    XCTAssertGreaterThan(Double(b.count), Double(a.count) * 2, "the trail adds a ribbon behind the ring (\(a.count) -> \(b.count) px)")
  }

  func testRenderedPreviewDiffersFromRibbonsForParticleBrushes() throws {
    // Marker (a ribbon), Smoke and Stars (particles): three distinct pictures.
    var images: [String: [UInt8]] = [:]
    for name in ["Marker", "Smoke", "Stars"] {
      let rig = try PaintRig(hands: PaintDemo.hoverHands(speed: 0.5), brushName: name, size: 1.0)
      rig.run(seconds: 1.2)
      XCTAssertTrue(rig.controller.status.previewActive, name)
      XCTAssertGreaterThan(rig.controller.status.previewVertices, 0, name)
      images[name] = rig.provider.rawBytes()
    }
    XCTAssertNotEqual(images["Marker"], images["Smoke"])
    XCTAssertNotEqual(images["Marker"], images["Stars"])
    XCTAssertNotEqual(images["Smoke"], images["Stars"])
  }

  /// Writes the hover frames for a visual check: `PLUME_FEEDBACK_RENDER_DIR=/some/dir swift test --filter testWriteHoverFrames`.
  func testWriteHoverFrames() throws {
    guard let dir = ProcessInfo.processInfo.environment["PLUME_FEEDBACK_RENDER_DIR"] else {
      throw XCTSkip("set PLUME_FEEDBACK_RENDER_DIR to write the hover frames")
    }
    let out = URL(fileURLWithPath: dir, isDirectory: true)
    try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
    let brushes = ProcessInfo.processInfo.environment["PLUME_FEEDBACK_BRUSHES"]?.split(separator: ",").map(String.init)
      ?? ["Marker", "Ink", "Smoke", "Light"]
    // Sizes in pointer units, or `range`: 10 %, 50 % and 100 % of each brush's own range (square-root slider).
    let sizeSpec = ProcessInfo.processInfo.environment["PLUME_FEEDBACK_SIZES"] ?? "0.4,1.5,3.0"
    // PLUME_FEEDBACK_ZOOM=1 looks at a small circle on the view axis with a 30 degree lens, for small brushes.
    let zoom = ProcessInfo.processInfo.environment["PLUME_FEEDBACK_ZOOM"] == "1"
    let catalog = try BrushCatalog.bundled()
    for name in brushes {
      let desc = try XCTUnwrap(catalog.descriptor(named: name), name)
      let sizes: [Float] = sizeSpec == "range"
        ? [0.1, 0.5, 1.0].map { BrushSize01.size(forValue: $0, range: SIMD2(desc.sizeMin, desc.sizeMax)) }
        : sizeSpec.split(separator: ",").compactMap { Float($0) }
      for size in sizes {
        // A wide, slow arc: ribbons wider than a tight turn narrow (upstream), which would hide the size.
        let hands = zoom ? PaintDemo.hoverHands(center: Vec3(0, 1.5, -0.5), radius: 0.08, speed: 0.5)
                         : PaintDemo.hoverHands(center: Vec3(0, 1.4, -0.5), radius: 0.35, speed: 0.5)
        let rig = try PaintRig(hands: hands, brushName: name, color: SIMD4(1, 0.2, 0.2, 1), size: size, resolution: 800,
                               fovDegrees: zoom ? 30 : 90)
        rig.run(seconds: 1.6)
        try rig.provider.writePNG(to: out.appendingPathComponent("hover_\(name)_\(String(format: "%.3g", size)).png"))
      }
    }
  }
}
