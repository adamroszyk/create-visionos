// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// Builds a procedural stroke (`CraftKind`) along its spine. Shared tools live here: the girth at a point (brush size
// times pressure), seeded randomness keyed by an element's index (so element i is the same however long the stroke
// grows), tones derived from the ink colour, leaves and spirals. The kinds are in CraftBuilder+Nature.swift and
// CraftBuilder+Craft.swift.

import simd
import PlumeMath
import BrushKit

final class CraftBuilder {
  let path: CraftPath
  /// The brush size, canvas units: the stroke's nominal girth.
  let size: Float
  /// Girth at the lightest pressure, as a fraction of `size`.
  let pressureMin: Float
  /// The ink colour, gamma 0...1.
  let ink: SIMD3<Float>
  let rng: StatelessRng
  var mesh: CraftMesh
  /// Where a dab (or the hover preview) puts its bead when the stroke has no length yet.
  var anchor: Vec3 = .zero
  /// The stretch of arc length this build emits (`CraftBrush` builds a stroke in chunks and freezes the ones far
  /// behind the tip). Everything at an arc length in `window` is emitted; nil emits the whole stroke.
  var window: Range<Float>?
  /// False for the hover preview: a hand at rest leaves no line there (the Tilt Brush preview rule), only real dabs
  /// get a bead.
  var drawsDab = true

  /// True when an element anchored at arc length `s` belongs to this build.
  func inWindow(_ s: Float) -> Bool { window.map { $0.contains(s) } ?? true }
  /// True when this build includes the stroke's end (the moving tip): end-only pieces (buds, caps) go here.
  var includesEnd: Bool { window.map { $0.upperBound == .infinity } ?? true }
  var includesStart: Bool { window.map { $0.lowerBound <= 0 } ?? true }

  /// The stations along the stroke (index, arc length) that fall in this build's window. The index counts from the
  /// start of the whole stroke, so element i is seeded the same in every chunk.
  func stations(every spacing: Float, offset: Float = 0, endMargin: Float = 0) -> [(Int, Float)] {
    path.stations(every: spacing, offset: offset, endMargin: endMargin).enumerated()
      .filter { inWindow($0.element) }.map { ($0.offset, $0.element) }
  }

  /// The run of `arcs` (ascending arc lengths of a polyline) this build draws: from the last point before the window
  /// to the last point inside it, so neighbouring chunks share their boundary point and nothing overlaps.
  func windowIndices(_ arcs: [Float]) -> ClosedRange<Int>? {
    guard !arcs.isEmpty else { return nil }
    guard let w = window else { return 0 ... arcs.count - 1 }
    let a = arcs.lastIndex(where: { $0 < w.lowerBound }) ?? 0
    guard let b = arcs.lastIndex(where: { $0 < w.upperBound }), b > a else { return nil }
    return a ... b
  }

  static let worldUp = Vec3(0, 1, 0)

  init(path: CraftPath, size: Float, pressureMin: Float, ink: SIMD3<Float>, seed: Int32,
       vertexBudget: Int = CraftMesh.defaultBudget) {
    self.path = path
    self.size = max(size, 1e-3)
    self.pressureMin = pressureMin
    self.ink = ink
    rng = StatelessRng(seed: seed)
    mesh = CraftMesh(vertexBudget: vertexBudget)
  }

  func build(_ kind: CraftKind) {
    guard path.length > size * 0.02 else {
      // A dab: a bead of ink where the stroke started.
      guard drawsDab else { return }
      mesh.sphere(path.isEmpty ? anchor : path.first, size * 0.22, rows: 5, sides: 8) { _ in CraftFinish(ink, gloss: 0.5) }
      return
    }
    switch kind {
    case .ivy: ivy()
    case .blossom: blossom()
    case .fern: fern()
    case .grass: grass()
    case .coral: coral()
    case .crystal: crystal()
    case .feather: feather()
    case .cloud: cloud()
    case .mushrooms: mushrooms()
    case .kelp: kelp()
    case .rope: rope()
    case .chain: chain()
    case .pearls: pearls()
    case .ribbon: ribbon()
    case .helix: helix()
    case .spring: spring()
    case .neon: neon()
    case .lightning: lightning()
    case .fairyLights: fairyLights()
    case .barbedWire: barbedWire()
    case .tentacle: tentacle()
    case .bamboo: bamboo()
    case .wisteria: wisteria()
    case .garland: garland()
    case .icicles: icicles()
    case .braid: braid()
    case .zipper: zipper()
    case .dragonSpine: dragonSpine()
    case .beads: beads()
    case .sparkles: sparkles()
    case .sunflowers: sunflowers()
    case .cactus: cactus()
    case .butterflies: butterflies()
    case .lanterns: lanterns()
    case .wisp: wisp()
    case .stainedGlass: stainedGlass()
    case .roses: roses()
    case .lavender: lavender()
    case .wildflowers: wildflowers()
    case .morningGlory: morningGlory()
    case .pine: pine()
    case .autumnLeaves: autumnLeaves()
    case .moss: moss()
    case .oak: oak()
    case .shells: shells()
    case .anemones: anemones()
    case .jellyfish: jellyfish()
    case .starfish: starfish()
    case .pebbles: pebbles()
    case .beetles: beetles()
    case .dragonflies: dragonflies()
    case .snails: snails()
    case .peacock: peacock()
    case .railwayTrack: railwayTrack()
    case .rollerCoaster: rollerCoaster()
    case .toyTrain: toyTrain()
    case .monorail: monorail()
    case .marbleRun: marbleRun()
    case .waterSlide: waterSlide()
    case .suspensionBridge: suspensionBridge()
    case .trussBridge: trussBridge()
    case .ropeBridge: ropeBridge()
    case .boardwalk: boardwalk()
    case .brickWall: brickWall()
    case .dryStoneWall: dryStoneWall()
    case .battlements: battlements()
    case .greatWall: greatWall()
    case .sandcastle: sandcastle()
    case .hedgeMaze: hedgeMaze()
    case .brickTunnel: brickTunnel()
    case .aqueduct: aqueduct()
    case .stoneArchBridge: stoneArchBridge()
    case .basaltColumns: basaltColumns()
    case .picketFence: picketFence()
    case .wroughtIron: wroughtIron()
    case .streetLamps: streetLamps()
    case .industrialPipes: industrialPipes()
    case .dominoRun: dominoRun()
    case .staircase: staircase()
    case .buildingBricks: buildingBricks()
    case .voxelBlocks: voxelBlocks()
    case .mosaic: mosaic()
    case .treehouse: treehouse()
    case .colonnade: colonnade()
    case .gothicTracery: gothicTracery()
    case .toriiGates: toriiGates()
    case .pagodaEaves: pagodaEaves()
    case .greenhouse: greenhouse()
    case .pergola: pergola()
    case .canalHouses: canalHouses()
    case .skyline: skyline()
    case .latticeTower: latticeTower()
    case .stoneLanterns: stoneLanterns()
    case .weepingWillow: weepingWillow()
    case .spiderWeb: spiderWeb()
    case .bramble: bramble()
    case .shelfFungus: shelfFungus()
    case .roots: roots()
    case .ginkgo: ginkgo()
    case .mapleKeys: mapleKeys()
    case .glowingFungi: glowingFungi()
    case .bonsai: bonsai()
    case .spanishMoss: spanishMoss()
    case .dandelions: dandelions()
    case .waterLilies: waterLilies()
    case .venusFlytraps: venusFlytraps()
    case .passionflower: passionflower()
    case .tulips: tulips()
    case .hydrangea: hydrangea()
    case .bluebells: bluebells()
    case .succulents: succulents()
    case .pumpkinVine: pumpkinVine()
    case .fishSchool: fishSchool()
    case .curlingWave: curlingWave()
    case .bubbles: bubbles()
    case .koi: koi()
    case .mantaRays: mantaRays()
    case .glowingPlankton: glowingPlankton()
    case .seahorses: seahorses()
    case .seaTurtles: seaTurtles()
    case .shipwreck: shipwreck()
    case .nautilus: nautilus()
    case .aurora: aurora()
    case .lavaFlow: lavaFlow()
    case .meteorShower: meteorShower()
    case .geodes: geodes()
    case .snowflakes: snowflakes()
    case .sunbeams: sunbeams()
    case .canyonStrata: canyonStrata()
    case .travertine: travertine()
    case .frostFerns: frostFerns()
    case .rainbow: rainbow()
    case .hoodoos: hoodoos()
    case .murmuration: murmuration()
    case .fireflies: fireflies()
    case .honeycomb: honeycomb()
    case .hummingbirds: hummingbirds()
    case .penguins: penguins()
    case .snakeScales: snakeScales()
    case .birdNests: birdNests()
    case .candles: candles()
    case .pixelTrail: pixelTrail()
    case .fireworks: fireworks()
    case .clockwork: clockwork()
    case .circuitTraces: circuitTraces()
    case .origamiCranes: origamiCranes()
    case .discoBalls: discoBalls()
    case .pinwheels: pinwheels()
    case .paperPlanes: paperPlanes()
    case .sushiConveyor: sushiConveyor()
    case .chocolateDrip: chocolateDrip()
    case .cableKnit: cableKnit()
    case .pianoKeys: pianoKeys()
    }
  }

  // MARK: Measures

  /// The girth at a spine sample: brush size scaled by pressure.
  func girth(_ smp: CraftPath.Sample) -> Float {
    size * (pressureMin + (1 - pressureMin) * min(max(smp.pressure, 0), 1))
  }

  func girth(at s: Float) -> Float { girth(path.at(s)) }

  /// 0...1 ramp in over `start` from the stroke's start and out over `end` before its end, floored at `floor`.
  func taper(_ s: Float, start: Float, end: Float, floor: Float = 0) -> Float {
    let a = start > 1e-6 ? min(1, max(0, s / start)) : 1
    let b = end > 1e-6 ? min(1, max(0, (path.length - s) / end)) : 1
    let k = min(a, b)
    let eased = k * k * (3 - 2 * k)
    return floor + (1 - floor) * eased
  }

  /// How grown an element at `s` is: young (small) within `reach` of the moving tip, full size behind it.
  func growth(_ s: Float, reach: Float, floor: Float = 0.2) -> Float {
    let k = reach > 1e-6 ? min(1, max(0, (path.length - s) / reach)) : 1
    return floor + (1 - floor) * k.squareRoot()
  }

  /// World up made perpendicular to the spine (the frame normal when the spine is upright).
  func upish(_ smp: CraftPath.Sample) -> Vec3 {
    CraftPath.perpendicular(Self.worldUp, to: smp.t) ?? smp.n
  }

  /// The direction `angle` radians round the spine from the frame normal.
  func around(_ smp: CraftPath.Sample, _ angle: Float) -> Vec3 { smp.n * cos(angle) + smp.b * sin(angle) }

  // MARK: Randomness

  /// 0...1, the same for the same element `i` and channel `k` in every rebuild.
  func r(_ i: Int, _ k: Int) -> Float { rng.in01(Int32(truncatingIfNeeded: i &* 92_821 &+ k &* 7_919 &+ 13)) }

  /// -1...1.
  func rs(_ i: Int, _ k: Int) -> Float { r(i, k) * 2 - 1 }

  // MARK: Colour

  static func hsv(_ c: SIMD3<Float>) -> SIMD3<Float> {
    let mx = max(c.x, max(c.y, c.z)), mn = min(c.x, min(c.y, c.z))
    let d = mx - mn
    var h: Float = 0
    if d > 1e-6 {
      if mx == c.x { h = (c.y - c.z) / d } else if mx == c.y { h = 2 + (c.z - c.x) / d } else { h = 4 + (c.x - c.y) / d }
      h /= 6
      if h < 0 { h += 1 }
    }
    return SIMD3(h, mx > 1e-6 ? d / mx : 0, mx)
  }

  static func rgb(_ hsv: SIMD3<Float>) -> SIMD3<Float> {
    let h = (hsv.x - hsv.x.rounded(.down)) * 6, s = min(max(hsv.y, 0), 1), v = max(hsv.z, 0)
    let i = Int(h) % 6, f = h - Float(Int(h))
    let p = v * (1 - s), q = v * (1 - s * f), t = v * (1 - s * (1 - f))
    switch i {
    case 0: return SIMD3(v, t, p)
    case 1: return SIMD3(q, v, p)
    case 2: return SIMD3(p, v, t)
    case 3: return SIMD3(p, q, v)
    case 4: return SIMD3(t, p, v)
    default: return SIMD3(v, p, q)
    }
  }

  /// `c` with its hue turned by `dh` (turns), saturation and value scaled.
  static func tone(_ c: SIMD3<Float>, dh: Float = 0, s: Float = 1, v: Float = 1) -> SIMD3<Float> {
    var x = hsv(c)
    x.x += dh
    x.y *= s
    x.z *= v
    return simd_clamp(rgb(x), SIMD3(repeating: 0), SIMD3(repeating: 1))
  }

  func tone(dh: Float = 0, s: Float = 1, v: Float = 1) -> SIMD3<Float> { Self.tone(ink, dh: dh, s: s, v: v) }

  static func mix(_ a: SIMD3<Float>, _ b: SIMD3<Float>, _ t: Float) -> SIMD3<Float> { a + (b - a) * t }

  /// Hermite smoothstep from `a` to `b`.
  static func smooth(_ a: Float, _ b: Float, _ x: Float) -> Float {
    let t = min(max((x - a) / (b - a), 0), 1)
    return t * t * (3 - 2 * t)
  }

  static let white = SIMD3<Float>(1, 1, 1)
  /// Bark, stems and wood that should stay brown whatever the ink.
  static let bark = SIMD3<Float>(0.36, 0.25, 0.17)

  /// A natural variation of `c` for element `i` (no two flowers, leaves or shells quite alike): the hue drifts up to
  /// `hue` turns either way, saturation and value spread by up to `sat` and `val` (fractions). `k` picks the channel
  /// set, so two properties of one element can vary independently.
  func vary(_ c: SIMD3<Float>, _ i: Int, hue: Float = 0.025, sat: Float = 0.15, val: Float = 0.15, k: Int = 0)
    -> SIMD3<Float> {
    Self.tone(c, dh: hue * rs(i, 50 + k), s: 1 + sat * rs(i, 51 + k), v: 1 + val * rs(i, 52 + k))
  }

  /// One of `hues` (turns from the ink's hue) for element `i`, weighted towards the first: a bed of mixed flowers or a
  /// beach of shells that still reads as the ink colour. With grey ink, `fallback` (natural colours) is used instead.
  func scheme(_ i: Int, _ hues: [Float], fallback: [SIMD3<Float>] = [], k: Int = 0) -> SIMD3<Float> {
    let x = r(i, 60 + k)
    if inkIsNeutral, !fallback.isEmpty { return fallback[min(Int(x * Float(fallback.count)), fallback.count - 1)] }
    guard !hues.isEmpty else { return ink }
    // The first hue half the time, the others share the rest.
    let j = x < 0.5 ? 0 : min(1 + Int((x - 0.5) * 2 * Float(hues.count - 1)), hues.count - 1)
    return tone(dh: hues[j])
  }

  /// True when the ink is close to grey (its hue means nothing).
  var inkIsNeutral: Bool { Self.hsv(ink).y < 0.12 }

  // MARK: Shared shapes

  /// The spine as a tube: `radius` and `finish` per sample (`around01` runs round the tube from the frame normal).
  func spineTube(sides: Int, caps: Bool = true, ribs: Int = 0, ribDepth: Float = 0,
                 radius: (CraftPath.Sample) -> Float,
                          finish: (CraftPath.Sample, Float) -> CraftFinish) {
    let all = path.samples
    guard let range = windowIndices(all.map(\.s)) else { return }
    let samples = Array(all[range])
    func ring(_ smp: CraftPath.Sample) -> CraftRing {
      CraftRing(center: smp.p, u: smp.n, v: smp.b, radius: radius(smp), ribs: ribs, ribDepth: ribDepth)
    }
    let rings = samples.map(ring)
    let lead = range.lowerBound > 0 ? ring(all[range.lowerBound - 1]) : nil
    let trail = range.upperBound < all.count - 1 ? ring(all[range.upperBound + 1]) : nil
    mesh.tube(rings, sides: sides, caps: caps, capStart: caps && range.lowerBound == 0,
              capEnd: caps && range.upperBound == all.count - 1, lead: lead, trail: trail) { i, a in
      finish(samples[i], a)
    }
  }

  /// A tube along the spine pushed sideways by `offset(sample)` (helices, strands), sampled every `step` of arc length.
  func offsetTube(from s0: Float, to s1: Float, step: Float, sides: Int, caps: Bool = true,
                  offset: (CraftPath.Sample) -> Vec3, radius: (CraftPath.Sample) -> Float,
                  finish: (CraftPath.Sample, Float) -> CraftFinish) {
    guard s1 > s0 else { return }
    // A fixed grid of arc lengths from s0 (then s1), so every chunk samples the same places as the stroke grows.
    var arcs = Array(stride(from: s0, to: s1, by: max(step, 1e-5)))
    if let l = arcs.last, s1 - l < step * 0.25, arcs.count > 1 { arcs[arcs.count - 1] = s1 } else { arcs.append(s1) }
    let n = arcs.count - 1
    guard let range = windowIndices(arcs) else { return }
    // Two past each end: the rings just outside the range (for shading) read their own neighbours.
    let lo = max(range.lowerBound - 2, 0), hi = min(range.upperBound + 2, n)
    var samples: [Int: CraftPath.Sample] = [:]
    var points: [Int: Vec3] = [:]
    for i in lo ... hi {
      let smp = path.at(arcs[i])
      samples[i] = smp
      points[i] = smp.p + offset(smp)
    }
    strandTube(range: range, count: n + 1, point: { points[$0]! }, frame: { samples[$0]!.n },
               radius: { radius(samples[$0]!) }, sides: sides, caps: caps) { i, a in finish(samples[i]!, a) }
  }

  /// A tube through points `range` of a polyline of `count` points. Each ring is a function of its own point and its
  /// two neighbours (`point(i)`, asked for one index past each end of `range`), turned to face `frame(i)`, so a chunk of
  /// the tube meets the next chunk ring for ring. Caps only at the polyline's own ends.
  func strandTube(range: ClosedRange<Int>, count: Int, point: (Int) -> Vec3, frame: (Int) -> Vec3,
                  radius: (Int) -> Float, sides: Int, caps: Bool = true, finish: (Int, Float) -> CraftFinish) {
    func ring(_ i: Int) -> CraftRing {
      let a = point(max(i - 1, 0)), b = point(min(i + 1, count - 1))
      let d = b - a
      let t = simd_length(d) > 1e-9 ? simd_normalize(d) : Vec3(0, 0, 1)
      let u = CraftPath.perpendicular(frame(i), to: t) ?? CraftMesh.basis(t).0
      return CraftRing(center: point(i), u: u, v: simd_cross(t, u), radius: radius(i))
    }
    let rings = range.map(ring)
    let lead = range.lowerBound > 0 ? ring(range.lowerBound - 1) : nil
    let trail = range.upperBound < count - 1 ? ring(range.upperBound + 1) : nil
    mesh.tube(rings, sides: sides, caps: caps, capStart: caps && range.lowerBound == 0,
              capEnd: caps && range.upperBound == count - 1, lead: lead, trail: trail) { k, a in
      finish(range.lowerBound + k, a)
    }
  }

  enum LeafShape { case ovate, ivy, lance, petal, blade, serrated, heart }

  static func leafWidth(_ shape: LeafShape, _ u: Float) -> Float {
    let u = min(max(u, 0), 1)
    switch shape {
    case .ovate: return pow(sin(.pi * pow(u, 0.8)), 0.8)
    case .ivy:
      // Broad, with two shoulder lobes and a pointed tip.
      return pow(sin(.pi * pow(u, 0.6)), 0.6) * (1 - 0.35 * pow(u, 3))
    case .heart: return pow(sin(.pi * pow(u, 0.55)), 0.7)
    case .lance: return pow(sin(.pi * u), 1.2)
    case .petal: return pow(u, 0.45) * (1 - pow(u, 5)).squareRoot()
    case .blade: return pow(1 - u, 0.8) * min(1, u * 6 + 0.35)
    case .serrated: return pow(sin(.pi * u), 1.1) * (0.82 + 0.18 * abs(sin(u * 9 * .pi)))
    }
  }

  /// A leaf from `base` along `dir`, its face towards `normal`. `curl` bends the tip towards the face (negative
  /// droops), `fold` raises the edges round the midrib, `ruffle` waves the edges. `finish(u, x)`: u from base to tip,
  /// x from the midrib (0) to the edge (1).
  func leaf(base: Vec3, dir: Vec3, normal: Vec3, length L: Float, width W: Float, shape: LeafShape,
                     curl: Float = 0, fold: Float = 0.2, ruffle: Float = 0, twist: Float = 0, rows: Int = 5,
                     cols: Int = 4, finish: (Float, Float) -> CraftFinish,
                     back: ((Float, Float) -> CraftFinish)? = nil) {
    guard L > 1e-5, simd_length(dir) > 1e-6 else { return }
    let d = simd_normalize(dir)
    let nrm = CraftPath.perpendicular(normal, to: d) ?? CraftMesh.basis(d).0
    let side = simd_cross(d, nrm)
    func point(_ u: Float, _ w: Float) -> Vec3 {
      let x = 2 * w - 1
      let hw = Self.leafWidth(shape, u) * W * 0.5
      // The blade turns about its midrib towards the tip (`twist` radians at the tip).
      let a = twist * u
      let sideT = side * cos(a) + nrm * sin(a), nrmT = nrm * cos(a) - side * sin(a)
      let lift = curl * L * u * u + fold * abs(x) * hw + ruffle * L * 0.07 * abs(x) * sin(u * 26 + x * 2)
      return base + d * (u * L) + sideT * (x * hw) + nrmT * lift
    }
    mesh.sheet(rows: rows, cols: cols, point, finish: { u, w in finish(u, abs(2 * w - 1)) },
               back: back.map { b in { u, w in b(u, abs(2 * w - 1)) } })
  }

  /// A spiral from `p` heading `dir`, turning round `axis` a little more each step: crosiers, curls, tendrils.
  static func spiral(from p: Vec3, dir: Vec3, axis: Vec3, step: Float, turn: Float, shrink: Float,
                     count: Int) -> [Vec3] {
    var out = [p]
    var pos = p, d = simd_normalize(dir), len = step
    let k = simd_normalize(axis)
    for i in 0 ..< count {
      pos += d * len
      out.append(pos)
      d = rotate(d, around: k, by: turn * (1 + Float(i) * 0.06))
      len *= shrink
    }
    return out
  }

  /// Rodrigues rotation of `v` round unit `k`.
  static func rotate(_ v: Vec3, around k: Vec3, by a: Float) -> Vec3 {
    v * cos(a) + simd_cross(k, v) * sin(a) + k * (simd_dot(k, v) * (1 - cos(a)))
  }
}
