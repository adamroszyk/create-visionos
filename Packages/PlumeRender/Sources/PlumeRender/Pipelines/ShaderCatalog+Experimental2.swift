// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// ShaderCatalog entries: experimental brushes, second half (Assets/Resources/X): Race, Rain, RisingBubbles,
// Slice, Space, Sparks, TaperedHueShift, Wind, BubbleWand and the shader-less TubeUnlit.
// One entry per Unity shader name. The entry points live in Shaders/Experimental2.metal.
// See ShaderCatalog.swift for what an `Entry` carries.

import Foundation
import PlumeShaderTypes

extension ShaderCatalog {
  static let experimental2Entries: [String: Entry] = [
    // Race.shader: `Blend One One`, ZWrite Off, Cull Off. _EmissionGain is the named material field. No texture.
    "Brush/Special/Race": Entry(blend: .additive, flags: flags(PLMatSkipEmpty), samplesMain: false, placeholder: false,
                                passes: [ProgramPass(vertex: "vs_brush_ex", fragment: "fs_race")]),

    // Rain.shader: `Blend One One`, Cull Off. Properties NumSides (5) and Speed (1) have no named field.
    // (The material also carries an AlphaMask, which the upstream fragment never samples.)
    "Brush/Special/Rain": Entry(blend: .additive, flags: flags(PLMatSkipEmpty), samplesMain: true, placeholder: false,
                                passes: [ProgramPass(vertex: "vs_rain", fragment: "fs_rain")],
                                floatParams: [FloatParam("NumSides", 5), FloatParam("Speed", 1)]),

    // RisingBubbles.shader (genius particles): `Blend One One`. ScrollRate, ScrollDistance, ScrollJitter* and
    // SpreadRate are the named material fields. Own vertex stage (billboard + this brush's drift).
    "Brush/Particle/RisingBubbles": Entry(blend: .additive, flags: flags(PLMatSkipEmpty), samplesMain: true, placeholder: false,
                                          passes: [ProgramPass(vertex: "vs_risingbubbles", fragment: "fs_risingbubbles")]),

    // Slice.shader: `Blend SrcAlpha OneMinusSrcAlpha`, ZWrite Off, Cull Off; no vertex colour, no texture.
    "Brush/Special/Slice": Entry(blend: .alphaBlend, flags: 0, samplesMain: false, placeholder: false,
                                 passes: [ProgramPass(vertex: "vs_brush_ex", fragment: "fs_slice")]),

    // Space.shader: `Blend One One`, Cull Off. _EmissionGain is the named material field.
    "Brush/Special/Space": Entry(blend: .additive, flags: flags(PLMatSkipEmpty), samplesMain: false, placeholder: false,
                                 passes: [ProgramPass(vertex: "vs_brush_ex", fragment: "fs_space")]),

    // Sparks.shader: `Blend One One`, Cull Off. _EmissionGain is the named field; the rest in declaration order
    // (shader defaults: 1, 3, 3, 5, 1).
    "Brush/Special/Sparks": Entry(blend: .additive, flags: flags(PLMatSkipEmpty), samplesMain: true, placeholder: false,
                                  passes: [ProgramPass(vertex: "vs_sparks", fragment: "fs_sparks")],
                                  floatParams: [FloatParam("DisplacementAmount", 1), FloatParam("DisplacementExponent", 3),
                                                FloatParam("StretchDistortionExponent", 3), FloatParam("NumSides", 5),
                                                FloatParam("Speed", 1)]),

    // TaperedHueShift.shader: opaque cut-out (Queue AlphaTest), Cull Off, fog. _Cutoff is the named field (0.5).
    "Brush/Special/TaperedHueShift": Entry(blend: .cutout, flags: 0, samplesMain: true, placeholder: false,
                                           passes: [ProgramPass(vertex: "vs_brush_ex", fragment: "fs_taperedhueshift")]),

    // Wind.shader: `Blend One One`, Cull Off. _Speed (default 1) scrolls the texture. (Declares _AlphaMask, never samples it.)
    "Brush/Special/Wind": Entry(blend: .additive, flags: flags(PLMatSkipEmpty), samplesMain: true, placeholder: false,
                                passes: [ProgramPass(vertex: "vs_brush_ex", fragment: "fs_wind")],
                                floatParams: [FloatParam("Speed", 1)]),

    // BubbleWand.shader (surface shader, StandardSpecular): `Blend One One`, Cull Off, ZWrite Off. Defaults 1, 1, 1.
    "Brush/Special/BubbleWand": Entry(blend: .additive, flags: flags(PLMatSkipEmpty), samplesMain: true, placeholder: false,
                                      passes: [ProgramPass(vertex: "vs_bubblewand", fragment: "fs_bubblewand")],
                                      floatParams: [FloatParam("ScrollRate", 1), FloatParam("ScrollJitterIntensity", 1),
                                                    FloatParam("ScrollJitterFrequency", 1)]),

    // TubeUnlit (experimental Test brush) has no material upstream, so its descriptor's shader is nil and the key is "".
    // `ShaderCatalog.entry(forShader:)` does not look nil up yet (it needs `entries[name ?? ""]`); until it does the
    // brush draws with the lit fallback slot. The entry itself: opaque, vertex colour only, no light.
    "": Entry(blend: .opaque, flags: flags(PLMatOpaqueAlpha), samplesMain: false, placeholder: false),
  ]
}
