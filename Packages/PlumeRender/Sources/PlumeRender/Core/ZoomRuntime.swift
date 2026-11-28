// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// Zoom and nesting at run time ("infinite zoom"). The maths is `PlumeMath.ZoomView` (read its header first); this
// file owns the live copy on the render thread, the commands that change it and a thread-safe readout for the UI.
//
// The painting is scaled by a canvas -> room matrix (`PLCanvasUniforms.tbRoomFromCanvas`), not by the placement, so
// the environment (sky, stage, props) stays where it is and only the strokes zoom. With a nest, the same GPU buffers
// are drawn again once per visible level through `view * N^i`: memory does not grow with depth.

import Foundation
import PlumeMath
import simd

/// Where a button or slider zooms to.
public enum ZoomPivot: Sendable, Equatable {
  /// The middle of the painting as it is shown now.
  case content
  /// A point in front of the viewer's head.
  case head(distance: Float)
}

public enum ZoomCommand: @unchecked Sendable {
  /// Magnify by `factor` about `pivot` (1 / factor zooms out).
  case zoom(factor: Double, pivot: ZoomPivot)
  /// Zoom until the view scale is `scale`.
  case zoomTo(scale: Double, pivot: ZoomPivot)
  /// Back to the painting as painted. Keeps the nest.
  case resetView
  /// Installs (or, nil, removes) a nest, e.g. one loaded from a file. Does not call `onNestChanged`.
  case setNest(NestSpec?)
  /// What is on screen becomes the whole picture, nested inside itself. Needs a zoom of at least 1.25x.
  case nestHere
  /// Removes the nest (the picture stays).
  case clearNest
  /// Zooms along the nest continuously: levels per second, positive in. Zero stops. Needs a nest.
  case setAutoZoom(periodsPerSecond: Double)
  /// Jumps along the nest by this many levels at once (positive in): frames of an infinite zoom without a clock.
  case advance(periods: Double)
  /// A new document: no zoom, no nest, no auto zoom. Does not call `onNestChanged`.
  case clearAll
  /// Paint Together (SharePlay): true puts the view back to the painting as painted and holds it there, so every
  /// participant's canvas stays where the others see it. Two-fist grabs and the commands that move the view (zoom,
  /// zoomTo, advance, auto zoom, nestHere) are ignored until false. A nest still draws.
  case lockView(Bool)
}

/// What the UI shows and enables.
public struct ZoomStatus: Sendable, Equatable {
  /// Magnification of the main level (1 = as painted).
  public var scale: Double = 1
  /// Levels the view has moved down the nest (positive = deeper).
  public var depth = 0
  public var nest: NestSpec?
  public var autoPeriodsPerSecond: Double = 0
  /// The view is held still (`ZoomCommand.lockView`): zoom controls should show as unavailable.
  public var viewLocked = false
  /// Levels drawn in the last frame (1 without a nest).
  public var levelsDrawn = 1
  /// Both fists are holding the painting.
  public var grabbing = false
  /// Zoomed far enough for "Nest here".
  public var canNest: Bool { abs(log(scale)) >= log(ZoomView.minNestZoom) }
  public init() {}
}

/// Render-thread zoom state. Everything but `status` and `onNestChanged` is confined to the render thread.
public final class ZoomRuntime: @unchecked Sendable {
  private var state = ZoomView()
  private var autoRate: Double = 0
  /// `ZoomCommand.lockView`.
  private var viewLocked = false
  private let lock = NSLock()
  private var _status = ZoomStatus()
  private var _onNestChanged: (@Sendable (NestSpec?) -> Void)?

  public init() {}

  /// Readout for any thread.
  public var status: ZoomStatus { lock.lock(); defer { lock.unlock() }; return _status }

  /// Called on the render thread when the user makes, replaces or removes the nest (not for `setNest`/`clearAll`).
  public var onNestChanged: (@Sendable (NestSpec?) -> Void)? {
    get { lock.lock(); defer { lock.unlock() }; return _onNestChanged }
    set { lock.lock(); _onNestChanged = newValue; lock.unlock() }
  }

  // MARK: Render thread

  var view: Sim3 { state.view }
  var nest: NestSpec? { state.nest }

  /// What the commands need to know about the frame.
  struct Context {
    /// Sphere around the committed strokes, canvas space; nil while the canvas is empty.
    var content: (center: SIMD3<Double>, radius: Double)?
    var headPose: simd_float4x4?
    var tbRoomFromWorld: simd_float4x4
  }

  func handle(_ command: ZoomCommand, _ ctx: Context) {
    if viewLocked {
      switch command {
      case .zoom, .zoomTo, .advance, .setAutoZoom, .nestHere: return
      default: break
      }
    }
    switch command {
    case .zoom(let factor, let pivot):
      state.zoom(by: factor, about: roomPoint(pivot, ctx), wrap: true)
    case .zoomTo(let scale, let pivot):
      guard scale.isFinite, scale > 0 else { break }
      state.zoom(by: scale / state.scale, about: roomPoint(pivot, ctx), wrap: true)
    case .resetView:
      state.reset()
    case .setNest(let spec):
      state.setNest(spec)
      if spec == nil { autoRate = 0 }
    case .nestHere:
      if state.nestHere() { notifyNest() }
    case .clearNest:
      guard state.nest != nil else { break }
      state.setNest(nil)
      autoRate = 0
      notifyNest()
    case .advance(let periods):
      state.advance(periods: periods, wrap: true)
    case .setAutoZoom(let rate):
      autoRate = state.nest == nil || !rate.isFinite ? 0 : max(-2, min(2, rate))
    case .clearAll:
      state.clear()
      autoRate = 0
    case .lockView(let on):
      viewLocked = on
      if on {
        state.reset()
        autoRate = 0
      }
    }
    publish(levels: nil, grabbing: nil)
  }

  /// Once per frame: auto zoom, then renumber levels unless a stroke is being drawn against the current numbering.
  func advance(dt: Double, strokeActive: Bool, grabbing: Bool) {
    if autoRate != 0, !grabbing, dt > 0 {
      state.advance(periods: autoRate * min(dt, 0.1), wrap: !strokeActive)
    } else if !strokeActive {
      state.normalize()
    }
  }

  /// A two-fist grab moved the painting by `delta` (room space).
  func applyGrab(_ delta: Sim3, strokeActive: Bool) {
    guard !viewLocked else { return }
    state.apply(delta, wrap: !strokeActive)
  }

  func publish(levels: Int?, grabbing: Bool?) {
    lock.lock()
    _status.scale = state.scale
    _status.depth = state.depth
    _status.nest = state.nest
    _status.autoPeriodsPerSecond = autoRate
    _status.viewLocked = viewLocked
    if let levels { _status.levelsDrawn = levels }
    if let grabbing { _status.grabbing = grabbing }
    lock.unlock()
  }

  private func notifyNest() {
    let callback = onNestChanged
    callback?(state.nest)
  }

  /// A room-space point for a pivot request.
  private func roomPoint(_ pivot: ZoomPivot, _ ctx: Context) -> SIMD3<Double> {
    switch pivot {
    case .content:
      return ctx.content.map { state.view.apply($0.center) } ?? .zero
    case .head(let distance):
      guard let head = ctx.headPose else { return ctx.content.map { state.view.apply($0.center) } ?? .zero }
      let p = SIMD3<Float>(head.columns.3.x, head.columns.3.y, head.columns.3.z)
      var fwd = -SIMD3<Float>(head.columns.2.x, head.columns.2.y, head.columns.2.z)
      fwd = simd_length(fwd) < 1e-4 ? SIMD3(0, 0, -1) : simd_normalize(fwd)
      let w = p + fwd * distance
      let r = ctx.tbRoomFromWorld * SIMD4<Float>(w, 1)
      return SIMD3<Double>(Double(r.x), Double(r.y), Double(r.z))
    }
  }
}

// MARK: - Frustum test

enum FrustumTest {
  /// Whether a sphere (room space) can touch the four side planes of a view's frustum. `clipFromRoom` is the
  /// view's full matrix; behind the eye is excluded by the side planes together (w must be positive).
  static func sphereVisible(clipFromRoom m: simd_float4x4, center: SIMD3<Float>, radius: Float) -> Bool {
    let r0 = SIMD4<Float>(m.columns.0.x, m.columns.1.x, m.columns.2.x, m.columns.3.x)
    let r1 = SIMD4<Float>(m.columns.0.y, m.columns.1.y, m.columns.2.y, m.columns.3.y)
    let r3 = SIMD4<Float>(m.columns.0.w, m.columns.1.w, m.columns.2.w, m.columns.3.w)
    let c = SIMD4<Float>(center, 1)
    for plane in [r3 + r0, r3 - r0, r3 + r1, r3 - r1] {
      let n = SIMD3<Float>(plane.x, plane.y, plane.z)
      let len = simd_length(n)
      if len > 0, simd_dot(plane, c) < -radius * len { return false }
    }
    return true
  }
}
