// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// Plume's own brush families for the hand palette's brush pages (Tilt Brush lists its brushes in one long run). The
// family follows from what the brush is made of, not from a list of names, so every brush (experimental ones too)
// lands somewhere.

import Foundation

public enum BrushCategory: Int, Sendable, CaseIterable, Comparable {
  /// Ribbons and markers that read as paint, ink or tape.
  case paint
  /// Glowing (additive) strokes.
  case light
  /// Strokes made of particles: embers, smoke, snow, stars.
  case particles
  /// Solid 3D strokes: tubes and hulls.
  case shapes
  /// Plume's procedural growing strokes, by where they grow: flowers and garden plants; woodland; the sea; animals;
  /// stone, ice and sky.
  case garden, forest, sea, wildlife, earth
  /// Plume's procedural made things: rope, chain, pearls, ribbon, springs, neon, fairy lights.
  case craft
  /// Plume's procedural built things, grown along the stroke like the craft brushes: walls, fences, stairs, bricks;
  /// columns, gates, houses, towers; railways, coasters, slides and bridges.
  case structure, architecture, rides
  /// Plume's procedural castle pieces: walls, towers, bridges, houses, islands.
  case castle

  public var title: String {
    switch self {
    case .paint: "Paint"
    case .light: "Light"
    case .particles: "Particles"
    case .shapes: "3D Shapes"
    case .garden: "Garden"
    case .forest: "Forest"
    case .sea: "Sea"
    case .wildlife: "Wildlife"
    case .earth: "Earth & Sky"
    case .craft: "Craft"
    case .structure: "Structures"
    case .architecture: "Architecture"
    case .rides: "Rails & Rides"
    case .castle: "Castle"
    }
  }

  public static func < (a: Self, b: Self) -> Bool { a.rawValue < b.rawValue }

  /// The family `brush` belongs to.
  public static func of(_ brush: BrushDescriptor) -> BrushCategory {
    switch brush.geometryConfig {
    case .castle:
      return .castle
    case .craft(let kind):
      return kind.spec.family.category
    case .geniusParticles, .lifetimeSpray:
      return .particles
    default:
      break
    }
    if brush.blendMode == .additive { return .light }
    switch brush.geometryConfig {
    case .tube, .hull, .concaveHull, .square, .slice, .thickGeometry, .square3DPrint, .plait, .snowflake, .candyCane,
         .holidayTree:
      return .shapes
    default:
      return .paint
    }
  }
}

public extension CraftKind.Family {
  /// The palette page this family's brushes sit on.
  var category: BrushCategory {
    switch self {
    case .garden: .garden
    case .forest: .forest
    case .sea: .sea
    case .wildlife: .wildlife
    case .earth: .earth
    case .craft: .craft
    case .structure: .structure
    case .architecture: .architecture
    case .rides: .rides
    }
  }
}
