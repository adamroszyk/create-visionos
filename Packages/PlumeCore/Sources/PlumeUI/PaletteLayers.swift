// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// The palette's view of the sketch's layers (room-and-sharing plan B2): the Scene tab's layer row shows the active
// layer's name and whether it is shown, with previous / next buttons. The full list lives in the Studio's Layers sheet.

import Foundation

public struct PaletteLayerState: Sendable, Equatable {
  /// The active layer's name.
  public var name: String = "Main"
  /// Its index and how many layers there are.
  public var index: Int = 0
  public var count: Int = 1
  public var visible = true
  public var locked = false

  public init(name: String = "Main", index: Int = 0, count: Int = 1, visible: Bool = true, locked: Bool = false) {
    self.name = name
    self.index = index
    self.count = count
    self.visible = visible
    self.locked = locked
  }

  /// The atlas key of the row's middle button: it shows whether the active layer is shown.
  public var visibilityIcon: String { visible ? "ui.layer.visible" : "ui.layer.hidden" }
}

extension PaletteLayout {
  /// The Tools page's fourth row: the Select tool and what it does to the selection (room-and-sharing plan B1).
  static let editRow: [(PaletteAction, String, String, Bool)] = [
    (.setTool(.select), "ui.tool.select", "Select", false),
    (.duplicateSelection, "ui.duplicate", "Duplicate", false),
    (.deleteSelection, "ui.delete", "Delete", false),
    (.selectAll, "ui.selectall", "Select All", false),
  ]

  /// Rows of content between the tab bar and the bottom bar: the Tools page's four rows of four (five rows of three
  /// with large targets, where its zoom buttons drop out). The Scene tab uses the same height for its grid, the
  /// grid's chevrons and the layer row.
  static func contentRows(largeTargets: Bool) -> Float { largeTargets ? 5 : 4 }
}
