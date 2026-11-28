// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.

import CompositorServices
import GameController
import SwiftUI

@main
struct PlumeApp: App {
  @State private var model = AppModel()
  @Environment(\.scenePhase) private var scenePhase

  var body: some Scene {
    WindowGroup {
      StudioView()
        .environment(model)
        // A .tilt from Files, Share or "Open in": copied into the app's sketches and opened. A Painting widget's
        // plume://open link opens the sketch it shows (Widget/AppModel+Widget.swift).
        .onOpenURL { url in model.handleOpenURL(url) }
        // Leaving the app writes the sketch now instead of waiting for the idle timer.
        .onChange(of: scenePhase) { _, phase in
          if phase != .active { model.autosave?.flush() }
        }
        .stylusInputForPainting()
        .paintTogetherHost(model)
        .letterHost(model)
    }
    // The window takes its content's size: the Home / Sketchbook / Settings tabs before painting, the slim session
    // bar while painting (StudioView).
    .windowResizability(.contentSize)

    ImmersiveSpace(id: AppModel.immersiveSpaceID) {
      CompositorLayer(configuration: PaintLayerConfiguration()) { @MainActor layerRenderer in
        model.session.startRendering(layerRenderer)
      }
    }
    .immersionStyle(
      selection: Binding(get: { model.immersionStyle }, set: { model.immersionStyle = $0 }),
      in: MixedImmersionStyle.mixed, FullImmersionStyle.full)
    // Progressive ("Portal") needs the drawable render-context / stencil mask path (renderer-spec
    // 4.7 and 5.5, task RND-25/26). CompositorServices aborts if a space declares progressive
    // support but frames are presented without it, so it is left out until that lands.
  }
}

extension View {
  /// Since visionOS 26.2 a Logitech Muse reaches the app as SwiftUI events unless it asks for Game Controller input;
  /// painting reads the stylus through Game Controller (MuseStylus). VERIFY(device): that the opt-in on the window also
  /// covers the immersive space, where the painting happens.
  @ViewBuilder func stylusInputForPainting() -> some View {
    if #available(visionOS 26.2, *) {
      handlesGameControllerEvents(matching: .stylus)
    } else {
      self
    }
  }
}
