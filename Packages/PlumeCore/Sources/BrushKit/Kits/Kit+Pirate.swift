// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// The Pirate Cove theme (Adventure): a galleon, a pier, a lighthouse, palms, treasure, a beach shack, the shore and
// a skull-shaped rock. Builders: StrokeKit/Castle/Kits/CastleBuilder+Pirate.swift.

import simd

public extension KitThemeID { static let pirate = KitThemeID("pirate") }

extension KitRegistry {
  static let pirateTheme = KitTheme(.pirate, "Pirate Cove", .adventure, "Ships, a lighthouse and buried treasure")

  static let pirateSpecs: [KitPieceSpec] = [
    KitPieceSpec("pirateShip", "Pirate Ship", .pirate, .point, sound: .wood, beat: 9,
                 hint: "Tap, or draw where it sails", color: SIMD3(0.95, 0.91, 0.80)),
    KitPieceSpec("pirateDock", "Dock", .pirate, .run(6), sound: .wood, beat: 0.9, hint: "Draw along the pier",
                 color: SIMD3(0.68, 0.50, 0.32)),
    KitPieceSpec("pirateLighthouse", "Lighthouse", .pirate, .up(7), sound: .stone, beat: 1.3,
                 color: SIMD3(0.84, 0.20, 0.18)),
    KitPieceSpec("piratePalms", "Palm Trees", .pirate, .point, sound: .leaves, beat: 2.8,
                 hint: "Tap, or draw along the ground", color: SIMD3(0.32, 0.68, 0.28)),
    KitPieceSpec("pirateTreasure", "Treasure", .pirate, .point, sound: .metal, beat: 2.8,
                 hint: "Tap, or draw a treasure trail", color: SIMD3(0.58, 0.33, 0.18)),
    KitPieceSpec("pirateShack", "Beach Shack", .pirate, .point, sound: .wood, beat: 5.5,
                 hint: "Tap, or draw along the shore", color: SIMD3(0.42, 0.72, 0.78)),
    KitPieceSpec("pirateBeach", "Beach", .pirate, .run(7), sound: .sand, beat: 1.6,
                 hint: "Draw along the shore, the sea to your right", color: SIMD3(0.95, 0.85, 0.62)),
    KitPieceSpec("pirateSkullRock", "Skull Rock", .pirate, .point, sound: .stone, beat: 8,
                 hint: "Tap to raise it from the sea", color: SIMD3(0.64, 0.62, 0.60)),
  ]
}
