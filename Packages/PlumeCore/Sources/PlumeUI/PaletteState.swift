// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// Values that cross between the app (main actor), the palette logic and the renderer (render thread): the model
// state the palette shows, the description of the panel texture, and everything one frame draws. All Sendable.

import Foundation
import simd
import PlumeMath

public struct PaletteBrush: Sendable, Equatable {
  public var guid: UUID
  public var name: String
  public init(guid: UUID, name: String) {
    self.guid = guid
    self.name = name
  }
}

/// A named run of the brush list (Recent, Paint, Light, ...). Each section starts on a fresh page of the brush grid,
/// and the page shows its title.
public struct PaletteBrushSection: Sendable, Equatable {
  public var title: String
  /// How many consecutive entries of the brush list belong to it.
  public var count: Int
  public init(title: String, count: Int) {
    self.title = title
    self.count = count
  }
}

/// What the app tells the palette about the document and the paint choices. Published by the main actor, read by
/// the render thread.
public struct PaletteModelState: Sendable, Equatable {
  /// Brushes in picker order. With sections, a brush can be listed twice (in Recent and in its own section).
  public var brushes: [PaletteBrush] = []
  /// Sections over `brushes`, in order, covering it. Empty: one untitled list.
  public var brushSections: [PaletteBrushSection] = []
  public var selectedBrush: UUID?
  /// Gamma-space RGBA the brush paints with.
  public var color = SIMD4<Float>(0.2, 0.2, 0.9019608, 1)
  /// `BrushSize01`, 0...1.
  public var size01: Float = 0.5
  public var canUndo = false
  public var canRedo = false
  public var paintingEnabled = true
  /// Quick colours (gamma RGBA), shown as the colour tab's swatches.
  public var swatches: [SIMD4<Float>] = []
  /// Actions that exist as controls but are not wired up yet.
  public var unavailable: Set<PaletteAction> = []
  /// Mirrors the layout for a left-handed painter (the palette then rides on the right wrist).
  public var leftHanded = false
  public var largeTargets = false
  /// False hides the palette and leaves every pinch to painting (Studio: "Hand palette" off).
  public var enabled = true
  /// Reduce Motion is on: the palette keeps its size and its highlights switch at once (`PaletteMotion`).
  public var reduceMotion = false
  /// The tool the painting hand holds (Paint, Eraser, Dropper).
  public var tool: ToolKind = .paint
  /// Drawing aids that stay on until turned off.
  public var straightEdge = false
  public var mirror = false
  /// The space is fully immersive (Scene and the Immersive toggle show it).
  public var immersive = false
  /// Environments for the Scene tab, in picker order, and the one shown (nil: none).
  public var environments: [PaletteBrush] = []
  public var selectedEnvironment: UUID?
  /// Keep the palette up whenever the carrying hand is raised in front of you, whichever way the palm faces (Tilt
  /// Brush's palette never hides). False: only while the palm faces sideways, as a deliberate "show me" gesture.
  public var alwaysShown = false
  /// The active layer, for the Scene tab's layer row (PaletteLayers.swift).
  public var layer = PaletteLayerState()

  public init() {}
}

/// Everything the panel texture's content depends on. The app rasterizes SwiftUI for a spec; the revision says
/// when to do it again.
public struct PaletteSurfaceSpec: Sendable, Equatable {
  public var revision: Int
  public var layout: PaletteLayout
  public var tab: PaletteTab
  /// Zero-based page of the brush grid.
  public var brushPage: Int
  public var selectedBrush: UUID?
  public var color: SIMD4<Float>
  public var swatches: [SIMD4<Float>]
  public var canUndo: Bool
  public var canRedo: Bool
  public var paintingEnabled: Bool
  /// Brush id to display name, for the brush readout.
  public var brushNames: [UUID: String]
  public var tool: ToolKind = .paint
  public var straightEdge = false
  public var mirror = false
  public var immersive = false
  public var selectedEnvironment: UUID?
  /// Zero-based page of the Scene tab's grid.
  public var scenePage = 0
  /// The brush page's section title (nil without sections), and which of the section's pages it is.
  public var brushSectionTitle: String?
  public var brushSectionPage = 0
  public var brushSectionPages = 1

  public init(revision: Int, layout: PaletteLayout, tab: PaletteTab, brushPage: Int = 0, selectedBrush: UUID?,
              color: SIMD4<Float>, swatches: [SIMD4<Float>], canUndo: Bool, canRedo: Bool, paintingEnabled: Bool,
              brushNames: [UUID: String]) {
    self.revision = revision
    self.layout = layout
    self.tab = tab
    self.brushPage = brushPage
    self.selectedBrush = selectedBrush
    self.color = color
    self.swatches = swatches
    self.canUndo = canUndo
    self.canRedo = canRedo
    self.paintingEnabled = paintingEnabled
    self.brushNames = brushNames
  }
}

/// One frame of the palette for the renderer.
public struct PaletteScene: Sendable, Equatable {
  /// A fingertip near the panel, as it projects onto it.
  public struct Cursor: Sendable, Equatable {
    /// Panel-local position (meters).
    public var local: Vec2
    /// Distance in front of the panel plane (negative: pushed through).
    public var depth: Float
    public var pressing: Bool
    public init(local: Vec2, depth: Float, pressing: Bool) {
      self.local = local
      self.depth = depth
      self.pressing = pressing
    }
  }

  /// Panel pose in world space (visionOS, meters), scale 1, +Z toward the viewer.
  public var pose: TrTransform
  /// 0...1 (fades, tracking-loss dimming).
  public var alpha: Float
  public var layout: PaletteLayout
  /// Revision of the surface spec this scene's layout belongs to.
  public var surfaceRevision: Int
  public var tab: PaletteTab
  /// Control highlighted under the fingertip.
  public var hover: Int?
  /// Control being pressed.
  public var pressed: Int?
  /// Size slider value, 0...1.
  public var sizeKnob: Float
  /// Hue, saturation and value of the colour tab's field and strip.
  public var hsv: SIMD3<Float>
  public var cursor: Cursor?
  /// The palette reacts to the hands (visible, not fading out).
  public var interactive: Bool

  public init(pose: TrTransform, alpha: Float, layout: PaletteLayout, surfaceRevision: Int, tab: PaletteTab,
              hover: Int? = nil, pressed: Int? = nil, sizeKnob: Float = 0.5, hsv: SIMD3<Float> = SIMD3(0, 0, 1),
              cursor: Cursor? = nil, interactive: Bool = true) {
    self.pose = pose
    self.alpha = alpha
    self.layout = layout
    self.surfaceRevision = surfaceRevision
    self.tab = tab
    self.hover = hover
    self.pressed = pressed
    self.sizeKnob = sizeKnob
    self.hsv = hsv
    self.cursor = cursor
    self.interactive = interactive
  }
}
