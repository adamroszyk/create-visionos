// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// Plume's interface sounds, synthesized: no audio files to license, ship or keep in sync. Every cue is a few
// decaying sine partials (a glass-bell stack: 1, 2.76, 5.4 times the pitch) or a band-passed breath of noise,
// shaped by a short attack and a fade to silence so none of them clicks. All the pitches come from one D major
// pentatonic scale, so any two cues played together or in a row are consonant: brushes and colours each get a
// note of the scale, and picking through the palette plays a little melody instead of noise.
//
// Deterministic (a fixed noise seed, no clock), so tests can pin the length, level and pitch of every cue.
// The numbers (pitches, decays, peaks) are by-ear starting points; they are all in this file.

import Foundation
import BrushKit

public enum CueSynth {
  public static let sampleRate: Double = 48_000

  /// D major pentatonic, D5 up to A6 (Hz): D E F# A B D E F# A.
  public static let scale: [Double] = [587.33, 659.25, 739.99, 880.00, 987.77, 1174.66, 1318.51, 1479.98, 1760.00]

  /// Key of the cache the playback engine keeps rendered buffers in: kinds that sound the same share one.
  public static func cacheKey(for kind: SoundCueKind) -> String {
    switch kind {
    case .brush(let index): return "brush.\(degree(forIndex: index))"
    case .color(let hue): return "color.\(degree(forHue: hue))"
    case .sizeTick(let v): return "size.\(Int((min(max(v, 0), 1) * 16).rounded()))"
    case .page(let forward): return forward ? "page.next" : "page.prev"
    case .paletteShow: return "palette.show"
    case .paletteHide: return "palette.hide"
    case .hover: return "hover"
    case .press: return "press"
    case .tab: return "tab"
    case .undo: return "undo"
    case .redo: return "redo"
    case .confirm: return "confirm"
    case .save: return "save"
    case .strokeBegin: return "stroke.begin"
    case .strokeEnd: return "stroke.end"
    case .enter: return "enter"
    case .castle(let sound, let variant): return "castle.\(sound.rawValue).\(castleDegree(variant))"
    case .castleLand: return "castle.land"
    }
  }

  /// The notes the four Castle variants play: D, F#, A, B (a pentatonic arpeggio).
  static let castleDegrees = [0, 2, 3, 4]
  static func castleDegree(_ variant: Int) -> Int { castleDegrees[((variant % 4) + 4) % 4] }

  /// Which note of the scale a brush at this picker position plays.
  public static func degree(forIndex index: Int) -> Int { ((index % scale.count) + scale.count) % scale.count }
  /// Which note a hue (0...1, wrapping) plays: the colour wheel is one pass up the scale.
  public static func degree(forHue hue: Float) -> Int {
    let h = hue - hue.rounded(.down)
    return min(scale.count - 1, Int(h * Float(scale.count)))
  }

  /// Every distinct sound there is, for rendering them all ahead of time (a cue is a few thousand sine evaluations: not
  /// something to do on the render thread the first time a finger touches a button).
  public static var warmKinds: [SoundCueKind] {
    let notes = scale.count
    return [.hover, .press, .tab, .paletteShow, .paletteHide, .page(forward: true), .page(forward: false), .undo, .redo,
            .confirm, .save, .strokeBegin, .strokeEnd, .enter]
      + (0 ..< notes).flatMap { [SoundCueKind.brush(index: $0), .color(hue: (Float($0) + 0.5) / Float(notes))] }
      + (0 ... 16).map { SoundCueKind.sizeTick(Float($0) / 16) }
      + [.castleLand] + CastlePiece.Sound.allCases.flatMap { s in (0 ..< 4).map { SoundCueKind.castle(s, variant: $0) } }
  }

  /// The cue as mono samples at `sampleRate`.
  public static func samples(for kind: SoundCueKind) -> [Float] {
    switch kind {
    case .hover:
      return render(duration: 0.06, peak: 0.07, [
        .note(1480, partials: [(1, 1, 0.010), (2, 0.22, 0.006)], attack: 0.0015)])
    case .press:
      return render(duration: 0.12, peak: 0.22, [
        .note(880, partials: [(1, 1, 0.022), (2.76, 0.25, 0.012)], attack: 0.002, glide: -0.12),
        .noise(at: 0, length: 0.004, low: 2500, high: 6500, gain: 0.5)])
    case .tab:
      return render(duration: 0.14, peak: 0.18, [
        .note(1318.5, partials: [(1, 1, 0.03), (2.76, 0.15, 0.012)], attack: 0.002)])
    case .page(let forward):
      return render(duration: 0.17, peak: 0.12, [
        .noise(at: 0, length: 0.16, low: forward ? 1400 : 4200, high: forward ? 4200 : 1400, gain: 1)])
    case .brush(let index):
      return render(duration: 0.4, peak: 0.26, [
        .note(scale[degree(forIndex: index)], partials: [(1, 1, 0.09), (2.76, 0.14, 0.03), (5.4, 0.05, 0.015)],
              attack: 0.002)])
    case .color(let hue):
      return render(duration: 0.34, peak: 0.22, [
        .note(scale[degree(forHue: hue)] / 2, partials: [(1, 1, 0.12), (4.0, 0.10, 0.03)], attack: 0.003)])
    case .sizeTick(let v):
      return render(duration: 0.04, peak: 0.07, [
        .note(700 + 900 * Double(min(max(v, 0), 1)), partials: [(1, 1, 0.008)], attack: 0.001)])
    case .undo:
      return render(duration: 0.3, peak: 0.22, [
        .note(880, partials: bell, attack: 0.002),
        .note(739.99, partials: bell, attack: 0.002, at: 0.07)])
    case .redo:
      return render(duration: 0.3, peak: 0.22, [
        .note(739.99, partials: bell, attack: 0.002),
        .note(880, partials: bell, attack: 0.002, at: 0.07)])
    case .confirm:
      return render(duration: 0.3, peak: 0.22, [
        .note(1174.66, partials: [(1, 1, 0.07), (2.76, 0.15, 0.03)], attack: 0.002)])
    case .save:
      return render(duration: 0.6, peak: 0.24, [
        .note(1174.66, partials: [(1, 1, 0.09), (2.76, 0.12, 0.03)], attack: 0.002),
        .note(1479.98, partials: [(1, 1, 0.09), (2.76, 0.12, 0.03)], attack: 0.002, at: 0.06),
        .note(1760.00, partials: [(1, 1, 0.10), (2.76, 0.12, 0.03)], attack: 0.002, at: 0.12)])
    case .paletteShow:
      return render(duration: 0.5, peak: 0.12, [
        .note(587.33, partials: [(1, 1, 0.12)], attack: 0.03, glide: 0.02),
        .note(880.00, partials: [(1, 1, 0.12)], attack: 0.03, glide: 0.02, at: 0.02),
        .note(1174.66, partials: [(1, 1, 0.12)], attack: 0.03, glide: 0.02, at: 0.04)])
    case .paletteHide:
      return render(duration: 0.3, peak: 0.10, [
        .note(1174.66, partials: [(1, 1, 0.06)], attack: 0.004),
        .note(880.00, partials: [(1, 1, 0.07)], attack: 0.004, at: 0.05)])
    case .strokeBegin:
      return render(duration: 0.1, peak: 0.10, [
        .note(330, partials: [(1, 1, 0.03)], attack: 0.002, glide: -0.1),
        .noise(at: 0, length: 0.003, low: 1500, high: 4000, gain: 0.3)])
    case .strokeEnd:
      return render(duration: 0.09, peak: 0.07, [
        .note(262, partials: [(1, 1, 0.025)], attack: 0.002, glide: -0.08)])
    case .castle(let sound, let variant):
      return castle(sound, variant: variant)
    case .castleLand:
      return render(duration: 0.25, peak: 0.24, [
        .note(110, partials: [(1, 1, 0.06), (2.3, 0.3, 0.02)], attack: 0.001, glide: -0.3),
        .noise(at: 0, length: 0.03, low: 150, high: 600, gain: 0.8),
        .note(1760, partials: [(1, 1, 0.02)], attack: 0.002, at: 0.012)])
    case .enter:
      return render(duration: 1.1, peak: 0.18, [
        .note(587.33, partials: [(1, 1, 0.35)], attack: 0.12),
        .note(880.00, partials: [(1, 1, 0.35)], attack: 0.12, at: 0.05),
        .note(1174.66, partials: [(1, 1, 0.35)], attack: 0.12, at: 0.10),
        .note(1479.98, partials: [(1, 1, 0.30)], attack: 0.12, at: 0.15)])
    }
  }

  /// The Castle knocks: short, percussive and quiet enough to repeat several times a second.
  static func castle(_ sound: CastlePiece.Sound, variant: Int) -> [Float] {
    let f = scale[castleDegree(variant)]
    switch sound {
    case .stone:
      return render(duration: 0.16, peak: 0.22, [
        .note(f / 4, partials: [(1, 1, 0.035), (2.3, 0.35, 0.015)], attack: 0.001, glide: -0.15),
        .noise(at: 0, length: 0.025, low: 300, high: 900, gain: 0.8)])
    case .brick:
      return render(duration: 0.1, peak: 0.18, [
        .note(f / 2, partials: [(1, 1, 0.02), (3.1, 0.3, 0.008)], attack: 0.001),
        .noise(at: 0, length: 0.012, low: 1500, high: 3500, gain: 0.6)])
    case .wood:
      return render(duration: 0.12, peak: 0.2, [
        .note(f * 0.375, partials: [(1, 1, 0.03), (2.1, 0.4, 0.012)], attack: 0.001, glide: -0.05),
        .noise(at: 0, length: 0.006, low: 2000, high: 5000, gain: 0.4)])
    case .tile:
      return render(duration: 0.09, peak: 0.13, [
        .note(f * 1.5, partials: [(1, 1, 0.025), (4.1, 0.3, 0.01)], attack: 0.001),
        .noise(at: 0, length: 0.004, low: 3000, high: 7000, gain: 0.3)])
    case .armor:
      return render(duration: 0.3, peak: 0.16, [
        .note(110, partials: [(1, 1, 0.05)], attack: 0.002, glide: -0.2),
        .note(f / 1.5, partials: [(1, 1, 0.07), (2.76, 0.5, 0.05), (5.4, 0.3, 0.03), (8.9, 0.15, 0.02)],
              attack: 0.001, at: 0.03),
        .noise(at: 0.03, length: 0.02, low: 3000, high: 8000, gain: 0.7)])
    case .leaves:
      return render(duration: 0.18, peak: 0.1, [
        .noise(at: 0, length: 0.14, low: 1800, high: 6000, gain: 1),
        .noise(at: 0.04, length: 0.1, low: 3000, high: 7000, gain: 0.6),
        .note(f * 2, partials: [(1, 1, 0.02)], attack: 0.004, at: 0.02)])
    case .cloth:
      return render(duration: 0.17, peak: 0.12, [
        .noise(at: 0, length: 0.09, low: 500, high: 1800, gain: 1),
        .noise(at: 0.07, length: 0.07, low: 700, high: 2200, gain: 0.7)])
    case .earth:
      return render(duration: 0.3, peak: 0.22, [
        .note(f / 8, partials: [(1, 1, 0.12)], attack: 0.004, glide: -0.2),
        .noise(at: 0, length: 0.25, low: 80, high: 420, gain: 1)])
    case .water:
      // A drop: a sine that bends upwards, over a short wash.
      return render(duration: 0.16, peak: 0.12, [
        .note(f, partials: [(1, 1, 0.035)], attack: 0.003, glide: 0.6),
        .noise(at: 0.01, length: 0.1, low: 600, high: 1600, gain: 0.35)])
    case .metal:
      // A small anvil: bright inharmonic partials that ring a little.
      return render(duration: 0.28, peak: 0.14, [
        .note(f, partials: [(1, 1, 0.08), (2.4, 0.5, 0.05), (4.1, 0.3, 0.03), (6.3, 0.15, 0.02)], attack: 0.001),
        .noise(at: 0, length: 0.008, low: 3000, high: 8000, gain: 0.5)])
    case .glass:
      return render(duration: 0.3, peak: 0.1, [
        .note(f * 2, partials: [(1, 1, 0.09), (2.76, 0.25, 0.05), (5.4, 0.1, 0.03)], attack: 0.001)])
    case .magic:
      // A sparkle: two quick rising bell notes over a hiss.
      return render(duration: 0.3, peak: 0.1, [
        .note(f * 2, partials: bell, attack: 0.004, glide: 0.1),
        .note(f * 3, partials: bell, attack: 0.004, glide: 0.1, at: 0.05),
        .noise(at: 0, length: 0.18, low: 5000, high: 9000, gain: 0.25)])
    case .sand:
      return render(duration: 0.2, peak: 0.1, [
        .noise(at: 0, length: 0.16, low: 1200, high: 4000, gain: 1),
        .note(f / 4, partials: [(1, 1, 0.03)], attack: 0.003)])
    case .snow:
      return render(duration: 0.18, peak: 0.1, [
        .noise(at: 0, length: 0.06, low: 400, high: 1500, gain: 1),
        .noise(at: 0.05, length: 0.08, low: 2500, high: 6000, gain: 0.4),
        .note(f * 2, partials: [(1, 1, 0.03)], attack: 0.003, at: 0.02)])
    }
  }

  // MARK: Building blocks

  /// The glass-bell partial stack the melodic cues share.
  private static let bell: [(ratio: Double, gain: Double, decay: Double)] = [(1, 1, 0.05), (2.76, 0.12, 0.02)]

  private enum Part {
    /// A decaying stack of sine partials. `glide` is the fractional pitch change over the cue.
    case note(Double, partials: [(ratio: Double, gain: Double, decay: Double)], attack: Double, glide: Double = 0, at: Double = 0)
    /// A breath of noise through a band-pass that sweeps from `low` to `high` Hz.
    case noise(at: Double, length: Double, low: Double, high: Double, gain: Double)
  }

  /// Mixes the parts, fades the tail to silence, and scales the loudest sample to `peak`.
  private static func render(duration: Double, peak: Float, _ parts: [Part]) -> [Float] {
    let n = Int(duration * sampleRate)
    var mix = [Double](repeating: 0, count: n)
    var rng = UInt64(0x9E37_79B9_7F4A_7C15)
    func noise() -> Double {
      rng ^= rng << 13; rng ^= rng >> 7; rng ^= rng << 17
      return Double(Int64(bitPattern: rng)) / Double(Int64.max)
    }
    for part in parts {
      switch part {
      case let .note(freq, partials, attack, glide, at):
        let first = Int(at * sampleRate)
        guard first < n else { continue }
        let span = max(duration - at, 0.001)
        for i in first ..< n {
          let t = Double(i - first) / sampleRate
          let ramp = min(t / attack, 1)
          let env = ramp * ramp * (3 - 2 * ramp)   // smoothstep: no click at the onset
          // Phase of a pitch that drifts linearly by `glide` over the note.
          let phase = 2 * Double.pi * freq * (t + glide * t * t / (2 * span))
          var v = 0.0
          for p in partials { v += p.gain * exp(-t / p.decay) * sin(phase * p.ratio) }
          mix[i] += env * v
        }
      case let .noise(at, length, low, high, gain):
        let first = Int(at * sampleRate)
        let count = min(Int(length * sampleRate), n - first)
        guard count > 1 else { continue }
        // Chamberlin state-variable band-pass.
        var lowState = 0.0, bandState = 0.0
        for k in 0 ..< count {
          let u = Double(k) / Double(count - 1)
          let fc = low + (high - low) * u
          let f = 2 * sin(Double.pi * fc / sampleRate)
          let q = 0.45
          lowState += f * bandState
          let highState = noise() - lowState - q * bandState
          bandState += f * highState
          let env = sin(Double.pi * u)             // 0 at both ends
          mix[first + k] += gain * env * env * bandState
        }
      }
    }
    // Leave the last few milliseconds a fade to exactly zero.
    let fade = min(n, Int(0.008 * sampleRate))
    for i in 0 ..< fade {
      let g = Double(i) / Double(fade)
      mix[n - 1 - i] *= g * g
    }
    let top = mix.reduce(0) { max($0, abs($1)) }
    guard top > 0 else { return [Float](repeating: 0, count: n) }
    let scale = Double(peak) / top
    return mix.map { Float($0 * scale) }
  }
}
