// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// Help and about (app-model-persistence-spec 7.1 "Help and about", task APP-ACK-01 / REL-10): replay the tutorial,
// the acknowledgements screen that carries the Apache-2.0 attribution for the Tilt Brush code and assets Plume
// is built on, the version, and the privacy and support links.

import SwiftUI

/// Facts about this build, read from the app's Info.plist (set in project.yml, so the release team changes them
/// in one place).
enum ReleaseInfo {
  static var version: String { string("CFBundleShortVersionString") ?? "0" }
  static var build: String { string("CFBundleVersion") ?? "0" }
  /// `PlumePrivacyPolicyURL` in Info.plist; nil until the policy page exists (App Store Connect requires one).
  static var privacyPolicyURL: URL? { url("PlumePrivacyPolicyURL") }
  /// `PlumeSupportURL` in Info.plist.
  static var supportURL: URL? { url("PlumeSupportURL") }

  private static func string(_ key: String) -> String? {
    let s = Bundle.main.object(forInfoDictionaryKey: key) as? String
    return (s?.isEmpty ?? true) ? nil : s
  }

  private static func url(_ key: String) -> URL? {
    guard let s = string(key), let u = URL(string: s), u.scheme == "https" else { return nil }
    return u
  }
}

/// The attribution screen: `NOTICE`, the license, and the lists of assets copied from Tilt Brush.
struct AcknowledgementsView: View {
  @Environment(\.dismiss) private var dismiss

  /// A text file shipped in the app bundle, nil when it is missing.
  static func bundled(_ name: String, subdirectory: String? = nil) -> String? {
    guard let url = Bundle.main.url(forResource: name, withExtension: nil, subdirectory: subdirectory) else { return nil }
    return try? String(contentsOf: url, encoding: .utf8)
  }

  var body: some View {
    NavigationStack {
      ScrollView {
        VStack(alignment: .leading, spacing: 22) {
          section("About", text: Self.bundled("NOTICE") ?? "NOTICE is missing from this build.")
          samples
          disclosure("Apache License 2.0", text: Self.bundled("LICENSE"))
          disclosure("Brush textures and icons copied from Tilt Brush", text: Self.bundled("THIRD_PARTY_ASSETS.md"))
          disclosure("Scene meshes, textures and skies copied from Tilt Brush",
                     text: Self.bundled("THIRD_PARTY_ASSETS.md", subdirectory: "Environments"))
        }
        .padding(24)
        .frame(maxWidth: .infinity, alignment: .leading)
      }
      .navigationTitle("Acknowledgements")
      .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
    }
    .frame(minWidth: 560, minHeight: 620)
  }

  /// The shipped sample sketches, each with its title, artist, source and license (CC BY's attribution).
  @ViewBuilder private var samples: some View {
    let credits = SampleCredit.bundled()
    if !credits.isEmpty {
      VStack(alignment: .leading, spacing: 8) {
        Text("Sample sketches").font(.title3.weight(.semibold)).accessibilityAddTraits(.isHeader)
        Text("These sketches are from Icosa Gallery. Their artists published them under Creative Commons Attribution licenses. They are included unchanged.")
          .font(.callout)
        ForEach(credits, id: \.assetID) { credit in
          VStack(alignment: .leading, spacing: 2) {
            Text(verbatim: credit.line).font(.callout)
            HStack(spacing: 14) {
              Link(credit.source.absoluteString, destination: credit.source)
              Link(credit.license, destination: credit.licenseURL)
            }
            .font(.footnote)
          }
        }
      }
    }
  }

  private func section(_ title: LocalizedStringKey, text: String) -> some View {
    VStack(alignment: .leading, spacing: 8) {
      Text(title).font(.title3.weight(.semibold)).accessibilityAddTraits(.isHeader)
      Text(verbatim: text).font(.callout)
    }
  }

  @ViewBuilder private func disclosure(_ title: LocalizedStringKey, text: String?) -> some View {
    if let text {
      DisclosureGroup {
        Text(verbatim: text)
          .font(.system(.footnote, design: .monospaced))
          .textSelection(.enabled)
          .padding(.top, 6)
      } label: {
        Text(title).font(.headline)
      }
    }
  }
}
