// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// The Coral Reef theme (Nature): coral, kelp, a school of fish, anemones, a giant clam, jellyfish, a submarine and
// a sunken ship. Builders: StrokeKit/Castle/Kits/CastleBuilder+Reef.swift.

import simd

public extension KitThemeID { static let reef = KitThemeID("reef") }

extension KitRegistry {
  static let reefTheme = KitTheme(.reef, "Coral Reef", .nature, "Coral, kelp, fish and a sunken ship")

  static let reefSpecs: [KitPieceSpec] = [
    KitPieceSpec("reefCoral", "Coral", .reef, .point, sound: .stone, beat: 2.0,
                 hint: "Tap, or draw along the seabed", color: SIMD3(0.98, 0.45, 0.42)),
    KitPieceSpec("reefKelp", "Kelp", .reef, .up(7), sound: .leaves, beat: 1.2, color: SIMD3(0.46, 0.60, 0.22)),
    KitPieceSpec("reefFish", "Fish School", .reef, .air(8), sound: .water, beat: 0.8,
                 hint: "Draw where they swim", color: SIMD3(0.98, 0.60, 0.16)),
    KitPieceSpec("reefAnemones", "Anemones", .reef, .run(5), sound: .stone, beat: 1.4,
                 hint: "Draw along the seabed", color: SIMD3(0.90, 0.38, 0.64)),
    KitPieceSpec("reefClam", "Giant Clam", .reef, .point, sound: .stone, beat: 4.5,
                 hint: "Tap, or draw along the seabed", color: SIMD3(0.34, 0.52, 0.94)),
    KitPieceSpec("reefJellyfish", "Jellyfish", .reef, .air(6), sound: .water, beat: 2.2,
                 hint: "Draw where they drift", color: SIMD3(0.90, 0.56, 0.92)),
    KitPieceSpec("reefSubmarine", "Submarine", .reef, .air(8), sound: .metal, beat: 1.5,
                 hint: "Draw its course, it ends where you stop", color: SIMD3(0.98, 0.82, 0.20)),
    KitPieceSpec("reefShipwreck", "Shipwreck", .reef, .point, sound: .wood, beat: 10,
                 hint: "Tap to sink it in the sand", color: SIMD3(0.52, 0.46, 0.36)),
  ]
}
