// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// The Craft procedural strokes: made things laid along the hand's path (rope, chain, pearls, ribbon, springs, neon,
// fairy lights). The ink colour is the material's colour; metal parts are glossy, lights glow.

import simd
import PlumeMath

extension CraftBuilder {
  // MARK: Rope

  func rope() {
    let R0 = size * 0.5
    let pitch = R0 * 3.4
    let strandColors = (0 ..< 3).map { k in tone(dh: 0.008 * Float(k - 1), v: 0.92 + 0.06 * Float(k)) }
    for k in 0 ..< 3 {
      let phase = Float(k) / 3 * 2 * .pi
      let c = strandColors[k]
      offsetTube(from: 0, to: path.length, step: pitch / 14, sides: 7, caps: true, offset: { smp in
        let R = self.girth(smp) * 0.5
        return self.around(smp, phase + smp.s / pitch * 2 * .pi) * (R * 0.5)
      }, radius: { smp in self.girth(smp) * 0.5 * 0.5 }, finish: { smp, a in
        // Fibres: fine stripes running diagonally along each strand.
        let fibre = 0.84 + 0.16 * sin((a * 4 + smp.s / R0 * 1.3) * 2 * .pi)
        return CraftFinish(c * fibre, gloss: 0.1)
      })
    }
    // Whipping: a band of dark twine at each end.
    let twine = tone(s: 0.5, v: 0.55)
    for s in [Float(0), path.length] where s == 0 ? includesStart : includesEnd {
      let smp = path.at(s)
      let R = girth(smp) * 0.5
      let inward: Float = s == 0 ? 1 : -1
      let a = smp.p + smp.t * (inward * R * 0.15), b = smp.p + smp.t * (inward * R * 0.9)
      mesh.rod(a, b, r0: R * 1.04, r1: R * 1.04, sides: 10, CraftFinish(twine, gloss: 0.2))
    }
  }

  // MARK: Chain

  func chain() {
    let Lk = size * 1.0, Wk = size * 0.6, wire = size * 0.1
    let pitch = Lk - 2 * wire * 1.6
    for (i, s) in stations(every: pitch, offset: Lk * 0.5) {
      let a = path.at(max(0, s - pitch * 0.5)), b = path.at(min(path.length, s + pitch * 0.5))
      let c = path.at(s)
      let chord = b.p - a.p
      let axis = simd_length(chord) > 1e-6 ? simd_normalize(chord) : c.t
      // Every other link turns a quarter round the chain.
      let across = CraftPath.perpendicular(i % 2 == 0 ? c.n : c.b, to: axis) ?? CraftMesh.basis(axis).0
      let half = (Lk - Wk) * 0.5, rad = Wk * 0.5 - wire
      var pts: [Vec3] = []
      let seg = 8
      for end in [Float(1), -1] {
        for k in 0 ... seg {
          let ang = Float(k) / Float(seg) * .pi - .pi / 2
          let centre = c.p + axis * (end * half)
          pts.append(centre + axis * (end * cos(ang) * rad) + across * (end * sin(ang) * rad))
        }
      }
      let shade = 0.94 + 0.12 * r(i, 1)
      mesh.tube(pts, radii: [wire], sides: 6, closed: true, caps: false, up: simd_cross(axis, across)) { _, _ in
        CraftFinish(self.ink * shade, gloss: 1)
      }
    }
  }

  // MARK: Pearls

  func pearls() {
    let thread = tone(s: 0.35, v: 0.85)
    spineTube(sides: 4, caps: false, radius: { _ in self.size * 0.03 }, finish: { _, _ in CraftFinish(thread, gloss: 0.3) })
    var s: Float = 0
    var i = 0
    var R = girth(at: 0) * 0.5 * (0.92 + 0.16 * r(0, 1))
    s = R
    while s <= path.length + R * 0.3, i < 4096, !mesh.isFull {
      let smp = path.at(min(s, path.length))
      let tint = 0.95 + 0.1 * r(i, 2)
      if inWindow(min(s, path.length)) {
        mesh.sphere(smp.p, R, axis: smp.t, rows: 7, sides: 12) { dir in
          // A faint rainbow lustre that turns with the surface.
          CraftFinish(Self.tone(self.ink, dh: 0.035 * dir.y, s: 0.85, v: tint), gloss: 0.9, skin: .iridescent, amount: 0.3)
        }
      }
      i += 1
      let next = girth(at: min(s + R * 2, path.length)) * 0.5 * (0.92 + 0.16 * r(i, 1))
      s += R + next + size * 0.04
      R = next
    }
  }

  // MARK: Satin ribbon

  func ribbon() {
    let len = path.length
    let front = ink
    let back = tone(s: 0.8, v: 1.1)
    let rows = min(400, max(4, Int(len / (size * 0.12))))
    let W0 = girth(at: 0)
    let notch = min(W0 * 0.5, len * 0.2)
    mesh.sheet(rows: rows, cols: 4, { u, w in
      let x = 2 * w - 1
      // A swallow-tail notch at both ends: the middle of each end is cut back.
      let s0 = notch * (1 - abs(x)), s1 = len - notch * (1 - abs(x))
      let smp = self.path.at(s0 + (s1 - s0) * u)
      let side = simd_cross(smp.t, smp.hand)
      let W = self.girth(smp)
      return smp.p + side * (x * W * 0.5) + smp.hand * (W * 0.07 * (x * x - 0.33))
    }, finish: { _, w in
      let x = abs(2 * w - 1)
      // Satin catches the light along its woven edges.
      return CraftFinish(x > 0.9 ? Self.tone(front, s: 0.85, v: 1.12) : front, gloss: 0.62)
    }, back: { _, _ in CraftFinish(back, gloss: 0.45) })
  }

  // MARK: Helix

  func helix() {
    let pitch = size * 3.2
    let strandR = size * 0.11
    let a = ink, b = tone(dh: 0.12, v: 0.9)
    let pairs = [tone(dh: 0.25, s: 0.8), tone(dh: 0.42, s: 0.8), tone(dh: 0.6, s: 0.8), tone(dh: 0.78, s: 0.8)]
    func radius(_ smp: CraftPath.Sample) -> Float { girth(smp) * 0.55 }
    for (k, c) in [(0, a), (1, b)] {
      let phase = Float(k) * .pi
      offsetTube(from: 0, to: path.length, step: pitch / 26, sides: 7, offset: { smp in
        self.around(smp, phase + smp.s / pitch * 2 * .pi) * radius(smp)
      }, radius: { _ in strandR }, finish: { _, _ in CraftFinish(c, gloss: 0.55) })
    }
    for (i, s) in stations(every: pitch / 10, offset: pitch / 20) {
      let smp = path.at(s)
      let ang = s / pitch * 2 * .pi
      let p0 = smp.p + around(smp, ang) * radius(smp), p1 = smp.p + around(smp, ang + .pi) * radius(smp)
      let mid = (p0 + p1) * 0.5
      let pair = Int(r(i, 1) * 4) % 4
      let flip = r(i, 2) > 0.5
      let c0 = pairs[flip ? pair : (pair ^ 1)], c1 = pairs[flip ? (pair ^ 1) : pair]
      mesh.rod(p0, mid, r0: size * 0.045, r1: size * 0.045, sides: 5, caps: false, CraftFinish(c0, gloss: 0.35))
      mesh.rod(mid, p1, r0: size * 0.045, r1: size * 0.045, sides: 5, caps: false, CraftFinish(c1, gloss: 0.35))
    }
  }

  // MARK: Spring

  func spring() {
    // Pressing harder squeezes the coils together; a light touch stretches them out.
    func pitch(_ smp: CraftPath.Sample) -> Float { size * (0.28 + 0.45 * (1 - min(max(smp.pressure, 0), 1))) }
    let wire = size * 0.075
    // Integrate the turning angle along the spine so a pitch change never makes the coil jump.
    var points: [Vec3] = [], arcs: [Float] = [], frames: [Vec3] = []
    var angle: Float = 0
    var s: Float = 0
    var prev = path.at(0)
    while s <= path.length, points.count < 20_000 {
      let smp = path.at(s)
      angle += (smp.s - prev.s) / pitch(smp) * 2 * .pi
      points.append(smp.p + around(smp, angle) * (girth(smp) * 0.45))
      arcs.append(s)
      frames.append(smp.t)
      prev = smp
      s += pitch(smp) / 16
    }
    guard let range = windowIndices(arcs) else { return }
    strandTube(range: range, count: points.count, point: { points[$0] }, frame: { frames[$0] }, radius: { _ in wire },
               sides: 6) { _, _ in CraftFinish(self.ink, gloss: 1) }
  }

  // MARK: Neon tube

  func neon() {
    let r0 = size * 0.5
    let len = path.length
    let lit = Self.mix(ink, Self.white, 0.08)
    let electrode = min(r0 * 1.8, len * 0.3)
    offsetTube(from: electrode * 0.6, to: len - electrode * 0.6, step: size * 0.3, sides: 10, offset: { _ in .zero },
               radius: { _ in r0 }, finish: { _, _ in CraftFinish(lit, gloss: 0.8, glow: 1) })
    let metal = SIMD3<Float>(0.3, 0.3, 0.32)
    for (s0, s1) in [(Float(0), electrode), (len - electrode, len)] where s1 > s0 && (s0 == 0 ? includesStart : includesEnd) {
      offsetTube(from: s0, to: s1, step: size * 0.3, sides: 10, offset: { _ in .zero }, radius: { _ in r0 * 1.12 },
                 finish: { _, _ in CraftFinish(metal, gloss: 1) })
    }
    // Clips that hold the tube to its wall, every few hand-spans.
    for (_, s) in stations(every: max(size * 10, 2.6), offset: max(size * 5, 1.3), endMargin: electrode * 2) {
      let smp = path.at(s)
      mesh.rod(smp.p - smp.t * (r0 * 0.35), smp.p + smp.t * (r0 * 0.35), r0: r0 * 1.25, r1: r0 * 1.25, sides: 10,
               CraftFinish(metal, gloss: 1))
    }
  }

  // MARK: Lightning

  func lightning() {
    let seg = size * 0.55
    let core = Self.mix(ink, Self.white, 0.35)
    var pts: [Vec3] = [], arcs: [Float] = []
    let stations = path.stations(every: seg)
    for (k, s) in stations.enumerated() {
      let smp = path.at(s)
      let amp: Float = k == 0 ? 0 : seg * 0.75
      let p = smp.p + (smp.n * rs(k, 1) + smp.b * rs(k, 2)) * amp
      if let last = pts.last {
        // One midpoint displacement between stations for a finer jag.
        let m = path.at(s - seg * 0.5)
        pts.append((last + p) * 0.5 + (m.n * rs(k, 3) + m.b * rs(k, 4)) * (seg * 0.22))
        arcs.append(s - seg * 0.5)
      }
      pts.append(p)
      arcs.append(s)
    }
    let end = path.last
    if let last = pts.last, simd_distance(last, end) > seg * 0.1 {
      pts.append(end)
      arcs.append(path.length)
    }
    guard pts.count >= 2 else { return }
    // Thinner at the very start and over the last few sizes before the tip.
    let len = path.length
    let radii = arcs.map { s -> Float in
      self.size * 0.07 * (0.55 + 0.45 * min(1, s / self.size + 0.3) * min(1, (len - s) / (self.size * 3) + 0.3))
    }
    if let range = windowIndices(arcs) {
      strandTube(range: range, count: pts.count, point: { pts[$0] }, frame: { _ in self.path.at(0).n },
                 radius: { radii[$0] }, sides: 5) { _, _ in CraftFinish(core, gloss: 0.2, glow: 1) }
    }
    // Forks.
    for (k, s) in stations.enumerated() where k > 0 && r(k, 5) > 0.7 && inWindow(s) {
      let smp = path.at(s)
      var dir = simd_normalize(smp.t * 0.7 + (smp.n * rs(k, 6) + smp.b * rs(k, 7)) * 0.9)
      var p = pts[min(pts.count - 1, k * 2)]
      var branch = [p]
      let n = 3 + Int(r(k, 8) * 4)
      for j in 0 ..< n {
        let (e1, e2) = CraftMesh.basis(dir)
        p += dir * (seg * 0.5) + (e1 * rs(k * 9 + j, 9) + e2 * rs(k * 9 + j, 10)) * (seg * 0.25)
        branch.append(p)
        dir = simd_normalize(dir + (e1 * rs(k * 9 + j, 11) + e2 * rs(k * 9 + j, 12)) * 0.3)
      }
      let br = branch.indices.map { size * 0.04 * (1 - 0.8 * Float($0) / Float(branch.count)) }
      mesh.tube(branch, radii: br, sides: 4) { _, _ in CraftFinish(core, gloss: 0.2, glow: 0.9) }
    }
  }

  // MARK: Fairy lights

  func fairyLights() {
    let wireC = SIMD3<Float>(0.12, 0.2, 0.13)
    let pitch = size * 0.6
    for k in 0 ..< 2 {
      let phase = Float(k) * .pi
      offsetTube(from: 0, to: path.length, step: pitch / 10, sides: 4, offset: { smp in
        self.around(smp, phase + smp.s / pitch * 2 * .pi) * (self.size * 0.03)
      }, radius: { _ in self.size * 0.025 }, finish: { _, _ in CraftFinish(wireC, gloss: 0.4) })
    }
    let warm = SIMD3<Float>(1, 0.82, 0.5)
    for (i, s) in stations(every: size * 1.1, offset: size * 0.5) {
      let smp = path.at(s)
      let hang = CraftPath.perpendicular(-Self.worldUp, to: smp.t) ?? -smp.n
      let g = girth(smp)
      let socketEnd = smp.p + hang * (size * 0.16)
      mesh.rod(smp.p, socketEnd, r0: size * 0.05, r1: size * 0.06, sides: 6, CraftFinish(wireC, gloss: 0.4))
      let bulbR = g * 0.12
      let color = inkIsNeutral ? warm : tone(dh: 0.03 * rs(i, 1), s: 0.9)
      mesh.sphere(socketEnd + hang * (bulbR * 1.3), bulbR, axis: hang, stretch: 1.45, rows: 5, sides: 8) { _ in
        CraftFinish(color, gloss: 0.7, glow: 1)
      }
    }
  }

  // MARK: Barbed wire

  func barbedWire() {
    let metal = Self.mix(SIMD3(0.55, 0.56, 0.58), ink, 0.45)
    let pitch = size * 0.7
    let wire = size * 0.05
    for k in 0 ..< 2 {
      let phase = Float(k) * .pi
      offsetTube(from: 0, to: path.length, step: pitch / 10, sides: 5, offset: { smp in
        self.around(smp, phase + smp.s / pitch * 2 * .pi) * (self.size * 0.06)
      }, radius: { _ in wire }, finish: { _, _ in CraftFinish(metal, gloss: 0.85) })
    }
    for (i, s) in stations(every: size * 1.4, offset: size * 0.6, endMargin: size * 0.3) {
      let smp = path.at(s)
      // The barb's own wrap round both strands, then four spikes.
      var ring: [Vec3] = []
      for k in 0 ..< 10 {
        let a = Float(k) / 10 * 2 * .pi
        ring.append(smp.p + around(smp, a) * (size * 0.13) + smp.t * (size * 0.05 * sin(a)))
      }
      mesh.tube(ring, radii: [wire * 0.85], sides: 4, closed: true, caps: false, up: smp.t) { _, _ in
        CraftFinish(metal, gloss: 0.85)
      }
      let spin = r(i, 1) * 6.28
      for k in 0 ..< 4 {
        let a = spin + Float(k) / 4 * 2 * .pi
        let d = around(smp, a)
        let base = smp.p + d * (size * 0.12)
        let tip = smp.p + d * (size * 0.5) + smp.t * (size * (k % 2 == 0 ? 0.12 : -0.12))
        mesh.rod(base, tip, r0: wire * 0.8, r1: wire * 0.05, sides: 4, caps: false, CraftFinish(metal, gloss: 0.85))
      }
    }
  }

  // MARK: Tentacle

  func tentacle() {
    let len = path.length
    let top = ink
    let under = tone(s: 0.45, v: 1.25)
    func radius(_ s: Float) -> Float {
      let g = girth(at: min(s, len))
      return g * 0.42 * (1 - 0.82 * min(1, s / max(len, 1e-4))) * min(1, 0.55 + s / (size * 0.6))
    }
    // The spine plus a curl at the tip, sucker side (away from the hand's up at the start) on the inside.
    var points = path.samples.map(\.p)
    var radii = path.samples.map { radius($0.s) }
    let end = path.at(len)
    if len > size {
      let curl = Self.spiral(from: end.p, dir: end.t, axis: simd_cross(end.t, -end.hand), step: radius(len) * 1.6,
                             turn: 0.5, shrink: 0.86, count: 10)
      for (k, p) in curl.enumerated().dropFirst() {
        points.append(p)
        radii.append(radius(len) * (1 - Float(k) / Float(curl.count) * 0.85))
      }
    }
    let rings = CraftMesh.rings(points, radii: radii, up: path.at(0).hand)
    mesh.tube(rings, sides: 10) { _, a in
      // Around 0 is the hand's up: the back. The underside is paler.
      let k = max(0, -cos(a * 2 * .pi))
      return CraftFinish(Self.mix(top, under, min(1, k * 1.6)), gloss: 0.62)
    }
    // Suckers in two rows along the underside, smaller towards the tip.
    var s: Float = size * 0.25
    var i = 0
    let cumulative = Self.arcLengths(points)
    while i < 400, !mesh.isFull {
      guard let idx = cumulative.firstIndex(where: { $0 >= s }) else { break }
      let ring = rings[idx]
      let rr = ring.radius
      guard rr > size * 0.03 else { break }
      for row in [Float(-1), 1] {
        let a: Float = .pi + row * 0.42
        let out = ring.u * cos(a) + ring.v * sin(a)
        let c = rr * 0.38
        let base = ring.center + out * (rr * 0.9)
        let profile: [(r: Float, h: Float)] = [(0, c * 0.05), (c * 0.55, c * 0.15), (c * 0.92, c * 0.35), (c, c * 0.55),
                                               (c * 0.82, c * 0.62), (c * 0.55, c * 0.45)]
        mesh.lathe(base: base, axis: out, profile: profile, sides: 8) { j in
          CraftFinish(j >= 4 ? Self.tone(under, v: 0.8) : under, gloss: 0.5)
        }
      }
      s += max(rr * 1.1, size * 0.08)
      i += 1
    }
  }

  static func arcLengths(_ pts: [Vec3]) -> [Float] {
    var out: [Float] = []
    var s: Float = 0
    for (i, p) in pts.enumerated() {
      if i > 0 { s += simd_distance(pts[i - 1], p) }
      out.append(s)
    }
    return out
  }

  // MARK: Bamboo

  func bamboo() {
    let len = path.length
    // Node positions: segments a little irregular in length.
    var nodes: [Float] = []
    var s = size * 1.2
    var i = 0
    while s < len - size * 0.2, i < 1000 {
      nodes.append(s)
      s += size * 2.4 * (0.85 + 0.3 * r(i, 1))
      i += 1
    }
    let cane = ink
    let nodeC = tone(dh: -0.02, v: 0.78)
    func caneR(_ smp: CraftPath.Sample) -> Float {
      let base = girth(smp) * 0.28
      // Swell a little just above each node, pinch just below it.
      var k: Float = 0
      for n in nodes where abs(smp.s - n) < size * 0.5 {
        let d = (smp.s - n) / (size * 0.5)
        k += d > 0 ? 0.08 * (1 - d) : -0.05 * (1 + d)
      }
      return base * (1 + k)
    }
    spineTube(sides: 10, radius: caneR, finish: { smp, a in
      var near: Float = 1
      for n in nodes { near = min(near, abs(smp.s - n) / (self.size * 0.6)) }
      let streak = 0.93 + 0.07 * sin(a * 2 * .pi * 7)
      return CraftFinish(Self.mix(Self.tone(cane, s: 0.9, v: 1.1), cane, min(1, near)) * streak, gloss: 0.5)
    })
    for (k, n) in nodes.enumerated() where inWindow(n) {
      let smp = path.at(n)
      let R = girth(smp) * 0.28
      mesh.rod(smp.p - smp.t * (R * 0.08), smp.p + smp.t * (R * 0.08), r0: R * 1.1, r1: R * 1.1, sides: 10,
               CraftFinish(nodeC, gloss: 0.4))
      guard r(k, 2) > 0.2 else { continue }
      // A twig of slim leaves at this node.
      let out = around(smp, r(k, 3) * 6.28)
      let twigEnd = smp.p + simd_normalize(out + smp.t * 0.8) * (size * 0.9)
      mesh.rod(smp.p + out * R, twigEnd, r0: R * 0.18, r1: R * 0.1, sides: 4, CraftFinish(nodeC, gloss: 0.3))
      let leaves = 3 + Int(r(k, 4) * 4)
      for j in 0 ..< leaves {
        let key = k * 6 + j
        let d = simd_normalize(out * 0.4 + smp.t * 0.5 + around(smp, r(key, 5) * 6.28) * 0.6)
        let leafC = tone(dh: 0.02, s: 0.95, v: 0.95 + 0.2 * r(key, 6))
        leaf(base: twigEnd, dir: d, normal: upish(smp), length: size * (1.6 + 0.8 * r(key, 7)), width: size * 0.32,
             shape: .lance, curl: -0.35, fold: 0.15, twist: 0.4 * rs(key, 8), rows: 6, cols: 2,
             finish: { u, _ in CraftFinish(Self.tone(leafC, v: 0.85 + 0.25 * u), gloss: 0.35) })
      }
    }
  }
}
