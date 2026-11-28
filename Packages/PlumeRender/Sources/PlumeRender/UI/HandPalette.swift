// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// The hand palette on the render thread: owns the `PaletteSystem` (PlumeUI), feeds it the frame's hands and pinch
// events through the stroke controller, hands its actions to the app, asks the app for a new panel texture when
// the panel's content changed, and offers the scene and texture to the renderer. The app talks to it through two
// thread-safe boxes (model state in, texture in) and two callbacks (actions out, "draw the panel again" out).

import Foundation
import Metal
import PlumeUI

private let log = PlumeLogger("palette")

/// The latest model state the app published for the palette (main actor writes, render thread reads).
public final class PaletteModelBox: @unchecked Sendable {
  private let lock = NSLock()
  private var _value = PaletteModelState()
  private var _version = 0

  public init(_ initial: PaletteModelState = PaletteModelState()) { _value = initial }

  public func set(_ value: PaletteModelState) {
    lock.lock()
    if value != _value { _value = value; _version += 1 }
    lock.unlock()
  }

  func read() -> (value: PaletteModelState, version: Int) {
    lock.lock(); defer { lock.unlock() }
    return (_value, _version)
  }

  public var value: PaletteModelState { read().value }
}

/// The panel texture the app rasterized, and the revision of the surface spec it was made for.
public final class PaletteSurfaceBox: @unchecked Sendable {
  private let lock = NSLock()
  private var _texture: MTLTexture?
  private var _revision = -1

  public init() {}

  public func set(_ texture: MTLTexture, revision: Int) {
    lock.lock(); _texture = texture; _revision = revision; lock.unlock()
  }

  func read() -> (texture: MTLTexture?, revision: Int) {
    lock.lock(); defer { lock.unlock() }
    return (_texture, _revision)
  }
}

/// Rasterized text labels the palette floats beside the panel (the page title, a hovered brush's name), keyed by their
/// text. The app draws them (SwiftUI) on request; the render thread reads them.
public final class PaletteLabelBox: @unchecked Sendable {
  public struct Label {
    public var texture: MTLTexture
    /// Size in metres.
    public var size: SIMD2<Float>
  }
  private let lock = NSLock()
  private var labels: [String: Label] = [:]
  private var requested: Set<String> = []

  public init() {}

  public func set(_ text: String, texture: MTLTexture, size: SIMD2<Float>) {
    lock.lock(); labels[text] = Label(texture: texture, size: size); lock.unlock()
  }

  func label(_ text: String) -> Label? {
    lock.lock(); defer { lock.unlock() }
    return labels[text]
  }

  /// True the first time a text is asked for (the caller then requests it once).
  func shouldRequest(_ text: String) -> Bool {
    lock.lock(); defer { lock.unlock() }
    guard labels[text] == nil else { return false }
    return requested.insert(text).inserted
  }
}

/// What the Studio window shows about the palette.
public struct PaletteStatus: Sendable, Equatable {
  public var phase = PaletteVisibilityPhase.hidden
  public var tab = PaletteTab.brushes
  public var pinchClaimed = false
  public init() {}
}

public final class HandPalette: HandUILayer, PaletteDrawSource, @unchecked Sendable {
  private var system: PaletteSystem
  private let model: PaletteModelBox
  private let surface: PaletteSurfaceBox
  private var modelVersion = -1
  private var scene: PaletteScene?
  private var motion = PaletteMotion()
  private var motionFrame: PaletteMotionFrame?
  private var cueDetector = PaletteCueDetector()
  private var requestedRevision = -1
  private var loggedGaze = 0

  /// Render thread: palette actions for the app, in order.
  public var onActions: (@Sendable ([PaletteAction]) -> Void)?
  /// Render thread: the panel's content changed; rasterize it and call `PaletteSurfaceBox.set`.
  public var onSurfaceNeeded: (@Sendable (PaletteSurfaceSpec) -> Void)?
  /// Plays the palette's sounds (tick, click, chimes) from where the controls are. Set once before the render thread
  /// starts; nil is silent.
  public var sound: SoundEngine?

  private let statusLock = NSLock()
  private var _status = PaletteStatus()
  public var status: PaletteStatus { statusLock.lock(); defer { statusLock.unlock() }; return _status }

  /// The labels the app drew for the palette; nil draws none.
  public var labels: PaletteLabelBox?
  /// Render thread: a label is needed that the box does not have yet; draw it and call `PaletteLabelBox.set`.
  public var onLabelNeeded: (@Sendable (String) -> Void)?
  /// The hovered control's name tag and the page title, this frame.
  private var labelQuads: [PaletteLabelQuad] = []
  private var leftHanded = false

  public init(model: PaletteModelBox, surface: PaletteSurfaceBox, tuning: PaletteTuning = PaletteTuning()) {
    system = PaletteSystem(tuning: tuning)
    self.model = model
    self.surface = surface
  }

  /// The labels to float beside the panel: the page title above its top edge (Tilt Brush shows each page's name beside
  /// the panel), and the name of the brush or scene under the fingertip on the panel's outer side, level with it.
  private func updateLabels(_ scene: PaletteScene?) {
    labelQuads.removeAll(keepingCapacity: true)
    guard let scene, let labels else { return }
    let half = scene.layout.size / 2
    let outward: Float = leftHanded ? 1 : -1
    func want(_ text: String) -> PaletteLabelBox.Label? {
      if let l = labels.label(text) { return l }
      if labels.shouldRequest(text) { onLabelNeeded?(text) }
      return nil
    }
    if let title = want(scene.tab.title) {
      let x = outward < 0 ? -half.x + title.size.x / 2 : half.x - title.size.x / 2
      labelQuads.append(PaletteLabelQuad(texture: title.texture, center: SIMD2(x, half.y + 0.006 + title.size.y / 2),
                                         size: title.size))
    }
    if scene.interactive, let id = scene.hover, let c = scene.layout.control(id),
       c.icon.hasPrefix("brush.") || c.icon.hasPrefix("env."), let tag = want(c.accessibilityLabel) {
      let x = outward * (half.x + 0.006 + tag.size.x / 2)
      labelQuads.append(PaletteLabelQuad(texture: tag.texture, center: SIMD2(x, c.rect.center.y), size: tag.size))
    }
  }

  // MARK: HandUILayer

  public func updateHandUI(_ input: PaletteFrameInput) -> PaletteFrameOutput {
    let (state, version) = model.read()
    if version != modelVersion {
      modelVersion = version
      system.setModel(state)
    }
    let out = system.update(input)
    scene = out.scene
    leftHanded = state.leftHanded
    updateLabels(out.scene)
    motionFrame = motion.step(scene: out.scene, time: input.time, reduceMotion: state.reduceMotion)
    if let sound {
      if let head = input.head { sound.setListener(position: head.position, forward: head.forward) }
      for cue in cueDetector.update(scene: out.scene, actions: out.actions, model: state, time: input.time) { sound.play(cue) }
    }
    // Where each gaze pinch landed, to tune the targeting from headset logs.
    let g = system.lastGaze
    if g.sequence != loggedGaze {
      loggedGaze = g.sequence
      let at = String(format: "%.0f, %.0f mm", g.local.x * 1000, g.local.y * 1000)
      let control = g.control.map { "control \($0)" } ?? "no control"
      log.info("gaze pinch \(g.sequence): panel-local (\(at)), \(control), \(String(format: "%.0f", g.outside * 1000)) mm outside the nearest control, panel pose from \(Int(g.poseAge * 1000)) ms ago")
    }
    if !out.actions.isEmpty { onActions?(out.actions) }
    if system.surfaceRevision != requestedRevision, !state.brushes.isEmpty {
      requestedRevision = system.surfaceRevision
      onSurfaceNeeded?(system.surfaceSpec)
    }
    var st = PaletteStatus()
    st.phase = system.phase
    st.tab = system.tab
    st.pinchClaimed = out.claimsPinch
    statusLock.lock(); _status = st; statusLock.unlock()
    return out
  }

  /// The scene of the latest frame. Render thread only (scripted hands and tests read it between frames).
  public var currentScene: PaletteScene? { scene }

  // MARK: PaletteDrawSource

  public func paletteDrawData() -> PaletteDrawData? {
    guard let scene else { return nil }
    var data = PaletteDrawData(scene: scene, surface: surface.read().texture, motion: motionFrame)
    data.labels = labelQuads
    return data
  }
}
