// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// Full immersion and the compositor's depth rule. CompositorServices clips content outside the
// near/far range, and reverse-Z depth 0 is the far plane, so a pixel with depth 0 is not shown
// even when its colour and alpha are right. Additive brushes (20 of the 48 picker brushes, Light
// the default) write no geometry depth, and the cleared backdrop has none either, so on the
// headset in full immersion those strokes and the backdrop were missing; only opaque and cut-out
// strokes and the brush cursor showed. In full immersion every pixel must carry a valid depth.

import Metal
import XCTest
@testable import PlumeRender

final class FullImmersionDepthTests: XCTestCase {
  private typealias T = RenderTestSupport

  /// Reverse-Z depth of the offscreen drawable (0 = far plane / nothing), row-major.
  private func depthPixels(_ s: T.Scene) throws -> [Float] {
    let tex = s.provider.depthTexture
    let w = tex.width, h = tex.height
    let buf = try XCTUnwrap(s.rd.device.makeBuffer(length: w * h * 4, options: .storageModeShared))
    let cb = s.rd.queue.makeCommandBuffer()!
    let blit = cb.makeBlitCommandEncoder()!
    blit.copy(from: tex, sourceSlice: 0, sourceLevel: 0, sourceOrigin: MTLOrigin(x: 0, y: 0, z: 0),
              sourceSize: MTLSize(width: w, height: h, depth: 1), to: buf, destinationOffset: 0,
              destinationBytesPerRow: w * 4, destinationBytesPerImage: w * h * 4)
    blit.endEncoding()
    cb.commit(); cb.waitUntilCompleted()
    return Array(UnsafeBufferPointer(start: buf.contents().assumingMemoryBound(to: Float.self), count: w * h))
  }

  /// An additive quad in the middle of the frame (about a quarter of it) over an empty backdrop.
  private func scene(_ blend: BlendPreset, immersion: ImmersionMode, fullDepth: Bool = true) throws -> (T.Scene, [Float]) {
    let quad = T.quad(brush: nil, blend: blend, rgba: (255, 255, 255, 255), z: 5, half: 2.5)
    let s = try T.render([quad], immersion: immersion, size: 128, fullImmersionDepth: fullDepth)
    return (s, try depthPixels(s))
  }

  private func center(_ d: [Float]) -> Float { d[64 * 128 + 64] }
  private func corner(_ d: [Float]) -> Float { d[2 * 128 + 2] }

  func testFullImmersionGivesEveryPixelADepth() throws {
    for blend in [BlendPreset.additive, .additiveSrcAlpha, .opaque] {
      let (_, d) = try scene(blend, immersion: .full)
      XCTAssertEqual(d.filter { $0 <= 0 }.count, 0, "\(blend): no pixel may keep depth 0 (clipped by the compositor)")
      XCTAssertGreaterThan(center(d), 0.001, "\(blend): the stroke is nearer than the backdrop")
    }
  }

  func testAdditivePixelsGetTheirGlowDepthNotTheBackdropDepth() throws {
    let (_, d) = try scene(.additive, immersion: .full)
    // The quad is 0.5 m away with near 0.05: reverse-Z depth ~ near / distance = 0.1.
    XCTAssertEqual(center(d), 0.05 / 0.5, accuracy: 0.01, "glow depth is the quad's own distance")
    XCTAssertEqual(corner(d), 0.001, accuracy: 1e-6, "the empty backdrop sits at the far backdrop depth")
  }

  func testBackdropNeverCoversGeometry() throws {
    let (_, d) = try scene(.opaque, immersion: .full)
    XCTAssertEqual(center(d), 0.05 / 0.5, accuracy: 0.01, "opaque depth is untouched by the backdrop fill")
    XCTAssertEqual(corner(d), 0.001, accuracy: 1e-6)
  }

  /// The old behaviour, kept switchable (`-PlumeFullDepth NO`) to compare on the headset.
  func testSwitchingTheFixOffRestoresDepthZeroForAdditiveAndBackdrop() throws {
    let (_, d) = try scene(.additive, immersion: .full, fullDepth: false)
    XCTAssertEqual(center(d), 0, "additive pixels have no depth without the fix")
    XCTAssertEqual(corner(d), 0, "the backdrop has no depth without the fix")
  }

  /// Mixed immersion keeps its contract: empty space stays depth 0 (alpha 0, passthrough shows).
  func testMixedImmersionBackdropStaysEmpty() throws {
    let (_, d) = try scene(.additive, immersion: .mixed)
    XCTAssertEqual(corner(d), 0, "no backdrop depth in mixed immersion")
    XCTAssertGreaterThan(center(d), 0, "glow depth still lands on additive pixels")
  }
}
