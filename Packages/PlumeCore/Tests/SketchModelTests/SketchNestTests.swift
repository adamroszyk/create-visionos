import XCTest
import simd
@testable import SketchModel
import TiltFormat
import PlumeMath

final class SketchNestTests: XCTestCase {
  let ink = UUID(uuidString: "f5c336cf-5108-4b40-ade9-c687504385ab")!

  func sketchWithAStroke() -> Sketch {
    let s = Sketch()
    let r = StrokeRecord(brushIndex: 0, color: [1, 0, 0, 1], brushSize: 0.5, controlPoints: [
      ControlPoint(position: Vec3(0, 1, 0), orientation: .identity, pressure: 1, timestampMs: 10),
      ControlPoint(position: Vec3(1, 1, 0), orientation: .identity, pressure: 1, timestampMs: 20),
    ])
    s.insert(r, brushGuid: ink)
    return s
  }

  func reload(_ s: Sketch) throws -> Sketch {
    let data = try s.makeDocument(catalog: nil).encoded()
    return Sketch(document: try TiltDocument(data: data), catalog: nil)
  }

  func testNestSurvivesASaveAndReload() throws {
    let s = sketchWithAStroke()
    let yaw = Sim3(scale: 0.4, rotation: simd_quatd(angle: 0.6, axis: SIMD3(0, 1, 0)), translation: SIMD3(0.3, -1, 2))
    s.nest = NestSpec(map: yaw)
    XCTAssertNotNil(s.nest)
    let back = try reload(s)
    let n = try XCTUnwrap(back.nest)
    XCTAssertTrue(n.map.isApproximately(s.nest!.map, tolerance: 1e-12))
    XCTAssertEqual(back.activeStrokeCount, 1)
  }

  func testASketchWithoutANestLoadsWithoutOne() throws {
    XCTAssertNil(try reload(sketchWithAStroke()).nest)
  }

  func testClearingTheNestRemovesItFromTheFile() throws {
    let s = sketchWithAStroke()
    s.nest = NestSpec(map: Sim3.zoom(by: 0.25, about: .zero))
    var back = try reload(s)
    XCTAssertNotNil(back.nest)
    back.nest = nil
    back = try reload(back)
    XCTAssertNil(back.nest)
  }

  func testOtherPrivateKeysAndTheImmersionModeAreKept() throws {
    let s = sketchWithAStroke()
    s.immersionMode = .environment
    s.nest = NestSpec(map: Sim3.zoom(by: 0.5, about: SIMD3(1, 1, 1)))
    var doc = s.makeDocument(catalog: nil)
    var extras = doc.metadata.raw[Sketch.privateMetadataKey] ?? .object([])
    extras.set("FutureThing", .int(7))
    doc.metadata.raw.set(Sketch.privateMetadataKey, extras)
    let back = Sketch(document: try TiltDocument(data: doc.encoded()), catalog: nil)
    XCTAssertEqual(back.immersionMode, .environment)
    XCTAssertNotNil(back.nest)
    let again = try reload(back)
    XCTAssertEqual(again.metadata.raw[Sketch.privateMetadataKey]?["FutureThing"]?.intValue, 7)
  }

  func testAMalformedNestIsIgnored() throws {
    var doc = sketchWithAStroke().makeDocument(catalog: nil)
    doc.metadata.raw.set(Sketch.privateMetadataKey, .object([("ZoomNest", .object([("Scale", .double(7))]))]))
    let back = Sketch(document: try TiltDocument(data: doc.encoded()), catalog: nil)
    XCTAssertNil(back.nest)
    XCTAssertEqual(back.activeStrokeCount, 1)
  }
}
