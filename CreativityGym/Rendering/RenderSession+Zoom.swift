// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// Zoom and nesting from the app's side (the maths and the drawing are in PlumeMath and PlumeRender/Core/ZoomRuntime).

import PlumeMath
import PlumeRender

extension RenderSession {
  /// What the Studio window shows. The defaults (no zoom, no nest) while the space is closed.
  var zoomStatus: ZoomStatus { engine?.zoom.status ?? ZoomStatus() }

  /// Zoom, nest or auto zoom. Takes effect while the space is open; the nest itself is kept in `zoomNest`.
  func zoom(_ command: ZoomCommand) { engine?.inbox.post(.zoom(command)) }

  /// Tells the app when the user makes, replaces or removes the nest in the space (render thread -> main actor).
  func installZoomCallbacks(on engine: RenderEngine) {
    engine.zoom.onNestChanged = { [weak self] nest in
      Task { @MainActor in
        guard let self else { return }
        self.zoomNest = nest
        self.onNestChange?(nest)
      }
    }
  }
}
