// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// Downtown: a skyscraper, brownstones, a street, cars, a park, street lamps, a suspension bridge and a food truck.
// Builders: StrokeKit/Castle/Kits/CastleBuilder+City.swift.

import simd

public extension KitThemeID { static let city = KitThemeID("city") }

extension KitRegistry {
  static let cityTheme = KitTheme(.city, "Downtown", .city, "Skyscrapers, brownstones, streets and a bridge")

  static let citySpecs: [KitPieceSpec] = [
    KitPieceSpec("citySkyscraper", "Skyscraper", .city, .up(9), sound: .glass, beat: 0.8,
                 color: SIMD3(0.72, 0.78, 0.84)),
    KitPieceSpec("cityBrownstones", "Brownstones", .city, .run(6), sound: .brick, beat: 2.3,
                 hint: "Draw along the street", color: SIMD3(0.62, 0.36, 0.27)),
    KitPieceSpec("cityStreet", "Street", .city, .run(8), sound: .stone, beat: 1.2, color: SIMD3(0.78, 0.77, 0.74)),
    KitPieceSpec("cityCars", "Cars", .city, .point, sound: .metal, beat: 3.3, hint: "Tap, or draw where they drive",
                 color: SIMD3(0.82, 0.2, 0.2)),
    KitPieceSpec("cityPark", "Park", .city, .point, sound: .leaves, beat: 3.0, hint: "Tap, or draw along the ground",
                 color: SIMD3(0.36, 0.64, 0.3)),
    KitPieceSpec("cityLamps", "Street Lamps", .city, .run(6), sound: .metal, beat: 3.0, hint: "Draw along the kerb",
                 color: SIMD3(0.2, 0.32, 0.26)),
    KitPieceSpec("cityBridge", "Suspension Bridge", .city, .air(12), sound: .metal, beat: 0.8,
                 hint: "Draw along the deck", color: SIMD3(0.84, 0.3, 0.18)),
    KitPieceSpec("cityFoodTruck", "Food Truck", .city, .point, sound: .metal, beat: 5.5,
                 hint: "Tap, or draw where it parks", color: SIMD3(0.35, 0.72, 0.86)),
  ]
}
