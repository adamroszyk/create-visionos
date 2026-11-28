// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// Coral Reef pieces: coral gardens, a kelp forest, a school of fish, anemones on rocks, a giant clam with its pearl,
// drifting jellyfish, a yellow submarine and a sunken ship. The brush colour paints each piece's living or main
// surface (coral, kelp, fish, anemones, the clam's mantle, the bells, the hull); sand, rock, shell and the reef's
// accent colours come from `ReefTone`. The shipwreck reuses the Pirate Cove hull and chest.

import simd
import PlumeMath

enum ReefTone {
  static let sand = SIMD3<Float>(0.92, 0.84, 0.64)
  static let rock = SIMD3<Float>(0.52, 0.47, 0.54)
  static let shell = SIMD3<Float>(0.96, 0.90, 0.80)
  static let pearl = SIMD3<Float>(0.99, 0.97, 0.95)
  static let bubble = SIMD3<Float>(0.82, 0.94, 1.0)
  static let glass = SIMD3<Float>(0.30, 0.55, 0.72)
  static let clown = SIMD3<Float>(0.99, 0.48, 0.10)
  /// Accent corals: coral pink, orange, violet, sunshine, teal, rose.
  static let corals: [SIMD3<Float>] = [
    SIMD3(0.98, 0.45, 0.42), SIMD3(0.99, 0.66, 0.26), SIMD3(0.62, 0.45, 0.92),
    SIMD3(0.99, 0.86, 0.36), SIMD3(0.32, 0.80, 0.74), SIMD3(0.95, 0.52, 0.75),
  ]
}

extension CastleBuilder {
  static let reefBuilders: [String: KitBuild] = [
    "reefCoral": { $0.reefCorals() },
    "reefKelp": { $0.reefKelp() },
    "reefFish": { $0.reefFishSchool() },
    "reefAnemones": { $0.reefAnemones() },
    "reefClam": { $0.reefClams() },
    "reefJellyfish": { $0.reefJellyfish() },
    "reefSubmarine": { $0.reefSubmarine() },
    "reefShipwreck": { $0.reefShipwrecks() },
  ]

  // MARK: Shared parts

  /// A low mound of sand under a piece.
  mutating func reefSand(at p: Vec3, radius r: Float, phase: Float = 0) {
    mesh.prism(base: p - CastleMesh.up * (0.04 * u), r0: r, r1: r * 0.8, height: 0.12 * u, sides: 9, phase: phase,
               ReefTone.sand, jitter: 0.04)
  }

  /// Points along the stroke every `step` in 3D (arc length), each with its tangent.
  func reefStations(_ pts: [Vec3], step: Float, start: Float) -> [(p: Vec3, t: Vec3, at: Float)] {
    guard pts.count >= 2 else { return [] }
    var out: [(Vec3, Vec3, Float)] = []
    var next = start, acc: Float = 0
    for (a, b) in zip(pts, pts.dropFirst()) {
      let seg = simd_distance(a, b)
      guard seg > 1e-6 else { continue }
      let t = (b - a) / seg
      while next <= acc + seg {
        out.append((a + (b - a) * ((next - acc) / seg), t, next))
        next += step
      }
      acc += seg
    }
    return out
  }

  /// A swimming frame for heading `t`: side `s` and back `v` (v points up as far as it can).
  static func reefFrame(_ t: Vec3) -> (s: Vec3, v: Vec3) {
    var s = simd_cross(CastleMesh.up, t)
    s = simd_length(s) > 1e-3 ? simd_normalize(s) : Vec3(1, 0, 0)
    var v = simd_normalize(simd_cross(t, s))
    if v.y < 0 { v = -v; s = -s }
    return (s, v)
  }

  /// One low-poly fish centred at `c`, nose along `t`, `L` long.
  mutating func reefFish(at c: Vec3, heading t: Vec3, side s: Vec3, back v: Vec3, length L: Float,
                         _ color: SIMD3<Float>, stripes: Bool = false, wiggle: Float = 0) {
    let belly = color * 0.45 + SIMD3(repeating: 0.55)
    let nose = c + t * (0.5 * L), tail = c - t * (0.4 * L)
    let top = c + v * (0.27 * L) + t * (0.04 * L), bot = c - v * (0.2 * L)
    let l = c - s * (0.12 * L) + v * (0.02 * L), r = c + s * (0.12 * L) + v * (0.02 * L)
    let back = color * 0.86
    let tris: [([Vec3], SIMD3<Float>)] = [
      ([nose, top, r], color), ([nose, r, bot], belly), ([nose, bot, l], belly), ([nose, l, top], color),
      ([tail, r, top], stripes ? Tone.plaster : back), ([tail, bot, r], belly * 0.92),
      ([tail, l, bot], belly * 0.92), ([tail, top, l], stripes ? Tone.plaster : back),
    ]
    for (tri, col) in tris {
      let fc = tri.reduce(.zero, +) / 3
      mesh.face(tri, col, outward: fc - c, jitter: 0.04)
    }
    // Tail fin, swung by `wiggle`, and a dorsal fin.
    let sw = s * (wiggle * 0.18 * L)
    mesh.doubleFace([tail + t * (0.06 * L), tail - t * (0.3 * L) + v * (0.22 * L) + sw, tail - t * (0.2 * L) + sw,
                     tail - t * (0.3 * L) - v * (0.2 * L) + sw], color * 1.08)
    mesh.doubleFace([top - t * (0.02 * L), top - t * (0.3 * L), top - t * (0.24 * L) + v * (0.13 * L)], color * 0.8)
    for x: Float in [-1, 1] {
      let e = c + t * (0.27 * L) + v * (0.06 * L) + s * (x * 0.068 * L)
      let k = 0.05 * L
      mesh.face([e - t * k, e - v * k, e + t * k, e + v * k], Tone.plaster, outward: s * x, jitter: 0)
      let e2 = e + s * (x * 0.004 * L)
      mesh.face([e2 - t * (k * 0.55), e2 - v * (k * 0.55), e2 + t * (k * 0.55), e2 + v * (k * 0.55)], Tone.window,
                outward: s * x, jitter: 0)
    }
  }

  // MARK: Coral

  /// Coral gardens along the stroke: staghorn, brain, fan and tube coral, the biggest in the brush colour.
  mutating func reefCorals() {
    for (i, st) in stationsAlong(step: 2.0 * u, jitter: 0.5 * u, kind: 1100).enumerated() {
      reefCoralClump(at: st.p, index: i)
      if mesh.isFull { break }
    }
  }

  mutating func reefCoralClump(at p: Vec3, index i: Int) {
    let up = CastleMesh.up
    let spin = stable(1101, i) * 2 * .pi
    reefSand(at: p, radius: 1.1 * u, phase: spin)
    let kind = Int(stable(1102, i) * 4)
    reefCoralPiece(kind, at: p + up * (0.06 * u), size: u * (1.0 + 0.3 * stable(1103, i)), spin: spin, index: i * 4,
                   main)
    // Two small companions in accent colours.
    for c in 0 ..< 2 {
      let a = spin + 2.4 + Float(c) * 2.0
      let q = p + Vec3(cos(a), 0, sin(a)) * (0.8 * u) + up * (0.06 * u)
      let col = pick(ReefTone.corals, stable(1104, i * 4 + c))
      reefCoralPiece((kind + 1 + c) % 4, at: q, size: u * 0.5, spin: a, index: i * 4 + c + 1, col)
    }
  }

  mutating func reefCoralPiece(_ kind: Int, at p: Vec3, size k: Float, spin: Float, index i: Int,
                               _ color: SIMD3<Float>) {
    let up = CastleMesh.up
    switch kind {
    case 0:
      // Staghorn: branches forking up and out, knobbly tips.
      mesh.ball(center: p + up * (0.15 * k), radius: 0.3 * k, sides: 5, phase: spin, color * 0.8)
      for b in 0 ..< 3 {
        let a = spin + 2 * Float.pi * Float(b) / 3 + stable(1110, i * 4 + b)
        let d = simd_normalize(Vec3(cos(a), 0, sin(a)) * 0.45 + up)
        reefBranch(from: p + up * (0.2 * k), d, length: 0.75 * k, radius: 0.16 * k, depth: 2, seed: i * 27 + b * 9,
                   color)
      }
    case 1:
      // Brain coral: a squat dome in ridged bands.
      let R = 0.7 * k
      let levels: [(Float, Float)] = [(1.0, 0.0), (1.04, 0.22), (0.92, 0.42), (0.7, 0.58), (0.38, 0.68)]
      for (j, (a, b)) in zip(levels, levels.dropFirst()).enumerated() {
        mesh.prism(base: p + up * (a.1 * R), r0: a.0 * R, r1: b.0 * R, height: (b.1 - a.1) * R, sides: 9,
                   phase: spin + Float(j) * 0.17, color * (j % 2 == 0 ? 1 : 0.84), topCap: j == 3, jitter: 0.06)
      }
      for g in 0 ..< 3 {
        let a = spin + Float(g) * 2.1
        let q0 = p + Vec3(cos(a), 0, sin(a)) * (R * 0.75) + up * (R * 0.45)
        let q1 = p + Vec3(cos(a + 0.9), 0, sin(a + 0.9)) * (R * 0.55) + up * (R * 0.6)
        beam(q0, q1, width: 0.06 * k, depth: 0.06 * k, side: up, color * 0.6)
      }
    case 2:
      // Sea fan: a lacy fan on a short stem, standing across the current.
      let d = Vec3(cos(spin), 0, sin(spin))
      let s = CastleMesh.right(of: d)
      let root = p + up * (0.3 * k)
      mesh.cylinder(p, root, r0: 0.08 * k, r1: 0.06 * k, sides: 4, color * 0.7)
      let R = 1.2 * k
      let ribs = 7
      var rim: [Vec3] = []
      for j in 0 ... ribs {
        let a = Float.pi * (0.12 + 0.76 * Float(j) / Float(ribs))
        let rr = R * (0.85 + 0.2 * stable(1111, i * 8 + j))
        rim.append(root + s * (cos(a) * rr) + up * (sin(a) * rr) + d * (0.12 * k * sin(Float(j) * 1.7)))
      }
      for j in 0 ..< ribs {
        let mid = (rim[j] + rim[j + 1]) / 2
        let inner = root + (mid - root) * 0.45
        mesh.doubleFace([root, rim[j], inner], color * 0.9)
        mesh.doubleFace([inner, rim[j], rim[j + 1]], color * (j % 2 == 0 ? 1.05 : 0.95))
        mesh.doubleFace([root, inner, rim[j + 1]], color * 0.82)
        beam(root, rim[j], width: 0.035 * k, depth: 0.05 * k, side: d, color * 0.6)
      }
    default:
      // Tube coral: a cluster of open pipes.
      for t in 0 ..< 6 {
        let a = spin + Float(t) * 1.15
        let rr = t == 0 ? 0 : (0.22 + 0.14 * stable(1112, i * 8 + t)) * k
        let q = p + Vec3(cos(a), 0, sin(a)) * rr
        let h = k * (0.5 + 0.8 * stable(1113, i * 8 + t)) * (t == 0 ? 1.3 : 1)
        let r = k * (0.13 + 0.06 * stable(1114, i * 8 + t))
        mesh.prism(base: q, r0: r * 0.9, r1: r * 1.15, height: h, sides: 6, phase: a, color * (0.9 + 0.15 * Float(t % 2)),
                   capColor: color * 0.35)
        mesh.prism(base: q + up * (h - 0.06 * k), r0: r * 1.18, r1: r * 1.22, height: 0.08 * k, sides: 6, phase: a,
                   color * 1.12, topCap: false)
      }
    }
  }

  mutating func reefBranch(from a: Vec3, _ d: Vec3, length len: Float, radius r: Float, depth: Int, seed: Int,
                           _ color: SIMD3<Float>) {
    let b = a + d * len
    mesh.cylinder(a, b, r0: r, r1: r * 0.8, sides: 5, phase: Float(seed), color, capColor: color * 1.1)
    guard depth > 0, !mesh.isFull else {
      mesh.ball(center: b, radius: r * 0.95, sides: 5, color * 1.18, jitter: 0.04)
      return
    }
    let (e1, e2) = CastleMesh.basis(around: d)
    let kids = stable(1115, seed) < 0.45 ? 3 : 2
    for k in 0 ..< kids {
      let ang = stable(1116, seed * 4 + k) * 2 * .pi + Float(k) * 2.4
      let side = e1 * cos(ang) + e2 * sin(ang)
      let nd = simd_normalize(d + side * 0.8 + CastleMesh.up * 0.3)
      reefBranch(from: b - d * (r * 0.3), nd, length: len * (0.7 + 0.15 * stable(1117, seed * 4 + k)),
                 radius: r * 0.78, depth: depth - 1, seed: seed * 3 + k + 1, color)
    }
  }

  // MARK: Kelp

  /// A kelp forest as tall as the stroke: swaying strands with blades and floats, on a rocky holdfast.
  mutating func reefKelp() {
    guard let (b, H) = upright(minimum: 3 * u) else { return }
    let up = CastleMesh.up
    reefSand(at: b, radius: 1.6 * u)
    for k in 0 ..< 5 {
      let a = stable(1120, k) * 2 * .pi
      let rr = u * (0.25 + 0.2 * stable(1121, k))
      mesh.ball(center: b + Vec3(cos(a), 0, sin(a)) * (0.9 * u * stable(1122, k)) + up * (rr * 0.4), radius: rr,
                sides: 5, phase: a, ReefTone.rock * (0.9 + 0.2 * stable(1123, k)))
    }
    let strands = 6
    let swayAngle = stable(1124, 0) * 2 * .pi
    for sIdx in 0 ..< strands {
      let a = 2 * Float.pi * (Float(sIdx) + stable(1125, sIdx)) / Float(strands)
      let root = sIdx == 0 ? b : b + Vec3(cos(a), 0, sin(a)) * (u * (0.4 + 0.5 * stable(1126, sIdx)))
      let h = H * (sIdx == 0 ? 1 : 0.6 + 0.35 * stable(1127, sIdx))
      let sway = Vec3(cos(swayAngle + 0.4 * stable(1128, sIdx)), 0, sin(swayAngle + 0.4 * stable(1128, sIdx)))
      let phase = stable(1129, sIdx) * 6
      let segs = max(5, Int(h / (0.55 * u)))
      let leaf = main * (0.85 + 0.25 * stable(1130, sIdx))
      func at(_ j: Int) -> Vec3 {
        let t = Float(j) / Float(segs)
        return root + up * (h * t) + sway * (sin(phase + t * 5) * 0.35 * u * t + 0.6 * u * t * t)
      }
      for j in 0 ..< segs {
        let p0 = at(j), p1 = at(j + 1)
        mesh.cylinder(p0, p1, r0: 0.07 * u, r1: 0.06 * u, sides: 4, phase: Float(j), main * 0.62, caps: false)
        guard j > 0 else { continue }
        // A blade on alternating sides, with a gas float at its root on every other node.
        let ba = a + (j % 2 == 0 ? 1.0 : -1.0) * 1.6 + stable(1131, sIdx * 64 + j) * 0.6
        let bd = Vec3(cos(ba), 0, sin(ba))
        let bs = CastleMesh.right(of: bd)
        let len = u * (0.75 + 0.35 * stable(1132, sIdx * 64 + j))
        let mid = p0 + bd * (len * 0.45) + up * (len * 0.35)
        let tip = p0 + bd * len + up * (len * 0.75)
        let w = 0.17 * u
        mesh.doubleFace([p0, mid - bs * w, tip, mid + bs * w], leaf * (j % 2 == 0 ? 1 : 0.9))
        if j % 2 == 1 {
          mesh.ball(center: p0 + bd * (0.08 * u), radius: 0.09 * u, sides: 4, SIMD3(0.78, 0.66, 0.30))
        }
      }
      // A long ribbon flowing off the top.
      let top = at(segs)
      let fl = sway * (0.9 * u) + up * (0.5 * u)
      let fs = CastleMesh.right(of: sway) * (0.16 * u)
      mesh.doubleFace([top, top + fl * 0.5 - fs, top + fl, top + fl * 0.5 + fs], leaf * 1.06)
      if mesh.isFull { return }
    }
  }

  // MARK: Fish

  /// A school of fish swimming the way the stroke was drawn, thickest in the middle of the run.
  mutating func reefFishSchool() {
    let pts = spine(spacing: 0.4 * u)
    guard pts.count >= 2 else { return }
    var total: Float = 0
    for (a, b) in zip(pts, pts.dropFirst()) { total += simd_distance(a, b) }
    guard total > 1.2 * u else { return }
    let count = min(110, max(4, Int(total / (0.24 * u))))
    let step = total / Float(count)
    let stations = reefStations(pts, step: step, start: step * 0.5)
    for (k, st) in stations.enumerated() {
      let at = st.at / total
      let spread = u * (0.35 + 1.05 * pow(sin(Float.pi * max(0.04, min(0.96, at))), 0.7))
      let (s, v) = Self.reefFrame(st.t)
      let a = stable(1140, k) * 2 * .pi, r = sqrt(stable(1141, k)) * spread
      let c = st.p + s * (cos(a) * r) + v * (sin(a) * r * 0.6) + st.t * ((stable(1142, k) - 0.5) * step)
      // A little yaw so the school is not drilled.
      let yaw = (stable(1143, k) - 0.5) * 0.5
      let t2 = simd_normalize(st.t * cos(yaw) + s * sin(yaw))
      let (s2, v2) = Self.reefFrame(t2)
      let L = u * (0.6 + 0.3 * stable(1144, k))
      reefFish(at: c, heading: t2, side: s2, back: v2, length: L, main * (0.92 + 0.14 * stable(1145, k)),
               wiggle: stable(1146, k) * 2 - 1)
      if mesh.isFull { break }
    }
  }

  // MARK: Anemones

  /// Rocks along the stroke crowned with anemones in the brush colour, urchins, starfish and the odd clownfish.
  mutating func reefAnemones() {
    guard path.groundLength > 0.5 * u else { return }
    let up = CastleMesh.up
    for (i, st) in stationsAlong(step: 1.5 * u, jitter: 0.45 * u, kind: 1150).enumerated() {
      let R = u * (0.5 + 0.4 * stable(1151, i))
      let spin = stable(1152, i) * 2 * .pi
      reefSand(at: st.p, radius: R * 1.5, phase: spin)
      // A lumpy rock: a squat block with a smaller one leaning on it.
      let rockC = ReefTone.rock * (0.9 + 0.2 * stable(1153, i))
      mesh.prism(base: st.p, r0: R, r1: R * 0.75, height: R * 0.9, sides: 6, phase: spin, rockC, jitter: 0.1)
      let side = Vec3(cos(spin + 2), 0, sin(spin + 2))
      mesh.ball(center: st.p + side * (R * 0.85) + up * (R * 0.3), radius: R * 0.45, sides: 5, phase: spin, rockC * 0.9)
      let top = st.p + up * (R * 0.9)
      let what = stable(1154, i)
      if what < 0.72 {
        reefAnemone(at: top, size: R * (1.1 + 0.3 * stable(1155, i)), spin: spin, index: i,
                    what < 0.12 ? pick(ReefTone.corals, stable(1156, i)) : main)
        if stable(1157, i) < 0.5 {
          let t = simd_normalize(Vec3(cos(spin + 1.2), 0.15, sin(spin + 1.2)))
          let (s, v) = Self.reefFrame(t)
          reefFish(at: top + up * (R * 1.1) + s * (R * 0.4), heading: t, side: s, back: v, length: 0.55 * u,
                   ReefTone.clown, stripes: true, wiggle: 0.6)
        }
      } else if what < 0.88 {
        // A sea urchin.
        let c = top + up * (0.15 * u)
        mesh.ball(center: c, radius: 0.24 * u, sides: 6, phase: spin, SIMD3(0.3, 0.16, 0.36))
        for k in 0 ..< 12 {
          let a = spin + Float(k) * 2.4, e = 0.9 * stable(1158, i * 16 + k) - 0.1
          let d = simd_normalize(Vec3(cos(a), e, sin(a)))
          mesh.cylinder(c + d * (0.15 * u), c + d * (0.55 * u), r0: 0.035 * u, r1: 0, sides: 3, SIMD3(0.36, 0.2, 0.44),
                        caps: false)
        }
      } else {
        reefCoralPiece(3, at: top - up * (0.05 * u), size: 0.55 * u, spin: spin, index: i,
                       pick(ReefTone.corals, stable(1159, i)))
      }
      if stable(1160, i) < 0.35 {
        // A starfish clinging to the rock's side.
        let d = Vec3(cos(spin - 1.4), 0, sin(spin - 1.4))
        reefStarfishUpright(at: st.p + d * (R * 0.88) + up * (R * 0.4), facing: d, size: 0.3 * u,
                              pick([SIMD3<Float>(0.98, 0.55, 0.2), SIMD3(0.9, 0.2, 0.25)], stable(1161, i)))
      }
      if mesh.isFull { break }
    }
  }

  /// An anemone on `p`: a short column and two rings of curling tentacles.
  mutating func reefAnemone(at p: Vec3, size a: Float, spin: Float, index i: Int, _ color: SIMD3<Float>) {
    let up = CastleMesh.up
    let colR = 0.26 * a, colH = 0.3 * a
    mesh.prism(base: p - up * (0.05 * a), r0: colR * 0.9, r1: colR * 1.1, height: colH, sides: 7, phase: spin,
               color * 0.65, capColor: color * 0.5)
    let disc = p + up * (colH - 0.05 * a)
    let tip = color * 0.4 + SIMD3(repeating: 0.6)
    for ringIdx in 0 ..< 2 {
      let n = ringIdx == 0 ? 11 : 6
      let r0 = ringIdx == 0 ? colR : colR * 0.45
      for k in 0 ..< n {
        let ang = spin + 2 * Float.pi * (Float(k) + 0.5 * Float(ringIdx)) / Float(n)
        let d = Vec3(cos(ang), 0, sin(ang))
        let root = disc + d * r0
        let reach = ringIdx == 0 ? 0.32 * a : 0.12 * a
        let lift = (ringIdx == 0 ? 0.32 : 0.45) * a * (0.85 + 0.3 * stable(1162, i * 32 + ringIdx * 16 + k))
        let mid = root + d * reach + up * lift
        let end = mid + d * (reach * 0.8) + up * (lift * 0.3)
        mesh.cylinder(root, mid, r0: 0.055 * a, r1: 0.04 * a, sides: 4, phase: ang, color, caps: false)
        mesh.cylinder(mid, end, r0: 0.04 * a, r1: 0, sides: 4, phase: ang, tip, caps: false)
      }
    }
  }

  /// A starfish flat against a vertical face that looks along `facing`.
  mutating func reefStarfishUpright(at c: Vec3, facing f: Vec3, size r: Float, _ color: SIMD3<Float>) {
    let s = CastleMesh.right(of: f), v = CastleMesh.up
    let hub = c + f * (0.08 * r)
    for k in 0 ..< 5 {
      let a = 2 * Float.pi * Float(k) / 5 + .pi / 2
      func dir(_ x: Float) -> Vec3 { s * cos(x) + v * sin(x) }
      let tip = c + dir(a) * r, l = c + dir(a - 0.63) * (r * 0.32), rr = c + dir(a + 0.63) * (r * 0.32)
      mesh.face([hub, l, tip], color * 0.92, outward: f, jitter: 0)
      mesh.face([hub, tip, rr], color, outward: f, jitter: 0)
    }
  }

  // MARK: Clam

  /// Giant clams along the stroke, open towards you, mantles in the brush colour and a pearl inside.
  mutating func reefClams() {
    for (i, st) in stationsAlong(step: 4.5 * u, jitter: 0.3 * u, kind: 1170).enumerated() {
      let f = path.groundLength > 0.3 * u ? CastleMesh.right(of: st.dir) : -facing
      reefClam(at: st.p, facing: f, index: i)
      if mesh.isFull { break }
    }
  }

  mutating func reefClam(at p: Vec3, facing f0: Vec3, index i: Int) {
    let up = CastleMesh.up
    let f = CastleMesh.horizontal(f0), s = CastleMesh.right(of: f)
    let Rr = u * (1.5 + 0.25 * stable(1171, i))
    reefSand(at: p + f * (0.2 * u), radius: Rr * 1.15)
    let hinge = p - f * (Rr * 0.5) + up * (0.32 * u)
    let ribs = 7
    let open: Float = 0.75
    // Rim points: ridges and valleys round the fan, from the left round the front to the right.
    func shell(_ lid: Bool) {
      var rim: [Vec3] = [], mid: [Vec3] = []
      let pts = 2 * ribs
      for j in 0 ... pts {
        let a = Float.pi * (0.08 + 0.84 * Float(j) / Float(pts))
        let dir = s * cos(a) + f * sin(a)
        let ridge = j % 2 == 1
        let r = Rr * (ridge ? 1.0 : 0.94)
        let bow: Float = lid ? 1 : -1
        rim.append(hinge + dir * r + up * (bow * (ridge ? 0.14 : 0.0) * u))
        mid.append(hinge + dir * (r * 0.55) + up * (bow * (ridge ? 0.5 : 0.4) * u))
      }
      func place(_ q: Vec3) -> Vec3 {
        guard lid else { return q }
        let rel = q - hinge
        let fz = simd_dot(rel, f), y = simd_dot(rel, up), x = simd_dot(rel, s)
        let z2 = fz * cos(open) - y * sin(open), y2 = fz * sin(open) + y * cos(open)
        return hinge + s * x + f * z2 + up * y2
      }
      let inside = place(hinge + f * (Rr * 0.45) + up * ((lid ? -0.4 : 0.6) * u))
      let H = place(hinge)
      for j in 0 ..< pts {
        let m0 = place(mid[j]), m1 = place(mid[j + 1]), r0 = place(rim[j]), r1 = place(rim[j + 1])
        let ridgeShade: Float = j % 2 == 0 ? 1.0 : 0.86
        let outC = ReefTone.shell * ridgeShade, inC = main * (j % 2 == 0 ? 1.0 : 0.88)
        for (n, tri) in [[H, m0, m1], [m0, r0, r1], [m0, r1, m1]].enumerated() {
          let fc = tri.reduce(.zero, +) / 3
          mesh.face(tri, outC, outward: fc - inside, jitter: 0.03)
          mesh.face(tri, n == 0 ? main * 0.7 : inC, outward: inside - fc, jitter: 0)
        }
      }
    }
    shell(false)
    shell(true)
    // The pearl, and a lip of mantle round it.
    let pearl = hinge + f * (Rr * 0.42) + up * (0.05 * u)
    mesh.ball(center: pearl + up * (0.3 * u), radius: 0.34 * u, sides: 8, ReefTone.pearl, jitter: 0.03)
    mesh.prism(base: pearl - up * (0.05 * u), r0: 0.5 * u, r1: 0.38 * u, height: 0.14 * u, sides: 8, main * 0.75)
    // Pebbles and a starfish on the sand.
    for k in 0 ..< 3 {
      let a = stable(1172, i * 4 + k) * 3 - 1.5
      let q = p + (f * cos(a) + s * sin(a)) * (Rr * 1.05)
      mesh.ball(center: q + up * (0.08 * u), radius: u * (0.12 + 0.1 * stable(1173, i * 4 + k)), sides: 5,
                ReefTone.rock * 1.1)
    }
    pirateStarfish(at: p + f * (Rr * 0.95) + s * (Rr * 0.6) + up * (0.09 * u), spin: stable(1174, i) * 6,
                   size: 0.32 * u, SIMD3(0.98, 0.55, 0.2))
  }

  // MARK: Jellyfish

  /// Jellyfish drifting along the stroke, bells in the brush colour, trailing frilled arms and tentacles.
  mutating func reefJellyfish() {
    let pts = spine(spacing: 0.4 * u)
    guard pts.count >= 2 else {
      if let p = path.raw.first { reefJelly(at: p, index: 0) }
      return
    }
    var total: Float = 0
    for (a, b) in zip(pts, pts.dropFirst()) { total += simd_distance(a, b) }
    let stations = total < 2.2 * u ? [(p: pts[pts.count / 2], t: Vec3(1, 0, 0), at: Float(0))]
      : reefStations(pts, step: 2.3 * u, start: 1.0 * u)
    for (i, st) in stations.enumerated() {
      let bob = (stable(1180, i) - 0.5) * 1.2 * u
      reefJelly(at: st.p + CastleMesh.up * bob, index: i)
      if mesh.isFull { break }
    }
  }

  mutating func reefJelly(at c: Vec3, index i: Int) {
    let up = CastleMesh.up
    let R = u * (0.75 + 0.35 * stable(1181, i))
    let n = 10
    let ph = stable(1182, i) * 2 * .pi
    let bell = main
    let pale = main * 0.55 + SIMD3(repeating: 0.45)
    let profile: [(Float, Float)] = [(1.0, 0), (0.98, 0.3), (0.86, 0.58), (0.62, 0.8), (0.3, 0.93)]
    for (j, (a, b)) in zip(profile, profile.dropFirst()).enumerated() {
      mesh.prism(base: c + up * (a.1 * R), r0: a.0 * R, r1: b.0 * R, height: (b.1 - a.1) * R, sides: n, phase: ph,
                 bell * (0.92 + 0.06 * Float(j)), topCap: j == 3, bottomCap: j == 0, capColor: bell * 1.1, jitter: 0.03)
    }
    // Spots on the crown.
    for k in 0 ..< 4 {
      let a = ph + Float(k) * 1.57 + 0.4
      let q = c + Vec3(cos(a), 0, sin(a)) * (R * 0.72) + up * (R * 0.74)
      mesh.ball(center: q, radius: 0.1 * R, sides: 4, pale, jitter: 0)
    }
    // Scalloped rim.
    let rim = CastleMesh.ring(c, R, n, ph)
    for k in 0 ..< n {
      let a = rim[k], b = rim[(k + 1) % n]
      let m = (a + b) / 2
      let drop = m + CastlePath.flat(m - c) * 0.12 - up * (0.22 * R)
      mesh.doubleFace([a, b, drop], bell * 0.85)
    }
    // Frilled oral arms twisting down from the middle.
    for arm in 0 ..< 4 {
      let a0 = ph + Float(arm) * 1.57
      let segs = 5
      var prev: (Vec3, Vec3)? = nil
      for j in 0 ... segs {
        let t = Float(j) / Float(segs)
        let a = a0 + t * 2.2
        let d = Vec3(cos(a), 0, sin(a))
        let ctr = c + d * (R * 0.2) - up * (R * (0.05 + 1.5 * t))
        let w = R * (0.2 - 0.1 * t)
        let e = CastleMesh.right(of: d) * w
        if let prev { mesh.doubleFace([prev.0, prev.1, ctr + e, ctr - e], pale * (j % 2 == 0 ? 1 : 0.9)) }
        prev = (ctr - e, ctr + e)
      }
    }
    // Long thin tentacles from the rim.
    for k in stride(from: 0, to: n, by: 1) {
      let a = rim[k] - CastlePath.flat(rim[k] - c) * 0.08
      let len = R * (2.0 + 0.8 * stable(1183, i * 16 + k))
      var p = a
      let sway = Vec3(cos(ph + Float(k)), 0, sin(ph + Float(k)))
      for j in 1 ... 3 {
        let q = a - up * (len * Float(j) / 3) + sway * (sin(Float(j) * 1.3 + Float(k)) * 0.12 * R)
        beam(p, q, width: 0.035 * u, depth: 0.035 * u, side: sway, pale * 1.05)
        p = q
      }
    }
  }

  // MARK: Submarine

  /// A submarine at the end of the stroke, heading on the way it was drawn, its trail of bubbles behind it.
  mutating func reefSubmarine() {
    let pts = spine(spacing: 0.35 * u)
    guard pts.count >= 2 else { return }
    var cum: [Float] = [0]
    for (a, b) in zip(pts, pts.dropFirst()) { cum.append(cum[cum.count - 1] + simd_distance(a, b)) }
    let total = cum[cum.count - 1]
    guard total > 1.5 * u else { return }
    let up = CastleMesh.up
    let Ls = min(max(total * 0.5, 3.5 * u), 6.5 * u)
    let R = Ls * 0.17
    // Heading from the last stretch of the stroke, kept nearly level like a real boat.
    let nose = pts[pts.count - 1]
    let backIdx = cum.firstIndex { $0 >= total - min(total * 0.5, 2 * u) } ?? 0
    var dir = nose - pts[backIdx]
    if simd_length(dir) < 1e-4 { dir = facing }
    let th = CastleMesh.horizontal(dir)
    let pitch = max(-0.3, min(0.3, asin(max(-1, min(1, simd_normalize(dir).y)))))
    let fw = simd_normalize(th * cos(pitch) + up * sin(pitch))
    let (s, v) = Self.reefFrame(fw)
    let tail = nose - fw * Ls
    func axis(_ z: Float) -> Vec3 { tail + fw * (z * Ls) }
    let zs: [Float] = [0, 0.06, 0.18, 0.3, 0.7, 0.84, 0.93, 0.98, 1.0]
    let rs: [Float] = [0.3, 0.62, 0.95, 1, 1, 0.95, 0.75, 0.42, 0.0]
    let phase = Float.pi / 10
    for k in 0 ..< zs.count - 1 {
      mesh.cylinder(axis(zs[k]), axis(zs[k + 1]), r0: rs[k] * R, r1: rs[k + 1] * R, sides: 10, phase: phase,
                    main * (k % 2 == 0 ? 1 : 0.96), caps: k == 0, capColor: main * 0.7, jitter: 0.02)
    }
    // Riveted bands.
    for z: Float in [0.3, 0.7] {
      mesh.cylinder(axis(z - 0.02), axis(z + 0.02), r0: R * 1.04, r1: R * 1.04, sides: 10, phase: phase, main * 0.72,
                    capColor: main * 0.72)
    }
    // Conning tower with a hatch and a periscope.
    let towerBase = axis(0.56) + v * (R * 0.75)
    let tH = R * 0.9
    mesh.box(center: towerBase + v * (tH / 2), right: s, up: v, forward: fw, half: Vec3(R * 0.36, tH / 2, R * 0.7),
             main * 0.94, topColor: main * 0.8)
    mesh.box(center: towerBase + v * (tH / 2) + fw * (R * 0.7), right: s, up: v, forward: fw,
             half: Vec3(R * 0.25, tH / 2 * 0.95, R * 0.12), main * 0.9)
    mesh.cylinder(towerBase + v * tH, towerBase + v * (tH + 0.1 * R) - fw * (R * 0.2), r0: R * 0.2, r1: R * 0.2,
                  sides: 7, Tone.darkSteel)
    let scopeTop = towerBase + v * (tH + R * 0.9) + fw * (R * 0.25)
    mesh.cylinder(towerBase + v * tH + fw * (R * 0.25), scopeTop, r0: 0.06 * R, r1: 0.06 * R, sides: 5, Tone.darkSteel)
    mesh.cylinder(scopeTop - fw * (0.05 * R), scopeTop + fw * (0.3 * R), r0: 0.08 * R, r1: 0.08 * R, sides: 5,
                  Tone.darkSteel, capColor: ReefTone.glass)
    for x: Float in [-1, 1] {
      for y: Float in [0.35, 0.6] {
        mesh.box(center: towerBase + v * (y * tH) + s * (x * R * 0.37) + fw * (R * 0.2), right: s, up: v, forward: fw,
                 half: Vec3(0.02 * R, 0.08 * R, 0.08 * R), ReefTone.glass, jitter: 0)
      }
    }
    // Portholes along both sides: brass rims round blue glass.
    for z: Float in [0.38, 0.48, 0.58, 0.68, 0.78] {
      for x: Float in [-1, 1] {
        let c = axis(z) + s * (x * R * 0.92)
        mesh.cylinder(c, c + s * (x * R * 0.14), r0: R * 0.2, r1: R * 0.2, sides: 8, Tone.gold, capColor: Tone.gold)
        mesh.cylinder(c + s * (x * R * 0.1), c + s * (x * R * 0.16), r0: R * 0.13, r1: R * 0.13, sides: 8,
                      ReefTone.glass, capColor: ReefTone.glass * 1.2)
      }
    }
    // Searchlight on the bow.
    let lamp = axis(0.86) + v * (R * 0.82)
    mesh.cylinder(lamp - fw * (0.15 * R), lamp + fw * (0.2 * R), r0: 0.16 * R, r1: 0.2 * R, sides: 7, Tone.darkSteel,
                  capColor: PirateTone.lamp)
    // Fins and the propeller.
    let fin = axis(0.1)
    for x: Float in [-1, 1] {
      mesh.box(center: fin + s * (x * R * 0.75), right: s, up: v, forward: fw, half: Vec3(R * 0.45, R * 0.05, R * 0.32),
               main * 0.78)
      mesh.box(center: axis(0.78) + s * (x * R * 1.0), right: s, up: v, forward: fw,
               half: Vec3(R * 0.22, R * 0.04, R * 0.2), main * 0.78)
    }
    mesh.box(center: fin + v * (R * 0.75), right: s, up: v, forward: fw, half: Vec3(R * 0.05, R * 0.5, R * 0.32),
             main * 0.78)
    let hub = tail - fw * (R * 0.2)
    mesh.cylinder(tail + fw * (0.05 * R), hub - fw * (0.12 * R), r0: R * 0.16, r1: R * 0.1, sides: 6, Tone.darkSteel)
    for b in 0 ..< 4 {
      let a = Float(b) * .pi / 2 + 0.4
      let d = s * cos(a) + v * sin(a)
      let w = simd_cross(fw, d)
      mesh.box(center: hub + d * (R * 0.36), right: d, up: simd_normalize(w * 0.85 + fw * 0.5),
               forward: simd_normalize(simd_cross(d, simd_normalize(w * 0.85 + fw * 0.5))),
               half: Vec3(R * 0.26, R * 0.12, R * 0.025), Tone.gold * 0.9)
    }
    // Bubbles along the course behind it, drifting up the further back they are.
    let trailEnd = total - Ls - R * 0.4
    guard trailEnd > 0.3 * u else { return }
    let bubbles = reefStations(pts, step: 0.32 * u, start: 0.1 * u)
    for (k, st) in bubbles.enumerated() where st.at < trailEnd {
      let age = 1 - st.at / trailEnd
      let (bs, bv) = Self.reefFrame(st.t)
      let a = stable(1190, k) * 2 * .pi
      let off = (bs * cos(a) + bv * sin(a)) * (0.3 * u * stable(1191, k))
      let r = u * (0.07 + 0.14 * stable(1192, k)) * (0.6 + 0.6 * (1 - age))
      mesh.ball(center: st.p + off + up * (age * 0.8 * u), radius: r, sides: 5, phase: a, ReefTone.bubble, jitter: 0.03)
      if stable(1193, k) < 0.3 {
        mesh.ball(center: st.p + off + up * (age * 0.8 * u + r * 2.2), radius: r * 0.5, sides: 4, ReefTone.bubble,
                  jitter: 0)
      }
      if mesh.isFull { break }
    }
  }

  // MARK: Shipwreck

  /// Sunken ships along the stroke: a hull in the brush colour heeled over in the sand, holed, its masts broken,
  /// grown over with coral and weed, a chest of gold spilling beside it.
  mutating func reefShipwrecks() {
    for (i, st) in stationsAlong(step: 10 * u, jitter: 0.3 * u, kind: 1200).enumerated() {
      reefShipwreck(at: st.p, heading: st.dir, index: i)
      if mesh.isFull { break }
    }
  }

  mutating func reefShipwreck(at p: Vec3, heading d: Vec3, index i: Int) {
    let up = CastleMesh.up
    let level = PirateFrame.level(p + up * (0.12 * u), facing: d)
    let roll: Float = 0.34 * (stable(1201, i) < 0.5 ? 1 : -1)
    let rs: Float = roll > 0 ? 1 : -1
    let fr = level.tilted(roll: roll, pitch: 0.05)
    let L = 7 * u, B = 2.3 * u, deck: Float = 1.0 * u
    let wood = main
    pirateHull(fr, length: L, beam: B, deck: deck, keel: -0.45 * u, hull: wood, stripe: wood * 0.78, bottom: wood * 0.7,
               holes: 5 ... 7, inside: true)
    // Sand drifted against the hull.
    for k in 0 ..< 5 {
      let z = (Float(k) / 4 - 0.5) * L * 0.95
      let side: Float = k % 2 == 0 ? 1 : -1
      let c = level.p(side * B * 0.45, 0, z)
      mesh.prism(base: Vec3(c.x, p.y - 0.04 * u, c.z), r0: u * (1.2 + 0.4 * stable(1202, i * 8 + k)), r1: 0.7 * u,
                 height: 0.42 * u, sides: 7, phase: Float(k), ReefTone.sand * (0.95 + 0.06 * stable(1203, k)))
    }
    reefSand(at: p, radius: L * 0.55)
    // Broken masts: a stump with a tattered sail, and one fallen across the deck to the sand.
    let stump = fr.p(0, deck, -L * 0.04)
    let stumpTop = stump + fr.v * (2.8 * u)
    mesh.cylinder(stump, stumpTop, r0: 0.14 * u, r1: 0.11 * u, sides: 6, wood * 0.8)
    mesh.cylinder(stumpTop, stumpTop + fr.v * (0.35 * u) + fr.f * (0.1 * u), r0: 0.11 * u, r1: 0, sides: 6, wood * 0.7,
                  caps: false)
    let yard = stump + fr.v * (2.2 * u)
    beam(yard - fr.s * (1.0 * u) - fr.v * (0.25 * u), yard + fr.s * (1.2 * u) + fr.v * (0.15 * u), width: 0.1 * u,
         depth: 0.1 * u, side: fr.v, wood * 0.75)
    let rag = Tone.plaster * 0.78
    mesh.doubleFace([yard - fr.s * (0.9 * u) - fr.v * (0.22 * u), yard + fr.s * (0.2 * u), yard - fr.s * (0.3 * u) - fr.v * (1.4 * u)],
                    rag)
    mesh.doubleFace([yard + fr.s * (0.3 * u), yard + fr.s * (1.1 * u) + fr.v * (0.12 * u),
                     yard + fr.s * (0.8 * u) - fr.v * (0.9 * u) + fr.f * (0.1 * u)], rag * 0.92)
    let fallFoot = fr.p(0, deck, L * 0.2)
    let fallEnd = level.p(-rs * 3.2 * u, 0.15 * u, L * 0.42)
    mesh.cylinder(fallFoot, fallEnd, r0: 0.13 * u, r1: 0.09 * u, sides: 6, wood * 0.75)
    // Growth: weed rising from the deck, coral and barnacles on the hull.
    for k in 0 ..< 4 {
      let z = (stable(1204, i * 8 + k) - 0.5) * L * 0.6
      let root = fr.p((stable(1205, i * 8 + k) - 0.5) * B * 0.6, deck, z)
      let h = u * (1.4 + 1.2 * stable(1206, i * 8 + k))
      let sway = level.f * cos(Float(k) * 1.7) + level.s * sin(Float(k) * 1.7)
      var prev = root
      for j in 1 ... 4 {
        let t = Float(j) / 4
        let q = root + up * (h * t) + sway * (sin(t * 4 + Float(k)) * 0.25 * u)
        let e = CastleMesh.right(of: sway) * (0.12 * u)
        mesh.doubleFace([prev - e, prev + e, q + e * 0.7, q - e * 0.7], SIMD3(0.36, 0.56, 0.24) * (0.9 + 0.1 * Float(j % 2)))
        prev = q
      }
    }
    for k in 0 ..< 5 {
      let t = (stable(1207, i * 8 + k) - 0.5) * 1.4
      let x = (k % 2 == 0 ? 1 : -1) * pirateHullWidth(t, beam: B) * 1.02
      let q = fr.p(x, deck * (0.2 + 0.5 * stable(1208, i * 8 + k)), t * L / 2)
      let col = pick(ReefTone.corals, stable(1209, i * 8 + k))
      if k < 3 {
        mesh.ball(center: q, radius: u * (0.2 + 0.12 * stable(1210, k)), sides: 5, col)
      } else {
        for b in 0 ..< 4 {
          let o = fr.d(0, (Float(b % 2) - 0.5) * 0.3 * u, (Float(b / 2) - 0.5) * 0.3 * u)
          mesh.cone(base: q + o, radius: 0.08 * u, height: 0.1 * u, sides: 5, Tone.plaster * 0.9)
        }
      }
    }
    // A chest of gold spilled on the sand beside the hole, and two fish nosing round the mast.
    let chestAt = level.p(B * 1.15 * rs, -0.12 * u, -L * 0.05)
    pirateChest(at: Vec3(chestAt.x, p.y, chestAt.z), facing: level.s * rs + level.f * 0.3, index: i,
                body: SIMD3(0.5, 0.32, 0.2), open: 1.6)
    for k in 0 ..< 2 {
      let a = Float(k) * 2.6 + stable(1211, i) * 3
      let c = stumpTop - fr.v * (0.8 * u + Float(k) * 0.6 * u) + level.s * (cos(a) * 1.0 * u) + level.f * (sin(a) * 1.0 * u)
      let t = simd_normalize(level.s * -sin(a) + level.f * cos(a))
      let (s, v) = Self.reefFrame(t)
      reefFish(at: c, heading: t, side: s, back: v, length: 0.6 * u, pick(ReefTone.corals, stable(1212, i * 2 + k)),
               wiggle: 0.5)
    }
  }
}
