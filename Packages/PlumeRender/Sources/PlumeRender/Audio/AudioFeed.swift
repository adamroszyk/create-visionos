// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// Audio analysis for the audio-reactive brushes (Assets/Scripts/VisualizerManager.cs): the shader
// globals `_BeatOutput`, `_BeatOutputAccum`, `_AudioVolume`, `_PeakBandLevels` and the two analysis
// textures `_WaveFormTex` (512 x 1) and `_FFTTex` (256 x 1).
//
// Tilt Brush fills them from the music it plays or captures. A headset app has no loopback audio, so
// Plume feeds them from `SyntheticAudioFeed`: a steady 120 bpm groove generated from the clock, so
// every brush that pulses, ripples or dances in Tilt Brush does so here, deterministically (the
// same `t` always gives the same frame, which is what makes the shaders testable). A real source
// (microphone or app audio, behind a permission) plugs in through the same `AudioFeed` protocol.
//
// Value ranges follow VisualizerManager: beat outputs are about 0..1 envelopes, `outputAccum` is
// the running sum scaled by 0.02, volume is 0..1, waveform texels are 0..1 around 0.5, FFT texels
// are 0..~1.

import Foundation
import simd

/// One frame of analysis data (everything the brush shaders read about the music).
public struct AudioFrame: Sendable {
  /// `_BeatOutput`: four beat detectors (reaktor, reaktor alt, low pass, high pass).
  public var beatOutput = SIMD4<Float>(repeating: 0)
  /// `_BeatOutputAccum`: the accumulated detector outputs, already scaled by 0.02.
  public var beatOutputAccum = SIMD4<Float>(repeating: 0)
  /// `_AudioVolume`: RMS volume of the four detectors, 0..1.
  public var audioVolume = SIMD4<Float>(repeating: 0)
  /// `_PeakBandLevels`: the first four normalised band levels.
  public var peakBandLevels = SIMD4<Float>(repeating: 0)
  /// Position inside the current beat, 0..1 (0 at the downbeat).
  public var beatPhase: Float = 0
  /// `_WaveFormTex` row, 512 texels: r waveform, g smoothed, b low pass, a high pass (0..1, 0.5 = silence).
  public var waveform = [SIMD4<Float>](repeating: SIMD4(0.5, 0.5, 0.5, 0.5), count: AudioFrame.waveformWidth)
  /// `_FFTTex` row, 256 texels: r fft, g fft with power curve, b peak fft with power curve, a normalised band level.
  public var fft = [SIMD4<Float>](repeating: .zero, count: AudioFrame.fftWidth)

  public static let waveformWidth = 512
  public static let fftWidth = 256

  public init() {}

  /// What the shaders see when no audio plays.
  public static let silence = AudioFrame()
}

/// A source of audio analysis. Called on the render thread, once per frame.
public protocol AudioFeed: AnyObject, Sendable {
  /// The analysis at `seconds` of the shader clock (sketch seconds).
  func frame(at seconds: Double) -> AudioFrame
}

/// A deterministic groove: kick on every beat, off-beat pulse, hi-hat sixteenths, a bass line and a
/// moving spectrum, all closed-form functions of time.
public final class SyntheticAudioFeed: AudioFeed, @unchecked Sendable {
  public let bpm: Double

  public init(bpm: Double = 120) { self.bpm = max(bpm, 1) }

  /// A repeating exponential-decay envelope `gain * exp(-decay * phase)` with its closed-form integral.
  struct Pulse {
    var period: Double      // seconds
    var offset: Double      // seconds into the period where the hit lands
    var decay: Double       // per period
    var gain: Double

    func phase(_ t: Double) -> Double {
      let p = (t - offset) / period
      return p - floor(p)
    }

    func value(_ t: Double) -> Double { gain * exp(-decay * phase(t)) }

    /// Antiderivative of `value` (continuous across periods).
    private func cumulative(_ t: Double) -> Double {
      let p = (t - offset) / period
      let whole = floor(p)
      return gain * period * (whole * (1 - exp(-decay)) + (1 - exp(-decay * (p - whole)))) / decay
    }

    /// Integral of `value` from 0 to t.
    func integral(_ t: Double) -> Double { cumulative(t) - cumulative(0) }
  }

  /// Gain from the integral of each detector envelope to `_BeatOutputAccum` (about 0.9 units per second each).
  public static let accumGain = SIMD4<Double>(4.5, 8, 2.5, 11.5)

  /// The spectrum's power-curve channels (g, b) are tiny for the low bins by design (`(i/512)^1.5`); a real
  /// signal is much louder than the synthetic spectrum, so they are lifted to the range the shaders expect.
  static let fftPowerGain = 2.5

  private var beat: Double { 60 / bpm }

  public func frame(at seconds: Double) -> AudioFrame {
    let t = max(seconds, 0)
    let b = beat
    let kick = Pulse(period: b, offset: 0, decay: 5, gain: 1)
    let alt = Pulse(period: b, offset: b * 0.5, decay: 7, gain: 0.8)
    let low = Pulse(period: b * 2, offset: 0, decay: 2.5, gain: 1)       // half-time bass swell
    let high = Pulse(period: b * 0.25, offset: 0, decay: 9, gain: 0.7)   // sixteenth hats

    var f = AudioFrame()
    let beats = SIMD4<Double>(kick.value(t), alt.value(t), low.value(t), high.value(t))
    f.beatOutput = SIMD4<Float>(beats)
    // VisualizerManager: outputAccumulated is a running sum of the output per update, times 0.02. With
    // music playing that grows by roughly one unit per second per detector, which is the pace the
    // shaders (scrolling, hue rotation, twinkle) were tuned for; the per-detector gains normalise the
    // very different envelopes of this groove to that pace.
    let accum = SIMD4<Double>(kick.integral(t), alt.integral(t), low.integral(t), high.integral(t)) * Self.accumGain
    f.beatOutputAccum = SIMD4<Float>(accum)
    f.audioVolume = SIMD4<Float>(simd_clamp(0.25 + 0.6 * beats, SIMD4(repeating: 0), SIMD4(repeating: 1)))
    f.beatPhase = Float(kick.phase(t))

    // Band levels (normalised): bass follows the kick, treble the hats, the middle breathes slowly.
    let swell = 0.5 + 0.5 * sin(t * 0.9)
    let bands = SIMD4<Double>(0.35 + 0.65 * kick.value(t),
                              0.30 + 0.45 * low.value(t) + 0.2 * swell,
                              0.25 + 0.4 * (1 - swell) * alt.value(t) + 0.25 * swell,
                              0.2 + 0.7 * high.value(t))
    f.peakBandLevels = SIMD4<Float>(simd_clamp(bands, SIMD4(repeating: 0), SIMD4(repeating: 1)))

    fillWaveform(&f, t: t, kick: kick.value(t), hat: high.value(t))
    fillFFT(&f, t: t, kick: kick.value(t), alt: alt.value(t), hat: high.value(t), bands: f.peakBandLevels)
    return f
  }

  /// A bass sine, a mid sine pair and a fast shimmer, amplitude-modulated by the beat.
  private func fillWaveform(_ f: inout AudioFrame, t: Double, kick: Double, hat: Double) {
    let n = AudioFrame.waveformWidth
    var smoothed = 0.0
    for i in 0 ..< n {
      let x = Double(i) / Double(n)
      let low = sin(2 * .pi * (3 * x - 1.7 * t)) * (0.25 + 0.55 * kick)
      let mid = sin(2 * .pi * (9 * x + 2.3 * t)) * 0.18 + sin(2 * .pi * (14 * x - 3.1 * t)) * 0.1
      let high = sin(2 * .pi * (61 * x + 11 * t)) * 0.12 * (0.3 + hat)
      let raw = low + mid + high
      smoothed += (raw - smoothed) * (1 - 0.7)
      f.waveform[i] = simd_clamp(SIMD4<Float>(Float(raw * 0.5 + 0.5), Float(smoothed * 0.5 + 0.5),
                                              Float(low * 0.5 + 0.5), Float(high * 0.5 + 0.5)),
                                 SIMD4(repeating: 0), SIMD4(repeating: 1))
    }
  }

  /// A falling spectrum with a bass hump that jumps on the kick and a hat shelf, mirrored around the
  /// centre texel like VisualizerManager (index `128 - |i - 128|`).
  private func fillFFT(_ f: inout AudioFrame, t: Double, kick: Double, alt: Double, hat: Double, bands: SIMD4<Float>) {
    let half = AudioFrame.fftWidth / 2
    var spectrum = [Double](repeating: 0, count: half + 1)
    for k in 0 ... half {
      let x = Double(k)
      let body = 0.55 * exp(-x / 38)
      let bass = (0.25 + 0.7 * kick) * exp(-pow((x - 6) / 5, 2))
      let mid = (0.15 + 0.35 * alt) * exp(-pow((x - 34 - 6 * sin(t * 0.7)) / 11, 2))
      let shelf = 0.5 * hat * exp(-pow((x - 92) / 26, 2))
      let ripple = 0.04 * (1 + sin(x * 0.9 + t * 7))
      spectrum[k] = body + bass + mid + shelf + ripple
    }
    for i in 0 ..< AudioFrame.fftWidth {
      let mirrored = half - abs(i - half)
      let v = spectrum[mirrored]
      let curve = pow(Double(mirrored) / 512, 1.5) * 2
      let band = Int(Float(i) * (4.0 / Float(AudioFrame.fftWidth)))   // first four of the band levels
      f.fft[i] = simd_clamp(SIMD4<Float>(Float(v * 2), Float(v * curve * Self.fftPowerGain),
                                   Float(min(v * 1.25, 1.5) * curve * Self.fftPowerGain), bands[min(band, 3)]),
                            SIMD4(repeating: 0), SIMD4(repeating: 1))
    }
  }
}
