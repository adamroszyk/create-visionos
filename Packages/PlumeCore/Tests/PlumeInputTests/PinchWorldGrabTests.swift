import XCTest
import simd
@testable import PlumeInput
import PlumeMath

final class PinchWorldGrabTests: XCTestCase {
  /// A hand at `origin`, palm down, index pointing ahead, pinching (thumb on the index tip) or open.
  func hand(_ side: Chirality, at origin: Vec3, pinching: Bool) -> HandPose {
    var j: [HandJoint: Vec3] = [.wrist: .zero, .indexKnuckle: Vec3(-0.03, 0, -0.09), .middleKnuckle: Vec3(-0.01, 0, -0.09),
                                .indexTip: Vec3(-0.03, 0, -0.19), .middleTip: Vec3(-0.01, 0, -0.19)]
    j[.thumbTip] = pinching ? Vec3(-0.03, 0.002, -0.19) : Vec3(0.03, 0.04, -0.12)
    return HandPose(chirality: side, isTracked: true, joints: j.mapValues { $0 + origin })
  }

  /// Steps a grab; both hands may start it unless `allow` says otherwise.
  final class Rig {
    var grab = PinchWorldGrab()
    var t = 0.0
    var allow: (Chirality) -> Bool = { _ in true }
    let test: PinchWorldGrabTests
    init(_ test: PinchWorldGrabTests) { self.test = test }

    @discardableResult
    func frame(l: Vec3, lp: Bool, r: Vec3, rp: Bool) -> TrTransform? {
      defer { t += 1.0 / 90 }
      return grab.update(left: test.hand(.left, at: l, pinching: lp), right: test.hand(.right, at: r, pinching: rp),
                         time: t, canStart: allow)
    }
  }

  let L = Vec3(-0.2, 1, -0.4), R = Vec3(0.2, 1, -0.4)

  func testTwoPinchesScaleAboutTheHands() throws {
    let rig = Rig(self)
    for _ in 0 ..< 10 { rig.frame(l: L, lp: true, r: R, rp: true) }
    XCTAssertEqual(rig.grab.hold, .both)
    XCTAssertNil(rig.frame(l: L, lp: true, r: R, rp: true), "hands still: no change")
    // 0.4 m apart -> 0.6 m apart about the same midpoint: 1.5x, the midpoint stays put.
    let d = try XCTUnwrap(rig.frame(l: Vec3(-0.3, 1, -0.4), lp: true, r: Vec3(0.3, 1, -0.4), rp: true))
    XCTAssertEqual(d.scale, 1.5, accuracy: 1e-3)
    let mid = Vec3(-0.03, 1.001, -0.59)
    XCTAssertLessThan(simd_distance(d.multiplyPoint(mid), mid), 1e-3)
    // Squeezing back shrinks it again.
    let s = try XCTUnwrap(rig.frame(l: L, lp: true, r: R, rp: true))
    XCTAssertEqual(s.scale, 1 / 1.5, accuracy: 1e-3)
  }

  func testOnePinchCarriesWithoutScaling() throws {
    let rig = Rig(self)
    for _ in 0 ..< 10 { rig.frame(l: L, lp: false, r: R, rp: true) }
    XCTAssertEqual(rig.grab.hold, .right)
    let d = try XCTUnwrap(rig.frame(l: L, lp: false, r: R + Vec3(0.1, 0.05, 0), rp: true))
    XCTAssertEqual(d.scale, 1, accuracy: 1e-6)
    XCTAssertLessThan(simd_distance(d.translation, Vec3(0.1, 0.05, 0)), 1e-5)
  }

  func testAHandJoiningOrLeavingNeverJumps() {
    let rig = Rig(self)
    for _ in 0 ..< 10 { rig.frame(l: L, lp: false, r: R, rp: true) }
    // The left hand pinches somewhere else: the frame the hold changes gives no move.
    var joined = false
    for _ in 0 ..< 10 {
      let d = rig.frame(l: Vec3(-0.5, 1.2, -0.3), lp: true, r: R, rp: true)
      if rig.grab.hold == .both, !joined { XCTAssertNil(d); joined = true }
    }
    XCTAssertTrue(joined)
    for _ in 0 ..< 10 { rig.frame(l: L, lp: false, r: R, rp: false) }
    XCTAssertFalse(rig.grab.isGrabbing, "letting go of both ends the grab")
  }

  func testAPinchThePaletteClaimedDoesNotJoin() {
    let rig = Rig(self)
    rig.allow = { $0 == .left }
    for _ in 0 ..< 10 { rig.frame(l: L, lp: false, r: R, rp: true) }
    XCTAssertFalse(rig.grab.isGrabbing, "the right pinch was claimed (palette): no grab")
    // Allowing it later does not adopt a pinch already in progress: it must begin again.
    rig.allow = { _ in true }
    for _ in 0 ..< 5 { rig.frame(l: L, lp: false, r: R, rp: true) }
    XCTAssertFalse(rig.grab.isGrabbing)
    for _ in 0 ..< 10 { rig.frame(l: L, lp: false, r: R, rp: false) }
    for _ in 0 ..< 10 { rig.frame(l: L, lp: false, r: R, rp: true) }
    XCTAssertEqual(rig.grab.hold, .right)
  }
}
