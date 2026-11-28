// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// The Painting widget on the app model's side: keeping its pictures current (WidgetPublisher) and opening the sketch
// a widget names when you tap it (`plume://open?...`, WidgetShared.swift).
//
// A tap on a widget can launch the app. The launch then reopens the last sketch (`restoreLastSketch`), which would
// replace the one the widget asked for if it finished later; so a link that arrives before that is held and opened
// by `restoreLastSketch` in its place.

import Foundation

extension AppModel {
  /// Starts the widget publisher. Real runs only: unit tests and scripted launches never touch the App Group.
  func wireWidget() {
    guard !AppModel.isAutomatedRun, let autosave,
          let publisher = WidgetPublisher(store: autosave.store, catalog: catalog) else { return }
    WidgetLinks.publisher = publisher
    publisher.start(watching: autosave)
  }

  /// Every URL handed to the app: a widget's `plume://` link, or a `.tilt` from Files, Share or "Open in".
  func handleOpenURL(_ url: URL) {
    // A spatial letter (.plumeletter) plays as a letter instead of opening as a plain sketch (Letters/).
    if LetterCenter.isLetter(url) {
      Task { await letters.receive(url, model: self) }
      return
    }
    guard let link = PlumeLink(url: url) else {
      Task { await openExternal(url) }
      return
    }
    if WidgetLinks.launchSettled {
      Task { await openWidgetLink(link) }
    } else {
      WidgetLinks.pending = link
      // A scripted launch never calls `restoreLastSketch`: open it anyway after a moment.
      Task {
        try? await Task.sleep(for: .seconds(3))
        if let held = WidgetLinks.takePending() { await openWidgetLink(held) }
      }
    }
  }

  /// Called by `restoreLastSketch` at launch: opens a link that arrived first instead. Nil when there was none.
  func openPendingWidgetLink() async -> Bool? {
    WidgetLinks.launchSettled = true
    guard let link = WidgetLinks.takePending() else { return nil }
    return await openWidgetLink(link)
  }

  /// Opens the saved sketch or the sample a widget shows. False when it is gone (deleted since, or not shipped).
  @discardableResult
  func openWidgetLink(_ link: PlumeLink) async -> Bool {
    studioTab = .home
    switch link.kind {
    case .mine:
      guard let store = autosave?.store else { return false }
      let url = store.url(named: link.id)
      guard FileManager.default.fileExists(atPath: url.path) else {
        loadState = .failed("\(SketchStore.displayName(of: url)) is no longer in your Sketchbook.")
        return false
      }
      return await open(url: url, name: SketchStore.displayName(of: url)) == .loaded
    case .sample:
      guard let sample = sketches.first(where: { $0.credit?.file == link.id }) else { return false }
      await select(sample).value
      return selectedSketchID == sample.id
    }
  }
}

/// App-wide state of widget links (one app model per process).
@MainActor
enum WidgetLinks {
  /// Kept alive here; nil in automated runs or without the App Group.
  static var publisher: WidgetPublisher?
  /// True once the launch has opened its first sketch.
  static var launchSettled = false
  static var pending: PlumeLink?

  static func takePending() -> PlumeLink? {
    defer { pending = nil }
    return pending
  }
}
