// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// Enchanted Forest: toadstools, a stump house, a wizard tower, crystals, glowing flowers, a stone circle, stepping
// stones and a portal. Builders: StrokeKit/Castle/Kits/CastleBuilder+Fairy.swift.

import simd

public extension KitThemeID { static let fairy = KitThemeID("fairy") }

extension KitRegistry {
  static let fairyTheme = KitTheme(.fairy, "Enchanted Forest", .fantasy,
                                   "Toadstools, a stump house, a wizard tower and a magic portal")

  static let fairySpecs: [KitPieceSpec] = [
    KitPieceSpec("fairyToadstools", "Toadstools", .fairy, .point, sound: .leaves, beat: 2.8,
                 hint: "Tap, or draw a row of them", color: SIMD3(0.86, 0.22, 0.19)),
    KitPieceSpec("fairyStumpHouse", "Stump House", .fairy, .point, sound: .wood, beat: 6.5,
                 hint: "Tap, or draw along a lane", color: SIMD3(0.30, 0.56, 0.62)),
    KitPieceSpec("fairyWizardTower", "Wizard Tower", .fairy, .up(7), sound: .stone, beat: 1.5,
                 color: SIMD3(0.42, 0.30, 0.74)),
    KitPieceSpec("fairyCrystals", "Crystals", .fairy, .point, sound: .glass, beat: 2.6,
                 hint: "Tap, or draw where they grow", color: SIMD3(0.56, 0.76, 0.98)),
    KitPieceSpec("fairyFlowers", "Glow Flowers", .fairy, .run(5), sound: .leaves, beat: 0.85,
                 color: SIMD3(0.84, 0.50, 0.95)),
    KitPieceSpec("fairyStoneCircle", "Stone Circle", .fairy, .loop(3.2, 2.6), sound: .stone, beat: 2.1,
                 hint: "Draw a ring of stones", color: SIMD3(0.64, 0.66, 0.68)),
    KitPieceSpec("fairyPath", "Stepping Stones", .fairy, .run(6), sound: .stone, beat: 0.95,
                 hint: "Draw along the path", color: SIMD3(0.74, 0.71, 0.66)),
    KitPieceSpec("fairyPortal", "Portal", .fairy, .run(4.5), sound: .magic, beat: 1.2,
                 hint: "Draw across the portal", color: SIMD3(0.42, 0.84, 0.90)),
  ]
}
