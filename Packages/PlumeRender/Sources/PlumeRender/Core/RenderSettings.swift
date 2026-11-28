// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.

import Foundation
import simd

/// Immersion styles (renderer-spec section 5.1). Raw values match PLCompositeUniforms.immersionMode.
public enum ImmersionMode: UInt32, Sendable, CaseIterable {
  case mixed = 0, full = 1, progressive = 2
}

/// How the sketch is placed in the room.
public enum SketchPlacement: Sendable, Equatable {
  /// First-light behaviour: centre the sketch `distance` metres in front of the user (horizontal
  /// forward at head height), uniformly scaled down so its largest extent is at most `maxSize` m.
  case frontOfUser(distance: Float, maxSize: Float, yawDegrees: Float)
  /// Blank canvas: canvas origin at the ARKit world origin, 1 canvas unit = 10 cm, no fit scaling.
  /// Painting uses this, so a stroke's size in the room is exactly its brush size.
  case worldOrigin
  /// Explicit `worldFromTbRoom`.
  case fixed(simd_float4x4)
  /// An environment's room anchored in front of the user: floor at world y = 0, the room's +Z axis along the
  /// user's horizontal facing direction, and the environment's props (0.5 m along +Z) `propDistance`
  /// metres ahead. Resolved from the first head pose after it is posted. Strokes keep their place in the room.
  case roomInFrontOfUser(propDistance: Float)
}

/// Sonic Ether Natural Bloom, the low-quality chain Tilt Brush ships (RPL-03, renderer-spec 4.6).
public struct BloomSettings: Sendable, Equatable {
  /// Off skips the pyramid entirely (no GPU work) and the composite draws the plain hard clip.
  public var enabled = true
  /// The upstream `bloomIntensity` slider (shipped 0.05); the composite lerps by `exp(x) - 1`.
  public var intensity: Float = 0.05
  /// Per-immersion multiplier of the lerp (`bloomScale`, ADR 0006): bloom adds light over
  /// passthrough, so mixed immersion gets half.
  public var mixedScale: Float = 0.5
  public var fullScale: Float = 1.0
  public init() {}

  /// The lerp factor the composite applies for `immersion` (0 when bloom is off).
  public func lerpFactor(for immersion: ImmersionMode) -> Float {
    guard enabled, intensity > 0 else { return 0 }
    return (expf(intensity) - 1) * (immersion == .full ? fullScale : mixedScale)
  }
}

/// Where the audio-reactive brushes get their music analysis (`AudioFeed`).
public enum AudioReactivity: Sendable {
  /// No audio: AUDIO_REACTIVE is off, brushes show their plain animated look.
  case off
  /// The built-in deterministic groove (`SyntheticAudioFeed`) at this tempo.
  case synthetic(bpm: Double)
  /// Any other source (microphone, app audio).
  case custom(AudioFeed)
}

public struct RenderSettings: Sendable {
  public var immersion: ImmersionMode = .mixed
  public var bloom = BloomSettings()
  public var placement: SketchPlacement = .frontOfUser(distance: 1.3, maxSize: 1.2, yawDegrees: 0)
  /// Clear colour of the scene (gamma space) in `.full` immersion.
  public var fullClearColor = SIMD4<Float>(0.03, 0.03, 0.06, 1)
  /// `.full` only: give every pixel a valid depth (additive strokes their glow depth, the backdrop
  /// and bloom halos a far backdrop depth). The compositor clips pixels at depth 0, so without this
  /// the additive brushes and the backdrop do not show on the headset. Off only to compare
  /// (`-PlumeFullDepth NO`).
  public var fullImmersionDepth = true
  /// Opaque strokes cast soft shadows onto the real surfaces plane detection found (ShadowPass).
  public var shadows = ShadowSettings()
  /// Mixed immersion: paint behind real objects is hidden by the room mesh ARKit's scene reconstruction finds
  /// (RoomOcclusionPass, ADR 0014). Off only to compare (`-PlumeRoomOcclusion NO`) or from Settings.
  public var roomOcclusion = true
  /// Mixed-immersion glow policy (`CompositePolicy.mrDefault`): alpha = min(gain * luma, max).
  public var glowAlphaGain: Float = 0.6
  public var glowAlphaMax: Float = 0.85
  /// Music analysis for the audio-reactive brushes. Default: the synthetic 120 bpm groove, so beat-driven
  /// brushes pulse out of the box (Tilt Brush needs music playing for that).
  public var audio: AudioReactivity = .synthetic(bpm: 120)
  /// Freezes the shader clock (`PLFrameUniforms.time`, and with it the synthetic audio) at this many
  /// seconds. nil = the live sketch clock. Tests, goldens and `plume-render --time`.
  public var timeOverride: Float?
  /// Light rig, ambient, fog and reflection strength. The default is Tilt Brush's Standard rig without its
  /// fog (`SceneLighting.passthrough`): no environment backdrop is rendered yet, so fog towards the
  /// Standard sky colour would only tint strokes. An environment renderer sends `.standard` (or a
  /// preset's rig) with `RenderCommand.setLighting`.
  public var lighting = SceneLighting.passthrough
  public init() {}
}
