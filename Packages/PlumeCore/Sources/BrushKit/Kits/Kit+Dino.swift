// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// The Dinosaur Valley theme: a T. rex, a long-neck whose neck you draw, triceratops, a pterodactyl flock, a smoking
// volcano, ferns and cycads, a nest with a hatching egg and a fossil dig. Builders:
// StrokeKit/Castle/Kits/CastleBuilder+Dino.swift.

import simd

public extension KitThemeID { static let dino = KitThemeID("dino") }

extension KitRegistry {
  static let dinoTheme = KitTheme(.dino, "Dinosaur Valley", .nature, "Dinosaurs, a volcano, ferns and a nest of eggs")

  static let dinoSpecs: [KitPieceSpec] = [
    KitPieceSpec("dinoTrex", "T. Rex", .dino, .point, sound: .earth, beat: 5.0,
                 hint: "Tap, or draw where it stomps", color: SIMD3(0.42, 0.62, 0.30)),
    KitPieceSpec("dinoSauropod", "Long Neck", .dino, .ramp(up: 4.5, forward: 4), sound: .earth, beat: 1.0,
                 hint: "Draw the neck, from the body up to the head", color: SIMD3(0.50, 0.66, 0.62)),
    KitPieceSpec("dinoTriceratops", "Triceratops", .dino, .point, sound: .earth, beat: 4.2,
                 hint: "Tap, or draw where the herd walks", color: SIMD3(0.78, 0.52, 0.30)),
    KitPieceSpec("dinoPterodactyl", "Pterodactyls", .dino, .air(8), sound: .cloth, beat: 3.4,
                 hint: "Draw in the air where they fly", color: SIMD3(0.74, 0.40, 0.30)),
    KitPieceSpec("dinoVolcano", "Volcano", .dino, .up(6), sound: .stone, beat: 1.2,
                 hint: "Draw upwards: the volcano is as tall as the stroke", color: SIMD3(0.42, 0.35, 0.32)),
    KitPieceSpec("dinoFerns", "Ferns", .dino, .point, sound: .leaves, beat: 1.8, color: SIMD3(0.32, 0.62, 0.26)),
    KitPieceSpec("dinoNest", "Egg Nest", .dino, .point, sound: .wood, beat: 3.6, color: SIMD3(0.92, 0.89, 0.76)),
    KitPieceSpec("dinoFossil", "Fossil Dig", .dino, .run(6), sound: .stone, beat: 1.0,
                 hint: "Draw from the tail to the skull", color: SIMD3(0.93, 0.89, 0.78)),
  ]
}
