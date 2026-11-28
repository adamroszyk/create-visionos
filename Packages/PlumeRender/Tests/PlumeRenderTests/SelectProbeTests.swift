// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// The Select tool's probes (room-and-sharing plan B1.4), driven by the scripted circle-drawing hand: began, moved
// every frame with the tip's canvas pose, ended on release; nothing is painted.

import Foundation
import PlumeMath
import PlumeUI
import simd
import XCTest
@testable import PlumeRender

final class SelectProbeTests: XCTestCase {
  private final class Probes: @unchecked Sendable {
    private let lock = NSLock()
    private var items: [ToolProbe] = []
    func add(_ p: ToolProbe) { lock.lock(); items.append(p); lock.unlock() }
    var all: [ToolProbe] { lock.lock(); defer { lock.unlock() }; return items }
  }

  func testSelectReportsBeganMovedEndedWithThePose() throws {
    let probes = Probes()
    let rig = try PaintRig(hands: PaintDemo.circleHands(), size: 0.4) { $0.tool = .select }
    rig.controller.onToolProbe = { probes.add($0) }
    rig.run(seconds: 2.2)
    XCTAssertTrue(rig.commits.all.isEmpty, "selecting never paints")
    let all = probes.all
    XCTAssertGreaterThan(all.count, 5)
    XCTAssertEqual(all.first?.phase, .began)
    XCTAssertEqual(all.last?.phase, .ended, "the release is reported, so the app can commit a move")
    XCTAssertTrue(all.dropFirst().dropLast().allSatisfy { $0.phase == .moved })
    XCTAssertTrue(all.allSatisfy { $0.tool == .select && $0.radius > 0 && $0.secondary == nil })
    for p in all {
      XCTAssertEqual(p.pose.translation, p.center, "the pose is where the probe is")
      XCTAssertEqual(simd_length(p.pose.rotation.vector), 1, accuracy: 1e-3)
    }
    // The circle moves the tip: the poses differ.
    XCTAssertGreaterThan(simd_distance(all.first!.center, all[all.count / 2].center), 0.05)
  }

  func testOldProbesStillDefaultTheirPhase() {
    XCTAssertEqual(ToolProbe(tool: .erase, center: .zero, radius: 1, began: true).phase, .began)
    XCTAssertEqual(ToolProbe(tool: .erase, center: SIMD3(1, 2, 3), radius: 1, began: false).phase, .moved)
    XCTAssertEqual(ToolProbe(tool: .erase, center: SIMD3(1, 2, 3), radius: 1, began: false).pose.translation, SIMD3(1, 2, 3))
  }
}
