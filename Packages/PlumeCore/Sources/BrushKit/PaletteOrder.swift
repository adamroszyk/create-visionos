// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// The order of the hand palette's brush pages, shared by the app (AppModel+Studio.swift) and the palette render
// (plume-render --palette): a page of the best regular brushes, a page of the best procedural ones, then your Recent
// brushes, then every procedural page (nature, Craft, Structures, Architecture, Rails & Rides, the kit themes), and
// the regular Tilt Brush families last.

import Foundation

public enum PaletteOrder {
  /// The first page: the regular brushes that show off the most, by display name (one 4 x 2 page).
  public static let topBrushNames = ["Light", "Ink", "Oil Paint", "Toon", "Fire", "Neon Pulse", "Stars", "Rainbow"]

  /// The second page: the procedural brushes that show off the most (one 4 x 2 page).
  public static let topProcedural: [CraftKind] = [.roses, .butterflies, .koi, .aurora, .fireworks, .rollerCoaster,
                                                  .toriiGates, .brickWall]

  /// Family pages after the top pages and Recent: procedural first, then the regular families. `.castle` stands for
  /// the kit themes, one page each in `KitRegistry` order.
  public static let families: [BrushCategory] = [
    .garden, .forest, .sea, .wildlife, .earth, .structure, .architecture, .rides, .craft, .castle,
    .paint, .light, .particles, .shapes,
  ]

  /// The titled runs of `brushes` (the palette's standard, paintable brushes) in page order. `recent` (brushes
  /// painted with, newest first) gets its page after the two top pages, or none while it is empty. A top brush also
  /// stays on its own family's page.
  public static func sections(_ brushes: [BrushDescriptor],
                              recent: [BrushDescriptor]) -> [(title: String, brushes: [BrushDescriptor])] {
    var out: [(title: String, brushes: [BrushDescriptor])] = []
    func add(_ title: String, _ list: [BrushDescriptor]) {
      if !list.isEmpty { out.append((title, list)) }
    }
    add("Top Brushes", topBrushNames.compactMap { name in
      brushes.first { $0.displayName == name && $0.craftKind == nil && $0.kitSpec == nil }
    })
    add("Top Procedural", topProcedural.compactMap { kind in brushes.first { $0.craftKind == kind } })
    add("Recent", recent)
    for family in families {
      let members = brushes.filter { BrushCategory.of($0) == family }
      if family == .castle {
        for theme in KitRegistry.themes {
          add(theme.title, KitRegistry.pieces(in: theme.id).compactMap { spec in
            members.first { $0.kitSpec?.piece == spec.piece }
          })
        }
      } else {
        add(family.title, members)
      }
    }
    return out
  }
}
