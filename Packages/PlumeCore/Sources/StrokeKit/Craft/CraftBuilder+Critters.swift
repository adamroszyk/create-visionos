// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// The Critters batch. On the Wildlife page: a starling murmuration (thousands of tiny birds in one swirling flock),
// fireflies, honeycomb hung from a branch, hummingbirds at their flowers, a penguin march, a scaled snake and birds'
// nests. On the Craft page: candles and a pixel trail. Each mixes materials (CraftSkin): starling and hummingbird
// plumage and a snake's sheen are iridescent, firefly lanterns, candle flames and pixels glow, honey is wet, wings and
// wax are translucent, chick down and nest linings are velvet. Same rules as the others (ink is the main colour,
// elements anchored at arc lengths and emitted in their chunk); penguins and candles stand upright on the ground.

import simd
import PlumeMath

/// A creature's own axes: forward, side (its left) and up, about an origin.
private struct CritterFrame {
  var o: Vec3
  var f: Vec3
  var s: Vec3
  var u: Vec3

  init(_ o: Vec3, forward: Vec3, up: Vec3) {
    self.o = o
    f = simd_length(forward) > 1e-9 ? simd_normalize(forward) : Vec3(0, 0, 1)
    u = CraftPath.perpendicular(up, to: f) ?? CraftMesh.basis(f).0
    s = simd_cross(u, f)
  }

  func at(_ x: Float, _ y: Float, _ z: Float) -> Vec3 { o + f * x + s * y + u * z }
  func dir(_ x: Float, _ y: Float, _ z: Float) -> Vec3 { simd_normalize(f * x + s * y + u * z) }
}

extension CraftBuilder {
  // MARK: Shared shapes

  /// Ground frame at a sample: world up, forward along the stroke (flattened), sideways.
  private func critterGround(_ smp: CraftPath.Sample) -> (up: Vec3, fwd: Vec3, side: Vec3) {
    let fwd = CraftMesh.horizontal(smp.t, fallback: smp.b)
    return (Self.worldUp, fwd, simd_cross(Self.worldUp, fwd))
  }

  /// An ellipsoid with radii `rx`, `ry`, `rz` along unit axes `ex`, `ey`, `ez`, its surface pushed by `bump(dir)`
  /// (1 = none). `finish(dir)` gets the unit direction in the (ex, ey, ez) frame.
  private func critterBlob(_ c: Vec3, ex: Vec3, ey: Vec3, ez: Vec3, rx: Float, ry: Float, rz: Float, rows: Int,
                           sides: Int, bump: (Vec3) -> Float = { _ in 1 }, finish: (Vec3) -> CraftFinish) {
    guard rx > 1e-6, ry > 1e-6, rz > 1e-6, !mesh.isFull else { return }
    var prev: [Int32] = []
    for i in 0 ... rows {
      let phi = Float(i) / Float(rows) * .pi
      var ring: [Int32] = []
      let count = (i == 0 || i == rows) ? 1 : sides + 1
      for j in 0 ..< count {
        let th = Float(j) / Float(sides) * 2 * .pi
        let d = Vec3(sin(phi) * cos(th), sin(phi) * sin(th), cos(phi))
        let k = bump(d)
        let p = c + (ex * (rx * d.x) + ey * (ry * d.y) + ez * (rz * d.z)) * k
        let n = ex * (d.x / rx) + ey * (d.y / ry) + ez * (d.z / rz)
        ring.append(mesh.vert(p, n, finish(d)))
      }
      if !prev.isEmpty {
        if prev.count == 1 {
          for j in 0 ..< sides { mesh.tri(prev[0], ring[j], ring[j + 1]) }
        } else if ring.count == 1 {
          for j in 0 ..< sides { mesh.tri(prev[j], prev[j + 1], ring[0]) }
        } else {
          for j in 0 ..< sides { mesh.quad(prev[j], prev[j + 1], ring[j + 1], ring[j]) }
        }
      }
      prev = ring
    }
  }

  /// A six-sided lathe round `axis` with one corner pointing along `fwd` (honeycomb cells and their caps).
  private func critterHex(_ c: Vec3, axis: Vec3, fwd: Vec3, profile: [(r: Float, h: Float)],
                          finish: (Int) -> CraftFinish) {
    let a = simd_normalize(axis)
    let (e1, e2) = CraftMesh.basis(a)
    let phase = atan2(simd_dot(fwd, e2), simd_dot(fwd, e1))
    mesh.lathe(base: c, axis: a, profile: profile, sides: 6, phase: phase, finish: finish)
  }

  /// A cube (flat-shaded, its own corners per face) with half size `h` along axes `x`, `y`, `z`. Faces facing up are
  /// lit brightest, the ones underneath darkest, so a glowing cube still reads as a block.
  private func critterCube(_ c: Vec3, h: Float, x: Vec3, y: Vec3, z: Vec3, color: SIMD3<Float>, glow: Float) {
    guard !mesh.isFull else { return }
    let axes = [x, y, z]
    for k in 0 ..< 3 {
      let n = axes[k], a = axes[(k + 1) % 3], b = axes[(k + 2) % 3]
      for sgn in [Float(1), -1] {
        let fc = c + n * (h * sgn)
        let quad = [fc + (a + b) * h, fc + (a - b) * h, fc - (a + b) * h, fc - (a - b) * h]
        let shade = 0.68 + 0.32 * simd_dot(n * sgn, Self.worldUp)
        mesh.facet(quad, outward: n * sgn, CraftFinish(color * shade, gloss: 0.35, glow: glow))
      }
    }
  }

  /// A cheap repeatable hash noise in 0...1 of a direction (speckles on eggs).
  private static func critterNoise(_ d: Vec3, _ seed: Float) -> Float {
    let v = sin(d.x * 37.1 + d.y * 57.7 + d.z * 91.3 + seed) * 4375.5
    return v - v.rounded(.down)
  }

  // MARK: Starling murmuration

  func murmuration() {
    let night = SIMD3<Float>(0.09, 0.08, 0.11)
    let base = inkIsNeutral ? Self.mix(night, ink, 0.2) : tone(s: 0.9, v: 0.72)
    // One phase for the whole stroke (from the seed): where the flock bulges, pinches and folds.
    let phase = r(0, 90) * 2 * .pi
    let step = size * 0.25
    let perStation = 50
    for (i, s0) in stations(every: step, offset: step * 0.5) {
      for k in 0 ..< perStation {
        let j = i * perStation + k
        let s = max(0, s0 + ((Float(k) + r(j, 0)) / Float(perStation) - 0.5) * step)
        let smp = path.at(s)
        let g = girth(smp)
        let x = s / size
        // The flock's envelope: it swells and pinches along the stroke, thins to a stream at the start and pours to a
        // point at the moving tip.
        let reach = growth(s, reach: size * 3, floor: 0.08)
        let start = taper(s, start: size * 2, end: 0, floor: 0.15)
        let swell = 0.95 + 0.4 * sin(x * 0.85 + phase) + 0.2 * sin(x * 2.2 + phase * 1.7)
        let R = g * 0.85 * swell * reach * start
        // The cross-section is a flattened ellipse that turns along the stroke: a sheet of birds folding over.
        let twist = x * 0.5 + phase
        let e1 = smp.n * cos(twist) + smp.b * sin(twist)
        let e2 = simd_cross(smp.t, e1)
        let rho = r(j, 1).squareRoot()
        let th = r(j, 2) * 2 * .pi
        // Density waves: dark bands sweep through the flock and the birds between them are sparse.
        let wave = 0.5 + 0.5 * sin(x * 3.2 - rho * 3 + cos(th) * 1.4 + phase)
        guard r(j, 3) < 0.08 + 0.92 * wave * wave else { continue }
        let wander = (smp.n * sin(x * 0.6 + phase) + smp.b * cos(x * 0.45 + phase * 0.5)) * (g * 0.35 * reach)
        let rad = e1 * cos(th) + e2 * (sin(th) * 0.5)
        let radU = simd_normalize(rad)
        let p = smp.p + wander + rad * (rho * R) + smp.t * (rs(j, 4) * g * 0.3)
        // Swirling: every bird heads along the stroke and round it, the whole flock turning one way, banking in.
        let roundDir = simd_cross(smp.t, radU)
        let a = 0.6 + 0.35 * sin(x * 0.7 + phase)
        let jitter = (smp.n * rs(j, 5) + smp.b * rs(j, 6)) * 0.2
        let heading = smp.t * cos(a) + roundDir * sin(a) + jitter
        let b = CritterFrame(p, forward: heading, up: upish(smp) + radU * 0.7)
        let span = size * (0.1 + 0.035 * r(j, 7))
        let c = vary(base, j, hue: 0.02, sat: 0.1, val: 0.3)
        critterStarling(b, span: span, flap: rs(j, 8), color: c)
      }
    }
  }

  /// A starling silhouette: a star-shaped outline (beak, swept wings, short square tail) tented above and below a
  /// centre, 11 vertices. `flap` raises (+) or lowers (-) the wingtips.
  private func critterStarling(_ b: CritterFrame, span L: Float, flap: Float, color: SIMD3<Float>) {
    guard !mesh.isFull else { return }
    let tipZ = flap * 0.26
    let sweep = 0.1 * abs(flap)
    let outline: [SIMD3<Float>] = [
      SIMD3(0.36, 0, 0), SIMD3(0.12, 0.07, 0.01), SIMD3(-0.06 - sweep, 0.5, tipZ), SIMD3(-0.12, 0.08, 0),
      SIMD3(-0.33, 0.065, 0), SIMD3(-0.33, -0.065, 0), SIMD3(-0.12, -0.08, 0), SIMD3(-0.06 - sweep, -0.5, tipZ),
      SIMD3(0.12, -0.07, 0.01),
    ]
    let f = CraftFinish(color, gloss: 0.55, skin: .iridescent, amount: 0.5)
    let top = mesh.vert(b.at(0, 0, 0.06 * L), b.u, f)
    let bottom = mesh.vert(b.at(0, 0, -0.05 * L), -b.u, CraftFinish(Self.tone(color, v: 0.75), gloss: 0.4,
                                                                  skin: .iridescent, amount: 0.3))
    let ring = outline.map { mesh.vert(b.at($0.x * L, $0.y * L, $0.z * L), b.dir($0.x, $0.y, 0), f) }
    for k in ring.indices {
      let k1 = (k + 1) % ring.count
      mesh.tri(top, ring[k], ring[k1])
      mesh.tri(bottom, ring[k], ring[k1])
    }
  }

  // MARK: Fireflies

  func fireflies() {
    let light = inkIsNeutral ? SIMD3<Float>(0.82, 0.96, 0.3) : ink
    let dark = SIMD3<Float>(0.13, 0.1, 0.08)
    let shield = SIMD3<Float>(0.93, 0.55, 0.42)
    let margin = SIMD3<Float>(0.92, 0.82, 0.42)
    for (i, s) in stations(every: size * 0.42, offset: size * 0.2) {
      let smp = path.at(s)
      let g = girth(smp)
      let grow = growth(s, reach: size * 1.5, floor: 0.3)
      let up = upish(smp)
      // Drifting round the stroke, a little above or below it.
      let p = smp.p + around(smp, r(i, 1) * 2 * .pi) * (g * (0.1 + 0.6 * r(i, 2)))
        + up * (rs(i, 3) * g * 0.3) + smp.t * (rs(i, 4) * size * 0.15)
      let L = size * (0.42 + 0.1 * r(i, 5)) * grow
      let heading = Self.rotate(smp.t, around: up, by: rs(i, 6) * 1.7) + up * (rs(i, 7) * 0.35)
      let b = CritterFrame(p, forward: heading, up: up)
      // Blinking: most glow, some blaze, a few are between flashes (pale and dim).
      let k = r(i, 8)
      let level: Float = k > 0.6 ? 1 : (k > 0.2 ? 0.62 : 0.1)
      let lit = level > 0.5 ? Self.mix(light, Self.white, 0.3 * level) : Self.mix(light, SIMD3(0.8, 0.8, 0.6), 0.5)
      let flying = r(i, 9) > 0.68

      // The lantern: the last abdomen segments, glowing; the front of the abdomen dark and segmented.
      mesh.sphere(b.at(-0.31 * L, 0, -0.03 * L), 0.1 * L * (level > 0.9 ? 1.15 : 1), axis: b.f, stretch: 1.45,
                  rows: 5, sides: 8) { _ in
        CraftFinish(lit, gloss: 0.3, glow: level)
      }
      mesh.sphere(b.at(-0.14 * L, 0, 0), 0.095 * L, axis: b.f, stretch: 1.35, rows: 4, sides: 7) { d in
        let ring = 0.8 + 0.2 * cos(simd_dot(d, b.f) * 14)
        return CraftFinish(Self.mix(dark, SIMD3(0.38, 0.27, 0.15), 0.4) * ring, gloss: 0.35)
      }
      // Pronotum: a pink shield with a dark central spot and pale margins, over the head.
      mesh.sphere(b.at(0.1 * L, 0, 0.035 * L), 0.11 * L, axis: b.u, stretch: 0.45, rows: 4, sides: 9) { d in
        let top = simd_dot(d, b.u)
        let spot = Self.smooth(0.7, 0.92, top) * Self.smooth(0.45, 0.2, abs(simd_dot(d, b.s)))
        let edge = Self.smooth(0.35, 0, top)
        return CraftFinish(Self.mix(Self.mix(shield, margin, edge), dark, spot), gloss: 0.5)
      }
      mesh.sphere(b.at(0.2 * L, 0, 0), 0.05 * L, rows: 3, sides: 6) { _ in CraftFinish(dark, gloss: 0.6) }
      for sgn in [Float(1), -1] {
        let a0 = b.at(0.23 * L, sgn * 0.02 * L, 0.01 * L)
        let a1 = b.at(0.36 * L, sgn * 0.08 * L, 0.06 * L)
        let a2 = b.at(0.48 * L, sgn * (0.15 + 0.05 * rs(i, 10)) * L, 0.05 * L)
        mesh.tube([a0, a1, a2], radii: [0.011 * L, 0.007 * L], sides: 3, caps: false) { _, _ in
          CraftFinish(dark, gloss: 0.2)
        }
        // Wing cases: dark with pale margins, closed over the back, or lifted and spread in flight.
        let open: Float = flying ? 0.85 : 0
        let hinge = b.at(0.04 * L, 0, 0.05 * L)
        mesh.sheet(rows: 4, cols: 3, { u, w in
          let x = 0.04 * L - u * 0.46 * L
          let prof = pow(max(0, sin(.pi * (0.15 + 0.85 * u))), 0.4)
          let y = (0.01 + 0.1 * w * prof) * L * sgn
          let z = 0.05 * L + 0.05 * L * prof * (1 - w * w)
          let p = b.at(x, y, z)
          guard open > 0 else { return p }
          return hinge + Self.rotate(p - hinge, around: b.f * sgn, by: -open)
        }, finish: { _, w in
          CraftFinish(Self.mix(Self.mix(dark, SIMD3(0.3, 0.25, 0.2), 0.4), margin, Self.smooth(0.7, 1, w)), gloss: 0.45)
        })
        if flying {
          // Hind wings: smoky, translucent, spread out and back.
          leaf(base: b.at(0.02 * L, sgn * 0.05 * L, 0.07 * L), dir: b.dir(-0.4, sgn * 1, 0.3), normal: b.u,
               length: L * 0.55, width: L * 0.22, shape: .lance, curl: 0.05, fold: 0, rows: 4, cols: 2,
               finish: { u, x in
                 CraftFinish(Self.mix(SIMD3(0.55, 0.55, 0.52), dark, 0.15 + 0.3 * x * u), gloss: 0.5,
                             skin: .translucent, amount: 0.8)
               })
        }
      }
      // Long-exposure streak: some of the bright ones leave a fading arc of light behind them.
      if level > 0.9, r(i, 11) > 0.35 {
        let tail = b.at(-0.36 * L, 0, -0.03 * L)
        let bend = (b.s * rs(i, 12) + b.u * rs(i, 13)) * 0.6
        let n = 8
        let pts = (0 ... n).map { k -> Vec3 in
          let t = Float(k) / Float(n)
          return tail + (-b.f + bend * t) * (t * size * 0.9)
        }
        let radii = (0 ... n).map { k in size * 0.02 * (1 - 0.7 * Float(k) / Float(n)) }
        mesh.tube(pts, radii: radii, sides: 4, caps: false) { k, _ in
          let fade = 1 - Float(k) / Float(n)
          return CraftFinish(Self.mix(light * 0.25, lit, fade), gloss: 0.1, glow: 0.15 + 0.6 * fade)
        }
      }
      // Distant fireflies: glowing specks scattered further out.
      for k in 0 ..< 3 {
        let q = i * 4 + k
        let sp = smp.p + around(smp, r(q, 20) * 2 * .pi) * (g * (0.6 + 0.9 * r(q, 21))) + up * (rs(q, 22) * g * 0.6)
          + smp.t * (rs(q, 23) * size * 0.3)
        mesh.sphere(sp, size * (0.012 + 0.016 * r(q, 24)) * grow, rows: 2, sides: 4) { _ in
          CraftFinish(Self.mix(light, Self.white, 0.2), glow: 0.5 + 0.5 * r(q, 25))
        }
      }
    }
  }

  // MARK: Honeycomb

  func honeycomb() {
    let wax = inkIsNeutral ? SIMD3<Float>(0.95, 0.75, 0.32) : tone(s: 0.75, v: 1.05)
    let honey = inkIsNeutral ? SIMD3<Float>(0.96, 0.6, 0.08) : tone(s: 1.15, v: 0.95)
    let brood = Self.mix(Self.tone(wax, s: 1.1, v: 0.72), SIMD3(0.55, 0.38, 0.2), 0.45)
    let R = size * 0.22
    let rowStep = R * Float(3).squareRoot()
    let branchR = size * 0.1
    // The branch the comb hangs from.
    spineTube(sides: 7, radius: { _ in branchR }, finish: { smp, a in
      let ridge = 0.8 + 0.2 * sin(a * 2 * .pi * 5 + smp.s / self.size * 2.3)
      return CraftFinish(Self.bark * ridge, gloss: 0.15)
    })
    let ri = R * 0.86, ro = R * 0.985
    for (i, s) in stations(every: R * 1.5, offset: R * 0.75) {
      let smp = path.at(s)
      let up = upish(smp)
      let side = simd_normalize(simd_cross(smp.t, up))
      let fwd = simd_cross(up, side)
      let x = s / size
      // The comb's lower edge: a rounded, uneven tongue, short at the stroke's ends, still being built at the tip.
      let edge = 0.74 + 0.16 * sin(x * 1.3 + 0.7) + 0.1 * sin(x * 3.1 + 2)
      let ends = taper(s, start: size * 1.2, end: 0, floor: 0.25)
      let grow = growth(s, reach: size * 2, floor: 0)
      let rowsF = max(0.4, girth(smp) * 1.4 / rowStep * edge * ends * grow)
      let odd = i % 2 == 1
      let n = Int(rowsF.rounded(.up))
      for k in 0 ..< n {
        let id = i * 32 + k
        let c = smp.p - up * (branchR * 0.4 + rowStep * (Float(k) + 0.5 + (odd ? 0.5 : 0)))
        // The lowest cell of a column is still being drawn out: shallow walls, nothing in it yet.
        let built = min(1, rowsF - Float(k))
        let d = R * 0.85 * (0.2 + 0.8 * built)
        let tint = vary(wax, id, hue: 0.012, sat: 0.1, val: 0.08)
        let base = R * 0.08
        // One prism for both faces of the comb (cells back to back on a midrib): pit, rim, outer wall, rim, pit.
        let profile: [(r: Float, h: Float)] = [(0, -base), (ri, -base), (ri, -d), (ro, -d), (ro, d), (ri, d),
                                                (ri, base), (0, base)]
        critterHex(c, axis: side, fwd: fwd, profile: profile) { j in
          switch j {
          case 0, 7: return CraftFinish(Self.tone(tint, v: 0.45), gloss: 0.3, skin: .translucent, amount: 0.3)
          case 1, 6: return CraftFinish(Self.tone(tint, v: 0.62), gloss: 0.35, skin: .translucent, amount: 0.35)
          case 2, 5: return CraftFinish(Self.tone(tint, v: 1.05), gloss: 0.45, skin: .translucent, amount: 0.45)
          default: return CraftFinish(Self.tone(tint, v: 0.85), gloss: 0.4, skin: .translucent, amount: 0.4)
          }
        }
        guard built >= 1 else { continue }
        // Contents, each face its own: capped honey up top, open honey, brood caps lower down, some empty.
        let depth = (Float(k) + 0.5) / max(rowsF, 1)
        for (q, sgn) in [Float(1), -1].enumerated() {
          let cid = id * 2 + q
          let roll = r(cid, 1) + depth * 0.35
          let axis = side * sgn
          if roll < 0.42 {
            critterHex(c, axis: axis, fwd: fwd, profile: [(ri, d * 0.94), (ri * 0.6, d * 1.0), (0, d * 1.03)]) { _ in
              CraftFinish(Self.mix(tint, Self.white, 0.35), gloss: 0.3, skin: .velvet, amount: 0.35)
            }
          } else if roll < 0.82 {
            let level = d * (0.55 + 0.3 * r(cid, 2))
            critterHex(c, axis: axis, fwd: fwd, profile: [(ri, level), (ri * 0.55, level * 0.94), (0, level * 0.92)]) { j in
              CraftFinish(Self.tone(honey, v: 1 + 0.1 * Float(j)), gloss: 0.95, glow: 0.12, skin: .wet, amount: 1)
            }
          } else if roll < 1.08 {
            critterHex(c, axis: axis, fwd: fwd, profile: [(ri, d * 0.9), (ri * 0.6, d * 1.04), (0, d * 1.1)]) { _ in
              CraftFinish(brood, gloss: 0.2, skin: .velvet, amount: 0.5)
            }
          }
          // A few bees at work on the comb.
          if r(cid, 3) < 0.08 {
            let heading = Self.rotate(fwd, around: axis, by: r(cid, 4) * 2 * .pi)
            critterBee(CritterFrame(c + axis * (d + R * 0.1), forward: heading, up: axis), L: R * 1.7, seed: cid)
          }
        }
      }
    }
  }

  /// A honeybee standing on a surface (frame up = away from it): striped fuzzy abdomen, golden thorax, wings.
  private func critterBee(_ b: CritterFrame, L: Float, seed i: Int) {
    let amber = SIMD3<Float>(0.86, 0.6, 0.16)
    let black = SIMD3<Float>(0.08, 0.06, 0.05)
    mesh.sphere(b.at(-0.3 * L, 0, 0.13 * L), 0.16 * L, axis: b.f, stretch: 1.45, rows: 6, sides: 9) { d in
      let x = simd_dot(d, b.f)
      let band = (x + 1) * 2.3
      let stripe = band - band.rounded(.down) < 0.42 || x < -0.8
      return CraftFinish(stripe ? black : amber, gloss: 0.3, skin: .velvet, amount: 0.6)
    }
    mesh.sphere(b.at(0.02 * L, 0, 0.14 * L), 0.12 * L, rows: 5, sides: 8) { _ in
      CraftFinish(SIMD3(0.62, 0.44, 0.2), gloss: 0.15, skin: .velvet, amount: 0.9)
    }
    mesh.sphere(b.at(0.18 * L, 0, 0.11 * L), 0.08 * L, axis: b.u, stretch: 1.1, rows: 4, sides: 7) { _ in
      CraftFinish(black, gloss: 0.6)
    }
    for sgn in [Float(1), -1] {
      // Elbowed antennae.
      let a0 = b.at(0.24 * L, sgn * 0.03 * L, 0.15 * L)
      let a1 = b.at(0.3 * L, sgn * 0.06 * L, 0.27 * L)
      let a2 = b.at(0.42 * L, sgn * 0.1 * L, 0.24 * L)
      mesh.tube([a0, a1, a2], radii: [0.012 * L, 0.009 * L], sides: 3, caps: false) { _, _ in CraftFinish(black) }
      // Wings: clear, folded back over the abdomen at a slant.
      leaf(base: b.at(0.02 * L, sgn * 0.06 * L, 0.24 * L), dir: b.dir(-1, sgn * 0.45, 0.12), normal: b.u,
           length: L * 0.55, width: L * 0.2, shape: .lance, curl: 0.03, fold: 0, rows: 3, cols: 2,
           finish: { u, x in
             CraftFinish(Self.mix(SIMD3(0.72, 0.74, 0.76), SIMD3(0.3, 0.26, 0.2), 0.15 + 0.4 * pow(x, 4) * u),
                         gloss: 0.6, skin: .translucent, amount: 0.85)
           })
      for k in 0 ..< 3 {
        let hip = b.at((0.08 - 0.08 * Float(k)) * L, sgn * 0.08 * L, 0.08 * L)
        let sweep = (Float(k) - 1) * 0.6 + 0.15 * rs(i * 8 + k, 5)
        let knee = hip + b.dir(sin(sweep) * 0.6, sgn, 0.4) * (0.13 * L)
        let foot = knee + b.dir(sin(sweep) * 0.8, sgn * 0.5, -1) * (0.15 * L)
        mesh.tube([hip, knee, foot], radii: [0.016 * L, 0.01 * L], sides: 3, caps: false) { _, _ in
          CraftFinish(black, gloss: 0.2)
        }
      }
    }
  }

  // MARK: Hummingbirds

  func hummingbirds() {
    let plumage = inkIsNeutral ? SIMD3<Float>(0.12, 0.6, 0.36) : ink
    let gorget = inkIsNeutral ? SIMD3<Float>(0.86, 0.08, 0.26) : Self.tone(ink, dh: 0.42, s: 1.1, v: 1)
    let stemC = SIMD3<Float>(0.26, 0.44, 0.17)
    let flowers: [SIMD3<Float>] = [SIMD3(0.9, 0.1, 0.14), SIMD3(0.86, 0.16, 0.52), SIMD3(0.98, 0.42, 0.1),
                                   SIMD3(0.75, 0.1, 0.3)]
    spineTube(sides: 6, radius: { self.girth($0) * 0.04 }, finish: { _, a in
      CraftFinish(stemC * (0.85 + 0.15 * sin(a * 2 * .pi)), gloss: 0.35)
    })
    // Leaves round the vine.
    for (i, s) in stations(every: size * 0.4, offset: size * 0.15) {
      let smp = path.at(s)
      let g = girth(smp) * growth(s, reach: size * 1.2, floor: 0.2)
      let out = around(smp, Float(i) * 2.4 + rs(i, 1) * 0.4)
      let leafC = vary(SIMD3(0.24, 0.52, 0.2), i, hue: 0.03, sat: 0.1, val: 0.15)
      leaf(base: smp.p, dir: out + smp.t * 0.7, normal: upish(smp), length: g * 0.5, width: g * 0.22, shape: .ovate,
           curl: -0.15, fold: 0.25, rows: 4, cols: 2,
           finish: { u, x in
             CraftFinish(Self.mix(Self.tone(leafC, v: 1.15), leafC, x * 0.6 + u * 0.2), gloss: 0.45,
                         skin: .translucent, amount: 0.6)
           })
    }
    for (i, s) in stations(every: size * 0.95, offset: size * 0.5) {
      let smp = path.at(s)
      let g = girth(smp)
      let grow = growth(s, reach: size * 2, floor: 0.25)
      let up = upish(smp)
      let out = around(smp, Float(i) * 2.1 + rs(i, 1) * 0.5)
      // A pendant trumpet flower on a short stalk, its mouth facing out and down.
      let stalkEnd = smp.p + simd_normalize(out * 0.8 + up * 0.5) * (g * 0.22)
      let axis = simd_normalize(out * 0.75 - up * 0.7 + smp.t * (rs(i, 2) * 0.3))
      let Lf = g * 0.5 * grow
      mesh.rod(smp.p, stalkEnd, r0: g * 0.02, r1: g * 0.014, sides: 4, caps: false, CraftFinish(stemC, gloss: 0.3))
      let petal = vary(flowers[min(Int(r(i, 3) * Float(flowers.count)), flowers.count - 1)], i, hue: 0.02, sat: 0.08,
                       val: 0.1)
      let throat = Self.mix(petal, SIMD3(1, 0.9, 0.5), 0.45)
      let outer: [(r: Float, h: Float)] = [(0.04, 0), (0.065, 0.25), (0.08, 0.55), (0.12, 0.8), (0.21, 0.95), (0.25, 1)]
      mesh.lathe(base: stalkEnd, axis: axis, profile: outer.map { (r: $0.r * Lf, h: $0.h * Lf) }, sides: 9) { j in
        CraftFinish(Self.mix(Self.tone(petal, v: 0.7), petal, Float(j) / 5), gloss: 0.4, skin: .translucent, amount: 0.6)
      }
      let inner: [(r: Float, h: Float)] = [(0.25, 1), (0.18, 0.95), (0.1, 0.8), (0.06, 0.55), (0.04, 0.25), (0, 0.1)]
      mesh.lathe(base: stalkEnd, axis: axis, profile: inner.map { (r: $0.r * Lf, h: $0.h * Lf) }, sides: 9) { j in
        CraftFinish(Self.mix(petal, throat, Float(j) / 5), gloss: 0.3, skin: .translucent, amount: 0.5)
      }
      mesh.sphere(stalkEnd, Lf * 0.06, rows: 3, sides: 6) { _ in CraftFinish(stemC, gloss: 0.3) }
      // Stamens poking out past the mouth, pollen-tipped.
      let (e1, e2) = CraftMesh.basis(axis)
      for k in 0 ..< 3 {
        let a = Float(k) * 2.1 + r(i, 4)
        let tip = stalkEnd + axis * (Lf * (1.25 + 0.12 * r(i * 4 + k, 5))) + (e1 * cos(a) + e2 * sin(a)) * (Lf * 0.07)
        mesh.rod(stalkEnd + axis * (Lf * 0.3), tip, r0: Lf * 0.012, r1: Lf * 0.008, sides: 3, caps: false,
                 CraftFinish(Self.mix(petal, Self.white, 0.3), gloss: 0.3))
        mesh.sphere(tip, Lf * 0.03, rows: 2, sides: 4) { _ in CraftFinish(SIMD3(0.98, 0.85, 0.3), gloss: 0.2) }
      }
      // Most flowers have a hummingbird hovering below, its beak in the flower.
      guard r(i, 6) < 0.65 else { continue }
      let L = g * 1.2 * grow
      let beakL = 0.42 * L
      let head = stalkEnd + axis * (Lf * 0.75 + beakL + 0.06 * L)
      let b = CritterFrame(head, forward: -axis, up: Self.worldUp + out * 0.3)
      critterHummingbird(b, L: L, beak: beakL, seed: i, plumage: vary(plumage, i, hue: 0.03, sat: 0.08, val: 0.1),
                         gorget: gorget)
    }
  }

  /// A hovering hummingbird: head at the frame origin, beak along forward, the body hanging back and down, tail fanned,
  /// wings a translucent blur of their beat.
  private func critterHummingbird(_ b: CritterFrame, L: Float, beak beakL: Float, seed i: Int, plumage: SIMD3<Float>,
                                  gorget: SIMD3<Float>) {
    let belly = SIMD3<Float>(0.86, 0.86, 0.82)
    let dark = SIMD3<Float>(0.05, 0.05, 0.05)
    let bodyAxis = b.dir(-0.7, 0, -0.72)
    let dorsal = b.dir(-0.72, 0, 0.7)
    // Head: iridescent crown, a flashing gorget under the chin, a pale spot behind the eye.
    mesh.sphere(b.o, 0.1 * L, rows: 6, sides: 9) { d in
      let up = simd_dot(d, b.u), fw = simd_dot(d, b.f)
      if up < -0.15, fw > -0.45 { return CraftFinish(gorget, gloss: 0.7, skin: .iridescent, amount: 1) }
      return CraftFinish(Self.mix(plumage, Self.tone(plumage, v: 0.6), 0.3), gloss: 0.6, skin: .iridescent, amount: 0.85)
    }
    for sgn in [Float(1), -1] {
      mesh.sphere(b.at(0.035 * L, sgn * 0.075 * L, 0.03 * L), 0.022 * L, rows: 3, sides: 5) { _ in
        CraftFinish(dark, gloss: 0.9)
      }
    }
    mesh.rod(b.at(0.08 * L, 0, -0.01 * L), b.at(0.08 * L + beakL, 0, -0.015 * L), r0: 0.02 * L, r1: 0.006 * L,
             sides: 5, CraftFinish(dark, gloss: 0.6))
    // Body: green back, pale belly, the gorget's colour spilling onto the throat.
    let bc = b.o + bodyAxis * (0.25 * L)
    mesh.sphere(bc, 0.12 * L, axis: bodyAxis, stretch: 1.6, rows: 6, sides: 9) { d in
      let back = Self.smooth(-0.35, 0.25, simd_dot(d, dorsal))
      return CraftFinish(Self.mix(belly, plumage, back), gloss: 0.55, skin: .iridescent, amount: 0.1 + 0.8 * back)
    }
    // Tail: a fan of dark, white-tipped feathers.
    let tailRoot = b.o + bodyAxis * (0.4 * L)
    let spread = 0.35 + 0.4 * r(i, 30)
    for k in 0 ..< 5 {
      let a = (Float(k) / 4 - 0.5) * spread * 2
      let dir = bodyAxis * cos(a) + b.s * sin(a) + dorsal * 0.15
      leaf(base: tailRoot, dir: dir, normal: dorsal, length: 0.36 * L, width: 0.09 * L, shape: .lance, curl: 0.05,
           fold: 0.1, rows: 3, cols: 2,
           finish: { u, _ in
             CraftFinish(u > 0.8 && (k == 0 || k == 4) ? Self.white : Self.tone(plumage, v: 0.45), gloss: 0.4)
           })
    }
    // Wings: the beat drawn as a fan from each shoulder, smoky and see-through, darker where the wing turns at each
    // end of its stroke.
    // Wings: raised in a V over the back, each drawn as the smoky, see-through fan of its beat, darker where the
    // wing turns at each end of its stroke.
    let blur = Self.mix(Self.tone(plumage, s: 0.4, v: 0.45), SIMD3(0.6, 0.62, 0.66), 0.5)
    let edgeC = Self.tone(plumage, s: 0.5, v: 0.25)
    for sgn in [Float(1), -1] {
      let root = b.o + bodyAxis * (0.17 * L) + b.s * (sgn * 0.07 * L) + dorsal * (0.05 * L)
      let a0: Float = 0.1, a1: Float = 1.05
      mesh.sheet(rows: 3, cols: 6, { u, w in
        let a = a0 + (a1 - a0) * w
        let dir = b.s * (sgn * cos(a)) - bodyAxis * sin(a) + dorsal * 0.3
        return root + dir * (u * 0.62 * L)
      }, finish: { u, w in
        let ends = max(Self.smooth(0.3, 0, w), Self.smooth(0.7, 1, w))
        let c = Self.mix(blur, edgeC, min(1, ends * (0.4 + 0.6 * u) + 0.25 * (1 - u)))
        return CraftFinish(c, gloss: 0.2, skin: .translucent, amount: 0.9)
      })
    }
  }

  // MARK: Penguin march

  func penguins() {
    let black = SIMD3<Float>(0.07, 0.08, 0.1)
    let back = inkIsNeutral ? Self.mix(black, ink, 0.12) : Self.mix(black, ink, 0.45)
    let white = SIMD3<Float>(0.96, 0.96, 0.94)
    let gold = SIMD3<Float>(0.98, 0.66, 0.16)
    for (i, s) in stations(every: size * 0.95, offset: size * 0.5) {
      let smp = path.at(s)
      let (up, fwd, _) = critterGround(smp)
      let grow = growth(s, reach: size * 1.6, floor: 0.3)
      let H = girth(smp) * (1.05 + 0.25 * r(i, 1)) * grow
      let heading = Self.rotate(fwd, around: up, by: rs(i, 2) * 0.25)
      let backC = vary(back, i, hue: 0.01, sat: 0.1, val: 0.15)
      if r(i, 3) > 0.9, i > 0 {
        critterPenguinSliding(CritterFrame(smp.p, forward: heading, up: up), H: H, back: backC, white: white, gold: gold,
                              seed: i)
        continue
      }
      // Waddling: rolled onto one foot, leaning into the step.
      let roll = rs(i, 4) * 0.16
      let bodyUp = Self.rotate(up, around: heading, by: roll) + heading * 0.06
      let b = CritterFrame(smp.p, forward: heading, up: bodyUp)
      critterPenguin(b, H: H, back: backC, white: white, gold: gold, seed: i, look: rs(i, 5) * 0.55,
                     nod: rs(i, 6) * 0.25, flippers: 0.15 + 0.6 * r(i, 7), step: rs(i, 8))
      // Now and then a chick shuffles alongside.
      if r(i, 9) > 0.78 {
        let sgn: Float = r(i, 10) > 0.5 ? 1 : -1
        let cb = CritterFrame(smp.p + b.s * (sgn * 0.38 * H) + heading * (0.18 * H),
                              forward: Self.rotate(heading, around: up, by: rs(i, 11) * 0.5), up: up)
        critterChick(cb, H: H * 0.48, seed: i)
      }
    }
  }

  private func critterPenguin(_ b: CritterFrame, H: Float, back: SIMD3<Float>, white: SIMD3<Float>,
                              gold: SIMD3<Float>, seed i: Int, look: Float, nod: Float, flippers: Float, step: Float) {
    // Body: a pear of black back and white front, the chest washed with yellow under the chin.
    critterBlob(b.at(0, 0, 0.44 * H), ex: b.f, ey: b.s, ez: b.u, rx: 0.22 * H, ry: 0.21 * H, rz: 0.44 * H, rows: 9,
                sides: 12, bump: { d in 1 + 0.12 * max(0, d.x) * max(0, 0.4 - d.z) - 0.1 * max(0, d.z - 0.5) },
                finish: { d in
                  let front = Self.smooth(-0.05, 0.25, d.x - 0.35 * abs(d.y) + 0.1 * (1 - abs(d.z)))
                  let chest = Self.smooth(0.35, 0.75, d.z) * front
                  let c = Self.mix(Self.mix(back, white, front), Self.mix(white, gold, 0.45), chest)
                  return CraftFinish(c, gloss: 0.35 + 0.2 * (1 - front))
                })
    // Head: turned a little, black with golden ear patches.
    let hf = simd_normalize(Self.rotate(b.f, around: b.u, by: look) - b.u * nod)
    let hs = simd_normalize(simd_cross(b.u, hf))
    let hu = simd_cross(hf, hs)
    let hc = b.at(0.03 * H, 0, 0.92 * H)
    let hr = 0.13 * H
    mesh.sphere(hc, hr, axis: hf, stretch: 1.12, rows: 6, sides: 10) { d in
      let ear = Self.smooth(0.45, 0.7, abs(simd_dot(d, hs))) * Self.smooth(0.45, 0.05, simd_dot(d, hu))
        * Self.smooth(0.45, 0.1, simd_dot(d, hf))
      let throat = Self.smooth(-0.2, -0.6, simd_dot(d, hu)) * Self.smooth(-0.1, 0.4, simd_dot(d, hf))
      let c = Self.mix(Self.mix(back, gold, ear), Self.mix(gold, white, 0.5), throat * 0.6)
      return CraftFinish(c, gloss: 0.45)
    }
    // Beak: long and slightly down-curved, an orange stripe on the lower mandible.
    let b0 = hc + hf * (hr * 0.85) - hu * (hr * 0.1)
    let b1 = b0 + hf * (hr * 0.75) - hu * (hr * 0.12)
    let b2 = b1 + hf * (hr * 0.45) - hu * (hr * 0.2)
    mesh.tube([b0, b1, b2], radii: [hr * 0.22, hr * 0.13, hr * 0.03], sides: 6) { _, _ in
      CraftFinish(SIMD3(0.08, 0.08, 0.09), gloss: 0.55)
    }
    mesh.rod(b0 - hu * (hr * 0.1) + hf * (hr * 0.05), b1 - hu * (hr * 0.08), r0: hr * 0.13, r1: hr * 0.07, sides: 5,
             CraftFinish(Self.mix(gold, SIMD3(1, 0.4, 0.3), 0.4), gloss: 0.5))
    for sgn in [Float(1), -1] {
      mesh.sphere(hc + hf * (hr * 0.62) + hs * (sgn * hr * 0.6) + hu * (hr * 0.22), hr * 0.12, rows: 3, sides: 6) { _ in
        CraftFinish(SIMD3(0.02, 0.02, 0.03), gloss: 0.9, skin: .wet, amount: 0.8)
      }
      // Flippers: held out for balance, black above and white beneath.
      let spread = flippers * (sgn > 0 ? 1 : 0.7)
      let fd = b.dir(-0.1, sgn * sin(spread), -cos(spread))
      let fy = CraftPath.perpendicular(b.s * sgn, to: fd) ?? b.s
      let fz = simd_cross(fd, fy)
      critterBlob(b.at(0, sgn * 0.19 * H, 0.66 * H) + fd * (0.2 * H), ex: fd, ey: fy, ez: fz, rx: 0.22 * H,
                  ry: 0.03 * H, rz: 0.075 * H, rows: 5, sides: 8, finish: { d in
                    CraftFinish(d.y < -0.2 ? Self.mix(white, back, 0.25) : back, gloss: 0.4)
                  })
      // Feet: dark and leathery, one a step ahead of the other.
      let fx = (0.08 + 0.07 * step * sgn) * H
      critterBlob(b.at(fx, sgn * 0.08 * H, 0.02 * H), ex: b.f, ey: b.s, ez: b.u, rx: 0.09 * H, ry: 0.055 * H,
                  rz: 0.025 * H, rows: 3, sides: 7, finish: { _ in CraftFinish(SIMD3(0.2, 0.18, 0.2), gloss: 0.3) })
    }
    // A short stiff tail dragging behind.
    critterBlob(b.at(-0.2 * H, 0, 0.07 * H), ex: b.dir(-0.8, 0, -0.5), ey: b.s, ez: b.dir(0.5, 0, -0.8) * -1,
                rx: 0.08 * H, ry: 0.05 * H, rz: 0.025 * H, rows: 3, sides: 6, finish: { _ in CraftFinish(back, gloss: 0.3) })
  }

  /// Tobogganing: flat on its belly, flippers out, feet kicking, a spray of snow behind.
  private func critterPenguinSliding(_ b: CritterFrame, H: Float, back: SIMD3<Float>, white: SIMD3<Float>,
                                     gold: SIMD3<Float>, seed i: Int) {
    critterBlob(b.at(0, 0, 0.17 * H), ex: b.f, ey: b.s, ez: b.u, rx: 0.44 * H, ry: 0.2 * H, rz: 0.17 * H, rows: 8,
                sides: 12, finish: { d in
                  let under = Self.smooth(0.1, -0.35, d.z)
                  return CraftFinish(Self.mix(back, white, under), gloss: 0.4)
                })
    let hc = b.at(0.5 * H, 0, 0.27 * H)
    let hr = 0.12 * H
    let hf = b.dir(1, 0, 0.35)
    mesh.sphere(hc, hr, axis: hf, stretch: 1.12, rows: 6, sides: 10) { d in
      let ear = Self.smooth(0.45, 0.7, abs(simd_dot(d, b.s))) * Self.smooth(0.4, 0, simd_dot(d, b.u))
      return CraftFinish(Self.mix(back, gold, ear), gloss: 0.45)
    }
    mesh.rod(hc + hf * (hr * 0.85), hc + hf * (hr * 2.0) - b.u * (hr * 0.15), r0: hr * 0.2, r1: hr * 0.04, sides: 5,
             CraftFinish(SIMD3(0.08, 0.08, 0.09), gloss: 0.5))
    for sgn in [Float(1), -1] {
      let fd = b.dir(-0.35, sgn, -0.15)
      let fy = CraftPath.perpendicular(b.u, to: fd) ?? b.u
      critterBlob(b.at(0.1 * H, sgn * 0.18 * H, 0.17 * H) + fd * (0.2 * H), ex: fd, ey: fy, ez: simd_cross(fd, fy),
                  rx: 0.22 * H, ry: 0.03 * H, rz: 0.075 * H, rows: 5, sides: 8, finish: { _ in CraftFinish(back, gloss: 0.4) })
      critterBlob(b.at(-0.48 * H, sgn * 0.07 * H, 0.06 * H), ex: b.dir(-1, 0, 0.3), ey: b.s, ez: b.dir(0.3, 0, 1),
                  rx: 0.09 * H, ry: 0.05 * H, rz: 0.025 * H, rows: 3, sides: 6,
                  finish: { _ in CraftFinish(SIMD3(0.2, 0.18, 0.2), gloss: 0.3) })
    }
    // Kicked-up snow.
    for k in 0 ..< 5 {
      let q = i * 8 + k
      let p = b.at(-(0.55 + 0.3 * r(q, 40)) * H, rs(q, 41) * 0.2 * H, (0.05 + 0.15 * r(q, 42)) * H)
      mesh.sphere(p, H * (0.025 + 0.03 * r(q, 43)), rows: 3, sides: 5) { _ in
        CraftFinish(SIMD3(0.95, 0.97, 1), gloss: 0.3, skin: .velvet, amount: 0.5)
      }
    }
  }

  /// A downy chick: a fluffy grey ball with a black head and white face mask.
  private func critterChick(_ b: CritterFrame, H: Float, seed i: Int) {
    let down = vary(SIMD3(0.42, 0.4, 0.39), i, hue: 0, sat: 0, val: 0.1, k: 4)
    critterBlob(b.at(0, 0, 0.36 * H), ex: b.f, ey: b.s, ez: b.u, rx: 0.3 * H, ry: 0.29 * H, rz: 0.36 * H, rows: 7,
                sides: 11, bump: { d in 1 + 0.05 * sin(d.x * 13) * sin(d.y * 11) * sin(d.z * 9 + 1) }) { _ in
      CraftFinish(down, gloss: 0.05, skin: .velvet, amount: 1)
    }
    let hc = b.at(0.05 * H, 0, 0.8 * H)
    let hr = 0.2 * H
    mesh.sphere(hc, hr, rows: 6, sides: 10) { d in
      let face = Self.smooth(0.1, 0.45, simd_dot(d, b.f)) * Self.smooth(0.8, 0.3, simd_dot(d, b.u))
      return CraftFinish(Self.mix(SIMD3(0.06, 0.06, 0.07), SIMD3(0.95, 0.95, 0.93), face), gloss: 0.1, skin: .velvet,
                         amount: 0.8)
    }
    mesh.rod(hc + b.f * (hr * 0.85), hc + b.f * (hr * 1.45) - b.u * (hr * 0.1), r0: hr * 0.15, r1: hr * 0.03, sides: 5,
             CraftFinish(SIMD3(0.06, 0.06, 0.07), gloss: 0.5))
    for sgn in [Float(1), -1] {
      mesh.sphere(hc + b.f * (hr * 0.7) + b.s * (sgn * hr * 0.5) + b.u * (hr * 0.2), hr * 0.12, rows: 3, sides: 5) { _ in
        CraftFinish(SIMD3(0.02, 0.02, 0.03), gloss: 0.9)
      }
    }
  }

  // MARK: Snake scales

  func snakeScales() {
    let body = inkIsNeutral ? SIMD3<Float>(0.56, 0.47, 0.3) : ink
    let blotch = Self.tone(body, dh: -0.015, s: 1.15, v: 0.36)
    let edge = Self.mix(body, SIMD3(0.96, 0.9, 0.76), 0.55)
    let belly = Self.mix(SIMD3<Float>(0.92, 0.86, 0.7), body, 0.15)
    func radius(_ smp: CraftPath.Sample) -> Float {
      // Tapering to a point at the tail (the stroke's start), narrowing a little into the neck behind the head.
      let tail = taper(smp.s, start: size * 5, end: 0, floor: 0.05)
      let toTip = min(1, max(0, (path.length - smp.s) / (size * 0.7)))
      return girth(smp) * 0.3 * tail * (0.82 + 0.18 * Self.smooth(0, 1, toTip))
    }
    // The diamond-back pattern: dark diamonds down the spine ringed in pale scales, blotches on the flanks, a pale
    // belly. `th` is the angle round the body from the top (-pi...pi).
    let period = size * 1.15
    func pattern(_ s: Float, _ th: Float) -> SIMD3<Float> {
      if abs(th) > 2.05 { return belly }
      let a = s / period
      let along = a - a.rounded(.down)
      let dd = abs(along - 0.5) * 2 + abs(th) / 1.45
      if dd < 0.62 { return blotch }
      if dd < 0.84 { return edge }
      let flank = abs(abs(th) - 1.6) / 0.35 + abs(along - (along > 0.5 ? 1 : 0)) * 5
      return flank < 1 ? Self.tone(blotch, v: 1.3) : body
    }
    func angle(_ smp: CraftPath.Sample, _ dir: Vec3) -> Float {
      let d = upish(smp)
      return atan2(simd_dot(dir, simd_cross(smp.t, d)), simd_dot(dir, d))
    }
    // The body under the scales: dark between them, the belly in broad cream scutes.
    let rowStep = size * 0.13
    spineTube(sides: 10, radius: { radius($0) * 0.97 }, finish: { smp, a in
      let dir = smp.n * cos(a * 2 * .pi) + smp.b * sin(a * 2 * .pi)
      let th = angle(smp, dir)
      if abs(th) > 1.9 {
        let q = smp.s / (rowStep * 1.4)
        let line = q - q.rounded(.down) < 0.15 ? Float(0.72) : 1
        return CraftFinish(belly * line, gloss: 0.6)
      }
      return CraftFinish(pattern(smp.s, th) * 0.55, gloss: 0.4)
    })
    // Overlapping scales: rows along the body, each row offset half a scale, every scale lifted at its trailing edge.
    let N = 12
    let dTh = 2 * Float.pi / Float(N)
    for (i, s) in stations(every: rowStep, offset: rowStep * 0.5) {
      for k in 0 ..< N {
        let thk = (Float(k) + (i % 2 == 0 ? 0 : 0.5)) * dTh - .pi
        guard abs(thk) <= 2.0 else { continue }
        let id = i * N + k
        let c = vary(pattern(s, thk), id, hue: 0.01, sat: 0.05, val: 0.08)
        mesh.sheet(rows: 2, cols: 2, twoSided: false, { u, w in
          let sa = s + rowStep * 0.6 - u * rowStep * 1.75
          let smp = self.path.at(sa)
          let d = self.upish(smp)
          let l = simd_cross(smp.t, d)
          let wid = 0.5 + 0.5 * sin(.pi * min(1, 0.2 + u * 0.8))
          let th = thk + (w - 0.5) * dTh * 1.25 * wid
          let keel = 0.05 * (1 - abs(2 * w - 1))
          let rr = radius(smp) * (1.02 + 0.13 * u * u + keel)
          return smp.p + (d * cos(th) + l * sin(th)) * rr
        }, finish: { u, w in
          let keel = 1 - abs(2 * w - 1)
          let shade = 0.72 + 0.28 * u + 0.08 * keel
          return CraftFinish(c * shade, gloss: 0.7, skin: .iridescent, amount: 0.08)
        })
      }
    }
    // The head at the tip: flat and wedge-shaped, amber slit-pupilled eyes, a forked tongue flicking out.
    guard includesEnd else { return }
    let end = path.at(path.length)
    let hr = girth(end) * 0.36
    let b = CritterFrame(end.p, forward: end.t, up: upish(end))
    let Hl = hr * 3.3
    let xs: [Float] = [-0.3, -0.12, 0.08, 0.28, 0.46, 0.62, 0.76, 0.88, 0.96, 1.0]
    func width(_ x: Float) -> Float {
      x < 0.28 ? hr * (0.85 + 0.5 * Self.smooth(-0.3, 0.28, x))
        : hr * 1.35 * max(0.05, 1 - pow((x - 0.28) / 0.74, 2)).squareRoot()
    }
    var rings = CraftMesh.rings(xs.map { b.at($0 * Hl, 0, hr * 0.08 * $0) }, radii: xs.map(width), up: b.s)
    for j in rings.indices { rings[j].aspect = 0.62 }
    mesh.tube(rings, sides: 12, capStart: false, capEnd: true) { k, a in
      let up = sin(a * 2 * .pi)
      let x = xs[min(k, xs.count - 1)]
      if up < -0.35 { return CraftFinish(belly, gloss: 0.6) }
      // A dark chevron on the crown and a stripe through the eye.
      let crown = up > 0.8 && x > 0.05 && x < 0.55 ? 1 : 0
      let stripe = abs(up - 0.1) < 0.25 && x > 0.2 ? 1 : 0
      let c = Self.mix(body, blotch, Float(max(crown, stripe)) * 0.85)
      return CraftFinish(Self.mix(c, belly, Self.smooth(-0.05, -0.35, up)), gloss: 0.6, skin: .iridescent, amount: 0.08)
    }
    for sgn in [Float(1), -1] {
      let W = width(0.55)
      let eye = b.at(0.55 * Hl, sgn * W * 0.78, W * 0.62 * 0.55 + hr * 0.04)
      let er = hr * 0.26
      mesh.sphere(eye, er, rows: 5, sides: 8) { d in
        CraftFinish(Self.mix(SIMD3(0.92, 0.68, 0.14), SIMD3(0.5, 0.3, 0.05), Self.smooth(0.3, -0.5, simd_dot(d, b.u))),
                    gloss: 0.9, skin: .wet, amount: 0.9)
      }
      critterBlob(eye + b.s * (sgn * er * 0.9), ex: b.f, ey: b.s, ez: b.u, rx: er * 0.16, ry: er * 0.14, rz: er * 0.75,
                  rows: 3, sides: 6) { _ in CraftFinish(SIMD3(0.02, 0.02, 0.02), gloss: 0.9) }
      mesh.sphere(b.at(0.94 * Hl, sgn * hr * 0.22, hr * 0.22), hr * 0.06, rows: 2, sides: 5) { _ in
        CraftFinish(SIMD3(0.04, 0.03, 0.03), gloss: 0.3)
      }
    }
    let mouth = b.at(0.98 * Hl, 0, -hr * 0.12)
    let fork = mouth + b.f * (Hl * 0.5) - b.u * (hr * 0.1)
    let red = SIMD3<Float>(0.82, 0.08, 0.14)
    mesh.tube([mouth, mouth + b.f * (Hl * 0.2) - b.u * (hr * 0.08), fork], radii: [hr * 0.09, hr * 0.08, hr * 0.07],
              sides: 4, caps: false) { _, _ in CraftFinish(red, gloss: 0.8, skin: .wet, amount: 0.8) }
    for sgn in [Float(1), -1] {
      let tip = fork + b.f * (Hl * 0.22) + b.s * (sgn * Hl * 0.09) + b.u * (hr * 0.08 * sgn)
      mesh.tube([fork, (fork + tip) * 0.5 + b.s * (sgn * Hl * 0.01), tip], radii: [hr * 0.07, hr * 0.05, hr * 0.02],
                sides: 4, capStart: false, capEnd: true) { _, _ in CraftFinish(red, gloss: 0.8, skin: .wet, amount: 0.8) }
    }
  }

  // MARK: Bird nests

  func birdNests() {
    let leafC = SIMD3<Float>(0.3, 0.52, 0.2)
    let eggs: [SIMD3<Float>] = [SIMD3(0.56, 0.8, 0.84), SIMD3(0.93, 0.89, 0.78), SIMD3(0.74, 0.79, 0.62),
                                SIMD3(0.96, 0.95, 0.92)]
    let straw: [SIMD3<Float>] = [SIMD3(0.7, 0.58, 0.36), SIMD3(0.45, 0.33, 0.22), SIMD3(0.56, 0.5, 0.42),
                                 SIMD3(0.62, 0.48, 0.3)]
    // The branch: ridged bark, thinning to a twig at the tip.
    func branchR(_ smp: CraftPath.Sample) -> Float {
      girth(smp) * 0.11 * taper(smp.s, start: 0, end: size * 1.5, floor: 0.35)
    }
    spineTube(sides: 7, radius: branchR, finish: { smp, a in
      let ridge = 0.8 + 0.2 * sin(a * 2 * .pi * 6 + smp.s / self.size * 2)
      return CraftFinish(Self.bark * ridge, gloss: 0.15)
    })
    let nestStep = size * 2.4, nestOffset = size * 1.0
    // Leafy side twigs between the nests.
    for (i, s) in stations(every: size * 0.7, offset: size * 0.3) {
      let q = (s - nestOffset) / nestStep
      guard abs(q - q.rounded()) * nestStep > size * 0.55 else { continue }
      let smp = path.at(s)
      let g = girth(smp) * growth(s, reach: size * 1.2, floor: 0.2)
      let out = simd_normalize(around(smp, Float(i) * 2.3 + rs(i, 1) * 0.5) + smp.t * 0.9)
      let tip = smp.p + out * (g * 0.6)
      mesh.rod(smp.p, tip, r0: g * 0.035, r1: g * 0.012, sides: 4, caps: false, CraftFinish(Self.bark, gloss: 0.15))
      for k in 0 ..< 2 {
        let at = smp.p + out * (g * (0.35 + 0.25 * Float(k)))
        let c = vary(leafC, i * 2 + k, hue: 0.03, sat: 0.12, val: 0.15)
        leaf(base: at, dir: out + around(smp, Float(i + k) * 1.7) * 0.8, normal: upish(smp), length: g * 0.42,
             width: g * 0.2, shape: .ovate, curl: -0.12, fold: 0.25, rows: 4, cols: 2,
             finish: { u, x in
               CraftFinish(Self.mix(Self.tone(c, v: 1.15), c, x * 0.6 + u * 0.2), gloss: 0.4, skin: .translucent,
                           amount: 0.6)
             })
      }
    }
    for (i, s) in stations(every: nestStep, offset: nestOffset) {
      let smp = path.at(s)
      let (up, fwd, side) = critterGround(smp)
      let g = girth(smp)
      let grow = growth(s, reach: size * 2, floor: 0.3)
      let Rn = g * 0.55 * grow
      let Dn = Rn * 0.68
      let c = smp.p + up * (branchR(smp) * 0.4)
      let lining = vary(SIMD3(0.4, 0.33, 0.22), i, hue: 0.02, sat: 0.15, val: 0.1)
      // A shell under the twigs (inside: a soft lining, outside: dark packed grass) so no gap shows through.
      mesh.lathe(base: c, axis: up, profile: [(0.35 * Rn, 0), (0.75 * Rn, 0.35 * Dn), (0.95 * Rn, 0.85 * Dn)], sides: 10) { _ in
        CraftFinish(Self.tone(lining, v: 0.7), gloss: 0.1)
      }
      mesh.lathe(base: c, axis: up, profile: [(0.9 * Rn, 0.95 * Dn), (0.75 * Rn, 0.55 * Dn), (0.45 * Rn, 0.25 * Dn),
                                              (0, 0.18 * Dn)], sides: 10) { j in
        CraftFinish(Self.tone(lining, v: 0.8 + 0.1 * Float(j)), gloss: 0.05, skin: .velvet, amount: 0.8)
      }
      // Woven strands: twigs and grass circling the bowl, wandering up and down across each other.
      func bowl(_ h: Float) -> Float { Rn * (0.42 + 0.58 * pow(Self.smooth(-0.1, 1, h / Dn), 0.7)) }
      let strands = 15
      for k in 0 ..< strands {
        let q = i * 32 + k
        let a0 = r(q, 1) * 2 * .pi
        let turns = 1.1 + 0.4 * r(q, 2)
        // The last few line the inside of the cup.
        let inside = k >= 11
        let hc = inside ? Dn * (0.35 + 0.15 * Float(k - 11)) : Dn * (0.08 + 0.9 * (Float(k) + 0.5) / 11)
        let n = 14
        var pts: [Vec3] = []
        for j in 0 ... n {
          let t = Float(j) / Float(n)
          let a = a0 + t * turns * 2 * .pi
          let h = min(Dn * 1.02, max(0, hc + Dn * 0.2 * sin(t * (7 + Float(k % 4)) + Float(k))))
          let rad = bowl(h) * (inside ? 0.86 : 1) + Rn * 0.08 * sin(t * 13 + Float(k) * 2)
          pts.append(c + up * h + (fwd * cos(a) + side * sin(a)) * rad)
        }
        let sc = vary(straw[k % straw.count], q, hue: 0.02, sat: 0.15, val: 0.15)
        mesh.tube(pts, radii: [Rn * (0.04 + 0.02 * r(q, 3))], sides: 4, caps: false) { j, _ in
          CraftFinish(sc * (0.85 + 0.15 * sin(Float(j) * 1.7)), gloss: 0.2)
        }
      }
      // A thick woven rim.
      let rim = (0 ..< 16).map { j -> Vec3 in
        let a = Float(j) / 16 * 2 * .pi
        let rad = Rn * (0.98 + 0.05 * sin(a * 3 + Float(i)))
        return c + up * (Dn * (1 + 0.04 * sin(a * 5))) + (fwd * cos(a) + side * sin(a)) * rad
      }
      mesh.tube(rim, radii: [Rn * 0.09], sides: 5, closed: true) { j, _ in
        CraftFinish(straw[j % 2] * (0.9 + 0.1 * sin(Float(j) * 2.1)), gloss: 0.2)
      }
      // Loose twigs poking out of the weave.
      for k in 0 ..< 6 {
        let q = i * 32 + 16 + k
        let a = r(q, 1) * 2 * .pi
        let h = Dn * (0.2 + 0.8 * r(q, 2))
        let radial = fwd * cos(a) + side * sin(a)
        let tangent = simd_cross(up, radial)
        let p0 = c + up * h + radial * (bowl(h) * 0.9)
        let dir = simd_normalize(tangent * (rs(q, 3) > 0 ? 1 : -1) + radial * 0.7 + up * (rs(q, 4) * 0.5))
        mesh.rod(p0, p0 + dir * (Rn * (0.35 + 0.4 * r(q, 5))), r0: Rn * 0.025, r1: Rn * 0.01, sides: 3, caps: false,
                 CraftFinish(straw[1], gloss: 0.2))
      }
      // Speckled eggs in the cup.
      let count = 2 + Int(r(i, 6) * 3)
      let egg = vary(scheme(i, [0, 0.04, -0.04], fallback: eggs), i, hue: 0.015, sat: 0.1, val: 0.06)
      let re = Rn * 0.21
      for k in 0 ..< count {
        let q = i * 32 + 24 + k
        let a = Float(k) / Float(count) * 2 * .pi + r(i, 7) * 2
        let radial = fwd * cos(a) + side * sin(a)
        let pos = c + up * (0.2 * Dn + re * 0.75) + radial * (count > 1 ? Rn * 0.26 : 0)
        let ex = simd_normalize(simd_cross(up, radial) * (rs(q, 1) > 0 ? 1 : -1) + up * (rs(q, 2) * 0.3))
        let ey = CraftPath.perpendicular(radial, to: ex) ?? CraftMesh.basis(ex).0
        let seed = r(q, 3) * 10
        critterBlob(pos, ex: ex, ey: ey, ez: simd_cross(ex, ey), rx: re * 1.3, ry: re, rz: re, rows: 8, sides: 12,
                    bump: { d in 1 + 0.1 * d.x }) { d in
          let n = Self.critterNoise(d, seed)
          let speck = n > 0.68 ? Self.mix(egg, SIMD3(0.3, 0.18, 0.1), 0.55 + 0.4 * (n - 0.68) / 0.32) : egg
          return CraftFinish(speck, gloss: 0.55)
        }
      }
    }
  }

  // MARK: Candles

  func candles() {
    let fallback: [SIMD3<Float>] = [SIMD3(0.96, 0.92, 0.82), SIMD3(0.95, 0.86, 0.68), SIMD3(0.93, 0.76, 0.48),
                                    SIMD3(0.97, 0.96, 0.94), SIMD3(0.72, 0.14, 0.13)]
    let brass = SIMD3<Float>(0.82, 0.64, 0.3)
    for (i, s) in stations(every: size * 0.85, offset: size * 0.35) {
      let smp = path.at(s)
      let (up, fwd, side) = critterGround(smp)
      let g = girth(smp)
      let grow = growth(s, reach: size * 1.2, floor: 0.2)
      let base = smp.p + side * (rs(i, 1) * size * 0.22) + fwd * (rs(i, 2) * size * 0.08)
      let wax = vary(scheme(i, [0, 0.03, -0.04], fallback: fallback), i, hue: 0.015, sat: 0.12, val: 0.08)
      func waxF(_ v: Float) -> CraftFinish { CraftFinish(Self.tone(wax, v: v), gloss: 0.45, skin: .translucent, amount: 0.55) }
      let kind = r(i, 3)
      var top: Vec3
      var flameH = g * (0.42 + 0.22 * r(i, 4))
      var Rc: Float, Hc: Float, bottom: Vec3
      if kind < 0.58 {
        // A pillar with a melted crater and a pool of wax at its foot.
        Rc = g * (0.22 + 0.11 * r(i, 5))
        Hc = g * (0.7 + 1.6 * r(i, 6)) * grow
        bottom = base
        let prof: [(r: Float, h: Float)] = [(0, 0), (Rc * 0.98, 0), (Rc, Hc * 0.04), (Rc, Hc * 0.9), (Rc * 1.01, Hc * 0.985),
                                            (Rc * 0.94, Hc), (Rc * 0.75, Hc * 0.965), (Rc * 0.35, Hc * 0.935), (0, Hc * 0.93)]
        mesh.lathe(base: base, axis: up, profile: prof, sides: 12) { j in
          // The rim and the crater glow warm, lit through the wax by the flame.
          j < 4 ? waxF(j < 3 ? 0.88 : 1) : CraftFinish(Self.mix(Self.tone(wax, v: 0.95), SIMD3(1, 0.7, 0.35), 0.25),
                                                        gloss: 0.5, glow: 0.18 + 0.05 * Float(j - 4), skin: .translucent,
                                                        amount: 0.7)
        }
        top = base + up * (Hc * 0.93)
        if r(i, 7) < 0.5 {
          mesh.lathe(base: base, axis: up, profile: [(Rc * 1.35, 0), (Rc * 1.2, Rc * 0.05), (Rc * 0.9, Rc * 0.08)], sides: 12) { _ in
            waxF(0.8)
          }
        }
      } else if kind < 0.84 {
        // A tall taper in a brass holder.
        Rc = g * (0.11 + 0.04 * r(i, 5))
        Hc = g * (1.8 + 1.4 * r(i, 6)) * grow
        let hold: [(r: Float, h: Float)] = [(0, 0), (Rc * 2.7, 0), (Rc * 2.8, Rc * 0.18), (Rc * 2.5, Rc * 0.35),
                                            (Rc * 1.4, Rc * 0.45), (Rc * 1.35, Rc * 1.3), (Rc * 1.15, Rc * 1.4)]
        mesh.lathe(base: base, axis: up, profile: hold, sides: 12) { _ in CraftFinish(brass, gloss: 0.9) }
        bottom = base + up * (Rc * 0.4)
        let prof: [(r: Float, h: Float)] = [(0, 0), (Rc, 0), (Rc, Hc * 0.94), (Rc * 0.8, Hc * 0.99), (Rc * 0.3, Hc),
                                            (0, Hc)]
        mesh.lathe(base: bottom, axis: up, profile: prof, sides: 10) { _ in waxF(1) }
        top = bottom + up * Hc
        flameH *= 0.9
      } else {
        // A tea light in its foil cup.
        Rc = g * (0.3 + 0.06 * r(i, 5))
        Hc = g * 0.22
        bottom = base
        let prof: [(r: Float, h: Float)] = [(0, 0), (Rc, 0), (Rc * 1.02, Hc), (Rc * 0.95, Hc), (Rc * 0.95, Hc * 0.8),
                                            (0, Hc * 0.78)]
        mesh.lathe(base: base, axis: up, profile: prof, sides: 12) { j in
          j < 4 ? CraftFinish(SIMD3(0.8, 0.81, 0.84), gloss: 0.9) : waxF(1.02)
        }
        top = base + up * (Hc * 0.78)
        flameH *= 0.8
      }
      // Drips running down the side from the rim, each ending in a bead.
      let drips = kind < 0.84 ? 2 + Int(r(i, 8) * (kind < 0.58 ? 5 : 2)) : 0
      for k in 0 ..< drips {
        let q = i * 8 + k
        let a = r(q, 1) * 2 * .pi
        let len = Hc * (0.1 + 0.45 * r(q, 2))
        let rd = Rc * (0.09 + 0.06 * r(q, 3)) * (kind < 0.58 ? 1 : 1.6)
        let rimH = Hc * (kind < 0.58 ? 0.985 : 0.95)
        let pts = (0 ... 4).map { j -> Vec3 in
          let t = Float(j) / 4
          let aa = a + 0.08 * sin(t * 5 + Float(k))
          let radial = fwd * cos(aa) + side * sin(aa)
          return bottom + up * (rimH - len * t) + radial * (Rc + rd * 0.35)
        }
        mesh.tube(pts, radii: [rd * 0.8, rd * 0.9, rd, rd * 1.1, rd * 1.2], sides: 5, caps: false) { _, _ in waxF(1.05) }
        mesh.sphere(pts[4], rd * 1.35, axis: up, stretch: 1.2, rows: 3, sides: 6) { _ in waxF(1.05) }
        mesh.sphere(pts[0] + up * (rd * 0.2), rd * 1.1, rows: 3, sides: 6) { _ in waxF(1.05) }
      }
      // Wick, its glowing ember, and the flame: a teardrop of blue base, white-gold heart and orange tip, each leaning
      // its own way (frozen mid-flicker).
      let lean = simd_normalize(up + (fwd * rs(i, 9) + side * rs(i, 10)) * 0.22)
      let wickTop = top + simd_normalize(up + lean * 0.4) * (flameH * 0.16) * grow
      mesh.tube([top - up * (flameH * 0.02), top + up * (flameH * 0.08), wickTop], radii: [g * 0.012, g * 0.011, g * 0.01],
                sides: 4, caps: false) { _, _ in CraftFinish(SIMD3(0.08, 0.06, 0.05), gloss: 0.1) }
      mesh.sphere(wickTop, g * 0.016, rows: 2, sides: 4) { _ in CraftFinish(SIMD3(1, 0.45, 0.15), glow: 0.9) }
      let fh = flameH * grow * (0.85 + 0.3 * r(i, 11))
      let flame: [(r: Float, h: Float)] = [(0, 0), (0.15, 0.06), (0.22, 0.2), (0.2, 0.38), (0.14, 0.6), (0.06, 0.83),
                                           (0, 1)]
      mesh.lathe(base: wickTop - lean * (fh * 0.16), axis: lean, profile: flame.map { ($0.r * fh, $0.h * fh) }, sides: 8) { j in
        switch j {
        case 0, 1: return CraftFinish(SIMD3(0.35, 0.5, 1), gloss: 0, glow: 0.7)
        case 2: return CraftFinish(SIMD3(1, 0.96, 0.8), gloss: 0, glow: 1)
        case 3, 4: return CraftFinish(SIMD3(1, 0.8, 0.32), gloss: 0, glow: 1)
        default: return CraftFinish(SIMD3(1, 0.5, 0.14), gloss: 0, glow: 0.95)
        }
      }
    }
  }

  // MARK: Pixel trail

  func pixelTrail() {
    let fallback: [SIMD3<Float>] = [SIMD3(0.1, 0.9, 1), SIMD3(1, 0.2, 0.8), SIMD3(1, 0.85, 0.15), SIMD3(0.4, 1, 0.3)]
    let cell = size * 0.2
    let sp = cell * 0.5
    // Voxels on a fixed world grid: each belongs to the first station whose sphere holds it, so neighbouring stations
    // (and chunks) never draw the same pixel twice.
    let arcs = path.stations(every: sp, offset: sp * 0.5)
    func reachOf(_ smp: CraftPath.Sample) -> Float { max(girth(smp) * 0.34, cell * 0.75) }
    let back = Int((2 * max(size * 0.34, cell * 0.75)) / sp) + 2
    let x = Vec3(1, 0, 0), y = Vec3(0, 1, 0), z = Vec3(0, 0, 1)
    for (i, s) in stations(every: sp, offset: sp * 0.5) {
      let smp = path.at(s)
      let rho = reachOf(smp)
      let earlier = (max(0, i - back) ..< i).map { j -> (Vec3, Float) in
        let e = path.at(arcs[j])
        return (e.p, reachOf(e))
      }
      // Near the tip the trail comes apart: pixels fly loose, tumble, shrink and drop out.
      let k = min(1, max(0, (path.length - s) / (size * 3)))
      let loose = pow(1 - k, 1.6)
      // The tail end fades out, older pixels dimmer and sparser.
      let fade = taper(s, start: size * 4, end: 0, floor: 0.2)
      // A glitch: now and then a whole slice is torn a pixel or two sideways.
      let tear: Vec3 = r(i, 30) < 0.07 ? x * (cell * (rs(i, 31) > 0 ? 1 : -1) * (1 + Float(Int(r(i, 32) * 2)))) : .zero
      let lo = ((smp.p - Vec3(repeating: rho)) / cell).rounded(.down)
      let hi = ((smp.p + Vec3(repeating: rho)) / cell).rounded(.down)
      guard lo.x.isFinite, hi.x.isFinite else { continue }
      for vx in Int(lo.x) ... Int(hi.x) {
        for vy in Int(lo.y) ... Int(hi.y) {
          for vz in Int(lo.z) ... Int(hi.z) {
            let vc = (Vec3(Float(vx), Float(vy), Float(vz)) + 0.5) * cell
            guard simd_distance(vc, smp.p) < rho else { continue }
            guard !earlier.contains(where: { simd_distance(vc, $0.0) < $0.1 }) else { continue }
            let key = Int(truncatingIfNeeded: (vx &* 73_856_093) ^ (vy &* 19_349_663) ^ (vz &* 83_492_791))
            guard r(key, 1) >= loose * 0.5, r(key, 2) < fade + 0.35 else { continue }
            var c = vc + tear
            var ax = x, ay = y, az = z
            var h = cell * 0.46
            if loose > 0.001 {
              let dir = simd_normalize(Vec3(rs(key, 3), rs(key, 4), rs(key, 5)) + Vec3(0, 1e-3, 0))
              c += dir * (loose * size * 1.5 * r(key, 6)) + smp.t * (loose * size * 1.2 * r(key, 7))
              let spin = simd_normalize(Vec3(rs(key, 8), rs(key, 9), rs(key, 10)) + Vec3(1e-3, 0, 0))
              let ang = loose * 2.2 * rs(key, 11)
              ax = Self.rotate(x, around: spin, by: ang)
              ay = Self.rotate(y, around: spin, by: ang)
              az = Self.rotate(z, around: spin, by: ang)
              h *= 1 - 0.45 * loose
            }
            let hue = scheme(key, [0, 0.12, -0.12, 0.5], fallback: fallback)
            let level = r(key, 12)
            let color: SIMD3<Float>, glow: Float
            if level < 0.1 {
              color = hue * 0.12; glow = 0
            } else if level < 0.78 {
              color = hue; glow = 0.6 * fade
            } else {
              color = Self.mix(hue, Self.white, 0.35); glow = min(1, 0.95 * fade + 0.1)
            }
            critterCube(c, h: h, x: ax, y: ay, z: az, color: color, glow: glow)
            // Colour fringing: a red and a cyan ghost a fraction of a pixel to each side.
            if r(key, 13) < 0.05, loose < 0.5 {
              critterCube(c + ax * (cell * 0.3), h: h * 0.85, x: ax, y: ay, z: az, color: SIMD3(1, 0.1, 0.25), glow: 0.8)
              critterCube(c - ax * (cell * 0.3), h: h * 0.85, x: ax, y: ay, z: az, color: SIMD3(0.1, 0.9, 1), glow: 0.8)
            }
          }
        }
      }
    }
  }
}
