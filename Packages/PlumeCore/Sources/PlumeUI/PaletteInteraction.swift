// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// Hit-testing and interaction state machines for the palette (input-ui-tools-spec 4.3,
// 4.4, 5.5): fingertip poke, gaze-pinch by tracking-area ID, controller aim ray.
// Sources are independent; a captured control ignores other sources until released.

import Foundation
import simd
import PlumeMath

public enum PaletteEvent: Sendable, Equatable {
  case hover(controlID: Int?)
  case press(controlID: Int)
  /// A completed click/tap on a control (buttons, toggles, tabs, swatches).
  case click(controlID: Int)
  /// Continuous value change for sliders / color field: panel-local normalized (0...1, 0...1).
  case value(controlID: Int, Vec2)
  case cancel(controlID: Int)
  /// A held pinch dragged sideways far enough to turn the page or tab: left (content follows the hand) is `next`.
  case swipe(PageDirection)
}

/// Panel-local helpers.
public enum PaletteHit {
  /// Transforms a world point into panel-local coordinates (meters).
  public static func local(_ p: Vec3, panel: TrTransform) -> Vec3 {
    panel.inverse.multiplyPoint(p)
  }

  /// Ray-plane hit in panel-local XY, or nil (behind, parallel, or beyond maxDistance).
  public static func ray(origin: Vec3, direction: Vec3, panel: TrTransform, maxDistance: Float) -> Vec2? {
    let inv = panel.inverse
    let o = inv.multiplyPoint(origin)
    let d = inv.multiplyVector(direction)
    guard abs(d.z) > 1e-6 else { return nil }
    let t = -o.z / d.z
    guard t > 0, t <= maxDistance else { return nil }
    let h = o + d * t
    return Vec2(h.x, h.y)
  }

  /// Normalized (0...1) position within a control rect.
  public static func normalized(_ p: Vec2, in r: UIRect) -> Vec2 {
    Vec2(Mathf.clamp01((p.x - (r.center.x - r.size.x / 2)) / r.size.x),
         Mathf.clamp01((p.y - (r.center.y - r.size.y / 2)) / r.size.y))
  }
}

/// Fingertip poke detector (one per dominant fingertip). Thresholds from PaletteTuning (5.5).
public struct PokeDetector: Sendable {
  public enum State: Sendable, Equatable {
    case idle
    case hovered(Int)
    case pressed(Int)
  }

  public var tuning: PaletteTuning
  public private(set) var state: State = .idle
  private var lastInFront: Double?
  private var lastLocal: Vec3?
  private var lastTime: Double?
  private var untrackedSince: Double?
  private var lastClick: (id: Int, time: Double)?
  private var lastRelease: Double?

  public init(tuning: PaletteTuning = PaletteTuning()) { self.tuning = tuning }

  public mutating func reset() {
    state = .idle
    lastInFront = nil
    lastLocal = nil
    lastTime = nil
    untrackedSince = nil
  }

  /// Advance with the fingertip (world) and the current panel pose and layout.
  public mutating func update(fingertip: Vec3?, panel: TrTransform?, layout: PaletteLayout,
                              interactive: Bool, time: Double) -> [PaletteEvent] {
    var events: [PaletteEvent] = []
    guard let panel, interactive else {
      if case .pressed(let id) = state { events.append(.cancel(controlID: id)) }
      if case .hovered = state { events.append(.hover(controlID: nil)) }
      reset()
      return events
    }
    guard let tip = fingertip else {
      // Hold a press through brief tracking loss (100 ms), then cancel.
      let since = untrackedSince ?? time
      untrackedSince = since
      if case .pressed(let id) = state, time - since > tuning.trackingLossPressGrace {
        events.append(.cancel(controlID: id))
        state = .idle
        lastRelease = time
      } else if case .hovered = state {
        events.append(.hover(controlID: nil))
        state = .idle
      }
      return events
    }
    untrackedSince = nil
    let c = PaletteHit.local(tip, panel: panel)
    let r = tuning.fingertipRadius
    let d = c.z
    let p = r - d
    let xy = Vec2(c.x, c.y)
    let dt = Float(max(time - (lastTime ?? time), 1e-4))
    let lateralSpeed = lastLocal.map { simd_distance(Vec2($0.x, $0.y), xy) / dt } ?? 0
    lastLocal = c
    lastTime = time
    if d > r { lastInFront = time }

    switch state {
    case .idle, .hovered:
      let hoverHit = (d > 0 && d <= tuning.hoverZone) ? layout.hitTest(xy, margin: tuning.hoverMargin) : nil
      let hoverID = hoverHit.flatMap { $0.kind == .background ? nil : $0.id }
      let wasInFront = lastInFront.map { time - $0 <= tuning.frontRecency } ?? false
      if p >= tuning.pressPenetration, wasInFront, lateralSpeed < tuning.maxLateralPressSpeed,
         let target = layout.hitTest(xy, margin: tuning.hoverMargin), target.kind != .background,
         debounceAllows(target, time) {
        state = .pressed(target.id)
        events.append(.press(controlID: target.id))
        if case .slider = target.kind { events.append(.value(controlID: target.id, PaletteHit.normalized(xy, in: target.rect))) }
        if case .colorField = target.kind { events.append(.value(controlID: target.id, PaletteHit.normalized(xy, in: target.rect))) }
      } else {
        let newState: State = hoverID.map { .hovered($0) } ?? .idle
        if newState != state { events.append(.hover(controlID: hoverID)) }
        state = newState
      }
    case .pressed(let id):
      guard let control = layout.control(id) else { state = .idle; break }
      if p > tuning.pushThroughCancel {
        events.append(.cancel(controlID: id))
        state = .idle
        lastRelease = time
        break
      }
      let continuous: Bool = {
        switch control.kind { case .slider, .colorField: return true; default: return false }
      }()
      if continuous {
        events.append(.value(controlID: id, PaletteHit.normalized(xy, in: control.rect)))
      } else if control.rect.distanceOutside(xy) > tuning.slideOffCancel {
        events.append(.cancel(controlID: id))
        state = .idle
        lastRelease = time
        break
      }
      if p <= tuning.releasePenetration {
        if !continuous { events.append(.click(controlID: id)) }
        lastClick = (id, time)
        lastRelease = time
        state = .hovered(id)
      }
    }
    return events
  }

  private func debounceAllows(_ c: UIControl, _ time: Double) -> Bool {
    if let r = lastRelease, time - r < tuning.anyControlDebounce { return false }
    if let lc = lastClick, lc.id == c.id {
      let wait = c.isToggle ? tuning.toggleDebounce : tuning.sameControlDebounce
      if time - lc.time < wait { return false }
    }
    return true
  }
}

/// Gaze-pinch handling: the system delivers pinch phases with a tracking-area ID; the ID
/// decides the control. Continuous controls use the ray hit at `began`, then device-pose
/// deltas x gain.
public struct GazePinchHandler: Sendable {
  public var tuning: PaletteTuning
  private var captured: (control: Int, startValue: Vec2, startDevice: Vec3)?

  public init(tuning: PaletteTuning = PaletteTuning()) { self.tuning = tuning }

  public var capturedControl: Int? { captured?.control }

  public enum Phase: Sendable { case began, active, ended, cancelled }

  /// - Parameters:
  ///   - controlID: control resolved from the tracking-area ID (nil = not ours).
  ///   - rayHit: panel-local hit of `selectionRay` at began (if any).
  ///   - devicePose: current `inputDevicePose` position (world).
  public mutating func handle(phase: Phase, controlID: Int?, rayHit: Vec2?, devicePose: Vec3?,
                              panel: TrTransform?, layout: PaletteLayout) -> [PaletteEvent] {
    switch phase {
    case .began:
      guard let id = controlID, let c = layout.control(id), c.kind != .background, c.isEnabled else {
        captured = nil
        return []  // background (and inert control) pinches are claimed (never paint) but do nothing
      }
      let start = rayHit.map { PaletteHit.normalized($0, in: c.rect) } ?? Vec2(0.5, 0.5)
      captured = (id, start, devicePose ?? .zero)
      switch c.kind {
      case .slider, .colorField: return [.press(controlID: id), .value(controlID: id, start)]
      default: return [.press(controlID: id)]
      }
    case .active:
      guard let cap = captured, let c = layout.control(cap.control), let dev = devicePose, let panel else { return [] }
      switch c.kind {
      case .slider, .colorField:
        let deltaLocal = panel.inverse.multiplyVector(dev - cap.startDevice) * tuning.gazeDeltaGain
        let v = Vec2(Mathf.clamp01(cap.startValue.x + deltaLocal.x / c.rect.size.x),
                     Mathf.clamp01(cap.startValue.y + deltaLocal.y / c.rect.size.y))
        return [.value(controlID: c.id, v)]
      default:
        return []
      }
    case .ended:
      guard let cap = captured else { return [] }
      captured = nil
      if let c = layout.control(cap.control) {
        switch c.kind {
        case .slider, .colorField: return []
        default: return [.click(controlID: cap.control)]
        }
      }
      return []
    case .cancelled:
      guard let cap = captured else { return [] }
      captured = nil
      return [.cancel(controlID: cap.control)]
    }
  }
}
