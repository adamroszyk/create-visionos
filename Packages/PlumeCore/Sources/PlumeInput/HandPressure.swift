// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// Pressure for a bare hand (input-ui-tools-spec 2.4). Tilt Brush's pressure is the trigger
// ratio, which a hand does not have; the default is a constant 1 and the optional speed mode
// thins fast strokes. The curve and the smoothing time are untuned starting points (SPK-01).

import Foundation
import simd
import PlumeMath

public enum HandPressure {
  /// Speed (m/s) at which the speed mode starts thinning, and at which it is fully thinned.
  public static let speedThinStart: Float = 0.15
  public static let speedThinEnd: Float = 1.2
  /// Pressure at and above `speedThinEnd`: `1 - 0.6`.
  public static let minimumSpeedPressure: Float = 0.4
  /// Time constant of the speed smoothing, seconds.
  public static let speedSmoothingTime: Double = 0.05

  /// `p = 1 - 0.6 * smoothstep(0.15, 1.2, speed)`.
  public static func speedPressure(speed: Float) -> Float {
    let t = Mathf.inverseLerp(speedThinStart, speedThinEnd, speed)
    return 1 - (1 - minimumSpeedPressure) * Mathf.smoothStep(0, 1, t)
  }
}

/// Smooths the tip speed from successive samples and turns it into pressure.
public struct SpeedPressureTracker: Sendable {
  private var last: (position: Vec3, time: Double)?
  public private(set) var speed: Float = 0

  public init() {}

  public mutating func reset() {
    last = nil
    speed = 0
  }

  /// Feed the tip position (metres) at `time` (seconds); returns the pressure for this sample.
  public mutating func update(position: Vec3, time: Double) -> Float {
    if let l = last, time > l.time {
      let dt = time - l.time
      let instant = Float(Double(simd_distance(position, l.position)) / dt)
      let alpha = Float(1 - exp(-dt / HandPressure.speedSmoothingTime))
      speed += (instant - speed) * alpha
    }
    last = (position, time)
    return HandPressure.speedPressure(speed: speed)
  }
}
