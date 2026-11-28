// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// ShaderCatalog entries: audio visualizers: Waveform family, NeonPulse, ChromaticWave, audio branches of the particle brushes.
// One entry per Unity shader name (`Brush/Special/Fire`, ...). Add the entry points to a .metal file
// of the same group, then list them here. See ShaderCatalog.swift for what an `Entry` carries.
//
// Two kinds of entry live here:
//  - the visualizer shaders (`Brush/Visualizer/*`), ported in Shaders/Audio.metal;
//  - overrides of base entries whose upstream shader has an AUDIO_REACTIVE vertex branch (Light, Additive,
//    SoftHighlighter, VelvetInk): same fragment recipe and flags as the base entry, plus a vertex stage that
//    pulses the colour and vibrates the stroke with the beat. Without audio they draw exactly as before.
// The audio branches of the genius particles (Embers, Snow, Stars, Dots) are inside `vs_particle` /
// `fs_particle` (Shaders/Particles.metal) and need no entry of their own.

import Foundation
import PlumeShaderTypes

extension ShaderCatalog {
  /// `PLMatShaderFlag0/1` encode which `_BeatOutput` channel (x = 0 ... w = 3) `vs_music_reactive` follows.
  private static func beatChannel(_ channel: UInt32) -> UInt32 { channel << 12 }

  static let audioEntries: [String: Entry] = [
    // MARK: Visualizers (Blend One One, ZWrite Off, Cull Off)

    // Waveform.shader: `waveform.png` is assigned but never sampled, so the entry does not bind it.
    "Brush/Visualizer/Waveform": Entry(
      blend: .additive, flags: 0, samplesMain: false, placeholder: false,
      passes: [ProgramPass(vertex: "vs_audio_ribbon", fragment: "fs_waveform")]),
    // WaveformFFT.shader: same, the texture is never sampled.
    "Brush/Visualizer/WaveformFFT": Entry(
      blend: .additive, flags: 0, samplesMain: false, placeholder: false,
      passes: [ProgramPass(vertex: "vs_audio_ribbon", fragment: "fs_waveformfft")]),
    // WaveformTube.shader samples `waveform.png` (`tex2D(_MainTex, uv)`), scrolled and shifted by the waveform.
    "Brush/Visualizer/WaveformTube": Entry(
      blend: .additive, flags: 0, samplesMain: true, placeholder: false,
      passes: [ProgramPass(vertex: "vs_audio_ribbon", fragment: "fs_waveformtube")]),
    // WaveformParticles.shader: MidpointPlusLifetimeSpray quads (family C), `_TintColor` * `_MainTex`.
    "Brush/Visualizer/WaveformParticles": Entry(
      blend: .additive, flags: 0, samplesMain: true, placeholder: false,
      passes: [ProgramPass(vertex: "vs_waveformparticles", fragment: "fs_waveformparticles")]),
    // NeonPulse.shader (shader name WaveformPulse): a StandardSpecular surface shader that only writes Emission;
    // `main.png` is assigned but never sampled. Reads `_EmissionGain` through the named material field.
    "Brush/Visualizer/WaveformPulse": Entry(
      blend: .additive, flags: 0, samplesMain: false, placeholder: false,
      passes: [ProgramPass(vertex: "vs_audio_ribbon", fragment: "fs_waveformpulse")]),
    // ChromaticWave (shader name RainbowTube): no texture.
    "Brush/Visualizer/RainbowTube": Entry(
      blend: .additive, flags: 0, samplesMain: false, placeholder: false,
      passes: [ProgramPass(vertex: "vs_audio_ribbon", fragment: "fs_rainbowtube")]),

    // MARK: Audio branches of the generic additive brushes

    // Bloom.shader (Light): musicReactiveColor + musicReactiveAnimation with _BeatOutput.y after bloomColor.
    "Brush/Bloom": Entry(
      blend: .additive, flags: flags(PLMatPremultRGB, PLMatSkipEmpty, PLMatBloom), samplesMain: true, placeholder: false,
      passes: [ProgramPass(vertex: "vs_bloom_audio", fragment: "fs_bloom_audio")]),
    // Additive.shader (TaperedHighlighter): `One One`, rgb * a; beat channel .w.
    "Brush/Additive": Entry(
      blend: .additive, flags: flags(PLMatPremultRGB, PLMatSkipEmpty) | beatChannel(3), samplesMain: true, placeholder: false,
      passes: [ProgramPass(vertex: "vs_music_reactive", fragment: "fs_brush")]),
    // SoftHighlighter.shader: `SrcAlpha One`; beat channel .z.
    "Brush/Special/SoftHighlighter": Entry(
      blend: .additiveSrcAlpha, flags: flags(PLMatSkipEmpty) | beatChannel(2), samplesMain: true, placeholder: false,
      passes: [ProgramPass(vertex: "vs_music_reactive", fragment: "fs_brush")]),
    // VelvetInk.shader: `SrcAlpha One`; beat channel .w.
    "Brush/Special/VelvetInk": Entry(
      blend: .additiveSrcAlpha, flags: flags(PLMatSkipEmpty) | beatChannel(3), samplesMain: true, placeholder: false,
      passes: [ProgramPass(vertex: "vs_music_reactive", fragment: "fs_brush")]),
  ]
}
