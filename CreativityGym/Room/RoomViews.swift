// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// The room controls in the windows (ADR 0008: every palette action has a window twin):
// - the session bar's Pin to room button,
// - the Surface toggle (session bar and the Tools panel's Paint card),
// - Settings > Room: "Hide paint behind real objects",
// - the Sketchbook card's "Pinned in this room" badge.

import SwiftUI

/// Session bar: pin the painting to the room, and paint onto real surfaces.
struct RoomBarButtons: View {
  @Environment(AppModel.self) private var model

  var body: some View {
    let room = model.room
    let pinned = room.isCurrentPinned
    HStack(spacing: 6) {
      Button {
        Task { await room.toggle() }
      } label: {
        Label(pinned ? "Unpin from room" : "Pin to room", systemImage: pinned ? "pin.fill" : "pin")
      }
      .labelStyle(.iconOnly)
      .buttonBorderShape(.circle)
      .tint(pinned ? Color.accentColor : nil)
      .disabled(!pinned && !room.canPin || room.status == .pinning)
      .help(pinned ? "Unpin from room" : "Pin to room")
      .accessibilityLabel(pinned ? Text("Unpin from room") : Text("Pin to room"))
      .accessibilityValue(Text(verbatim: RoomStatusText.pin(room, currentKey: room.currentKey)))
      .accessibilityHint("A pinned sketch opens where you left it, in this room.")

      Button {
        model.setSurfacePaint(!model.surfacePaint)
      } label: {
        Label("Surface", systemImage: "square.3.layers.3d.down.right")
      }
      .labelStyle(.iconOnly)
      .buttonBorderShape(.circle)
      .tint(model.surfacePaint ? Color.accentColor : nil)
      .background(Circle().fill(model.surfacePaint ? Color.white.opacity(0.22) : Color.clear))
      .help("Paint onto real surfaces")
      .accessibilityLabel("Surface")
      .accessibilityHint("Strokes started near a table, floor or wall are drawn onto it.")
      .accessibilityAddTraits(model.surfacePaint ? .isSelected : [])
    }
  }
}

/// The Tools panel's toggle (next to Straight edge and Mirror).
struct SurfacePaintToggle: View {
  @Environment(AppModel.self) private var model

  var body: some View {
    Toggle("Surface", isOn: Binding(get: { model.surfacePaint }, set: { model.setSurfacePaint($0) }))
  }
}

/// Settings > Room.
struct RoomSettingsSection: View {
  @Environment(AppModel.self) private var model

  var body: some View {
    @Bindable var room = model.room
    Section {
      Toggle("Hide paint behind real objects", isOn: $room.occlusion)
      Toggle("Paint onto real surfaces", isOn: Binding(get: { model.surfacePaint }, set: { model.setSurfacePaint($0) }))
      if model.spaceState == .open {
        Button {
          Task { await room.toggle() }
        } label: {
          Label(room.isCurrentPinned ? "Unpin from room" : "Pin to room", systemImage: room.isCurrentPinned ? "pin.slash" : "pin")
        }
        .disabled(!room.isCurrentPinned && !room.canPin)
      }
    } header: {
      Text("Room")
    } footer: {
      Text(verbatim: RoomStatusText.footer(room))
    }
  }
}

/// "Pinned in this room" on a Sketchbook card, for a saved sketch whose anchor is tracked here right now.
struct PinnedBadge: View {
  @Environment(AppModel.self) private var model
  let fileName: String

  var body: some View {
    if model.room.isPinnedHere(fileName) {
      Label("Pinned in this room", systemImage: "pin.fill")
        .labelStyle(.iconOnly)
        .font(.caption2)
        .foregroundStyle(Color.accentColor)
        .help("Pinned in this room")
        .accessibilityLabel("Pinned in this room")
    }
  }
}

enum RoomStatusText {
  static func pin(_ room: RoomModel, currentKey: String?) -> String {
    switch room.status {
    case .unpinned:
      return currentKey == nil ? String(localized: "Paint a stroke first: a sketch is pinned once it is saved")
                               : String(localized: "Not pinned")
    case .pinning: return String(localized: "Pinning…")
    case .pinned: return String(localized: "Pinned in this room")
    case .looking: return String(localized: "Looking for where it was pinned…")
    case .notHere: return String(localized: "Pinned somewhere else: shown in front of you")
    case .failed(let message): return String(localized: "Could not pin: \(message)")
    }
  }

  static func footer(_ room: RoomModel) -> String {
    let base = String(localized: "Real objects hide paint behind them while you see your room. A pinned sketch opens where you left it; Recenter unpins it.")
    guard room.isCurrentPinned || room.status != .unpinned else { return base }
    return base + " " + pin(room, currentKey: room.currentKey)
  }
}
