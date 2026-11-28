// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// Castle pieces: the camp and the road. Pavilion tents, market stalls, carts, trebuchets and mounted knights.

import simd
import PlumeMath

extension CastleBuilder {
  // MARK: Tents

  /// Round pavilions along the stroke, striped in the brush colour and cream, door facing out to the stroke's right.
  mutating func tents() {
    for (i, st) in stationsAlong(step: 3.4 * u, jitter: 0.5 * u, kind: 90).enumerated() {
      tent(at: st.p, facing: CastleMesh.right(of: st.dir), index: i)
      if mesh.isFull { break }
    }
  }

  mutating func tent(at p: Vec3, facing f: Vec3, index i: Int) {
    let up = CastleMesh.up
    let n = 10
    let R = u * (1.15 + 0.4 * stable(92, i))
    let hw = u * (1.1 + 0.3 * stable(93, i))
    let peak = R * (0.95 + 0.25 * stable(94, i))
    let ph = atan2(f.z, f.x) - .pi / Float(n)
    let stripeB = stable(95, i) < 0.5 ? Tone.plaster : Tone.gold * 0.95
    func color(_ k: Int) -> SIMD3<Float> { k % 2 == 0 ? main : stripeB }
    let lo = CastleMesh.ring(p - up * (0.05 * u), R, n, ph)
    let hi = CastleMesh.ring(p + up * hw, R * 0.97, n, ph)
    let eave = CastleMesh.ring(p + up * (hw - 0.05 * u), R * 1.14, n, ph)
    let apex = p + up * (hw + peak)
    for k in 0 ..< n {
      let j = (k + 1) % n
      let mid = (lo[k] + lo[j]) / 2
      mesh.face([lo[k], lo[j], hi[j], hi[k]], color(k), outward: CastlePath.flat(mid - p), jitter: 0.03)
      mesh.face([eave[k], eave[j], apex], color(k) * 1.04, outward: CastlePath.flat(mid - p) + up, jitter: 0.03)
      // A scalloped valance under the roof edge.
      let drop = (eave[k] + eave[j]) / 2 - up * (0.32 * u)
      mesh.doubleFace([eave[k], eave[j], drop], color(k + 1) * 0.95)
    }
    mesh.face(eave, color(1) * 0.7, outward: -up, jitter: 0)
    // The door: a dark flap on the front panel.
    let doorBase = p + f * (R * cos(Float.pi / Float(n)) + 0.02 * u)
    let r = CastleMesh.right(of: f)
    mesh.face([doorBase - r * (0.35 * u), doorBase + r * (0.35 * u), doorBase + up * (hw * 0.85)], Tone.window,
              outward: f, jitter: 0)
    mesh.face([doorBase + r * (0.35 * u) + f * (0.01 * u), doorBase + r * (0.55 * u) + f * (0.01 * u),
               doorBase + up * (hw * 0.85) + f * (0.01 * u)], stripeB * 0.9, outward: f, jitter: 0)
    // Pole and pennant.
    pennant(on: apex - up * (0.1 * u), toward: r, height: 1.3 * u, pick(Tone.flags, stable(91, i)))
    mesh.prism(base: apex - up * (0.05 * u), r0: 0.1 * u, r1: 0, height: 0.2 * u, sides: 4, Tone.gold)
  }

  // MARK: Market

  /// Market stalls along the street: counters with crates of produce under striped awnings.
  mutating func market() {
    for (i, st) in stationsAlong(step: 3.2 * u, jitter: 0.1 * u, kind: 100).enumerated() {
      stall(at: st.p, along: st.dir, index: i)
      if mesh.isFull { break }
    }
  }

  mutating func stall(at p: Vec3, along d: Vec3, index i: Int) {
    let up = CastleMesh.up
    let f = CastleMesh.right(of: d)
    let hw: Float = 1.35 * u
    // Counter.
    mesh.block(base: p + f * (0.45 * u), forward: f, width: 2.4 * u, depth: 0.85 * u, height: 1.0 * u, Tone.wood,
               topColor: Tone.wood * 1.18)
    mesh.block(base: p + f * (0.88 * u) + up * (0.15 * u), forward: f, width: 2.2 * u, depth: 0.02 * u,
               height: 0.7 * u, Tone.darkWood, jitter: 0)
    // Posts: lower at the front so the awning slopes towards the street.
    let front: Float = 2.05 * u, back: Float = 2.55 * u
    for x: Float in [-1, 1] {
      beam(p + d * (x * hw) + f * (1.0 * u), p + d * (x * hw) + f * (1.0 * u) + up * front, width: 0.13 * u,
           depth: 0.13 * u, side: d, Tone.darkWood)
      beam(p + d * (x * hw) - f * (0.75 * u), p + d * (x * hw) - f * (0.75 * u) + up * back, width: 0.13 * u,
           depth: 0.13 * u, side: d, Tone.darkWood)
    }
    // Striped awning with a scalloped front edge.
    let stripes = 6
    let a0 = -f * (0.95 * u) + up * (back + 0.05 * u), a1 = f * (1.45 * u) + up * (front - 0.1 * u)
    let stripe2 = stable(101, i) < 0.5 ? Tone.plaster : Tone.gold * 0.95
    for k in 0 ..< stripes {
      let x0 = -hw - 0.15 * u + (2 * hw + 0.3 * u) * Float(k) / Float(stripes)
      let x1 = -hw - 0.15 * u + (2 * hw + 0.3 * u) * Float(k + 1) / Float(stripes)
      let c = k % 2 == 0 ? main : stripe2
      mesh.doubleFace([p + d * x0 + a0, p + d * x1 + a0, p + d * x1 + a1, p + d * x0 + a1], c)
      mesh.doubleFace([p + d * x0 + a1, p + d * x1 + a1, p + d * ((x0 + x1) / 2) + a1 - up * (0.3 * u)], c * 0.92)
    }
    // Crates of produce on the counter, a barrel and a sack beside it.
    let produce: [SIMD3<Float>] = [SIMD3(0.85, 0.2, 0.15), SIMD3(0.95, 0.6, 0.15), SIMD3(0.95, 0.85, 0.3),
                                   SIMD3(0.45, 0.7, 0.25), SIMD3(0.5, 0.25, 0.5)]
    for c in 0 ..< 3 {
      let cc = p + d * ((Float(c) - 1) * 0.75 * u) + f * (0.45 * u) + up * (1.0 * u)
      mesh.block(base: cc, forward: f, width: 0.62 * u, depth: 0.55 * u, height: 0.2 * u, Tone.wood * 0.9,
                 topColor: Tone.darkWood, jitter: 0)
      let fruit = pick(produce, stable(102, i * 3 + c))
      for fx in 0 ..< 3 {
        for fz in 0 ..< 2 {
          let q = cc + d * ((Float(fx) - 1) * 0.18 * u) + f * ((Float(fz) - 0.5) * 0.2 * u) + up * (0.24 * u)
          mesh.ball(center: q, radius: 0.1 * u, phase: Float(fx + fz), fruit * (0.9 + 0.2 * stable(103, fx * 2 + fz + c)))
        }
      }
    }
    let barrel = p + d * (hw + 0.55 * u) + f * (0.6 * u)
    mesh.prism(base: barrel, r0: 0.3 * u, r1: 0.34 * u, height: 0.4 * u, sides: 8, Tone.wood)
    mesh.prism(base: barrel + up * (0.4 * u), r0: 0.34 * u, r1: 0.3 * u, height: 0.4 * u, sides: 8, Tone.wood,
               capColor: Tone.darkWood)
    for y: Float in [0.15, 0.62] {
      mesh.prism(base: barrel + up * (y * u), r0: 0.33 * u, r1: 0.35 * u, height: 0.06 * u, sides: 8, Tone.darkSteel,
                 topCap: false)
    }
    if stable(104, i) < 0.6 {
      let sack = p - d * (hw + 0.45 * u) + f * (0.7 * u)
      mesh.prism(base: sack, r0: 0.3 * u, r1: 0.26 * u, height: 0.45 * u, sides: 6, Tone.plaster * 0.85)
      mesh.prism(base: sack + up * (0.45 * u), r0: 0.26 * u, r1: 0.08 * u, height: 0.2 * u, sides: 6, Tone.plaster * 0.8)
    }
  }

  // MARK: Cart

  /// Carts along the stroke, heading the way it was drawn, with a covered load (or sacks) in the brush colour.
  mutating func carts() {
    for (i, st) in stationsAlong(step: 4.5 * u, jitter: 0.3 * u, kind: 110).enumerated() {
      cart(at: st.p, heading: st.dir, index: i)
      if mesh.isFull { break }
    }
  }

  mutating func cart(at p: Vec3, heading d: Vec3, index i: Int) {
    let up = CastleMesh.up
    let s = CastleMesh.right(of: d)
    let R: Float = 0.62 * u
    for side: Float in [-1, 1] {
      mesh.wheel(center: p + s * (side * 0.95 * u) + up * R, axle: s, radius: R, width: 0.16 * u, Tone.wood,
                 hub: Tone.darkSteel)
    }
    // Axle, bed and boards.
    mesh.cylinder(p + up * R - s * (0.95 * u), p + up * R + s * (0.95 * u), r0: 0.07 * u, r1: 0.07 * u, sides: 5,
                  Tone.darkWood)
    let bed = p + up * (R + 0.12 * u)
    mesh.block(base: bed, forward: d, width: 1.55 * u, depth: 2.6 * u, height: 0.2 * u, Tone.wood, topColor: Tone.wood * 1.1)
    for side: Float in [-1, 1] {
      mesh.block(base: bed + s * (side * 0.72 * u) + up * (0.2 * u), forward: d, width: 0.1 * u, depth: 2.6 * u,
                 height: 0.42 * u, Tone.wood * 0.92)
      mesh.block(base: bed + d * (side * 1.25 * u) + up * (0.2 * u), forward: d, width: 1.55 * u, depth: 0.1 * u,
                 height: 0.42 * u, Tone.wood * 0.92)
      // Shafts for the horse.
      let root = bed + d * (1.25 * u) + s * (side * 0.55 * u) + up * (0.1 * u)
      beam(root, root + d * (2.0 * u) - up * (0.35 * u), width: 0.1 * u, depth: 0.1 * u, side: s, Tone.darkWood)
    }
    let top = bed + up * (0.3 * u)
    if stable(111, i) < 0.55 {
      // A covered wagon: hoops with a cloth over them.
      let k = 6
      var arcs: [[Vec3]] = []
      for z: Float in [-1.2, 1.2] {
        arcs.append((0 ... k).map { j in
          let a = Float.pi * Float(j) / Float(k)
          return top + d * (z * u) + s * (cos(a) * 0.78 * u) + up * (sin(a) * 1.0 * u)
        })
      }
      for j in 0 ..< k {
        let mid = (arcs[0][j] + arcs[0][j + 1]) / 2
        let out = CastlePath.flat(mid - top) + up * simd_dot(mid - top, up)
        mesh.face([arcs[0][j], arcs[0][j + 1], arcs[1][j + 1], arcs[1][j]], main * (0.94 + 0.06 * Float(j % 2)),
                  outward: out, jitter: 0.02)
      }
      for (z, arc) in zip([Float(-1), 1], arcs) {
        mesh.face([top + d * (z * 1.2 * u)] + arc, main * 0.8, outward: d * z, jitter: 0)
        for (a, b) in zip(arc, arc.dropFirst()) {
          beam(a + d * (z * 0.02 * u), b + d * (z * 0.02 * u), width: 0.08 * u, depth: 0.08 * u, side: d, Tone.darkWood)
        }
      }
    } else {
      // Sacks and a barrel.
      for k in 0 ..< 4 {
        let q = top + d * ((Float(k % 2) - 0.5) * 1.1 * u) + s * ((Float(k / 2) - 0.5) * 0.65 * u)
        mesh.prism(base: q, r0: 0.32 * u, r1: 0.28 * u, height: 0.42 * u, sides: 6, phase: Float(k),
                   main * (0.88 + 0.16 * stable(112, i * 4 + k)))
        mesh.prism(base: q + up * (0.42 * u), r0: 0.28 * u, r1: 0.1 * u, height: 0.18 * u, sides: 6, phase: Float(k),
                   main * 0.8)
      }
    }
  }

  // MARK: Catapult

  /// Trebuchets along the stroke, throwing out to its right, counterweights in the brush colour.
  mutating func catapults() {
    for (i, st) in stationsAlong(step: 6 * u, jitter: 0.3 * u, kind: 120).enumerated() {
      trebuchet(at: st.p, axle: st.dir, index: i)
      if mesh.isFull { break }
    }
  }

  mutating func trebuchet(at p: Vec3, axle a: Vec3, index i: Int) {
    let up = CastleMesh.up
    let f = CastleMesh.right(of: a)
    let wood = Tone.wood * (0.95 + 0.1 * stable(121, i))
    let hb: Float = 0.75 * u
    // Base frame on four wheels.
    for side: Float in [-1, 1] {
      let o = a * (side * hb)
      beam(p + o - f * (2.1 * u) + up * (0.55 * u), p + o + f * (2.1 * u) + up * (0.55 * u), width: 0.3 * u,
           depth: 0.3 * u, side: a, wood)
      for e: Float in [-1, 1] {
        mesh.wheel(center: p + a * (side * (hb + 0.28 * u)) + f * (e * 1.55 * u) + up * (0.45 * u), axle: a,
                   radius: 0.45 * u, width: 0.14 * u, Tone.darkWood, hub: Tone.darkSteel, spokes: 2)
      }
    }
    for e: Float in [-1.8, 0, 1.8] {
      beam(p - a * (hb + 0.1 * u) + f * (e * u) + up * (0.55 * u), p + a * (hb + 0.1 * u) + f * (e * u) + up * (0.55 * u),
           width: 0.24 * u, depth: 0.24 * u, side: f, wood * 0.92)
    }
    // A-frames up to the pivot.
    let pivotH: Float = 3.3 * u
    for side: Float in [-1, 1] {
      let o = a * (side * hb)
      let apex = p + o + up * pivotH
      beam(p + o - f * (1.4 * u) + up * (0.6 * u), apex, width: 0.24 * u, depth: 0.24 * u, side: a, wood)
      beam(p + o + f * (1.4 * u) + up * (0.6 * u), apex, width: 0.24 * u, depth: 0.24 * u, side: a, wood)
      beam(p + o - f * (0.75 * u) + up * (1.9 * u), p + o + f * (0.75 * u) + up * (1.9 * u), width: 0.16 * u,
           depth: 0.16 * u, side: a, wood * 0.9)
    }
    let pivot = p + up * pivotH
    mesh.cylinder(pivot - a * (hb + 0.25 * u), pivot + a * (hb + 0.25 * u), r0: 0.13 * u, r1: 0.13 * u, sides: 6,
                  Tone.darkSteel)
    // The arm, cocked: the long end up and back, the short end low at the front with the counterweight.
    let dir = simd_normalize(-f * 0.78 + up * 0.62)
    let longEnd = pivot + dir * (4.4 * u), shortEnd = pivot - dir * (1.25 * u)
    beam(shortEnd, longEnd, width: 0.26 * u, depth: 0.22 * u, side: a, wood * 1.05)
    let box = shortEnd - up * (1.45 * u)
    for side: Float in [-1, 1] {
      beam(shortEnd + a * (side * 0.2 * u), box + a * (side * 0.35 * u) + up * (1.05 * u), width: 0.08 * u,
           depth: 0.08 * u, side: f, Tone.darkSteel)
    }
    mesh.block(base: box, forward: f, width: 1.1 * u, depth: 1.0 * u, height: 1.05 * u, main, topColor: main * 0.85)
    mesh.block(base: box + up * (0.45 * u), forward: f, width: 1.14 * u, depth: 1.04 * u, height: 0.1 * u,
               Tone.darkSteel, jitter: 0)
    // The sling hanging from the tip, and a pile of stones to throw.
    let sling = longEnd - up * (1.0 * u)
    beam(longEnd, sling, width: 0.04 * u, depth: 0.04 * u, side: a, Tone.dirt)
    mesh.ball(center: sling - up * (0.15 * u), radius: 0.22 * u, Tone.rock)
    for k in 0 ..< 3 {
      let q = p - f * (2.6 * u) + a * ((Float(k) - 1) * 0.42 * u) + up * (0.22 * u)
      mesh.ball(center: q, radius: 0.24 * u, phase: Float(k), Tone.rock * (0.95 + 0.12 * stable(122, k)))
    }
    mesh.ball(center: p - f * (2.6 * u) + up * (0.6 * u), radius: 0.24 * u, Tone.rock * 1.05)
  }

  // MARK: Cavalry

  /// Mounted knights riding the way the stroke goes, horses dressed in the brush colour.
  mutating func cavalry() {
    for (i, st) in stationsAlong(step: 2.8 * u, jitter: 0.25 * u, kind: 130).enumerated() {
      rider(at: st.p, heading: st.dir, index: i)
      if mesh.isFull { break }
    }
  }

  mutating func rider(at p: Vec3, heading d: Vec3, index i: Int) {
    let up = CastleMesh.up
    let s = CastleMesh.right(of: d)
    let k = u * (0.95 + 0.12 * stable(131, i))
    let coats: [SIMD3<Float>] = [SIMD3(0.45, 0.28, 0.16), SIMD3(0.27, 0.18, 0.12), SIMD3(0.85, 0.83, 0.8),
                                 SIMD3(0.16, 0.15, 0.15), SIMD3(0.62, 0.45, 0.28)]
    let coat = pick(coats, stable(132, i))
    // Legs mid-stride: the front pair reaching forward, the back pair pushing off.
    let stride = (stable(133, i) - 0.5) * 0.3
    for (x, z, swing) in [(Float(-1), Float(1), stride), (1, 1, -stride), (-1, -1, -stride), (1, -1, stride)] {
      let hip = p + d * (z * 0.62 * k) + s * (x * 0.22 * k) + up * (1.15 * k)
      let hoof = p + d * (z * 0.62 * k + swing * k) + s * (x * 0.22 * k) + up * (0.12 * k)
      beam(hip, hoof, width: 0.17 * k, depth: 0.19 * k, side: s, coat * 0.95)
      mesh.block(base: hoof - up * (0.12 * k), forward: d, width: 0.2 * k, depth: 0.24 * k, height: 0.14 * k, Tone.darkWood,
                 jitter: 0)
    }
    // Body, under a caparison in the brush colour with a gold hem.
    // The body stays under the caparison's top, so only the cloth shows on the horse's back.
    mesh.block(base: p + up * (1.05 * k), forward: d, width: 0.62 * k, depth: 1.7 * k, height: 0.5 * k, coat)
    mesh.block(base: p + up * (0.8 * k), forward: d, width: 0.74 * k, depth: 1.5 * k, height: 0.82 * k, main,
               topColor: main * 0.88)
    mesh.block(base: p + up * (0.78 * k), forward: d, width: 0.76 * k, depth: 1.52 * k, height: 0.08 * k, Tone.gold,
               jitter: 0)
    // Neck, head, ears, mane and tail.
    let withers = p + d * (0.62 * k) + up * (1.5 * k)
    let poll = p + d * (1.02 * k) + up * (2.2 * k)
    beam(withers, poll, width: 0.3 * k, depth: 0.42 * k, side: s, coat)
    beam(poll - d * (0.08 * k), poll + d * (0.55 * k) - up * (0.32 * k), width: 0.27 * k, depth: 0.3 * k, side: s, coat)
    beam(poll + d * (0.32 * k) - up * (0.2 * k), poll + d * (0.6 * k) - up * (0.36 * k), width: 0.28 * k, depth: 0.2 * k,
         side: s, coat * 0.8)
    for x: Float in [-1, 1] {
      let ear = poll + s * (x * 0.09 * k) + up * (0.1 * k)
      mesh.cone(base: ear, radius: 0.06 * k, height: 0.2 * k, sides: 4, coat * 0.9, bottomCap: false)
    }
    beam(withers - d * (0.1 * k) + up * (0.18 * k), poll + up * (0.12 * k), width: 0.08 * k, depth: 0.12 * k, side: s,
         Tone.darkWood)
    beam(p - d * (0.78 * k) + up * (1.5 * k), p - d * (1.0 * k) + up * (0.85 * k), width: 0.08 * k, depth: 0.1 * k,
         side: s, Tone.darkWood)
    // The rider: legs astride, armoured body, tabard, helm and plume.
    let seat = p + up * (1.67 * k) - d * (0.1 * k)
    mesh.block(base: seat - up * (0.08 * k), forward: d, width: 0.56 * k, depth: 0.7 * k, height: 0.1 * k, Tone.darkWood,
               topColor: Tone.wood, jitter: 0)
    // Legs astride, outside the caparison, with stirruped boots.
    for x: Float in [-1, 1] {
      let knee = seat + s * (x * 0.44 * k) - up * (0.1 * k) + d * (0.12 * k)
      beam(seat + s * (x * 0.24 * k) + up * (0.05 * k), knee, width: 0.15 * k, depth: 0.17 * k, side: d, Tone.steel)
      beam(knee, knee - up * (0.45 * k), width: 0.14 * k, depth: 0.16 * k, side: d, Tone.steel * 0.95)
      mesh.block(base: knee - up * (0.52 * k) + d * (0.04 * k), forward: d, width: 0.15 * k, depth: 0.26 * k,
                 height: 0.1 * k, Tone.darkSteel, jitter: 0)
    }
    mesh.block(base: seat, forward: d, width: 0.5 * k, depth: 0.34 * k, height: 0.62 * k, Tone.steel)
    mesh.block(base: seat - up * (0.02 * k), forward: d, width: 0.54 * k, depth: 0.38 * k, height: 0.5 * k, main * 1.05,
               topColor: main)
    let shoulders = seat + up * (0.62 * k)
    mesh.prism(base: shoulders, r0: 0.18 * k, r1: 0.17 * k, height: 0.34 * k, sides: 8, phase: atan2(d.z, d.x),
               Tone.steel * 1.08)
    mesh.block(base: shoulders + up * (0.17 * k) + d * (0.16 * k), forward: d, width: 0.26 * k, depth: 0.04 * k,
               height: 0.04 * k, Tone.window, jitter: 0)
    mesh.cone(base: shoulders + up * (0.34 * k), radius: 0.08 * k, height: 0.34 * k, sides: 5, pick(Tone.flags, stable(134, i)))
    // A shield on the left, a lance couched on the right with a pennon.
    let sc = shoulders - s * (0.36 * k) - up * (0.3 * k)
    let shield = [sc + up * (0.26 * k) - d * (0.17 * k), sc + up * (0.26 * k) + d * (0.17 * k), sc + d * (0.17 * k),
                  sc - up * (0.3 * k), sc - d * (0.17 * k)]
    mesh.face(shield, main * 0.95, outward: -s, jitter: 0)
    mesh.face(shield.map { $0 + s * (0.04 * k) }, Tone.wood, outward: s, jitter: 0)
    let grip = shoulders + s * (0.32 * k) - up * (0.25 * k)
    let tip = grip + d * (2.4 * k) + up * (0.75 * k)
    mesh.cylinder(grip - d * (0.6 * k), tip, r0: 0.07 * k, r1: 0.025 * k, sides: 5, Tone.wood)
    let ld = simd_normalize(tip - grip)
    mesh.cylinder(grip + ld * (0.05 * k), grip + ld * (0.3 * k), r0: 0.17 * k, r1: 0.06 * k, sides: 6, Tone.steel)
    mesh.doubleFace([tip - d * (0.3 * k), tip - d * (0.7 * k) - up * (0.1 * k), tip - d * (0.35 * k) - up * (0.3 * k)],
                    main * 1.05)
  }
}
