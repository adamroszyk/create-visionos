// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// The Painting widget: one of your paintings (or the sample of the day, credited to its artist) as a framed print you
// pin to a wall or set on a table. It reads what the app wrote into the App Group folder (App/Plume/Widget/
// WidgetShared.swift) and renders nothing itself. A tap opens the app on that sketch.
//
// visionOS 26: paper texture, elevated (a frame on the wall) or recessed (set into it) mounting, and a simplified face
// (picture only) when seen from far away (PaintingFrameView).

import AppIntents
import SwiftUI
import WidgetKit

@main
struct PlumeWidgetsBundle: WidgetBundle {
  var body: some Widget {
    PaintingWidget()
  }
}

struct PaintingWidget: Widget {
  var body: some WidgetConfiguration {
    AppIntentConfiguration(kind: WidgetShared.paintingKind, intent: PaintingWidgetIntent.self,
                           provider: PaintingProvider()) { entry in
      PaintingWidgetView(entry: entry)
    }
    .configurationDisplayName("Painting")
    .description("Hang your latest painting on the wall, or a new sample by an artist every day.")
    .supportedFamilies([.systemSmall, .systemMedium, .systemLarge, .systemExtraLarge, .systemExtraLargePortrait])
    .widgetTexture(.paper)
    .supportedMountingStyles([.elevated, .recessed])
    .contentMarginsDisabled()   // PaintingFrameView draws its own mat
  }
}

// MARK: Configuration

enum PaintingSourceOption: String, AppEnum {
  case latest
  case sampleOfTheDay

  static var typeDisplayRepresentation: TypeDisplayRepresentation { "Painting" }
  static var caseDisplayRepresentations: [PaintingSourceOption: DisplayRepresentation] {
    [.latest: "Latest painting", .sampleOfTheDay: "Sample of the day"]
  }

  var source: WidgetSource {
    switch self {
    case .latest: return .latest
    case .sampleOfTheDay: return .sampleOfTheDay
    }
  }
}

struct PaintingWidgetIntent: WidgetConfigurationIntent {
  static var title: LocalizedStringResource { "Painting" }
  static var description: IntentDescription { "Choose your latest painting or the sample of the day." }

  @Parameter(title: "Show", default: .latest)
  var source: PaintingSourceOption
}

// MARK: Timeline

struct PaintingEntry: TimelineEntry {
  let date: Date
  let painting: WidgetPainting?
  let folder: URL?
}

struct PaintingProvider: AppIntentTimelineProvider {
  private func load() -> (WidgetSnapshot?, URL?) {
    guard let folder = WidgetShared.folder() else { return (nil, nil) }
    let data = try? Data(contentsOf: folder.appendingPathComponent(WidgetShared.manifestName))
    return (data.flatMap(WidgetSnapshot.decode), folder)
  }

  func placeholder(in context: Context) -> PaintingEntry {
    let (snapshot, folder) = load()
    return PaintingEntry(date: Date(), painting: snapshot?.painting(for: .sampleOfTheDay, on: Date()), folder: folder)
  }

  func snapshot(for configuration: PaintingWidgetIntent, in context: Context) async -> PaintingEntry {
    let (snapshot, folder) = load()
    // The widget gallery shows the sample of the day when you have not saved a painting yet (same as `.latest`).
    return PaintingEntry(date: Date(), painting: snapshot?.painting(for: configuration.source.source, on: Date()), folder: folder)
  }

  func timeline(for configuration: PaintingWidgetIntent, in context: Context) async -> Timeline<PaintingEntry> {
    let (snapshot, folder) = load()
    let now = Date()
    let calendar = Calendar.current
    let source = configuration.source.source
    // A sample of the day turns the page at each midnight the app rendered ahead; "latest" changes only when the app
    // saves (it reloads the timeline), unless it is showing the sample until your first painting.
    let showsSample = source == .sampleOfTheDay || snapshot?.latest == nil
    let dates = showsSample ? (snapshot?.sampleChangeDates(from: now, calendar: calendar) ?? [now]) : [now]
    let entries = dates.map { date in
      PaintingEntry(date: date, painting: snapshot?.painting(for: source, on: date, calendar: calendar), folder: folder)
    }
    let tomorrow = calendar.startOfDay(for: calendar.date(byAdding: .day, value: 1, to: dates.last ?? now) ?? now)
    return Timeline(entries: entries, policy: .after(tomorrow))
  }
}

// MARK: View

struct PaintingWidgetView: View {
  let entry: PaintingEntry
  @Environment(\.widgetFamily) private var family

  var body: some View {
    PaintingFrameView(painting: entry.painting, folder: entry.folder, family: family)
      .containerBackground(PaintingFrameView.mat, for: .widget)
      .widgetURL(entry.painting?.link.url)
  }
}
