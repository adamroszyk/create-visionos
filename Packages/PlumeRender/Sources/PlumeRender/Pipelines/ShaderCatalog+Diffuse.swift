// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// ShaderCatalog entries: Lambert surfaces: Diffuse, DiffuseOpaque, FlatLit, pinched markers, Petal, Blocks, Poly,
// and the fogged unlit cut-outs (Unlit, CelVinyl).
// One entry per Unity shader name. The entry points live in Shaders/Diffuse.metal.
// See ShaderCatalog.swift for what an `Entry` carries.
//
// `PLMatLit` is set on every shader the scene lights reach: the custom fragments ignore it, it only keeps
// `MaterialSlot.isLit` truthful. `PLMatShaderFlag0` means "double sided" for fs_diffuse (flip the normal on back
// faces, `o.Normal = float3(0, 0, vface)`) and "blend" for fs_pbr. `cull: .back` is set on exactly the passes whose
// upstream shader says `Cull Back` (DiffuseSingleSided, DiffuseOpaqueSingleSided, FlatLit's default, Blocks Basic
// and Gem).

import Foundation
import PlumeShaderTypes

extension ShaderCatalog {
  static let diffuseEntries: [String: Entry] = [
    // DiffuseDoubleSided.shader: textured cut-out Lambert, `Cull Off`, queue AlphaTest. _Color, _MainTex, _Cutoff (named fields).
    "Brush/DiffuseDoubleSided": Entry(
      blend: .cutout, flags: flags(PLMatCutout, PLMatOpaqueAlpha, PLMatTint, PLMatLit, PLMatShaderFlag0),
      samplesMain: true, placeholder: false,
      passes: [ProgramPass(vertex: "vs_diffuse", fragment: "fs_diffuse", cull: .none)]),
    // DiffuseSingleSided.shader: the same without the normal flip, `Cull Back`.
    "Brush/DiffuseSingleSided": Entry(
      blend: .cutout, flags: flags(PLMatCutout, PLMatOpaqueAlpha, PLMatTint, PLMatLit),
      samplesMain: true, placeholder: false,
      passes: [ProgramPass(vertex: "vs_diffuse", fragment: "fs_diffuse", cull: .back)]),
    // DiffuseOpaqueDoubleSided.shader (Flat, MatteHull via DiffuseDoubleSided): `_Color * vertex colour`, no texture, `Cull Off`.
    "Brush/DiffuseOpaqueDoubleSided": Entry(
      blend: .opaque, flags: flags(PLMatOpaqueAlpha, PLMatTint, PLMatLit, PLMatShaderFlag0),
      samplesMain: false, placeholder: false,
      passes: [ProgramPass(vertex: "vs_diffuse", fragment: "fs_diffuse", cull: .none)]),
    // Plume's procedural pieces (not a Tilt Brush shader): Lambert + sky fill + windows that glow at dusk.
    "Plume/Kit": Entry(
      blend: .opaque, flags: flags(PLMatOpaqueAlpha, PLMatTint, PLMatLit),
      samplesMain: false, placeholder: false,
      passes: [ProgramPass(vertex: "vs_diffuse", fragment: "fs_kit", cull: .back)]),
    // Plume's procedural stroke brushes (not a Tilt Brush shader, Shaders/Craft.metal): Lambert + gloss + glow per
    // vertex (texcoord0.xy).
    "Plume/Craft": Entry(
      blend: .opaque, flags: flags(PLMatOpaqueAlpha, PLMatTint, PLMatLit),
      samplesMain: false, placeholder: false,
      passes: [ProgramPass(vertex: "vs_diffuse", fragment: "fs_craft", cull: .back)]),
    // DiffuseOpaqueSingleSided.shader (Lofted, Spikes, EnvironmentDiffuse): `Cull Back`.
    "Brush/DiffuseOpaqueSingleSided": Entry(
      blend: .opaque, flags: flags(PLMatOpaqueAlpha, PLMatTint, PLMatLit),
      samplesMain: false, placeholder: false,
      passes: [ProgramPass(vertex: "vs_diffuse", fragment: "fs_diffuse", cull: .back)]),

    // FlatLit.shader ("3D Printing Brush"): per-triangle normals, Blinn-Phong + SH. Upstream has no `Cull`
    // line (default Cull Back) and blends SrcAlpha/OneMinusSrcAlpha with ZWrite on; drawn opaque (alpha is 1).
    "Brush/FlatLit": Entry(
      blend: .opaque, flags: flags(PLMatOpaqueAlpha, PLMatLit), samplesMain: true, placeholder: false,
      passes: [ProgramPass(vertex: "vs_diffuse", fragment: "fs_flatlit", cull: .back)],
      floatParams: [FloatParam("Smoothness", 0.5), FloatParam("Metallic", 0)]),

    // DiffuseNoTextureDoubleSided.shader (DoubleTaperedFlat): Lambert, `Cull Off`, vertex pinch from the uv1 offset.
    "Brush/Special/DiffuseNoTextureDoubleSided": Entry(
      blend: .opaque, flags: flags(PLMatOpaqueAlpha, PLMatTint, PLMatLit, PLMatShaderFlag0),
      samplesMain: false, placeholder: false,
      passes: [ProgramPass(vertex: "vs_diffuse_taper", fragment: "fs_diffuse", cull: .none)]),
    // DoubleTaperedMarker.shader: unlit vertex colour with fog, `Cull Off`, vertex pinch. The .shader declares no
    // properties (the Scroll/UVTile/Emission values in the .mat are orphans).
    "Brush/Special/DoubleTaperedMarker": Entry(
      blend: .opaque, flags: flags(PLMatOpaqueAlpha), samplesMain: false, placeholder: false,
      passes: [ProgramPass(vertex: "vs_diffuse_taper", fragment: "fs_doubletaperedmarker", cull: .none)]),

    // Petal.shader: StandardSpecular, `Cull Off`, no normal flip. Shininess 0.3 and SpecColor 0.5 are the shader's defaults.
    "Brush/Special/Petal": Entry(
      blend: .opaque, flags: flags(PLMatOpaqueAlpha, PLMatLit), samplesMain: false, placeholder: false,
      passes: [ProgramPass(vertex: "vs_diffuse", fragment: "fs_petal", cull: .none)],
      floatParams: [FloatParam("Shininess", 0.3)],
      colorParams: [ColorParam("SpecColor", SIMD4(0.5, 0.5, 0.5, 0))]),

    // Blocks/Basic (BlocksPaper.shader): StandardSpecular, `Cull Back`.
    "Blocks/Basic": Entry(
      blend: .opaque, flags: flags(PLMatOpaqueAlpha, PLMatLit), samplesMain: false, placeholder: false,
      passes: [ProgramPass(vertex: "vs_diffuse", fragment: "fs_blocks_paper", cull: .back)]),
    // BlocksGem.shader: `Blend One SrcAlpha`, ZWrite Off, `Cull Back`.
    "Blocks/BlocksGem": Entry(
      blend: .oneSrcAlpha, flags: flags(PLMatLit), samplesMain: false, placeholder: false,
      passes: [ProgramPass(vertex: "vs_blocks_gem", fragment: "fs_blocks_gem", cull: .back)],
      floatParams: [FloatParam("Frequency", 1), FloatParam("Jitter", 1), FloatParam("RimIntensity", 0.2),
                    FloatParam("RimPower", 5), FloatParam("Shininess", 0.8)]),
    // BlocksGlass.shader: `Blend One SrcAlpha`, ZWrite Off, `Cull Off`.
    "Blocks/BlocksGlass": Entry(
      blend: .oneSrcAlpha, flags: flags(PLMatLit), samplesMain: false, placeholder: false,
      passes: [ProgramPass(vertex: "vs_diffuse", fragment: "fs_blocks_glass", cull: .none)],
      floatParams: [FloatParam("RimIntensity", 0.2), FloatParam("RimPower", 5), FloatParam("Shininess", 0.8)]),

    // PbrOpaqueDoubleSided.shader / PbrBlendDoubleSided.shader (`alpha:blend` = SrcAlpha/OneMinusSrcAlpha, ZWrite Off).
    "Poly/PbrOpaqueDoubleSided": Entry(
      blend: .opaque, flags: flags(PLMatOpaqueAlpha, PLMatLit), samplesMain: false, placeholder: false,
      passes: [ProgramPass(vertex: "vs_diffuse", fragment: "fs_pbr", cull: .none)],
      floatParams: [FloatParam("MetallicFactor", 1), FloatParam("RoughnessFactor", 1)],
      colorParams: [ColorParam("BaseColorFactor", SIMD4(1, 1, 1, 1))],
      extraTextures: ["BaseColorTex"]),
    "Poly/PbrBlendDoubleSided": Entry(
      blend: .alphaBlend, flags: flags(PLMatLit, PLMatShaderFlag0), samplesMain: false, placeholder: false,
      passes: [ProgramPass(vertex: "vs_diffuse", fragment: "fs_pbr", cull: .none)],
      floatParams: [FloatParam("MetallicFactor", 1), FloatParam("RoughnessFactor", 1)],
      colorParams: [ColorParam("BaseColorFactor", SIMD4(1, 1, 1, 1))],
      extraTextures: ["BaseColorTex"]),

    // Unlit.shader and CelVinyl.shader: unlit textured cut-outs, `Cull Off`; they differ from the generic path only
    // by fog (Unlit fogs the vertex colour before the texture, CelVinyl fogs the textured colour).
    "Brush/Special/Unlit": Entry(
      blend: .cutout, flags: flags(PLMatCutout, PLMatOpaqueAlpha), samplesMain: true, placeholder: false,
      passes: [ProgramPass(vertex: "vs_diffuse", fragment: "fs_unlit", cull: .none)]),
    "Brush/Special/CelVinyl": Entry(
      blend: .cutout, flags: flags(PLMatCutout, PLMatOpaqueAlpha), samplesMain: true, placeholder: false,
      passes: [ProgramPass(vertex: "vs_diffuse", fragment: "fs_celvinyl", cull: .none)]),
  ]
}
