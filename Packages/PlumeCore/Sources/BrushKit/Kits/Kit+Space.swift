// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// The Space Station theme: a rocket on its pad, habitat domes, solar panels, a radar dish, a six-wheeled rover,
// astronauts, cratered moon ground and a flying saucer. Builders: StrokeKit/Castle/Kits/CastleBuilder+Space.swift.

import simd

public extension KitThemeID { static let space = KitThemeID("space") }

extension KitRegistry {
  static let spaceTheme = KitTheme(.space, "Space Station", .scifi, "A rocket, moon domes, a rover and astronauts")

  static let spaceSpecs: [KitPieceSpec] = [
    KitPieceSpec("spaceRocket", "Rocket", .space, .up(7), sound: .metal, beat: 1.2,
                 hint: "Draw upwards: the rocket is as tall as the stroke", color: SIMD3(0.94, 0.94, 0.96)),
    KitPieceSpec("spaceHabitat", "Habitat", .space, .run(6), sound: .metal, beat: 3.8,
                 hint: "Draw along the ground: domes linked by tubes", color: SIMD3(0.92, 0.93, 0.95)),
    KitPieceSpec("spaceSolar", "Solar Panels", .space, .run(5), sound: .glass, beat: 1.7,
                 color: SIMD3(0.16, 0.30, 0.62)),
    KitPieceSpec("spaceDish", "Radar Dish", .space, .point, sound: .metal, beat: 4.5,
                 color: SIMD3(0.93, 0.93, 0.93)),
    KitPieceSpec("spaceRover", "Moon Rover", .space, .point, sound: .metal, beat: 4.0,
                 hint: "Tap, or draw where it drives", color: SIMD3(0.96, 0.74, 0.22)),
    KitPieceSpec("spaceAstronauts", "Astronauts", .space, .point, sound: .cloth, beat: 1.6,
                 color: SIMD3(0.95, 0.95, 0.97)),
    KitPieceSpec("spaceGround", "Moon Ground", .space, .loop(3.2, 2.6), sound: .sand, beat: 2.0,
                 hint: "Draw a loop: cratered moon ground", color: SIMD3(0.72, 0.72, 0.74)),
    KitPieceSpec("spaceUFO", "Flying Saucer", .space, .point, sound: .magic, beat: 4.8,
                 color: SIMD3(0.62, 0.78, 0.84)),
  ]
}
