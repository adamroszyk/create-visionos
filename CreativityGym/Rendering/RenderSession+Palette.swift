// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// The hand palette and pinch arbitration, session side (ADR 0012). Each time the space opens the stroke controller
// gets a `HandPalette` and a window onto the pinches the system reports: the CompositorLayer's spatial events (a pinch
// the system did NOT send to a window or to system UI) and, from the Studio window, the pinches that landed there.
// The controller's arbiter turns them into "this pinch paints" or "this pinch is UI".

import CompositorServices
import Foundation
import PlumeInput
import PlumeMath
import PlumeRender
import PlumeUI
import Spatial
import SwiftUI

private let log = PlumeLogger("pinch")

/// Turns SwiftUI spatial events into pinch signals: the first sighting of an event id is the pinch beginning.
/// Used on the main actor only; the lock just keeps it trivially safe to share.
nonisolated final class PinchSignalTracker: @unchecked Sendable {
  private let lock = NSLock()
  private var seen = Set<SpatialEventCollection.Event.ID>()
  /// Pinches seen so far (diagnostics).
  private(set) var count = 0

  func signals(from events: SpatialEventCollection, source: UISignal.Source) -> [UISignal] {
    lock.lock(); defer { lock.unlock() }
    if seen.count > 64 { seen.removeAll() }   // an `ended` that never came must not grow this forever
    var out: [UISignal] = []
    for event in events {
      switch event.kind {
      case .indirectPinch, .directPinch: break
      default: continue
      }
      let first = seen.insert(event.id).inserted
      func make(_ phase: UISignal.Phase) -> UISignal {
        var s = UISignal(source: source, phase: phase, chirality: Self.chirality(event.chirality),
                         trackingAreaID: source == .layer ? event.trackingAreaIdentifier.rawValue : 0)
        if source == .layer {
          if let ray = event.selectionRay {
            s.ray = UIRay(origin: Vec3(Float(ray.origin.x), Float(ray.origin.y), Float(ray.origin.z)),
                          direction: Vec3(Float(ray.direction.vector.x), Float(ray.direction.vector.y), Float(ray.direction.vector.z)))
          }
          if let p = event.inputDevicePose?.pose3D.position {
            s.devicePosition = Vec3(Float(p.x), Float(p.y), Float(p.z))
          }
        }
        return s
      }
      switch event.phase {
      case .active:
        if first { count += 1; out.append(make(.began)) } else if source == .layer { out.append(make(.active)) }
      case .ended, .cancelled:
        if first { count += 1; out.append(make(.began)) }
        seen.remove(event.id)
        out.append(make(event.phase == .ended ? .ended : .cancelled))
      @unknown default:
        break
      }
    }
    return out
  }

  private static func chirality(_ c: SwiftUI.Chirality?) -> PlumeInput.Chirality? {
    switch c {
    case .left: return .left
    case .right: return .right
    default: return nil
    }
  }
}

extension RenderSession {
  /// A palette for this space's controller. The render thread owns it; the app hears about it through `paletteHost`.
  func attachPalette(to controller: StrokeController) {
    guard let host = paletteHost else { return }
    let palette = HandPalette(model: host.model, surface: host.surface)
    palette.onActions = { [weak host] batch in host?.send(batch) }
    palette.onSurfaceNeeded = { [weak host] spec in host?.surfaceNeeded(spec) }
    palette.labels = host.labels
    palette.onLabelNeeded = { [weak host] text in host?.labelNeeded(text) }
    palette.sound = soundEngine
    controller.handUI = palette
    handPalette = palette
  }

  /// Gives the engine the palette to draw and subscribes to the layer's pinch events.
  @MainActor
  func attachPaletteInput(to layerRenderer: LayerRenderer, controller: StrokeController, engine: RenderEngine) {
    engine.inbox.post(.setPaletteSource(handPalette))
    let inbox = controller.uiSignals
    let tracker = PinchSignalTracker()
    var logged = 0
    layerRenderer.onSpatialEvent = { events in
      for signal in tracker.signals(from: events, source: .layer) {
        inbox.post(signal)
        if signal.phase == .began, logged < 12 {
          logged += 1
          let ray = signal.ray.map { "ray from (\(String(format: "%.2f %.2f %.2f", $0.origin.x, $0.origin.y, $0.origin.z)))" } ?? "no ray"
          log.info("layer pinch \(logged): \(signal.chirality.map { "\($0)" } ?? "?") hand, tracking area \(signal.trackingAreaID), \(ray)")
        }
      }
    }
  }

  /// A pinch event from the Studio window. The system sent it there, not to the canvas.
  @MainActor
  func noteWindowPinches(_ events: SpatialEventCollection, tracker: PinchSignalTracker) {
    guard let inbox = controller?.uiSignals else { return }
    for signal in tracker.signals(from: events, source: .window) { inbox.post(signal) }
  }

  var paletteStatus: PaletteStatus { handPalette?.status ?? PaletteStatus() }
}
