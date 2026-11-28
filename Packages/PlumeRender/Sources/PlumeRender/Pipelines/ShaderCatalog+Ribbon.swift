// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// ShaderCatalog entries: additive flow ribbons: Streamers, Rainbow, Comet, Fire, Plasma, Electricity, HyperGrid, DanceFloor, Wireframe.
// One entry per Unity shader name (`Brush/Special/Fire`, ...). The entry points live in Shaders/Ribbons.metal.
// See ShaderCatalog.swift for what an `Entry` carries.

import Foundation
import PlumeShaderTypes

extension ShaderCatalog {
  /// `vs_brush_ex`: the plain vertex stage (colour and uv through) for the shaders whose upstream vertex function does nothing else.
  private static let plainVertex = "vs_brush_ex"

  static let ribbonEntries: [String: Entry] = [
    // Fire.shader: Blend One One, ZWrite Off, Cull Off. Reads _Scroll1/_Scroll2/_DisplacementIntensity/_EmissionGain
    // through the named material fields.
    "Brush/Special/Fire": Entry(blend: .additive, flags: 0, samplesMain: true, placeholder: false,
                                passes: [ProgramPass(vertex: "vs_ribbon_bloom", fragment: "fs_fire")]),

    // Streamers.shader: Blend One One, Cull Off. _EmissionGain (named field) scales the fragment, no bloomColor.
    "Brush/Special/Streamers": Entry(blend: .additive, flags: 0, samplesMain: true, placeholder: false,
                                     passes: [ProgramPass(vertex: plainVertex, fragment: "fs_streamers")]),

    // Rainbow.shader (desktop SubShader, LOD 201): fully procedural, no texture is sampled; the FFT texture is read with music.
    "Brush/Special/Rainbow": Entry(blend: .additive, flags: 0, samplesMain: false, placeholder: false,
                                   passes: [ProgramPass(vertex: plainVertex, fragment: "fs_rainbow")]),

    // Comet.shader: MainTex is the scrolled noise, AlphaMask (gradient.png, 64x1, clamped) the colour ramp. _Speed is the named `speed`.
    "Brush/Special/Comet": Entry(blend: .additive, flags: 0, samplesMain: true, placeholder: false,
                                 passes: [ProgramPass(vertex: "vs_comet", fragment: "fs_comet")]),

    // Plasma.shader. Float parameter 0 is the u scale of `_MainTex_ST` (Plasma.mat: tiling 0.5, 1): the descriptor does
    // not record texture tiling, and the vertex stage upstream applies it (TRANSFORM_TEX).
    "Brush/Special/Plasma": Entry(blend: .additive, flags: 0, samplesMain: true, placeholder: false,
                                  passes: [ProgramPass(vertex: plainVertex, fragment: "fs_plasma")],
                                  floatParams: [FloatParam("MainTexScaleU", 0.5)]),

    // Electricity.shader: three passes (vert_1/2/3 differ in the noise frequency offset), one shared fragment, Blend One One.
    // `_MainTex` is assigned upstream but never sampled. Needs the strokeOffset family (uv1 = offset to the edge).
    "Brush/Special/Electricity": Entry(blend: .additive, flags: 0, samplesMain: false, placeholder: false,
                                       passes: [ProgramPass(vertex: "vs_electricity_1", fragment: "fs_electricity"),
                                                ProgramPass(vertex: "vs_electricity_2", fragment: "fs_electricity"),
                                                ProgramPass(vertex: "vs_electricity_3", fragment: "fs_electricity")]),

    // HyperGrid.shader: Blend One One, lifetime-quad family; _TintColor is the named `tintColor`.
    "Brush/Special/HyperGrid": Entry(blend: .additive, flags: 0, samplesMain: true, placeholder: false,
                                     passes: [ProgramPass(vertex: "vs_hypergrid", fragment: "fs_hypergrid")]),

    // DanceFloor.shader: the Category state is commented out upstream, so it is opaque with ZWrite On (Cull Off).
    "Brush/Special/DanceFloor": Entry(blend: .opaque, flags: 0, samplesMain: true, placeholder: false,
                                      passes: [ProgramPass(vertex: "vs_dancefloor", fragment: "fs_dancefloor")]),

    // Wireframe.shader: Blend One One, ZWrite Off, Cull Off; no properties.
    "Brush/Special/Wireframe": Entry(blend: .additive, flags: 0, samplesMain: false, placeholder: false,
                                     passes: [ProgramPass(vertex: plainVertex, fragment: "fs_wireframe")]),
  ]
}
