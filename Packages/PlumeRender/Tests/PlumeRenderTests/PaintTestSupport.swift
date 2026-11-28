// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// Shared by the painting tests: a live-stroke source that forwards to the stroke controller and
// keeps what it committed, so a test can compare the geometry that was drawn byte for byte.

import BrushKit
import Foundation
import PlumeInput
import PlumeMath
import XCTest
@testable import PlumeRender

/// Wraps a `StrokeController` as the engine's live source and records the packed strokes it commits.
final class RecordingSource: LiveStrokeSource, @unchecked Sendable {
  let inner: StrokeController
  private let lock = NSLock()
  private var _packed: [PackedStroke] = []

  init(_ inner: StrokeController) { self.inner = inner }

  var packed: [PackedStroke] { lock.lock(); defer { lock.unlock() }; return _packed }

  func updateLiveStrokes(_ context: LiveFrameContext) -> LiveFrameOutput {
    let out = inner.updateLiveStrokes(context)
    if !out.commits.isEmpty { lock.lock(); _packed += out.commits; lock.unlock() }
    return out
  }
}

/// Thread-safe list of the commits a controller reports.
final class Commits: @unchecked Sendable {
  private let lock = NSLock()
  private var items: [StrokeCommit] = []
  func add(_ c: StrokeCommit) { lock.lock(); items.append(c); lock.unlock() }
  var all: [StrokeCommit] { lock.lock(); defer { lock.unlock() }; return items }
}

/// An engine, an offscreen target and a stroke controller driven by `hands`.
struct PaintRig {
  let engine: RenderEngine
  let provider: OffscreenViewProvider
  let controller: StrokeController
  let settings: PaintSettingsBox
  let commits: Commits
  let recorder: RecordingSource
  let catalog: BrushCatalog

  init(hands: HandSource, brushName: String = "Marker", color: SIMD4<Float> = SIMD4(1, 0.15, 0.15, 1),
       size: Float = 0.4, placement: SketchPlacement = .worldOrigin, resolution: Int = 400, fovDegrees: Float = 90,
       firstKey: UInt64 = 1, configure: (inout PaintSettings) -> Void = { _ in }) throws {
    catalog = try BrushCatalog.bundled()
    let brush = try XCTUnwrap(catalog.descriptor(named: brushName), "brush \(brushName)")
    var s = PaintSettings(brush: brush.guid, color: color, size: size)
    s.paintingEnabled = true
    configure(&s)
    settings = PaintSettingsBox(s)
    var rs = RenderSettings()
    rs.immersion = .full
    rs.placement = placement
    let rd = try RenderDevice()
    engine = RenderEngine(renderDevice: rd, settings: rs)
    controller = StrokeController(catalog: catalog, hands: hands, settings: settings, firstKey: firstKey)
    commits = Commits()
    let commits = self.commits
    controller.onStrokeCommitted = { commits.add($0) }
    recorder = RecordingSource(controller)
    engine.inbox.post(.resetSketch(boundsMin: .zero, boundsMax: .zero))
    engine.inbox.post(.setPlacement(placement))
    engine.inbox.post(.setLiveStrokeSource(recorder))
    provider = OffscreenViewProvider(device: rd.device, width: resolution, height: resolution, fovDegrees: fovDegrees)
  }

  /// Renders `seconds` of 90 Hz frames.
  func run(seconds: Double) {
    for _ in 0 ..< Int((seconds * 90).rounded()) { engine.renderOnce(on: provider) }
    let cb = engine.renderDevice.queue.makeCommandBuffer()!
    cb.commit(); cb.waitUntilCompleted()
  }

  /// The stroke regenerated from its saved control points, the way a loaded sketch is.
  func regenerated(_ commit: StrokeCommit) throws -> PackedStroke {
    try XCTUnwrap(try SketchLoader.generate(commit.record, guid: commit.brushGuid, catalog: catalog),
                  "regeneration produced no geometry")
  }
}

/// Same geometry, vertex for vertex: counts and indices exactly; every vertex float to 1e-5
/// (a unit is 10 cm, so far below anything visible, yet far tighter than a missing quad);
/// integers exactly. Two slacks are documented upstream behaviour, not drift:
/// - float noise of 1 ULP in tangents and normals of the flat brushes, whose live path updates
///   them incrementally while the reload computes them once;
/// - one level of vertex alpha on the faded tip of DistanceUV brushes (Marker, ...): their
///   fade has an early-out that keeps alpha computed from slightly different lengths while the
///   leading quad was still being updated (`QuadStripBrushDistanceUV.updateUVsForSegment`).
func assertSameGeometry(_ drawn: PackedStroke, _ reloaded: PackedStroke, _ label: String,
                        file: StaticString = #filePath, line: UInt = #line) {
  XCTAssertEqual(reloaded.vertexCount, drawn.vertexCount, "\(label) vertex count", file: file, line: line)
  XCTAssertEqual(reloaded.indices, drawn.indices, "\(label) indices", file: file, line: line)
  XCTAssertEqual(reloaded.vertices.count, drawn.vertices.count, "\(label) vertex bytes", file: file, line: line)
  guard reloaded.vertices.count == drawn.vertices.count, drawn.vertexCount > 0 else { return }
  let stride = drawn.family.stride
  let colorOffset = drawn.family == .hull ? 36 : 52
  let integerOffset = drawn.family == .particle ? 56 : -1
  func word(_ bytes: [UInt8], _ at: Int) -> UInt32 {
    UInt32(bytes[at]) | UInt32(bytes[at + 1]) << 8 | UInt32(bytes[at + 2]) << 16 | UInt32(bytes[at + 3]) << 24
  }
  var mismatches = 0
  var firstMismatch = ""
  for at in Swift.stride(from: 0, to: drawn.vertices.count, by: 4) {
    let inVertex = at % stride
    let a = word(drawn.vertices, at), b = word(reloaded.vertices, at)
    if a == b { continue }
    var same = false
    if inVertex == colorOffset {
      let alphaDiff = abs(Int(a >> 24) - Int(b >> 24))
      same = (a & 0x00ff_ffff) == (b & 0x00ff_ffff) && alphaDiff <= 1
    } else if inVertex != integerOffset {
      same = abs(Float(bitPattern: a) - Float(bitPattern: b)) <= 1e-5
    }
    if !same {
      if mismatches == 0 { firstMismatch = "vertex \(at / stride) byte \(inVertex)" }
      mismatches += 1
    }
  }
  XCTAssertEqual(mismatches, 0, "\(label): vertex data differs (first at \(firstMismatch))", file: file, line: line)
}
