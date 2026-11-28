import XCTest
@testable import StrokeKit
import BrushKit
import TiltFormat
import PlumeMath

/// The strides and offsets below are mirrored in PlumeShaderTypes.h; change both together.
final class VertexPackingTests: XCTestCase {
  func testStridesAndOffsetsMatchShaderHeader() {
    XCTAssertEqual(MemoryLayout<StrokeVertex>.stride, 56)
    XCTAssertEqual(MemoryLayout<StrokeVertex>.offset(of: \.normal), 12)
    XCTAssertEqual(MemoryLayout<StrokeVertex>.offset(of: \.tangent), 24)
    XCTAssertEqual(MemoryLayout<StrokeVertex>.offset(of: \.uv0), 40)
    XCTAssertEqual(MemoryLayout<StrokeVertex>.offset(of: \.color), 52)
    XCTAssertEqual(MemoryLayout<StrokeOffsetVertex>.stride, 68)
    XCTAssertEqual(MemoryLayout<StrokeOffsetVertex>.offset(of: \.offset), 56)
    XCTAssertEqual(MemoryLayout<LifetimeQuadVertex>.stride, 72)
    XCTAssertEqual(MemoryLayout<LifetimeQuadVertex>.offset(of: \.uv1), 56)
    XCTAssertEqual(MemoryLayout<ParticleVertex>.stride, 60)
    XCTAssertEqual(MemoryLayout<ParticleVertex>.offset(of: \.center), 12)
    XCTAssertEqual(MemoryLayout<ParticleVertex>.offset(of: \.origin), 24)
    XCTAssertEqual(MemoryLayout<ParticleVertex>.offset(of: \.uv0), 36)
    XCTAssertEqual(MemoryLayout<ParticleVertex>.offset(of: \.color), 52)
    XCTAssertEqual(MemoryLayout<ParticleVertex>.offset(of: \.corner), 56)
    XCTAssertEqual(MemoryLayout<HullVertex>.stride, 40)
    XCTAssertEqual(MemoryLayout<HullVertex>.offset(of: \.color), 36)
  }

  func testEveryUserVisibleBrushHasAFamily() throws {
    for b in try BrushCatalog.bundled().userVisible {
      XCTAssertNotNil(b.geometryConfig.vertexFamily, b.name)
    }
  }

  func testPackingRoundTripsValues() throws {
    let cat = try BrushCatalog.bundled()
    let doc = try TiltDocument(contentsOf: URL(fileURLWithPath: #filePath)
      .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
      .appendingPathComponent("Fixtures/TiltBrush/PerfTest/Stars.tilt"))
    let s = doc.sketch.strokes.first(where: { $0.controlPoints.count > 10 })!
    let g = try XCTUnwrap(try StrokeGenerator.regenerate(s, brushGuid: doc.brushGuid(for: s), catalog: cat)).geometry
    let bytes = VertexPacker.pack(g, as: .particle)
    XCTAssertEqual(bytes.count, g.numVerts * 60)
    let verts = bytes.withUnsafeBytes { Array($0.bindMemory(to: ParticleVertex.self)) }
    for i in 0 ..< min(g.numVerts, 64) {
      XCTAssertEqual(verts[i].position, PackedFloat3(g.vertices[i]))
      XCTAssertEqual(verts[i].center, PackedFloat3(g.normals[i]))
      XCTAssertEqual(Int(verts[i].corner), i % 4)
    }
    XCTAssertEqual(VertexPacker.indices(g, baseVertex: 100).first, UInt32(g.tris[0]) + 100)
  }
}
