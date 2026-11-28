// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// `plume-render --sounds out.wav`: a 14 second tour of every interface sound, rendered through the real sound engine
// (the same synthesis, the same spatializer) to a stereo WAV you can play on the Mac with headphones. The palette hangs
// on your left, the brush works on your right, so the tour is also a check of the spatialization. The levels are the ones
// the app uses, which were chosen without hearing them: this is how to judge them without a headset.
//
//   plume-render --sounds out.wav [--gain 1.0] [--castle | --craft]  (gain scales the whole file, for a quieter or
//                                       louder preview; --castle plays drawing each Castle piece instead, --craft each
//                                       procedural stroke brush for 1.5 s, in CraftKind order)

import AVFAudio
import BrushKit
import Foundation
import PlumeMath
import PlumeRender
import PlumeUI

func soundDemo(_ rest: [String]) throws {
  var args = rest
  guard !args.isEmpty else { usage() }
  let output = URL(fileURLWithPath: args.removeFirst())
  var gain: Float = 1
  var castle = false
  var craft = false
  while !args.isEmpty {
    switch args.removeFirst() {
    case "--gain": gain = Float(args.isEmpty ? "" : args.removeFirst()) ?? gain
    case "--castle": castle = true
    case "--craft": craft = true
    default: usage()
    }
  }

  let engine = SoundEngine(offline: true)
  guard engine.start() else {
    FileHandle.standardError.write(Data("error: no audio engine on this machine\n".utf8))
    exit(1)
  }
  engine.setListener(position: .zero, forward: Vec3(0, 0, -1))

  // Where things are: the palette 45 cm ahead and 18 cm to the left, the brush 50 cm ahead on the right.
  let panel = Vec3(-0.18, -0.12, -0.45)
  func at(_ dx: Float, _ dy: Float) -> Vec3 { panel + Vec3(dx, dy, 0) }
  let brush = Vec3(0.15, -0.10, -0.50)

  var timeline: [(t: Double, cue: SoundCue)] = [
    (0.00, SoundCue(.paletteShow, at: panel)),
    (0.70, SoundCue(.hover, at: at(-0.05, 0.04))), (0.82, SoundCue(.hover, at: at(0.00, 0.04))), (0.94, SoundCue(.hover, at: at(0.05, 0.04))),
    (1.15, SoundCue(.press, at: at(0.05, 0.04))), (1.22, SoundCue(.brush(index: 3), at: at(0.05, 0.04))),
    (2.00, SoundCue(.hover, at: at(-0.05, 0.00))), (2.10, SoundCue(.press, at: at(-0.05, 0.00))), (2.17, SoundCue(.brush(index: 4), at: at(-0.05, 0.00))),
    (2.90, SoundCue(.press, at: at(0.00, 0.00))), (2.97, SoundCue(.brush(index: 5), at: at(0.00, 0.00))),
    (3.80, SoundCue(.tab, at: panel)),
  ]
  // Dragging along the hue strip: one pass up the scale.
  for i in 0 ..< 9 { timeline.append((4.10 + Double(i) * 0.11, SoundCue(.color(hue: (Float(i) + 0.5) / 9), at: at(0.06, -0.02 + Float(i) * 0.008)))) }
  // The size slider: eight detents on the way up.
  for i in 0 ..< 8 { timeline.append((5.40 + Double(i) * 0.07, SoundCue(.sizeTick(0.2 + Float(i) * 0.1), at: at(-0.02 + Float(i) * 0.008, -0.07)))) }
  timeline += [
    (6.20, SoundCue(.undo, at: at(-0.06, -0.07))), (6.60, SoundCue(.redo, at: at(0.06, -0.07))),
    (7.00, SoundCue(.page(forward: true), at: at(0.06, -0.03))), (7.40, SoundCue(.page(forward: false), at: at(-0.06, -0.03))),
    (7.90, SoundCue(.save, at: panel)),
    (9.00, SoundCue(.paletteHide, at: panel)),
    (9.80, SoundCue(.strokeBegin, at: brush)), (11.20, SoundCue(.strokeEnd, at: brush + Vec3(0.20, 0.05, 0))),
    (12.20, SoundCue(.enter)),
  ]
  if castle { timeline = castleTimeline() }
  if craft { timeline = craftTimeline() }
  timeline.sort { $0.t < $1.t }

  // Render in chunks: play each cue at its time, in between let the engine run.
  var left: [Float] = [], right: [Float] = []
  func append(seconds: Double) {
    guard seconds > 0, let b = engine.renderOffline(seconds: seconds) else { return }
    let n = Int(b.frameLength)
    left += UnsafeBufferPointer(start: b.floatChannelData![0], count: n)
    right += UnsafeBufferPointer(start: b.floatChannelData![1], count: n)
  }
  // The cache fills on a background queue; let it finish so no cue is synthesized late.
  let wanted = Set(CueSynth.warmKinds.map(CueSynth.cacheKey(for:))).count
  let deadline = Date().addingTimeInterval(60)
  while engine.cachedCount < wanted, Date() < deadline { Thread.sleep(forTimeInterval: 0.02) }
  var now = 0.0
  for item in timeline {
    append(seconds: item.t - now)
    now = max(now, item.t)
    engine.play(item.cue)
  }
  append(seconds: 2.2)

  let peak = max(left.map { abs($0) }.max() ?? 0, right.map { abs($0) }.max() ?? 0)
  try writeWAV(left: left.map { $0 * gain }, right: right.map { $0 * gain }, to: output)
  print(String(format: "wrote %@ (%.1f s, peak %.2f of full scale, %d cues)", output.path, Double(left.count) / CueSynth.sampleRate, peak * gain, timeline.count))
}

/// 16-bit PCM stereo WAV at the cue sample rate.
private func writeWAV(left: [Float], right: [Float], to url: URL) throws {
  let frames = min(left.count, right.count)
  var data = Data()
  func u32(_ v: UInt32) { withUnsafeBytes(of: v.littleEndian) { data.append(contentsOf: $0) } }
  func u16(_ v: UInt16) { withUnsafeBytes(of: v.littleEndian) { data.append(contentsOf: $0) } }
  let rate = UInt32(CueSynth.sampleRate)
  data.append(contentsOf: Array("RIFF".utf8)); u32(UInt32(36 + frames * 4)); data.append(contentsOf: Array("WAVE".utf8))
  data.append(contentsOf: Array("fmt ".utf8)); u32(16); u16(1); u16(2); u32(rate); u32(rate * 4); u16(4); u16(16)
  data.append(contentsOf: Array("data".utf8)); u32(UInt32(frames * 4))
  func sample(_ x: Float) -> UInt16 { UInt16(bitPattern: Int16(max(-1, min(1, x)) * 32767)) }
  for i in 0 ..< frames { u16(sample(left[i])); u16(sample(right[i])) }
  try data.write(to: url)
}

/// Drawing each procedural stroke brush for 1.5 s at a hand's pace (35 cm/s, brush size 5 cm): one growth cue per
/// `CraftKind.beatSpacing`, at most one every 70 ms as in the app (`StrokeController.soundGrowth`).
private func craftTimeline() -> [(t: Double, cue: SoundCue)] {
  var out: [(t: Double, cue: SoundCue)] = []
  var t = 0.2
  let duration = 1.5, speed = 0.35, size = 0.05
  for kind in CraftKind.allCases {
    let gap = max(0.07, Double(kind.beatSpacing) * size / speed)
    let beats = Int(duration / gap)
    for i in 0 ..< beats {
      let x = -0.3 + 0.6 * Float(i) / Float(max(beats - 1, 1))
      out.append((t + Double(i) * gap, SoundCue(.castle(kind.sound, variant: i + 1), at: Vec3(x, -0.2, -0.5))))
    }
    t += duration + 0.5
  }
  return out
}

/// Drawing each Castle piece at a hand's pace: the landing thud, then one knock per element as the hand sweeps from
/// left to right (a wall, a brick wall, a ladder, a roof, a village, knights, trees, a banner, an island).
private func castleTimeline() -> [(t: Double, cue: SoundCue)] {
  let pieces: [(CastlePiece, beats: Int, gap: Double)] = [
    (.wall, 10, 0.18), (.brickWall, 10, 0.17), (.ladder, 8, 0.2), (.roof, 12, 0.11), (.village, 4, 0.5),
    (.knights, 6, 0.32), (.trees, 5, 0.4), (.banner, 4, 0.25), (.island, 4, 0.4),
  ]
  var out: [(t: Double, cue: SoundCue)] = []
  var t = 0.2
  for (piece, beats, gap) in pieces {
    func at(_ i: Int) -> Vec3 { Vec3(-0.3 + 0.6 * Float(i) / Float(max(beats - 1, 1)), -0.25, -0.5) }
    if piece.grounding != .free { out.append((t, SoundCue(.castleLand, at: at(0)))) }
    for i in 0 ..< beats { out.append((t + 0.1 + Double(i) * gap, SoundCue(.castle(piece.sound, variant: i + 1), at: at(i)))) }
    t += 0.1 + Double(beats) * gap + 0.7
  }
  return out
}
