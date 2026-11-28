// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// Settings: everything you set once and forget (painting hand, palette behaviour, stylus, sounds, immersion, help), out of the
// way of painting. A tab of the main window before you paint, and a panel under the session bar while you paint.
// Developer switches (pinch trigger, painting off, status counters) sit in a closed Developer group at the bottom.

import PlumeInput
import PlumeRender
import PlumeUI
import SwiftUI

struct SettingsView: View {
  @Environment(AppModel.self) private var model
  @Environment(\.openURL) private var openURL
  @AppStorage(RenderDefaults.foveationKey) private var foveation = true
  @AppStorage(AppDefaults.showDiagnosticsKey) private var showDiagnostics = false
  @State private var showingAcknowledgements = false
  @State private var copiedAt: Date?
  @State private var developerOpen = false

  var body: some View {
    @Bindable var model = model
    Form {
      Section {
        Picker("Painting hand", selection: $model.dominant) {
          Text("Right").tag(PlumeInput.Chirality.right)
          Text("Left").tag(PlumeInput.Chirality.left)
        }
        Toggle("Taper stroke ends", isOn: Binding(get: { model.strokeTaper }, set: { model.setStrokeTaper($0) }))
        Toggle("Experimental brushes", isOn: Binding(get: { model.experimentalBrushes },
                                                     set: { model.setExperimentalBrushes($0) }))
      } header: {
        Text("Painting")
      } footer: {
        Text("Tapered strokes ease in and flick out. Experimental adds \(model.catalog.experimentalPickerBrushes.count - model.catalog.pickerBrushes.count) unfinished Tilt Brush brushes on their own palette page.")
      }

      Section {
        Toggle("Hand palette", isOn: $model.paletteEnabled)
        Toggle("Show whenever my hand is raised", isOn: $model.paletteAlwaysShown)
          .disabled(!model.paletteEnabled)
      } header: {
        Text("Hand palette")
      } footer: {
        paletteFooter
      }

      StylusSettingsSection()

      RoomSettingsSection()

      Section {
        Picker("Immersion", selection: Binding(get: { model.immersion }, set: { model.setImmersion($0) })) {
          ForEach(ImmersionChoice.allCases) { Text($0.title).tag($0) }
        }
        .disabled(model.spaceState != .closed)
        Toggle("Sound effects", isOn: Binding(get: { model.soundEffects }, set: { model.setSoundEffects($0) }))
      } header: {
        Text("Space and sound")
      } footer: {
        Text(model.spaceState == .closed
             ? "Passthrough paints in your room; Full replaces it with the scene. The palette's Immersive button switches while you paint."
             : "Immersion changes the next time you enter.")
      }

      Section("Help") {
        Button { model.onboarding.replay(); model.studioTab = .home; model.sessionPanel = nil } label: {
          Label("Replay the tutorial", systemImage: "sparkles")
        }
        Button { showingAcknowledgements = true } label: { Label("Acknowledgements", systemImage: "doc.text") }
        Button {
          _ = model.copyDiagnostics()
          copiedAt = Date()
        } label: {
          Label(copiedAt == nil ? "Copy diagnostics" : "Copied", systemImage: "doc.on.doc")
        }
        .accessibilityHint("Copies a short technical report you can paste into a bug report. Nothing is sent.")
        .task(id: copiedAt) {
          guard copiedAt != nil else { return }
          try? await Task.sleep(for: .seconds(4))
          copiedAt = nil
        }
        if let url = ReleaseInfo.privacyPolicyURL {
          Button { openURL(url) } label: { Label("Privacy policy", systemImage: "hand.raised") }
        }
        if let url = ReleaseInfo.supportURL {
          Button { openURL(url) } label: { Label("Support", systemImage: "questionmark.circle") }
        }
      }

      Section {
        DisclosureGroup("Developer", isExpanded: $developerOpen) {
          Picker("A stroke starts with", selection: $model.paintTrigger) {
            Text("System pinch").tag(PinchArbiter.Trigger.systemConfirmed)
            Text("Hand tracking only").tag(PinchArbiter.Trigger.handTracking)
          }
          Toggle("Painting on", isOn: $model.paintingEnabled)
          Toggle("Foveated rendering", isOn: $foveation)
            .disabled(model.spaceState != .closed)
          Toggle("Show hand and pinch counters", isOn: $showDiagnostics)
        }
      } footer: {
        Text("Create Brush \(ReleaseInfo.version) (\(ReleaseInfo.build)) · no accounts, no tracking, nothing leaves your device")
      }
    }
    .sheet(isPresented: $showingAcknowledgements) { AcknowledgementsView() }
  }

  /// One whole sentence per hand, so each language can place "left" and "right" where its grammar wants them.
  private var paletteFooter: Text {
    switch (model.paletteAlwaysShown, model.dominant == .right) {
    case (true, true):
      Text("Raise your left hand in front of you and the palette rides beside it. Point with your painting hand and pinch to choose. Make a fist to put it away.")
    case (true, false):
      Text("Raise your right hand in front of you and the palette rides beside it. Point with your painting hand and pinch to choose. Make a fist to put it away.")
    case (false, true):
      Text("Raise your left hand with the palm facing sideways to show the palette. Point with your painting hand and pinch to choose.")
    case (false, false):
      Text("Raise your right hand with the palm facing sideways to show the palette. Point with your painting hand and pinch to choose.")
    }
  }
}
