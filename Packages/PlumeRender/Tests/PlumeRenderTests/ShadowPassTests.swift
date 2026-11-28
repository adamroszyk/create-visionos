// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// Strokes cast shadows on the real surfaces plane detection reports (ShadowPass): the light fit, and on the Mac GPU
// that a castle drawn over a pretend table darkens the table, only where it stands and only when there is a table.

import BrushKit
import Foundation
import PlumeInput
import PlumeMath
import simd
import XCTest
@testable import PlumeRender

final class ShadowPassTests: XCTestCase {
  let table = SupportSurface(height: 0.75, center: SIMD2(0, -0.9), size: SIMD2(1.6, 1.0))

  func testTheLightFallsMostlyDownLeaningAwayFromTheSceneLight() {
    let d = ShadowPass.shadowDirection(towardLightWorld: simd_normalize(SIMD3(1, 1, 0)), lean: 0.6)
    XCTAssertLessThan(d.y, -0.8)
    XCTAssertLessThan(d.x, -0.3, "shadows fall away from the light")
    XCTAssertEqual(ShadowPass.shadowDirection(towardLightWorld: SIMD3(0, 1, 0), lean: 0.6), SIMD3(0, -1, 0))
  }

  func testTheMapCoversTheTableAndWhatStandsOnIt() throws {
    let dir = ShadowPass.shadowDirection(towardLightWorld: simd_normalize(SIMD3(0.3, 1, 0.2)), lean: 0.6)
    let m = try XCTUnwrap(ShadowPass.lightClipFromWorld(dir: dir, surfaces: [table], head: SIMD3(0, 1.6, 0),
                                                        reach: 4, height: 2.5))
    for p in [SIMD3<Float>(0.8, 0.75, -0.4), SIMD3(-0.8, 0.75, -1.4), SIMD3(0, 2.0, -0.9)] {
      let c = m * SIMD4(p, 1)
      XCTAssertLessThanOrEqual(abs(c.x), 1.0001, "\(p)")
      XCTAssertLessThanOrEqual(abs(c.y), 1.0001, "\(p)")
      XCTAssertTrue((0 ... 1).contains(c.z), "\(p)")
    }
    // Higher is nearer the light.
    XCTAssertLessThan((m * SIMD4(0, 1.5, -0.9, 1)).z, (m * SIMD4(0, 0.76, -0.9, 1)).z)
  }

  func testOnlyNearbySurfacesReceive() {
    let far = SupportSurface(height: 0, center: SIMD2(9, 9), size: SIMD2(1, 1))
    XCTAssertEqual(ShadowPass.receivers([far, table], head: SIMD3(0, 1.6, 0), reach: 4), [table])
  }

  /// Mean darkness (premultiplied alpha over passthrough) of the table region below the hand, with and without
  /// the table reported.
  func testADrawnWallDarkensTheTableUnderItAndNothingWithoutATable() throws {
    // A hand drawing a 20 cm line 3 cm over a table at 1.30 m, so the wall lands on the table.
    let hands = PaintDemo.scriptedHand(pinches: [0.3 ... 0.9]) { t in
      let u = Float(max(0, min(1, (t - 0.3) / 0.6)))
      return Vec3(-0.1 + 0.2 * u, 1.33, -0.5)
    }
    let surface = SupportSurface(height: 1.30, center: SIMD2(0, -0.5), size: SIMD2(1.2, 0.8))
    var rs = RenderSettings()
    rs.immersion = .mixed
    rs.placement = .worldOrigin
    let rd = try RenderDevice()
    let catalog = try BrushCatalog.bundled()
    let wall = try XCTUnwrap(catalog.descriptor(named: "CastleWall"))
    var ps = PaintSettings(brush: wall.guid, color: SIMD4(0.9, 0.85, 0.75, 1), size: 0.3)
    ps.paintingEnabled = true
    let controller = StrokeController(catalog: catalog, hands: hands, settings: PaintSettingsBox(ps))
    controller.surfaces = { [surface] }
    let engine = RenderEngine(renderDevice: rd, settings: rs)
    engine.inbox.post(.resetSketch(boundsMin: .zero, boundsMax: .zero))
    engine.inbox.post(.setPlacement(.worldOrigin))
    engine.inbox.post(.setLiveStrokeSource(controller))
    let provider = OffscreenViewProvider(device: rd.device, width: 320, height: 320)
    // Looking down at the table from 45 cm above and behind the wall.
    provider.headPose = RenderEngine.translation(SIMD3(0, 1.75, 0.0)) * simd_float4x4(simd_quatf(angle: -0.8, axis: SIMD3(1, 0, 0)))
    provider.supportSurfaces = [surface]
    func frame() -> [UInt8] {
      for _ in 0 ..< 3 { engine.renderOnce(on: provider) }
      let cb = rd.queue.makeCommandBuffer()!
      cb.commit(); cb.waitUntilCompleted()
      return provider.rawBytes()
    }
    for _ in 0 ..< 120 { engine.renderOnce(on: provider) }   // draw the wall (1.3 s at 90 Hz)
    let withTable = frame()
    provider.supportSurfaces = []
    let without = frame()

    // Pixels that are pure darkening (black, partly covering): the shadow.
    func shadowPixels(_ px: [UInt8]) -> Int {
      stride(from: 0, to: px.count, by: 4).filter { i in
        let a = Int(px[i + 3]), rgb = Int(px[i]) + Int(px[i + 1]) + Int(px[i + 2])
        return a > 12 && a < 200 && rgb < 12
      }.count
    }
    XCTAssertGreaterThan(shadowPixels(withTable), 50, "the table darkens under and beside the wall")
    XCTAssertEqual(shadowPixels(without), 0, "no table reported: nothing to cast on")
  }
}
