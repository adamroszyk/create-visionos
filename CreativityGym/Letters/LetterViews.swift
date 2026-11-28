// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// Spatial letters in the interface: the "Send as letter" sheet (Sketchbook detail), the card that shows who a letter
// is from and its message (an ornament above the main window while the letter plays), and the host modifier that
// opens the painting space when a letter arrives (one line in PlumeApp).

import StudioKit
import SwiftUI
import UniformTypeIdentifiers

/// A letter file as something to share.
struct LetterFile: Transferable {
  let url: URL
  static var transferRepresentation: some TransferRepresentation {
    FileRepresentation(exportedContentType: .plumeLetter) { SentTransferredFile($0.url) }
  }
}

// MARK: - Send

struct LetterSendSheet: View {
  @Environment(AppModel.self) private var model
  @Environment(\.dismiss) private var dismiss
  let source: URL
  let name: String
  var credit: SketchCredit?

  @State private var message = ""
  @State private var from = UserDefaults.standard.string(forKey: LetterCenter.fromKey) ?? ""
  @State private var made: URL?
  @State private var working = false
  @State private var error: String?

  var body: some View {
    NavigationStack {
      Form {
        Section {
          TextField("Your message", text: $message, axis: .vertical)
            .lineLimit(3 ... 6)
            .onChange(of: message) { _, m in if m.count > SketchLetter.maxMessageLength { message = String(m.prefix(SketchLetter.maxMessageLength)) } }
          TextField("From (optional)", text: $from)
            .onChange(of: from) { _, f in if f.count > SketchLetter.maxFromLength { from = String(f.prefix(SketchLetter.maxFromLength)) } }
        } header: {
          Text("A letter of \(name)")
        } footer: {
          Text("They open it in Create Brush and watch it paint itself in front of them, stroke by stroke, with your message. \(message.count)/\(SketchLetter.maxMessageLength)")
        }
        if let error { Text(verbatim: error).foregroundStyle(.red).font(.footnote) }
        Section {
          if let made {
            ShareLink(item: LetterFile(url: made), preview: SharePreview(Text(verbatim: name))) {
              Label("Send…", systemImage: "paperplane").frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
          } else {
            Button {
              Task { await makeLetter() }
            } label: {
              Label(working ? "Preparing…" : "Make letter", systemImage: "envelope").frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .disabled(working)
          }
        }
      }
      .navigationTitle("Send as letter")
      .toolbar {
        ToolbarItem(placement: .cancellationAction) { Button("Done") { dismiss() } }
      }
    }
    .frame(minWidth: 520, minHeight: 460)
    // Changing the text after the file was made makes a new one.
    .onChange(of: message) { _, _ in made = nil }
    .onChange(of: from) { _, _ in made = nil }
  }

  private func makeLetter() async {
    working = true
    defer { working = false }
    error = nil
    do {
      made = try await model.letters.makeLetter(from: source, name: name,
                                                letter: SketchLetter(from: from, message: message), credit: credit)
    } catch {
      self.error = error.localizedDescription
    }
  }
}

// MARK: - Receive

struct LetterCard: View {
  @Environment(AppModel.self) private var model
  let letters: LetterCenter

  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      HStack(spacing: 10) {
        Image(systemName: "envelope.open").font(.title2).accessibilityHidden(true)
        VStack(alignment: .leading, spacing: 2) {
          if let from = letters.received?.letter.from {
            Text("A letter from \(from)").font(.headline)
          } else {
            Text("A letter for you").font(.headline)
          }
          if let name = letters.received?.name { Text(verbatim: name).font(.caption).foregroundStyle(.secondary) }
        }
        Spacer()
        Button { letters.dismiss() } label: { Image(systemName: "xmark") }
          .buttonBorderShape(.circle)
          .accessibilityLabel("Close")
      }
      if let text = letters.received?.letter.message, !text.isEmpty {
        Text(verbatim: text).font(.title3).fixedSize(horizontal: false, vertical: true)
      }
      if let message = letters.message { Text(verbatim: message).font(.footnote).foregroundStyle(.secondary) }
      HStack(spacing: 10) {
        Button { Task { await letters.replay(model: model) } } label: { Label("Replay", systemImage: "arrow.counterclockwise") }
          .disabled(letters.received == nil || letters.isReplaying || model.spaceState != .open)
        Button { Task { await letters.keep(model: model) } } label: {
          Label(letters.received?.kept == nil ? "Keep" : "Kept", systemImage: letters.received?.kept == nil ? "tray.and.arrow.down" : "checkmark")
        }
        .buttonStyle(.borderedProminent)
        .disabled(letters.received == nil || letters.received?.kept != nil)
      }
    }
    .padding(22)
    .frame(width: 440)
    .glassBackgroundEffect()
  }
}

extension View {
  /// Receives letters for the app: opens the painting space when one arrives and shows its card above the window.
  func letterHost(_ model: AppModel) -> some View {
    modifier(LetterHost(model: model))
  }
}

private struct LetterHost: ViewModifier {
  let model: AppModel
  @Environment(\.openImmersiveSpace) private var openImmersiveSpace

  func body(content: Content) -> some View {
    let letters = model.letters
    content
      .ornament(visibility: letters.showsCard ? .visible : .hidden, attachmentAnchor: .scene(.top), contentAlignment: .bottom) {
        LetterCard(letters: letters).environment(model)
      }
      .onChange(of: letters.wantsSpace) { _, wants in
        if wants { Task { await openSpace() } }
      }
      .onChange(of: model.spaceState) { _, state in
        if state == .open { letters.spaceOpened(model: model) }
      }
  }

  /// The same steps as the Studio's Enter (StudioView.toggleSpace).
  private func openSpace() async {
    guard model.spaceState == .closed else {
      if model.spaceState == .open { model.letters.spaceOpened(model: model) }
      return
    }
    model.spaceState = .inTransition
    model.sessionPanel = nil
    model.immersionStyle = model.immersion.style
    model.applyPaintSettings()
    switch await openImmersiveSpace(id: AppModel.immersiveSpaceID) {
    case .opened:
      if model.spaceState == .inTransition {
        try? await Task.sleep(for: .seconds(2))
        if model.spaceState == .inTransition { model.spaceState = .open }
      }
    default:
      model.spaceState = .closed
      model.letters.wantsSpace = false
    }
  }
}
