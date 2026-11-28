// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// The Sketchbook window: your saved sketches and the samples as picture cards on the left; on the right the one you
// chose as a 3D diorama you can turn and zoom before you open it, with open, save, share, rename and delete. Every
// card is a diorama too: the sketch in miniature, in its own scene.

import PlumeRender
import StudioKit
import SwiftUI
import UIKit

struct SketchbookView: View {
  @Environment(AppModel.self) private var model
  @Environment(\.scenePhase) private var scenePhase
  @State private var book: SketchbookModel?

  var body: some View {
    Group {
      if let book {
        SketchbookContent(book: book)
      } else {
        ProgressView()
      }
    }
    .frame(minWidth: 820, minHeight: 560)
    .task { if book == nil { book = SketchbookModel(model: model) } }
    .onDisappear { book?.shutdown(); book = nil }
    .onChange(of: scenePhase) { _, phase in if phase == .active { book?.refresh() } }
    // The painting space shares the GPU with the preview: draw the preview at half rate while it is open.
    .onChange(of: model.spaceState, initial: true) { _, state in book?.diorama.maxFrameRate = state == .open ? 30 : 60 }
    .onChange(of: book != nil) { _, _ in book?.diorama.maxFrameRate = model.spaceState == .open ? 30 : 60 }
    // A pinch on this window must never also paint a stroke (ADR 0012): report it to the canvas side as "not a stroke".
    .simultaneousGesture(SpatialEventGesture()
      .onChanged { model.noteWindowPinches($0) }
      .onEnded { model.noteWindowPinches($0) })
  }
}

private struct SketchbookContent: View {
  @Environment(AppModel.self) private var model
  @Bindable var book: SketchbookModel
  @State private var importing = false
  @State private var renaming: SketchbookModel.Item?
  @State private var newName = ""
  @State private var deleting: SketchbookModel.Item?
  @State private var sendingLetter: SketchbookModel.Item?

  var body: some View {
    VStack(spacing: 0) {
      header
      Divider()
      if book.tab == .gallery {
        // The Icosa Gallery (Gallery/GalleryView.swift): its own grid and detail under the same tab picker.
        VStack(spacing: 0) {
          tabPicker
          GalleryView()
        }
      } else {
        HStack(alignment: .top, spacing: 0) {
          gallery
            .frame(minWidth: 360, idealWidth: 420, maxWidth: 480)
          Divider()
          detail
            .frame(maxWidth: .infinity)
        }
      }
    }
    .sheet(item: $sendingLetter) { item in
      LetterSendSheet(source: item.url, name: item.name, credit: item.credit?.sketchCredit ?? book.details?.credit)
    }
    .fileImporter(isPresented: $importing, allowedContentTypes: [.tiltSketch, .data], allowsMultipleSelection: false) { result in
      if case .success(let urls) = result, let url = urls.first { Task { await book.importFile(url) } }
    }
    .alert("Rename sketch", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
      TextField("Name", text: $newName)
      Button("Rename") {
        if let item = renaming { Task { await book.rename(item, to: newName) } }
        renaming = nil
      }
      Button("Cancel", role: .cancel) { renaming = nil }
    }
    .confirmationDialog("Delete for good?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
                        presenting: deleting) { item in
      Button("Delete \(item.name)", role: .destructive) { book.deleteForever(item) }
    } message: { _ in
      Text("This removes the sketch from this Apple Vision Pro. It cannot be undone.")
    }
  }

  // MARK: Header

  private var header: some View {
    HStack(spacing: 14) {
      VStack(alignment: .leading, spacing: 2) {
        Text("Sketchbook").font(.title.weight(.semibold)).accessibilityAddTraits(.isHeader)
        Text(verbatim: book.saveStatus).font(.footnote).foregroundStyle(.secondary)
      }
      Spacer()
      if let message = book.message {
        Text(verbatim: message)
          .font(.footnote)
          .foregroundStyle(.secondary)
          .lineLimit(2)
          .frame(maxWidth: 300, alignment: .trailing)
          .transition(.opacity)
      }
      Button { Task { await book.saveNow() } } label: { Label("Save now", systemImage: "square.and.arrow.down") }
        .accessibilityHint("Writes the sketch you are painting. It also saves by itself a few seconds after each change.")
      Button { importing = true } label: { Label("Open from Files", systemImage: "folder") }
      Button { book.newSketch() } label: { Label("New sketch", systemImage: "plus") }
        .buttonStyle(.borderedProminent)
    }
    .padding(.horizontal, 24)
    .padding(.vertical, 16)
    .animation(.easeInOut(duration: 0.2), value: book.message)
  }

  // MARK: Gallery

  private var tabPicker: some View {
    Picker("Show", selection: $book.tab) {
      Text("My Sketches").tag(SketchbookModel.Tab.mySketches)
      if !model.starters.isEmpty { Text("Starters").tag(SketchbookModel.Tab.starters) }
      if book.hasSamples { Text("Samples").tag(SketchbookModel.Tab.samples) }
      Text("Gallery").tag(SketchbookModel.Tab.gallery)
      if book.trashCount > 0 || book.tab == .recentlyDeleted {
        Text("Recently Deleted").tag(SketchbookModel.Tab.recentlyDeleted)
      }
    }
    .pickerStyle(.segmented)
    .padding(16)
  }

  private var gallery: some View {
    VStack(spacing: 0) {
      tabPicker

      if book.items.isEmpty {
        emptyState
      } else {
        ScrollView {
          LazyVGrid(columns: [GridItem(.adaptive(minimum: 160, maximum: 220), spacing: 14)], spacing: 14) {
            ForEach(book.items) { item in
              SketchCard(book: book, item: item)
            }
          }
          .padding(.horizontal, 16)
          .padding(.bottom, 20)
        }
      }
    }
  }

  @ViewBuilder private var emptyState: some View {
    VStack(spacing: 10) {
      Spacer()
      Image(systemName: book.tab == .recentlyDeleted ? "trash" : "scribble.variable")
        .font(.largeTitle).foregroundStyle(.secondary)
        .accessibilityHidden(true)
      Text(book.tab == .recentlyDeleted ? "Nothing here" : "No sketches yet").font(.headline)
      Text(book.tab == .recentlyDeleted
           ? "Deleted sketches wait here for 30 days."
           : "Paint something and it appears here: sketches save by themselves. You can also open a Tilt Brush or Open Brush sketch from Files.")
        .font(.footnote)
        .foregroundStyle(.secondary)
        .multilineTextAlignment(.center)
        .padding(.horizontal, 32)
      Spacer()
    }
    .frame(maxWidth: .infinity)
  }

  // MARK: Detail

  private var detail: some View {
    VStack(alignment: .leading, spacing: 16) {
      DioramaViewport(controller: book.diorama)
        .aspectRatio(4.0 / 3.0, contentMode: .fit)
        .frame(maxWidth: .infinity)

      if let item = book.selected {
        VStack(alignment: .leading, spacing: 6) {
          HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(verbatim: item.name).font(.title2.weight(.semibold)).lineLimit(2)
              .accessibilityAddTraits(.isHeader)
            if book.isCurrent(item) {
              Text("Open now")
                .font(.caption.weight(.semibold))
                .padding(.horizontal, 8).padding(.vertical, 3)
                .background(Color.accentColor.opacity(0.25), in: Capsule())
            }
          }
          Text(verbatim: detailLine(item)).font(.footnote).foregroundStyle(.secondary)
          if let credit = item.credit?.sketchCredit ?? book.details?.credit {
            // CC BY: title, artist, source and licence go with the work, in every copy (the credit is in the file).
            VStack(alignment: .leading, spacing: 4) {
              Text(verbatim: credit.line).font(.footnote).foregroundStyle(.secondary)
              HStack(spacing: 14) {
                if let source = credit.source {
                  Link(destination: source) { Label("Original on Icosa Gallery", systemImage: "arrow.up.right.square") }
                }
                if let url = credit.licenseURL { Link(credit.license, destination: url) } else { Text(verbatim: credit.license) }
              }
            }
            .font(.footnote)
          }
        }
        actions(for: item)
      } else {
        Spacer()
      }
      Spacer(minLength: 0)
    }
    .padding(24)
  }

  private func detailLine(_ item: SketchbookModel.Item) -> String {
    var parts: [String] = []
    if let strokes = book.details?.strokes { parts.append(String(localized: "\(strokes) strokes")) }
    if let scene = book.details?.scene { parts.append(scene) }
    if let credit = item.credit {
      // A shipped sample: the gallery's artist (files often carry a placeholder author) and the license, as CC BY asks.
      parts.append(ByteCountFormatter.string(fromByteCount: item.size, countStyle: .file))
      parts.append(String(localized: "by \(credit.artist)"))
      return parts.joined(separator: " · ")
    }
    parts.append(item.modified.formatted(.relative(presentation: .named)))
    parts.append(ByteCountFormatter.string(fromByteCount: item.size, countStyle: .file))
    if let authors = book.details?.authors, !authors.isEmpty {
      parts.append(String(localized: "by \(authors.formatted(.list(type: .and)))"))
    }
    return parts.joined(separator: " · ")
  }

  /// The main action on its own line, the rest as a wrapping grid of labelled buttons (the detail pane can be narrow).
  @ViewBuilder private func actions(for item: SketchbookModel.Item) -> some View {
    VStack(alignment: .leading, spacing: 10) {
      switch item.kind {
      case .saved:
        Button { Task { await book.open(item) } } label: {
          Label(book.isCurrent(item) ? "Keep painting" : "Open to paint", systemImage: "paintbrush.pointed")
            .frame(maxWidth: .infinity)
        }
        .buttonStyle(.borderedProminent)
        .controlSize(.large)
        secondaryActions {
          if book.isCurrent(item) {
            Button { Task { await book.saveCopy() } } label: { Label("Save a copy", systemImage: "doc.on.doc") }
          } else {
            Button { Task { await book.duplicate(item) } } label: { Label("Duplicate", systemImage: "doc.on.doc") }
          }
          Button { newName = item.name; renaming = item } label: { Label("Rename", systemImage: "pencil") }
          ShareLink(item: SketchFile(url: item.url), preview: SharePreview(item.name)) { Label("Share", systemImage: "square.and.arrow.up") }
          Button { sendingLetter = item } label: { Label("Send as letter…", systemImage: "envelope") }
          Button(role: .destructive) { book.moveToTrash(item) } label: { Label("Delete", systemImage: "trash") }
        }
      case .sample:
        Button { Task { await book.open(item) } } label: {
          Label("Open to paint over", systemImage: "paintbrush.pointed").frame(maxWidth: .infinity)
        }
        .buttonStyle(.borderedProminent)
        .controlSize(.large)
        secondaryActions {
          Button { Task { await book.duplicate(item) } } label: { Label("Add to My Sketches", systemImage: "plus.square.on.square") }
          Button { sendingLetter = item } label: { Label("Send as letter…", systemImage: "envelope") }
        }
      case .trashed:
        Button { book.restore(item) } label: { Label("Restore", systemImage: "arrow.uturn.backward").frame(maxWidth: .infinity) }
          .buttonStyle(.borderedProminent)
          .controlSize(.large)
        secondaryActions {
          Button(role: .destructive) { deleting = item } label: { Label("Delete for good", systemImage: "trash") }
        }
      }
    }
  }

  private func secondaryActions<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
    LazyVGrid(columns: [GridItem(.adaptive(minimum: 230), spacing: 10, alignment: .leading)], alignment: .leading, spacing: 10) {
      // Two lines, not one: longer languages and larger text wrap instead of cutting the label off.
      content().lineLimit(2).frame(maxWidth: .infinity)
    }
    .buttonStyle(.bordered)
  }
}

// MARK: - Card

/// One sketch as a picture card: its diorama (rendered in the background; the picture stored in the file stands in
/// until it is ready), its name and how long ago it changed.
private struct SketchCard: View {
  let book: SketchbookModel
  let item: SketchbookModel.Item
  @State private var image: UIImage?

  var body: some View {
    let selected = book.selectedID == item.id
    Button { book.select(item) } label: {
      VStack(alignment: .leading, spacing: 8) {
        ZStack {
          Rectangle().fill(Color(red: 0.03, green: 0.03, blue: 0.06))
          if let image {
            Image(uiImage: image).resizable().scaledToFill().transition(.opacity)
          } else {
            ProgressView().controlSize(.small)
          }
        }
        .aspectRatio(4.0 / 3.0, contentMode: .fit)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous)
          .strokeBorder(selected ? Color.accentColor : Color.white.opacity(0.12), lineWidth: selected ? 4 : 1))
        VStack(alignment: .leading, spacing: 2) {
          HStack(spacing: 6) {
            Text(verbatim: item.name).font(.subheadline.weight(.semibold)).lineLimit(1)
            if book.isCurrent(item) { Image(systemName: "paintbrush.pointed.fill").font(.caption2).foregroundStyle(Color.accentColor) }
            if item.kind == .saved { PinnedBadge(fileName: item.url.lastPathComponent) }
          }
          if let credit = item.credit {
            Text(verbatim: credit.artist).font(.caption).foregroundStyle(.secondary).lineLimit(1)
          } else if item.kind != .sample {
            Text(item.modified, format: .relative(presentation: .named)).font(.caption).foregroundStyle(.secondary)
          }
        }
        .padding(.horizontal, 4)
      }
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .hoverEffect()
    .accessibilityLabel(Text(verbatim: item.credit.map { String(localized: "\(item.name), by \($0.artist)") } ?? item.name))
    .accessibilityValue(book.isCurrent(item) ? Text("Open now") : Text(verbatim: ""))
    .accessibilityHint("Shows it in the preview")
    .accessibilityAddTraits(selected ? .isSelected : [])
    .task(id: DioramaThumbnails.key(for: item.url)) {
      if let cached = book.thumbnails.cached(for: item.url) {
        image = cached
        return
      }
      if image == nil { image = await book.storedThumbnail(for: item) }
      if let rendered = await book.thumbnails.image(for: item.url) {
        withAnimation(.easeInOut(duration: 0.25)) { image = rendered }
      }
    }
  }
}
