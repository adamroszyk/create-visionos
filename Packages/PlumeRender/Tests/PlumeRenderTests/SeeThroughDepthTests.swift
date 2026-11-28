// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// The ghost-with-staircase-edges smudge seen on the headset (2026-10-19): see-through strokes (premultiplied alpha,
// alpha blend: the Castle preview, cursor rings, soft brushes) wrote neither depth nor a glow distance, so over
// passthrough their pixels had alpha but only a blocky guess at depth from the halo pyramid, or none (dropped by the
// compositor). They now write their glow distance, and every pixel with alpha carries their own depth.

import Metal
import XCTest
@testable import PlumeRender

final class SeeThroughDepthTests: XCTestCase {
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

  private func check(_ blend: BlendPreset, bloom: Bool) throws {
    let size = 128
    let quad = T.quad(brush: nil, blend: blend, rgba: (120, 120, 200, 110), z: 5, half: 0.6)
    let s = try T.render([quad], immersion: .mixed, size: size, bloom: bloom)
    let bytes = s.provider.rawBytes(slice: 0)
    let alpha = stride(from: 3, to: bytes.count, by: 4).map { bytes[$0] }
    let d = try depth(s)
    let visible = alpha.indices.filter { alpha[$0] > 1 }
    XCTAssertGreaterThan(visible.count, 0, "\(blend) drew nothing")
    let clipped = visible.filter { d[$0] <= 0 }
    XCTAssertEqual(clipped.count, 0, "\(blend), bloom \(bloom): \(clipped.count) of \(visible.count) see-through pixels have no depth")
    // Their own depth, the same across the quad (no blocks from the halo pyramid).
    let mid = size / 2
    let centre = d[mid * size + mid]
    XCTAssertGreaterThan(centre, 0)
    for i in visible where alpha[i] >= alpha[mid * size + mid] {
      XCTAssertEqual(d[i], centre, accuracy: 1e-3, "\(blend): pixel \(i) has a guessed depth")
    }
  }

  func testPremultipliedPixelsCarryTheirOwnDepth() throws {
    try check(.premultipliedAlpha, bloom: true)
    try check(.premultipliedAlpha, bloom: false)
  }

  func testAlphaBlendPixelsCarryTheirOwnDepth() throws {
    try check(.alphaBlend, bloom: true)
    try check(.alphaBlend, bloom: false)
  }
}
