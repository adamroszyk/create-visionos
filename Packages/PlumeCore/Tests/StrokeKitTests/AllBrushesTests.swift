import XCTest
@testable import StrokeKit
import BrushKit
import TiltFormat
import PlumeMath

/// Integration: every shipping stroke brush has a geometry port, and every PerfTest
/// fixture regenerates end to end through the Tilt Brush load path.
final class AllBrushesTests: XCTestCase {
  static let perfTest = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    .appendingPathComponent("Fixtures/TiltBrush/PerfTest")

  func testEveryUserVisibleBrushHasAPort() throws {
    let cat = try BrushCatalog.bundled()
    for b in cat.userVisible {
      XCTAssertNotNil(BrushFactory.maker(for: b.geometryConfig), "\(b.name) (\(b.geometry.class ?? "?")) has no geometry port")
    }
  }

  /// Descriptors that are not stroke brushes at all (Blocks, Poly environment and Pbr import materials).
  static let notStrokeBrushes: Set<String> = [
    "BlocksGem", "BlocksGlass", "BlocksBasic", "EnvironmentDiffuse", "EnvironmentDiffuseLightMap", "PbrTemplate", "PbrTransparentTemplate",
  ]

  /// Stroke brushes whose geometry class has no StrokeKit port yet (BrushKit maps them to `.unsupported`; the app
  /// lists them as "coming soon"). Empty since SquareBrush, SliceBrush, PlaitBrush, SnowflakeBrush, ThickGeometryBrush,
  /// Square3DPrintBrush, CandyCane and HolidayTree were ported; a future unported class is named here, and the test
  /// below fails if a name stays after its port exists.
  static let geometryNotPorted: [String: String] = [:]

  func testEveryCatalogBrushHasAPortOrIsOnTheNamedAllowList() throws {
    let cat = try BrushCatalog.bundled()
    var unported: [String] = []
    for b in cat.brushes where BrushFactory.maker(for: b.geometryConfig) == nil { unported.append(b.name) }
    XCTAssertEqual(Set(unported), Set(Self.notStrokeBrushes).union(Self.geometryNotPorted.keys),
                   "a brush without a geometry port must be on the allow-list, and a ported one must not be")
    for (name, cls) in Self.geometryNotPorted {
      XCTAssertEqual(cat.descriptor(named: name)?.geometry.class, cls, name)
    }
  }

  /// A gentle S-curve, 60 samples over ~60 cm (canvas units are decimeters).
  private static let syntheticControlPoints: [ControlPoint] = (0 ..< 60).map { i in
    let t = Float(i) / 59
    let p = Vec3(t * 6 - 3, 12 + sin(t * 6) * 0.8, 2 + cos(t * 4) * 0.5)
    let q = Quat.lookRotation(forward: Vec3(1, 0.2, 0.1), up: .unityUp)
    return ControlPoint(position: p, orientation: q, pressure: 0.3 + 0.7 * t, timestampMs: UInt32(i * 11))
  }

  private func assertDrawsASyntheticStroke(_ b: BrushDescriptor, catalog cat: BrushCatalog) throws {
    var r = StrokeRecord(brushIndex: 0, color: [0.8, 0.4, 0.2, 1], brushSize: (b.sizeMin + b.sizeMax) / 2,
                         controlPoints: Self.syntheticControlPoints)
    r.seed = 12345
    let out = try StrokeGenerator.regenerate(r, brushGuid: b.guid, catalog: cat)
    let g = try XCTUnwrap(out, "\(b.name) discarded a 60-point stroke").geometry
    XCTAssertGreaterThan(g.numVerts, 0, b.name)
    XCTAssertTrue(g.verifySizes(), b.name)
    XCTAssertTrue(g.vertices.allSatisfy { $0.x.isFinite && $0.y.isFinite && $0.z.isFinite }, b.name)
    XCTAssertTrue(g.tris.allSatisfy { $0 >= 0 && Int($0) < g.numVerts }, b.name)
  }

  func testEveryUserVisibleBrushDrawsASyntheticStroke() throws {
    let cat = try BrushCatalog.bundled()
    for b in cat.userVisible { try assertDrawsASyntheticStroke(b, catalog: cat) }
  }

  /// All 136 catalog descriptors except the named allow-lists: the experimental `X` brushes with a ported
  /// geometry class (tubes, flat, quad strips, hull, sprays, particles) generate geometry too, and an
  /// unported one fails with `unsupportedGeometry` instead of crashing.
  func testEveryPortedCatalogBrushDrawsASyntheticStroke() throws {
    let cat = try BrushCatalog.bundled()
    var drawn = 0
    for b in cat.brushes where !Self.notStrokeBrushes.contains(b.name) && Self.geometryNotPorted[b.name] == nil {
      try assertDrawsASyntheticStroke(b, catalog: cat)
      drawn += 1
    }
    XCTAssertEqual(drawn, cat.brushes.count - Self.notStrokeBrushes.count - Self.geometryNotPorted.count)
    XCTAssertGreaterThanOrEqual(drawn, 120)
    for (name, cls) in Self.geometryNotPorted {
      let b = try XCTUnwrap(cat.descriptor(named: name), name)
      var r = StrokeRecord(brushIndex: 0, color: [1, 1, 1, 1], brushSize: b.sizeMin, controlPoints: Self.syntheticControlPoints)
      r.seed = 1
      XCTAssertThrowsError(try StrokeGenerator.regenerate(r, brushGuid: b.guid, catalog: cat), name) { error in
        XCTAssertEqual(error as? StrokeGenerationError, .unsupportedGeometry(cls), name)
      }
    }
  }

  func testAllPerfTestFixturesRegenerate() throws {
    let cat = try BrushCatalog.bundled()
    let files = try FileManager.default.contentsOfDirectory(at: Self.perfTest, includingPropertiesForKeys: nil)
      .filter { $0.pathExtension == "tilt" && !$0.lastPathComponent.contains("Dense") }
    XCTAssertGreaterThanOrEqual(files.count, 30)
    for url in files {
      let doc = try TiltDocument(contentsOf: url)
      var generated = 0
      for s in doc.sketch.strokes {
        if let g = try StrokeGenerator.regenerate(s, brushGuid: doc.brushGuid(for: s), catalog: cat), g.geometry.numVerts > 0 {
          generated += 1
        }
      }
      XCTAssertGreaterThan(generated, 0, url.lastPathComponent)
    }
  }
}
