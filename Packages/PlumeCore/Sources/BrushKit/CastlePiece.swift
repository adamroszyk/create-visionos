// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// Plume's procedural "kitbash" pieces (walls, towers, ships, rockets...). Each one reads the stroke as a gesture and
// builds a whole low-poly structure from it (StrokeKit/Castle). The raw value is the `piece` param of the brush and
// must never change, because saved strokes reach their piece through it.
//
// Pieces are grouped into themes (Castle, Pirate Cove, Space Station...) and themes into worlds (Fantasy,
// Adventure, Sci-Fi...): see KitRegistry. The first 30 pieces are the original Castle family and keep their static
// names below; theme files (Kits/Kit+*.swift) add the rest as specs.

import Foundation
import simd

public struct CastlePiece: RawRepresentable, Hashable, Sendable, Codable, CustomStringConvertible {
  public let rawValue: String

  /// A registered piece only: unknown names (from a newer build) are nil.
  public init?(rawValue: String) {
    guard KitRegistry.spec(for: rawValue) != nil else { return nil }
    self.rawValue = rawValue
  }

  /// A piece by name without checking the registry (the static names below and the theme files).
  public init(id: String) { rawValue = id }

  public var description: String { rawValue }

  /// Every registered piece, theme by theme in palette order.
  public static var allCases: [CastlePiece] { KitRegistry.specs.map(\.piece) }

  /// This piece's metadata (a plain wall's for an unregistered name).
  public var spec: KitPieceSpec { KitRegistry.spec(for: rawValue) ?? KitPieceSpec(self, "", .castle, .run(4)) }
  public var theme: KitTheme { KitRegistry.theme(spec.themeID) ?? KitRegistry.themes[0] }

  // MARK: The original Castle pieces

  /// Draw along the ground: a crenellated curtain wall follows the path, with piers at the corners.
  public static let wall = CastlePiece(id: "wall")
  /// Draw along the ground: a wall laid brick by brick in staggered courses.
  public static let brickWall = CastlePiece(id: "brickWall")
  /// Draw along the ground: a wall with round towers at the ends and corners. End near the start to close a ring.
  public static let rampart = CastlePiece(id: "rampart")
  /// Draw upwards: a round tower as tall as the stroke, with a cone roof and a flag.
  public static let tower = CastlePiece(id: "tower")
  /// Draw upwards: a slim tower with a tall needle roof.
  public static let spire = CastlePiece(id: "spire")
  /// Draw upwards: a square keep with corner turrets and battlements.
  public static let keep = CastlePiece(id: "keep")
  /// Draw across: an arched gate as wide as the stroke, between two towers.
  public static let gatehouse = CastlePiece(id: "gatehouse")
  /// Draw along the deck: a stone bridge on arches.
  public static let bridge = CastlePiece(id: "bridge")
  /// Draw from the bottom step to the top step.
  public static let stairs = CastlePiece(id: "stairs")
  /// Draw along a street: a row of gabled houses.
  public static let village = CastlePiece(id: "village")
  /// Draw along the ridge: a gabled roof of tiles in the brush colour.
  public static let roof = CastlePiece(id: "roof")
  /// Draw from the foot to the top: a wooden ladder.
  public static let ladder = CastlePiece(id: "ladder")
  /// Draw along the ground: a line of knights with shields in the brush colour.
  public static let knights = CastlePiece(id: "knights")
  /// Draw upwards: a pole with a flag in the brush colour.
  public static let banner = CastlePiece(id: "banner")
  /// Draw a loop: a floating island of rock with a grassy top in the brush colour.
  public static let island = CastlePiece(id: "island")
  /// Draw along the ground: low-poly trees with crowns in the brush colour.
  public static let trees = CastlePiece(id: "trees")
  /// Draw upwards: a windmill as tall as the stroke, its sails turned to face you.
  public static let windmill = CastlePiece(id: "windmill")
  /// Draw upwards: a chapel whose bell tower is as tall as the stroke.
  public static let chapel = CastlePiece(id: "chapel")
  /// Tap, or draw along the ground for several: a stone well with a little roof and a bucket.
  public static let well = CastlePiece(id: "well")
  /// Draw along the ground: a camp of striped pavilion tents in the brush colour.
  public static let tents = CastlePiece(id: "tents")
  /// Draw along a street: market stalls with striped awnings and crates of produce.
  public static let market = CastlePiece(id: "market")
  /// Draw along the ground: a fence of sharpened logs.
  public static let palisade = CastlePiece(id: "palisade")
  /// Draw along the ground: a cobbled road.
  public static let road = CastlePiece(id: "road")
  /// Draw along the ground: a river between grassy banks, its water in the brush colour.
  public static let river = CastlePiece(id: "river")
  /// Draw along the ground: wooden carts with covered loads.
  public static let cart = CastlePiece(id: "cart")
  /// Draw along the ground: trebuchets, their counterweights in the brush colour.
  public static let catapult = CastlePiece(id: "catapult")
  /// Draw along the ground: mounted knights riding the way you drew, horses dressed in the brush colour.
  public static let cavalry = CastlePiece(id: "cavalry")
  /// Draw the dragon from tail to head: its body follows the stroke, wings spread.
  public static let dragon = CastlePiece(id: "dragon")
  /// Draw along the ground: a ridge of rock with grassy tops.
  public static let cliff = CastlePiece(id: "cliff")
  /// Draw a loop: a ploughed field with rows of crops in the brush colour.
  public static let field = CastlePiece(id: "field")

  // MARK: Metadata (from the spec)

  /// How the stroke meets the ground while you draw it.
  public enum Grounding: Sendable, Equatable {
    /// The whole path is laid level: on the real surface under where it starts, else at the start height.
    case level
    /// Only the first point lands on a real surface under it (towers, stairs, ladders stand on it).
    case foot
    /// Drawn freely in the air (bridge decks, roof ridges, floating islands).
    case free
  }

  /// What a piece sounds like as it grows.
  public enum Sound: String, Sendable, CaseIterable {
    case stone, brick, wood, tile, armor, leaves, cloth, earth, water, metal, glass, magic, sand, snow
  }

  public var grounding: Grounding { spec.grounding }
  public var sound: Sound { spec.sound }
  /// One sound per this many modules of growth: about one per merlon, brick, house, knight, tree, rung, step or
  /// tile column. Measured along the ground, or up for upright pieces (`growsUpwards`).
  public var beatSpacing: Float { spec.beatSpacing }
  /// Measured by how far the stroke rose rather than how far it went (ladders and stairs: both).
  public var growsUpwards: Bool { spec.growsUpwards }
  /// How the stroke is read, for hints in the UI.
  public var gestureHint: String { spec.gestureHint }
}

/// How a piece is drawn: the sample gesture its hover preview, tests and icons use, and the default grounding,
/// growth measure and hint. Lengths are in modules (brush sizes).
public enum KitGesture: Sendable, Equatable {
  /// Along the ground, about this long.
  case run(Float)
  /// A tap (one item), or along the ground for a row of them.
  case point
  /// Straight up, about this tall.
  case up(Float)
  /// From the bottom to the top: this much up and this far forward.
  case ramp(up: Float, forward: Float)
  /// A closed loop on the ground, these half-widths across and deep.
  case loop(Float, Float)
  /// In the air from one end to the other (a bridge deck, a roof ridge, a flight path), about this long.
  case air(Float)
}

/// One piece's metadata.
public struct KitPieceSpec: Sendable {
  public let piece: CastlePiece
  /// The palette label.
  public let name: String
  public let themeID: String
  public let gesture: KitGesture
  public let grounding: CastlePiece.Grounding
  public let sound: CastlePiece.Sound
  public let beatSpacing: Float
  public let growsUpwards: Bool
  public let gestureHint: String
  /// The brush size range (modules in pointer space), like `brushSizeRange` in the brush JSON.
  public let sizeRange: ClosedRange<Float>
  /// A colour that suits the piece (gamma RGB), for the starter swatch, demos and previews.
  public let color: SIMD3<Float>

  /// `id`: the durable piece name. Grounding, growth measure and hint follow from `gesture` unless given.
  public init(_ piece: CastlePiece, _ name: String, _ theme: KitThemeID, _ gesture: KitGesture,
              sound: CastlePiece.Sound = .stone, beat: Float = 1, grounding: CastlePiece.Grounding? = nil,
              growsUpwards: Bool? = nil, hint: String? = nil, size: ClosedRange<Float> = 0.15 ... 1.5,
              color: SIMD3<Float> = SIMD3(0.86, 0.81, 0.73)) {
    self.piece = piece
    self.color = color
    self.name = name
    themeID = theme.rawValue
    self.gesture = gesture
    self.sound = sound
    beatSpacing = beat
    self.sizeRange = size
    switch gesture {
    case .run, .point, .loop:
      self.grounding = grounding ?? .level
      self.growsUpwards = growsUpwards ?? false
    case .up, .ramp:
      self.grounding = grounding ?? .foot
      self.growsUpwards = growsUpwards ?? true
    case .air:
      self.grounding = grounding ?? .free
      self.growsUpwards = growsUpwards ?? false
    }
    switch gesture {
    case .run: gestureHint = hint ?? "Draw along the ground"
    case .point: gestureHint = hint ?? "Tap, or draw along the ground"
    case .up: gestureHint = hint ?? "Draw upwards"
    case .ramp: gestureHint = hint ?? "Draw from bottom to top"
    case .loop: gestureHint = hint ?? "Draw a loop"
    case .air: gestureHint = hint ?? "Draw in the air"
    }
  }

  /// Drawn along the ground, and grows taller where the hand rose while drawing it (walls, towers, trees, houses).
  public var respondsToLift: Bool { grounding == .level && !KitRegistry.rigid.contains(piece.rawValue) }

  /// Convenience for theme files: a new piece by name.
  public init(_ id: String, _ name: String, _ theme: KitThemeID, _ gesture: KitGesture,
              sound: CastlePiece.Sound = .stone, beat: Float = 1, grounding: CastlePiece.Grounding? = nil,
              growsUpwards: Bool? = nil, hint: String? = nil, size: ClosedRange<Float> = 0.15 ... 1.5,
              color: SIMD3<Float> = SIMD3(0.86, 0.81, 0.73)) {
    self.init(CastlePiece(id: id), name, theme, gesture, sound: sound, beat: beat, grounding: grounding,
              growsUpwards: growsUpwards, hint: hint, size: size, color: color)
  }
}
