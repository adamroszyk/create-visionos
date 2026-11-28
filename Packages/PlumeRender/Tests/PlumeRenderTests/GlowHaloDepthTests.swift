// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// RPL-08: over passthrough the compositor shows a pixel only with a depth. Bloom spreads an additive stroke's light past
// the quads that drew it; those halo pixels had alpha but no depth, so the glow was cut off along each quad (the
// rectangular smudges around Light on the headset). Every pixel with alpha must now carry a depth, and a halo pixel
// takes the depth of the stroke it glows from.

import Metal
import XCTest
@testable import PlumeRender

final class GlowHaloDepthTests: XCTestCase {
  private typealias T = RenderTestSupport

  private func depth(_ s: T.Scene) throws -> [Float] {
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

  /// A small bright additive quad in the middle of the frame, with bloom, over passthrough.
  private func scene() throws -> (alpha: [UInt8], depth: [Float], size: Int) {
    let size = 128
    let quad = T.quad(brush: nil, blend: .additive, rgba: (255, 255, 255, 255), z: 5, half: 0.6)
    let s = try T.render([quad], immersion: .mixed, size: size, bloom: true)
    let bytes = s.provider.rawBytes(slice: 0)
    let alpha = stride(from: 3, to: bytes.count, by: 4).map { bytes[$0] }
    return (alpha, try depth(s), size)
  }

  func testEveryPixelWithAlphaHasADepth() throws {
    let (alpha, depth, _) = try scene()
    let visible = alpha.indices.filter { alpha[$0] > 1 }
    XCTAssertGreaterThan(visible.count, 0)
    let clipped = visible.filter { depth[$0] <= 0 }
    XCTAssertEqual(clipped.count, 0, "\(clipped.count) of \(visible.count) glowing pixels have no depth (the compositor drops them)")
  }

  func testTheHaloReachesPastTheQuadWithTheStrokesDepth() throws {
    let (alpha, depth, size) = try scene()
    let mid = size / 2
    let centre = depth[mid * size + mid]
    XCTAssertGreaterThan(centre, 0)
    // Walk right from the centre to the last pixel with a depth: the halo goes well past the quad's edge.
    var x = mid
    while x + 1 < size, depth[mid * size + x + 1] > 0 { x += 1 }
    var quadEdge = mid
    while quadEdge + 1 < size, alpha[mid * size + quadEdge + 1] >= alpha[mid * size + mid] { quadEdge += 1 }
    XCTAssertGreaterThan(x, quadEdge + 2, "halo depth extends beyond the stroke")
    XCTAssertEqual(depth[mid * size + x], centre, accuracy: 0.01, "a halo pixel takes the depth of its stroke")
  }
}
