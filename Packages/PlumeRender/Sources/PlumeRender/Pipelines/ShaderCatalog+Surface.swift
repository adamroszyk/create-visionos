// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// ShaderCatalog entries: bespoke surfaces: Toon, TubeToonInverted, Faceted, Disco, Hypercolor, WigglyGraphite,
// DiamondHull, LightWire. One entry per Unity shader name (`Brush/Special/Fire`, ...). The entry points live in
// Shaders/Surface.metal; see ShaderCatalog.swift for what an `Entry` carries.
//
// `vs_brush_ex` (Brush.metal) is the vertex stage of the shaders whose upstream vertex function animates nothing.
// Every fragment here is custom, so `flags` stay 0 (they only steer the generic `fs_brush`); `samplesMain` decides
// whether the descriptor's `_MainTex` is bound.

import Foundation
import PlumeShaderTypes

extension ShaderCatalog {
  static let surfaceEntries: [String: Entry] = [
    // Toon.shader: two passes. Fill (`Cull Back`) with the vertex colour + 0.2 * normal.y, then the inverted-hull
    // outline (`Cull Front`) in black, its width clamped in NDC by `_OutlineMax` (0.005, the shader default; the
    // material and the exportManifest only repeat it). No texture is sampled.
    "Brush/Special/Toon": Entry(
      blend: .opaque, flags: 0, samplesMain: false, placeholder: false,
      passes: [ProgramPass(vertex: "vs_toon_fill", fragment: "fs_toon_fill", cull: .back),
               ProgramPass(vertex: "vs_toon_outline", fragment: "fs_toon_outline", cull: .front)],
      floatParams: [FloatParam("OutlineMax", 0.005)]),

    // TubeToonInverted.shader: black tube (`Cull Back`), coloured inflated hull behind it (`Cull Front`).
    "Brush/Special/TubeToonInverted": Entry(
      blend: .opaque, flags: 0, samplesMain: false, placeholder: false,
      passes: [ProgramPass(vertex: "vs_tubetoon", fragment: "fs_tubetoon_black", cull: .back),
               ProgramPass(vertex: "vs_tubetoon_edge", fragment: "fs_tubetoon_color", cull: .front)]),

    // Faceted.shader (FacetedTube): `Cull Back`, derivative facet normal as colour.
    "Brush/Special/Faceted": Entry(
      blend: .opaque, flags: 0, samplesMain: false, placeholder: false,
      passes: [ProgramPass(vertex: "vs_brush_ex", fragment: "fs_faceted", cull: .back)]),

    // Disco.shader: `Cull Back`. `_Color` (black), `_SpecColor` and `_Shininess` come through the named material
    // fields. The material has no texture (`_MainTex` stays white).
    "Brush/Disco": Entry(
      blend: .opaque, flags: 0, samplesMain: false, placeholder: false,
      passes: [ProgramPass(vertex: "vs_disco", fragment: "fs_disco", cull: .back)]),

    // HypercolorDoubleSided.shader: `Cull Off`, cut-out at `_Cutoff`; `_SpecColor`, `_Shininess`, `_Cutoff` through the
    // named fields. BumpHeightScale is Unity's import-time `heightScale` (Hypercolor `normal.png`: 0.066, Sobel):
    // the bump map is a height map and Plume converts it per fragment (`surfHeightNormal`).
    "Brush/Special/HypercolorDoubleSided": Entry(
      blend: .cutout, flags: 0, samplesMain: true, placeholder: false,
      passes: [ProgramPass(vertex: "vs_hypercolor", fragment: "fs_hypercolor_double")],
      floatParams: [FloatParam("BumpHeightScale", 0.066)]),
    // HypercolorSingleSided.shader: the same with `Cull Back` and no back-face normal flip.
    "Brush/Special/HypercolorSingleSided": Entry(
      blend: .cutout, flags: 0, samplesMain: true, placeholder: false,
      passes: [ProgramPass(vertex: "vs_hypercolor", fragment: "fs_hypercolor_single", cull: .back)],
      floatParams: [FloatParam("BumpHeightScale", 0.066)]),

    // WigglyGraphiteDoubleSided.shader: `Cull Off`, flip-book frame from `_Time.y * 12`, cut-out at `_Cutoff`.
    // `_SecondaryTex` is declared but never sampled (the single-sided variant reads `_MainTex` for it).
    "Brush/Special/WigglyGraphiteDoubleSided": Entry(
      blend: .cutout, flags: 0, samplesMain: true, placeholder: false,
      passes: [ProgramPass(vertex: "vs_brush_ex", fragment: "fs_wigglygraphite_double")]),
    // WigglyGraphiteSingleSided.shader: `Cull Back`.
    "Brush/Special/WigglyGraphiteSingleSided": Entry(
      blend: .cutout, flags: 0, samplesMain: true, placeholder: false,
      passes: [ProgramPass(vertex: "vs_brush_ex", fragment: "fs_wigglygraphite_single", cull: .back)]),

    // DiamondHull.shader: `Blend One One`, `ZWrite Off`, `Cull Off`, fog off. `_MainTex` is the film thickness map.
    "Brush/Special/DiamondHull": Entry(
      blend: .additive, flags: 0, samplesMain: true, placeholder: false,
      passes: [ProgramPass(vertex: "vs_brush_ex", fragment: "fs_diamondhull")]),

    // LightWire.shader: `Cull Back`. `maintexture.png` is assigned but never sampled.
    "Brush/Special/LightWire": Entry(
      blend: .opaque, flags: 0, samplesMain: false, placeholder: false,
      passes: [ProgramPass(vertex: "vs_lightwire", fragment: "fs_lightwire", cull: .back)]),
  ]
}
