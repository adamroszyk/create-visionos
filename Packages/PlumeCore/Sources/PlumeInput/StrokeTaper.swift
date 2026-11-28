// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// Ink taper: a stroke that eases in and flicks out, like a brush that touches the page and lifts off it, instead of
// starting and stopping at full width like a machine. A bare hand has no pressure, so the taper stands in for it:
// the first centimetres of hand travel ramp the pressure from `inPressure` up to 1, and the last centimetres of the
// finished stroke ramp it back down. Distances are hand travel in metres, so a stroke feels the same whatever the
// canvas scale or zoom. Pure maths; `StrokeController` applies it.
//
// A tap that goes nowhere is a dab, not a stroke: it keeps full pressure, so stippling still leaves full-size dots. A
// dab is a stroke shorter than `dabLength`, or a quick one (under `dabDuration`) that is not much longer: closing the
// fingers moves the pinch point, so even a tap travels a centimetre or two.

import Foundation

public struct StrokeTaper: Sendable, Equatable {
  /// Hand travel (m) over which the start ramps up to full pressure.
  public var inLength: Float
  /// Hand travel (m), measured back from the end, over which the finished stroke ramps down.
  public var outLength: Float
  /// Pressure factor at the very start / the very end (1 = no taper).
  public var inPressure: Float
  public var outPressure: Float
  /// Strokes shorter than this (m of travel) are dabs and are never tapered.
  public var dabLength: Float
  /// A stroke that lasts less than this (s) is a dab too, unless it travelled more than 2.5 times `dabLength`.
  public var dabDuration: Double

  public init(inLength: Float, outLength: Float, inPressure: Float, outPressure: Float, dabLength: Float = 0.02,
              dabDuration: Double = 0.25) {
    self.inLength = inLength
    self.outLength = outLength
    self.inPressure = inPressure
    self.outPressure = outPressure
    self.dabLength = dabLength
    self.dabDuration = dabDuration
  }

  /// Whether a stroke of `length` metres lasting `duration` seconds is a dab (a tap), not a stroke.
  public func isDab(length: Float, duration: Double) -> Bool {
    length < dabLength || (duration < dabDuration && length < dabLength * 2.5)
  }

  /// Constant width, the Tilt Brush behaviour.
  public static let off = StrokeTaper(inLength: 0, outLength: 0, inPressure: 1, outPressure: 1)
  /// The default for Plume's own strokes: a quick ease in over 1.4 cm and a tail over 2 cm. Starting points to tune
  /// by hand on the headset.
  public static let soft = StrokeTaper(inLength: 0.014, outLength: 0.020, inPressure: 0.45, outPressure: 0.30)

  public var isOff: Bool { (inLength <= 0 || inPressure >= 1) && (outLength <= 0 || outPressure >= 1) }

  private static func smoothstep(_ t: Float) -> Float {
    let x = min(max(t, 0), 1)
    return x * x * (3 - 2 * x)
  }

  /// Pressure factor `d` metres into a stroke (live: the length of the stroke is not known yet). `ramp` overrides
  /// `inLength`, for a short stroke whose ramp had to shrink.
  public func startFactor(travelled d: Float, ramp: Float? = nil) -> Float {
    let r = ramp ?? inLength
    guard r > 0, inPressure < 1 else { return 1 }
    return inPressure + (1 - inPressure) * Self.smoothstep(d / r)
  }

  /// Pressure factor `d` metres before the end of a finished stroke.
  public func endFactor(fromEnd d: Float, ramp: Float? = nil) -> Float {
    let r = ramp ?? outLength
    guard r > 0, outPressure < 1 else { return 1 }
    return outPressure + (1 - outPressure) * Self.smoothstep(d / r)
  }

  /// The factor for each point of a finished stroke, given each point's cumulative path length (m, first is 0) and
  /// how long the stroke lasted (s). `start` and `end` choose which ends taper (the pieces of a stroke that was split
  /// at the vertex limit taper at the outer ends only). A dab gets 1 everywhere; on a short stroke the ramps shrink so
  /// they never overlap by more than a little.
  public func factors(forCumulativeDistances d: [Float], duration: Double = .infinity, start: Bool = true,
                      end: Bool = true) -> [Float] {
    guard let total = d.last, !isOff, !isDab(length: total, duration: duration) else {
      return [Float](repeating: 1, count: d.count)
    }
    let inRamp = min(inLength, 0.45 * total), outRamp = min(outLength, 0.45 * total)
    return d.map { here in
      (start ? startFactor(travelled: here, ramp: inRamp) : 1) * (end ? endFactor(fromEnd: total - here, ramp: outRamp) : 1)
    }
  }
}
