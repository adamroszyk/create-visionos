// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// Brush descriptors for the registered pieces that plume_brushes.json does not list: a copy of the Castle wall's
// descriptor with the piece's name, size range and icon. The GUID is a UUIDv5 of "plume.castle.<piece>" in the
// Castle namespace, the same scheme as the hand-written entries, so it never changes for a piece.

import CryptoKit
import Foundation

enum KitCatalog {
  static let namespace = UUID(uuidString: "6f1c2a8e-5d3b-4c1e-9a7f-2b8d4e6c0a11")!

  /// Descriptors for the registry pieces missing from `existing`, in registry order.
  static func synthesized(existing: [BrushDescriptor]) -> [BrushDescriptor] {
    var have = Set<String>()
    var template: BrushDescriptor?
    for d in existing where d.geometry.class == "PlumeCastle" {
      if let p = d.geometry.params["piece"]?.stringValue { have.insert(p) }
      if template == nil { template = d }
    }
    guard let template else { return [] }
    return KitRegistry.specs.filter { !have.contains($0.piece.rawValue) }.map { spec in
      var d = template
      let id = spec.piece.rawValue
      let name = "Kit" + id.prefix(1).uppercased() + id.dropFirst()
      d.guid = uuid5(namespace, "plume.castle." + id)
      d.name = name
      d.description = spec.name
      d.path = "Plume/Kits/\(spec.themeID)/\(name)"
      d.geometry.params["piece"] = .string(id)
      d.material.textures["Icon"] = "Kits/\(id).png"
      d.brushSizeRange = [spec.sizeRange.lowerBound, spec.sizeRange.upperBound]
      return d
    }
  }

  /// RFC 4122 version 5 (SHA-1) UUID, as Python's uuid.uuid5.
  static func uuid5(_ namespace: UUID, _ name: String) -> UUID {
    let ns = withUnsafeBytes(of: namespace.uuid) { Array($0) }
    var bytes = Array(Insecure.SHA1.hash(data: Data(ns + Array(name.utf8)))).prefix(16).map { $0 }
    bytes[6] = (bytes[6] & 0x0F) | 0x50
    bytes[8] = (bytes[8] & 0x3F) | 0x80
    return UUID(uuid: (bytes[0], bytes[1], bytes[2], bytes[3], bytes[4], bytes[5], bytes[6], bytes[7],
                       bytes[8], bytes[9], bytes[10], bytes[11], bytes[12], bytes[13], bytes[14], bytes[15]))
  }
}

public extension BrushDescriptor {
  /// The procedural piece this brush builds, nil for a paint brush.
  var kitSpec: KitPieceSpec? {
    if case .castle(let p) = geometryConfig { return p.spec }
    return nil
  }
}
