// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// Keeps the Painting widget's pictures current (WidgetShared.swift has the format). After a save (at most once every
// `minInterval`), when the app goes to the background, and at launch, it renders the diorama of your newest saved
// sketch and of the samples of the day for today and the next `daysAhead` days, writes them as PNGs plus a manifest
// into the App Group folder, removes pictures nothing refers to, and asks WidgetKit to reload. Only what changed is
// rendered: a sketch is redone when its file's date changes, a sample once per day.
//
// Rendering and writing happen on a background queue (`WidgetStillWriter`); the renderer is made for a run and
// dropped after it, so it holds no GPU memory between runs.

import BrushKit
import Foundation
import Observation
import PlumeRender
import TiltFormat
import UIKit
import WidgetKit

/// A sketch to show, as plain values that can cross to the render queue.
nonisolated struct WidgetSourceSketch: Sendable, Equatable {
  var kind: WidgetPainting.Kind
  var id: String
  var name: String
  var artist: String?
  var date: Date
  var url: URL
  /// For samples: the day it is the sample of.
  var day: Int?
}

/// What a run has to do, decided from the manifest on disk (pure; unit-tested).
nonisolated struct WidgetPlan: Equatable, Sendable {
  /// Render this sketch as the new "latest", or nil to keep the current one.
  var renderLatest: WidgetSourceSketch?
  /// True when there is no saved sketch any more (the latest is removed).
  var clearLatest: Bool
  /// Samples of days not rendered yet.
  var renderSamples: [WidgetSourceSketch]
  /// Samples already rendered that are still wanted (today and later).
  var keepSamples: [WidgetSnapshot.DaySample]

  var isEmpty: Bool { renderLatest == nil && !clearLatest && renderSamples.isEmpty }

  static func make(current: WidgetSnapshot?, latest: WidgetSourceSketch?, samples: [WidgetSourceSketch],
                   today: Int) -> WidgetPlan {
    var renderLatest: WidgetSourceSketch?
    var clearLatest = false
    if let latest {
      let shown = current?.latest
      // The manifest keeps whole seconds (ISO 8601), so compare at that resolution.
      if shown?.id != latest.id || shown.map({ Int($0.date.timeIntervalSince1970) }) != Int(latest.date.timeIntervalSince1970) {
        renderLatest = latest
      }
    } else if current?.latest != nil {
      clearLatest = true
    }
    let have = current?.samples ?? []
    var keep: [WidgetSnapshot.DaySample] = []
    var render: [WidgetSourceSketch] = []
    for sample in samples {
      guard let day = sample.day, day >= today else { continue }
      if let done = have.first(where: { $0.day == day && $0.painting.id == sample.id }) {
        keep.append(done)
      } else {
        render.append(sample)
      }
    }
    return WidgetPlan(renderLatest: renderLatest, clearLatest: clearLatest, renderSamples: render, keepSamples: keep)
  }
}

@MainActor
final class WidgetPublisher {
  /// Least time between two updates caused by saves (a background or launch update does not wait).
  static let minInterval: Double = 30
  /// Samples of the day are rendered for today and this many days after, so the widget changes at midnight while the
  /// app is closed.
  static let daysAhead = 2

  private let store: SketchStore
  private let credits: [SampleCredit]
  private let sampleRoot: URL?
  private let writer: WidgetStillWriter
  private var lastRun: Date?
  private var scheduled: Task<Void, Never>?
  private var running: Task<Void, Never>?
  private var observers: [NSObjectProtocol] = []

  /// Nil when the App Group is not available (not in the entitlements, or not registered for this team).
  init?(store: SketchStore, catalog: BrushCatalog, bundle: Bundle = .main) {
    guard let folder = WidgetShared.folder(in: bundle) else { return nil }
    self.store = store
    credits = SampleCredit.bundled(in: bundle)
    sampleRoot = bundle.resourceURL?.appendingPathComponent("Samples", isDirectory: true)
    writer = WidgetStillWriter(folder: folder, catalog: catalog)
  }

  /// Starts listening: a save (through `autosave.status`) and the app going to the background. Updates once now.
  func start(watching autosave: AutosaveController) {
    observeSaves(autosave)
    observers.append(NotificationCenter.default.addObserver(
      forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { [weak self] _ in
        Task { @MainActor in self?.update(urgent: true) }
      })
    observers.append(NotificationCenter.default.addObserver(
      forName: UIApplication.significantTimeChangeNotification, object: nil, queue: .main) { [weak self] _ in
        Task { @MainActor in self?.update(urgent: false) }
      })
    update(urgent: true)
  }

  private func observeSaves(_ autosave: AutosaveController) {
    withObservationTracking {
      _ = autosave.status
    } onChange: { [weak self, weak autosave] in
      Task { @MainActor in
        guard let self, let autosave else { return }
        if case .saved = autosave.status { self.update(urgent: false) }
        self.observeSaves(autosave)
      }
    }
  }

  /// Brings the widget up to date: now when `urgent`, else at most once per `minInterval`.
  func update(urgent: Bool) {
    if urgent {
      scheduled?.cancel()
      scheduled = nil
      run(background: true)
      return
    }
    guard scheduled == nil else { return }
    let wait = max(0, (lastRun.map { Self.minInterval - Date().timeIntervalSince($0) }) ?? 0)
    scheduled = Task { [weak self] in
      try? await Task.sleep(for: .seconds(wait))
      guard !Task.isCancelled, let self else { return }
      self.scheduled = nil
      self.run(background: false)
    }
  }

  private func run(background: Bool) {
    lastRun = Date()
    let latest = store.list().first.map {
      WidgetSourceSketch(kind: .mine, id: $0.url.lastPathComponent, name: $0.name, artist: nil, date: $0.modified, url: $0.url)
    }
    let samples = samplesAhead(from: Date())
    let today = SampleOfTheDay.dayNumber(of: Date())
    let writer = writer
    let prior = running
    // Leaving the app: ask for time to finish the render and the write.
    let token = BackgroundTime()
    if background { token.begin() }
    running = Task {
      _ = await prior?.value
      let changed = await writer.update(latest: latest, samples: samples, today: today)
      if changed { WidgetCenter.shared.reloadTimelines(ofKind: WidgetShared.paintingKind) }
      token.end()
    }
  }

  /// The sample of the day for today and the next `daysAhead` days.
  func samplesAhead(from date: Date, calendar: Calendar = .current) -> [WidgetSourceSketch] {
    guard let sampleRoot else { return [] }
    let today = SampleOfTheDay.dayNumber(of: date, calendar: calendar)
    return (today ... today + Self.daysAhead).compactMap { day in
      guard let i = SampleOfTheDay.index(day: day, count: credits.count) else { return nil }
      let credit = credits[i]
      return WidgetSourceSketch(kind: .sample, id: credit.file, name: credit.name, artist: credit.artist,
                                date: SampleOfTheDay.startOfDay(number: day, calendar: calendar),
                                url: sampleRoot.appendingPathComponent(credit.file), day: day)
    }
  }
}

/// A `beginBackgroundTask` window, ended once.
@MainActor
private final class BackgroundTime {
  private var id = UIBackgroundTaskIdentifier.invalid

  func begin() {
    id = UIApplication.shared.beginBackgroundTask(withName: "Create Brush widget") { [weak self] in self?.end() }
  }

  func end() {
    guard id != .invalid else { return }
    UIApplication.shared.endBackgroundTask(id)
    id = .invalid
  }
}

/// Renders and writes the widget folder, one run at a time, off the main thread.
nonisolated final class WidgetStillWriter: @unchecked Sendable {
  /// Picture sizes in pixels: a 4:3 landscape and a 3:4 portrait (the portrait wall widget).
  static let landscape = (width: 1024, height: 768)
  static let portrait = (width: 768, height: 1024)
  /// A little closer than the Sketchbook's diorama: the painting fills more of the frame.
  static let camera = DioramaCamera(zoom: 0.8)

  let folder: URL
  private let catalog: BrushCatalog
  private let textureRoot: URL?
  private let queue = DispatchQueue(label: "plume.widget.stills", qos: .utility)

  init(folder: URL, catalog: BrushCatalog,
       textureRoot: URL? = Bundle.main.resourceURL?.appendingPathComponent("Brushes", isDirectory: true)) {
    self.folder = folder
    self.catalog = catalog
    self.textureRoot = textureRoot
  }

  var manifestURL: URL { folder.appendingPathComponent(WidgetShared.manifestName) }

  /// Renders what changed and rewrites the manifest. True when the widget has something new to show.
  func update(latest: WidgetSourceSketch?, samples: [WidgetSourceSketch], today: Int) async -> Bool {
    await withCheckedContinuation { continuation in
      queue.async { continuation.resume(returning: self.updateNow(latest: latest, samples: samples, today: today)) }
    }
  }

  private func updateNow(latest: WidgetSourceSketch?, samples: [WidgetSourceSketch], today: Int) -> Bool {
    try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let current = (try? Data(contentsOf: manifestURL)).flatMap(WidgetSnapshot.decode)
    let plan = WidgetPlan.make(current: current, latest: latest, samples: samples, today: today)
    guard !plan.isEmpty || current == nil else { return false }

    var next = current ?? WidgetSnapshot()
    next.version = WidgetSnapshot.currentVersion
    var renderer: DioramaRenderer?
    var presets: [EnvironmentPreset]?
    func render(_ sketch: WidgetSourceSketch, stem: String) -> WidgetPainting? {
      autoreleasepool {
        do {
          let size = (try? sketch.url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0
          guard size <= DioramaStills.maxRenderedBytes else { return nil }
          let document = try TiltDocument(contentsOf: sketch.url)
          let loaded = try SketchLoader.load(document: document, catalog: catalog)
          if renderer == nil { renderer = try DioramaRenderer(textureRoot: textureRoot, catalog: catalog) }
          if presets == nil { presets = (try? EnvironmentCatalog.bundled()) ?? [] }
          guard let renderer else { return nil }
          let preset = EnvironmentCatalog.selectablePreset(guid: document.metadata.environmentPreset, in: presets ?? [])
          renderer.show(loaded, environment: preset)
          defer { renderer.clear() }
          guard let wide = renderer.pngData(width: Self.landscape.width, height: Self.landscape.height, camera: Self.camera),
                let tall = renderer.pngData(width: Self.portrait.width, height: Self.portrait.height, camera: Self.camera)
          else { return nil }
          let wideName = "\(stem)-L.png", tallName = "\(stem)-P.png"
          try wide.write(to: folder.appendingPathComponent(wideName), options: .atomic)
          try tall.write(to: folder.appendingPathComponent(tallName), options: .atomic)
          return WidgetPainting(kind: sketch.kind, id: sketch.id, name: sketch.name, artist: sketch.artist,
                                date: sketch.date, landscapeImage: wideName, portraitImage: tallName)
        } catch {
          return nil
        }
      }
    }

    if plan.clearLatest { next.latest = nil }
    if let sketch = plan.renderLatest,
       let painting = render(sketch, stem: "mine-\(Int(sketch.date.timeIntervalSince1970))") {
      next.latest = painting
    }
    var days = plan.keepSamples
    for sample in plan.renderSamples {
      guard let day = sample.day, let painting = render(sample, stem: "sample-\(day)") else { continue }
      days.append(WidgetSnapshot.DaySample(day: day, painting: painting))
    }
    next.samples = days.sorted { $0.day < $1.day }
    if next == current { return false }
    guard let data = try? next.encoded(), (try? data.write(to: manifestURL, options: .atomic)) != nil else { return false }
    prune(keeping: next)
    return true
  }

  /// Removes the pictures the manifest no longer names.
  private func prune(keeping snapshot: WidgetSnapshot) {
    let paintings = [snapshot.latest].compactMap { $0 } + snapshot.samples.map(\.painting)
    let wanted = Set(paintings.flatMap { [$0.landscapeImage, $0.portraitImage] } + [WidgetShared.manifestName])
    let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
    for name in names where !wanted.contains(name) && name.hasSuffix(".png") {
      try? FileManager.default.removeItem(at: folder.appendingPathComponent(name))
    }
  }
}
