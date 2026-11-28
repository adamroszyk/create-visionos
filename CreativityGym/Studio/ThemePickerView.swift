// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// The Build picker: Plume's procedural pieces by world and theme (BrushKit.KitRegistry). A row of world chips, then
// a card per theme; opening a theme shows its pieces with their icons and gesture hints. Picking a piece selects
// its brush, so the hand palette jumps to that theme's page too.

import BrushKit
import SwiftUI

struct ThemePickerView: View {
  @Environment(AppModel.self) private var model
  @State private var world: KitWorld?
  @State private var openTheme: KitThemeID?

  private var themes: [KitTheme] {
    KitRegistry.themes.filter { world == nil || $0.world == world }
  }

  /// Worlds that have at least one theme today.
  private var worlds: [KitWorld] {
    KitWorld.allCases.filter { w in KitRegistry.themes.contains { $0.world == w } }
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 14) {
      ScrollView(.horizontal, showsIndicators: false) {
        HStack(spacing: 8) {
          chip("All", selected: world == nil) { world = nil }
          ForEach(worlds, id: \.self) { w in
            chip(w.title, selected: world == w) { world = w }
          }
        }
      }
      LazyVGrid(columns: [GridItem(.adaptive(minimum: 220), spacing: 12)], spacing: 12) {
        ForEach(themes, id: \.id) { theme in
          ThemeCard(theme: theme, open: openTheme == theme.id, selected: selectedTheme == theme.id) {
            withAnimation(.snappy) { openTheme = openTheme == theme.id ? nil : theme.id }
          }
        }
      }
      if let id = openTheme, let theme = KitRegistry.theme(id.rawValue) {
        ThemePieces(theme: theme)
          .transition(.opacity.combined(with: .move(edge: .top)))
      }
    }
  }

  /// The theme of the brush in hand, if it is a piece.
  private var selectedTheme: KitThemeID? {
    model.brush?.kitSpec.map { KitThemeID($0.themeID) }
  }

  private func chip(_ title: String, selected: Bool, _ action: @escaping () -> Void) -> some View {
    Button(action: action) {
      Text(verbatim: title)
        .font(.callout.weight(selected ? .semibold : .regular))
        .padding(.horizontal, 14)
        .padding(.vertical, 6)
        .background(Capsule().fill(selected ? Color.white.opacity(0.9) : Color.black.opacity(0.2)))
        .foregroundStyle(selected ? Color.black : Color.primary)
    }
    .buttonStyle(.plain)
    .hoverEffect()
    .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
  }
}

private struct ThemeCard: View {
  let theme: KitTheme
  let open: Bool
  let selected: Bool
  let action: () -> Void

  var body: some View {
    let pieces = KitRegistry.pieces(in: theme.id)
    Button(action: action) {
      VStack(alignment: .leading, spacing: 6) {
        HStack {
          Text(verbatim: theme.title).font(.headline)
          Spacer()
          Text(verbatim: "\(pieces.count)")
            .font(.caption.monospacedDigit())
            .foregroundStyle(.secondary)
        }
        Text(verbatim: theme.blurb)
          .font(.caption)
          .foregroundStyle(.secondary)
          .lineLimit(2, reservesSpace: true)
        HStack(spacing: 4) {
          ForEach(pieces.prefix(5), id: \.piece) { spec in
            PieceIcon(spec: spec, side: 30)
          }
        }
      }
      .padding(12)
      .frame(maxWidth: .infinity, alignment: .leading)
      .background(RoundedRectangle(cornerRadius: 14).fill(Color.black.opacity(open ? 0.35 : 0.2)))
      .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(Color.white.opacity(selected ? 0.8 : 0), lineWidth: 2))
      .contentShape(RoundedRectangle(cornerRadius: 14))
    }
    .buttonStyle(.plain)
    .hoverEffect()
    .accessibilityLabel(Text(verbatim: "\(theme.title), \(pieces.count) pieces"))
    .accessibilityHint(Text(verbatim: theme.blurb))
  }
}

private struct ThemePieces: View {
  @Environment(AppModel.self) private var model
  let theme: KitTheme

  var body: some View {
    GroupBox(theme.title) {
      LazyVGrid(columns: [GridItem(.adaptive(minimum: 96), spacing: 10)], spacing: 10) {
        ForEach(KitRegistry.pieces(in: theme.id), id: \.piece) { spec in
          if let brush = model.brushes.first(where: { $0.kitSpec?.piece == spec.piece }) {
            let selected = brush.guid == model.selectedBrush
            Button { model.selectBrush(brush.guid) } label: {
              VStack(spacing: 4) {
                PieceIcon(spec: spec, side: 64)
                  .padding(6)
                  .background(RoundedRectangle(cornerRadius: 10).fill(selected ? Color.white : Color.black.opacity(0.25)))
                Text(verbatim: spec.name).font(.caption).lineLimit(1)
                Text(verbatim: spec.gestureHint)
                  .font(.caption2)
                  .foregroundStyle(.secondary)
                  .lineLimit(2, reservesSpace: true)
                  .multilineTextAlignment(.center)
              }
              .frame(maxWidth: .infinity)
              .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .hoverEffect()
            .accessibilityLabel(Text(verbatim: spec.name))
            .accessibilityHint(Text(verbatim: spec.gestureHint))
            .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
          }
        }
      }
    }
  }
}

/// A piece's brush icon tinted with its suggested colour, or a cube when the icon is missing.
private struct PieceIcon: View {
  @Environment(AppModel.self) private var model
  let spec: KitPieceSpec
  let side: CGFloat

  var body: some View {
    let tint = Color(red: Double(spec.color.x), green: Double(spec.color.y), blue: Double(spec.color.z))
    Group {
      if let brush = model.brushes.first(where: { $0.kitSpec?.piece == spec.piece }),
         let image = BrushIcons.image(for: brush) {
        Image(uiImage: image).resizable().interpolation(.high).scaledToFit()
          .colorMultiply(tint)
      } else {
        Image(systemName: "cube.fill").resizable().scaledToFit().foregroundStyle(tint).padding(side * 0.18)
      }
    }
    .frame(width: side, height: side)
    .accessibilityHidden(true)
  }
}
