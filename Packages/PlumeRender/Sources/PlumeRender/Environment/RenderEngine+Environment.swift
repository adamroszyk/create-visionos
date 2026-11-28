// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// Public environment hooks of `RenderEngine` for hosts, tests and the CLI. Posting
// `RenderCommand.setEnvironment` is the normal way to choose an environment; these only observe it.

import Foundation

extension RenderEngine {
  /// What the environment layer is doing (render-thread state: read it after `renderOnce`).
  public struct EnvironmentStatus: Sendable, Equatable {
    public var active = false
    public var presetName: String?
    /// The baked meshes finished loading (false while loading, or when the preset has no content).
    public var contentLoaded = false
    public var triangles = 0
    public var hasProps = false
    /// 0...1, the fade through black.
    public var level: Float = 1
  }

  public var environmentStatus: EnvironmentStatus {
    EnvironmentStatus(active: environment.isActive, presetName: environment.activePreset?.name,
                      contentLoaded: environment.activeContent != nil,
                      triangles: environment.activeContent?.triangleCount ?? 0,
                      hasProps: environment.activeContent?.hasProps ?? false, level: environment.level)
  }

  /// The folder environment content is read from (nil when none was found).
  public var environmentRoot: URL? { environment.root }

  /// Blocks until the shown environment's meshes and textures are loaded (or failed). Tests and the CLI;
  /// call from the thread that renders.
  @discardableResult
  public func waitForEnvironmentContent(timeout: TimeInterval = 20) -> Bool {
    environment.waitForContent(timeout: timeout)
  }
}
