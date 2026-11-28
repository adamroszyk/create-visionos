import XCTest
import simd
@testable import PlumeInput
import PlumeMath

/// Tilt Brush's two pointer rotations (PointerManager.cs:84, InputManager.cs:883-896,
/// FreePaintTool.cs:50,101): pointer = device * Euler(25, 0, 0) * Euler(0, 180, 0), in Unity's
/// left-handed canvas convention. Expected vectors below are derived by hand from those lines:
/// Euler(25, 0, 0) maps +Z to (0, -sin25, cos25) and +Y to (0, cos25, sin25); the yaw flips X and Z.
final class PointerSynthesisTests: XCTestCase {
  private let s25 = sinf(25 * .pi / 180), c25 = cosf(25 * .pi / 180)

  private func frame(_ q: Quat) -> (right: Vec3, up: Vec3, forward: Vec3) {
    (q.rotate(.unityRight), q.rotate(.unityUp), q.rotate(.unityForward))
  }

  private func assertVec(_ a: Vec3, _ b: Vec3, accuracy: Float = 1e-5, _ message: String = "",
                         file: StaticString = #filePath, line: UInt = #line) {
    XCTAssertEqual(simd_distance(a, b), 0, accuracy: accuracy, "\(message) \(a) vs \(b)", file: file, line: line)
  }

  func testIdentityDeviceFrameGivesUpstreamPointerAxes() {
    // Back of hand up, fingers along canvas +Z (what a hand pointing along world -Z becomes).
    let f = frame(PointerSynthesis().pointerRotation(deviceCanvas: .identity))
    // Forward points back toward the user and 25 degrees up; right is mirrored; up leans forward.
    assertVec(f.forward, Vec3(0, s25, -c25), "forward")
    assertVec(f.up, Vec3(0, c25, s25), "up")
    assertVec(f.right, Vec3(-1, 0, 0), "right")
  }

  func testPalmSidewaysHand() {
    // Right hand, fingers canvas +Z, palm facing the body (-X), back of hand +X: the device frame has
    // up = +X and right = -Y (right x up = forward in Unity's convention).
    let device = Quat.lookRotation(forward: Vec3(0, 0, 1), up: Vec3(1, 0, 0))
    assertVec(device.rotate(.unityRight), Vec3(0, -1, 0), "test setup: device right")
    let f = frame(PointerSynthesis().pointerRotation(deviceCanvas: device))
    assertVec(f.forward, Vec3(s25, 0, -c25), "forward")
    assertVec(f.up, Vec3(c25, 0, s25), "up")
    assertVec(f.right, Vec3(0, 1, 0), "right")
  }

  func testAngleZeroIsAPureYawFlip() {
    let f = frame(PointerSynthesis(pointerAngleDegrees: 0).pointerRotation(deviceCanvas: .identity))
    assertVec(f.forward, Vec3(0, 0, -1))
    assertVec(f.up, Vec3(0, 1, 0))
    assertVec(f.right, Vec3(-1, 0, 0))
  }

  func testPointerPointsBackAtTheUserForAnyHandYaw() {
    // For a device frame yawed about Y the pointer forward stays on the user's side of it.
    for yaw in stride(from: Float(-60), through: 60, by: 30) {
      let device = Quat.euler(degrees: Vec3(0, yaw, 0))
      let deviceForward = device.rotate(.unityForward)
      let pointer = PointerSynthesis().pointerRotation(deviceCanvas: device).rotate(.unityForward)
      XCTAssertLessThan(simd_dot(pointer, deviceForward), -0.85, "yaw \(yaw)")
      // 25 degrees above the horizontal reverse direction.
      XCTAssertEqual(pointer.y, s25, accuracy: 1e-5)
    }
  }

  func testPoseKeepsPositionAndScaleAndIsAProperRotation() {
    let d = TrTransform.TRS(Vec3(1, 2, 3), Quat.euler(degrees: Vec3(10, 20, 30)), 0.5)
    let p = PointerSynthesis().pointerPose(deviceCanvas: d)
    XCTAssertEqual(p.translation, d.translation)
    XCTAssertEqual(p.scale, 0.5)
    XCTAssertEqual(simd_length(p.rotation.vector), 1, accuracy: 1e-5)
    let f = frame(p.rotation)
    assertVec(simd_cross(f.right, f.up), f.forward, accuracy: 1e-5, "Unity frame: right x up = forward")
  }

  func testConjugatedHandTipMatchesUpstreamValues() {
    // End to end through the tip estimator and the world->canvas conjugation (AxisConvention):
    // a right hand pointing along world -Z with the back of the hand up (+Y).
    var hand = GestureDetectorTests.syntheticHand(pinch: true, fist: false)
    // The shared fixture has its thumb on +X, which puts the back of the hand down for a right
    // hand; mirror it so the back of the hand is up.
    for (j, v) in hand.joints { hand.joints[j] = Vec3(-v.x, v.y, v.z) }
    let tipWorld = HandBrushEstimator.rawTip(hand, tipOffset: 0.015)!
    let device = AxisConvention.rotationRealityKitToUnity(tipWorld.rotation)
    let deviceFwd = device.rotate(.unityForward)
    XCTAssertGreaterThan(simd_dot(deviceFwd, Vec3(0, 0, 1)), 0.95, "canvas +Z is the pointing direction")
    XCTAssertGreaterThan(device.rotate(.unityUp).y, 0.95, "back of the hand stays up")
    let f = frame(PointerSynthesis().pointerRotation(deviceCanvas: device))
    // The fixture's knuckle-to-pinch axis droops by `droop`; the 25 degrees add to it, so the
    // pointer looks back and up by 25 + droop (why SPK-01 retunes the angle for real hands).
    let droop = -asinf(deviceFwd.y)
    let elevation = 25 * Float.pi / 180 + droop
    XCTAssertEqual(f.forward.y, sinf(elevation), accuracy: 2e-3)
    XCTAssertEqual(f.forward.z, -cosf(elevation), accuracy: 2e-3)
    XCTAssertLessThan(f.forward.z, 0, "toward the user, who is at canvas -Z")
  }
}

final class HandPressureTests: XCTestCase {
  func testSpeedCurve() {
    XCTAssertEqual(HandPressure.speedPressure(speed: 0), 1)
    XCTAssertEqual(HandPressure.speedPressure(speed: 0.15), 1, accuracy: 1e-6)
    XCTAssertEqual(HandPressure.speedPressure(speed: 1.2), 0.4, accuracy: 1e-6)
    XCTAssertEqual(HandPressure.speedPressure(speed: 5), 0.4, accuracy: 1e-6)
    // Midpoint of the smoothstep: halfway between 1 and 0.4.
    XCTAssertEqual(HandPressure.speedPressure(speed: (0.15 + 1.2) / 2), 0.7, accuracy: 1e-5)
  }

  func testTrackerSmoothsSpeed() {
    var t = SpeedPressureTracker()
    var p: Float = 1
    // 1 m/s along x at 90 Hz for half a second: speed converges, pressure drops toward the thinned value.
    for i in 0 ... 45 {
      p = t.update(position: Vec3(Float(i) / 90, 0, 0), time: Double(i) / 90)
    }
    XCTAssertEqual(t.speed, 1, accuracy: 0.02)
    XCTAssertLessThan(p, 0.5)
    XCTAssertGreaterThan(p, 0.4 - 1e-6)
    // At rest it recovers to 1.
    for i in 46 ... 120 { p = t.update(position: Vec3(0.5, 0, 0), time: Double(i) / 90) }
    XCTAssertEqual(p, 1, accuracy: 0.01)
  }
}

final class PreRollTests: XCTestCase {
  func testEstimatorPreRollSamplesCarryTimesAndEndAtNow() {
    var e = HandBrushEstimator()
    var hand = GestureDetectorTests.syntheticHand(pinch: true, fist: false)
    var times: [Double] = []
    for i in 0 ..< 30 {
      let t = Double(i) / 90
      for (j, v) in hand.joints { hand.joints[j] = Vec3(v.x + 0.001, v.y, v.z) }  // 9 cm/s along +x
      _ = e.update(hand, time: t)
      times.append(t)
    }
    let now = times.last!
    XCTAssertEqual(e.preRollSamples(seconds: 0, now: now).map(\.time), [now])
    let window = e.preRollSamples(seconds: 0.05, now: now)
    XCTAssertEqual(window.last!.time, now)
    XCTAssertEqual(window.first!.time, now - 0.05, accuracy: 1.0 / 90 + 1e-9)
    XCTAssertEqual(window.map(\.time), window.map(\.time).sorted(), "oldest first")
    // History is capped at historyDuration.
    XCTAssertLessThanOrEqual(e.preRollSamples(seconds: 10, now: now).first!.time, now)
    XCTAssertGreaterThanOrEqual(e.preRollSamples(seconds: 10, now: now).first!.time, now - e.historyDuration - 1e-9)
    // The poses are the filtered ones, moving along +x.
    XCTAssertGreaterThan(window.last!.pose.translation.x, window.first!.pose.translation.x)
    XCTAssertEqual(e.preRoll(seconds: 0.05, now: now).count, window.count)
  }
}
