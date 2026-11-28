// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// Home: the first thing you see. One big way in (keep painting the sketch you were on, or start a new one), your
// latest sketches one tap away, and the three gestures Plume runs on. Brushes, colours and scenes are not here: they
// live on the hand palette once you are painting.

import PlumeRender
import SwiftUI

struct HomeView: View {
  @Environment(AppModel.self) private var model
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @State private var stylus = StylusPresence()
  /// Opens the painting space (StudioView's Enter).
  let enterSpace: () async -> Void
  let openError: String?

  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 22) {
        header
          .padding(.horizontal, 28)
        // The first-run tour stays at the top while you try each step.
        OnboardingHost(enterSpace: enterSpace)
          .padding(.horizontal, 4)
        VStack(alignment: .leading, spacing: 22) {
          heroCard
          if !model.starters.isEmpty { starterWorlds }
          if !recent.isEmpty { recentSketches }
          gestures
        }
        .padding(.horizontal, 28)
      }
      .padding(.top, 24)
      .padding(.bottom, 28)
    }
  }

  // MARK: Header

  private var header: some View {
    HStack(alignment: .firstTextBaseline) {
      VStack(alignment: .leading, spacing: 4) {
        Text(verbatim: "Create Brush")
          .font(.extraLargeTitle2.weight(.bold))
          .accessibilityAddTraits(.isHeader)
          .foregroundStyle(LinearGradient(colors: [StudioAccent.color(forBrush: model.color),
                                                   StudioAccent.partner(forBrush: model.color)],
                                          startPoint: .leading, endPoint: .trailing))
        Text("Paint with light in your room.").font(.title3).foregroundStyle(.secondary)
      }
      Spacer()
      if let autosave = model.autosave { SaveStatusChip(status: autosave.status) }
    }
  }

  // MARK: The way in

  /// The sketch that opens when you enter: the one you were on, or a new one.
  private var currentName: String? {
    if let url = model.autosave?.currentURL { return url.deletingPathExtension().lastPathComponent }
    if case .loaded(let name, _, _, _, _) = model.loadState { return name }
    return nil
  }

  private var heroCard: some View {
    let hasPainting = model.document.strokeCount > 0 || currentName != nil
    return HStack(alignment: .center, spacing: 24) {
      heroText(hasPainting: hasPainting)
      // The painting itself, so "Keep painting" shows what you are going back to.
      if hasPainting, let url = model.autosave?.currentURL {
        Button { Task { await enterSpace() } } label: {
          SketchPicture(url: url, cornerRadius: 22)
            .frame(width: 280, height: 210)
        }
        .buttonStyle(.plain)
        .hoverEffect(.lift)
        .disabled(model.spaceState == .inTransition || isLoading)
        .accessibilityLabel("Keep painting")
      }
    }
    .padding(26)
    .frame(maxWidth: .infinity, alignment: .leading)
    .background {
      ZStack {
        RoundedRectangle(cornerRadius: 32, style: .continuous)
          .fill(LinearGradient(colors: [StudioAccent.color(forBrush: model.color).opacity(0.28),
                                        StudioAccent.partner(forBrush: model.color).opacity(0.10)],
                               startPoint: .topLeading, endPoint: .bottomTrailing))
        RoundedRectangle(cornerRadius: 32, style: .continuous)
          .strokeBorder(Color.white.opacity(0.18), lineWidth: 1)
      }
    }
    .animation(reduceMotion ? nil : .smooth(duration: 0.4), value: model.color)
  }

  private func heroText(hasPainting: Bool) -> some View {
    VStack(alignment: .leading, spacing: 18) {
      VStack(alignment: .leading, spacing: 6) {
        Text(hasPainting ? "Keep painting" : "Start a painting")
          .font(.footnote.weight(.semibold))
          .textCase(.uppercase)
          .tracking(0.9)
          .foregroundStyle(.secondary)
        Group {
          if hasPainting {
            Text(verbatim: currentName ?? String(localized: "Untitled sketch"))
          } else {
            Text("A blank canvas in your room")
          }
        }
        .font(.largeTitle.weight(.semibold))
        .lineLimit(1)
        .minimumScaleFactor(0.6)
        Group {
          if hasPainting {
            Text("\(model.document.strokeCount) strokes · saved on this Apple Vision Pro")
          } else if stylus.connected {
            Text("Squeeze the Muse's middle button to paint in the air.")
          } else {
            Text("Pinch your thumb and index finger to paint in the air.")
          }
        }
        .foregroundStyle(.secondary)
      }
      .accessibilityElement(children: .combine)
      // One row when it fits; stacked at large text sizes and in longer languages, so no button is cut off.
      ViewThatFits(in: .horizontal) {
        HStack(spacing: 12) { heroButtons(hasPainting: hasPainting) }
        VStack(alignment: .leading, spacing: 12) { heroButtons(hasPainting: hasPainting) }
      }
      statusLine
    }
    .frame(maxWidth: .infinity, alignment: .leading)
  }

  @ViewBuilder private func heroButtons(hasPainting: Bool) -> some View {
    // While the tour is up, its own "Start painting" is the way in: one primary button, not two.
    if !model.onboarding.isActive { enterButton(hasPainting: hasPainting) }
    if hasPainting {
      Button { model.newCanvas() } label: { Label("New canvas", systemImage: "plus") }
        .controlSize(.large)
    }
    Button { model.studioTab = .sketchbook } label: { Label("Open a sketch", systemImage: "square.grid.2x2") }
      .controlSize(.large)
    PaintTogetherButton()
    Spacer(minLength: 0)
  }

  private func enterButton(hasPainting: Bool) -> some View {
    Button { Task { await enterSpace() } } label: {
      HStack(spacing: 10) {
        if model.spaceState == .inTransition {
          ProgressView().controlSize(.small)
        } else {
          Image(systemName: "paintbrush.pointed.fill")
            .accessibilityHidden(true)
        }
        Text(hasPainting ? "Keep painting" : "Start painting")
      }
      .frame(minWidth: 180)
    }
    .buttonStyle(.borderedProminent)
    .controlSize(.extraLarge)
    .disabled(model.spaceState == .inTransition || isLoading)
    .accessibilityHint("Opens the painting space around you")
  }

  private var isLoading: Bool {
    if case .loading = model.loadState { return true }
    return false
  }

  /// Only says something when something needs saying: loading, a failure, or hand tracking turned off.
  @ViewBuilder private var statusLine: some View {
    if let openError {
      Label(openError, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.red).font(.callout)
    } else if model.session.trackingDenied {
      Label("Hand tracking is off for Create Brush. Turn it on in Settings > Privacy & Security > Hand Tracking, then try again.",
            systemImage: "hand.raised.slash").foregroundStyle(.red).font(.callout)
    } else {
      switch model.loadState {
      case .loading(let name):
        Label("Opening \(name)…", systemImage: "hourglass").foregroundStyle(.secondary).font(.callout)
      case .failed(let message):
        Label(message, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.red).font(.callout).lineLimit(2)
      default:
        EmptyView()
      }
    }
  }

  // MARK: Recent sketches

  private var recent: [SketchStore.Entry] {
    guard let autosave = model.autosave else { return [] }
    let current = autosave.currentURL?.standardizedFileURL
    return Array(autosave.entries.filter { $0.url.standardizedFileURL != current }.prefix(4))
  }

  // MARK: Scene Starters

  /// Finished worlds to open on your table and build onto: the quickest way to see what the Build pages can do.
  private var starterWorlds: some View {
    VStack(alignment: .leading, spacing: 12) {
      HStack {
        Text("Start from a world").font(.title3.weight(.semibold)).accessibilityAddTraits(.isHeader)
        Spacer()
        Button("See all") { model.studioTab = .sketchbook }.buttonStyle(.borderless)
      }
      ScrollView(.horizontal, showsIndicators: false) {
        LazyHStack(spacing: 14) {
          ForEach(model.starters.prefix(4)) { starter in
            Button {
              Task {
                await model.select(starter).value
                await enterSpace()
              }
            } label: {
              VStack(alignment: .leading, spacing: 4) {
                SketchPicture(url: starter.url, cornerRadius: 14)
                  .frame(width: 220, height: 165)
                  .padding(.bottom, 6)
                Text(verbatim: starter.name).font(.headline).lineLimit(1)
                Text("Open it on your table, then add to it").font(.caption).foregroundStyle(.secondary)
              }
              .padding(12)
              .background(RoundedRectangle(cornerRadius: 20, style: .continuous).fill(Color.primary.opacity(0.06)))
              .contentShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
            }
            .buttonStyle(.plain)
            .hoverEffect()
            .accessibilityHint("Opens this world and enters your room")
          }
        }
      }
    }
  }

  private var recentSketches: some View {
    VStack(alignment: .leading, spacing: 12) {
      HStack {
        Text("Recent").font(.title3.weight(.semibold)).accessibilityAddTraits(.isHeader)
        Spacer()
        Button("See all") { model.studioTab = .sketchbook }.buttonStyle(.borderless)
      }
      LazyVGrid(columns: [GridItem(.adaptive(minimum: 200), spacing: 14)], spacing: 12) {
        ForEach(recent) { entry in
          Button { model.openSaved(entry) } label: {
            VStack(alignment: .leading, spacing: 4) {
              SketchPicture(url: entry.url, cornerRadius: 14)
                .aspectRatio(4 / 3, contentMode: .fit)
                .padding(.bottom, 6)
              Text(verbatim: entry.name).font(.headline).lineLimit(1)
              Text(entry.modified, format: .relative(presentation: .named)).font(.caption).foregroundStyle(.secondary)
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 20, style: .continuous).fill(Color.primary.opacity(0.06)))
            .contentShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
          }
          .buttonStyle(.plain)
          .hoverEffect()
          .accessibilityHint("Opens this sketch")
        }
      }
    }
  }

  // MARK: Gestures

  private var gestures: some View {
    let leftPalette = model.dominant == .right
    return VStack(alignment: .leading, spacing: 12) {
      Text("How to paint").font(.title3.weight(.semibold)).accessibilityAddTraits(.isHeader)
      HStack(alignment: .top, spacing: 12) {
        if stylus.connected {
          GestureTile(symbol: "applepencil.gen2", title: "Paint with the Muse",
                      detail: "Squeeze the middle button, or press the tip on a surface. Touch palette buttons with the tip.")
        } else {
          GestureTile(symbol: "hand.pinch.fill", title: "Pinch to paint",
                      detail: "Hold thumb and index finger together and move your hand.")
        }
        GestureTile(symbol: "hand.raised.fill", title: leftPalette ? "Raise your left hand" : "Raise your right hand",
                    detail: "Your palette appears beside it: brushes, colours, tools and scenes.")
        GestureTile(symbol: "hands.clap.fill", title: "Two fists to move",
                    detail: "Close both hands to grab the painting; pull apart to zoom.")
      }
    }
  }
}

private struct GestureTile: View {
  let symbol: String
  let title: LocalizedStringKey
  let detail: LocalizedStringKey

  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      Image(systemName: symbol)
        .font(.title)
        .symbolRenderingMode(.hierarchical)
        .accessibilityHidden(true)
      Text(title).font(.headline)
      Text(detail).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }
    .padding(16)
    .frame(maxWidth: .infinity, minHeight: 150, alignment: .topLeading)
    .background(RoundedRectangle(cornerRadius: 20, style: .continuous).fill(Color.primary.opacity(0.05)))
    .accessibilityElement(children: .combine)
  }
}
