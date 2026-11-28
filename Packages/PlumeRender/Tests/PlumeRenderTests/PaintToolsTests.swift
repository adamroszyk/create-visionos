// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// The painting hand's tools without a headset: mirror, straight edge, and the eraser and dropper probes, driven by the
// scripted circle-drawing hand.

import Foundation
import PlumeMath
import PlumeUI
import simd
import XCTest
@testable import PlumeRender

final class PaintToolsTests: XCTestCase {
  private final class Probes: @unchecked Sendable {
    private let lock = NSLock()
    private var items: [ToolProbe] = []
    func add(_ p: ToolProbe) { lock.lock(); items.append(p); lock.unlock() }
    var all: [ToolProbe] { lock.lock(); defer { lock.unlock() }; return items }
  }

  func testMirrorPaintsAReflectedTwinThatUndoesWithTheStroke() throws {
    let rig = try PaintRig(hands: PaintDemo.circleHands(), size: 0.4) { $0.mirror = true; $0.mirrorPlacement = 1 }
    rig.run(seconds: 2.2)
    let commits = rig.commits.all
    XCTAssertEqual(commits.count, 2, "the stroke and its mirror image")
    guard commits.count == 2 else { return }
    XCTAssertFalse(commits[0].continuesPreviousStroke)
    XCTAssertTrue(commits[1].continuesPreviousStroke, "one undo step for both")
    XCTAssertEqual(commits[0].record.controlPoints.count, commits[1].record.controlPoints.count)
    // Every mirrored point is the reflection of its partner: the midpoints lie on one plane, and the offsets are
    // all parallel to its normal.
    let a = commits[0].record.controlPoints.map(\.position), b = commits[1].record.controlPoints.map(\.position)
    let normal = simd_normalize(a[a.count / 2] - b[b.count / 2])
    let mid0 = (a[0] + b[0]) / 2
    for (p, q) in zip(a, b) {
      let d = p - q
      if simd_length(d) > 1e-3 { XCTAssertGreaterThan(abs(simd_dot(simd_normalize(d), normal)), 0.999) }
      XCTAssertEqual(simd_dot((p + q) / 2 - mid0, normal), 0, accuracy: 1e-3)
    }
  }

  func testStraightEdgeCommitsALine() throws {
    let rig = try PaintRig(hands: PaintDemo.circleHands(), size: 0.4) { $0.straightEdge = true }
    rig.run(seconds: 2.2)
    let c = try XCTUnwrap(rig.commits.all.first)
    XCTAssertEqual(rig.commits.all.count, 1)
    let pts = c.record.controlPoints.map(\.position)
    XCTAssertGreaterThan(pts.count, 2)
    let a = pts.first!, b = pts.last!
    let dir = simd_normalize(b - a)
    for p in pts {
      let off = (p - a) - simd_dot(p - a, dir) * dir
      XCTAssertLessThan(simd_length(off), 1e-3, "every point on the line from the start to the end")
    }
  }

  func testEraserReportsProbesAndPaintsNothing() throws {
    let probes = Probes()
    let rig = try PaintRig(hands: PaintDemo.circleHands(), size: 0.4) { $0.tool = .erase }
    rig.controller.onToolProbe = { probes.add($0) }
    rig.run(seconds: 2.2)
    XCTAssertTrue(rig.commits.all.isEmpty, "the eraser never paints")
    let all = probes.all
    XCTAssertGreaterThan(all.count, 5, "it follows the tip")
    XCTAssertEqual(all.first?.began, true)
    XCTAssertTrue(all.dropFirst().allSatisfy { !$0.began })
    XCTAssertTrue(all.allSatisfy { $0.tool == .erase && $0.radius > 0 })
  }

  func testDropperProbesOnce() throws {
    let probes = Probes()
    let rig = try PaintRig(hands: PaintDemo.circleHands(), size: 0.4) { $0.tool = .dropper }
    rig.controller.onToolProbe = { probes.add($0) }
    rig.run(seconds: 2.2)
    XCTAssertTrue(rig.commits.all.isEmpty)
    XCTAssertEqual(probes.all.count, 1)
  }
}
