// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// The shipped sample sketches: every entry of Samples/samples.json is in the bundle, unchanged, and carries the
// credit CC BY asks for (title, artist, source, license).

import CryptoKit
import XCTest

@testable import CreativityGym

@MainActor
final class SampleCreditTests: XCTestCase {
  func testEverySampleIsBundledUnchangedWithItsCredit() throws {
    let credits = SampleCredit.bundled()
    XCTAssertGreaterThanOrEqual(credits.count, 50)
    XCTAssertEqual(Set(credits.map(\.assetID)).count, credits.count)
    XCTAssertEqual(Set(credits.map(\.name)).count, credits.count)
    let root = try XCTUnwrap(Bundle.main.resourceURL).appendingPathComponent("Samples")
    // Every bundled sketch has a credit: no file ships without one.
    let files = try FileManager.default.contentsOfDirectory(atPath: root.path).filter { $0.hasSuffix(".tilt") }
    XCTAssertEqual(Set(files), Set(credits.map(\.file)))
    for credit in credits {
      let data = try Data(contentsOf: root.appendingPathComponent(credit.file))
      let hash = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
      XCTAssertEqual(hash, credit.sha256, credit.file)
      XCTAssertFalse(credit.title.isEmpty || credit.artist.isEmpty, credit.file)
      XCTAssertTrue(["CC BY 3.0", "CC BY 4.0"].contains(credit.license), credit.license)
      XCTAssertEqual(credit.source.host, "icosa.gallery")
      XCTAssertEqual(credit.licenseURL.host, "creativecommons.org")
    }
  }

  func testTheSamplesComeFirstInManifestOrder() {
    let sketches = BundledSketch.discover()
    let credits = SampleCredit.bundled()
    XCTAssertEqual(sketches.prefix(credits.count).map(\.name), credits.map(\.name))
    XCTAssertTrue(sketches.prefix(credits.count).allSatisfy { $0.credit != nil })
    XCTAssertTrue(sketches.dropFirst(credits.count).allSatisfy { $0.credit == nil }, "fixtures carry no credit")
  }

  func testTheCreditLine() throws {
    let ronin = try XCTUnwrap(SampleCredit.bundled().first { $0.name == "Ronin" })
    XCTAssertEqual(ronin.line, "“Ronin” by Joshua, CC BY 3.0")
  }
}
