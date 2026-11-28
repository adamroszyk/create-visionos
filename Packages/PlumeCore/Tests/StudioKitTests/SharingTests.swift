// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// Workstream C (docs/room-and-sharing-plan.md): the Icosa client against fixture JSON (trimmed live responses of
// 2026-10-19, plus two synthetic entries), the credit and letter metadata round-trips, and the letter replay schedule.

import Foundation
import MiniZip
import PlumeMath
import TiltFormat
import XCTest
@testable import StudioKit

private let icosaFixtures = URL(fileURLWithPath: #filePath)
  .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
  .appendingPathComponent("Fixtures/Icosa")

/// Answers each request from a table of URL -> (status, body), recording what was asked.
private final class FixtureFetcher: HTTPFetching, @unchecked Sendable {
  var routes: [(match: (URL) -> Bool, status: Int, body: Data)] = []
  private(set) var requests: [URLRequest] = []
  private let lock = NSLock()

  func on(_ match: @escaping (URL) -> Bool, status: Int = 200, body: Data) { routes.append((match, status, body)) }

  func fetch(_ request: URLRequest, maxBytes: Int?) async throws -> (Data, HTTPURLResponse) {
    lock.withLock { requests.append(request) }
    guard let url = request.url, let route = routes.first(where: { $0.match(url) }) else { throw URLError(.badURL) }
    if let maxBytes, route.body.count > maxBytes { throw IcosaError.tooLarge(limit: maxBytes) }
    return (route.body, HTTPURLResponse(url: url, statusCode: route.status, httpVersion: nil, headerFields: nil)!)
  }
}

private func sampleTilt(strokes: Int = 3, authors: [String]? = nil, timestamps: [UInt32]? = nil) throws -> Data {
  var meta = SketchMetadata()
  meta.brushIndex = [UUID(uuidString: "429ed64a-4e97-4466-84d3-145a861ab684")!]
  meta.authors = authors
  let records = (0 ..< strokes).map { i -> StrokeRecord in
    let t0 = timestamps?[i] ?? UInt32(i * 400)
    let cps = (0 ..< 4).map { k in
      ControlPoint(position: Vec3(Float(i), Float(k), 2), orientation: .identity, pressure: 1, timestampMs: t0 + UInt32(k * 20))
    }
    return StrokeRecord(brushIndex: 0, color: SIMD4(1, 1, 1, 1), brushSize: 0.3, controlPoints: cps)
  }
  return try TiltDocument(metadata: meta, sketch: SketchBinary(strokes: records), thumbnail: Data([1, 2, 3])).encoded()
}

// MARK: - Icosa client

final class IcosaClientTests: XCTestCase {
  private func fixture(_ name: String) throws -> Data { try Data(contentsOf: icosaFixtures.appendingPathComponent(name)) }

  func testListDecodesFixtureAndDropsUnlistableLicences() async throws {
    let fetcher = FixtureFetcher()
    fetcher.on({ $0.path.hasSuffix("/v1/assets") }, body: try fixture("assets-page.json"))
    let page = try await IcosaClient(fetcher: fetcher).list(query: "dragon")
    // 5 in the fixture: 3 real CC BY, one synthetic BY-ND (dropped), one CC0 with only the Wayback copy (kept).
    XCTAssertEqual(page.assets.map(\.assetId), ["0gKTA4R2yq9", "cd0RjfD2nAY", "c10Gpq1YdGC", "fixtureWB001"])
    XCTAssertEqual(page.nextPageToken, "2")
    XCTAssertTrue(page.hasMore)
    let first = page.assets[0]
    XCTAssertEqual(first.title, "Great Gray Dragon")
    XCTAssertEqual(first.artist, "Nicolas Ångnell")
    XCTAssertEqual(first.licenseName, "CC BY 3.0")
    XCTAssertEqual(first.licenseURL?.absoluteString, "https://creativecommons.org/licenses/by/3.0/")
    XCTAssertEqual(first.pageURL.absoluteString, "https://icosa.gallery/view/0gKTA4R2yq9")
    XCTAssertEqual(first.thumbnailURL?.host, "s3.us-east-005.backblazeb2.com")
    XCTAssertEqual(page.assets[3].licenseName, "CC0 1.0")
  }

  func testListRequestShape() throws {
    let client = IcosaClient(fetcher: FixtureFetcher(), pageSize: 24)
    let r = client.listRequest(query: "  sea dragons ", pageToken: "3", orderBy: .newest)
    let items = URLComponents(url: r.url!, resolvingAgainstBaseURL: false)!.queryItems!
    let q = Dictionary(uniqueKeysWithValues: items.map { ($0.name, $0.value ?? "") })
    XCTAssertEqual(r.url?.host, "api.icosa.gallery")
    XCTAssertEqual(r.url?.path, "/v1/assets")
    XCTAssertEqual(q["format"], "TILT")
    XCTAssertEqual(q["curated"], "true")
    XCTAssertEqual(q["license"], "REMIXABLE")
    XCTAssertEqual(q["orderBy"], "NEWEST")
    XCTAssertEqual(q["pageSize"], "24")
    XCTAssertEqual(q["keywords"], "sea dragons")
    XCTAssertEqual(q["pageToken"], "3")
    XCTAssertEqual(r.httpMethod, "GET")
    XCTAssertNil(r.value(forHTTPHeaderField: "Range"))
    XCTAssertNil(r.value(forHTTPHeaderField: "Authorization"))
    let bare = client.listRequest(query: "", pageToken: nil, orderBy: .mostLiked)
    XCTAssertFalse(bare.url!.absoluteString.contains("keywords"))
    XCTAssertFalse(bare.url!.absoluteString.contains("pageToken"))
  }

  func testAssetDetailAndIDValidation() async throws {
    let fetcher = FixtureFetcher()
    fetcher.on({ $0.path == "/v1/assets/a0_pjmT_q0x" }, body: try fixture("asset-detail.json"))
    let client = IcosaClient(fetcher: fetcher)
    let asset = try await client.asset(id: "a0_pjmT_q0x")
    XCTAssertEqual(asset.title, "The Birth of Venus")
    XCTAssertEqual(asset.artist, "Avery XR")
    XCTAssertEqual(asset.tiltURL?.absoluteString, "https://s3.us-east-005.backblazeb2.com/icosa-gallery/poly/a0_pjmT_q0x/sketch.tilt")
    XCTAssertNil(client.assetRequest(id: "../users/me"))
    XCTAssertNil(client.assetRequest(id: "a b"))
    XCTAssertNil(client.assetRequest(id: ""))
    do { _ = try await client.asset(id: "x/y"); XCTFail() } catch { XCTAssertEqual(error as? IcosaError, .badAssetID) }
  }

  func testTiltURLPrefersTheIcosaMirrorThenWayback() throws {
    let mirror = IcosaFormat(root: IcosaFile(url: URL(string: "https://b2.example/a/sketch.tilt")), formatType: "TILT", role: "POLYGONE_TILT_FORMAT")
    let wayback = IcosaFormat(root: IcosaFile(url: URL(string: "https://web.archive.org/x/sketch.tilt")), formatType: "TILT", role: "TILT_FORMAT")
    let gltf = IcosaFormat(root: IcosaFile(url: URL(string: "https://b2.example/a/sketch.gltf")), formatType: "GLTF2", role: "POLYGONE_GLTF_FORMAT")
    let plain = IcosaFormat(root: IcosaFile(url: URL(string: "http://insecure.example/sketch.tilt")), formatType: "TILT", role: "POLYGONE_TILT_FORMAT")
    XCTAssertEqual(IcosaAsset(assetId: "a", formats: [gltf, wayback, mirror]).tiltURL?.host, "b2.example")
    XCTAssertEqual(IcosaAsset(assetId: "a", formats: [gltf, wayback]).tiltURL?.host, "web.archive.org")
    XCTAssertNil(IcosaAsset(assetId: "a", formats: [gltf, plain]).tiltURL, "http is never used")
    XCTAssertNil(IcosaAsset(assetId: "a", formats: []).tiltURL)
  }

  func testErrorStatusesAndBadJSON() async {
    let fetcher = FixtureFetcher()
    fetcher.on({ $0.path.hasSuffix("/assets") }, status: 503, body: Data("busy".utf8))
    do { _ = try await IcosaClient(fetcher: fetcher).list(); XCTFail() } catch {
      XCTAssertEqual(error as? IcosaError, .badStatus(503))
    }
    let junk = FixtureFetcher()
    junk.on({ _ in true }, body: Data("<html>".utf8))
    do { _ = try await IcosaClient(fetcher: junk).list(); XCTFail() } catch { XCTAssertEqual(error as? IcosaError, .notJSON) }
  }

  func testDownloadValidatesTheTiltAndSendsNoRange() async throws {
    let tilt = try sampleTilt()
    let asset = IcosaAsset(assetId: "abc", displayName: "Tree", authorName: "Ana", license: "CREATIVE_COMMONS_BY",
                           licenseVersion: "4.0",
                           formats: [IcosaFormat(root: IcosaFile(url: URL(string: "https://b2.example/abc/sketch.tilt")),
                                                 formatType: "TILT", role: "POLYGONE_TILT_FORMAT")])
    let fetcher = FixtureFetcher()
    fetcher.on({ $0.host == "b2.example" }, body: tilt)
    let data = try await IcosaClient(fetcher: fetcher).downloadTilt(asset)
    XCTAssertEqual(data, tilt)
    XCTAssertEqual(fetcher.requests.count, 1)
    XCTAssertNil(fetcher.requests[0].value(forHTTPHeaderField: "Range"))

    let html = FixtureFetcher()
    html.on({ _ in true }, body: Data(repeating: 0x41, count: 200))
    do { _ = try await IcosaClient(fetcher: html).downloadTilt(asset); XCTFail() } catch {
      guard case .notATilt = error as? IcosaError else { return XCTFail("\(error)") }
    }
  }

  func testValidateTiltRejectsAZipWithoutTheSketch() throws {
    var zip = ZipWriter(prefix: try sampleTilt().prefix(16))
    try zip.add(path: "metadata.json", data: Data("{}".utf8))
    XCTAssertThrowsError(try IcosaClient.validateTilt(zip.finalize())) { error in
      XCTAssertEqual(error as? IcosaError, .notATilt("no data.sketch"))
    }
    XCTAssertNoThrow(try IcosaClient.validateTilt(try sampleTilt()))
  }
}

// MARK: - Safety

final class GallerySafetyTests: XCTestCase {
  func testHiddenAuthorsAndBrandFilter() {
    var a = IcosaAsset(assetId: "x", displayName: "Pikachu in the rain", authorName: "Kim")
    a.authorId = "K1"
    var b = IcosaAsset(assetId: "y", displayName: "Rainforest", authorName: "Lee")
    b.tags = ["nature"]
    var c = IcosaAsset(assetId: "z", displayName: "Marioneta", authorName: "Ana")
    c.description = "A puppet"
    var safety = GallerySafety()
    XCTAssertEqual(safety.visible([a, b, c]).map(\.assetId), ["y", "z"], "whole words only: Marioneta is not Mario")
    safety.filtersBrands = false
    XCTAssertEqual(safety.visible([a, b, c]).count, 3)
    safety.hiddenAuthors.insert(GallerySafety.authorKey(b)!)
    XCTAssertEqual(safety.visible([a, b, c]).map(\.assetId), ["x", "z"])
    XCTAssertEqual(GallerySafety.authorKey(a), "K1", "the id wins over the name")
    XCTAssertTrue(GallerySafety.containsWord("star wars", in: "My STAR WARS fan art"))
    XCTAssertFalse(GallerySafety.containsWord("lego", in: "legolas"))
  }
}

// MARK: - Credit and letter metadata

final class SketchCreditTests: XCTestCase {
  func testCreditRoundTripsThroughAFileAndKeepsTheRest() throws {
    let original = try sampleTilt(strokes: 4)
    var asset = IcosaAsset(assetId: "0gKTA4R2yq9", displayName: "Great Gray Dragon", authorName: "Nicolas Ångnell",
                           license: "CREATIVE_COMMONS_BY", licenseVersion: "3.0")
    asset.authorId = "9W"
    let credit = try XCTUnwrap(SketchCredit(asset: asset, now: Date(timeIntervalSince1970: 1_760_000_000)))
    XCTAssertEqual(credit.line, "“Great Gray Dragon” by Nicolas Ångnell, CC BY 3.0")
    XCTAssertEqual(credit.retrieved, "2025-10-09")
    let stamped = try credit.stamped(original)

    let raw = try TiltMetadataEditor.metadata(of: stamped)
    XCTAssertEqual(SketchCredit.read(fromMetadata: raw), credit)
    XCTAssertEqual(raw["SourceId"]?.stringValue, "0gKTA4R2yq9")
    XCTAssertNil(raw["AssetId"], "a download is not the user's upload")
    XCTAssertEqual(raw["Authors"]?.arrayValue?.compactMap(\.stringValue), ["Nicolas Ångnell"])

    // Strokes and thumbnail are untouched, and the file still opens.
    let a = try TiltDocument(data: original), b = try TiltDocument(data: stamped)
    XCTAssertEqual(a.sketch, b.sketch)
    XCTAssertEqual(b.thumbnail, Data([1, 2, 3]))
    XCTAssertNoThrow(try IcosaClient.validateTilt(stamped))

    // A copy of the file (duplicate) keeps the credit; so does a re-save through the document model.
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("plume-credit-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    addTeardownBlock { try? FileManager.default.removeItem(at: dir) }
    let library = SketchLibrary(sketchesFolder: dir)
    let url = dir.appendingPathComponent("Dragon.tilt")
    try stamped.write(to: url)
    let copy = try library.duplicate(url)
    XCTAssertEqual(SketchCredit.read(from: copy), credit)
    let resaved = try TiltDocument(data: stamped).encoded()
    XCTAssertEqual(SketchCredit.read(fromMetadata: try TiltMetadataEditor.metadata(of: resaved)), credit)
  }

  func testExistingAuthorsAreKeptAndNDIsRefused() throws {
    let stamped = try SketchCredit(title: "T", artist: "Ana", license: "CC BY 4.0").stamped(try sampleTilt(authors: ["Bo"]))
    XCTAssertEqual(try TiltMetadataEditor.metadata(of: stamped)["Authors"]?.arrayValue?.compactMap(\.stringValue), ["Bo"])
    XCTAssertNil(SketchCredit(asset: IcosaAsset(assetId: "n", license: "CREATIVE_COMMONS_BY_ND")))
    XCTAssertNil(SketchCredit.read(fromMetadata: try TiltMetadataEditor.metadata(of: try sampleTilt())))
  }

  func testLetterRoundTripAndCoexistsWithCredit() throws {
    let when = Date(timeIntervalSince1970: 1_790_000_000.75)
    let letter = SketchLetter(from: "  Ana ", message: "Happy birthday!\nLook up.", createdAt: when)
    XCTAssertEqual(letter.from, "Ana")
    let credited = try SketchCredit(title: "T", artist: "Bo", license: "CC0 1.0").stamped(try sampleTilt())
    let data = try letter.stamped(credited)
    let raw = try TiltMetadataEditor.metadata(of: data)
    let back = try XCTUnwrap(SketchLetter.read(fromMetadata: raw))
    XCTAssertEqual(back, letter)
    XCTAssertEqual(back.createdAt.timeIntervalSince1970, 1_790_000_000)
    XCTAssertEqual(back.replay, .timestamps)
    XCTAssertEqual(SketchCredit.read(fromMetadata: raw)?.artist, "Bo", "the letter keeps the credit")
    XCTAssertEqual(raw["PlumeExtras"]?["Letter"]?["Replay"]?.stringValue, "timestamps")
    XCTAssertNoThrow(try TiltDocument(data: data))
  }

  func testLetterLimitsAndFileName() {
    let long = SketchLetter(from: String(repeating: "f", count: 100), message: String(repeating: "m", count: 999))
    XCTAssertEqual(long.from?.count, SketchLetter.maxFromLength)
    XCTAssertEqual(long.message.count, SketchLetter.maxMessageLength)
    XCTAssertNil(SketchLetter(from: "   ", message: "hi").from)
    XCTAssertEqual(SketchLetter.fileName(for: "Garden/1: new"), "Garden-1- new.plumeletter")
    XCTAssertEqual(SketchLetter.fileName(for: ".."), "Letter.plumeletter")
  }
}

// MARK: - Replay schedule

final class ReplayScheduleTests: XCTestCase {
  func testShortSketchStretchesToTheMinimumAtMostFourTimes() {
    // 3 strokes, 1 s apart: 2 s of painting -> 8 s (x4).
    let s = ReplaySchedule(headTimestampsMs: [0, 1000, 2000])
    XCTAssertEqual(s.startTimes, [0, 4, 8])
    XCTAssertEqual(s.duration, 8)
    // 1 s of painting can only stretch to 4 s.
    XCTAssertEqual(ReplaySchedule(headTimestampsMs: [0, 500, 1000]).duration, 4, accuracy: 1e-9)
  }

  func testLongGapsAreCompressedTo1500ms() {
    // A 60 s pause becomes 1.5 s: 0.5 + 1.5 + 0.5 = 2.5 s of painting, stretched x3.2 to 8 s.
    let s = ReplaySchedule(headTimestampsMs: [0, 500, 60_500, 61_000])
    XCTAssertEqual(s.duration, 8, accuracy: 1e-9)
    XCTAssertEqual(s.startTimes[1], 1.6, accuracy: 1e-9)
    XCTAssertEqual(s.startTimes[2], 6.4, accuracy: 1e-9)
  }

  func testLongSessionsAreSqueezedTo30s() {
    // 200 strokes every 1 s: 199 s -> 30 s.
    let s = ReplaySchedule(headTimestampsMs: (0 ..< 200).map { UInt32($0 * 1000) })
    XCTAssertEqual(s.duration, 30, accuracy: 1e-9)
    XCTAssertEqual(s.startTimes.last!, 30, accuracy: 1e-9)
    XCTAssertEqual(s.startTimes[100], 30 * 100 / 199, accuracy: 1e-9)
  }

  func testMidLengthSketchKeepsItsRealTiming() {
    let s = ReplaySchedule(headTimestampsMs: [0, 1000, 5000, 12_000])   // gaps 1, 1.5, 1.5 -> 4 s... stretched x2 to 8
    XCTAssertEqual(s.duration, 8, accuracy: 1e-9)
    let real = ReplaySchedule(headTimestampsMs: (0 ..< 21).map { UInt32($0 * 1000) })   // 20 s stays 20 s
    XCTAssertEqual(real.duration, 20, accuracy: 1e-9)
    XCTAssertEqual(real.startTimes[7], 7, accuracy: 1e-9)
  }

  func testOrdersByTimestampNotFileOrder() {
    // File order 0, 2, 1 by time: stroke 1 (t=4000) appears last.
    let s = ReplaySchedule(headTimestampsMs: [0, 4000, 1000])
    XCTAssertEqual(s.startTimes[0], 0)
    XCTAssertLessThan(s.startTimes[2], s.startTimes[1])
    XCTAssertEqual(s.monotoneStartTimes, [0, s.startTimes[1], s.startTimes[1]])
  }

  func testUntimedAndDegenerateInputs() {
    XCTAssertEqual(ReplaySchedule(headTimestampsMs: []).startTimes, [])
    XCTAssertEqual(ReplaySchedule(headTimestampsMs: [42]).startTimes, [0])
    let flat = ReplaySchedule(headTimestampsMs: [0, 0, 0, 0, 0])
    XCTAssertEqual(flat.duration, 8)
    XCTAssertEqual(flat.startTimes, [0, 2, 4, 6, 8])
    let missing = ReplaySchedule(headTimestampsMs: [nil, 1000, nil, 3000])
    XCTAssertEqual(missing.startTimes[0], missing.startTimes[1], "a stroke with no points borrows the next time at the start")
    XCTAssertEqual(missing.startTimes[2], missing.startTimes[1])
    let many = ReplaySchedule(headTimestampsMs: Array(repeating: 0, count: 1000))
    XCTAssertEqual(many.duration, 30)
  }

  func testFromStrokeRecords() throws {
    let doc = try TiltDocument(data: try sampleTilt(strokes: 3, timestamps: [0, 2000, 4000]))
    let s = ReplaySchedule(strokes: doc.sketch.strokes)
    for (got, want) in zip(s.startTimes, [0.0, 4, 8]) { XCTAssertEqual(got, want, accuracy: 1e-9) }
  }
}
