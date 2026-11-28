// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// The sketch's nest (infinite zoom, `PlumeMath.NestSpec`) in the Plume-private metadata key. Tilt Brush and Open
// Brush ignore the key, so a nested sketch opens there as the plain picture.

import Foundation
import PlumeMath
import simd
import TiltFormat

extension NestSpec {
  /// `{"Scale": s, "Rotation": [x, y, z, w], "Translation": [x, y, z]}`, doubles.
  var jsonValue: JSONValue {
    .object([
      ("Scale", .double(map.scale)),
      ("Rotation", .array([.double(map.rotation.imag.x), .double(map.rotation.imag.y), .double(map.rotation.imag.z),
                           .double(map.rotation.real)])),
      ("Translation", .array([.double(map.translation.x), .double(map.translation.y), .double(map.translation.z)])),
    ])
  }

  init?(json: JSONValue) {
    guard let s = json["Scale"]?.doubleValue,
          let r = json["Rotation"]?.arrayValue?.compactMap(\.doubleValue), r.count == 4,
          let t = json["Translation"]?.arrayValue?.compactMap(\.doubleValue), t.count == 3 else { return nil }
    let q = simd_quatd(ix: r[0], iy: r[1], iz: r[2], r: r[3])
    guard simd_length(q.vector) > 1e-9 else { return nil }
    self.init(map: Sim3(scale: s, rotation: simd_normalize(q), translation: SIMD3(t[0], t[1], t[2])))
  }
}

extension Sketch {
  static let nestKey = "ZoomNest"
  static let immersionKey = "ImmersionMode"

  /// Reads the private keys of a loaded document.
  func readPrivateExtras(_ raw: JSONValue) {
    guard let extras = raw[Self.privateMetadataKey] else { return }
    if let mode = extras[Self.immersionKey]?.stringValue.flatMap(ImmersionMode.init(rawValue:)) {
      immersionMode = mode
    }
    nest = extras[Self.nestKey].flatMap(NestSpec.init(json:))
  }

  /// The private object to save: ours replaced, anything else a newer Plume wrote kept.
  func privateExtras(keeping raw: JSONValue) -> JSONValue {
    var members: [(key: String, value: JSONValue)] = []
    if let old = raw[Self.privateMetadataKey]?.objectValue {
      members = old.filter { $0.key != Self.immersionKey && $0.key != Self.nestKey && !Self.layerExtraKeys.contains($0.key) }
    }
    members.append((Self.immersionKey, .string(immersionMode.rawValue)))
    if let nest { members.append((Self.nestKey, nest.jsonValue)) }
    members.append(contentsOf: layerExtras())
    return .object(members)
  }
}
