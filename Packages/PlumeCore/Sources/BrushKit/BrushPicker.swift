// Copyright 2026 100visionapps. Portions derived from Tilt Brush, Copyright 2020 Google LLC.
// Licensed under the Apache License, Version 2.0. See LICENSE and NOTICE.
//
// Brush picker state: the paged 4 x 3 grid of the brush book. Ports the paging rules of
// Assets/Scripts/GUI/BrushGrid.cs (Awake: start on page 2; CountPages; RefreshNavigationButtons;
// GotoPage; OnBrushSetToDefault) and the defaults of Main.unity / App.cs / SketchControlsScript.cs.
// No UI here, so every rule is unit-testable; SwiftUI (and later the spatial brush book) only draws it.

import Foundation

/// Tilt Brush defaults for a new sketch (`Main.unity:9329,9817`, `App.cs:836,1035`,
/// `SketchControlsScript.cs:2978-2983`).
public enum BrushDefaults {
  /// Light (`m_DefaultBrush`).
  public static let brushGuid = UUID(uuidString: "2241cd32-8ba2-48a5-9ee7-2caef7e9ed62")!
  /// `SetAllPointersBrushSize01(0.5)`.
  public static let size01: Float = 0.5
  /// `m_DefaultColor` (0.2, 0.2, 0.9019608), gamma-space RGBA.
  public static let color = SIMD4<Float>(0.2, 0.2, 0.9019608, 1)
}

/// The brush picker's paging model. `brushes` is `BrushCatalog.pickerBrushes` (manifest order), or in experimental
/// mode `BrushCatalog.experimentalPickerBrushes` (the same list followed by `Manifest_Experimental`); the model
/// knows nothing about selection, which the app owns, but can show the page that holds a given brush.
public struct BrushPicker: Sendable, Equatable {
  public static let columns = 4
  public static let rows = 3
  /// Brushes per page (12).
  public static var pageSize: Int { columns * rows }
  /// `BrushGrid.Awake`: "Start the brushes on Page 2".
  public static let defaultPageIndex = 1

  public private(set) var brushes: [BrushDescriptor]
  /// True when `brushes` is the experimental-mode list (`init(catalog:experimental:selected:)`).
  public private(set) var isExperimental: Bool
  /// True when Plume's own brushes follow the Tilt Brush list.
  public private(set) var includesPlume = false
  /// Zero-based page shown.
  public private(set) var pageIndex: Int

  /// Opens on the page that contains `selected`, or on page 2 (clamped for short lists) when it is not listed.
  public init(brushes: [BrushDescriptor], selected: UUID? = nil) {
    self.brushes = brushes
    isExperimental = false
    pageIndex = 0
    pageIndex = selected.flatMap { pageContaining($0) } ?? defaultPage
  }

  /// The standard picker (48 brushes) or, with `experimental`, the experimental-mode picker (standard order, then
  /// the experimental manifest). Opens like `init(brushes:selected:)`.
  /// `plume` appends Plume's own brushes (the Castle family) after the Tilt Brush list.
  public init(catalog: BrushCatalog, experimental: Bool = false, plume: Bool = false, selected: UUID? = nil) {
    self.init(brushes: plume ? catalog.appBrushes(experimental: experimental)
                             : catalog.pickerBrushes(experimental: experimental), selected: selected)
    isExperimental = experimental
    includesPlume = plume
  }

  /// Switches between the standard and the experimental list and keeps showing the page of `selected` when it is
  /// still listed, else opens on page 2 (clamped), like a fresh picker. Does nothing when the mode is unchanged.
  public mutating func setExperimental(_ on: Bool, catalog: BrushCatalog, selected: UUID? = nil) {
    guard on != isExperimental else { return }
    self = BrushPicker(catalog: catalog, experimental: on, plume: includesPlume, selected: selected)
  }

  /// `CountPages`: `((count - 1) / pageSize) + 1`, never less than 1.
  public var pageCount: Int { max(1, (brushes.count - 1) / Self.pageSize + 1) }

  /// `RefreshNavigationButtons`: previous is available above page 0, next below the last page. No wrap-around.
  public var canGoPrevious: Bool { pageIndex > 0 }
  public var canGoNext: Bool { pageIndex < pageCount - 1 }

  /// The brushes on the current page, in grid order (left to right, top to bottom), at most 12.
  public var currentPage: [BrushDescriptor] { page(pageIndex) }

  /// The current page as grid rows of at most `columns` brushes; a short last page gives short or missing rows
  /// (upstream hides the unused buttons).
  public var currentRows: [[BrushDescriptor]] {
    let cells = currentPage
    return stride(from: 0, to: cells.count, by: Self.columns).map { Array(cells[$0 ..< min($0 + Self.columns, cells.count)]) }
  }

  public func page(_ index: Int) -> [BrushDescriptor] {
    guard index >= 0, index < pageCount else { return [] }
    let start = index * Self.pageSize
    guard start < brushes.count else { return [] }
    return Array(brushes[start ..< min(start + Self.pageSize, brushes.count)])
  }

  /// The page a brush is listed on, nil when the picker does not list it.
  public func pageContaining(_ guid: UUID) -> Int? {
    brushes.firstIndex { $0.guid == guid }.map { $0 / Self.pageSize }
  }

  /// `GotoPage`: clamps to the valid pages.
  public mutating func goToPage(_ page: Int) {
    pageIndex = min(max(page, 0), pageCount - 1)
  }

  /// A nav button press. Returns false (and does nothing) at the ends.
  @discardableResult public mutating func nextPage() -> Bool {
    guard canGoNext else { return false }
    pageIndex += 1
    return true
  }

  @discardableResult public mutating func previousPage() -> Bool {
    guard canGoPrevious else { return false }
    pageIndex -= 1
    return true
  }

  /// Shows the page that holds `guid`; does nothing if the brush is not listed. Upstream does not follow a
  /// selection made elsewhere (the dropper refreshes the highlight, not the page); this is for opening the
  /// picker on the selected brush.
  public mutating func showPage(containing guid: UUID) {
    if let p = pageContaining(guid) { pageIndex = p }
  }

  /// `OnBrushSetToDefault`: back to page 2 (clamped).
  public mutating func resetToDefaultPage() { pageIndex = defaultPage }

  private var defaultPage: Int { min(Self.defaultPageIndex, pageCount - 1) }
}
