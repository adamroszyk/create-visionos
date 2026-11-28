// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// Platform-neutral hand model. The app's ARKit adapter (App/Plume/Input/ARKitHandSource.swift)
// converts `HandAnchor` skeletons into `HandPose` values in *world* space (visionOS
// right-handed, meters). Everything in this file is testable without a device.

import simd
import PlumeMath

public enum Chirality: String, Sendable, Codable, CaseIterable {
  case left, right
  public var opposite: Chirality { self == .left ? .right : .left }
}

/// The subset of ARKit's hand skeleton joints that Plume uses.
public enum HandJoint: Int, Sendable, CaseIterable {
  case wrist
  case thumbKnuckle, thumbIntermediateBase, thumbIntermediateTip, thumbTip
  case indexMetacarpal, indexKnuckle, indexIntermediateBase, indexIntermediateTip, indexTip
  case middleMetacarpal, middleKnuckle, middleIntermediateBase, middleIntermediateTip, middleTip
  case ringMetacarpal, ringKnuckle, ringIntermediateBase, ringIntermediateTip, ringTip
  case littleMetacarpal, littleKnuckle, littleIntermediateBase, littleIntermediateTip, littleTip
  case forearmWrist, forearmArm
}

public struct HandPose: Sendable {
  public var chirality: Chirality
  /// True when ARKit reports the hand anchor as tracked.
  public var isTracked: Bool
  /// World-space joint positions (meters). Missing joints are nil.
  public var joints: [HandJoint: Vec3]
  /// World-space orientation of the wrist joint, when available.
  public var wristOrientation: Quat?
  /// Per-joint tracked flags as reported by ARKit (absent = untracked).
  public var trackedJoints: Set<HandJoint>

  public init(chirality: Chirality, isTracked: Bool, joints: [HandJoint: Vec3],
              wristOrientation: Quat? = nil, trackedJoints: Set<HandJoint>? = nil) {
    self.chirality = chirality
    self.isTracked = isTracked
    self.joints = joints
    self.wristOrientation = wristOrientation
    self.trackedJoints = trackedJoints ?? Set(joints.keys)
  }

  public subscript(_ j: HandJoint) -> Vec3? { trackedJoints.contains(j) ? joints[j] : nil }

  /// Approximate palm center: average of wrist and the index/middle/ring/little knuckles.
  public var palmCenter: Vec3? {
    let ids: [HandJoint] = [.wrist, .indexKnuckle, .middleKnuckle, .ringKnuckle, .littleKnuckle]
    let pts = ids.compactMap { self[$0] }
    guard pts.count >= 3 else { return nil }
    return pts.reduce(.zero, +) / Float(pts.count)
  }

  /// Hand size proxy: wrist to middle knuckle (about 8-10 cm on adults).
  public var palmLength: Float? {
    guard let w = self[.wrist], let m = self[.middleKnuckle] else { return nil }
    return simd_distance(w, m)
  }

  /// Thumb tip to index tip distance (meters).
  public var pinchDistance: Float? {
    guard let t = self[.thumbTip], let i = self[.indexTip] else { return nil }
    return simd_distance(t, i)
  }

  /// Thumb tip to middle tip distance (meters), used for the secondary "middle pinch".
  public var middlePinchDistance: Float? {
    guard let t = self[.thumbTip], let m = self[.middleTip] else { return nil }
    return simd_distance(t, m)
  }

  /// Curl of middle, ring and little fingers in [0, 1]: 0 = extended, 1 = fully curled.
  /// Measured as fingertip-to-palm distance relative to palm length.
  public var curl: Float? {
    guard let palm = palmCenter, let len = palmLength, len > 0.02 else { return nil }
    let tips: [HandJoint] = [.middleTip, .ringTip, .littleTip]
    let ds = tips.compactMap { self[$0] }.map { simd_distance($0, palm) / len }
    guard ds.count == 3 else { return nil }
    // Palm center sits near the knuckles, so extended tips are about 1.0-1.2 palm lengths
    // away and curled tips about 0.3-0.5. Calibrate on device (spike SPK-01).
    let avg = ds.reduce(0, +) / 3
    return Mathf.clamp01((1.1 - avg) / (1.1 - 0.5))
  }
}
