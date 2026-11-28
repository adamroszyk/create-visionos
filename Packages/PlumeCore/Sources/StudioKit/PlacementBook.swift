// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// "Pin to room" (feature 2, APP-25): which sketches are pinned to a place in this room. A pin is a system WorldAnchor
// (identified by its UUID) plus where the sketch sits relative to it (`anchorFromScene`, which carries the scale and
// the Unity-to-visionOS reflection a WorldAnchor cannot). Device-local data, so it lives in `placements.json` next to
// the app's other state, keyed by the sketch's library file name, and never in the `.tilt`
// (app-model-persistence-spec, "Device-local data is never put in the file").

import Foundation
import simd

public struct PlacementBook: Codable, Equatable, Sendable {
  public struct Pin: Codable, Equatable, Sendable {
    public var anchorID: UUID
    /// Column-major 4x4: the sketch's room frame (`worldFromTbRoom`) relative to the anchor.
    public var anchorFromScene: [Float]
    public var savedAt: Date

    public init(anchorID: UUID, anchorFromScene: simd_float4x4, savedAt: Date) {
      self.anchorID = anchorID
      self.anchorFromScene = Self.flatten(anchorFromScene)
      self.savedAt = savedAt
    }

    public var anchorFromSceneMatrix: simd_float4x4 {
      guard anchorFromScene.count == 16 else { return matrix_identity_float4x4 }
      let f = anchorFromScene
      return simd_float4x4(columns: (SIMD4(f[0], f[1], f[2], f[3]), SIMD4(f[4], f[5], f[6], f[7]),
                                     SIMD4(f[8], f[9], f[10], f[11]), SIMD4(f[12], f[13], f[14], f[15])))
    }

    static func flatten(_ m: simd_float4x4) -> [Float] {
      [m.columns.0, m.columns.1, m.columns.2, m.columns.3].flatMap { [$0.x, $0.y, $0.z, $0.w] }
    }
  }

  /// Format version of `placements.json`.
  public var version = 1
  /// Library file name (`Name.tilt`) -> pin.
  public private(set) var pins: [String: Pin] = [:]

  public init() {}

  public static let fileName = "placements.json"

  public func pin(for key: String) -> Pin? { pins[key] }
  public var isEmpty: Bool { pins.isEmpty }

  /// Pins `key`; returns the pin it replaced (its anchor should be removed from ARKit).
  @discardableResult
  public mutating func setPin(_ pin: Pin, for key: String) -> Pin? {
    let old = pins[key]
    pins[key] = pin
    return old
  }

  /// Unpins `key`; returns the removed pin.
  @discardableResult
  public mutating func removePin(for key: String) -> Pin? { pins.removeValue(forKey: key) }

  /// A sketch was renamed: its pin follows it.
  public mutating func rename(_ old: String, to new: String) {
    guard old != new, let p = pins.removeValue(forKey: old) else { return }
    pins[new] = p
  }

  /// The key pinned to `anchorID`, if any.
  public func key(forAnchor anchorID: UUID) -> String? { pins.first { $0.value.anchorID == anchorID }?.key }

  /// Drops pins whose sketch no longer exists (`existing` file names) and pins older than `maxAge` seconds. Returns
  /// the dropped pins, whose anchors the caller removes.
  @discardableResult
  public mutating func prune(existing: Set<String>, now: Date = Date(), maxAge: TimeInterval? = nil) -> [Pin] {
    var dropped: [Pin] = []
    for (key, pin) in pins {
      let stale = maxAge.map { now.timeIntervalSince(pin.savedAt) > $0 } ?? false
      if !existing.contains(key) || stale {
        dropped.append(pin)
        pins[key] = nil
      }
    }
    return dropped
  }

  // MARK: Disk

  public func encoded() throws -> Data {
    let e = JSONEncoder()
    e.outputFormatting = [.sortedKeys, .prettyPrinted]
    e.dateEncodingStrategy = .iso8601
    return try e.encode(self)
  }

  public init(data: Data) throws {
    let d = JSONDecoder()
    d.dateDecodingStrategy = .iso8601
    self = try d.decode(PlacementBook.self, from: data)
  }

  /// The book at `url`; empty when the file is missing or unreadable (a corrupt book only loses pins).
  public static func load(from url: URL) -> PlacementBook {
    guard let data = try? Data(contentsOf: url), let book = try? PlacementBook(data: data) else { return PlacementBook() }
    return book
  }

  /// Writes atomically.
  public func save(to url: URL) throws {
    try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    try encoded().write(to: url, options: .atomic)
  }
}

public extension PlacementBook {
  /// Splits a sketch's room frame into a rigid, gravity-aligned anchor pose (what a WorldAnchor can hold: position,
  /// and the yaw of the frame's x axis) and the rest (`anchorFromScene`: scale, reflection, any tilt).
  static func anchorPose(forScene worldFromScene: simd_float4x4) -> (worldFromAnchor: simd_float4x4,
                                                                      anchorFromScene: simd_float4x4) {
    let t = SIMD3(worldFromScene.columns.3.x, worldFromScene.columns.3.y, worldFromScene.columns.3.z)
    var x = SIMD3(worldFromScene.columns.0.x, 0, worldFromScene.columns.0.z)
    if simd_length(x) < 1e-5 {
      x = SIMD3(worldFromScene.columns.2.z, 0, -worldFromScene.columns.2.x)
      if simd_length(x) < 1e-5 { x = SIMD3(1, 0, 0) }
    }
    x = simd_normalize(x)
    let y = SIMD3<Float>(0, 1, 0)
    let z = simd_cross(x, y)
    let anchor = simd_float4x4(columns: (SIMD4(x, 0), SIMD4(y, 0), SIMD4(z, 0), SIMD4(t, 1)))
    return (anchor, anchor.inverse * worldFromScene)
  }
}
