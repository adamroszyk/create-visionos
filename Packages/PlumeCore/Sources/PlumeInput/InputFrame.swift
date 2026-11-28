// Copyright 2026 100visionapps. Portions derived from Tilt Brush, Copyright 2020 Google LLC.
// Licensed under the Apache License, Version 2.0. See LICENSE and NOTICE.
//
// The logical input model. `InputFrame` deliberately mirrors Tilt Brush's
// `InputManager.SketchCommands` (Assets/Scripts/InputManager.cs:52-88) so tool logic ports
// one-to-one. Device sources (hands, PS VR2 Sense, Logitech Muse, system spatial events)
// fill an InputFrame each render frame; tools and UI only ever read InputFrames.

import simd
import PlumeMath

/// Which device family currently drives each role.
public enum InputProfile: String, Sendable, Codable, CaseIterable {
  /// Bare hands (ARKit hand tracking + system pinch).
  case hands
  /// Logitech Muse in the dominant hand, bare non-dominant hand.
  case stylusAndHand
  /// PlayStation VR2 Sense pair. Hand tracking is unavailable while active.
  case controllers
}

/// Tilt Brush logical controller roles.
public enum ControllerRole: String, Sendable, Codable {
  /// Dominant hand: paints, uses tools, points at UI.
  case brush
  /// Non-dominant hand: carries the palette (Tilt Brush's wand panel ring).
  case wand
}

/// A pose in *room* space (visionOS world space, right-handed). Converted to canvas
/// space by `SceneGraph` before tools see it.
public struct RolePose: Sendable, Equatable {
  public var transform: TrTransform
  public var isTracked: Bool
  public init(transform: TrTransform = .identity, isTracked: Bool = false) {
    self.transform = transform
    self.isTracked = isTracked
  }
}

/// A ray for UI interaction (gaze ray at pinch-begin, or a controller aim ray).
public struct UIRay: Sendable, Equatable {
  public var origin: Vec3
  public var direction: Vec3
  public init(origin: Vec3, direction: Vec3) {
    self.origin = origin
    self.direction = simd_normalize(direction)
  }
}

/// A UI interaction event (system spatial event or our own poke/aim hit).
public struct UIEvent: Sendable, Equatable {
  public enum Source: Sendable, Equatable {
    /// System gaze+pinch. `trackingAreaID` is set when the pinch landed on one of our
    /// CompositorServices tracking areas (visionOS 26).
    case gazePinch(trackingAreaID: UInt64?)
    /// Direct fingertip touch of an in-scene control.
    case poke
    /// Controller/stylus aim ray hit.
    case aim
  }

  public var source: Source
  public var phase: GesturePhase
  public var role: ControllerRole
  /// Ray at interaction start (selectionRay / aim ray), if any.
  public var ray: UIRay?
  /// Current pose of the interacting device (inputDevicePose / fingertip / aim).
  public var devicePose: TrTransform?

  public init(source: Source, phase: GesturePhase, role: ControllerRole,
              ray: UIRay? = nil, devicePose: TrTransform? = nil) {
    self.source = source
    self.phase = phase
    self.role = role
    self.ray = ray
    self.devicePose = devicePose
  }

  /// A pinch that landed on our UI must never start a stroke (interaction report section 3.4).
  public var isUIClaimed: Bool {
    if case .gazePinch(let id) = source { return id != nil }
    return true
  }
}

/// One frame of logical input. Field names follow Tilt Brush SketchCommands where possible.
public struct InputFrame: Sendable {
  public var time: Double = 0
  public var profile: InputProfile = .hands
  public var dominant: Chirality = .right

  public var brushPose = RolePose()
  public var wandPose = RolePose()
  /// Pose where the palette attaches (wrist for hands, grip for controllers).
  public var paletteAnchor = RolePose()

  /// `Activate`: paint / use tool. Includes pressure in [0, 1].
  public var activate: GesturePhase = .inactive
  public var pressure: Float = 1

  /// `Grip` per role (fist with hands, grip button with controllers).
  public var brushGrip: GesturePhase = .inactive
  public var wandGrip: GesturePhase = .inactive
  /// Grip poses (palm center for hands, `grip` accessory location for controllers).
  public var brushGripPose = RolePose()
  public var wandGripPose = RolePose()

  /// Continuous brush-size delta this frame (thumbstick X, or middle-pinch drag), [-1, 1] per second.
  public var scaleDelta: Float = 0
  /// Undo / Redo buttons (controllers). Hands use the palette.
  public var undo: GesturePhase = .inactive
  public var redo: GesturePhase = .inactive
  /// `ToggleDefaultTool` (tap) / quick menu (hold).
  public var toggleDefaultTool: GesturePhase = .inactive
  /// `MenuContextClick`: straight-edge snap, rotation snap, world reset while gripping.
  public var contextClick: GesturePhase = .inactive

  /// UI events this frame (gaze-pinch, poke, aim).
  public var uiEvents: [UIEvent] = []

  public init() {}

  /// True if any UI event this frame claims the brush-hand activation.
  public var activationClaimedByUI: Bool {
    uiEvents.contains { $0.role == .brush && $0.isUIClaimed && $0.phase == .began }
  }

  public var bothGripsDown: Bool { brushGrip.isDown && wandGrip.isDown }
}
