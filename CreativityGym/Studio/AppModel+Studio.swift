// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// What the main window shows (docs/ui-restructure-plan.md): before painting, the Home / Sketchbook / Settings tabs;
// while painting, a slim session bar that can open one panel below it. Also the hand palette's brush pages
// (BrushKit.PaletteOrder): the top regular brushes, the top procedural ones, Recent, every procedural page, the regular
// families, then the experimental ones.

import BrushKit
import PlumeUI
import SwiftUI

/// The main window's tabs before you enter the painting space.
enum StudioTab: String, Hashable, CaseIterable {
  case home, sketchbook, settings
}

/// A panel the session bar opens below itself while you paint.
enum SessionPanel: String, Hashable {
  /// Brush, colour, size, tools, scene and zoom: everything the hand palette does, as a window.
  case tools
  case sketchbook
  case settings
}

extension AppDefaults {
  /// Brushes painted with most recently, newest first (GUID strings).
  static let recentBrushesKey = "PlumeRecentBrushes"
}

extension AppModel {
  /// How many brushes the palette's Recent page holds (one page of the 4 x 2 grid).
  static let recentBrushLimit = 8

  /// Recently painted brushes, newest first, that the current picker offers and can paint. Empty until you paint:
  /// the Top Brushes page is what a new palette shows first.
  var recentBrushes: [BrushDescriptor] {
    let stored = (defaults.stringArray(forKey: AppDefaults.recentBrushesKey) ?? []).compactMap(UUID.init(uuidString:))
    let list = stored.compactMap { g in brushes.first { $0.guid == g } }
    return Array(list.filter(isPaintable).prefix(Self.recentBrushLimit))
  }

  /// A stroke was painted with `guid`: it moves to the front of Recent. Only painting counts, not browsing, so the
  /// Recent page does not shuffle under your finger while you pick.
  func noteBrushUsed(_ guid: UUID) {
    var stored = defaults.stringArray(forKey: AppDefaults.recentBrushesKey) ?? []
    let key = guid.uuidString
    guard stored.first != key else { return }
    stored.removeAll { $0 == key }
    stored.insert(key, at: 0)
    defaults.set(Array(stored.prefix(Self.recentBrushLimit * 2)), forKey: AppDefaults.recentBrushesKey)
    publishPalette()
  }

  /// The palette's brush list in sections (`PaletteOrder`): Top Brushes, Top Procedural, Recent, the procedural pages,
  /// the regular families, then (with the setting on) Experimental.
  var paletteBrushSections: (brushes: [PaletteBrush], sections: [PaletteBrushSection]) {
    let paintable = brushes.filter(isPaintable)
    let standard = Set((catalog.pickerBrushes + catalog.plumeBrushes).map(\.guid))
    var out: [PaletteBrush] = []
    var sections: [PaletteBrushSection] = []
    func add(_ title: String, _ list: [BrushDescriptor]) {
      guard !list.isEmpty else { return }
      out += list.map { PaletteBrush(guid: $0.guid, name: $0.displayName) }
      sections.append(PaletteBrushSection(title: title, count: list.count))
    }
    for section in PaletteOrder.sections(paintable.filter { standard.contains($0.guid) }, recent: recentBrushes) {
      add(section.title, section.brushes)
    }
    add("Experimental", paintable.filter { !standard.contains($0.guid) })
    return (out, sections)
  }

  /// The Sketchbook, wherever you are: a panel under the session bar while you paint, the tab otherwise.
  func showSketchbook() {
    if spaceState == .open {
      sessionPanel = .sketchbook
    } else {
      studioTab = .sketchbook
    }
  }
}
