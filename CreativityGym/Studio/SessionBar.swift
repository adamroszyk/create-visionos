// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// While you paint, the main window shrinks to this bar: Done, undo and redo, what your hands are doing, whether the
// sketch is saved, and three buttons that fold a panel open underneath (Tools, Sketchbook, Settings). Painting itself
// happens on the hand palette; the Tools panel is the same controls as a window, for when a hand is busy or tracking
// is poor.

import BrushKit
import PlumeInput
import PlumeRender
import PlumeUI
import SwiftUI
import UIKit

struct SessionBarView: View {
  @Environment(AppModel.self) private var model
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @AppStorage(AppDefaults.showDiagnosticsKey) private var showDiagnostics = false
  /// Closes the painting space (StudioView's Leave).
  let leave: () async -> Void

  var body: some View {
    VStack(spacing: 0) {
      if model.onboarding.isActive {
        OnboardingHost(enterSpace: {})
          .padding(.top, 16)
      }
      bar
        .padding(.horizontal, 18)
        .padding(.vertical, 14)
      if showDiagnostics { diagnostics.padding(.horizontal, 22).padding(.bottom, 12) }
      if let panel = model.sessionPanel {
        Divider()
        panelContent(panel)
          .frame(height: 600)
          .transition(.opacity)
      }
    }
    .animation(reduceMotion ? nil : .smooth(duration: 0.3), value: model.sessionPanel)
  }

  // MARK: Bar

  private var bar: some View {
    HStack(spacing: 14) {
      Button { Task { await leave() } } label: {
        Label("Done", systemImage: "checkmark")
      }
      .buttonStyle(.borderedProminent)
      .controlSize(.large)
      .disabled(model.spaceState == .inTransition)
      .accessibilityHint("Leaves the painting space. Your sketch is saved.")

      HStack(spacing: 6) {
        Button { model.document.undo() } label: { Image(systemName: "arrow.uturn.backward") }
          .disabled(!model.document.canUndo)
          .accessibilityLabel("Undo")
        Button { model.document.redo() } label: { Image(systemName: "arrow.uturn.forward") }
          .disabled(!model.document.canRedo)
          .accessibilityLabel("Redo")
      }
      .buttonBorderShape(.circle)

      InHandChip()

      status
        .frame(maxWidth: .infinity, alignment: .leading)

      HStack(spacing: 6) {
        PaintTogetherButton(compact: true)
        RoomBarButtons()
        LayersBarButton()
        panelButton(.tools, "Tools", "paintpalette")
        panelButton(.sketchbook, "Sketches", "square.grid.2x2")
        panelButton(.settings, "Settings", "gearshape")
      }
    }
  }

  private func panelButton(_ panel: SessionPanel, _ title: LocalizedStringKey, _ symbol: String) -> some View {
    let open = model.sessionPanel == panel
    return Button {
      model.sessionPanel = open ? nil : panel
    } label: {
      Label(title, systemImage: symbol)
    }
    .labelStyle(.iconOnly)
    .buttonBorderShape(.circle)
    .tint(open ? Color.accentColor : nil)
    .background(Circle().fill(open ? Color.white.opacity(0.22) : Color.clear))
    .help(title)
    .accessibilityLabel(title)
    .accessibilityAddTraits(open ? .isSelected : [])
  }

  /// One line about your hands, plus the save state.
  private var status: some View {
    TimelineView(.periodic(from: .now, by: 0.5)) { _ in
      VStack(alignment: .leading, spacing: 2) {
        Text(verbatim: StudioStatusText.line(model))
          .font(.callout.weight(.medium))
          .lineLimit(2)
          .contentTransition(.interpolate)
        if let autosave = model.autosave {
          Text("\(StudioStatusText.save(autosave.status)) · \(model.document.strokeCount) strokes")
            .font(.caption)
            .foregroundStyle(.secondary)
            .lineLimit(2)
        }
      }
      .accessibilityElement(children: .combine)
    }
  }

  private var diagnostics: some View {
    TimelineView(.periodic(from: .now, by: 0.5)) { _ in
      let p = model.session.paintStatus
      let c = p.uiCounters
      VStack(alignment: .leading, spacing: 2) {
        Text(verbatim: model.session.trackingSummary)
        Text(verbatim: "Pinches: \(c.painted) painted · \(c.blocked) went to UI (palette \(c.blockedPalette), window \(c.blockedWindow + c.blockedTrackingArea), system \(c.blockedNoSystemPinch)) · \(c.layerPinches) from the canvas"
             + (c.lastConfirmLag.map { String(format: " · confirm lag %.0f ms", $0 * 1000) } ?? ""))
        if let s = model.session.engine?.stats {
          Text(verbatim: "\(s.strokes) strokes · \(s.frames) frames" + (s.placed ? "" : " · placing sketch"))
        }
      }
      .font(.caption.monospacedDigit())
      .foregroundStyle(.secondary)
      .frame(maxWidth: .infinity, alignment: .leading)
    }
  }

  // MARK: Panels

  @ViewBuilder private func panelContent(_ panel: SessionPanel) -> some View {
    switch panel {
    case .tools:
      ScrollView {
        VStack(alignment: .leading, spacing: 18) {
          Text("Everything on your hand palette, as a window.")
            .font(.footnote)
            .foregroundStyle(.secondary)
          GroupBox("Brush") { BrushPickerView().frame(maxWidth: .infinity) }
          GroupBox("Build") { ThemePickerView().frame(maxWidth: .infinity) }
          PaintControlsCard()
          EnvironmentSectionView()
          ZoomSectionView()
          ReferenceImagesSectionView()
        }
        .padding(24)
      }
    case .sketchbook:
      SketchbookView()
    case .settings:
      SettingsView()
    }
  }
}

/// Size, colour and the tool in hand: the palette's Color and Tools pages as a card.
struct PaintControlsCard: View {
  @Environment(AppModel.self) private var model
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  var body: some View {
    @Bindable var model = model
    GroupBox("Paint") {
      VStack(alignment: .leading, spacing: 18) {
        HStack {
          Text("Size")
            .accessibilityHidden(true)
          Slider(value: $model.size01, in: 0 ... 1)
            .accessibilityLabel("Brush size")
            .accessibilityValue(Text(verbatim: sizeText))
          Text(verbatim: sizeText)
            .font(.footnote.monospacedDigit())
            .foregroundStyle(.secondary)
            .contentTransition(.numericText())
            .animation(reduceMotion ? nil : .snappy(duration: 0.2), value: model.sizeAbsolute)
            .frame(minWidth: 64, alignment: .trailing)
            .accessibilityHidden(true)
        }
        HStack(spacing: 10) {
          ForEach(Array(model.recentColors.enumerated()), id: \.offset) { index, c in
            let selected = model.color == c
            Button { model.setColor(c) } label: {
              Circle().fill(c.swiftUIColor).frame(width: 34, height: 34)
                .overlay(Circle().strokeBorder(Color.white, lineWidth: selected ? 3 : 0))
                .scaleEffect(selected ? 1.12 : 1)
                .animation(reduceMotion ? nil : .spring(duration: 0.3, bounce: 0.35), value: selected)
            }
            .buttonStyle(.plain)
            .hoverEffect(.lift)
            .accessibilityLabel("Recent colour \(index + 1)")
            .accessibilityValue(Text(verbatim: UIColor(c.swiftUIColor).accessibilityName))
            .accessibilityAddTraits(selected ? .isSelected : [])
          }
          ColorPicker("Colour", selection: Binding(get: { model.color.swiftUIColor },
                                             set: { model.setColor(SIMD4<Float>($0)) }),
                      supportsOpacity: false)
            .labelsHidden()
        }
        Picker("Tool", selection: Binding(get: { model.tool }, set: { model.setTool($0) })) {
          Label("Paint", systemImage: "paintbrush.pointed.fill").tag(ToolKind.paint)
          Label("Eraser", systemImage: "eraser.fill").tag(ToolKind.erase)
          Label("Dropper", systemImage: "eyedropper").tag(ToolKind.dropper)
          Label("Select", systemImage: "rectangle.dashed").tag(ToolKind.select)
          Label("Scale", systemImage: "arrow.up.left.and.arrow.down.right").tag(ToolKind.scale)
        }
        .pickerStyle(.segmented)
        SelectionActionsRow()
        ViewThatFits(in: .horizontal) {
          HStack(spacing: 16) { drawingAids }
          VStack(alignment: .leading, spacing: 12) { drawingAids }
        }
      }
    }
  }

  @ViewBuilder private var drawingAids: some View {
    Toggle("Straight edge", isOn: Binding(get: { model.straightEdge }, set: { model.setStraightEdge($0) }))
    Toggle("Mirror", isOn: Binding(get: { model.mirror }, set: { model.setMirror($0) }))
    SurfacePaintToggle()
  }

  /// The brush size in centimetres, in the reader's number format ("1.5 cm", "1,5 cm").
  private var sizeText: String {
    Measurement(value: Double(model.sizeAbsolute) * 10, unit: UnitLength.centimeters)
      .formatted(.measurement(width: .abbreviated, usage: .asProvided,
                              numberFormatStyle: .number.precision(.fractionLength(1))))
  }
}

/// The short status texts the window shows.
enum StudioStatusText {
  static func line(_ model: AppModel) -> String {
    if model.spaceState == .inTransition { return String(localized: "Opening your space…") }
    if model.session.trackingDenied { return String(localized: "Hand tracking is off: turn it on in Settings > Privacy & Security.") }
    let p = model.session.paintStatus
    if p.grabbing {
      return model.tool == .scale ? String(localized: "Holding the painting: spread or squeeze your hands to scale it")
        : String(localized: "Holding the painting with both fists")
    }
    if model.tool == .scale { return String(localized: "Scale: pinch with both hands and spread them apart or squeeze them together") }
    if p.stylus {
      if case .blocked(.palette) = p.pinchVerdict { return String(localized: "Choosing on the palette") }
      if p.pinching { return String(localized: "Painting with the Muse…") }
      return String(localized: "Squeeze or press the Muse to paint · touch the palette with its tip")
    }
    switch p.pinchVerdict {
    case .blocked(.palette): return String(localized: "Choosing on the palette")
    case .blocked: return String(localized: "That pinch went to a window")
    case .pending: return String(localized: "Pinching…")
    case .idle, .paint:
      if p.pinchSuppressed { return String(localized: "Raise your hand in front of you to paint") }
      if p.pinching { return String(localized: "Painting…") }
    }
    if model.paletteEnabled, model.session.paletteStatus.phase == .hidden {
      return model.dominant == .right ? String(localized: "Pinch to paint · raise your left hand for the palette")
                                      : String(localized: "Pinch to paint · raise your right hand for the palette")
    }
    return String(localized: "Pinch to paint")
  }

  static func save(_ s: AutosaveController.Status) -> String {
    switch s {
    case .idle: return String(localized: "Saves automatically")
    case .saving: return String(localized: "Saving…")
    case .saved: return String(localized: "Saved")
    case .failed(let message): return String(localized: "Not saved: \(message)")
    }
  }
}
