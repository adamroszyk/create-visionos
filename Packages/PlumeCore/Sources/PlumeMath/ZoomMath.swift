// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// Zoom and nesting ("infinite zoom"). Original to Plume (Tilt Brush has only a clamped world scale).
//
// Vocabulary, all in canvas-room space (Unity left-handed, decimetres; ADR 0003):
//  - `view` (`Z`): where the canvas is shown, as a canvas -> room similarity. Identity = the sketch where it was
//    painted. Zooming into a spot multiplies Z by a magnification about that spot. The room (the environment) does
//    not move: only the painting scales, like Tilt Brush's world grab.
//  - `nest` (`N`): a contraction (scale < 1) of the canvas onto itself. The picture then contains a smaller copy of
//    the whole picture, which contains a smaller copy, and so on. Level i of the picture is drawn through `Z * N^i`
//    (i > 0 nested inside, i < 0 the picture is itself a detail of a bigger copy).
//  - Because `{N^i}` is a group, `Z * N^m` shows exactly the same picture as `Z` with the levels renumbered. Wrapping
//    the view that way keeps its scale near 1 forever, so strokes are always stored at the scale they look like: the
//    zoom is unbounded and nothing loses precision.
//
// Everything here is double precision and free of Metal and ARKit; the renderer narrows to Float at the end.

import Foundation
import simd

/// Uniform scale, rotation and translation in double precision: p -> t + s R p.
public struct Sim3: Equatable, Sendable {
  public var scale: Double
  public var rotation: simd_quatd
  public var translation: SIMD3<Double>

  public init(scale: Double = 1, rotation: simd_quatd = Sim3.identityRotation, translation: SIMD3<Double> = .zero) {
    self.scale = scale
    self.rotation = rotation
    self.translation = translation
  }

  public static let identityRotation = simd_quatd(ix: 0, iy: 0, iz: 0, r: 1)
  public static let identity = Sim3()

  public static func * (a: Sim3, b: Sim3) -> Sim3 {
    Sim3(scale: a.scale * b.scale,
         rotation: simd_normalize(a.rotation * b.rotation),
         translation: a.translation + a.scale * a.rotation.act(b.translation))
  }

  public var inverse: Sim3 {
    let r = rotation.inverse
    let s = 1 / scale
    return Sim3(scale: s, rotation: r, translation: -s * r.act(translation))
  }

  public func apply(_ p: SIMD3<Double>) -> SIMD3<Double> { translation + scale * rotation.act(p) }
  public func applyVector(_ v: SIMD3<Double>) -> SIMD3<Double> { scale * rotation.act(v) }

  /// Magnifies by `k` about `pivot` (a point that stays where it is).
  public static func zoom(by k: Double, about pivot: SIMD3<Double>) -> Sim3 {
    Sim3(scale: k, translation: pivot - k * pivot)
  }

  /// `self` applied `n` times (`n < 0` applies the inverse), by repeated squaring.
  public func power(_ n: Int) -> Sim3 {
    if n == 0 { return .identity }
    var base = n < 0 ? inverse : self
    var e = abs(n)
    var result = Sim3.identity
    while e > 0 {
      if e & 1 == 1 { result = result * base }
      e >>= 1
      if e > 0 { base = base * base }
    }
    return result
  }

  /// The point this transform leaves in place: solves (I - sR) c = t. Nil for a pure translation or a rigid motion.
  public var fixedPoint: SIMD3<Double>? {
    let a = matrix_identity_double3x3 - simd_double3x3(rotation) * scale
    guard abs(a.determinant) > 1e-12 else { return nil }
    return a.inverse * translation
  }

  /// Rotation angle in [0, pi], radians.
  public var rotationAngle: Double {
    let w = min(1, abs(rotation.real))
    return 2 * acos(w)
  }

  /// `self` to the real power `t`: the one-parameter family of similarities that reaches `self` at `t = 1`, all
  /// sharing the fixed point (scale s^t, rotation angle t * theta). Nil when there is no fixed point.
  public func flow(_ t: Double) -> Sim3? {
    guard let c = fixedPoint else { return nil }
    let st = pow(scale, t)
    var q = rotation
    if q.real < 0 { q = simd_quatd(ix: -q.imag.x, iy: -q.imag.y, iz: -q.imag.z, r: -q.real) }
    let len = simd_length(q.imag)
    let rt: simd_quatd = len < 1e-12 ? Sim3.identityRotation
      : simd_quatd(angle: 2 * atan2(len, q.real) * t, axis: q.imag / len)
    return Sim3(scale: st, rotation: rt, translation: c - st * rt.act(c))
  }

  /// The 4x4 column-major matrix, computed in double and narrowed once.
  public var matrix: simd_float4x4 {
    let r = simd_double3x3(rotation) * scale
    return simd_float4x4(columns: (
      SIMD4<Float>(Float(r.columns.0.x), Float(r.columns.0.y), Float(r.columns.0.z), 0),
      SIMD4<Float>(Float(r.columns.1.x), Float(r.columns.1.y), Float(r.columns.1.z), 0),
      SIMD4<Float>(Float(r.columns.2.x), Float(r.columns.2.y), Float(r.columns.2.z), 0),
      SIMD4<Float>(Float(translation.x), Float(translation.y), Float(translation.z), 1)))
  }

  public var isFinite: Bool {
    scale.isFinite && scale > 0 && translation.x.isFinite && translation.y.isFinite && translation.z.isFinite
      && rotation.real.isFinite && rotation.imag.x.isFinite && rotation.imag.y.isFinite && rotation.imag.z.isFinite
  }

  public func isApproximately(_ o: Sim3, tolerance: Double = 1e-9) -> Bool {
    abs(scale - o.scale) <= tolerance * max(1, scale) && simd_distance(translation, o.translation) <= tolerance * max(1, scale)
      && abs(abs(simd_dot(rotation.vector, o.rotation.vector)) - 1) <= tolerance
  }
}

public extension Sim3 {
  /// From a Float `TrTransform` (the type the rest of the engine uses for poses).
  init(_ t: TrTransform) {
    self.init(scale: Double(t.scale),
              rotation: simd_normalize(simd_quatd(ix: Double(t.rotation.imag.x), iy: Double(t.rotation.imag.y),
                                                  iz: Double(t.rotation.imag.z), r: Double(t.rotation.real))),
              translation: SIMD3<Double>(Double(t.translation.x), Double(t.translation.y), Double(t.translation.z)))
  }

  var trTransform: TrTransform {
    TrTransform(translation: SIMD3<Float>(Float(translation.x), Float(translation.y), Float(translation.z)),
                rotation: simd_quatf(ix: Float(rotation.imag.x), iy: Float(rotation.imag.y), iz: Float(rotation.imag.z),
                                     r: Float(rotation.real)),
                scale: Float(scale))
  }
}

// MARK: - Nest

/// A self-similar nesting: the picture contains a copy of itself transformed by `map`, forever.
public struct NestSpec: Equatable, Sendable {
  /// The contraction of the canvas onto itself (scale strictly inside (minRatio, maxRatio)).
  public let map: Sim3
  /// The one point every level converges to: zooming in forever heads here.
  public let fixedPoint: SIMD3<Double>

  /// A copy must be visibly smaller (at least 1.25x) and not vanishingly small.
  public static let maxRatio = 0.8
  public static let minRatio = 0.02

  /// Accepts a contraction or an expansion (an expansion is inverted: the two give the same set of levels).
  /// Nil when the scale is too close to 1, too extreme, or there is no fixed point.
  public init?(map: Sim3) {
    guard map.isFinite else { return nil }
    let m = map.scale > 1 ? map.inverse : map
    guard m.scale <= Self.maxRatio, m.scale >= Self.minRatio, let c = m.fixedPoint,
          c.x.isFinite, c.y.isFinite, c.z.isFinite else { return nil }
    self.map = m
    fixedPoint = c
  }

  public var ratio: Double { map.scale }
  /// Octaves of magnification between one level and the next (2 = a quarter-size copy).
  public var octavesPerLevel: Double { -log2(map.scale) }

  /// The transform of level `i`: `N^i`.
  public func level(_ i: Int) -> Sim3 { map.power(i) }

  /// `N^t` for real `t` (smooth zoom between levels).
  public func flow(_ t: Double) -> Sim3 { map.flow(t) ?? .identity }
}

// MARK: - View

/// The zoom state of a painting: the view transform plus an optional nest. Pure value type; the render thread owns
/// the live copy.
public struct ZoomView: Equatable, Sendable {
  /// Canvas -> room transform of the main level (identity = unzoomed).
  public private(set) var view: Sim3 = .identity
  public private(set) var nest: NestSpec?
  /// Net number of levels the view has been wrapped down (positive: zoomed in past that many copies).
  public private(set) var depth = 0

  /// Without a nest the zoom stops here (float32 strokes lose their shape beyond about 1000x).
  public static let freeScaleLimits: ClosedRange<Double> = 0.05 ... 1000
  /// Below this much zoom, "Nest here" is refused (the copy would sit on top of the original).
  public static let minNestZoom = 1.25

  public init() {}

  public var scale: Double { view.scale }
  public var isIdentity: Bool { depth == 0 && view.isApproximately(.identity, tolerance: 1e-6) }
  public var hasNest: Bool { nest != nil }

  public mutating func reset() {
    view = .identity
    depth = 0
  }

  /// A new document: no view, no nest.
  public mutating func clear() {
    reset()
    nest = nil
  }

  /// Installs a nest loaded from a file (or removes it) and recentres the view.
  public mutating func setNest(_ spec: NestSpec?) {
    nest = spec
    reset()
  }

  /// Magnifies by `factor` about a point in room space.
  public mutating func zoom(by factor: Double, about pivot: SIMD3<Double>, wrap: Bool = true) {
    guard factor.isFinite, factor > 0 else { return }
    apply(Sim3.zoom(by: factor, about: pivot), wrap: wrap)
  }

  /// Composes a room-space transform (a two-hand grab, a pivot zoom) onto the view. `wrap: false` leaves the levels
  /// alone (a stroke in progress was stored against the current numbering); call `normalize()` once it ends.
  public mutating func apply(_ delta: Sim3, wrap: Bool = true) {
    guard delta.isFinite else { return }
    var d = delta
    if nest == nil {
      let next = (d * view).scale
      let limits = Self.freeScaleLimits
      if next > limits.upperBound || next < limits.lowerBound {
        // Past the end stop: keep moving and turning the world, but no further in scale.
        let ds = max(limits.lowerBound / view.scale, min(limits.upperBound / view.scale, d.scale))
        d = Sim3(scale: ds, rotation: d.rotation, translation: d.translation)
      }
    }
    view = d * view
    if wrap { normalize() }
  }

  /// "Nest here": what is on screen now becomes the whole picture, nested inside itself. The copy is the one the
  /// user zoomed into, so afterwards the view returns to identity and shows the same image with the nesting added.
  /// Returns false (nothing changes) if the zoom is too small to place a copy.
  @discardableResult
  public mutating func nestHere() -> Bool {
    guard abs(log(view.scale)) >= log(Self.minNestZoom), let spec = NestSpec(map: view.inverse) else { return false }
    nest = spec
    reset()
    return true
  }

  /// Zooms in (`periods > 0`) or out along the nest by a real number of levels, about the nest's fixed point, so a
  /// loop of exactly one level is seamless. No effect without a nest.
  public mutating func advance(periods: Double, wrap: Bool = true) {
    guard let nest, periods != 0 else { return }
    view = view * nest.flow(-periods)
    if wrap { normalize() }
  }

  /// Keeps the scale near 1: with a nest by renumbering levels (the picture is unchanged), without one by clamping.
  public mutating func normalize() {
    guard let nest else {
      let limits = Self.freeScaleLimits
      if view.scale > limits.upperBound || view.scale < limits.lowerBound {
        let k = max(limits.lowerBound, min(limits.upperBound, view.scale)) / view.scale
        view = Sim3.zoom(by: k, about: .zero) * view
      }
      return
    }
    // scale(Z * N^m) = scale(Z) * ratio^m: pick m that brings it closest to 1.
    let m = -Int((log(view.scale) / log(nest.ratio)).rounded())
    if m != 0 {
      view = view * nest.level(m)
      depth += m
    }
  }
}

// MARK: - Level selection

public enum NestLevels {
  /// Which levels to draw this frame, outermost first. Level 0 (the main picture) is always included.
  ///
  /// - Parameters:
  ///   - contentCenter, contentRadius: a sphere around the sketch in canvas space.
  ///   - eye: the viewer in room space.
  ///   - focalPixels: vertical focal length in pixels (`proj[1][1] * height / 2`).
  ///   - minPixels: a level whose sphere would be smaller than this on screen is dropped.
  ///   - maxOuter, maxInner, maxLevels: caps on levels outside, inside and in total.
  ///   - costPerLevel, budget: draw cost of one level (vertices) and the most to spend on all levels; the
  ///     largest-looking levels win.
  public static func select(nest: NestSpec, view: Sim3, contentCenter: SIMD3<Double>, contentRadius: Double,
                            eye: SIMD3<Double>, focalPixels: Double, minPixels: Double = 0.75,
                            maxOuter: Int = 4, maxInner: Int = 24, maxLevels: Int = 28,
                            costPerLevel: Int = 0, budget: Int = .max) -> [Int] {
    func apparent(_ i: Int) -> Double {
      let l = view * nest.level(i)
      let center = l.apply(contentCenter)
      let r = l.scale * max(contentRadius, 1e-6)
      let d = simd_distance(center, eye)
      return d <= r ? .infinity : focalPixels * r / d
    }
    var candidates: [(level: Int, size: Double)] = []
    if maxInner > 0 {
      for i in 1 ... maxInner {
        let a = apparent(i)
        if a >= minPixels { candidates.append((i, a)) }
      }
    }
    if maxOuter > 0 {
      for i in 1 ... maxOuter { candidates.append((-i, apparent(-i))) }
    }
    var allowed = max(0, maxLevels - 1)
    if costPerLevel > 0 { allowed = min(allowed, max(0, budget / costPerLevel - 1)) }
    candidates.sort { $0.size > $1.size }
    var out = [0] + candidates.prefix(allowed).map { $0.level }
    out.sort()
    return out
  }
}
