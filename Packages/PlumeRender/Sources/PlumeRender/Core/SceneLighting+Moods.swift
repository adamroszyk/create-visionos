// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// Times of day for the light rig (docs/release/v1-plan.md idea 5): a warm golden hour and a dusk in which the
// procedural pieces' windows glow ("Plume/Kit" lights emissive faces as the light dims). No fog: they are for
// passthrough as well as the immersive scenes.

import simd

extension SceneLighting {
  /// Low warm sun from the side, a cool sky fill.
  public static let golden = SceneLighting(
    light0Dir: SIMD4(simd_normalize(SIMD3<Float>(0.65, 0.42, -0.62)), 0), light0Color: SIMD4(1.08, 0.80, 0.55, 1),
    light1Dir: SIMD4(simd_normalize(SIMD3<Float>(-0.5, 0.7, 0.5)), 0), light1Color: SIMD4(0.22, 0.27, 0.40, 1),
    ambientColor: SIMD4(0.36, 0.32, 0.33, 1))

  /// The sun just down: a dim rose key, blue sky light, a dark ambient. Lit windows read from across the room.
  public static let dusk = SceneLighting(
    light0Dir: SIMD4(simd_normalize(SIMD3<Float>(0.7, 0.3, -0.6)), 0), light0Color: SIMD4(0.62, 0.40, 0.36, 1),
    light1Dir: SIMD4(simd_normalize(SIMD3<Float>(-0.4, 0.8, 0.4)), 0), light1Color: SIMD4(0.20, 0.25, 0.46, 1),
    ambientColor: SIMD4(0.20, 0.19, 0.27, 1))

  /// A rig by name: "day" (passthrough Standard), "golden", "dusk".
  public static func mood(_ name: String) -> SceneLighting? {
    switch name {
    case "day": .passthrough
    case "golden": .golden
    case "dusk": .dusk
    default: nil
    }
  }
}
