// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// ARKit on the headset: one session running world tracking (head pose) and hand tracking.
// Requests the hand-tracking and world-sensing permissions (the system prompt appears the first
// time, while the immersive space is open), converts hand anchors to world-space `HandPose`s for
// the stroke controller, and reports a status string the Studio window shows.

#if os(visionOS)
import ARKit
import Foundation
import PlumeInput
import PlumeMath
import simd

private let log = PlumeLogger("tracking")

public final class ARKitTracking: HandSource, @unchecked Sendable {
  public struct Status: Sendable, Equatable {
    public var world = "not started"
    public var hands = "not started"
    public var running = false
    public var handsSupported = HandTrackingProvider.isSupported
    public init() {}
    public var summary: String { "head: \(world) · hands: \(hands)" }
  }

  private let session = ARKitSession()
  private let worldTracking: WorldTrackingProvider
  private let handTracking = HandTrackingProvider()
  /// Finds the real floor, so environments can stand on it, and the walls Surface paint lands on (needs the
  /// world-sensing permission).
  private let planeDetection = PlaneDetectionProvider(alignments: [.horizontal, .vertical])
  /// The room mesh, walls and world anchors (RoomTracking.swift): occlusion, Pin to room, Surface paint.
  public let room: RoomTracking
  private var floorPlanes: [UUID: Float] = [:]
  /// Every horizontal plane facing up (floor, tables, seats), for Castle strokes to land on.
  private var supportPlanes: [UUID: SupportSurface] = [:]
  private var _floorHeight: Float?
  private let lock = NSLock()
  private var _status = Status()
  private var started = false

  public init() {
    let world = WorldTrackingProvider()
    worldTracking = world
    room = RoomTracking(worldTracking: world)
  }

  public var status: Status { lock.lock(); defer { lock.unlock() }; return _status }

  /// Real horizontal surfaces found so far (empty in the simulator and before plane detection runs).
  public var supportSurfaces: [SupportSurface] { lock.lock(); defer { lock.unlock() }; return Array(supportPlanes.values) }

  /// Floors, tables and walls as oriented rectangles plus the room mesh, for Surface paint (empty in the simulator).
  public var roomGeometry: RoomGeometry {
    lock.lock()
    var surfaces = supportPlanes.map { RoomSurface($0.value, id: $0.key) }
    lock.unlock()
    surfaces += room.wallSurfaces
    return RoomGeometry(surfaces: surfaces, meshes: room.roomMeshes)
  }

  /// World y of the real floor once plane detection has found one (nil in the simulator and before then).
  public var floorHeight: Float? { lock.lock(); defer { lock.unlock() }; return _floorHeight }

  private func update(_ body: (inout Status) -> Void) {
    lock.lock(); body(&_status); lock.unlock()
  }

  /// Requests permissions, then runs the providers. Safe to call once per space.
  public func start() {
    lock.lock()
    if started { lock.unlock(); return }
    started = true
    lock.unlock()
    let session = session, world = worldTracking, hands = handTracking, planes = planeDetection
    Task.detached { [self] in
      let wanted: [ARKitSession.AuthorizationType] = [.handTracking, .worldSensing]
      log.info("requesting ARKit authorization: hand tracking + world sensing (handTracking supported: \(HandTrackingProvider.isSupported))")
      let results = await session.requestAuthorization(for: wanted)
      let hand = results[.handTracking], worldAuth = results[.worldSensing]
      update {
        $0.hands = hand.map(Self.describe) ?? "unknown"
        $0.world = worldAuth.map(Self.describe) ?? "unknown"
      }
      log.info("authorization: hands=\(hand.map(Self.describe) ?? "?") world=\(worldAuth.map(Self.describe) ?? "?")")

      // Head pose is essential: CompositorServices does not present a drawable that has no device
      // anchor, so without it nothing is shown. Skip a provider only when it is explicitly denied
      // (the simulator reports "not determined" because it cannot prompt, yet still runs them).
      var providers: [any DataProvider] = []
      if worldAuth != .denied { providers.append(world) }
      if hand != .denied, HandTrackingProvider.isSupported { providers.append(hands) }
      let planesRun = worldAuth == .allowed && PlaneDetectionProvider.isSupported
      if planesRun { providers.append(planes) }
      let meshRun = worldAuth == .allowed && RoomTracking.meshSupported
      if meshRun { providers.append(room.sceneReconstruction) }
      guard !providers.isEmpty else {
        log.error("no ARKit provider can run (permissions denied)")
        return
      }
      do {
        try await session.run(providers)
        update {
          $0.running = true
          if worldAuth != .denied { $0.world = "tracking" }
          if hand != .denied, HandTrackingProvider.isSupported { $0.hands = "tracking" }
        }
        log.info("ARKit session running with \(providers.count) provider(s)")
        if planesRun {
          Task.detached { [self] in
            for await update in planes.anchorUpdates {
              noteFloorPlane(update)
              room.notePlane(update)
            }
          }
        }
        if meshRun { Task.detached { [room] in await room.followMeshes() } }
        if worldAuth != .denied { Task.detached { [room] in await room.followWorldAnchors() } }
      } catch {
        update { $0.running = false }
        log.error("ARKit session failed: \(String(describing: error))")
      }
    }
  }

  /// Keeps the heights of the floor-classified planes; the floor is their median.
  private func noteFloorPlane(_ update: AnchorUpdate<PlaneAnchor>) {
    let anchor = update.anchor
    let extent = anchor.geometry.extent
    let surface = update.event == .removed || anchor.classification == .ceiling ? nil
      : SupportSurface(worldFromExtent: anchor.originFromAnchorTransform * extent.anchorFromExtentTransform,
                       width: extent.width, height: extent.height)
    lock.lock(); defer { lock.unlock() }
    supportPlanes[anchor.id] = surface
    if update.event == .removed || anchor.classification != .floor {
      floorPlanes[anchor.id] = nil
    } else {
      floorPlanes[anchor.id] = anchor.originFromAnchorTransform.columns.3.y
    }
    let heights = floorPlanes.values.sorted()
    let height = heights.isEmpty ? nil : heights[heights.count / 2]
    if height != _floorHeight {
      _floorHeight = height
      if let height { log.info("floor found at world y = \(height) m (\(heights.count) plane(s))") }
    }
  }

  private static func describe(_ s: ARKitSession.AuthorizationStatus) -> String {
    switch s {
    case .allowed: return "allowed"
    case .denied: return "DENIED"
    case .notDetermined: return "not asked"
    @unknown default: return "unknown"
    }
  }

  // MARK: Head pose

  public func deviceAnchor(at time: TimeInterval) -> DeviceAnchor? {
    worldTracking.queryDeviceAnchor(atTimestamp: time)
  }

  // MARK: Hands

  public func poses(at time: TimeInterval) -> HandPoses {
    guard handTracking.state == .running else { return HandPoses() }
    let anchors = handTracking.handAnchors(at: time)
    return HandPoses(left: Self.pose(anchors.leftHand, .left), right: Self.pose(anchors.rightHand, .right))
  }

  private static func pose(_ anchor: HandAnchor?, _ chirality: Chirality) -> HandPose? {
    guard let anchor, let skeleton = anchor.handSkeleton else { return nil }
    var joints: [HandJoint: Vec3] = [:]
    var tracked: Set<HandJoint> = []
    for j in HandJoint.allCases {
      let joint = skeleton.joint(j.arkitName)
      guard joint.isTracked else { continue }
      let m = anchor.originFromAnchorTransform * joint.anchorFromJointTransform
      joints[j] = Vec3(m.columns.3.x, m.columns.3.y, m.columns.3.z)
      tracked.insert(j)
    }
    var wrist: Quat?
    let wj = skeleton.joint(.wrist)
    if wj.isTracked {
      let m = anchor.originFromAnchorTransform * wj.anchorFromJointTransform
      let r = simd_float3x3(columns: (simd_normalize(Vec3(m.columns.0.x, m.columns.0.y, m.columns.0.z)),
                                      simd_normalize(Vec3(m.columns.1.x, m.columns.1.y, m.columns.1.z)),
                                      simd_normalize(Vec3(m.columns.2.x, m.columns.2.y, m.columns.2.z))))
      wrist = simd_quatf(r).normalized
    }
    return HandPose(chirality: chirality, isTracked: anchor.isTracked, joints: joints,
                    wristOrientation: wrist, trackedJoints: tracked)
  }
}

extension HandJoint {
  /// PlumeInput joint -> ARKit skeleton joint.
  fileprivate var arkitName: HandSkeleton.JointName {
    switch self {
    case .wrist: return .wrist
    case .thumbKnuckle: return .thumbKnuckle
    case .thumbIntermediateBase: return .thumbIntermediateBase
    case .thumbIntermediateTip: return .thumbIntermediateTip
    case .thumbTip: return .thumbTip
    case .indexMetacarpal: return .indexFingerMetacarpal
    case .indexKnuckle: return .indexFingerKnuckle
    case .indexIntermediateBase: return .indexFingerIntermediateBase
    case .indexIntermediateTip: return .indexFingerIntermediateTip
    case .indexTip: return .indexFingerTip
    case .middleMetacarpal: return .middleFingerMetacarpal
    case .middleKnuckle: return .middleFingerKnuckle
    case .middleIntermediateBase: return .middleFingerIntermediateBase
    case .middleIntermediateTip: return .middleFingerIntermediateTip
    case .middleTip: return .middleFingerTip
    case .ringMetacarpal: return .ringFingerMetacarpal
    case .ringKnuckle: return .ringFingerKnuckle
    case .ringIntermediateBase: return .ringFingerIntermediateBase
    case .ringIntermediateTip: return .ringFingerIntermediateTip
    case .ringTip: return .ringFingerTip
    case .littleMetacarpal: return .littleFingerMetacarpal
    case .littleKnuckle: return .littleFingerKnuckle
    case .littleIntermediateBase: return .littleFingerIntermediateBase
    case .littleIntermediateTip: return .littleFingerIntermediateTip
    case .littleTip: return .littleFingerTip
    case .forearmWrist: return .forearmWrist
    case .forearmArm: return .forearmArm
    }
  }
}
#endif
