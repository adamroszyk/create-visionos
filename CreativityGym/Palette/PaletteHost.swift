// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// The app's end of the hand palette (input-ui-tools-spec 4.8): the render thread owns the palette and its hands logic
// (`HandPalette`); this object is what the main actor and the render thread share. State goes in through the model
// box, the panel texture comes back through the surface box, and what the user did on the palette comes out as an
// ordered stream of `PaletteAction`s that `AppModel.apply` turns into the same changes the Studio window makes.

import Foundation
import PlumeRender
import PlumeUI

nonisolated final class PaletteHost: @unchecked Sendable {
  /// App state for the palette (main actor writes, render thread reads).
  let model = PaletteModelBox()
  /// The SwiftUI-rendered panel (main actor writes, render thread reads).
  let surface = PaletteSurfaceBox()
  /// Text labels floating beside the panel (page titles, brush names), drawn on request.
  let labels = PaletteLabelBox()
  /// Main actor: draws a label and puts it in `labels`. Set by the app model.
  var rasterizeLabel: (@MainActor @Sendable (String) -> Void)?
  /// What the user did on the palette, in order. Consume it on the main actor.
  let actions: AsyncStream<[PaletteAction]>

  private let continuation: AsyncStream<[PaletteAction]>.Continuation
  private let lock = NSLock()
  private var pendingSpec: PaletteSurfaceSpec?
  private var draining = false
  /// Main actor: draws the panel for a spec and delivers the texture. Set by the app model.
  var rasterize: (@MainActor @Sendable (PaletteSurfaceSpec) -> Void)?

  init() {
    (actions, continuation) = AsyncStream.makeStream(of: [PaletteAction].self)
  }

  /// Render thread.
  func send(_ batch: [PaletteAction]) { continuation.yield(batch) }

  /// Render thread: a label is needed (asked once per text).
  func labelNeeded(_ text: String) {
    Task { @MainActor in self.rasterizeLabel?(text) }
  }

  /// Render thread: the panel's content changed. Requests that pile up while the main actor is busy collapse into
  /// the newest one.
  func surfaceNeeded(_ spec: PaletteSurfaceSpec) {
    lock.lock()
    pendingSpec = spec
    let start = !draining
    draining = true
    lock.unlock()
    if start { Task { @MainActor in self.drainSurfaceRequests() } }
  }

  @MainActor private func drainSurfaceRequests() {
    while true {
      lock.lock()
      let spec = pendingSpec
      pendingSpec = nil
      if spec == nil { draining = false }
      lock.unlock()
      guard let spec else { return }
      rasterize?(spec)
    }
  }
}
