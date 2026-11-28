// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// Paint Together in the interface: the button on Home and in the session bar, and the window-level host that receives
// sessions and opens the painting space when one starts (one line each in PlumeApp, HomeView and SessionBar).

@preconcurrency import GroupActivities
import SwiftUI

extension View {
  /// Receives Paint Together sessions for the app and opens the shared painting space when one starts. Put it on the
  /// main window's content once.
  func paintTogetherHost(_ model: AppModel) -> some View {
    modifier(PaintTogetherHost(model: model))
  }
}

private struct PaintTogetherHost: ViewModifier {
  let model: AppModel
  @Environment(\.openImmersiveSpace) private var openImmersiveSpace

  func body(content: Content) -> some View {
    content
      // This window is the one SharePlay shares (the spatial Personas gather around the app here).
      .groupActivityAssociation(.primary("studio"))
      .task { await model.paintTogether.observeSessions() }
      .onChange(of: model.paintTogether.wantsSpace) { _, wants in
        if wants { Task { await openSpace() } }
      }
      .onChange(of: model.spaceState) { _, state in
        if state == .open { model.paintTogether.spaceOpened() }
      }
  }

  /// The same steps as the Studio's Enter (StudioView.toggleSpace).
  private func openSpace() async {
    guard model.spaceState == .closed else { return }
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
    }
  }
}

/// Starts Paint Together on a FaceTime call (or offers SharePlay through the share sheet when there is no call), and
/// shows who is painting once it runs.
struct PaintTogetherButton: View {
  @Environment(AppModel.self) private var model
  @StateObject private var groupState = GroupStateObserver()
  /// Icon only (the session bar).
  var compact = false

  var body: some View {
    let together = model.paintTogether
    Group {
      if together.isActive {
        Menu {
          Text(verbatim: statusText(together))
          if let notice = together.notice { Text(verbatim: notice) }
          Button(role: .destructive) { together.leave() } label: {
            Label("Leave Paint Together", systemImage: "rectangle.portrait.and.arrow.right")
          }
        } label: {
          label(compact ? String(localized: "Painting together") : statusText(together))
        }
        .tint(.green)
      } else if groupState.isEligibleForGroupSession {
        Button { Task { await together.start() } } label: { label(String(localized: "Paint Together")) }
          .accessibilityHint("Shares this painting with the people on your FaceTime call.")
      } else {
        ShareLink(item: PaintTogetherActivity(), preview: SharePreview("Paint Together")) {
          label(String(localized: "Paint Together"))
        }
        .accessibilityHint("Starts SharePlay so others can paint with you.")
      }
    }
    .controlSize(compact ? .regular : .large)
    .modifier(CompactShape(compact: compact))
    .help(together.notice ?? String(localized: "Paint Together"))
  }

  @ViewBuilder private func label(_ title: String) -> some View {
    if compact {
      Label(title, systemImage: "shareplay").labelStyle(.iconOnly)
    } else {
      Label(title, systemImage: "shareplay")
    }
  }

  private func statusText(_ together: PaintTogether) -> String {
    switch together.status {
    case .off: String(localized: "Paint Together")
    case .syncing: String(localized: "Joining the painting…")
    case .live: together.participantCount > 1 ? String(localized: "\(together.participantCount) painting together")
                                              : String(localized: "Waiting for others")
    }
  }
}

private struct CompactShape: ViewModifier {
  let compact: Bool
  func body(content: Content) -> some View {
    if compact { content.buttonBorderShape(.circle) } else { content }
  }
}
