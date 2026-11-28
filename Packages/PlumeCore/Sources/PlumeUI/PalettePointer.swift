// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// Point and pinch: the dominant index fingertip hovers a palette control (it highlights), a pinch confirms it, the
// release clicks it. This is the hand version of "aim at a button, press the trigger" (Tilt Brush's wand panel),
// and the geometric half of "UI pinches never paint": a pinch that begins with the fingertip in the palette's zone
// belongs to the palette, whatever it hits. A sideways drag of the held pinch turns the page or tab.
//
// Pure Swift, per dominant hand, driven by `PaletteSystem` (input-ui-tools-spec 4.3, 4.4, 5.5).

import Foundation
import simd
import PlumeInput
import PlumeMath

public struct PinchPointer: Sendable {
  public struct Capture: Sendable, Equatable {
    public var control: Int
    public var startedAt: Double
  }

  public var tuning: PaletteTuning
  /// The control the current pinch pressed (nil for a pinch on the panel body, or none).
  public private(set) var captured: Capture?
  /// The current pinch belongs to the palette (it began in the zone), whether or not it hit a control.
  public private(set) var holding = false
  /// Control under the fingertip (nil over the panel body or away from it).
  public private(set) var hover: Int?
  /// Fingertip inside the zone this frame.
  public private(set) var inZone = false
  /// The zone, or a hover, was current within `zoneMemory`.
  public private(set) var zoneRecent = false

  private var lastZoneTime: Double?
  private var lastHover: (id: Int, time: Double)?
  private var stickyHover: Int?
  private var swipeAnchorX: Float?
  private var swiped = false

  public init(tuning: PaletteTuning = PaletteTuning()) { self.tuning = tuning }

  public mutating func reset() {
    captured = nil
    holding = false
    hover = nil
    inZone = false
    zoneRecent = false
    lastZoneTime = nil
    lastHover = nil
    stickyHover = nil
    swipeAnchorX = nil
    swiped = false
  }

  /// - Parameters:
  ///   - cursor: dominant index fingertip, world space (nil when untracked).
  ///   - pinchPoint: midpoint of thumb and index tips, world space.
  ///   - pinch: the dominant hand's pinch phase.
  ///   - enabled: false while another source (a poke, a gaze-pinch) holds a press: the zone is still tracked.
  public mutating func update(cursor: Vec3?, pinchPoint: Vec3?, pinch: GesturePhase, panel: TrTransform?,
                              layout: PaletteLayout, interactive: Bool, enabled: Bool, time: Double) -> [PaletteEvent] {
    var events: [PaletteEvent] = []
    guard let panel, interactive else {
      if let cap = captured { events.append(.cancel(controlID: cap.control)) }
      if hover != nil { events.append(.hover(controlID: nil)) }
      reset()
      return events
    }

    // Zone and hover from the fingertip.
    let local = cursor.map { PaletteHit.local($0, panel: panel) }
    let xy = local.map { Vec2($0.x, $0.y) }
    inZone = local.map { c in
      c.z >= -tuning.zoneBehind && c.z <= tuning.zoneDepth && layout.bounds.contains(Vec2(c.x, c.y), margin: tuning.zoneMargin)
    } ?? false
    if inZone { lastZoneTime = time }
    zoneRecent = inZone || (lastZoneTime.map { time - $0 <= tuning.zoneMemory } ?? false)

    var hovered: UIControl?
    if let c = local, c.z > -0.01, c.z <= tuning.zoneDepth {
      let at = Vec2(c.x, c.y)
      hovered = layout.hitTest(at, margin: tuning.hoverMargin).flatMap { $0.kind == .background ? nil : $0 }
      // Sticky: the control being pointed at stays the target until the fingertip is clearly outside it. Closing the
      // fingers for a pinch moves the fingertip a little, and that must never turn into a neighbour's click.
      if let id = stickyHover, hovered?.id != id, let held = layout.control(id), held.isEnabled, held.kind != .background,
         held.rect.distanceOutside(at) <= tuning.hoverStickiness {
        hovered = held
      }
    }
    stickyHover = hovered?.id
    if let h = hovered { lastHover = (h.id, time) }

    // The pinch point (falls back to the fingertip) in panel-local xy.
    let pinchXY: Vec2? = pinchPoint.map { let p = PaletteHit.local($0, panel: panel); return Vec2(p.x, p.y) } ?? xy

    switch pinch {
    case .began:
      guard enabled, zoneRecent else { holding = false; break }
      holding = true
      swiped = false
      swipeAnchorX = pinchXY?.x
      let target = hovered ?? lastHover.flatMap { time - $0.time <= tuning.zoneMemory ? layout.control($0.id) : nil }
      if let t = target, t.kind != .background, t.isEnabled {
        captured = Capture(control: t.id, startedAt: time)
        events.append(.press(controlID: t.id))
        if t.isContinuous, let p = pinchXY { events.append(.value(controlID: t.id, PaletteHit.normalized(p, in: t.rect))) }
      }
    case .active:
      guard holding, let p = pinchXY else { break }
      if let cap = captured, let c = layout.control(cap.control) {
        if c.isContinuous {
          events.append(.value(controlID: c.id, PaletteHit.normalized(p, in: c.rect)))
        } else if c.rect.distanceOutside(p) > tuning.pinchSlideOff {
          events.append(.cancel(controlID: c.id))
          captured = nil
        }
      }
      // A sideways drag of a pinch that is not dragging a slider or the colour field turns the page.
      if captured.flatMap({ layout.control($0.control) })?.isContinuous != true, let anchor = swipeAnchorX {
        let dx = p.x - anchor
        if abs(dx) >= tuning.swipeDistance {
          if let cap = captured { events.append(.cancel(controlID: cap.control)); captured = nil }
          events.append(.swipe(dx < 0 ? .next : .previous))
          swipeAnchorX = p.x
          swiped = true
        }
      }
    case .ended:
      if let cap = captured, layout.control(cap.control).map({ !$0.isContinuous }) == true, !swiped {
        events.append(.click(controlID: cap.control))
      }
      captured = nil
      holding = false
      swipeAnchorX = nil
    case .cancelled:
      if let cap = captured { events.append(.cancel(controlID: cap.control)) }
      captured = nil
      holding = false
      swipeAnchorX = nil
    case .inactive:
      break
    }

    // Hover highlight only while no press is held.
    let shown = captured == nil && !holding ? hovered?.id : nil
    if shown != hover {
      hover = shown
      events.append(.hover(controlID: shown))
    }
    return events
  }
}

extension UIControl {
  /// Sliders and the colour field report values while held instead of clicking.
  public var isContinuous: Bool {
    switch kind {
    case .slider, .colorField: return true
    default: return false
    }
  }
}
