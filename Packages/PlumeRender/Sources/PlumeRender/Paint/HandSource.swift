// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.

import Foundation
import PlumeInput
import PlumeMath

/// World-space (visionOS, right-handed, metres) hand poses at one instant.
public struct HandPoses: Sendable {
  public var left: HandPose?
  public var right: HandPose?
  public init(left: HandPose? = nil, right: HandPose? = nil) {
    self.left = left
    self.right = right
  }
}

/// Anything that can report the hands at a time (ARKit on the headset, scripts in tests).
public protocol HandSource: AnyObject {
  func poses(at time: TimeInterval) -> HandPoses
}

/// A hand source driven by a closure: tests, the offscreen painter, replay.
public final class ScriptedHandSource: HandSource, @unchecked Sendable {
  private let script: @Sendable (TimeInterval) -> HandPoses
  public init(_ script: @escaping @Sendable (TimeInterval) -> HandPoses) { self.script = script }
  public func poses(at time: TimeInterval) -> HandPoses { script(time) }
}
