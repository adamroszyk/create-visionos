// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// More of the Garden page: dandelion clocks, water lilies, Venus flytraps, passionflower, tulips, hydrangea,
// bluebells, succulents and a pumpkin vine. The ink is the flower (the clocks' fluff, the traps' red mouths, the
// succulents' dusty leaves, the pumpkins); stems and leaves keep natural greens. Ground plants stand in world up
// along the stroke flattened, climbers twine round the stroke itself. Every element is anchored at an arc length and
// emitted in its own chunk.

import simd
import PlumeMath

extension CraftBuilder {
  // MARK: Shared

  /// A ground frame at a sample: world up, the stroke flattened, and its side.
  private func flGround(_ smp: CraftPath.Sample) -> (up: Vec3, fwd: Vec3, side: Vec3) {
    let fwd = CraftMesh.horizontal(smp.t, fallback: smp.b)
    return (Self.worldUp, fwd, simd_cross(Self.worldUp, fwd))
  }

  /// `count + 1` points on the quadratic curve from `a` to `c` pulled towards `b`: a stem without kinks.
  private func flCurve(_ a: Vec3, _ b: Vec3, _ c: Vec3, count: Int) -> [Vec3] {
    (0 ... count).map { k in
      let t = Float(k) / Float(count)
      return a * ((1 - t) * (1 - t)) + b * (2 * t * (1 - t)) + c * (t * t)
    }
  }

  /// A flat fan (one-sided, facing `face`): a hub and `count` rim points at `rim(j)` from it, lifted by `cup` into a
  /// shallow dish. Stars, florets, parachutes, with few vertices.
  private func flFan(_ c: Vec3, face: Vec3, count: Int, spin: Float, cup: Float, rim: (Int) -> Float,
                     finish: (Float) -> CraftFinish) {
    guard !mesh.isFull else { return }
    let f = simd_normalize(face)
    let (e1, e2) = CraftMesh.basis(f)
    let hub = mesh.vert(c, f, finish(0))
    var ids: [Int32] = []
    for j in 0 ..< count {
      let a = Float(j) / Float(count) * 2 * .pi + spin
      let radial = e1 * cos(a) + e2 * sin(a)
      let rr = rim(j)
      ids.append(mesh.vert(c + radial * rr + f * (rr * cup), f - radial * (cup * 0.5), finish(1)))
    }
    for j in 0 ..< count { mesh.tri(hub, ids[j], ids[(j + 1) % count]) }
  }

  /// A runcinate leaf (a dandelion's): lobes whose teeth point back towards the base.
  private func flToothedLeaf(base: Vec3, dir: Vec3, normal: Vec3, length L: Float, width W: Float, teeth: Float,
                             curl: Float, rows: Int, finish: @escaping (Float, Float) -> CraftFinish,
                             back: @escaping (Float, Float) -> CraftFinish) {
    guard L > 1e-5 else { return }
    let d = simd_normalize(dir)
    let nrm = CraftPath.perpendicular(normal, to: d) ?? CraftMesh.basis(d).0
    let side = simd_cross(d, nrm)
    mesh.sheet(rows: rows, cols: 2, { u, w in
      let x = 2 * w - 1
      let env = pow(max(sin(.pi * pow(u, 0.7)), 0), 0.9)
      let saw = u * teeth - (u * teeth).rounded(.down)
      let tooth = u > 0.8 ? 1 : 1 - 0.65 * pow(saw, 0.8)
      let hw = W * 0.5 * env * tooth
      return base + d * (u * L) + side * (x * hw) + nrm * (curl * L * u * u + 0.25 * abs(x) * hw)
    }, finish: { u, w in finish(u, abs(2 * w - 1)) }, back: { u, w in back(u, abs(2 * w - 1)) })
  }

  /// A fleshy ellipsoid (radii `rx`, `ry`, `rz` along `ex`, `ey`, `ez`) whose section is scaled by `pinch(z)` (z from
  /// -1 at the `-ez` end to 1 at the `+ez` end): spatulate leaves, pointed tips. `finish(dir)` gets the unit direction
  /// in the (ex, ey, ez) frame.
  private func flBlob(_ c: Vec3, ex: Vec3, ey: Vec3, ez: Vec3, rx: Float, ry: Float, rz: Float, rows: Int, sides: Int,
                      pinch: (Float) -> Float = { _ in 1 }, finish: (Vec3) -> CraftFinish) {
    guard rx > 1e-6, ry > 1e-6, rz > 1e-6, !mesh.isFull else { return }
    var prev: [Int32] = []
    for i in 0 ... rows {
      let phi = Float(i) / Float(rows) * .pi
      var ring: [Int32] = []
      let count = (i == 0 || i == rows) ? 1 : sides + 1
      let z = cos(phi)
      let k = max(pinch(z), 0.05)
      for j in 0 ..< count {
        let th = Float(j) / Float(sides) * 2 * .pi
        let d = Vec3(sin(phi) * cos(th), sin(phi) * sin(th), z)
        let p = c + ex * (rx * k * d.x) + ey * (ry * k * d.y) + ez * (rz * d.z)
        let n = ex * (d.x / (rx * k)) + ey * (d.y / (ry * k)) + ez * (d.z / rz)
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

  /// Slim sepals or bracts round a flower's base: folded back under a bloom, or hugging a bud.
  private func flSepals(at center: Vec3, face: Vec3, length L: Float, color: SIMD3<Float>, key: Int, back: Bool,
                        count: Int = 5, width: Float = 0.28) {
    let (e1, e2) = CraftMesh.basis(face)
    for k in 0 ..< count {
      let a = Float(k) / Float(count) * 2 * .pi + r(key, 30) * 6.28
      let radial = e1 * cos(a) + e2 * sin(a)
      let dir = simd_normalize(radial + face * (back ? -0.5 : 1.6))
      leaf(base: center, dir: dir, normal: back ? face : -radial, length: L, width: L * width, shape: .lance,
           curl: back ? -0.3 : 0.25, fold: 0.1, rows: 3, cols: 1,
           finish: { u, _ in CraftFinish(Self.tone(color, v: 0.85 + 0.3 * u), gloss: 0.3) })
    }
  }

  /// A bell or trumpet from `top` along `axis`: narrow at the top, flaring to `lobes` points that turn back at the
  /// mouth. The front of the sheet faces in (`inside`), the back out (`outside`).
  private func flBell(top: Vec3, axis: Vec3, length L: Float, radius R: Float, lobes: Int, flare: Float, waist: Float,
                      rows: Int, cols: Int, phase: Float, inside: @escaping (Float, Float) -> CraftFinish,
                      outside: @escaping (Float, Float) -> CraftFinish) {
    let f = simd_normalize(axis)
    let (e1, e2) = CraftMesh.basis(f)
    let n = Float(lobes)
    mesh.sheet(rows: rows, cols: cols, { u, w in
      let a = w * 2 * .pi + phase
      let lobe = 0.5 + 0.5 * cos(n * a)
      let lip = Self.smooth(0.65, 1, u)
      let body = pow(sin(min(u / 0.75, 1) * .pi / 2), 0.8)
      let rad = R * (waist + (1 - waist) * body) + R * flare * lip * (0.35 + 0.65 * lobe)
      let h = L * u - L * 0.22 * flare * lip * lip * lobe
      return top + f * h + (e1 * cos(a) + e2 * sin(a)) * rad
    }, finish: inside, back: outside)
  }

  // MARK: Dandelion clocks

  func dandelions() {
    let stemC = SIMD3<Float>(0.52, 0.64, 0.38)
    let leafC = SIMD3<Float>(0.16, 0.36, 0.12)
    let fluff = inkIsNeutral ? SIMD3<Float>(0.97, 0.97, 0.95) : Self.mix(Self.white, ink, 0.55)
    let achene = SIMD3<Float>(0.45, 0.33, 0.2)
    for (i, s) in stations(every: size * 0.95, offset: size * 0.3) {
      let smp = path.at(s)
      let (up, fwd, side) = flGround(smp)
      let g = girth(smp) * taper(s, start: size * 0.3, end: size * 0.5, floor: 0.5)
      let grow = growth(s, reach: size * 2.5, floor: 0.15)
      let root = smp.p + side * (rs(i, 1) * size * 0.22) + fwd * (rs(i, 2) * size * 0.1)
      // A flat rosette of deeply toothed leaves.
      for k in 0 ..< 3 + (r(i, 3) > 0.5 ? 1 : 0) {
        let key = i * 8 + k
        let a = Float(k) / 4 * 6.28 + r(key, 3) * 1.2
        let out = fwd * cos(a) + side * sin(a)
        let L = g * (0.55 + 0.3 * r(key, 4)) * max(grow, 0.5)
        let c = vary(leafC, key, hue: 0.03, sat: 0.15, val: 0.18)
        let vein = Self.mix(c, SIMD3(0.7, 0.72, 0.5), 0.4)
        flToothedLeaf(base: root, dir: simd_normalize(out + up * 0.2), normal: up, length: L, width: L * 0.36,
                      teeth: 4 + r(key, 5), curl: -0.18, rows: 12,
                      finish: { u, x in CraftFinish(x < 0.3 ? vein : Self.tone(c, v: 0.75 + 0.3 * u), gloss: 0.35) },
                      back: { _, _ in CraftFinish(Self.tone(c, s: 0.75, v: 1.1), gloss: 0.15) })
      }
      // A hollow stem, pink at the foot.
      let H = g * (1.4 + 1.2 * r(i, 5)) * grow
      let lean = simd_normalize(up + (fwd * rs(i, 6) + side * rs(i, 7)) * 0.22)
      let bend = simd_normalize(fwd * rs(i, 8) + side * rs(i, 9) + up * 0.02)
      let top = root + lean * H
      let mid = root + lean * (H * 0.5) + bend * (H * 0.1)
      let stem = flCurve(root, mid, top, count: 4)
      mesh.tube(stem, radii: [g * 0.022, g * 0.02, g * 0.018, g * 0.017, g * 0.016], sides: 4, caps: false) { k, _ in
        CraftFinish(Self.mix(SIMD3(0.62, 0.36, 0.36), stemC, min(Float(k), 1)), gloss: 0.35)
      }
      let head = simd_normalize(top - stem[3])
      if grow < 0.45 {
        // A closed bud in its bracts.
        mesh.sphere(top + head * (g * 0.08), g * 0.06, axis: head, stretch: 1.6, rows: 4, sides: 6) { _ in
          CraftFinish(SIMD3(0.34, 0.5, 0.24), gloss: 0.3)
        }
        flSepals(at: top, face: head, length: g * 0.17, color: SIMD3(0.3, 0.46, 0.2), key: i, back: false, count: 6,
                 width: 0.22)
        continue
      }
      if r(i, 10) < 0.16 {
        dandelionFlower(at: top, face: head, R: g * 0.26 * grow, key: i)
        continue
      }
      // The clock: seeds on a sphere, each a beak and a parachute; some already blown on the forward side.
      let R = g * (0.34 + 0.08 * r(i, 12)) * grow
      let ctr = top + head * (R * 0.12)
      let blown: Float = r(i, 11) > 0.55 ? 0.15 + 0.4 * r(i, 13) : 0
      let wind = simd_normalize(fwd + up * 0.35)
      mesh.sphere(ctr, R * 0.13, axis: head, stretch: 0.9, rows: 3, sides: 6) { _ in
        CraftFinish(SIMD3(0.5, 0.42, 0.28), gloss: 0.2)
      }
      flSepals(at: top, face: head, length: R * 0.42, color: SIMD3(0.36, 0.48, 0.24), key: i, back: true, count: 7,
               width: 0.2)
      let (e1, e2) = CraftMesh.basis(head)
      let n = 42
      let spin = r(i, 14) * 6.28
      for q in 0 ..< n {
        let z = 1 - (Float(q) + 0.5) / Float(n) * 2
        guard z > -0.7 else { continue }
        let th = Float(q) * 2.39996 + spin
        let d = head * z + (e1 * cos(th) + e2 * sin(th)) * (1 - z * z).squareRoot()
        if blown > 0, simd_dot(d, wind) > 1 - 2 * blown { continue }
        let key = i * 64 + q
        let reach = R * (0.92 + 0.12 * r(key, 15))
        let tip = ctr + d * reach
        let fc = Self.tone(fluff, v: 0.92 + 0.1 * r(key, 16))
        mesh.rod(ctr + d * (R * 0.1), tip, r0: R * 0.014, r1: R * 0.008, sides: 3, caps: false,
                 CraftFinish(Self.mix(fc, achene, 0.15), gloss: 0.2, glow: 0.12))
        // The parachute: a starburst of fine hairs, a shallow dish facing out.
        let pr = R * (0.2 + 0.05 * r(key, 17))
        flFan(tip, face: d, count: 14, spin: r(key, 18) * 6.28, cup: 0.3, rim: { j in j % 2 == 0 ? pr : pr * 0.16 }) { k in
          CraftFinish(Self.mix(Self.tone(fc, v: 0.85), Self.white, 0.4 * (1 - k)), gloss: 0.1, glow: 0.25 + 0.15 * (1 - k))
        }
      }
      // Seeds drifting off down the stroke, frozen as they float.
      guard grow > 0.75 else { continue }
      let drifting = blown > 0 ? 3 : (r(i, 17) > 0.6 ? 1 : 0)
      for q in 0 ..< drifting {
        let key = i * 64 + 50 + q
        let away = R * (1.6 + 2.8 * r(key, 18)) * (1 + Float(q) * 0.5)
        let p = ctr + wind * away + side * (rs(key, 19) * R * 1.4) + up * (R * (0.3 + 1.2 * r(key, 20)))
        let axis = simd_normalize(up + fwd * (0.4 * rs(key, 21)) + side * (0.4 * rs(key, 22)))
        dandelionSeed(at: p, axis: axis, R: R, color: fluff, achene: achene, key: key)
      }
    }
  }

  /// One seed adrift: the parachute on top, the long beak, the brown achene below.
  private func dandelionSeed(at p: Vec3, axis: Vec3, R: Float, color: SIMD3<Float>, achene: SIMD3<Float>, key: Int) {
    let foot = p - axis * (R * 0.75)
    mesh.rod(foot, p, r0: R * 0.012, r1: R * 0.008, sides: 3, caps: false, CraftFinish(color, gloss: 0.2, glow: 0.12))
    mesh.sphere(foot - axis * (R * 0.08), R * 0.035, axis: axis, stretch: 2.6, rows: 3, sides: 4) { _ in
      CraftFinish(achene, gloss: 0.3)
    }
    // The pappus spreads as a shallow cup of fine hairs, seen from above and below.
    let spin = r(key, 19) * 6.28
    for f in [axis, -axis] {
      // Seen from below, the same star: basis(-axis) mirrors the angles.
      flFan(p, face: f, count: 14, spin: f == axis ? spin : .pi - spin, cup: f == axis ? 0.3 : -0.3,
            rim: { j in j % 2 == 0 ? R * 0.26 : R * 0.05 }) { k in
        CraftFinish(Self.mix(color, Self.white, 0.3 * (1 - k)), gloss: 0.1, glow: 0.35)
      }
    }
  }

  /// A dandelion in flower: dense golden rays in two rings round a domed heart.
  private func dandelionFlower(at c: Vec3, face: Vec3, R: Float, key: Int) {
    let (e1, e2) = CraftMesh.basis(face)
    let gold = SIMD3<Float>(1, 0.8, 0.12)
    for ring in 0 ..< 2 {
      let n = ring == 0 ? 14 : 10
      for p in 0 ..< n {
        let a = (Float(p) + 0.5 * Float(ring)) / Float(n) * 6.28 + r(key, 40) * 6.28
        let radial = e1 * cos(a) + e2 * sin(a)
        let dir = simd_normalize(radial + face * (ring == 0 ? 0.15 : 0.7))
        let L = R * (ring == 0 ? 1 : 0.7)
        leaf(base: c + face * (R * 0.05), dir: dir, normal: face, length: L, width: L * 0.24, shape: .lance, curl: -0.1,
             fold: 0.2, rows: 2, cols: 1,
             finish: { u, _ in CraftFinish(Self.tone(gold, dh: -0.02 * (1 - u), v: 0.85 + 0.2 * u), gloss: 0.25,
                                           skin: .velvet, amount: 0.6) })
      }
    }
    mesh.sphere(c + face * (R * 0.12), R * 0.22, axis: face, stretch: 0.6, rows: 3, sides: 8) { _ in
      CraftFinish(Self.tone(gold, dh: -0.02, v: 0.85), gloss: 0.2, skin: .velvet, amount: 0.7)
    }
    flSepals(at: c, face: face, length: R * 0.6, color: SIMD3(0.3, 0.46, 0.2), key: key, back: true, count: 7, width: 0.18)
  }

  // MARK: Water lilies

  func waterLilies() {
    let padC = SIMD3<Float>(0.2, 0.46, 0.16)
    let under = SIMD3<Float>(0.5, 0.22, 0.26)
    for (i, s) in stations(every: size * 0.48, offset: size * 0.2) {
      let smp = path.at(s)
      let (up, fwd, side) = flGround(smp)
      let g = girth(smp) * taper(s, start: size * 0.3, end: size * 0.4, floor: 0.5)
      let grow = growth(s, reach: size * 2.2, floor: 0.25)
      // Pads float flat on the water at the stroke's height, a hair apart so overlaps never fight.
      let c = smp.p + side * (rs(i, 1) * g * 0.6) + fwd * (rs(i, 2) * size * 0.12) + up * (Float(i % 4) * size * 0.004)
      let R = g * (0.26 + 0.16 * r(i, 3)) * grow
      let notch = r(i, 4) * 6.28
      let gap: Float = 0.16 + 0.1 * r(i, 5)
      let pc = vary(padC, i, hue: 0.03, sat: 0.15, val: 0.2)
      let rim = Self.mix(pc, SIMD3(0.62, 0.5, 0.2), 0.45)
      let phase = r(i, 6) * 6.28
      mesh.sheet(rows: 2, cols: 14, { u, w in
        let a = notch + gap + w * (2 * .pi - 2 * gap)
        let radial = fwd * cos(a) + side * sin(a)
        let lift = Self.smooth(0.75, 1, u) * R * 0.07 + sin(a * 3 + phase) * R * 0.025 * u * u
        return c + radial * (R * u) + up * lift
      }, finish: { u, _ in
        CraftFinish(Self.mix(Self.tone(pc, v: 0.8), Self.mix(pc, rim, Self.smooth(0.85, 1, u)), u), gloss: 0.75,
                    skin: .wet, amount: 0.7)
      }, back: { u, _ in CraftFinish(Self.mix(under, pc, 0.3 * u), gloss: 0.3) })
      // Blooms sit on some pads, closed buds rise from others.
      guard r(i, 7) > 0.5 else { continue }
      let off = notch + .pi + rs(i, 8) * 0.8
      let at = c + (fwd * cos(off) + side * sin(off)) * (R * 0.35) + up * (R * 0.04)
      let color = scheme(i, [0, 0.04, -0.05], fallback: [SIMD3(0.98, 0.97, 0.94), SIMD3(0.97, 0.7, 0.8),
                                                         SIMD3(0.98, 0.9, 0.6)])
      let bc = vary(color, i, hue: 0.015, sat: 0.1, val: 0.08, k: 2)
      let B = g * (0.3 + 0.08 * r(i, 9))
      if grow < 0.6 || r(i, 10) < 0.2 {
        let lean = simd_normalize(up + fwd * (0.25 * rs(i, 11)) + side * (0.25 * rs(i, 12)))
        mesh.sphere(at + lean * (B * 0.35 * grow), B * 0.22 * grow, axis: lean, stretch: 1.8, rows: 5, sides: 8) { dir in
          let h = simd_dot(dir, lean)
          return CraftFinish(Self.mix(SIMD3(0.3, 0.42, 0.2), bc, Self.smooth(0, 0.8, h)), gloss: 0.4, skin: .translucent,
                             amount: 0.5)
        }
      } else {
        waterLily(at: at, up: up, R: B, color: bc, key: i)
        // A ripple ring round the flower.
        if r(i, 13) > 0.4 {
          let rr = B * (1.4 + 0.4 * r(i, 14))
          let pts = (0 ..< 20).map { q -> Vec3 in
            let a = Float(q) / 20 * 2 * .pi
            return c + (fwd * cos(a) + side * sin(a)) * rr + up * (R * 0.01)
          }
          mesh.tube(pts, radii: [B * 0.018], sides: 3, closed: true, up: up) { _, _ in
            CraftFinish(SIMD3(0.75, 0.86, 0.92), gloss: 0.9, skin: .wet, amount: 0.8)
          }
        }
      }
    }
  }

  /// A water lily open on the water: four green sepals, whorls of pointed petals standing up towards the heart, a ring
  /// of golden stamens.
  private func waterLily(at c: Vec3, up: Vec3, R: Float, color: SIMD3<Float>, key: Int) {
    let (e1, e2) = CraftMesh.basis(up)
    let pale = Self.mix(Self.white, color, 0.35)
    let spin = r(key, 20) * 6.28
    for k in 0 ..< 4 {
      let a = Float(k) / 4 * 6.28 + spin + 0.4
      let radial = e1 * cos(a) + e2 * sin(a)
      leaf(base: c, dir: simd_normalize(radial + up * 0.12), normal: up, length: R * 0.95, width: R * 0.36, shape: .lance,
           curl: 0.05, fold: 0.3, rows: 3, cols: 2,
           finish: { u, _ in CraftFinish(Self.mix(SIMD3(0.88, 0.86, 0.78), pale, u), gloss: 0.3, skin: .translucent,
                                         amount: 0.5) },
           back: { _, _ in CraftFinish(SIMD3(0.3, 0.42, 0.2), gloss: 0.5) })
    }
    let whorls: [(n: Int, tilt: Float, len: Float)] = [(7, 1.2, 1.0), (7, 0.9, 0.92), (5, 0.6, 0.8), (4, 0.36, 0.62)]
    for (wi, wh) in whorls.enumerated() {
      for k in 0 ..< wh.n {
        let pk = key * 40 + wi * 10 + k
        let a = (Float(k) + 0.5 * Float(wi % 2)) / Float(wh.n) * 6.28 + spin + 0.3 * rs(pk, 21)
        let radial = e1 * cos(a) + e2 * sin(a)
        let tilt = wh.tilt + 0.12 * rs(pk, 22)
        let dir = up * cos(tilt) + radial * sin(tilt)
        let inward = up * sin(tilt) - radial * cos(tilt)
        let L = R * wh.len * (0.92 + 0.15 * r(pk, 23))
        let pc = vary(color, pk, hue: 0.008, sat: 0.08, val: 0.05, k: 5)
        let base = Self.mix(Self.white, pc, 0.25 + 0.1 * Float(wi))
        leaf(base: c + up * (R * 0.04 * Float(wi)), dir: dir, normal: inward, length: L, width: L * 0.36, shape: .lance,
             curl: 0.12, fold: 0.4, rows: 3, cols: 2,
             finish: { u, x in
               CraftFinish(Self.mix(base, pc, Self.smooth(0.25, 1, u) * (1 - 0.3 * x)), gloss: 0.3, skin: .translucent,
                           amount: 0.65)
             })
      }
    }
    let gold = SIMD3<Float>(1, 0.78, 0.18)
    for k in 0 ..< 12 {
      let a = Float(k) / 12 * 6.28 + spin
      let radial = e1 * cos(a) + e2 * sin(a)
      let b = c + up * (R * 0.1) + radial * (R * 0.1)
      mesh.rod(b, b + simd_normalize(up + radial * 0.5) * (R * 0.24), r0: R * 0.03, r1: R * 0.018, sides: 3, caps: true,
               CraftFinish(Self.tone(gold, v: 0.95 + 0.1 * r(key * 12 + k, 24)), gloss: 0.3))
    }
    mesh.sphere(c + up * (R * 0.14), R * 0.13, axis: up, stretch: 0.45, rows: 3, sides: 8) { _ in
      CraftFinish(Self.tone(gold, dh: -0.02, v: 0.85), gloss: 0.3, skin: .velvet, amount: 0.6)
    }
  }

  // MARK: Venus flytraps

  func venusFlytraps() {
    let leafC = SIMD3<Float>(0.4, 0.62, 0.2)
    let mouth = inkIsNeutral ? SIMD3<Float>(0.82, 0.14, 0.12) : ink
    for (i, s) in stations(every: size * 1.26, offset: size * 0.35) {
      let smp = path.at(s)
      let (up, fwd, side) = flGround(smp)
      let g = girth(smp) * taper(s, start: size * 0.3, end: size * 0.4, floor: 0.5)
      let grow = growth(s, reach: size * 2.4, floor: 0.2)
      let root = smp.p + side * (rs(i, 1) * size * 0.15)
      let n = 4 + Int(r(i, 2) * 3)
      let spin = r(i, 3) * 6.28
      for k in 0 ..< n {
        let key = i * 16 + k
        let a = Float(k) / Float(n) * 6.28 + spin + 0.4 * rs(key, 4)
        let out = fwd * cos(a) + side * sin(a)
        let d = simd_normalize(out + up * (0.3 + 0.6 * r(key, 5)))
        let PL = g * (0.22 + 0.1 * r(key, 6)) * grow
        let lc = vary(leafC, key, hue: 0.03, sat: 0.12, val: 0.15)
        // A winged petiole, narrow at the heart and broad where the trap starts.
        let pn = CraftPath.perpendicular(up, to: d) ?? out
        leaf(base: root, dir: d, normal: pn, length: PL, width: PL * 0.5, shape: .petal, curl: 0.08, fold: 0.3,
             rows: 3, cols: 2,
             finish: { u, _ in CraftFinish(Self.tone(lc, v: 0.75 + 0.3 * u), gloss: 0.35, skin: .translucent, amount: 0.4) })
        let ax = simd_normalize(d + up * 0.35)
        let TL = g * (0.27 + 0.09 * r(key, 7)) * grow
        let mc = vary(mouth, key, hue: 0.02, sat: 0.1, val: 0.12, k: 2)
        // Most traps gape, some have snapped shut; young ones near the tip are still closed.
        let open: Float = (r(key, 8) < 0.28 || grow < 0.5) ? 0 : 0.65 + 0.35 * r(key, 9)
        flytrap(base: root + d * (PL * 0.98), axis: ax, up: up, length: TL, open: open, leaf: lc, mouth: mc, key: key)
      }
      // Now and then a tall stalk of small white flowers well above the traps.
      guard r(i, 10) > 0.72, grow > 0.6 else { continue }
      let H = g * (1.3 + 0.5 * r(i, 11))
      let lean = simd_normalize(up + side * (0.15 * rs(i, 12)))
      let top = root + lean * H
      mesh.tube([root, root + lean * (H * 0.5) + fwd * (g * 0.03), top], radii: [g * 0.02, g * 0.016, g * 0.013], sides: 4,
                caps: false) { _, _ in CraftFinish(Self.tone(leafC, v: 0.85), gloss: 0.3) }
      for q in 0 ..< 4 {
        let key = i * 16 + 10 + q
        let a = Float(q) / 4 * 6.28 + r(key, 13)
        let dir = simd_normalize(up + (fwd * cos(a) + side * sin(a)) * 0.9)
        let at = top + dir * (g * 0.12)
        mesh.rod(top, at, r0: g * 0.008, r1: g * 0.007, sides: 3, caps: false, CraftFinish(leafC, gloss: 0.3))
        let P = g * 0.09
        let (e1, e2) = CraftMesh.basis(dir)
        for p in 0 ..< 5 {
          let pa = Float(p) / 5 * 6.28
          let radial = e1 * cos(pa) + e2 * sin(pa)
          leaf(base: at, dir: simd_normalize(radial + dir * 0.4), normal: dir, length: P, width: P * 0.8, shape: .petal,
               curl: 0.1, fold: 0.2, rows: 2, cols: 2,
               finish: { u, _ in CraftFinish(Self.mix(SIMD3(0.9, 0.95, 0.85), Self.white, u), gloss: 0.25, skin: .translucent,
                                             amount: 0.6) })
        }
        mesh.sphere(at + dir * (P * 0.12), P * 0.2, axis: dir, rows: 2, sides: 5) { _ in
          CraftFinish(SIMD3(0.75, 0.8, 0.4), gloss: 0.3)
        }
      }
    }
  }

  /// A flytrap: two lobes hinged on the midrib, red and glistening inside, fringed with long cilia. Open, the lobes
  /// gape and the cilia splay; shut, the lobes bulge like a clam and the cilia cross like laced fingers.
  private func flytrap(base: Vec3, axis: Vec3, up: Vec3, length TL: Float, open: Float, leaf lc: SIMD3<Float>,
                       mouth mc: SIMD3<Float>, key: Int) {
    guard TL > 1e-5 else { return }
    let ax = simd_normalize(axis)
    let n0 = CraftPath.perpendicular(up, to: ax) ?? CraftMesh.basis(ax).0
    let sd = simd_cross(ax, n0)
    let W = TL * 0.62
    let theta: Float = 0.06 + open * 0.85
    let deep = Self.tone(mc, s: 1.1, v: 0.55)
    let rimC = SIMD3<Float>(0.75, 0.8, 0.32)
    let outC = Self.mix(lc, Self.tone(mc, v: 0.7), 0.25)
    for sgn in [Float(1), -1] {
      let o = n0 * cos(theta) + sd * (sgn * sin(theta))
      let m = n0 * sin(theta) - sd * (sgn * cos(theta))
      let bulge: Float = 0.3 + 0.15 * (1 - open)
      func pt(_ u: Float, _ w: Float) -> Vec3 {
        let h = W * pow(max(sin(.pi * u), 0), 0.6)
        let b = h * bulge * sin(.pi * w * (1 - 0.35 * open))
        return base + ax * (u * TL) + o * (w * h) - m * b
      }
      let inside: (Float, Float) -> CraftFinish = { _, w in
        let body = Self.mix(deep, mc, Self.smooth(0, 0.75, w))
        return CraftFinish(Self.mix(body, rimC, Self.smooth(0.84, 0.98, w)), gloss: 0.5, skin: .wet, amount: 0.3)
      }
      let outside: (Float, Float) -> CraftFinish = { u, w in
        CraftFinish(Self.mix(Self.tone(lc, v: 0.85), outC, w * (0.5 + 0.5 * sin(.pi * u))), gloss: 0.35,
                    skin: .translucent, amount: 0.35)
      }
      // The sheet's front faces cross(along, across); show the red on whichever side looks into the trap.
      let frontIn = simd_dot(simd_cross(ax, o), m) > 0
      mesh.sheet(rows: 5, cols: 4, pt, finish: frontIn ? inside : outside, back: frontIn ? outside : inside)
      // Cilia along the rim, staggered between the two lobes so they interlace when shut.
      let count = 7
      for j in 0 ..< count {
        let u = (Float(j) + 0.5 + (sgn < 0 ? 0.5 : 0)) / (Float(count) + 0.5)
        let p = pt(u, 1)
        let dir = open > 0 ? simd_normalize(o - m * 0.35) : simd_normalize(o * 0.5 + m * 0.85)
        let len = TL * (0.2 + 0.08 * r(key * 32 + j + (sgn < 0 ? 16 : 0), 25)) * pow(max(sin(.pi * u), 0.05), 0.3)
        mesh.rod(p, p + dir * len, r0: TL * 0.013, r1: TL * 0.004, sides: 3, caps: false,
                 CraftFinish(Self.mix(rimC, mc, 0.25), gloss: 0.3))
      }
    }
  }

  // MARK: Passionflower

  func passionflower() {
    let len = path.length
    let vineC = SIMD3<Float>(0.3, 0.48, 0.2)
    let leafC = SIMD3<Float>(0.18, 0.42, 0.15)
    func vineR(_ smp: CraftPath.Sample) -> Float {
      max(size * 0.022, girth(smp) * 0.045) * taper(smp.s, start: size * 0.3, end: size * 0.9, floor: 0.4)
    }
    func twine(_ smp: CraftPath.Sample) -> Vec3 { around(smp, smp.s / size * 1.8) * (girth(smp) * 0.07) }
    offsetTube(from: 0, to: len, step: size * 0.12, sides: 5, offset: twine, radius: vineR, finish: { smp, a in
      CraftFinish(Self.tone(vineC, v: 0.9 + 0.12 * sin(a * 6.28 * 2 + smp.s * 5)), gloss: 0.3)
    })
    for (i, s) in stations(every: size * 0.6, offset: size * 0.3) {
      let smp = path.at(s)
      let g = girth(smp)
      let grow = growth(s, reach: size * 2.4, floor: 0.2)
      let at = smp.p + twine(smp)
      let up = upish(smp)
      let sideSign: Float = i % 2 == 0 ? 1 : -1
      let out = around(smp, sideSign * (1.3 + 0.4 * rs(i, 1)))
      // A palmate leaf of five lobes on a short stalk.
      let stalkEnd = at + simd_normalize(out + up * 0.5) * (g * 0.22 * grow)
      mesh.rod(at, stalkEnd, r0: vineR(smp) * 0.5, r1: vineR(smp) * 0.35, sides: 3, caps: false,
               CraftFinish(vineC, gloss: 0.25))
      let leafDir = simd_normalize(out * 0.7 + smp.t * 0.35 + up * 0.15)
      let nrm = CraftPath.perpendicular(up, to: leafDir) ?? smp.n
      let L = g * (0.45 + 0.12 * r(i, 2)) * grow
      let lc = vary(leafC, i, hue: 0.03, sat: 0.15, val: 0.18)
      let vein = Self.mix(lc, SIMD3(0.7, 0.82, 0.5), 0.4)
      let spread: [Float] = [-1.15, -0.58, 0, 0.58, 1.15]
      let lengths: [Float] = [0.62, 0.86, 1, 0.86, 0.62]
      for k in 0 ..< 5 {
        let d = Self.rotate(leafDir, around: nrm, by: spread[k])
        let LL = L * lengths[k]
        leaf(base: stalkEnd, dir: d, normal: nrm, length: LL, width: LL * 0.34, shape: .lance, curl: -0.15, fold: 0.25,
             twist: 0.15 * rs(i * 8 + k, 3), rows: 4, cols: 2,
             finish: { u, x in CraftFinish(x < 0.2 ? vein : Self.mix(Self.tone(lc, v: 0.8), lc, u), gloss: 0.45,
                                           skin: .translucent, amount: 0.3) },
             back: { _, x in CraftFinish(x < 0.2 ? vein : Self.tone(lc, s: 0.7, v: 1.12), gloss: 0.12, skin: .translucent,
                                         amount: 0.3) })
      }
      // Tendrils coil off the vine.
      if i % 3 == 1, len - s > size * 1.2 {
        let d = simd_normalize(-out * 0.5 + smp.t * 0.8 + up * 0.2)
        let pts = Self.spiral(from: at, dir: d, axis: simd_normalize(simd_cross(d, up)), step: size * 0.09, turn: 0.65,
                              shrink: 0.9, count: 13)
        mesh.tube(pts, radii: pts.indices.map { vineR(smp) * 0.3 * (1 - Float($0) / Float(pts.count) * 0.7) }, sides: 3,
                  up: up) { _, _ in CraftFinish(Self.tone(vineC, v: 1.1), gloss: 0.3) }
      }
      // Flowers on the other side: open ones behind, furled buds near the tip.
      guard r(i, 4) > 0.5 else { continue }
      let color = scheme(i, [0, 0.05, -0.06], fallback: [SIMD3(0.42, 0.36, 0.9), SIMD3(0.6, 0.3, 0.75),
                                                         SIMD3(0.85, 0.25, 0.3)])
      let c = vary(color, i, hue: 0.02, sat: 0.1, val: 0.1, k: 2)
      let face = simd_normalize(-out * 0.75 + up * 0.55 + smp.t * 0.2)
      let stem = at + face * (g * 0.2)
      mesh.rod(at, stem, r0: vineR(smp) * 0.4, r1: vineR(smp) * 0.3, sides: 3, caps: false, CraftFinish(vineC, gloss: 0.25))
      let R = g * (0.68 + 0.12 * r(i, 5))
      if grow < 0.6 {
        mesh.sphere(stem + face * (R * 0.25 * grow), R * 0.16 * max(grow, 0.5), axis: face, stretch: 1.7, rows: 4,
                    sides: 7) { dir in
          CraftFinish(Self.mix(SIMD3(0.4, 0.55, 0.3), Self.mix(c, Self.white, 0.5), Self.smooth(0.3, 1, simd_dot(dir, face))),
                      gloss: 0.3)
        }
        flSepals(at: stem, face: face, length: R * 0.3, color: SIMD3(0.36, 0.52, 0.26), key: i, back: false, count: 3,
                 width: 0.5)
      } else {
        passionBloom(at: stem, face: face, R: R * grow, color: c, key: i)
      }
    }
    guard includesEnd else { return }
    let end = path.at(len)
    mesh.sphere(end.p + twine(end) + end.t * (size * 0.04), size * 0.045, axis: end.t, stretch: 1.8, rows: 3, sides: 6) { _ in
      CraftFinish(Self.tone(vineC, v: 1.15), gloss: 0.3)
    }
  }

  /// A passionflower: ten pale tepals laid open, a corona of filaments banded dark, white and ink, and the central
  /// column with five hanging anthers and three styles.
  private func passionBloom(at c: Vec3, face f: Vec3, R: Float, color: SIMD3<Float>, key: Int) {
    let (e1, e2) = CraftMesh.basis(f)
    let spin = r(key, 40) * 6.28
    let petal = Self.mix(Self.white, color, 0.18)
    let deep = Self.tone(color, dh: 0.04, s: 1.2, v: 0.35)
    for k in 0 ..< 10 {
      let a = Float(k) / 10 * 6.28 + spin
      let radial = e1 * cos(a) + e2 * sin(a)
      let tilt: Float = 1.3 + 0.1 * Float(k % 2)
      let dir = f * cos(tilt) + radial * sin(tilt)
      let inward = f * sin(tilt) - radial * cos(tilt)
      let sepal = k % 2 == 1
      let L = R * (sepal ? 0.95 : 0.92)
      let pc = sepal ? Self.mix(petal, SIMD3(0.75, 0.85, 0.65), 0.25) : petal
      leaf(base: c, dir: dir, normal: inward, length: L, width: L * 0.34, shape: .lance, curl: -0.04, fold: 0.18, rows: 3,
           cols: 2,
           finish: { u, _ in CraftFinish(Self.tone(pc, v: 0.9 + 0.1 * u), gloss: 0.3, skin: .translucent, amount: 0.6) },
           back: { _, _ in CraftFinish(sepal ? SIMD3(0.5, 0.65, 0.4) : Self.tone(pc, v: 0.9), gloss: 0.25,
                                       skin: .translucent, amount: 0.6) })
    }
    // The corona: fine wavy filaments radiating flat over the tepals.
    let n = 24
    for k in 0 ..< n {
      let key2 = key * 64 + k
      let a = Float(k) / Float(n) * 6.28 + spin + 0.05 * rs(key2, 41)
      let radial = e1 * cos(a) + e2 * sin(a)
      let tang = simd_cross(f, radial)
      let crimp = R * 0.035 * rs(key2, 42)
      let L = R * (0.78 + 0.1 * r(key2, 43))
      let pts = [c + radial * (R * 0.1) + f * (R * 0.08),
                 c + radial * (L * 0.36) + f * (R * 0.12) + tang * crimp,
                 c + radial * (L * 0.66) + f * (R * 0.1) - tang * crimp,
                 c + radial * L + f * (R * 0.06)]
      let tip = vary(color, key2, hue: 0.01, sat: 0.05, val: 0.08, k: 3)
      let cols: [SIMD3<Float>] = [deep, Self.white, tip, Self.tone(tip, s: 0.8, v: 1.1)]
      mesh.tube(pts, radii: [R * 0.02, R * 0.018, R * 0.016, R * 0.011], sides: 3, caps: false, up: f) { i, _ in
        CraftFinish(cols[i], gloss: 0.3)
      }
    }
    // An inner ring of short dark upright threads.
    for k in 0 ..< 12 {
      let a = Float(k) / 12 * 6.28 + spin
      let radial = e1 * cos(a) + e2 * sin(a)
      let b = c + radial * (R * 0.08) + f * (R * 0.06)
      mesh.rod(b, b + simd_normalize(f + radial * 0.6) * (R * 0.14), r0: R * 0.012, r1: R * 0.006, sides: 3, caps: false,
               CraftFinish(deep, gloss: 0.3))
    }
    // The column, its ovary, five anthers and three styles.
    let green = SIMD3<Float>(0.55, 0.68, 0.38)
    let colTop = c + f * (R * 0.32)
    mesh.rod(c, colTop, r0: R * 0.045, r1: R * 0.035, sides: 5, caps: false, CraftFinish(green, gloss: 0.35))
    mesh.sphere(colTop + f * (R * 0.04), R * 0.06, axis: f, stretch: 1.2, rows: 3, sides: 6) { _ in
      CraftFinish(Self.tone(green, v: 1.1), gloss: 0.4)
    }
    for k in 0 ..< 5 {
      let a = Float(k) / 5 * 6.28 + spin + 0.3
      let radial = e1 * cos(a) + e2 * sin(a)
      let anther = c + f * (R * 0.24) + radial * (R * 0.24)
      mesh.rod(colTop - f * (R * 0.04), anther, r0: R * 0.012, r1: R * 0.01, sides: 3, caps: false,
               CraftFinish(green, gloss: 0.3))
      mesh.sphere(anther - f * (R * 0.02), R * 0.05, axis: simd_cross(f, radial), stretch: 1.9, rows: 3, sides: 5) { _ in
        CraftFinish(SIMD3(0.85, 0.78, 0.3), gloss: 0.3, skin: .velvet, amount: 0.5)
      }
    }
    for k in 0 ..< 3 {
      let a = Float(k) / 3 * 6.28 + spin + 1
      let radial = e1 * cos(a) + e2 * sin(a)
      let tip = colTop + f * (R * 0.16) + radial * (R * 0.16)
      mesh.rod(colTop + f * (R * 0.05), tip, r0: R * 0.012, r1: R * 0.01, sides: 3, caps: false,
               CraftFinish(SIMD3(0.45, 0.25, 0.3), gloss: 0.3))
      mesh.sphere(tip, R * 0.035, rows: 3, sides: 5) { _ in CraftFinish(SIMD3(0.4, 0.22, 0.25), gloss: 0.3) }
    }
  }

  // MARK: Tulips

  func tulips() {
    let stemC = SIMD3<Float>(0.38, 0.58, 0.3)
    let leafC = SIMD3<Float>(0.26, 0.44, 0.28)
    for (i, s) in stations(every: size * 0.45, offset: size * 0.2) {
      let smp = path.at(s)
      let (up, fwd, side) = flGround(smp)
      let g = girth(smp) * taper(s, start: size * 0.3, end: size * 0.4, floor: 0.5)
      let grow = growth(s, reach: size * 2.2, floor: 0.2)
      let base = smp.p + side * (rs(i, 1) * g * 0.35) + fwd * (rs(i, 2) * size * 0.08)
      let H = g * (1.2 + 0.8 * r(i, 3)) * grow
      let lean = simd_normalize(up + (fwd * rs(i, 4) + side * rs(i, 5)) * 0.14)
      let bend = simd_normalize(fwd * rs(i, 6) + side * rs(i, 7) + up * 0.02)
      let top = base + lean * H
      let mid = base + lean * (H * 0.5) + bend * (H * 0.07)
      let stem = flCurve(base, mid, top, count: 4)
      mesh.tube(stem, radii: [g * 0.03, g * 0.028, g * 0.027, g * 0.025, g * 0.024], sides: 5, caps: false) { k, _ in
        CraftFinish(Self.tone(stemC, v: 0.9 + 0.05 * Float(k)), gloss: 0.4)
      }
      // Two broad glaucous leaves clasping the stem, channelled and arching out.
      for k in 0 ..< 2 {
        let key = i * 4 + k
        let a = r(i, 8) * 6.28 + Float(k) * 3.14 + 0.5 * rs(key, 9)
        let out = fwd * cos(a) + side * sin(a)
        let L = g * (0.8 + 0.4 * r(key, 10)) * max(grow, 0.4)
        let lc = vary(leafC, key, hue: 0.02, sat: 0.12, val: 0.12)
        leaf(base: base + up * (g * 0.05 * Float(k)), dir: simd_normalize(up * 1.3 + out * 0.6), normal: -out, length: L,
             width: L * 0.34, shape: .lance, curl: -0.35, fold: 0.55, twist: 0.25 * rs(key, 11), rows: 5, cols: 3,
             finish: { u, x in CraftFinish(Self.tone(lc, v: 0.75 + 0.25 * u + 0.1 * x), gloss: 0.4, skin: .translucent,
                                           amount: 0.25) })
      }
      let color = scheme(i, [0, 0.06, -0.06, 0.12], fallback: [SIMD3(0.88, 0.14, 0.16), SIMD3(0.98, 0.8, 0.16),
                                                                SIMD3(0.96, 0.5, 0.66), SIMD3(0.97, 0.95, 0.9),
                                                                SIMD3(0.5, 0.25, 0.6)])
      let c = vary(color, i, hue: 0.015, sat: 0.1, val: 0.1, k: 2)
      let face = simd_normalize(top - stem[3])
      let R = g * (0.24 + 0.05 * r(i, 12)) * grow
      tulipBloom(at: top, face: face, R: R, color: c, open: grow < 0.6 ? 0 : 0.15 + 0.6 * pow(r(i, 13), 2),
                 flame: r(i, 14) > 0.72, key: i)
    }
  }

  /// A tulip: three outer and three inner tepals cupped round the heart; `open` lets them lean out. Flamed ones carry
  /// a pale edge.
  private func tulipBloom(at c: Vec3, face f: Vec3, R: Float, color: SIMD3<Float>, open: Float, flame: Bool, key: Int) {
    let (e1, e2) = CraftMesh.basis(f)
    let spin = r(key, 30) * 6.28
    let edge = flame ? Self.mix(color, SIMD3(1, 0.92, 0.6), 0.75) : Self.tone(color, s: 0.85, v: 1.1)
    let heart = Self.tone(color, dh: -0.02, s: 1.1, v: 0.6)
    mesh.sphere(c - f * (R * 0.08), R * 0.15, axis: f, stretch: 1.2, rows: 3, sides: 6) { _ in
      CraftFinish(SIMD3(0.36, 0.55, 0.28), gloss: 0.4)
    }
    for k in 0 ..< 6 {
      let inner = k % 2 == 1
      let a = Float(k) / 6 * 6.28 + spin
      let radial = e1 * cos(a) + e2 * sin(a)
      let lean: Float = (inner ? 0.12 : 0.22) + open * (inner ? 0.35 : 0.55)
      let dir = simd_normalize(f + radial * lean)
      let L = R * (inner ? 1.25 : 1.35)
      let pc = vary(color, key * 8 + k, hue: 0.008, sat: 0.05, val: 0.06, k: 4)
      let shade: (Float, Float) -> CraftFinish = { u, x in
        let body = Self.mix(heart, pc, Self.smooth(0, 0.45, u))
        let rim = flame ? Self.smooth(0.55, 0.95, x + 0.2 * u) : Self.smooth(0.8, 1, u) * 0.4
        return CraftFinish(Self.mix(body, edge, rim), gloss: 0.5, skin: .translucent, amount: 0.45)
      }
      leaf(base: c + radial * (R * (inner ? 0.03 : 0.07)) - f * (R * 0.06), dir: dir, normal: -radial, length: L,
           width: L * (inner ? 0.8 : 0.74), shape: .petal, curl: 0.28 - 0.45 * open, fold: 0.5 - 0.2 * open, rows: 5,
           cols: 4, finish: shade, back: shade)
    }
  }

  // MARK: Hydrangea

  func hydrangea() {
    let leafC = SIMD3<Float>(0.11, 0.3, 0.1)
    let stemC = SIMD3<Float>(0.38, 0.42, 0.24)
    for (i, s) in stations(every: size * 0.75, offset: size * 0.3) {
      let smp = path.at(s)
      let (up, fwd, side) = flGround(smp)
      let g = girth(smp) * taper(s, start: size * 0.3, end: size * 0.4, floor: 0.5)
      let grow = growth(s, reach: size * 2.4, floor: 0.2)
      let base = smp.p + side * (rs(i, 1) * g * 0.3)
      let H = g * (0.5 + 0.45 * r(i, 2)) * grow
      let headAt = base + simd_normalize(up + side * (0.35 * rs(i, 3)) + fwd * (0.2 * rs(i, 4))) * H
      mesh.tube([base, base + up * (H * 0.5) + side * (g * 0.03 * rs(i, 5)), headAt], radii: [g * 0.035, g * 0.03, g * 0.025],
                sides: 4, caps: false) { _, _ in CraftFinish(stemC, gloss: 0.25) }
      // Broad serrated leaves in pairs below the head, dark and glossy.
      for k in 0 ..< 4 {
        let key = i * 8 + k
        let at = base + (headAt - base) * (0.3 + 0.18 * Float(k / 2))
        let a = r(i, 6) * 6.28 + Float(k / 2) * 1.57 + Float(k % 2) * 3.14 + 0.3 * rs(key, 7)
        let out = fwd * cos(a) + side * sin(a)
        let L = g * (0.48 + 0.15 * r(key, 8)) * max(grow, 0.4)
        let lc = vary(leafC, key, hue: 0.03, sat: 0.12, val: 0.18)
        let vein = Self.mix(lc, SIMD3(0.6, 0.72, 0.4), 0.35)
        leaf(base: at, dir: simd_normalize(out + up * 0.2), normal: up, length: L, width: L * 0.62, shape: .serrated,
             curl: -0.25, fold: 0.3, twist: 0.2 * rs(key, 9), rows: 5, cols: 3,
             finish: { u, x in CraftFinish(x < 0.15 ? vein : Self.mix(Self.tone(lc, v: 0.8), lc, u), gloss: 0.42) },
             back: { _, _ in CraftFinish(Self.tone(lc, s: 0.7, v: 1.15), gloss: 0.15) })
      }
      let color = scheme(i, [0, 0.05, -0.05], fallback: [SIMD3(0.45, 0.55, 0.95), SIMD3(0.92, 0.55, 0.75),
                                                         SIMD3(0.7, 0.55, 0.9), SIMD3(0.95, 0.95, 0.9)])
      let R = g * (0.36 + 0.1 * r(i, 10)) * grow
      hydrangeaHead(center: headAt + up * (R * 0.55), up: up, R: R, color: color, young: grow < 0.6, key: i)
    }
  }

  /// A mophead: a dark core covered in four-petal florets, each a shade off the head's colour, paler at the eye.
  private func hydrangeaHead(center c: Vec3, up: Vec3, R: Float, color: SIMD3<Float>, young: Bool, key: Int) {
    let lime = SIMD3<Float>(0.7, 0.82, 0.45)
    let headC = young ? Self.mix(color, lime, 0.55) : color
    mesh.sphere(c, R * 0.84, axis: up, stretch: 0.9, rows: 5, sides: 8) { _ in
      CraftFinish(Self.tone(headC, s: 0.9, v: 0.45), gloss: 0.15, skin: .velvet, amount: 0.5)
    }
    let (e1, e2) = CraftMesh.basis(up)
    let n = 34
    let spin = r(key, 31) * 6.28
    for q in 0 ..< n {
      let z = 1 - (Float(q) + 0.5) / Float(n) * 1.65
      let th = Float(q) * 2.39996 + spin
      let d = up * z + (e1 * cos(th) + e2 * sin(th)) * max(1 - z * z, 0).squareRoot()
      let fk = key * 40 + q
      let fc = vary(headC, fk, hue: 0.03, sat: 0.12, val: 0.1, k: 6)
      let eye = Self.mix(fc, young ? lime : Self.white, 0.45)
      let at = c + d * (R * (0.86 + 0.08 * r(fk, 32)))
      let face = simd_normalize(d + (e1 * rs(fk, 33) + e2 * rs(fk, 34)) * 0.25)
      let fr = R * (0.36 + 0.06 * r(fk, 35))
      // Four rounded petals: the rim swells at every other eighth and dips between.
      flFan(at, face: face, count: 16, spin: r(fk, 36) * 1.57, cup: 0.15,
            rim: { j in fr * (0.42 + 0.58 * pow(abs(cos(Float(j) / 16 * 4 * .pi)), 0.4)) }) { k in
        CraftFinish(Self.mix(eye, fc, k), gloss: 0.25, skin: .translucent, amount: 0.5)
      }
    }
  }

  // MARK: Bluebells

  func bluebells() {
    let leafC = SIMD3<Float>(0.2, 0.44, 0.16)
    let stemC = SIMD3<Float>(0.3, 0.5, 0.26)
    for (i, s) in stations(every: size * 0.56, offset: size * 0.2) {
      let smp = path.at(s)
      let (up, fwd, side) = flGround(smp)
      let g = girth(smp) * taper(s, start: size * 0.3, end: size * 0.4, floor: 0.5)
      let grow = growth(s, reach: size * 2.2, floor: 0.2)
      let base = smp.p + side * (rs(i, 1) * g * 0.35) + fwd * (rs(i, 2) * size * 0.06)
      // Strap leaves arching out of the clump.
      for k in 0 ..< 3 {
        let key = i * 8 + k
        let a = Float(k) / 3 * 6.28 + r(key, 3) * 1.5
        let out = fwd * cos(a) + side * sin(a)
        let L = g * (0.65 + 0.35 * r(key, 4)) * max(grow, 0.4)
        let lc = vary(leafC, key, hue: 0.03, sat: 0.12, val: 0.15)
        leaf(base: base, dir: simd_normalize(up * 1.2 + out * 0.7), normal: -out, length: L, width: L * 0.13,
             shape: .blade, curl: -0.55, fold: 0.35, rows: 4, cols: 1,
             finish: { u, _ in CraftFinish(Self.tone(lc, v: 0.7 + 0.35 * u), gloss: 0.35, skin: .translucent, amount: 0.3) })
      }
      // The stem rises and nods over at the top.
      let H = g * (1.1 + 0.6 * r(i, 5)) * grow
      let arch = CraftMesh.horizontal(fwd * rs(i, 6) + side * rs(i, 7) + fwd * 0.01, fallback: side)
      let steps = 6
      var pts = [base]
      var p = base
      for q in 1 ... steps {
        let t = Float(q) / Float(steps)
        let ang = t * t * 1.5
        p += (up * cos(ang) + arch * sin(ang)) * (H / Float(steps))
        pts.append(p)
      }
      mesh.tube(pts, radii: pts.indices.map { g * 0.022 * (1 - Float($0) / Float(steps) * 0.5) }, sides: 4, caps: true,
                capStart: false, up: arch) { _, _ in CraftFinish(stemC, gloss: 0.3) }
      let color = scheme(i, [0, 0.05, -0.04], fallback: [SIMD3(0.36, 0.42, 0.9), SIMD3(0.48, 0.38, 0.86),
                                                         SIMD3(0.94, 0.94, 0.96)])
      let c = vary(color, i, hue: 0.015, sat: 0.1, val: 0.1, k: 2)
      let bellCount = grow < 0.5 ? 2 : 5
      // Bells hang along one side (the outside of the arch), largest lowest, buds at the tip.
      for b in 0 ..< bellCount {
        let key = i * 8 + b
        let j = steps - bellCount + b
        let at = pts[max(j, 2)]
        let t = Float(b) / Float(max(bellCount - 1, 1))
        let bud = b >= bellCount - 1 || grow < 0.5
        let Rb = g * 0.1 * (1.15 - 0.4 * t) * grow
        let hang = simd_normalize(-up + arch * (0.35 + 0.2 * rs(key, 8)) + simd_cross(up, arch) * (0.3 * rs(key, 9)))
        let pedEnd = at + simd_normalize(arch * 0.5 - up * 0.3 + simd_cross(up, arch) * (0.4 * rs(key, 10))) * (g * 0.07)
        mesh.rod(at, pedEnd, r0: g * 0.01, r1: g * 0.008, sides: 3, caps: false, CraftFinish(stemC, gloss: 0.3))
        if bud {
          mesh.sphere(pedEnd + hang * (Rb * 0.7), Rb * 0.45, axis: hang, stretch: 1.5, rows: 4, sides: 6) { dir in
            CraftFinish(Self.mix(Self.tone(c, v: 0.6), c, Self.smooth(-0.5, 0.8, simd_dot(dir, hang))), gloss: 0.3,
                        skin: .translucent, amount: 0.5)
          }
          continue
        }
        let deep = Self.tone(c, s: 1.1, v: 0.65)
        let pale = Self.mix(c, Self.white, 0.35)
        mesh.sphere(pedEnd + hang * (Rb * 0.1), Rb * 0.32, axis: hang, stretch: 0.8, rows: 3, sides: 6) { _ in
          CraftFinish(deep, gloss: 0.3)
        }
        flBell(top: pedEnd, axis: hang, length: Rb * 2.1, radius: Rb * 0.55, lobes: 6, flare: 0.55, waist: 0.5, rows: 3,
               cols: 12, phase: r(key, 11) * 6.28,
               inside: { u, _ in CraftFinish(Self.mix(deep, pale, u), gloss: 0.3, skin: .translucent, amount: 0.6) },
               outside: { u, _ in CraftFinish(Self.mix(deep, c, Self.smooth(0, 0.6, u)), gloss: 0.35, skin: .translucent,
                                              amount: 0.6) })
      }
    }
  }

  // MARK: Succulents

  func succulents() {
    let sage = SIMD3<Float>(0.55, 0.68, 0.6)
    let gritC = SIMD3<Float>(0.62, 0.58, 0.52)
    for (i, s) in stations(every: size * 0.5, offset: size * 0.22) {
      let smp = path.at(s)
      let (up, fwd, side) = flGround(smp)
      let g = girth(smp) * taper(s, start: size * 0.3, end: size * 0.4, floor: 0.5)
      let grow = growth(s, reach: size * 2, floor: 0.25)
      let base = smp.p + side * (rs(i, 1) * g * 0.35) + fwd * (rs(i, 2) * size * 0.08)
      let color = scheme(i, [0, 0.06, -0.08, 0.3], fallback: [sage, SIMD3(0.62, 0.62, 0.72), SIMD3(0.5, 0.62, 0.42),
                                                               SIMD3(0.72, 0.58, 0.62)])
      let c = Self.mix(vary(color, i, hue: 0.02, sat: 0.1, val: 0.1, k: 2), sage, 0.25)
      let R = g * (0.36 + 0.16 * r(i, 3)) * grow
      let kind = r(i, 4)
      if kind < 0.6 {
        echeveria(at: base, up: up, R: R, color: c, leaves: 18, key: i)
        // Now and then an arching stalk of coral bells.
        if r(i, 5) > 0.75, grow > 0.7 {
          succulentStalk(from: base + up * (R * 0.3), up: up, out: CraftMesh.horizontal(fwd * rs(i, 6) + side, fallback: side),
                         H: R * 2.2, key: i)
        }
      } else if kind < 0.85 {
        haworthia(at: base, up: up, R: R * 0.9, color: c, key: i)
      } else {
        // A hen and her chicks: one rosette with small ones round it.
        echeveria(at: base, up: up, R: R * 0.8, color: c, leaves: 14, key: i)
        for q in 0 ..< 3 {
          let key = i * 8 + q
          let a = Float(q) / 3 * 6.28 + r(key, 7) * 2
          let p = base + (fwd * cos(a) + side * sin(a)) * (R * 0.95)
          echeveria(at: p, up: up, R: R * (0.32 + 0.1 * r(key, 8)), color: Self.tone(c, v: 1.05), leaves: 10, key: key + 500)
        }
      }
      // Grit between the rosettes.
      for q in 0 ..< 3 {
        let key = i * 8 + q
        let a = r(key, 9) * 6.28
        let p = base + (fwd * cos(a) + side * sin(a)) * (R * (1.0 + 0.5 * r(key, 10)))
        let pr = g * (0.03 + 0.03 * r(key, 11))
        mesh.sphere(p, pr, axis: simd_normalize(up + fwd * rs(key, 12)), stretch: 0.6, rows: 3, sides: 5) { _ in
          CraftFinish(Self.tone(gritC, v: 0.75 + 0.4 * r(key, 13)), gloss: 0.15)
        }
      }
    }
  }

  /// An echeveria: plump spatulate leaves in a golden-angle spiral, upright at the heart and flat outside, pointed
  /// tips flushed pink, a powdery bloom.
  private func echeveria(at c: Vec3, up: Vec3, R: Float, color: SIMD3<Float>, leaves n: Int, key: Int) {
    let (e1, e2) = CraftMesh.basis(up)
    let flush = Self.mix(SIMD3(0.88, 0.4, 0.45), Self.tone(color, dh: -0.1, s: 1.3), 0.3)
    let spin = r(key, 40) * 6.28
    for k in 0 ..< n {
      let t = Float(k) / Float(n - 1)
      let a = Float(k) * 2.39996 + spin
      let radial = e1 * cos(a) + e2 * sin(a)
      let tilt = 0.3 + t * 1.05
      let dir = up * cos(tilt) + radial * sin(tilt)
      let nrm = up * sin(tilt) - radial * cos(tilt)
      let L = R * (0.35 + 0.65 * pow(t, 0.7))
      let lc = Self.mix(Self.mix(color, Self.white, 0.12 * (1 - t)), vary(color, key * 32 + k, hue: 0.01, sat: 0.08, val: 0.08),
                        t)
      let tipC = Self.mix(lc, flush, 0.75)
      flBlob(c + dir * (L * 0.5) + up * (R * 0.05), ex: simd_cross(dir, nrm), ey: nrm, ez: dir, rx: L * 0.24, ry: L * 0.1,
             rz: L * 0.5, rows: 4, sides: 6,
             pinch: { z in (0.5 + 0.5 * Self.smooth(-1, 0.2, z)) * (1 - 0.6 * Self.smooth(0.45, 1, z)) },
             finish: { d in
               CraftFinish(Self.mix(lc, tipC, Self.smooth(0.4, 0.95, d.z)), gloss: 0.15, skin: .velvet, amount: 0.35)
             })
    }
  }

  /// A zebra haworthia: stiff tapering leaves standing up from the heart, banded with white tubercles outside.
  private func haworthia(at c: Vec3, up: Vec3, R: Float, color: SIMD3<Float>, key: Int) {
    let (e1, e2) = CraftMesh.basis(up)
    let green = Self.mix(color, SIMD3(0.18, 0.36, 0.2), 0.55)
    let spin = r(key, 41) * 6.28
    let n = 9
    for k in 0 ..< n {
      let t = Float(k) / Float(n - 1)
      let a = Float(k) * 2.39996 + spin
      let radial = e1 * cos(a) + e2 * sin(a)
      let tilt = 0.2 + t * 0.7
      let dir = up * cos(tilt) + radial * sin(tilt)
      let nrm = up * sin(tilt) - radial * cos(tilt)
      let L = R * (0.7 + 0.6 * t)
      let lc = vary(green, key * 32 + k, hue: 0.02, sat: 0.1, val: 0.12)
      flBlob(c + dir * (L * 0.5), ex: simd_cross(dir, nrm), ey: nrm, ez: dir, rx: L * 0.14, ry: L * 0.08, rz: L * 0.5,
             rows: 8, sides: 5,
             pinch: { z in 1 - 0.85 * Self.smooth(-0.3, 1, z) },
             finish: { d in
               // White bands on the outer face (towards -ey).
               let band = Self.smooth(0.3, 0.7, sin(d.z * 15)) * Self.smooth(0.1, -0.4, d.y)
               return CraftFinish(Self.mix(lc, SIMD3(0.92, 0.94, 0.88), band * 0.8), gloss: 0.35)
             })
    }
  }

  /// An echeveria's flower stalk: an arching stem with a row of coral bell buds.
  private func succulentStalk(from p: Vec3, up: Vec3, out: Vec3, H: Float, key: Int) {
    var pts = [p]
    var q = p
    for k in 1 ... 5 {
      let ang = Float(k) / 5 * 1.3
      q += (up * cos(ang) + out * sin(ang)) * (H / 5)
      pts.append(q)
    }
    let stalkC = SIMD3<Float>(0.72, 0.5, 0.45)
    mesh.tube(pts, radii: [H * 0.02, H * 0.012], sides: 4, caps: true, up: out) { _, _ in CraftFinish(stalkC, gloss: 0.3) }
    let coral = SIMD3<Float>(0.98, 0.5, 0.35)
    for k in 2 ... 5 {
      let a = pts[k]
      let hang = simd_normalize(-up + out * 0.3)
      mesh.sphere(a + hang * (H * 0.05), H * 0.04, axis: hang, stretch: 1.5, rows: 3, sides: 6) { dir in
        CraftFinish(Self.mix(coral, SIMD3(1, 0.85, 0.4), Self.smooth(0.4, 1, simd_dot(dir, hang))), gloss: 0.35)
      }
    }
  }

  // MARK: Pumpkin vine

  func pumpkinVine() {
    let len = path.length
    let vineC = SIMD3<Float>(0.34, 0.5, 0.2)
    let leafC = SIMD3<Float>(0.13, 0.33, 0.1)
    func vineR(_ smp: CraftPath.Sample) -> Float {
      max(size * 0.03, girth(smp) * 0.055) * taper(smp.s, start: size * 0.3, end: size * 1.0, floor: 0.35)
    }
    // The vine snakes from side to side as it runs.
    func wander(_ smp: CraftPath.Sample) -> Vec3 {
      flGround(smp).side * (sin(smp.s / size * 2.2) * girth(smp) * 0.12)
    }
    offsetTube(from: 0, to: len, step: size * 0.12, sides: 6, offset: wander, radius: vineR, finish: { smp, a in
      let ridge = pow(abs(cos(a * .pi * 5)), 2)
      return CraftFinish(Self.tone(vineC, v: 0.82 + 0.25 * ridge + 0.05 * sin(smp.s * 9)), gloss: 0.25, skin: .velvet,
                         amount: 0.3)
    })
    for (i, s) in stations(every: size * 0.55, offset: size * 0.25) {
      let smp = path.at(s)
      let (up, fwd, side) = flGround(smp)
      let g = girth(smp)
      let grow = growth(s, reach: size * 2.5, floor: 0.2)
      let at = smp.p + wander(smp)
      let sideSign: Float = i % 2 == 0 ? 1 : -1
      let out = side * sideSign
      let vr = vineR(smp)
      // A big lobed leaf held up like an umbrella on a long hollow stalk.
      let leafAt = at + up * (g * 0.5 * grow) + out * (g * 0.22 * grow) + fwd * (g * 0.08)
      let stalk = flCurve(at, at + up * (g * 0.4 * grow), leafAt, count: 4)
      mesh.tube(stalk, radii: [vr * 0.55, vr * 0.5, vr * 0.45, vr * 0.4, vr * 0.38], sides: 4, caps: false) { _, _ in
        CraftFinish(Self.tone(vineC, v: 1.05), gloss: 0.3)
      }
      let L = g * (0.5 + 0.12 * r(i, 1)) * grow
      let main = simd_normalize(out * 0.75 + fwd * (0.35 * rs(i, 2)) + up * 0.12)
      let nrm = simd_normalize(up + out * 0.25)
      let lc = vary(leafC, i, hue: 0.03, sat: 0.12, val: 0.15)
      let silver = Self.mix(lc, SIMD3(0.75, 0.82, 0.7), 0.5)
      let spread: [Float] = [-1.3, -0.65, 0, 0.65, 1.3]
      let lengths: [Float] = [0.62, 0.86, 1, 0.86, 0.62]
      for k in 0 ..< 5 {
        let d = Self.rotate(main, around: nrm, by: spread[k])
        let LL = L * lengths[k]
        leaf(base: leafAt, dir: d, normal: nrm, length: LL, width: LL * 0.8, shape: .ovate, curl: -0.12, fold: 0.15,
             ruffle: 0.35, twist: 0.1 * rs(i * 8 + k, 3), rows: 4, cols: 3,
             finish: { u, x in
               let blotch = x < 0.3 ? Self.smooth(0.15, 0.5, u) * (1 - Self.smooth(0.6, 0.9, u)) : 0
               return CraftFinish(Self.mix(Self.mix(Self.tone(lc, v: 0.75), lc, u), silver, blotch * 0.6), gloss: 0.2)
             },
             back: { _, _ in CraftFinish(Self.tone(lc, s: 0.7, v: 1.1), gloss: 0.1, skin: .velvet, amount: 0.4) })
      }
      // Corkscrew tendrils.
      if i % 3 == 2, len - s > size * 1.2 {
        let d = simd_normalize(-out * 0.6 + fwd * 0.6 + up * 0.35)
        let pts = Self.spiral(from: at, dir: d, axis: simd_normalize(simd_cross(d, up)), step: size * 0.09, turn: 0.7,
                              shrink: 0.9, count: 13)
        mesh.tube(pts, radii: pts.indices.map { vr * 0.3 * (1 - Float($0) / Float(pts.count) * 0.7) }, sides: 3, up: up) { _, _ in
          CraftFinish(Self.tone(vineC, v: 1.1), gloss: 0.3)
        }
      }
      // Pumpkins lie beside the vine on the other side; golden flowers open between them.
      if i % 4 == 1, r(i, 4) > 0.15 {
        let color = scheme(i, [0, 0.03, -0.03], fallback: [SIMD3(0.95, 0.5, 0.1), SIMD3(0.96, 0.62, 0.18),
                                                           SIMD3(0.92, 0.9, 0.82), SIMD3(0.4, 0.5, 0.3)])
        let ripe = Self.smooth(0.35, 0.9, grow)
        let c = Self.mix(SIMD3(0.35, 0.5, 0.2), vary(color, i, hue: 0.015, sat: 0.1, val: 0.1, k: 2), ripe)
        let R = g * (0.36 + 0.22 * r(i, 5)) * grow
        let squash: Float = 0.68 + 0.14 * r(i, 6)
        let center = at - out * (R * 1.05 + vr) + fwd * (rs(i, 7) * g * 0.1) + up * (R * squash - vr)
        pumpkin(center: center, up: simd_normalize(up + out * (0.15 * rs(i, 8))), R: R, squash: squash, color: c, key: i)
      } else if i % 4 == 3, r(i, 9) > 0.3 {
        let face = simd_normalize(up + out * -0.5)
        let F = g * 0.22 * grow
        let fb = at - out * vr
        let gold = SIMD3<Float>(1, 0.72, 0.12)
        mesh.sphere(fb + face * (F * 0.1), F * 0.15, axis: face, stretch: 1.2, rows: 3, sides: 6) { _ in
          CraftFinish(SIMD3(0.4, 0.55, 0.25), gloss: 0.3)
        }
        flBell(top: fb + face * (F * 0.1), axis: face, length: F * 1.1, radius: F * 0.4, lobes: 5, flare: 1.2, waist: 0.35,
               rows: 3, cols: 10, phase: r(i, 10) * 6.28,
               inside: { u, _ in CraftFinish(Self.mix(SIMD3(0.95, 0.5, 0.05), gold, u), gloss: 0.3, skin: .translucent,
                                             amount: 0.7) },
               outside: { u, _ in CraftFinish(Self.mix(SIMD3(0.7, 0.65, 0.2), gold, u), gloss: 0.3, skin: .translucent,
                                              amount: 0.7) })
      }
    }
    guard includesEnd else { return }
    let end = path.at(len)
    mesh.sphere(end.p + wander(end) + end.t * (size * 0.04), size * 0.05, axis: end.t, stretch: 1.8, rows: 3, sides: 6) { _ in
      CraftFinish(Self.tone(vineC, v: 1.15), gloss: 0.3)
    }
  }

  /// A pumpkin: a squat ribbed solid, glossy, dimpled at the crown, with a ridged woody stem.
  private func pumpkin(center c: Vec3, up: Vec3, R: Float, squash: Float, color: SIMD3<Float>, key: Int) {
    guard R > 1e-5 else { return }
    let (e1, e2) = CraftMesh.basis(up)
    let n = 9
    var rings: [CraftRing] = []
    for k in 0 ... n {
      let phi = 0.08 + Float(k) / Float(n) * (.pi - 0.16)
      let rad = R * sin(phi) * (1 + 0.04 * sin(phi * 2))
      // The crown sinks into a dimple round the stem.
      let h = -cos(phi) * R * squash - R * 0.18 * pow(max(-cos(phi), 0), 8)
      rings.append(CraftRing(center: c + up * h, u: e1, v: e2, radius: rad, ribs: 10, ribDepth: 0.14))
    }
    let groove = Self.tone(color, s: 1.1, v: 0.7)
    mesh.tube(rings, sides: 30, caps: false) { k, a in
      let rib = pow(abs(cos(a * .pi * 10)), 0.6)
      let polar = abs(Float(k) / Float(n) - 0.5) * 2
      return CraftFinish(Self.mix(groove, color, rib * (1 - 0.4 * polar)), gloss: 0.6)
    }
    // A crown cap so the dimple is closed.
    let top = rings[n].center
    mesh.sphere(top, R * 0.12, axis: up, stretch: 0.4, rows: 3, sides: 8) { _ in
      CraftFinish(groove, gloss: 0.4)
    }
    // The stem: ridged, twisted a little, leaning over.
    let lean = simd_normalize(up + (e1 * rs(key, 50) + e2 * rs(key, 51)) * 0.5)
    let stemPts = [top - up * (R * 0.1), top + up * (R * 0.12), top + up * (R * 0.2) + lean * (R * 0.12)]
    var stem = CraftMesh.rings(stemPts, radii: [R * 0.1, R * 0.085, R * 0.075], up: e1)
    for k in stem.indices {
      stem[k].ribs = 5
      stem[k].ribDepth = 0.35
    }
    mesh.tube(stem, sides: 15, caps: true) { k, _ in
      CraftFinish(Self.mix(SIMD3(0.36, 0.42, 0.2), SIMD3(0.55, 0.48, 0.32), Float(k) / 2), gloss: 0.2)
    }
  }
}
