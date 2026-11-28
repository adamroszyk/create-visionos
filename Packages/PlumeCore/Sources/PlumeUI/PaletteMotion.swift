// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// How the hand palette moves. The palette logic (PaletteSystem) says what is true this frame: hovered, pressed,
// visible. A panel that snaps between those states feels like a debug overlay; one that eases between them feels
// like a product. This turns the instantaneous scene into smooth values: a spring for the panel itself (it rises and
// settles into place with a hair of overshoot, and sinks away when it hides), eased hover glows, a springy press
// that pops back on release, and an accent colour that follows the brush colour. Pure and deterministic: the
// renderer steps it once per frame with the frame time, tests step it with a fake clock.

import Foundation
import simd
import PlumeMath

/// The palette accent: the highlight colour of a pressed control. It follows the brush colour so the UI you hold
/// echoes the paint you hold; greys and blacks (no hue to follow) keep the default blue.
public enum PaletteAccent {
  /// The default accent (sRGB): the blue the palette always used.
  public static let fallback = SIMD3<Float>(0.40, 0.68, 1.0)
  /// Brightest accent luminance: a pale yellow at full value would wash the white icon laid over it out.
  public static let maxLuminance: Float = 0.75

  /// The accent for a brush colour given as hue, saturation, value (`PaletteScene.hsv`).
  public static func color(forBrushHSV hsv: SIMD3<Float>) -> SIMD3<Float> {
    guard hsv.y >= 0.2, hsv.z >= 0.2 else { return fallback }
    var c = PaletteColor.rgb(fromHSV: SIMD3(hsv.x, min(max(hsv.y, 0.45), 0.85), 1))
    let luminance = 0.2126 * c.x + 0.7152 * c.y + 0.0722 * c.z
    if luminance > maxLuminance { c *= maxLuminance / luminance }
    return c
  }
}

/// The motion state of one frame, in the units the renderer draws.
public struct PaletteMotionFrame: Sendable, Equatable {
  /// Scale of the whole panel about its centre: 0.88 while it is away, 1 at rest, a hair over 1 as it settles.
  public var scale: Float = 1
  /// Rise (m, panel-local up): the panel starts a little low and floats up into place.
  public var lift: Float = 0
  /// Per control id, 0...1: how strongly the hover glow shows.
  public var hover: [Int: Float] = [:]
  /// Per control id, 0...1.25: the press highlight (overshoots on release).
  public var press: [Int: Float] = [:]
  /// Pressed-control colour (sRGB).
  public var accent: SIMD3<Float> = PaletteAccent.fallback

  public init() {}

  /// Nothing moving: full size, no glows.
  public static let rest = PaletteMotionFrame()

  public func hoverAmount(_ id: Int) -> Float { hover[id] ?? 0 }
  public func pressAmount(_ id: Int) -> Float { press[id] ?? 0 }

  /// A scene read without any easing: the hovered control glows fully, the pressed one is fully pressed. What the
  /// renderer draws when no motion is supplied (tests, the `--palette` still).
  public static func instant(for scene: PaletteScene) -> PaletteMotionFrame {
    var f = PaletteMotionFrame()
    if let h = scene.hover { f.hover[h] = 1 }
    if let p = scene.pressed { f.press[p] = 1 }
    f.accent = PaletteAccent.color(forBrushHSV: scene.hsv)
    return f
  }
}

public struct PaletteMotion: Sendable {
  // Tuning. Starting points, picked by feel and tested for stability, not measured: the numbers are all here.
  /// The panel's presence spring: frequency (Hz) and damping ratio (0.62 overshoots by about 8 percent).
  static let presenceFrequency: Float = 3.4
  static let presenceDamping: Float = 0.62
  /// Panel scale at presence 0, and the rise at presence 0 (m).
  static let awayScale: Float = 0.88
  static let awayLift: Float = 0.016
  /// Hover glow time constants (s): quick in, slower out.
  static let hoverIn: Float = 0.045
  static let hoverOut: Float = 0.14
  /// The press spring: a firm, slightly bouncy release.
  static let pressFrequency: Float = 6.5
  static let pressDamping: Float = 0.5
  /// How fast the accent follows a colour change (s).
  static let accentTau: Float = 0.15
  /// Longest step taken at once (a stalled frame must not fling the springs).
  static let maxStep: Double = 0.05

  private struct Spring: Sendable {
    var x: Float = 0
    var v: Float = 0

    /// Semi-implicit Euler in sub-steps of at most 1/240 s: stable for every frequency used here.
    mutating func step(to target: Float, frequency: Float, damping: Float, dt: Float) {
      let w = 2 * Float.pi * frequency
      let k = w * w, c = 2 * damping * w
      let n = max(1, Int((dt * 240).rounded(.up)))
      let h = dt / Float(n)
      for _ in 0 ..< n {
        v += (k * (target - x) - c * v) * h
        x += v * h
      }
    }
  }

  private var presence = Spring()
  private var hovers: [Int: Float] = [:]
  private var presses: [Int: Spring] = [:]
  private var accent: SIMD3<Float>?
  private var lastTime: Double?
  private var lastRevision: Int?

  public init() {}

  /// The scene's motion at `time` (seconds, monotonic). `scene` nil means the palette is hidden. With
  /// `reduceMotion` nothing springs: the panel keeps its size, hovers and presses switch at once (the alpha fade
  /// that PaletteSystem already applies stays).
  public mutating func step(scene: PaletteScene?, time: Double, reduceMotion: Bool = false) -> PaletteMotionFrame {
    let dt = Float(min(max(time - (lastTime ?? time), 0), Self.maxStep))
    lastTime = time

    guard let scene, scene.alpha > 0.005 else {
      presence = Spring()
      hovers.removeAll()
      presses.removeAll()
      lastRevision = nil
      return .rest
    }

    // The layout changed under the ids (another tab or page): what glowed there means nothing here.
    if scene.surfaceRevision != lastRevision {
      if lastRevision != nil { hovers.removeAll(); presses.removeAll() }
      lastRevision = scene.surfaceRevision
    }

    var frame = PaletteMotionFrame()

    // Accent follows the brush colour.
    let target = PaletteAccent.color(forBrushHSV: scene.hsv)
    if let a = accent, !reduceMotion {
      accent = a + (target - a) * (1 - exp(-dt / Self.accentTau))
    } else {
      accent = target
    }
    frame.accent = accent ?? target

    if reduceMotion {
      presence = Spring(x: scene.interactive ? 1 : 0, v: 0)
      if let h = scene.hover { frame.hover[h] = 1 }
      if let p = scene.pressed { frame.press[p] = 1 }
      hovers.removeAll()
      presses.removeAll()
      return frame
    }

    // The panel: rises and settles when the palette shows, sinks as it hides.
    // Critically damped on the way out: it sinks away without rebounding.
    presence.step(to: scene.interactive ? 1 : 0, frequency: Self.presenceFrequency,
                  damping: scene.interactive ? Self.presenceDamping : 1, dt: dt)
    let p = min(max(presence.x, 0), 1.15)
    frame.scale = Self.awayScale + (1 - Self.awayScale) * p
    frame.lift = max((1 - p) * Self.awayLift, -0.003)

    // Hover glows ease in and out.
    for id in Set(hovers.keys).union(scene.hover.map { [$0] } ?? []) {
      let on: Float = (scene.hover == id || scene.pressed == id) ? 1 : 0
      let current = hovers[id] ?? 0
      let tau = on > current ? Self.hoverIn : Self.hoverOut
      let next = current + (on - current) * (1 - exp(-dt / tau))
      if on == 0, next < 0.003 { hovers[id] = nil } else { hovers[id] = next }
    }
    for (id, v) in hovers { frame.hover[id] = min(v, 1) }

    // Presses spring in and bounce back out.
    for id in Set(presses.keys).union(scene.pressed.map { [$0] } ?? []) {
      var s = presses[id] ?? Spring()
      let on: Float = scene.pressed == id ? 1 : 0
      s.step(to: on, frequency: Self.pressFrequency, damping: Self.pressDamping, dt: dt)
      if on == 0, abs(s.x) < 0.002, abs(s.v) < 0.02 { presses[id] = nil } else { presses[id] = s }
    }
    for (id, s) in presses where s.x > 0.002 { frame.press[id] = min(s.x, 1.25) }
    return frame
  }
}
