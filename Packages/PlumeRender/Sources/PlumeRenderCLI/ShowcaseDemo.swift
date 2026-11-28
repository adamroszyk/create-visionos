// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// `plume-render --showcase <out.tilt> <scene>`: a composed scene made of procedural pieces, as strokes a hand could
// have drawn: the store pictures and the sample sketches of each theme. `--showcase --list` names the scenes.
// Render with `plume-render --diorama out.tilt out.png`.

import BrushKit
import Foundation
import PlumeMath
import simd
import TiltFormat

/// Builds a sketch out of procedural pieces.
struct SceneBuilder {
  let catalog: BrushCatalog
  var doc = TiltDocument()
  var index: [String: Int32] = [:]
  var clock: UInt32 = 0
  var seed: Int32 = 1

  init() throws { catalog = try BrushCatalog.bundled() }

  mutating func add(_ id: String, _ points: [Vec3], _ color: SIMD3<Float>? = nil, size: Float = 0.8) {
    guard let piece = CastlePiece(rawValue: id) else {
      FileHandle.standardError.write(Data("unknown piece \(id)\n".utf8))
      return
    }
    if index[id] == nil {
      index[id] = Int32(doc.metadata.brushIndex.count)
      doc.metadata.brushIndex.append(catalog.plumeBrushes.first { $0.geometryConfig == .castle(piece) }?.guid)
    }
    let cps = points.map { p -> ControlPoint in
      clock += 11
      return ControlPoint(position: p, orientation: .identity, pressure: 1, timestampMs: clock)
    }
    var r = StrokeRecord(brushIndex: index[id]!, color: SIMD4(color ?? piece.spec.color, 1), brushSize: size,
                         controlPoints: cps)
    seed &+= 7
    r.seed = seed
    doc.sketch.strokes.append(r)
  }

  /// A polyline through `pts`, a knot every 0.1.
  static func line(_ pts: [Vec3], step: Float = 0.1) -> [Vec3] {
    var out: [Vec3] = [pts[0]]
    for (a, b) in zip(pts, pts.dropFirst()) {
      let n = max(1, Int((simd_distance(a, b) / step).rounded()))
      out += (1 ... n).map { a + (b - a) * (Float($0) / Float(n)) }
    }
    return out
  }

  /// A closed loop around `c`.
  static func loop(_ c: Vec3, _ rx: Float, _ rz: Float, wobble: Float = 0.06) -> [Vec3] {
    (0 ... 120).map { i in
      let a = Float(i) / 120 * 2 * .pi
      let w = 1 + wobble * sin(a * 5) + wobble * 0.5 * cos(a * 3)
      return c + Vec3(rx * cos(a) * w, 0, rz * sin(a) * w)
    }
  }

  /// Straight up from `p`.
  static func up(_ p: Vec3, _ h: Float) -> [Vec3] { line([p, p + Vec3(0, h, 0)]) }

  /// A short tap-drag at `p` heading along `dir` (one item facing that way).
  static func tap(_ p: Vec3, toward dir: Vec3 = Vec3(1, 0, 0)) -> [Vec3] {
    line([p, p + simd_normalize(dir) * 0.3], step: 0.05)
  }
}

let showcaseScenes = ["lift", "kingdom", "pirate", "space", "japan", "west", "winter", "candy", "egypt", "dino", "fairy", "city"]

func showcaseDemo(_ rest: [String]) throws {
  if rest == ["--list"] {
    print(showcaseScenes.joined(separator: "\n"))
    return
  }
  guard rest.count == 2 else { usage() }
  let output = URL(fileURLWithPath: rest[0])
  // `scene@0.4`: the scene as it stands 40 % of the way through drawing it (strokes in order, the last one cut
  // short): frames of a build time-lapse.
  let parts = rest[1].split(separator: "@")
  let sceneName = String(parts[0])
  let fraction = parts.count > 1 ? min(1, max(0, Float(parts[1]) ?? 1)) : 1
  var s = try SceneBuilder()
  typealias L = SceneBuilder
  let grass = SIMD3<Float>(0.45, 0.66, 0.34), stone = SIMD3<Float>(0.86, 0.81, 0.73)
  switch sceneName {
  case "lift":
    // Level pieces drawn with the hand rising along the stroke: they grow taller towards the end.
    func rising(_ a: Vec3, _ b: Vec3, rise: Float) -> [Vec3] {
      L.line([a, b]).enumerated().map { i, p in p + Vec3(0, rise * min(1, Float(i) / max(1, simd_distance(a, b) / 0.1)), 0) }
    }
    s.add("trees", rising(Vec3(-16, 0, -8), Vec3(16, 0, -8), rise: 8), SIMD3(0.33, 0.62, 0.3))
    s.add("wall", rising(Vec3(-16, 0, 0), Vec3(16, 0, 0), rise: 6))
    s.add("village", rising(Vec3(-16, 0, 8), Vec3(16, 0, 8), rise: 6), SIMD3(0.93, 0.88, 0.78))
    s.add("winterPines", rising(Vec3(-16, 0, 15), Vec3(16, 0, 15), rise: -2))
  case "kingdom":
    s.add("rampart", L.line([Vec3(-5, 0, 9), Vec3(-12, 0, 9), Vec3(-12, 0, -9), Vec3(12, 0, -9), Vec3(12, 0, 9), Vec3(5, 0, 9)]), stone)
    s.add("gatehouse", L.line([Vec3(-4.5, 0, 9), Vec3(4.5, 0, 9)]), stone)
    s.add("keep", L.up(Vec3(0, 0, -2), 10), stone)
    s.add("spire", L.up(Vec3(7, 0, -4), 13), stone)
    s.add("tower", L.up(Vec3(-7, 0, -4), 9), stone)
    s.add("village", L.line([Vec3(-22, 0, 2), Vec3(-19, 0, 10), Vec3(-13, 0, 16)]), SIMD3(0.93, 0.88, 0.78))
    s.add("road", L.line([Vec3(0, 0, 10.5), Vec3(1, 0, 16), Vec3(5, 0, 20)]), SIMD3(0.78, 0.74, 0.68))
    s.add("trees", L.line([Vec3(-20, 0, -8), Vec3(-10, 0, -16), Vec3(6, 0, -17), Vec3(18, 0, -11)]), SIMD3(0.33, 0.62, 0.3))
    s.add("knights", L.line([Vec3(-3, 0, 13), Vec3(3, 0, 13)]), SIMD3(0.2, 0.36, 0.82), size: 0.7)
    s.add("windmill", L.up(Vec3(18, 0, 3), 8), SIMD3(0.93, 0.89, 0.8))
    s.add("field", L.loop(Vec3(17, 0, 12), 4, 3), SIMD3(0.95, 0.8, 0.35))
    s.add("dragon", (0 ... 80).map { i in
      let t = Float(i) / 80
      return Vec3(-20 + 28 * t, 10 + 2 * sin(t * 5), 14 + 4 * t + 2 * cos(t * 4))
    }, SIMD3(0.75, 0.2, 0.18), size: 0.55)
  case "pirate":
    // A sea in front, a beach curving along it, the village and lighthouse behind.
    s.add("lake", L.loop(Vec3(0, -0.05, 12), 20, 9, wobble: 0.05), SIMD3(0.16, 0.5, 0.72))
    s.add("pirateBeach", L.line([Vec3(-18, 0, 4), Vec3(-8, 0, 5.5), Vec3(4, 0, 5), Vec3(17, 0, 3)]))
    s.add("piratePalms", L.line([Vec3(-15, 0, 0), Vec3(-6, 0, 1.5), Vec3(2, 0, 1)]))
    s.add("piratePalms", L.line([Vec3(9, 0, 0.5), Vec3(12, 0, -1)]))
    s.add("pirateShack", L.tap(Vec3(-10, 0, -4), toward: Vec3(0.2, 0, 1)), size: 1.0)
    s.add("pirateShack", L.tap(Vec3(-3, 0, -5), toward: Vec3(-0.2, 0, 1)), size: 1.0)
    s.add("pirateShack", L.tap(Vec3(4, 0, -4), toward: Vec3(-0.4, 0, 1)), size: 1.0)
    s.add("cliff", L.line([Vec3(8, 0, -9), Vec3(14, 0, -7), Vec3(19, 0, -2)]), SIMD3(0.5, 0.62, 0.36))
    s.add("pirateLighthouse", L.up(Vec3(15, 0, -4), 12))
    s.add("pirateDock", L.line([Vec3(-2, 0, 5), Vec3(-1, 0, 12)]))
    s.add("pirateShip", L.tap(Vec3(7, 0, 14), toward: Vec3(-1, 0, 0.15)), SIMD3(0.92, 0.88, 0.78), size: 1.2)
    s.add("pirateSkullRock", L.tap(Vec3(-12, 0, 15), toward: Vec3(0.3, 0, 1)), size: 1.1)
    s.add("pirateTreasure", L.tap(Vec3(-6, 0, 4.4), toward: Vec3(0, 0, 1)))
    s.add("pirateTreasure", L.tap(Vec3(10, 0, 3.5), toward: Vec3(-0.5, 0, 1)))
    s.add("piratePalms", L.line([Vec3(-16, 0, -10), Vec3(-6, 0, -12)]))
    s.add("pirateTreasure", L.tap(Vec3(1, 0, -10), toward: Vec3(0, 0, -1)))
  case "space":
    s.add("spaceGround", L.loop(.zero, 20, 16))
    s.add("spaceRocket", L.up(Vec3(8, 0, -5), 14))
    s.add("spaceHabitat", L.line([Vec3(-14, 0, -4), Vec3(-6, 0, -2), Vec3(0, 0, -6)]))
    s.add("spaceSolar", L.line([Vec3(-14, 0, 5), Vec3(-6, 0, 7)]))
    s.add("spaceDish", L.tap(Vec3(-2, 0, 6), toward: Vec3(0, 0, 1)), size: 1.0)
    s.add("spaceRover", L.tap(Vec3(4, 0, 8), toward: Vec3(1, 0, 0.5)))
    s.add("spaceAstronauts", L.line([Vec3(0, 0, 2), Vec3(3, 0, 3)]))
    s.add("spaceUFO", L.tap(Vec3(-10, 7, 12), toward: Vec3(1, 0, 0)))
  case "japan":
    s.add("japanPagoda", L.up(Vec3(-8, 0, -6), 12))
    s.add("lake", L.loop(Vec3(5, -0.05, 2), 7, 4.5), SIMD3(0.2, 0.52, 0.6))
    s.add("japanBridge", L.line([Vec3(1, 0.6, 2), Vec3(9, 0.6, 2)]))
    s.add("japanTorii", L.line([Vec3(-14, 0, 12), Vec3(-8, 0, 6), Vec3(-6, 0, 1)]))
    s.add("japanSakura", L.line([Vec3(-16, 0, -2), Vec3(-12, 0, 4)]))
    s.add("japanSakura", L.line([Vec3(10, 0, -8), Vec3(16, 0, -3)]))
    s.add("japanTeaHouse", L.tap(Vec3(10, 0, 10), toward: Vec3(-1, 0, -0.5)))
    s.add("japanLantern", L.line([Vec3(-3, 0, 8), Vec3(3, 0, 11)]))
    s.add("japanZenGarden", L.loop(Vec3(4, 0, -9), 4, 3))
    s.add("japanKoiPond", L.loop(Vec3(-12, 0, -10), 3.2, 2.4))
    s.add("japanSakura", L.line([Vec3(14, 0, 6), Vec3(16, 0, 12)]))
    s.add("japanLantern", L.line([Vec3(-6, 0, -2), Vec3(-2, 0, -6)]))
    s.add("road", L.line([Vec3(-4, 0, 16), Vec3(-2, 0, 11), Vec3(2, 0, 8)]), SIMD3(0.82, 0.8, 0.74))
    s.add("trees", L.line([Vec3(-18, 0, -14), Vec3(-6, 0, -16), Vec3(8, 0, -16), Vec3(18, 0, -12)]), SIMD3(0.36, 0.56, 0.3))
  case "west":
    s.add("westMesa", L.line([Vec3(-6, 0, 18), Vec3(6, 0, 19), Vec3(18, 0, 16)]))
    s.add("westRailroad", L.line([Vec3(-20, 0, -6), Vec3(0, 0, -7), Vec3(20, 0, -4)]))
    s.add("westTrain", L.line([Vec3(-10, 0, -6.6), Vec3(2, 0, -6.9)]))
    s.add("westStreet", L.line([Vec3(-12, 0, 2), Vec3(10, 0, 2)]))
    s.add("westWaterTower", L.up(Vec3(13, 0, -1), 8))
    s.add("westWindpump", L.up(Vec3(16, 0, 8), 8))
    s.add("westWagon", L.tap(Vec3(2, 0, 10), toward: Vec3(1, 0, 0)))
    s.add("westCactus", L.line([Vec3(-16, 0, -10), Vec3(-6, 0, -13), Vec3(8, 0, -12)]))
  case "winter":
    s.add("winterRink", L.loop(Vec3(4, 0, 4), 7, 5))
    s.add("winterCabin", L.tap(Vec3(-9, 0, -4), toward: Vec3(0, 0, 1)), size: 1.0)
    s.add("winterCabin", L.tap(Vec3(-2, 0, -8), toward: Vec3(0.4, 0, 1)), size: 1.0)
    s.add("winterTree", L.up(Vec3(-3, 0, 4), 8))
    s.add("winterPines", L.line([Vec3(-16, 0, -10), Vec3(-6, 0, -16), Vec3(10, 0, -14), Vec3(16, 0, -6)]))
    s.add("winterSnowman", L.line([Vec3(-12, 0, 6), Vec3(-8, 0, 9)]))
    s.add("winterIgloo", L.tap(Vec3(13, 0, 10), toward: Vec3(-1, 0, 0)))
    s.add("winterSled", L.tap(Vec3(8, 0, 14), toward: Vec3(-1, 0, 0.2)))
    s.add("winterLampPosts", L.line([Vec3(-6, 0, 12), Vec3(4, 0, 12)]))
  case "candy":
    s.add("candyChocolateRiver", L.line([Vec3(-18, 0, 6), Vec3(-6, 0, 2), Vec3(6, 0, 6), Vec3(18, 0, 2)]))
    s.add("candyGingerbread", L.tap(Vec3(-6, 0, -6), toward: Vec3(0, 0, 1)), size: 1.1)
    s.add("candyCupcakes", L.up(Vec3(8, 0, -6), 9))
    s.add("candyIceCream", L.up(Vec3(-14, 0, -4), 9))
    s.add("candyGumdrops", L.line([Vec3(-16, 0, -14), Vec3(0, 0, -16), Vec3(16, 0, -13)]))
    s.add("candyLollipops", L.line([Vec3(-4, 0, 12), Vec3(8, 0, 13)]))
    s.add("candyCaneFence", L.line([Vec3(-12, 0, -2), Vec3(-2, 0, -1)]))
    s.add("candyPeppermintPath", L.line([Vec3(-6, 0, -2), Vec3(-5, 0, 3), Vec3(-2, 0, 10)]))
    s.add("candyGingerbread", L.tap(Vec3(2, 0, -8), toward: Vec3(-0.3, 0, 1)), size: 0.9)
    s.add("candyLollipops", L.line([Vec3(10, 0, 9), Vec3(16, 0, 6)]))
    s.add("candyLollipops", L.line([Vec3(-16, 0, 10), Vec3(-10, 0, 12)]))
    s.add("candyGumdrops", L.line([Vec3(12, 0, -3), Vec3(16, 0, 0)]))
    s.add("candyCaneFence", L.line([Vec3(-2, 0, -12), Vec3(8, 0, -12)]))
  case "egypt":
    s.add("egyptDunes", L.line([Vec3(-20, 0, -16), Vec3(0, 0, -18), Vec3(20, 0, -15)]))
    s.add("egyptPyramid", L.up(Vec3(-6, 0, -9), 8), size: 0.9)
    s.add("egyptPyramid", L.up(Vec3(7, 0, -11), 5), size: 0.75)
    s.add("egyptSphinx", L.tap(Vec3(0, 0, 0), toward: Vec3(0, 0, 1)), size: 1.0)
    s.add("egyptObelisk", L.up(Vec3(-5, 0, 4), 7))
    s.add("egyptObelisk", L.up(Vec3(5, 0, 4), 7))
    s.add("egyptNile", L.line([Vec3(-20, 0, 12), Vec3(0, 0, 10), Vec3(20, 0, 13)]))
    s.add("egyptFelucca", L.tap(Vec3(6, 0, 11.5), toward: Vec3(-1, 0, 0)))
    s.add("egyptPalms", L.line([Vec3(-16, 0, 6), Vec3(-10, 0, 7)]))
    s.add("egyptTemple", L.line([Vec3(10, 0, 0), Vec3(18, 0, 2)]))
  case "dino":
    s.add("dinoVolcano", L.up(Vec3(-9, 0, -9), 8), size: 0.75)
    s.add("dinoTrex", L.tap(Vec3(4, 0, 4), toward: Vec3(-1, 0, 0.3)), size: 1.0)
    s.add("dinoSauropod", L.line([Vec3(10, 0, -4), Vec3(10, 4, -8)]))
    s.add("dinoTriceratops", L.line([Vec3(-10, 0, 8), Vec3(-4, 0, 10)]))
    s.add("dinoFerns", L.line([Vec3(-16, 0, 0), Vec3(-6, 0, 2), Vec3(14, 0, 8)]))
    s.add("dinoNest", L.tap(Vec3(0, 0, 12), toward: Vec3(0, 0, 1)))
    s.add("dinoPterodactyl", L.line([Vec3(-14, 10, 4), Vec3(0, 12, -2), Vec3(14, 11, 2)]))
  case "fairy":
    s.add("fairyWizardTower", L.up(Vec3(-7, 0, -6), 11))
    s.add("fairyStumpHouse", L.tap(Vec3(5, 0, -4), toward: Vec3(0, 0, 1)), size: 1.1)
    s.add("fairyToadstools", L.line([Vec3(-14, 0, 4), Vec3(-8, 0, 8)]))
    s.add("fairyStoneCircle", L.loop(Vec3(8, 0, 7), 4, 3))
    s.add("fairyPath", L.line([Vec3(-2, 0, 14), Vec3(-1, 0, 6), Vec3(3, 0, 0)]))
    s.add("fairyFlowers", L.line([Vec3(-14, 0, -4), Vec3(-12, 0, 2)]))
    s.add("fairyCrystals", L.tap(Vec3(12, 0, -6), toward: Vec3(0, 0, 1)), size: 1.0)
    s.add("fairyPortal", L.line([Vec3(-6, 0, 10), Vec3(-2, 0, 11)]))
    s.add("trees", L.line([Vec3(-16, 0, -10), Vec3(-2, 0, -13), Vec3(14, 0, -10)]), SIMD3(0.3, 0.55, 0.32))
    s.add("lake", L.loop(Vec3(0, -0.05, 2), 4.5, 3.2), SIMD3(0.25, 0.55, 0.62))
    s.add("fairyToadstools", L.line([Vec3(6, 0, 12), Vec3(12, 0, 13)]))
    s.add("fairyFlowers", L.line([Vec3(-6, 0, -2), Vec3(-3, 0, 6)]))
    s.add("fairyFlowers", L.line([Vec3(4, 0, -1), Vec3(7, 0, 3)]))
    s.add("fairyCrystals", L.tap(Vec3(-12, 0, 12), toward: Vec3(1, 0, 0)), size: 0.8)
    s.add("fairyStumpHouse", L.tap(Vec3(-12, 0, -2), toward: Vec3(1, 0, 0.5)), size: 0.9)
  case "city":
    s.add("cityStreet", L.line([Vec3(-20, 0, 2), Vec3(20, 0, 2)]))
    s.add("cityStreet", L.line([Vec3(2, 0, -18), Vec3(2, 0, 16)]))
    s.add("citySkyscraper", L.up(Vec3(-6, 0, -6), 18))
    s.add("citySkyscraper", L.up(Vec3(9, 0, -9), 14))
    s.add("citySkyscraper", L.up(Vec3(-12, 0, -12), 12))
    s.add("cityBrownstones", L.line([Vec3(-18, 0, 7), Vec3(-3, 0, 7)]))
    s.add("cityPark", L.tap(Vec3(10, 0, 10), toward: Vec3(0, 0, 1)), size: 1.2)
    s.add("cityCars", L.line([Vec3(-16, 0, 1.4), Vec3(-4, 0, 1.4)]))
    s.add("cityLamps", L.line([Vec3(-18, 0, 4.4), Vec3(-3, 0, 4.4)]))
    s.add("cityFoodTruck", L.tap(Vec3(7, 0, 4.5), toward: Vec3(1, 0, 0)))
  case "reef":
    s.add("pirateBeach", L.line([Vec3(-16, 0, 0), Vec3(0, 0, 2), Vec3(16, 0, 0)]), SIMD3(0.93, 0.86, 0.66))
    s.add("reefShipwreck", L.tap(Vec3(-6, 0, -4), toward: Vec3(1, 0, 0.3)), size: 1.1)
    s.add("reefCoral", L.line([Vec3(4, 0, -2), Vec3(12, 0, 2)]))
    s.add("reefKelp", L.up(Vec3(-12, 0, -6), 10))
    s.add("reefKelp", L.up(Vec3(10, 0, -8), 12))
    s.add("reefAnemones", L.line([Vec3(-4, 0, 6), Vec3(6, 0, 8)]))
    s.add("reefClam", L.tap(Vec3(0, 0, 4), toward: Vec3(0, 0, 1)))
    s.add("reefFish", L.line([Vec3(-14, 6, 6), Vec3(0, 8, 2), Vec3(14, 6, 4)]))
    s.add("reefJellyfish", L.line([Vec3(4, 10, -6), Vec3(12, 12, -2)]))
    s.add("reefSubmarine", L.line([Vec3(-14, 12, -4), Vec3(-2, 13, -8)]))
  default:
    usage()
  }
  if fraction < 1 {
    let total = s.doc.sketch.strokes.reduce(0) { $0 + $1.controlPoints.count }
    var budget = Int(Float(total) * fraction)
    var kept: [StrokeRecord] = []
    for var r in s.doc.sketch.strokes where budget > 0 {
      if r.controlPoints.count > budget { r.controlPoints = Array(r.controlPoints.prefix(max(1, budget))) }
      budget -= r.controlPoints.count
      kept.append(r)
    }
    s.doc.sketch.strokes = kept
  }
  s.doc.metadata.environmentPreset = EnvironmentCatalog.standardGuid
  try s.doc.write(to: output)
  print("wrote \(s.doc.sketch.strokes.count) strokes to \(output.path)")
}
