// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// Logs to the unified log (subsystem com.100visionapps.plume) and mirrors each line to stderr, so
// `xcrun devicectl device process launch --console ...` shows milestones on a headset without
// needing root to collect device logs. Volume is low (setup milestones, errors), never per frame.

import Foundation
import os

public struct PlumeLogger: Sendable {
  private let logger: Logger
  private let category: String

  public init(_ category: String) {
    self.category = category
    logger = Logger(subsystem: "com.100visionapps.plume", category: category)
  }

  public func info(_ message: @autoclosure () -> String) {
    let m = message()
    logger.info("\(m, privacy: .public)")
    Self.echo("[\(category)] \(m)")
  }

  public func error(_ message: @autoclosure () -> String) {
    let m = message()
    logger.error("\(m, privacy: .public)")
    Self.echo("[\(category)] ERROR \(m)")
  }

  private static func echo(_ s: String) {
    fputs(s + "\n", stderr)
  }
}
