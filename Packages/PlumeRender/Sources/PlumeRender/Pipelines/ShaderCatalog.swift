// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// Unity shader name -> how a brush is drawn (renderer-spec 3, as data): blend, material flags, the
// draw passes with their Metal entry points, per-shader parameters and extra textures.
// The mapping follows the desktop SubShader of each upstream shader (01a-brush-materials-sprites
// section 1.2/1.3/1.8). A shader that is not listed is "unknown": its brushes keep the fallback
// material (vertex colour, placeholder light, descriptor blend mode).
//
// This file holds the recipes of the generic fragment (`fs_brush`) and the genius particles; every
// other shader has its entry in `ShaderCatalog+<Group>.swift` next to its `.metal` file (Lighting,
// Diffuse, Ribbon, Audio, Surface, Experimental, Experimental2). docs/shader-porting-guide.md explains
// how to add one. A group entry replaces a base entry of the same name.

import Foundation
import PlumeShaderTypes

/// Face culling of one pass (Unity `Cull Back | Front | Off`). Plume keeps Unity's winding: a triangle
/// that is clockwise on screen is front-facing (`MTLWinding.clockwise`), see RenderEngine.
public enum PassCull: Sendable, Equatable {
  case none, back, front
}

/// One draw of a stroke batch: the shader entry points and the pass's fixed-function state. A
/// brush with several upstream `Pass`es (Toon: fill + outline) lists them in draw order; each pass
/// draws the whole batch before the next one starts.
public struct ProgramPass: Sendable, Equatable {
  /// Vertex entry point in the Metal library; nil = the family default (`vs_brush`, or `vs_particle`
  /// for the genius-particle family).
  public var vertex: String?
  /// Fragment entry point; nil = the family default (`fs_brush` / `fs_particle`).
  public var fragment: String?
  public var cull: PassCull
  /// Blend of this pass; nil = the entry's blend.
  public var blend: BlendPreset?

  public init(vertex: String? = nil, fragment: String? = nil, cull: PassCull = .none, blend: BlendPreset? = nil) {
    self.vertex = vertex
    self.fragment = fragment
    self.cull = cull
    self.blend = blend
  }
}

/// A per-shader float property: the Unity property name (without the leading underscore) and its
/// value when the material does not set it. Packed into `PLMaterialUniforms.fparams` in declaration order.
public struct FloatParam: Sendable, Equatable {
  public var name: String
  public var value: Float
  public init(_ name: String, _ value: Float = 0) { self.name = name; self.value = value }
}

/// A per-shader colour or vector property, packed into `PLMaterialUniforms.cparams` in declaration order.
public struct ColorParam: Sendable, Equatable {
  public var name: String
  public var value: SIMD4<Float>
  public init(_ name: String, _ value: SIMD4<Float> = SIMD4(1, 1, 1, 1)) { self.name = name; self.value = value }
}

public enum ShaderCatalog {
  public struct Entry: Sendable, Equatable {
    /// GPU blend state of the shader (upstream `Blend`, `ZWrite`, queue). Also the draw bucket.
    public var blend: BlendPreset
    /// PLMaterialFlags for the brush fragment.
    public var flags: UInt32
    /// `_MainTex` is sampled (the flag is only set when the descriptor actually has a MainTex).
    public var samplesMain: Bool
    /// True when the real fragment is not ported yet: the entry only corrects blend and lighting
    /// flags, the stroke still draws as vertex colour.
    public var placeholder: Bool
    /// Draw passes in order. The default is one pass with the family's generic entry points.
    public var passes: [ProgramPass] = [ProgramPass()]
    /// Up to 16 float properties and 4 colour properties the shader reads through `matF` / `matC`.
    /// Resolved like every other parameter: `material.floats/colors`, then `export.*Params`, then the default here.
    public var floatParams: [FloatParam] = []
    public var colorParams: [ColorParam] = []
    /// Unity names of up to three more textures (`SecondaryTex`, `SpecTex`, `DisplaceTex`, ...) the shader
    /// reads at PLTexExtra0...2; a name the descriptor does not carry binds 1x1 white.
    public var extraTextures: [String] = []

    public init(blend: BlendPreset, flags: UInt32, samplesMain: Bool, placeholder: Bool,
                passes: [ProgramPass] = [ProgramPass()], floatParams: [FloatParam] = [],
                colorParams: [ColorParam] = [], extraTextures: [String] = []) {
      self.blend = blend
      self.flags = flags
      self.samplesMain = samplesMain
      self.placeholder = placeholder
      self.passes = passes
      self.floatParams = floatParams
      self.colorParams = colorParams
      self.extraTextures = extraTextures
    }
  }

  static func flags(_ f: PLMaterialFlags...) -> UInt32 { f.reduce(0) { $0 | UInt32($1.rawValue) } }

  // Fragment recipes still on the generic path (flags are the same bits as PLMaterialFlags in the header).
  /// AdditiveCutout (Highlighter): alpha forced to 0/1 by the cutoff, then `SrcAlpha One`.
  private static let additiveCutout = Entry(
    blend: .additiveSrcAlpha, flags: flags(PLMatCutout, PLMatOpaqueAlpha, PLMatSkipEmpty), samplesMain: true, placeholder: false)
  /// A genius-particle shader (Particles.metal). The recipe is the particle kind in flag bits 8..11.
  /// Vertex alpha is a random seed for Embers, Snow, Stars and Bubbles (01a 4.5): the particle
  /// fragment never blends by it, and no PLMatOpaqueAlpha is needed (the recipe sets alpha itself).
  /// Smoke and Snow are `Blend SrcAlpha One`, the rest `One One`.
  private static func particle(_ kind: PLParticleKind, srcAlpha: Bool = false) -> Entry {
    Entry(blend: srcAlpha ? .additiveSrcAlpha : .additive,
          flags: flags(PLMatSkipEmpty) | UInt32(kind.rawValue) << UInt32(PLMatParticleKindShift.rawValue),
          samplesMain: true, placeholder: false)
  }

  /// Every shader the renderer knows. The groups below live in their own files
  /// (`ShaderCatalog+<Group>.swift`); a group entry replaces a base entry of the same shader name.
  static let entries: [String: Entry] = baseEntries
    .merging(lightingEntries) { _, new in new }
    .merging(diffuseEntries) { _, new in new }
    .merging(ribbonEntries) { _, new in new }
    .merging(audioEntries) { _, new in new }
    .merging(surfaceEntries) { _, new in new }
    .merging(experimentalEntries) { _, new in new }
    .merging(experimental2Entries) { _, new in new }

  static let baseEntries: [String: Entry] = [
    "Brush/Special/AdditiveCutout": additiveCutout,
    // Genius particles (family D).
    "Brush/Particle/Bubbles": particle(PLParticleBubbles),
    "Brush/Particle/Embers": particle(PLParticleEmbers),
    "Brush/Particle/Smoke": particle(PLParticleSmoke, srcAlpha: true),
    "Brush/Particle/Snow": particle(PLParticleSnow, srcAlpha: true),
    "Brush/Particle/Stars": particle(PLParticleStars),
    "Brush/Visualizer/Dots": particle(PLParticleDots),
  ]

  /// nil: unknown shader, the brush uses the fallback material. A descriptor whose material has no
  /// shader at all (the experimental TubeUnlit) resolves to the entry registered under the empty name.
  public static func entry(forShader name: String?) -> Entry? {
    entries[name ?? ""]
  }

  /// Every Unity shader name the catalog knows.
  public static var knownShaders: [String] { entries.keys.sorted() }
}
