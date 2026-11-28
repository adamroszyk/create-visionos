// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// Scripted hands for the simulator (it has no hand tracking): `-PlumeDemoHands YES` replaces ARKit's hands with a
// left hand held up beside the head (the palette appears) and a right index fingertip that, relative to the head,
// rests aside, then moves to a palette control, hovers it, pinches and releases (a click). With `-PlumeDemoControl N`
// (a control id of the palette layout, default 10) it shows the whole chain on the simulator: the palette drawn by the
// real renderer, the highlight, the press, and the action reaching the app model. Not used on the headset.

import Foundation
import PlumeInput
import PlumeMath
import PlumeRender
import PlumeUI
import simd

nonisolated final class DemoHands: HandSource, @unchecked Sendable {
  static let argument = "PlumeDemoHands"
  static let controlArgument = "PlumeDemoControl"

  private let tracking: ARKitTracking
  private let scene: @Sendable () -> PaletteScene?
  private let control: Int
  private var start: TimeInterval?

  /// nil unless the launch argument asked for it.
  @MainActor
  static func make(tracking: ARKitTracking, session: RenderSession) -> DemoHands? {
    guard UserDefaults.standard.bool(forKey: argument) else { return nil }
    let control = UserDefaults.standard.object(forKey: controlArgument) as? Int ?? 10
    return DemoHands(tracking: tracking, control: control) { [weak session] in session?.handPalette?.currentScene }
  }

  init(tracking: ARKitTracking, control: Int, scene: @escaping @Sendable () -> PaletteScene?) {
    self.tracking = tracking
    self.control = control
    self.scene = scene
  }

  func poses(at time: TimeInterval) -> HandPoses {
    guard let head = tracking.deviceAnchor(at: time)?.originFromAnchorTransform else { return HandPoses() }
    let t0 = start ?? time
    start = t0
    let t = Float(time - t0)

    // The head's yaw frame: where the user faces.
    let pos = Vec3(head.columns.3.x, head.columns.3.y, head.columns.3.z)
    var fwd = -Vec3(head.columns.2.x, head.columns.2.y, head.columns.2.z)
    fwd.y = 0
    fwd = simd_length(fwd) < 1e-3 ? Vec3(0, 0, -1) : simd_normalize(fwd)
    let up = Vec3(0, 1, 0)
    let right = simd_normalize(simd_cross(fwd, up))
    func at(_ r: Float, _ u: Float, _ f: Float) -> Vec3 { pos + right * r + up * u + fwd * f }

    // Left hand: raised, palm sideways, thumb up (HandFixtures.raisedLeft, in the head's frame).
    let left = HandFixtures.canonical(.left, frame: HandFixtures.Frame(
      wrist: at(-0.12, -0.2, 0.32), along: right * 0.25 + up * 0.15 + fwd, lateral: up))

    // Right hand: rests aside, then follows the palette control, pinching for half a second.
    let rest = at(0.30, -0.25, 0.30)
    var tip = rest
    var pinching = false
    if let scene = scene(), let c = scene.layout.control(control), scene.interactive || scene.alpha > 0.9 {
      let approach = min(max((t - 1.5) / 0.8, 0), 1)
      let hover = scene.pose.multiplyPoint(Vec3(c.rect.center.x, c.rect.center.y, 0.03))
      tip = rest + (hover - rest) * approach
      pinching = t >= 3.4 && t <= 3.9
    }
    let along = fwd
    let lateral = up
    let wrist = tip - along * 0.165 - lateral * 0.02       // the fixture's index tip sits 2 cm along `lateral`
    let rightHand = HandFixtures.canonical(.right, frame: HandFixtures.Frame(wrist: wrist, along: along, lateral: lateral),
                                           pinch: pinching)
    return HandPoses(left: left, right: rightHand)
  }
}
