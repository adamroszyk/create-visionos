// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// One Euro filter (Casiez, Roussel, Vogel, CHI 2012): an adaptive low-pass filter that
// removes jitter at low speeds while keeping latency low at high speeds. We use it on the
// bare-hand brush tip, where ARKit joint noise is visible on thin brushes.

import simd
import PlumeMath

public struct OneEuroParameters: Sendable, Equatable {
  /// Cutoff frequency (Hz) at zero speed. Lower = smoother when slow.
  public var minCutoff: Float
  /// Speed coefficient. Higher = less lag when fast.
  public var beta: Float
  /// Cutoff for the derivative estimate (Hz).
  public var derivativeCutoff: Float

  public init(minCutoff: Float = 1.0, beta: Float = 0.007, derivativeCutoff: Float = 1.0) {
    self.minCutoff = minCutoff
    self.beta = beta
    self.derivativeCutoff = derivativeCutoff
  }

  /// Tuned starting points for positions in meters (speed in m/s); final values come from
  /// device spike SPK-01 (see roadmap). At 1 m/s the hand preset has a ~12 Hz cutoff
  /// (about 1.5 cm lag at 90 Hz); when nearly still it drops to ~2 Hz to hide joint jitter.
  public static let brushTipHands = OneEuroParameters(minCutoff: 1.7, beta: 10, derivativeCutoff: 1.0)
  public static let brushTipAccessory = OneEuroParameters(minCutoff: 4.0, beta: 20, derivativeCutoff: 1.0)
  public static let grabPoint = OneEuroParameters(minCutoff: 1.0, beta: 5, derivativeCutoff: 1.0)
}

@inlinable func smoothingAlpha(cutoff: Float, dt: Float) -> Float {
  let tau = 1 / (2 * Float.pi * cutoff)
  return 1 / (1 + tau / dt)
}

/// One Euro filter for a vector of any SIMD width (positions use SIMD3).
public struct OneEuroFilter<V: SIMD>: Sendable where V.Scalar == Float {
  public var parameters: OneEuroParameters
  private var lastValue: V?
  private var lastDerivative = V()
  private var lastTime: Double = 0

  public init(_ parameters: OneEuroParameters = .init()) { self.parameters = parameters }

  public mutating func reset() { lastValue = nil; lastDerivative = V() }

  /// Filters `value` sampled at `time` (seconds, monotonically increasing).
  public mutating func filter(_ value: V, time: Double) -> V {
    guard let prev = lastValue else {
      lastValue = value
      lastTime = time
      return value
    }
    let dt = Float(max(time - lastTime, 1e-4))
    lastTime = time
    let rawDerivative = (value - prev) / dt
    let aD = smoothingAlpha(cutoff: parameters.derivativeCutoff, dt: dt)
    let d = lastDerivative + (rawDerivative - lastDerivative) * aD
    lastDerivative = d
    var speed: Float = 0
    for i in 0 ..< V.scalarCount { speed += d[i] * d[i] }
    speed = speed.squareRoot()
    let cutoff = parameters.minCutoff + parameters.beta * speed
    let a = smoothingAlpha(cutoff: cutoff, dt: dt)
    let v = prev + (value - prev) * a
    lastValue = v
    return v
  }
}

/// One Euro filter for orientations: filters on the 4D quaternion in a consistent
/// hemisphere and renormalizes.
public struct OneEuroRotationFilter: Sendable {
  private var inner: OneEuroFilter<SIMD4<Float>>
  private var last: Quat?

  public init(_ parameters: OneEuroParameters = .init()) { inner = OneEuroFilter(parameters) }

  public mutating func reset() { inner.reset(); last = nil }

  public mutating func filter(_ q: Quat, time: Double) -> Quat {
    var v = q.vector
    if let l = last, simd_dot(l.vector, v) < 0 { v = -v }
    let f = inner.filter(v, time: time)
    let out = Quat(vector: simd_normalize(f))
    last = out
    return out
  }
}
