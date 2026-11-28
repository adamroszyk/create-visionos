// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// ShaderCatalog entries: Standard lighting: StandardDoubleSided / StandardSingleSided (the scene light rig is
// SceneLighting.swift). One entry per Unity shader name. The entry points live in Shaders/Standard.metal.
// See ShaderCatalog.swift for what an `Entry` carries.

import Foundation
import PlumeShaderTypes

extension ShaderCatalog {
  /// The desktop SubShader of both shaders is a StandardSpecular surface shader with `alphatest:_Cutoff` (queue
  /// AlphaTest: depth is written). Everything it reads is a named material field (`_Color`, `_SpecColor`,
  /// `_Shininess`, `_Cutoff`) plus `_MainTex` and `_BumpMap`, so the entries carry no per-shader parameters. The flags
  /// only describe the material (lit, tinted cut-out); the custom fragments do the work.
  private static func standard(cull: PassCull, fragment: String) -> Entry {
    Entry(blend: .cutout, flags: flags(PLMatCutout, PLMatOpaqueAlpha, PLMatTint, PLMatLit), samplesMain: true,
          placeholder: false, passes: [ProgramPass(vertex: "vs_brush_ex", fragment: fragment, cull: cull)])
  }

  static let lightingEntries: [String: Entry] = [
    // StandardDoubleSided.shader: Cull Off, the back face's tangent-space normal is flipped (VFACE).
    "Brush/StandardDoubleSided": standard(cull: .none, fragment: "fs_standard_double"),
    // StandardSingleSided.shader: Cull Back.
    "Brush/StandardSingleSided": standard(cull: .back, fragment: "fs_standard_single"),
  ]
}
