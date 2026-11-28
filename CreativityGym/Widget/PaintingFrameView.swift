// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// The Painting widget's face: a diorama of a sketch as a framed print, a paper mat around the picture and a small
// museum label (the name, "by <artist>" for a sample). Compiled into the widget extension and the app (the app's tests
// render it to a PNG). Seen from across the room (`levelOfDetail == .simplified`) the label goes and the picture
// grows; a sample keeps its credit line.

import SwiftUI
import UIKit
import WidgetKit

struct PaintingFrameView: View {
  let painting: WidgetPainting?
  /// The widget folder the painting's PNGs are in.
  let folder: URL?
  let family: WidgetFamily

  @Environment(\.levelOfDetail) private var levelOfDetail

  /// The mat (the widget's container background).
  static let mat = Color(red: 0.955, green: 0.940, blue: 0.910)
  private static let ink = Color(red: 0.16, green: 0.15, blue: 0.14)

  private var simplified: Bool { levelOfDetail == .simplified }

  private var portrait: Bool { family == .systemExtraLargePortrait }

  /// Wide faces put the label beside the picture, the others under it.
  private var labelBeside: Bool { family == .systemMedium || family == .systemExtraLarge }

  private var matInset: CGFloat {
    switch family {
    case .systemSmall: return 12
    case .systemMedium: return 14
    default: return 22
    }
  }

  var body: some View {
    Group {
      if let painting {
        framed(painting)
      } else {
        empty
      }
    }
    .padding(matInset)
    .frame(maxWidth: .infinity, maxHeight: .infinity)
  }

  // MARK: Pieces

  @ViewBuilder private func framed(_ painting: WidgetPainting) -> some View {
    if simplified || family == .systemSmall {
      VStack(spacing: 6) {
        picture(painting)
        // A sample keeps its credit even from afar (CC BY: the artist is shown with the work).
        if !simplified || painting.kind == .sample { label(painting, compact: true) }
      }
    } else if labelBeside {
      HStack(spacing: family == .systemExtraLarge ? 26 : 14) {
        picture(painting)
        label(painting, compact: false)
          .frame(maxWidth: family == .systemExtraLarge ? 220 : 120, alignment: .leading)
      }
    } else {
      VStack(spacing: family == .systemExtraLargePortrait ? 18 : 12) {
        picture(painting)
        label(painting, compact: false)
          .frame(maxWidth: .infinity, alignment: .leading)
      }
    }
  }

  /// The diorama, cropped to fill a 4:3 (or 3:4) opening, with a thin bevel where it meets the mat.
  private func picture(_ painting: WidgetPainting) -> some View {
    let file = portrait ? painting.portraitImage : painting.landscapeImage
    let image = folder.flatMap { UIImage(contentsOfFile: $0.appendingPathComponent(file).path) }
    return ZStack {
      Color(red: 0.06, green: 0.06, blue: 0.08)
      if let image {
        Image(uiImage: image)
          .resizable()
          .aspectRatio(contentMode: .fill)
      }
    }
    .aspectRatio(portrait ? 3.0 / 4.0 : 4.0 / 3.0, contentMode: .fit)
    .clipShape(Rectangle())
    .overlay(
      Rectangle()
        .strokeBorder(
          LinearGradient(colors: [.black.opacity(0.45), .black.opacity(0.12)], startPoint: .topLeading,
                         endPoint: .bottomTrailing),
          lineWidth: family == .systemSmall ? 1.5 : 2.5)
    )
    .shadow(color: .black.opacity(0.18), radius: 1.5, x: 0, y: 1)
    .accessibilityLabel(Text(painting.name))
  }

  private func label(_ painting: WidgetPainting, compact: Bool) -> some View {
    VStack(alignment: .leading, spacing: compact ? 1 : 4) {
      Text(painting.name)
        .font(.system(compact ? .caption : (family == .systemExtraLarge || portrait ? .title2 : .headline),
                      design: .serif).weight(.semibold))
        .foregroundStyle(Self.ink)
        .lineLimit(compact ? 1 : 2)
        .minimumScaleFactor(0.8)
      if let credit = painting.creditLine {
        Text(credit)
          .font(.system(compact ? .caption2 : .subheadline, design: .serif).italic())
          .foregroundStyle(Self.ink.opacity(0.75))
          .lineLimit(1)
      }
      if !compact && family != .systemMedium {
        Text(painting.kind == .sample ? "Sample of the day" : "Painted in Create Brush")
          .font(.system(.caption2, design: .rounded).weight(.medium))
          .textCase(.uppercase)
          .tracking(0.8)
          .foregroundStyle(Self.ink.opacity(0.5))
          .padding(.top, 2)
      }
    }
    .frame(maxWidth: compact ? .infinity : nil, alignment: compact ? .center : .leading)
  }

  private var empty: some View {
    VStack(spacing: 8) {
      Image(systemName: "paintbrush.pointed")
        .font(.system(size: family == .systemSmall ? 28 : 40, weight: .light))
      if !simplified {
        Text("Your paintings hang here")
          .font(.system(.headline, design: .serif))
        if family != .systemSmall {
          Text("Paint something in Create Brush")
            .font(.system(.subheadline, design: .serif).italic())
            .opacity(0.7)
        }
      }
    }
    .multilineTextAlignment(.center)
    .foregroundStyle(Self.ink.opacity(0.7))
    .frame(maxWidth: .infinity, maxHeight: .infinity)
  }
}
