// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// The Ancient Egypt theme: a pyramid, an obelisk, sphinxes, a temple with a pylon gate, palms and an oasis, sand
// dunes with camels, feluccas and the Nile. Builders in StrokeKit/Castle/Kits/CastleBuilder+Egypt.swift.

import simd

public extension KitThemeID { static let egypt = KitThemeID("egypt") }

extension KitRegistry {
  static let egyptTheme = KitTheme(.egypt, "Ancient Egypt", .history, "Pyramids, a sphinx, a temple and the Nile")

  static let egyptSpecs: [KitPieceSpec] = [
    KitPieceSpec("egyptPyramid", "Pyramid", .egypt, .up(6), sound: .stone, beat: 0.9,
                 hint: "Draw upwards: as tall as it rises", color: SIMD3(0.90, 0.80, 0.60)),
    KitPieceSpec("egyptSphinx", "Sphinx", .egypt, .point, sound: .stone, beat: 3.4,
                 hint: "Tap, or draw an avenue of them", color: SIMD3(0.86, 0.70, 0.48)),
    KitPieceSpec("egyptObelisk", "Obelisk", .egypt, .up(6), sound: .stone, beat: 1.0,
                 color: SIMD3(0.78, 0.50, 0.42)),
    KitPieceSpec("egyptTemple", "Temple", .egypt, .run(6), sound: .stone, beat: 2.0,
                 hint: "Draw from the gate inwards", color: SIMD3(0.90, 0.82, 0.66)),
    KitPieceSpec("egyptNile", "Nile", .egypt, .run(8), sound: .water, beat: 1.6,
                 hint: "Draw where the river flows", color: SIMD3(0.24, 0.55, 0.68)),
    KitPieceSpec("egyptFelucca", "Felucca", .egypt, .point, sound: .cloth, beat: 6,
                 hint: "Tap, or draw where they sail", color: SIMD3(0.96, 0.94, 0.88)),
    KitPieceSpec("egyptPalms", "Palms", .egypt, .point, sound: .leaves, beat: 2.4,
                 hint: "Tap for an oasis, or draw a row", color: SIMD3(0.38, 0.62, 0.30)),
    KitPieceSpec("egyptDunes", "Dunes", .egypt, .run(7), sound: .sand, beat: 1.6,
                 hint: "Draw along the crest", color: SIMD3(0.92, 0.76, 0.50)),
  ]
}
