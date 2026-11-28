// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// View abstraction (renderer-spec 2.4): the engine renders into a RenderTarget handed out by a
// ViewProvider (CompositorServices on visionOS, offscreen textures on macOS).

import Foundation
import Metal
import PlumeInput
import simd

public enum ViewLayout: Sendable, Equatable {
  /// One array texture, one slice per view; rendered in a single amplified pass (device default).
  case layered
  /// One texture per view; one pass per view (simulator, device fallback).
  case dedicated
}

/// One eye (or one offscreen camera). All matrices are visionOS world space, right-handed, metres.
public struct RenderView {
  public var viewFromWorld: simd_float4x4
  /// Reverse-Z projection as delivered by CompositorServices (`computeProjection`).
  public var projection: simd_float4x4
  public var viewport: MTLViewport

  public init(viewFromWorld: simd_float4x4, projection: simd_float4x4, viewport: MTLViewport) {
    self.viewFromWorld = viewFromWorld
    self.projection = projection
    self.viewport = viewport
  }

  /// World-space eye position.
  public var eyeWorld: SIMD3<Float> {
    let m = viewFromWorld.inverse
    return SIMD3(m.columns.3.x, m.columns.3.y, m.columns.3.z)
  }
}

/// One drawable (or offscreen frame) to render into.
public final class RenderTarget {
  public let layout: ViewLayout
  /// layered: one array texture; dedicated: one texture per view.
  public let colorTextures: [MTLTexture]
  public let depthTextures: [MTLTexture]
  public let rateMaps: [MTLRasterizationRateMap]
  public var views: [RenderView]
  /// Head pose in world space at presentation time (nil before tracking starts).
  public var originFromDevice: simd_float4x4?
  /// World y of the real floor when ARKit has measured it (plane detection), else nil.
  public var floorY: Float?
  /// Real horizontal surfaces (floor, tables) the strokes cast shadows on (plane detection; empty without it).
  public var supportSurfaces: [SupportSurface] = []
  /// The real room's scene-reconstruction meshes (world space), for occlusion in mixed immersion (RoomOcclusionPass).
  public var roomMeshes: [RoomMesh] = []
  public let presentationTime: TimeInterval
  /// Presents the drawable on the command buffer (no-op offscreen).
  public let encodePresent: (MTLCommandBuffer) -> Void

  public init(layout: ViewLayout, colorTextures: [MTLTexture], depthTextures: [MTLTexture],
              rateMaps: [MTLRasterizationRateMap], views: [RenderView],
              originFromDevice: simd_float4x4?, presentationTime: TimeInterval,
              encodePresent: @escaping (MTLCommandBuffer) -> Void) {
    self.layout = layout
    self.colorTextures = colorTextures
    self.depthTextures = depthTextures
    self.rateMaps = rateMaps
    self.views = views
    self.originFromDevice = originFromDevice
    self.presentationTime = presentationTime
    self.encodePresent = encodePresent
  }

  public var colorFormat: MTLPixelFormat { colorTextures[0].pixelFormat }
  public var depthFormat: MTLPixelFormat { depthTextures[0].pixelFormat }
  public var width: Int { colorTextures[0].width }
  public var height: Int { colorTextures[0].height }
}

public enum ProviderState: Sendable { case running, paused, invalidated }

/// A frame in flight: update phase, then submission phase (renderer-spec 4.2).
public protocol ProvidedFrame: AnyObject {
  func beginUpdate()
  func endUpdate()
  /// Blocks until the optimal input time for this frame (no-op offscreen).
  func waitUntilOptimalInput()
  /// Time at which anchors (hands, accessories) should be queried for this frame. Valid after
  /// `waitUntilOptimalInput()`.
  var trackableAnchorTime: TimeInterval { get }
  /// Starts submission and returns the drawables to render (may be empty).
  func beginSubmission() -> [RenderTarget]
  func endSubmission()
}

public protocol ViewProvider: AnyObject {
  var state: ProviderState { get }
  func waitUntilRunning()
  /// Next frame, or nil when none is available right now.
  func nextFrame() -> ProvidedFrame?
}
