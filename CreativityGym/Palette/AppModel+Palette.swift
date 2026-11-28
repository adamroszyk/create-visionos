// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// The hand palette's side of the app model: publishes the state the palette shows (brushes, colour, size, undo
// availability), applies what the user does on it, and rasterizes its panel with SwiftUI. Everything the palette can
// do is something the Studio window can do too (input-ui-tools-spec 4.8): both end in the same `AppModel` methods.

import BrushKit
import CoreGraphics
import PlumeRender
import PlumeUI
import SwiftUI
import UIKit

/// UserDefaults keys of the palette and the pinch trigger (also settable as launch arguments).
enum PaletteDefaults {
  /// `-PlumePaintTrigger system|hand`
  static let paintTriggerKey = "PlumePaintTrigger"
  /// `-PlumePalette NO` turns the hand palette off.
  static let paletteKey = "PlumePalette"
}

extension AppModel {
  /// Palette controls whose actions the app cannot do yet. They stay on the palette, dimmed and inert.
  static let unavailablePaletteActions: Set<PaletteAction> = [
    .setPaletteAttachment(.pinned), .setImmersion(.blended),
  ]

  /// Connects the palette to the model. Call once, after `session` exists.
  func wirePalette() {
    let defaults = UserDefaults.standard
    switch defaults.string(forKey: PaletteDefaults.paintTriggerKey)?.lowercased() {
    case "hand", "handtracking": paintTrigger = .handTracking
    case "system", "systemconfirmed": paintTrigger = .systemConfirmed
    default: break
    }
    if defaults.object(forKey: PaletteDefaults.paletteKey) != nil { paletteEnabled = defaults.bool(forKey: PaletteDefaults.paletteKey) }

    session.paletteHost = paletteHost
    paletteHost.rasterize = { [weak self] spec in self?.rasterizePalette(spec) }
    paletteHost.rasterizeLabel = { [weak self] text in self?.rasterizeLabel(text) }
    document.onChange = { [weak self] in self?.publishPalette() }
    publishPalette()
    let stream = paletteHost.actions
    Task { [weak self] in
      for await batch in stream {
        guard let self else { return }
        for action in batch { self.apply(action) }
      }
    }
  }

  /// Sends the palette what it shows. Cheap and idempotent: the render thread ignores an unchanged state.
  func publishPalette() {
    var m = PaletteModelState()
    let sections = paletteBrushSections
    m.brushes = sections.brushes
    m.brushSections = sections.sections
    m.selectedBrush = selectedBrush
    m.color = color
    m.size01 = Float(size01)
    m.canUndo = document.canUndo
    m.canRedo = document.canRedo
    m.paintingEnabled = paintingEnabled
    m.swatches = recentColors
    m.tool = tool
    m.straightEdge = straightEdge
    m.mirror = mirror
    m.immersive = immersion == .full
    m.environments = environments.presets.map { PaletteBrush(guid: $0.guid, name: $0.displayName) }
    m.selectedEnvironment = environments.selected
    m.alwaysShown = paletteAlwaysShown
    m.leftHanded = dominant == .left
    m.unavailable = Self.unavailablePaletteActions
    m.enabled = paletteEnabled
    m.reduceMotion = UIAccessibility.isReduceMotionEnabled
    m.layer = paletteLayerState
    paletteHost.model.set(m)
  }

  /// What the user did on the palette.
  func apply(_ action: PaletteAction) {
    switch action {
    case .selectBrush(let guid):
      selectBrush(guid)
    case .setColor(let rgba):
      let c = PaletteColor.rgb(fromRGBA8: rgba)
      setColor(SIMD4(c.x, c.y, c.z, 1))
    case .pickSwatch(let i):
      if recentColors.indices.contains(i) { setColor(recentColors[i]) }
    case .setTool(.straightEdge):
      setStraightEdge(!straightEdge)
    case .setTool(let t):
      setTool(t)
    case .toggleMirror:
      setMirror(!mirror)
    case .setMirrorMode(let mode):
      setMirror(mode != .off)
    case .recenter:
      session.placeSceneInFrontOfUser()
    case .pickEnvironment(let guid):
      environments.choose(guid)
    case .setImmersion(let mode):
      setImmersion(mode == .passthrough ? .mixed : .full)
    case .setSize01(let v):
      size01 = Double(min(max(v, 0), 1))
    case .stepSize(let n):
      size01 = min(max(size01 + Double(n) * 0.05, 0), 1)
    case .undo:
      document.undo()
    case .redo:
      document.redo()
    case .save:
      autosave?.flush()   // the sketch also saves by itself; this writes it now
    case .openSketchbook:
      showSketchbook()
    case .zoomIn:
      session.zoom(.zoom(factor: 2, pivot: .content))
    case .zoomOut:
      session.zoom(.zoom(factor: 0.5, pivot: .content))
    case .resetZoom:
      session.zoom(.resetView)
    default:
      // Selection and layers (Editing/AppModel+Editing.swift); everything else is listed in `unavailablePaletteActions`,
      // or is the palette's own business.
      _ = applyEditing(action)
    }
  }

  /// Draws a label that floats beside the panel (a page title, or a brush or scene name) for the render thread.
  func rasterizeLabel(_ text: String) {
    guard let gpu = session.renderDevice else { return }
    let title = PaletteTab.allCases.contains { $0.title == text }
    // Keyed by the English text the render thread asked for; drawn in the reader's language.
    if let label = PaletteSurfaceRasterizer.label(DisplayNames.localized(text), title: title, device: gpu.device, queue: gpu.queue) {
      paletteHost.labels.set(text, texture: label.texture, size: label.size)
    }
  }

  /// Draws the panel for `spec` with SwiftUI and hands the texture to the render thread.
  func rasterizePalette(_ spec: PaletteSurfaceSpec) {
    guard let gpu = session.renderDevice else { return }
    let catalog = catalog
    let texture = PaletteSurfaceRasterizer.texture(for: spec, icon: { guid in
      catalog.descriptor(for: guid).flatMap { BrushIcons.image(for: $0)?.cgImage }
    }, device: gpu.device, queue: gpu.queue)
    if let texture { paletteHost.surface.set(texture, revision: spec.revision) }
  }
}

extension AppModel {
  /// A pinch event the Studio window received: the system routed that pinch to the window, so it is not a stroke.
  func noteWindowPinches(_ events: SpatialEventCollection) {
    session.noteWindowPinches(events, tracker: windowPinches)
  }
}
