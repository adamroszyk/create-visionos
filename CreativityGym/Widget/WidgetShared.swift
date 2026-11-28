// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// What the app and the Painting widget (App/PlumeWidgets) share: the App Group folder, the snapshot the app writes
// there (a JSON manifest and diorama PNGs), the choice of what a widget shows, and the `plume://open` link a widget
// opens. Compiled into both targets, so Foundation only; every type is nonisolated (the app target defaults to the
// main actor, the extension does not).
//
// The widget extension cannot render a diorama (no brushes, no Metal engine), so the app renders the pictures ahead:
// its newest saved sketch, and the sample of the day for today and the next few days, so a wall widget still turns
// the page at midnight while the app is closed.

import Foundation

nonisolated enum WidgetShared {
  /// Info.plist key holding the App Group id (`group.$(PLUME_BUNDLE_PREFIX).plume`, set in project.yml for both
  /// targets so the id follows the bundle prefix).
  static let appGroupInfoKey = "PlumeAppGroup"
  /// The widget's `kind` (WidgetCenter reloads by it).
  static let paintingKind = "PlumePainting"
  static let manifestName = "widget.json"

  static func appGroupID(in bundle: Bundle = .main) -> String? {
    (bundle.object(forInfoDictionaryKey: appGroupInfoKey) as? String).flatMap { $0.isEmpty ? nil : $0 }
  }

  /// `<App Group container>/Widget`, nil when the group is not in the entitlements (or not registered).
  static func folder(in bundle: Bundle = .main) -> URL? {
    guard let id = appGroupID(in: bundle),
          let root = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: id) else { return nil }
    return root.appendingPathComponent("Widget", isDirectory: true)
  }
}

/// One picture a widget can show.
nonisolated struct WidgetPainting: Codable, Equatable, Sendable {
  enum Kind: String, Codable, Sendable {
    /// One of your saved sketches (`Documents/Sketches`).
    case mine
    /// A shipped CC BY sample (`Samples/samples.json`).
    case sample
  }

  var kind: Kind
  /// The file name: `Untitled 1.tilt` in the sketch folder, or the sample's `file` in samples.json.
  var id: String
  var name: String
  /// The sample's artist (CC BY: shown with the work). Nil for your own sketches.
  var artist: String?
  /// When it was saved (yours) or the day it is the sample of (samples).
  var date: Date
  /// PNG file names in the widget folder: a 4:3 landscape and a 3:4 portrait diorama.
  var landscapeImage: String
  var portraitImage: String

  /// "by Joshua" for a sample, nil for your own.
  var creditLine: String? { artist.map { String(localized: "by \($0)") } }

  /// The link that opens it in the app.
  var link: PlumeLink { PlumeLink(kind: kind, id: id) }
}

/// The manifest the app writes next to the pictures.
nonisolated struct WidgetSnapshot: Codable, Equatable, Sendable {
  static let currentVersion = 1

  var version = WidgetSnapshot.currentVersion
  /// Your most recently saved sketch; nil until you have one.
  var latest: WidgetPainting?
  /// Samples of the day, keyed by `day` (`SampleOfTheDay.dayNumber`), the ones rendered ahead.
  var samples: [DaySample] = []

  struct DaySample: Codable, Equatable, Sendable {
    var day: Int
    var painting: WidgetPainting
  }

  func encoded() throws -> Data {
    let encoder = JSONEncoder()
    encoder.dateEncodingStrategy = .iso8601
    encoder.outputFormatting = [.sortedKeys, .prettyPrinted]
    return try encoder.encode(self)
  }

  /// Nil for missing, damaged or newer-version data (the widget then shows its placeholder).
  static func decode(_ data: Data) -> WidgetSnapshot? {
    let decoder = JSONDecoder()
    decoder.dateDecodingStrategy = .iso8601
    guard let snapshot = try? decoder.decode(WidgetSnapshot.self, from: data),
          snapshot.version <= currentVersion else { return nil }
    return snapshot
  }

  /// The sample for `day`: that day's if it was rendered, else the nearest earlier one, else the earliest.
  func sample(forDay day: Int) -> WidgetPainting? {
    let sorted = samples.sorted { $0.day < $1.day }
    return (sorted.last { $0.day <= day } ?? sorted.first)?.painting
  }

  /// What a widget set to `source` shows on `date`. "Latest painting" falls back to the sample of the day until you
  /// have saved a sketch.
  func painting(for source: WidgetSource, on date: Date, calendar: Calendar = .current) -> WidgetPainting? {
    let today = sample(forDay: SampleOfTheDay.dayNumber(of: date, calendar: calendar))
    switch source {
    case .latest: return latest ?? today
    case .sampleOfTheDay: return today
    }
  }

  /// The days (from `date` on) on which a "sample of the day" widget changes picture: the starts of the days that
  /// have a rendered sample, `date` itself first.
  func sampleChangeDates(from date: Date, calendar: Calendar = .current) -> [Date] {
    let today = SampleOfTheDay.dayNumber(of: date, calendar: calendar)
    let later = samples.map(\.day).filter { $0 > today }.sorted()
    return [date] + later.map { SampleOfTheDay.startOfDay(number: $0, calendar: calendar) }
  }
}

/// What a widget shows (its configuration).
nonisolated enum WidgetSource: String, Codable, Sendable, CaseIterable {
  case latest
  case sampleOfTheDay
}

/// The sample of the day: every sample once before any repeats, the same one all day, in a fixed shuffled order.
nonisolated enum SampleOfTheDay {
  /// Whole days since 2001-01-01 in `calendar`'s time zone.
  static func dayNumber(of date: Date, calendar: Calendar = .current) -> Int {
    let reference = DateComponents(year: 2001, month: 1, day: 1)
    let start = calendar.date(from: reference) ?? Date(timeIntervalSinceReferenceDate: 0)
    return calendar.dateComponents([.day], from: calendar.startOfDay(for: start), to: calendar.startOfDay(for: date)).day ?? 0
  }

  static func startOfDay(number: Int, calendar: Calendar = .current) -> Date {
    let reference = calendar.date(from: DateComponents(year: 2001, month: 1, day: 1)) ?? Date(timeIntervalSinceReferenceDate: 0)
    return calendar.date(byAdding: .day, value: number, to: calendar.startOfDay(for: reference)) ?? reference
  }

  /// The index into `count` samples for `day`. A step coprime with `count` visits them all before repeating.
  static func index(day: Int, count: Int) -> Int? {
    guard count > 0 else { return nil }
    var step = 37 % count
    if step == 0 { step = 1 }
    while gcd(step, count) != 1 { step += 1 }
    let i = (day % count) * step % count
    return i < 0 ? i + count : i
  }

  private static func gcd(_ a: Int, _ b: Int) -> Int { b == 0 ? a : gcd(b, a % b) }
}

/// `plume://open?kind=mine&sketch=Untitled%201.tilt`: opens a saved sketch or a sample in the app.
nonisolated struct PlumeLink: Equatable, Sendable {
  static let scheme = "plume"

  var kind: WidgetPainting.Kind
  /// A bare file name (never a path).
  var id: String

  var url: URL {
    var c = URLComponents()
    c.scheme = Self.scheme
    c.host = "open"
    c.queryItems = [URLQueryItem(name: "kind", value: kind.rawValue), URLQueryItem(name: "sketch", value: id)]
    return c.url ?? URL(string: "\(Self.scheme)://open")!
  }

  /// Nil for anything that is not a well-formed `plume://open` link to a plain `.tilt` file name.
  init?(url: URL) {
    guard url.scheme?.lowercased() == Self.scheme, url.host?.lowercased() == "open",
          let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems,
          let id = items.first(where: { $0.name == "sketch" })?.value else { return nil }
    let kind = items.first { $0.name == "kind" }?.value.flatMap(WidgetPainting.Kind.init(rawValue:)) ?? .mine
    guard Self.isPlainFileName(id) else { return nil }
    self.init(kind: kind, id: id)
  }

  init(kind: WidgetPainting.Kind, id: String) {
    self.kind = kind
    self.id = id
  }

  /// A `.tilt` file name with no folder in it: the link can only name something inside the app's own folders.
  static func isPlainFileName(_ name: String) -> Bool {
    !name.isEmpty && !name.contains("/") && !name.contains("\\") && !name.hasPrefix(".") && !name.contains("\0")
      && name.lowercased().hasSuffix(".tilt")
  }
}
