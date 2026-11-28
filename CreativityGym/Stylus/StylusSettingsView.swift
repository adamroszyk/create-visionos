// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// The Stylus section of Settings (also in the session bar's Settings panel while painting): status, how to pair, the
// live press meter, press calibration, tip offset and haptics. StylusCenter does the work.

import PlumeRender
import SwiftUI

struct StylusSettingsSection: View {
  @Environment(AppModel.self) private var model
  @State private var calibrating = false
  @State private var pairingOpen = false

  private var center: StylusCenter { model.stylusCenter }

  var body: some View {
    Section {
      status
      if center.pen == nil {
        DisclosureGroup("How to pair a Logitech Muse", isExpanded: $pairingOpen) { pairingSteps }
      } else {
        PressMeter(raw: center.rawPress, press: center.press, rest: center.calibration.paintForce,
                   full: center.calibration.fullForce)
        Picker("Press to paint", selection: binding(\.firmness)) {
          Text("Gentle").tag(StylusCalibration.Firmness.light)
          Text("Firm").tag(StylusCalibration.Firmness.firm)
          Text("Very firm").tag(StylusCalibration.Firmness.veryFirm)
        }
        Button { calibrating = true } label: { Label("Calibrate pressure…", systemImage: "dial.medium") }
        tipOffset
        Toggle("Paint with the stylus", isOn: binding(\.paints))
        Toggle("Haptic taps", isOn: binding(\.haptics))
          .disabled(center.pen?.haptics != true)
        if center.pen?.haptics == true {
          Button { center.testHaptics() } label: { Label("Test haptics", systemImage: "waveform") }
        }
        DisclosureGroup("How to pair another stylus", isExpanded: $pairingOpen) { pairingSteps }
      }
    } header: {
      Text("Stylus")
    } footer: {
      Text(center.pen == nil
           ? "Create Brush paints with a Logitech Muse: press the tip on a surface, or squeeze the middle button to paint in the air. How hard you press sets the stroke's thickness."
           : "Press the tip on a surface, or squeeze the middle button to paint in the air. Touch a palette button with the tip, or point at it and press, to choose it; put the stylus down and pinch to paint with your hand.")
    }
    .onAppear { center.beginWatching(); pairingOpen = center.pen == nil }
    .onDisappear { center.endWatching() }
    .sheet(isPresented: $calibrating) { StylusCalibrationSheet() }
  }

  // MARK: Status

  @ViewBuilder private var status: some View {
    if let pen = center.pen {
      LabeledContent {
        Text(trackingText(pen)).foregroundStyle(.secondary)
      } label: {
        Label {
          Text(pen.name)
        } icon: {
          Image(systemName: "applepencil.gen2").foregroundStyle(.green)
        }
      }
      .accessibilityElement(children: .combine)
      if pen.spatial, center.tracked != true, !center.trackingDetail.isEmpty {
        // Setup progress from MuseStylus, untranslated: it is what to report when the pen does not paint.
        Text(verbatim: center.trackingDetail)
          .font(.footnote.monospaced()).foregroundStyle(.secondary)
      }
      if !pen.spatial {
        Text("This stylus cannot be tracked in space, so it cannot paint. Create Brush needs a spatial stylus such as the Logitech Muse.")
          .font(.footnote).foregroundStyle(.secondary)
      } else if !center.trackingSupported {
        Text("This device cannot track accessories.")
          .font(.footnote).foregroundStyle(.secondary)
      }
    } else {
      LabeledContent {
        Text("Not connected").foregroundStyle(.secondary)
      } label: {
        Label {
          Text("No stylus")
        } icon: {
          Image(systemName: "applepencil.slash").foregroundStyle(.secondary)
        }
      }
      .accessibilityElement(children: .combine)
    }
  }

  private func trackingText(_ pen: StylusCenter.Pen) -> String {
    guard pen.spatial else { return String(localized: "Connected") }
    switch center.tracked {
    case .some(true): return String(localized: "Connected · tracked")
    case .some(false): return String(localized: "Connected · not in view")
    case .none: return String(localized: "Connected · tracks while you paint")
    }
  }

  private var pairingSteps: some View {
    VStack(alignment: .leading, spacing: 10) {
      step(1, "Charge the Muse and switch it on.")
      step(2, "Put it in pairing mode, as its quick-start guide shows.")
      step(3, "On Apple Vision Pro, open Settings > Bluetooth and choose the Muse under Other Devices.")
      step(4, "Come back to Create Brush: the stylus appears here, and paints the next time you enter your space.")
      Text("Apps cannot pair accessories themselves, so pairing happens in the system's Bluetooth settings.")
        .font(.footnote).foregroundStyle(.secondary)
    }
    .padding(.vertical, 4)
  }

  private func step(_ n: Int, _ text: LocalizedStringKey) -> some View {
    HStack(alignment: .firstTextBaseline, spacing: 10) {
      Text(verbatim: "\(n)").font(.callout.monospacedDigit().weight(.semibold)).frame(width: 18)
        .accessibilityHidden(true)
      Text(text)
    }
  }

  // MARK: Tip offset

  private var tipOffset: some View {
    VStack(alignment: .leading, spacing: 6) {
      LabeledContent("Tip offset") {
        Text("\(center.calibration.tipOffset * 1000, format: .number.precision(.fractionLength(0)).sign(strategy: .always(includingZero: false))) mm")
          .monospacedDigit().foregroundStyle(.secondary)
      }
      Slider(value: Binding(get: { Double(center.calibration.tipOffset * 1000) },
                            set: { center.calibration.tipOffset = Float(($0).rounded()) / 1000 }),
             in: -20 ... 20, step: 1) {
        Text("Tip offset")
      } minimumValueLabel: {
        Image(systemName: "arrow.down.left").accessibilityLabel("Toward the grip")
      } maximumValueLabel: {
        Image(systemName: "arrow.up.right").accessibilityLabel("Past the tip")
      }
      Text("If strokes start a little away from the tip, move the painting point along the pen until they meet it.")
        .font(.footnote).foregroundStyle(.secondary)
    }
  }

  private func binding<T>(_ key: WritableKeyPath<StylusCalibration, T>) -> Binding<T> {
    Binding(get: { center.calibration[keyPath: key] }, set: { center.calibration[keyPath: key] = $0 })
  }
}

/// The live press: the raw force as a bar, with the calibrated rest (nothing paints below it) and full marks.
struct PressMeter: View {
  let raw: Float
  let press: Float
  let rest: Float
  let full: Float

  var body: some View {
    VStack(alignment: .leading, spacing: 6) {
      LabeledContent("Pressure") {
        Text(Double(press), format: .percent.precision(.fractionLength(0))).monospacedDigit().foregroundStyle(.secondary)
      }
      GeometryReader { g in
        ZStack(alignment: .leading) {
          Capsule().fill(.quaternary)
          Capsule().fill(.tint).frame(width: max(0, g.size.width * CGFloat(min(1, raw))))
          mark(at: rest, width: g.size.width)
          mark(at: full, width: g.size.width)
        }
      }
      .frame(height: 10)
      .accessibilityHidden(true)
    }
    .accessibilityElement(children: .combine)
    .animation(.linear(duration: 0.05), value: raw)
  }

  private func mark(at value: Float, width: CGFloat) -> some View {
    Rectangle().fill(.primary.opacity(0.6)).frame(width: 2, height: 16)
      .offset(x: width * CGFloat(min(1, max(0, value))) - 1)
  }
}

/// Two timed presses, light then firm, fitted into the rest and full forces.
struct StylusCalibrationSheet: View {
  @Environment(AppModel.self) private var model
  @Environment(\.dismiss) private var dismiss

  private var center: StylusCenter { model.stylusCenter }

  var body: some View {
    VStack(spacing: 24) {
      Image(systemName: "applepencil.and.scribble").font(.system(size: 44)).foregroundStyle(.tint)
        .accessibilityHidden(true)
      Text("Calibrate pressure").font(.title2.weight(.semibold))
      instruction
        .font(.body).multilineTextAlignment(.center).frame(maxWidth: 420)
        .fixedSize(horizontal: false, vertical: true)
      progress
      PressMeter(raw: center.rawPress, press: center.press, rest: center.calibration.restForce,
                 full: center.calibration.fullForce)
        .frame(maxWidth: 420)
      HStack(spacing: 12) {
        switch center.step {
        case .idle:
          Button("Cancel", role: .cancel) { dismiss() }
          Button("Reset to default") { center.resetCalibration() }
          Button("Start") { center.startCalibration() }.buttonStyle(.borderedProminent)
        case .light, .firm:
          Button("Cancel", role: .cancel) { center.cancelCalibration() }
        case .done:
          Button("Again") { center.startCalibration() }
          Button("Done") { dismiss() }.buttonStyle(.borderedProminent)
        }
      }
    }
    .padding(40)
    .frame(minWidth: 520)
    .onAppear { center.beginWatching() }
    .onDisappear {
      center.cancelCalibration()
      center.endWatching()
    }
  }

  @ViewBuilder private var instruction: some View {
    switch center.step {
    case .idle:
      Text("First press as lightly as you ever want to paint, then as firmly as is comfortable. Use the tip on a table, or squeeze the middle button: whichever way you paint. Each step counts only while you press.")
    case .light:
      Text("Press lightly and hold…")
    case .firm:
      Text("Now press firmly and hold…")
    case .done:
      Text("Done. The lightest press now paints a fine line and your firm press paints at full pressure.")
    }
  }

  @ViewBuilder private var progress: some View {
    switch center.step {
    case .light(let p): ProgressView(value: p) { Text("Light press") }.frame(maxWidth: 420)
    case .firm(let p): ProgressView(value: p) { Text("Firm press") }.frame(maxWidth: 420)
    case .idle, .done: EmptyView()
    }
  }
}
