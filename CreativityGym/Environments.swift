// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// Scenes ("environments"): the Tilt Brush stage a sketch lives in. Full immersion shows the whole scene
// (sky, stage, lights, fog, dust); over passthrough the environments that have props put them in your
// room (the Dress Form, the Pedestal). The choice is undoable (`SwitchEnvironmentCommand`), saved in the
// sketch (`metadata.environmentPreset`) and applied when a sketch opens (gap analysis 09, ENV-15/18/19).
//
// The renderer does the drawing (`PlumeRender/Environment`); this file is the model and the picker.

import BrushKit
import Observation
import PlumeRender
import SketchModel
import SwiftUI
import UIKit

@Observable
final class EnvironmentController {
  /// Environments that put props in the room over passthrough. Mirrors `PROP_NODES` in
  /// Tools/import_content.py (the importer decides which meshes are props).
  static let passthroughProps: Set<String> = ["DressForm", "Pedestal", "Snowman", "Space"]

  /// The 12 selectable presets in Tilt Brush's picker order.
  let presets: [EnvironmentPreset]
  /// The preset in use. New sketches start in Standard, as upstream does.
  private(set) var selected = EnvironmentCatalog.standardGuid

  @ObservationIgnored private let all: [EnvironmentPreset]
  @ObservationIgnored private let document: PaintDocument
  @ObservationIgnored private let session: RenderSession
  @ObservationIgnored private var observedSketch: ObjectIdentifier?
  @ObservationIgnored private static let icons = NSCache<NSString, UIImage>()

  init(document: PaintDocument, session: RenderSession) {
    let all = (try? EnvironmentCatalog.bundled()) ?? []
    self.all = all
    presets = EnvironmentCatalog.pickerPresets(from: all)
    self.document = document
    self.session = session
    observeSketch()
    apply(instant: false)
  }

  var selectedPreset: EnvironmentPreset? { presets.first { $0.guid == selected } }

  func hasRoomProps(_ preset: EnvironmentPreset) -> Bool { Self.passthroughProps.contains(preset.name) }

  // MARK: Choosing

  /// A choice from the picker: one undo step, kept in the sketch. Choosing the shown scene does nothing.
  func choose(_ guid: UUID) {
    guard guid != selected, EnvironmentCatalog.selectablePreset(guid: guid, in: all) != nil else { return }
    let sketch = document.sketch
    let command = SwitchEnvironmentCommand(oldEnvironment: selected, newEnvironment: guid,
                                           oldMode: sketch.immersionMode, newMode: sketch.immersionMode)
    // `onRedo` writes the metadata and emits `.sceneChanged`, which `observeSketch` turns into `sync`.
    document.undoStack.perform(command, on: sketch)
  }

  /// Chooses an environment by its name ("DressForm") or the name the picker shows ("Dress Form"). Launch
  /// argument `-PlumeEnvironment`. Returns false for an unknown name.
  @discardableResult
  func choose(named name: String) -> Bool {
    guard let preset = presets.first(where: { $0.name == name || $0.displayName == name }) else { return false }
    choose(preset.guid)
    return true
  }

  /// A sketch was opened: show the environment its file names (an unknown or unselectable GUID keeps the
  /// current one, `SaveLoadScript.cs:552-565`). The fade is skipped, the scene was just replaced.
  func adopt() {
    observeSketch()
    sync(instant: true)
  }

  /// A new canvas: back to the default environment (`App.cs:1096`).
  func reset() {
    observeSketch()
    sync(instant: false)
  }

  // MARK: Plumbing

  /// Follows the sketch: undo and redo of a switch arrive here as `.sceneChanged`. Observers cannot be
  /// removed, so each sketch object is observed once.
  private func observeSketch() {
    let sketch = document.sketch
    guard observedSketch != ObjectIdentifier(sketch) else { return }
    observedSketch = ObjectIdentifier(sketch)
    sketch.observe { [weak self, weak sketch] change in
      guard change == .sceneChanged, let self, let sketch, sketch === self.document.sketch else { return }
      self.sync(instant: false)
    }
  }

  private func sync(instant: Bool) {
    let wanted = document.sketch.metadata.environmentPreset
    guard wanted != selected else { return }
    guard EnvironmentCatalog.selectablePreset(guid: wanted, in: all) != nil else { return }
    selected = wanted
    apply(instant: instant)
  }

  private func apply(instant: Bool) {
    session.setEnvironment(selectedPreset.map { EnvironmentSelection(preset: $0, instant: instant) })
  }

  // MARK: Icons

  /// `<bundle>/Environments/Icons/<Name>.png` (the picker icons the importer copies), nil when missing.
  func icon(for preset: EnvironmentPreset, in bundle: Bundle = .main) -> UIImage? {
    let key = preset.name as NSString
    if let hit = Self.icons.object(forKey: key) { return hit }
    guard let url = bundle.resourceURL?.appendingPathComponent("Environments/Icons/\(preset.name).png"),
          let image = UIImage(contentsOfFile: url.path) else { return nil }
    Self.icons.setObject(image, forKey: key)
    return image
  }
}

/// The "Scene" section of the Studio window: a grid of the 12 Tilt Brush environments.
struct EnvironmentSectionView: View {
  @Environment(AppModel.self) private var model

  var body: some View {
    let env = model.environments
    GroupBox("Scene") {
      VStack(alignment: .leading, spacing: 12) {
        Text("Full immersion shows the whole scene. Over passthrough, the Dress Form, Pedestal, Snowman and Moon stand in your room, ready to paint around.")
          .font(.footnote)
          .foregroundStyle(.secondary)
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 88, maximum: 110), spacing: 12)], spacing: 12) {
          ForEach(env.presets) { preset in
            let isSelected = preset.guid == env.selected
            Button { env.choose(preset.guid) } label: {
              VStack(spacing: 6) {
                ZStack(alignment: .topTrailing) {
                  Group {
                    if let icon = env.icon(for: preset) {
                      Image(uiImage: icon).resizable().interpolation(.high).scaledToFit()
                    } else {
                      Image(systemName: "photo").font(.largeTitle).foregroundStyle(.secondary)
                    }
                  }
                  .frame(width: 72, height: 72)
                  .clipShape(RoundedRectangle(cornerRadius: 12))
                  .overlay(RoundedRectangle(cornerRadius: 12)
                    .strokeBorder(isSelected ? Color.accentColor : Color.white.opacity(0.15),
                                  lineWidth: isSelected ? 4 : 1))
                  if env.hasRoomProps(preset) {
                    Image(systemName: "figure.stand")
                      .font(.caption2)
                      .padding(4)
                      .background(.thinMaterial, in: Circle())
                      .accessibilityHidden(true)
                  }
                }
                Text(verbatim: DisplayNames.scene(preset))
                  .font(.caption)
                  .lineLimit(2)
                  .multilineTextAlignment(.center)
              }
              .frame(maxWidth: .infinity)
              .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text(verbatim: DisplayNames.scene(preset)))
            .accessibilityAddTraits(isSelected ? .isSelected : [])
            .accessibilityHint(env.hasRoomProps(preset) ? Text("Stands in your room over passthrough") : Text(verbatim: ""))
          }
        }
        if let preset = env.selectedPreset, env.hasRoomProps(preset) {
          Label("\(DisplayNames.scene(preset)) is half a metre in front of where you entered.", systemImage: "figure.stand")
            .font(.footnote)
            .foregroundStyle(.secondary)
        }
        // The palette's Recenter and Immersive buttons, here too (ADR 0008: every palette action has a window twin, for
        // VoiceOver, Switch Control and a busy hand).
        HStack(spacing: 16) {
          Button("Place in front of me") { model.session.placeSceneInFrontOfUser() }
            .buttonStyle(.bordered)
            .accessibilityHint("Moves the scene and your painting in front of you")
          Toggle("Full immersion", isOn: Binding(get: { model.immersion == .full },
                                                 set: { model.setImmersion($0 ? .full : .mixed) }))
            .fixedSize()
        }
        .disabled(model.spaceState != .open)
        Text("Changing the scene is one undo step.").font(.footnote).foregroundStyle(.secondary)
      }
    }
  }
}
