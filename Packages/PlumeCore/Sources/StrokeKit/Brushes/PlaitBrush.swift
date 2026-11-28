// Copyright 2026 100visionapps. Portions derived from Tilt Brush, Copyright 2020 Google LLC.
// Licensed under the Apache License, Version 2.0. See LICENSE and NOTICE.
//
// Port of Assets/Scripts/Brushes/PlaitBrush.cs (Braid3): N children, each of which follows the
// same periodic path through space. Each child is offset by some phase; phases are distributed
// equally.

import Foundation
import simd
import PlumeMath
import BrushKit

enum PlaitRegistration {
  static let maker: BrushFactory.Maker? = { desc, xf, color, sizePS, seed, mode in
    PlaitBrush(desc: desc, xf: xf, color: color, sizePS: sizePS, seed: seed, mode: mode)
  }
}

public final class PlaitBrush: ParentBrush {
  static let TWOPI: Float = 2 * Mathf.pi

  final class PbChildPlait: PbChild {
    unowned let owner: PlaitBrush
    /// Phase is a number in [0, 1)
    let strand: Int
    var O: PlaitBrush { owner }

    init(owner: PlaitBrush, strand: Int) {
      self.owner = owner
      self.strand = strand
    }

    /// This is the where the magic lies.
    /// It should be some function with a period of 1.
    func somePeriodicFunction(_ t01: Float) -> Vec2 {
      if O.numStrandsValue.truncatingRemainder(dividingBy: 2) == 0 {
        // The default doesn't look very good with an even # of strands
        return Vec2(ParentMathf.sin(PlaitBrush.TWOPI * t01),
                    ParentMathf.sin(PlaitBrush.TWOPI * t01 * 1.5))
      } else {
        return Vec2(ParentMathf.sin(PlaitBrush.TWOPI * t01),
                    ParentMathf.sin(PlaitBrush.TWOPI * t01 * 2))
      }
    }

    override func calculateChildXf(_ parentKnots: [PbKnot]) -> TrTransform {
      let lastKnot = parentKnots[parentKnots.count - 1]

      let distanceMeters = lastKnot.distance * TBUnits.unitsToMeters
      let t = O.cyclesPerMeter * distanceMeters + Float(strand) / O.numStrandsValue
      // Our periodic function makes the plait look pretty square; maybe add
      // some rotation to break things up a bit?
      let rotations = (O.cyclesPerMeter * distanceMeters) * O.rotationsPerCycle

      let amplitude = lastKnot.pressuredSize / 2  // /2 because size is diameter, not radius.
      let p = somePeriodicFunction(t) * amplitude
      let action =
        TrTransform.R(degrees: rotations * 360, axis: .unityForward)
        * TrTransform.T(Vec3(p.x, p.y, 0))

      let actionInCanvasSpace = action.transformed(by: lastKnot.frame(.lineTangent))
      return actionInCanvasSpace * lastKnot.pointer
    }
  }

  // Serialized prefab parameters.
  public let config: GeometryConfig.Plait

  /// Cycles per meter per brushsize
  var cyclesPerMeter: Float { config.cyclesPerMeterAtUnitSize / baseSizeLS }
  var rotationsPerCycle: Float { config.rotationsPerCycle }
  var numStrandsValue: Float { config.numStrands }

  public override init(desc: BrushDescriptor, xf: TrTransform, color: SIMD4<Float>, sizePS: Float,
                       seed: Int32, mode: BrushMode) {
    var p = GeometryConfig.Plait()
    if case .plait(let c) = desc.geometryConfig { p = c }
    config = p
    super.init(desc: desc, xf: xf, color: color, sizePS: sizePS, seed: seed, mode: mode)
  }

  override func maybeCreateChildrenImpl() {
    // Only create children once
    if !children.isEmpty { return }
    let catalog = ChildBrushCatalog.shared
    let colors = config.colors
    if recursionLevel >= config.recursionLimit {
      var i = 0
      while Float(i) < numStrandsValue {
        initializeAndAddChild(
          PbChildPlait(owner: self, strand: i),
          config.baseBrush.flatMap { catalog?.descriptor(for: $0) }, unityColor(colors[i % colors.count]),
          relativeSize: config.childScaleFineTune / numStrandsValue)
        i += 1
      }
    } else {
      let numMiddleStrands = 3 + config.recursionLimit - recursionLevel
      for i in 0 ..< numMiddleStrands {
        initializeAndAddChild(
          PbChildPlait(owner: self, strand: i),
          desc, unityColor(colors[i % colors.count]),
          relativeSize: 0.7 * config.childScaleFineTune / Float(numMiddleStrands))
      }
    }
  }
}
