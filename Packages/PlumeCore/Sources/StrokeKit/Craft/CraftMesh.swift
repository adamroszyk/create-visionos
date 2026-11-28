// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// The smooth-shaded mesh the procedural stroke brushes (`CraftBrush`) build: positions, normals, gamma colours and a
// per-vertex finish in texcoord0 (x = gloss: 0 matte ... 0.6 satin ... 1 metal; y = glow: 0 lit ... 1 emissive;
// z = skin: the kind in the whole part, its amount in the fraction, see `CraftSkin`), which the "Plume/Craft" shader
// reads. Triangles are oriented by their vertices' normals, so every primitive is
// front-facing outwards whatever order it lists its corners in (the `CastleBrushTests` winding rule).

import simd
import PlumeMath

/// A second material layered on a vertex's lit colour, so one brush can mix waxy petals, velvet moss, a beetle's
/// shell and a wet stone. The "Plume/Craft" shader reads it from texcoord0.z (`CraftFinish.skinCode`).
enum CraftSkin: Int, Sendable {
  case none = 0
  /// Light shines through from behind (leaves, petals, wings, jellyfish), with a soft wrap: thin living things.
  case translucent = 1
  /// A soft rim of light at grazing angles (moss, velvet petals, peach fuzz, a bee's coat).
  case velvet = 2
  /// Thin-film colour that shifts with the viewing angle (beetle shells, nacre, peacock eyes, dragonfly bodies).
  case iridescent = 3
  /// A clear wet coat: a tight white highlight and a reflection over a matte body (dew, wet pebbles, a snail).
  case wet = 4
}

/// How a vertex is shaded: gamma colour 0...1, gloss and glow 0...1, and a skin with its amount 0...1.
struct CraftFinish: Sendable {
  var color: SIMD3<Float>
  var gloss: Float = 0.2
  var glow: Float = 0
  var skin: CraftSkin = .none
  var amount: Float = 0

  init(_ color: SIMD3<Float>, gloss: Float = 0.2, glow: Float = 0, skin: CraftSkin = .none, amount: Float = 1) {
    self.color = color
    self.gloss = gloss
    self.glow = glow
    self.skin = skin
    self.amount = skin == .none ? 0 : amount
  }

  /// texcoord0.z: the skin in the whole part, its amount (0...1) scaled into the fraction.
  var skinCode: Float { skin == .none ? 0 : Float(skin.rawValue) + min(max(amount, 0), 1) * 0.998 }
}

/// One cross-section of a swept tube: centre, two unit axes spanning the section, radii along each.
struct CraftRing {
  var center: Vec3
  var u: Vec3
  var v: Vec3
  var radius: Float
  /// Radius along `v` relative to `radius` (1 = round, < 1 a flattened oval).
  var aspect: Float = 1
  /// Ribs round the section (a cactus, a fluted column): `ribs` ridges, valleys `ribDepth` of the radius deep.
  var ribs: Int = 0
  var ribDepth: Float = 0

  /// The section's radius at angle `a` (ribs included) and its slope d(radius)/da.
  func ribbed(_ a: Float) -> (k: Float, dk: Float) {
    guard ribs > 0, ribDepth > 0 else { return (1, 0) }
    let n = Float(ribs)
    return (1 - ribDepth * 0.5 * (1 - cos(n * a)), -ribDepth * 0.5 * n * sin(n * a))
  }
}

struct CraftMesh {
  var positions: [Vec3] = []
  var normals: [Vec3] = []
  var colors: [SIMD4<UInt8>] = []
  var finish: [Vec3] = []
  var tris: [Int32] = []
  /// No new primitives once this many vertices exist; the brush ends the stroke there.
  let vertexBudget: Int

  init(vertexBudget: Int = CraftMesh.defaultBudget) { self.vertexBudget = vertexBudget }

  static let defaultBudget = 48_000

  var isFull: Bool { positions.count >= vertexBudget }
  var vertexCount: Int { positions.count }

  // MARK: Vertices and triangles

  @discardableResult
  mutating func vert(_ p: Vec3, _ n: Vec3, _ f: CraftFinish) -> Int32 {
    positions.append(p)
    let l = simd_length(n)
    normals.append(l > 1e-12 ? n / l : Vec3(0, 1, 0))
    colors.append(Self.color32(f.color))
    finish.append(Vec3(f.gloss, f.glow, f.skinCode))
    return Int32(positions.count - 1)
  }

  /// A triangle facing the way its vertices' normals point; zero-area triangles are dropped.
  mutating func tri(_ a: Int32, _ b: Int32, _ c: Int32) {
    let pa = positions[Int(a)], pb = positions[Int(b)], pc = positions[Int(c)]
    let n = simd_cross(pb - pa, pc - pa)
    // Slivers are dropped: at this size rounding can flip the cross product when the corners are reordered.
    guard simd_length_squared(n) > 1e-16 else { return }
    let ref = normals[Int(a)] + normals[Int(b)] + normals[Int(c)]
    let d = simd_dot(n, ref)
    // Normals that cancel out give no facing to trust: leave the sliver out.
    guard abs(d) > simd_length(n) * 1e-4 else { return }
    if d > 0 { tris += [a, b, c] } else { tris += [a, c, b] }
  }

  mutating func quad(_ a: Int32, _ b: Int32, _ c: Int32, _ d: Int32) {
    tri(a, b, c)
    tri(a, c, d)
  }

  // MARK: Frames

  /// Two unit vectors perpendicular to `axis` and to each other.
  static func basis(_ axis: Vec3) -> (Vec3, Vec3) {
    let a = simd_normalize(axis)
    let helper = abs(a.y) < 0.92 ? Vec3(0, 1, 0) : Vec3(1, 0, 0)
    let e1 = simd_normalize(simd_cross(a, helper))
    return (e1, simd_cross(a, e1))
  }

  /// Rings along `points` with parallel-transported axes (no twist, no flips when the line turns upright).
  static func rings(_ points: [Vec3], radii: [Float], closed: Bool = false, up: Vec3? = nil) -> [CraftRing] {
    guard points.count >= 2 else { return [] }
    let n = points.count
    var tangents: [Vec3] = []
    for i in 0 ..< n {
      let a = closed ? points[(i - 1 + n) % n] : points[max(i - 1, 0)]
      let b = closed ? points[(i + 1) % n] : points[min(i + 1, n - 1)]
      let d = b - a
      tangents.append(simd_length(d) > 1e-9 ? simd_normalize(d) : (tangents.last ?? Vec3(0, 0, 1)))
    }
    var u: Vec3
    if let up, simd_length(up - tangents[0] * simd_dot(up, tangents[0])) > 1e-4 {
      u = simd_normalize(up - tangents[0] * simd_dot(up, tangents[0]))
    } else {
      u = basis(tangents[0]).0
    }
    var out: [CraftRing] = []
    for i in 0 ..< n {
      let t = tangents[i]
      let proj = u - t * simd_dot(u, t)
      u = simd_length(proj) > 1e-6 ? simd_normalize(proj) : basis(t).0
      out.append(CraftRing(center: points[i], u: u, v: simd_cross(t, u), radius: radii[min(i, radii.count - 1)]))
    }
    return out
  }

  // MARK: Tubes

  /// A tube through `rings`, smooth around and along. `finish(ring, around01)` shades each vertex. Open tubes get
  /// rounded caps when `caps` is on (a short dome of `capRings` rings past each end).
  mutating func tube(_ rings: [CraftRing], sides: Int, closed: Bool = false, caps: Bool = true,
                     capStart: Bool? = nil, capEnd: Bool? = nil, lead: CraftRing? = nil, trail: CraftRing? = nil,
                     finish: (Int, Float) -> CraftFinish) {
    guard rings.count >= 2, sides >= 3, !isFull else { return }
    let k = sides + 1  // a seam vertex so `around01` runs 0...1
    var starts: [Int32] = []
    for (i, r) in rings.enumerated() {
      // The radius slope tilts the normal along the tube (a cone's normal leans towards the narrow end).
      // `lead` and `trail` are the neighbours past each end (a chunk of a longer tube), so the end rings shade the
      // way they would in the whole tube.
      let prev = i == 0 ? (lead ?? rings[0]) : rings[i - 1]
      let next = i == rings.count - 1 ? (trail ?? rings[i]) : rings[i + 1]
      let axisVec = next.center - prev.center
      let axisLen = simd_length(axisVec)
      let t = axisLen > 1e-9 ? axisVec / axisLen : simd_cross(r.u, r.v)
      let slope = axisLen > 1e-9 ? (next.radius - prev.radius) / axisLen : 0
      starts.append(Int32(positions.count))
      for j in 0 ..< k {
        let a = Float(j) / Float(sides) * 2 * .pi
        let radial = r.u * cos(a) + r.v * (sin(a) * r.aspect)
        var nRadial = simd_normalize(r.u * cos(a) + r.v * (sin(a) / max(r.aspect, 0.05)))
        let (k, dk) = r.ribbed(a)
        if dk != 0 {
          // The ridge's flank tilts the normal round the section.
          let tangential = r.v * cos(a) - r.u * sin(a)
          nRadial = simd_normalize(nRadial - tangential * (dk / max(k, 0.05)))
        }
        vert(r.center + radial * (r.radius * k), nRadial - t * slope, finish(i, Float(j) / Float(sides)))
      }
    }
    let ringCount = closed ? rings.count : rings.count - 1
    for i in 0 ..< ringCount {
      let a = starts[i], b = starts[(i + 1) % rings.count]
      for j in 0 ..< sides {
        let j0 = Int32(j), j1 = Int32(j + 1)
        quad(a + j0, a + j1, b + j1, b + j0)
      }
    }
    if !closed {
      func capRing(_ r: CraftRing) -> CraftRing {
        var c = r
        c.radius *= 1 - r.ribDepth * 0.5
        c.ribs = 0
        return c
      }
      if capStart ?? caps { cap(capRing(rings[0]), away: rings[0].center - rings[1].center, sides: sides, finish: finish(0, 0)) }
      let m = rings.count - 1
      if capEnd ?? caps { cap(capRing(rings[m]), away: rings[m].center - rings[m - 1].center, sides: sides, finish: finish(m, 0)) }
    }
  }

  /// A low dome closing a tube end.
  mutating func cap(_ r: CraftRing, away: Vec3, sides: Int, finish f: CraftFinish) {
    guard r.radius > 1e-6, simd_length(away) > 1e-9 else { return }
    let t = simd_normalize(away)
    let steps = 2
    var prevRing: [Int32] = []
    for s in 0 ... steps {
      let phi = Float(s) / Float(steps + 1) * (.pi / 2)
      let rr = r.radius * cos(phi), h = r.radius * 0.6 * sin(phi)
      var ring: [Int32] = []
      for j in 0 ... sides {
        let a = Float(j) / Float(sides) * 2 * .pi
        let radial = r.u * cos(a) + r.v * (sin(a) * r.aspect)
        let n = radial * cos(phi) + t * sin(phi)
        ring.append(vert(r.center + radial * rr + t * h, n, f))
      }
      if !prevRing.isEmpty {
        for j in 0 ..< sides { quad(prevRing[j], prevRing[j + 1], ring[j + 1], ring[j]) }
      }
      prevRing = ring
    }
    let tip = vert(r.center + t * (r.radius * 0.6), t, f)
    for j in 0 ..< sides { tri(prevRing[j], prevRing[j + 1], tip) }
  }

  /// A tube along `points` with `radii` (one per point, or one for all).
  mutating func tube(_ points: [Vec3], radii: [Float], sides: Int, closed: Bool = false, caps: Bool = true,
                     capStart: Bool? = nil, capEnd: Bool? = nil, up: Vec3? = nil,
                     finish: (Int, Float) -> CraftFinish) {
    tube(Self.rings(points, radii: radii, closed: closed, up: up), sides: sides, closed: closed, caps: caps,
         capStart: capStart, capEnd: capEnd, finish: finish)
  }

  /// A straight rod from `a` to `b`, tapering from `r0` to `r1`.
  mutating func rod(_ a: Vec3, _ b: Vec3, r0: Float, r1: Float, sides: Int, caps: Bool = true, _ f: CraftFinish) {
    guard simd_distance(a, b) > 1e-6 else { return }
    tube([a, b], radii: [r0, r1], sides: sides, caps: caps) { _, _ in f }
  }

  // MARK: Round solids

  /// An ellipsoid: radius `r` across, `r * stretch` along `axis`.
  mutating func sphere(_ c: Vec3, _ r: Float, axis: Vec3 = Vec3(0, 1, 0), stretch: Float = 1, rows: Int = 6,
                       sides: Int = 10, finish: (Vec3) -> CraftFinish) {
    guard r > 1e-6, !isFull else { return }
    let a = simd_normalize(axis)
    let (e1, e2) = Self.basis(a)
    var prev: [Int32] = []
    for i in 0 ... rows {
      let phi = Float(i) / Float(rows) * .pi
      var ring: [Int32] = []
      let count = (i == 0 || i == rows) ? 1 : sides + 1
      for j in 0 ..< count {
        let th = Float(j) / Float(sides) * 2 * .pi
        let dir = a * cos(phi) + (e1 * cos(th) + e2 * sin(th)) * sin(phi)
        let p = c + (e1 * cos(th) + e2 * sin(th)) * (sin(phi) * r) + a * (cos(phi) * r * stretch)
        let n = a * (cos(phi) / max(stretch, 0.05)) + (e1 * cos(th) + e2 * sin(th)) * sin(phi)
        ring.append(vert(p, n, finish(dir)))
      }
      if !prev.isEmpty {
        if prev.count == 1 {
          for j in 0 ..< sides { tri(prev[0], ring[j], ring[j + 1]) }
        } else if ring.count == 1 {
          for j in 0 ..< sides { tri(prev[j], prev[j + 1], ring[0]) }
        } else {
          for j in 0 ..< sides { quad(prev[j], prev[j + 1], ring[j + 1], ring[j]) }
        }
      }
      prev = ring
    }
  }

  /// A surface of revolution round `axis` through `base`: `profile` lists (radius, height) from bottom to top, the
  /// outside on the right of the direction of travel (so a profile that runs out under a cap and back in over the
  /// top shades both sides correctly).
  mutating func lathe(base: Vec3, axis: Vec3, profile: [(r: Float, h: Float)], sides: Int, phase: Float = 0,
                      finish: (Int) -> CraftFinish) {
    guard profile.count >= 2, !isFull else { return }
    let a = simd_normalize(axis)
    let (e1, e2) = Self.basis(a)
    var prev: [Int32] = []
    for (i, pt) in profile.enumerated() {
      let p0 = profile[max(i - 1, 0)], p1 = profile[min(i + 1, profile.count - 1)]
      var dr = p1.r - p0.r, dh = p1.h - p0.h
      let l = (dr * dr + dh * dh).squareRoot()
      if l > 1e-9 { dr /= l; dh /= l }
      var ring: [Int32] = []
      for j in 0 ... sides {
        let th = phase + Float(j) / Float(sides) * 2 * .pi
        let radial = e1 * cos(th) + e2 * sin(th)
        ring.append(vert(base + radial * pt.r + a * pt.h, radial * dh - a * dr, finish(i)))
      }
      if !prev.isEmpty {
        for j in 0 ..< sides { quad(prev[j], prev[j + 1], ring[j + 1], ring[j]) }
      }
      prev = ring
    }
  }

  // MARK: Sheets and facets

  /// A parametric sheet `f(u, w)`, u and w in 0...1, smooth normals from finite differences. Two-sided sheets get a
  /// back copy whose normals face the other way (the craft material culls back faces), shaded by `back` if given.
  mutating func sheet(rows: Int, cols: Int, twoSided: Bool = true, _ f: (Float, Float) -> Vec3,
                      finish: (Float, Float) -> CraftFinish, back: ((Float, Float) -> CraftFinish)? = nil) {
    guard rows >= 1, cols >= 1, !isFull else { return }
    let w1 = cols + 1
    // Evaluate the sheet once per grid point; normals come from the grid's own differences.
    var grid = [Vec3](repeating: .zero, count: (rows + 1) * w1)
    for i in 0 ... rows {
      for j in 0 ... cols { grid[i * w1 + j] = f(Float(i) / Float(rows), Float(j) / Float(cols)) }
    }
    func at(_ i: Int, _ j: Int) -> Vec3 { grid[min(max(i, 0), rows) * w1 + min(max(j, 0), cols)] }
    var nrm = [Vec3](repeating: .zero, count: grid.count)
    for i in 0 ... rows {
      for j in 0 ... cols {
        nrm[i * w1 + j] = simd_cross(at(i + 1, j) - at(i - 1, j), at(i, j + 1) - at(i, j - 1))
      }
    }
    // Where the sheet pinches to a point (a blade's tip, a leaf's base) the normal is borrowed from just inside.
    for i in 0 ... rows {
      for j in 0 ... cols where simd_length_squared(nrm[i * w1 + j]) < 1e-24 {
        for k in 1 ... 4 {
          let ii = min(max(i + (i * 2 > rows ? -k : k), 0), rows), jj = min(max(j + (j * 2 > cols ? -k : k), 0), cols)
          let n = nrm[ii * w1 + jj]
          if simd_length_squared(n) >= 1e-24 { nrm[i * w1 + j] = n; break }
        }
      }
    }
    positions.reserveCapacity(positions.count + grid.count * (twoSided ? 2 : 1))
    for side in (twoSided ? [Float(1), -1] : [1]) {
      let base = Int32(positions.count)
      for i in 0 ... rows {
        for j in 0 ... cols {
          let u = Float(i) / Float(rows), w = Float(j) / Float(cols)
          let shade: CraftFinish
          if side < 0, let back { shade = back(u, w) } else { shade = finish(u, w) }
          vert(grid[i * w1 + j], nrm[i * w1 + j] * side, shade)
        }
      }
      for i in 0 ..< rows {
        for j in 0 ..< cols {
          let a = base + Int32(i * w1 + j)
          let d = base + Int32((i + 1) * w1 + j)
          quad(a, a + 1, d + 1, d)
        }
      }
    }
  }

  /// A flat convex polygon facing `outward` (flat-shaded: its own vertices).
  mutating func facet(_ points: [Vec3], outward: Vec3, _ f: CraftFinish) {
    guard points.count >= 3, !isFull else { return }
    var n = Vec3.zero
    for i in 1 ..< points.count - 1 { n += simd_cross(points[i] - points[0], points[i + 1] - points[0]) }
    guard simd_length(n) > 1e-12 else { return }
    if simd_dot(n, outward) < 0 { n = -n }
    let ids = points.map { vert($0, n, f) }
    for i in 1 ..< ids.count - 1 { tri(ids[0], ids[i], ids[i + 1]) }
  }

  // MARK: Output

  /// Appends `other` (its triangles re-indexed).
  mutating func append(_ other: CraftMesh) {
    let base = Int32(positions.count)
    positions += other.positions
    normals += other.normals
    colors += other.colors
    finish += other.finish
    tris += other.tris.map { $0 + base }
  }

  static func color32(_ c: SIMD3<Float>) -> SIMD4<UInt8> {
    let q = simd_clamp(c, SIMD3(repeating: 0), SIMD3(repeating: 1)) * 255
    return SIMD4(UInt8(q.x.rounded()), UInt8(q.y.rounded()), UInt8(q.z.rounded()), 255)
  }

  func write(to pool: inout GeometryPool) {
    pool.numVerts = 0
    pool.numVerts = positions.count
    pool.vertices = positions
    if pool.layout.useNormals { pool.normals = normals }
    if pool.layout.useColors { pool.colors = colors }
    pool.texcoord0 = finish.map { Vec4($0.x, $0.y, $0.z, 0) }
    pool.tris = tris
  }
}
