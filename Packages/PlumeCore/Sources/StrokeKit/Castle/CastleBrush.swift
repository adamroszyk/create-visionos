// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// The Castle brushes (Plume's own, `PlumeCastle`): every change to the stroke rebuilds the whole piece from the
// knot positions, the stroke's seed, size and colour. That keeps the Tilt Brush rule that geometry is a pure
// function of the saved control points, so a castle reloads exactly as it was drawn, while the piece grows and
// re-plans live under the hand (a wall gains merlons, a tower rises, a village adds houses).

import simd
import PlumeMath
import BrushKit

enum CastleRegistration {
  static let maker: BrushFactory.Maker? = { desc, xf, color, sizePS, seed, mode in
    CastleBrush(desc: desc, xf: xf, color: color, sizePS: sizePS, seed: seed, mode: mode)
  }
}

public final class CastleBrush: GeometryBrush {
  public let piece: CastlePiece
  /// The first control point's orientation: which way a piece drawn straight up faces.
  private var startOrientation: Quat
  /// How many elements (merlons, bricks, houses, knights, rungs...) the piece has grown so far, roughly: the
  /// stroke controller plays a sound each time this goes up. 0 while nothing is built.
  public private(set) var beats = 0

  public init(desc: BrushDescriptor, xf: TrTransform, color: SIMD4<Float>, sizePS: Float,
              seed: Int32, mode: BrushMode) {
    if case .castle(let p) = desc.geometryConfig { piece = p } else { piece = .wall }
    startOrientation = xf.rotation
    super.init(desc: desc, canBatch: true, upperBoundVertsPerKnot: 1, doubleSided: false, smoothPositions: false,
               layout: Self.makeVertexLayout(), xf: xf, color: color, sizePS: sizePS, seed: seed, mode: mode)
  }

  static func makeVertexLayout() -> VertexLayout {
    var l = VertexLayout()
    l.useNormals = true
    l.useColors = true
    l.texcoord0 = TexcoordInfo(size: 2, semantic: .xyIsUv)
    return l
  }

  public override var vertexLayout: VertexLayout { Self.makeVertexLayout() }

  /// Knots a quarter module apart: enough to follow a hand, few enough to rebuild every frame.
  public override func spawnInterval(pressure01: Float) -> Float { baseSizeLS * 0.25 }

  /// A castle piece is one stroke however big it gets; only the hard vertex limit ends it.
  public override func shouldCurrentLineEnd() -> Bool { isOutOfVerts() }

  public override func resetBrushForPreview(_ localPointerXf: TrTransform) {
    super.resetBrushForPreview(localPointerXf)
    startOrientation = localPointerXf.rotation
  }

  public override func controlPointsChanged(_ iKnot0: Int) {
    // The hover preview stays empty: a ghost tower under the fingertip would hide what you are about to build on.
    guard !previewMode else {
      beats = 0
      geometry.numVerts = 0
      geometry.setTriIndexCount(0)
      return
    }
    let points = knots.map(\.point.position)
    let mesh = Self.build(piece, points: points, module: baseSizeLS,
                          color: SIMD3(Float(color.x), Float(color.y), Float(color.z)) / 255,
                          seed: rng.seed, orientation: startOrientation)
    mesh.write(to: &geometry)
    geometry.numVerts = mesh.positions.count  // texcoords padded with zeros
    beats = mesh.positions.isEmpty ? 0 : Self.beats(piece, points: points, module: baseSizeLS)
  }

  /// `beats` for a stroke along `points`.
  static func beats(_ piece: CastlePiece, points: [Vec3], module: Float) -> Int {
    let path = CastlePath(points)
    let measure: Float
    if piece == .ladder {
      measure = simd_distance(path.first, path.last)
    } else if piece.growsUpwards {
      measure = path.maxY - path.minY
    } else {
      measure = path.groundLength
    }
    return 1 + Int(measure / (piece.beatSpacing * max(module, 1e-3)))
  }

  /// Which way a single piece (a chapel, a tower, a well, a shack) faces: the way the hand moved sideways during the
  /// stroke when it moved at least half a module (draw a tower leaning a little towards where its door should be,
  /// or drag a tap that way), else the way the pointer pointed when you pinched, which is what the hover preview
  /// shows. Runs and loops follow their own path instead.
  static func facing(_ piece: CastlePiece, points: [Vec3], module: Float, orientation: Quat) -> Vec3 {
    let fallback = CastleMesh.horizontal(orientation.act(Vec3(0, 0, 1)))
    switch piece.spec.gesture {
    case .up, .point:
      guard let a = points.first, let b = points.last else { return fallback }
      let drift = Vec3(b.x - a.x, 0, b.z - a.z)
      // Upright pieces need a deliberate lean (a module), so the wobble of a hand drawing upwards does not spin them.
      let threshold: Float = piece.spec.gesture == .point ? 0.5 : 1.0
      return simd_length(drift) >= threshold * max(module, 1e-3) ? simd_normalize(drift) : fallback
    default:
      return fallback
    }
  }

  /// The piece for a stroke: `points` in canvas space, `module` the brush size in canvas units, `color` gamma RGB.
  static func build(_ piece: CastlePiece, points: [Vec3], module: Float, color: SIMD3<Float>, seed: Int32,
                    orientation: Quat) -> CastleMesh {
    // A level piece is built flat at its first point's height; how far each later point rose above that is the
    // hand's "taller here" gesture (StrokeController keeps it). Strokes saved before that are flat: no change.
    var flat = points
    var rise: [Float] = []
    if piece.grounding == .level, let y0 = points.first?.y {
      rise = points.map { $0.y - y0 }
      for i in flat.indices { flat[i].y = y0 }
    }
    var b = CastleBuilder(path: CastlePath(flat), u: max(module, 1e-3), color: color, seed: seed,
                          facing: facing(piece, points: flat, module: module, orientation: orientation))
    b.build(piece)
    if piece.spec.respondsToLift, rise.contains(where: { abs($0) > 1e-4 }) {
      b.mesh.stretchUp(ground: b.path.minY, along: flat, rise: rise, module: b.u)
    }
    if piece.grounding != .free { b.mesh.shadeContact(ground: b.path.minY, module: b.u) }
    return b.mesh
  }
}
