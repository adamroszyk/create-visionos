// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// Names that come from data, translated at the moment they are shown. Brush, scene and palette names stay English
// everywhere inside Plume (they are looked up, compared and saved by those names); only the text a person reads goes
// through here. The translations are hand-added keys in Localizable.xcstrings (the compiler cannot see them). A name
// with no translation shows as it is, so an experimental brush or a new scene is never blank. Sample sketch titles and
// artists are artwork credits and never translated.

import BrushKit
import Foundation

enum DisplayNames {
  /// The translation of an English name from data (a brush, a scene, a palette label), or the name itself.
  nonisolated static func localized(_ english: String, bundle: Bundle = .main) -> String {
    guard !english.isEmpty else { return english }
    return bundle.localizedString(forKey: english, value: english, table: nil)
  }

  static func brush(_ brush: BrushDescriptor) -> String { localized(brush.displayName) }

  static func scene(_ preset: EnvironmentPreset) -> String { localized(preset.displayName) }
}
