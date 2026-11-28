// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// The String Catalogs: every key has all six translations (ja, de, fr, zh-Hans, ko, es), each one carries the same
// format arguments as the English, and the names that come from data (brushes, scenes, palette labels) have keys too.
// The catalogs are read from the source tree (the simulator sees the Mac's files); the compiled tables from the app.

import BrushKit
import PlumeUI
import XCTest

@testable import CreativityGym

@MainActor
final class LocalizationTests: XCTestCase {
  static let languages = ["ja", "de", "fr", "zh-Hans", "ko", "es"]

  /// `App/Plume/...` and `App/PlumeWidgets/...` in the source tree.
  private func catalog(_ relative: String, file: StaticString = #filePath) throws -> [String: Any] {
    let app = URL(fileURLWithPath: "\(file)").deletingLastPathComponent().deletingLastPathComponent()
    let data = try Data(contentsOf: app.appendingPathComponent(relative))
    let json = try XCTUnwrap(try JSONSerialization.jsonObject(with: data) as? [String: Any])
    XCTAssertEqual(json["sourceLanguage"] as? String, "en")
    return try XCTUnwrap(json["strings"] as? [String: Any])
  }

  /// Every string a localization holds: the plain value, plural forms and substitution forms.
  private func values(_ localization: [String: Any]) -> [String] {
    var out: [String] = []
    if let unit = localization["stringUnit"] as? [String: Any], let v = unit["value"] as? String { out.append(v) }
    if let variations = localization["variations"] as? [String: Any] {
      for case let forms as [String: Any] in variations.values {
        for case let form as [String: Any] in forms.values { out += values(form) }
      }
    }
    if let subs = localization["substitutions"] as? [String: Any] {
      for case let sub as [String: Any] in subs.values { out += values(sub) }
    }
    return out
  }

  /// The format arguments of a string, ignoring positions ("%1$@" counts as "%@"); substitution tokens are skipped.
  private static func arguments(_ s: String) -> [String] {
    let regex = try! NSRegularExpression(pattern: #"%(?:\d+\$)?(lld|ld|d|@|f)"#)
    return regex.matches(in: s, range: NSRange(s.startIndex..., in: s))
      .map { String(s[Range($0.range(at: 1), in: s)!]) }
      .sorted()
  }

  private func assertComplete(_ relative: String) throws -> [String: Any] {
    let strings = try catalog(relative)
    XCTAssertFalse(strings.isEmpty, relative)
    for (key, value) in strings {
      let entry = try XCTUnwrap(value as? [String: Any], key)
      if entry["shouldTranslate"] as? Bool == false { continue }
      let localizations = entry["localizations"] as? [String: Any] ?? [:]
      for language in Self.languages {
        guard let localization = localizations[language] as? [String: Any] else {
          XCTFail("\(relative): \(language) is missing for \"\(key)\"")
          continue
        }
        let texts = values(localization)
        XCTAssertFalse(texts.isEmpty || texts.contains(where: \.isEmpty), "\(relative): empty \(language) for \"\(key)\"")
        // Plural and substitution forms carry their count through %arg / %#@name@; plain values must match the key.
        if localization["variations"] == nil, localization["substitutions"] == nil, let text = texts.first {
          XCTAssertEqual(Self.arguments(text), Self.arguments(key), "\(relative): \(language) arguments for \"\(key)\"")
        }
        if let unit = localization["stringUnit"] as? [String: Any] {
          XCTAssertEqual(unit["state"] as? String, "translated", "\(relative): \(language) \"\(key)\"")
        }
      }
    }
    return strings
  }

  func testEveryAppKeyHasAllSixTranslations() throws {
    let strings = try assertComplete("CreativityGym/Localizable.xcstrings")
    XCTAssertGreaterThan(strings.count, 250)
  }

  func testEveryWidgetKeyHasAllSixTranslations() throws {
    _ = try assertComplete("PlumeWidgets/Localizable.xcstrings")
  }

  func testPermissionStringsAreTranslated() throws {
    let strings = try assertComplete("CreativityGym/InfoPlist.xcstrings")
    for key in ["NSHandsTrackingUsageDescription", "NSWorldSensingUsageDescription", "NSAccessoryTrackingUsageDescription"] {
      XCTAssertNotNil(strings[key], key)
    }
    // The display name stays "Create Brush" in every language: it is not in the catalog.
    XCTAssertNil(strings["CFBundleDisplayName"])
  }

  /// Names from data are translated where they are shown (DisplayNames, the palette surface), so their keys are added
  /// by hand: the standard brushes, the twelve scenes, the palette's tabs, sections and labels.
  func testNamesFromDataHaveKeys() throws {
    let strings = try catalog("CreativityGym/Localizable.xcstrings")
    let catalog = try BrushCatalog.bundled()
    var names = catalog.pickerBrushes.map(\.displayName)
    names += EnvironmentCatalog.pickerPresets(from: try EnvironmentCatalog.bundled()).map(\.displayName)
    names += PaletteTab.allCases.map(\.title) + BrushCategory.allCases.map(\.title) + ["Recent", "Experimental", "No scene"]
    for name in names {
      XCTAssertNotNil(strings[name], "no key for \"\(name)\"")
    }
  }

  /// The built app carries the compiled tables: a lookup in each language's bundle finds a translation.
  func testCompiledTablesAreInTheApp() throws {
    for language in Self.languages {
      let path = try XCTUnwrap(Bundle.main.path(forResource: language, ofType: "lproj"), "\(language).lproj is missing")
      let bundle = try XCTUnwrap(Bundle(path: path))
      XCTAssertNotEqual(bundle.localizedString(forKey: "Undo", value: nil, table: nil), "Undo", language)
      XCTAssertNotEqual(DisplayNames.localized("Oil Paint", bundle: bundle), "Oil Paint", language)
    }
    XCTAssertEqual(DisplayNames.localized("Some brush nobody translated"), "Some brush nobody translated")
  }
}
