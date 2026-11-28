// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// A painting that draws itself in. A sketch is saved in the order it was painted, so adding its strokes to the
// scene over a second or two replays the painting being made, instead of the whole thing popping into the room at
// once. The engine already streams loaded strokes in file order (a budget per frame); this paces that stream by
// time. Pure maths: the engine asks how many strokes should exist `now`.

import Foundation

struct SketchReveal: Equatable {
  /// Strokes the reveal covers, and where in the engine's pending list they start.
  let total: Int
  let base: Int
  let duration: Double
  /// Frame time the reveal began (set by the first `target(now:)`: the clock starts when the painting is placed in
  /// the room, not while the headset is still finding the floor).
  private(set) var startedAt: Double?

  /// Timed mode (a letter's replay, `StudioKit.ReplaySchedule`): seconds after the start at which each waiting
  /// stroke appears, in pending order, made non-decreasing. Nil: the eased count-based draw-in.
  private(set) var times: [Double]?

  init(total: Int, base: Int = 0, duration: Double? = nil) {
    self.total = max(total, 0)
    self.base = base
    self.duration = duration ?? Self.duration(forStrokes: total)
    self.times = nil
  }

  /// Timed mode: stroke `i` of the waiting strokes appears `times[i]` seconds after the start. Strokes past the
  /// end of `times` appear with the last one; out-of-order times wait for the strokes before them.
  init(times: [Double], total: Int, base: Int = 0) {
    self.total = max(total, 0)
    self.base = base
    var t = Array(times.prefix(self.total))
    var latest = 0.0
    for i in t.indices {
      latest = max(latest, t[i].isFinite ? t[i] : latest)
      t[i] = latest
    }
    while t.count < self.total { t.append(latest) }
    self.times = t
    self.duration = latest
  }

  /// How long a sketch of `strokes` takes to draw in: a few strokes quickly, a big painting no longer than 2.2 s
  /// (long enough to watch, short enough never to be a wait).
  static func duration(forStrokes strokes: Int) -> Double { min(2.2, 0.7 + 0.01 * Double(max(strokes, 0))) }

  /// Slow start, quick middle, slow finish: the painting settles rather than stops.
  static func progress(_ u: Double) -> Double {
    let x = min(max(u, 0), 1)
    return x * x * (3 - 2 * x)
  }

  /// How many of the strokes exist at `now` (0 at the start, `total` at the end).
  mutating func target(now: Double) -> Int {
    let start = startedAt ?? now
    startedAt = start
    if let times { return Self.count(of: times, atOrBefore: now - start) }
    guard duration > 0 else { return total }
    let n = Int((Self.progress((now - start) / duration) * Double(total)).rounded(.up))
    return min(max(n, 0), total)
  }

  func isComplete(_ target: Int) -> Bool { target >= total }

  /// How many of the sorted `times` are <= `elapsed` (binary search).
  static func count(of times: [Double], atOrBefore elapsed: Double) -> Int {
    var lo = 0, hi = times.count
    while lo < hi {
      let mid = (lo + hi) / 2
      if times[mid] <= elapsed { lo = mid + 1 } else { hi = mid }
    }
    return lo
  }
}
