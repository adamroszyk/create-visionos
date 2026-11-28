// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// Brush descriptors for the procedural stroke brushes (`CraftKind`), synthesized like the kit pieces: a copy of the
// Castle wall's descriptor with the craft geometry, the "Plume/Craft" shader, the kind's size and pressure ranges and
// its icon. The GUID is a UUIDv5 of "plume.craft.<kind>" in the Castle namespace, so it never changes for a kind.

import Foundation

enum CraftCatalog {
  static func guid(_ kind: CraftKind) -> UUID { KitCatalog.uuid5(KitCatalog.namespace, "plume.craft." + kind.rawValue) }

  /// Descriptors for every craft kind not already in `existing`, in `CraftKind.allCases` order.
  static func synthesized(existing: [BrushDescriptor]) -> [BrushDescriptor] {
    guard let template = existing.first(where: { $0.geometry.class == "PlumeCastle" }) else { return [] }
    let have = Set(existing.map(\.guid))
    return CraftKind.allCases.filter { !have.contains(guid($0)) }.map { kind in
      let spec = kind.spec
      var d = template
      d.guid = guid(kind)
      d.name = kind.brushName
      d.description = spec.name
      d.path = "Plume/Craft/\(kind.brushName)"
      d.geometry = .init(class: "PlumeCraft", params: ["kind": .string(kind.rawValue)])
      d.material.shader = "Plume/Craft"
      d.material.textures = ["Icon": kind.iconPath]
      d.brushSizeRange = [spec.sizeRange.lowerBound, spec.sizeRange.upperBound]
      d.pressureSizeRange = [spec.pressureMin, 1]
      return d
    }
  }
}

public extension BrushDescriptor {
  /// The procedural stroke brush this descriptor draws, nil for any other brush.
  var craftKind: CraftKind? {
    if case .craft(let k) = geometryConfig { return k }
    return nil
  }
}
