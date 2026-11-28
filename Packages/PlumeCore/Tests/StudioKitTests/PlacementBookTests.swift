// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.

import Foundation
import simd
import XCTest
@testable import StudioKit

final class PlacementBookTests: XCTestCase {
  /// A sketch frame like the renderer's: Unity-to-visionOS reflection, 0.1 scale, turned 30 degrees, 1.3 m ahead.
  let scene: simd_float4x4 = {
    let yaw = simd_float4x4(simd_quatf(angle: .pi / 6, axis: SIMD3(0, 1, 0)))
    var t = matrix_identity_float4x4
    t.columns.3 = SIMD4(0.4, 1.1, -1.3, 1)
    let flip = simd_float4x4(diagonal: SIMD4(1, 1, -1, 1))
    let s = simd_float4x4(diagonal: SIMD4(0.1, 0.1, 0.1, 1))
    return t * yaw * flip * s
  }()

  func assertClose(_ a: simd_float4x4, _ b: simd_float4x4, _ accuracy: Float = 1e-5, line: UInt = #line) {
    for c in 0 ..< 4 {
      for r in 0 ..< 4 {
        XCTAssertEqual(a[c][r], b[c][r], accuracy: accuracy, "[\(c)][\(r)]", line: line)
      }
    }
  }

  func testTheAnchorIsRigidAndUprightAndTheSplitRecomposes() {
    let (anchor, rest) = PlacementBook.anchorPose(forScene: scene)
    XCTAssertEqual(simd_determinant(anchor), 1, accuracy: 1e-5, "a WorldAnchor pose is a proper rotation")
    XCTAssertEqual(anchor.columns.1, SIMD4(0, 1, 0, 0), "gravity aligned")
    XCTAssertEqual(anchor.columns.3, scene.columns.3, "at the sketch origin")
    assertClose(anchor * rest, scene)
  }

  func testPinsRoundTripThroughJSON() throws {
    var book = PlacementBook()
    let id = UUID()
    let (_, rest) = PlacementBook.anchorPose(forScene: scene)
    let saved = Date(timeIntervalSince1970: 1_800_000_000)
    XCTAssertNil(book.setPin(.init(anchorID: id, anchorFromScene: rest, savedAt: saved), for: "Castle.tilt"))
    let again = try PlacementBook(data: book.encoded())
    XCTAssertEqual(again, book)
    let pin = try XCTUnwrap(again.pin(for: "Castle.tilt"))
    XCTAssertEqual(pin.anchorID, id)
    assertClose(pin.anchorFromSceneMatrix, rest)
    XCTAssertEqual(again.key(forAnchor: id), "Castle.tilt")
  }

  func testRepinningReturnsTheOldAnchorAndRenameFollows() {
    var book = PlacementBook()
    let a = UUID(), b = UUID()
    book.setPin(.init(anchorID: a, anchorFromScene: matrix_identity_float4x4, savedAt: Date()), for: "One.tilt")
    let old = book.setPin(.init(anchorID: b, anchorFromScene: matrix_identity_float4x4, savedAt: Date()), for: "One.tilt")
    XCTAssertEqual(old?.anchorID, a)
    book.rename("One.tilt", to: "Two.tilt")
    XCTAssertNil(book.pin(for: "One.tilt"))
    XCTAssertEqual(book.pin(for: "Two.tilt")?.anchorID, b)
    XCTAssertEqual(book.removePin(for: "Two.tilt")?.anchorID, b)
    XCTAssertTrue(book.isEmpty)
  }

  func testPruneDropsDeletedSketchesAndOldPins() {
    var book = PlacementBook()
    let now = Date(timeIntervalSince1970: 1_800_000_000)
    book.setPin(.init(anchorID: UUID(), anchorFromScene: matrix_identity_float4x4, savedAt: now), for: "Kept.tilt")
    book.setPin(.init(anchorID: UUID(), anchorFromScene: matrix_identity_float4x4, savedAt: now), for: "Gone.tilt")
    book.setPin(.init(anchorID: UUID(), anchorFromScene: matrix_identity_float4x4, savedAt: now.addingTimeInterval(-400 * 86400)),
                for: "Old.tilt")
    let dropped = book.prune(existing: ["Kept.tilt", "Old.tilt"], now: now, maxAge: 365 * 86400)
    XCTAssertEqual(dropped.count, 2)
    XCTAssertEqual(Array(book.pins.keys), ["Kept.tilt"])
  }

  func testLoadIsForgivingAndSaveIsReadable() throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("PlacementBookTests-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: dir) }
    let url = dir.appendingPathComponent(PlacementBook.fileName)
    XCTAssertTrue(PlacementBook.load(from: url).isEmpty, "missing file: empty book")
    var book = PlacementBook()
    book.setPin(.init(anchorID: UUID(), anchorFromScene: scene, savedAt: Date(timeIntervalSince1970: 0)), for: "A.tilt")
    try book.save(to: url)
    XCTAssertEqual(PlacementBook.load(from: url), book)
    try Data("not json".utf8).write(to: url)
    XCTAssertTrue(PlacementBook.load(from: url).isEmpty, "a corrupt book only loses pins")
  }
}
