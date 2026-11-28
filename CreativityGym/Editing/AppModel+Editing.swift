// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// Selection and layers on the app model (room-and-sharing plan B1, B2): wiring the document's editing hooks to the
// renderer and the selection, the palette's selection and layer actions, and what the palette's layer row shows.

import Foundation
import PlumeRender
import PlumeUI
import SketchModel

extension AppModel {
  /// Connects the document's editing hooks and the selection to the renderer. Call once, after `session` exists.
  func wireEditing() {
    let session = self.session
    document.editing.appendGeometry = { [weak session] parts in
      guard !parts.isEmpty else { return }
      session?.engine?.inbox.post(.appendStrokes(parts))
    }
    selection.post = { [weak session] spec in session?.engine?.inbox.post(.setSelection(spec)) }
    document.editing.keysRemapped = { [weak self] ids in self?.selection.keysRemapped(ids) }
    document.editing.changed = { [weak self] in self?.selection.documentChanged() }
    document.editing.replaced = { [weak self] in self?.selection.clear() }
  }

  /// The palette's selection and layer actions (AppModel+Palette.swift `apply`). Returns false for other actions.
  func applyEditing(_ action: PaletteAction) -> Bool {
    switch action {
    case .selectAll:
      selection.selectAll()
      if tool != .select { setTool(.select) }
    case .deleteSelection:
      selection.deleteSelection()
    case .duplicateSelection:
      selection.duplicateSelection()
    case .stepLayer(let direction):
      let s = document.sketch
      document.setActiveLayer(min(max(s.activeLayer + direction.step, 0), s.layers.count - 1))
    case .toggleLayerVisible:
      let i = document.sketch.activeLayer
      if document.sketch.layers.indices.contains(i) { document.setLayerVisible(i, !document.sketch.layers[i].visible) }
    default:
      return false
    }
    return true
  }

  /// The active layer as the palette's Scene tab shows it.
  var paletteLayerState: PaletteLayerState {
    let s = document.sketch
    let i = min(max(s.activeLayer, 0), max(s.layers.count - 1, 0))
    guard s.layers.indices.contains(i) else { return PaletteLayerState() }
    let l = s.layers[i]
    return PaletteLayerState(name: l.name, index: i, count: s.layers.count, visible: l.visible, locked: l.locked)
  }
}
