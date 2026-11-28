// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// The procedural stroke brushes (Plume's own, `PlumeCraft`): every change rebuilds the whole stroke from its knots
// (smoothed positions, the pointer's roll and the smoothed pressure), its seed, size and colour, like the Castle
// brushes. Geometry is a pure function of the saved control points, so a stroke reloads exactly as drawn, while
// leaves unfurl and links are added live under the hand. A stroke ends (and the next begins where it stopped) when
// its mesh reaches `CraftBrush.vertexLimit`, which also bounds the cost of a rebuild.

import simd
import PlumeMath
import BrushKit

enum CraftRegistration {
  static let maker: BrushFactory.Maker? = { desc, xf, color, sizePS, seed, mode in
    CraftBrush(desc: desc, xf: xf, color: color, sizePS: sizePS, seed: seed, mode: mode)
  }
}

public final class CraftBrush: GeometryBrush {
  public let kind: CraftKind
  /// Past this many vertices the stroke ends and the hand starts a new one.
  public static let vertexLimit = 36_000
  /// Chunks far behind the tip, already built: chunk index -> its mesh and the last knot it reads.
  private(set) var frozen: [Int: FrozenChunk] = [:]
  /// How many elements the stroke has grown, roughly (one per `CraftKind.beatSpacing` sizes of stroke): the stroke
  /// controller plays a growth sound each time this goes up. 0 for the hover preview.
  public private(set) var beats = 0

  public init(desc: BrushDescriptor, xf: TrTransform, color: SIMD4<Float>, sizePS: Float,
              seed: Int32, mode: BrushMode) {
    kind = desc.craftKind ?? .ivy
    super.init(desc: desc, canBatch: true, upperBoundVertsPerKnot: 1, doubleSided: false, smoothPositions: true,
               layout: Self.makeVertexLayout(), xf: xf, color: color, sizePS: sizePS, seed: seed, mode: mode)
  }

  static func makeVertexLayout() -> VertexLayout {
    var l = VertexLayout()
    l.useNormals = true
    l.useColors = true
    // x = gloss, y = glow, z = skin (CraftMesh, CraftSkin), read by the "Plume/Craft" shader.
    l.texcoord0 = TexcoordInfo(size: 3, semantic: .xyIsUv)
    return l
  }

  public override var vertexLayout: VertexLayout { Self.makeVertexLayout() }

  /// Knots about a third of the brush size apart: the spine is resampled finer, so this only has to follow the hand.
  public override func spawnInterval(pressure01: Float) -> Float { max(baseSizeLS * 0.3, 1e-3) }

  public override func resetBrushForPreview(_ localPointerXf: TrTransform) {
    super.resetBrushForPreview(localPointerXf)
    frozen.removeAll()
  }

  /// Kinds rebuilt whole every frame end sooner, so their rebuild stays cheap.
  public var strokeVertexLimit: Int { kind.isWhole ? Self.vertexLimit / 2 : Self.vertexLimit }

  public override func shouldCurrentLineEnd() -> Bool { isOutOfVerts() || numVerts > strokeVertexLimit }

  public override func controlPointsChanged(_ iKnot0: Int) {
    // A chunk reads the knots up to its own `knot` (and two past it for the spline): drop any a change reaches.
    frozen = frozen.filter { $0.value.knot + 2 < iKnot0 }
    let mesh = Self.build(kind, points: knots.map(\.smoothedPos),
                          ups: knots.map { $0.point.orientation.rotate(.unityUp) },
                          pressures: knots.map(\.smoothedPressure), size: baseSizeLS,
                          pressureMin: desc.pressureSizeMin,
                          color: SIMD3(Float(color.x), Float(color.y), Float(color.z)) / 255, seed: rng.seed,
                          preview: previewMode, cache: &frozen)
    mesh.write(to: &geometry)
    var length: Float = 0
    for i in knots.indices.dropFirst() { length += simd_distance(knots[i - 1].smoothedPos, knots[i].smoothedPos) }
    beats = previewMode ? 0 : Int(length / max(kind.beatSpacing * baseSizeLS, 1e-4))
  }

  struct FrozenChunk {
    var mesh: CraftMesh
    var knot: Int
  }

  /// The stroke for knots in canvas space: `size` is the brush size in canvas units, `color` gamma RGB.
  ///
  /// Built in chunks of `chunkLength` arc length, in order, each from the whole spine but emitting only what is
  /// anchored inside it. A chunk well behind the tip (past every reach of the tip: growth, tapers, look-ahead) whose
  /// knots have settled goes into `cache` and is reused, so a long stroke costs no more per frame than its tail.
  /// Loading builds the same chunks, so live and reloaded strokes match exactly. Kinds shaped by their whole length
  /// (`CraftKind.isWhole`) are built in one piece.
  static func build(_ kind: CraftKind, points: [Vec3], ups: [Vec3], pressures: [Float], size: Float,
                    pressureMin: Float, color: SIMD3<Float>, seed: Int32) -> CraftMesh {
    var none: [Int: FrozenChunk] = [:]
    return build(kind, points: points, ups: ups, pressures: pressures, size: size, pressureMin: pressureMin,
                 color: color, seed: seed, cache: &none)
  }

  static func build(_ kind: CraftKind, points: [Vec3], ups: [Vec3], pressures: [Float], size: Float,
                    pressureMin: Float, color: SIMD3<Float>, seed: Int32, preview: Bool = false,
                    cache: inout [Int: FrozenChunk]) -> CraftMesh {
    let step = max(size * 0.18, 1e-3)
    let path = CraftPath(points: points, ups: ups, pressures: pressures, step: step)
    func builder(_ window: Range<Float>?) -> CraftBuilder {
      let b = CraftBuilder(path: path, size: size, pressureMin: pressureMin, ink: color, seed: seed,
                           vertexBudget: vertexLimit + 4_000)
      b.anchor = points.last ?? .zero
      b.window = window
      b.drawsDab = !preview
      b.build(kind)
      return b
    }
    let chunk = chunkLength(size)
    guard !kind.isWhole, path.length > chunk else { return builder(nil).mesh }
    // Knot arc lengths along the chords: never more than along the spline, so a knot past `x` here is past it there.
    var chord: [Float] = [0]
    for i in points.indices.dropFirst() { chord.append(chord[i - 1] + simd_distance(points[i - 1], points[i])) }
    let reach = size * 7
    let count = Int(path.length / chunk) + 1
    var out = CraftMesh(vertexBudget: vertexLimit + 4_000)
    for k in 0 ..< count {
      if k < count - 1, let f = cache[k] {
        out.append(f.mesh)
        continue
      }
      let lo = Float(k) * chunk, hi = k == count - 1 ? Float.infinity : Float(k + 1) * chunk
      let m = builder(lo ..< hi).mesh
      out.append(m)
      if k < count - 1, path.length - hi > reach, let j = chord.firstIndex(where: { $0 > hi + size * 2 }),
         j + 4 < points.count {
        cache[k] = FrozenChunk(mesh: m, knot: j)
      }
    }
    return out
  }

  static func chunkLength(_ size: Float) -> Float { max(size * 4, 1e-2) }
}

extension CraftKind {
  /// Kinds whose every part depends on the stroke's whole length (one feather per stroke, a ribbon's notched ends
  /// in one sheet, a tentacle tapering over its length): rebuilt whole.
  var isWhole: Bool { self == .feather || self == .ribbon || self == .tentacle }
}
