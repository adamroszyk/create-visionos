// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// The "Zoom" section of the Studio window: zoom the painting, then nest it inside itself and zoom forever.
// The drawing and the maths are PlumeRender/Core/ZoomRuntime.swift and PlumeMath/ZoomMath.swift. Two fists held
// in front of you do the same by hand: move them to move the painting, spread them to zoom in.

import PlumeMath
import PlumeRender
import SwiftUI

enum ZoomText {
  /// "1×", "2.5×", "48×", "1200×", in the reader's number format.
  static func scale(_ s: Double) -> String {
    if s >= 0.995 && s < 1.005 { return times(1, digits: 0) }
    return times(s, digits: s >= 100 ? 0 : s >= 10 ? 1 : 2)
  }

  /// "4×", "2×" for a nest ratio of 0.25, 0.5 (each copy is that much smaller).
  static func shrink(_ ratio: Double) -> String {
    let k = 1 / ratio
    return (k - k.rounded()).magnitude < 0.05 ? times(k.rounded(), digits: 0) : times(k, digits: 1)
  }

  private static func times(_ value: Double, digits: Int) -> String {
    value.formatted(.number.precision(.fractionLength(digits)).grouping(.never)) + "×"
  }

  /// One level every few seconds: the three auto-zoom speeds, levels per second.
  static var speeds: [(name: String, periodsPerSecond: Double)] {
    [(String(localized: "Slow"), 0.08), (String(localized: "Medium"), 0.2), (String(localized: "Fast"), 0.5)]
  }
}

struct ZoomSectionView: View {
  @Environment(AppModel.self) private var model
  @State private var speedIndex = 1
  @State private var zoomOut = false

  var body: some View {
    GroupBox("Zoom") {
      TimelineView(.periodic(from: .now, by: 0.25)) { _ in
        content(model.session.zoomStatus)
      }
    }
  }

  private func content(_ status: ZoomStatus) -> some View {
    let open = model.spaceState == .open
    return VStack(alignment: .leading, spacing: 12) {
      Text("Zoom into your painting and keep painting at the new size. Nest the picture inside itself and zoom forever.")
        .font(.footnote)
        .foregroundStyle(.secondary)

      HStack(spacing: 12) {
        Button { model.session.zoom(.zoom(factor: 0.5, pivot: .content)) } label: {
          Label("Zoom out", systemImage: "minus.magnifyingglass")
        }
        Text(verbatim: levelText(status))
          .font(.body.monospacedDigit())
          .frame(minWidth: 96)
          .accessibilityLabel("Zoom level")
          .accessibilityValue(Text(verbatim: levelText(status)))
        Button { model.session.zoom(.zoom(factor: 2, pivot: .content)) } label: {
          Label("Zoom in", systemImage: "plus.magnifyingglass")
        }
        Spacer()
        Button("Reset") { model.session.zoom(.resetView) }
          .disabled(status.depth == 0 && abs(log(status.scale)) < 0.01)
      }
      .disabled(!open)

      if status.nest == nil {
        HStack {
          Image(systemName: "minus.magnifyingglass").foregroundStyle(.secondary).accessibilityHidden(true)
          Slider(value: Binding(get: { log(status.scale) },
                                set: { model.session.zoom(.zoomTo(scale: exp($0), pivot: .content)) }),
                 in: log(ZoomView.freeScaleLimits.lowerBound) ... log(ZoomView.freeScaleLimits.upperBound))
            .accessibilityLabel("Zoom")
            .accessibilityValue(Text(verbatim: ZoomText.scale(status.scale)))
          Image(systemName: "plus.magnifyingglass").foregroundStyle(.secondary).accessibilityHidden(true)
        }
        .disabled(!open)
      }

      Divider()

      if let nest = status.nest {
        VStack(alignment: .leading, spacing: 10) {
          Label("Nested: every copy is \(ZoomText.shrink(nest.ratio)) smaller · \(status.levelsDrawn) drawn", systemImage: "square.on.square.dashed")
            .font(.subheadline)
          Toggle("Auto zoom", isOn: Binding(get: { status.autoPeriodsPerSecond != 0 },
                                            set: { setAuto($0) }))
            .disabled(!open)
          HStack {
            Picker("Speed", selection: $speedIndex) {
              ForEach(ZoomText.speeds.indices, id: \.self) { Text(ZoomText.speeds[$0].name).tag($0) }
            }
            .pickerStyle(.segmented)
            Picker("Direction", selection: $zoomOut) {
              Text("In").tag(false)
              Text("Out").tag(true)
            }
            .pickerStyle(.segmented)
            .frame(maxWidth: 140)
          }
          .onChange(of: speedIndex) { _, _ in if status.autoPeriodsPerSecond != 0 { setAuto(true) } }
          .onChange(of: zoomOut) { _, _ in if status.autoPeriodsPerSecond != 0 { setAuto(true) } }
          Button(role: .destructive) { model.session.zoom(.clearNest) } label: {
            Label("Remove nesting", systemImage: "xmark.square")
          }
          .disabled(!open)
        }
      } else {
        VStack(alignment: .leading, spacing: 8) {
          Button { model.session.zoom(.nestHere) } label: {
            Label("Nest here", systemImage: "square.on.square.dashed")
          }
          .buttonStyle(.borderedProminent)
          .disabled(!open || !status.canNest)
          Text(open
               ? (status.canNest
                  ? "Puts a copy of the whole painting where you are zoomed in. It holds a smaller copy, and so on, forever."
                  : "Zoom in first, to a spot where a smaller copy of your painting should go, then tap Nest here.")
               : "Tap Enter to zoom.")
            .font(.footnote)
            .foregroundStyle(.secondary)
        }
      }

      Text("With your hands: make a fist with each hand, then move them together to move the painting, spread them apart to zoom in, bring them together to zoom out. Open your hands to let go.")
        .font(.footnote)
        .foregroundStyle(.secondary)
    }
    .frame(maxWidth: .infinity, alignment: .leading)
  }

  private func levelText(_ status: ZoomStatus) -> String {
    status.nest == nil ? ZoomText.scale(status.scale) : String(localized: "Level \(status.depth) · \(ZoomText.scale(status.scale))")
  }

  private func setAuto(_ on: Bool) {
    let rate = ZoomText.speeds[speedIndex].periodsPerSecond * (zoomOut ? -1 : 1)
    model.session.zoom(.setAutoZoom(periodsPerSecond: on ? rate : 0))
  }
}
