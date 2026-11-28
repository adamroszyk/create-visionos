// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// The "Reference images" section of the Studio's Tools panel (TLS-27): add a photo from Photos or Files to trace,
// then set each one's opacity, pin it so a pinch paints over it instead of moving it, bring it back in front of you,
// flip it, or delete it. In the space, pinch an image to move and turn it; pinch with the other hand too to resize it.

import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

struct ReferenceImagesSectionView: View {
  @Environment(AppModel.self) private var model
  @State private var photo: PhotosPickerItem?
  @State private var importingFile = false

  private var controller: ReferenceImageController { model.referenceImages }

  var body: some View {
    GroupBox("Reference images") {
      VStack(alignment: .leading, spacing: 12) {
        Text("Add a photo to trace. Pinch it to move it, pinch with your other hand too to resize it.")
          .font(.footnote)
          .foregroundStyle(.secondary)

        HStack(spacing: 12) {
          PhotosPicker(selection: $photo, matching: .images, preferredItemEncoding: .current) {
            Label("Add from Photos", systemImage: "photo.badge.plus")
          }
          Button { importingFile = true } label: {
            Label("Add from Files", systemImage: "folder.badge.plus")
          }
          if controller.importing { ProgressView() }
        }

        if let message = controller.importMessage {
          Text(message).font(.footnote).foregroundStyle(.secondary)
        }

        ForEach(controller.items) { item in
          row(item)
        }
      }
      .frame(maxWidth: .infinity, alignment: .leading)
    }
    .onChange(of: photo) { _, item in
      guard let item else { return }
      photo = nil
      Task {
        guard let data = try? await item.loadTransferable(type: Data.self) else {
          controller.importMessage = String(localized: "That photo could not be loaded.")
          return
        }
        await controller.add(data: data, suggestedName: String(localized: "Photo"))
      }
    }
    .fileImporter(isPresented: $importingFile, allowedContentTypes: [.image]) { result in
      guard case .success(let url) = result else { return }
      Task {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        guard let data = try? Data(contentsOf: url) else {
          controller.importMessage = String(localized: "That file could not be read.")
          return
        }
        await controller.add(data: data, suggestedName: url.deletingPathExtension().lastPathComponent)
      }
    }
  }

  private func row(_ item: ReferenceImageController.Item) -> some View {
    HStack(spacing: 12) {
      Group {
        if let image = item.image {
          Image(decorative: image, scale: 1).resizable().aspectRatio(contentMode: .fill)
        } else {
          Image(systemName: "photo").foregroundStyle(.secondary)
        }
      }
      .frame(width: 56, height: 56)
      .clipShape(RoundedRectangle(cornerRadius: 8))

      VStack(alignment: .leading, spacing: 4) {
        Text(verbatim: item.name).font(.subheadline).lineLimit(1)
        if item.image == nil {
          Text("Missing from this sketch").font(.caption).foregroundStyle(.secondary)
        }
        HStack {
          Image(systemName: "circle.lefthalf.filled").foregroundStyle(.secondary)
          Slider(value: Binding(get: { Double(item.opacity) }, set: { controller.setOpacity(item.id, $0) }), in: 0.05 ... 1)
            .accessibilityLabel(Text("Opacity"))
        }
      }

      Toggle(isOn: Binding(get: { item.pinned }, set: { controller.setPinned(item.id, $0) })) {
        Image(systemName: item.pinned ? "pin.fill" : "pin")
      }
      .toggleStyle(.button)
      .help(Text("Pin: a pinch paints over it instead of moving it"))
      .accessibilityLabel(Text(item.pinned ? "Unpin" : "Pin"))

      Menu {
        Button { controller.bringToMe(item.id) } label: { Label("Bring in front of me", systemImage: "scope") }
        Button { controller.flip(item.id) } label: { Label("Flip", systemImage: "arrow.left.and.right.righttriangle.left.righttriangle.right") }
        Button(role: .destructive) { controller.delete(item.id) } label: { Label("Delete", systemImage: "trash") }
      } label: {
        Image(systemName: "ellipsis.circle")
      }
      .accessibilityLabel(Text("More"))
    }
  }
}
