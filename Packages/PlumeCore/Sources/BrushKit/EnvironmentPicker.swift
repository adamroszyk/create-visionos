// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// The environment picker (gap analysis 09, ENV-15): which presets a user can choose, in what order, and
// what unknown GUIDs do. Ported from `Manifest.asset` (the 12 environments of Tilt Brush's lighting
// pop-up, `LightingPopUpWindow.cs`) and `EnvironmentCatalog.cs` / `SaveLoadScript.cs:552-565`.

import Foundation

extension EnvironmentCatalog {
  /// The 12 selectable environments in `Manifest.asset` order. `Hot`, `NoLights` and `Example` exist as
  /// presets (old sketches can name them) but are in no manifest, so the picker never offers them.
  public static let pickerNames = [
    "Standard", "NightSky", "Space", "DressForm", "Pedestal", "Snowman",
    "PinkLemonade", "Pistachio", "Illustrative", "Black", "White", "Blue",
  ]

  /// The pickable presets of `all`, in picker order (a name missing from `all` is skipped).
  public static func pickerPresets(from all: [EnvironmentPreset]) -> [EnvironmentPreset] {
    pickerNames.compactMap { name in all.first { $0.name == name } }
  }

  /// The preset a sketch file names, or nil when it is unknown or not selectable. Upstream then logs
  /// "Unknown preset" and keeps the current environment (`SaveLoadScript.cs:552-565`).
  public static func selectablePreset(guid: UUID, in all: [EnvironmentPreset]) -> EnvironmentPreset? {
    pickerPresets(from: all).first { $0.guid == guid }
  }
}

extension EnvironmentPreset {
  /// The name the picker shows ("Dress Form", "Night Sky").
  public var displayName: String { description ?? name }
}
