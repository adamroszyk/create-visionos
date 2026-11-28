// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// The room features on the app model's side (docs/room-and-sharing-plan.md, workstream A): Surface paint, room
// occlusion and Pin to room. The state lives in `RoomModel` (and `surfacePaint` on the model, pushed to the render
// thread with the other paint choices).

import Foundation

extension AppModel {
  /// Surface (feature 3) on or off: strokes started near a real surface are drawn onto it.
  func setSurfacePaint(_ on: Bool) {
    guard on != surfacePaint else { return }
    surfacePaint = on
    applyPaintSettings()
  }

  /// Connects the room model to the session. Call once from `init`, after the other `wire...` calls (it chains
  /// `onSpaceStateChange`).
  func wireRoom() {
    let previous = session.onSpaceStateChange
    session.onSpaceStateChange = { [weak self] state in
      previous?(state)
      guard let self else { return }
      switch state {
      case .open: self.room.spaceOpened()
      case .closed: self.room.spaceClosed()
      case .inTransition: break
      }
    }
    // Recenter (palette, Environments "Place in front of me") moves the painting: it is no longer where it was pinned.
    session.onRecenter = { [weak self] in self?.room.unpin() }
  }
}
