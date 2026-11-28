import XCTest
import simd
@testable import PlumeInput
import PlumeMath

final class OneEuroFilterTests: XCTestCase {
  func testConvergesToConstantAndSmoothsNoise() {
    var f = OneEuroFilter<SIMD3<Float>>(.brushTipHands)
    var t = 0.0
    var out = Vec3.zero
    for i in 0 ..< 200 {
      let noise = Vec3(i % 2 == 0 ? 0.002 : -0.002, 0, 0)
      out = f.filter(Vec3(1, 2, 3) + noise, time: t)
      t += 1.0 / 90
    }
    XCTAssertEqual(simd_distance(out, Vec3(1, 2, 3)), 0, accuracy: 0.0015)
  }

  func testFollowsFastMotionWithLowLag() {
    var f = OneEuroFilter<SIMD3<Float>>(.brushTipHands)
    var t = 0.0
    var out = Vec3.zero
    for i in 0 ..< 90 {  // 1 m/s along x for 1 s
      out = f.filter(Vec3(Float(i) / 90, 0, 0), time: t)
      t += 1.0 / 90
    }
    XCTAssertGreaterThan(out.x, 0.97)  // < 3 cm lag at 1 m/s
  }

  func testRotationFilterHandlesHemisphereFlip() {
    var f = OneEuroRotationFilter()
    let q = Quat.angleAxis(degrees: 30, axis: .unityUp)
    _ = f.filter(q, time: 0)
    let out = f.filter(q.negated, time: 0.011)  // same rotation, opposite sign
    XCTAssertLessThan(Quat.angle(out, q), 0.5)
  }
}

final class GestureDetectorTests: XCTestCase {
  func testPinchHysteresis() {
    var d = HysteresisDetector(config: .pinch, lowerEngages: true)
    XCTAssertEqual(d.update(value: 0.05, time: 0), .inactive)
    XCTAssertEqual(d.update(value: 0.010, time: 0.01), .began)
    XCTAssertEqual(d.update(value: 0.020, time: 0.02), .active)   // inside hysteresis band
    XCTAssertEqual(d.update(value: 0.035, time: 0.03), .ended)
    XCTAssertEqual(d.update(value: 0.035, time: 0.04), .inactive)
  }

  func testPinchThresholdsAreTheSharedSingleSource() {
    // 18 mm engage / 32 mm release is the one pinch config (PaintSettings defaults to it).
    XCTAssertEqual(HysteresisConfig.pinch.engage, 0.018)
    XCTAssertEqual(HysteresisConfig.pinch.release, 0.032)
    XCTAssertEqual(HysteresisConfig.pinch.engageDelay, 0)
    XCTAssertEqual(HysteresisConfig.pinch.dropoutGrace, 0.1)
    var d = HysteresisDetector(config: .pinch, lowerEngages: true)
    XCTAssertEqual(d.update(value: 0.019, time: 0), .inactive)     // just outside engage
    XCTAssertEqual(d.update(value: 0.017, time: 0.01), .began)     // just inside
    XCTAssertEqual(d.update(value: 0.031, time: 0.02), .active)    // inside the hold band
    XCTAssertEqual(d.update(value: 0.033, time: 0.03), .ended)     // just past release
  }

  func testOverridingOneThresholdKeepsTheRestOfTheSharedConfig() {
    var config = HysteresisConfig.pinch
    config.engage = 0.010
    var d = HysteresisDetector(config: config, lowerEngages: true)
    XCTAssertEqual(d.update(value: 0.015, time: 0), .inactive)
    XCTAssertEqual(d.update(value: 0.009, time: 0.01), .began)
    XCTAssertEqual(d.update(value: nil, time: 0.15), .cancelled, "the shared dropout grace (0.1 s) still applies")
  }

  func testEngagedAtIsWhenTheThresholdWasFirstCrossed() {
    var config = HysteresisConfig.pinch
    config.engageDelay = 0.05
    var d = HysteresisDetector(config: config, lowerEngages: true)
    XCTAssertNil(d.engagedAt)
    XCTAssertEqual(d.update(value: 0.01, time: 1.00), .inactive)
    XCTAssertEqual(d.update(value: 0.01, time: 1.03), .inactive)
    XCTAssertEqual(d.update(value: 0.01, time: 1.06), .began)
    XCTAssertEqual(d.engagedAt!, 1.00, accuracy: 1e-9, "earlier than began by the debounce")
    d.reset()
    XCTAssertNil(d.engagedAt)
  }

  func testDropoutGraceThenCancel() {
    var d = HysteresisDetector(config: .pinch, lowerEngages: true)
    d.update(value: 0.01, time: 0)
    XCTAssertEqual(d.update(value: nil, time: 0.05), .active)     // short gap: keep stroke
    XCTAssertEqual(d.update(value: nil, time: 0.2), .cancelled)   // long gap: end stroke cleanly
    XCTAssertEqual(d.update(value: nil, time: 0.21), .inactive)
  }

  func testFistNeedsDebounce() {
    var d = HysteresisDetector(config: .fist, lowerEngages: false)
    XCTAssertEqual(d.update(value: 0.9, time: 0), .inactive)
    XCTAssertEqual(d.update(value: 0.9, time: 0.03), .inactive)
    XCTAssertEqual(d.update(value: 0.9, time: 0.07), .began)
    XCTAssertEqual(d.update(value: 0.6, time: 0.08), .active)
    XCTAssertEqual(d.update(value: 0.5, time: 0.09), .ended)
  }

  /// Synthetic right hand at the origin, palm facing -Y, fingers along -Z (visionOS forward).
  static func syntheticHand(pinch: Bool, fist: Bool) -> HandPose {
    var j: [HandJoint: Vec3] = [:]
    j[.wrist] = Vec3(0, 0, 0)
    j[.indexKnuckle] = Vec3(0.02, 0, -0.09)
    j[.middleKnuckle] = Vec3(0, 0, -0.09)
    j[.ringKnuckle] = Vec3(-0.02, 0, -0.085)
    j[.littleKnuckle] = Vec3(-0.04, 0, -0.08)
    let fingerLen: Float = fist ? 0.0 : 0.08
    j[.middleTip] = fist ? Vec3(0, -0.03, -0.06) : Vec3(0, 0, -0.09 - fingerLen)
    j[.ringTip] = fist ? Vec3(-0.02, -0.03, -0.06) : Vec3(-0.02, 0, -0.085 - fingerLen)
    j[.littleTip] = fist ? Vec3(-0.04, -0.03, -0.06) : Vec3(-0.04, 0, -0.08 - fingerLen * 0.8)
    j[.indexTip] = Vec3(0.02, -0.01, -0.16)
    j[.thumbTip] = pinch ? Vec3(0.022, -0.012, -0.155) : Vec3(0.06, -0.02, -0.11)
    return HandPose(chirality: .right, isTracked: true, joints: j)
  }

  func testHandFeatures() {
    let open = Self.syntheticHand(pinch: false, fist: false)
    let fist = Self.syntheticHand(pinch: false, fist: true)
    let pinch = Self.syntheticHand(pinch: true, fist: false)
    XCTAssertLessThan(open.curl!, 0.3)
    XCTAssertGreaterThan(fist.curl!, 0.75)
    XCTAssertLessThan(pinch.pinchDistance!, 0.015)
    XCTAssertGreaterThan(open.pinchDistance!, 0.03)

    var state = HandGestureState()
    state.update(pinch, time: 0)
    XCTAssertEqual(state.pinch.phase, .began)
    XCTAssertEqual(state.fist.phase, .inactive)
  }

  func testBrushTipPointsAlongIndex() {
    let hand = Self.syntheticHand(pinch: true, fist: false)
    let tip = HandBrushEstimator.rawTip(hand, tipOffset: 0.015)!
    let fwd = tip.rotation.rotate(Vec3(0, 0, -1))
    XCTAssertGreaterThan(simd_dot(fwd, Vec3(0, 0, -1)), 0.9)
    XCTAssertLessThan(tip.translation.z, -0.16)
  }
}

final class TwoHandTransformTests: XCTestCase {
  func testPureTranslation() {
    let l0 = TrTransform.T(Vec3(-0.2, 1, 0)), r0 = TrTransform.T(Vec3(0.2, 1, 0))
    let d = Vec3(0.1, 0.05, -0.3)
    let out = TwoHandTransform.twoPointObjectTransformation(
      l0: l0, r0: r0, l1: .T(l0.translation + d), r1: .T(r0.translation + d), obj0: .identity)
    XCTAssertTrue(out.isApproximately(.T(d)))
  }

  func testScaleAboutMidpointAndClamp() {
    let l0 = TrTransform.T(Vec3(-0.1, 1, 0)), r0 = TrTransform.T(Vec3(0.1, 1, 0))
    let l1 = TrTransform.T(Vec3(-0.2, 1, 0)), r1 = TrTransform.T(Vec3(0.2, 1, 0))
    let out = TwoHandTransform.twoPointObjectTransformation(l0: l0, r0: r0, l1: l1, r1: r1, obj0: .identity)
    XCTAssertEqual(out.scale, 2, accuracy: 1e-5)
    // Midpoint is invariant.
    XCTAssertEqual(simd_distance(out.multiplyPoint(Vec3(0, 1, 0)), Vec3(0, 1, 0)), 0, accuracy: 1e-5)
    let clamped = TwoHandTransform.twoPointObjectTransformation(
      l0: l0, r0: r0, l1: l1, r1: r1, obj0: .identity, deltaScaleMax: 1.5)
    XCTAssertEqual(clamped.scale, 1.5, accuracy: 1e-5)
  }

  func testYawOnlyConstraintRemovesRoll() {
    let l0 = TrTransform.T(Vec3(-0.2, 1, 0)), r0 = TrTransform.T(Vec3(0.2, 1, 0))
    // Tilt the hands' axis (roll) and turn it (yaw).
    let l1 = TrTransform.T(Vec3(-0.2, 0.9, 0.1)), r1 = TrTransform.T(Vec3(0.2, 1.1, -0.1))
    let out = TwoHandTransform.twoPointObjectTransformation(
      l0: l0, r0: r0, l1: l1, r1: r1, obj0: .identity, rotationAxisConstraint: .unityUp)
    let up = out.rotation.rotate(.unityUp)
    XCTAssertEqual(simd_dot(up, .unityUp), 1, accuracy: 1e-4)          // still upright
    XCTAssertGreaterThan(Quat.angle(out.rotation, .identity), 10)      // but yawed
  }

  func testWorldGrabControllerClampsAbsoluteScale() {
    var c = WorldGrabController()
    c.begin(left: .T(Vec3(-0.1, 1, 0)), right: .T(Vec3(0.1, 1, 0)))
    let pose = c.update(left: .T(Vec3(-5, 1, 0)), right: .T(Vec3(5, 1, 0)), scenePose: .S(1))
    XCTAssertEqual(pose.scale, 10, accuracy: 1e-4)
  }
}
