// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// The Structures page, walls: brick wall, dry stone wall, battlements, the Great Wall, sandcastle, hedge maze, brick
// tunnel, Roman aqueduct, stone arch bridge and basalt columns. The stroke traces the base line (the deck for the
// bridge, the floor for the tunnel); everything stands upright in world up, forward along the stroke flattened. A small
// wall kit is shared: a profile swept along the stroke (chunk-safe, ring for ring), blocks whose corners follow the
// curve, pillowed tiles (ashlar, cobbles, flags) and coursed layouts keyed by block and course. The ink is the main
// material (bricks, hedge, a tint of stone and sand); mortar, stone, water and lamplight keep their own colours. Walls
// rise course by course behind the moving tip.

import simd
import PlumeMath

private typealias WP = SIMD2<Float>

/// A ground frame on the stroke: its point, forward (the stroke flattened) and sideways, upright in world up.
private struct WallFrame {
  var p: Vec3
  var fwd: Vec3
  var side: Vec3
  /// `x` sideways and `y` up from the base line.
  func at(_ x: Float, _ y: Float) -> Vec3 { p + side * x + Vec3(0, y, 0) }
  /// `a` forward, `x` sideways and `y` up (straight, not following the curve).
  func at(_ a: Float, _ x: Float, _ y: Float) -> Vec3 { p + fwd * a + side * x + Vec3(0, y, 0) }
}

extension CraftBuilder {
  // MARK: Wall kit

  private func wallFrame(_ s: Float) -> WallFrame {
    let smp = path.at(s)
    let fwd = CraftMesh.horizontal(smp.t, fallback: smp.b)
    return WallFrame(p: smp.p, fwd: fwd, side: simd_normalize(simd_cross(Self.worldUp, fwd)))
  }

  /// How far a wall has risen at `s`: nearly nothing at the moving tip, whole `reach` behind it.
  private func wallRise(_ s: Float, _ reach: Float) -> Float {
    0.04 + 0.96 * Self.smooth(0, 1, (path.length - s) / reach)
  }

  /// A soft weathering pattern (about 0.9...1.1) for a sweep's faces.
  private func wallMottle(_ s: Float, _ y: Float) -> Float {
    let a = s / size, b = y / size
    return 1 + 0.06 * sin(a * 5.3 + b * 2.1) + 0.04 * sin(a * 13.7 - b * 7.9 + 1.3) + 0.02 * sin(b * 23 + a * 3)
  }

  /// The arc lengths a sweep is sampled at: a grid every `step` from `a` (fixed as the stroke grows), the `extra`
  /// feature points (arch curves, column edges) in place of grid points too close to them, and `b`.
  private func wallArcs(_ a: Float, _ b: Float, step: Float, extra: [Float] = []) -> [Float] {
    guard b > a else { return [] }
    let eps = step * 0.15
    let ex = extra.filter { $0 > a + eps && $0 < b - eps }.sorted()
    var all = ex
    var k = 0
    for g in stride(from: a + step, to: b - eps, by: step) {
      while k < ex.count, ex[k] < g - eps { k += 1 }
      if k < ex.count, abs(ex[k] - g) <= eps { continue }
      all.append(g)
    }
    all.sort()
    var out: [Float] = [a]
    for x in all where x - out[out.count - 1] > size * 1e-4 { out.append(x) }
    out.append(b)
    return out
  }

  /// A wall section swept along the stroke through `arcs` (global and ascending, so chunks meet ring for ring):
  /// `profile(s)` is a closed polygon, counter-clockwise in (sideways, up), with the same count at every arc. Faces
  /// are smooth along the stroke and across gentle profile corners (cos of the angle above `smooth`), creased at sharp
  /// ones; the ends are capped where the sweep starts and stops. `finish(s, edge, point)`; edge -1 is a cap.
  private func wallSweep(_ arcs: [Float], caps: Bool = true, smooth: Float = 0.8, profile: (Float) -> [WP],
                         finish: (Float, Int, WP) -> CraftFinish) {
    guard arcs.count >= 2, !mesh.isFull, let range = windowIndices(arcs) else { return }
    let n = arcs.count - 1
    let lo = max(range.lowerBound - 1, 0), hi = min(range.upperBound + 1, n)
    var frames: [WallFrame] = [], profs: [[WP]] = [], pts: [[Vec3]] = []
    for i in lo ... hi {
      let f = wallFrame(arcs[i]), pr = profile(arcs[i])
      frames.append(f)
      profs.append(pr)
      pts.append(pr.map { f.at($0.x, $0.y) })
    }
    let m = profs[0].count
    guard m >= 3, profs.allSatisfy({ $0.count == m }) else { return }
    var rows: [[Int32]] = []
    for i in range {
      let k = i - lo
      let P = pts[k], pr = profs[k], f = frames[k]
      let Pp = pts[max(k - 1, 0)], Pn = pts[min(k + 1, pts.count - 1)]
      let o: [WP] = (0 ..< m).map { e in
        let d = pr[(e + 1) % m] - pr[e]
        let l = simd_length(d)
        return l > 1e-9 ? WP(d.y, -d.x) / l : WP(0, 0)
      }
      var row: [Int32] = []
      row.reserveCapacity(2 * m)
      for e in 0 ..< m {
        for (j, nb) in [(e, (e + m - 1) % m), ((e + 1) % m, (e + 1) % m)] {
          let soft = simd_dot(o[e], o[nb]) > smooth
          let across = soft ? P[(j + 1) % m] - P[(j + m - 1) % m] : P[(e + 1) % m] - P[e]
          let oo = soft ? o[e] + o[nb] : o[e]
          let ref = f.side * oo.x + Vec3(0, oo.y, 0)
          var nrm = simd_cross(Pn[j] - Pp[j], across)
          if simd_dot(nrm, ref) < 0 { nrm = -nrm }
          if simd_length_squared(nrm) < 1e-20 { nrm = ref }
          row.append(mesh.vert(P[j], nrm, finish(arcs[i], e, pr[j])))
        }
      }
      rows.append(row)
    }
    for r in 0 ..< rows.count - 1 {
      for e in 0 ..< m {
        mesh.quad(rows[r][2 * e], rows[r][2 * e + 1], rows[r + 1][2 * e + 1], rows[r + 1][2 * e])
      }
    }
    guard caps else { return }
    func cap(_ i: Int, _ sign: Float) {
      let k = i - lo
      let nrm = frames[k].fwd * sign
      let ids = (0 ..< m).map { mesh.vert(pts[k][$0], nrm, finish(arcs[i], -1, profs[k][$0])) }
      for t in Self.wallTriangulate(profs[k]) { mesh.tri(ids[t.0], ids[t.1], ids[t.2]) }
    }
    if range.lowerBound == 0 { cap(0, -1) }
    if range.upperBound == n { cap(n, 1) }
  }

  /// Ear-clipping triangulation of a simple counter-clockwise polygon (a sweep's end cap).
  private static func wallTriangulate(_ poly: [WP]) -> [(Int, Int, Int)] {
    func cross(_ o: WP, _ a: WP, _ b: WP) -> Float { (a.x - o.x) * (b.y - o.y) - (a.y - o.y) * (b.x - o.x) }
    var idx = Array(poly.indices)
    var out: [(Int, Int, Int)] = []
    var guardCount = 0
    while idx.count > 3, guardCount < 400 {
      guardCount += 1
      var cut = false
      for k in 0 ..< idx.count {
        let ia = idx[(k + idx.count - 1) % idx.count], ib = idx[k], ic = idx[(k + 1) % idx.count]
        let a = poly[ia], b = poly[ib], c = poly[ic]
        guard cross(a, b, c) > 1e-12 else { continue }
        let blocked = idx.contains { j in
          guard j != ia, j != ib, j != ic else { return false }
          let p = poly[j]
          return cross(a, b, p) >= 0 && cross(b, c, p) >= 0 && cross(c, a, p) >= 0
        }
        if blocked { continue }
        out.append((ia, ib, ic))
        idx.remove(at: k)
        cut = true
        break
      }
      if !cut {
        out.append((idx[0], idx[1], idx[2]))
        idx.remove(at: 1)
      }
    }
    if idx.count == 3 { out.append((idx[0], idx[1], idx[2])) }
    return out
  }

  /// A six-sided block from its eight corners (index = along + 2 up + 4 sideways), each face flat with its corner
  /// normals tilted out by `pillow` (worn, soft edges). `skip` leaves faces out (bits: -along, +along, -up, +up,
  /// -side, +side).
  private func wallHex(_ c: [Vec3], pillow: Float, skip: Int = 0, _ f: CraftFinish) {
    guard !mesh.isFull else { return }
    let mid = c.reduce(Vec3.zero, +) / 8
    let faces = [[0, 2, 6, 4], [1, 3, 7, 5], [0, 1, 5, 4], [2, 3, 7, 6], [0, 1, 3, 2], [4, 5, 7, 6]]
    for (fi, q) in faces.enumerated() where skip & (1 << fi) == 0 {
      let p = q.map { c[$0] }
      let fc = (p[0] + p[1] + p[2] + p[3]) / 4
      var n = simd_cross(p[2] - p[0], p[3] - p[1])
      guard simd_length_squared(n) > 1e-20 else { continue }
      if simd_dot(n, fc - mid) < 0 { n = -n }
      n = simd_normalize(n)
      let ids = p.map { v -> Int32 in
        let d = v - fc, l = simd_length(d)
        return mesh.vert(v, l > 1e-9 ? n + d / l * pillow : n, f)
      }
      mesh.quad(ids[0], ids[1], ids[2], ids[3])
    }
  }

  /// A block between arc lengths `s0...s1`, sideways `x` and up `y`, its corners on the curve. `lean` shifts the top
  /// sideways (a battered face), `tilt` shifts it along the stroke, `jitter` moves each corner (rough stone).
  private func wallBlock(_ s0: Float, _ s1: Float, x: (Float, Float), y: (Float, Float), lean: Float = 0,
                         tilt: Float = 0, jitter: Float = 0, key: Int = 0, pillow: Float, skip: Int = 0,
                         _ f: CraftFinish) {
    guard s1 > s0 else { return }
    let f0 = wallFrame(s0), f1 = wallFrame(s1)
    let t0 = tilt == 0 ? f0 : wallFrame(s0 + tilt), t1 = tilt == 0 ? f1 : wallFrame(s1 + tilt)
    var c: [Vec3] = []
    c.reserveCapacity(8)
    for k in 0 ..< 8 {
      let ix = k & 1, iy = (k >> 1) & 1, iz = (k >> 2) & 1
      let fr = iy == 0 ? (ix == 0 ? f0 : f1) : (ix == 0 ? t0 : t1)
      var p = fr.at((iz == 0 ? x.0 : x.1) + (iy == 1 ? lean : 0), iy == 0 ? y.0 : y.1)
      if jitter > 0 { p += Vec3(rs(key, 200 + 3 * k), rs(key, 201 + 3 * k), rs(key, 202 + 3 * k)) * jitter }
      c.append(p)
    }
    wallHex(c, pillow: pillow, skip: skip, f)
  }

  /// A straight block in frame `fr`: `a` along its forward, `x` sideways, `y` up.
  private func wallCube(_ fr: WallFrame, a: (Float, Float), x: (Float, Float), y: (Float, Float), pillow: Float,
                        skip: Int = 0, _ f: CraftFinish) {
    var c: [Vec3] = []
    for k in 0 ..< 8 {
      c.append(fr.at(k & 1 == 0 ? a.0 : a.1, (k >> 2) & 1 == 0 ? x.0 : x.1, (k >> 1) & 1 == 0 ? y.0 : y.1))
    }
    wallHex(c, pillow: pillow, skip: skip, f)
  }

  /// A four-cornered tile (an ashlar face, a cobble, a flag) facing `outward`, its corner normals tilted out by
  /// `pillow` so it shades like a rounded stone.
  private func wallTile(_ q: [Vec3], outward: Vec3, pillow: Float, _ f: CraftFinish) {
    guard !mesh.isFull else { return }
    let fc = (q[0] + q[1] + q[2] + q[3]) / 4
    var n = simd_cross(q[2] - q[0], q[3] - q[1])
    guard simd_length_squared(n) > 1e-20 else { return }
    if simd_dot(n, outward) < 0 { n = -n }
    n = simd_normalize(n)
    let ids = q.map { v -> Int32 in
      let d = v - fc, l = simd_length(d)
      return mesh.vert(v, l > 1e-9 ? n + d / l * pillow : n, f)
    }
    mesh.quad(ids[0], ids[1], ids[2], ids[3])
  }

  /// A dark opening (window, door, loop) on a flat face: `width` across `across`, `height` up from `base`, round-headed
  /// when `arched`, facing `normal`.
  private func wallHole(_ base: Vec3, across: Vec3, normal: Vec3, width: Float, height: Float, arched: Bool = true,
                        _ f: CraftFinish) {
    let w = width / 2
    let up = Self.worldUp
    var pts = [base - across * w, base + across * w]
    if arched {
      let spring = max(height - w, 0)
      for k in 0 ... 6 {
        let a = Float.pi * Float(k) / 6
        pts.append(base + across * (w * cos(a)) + up * (spring + w * sin(a)))
      }
    } else {
      pts += [base + across * w + up * height, base - across * w + up * height]
    }
    mesh.facet(pts, outward: normal, f)
  }

  /// One course of a coursed wall: block edges every `L` shifted by `bond` (a fraction of L) and jittered by up to
  /// `jitter` L, keyed by (block, course `c`) so a block is the same in every chunk. Visits (block, s0, s1) for each
  /// block that starts in this build's window, clamped to `a...b` (the stroke by default).
  private func wallCourse(_ c: Int, length L: Float, bond: Float, jitter: Float, from a: Float = 0, to b: Float? = nil,
                          _ visit: (Int, Float, Float) -> Void) {
    let end = b ?? path.length
    guard end > a, L > 1e-6 else { return }
    func edge(_ j: Int) -> Float { (Float(j) + bond + jitter * rs(j &* 131 &+ c, 90)) * L }
    let lo = max(window?.lowerBound ?? a, a), hi = min(window?.upperBound ?? end, end)
    guard hi >= lo else { return }
    let j0 = Int((lo / L).rounded(.down)) - 2, j1 = Int((hi / L).rounded(.down)) + 2
    for j in j0 ... j1 {
      let s0 = max(edge(j), a), s1 = min(edge(j + 1), end)
      guard s1 - s0 > L * 0.12, s0 < end, inWindow(s0) else { continue }
      visit(j, s0, s1)
    }
  }

  /// Ashlar on one face of a wall: courses `ch` high from `y0`, blocks about `L` long in running bond, each a tile
  /// on the face at sideways `sign * x(y)`, scaled up by `k(s)` (a rising wall). A block is kept while its top is under
  /// `top(s)` and `keep(s0, s1, y0, y1)` agrees.
  private func wallAshlar(sign: Float, x: (Float) -> Float, y0: Float, courses: Int, ch: Float, L: Float, key: Int,
                          gap: Float, k: (Float) -> Float = { _ in 1 }, top: (Float) -> Float,
                          keep: (Float, Float, Float, Float) -> Bool = { _, _, _, _ in true }, pillow: Float = 0.18,
                          color: (Int) -> SIMD3<Float>) {
    for c in 0 ..< courses {
      let ya = y0 + Float(c) * ch, yb = ya + ch
      wallCourse(c &+ key, length: L, bond: c % 2 == 0 ? 0 : 0.5, jitter: 0.18) { j, s0, s1 in
        guard yb <= min(top(s0), top(s1)) + 1e-5, keep(s0, s1, ya, yb) else { return }
        let a = s0 + gap, b = s1 - gap, y1 = ya + gap, y2 = yb - gap
        guard b > a else { return }
        let f0 = wallFrame(a), f1 = wallFrame(b)
        let k0 = k(a), k1 = k(b)
        let q = [f0.at(sign * x(y1), y1 * k0), f1.at(sign * x(y1), y1 * k1), f1.at(sign * x(y2), y2 * k1),
                 f0.at(sign * x(y2), y2 * k0)]
        let i = j &* 64 &+ c &+ key
        wallTile(q, outward: (f0.side + f1.side) * sign, pillow: pillow, CraftFinish(color(i), gloss: 0.1))
      }
    }
  }

  /// Arches between piers every `pitch` (`pier` wide, the first centred at `offset`): how far the arch's underside
  /// rises above its springing at `s` (a semicircle over each bay, 0 over the piers).
  private func wallArchLift(_ s: Float, pitch P: Float, pier: Float, offset: Float) -> Float {
    let k = ((s - offset) / P).rounded(.down)
    let c = offset + (k + 0.5) * P, a = (P - pier) / 2
    let d = abs(s - c)
    return d < a ? (a * a - d * d).squareRoot() : 0
  }

  /// The arc lengths that trace each bay's arch (denser at the springing, where it is steep).
  private func wallArchArcs(pitch P: Float, pier: Float, offset: Float, steps: Int = 10) -> [Float] {
    var out: [Float] = []
    let a = (P - pier) / 2
    var k = 0
    while offset + Float(k) * P < path.length, k < 4000 {
      let c = offset + (Float(k) + 0.5) * P
      for i in 0 ... steps { out.append(c + a * cos(Float.pi * Float(i) / Float(steps))) }
      k += 1
    }
    return out
  }

  /// Voussoirs round one arch on both faces: `count` wedge-shaped tiles from radius `a` out by `depth`, centred at
  /// arc length `c` with the springing at `spring` (scaled by `k`), the keystone proud and paler.
  private func wallVoussoirs(c: Float, a: Float, depth: Float, spring: Float, halfWidth: Float, count: Int, key: Int,
                             k: Float = 1, stone: SIMD3<Float>) {
    for sign in [Float(-1), 1] {
      for v in 0 ..< count {
        let i = key &* 64 &+ v &* 2 &+ (sign > 0 ? 1 : 0)
        let th0 = Float.pi * (Float(v) + 0.06) / Float(count), th1 = Float.pi * (Float(v) + 0.94) / Float(count)
        let isKey = v == count / 2
        let ro = a + depth * (isKey ? 1.3 : 1) * (0.92 + 0.12 * r(i, 1))
        let x = sign * (halfWidth + size * (isKey ? 0.02 : 0.008))
        func at(_ th: Float, _ rad: Float) -> Vec3 {
          wallFrame(c - rad * cos(th)).at(x, (spring + rad * sin(th)) * k)
        }
        let q = [at(th0, a), at(th1, a), at(th1, ro), at(th0, ro)]
        let col = isKey ? Self.mix(stone, Self.white, 0.25) : vary(stone, i, hue: 0.01, sat: 0.1, val: 0.1)
        wallTile(q, outward: wallFrame(c).side * sign, pillow: 0.25, CraftFinish(col, gloss: 0.12))
      }
    }
  }

  /// A stone colour for grey ink, or the stone tinted by the ink.
  private func wallStone(_ base: SIMD3<Float>, tint: Float) -> SIMD3<Float> {
    inkIsNeutral ? base : Self.mix(base, ink, tint)
  }

  // MARK: Brick wall

  /// Running-bond bricks in the ink colour on a recessed mortar core, a concrete footing and a stone coping. Pressure
  /// sets the height in whole courses (a column at a time, so the top steps), and the wall is laid course by course
  /// behind the tip.
  func brickWall() {
    let u = size, len = path.length
    let ch = u * 0.15, L = u * 0.45, T = u * 0.3, m = u * 0.024, reach = u * 2.4
    let brick = inkIsNeutral ? SIMD3<Float>(0.6, 0.25, 0.16) : ink
    let mortar = SIMD3<Float>(0.74, 0.71, 0.65), concrete = SIMD3<Float>(0.5, 0.49, 0.47)
    let copingC = SIMD3<Float>(0.8, 0.77, 0.7)
    func courses(_ k: Int) -> Int {
      max(3, Int((girth(at: min((Float(k) + 0.5) * L, len)) * 2 / ch).rounded()))
    }
    /// How many courses column k has been laid to (the tip lays them one at a time).
    func risen(_ k: Int) -> Float {
      Self.smooth(0, 1, (len - (Float(k) + 0.5) * L) / reach) * (Float(courses(k)) + 1.6)
    }
    func coreTop(_ s: Float) -> Float {
      let kf = s / L, kr = kf.rounded()
      let ks = abs(kf - kr) < 1e-3 ? [Int(kr) - 1, Int(kr)] : [Int(kf.rounded(.down))]
      var t = Float.infinity
      for k in ks where k >= 0 { t = min(t, min(Float(courses(k)), risen(k) - 1) * ch) }
      return max(u * 0.02, (t == .infinity ? 0 : t) - u * 0.01)
    }
    let wf = T / 2 + u * 0.05, hf = u * 0.07, wc = T / 2 - u * 0.025
    let edges = (1 ..< max(2, Int(len / L) + 1)).map { Float($0) * L }
    wallSweep(wallArcs(0, len, step: u * 0.22, extra: edges), profile: { s in
      let t = coreTop(s)
      return [WP(-wf, -hf), WP(wf, -hf), WP(wf, 0), WP(wc, 0), WP(wc, t), WP(-wc, t), WP(-wc, 0), WP(-wf, 0)]
    }, finish: { s, e, q in
      let isMortar = e == -1 ? q.y > 1e-5 : (3 ... 5).contains(e)
      return CraftFinish(isMortar ? mortar * self.wallMottle(s, q.y) : concrete, gloss: 0.06)
    })

    // Bricks, a course at a time. Odd courses start half a brick in; where the height steps, the brick is halved.
    let maxCourses = Int((u * 2 / ch).rounded()) + 1
    for c in 0 ..< maxCourses {
      wallCourse(c, length: L, bond: c % 2 == 0 ? 0 : 0.5, jitter: 0) { j, s0, s1 in
        let kA = max(0, Int((s0 / L + 1e-4).rounded(.down)))
        let kB = max(kA, Int((s1 / L - 1e-4).rounded(.down)))
        var pieces: [(a: Float, b: Float, rz: Float)] = []
        var whole = true
        for k in kA ... kB {
          let rz = risen(k) - Float(c)
          if c < courses(k), rz > 0 {
            pieces.append((max(s0, Float(k) * L), min(s1, Float(k + 1) * L), rz))
          } else {
            whole = false
          }
        }
        if whole, pieces.count > 1 { pieces = [(s0, s1, pieces.map(\.rz).min() ?? 1)] }
        for (n, pc) in pieces.enumerated() {
          let i = (j &* 64 &+ c) &* 2 &+ n
          let y0 = Float(c) * ch + (1 - min(1, pc.rz)) * ch * 1.8
          var col = vary(brick, i, hue: 0.02, sat: 0.14, val: 0.16)
          let x = r(i, 3)
          if x < 0.1 {
            col = Self.tone(col, s: 1.1, v: 0.6)
          } else if x < 0.16 {
            col = Self.mix(col, SIMD3(0.86, 0.72, 0.52), 0.35)
          }
          let inset = u * 0.004 * rs(i, 4)
          wallBlock(pc.a + m / 2, pc.b - m / 2, x: (-T / 2 + inset, T / 2 + inset),
                    y: (y0 + m / 2, y0 + ch - m / 2), jitter: u * 0.004, key: i, pillow: 0.32, skip: 1 << 2,
                    CraftFinish(col, gloss: 0.12))
        }
      }
    }

    // Coping stones, one per column, stepping with the courses.
    for (k, s) in stations(every: L) {
      let n = courses(k), rz = risen(k) - Float(n)
      let s1 = min(s + L, len)
      guard rz > 0, s1 - s > u * 0.05 else { continue }
      let y0 = Float(n) * ch + (1 - min(1, rz)) * ch * 1.8
      let col = vary(copingC, k, hue: 0.01, sat: 0.1, val: 0.06, k: 5)
      wallBlock(s + u * 0.004, s1 - u * 0.004, x: (-T / 2 - u * 0.045, T / 2 + u * 0.045), y: (y0, y0 + u * 0.075),
                key: k, pillow: 0.25, skip: 1 << 2, CraftFinish(col, gloss: 0.15))
      wallBlock(s + u * 0.004, s1 - u * 0.004, x: (-T / 2 + u * 0.03, T / 2 - u * 0.03),
                y: (y0 + u * 0.075, y0 + u * 0.115), key: k, pillow: 0.6, skip: 1 << 2,
                CraftFinish(col * 0.96, gloss: 0.15))
    }
  }

  // MARK: Dry stone wall

  /// Irregular fieldstones stacked without mortar on a dark hearting, battered in towards the top, with through-stones
  /// jutting out, moss in the gaps and a row of cope stones on edge. Pressure sets the height.
  func dryStoneWall() {
    let u = size, len = path.length
    let ch = u * 0.19, L = u * 0.4, depth = u * 0.2, reach = u * 2.4
    let wb = u * 0.3, wt = u * 0.17
    let palette: [SIMD3<Float>] = [
      SIMD3(0.5, 0.48, 0.44), SIMD3(0.42, 0.41, 0.4), SIMD3(0.58, 0.52, 0.42), SIMD3(0.35, 0.34, 0.33),
      SIMD3(0.52, 0.45, 0.37), SIMD3(0.64, 0.62, 0.56), SIMD3(0.45, 0.43, 0.35),
    ]
    let moss = SIMD3<Float>(0.34, 0.46, 0.17)
    func half(_ y: Float) -> Float { wb + (wt - wb) * min(1, max(0, y / (u * 1.7))) }
    func courses(_ s: Float) -> Int { max(2, Int(girth(at: s) * 1.7 / ch)) }
    func k(_ s: Float) -> Float { wallRise(s, reach) }
    func stoneColor(_ i: Int) -> SIMD3<Float> {
      var c = palette[min(Int(r(i, 5) * Float(palette.count)), palette.count - 1)]
      if !inkIsNeutral { c = Self.mix(c, ink, 0.3) }
      c = vary(c, i, hue: 0.02, sat: 0.25, val: 0.2)
      if r(i, 6) < 0.15 { c = Self.mix(c, SIMD3(0.78, 0.76, 0.58), 0.35) }  // lichen
      return c
    }

    // The hearting: small dark stones packed between the faces.
    wallSweep(wallArcs(0, len, step: u * 0.25), profile: { s in
      let h = max(u * 0.02, Float(courses(s)) * ch * k(s) - u * 0.04)
      return [WP(-wb + u * 0.05, 0), WP(wb - u * 0.05, 0), WP(half(h) - u * 0.04, h), WP(-half(h) + u * 0.04, h)]
    }, finish: { _, _, _ in CraftFinish(SIMD3(0.22, 0.21, 0.19), gloss: 0.05) })

    // Face stones: each face its own courses (offset bonds), corners jittered, the back and bed faces left out.
    for (sideIndex, sd) in [Float(-1), 1].enumerated() {
      for c in 0 ..< Int(u * 1.7 / ch) + 1 {
        let bond = Float(c) * 0.37 + Float(sideIndex) * 0.21
        wallCourse(c &* 2 &+ sideIndex, length: L, bond: bond - bond.rounded(.down), jitter: 0.32) { j, s0, s1 in
          let i = (j &* 64 &+ c) &* 2 &+ sideIndex
          let sm = (s0 + s1) / 2, n = courses(sm), kk = k(sm)
          let shown = kk * Float(n + 1) - Float(c)
          guard c < n, shown > 0 else { return }
          let through = c == n / 2 && (j &+ c) % 4 == 1
          if through && sideIndex == 1 { return }
          let lift = (1 - min(1, shown)) * ch * 1.5
          let y0 = Float(c) * ch + lift + u * 0.012 * rs(i, 1)
          let y1 = y0 + ch * (0.6 + 0.45 * r(i, 2))
          let col = stoneColor(i)
          if through {
            let hw = half((y0 + y1) / 2) + u * 0.07
            wallBlock(s0 + u * 0.03, s0 + u * 0.03 + min(s1 - s0, u * 0.32), x: (-hw, hw), y: (y0, y1 - ch * 0.15),
                      jitter: u * 0.02, key: i, pillow: 0.55, skip: 1 << 2,
                      CraftFinish(Self.mix(col, Self.white, 0.08), gloss: 0.08))
            return
          }
          let outer = half(y0) + u * 0.012 * rs(i, 4), inner = outer - depth * (0.8 + 0.4 * r(i, 7))
          let lean = (half(y1) - half(y0)) * sd
          let x = sd > 0 ? (inner, outer) : (-outer, -inner)
          wallBlock(s0 + u * 0.012, s1 - u * 0.012, x: x, y: (y0, y1), lean: lean, jitter: u * 0.04, key: i,
                    pillow: 0.7, skip: (1 << 2) | (sd > 0 ? 1 << 4 : 1 << 5), CraftFinish(col, gloss: 0.08))
        }
      }
    }

    // Cope stones on edge along the top, leaning a little this way and that.
    for (i, s) in stations(every: u * 0.12, offset: u * 0.06) {
      let n = courses(s), kk = k(s)
      guard kk * Float(n + 1) > Float(n) + 0.7 else { continue }
      let t = u * (0.07 + 0.035 * r(i, 1)), h = u * (0.2 + 0.1 * r(i, 2))
      let y0 = Float(n) * ch - u * 0.02, hw = half(y0) - u * 0.01
      let col = Self.tone(stoneColor(i &+ 7777), v: 0.9)
      wallBlock(s - t / 2, s + t / 2, x: (-hw, hw), y: (y0, y0 + h), tilt: u * 0.05 * rs(i, 3), jitter: u * 0.018,
                key: i &+ 99, pillow: 0.5, skip: 1 << 2, CraftFinish(col, gloss: 0.08))
      if r(i, 4) < 0.35 {
        let fr = wallFrame(s)
        let c = fr.at(hw * 0.6 * rs(i, 5), y0 + h - u * 0.01)
        mesh.sphere(c, u * (0.04 + 0.03 * r(i, 6)), axis: Self.worldUp, stretch: 0.5, rows: 3, sides: 6) { _ in
          CraftFinish(self.vary(moss, i, hue: 0.03, val: 0.2), gloss: 0.05, skin: .velvet, amount: 0.8)
        }
      }
    }

    // Moss tufts in the bed joints.
    for (i, s) in stations(every: u * 0.22, offset: u * 0.1) {
      let n = courses(s)
      guard k(s) > 0.98, n > 1 else { continue }
      let sd: Float = r(i, 1) < 0.5 ? -1 : 1
      let y = Float(1 + Int(r(i, 2) * Float(n - 1))) * ch
      let fr = wallFrame(s)
      let c = fr.at(sd * (half(y) + u * 0.005), y)
      let col = vary(moss, i, hue: 0.04, sat: 0.2, val: 0.25)
      mesh.sphere(c, u * (0.04 + 0.045 * r(i, 3)), axis: fr.side * sd, stretch: 0.5, rows: 3, sides: 6) { _ in
        CraftFinish(col, gloss: 0.05, skin: .velvet, amount: 0.9)
      }
    }
  }

  // MARK: Battlements

  /// A castle curtain wall: a battered plinth, ashlar faces, a string course, a parapet of merlons and crenels with
  /// arrow loops, a walkway ledge on corbels behind it, and banners hanging every few metres in the ink colour.
  func battlements() {
    let u = size, len = path.length, reach = u * 2.6
    let stone = wallStone(SIMD3(0.66, 0.63, 0.57), tint: 0.2)
    let banner = inkIsNeutral ? SIMD3<Float>(0.62, 0.1, 0.12) : Self.tone(ink, s: 1.15)
    let gold = SIMD3<Float>(0.95, 0.76, 0.3), dark = SIMD3<Float>(0.06, 0.05, 0.05)
    let h2 = u * 0.35, pt = u * 0.2, ph = u * 0.32, mh = u * 0.38, bat = u * 0.12, ch = u * 0.2
    func H(_ s: Float) -> Float { girth(at: s) * 2 }
    func k(_ s: Float) -> Float { wallRise(s, reach) }
    wallSweep(wallArcs(0, len, step: u * 0.22), profile: { s in
      let h = H(s), kk = k(s)
      let pts = [WP(-h2, 0), WP(h2 + bat, 0), WP(h2, u * 0.45), WP(h2, h), WP(h2 + u * 0.05, h),
                 WP(h2 + u * 0.05, h + u * 0.08), WP(h2, h + u * 0.08), WP(h2, h + ph), WP(h2 - pt, h + ph),
                 WP(h2 - pt, h + u * 0.04), WP(-h2 - u * 0.15, h + u * 0.04), WP(-h2 - u * 0.15, h - u * 0.06),
                 WP(-h2, h - u * 0.06)]
      // Mirrored so the outer face (loops, banners) is on the left of the stroke, towards whoever draws it.
      return pts.map { WP(-$0.x, $0.y * kk) }.reversed()
    }, finish: { s, _, q in CraftFinish(stone * 0.86 * self.wallMottle(s, q.y), gloss: 0.08) })

    let courses = Int(u * 2 / ch) + 1
    func stoneTone(_ i: Int) -> SIMD3<Float> { vary(stone, i, hue: 0.01, sat: 0.12, val: 0.1) }
    // Outer face above the batter, inner face from the ground.
    wallAshlar(sign: -1, x: { _ in h2 + u * 0.008 }, y0: u * 0.45, courses: courses, ch: ch, L: u * 0.46, key: 0,
               gap: u * 0.012, k: k, top: { H($0) }, color: stoneTone)
    wallAshlar(sign: 1, x: { _ in h2 + u * 0.008 }, y0: 0, courses: courses, ch: ch, L: u * 0.46, key: 5000,
               gap: u * 0.012, k: k, top: { H($0) - u * 0.06 }, color: stoneTone)

    // Merlons with arrow loops, the crenels between them.
    for (i, s) in stations(every: u * 0.62, offset: u * 0.12) {
      let s1 = min(s + u * 0.36, len)
      guard s1 - s > u * 0.1 else { continue }
      let sm = (s + s1) / 2, kk = k(sm), base = H(sm) + ph
      let col = stoneTone(i &+ 300)
      wallBlock(s, s1, x: (-h2, -h2 + pt), y: (base * kk, (base + mh) * kk), jitter: u * 0.004, key: i, pillow: 0.2,
                skip: 1 << 2, CraftFinish(col, gloss: 0.1))
      guard kk > 0.9 else { continue }
      let fr = wallFrame(sm)
      let o = fr.at(-h2 - u * 0.004, base * kk + u * 0.06)
      wallHole(o, across: fr.fwd, normal: -fr.side, width: u * 0.045, height: u * 0.26, arched: false,
               CraftFinish(dark, gloss: 0))
      if i % 2 == 0 {
        wallHole(o + Vec3(0, u * 0.13, 0) - fr.side * (u * 0.001), across: fr.fwd, normal: -fr.side, width: u * 0.15,
                 height: u * 0.04, arched: false, CraftFinish(dark, gloss: 0))
      }
    }

    // Tall arrow loops in the wall.
    for (_, s) in stations(every: u * 1.9, offset: u * 0.9) {
      guard k(s) > 0.95 else { continue }
      let fr = wallFrame(s)
      let o = fr.at(-h2 - u * 0.016, H(s) * 0.48)
      wallHole(o, across: fr.fwd, normal: -fr.side, width: u * 0.05, height: u * 0.42, CraftFinish(dark, gloss: 0))
    }

    // The walkway: flags on top, corbels under its ledge.
    for (i, s) in stations(every: u * 0.36) {
      let s1 = min(s + u * 0.36, len)
      guard s1 - s > u * 0.08 else { continue }
      let kk = k(s)
      let x0 = -h2 + pt, x1 = h2 + u * 0.15, split = (x0 + x1) / 2 + u * 0.08 * rs(i, 1)
      let f0 = wallFrame(s + u * 0.008), f1 = wallFrame(s1 - u * 0.008)
      let y = (H(s) + u * 0.04) * kk + u * 0.004
      for (n, (a, b)) in [(x0 + u * 0.01, split - u * 0.008), (split + u * 0.008, x1 - u * 0.01)].enumerated() {
        let col = vary(Self.mix(stone, Self.white, 0.12), i &* 2 &+ n, val: 0.08)
        wallTile([f0.at(a, y), f1.at(a, y), f1.at(b, y), f0.at(b, y)], outward: Self.worldUp, pillow: 0.2,
                 CraftFinish(col, gloss: 0.12))
      }
      if i % 2 == 0, kk > 0.6 {
        let h = H(s) * kk
        wallBlock(s, s + u * 0.12, x: (h2, h2 + u * 0.13), y: (h - u * 0.28, h - u * 0.06), pillow: 0.3,
                  skip: 1 << 4, CraftFinish(stoneTone(i &+ 900), gloss: 0.1))
      }
    }

    // Banners hanging from the parapet on the outer face.
    for (i, c) in stations(every: u * 5.4, offset: u * 2.4) {
      guard c + u * 0.3 < len, k(c) > 0.97 else { continue }
      let top = H(c) + ph - u * 0.03, drop = H(c) * 0.55, w = u * 0.4
      let x0 = -h2 - u * 0.035
      let flutter = rs(i, 1)
      mesh.sheet(rows: 6, cols: 3, { uu, ww in
        let s = c + (ww - 0.5) * w
        let tail = 1 - 0.22 * (1 - abs(2 * ww - 1))
        let y = top - uu * drop * tail
        let x = x0 - u * 0.03 * uu * uu - u * 0.025 * sin(uu * 4 + ww * 3 + flutter)
        return self.wallFrame(s).at(x, y)
      }, finish: { uu, ww in
        let stripe = abs(ww - 0.5) < 0.09 || abs(uu - 0.15) < 0.04
        return CraftFinish(stripe ? gold : banner * (0.92 + 0.08 * ww), gloss: 0.15, skin: .velvet, amount: 0.5)
      })
      mesh.rod(wallFrame(c - w / 2 - u * 0.04).at(x0, top), wallFrame(c + w / 2 + u * 0.04).at(x0, top),
               r0: u * 0.014, r1: u * 0.014, sides: 5, CraftFinish(SIMD3(0.3, 0.22, 0.14), gloss: 0.2))
    }
  }

  // MARK: Great Wall

  /// A battered wall with a paved walkway between a crenellated outer parapet and a low inner one, and square
  /// watchtowers at intervals (some with a small tiled pavilion in the ink colour).
  func greatWall() {
    let u = size, len = path.length, reach = u * 2.6
    let stone = wallStone(SIMD3(0.62, 0.59, 0.52), tint: 0.25)
    let roof = inkIsNeutral ? SIMD3<Float>(0.3, 0.34, 0.32) : Self.tone(ink, v: 0.85)
    let dark = SIMD3<Float>(0.07, 0.06, 0.05)
    let wb = u * 0.55, wt = u * 0.44, pt = u * 0.1, pOut = u * 0.34, pIn = u * 0.22, ch = u * 0.18
    let pitch = u * 7, first = u * 3, hl = u * 0.75, hd = u * 0.78
    func H(_ s: Float) -> Float { girth(at: s) * 1.5 }
    func k(_ s: Float) -> Float { wallRise(s, reach) }
    /// The tower at `s`, if `s` is inside one.
    func tower(_ s: Float) -> Int? {
      let j = Int(((s - first) / pitch).rounded())
      let c = first + Float(j) * pitch
      return j >= 0 && abs(s - c) < hl + u * 0.02 && c + hl <= len ? j : nil
    }
    func xAt(_ y: Float, _ h: Float) -> Float { wb + (wt - wb) * min(1, max(0, y / max(h, 1e-4))) }
    wallSweep(wallArcs(0, len, step: u * 0.22), profile: { s in
      let h = H(s)
      let pts = [WP(-wb, 0), WP(wb, 0), WP(wt, h), WP(wt, h + pOut), WP(wt - pt, h + pOut), WP(wt - pt, h),
                 WP(-wt + pt, h), WP(-wt + pt, h + pIn), WP(-wt, h + pIn)]
      let kk = k(s)
      // Mirrored: the crenellated parapet on the left of the stroke, towards whoever draws it.
      return pts.map { WP(-$0.x, $0.y * kk) }.reversed()
    }, finish: { s, e, q in
      CraftFinish(stone * (e == 2 ? 0.7 : 0.84) * self.wallMottle(s, q.y), gloss: 0.08)
    })
    let hMax = u * 1.5
    for sign in [Float(-1), 1] {
      wallAshlar(sign: sign, x: { y in xAt(y, hMax) + u * 0.008 }, y0: 0, courses: Int(hMax / ch) + 1, ch: ch,
                 L: u * 0.42, key: sign > 0 ? 0 : 7000, gap: u * 0.011, k: k, top: { H($0) },
                 keep: { s0, s1, _, _ in tower(s0) == nil && tower(s1) == nil }) { i in
        self.vary(stone, i, hue: 0.012, sat: 0.12, val: 0.1)
      }
    }

    // The walkway's paving and the outer merlons.
    for (i, s) in stations(every: u * 0.3) {
      let s1 = min(s + u * 0.3, len)
      guard s1 - s > u * 0.06, tower(s) == nil, tower(s1) == nil else { continue }
      let kk = k(s), h = H(s) * kk + u * 0.004
      let f0 = wallFrame(s + u * 0.007), f1 = wallFrame(s1 - u * 0.007)
      let w = (wt - pt) * 2 / 3
      for n in 0 ..< 3 {
        let a = -wt + pt + Float(n) * w + u * 0.008 + (n == 0 ? 0 : u * 0.03 * rs(i &* 3 &+ n, 1))
        let b = -wt + pt + Float(n + 1) * w - u * 0.008 + (n == 2 ? 0 : u * 0.03 * rs(i &* 3 &+ n + 1, 1))
        let col = vary(Self.mix(stone, Self.white, 0.1), i &* 3 &+ n, val: 0.1)
        wallTile([f0.at(a, h), f1.at(a, h), f1.at(b, h), f0.at(b, h)], outward: Self.worldUp, pillow: 0.22,
                 CraftFinish(col, gloss: 0.1))
      }
    }
    for (i, s) in stations(every: u * 0.38, offset: u * 0.05) {
      let s1 = min(s + u * 0.2, len)
      guard s1 - s > u * 0.06, tower(s) == nil, tower(s1) == nil else { continue }
      let sm = (s + s1) / 2, kk = k(sm), base = H(sm) + pOut
      wallBlock(s, s1, x: (-wt, -wt + pt), y: (base * kk, (base + u * 0.17) * kk), pillow: 0.2, skip: 1 << 2,
                CraftFinish(vary(stone, i &+ 400, val: 0.08) * 0.92, gloss: 0.08))
      if i % 2 == 1, kk > 0.9 {
        let fr = wallFrame(sm)
        wallHole(fr.at(-wt - u * 0.004, (H(sm) + u * 0.12) * kk), across: fr.fwd, normal: -fr.side, width: u * 0.07,
                 height: u * 0.07, arched: false, CraftFinish(dark, gloss: 0))
      }
    }

    // Watchtowers.
    for (j, c) in stations(every: pitch, offset: first) {
      guard c + hl <= len else { continue }
      let fr = wallFrame(c), kk = k(c), h = H(c)
      let ht = (h + u * 1.1) * kk
      let col = vary(stone, j &+ 50, val: 0.06)
      let f = CraftFinish(col * 0.95, gloss: 0.08)
      wallCube(fr, a: (-hl - u * 0.06, hl + u * 0.06), x: (-hd - u * 0.06, hd + u * 0.06), y: (-u * 0.02, u * 0.25 * kk),
               pillow: 0.15, skip: 1 << 2, CraftFinish(col * 0.85, gloss: 0.08))
      wallCube(fr, a: (-hl, hl), x: (-hd, hd), y: (u * 0.2 * kk, ht), pillow: 0.08, skip: 1 << 2, f)
      wallCube(fr, a: (-hl - u * 0.05, hl + u * 0.05), x: (-hd - u * 0.05, hd + u * 0.05), y: (ht - u * 0.1 * kk, ht),
               pillow: 0.2, skip: 1 << 2, CraftFinish(col * 1.04, gloss: 0.08))
      guard kk > 0.9 else { continue }
      // Arched windows on the long faces, doors where the walkway runs through.
      for sx in [Float(-1), 1] {
        for wa in [-hl * 0.45, hl * 0.45] {
          wallHole(fr.at(wa, sx * (hd + u * 0.004), h + u * 0.35), across: fr.fwd, normal: fr.side * sx,
                   width: u * 0.2, height: u * 0.38, CraftFinish(dark, gloss: 0))
        }
        wallHole(fr.at(sx * (hl + u * 0.004), 0, h + u * 0.01), across: fr.side, normal: fr.fwd * sx,
                 width: u * 0.34, height: u * 0.55, CraftFinish(dark, gloss: 0))
      }
      // Crenellated parapet round the roof.
      let pf = CraftFinish(col * 0.9, gloss: 0.08)
      wallCube(fr, a: (-hl, hl), x: (hd - u * 0.1, hd), y: (ht, ht + u * 0.12), pillow: 0.1, skip: 1 << 2, pf)
      wallCube(fr, a: (-hl, hl), x: (-hd, -hd + u * 0.1), y: (ht, ht + u * 0.12), pillow: 0.1, skip: 1 << 2, pf)
      wallCube(fr, a: (hl - u * 0.1, hl), x: (-hd + u * 0.1, hd - u * 0.1), y: (ht, ht + u * 0.12), pillow: 0.1,
               skip: 1 << 2, pf)
      wallCube(fr, a: (-hl, -hl + u * 0.1), x: (-hd + u * 0.1, hd - u * 0.1), y: (ht, ht + u * 0.12), pillow: 0.1,
               skip: 1 << 2, pf)
      for q in 0 ..< 4 {
        let t = (Float(q) + 0.5) / 4
        let a = -hl + 2 * hl * t, x = -hd + 2 * hd * t
        for sx in [Float(-1), 1] {
          wallCube(fr, a: (a - u * 0.11, a + u * 0.11), x: sx > 0 ? (hd - u * 0.1, hd) : (-hd, -hd + u * 0.1),
                   y: (ht + u * 0.12, ht + u * 0.32), pillow: 0.2, skip: 1 << 2, pf)
          wallCube(fr, a: sx > 0 ? (hl - u * 0.1, hl) : (-hl, -hl + u * 0.1), x: (x - u * 0.11, x + u * 0.11),
                   y: (ht + u * 0.12, ht + u * 0.32), pillow: 0.2, skip: 1 << 2, pf)
        }
      }
      // A small pavilion on some towers.
      if r(j, 7) < 0.6 {
        let wallC = CraftFinish(SIMD3(0.7, 0.66, 0.6), gloss: 0.1)
        wallCube(fr, a: (-hl * 0.5, hl * 0.5), x: (-hd * 0.45, hd * 0.45), y: (ht, ht + u * 0.42), pillow: 0.1,
                 skip: 1 << 2, wallC)
        let ea = hl * 0.72, ex = hd * 0.68, ey = ht + u * 0.4, apex = fr.at(0, 0, ht + u * 0.85)
        let cs = [fr.at(-ea, -ex, ey), fr.at(ea, -ex, ey), fr.at(ea, ex, ey), fr.at(-ea, ex, ey)]
        let mid = fr.at(0, 0, ey)
        for q in 0 ..< 4 {
          let a = cs[q], b = cs[(q + 1) % 4]
          mesh.facet([a, b, apex], outward: (a + b) / 2 - mid + Vec3(0, u * 0.3, 0),
                     CraftFinish(Self.tone(roof, v: q % 2 == 0 ? 1 : 0.85), gloss: 0.35))
        }
        wallHole(fr.at(hl * 0.5 + u * 0.004, 0, ht), across: fr.side, normal: fr.fwd, width: u * 0.2,
                 height: u * 0.3, CraftFinish(dark, gloss: 0))
      }
    }
  }

  // MARK: Sandcastle

  /// A sand wall with crenellations, bucket-shaped turrets (some stacked), shells pressed into the sides and paper
  /// flags on toothpicks. The ink tints the sand; the foot of everything is darker, wet sand.
  func sandcastle() {
    let u = size, len = path.length, reach = u * 2.2
    let dry = wallStone(SIMD3(0.9, 0.78, 0.56), tint: 0.3)
    let wet = Self.tone(dry, s: 1.1, v: 0.74)
    let flags: [SIMD3<Float>] = [SIMD3(0.9, 0.16, 0.14), SIMD3(0.16, 0.4, 0.86), SIMD3(1, 0.82, 0.18),
                                 SIMD3(0.2, 0.7, 0.4), SIMD3(0.98, 0.98, 0.96)]
    let shells: [SIMD3<Float>] = [SIMD3(0.98, 0.95, 0.9), SIMD3(0.96, 0.75, 0.72), SIMD3(0.98, 0.83, 0.66),
                                  SIMD3(0.84, 0.78, 0.9)]
    func H(_ s: Float) -> Float { girth(at: s) * 1.1 }
    func k(_ s: Float) -> Float { wallRise(s, reach) }
    func sand(_ y: Float, _ s: Float) -> CraftFinish {
      let c = Self.mix(wet, dry, Self.smooth(0, u * 0.35, y)) * (0.97 + 0.05 * sin(s / u * 17 + y / u * 11))
      return CraftFinish(c, gloss: 0.05, skin: .velvet, amount: 0.35)
    }
    wallSweep(wallArcs(0, len, step: u * 0.2), smooth: 0.7, profile: { s in
      let h = H(s) * k(s)
      return [WP(-u * 0.44, 0), WP(u * 0.44, 0), WP(u * 0.3, h * 0.14), WP(u * 0.25, h * 0.6), WP(u * 0.21, h),
              WP(-u * 0.21, h), WP(-u * 0.25, h * 0.6), WP(-u * 0.3, h * 0.14)]
    }, finish: { s, _, q in sand(q.y, s) })

    // Crenellations: hand-patted blocks along the top.
    for (i, s) in stations(every: u * 0.3, offset: u * 0.05) {
      let s1 = min(s + u * 0.17, len)
      guard s1 - s > u * 0.06 else { continue }
      let h = H(s) * k(s)
      wallBlock(s, s1, x: (-u * 0.21, u * 0.21), y: (h - u * 0.01, h + u * 0.13 * k(s)), jitter: u * 0.014, key: i,
                pillow: 0.6, skip: 1 << 2, sand(h, s))
    }

    // Bucket turrets.
    for (j, s) in stations(every: u * 2.1, offset: u * 0.7) {
      let kk = k(s)
      let fr = wallFrame(s)
      let rb = u * 0.34, th = (H(s) + u * 0.55) * kk
      func bucket(_ base: Vec3, _ rb: Float, _ h: Float, _ phase: Float) {
        let rt = rb * 0.8
        let prof: [(r: Float, h: Float)] = [(rb, 0), (rb * 0.96, h * 0.4), (rt * 1.02, h * 0.84), (rt * 1.08, h * 0.86),
                                            (rt * 1.08, h * 0.93), (rt, h * 0.95), (rt, h), (rt * 0.5, h), (0, h)]
        mesh.lathe(base: base, axis: Self.worldUp, profile: prof, sides: 12, phase: phase) { n in
          sand(base.y - fr.p.y + prof[n].h, s)
        }
        // Crenels round the rim.
        for q in 0 ..< 5 {
          let a = phase + Float(q) / 5 * 2 * .pi
          let dir = fr.fwd * cos(a) + fr.side * sin(a)
          let tf = WallFrame(p: base + dir * (rt * 0.8), fwd: simd_cross(dir, Self.worldUp), side: dir)
          wallCube(tf, a: (-rt * 0.22, rt * 0.22), x: (-rt * 0.22, rt * 0.22), y: (h - u * 0.01, h + rt * 0.32),
                   pillow: 0.6, skip: 1 << 2, sand(base.y - fr.p.y + h, s))
        }
      }
      let phase = r(j, 1) * 2
      bucket(fr.p + Vec3(0, -u * 0.02, 0), rb, th, phase)
      var topY = th
      if r(j, 2) < 0.45 {
        bucket(fr.p + Vec3(0, th - u * 0.01, 0), rb * 0.6, u * 0.34 * kk, phase + 0.3)
        topY = th + u * 0.33 * kk + rb * 0.15
      }
      guard kk > 0.95 else { continue }
      // A window on the outside.
      wallHole(fr.at(-rb * 0.86 - u * 0.01, th * 0.55), across: fr.fwd, normal: -fr.side, width: u * 0.1,
               height: u * 0.15, CraftFinish(SIMD3(0.18, 0.13, 0.08), gloss: 0))
      // A toothpick flag.
      if r(j, 3) < 0.7 {
        let foot = fr.p + Vec3(0, topY + rb * 0.25, 0)
        let tip = foot + Vec3(0, u * 0.5, 0)
        mesh.rod(foot - Vec3(0, u * 0.1, 0), tip, r0: u * 0.014, r1: u * 0.01, sides: 5,
                 CraftFinish(SIMD3(0.86, 0.74, 0.52), gloss: 0.15))
        let wind = simd_normalize(Vec3(0.85, 0, 0.5))
        let col = flags[min(Int(r(j, 4) * Float(flags.count)), flags.count - 1)]
        mesh.sheet(rows: 4, cols: 2, { uu, ww in
          let along = uu * u * 0.32
          let y = (ww - 0.5) * u * 0.2 * (1 - uu) - u * 0.1
          return tip + wind * along + Vec3(0, y, 0) + simd_cross(wind, Self.worldUp) * (u * 0.025 * sin(uu * 5))
        }, finish: { _, _ in CraftFinish(col, gloss: 0.1, skin: .translucent, amount: 0.6) })
      }
    }

    // Shells pressed into the sides.
    for (i, s) in stations(every: u * 0.36, offset: u * 0.3) {
      guard k(s) > 0.97 else { continue }
      let sd: Float = r(i, 1) < 0.5 ? -1 : 1
      let h = H(s), y = h * (0.15 + 0.6 * r(i, 2))
      let x = y < h * 0.6 ? u * 0.3 + (u * 0.25 - u * 0.3) * (y - h * 0.14) / (h * 0.46) : u * 0.25 - u * 0.04 * (y - h * 0.6) / (h * 0.4)
      let fr = wallFrame(s)
      let axis = simd_normalize(fr.side * sd + Vec3(0, 0.25, 0))
      let col = shells[min(Int(r(i, 3) * Float(shells.count)), shells.count - 1)]
      mesh.sphere(fr.at(sd * (x - u * 0.005), y), u * (0.05 + 0.03 * r(i, 4)), axis: axis, stretch: 0.38, rows: 3,
                  sides: 8) { d in
        CraftFinish(col * (0.85 + 0.15 * abs(sin(atan2(d.z, d.x) * 5))), gloss: 0.5, skin: .iridescent, amount: 0.35)
      }
    }
  }

  // MARK: Hedge maze

  /// Tall clipped hedges with rounded tops, a velvet leafy surface in the ink colour studded with leaf clumps, and
  /// arched openings now and then, each flanked by topiary balls.
  func hedgeMaze() {
    let u = size, len = path.length, reach = u * 2.4
    let leafC = inkIsNeutral ? SIMD3<Float>(0.2, 0.4, 0.15) : ink
    let fresh = Self.mix(leafC, SIMD3(0.62, 0.78, 0.3), 0.3)
    let hw = u * 0.3, pitch = u * 4.2, A = u * 0.5
    func H(_ s: Float) -> Float { girth(at: s) * 2.3 }
    func k(_ s: Float) -> Float { wallRise(s, reach) }
    /// The opening around `s`: its centre.
    func opening(_ s: Float) -> Float? {
      let j = Int((s / pitch - 0.55).rounded())
      let c = (Float(j) + 0.55) * pitch
      guard j >= 0, abs(s - c) < A, r(j, 21) < 0.62, c + A + u * 0.3 <= len else { return nil }
      return c
    }
    func bottom(_ s: Float) -> Float {
      guard let c = opening(s) else { return 0 }
      let d = (s - c) / A
      return 0.7 * H(c) * k(s) * max(0, 1 - d * d).squareRoot()
    }
    var extra: [Float] = []
    var j = 0
    while (Float(j) + 0.55) * pitch + A + u * 0.3 <= len {
      let c = (Float(j) + 0.55) * pitch
      if r(j, 21) < 0.62 { for q in 0 ... 12 { extra.append(c + A * cos(Float.pi * Float(q) / 12)) } }
      j += 1
    }
    wallSweep(wallArcs(0, len, step: u * 0.2, extra: extra), profile: { s in
      let t = H(s) * k(s), b = bottom(s)
      let rr = min(u * 0.1, (t - b) * 0.3)
      return [WP(-hw, b), WP(hw, b), WP(hw, t - rr), WP(hw - rr * 0.35, t - rr * 0.25), WP(hw - rr, t),
              WP(-hw + rr, t), WP(-hw + rr * 0.35, t - rr * 0.25), WP(-hw, t - rr)]
    }, finish: { s, e, q in
      let n = 0.93 + 0.07 * sin(s / u * 9.1 + q.y / u * 6.3) * sin(s / u * 3.7 - q.y / u * 4.1 + 1)
      let shade = 0.72 + 0.28 * Self.smooth(0, u * 0.8, q.y)
      let c = (3 ... 5).contains(e) ? fresh : leafC
      return CraftFinish(c * n * shade, gloss: 0.05, skin: .velvet, amount: 0.7)
    })

    // Leaf clumps on the faces and the top.
    for (i, s) in stations(every: u * 0.036) {
      let t = H(s) * k(s)
      let fr = wallFrame(s)
      let pick = r(i, 1)
      let grow = growth(s, reach: reach, floor: 0.3)
      var col = vary(leafC, i, hue: 0.02, sat: 0.1, val: 0.12)
      if r(i, 4) < 0.12 { col = Self.mix(col, fresh, 0.4) }
      let rad = u * (0.035 + 0.035 * r(i, 3)) * grow
      if pick < 0.84 {
        let sd: Float = pick < 0.42 ? -1 : 1
        let y = t * r(i, 2)
        guard y > bottom(s) + u * 0.06, y < t - u * 0.05 else { continue }
        let shade = 0.66 + 0.26 * Self.smooth(0, u * 0.8, y)
        mesh.sphere(fr.at(sd * (hw - rad * 0.1), y), rad, axis: fr.side * sd, stretch: 0.42, rows: 3, sides: 6) { _ in
          CraftFinish(col * shade, gloss: 0.05, skin: .velvet, amount: 0.5)
        }
      } else {
        mesh.sphere(fr.at(hw * 0.7 * rs(i, 2), t + u * 0.004), rad, axis: Self.worldUp, stretch: 0.5, rows: 3,
                    sides: 6) { _ in CraftFinish(Self.mix(col, fresh, 0.15), gloss: 0.05, skin: .velvet, amount: 0.5) }
      }
    }

    // Topiary balls flanking each opening.
    for (jj, c0) in stations(every: pitch, offset: pitch * 0.55) {
      guard r(jj, 21) < 0.62, c0 + A + u * 0.3 <= len, k(c0) > 0.95 else { continue }
      for sd in [Float(-1), 1] {
        let s = c0 + sd * (A + u * 0.2)
        let fr = wallFrame(s), t = H(s)
        mesh.rod(fr.at(0, t - u * 0.02), fr.at(0, t + u * 0.12), r0: u * 0.05, r1: u * 0.04, sides: 6,
                 CraftFinish(leafC * 0.8, gloss: 0.05, skin: .velvet, amount: 0.7))
        mesh.sphere(fr.at(0, t + u * 0.27), u * 0.2, rows: 5, sides: 9) { d in
          CraftFinish((d.y > 0.3 ? fresh : leafC) * (0.92 + 0.08 * d.y), gloss: 0.05, skin: .velvet, amount: 0.8)
        }
      }
    }
  }

  // MARK: Brick tunnel

  /// An arched brick vault the stroke runs through (the stroke is the middle of its floor): bricks in the ink colour
  /// inside and out over a mortar shell, a flagged floor, voussoir rings with a stone keystone every three sizes (and
  /// at both portals), and a warm lantern hanging from each keystone. Bricks are laid from the floor up to the crown
  /// behind the tip.
  func brickTunnel() {
    let u = size, len = path.length, reach = u * 3
    let brick = inkIsNeutral ? SIMD3<Float>(0.6, 0.27, 0.18) : ink
    let mortar = SIMD3<Float>(0.62, 0.6, 0.56), stoneC = SIMD3<Float>(0.8, 0.77, 0.7)
    let R = u * 0.95, tk = u * 0.24, Ro = R + tk, hs = R * 0.42
    let L = u * 0.42, cw = u * 0.15
    let na = 10
    /// The intrados (`outer` false) or extrados at distance `l` along it from the left foot: point and outward normal
    /// (away from the brickwork).
    func curve(_ l: Float, outer: Bool) -> (p: WP, n: WP) {
      let rad = outer ? Ro : R, sgn: Float = outer ? 1 : -1
      if l < hs { return (WP(-rad, l), WP(-sgn, 0)) }
      let arc = Float.pi * rad
      if l < hs + arc {
        let th = Float.pi - (l - hs) / rad
        return (WP(rad * cos(th), hs + rad * sin(th)), WP(cos(th), sin(th)) * sgn)
      }
      return (WP(rad, hs - (l - hs - arc)), WP(sgn, 0))
    }
    var shell: [WP] = [WP(R, 0), WP(Ro, 0)]
    for q in 0 ... na {
      let th = Float.pi * Float(q) / Float(na)
      shell.append(WP(Ro * cos(th), hs + Ro * sin(th)))
    }
    shell += [WP(-Ro, 0), WP(-R, 0)]
    for q in 0 ... na {
      let th = Float.pi * (1 - Float(q) / Float(na))
      shell.append(WP(R * cos(th), hs + R * sin(th)))
    }
    // The shell stops just inside the portal rings, so they cover its ends.
    let arcs = len > u * 0.6 ? wallArcs(u * 0.06, len - u * 0.06, step: u * 0.25) : wallArcs(0, len, step: u * 0.25)
    wallSweep(arcs, smooth: 0.9, profile: { _ in shell }, finish: { s, _, q in
      CraftFinish(mortar * self.wallMottle(s, q.y), gloss: 0.06)
    })
    wallSweep(arcs, profile: { _ in [WP(-R, -u * 0.05), WP(R, -u * 0.05), WP(R, 0), WP(-R, 0)] },
              finish: { _, _, _ in CraftFinish(SIMD3(0.3, 0.29, 0.27), gloss: 0.05) })
    func f(_ s: Float) -> Float { Self.smooth(0, 1, (len - s) / reach) }

    // Bricks inside and out, in courses round the vault.
    for outer in [false, true] {
      let total = 2 * hs + Float.pi * (outer ? Ro : R)
      let nc = Int(total / cw)
      let w = total / Float(nc)
      let lift = size * 0.009
      for c in 0 ..< nc {
        let l0 = Float(c) * w + u * 0.01, l1 = Float(c + 1) * w - u * 0.01
        let a = curve(l0, outer: outer), b = curve(l1, outer: outer), mid = curve((l0 + l1) / 2, outer: outer)
        let order = Float(min(c, nc - 1 - c)) / Float(max(nc / 2, 1))
        wallCourse(c &+ (outer ? 500 : 0), length: L, bond: c % 2 == 0 ? 0 : 0.5, jitter: 0) { j, s0, s1 in
          guard f((s0 + s1) / 2) > order * 0.92 else { return }
          let i = (j &* 128 &+ c) &* 2 &+ (outer ? 1 : 0)
          let pa = a.p + a.n * lift, pb = b.p + b.n * lift
          let f0 = wallFrame(s0 + u * 0.012), f1 = wallFrame(s1 - u * 0.012)
          let q = [f0.at(pa.x, pa.y), f1.at(pa.x, pa.y), f1.at(pb.x, pb.y), f0.at(pb.x, pb.y)]
          var col = vary(brick, i, hue: 0.02, sat: 0.14, val: 0.16)
          if r(i, 3) < 0.1 { col = Self.tone(col, s: 1.1, v: 0.62) }
          wallTile(q, outward: f0.side * mid.n.x + Vec3(0, mid.n.y, 0), pillow: 0.3, CraftFinish(col, gloss: 0.12))
        }
      }
    }

    // Floor flags.
    for (i, s) in stations(every: u * 0.42) {
      let s1 = min(s + u * 0.42, len)
      guard s1 - s > u * 0.1 else { continue }
      let f0 = wallFrame(s + u * 0.01), f1 = wallFrame(s1 - u * 0.01)
      var x0 = -R + u * 0.02
      for n in 0 ..< 4 {
        let x1 = n == 3 ? R - u * 0.02 : -R + 2 * R * Float(n + 1) / 4 + u * 0.06 * rs(i &* 4 &+ n, 1)
        let col = vary(SIMD3(0.4, 0.38, 0.35), i &* 4 &+ n, hue: 0.02, sat: 0.2, val: 0.14)
        wallTile([f0.at(x0, u * 0.006), f1.at(x0, u * 0.006), f1.at(x1 - u * 0.02, u * 0.006),
                  f0.at(x1 - u * 0.02, u * 0.006)], outward: Self.worldUp, pillow: 0.25,
                 CraftFinish(col, gloss: 0.25, skin: .wet, amount: 0.3))
        x0 = x1
      }
    }

    // Voussoir rings with keystones, and the portals.
    func ring(_ s: Float, _ key: Int, lantern: Bool) {
      let half = u * 0.15, ri = R - u * 0.045, ro = Ro + u * 0.06
      let nv = 17
      for v in 0 ..< nv {
        let i = key &* 64 &+ v
        let isKey = v == nv / 2
        let th0 = Float.pi * (Float(v) + 0.04) / Float(nv), th1 = Float.pi * (Float(v) + 0.96) / Float(nv)
        let a0 = isKey ? ri - u * 0.04 : ri, a1 = isKey ? ro + u * 0.07 : ro
        let hh = isKey ? half + u * 0.04 : half
        let fa = wallFrame(s - hh), fb = wallFrame(s + hh)
        var c: [Vec3] = []
        for kk in 0 ..< 8 {
          let fr = kk & 1 == 0 ? fa : fb
          let rad = (kk >> 1) & 1 == 0 ? a0 : a1
          let th = (kk >> 2) & 1 == 0 ? th0 : th1
          c.append(fr.at(rad * cos(th), hs + rad * sin(th)))
        }
        let col = isKey ? stoneC : vary(Self.tone(brick, v: 0.88), i, hue: 0.02, sat: 0.12, val: 0.12)
        wallHex(c, pillow: 0.3, CraftFinish(col, gloss: 0.12))
      }
      // The springers: blocks up the straight walls.
      for sx in [Float(-1), 1] {
        for q in 0 ..< 3 {
          let y0 = hs * Float(q) / 3 + u * 0.01, y1 = hs * Float(q + 1) / 3 - u * 0.01
          let i = key &* 64 &+ 30 &+ q &* 2 &+ (sx > 0 ? 1 : 0)
          let x = sx > 0 ? (ri, ro) : (-ro, -ri)
          wallBlock(s - half, s + half, x: x, y: (max(y0, 0), y1), pillow: 0.3,
                    CraftFinish(vary(Self.tone(brick, v: 0.88), i, val: 0.12), gloss: 0.12))
        }
      }
      guard lantern else { return }
      let fr = wallFrame(s)
      let top = fr.at(0, hs + R - u * 0.08), body = top - Vec3(0, u * 0.36, 0)
      let iron = CraftFinish(SIMD3(0.12, 0.11, 0.1), gloss: 0.6)
      mesh.rod(top, body + Vec3(0, u * 0.08, 0), r0: u * 0.008, r1: u * 0.008, sides: 4, iron)
      mesh.lathe(base: body + Vec3(0, u * 0.08, 0), axis: Self.worldUp,
                 profile: [(u * 0.1, 0), (u * 0.105, u * 0.008), (u * 0.03, u * 0.07), (0, u * 0.08)], sides: 6) { _ in
        iron
      }
      mesh.sphere(body, u * 0.08, stretch: 1.3, rows: 5, sides: 8) { d in
        CraftFinish(SIMD3(1, 0.74 + 0.1 * d.y, 0.4), gloss: 0.3, glow: 1)
      }
      mesh.rod(body - Vec3(0, u * 0.1, 0), body - Vec3(0, u * 0.14, 0), r0: u * 0.04, r1: u * 0.005, sides: 6, iron)
    }
    for (j, s) in stations(every: u * 3, offset: u * 1.5) where s + u * 0.4 < len {
      ring(s, j &+ 1, lantern: f(s) > 0.95)
    }
    if includesStart, len > u * 0.4 { ring(u * 0.15, 0, lantern: false) }
    if includesEnd, len > u * 0.6 { ring(len - u * 0.15, 99_999, lantern: false) }
  }

  // MARK: Roman aqueduct

  /// Two tiers of round arches on piers (the upper ones half the span), voussoirs round every arch, imposts and a
  /// cornice between the tiers, and an open water channel along the top. Travertine tinted by the ink.
  func aqueduct() {
    let u = size, len = path.length, reach = u * 3
    let stone = wallStone(SIMD3(0.82, 0.74, 0.6), tint: 0.3)
    let water = SIMD3<Float>(0.24, 0.5, 0.6)
    let P1 = u * 1.6, pw1 = u * 0.42, T1 = u * 0.62, P2 = P1 / 2, pw2 = u * 0.2, T2 = u * 0.5
    let a1 = (P1 - pw1) / 2, a2 = (P2 - pw2) / 2, off = pw1 / 2
    func k(_ s: Float) -> Float { wallRise(s, reach) }
    func ys1(_ s: Float) -> Float { girth(at: s) * 1.25 }
    func top1(_ s: Float) -> Float { ys1(s) + a1 + u * 0.24 }
    func ys2(_ s: Float) -> Float { top1(s) + u * 0.4 }
    func top2(_ s: Float) -> Float { ys2(s) + a2 + u * 0.16 }
    let stoneF = { (s: Float, q: WP) in CraftFinish(stone * 0.9 * self.wallMottle(s, q.y), gloss: 0.08) }
    let arcs1 = wallArcs(0, len, step: u * 0.22, extra: wallArchArcs(pitch: P1, pier: pw1, offset: off))
    wallSweep(arcs1, profile: { s in
      let kk = k(s), b = (ys1(s) + self.wallArchLift(s, pitch: P1, pier: pw1, offset: off)) * kk, t = top1(s) * kk
      let c = u * 0.08 * kk, w = T1 / 2, o = w + u * 0.05
      return [WP(-w, b), WP(w, b), WP(w, t - c), WP(o, t - c), WP(o, t), WP(-o, t), WP(-o, t - c), WP(-w, t - c)]
    }, finish: { s, _, q in stoneF(s, q) })
    let arcs2 = wallArcs(0, len, step: u * 0.22, extra: wallArchArcs(pitch: P2, pier: pw2, offset: off, steps: 8))
    let wl = u * 0.08, cw = u * 0.22
    wallSweep(arcs2, profile: { s in
      let kk = k(s), b = (ys2(s) + self.wallArchLift(s, pitch: P2, pier: pw2, offset: off)) * kk, t = top2(s) * kk
      let w = T2 / 2, lip = t + cw * kk, floor = t + u * 0.05 * kk
      return [WP(-w, b), WP(w, b), WP(w, lip), WP(w - wl, lip), WP(w - wl, floor), WP(-w + wl, floor),
              WP(-w + wl, lip), WP(-w, lip)]
    }, finish: { s, _, q in stoneF(s, q) })
    wallSweep(wallArcs(0, len, step: u * 0.22), profile: { s in
      let kk = k(s), y0 = (top2(s) + u * 0.05) * kk, y1 = (top2(s) + u * 0.15) * kk, w = T2 / 2 - wl - u * 0.002
      return [WP(-w, y0), WP(w, y0), WP(w, y1), WP(-w, y1)]
    }, finish: { s, _, _ in
      CraftFinish(water * (0.94 + 0.06 * sin(s / u * 7)), gloss: 0.9, skin: .wet, amount: 1)
    })

    // Piers with footings and imposts, both tiers.
    for (j, s) in stations(every: P1) {
      let s1 = min(s + pw1, len)
      guard s1 - s > u * 0.05 else { continue }
      let kk = k(s), sp = ys1(s + pw1 / 2) * kk
      let col = vary(stone, j, val: 0.05)
      wallBlock(s - u * 0.06, s1 + u * 0.06, x: (-T1 / 2 - u * 0.07, T1 / 2 + u * 0.07), y: (-u * 0.02, u * 0.2 * kk),
                pillow: 0.2, skip: 1 << 2, CraftFinish(col * 0.9, gloss: 0.08))
      wallBlock(s, s1, x: (-T1 / 2, T1 / 2), y: (u * 0.18 * kk, sp - u * 0.07 * kk), pillow: 0.1, skip: 1 << 2,
                CraftFinish(col * 0.92, gloss: 0.08))
      wallBlock(s - u * 0.04, s1 + u * 0.04, x: (-T1 / 2 - u * 0.04, T1 / 2 + u * 0.04), y: (sp - u * 0.08 * kk, sp),
                pillow: 0.25, skip: 1 << 2, CraftFinish(col, gloss: 0.08))
      // Coursed blocks on the pier faces.
      let rows = max(1, Int((sp - u * 0.3) / (u * 0.2)))
      for sx in [Float(-1), 1] {
        for q in 0 ..< rows {
          let y0 = u * 0.2 * kk + (sp - u * 0.3 * kk) * Float(q) / Float(rows), y1 = u * 0.2 * kk + (sp - u * 0.3 * kk) * Float(q + 1) / Float(rows)
          let f0 = wallFrame(s + u * 0.01), f1 = wallFrame(s1 - u * 0.01), x = sx * (T1 / 2 + u * 0.006)
          wallTile([f0.at(x, y0 + u * 0.008), f1.at(x, y0 + u * 0.008), f1.at(x, y1 - u * 0.008), f0.at(x, y1 - u * 0.008)],
                   outward: f0.side * sx, pillow: 0.2,
                   CraftFinish(vary(stone, j &* 64 &+ q &* 2 &+ (sx > 0 ? 1 : 0), val: 0.1), gloss: 0.08))
        }
      }
    }
    for (j, s0) in stations(every: P2, offset: off - pw2 / 2) {
      let s1 = min(s0 + pw2, len)
      guard s1 - s0 > u * 0.04 else { continue }
      let kk = k(s0), base = top1(s0) * kk, sp = ys2(s0 + pw2 / 2) * kk
      let col = vary(stone, j &+ 500, val: 0.06)
      wallBlock(s0, s1, x: (-T2 / 2, T2 / 2), y: (base, sp - u * 0.05 * kk), pillow: 0.12, skip: 1 << 2,
                CraftFinish(col * 0.92, gloss: 0.08))
      wallBlock(s0 - u * 0.03, s1 + u * 0.03, x: (-T2 / 2 - u * 0.03, T2 / 2 + u * 0.03), y: (sp - u * 0.06 * kk, sp),
                pillow: 0.25, skip: 1 << 2, CraftFinish(col, gloss: 0.08))
    }

    // Voussoirs round every arch.
    for (j, c) in stations(every: P1, offset: off + P1 / 2) where c + a1 <= len && k(c) > 0.9 {
      wallVoussoirs(c: c, a: a1, depth: u * 0.2, spring: ys1(c), halfWidth: T1 / 2, count: 11, key: j, k: k(c),
                    stone: stone)
    }
    for (j, c) in stations(every: P2, offset: off + P2 / 2) where c + a2 <= len && k(c) > 0.9 {
      wallVoussoirs(c: c, a: a2, depth: u * 0.11, spring: ys2(c), halfWidth: T2 / 2, count: 7, key: j &+ 50_000,
                    k: k(c), stone: stone)
    }
  }

  // MARK: Stone arch bridge

  /// A bridge whose deck follows the stroke: round arches between piers with pointed cutwaters, voussoirs and a
  /// keystone on each arch, ashlar spandrels, a coped parapet with pilasters over the piers, and a cobbled deck.
  func stoneArchBridge() {
    let u = size, len = path.length
    let stone = wallStone(SIMD3(0.72, 0.66, 0.55), tint: 0.35)
    let P = u * 2, pw = u * 0.42, T = u * 0.95, a = (P - pw) / 2, pt = u * 0.12, ph = u * 0.34
    let ys = -(u * 0.28 + a), foot = ys - u * 0.85, off = pw / 2
    let ov = u * 0.03, cop = u * 0.06
    let w = T / 2
    wallSweep(wallArcs(0, len, step: u * 0.22, extra: wallArchArcs(pitch: P, pier: pw, offset: off)), profile: { s in
      let b = ys + self.wallArchLift(s, pitch: P, pier: pw, offset: off)
      let c0 = ph - cop
      return [WP(-w, b), WP(w, b), WP(w, c0), WP(w + ov, c0), WP(w + ov, ph), WP(w - pt - ov, ph), WP(w - pt - ov, c0),
              WP(w - pt, c0), WP(w - pt, 0), WP(-w + pt, 0), WP(-w + pt, c0), WP(-w + pt + ov, c0), WP(-w + pt + ov, ph),
              WP(-w - ov, ph), WP(-w - ov, c0), WP(-w, c0)]
    }, finish: { s, e, q in
      if e == 8 { return CraftFinish(SIMD3(0.28, 0.26, 0.24), gloss: 0.05) }
      let coping = q.y > ph - cop - 1e-4 && e != 1 && e != 15
      return CraftFinish((coping ? Self.mix(stone, Self.white, 0.15) : stone * 0.88) * self.wallMottle(s, q.y),
                         gloss: 0.08)
    })

    // Ashlar on the spandrels and parapets, clear of the arch rings.
    let ring = u * 0.24
    /// The top of the arch ring (or the springing line over a pier) at s.
    func extrados(_ s: Float) -> Float {
      let c = off + (((s - off) / P).rounded(.down) + 0.5) * P, d = abs(s - c), ro = a + ring
      return d < ro ? ys + (ro * ro - d * d).squareRoot() : ys
    }
    for sign in [Float(-1), 1] {
      wallAshlar(sign: sign, x: { _ in w + u * 0.006 }, y0: ys, courses: Int((ph - cop - ys) / (u * 0.2)), ch: u * 0.2,
                 L: u * 0.44, key: sign > 0 ? 0 : 9000, gap: u * 0.011, top: { _ in ph - cop },
                 keep: { s0, s1, y0, _ in
                   y0 >= max(extrados(s0), extrados((s0 + s1) / 2), extrados(s1))
                 }) { i in self.vary(stone, i, hue: 0.012, sat: 0.12, val: 0.1) }
    }

    // Piers with cutwaters, pilasters over them.
    for (j, s) in stations(every: P) {
      let s1 = min(s + pw, len)
      guard s1 - s > u * 0.05 else { continue }
      let col = vary(stone, j, val: 0.05)
      wallBlock(s, s1, x: (-w, w), y: (foot, ys + u * 0.01), pillow: 0.1, CraftFinish(col * 0.85, gloss: 0.08))
      let sm = (s + s1) / 2
      for sx in [Float(-1), 1] {
        let fa = wallFrame(s), fb = wallFrame(s1), fm = wallFrame(sm)
        let nose = sx * (w + u * 0.34)
        var c: [Vec3] = []
        for kk in 0 ..< 8 {
          let ix = kk & 1, iy = (kk >> 1) & 1, iz = (kk >> 2) & 1
          let y = iy == 0 ? foot : (iz == 0 ? ys - u * 0.1 : ys - u * 0.5)
          if iz == 0 {
            c.append((ix == 0 ? fa : fb).at(sx * w * 0.98, y))
          } else {
            c.append(fm.at((ix == 0 ? -1 : 1) * u * 0.02, nose, y))
          }
        }
        wallHex(c, pillow: 0.15, CraftFinish(col * 0.9, gloss: 0.08))
        wallBlock(s + u * 0.05, s1 - u * 0.05, x: sx > 0 ? (w, w + u * 0.06) : (-w - u * 0.06, -w),
                  y: (ys - u * 0.2, ph - cop), pillow: 0.15, CraftFinish(col, gloss: 0.08))
      }
    }

    // Voussoirs and keystones.
    for (j, c) in stations(every: P, offset: off + P / 2) where c + a <= len {
      wallVoussoirs(c: c, a: a, depth: ring, spring: ys, halfWidth: w, count: 13, key: j, stone: stone)
    }

    // The cobbled deck.
    let deckW = (w - pt) * 2, n = 6, cs = deckW / Float(n)
    for (i, s) in stations(every: u * 0.13) {
      let s1 = min(s + u * 0.13, len)
      guard s1 - s > u * 0.04 else { continue }
      let f0 = wallFrame(s + u * 0.01), f1 = wallFrame(s1 - u * 0.01)
      let shift = i % 2 == 0 ? 0 : cs / 2
      for q in 0 ... n {
        let x0 = max(-w + pt, -w + pt + Float(q) * cs - shift) + u * 0.01
        let x1 = min(w - pt, -w + pt + Float(q + 1) * cs - shift) - u * 0.01
        guard x1 - x0 > u * 0.03 else { continue }
        let id = i &* 8 &+ q
        let col = vary(SIMD3(0.5, 0.47, 0.42), id, hue: 0.03, sat: 0.25, val: 0.22)
        let y = u * 0.012
        wallTile([f0.at(x0, y), f1.at(x0, y), f1.at(x1, y), f0.at(x1, y)], outward: Self.worldUp, pillow: 0.7,
                 CraftFinish(col, gloss: 0.3, skin: .wet, amount: 0.35))
      }
    }
  }

  // MARK: Basalt columns

  /// Hexagonal basalt columns packed in a band, like the Giant's Causeway: heights stepping with pressure and a
  /// rolling field, some split by a joint, dark wet-ish stone with paler weathered tops and the odd puddle.
  func basaltColumns() {
    let u = size
    let rock = inkIsNeutral ? SIMD3<Float>(0.27, 0.27, 0.29) : Self.mix(SIMD3(0.27, 0.27, 0.29), ink * 0.7, 0.4)
    let rc = u * 0.22, dx = rc * 1.5, ds = rc * Float(3).squareRoot()
    let K = 3, phase = r(0, 77) * 6
    for kx in -K ... K {
      let x = Float(kx) * dx
      let offset = abs(kx) % 2 == 0 ? ds * 0.25 : ds * 0.75
      for (j, s) in stations(every: ds, offset: offset) {
        let i = j &* 16 &+ (kx + 8)
        if abs(kx) == K, r(i, 9) < 0.4 { continue }
        if abs(kx) == K - 1, r(i, 9) < 0.08 { continue }
        let field = 0.5 + 0.3 * sin(s / u * 0.9 + x / u * 0.8 + phase) + 0.12 * sin(s / u * 2.3 - x / u * 1.9) + 0.1 * rs(i, 1)
        let edge = 1 - 0.4 * pow(abs(x) / (Float(K) * dx), 2)
        let h = max(u * 0.12, girth(at: s) * (0.4 + 1.8 * field) * edge) * growth(s, reach: u * 2.5, floor: 0.08)
        let fr = wallFrame(s)
        let c = fr.at(x, -u * 0.25)
        let twist = rs(i, 2) * 0.12
        let radii = (0 ..< 6).map { q in rc * 0.96 * (1 + 0.05 * rs(i, 10 + q)) }
        func corner(_ q: Int, _ y: Float, _ shrink: Float = 1) -> Vec3 {
          let a = Float(q % 6) / 6 * 2 * .pi + twist
          return c + (fr.side * cos(a) + fr.fwd * sin(a)) * (radii[q % 6] * shrink) + Vec3(0, y, 0)
        }
        var col = vary(rock, i, hue: 0.02, sat: 0.2, val: 0.18)
        if r(i, 3) < 0.12 { col = Self.mix(col, SIMD3(0.46, 0.42, 0.3), 0.3) }
        let total = h + u * 0.25
        func prism(_ y0: Float, _ y1: Float, shrink: Float) {
          for q in 0 ..< 6 {
            let p = [corner(q, y0, shrink), corner(q + 1, y0, shrink), corner(q + 1, y1, shrink), corner(q, y1, shrink)]
            var n = simd_cross(p[1] - p[0], p[3] - p[0])
            let out = (p[0] + p[1]) / 2 - c
            if simd_dot(n, Vec3(out.x, 0, out.z)) < 0 { n = -n }
            let lowC = col * (0.5 + 0.5 * min(1, y0 / max(total, 1e-4))), highC = col * (0.5 + 0.5 * min(1, y1 / max(total, 1e-4)))
            let ids = [mesh.vert(p[0], n, CraftFinish(lowC, gloss: 0.45, skin: .wet, amount: 0.35)),
                       mesh.vert(p[1], n, CraftFinish(lowC, gloss: 0.45, skin: .wet, amount: 0.35)),
                       mesh.vert(p[2], n, CraftFinish(highC, gloss: 0.45, skin: .wet, amount: 0.35)),
                       mesh.vert(p[3], n, CraftFinish(highC, gloss: 0.45, skin: .wet, amount: 0.35))]
            mesh.quad(ids[0], ids[1], ids[2], ids[3])
          }
        }
        func top(_ y: Float, shrink: Float, dish: Float, puddle: Bool) {
          let topC = Self.mix(col * 1.25, SIMD3(0.42, 0.42, 0.42), 0.2)
          let ctr = mesh.vert(c + Vec3(0, y + dish, 0), Self.worldUp, CraftFinish(topC, gloss: 0.2, skin: .wet, amount: 0.15))
          let rim = (0 ... 6).map { q -> Int32 in
            let p = corner(q, y, shrink)
            let d = simd_normalize(p - c - Vec3(0, y, 0))
            return mesh.vert(p, Self.worldUp + d * (dish < 0 ? -0.1 : 0.18), CraftFinish(topC * 0.9, gloss: 0.2, skin: .wet, amount: 0.15))
          }
          for q in 0 ..< 6 { mesh.tri(ctr, rim[q], rim[q + 1]) }
          if puddle {
            let pc = mesh.vert(c + Vec3(0, y + dish * 0.3, 0), Self.worldUp, CraftFinish(SIMD3(0.42, 0.48, 0.55), gloss: 0.9, skin: .wet, amount: 1))
            let pr = (0 ... 6).map { q -> Int32 in
              let p = c + (corner(q, y, shrink) - c - Vec3(0, y, 0)) * 0.55 + Vec3(0, y + dish * 0.3, 0)
              return mesh.vert(p, Self.worldUp, CraftFinish(SIMD3(0.42, 0.48, 0.55), gloss: 0.9, skin: .wet, amount: 1))
            }
            for q in 0 ..< 6 { mesh.tri(pc, pr[q], pr[q + 1]) }
          }
        }
        let concave = r(i, 4) < 0.55
        let dish = (concave ? -1 : 1) * u * 0.018
        let puddle = concave && r(i, 5) < 0.12
        if r(i, 6) < 0.45, total > u * 0.6 {
          let yj = total * (0.45 + 0.3 * r(i, 7))
          prism(0, yj, shrink: 1)
          prism(yj + u * 0.012, total, shrink: 0.985)
          top(total, shrink: 0.985, dish: dish, puddle: puddle)
        } else {
          prism(0, total, shrink: 1)
          top(total, shrink: 1, dish: dish, puddle: puddle)
        }
      }
    }
  }
}
