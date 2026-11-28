// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// Winter Wonderland: snowmen, snowy pines, an igloo, a log cabin with a smoking chimney, a frozen rink with
// skaters, a reindeer sled of presents, candy-cane lamp posts hung with garland, and a Christmas tree as tall as
// the stroke. Builders in StrokeKit/Castle/Kits/CastleBuilder+Winter.swift.

import simd

public extension KitThemeID { static let winter = KitThemeID("winter") }

extension KitRegistry {
  static let winterTheme = KitTheme(.winter, "Winter Wonderland", .holidays,
                                    "Snowmen, a log cabin, a skating rink and a Christmas tree")

  static let winterSpecs: [KitPieceSpec] = [
    KitPieceSpec("winterSnowman", "Snowmen", .winter, .point, sound: .snow, beat: 2.4,
                 hint: "Tap, or draw along the ground for a row", color: SIMD3(0.86, 0.16, 0.18)),
    KitPieceSpec("winterPines", "Snowy Pines", .winter, .point, sound: .snow, beat: 2.0,
                 hint: "Tap, or draw along the ground for a row", color: SIMD3(0.16, 0.42, 0.30)),
    KitPieceSpec("winterIgloo", "Igloo", .winter, .point, sound: .snow, beat: 6,
                 hint: "Tap, or draw along the ground for several", color: SIMD3(0.86, 0.93, 1.0)),
    KitPieceSpec("winterCabin", "Log Cabin", .winter, .point, sound: .wood, beat: 8.5,
                 hint: "Tap, or draw along the ground for several", color: SIMD3(0.58, 0.38, 0.23)),
    KitPieceSpec("winterRink", "Ice Rink", .winter, .loop(3.2, 2.6), sound: .snow, beat: 1.5,
                 hint: "Draw a loop: the frozen pond's edge", color: SIMD3(0.66, 0.84, 0.95)),
    KitPieceSpec("winterSled", "Reindeer Sled", .winter, .point, sound: .wood, beat: 6,
                 hint: "Tap, or draw the way it rides", color: SIMD3(0.82, 0.14, 0.16)),
    KitPieceSpec("winterLampPosts", "Candy Lamps", .winter, .run(6), sound: .metal, beat: 2.6,
                 hint: "Draw along the street: posts and garland", color: SIMD3(0.88, 0.12, 0.16)),
    KitPieceSpec("winterTree", "Christmas Tree", .winter, .up(6), sound: .leaves, beat: 1.4,
                 hint: "Draw upwards: as tall as the stroke", color: SIMD3(0.14, 0.44, 0.27)),
  ]
}
