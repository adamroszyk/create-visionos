// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// When each stroke of a letter appears in its timed replay (plan C2.1). Strokes are ordered by their first
// control point's `timestampMs` (sketch time, as Tilt Brush records it), pauses longer than 1.5 s are cut to
// 1.5 s (a painter who stopped for coffee should not make the reader wait), and the whole is scaled to last 8 to
// 30 s: a quick doodle plays slower (at most 4x) and a long session faster. A file whose strokes carry no
// timestamps plays them in file order, evenly spaced. Pure maths; the renderer's `SketchReveal` plays it.

import Foundation
import TiltFormat

public struct ReplaySchedule: Equatable, Sendable {
  public static let maxGapMs: Double = 1500
  public static let minDuration: Double = 8
  public static let maxDuration: Double = 30
  /// The most a short sketch is slowed down.
  public static let maxStretch: Double = 4
  /// Seconds per stroke when the file has no timing (before clamping to 8-30 s).
  public static let untimedSpacing: Double = 0.25

  /// Seconds after the replay starts at which each stroke appears, in input order.
  public let startTimes: [Double]
  /// When the last stroke appears.
  public let duration: Double

  /// `headTimestampsMs[i]` is stroke `i`'s first control-point time (nil for a stroke with no control points, which
  /// then appears with the stroke before it in file order).
  public init(headTimestampsMs: [UInt32?]) {
    let n = headTimestampsMs.count
    guard n > 1 else {
      startTimes = Array(repeating: 0, count: n)
      duration = 0
      return
    }
    // Fill missing times from the previous stroke in file order (or the next known one at the start).
    var times = [Double](repeating: 0, count: n)
    var last = headTimestampsMs.compactMap { $0 }.first.map(Double.init) ?? 0
    for i in 0 ..< n {
      if let t = headTimestampsMs[i] { last = Double(t) }
      times[i] = last
    }
    // Stable sort by time; walk it accumulating compressed gaps.
    let order = (0 ..< n).sorted { times[$0] != times[$1] ? times[$0] < times[$1] : $0 < $1 }
    var compressed = [Double](repeating: 0, count: n)
    var clock = 0.0
    for k in 1 ..< n {
      let gap = times[order[k]] - times[order[k - 1]]
      clock += min(max(gap, 0), Self.maxGapMs)
      compressed[order[k]] = clock
    }
    let span = clock / 1000
    if span <= 0 {
      // No usable timing: file order, evenly spaced.
      let total = min(max(Double(n - 1) * Self.untimedSpacing, Self.minDuration), Self.maxDuration)
      startTimes = (0 ..< n).map { Double($0) / Double(n - 1) * total }
      duration = total
      return
    }
    let target = min(max(span, Self.minDuration), Self.maxDuration)
    let scale = min(target / span, Self.maxStretch)
    startTimes = compressed.map { $0 / 1000 * scale }
    duration = span * scale
  }

  public init(strokes: [StrokeRecord]) {
    self.init(headTimestampsMs: strokes.map { $0.controlPoints.first?.timestampMs })
  }

  /// The same times, made non-decreasing in input order: what a reveal that adds strokes in file order can play
  /// (a stroke out of order waits for the ones before it in the file).
  public var monotoneStartTimes: [Double] {
    var out = startTimes
    for i in out.indices.dropFirst() { out[i] = max(out[i], out[i - 1]) }
    return out
  }
}
