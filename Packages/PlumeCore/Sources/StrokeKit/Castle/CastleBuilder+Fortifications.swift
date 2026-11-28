// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// Castle pieces: curtain walls (plain, brick, with towers), standing towers, the keep and the gatehouse.

import simd
import PlumeMath

extension CastleBuilder {
  enum Joint { case none, pier, tower }

  /// Wall height and thickness, in modules.
  var wallHeight: Float { 3.2 * u }
  var wallThickness: Float { 0.9 * u }

  /// The stroke as a wall line: straight runs, closed into a ring when it ends near its start.
  func wallLine() -> (points: [Vec3], closed: Bool) {
    guard path.groundLength > 0.5 * u else { return ([], false) }
    var pts = path.straightened(spacing: 0.35 * u, tolerance: 0.45 * u)
    let closed = path.isClosed(minLength: 8 * u, gap: 2 * u) && pts.count >= 4
    if closed { pts[pts.count - 1] = pts[0] }
    return (pts, closed)
  }

  mutating func curtainWall(joints: Joint, bricks: Bool) {
    let (pts, closed) = wallLine()
    guard pts.count >= 2 else { return }
    let H = wallHeight, T = wallThickness
    for i in 0 ..< pts.count - 1 {
      let a = pts[i], b = pts[i + 1]
      let len = simd_length(CastlePath.flat(b - a))
      guard len > 0.05 * u else { continue }
      if bricks {
        brickRun(a, b, height: H, thickness: T)
      } else {
        slab(a, b, halfWidth: T / 2 + 0.15 * u, bottom: -0.3 * u, top: 0.45 * u, plinth)
        slab(a, b, halfWidth: T / 2, bottom: 0.4 * u, top: H - 0.25 * u, main)
        slab(a, b, halfWidth: T / 2 + 0.13 * u, bottom: H - 0.3 * u, top: H, trim, topColor: plinth * 1.15, jitter: 0)
        arrowSlits(a, b, length: len, height: H, thickness: T, index: i)
        wallDressing(a, b, length: len, height: H, thickness: T, index: i)
      }
      // Merlons stand on both edges with a walkway between, like the kitbash walls.
      let e = T / 2 - 0.16 * u
      for off in [-e, e] {
        merlons(a + CastleMesh.up * H, b + CastleMesh.up * H, depth: 0.3 * u, offset: off)
      }
    }
    // Joints: every corner, and the two ends of an open wall.
    let towerRoof: TowerRoof = stable(3, 0) < 0.5 ? .cone : .flat
    for i in pts.indices {
      if closed && i == pts.count - 1 { continue }
      let isEnd = !closed && (i == 0 || i == pts.count - 1)
      let prev = i > 0 ? pts[i - 1] : (closed ? pts[pts.count - 2] : nil)
      let next = i < pts.count - 1 ? pts[i + 1] : (closed ? pts[1] : nil)
      var heading = facing
      if let p = prev, let n = next {
        heading = CastleMesh.horizontal(CastleMesh.horizontal(pts[i] - p) + CastleMesh.horizontal(n - pts[i]))
      } else if let n = next {
        heading = CastleMesh.horizontal(n - pts[i])
      } else if let p = prev {
        heading = CastleMesh.horizontal(pts[i] - p)
      }
      switch joints {
      case .none:
        if isEnd { pier(at: pts[i], heading: heading, width: T * 1.25, height: H + 0.3 * u) }
      case .pier:
        pier(at: pts[i], heading: heading, width: T * 1.6, height: H + 0.8 * u)
      case .tower:
        roundTower(base: pts[i], radius: 1.1 * u, height: H * 1.55, roof: towerRoof, roofColor: strokeRoof,
                   flag: stable(4, i) < 0.5 ? strokeFlag : nil, windows: true,
                   phase: atan2(heading.z, heading.x))
      }
    }
  }

  /// A square pier with a cap and corner merlons.
  mutating func pier(at p: Vec3, heading f: Vec3, width w: Float, height h: Float) {
    let up = CastleMesh.up
    mesh.block(base: p - up * (0.3 * u), forward: f, width: w + 0.2 * u, depth: w + 0.2 * u, height: 0.75 * u, plinth)
    mesh.block(base: p + up * (0.4 * u), forward: f, width: w, depth: w, height: h - 0.7 * u, main)
    mesh.block(base: p + up * (h - 0.35 * u), forward: f, width: w + 0.26 * u, depth: w + 0.26 * u, height: 0.35 * u,
               trim, topColor: plinth * 1.15, jitter: 0)
    let r = CastleMesh.right(of: f)
    let e = (w + 0.26 * u) / 2 - 0.17 * u
    for (sx, sz) in [(-1, -1), (1, -1), (1, 1), (-1, 1)] as [(Float, Float)] {
      mesh.block(base: p + up * h + r * (sx * e) + f * (sz * e), forward: f, width: 0.34 * u, depth: 0.34 * u,
                 height: 0.5 * u, main, topColor: trim * 1.1)
    }
  }

  /// A projecting string course high on the wall, and ashlar stones set slightly proud of both faces in bands
  /// clear of the arrow slits, each its own shade, so a long run does not read as one flat slab.
  mutating func wallDressing(_ a: Vec3, _ b: Vec3, length len: Float, height H: Float, thickness T: Float, index: Int) {
    let up = CastleMesh.up
    let course = H * 0.72
    slab(a, b, halfWidth: T / 2 + 0.07 * u, bottom: course, top: course + 0.13 * u, trim * 1.05, jitter: 0)
    let d = CastleMesh.horizontal(b - a)
    let s = CastleMesh.right(of: d)
    let count = Int(len / u * 1.1)
    for k in 0 ..< count {
      let r = stable(7, index * 512 + k)
      let x = (stable(8, index * 512 + k) * 0.92 + 0.04) * len
      // Two bands: just above the plinth, and between the string course and the parapet.
      let low = r < 0.5
      let y = low ? 0.55 * u + 0.35 * u * stable(9, index * 512 + k) : course + 0.25 * u + max(0, H - course - 0.95 * u) * stable(9, index * 512 + k)
      let w = u * (0.55 + 0.5 * stable(10, index * 512 + k))
      let shade = 0.8 + 0.3 * stable(11, index * 512 + k)
      let side: Float = stable(12, index * 512 + k) < 0.5 ? -1 : 1
      let p = a + (b - a) * (x / len) + up * y + s * (side * T / 2)
      mesh.block(base: p, forward: s * side, width: min(w, x, len - x), depth: 0.14 * u, height: 0.36 * u, main * shade,
                 jitter: 0)
    }
  }

  /// Dark slits on both faces of a run, every few modules (some skipped, seeded per run).
  mutating func arrowSlits(_ a: Vec3, _ b: Vec3, length len: Float, height H: Float, thickness T: Float, index: Int) {
    let d = CastleMesh.horizontal(b - a)
    let s = CastleMesh.right(of: d)
    let n = Int(len / (2.6 * u))
    guard n > 0 else { return }
    for k in 0 ..< n where stable(5, index * 64 + k) < 0.7 {
      let t = (Float(k) + 0.5) / Float(n)
      let p = a + (b - a) * t + CastleMesh.up * (H * 0.45)
      for side: Float in [-1, 1] {
        mesh.block(base: p + s * (side * T / 2), forward: s * side, width: 0.12 * u, depth: 0.06 * u,
                   height: 0.85 * u, Tone.window, jitter: 0)
      }
    }
  }

  /// A run of staggered bricks with a dark mortar core, each brick its own shade.
  mutating func brickRun(_ a: Vec3, _ b: Vec3, height H: Float, thickness T: Float) {
    let len = simd_length(CastlePath.flat(b - a))
    let d = CastleMesh.horizontal(b - a)
    let course = 0.42 * u, brick = 0.95 * u, gap = 0.06 * u
    slab(a, b, halfWidth: T / 2 - 0.06 * u, bottom: -0.2 * u, top: H - 0.05 * u, plinth * 0.75, jitter: 0)
    let rows = max(1, Int((H / course).rounded()))
    for row in 0 ..< rows {
      let shift: Float = row % 2 == 0 ? 0 : brick / 2
      var x: Float = -shift
      var k = 0
      while x < len - 1e-4 {
        let x0 = max(0, x), x1 = min(len, x + brick)
        if x1 - x0 > 0.12 * u {
          let tm = (x0 + x1) / 2 / len
          let base = a + (b - a) * tm + CastleMesh.up * (Float(row) * course)
          let shade = 0.86 + 0.26 * stable(6, row * 4096 + k)
          mesh.block(base: base, forward: d, width: T, depth: x1 - x0 - gap, height: course - gap, main * shade,
                     jitter: 0.03)
        }
        x += brick
        k += 1
      }
    }
  }

  enum Standing { case tower, spire }

  /// A tower drawn upwards: as tall as the stroke rose, standing where it started.
  mutating func standingTower(_ kind: Standing) {
    let rise = path.maxY - path.minY
    guard rise > 0.8 * u || path.groundLength > 0.8 * u else { return }
    let base = Vec3(path.first.x, path.minY, path.first.z)
    let phase = atan2(facing.z, facing.x)
    switch kind {
    case .tower:
      let R = 1.35 * u
      roundTower(base: base, radius: R, height: max(rise, 3.2 * u), roof: stable(7, 0) < 0.75 ? .cone : .flat,
                 roofColor: strokeRoof, flag: strokeFlag, phase: phase)
    case .spire:
      let R = 0.85 * u
      roundTower(base: base, radius: R, height: max(rise, 4 * u), sides: 8, roof: .needle, roofColor: strokeRoof,
                 flag: nil, phase: phase)
    }
  }

  /// A square keep with corner turrets, a door and rows of windows. Drawn upwards.
  mutating func keep() {
    let rise = path.maxY - path.minY
    guard rise > 0.8 * u || path.groundLength > 0.8 * u else { return }
    let up = CastleMesh.up
    let f = facing, r = CastleMesh.right(of: f)
    let W = 3.6 * u
    let H = max(rise, 4.5 * u)
    let p = Vec3(path.first.x, path.minY, path.first.z)
    mesh.block(base: p - up * (0.3 * u), forward: f, width: W + 0.5 * u, depth: W + 0.5 * u, height: 0.9 * u, plinth)
    mesh.block(base: p + up * (0.55 * u), forward: f, width: W, depth: W, height: H - 0.9 * u, main)
    if H > 6 * u {
      mesh.block(base: p + up * (H * 0.5), forward: f, width: W + 0.18 * u, depth: W + 0.18 * u, height: 0.2 * u,
                 trim, jitter: 0)
    }
    mesh.block(base: p + up * (H - 0.4 * u), forward: f, width: W + 0.45 * u, depth: W + 0.45 * u, height: 0.4 * u,
               trim, topColor: plinth * 1.15, jitter: 0)
    // Battlements along the four edges.
    let e = (W + 0.45 * u) / 2 - 0.16 * u
    let top = p + up * H
    let corners = [top - r * e - f * e, top + r * e - f * e, top + r * e + f * e, top - r * e + f * e]
    for i in 0 ..< 4 {
      merlons(corners[i], corners[(i + 1) % 4], depth: 0.3 * u, pitch: 0.95)
    }
    // Door and windows on each face.
    for (k, out) in [f, r, -f, -r].enumerated() {
      let side = CastleMesh.right(of: out)
      let face = p + out * (W / 2)
      if k == 0 {
        let door = CastleMesh.archOutline(center: face + out * (0.04 * u) + up * (0.5 * u), right: side,
                                          width: 1.0 * u, spring: 0.9 * u)
        mesh.face(door, Tone.darkWood, outward: out, jitter: 0)
        mesh.block(base: face + up * (0.3 * u) + out * (0.4 * u), forward: out, width: 1.5 * u, depth: 0.8 * u,
                   height: 0.22 * u, plinth)
      }
      var y = 2.4 * u
      while y < H - 1.3 * u {
        for x: Float in [-0.9, 0.9] {
          window(at: face + side * (x * u) + up * y, facing: out, width: 0.42 * u, height: 0.75 * u)
        }
        y += 2.2 * u
      }
    }
    // Corner turrets, corbelled out from the upper walls.
    let roof: TowerRoof = stable(8, 0) < 0.6 ? .cone : .flat
    let turretBase = max(H * 0.55, H - 3.5 * u)
    for (sx, sz) in [(-1, -1), (1, -1), (1, 1), (-1, 1)] as [(Float, Float)] {
      let c = p + r * (sx * W / 2) + f * (sz * W / 2) + up * turretBase
      mesh.prism(base: c - up * (0.9 * u), r0: 0.08 * u, r1: 0.62 * u, height: 0.9 * u, sides: 8, trim, topCap: false)
      roundTower(base: c, radius: 0.62 * u, height: H - turretBase + 1.3 * u, sides: 8, roof: roof,
                 roofColor: strokeRoof, flag: sx > 0 && sz > 0 ? strokeFlag : nil, windows: false)
    }
  }

  /// An arched gate across the stroke between two towers, with a portcullis.
  mutating func gatehouse() {
    let a0 = path.first, b0 = path.last
    var span = simd_length(CastlePath.flat(b0 - a0))
    guard span > 1.2 * u else { return }
    let d = CastleMesh.horizontal(b0 - a0)
    let s = CastleMesh.right(of: d)
    let R = 1.15 * u
    span = max(span, 2 * R + 2.2 * u)
    let mid = (a0 + b0) / 2
    let y = min(a0.y, b0.y)
    let a = Vec3(mid.x, y, mid.z) - d * (span / 2)
    let up = CastleMesh.up
    let H = 4.4 * u, T = 2.3 * u
    let L = span
    let open = min(2.4 * u, L - 2 * R - 0.8 * u)
    let spring = 1.7 * u
    mesh.archedWall(from: a, dir: d, length: L, thickness: T, topA: H - 0.3 * u, topB: H - 0.3 * u,
                    openWidth: open, spring: spring, main)
    let a1 = a + d * L
    slab(a, a1, halfWidth: T / 2 + 0.15 * u, bottom: H - 0.35 * u, top: H, trim, topColor: plinth * 1.15, jitter: 0)
    for off in [-(T / 2 - 0.02 * u), T / 2 - 0.02 * u] {
      merlons(a + up * H, a1 + up * H, depth: 0.3 * u, offset: off)
    }
    // Portcullis in the middle of the passage: an iron grid in the arch, and a voussoir ring on both faces.
    let c = a + d * (L / 2)
    for side: Float in [-1, 1] {
      let ring = CastleMesh.archOutline(center: c + s * (side * (T / 2 + 0.05 * u)), right: d, width: open + 0.5 * u,
                                        spring: spring)
      let inner = CastleMesh.archOutline(center: c + s * (side * (T / 2 + 0.05 * u)), right: d, width: open,
                                         spring: spring)
      for i in 1 ..< ring.count - 2 {
        mesh.face([inner[i], inner[i + 1], ring[i + 1], ring[i]], trim * 1.12, outward: s * side, jitter: 0)
      }
    }
    let bars = max(3, Int(open / (0.35 * u)))
    for k in 0 ... bars {
      let x = -open / 2 + open * Float(k) / Float(bars)
      let h = spring + sqrt(max(0, (open / 2) * (open / 2) - x * x)) - 0.05 * u
      beam(c + d * x, c + d * x + up * h, width: 0.09 * u, depth: 0.09 * u, side: d, Tone.darkSteel)
    }
    var hy: Float = 0.5 * u
    while hy < spring + open / 2 - 0.2 * u {
      let half = hy < spring ? open / 2 : sqrt(max(0, (open / 2) * (open / 2) - (hy - spring) * (hy - spring)))
      if half > 0.1 * u { beam(c - d * half + up * hy, c + d * half + up * hy, width: 0.08 * u, depth: 0.08 * u, side: up, Tone.darkSteel) }
      hy += 0.5 * u
    }
    window(at: c + s * (T / 2) + up * (H - 1.1 * u), facing: s, width: 0.4 * u, height: 0.55 * u)
    window(at: c - s * (T / 2) + up * (H - 1.1 * u), facing: -s, width: 0.4 * u, height: 0.55 * u)
    // Flanking towers.
    let roof: TowerRoof = stable(9, 0) < 0.55 ? .cone : .flat
    for (k, p) in [a, a1].enumerated() {
      roundTower(base: p, radius: R, height: H + 2.2 * u, roof: roof, roofColor: strokeRoof,
                 flag: k == 1 ? strokeFlag : nil, phase: atan2(d.z, d.x))
    }
  }
}
