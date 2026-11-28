// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// Real occlusion (feature 1, ADR 0014): on the Mac GPU, a pretend room mesh (a box) hides a stroke behind it over
// passthrough (alpha 0 where the box covers it) and leaves a stroke in front of it alone.

import Foundation
import Metal
import PlumeInput
import simd
import XCTest
@testable import PlumeRender

final class RoomOcclusionTests: XCTestCase {
  /// A white opaque quad 0.5 m in front of the default head (0, 1.5, 0), filling the view (RenderTestSupport.quad).
  func render(box: RoomMesh?, immersion: ImmersionMode = .mixed, occlusion: Bool = true,
              size: Int = 96) throws -> (alpha: [UInt8], provider: OffscreenViewProvider, engine: RenderEngine) {
    var settings = RenderSettings()
    settings.immersion = immersion
    settings.placement = .worldOrigin
    settings.audio = .off
    settings.bloom.enabled = false
    settings.roomOcclusion = occlusion
    let rd = try RenderDevice()
    let engine = RenderEngine(renderDevice: rd, settings: settings, textureRoot: RenderTestSupport.tempDirectory("empty"))
    let provider = OffscreenViewProvider(device: rd.device, width: size, height: size)
    provider.roomMeshes = box.map { [$0] } ?? []
    engine.inbox.post(.resetSketch(boundsMin: .zero, boundsMax: .zero))
    engine.inbox.post(.appendStrokes([RenderTestSupport.quad(brush: nil)]))
    var frames = 0
    while (frames < 3 || engine.stats.strokes < 1) && frames < 200 {
      engine.renderOnce(on: provider)
      frames += 1
    }
    let cb = rd.queue.makeCommandBuffer()!
    cb.commit(); cb.waitUntilCompleted()
    let bytes = provider.rawBytes()
    let alpha = stride(from: 3, to: bytes.count, by: 4).map { bytes[$0] }
    return (alpha, provider, engine)
  }

  func alphaAt(_ a: [UInt8], _ x: Int, _ y: Int, size: Int = 96) -> UInt8 { a[y * size + x] }

  /// A 10 cm box 30 cm in front of the eye, straight ahead: covers the middle of the view.
  let boxInFront = RoomMesh.box(center: SIMD3(0, 1.5, -0.3), size: SIMD3(0.1, 0.1, 0.1))
  /// The same box 80 cm away, behind the stroke.
  let boxBehind = RoomMesh.box(center: SIMD3(0, 1.5, -0.8), size: SIMD3(0.1, 0.1, 0.1))

  func testAStrokeBehindARealObjectIsHiddenWhereTheObjectCoversIt() throws {
    let (a, _, _) = try render(box: boxInFront)
    XCTAssertEqual(alphaAt(a, 48, 48), 0, "the box covers the stroke: passthrough shows")
    XCTAssertGreaterThan(alphaAt(a, 8, 8), 200, "around the box the stroke still draws")
    // The box spans about +-0.05/0.27 of the half view (90 degrees): roughly 18% of the width around the middle.
    let hidden = a.filter { $0 == 0 }.count
    XCTAssertGreaterThan(hidden, 150)
    XCTAssertLessThan(hidden, 96 * 96 / 4)
  }

  func testAStrokeInFrontOfARealObjectIsUntouched() throws {
    let (a, _, _) = try render(box: boxBehind)
    XCTAssertGreaterThan(alphaAt(a, 48, 48), 200)
    XCTAssertEqual(a.filter { $0 == 0 }.count, 0, "nothing hidden")
  }

  func testOcclusionCanBeSwitchedOffAndDoesNothingInFullImmersion() throws {
    let off = try render(box: boxInFront, occlusion: false)
    XCTAssertGreaterThan(alphaAt(off.alpha, 48, 48), 200, "setting off")
    let full = try render(box: boxInFront, immersion: .full)
    XCTAssertGreaterThan(alphaAt(full.alpha, 48, 48), 200, "full immersion hides the room, so nothing occludes")
    // The command switches it at run time.
    let (_, provider, engine) = try render(box: boxInFront)
    engine.inbox.post(.setRoomOcclusion(false))
    for _ in 0 ..< 2 { engine.renderOnce(on: provider) }
    let cb = engine.renderDevice.queue.makeCommandBuffer()!
    cb.commit(); cb.waitUntilCompleted()
    XCTAssertGreaterThan(provider.rawBytes()[(48 * 96 + 48) * 4 + 3], 200)
  }

  func testNoMeshNoChange() throws {
    let (a, _, _) = try render(box: nil)
    XCTAssertEqual(a.filter { $0 == 0 }.count, 0)
  }

  func testMeshBuffersAreCachedPerAnchorAndRebuiltOnUpdate() throws {
    let rd = try RenderDevice()
    let pass = try RoomOcclusionPass(device: rd.device, library: rd.library)
    var a = RoomMesh.box(center: .zero, size: SIMD3(1, 1, 1))
    let b = RoomMesh.box(center: SIMD3(2, 0, 0), size: SIMD3(1, 1, 1))
    pass.sync([a, b])
    XCTAssertEqual(pass.cachedMeshCount, 2)
    a.version += 1
    a.positions = a.positions.map { $0 * 2 }
    pass.sync([a])
    XCTAssertEqual(pass.cachedMeshCount, 1, "b vanished")
    pass.sync([])
    XCTAssertEqual(pass.cachedMeshCount, 0)
  }
}
