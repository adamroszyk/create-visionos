import XCTest
import simd
@testable import PlumeMath

final class ZoomMathTests: XCTestCase {
  private func sim(_ s: Double, yaw: Double = 0, _ t: SIMD3<Double> = .zero) -> Sim3 {
    Sim3(scale: s, rotation: simd_quatd(angle: yaw, axis: SIMD3(0, 1, 0)), translation: t)
  }

  func testInverseAndComposition() {
    let a = sim(2, yaw: 0.4, SIMD3(1, -2, 3))
    let b = sim(0.25, yaw: -1.1, SIMD3(-4, 0.5, 9))
    XCTAssertTrue((a * a.inverse).isApproximately(.identity))
    XCTAssertTrue((b.inverse * b).isApproximately(.identity))
    let p = SIMD3<Double>(0.3, 0.7, -1.2)
    XCTAssertLessThan(simd_distance((a * b).apply(p), a.apply(b.apply(p))), 1e-12)
  }

  func testMatrixAgreesWithApply() {
    let a = sim(0.5, yaw: 0.8, SIMD3(1, 2, 3))
    let p = SIMD3<Double>(0.4, -0.2, 0.9)
    let m = a.matrix * SIMD4<Float>(Float(p.x), Float(p.y), Float(p.z), 1)
    let q = a.apply(p)
    XCTAssertEqual(Double(m.x), q.x, accuracy: 1e-6)
    XCTAssertEqual(Double(m.y), q.y, accuracy: 1e-6)
    XCTAssertEqual(Double(m.z), q.z, accuracy: 1e-6)
  }

  func testZoomAboutPivotKeepsThePivotFixed() {
    let pivot = SIMD3<Double>(2, 1, -3)
    let z = Sim3.zoom(by: 8, about: pivot)
    XCTAssertLessThan(simd_distance(z.apply(pivot), pivot), 1e-12)
    XCTAssertEqual(simd_distance(z.apply(pivot + SIMD3(1, 0, 0)), pivot), 8, accuracy: 1e-12)
  }

  func testPowerMatchesRepeatedMultiplication() {
    let a = sim(0.5, yaw: 0.3, SIMD3(1, 0, -2))
    XCTAssertTrue(a.power(0).isApproximately(.identity))
    XCTAssertTrue(a.power(1).isApproximately(a))
    XCTAssertTrue(a.power(3).isApproximately(a * a * a))
    XCTAssertTrue(a.power(-2).isApproximately((a * a).inverse))
    XCTAssertTrue(a.power(5).isApproximately(a.power(2) * a.power(3)))
  }

  func testFixedPointIsFixed() throws {
    let a = sim(0.4, yaw: 0.9, SIMD3(3, -1, 2))
    let c = try XCTUnwrap(a.fixedPoint)
    XCTAssertLessThan(simd_distance(a.apply(c), c), 1e-10)
    XCTAssertNil(Sim3(scale: 1, translation: SIMD3(1, 0, 0)).fixedPoint)
  }

  func testFlowReachesTheMapAndSharesTheFixedPoint() throws {
    let a = sim(0.5, yaw: 0.7, SIMD3(2, 0, -1))
    let c = try XCTUnwrap(a.fixedPoint)
    XCTAssertTrue(try XCTUnwrap(a.flow(1)).isApproximately(a, tolerance: 1e-9))
    XCTAssertTrue(try XCTUnwrap(a.flow(0)).isApproximately(.identity, tolerance: 1e-9))
    let half = try XCTUnwrap(a.flow(0.5))
    XCTAssertLessThan(simd_distance(half.apply(c), c), 1e-10)
    XCTAssertTrue((half * half).isApproximately(a, tolerance: 1e-9))
  }

  func testNestRejectsTinyAndHugeZoomAndInvertsAnExpansion() {
    XCTAssertNil(NestSpec(map: Sim3.zoom(by: 0.95, about: .zero)))
    XCTAssertNil(NestSpec(map: Sim3.zoom(by: 1.1, about: .zero)))
    XCTAssertNil(NestSpec(map: Sim3.zoom(by: 0.001, about: .zero)))
    let spec = NestSpec(map: Sim3.zoom(by: 4, about: SIMD3(1, 1, 1)))
    XCTAssertEqual(spec?.ratio ?? 0, 0.25, accuracy: 1e-12)
    XCTAssertEqual(spec?.octavesPerLevel ?? 0, 2, accuracy: 1e-12)
    XCTAssertLessThan(simd_distance(spec?.fixedPoint ?? .zero, SIMD3(1, 1, 1)), 1e-10)
  }

  func testNestHereTurnsTheZoomIntoTheCopyAndResetsTheView() throws {
    var z = ZoomView()
    XCTAssertFalse(z.nestHere(), "no zoom yet")
    let pivot = SIMD3<Double>(0.5, 1.0, -2.0)
    z.zoom(by: 4, about: pivot)
    XCTAssertEqual(z.scale, 4, accuracy: 1e-9)
    XCTAssertTrue(z.nestHere())
    XCTAssertTrue(z.isIdentity)
    let n = try XCTUnwrap(z.nest)
    XCTAssertEqual(n.ratio, 0.25, accuracy: 1e-9)
    // The copy must sit where the zoomed-in view was: N maps the whole picture onto what you were looking at.
    XCTAssertLessThan(simd_distance(n.map.apply(pivot), pivot), 1e-9)
    // View * N is the identity: the copy under the old view equals the picture under the new one.
    XCTAssertTrue((Sim3.zoom(by: 4, about: pivot) * n.map).isApproximately(.identity, tolerance: 1e-9))
  }

  func testWrappingKeepsTheViewNearOneWhileZoomingForever() throws {
    var z = ZoomView()
    z.zoom(by: 4, about: SIMD3(0, 0, 0))
    XCTAssertTrue(z.nestHere())
    for _ in 0 ..< 400 {
      z.advance(periods: 0.05)   // 20 levels in total
      XCTAssertGreaterThan(z.scale, 0.45)
      XCTAssertLessThan(z.scale, 2.2)
    }
    XCTAssertEqual(z.depth, 20, "400 steps of 0.05 periods = 20 levels, each wrapped once")
  }

  func testAdvanceByOneWholePeriodReturnsTheSameImage() throws {
    var z = ZoomView()
    z.zoom(by: 3, about: SIMD3(1, 0, 2))
    XCTAssertTrue(z.nestHere())
    let before = z.view
    z.advance(periods: 1)
    // One whole period zooms in by one copy, then the wrap renumbers it: the same image, one level deeper.
    XCTAssertTrue(z.view.isApproximately(before, tolerance: 1e-9))
    XCTAssertEqual(z.depth, 1)
  }

  func testFreeZoomClampsAndTheGrabKeepsMoving() {
    var z = ZoomView()
    z.zoom(by: 1e6, about: .zero)
    XCTAssertEqual(z.scale, ZoomView.freeScaleLimits.upperBound, accuracy: 1e-6)
    z.zoom(by: 1e-9, about: .zero)
    XCTAssertEqual(z.scale, ZoomView.freeScaleLimits.lowerBound, accuracy: 1e-9)
    var moved = ZoomView()
    moved.apply(Sim3(translation: SIMD3(1, 2, 3)))
    XCTAssertEqual(moved.view.translation, SIMD3(1, 2, 3))
  }

  func testLevelSelectionDropsSubPixelLevelsAndKeepsLevelZero() throws {
    let nest = try XCTUnwrap(NestSpec(map: Sim3.zoom(by: 0.5, about: SIMD3(0, 0, 0))))
    let eye = SIMD3<Double>(0, 0, -10)
    let levels = NestLevels.select(nest: nest, view: .identity, contentCenter: SIMD3(0, 0, 0), contentRadius: 5,
                                   eye: eye, focalPixels: 1500, minPixels: 1, maxOuter: 2)
    XCTAssertTrue(levels.contains(0))
    XCTAssertEqual(levels, levels.sorted(), "outermost first")
    XCTAssertTrue(levels.contains(-1) && levels.contains(-2))
    // Level i has radius 5 * 0.5^i at distance 10: 750 * 0.5^i pixels, so level 9 (1.46 px) is the last one drawn.
    XCTAssertEqual(levels.max(), 9)
  }

  func testLevelSelectionHonoursTheVertexBudget() throws {
    let nest = try XCTUnwrap(NestSpec(map: Sim3.zoom(by: 0.5, about: .zero)))
    let levels = NestLevels.select(nest: nest, view: .identity, contentCenter: .zero, contentRadius: 5,
                                   eye: SIMD3(0, 0, -10), focalPixels: 1500, costPerLevel: 1000, budget: 3500)
    XCTAssertEqual(levels.count, 3)
    XCTAssertTrue(levels.contains(0))
  }
}
