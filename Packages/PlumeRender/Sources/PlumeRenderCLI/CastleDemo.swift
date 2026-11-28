// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// `plume-render --castle out.tilt [--piece NAME]`: writes a sketch made with the Castle brushes, as strokes a hand
// could have drawn (a floating island with a walled castle, a village, knights...), or one piece on its own for its
// brush icon (`--white` paints every stroke white, for the icon glyphs: Tools/castle_icons.py). Render it like any
// sketch: `plume-render out.tilt out.png --yaw 30`, or `plume-render --diorama out.tilt out.png`.

import BrushKit
import Foundation
import PlumeMath
import simd
import TiltFormat

func castleDemo(_ rest: [String]) throws {
  var args = rest
  guard !args.isEmpty else { usage() }
  if args == ["--list"] {
    // Every procedural piece and its icon path (relative to Resources/Brushes), for Tools/castle_icons.py.
    for b in try BrushCatalog.bundled().plumeBrushes {
      if case .castle(let p) = b.geometryConfig { print(p.rawValue, b.iconPath ?? "", separator: "\t") }
    }
    return
  }
  let output = URL(fileURLWithPath: args.removeFirst())
  var only: CastlePiece?
  var theme: String?
  var white = false
  while !args.isEmpty {
    switch args.removeFirst() {
    case "--piece": only = CastlePiece(rawValue: args.isEmpty ? "" : args.removeFirst())
    case "--theme": theme = args.isEmpty ? "" : args.removeFirst()
    case "--white": white = true
    default: usage()
    }
  }
  let catalog = try BrushCatalog.bundled()
  var doc = TiltDocument()
  var index: [CastlePiece: Int32] = [:]
  var clock: UInt32 = 0
  // The full diorama floats above the scene's floor (a floating island), so the floor does not cut through it.
  var lift = Vec3.zero
  func add(_ piece: CastlePiece, _ points: [Vec3], _ color: SIMD3<Float>, size: Float = 0.8, seed: Int32 = 3) {
    if index[piece] == nil {
      let guid = catalog.plumeBrushes.first { $0.geometryConfig == .castle(piece) }?.guid
      index[piece] = Int32(doc.metadata.brushIndex.count)
      doc.metadata.brushIndex.append(guid)
    }
    let cps = points.map { p -> ControlPoint in
      clock += 11
      return ControlPoint(position: p + lift, orientation: .identity, pressure: 1, timestampMs: clock)
    }
    var r = StrokeRecord(brushIndex: index[piece]!, color: SIMD4(white ? SIMD3(repeating: 1) : color, 1), brushSize: size, controlPoints: cps)
    r.seed = seed
    doc.sketch.strokes.append(r)
  }
  func line(_ pts: [Vec3], step: Float = 0.1) -> [Vec3] {
    var out: [Vec3] = [pts[0]]
    for (a, b) in zip(pts, pts.dropFirst()) {
      let n = max(1, Int((simd_distance(a, b) / step).rounded()))
      out += (1 ... n).map { a + (b - a) * (Float($0) / Float(n)) }
    }
    return out
  }
  func loop(_ c: Vec3, _ rx: Float, _ rz: Float, wobble: Float = 0) -> [Vec3] {
    (0 ... 120).map { i in
      let a = Float(i) / 120 * 2 * .pi
      let w = 1 + wobble * sin(a * 5) + wobble * 0.5 * cos(a * 3)
      return c + Vec3(rx * cos(a) * w, 0, rz * sin(a) * w)
    }
  }
  let stone = SIMD3<Float>(0.86, 0.81, 0.73), grass = SIMD3<Float>(0.45, 0.66, 0.34)

  if let piece = only {
    // One piece, drawn the way its gesture hint says.
    // Pieces drawn in the air hang below the stroke: lift them clear of the scene's floor.
    lift = Vec3(0, ["bridge": 3.4, "roof": 1.6, "island": 9, "dragon": 1.5][piece.rawValue] ?? 0, 0)
    switch piece {
    case .wall, .brickWall, .rampart:
      add(piece, line([Vec3(-6, 0, 0), Vec3(0, 0, 0), Vec3(0, 0, 6)]), piece == .brickWall ? SIMD3(0.74, 0.4, 0.3) : stone)
    case .tower, .spire, .keep: add(piece, line([.zero, Vec3(0, piece == .keep ? 7 : 8, 0)]), stone)
    case .banner: add(piece, line([.zero, Vec3(0, 6, 0)]), SIMD3(0.85, 0.15, 0.2))
    case .gatehouse: add(piece, line([Vec3(-4, 0, 0), Vec3(4, 0, 0)]), stone)
    case .bridge: add(piece, line([Vec3(-7, 0, 0), Vec3(7, 0, 0)]), stone)
    case .stairs: add(piece, line([.zero, Vec3(0, 3, -4)]), stone)
    case .ladder: add(piece, line([.zero, Vec3(0, 5, -1.2)]), SIMD3(0.6, 0.4, 0.22))
    case .roof: add(piece, line([Vec3(-3, 0, 0), Vec3(3, 0, 0)]), SIMD3(0.78, 0.3, 0.22))
    case .village: add(piece, line([Vec3(-7, 0, 0), Vec3(7, 0, 2)]), SIMD3(0.93, 0.88, 0.78))
    case .knights: add(piece, line([Vec3(-2.5, 0, 0), Vec3(2.5, 0, 0)]), SIMD3(0.2, 0.36, 0.82), size: 1)
    case .island: add(piece, loop(.zero, 8, 7, wobble: 0.08), grass)
    case .trees: add(piece, line([Vec3(-5, 0, 0), Vec3(5, 0, 1)]), SIMD3(0.33, 0.62, 0.3))
    case .windmill: add(piece, line([.zero, Vec3(0, 7, 0)]), SIMD3(0.93, 0.89, 0.8))
    case .chapel: add(piece, line([.zero, Vec3(0, 9, 0)]), stone)
    case .well: add(piece, [.zero], stone)
    case .tents: add(piece, line([Vec3(-4, 0, 0), Vec3(4, 0, 1)]), SIMD3(0.82, 0.18, 0.2))
    case .market: add(piece, line([Vec3(-4, 0, 0), Vec3(4, 0, 0)]), SIMD3(0.2, 0.45, 0.8))
    case .palisade: add(piece, line([Vec3(-4, 0, 0), Vec3(0, 0, 1), Vec3(4, 0, 0)]), SIMD3(0.62, 0.44, 0.28))
    case .road: add(piece, line([Vec3(-5, 0, 0), Vec3(0, 0, 1.5), Vec3(5, 0, 0)]), SIMD3(0.75, 0.72, 0.68))
    case .river: add(piece, line([Vec3(-6, 0, 0), Vec3(-2, 0, 2), Vec3(2, 0, -1), Vec3(6, 0, 1)]), SIMD3(0.3, 0.55, 0.85))
    case .cart: add(piece, line([Vec3(-0.5, 0, 0), Vec3(0.5, 0, 0)], step: 0.05), SIMD3(0.92, 0.88, 0.78), size: 1)
    case .catapult: add(piece, [.zero], SIMD3(0.55, 0.52, 0.5), size: 1)
    case .cavalry: add(piece, line([Vec3(-2, 0, 0), Vec3(2, 0, 0)]), SIMD3(0.2, 0.36, 0.82), size: 1)
    case .dragon:
      add(piece, (0 ... 80).map { i in
        let t = Float(i) / 80
        return Vec3(-7 + 14 * t, 2 + 2.5 * sin(t * 5), 2 * cos(t * 4))
      }, SIMD3(0.25, 0.55, 0.3))
    case .cliff: add(piece, line([Vec3(-5, 0, 0), Vec3(5, 0, 1)]), SIMD3(0.45, 0.68, 0.33))
    case .field: add(piece, loop(.zero, 5, 4, wobble: 0.05), SIMD3(0.95, 0.8, 0.35))
    default: add(piece, kitGesture(piece.spec.gesture, at: .zero), piece.spec.color)
    }
  } else if let theme {
    // A theme's pieces side by side along +x, each drawn the way its gesture says (a contact sheet).
    var x: Float = 0
    for spec in KitRegistry.pieces(in: KitThemeID(theme)) {
      let w = kitWidth(spec.gesture)
      if case .air = spec.gesture { lift = Vec3(0, 2, 0) } else { lift = .zero }
      add(spec.piece, kitGesture(spec.gesture, at: Vec3(x + w / 2, 0, 0)), spec.color)
      x += w + 3
    }
    lift = .zero
  } else {
    lift = Vec3(0, 8, 0)
    add(.island, loop(Vec3(0, -0.05, 2), 27, 24, wobble: 0.06), grass)
    add(.rampart, line([Vec3(-6.5, 0, 10), Vec3(-14, 0, 10), Vec3(-14, 0, -10), Vec3(14, 0, -10), Vec3(14, 0, 10),
                        Vec3(6.5, 0, 10)]), stone)
    add(.gatehouse, line([Vec3(-5, 0, 10), Vec3(5, 0, 10)]), stone)
    add(.keep, line([Vec3(0, 0, -3), Vec3(0, 10, -3)]), stone, seed: 5)
    add(.tower, line([Vec3(-8, 0, -4), Vec3(-8, 9, -4)]), stone, seed: 2)
    add(.spire, line([Vec3(8, 0, -5), Vec3(8, 13, -5)]), stone, seed: 4)
    add(.stairs, line([Vec3(-10, 0, -5), Vec3(-10, 2.6, -8.7)]), stone)
    add(.ladder, line([Vec3(16.4, 0, 1), Vec3(14.9, 2.7, 1)]), SIMD3(0.6, 0.4, 0.22))
    add(.banner, line([Vec3(7.5, 0, 13.5), Vec3(7.5, 7, 13.5)]), SIMD3(0.85, 0.15, 0.2))
    add(.knights, line([Vec3(-4, 0, 14.5), Vec3(4, 0, 14.5)]), SIMD3(0.2, 0.36, 0.82), size: 0.75)
    add(.village, line([Vec3(-23, 0, 2), Vec3(-21, 0, 10), Vec3(-15, 0, 17)]), SIMD3(0.93, 0.88, 0.78), seed: 8)
    add(.brickWall, line([Vec3(16, 0, 9.6), Vec3(23, 0, 9.6)]), SIMD3(0.74, 0.4, 0.3))
    add(.brickWall, line([Vec3(16, 0, 12.4), Vec3(23, 0, 12.4)]), SIMD3(0.74, 0.4, 0.3), seed: 9)
    add(.roof, line([Vec3(15.6, 3.8, 11), Vec3(23.4, 3.8, 11)]), SIMD3(0.78, 0.3, 0.22))
    add(.trees, line([Vec3(-22, 0, -8), Vec3(-12, 0, -17), Vec3(4, 0, -18), Vec3(20, 0, -12)]), SIMD3(0.33, 0.62, 0.3))
    add(.trees, line([Vec3(9, 0, 18), Vec3(18, 0, 17)]), SIMD3(0.4, 0.66, 0.3), seed: 11)
    add(.bridge, line([Vec3(25, 0, -3), Vec3(33, 0, -5), Vec3(42, 0, -11)]), stone)
    add(.road, line([Vec3(0, 0, 11.5), Vec3(0.5, 0, 17), Vec3(3, 0, 21), Vec3(8, 0, 24)]), SIMD3(0.78, 0.74, 0.68))
    add(.tents, line([Vec3(-13, 0, 19), Vec3(-6, 0, 22)]), SIMD3(0.82, 0.18, 0.2), seed: 6)
    add(.cavalry, line([Vec3(10, 0, 21), Vec3(15, 0, 19)]), SIMD3(0.2, 0.36, 0.82), size: 0.75)
    add(.well, [Vec3(-11, 0, 13)], stone)
    add(.windmill, line([Vec3(20, 0, 0), Vec3(20, 8, 0)]), SIMD3(0.93, 0.89, 0.8))
    add(.cliff, line([Vec3(-9, 0, -20.5), Vec3(0, 0, -21.5), Vec3(9, 0, -20.5)]), grass)
    add(.dragon, (0 ... 80).map { i in
      let t = Float(i) / 80
      return Vec3(-26 + 30 * t, 15 + 3 * sin(t * 5), 8 - 14 * t + 3 * cos(t * 4))
    }, SIMD3(0.75, 0.2, 0.18), size: 0.9)
  }
  doc.metadata.environmentPreset = EnvironmentCatalog.standardGuid
  try doc.write(to: output)
  print("wrote \(doc.sketch.strokes.count) castle strokes to \(output.path)")
}

/// The sample stroke for a gesture, in canvas units (the demo's module is 0.8).
func kitGesture(_ g: KitGesture, at c: Vec3) -> [Vec3] {
  let u: Float = 0.8
  func line(_ a: Vec3, _ b: Vec3) -> [Vec3] {
    let n = max(2, Int(simd_distance(a, b) / 0.1))
    return (0 ... n).map { a + (b - a) * (Float($0) / Float(n)) }
  }
  switch g {
  case .run(let l): return line(c - Vec3(l * u * 1.2, 0, 0), c + Vec3(l * u * 1.2, 0, 0.8))
  case .air(let l): return line(c - Vec3(l * u / 2, 0, 0), c + Vec3(l * u / 2, 0.5, 0))
  case .point: return [c]
  case .up(let h): return line(c, c + Vec3(0, h * u * 1.4, 0))
  case .ramp(let h, let f): return line(c, c + Vec3(0, h * u, -f * u))
  case .loop(let rx, let rz):
    return (0 ... 120).map { i in
      let a = Float(i) / 120 * 2 * .pi
      return c + Vec3(rx * u * 1.5 * cos(a), 0, rz * u * 1.5 * sin(a))
    }
  }
}

/// How much room a gesture's sample takes along x.
func kitWidth(_ g: KitGesture) -> Float {
  let u: Float = 0.8
  switch g {
  case .run(let l): return l * u * 2.4
  case .air(let l): return l * u
  case .point: return 4
  case .up: return 5
  case .ramp(_, let f): return max(4, f * u)
  case .loop(let rx, _): return rx * u * 3
  }
}
