// Copyright 2026 100visionapps. Portions derived from Tilt Brush, Copyright 2020 Google LLC.
// Licensed under the Apache License, Version 2.0. See LICENSE and NOTICE.
//
// Port of Assets/Scripts/Brushes/CandyCane.cs: `numGrossParents` parents twist around the
// stroke; each of them (the same brush, one recursion level down) carries one fine strand per
// cane colour.

import Foundation
import simd
import PlumeMath
import BrushKit

enum CandyCaneRegistration {
  static let maker: BrushFactory.Maker? = { desc, xf, color, sizePS, seed, mode in
    CandyCane(desc: desc, xf: xf, color: color, sizePS: sizePS, seed: seed, mode: mode)
  }
}

public final class CandyCane: ParentBrush {
  // Serialized prefab parameters.
  public let config: GeometryConfig.CandyCane

  public override init(desc: BrushDescriptor, xf: TrTransform, color: SIMD4<Float>, sizePS: Float,
                       seed: Int32, mode: BrushMode) {
    var c = GeometryConfig.CandyCane()
    if case .candyCane(let cfg) = desc.geometryConfig { c = cfg }
    config = c
    super.init(desc: desc, xf: xf, color: color, sizePS: sizePS, seed: seed, mode: mode)
  }

  override func maybeCreateChildrenImpl() {
    // Only create children once
    if children.count > 1 { return }

    if recursionLevel == 0 {
      let radiusMeters = config.caneGrossRadiusPct * baseSizeLS * TBUnits.unitsToMeters
      let offsetT = config.caneGrossRadiusPct * Vec3.unityRight
      for i in 0 ..< config.numGrossParents {
        let rotation = Quat.angleAxis(degrees: Float(i) * 360.0 / Float(config.numGrossParents), axis: .unityForward)
        let offset = TrTransform.T(rotation.rotate(offsetT))
        let degreesPerMeter = config.grossRotationsPerRadian / radiusMeters * 360
        initializeAndAddChild(
          PbChildWithOffset(-1, .lineTangent, offset, degreesPerMeter),
          desc,  // Recurse with same brush
          SIMD4(1, 1, 1, 1))  // Color.white
      }
    } else {
      let catalog = ChildBrushCatalog.shared
      let radiusMeters = config.caneFineRadiusPct * baseSizeLS * TBUnits.unitsToMeters
      let offsetT = config.caneFineRadiusPct * Vec3.unityRight
      for i in 0 ..< config.caneColors.count {
        let rotation = Quat.angleAxis(degrees: Float(i) * 360.0 / Float(config.caneColors.count), axis: .unityForward)
        let offset = TrTransform.T(rotation.rotate(offsetT))
        let degreesPerMeter = config.fineRotationsPerRadian / radiusMeters * 360
        let brushGuid = config.caneBrushes.isEmpty ? nil : config.caneBrushes[i % config.caneBrushes.count]
        initializeAndAddChild(
          PbChildWithOffset(-1, .lineTangent, offset, degreesPerMeter),
          brushGuid.flatMap { catalog?.descriptor(for: $0) },
          unityColor(config.caneColors[i]),
          relativeSize: config.strandSizePercent)
      }
    }
  }
}
