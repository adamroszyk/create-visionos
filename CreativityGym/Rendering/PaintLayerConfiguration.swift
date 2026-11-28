// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// CompositorLayer configuration (renderer-spec 4.1). The same configuration serves all three
// immersion styles, so switching styles never needs a new layer.

import CompositorServices
import Foundation
import PlumeRender
import SwiftUI

private let log = PlumeLogger("layer")

enum RenderDefaults {
  /// UserDefaults key for the Studio "Foveated rendering" toggle (also settable with the launch
  /// argument `-PlumeFoveation NO`). Off is the safe fallback if the rate-map path misbehaves.
  static let foveationKey = "PlumeFoveation"
  /// Launch argument `-PlumeFullDepth NO` turns off the full-immersion depth fill (additive strokes
  /// and the backdrop get a depth the compositor accepts), to compare on the headset.
  static let fullDepthKey = "PlumeFullDepth"
}

struct PaintLayerConfiguration: CompositorLayerConfiguration {
  func makeConfiguration(capabilities: LayerRenderer.Capabilities,
                         configuration: inout LayerRenderer.Configuration) {
    let wantsFoveation = UserDefaults.standard.object(forKey: RenderDefaults.foveationKey) as? Bool ?? true
    let foveation = capabilities.supportsFoveation && wantsFoveation
    configuration.isFoveationEnabled = foveation

    let options: LayerRenderer.Capabilities.SupportedLayoutsOptions = foveation ? [.foveationEnabled] : []
    let layouts = capabilities.supportedLayouts(options: options)
    configuration.layout = layouts.contains(.layered) ? .layered : .dedicated

    let layout = String(describing: configuration.layout)
    let color = configuration.colorFormat.rawValue
    let depth = configuration.depthFormat.rawValue
    let supports = capabilities.supportsFoveation
    log.info("layer config: layout=\(layout) foveation=\(foveation) supportsFoveation=\(supports) color=\(color) depth=\(depth)")
  }
}
