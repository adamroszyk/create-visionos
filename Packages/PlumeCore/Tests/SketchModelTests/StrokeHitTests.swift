import XCTest
import simd
@testable import SketchModel
import TiltFormat
import PlumeMath

final class StrokeHitTests: XCTestCase {
  private func line(_ a: Vec3, _ b: Vec3, size: Float = 0.2, scale: Float = 1, color: SIMD4<Float> = [1, 0, 0, 1]) -> StrokeRecord {
    var r = StrokeRecord(brushIndex: 0, color: color, brushSize: size, controlPoints: [
      ControlPoint(position: a, orientation: .identity, pressure: 1, timestampMs: 0),
      ControlPoint(position: b, orientation: .identity, pressure: 1, timestampMs: 10),
    ])
    r.brushScale = scale
    return r
  }

  func testProbeHitsTheStrokeItTouchesAndNotOthers() {
    let s = Sketch()
    let near = s.insert(line(Vec3(0, 0, 0), Vec3(1, 0, 0)), brushGuid: nil)
    _ = s.insert(line(Vec3(0, 5, 0), Vec3(1, 5, 0)), brushGuid: nil)
    var index = StrokeHitIndex()
    let hits = index.hits(in: s, center: Vec3(0.5, 0.25, 0), radius: 0.2)
    XCTAssertEqual(hits.map(\.id), [near])
  }

  func testStrokeWidthCounts() {
    let s = Sketch()
    // Half-width 0.5 * 2 * 1 = 1 canvas unit: a probe 1.1 away with radius 0.2 touches it.
    let wide = s.insert(line(Vec3(0, 0, 0), Vec3(1, 0, 0), size: 2), brushGuid: nil)
    var index = StrokeHitIndex()
    XCTAssertEqual(index.hits(in: s, center: Vec3(0.5, 1.1, 0), radius: 0.2).map(\.id), [wide])
    XCTAssertTrue(index.hits(in: s, center: Vec3(0.5, 1.5, 0), radius: 0.2).isEmpty)
  }

  func testNearestFirstAndInactiveSkipped() {
    let s = Sketch()
    let a = s.insert(line(Vec3(0, 0, 0), Vec3(1, 0, 0)), brushGuid: nil)
    let b = s.insert(line(Vec3(0, 0.3, 0), Vec3(1, 0.3, 0)), brushGuid: nil)
    var index = StrokeHitIndex()
    XCTAssertEqual(index.hits(in: s, center: Vec3(0.5, 0.25, 0), radius: 0.5).map(\.id), [b, a])
    s.setActive([b], false)
    XCTAssertEqual(index.hits(in: s, center: Vec3(0.5, 0.25, 0), radius: 0.5).map(\.id), [a])
  }

  func testSegmentDistance() {
    XCTAssertEqual(StrokeHitIndex.distance(Vec3(0.5, 1, 0), segment: Vec3(0, 0, 0), Vec3(1, 0, 0)), 1, accuracy: 1e-6)
    XCTAssertEqual(StrokeHitIndex.distance(Vec3(3, 0, 0), segment: Vec3(0, 0, 0), Vec3(1, 0, 0)), 2, accuracy: 1e-6)
  }
}
