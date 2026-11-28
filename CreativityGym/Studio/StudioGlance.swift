// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// Small pieces that let the window show the painting instead of describing it: the picture of a sketch (Home's hero
// and recent cards, the same diorama stills the Sketchbook draws), the brush in hand as a chip on the session bar, and
// whether a Logitech Muse is connected, so the hints talk about the pen when there is one.

import BrushKit
import GameController
import PlumeInput
import PlumeRender
import SwiftUI
import TiltFormat
import UIKit

// MARK: Sketch pictures

/// One renderer of sketch pictures for the window outside the Sketchbook. Pictures are cached on disk by file version,
/// so the Sketchbook and Home share them.
@MainActor
enum StudioThumbnails {
  private static var instance: DioramaThumbnails?

  static func shared(_ model: AppModel) -> DioramaThumbnails {
    if let instance { return instance }
    let made = DioramaThumbnails(catalog: model.catalog)
    instance = made
    return made
  }
}

/// The picture of the sketch at `url`: the thumbnail stored in the file first (instant), then the diorama render when
/// it lands. A soft placeholder until either exists.
struct SketchPicture: View {
  @Environment(AppModel.self) private var model
  let url: URL
  var cornerRadius: CGFloat = 18
  @State private var image: UIImage?

  var body: some View {
    let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
    ZStack {
      shape.fill(LinearGradient(colors: [Color.white.opacity(0.10), Color.white.opacity(0.03)],
                                startPoint: .top, endPoint: .bottom))
      if let image {
        Image(uiImage: image)
          .resizable()
          .scaledToFill()
          .transition(.opacity)
      } else {
        Image(systemName: "scribble.variable")
          .font(.title)
          .foregroundStyle(.tertiary)
      }
    }
    .clipShape(shape)
    .overlay(shape.strokeBorder(Color.white.opacity(0.14), lineWidth: 1))
    .accessibilityHidden(true)
    .task(id: DioramaThumbnails.key(for: url)) {
      let thumbnails = StudioThumbnails.shared(model)
      if let cached = thumbnails.cached(for: url) {
        image = cached
        return
      }
      if image == nil {
        let file = url
        let data = await Task.detached(priority: .utility) { (try? TiltProbe.probe(url: file))?.thumbnail }.value
        if let data, let stored = UIImage(data: data) { image = stored }
      }
      if let rendered = await thumbnails.image(for: url) {
        withAnimation(.easeInOut(duration: 0.3)) { image = rendered }
      }
    }
  }
}

// MARK: The brush in hand

/// What you are painting with, on the session bar: the brush's icon in your ink, its name, the colour and the size.
/// Tapping it opens the Tools panel. With a Muse painting it says so.
struct InHandChip: View {
  @Environment(AppModel.self) private var model
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  var body: some View {
    let brush = model.catalog.descriptor(for: model.selectedBrush)
    let ink = model.color.swiftUIColor
    Button {
      model.sessionPanel = model.sessionPanel == .tools ? nil : .tools
    } label: {
      HStack(spacing: 10) {
        ZStack {
          RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.black.opacity(0.35))
          if let brush, let icon = BrushIcons.image(for: brush) {
            Image(uiImage: icon).resizable().scaledToFit()
              .colorMultiply(Self.readable(model.color))
              .blendMode(.screen)
              .padding(3)
          } else {
            Image(systemName: toolSymbol).foregroundStyle(Self.readable(model.color))
          }
        }
        .frame(width: 40, height: 40)
        .overlay(alignment: .bottomTrailing) {
          Circle().fill(ink).frame(width: 14, height: 14)
            .overlay(Circle().strokeBorder(Color.white, lineWidth: 1.5))
            .offset(x: 4, y: 4)
        }
        VStack(alignment: .leading, spacing: 1) {
          Text(verbatim: title(brush))
            .font(.callout.weight(.semibold))
            .lineLimit(1)
          HStack(spacing: 4) {
            if model.session.paintStatus.stylus {
              Image(systemName: "applepencil.gen2").accessibilityHidden(true)
            }
            Text(verbatim: sizeText)
              .contentTransition(.numericText())
          }
          .font(.caption.monospacedDigit())
          .foregroundStyle(.secondary)
        }
      }
      .padding(.vertical, 4)
      .padding(.leading, 4)
      .padding(.trailing, 12)
      .contentShape(Capsule())
    }
    .buttonStyle(.plain)
    .hoverEffect()
    .animation(reduceMotion ? nil : .snappy(duration: 0.25), value: model.sizeAbsolute)
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(Text(verbatim: "\(title(brush)), \(sizeText)"))
    .accessibilityHint("Opens the brush, colour and tool controls")
  }

  private func title(_ brush: BrushDescriptor?) -> String {
    switch model.tool {
    case .erase: return String(localized: "Eraser")
    case .dropper: return String(localized: "Dropper")
    default: return brush.map { Bundle.main.localizedString(forKey: $0.displayName, value: $0.displayName, table: nil) }
      ?? String(localized: "Brush")
    }
  }

  private var toolSymbol: String {
    switch model.tool {
    case .erase: "eraser.fill"
    case .dropper: "eyedropper"
    default: "paintbrush.pointed.fill"
    }
  }

  private var sizeText: String {
    Measurement(value: Double(model.sizeAbsolute) * 10, unit: UnitLength.centimeters)
      .formatted(.measurement(width: .abbreviated, usage: .asProvided,
                              numberFormatStyle: .number.precision(.fractionLength(1))))
  }

  /// The ink lifted to at least mid value, so a dark colour still shows on the dark tile (as on the hand palette).
  static func readable(_ c: SIMD4<Float>) -> Color {
    var h: CGFloat = 0, s: CGFloat = 0, v: CGFloat = 0, a: CGFloat = 0
    UIColor(c.swiftUIColor).getHue(&h, saturation: &s, brightness: &v, alpha: &a)
    return Color(hue: h, saturation: s, brightness: max(v, 0.62))
  }
}

// MARK: Is there a pen

/// Whether a spatial stylus (Logitech Muse) is connected, kept current by Game Controller's notifications.
@MainActor @Observable
final class StylusPresence {
  private(set) var connected = false
  @ObservationIgnored private var observers: [NSObjectProtocol] = []

  init() {
    refresh()
    for name in [Notification.Name.GCStylusDidConnect, .GCStylusDidDisconnect] {
      observers.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
        MainActor.assumeIsolated { self?.refresh() }
      })
    }
  }

  private func refresh() {
    connected = GCStylus.styli.contains { $0.productCategory == GCProductCategorySpatialStylus }
  }
}
