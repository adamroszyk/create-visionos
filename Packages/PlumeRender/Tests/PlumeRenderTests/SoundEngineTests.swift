// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// The sound engine through a real AVAudioEngine rendering offline on the Mac: the graph is wired, a cue is audible, it
// comes from the side it was placed on, and a switched-off engine is silent. Nothing here needs a speaker.

import AVFAudio
import PlumeMath
import PlumeUI
import XCTest
@testable import PlumeRender

final class SoundEngineTests: XCTestCase {
  private func engine() throws -> SoundEngine {
    let e = SoundEngine(offline: true)
    try XCTSkipUnless(e.start(), "no audio engine on this machine")
    e.setListener(position: .zero, forward: Vec3(0, 0, -1))
    return e
  }

  /// Energy (sum of squares) of each channel.
  private func energy(_ b: AVAudioPCMBuffer) -> (left: Double, right: Double) {
    var l = 0.0, r = 0.0
    let n = Int(b.frameLength)
    for i in 0 ..< n {
      l += Double(b.floatChannelData![0][i] * b.floatChannelData![0][i])
      r += Double(b.floatChannelData![1][i] * b.floatChannelData![1][i])
    }
    return (l, r)
  }

  func testACueIsAudible() throws {
    let e = try engine()
    e.play(SoundCue(.confirm, at: Vec3(0, 0, -0.5)))
    let out = try XCTUnwrap(e.renderOffline(seconds: 0.6))
    let en = energy(out)
    XCTAssertGreaterThan(en.left + en.right, 1e-4, "the cue came out of the graph")
    let peak = (0 ..< Int(out.frameLength)).map { max(abs(out.floatChannelData![0][$0]), abs(out.floatChannelData![1][$0])) }.max()!
    XCTAssertLessThanOrEqual(peak, 0.5, "UI sounds stay quiet")
    XCTAssertEqual(e.playedCount, 1)
  }

  func testACueComesFromTheSideItWasPlacedOn() throws {
    let left = try engine()
    left.play(SoundCue(.confirm, at: Vec3(-1, 0, -0.3)))
    let l = energy(try XCTUnwrap(left.renderOffline(seconds: 0.6)))
    XCTAssertGreaterThan(l.left, l.right * 1.5, "from the left: \(l)")

    let right = try engine()
    right.play(SoundCue(.confirm, at: Vec3(1, 0, -0.3)))
    let r = energy(try XCTUnwrap(right.renderOffline(seconds: 0.6)))
    XCTAssertGreaterThan(r.right, r.left * 1.5, "from the right: \(r)")
  }

  func testTheListenerTurningMovesTheSound() throws {
    // The same world position, but the listener now faces +X: a source at -X is behind, one at -Z is on the left.
    let e = SoundEngine(offline: true)
    try XCTSkipUnless(e.start())
    e.setListener(position: .zero, forward: Vec3(1, 0, 0))
    e.play(SoundCue(.confirm, at: Vec3(0, 0, -1)))
    let en = energy(try XCTUnwrap(e.renderOffline(seconds: 0.6)))
    XCTAssertGreaterThan(en.left, en.right * 1.5, "facing +X, the -Z side is the left ear: \(en)")
  }

  func testASwitchedOffEngineIsSilentAndCountsNothing() throws {
    let e = try engine()
    e.isEnabled = false
    e.play(SoundCue(.confirm, at: Vec3(0, 0, -0.5)))
    let en = energy(try XCTUnwrap(e.renderOffline(seconds: 0.3)))
    XCTAssertEqual(en.left + en.right, 0, accuracy: 1e-12)
    XCTAssertEqual(e.playedCount, 0)
  }

  func testAnEngineThatIsNotRunningDropsCues() {
    let e = SoundEngine(offline: true)
    e.play(SoundCue(.press))
    XCTAssertEqual(e.playedCount, 0)
  }

  func testEveryCueIsRenderedIntoTheCacheInTheBackground() throws {
    let e = try engine()
    let want = Set(CueSynth.warmKinds.map(CueSynth.cacheKey(for:))).count
    let deadline = Date().addingTimeInterval(120)
    while e.cachedCount < want, Date() < deadline { Thread.sleep(forTimeInterval: 0.05) }
    XCTAssertEqual(e.cachedCount, want, "all \(want) distinct sounds are ready before anyone asks for them")
  }

  func testCuesWithoutAPositionComeFromInFrontOfTheListener() throws {
    let e = try engine()
    e.play(SoundCue(.enter))
    let en = energy(try XCTUnwrap(e.renderOffline(seconds: 1.3)))
    XCTAssertGreaterThan(en.left + en.right, 1e-4)
    XCTAssertLessThan(abs(en.left - en.right) / (en.left + en.right), 0.25, "centred, not off to one side: \(en)")
  }
}
