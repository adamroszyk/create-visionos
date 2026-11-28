// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// Palette layout (input-ui-tools-spec 4.1, 4.2, 4.9): flat controls in panel-local meters
// (origin at the panel center, +X right and +Y up as the user sees it, +Z toward the
// viewer). No text layout: labels are atlas images sized in mm by the renderer.

import Foundation
import simd
import PlumeMath
import SketchModel

/// Axis-aligned rectangle in panel-local meters, center-based.
public struct UIRect: Sendable, Equatable {
  public var center: Vec2
  public var size: Vec2
  public init(center: Vec2, size: Vec2) { self.center = center; self.size = size }

  public func contains(_ p: Vec2, margin: Float = 0) -> Bool {
    abs(p.x - center.x) <= size.x / 2 + margin && abs(p.y - center.y) <= size.y / 2 + margin
  }

  /// Distance outside the rect (0 when inside).
  public func distanceOutside(_ p: Vec2) -> Float {
    let dx = max(abs(p.x - center.x) - size.x / 2, 0)
    let dy = max(abs(p.y - center.y) - size.y / 2, 0)
    return (dx * dx + dy * dy).squareRoot()
  }
}

public enum PaletteTab: Int, Sendable, CaseIterable {
  case brushes, color, tools, scene

  /// The tab's name: its button and the panel's floating title.
  public var title: String {
    switch self {
    case .brushes: "Brushes"
    case .color: "Color"
    case .tools: "Tools"
    case .scene: "Scene"
    }
  }
}

public enum UIControlKind: Sendable, Equatable {
  case button
  case toggle
  case slider(horizontal: Bool)
  case colorField
  case tab(PaletteTab)
  /// The panel body: claims pinches in gaps, has no action and no hover effect.
  case background
}

public struct UIControl: Sendable, Equatable, Identifiable {
  /// Stable index within the panel layout (part of the tracking-area ID).
  public var id: Int
  public var kind: UIControlKind
  public var rect: UIRect
  public var action: PaletteAction?
  /// Atlas key for icon/label (e.g. "ui.undo", "brush.<guid>").
  public var icon: String
  public var accessibilityLabel: String
  /// Hold-to-repeat (undo/redo).
  public var repeats: Bool = false
  /// False for a control that is shown but inert (a page chevron at the end of the list):
  /// hit-testing treats it as the panel body, so a pinch on it is claimed and does nothing.
  public var isEnabled: Bool = true

  public var isToggle: Bool { if case .toggle = kind { return true }; return false }
}

/// Inputs that change the layout (layout reruns only when these change).
public struct PaletteLayoutInput: Sendable, Equatable {
  public var tab: PaletteTab = .brushes
  public var brushPage: Int = 0
  /// User-visible brushes in picker order (GUID + icon key + name).
  public var brushes: [(guid: UUID, name: String)] = []
  /// Named runs of `brushes`, each starting on a new page (Recent, Paint, Light, ...). Empty: one untitled list.
  public var brushSections: [PaletteBrushSection] = []
  public var swatches: Int = 6
  public var leftHanded = false
  public var largeTargets = false
  public var showP1Tools = false
  /// Environments for the Scene tab, in picker order.
  public var environments: [(guid: UUID, name: String)] = []
  /// Zero-based page of the Scene tab's environment grid.
  public var scenePage: Int = 0
  /// The space is fully immersive (the Immersive toggle then goes back to passthrough).
  public var immersive = false
  /// Actions the app cannot do yet (eraser, mirror, ...): their controls stay on the palette, shown inert, and
  /// a pinch on one is claimed and does nothing, like the end chevrons.
  public var unavailable: Set<PaletteAction> = []
  /// The active layer, for the Scene tab's layer row (PaletteLayers.swift).
  public var layer = PaletteLayerState()

  public init() {}

  public static func == (a: Self, b: Self) -> Bool {
    a.tab == b.tab && a.brushPage == b.brushPage && a.swatches == b.swatches
      && a.leftHanded == b.leftHanded && a.largeTargets == b.largeTargets && a.showP1Tools == b.showP1Tools
      && a.brushes.map(\.guid) == b.brushes.map(\.guid) && a.brushSections == b.brushSections
      && a.unavailable == b.unavailable
      && a.environments.map(\.guid) == b.environments.map(\.guid) && a.scenePage == b.scenePage
      && a.immersive == b.immersive && a.layer == b.layer
  }
}

extension PaletteLayoutInput {
  /// One page of the brush grid: its section (an index into `brushSections`, or 0 without sections) and the run of
  /// `brushes` it shows.
  public struct BrushPage: Sendable, Equatable {
    public var section: Int
    public var start: Int
    public var count: Int
  }

  /// The brush grid's pages: each section fills whole pages of its own, so a page never mixes two sections.
  public var brushPages: [BrushPage] {
    let perPage = PaletteLayout.gridBrushesPerPage(largeTargets: largeTargets)
    let runs = brushSections.isEmpty ? [PaletteBrushSection(title: "", count: brushes.count)] : brushSections
    var pages: [BrushPage] = []
    var start = 0
    for (i, run) in runs.enumerated() {
      let count = max(0, min(run.count, brushes.count - start))
      if count == 0 && !brushSections.isEmpty { continue }   // an empty section gets no page
      var offset = 0
      repeat {
        pages.append(BrushPage(section: i, start: start + offset, count: min(perPage, count - offset)))
        offset += perPage
      } while offset < count
      start += count
    }
    return pages
  }

  /// Pages the brush grid has for the current brush list and target size.
  public var brushPageCount: Int { max(1, brushPages.count) }

  /// The title of the section `page` belongs to (nil without sections), and the page's place within the section.
  public func brushPageInfo(_ page: Int) -> (title: String?, index: Int, count: Int) {
    let pages = brushPages
    guard !brushSections.isEmpty, pages.indices.contains(page) else { return (nil, page, pages.count) }
    let section = pages[page].section
    let same = pages.indices.filter { pages[$0].section == section }
    return (brushSections[section].title, page - (same.first ?? page), same.count)
  }

  /// `brushPage` limited to the pages that exist (the list or the target size may have changed).
  public var clampedBrushPage: Int { min(max(brushPage, 0), brushPageCount - 1) }

  /// Pages the Scene tab's environment grid has.
  public var scenePageCount: Int {
    PaletteLayout.gridPageCount(brushCount: environments.count, largeTargets: largeTargets)
  }

  public var clampedScenePage: Int { min(max(scenePage, 0), scenePageCount - 1) }

  /// Applies an action that only changes what the palette shows. Returns true if `action` was one
  /// (today: `.page`, which turns the grid of the tab shown), false if it is for the sketch, tool or app to handle.
  @discardableResult
  public mutating func apply(_ action: PaletteAction) -> Bool {
    guard case .page(let direction) = action else { return false }
    if tab == .scene {
      scenePage = min(max(clampedScenePage + direction.step, 0), scenePageCount - 1)
    } else {
      brushPage = min(max(clampedBrushPage + direction.step, 0), brushPageCount - 1)
    }
    return true
  }

  /// Shows the page that holds `guid` (for example after a brush was chosen elsewhere).
  public mutating func showBrush(_ guid: UUID) {
    guard let i = brushes.firstIndex(where: { $0.guid == guid }),
          let page = brushPages.firstIndex(where: { i >= $0.start && i < $0.start + $0.count }) else { return }
    brushPage = page
  }
}

public struct PaletteLayout: Sendable, Equatable {
  public var size: Vec2
  public var controls: [UIControl]
  public var brushPageCount: Int
  public var brushesPerPage: Int

  public func control(_ id: Int) -> UIControl? { controls.first { $0.id == id } }

  /// The action a completed click triggers (nil for other events, sliders, tabs and inert controls).
  public func action(for event: PaletteEvent) -> PaletteAction? {
    guard case .click(let id) = event, let c = control(id), c.isEnabled else { return nil }
    return c.action
  }

  /// Brush grid shape: 4 x 2 (3 x 2 in large-target mode). The spec's 4 x 3 + chevrons does not
  /// fit 176 mm with >= 28 mm targets (roadmap deviation UIX-D1).
  public static func brushGridColumns(largeTargets: Bool) -> Int { largeTargets ? 3 : 4 }
  public static let brushGridRows = 2

  public static func gridBrushesPerPage(largeTargets: Bool) -> Int { brushGridColumns(largeTargets: largeTargets) * brushGridRows }

  /// `((count - 1) / perPage) + 1` like `BrushGrid.CountPages` (BrushGrid.cs:197), at least 1.
  public static func gridPageCount(brushCount: Int, largeTargets: Bool) -> Int {
    max(1, (brushCount + gridBrushesPerPage(largeTargets: largeTargets) - 1) / gridBrushesPerPage(largeTargets: largeTargets))
  }

  /// Front-most control under a panel-local point (background last).
  public func hitTest(_ p: Vec2, margin: Float) -> UIControl? {
    var best: UIControl?
    var bestDist = Float.greatestFiniteMagnitude
    for c in controls where c.kind != .background && c.isEnabled && c.rect.contains(p, margin: margin) {
      let d = simd_distance(p, c.rect.center)
      if d < bestDist { best = c; bestDist = d }
    }
    return best ?? controls.first { $0.kind == .background && $0.rect.contains(p) }
  }

  /// Builds the palette for the given tab. Default 140 x 204 mm: at least 176 mm, grown to fit the Tools page's four
  /// rows (scaled 1.35x in large-target mode, five rows there).
  public static func build(_ input: PaletteLayoutInput, tuning: PaletteTuning) -> PaletteLayout {
    let scale: Float = input.largeTargets ? 1.35 : 1
    let t = tuning.targetSize, g = tuning.gap
    let margin: Float = 0.008 * scale
    let w: Float = 0.140 * scale
    // Height fits: tab bar, the content rows (Tools: 4 rows; Scene: 2 grid rows, chevrons, layer row), bottom bar.
    let contentRowCount = Self.contentRows(largeTargets: input.largeTargets)
    let required: Float = 2 * margin + t + g + (contentRowCount * t + (contentRowCount - 1) * g) + g + t
    let h: Float = max(0.176 * scale, required)
    let mirrorX: Float = input.leftHanded ? -1 : 1
    var controls: [UIControl] = []
    var nextID = 0
    func add(_ kind: UIControlKind, _ cx: Float, _ cy: Float, _ sw: Float, _ sh: Float,
             _ action: PaletteAction?, _ icon: String, _ label: String, repeats: Bool = false, enabled: Bool = true) {
      controls.append(UIControl(id: nextID, kind: kind, rect: UIRect(center: Vec2(cx, cy), size: Vec2(sw, sh)),
                                action: action, icon: icon, accessibilityLabel: label, repeats: repeats,
                                isEnabled: enabled))
      nextID += 1
    }
    let contentTopForGrid = h / 2 - margin - t - g
    let innerWForGrid = w - 2 * margin
    let barTopForGrid = -h / 2 + margin + t + g
    /// A paged grid of square cells (brushes, environments): 4 x 2 (3 x 2 with large targets) and a chevron row.
    /// `floor`: where the space for the chevrons ends (default: the bottom bar; the Scene tab's layer row sits above it).
    func grid(items: ArraySlice<(UUID, String, String, PaletteAction)>, page: Int, pages: Int, what: String,
              floor: Float? = nil) {
      let chevronFloor = floor ?? barTopForGrid
      let cols = Self.brushGridColumns(largeTargets: input.largeTargets)
      let rows = Self.brushGridRows
      let cell = min(t, (innerWForGrid - Float(cols - 1) * g) / Float(cols))
      let gridW = Float(cols) * cell + Float(cols - 1) * g
      let x0 = -gridW / 2 + cell / 2
      let y0 = contentTopForGrid - cell / 2
      for r in 0 ..< rows {
        for c in 0 ..< cols {
          let i = items.startIndex + r * cols + c
          guard i < items.endIndex else { continue }
          let item = items[i]
          let col = input.leftHanded ? (cols - 1 - c) : c
          add(.button, x0 + Float(col) * (cell + g), y0 - Float(r) * (cell + g), cell, cell, item.3, item.1, item.2)
        }
      }
      if pages > 1 {
        let gridBottom = y0 - Float(rows - 1) * (cell + g) - cell / 2
        let chevY = min(gridBottom - g - t / 2, chevronFloor + t / 2 + max(0, (gridBottom - g - t) - chevronFloor) / 2)
        // Inert at the ends of the list (Tilt Brush hides the button, BrushGrid.cs:210-213).
        add(.button, -innerWForGrid / 2 + t / 2, chevY, t, t, .page(.previous), "ui.page.prev", "Previous \(what)",
            enabled: page > 0)
        add(.button, innerWForGrid / 2 - t / 2, chevY, t, t, .page(.next), "ui.page.next", "Next \(what)",
            enabled: page < pages - 1)
      }
    }

    // Background first (id 0).
    add(.background, 0, 0, w, h, nil, "ui.panel", "Palette")

    // Tab bar (reading order kept even when left-handed).
    let tabY = h / 2 - margin - t / 2
    let tabCount = Float(PaletteTab.allCases.count)
    let tabW = (w - 2 * margin - (tabCount - 1) * g) / tabCount
    for (i, tab) in PaletteTab.allCases.enumerated() {
      let x = -w / 2 + margin + tabW / 2 + Float(i) * (tabW + g)
      add(.tab(tab), x, tabY, tabW, t, nil, "ui.tab.\(tab)", tab.title)
    }

    // Bottom bar (all tabs): Undo | size slider | Redo, mirrored for left-handed users.
    let barY = -h / 2 + margin + t / 2
    let undoX = (-w / 2 + margin + t / 2) * mirrorX
    let redoX = (w / 2 - margin - t / 2) * mirrorX
    add(.button, undoX, barY, t, t, .undo, "ui.undo", "Undo", repeats: true)
    add(.button, redoX, barY, t, t, .redo, "ui.redo", "Redo", repeats: true)
    add(.slider(horizontal: true), 0, barY, w - 2 * margin - 2 * (t + g), t, nil, "ui.size", "Brush size")

    let contentTop = tabY - t / 2 - g
    let contentBottom = barY + t / 2 + g
    let innerW = w - 2 * margin
    var pages = 1
    var perPage = 0
    switch input.tab {
    case .brushes:
      perPage = Self.gridBrushesPerPage(largeTargets: input.largeTargets)
      let brushPages = input.brushPages
      pages = max(1, brushPages.count)
      let page = min(max(input.brushPage, 0), pages - 1)
      let items = input.brushes.map { ($0.guid, "brush.\($0.guid.uuidString.lowercased())", $0.name, PaletteAction.selectBrush($0.guid)) }
      let run = brushPages.indices.contains(page) ? brushPages[page] : PaletteLayoutInput.BrushPage(section: 0, start: 0, count: 0)
      grid(items: items[run.start ..< run.start + run.count], page: page, pages: pages, what: "brushes")
    case .color:
      // SV field + hue strip + a column of swatches, then a row of swatches underneath.
      let rowH = t
      // As tall as three content rows allow (the panel grew a fourth row for the Tools page; the field keeps its size so
      // the hue strip and the swatch column still fit beside it).
      let fieldSize = max(min(contentTop - contentBottom - rowH - g, 2 * t + g), t * 2)
      let hueW = max(t * 0.8, 0.020)
      let fieldX = -innerW / 2 + fieldSize / 2
      let fy = contentTop - fieldSize / 2
      add(.colorField, fieldX * mirrorX, fy, fieldSize, fieldSize, nil, "ui.colorfield", "Saturation and brightness")
      let hueX = fieldX + fieldSize / 2 + g + hueW / 2
      add(.slider(horizontal: false), hueX * mirrorX, fy, hueW, fieldSize, nil, "ui.hue", "Hue")
      var swatch = 0
      let colX = hueX + hueW / 2 + g + t / 2
      if colX + t / 2 <= innerW / 2 + 1e-5 {
        var y = contentTop - t / 2
        while y - t / 2 >= fy - fieldSize / 2 - 1e-5, swatch < input.swatches {
          add(.button, colX * mirrorX, y, t, t, .pickSwatch(swatch), "ui.swatch.\(swatch)", "Recent color \(swatch + 1)")
          swatch += 1
          y -= t + g
        }
      }
      let perRow = max(1, Int((innerW + g) / (t + g)))
      let rowY = contentBottom + rowH / 2
      var c = 0
      while swatch < input.swatches && c < perRow {
        let x = -innerW / 2 + t / 2 + Float(c) * (t + g)
        add(.button, x * mirrorX, rowY, t, t, .pickSwatch(swatch), "ui.swatch.\(swatch)", "Recent color \(swatch + 1)")
        swatch += 1
        c += 1
      }
    case .tools:
      // Rows of four: the tools in the painting hand, the drawing aids and the Scale tool (pinch with both hands to
      // scale the painting), then the view and file actions. Large targets fit three across: Reset drops out.
      let cols = input.largeTargets ? 3 : 4
      let cell = (innerW - Float(cols - 1) * g) / Float(cols)
      let x0 = -innerW / 2 + cell / 2
      let rows: [[(PaletteAction, String, String, Bool)]] = [
        [(.setTool(.paint), "ui.tool.paint", "Paint", false),
         (.setTool(.erase), "ui.tool.erase", "Eraser", false),
         (.setTool(.dropper), "ui.tool.dropper", "Dropper", false),
         (.setTool(.straightEdge), "ui.tool.straight", "Straight", true)],
        [(.toggleMirror, "ui.mirror", "Mirror", true),
         (.setTool(.scale), "ui.tool.scale", "Scale", false),
         (.resetZoom, "ui.zoom.reset", "Reset", false)],
        [(.recenter, "ui.recenter", "Recenter", false),
         (.setImmersion(input.immersive ? .passthrough : .environment), "ui.view.immersive", "Immersive", true),
         (.save, "ui.save", "Save", false),
         (.openSketchbook, "ui.sketchbook", "Sketches", false)],
        Self.editRow,
      ]
      let zoom: Set<PaletteAction> = [.resetZoom]
      // Normal targets keep the rows as written (a short row leaves its last cell empty); large ones flow three across.
      let shown = rows.flatMap { $0 }.filter { !zoom.contains($0.0) }
      let laidOut = input.largeTargets
        ? stride(from: 0, to: shown.count, by: cols).map { Array(shown[$0 ..< min($0 + cols, shown.count)]) } : rows
      for (r, row) in laidOut.enumerated() {
        let y = contentTop - t / 2 - Float(r) * (t + g)
        for (c, item) in row.enumerated() {
          let col = input.leftHanded ? (cols - 1 - c) : c
          add(item.3 ? .toggle : .button, x0 + Float(col) * (cell + g), y, cell, t, item.0, item.1, item.2)
        }
      }
    case .scene:
      perPage = Self.gridBrushesPerPage(largeTargets: input.largeTargets)
      pages = Self.gridPageCount(brushCount: input.environments.count, largeTargets: input.largeTargets)
      let page = min(max(input.scenePage, 0), pages - 1)
      let items = input.environments.map { ($0.guid, "env.\($0.guid.uuidString.lowercased())", $0.name, PaletteAction.pickEnvironment($0.guid)) }
      let start = min(page * perPage, items.count)
      // The layer row sits on the bottom bar; the grid's chevrons go between it and the grid.
      let layerY = contentBottom + t / 2
      grid(items: items[start ..< min(start + perPage, items.count)], page: page, pages: pages, what: "scenes",
           floor: layerY + t / 2 + g)
      let l = input.layer
      add(.button, (-innerW / 2 + t / 2) * mirrorX, layerY, t, t, .stepLayer(.previous), "ui.layer.prev",
          "Previous layer", enabled: l.index > 0)
      add(.toggle, 0, layerY, innerW - 2 * (t + g), t, .toggleLayerVisible, l.visibilityIcon, l.name)
      add(.button, (innerW / 2 - t / 2) * mirrorX, layerY, t, t, .stepLayer(.next), "ui.layer.next",
          "Next layer", enabled: l.index < l.count - 1)
    }
    if !input.unavailable.isEmpty {
      for i in controls.indices {
        if let action = controls[i].action, input.unavailable.contains(action) { controls[i].isEnabled = false }
      }
    }
    return PaletteLayout(size: Vec2(w, h), controls: controls, brushPageCount: pages, brushesPerPage: perPage)
  }

  /// The panel body as a rect (panel-local meters, centred on the origin).
  public var bounds: UIRect { UIRect(center: Vec2(0, 0), size: size) }
}
