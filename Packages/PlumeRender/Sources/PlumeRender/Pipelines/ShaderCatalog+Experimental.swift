// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// ShaderCatalog entries: experimental brushes under Assets/Resources/X, first half: Digital, Drafting,
// Fairy, Fire 2, Keijiro Tube, Lacewing, Leaky Pen, Lofted (Hue Shift), Marbled Rainbow, Mylar Tube.
// One entry per Unity shader name (`Brush/Special/Fire2`, ...). The entry points live in
// Shaders/Experimental1.metal. See ShaderCatalog.swift for what an `Entry` carries.

import Foundation
import PlumeShaderTypes

extension ShaderCatalog {
  static let experimentalEntries: [String: Entry] = [
    // Digital.shader: Blend One One, ZWrite Off, Cull Off. Reads _EmissionGain (named field). No audio code upstream.
    // `GridFix` is float parameter 0 and not an upstream property: 0 = the literal upstream fragment, which uses the
    // wrong uv and draws nothing on a real stroke (see fs_digital); 1 = the evident intent (square circuit tiles).
    "Brush/Special/Digital": Entry(blend: .additive, flags: 0, samplesMain: false, placeholder: false,
                                   passes: [ProgramPass(vertex: "vs_brush_ex", fragment: "fs_digital")],
                                   floatParams: [FloatParam("GridFix", 1)]),

    // Drafting.shader: Blend One One, ZWrite Off, Cull Off. `_DraftingVisibility01` is a Shader global upstream
    // (SketchControlsScript: Visible 1, Transparent 0.5, Hidden 0); here it is the material float `Visibility01`.
    "Brush/Special/Drafting": Entry(blend: .additive, flags: 0, samplesMain: true, placeholder: false,
                                    passes: [ProgramPass(vertex: "vs_drafting", fragment: "fs_drafting")],
                                    floatParams: [FloatParam("Visibility01", 1)]),

    // Fairy.shader: Blend One One, ZWrite Off, Cull Off. Reads _EmissionGain and `_Time.z`. No audio code upstream.
    "Brush/Special/Fairy": Entry(blend: .additive, flags: 0, samplesMain: false, placeholder: false,
                                 passes: [ProgramPass(vertex: "vs_brush_ex", fragment: "fs_fairy")]),

    // Fire2.shader: Blend One One, ZWrite Off, Cull Off. _Scroll1/_Scroll2/_DisplacementIntensity/_EmissionGain through
    // the named material fields; FlameFadeMin/Max are float parameters 0 and 1; DisplaceTex is extra texture 0.
    "Brush/Special/Fire2": Entry(blend: .additive, flags: 0, samplesMain: true, placeholder: false,
                                 passes: [ProgramPass(vertex: "vs_exp1_bloom", fragment: "fs_fire2")],
                                 floatParams: [FloatParam("FlameFadeMin", 1), FloatParam("FlameFadeMax", 30)],
                                 extraTextures: ["DisplaceTex"]),

    // KeijiroTube.shader: StandardSpecular surface shader, Cull Back. _Color, _SpecColor and _Shininess through the
    // named material fields. The vertex stage pinches the tube with a travelling wave. Not alpha-tested in practice
    // (see fs_keijirotube), so it is an opaque draw.
    "Brush/Special/KeijiroTube": Entry(blend: .opaque, flags: 0, samplesMain: false, placeholder: false,
                                       passes: [ProgramPass(vertex: "vs_keijirotube", fragment: "fs_keijirotube", cull: .back)]),

    // Lacewing.shader: StandardSpecular, alphatest:_Cutoff (material 0.9), Cull Back. BumpMap is the height map the
    // importer ships; SpecTex is extra texture 0.
    "Brush/Special/Lacewing": Entry(blend: .cutout, flags: 0, samplesMain: true, placeholder: false,
                                    passes: [ProgramPass(vertex: "vs_wingwave", fragment: "fs_lacewing", cull: .back)],
                                    extraTextures: ["SpecTex"]),

    // LeakyPen.shader: StandardSpecular, alphatest:_Cutoff, Cull Back. SecondaryTex is extra texture 0.
    "Brush/Special/LeakyPen": Entry(blend: .cutout, flags: 0, samplesMain: true, placeholder: false,
                                    passes: [ProgramPass(vertex: "vs_brush_ex", fragment: "fs_leakypen", cull: .back)],
                                    extraTextures: ["SecondaryTex"]),

    // LoftedHueShift.shader: StandardSpecular, no alpha test, Cull Back. No audio code upstream.
    "Brush/LoftedHueShift": Entry(blend: .opaque, flags: 0, samplesMain: true, placeholder: false,
                                  passes: [ProgramPass(vertex: "vs_brush_ex", fragment: "fs_loftedhueshift", cull: .back)]),

    // MarbledRainbow.shader: StandardSpecular, alphatest:_Cutoff (0.5), Cull Back. Same vertex ripple as Lacewing.
    "Brush/Special/MarbledRainbow": Entry(blend: .cutout, flags: 0, samplesMain: true, placeholder: false,
                                          passes: [ProgramPass(vertex: "vs_wingwave", fragment: "fs_marbledrainbow", cull: .back)],
                                          extraTextures: ["SpecTex"]),

    // MylarTube.shader: StandardSpecular, Cull Back. `_SqueezeAmount` is float parameter 0 (shader default 0.825).
    "Brush/Special/MylarTube": Entry(blend: .opaque, flags: 0, samplesMain: true, placeholder: false,
                                     passes: [ProgramPass(vertex: "vs_mylartube", fragment: "fs_mylartube", cull: .back)],
                                     floatParams: [FloatParam("SqueezeAmount", 0.825)]),
  ]
}
