// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// Cherry Blossom: a Japanese garden kit. A pagoda as tall as the stroke, a tunnel of torii gates, cherry trees,
// a red arched bridge, stone lanterns, a raked zen garden, a tea house and a koi pond. Builders in
// StrokeKit/Castle/Kits/CastleBuilder+Japan.swift.

import simd

public extension KitThemeID { static let japan = KitThemeID("japan") }

extension KitRegistry {
  static let japanTheme = KitTheme(.japan, "Cherry Blossom", .history,
                                   "A pagoda, torii gates, cherry trees and a koi pond")

  static let japanSpecs: [KitPieceSpec] = [
    KitPieceSpec("japanPagoda", "Pagoda", .japan, .up(8), sound: .wood, beat: 1.9,
                 hint: "Draw upwards: more tiers the taller", color: SIMD3(0.80, 0.24, 0.16)),
    KitPieceSpec("japanTorii", "Torii Gates", .japan, .run(6), sound: .wood, beat: 1.7,
                 hint: "Draw along the path through the gates", color: SIMD3(0.88, 0.30, 0.14)),
    KitPieceSpec("japanSakura", "Cherry Trees", .japan, .point, sound: .leaves, beat: 3.0,
                 hint: "Tap, or draw along the ground for a row", color: SIMD3(0.98, 0.72, 0.80)),
    KitPieceSpec("japanBridge", "Moon Bridge", .japan, .air(7), sound: .wood, beat: 1.0,
                 hint: "Draw along the deck, end to end", color: SIMD3(0.84, 0.20, 0.14)),
    KitPieceSpec("japanLantern", "Stone Lanterns", .japan, .point, sound: .stone, beat: 2.4,
                 hint: "Tap, or draw along the ground for a row", color: SIMD3(0.72, 0.71, 0.68)),
    KitPieceSpec("japanZenGarden", "Zen Garden", .japan, .loop(3.2, 2.6), sound: .sand, beat: 1.5,
                 hint: "Draw a loop: raked sand and rocks", color: SIMD3(0.91, 0.88, 0.80)),
    KitPieceSpec("japanTeaHouse", "Tea House", .japan, .point, sound: .wood, beat: 7,
                 hint: "Tap, or draw along the ground for several", color: SIMD3(0.34, 0.37, 0.43)),
    KitPieceSpec("japanKoiPond", "Koi Pond", .japan, .loop(3.2, 2.6), sound: .water, beat: 1.5,
                 hint: "Draw a loop: the pond's edge", color: SIMD3(0.26, 0.52, 0.58)),
  ]
}
