// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// CompositorServices tracking-area identifier encoding (input-ui-tools-spec 4.5):
// bits 56-63 surface, 40-55 instance, 8-39 control index, 0-7 generation. Never 0.
// The generation increments whenever a control's meaning changes (tab switch, page flip,
// layout rebuild), so a late `.ended` for an old ID never clicks the new occupant.

import Foundation

public struct TrackingAreaID: Hashable, Sendable, CustomStringConvertible {
  public enum Surface: UInt8, Sendable { case palette = 1, radial = 2, widget = 3, gizmo = 4, toastAction = 5 }

  public let rawValue: UInt64

  public init(rawValue: UInt64) { self.rawValue = rawValue }

  public init(surface: Surface, instance: UInt16 = 0, control: UInt32, generation: UInt8) {
    rawValue = UInt64(surface.rawValue) << 56 | UInt64(instance) << 40 | UInt64(control) << 8 | UInt64(generation)
  }

  public var surface: Surface? { Surface(rawValue: UInt8(rawValue >> 56)) }
  public var instance: UInt16 { UInt16(truncatingIfNeeded: rawValue >> 40) }
  public var control: UInt32 { UInt32(truncatingIfNeeded: rawValue >> 8) }
  public var generation: UInt8 { UInt8(truncatingIfNeeded: rawValue) }

  public var description: String {
    "TA(\(surface.map { "\($0)" } ?? "?"):\(instance):\(control)@\(generation))"
  }
}

/// Per-frame registry of tracking areas (budget: 250 with r8Uint).
public struct TrackingAreaRegistry: Sendable {
  public static let budget = 250
  public private(set) var areas: [TrackingAreaID] = []
  public private(set) var refused = 0

  public init() {}

  public mutating func reset() { areas.removeAll(keepingCapacity: true); refused = 0 }

  /// Returns false if the budget is exhausted (the caller logs and skips the area).
  @discardableResult
  public mutating func register(_ id: TrackingAreaID) -> Bool {
    precondition(id.rawValue != 0, "tracking area id 0 means 'no area'")
    guard areas.count < Self.budget else { refused += 1; return false }
    assert(!areas.contains(id), "duplicate tracking area \(id)")
    areas.append(id)
    return true
  }
}
