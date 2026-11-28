// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// Brush picker: a 4 x 3 grid of brush icons in pages of 12, in Tilt Brush order (the SwiftUI stand-in for the
// spatial brush book, `BrushesPanel.prefab` + `GUI/BrushGrid.cs`). Paging, ordering and the opening page live
// in `BrushKit.BrushPicker`; this file only draws them. Icons are the imported `m_ButtonTexture` PNGs in the
// app bundle's `Brushes` folder (`Resources/Brushes/<folder>/icon.png`). With the "Experimental brushes" setting the
// grid continues with `Manifest_Experimental` (an "Exp" badge marks those); a brush whose geometry is not ported
// yet is dimmed, disabled and captioned "Coming soon".

import BrushKit
import SwiftUI
import UIKit

/// Loads and caches the brush icons from the app bundle.
enum BrushIcons {
  private static let cache = NSCache<NSString, UIImage>()

  /// `<bundle>/Brushes/<folder>/icon.png` for the brush, nil when the brush has no icon or the file is missing.
  static func image(for brush: BrushDescriptor, in bundle: Bundle = .main) -> UIImage? {
    guard let relative = brush.iconPath else { return nil }
    let key = relative as NSString
    if let hit = cache.object(forKey: key) { return hit }
    guard let url = bundle.resourceURL?.appendingPathComponent("Brushes").appendingPathComponent(relative),
          let image = UIImage(contentsOfFile: url.path) else { return nil }
    cache.setObject(image, forKey: key)
    return image
  }
}

struct BrushPickerView: View {
  @Environment(AppModel.self) private var model

  /// Grows with the text size, so names in larger type still fit under their icons.
  @ScaledMetric(relativeTo: .caption) private var cell: CGFloat = 84

  var body: some View {
    let picker = model.picker
    VStack(spacing: 12) {
      HStack {
        Button { model.picker.previousPage() } label: { Image(systemName: "chevron.left") }
          .disabled(!picker.canGoPrevious)
          .accessibilityLabel("Previous brushes")
        Spacer()
        Text("Page \(picker.pageIndex + 1) of \(picker.pageCount)")
          .font(.footnote.monospacedDigit())
          .foregroundStyle(.secondary)
        Spacer()
        Button { model.picker.nextPage() } label: { Image(systemName: "chevron.right") }
          .disabled(!picker.canGoNext)
          .accessibilityLabel("Next brushes")
      }
      Grid(horizontalSpacing: 12, verticalSpacing: 10) {
        ForEach(0 ..< BrushPicker.rows, id: \.self) { row in
          GridRow {
            ForEach(0 ..< BrushPicker.columns, id: \.self) { column in
              let index = row * BrushPicker.columns + column
              if index < picker.currentPage.count {
                let brush = picker.currentPage[index]
                BrushButton(brush: brush, selected: brush.guid == model.selectedBrush,
                            paintable: model.isPaintable(brush), side: cell) { model.selectBrush(brush.guid) }
              } else {
                Color.clear.frame(width: cell, height: cell + 30)
              }
            }
          }
        }
      }
    }
  }
}

/// One brush: icon, display name, and the selected look of `PanelButton_AtlasActive.shader` (white frame, icon
/// inverted around 0.5, i.e. `0.5 - rgb`).
private struct BrushButton: View {
  let brush: BrushDescriptor
  let selected: Bool
  /// False when StrokeKit cannot generate this brush's geometry yet.
  let paintable: Bool
  let side: CGFloat
  let action: () -> Void

  var body: some View {
    Button(action: action) {
      VStack(spacing: 4) {
        ZStack {
          RoundedRectangle(cornerRadius: 8).fill(selected ? Color.white : Color.black.opacity(0.25))
          icon
            .padding(selected ? side * 0.115 : 0)
            .opacity(paintable ? 1 : 0.35)
        }
        .overlay(alignment: .topTrailing) {
          if brush.isInExperimentalManifest { ExperimentalBadge().padding(4) }
        }
        .overlay(alignment: .bottom) {
          if !paintable { ComingSoonCaption().padding(.bottom, 4) }
        }
        .frame(width: side, height: side)
        .clipShape(RoundedRectangle(cornerRadius: 8))
        Text(verbatim: DisplayNames.brush(brush))
          .font(.caption)
          .lineLimit(2, reservesSpace: true)
          .multilineTextAlignment(.center)
          .frame(width: side)
          .opacity(paintable ? 1 : 0.6)
      }
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .hoverEffect()
    .disabled(!paintable)
    .accessibilityLabel(Text(verbatim: DisplayNames.brush(brush)))
    .accessibilityValue(accessibilityValue)
    .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
  }

  private var accessibilityValue: Text {
    guard brush.isInExperimentalManifest else { return Text(verbatim: "") }
    return paintable ? Text("Experimental") : Text("Experimental, coming soon")
  }

  @ViewBuilder private var icon: some View {
    if let image = BrushIcons.image(for: brush) {
      let base = Image(uiImage: image).resizable().interpolation(.high).scaledToFit()
      if selected {
        base.colorInvert().brightness(-0.5)
      } else {
        base
      }
    } else {
      Image(systemName: "paintbrush.pointed").font(.title).foregroundStyle(.secondary)
    }
  }
}

/// Marks the brushes that come from the experimental manifest.
private struct ExperimentalBadge: View {
  var body: some View {
    Text("Exp")
      .font(.caption2.weight(.semibold))
      .foregroundStyle(.white)
      .padding(.horizontal, 5)
      .padding(.vertical, 1)
      .background(Capsule().fill(Color.orange))
      .accessibilityHidden(true)
  }
}

/// Caption for a brush that cannot paint yet.
private struct ComingSoonCaption: View {
  var body: some View {
    Text("Coming soon")
      .font(.caption2)
      .lineLimit(1)
      .minimumScaleFactor(0.8)
      .padding(.horizontal, 6)
      .padding(.vertical, 1)
      .background(Capsule().fill(.ultraThinMaterial))
      .accessibilityHidden(true)
  }
}
