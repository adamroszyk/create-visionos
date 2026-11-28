// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// The Layers sheet (room-and-sharing plan B2.3), opened from the session bar: every layer of the sketch, top layer
// first, with show/hide, lock, rename, add, delete, merge down and drag to reorder; tap a layer to paint on it. The
// main layer (Open Brush's main canvas) is always at the bottom and cannot be deleted or moved. Lock is Plume's own
// (Open Brush has none); it keeps a layer's strokes from being erased, picked or selected.
// Also here: the selection actions row of the Tools panel.

import PlumeUI
import SketchModel
import SwiftUI

struct LayersView: View {
  @Environment(AppModel.self) private var model
  @Environment(\.dismiss) private var dismiss
  @State private var renaming: Int?
  @State private var draftName = ""
  @State private var confirmDelete: Int?

  var body: some View {
    let doc = model.document
    // Read so the list follows every layer change (the sketch itself is not observable).
    let _ = doc.layersVersion
    let _ = doc.strokeCount
    let sketch = doc.sketch
    let rows = Array(sketch.layers.indices.reversed())
    NavigationStack {
      List {
        Section {
          ForEach(rows, id: \.self) { index in
            row(index, sketch: sketch)
              .moveDisabled(index == 0)
              .deleteDisabled(index == 0)
          }
          .onMove { from, to in move(from: from, to: to, count: rows.count) }
          .onDelete { offsets in
            if let d = offsets.first { confirmDelete = rows[d] }
          }
        } footer: {
          Text("New strokes go to the highlighted layer. Hidden and locked layers can't be erased or selected.")
        }
        if !model.selection.isEmpty {
          Section("Selection") {
            Menu {
              ForEach(rows, id: \.self) { index in
                Button(sketch.layers[index].name) { doc.moveStrokes(Array(model.selection.ids), toLayer: index) }
              }
            } label: {
              Label("Move \(model.selection.count) selected strokes to…", systemImage: "arrow.right.square")
            }
          }
        }
      }
      .navigationTitle("Layers")
      .toolbar {
        ToolbarItem(placement: .topBarLeading) {
          Button("Done") { dismiss() }
        }
        ToolbarItemGroup(placement: .topBarTrailing) {
          EditButton()
          Button { doc.addLayer() } label: { Label("Add Layer", systemImage: "plus") }
        }
      }
      .confirmationDialog("Delete layer?", isPresented: Binding(get: { confirmDelete != nil },
                                                                 set: { if !$0 { confirmDelete = nil } }),
                          presenting: confirmDelete) { index in
        Button("Move Strokes to Main Layer") { doc.deleteLayer(index, eraseStrokes: false) }
        Button("Delete Strokes Too", role: .destructive) { doc.deleteLayer(index, eraseStrokes: true) }
      } message: { index in
        Text("“\(sketch.layers.indices.contains(index) ? sketch.layers[index].name : "")” will be removed. You can undo this.")
      }
    }
    .frame(minWidth: 460, minHeight: 520)
  }

  @ViewBuilder private func row(_ index: Int, sketch: Sketch) -> some View {
    let doc = model.document
    let layer = sketch.layers[index]
    let active = sketch.activeLayer == index
    let strokes = sketch.activeStrokes(onLayer: index).count
    HStack(spacing: 12) {
      Button { doc.setLayerVisible(index, !layer.visible) } label: {
        Image(systemName: layer.visible ? "eye" : "eye.slash")
      }
      .buttonStyle(.borderless)
      .accessibilityLabel(layer.visible ? "Hide \(layer.name)" : "Show \(layer.name)")

      Button { doc.setLayerLocked(index, !layer.locked) } label: {
        Image(systemName: layer.locked ? "lock.fill" : "lock.open")
      }
      .buttonStyle(.borderless)
      .accessibilityLabel(layer.locked ? "Unlock \(layer.name)" : "Lock \(layer.name)")

      if renaming == index {
        TextField("Name", text: $draftName)
          .onSubmit {
            doc.renameLayer(index, to: draftName)
            renaming = nil
          }
          .textFieldStyle(.roundedBorder)
      } else {
        VStack(alignment: .leading, spacing: 2) {
          Text(verbatim: layer.name).font(.body.weight(active ? .semibold : .regular))
          Text("\(strokes) strokes").font(.caption).foregroundStyle(.secondary)
        }
        .opacity(layer.visible ? 1 : 0.5)
        Spacer()
        if active {
          Image(systemName: "paintbrush.pointed.fill").foregroundStyle(.tint)
            .accessibilityLabel("Painting on this layer")
        }
      }
    }
    .contentShape(Rectangle())
    .onTapGesture { doc.setActiveLayer(index) }
    .listRowBackground(active ? Color.accentColor.opacity(0.18) : nil)
    .accessibilityAddTraits(active ? .isSelected : [])
    .contextMenu {
      Button { draftName = layer.name; renaming = index } label: { Label("Rename", systemImage: "pencil") }
      if index > 0 {
        Button { doc.mergeLayerDown(index) } label: { Label("Merge Down", systemImage: "arrow.down.to.line") }
        Button(role: .destructive) { confirmDelete = index } label: { Label("Delete Layer", systemImage: "trash") }
      }
    }
  }

  /// The list shows the top layer first; the model counts from the main layer up.
  private func move(from: IndexSet, to: Int, count: Int) {
    guard let d = from.first else { return }
    let finalDisplay = to > d ? to - 1 : to
    let modelFrom = count - 1 - d
    let modelTo = count - 1 - finalDisplay
    model.document.moveLayer(from: modelFrom, to: max(modelTo, 1))
  }
}

/// The session bar's Layers button: opens the Layers sheet.
struct LayersBarButton: View {
  @Environment(AppModel.self) private var model
  @State private var showing = false

  var body: some View {
    Button { showing = true } label: { Label("Layers", systemImage: "square.3.layers.3d") }
      .labelStyle(.iconOnly)
      .buttonBorderShape(.circle)
      .help("Layers")
      .accessibilityLabel("Layers")
      .sheet(isPresented: $showing) { LayersView().environment(model) }
  }
}

/// Under the Tools panel's tool picker: what to do with the selection.
struct SelectionActionsRow: View {
  @Environment(AppModel.self) private var model

  var body: some View {
    let selection = model.selection
    HStack(spacing: 12) {
      Button { model.applyEditingFromWindow(.selectAll) } label: { Label("Select All", systemImage: "checkmark.rectangle.stack") }
      Button { model.applyEditingFromWindow(.duplicateSelection) } label: { Label("Duplicate", systemImage: "plus.square.on.square") }
        .disabled(selection.isEmpty)
      Button(role: .destructive) { model.applyEditingFromWindow(.deleteSelection) } label: { Label("Delete", systemImage: "trash") }
        .disabled(selection.isEmpty)
      if !selection.isEmpty {
        Text("\(selection.count) selected").font(.callout).foregroundStyle(.secondary)
      }
    }
    .buttonStyle(.bordered)
  }
}

extension AppModel {
  /// The Studio window's selection buttons go through the same path as the palette's.
  func applyEditingFromWindow(_ action: PaletteAction) { _ = applyEditing(action) }
}
