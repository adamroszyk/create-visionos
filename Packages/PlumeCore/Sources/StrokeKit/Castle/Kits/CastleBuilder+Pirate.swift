// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// Pirate Cove pieces: a galleon under sail, a pier on stilts, a striped lighthouse, palm trees, treasure, a beach
// shack, the shore and skull rock. The brush colour paints each piece's main surface (sails, planks, stripes,
// leaves, the chest, the shack's boards, the sand, the rock); sea, rope, gold and bone come from `PirateTone`.
// The hull and the chest are shared with the Coral Reef's shipwreck.

import simd
import PlumeMath

/// A local frame for parts that may tilt (a hull, a lid): x along `s`, y along `v`, z along `f`.
struct PirateFrame {
  var o: Vec3
  var s: Vec3
  var v: Vec3
  var f: Vec3

  func p(_ x: Float, _ y: Float, _ z: Float) -> Vec3 { o + s * x + v * y + f * z }
  func d(_ x: Float, _ y: Float, _ z: Float) -> Vec3 { s * x + v * y + f * z }

  /// Level, facing horizontal `f`, standing on `o`.
  static func level(_ o: Vec3, facing f: Vec3) -> PirateFrame {
    let fh = CastleMesh.horizontal(f)
    return PirateFrame(o: o, s: CastleMesh.right(of: fh), v: CastleMesh.up, f: fh)
  }

  /// This frame rolled about its forward axis by `roll` and pitched nose-down by `pitch` (radians).
  func tilted(roll: Float, pitch: Float) -> PirateFrame {
    let qr = simd_quatf(angle: roll, axis: f)
    let s1 = qr.act(s), v1 = qr.act(v)
    let qp = simd_quatf(angle: pitch, axis: s1)
    return PirateFrame(o: o, s: s1, v: qp.act(v1), f: qp.act(f))
  }
}

enum PirateTone {
  static let sea = SIMD3<Float>(0.20, 0.64, 0.74)
  static let shallows = SIMD3<Float>(0.38, 0.80, 0.80)
  static let foam = SIMD3<Float>(0.95, 0.98, 1.0)
  static let hull = SIMD3<Float>(0.45, 0.27, 0.15)
  static let copper = SIMD3<Float>(0.62, 0.24, 0.16)
  static let rope = SIMD3<Float>(0.80, 0.68, 0.46)
  static let black = SIMD3<Float>(0.13, 0.12, 0.13)
  static let bone = SIMD3<Float>(0.96, 0.94, 0.86)
  static let sand = SIMD3<Float>(0.94, 0.84, 0.60)
  static let thatch = SIMD3<Float>(0.86, 0.72, 0.42)
  static let red = SIMD3<Float>(0.80, 0.18, 0.16)
  static let lamp = SIMD3<Float>(1.0, 0.93, 0.58)
  static let leaf = SIMD3<Float>(0.32, 0.64, 0.27)
  static let coconut = SIMD3<Float>(0.45, 0.30, 0.16)
  static let gems: [SIMD3<Float>] = [SIMD3(0.90, 0.15, 0.22), SIMD3(0.20, 0.75, 0.40), SIMD3(0.25, 0.45, 0.95),
                                     SIMD3(0.70, 0.30, 0.90)]
}

extension CastleBuilder {
  static let pirateBuilders: [String: KitBuild] = [
    "pirateShip": { $0.pirateShips() },
    "pirateDock": { $0.pirateDock() },
    "pirateLighthouse": { $0.pirateLighthouse() },
    "piratePalms": { $0.piratePalms() },
    "pirateTreasure": { $0.pirateTreasure() },
    "pirateShack": { $0.pirateShacks() },
    "pirateBeach": { $0.pirateBeach() },
    "pirateSkullRock": { $0.pirateSkullRocks() },
  ]

  // MARK: Shared parts

  /// A flat disc of water (an n-gon on the ground) with an ellipse's radii along `f` and across.
  mutating func pirateWater(at c: Vec3, facing f: Vec3, along a: Float, across b: Float, sides n: Int = 14,
                            _ color: SIMD3<Float> = PirateTone.sea) {
    let fh = CastleMesh.horizontal(f), s = CastleMesh.right(of: fh)
    let ring = (0 ..< n).map { k -> Vec3 in
      let t = 2 * Float.pi * Float(k) / Float(n)
      return c + fh * (cos(t) * a) + s * (sin(t) * b)
    }
    mesh.face(ring, color, outward: CastleMesh.up, jitter: 0)
    // A paler rim where it meets the ground, so the edge reads as shallows.
    let rim = ring.map { c + ($0 - c) * 1.12 - CastleMesh.up * (0.02 * u) }
    for k in 0 ..< n {
      let j = (k + 1) % n
      strip(ring[k], rim[k], rim[j], ring[j], PirateTone.shallows, outward: CastleMesh.up)
    }
  }

  /// A hull in `fr`: z towards the bow, y up from the waterline. Stations every 1/12 of the length; the side
  /// quads in `holes` (station indices, starboard) are left open with ribs showing, for a wreck.
  mutating func pirateHull(_ fr: PirateFrame, length L: Float, beam B: Float, deck: Float, keel: Float,
                           hull: SIMD3<Float>, stripe: SIMD3<Float>, bottom: SIMD3<Float>,
                           holes: ClosedRange<Int>? = nil, inside: Bool = false) {
    let n = 12
    func w(_ t: Float) -> Float {
      t < 0 ? B / 2 * (1 - 0.28 * t * t) : B / 2 * sqrt(max(0, 1 - pow(t, 2.4)))
    }
    func top(_ t: Float) -> Float { deck + 0.42 * u + 0.45 * u * t * t + 0.35 * u * max(0, -t) }
    func kz(_ t: Float) -> Float { keel * (1 - 0.55 * pow(t, 4)) }
    // One cross-section, port gunwale round the keel to the starboard gunwale.
    func ring(_ k: Int) -> [Vec3] {
      let t = -1 + 2 * Float(k) / Float(n)
      let z = t * L / 2, hw = w(t), ky = kz(t)
      let side: [(Float, Float)] = [(1.0, top(t)), (1.01, deck + 0.3 * u), (1.02, deck + 0.04 * u), (1.0, 0.1 * u),
                                    (0.7, ky * 0.62)]
      var out = side.map { fr.p(-hw * $0.0, $0.1, z) }
      out.append(fr.p(0, ky, z))
      out += side.reversed().map { fr.p(hw * $0.0, $0.1, z) }
      return out
    }
    let tones: [SIMD3<Float>] = [hull * 1.06, stripe, hull, bottom, bottom * 0.85]
    func tone(_ seg: Int) -> SIMD3<Float> { tones[seg < 5 ? seg : 9 - seg] }
    var prev = ring(0)
    for k in 0 ..< n {
      let cur = ring(k + 1)
      let zMid = (-1 + (2 * Float(k) + 1) / Float(n)) * L / 2
      let axis = fr.p(0, deck * 0.4, zMid)
      for seg in 0 ..< prev.count - 1 {
        if let holes, holes.contains(k), seg == 7 || seg == 8 { continue }
        let quad = [prev[seg], cur[seg], cur[seg + 1], prev[seg + 1]]
        let mid = quad.reduce(.zero, +) / 4
        let c = tone(seg) * (0.95 + 0.1 * stable(1001, k * 10 + seg))
        strip(quad[0], quad[1], quad[2], quad[3], c, outward: mid - axis)
        // Inner faces: the bulwark above the deck (and everything, for a wreck you can see into).
        if inside || seg <= 1 || seg >= 8 {
          strip(quad[0], quad[3], quad[2], quad[1], hull * 0.62, outward: axis - mid)
        }
      }
      // Deck planks, every other one a shade lighter.
      if holes.map({ !$0.contains(k) }) ?? true {
        let t0 = -1 + 2 * Float(k) / Float(n), t1 = -1 + 2 * Float(k + 1) / Float(n)
        let z0 = t0 * L / 2, z1 = t1 * L / 2
        let deckC = Tone.wood * (k % 2 == 0 ? 1.18 : 1.08)
        mesh.face([fr.p(-w(t0) * 0.99, deck, z0), fr.p(w(t0) * 0.99, deck, z0), fr.p(w(t1) * 0.99, deck, z1),
                   fr.p(-w(t1) * 0.99, deck, z1)], deckC, outward: fr.v, jitter: 0)
      }
      if let holes, holes.contains(k) {
        // Ribs across the hole.
        for e in [prev, cur] {
          beam(e[7], e[8], width: 0.12 * u, depth: 0.12 * u, side: fr.f, hull * 0.7)
          beam(e[8], e[9], width: 0.12 * u, depth: 0.12 * u, side: fr.f, hull * 0.7)
        }
      }
      prev = cur
    }
    // Transom.
    let stern = ring(0)
    mesh.face(stern, hull * 0.9, outward: -fr.f, jitter: 0)
    if inside { mesh.face(stern, hull * 0.55, outward: fr.f, jitter: 0) }
  }

  /// The half-width of the hull at `t` (-1 stern ... 1 bow), as `pirateHull` builds it.
  func pirateHullWidth(_ t: Float, beam B: Float) -> Float {
    t < 0 ? B / 2 * (1 - 0.28 * t * t) : B / 2 * sqrt(max(0, 1 - pow(t, 2.4)))
  }

  /// A square sail between yards at heights `y0` (foot, `w0` wide) and `y1` (head, `w1` wide) on a mast at `z`,
  /// billowing forward by `belly`.
  mutating func pirateSail(_ fr: PirateFrame, z: Float, y0: Float, y1: Float, w0: Float, w1: Float, belly: Float,
                           _ color: SIMD3<Float>) {
    let cols = 4, rows = 3
    func pt(_ i: Int, _ j: Int) -> Vec3 {
      let x = Float(i) / Float(cols), y = Float(j) / Float(rows)
      let width = w0 + (w1 - w0) * y
      let bulge = belly * sin(Float.pi * x) * (1 - y * y) + 0.12 * u
      return fr.p((x - 0.5) * width, y0 + (y1 - y0) * y, z + bulge)
    }
    for i in 0 ..< cols {
      for j in 0 ..< rows {
        let c = color * (i % 2 == 0 ? 1 : 0.93) * (j == 0 ? 0.97 : 1)
        mesh.doubleFace([pt(i, j), pt(i + 1, j), pt(i + 1, j + 1), pt(i, j + 1)], c)
      }
    }
    for (y, w) in [(y0, w0), (y1, w1)] {
      beam(fr.p(-w / 2 - 0.2 * u, y, z + 0.06 * u), fr.p(w / 2 + 0.2 * u, y, z + 0.06 * u), width: 0.1 * u,
           depth: 0.1 * u, side: fr.v, Tone.darkWood)
    }
  }

  /// A skull and crossbones on both faces of a flag whose cloth lies in the plane through `c` normal to `n`.
  mutating func pirateJollyRoger(at c: Vec3, normal n: Vec3, right r: Vec3, up v: Vec3, size k: Float) {
    for side: Float in [-1, 1] {
      let o = c + n * (side * 0.012 * u)
      // Crossbones behind the skull.
      for diag: Float in [-1, 1] {
        let a = o + r * (-0.42 * k) + v * (diag * -0.32 * k), b = o + r * (0.42 * k) + v * (diag * 0.32 * k)
        let t = simd_normalize(b - a), w = simd_cross(n, t) * (0.06 * k)
        mesh.face([a - w, b - w, b + w, a + w], PirateTone.bone, outward: n * side, jitter: 0)
      }
      let o2 = o + n * (side * 0.006 * u)
      let skull = (0 ..< 7).map { i -> Vec3 in
        let a = 2 * Float.pi * Float(i) / 7 + .pi / 2
        return o2 + r * (cos(a) * 0.28 * k) + v * (sin(a) * 0.26 * k + 0.06 * k)
      }
      mesh.face(skull, PirateTone.bone, outward: n * side, jitter: 0)
      mesh.face([o2 + r * (-0.16 * k) - v * (0.1 * k), o2 + r * (0.16 * k) - v * (0.1 * k),
                 o2 + r * (0.14 * k) - v * (0.3 * k), o2 + r * (-0.14 * k) - v * (0.3 * k)], PirateTone.bone,
                outward: n * side, jitter: 0)
      let o3 = o2 + n * (side * 0.006 * u)
      for ex: Float in [-1, 1] {
        let e = o3 + r * (ex * 0.11 * k) + v * (0.06 * k)
        mesh.face([e - r * (0.07 * k), e - v * (0.07 * k), e + r * (0.07 * k), e + v * (0.07 * k)], PirateTone.black,
                  outward: n * side, jitter: 0)
      }
    }
  }

  // MARK: Ship

  /// Galleons along the stroke, sailing the way it was drawn (a tap: one, facing away from you).
  mutating func pirateShips() {
    for (i, st) in stationsAlong(step: 9 * u, jitter: 0.4 * u, kind: 1000).enumerated() {
      pirateShip(at: st.p, heading: st.dir, index: i)
      if mesh.isFull { break }
    }
  }

  mutating func pirateShip(at p: Vec3, heading d: Vec3, index i: Int) {
    let fr = PirateFrame.level(p, facing: d)
    let L = u * (7 + 0.8 * stable(1002, i)), B = 2.3 * u, deck: Float = 1.0 * u
    pirateWater(at: p + CastleMesh.up * (0.03 * u), facing: d, along: L * 0.66, across: B * 1.25)
    // Bow wave and wake.
    for side: Float in [-1, 1] {
      let bow = fr.p(0, 0.06 * u, L * 0.5)
      mesh.face([bow, fr.p(side * B * 0.62, 0.06 * u, L * 0.18), fr.p(side * B * 0.5, 0.06 * u, L * 0.3)],
                PirateTone.foam, outward: fr.v, jitter: 0)
      mesh.face([fr.p(side * B * 0.3, 0.06 * u, -L * 0.48), fr.p(side * B * 0.55, 0.06 * u, -L * 0.62),
                 fr.p(side * B * 0.2, 0.06 * u, -L * 0.62)], PirateTone.foam, outward: fr.v, jitter: 0)
    }
    pirateHull(fr, length: L, beam: B, deck: deck, keel: -0.45 * u, hull: PirateTone.hull, stripe: main * 0.85,
               bottom: PirateTone.copper)
    // Stern castle with gold-framed windows on its back, and a lantern.
    let zc0 = -L * 0.47, zc1 = -L * 0.2
    let wc = pirateHullWidth(-0.9, beam: B) * 0.92
    let castleTop = deck + 1.05 * u
    mesh.box(center: fr.p(0, (deck + castleTop) / 2, (zc0 + zc1) / 2), right: fr.s, up: fr.v, forward: fr.f,
             half: Vec3(wc, (castleTop - deck) / 2, (zc1 - zc0) / 2), PirateTone.hull * 1.12,
             topColor: Tone.wood * 1.15)
    for x: Float in [-0.55, 0, 0.55] {
      let c = fr.p(x * wc, deck + 0.55 * u, zc0 - 0.02 * u)
      mesh.box(center: c, right: fr.s, up: fr.v, forward: fr.f, half: Vec3(0.22 * u, 0.24 * u, 0.03 * u),
               Tone.gold, jitter: 0)
      mesh.box(center: c - fr.f * (0.02 * u), right: fr.s, up: fr.v, forward: fr.f,
               half: Vec3(0.15 * u, 0.17 * u, 0.03 * u), PirateTone.lamp * 0.85, jitter: 0)
    }
    for x: Float in [-1, 1] {
      // Rail posts round the castle top.
      for zz in stride(from: zc0 + 0.1 * u, through: zc1, by: 0.5 * u) {
        beam(fr.p(x * wc * 0.95, castleTop, zz), fr.p(x * wc * 0.95, castleTop + 0.35 * u, zz), width: 0.07 * u,
             depth: 0.07 * u, side: fr.f, Tone.darkWood)
      }
      beam(fr.p(x * wc * 0.95, castleTop + 0.35 * u, zc0 + 0.05 * u), fr.p(x * wc * 0.95, castleTop + 0.35 * u, zc1),
           width: 0.08 * u, depth: 0.08 * u, side: fr.v, Tone.darkWood)
    }
    let lantern = fr.p(0, castleTop + 0.35 * u, zc0 - 0.15 * u)
    beam(fr.p(0, castleTop, zc0 + 0.05 * u), lantern + fr.v * (0.5 * u), width: 0.06 * u, depth: 0.06 * u,
         side: fr.s, Tone.darkSteel)
    mesh.box(center: lantern + fr.v * (0.3 * u), right: fr.s, up: fr.v, forward: fr.f,
             half: Vec3(0.14 * u, 0.18 * u, 0.14 * u), PirateTone.lamp, jitter: 0)
    // Cannons through gun ports on both sides.
    for t: Float in [-0.32, 0.02, 0.34] {
      let hw = pirateHullWidth(t, beam: B)
      for side: Float in [-1, 1] {
        let z = t * L / 2, y = deck * 0.58
        let port = fr.p(side * (hw * 1.015 + 0.015 * u), y, z)
        mesh.face([port - fr.f * (0.2 * u) - fr.v * (0.17 * u), port + fr.f * (0.2 * u) - fr.v * (0.17 * u),
                   port + fr.f * (0.2 * u) + fr.v * (0.17 * u), port - fr.f * (0.2 * u) + fr.v * (0.17 * u)],
                  PirateTone.black, outward: fr.s * side, jitter: 0)
        mesh.cylinder(port - fr.s * (side * 0.05 * u), port + fr.s * (side * 0.5 * u), r0: 0.11 * u, r1: 0.09 * u,
                      sides: 6, PirateTone.black * 1.4, capColor: PirateTone.black)
        mesh.cylinder(port + fr.s * (side * 0.42 * u), port + fr.s * (side * 0.52 * u), r0: 0.13 * u, r1: 0.13 * u,
                      sides: 6, PirateTone.black * 1.6, capColor: PirateTone.black)
      }
    }
    // Masts: fore, main and mizzen, with square sails in the brush colour.
    let mainH = L * 0.95
    let masts: [(z: Float, h: Float, sails: Int)] = [(L * 0.2, mainH * 0.86, 2), (-L * 0.04, mainH, 2),
                                                     (-L * 0.3, mainH * 0.66, 1)]
    for (m, mast) in masts.enumerated() {
      let foot = deck + (m == 2 ? castleTop - deck : 0)
      let topY = deck + mast.h
      mesh.cylinder(fr.p(0, foot - 0.05 * u, mast.z), fr.p(0, topY, mast.z), r0: 0.13 * u, r1: 0.08 * u, sides: 6,
                    Tone.wood * 0.9)
      let span = (m == 2 ? 1.9 : 2.7) * u
      if mast.sails == 2 {
        let mid = deck + mast.h * 0.58
        pirateSail(fr, z: mast.z, y0: deck + mast.h * 0.24, y1: mid - 0.1 * u, w0: span * 1.08, w1: span, belly: 0.6 * u,
                   main)
        pirateSail(fr, z: mast.z, y0: mid + 0.05 * u, y1: deck + mast.h * 0.86, w0: span * 0.86, w1: span * 0.64,
                   belly: 0.45 * u, main)
      } else {
        pirateSail(fr, z: mast.z, y0: foot + 0.5 * u, y1: deck + mast.h * 0.86, w0: span, w1: span * 0.72,
                   belly: 0.4 * u, main)
      }
      // Shrouds down to the gunwales.
      let tz = mast.z / (L / 2)
      let hw = pirateHullWidth(tz, beam: B)
      for side: Float in [-1, 1] {
        for dz: Float in [-0.35, 0.05] {
          beam(fr.p(0, deck + mast.h * 0.8, mast.z), fr.p(side * hw, deck + 0.5 * u, mast.z + dz * u),
               width: 0.035 * u, depth: 0.035 * u, side: fr.f, Tone.darkWood * 0.8)
        }
      }
      if m == 1 {
        // Crow's nest and the black flag.
        let nest = deck + mast.h * 0.88
        mesh.prism(base: fr.p(0, nest, mast.z), r0: 0.3 * u, r1: 0.4 * u, height: 0.32 * u, sides: 7,
                   Tone.darkWood, capColor: Tone.wood)
        let flagTop = fr.p(0, topY, mast.z)
        let fw: Float = 1.6 * u, fh: Float = 1.05 * u
        let cols = 4
        var line: [(Vec3, Vec3)] = []
        for c in 0 ... cols {
          let x = Float(c) / Float(cols)
          let wave = sin(x * 4 + stable(1003, i) * 6) * 0.12 * u * x
          let a = flagTop - fr.f * (x * fw) + fr.s * wave - fr.v * (0.05 * u)
          line.append((a, a - fr.v * fh))
        }
        for c in 0 ..< cols {
          mesh.doubleFace([line[c].0, line[c + 1].0, line[c + 1].1, line[c].1], PirateTone.black)
        }
        let centre = (line[2].0 + line[2].1) / 2
        pirateJollyRoger(at: centre, normal: fr.s, right: -fr.f, up: fr.v, size: fh * 0.9)
      } else {
        pennant(on: fr.p(0, topY, mast.z), toward: -fr.f, height: 0.9 * u, PirateTone.red)
      }
    }
    // Bowsprit and a jib to the foremast.
    let bow = fr.p(0, deck + 0.85 * u, L * 0.5)
    let tip = bow + fr.f * (2.0 * u) + fr.v * (0.7 * u)
    mesh.cylinder(bow - fr.f * (0.6 * u), tip, r0: 0.11 * u, r1: 0.06 * u, sides: 5, Tone.wood * 0.9)
    let foreTop = fr.p(0, deck + masts[0].h * 0.8, masts[0].z + 0.15 * u)
    mesh.doubleFace([tip - fr.v * (0.05 * u), foreTop, fr.p(0, deck + 1.0 * u, L * 0.42)], main * 0.97)
    // A figurehead.
    mesh.cylinder(fr.p(0, deck + 0.55 * u, L * 0.48), fr.p(0, deck + 0.75 * u, L * 0.56), r0: 0.12 * u, r1: 0.09 * u,
                  sides: 5, Tone.gold)
    // Barrels on deck.
    for (k, z) in [L * 0.06, L * 0.1].enumerated() {
      let q = fr.p((k == 0 ? -0.45 : 0.4) * u, deck, z + Float(k) * 0.3 * u)
      mesh.prism(base: q, r0: 0.24 * u, r1: 0.27 * u, height: 0.25 * u, sides: 7, Tone.wood)
      mesh.prism(base: q + fr.v * (0.25 * u), r0: 0.27 * u, r1: 0.24 * u, height: 0.25 * u, sides: 7, Tone.wood,
                 capColor: Tone.darkWood)
    }
  }

  // MARK: Dock

  /// A plank pier on stilts along the stroke, over a strip of sea, with bollards, rope and cargo.
  mutating func pirateDock() {
    guard path.groundLength > 0.5 * u else { return }
    let up = CastleMesh.up
    let pts = path.resampled(spacing: 0.46 * u)
    let dirs = Self.headings(pts)
    let deck: Float = 1.15 * u, half: Float = 1.2 * u
    func side(_ i: Int) -> Vec3 { CastleMesh.right(of: dirs[i]) }
    // The sea under it.
    let sea: Float = 2.6 * u
    for i in 0 ..< pts.count - 1 {
      let j = i + 1
      let a0 = pts[i] - side(i) * sea, a1 = pts[i] + side(i) * sea
      let b0 = pts[j] - side(j) * sea, b1 = pts[j] + side(j) * sea
      let lift = up * (0.03 * u)
      strip(a0 + lift, b0 + lift, b1 + lift, a1 + lift, PirateTone.sea * (0.95 + 0.08 * stable(1010, i)), outward: up)
      for s: Float in [-1, 1] {
        let ea = pts[i] + side(i) * (s * sea), eb = pts[j] + side(j) * (s * sea)
        let fa = pts[i] + side(i) * (s * (sea + 0.35 * u)), fb = pts[j] + side(j) * (s * (sea + 0.35 * u))
        strip(ea + lift, eb + lift, fb - up * (0.02 * u), fa - up * (0.02 * u), PirateTone.shallows, outward: up)
      }
    }
    // Planks, a little uneven.
    for i in pts.indices {
      let s = side(i)
      let len = half * 2 * (0.93 + 0.09 * stable(1011, i))
      let shift = (stable(1012, i) - 0.5) * 0.14 * u
      let c = main * (0.86 + 0.22 * stable(1013, i))
      mesh.block(base: pts[i] + s * shift + up * deck, forward: dirs[i], width: len, depth: 0.4 * u, height: 0.13 * u,
                 c, topColor: c * 1.06)
    }
    // Stringers under the planks.
    for i in 0 ..< pts.count - 1 {
      for x: Float in [-0.85, 0.85] {
        beam(pts[i] + side(i) * (x * u) + up * (deck - 0.1 * u), pts[i + 1] + side(i + 1) * (x * u) + up * (deck - 0.1 * u),
             width: 0.16 * u, depth: 0.2 * u, side: side(i), Tone.darkWood)
      }
    }
    // Stilts every few planks, standing proud of the deck as bollards, with braces and a ring of foam.
    let posts = Array(stride(from: 0, to: pts.count, by: 4)) + (pts.count % 4 == 1 ? [] : [pts.count - 1])
    var last: [Vec3]? = nil
    for (n, i) in posts.enumerated() {
      var here: [Vec3] = []
      for x: Float in [-1, 1] {
        let b = pts[i] + side(i) * (x * (half - 0.05 * u))
        here.append(b)
        mesh.cylinder(b - up * (0.1 * u), b + up * (deck + 0.5 * u), r0: 0.15 * u, r1: 0.13 * u, sides: 6,
                      Tone.darkWood * (0.9 + 0.2 * stable(1014, n * 2 + Int(x + 1))), capColor: Tone.wood)
        mesh.cylinder(b + up * (deck + 0.22 * u), b + up * (deck + 0.34 * u), r0: 0.17 * u, r1: 0.17 * u, sides: 6,
                      PirateTone.rope)
        mesh.prism(base: b + up * (0.035 * u), r0: 0.32 * u, r1: 0.2 * u, height: 0.03 * u, sides: 6, PirateTone.foam,
                   jitter: 0)
      }
      if let last {
        for k in 0 ..< 2 {
          let lo = n % 2 == 0 ? last[k] : here[k], hi = n % 2 == 0 ? here[k] : last[k]
          beam(lo + up * (0.25 * u), hi + up * (deck - 0.2 * u), width: 0.09 * u, depth: 0.09 * u, side: up,
               Tone.darkWood * 0.85)
        }
      }
      last = here
    }
    // Cargo: barrels, crates, rope coils and a lantern post.
    for (n, i) in stride(from: 3, to: pts.count - 2, by: 7).enumerated() {
      let x: Float = n % 2 == 0 ? 0.55 : -0.55
      let q = pts[i] + side(i) * (x * u) + up * (deck + 0.13 * u)
      let d = dirs[i]
      switch Int(stable(1015, n) * 4) {
      case 0:
        mesh.prism(base: q, r0: 0.27 * u, r1: 0.31 * u, height: 0.3 * u, sides: 8, Tone.wood)
        mesh.prism(base: q + up * (0.3 * u), r0: 0.31 * u, r1: 0.27 * u, height: 0.3 * u, sides: 8, Tone.wood,
                   capColor: Tone.darkWood)
        for y: Float in [0.1, 0.48] {
          mesh.prism(base: q + up * (y * u), r0: 0.3 * u, r1: 0.32 * u, height: 0.05 * u, sides: 8, Tone.darkSteel,
                     topCap: false)
        }
      case 1:
        mesh.block(base: q, forward: d, width: 0.6 * u, depth: 0.6 * u, height: 0.55 * u, Tone.wood * 1.05,
                   topColor: Tone.wood * 1.2)
        mesh.block(base: q + up * (0.55 * u) + d * (0.05 * u), forward: d, width: 0.45 * u, depth: 0.45 * u,
                   height: 0.4 * u, Tone.wood * 0.95, topColor: Tone.wood * 1.15)
        mesh.block(base: q + side(i) * (0.31 * u) + up * (0.2 * u), forward: d, width: 0.02 * u, depth: 0.5 * u,
                   height: 0.08 * u, Tone.darkWood, jitter: 0)
      case 2:
        mesh.prism(base: q, r0: 0.34 * u, r1: 0.3 * u, height: 0.14 * u, sides: 9, PirateTone.rope,
                   capColor: PirateTone.rope * 0.8)
        mesh.prism(base: q + up * (0.14 * u), r0: 0.26 * u, r1: 0.22 * u, height: 0.1 * u, sides: 9, PirateTone.rope * 1.05,
                   capColor: PirateTone.rope * 0.55)
      default:
        mesh.cylinder(q, q + up * (1.5 * u), r0: 0.06 * u, r1: 0.05 * u, sides: 5, Tone.darkWood)
        let arm = q + up * (1.45 * u)
        beam(arm, arm + side(i) * (-x * 0.6 * u), width: 0.05 * u, depth: 0.05 * u, side: up, Tone.darkWood)
        let lamp = arm + side(i) * (-x * 0.55 * u) - up * (0.35 * u)
        mesh.block(base: lamp, forward: d, width: 0.2 * u, depth: 0.2 * u, height: 0.26 * u, PirateTone.lamp, jitter: 0)
        mesh.cone(base: lamp + up * (0.26 * u), radius: 0.16 * u, height: 0.12 * u, sides: 4, phase: .pi / 4,
                  Tone.darkSteel)
      }
    }
  }

  // MARK: Lighthouse

  /// A striped lighthouse as tall as the stroke on a rocky base, its lamp room lit, door towards you.
  mutating func pirateLighthouse() {
    guard let (b, H) = upright(minimum: 5 * u) else { return }
    let up = CastleMesh.up
    let toward = -facing
    let sideV = CastleMesh.right(of: toward)
    let n = 10
    let ph = atan2(toward.z, toward.x) - .pi / Float(n)
    let R0 = min(max(H * 0.12, 1.1 * u), 3 * u), R1 = R0 * 0.66
    // Rocks round the foot.
    for k in 0 ..< 8 {
      let a = 2 * Float.pi * Float(k) / 8 + stable(1020, k) * 0.5
      let r = R0 * (1.25 + 0.25 * stable(1021, k))
      let rr = u * (0.45 + 0.35 * stable(1022, k))
      mesh.ball(center: b + Vec3(cos(a), 0, sin(a)) * r + up * (rr * 0.45), radius: rr, sides: 5, phase: a,
                Tone.rock * (0.85 + 0.25 * stable(1023, k)))
    }
    let plinthH: Float = 0.7 * u
    mesh.prism(base: b - up * (0.15 * u), r0: R0 * 1.3, r1: R0 * 1.22, height: plinthH + 0.15 * u, sides: n, phase: ph,
               Tone.stone * 0.9, capColor: Tone.stone * 0.8)
    let lampH = max(R1 * 1.15, 1.0 * u)
    let roofH = R1 * 1.0
    let shaftTop = max(plinthH + 2 * u, H - lampH - roofH - 0.3 * u)
    let shaftH = shaftTop - plinthH
    let bands = max(3, Int((shaftH / (1.3 * u)).rounded()))
    func radius(_ y: Float) -> Float { R0 + (R1 - R0) * ((y - plinthH) / shaftH) }
    for k in 0 ..< bands {
      let y0 = plinthH + shaftH * Float(k) / Float(bands), y1 = plinthH + shaftH * Float(k + 1) / Float(bands)
      mesh.prism(base: b + up * y0, r0: radius(y0), r1: radius(y1), height: y1 - y0, sides: n, phase: ph,
                 k % 2 == 0 ? Tone.plaster : main, topCap: k == bands - 1, jitter: 0.03)
    }
    // Door and steps on the near side, little windows climbing round.
    let doorR = radius(plinthH) * cos(Float.pi / Float(n)) + 0.03 * u
    mesh.face(CastleMesh.archOutline(center: b + toward * doorR + up * plinthH, right: sideV, width: 0.75 * u,
                                     spring: 0.75 * u), Tone.darkWood, outward: toward, jitter: 0)
    mesh.block(base: b + toward * (R0 * 1.3 + 0.2 * u) - up * (0.1 * u), forward: toward, width: 1.1 * u,
               depth: 0.5 * u, height: 0.45 * u, Tone.stone * 0.85)
    var wy = plinthH + 2.0 * u, turn: Float = 0.9
    while wy < shaftTop - 0.9 * u {
      let a = atan2(toward.z, toward.x) + turn
      let dir = Vec3(cos(a), 0, sin(a))
      window(at: b + dir * (radius(wy) * 0.96) + up * wy, facing: dir, width: 0.3 * u, height: 0.5 * u)
      wy += 1.7 * u
      turn = -turn * 1.1
    }
    // Gallery with a rail.
    let top = b + up * shaftTop
    let gr = R1 * 1.55
    mesh.prism(base: top - up * (0.3 * u), r0: R1 * 1.02, r1: gr, height: 0.3 * u, sides: n, phase: ph, Tone.darkSteel,
               capColor: Tone.darkSteel * 1.2)
    let rail = (0 ... n).map { k -> Vec3 in
      let a = ph + 2 * Float.pi * Float(k) / Float(n)
      return top + Vec3(cos(a), 0, sin(a)) * (gr * 0.95)
    }
    for k in 0 ..< n { beam(rail[k], rail[k] + up * (0.5 * u), width: 0.06 * u, depth: 0.06 * u, side: up, PirateTone.black) }
    for (p, q) in zip(rail, rail.dropFirst()) {
      beam(p + up * (0.5 * u), q + up * (0.5 * u), width: 0.07 * u, depth: 0.07 * u, side: up, PirateTone.black)
    }
    // The lamp room: glowing glass between black mullions.
    let lr = R1 * 0.82
    mesh.prism(base: top, r0: lr, r1: lr, height: 0.25 * u, sides: 8, phase: ph, PirateTone.black)
    mesh.prism(base: top + up * (0.25 * u), r0: lr * 0.96, r1: lr * 0.96, height: lampH, sides: 8, phase: ph,
               PirateTone.lamp, topCap: false, jitter: 0.02)
    for k in 0 ..< 8 {
      let a = ph + 2 * Float.pi * Float(k) / 8
      let p = top + Vec3(cos(a), 0, sin(a)) * lr
      beam(p + up * (0.25 * u), p + up * (0.25 * u + lampH), width: 0.08 * u, depth: 0.08 * u, side: up, PirateTone.black)
    }
    let roofBase = top + up * (0.25 * u + lampH)
    mesh.prism(base: roofBase, r0: lr * 1.2, r1: lr * 1.2, height: 0.12 * u, sides: 8, phase: ph, main * 0.8,
               bottomCap: true)
    mesh.cone(base: roofBase + up * (0.12 * u), radius: lr * 1.2, height: roofH, sides: 8, phase: ph, main,
              bottomCap: false)
    let apex = roofBase + up * (0.12 * u + roofH)
    mesh.ball(center: apex + up * (0.12 * u), radius: 0.18 * u, sides: 6, Tone.gold)
    mesh.prism(base: apex + up * (0.25 * u), r0: 0.05 * u, r1: 0, height: 0.5 * u, sides: 4, PirateTone.black)
  }

  // MARK: Palms

  /// Leaning coconut palms along the stroke, fronds in the brush colour.
  mutating func piratePalms() {
    for (i, st) in stationsAlong(step: 2.8 * u, jitter: 0.6 * u, kind: 1030).enumerated() {
      piratePalm(at: st.p, index: i, scale: 1)
      if mesh.isFull { break }
    }
  }

  mutating func piratePalm(at p: Vec3, index i: Int, scale sc: Float, leaf: SIMD3<Float>? = nil) {
    let up = CastleMesh.up
    let k = u * sc
    let H = k * (3.4 + 1.4 * stable(1031, i))
    let lean = stable(1032, i) * 2 * .pi
    let ld = Vec3(cos(lean), 0, sin(lean))
    let bend = H * (0.22 + 0.18 * stable(1033, i))
    let leafC = (leaf ?? main) * (0.9 + 0.18 * stable(1034, i))
    mesh.prism(base: p - up * (0.05 * k), r0: 0.75 * k, r1: 0.35 * k, height: 0.2 * k, sides: 7, phase: lean,
               PirateTone.sand)
    func trunk(_ t: Float) -> Vec3 { p + up * (H * t) + ld * (bend * t * t) }
    let segs = 7
    for s in 0 ..< segs {
      let t0 = Float(s) / Float(segs), t1 = Float(s + 1) / Float(segs)
      let r = (0.22 - 0.08 * t0) * k
      mesh.cylinder(trunk(t0), trunk(t1) + (trunk(t1) - trunk(t0)) * 0.08, r0: r * 0.85, r1: r * 1.12, sides: 6,
                    Tone.wood * (s % 2 == 0 ? 1.12 : 0.92))
    }
    let top = trunk(1) + up * (0.05 * k)
    // Coconuts under the crown.
    for c in 0 ..< 3 {
      let a = lean + Float(c) * 2.1
      mesh.ball(center: top + Vec3(cos(a), 0, sin(a)) * (0.2 * k) - up * (0.15 * k), radius: 0.17 * k, sides: 5,
                phase: a, PirateTone.coconut)
    }
    // Fronds: arching blades, each a drooping V either side of its rib.
    let fronds = 7
    for f in 0 ..< fronds {
      let a = lean + 2 * Float.pi * (Float(f) + 0.3 * stable(1035, i * 8 + f)) / Float(fronds)
      let d = Vec3(cos(a), 0, sin(a))
      let sd = CastleMesh.right(of: d)
      let len = H * (0.45 + 0.15 * stable(1036, i * 8 + f))
      let rise = 0.35 + 0.25 * stable(1037, i * 8 + f)
      let steps = 5
      var prev: (c: Vec3, l: Vec3, r: Vec3)? = nil
      for j in 0 ... steps {
        let t = Float(j) / Float(steps)
        let c = top + d * (len * t) + up * (len * (rise * t - 0.85 * t * t))
        let w = len * 0.2 * sin(Float.pi * min(1, t * 0.9 + 0.1)) * (j % 2 == 0 ? 1 : 0.8)
        let l = c - sd * w - up * (w * 0.45), r = c + sd * w - up * (w * 0.45)
        if let prev {
          let shade = leafC * (f % 2 == 0 ? 1 : 0.9)
          mesh.doubleFace([prev.c, c, l, prev.l], shade * 0.92)
          mesh.doubleFace([prev.c, prev.r, r, c], shade)
        }
        prev = (c, l, r)
      }
    }
  }

  // MARK: Treasure

  /// A tap: an open chest of gold. A drawn trail: chest, a heap of gold with a spade, and X marks the spot.
  mutating func pirateTreasure() {
    for (i, st) in stationsAlong(step: 2.8 * u, jitter: 0.3 * u, kind: 1040).enumerated() {
      let f = path.groundLength > 0.3 * u ? CastleMesh.right(of: st.dir) : -facing
      switch i % 3 {
      case 0: pirateChest(at: st.p, facing: f, index: i)
      case 1: pirateGoldHeap(at: st.p, facing: f, index: i)
      default: pirateXMark(at: st.p, facing: st.dir, index: i)
      }
      if mesh.isFull { break }
    }
  }

  /// A chest in the brush colour, banded in iron, its lid thrown open over a heap of gold and gems.
  mutating func pirateChest(at p: Vec3, facing f0: Vec3, index i: Int, body: SIMD3<Float>? = nil, open: Float = 1.95) {
    let up = CastleMesh.up
    let f = CastleMesh.horizontal(f0), s = CastleMesh.right(of: f)
    let W: Float = 1.5 * u, D: Float = 1.0 * u, Hb: Float = 0.72 * u
    let wood = body ?? main
    mesh.block(base: p, forward: f, width: W, depth: D, height: Hb, wood, topColor: Tone.gold * 0.8)
    for x: Float in [-0.36, 0.36] {
      mesh.block(base: p + s * (x * W) - up * (0.01 * u), forward: f, width: 0.1 * u, depth: D + 0.05 * u,
                 height: Hb + 0.03 * u, Tone.darkSteel, jitter: 0)
    }
    for x: Float in [-1, 1] {
      for z: Float in [-1, 1] {
        mesh.block(base: p + s * (x * (W / 2 - 0.06 * u)) + f * (z * (D / 2 - 0.06 * u)) - up * (0.01 * u), forward: f,
                   width: 0.16 * u, depth: 0.16 * u, height: 0.2 * u, Tone.gold, jitter: 0)
      }
    }
    // Lock plate.
    mesh.block(base: p + f * (D / 2 + 0.01 * u) + up * (Hb - 0.32 * u), forward: f, width: 0.26 * u, depth: 0.04 * u,
               height: 0.3 * u, Tone.gold, jitter: 0)
    mesh.block(base: p + f * (D / 2 + 0.035 * u) + up * (Hb - 0.24 * u), forward: f, width: 0.06 * u, depth: 0.02 * u,
               height: 0.12 * u, PirateTone.black, jitter: 0)
    // Gold heaped above the rim, with gems.
    let rim = p + up * Hb
    mesh.cone(base: rim, radius: W * 0.42, height: 0.32 * u, sides: 8, phase: atan2(f.z, f.x), Tone.gold * 1.02,
              bottomCap: false, jitter: 0.1)
    for c in 0 ..< 7 {
      let a = stable(1041, i * 8 + c) * 2 * .pi, r = sqrt(stable(1042, i * 8 + c)) * W * 0.36
      let q = rim + Vec3(cos(a), 0, sin(a)) * r + up * (0.3 * u * (1 - r / (W * 0.42)) + 0.02 * u)
      if c < 4 {
        mesh.prism(base: q, r0: 0.13 * u, r1: 0.13 * u, height: 0.04 * u, sides: 7, phase: a, Tone.gold * 1.1)
      } else {
        mesh.ball(center: q + up * (0.06 * u), radius: 0.1 * u, sides: 4, phase: a,
                  pick(PirateTone.gems, stable(1043, i * 8 + c)), jitter: 0)
      }
    }
    // A string of pearls over the front edge.
    for k in 0 ..< 5 {
      let x = (Float(k) - 2) * 0.13 * u
      let sag = 0.12 * u * (1 - pow((Float(k) - 2) / 2, 2))
      mesh.ball(center: rim + s * x + f * (D / 2 + 0.05 * u) - up * (0.05 * u + sag), radius: 0.06 * u, sides: 4,
                PirateTone.bone * 1.02, jitter: 0)
    }
    // The lid: an arched barrel-top, hinged along the back edge and thrown open.
    let hinge = rim - f * (D / 2)
    let k = 5
    func lid(_ j: Int, _ x: Float) -> Vec3 {
      let a = Float.pi * Float(j) / Float(k)
      let zh = D / 2 - D / 2 * cos(a), y = D * 0.32 * sin(a)
      let z2 = zh * cos(open) - y * sin(open), y2 = zh * sin(open) + y * cos(open)
      return hinge + f * z2 + up * y2 + s * x
    }
    let centre: Vec3 = {
      let zh = D / 2
      return hinge + f * (zh * cos(open)) + up * (zh * sin(open))
    }()
    for j in 0 ..< k {
      let quad = [lid(j, -W / 2), lid(j + 1, -W / 2), lid(j + 1, W / 2), lid(j, W / 2)]
      let mid = quad.reduce(.zero, +) / 4
      mesh.face(quad, wood * (j % 2 == 0 ? 1 : 0.94), outward: mid - centre, jitter: 0)
    }
    for x: Float in [-1, 1] {
      mesh.face((0 ... k).map { lid($0, x * W / 2) }, wood * 0.85, outward: s * x, jitter: 0)
      for j in 0 ..< k {
        // Iron bands over the lid.
        let bx = x * 0.36 * W
        let a = lid(j, bx - 0.05 * u), b = lid(j + 1, bx - 0.05 * u), c = lid(j + 1, bx + 0.05 * u), d = lid(j, bx + 0.05 * u)
        let mid = (a + b + c + d) / 4
        let out = simd_normalize(mid - (centre + s * bx))
        mesh.face([a, b, c, d].map { $0 + out * (0.02 * u) }, Tone.darkSteel, outward: out, jitter: 0)
      }
    }
    let under = [lid(0, -W / 2), lid(k, -W / 2), lid(k, W / 2), lid(0, W / 2)]
    let underMid = under.reduce(.zero, +) / 4
    mesh.face(under, wood * 0.55, outward: underMid - lid(k / 2, 0), jitter: 0)
    // Coins spilled on the ground in front.
    for c in 0 ..< 6 {
      let a = (stable(1044, i * 8 + c) - 0.5) * 2.2, r = D * 0.75 + stable(1045, i * 8 + c) * 0.6 * u
      let dir = f * cos(a) + s * sin(a)
      mesh.prism(base: p + dir * r, r0: 0.13 * u, r1: 0.13 * u, height: 0.04 * u, sides: 7, phase: a, Tone.gold)
    }
  }

  /// A heap of gold coins with a spade stuck in it and a gem or two.
  mutating func pirateGoldHeap(at p: Vec3, facing f: Vec3, index i: Int) {
    let up = CastleMesh.up
    let s = CastleMesh.right(of: CastleMesh.horizontal(f))
    mesh.prism(base: p - up * (0.04 * u), r0: 1.0 * u, r1: 0.7 * u, height: 0.18 * u, sides: 9, PirateTone.sand * 0.9)
    mesh.cone(base: p + up * (0.12 * u), radius: 0.8 * u, height: 0.55 * u, sides: 8, phase: stable(1046, i) * 6,
              Tone.gold, bottomCap: false, jitter: 0.12)
    for c in 0 ..< 10 {
      let a = stable(1047, i * 16 + c) * 2 * .pi, r = (0.3 + 0.8 * stable(1048, i * 16 + c)) * u
      let h = max(0.12 * u, 0.12 * u + 0.55 * u * (1 - r / (0.8 * u)))
      let q = p + Vec3(cos(a), 0, sin(a)) * r + up * h
      if c < 7 {
        mesh.prism(base: q, r0: 0.13 * u, r1: 0.13 * u, height: 0.04 * u, sides: 7, phase: a, Tone.gold * 1.08)
      } else {
        mesh.ball(center: q + up * (0.06 * u), radius: 0.1 * u, sides: 4, phase: a,
                  pick(PirateTone.gems, stable(1049, i * 16 + c)), jitter: 0)
      }
    }
    // The spade, leaning out of the heap.
    let foot = p + up * (0.4 * u) + s * (0.15 * u)
    let lean = simd_normalize(up * 1.0 + s * 0.35 + CastleMesh.horizontal(f) * 0.15)
    let grip = foot + lean * (1.6 * u)
    beam(foot, grip, width: 0.08 * u, depth: 0.08 * u, side: s, Tone.wood)
    beam(grip - s * (0.15 * u), grip + s * (0.15 * u), width: 0.07 * u, depth: 0.07 * u, side: up, Tone.darkWood)
    let blade = simd_normalize(s - lean * simd_dot(s, lean))
    mesh.box(center: foot - lean * (0.2 * u), right: blade, up: lean, forward: simd_cross(blade, lean),
             half: Vec3(0.2 * u, 0.24 * u, 0.025 * u), Tone.steel)
  }

  /// A red X painted on the sand, a mound of dug earth beside it.
  mutating func pirateXMark(at p: Vec3, facing d: Vec3, index i: Int) {
    let up = CastleMesh.up
    let f = CastleMesh.horizontal(d), s = CastleMesh.right(of: f)
    mesh.prism(base: p - up * (0.04 * u), r0: 1.1 * u, r1: 1.0 * u, height: 0.08 * u, sides: 9, PirateTone.sand * 0.95)
    for diag: Float in [-1, 1] {
      let axis = simd_normalize(f + s * diag)
      mesh.block(base: p + up * (0.04 * u), forward: axis, width: 0.26 * u, depth: 1.5 * u, height: 0.04 * u,
                 PirateTone.red, jitter: 0)
    }
    let mound = p + s * (1.25 * u) + f * (0.2 * u)
    mesh.prism(base: mound - up * (0.04 * u), r0: 0.55 * u, r1: 0.25 * u, height: 0.35 * u, sides: 6,
               phase: stable(1050, i), Tone.dirt)
    mesh.ball(center: mound + up * (0.35 * u), radius: 0.18 * u, sides: 5, Tone.dirt * 0.9)
  }

  // MARK: Shack

  /// Beach shacks on short stilts along the stroke, boards in the brush colour, thatched roofs, a porch to the front.
  mutating func pirateShacks() {
    for (i, st) in stationsAlong(step: 5.5 * u, jitter: 0.3 * u, kind: 1060).enumerated() {
      let f = path.groundLength > 0.3 * u ? CastleMesh.right(of: st.dir) : -facing
      pirateShack(at: st.p, facing: f, index: i)
      if mesh.isFull { break }
    }
  }

  mutating func pirateShack(at p: Vec3, facing f0: Vec3, index i: Int) {
    let up = CastleMesh.up
    let f = CastleMesh.horizontal(f0), s = CastleMesh.right(of: f)
    let W: Float = 2.5 * u, D: Float = 2.1 * u, Hw: Float = 1.7 * u, stilt: Float = 0.5 * u
    let floorY = stilt + 0.15 * u
    // Stilts and the floor, which runs out in front as a porch.
    for x: Float in [-1, 1] {
      for z: Float in [-1, 0.2, 1.4] {
        let b = p + s * (x * (W / 2 + 0.1 * u)) + f * (z * D / 2)
        mesh.cylinder(b - up * (0.05 * u), b + up * floorY, r0: 0.11 * u, r1: 0.1 * u, sides: 5, Tone.darkWood)
      }
    }
    mesh.block(base: p + up * stilt + f * (0.4 * u), forward: f, width: W + 0.5 * u, depth: D + 1.3 * u,
               height: 0.15 * u, Tone.wood * 1.1, topColor: Tone.wood * 1.22)
    // Board walls with dark seams.
    let base = p + up * floorY - f * (0.15 * u)
    mesh.block(base: base, forward: f, width: W, depth: D, height: Hw, main)
    for side: Float in [-1, 1] {
      for k in 1 ..< 6 {
        let x = (Float(k) / 6 - 0.5) * W
        mesh.block(base: base + f * (side * (D / 2 + 0.005 * u)) + s * x, forward: f, width: 0.04 * u,
                   depth: 0.02 * u, height: Hw, main * 0.7, jitter: 0)
      }
      for k in 1 ..< 5 {
        let z = (Float(k) / 5 - 0.5) * D
        mesh.block(base: base + s * (side * (W / 2 + 0.005 * u)) + f * z, forward: f, width: 0.02 * u,
                   depth: 0.04 * u, height: Hw, main * 0.7, jitter: 0)
      }
    }
    // Door, a shuttered window, a lantern.
    let front = base + f * (D / 2 + 0.02 * u)
    mesh.block(base: front - s * (0.45 * u), forward: f, width: 0.7 * u, depth: 0.04 * u, height: 1.25 * u,
               Tone.darkWood, jitter: 0)
    mesh.block(base: front - s * (0.45 * u) + up * (0.6 * u) + f * (0.02 * u) + s * (0.22 * u), forward: f,
               width: 0.08 * u, depth: 0.04 * u, height: 0.08 * u, Tone.gold, jitter: 0)
    let win = front + s * (0.6 * u) + up * (0.75 * u)
    mesh.block(base: win, forward: f, width: 0.6 * u, depth: 0.04 * u, height: 0.55 * u, Tone.window, jitter: 0)
    for x: Float in [-1, 1] {
      mesh.block(base: win + s * (x * 0.48 * u) + f * (0.02 * u), forward: f, width: 0.3 * u, depth: 0.04 * u,
                 height: 0.6 * u, PirateTone.thatch * 0.8, jitter: 0)
    }
    let lantern = front + s * (0.1 * u) + up * (1.45 * u)
    beam(lantern - f * (0.02 * u), lantern + f * (0.35 * u), width: 0.05 * u, depth: 0.05 * u, side: s, Tone.darkSteel)
    mesh.block(base: lantern + f * (0.3 * u) - up * (0.3 * u), forward: f, width: 0.16 * u, depth: 0.16 * u,
               height: 0.22 * u, PirateTone.lamp, jitter: 0)
    // Porch posts carrying the roof's front overhang.
    for x: Float in [-1, 1] {
      let b = p + up * (stilt + 0.15 * u) + s * (x * (W / 2 + 0.1 * u)) + f * (D / 2 + 1.0 * u)
      beam(b, b + up * (Hw - 0.05 * u), width: 0.12 * u, depth: 0.12 * u, side: s, Tone.darkWood)
    }
    // Thatched roof: a hipped pyramid with a ragged fringe.
    let roofBase = base + up * Hw + f * (0.45 * u)
    let R = 0.5 * sqrt(W * W + (D + 1.1 * u) * (D + 1.1 * u)) * 1.15
    let ph = atan2(f.z, f.x) + .pi / 4
    mesh.prism(base: roofBase - up * (0.25 * u), r0: R * 1.02, r1: R * 0.95, height: 0.3 * u, sides: 4, phase: ph,
               PirateTone.thatch * 0.82, topCap: false, bottomCap: true)
    mesh.cone(base: roofBase + up * (0.05 * u), radius: R * 0.95, height: 1.4 * u, sides: 4, phase: ph,
              PirateTone.thatch, bottomCap: false)
    let ring = CastleMesh.ring(roofBase - up * (0.25 * u), R * 1.02, 4, ph)
    for k in 0 ..< 4 {
      let a = ring[k], b = ring[(k + 1) % 4]
      for t in 0 ..< 6 {
        let x0 = Float(t) / 6, x1 = Float(t + 1) / 6
        let q0 = a + (b - a) * x0, q1 = a + (b - a) * x1
        let drop = (q0 + q1) / 2 - up * (0.22 * u + 0.1 * u * stable(1061, i * 32 + k * 8 + t))
        mesh.doubleFace([q0, q1, drop], PirateTone.thatch * 0.75)
      }
    }
    mesh.cone(base: roofBase + up * (1.3 * u), radius: 0.22 * u, height: 0.35 * u, sides: 5, PirateTone.thatch * 0.7)
    // A barrel on the porch and a parrot on a post.
    let barrel = p + up * (stilt + 0.15 * u) + s * (-(W / 2 - 0.1 * u)) + f * (D / 2 + 0.5 * u)
    mesh.prism(base: barrel, r0: 0.25 * u, r1: 0.28 * u, height: 0.3 * u, sides: 7, Tone.wood)
    mesh.prism(base: barrel + up * (0.3 * u), r0: 0.28 * u, r1: 0.25 * u, height: 0.3 * u, sides: 7, Tone.wood,
               capColor: Tone.darkWood)
    let perch = p + up * (stilt + 0.15 * u + Hw - 0.05 * u) + s * (W / 2 + 0.1 * u) + f * (D / 2 + 1.0 * u)
    pirateParrot(at: perch + up * (0.08 * u), facing: f, index: i)
  }

  /// A little parrot standing on `p`.
  mutating func pirateParrot(at p: Vec3, facing f: Vec3, index i: Int) {
    let up = CastleMesh.up, s = CastleMesh.right(of: f)
    let red = PirateTone.red * 1.1, blue = SIMD3<Float>(0.2, 0.4, 0.9), yellow = SIMD3<Float>(0.98, 0.8, 0.2)
    mesh.box(center: p + up * (0.25 * u), right: s, up: simd_normalize(up + f * 0.25), forward: simd_normalize(f - up * 0.25),
             half: Vec3(0.11 * u, 0.2 * u, 0.12 * u), red)
    mesh.box(center: p + up * (0.52 * u) + f * (0.05 * u), right: s, forward: f, half: Vec3(0.1 * u, 0.1 * u, 0.1 * u), red)
    mesh.cone(base: p + up * (0.5 * u) + f * (0.15 * u), radius: 0.05 * u, height: 0.08 * u, sides: 4, yellow)
    for x: Float in [-1, 1] {
      mesh.box(center: p + up * (0.25 * u) + s * (x * 0.12 * u) - f * (0.03 * u), right: s, forward: f,
               half: Vec3(0.02 * u, 0.15 * u, 0.1 * u), blue, jitter: 0)
      mesh.box(center: p + up * (0.55 * u) + s * (x * 0.105 * u) + f * (0.08 * u), right: s, forward: f,
               half: Vec3(0.01 * u, 0.025 * u, 0.025 * u), PirateTone.black, jitter: 0)
    }
    beam(p + up * (0.12 * u) - f * (0.08 * u), p + up * (0.0 * u) - f * (0.4 * u), width: 0.12 * u, depth: 0.04 * u,
         side: s, blue)
  }

  // MARK: Beach

  /// A strip of sand along the stroke running down to the sea on its right, with rocks, shells, starfish and crabs.
  mutating func pirateBeach() {
    guard path.groundLength > 1 * u else { return }
    let up = CastleMesh.up
    let pts = path.resampled(spacing: 0.6 * u)
    let dirs = Self.headings(pts)
    let n = pts.count
    // Across the strip: x (modules, + is seawards) and height, then the band each segment paints.
    let xs: [Float] = [-2.4, -1.7, -0.6, 0.6, 1.4, 1.9, 2.15, 3.2, 4.1, 4.3]
    let ys: [Float] = [-0.05, 0.22, 0.34, 0.26, 0.1, 0.05, 0.05, 0.03, 0.03, -0.05]
    let wet = main * 0.8
    let bands: [SIMD3<Float>] = [main * 0.92, main, main * 1.04, main * 0.97, wet, PirateTone.foam,
                                 PirateTone.shallows, PirateTone.sea, PirateTone.sea * 0.9]
    func shift(_ i: Int, _ k: Int) -> Float {
      k == 0 ? -0.4 * u * smoothNoise(1070, i) : k >= 4 ? 0.7 * u * (smoothNoise(1071, i, width: 3) - 0.5) : 0
    }
    func at(_ i: Int, _ k: Int) -> Vec3 {
      pts[i] + CastleMesh.right(of: dirs[i]) * (xs[k] * u + shift(i, k)) + up * (ys[k] * u)
    }
    for i in 0 ..< n - 1 {
      for k in 0 ..< xs.count - 1 {
        let c = bands[k] * (k < 5 ? 0.96 + 0.08 * stable(1072, i * 10 + k) : 1)
        let out = k == 0 ? up - CastleMesh.right(of: dirs[i]) : up
        strip(at(i, k), at(i + 1, k), at(i + 1, k + 1), at(i, k + 1), c, outward: out)
      }
    }
    // Close both ends.
    for (i, sgn) in [(0, Float(-1)), (n - 1, Float(1))] {
      for k in 0 ..< xs.count - 1 {
        let a = at(i, k), b = at(i, k + 1)
        let fa = Vec3(a.x, pts[i].y - 0.05 * u, a.z), fb = Vec3(b.x, pts[i].y - 0.05 * u, b.z)
        guard a.y - fa.y > 1e-4 || b.y - fb.y > 1e-4 else { continue }
        mesh.face([a, b, fb, fa], k < 5 ? main * 0.8 : PirateTone.sea * 0.8, outward: dirs[i] * sgn, jitter: 0)
      }
    }
    func sandY(_ x: Float) -> Float {
      for k in 0 ..< xs.count - 1 where x <= xs[k + 1] {
        let t = (x - xs[k]) / (xs[k + 1] - xs[k])
        return (ys[k] + (ys[k + 1] - ys[k]) * max(0, min(1, t))) * u
      }
      return ys[ys.count - 1] * u
    }
    // Things washed up along the strip.
    let stations = CastlePath.stations(along: pts, step: 1.3 * u, start: 0.6 * u)
    for (j, st) in stations.enumerated() {
      let s = CastleMesh.right(of: st.dir)
      let x = -1.2 + 2.4 * stable(1073, j)
      let q = st.p + s * (x * u) + up * sandY(x)
      let kind = stable(1074, j)
      let spin = stable(1075, j) * 2 * .pi
      if kind < 0.3 {
        for r in 0 ..< 3 {
          let a = spin + Float(r) * 2.2
          let rr = u * (0.22 + 0.25 * stable(1076, j * 4 + r))
          mesh.ball(center: q + Vec3(cos(a), 0, sin(a)) * (0.35 * u * Float(min(r, 1))) + up * (rr * 0.3), radius: rr,
                    sides: 5, phase: a, Tone.rock * (0.85 + 0.3 * stable(1077, j * 4 + r)))
        }
      } else if kind < 0.5 {
        pirateStarfish(at: q + up * (0.01 * u), spin: spin, size: 0.35 * u,
                       pick([PirateTone.red * 1.1, SIMD3(0.98, 0.55, 0.2), SIMD3(0.95, 0.5, 0.65)], stable(1078, j)))
      } else if kind < 0.68 {
        for c in 0 ..< 2 {
          let a = spin + Float(c) * 2.5
          mesh.cone(base: q + Vec3(cos(a), 0, sin(a)) * (0.25 * u), radius: 0.12 * u, height: 0.2 * u, sides: 5,
                    phase: a, c == 0 ? PirateTone.bone : SIMD3(0.98, 0.78, 0.75))
        }
      } else if kind < 0.8 {
        pirateCrab(at: q, facing: Vec3(cos(spin), 0, sin(spin)))
      } else if x < -0.4 {
        // Dune grass on the dry side.
        for g in 0 ..< 4 {
          let a = spin + Float(g) * 1.6
          let b = q + Vec3(cos(a), 0, sin(a)) * (0.15 * u)
          mesh.cylinder(b, b + up * (0.55 * u) + Vec3(cos(a), 0, sin(a)) * (0.2 * u), r0: 0.06 * u, r1: 0, sides: 3,
                        SIMD3(0.55, 0.68, 0.3) * (0.9 + 0.2 * stable(1079, j * 4 + g)), caps: false)
        }
      }
      if mesh.isFull { break }
    }
  }

  /// A flat five-armed starfish.
  mutating func pirateStarfish(at c: Vec3, spin: Float, size r: Float, _ color: SIMD3<Float>) {
    let up = CastleMesh.up
    let hub = c + up * (0.06 * r)
    for k in 0 ..< 5 {
      let a = spin + 2 * Float.pi * Float(k) / 5
      let tip = c + Vec3(cos(a), 0, sin(a)) * r + up * (0.02 * r)
      let l = c + Vec3(cos(a - 0.63), 0, sin(a - 0.63)) * (r * 0.32), rr = c + Vec3(cos(a + 0.63), 0, sin(a + 0.63)) * (r * 0.32)
      mesh.face([hub, l, tip], color * 0.92, outward: up, jitter: 0)
      mesh.face([hub, tip, rr], color, outward: up, jitter: 0)
    }
  }

  /// A small red crab, claws up.
  mutating func pirateCrab(at p: Vec3, facing f: Vec3) {
    let up = CastleMesh.up, s = CastleMesh.right(of: f)
    let red = PirateTone.red * 1.15
    mesh.prism(base: p + up * (0.1 * u), r0: 0.24 * u, r1: 0.18 * u, height: 0.12 * u, sides: 6, phase: atan2(f.z, f.x),
               red)
    for x: Float in [-1, 1] {
      for k in 0 ..< 3 {
        let root = p + up * (0.14 * u) + s * (x * 0.18 * u) + f * ((Float(k) - 1) * 0.1 * u)
        beam(root, root + s * (x * 0.22 * u) - up * (0.14 * u), width: 0.04 * u, depth: 0.04 * u, side: f, red * 0.85)
      }
      let arm = p + up * (0.18 * u) + f * (0.18 * u) + s * (x * 0.12 * u)
      let claw = arm + f * (0.16 * u) + s * (x * 0.1 * u) + up * (0.12 * u)
      beam(arm, claw, width: 0.05 * u, depth: 0.05 * u, side: s, red * 0.9)
      mesh.box(center: claw + up * (0.03 * u), right: s, forward: f, half: Vec3(0.06 * u, 0.06 * u, 0.08 * u), red)
      let eye = p + up * (0.22 * u) + f * (0.14 * u) + s * (x * 0.07 * u)
      beam(eye, eye + up * (0.1 * u), width: 0.025 * u, depth: 0.025 * u, side: s, red)
      mesh.box(center: eye + up * (0.12 * u), right: s, forward: f, half: Vec3(0.03 * u, 0.03 * u, 0.03 * u),
               PirateTone.black, jitter: 0)
    }
  }

  // MARK: Skull rock

  /// A great rock carved by the sea into a skull, on an islet in a pool of sea, a palm on its crown.
  mutating func pirateSkullRocks() {
    for (i, st) in stationsAlong(step: 8 * u, jitter: 0.4 * u, kind: 1080).enumerated() {
      let f = path.groundLength > 0.3 * u ? CastleMesh.right(of: st.dir) : -facing
      pirateSkullRock(at: st.p, facing: f, index: i)
      if mesh.isFull { break }
    }
  }

  mutating func pirateSkullRock(at p: Vec3, facing f0: Vec3, index i: Int) {
    let fr = PirateFrame.level(p, facing: f0)
    let S = u * (2.2 + 0.4 * stable(1081, i))
    let rock = main
    pirateWater(at: p + fr.v * (0.03 * u), facing: fr.f, along: S * 2.1, across: S * 2.1, sides: 12)
    // The islet.
    mesh.prism(base: p - fr.v * (0.02 * u), r0: S * 1.45, r1: S * 1.15, height: S * 0.32, sides: 9,
               phase: stable(1082, i) * 6, rock * 0.75, capColor: PirateTone.sand * 0.92, jitter: 0.08)
    for k in 0 ..< 6 {
      let a = 2 * Float.pi * Float(k) / 6 + stable(1083, k + i * 8)
      let rr = S * (0.18 + 0.12 * stable(1084, k + i * 8))
      mesh.ball(center: p + Vec3(cos(a), 0, sin(a)) * (S * 1.45) + fr.v * (rr * 0.3), radius: rr, sides: 5, phase: a,
                rock * 0.7)
    }
    let y0 = S * 0.3
    func box(_ c: Vec3, _ h: Vec3, _ color: SIMD3<Float>, jitter: Float = 0.05) {
      mesh.box(center: fr.p(c.x, c.y, c.z), right: fr.s, up: fr.v, forward: fr.f, half: h, color, jitter: jitter)
    }
    // Jaw rising out of the islet, then the cranium and its dome.
    box(Vec3(0, y0 + 0.32 * S, 0.12 * S), Vec3(0.62 * S, 0.34 * S, 0.62 * S), rock * 0.95)
    let cb = y0 + 0.62 * S, ct = cb + 0.95 * S
    mesh.hexahedron(bottom: [fr.p(-0.9 * S, cb, -0.8 * S), fr.p(0.9 * S, cb, -0.8 * S), fr.p(0.9 * S, cb, 0.78 * S),
                             fr.p(-0.9 * S, cb, 0.78 * S)],
                    top: [fr.p(-0.92 * S, ct, -0.82 * S), fr.p(0.92 * S, ct, -0.82 * S), fr.p(0.92 * S, ct, 0.74 * S),
                          fr.p(-0.92 * S, ct, 0.74 * S)], rock, jitter: 0.06)
    let dt = ct + 0.55 * S
    mesh.hexahedron(bottom: [fr.p(-0.92 * S, ct, -0.82 * S), fr.p(0.92 * S, ct, -0.82 * S), fr.p(0.92 * S, ct, 0.74 * S),
                             fr.p(-0.92 * S, ct, 0.74 * S)],
                    top: [fr.p(-0.55 * S, dt, -0.55 * S), fr.p(0.55 * S, dt, -0.55 * S), fr.p(0.55 * S, dt, 0.4 * S),
                          fr.p(-0.55 * S, dt, 0.4 * S)], rock * 1.06, topColor: rock * 1.1, jitter: 0.06)
    // The face: deep eye sockets under a brow, a nose and a row of teeth.
    let zf = 0.78 * S
    let interp = { (y: Float) -> Float in zf + (0.74 * S - zf) * ((y - cb) / (ct - cb)) }
    for x: Float in [-1, 1] {
      let ey = cb + 0.5 * S
      let c = fr.p(x * 0.42 * S, ey, interp(ey) + 0.01 * u)
      let sock = (0 ..< 6).map { k -> Vec3 in
        let a = 2 * Float.pi * Float(k) / 6 + .pi / 6
        return c + fr.s * (cos(a) * 0.27 * S) + fr.v * (sin(a) * 0.25 * S)
      }
      mesh.face(sock, PirateTone.black, outward: fr.f, jitter: 0)
      box(Vec3(x * 0.42 * S, cb + 0.82 * S, interp(cb + 0.82 * S) + 0.04 * S), Vec3(0.34 * S, 0.07 * S, 0.08 * S),
          rock * 1.08)
    }
    let ny = cb + 0.16 * S
    let nz = interp(ny) + 0.01 * u
    mesh.face([fr.p(-0.13 * S, ny + 0.18 * S, nz), fr.p(0.13 * S, ny + 0.18 * S, nz), fr.p(0, ny - 0.04 * S, nz)],
              PirateTone.black, outward: fr.f, jitter: 0)
    let mouth = y0 + 0.5 * S
    box(Vec3(0, mouth, 0.74 * S), Vec3(0.48 * S, 0.035 * S, 0.02 * S), PirateTone.black, jitter: 0)
    for t in 0 ..< 5 {
      let x = (Float(t) - 2) * 0.19 * S
      box(Vec3(x, mouth + 0.12 * S, 0.76 * S), Vec3(0.075 * S, 0.09 * S, 0.03 * S), rock * 1.18)
      box(Vec3(x, mouth - 0.11 * S, 0.76 * S), Vec3(0.075 * S, 0.08 * S, 0.03 * S), rock * 1.12)
    }
    // Moss on the crown and a palm sprouting from it.
    for k in 0 ..< 4 {
      let a = stable(1085, i * 8 + k) * 2 * .pi
      let q = fr.p(cos(a) * 0.45 * S, dt - 0.08 * S, sin(a) * 0.35 * S - 0.1 * S)
      mesh.ball(center: q, radius: 0.18 * S, sides: 5, phase: a, PirateTone.leaf * (0.8 + 0.2 * stable(1086, k)))
    }
    piratePalm(at: fr.p(0.2 * S, dt, -0.2 * S), index: i + 50, scale: 0.55, leaf: PirateTone.leaf)
  }
}
