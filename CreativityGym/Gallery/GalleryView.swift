// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// The Sketchbook's Gallery tab: search and a grid of Icosa Gallery thumbnails on the left; the chosen sketch on the
// right with its title, artist, licence and link, "Open" and "Save to My Sketches", a Report link and "Hide this
// artist". The network is reached only from here (GalleryModel).

import StudioKit
import SwiftUI

struct GalleryView: View {
  @Environment(AppModel.self) private var model
  @State private var gallery: GalleryModel?

  var body: some View {
    Group {
      if let gallery {
        GalleryContent(gallery: gallery)
      } else {
        ProgressView()
      }
    }
    .task {
      guard gallery == nil else { return }
      let g = GalleryModel(model: model)
      gallery = g
      g.reload()
    }
  }
}

private struct GalleryContent: View {
  @Bindable var gallery: GalleryModel
  @State private var confirmHide: IcosaAsset?

  var body: some View {
    HStack(alignment: .top, spacing: 0) {
      VStack(spacing: 0) {
        searchBar
        grid
      }
      .frame(minWidth: 360, idealWidth: 420, maxWidth: 480)
      Divider()
      detail.frame(maxWidth: .infinity)
    }
    .confirmationDialog("Hide this artist?", isPresented: Binding(get: { confirmHide != nil }, set: { if !$0 { confirmHide = nil } }),
                        presenting: confirmHide) { asset in
      Button("Hide sketches by \(asset.artist)", role: .destructive) { gallery.hideAuthor(of: asset) }
    } message: { _ in
      Text("Their sketches stop showing in the Gallery on this Apple Vision Pro. You can show hidden artists again from the menu.")
    }
  }

  // MARK: Search and grid

  private var searchBar: some View {
    HStack(spacing: 10) {
      TextField("Search the Icosa Gallery", text: $gallery.query)
        .textFieldStyle(.roundedBorder)
        .submitLabel(.search)
        .onSubmit { gallery.reload() }
      Menu {
        Picker("Order", selection: $gallery.order) {
          Text("Most liked").tag(IcosaClient.Order.mostLiked)
          Text("Best").tag(IcosaClient.Order.best)
          Text("Newest").tag(IcosaClient.Order.newest)
        }
        Toggle("Hide brands and franchises", isOn: $gallery.filtersBrands)
        if !gallery.hiddenAuthors.isEmpty {
          Button("Show hidden artists again (\(gallery.hiddenAuthors.count))") { gallery.showHiddenAuthors() }
        }
      } label: {
        Label("Options", systemImage: "line.3.horizontal.decrease.circle").labelStyle(.iconOnly)
      }
      .accessibilityLabel("Gallery options")
    }
    .padding(.horizontal, 16)
    .padding(.bottom, 12)
  }

  @ViewBuilder private var grid: some View {
    if gallery.assets.isEmpty {
      VStack(spacing: 10) {
        Spacer()
        switch gallery.phase {
        case .loading, .idle:
          ProgressView("Loading the Gallery…")
        case .failed(let text):
          Image(systemName: "wifi.exclamationmark").font(.largeTitle).foregroundStyle(.secondary).accessibilityHidden(true)
          Text(verbatim: text).font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center).padding(.horizontal, 24)
          Button("Try again") { gallery.reload() }
        case .loaded:
          Text("Nothing found").font(.headline)
          Text("Try another word.").font(.footnote).foregroundStyle(.secondary)
        }
        Spacer()
      }
      .frame(maxWidth: .infinity)
    } else {
      ScrollView {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 160, maximum: 220), spacing: 14)], spacing: 14) {
          ForEach(gallery.assets) { asset in
            GalleryCard(asset: asset, selected: gallery.selectedID == asset.id) { gallery.selectedID = asset.id }
          }
        }
        .padding(.horizontal, 16)
        if gallery.hasMore {
          Button { gallery.loadMore() } label: {
            if gallery.phase == .loading { ProgressView() } else { Text("Show more") }
          }
          .padding(.vertical, 14)
        }
        Text("Curated Creative Commons sketches from the Icosa Gallery. Create Brush connects to it only while this tab is open.")
          .font(.caption2).foregroundStyle(.secondary).multilineTextAlignment(.center)
          .padding(.horizontal, 24).padding(.bottom, 20)
      }
    }
  }

  // MARK: Detail

  @ViewBuilder private var detail: some View {
    VStack(alignment: .leading, spacing: 14) {
      if let asset = gallery.selected {
        AsyncImage(url: asset.thumbnailURL) { image in
          image.resizable().scaledToFit()
        } placeholder: {
          Rectangle().fill(Color(red: 0.03, green: 0.03, blue: 0.06)).overlay(ProgressView())
        }
        .aspectRatio(4.0 / 3.0, contentMode: .fit)
        .frame(maxWidth: .infinity)
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .accessibilityLabel(Text(verbatim: asset.title))

        VStack(alignment: .leading, spacing: 6) {
          Text(verbatim: asset.title).font(.title2.weight(.semibold)).lineLimit(2).accessibilityAddTraits(.isHeader)
          Text("by \(asset.artist)").font(.headline).foregroundStyle(.secondary)
          HStack(spacing: 14) {
            Link(destination: asset.pageURL) { Label("On Icosa Gallery", systemImage: "arrow.up.right.square") }
            if let name = asset.licenseName, let url = asset.licenseURL { Link(name, destination: url) }
          }
          .font(.footnote)
          if let d = asset.description?.trimmingCharacters(in: .whitespacesAndNewlines), !d.isEmpty {
            Text(verbatim: d).font(.footnote).foregroundStyle(.secondary).lineLimit(4)
          }
        }

        let busy = gallery.busyAssetID == asset.id
        Button { Task { await gallery.open(asset) } } label: {
          Label(busy ? "Downloading…" : "Open to paint over", systemImage: "paintbrush.pointed").frame(maxWidth: .infinity)
        }
        .buttonStyle(.borderedProminent)
        .controlSize(.large)
        .disabled(gallery.busyAssetID != nil)
        HStack(spacing: 10) {
          Button { Task { await gallery.save(asset) } } label: { Label("Save to My Sketches", systemImage: "plus.square.on.square") }
            .disabled(gallery.busyAssetID != nil)
          Link(destination: asset.pageURL) { Label("Report", systemImage: "flag") }
            .accessibilityHint("Opens this sketch on the Icosa Gallery, where you can report it.")
          Button { confirmHide = asset } label: { Label("Hide artist", systemImage: "eye.slash") }
        }
        .buttonStyle(.bordered)
        .lineLimit(2)
        if let message = gallery.message {
          Text(verbatim: message).font(.footnote).foregroundStyle(.secondary)
        }
      } else {
        Spacer()
        Text("Choose a sketch to see it here.").foregroundStyle(.secondary).frame(maxWidth: .infinity)
      }
      Spacer(minLength: 0)
    }
    .padding(24)
  }
}

private struct GalleryCard: View {
  let asset: IcosaAsset
  let selected: Bool
  let choose: () -> Void

  var body: some View {
    Button(action: choose) {
      VStack(alignment: .leading, spacing: 8) {
        AsyncImage(url: asset.thumbnailURL) { image in
          image.resizable().scaledToFill()
        } placeholder: {
          Rectangle().fill(Color(red: 0.03, green: 0.03, blue: 0.06)).overlay(ProgressView().controlSize(.small))
        }
        .aspectRatio(4.0 / 3.0, contentMode: .fit)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous)
          .strokeBorder(selected ? Color.accentColor : Color.white.opacity(0.12), lineWidth: selected ? 4 : 1))
        VStack(alignment: .leading, spacing: 2) {
          Text(verbatim: asset.title).font(.subheadline.weight(.semibold)).lineLimit(1)
          Text(verbatim: asset.artist).font(.caption).foregroundStyle(.secondary).lineLimit(1)
        }
        .padding(.horizontal, 4)
      }
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .hoverEffect()
    .accessibilityLabel(Text(verbatim: "\(asset.title), by \(asset.artist)"))
    .accessibilityAddTraits(selected ? .isSelected : [])
  }
}
