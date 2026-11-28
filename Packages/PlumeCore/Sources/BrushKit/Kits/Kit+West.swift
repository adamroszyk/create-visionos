// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// The Wild West theme: a main street of false-front buildings, a water tower, cacti, covered wagons, a railroad
// and a steam train, a windpump and red-rock mesas. Builders in StrokeKit/Castle/Kits/CastleBuilder+West.swift.

import simd

public extension KitThemeID { static let west = KitThemeID("west") }

extension KitRegistry {
  static let westTheme = KitTheme(.west, "Wild West", .adventure, "A main street, a steam train, cacti and mesas")

  static let westSpecs: [KitPieceSpec] = [
    KitPieceSpec("westStreet", "Main Street", .west, .run(6), sound: .wood, beat: 3.4,
                 hint: "Draw along the street", color: SIMD3(0.80, 0.62, 0.44)),
    KitPieceSpec("westTrain", "Steam Train", .west, .run(7), sound: .metal, beat: 4.2,
                 hint: "Draw where it runs: the engine leads", color: SIMD3(0.22, 0.42, 0.36)),
    KitPieceSpec("westRailroad", "Railroad", .west, .run(7), sound: .metal, beat: 1.1,
                 hint: "Draw along the ground: the track follows curves", color: SIMD3(0.46, 0.32, 0.22)),
    KitPieceSpec("westWaterTower", "Water Tower", .west, .up(6), sound: .wood, beat: 1.2,
                 color: SIMD3(0.58, 0.40, 0.26)),
    KitPieceSpec("westWindpump", "Windpump", .west, .up(6), sound: .metal, beat: 1.1,
                 color: SIMD3(0.80, 0.24, 0.17)),
    KitPieceSpec("westWagon", "Covered Wagon", .west, .point, sound: .wood, beat: 6.5,
                 hint: "Tap, or draw where they roll", color: SIMD3(0.95, 0.91, 0.81)),
    KitPieceSpec("westCactus", "Cacti", .west, .point, sound: .leaves, beat: 2.2,
                 hint: "Tap, or draw along the ground", color: SIMD3(0.36, 0.58, 0.32)),
    KitPieceSpec("westMesa", "Mesa", .west, .run(6), sound: .earth, beat: 1.4,
                 hint: "Draw along the ridge", color: SIMD3(0.78, 0.40, 0.25)),
  ]
}
