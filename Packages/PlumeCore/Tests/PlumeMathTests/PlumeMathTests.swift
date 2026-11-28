import XCTest
import simd
@testable import PlumeMath

final class StatelessRngTests: XCTestCase {
  // Golden values from an independent Python re-implementation of
  // Tilt Brush StatelessRng.In01 (float32 rounding emulated with struct.pack).
  let golden: [(Int32, Int32, Float)] = [
    (0, 0, 0.0),
    (1, 0, 0.40834909677505493),
    (12345, 7, 0.6650626063346863),
    (-1, 3, 0.7137159705162048),
    (2147483647, -2147483648, 0.4039384424686432),
    (987654321, 42, 0.837380588054657),
    (-559038737, 1000, 0.7258630394935608),
  ]

  func testIn01MatchesGolden() {
    for (seed, salt, expected) in golden {
      XCTAssertEqual(StatelessRng(seed: seed).in01(salt), expected, "seed \(seed) salt \(salt)")
    }
  }

  func testLowbias32() {
    XCTAssertEqual(StatelessRng.lowbias32(1), 0x6889_90c0)
    XCTAssertEqual(StatelessRng.lowbias32(0), 0)
  }

  func testRangesAndDistributions() {
    let rng = StatelessRng(seed: 424242)
    for salt in Int32(0) ..< 2000 {
      let f = rng.in01(salt)
      XCTAssertTrue(f >= 0 && f < 1)
      let i = rng.inIntRange(salt, -3, 9)
      XCTAssertTrue(i >= -3 && i < 9)
      XCTAssertEqual(simd_length(rng.onUnitSphere(salt)), 1, accuracy: 1e-5)
      XCTAssertLessThanOrEqual(simd_length(rng.inUnitSphere(salt)), 1.00001)
      XCTAssertEqual(simd_length(rng.rotation(salt).vector), 1, accuracy: 1e-5)
    }
  }

  func testUInt32ToFloatNeverReachesOne() {
    XCTAssertLessThan(StatelessRng.uint32ToFloat01(.max), 1)
  }
}

final class TrTransformTests: XCTestCase {
  let a = TrTransform.TRS(Vec3(1, 2, 3), .angleAxis(degrees: 30, axis: Vec3(0, 1, 1)), 2)
  let b = TrTransform.TRS(Vec3(-4, 0.5, 9), .angleAxis(degrees: -75, axis: Vec3(1, 0, 0)), 0.25)

  func testInverse() {
    XCTAssertTrue((a * a.inverse).isApproximately(.identity))
    XCTAssertTrue((a.inverse * a).isApproximately(.identity))
  }

  func testInvMulEqualsInverseTimes() {
    XCTAssertTrue(TrTransform.invMul(a, b).isApproximately(a.inverse * b))
  }

  func testCompositionMatchesMatrices() {
    let p = Vec3(0.3, -1, 2)
    let viaXf = (a * b).multiplyPoint(p)
    let viaMat = simd_mul(simd_mul(a.matrix, b.matrix), Vec4(p, 1))
    XCTAssertEqual(simd_distance(viaXf, Vec3(viaMat.x, viaMat.y, viaMat.z)), 0, accuracy: 1e-4)
  }

  func testMatrixRoundTrip() {
    XCTAssertTrue(TrTransform(matrix: a.matrix).isApproximately(a))
  }

  func testLerpEndpoints() {
    XCTAssertTrue(TrTransform.lerp(a, b, 0).isApproximately(a))
    XCTAssertTrue(TrTransform.lerp(a, b, 1).isApproximately(b))
    XCTAssertEqual(TrTransform.lerp(.S(1), .S(4), 0.5).scale, 2, accuracy: 1e-5)  // log-space
  }
}

final class UnityMathTests: XCTestCase {
  func testLookRotationMapsForwardAndUp() {
    let f = simd_normalize(Vec3(1, 0.2, -0.5))
    let q = Quat.lookRotation(forward: f, up: .unityUp)
    XCTAssertEqual(simd_distance(q.rotate(.unityForward), f), 0, accuracy: 1e-5)
    XCTAssertGreaterThan(simd_dot(q.rotate(.unityUp), .unityUp), 0.9)
    // Unity LH: right = cross(up, forward). For forward=+X, right is -Z.
    let qx = Quat.lookRotation(forward: Vec3(1, 0, 0))
    XCTAssertEqual(simd_distance(qx.rotate(.unityRight), Vec3(0, 0, -1)), 0, accuracy: 1e-5)
  }

  func testLookRotationDegenerate() {
    let q = Quat.lookRotation(forward: .unityUp, up: .unityUp)
    XCTAssertEqual(simd_distance(q.rotate(.unityForward), .unityUp), 0, accuracy: 1e-5)
    XCTAssertEqual(Quat.lookRotation(forward: .zero), .identity)
  }

  func testEulerOrderZXY() {
    // Unity: Euler(90, 90, 0) maps +Z to +X... verify composition order Y*X*Z.
    let q = Quat.euler(degrees: Vec3(10, 20, 30))
    let manual = Quat.angleAxis(degrees: 20, axis: .unityUp)
      * Quat.angleAxis(degrees: 10, axis: .unityRight)
      * Quat.angleAxis(degrees: 30, axis: .unityForward)
    XCTAssertEqual(simd_distance(q.vector, manual.vector), 0, accuracy: 1e-6)
  }

  func testUnityNormalizedTinyIsZero() {
    XCTAssertEqual(Vec3(1e-6, 0, 0).unityNormalized, .zero)
  }

  func testAxisConversionIsConsistent() {
    let q = Quat.angleAxis(degrees: 40, axis: Vec3(0.2, 1, 0.3))
    let v = Vec3(0.5, -2, 3)
    let rk = AxisConvention.rotationUnityToRealityKit(q).rotate(AxisConvention.pointUnityToRealityKit(v))
    let expected = AxisConvention.pointUnityToRealityKit(q.rotate(v))
    XCTAssertEqual(simd_distance(rk, expected), 0, accuracy: 1e-5)
    // Matrix form agrees with the point helper.
    let m = simd_mul(AxisConvention.unityToRealityKit, Vec4(v, 1))
    XCTAssertEqual(Vec3(m.x, m.y, m.z), AxisConvention.pointUnityToRealityKit(v))
  }
}
