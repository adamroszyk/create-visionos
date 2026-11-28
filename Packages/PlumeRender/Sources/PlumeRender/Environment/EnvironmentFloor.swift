// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// Where the floor is, so an environment's stage and props stand on it.
//
// Tilt Brush environments are laid out on a floor at the room origin. The visionOS immersive-space
// origin is normally on the floor, but that is not something the renderer may assume: the simulator puts
// it at head height, and a user can recentre. So the floor is *measured* when ARKit knows it (plane
// detection on the headset) and *estimated* from the eye height otherwise.

import Foundation
import simd

struct EnvironmentFloor: Equatable {
  /// A typical standing eye height, used when the origin turns out to be at head height.
  static let standingEyeHeight: Float = 1.6
  /// Eyes at least this far above the origin mean the origin is on or near the floor.
  static let originOnFloorThreshold: Float = 0.8

  /// World y of the floor from plane detection, nil until ARKit has found one.
  private(set) var measured: Float?
  /// World y of the eyes (mean of the views), nil before the first frame.
  private(set) var eyeY: Float?

  mutating func observe(measured: Float?, eyeY: Float?) {
    if let measured { self.measured = measured }
    if let eyeY { self.eyeY = eyeY }
  }

  var isMeasured: Bool { measured != nil }

  /// World y of the floor.
  var y: Float {
    if let measured { return measured }
    guard let eyeY else { return 0 }
    // Head 0.8 m or more above the origin: the origin is on the floor. Otherwise it is at head height
    // (the simulator, a seated recentre) and the floor is a standing eye height below the eyes.
    return eyeY >= Self.originOnFloorThreshold ? 0 : eyeY - Self.standingEyeHeight
  }

  /// True when `applied` (the floor height a room was placed at) is off by more than a few centimetres.
  func differs(from applied: Float) -> Bool { abs(y - applied) > 0.03 }
}

extension EnvironmentFloor {
  /// Mean world position of the eyes of a frame's views (nil without views).
  static func meanEyeY(_ views: [RenderView]) -> Float? {
    guard !views.isEmpty else { return nil }
    return views.map { $0.eyeWorld.y }.reduce(0, +) / Float(views.count)
  }

  /// The pose of the point between the eyes (looking along the first view's direction): stands in for the
  /// device anchor where there is none (the simulator).
  static func centerEyePose(_ views: [RenderView]) -> simd_float4x4? {
    guard let first = views.first else { return nil }
    var pose = first.viewFromWorld.inverse
    let mean = views.map(\.eyeWorld).reduce(SIMD3<Float>.zero, +) / Float(views.count)
    pose.columns.3 = SIMD4(mean, 1)
    return pose
  }
}
