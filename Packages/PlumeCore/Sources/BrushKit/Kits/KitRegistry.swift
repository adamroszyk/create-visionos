// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// Every procedural piece Plume ships, by theme. A theme is one page of the hand palette (up to 8 pieces) and
// belongs to a world (Fantasy, Adventure...). To add a theme: a `Kit+<Theme>.swift` file here with its `KitThemeID`,
// `KitTheme` and specs, its builders in StrokeKit/Castle/Kits, and one line in each registry list.

import Foundation
import simd

/// A theme's durable name.
public struct KitThemeID: RawRepresentable, Hashable, Sendable {
  public let rawValue: String
  public init(rawValue: String) { self.rawValue = rawValue }
  public init(_ id: String) { rawValue = id }
}

/// The group a theme sits in.
public enum KitWorld: String, Sendable, CaseIterable {
  case fantasy, adventure, scifi, nature, city, history, toys, holidays

  public var title: String {
    switch self {
    case .fantasy: "Fantasy"
    case .adventure: "Adventure"
    case .scifi: "Sci-Fi"
    case .nature: "Nature"
    case .city: "City"
    case .history: "History"
    case .toys: "Toys"
    case .holidays: "Holidays"
    }
  }
}

public struct KitTheme: Sendable, Hashable {
  public let id: KitThemeID
  public let title: String
  public let world: KitWorld
  /// One line for the theme picker.
  public let blurb: String

  public init(_ id: KitThemeID, _ title: String, _ world: KitWorld, _ blurb: String) {
    self.id = id
    self.title = title
    self.world = world
    self.blurb = blurb
  }
}

public enum KitRegistry {
  /// Themes in palette order.
  public static let themes: [KitTheme] = [
    castleTheme, villageTheme, siegeTheme, landTheme,
  ] + extraThemes

  /// Pieces in palette order, theme by theme.
  public static let specs: [KitPieceSpec] = {
    let all = castleSpecs + extraSpecs
    let order = Dictionary(uniqueKeysWithValues: themes.enumerated().map { ($1.id.rawValue, $0) })
    return all.enumerated().sorted { a, b in
      let ta = order[a.element.themeID] ?? .max, tb = order[b.element.themeID] ?? .max
      return ta != tb ? ta < tb : a.offset < b.offset
    }.map(\.element)
  }()

  private static let index: [String: Int] = {
    var out: [String: Int] = [:]
    for (i, s) in specs.enumerated() where out[s.piece.rawValue] == nil { out[s.piece.rawValue] = i }
    return out
  }()

  private static let themeIndex: [String: KitTheme] = {
    var out: [String: KitTheme] = [:]
    for t in themes where out[t.id.rawValue] == nil { out[t.id.rawValue] = t }
    return out
  }()

  public static func spec(for id: String) -> KitPieceSpec? { index[id].map { specs[$0] } }

  /// Level pieces that keep their height when the hand rises while drawing: people, animals, vehicles, and ground
  /// that is flat by nature (roads, water, paths). Everything else laid along the ground grows taller.
  static let rigid: Set<String> = [
    "knights", "cavalry", "cart", "catapult", "road", "river", "field", "lake",
    "candyChocolateRiver", "candyPeppermintPath", "egyptSphinx", "egyptNile", "egyptFelucca",
    "cityStreet", "cityCars", "cityFoodTruck", "dinoTrex", "dinoTriceratops", "dinoNest", "dinoFossil",
    "fairyPath", "reefClam", "reefShipwreck", "japanZenGarden", "japanKoiPond",
    "spaceRover", "spaceAstronauts", "spaceGround", "spaceUFO",
    "pirateShip", "pirateTreasure", "pirateBeach", "pirateSkullRock",
    "westTrain", "westRailroad", "westWagon", "winterSnowman", "winterRink", "winterSled", "winterIgloo",
  ]
  public static func theme(_ id: String) -> KitTheme? { themeIndex[id] }
  public static func pieces(in theme: KitThemeID) -> [KitPieceSpec] { specs.filter { $0.themeID == theme.rawValue } }

  // MARK: The original Castle family, in four themes

  static let castleTheme = KitTheme(.castle, "Castle", .fantasy, "Walls, towers and a keep")
  static let villageTheme = KitTheme(.village, "Village", .fantasy, "Houses, a chapel and a market")
  static let siegeTheme = KitTheme(.siege, "Knights", .fantasy, "Knights, camps, catapults and a dragon")
  static let landTheme = KitTheme(.land, "Countryside", .nature, "Islands, cliffs, rivers and fields")

  static let castleSpecs: [KitPieceSpec] = [
    KitPieceSpec(.wall, "Wall", .castle, .run(4), sound: .stone, beat: 1.0),
    KitPieceSpec(.brickWall, "Brick Wall", .castle, .run(4), sound: .brick, beat: 0.95),
    KitPieceSpec(.rampart, "Rampart", .castle, .run(6), sound: .stone, beat: 1.0),
    KitPieceSpec(.tower, "Tower", .castle, .up(5), sound: .stone, beat: 1.2),
    KitPieceSpec(.spire, "Spire", .castle, .up(7), sound: .stone, beat: 1.2),
    KitPieceSpec(.keep, "Keep", .castle, .up(6), sound: .stone, beat: 1.2),
    KitPieceSpec(.gatehouse, "Gatehouse", .castle, .run(5.5), sound: .stone, beat: 1.0, hint: "Draw across the gate"),
    KitPieceSpec(.stairs, "Stairs", .castle, .ramp(up: 2.5, forward: 3), sound: .stone, beat: 0.42),

    KitPieceSpec(.village, "Village", .village, .run(3.2), sound: .wood, beat: 3.3, hint: "Draw along the street"),
    KitPieceSpec(.roof, "Roof", .village, .air(3), sound: .tile, beat: 0.62, hint: "Draw along the ridge"),
    KitPieceSpec(.chapel, "Chapel", .village, .up(8), sound: .stone, beat: 1.2),
    KitPieceSpec(.windmill, "Windmill", .village, .up(6), sound: .wood, beat: 1.2),
    KitPieceSpec(.well, "Well", .village, .point, sound: .stone, beat: 6),
    KitPieceSpec(.market, "Market", .village, .run(6.4), sound: .wood, beat: 3.2, hint: "Draw along the street"),
    KitPieceSpec(.cart, "Cart", .village, .point, sound: .wood, beat: 4.5, hint: "Draw along the ground"),
    KitPieceSpec(.road, "Road", .village, .run(6), sound: .stone, beat: 1.0),

    KitPieceSpec(.knights, "Knights", .siege, .point, sound: .armor, beat: 1.5, hint: "Draw along the ground"),
    KitPieceSpec(.cavalry, "Cavalry", .siege, .point, sound: .armor, beat: 2.8, hint: "Draw along the ground"),
    KitPieceSpec(.catapult, "Catapult", .siege, .point, sound: .wood, beat: 6, hint: "Draw along the ground"),
    KitPieceSpec(.tents, "Tents", .siege, .run(6.8), sound: .cloth, beat: 3.4),
    KitPieceSpec(.palisade, "Palisade", .siege, .run(5), sound: .wood, beat: 0.9),
    KitPieceSpec(.ladder, "Ladder", .siege, .ramp(up: 4, forward: 0.8), sound: .wood, beat: 0.5, growsUpwards: false),
    KitPieceSpec(.banner, "Banner", .siege, .up(3), sound: .cloth, beat: 1.0),
    KitPieceSpec(.dragon, "Dragon", .siege, .air(9), sound: .earth, beat: 1.5, hint: "Draw from tail to head"),

    KitPieceSpec(.island, "Island", .land, .loop(3.2, 2.6), sound: .earth, beat: 2.0, grounding: .free),
    KitPieceSpec(.trees, "Trees", .land, .point, sound: .leaves, beat: 2.2, hint: "Draw along the ground"),
    KitPieceSpec(.cliff, "Cliff", .land, .run(6), sound: .earth, beat: 1.8),
    KitPieceSpec(.river, "River", .land, .run(7), sound: .water, beat: 1.6),
    KitPieceSpec(.field, "Field", .land, .loop(3.2, 2.6), sound: .leaves, beat: 1.5),
    KitPieceSpec(.bridge, "Bridge", .land, .air(8), sound: .stone, beat: 1.0, hint: "Draw along the deck"),
    KitPieceSpec("lake", "Lake", .land, .loop(4, 3), sound: .water, beat: 1.6, hint: "Draw a loop: big for a sea",
                 color: SIMD3(0.22, 0.55, 0.78)),
  ]
}

public extension KitThemeID {
  static let castle = KitThemeID("castle")
  static let village = KitThemeID("village")
  static let siege = KitThemeID("siege")
  static let land = KitThemeID("land")
}
