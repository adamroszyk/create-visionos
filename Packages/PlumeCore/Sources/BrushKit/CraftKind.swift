// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// Plume's procedural stroke brushes (`PlumeCraft`): the stroke is the spine of something grown along it (an ivy
// vine with leaves, a fern frond, a twisted rope, a chain of links, a string of pearls). Unlike the kit pieces they
// take the ink colour as their main colour, follow the hand's pressure for girth and the pointer's roll for twist,
// and draw as smooth, lit, glossy or glowing geometry ("Plume/Craft"). Geometry is a pure function of the stroke's
// control points, seed, size and colour, so a stroke reloads exactly as drawn.

import Foundation

public enum CraftKind: String, Sendable, CaseIterable, Codable, Hashable {
  // Nature
  case ivy, blossom, fern, grass, coral, crystal, feather, cloud, mushrooms, kelp
  // Craft
  case rope, chain, pearls, ribbon, helix, spring, neon, lightning, fairyLights, barbedWire, tentacle, bamboo
  // Second wave (2026-10-21). The raw value names the brush GUID: never rename one. Order is only palette order.
  case wisteria, garland, icicles, braid, zipper, dragonSpine, beads, sparkles
  // Third wave (2026-10-22).
  case sunflowers, cactus, butterflies, lanterns, wisp, stainedGlass
  // Fourth wave (2026-10-22): the nature pages, with layered materials (CraftSkin).
  case roses, lavender, wildflowers, morningGlory
  case pine, autumnLeaves, moss, oak
  case shells, anemones, jellyfish, starfish
  case beetles, dragonflies, snails, peacock
  case pebbles
  // Fifth wave (2026-10-22): structures, rails and a hundred more. One line per batch file (CraftBuilder+<Batch>).
  case railwayTrack, rollerCoaster, toyTrain, monorail, marbleRun, waterSlide, suspensionBridge, trussBridge, ropeBridge, boardwalk
  case brickWall, dryStoneWall, battlements, greatWall, sandcastle, hedgeMaze, brickTunnel, aqueduct, stoneArchBridge, basaltColumns
  case picketFence, wroughtIron, streetLamps, industrialPipes, dominoRun, staircase, buildingBricks, voxelBlocks, mosaic, treehouse
  case colonnade, gothicTracery, toriiGates, pagodaEaves, greenhouse, pergola, canalHouses, skyline, latticeTower, stoneLanterns
  case weepingWillow, spiderWeb, bramble, shelfFungus, roots, ginkgo, mapleKeys, glowingFungi, bonsai, spanishMoss
  case dandelions, waterLilies, venusFlytraps, passionflower, tulips, hydrangea, bluebells, succulents, pumpkinVine
  case fishSchool, curlingWave, bubbles, koi, mantaRays, glowingPlankton, seahorses, seaTurtles, shipwreck, nautilus
  case aurora, lavaFlow, meteorShower, geodes, snowflakes, sunbeams, canyonStrata, travertine, frostFerns, rainbow, hoodoos
  case murmuration, fireflies, honeycomb, hummingbirds, penguins, snakeScales, birdNests, candles, pixelTrail
  case fireworks, clockwork, circuitTraces, origamiCranes, discoBalls, pinwheels, paperPlanes, sushiConveyor, chocolateDrip, cableKnit, pianoKeys

  /// The palette page a kind sits on.
  public enum Family: Sendable, CaseIterable { case garden, forest, sea, wildlife, earth, craft, structure, architecture, rides }

  public struct Spec: Sendable {
    public var name: String
    public var family: Family
    /// The brush size range (Tilt Brush units, a decimetre each): roughly the stroke's girth.
    public var sizeRange: ClosedRange<Float>
    /// Pressure scales the girth down to this fraction at the lightest touch.
    public var pressureMin: Float
  }

  public var spec: Spec {
    switch self {
    case .ivy: Spec(name: "Ivy", family: .forest, sizeRange: 0.08 ... 0.9, pressureMin: 0.45)
    case .blossom: Spec(name: "Blossom", family: .garden, sizeRange: 0.08 ... 0.9, pressureMin: 0.5)
    case .fern: Spec(name: "Fern", family: .forest, sizeRange: 0.15 ... 1.6, pressureMin: 0.5)
    case .grass: Spec(name: "Grass", family: .garden, sizeRange: 0.1 ... 1.2, pressureMin: 0.4)
    case .coral: Spec(name: "Coral", family: .sea, sizeRange: 0.1 ... 1.0, pressureMin: 0.4)
    case .crystal: Spec(name: "Crystals", family: .earth, sizeRange: 0.1 ... 1.2, pressureMin: 0.35)
    case .feather: Spec(name: "Feather", family: .wildlife, sizeRange: 0.15 ... 1.6, pressureMin: 0.5)
    case .cloud: Spec(name: "Cloud", family: .earth, sizeRange: 0.2 ... 2.4, pressureMin: 0.35)
    case .mushrooms: Spec(name: "Mushrooms", family: .forest, sizeRange: 0.1 ... 1.2, pressureMin: 0.5)
    case .kelp: Spec(name: "Kelp", family: .sea, sizeRange: 0.1 ... 1.2, pressureMin: 0.5)
    case .rope: Spec(name: "Rope", family: .craft, sizeRange: 0.04 ... 0.8, pressureMin: 0.6)
    case .chain: Spec(name: "Chain", family: .craft, sizeRange: 0.05 ... 0.9, pressureMin: 1)
    case .pearls: Spec(name: "Pearls", family: .craft, sizeRange: 0.04 ... 0.9, pressureMin: 0.45)
    case .ribbon: Spec(name: "Satin Ribbon", family: .craft, sizeRange: 0.05 ... 1.2, pressureMin: 0.4)
    case .helix: Spec(name: "Helix", family: .craft, sizeRange: 0.08 ... 1.2, pressureMin: 0.6)
    case .spring: Spec(name: "Spring", family: .craft, sizeRange: 0.06 ... 1.0, pressureMin: 0.5)
    case .neon: Spec(name: "Neon Tube", family: .craft, sizeRange: 0.03 ... 0.6, pressureMin: 1)
    case .lightning: Spec(name: "Lightning", family: .craft, sizeRange: 0.05 ... 1.0, pressureMin: 0.4)
    case .fairyLights: Spec(name: "Fairy Lights", family: .craft, sizeRange: 0.05 ... 0.8, pressureMin: 0.6)
    case .barbedWire: Spec(name: "Barbed Wire", family: .craft, sizeRange: 0.04 ... 0.7, pressureMin: 1)
    case .tentacle: Spec(name: "Tentacle", family: .craft, sizeRange: 0.1 ... 1.4, pressureMin: 0.4)
    case .bamboo: Spec(name: "Bamboo", family: .craft, sizeRange: 0.06 ... 0.9, pressureMin: 0.8)
    case .wisteria: Spec(name: "Wisteria", family: .garden, sizeRange: 0.1 ... 1.2, pressureMin: 0.5)
    case .garland: Spec(name: "Garland", family: .garden, sizeRange: 0.1 ... 1.2, pressureMin: 0.6)
    case .icicles: Spec(name: "Icicles", family: .earth, sizeRange: 0.1 ... 1.4, pressureMin: 0.4)
    case .braid: Spec(name: "Braid", family: .craft, sizeRange: 0.05 ... 0.9, pressureMin: 0.6)
    case .zipper: Spec(name: "Zipper", family: .craft, sizeRange: 0.08 ... 1.0, pressureMin: 1)
    case .dragonSpine: Spec(name: "Dragon Spine", family: .craft, sizeRange: 0.15 ... 1.6, pressureMin: 0.5)
    case .beads: Spec(name: "Beads", family: .craft, sizeRange: 0.04 ... 0.9, pressureMin: 0.5)
    case .sparkles: Spec(name: "Sparkles", family: .craft, sizeRange: 0.08 ... 1.2, pressureMin: 0.4)
    case .sunflowers: Spec(name: "Sunflowers", family: .garden, sizeRange: 0.1 ... 1.4, pressureMin: 0.5)
    case .cactus: Spec(name: "Cactus", family: .garden, sizeRange: 0.15 ... 1.6, pressureMin: 0.6)
    case .butterflies: Spec(name: "Butterflies", family: .wildlife, sizeRange: 0.1 ... 1.4, pressureMin: 0.5)
    case .lanterns: Spec(name: "Paper Lanterns", family: .craft, sizeRange: 0.08 ... 1.0, pressureMin: 0.6)
    case .wisp: Spec(name: "Wisp", family: .craft, sizeRange: 0.05 ... 1.0, pressureMin: 0.4)
    case .stainedGlass: Spec(name: "Stained Glass", family: .craft, sizeRange: 0.1 ... 1.4, pressureMin: 0.8)
    case .roses: Spec(name: "Climbing Roses", family: .garden, sizeRange: 0.1 ... 1.2, pressureMin: 0.5)
    case .lavender: Spec(name: "Lavender", family: .garden, sizeRange: 0.1 ... 1.2, pressureMin: 0.5)
    case .wildflowers: Spec(name: "Wildflowers", family: .garden, sizeRange: 0.1 ... 1.4, pressureMin: 0.5)
    case .morningGlory: Spec(name: "Morning Glory", family: .garden, sizeRange: 0.08 ... 1.0, pressureMin: 0.5)
    case .pine: Spec(name: "Pine Bough", family: .forest, sizeRange: 0.1 ... 1.4, pressureMin: 0.5)
    case .autumnLeaves: Spec(name: "Autumn Leaves", family: .forest, sizeRange: 0.1 ... 1.4, pressureMin: 0.5)
    case .moss: Spec(name: "Moss", family: .forest, sizeRange: 0.1 ... 1.6, pressureMin: 0.4)
    case .oak: Spec(name: "Oak Branch", family: .forest, sizeRange: 0.1 ... 1.2, pressureMin: 0.5)
    case .shells: Spec(name: "Seashells", family: .sea, sizeRange: 0.1 ... 1.2, pressureMin: 0.5)
    case .anemones: Spec(name: "Anemones", family: .sea, sizeRange: 0.1 ... 1.2, pressureMin: 0.5)
    case .jellyfish: Spec(name: "Jellyfish", family: .sea, sizeRange: 0.15 ... 1.6, pressureMin: 0.5)
    case .starfish: Spec(name: "Starfish", family: .sea, sizeRange: 0.1 ... 1.2, pressureMin: 0.5)
    case .beetles: Spec(name: "Jewel Beetles", family: .wildlife, sizeRange: 0.08 ... 1.0, pressureMin: 0.5)
    case .dragonflies: Spec(name: "Dragonflies", family: .wildlife, sizeRange: 0.1 ... 1.4, pressureMin: 0.5)
    case .snails: Spec(name: "Snails", family: .wildlife, sizeRange: 0.08 ... 1.0, pressureMin: 0.5)
    case .peacock: Spec(name: "Peacock Feathers", family: .wildlife, sizeRange: 0.15 ... 1.6, pressureMin: 0.5)
    case .pebbles: Spec(name: "River Pebbles", family: .earth, sizeRange: 0.08 ... 1.2, pressureMin: 0.4)
    case .railwayTrack: Spec(name: "Railway Track", family: .rides, sizeRange: 0.1 ... 1.6, pressureMin: 1)
    case .rollerCoaster: Spec(name: "Roller Coaster", family: .rides, sizeRange: 0.1 ... 1.6, pressureMin: 1)
    case .toyTrain: Spec(name: "Toy Train", family: .rides, sizeRange: 0.1 ... 1.4, pressureMin: 1)
    case .monorail: Spec(name: "Monorail", family: .rides, sizeRange: 0.1 ... 1.6, pressureMin: 1)
    case .marbleRun: Spec(name: "Marble Run", family: .rides, sizeRange: 0.08 ... 1.2, pressureMin: 1)
    case .waterSlide: Spec(name: "Water Slide", family: .rides, sizeRange: 0.1 ... 1.6, pressureMin: 1)
    case .suspensionBridge: Spec(name: "Suspension Bridge", family: .rides, sizeRange: 0.15 ... 2.0, pressureMin: 1)
    case .trussBridge: Spec(name: "Truss Bridge", family: .rides, sizeRange: 0.1 ... 1.6, pressureMin: 1)
    case .ropeBridge: Spec(name: "Rope Bridge", family: .rides, sizeRange: 0.1 ... 1.4, pressureMin: 1)
    case .boardwalk: Spec(name: "Boardwalk", family: .rides, sizeRange: 0.1 ... 1.6, pressureMin: 1)
    case .brickWall: Spec(name: "Brick Wall", family: .structure, sizeRange: 0.1 ... 2.0, pressureMin: 0.4)
    case .dryStoneWall: Spec(name: "Dry Stone Wall", family: .structure, sizeRange: 0.1 ... 2.0, pressureMin: 0.5)
    case .battlements: Spec(name: "Battlements", family: .structure, sizeRange: 0.15 ... 2.0, pressureMin: 0.8)
    case .greatWall: Spec(name: "Great Wall", family: .structure, sizeRange: 0.15 ... 2.0, pressureMin: 0.8)
    case .sandcastle: Spec(name: "Sandcastle", family: .structure, sizeRange: 0.1 ... 1.6, pressureMin: 0.6)
    case .hedgeMaze: Spec(name: "Hedge Maze", family: .structure, sizeRange: 0.15 ... 2.0, pressureMin: 0.8)
    case .brickTunnel: Spec(name: "Brick Tunnel", family: .structure, sizeRange: 0.2 ... 2.4, pressureMin: 0.8)
    case .aqueduct: Spec(name: "Roman Aqueduct", family: .structure, sizeRange: 0.15 ... 2.4, pressureMin: 0.8)
    case .stoneArchBridge: Spec(name: "Stone Arch Bridge", family: .structure, sizeRange: 0.15 ... 2.0, pressureMin: 0.8)
    case .basaltColumns: Spec(name: "Basalt Columns", family: .structure, sizeRange: 0.1 ... 2.0, pressureMin: 0.3)
    case .picketFence: Spec(name: "Picket Fence", family: .structure, sizeRange: 0.1 ... 1.6, pressureMin: 0.7)
    case .wroughtIron: Spec(name: "Wrought-Iron Railing", family: .structure, sizeRange: 0.1 ... 1.6, pressureMin: 0.8)
    case .streetLamps: Spec(name: "Street Lamps", family: .structure, sizeRange: 0.15 ... 2.0, pressureMin: 0.8)
    case .industrialPipes: Spec(name: "Industrial Pipes", family: .structure, sizeRange: 0.06 ... 1.2, pressureMin: 1)
    case .dominoRun: Spec(name: "Domino Run", family: .structure, sizeRange: 0.06 ... 1.0, pressureMin: 1)
    case .staircase: Spec(name: "Staircase", family: .structure, sizeRange: 0.1 ... 1.6, pressureMin: 1)
    case .buildingBricks: Spec(name: "Building Bricks", family: .structure, sizeRange: 0.06 ... 1.2, pressureMin: 1)
    case .voxelBlocks: Spec(name: "Voxel Blocks", family: .structure, sizeRange: 0.06 ... 1.2, pressureMin: 0.7)
    case .mosaic: Spec(name: "Mosaic Border", family: .structure, sizeRange: 0.08 ... 1.2, pressureMin: 0.8)
    case .treehouse: Spec(name: "Treehouse Walkway", family: .structure, sizeRange: 0.15 ... 2.0, pressureMin: 0.8)
    case .colonnade: Spec(name: "Colonnade", family: .architecture, sizeRange: 0.15 ... 2.0, pressureMin: 0.8)
    case .gothicTracery: Spec(name: "Gothic Tracery", family: .architecture, sizeRange: 0.15 ... 2.0, pressureMin: 0.8)
    case .toriiGates: Spec(name: "Torii Gates", family: .architecture, sizeRange: 0.15 ... 2.0, pressureMin: 0.8)
    case .pagodaEaves: Spec(name: "Pagoda Eaves", family: .architecture, sizeRange: 0.15 ... 2.0, pressureMin: 0.8)
    case .greenhouse: Spec(name: "Greenhouse", family: .architecture, sizeRange: 0.15 ... 2.0, pressureMin: 0.8)
    case .pergola: Spec(name: "Pergola", family: .architecture, sizeRange: 0.15 ... 2.0, pressureMin: 0.8)
    case .canalHouses: Spec(name: "Canal Houses", family: .architecture, sizeRange: 0.15 ... 2.0, pressureMin: 0.8)
    case .skyline: Spec(name: "Skyline", family: .architecture, sizeRange: 0.15 ... 2.0, pressureMin: 0.3)
    case .latticeTower: Spec(name: "Lattice Tower", family: .architecture, sizeRange: 0.15 ... 2.0, pressureMin: 0.8)
    case .stoneLanterns: Spec(name: "Stone Lanterns", family: .architecture, sizeRange: 0.15 ... 2.0, pressureMin: 0.8)
    case .weepingWillow: Spec(name: "Weeping Willow", family: .forest, sizeRange: 0.1 ... 1.4, pressureMin: 0.5)
    case .spiderWeb: Spec(name: "Spider Web", family: .forest, sizeRange: 0.1 ... 1.4, pressureMin: 0.5)
    case .bramble: Spec(name: "Bramble", family: .forest, sizeRange: 0.1 ... 1.4, pressureMin: 0.5)
    case .shelfFungus: Spec(name: "Shelf Fungus", family: .forest, sizeRange: 0.1 ... 1.4, pressureMin: 0.5)
    case .roots: Spec(name: "Roots", family: .forest, sizeRange: 0.1 ... 1.4, pressureMin: 0.5)
    case .ginkgo: Spec(name: "Ginkgo", family: .forest, sizeRange: 0.1 ... 1.4, pressureMin: 0.5)
    case .mapleKeys: Spec(name: "Maple Keys", family: .forest, sizeRange: 0.1 ... 1.4, pressureMin: 0.5)
    case .glowingFungi: Spec(name: "Glowing Fungi", family: .forest, sizeRange: 0.1 ... 1.4, pressureMin: 0.5)
    case .bonsai: Spec(name: "Bonsai Pine", family: .forest, sizeRange: 0.1 ... 1.4, pressureMin: 0.5)
    case .spanishMoss: Spec(name: "Spanish Moss", family: .forest, sizeRange: 0.1 ... 1.4, pressureMin: 0.5)
    case .dandelions: Spec(name: "Dandelion Clocks", family: .garden, sizeRange: 0.1 ... 1.4, pressureMin: 0.5)
    case .waterLilies: Spec(name: "Water Lilies", family: .garden, sizeRange: 0.1 ... 1.4, pressureMin: 0.5)
    case .venusFlytraps: Spec(name: "Venus Flytraps", family: .garden, sizeRange: 0.1 ... 1.4, pressureMin: 0.5)
    case .passionflower: Spec(name: "Passionflower", family: .garden, sizeRange: 0.1 ... 1.4, pressureMin: 0.5)
    case .tulips: Spec(name: "Tulips", family: .garden, sizeRange: 0.1 ... 1.4, pressureMin: 0.5)
    case .hydrangea: Spec(name: "Hydrangea", family: .garden, sizeRange: 0.1 ... 1.4, pressureMin: 0.5)
    case .bluebells: Spec(name: "Bluebells", family: .garden, sizeRange: 0.1 ... 1.4, pressureMin: 0.5)
    case .succulents: Spec(name: "Succulents", family: .garden, sizeRange: 0.1 ... 1.4, pressureMin: 0.5)
    case .pumpkinVine: Spec(name: "Pumpkin Vine", family: .garden, sizeRange: 0.1 ... 1.4, pressureMin: 0.5)
    case .fishSchool: Spec(name: "Fish School", family: .sea, sizeRange: 0.1 ... 1.4, pressureMin: 0.5)
    case .curlingWave: Spec(name: "Curling Wave", family: .sea, sizeRange: 0.15 ... 2.0, pressureMin: 0.5)
    case .bubbles: Spec(name: "Bubbles", family: .sea, sizeRange: 0.08 ... 1.4, pressureMin: 0.4)
    case .koi: Spec(name: "Koi", family: .sea, sizeRange: 0.1 ... 1.4, pressureMin: 0.5)
    case .mantaRays: Spec(name: "Manta Rays", family: .sea, sizeRange: 0.15 ... 1.8, pressureMin: 0.5)
    case .glowingPlankton: Spec(name: "Glowing Plankton", family: .sea, sizeRange: 0.1 ... 1.6, pressureMin: 0.4)
    case .seahorses: Spec(name: "Seahorses", family: .sea, sizeRange: 0.1 ... 1.4, pressureMin: 0.5)
    case .seaTurtles: Spec(name: "Sea Turtles", family: .sea, sizeRange: 0.15 ... 1.8, pressureMin: 0.5)
    case .shipwreck: Spec(name: "Shipwreck", family: .sea, sizeRange: 0.15 ... 2.0, pressureMin: 0.6)
    case .nautilus: Spec(name: "Nautilus", family: .sea, sizeRange: 0.1 ... 1.4, pressureMin: 0.5)
    case .aurora: Spec(name: "Aurora", family: .earth, sizeRange: 0.2 ... 2.4, pressureMin: 0.4)
    case .lavaFlow: Spec(name: "Lava Flow", family: .earth, sizeRange: 0.1 ... 1.6, pressureMin: 0.4)
    case .meteorShower: Spec(name: "Meteor Shower", family: .earth, sizeRange: 0.1 ... 1.6, pressureMin: 0.4)
    case .geodes: Spec(name: "Geodes", family: .earth, sizeRange: 0.1 ... 1.4, pressureMin: 0.5)
    case .snowflakes: Spec(name: "Snowflakes", family: .earth, sizeRange: 0.08 ... 1.4, pressureMin: 0.4)
    case .sunbeams: Spec(name: "Sunbeams", family: .earth, sizeRange: 0.2 ... 2.4, pressureMin: 0.4)
    case .canyonStrata: Spec(name: "Canyon Strata", family: .earth, sizeRange: 0.15 ... 2.0, pressureMin: 0.5)
    case .travertine: Spec(name: "Travertine Terraces", family: .earth, sizeRange: 0.15 ... 2.0, pressureMin: 0.6)
    case .frostFerns: Spec(name: "Frost Ferns", family: .earth, sizeRange: 0.1 ... 1.4, pressureMin: 0.5)
    case .rainbow: Spec(name: "Rainbow", family: .earth, sizeRange: 0.15 ... 2.4, pressureMin: 0.6)
    case .hoodoos: Spec(name: "Hoodoos", family: .earth, sizeRange: 0.1 ... 1.6, pressureMin: 0.5)
    case .murmuration: Spec(name: "Starling Murmuration", family: .wildlife, sizeRange: 0.15 ... 2.0, pressureMin: 0.4)
    case .fireflies: Spec(name: "Fireflies", family: .wildlife, sizeRange: 0.1 ... 1.6, pressureMin: 0.4)
    case .honeycomb: Spec(name: "Honeycomb", family: .wildlife, sizeRange: 0.1 ... 1.4, pressureMin: 0.6)
    case .hummingbirds: Spec(name: "Hummingbirds", family: .wildlife, sizeRange: 0.1 ... 1.4, pressureMin: 0.5)
    case .penguins: Spec(name: "Penguin March", family: .wildlife, sizeRange: 0.1 ... 1.4, pressureMin: 0.6)
    case .snakeScales: Spec(name: "Snake Scales", family: .wildlife, sizeRange: 0.08 ... 1.2, pressureMin: 0.5)
    case .birdNests: Spec(name: "Bird Nests", family: .wildlife, sizeRange: 0.1 ... 1.4, pressureMin: 0.5)
    case .candles: Spec(name: "Candles", family: .craft, sizeRange: 0.06 ... 1.0, pressureMin: 0.6)
    case .pixelTrail: Spec(name: "Pixel Trail", family: .craft, sizeRange: 0.06 ... 1.2, pressureMin: 0.5)
    case .fireworks: Spec(name: "Fireworks", family: .craft, sizeRange: 0.1 ... 1.6, pressureMin: 0.5)
    case .clockwork: Spec(name: "Clockwork Gears", family: .craft, sizeRange: 0.06 ... 1.2, pressureMin: 0.7)
    case .circuitTraces: Spec(name: "Circuit Traces", family: .craft, sizeRange: 0.06 ... 1.2, pressureMin: 0.8)
    case .origamiCranes: Spec(name: "Origami Cranes", family: .craft, sizeRange: 0.08 ... 1.2, pressureMin: 0.6)
    case .discoBalls: Spec(name: "Disco Balls", family: .craft, sizeRange: 0.08 ... 1.2, pressureMin: 0.5)
    case .pinwheels: Spec(name: "Pinwheels", family: .craft, sizeRange: 0.08 ... 1.2, pressureMin: 0.6)
    case .paperPlanes: Spec(name: "Paper Planes", family: .craft, sizeRange: 0.08 ... 1.2, pressureMin: 0.6)
    case .sushiConveyor: Spec(name: "Sushi Conveyor", family: .craft, sizeRange: 0.08 ... 1.2, pressureMin: 1)
    case .chocolateDrip: Spec(name: "Chocolate Drip", family: .craft, sizeRange: 0.05 ... 1.0, pressureMin: 0.5)
    case .cableKnit: Spec(name: "Cable Knit", family: .craft, sizeRange: 0.05 ... 1.0, pressureMin: 0.6)
    case .pianoKeys: Spec(name: "Piano Keys", family: .craft, sizeRange: 0.06 ... 1.2, pressureMin: 1)
    }
  }

  /// The growth sound's material (the kit pieces' vocabulary, `CueSynth`): one knock per `beatSpacing` brush sizes
  /// of stroke, a little tune as it grows.
  public var sound: CastlePiece.Sound {
    switch self {
    case .ivy, .blossom, .fern, .grass, .kelp, .wisteria, .garland: .leaves
    case .icicles: .snow
    case .braid, .zipper: .cloth
    case .dragonSpine: .armor
    case .beads: .glass
    case .sparkles, .wisp: .magic
    case .sunflowers: .leaves
    case .cactus: .earth
    case .butterflies, .lanterns: .cloth
    case .stainedGlass: .glass
    case .roses, .lavender, .wildflowers, .morningGlory, .pine, .autumnLeaves, .oak: .leaves
    case .moss, .pebbles: .earth
    case .shells, .anemones, .jellyfish, .starfish, .snails: .water
    case .beetles: .glass
    case .dragonflies, .peacock: .cloth
    case .bamboo: .wood
    case .coral, .tentacle: .water
    case .crystal, .pearls: .glass
    case .cloud: .snow
    case .mushrooms: .earth
    case .feather, .rope, .ribbon: .cloth
    case .chain, .spring, .barbedWire: .metal
    case .helix, .neon, .lightning, .fairyLights: .magic
    case .railwayTrack, .rollerCoaster, .monorail, .suspensionBridge, .trussBridge, .wroughtIron, .streetLamps, .industrialPipes, .latticeTower, .clockwork: .metal
    case .toyTrain, .ropeBridge, .boardwalk, .picketFence, .dominoRun, .staircase, .treehouse, .toriiGates, .pergola, .roots, .bonsai, .shipwreck, .birdNests, .pianoKeys: .wood
    case .marbleRun, .greenhouse, .skyline, .geodes, .discoBalls: .glass
    case .waterSlide, .waterLilies, .fishSchool, .curlingWave, .bubbles, .koi, .mantaRays, .seahorses, .seaTurtles, .nautilus, .travertine: .water
    case .brickWall, .brickTunnel, .canalHouses: .brick
    case .dryStoneWall, .battlements, .greatWall, .aqueduct, .stoneArchBridge, .basaltColumns, .colonnade, .gothicTracery, .stoneLanterns: .stone
    case .sandcastle, .canyonStrata, .hoodoos: .sand
    case .hedgeMaze, .weepingWillow, .bramble, .ginkgo, .mapleKeys, .spanishMoss, .venusFlytraps, .passionflower, .tulips, .hydrangea, .bluebells, .pumpkinVine: .leaves
    case .buildingBricks, .mosaic, .pagodaEaves: .tile
    case .voxelBlocks, .shelfFungus, .succulents, .lavaFlow, .honeycomb, .chocolateDrip: .earth
    case .spiderWeb, .glowingFungi, .dandelions, .glowingPlankton, .aurora, .meteorShower, .sunbeams, .rainbow, .fireflies, .candles, .pixelTrail, .fireworks, .circuitTraces: .magic
    case .snowflakes, .frostFerns, .penguins: .snow
    case .murmuration, .hummingbirds, .origamiCranes, .pinwheels, .paperPlanes, .sushiConveyor, .cableKnit: .cloth
    case .snakeScales: .armor
    }
  }

  /// Brush sizes of stroke per growth beat: about one per leaf, link, pearl, bulb or node.
  public var beatSpacing: Float {
    switch self {
    case .ivy: 0.62
    case .blossom: 0.85
    case .fern, .grass, .cloud: 1.0
    case .coral, .tentacle, .helix: 0.8
    case .crystal: 0.9
    case .feather, .ribbon: 1.5
    case .mushrooms: 0.8
    case .kelp: 0.7
    case .rope: 1.7
    case .chain: 0.68
    case .pearls: 1.05
    case .spring: 0.5
    case .neon: 2
    case .lightning: 0.55
    case .fairyLights: 1.1
    case .barbedWire: 1.4
    case .bamboo: 2.4
    case .wisteria: 1.0
    case .garland: 0.5
    case .icicles: 0.6
    case .braid: 1.2
    case .zipper: 0.4
    case .dragonSpine: 0.9
    case .beads: 1.0
    case .sparkles: 0.35
    case .sunflowers, .lanterns: 1.4
    case .cactus: 0.8
    case .butterflies: 0.9
    case .wisp: 0.4
    case .stainedGlass: 0.6
    case .roses, .wildflowers: 0.8
    case .lavender, .moss: 0.6
    case .morningGlory, .oak: 0.9
    case .pine: 0.5
    case .autumnLeaves, .beetles, .snails, .pebbles: 0.7
    case .shells, .anemones, .starfish: 0.9
    case .jellyfish, .dragonflies: 1.3
    case .peacock: 1.5
    case .railwayTrack, .waterSlide, .greatWall, .industrialPipes, .colonnade, .gothicTracery, .canalHouses, .bonsai, .curlingWave, .koi, .aurora, .meteorShower, .sunbeams, .origamiCranes, .discoBalls, .pinwheels, .paperPlanes: 1.0
    case .rollerCoaster, .suspensionBridge, .aqueduct, .stoneArchBridge, .toriiGates, .pagodaEaves, .spiderWeb, .hummingbirds, .birdNests, .fireworks: 1.2
    case .toyTrain, .mantaRays, .seaTurtles: 1.4
    case .monorail, .rainbow: 1.5
    case .marbleRun, .trussBridge, .battlements, .hedgeMaze, .greenhouse, .pergola, .skyline, .roots, .dandelions, .venusFlytraps, .tulips, .bluebells, .succulents, .canyonStrata, .candles, .clockwork, .cableKnit: 0.8
    case .ropeBridge, .boardwalk, .brickWall, .basaltColumns, .wroughtIron, .voxelBlocks, .glowingPlankton, .murmuration, .fireflies, .honeycomb: 0.5
    case .dryStoneWall, .brickTunnel, .buildingBricks, .treehouse, .latticeTower, .weepingWillow, .ginkgo, .mapleKeys, .spanishMoss, .bubbles, .shipwreck, .frostFerns, .circuitTraces, .chocolateDrip: 0.6
    case .sandcastle, .waterLilies, .passionflower, .hydrangea, .pumpkinVine, .seahorses, .nautilus, .geodes, .travertine, .hoodoos, .penguins: 0.9
    case .picketFence, .dominoRun, .staircase, .snakeScales, .pixelTrail: 0.4
    case .streetLamps: 2.0
    case .mosaic, .pianoKeys: 0.3
    case .stoneLanterns: 1.6
    case .bramble, .shelfFungus, .glowingFungi, .fishSchool, .lavaFlow, .snowflakes, .sushiConveyor: 0.7
    }
  }

  /// "PlumeIvy", "PlumeFairyLights": the descriptor name.
  public var brushName: String { "Plume" + rawValue.prefix(1).uppercased() + rawValue.dropFirst() }

  /// Icon path relative to Resources/Brushes.
  public var iconPath: String { "Craft/\(rawValue).png" }
}
