// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// Synthetic hands (input-ui-tools-spec 5.7): a canonical skeleton built from a wrist pose
// and finger curl/pinch, plus timed 90 Hz sequences. Used by unit tests and by PlumeLab's
// SimulatedHandsSource (mouse/keyboard driven hands on the Mac).

import Foundation
import simd
import PlumeMath
import PlumeInput

public enum HandFixtures {
  /// A hand frame in world space: `along` = wrist -> fingers, `lateral` = toward the thumb.
  public struct Frame: Sendable {
    public var wrist: Vec3
    public var along: Vec3
    public var lateral: Vec3
    public init(wrist: Vec3, along: Vec3, lateral: Vec3) {
      self.wrist = wrist
      self.along = simd_normalize(along)
      var l = lateral - simd_dot(lateral, self.along) * self.along
      if simd_length_squared(l) < 1e-8 { l = Vec3(0, 1, 0) }
      self.lateral = simd_normalize(l)
    }
  }

  /// Canonical 27-joint-ish skeleton (only the joints Plume uses are filled).
  public static func canonical(_ chirality: Chirality, frame f: Frame, curl: Float = 0, pinch: Bool = false,
                               tracked: Bool = true) -> HandPose {
    let n0 = simd_normalize(simd_cross(f.along, f.lateral))
    let palm = chirality == .left ? n0 : -n0
    var j: [HandJoint: Vec3] = [:]
    let w = f.wrist
    j[.wrist] = w
    j[.forearmWrist] = w
    j[.forearmArm] = w - f.along * 0.20
    let knuckles: [(HandJoint, Float, Float)] = [
      (.indexKnuckle, 0.090, 0.020), (.middleKnuckle, 0.095, 0.0),
      (.ringKnuckle, 0.090, -0.020), (.littleKnuckle, 0.080, -0.040),
    ]
    for (joint, a, l) in knuckles { j[joint] = w + f.along * a + f.lateral * l }
    func tip(_ k: HandJoint, length: Float) -> Vec3 {
      let base = j[k]!
      let extended = base + f.along * length
      let curled: Vec3 = base + palm * 0.030 - f.along * 0.030
      let k: Float = 1 - curl
      return extended * k + curled * curl
    }
    j[.indexTip] = tip(.indexKnuckle, length: 0.075)
    j[.middleTip] = tip(.middleKnuckle, length: 0.080)
    j[.ringTip] = tip(.ringKnuckle, length: 0.075)
    j[.littleTip] = tip(.littleKnuckle, length: 0.060)
    j[.thumbKnuckle] = w + f.along * 0.030 + f.lateral * 0.030
    if pinch {
      j[.thumbTip] = j[.indexTip]! + palm * 0.004
    } else {
      let a: Vec3 = f.along * 0.070
      let l: Vec3 = f.lateral * 0.065
      let n: Vec3 = palm * 0.020
      j[.thumbTip] = w + a + l + n
    }
    return HandPose(chirality: chirality, isTracked: tracked, joints: j)
  }

  /// Standard seated head: 1.2 m high at the origin looking down -Z.
  public static let head = HeadPose(position: Vec3(0, 1.2, 0), forward: Vec3(0, -0.25, -1))

  /// Left (non-dominant) hand raised in front of the chest, palm sideways, thumb up.
  public static func raisedLeft(offset: Vec3 = .zero) -> Frame {
    Frame(wrist: Vec3(-0.12, 1.0, -0.32) + offset, along: Vec3(0.25, 0.15, -1), lateral: Vec3(0, 1, 0))
  }

  /// Left hand lowered at the hip.
  public static func loweredLeft() -> Frame {
    Frame(wrist: Vec3(-0.25, 0.45, -0.05), along: Vec3(0, -1, -0.2), lateral: Vec3(0, 0, -1))
  }

  /// Interpolated frames between two hand frames over `duration` at `hz`.
  public static func sequence(from a: Frame, to b: Frame, duration: Double, hz: Double = 90,
                              start: Double = 0) -> [(time: Double, frame: Frame)] {
    let n = max(Int(duration * hz), 1)
    return (0 ... n).map { i in
      let t = Float(i) / Float(n)
      let f = Frame(wrist: Vec3.lerp(a.wrist, b.wrist, t),
                    along: simd_normalize(Vec3.lerp(a.along, b.along, t)),
                    lateral: simd_normalize(Vec3.lerp(a.lateral, b.lateral, t)))
      return (start + Double(i) / hz, f)
    }
  }

  /// Rotates a frame's palm toward +Y (palm-up) by `amount` (0...1).
  public static func palmUp(_ f: Frame, chirality: Chirality, amount: Float) -> Frame {
    let n0 = simd_normalize(simd_cross(f.along, f.lateral))
    let palm = chirality == .left ? n0 : -n0
    let q = simd_quatf(from: palm, to: Vec3(0, 1, 0))
    let full = simd_slerp(simd_quatf(angle: 0, axis: Vec3(0, 1, 0)), q, amount)
    return Frame(wrist: f.wrist, along: full.act(f.along), lateral: full.act(f.lateral))
  }
}
