// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// The Rails & Rides page: railway track, roller coaster, toy train, monorail, marble run, water slide, suspension,
// truss and rope bridges, boardwalk. The stroke is the track or deck in 3D (it may climb, dip and curve); decks stay
// level across (world up made perpendicular to the stroke), and track kinds bank with the wrist roll. Continuous parts
// (rails, beams, chutes, decks) are profiles swept on a fixed grid of arc lengths so chunks meet ring for ring;
// sleepers, planks, posts, towers and truss panels are anchored at stations. Supports drop to a ground level found
// from the stroke near the element only (its lowest point within a few sizes, a little lower), never the whole stroke.
// Vehicles (coaster cars, the toy train, monorail pods, a rider on the slide) ride near the tip, frozen mid-run.

import simd
import PlumeMath

/// One point of a swept cross-section in the track's (side, up) plane, with its outward normal there.
private struct RideSection {
  var x: Float
  var y: Float
  var nx: Float
  var ny: Float
}

/// A vehicle's or rider's own axes about an origin: forward, up, side.
private struct RideBody {
  var o: Vec3
  var f: Vec3
  var u: Vec3
  var s: Vec3

  /// The point `x` forward, `y` up, `z` sideways, in units of `k`.
  func at(_ x: Float, _ y: Float, _ z: Float, _ k: Float) -> Vec3 { o + (f * x + u * y + s * z) * k }
}

extension CraftBuilder {
  // MARK: Shared frame, ground and sweeps

  /// The track's frame at a sample: forward along the stroke, up = world up made perpendicular to it (the frame normal
  /// on an upright stroke), turned round the stroke by the wrist roll past a small dead zone, at most `bank` radians.
  private func rideFrame(_ smp: CraftPath.Sample, bank: Float) -> (fwd: Vec3, up: Vec3, side: Vec3) {
    let fwd = smp.t
    var up = upish(smp)
    if bank > 0 {
      let side0 = simd_cross(fwd, up)
      let a = atan2(simd_dot(smp.hand, side0), simd_dot(smp.hand, up))
      let k = min(max((abs(a) - 0.2) * 0.85, 0), bank) * (a < 0 ? -1 : 1)
      up = up * cos(k) + side0 * sin(k)
    }
    return (fwd, up, simd_normalize(simd_cross(fwd, up)))
  }

  /// Level axes at a sample: forward along the stroke flattened, and sideways (both horizontal, the side on the
  /// same hand as `rideFrame`'s).
  private func rideLevel(_ smp: CraftPath.Sample) -> (fwd: Vec3, side: Vec3) {
    let fwd = CraftMesh.horizontal(smp.t, fallback: smp.b)
    return (fwd, simd_cross(fwd, Self.worldUp))
  }

  /// The ground under arc length `s`: `drop` below the lowest point of the stroke within `reach` either side. Only
  /// the stroke near the element is read (`reach` stays under the 7 sizes a chunk lies behind the tip when it
  /// freezes), so a frozen chunk never depends on where the stroke goes later.
  private func rideGround(_ s: Float, reach: Float, drop: Float) -> Float {
    var y = Float.infinity
    for k in 0 ... 12 { y = min(y, path.at(s - reach + reach * Float(k) / 6).p.y) }
    return y - drop
  }

  /// A rigid body riding the track at arc length `s`, `half` long each way: centred on the track, forward along the
  /// chord between its ends, up the track's up made perpendicular to that.
  private func ridePose(_ s: Float, half: Float, bank: Float) -> RideBody {
    let smp = path.at(s)
    let fr = rideFrame(smp, bank: bank)
    let d = path.at(min(path.length, s + half)).p - path.at(max(0, s - half)).p
    let f = simd_length(d) > 1e-6 ? simd_normalize(d) : fr.fwd
    let u = CraftPath.perpendicular(fr.up, to: f) ?? fr.up
    return RideBody(o: smp.p, f: f, u: u, s: simd_cross(f, u))
  }

  /// A closed polygon (corners in order, in units of `k`) as a hard-edged section: each edge gets its own two points
  /// with the edge's outward normal, so faces stay flat and corners crisp.
  private static func rideHard(_ corners: [SIMD2<Float>], _ k: Float) -> [RideSection] {
    var area: Float = 0
    for j in corners.indices {
      let a = corners[j], b = corners[(j + 1) % corners.count]
      area += a.x * b.y - b.x * a.y
    }
    var out: [RideSection] = []
    for j in corners.indices {
      let a = corners[j] * k, b = corners[(j + 1) % corners.count] * k
      let d = simd_normalize(b - a)
      let n = area > 0 ? SIMD2<Float>(d.y, -d.x) : SIMD2<Float>(-d.y, d.x)
      out.append(RideSection(x: a.x, y: a.y, nx: n.x, ny: n.y))
      out.append(RideSection(x: b.x, y: b.y, nx: n.x, ny: n.y))
    }
    return out
  }

  /// An axis-aligned rectangle's corners (counter-clockwise), for `rideHard`.
  private static func rideRect(_ x0: Float, _ x1: Float, _ y0: Float, _ y1: Float) -> [SIMD2<Float>] {
    [SIMD2(x0, y0), SIMD2(x1, y0), SIMD2(x1, y1), SIMD2(x0, y1)]
  }

  /// `section` swept through rings at `arcs[range]`, each placed by `place(sample)` (origin, side, up). `finish(ring,
  /// point)` shades each vertex (`ring` indexes `arcs`). Convex `caps` (already scaled) close the ends of the sweep;
  /// `lift(ring, point)` raises a point along up (lumpy gravel).
  private func rideSweep(arcs: [Float], range: ClosedRange<Int>, section: [RideSection], closed: Bool,
                         caps: [[SIMD2<Float>]], capStart: Bool, capEnd: Bool,
                         lift: ((Int, Int) -> Float)? = nil,
                         place: (CraftPath.Sample) -> (o: Vec3, side: Vec3, up: Vec3),
                         finish: (Int, Int) -> CraftFinish) {
    guard section.count >= 2, range.count >= 2, !mesh.isFull else { return }
    var starts: [Int32] = []
    var frames: [(o: Vec3, side: Vec3, up: Vec3)] = []
    for i in range {
      let f = place(path.at(arcs[i]))
      frames.append(f)
      starts.append(Int32(mesh.vertexCount))
      for (j, q) in section.enumerated() {
        let y = q.y + (lift?(i, j) ?? 0)
        mesh.vert(f.o + f.side * q.x + f.up * y, f.side * q.nx + f.up * q.ny, finish(i, j))
      }
    }
    let m = section.count
    for k in 0 ..< starts.count - 1 {
      let a = starts[k], b = starts[k + 1]
      for j in 0 ..< (closed ? m : m - 1) {
        let j1 = (j + 1) % m
        mesh.quad(a + Int32(j), a + Int32(j1), b + Int32(j1), b + Int32(j))
      }
    }
    func cap(_ f: (o: Vec3, side: Vec3, up: Vec3), away: Vec3, ring: Int) {
      for poly in caps {
        mesh.facet(poly.map { f.o + f.side * $0.x + f.up * $0.y }, outward: away, finish(ring, 0))
      }
    }
    if capStart, let a = frames.first { cap(a, away: a.o - frames[1].o, ring: range.lowerBound) }
    if capEnd, let b = frames.last { cap(b, away: b.o - frames[frames.count - 2].o, ring: range.upperBound) }
  }

  /// A section swept along the stroke from `s0` to `s1` (the stroke's end by default) on a fixed grid every `step`,
  /// emitting only this build's window of rings, so chunks meet ring for ring.
  private func rideRun(from s0: Float = 0, to s1: Float? = nil, step: Float, section: [RideSection],
                       closed: Bool = true, caps: [[SIMD2<Float>]] = [], lift: ((Int, Int) -> Float)? = nil,
                       place: (CraftPath.Sample) -> (o: Vec3, side: Vec3, up: Vec3),
                       finish: (Int, Int) -> CraftFinish) {
    let end = s1 ?? path.length
    guard end - s0 > step * 0.1 else { return }
    var arcs = Array(stride(from: s0, to: end, by: max(step, 1e-5)))
    if let l = arcs.last, end - l < step * 0.25, arcs.count > 1 { arcs[arcs.count - 1] = end } else { arcs.append(end) }
    guard let range = windowIndices(arcs) else { return }
    rideSweep(arcs: arcs, range: range, section: section, closed: closed, caps: caps,
              capStart: range.lowerBound == 0, capEnd: range.upperBound == arcs.count - 1, lift: lift, place: place,
              finish: finish)
  }

  /// A box beam from `a` to `b`, `w` wide along `across` and `h` deep in the remaining direction.
  private func rideBeam(_ a: Vec3, _ b: Vec3, across: Vec3, w: Float, h: Float, _ f: CraftFinish) {
    let d = b - a
    let l = simd_length(d)
    guard l > 1e-6 else { return }
    let y = CraftPath.perpendicular(across, to: d / l) ?? CraftMesh.basis(d / l).0
    box((a + b) * 0.5, x: d, y: y, z: simd_cross(d / l, y), half: Vec3(l * 0.5, w * 0.5, h * 0.5), f)
  }

  /// A flat disc wheel round `axis` (centred at `c`), its tyre `rim` and its hub `hub`.
  private func rideWheel(_ c: Vec3, axis: Vec3, r: Float, w: Float, rim: SIMD3<Float>, hub: SIMD3<Float>) {
    mesh.lathe(base: c - axis * (w * 0.5), axis: axis,
               profile: [(0, 0), (r * 0.55, 0), (r * 0.9, 0), (r, w * 0.2), (r, w * 0.8), (r * 0.9, w), (r * 0.55, w),
                         (0, w)], sides: 10) { k in
      k == 0 || k == 7 ? CraftFinish(hub, gloss: 0.6) : CraftFinish(rim, gloss: 0.35)
    }
  }

  /// A closed ring of tube round `axis` through `c` (a hoop, a collar, an inner tube).
  private func rideHoop(_ c: Vec3, axis: Vec3, radius: Float, thick: Float, count: Int, sides: Int, _ f: CraftFinish) {
    let (e1, e2) = CraftMesh.basis(axis)
    let pts = (0 ..< count).map { k -> Vec3 in
      let a = Float(k) / Float(count) * 2 * .pi
      return c + (e1 * cos(a) + e2 * sin(a)) * radius
    }
    mesh.tube(pts, radii: [thick], sides: sides, closed: true, up: axis) { _, _ in f }
  }

  /// An ellipsoid with radii `rx`, `ry`, `rz` along `ex`, `ey`, `ez`; `finish(d)` gets the unit direction in that
  /// frame (d.x along ex...).
  private func rideEllipsoid(_ c: Vec3, ex: Vec3, ey: Vec3, ez: Vec3, rx: Float, ry: Float, rz: Float, rows: Int,
                             sides: Int, finish: (Vec3) -> CraftFinish) {
    guard rx > 1e-6, ry > 1e-6, rz > 1e-6, !mesh.isFull else { return }
    var prev: [Int32] = []
    for i in 0 ... rows {
      let phi = Float(i) / Float(rows) * .pi
      var ring: [Int32] = []
      let count = (i == 0 || i == rows) ? 1 : sides + 1
      for j in 0 ..< count {
        let th = Float(j) / Float(sides) * 2 * .pi
        // The poles lie along ex, so a long body is round at its nose and tail.
        let d = Vec3(cos(phi), sin(phi) * cos(th), sin(phi) * sin(th))
        let p = c + ex * (rx * d.x) + ey * (ry * d.y) + ez * (rz * d.z)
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

  private static let rideSkins: [SIMD3<Float>] = [
    SIMD3(0.96, 0.8, 0.68), SIMD3(0.86, 0.64, 0.5), SIMD3(0.64, 0.45, 0.32), SIMD3(0.42, 0.29, 0.21),
  ]
  private static let rideHair: [SIMD3<Float>] = [
    SIMD3(0.18, 0.12, 0.08), SIMD3(0.52, 0.32, 0.16), SIMD3(0.88, 0.74, 0.46), SIMD3(0.08, 0.07, 0.07),
    SIMD3(0.7, 0.28, 0.12),
  ]
  private static let rideShirts: [SIMD3<Float>] = [
    SIMD3(0.95, 0.85, 0.2), SIMD3(0.2, 0.55, 0.95), SIMD3(0.95, 0.35, 0.45), SIMD3(0.3, 0.8, 0.45),
    SIMD3(0.98, 0.98, 0.96), SIMD3(0.6, 0.35, 0.85),
  ]

  /// A little rider seated at `seat` (the body's origin), `k` tall, arms flung up in a V (or forward on the bar).
  private func rideRider(_ key: Int, _ b: RideBody, k: Float, armsUp: Bool) {
    let skin = Self.rideSkins[min(Int(r(key, 1) * 4), 3)]
    let hair = Self.rideHair[min(Int(r(key, 2) * 5), 4)]
    let shirt = Self.rideShirts[min(Int(r(key, 3) * 6), 5)]
    mesh.rod(b.at(0, 0, 0, k), b.at(-0.01, 0.2, 0, k), r0: 0.07 * k, r1: 0.055 * k, sides: 7, CraftFinish(shirt, gloss: 0.2))
    let head = b.at(0, 0.29, 0, k)
    let back = simd_normalize(b.u * 0.8 - b.f * 0.6)
    mesh.sphere(head, 0.065 * k, rows: 5, sides: 8) { d in
      CraftFinish(simd_dot(d, back) > 0.2 ? hair : skin, gloss: 0.25)
    }
    for sg in [Float(-1), 1] {
      let shoulder = b.at(-0.01, 0.17, 0.06 * sg, k)
      let hand = armsUp ? b.at(0.03 + 0.03 * rs(key, 4), 0.43 + 0.04 * r(key, 5), (0.17 + 0.03 * r(key, 6)) * sg, k)
        : b.at(0.2, 0.12, 0.08 * sg, k)
      let elbow = (shoulder + hand) * 0.5 + b.s * (0.03 * sg * k)
      mesh.tube([shoulder, elbow, hand], radii: [0.022 * k], sides: 5) { _, _ in CraftFinish(shirt, gloss: 0.2) }
      mesh.sphere(hand, 0.026 * k, rows: 3, sides: 5) { _ in CraftFinish(skin, gloss: 0.2) }
    }
  }

  // MARK: Railway track

  func railwayTrack() {
    let W = size
    let bank: Float = 0.45
    let place = { (smp: CraftPath.Sample) -> (o: Vec3, side: Vec3, up: Vec3) in
      let f = self.rideFrame(smp, bank: bank)
      return (smp.p, f.side, f.up)
    }
    // The ballast bed: a speckled shoulder of grey stone.
    let stone = inkIsNeutral ? SIMD3<Float>(0.36, 0.34, 0.31) : Self.mix(SIMD3(0.36, 0.34, 0.31), ink, 0.1)
    let bed: [SIMD2<Float>] = [SIMD2(-0.82, -0.22), SIMD2(0.82, -0.22), SIMD2(0.69, -0.135), SIMD2(0.56, -0.05),
                               SIMD2(0.34, -0.05), SIMD2(0.11, -0.05), SIMD2(-0.11, -0.05), SIMD2(-0.34, -0.05),
                               SIMD2(-0.56, -0.05), SIMD2(-0.69, -0.135)]
    // Each corner (both points of a hard edge alike) is lifted by its own pebble, so the bed reads as gravel.
    rideRun(step: W * 0.3, section: Self.rideHard(bed, W), caps: [bed.map { $0 * W }], lift: { i, j in
      let c = ((j + 1) / 2) % bed.count
      return c < 2 ? 0 : self.rs(i &* 13 &+ c, 20) * 0.014 * W
    }, place: place) { i, j in
      let c = ((j + 1) / 2) % bed.count
      return CraftFinish(self.vary(stone, i &* 37 &+ c, hue: 0.03, sat: 0.4, val: 0.3), gloss: 0.08)
    }
    // Two rails: polished heads, steel cheeks, rusty webs and feet.
    let rail: [SIMD2<Float>] = [
      SIMD2(-0.05, 0), SIMD2(0.05, 0), SIMD2(0.05, 0.012), SIMD2(0.012, 0.02), SIMD2(0.012, 0.05), SIMD2(0.028, 0.053),
      SIMD2(0.028, 0.076), SIMD2(-0.028, 0.076), SIMD2(-0.028, 0.053), SIMD2(-0.012, 0.05), SIMD2(-0.012, 0.02),
      SIMD2(-0.05, 0.012),
    ]
    let railSec = Self.rideHard(rail, W)
    for sg in [Float(-1), 1] {
      rideRun(step: W * 0.2, section: railSec, place: { smp in
        let f = place(smp)
        return (f.o + f.side * (0.27 * W * sg) + f.up * (0.017 * W), f.side, f.up)
      }) { _, j in
        switch j / 2 {
        case 6: return CraftFinish(SIMD3(0.8, 0.8, 0.82), gloss: 1)
        case 5, 7: return CraftFinish(SIMD3(0.5, 0.5, 0.52), gloss: 0.8)
        default: return CraftFinish(SIMD3(0.4, 0.26, 0.17), gloss: 0.25)
        }
      }
    }
    // Timber sleepers, stained with the ink, each with steel tie plates; they settle into the bed near the tip.
    let timber = inkIsNeutral ? SIMD3<Float>(0.36, 0.26, 0.18) : Self.mix(SIMD3(0.36, 0.26, 0.18), ink, 0.55)
    for (i, s) in stations(every: W * 0.3, offset: W * 0.15) {
      let smp = path.at(s)
      let f = rideFrame(smp, bank: bank)
      let g = growth(s, reach: W * 2, floor: 0)
      let c = smp.p + f.up * (-0.03 * W + (1 - g) * 0.5 * W) + f.side * (rs(i, 1) * 0.02 * W)
      let x = simd_normalize(f.fwd + f.side * (rs(i, 2) * 0.03))
      box(c, x: x, y: f.up, z: f.side, half: Vec3(0.075 * W, 0.035 * W, 0.55 * W * (1 + 0.03 * rs(i, 3))),
          CraftFinish(vary(timber, i, hue: 0.015, sat: 0.12, val: 0.16), gloss: 0.12))
      guard g > 0.9 else { continue }
      for sg in [Float(-1), 1] {
        box(c + f.up * (0.041 * W) + f.side * (0.27 * W * sg), x: x, y: f.up, z: f.side,
            half: Vec3(0.06 * W, 0.006 * W, 0.075 * W), CraftFinish(SIMD3(0.3, 0.27, 0.25), gloss: 0.4))
      }
    }
    // Loose stones spilled down the shoulders.
    for (i, s) in stations(every: W * 0.27, offset: W * 0.1) {
      let smp = path.at(s)
      let f = rideFrame(smp, bank: bank)
      let sg: Float = r(i, 10) > 0.5 ? 1 : -1
      let x = (0.62 + 0.18 * r(i, 11)) * W * sg
      let c = smp.p + f.side * x + f.up * ((-0.05 - 0.17 * (abs(x) / W - 0.56) / 0.26) * W) + f.fwd * (rs(i, 12) * 0.1 * W)
      mesh.sphere(c, (0.03 + 0.025 * r(i, 13)) * W, axis: f.up, stretch: 0.7, rows: 3, sides: 5) { _ in
        CraftFinish(self.vary(stone, i, hue: 0.03, sat: 0.3, val: 0.3, k: 3), gloss: 0.1)
      }
    }
    // A buffer stop at the start: a striped beam on raked struts, a red lamp on top.
    if includesStart {
      let smp = path.at(0)
      let f = rideFrame(smp, bank: bank)
      let o = smp.p - f.fwd * (0.12 * W)
      let red = SIMD3<Float>(0.82, 0.12, 0.08)
      box(o + f.up * (0.2 * W), x: f.fwd, y: f.up, z: f.side, half: Vec3(0.06 * W, 0.06 * W, 0.36 * W), CraftFinish(red, gloss: 0.5))
      for k in [-1, 0, 1] {
        box(o + f.up * (0.2 * W) + f.side * (Float(k) * 0.22 * W) - f.fwd * (0.005 * W), x: f.fwd, y: f.up, z: f.side,
            half: Vec3(0.062 * W, 0.062 * W, 0.04 * W), CraftFinish(SIMD3(0.95, 0.95, 0.92), gloss: 0.5))
      }
      for sg in [Float(-1), 1] {
        let top = o + f.up * (0.2 * W) + f.side * (0.27 * W * sg)
        mesh.rod(top, top - f.fwd * (0.35 * W) - f.up * (0.2 * W), r0: 0.03 * W, r1: 0.03 * W, sides: 5,
                 CraftFinish(SIMD3(0.25, 0.23, 0.22), gloss: 0.4))
      }
      mesh.sphere(o + f.up * (0.31 * W), 0.05 * W, rows: 4, sides: 8) { _ in CraftFinish(SIMD3(1, 0.2, 0.1), gloss: 0.6, glow: 0.8) }
    }
  }

  // MARK: Roller coaster

  func rollerCoaster() {
    let W = size
    let bank: Float = 1.3
    let track = ink
    let spineC = tone(v: 0.82)
    let support = inkIsNeutral ? SIMD3<Float>(0.86, 0.86, 0.88) : Self.mix(tone(s: 0.3, v: 1.2), Self.white, 0.45)
    let L = path.length
    // Twin tubular running rails over a fat spine.
    for sg in [Float(-1), 1] {
      offsetTube(from: 0, to: L, step: W * 0.2, sides: 6, offset: { smp in
        let f = self.rideFrame(smp, bank: bank)
        return f.side * (0.26 * W * sg) + f.up * (0.05 * W)
      }, radius: { _ in 0.045 * W }, finish: { _, _ in CraftFinish(track, gloss: 0.7) })
    }
    offsetTube(from: 0, to: L, step: W * 0.2, sides: 8, offset: { smp in self.rideFrame(smp, bank: bank).up * (-0.17 * W) },
               radius: { _ in 0.075 * W }, finish: { _, _ in CraftFinish(spineC, gloss: 0.6) })
    // Cross ties: a V from each rail down to the spine, a bar between the rails.
    for (_, s) in stations(every: W * 0.36, offset: W * 0.18) {
      let smp = path.at(s)
      let f = rideFrame(smp, bank: bank)
      let spine = smp.p - f.up * (0.17 * W)
      let l = smp.p + f.side * (0.26 * W) + f.up * (0.03 * W), rr = smp.p - f.side * (0.26 * W) + f.up * (0.03 * W)
      mesh.rod(l, spine, r0: 0.022 * W, r1: 0.03 * W, sides: 5, caps: false, CraftFinish(spineC, gloss: 0.6))
      mesh.rod(rr, spine, r0: 0.022 * W, r1: 0.03 * W, sides: 5, caps: false, CraftFinish(spineC, gloss: 0.6))
      mesh.rod(l, rr, r0: 0.016 * W, r1: 0.016 * W, sides: 4, caps: false, CraftFinish(spineC, gloss: 0.6))
    }
    // Lattice towers down to the ground, rising from their footings near the tip.
    for (i, s) in stations(every: W * 2.4, offset: W * 1.2) {
      let smp = path.at(s)
      let f = rideFrame(smp, bank: bank)
      guard f.up.y > 0.4 else { continue }
      let top = smp.p - f.up * (0.24 * W)
      let ground = rideGround(s, reach: W * 4.5, drop: W * 0.8)
      let H = top.y - ground
      guard H > W * 0.5 else { continue }
      let g = growth(s, reach: W * 2.5, floor: 0)
      let lv = rideLevel(smp)
      let a0 = 0.13 * W, a1 = a0 + min(0.22 * W, H * 0.07)
      let n = max(1, Int((H / (0.42 * W)).rounded()))
      let built = Int((Float(n) * g).rounded(.down))
      func corner(_ k: Int, _ c: Int) -> Vec3 {
        let h = H * Float(k) / Float(n)
        let a = a1 + (a0 - a1) * Float(k) / Float(n)
        let sx: Float = (c == 0 || c == 3) ? -1 : 1, sz: Float = c < 2 ? -1 : 1
        return Vec3(top.x, ground + h, top.z) + lv.fwd * (a * sx) + lv.side * (a * sz)
      }
      let col = CraftFinish(vary(support, i, hue: 0, sat: 0.05, val: 0.04), gloss: 0.55)
      box(Vec3(top.x, ground + 0.05 * W, top.z), x: lv.fwd, y: Self.worldUp, z: lv.side,
          half: Vec3(a1 + 0.04 * W, 0.05 * W, a1 + 0.04 * W), CraftFinish(SIMD3(0.5, 0.49, 0.47), gloss: 0.1))
      guard built > 0 else { continue }
      for c in 0 ..< 4 {
        mesh.rod(corner(0, c), corner(built, c), r0: 0.03 * W, r1: 0.026 * W, sides: 5, caps: built == n, col)
      }
      for k in 1 ... built {
        for c in 0 ..< 4 {
          let c1 = (c + 1) % 4
          mesh.rod(corner(k, c), corner(k, c1), r0: 0.013 * W, r1: 0.013 * W, sides: 4, caps: false, col)
          let flip = (k + c) % 2 == 0
          mesh.rod(corner(k - 1, flip ? c : c1), corner(k, flip ? c1 : c), r0: 0.011 * W, r1: 0.011 * W, sides: 4,
                   caps: false, col)
        }
      }
      // The saddle: four struts gathering the column's top under the spine.
      if built == n {
        let seat = smp.p - f.up * (0.2 * W)
        for c in 0 ..< 4 { mesh.rod(corner(n, c), seat, r0: 0.022 * W, r1: 0.03 * W, sides: 5, caps: false, col) }
      }
    }
    // A train of cars near the tip, riders' arms in the air.
    guard includesEnd else { return }
    let carColors: [SIMD3<Float>] = inkIsNeutral
      ? [SIMD3(0.86, 0.14, 0.12), SIMD3(0.98, 0.78, 0.12), SIMD3(0.15, 0.45, 0.9)]
      : [tone(dh: 0.5, s: 1.1), Self.tone(SIMD3(0.98, 0.8, 0.15), v: 1), tone(dh: 0.5, s: 1.1)]
    for k in 0 ..< 3 {
      let s = L - 0.42 * W - Float(k) * 0.64 * W
      guard s > 0.3 * W else { break }
      let b = ridePose(s, half: 0.28 * W, bank: bank)
      coasterCar(k, b, W: W, color: carColors[k % carColors.count], front: k == 0)
    }
  }

  private func coasterCar(_ k: Int, _ b: RideBody, W: Float, color: SIMD3<Float>, front: Bool) {
    let dark = SIMD3<Float>(0.16, 0.16, 0.18)
    // Bogies wrapped round each rail, a chassis, then the glossy tub.
    for sx in [Float(-1), 1] {
      for sz in [Float(-1), 1] {
        box(b.at(0.19 * sx, 0.05, 0.26 * sz, W), x: b.f, y: b.u, z: b.s, half: Vec3(0.06, 0.05, 0.04) * W,
            CraftFinish(dark, gloss: 0.7))
      }
    }
    box(b.at(0, 0.13, 0, W), x: b.f, y: b.u, z: b.s, half: Vec3(0.27, 0.035, 0.27) * W, CraftFinish(dark, gloss: 0.5))
    box(b.at(-0.02, 0.24, 0, W), x: b.f, y: b.u, z: b.s, half: Vec3(0.25, 0.085, 0.27) * W, CraftFinish(color, gloss: 0.8))
    // A rolled lip along the tub's sides and a dark seat back.
    for sz in [Float(-1), 1] {
      mesh.rod(b.at(-0.26, 0.33, 0.27 * sz, W), b.at(0.22, 0.33, 0.27 * sz, W), r0: 0.025 * W, r1: 0.025 * W, sides: 6,
               CraftFinish(Self.tone(color, v: 0.75), gloss: 0.8))
    }
    box(b.at(-0.22, 0.4, 0, W), x: b.f, y: b.u, z: b.s, half: Vec3(0.03, 0.12, 0.24) * W, CraftFinish(dark, gloss: 0.3))
    if front {
      // A rounded nose and a headlamp.
      rideEllipsoid(b.at(0.25, 0.22, 0, W), ex: b.f, ey: b.u, ez: b.s, rx: 0.17 * W, ry: 0.11 * W, rz: 0.27 * W, rows: 6,
                    sides: 10) { d in
        CraftFinish(d.x > 0.85 ? SIMD3(0.98, 0.98, 0.95) : color, gloss: 0.8)
      }
    }
    // The lap bar, then two riders.
    mesh.rod(b.at(0.08, 0.36, -0.22, W), b.at(0.08, 0.36, 0.22, W), r0: 0.018 * W, r1: 0.018 * W, sides: 5,
             CraftFinish(SIMD3(0.85, 0.85, 0.88), gloss: 0.9))
    for (j, sz) in [Float(-0.12), 0.12].enumerated() {
      let seat = RideBody(o: b.at(-0.08, 0.22, sz, W), f: b.f, u: b.u, s: b.s)
      rideRider(k * 2 + j + 11, seat, k: W, armsUp: r(k * 2 + j, 40) > 0.15)
    }
  }

  // MARK: Toy train

  func toyTrain() {
    let W = size
    let L = path.length
    let place = { (smp: CraftPath.Sample) -> (o: Vec3, side: Vec3, up: Vec3) in
      let f = self.rideFrame(smp, bank: 0)
      return (smp.p, f.side, f.up)
    }
    // Beech track pieces with two grooves, a hairline gap at each joint.
    let groove: [SIMD2<Float>] = [
      SIMD2(-0.34, 0), SIMD2(0.34, 0), SIMD2(0.34, 0.1), SIMD2(0.21, 0.1), SIMD2(0.21, 0.066), SIMD2(0.15, 0.066),
      SIMD2(0.15, 0.1), SIMD2(-0.15, 0.1), SIMD2(-0.15, 0.066), SIMD2(-0.21, 0.066), SIMD2(-0.21, 0.1),
      SIMD2(-0.34, 0.1),
    ]
    let sec = Self.rideHard(groove, W)
    let capPieces = [Self.rideRect(-0.34, 0.34, 0, 0.066), Self.rideRect(0.21, 0.34, 0.066, 0.1),
                     Self.rideRect(-0.15, 0.15, 0.066, 0.1), Self.rideRect(-0.34, -0.21, 0.066, 0.1)]
      .map { $0.map { $0 * W } }
    let beech = SIMD3<Float>(0.9, 0.75, 0.53)
    let P = W * 1.6, gap = W * 0.02
    for (i, s) in stations(every: P) {
      let a = s + gap * 0.5, b = min(s + P - gap * 0.5, L)
      guard b - a > W * 0.05 else { continue }
      let n = max(2, Int(((b - a) / (W * 0.2)).rounded(.up)))
      let arcs = CraftPath.span(a, b, count: n)
      let wood = vary(beech, i, hue: 0.01, sat: 0.12, val: 0.06)
      rideSweep(arcs: arcs, range: 0 ... n, section: sec, closed: true, caps: capPieces, capStart: true, capEnd: true,
                place: place) { _, j in
        let e = j / 2
        if (3 ... 5).contains(e) || (8 ... 10).contains(e) { return CraftFinish(Self.tone(wood, v: 0.72), gloss: 0.15) }
        return CraftFinish(wood, gloss: 0.3)
      }
      // Stacked riser blocks where the track runs above the floor.
      let smp = path.at(s)
      let f = rideFrame(smp, bank: 0)
      let ground = rideGround(s, reach: W * 4.5, drop: W * 0.15)
      let base = smp.p - f.up * (0.01 * W)
      let H = base.y - ground
      guard f.up.y > 0.5, H > W * 0.3 else { continue }
      let lv = rideLevel(smp)
      let blocks = max(1, Int((H / (W * 0.3)).rounded()))
      let bh = H / Float(blocks)
      let toy: [SIMD3<Float>] = [SIMD3(0.9, 0.2, 0.15), SIMD3(0.98, 0.78, 0.15), SIMD3(0.2, 0.5, 0.9), SIMD3(0.25, 0.7, 0.35)]
      for k in 0 ..< blocks {
        let y = ground + bh * (Float(k) + 0.5)
        box(Vec3(base.x, y, base.z), x: lv.fwd, y: Self.worldUp, z: lv.side,
            half: Vec3(0.16 * W, bh * 0.47, 0.3 * W), CraftFinish(toy[(i + k) % 4], gloss: 0.45))
      }
    }
    // The train near the tip: an engine with its chimney puffing, then a coach, a wagon and a tanker.
    guard includesEnd else { return }
    let hues: [Float] = [0.5, 0.33, 0.66, 0.15]
    let primaries: [SIMD3<Float>] = [SIMD3(0.15, 0.4, 0.9), SIMD3(0.98, 0.78, 0.15), SIMD3(0.2, 0.65, 0.3),
                                     SIMD3(0.9, 0.2, 0.15)]
    var front = L - 0.06 * W
    for k in 0 ..< 4 {
      let len: Float = k == 0 ? 0.92 : 0.76
      let c = front - len * 0.5 * W
      guard c - len * 0.4 * W > 0 else { break }
      let b = ridePose(c, half: len * 0.4 * W, bank: 0)
      let color = k == 0 ? ink : (inkIsNeutral ? primaries[(k - 1) % 4] : tone(dh: hues[(k - 1) % 4], s: 1.1))
      if k == 0 { toyEngine(b, W: W, color: color) } else { toyCar(k, b, W: W, color: color) }
      front = c - (len * 0.5 + 0.1) * W
    }
  }

  /// The four wheels in the grooves, the black chassis and the red magnets at each end.
  private func toyChassis(_ b: RideBody, W: Float, half: Float) {
    let black = SIMD3<Float>(0.12, 0.12, 0.13)
    box(b.at(0, 0.2, 0, W), x: b.f, y: b.u, z: b.s, half: Vec3(half, 0.04, 0.14) * W, CraftFinish(black, gloss: 0.3))
    for x in [-half * 0.58, half * 0.58] {
      for sz in [Float(-1), 1] {
        rideWheel(b.at(x, 0.15, 0.18 * sz, W), axis: b.s, r: 0.085 * W, w: 0.05 * W, rim: black,
                  hub: SIMD3(0.98, 0.8, 0.2))
      }
    }
    for sx in [Float(-1), 1] {
      mesh.rod(b.at((half - 0.02) * sx, 0.21, 0, W), b.at((half + 0.05) * sx, 0.21, 0, W), r0: 0.02 * W, r1: 0.02 * W,
               sides: 5, CraftFinish(black, gloss: 0.4))
      mesh.sphere(b.at((half + 0.07) * sx, 0.21, 0, W), 0.035 * W, rows: 4, sides: 6) { _ in
        CraftFinish(SIMD3(0.85, 0.1, 0.08), gloss: 0.7)
      }
    }
  }

  private func toyEngine(_ b: RideBody, W: Float, color: SIMD3<Float>) {
    let black = SIMD3<Float>(0.12, 0.12, 0.13)
    let gold = SIMD3<Float>(0.98, 0.78, 0.22)
    toyChassis(b, W: W, half: 0.44)
    box(b.at(0, 0.28, 0, W), x: b.f, y: b.u, z: b.s, half: Vec3(0.44, 0.045, 0.2) * W, CraftFinish(Self.tone(color, v: 0.8), gloss: 0.5))
    // Boiler with gold bands, a dome, a flared chimney.
    mesh.rod(b.at(-0.1, 0.46, 0, W), b.at(0.34, 0.46, 0, W), r0: 0.15 * W, r1: 0.15 * W, sides: 12, CraftFinish(color, gloss: 0.65))
    for x: Float in [0.02, 0.22] {
      mesh.rod(b.at(x, 0.46, 0, W), b.at(x + 0.025, 0.46, 0, W), r0: 0.158 * W, r1: 0.158 * W, sides: 12, caps: false,
               CraftFinish(gold, gloss: 0.9))
    }
    mesh.sphere(b.at(0.1, 0.62, 0, W), 0.065 * W, rows: 5, sides: 8) { _ in CraftFinish(gold, gloss: 0.9) }
    mesh.lathe(base: b.at(0.27, 0.56, 0, W), axis: b.u,
               profile: [(0.055 * W, 0), (0.055 * W, 0.16 * W), (0.1 * W, 0.24 * W), (0.1 * W, 0.28 * W),
                         (0.065 * W, 0.28 * W), (0, 0.26 * W)], sides: 10) { _ in CraftFinish(black, gloss: 0.4) }
    // The cab: windows each side and a roof that overhangs.
    box(b.at(-0.27, 0.53, 0, W), x: b.f, y: b.u, z: b.s, half: Vec3(0.17, 0.21, 0.2) * W, CraftFinish(color, gloss: 0.6))
    for sz in [Float(-1), 1] {
      box(b.at(-0.26, 0.62, 0.2 * sz, W), x: b.f, y: b.u, z: b.s, half: Vec3(0.08, 0.065, 0.008) * W,
          CraftFinish(SIMD3(0.12, 0.16, 0.24), gloss: 0.9))
    }
    box(b.at(-0.27, 0.77, 0, W), x: b.f, y: b.u, z: b.s, half: Vec3(0.21, 0.03, 0.24) * W, CraftFinish(black, gloss: 0.5))
    box(b.at(0.45, 0.26, 0, W), x: b.f, y: b.u, z: b.s, half: Vec3(0.025, 0.05, 0.21) * W, CraftFinish(gold, gloss: 0.6))
    // A puff of steam rolling back off the chimney.
    let top = b.at(0.27, 0.86, 0, W)
    for k in 0 ..< 5 {
      let t = Float(k)
      let c = top + b.u * ((0.06 + 0.15 * t - 0.012 * t * t) * W) - b.f * ((0.03 + 0.2 * t) * W)
        + b.s * (rs(k, 70) * 0.06 * W)
      mesh.sphere(c, (0.055 + 0.022 * t) * W, rows: 5, sides: 8) { _ in
        CraftFinish(SIMD3(0.97, 0.97, 0.98), gloss: 0.05, skin: .velvet, amount: 0.8)
      }
    }
  }

  private func toyCar(_ k: Int, _ b: RideBody, W: Float, color: SIMD3<Float>) {
    toyChassis(b, W: W, half: 0.36)
    switch k % 3 {
    case 1:
      // A coach with windows and a pale roof.
      box(b.at(0, 0.41, 0, W), x: b.f, y: b.u, z: b.s, half: Vec3(0.35, 0.17, 0.2) * W, CraftFinish(color, gloss: 0.55))
      for x: Float in [-0.2, 0, 0.2] {
        for sz in [Float(-1), 1] {
          box(b.at(x, 0.46, 0.2 * sz, W), x: b.f, y: b.u, z: b.s, half: Vec3(0.065, 0.06, 0.008) * W,
              CraftFinish(SIMD3(0.95, 0.92, 0.75), gloss: 0.8))
        }
      }
      box(b.at(0, 0.6, 0, W), x: b.f, y: b.u, z: b.s, half: Vec3(0.38, 0.03, 0.23) * W,
          CraftFinish(SIMD3(0.96, 0.94, 0.9), gloss: 0.4))
    case 2:
      // An open wagon heaped with bright blocks.
      box(b.at(0, 0.27, 0, W), x: b.f, y: b.u, z: b.s, half: Vec3(0.35, 0.03, 0.2) * W, CraftFinish(color, gloss: 0.5))
      for sz in [Float(-1), 1] {
        box(b.at(0, 0.38, 0.185 * sz, W), x: b.f, y: b.u, z: b.s, half: Vec3(0.35, 0.09, 0.016) * W, CraftFinish(color, gloss: 0.5))
      }
      for sx in [Float(-1), 1] {
        box(b.at(0.335 * sx, 0.38, 0, W), x: b.f, y: b.u, z: b.s, half: Vec3(0.016, 0.09, 0.17) * W, CraftFinish(color, gloss: 0.5))
      }
      let toys: [SIMD3<Float>] = [SIMD3(0.95, 0.25, 0.2), SIMD3(0.98, 0.82, 0.2), SIMD3(0.25, 0.55, 0.95),
                                  SIMD3(0.3, 0.75, 0.4), SIMD3(0.9, 0.5, 0.85)]
      for j in 0 ..< 5 {
        let x = -0.22 + 0.11 * Float(j) + 0.03 * rs(j, 80 + k)
        let y: Float = j % 2 == 0 ? 0.39 : 0.47
        let z = 0.08 * rs(j, 82 + k)
        let tilt = simd_normalize(b.f + b.s * (rs(j, 84 + k) * 0.5))
        box(b.at(x, y, z, W), x: tilt, y: b.u, z: b.s, half: Vec3(repeating: 0.065 * W),
            CraftFinish(toys[(j + k) % 5], gloss: 0.5))
      }
    default:
      // A tanker: a round barrel on a deck, with a filler cap.
      box(b.at(0, 0.27, 0, W), x: b.f, y: b.u, z: b.s, half: Vec3(0.35, 0.03, 0.2) * W, CraftFinish(Self.tone(color, v: 0.7), gloss: 0.5))
      mesh.rod(b.at(-0.24, 0.44, 0, W), b.at(0.24, 0.44, 0, W), r0: 0.15 * W, r1: 0.15 * W, sides: 12, CraftFinish(color, gloss: 0.7))
      mesh.lathe(base: b.at(0, 0.57, 0, W), axis: b.u, profile: [(0.06 * W, 0), (0.06 * W, 0.06 * W), (0, 0.07 * W)],
                 sides: 8) { _ in CraftFinish(SIMD3(0.12, 0.12, 0.13), gloss: 0.5) }
    }
  }

  // MARK: Monorail

  func monorail() {
    let W = size
    let L = path.length
    let bank: Float = 0.3
    let place = { (smp: CraftPath.Sample) -> (o: Vec3, side: Vec3, up: Vec3) in
      let f = self.rideFrame(smp, bank: bank)
      return (smp.p, f.side, f.up)
    }
    let concrete = SIMD3<Float>(0.8, 0.79, 0.76)
    // The guideway beam: chamfered concrete, a dark running surface on top, steel power rails on its flanks.
    let beam: [SIMD2<Float>] = [SIMD2(-0.13, -0.46), SIMD2(0.13, -0.46), SIMD2(0.16, -0.43), SIMD2(0.16, -0.02),
                                SIMD2(0.14, 0), SIMD2(-0.14, 0), SIMD2(-0.16, -0.02), SIMD2(-0.16, -0.43)]
    rideRun(step: W * 0.35, section: Self.rideHard(beam, W), caps: [beam.map { $0 * W }], place: place) { i, j in
      if j / 2 == 4 { return CraftFinish(SIMD3(0.42, 0.42, 0.44), gloss: 0.4) }
      return CraftFinish(self.vary(concrete, i, hue: 0.01, sat: 0.1, val: 0.04), gloss: 0.15)
    }
    for sg in [Float(-1), 1] {
      let strip = Self.rideRect(0.16, 0.185, -0.15, -0.11).map { SIMD2($0.x * sg, $0.y) }
      rideRun(step: W * 0.35, section: Self.rideHard(sg > 0 ? strip : strip.reversed(), W), place: place) { _, _ in
        CraftFinish(SIMD3(0.6, 0.6, 0.63), gloss: 0.85)
      }
    }
    // T-shaped pillars: a round column flaring to its footing, a crossarm with bearing pads under the beam.
    for (i, s) in stations(every: W * 3, offset: W * 1.5) {
      let smp = path.at(s)
      let f = rideFrame(smp, bank: bank)
      guard f.up.y > 0.5 else { continue }
      let lv = rideLevel(smp)
      let arm = smp.p - f.up * (0.46 * W) - Self.worldUp * (0.09 * W)
      let ground = rideGround(s, reach: W * 4.5, drop: W * 2.2)
      let H = arm.y - 0.08 * W - ground
      guard H > W * 0.4 else { continue }
      let g = growth(s, reach: W * 2.5, floor: 0)
      let c = CraftFinish(vary(concrete, i, hue: 0.01, sat: 0.1, val: 0.05, k: 2), gloss: 0.15)
      let foot = Vec3(arm.x, ground, arm.z)
      box(foot + Self.worldUp * (0.05 * W), x: lv.fwd, y: Self.worldUp, z: lv.side, half: Vec3(0.3, 0.06, 0.3) * W,
          CraftFinish(SIMD3(0.62, 0.61, 0.58), gloss: 0.1))
      let h = H * g
      mesh.lathe(base: foot, axis: Self.worldUp,
                 profile: [(0.22 * W, 0), (0.2 * W, min(0.12 * W, h)), (0.13 * W, min(0.4 * W, h)), (0.13 * W, h),
                           (0.0, h)], sides: 10) { _ in c }
      guard g >= 1 else { continue }
      box(arm, x: lv.side, y: Self.worldUp, z: lv.fwd, half: Vec3(0.38, 0.08, 0.13) * W, c)
      for sg in [Float(-1), 1] {
        rideBeam(arm - lv.side * (0.13 * W * sg) - Self.worldUp * (0.08 * W),
                 foot + Self.worldUp * (H - 0.4 * W), across: lv.fwd, w: 0.16 * W, h: 0.09 * W, c)
      }
      box(arm + Self.worldUp * (0.085 * W), x: lv.side, y: Self.worldUp, z: lv.fwd, half: Vec3(0.12, 0.012, 0.09) * W,
          CraftFinish(SIMD3(0.2, 0.2, 0.22), gloss: 0.3))
    }
    // A two-car pod train gliding near the tip.
    guard includesEnd else { return }
    for k in 0 ..< 3 {
      let s = L - 0.8 * W - Float(k) * 1.56 * W
      guard s > 0.7 * W else { break }
      monorailPod(ridePose(s, half: 0.6 * W, bank: bank), W: W, front: k == 0, rear: k == 2 || s < 2.3 * W)
    }
  }

  private func monorailPod(_ b: RideBody, W: Float, front: Bool, rear: Bool) {
    let body = ink
    let glass = SIMD3<Float>(0.04, 0.06, 0.09)
    let stripe = inkIsNeutral ? SIMD3<Float>(0.15, 0.45, 0.9) : Self.mix(Self.white, tone(dh: 0.5), 0.15)
    // A long rounded-box body (a superellipse section, pinched to a bullet nose at each end) riding high over the
    // beam: a band of dark windows, a pale belt line under them, a wrap-round windscreen at each end of the train.
    let rows = 28, sides = 20
    let half: Float = 0.76, A: Float = 0.26, Hh: Float = 0.27, e: Float = 0.55
    // The cab end of the train tapers longer.
    let taperF: Float = front ? 0.5 : 0.28, taperR: Float = rear ? 0.5 : 0.28
    func k(_ x: Float) -> Float {
      let len = x > 0 ? taperF : taperR
      let t = max(0, abs(x) - (half - len)) / len
      return pow(max(0, 1 - t * t), 0.55)
    }
    var starts: [Int32] = []
    for i in 0 ... rows {
      let x = -half + 2 * half * Float(i) / Float(rows)
      let kk = max(k(x), 0.02)
      let dk = (k(x + 0.01) - k(x - 0.01)) / 0.02
      let nose = (front && x > half - 0.36) || (rear && x < -(half - 0.36))
      starts.append(Int32(mesh.vertexCount))
      for j in 0 ... sides {
        let th = Float(j) / Float(sides) * 2 * .pi
        let c = cos(th), sn = sin(th)
        let pc = (c < 0 ? -1 : 1) * pow(abs(c), e), ps = (sn < 0 ? -1 : 1) * pow(abs(sn), e)
        let nc = (c < 0 ? -1 : 1) * pow(abs(c), 2 - e) / A, ns = (sn < 0 ? -1 : 1) * pow(abs(sn), 2 - e) / Hh
        let p = b.at(x, 0.15 + ps * Hh * kk, pc * A * kk, W)
        let nrm = simd_normalize(b.u * ns + b.s * nc)
        let n = nrm - b.f * (dk * (abs(ps) * Hh + abs(pc) * A) * 0.9)
        let f: CraftFinish
        if nose, sn > 0.05 {
          f = CraftFinish(glass, gloss: 0.85)
        } else if sn > 0.42, sn < 0.93, x < half - (front ? 0.5 : 0.3), x > -half + (rear ? 0.5 : 0.3), sin(x * 26) > -0.5 {
          f = CraftFinish(glass, gloss: 0.85)
        } else if sn > 0.12, sn < 0.3 {
          f = CraftFinish(stripe, gloss: 0.5)
        } else {
          f = CraftFinish(body, gloss: 0.5)
        }
        mesh.vert(p, n, f)
      }
    }
    for i in 0 ..< rows {
      for j in 0 ..< sides {
        let a0 = starts[i] + Int32(j), b0 = starts[i + 1] + Int32(j)
        mesh.quad(a0, a0 + 1, b0 + 1, b0)
      }
    }
    // Skirts straddling the beam.
    for sz in [Float(-1), 1] {
      box(b.at(0, -0.1, 0.185 * sz, W), x: b.f, y: b.u, z: b.s, half: Vec3(0.5, 0.12, 0.02) * W,
          CraftFinish(Self.tone(body, v: 0.55), gloss: 0.5))
    }
    if front {
      for sz in [Float(-1), 1] {
        mesh.sphere(b.at(0.69, 0.07, 0.1 * sz, W), 0.03 * W, rows: 4, sides: 6) { _ in
          CraftFinish(SIMD3(1, 0.95, 0.8), gloss: 0.5, glow: 0.9)
        }
      }
    }
    if !rear {
      // The gangway to the next car.
      box(b.at(-0.76, 0.15, 0, W), x: b.f, y: b.u, z: b.s, half: Vec3(0.08, 0.15, 0.15) * W, CraftFinish(SIMD3(0.15, 0.15, 0.16), gloss: 0.3))
    }
  }

  // MARK: Marble run

  func marbleRun() {
    let W = size
    let L = path.length
    let Ro = 0.2 * W, Ri = 0.185 * W
    let place = { (smp: CraftPath.Sample) -> (o: Vec3, side: Vec3, up: Vec3) in
      let f = self.rideFrame(smp, bank: 0)
      return (smp.p, f.side, f.up)
    }
    // The glass chute: a clear tube open along its top so the marbles show.
    var sec: [RideSection] = []
    let open: Float = 125 * .pi / 180
    let n = 10
    for k in 0 ... n {
      let a = -open + 2 * open * Float(k) / Float(n)
      sec.append(RideSection(x: sin(a) * Ro, y: -cos(a) * Ro, nx: sin(a), ny: -cos(a)))
    }
    let lipR = (Ro + Ri) * 0.5
    sec.append(RideSection(x: sin(open + 0.03) * lipR, y: -cos(open + 0.03) * lipR, nx: cos(open), ny: sin(open)))
    for k in 0 ... n {
      let a = open - 2 * open * Float(k) / Float(n)
      sec.append(RideSection(x: sin(a) * Ri, y: -cos(a) * Ri, nx: -sin(a), ny: cos(a)))
    }
    sec.append(RideSection(x: sin(-open - 0.03) * lipR, y: -cos(-open - 0.03) * lipR, nx: -cos(open), ny: sin(open)))
    let glassC = Self.mix(SIMD3(0.88, 0.97, 1), ink, 0.1)
    rideRun(step: W * 0.22, section: sec, place: place) { _, j in
      CraftFinish(j < n + 2 ? glassC : Self.tone(glassC, v: 0.9), gloss: 0.55, skin: .translucent, amount: 0.7)
    }
    // Clear collars round the tube.
    let rim = Self.mix(Self.white, ink, 0.25)
    for (_, s) in stations(every: W * 0.9, offset: W * 0.45) {
      let smp = path.at(s)
      rideHoop(smp.p, axis: smp.t, radius: Ro + 0.01 * W, thick: 0.018 * W, count: 12, sides: 5, CraftFinish(rim, gloss: 0.9))
    }
    // Marbles resting in the chute: glossy glass with a twisted ribbon of colour inside.
    let hues: [Float] = [0, 0.15, 0.33, 0.5, 0.66, 0.85]
    let rainbow: [SIMD3<Float>] = [SIMD3(0.9, 0.15, 0.15), SIMD3(0.98, 0.7, 0.1), SIMD3(0.2, 0.7, 0.35),
                                   SIMD3(0.15, 0.45, 0.95), SIMD3(0.6, 0.25, 0.85), SIMD3(0.1, 0.75, 0.8)]
    for (i, s) in stations(every: W * 0.3, offset: W * 0.15) where r(i, 1) > 0.25 && s < L - 0.15 * W {
      let smp = path.at(s)
      let f = rideFrame(smp, bank: 0)
      let rm = min(0.165 * W, 0.14 * W * (0.9 + 0.2 * r(i, 2)))
      let c = smp.p - f.up * (Ri - rm - 0.005 * W) + f.side * (rs(i, 3) * 0.01 * W)
      let base = scheme(i, hues, fallback: rainbow)
      let swirl = r(i, 4) > 0.5 ? Self.white : Self.tone(base, dh: 0.5)
      let axis = simd_normalize(Vec3(rs(i, 5), rs(i, 6), rs(i, 7)) + Vec3(0, 0.01, 0))
      let (e1, e2) = CraftMesh.basis(axis)
      mesh.sphere(c, rm, rows: 6, sides: 10) { d in
        let a = atan2(simd_dot(d, e2), simd_dot(d, e1))
        let band = Self.smooth(0.55, 0.85, 0.5 + 0.5 * sin(2 * a + 5 * simd_dot(d, axis)))
        return CraftFinish(Self.mix(base, swirl, band * 0.85), gloss: 1, skin: .wet, amount: 0.9)
      }
    }
    // Little stands: a coloured post on a round foot, a collar clipping the tube.
    let woods: [SIMD3<Float>] = [SIMD3(0.92, 0.3, 0.2), SIMD3(0.98, 0.78, 0.2), SIMD3(0.25, 0.6, 0.9), SIMD3(0.35, 0.75, 0.4)]
    for (i, s) in stations(every: W * 2.4, offset: W * 1.2) {
      let smp = path.at(s)
      let f = rideFrame(smp, bank: 0)
      guard f.up.y > 0.4 else { continue }
      let bottom = smp.p - Self.worldUp * (Ro + 0.015 * W)
      let ground = rideGround(s, reach: W * 4.5, drop: W * 1.2)
      let H = bottom.y - ground
      guard H > 0.15 * W else { continue }
      let col = woods[i % 4]
      let foot = Vec3(bottom.x, ground, bottom.z)
      let h = H * growth(s, reach: W * 2, floor: 0.1)
      mesh.lathe(base: foot, axis: Self.worldUp,
                 profile: [(0.17 * W, 0), (0.17 * W, 0.04 * W), (0.12 * W, 0.06 * W), (0, 0.06 * W)], sides: 12) { _ in
        CraftFinish(Self.tone(col, v: 0.8), gloss: 0.5)
      }
      mesh.rod(foot, foot + Self.worldUp * h, r0: 0.035 * W, r1: 0.03 * W, sides: 6, CraftFinish(col, gloss: 0.5))
      rideHoop(smp.p, axis: smp.t, radius: Ro + 0.02 * W, thick: 0.028 * W, count: 12, sides: 5, CraftFinish(col, gloss: 0.6))
    }
    // A glass funnel feeding the start, a wooden cup catching marbles at the tip.
    if includesStart {
      let o = path.at(0).p - Self.worldUp * (0.02 * W)
      let prof: [(r: Float, h: Float)] = [(Ro * 1.02, 0), (Ro * 1.1, 0.12 * W), (0.42 * W, 0.42 * W), (0.46 * W, 0.47 * W)]
      mesh.lathe(base: o, axis: Self.worldUp, profile: prof, sides: 14) { _ in
        CraftFinish(glassC, gloss: 0.55, skin: .translucent, amount: 0.7)
      }
      mesh.lathe(base: o, axis: Self.worldUp, profile: prof.reversed().map { (r: $0.r - 0.012 * W, h: $0.h) }, sides: 14) { _ in
        CraftFinish(Self.tone(glassC, v: 0.9), gloss: 0.55, skin: .translucent, amount: 0.7)
      }
    }
    if includesEnd, L > W * 0.5 {
      let smp = path.at(L)
      let o = smp.p + smp.t * (0.22 * W) - Self.worldUp * (0.32 * W)
      let cup = inkIsNeutral ? SIMD3<Float>(0.75, 0.55, 0.35) : tone(v: 0.85)
      let prof: [(r: Float, h: Float)] = [(0, 0), (0.22 * W, 0.01 * W), (0.32 * W, 0.12 * W), (0.36 * W, 0.24 * W)]
      mesh.lathe(base: o, axis: Self.worldUp, profile: prof, sides: 14) { _ in CraftFinish(cup, gloss: 0.6) }
      mesh.lathe(base: o + Self.worldUp * (0.025 * W), axis: Self.worldUp,
                 profile: prof.reversed().map { (r: $0.r * 0.92, h: $0.h - 0.01 * W) }, sides: 14) { _ in
        CraftFinish(Self.tone(cup, v: 0.8), gloss: 0.6)
      }
      for k in 0 ..< 3 {
        let a = Float(k) * 2.1 + 0.4
        let c = o + Self.worldUp * (0.14 * W) + (Vec3(cos(a), 0, sin(a))) * (0.12 * W)
        let col = scheme(k + 900, hues, fallback: rainbow)
        mesh.sphere(c, 0.12 * W, rows: 6, sides: 10) { _ in CraftFinish(col, gloss: 1, skin: .wet, amount: 0.9) }
      }
    }
  }

  // MARK: Water slide

  func waterSlide() {
    let W = size
    let L = path.length
    let Ri = 0.36 * W, Ro = 0.395 * W
    let place = { (smp: CraftPath.Sample) -> (o: Vec3, side: Vec3, up: Vec3) in
      let f = self.rideFrame(smp, bank: 0)
      return (smp.p, f.side, f.up)
    }
    // The open half-pipe: glossy plastic in the ink, paler inside, a rolled lip.
    var sec: [RideSection] = []
    let open: Float = 100 * .pi / 180
    let n = 12
    for k in 0 ... n {
      let a = -open + 2 * open * Float(k) / Float(n)
      sec.append(RideSection(x: sin(a) * Ro, y: -cos(a) * Ro, nx: sin(a), ny: -cos(a)))
    }
    let lipR = (Ro + Ri) * 0.5
    sec.append(RideSection(x: sin(open + 0.04) * lipR, y: -cos(open + 0.04) * lipR, nx: cos(open), ny: sin(open)))
    for k in 0 ... n {
      let a = open - 2 * open * Float(k) / Float(n)
      sec.append(RideSection(x: sin(a) * Ri, y: -cos(a) * Ri, nx: -sin(a), ny: cos(a)))
    }
    sec.append(RideSection(x: sin(-open - 0.04) * lipR, y: -cos(-open - 0.04) * lipR, nx: -cos(open), ny: sin(open)))
    let outer = tone(v: 0.82), inner = tone(s: 0.85, v: 1.1)
    rideRun(step: W * 0.22, section: sec, place: place) { _, j in
      j <= n + 1 ? CraftFinish(outer, gloss: 0.6) : CraftFinish(inner, gloss: 0.9)
    }
    // Water rushing down the bottom: a bulging, rippled wet skin with flecks of foam.
    let depth = 0.1 * W
    let hc = (Ri * Ri - (Ri - depth) * (Ri - depth)).squareRoot() * 0.96
    let water = SIMD3<Float>(0.5, 0.8, 0.96)
    let m = 6
    let surf = (0 ... m).map { k -> RideSection in
      let x = -hc + 2 * hc * Float(k) / Float(m)
      let y = -Ri + depth + 0.014 * W * (1 - (x / hc) * (x / hc))
      let slope = -0.028 * W * x / (hc * hc)
      let nl = (slope * slope + 1).squareRoot()
      return RideSection(x: x, y: y, nx: -slope / nl, ny: 1 / nl)
    }
    rideRun(step: W * 0.16, section: surf, closed: false, place: { smp in
      let f = place(smp)
      let ripple = 0.012 * W * sin(smp.s / W * 11)
      return (f.o + f.up * ripple, f.side, f.up)
    }) { i, j in
      let s = Float(i) * 0.16
      let foam = Self.smooth(0.55, 1, 0.5 + 0.5 * sin(s * 11 + Float(j) * 1.7) * sin(s * 4.3 - Float(j)))
      return CraftFinish(Self.mix(water, Self.white, foam * 0.7), gloss: 0.95, skin: .wet, amount: 1)
    }
    // Bolted flange hoops round the outside where the sections join.
    for (_, s) in stations(every: W * 1.6, offset: W * 0.8) {
      let smp = path.at(s)
      let f = rideFrame(smp, bank: 0)
      let pts = (0 ... 10).map { k -> Vec3 in
        let a = -open + 2 * open * Float(k) / 10
        return smp.p + (f.side * sin(a) - f.up * cos(a)) * (Ro + 0.012 * W)
      }
      mesh.tube(pts, radii: [0.024 * W], sides: 5, up: smp.t) { _, _ in CraftFinish(Self.tone(outer, v: 0.8), gloss: 0.6) }
    }
    // Steel columns with a cradle under the chute.
    let steel = SIMD3<Float>(0.86, 0.86, 0.88)
    for (_, s) in stations(every: W * 2.4, offset: W * 1.2) {
      let smp = path.at(s)
      let f = rideFrame(smp, bank: 0)
      guard f.up.y > 0.5 else { continue }
      let lv = rideLevel(smp)
      let beam = smp.p - f.up * Ro - Self.worldUp * (0.06 * W)
      let ground = rideGround(s, reach: W * 4.5, drop: W * 1)
      let H = beam.y - ground
      guard H > 0.3 * W else { continue }
      let g = growth(s, reach: W * 2.5, floor: 0)
      let foot = Vec3(beam.x, ground, beam.z)
      box(foot + Self.worldUp * (0.04 * W), x: lv.fwd, y: Self.worldUp, z: lv.side, half: Vec3(0.18, 0.05, 0.18) * W,
          CraftFinish(SIMD3(0.65, 0.64, 0.6), gloss: 0.1))
      mesh.rod(foot, foot + Self.worldUp * (H * g), r0: 0.07 * W, r1: 0.06 * W, sides: 8, caps: g < 1,
               CraftFinish(steel, gloss: 0.7))
      guard g >= 1 else { continue }
      box(beam, x: lv.side, y: Self.worldUp, z: lv.fwd, half: Vec3(0.36, 0.03, 0.05) * W, CraftFinish(steel, gloss: 0.7))
      for sg in [Float(-1), 1] {
        let a: Float = 1.1
        let hold = smp.p + (f.side * (sin(a) * sg) - f.up * cos(a)) * (Ro + 0.01 * W)
        mesh.rod(beam + lv.side * (0.33 * W * sg), hold, r0: 0.022 * W, r1: 0.02 * W, sides: 5, CraftFinish(steel, gloss: 0.7))
      }
    }
    guard includesEnd, L > W * 1.4 else { return }
    // A rider on an inner tube, arms up, near the tip.
    let b = ridePose(L - 0.85 * W, half: 0.3 * W, bank: 0)
    let floatC = inkIsNeutral ? SIMD3<Float>(0.98, 0.78, 0.15) : tone(dh: 0.5, s: 1.1, v: 1.05)
    let ringC = b.at(0, 0, 0, W) - b.u * (Ri - depth - 0.06 * W)
    rideHoop(ringC, axis: b.u, radius: 0.19 * W, thick: 0.075 * W, count: 14, sides: 8, CraftFinish(floatC, gloss: 0.85))
    let seat = RideBody(o: ringC + b.u * (0.03 * W) - b.f * (0.03 * W), f: b.f, u: b.u, s: b.s)
    rideRider(77, seat, k: W * 0.95, armsUp: true)
    let skin = Self.rideSkins[min(Int(r(77, 1) * 4), 3)]
    for sz in [Float(-1), 1] {
      mesh.tube([seat.at(0, 0.02, 0.05 * sz, W), seat.at(0.2, 0.08, 0.07 * sz, W), seat.at(0.33, 0.02, 0.08 * sz, W)],
                radii: [0.03 * W], sides: 5) { _, _ in CraftFinish(skin, gloss: 0.2) }
    }
    // Spray thrown off the tip.
    let tip = path.at(L)
    let f = rideFrame(tip, bank: 0)
    let mouth = tip.p - f.up * (Ri - depth)
    for k in 0 ..< 12 {
      let t = r(k, 90)
      let c = mouth + f.fwd * ((0.08 + 0.45 * t) * W) + f.up * ((0.05 + 0.35 * r(k, 91) * (1 - t * 0.5)) * W)
        + f.side * (rs(k, 92) * (0.1 + 0.3 * t) * W)
      mesh.sphere(c, (0.018 + 0.03 * r(k, 93)) * W, rows: 3, sides: 6) { _ in
        CraftFinish(Self.mix(water, Self.white, 0.4), gloss: 0.95, skin: .wet, amount: 1)
      }
    }
  }

  // MARK: Suspension bridge

  func suspensionBridge() {
    let W = size
    let L = path.length
    let T = W * 5, Ht = W * 1.5, low = W * 0.14, cx = W * 0.56
    let paint = ink, dark = tone(v: 0.7)
    let concrete = SIMD3<Float>(0.56, 0.55, 0.52)
    let place = { (smp: CraftPath.Sample) -> (o: Vec3, side: Vec3, up: Vec3) in
      let f = self.rideFrame(smp, bank: 0)
      return (smp.p, f.side, f.up)
    }
    // The deck: an asphalt road on a slab, stiffening girders in the bridge's paint, a railing each side.
    let slab = Self.rideRect(-0.5, 0.5, -0.06, 0)
    rideRun(step: W * 0.35, section: Self.rideHard(slab, W), caps: [slab.map { $0 * W }], place: place) { _, j in
      j / 2 == 2 ? CraftFinish(SIMD3(0.24, 0.24, 0.26), gloss: 0.2) : CraftFinish(concrete, gloss: 0.15)
    }
    for sg in [Float(-1), 1] {
      let g = Self.rideRect(0.4, 0.5, -0.2, -0.06).map { SIMD2($0.x * sg, $0.y) }
      rideRun(step: W * 0.35, section: Self.rideHard(g, W), caps: [g.map { $0 * W }], place: place) { _, _ in
        CraftFinish(dark, gloss: 0.45)
      }
      offsetTube(from: 0, to: L, step: W * 0.3, sides: 5, offset: { smp in
        let f = self.rideFrame(smp, bank: 0)
        return f.side * (0.48 * W * sg) + f.up * (0.12 * W)
      }, radius: { _ in 0.012 * W }, finish: { _, _ in CraftFinish(paint, gloss: 0.5) })
    }
    // A dashed centre line.
    for (_, s) in stations(every: W * 0.45, offset: W * 0.2) {
      let smp = path.at(s)
      let f = rideFrame(smp, bank: 0)
      box(smp.p + f.up * (0.002 * W), x: f.fwd, y: f.up, z: f.side, half: Vec3(0.1, 0.004, 0.014) * W,
          CraftFinish(SIMD3(0.96, 0.9, 0.6), gloss: 0.3))
    }
    // A main cable each side: from a tower's saddle, sagging to the next tower (or down to the tip), with hangers.
    func cable(from a: Float, length len: Float, height: (Float) -> Float, hangers: Bool) {
      let n = max(6, Int((len / (W * 0.22)).rounded()))
      for sg in [Float(-1), 1] {
        var pts: [Vec3] = []
        for k in 0 ... n {
          let t = Float(k) / Float(n)
          let smp = path.at(a + len * t)
          let lv = rideLevel(smp)
          let p = smp.p + lv.side * (cx * sg) + Self.worldUp * height(t)
          pts.append(p)
          if hangers, k > 0, k < n, height(t) > W * 0.1 {
            let deck = smp.p + lv.side * (0.49 * W * sg) - Self.worldUp * (0.06 * W)
            mesh.rod(p, deck, r0: 0.008 * W, r1: 0.008 * W, sides: 4, caps: false, CraftFinish(dark, gloss: 0.5))
          }
        }
        mesh.tube(pts, radii: [0.032 * W], sides: 6) { _, _ in CraftFinish(paint, gloss: 0.6) }
      }
    }
    // The back stay from an anchorage at the start up to the first tower.
    if inWindow(0), L > T * 0.5 {
      cable(from: 0, length: T * 0.5, height: { t in W * 0.02 + (Ht - W * 0.02) * pow(t, 1.25) }, hangers: true)
      let smp = path.at(0)
      let lv = rideLevel(smp)
      box(smp.p - lv.fwd * (0.15 * W) - Self.worldUp * (0.12 * W), x: lv.fwd, y: Self.worldUp, z: lv.side,
          half: Vec3(0.3, 0.2, 0.75) * W, CraftFinish(concrete, gloss: 0.1))
    }
    for (i, s) in stations(every: T, offset: T * 0.5) {
      let smp = path.at(s)
      let lv = rideLevel(smp)
      // Towers: two legs from the river bed to the saddles, cross beams under the deck, midway and at the top.
      let ground = rideGround(s, reach: W * 4.5, drop: W * 1.2)
      let top = smp.p.y + Ht + 0.06 * W
      let leg = CraftFinish(vary(paint, i, hue: 0, sat: 0.04, val: 0.04), gloss: 0.5)
      var legs: [Vec3] = []
      for sg in [Float(-1), 1] {
        let x = smp.p + lv.side * (cx * sg)
        legs.append(x)
        let base = Vec3(x.x, ground, x.z)
        rideBeam(base, Vec3(x.x, smp.p.y - 0.25 * W, x.z), across: lv.side, w: 0.17 * W, h: 0.15 * W, leg)
        rideBeam(Vec3(x.x, smp.p.y - 0.25 * W, x.z), Vec3(x.x, top, x.z), across: lv.side, w: 0.13 * W, h: 0.12 * W, leg)
        box(Vec3(x.x, top + 0.03 * W, x.z), x: lv.fwd, y: Self.worldUp, z: lv.side, half: Vec3(0.09, 0.04, 0.09) * W,
            CraftFinish(dark, gloss: 0.5))
      }
      for (h, t) in [(smp.p.y - 0.24 * W, 0.07 * W), (smp.p.y + Ht * 0.55, 0.06 * W), (top - 0.08 * W, 0.08 * W)] {
        let a = Vec3(legs[0].x, h, legs[0].z), b = Vec3(legs[1].x, h, legs[1].z)
        rideBeam(a, b, across: Self.worldUp, w: t, h: 0.1 * W, leg)
      }
      box(Vec3(smp.p.x, ground + 0.15 * W, smp.p.z), x: lv.fwd, y: Self.worldUp, z: lv.side,
          half: Vec3(0.28, 0.18, 0.8) * W, CraftFinish(concrete, gloss: 0.1))
      // The span to the next tower, or down to the tip while the bridge is still being drawn.
      if s + T <= L {
        cable(from: s, length: T, height: { t in Ht - (Ht - low) * 4 * t * (1 - t) }, hangers: true)
      } else if L - s > W * 0.3 {
        let len = L - s
        cable(from: s, length: len, height: { t in W * 0.02 + (Ht - W * 0.02) * (1 - t) * (1 - t) }, hangers: true)
      }
    }
  }

  // MARK: Truss bridge

  func trussBridge() {
    let W = size
    let L = path.length
    let P = W * 0.8, Ht = W * 0.72, tw = W * 0.5
    let paint = inkIsNeutral ? SIMD3<Float>(0.55, 0.2, 0.13) : ink
    let shade = Self.tone(paint, v: 0.72)
    let place = { (smp: CraftPath.Sample) -> (o: Vec3, side: Vec3, up: Vec3) in
      let f = self.rideFrame(smp, bank: 0)
      return (smp.p, f.side, f.up)
    }
    // Deck slab and the four chords (the top pair only between the first and last top nodes).
    let slab = Self.rideRect(-0.46, 0.46, -0.07, 0)
    rideRun(step: W * 0.35, section: Self.rideHard(slab, W), caps: [slab.map { $0 * W }], place: place) { _, j in
      j / 2 == 2 ? CraftFinish(SIMD3(0.3, 0.3, 0.32), gloss: 0.2) : CraftFinish(SIMD3(0.66, 0.65, 0.62), gloss: 0.15)
    }
    let lastTop = ((L - P * 0.5) / P).rounded(.down) * P + P * 0.5
    for sg in [Float(-1), 1] {
      let bot = Self.rideRect(0.46, 0.54, -0.09, 0.03).map { SIMD2($0.x * sg, $0.y) }
      let topC = Self.rideRect(0.45, 0.55, Ht / W - 0.05, Ht / W + 0.04).map { SIMD2($0.x * sg, $0.y) }
      for (poly, from, to) in [(bot, Float(0), L), (topC, P * 0.5, lastTop)] {
        let ordered = sg > 0 ? poly : poly.reversed()
        rideRun(from: from, to: to, step: W * 0.4, section: Self.rideHard(ordered, W), caps: [poly.map { $0 * W }],
                place: place) { _, j in CraftFinish(j / 2 == 3 ? shade : paint, gloss: 0.45) }
      }
    }
    // Panels: the Warren triangles, top struts with cross bracing, riveted gusset plates at every joint.
    func node(_ s: Float, top: Bool, _ sg: Float) -> (p: Vec3, f: (fwd: Vec3, up: Vec3, side: Vec3)) {
      let smp = path.at(s)
      let f = rideFrame(smp, bank: 0)
      return (smp.p + f.side * (tw * sg) + f.up * (top ? Ht : -0.03 * W), f)
    }
    let member = CraftFinish(paint, gloss: 0.45)
    let rivet = Self.tone(paint, v: 0.55)
    for (i, s) in stations(every: P) {
      let midOK = s + P * 0.5 <= L, endOK = s + P <= L
      for sg in [Float(-1), 1] {
        let b0 = node(s, top: false, sg)
        if midOK {
          let t0 = node(s + P * 0.5, top: true, sg)
          rideBeam(b0.p, t0.p, across: b0.f.side, w: 0.06 * W, h: 0.06 * W, member)
          if endOK { rideBeam(t0.p, node(s + P, top: false, sg).p, across: t0.f.side, w: 0.06 * W, h: 0.06 * W, member) }
          gusset(t0.p, t0.f, sg: sg, W: W, i: i, plate: shade, rivet: rivet)
        }
        gusset(b0.p, b0.f, sg: sg, W: W, i: i, plate: shade, rivet: rivet)
      }
      if midOK {
        let a = node(s + P * 0.5, top: true, -1).p, b = node(s + P * 0.5, top: true, 1).p
        rideBeam(a, b, across: node(s + P * 0.5, top: true, 1).f.fwd, w: 0.05 * W, h: 0.05 * W, member)
        if s + P * 1.5 <= L {
          let c = node(s + P * 1.5, top: true, -1).p, d = node(s + P * 1.5, top: true, 1).p
          mesh.rod(a, d, r0: 0.012 * W, r1: 0.012 * W, sides: 4, caps: false, member)
          mesh.rod(b, c, r0: 0.012 * W, r1: 0.012 * W, sides: 4, caps: false, member)
        }
      }
      // A stone pier every eight panels.
      if i % 8 == 0 {
        let smp = path.at(s)
        let lv = rideLevel(smp)
        let ground = rideGround(s, reach: W * 4.5, drop: W * 1.2)
        let topY = smp.p.y - 0.1 * W
        guard topY - ground > 0.2 * W else { continue }
        let stone = vary(SIMD3(0.64, 0.6, 0.54), i, hue: 0.02, sat: 0.2, val: 0.08)
        box(Vec3(smp.p.x, (topY + ground) * 0.5, smp.p.z), x: lv.fwd, y: Self.worldUp, z: lv.side,
            half: Vec3(0.2 * W, (topY - ground) * 0.5, 0.58 * W), CraftFinish(stone, gloss: 0.1))
        box(Vec3(smp.p.x, topY - 0.03 * W, smp.p.z), x: lv.fwd, y: Self.worldUp, z: lv.side,
            half: Vec3(0.25, 0.04, 0.64) * W, CraftFinish(Self.tone(stone, v: 1.1), gloss: 0.1))
      }
    }
  }

  /// A gusset plate on the outside of a truss joint, with four rivets.
  private func gusset(_ p: Vec3, _ f: (fwd: Vec3, up: Vec3, side: Vec3), sg: Float, W: Float, i: Int,
                      plate: SIMD3<Float>, rivet: SIMD3<Float>) {
    let out = f.side * sg
    box(p + out * (0.05 * W), x: f.fwd, y: f.up, z: f.side, half: Vec3(0.1, 0.075, 0.006) * W, CraftFinish(plate, gloss: 0.4))
    for a in [Float(-1), 1] {
      for b in [Float(-1), 1] {
        mesh.sphere(p + out * (0.058 * W) + f.fwd * (0.065 * W * a) + f.up * (0.045 * W * b), 0.013 * W, rows: 3,
                    sides: 5) { _ in CraftFinish(rivet, gloss: 0.6) }
      }
    }
  }

  // MARK: Rope bridge

  func ropeBridge() {
    let W = size
    let L = path.length
    let P = W * 3.2
    let woodBase = SIMD3<Float>(0.55, 0.42, 0.3)
    let wood = inkIsNeutral ? woodBase : Self.mix(woodBase, ink, 0.6)
    let hemp = inkIsNeutral ? SIMD3<Float>(0.78, 0.66, 0.46) : Self.mix(SIMD3(0.8, 0.68, 0.48), tone(s: 0.5, v: 1.3), 0.3)
    let rope = CraftFinish(hemp, gloss: 0.1)
    // Foot ropes under the plank ends.
    for sg in [Float(-1), 1] {
      offsetTube(from: 0, to: L, step: W * 0.25, sides: 5, offset: { smp in
        let f = self.rideFrame(smp, bank: 0)
        return f.side * (0.4 * W * sg) - f.up * (0.03 * W)
      }, radius: { _ in 0.024 * W }, finish: { _, _ in rope })
    }
    // Weathered planks, a little skewed, the odd one missing; lashed to the foot ropes.
    for (i, s) in stations(every: W * 0.2, offset: W * 0.1) {
      let smp = path.at(s)
      let f = rideFrame(smp, bank: 0)
      if r(i, 1) < 0.06, fmod(s, P) > W * 0.4 { continue }
      let g = growth(s, reach: W * 1.5, floor: 0)
      guard g > 0.05 else { continue }
      let across = simd_normalize(f.side + f.fwd * (rs(i, 2) * 0.08) + f.up * (rs(i, 3) * 0.05))
      let c = smp.p + f.up * (0.0 + (1 - g) * 0.3 * W) + f.side * (rs(i, 4) * 0.03 * W)
      box(c, x: across, y: f.up, z: f.fwd, half: Vec3(0.43 * W * (1 + 0.06 * rs(i, 5)), 0.016 * W, 0.075 * W * (1 + 0.15 * rs(i, 6))),
          CraftFinish(vary(wood, i, hue: 0.012, sat: 0.12, val: 0.22), gloss: 0.1))
      if i % 3 == 0 {
        for sg in [Float(-1), 1] {
          mesh.sphere(smp.p + f.side * (0.4 * W * sg) - f.up * (0.01 * W), 0.032 * W, rows: 3, sides: 5) { _ in rope }
        }
      }
    }
    // Posts at intervals with hand ropes slung between them, V-strings down to the foot ropes, knots at each tie.
    for (i, s) in stations(every: P) {
      let smp = path.at(s)
      let lv = rideLevel(smp)
      for sg in [Float(-1), 1] {
        let base = smp.p + lv.side * (0.5 * W * sg)
        let post = CraftFinish(vary(Self.bark, i * 2 + (sg > 0 ? 1 : 0), hue: 0.02, sat: 0.15, val: 0.15), gloss: 0.1)
        mesh.rod(base - Self.worldUp * (0.45 * W), base + Self.worldUp * (0.95 * W), r0: 0.06 * W, r1: 0.05 * W, sides: 7, post)
        mesh.rod(base + Self.worldUp * (0.8 * W), base + Self.worldUp * (0.88 * W), r0: 0.068 * W, r1: 0.068 * W, sides: 7,
                 rope)
        mesh.rod(base - Self.worldUp * (0.02 * W), base + Self.worldUp * (0.05 * W), r0: 0.066 * W, r1: 0.066 * W,
                 sides: 7, rope)
      }
      let len = min(P, L - s)
      guard len > W * 0.2 else { continue }
      let n = max(4, Int((len / (W * 0.2)).rounded()))
      for sg in [Float(-1), 1] {
        var pts: [Vec3] = []
        for k in 0 ... n {
          let t = Float(k) / Float(n) * len / P
          let q = path.at(s + len * Float(k) / Float(n))
          let ql = rideLevel(q)
          let p = q.p + ql.side * (0.47 * W * sg) + Self.worldUp * ((0.84 - 0.3 * 4 * t * (1 - t)) * W)
          pts.append(p)
          if k > 0, k < n, k % 2 == 0 {
            for dk in [Float(-1), 1] {
              let foot = path.at(s + len * (Float(k) + dk) / Float(n))
              let ff = rideFrame(foot, bank: 0)
              mesh.rod(p, foot.p + ff.side * (0.4 * W * sg) - ff.up * (0.03 * W),
                       r0: 0.009 * W, r1: 0.009 * W, sides: 4, caps: false, rope)
            }
            mesh.sphere(p, 0.026 * W, rows: 3, sides: 5) { _ in rope }
          }
        }
        mesh.tube(pts, radii: [0.026 * W], sides: 6) { _, _ in rope }
      }
    }
  }

  // MARK: Boardwalk

  func boardwalk() {
    let W = size
    let woodBase = SIMD3<Float>(0.62, 0.55, 0.47)
    let wood = inkIsNeutral ? woodBase : Self.mix(woodBase, ink, 0.6)
    let darkWood = Self.tone(wood, s: 0.9, v: 0.62)
    let both = r(0, 95) > 0.35
    let place = { (smp: CraftPath.Sample) -> (o: Vec3, side: Vec3, up: Vec3) in
      let f = self.rideFrame(smp, bank: 0)
      return (smp.p, f.side, f.up)
    }
    // Two stringers under the planks.
    for sg in [Float(-1), 1] {
      let st = Self.rideRect(0.26, 0.34, -0.17, -0.035).map { SIMD2($0.x * sg, $0.y) }
      rideRun(step: W * 0.4, section: Self.rideHard(sg > 0 ? st : st.reversed(), W), caps: [st.map { $0 * W }],
              place: place) { _, _ in CraftFinish(darkWood, gloss: 0.1) }
    }
    // Planks laid across, each its own grain and tone, laid in near the tip.
    for (i, s) in stations(every: W * 0.15, offset: W * 0.075) {
      let smp = path.at(s)
      let f = rideFrame(smp, bank: 0)
      let g = growth(s, reach: W * 1.5, floor: 0)
      guard g > 0.05 else { continue }
      let across = simd_normalize(f.side + f.fwd * (rs(i, 1) * 0.02))
      let c = smp.p - f.up * (0.012 * W) + f.up * ((1 - g) * 0.35 * W) + f.side * (rs(i, 2) * 0.02 * W)
      box(c, x: across, y: f.up, z: f.fwd, half: Vec3(0.48 * W * (1 + 0.03 * rs(i, 3)), 0.022 * W, 0.064 * W),
          CraftFinish(vary(wood, i, hue: 0.01, sat: 0.1, val: 0.16), gloss: 0.12))
    }
    // Round pilings with a bearer across, dark and wet low down; handrail posts above them.
    let P = W * 1.6
    for (i, s) in stations(every: P, offset: P * 0.5) {
      let smp = path.at(s)
      let f = rideFrame(smp, bank: 0)
      let lv = rideLevel(smp)
      let ground = rideGround(s, reach: W * 4.5, drop: W * 0.5)
      let under = smp.p - f.up * (0.17 * W)
      if f.up.y > 0.5, under.y - ground > 0.05 * W {
        for sg in [Float(-1), 1] {
          let x = smp.p + lv.side * (0.42 * W * sg)
          let top = Vec3(x.x, under.y + 0.02 * W, x.z), bottom = Vec3(x.x, ground - 0.1 * W, x.z)
          let mid = (top + bottom) * 0.5
          let key = i * 2 + (sg > 0 ? 1 : 0)
          let pile = vary(darkWood, key, hue: 0.02, sat: 0.15, val: 0.15)
          let wet = Self.mix(Self.tone(pile, v: 0.55), SIMD3(0.2, 0.28, 0.2), 0.4)
          mesh.tube([bottom, mid, top], radii: [0.065 * W, 0.062 * W, 0.06 * W], sides: 8) { k, _ in
            CraftFinish(k == 0 ? wet : (k == 1 ? Self.mix(wet, pile, 0.6) : pile), gloss: k == 0 ? 0.5 : 0.12)
          }
        }
        rideBeam(under - lv.side * (0.48 * W), under + lv.side * (0.48 * W), across: Self.worldUp, w: 0.07 * W, h: 0.07 * W,
                 CraftFinish(darkWood, gloss: 0.1))
      }
      for sg in [Float(-1), 1] where both || sg > 0 {
        let base = smp.p + f.side * (0.45 * W * sg)
        box(base + f.up * (0.25 * W), x: f.fwd, y: f.up, z: f.side, half: Vec3(0.035, 0.27, 0.035) * W,
            CraftFinish(vary(wood, i + 300, hue: 0.015, sat: 0.2, val: 0.12), gloss: 0.12))
        if i % 3 == 1 {
          // A lantern on every third post.
          box(base + f.up * (0.57 * W), x: f.fwd, y: f.up, z: f.side, half: Vec3(0.05, 0.06, 0.05) * W,
              CraftFinish(SIMD3(1, 0.82, 0.5), gloss: 0.4, glow: 0.85))
          box(base + f.up * (0.645 * W), x: f.fwd, y: f.up, z: f.side, half: Vec3(0.065, 0.015, 0.065) * W,
              CraftFinish(SIMD3(0.15, 0.14, 0.13), gloss: 0.4))
        }
      }
    }
    // Handrails: a top rail and a thinner middle rail.
    for sg in [Float(-1), 1] where both || sg > 0 {
      for (y0, y1, w) in [(Float(0.5), Float(0.55), Float(0.035)), (Float(0.27), Float(0.3), Float(0.02))] {
        let rr = Self.rideRect(0.45 - w, 0.45 + w, y0, y1).map { SIMD2($0.x * sg, $0.y) }
        rideRun(step: W * 0.3, section: Self.rideHard(sg > 0 ? rr : rr.reversed(), W), caps: [rr.map { $0 * W }],
                place: place) { i, _ in CraftFinish(self.vary(wood, i + 500, hue: 0.01, sat: 0.1, val: 0.06), gloss: 0.15) }
      }
    }
  }
}
