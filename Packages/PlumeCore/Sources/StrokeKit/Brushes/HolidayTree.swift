// Copyright 2026 100visionapps. Portions derived from Tilt Brush, Copyright 2020 Google LLC.
// Licensed under the Apache License, Version 2.0. See LICENSE and NOTICE.
//
// Port of Assets/Scripts/Brushes/HolidayTree.cs: the stroke is the trunk; branches (this brush,
// one level down) grow from it, and fronds with twisting decorations grow from the branches.

import Foundation
import simd
import PlumeMath
import BrushKit

enum HolidayTreeRegistration {
  static let maker: BrushFactory.Maker? = { desc, xf, color, sizePS, seed, mode in
    HolidayTree(desc: desc, xf: xf, color: color, sizePS: sizePS, seed: seed, mode: mode)
  }
}

public final class HolidayTree: ParentBrush {
  // Serialized prefab parameters.
  public let config: GeometryConfig.HolidayTree

  public override init(desc: BrushDescriptor, xf: TrTransform, color: SIMD4<Float>, sizePS: Float,
                       seed: Int32, mode: BrushMode) {
    var h = GeometryConfig.HolidayTree()
    if case .holidayTree(let c) = desc.geometryConfig { h = c }
    config = h
    super.init(desc: desc, xf: xf, color: color, sizePS: sizePS, seed: seed, mode: mode)
  }

  private func descriptor(_ guid: UUID?) -> BrushDescriptor? {
    guid.flatMap { ChildBrushCatalog.shared?.descriptor(for: $0) }
  }

  override func maybeCreateChildrenImpl() {
    // TODO (original): when too many children, starve an old one in order to create another.

    let kBranchCount = 12
    let kFrondCount = 16
    if recursionLevel == 0 {
      // Trunk
      if children.isEmpty {
        initializeAndAddChild(PbChildIdentityXf(), descriptor(config.trunkBrush), config.trunkColor)
      }
      if distanceSinceLastKnotBasedChild() > config.branchFrequency
          && children.count < kBranchCount + 1 {
        let salt = children.count
        // Children 1 - 13 are the branches; early ones grow faster.
        let growthPercent = (Float(kBranchCount + 1) - Float(children.count)) / Float(kBranchCount)
        let offset =
          // Branches don't extend as quickly as the trunk
          TrTransform.S(config.branchScale * growthPercent)
          // Randomly place around the tree
          * TrTransform.R(degrees: rng.inRange(Int32(salt), 0, 360), axis: .unityForward)
          // Angle the branches backwards (away from the stroke tip)
          * TrTransform.R(degrees: 120, axis: .unityRight)
        initializeAndAddChild(
          PbChildWithOffset(knots.count - 1, .lineTangent, offset, 0),
          desc,  // Recurse with same brush
          SIMD4(1, 1, 1, 1), relativeSize: config.branchRelativeSize)
      }
    } else if recursionLevel == 1 {
      // Branch
      if children.isEmpty {
        initializeAndAddChild(PbChildIdentityXf(), descriptor(config.branchBrush), config.branchColor)
      }
      // TODO (original): would like this frequency to be higher for tinier branches
      if distanceSinceLastKnotBasedChild() > config.frondFrequency
          && children.count < kFrondCount + 1 {
        let growthPercent: Float = 1  // (kFrondCount + 1 - (float)m_children.Count) / kFrondCount;
        for deg in stride(from: -30, through: 30, by: 60) {
          let offset =
            // Fronds don't grow as quickly as the branch
            TrTransform.S(config.frondScale * growthPercent)
            * TrTransform.R(degrees: Float(deg), axis: .unityUp)
          initializeAndAddChild(
            PbChildWithOffset(knots.count - 1, .lineTangent, offset, 0),
            descriptor(config.frondBrush), config.frondColor, relativeSize: config.frondRelativeSize)
          let decoOffset = TrTransform.T(config.decoOffset)
          initializeAndAddChild(
            PbChildWithOffset(-1, .lineTangent, decoOffset, config.decoTwist),
            descriptor(config.decoBrush), SIMD4(1, 1, 1, 1), relativeSize: config.frondRelativeSize)
        }
      }
    }
  }
}
