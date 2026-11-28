import XCTest
import simd
@testable import TiltFormat
import MiniZip

final class TiltFormatFixtureTests: XCTestCase {
  func testFixturesPresent() {
    XCTAssertEqual(Fixtures.perfTestSketches.count, 35)
    XCTAssertEqual(Fixtures.goldens.count, 36)
  }

  /// Every PerfTest sketch (one per brush) parses and matches the Python reference dumper.
  func testAllPerfTestSketchesMatchGoldens() throws {
    for url in Fixtures.perfTestSketches + [Fixtures.tiltBrush("OneStroke.tilt")] {
      let name = url.lastPathComponent
      let g = try XCTUnwrap(Fixtures.goldens[name], name)
      let data = try Data(contentsOf: url)
      let zip = try ZipReader(data: data)
      XCTAssertEqual(zip.prefixLength, g.zipPrefixDelta, name)
      XCTAssertEqual(zip.entries.map(\.path), g.entries, name)

      let doc = try TiltDocument(data: data)
      XCTAssertEqual(Int(doc.sketch.version), g.sketchVersion, name)
      XCTAssertEqual(doc.sketch.strokes.count, g.numStrokes, name)
      XCTAssertEqual(doc.sketch.strokes.reduce(0) { $0 + $1.controlPoints.count }, g.totalControlPoints, name)
      XCTAssertEqual(doc.sketch.strokes.first(where: { !$0.controlPoints.isEmpty })?.controlPoints.first?.timestampMs, g.firstTimestamp, name)
      XCTAssertEqual(doc.sketch.strokes.last(where: { !$0.controlPoints.isEmpty })?.controlPoints.last?.timestampMs, g.lastTimestamp, name)
      XCTAssertEqual(doc.metadata.brushIndex.map { $0?.uuidString.lowercased() }, g.brushIndex ?? [], name)
      if let env = g.environment { XCTAssertEqual(doc.metadata.environmentPreset.uuidString.lowercased(), env, name) }
      XCTAssertNotNil(doc.thumbnail, name)
      // Old files carry no Seed extension: seeds are backfilled deterministically.
      XCTAssertTrue(doc.sketch.strokes.allSatisfy(\.seedWasBackfilled), name)
      for s in doc.sketch.strokes {
        XCTAssertTrue(s.brushIndex >= 0 && Int(s.brushIndex) < doc.metadata.brushIndex.count, name)
      }
    }
  }

  func testLosslessReSaveOfUneditedStrokes() throws {
    for url in Fixtures.perfTestSketches {
      let doc = try TiltDocument(contentsOf: url)
      let bytes = doc.sketch.write(policy: .preserveSource)
      XCTAssertEqual(bytes, doc.sourceSketchData, url.lastPathComponent)
    }
  }

  func testStandardWriteRoundTrips() throws {
    let doc = try TiltDocument(contentsOf: Fixtures.tiltBrush("PerfTest/Light.tilt"))
    let reread = try SketchBinary.read(doc.sketch.write(), brushGuids: doc.metadata.brushIndex.compactMap { $0 })
    XCTAssertEqual(reread.strokes.count, doc.sketch.strokes.count)
    for (a, b) in zip(reread.strokes, doc.sketch.strokes) {
      XCTAssertEqual(a.controlPoints, b.controlPoints)
      XCTAssertEqual(a.seed, b.seed)         // backfilled seed is now stored explicitly
      XCTAssertFalse(a.seedWasBackfilled)
      XCTAssertEqual(a.color, b.color)
      XCTAssertEqual(a.brushScale, b.brushScale)
      XCTAssertEqual(a.layer, 0)
    }
  }

  func testWholeDocumentRoundTrip() throws {
    let doc = try TiltDocument(contentsOf: Fixtures.tiltBrush("PerfTest/Smoke.tilt"))
    let bytes = try doc.encoded(applicationVersion: "0.1.0")
    XCTAssertEqual(bytes.prefix(4), Data("tilT".utf8))
    let zip = try ZipReader(data: bytes)
    XCTAssertEqual(zip.prefixLength, 16)  // offsets relative to the zip start, like Tilt Brush
    XCTAssertEqual(zip.entries.map(\.path), ["thumbnail.png", "data.sketch", "metadata.json"])
    XCTAssertTrue(zip.entries.allSatisfy { $0.compressionMethod == 0 })

    let again = try TiltDocument(data: bytes)
    XCTAssertEqual(again.sketch.strokes.map(\.controlPoints), doc.sketch.strokes.map(\.controlPoints))
    XCTAssertEqual(again.metadata.brushIndex, doc.metadata.brushIndex)
    XCTAssertEqual(again.metadata.environmentPreset, doc.metadata.environmentPreset)
    XCTAssertEqual(again.metadata.mirror, doc.metadata.mirror)
    XCTAssertEqual(again.metadata.schemaVersion, 3)
    XCTAssertEqual(again.metadata.applicationName, "Plume")
    XCTAssertEqual(again.thumbnail, doc.thumbnail)
  }

  func testWriteToDiskAtomically() throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }
    let url = dir.appendingPathComponent("Out.tilt")
    let doc = try TiltDocument(contentsOf: Fixtures.tiltBrush("PerfTest/Simple.tilt"))
    try doc.write(to: url)
    try doc.write(to: url)  // overwrite path
    XCTAssertEqual(try TiltDocument(contentsOf: url).sketch.strokes.count, 3)
    if let out = ProcessInfo.processInfo.environment["PLUME_EXPORT_ROUNDTRIP_DIR"] {
      try? FileManager.default.copyItem(at: url, to: URL(fileURLWithPath: out).appendingPathComponent("Simple-roundtrip.tilt"))
    }
  }

  func testTruncationNeverCrashes() throws {
    let data = try Data(contentsOf: Fixtures.tiltBrush("PerfTest/Simple.tilt"))
    let doc = try TiltDocument(data: data)
    let sk = doc.sourceSketchData!
    var rng = SystemRandomNumberGenerator()
    for _ in 0 ..< 300 {
      let cut = Int.random(in: 0 ..< sk.count, using: &rng)
      XCTAssertThrowsError(try SketchBinary.read(sk.prefix(cut)))
    }
    // Absurd counts must be rejected without allocating.
    var bad = sk
    bad.replaceSubrange(16 ..< 20, with: [0xFF, 0xFF, 0xFF, 0x7F])
    XCTAssertThrowsError(try SketchBinary.read(bad))
    XCTAssertThrowsError(try TiltDocument(data: data.prefix(100)))
    XCTAssertThrowsError(try TiltDocument(data: Data("PK".utf8)))
  }
}

final class TiltMetadataTests: XCTestCase {
  func testUnknownKeysAndOrderSurvive() throws {
    let json = """
    {
      "EnvironmentPreset": "AB080599-E465-4A6D-8587-43BF495AF68B",
      "brushIndex": ["89d104cd-d012-426b-b5b3-bbaee63ac43c"],
      "TextWidgets": [{"Text": "hi", "Mode": 1, "Weird": 1.2500000}],
      "SchemaVersion": 3,
      "Layers": [{"Name": "Main", "Visible": true, "Transform": [[0,0,0],[0,0,0,1],0]},
                 {"Name": "Sky", "Visible": false, "Transform": [[1,2,3],[0,0,0,1],2], "Locked": true}],
      "RequiredCapabilities": ["Foo"]
    }
    """
    let m = try SketchMetadata(json: Data(json.utf8))
    XCTAssertEqual(m.brushIndex.count, 1)                  // case-insensitive key match
    XCTAssertEqual(m.layers?.count, 2)
    XCTAssertEqual(m.layers?[0].transform.scale, 1)         // 0 coerced to 1
    XCTAssertEqual(m.layers?[1].visible, false)

    let out = try JSONParser.parse(m.encoded())
    XCTAssertEqual(out["TextWidgets"], try JSONParser.parse(Data(#"[{"Text": "hi", "Mode": 1, "Weird": 1.2500000}]"#.utf8)))
    XCTAssertEqual(out["Layers"]?.arrayValue?[1]["Locked"], .bool(true))   // unknown nested key kept
    XCTAssertNil(out["RequiredCapabilities"])                               // never written
    XCTAssertEqual(out["EnvironmentPreset"]?.stringValue, "ab080599-e465-4a6d-8587-43bf495af68b")  // lowercase D format
    XCTAssertEqual(out["SchemaVersion"]?.intValue, 3)
    XCTAssertNotNil(out["ThumbnailCameraTransformInRoomSpace"])
    XCTAssertEqual(out["Videos"], .array([]))
    // Key order of the original document is preserved.
    let keys = out.objectValue!.map(\.key)
    XCTAssertEqual(Array(keys.prefix(3)), ["EnvironmentPreset", "BrushIndex", "TextWidgets"])
  }

  func testLegacyUpgrades() throws {
    let json = """
    {
      "EnvironmentPreset": "ab080599-e465-4a6d-8587-43bf495af68b",
      "BrushIndex": [],
      "ThumbnailCameraTransform": {"position": [1, 2, 3], "orientation": [0, 0, 0, 1]},
      "Images": [{"FilePath": "C:\\\\Users\\\\me\\\\Pictures\\\\cat.png", "Transform": [[0,1,0],[0,0,0,1],2], "AspectRatio": 1.5}],
      "Set": ["Models/chair.obj"],
      "GuideIndex": [{"Type": "jminadgooco", "States": [{"Transform": [[0,0,0],[0,0,0,1],0], "Extents": [1,2,3]}]}]
    }
    """
    let m = try SketchMetadata(json: Data(json.utf8))
    XCTAssertEqual(m.thumbnailCameraTransformInRoomSpace.translation, SIMD3<Float>(1, 2, 3))
    XCTAssertEqual(m.images.first?.fileName, "cat.png")
    XCTAssertEqual(m.images.first?.pinStates, [true])
    XCTAssertEqual(m.guides.first?.type, .sphere)          // hashed 8.x name
    XCTAssertEqual(m.guides.first?.states.first?.pinned, true)  // schema 0 -> pinned
    XCTAssertEqual(m.models.first?.filePath, "Models/chair.obj")
    XCTAssertEqual(m.models.first?.rawTransforms?.count, 1)     // InSet -> RawTransforms (schema 2)
    XCTAssertEqual(m.models.first?.inSet, false)
    XCTAssertEqual(m.schemaVersion, 2)
    let out = try JSONParser.parse(m.encoded())
    XCTAssertNil(out["Images"]); XCTAssertNil(out["Set"]); XCTAssertNil(out["ThumbnailCameraTransform"])
    XCTAssertNotNil(out["ImageIndex"])
  }

  func testJSONParserEdgeCases() throws {
    let v = try JSONParser.parse(Data("\u{FEFF}{\"a\":\"\\u00e9\\ud83d\\ude00\",\"b\":[1e-5,-0.0,NaN],\"c\":null}".utf8))
    XCTAssertEqual(v["a"]?.stringValue, "é😀")
    XCTAssertEqual(v["b"]?.arrayValue?.count, 3)
    XCTAssertEqual(v["c"], .null)
    let text = String(decoding: JSONWriter.write(v), as: UTF8.self)
    XCTAssertFalse(text.contains("NaN"))
    XCTAssertThrowsError(try JSONParser.parse(Data("{\"a\":}".utf8)))
  }
}

final class DotNetHashTests: XCTestCase {
  func testGuidHashFormula() {
    // a=1 b=2 c=3 d=4 e=5 f=6 g..j k=0x0b  =>  1 ^ ((2<<16)|3) ^ ((6<<24)|0x0b)
    let u = UUID(uuidString: "00000001-0002-0003-0405-060708090a0b")!
    XCTAssertEqual(DotNetHash.guid(u), 0x0602_0009)
  }

  func testFloatHash() {
    XCTAssertEqual(DotNetHash.float(0), 0)
    XCTAssertEqual(DotNetHash.float(-0.0), 0)
    XCTAssertEqual(DotNetHash.float(1), 0x3F80_0000)
  }

  func testBackfillIsDeterministic() {
    let g = UUID(uuidString: "2241cd32-8ba2-48a5-9ee7-2caef7e9ed62")!
    let a = DotNetHash.backfillSeed(strokeIndex: 5, brushGuid: g, color: [0.1, 0.2, 0.3, 1], brushSize: 0.5)
    let b = DotNetHash.backfillSeed(strokeIndex: 5, brushGuid: g, color: [0.1, 0.2, 0.3, 1], brushSize: 0.5)
    let c = DotNetHash.backfillSeed(strokeIndex: 6, brushGuid: g, color: [0.1, 0.2, 0.3, 1], brushSize: 0.5)
    XCTAssertEqual(a, b)
    XCTAssertNotEqual(a, c)
  }

  func testColorOverrideRoundTrip() throws {
    let co = ColorOverride(mode: .multiply, colors: [SIMD4(255, 0, 0, 255), nil, nil, SIMD4(1, 2, 3, 4), nil, nil, nil, nil, SIMD4(9, 9, 9, 9)])
    XCTAssertEqual(try ColorOverride(parsing: co.encoded()), co)
    var s = StrokeRecord(brushIndex: 0, color: [1, 1, 1, 1], brushSize: 1,
                         controlPoints: Array(repeating: ControlPoint(position: .zero, orientation: .init(ix: 0, iy: 0, iz: 0, r: 1)), count: 9))
    s.colorOverride = co
    s.layer = 2
    let bin = SketchBinary(strokes: [s]).write()
    let back = try SketchBinary.read(bin)
    XCTAssertEqual(back.strokes[0].colorOverride, co)
    XCTAssertEqual(back.strokes[0].layer, 2)
  }
}
