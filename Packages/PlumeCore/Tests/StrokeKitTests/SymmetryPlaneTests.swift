import XCTest
import simd
@testable import StrokeKit
import PlumeMath

final class SymmetryPlaneTests: XCTestCase {
  func testReflectsAcrossTheWidgetsXAxis() {
    // Widget at x = 2, unrotated: the plane is x = 2.
    let plane = SymmetryPlane(pose: TrTransform(translation: Vec3(2, 0, 0)))
    XCTAssertEqual(plane.reflect(Vec3(3, 1, 5)), Vec3(1, 1, 5))
    let xf = TrTransform(translation: Vec3(2.5, 1, 0), rotation: .angleAxis(degrees: 30, axis: Vec3(0, 1, 0)), scale: 0.5)
    let m = plane.reflectPose(xf)
    XCTAssertEqual(m.translation.x, 1.5, accuracy: 1e-5)
    XCTAssertEqual(m.translation.y, 1, accuracy: 1e-5)
    // Handedness kept: positive scale, and the same scale as the main pointer.
    XCTAssertEqual(m.scale, 0.5, accuracy: 1e-5)
    // Reflecting twice gives the main pointer back.
    XCTAssertTrue(plane.reflectPose(m).isApproximately(xf, tolerance: 1e-4))
  }

  func testRotatedWidget() {
    // Widget turned 90 degrees about Y: its +X is canvas -Z (Unity rotation), so the plane is z = 0.
    let plane = SymmetryPlane(pose: TrTransform(rotation: .angleAxis(degrees: 90, axis: Vec3(0, 1, 0))))
    let p = plane.reflect(Vec3(1, 2, 3))
    XCTAssertEqual(p.x, 1, accuracy: 1e-5)
    XCTAssertEqual(p.z, -3, accuracy: 1e-5)
  }
}
