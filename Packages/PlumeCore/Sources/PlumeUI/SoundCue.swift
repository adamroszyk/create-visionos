// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// The vocabulary of Plume's interface sounds, and the detector that turns what the hand palette does into them.
// Sound is how a bare-hand interface answers a touch that has nothing to push back: the tick as a fingertip
// finds a control, the soft click as a pinch lands, a bell when the choice is made. Pure logic, no audio: the
// synthesis is `CueSynth` and the playback is the renderer's `SoundEngine`.

import Foundation
import simd
import PlumeMath
import BrushKit

public enum SoundCueKind: Hashable, Sendable {
  /// The palette appears or goes away.
  case paletteShow, paletteHide
  /// A fingertip lands on a control; a pinch lands on it.
  case hover, press
  /// A tab or a page of brushes turns.
  case tab
  case page(forward: Bool)
  /// A brush is chosen: each brush has a note, taken from its place in the picker.
  case brush(index: Int)
  /// A colour is chosen: the note comes from its hue, so dragging along the hue strip plays a scale.
  case color(hue: Float)
  /// The size slider crosses a detent; the value is 0...1.
  case sizeTick(Float)
  case undo, redo
  /// Any other palette action that went through.
  case confirm
  case save
  /// The brush touches down / lifts off.
  case strokeBegin, strokeEnd
  /// The painting space opened.
  case enter
  /// A Castle piece grew by one element (a merlon, a house, a knight...): its material's knock, on note `variant`
  /// (0...3) so a growing wall plays a little tune.
  case castle(CastlePiece.Sound, variant: Int)
  /// A Castle stroke landed on a real surface.
  case castleLand
}

/// One sound to play and where it comes from.
public struct SoundCue: Sendable, Equatable {
  public var kind: SoundCueKind
  /// World position (visionOS metres) the sound seems to come from; nil plays it centred on the listener.
  public var position: Vec3?

  public init(_ kind: SoundCueKind, at position: Vec3? = nil) {
    self.kind = kind
    self.position = position
  }
}

/// Watches the palette frame by frame and reports the cues that frame earned. Throttled per kind so a hand
/// hovering across a grid of brushes ticks, rather than machine-guns.
public struct PaletteCueDetector: Sendable {
  /// Fewest seconds between two cues of the same kind.
  static let minimumGap: [Throttle: Double] = [
    .hover: 0.06, .press: 0.05, .visibility: 0.45, .tab: 0.08, .page: 0.12, .brush: 0.08, .color: 0.09, .size: 0.04,
    .history: 0.10, .other: 0.10,
  ]
  /// A size slider has this many detents between 0 and 1.
  static let sizeDetents = 16

  enum Throttle: Hashable, Sendable { case hover, press, visibility, tab, page, brush, color, size, history, other }

  private var wasVisible = false
  private var lastHover: Int?
  private var lastPressed: Int?
  /// The control last pressed: buttons act on release, when `scene.pressed` is already nil again.
  private var lastPressedControl: Int?
  private var lastTab: PaletteTab?
  private var lastRevision: Int?
  private var lastDetent: Int?
  private var lastFired: [Throttle: Double] = [:]

  public init() {}

  /// The cues for this frame. `scene` is nil while the palette is hidden; `actions` are the ones the palette
  /// emitted this frame; `model` is the state they apply to (brush order, swatches).
  public mutating func update(scene: PaletteScene?, actions: [PaletteAction], model: PaletteModelState,
                              time: Double) -> [SoundCue] {
    var out: [SoundCue] = []
    func fire(_ gate: Throttle, _ kind: SoundCueKind, at position: Vec3?) {
      if let last = lastFired[gate], time - last < (Self.minimumGap[gate] ?? 0.1) { return }
      lastFired[gate] = time
      out.append(SoundCue(kind, at: position))
    }

    let visible = scene.map { $0.alpha > 0.05 && $0.interactive } ?? false
    let centre = scene?.pose.translation

    // Showing and hiding.
    if visible != wasVisible {
      fire(.visibility, visible ? .paletteShow : .paletteHide, at: centre)
      wasVisible = visible
      if !visible { lastHover = nil; lastPressed = nil; lastDetent = nil; lastTab = nil; lastRevision = nil }
    }
    guard let scene, visible else { return out }

    func world(of control: Int?) -> Vec3? {
      guard let control, let c = scene.layout.controls.first(where: { $0.id == control }) else { return centre }
      return scene.pose.multiplyPoint(Vec3(c.rect.center.x, c.rect.center.y, 0))
    }

    // Ids mean other controls once the layout changed, so compare hover only within one layout.
    let sameLayout = lastRevision == scene.surfaceRevision
    lastRevision = scene.surfaceRevision

    // A tab turned.
    if let t = lastTab, t != scene.tab { fire(.tab, .tab, at: centre) }
    lastTab = scene.tab

    // A fingertip found a control.
    if sameLayout, scene.hover != lastHover, let h = scene.hover, scene.pressed == nil,
       let c = scene.layout.controls.first(where: { $0.id == h }), c.kind != .background {
      fire(.hover, .hover, at: world(of: h))
    }
    lastHover = scene.hover

    // A pinch landed.
    if sameLayout, scene.pressed != lastPressed, let p = scene.pressed {
      fire(.press, .press, at: world(of: p))
    }
    lastPressed = scene.pressed
    if let p = scene.pressed { lastPressedControl = p }

    // What the actions did.
    let at = world(of: scene.pressed ?? lastPressedControl) ?? centre
    for action in actions {
      switch action {
      case .selectBrush(let guid):
        fire(.brush, .brush(index: model.brushes.firstIndex { $0.guid == guid } ?? 0), at: at)
      case .setColor(let c):
        fire(.color, .color(hue: PaletteColor.hsv(fromRGB: PaletteColor.rgb(fromRGBA8: c)).x), at: at)
      case .pickSwatch(let i):
        guard i >= 0, i < model.swatches.count else { break }
        let s = model.swatches[i]
        fire(.color, .color(hue: PaletteColor.hsv(fromRGB: SIMD3(s.x, s.y, s.z)).x), at: at)
      case .setSize01(let v):
        let detent = Int((min(max(v, 0), 1) * Float(Self.sizeDetents)).rounded())
        if detent != lastDetent {
          if lastDetent != nil { fire(.size, .sizeTick(v), at: at) }
          lastDetent = detent
        }
      case .stepSize(let step):
        let v = min(max(model.size01 + Float(step) / Float(Self.sizeDetents), 0), 1)
        fire(.size, .sizeTick(v), at: at)
      case .page(let direction), .stepLayer(let direction):
        fire(.page, .page(forward: direction == .next), at: at)
      case .undo: fire(.history, .undo, at: at)
      case .redo: fire(.history, .redo, at: at)
      case .save: fire(.other, .save, at: at)
      case .setTool, .toggleMirror, .setMirrorMode, .recenter, .toggleViewOnly, .setImmersion, .pickEnvironment,
           .setPaletteAttachment, .resetPinnedPalette, .openSketchbook, .showStudio, .exitPainting, .zoomIn, .zoomOut,
           .resetZoom, .importImage,
           .toggleGuides, .deleteSelection, .duplicateSelection, .selectAll, .toggleLayerVisible:
        fire(.other, .confirm, at: at)
      }
    }
    // A slider drag that ends starts the next drag from a fresh detent.
    if scene.pressed == nil { lastDetent = nil }
    return out
  }
}
