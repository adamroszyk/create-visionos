// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// The shared action vocabulary of the in-scene palette and the SwiftUI ornament
// (app-model-persistence-spec 1.8, input-ui-tools-spec 4.8). Every case must have an
// ornament control (parity test APP-08), so the palette is never the only way to act.

import Foundation
import SketchModel

public enum ToolKind: String, Sendable, Hashable, CaseIterable, Codable {
  case paint, erase
  // P1
  case select, dropper, straightEdge, repaint, stencil
  /// Pinch with both hands to scale, carry and turn the painting; one pinching hand carries it (PinchWorldGrab).
  case scale
}

public enum MirrorMode: String, Sendable, Hashable, CaseIterable, Codable {
  case off, plane
  /// P1: four pointers around the widget's Y axis.
  case fourAroundY
}

/// Which way a paged palette area (the brush grid) turns.
public enum PageDirection: String, Sendable, Hashable, CaseIterable, Codable {
  case previous, next

  public var step: Int { self == .next ? 1 : -1 }
}

public enum PaletteAttachment: String, Sendable, Hashable, CaseIterable, Codable {
  /// Rides on the non-dominant wrist (Tilt Brush wand panel successor).
  case wrist
  /// World-placed panel (fallback; input-ui-tools-spec 5.6).
  case pinned
}

public enum PaletteAction: Sendable, Hashable {
  case setTool(ToolKind)
  case selectBrush(UUID)
  case setColor(SIMD4<UInt8>)
  case pickSwatch(Int)
  case setSize01(Float)
  case stepSize(Int)
  /// Turn the brush grid one page (the chevrons). Clamped at both ends, like Tilt Brush's
  /// `BrushGrid.AdvancePage` (BrushGrid.cs:434-448). Changes only what the palette shows:
  /// apply it with `PaletteLayoutInput.apply(_:)`.
  case page(PageDirection)
  case undo, redo
  case toggleMirror
  case setMirrorMode(MirrorMode)
  case recenter
  case toggleViewOnly
  case setImmersion(ImmersionMode)
  case pickEnvironment(UUID)
  case setPaletteAttachment(PaletteAttachment)
  case resetPinnedPalette
  case save, openSketchbook, showStudio, exitPainting
  /// Zoom the painting in or out by a step about its middle, or back to its saved size and place.
  case zoomIn, zoomOut, resetZoom
  // P1
  case importImage, toggleGuides, deleteSelection, duplicateSelection, selectAll
  /// Layers (the Scene tab's layer row): make the previous or next layer the active one, show or hide the active one.
  case stepLayer(PageDirection), toggleLayerVisible

  /// Payload-free kind, used for the ornament parity test and analytics-free logging.
  public var kind: PaletteActionKind {
    switch self {
    case .setTool: return .setTool
    case .selectBrush: return .selectBrush
    case .setColor: return .setColor
    case .pickSwatch: return .pickSwatch
    case .setSize01: return .setSize
    case .stepSize: return .stepSize
    case .page: return .page
    case .undo: return .undo
    case .redo: return .redo
    case .toggleMirror: return .toggleMirror
    case .setMirrorMode: return .setMirrorMode
    case .recenter: return .recenter
    case .toggleViewOnly: return .toggleViewOnly
    case .setImmersion: return .setImmersion
    case .pickEnvironment: return .pickEnvironment
    case .setPaletteAttachment: return .setPaletteAttachment
    case .resetPinnedPalette: return .resetPinnedPalette
    case .save: return .save
    case .openSketchbook: return .openSketchbook
    case .showStudio: return .showStudio
    case .exitPainting: return .exitPainting
    case .zoomIn: return .zoomIn
    case .zoomOut: return .zoomOut
    case .resetZoom: return .resetZoom
    case .importImage: return .importImage
    case .toggleGuides: return .toggleGuides
    case .deleteSelection: return .deleteSelection
    case .duplicateSelection: return .duplicateSelection
    case .selectAll: return .selectAll
    case .stepLayer: return .stepLayer
    case .toggleLayerVisible: return .toggleLayerVisible
    }
  }
}

public enum PaletteActionKind: String, Sendable, Hashable, CaseIterable {
  case setTool, selectBrush, setColor, pickSwatch, setSize, stepSize, page, undo, redo
  case toggleMirror, setMirrorMode, recenter, toggleViewOnly, setImmersion, pickEnvironment
  case setPaletteAttachment, resetPinnedPalette, save, openSketchbook, showStudio, exitPainting
  case zoomIn, zoomOut, resetZoom
  case importImage, toggleGuides, deleteSelection, duplicateSelection, selectAll
  case stepLayer, toggleLayerVisible

  /// P0 kinds must be reachable from the ornament in the MVP. `page` is palette-only: the Studio
  /// ornament lists every brush and scrolls.
  public var isP0: Bool {
    switch self {
    case .importImage, .toggleGuides, .deleteSelection, .duplicateSelection, .selectAll, .setMirrorMode, .page,
         .stepLayer, .toggleLayerVisible:
      return false
    default:
      return true
    }
  }
}
