// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// Where the painting is in the room right now, for "Pin to room" (feature 2): the render thread publishes the canvas
// frame it drew with (placement times zoom) every frame, and counts the two-fist grabs that ended, so the app can
// re-pin a pinned sketch after the hands moved it. Read from any thread.

import Foundation
import simd

public final class PlacementProbe: @unchecked Sendable {
  public struct Snapshot: Sendable, Equatable {
    /// World from canvas (visionOS metres from Tilt Brush decimetres): placement times zoom.
    public var worldFromCanvas = matrix_identity_float4x4
    /// The zoom part of it (room from canvas): `worldFromCanvas = worldFromTbRoom * zoomView`.
    public var zoomView = matrix_identity_float4x4
    /// The sketch has been placed (a head pose arrived).
    public var placed = false
    /// Two fists hold the painting this frame.
    public var grabbing = false
    /// How many grabs have ended since the engine started.
    public var grabsEnded = 0
    public init() {}
  }

  private let lock = NSLock()
  private var _snapshot = Snapshot()

  public init() {}

  public var snapshot: Snapshot { lock.lock(); defer { lock.unlock() }; return _snapshot }

  /// Render thread, once per frame.
  func publish(worldFromTbRoom: simd_float4x4, zoomView: simd_float4x4, placed: Bool, grabbing: Bool) {
    lock.lock()
    if _snapshot.grabbing, !grabbing { _snapshot.grabsEnded += 1 }
    _snapshot.worldFromCanvas = worldFromTbRoom * zoomView
    _snapshot.zoomView = zoomView
    _snapshot.placed = placed
    _snapshot.grabbing = grabbing
    lock.unlock()
  }
}
