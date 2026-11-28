// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// CompositorServices host (renderer-spec 4.2): the per-frame state machine, drawables, device
// pose at presentation time and per-view projections. API usage follows Xcode 27's
// "Compositor Services" template (queryNextFrame / queryDrawables / startSubmission).

#if os(visionOS)
import ARKit
import CompositorServices
import Foundation
import Metal
import PlumeInput
import simd

private let log = PlumeLogger("compositor")

extension LayerRenderer.Clock.Instant {
  fileprivate var plumeTimeInterval: TimeInterval {
    let components = LayerRenderer.Clock.Instant.epoch.duration(to: self).components
    let nanoseconds = TimeInterval(components.attoseconds / 1_000_000_000)
    return TimeInterval(components.seconds) + (nanoseconds / TimeInterval(NSEC_PER_SEC))
  }
}

public final class CompositorViewProvider: ViewProvider, @unchecked Sendable {
  let layerRenderer: LayerRenderer
  /// Shared with the stroke controller (hands) and owned by the app's render session.
  public let tracking: ARKitTracking

  public init(layerRenderer: LayerRenderer, tracking: ARKitTracking) {
    self.layerRenderer = layerRenderer
    self.tracking = tracking
    tracking.start()
    let c = layerRenderer.configuration
    log.info("provider init: layout=\(String(describing: c.layout)) color=\(c.colorFormat.rawValue) depth=\(c.depthFormat.rawValue) foveation=\(c.isFoveationEnabled) views=\(layerRenderer.properties.viewCount)")
  }

  public var state: ProviderState {
    switch layerRenderer.state {
    case .paused: return .paused
    case .running: return .running
    case .invalidated: return .invalidated
    @unknown default: return .invalidated
    }
  }

  public func waitUntilRunning() { layerRenderer.waitUntilRunning() }

  public func nextFrame() -> ProvidedFrame? {
    guard let frame = layerRenderer.queryNextFrame() else { return nil }
    return CompositorFrame(frame: frame, provider: self)
  }

  func makeTarget(_ drawable: LayerRenderer.Drawable) -> RenderTarget {
    let time = drawable.frameTiming.presentationTime.plumeTimeInterval
    let anchor = tracking.deviceAnchor(at: time)
    drawable.deviceAnchor = anchor
    let originFromDevice = anchor?.originFromAnchorTransform
    let device = originFromDevice ?? matrix_identity_float4x4

    var views: [RenderView] = []
    for i in 0 ..< drawable.views.count {
      let v = drawable.views[i]
      views.append(RenderView(viewFromWorld: (device * v.transform).inverse,
                              projection: drawable.computeProjection(viewIndex: i),
                              viewport: v.textureMap.viewport))
    }
    let layout: ViewLayout = layerRenderer.configuration.layout == .layered ? .layered : .dedicated
    let target = RenderTarget(layout: layout,
                              colorTextures: drawable.colorTextures,
                              depthTextures: drawable.depthTextures,
                              rateMaps: drawable.rasterizationRateMaps,
                              views: views,
                              originFromDevice: originFromDevice,
                              presentationTime: time,
                              encodePresent: { cb in drawable.encodePresent(commandBuffer: cb) })
    target.floorY = tracking.floorHeight
    target.supportSurfaces = tracking.supportSurfaces
    target.roomMeshes = tracking.room.roomMeshes
    return target
  }
}

private final class CompositorFrame: ProvidedFrame {
  let frame: LayerRenderer.Frame
  unowned let provider: CompositorViewProvider
  private var submissionStarted = false
  private var timing: LayerRenderer.Frame.Timing?

  var trackableAnchorTime: TimeInterval { timing?.trackableAnchorTime.plumeTimeInterval ?? 0 }

  init(frame: LayerRenderer.Frame, provider: CompositorViewProvider) {
    self.frame = frame
    self.provider = provider
  }

  func beginUpdate() { frame.startUpdate() }
  func endUpdate() { frame.endUpdate() }

  func waitUntilOptimalInput() {
    timing = frame.predictTiming()
    guard let timing else { return }
    LayerRenderer.Clock().wait(until: timing.optimalInputTime)
  }

  func beginSubmission() -> [RenderTarget] {
    let drawables = frame.queryDrawables()
    guard !drawables.isEmpty else { return [] }
    frame.startSubmission()
    submissionStarted = true
    return drawables.map { provider.makeTarget($0) }
  }

  func endSubmission() {
    if submissionStarted { frame.endSubmission() }
  }
}
#endif
