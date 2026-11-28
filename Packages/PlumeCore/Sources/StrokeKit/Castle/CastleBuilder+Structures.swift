// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// Castle pieces: bridge, stairs, ladder, tiled roof and the village street.

import simd
import PlumeMath

extension CastleBuilder {
  /// A stone bridge whose deck follows the stroke, carried on arches down to the ground 3 modules below.
  mutating func bridge() {
    guard path.groundLength > 1.5 * u else { return }
    let pts = path.straightened(spacing: 0.4 * u, tolerance: 0.6 * u)
    let up = CastleMesh.up
    let D: Float = 3.4 * u, deck: Float = 0.5 * u, hw: Float = 1.3 * u
    for i in 0 ..< pts.count - 1 {
      let a = pts[i], b = pts[i + 1]
      let len = simd_length(CastlePath.flat(b - a))
      guard len > 0.05 * u else { continue }
      let d = CastleMesh.horizontal(b - a)
      slab(a, b, halfWidth: hw, bottom: -deck, top: 0, trim, topColor: Tone.stone * 0.82)
      for off in [-(hw - 0.14 * u), hw - 0.14 * u] {
        slab(a, b, halfWidth: 0.14 * u, bottom: 0, top: 0.6 * u, offset: off, main, topColor: trim * 1.1)
      }
      let n = max(1, Int((len / (4 * u)).rounded()))
      for k in 0 ..< n {
        let sa = a + (b - a) * (Float(k) / Float(n)), sb = a + (b - a) * (Float(k + 1) / Float(n))
        let base = min(sa.y, sb.y) - deck - D
        let topA = sa.y - deck - base, topB = sb.y - deck - base
        let sp = len / Float(n)
        let low = min(topA, topB)
        var open = sp - 1.0 * u
        var spring = min(D * 0.4, low - 0.45 * u - open / 2)
        if spring < 0.3 * u {
          spring = 0.3 * u
          open = max(0, 2 * (low - 0.45 * u - spring))
        }
        mesh.archedWall(from: Vec3(sa.x, base, sa.z), dir: d, length: sp, thickness: 2.2 * u, topA: topA, topB: topB,
                        openWidth: open, spring: spring, main)
        // Cutwater at the foot of each pier.
        mesh.block(base: Vec3(sa.x, base - 0.2 * u, sa.z), forward: d, width: 2.7 * u, depth: 1.1 * u, height: 1.2 * u,
                   plinth)
        if k == n - 1 {
          mesh.block(base: Vec3(sb.x, base - 0.2 * u, sb.z), forward: d, width: 2.7 * u, depth: 1.1 * u,
                     height: 1.2 * u, plinth)
        }
      }
    }
    // Piers with lamps at the bends and the ends hide the joints between runs.
    for (i, p) in pts.enumerated() {
      let heading = CastleMesh.horizontal(pts[min(i + 1, pts.count - 1)] - pts[max(i - 1, 0)])
      mesh.block(base: p - up * (deck + D), forward: heading, width: 2.9 * u, depth: 1.3 * u, height: D + deck + 0.8 * u,
                 main, topColor: trim * 1.1)
      let s = CastleMesh.right(of: heading)
      for side: Float in [-1, 1] where i == 0 || i == pts.count - 1 {
        let foot = p + s * (side * 1.15 * u) + up * (0.8 * u)
        beam(foot, foot + up * (1.1 * u), width: 0.1 * u, depth: 0.1 * u, side: s, Tone.darkSteel)
        mesh.block(base: foot + up * (1.1 * u), forward: heading, width: 0.32 * u, depth: 0.32 * u, height: 0.32 * u,
                   Tone.gold, jitter: 0)
      }
    }
  }

  /// The stroke's two ends, lowest first, and a horizontal heading from one to the other (the facing when the
  /// stroke went straight up).
  func climb() -> (foot: Vec3, top: Vec3, dir: Vec3) {
    var a = path.first, b = path.last
    if b.y < a.y { swap(&a, &b) }
    let run = CastlePath.flat(b - a)
    let dir = simd_length(run) > 1e-4 ? simd_normalize(run) : facing
    return (a, b, dir)
  }

  /// Stairs on a solid stone flight from the lower end of the stroke to the upper, with side walls.
  mutating func stairs() {
    var (a, b, dir) = climb()
    let rise = b.y - a.y
    var run = simd_length(CastlePath.flat(b - a))
    guard rise > 0.4 * u || run > 1 * u else { return }
    if run < rise * 0.6 {
      run = rise * 0.9
      b = Vec3(a.x, b.y, a.z) + dir * run
    }
    let up = CastleMesh.up
    let n = max(2, min(80, Int((max(rise, 0.4 * u) / (0.42 * u)).rounded())))
    let h = rise / Float(n), t = run / Float(n)
    let w = 2.2 * u
    for i in 0 ..< n {
      let shade = 0.94 + 0.12 * stable(20, i)
      mesh.block(base: a + dir * ((Float(i) + 0.5) * t) - up * (0.2 * u), forward: dir, width: w, depth: t,
                 height: Float(i + 1) * h + 0.2 * u, main * shade, topColor: trim * 1.12 * shade, jitter: 0)
    }
    let s = CastleMesh.right(of: dir)
    let end = a + dir * run
    for side: Float in [-1, 1] {
      let o = s * (side * (w / 2 + 0.2 * u))
      let hw = s * (0.2 * u)
      let b0 = a + o - up * (0.2 * u), b1 = end + o - up * (0.2 * u)
      let t0 = a + o + up * (h + 0.55 * u), t1 = end + o + up * (rise + 0.55 * u)
      mesh.hexahedron(bottom: [b0 - hw, b1 - hw, b1 + hw, b0 + hw], top: [t0 - hw, t1 - hw, t1 + hw, t0 + hw], trim,
                      topColor: plinth * 1.15)
    }
    // A landing at the top.
    mesh.block(base: end + dir * (0.7 * u) - up * (0.2 * u), forward: dir, width: w + 0.8 * u, depth: 1.4 * u,
               height: rise + 0.2 * u, main, topColor: trim * 1.12)
  }

  /// A ladder from the lower end of the stroke to the upper end, rungs every half module.
  mutating func ladder() {
    let (a, b, dir) = climb()
    let len = simd_distance(a, b)
    guard len > 1 * u else { return }
    let axis = (b - a) / len
    var side = CastleMesh.right(of: dir)
    side = simd_normalize(side - axis * simd_dot(side, axis))
    let o = side * (0.45 * u)
    let top = b + axis * (0.35 * u)
    beam(a + o, top + o, width: 0.15 * u, depth: 0.13 * u, side: side, main)
    beam(a - o, top - o, width: 0.15 * u, depth: 0.13 * u, side: side, main)
    var k = 0
    var x: Float = 0.4 * u
    while x < len {
      let p = a + axis * x
      let shade = 0.82 + 0.1 * stable(21, k)
      beam(p - o * 1.12, p + o * 1.12, width: 0.11 * u, depth: 0.09 * u, side: axis, main * shade)
      x += 0.5 * u
      k += 1
    }
  }

  /// A gabled roof along the stroke (the ridge), covered in staggered tiles in the brush colour.
  mutating func tiledRoof() {
    guard path.groundLength > 0.8 * u else { return }
    let pts = path.straightened(spacing: 0.35 * u, tolerance: 0.4 * u)
    let up = CastleMesh.up
    let half: Float = 1.9 * u, drop: Float = 1.5 * u
    let rows = 5
    let tileLen = 0.62 * u
    let tilt: Float = 0.12
    for i in 0 ..< pts.count - 1 {
      let a = pts[i], b = pts[i + 1]
      let len = simd_length(CastlePath.flat(b - a))
      guard len > 0.05 * u else { continue }
      let d = CastleMesh.horizontal(b - a)
      let s = CastleMesh.right(of: d)
      for side: Float in [-1, 1] {
        let v = s * (side * half) - up * drop
        let rv = simd_normalize(v)
        var n = simd_normalize(simd_cross(d, rv))
        if n.y < 0 { n = -n }
        // The deck under the tiles, dark so the gaps read.
        let deckOff = -n * (0.1 * u)
        mesh.hexahedron(bottom: [a + deckOff - n * (0.12 * u), b + deckOff - n * (0.12 * u),
                                 b + v * 1.04 + deckOff - n * (0.12 * u), a + v * 1.04 + deckOff - n * (0.12 * u)],
                        top: [a + deckOff, b + deckOff, b + v * 1.04 + deckOff, a + v * 1.04 + deckOff],
                        main * 0.45, jitter: 0)
        // Tiles: each lifted at its lower edge, so rows overlap like shingles instead of sharing a plane.
        let rv2 = rv * cos(tilt) + n * sin(tilt)
        let up2 = n * cos(tilt) - rv * sin(tilt)
        let rowW = simd_length(v) * 1.04 / Float(rows)
        for r in 0 ..< rows {
          let shift: Float = r % 2 == 0 ? 0 : tileLen / 2
          var x: Float = -shift
          var k = 0
          while x < len - 1e-4 {
            let x0 = max(0, x), x1 = min(len, x + tileLen)
            if x1 - x0 > 0.15 * u {
              let q = a + (b - a) * (((x0 + x1) / 2) / len) + rv * (rowW * Float(r))
              let shade = 0.84 + 0.3 * stable(22, (i * 8 + r) * 1024 + k + (side > 0 ? 512 : 0))
              mesh.box(center: q + rv2 * (rowW * 0.58) + up2 * (0.05 * u), right: rv2, up: up2, forward: d,
                       half: Vec3(rowW * 0.6, 0.06 * u, (x1 - x0) / 2 - 0.03 * u), main * shade, jitter: 0)
            }
            x += tileLen
            k += 1
          }
        }
      }
      beam(a + up * (0.08 * u), b + up * (0.08 * u), width: 0.34 * u, depth: 0.3 * u, side: s, main * 0.7)
    }
    // Gable ends.
    if pts.count >= 2 {
      for (p, q) in [(pts[0], pts[1]), (pts[pts.count - 1], pts[pts.count - 2])] {
        let d = CastleMesh.horizontal(p - q)
        let s = CastleMesh.right(of: d)
        let l = p + s * half - up * drop, r = p - s * half - up * drop
        mesh.face([p - up * (0.1 * u), l, r], Tone.plaster * 0.9, outward: d, jitter: 0)
        mesh.face([p - up * (0.1 * u), l, r], Tone.plaster * 0.7, outward: -d, jitter: 0)
      }
    }
  }

  /// A point `distance` along a polyline (clamped to its ends).
  static func point(along pts: [Vec3], at distance: Float) -> Vec3 {
    guard var prev = pts.first else { return .zero }
    var acc: Float = 0
    for p in pts.dropFirst() {
      let seg = simd_length(CastlePath.flat(p - prev))
      if acc + seg >= distance, seg > 1e-6 { return prev + (p - prev) * ((distance - acc) / seg) }
      acc += seg
      prev = p
    }
    return prev
  }

  /// A row of gabled houses down the stroke, each its own width, height and roof.
  mutating func village() {
    let total = path.groundLength
    guard total > 1.5 * u else { return }
    let pts = path.resampled(spacing: 0.5 * u)
    let up = CastleMesh.up
    var s0: Float = 0
    var i = 0
    while s0 < total - 1.2 * u {
      var w = 2.6 * u + 1.4 * u * stable(10, i)
      if s0 + w > total { if i == 0 { w = total } else { break } }
      let pa = Self.point(along: pts, at: s0), pb = Self.point(along: pts, at: s0 + w)
      let d = CastleMesh.horizontal(pb - pa)
      let side = CastleMesh.right(of: d)
      let c = (pa + pb) / 2
      house(at: c, along: d, side: side, width: w, index: i)
      s0 += w + 0.35 * u
      i += 1
      if mesh.isFull { break }
    }
    _ = up
  }

  /// One cottage centred on `c`, its ridge along `d`, front door facing `side`.
  mutating func house(at c: Vec3, along d: Vec3, side sv: Vec3, width w: Float, index i: Int) {
    let up = CastleMesh.up
    let dp = 2.6 * u + 0.8 * u * stable(11, i)
    let hw = 2.2 * u + 1.4 * u * stable(12, i)
    let rh = dp * (0.5 + 0.2 * stable(16, i))
    let wall = main * (0.92 + 0.14 * stable(17, i))
    let roof = pick(Tone.roofs, stable(14, i))
    let timber = stable(13, i) < 0.4
    mesh.block(base: c - up * (0.3 * u), forward: sv, width: w + 0.2 * u, depth: dp + 0.2 * u, height: 0.65 * u,
               plinth)
    mesh.block(base: c + up * (0.3 * u), forward: sv, width: w, depth: dp, height: hw - 0.3 * u, wall)
    // Roof slopes with eaves and overhanging verges.
    let ext = d * (w / 2 + 0.3 * u)
    let ridge = c + up * (hw + rh)
    for side: Float in [-1, 1] {
      let eave = c + sv * (side * (dp / 2 + 0.4 * u)) + up * (hw - 0.25 * u)
      let top = [ridge - ext, ridge + ext, eave + ext, eave - ext]
      var n = simd_cross(ext, eave - ridge)
      n = simd_normalize(n.y < 0 ? -n : n)
      mesh.hexahedron(bottom: top.map { $0 - n * (0.16 * u) }, top: top, roof * 0.8, topColor: roof, jitter: 0.06)
    }
    beam(ridge - ext + up * (0.05 * u), ridge + ext + up * (0.05 * u), width: 0.24 * u, depth: 0.24 * u, side: sv,
         roof * 0.7)
    for end: Float in [-1, 1] {
      let e = c + d * (end * w / 2)
      mesh.face([e + sv * (dp / 2) + up * hw, e - sv * (dp / 2) + up * hw, e + up * (hw + rh)], wall,
                outward: d * end, jitter: 0)
    }
    // Door, windows, timbers, chimney.
    let front = c + sv * (dp / 2)
    let doorX = (stable(18, i) - 0.5) * (w - 1.4 * u)
    let door = CastleMesh.archOutline(center: front + sv * (0.03 * u) + d * doorX + up * (0.3 * u), right: CastleMesh.right(of: sv),
                                      width: 0.7 * u, spring: 0.75 * u)
    mesh.face(door, Tone.darkWood, outward: sv, jitter: 0)
    mesh.block(base: front + d * doorX + sv * (0.3 * u), forward: sv, width: 1.0 * u, depth: 0.6 * u, height: 0.32 * u,
               plinth * 1.1)
    for (face, out) in [(front, sv), (c - sv * (dp / 2), -sv)] {
      var y = 1.55 * u
      while y < hw - 0.5 * u {
        var x = -w / 2 + 0.75 * u
        while x < w / 2 - 0.6 * u {
          if out != sv || abs(x - doorX) > 0.8 * u || y > 2.0 * u {
            window(at: face + d * x + up * y, facing: out, width: 0.46 * u, height: 0.5 * u, arched: false)
          }
          x += 1.15 * u
        }
        y += 1.3 * u
      }
      if timber {
        for x in [-w / 2, w / 2] {
          beam(face + d * x + up * (0.3 * u), face + d * x + up * hw, width: 0.16 * u, depth: 0.12 * u, side: d, Tone.darkWood)
        }
        beam(face - d * (w / 2) + up * (hw * 0.55), face + d * (w / 2) + up * (hw * 0.55), width: 0.12 * u,
             depth: 0.12 * u, side: up, Tone.darkWood)
        beam(face - d * (w / 2) + up * (hw - 0.05 * u), face + d * (w / 2) + up * (hw - 0.05 * u), width: 0.14 * u,
             depth: 0.12 * u, side: up, Tone.darkWood)
      }
    }
    if stable(15, i) < 0.55 {
      let p = c + d * (w * 0.28) - sv * (dp * 0.18) + up * (hw + rh * 0.35)
      mesh.block(base: p, forward: sv, width: 0.45 * u, depth: 0.45 * u, height: rh * 0.95, plinth)
      mesh.block(base: p + up * (rh * 0.95), forward: sv, width: 0.58 * u, depth: 0.58 * u, height: 0.14 * u, trim, jitter: 0)
    }
  }
}
