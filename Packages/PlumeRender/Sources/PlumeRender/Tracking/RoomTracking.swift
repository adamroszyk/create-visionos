// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// The room around the user, from ARKit (features 1, 2 and 3 of docs/room-and-sharing-plan.md):
// - Scene reconstruction: each `MeshAnchor`'s positions and triangles are copied out of ARKit's Metal buffers into a
//   Sendable `RoomMesh` (world transform kept apart), for occlusion (RoomOcclusionPass) and for painting onto surfaces.
// - Walls: vertical plane anchors as `RoomSurface`s (floors and tables come from ARKitTracking's horizontal planes).
// - World anchors: add and remove `WorldAnchor`s and follow their tracking state, for Pin to room.
// Everything needs the world-sensing permission and runs on the headset only (the simulator has no scene
// reconstruction). ARKitTracking owns the session and feeds this object.
// APIs checked against the visionOS 26 SDK's ARKit.swiftinterface (Xcode 27): SceneReconstructionProvider(modes:),
// MeshAnchor.Geometry.vertices/faces (GeometrySource/GeometryElement), WorldTrackingProvider.addAnchor/removeAnchor/
// anchorUpdates, WorldAnchor(originFromAnchorTransform:), PlaneDetectionProvider(alignments:) with `.vertical`.

#if os(visionOS)
import ARKit
import Foundation
import Metal
import PlumeInput
import simd

private let log = PlumeLogger("room")

public final class RoomTracking: @unchecked Sendable {
  /// A world anchor as last reported.
  public struct AnchorState: Sendable, Equatable {
    public var worldFromAnchor: simd_float4x4
    public var isTracked: Bool
  }

  let sceneReconstruction = SceneReconstructionProvider()
  private let worldTracking: WorldTrackingProvider
  private let lock = NSLock()
  private var meshes: [UUID: RoomMesh] = [:]
  private var walls: [UUID: RoomSurface] = [:]
  private var anchors: [UUID: AnchorState] = [:]
  private var version = 0
  private var _meshSnapshot: [RoomMesh] = []
  private var meshesDirty = false

  init(worldTracking: WorldTrackingProvider) {
    self.worldTracking = worldTracking
  }

  public static var meshSupported: Bool { SceneReconstructionProvider.isSupported }

  /// The room mesh (empty without scene reconstruction).
  public var roomMeshes: [RoomMesh] {
    lock.lock(); defer { lock.unlock() }
    if meshesDirty {
      _meshSnapshot = Array(meshes.values)
      meshesDirty = false
    }
    return _meshSnapshot
  }

  /// Walls found so far.
  public var wallSurfaces: [RoomSurface] { lock.lock(); defer { lock.unlock() }; return Array(walls.values) }

  /// Every world anchor ARKit has reported in this session (persisted ones arrive by themselves after launch).
  public var worldAnchors: [UUID: AnchorState] { lock.lock(); defer { lock.unlock() }; return anchors }

  public func anchor(_ id: UUID) -> AnchorState? { lock.lock(); defer { lock.unlock() }; return anchors[id] }

  // MARK: Feeding (ARKitTracking's tasks)

  func followMeshes() async {
    for await update in sceneReconstruction.anchorUpdates {
      let anchor = update.anchor
      if update.event == .removed {
        setMesh(nil, for: anchor.id)
        continue
      }
      guard let mesh = Self.copy(anchor, version: nextVersion()) else { continue }
      setMesh(mesh, for: anchor.id)
    }
  }

  func followWorldAnchors() async {
    for await update in worldTracking.anchorUpdates {
      let a = update.anchor
      setAnchor(update.event == .removed ? nil
                : AnchorState(worldFromAnchor: a.originFromAnchorTransform, isTracked: a.isTracked), for: a.id)
    }
  }

  /// A plane update from ARKitTracking's plane task: walls are kept.
  func notePlane(_ update: AnchorUpdate<PlaneAnchor>) {
    let anchor = update.anchor
    let wall: RoomSurface?
    if update.event == .removed || anchor.alignment != .vertical {
      wall = nil
    } else {
      let extent = anchor.geometry.extent
      wall = RoomSurface(id: anchor.id,
                         worldFromExtent: anchor.originFromAnchorTransform * extent.anchorFromExtentTransform,
                         width: extent.width, height: extent.height, vertical: true)
    }
    lock.lock(); walls[anchor.id] = wall; lock.unlock()
  }

  private func setMesh(_ mesh: RoomMesh?, for id: UUID) {
    lock.lock(); defer { lock.unlock() }
    meshes[id] = mesh
    meshesDirty = true
  }

  private func setAnchor(_ state: AnchorState?, for id: UUID) {
    lock.lock(); defer { lock.unlock() }
    anchors[id] = state
  }

  private func nextVersion() -> Int { lock.lock(); defer { lock.unlock() }; version += 1; return version }

  /// Copies an anchor's triangles out of ARKit's shared Metal buffers.
  static func copy(_ anchor: MeshAnchor, version: Int) -> RoomMesh? {
    let g = anchor.geometry
    let v = g.vertices, f = g.faces
    guard v.format == .float3, f.primitive == .triangle, v.count > 0, f.count > 0 else { return nil }
    let vbase = v.buffer.contents().advanced(by: v.offset)
    var positions = [SIMD3<Float>]()
    positions.reserveCapacity(v.count)
    for i in 0 ..< v.count {
      let p = vbase.advanced(by: i * v.stride).assumingMemoryBound(to: Float.self)
      positions.append(SIMD3(p[0], p[1], p[2]))
    }
    let n = f.count * f.primitive.indexCount
    var indices = [UInt32]()
    indices.reserveCapacity(n)
    let ibase = f.buffer.contents()
    switch f.bytesPerIndex {
    case 4:
      let p = ibase.assumingMemoryBound(to: UInt32.self)
      for i in 0 ..< n { indices.append(p[i]) }
    case 2:
      let p = ibase.assumingMemoryBound(to: UInt16.self)
      for i in 0 ..< n { indices.append(UInt32(p[i])) }
    default:
      return nil
    }
    return RoomMesh(id: anchor.id, version: version, worldFromMesh: anchor.originFromAnchorTransform,
                    positions: positions, indices: indices)
  }

  // MARK: World anchors (Pin to room)

  /// Creates a world anchor at `worldFromAnchor` (rigid). Returns its id once ARKit accepted it.
  public func addAnchor(worldFromAnchor: simd_float4x4) async throws -> UUID {
    let anchor = WorldAnchor(originFromAnchorTransform: worldFromAnchor)
    try await worldTracking.addAnchor(anchor)
    setAnchor(AnchorState(worldFromAnchor: worldFromAnchor, isTracked: true), for: anchor.id)
    log.info("world anchor added \(anchor.id)")
    return anchor.id
  }

  public func removeAnchor(_ id: UUID) async {
    do {
      try await worldTracking.removeAnchor(forID: id)
    } catch {
      log.error("could not remove world anchor \(id): \(String(describing: error))")
    }
    setAnchor(nil, for: id)
  }
}
#endif
