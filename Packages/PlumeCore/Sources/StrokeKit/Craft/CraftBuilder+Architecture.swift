// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// The Architecture page: buildings and built things that stand upright in world up along the stroke's flattened
// direction (the stroke is the base line, or the path you walk along under gates, pergolas and glass). Colonnade,
// Gothic Tracery, Torii Gates, Pagoda Eaves, Greenhouse, Pergola, Canal Houses, Skyline, Lattice Tower, Stone
// Lanterns. Each element is anchored at a station and rises into place near the tip; blocks that run along the stroke
// (entablature, steps, beams) belong to the station they sit over, so chunks never need their neighbours.

import simd
import PlumeMath

/// An upright frame at a station: `x` forward along the stroke (flattened), `y` world up, `z` across to the side.
private struct ArchSite {
  var o: Vec3
  var f: Vec3
  var u: Vec3
  var s: Vec3

  func at(_ x: Float, _ y: Float, _ z: Float) -> Vec3 { o + f * x + u * y + s * z }
}

extension CraftBuilder {
  // MARK: Shared blocks

  private func archSite(_ smp: CraftPath.Sample) -> ArchSite {
    let fwd = CraftMesh.horizontal(smp.t, fallback: smp.b)
    return ArchSite(o: smp.p, f: fwd, u: Self.worldUp, s: simd_cross(fwd, Self.worldUp))
  }

  /// How far an element at `s` has risen into place (small near the moving tip, whole behind it).
  private func archRise(_ s: Float, reach: Float = 2) -> Float { growth(s, reach: size * reach, floor: 0.12) }

  /// A flat-faced box: centre `c`, unit axes `ex`, `ey`, `ez`, half extents `hx`, `hy`, `hz`. `top` shades the +ey face.
  private func archBox(_ c: Vec3, _ ex: Vec3, _ ey: Vec3, _ ez: Vec3, _ hx: Float, _ hy: Float, _ hz: Float,
                       _ f: CraftFinish, top: CraftFinish? = nil) {
    guard hx > 1e-6, hy > 1e-6, hz > 1e-6, !mesh.isFull else { return }
    let ax = [ex * hx, ey * hy, ez * hz]
    for k in 0 ..< 3 {
      let a = ax[k], b = ax[(k + 1) % 3], d = ax[(k + 2) % 3]
      for sgn in [Float(1), -1] {
        let o = c + a * sgn
        let shade = (k == 1 && sgn > 0) ? (top ?? f) : f
        mesh.facet([o - b - d, o + b - d, o + b + d, o - b + d], outward: a * sgn, shade)
      }
    }
  }

  /// A box in a site's frame: centre (x, y, z), half extents along forward, up and side.
  private func archBox(_ st: ArchSite, _ x: Float, _ y: Float, _ z: Float, _ hx: Float, _ hy: Float, _ hz: Float,
                       _ f: CraftFinish, top: CraftFinish? = nil) {
    archBox(st.at(x, y, z), st.f, st.u, st.s, hx, hy, hz, f, top: top)
  }

  /// A beam of rectangular section (`w` across, `h` towards `up`) swept along `pts`: crisp faces, smooth along.
  private func archSweep(_ pts: [Vec3], up: Vec3, w: Float, h: Float, _ f: CraftFinish) {
    let n = pts.count
    guard n >= 2, !mesh.isFull else { return }
    var ys: [Vec3] = [], zs: [Vec3] = [], ts: [Vec3] = []
    for i in 0 ..< n {
      let d = pts[min(i + 1, n - 1)] - pts[max(i - 1, 0)]
      let t = simd_length(d) > 1e-9 ? simd_normalize(d) : Vec3(1, 0, 0)
      let ey = CraftPath.perpendicular(up, to: t) ?? CraftMesh.basis(t).0
      ts.append(t); ys.append(ey); zs.append(simd_cross(t, ey))
    }
    // Corners (z sign, y sign) round the section; face k runs from corner k to k + 1.
    let corners: [(Float, Float)] = [(1, 1), (-1, 1), (-1, -1), (1, -1)]
    func corner(_ i: Int, _ k: Int) -> Vec3 {
      pts[i] + zs[i] * (corners[k].0 * w * 0.5) + ys[i] * (corners[k].1 * h * 0.5)
    }
    for k in 0 ..< 4 {
      var prev: (Int32, Int32)?
      for i in 0 ..< n {
        let nrm: Vec3
        switch k {
        case 0: nrm = ys[i]
        case 1: nrm = -zs[i]
        case 2: nrm = -ys[i]
        default: nrm = zs[i]
        }
        let a = mesh.vert(corner(i, k), nrm, f), b = mesh.vert(corner(i, (k + 1) % 4), nrm, f)
        if let p = prev { mesh.quad(p.0, p.1, b, a) }
        prev = (a, b)
      }
    }
    mesh.facet((0 ..< 4).map { corner(0, $0) }, outward: -ts[0], f)
    mesh.facet((0 ..< 4).map { corner(n - 1, $0) }, outward: ts[n - 1], f)
  }

  /// A slab: `outline` (x, y) in the plane of `ex`, `ey` at `o`, star-shaped about `center`, `depth` thick along `ez`.
  private func archSlab(_ outline: [SIMD2<Float>], center: SIMD2<Float>, o: Vec3, ex: Vec3, ey: Vec3, ez: Vec3,
                        depth: Float, face: CraftFinish, edge: CraftFinish) {
    guard outline.count >= 3, !mesh.isFull else { return }
    func p(_ q: SIMD2<Float>, _ z: Float) -> Vec3 { o + ex * q.x + ey * q.y + ez * z }
    for sgn in [Float(1), -1] {
      let z = depth * 0.5 * sgn, nrm = ez * sgn
      let c = mesh.vert(p(center, z), nrm, face)
      let ids = outline.map { mesh.vert(p($0, z), nrm, face) }
      for k in ids.indices { mesh.tri(c, ids[k], ids[(k + 1) % ids.count]) }
    }
    for k in outline.indices {
      let a = outline[k], b = outline[(k + 1) % outline.count]
      let e = b - a
      guard simd_length(e) > 1e-7 else { continue }
      var n2 = SIMD2<Float>(e.y, -e.x)
      if simd_dot(n2, (a + b) * 0.5 - center) < 0 { n2 = -n2 }
      mesh.facet([p(a, -depth * 0.5), p(b, -depth * 0.5), p(b, depth * 0.5), p(a, depth * 0.5)],
                 outward: ex * n2.x + ey * n2.y, edge)
    }
  }

  /// A flat quad facing `out`: centre `c`, half extents along `ex` and `ey`.
  private func archPane(_ c: Vec3, _ ex: Vec3, _ ey: Vec3, _ hx: Float, _ hy: Float, out: Vec3, _ f: CraftFinish) {
    guard hx > 1e-6, hy > 1e-6 else { return }
    mesh.facet([c - ex * hx - ey * hy, c + ex * hx - ey * hy, c + ex * hx + ey * hy, c - ex * hx + ey * hy],
               outward: out, f)
  }

  /// A pointed (equilateral) arch from (x0, 0) through its apex to (x1, 0), `n` points a side.
  private static func archPointed(_ x0: Float, _ x1: Float, _ n: Int) -> [SIMD2<Float>] {
    let w = x1 - x0
    var out: [SIMD2<Float>] = []
    for k in 0 ... n {
      let a = Float(k) / Float(n) * (.pi / 3)
      out.append(SIMD2(x1 - w * cos(a), w * sin(a)))
    }
    for k in stride(from: n - 1, through: 0, by: -1) {
      let a = Float(k) / Float(n) * (.pi / 3)
      out.append(SIMD2(x0 + w * cos(a), w * sin(a)))
    }
    return out
  }

  /// Half the width of the pointed arch over [x0, x1] at height `y` above its springing.
  private static func archPointedHalf(_ x0: Float, _ x1: Float, _ y: Float) -> Float {
    let w = x1 - x0
    return max(0, x0 + (max(w * w - y * y, 0)).squareRoot() - (x0 + x1) * 0.5)
  }

  // MARK: Colonnade

  func colonnade() {
    let gap = size * 1.05
    for (i, s) in stations(every: gap, offset: size * 0.45) {
      let smp = path.at(s)
      let st = archSite(smp)
      let rise = archRise(s)
      let u = girth(smp) * rise
      let half = gap * 0.5 * rise
      let stone = vary(ink, i, hue: 0.008, sat: 0.12, val: 0.05)
      let f = CraftFinish(stone, gloss: 0.32)
      let shade = CraftFinish(Self.tone(stone, v: 0.84), gloss: 0.28)
      // Crepidoma: two steps under the row, each column's own stretch of them.
      archBox(st, 0, 0.045 * u, 0, half, 0.045 * u, 0.44 * u, shade)
      archBox(st, 0, 0.135 * u, 0, half, 0.045 * u, 0.36 * u, f)
      // Plinth and a round base.
      archBox(st, 0, 0.21 * u, 0, 0.2 * u, 0.03 * u, 0.2 * u, f)
      mesh.lathe(base: smp.p, axis: st.u, profile: [(0.185 * u, 0.24 * u), (0.2 * u, 0.26 * u), (0.185 * u, 0.29 * u),
                                                    (0.16 * u, 0.3 * u)], sides: 14) { _ in f }
      // Fluted shaft with entasis.
      let rings = (0 ... 4).map { k -> CraftRing in
        let t = Float(k) / 4
        let R = 0.152 * u * (1 - 0.17 * t * t + 0.04 * sin(.pi * t))
        return CraftRing(center: st.at(0, (0.3 + 1.66 * t) * u, 0), u: st.f, v: st.s, radius: R, ribs: 16,
                         ribDepth: 0.2)
      }
      mesh.tube(rings, sides: 32, caps: false) { k, a in
        // Shadowed flutes, lit arrises.
        let flute: Float = 0.86 + 0.14 * cos(a * 16 * 2 * .pi)
        return CraftFinish(Self.tone(stone, v: (0.94 + 0.06 * Float(k) / 4) * flute), gloss: 0.34)
      }
      // Doric capital: necking, echinus, abacus.
      mesh.lathe(base: smp.p, axis: st.u, profile: [(0.122 * u, 1.95 * u), (0.135 * u, 1.97 * u),
                                                    (0.135 * u, 1.99 * u), (0.19 * u, 2.04 * u),
                                                    (0.215 * u, 2.07 * u)], sides: 14) { _ in f }
      archBox(st, 0, 2.1 * u, 0, 0.225 * u, 0.03 * u, 0.225 * u, f)
      // Entablature over this column's stretch: architrave, frieze with triglyphs, cornice and sima.
      archBox(st, 0, 2.24 * u, 0, half, 0.11 * u, 0.2 * u, f)
      archBox(st, 0, 2.36 * u, 0, half, 0.012 * u, 0.215 * u, shade)
      archBox(st, 0, 2.49 * u, 0, half, 0.12 * u, 0.18 * u, f)
      for x in [Float(0), half] {
        archBox(st, x, 2.49 * u, 0, 0.065 * u, 0.12 * u, 0.205 * u, shade)
      }
      archBox(st, 0, 2.66 * u, 0, half, 0.05 * u, 0.27 * u, f, top: shade)
      archBox(st, 0, 2.735 * u, 0, half, 0.025 * u, 0.235 * u, f)
    }
  }

  // MARK: Gothic Tracery

  func gothicTracery() {
    let gap = size * 1.0
    let limestone = SIMD3<Float>(0.82, 0.78, 0.7)
    let jewels: [SIMD3<Float>] = [
      SIMD3(0.78, 0.08, 0.12), SIMD3(0.1, 0.22, 0.75), SIMD3(0.1, 0.52, 0.26), SIMD3(0.96, 0.68, 0.12),
      SIMD3(0.48, 0.14, 0.62),
    ]
    for (i, s) in stations(every: gap, offset: size * 0.3) {
      let smp = path.at(s)
      let st = archSite(smp)
      let rise = archRise(s)
      let u = girth(smp) * rise
      let stone = vary(limestone, i, hue: 0.01, sat: 0.15, val: 0.05)
      let f = CraftFinish(stone, gloss: 0.25)
      let shade = CraftFinish(Self.tone(stone, v: 0.8), gloss: 0.2)
      let hs = 1.45 * u
      let hwNominal = (gap * 0.5 - 0.1 * size) * rise
      let ht = hs + 1.8 * hwNominal
      // Pier: a base, a core with four colonnettes, an impost, then a buttress up to a pinnacle.
      archBox(st, 0, 0.07 * u, 0, 0.17 * u, 0.07 * u, 0.17 * u, shade)
      archBox(st, 0, hs * 0.5 + 0.07 * u, 0, 0.1 * u, hs * 0.5 - 0.07 * u, 0.1 * u, f)
      for (dx, dz) in [(Float(1), Float(0)), (-1, 0), (0, 1), (0, -1)] {
        mesh.rod(st.at(dx * 0.1 * u, 0.14 * u, dz * 0.1 * u), st.at(dx * 0.1 * u, hs, dz * 0.1 * u), r0: 0.04 * u,
                 r1: 0.04 * u, sides: 5, caps: false, f)
      }
      archBox(st, 0, hs, 0, 0.16 * u, 0.035 * u, 0.16 * u, shade)
      archBox(st, 0, (hs + ht) * 0.5, 0, 0.09 * u, (ht - hs) * 0.5, 0.11 * u, f)
      archBox(st, 0, ht, 0, 0.12 * u, 0.03 * u, 0.13 * u, shade)
      let tip = ht + 0.55 * u
      mesh.lathe(base: smp.p, axis: st.u, profile: [(0.085 * u, ht + 0.02 * u), (0.085 * u, ht + 0.1 * u),
                                                    (0.0001, tip)], sides: 4, phase: .pi / 4) { _ in f }
      let (e1, e2) = CraftMesh.basis(st.u)
      for k in 0 ..< 4 {
        let a = Float(k) * .pi / 2 + .pi / 4
        let radial = e1 * cos(a) + e2 * sin(a)
        for h in [Float(0.45)] {
          let c = smp.p + st.u * (ht + 0.1 * u + (tip - ht - 0.1 * u) * h) + radial * (0.085 * u * (1 - h) * 1.05)
          mesh.sphere(c, 0.026 * u, rows: 3, sides: 5) { _ in f }
        }
      }
      mesh.sphere(smp.p + st.u * (tip + 0.02 * u), 0.04 * u, rows: 4, sides: 6) { _ in f }

      // The bay to the next pier: an arch filled with tracery and stained glass.
      let sn = s + gap
      guard sn <= path.length else { continue }
      let b = path.at(sn).p
      let d = b - smp.p
      let dh = (d.x * d.x + d.z * d.z).squareRoot()
      let hw = dh * 0.5 - 0.1 * u
      guard hw > 0.1 * u else { continue }
      let ex = CraftMesh.horizontal(d, fallback: st.f)
      let ez = simd_cross(ex, st.u)
      let c = (smp.p + b) * 0.5 + st.u * hs
      func P(_ x: Float, _ y: Float, _ z: Float = 0) -> Vec3 { c + ex * x + st.u * y + ez * z }
      let ys = hs - 0.5 * u
      // Dado wall and sill.
      archBox(P(0, (-hs - ys - 0.06 * u) * 0.5), ex, st.u, ez, hw, (hs - ys - 0.06 * u) * 0.5, 0.07 * u, shade)
      archBox(P(0, -ys - 0.03 * u), ex, st.u, ez, hw + 0.03 * u, 0.03 * u, 0.1 * u, f)
      // Glass first (the tracery sits over its edges).
      func glass(_ k: Int) -> CraftFinish {
        let c = scheme(i * 37 + k, [0, 0.5, 0.15, -0.15, 0.33], fallback: jewels)
        return CraftFinish(Self.tone(c, s: 1.2), gloss: 0.6, glow: 0.22, skin: .translucent, amount: 1)
      }
      let gl = 0.012 * u
      for (li, (x0, x1)) in [(-hw, Float(0)), (0, hw)].enumerated() {
        let bands = 4
        for k in 0 ..< bands {
          let y0 = -ys + ys * Float(k) / Float(bands), y1 = -ys + ys * Float(k + 1) / Float(bands)
          for m in 0 ..< 2 {
            let xa = x0 + (x1 - x0) * Float(m) * 0.5, xb = x0 + (x1 - x0) * Float(m + 1) * 0.5
            let base = glass(li * 16 + k * 2 + m)
            let fk = CraftFinish(vary(base.color, i * 64 + li * 16 + k * 2 + m, hue: 0.02, sat: 0.1, val: 0.15),
                                 gloss: base.gloss, glow: base.glow, skin: .translucent, amount: 1)
            mesh.sheet(rows: 1, cols: 1, { uu, ww in
              P(xa + gl + (xb - xa - 2 * gl) * ww, y0 + gl + (y1 - y0 - 2 * gl) * uu)
            }, finish: { _, _ in fk })
          }
        }
        let apex = (x1 - x0) * 0.866
        let fh = glass(li * 8 + 5)
        mesh.sheet(rows: 3, cols: 2, { uu, ww in
          let y = gl + (apex - 2 * gl) * uu
          let h = max(Self.archPointedHalf(x0, x1, y) - gl, 0)
          return P((x0 + x1) * 0.5 + (2 * ww - 1) * h, y)
        }, finish: { _, _ in fh })
      }
      let rho = 0.5 * hw, yc = 1.118 * hw
      func foil(_ a: Float) -> Float { rho * (0.56 + 0.36 * abs(cos(2 * a))) }
      for q in 0 ..< 4 {
        let fq = glass(20 + q % 2)
        let a0 = Float(q) * .pi / 2 - .pi / 4
        mesh.sheet(rows: 1, cols: 4, { uu, ww in
          let a = a0 + ww * .pi / 2
          let rr = foil(a) * (0.18 + 0.82 * uu)
          return P(cos(a) * rr, yc + sin(a) * rr)
        }, finish: { _, _ in fq })
      }
      mesh.sphere(P(0, yc), 0.2 * rho, rows: 3, sides: 6) { _ in
        CraftFinish(Self.tone(glass(30).color, v: 1.1), gloss: 0.6, glow: 0.35, skin: .translucent, amount: 1)
      }
      // Stone tracery: the outer arch and a hood mould, jambs, mullion, two lancet heads, the oculus and its foils.
      func arch(_ pts: [SIMD2<Float>], _ rad: Float, closed: Bool = false, sides: Int = 5, _ fin: CraftFinish) {
        mesh.tube(pts.map { P($0.x, $0.y) }, radii: [rad], sides: sides, closed: closed, caps: false) { _, _ in fin }
      }
      arch(Self.archPointed(-hw, hw, 6), 0.055 * u, f)
      arch(Self.archPointed(-hw - 0.07 * u, hw + 0.07 * u, 6), 0.03 * u, sides: 4, shade)
      arch(Self.archPointed(-hw, 0, 4), 0.032 * u, f)
      arch(Self.archPointed(0, hw, 4), 0.032 * u, f)
      for x in [-hw, hw] { mesh.rod(P(x, -ys), P(x, 0.01 * u), r0: 0.05 * u, r1: 0.05 * u, sides: 6, caps: false, f) }
      mesh.rod(P(0, -ys), P(0, 0.01 * u), r0: 0.035 * u, r1: 0.035 * u, sides: 6, caps: false, f)
      let ring = (0 ..< 14).map { k -> SIMD2<Float> in
        let a = Float(k) / 14 * 2 * .pi
        return SIMD2(cos(a) * rho, yc + sin(a) * rho)
      }
      arch(ring, 0.034 * u, closed: true, f)
      let quatrefoil = (0 ..< 24).map { k -> SIMD2<Float> in
        let a = Float(k) / 24 * 2 * .pi
        return SIMD2(cos(a) * foil(a), yc + sin(a) * foil(a))
      }
      arch(quatrefoil, 0.022 * u, closed: true, sides: 4, f)
    }
  }

  // MARK: Torii Gates

  func toriiGates() {
    let gap = size * 0.65
    let base = inkIsNeutral && Self.hsv(ink).z < 0.9 ? SIMD3<Float>(0.88, 0.24, 0.1) : ink
    let black = Self.mix(SIMD3<Float>(0.06, 0.055, 0.05), base, 0.08)
    for (i, s) in stations(every: gap, offset: size * 0.3) {
      let smp = path.at(s)
      let st = archSite(smp)
      let u = girth(smp) * archRise(s, reach: 2.5)
      let red = vary(base, i, hue: 0.006, sat: 0.06, val: 0.07)
      let lacquer = CraftFinish(red, gloss: 0.45)
      let cap = CraftFinish(black, gloss: 0.5)
      let W = 0.52 * u, H = 1.45 * u
      // Posts lean in a little; black sleeves at their feet.
      for z in [-W, W] {
        let top = st.at(0, H - 0.1 * u, z * 0.94)
        mesh.rod(st.at(0, 0, z), top, r0: 0.058 * u, r1: 0.05 * u, sides: 9, caps: false, lacquer)
        mesh.rod(st.at(0, -0.02 * u, z), st.at(0, 0.13 * u, z * 0.995), r0: 0.068 * u, r1: 0.066 * u, sides: 9,
                 caps: true, cap)
        // A donor's inscription down the post, facing along the path.
        for k in 0 ..< 4 where r(i * 4 + (z > 0 ? 2 : 0), k) < 0.8 {
          let y = 0.42 * u + Float(k) * 0.12 * u
          let zz = z * (1 - 0.06 * (y / H))
          archBox(st, -0.051 * u, y, zz, 0.006 * u, 0.04 * u, 0.025 * u, cap)
        }
      }
      // Nuki: the tie beam through both posts, with wedges.
      archBox(st, 0, 1.05 * u, 0, 0.04 * u, 0.048 * u, W + 0.16 * u, lacquer)
      for z in [-W, W] {
        archBox(st, 0, 1.05 * u, z * 1.0 + (z > 0 ? 0.09 : -0.09) * u, 0.05 * u, 0.03 * u, 0.012 * u, lacquer)
      }
      // Gakuzuka: the short strut between nuki and the top.
      archBox(st, 0, 1.2 * u, 0, 0.035 * u, 0.12 * u, 0.04 * u, lacquer)
      // Shimaki (vermilion) and kasagi (black) above it, both sweeping up at the ends.
      let n = 8
      let shimaki = (0 ... n).map { k -> Vec3 in
        let x = (Float(k) / Float(n) * 2 - 1)
        return st.at(0, 1.355 * u + 0.05 * u * pow(abs(x), 2.4), x * (W + 0.25 * u))
      }
      archSweep(shimaki, up: st.u, w: 0.1 * u, h: 0.07 * u, lacquer)
      let kasagi = (0 ... n).map { k -> Vec3 in
        let x = (Float(k) / Float(n) * 2 - 1)
        return st.at(0, 1.43 * u + 0.1 * u * pow(abs(x), 2.6), x * (W + 0.33 * u))
      }
      archSweep(kasagi, up: st.u, w: 0.14 * u, h: 0.085 * u, cap)
    }
  }

  // MARK: Pagoda Eaves

  func pagodaEaves() {
    let gap = size * 2.4
    let plaster = SIMD3<Float>(0.93, 0.9, 0.82)
    let lacquer = SIMD3<Float>(0.66, 0.2, 0.12)
    let gold = SIMD3<Float>(0.88, 0.66, 0.26)
    let granite = SIMD3<Float>(0.6, 0.58, 0.55)
    for (i, s) in stations(every: gap, offset: size * 0.7) {
      let smp = path.at(s)
      let st = archSite(smp)
      let u = girth(smp) * archRise(s, reach: 2.5)
      let tiers = 3 + Int(r(i, 1) * 2.2)
      let tileC = vary(ink, i, hue: 0.015, sat: 0.12, val: 0.08)
      let tile = CraftFinish(tileC, gloss: 0.3)
      let tileDark = CraftFinish(Self.tone(tileC, v: 0.72), gloss: 0.3)
      let under = CraftFinish(Self.mix(SIMD3<Float>(0.4, 0.22, 0.14), lacquer, 0.3), gloss: 0.15)
      let wood = CraftFinish(Self.tone(lacquer, v: 0.9 + 0.15 * r(i, 2)), gloss: 0.35)
      let dark = CraftFinish(SIMD3(0.25, 0.12, 0.08), gloss: 0.3)
      // A stone podium with steps.
      archBox(st, 0, 0.05 * u, 0, 0.64 * u, 0.05 * u, 0.64 * u, CraftFinish(Self.tone(granite, v: 0.8), gloss: 0.2))
      archBox(st, 0, 0.13 * u, 0, 0.55 * u, 0.03 * u, 0.55 * u, CraftFinish(Self.tone(granite, v: 1.1), gloss: 0.2))
      var y: Float = 0.16 * u
      var b: Float = 0.38 * u
      for t in 0 ..< tiers {
        let last = t == tiers - 1
        let th = (t == 0 ? 0.36 : 0.25) * u
        // The storey: plaster walls, lacquered corner posts, a dark lattice door on each face.
        archBox(st, 0, y + th * 0.5, 0, b, th * 0.5, b, CraftFinish(plaster, gloss: 0.1))
        for (dx, dz) in [(Float(1), Float(1)), (1, -1), (-1, 1), (-1, -1)] {
          archBox(st, dx * b, y + th * 0.5, dz * b, 0.03 * u, th * 0.5, 0.03 * u, wood)
        }
        for (dx, dz) in [(Float(1), Float(0)), (-1, 0), (0, 1), (0, -1)] {
          let out = st.f * dx + st.s * dz
          let along = st.f * dz + st.s * dx
          archPane(st.at(dx * (b + 0.003 * u), y + th * 0.45, dz * (b + 0.003 * u)), along, st.u, b * 0.32, th * 0.32,
                   out: out, dark)
        }
        y += th
        // Bracket band (dougong) carrying the eaves.
        archBox(st, 0, y + 0.035 * u, 0, b * 1.12, 0.035 * u, b * 1.12, wood)
        y += 0.07 * u
        let E = b * 1.6 + 0.06 * u
        let T = last ? b * 0.1 : b * 0.62
        let riseH = (E - T) * (last ? 0.7 : 0.42)
        let swing = 0.13 * u, pull = 0.08 * u
        let yE = y
        let sides: [(Vec3, Vec3)] = [(st.f, st.s), (st.s, -st.f), (-st.f, -st.s), (-st.s, st.f)]
        func roof(_ k: Int, _ uu: Float, _ ww: Float) -> Vec3 {
          let (dk, ek) = sides[k]
          let x = 2 * ww - 1
          let d = E + (T - E) * uu
          let corner = pow(abs(x), 4) * (1 - uu) * (1 - uu)
          let yy = yE + riseH * pow(uu, 1.7) + swing * corner
          return smp.p + st.u * yy + dk * d + ek * (x * d) + (dk + ek * x) * (pull * corner)
        }
        for k in 0 ..< 4 {
          mesh.sheet(rows: 2, cols: 8, { uu, ww in
            // Corrugated tiles: every other column a little raised.
            let j = Int((ww * 8).rounded())
            let rib: Float = j % 2 == 1 ? 0.014 * u : 0
            return roof(k, uu, ww) + st.u * rib
          }, finish: { _, ww in Int((ww * 8).rounded()) % 2 == 1 ? tile : tileDark }, back: { _, _ in under })
          // The eave's edge: a row of round tile ends.
          let eave = (0 ... 4).map { roof(k, 0, Float($0) / 4) }
          mesh.tube(eave, radii: [0.02 * u], sides: 4, caps: false) { _, _ in
            CraftFinish(Self.tone(tileC, v: 0.6), gloss: 0.4)
          }
          // Hip ridge and a bell under the upswept corner.
          let ridge = (0 ... 3).map { roof(k, Float($0) / 3, 1) + st.u * 0.012 * u }
          mesh.tube(ridge, radii: [0.022 * u, 0.016 * u], sides: 4, caps: false) { _, _ in
            CraftFinish(Self.tone(tileC, v: 0.75), gloss: 0.5)
          }
          let tipC = roof(k, 0, 1)
          mesh.sphere(tipC - st.u * 0.05 * u, 0.025 * u, axis: st.u, stretch: 1.3, rows: 2, sides: 5) { _ in
            CraftFinish(gold, gloss: 0.85)
          }
        }
        y = yE + riseH * (last ? 0.95 : 0.78)
        b *= 0.8
      }
      // Sorin: the finial spire of nine rings and a jewel.
      var prof: [(r: Float, h: Float)] = [(0.05 * u, y - 0.02 * u), (0.05 * u, y + 0.06 * u), (0.025 * u, y + 0.06 * u)]
      for k in 0 ..< 5 {
        let h = y + 0.08 * u + Float(k) * 0.077 * u
        prof += [(0.022 * u, h), (0.048 * u, h + 0.012 * u), (0.022 * u, h + 0.03 * u)]
      }
      let top = y + 0.08 * u + 5 * 0.077 * u
      prof += [(0.018 * u, top + 0.05 * u), (0.0001, top + 0.07 * u)]
      mesh.lathe(base: smp.p, axis: st.u, profile: prof, sides: 6) { _ in CraftFinish(gold, gloss: 0.8) }
      mesh.sphere(smp.p + st.u * (top + 0.11 * u), 0.04 * u, axis: st.u, stretch: 1.3, rows: 4, sides: 7) { _ in
        CraftFinish(gold, gloss: 0.9)
      }
    }
  }

  // MARK: Greenhouse

  /// The greenhouse's cross-section at girth `u`: knee wall, glazed walls, an elliptical roof; (across, up).
  private static func greenhouseProfile(_ u: Float) -> [SIMD2<Float>] {
    let W = 0.78 * u, kw = 0.2 * u, hw = 0.62 * u, rb = 0.55 * u
    var pts = [SIMD2<Float>(-W, 0), SIMD2(-W, kw), SIMD2(-W, hw)]
    for k in 1 ..< 8 {
      let a = Float.pi * (1 - Float(k) / 8)
      pts.append(SIMD2(W * cos(a), hw + rb * sin(a)))
    }
    pts += [SIMD2(W, hw), SIMD2(W, kw), SIMD2(W, 0)]
    return pts
  }

  func greenhouse() {
    let gap = size * 0.45
    let glassC = SIMD3<Float>(0.72, 0.87, 0.86)
    let brick = SIMD3<Float>(0.6, 0.3, 0.22)
    let frame = CraftFinish(ink, gloss: 0.55)
    // Purlins and the ridge: continuous bars along the whole house.
    for k in [2, 4, 6, 8, 10] {
      offsetTube(from: size * 0.2, to: path.length, step: gap * 0.5, sides: 4, caps: true, offset: { smp in
        let st = self.archSite(smp)
        let q = Self.greenhouseProfile(self.girth(smp) * self.archRise(smp.s))[k]
        return st.s * q.x + st.u * q.y
      }, radius: { smp in self.girth(smp) * self.archRise(smp.s) * (k == 6 ? 0.022 : 0.014) },
      finish: { _, _ in frame })
    }
    for (i, s) in stations(every: gap, offset: size * 0.2) {
      let smp = path.at(s)
      let st = archSite(smp)
      let rise = archRise(s)
      let u = girth(smp) * rise
      let prof = Self.greenhouseProfile(u)
      let pts = prof.map { smp.p + st.s * $0.x + st.u * $0.y }
      // The arched iron rib with a finial on the ridge.
      mesh.tube(pts, radii: [0.022 * u], sides: 5, caps: true) { _, _ in frame }
      let apex = pts[6]
      mesh.rod(apex, apex + st.u * 0.09 * u, r0: 0.012 * u, r1: 0.004 * u, sides: 4, caps: false, frame)
      mesh.sphere(apex + st.u * 0.06 * u, 0.018 * u, rows: 3, sides: 5) { _ in frame }
      // The brick knee walls under this rib's stretch.
      let half = gap * 0.5 * rise
      for z in [prof[0].x, prof[12].x] {
        archBox(st, 0, 0.1 * u, z, half, 0.1 * u, 0.05 * u, CraftFinish(vary(brick, i, val: 0.08), gloss: 0.1),
                top: CraftFinish(SIMD3(0.75, 0.72, 0.66), gloss: 0.15))
      }

      // Glass to the next rib: one pane per segment of the section, a few propped open as vents.
      let sn = s + gap
      if sn <= path.length {
        let smpN = path.at(sn)
        let stN = archSite(smpN)
        let profN = Self.greenhouseProfile(girth(smpN) * archRise(sn))
        let ptsN = profN.map { smpN.p + stN.s * $0.x + stN.u * $0.y }
        let roofVent = r(i, 3) < 0.35 ? (r(i, 4) < 0.5 ? 4 : 7) : -1
        let wallVent = r(i, 6) < 0.3 ? (r(i, 7) < 0.5 ? 1 : 10) : -1
        let mid = smp.p + st.u * (0.55 * u)
        for k in 1 ... 10 {
          let a = pts[k], b = pts[k + 1], c = ptsN[k + 1], d = ptsN[k]
          // The lower edge of a vent swings out (top-hung).
          let lowerIsA = k < 6
          var open = Vec3.zero
          if k == roofVent || k == wallVent {
            let out = simd_normalize((a + b) * 0.5 - mid)
            open = out * ((k == wallVent ? 0.14 : 0.1) * u)
          }
          let gk = CraftFinish(vary(glassC, i * 16 + k, hue: 0.02, sat: 0.2, val: 0.04), gloss: 0.95,
                               skin: .translucent, amount: 0.7)
          mesh.sheet(rows: 1, cols: 1, { uu, ww in
            let m: Float = 0.05
            let ue = m + (1 - 2 * m) * uu, we = m + (1 - 2 * m) * ww
            let p0 = a + (d - a) * we, p1 = b + (c - b) * we
            var p = p0 + (p1 - p0) * ue
            let lower = lowerIsA ? (1 - ue) : ue
            p += open * lower
            return p
          }, finish: { _, _ in gk })
        }
      }

      // Potted plants inside, on either side of the path.
      guard r(i, 5) < 0.45 else { continue }
      let zs: Float = (r(i, 8) < 0.5 ? -1 : 1) * 0.45 * u
      let pb = st.at(gap * 0.5 * rise, 0, zs)
      let pot = CraftFinish(vary(SIMD3(0.74, 0.4, 0.25), i, val: 0.1), gloss: 0.15)
      mesh.lathe(base: pb, axis: st.u, profile: [(0.0001, 0), (0.06 * u, 0), (0.075 * u, 0.12 * u),
                                                 (0.088 * u, 0.13 * u), (0.088 * u, 0.155 * u),
                                                 (0.07 * u, 0.155 * u), (0.0001, 0.145 * u)], sides: 9) { _ in pot }
      let top = pb + st.u * 0.15 * u
      let green = vary(SIMD3(0.24, 0.52, 0.22), i, hue: 0.03, val: 0.12)
      let leafF = CraftFinish(green, gloss: 0.35, skin: .translucent, amount: 0.8)
      switch Int(r(i, 9) * 3) {
      case 0:
        // A little palm: a stem and arching fronds.
        let crown = top + st.u * 0.22 * u
        mesh.rod(top, crown, r0: 0.018 * u, r1: 0.012 * u, sides: 5, caps: false, CraftFinish(Self.bark, gloss: 0.1))
        for k in 0 ..< 6 {
          let a = Float(k) / 6 * 2 * .pi + r(i, 10) * 2
          let out = st.f * cos(a) + st.s * sin(a)
          leaf(base: crown, dir: out + st.u * 0.7, normal: st.u, length: 0.32 * u, width: 0.08 * u, shape: .lance,
               curl: -0.7, fold: 0.3, rows: 4, cols: 2) { _, _ in leafF }
        }
      case 1:
        // A flowering shrub: soft foliage dotted with ink-coloured blooms.
        for k in 0 ..< 3 {
          let a = Float(k) / 3 * 2 * .pi + r(i, 11) * 3
          let c = top + st.u * (0.1 * u) + (st.f * cos(a) + st.s * sin(a)) * (0.05 * u)
          mesh.sphere(c, 0.08 * u, rows: 4, sides: 7) { _ in CraftFinish(green, gloss: 0.15, skin: .velvet, amount: 0.6) }
        }
        let bloom = scheme(i, [0, 0.08, -0.08], fallback: [SIMD3(0.95, 0.4, 0.55), SIMD3(0.98, 0.95, 0.9)])
        for k in 0 ..< 6 {
          let a = Float(k) * 2.4 + r(i, 12) * 6
          let c = top + st.u * ((0.12 + 0.07 * r(i * 8 + k, 13)) * u) + (st.f * cos(a) + st.s * sin(a)) * (0.1 * u)
          mesh.sphere(c, 0.025 * u, rows: 3, sides: 5) { _ in CraftFinish(bloom, gloss: 0.3, skin: .velvet, amount: 0.5) }
        }
      default:
        // A fern spilling over the rim.
        for k in 0 ..< 7 {
          let a = Float(k) / 7 * 2 * .pi + r(i, 14) * 2
          let out = st.f * cos(a) + st.s * sin(a)
          leaf(base: top, dir: out + st.u * 1.2, normal: st.u, length: 0.26 * u, width: 0.07 * u, shape: .serrated,
               curl: -0.9, fold: 0.2, rows: 4, cols: 2) { _, _ in leafF }
        }
      }
    }
  }

  // MARK: Pergola

  func pergola() {
    let gap = size * 1.25
    let woodC = SIMD3<Float>(0.58, 0.42, 0.28)
    let leafC = SIMD3<Float>(0.3, 0.55, 0.22)
    let bloomFallback: [SIMD3<Float>] = [SIMD3(0.62, 0.48, 0.92), SIMD3(0.96, 0.95, 0.92), SIMD3(0.95, 0.6, 0.76)]
    // A woody vine along the top of each beam.
    for sgn in [Float(-1), 1] {
      offsetTube(from: size * 0.1, to: path.length, step: size * 0.12, sides: 4, caps: true, offset: { smp in
        let st = self.archSite(smp)
        let u = self.girth(smp) * self.archRise(smp.s)
        let wob = sin(smp.s / self.size * 9 + sgn) * 0.035 * u
        return st.s * (sgn * 0.6 * u + wob) + st.u * (1.47 * u + 0.02 * u * cos(smp.s / self.size * 13))
      }, radius: { smp in self.girth(smp) * self.archRise(smp.s) * 0.014 },
      finish: { _, _ in CraftFinish(Self.bark, gloss: 0.1) })
    }
    // Leaves along those vines, spilling over the beams.
    for (i, s) in stations(every: size * 0.2, offset: size * 0.15) {
      let smp = path.at(s)
      let st = archSite(smp)
      let u = girth(smp) * archRise(s)
      let sgn: Float = i % 2 == 0 ? 1 : -1
      let p = st.at(0, 1.47 * u, sgn * 0.6 * u + sin(s / size * 9 + sgn) * 0.035 * u)
      let a = r(i, 1) * 2 * .pi
      let dir = st.f * cos(a) + st.s * (sin(a) * 0.6 + sgn * 0.5) - st.u * 0.35
      let green = vary(leafC, i, hue: 0.03, val: 0.15)
      leaf(base: p, dir: dir, normal: st.u, length: 0.19 * u, width: 0.14 * u, shape: .heart, curl: -0.7,
           rows: 2, cols: 2) { _, _ in CraftFinish(green, gloss: 0.3, skin: .translucent, amount: 0.8) }
    }
    for (i, s) in stations(every: gap, offset: size * 0.4) {
      let smp = path.at(s)
      let st = archSite(smp)
      let rise = archRise(s)
      let u = girth(smp) * rise
      let H = 1.3 * u, W = 0.6 * u
      let half = gap * 0.5 * rise
      let wood = CraftFinish(vary(woodC, i, hue: 0.005, sat: 0.05, val: 0.04), gloss: 0.15)
      let endGrain = CraftFinish(Self.tone(woodC, v: 0.8), gloss: 0.1)
      let leafF = { (k: Int) in
        CraftFinish(self.vary(leafC, i * 31 + k, hue: 0.03, val: 0.15), gloss: 0.3, skin: .translucent, amount: 0.8)
      }
      // Posts on stone footings, beams along the path.
      for z in [-W, W] {
        archBox(st, 0, 0.04 * u, z, 0.08 * u, 0.04 * u, 0.08 * u, CraftFinish(SIMD3(0.62, 0.6, 0.56), gloss: 0.15))
        archBox(st, 0, H * 0.5, z, 0.05 * u, H * 0.5, 0.05 * u, wood, top: endGrain)
        archBox(st, 0, H + 0.07 * u, z, half, 0.07 * u, 0.035 * u, wood)
        // The vine climbing the post.
        let helix = (0 ... 8).map { k -> Vec3 in
          let t = Float(k) / 8
          let a = t * 2.5 * 2 * .pi + r(i, 2) * 6
          return st.at(cos(a) * 0.065 * u, 0.05 * u + t * (H + 0.02 * u), z + sin(a) * 0.065 * u)
        }
        mesh.tube(helix, radii: [0.014 * u, 0.01 * u], sides: 4, caps: true) { _, _ in CraftFinish(Self.bark, gloss: 0.1) }
        for k in 0 ..< 3 {
          let p = helix[2 + k * 2]
          let out = simd_normalize(p - st.at(0, 0, z) - st.u * simd_dot(p - st.at(0, 0, z), st.u))
          leaf(base: p, dir: out + st.u * 0.2, normal: st.u, length: 0.16 * u, width: 0.11 * u, shape: .heart,
               curl: -0.4, rows: 2, cols: 2) { _, _ in leafF(k) }
        }
      }
      // Rafters across, with leaves draped over them and flower racemes hanging down.
      for k in 0 ..< 3 {
        let sr = s + (Float(k) - 1) * gap / 3 * rise
        let q = path.at(sr)
        let sq = archSite(q)
        let ry = H + 0.19 * u
        let c = smp.p + (q.p - smp.p) - st.u * simd_dot(q.p - smp.p, st.u) + st.u * ry
        archBox(c, sq.f, sq.u, sq.s, 0.025 * u, 0.05 * u, W + 0.2 * u, wood)
        let id = i * 3 + k
        for j in 0 ..< 3 {
          let z = (Float(j) - 1) * W * 0.7 + rs(id, 20 + j) * 0.12 * u
          let p = c + sq.s * z + sq.u * 0.05 * u
          let a = r(id, 30 + j) * 2 * .pi
          let dir = sq.f * cos(a) + sq.s * (sin(a) * 0.5) - sq.u * 0.2
          leaf(base: p, dir: dir, normal: sq.u, length: 0.19 * u, width: 0.13 * u, shape: .heart, curl: -0.9,
               rows: 2, cols: 2) { _, _ in leafF(10 + j) }
        }
        let bloom = scheme(id, [0, 0.06, -0.07], fallback: bloomFallback)
        for j in 0 ..< 2 where r(id, 40 + j) < 0.9 {
          let z = (j == 0 ? -1 : 1) * W * (0.2 + 0.5 * r(id, 42 + j))
          let L = (0.3 + 0.3 * r(id, 44 + j)) * u
          let top = c + sq.s * z - sq.u * 0.05 * u
          let sway = sq.f * rs(id, 46 + j) * 0.06 * u
          // A raceme: a lumpy cone of florets, pale at the top, deep at the tip.
          let axis = simd_normalize(sq.u + sway * (1 / max(L, 1e-5)))
          let n = 9
          let prof = (0 ... n).map { m -> (r: Float, h: Float) in
            let t = Float(n - m) / Float(n)
            let lump: Float = m % 2 == 0 ? 1.1 : 0.9
            let body = 0.058 * pow(max(1 - t, 0), 0.45) * min(1, t * 6 + 0.3)
            return (m == 0 ? 0.0001 : (body + 0.008) * u * lump, -t * L)
          }
          mesh.lathe(base: top, axis: axis, profile: prof, sides: 6, phase: r(id, 48 + j) * 3) { m in
            let t = Float(n - m) / Float(n)
            let fc = Self.mix(Self.tone(bloom, s: 0.5, v: 1.15), Self.tone(bloom, s: 1.1, v: 0.8), t)
            return CraftFinish(fc, gloss: 0.25, skin: .velvet, amount: 0.6)
          }
        }
      }
    }
  }

  // MARK: Canal Houses

  func canalHouses() {
    let gap = size * 0.72
    let canal: [SIMD3<Float>] = [
      SIMD3(0.45, 0.2, 0.15), SIMD3(0.16, 0.16, 0.17), SIMD3(0.2, 0.32, 0.26), SIMD3(0.86, 0.8, 0.66),
      SIMD3(0.75, 0.55, 0.3), SIMD3(0.36, 0.42, 0.5), SIMD3(0.6, 0.28, 0.2),
    ]
    let trimC = SIMD3<Float>(0.96, 0.95, 0.92)
    let glassC = SIMD3<Float>(0.08, 0.1, 0.13)
    for (i, s) in stations(every: gap, offset: size * 0.36) {
      let smp = path.at(s)
      let st = archSite(smp)
      let rise = archRise(s)
      let u = girth(smp) * rise
      let hw = gap * 0.5 * rise * 0.99
      let D = 0.85 * size * rise
      let floors = 3 + Int(r(i, 1) * 1.99)
      let fh = 0.42 * u
      let Hb = Float(floors) * fh + 0.08 * u
      let wall = vary(scheme(i, [0, 0.07, -0.08, 0.5, 0.13, -0.3], fallback: canal), i, hue: 0.02, sat: 0.15, val: 0.18)
      let facade = CraftFinish(wall, gloss: 0.12)
      let trim = CraftFinish(trimC, gloss: 0.3)
      let glass = CraftFinish(glassC, gloss: 0.85, skin: .wet, amount: 0.6)
      let roofF = CraftFinish(SIMD3(0.2, 0.19, 0.2), gloss: 0.25)
      // The body and a white cornice band.
      archBox(st, 0, Hb * 0.5, 0, hw, Hb * 0.5, D * 0.5, facade)
      archBox(st, 0, Hb - 0.02 * u, 0, hw * 1.005, 0.025 * u, D * 0.5 + 0.02 * u, trim)
      archBox(st, 0, 0.05 * u, 0, hw * 1.01, 0.05 * u, D * 0.5 + 0.01 * u, CraftFinish(SIMD3(0.3, 0.29, 0.3)))
      // Windows (white frames, two dark sashes) on both facades; a door and its stoop on the street side.
      let cols = r(i, 2) < 0.6 ? 2 : 3
      let ww = hw * (cols == 2 ? 0.36 : 0.26)
      for side in [Float(1), -1] {
        let out = st.s * side
        let zf = side * D * 0.5
        for fl in 0 ..< floors {
          let yc = 0.1 * u + (Float(fl) + 0.5) * fh
          let wh = fh * (fl == 0 ? 0.62 : 0.58)
          for c in 0 ..< cols {
            let x = (Float(c) + 0.5) / Float(cols) * 2 * hw - hw
            if fl == 0, side > 0, c == (i % cols) {
              // The door: dark paint, a fanlight, two steps.
              let doorC = CraftFinish(Self.tone(scheme(i, [0.5], fallback: [SIMD3(0.12, 0.25, 0.18)], k: 3), s: 0.7,
                                                v: 0.45), gloss: 0.5)
              archPane(st.at(x, yc - 0.02 * u, zf + side * 0.012 * u), st.f, st.u, ww * 0.95, wh * 0.5 + 0.02 * u,
                       out: out, trim)
              archPane(st.at(x, yc - 0.06 * u, zf + side * 0.022 * u), st.f, st.u, ww * 0.8, wh * 0.44, out: out, doorC)
              archPane(st.at(x, yc + wh * 0.42, zf + side * 0.022 * u), st.f, st.u, ww * 0.8, wh * 0.06, out: out, glass)
              archBox(st, x, 0.03 * u, zf + side * 0.08 * u, ww * 1.2, 0.03 * u, 0.06 * u,
                      CraftFinish(SIMD3(0.55, 0.53, 0.5), gloss: 0.15))
              continue
            }
            archPane(st.at(x, yc, zf + side * 0.008 * u), st.f, st.u, ww, wh * 0.5, out: out, trim)
            for k in [Float(1), -1] {
              archPane(st.at(x, yc + k * wh * 0.24, zf + side * 0.017 * u), st.f, st.u, ww * 0.78, wh * 0.21,
                       out: out, glass)
            }
          }
        }
      }
      // The gable on both facades and a dark pitched roof between them.
      let Hg = (0.6 + 0.2 * r(i, 3)) * u
      let type = Int(r(i, 4) * 4)
      var outline: [SIMD2<Float>] = []
      let gw = hw * 0.98
      switch type {
      case 0:
        // Step gable.
        let steps = 3
        var right: [SIMD2<Float>] = []
        for k in 0 ..< steps {
          let x = gw * (1 - Float(k) * 0.7 / Float(steps - 1))
          right += [SIMD2(x, Hg * Float(k) / Float(steps)), SIMD2(x, Hg * Float(k + 1) / Float(steps))]
        }
        outline = right + right.reversed().map { SIMD2(-$0.x, $0.y) }
      case 1:
        // Bell gable: an ogee curve to a rounded crown.
        var right: [SIMD2<Float>] = []
        for k in 0 ... 5 {
          let t = Float(k) / 5
          right.append(SIMD2(gw * (0.3 + 0.7 * (1 - Self.smooth(0, 1, t))), t * 0.8 * Hg))
        }
        for k in 1 ..< 3 {
          let a = Float(k) / 3 * .pi / 2
          right.append(SIMD2(0.3 * gw * cos(a), 0.8 * Hg + 0.2 * Hg * sin(a)))
        }
        outline = right + right.reversed().map { SIMD2(-$0.x, $0.y) }
      case 2:
        // Neck gable: scrolled shoulders, a tall neck, a small pediment.
        var right: [SIMD2<Float>] = []
        for k in 0 ... 3 {
          let a = Float(k) / 3 * .pi / 2
          right.append(SIMD2(0.42 * gw + 0.58 * gw * cos(a), 0.32 * Hg * sin(a)))
        }
        right += [SIMD2(0.42 * gw, 0.85 * Hg), SIMD2(0.5 * gw, 0.85 * Hg), SIMD2(0.0001, Hg * 1.05)]
        outline = right + right.reversed().map { SIMD2(-$0.x, $0.y) }
      default:
        // Spout gable: a plain triangle with a clipped top.
        let right = [SIMD2<Float>(gw, 0), SIMD2(0.22 * gw, 0.9 * Hg), SIMD2(0.22 * gw, Hg)]
        outline = right + right.reversed().map { SIMD2(-$0.x, $0.y) }
      }
      let roofLine = [SIMD2<Float>(-gw * 0.95, 0), SIMD2(gw * 0.95, 0), SIMD2(0, Hg * 0.8)]
      archSlab(roofLine, center: SIMD2(0, Hg * 0.25), o: st.at(0, Hb, 0), ex: st.f, ey: st.u, ez: st.s,
               depth: D * 0.96, face: roofF, edge: roofF)
      for side in [Float(1), -1] {
        let o = st.at(0, Hb, side * (D * 0.5 - 0.02 * u))
        archSlab(outline, center: SIMD2(0, Hg * 0.2), o: o, ex: st.f, ey: st.u, ez: st.s, depth: 0.06 * u,
                 face: facade, edge: trim)
        // A white coping along the gable's edge.
        let edge = outline.map { o + st.f * $0.x + st.u * $0.y + st.s * (side * 0.035 * u) }
        mesh.tube(edge, radii: [0.014 * u], sides: 4, caps: false) { _, _ in trim }
        // A small loft window and the hoist beam at the top.
        let gy = Hb + Hg * 0.35
        archPane(st.at(0, gy, side * (D * 0.5 + 0.022 * u)), st.f, st.u, ww * 0.8, 0.09 * u, out: st.s * side, trim)
        archPane(st.at(0, gy, side * (D * 0.5 + 0.029 * u)), st.f, st.u, ww * 0.62, 0.07 * u, out: st.s * side, glass)
        if side > 0 {
          archBox(st, 0, Hb + Hg * 0.68, side * (D * 0.5 + 0.06 * u), 0.018 * u, 0.018 * u, 0.07 * u,
                  CraftFinish(SIMD3(0.2, 0.15, 0.1), gloss: 0.2))
        }
      }
    }
  }

  // MARK: Skyline

  func skyline() {
    let gap = size * 0.52
    let concrete: [SIMD3<Float>] = [
      SIMD3(0.42, 0.44, 0.48), SIMD3(0.55, 0.52, 0.48), SIMD3(0.3, 0.32, 0.36), SIMD3(0.62, 0.6, 0.58),
    ]
    let warm = SIMD3<Float>(1, 0.82, 0.5), cool = SIMD3<Float>(0.78, 0.9, 1)
    for (i, s) in stations(every: gap, offset: size * 0.26) {
      let smp = path.at(s)
      let st0 = archSite(smp)
      let rise = archRise(s, reach: 2.5)
      let g = girth(smp)
      var H = g * (1.5 + 2.6 * r(i, 1) * r(i, 1)) * rise
      if r(i, 9) > 0.86 { H *= 1.45 }
      // Staggered off the line a little, each its own footprint and a slight turn.
      let jitter = rs(i, 2) * 0.22 * size
      let st = ArchSite(o: st0.at(0, 0, jitter), f: st0.f, u: st0.u, s: st0.s)
      let hx = gap * 0.5 * (0.72 + 0.26 * r(i, 3)) * rise
      let hz = size * (0.22 + 0.16 * r(i, 4)) * rise
      let body = vary(scheme(i, [0, 0.04, -0.05, 0.5], fallback: concrete), i, hue: 0.02, sat: 0.2, val: 0.22)
      let style = Int(r(i, 5) * 3)
      let litC = style == 0 ? cool : (r(i, 6) < 0.8 ? warm : Self.mix(cool, tone(s: 0.4, v: 1.3), 0.5))
      let unit = size * rise
      // One block of the tower: a box with its lit windows.
      func block(_ y0: Float, _ h: Float, _ ax: Float, _ az: Float, _ k: Int, glassy: Bool) {
        let bodyF = glassy ? CraftFinish(Self.tone(body, s: 0.8, v: 1.1), gloss: 0.85, skin: .wet, amount: 0.5)
          : CraftFinish(Self.tone(body, v: 0.75), gloss: 0.3)
        archBox(st, 0, y0 + h * 0.5, 0, ax, h * 0.5, az, bodyF, top: CraftFinish(Self.tone(body, v: 0.5), gloss: 0.2))
        let fh = 0.1 * unit
        let floors = max(1, Int(h / fh) - 1)
        for (fi, (dir, along, half, dist)) in [(st.s, st.f, ax, az), (-st.s, st.f, ax, az), (st.f, st.s, az, ax),
                                                (-st.f, st.s, az, ax)].enumerated() {
          let cols = max(2, Int(half * 2 / (0.06 * unit)))
          let cw = half * 2 / Float(cols)
          for fl in 0 ..< floors {
            let yc = y0 + (Float(fl) + 1) * fh
            let key = i &* 7 &+ k
            if glassy {
              // Glass towers: whole lit floor bands.
              guard r(key, 100 + fi * 97 + fl) < 0.4 else { continue }
              let lc = Self.mix(litC, warm, r(key, 300 + fl) * 0.5)
              archPane(st.o + dir * (dist + 0.003 * unit) + st.u * yc, along, st.u, half * 0.94, fh * 0.28, out: dir,
                       CraftFinish(lc, gloss: 0.3, glow: 0.75))
              continue
            }
            // Runs of lit windows along each floor.
            var c = 0
            while c < cols {
              guard r(key, 1000 + fi * 211 + fl * 17 + c) < 0.3 else { c += 1; continue }
              var e = c
              while e + 1 < cols, r(key, 1000 + fi * 211 + fl * 17 + e + 1) < 0.7, e - c < 4 { e += 1 }
              let x0 = -half + Float(c) * cw + cw * 0.18, x1 = -half + Float(e + 1) * cw - cw * 0.18
              let lc = Self.mix(litC, warm, r(key, 2000 + fl * 13 + c) * 0.4)
              archPane(st.o + dir * (dist + 0.003 * unit) + along * ((x0 + x1) * 0.5) + st.u * yc, along, st.u,
                       (x1 - x0) * 0.5, fh * 0.26, out: dir, CraftFinish(lc, gloss: 0.3, glow: 0.8))
              c = e + 2
            }
          }
        }
      }
      var top: Float = H
      switch style {
      case 0:
        // A glass tower with a slanted crown.
        block(0, H, hx, hz, 0, glassy: true)
        archBox(st, 0, H + 0.02 * unit, 0, hx * 0.96, 0.02 * unit, hz * 0.96, CraftFinish(Self.tone(body, v: 0.5)))
      case 1:
        // Art deco: setbacks to a crown and a spire.
        let parts: [(Float, Float)] = [(0.58, 1), (0.25, 0.74), (0.12, 0.5)]
        var y: Float = 0
        for (k, (fh, w)) in parts.enumerated() {
          block(y, H * fh, hx * w, hz * w, k, glassy: false)
          y += H * fh
          archBox(st, 0, y, 0, hx * w + 0.01 * unit, 0.012 * unit, hz * w + 0.01 * unit,
                  CraftFinish(Self.tone(body, v: 1.2), gloss: 0.5))
        }
        let tx = hx * 0.5, tz = hz * 0.5
        top = y
        mesh.lathe(base: st.o, axis: st.u, profile: [(min(tx, tz) * 0.9, top), (min(tx, tz) * 0.6, top + 0.12 * unit),
                                                     (0.0001, top + 0.42 * unit)], sides: 4, phase: .pi / 4) { _ in
          CraftFinish(Self.tone(body, s: 0.6, v: 1.25), gloss: 0.8)
        }
        top += 0.42 * unit
      default:
        // An office slab with a water tank and plant on the roof.
        block(0, H * 0.9, hx, hz, 0, glassy: false)
        block(H * 0.9, H * 0.1, hx * 0.92, hz * 0.92, 1, glassy: false)
        let tank = st.at(hx * 0.4 * rs(i, 7), H, hz * 0.4 * rs(i, 8))
        let wood = CraftFinish(SIMD3(0.42, 0.32, 0.24), gloss: 0.1)
        let tr = 0.07 * unit
        mesh.lathe(base: tank, axis: st.u, profile: [(tr, 0.05 * unit), (tr, 0.17 * unit), (tr * 1.05, 0.17 * unit),
                                                     (0.0001, 0.22 * unit)], sides: 8) { _ in wood }
        for k in 0 ..< 4 {
          let a = Float(k) * .pi / 2 + 0.6
          let foot = tank + (st.f * cos(a) + st.s * sin(a)) * (tr * 0.8)
          mesh.rod(foot, foot + st.u * 0.05 * unit, r0: 0.008 * unit, r1: 0.008 * unit, sides: 3, caps: false, wood)
        }
        archBox(st, -hx * 0.3 * rs(i, 7), H + 0.03 * unit, -hz * 0.4 * rs(i, 8), 0.05 * unit, 0.03 * unit,
                0.04 * unit, CraftFinish(SIMD3(0.6, 0.6, 0.62), gloss: 0.5))
        top = H + 0.22 * unit
      }
      // Antenna with a red beacon on the taller towers.
      if style != 2 || r(i, 10) < 0.5, H > g * 2.2 * rise {
        let ant = 0.25 * unit * (0.6 + r(i, 11))
        mesh.rod(st.at(0, top, 0), st.at(0, top + ant, 0), r0: 0.01 * unit, r1: 0.004 * unit, sides: 4, caps: false,
                 CraftFinish(SIMD3(0.7, 0.7, 0.72), gloss: 0.8))
        mesh.sphere(st.at(0, top + ant, 0), 0.016 * unit, rows: 3, sides: 5) { _ in
          CraftFinish(SIMD3(1, 0.15, 0.1), gloss: 0.3, glow: 1)
        }
      }
    }
  }

  // MARK: Lattice Tower

  func latticeTower() {
    let gap = size * 1.5
    let levels: [Float] = [0, 0.13, 0.27, 0.42, 0.58, 0.75, 0.94]
    for (i, s) in stations(every: gap, offset: size * 0.6) {
      let smp = path.at(s)
      let st = archSite(smp)
      let u = girth(smp) * archRise(s, reach: 2.5)
      let iron = vary(ink, i, hue: 0.01, sat: 0.08, val: 0.06)
      let f = CraftFinish(iron, gloss: 0.5)
      let fl = CraftFinish(Self.tone(iron, v: 0.85), gloss: 0.45)
      let Ht = 3.0 * u
      let Bt = 0.06 * u
      func halfOf(_ t: Float, _ uu: Float) -> Float { (0.06 + 0.44 * pow(1 - t, 2.3)) * uu }
      func halfAt(_ t: Float) -> Float { halfOf(t, u) }
      let corners: [(Float, Float)] = [(1, 1), (-1, 1), (-1, -1), (1, -1)]
      func leg(_ c: Int, _ t: Float) -> Vec3 {
        let h = halfAt(t)
        return st.at(corners[c].0 * h, t * Ht, corners[c].1 * h)
      }
      // Four splayed legs curving in to the top.
      for c in 0 ..< 4 {
        let pts = (0 ... 10).map { leg(c, Float($0) / 10 * 0.94) }
        mesh.tube(pts, radii: pts.indices.map { 0.04 * u * (1 - 0.6 * Float($0) / 10) }, sides: 5, caps: false) { _, _ in f }
        archBox(leg(c, 0), st.f, st.u, st.s, 0.07 * u, 0.04 * u, 0.07 * u, CraftFinish(SIMD3(0.62, 0.6, 0.56)))
      }
      // X bracing and ties between the levels, face by face.
      for k in 0 ..< levels.count - 1 {
        let t0 = levels[k], t1 = levels[k + 1]
        let rr = 0.011 * u * (1 - 0.5 * t0)
        for c in 0 ..< 4 {
          let d = (c + 1) % 4
          if k > 0 {
            mesh.rod(leg(c, t0), leg(d, t1), r0: rr, r1: rr, sides: 3, caps: false, fl)
            mesh.rod(leg(d, t0), leg(c, t1), r0: rr, r1: rr, sides: 3, caps: false, fl)
          }
          mesh.rod(leg(c, t1), leg(d, t1), r0: rr * 1.2, r1: rr * 1.2, sides: 4, caps: false, f)
        }
      }
      // Arches between the legs at the foot, as at the Champ de Mars.
      for c in 0 ..< 4 {
        let d = (c + 1) % 4
        let a = leg(c, 0.02), b = leg(d, 0.02)
        let top = levels[1] * Ht * 0.92
        let arc = (0 ... 8).map { k -> Vec3 in
          let t = Float(k) / 8
          let ph = t * .pi
          let p = a + (b - a) * t
          let into = halfAt(0.02) - halfAt(levels[1] * 0.95 * sin(ph))
          let mid = st.o + st.u * simd_dot(p - st.o, st.u)
          let inward = simd_length(p - mid) > 1e-6 ? simd_normalize(mid - p) : st.f
          return p + st.u * (sin(ph) * top * 0.95) + inward * (into * 0.7 * sin(ph))
        }
        mesh.tube(arc, radii: [0.02 * u], sides: 4, caps: false) { _, _ in f }
      }
      // Platforms, a lantern and a beacon at the top.
      for (t, w) in [(levels[1], Float(1.12)), (levels[4], 1.25)] {
        let h = halfAt(t) * w
        archBox(st, 0, t * Ht + 0.02 * u, 0, h, 0.022 * u, h, CraftFinish(Self.tone(iron, v: 0.7), gloss: 0.4))
        for (dx, dz) in corners {
          mesh.sphere(st.at(dx * h, t * Ht + 0.05 * u, dz * h), 0.012 * u, rows: 2, sides: 4) { _ in f }
        }
      }
      let yTop = 0.94 * Ht
      archBox(st, 0, yTop + 0.03 * u, 0, Bt * 1.4, 0.03 * u, Bt * 1.4, f)
      mesh.lathe(base: smp.p, axis: st.u, profile: [(Bt * 0.9, yTop + 0.06 * u), (Bt * 0.9, yTop + 0.16 * u),
                                                    (Bt * 0.5, yTop + 0.2 * u)], sides: 6) { k in
        k == 1 ? CraftFinish(SIMD3(1, 0.85, 0.55), gloss: 0.3, glow: 0.7) : CraftFinish(SIMD3(1, 0.8, 0.45), glow: 0.6)
      }
      mesh.rod(st.at(0, yTop + 0.2 * u, 0), st.at(0, Ht + 0.32 * u, 0), r0: 0.012 * u, r1: 0.004 * u, sides: 4,
               caps: false, f)
      mesh.sphere(st.at(0, Ht + 0.32 * u, 0), 0.02 * u, rows: 3, sides: 5) { _ in
        CraftFinish(SIMD3(1, 0.2, 0.12), gloss: 0.3, glow: 1)
      }

      // A lattice girder to the next tower at the first platform.
      let sn = s + gap
      guard sn <= path.length else { continue }
      let smpN = path.at(sn)
      let stN = archSite(smpN)
      let uN = girth(smpN) * archRise(sn, reach: 2.5)
      let yA = levels[1] * Ht + 0.04 * u, yB = levels[1] * 3.0 * uN + 0.04 * uN
      let wA = halfAt(levels[1]) * 0.6, wB = halfOf(levels[1], uN) * 0.6
      let gh = 0.16 * (u + uN) * 0.5
      let panels = 6
      func chord(_ z: Float, _ top: Bool, _ t: Float) -> Vec3 {
        let a = st.o + st.u * (yA + (top ? gh : 0)) + st.s * (z * wA)
        let b = stN.o + stN.u * (yB + (top ? gh : 0)) + stN.s * (z * wB)
        return a + (b - a) * t
      }
      let gr = 0.012 * u
      for z in [Float(-1), 1] {
        for top in [false, true] {
          mesh.rod(chord(z, top, 0), chord(z, top, 1), r0: gr * 1.4, r1: gr * 1.4, sides: 4, caps: false, f)
        }
        for k in 0 ..< panels {
          let t0 = Float(k) / Float(panels), t1 = Float(k + 1) / Float(panels)
          let up = k % 2 == 0
          mesh.rod(chord(z, !up, t0), chord(z, up, t1), r0: gr, r1: gr, sides: 3, caps: false, fl)
        }
      }
      for k in 0 ... panels {
        let t = Float(k) / Float(panels)
        mesh.rod(chord(-1, true, t), chord(1, true, t), r0: gr, r1: gr, sides: 3, caps: false, fl)
      }
    }
  }

  // MARK: Stone Lanterns

  func stoneLanterns() {
    let gap = size * 1.6
    let granite = SIMD3<Float>(0.6, 0.58, 0.54)
    let mossC = SIMD3<Float>(0.22, 0.34, 0.1)
    for (i, s) in stations(every: gap, offset: size * 0.5) {
      let smp = path.at(s)
      let st0 = archSite(smp)
      let u = girth(smp) * archRise(s, reach: 2.5) * 1.25
      for (j, side) in [Float(-1), 1].enumerated() {
        let id = i * 2 + j
        let st = ArchSite(o: st0.at(rs(id, 1) * 0.08 * size, 0, side * 0.62 * size * archRise(s, reach: 2.5)),
                          f: st0.f, u: st0.u, s: st0.s)
        let stoneC = vary(inkIsNeutral ? ink : Self.mix(granite, ink, 0.4), id, hue: 0.01, sat: 0.1, val: 0.08)
        let stone = CraftFinish(stoneC, gloss: 0.12)
        let worn = CraftFinish(Self.tone(stoneC, v: 0.82), gloss: 0.1)
        let light = Self.mix(SIMD3<Float>(1, 0.72, 0.36), Self.tone(ink, s: 0.6, v: 1.4), inkIsNeutral ? 0 : 0.25)
        let mossF = CraftFinish(vary(mossC, id, hue: 0.03, val: 0.15), gloss: 0.05, skin: .velvet, amount: 0.7)
        let yukimi = r(id, 2) < 0.3
        let o = st.o
        var y: Float
        let ph = Float.pi / 6 + r(id, 3) * 0.3
        if yukimi {
          // Yukimi: three curved legs under a wide roof, low to the ground.
          let (e1, e2) = CraftMesh.basis(st.u)
          for k in 0 ..< 3 {
            let a = Float(k) / 3 * 2 * .pi + ph
            let out = e1 * cos(a) + e2 * sin(a)
            let pts = [o + out * 0.22 * u, o + out * 0.2 * u + st.u * 0.14 * u, o + out * 0.12 * u + st.u * 0.3 * u]
            mesh.tube(pts, radii: [0.04 * u, 0.035 * u, 0.04 * u], sides: 6, caps: true) { _, _ in stone }
          }
          y = 0.3 * u
          mesh.lathe(base: o, axis: st.u, profile: [(0.0001, y), (0.2 * u, y), (0.2 * u, y + 0.05 * u),
                                                    (0.0001, y + 0.05 * u)], sides: 6, phase: ph) { _ in worn }
          y += 0.05 * u
        } else {
          // Kasuga: base, a tall post with a collar, the middle platform.
          mesh.lathe(base: o, axis: st.u, profile: [(0.0001, 0), (0.2 * u, 0), (0.2 * u, 0.07 * u),
                                                    (0.15 * u, 0.12 * u), (0.0001, 0.12 * u)], sides: 6,
                     phase: ph) { _ in worn }
          mesh.lathe(base: o, axis: st.u, profile: [(0.075 * u, 0.12 * u), (0.068 * u, 0.4 * u), (0.085 * u, 0.42 * u),
                                                    (0.085 * u, 0.45 * u), (0.065 * u, 0.47 * u),
                                                    (0.06 * u, 0.68 * u)], sides: 8) { _ in stone }
          y = 0.68 * u
          mesh.lathe(base: o, axis: st.u, profile: [(0.0001, y), (0.08 * u, y), (0.16 * u, y + 0.06 * u),
                                                    (0.16 * u, y + 0.1 * u), (0.0001, y + 0.1 * u)], sides: 6,
                     phase: ph) { _ in worn }
          y += 0.1 * u
        }
        // The light box: a glowing core behind six stone posts, a frame above.
        let hb = 0.2 * u
        let core = yukimi ? 0.1 * u : 0.085 * u
        mesh.lathe(base: o, axis: st.u, profile: [(0.0001, y), (core, y), (core, y + hb), (0.0001, y + hb)], sides: 6,
                   phase: ph) { _ in CraftFinish(light, gloss: 0.2, glow: 0.95) }
        let (e1, e2) = CraftMesh.basis(st.u)
        let pr = yukimi ? 0.13 * u : 0.11 * u
        for k in 0 ..< 6 {
          let a = Float(k) / 6 * 2 * .pi + ph
          let out = e1 * cos(a) + e2 * sin(a)
          archBox(o + out * pr + st.u * (y + hb * 0.5), st.u, out, simd_cross(st.u, out), hb * 0.5, 0.02 * u,
                  0.02 * u, stone)
        }
        mesh.lathe(base: o, axis: st.u, profile: [(0.0001, y + hb), (pr + 0.04 * u, y + hb),
                                                  (pr + 0.04 * u, y + hb + 0.04 * u), (0.0001, y + hb + 0.04 * u)],
                   sides: 6, phase: ph) { _ in worn }
        y += hb + 0.04 * u
        // The roof: a flared hexagonal cap with upturned corners (warabite), moss on it.
        let R = yukimi ? 0.36 * u : 0.27 * u
        mesh.lathe(base: o, axis: st.u, profile: [(0.0001, y), (R, y), (R * 1.04, y + 0.035 * u),
                                                  (R * 0.8, y + 0.06 * u), (R * 0.45, y + 0.15 * u),
                                                  (0.1 * u, y + 0.22 * u), (0.0001, y + 0.22 * u)],
                   sides: 6, phase: ph) { _ in worn }
        for k in 0 ..< 6 {
          let a = Float(k) / 6 * 2 * .pi + ph
          let out = e1 * cos(a) + e2 * sin(a)
          mesh.sphere(o + out * (R * 1.04) + st.u * (y + 0.05 * u), 0.035 * u, rows: 3, sides: 5) { _ in stone }
        }
        for k in 0 ..< 3 where r(id, 10 + k) < 0.75 {
          let a = r(id, 20 + k) * 2 * .pi
          let rr = R * (0.35 + 0.35 * r(id, 30 + k))
          let hgt = y + 0.06 * u + (R * 0.8 - rr) / (R * 0.8 - 0.1 * u) * 0.16 * u
          mesh.sphere(o + (e1 * cos(a) + e2 * sin(a)) * rr + st.u * (hgt + 0.01 * u), 0.08 * u * (0.7 + 0.6 * r(id, 40 + k)),
                      axis: st.u, stretch: 0.35, rows: 3, sides: 7) { _ in mossF }
        }
        y += 0.22 * u
        // Hōju: the jewel on top.
        mesh.lathe(base: o, axis: st.u, profile: [(0.04 * u, y), (0.05 * u, y + 0.03 * u), (0.03 * u, y + 0.05 * u),
                                                  (0.055 * u, y + 0.09 * u), (0.03 * u, y + 0.14 * u),
                                                  (0.0001, y + 0.17 * u)], sides: 7) { _ in stone }
        // Moss at the foot.
        mesh.sphere(o + st.f * (0.12 * u * rs(id, 50)) + st.s * (0.15 * u), 0.08 * u, axis: st.u, stretch: 0.3,
                    rows: 3, sides: 7) { _ in mossF }
      }
    }
  }
}
