// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.

import SwiftUI
import WidgetKit
import XCTest
@testable import CreativityGym

final class WidgetTests: XCTestCase {
  private var utc: Calendar {
    var c = Calendar(identifier: .gregorian)
    c.timeZone = TimeZone(identifier: "UTC")!
    return c
  }

  private func date(_ text: String) -> Date { ISO8601DateFormatter().date(from: text)! }

  private func painting(_ kind: WidgetPainting.Kind, _ id: String, artist: String? = nil,
                        date: Date = Date(timeIntervalSince1970: 1_800_000_000)) -> WidgetPainting {
    WidgetPainting(kind: kind, id: id, name: id.replacingOccurrences(of: ".tilt", with: ""), artist: artist, date: date,
                   landscapeImage: "\(id)-L.png", portraitImage: "\(id)-P.png")
  }

  // MARK: Snapshot encoding

  func testTheSnapshotSurvivesARoundTrip() throws {
    var snapshot = WidgetSnapshot()
    snapshot.latest = painting(.mine, "Untitled 1.tilt")
    snapshot.samples = [.init(day: 9_000, painting: painting(.sample, "Ronin.tilt", artist: "Joshua"))]
    let data = try snapshot.encoded()
    XCTAssertEqual(WidgetSnapshot.decode(data), snapshot)
    XCTAssertTrue(String(decoding: data, as: UTF8.self).contains("\"artist\" : \"Joshua\""))
  }

  func testDamagedOrNewerManifestsAreIgnored() throws {
    XCTAssertNil(WidgetSnapshot.decode(Data("not json".utf8)))
    var future = WidgetSnapshot()
    future.version = WidgetSnapshot.currentVersion + 1
    XCTAssertNil(WidgetSnapshot.decode(try future.encoded()))
  }

  func testOnlySamplesCarryACredit() {
    XCTAssertEqual(painting(.sample, "Ronin.tilt", artist: "Joshua").creditLine, "by Joshua")
    XCTAssertNil(painting(.mine, "Untitled 1.tilt").creditLine)
  }

  // MARK: Choosing what to show

  func testLatestFallsBackToTheSampleOfTheDayUntilThereIsAPainting() {
    let day = SampleOfTheDay.dayNumber(of: date("2026-10-13T12:00:00Z"), calendar: utc)
    var snapshot = WidgetSnapshot()
    snapshot.samples = [.init(day: day, painting: painting(.sample, "Ronin.tilt", artist: "Joshua"))]
    let noon = date("2026-10-13T12:00:00Z")
    XCTAssertEqual(snapshot.painting(for: .latest, on: noon, calendar: utc)?.id, "Ronin.tilt")
    snapshot.latest = painting(.mine, "Untitled 1.tilt")
    XCTAssertEqual(snapshot.painting(for: .latest, on: noon, calendar: utc)?.id, "Untitled 1.tilt")
    XCTAssertEqual(snapshot.painting(for: .sampleOfTheDay, on: noon, calendar: utc)?.id, "Ronin.tilt")
    XCTAssertNil(WidgetSnapshot().painting(for: .latest, on: noon, calendar: utc))
  }

  func testEachDayShowsItsOwnSampleAndAfterTheLastOneKeepsIt() {
    var snapshot = WidgetSnapshot()
    snapshot.samples = [.init(day: 101, painting: painting(.sample, "B.tilt")), .init(day: 100, painting: painting(.sample, "A.tilt"))]
    XCTAssertEqual(snapshot.sample(forDay: 100)?.id, "A.tilt")
    XCTAssertEqual(snapshot.sample(forDay: 101)?.id, "B.tilt")
    XCTAssertEqual(snapshot.sample(forDay: 140)?.id, "B.tilt", "the app was not opened: keep the last one rendered")
    XCTAssertEqual(snapshot.sample(forDay: 90)?.id, "A.tilt")
  }

  func testTheSampleTimelineTurnsAtMidnight() {
    let now = date("2026-10-13T15:30:00Z")
    let today = SampleOfTheDay.dayNumber(of: now, calendar: utc)
    var snapshot = WidgetSnapshot()
    snapshot.samples = (today - 1 ... today + 2).map { .init(day: $0, painting: painting(.sample, "\($0).tilt")) }
    XCTAssertEqual(snapshot.sampleChangeDates(from: now, calendar: utc),
                   [now, date("2026-10-14T00:00:00Z"), date("2026-10-15T00:00:00Z")])
    XCTAssertEqual(snapshot.painting(for: .sampleOfTheDay, on: date("2026-10-14T00:00:00Z"), calendar: utc)?.id,
                   "\(today + 1).tilt")
  }

  func testDayNumbersChangeAtLocalMidnight() {
    XCTAssertEqual(SampleOfTheDay.dayNumber(of: date("2001-01-01T00:00:00Z"), calendar: utc), 0)
    let a = SampleOfTheDay.dayNumber(of: date("2026-10-13T23:59:59Z"), calendar: utc)
    let b = SampleOfTheDay.dayNumber(of: date("2026-10-14T00:00:00Z"), calendar: utc)
    XCTAssertEqual(b, a + 1)
    XCTAssertEqual(SampleOfTheDay.startOfDay(number: b, calendar: utc), date("2026-10-14T00:00:00Z"))
  }

  func testEverySampleComesUpBeforeAnyRepeats() {
    for count in [1, 2, 37, 57, 74] {
      let picks = (500 ..< 500 + count).compactMap { SampleOfTheDay.index(day: $0, count: count) }
      XCTAssertEqual(Set(picks).count, count, "count \(count)")
      XCTAssertTrue(picks.allSatisfy { (0 ..< count).contains($0) })
    }
    XCTAssertNil(SampleOfTheDay.index(day: 3, count: 0))
    XCTAssertEqual(SampleOfTheDay.index(day: -3, count: 57).map { (0 ..< 57).contains($0) }, true)
  }

  // MARK: What a run renders

  func testANewSaveIsRenderedAndAnUnchangedOneIsNot() {
    let saved = Date(timeIntervalSince1970: 1_800_000_000.4)
    let sketch = WidgetSourceSketch(kind: .mine, id: "Untitled 1.tilt", name: "Untitled 1", artist: nil, date: saved,
                                    url: URL(fileURLWithPath: "/tmp/Untitled 1.tilt"))
    XCTAssertEqual(WidgetPlan.make(current: nil, latest: sketch, samples: [], today: 0).renderLatest, sketch)

    var current = WidgetSnapshot()
    current.latest = painting(.mine, "Untitled 1.tilt", date: Date(timeIntervalSince1970: 1_800_000_000))
    XCTAssertTrue(WidgetPlan.make(current: current, latest: sketch, samples: [], today: 0).isEmpty,
                  "same file, same second: nothing to do")

    var edited = sketch
    edited.date = saved.addingTimeInterval(5)
    XCTAssertEqual(WidgetPlan.make(current: current, latest: edited, samples: [], today: 0).renderLatest, edited)

    let gone = WidgetPlan.make(current: current, latest: nil, samples: [], today: 0)
    XCTAssertTrue(gone.clearLatest)
  }

  func testSamplesAreRenderedOncePerDayAndPastDaysDropped() {
    func sample(_ day: Int, _ id: String) -> WidgetSourceSketch {
      WidgetSourceSketch(kind: .sample, id: id, name: id, artist: "A", date: Date(), url: URL(fileURLWithPath: "/tmp/\(id)"), day: day)
    }
    var current = WidgetSnapshot()
    current.samples = [.init(day: 9, painting: painting(.sample, "Old.tilt")),
                       .init(day: 10, painting: painting(.sample, "Ten.tilt"))]
    let plan = WidgetPlan.make(current: current, latest: nil, samples: [sample(10, "Ten.tilt"), sample(11, "Eleven.tilt")],
                               today: 10)
    XCTAssertEqual(plan.keepSamples.map(\.day), [10])
    XCTAssertEqual(plan.renderSamples.map(\.id), ["Eleven.tilt"])
    XCTAssertFalse(plan.clearLatest)
  }

  // MARK: Links

  func testALinkRoundTripsAndSurvivesSpaces() throws {
    let link = PlumeLink(kind: .mine, id: "My Sketch 2.tilt")
    XCTAssertEqual(link.url.scheme, "plume")
    XCTAssertEqual(PlumeLink(url: link.url), link)
    let sample = PlumeLink(kind: .sample, id: "Ronin.tilt")
    XCTAssertEqual(PlumeLink(url: sample.url), sample)
    XCTAssertEqual(PlumeLink(url: try XCTUnwrap(URL(string: "plume://open?sketch=A%20B.tilt"))), PlumeLink(kind: .mine, id: "A B.tilt"))
  }

  func testLinksCannotNameAnythingOutsideTheSketchFolders() {
    for text in ["plume://open?sketch=../Library/x.tilt", "plume://open?sketch=a/b.tilt", "plume://open?sketch=.hidden.tilt",
                 "plume://open?sketch=notes.txt", "plume://open", "plume://delete?sketch=a.tilt", "https://open?sketch=a.tilt",
                 "file:///tmp/a.tilt"] {
      XCTAssertNil(PlumeLink(url: URL(string: text)!), text)
    }
  }

  @MainActor
  func testAWidgetLinkToADeletedSketchSaysSo() async throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("plume-widget-\(UUID().uuidString)")
    addTeardownBlock { try? FileManager.default.removeItem(at: dir) }
    let suite = "plume.tests.\(UUID().uuidString)"
    let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
    addTeardownBlock { defaults.removePersistentDomain(forName: suite) }
    let model = AppModel(defaults: defaults, store: try SketchStore(directory: dir))
    let opened = await model.openWidgetLink(PlumeLink(kind: .mine, id: "Gone.tilt"))
    XCTAssertFalse(opened)
    if case .failed(let text) = model.loadState { XCTAssertTrue(text.contains("Gone")) } else { XCTFail("\(model.loadState)") }
  }

  @MainActor
  func testTheSampleOfTheDayIsAShippedSampleWithItsArtist() throws {
    let samples = SampleCredit.bundled()
    try XCTSkipIf(samples.isEmpty, "no samples in this build")
    let day = SampleOfTheDay.dayNumber(of: Date())
    let pick = try XCTUnwrap(SampleOfTheDay.index(day: day, count: samples.count))
    XCTAssertFalse(samples[pick].artist.isEmpty)
    XCTAssertTrue(PlumeLink.isPlainFileName(samples[pick].file), "every sample file can be named by a link")
    XCTAssertTrue(samples.allSatisfy { PlumeLink.isPlainFileName($0.file) })
  }

  // MARK: Pictures (writes PNGs for review when PLUME_WIDGET_SNAPSHOT_DIR is set: TEST_RUNNER_PLUME_WIDGET_SNAPSHOT_DIR)

  @MainActor
  func testRendersTheWidgetFaces() async throws {
    let out = ProcessInfo.processInfo.environment["PLUME_WIDGET_SNAPSHOT_DIR"].map { URL(fileURLWithPath: $0) }
    try XCTSkipIf(out == nil, "set PLUME_WIDGET_SNAPSHOT_DIR to render the widget faces")
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("plume-widget-\(UUID().uuidString)")
    addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
    let model = AppModel(store: nil)
    let writer = WidgetStillWriter(folder: folder, catalog: model.catalog)
    let root = try XCTUnwrap(Bundle.main.resourceURL?.appendingPathComponent("Samples"))
    let sample = WidgetSourceSketch(kind: .sample, id: "Ronin.tilt", name: "Ronin", artist: "Joshua", date: Date(),
                                    url: root.appendingPathComponent("Ronin.tilt"), day: 10)
    let changed = await writer.update(latest: nil, samples: [sample], today: 10)
    XCTAssertTrue(changed)
    let snapshot = try XCTUnwrap(WidgetSnapshot.decode(Data(contentsOf: writer.manifestURL)))
    let shown = try XCTUnwrap(snapshot.sample(forDay: 10))
    XCTAssertEqual(shown.creditLine, "by Joshua")
    XCTAssertNotNil(UIImage(contentsOfFile: folder.appendingPathComponent(shown.landscapeImage).path))
    XCTAssertNotNil(UIImage(contentsOfFile: folder.appendingPathComponent(shown.portraitImage).path))
    // A second run with nothing new renders nothing.
    let again = await writer.update(latest: nil, samples: [sample], today: 10)
    XCTAssertFalse(again)

    guard let out else { return }
    try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
    // Approximate visionOS widget sizes in points.
    let faces: [(String, WidgetFamily, CGSize, LevelOfDetail)] = [
      ("small", .systemSmall, CGSize(width: 158, height: 158), .default),
      ("medium", .systemMedium, CGSize(width: 338, height: 158), .default),
      ("large", .systemLarge, CGSize(width: 338, height: 354), .default),
      ("xl", .systemExtraLarge, CGSize(width: 715, height: 354), .default),
      ("xl-portrait", .systemExtraLargePortrait, CGSize(width: 354, height: 715), .default),
      ("large-far", .systemLarge, CGSize(width: 338, height: 354), .simplified),
      ("small-far", .systemSmall, CGSize(width: 158, height: 158), .simplified),
    ]
    for (name, family, size, detail) in faces {
      let view = PaintingFrameView(painting: shown, folder: folder, family: family)
        .environment(\.levelOfDetail, detail)
        .frame(width: size.width, height: size.height)
        .background(PaintingFrameView.mat)
      let renderer = ImageRenderer(content: view)
      renderer.scale = 2
      let png = try XCTUnwrap(renderer.uiImage?.pngData(), name)
      try png.write(to: out.appendingPathComponent("widget-\(name).png"))
    }
    let empty = ImageRenderer(content: PaintingFrameView(painting: nil, folder: nil, family: .systemMedium)
      .frame(width: 338, height: 158).background(PaintingFrameView.mat))
    empty.scale = 2
    try XCTUnwrap(empty.uiImage?.pngData()).write(to: out.appendingPathComponent("widget-empty.png"))
  }
}
