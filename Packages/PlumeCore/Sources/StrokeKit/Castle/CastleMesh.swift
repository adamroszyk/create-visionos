// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// A tiny low-poly mesh kit for the Castle brushes: flat-shaded faces, boxes, prisms, cones and arched walls, each
// face with its own vertices so the lighting reads faceted, like the kitbash packs the pieces are modelled on.
//
// Canvas space (Unity left-handed, +Y up, decimeters). A triangle (a, b, c) faces the way cross(b - a, c - a)
// points, which is Unity's clockwise-front rule; `CastleBrushTests` checks it against TubeBrush.

import simd
import PlumeMath

struct CastleMesh {
  static let up = Vec3(0, 1, 0)

  var positions: [Vec3] = []
  var normals: [Vec3] = []
  var colors: [SIMD4<UInt8>] = []
  var tris: [Int32] = []
  /// No new faces once this many vertices exist (Tilt Brush strokes stay under 0xffff vertices).
  let vertexBudget: Int
  /// Per-face brightness jitter, seeded so a stroke always rebuilds the same.
  let rng: StatelessRng
  private var faceSalt: Int32 = 0

  init(seed: Int32, vertexBudget: Int = 60_000) {
    rng = StatelessRng(seed: seed)
    self.vertexBudget = vertexBudget
  }

  var isFull: Bool { positions.count >= vertexBudget }

  // MARK: Faces

  /// A planar convex polygon. Its normal is turned to agree with `outward` when one is given; `jitter` varies the
  /// face's brightness by up to that fraction (keep 0 on faces that can coincide with another face).
  mutating func face(_ points: [Vec3], _ color: SIMD3<Float>, outward: Vec3? = nil, jitter: Float = 0.05) {
    guard points.count >= 3, !isFull else { return }
    var n = Vec3.zero
    for i in 1 ..< points.count - 1 { n += simd_cross(points[i] - points[0], points[i + 1] - points[0]) }
    let len = simd_length(n)
    guard len > 1e-12 else { return }
    n /= len
    var pts = points
    if let o = outward, simd_dot(n, o) < 0 { pts.reverse(); n = -n }
    faceSalt &+= 1
    let k = jitter > 0 ? 1 + (rng.in01(faceSalt) * 2 - 1) * jitter : 1
    var c = Self.color32(color * k)
    c.w = Self.emissiveAlpha(color)
    let base = Int32(positions.count)
    for p in pts {
      positions.append(p)
      normals.append(n)
      colors.append(c)
    }
    for i in 1 ..< pts.count - 1 {
      // A slightly non-convex outline makes fan triangles that face backwards: the single-sided material culls
      // them anyway, so leave them out rather than store a normal that disagrees with their winding.
      if pts.count > 3, simd_dot(simd_cross(pts[i] - pts[0], pts[i + 1] - pts[0]), n) < 0 { continue }
      tris += [base, base + Int32(i), base + Int32(i) + 1]
    }
  }

  /// A face visible from both sides (flags, cloth). Quads are split in two, since cloth is rarely flat.
  mutating func doubleFace(_ points: [Vec3], _ color: SIMD3<Float>, jitter: Float = 0) {
    if points.count == 4 {
      doubleFace([points[0], points[1], points[2]], color, jitter: jitter)
      doubleFace([points[0], points[2], points[3]], color, jitter: jitter)
      return
    }
    face(points, color, jitter: jitter)
    face(points.reversed(), color * 0.9, jitter: jitter)
  }

  /// Six faces of a convex hexahedron given as bottom (b0...b3) and top (t0...t3) rings in the same winding.
  mutating func hexahedron(bottom b: [Vec3], top t: [Vec3], _ color: SIMD3<Float>, bottomFace: Bool = false,
                           topColor: SIMD3<Float>? = nil, jitter: Float = 0.05) {
    let center = (b + t).reduce(.zero, +) / 8
    func f(_ p: [Vec3], _ c: SIMD3<Float>, _ j: Float = jitter) {
      let fc = p.reduce(.zero, +) / Float(p.count)
      face(p, c, outward: fc - center, jitter: j)
    }
    for i in 0 ..< 4 {
      let j = (i + 1) % 4
      f([b[i], b[j], t[j], t[i]], color)
    }
    f(t, topColor ?? color, 0)
    if bottomFace { f(b, color * 0.8, 0) }
  }

  /// An oriented box: `center` with half extents along the (orthonormal) `right`, `up`, `forward` axes.
  mutating func box(center c: Vec3, right r: Vec3, up u: Vec3 = CastleMesh.up, forward f: Vec3, half h: Vec3,
                    _ color: SIMD3<Float>, topColor: SIMD3<Float>? = nil, bottomFace: Bool = false,
                    jitter: Float = 0.05) {
    let R = r * h.x, U = u * h.y, F = f * h.z
    let b = [c - R - U - F, c + R - U - F, c + R - U + F, c - R - U + F]
    let t = [c - R + U - F, c + R + U - F, c + R + U + F, c - R + U + F]
    hexahedron(bottom: b, top: t, color, bottomFace: bottomFace, topColor: topColor, jitter: jitter)
  }

  /// A box standing on `base` (bottom centre), `height` tall, yawed so its depth runs along `forward`.
  mutating func block(base: Vec3, forward: Vec3, width: Float, depth: Float, height: Float, _ color: SIMD3<Float>,
                      topColor: SIMD3<Float>? = nil, bottomFace: Bool = false, jitter: Float = 0.05) {
    let f = Self.horizontal(forward)
    let r = Self.right(of: f)
    box(center: base + Self.up * (height / 2), right: r, forward: f, half: Vec3(width / 2, height / 2, depth / 2),
        color, topColor: topColor, bottomFace: bottomFace, jitter: jitter)
  }

  /// A vertical n-sided frustum from radius `r0` at `base` to `r1` at `base + height`. `phase` turns the ring.
  mutating func prism(base: Vec3, r0: Float, r1: Float, height: Float, sides n: Int, phase: Float = 0,
                      _ color: SIMD3<Float>, topCap: Bool = true, bottomCap: Bool = false,
                      capColor: SIMD3<Float>? = nil, jitter: Float = 0.05) {
    let lo = Self.ring(base, r0, n, phase)
    let hi = Self.ring(base + Self.up * height, r1, n, phase)
    let axisMid = base + Self.up * (height / 2)
    for i in 0 ..< n {
      let j = (i + 1) % n
      let quad = r1 > 1e-6 ? [lo[i], lo[j], hi[j], hi[i]] : [lo[i], lo[j], hi[i]]
      let fc = quad.reduce(.zero, +) / Float(quad.count)
      var out = fc - axisMid
      out.y = 0
      face(quad, color, outward: out, jitter: jitter)
    }
    if topCap && r1 > 1e-6 { face(hi, capColor ?? color, outward: Self.up, jitter: 0) }
    if bottomCap && r0 > 1e-6 { face(lo, (capColor ?? color) * 0.8, outward: -Self.up, jitter: 0) }
  }

  /// A cone (pointed roof) on `base`; `n` = 4 with phase pi/4 is a square pyramid.
  mutating func cone(base: Vec3, radius: Float, height: Float, sides n: Int, phase: Float = 0, _ color: SIMD3<Float>,
                     bottomCap: Bool = true, jitter: Float = 0.06) {
    prism(base: base, r0: radius, r1: 0, height: height, sides: n, phase: phase, color, topCap: false,
          bottomCap: bottomCap, jitter: jitter)
  }

  /// A wall section from `a` along horizontal `dir` for `length`, `thickness` deep, whose top runs from `topA` to
  /// `topB` above a.y, with a round-headed opening of `openWidth` centred in it (none when 0). The opening's sides
  /// are `spring` tall before the half-circle starts.
  mutating func archedWall(from a: Vec3, dir: Vec3, length L: Float, thickness T: Float, topA: Float, topB: Float,
                           openWidth w: Float, spring: Float, _ color: SIMD3<Float>, segments k: Int = 6) {
    let d = Self.horizontal(dir)
    let s = Self.right(of: d)
    let ht = T / 2
    func top(_ u: Float) -> Float { topA + (topB - topA) * (u / L) }
    func p(_ u: Float, _ v: Float, _ w: Float) -> Vec3 { a + d * u + Self.up * v + s * w }
    guard w > 1e-4 else {
      // Solid: a sloped-top box.
      hexahedron(bottom: [p(0, 0, -ht), p(L, 0, -ht), p(L, 0, ht), p(0, 0, ht)],
                 top: [p(0, topA, -ht), p(L, topB, -ht), p(L, topB, ht), p(0, topA, ht)], color)
      return
    }
    let c = L / 2, r = w / 2
    // The arch curve, left to right.
    var curve: [(u: Float, v: Float)] = []
    for i in 0 ... k {
      let ang = Float.pi * (1 - Float(i) / Float(k))
      curve.append((c + r * cos(ang), spring + r * sin(ang)))
    }
    for side: Float in [-1, 1] {
      let ws = side * ht
      let out = s * side
      // Solid columns either side of the opening, full height.
      face([p(0, 0, ws), p(c - r, 0, ws), p(c - r, top(c - r), ws), p(0, topA, ws)], color, outward: out)
      face([p(c + r, 0, ws), p(L, 0, ws), p(L, topB, ws), p(c + r, top(c + r), ws)], color, outward: out)
      // Above the arch: one strip per curve segment.
      for i in 0 ..< k {
        let (u0, v0) = curve[i], (u1, v1) = curve[i + 1]
        face([p(u0, v0, ws), p(u1, v1, ws), p(u1, top(u1), ws), p(u0, top(u0), ws)], color, outward: out, jitter: 0)
      }
    }
    // Jambs and the soffit inside the opening.
    face([p(c - r, 0, -ht), p(c - r, 0, ht), p(c - r, spring, ht), p(c - r, spring, -ht)], color * 0.85, outward: d)
    face([p(c + r, 0, -ht), p(c + r, 0, ht), p(c + r, spring, ht), p(c + r, spring, -ht)], color * 0.85, outward: -d)
    for i in 0 ..< k {
      let (u0, v0) = curve[i], (u1, v1) = curve[i + 1]
      let mid = p((u0 + u1) / 2, (v0 + v1) / 2, 0)
      face([p(u0, v0, -ht), p(u1, v1, -ht), p(u1, v1, ht), p(u0, v0, ht)], color * 0.8,
           outward: p(c, spring, 0) - mid, jitter: 0)
    }
    // Ends and top.
    face([p(0, 0, -ht), p(0, 0, ht), p(0, topA, ht), p(0, topA, -ht)], color, outward: -d)
    face([p(L, 0, -ht), p(L, 0, ht), p(L, topB, ht), p(L, topB, -ht)], color, outward: d)
    face([p(0, topA, -ht), p(L, topB, -ht), p(L, topB, ht), p(0, topA, ht)], color, outward: Self.up, jitter: 0)
  }

  /// The round-headed outline of an opening (for doors and portcullises), bottom-left first.
  static func archOutline(center bottom: Vec3, right: Vec3, width w: Float, spring: Float, segments k: Int = 6) -> [Vec3] {
    let r = w / 2
    var pts = [bottom - right * r]
    for i in 0 ... k {
      let ang = Float.pi * (1 - Float(i) / Float(k))
      pts.append(bottom + right * (r * cos(ang)) + up * (spring + r * sin(ang)))
    }
    pts.append(bottom + right * r)
    return pts
  }

  // MARK: Helpers

  static func ring(_ c: Vec3, _ r: Float, _ n: Int, _ phase: Float) -> [Vec3] {
    (0 ..< n).map { i in
      let a = phase + 2 * Float.pi * Float(i) / Float(n)
      return c + Vec3(r * cos(a), 0, r * sin(a))
    }
  }

  /// `v` flattened onto the ground plane and normalized (+Z when it has no horizontal part).
  static func horizontal(_ v: Vec3) -> Vec3 {
    let h = Vec3(v.x, 0, v.z)
    let l = simd_length(h)
    return l > 1e-6 ? h / l : Vec3(0, 0, 1)
  }

  /// The horizontal unit vector to the right of horizontal `forward` (Unity: +X when forward is +Z).
  static func right(of f: Vec3) -> Vec3 { Vec3(f.z, 0, -f.x) }

  /// The vertex alpha that marks a face as lit from inside ("Plume/Kit" glows `1 - alpha` as the scene light dims):
  /// window panes (`CastleBuilder.Tone.window`) and lamp, lantern and fire colours (bright warm yellows); 255 for
  /// everything else.
  static func emissiveAlpha(_ c: SIMD3<Float>) -> UInt8 {
    if simd_distance(c, CastleBuilder.Tone.window) < 0.02 { return 0 }
    for g in glowColors where simd_distance(c, g) < 0.012 { return 0 }
    return 255
  }

  /// The themes' lamp, lantern, lit-window and lava colours (exact values from their tone tables).
  static let glowColors: [SIMD3<Float>] = [
    SIMD3(1.0, 0.84, 0.45), SIMD3(1.0, 0.86, 0.5), SIMD3(1.0, 0.84, 0.42), SIMD3(1.0, 0.84, 0.48),
    SIMD3(1.0, 0.93, 0.58), SIMD3(1.0, 0.83, 0.42), SIMD3(1.0, 0.80, 0.26),
  ]

  static func color32(_ c: SIMD3<Float>) -> SIMD4<UInt8> {
    unityColor32(SIMD4(c.x, c.y, c.z, 1))
  }

  /// How much taller a piece stands for a hand that rose `rise` (canvas units) above the stroke's start: a small
  /// dead zone for wobble, then 2.5 modules of rise per extra height, from 0.4x (hand lowered) to 4x.
  static func liftScale(rise: Float, module u: Float) -> Float {
    let dead = 0.4 * u
    let r = abs(rise) <= dead ? 0 : rise - (rise > 0 ? dead : -dead)
    return max(0.4, min(4, 1 + r / (2.5 * u)))
  }

  /// Stretches the mesh upwards from `ground` by the height scale of the nearest point of `path` (canvas, flat),
  /// where `rise[i]` is how far the hand rose at `path[i]`: trees, houses and walls grow taller where you lifted
  /// your hand. The scale is smoothed along the stroke so neighbouring items change gently.
  mutating func stretchUp(ground: Float, along path: [Vec3], rise: [Float], module u: Float) {
    guard path.count == rise.count, !path.isEmpty, !positions.isEmpty else { return }
    // Samples about half a module apart, each with the stroke's smoothed scale there.
    var samples: [(p: SIMD2<Float>, k: Float)] = []
    var last = SIMD2<Float>(.infinity, .infinity)
    for i in path.indices {
      let p = SIMD2(path[i].x, path[i].z)
      guard simd_distance(p, last) >= 0.5 * u || i == path.count - 1 else { continue }
      let lo = max(0, i - 4), hi = min(path.count - 1, i + 4)
      let mean = rise[lo ... hi].reduce(0, +) / Float(hi - lo + 1)
      samples.append((p, Self.liftScale(rise: mean, module: u)))
      last = p
    }
    guard samples.contains(where: { abs($0.k - 1) > 1e-3 }) else { return }
    for i in positions.indices {
      let h = positions[i].y - ground
      guard h > 0 else { continue }
      let q = SIMD2(positions[i].x, positions[i].z)
      var best = Float.infinity, k: Float = 1
      for s in samples {
        let d = simd_distance_squared(q, s.p)
        if d < best { best = d; k = s.k }
      }
      // The body (walls, storeys, trunks) stretches fully; what sits above it (roofs, merlons, crowns) rides up and
      // grows only a little, so a taller house gains storeys instead of a giant roof.
      let cap = 2.2 * u
      let top = 1 + (k - 1) * 0.35
      positions[i].y = ground + (h <= cap ? h * k : cap * k + (h - cap) * top)
      // Faces tilt when stretched: keep lighting plausible by squashing the normal's vertical part the inverse way.
      let n = normals[i]
      let ky = h <= cap ? k : top
      normals[i] = simd_normalize(SIMD3(n.x * ky, n.y, n.z * ky))
    }
  }

  /// Contact shading, a cheap stand-in for ambient occlusion: vertices darken towards the ground the piece stands
  /// on (`ground`, canvas y), faces turned down darken, faces turned up catch a little sky. It is what makes a piece
  /// look planted on the table instead of pasted on it. Deterministic, so reloads stay exact.
  mutating func shadeContact(ground: Float, module u: Float) {
    let lo = -0.15 * u, hi = 1.6 * u
    for i in colors.indices {
      let h = positions[i].y - ground
      let t = max(0, min(1, (h - lo) / (hi - lo)))
      let s = t * t * (3 - 2 * t)
      let ny = normals[i].y
      var k: Float = 0.58 + 0.42 * s
      k *= ny < 0 ? 1 + 0.25 * ny : 1 + 0.07 * ny
      let c = colors[i]
      colors[i] = SIMD4(UInt8(min(255, Float(c.x) * k)), UInt8(min(255, Float(c.y) * k)),
                        UInt8(min(255, Float(c.z) * k)), c.w)
    }
  }

  /// Writes the mesh into `pool` (replacing what was there).
  func write(to pool: inout GeometryPool) {
    pool.numVerts = 0
    pool.numVerts = positions.count
    pool.vertices = positions
    if pool.layout.useNormals { pool.normals = normals }
    if pool.layout.useColors { pool.colors = colors }
    pool.tris = tris
  }
}
