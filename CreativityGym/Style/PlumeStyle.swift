// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// How the Studio window looks, in one place: a card for every section (applied once at the window's root, so the
// sections other files define, Zoom, Scene and Help, get it too), an accent that is the colour you are painting with
// (the same one the hand palette highlights with, `PaletteAccent`), and the small status pieces. Type does the
// organizing: quiet small-caps section titles over generous space, no icons competing with the controls.

import PlumeUI
import SwiftUI

/// The window's accent: the brush colour made safe to use as a UI tint (greys and blacks keep the default blue).
enum StudioAccent {
  static func color(forBrush brush: SIMD4<Float>) -> Color {
    let a = PaletteAccent.color(forBrushHSV: PaletteColor.hsv(fromRGB: SIMD3(brush.x, brush.y, brush.z)))
    return Color(.sRGB, red: Double(a.x), green: Double(a.y), blue: Double(a.z))
  }

  /// A second colour a little further round the wheel, for the wordmark's gradient.
  static func partner(forBrush brush: SIMD4<Float>) -> Color {
    var hsv = PaletteColor.hsv(fromRGB: SIMD3(brush.x, brush.y, brush.z))
    guard hsv.y >= 0.2, hsv.z >= 0.2 else { return Color(.sRGB, red: 0.62, green: 0.45, blue: 1.0) }   // blue -> violet
    hsv.x += 0.11
    let a = PaletteAccent.color(forBrushHSV: hsv)
    return Color(.sRGB, red: Double(a.x), green: Double(a.y), blue: Double(a.z))
  }
}

/// A section of the window as a card: a quiet title, then the content, on a faint rounded surface with a lit rim.
struct PlumeCardStyle: GroupBoxStyle {
  func makeBody(configuration: Configuration) -> some View {
    VStack(alignment: .leading, spacing: 14) {
      configuration.label
        .font(.footnote.weight(.semibold))
        .textCase(.uppercase)
        .tracking(0.9)
        .foregroundStyle(.secondary)
        .accessibilityAddTraits(.isHeader)
      configuration.content
    }
    .frame(maxWidth: .infinity, alignment: .leading)
    .padding(20)
    .background {
      ZStack {
        RoundedRectangle(cornerRadius: 24, style: .continuous).fill(Color.primary.opacity(0.055))
        RoundedRectangle(cornerRadius: 24, style: .continuous)
          .strokeBorder(LinearGradient(colors: [Color.white.opacity(0.20), Color.white.opacity(0.04)],
                                       startPoint: .top, endPoint: .bottom), lineWidth: 1)
      }
    }
  }
}

/// "Saved" in the corner of the header: a dot that says the painting is safe, and turns into a spinner-free
/// "Saving…" for the instant the file is being written. Failure is the only state that is loud.
struct SaveStatusChip: View {
  let status: AutosaveController.Status
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  private var label: String {
    switch status {
    case .idle: String(localized: "Saved automatically")
    case .saving: String(localized: "Saving…")
    case .saved: String(localized: "Saved")
    case .failed(let message): String(localized: "Not saved: \(message)")
    }
  }

  private var symbol: String {
    switch status {
    case .idle, .saved: "checkmark.circle.fill"
    case .saving: "arrow.triangle.2.circlepath"
    case .failed: "exclamationmark.triangle.fill"
    }
  }

  private var tone: Color {
    switch status {
    case .idle: .secondary
    case .saving: .secondary
    case .saved: .green
    case .failed: .red
    }
  }

  /// The symbol bounces once each time a save lands (not with Reduce Motion).
  @ViewBuilder private var icon: some View {
    if reduceMotion {
      Image(systemName: symbol)
    } else {
      Image(systemName: symbol)
        .contentTransition(.symbolEffect(.replace))
        .symbolEffect(.bounce, options: .nonRepeating, value: status.isSaved ? status : AutosaveController.Status.idle)
    }
  }

  var body: some View {
    HStack(spacing: 6) {
      icon.accessibilityHidden(true)
      Text(verbatim: label).lineLimit(2)
    }
    .font(.footnote.weight(.medium))
    .foregroundStyle(tone)
    .padding(.horizontal, 10)
    .padding(.vertical, 5)
    .background(Capsule().fill(tone.opacity(0.14)))
    .animation(reduceMotion ? nil : .smooth(duration: 0.3), value: status)
    .accessibilityElement(children: .combine)
  }
}

private extension AutosaveController.Status {
  var isSaved: Bool { if case .saved = self { return true } else { return false } }
}

/// A small capsule that says whether a hand is seen.
struct HandChip: View {
  let name: String
  let tracked: Bool
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  var body: some View {
    HStack(spacing: 6) {
      Circle().fill(tracked ? Color.green : Color.secondary.opacity(0.5)).frame(width: 8, height: 8)
      Text(name)
    }
    .font(.footnote.weight(.medium))
    .foregroundStyle(tracked ? Color.primary : Color.secondary)
    .padding(.horizontal, 10)
    .padding(.vertical, 5)
    .background(Capsule().fill(Color.primary.opacity(0.07)))
    .animation(reduceMotion ? nil : .smooth(duration: 0.25), value: tracked)
    .accessibilityElement(children: .combine)
    .accessibilityValue(tracked ? Text("tracked") : Text("not seen"))
  }
}
