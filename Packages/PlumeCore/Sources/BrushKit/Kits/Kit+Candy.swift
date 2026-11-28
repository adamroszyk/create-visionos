// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// Candy Land: a gingerbread house, lollipop trees, a candy-cane fence, a cupcake tower, gumdrop hills, a chocolate
// river, an ice-cream tower and a peppermint path. Builders: StrokeKit/Castle/Kits/CastleBuilder+Candy.swift.

import simd

public extension KitThemeID { static let candy = KitThemeID("candy") }

extension KitRegistry {
  static let candyTheme = KitTheme(.candy, "Candy Land", .toys, "Gingerbread, lollipops, gumdrops and a chocolate river")

  static let candySpecs: [KitPieceSpec] = [
    KitPieceSpec("candyGingerbread", "Gingerbread House", .candy, .point, sound: .wood, beat: 5.5,
                 color: SIMD3(0.66, 0.4, 0.2)),
    KitPieceSpec("candyLollipops", "Lollipop Trees", .candy, .point, sound: .glass, beat: 2.0,
                 color: SIMD3(0.95, 0.3, 0.55)),
    KitPieceSpec("candyCaneFence", "Candy-Cane Fence", .candy, .run(6), sound: .glass, beat: 0.9,
                 color: SIMD3(0.9, 0.14, 0.2)),
    KitPieceSpec("candyCupcakes", "Cupcake Tower", .candy, .up(7), sound: .snow, beat: 1.4,
                 color: SIMD3(0.98, 0.6, 0.76)),
    KitPieceSpec("candyGumdrops", "Gumdrop Hills", .candy, .run(6), sound: .snow, beat: 1.5,
                 color: SIMD3(0.45, 0.82, 0.45)),
    KitPieceSpec("candyChocolateRiver", "Chocolate River", .candy, .run(8), sound: .water, beat: 1.6,
                 color: SIMD3(0.42, 0.24, 0.14)),
    KitPieceSpec("candyIceCream", "Ice-Cream Tower", .candy, .up(7), sound: .snow, beat: 1.3,
                 color: SIMD3(0.62, 0.9, 0.76)),
    KitPieceSpec("candyPeppermintPath", "Peppermint Path", .candy, .run(6), sound: .glass, beat: 1.2,
                 color: SIMD3(0.92, 0.18, 0.22)),
  ]
}
