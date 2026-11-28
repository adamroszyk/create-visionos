// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// The see-through preview a Castle brush shows at the fingertip before you pinch: the piece built from a short
// sample gesture at the real size, so you can judge the scale (how tall a wall is, how big a knight) and where it
// will stand. Canvas space, like the strokes.

import simd
import PlumeMath
import BrushKit

public enum CastleGhost {
  /// A short gesture that shows `piece` at its typical scale: `base` is where it stands (canvas space), `right` the
  /// horizontal direction runs go (across the view), `module` the brush size in canvas units.
  public static func gesture(for piece: CastlePiece, at base: Vec3, right r: Vec3, module u: Float) -> [Vec3] {
    let right = CastleMesh.horizontal(r)
    let forward = Vec3(-right.z, 0, right.x)
    let up = Vec3(0, 1, 0)
    func run(_ length: Float) -> [Vec3] { line(base - right * (length / 2), base + right * (length / 2)) }
    func line(_ a: Vec3, _ b: Vec3) -> [Vec3] {
      let n = max(2, Int(simd_distance(a, b) / (0.25 * u)))
      return (0 ... n).map { a + (b - a) * (Float($0) / Float(n)) }
    }
    switch piece {
    case .wall, .brickWall: return run(4 * u)
    case .rampart: return run(6 * u)
    case .gatehouse: return run(5.5 * u)
    case .bridge: return run(8 * u)
    case .roof: return run(3 * u)
    case .village: return run(3.2 * u)
    case .knights, .trees: return [base]
    case .tower: return line(base, base + up * (5 * u))
    case .spire: return line(base, base + up * (7 * u))
    case .keep: return line(base, base + up * (6 * u))
    case .banner: return line(base, base + up * (3 * u))
    case .stairs: return line(base, base + up * (2.5 * u) + forward * (3 * u))
    case .ladder: return line(base, base + up * (4 * u) + forward * (0.8 * u))
    case .windmill: return line(base, base + up * (6 * u))
    case .chapel: return line(base, base + up * (8 * u))
    case .well, .cart, .catapult, .cavalry: return [base]
    case .tents: return run(6.8 * u)
    case .market: return run(6.4 * u)
    case .palisade: return run(5 * u)
    case .road: return run(6 * u)
    case .river: return run(7 * u)
    case .cliff: return run(6 * u)
    case .dragon:
      // Tail low on the left, rising and curling to the head on the right.
      return (0 ... 30).map { i in
        let t = Float(i) / 30
        return base + right * ((t - 0.5) * 9 * u) + up * (1.5 * u + 1.2 * u * sin(t * 2 * .pi)) + forward * (0.8 * u * cos(t * 3))
      }
    case .island, .field:
      return (0 ... 24).map { i in
        let a = Float(i) / 24 * 2 * .pi
        return base + right * (3.2 * u * cos(a)) + forward * (2.6 * u * sin(a))
      }
    default:
      switch piece.spec.gesture {
      case .run(let l), .air(let l): return run(l * u)
      case .point: return [base]
      case .up(let h): return line(base, base + up * (h * u))
      case .ramp(let h, let f): return line(base, base + up * (h * u) + forward * (f * u))
      case .loop(let rx, let rz):
        return (0 ... 24).map { i in
          let a = Float(i) / 24 * 2 * .pi
          return base + right * (rx * u * cos(a)) + forward * (rz * u * sin(a))
        }
      }
    }
  }

  /// The ghost's geometry: the piece as `gesture(...)` would build it with this stroke's seed and colour, every
  /// vertex at `alpha` (for a premultiplied-alpha, see-through draw). Empty when the piece builds nothing.
  public static func geometry(for piece: CastlePiece, at base: Vec3, right: Vec3, module: Float, color: SIMD3<Float>,
                              seed: Int32, alpha: Float = 0.45) -> GeometryPool {
    let points = gesture(for: piece, at: base, right: right, module: module)
    let facing = Vec3(-CastleMesh.horizontal(right).z, 0, CastleMesh.horizontal(right).x)
    // A turn about +Y only (from(_:to:) could flip over for a facing straight back).
    let orientation = simd_quatf(angle: atan2(facing.x, facing.z), axis: Vec3(0, 1, 0))
    let mesh = CastleBrush.build(piece, points: points, module: module, color: color, seed: seed, orientation: orientation)
    var pool = GeometryPool(layout: CastleBrush.makeVertexLayout())
    mesh.write(to: &pool)
    pool.numVerts = mesh.positions.count
    let a = UInt8(max(0, min(1, alpha)) * 255)
    for i in pool.colors.indices { pool.colors[i].w = a }
    return pool
  }
}
