import XCTest
@testable import BrushKit

final class BrushCatalogTests: XCTestCase {
  func testBundledCatalogLoads() throws {
    let cat = try BrushCatalog.bundled()
    XCTAssertEqual(cat.tiltBrushes.count, 136)
    XCTAssertGreaterThanOrEqual(cat.userVisible.count, 45)
    let light = try XCTUnwrap(cat.descriptor(named: "Light"))
    XCTAssertEqual(light.guid, UUID(uuidString: "2241cd32-8ba2-48a5-9ee7-2caef7e9ed62"))
    XCTAssertEqual(light.blendMode, .additive)
    XCTAssertEqual(light.material.shader, "Brush/Bloom")
    XCTAssertEqual(light.geometryConfig, .quadStrip(.stretch(storeWidthInTexcoord0Z: false)))
    XCTAssertTrue(light.isUserVisible)
  }

  func testGeometryConfigsAreTyped() throws {
    let cat = try BrushCatalog.bundled()
    guard case .tube(let comet) = cat.descriptor(named: "Comet")!.geometryConfig else { return XCTFail() }
    XCTAssertEqual(comet.shapeModifier, .comet)
    XCTAssertEqual(comet.capAspect, 0.1, accuracy: 1e-6)
    guard case .tube(let petal) = cat.descriptor(named: "Petal")!.geometryConfig else { return XCTFail() }
    XCTAssertEqual(petal.pointsInClosedCircle, 5)
    XCTAssertTrue(petal.hardEdges)
    XCTAssertEqual(cat.descriptor(named: "Electricity")!.geometryConfig, .flat(uvStyle: .stretch, offsetInTexcoord1: true))
    XCTAssertEqual(cat.descriptor(named: "Bubbles")!.geometryConfig, .geniusParticles)
    if case .hull = cat.descriptor(named: "MatteHull")!.geometryConfig {} else { XCTFail() }
    // Every shipping brush maps to a supported geometry family.
    for b in cat.brushes where b.shipping && b.folder == "Basic" {
      if case .unsupported(let c) = b.geometryConfig { XCTFail("\(b.name) unsupported: \(c)") }
    }
  }

  func testSupersedeChainUpgradesOnLoadAndDowngradesOnSave() throws {
    let cat = try BrushCatalog.bundled()
    let ink = UUID(uuidString: "f5c336cf-5108-4b40-ade9-c687504385ab")!
    let inkSingleSided = UUID(uuidString: "c0012095-3ffd-4040-8ee1-fc180d346eaa")!
    XCTAssertEqual(cat.resolveForLoad(inkSingleSided), ink)
    XCTAssertEqual(cat.resolveForSave(ink), inkSingleSided)
    XCTAssertFalse(cat.descriptor(for: inkSingleSided)!.isUserVisible)
    // Unknown GUIDs pass through unchanged.
    let unknown = UUID()
    XCTAssertEqual(cat.resolveForLoad(unknown), unknown)
  }

  func testEnvironmentsLoad() throws {
    let envs = try EnvironmentCatalog.bundled()
    XCTAssertEqual(envs.count, 15)
    let std = try XCTUnwrap(envs.first { $0.guid == EnvironmentCatalog.standardGuid })
    XCTAssertEqual(std.lights.count, 2)
    XCTAssertTrue(std.lights[0].shadows)
    XCTAssertEqual(std.lights[0].hdrColor.x, 0.4862745 * 1.6, accuracy: 1e-5)
    XCTAssertEqual(std.fog.density ?? 0, 0.0025, accuracy: 1e-7)
  }

  func testEveryUserVisibleBrushHasItsTextures() throws {
    let cat = try BrushCatalog.bundled()
    let resources = URL(fileURLWithPath: #filePath)
      .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
      .deletingLastPathComponent().deletingLastPathComponent()
      .appendingPathComponent("Resources/Brushes")
    for b in cat.userVisible {
      for (slot, rel) in b.material.textures {
        XCTAssertTrue(FileManager.default.fileExists(atPath: resources.appendingPathComponent(rel).path),
                      "\(b.name) missing \(slot) at \(rel)")
      }
    }
  }
}
