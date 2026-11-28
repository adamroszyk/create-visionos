// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// The themes beyond the original Castle family, one line each. Each theme's file (Kit+<Theme>.swift) declares its
// `KitTheme` and specs.

extension KitRegistry {
  static let extraThemes: [KitTheme] = [
    fairyTheme, pirateTheme, westTheme, spaceTheme, reefTheme, dinoTheme, cityTheme, egyptTheme, japanTheme,
    candyTheme, winterTheme,
  ]

  static let extraSpecs: [KitPieceSpec] =
    fairySpecs + pirateSpecs + westSpecs + spaceSpecs + reefSpecs + dinoSpecs + citySpecs + egyptSpecs + japanSpecs
    + candySpecs + winterSpecs
}
