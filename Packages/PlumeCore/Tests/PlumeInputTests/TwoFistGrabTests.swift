import XCTest
import simd
@testable import PlumeInput
import PlumeMath

final class TwoFistGrabTests: XCTestCase {
  enum Shape { case open, fist, pinch }

  /// A hand 9 cm long (wrist to middle knuckle) at `origin`, palm facing down, in the given shape.
  func hand(_ side: Chirality, at origin: Vec3, _ shape: Shape) -> HandPose {
    var j: [HandJoint: Vec3] = [.wrist: .zero]
    let xs: [(HandJoint, HandJoint, Float)] = [(.indexKnuckle, .indexTip, -0.03), (.middleKnuckle, .middleTip, -0.01),
                                               (.ringKnuckle, .ringTip, 0.01), (.littleKnuckle, .littleTip, 0.03)]
    for (knuckle, tip, x) in xs {
      j[knuckle] = Vec3(x, 0, -0.09)
      let extended = shape == .open || (shape == .pinch && tip == .indexTip)
      j[tip] = extended ? Vec3(x, 0, -0.19) : Vec3(x, 0.03, -0.05)
    }
    j[.thumbTip] = shape == .pinch ? Vec3(-0.03, 0.0, -0.19) : Vec3(-0.05, 0.02, -0.07)
    return HandPose(chirality: side, isTracked: true, joints: j.mapValues { $0 + origin })
  }

  func testFistCurlTellsAFistFromAnOpenHandAndAPinch() {
    XCTAssertEqual(hand(.left, at: .zero, .open).fistCurl ?? 1, 0, accuracy: 0.01)
    XCTAssertGreaterThan(hand(.left, at: .zero, .fist).fistCurl ?? 0, 0.9)
    XCTAssertLessThan(hand(.left, at: .zero, .pinch).fistCurl ?? 1, 0.1, "an extended index must not read as a fist")
    XCTAssertNil(HandPose(chirality: .left, isTracked: true, joints: [:]).fistCurl)
  }

  func testNeedsBothFistsAndStartsOnTheSecondFrame() {
    var grab = TwoFistGrab()
    var t = 0.0
    func step(_ l: Shape, _ r: Shape, lx: Float = -0.2, rx: Float = 0.2) -> TrTransform? {
      defer { t += 1.0 / 90 }
      return grab.update(left: hand(.left, at: Vec3(lx, 1, -0.4), l), right: hand(.right, at: Vec3(rx, 1, -0.4), r), time: t)
    }
    for _ in 0 ..< 10 { XCTAssertNil(step(.open, .fist)); XCTAssertFalse(grab.isGrabbing) }
    for _ in 0 ..< 10 { _ = step(.fist, .open); XCTAssertFalse(grab.isGrabbing) }
    var began = false
    for _ in 0 ..< 20 { _ = step(.fist, .fist); began = began || grab.isGrabbing }
    XCTAssertTrue(began)
    XCTAssertNil(step(.fist, .fist), "hands did not move: no delta")
    _ = step(.open, .fist)
    for _ in 0 ..< 20 { _ = step(.open, .fist) }
    XCTAssertFalse(grab.isGrabbing, "releasing one fist ends the grab")
  }

  func testSpreadingTheFistsScalesAndMovingThemMovesTheWorld() throws {
    var grab = TwoFistGrab()
    var t = 0.0
    func frame(lx: Float, rx: Float, y: Float = 1) -> TrTransform? {
      defer { t += 1.0 / 90 }
      return grab.update(left: hand(.left, at: Vec3(lx, y, -0.4), .fist), right: hand(.right, at: Vec3(rx, y, -0.4), .fist), time: t)
    }
    // Settle into the grab (the fist detector has a 60 ms debounce).
    for _ in 0 ..< 15 { _ = frame(lx: -0.2, rx: 0.2) }
    XCTAssertTrue(grab.isGrabbing)
    // 0.4 m apart -> 0.6 m apart in one frame, keeping the midpoint: scale 1.5 about the midpoint.
    let d = try XCTUnwrap(frame(lx: -0.3, rx: 0.3))
    XCTAssertEqual(d.scale, 1.5, accuracy: 1e-3)
    // The grip is the palm centre: the wrist plus four knuckles 9 cm ahead, so 7.2 cm ahead of the wrist.
    let midpoint = Vec3(0, 1, -0.4 - 0.072)
    XCTAssertLessThan(simd_distance(d.multiplyPoint(midpoint), midpoint), 1e-3, "the midpoint between the fists stays put")
    // Lifting both hands 10 cm moves the world up 10 cm.
    let up = try XCTUnwrap(frame(lx: -0.3, rx: 0.3, y: 1.1))
    XCTAssertEqual(up.scale, 1, accuracy: 1e-4)
    XCTAssertEqual(up.translation.y, 0.1, accuracy: 1e-3)
  }

  func testTurningTheFistsTurnsTheWorldAboutTheVerticalOnly() throws {
    var grab = TwoFistGrab()
    var t = 0.0
    func frame(_ l: Vec3, _ r: Vec3) -> TrTransform? {
      defer { t += 1.0 / 90 }
      return grab.update(left: hand(.left, at: l, .fist), right: hand(.right, at: r, .fist), time: t)
    }
    for _ in 0 ..< 15 { _ = frame(Vec3(-0.2, 1, -0.4), Vec3(0.2, 1, -0.4)) }
    // Swing the right hand 0.2 m up while the left stays: a tilt about the line of sight, which yaw-only must ignore.
    let tilt = frame(Vec3(-0.2, 1, -0.4), Vec3(0.2, 1.2, -0.4))
    if let tilt {
      XCTAssertLessThan(abs(simd_dot(tilt.rotation.imag, Vec3(0, 0, 1))), 0.01, "no roll")
      XCTAssertLessThan(abs(simd_dot(tilt.rotation.imag, Vec3(1, 0, 0))), 0.01, "no pitch")
    }
    // Swing the right hand toward the user (yaw about the left): turns about the vertical.
    let yaw = try XCTUnwrap(frame(Vec3(-0.2, 1, -0.4), Vec3(0.2, 1.2, -0.2)))
    XCTAssertGreaterThan(abs(yaw.rotation.imag.y), 0.01)
  }
}
