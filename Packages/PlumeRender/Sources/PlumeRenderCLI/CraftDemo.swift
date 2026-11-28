// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// `plume-render --craft out.tilt [--kind NAME] [--white]`: a sketch made with the procedural stroke brushes
// (`CraftKind`), each drawn the way a hand would (a climbing ivy, a frond swept sideways, a rope sagging between two
// points), all of them in a grid or one on its own (`--white` for the icon glyphs: Tools/castle_icons.py --craft).
// `--craft --list` prints every kind and its icon path. Render it like any sketch:
// `plume-render --diorama out.tilt out.png --no-scene`.

import BrushKit
import Foundation
import PlumeMath
import simd
import TiltFormat

func craftDemo(_ rest: [String]) throws {
  var args = rest
  guard !args.isEmpty else { usage() }
  let catalog = try BrushCatalog.bundled()
  if args == ["--list"] {
    for b in catalog.plumeBrushes {
      if let k = b.craftKind { print(k.rawValue, b.iconPath ?? "", separator: "\t") }
    }
    return
  }
  let output = URL(fileURLWithPath: args.removeFirst())
  var only: CraftKind?
  var white = false
  while !args.isEmpty {
    switch args.removeFirst() {
    case "--kind": only = CraftKind(rawValue: args.isEmpty ? "" : args.removeFirst())
    case "--white": white = true
    default: usage()
    }
  }
  var doc = TiltDocument()
  var index: [CraftKind: Int32] = [:]
  var clock: UInt32 = 0
  func add(_ kind: CraftKind, _ points: [Vec3], _ color: SIMD3<Float>, size: Float, seed: Int32 = 7,
           roll: (Float) -> Float = { _ in 0 }, pressure: (Float) -> Float = { _ in 1 }) {
    if index[kind] == nil {
      index[kind] = Int32(doc.metadata.brushIndex.count)
      doc.metadata.brushIndex.append(catalog.plumeBrushes.first { $0.craftKind == kind }?.guid)
    }
    let cps = points.enumerated().map { i, p -> ControlPoint in
      clock += 11
      let t = Float(i) / Float(max(points.count - 1, 1))
      let next = points[min(i + 1, points.count - 1)], prev = points[max(i - 1, 0)]
      let fwd = simd_length(next - prev) > 1e-6 ? simd_normalize(next - prev) : Vec3(0, 0, 1)
      let q = simd_quatf(angle: roll(t), axis: fwd) * Quat.lookRotation(forward: fwd, up: Vec3(0, 1, 0))
      return ControlPoint(position: p, orientation: q, pressure: pressure(t), timestampMs: clock)
    }
    var r = StrokeRecord(brushIndex: index[kind]!, color: SIMD4(white ? SIMD3(repeating: 1) : color, 1),
                         brushSize: size, controlPoints: cps)
    r.seed = seed
    doc.sketch.strokes.append(r)
  }
  func curve(_ n: Int = 60, _ f: (Float) -> Vec3) -> [Vec3] { (0 ... n).map { f(Float($0) / Float(n)) } }

  /// Each kind drawn at `o` the way its brush is meant to be used, about 8 units across.
  func draw(_ kind: CraftKind, at o: Vec3) {
    let c = CraftKind.demoColor(kind)
    switch kind {
    case .ivy:
      add(kind, curve { t in o + Vec3(-3 + 6 * t, 4 * t + 1.2 * sin(t * 6), 0.8 * sin(t * 4)) }, c, size: 0.6)
    case .blossom:
      add(kind, curve { t in o + Vec3(-3.5 + 7 * t, 2 + 2 * t - 1.6 * t * t + 0.4 * sin(t * 9), 0.5 * cos(t * 5)) }, c,
          size: 0.7)
    case .fern:
      add(kind, curve { t in o + Vec3(-3 + 6 * t, 1 + 4 * t - 2.4 * t * t, 0) }, c, size: 1.1)
    case .grass, .mushrooms, .crystal:
      add(kind, curve { t in o + Vec3(-3.5 + 7 * t, 0, 1.2 * sin(t * 4)) }, c, size: kind == .grass ? 0.8 : 0.9)
    case .coral:
      add(kind, curve { t in o + Vec3(-2.5 + 5 * t, 0.4 + 2.5 * t, 0.6 * sin(t * 5)) }, c, size: 0.8)
    case .feather:
      add(kind, curve { t in o + Vec3(-3.2 + 6.4 * t, 2.5 + 1.4 * sin(t * 2.8), 0.4 * t) }, c, size: 1.3,
          roll: { _ in 0.25 })
    case .cloud:
      add(kind, curve { t in o + Vec3(-3 + 6 * t, 3 + 0.5 * sin(t * 7), 0.6 * cos(t * 4)) }, c, size: 1.6,
          pressure: { t in 0.6 + 0.4 * sin(.pi * t) })
    case .kelp:
      add(kind, curve { t in o + Vec3(-0.8 + 1.6 * sin(t * 4), 6 * t, 0.6 * cos(t * 3)) }, c, size: 0.8)
    case .rope:
      add(kind, curve { t in o + Vec3(-3.5 + 7 * t, 3.5 - 2.5 * sin(.pi * t), 0) }, c, size: 0.45)
    case .chain:
      add(kind, curve { t in o + Vec3(-3.5 + 7 * t, 3.5 - 2.2 * sin(.pi * t), 0) }, c, size: 0.55)
    case .pearls:
      add(kind, curve { t in o + Vec3(-3.4 + 6.8 * t, 3.5 - 2.4 * sin(.pi * t), 0.5 * sin(t * 6)) }, c, size: 0.42,
          pressure: { t in 0.55 + 0.45 * sin(.pi * t) })
    case .ribbon:
      add(kind, curve(90) { t in o + Vec3(-3.5 + 7 * t, 2.5 + 1.2 * sin(t * 7), 0.8 * cos(t * 7)) }, c, size: 0.8,
          roll: { t in t * 5.5 })
    case .helix:
      add(kind, curve { t in o + Vec3(-3.5 + 7 * t, 2.5 + 0.8 * sin(t * 3), 0) }, c, size: 0.9)
    case .spring:
      add(kind, curve { t in o + Vec3(-3.5 + 7 * t, 2.5 + 0.6 * sin(t * 4), 0) }, c, size: 0.7,
          pressure: { t in 0.5 + 0.5 * sin(t * 2 * .pi) })
    case .neon:
      add(kind, curve(120) { t in
        let a = t * 2 * .pi * 1.15
        return o + Vec3(-3 + 6 * t, 2.5 + 1.6 * sin(a), 0.4 * cos(a))
      }, c, size: 0.25)
    case .lightning:
      add(kind, curve { t in o + Vec3(-1 + 1.5 * t, 6.5 - 6 * t, 0.3 * sin(t * 4)) }, c, size: 0.6)
    case .fairyLights:
      add(kind, curve { t in o + Vec3(-3.5 + 7 * t, 4 - 2 * sin(.pi * t), 0) }, c, size: 0.55)
    case .barbedWire:
      add(kind, curve { t in o + Vec3(-3.5 + 7 * t, 2 + 0.3 * sin(t * 3), 0) }, c, size: 0.5)
    case .tentacle:
      add(kind, curve { t in o + Vec3(-3 + 5 * t, 0.6 + 3 * t + 0.8 * sin(t * 5), 0.6 * sin(t * 3)) }, c, size: 1.2,
          roll: { _ in .pi })
    case .bamboo:
      add(kind, curve { t in o + Vec3(-0.6 + 1.2 * t, 7 * t, 0.2 * t) }, c, size: 0.55)
    case .wisteria:
      add(kind, curve { t in o + Vec3(-3.5 + 7 * t, 5.5 + 0.5 * sin(t * 6), 0.5 * cos(t * 4)) }, c, size: 0.8)
    case .garland:
      add(kind, curve { t in o + Vec3(-3.5 + 7 * t, 4.5 - 2.2 * sin(.pi * t), 0) }, c, size: 0.8)
    case .icicles:
      add(kind, curve { t in o + Vec3(-3.5 + 7 * t, 5 + 0.2 * sin(t * 3), 0) }, c, size: 0.9)
    case .braid:
      add(kind, curve { t in o + Vec3(-3.5 + 7 * t, 3.5 - 2.2 * sin(.pi * t), 0) }, c, size: 0.6)
    case .zipper:
      add(kind, curve { t in o + Vec3(-3.5 + 7 * t, 2.5 + 0.8 * sin(t * 3), 0) }, c, size: 0.7)
    case .dragonSpine:
      add(kind, curve(90) { t in o + Vec3(-3.5 + 7 * t, 2 + 1.2 * sin(t * 7), 1.2 * cos(t * 5)) }, c, size: 1.3)
    case .beads:
      add(kind, curve { t in o + Vec3(-3.4 + 6.8 * t, 3.5 - 2.4 * sin(.pi * t), 0.4 * sin(t * 6)) }, c, size: 0.5)
    case .sparkles:
      add(kind, curve { t in o + Vec3(-3.5 + 7 * t, 2.5 + 1.5 * sin(t * 6), 0.8 * cos(t * 5)) }, c, size: 0.7)
    case .sunflowers:
      add(kind, curve { t in o + Vec3(-3.5 + 7 * t, 0, 0.8 * sin(t * 3)) }, c, size: 1.0, roll: { _ in -.pi / 2 })
    case .cactus:
      add(kind, curve { t in o + Vec3(0.2 * sin(t * 2), 6.5 * t, 0.1 * t) }, c, size: 1.0)
    case .butterflies:
      add(kind, curve { t in o + Vec3(-3.5 + 7 * t, 2.5 + 1.4 * sin(t * 5), 0.8 * cos(t * 4)) }, c, size: 1.0)
    case .lanterns:
      add(kind, curve { t in o + Vec3(-3.5 + 7 * t, 5 - 1.6 * sin(.pi * t), 0) }, c, size: 0.8)
    case .wisp:
      add(kind, curve(90) { t in o + Vec3(-3.5 + 7 * t, 2.5 + 1.5 * sin(t * 6), 1.2 * cos(t * 5)) }, c, size: 0.6)
    case .stainedGlass:
      add(kind, curve { t in o + Vec3(-3.5 + 7 * t, 2.5 + 1.2 * sin(t * 4), 0.5 * cos(t * 3)) }, c, size: 1.2,
          roll: { t in 0.3 + t * 1.2 })
    case .roses, .morningGlory:
      add(kind, curve(80) { t in o + Vec3(-2.5 + 5 * t + 0.6 * sin(t * 9), 0.3 + 5.5 * t, 0.8 * cos(t * 7)) }, c,
          size: 0.75)
    case .lavender, .wildflowers, .moss, .shells, .anemones, .starfish, .pebbles, .snails:
      add(kind, curve { t in o + Vec3(-3.5 + 7 * t, 0, 1.2 * sin(t * 4)) }, c, size: kind == .moss ? 1.1 : 0.85,
          pressure: { t in 0.6 + 0.4 * sin(.pi * t) })
    case .pine, .oak:
      add(kind, curve { t in o + Vec3(-3.5 + 7 * t, 1.5 + 3 * t - 1.8 * t * t, 0.5 * sin(t * 4)) }, c, size: 0.9)
    case .autumnLeaves:
      add(kind, curve(90) { t in o + Vec3(-2.5 + 5 * t + 0.9 * sin(t * 8), 6 - 5 * t, 1.0 * cos(t * 8)) }, c, size: 0.9)
    case .jellyfish:
      add(kind, curve { t in o + Vec3(-3 + 6 * t, 4.5 + 0.8 * sin(t * 5), 0.6 * cos(t * 3)) }, c, size: 1.3)
    case .beetles, .dragonflies:
      add(kind, curve { t in o + Vec3(-3.5 + 7 * t, 2.5 + 1.4 * sin(t * 5), 0.8 * cos(t * 4)) }, c, size: 0.9)
    case .peacock:
      add(kind, curve { t in o + Vec3(-3.2 + 6.4 * t, 2.5 + 1.4 * sin(t * 2.8), 0.4 * t) }, c, size: 1.3,
          roll: { _ in 0.25 })
    default:
      // The fifth wave: each batch describes its own demo strokes (CraftDemo+<Batch>.swift).
      let d = CraftKind.demoStroke(kind)
      add(kind, d.points.map { o + $0 }, d.color, size: d.size, roll: d.roll, pressure: d.pressure)
    }
  }

  if let kind = only {
    draw(kind, at: .zero)
  } else {
    // A grid, six to a row, rows going back.
    for (i, kind) in CraftKind.allCases.enumerated() {
      draw(kind, at: Vec3(Float(i % 6) * 9.5 - 23.75, 0, -Float(i / 6) * 9))
    }
  }
  try doc.write(to: output)
}

extension CraftKind {
  /// The colour a kind is shown in: its natural one.
  static func demoColor(_ k: CraftKind) -> SIMD3<Float> {
    switch k {
    case .ivy: SIMD3(0.28, 0.58, 0.24)
    case .blossom: SIMD3(0.96, 0.52, 0.68)
    case .fern: SIMD3(0.36, 0.66, 0.28)
    case .grass: SIMD3(0.44, 0.7, 0.28)
    case .coral: SIMD3(0.98, 0.45, 0.4)
    case .crystal: SIMD3(0.58, 0.42, 0.98)
    case .feather: SIMD3(0.22, 0.42, 0.86)
    case .cloud: SIMD3(0.96, 0.96, 1)
    case .mushrooms: SIMD3(0.86, 0.2, 0.14)
    case .kelp: SIMD3(0.56, 0.55, 0.2)
    case .rope: SIMD3(0.8, 0.66, 0.46)
    case .chain: SIMD3(0.96, 0.76, 0.36)
    case .pearls: SIMD3(0.96, 0.93, 0.88)
    case .ribbon: SIMD3(0.86, 0.1, 0.22)
    case .helix: SIMD3(0.26, 0.56, 0.96)
    case .spring: SIMD3(0.8, 0.82, 0.86)
    case .neon: SIMD3(1, 0.22, 0.62)
    case .lightning: SIMD3(0.5, 0.7, 1)
    case .fairyLights: SIMD3(0.96, 0.96, 0.96)
    case .barbedWire: SIMD3(0.6, 0.6, 0.62)
    case .tentacle: SIMD3(0.62, 0.26, 0.56)
    case .bamboo: SIMD3(0.56, 0.7, 0.3)
    case .wisteria: SIMD3(0.62, 0.48, 0.92)
    case .garland: SIMD3(0.96, 0.62, 0.42)
    case .icicles: SIMD3(0.7, 0.86, 1)
    case .braid: SIMD3(0.86, 0.66, 0.3)
    case .zipper: SIMD3(0.16, 0.32, 0.6)
    case .dragonSpine: SIMD3(0.24, 0.52, 0.34)
    case .beads: SIMD3(0.2, 0.62, 0.86)
    case .sparkles: SIMD3(0.96, 0.96, 0.96)
    case .sunflowers: SIMD3(1, 0.8, 0.12)
    case .cactus: SIMD3(0.3, 0.55, 0.32)
    case .butterflies: SIMD3(0.98, 0.55, 0.1)
    case .lanterns: SIMD3(0.92, 0.2, 0.15)
    case .wisp: SIMD3(0.4, 0.95, 0.85)
    case .stainedGlass: SIMD3(0.2, 0.4, 0.95)
    case .roses: SIMD3(0.86, 0.12, 0.24)
    case .lavender: SIMD3(0.56, 0.44, 0.86)
    case .wildflowers: SIMD3(0.92, 0.2, 0.16)
    case .morningGlory: SIMD3(0.3, 0.42, 0.96)
    case .pine: SIMD3(0.18, 0.4, 0.26)
    case .autumnLeaves: SIMD3(0.92, 0.42, 0.1)
    case .moss: SIMD3(0.4, 0.6, 0.2)
    case .oak: SIMD3(0.34, 0.52, 0.2)
    case .shells: SIMD3(0.96, 0.78, 0.66)
    case .anemones: SIMD3(0.95, 0.38, 0.55)
    case .jellyfish: SIMD3(0.6, 0.5, 0.96)
    case .starfish: SIMD3(0.95, 0.45, 0.2)
    case .beetles: SIMD3(0.1, 0.62, 0.42)
    case .dragonflies: SIMD3(0.12, 0.5, 0.86)
    case .snails: SIMD3(0.7, 0.5, 0.32)
    case .peacock: SIMD3(0.1, 0.5, 0.6)
    case .pebbles: SIMD3(0.6, 0.58, 0.55)
    default: demoStroke(k).color
    }
  }
}
