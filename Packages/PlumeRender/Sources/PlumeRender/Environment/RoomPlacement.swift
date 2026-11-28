// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// Placing an environment's room in the real room (`SketchPlacement.roomInFrontOfUser`).
//
// Tilt Brush environments are laid out around the "room origin" on the floor: the Dress Form stands
// 5 dm (0.5 m) along the room's +Z axis, the user is expected to stand at the origin looking along +Z.
// Over passthrough that origin is wherever the immersive space opened, which may be somewhere awkward
// (a desk, a wall). This anchors the room origin on the floor in front of the user instead, with +Z
// along the user's horizontal facing direction, so the props are `propDistance` metres ahead.

import Foundation
import simd
import PlumeMath

extension SketchPlacement {
  /// Distance of the props from the room origin along +Z (TB room z = 5 dm).
  static let environmentPropOffset: Float = 0.5

  /// `worldFromTbRoom` for `.roomInFrontOfUser`. `head` is the device pose in world space; the floor is at
  /// world y = `floorY` (0 when the immersive-space origin is on the floor; see `EnvironmentFloor`).
  static func worldFromRoomInFrontOfUser(head: simd_float4x4, propDistance: Float, floorY: Float = 0) -> simd_float4x4 {
    var fwd = -SIMD3<Float>(head.columns.2.x, 0, head.columns.2.z)
    fwd = simd_length(fwd) < 1e-3 ? SIMD3(0, 0, -1) : simd_normalize(fwd)
    let headFloor = SIMD3<Float>(head.columns.3.x, floorY, head.columns.3.z)
    let origin = headFloor + fwd * (propDistance - environmentPropOffset)
    // Rotation about +Y that takes the room's +Z (world -Z before the reflection) onto `fwd`.
    let yaw = atan2(-fwd.x, -fwd.z)
    return RenderEngine.translation(origin) * simd_float4x4(simd_quatf(angle: yaw, axis: SIMD3(0, 1, 0)))
      * AxisConvention.unityToRealityKit * RenderEngine.scale(0.1)
  }
}
