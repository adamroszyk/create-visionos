// Copyright 2026 100visionapps. Portions derived from Tilt Brush, Copyright 2020 Google LLC.
// Licensed under the Apache License, Version 2.0. See LICENSE and NOTICE.
//
// Brush factory and the load-time regeneration path (PointerScript.RecreateLineFromMemory +
// BeginLineFromMemory + UpdateLineFromStroke).

import Foundation
import simd
import PlumeMath
import BrushKit
import TiltFormat

public enum StrokeGenerationError: Error, Equatable, Sendable {
  case unknownBrush(UUID?)
  case unsupportedGeometry(String)
  case noControlPoints
}

/// Registry of brush constructors, keyed by geometry family. Each geometry port registers
/// itself here (see the `make...` functions in each builder file).
public enum BrushFactory {
  public typealias Maker = @Sendable (_ desc: BrushDescriptor, _ xf: TrTransform, _ color: SIMD4<Float>,
                                      _ sizePS: Float, _ seed: Int32, _ mode: BrushMode) -> BaseBrush

  /// Returns a brush instance for the descriptor, or nil if its geometry family is not
  /// implemented yet.
  public static func make(_ desc: BrushDescriptor, xf: TrTransform, color: SIMD4<Float>,
                          sizePS: Float, seed: Int32, mode: BrushMode) -> BaseBrush? {
    guard let maker = maker(for: desc.geometryConfig) else { return nil }
    return maker(desc, xf, color, sizePS, seed, mode)
  }

  /// Geometry families with a Swift port. Builders add themselves to this switch.
  public static func maker(for config: GeometryConfig) -> Maker? {
    switch config {
    case .quadStrip: return BrushRegistry.quadStrip
    case .flat: return BrushRegistry.flat
    case .tube: return BrushRegistry.tube
    case .spray, .lifetimeSpray: return BrushRegistry.spray
    case .geniusParticles: return BrushRegistry.particles
    case .hull: return BrushRegistry.hull
    case .concaveHull: return BrushRegistry.concaveHull
    case .square: return BrushRegistry.square
    case .slice: return BrushRegistry.slice
    case .thickGeometry: return BrushRegistry.thickGeometry
    case .square3DPrint: return BrushRegistry.square3DPrint
    case .plait: return BrushRegistry.plait
    case .snowflake: return BrushRegistry.snowflake
    case .candyCane: return BrushRegistry.candyCane
    case .holidayTree: return BrushRegistry.holidayTree
    case .castle: return BrushRegistry.castle
    case .craft: return BrushRegistry.craft
    case .unsupported: return nil
    }
  }
}

/// Per-family constructors. Each is set in the corresponding builder file; nil means
/// "not ported yet" (the renderer then draws nothing for that stroke and logs once).
public enum BrushRegistry {
  public static var quadStrip: BrushFactory.Maker? { QuadStripRegistration.maker }
  public static var flat: BrushFactory.Maker? { FlatRegistration.maker }
  public static var tube: BrushFactory.Maker? { TubeRegistration.maker }
  public static var spray: BrushFactory.Maker? { SprayRegistration.maker }
  public static var particles: BrushFactory.Maker? { ParticlesRegistration.maker }
  public static var hull: BrushFactory.Maker? { HullRegistration.maker }
  public static var concaveHull: BrushFactory.Maker? { ConcaveHullRegistration.maker }
  public static var square: BrushFactory.Maker? { SquareRegistration.maker }
  public static var slice: BrushFactory.Maker? { SliceRegistration.maker }
  public static var thickGeometry: BrushFactory.Maker? { ThickGeometryRegistration.maker }
  public static var square3DPrint: BrushFactory.Maker? { Square3DPrintRegistration.maker }
  public static var plait: BrushFactory.Maker? { PlaitRegistration.maker }
  public static var snowflake: BrushFactory.Maker? { SnowflakeRegistration.maker }
  public static var candyCane: BrushFactory.Maker? { CandyCaneRegistration.maker }
  public static var holidayTree: BrushFactory.Maker? { HolidayTreeRegistration.maker }
  public static var castle: BrushFactory.Maker? { CastleRegistration.maker }
  public static var craft: BrushFactory.Maker? { CraftRegistration.maker }
}

/// The output of regenerating one stroke.
///
/// Ordinary brushes produce one piece of geometry drawn with the stroke's own material
/// (`brush`, `geometry`). A ParentBrush (Braid3, Snowflake, CandyCane, HolidayTree) draws its
/// children with their own brushes' materials: `brush` is then the first child brush used and
/// `geometry` its pieces, and `extraParts` holds the pieces of any further child brushes.
public struct GeneratedStroke: Sendable {
  public var brush: BrushDescriptor
  public var geometry: GeometryPool
  /// Pieces drawn with a different brush than `brush`; empty except for composite brushes.
  public var extraParts: [GeometryPart] = []

  public init(brush: BrushDescriptor, geometry: GeometryPool, extraParts: [GeometryPart] = []) {
    self.brush = brush
    self.geometry = geometry
    self.extraParts = extraParts
  }

  /// Every piece with its drawing brush, primary first.
  public var parts: [GeometryPart] { [GeometryPart(brush: brush, geometry: geometry)] + extraParts }
}

public enum StrokeGenerator {
  /// Regenerates a saved stroke exactly the way Tilt Brush does on load:
  /// create the brush at cp0 with the stroke's brushScale and seed, mark it loading, feed
  /// *every* control point (cp0 included, again), apply changes, finalize for batching.
  ///
  /// - Parameters:
  ///   - brushGuid: the stroke's brush GUID as stored in the file (upgraded here via the catalog).
  ///   - simplifierDrop: optional per-CP drop mask (RdpStrokeSimplifier); nil keeps all.
  public static func regenerate(_ stroke: StrokeRecord, brushGuid: UUID?, catalog: BrushCatalog,
                                simplifierDrop: [Bool]? = nil,
                                sketchTime: @escaping () -> Double = { 0 }) throws -> GeneratedStroke? {
    guard let guid = brushGuid,
          let desc = catalog.descriptor(for: catalog.resolveForLoad(guid)) else {
      throw StrokeGenerationError.unknownBrush(brushGuid)
    }
    guard let cp0 = stroke.controlPoints.first else { throw StrokeGenerationError.noControlPoints }
    let scale = stroke.brushScale
    let xf0 = TrTransform.TRS(cp0.position, cp0.orientation, scale)
    guard let brush = BrushFactory.make(desc, xf: xf0, color: stroke.color, sizePS: stroke.brushSize,
                                        seed: stroke.seed, mode: .loading) else {
      if case .unsupported(let c) = desc.geometryConfig { throw StrokeGenerationError.unsupportedGeometry(c) }
      throw StrokeGenerationError.unsupportedGeometry("\(desc.geometryConfig) (not ported yet)")
    }
    brush.sketchTime = sketchTime
    for (i, cp) in stroke.controlPoints.enumerated() where !(simplifierDrop?[i] ?? false) {
      brush.updatePositionLS(TrTransform.TRS(cp.position, cp.orientation, scale), pressure: cp.pressure)
    }
    brush.applyChangesToVisuals()
    if brush.shouldDiscard() { return nil }
    if desc.geometryConfig.isParentBrush {
      // The parent has no geometry; its children are drawn with their own brushes.
      let parts = brush.finalizeParts()
      guard let first = parts.first else { return nil }
      return GeneratedStroke(brush: first.brush, geometry: first.geometry, extraParts: Array(parts.dropFirst()))
    }
    return GeneratedStroke(brush: desc, geometry: brush.finalizeBatchedBrush())
  }
}
