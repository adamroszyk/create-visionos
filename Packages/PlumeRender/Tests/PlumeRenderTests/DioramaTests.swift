// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// Dioramas: the framing and orbit camera (pure math), and renders of fixtures on the Mac GPU: the sketch shows,
// turning the camera changes the picture, stills decode as PNG, and the live path draws into a texture it is given.

import BrushKit
import CoreGraphics
import ImageIO
import Metal
import PlumeMath
import XCTest
import simd
@testable import PlumeRender

final class DioramaFramingTests: XCTestCase {
  func testTheSketchCentreLandsOnTheOriginAndTheSphereHasTheShownRadius() {
    let f = DioramaFraming(boundsMin: SIMD3(-10, 4, 2), boundsMax: SIMD3(30, 24, 22), shownRadius: 0.5)
    XCTAssertEqual(f.centerTb, SIMD3(10, 14, 12))
    // The centre of the bounds is the world origin.
    let c = f.worldFromTbRoom * SIMD4<Float>(f.centerTb, 1)
    XCTAssertEqual(simd_length(SIMD3(c.x, c.y, c.z)), 0, accuracy: 1e-4)
    // A point at the bounding sphere's radius is `shownRadius` metres from the origin.
    let corner = f.worldFromTbRoom * SIMD4<Float>(SIMD3<Float>(30, 24, 22), 1)
    XCTAssertEqual(simd_length(SIMD3(corner.x, corner.y, corner.z)), 0.5, accuracy: 1e-3)
  }

  func testAnEmptyOrDegenerateSketchStillFrames() {
    for (lo, hi) in [(SIMD3<Float>.zero, SIMD3<Float>.zero),
                     (SIMD3<Float>(repeating: .infinity), SIMD3<Float>(repeating: -.infinity)),
                     (SIMD3<Float>(1, 1, 1), SIMD3<Float>(1, 1, 1))] {
      let f = DioramaFraming(boundsMin: lo, boundsMax: hi)
      XCTAssertGreaterThanOrEqual(f.radiusDm, 1)
      XCTAssertTrue(f.metersPerDecimetre.isFinite && f.metersPerDecimetre > 0)
      XCTAssertTrue(f.worldFromTbRoom.columns.3.x.isFinite)
    }
  }

  func testTheCameraLooksAtTheOriginFromTheOrbitSphere() {
    let f = DioramaFraming(boundsMin: SIMD3(-5, 0, -5), boundsMax: SIMD3(5, 10, 5))
    for (yaw, pitch) in [(Float(0), Float(0.3)), (1.2, 0.8), (-2.5, 0.0), (3.0, 1.2)] {
      let cam = DioramaCamera(yaw: yaw, pitch: pitch)
      let pose = cam.headPose(framing: f, aspect: 4.0 / 3.0)
      let eye = SIMD3(pose.columns.3.x, pose.columns.3.y, pose.columns.3.z)
      let forward = -SIMD3(pose.columns.2.x, pose.columns.2.y, pose.columns.2.z)
      XCTAssertEqual(simd_dot(forward, simd_normalize(-eye)), 1, accuracy: 1e-4, "looks at the origin")
      // Right-handed and upright.
      let right = SIMD3(pose.columns.0.x, pose.columns.0.y, pose.columns.0.z)
      XCTAssertEqual(right.y, 0, accuracy: 1e-5, "no roll")
      XCTAssertGreaterThan(pose.columns.1.y, 0, "up stays up")
      XCTAssertEqual(simd_length(eye), simd_length(DioramaCamera(yaw: 0, pitch: 0).headPose(framing: f, aspect: 4.0 / 3.0).columns.3.xyz), accuracy: 1e-4,
                     "the distance does not depend on the angles")
    }
    // Yaw 0 looks from +Z toward the origin.
    let front = DioramaCamera(yaw: 0, pitch: 0).headPose(framing: f, aspect: 1)
    XCTAssertGreaterThan(front.columns.3.z, 0)
    XCTAssertEqual(front.columns.3.x, 0, accuracy: 1e-5)
  }

  func testAWideViewComesBackToFitTheSphereAcrossTheNarrowSide() {
    let f = DioramaFraming(boundsMin: SIMD3(-5, 0, -5), boundsMax: SIMD3(5, 10, 5))
    let landscape = DioramaCamera().headPose(framing: f, aspect: 2).columns.3
    let portrait = DioramaCamera().headPose(framing: f, aspect: 0.5).columns.3
    XCTAssertGreaterThan(simd_length(portrait.xyz), simd_length(landscape.xyz), "a narrow view needs more distance")
  }

  func testOrbitingClampsTheTiltAndTheZoom() {
    var c = DioramaCamera()
    c = c.orbited(dx: 100, dy: 100_000)
    XCTAssertEqual(c.pitch, DioramaCamera.pitchRange.upperBound)
    c = c.orbited(dx: 0, dy: -1_000_000)
    XCTAssertEqual(c.pitch, DioramaCamera.pitchRange.lowerBound)
    XCTAssertEqual(DioramaCamera().orbited(dx: 100, dy: 0).yaw, DioramaCamera().yaw + 0.8, accuracy: 1e-5)
    XCTAssertEqual(DioramaCamera().orbited(dx: 0, dy: 0, pinch: 1000).zoom, DioramaCamera.zoomRange.lowerBound)
    XCTAssertEqual(DioramaCamera().orbited(dx: 0, dy: 0, pinch: 0.0001).zoom, DioramaCamera.zoomRange.upperBound)
  }
}

private extension SIMD4 where Scalar == Float {
  var xyz: SIMD3<Float> { SIMD3(x, y, z) }
}

final class DioramaRenderTests: XCTestCase {
  private func load(_ name: String) throws -> LoadedSketch {
    try SketchLoader.load(url: RenderTestSupport.fixtures.appendingPathComponent("PerfTest/\(name).tilt"))
  }

  private func renderer(textureRoot: URL? = RenderTestSupport.brushTextures) throws -> DioramaRenderer {
    try DioramaRenderer(textureRoot: textureRoot)
  }

  /// Fraction of pixels that differ clearly from the picture's corner pixel (the backdrop).
  private func coverage(_ image: CGImage) -> Double {
    guard let data = image.dataProvider?.data, let p = CFDataGetBytePtr(data) else { return 0 }
    let bpp = image.bitsPerPixel / 8
    var different = 0
    for i in 0 ..< image.width * image.height {
      let o = i * bpp
      if abs(Int(p[o]) - Int(p[0])) + abs(Int(p[o + 1]) - Int(p[1])) + abs(Int(p[o + 2]) - Int(p[2])) > 40 { different += 1 }
    }
    return Double(different) / Double(image.width * image.height)
  }

  private func bytes(_ image: CGImage) -> Data { (image.dataProvider?.data as Data?) ?? Data() }

  func testAStillShowsTheSketchAndWaitsForEveryStroke() throws {
    let sketch = try load("Marker")
    let r = try renderer()
    r.show(sketch, environment: nil)
    let image = try XCTUnwrap(r.renderImage(width: 320, height: 240))
    XCTAssertEqual(image.width, 320)
    XCTAssertEqual(image.height, 240)
    XCTAssertTrue(r.hasAllStrokes)
    XCTAssertEqual(r.uploadProgress.uploaded, sketch.strokes.count)
    XCTAssertGreaterThan(coverage(image), 0.01, "the strokes are on screen")
  }

  func testTurningTheCameraChangesThePicture() throws {
    let r = try renderer()
    r.show(try load("Light"), environment: nil)
    let a = try XCTUnwrap(r.renderImage(width: 200, height: 150, camera: DioramaCamera(yaw: 0.2)))
    let b = try XCTUnwrap(r.renderImage(width: 200, height: 150, camera: DioramaCamera(yaw: 2.4)))
    XCTAssertNotEqual(bytes(a), bytes(b))
    let again = try XCTUnwrap(r.renderImage(width: 200, height: 150, camera: DioramaCamera(yaw: 0.2)))
    XCTAssertEqual(bytes(a), bytes(again), "a still with the same camera is repeatable (the clock is frozen)")
  }

  func testTheSceneJoinsTheDioramaAndLoads() throws {
    let r = try renderer()
    let scenes = try EnvironmentCatalog.bundled()
    let standard = try XCTUnwrap(scenes.first { $0.name == "Standard" })
    r.show(try load("Marker"), environment: nil)
    let bare = try XCTUnwrap(r.renderImage(width: 240, height: 180))
    r.show(try load("Marker"), environment: standard)
    let staged = try XCTUnwrap(r.renderImage(width: 240, height: 180))
    XCTAssertNotEqual(bytes(bare), bytes(staged), "the stage and sky change the picture")
    XCTAssertTrue(r.engine.environmentStatus.active)
  }

  func testPNGIsAnSRGBImageOfTheRequestedSize() throws {
    let r = try renderer()
    r.show(try load("Marker"), environment: nil)
    let png = try XCTUnwrap(r.pngData(width: 256, height: 192))
    let source = try XCTUnwrap(CGImageSourceCreateWithData(png as CFData, nil))
    let image = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil))
    XCTAssertEqual(image.width, 256)
    XCTAssertEqual(image.height, 192)
    XCTAssertEqual(image.colorSpace?.name as String?, CGColorSpace.sRGB as String)
  }

  func testTheLivePathDrawsIntoATextureItIsGiven() throws {
    let r = try renderer()
    let sketch = try load("Marker")
    r.show(sketch, environment: nil)
    let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: DioramaRenderer.colorFormat, width: 256, height: 192, mipmapped: false)
    d.usage = [.renderTarget, .shaderRead]
    d.storageMode = .shared
    let texture = try XCTUnwrap(r.renderDevice.device.makeTexture(descriptor: d))
    var frames = 0
    while !r.hasAllStrokes, frames < 2000 {
      r.render(into: texture, camera: DioramaCamera())
      frames += 1
    }
    r.render(into: texture, camera: DioramaCamera())
    let cb = try XCTUnwrap(r.renderDevice.queue.makeCommandBuffer())
    cb.commit()
    cb.waitUntilCompleted()
    var pixels = [UInt8](repeating: 0, count: 256 * 192 * 4)
    texture.getBytes(&pixels, bytesPerRow: 256 * 4, from: MTLRegionMake2D(0, 0, 256, 192), mipmapLevel: 0)
    let lit = stride(from: 0, to: pixels.count, by: 4).filter { Int(pixels[$0]) + Int(pixels[$0 + 1]) + Int(pixels[$0 + 2]) > 60 }.count
    XCTAssertGreaterThan(lit, 200, "the sketch was drawn into the given texture")
    XCTAssertTrue(r.hasAllStrokes)
  }

  func testClearEmptiesTheDiorama() throws {
    let r = try renderer()
    r.show(try load("Marker"), environment: nil)
    XCTAssertGreaterThan(r.uploadProgress.total, 0)
    r.clear()
    XCTAssertEqual(r.uploadProgress.total, 0)
    let image = try XCTUnwrap(r.renderImage(width: 160, height: 120))
    XCTAssertLessThan(coverage(image), 0.005, "nothing to draw")
  }
}
