// Copyright 2026 100visionapps. Portions derived from Tilt Brush, Copyright 2020 Google LLC.
// Licensed under the Apache License, Version 2.0. See LICENSE and NOTICE.
//
// Tests for the ParentBrush port and its four subclasses (PlaitBrush "Braid3", SnowflakeBrush,
// CandyCane, HolidayTree): Sources/StrokeKit/Brushes/{ParentBrush,PlaitBrush,SnowflakeBrush,
// CandyCane,HolidayTree}.swift, porting Assets/Scripts/Brushes/ParentBrush.cs and subclasses.

import XCTest
import simd
import PlumeMath
import BrushKit
import TiltFormat
@testable import StrokeKit

// MARK: - Helpers (private so they cannot collide with other StrokeKit test files)

private let catalog: BrushCatalog = try! BrushCatalog.bundled()
private let white = SIMD4<Float>(1, 1, 1, 1)

private func descriptor(_ name: String) -> BrushDescriptor { catalog.descriptor(named: name)! }

/// 40 control points along +X, 0.5 apart (19.5 units = 1.95 m), identity pointer, full pressure.
private func lineAlongX(count: Int = 40, step: Float = 0.5, pressure: Float = 1,
                        orientation: Quat = .identity) -> [ControlPoint] {
  (0 ..< count).map {
    ControlPoint(position: Vec3(Float($0) * step, 0, 0), orientation: orientation, pressure: pressure,
                 timestampMs: UInt32($0 * 10))
  }
}

private func drive(_ desc: BrushDescriptor, _ cps: [ControlPoint], size: Float = 1, seed: Int32 = 1,
                   color: SIMD4<Float> = white, scale: Float = 1, mode: BrushMode = .loading) -> ParentBrush {
  let cp0 = cps[0]
  let brush = BrushFactory.make(desc, xf: .TRS(cp0.position, cp0.orientation, scale), color: color, sizePS: size,
                                seed: seed, mode: mode)! as! ParentBrush
  for cp in cps { brush.updatePositionLS(.TRS(cp.position, cp.orientation, scale), pressure: cp.pressure) }
  brush.applyChangesToVisuals()
  return brush
}

private func regenerate(_ desc: BrushDescriptor, _ cps: [ControlPoint], size: Float = 1, seed: Int32 = 1,
                        color: SIMD4<Float> = white) throws -> GeneratedStroke? {
  var r = StrokeRecord(brushIndex: 0, color: color, brushSize: size, controlPoints: cps)
  r.seed = seed
  let cat = BrushCatalog(brushes: catalog.brushes.map { $0.guid == desc.guid ? desc : $0 })
  return try StrokeGenerator.regenerate(r, brushGuid: desc.guid, catalog: cat)
}

/// The geometry brushes at the bottom of a tree of ParentBrushes, in creation order.
private func leaves(_ brush: BaseBrush) -> [GeometryBrush] {
  if let p = brush as? ParentBrush { return p.children.flatMap { leaves($0.brush) } }
  return [brush as! GeometryBrush]
}

private func parentChildren(_ p: ParentBrush) -> [ParentBrush] { p.children.compactMap { $0.brush as? ParentBrush } }

private func assertEqual(_ a: Vec3, _ b: Vec3, accuracy: Float = 1e-4, _ message: String = "",
                         file: StaticString = #filePath, line: UInt = #line) {
  XCTAssertEqual(a.x, b.x, accuracy: accuracy, "x \(message)", file: file, line: line)
  XCTAssertEqual(a.y, b.y, accuracy: accuracy, "y \(message)", file: file, line: line)
  XCTAssertEqual(a.z, b.z, accuracy: accuracy, "z \(message)", file: file, line: line)
}

/// A hand-made knot list: knot 0 at the origin, knot 1 at `position` with an identity tangent frame.
private func knots(at position: Vec3, distance: Float, pressuredSize: Float) -> [ParentBrush.PbKnot] {
  let k0 = ParentBrush.PbKnot(pointer: .TRS(.zero, .identity, 1), pressuredSize: 1)
  let k1 = ParentBrush.PbKnot(pointer: .TR(position, .identity), pressuredSize: pressuredSize)
  k1.tangentFrame = .identity
  k1.distance = distance
  return [k0, k1]
}

// MARK: - ParentBrush mechanics

final class ParentBrushTests: XCTestCase {
  func testAParentBrushHasNoGeometryOfItsOwnAndIsNotBatched() {
    let b = BrushFactory.make(descriptor("Braid3"), xf: .identity, color: white, sizePS: 1, seed: 1, mode: .loading)!
    XCTAssertFalse(b.canBatch)
    XCTAssertTrue(b.alwaysRebuildPreviewBrush())
    XCTAssertEqual(b.numUsedVerts(), 1, "ParentBrush.GetNumUsedVerts is 1 plus the children's")
    XCTAssertFalse(b.shouldDiscard())
    XCTAssertFalse(b.isOutOfVerts())
    XCTAssertNil(b.currentGeometry)
    XCTAssertTrue(b.currentParts.isEmpty)
    XCTAssertEqual(b.finalizeBatchedBrush().numVerts, 0)
    let l = b.vertexLayout
    XCTAssertFalse(l.useColors || l.useNormals || l.useTangents)
    XCTAssertEqual(l.texcoord0.size, 2)
  }

  func testChildrenAppearOnTheFirstMoveAndOnlyThenDoesTheParentKeepAControlPoint() {
    let desc = descriptor("Braid3")
    let brush = BrushFactory.make(desc, xf: .identity, color: white, sizePS: 1, seed: 1, mode: .loading)! as! ParentBrush
    // The first control point repeats the start: no tangent frame yet, so no children and no keeper.
    XCTAssertFalse(brush.updatePositionLS(.identity, pressure: 1))
    XCTAssertTrue(brush.children.isEmpty)
    XCTAssertFalse(brush.updatePositionLS(.TR(Vec3(0.001, 0, 0), .identity), pressure: 1), "a hair's breadth: children exist but keep nothing")
    XCTAssertTrue(brush.updatePositionLS(.TR(Vec3(1, 0, 0), .identity), pressure: 1))
    XCTAssertEqual(brush.children.count, 5)
    // A kept control point appends a clone of the last knot.
    XCTAssertEqual(brush.knots.count, 3)
    XCTAssertEqual(brush.knots[1].distance, 1, accuracy: 1e-3)
    XCTAssertNotNil(brush.knots[1].tangentFrame)
  }

  func testChildSizeIsTheParentsSizeTimesTheRelativeSize() {
    let brush = drive(descriptor("Braid3"), lineAlongX(), size: 1)
    // childScaleFineTune 1.2 / 5 strands.
    for child in brush.children { XCTAssertEqual(child.brush.baseSizePS, 1.2 / 5, accuracy: 1e-6) }
    let big = drive(descriptor("Braid3"), lineAlongX(), size: 2)
    for child in big.children { XCTAssertEqual(child.brush.baseSizePS, 2 * 1.2 / 5, accuracy: 1e-6) }
  }

  func testChildrenAreOrdinaryNonPreviewBrushesEvenUnderAPreviewParent() {
    let brush = drive(descriptor("Braid3"), lineAlongX(count: 5), mode: .preview)
    XCTAssertTrue(brush.previewMode)
    for leaf in leaves(brush) { XCTAssertFalse(leaf.previewMode) }
  }

  func testResetForPreviewDropsTheChildren() {
    let brush = drive(descriptor("Braid3"), lineAlongX(count: 6), mode: .preview)
    XCTAssertFalse(brush.children.isEmpty)
    brush.resetBrushForPreview(.TRS(Vec3(5, 5, 5), .identity, 1))
    XCTAssertTrue(brush.children.isEmpty)
    XCTAssertEqual(brush.knots.count, 2)
    assertEqual(brush.knots[0].pointer.translation, Vec3(5, 5, 5))
    XCTAssertNil(brush.knots[1].tangentFrame)
  }

  func testUsedVertsAddUpTheChildren() {
    let brush = drive(descriptor("Braid3"), lineAlongX(count: 10))
    let sum = leaves(brush).reduce(0) { $0 + $1.numUsedVerts() }
    XCTAssertGreaterThan(sum, 0)
    XCTAssertEqual(brush.numUsedVerts(), 1 + sum)
  }

  func testAMissingChildBrushMakesNothingInsteadOfCrashing() throws {
    var d = descriptor("Braid3")
    d.geometry.params["m_baseBrush"] = .string("00000000-0000-0000-0000-00000000dead")
    XCTAssertNil(try regenerate(d, lineAlongX()), "no children: nothing to draw")
    let brush = drive(d, lineAlongX(count: 6))
    XCTAssertTrue(brush.children.isEmpty)
  }

  func testSeedsOfTheChildrenAreDerivedFromTheParentsSeedAndDiffer() {
    let a = drive(descriptor("Braid3"), lineAlongX(count: 6), seed: 77)
    let b = drive(descriptor("Braid3"), lineAlongX(count: 6), seed: 77)
    let c = drive(descriptor("Braid3"), lineAlongX(count: 6), seed: 78)
    let seedsA = a.children.map { $0.brush.randomSeed }
    XCTAssertEqual(seedsA, b.children.map { $0.brush.randomSeed })
    XCTAssertNotEqual(seedsA, c.children.map { $0.brush.randomSeed })
    XCTAssertEqual(Set(seedsA).count, 5, "every strand has its own seed")
  }

  /// A ParentBrush keeps a control point only where some child spawned geometry, and a child follows the parent's
  /// knots, so regenerating a stroke from its saved control points does not reproduce a live stroke exactly (the
  /// same is true in Tilt Brush): the pieces and their sizes agree closely, not vertex for vertex.
  func testRegeneratingFromTheKeeperControlPointsApproximatesTheLiveStroke() throws {
    let desc = descriptor("Braid3")
    // A spiral drawn in small steps (about 0.012 units; a strand spawns every ~0.044).
    let poses = (0 ..< 1500).map { i -> TrTransform in
      let a = Float(i) * 0.006
      return .TR(Vec3(2 * sin(a), 0.5 * a, 2 * cos(a)), .angleAxis(degrees: Float(i) * 0.35, axis: .unityUp))
    }
    let live = BrushFactory.make(desc, xf: .TRS(poses[0].translation, poses[0].rotation, 1), color: white, sizePS: 0.5,
                                 seed: 5, mode: .interactive)!
    func controlPoint(_ p: TrTransform, _ i: Int) -> ControlPoint {
      ControlPoint(position: p.translation, orientation: p.rotation, pressure: 1, timestampMs: UInt32(i * 11))
    }
    // PointerScript.SetControlPoint: append when the previous point was a keeper, else overwrite the head.
    var cps = [controlPoint(poses[0], 0)]
    var lastWasKeeper = true
    for (i, pose) in poses.enumerated().dropFirst() {
      let kept = live.updatePositionLS(.TRS(pose.translation, pose.rotation, 1), pressure: 1)
      if lastWasKeeper { cps.append(controlPoint(pose, i)) } else { cps[cps.count - 1] = controlPoint(pose, i) }
      lastWasKeeper = kept
      live.applyChangesToVisuals()
    }
    let liveParts = live.finalizeParts()
    // With five out-of-phase strands almost every pose is some strand's keeper ("we might be saving off every
    // control point"), but not all of them.
    XCTAssertGreaterThan(cps.count, 20)
    XCTAssertLessThan(cps.count, poses.count, "poses nobody kept are overwritten")

    let reloaded = try XCTUnwrap(try regenerate(desc, cps, size: 0.5, seed: 5))
    XCTAssertEqual(reloaded.parts.count, liveParts.count)
    let a = liveParts[0].geometry, b = reloaded.geometry
    XCTAssertEqual(Double(b.numVerts), Double(a.numVerts), accuracy: Double(a.numVerts) * 0.05)
    XCTAssertEqual(simd_distance(a.bounds!.min, b.bounds!.min), 0, accuracy: 0.5)
    XCTAssertEqual(simd_distance(a.bounds!.max, b.bounds!.max), 0, accuracy: 0.5)
  }

  // MARK: UnityPlane (SnowflakeBrush's mirror)

  func testAKnotWithoutATangentFrameFallsBackToTheToolFrame() {
    let k = ParentBrush.PbKnot(pointer: .TR(Vec3(1, 2, 3), .angleAxis(degrees: 30, axis: .unityUp)), pressuredSize: 1)
    XCTAssertNil(k.tangentFrame)
    XCTAssertEqual(k.frame(.lineTangent), k.frame(.pointer))
    k.tangentFrame = .angleAxis(degrees: 90, axis: .unityRight)
    assertEqual(k.frame(.lineTangent).forward, Quat.angleAxis(degrees: 90, axis: .unityRight).rotate(.unityForward))
    assertEqual(k.frame(.lineTangent).translation, Vec3(1, 2, 3))
    // A clone is independent: the original keeps going while the clone is the next knot.
    let c = k.clone()
    c.distance = 4
    XCTAssertEqual(k.distance, 0)
    XCTAssertEqual(c.tangentFrame, k.tangentFrame)
  }

  func testPlaneTransformAndReflection() {
    let plane = UnityPlane(normal: Vec3(1, 0, 0), distance: 0)
    let moved = TrTransform.T(Vec3(2, 0, 0)) * plane
    assertEqual(moved.normal, Vec3(1, 0, 0))
    XCTAssertEqual(moved.distance, -2, accuracy: 1e-6)  // the plane x = 2
    assertEqual(moved.reflectPoint(.zero), Vec3(4, 0, 0))
    assertEqual(moved.reflectPoint(Vec3(5, 1, 2)), Vec3(-1, 1, 2))
    // A scaled, rotated transform: the plane's image still contains the image of its points.
    let xf = TrTransform.TRS(Vec3(1, 2, 3), .angleAxis(degrees: 40, axis: Vec3(0, 1, 1).unityNormalized), 2)
    let image = xf * plane
    for p in [Vec3(0, 1, 2), Vec3(0, -3, 0.5)] {
      XCTAssertEqual(simd_dot(image.normal, xf.multiplyPoint(p)) + image.distance, 0, accuracy: 1e-4)
    }
  }

  func testReflectPoseKeepHandednessMirrorsPositionAndTwoAxesAndKeepsScale() {
    let plane = UnityPlane(normal: Vec3(1, 0, 0), distance: 0)
    let q = Quat.angleAxis(degrees: 37, axis: Vec3(0.3, 1, 0.2).unityNormalized)
    let pose = TrTransform.TRS(Vec3(3, 2, 1), q, 0.5)
    let r = plane.reflectPoseKeepHandedness(pose)
    assertEqual(r.translation, Vec3(-3, 2, 1))
    XCTAssertEqual(r.scale, 0.5, accuracy: 1e-6)
    func mirror(_ v: Vec3) -> Vec3 { Vec3(-v.x, v.y, v.z) }
    assertEqual(r.forward, mirror(pose.forward), accuracy: 1e-5)
    assertEqual(r.up, mirror(pose.up), accuracy: 1e-5)
    // "Keep handedness": the right axis is the negated mirror image, so the frame stays a rotation.
    assertEqual(r.right, -mirror(pose.right), accuracy: 1e-5)
    let m = simd_float3x3(columns: (r.right, r.up, r.forward))
    XCTAssertEqual(m.determinant, 1, accuracy: 1e-4)
  }

  func testMirrorAcrossAPlaneThroughAKnotFrame() {
    // Plane x = 0 of the knot frame; the knot is at (4, 0, 0) with its frame rotated 90 degrees about up,
    // so the plane is z = 0 in canvas space (normal = rotation * right = -Z... through (4, 0, 0)).
    let knot = ParentBrush.PbKnot(pointer: .TR(Vec3(4, 0, 0), .angleAxis(degrees: 90, axis: .unityUp)), pressuredSize: 1)
    let last = ParentBrush.PbKnot(pointer: .TR(Vec3(4, 1, 3), .identity), pressuredSize: 1)
    let child = SnowflakeBrush.PbChildKnotBasedMirror(frameKnot: 0, frame: .pointer, plane: SnowflakeBrush.kReflectionPlane)
    let xf = child.calculateChildXf([knot, last])
    assertEqual(xf.translation, Vec3(4, 1, -3), accuracy: 1e-5)
  }
}

// MARK: - PlaitBrush (Braid3)

final class PlaitBrushTests: XCTestCase {
  static let desc = descriptor("Braid3")

  func testFiveStrandsOfTheBaseBrushWithTheDescriptorColors() throws {
    guard case .plait(let cfg) = Self.desc.geometryConfig else { return XCTFail("not a plait") }
    XCTAssertEqual(cfg.numStrands, 5)
    XCTAssertEqual(cfg.colors.count, 5)
    let brush = drive(Self.desc, lineAlongX())
    XCTAssertEqual(brush.children.count, 5)
    let baseGuid = try XCTUnwrap(cfg.baseBrush)
    for (i, child) in brush.children.enumerated() {
      XCTAssertEqual(child.brush.desc.guid, baseGuid, "strand \(i) uses m_baseBrush (Icing)")
      XCTAssertTrue(child.brush is TubeBrush)
      // Colour32 -> Color (/255) -> Color32 (truncating), like Create(...).
      XCTAssertEqual(child.brush.color, unityColor32(unityColor(cfg.colors[i])), "strand \(i) colour")
    }
    XCTAssertEqual(child(brush, 0).brush.desc.name, "Icing")
  }

  private func child(_ b: ParentBrush, _ i: Int) -> ParentBrush.PbChild { b.children[i] }

  func testRegenerationDrawsOnlyWithTheChildBrushAndTheStrandsFillOnePart() throws {
    let g = try XCTUnwrap(try regenerate(Self.desc, lineAlongX()))
    XCTAssertEqual(g.brush.name, "Icing", "the stroke is drawn with its children's material")
    XCTAssertTrue(g.extraParts.isEmpty)
    XCTAssertEqual(g.parts.count, 1)
    XCTAssertGreaterThan(g.geometry.numVerts, 0)
    XCTAssertTrue(g.geometry.verifySizes())
    // Five strand colours appear in the vertex colours.
    guard case .plait(let cfg) = Self.desc.geometryConfig else { return XCTFail() }
    let expected = Set(cfg.colors.map { unityColor32(unityColor($0)) })
    XCTAssertEqual(Set(g.geometry.colors), expected)
    // The merged geometry is every strand's geometry.
    let brush = drive(Self.desc, lineAlongX())
    XCTAssertEqual(g.geometry.numVerts, leaves(brush).reduce(0) { $0 + $1.numUsedVerts() })
  }

  /// calculateChildXf worked out by hand: with an identity frame the child sits at the pointer plus the
  /// periodic function times amplitude (pressured size / 2).
  func testStrandOffsetFollowsThePeriodicFunction() {
    let brush = BrushFactory.make(Self.desc, xf: .identity, color: white, sizePS: 1, seed: 1, mode: .loading)! as! PlaitBrush
    let ks = knots(at: Vec3(5, 0, 0), distance: 5, pressuredSize: 0.4)
    // 3 cycles per meter at unit size, 0.5 m travelled: 1.5 cycles; 5 strands (odd): (sin 2 pi t, sin 4 pi t).
    for strand in 0 ..< 5 {
      let t = Double(1.5) + Double(strand) / 5
      let p = Vec3(Float(0.2 * sin(2 * Double.pi * t)), Float(0.2 * sin(4 * Double.pi * t)), 0)
      let xf = PlaitBrush.PbChildPlait(owner: brush, strand: strand).calculateChildXf(ks)
      assertEqual(xf.translation, Vec3(5, 0, 0) + p, accuracy: 1e-4, "strand \(strand)")
    }
  }

  func testEvenNumberOfStrandsUsesTheOneAndAHalfHarmonic() {
    var d = Self.desc
    d.geometry.params["m_numStrands"] = .number(4)
    let brush = BrushFactory.make(d, xf: .identity, color: white, sizePS: 1, seed: 1, mode: .loading)! as! PlaitBrush
    let ks = knots(at: Vec3(5, 0, 0), distance: 5, pressuredSize: 0.4)
    for strand in 0 ..< 4 {
      let t = Double(1.5) + Double(strand) / 4
      let p = Vec3(Float(0.2 * sin(2 * Double.pi * t)), Float(0.2 * sin(2 * Double.pi * t * 1.5)), 0)
      let xf = PlaitBrush.PbChildPlait(owner: brush, strand: strand).calculateChildXf(ks)
      assertEqual(xf.translation, Vec3(5, 0, 0) + p, accuracy: 1e-4, "strand \(strand)")
    }
    // And the stroke has four strands.
    XCTAssertEqual(drive(d, lineAlongX(count: 8)).children.count, 4)
  }

  func testRotationsPerCycleRotateTheOffsetAboutTheStrokeAxis() {
    var d = Self.desc
    d.geometry.params["m_rotationsPerCycle"] = .number(0.25)
    let brush = BrushFactory.make(d, xf: .identity, color: white, sizePS: 1, seed: 1, mode: .loading)! as! PlaitBrush
    let ks = knots(at: Vec3(5, 0, 0), distance: 5, pressuredSize: 0.4)
    // 1.5 cycles * 0.25 rotations = 0.375 turns = 135 degrees.
    let t = Double(1.5) + 1.0 / 5
    let px = 0.2 * sin(2 * Double.pi * t), py = 0.2 * sin(4 * Double.pi * t)
    let a = 135 * Double.pi / 180
    let expected = Vec3(5 + Float(cos(a) * px - sin(a) * py), Float(sin(a) * px + cos(a) * py), 0)
    let xf = PlaitBrush.PbChildPlait(owner: brush, strand: 1).calculateChildXf(ks)
    assertEqual(xf.translation, expected, accuracy: 1e-4)
  }

  func testStrandsWindAroundTheStrokeAxisWithinTheAmplitude() throws {
    let g = try XCTUnwrap(try regenerate(Self.desc, lineAlongX())).geometry
    // Amplitude = size / 2 = 0.5; |offset| <= 0.5 * sqrt(2). Strand tubes have radius 0.12 (1.2 / 5 / 2).
    let reach = g.vertices.map { simd_length(Vec2($0.y, $0.z)) }.max()!
    let limit: Float = 0.5 * Float(2).squareRoot() + 0.12 + 1e-3
    XCTAssertLessThan(reach, limit)
    XCTAssertGreaterThan(reach, 0.4, "the strands leave the axis")
    // They also stay within the stroke's extent (plus the end caps).
    XCTAssertGreaterThan(g.vertices.map(\.x).min()!, -0.1)
    XCTAssertLessThan(g.vertices.map(\.x).max()!, 19.5 + 0.2)
  }

  func testDeterministicPerSeedAndOnlyTheTextureChangesWithTheSeed() throws {
    let a = try XCTUnwrap(try regenerate(Self.desc, lineAlongX(), seed: 5)).geometry
    let b = try XCTUnwrap(try regenerate(Self.desc, lineAlongX(), seed: 5)).geometry
    let c = try XCTUnwrap(try regenerate(Self.desc, lineAlongX(), seed: 6)).geometry
    XCTAssertEqual(a, b)
    XCTAssertEqual(a.vertices, c.vertices, "strand paths do not depend on the seed")
    XCTAssertNotEqual(a.texcoord0, c.texcoord0, "the tubes' random uv start does")
  }
}

// MARK: - SnowflakeBrush

final class SnowflakeBrushTests: XCTestCase {
  static let desc = descriptor("Snowflake")

  func testTwoMirrorImagesEachWithSixRotatedCopies() throws {
    let brush = drive(Self.desc, lineAlongX())
    // Level 0: the stroke itself and its mirror image, both Snowflake brushes one level down.
    XCTAssertEqual(brush.children.count, 2)
    XCTAssertTrue(brush.children[0] is ParentBrush.PbChildIdentityXf)
    XCTAssertTrue(brush.children[1] is SnowflakeBrush.PbChildKnotBasedMirror)
    let level1 = parentChildren(brush)
    XCTAssertEqual(level1.count, 2)
    XCTAssertTrue(level1.allSatisfy { $0.recursionLevel == 1 && $0.desc.guid == Self.desc.guid })
    // Level 1: numRotations (6) copies drawn with m_baseBrush (Icing).
    guard case .snowflake(let cfg) = Self.desc.geometryConfig else { return XCTFail() }
    XCTAssertEqual(cfg.numRotations, 6)
    for l in level1 {
      XCTAssertEqual(l.children.count, 6)
      XCTAssertTrue(l.children.allSatisfy { $0.brush.desc.guid == cfg.baseBrush })
    }
    XCTAssertEqual(leaves(brush).count, 12)
  }

  func testRegenerationMergesTheTwelveStrandsIntoOneIcingPart() throws {
    let g = try XCTUnwrap(try regenerate(Self.desc, lineAlongX(), color: SIMD4(0.9, 0.5, 0.2, 1)))
    XCTAssertEqual(g.brush.name, "Icing")
    XCTAssertTrue(g.extraParts.isEmpty)
    let brush = drive(Self.desc, lineAlongX(), color: SIMD4(0.9, 0.5, 0.2, 1))
    XCTAssertEqual(g.geometry.numVerts, leaves(brush).reduce(0) { $0 + $1.numUsedVerts() })
  }

  /// The six copies are the stroke rotated about the pointer's forward axis through the pose where the level-1
  /// brush was created (a child's frame is fixed at the pose of its first move: here the second control point, at
  /// x = 0.5), and the mirror image is made in the plane through the stroke's first pose perpendicular to the
  /// pointer's right axis (x = 0), so it hangs off the reflected creation pose (-0.5, 0, 0).
  func testRotationalAndMirrorSymmetry() throws {
    let brush = drive(Self.desc, lineAlongX())
    let level1 = parentChildren(brush)
    let straight = leaves(level1[0]), mirrored = leaves(level1[1])
    let centre = Vec3(0.5, 0, 0), mirrorCentre = Vec3(-0.5, 0, 0)
    func extent(_ g: GeometryPool, from c: Vec3, along d: Vec3) -> (min: Float, max: Float) {
      let p = g.vertices.map { simd_dot($0 - c, d) }
      return (p.min()!, p.max()!)
    }
    // Leaf 0: the stroke itself. Its tube starts on the third control point (x = 1: the level-1 brush creates its
    // leaves one move after it exists), so relative to the centre it spans [0.5 - 0.4, 19.5 + 0.4 - 0.5].
    let reference = extent(straight[0].geometry, from: centre, along: Vec3(1, 0, 0))
    XCTAssertEqual(reference.min, 0.5 - 0.4, accuracy: 0.05)  // start of the stroke minus the end cap
    XCTAssertEqual(reference.max, 19.5 + 0.4 - 0.5, accuracy: 0.05)
    let angles: [Float] = [0, 60, 120, 180, -120, -60]
    for (i, a) in angles.enumerated() {
      let d = Vec3(cos(a * .pi / 180), sin(a * .pi / 180), 0)
      let e = extent(straight[i].geometry, from: centre, along: d)
      XCTAssertEqual(e.min, reference.min, accuracy: 2e-3, "copy \(i) start")
      XCTAssertEqual(e.max, reference.max, accuracy: 2e-3, "copy \(i) end")
      // The mirrored brush's copy i is the mirror image's copy rotated by the same angle about its own centre.
      let dm = Vec3(-d.x, -d.y, 0)
      let m = extent(mirrored[i].geometry, from: mirrorCentre, along: dm)
      XCTAssertEqual(m.min, reference.min, accuracy: 2e-3, "mirrored copy \(i) start")
      XCTAssertEqual(m.max, reference.max, accuracy: 2e-3, "mirrored copy \(i) end")
    }
    // The first copy follows the stroke itself; its mirror runs the other way.
    XCTAssertGreaterThan(straight[0].geometry.vertices.map(\.x).min()!, 0.5)
    XCTAssertLessThan(mirrored[0].geometry.vertices.map(\.x).max()!, -0.5)
    XCTAssertLessThan(mirrored[0].geometry.vertices.map(\.x).min()!, -19.0)
  }

  func testColoursShiftInHuePerRotationAndTheMirrorShiftsSaturation() throws {
    let stroke = SIMD4<Float>(0.9, 0.5, 0.2, 1)
    let brush = drive(Self.desc, lineAlongX(), color: stroke)
    let level1 = parentChildren(brush)
    let base = HSLColor(color32: unityColor32(stroke))
    // The identity child keeps the stroke colour; the mirror's saturation moves by 0.1 towards the middle.
    XCTAssertEqual(level1[0].color, unityColor32(unityColor(unityColor32(stroke))))
    let mirrorHSL = HSLColor(color32: level1[1].color)
    XCTAssertEqual(mirrorHSL.s, base.s + 0.1 * (base.s > 0.5 ? -1 : 1), accuracy: 0.01)
    XCTAssertEqual(mirrorHSL.h, base.h, accuracy: 0.02)
    // Copy i is rotated by iWrapped * 60 degrees and its hue by 0.2 degrees per degree.
    let wrapped = [0, 1, 2, 3, -2, -1]
    let identityChildHSL = HSLColor(color32: level1[0].color)
    for (i, w) in wrapped.enumerated() {
      let leaf = leaves(level1[0])[i]
      let hsl = HSLColor(color32: leaf.color)
      var expectedDegrees = identityChildHSL.hueDegrees + 0.2 * Float(w) * 60
      expectedDegrees = expectedDegrees.truncatingRemainder(dividingBy: 360)
      if expectedDegrees < 0 { expectedDegrees += 360 }
      var delta = abs(hsl.hueDegrees - expectedDegrees)
      delta = min(delta, 360 - delta)
      XCTAssertLessThan(delta, 3, "copy \(i): hue \(hsl.hueDegrees) vs \(expectedDegrees)")
    }
  }

  func testRotationCountComesFromTheDescriptor() {
    var d = Self.desc
    d.geometry.params["m_numRotations"] = .number(3)
    let brush = drive(d, lineAlongX(count: 12))
    XCTAssertEqual(leaves(brush).count, 6)
  }
}

// MARK: - CandyCane

final class CandyCaneTests: XCTestCase {
  static let desc = descriptor("CandyCane")

  func testFiveTwistingParentsEachCarryThreeColouredStrands() throws {
    guard case .candyCane(let cfg) = Self.desc.geometryConfig else { return XCTFail() }
    XCTAssertEqual(cfg.numGrossParents, 5)
    XCTAssertEqual(cfg.caneColors, [SIMD4(255, 30, 30, 255), SIMD4(230, 200, 200, 255), SIMD4(20, 180, 20, 255)])
    XCTAssertEqual(cfg.caneBrushes.count, 1)
    let brush = drive(Self.desc, lineAlongX())
    let parents = parentChildren(brush)
    XCTAssertEqual(parents.count, 5)
    XCTAssertTrue(parents.allSatisfy { $0.recursionLevel == 1 && $0.desc.guid == Self.desc.guid })
    for p in parents {
      XCTAssertEqual(p.children.count, 3)
      for (i, c) in p.children.enumerated() {
        XCTAssertEqual(c.brush.desc.guid, cfg.caneBrushes[0], "strand \(i) is drawn with m_caneBrushes[0]")
        XCTAssertEqual(c.brush.color, unityColor32(unityColor(cfg.caneColors[i])))
        // Strands are half the size of their parent (m_strandSizePercent).
        XCTAssertEqual(c.brush.baseSizePS, 0.5, accuracy: 1e-6)
      }
    }
    XCTAssertEqual(leaves(brush).count, 15)
  }

  func testGrossParentsTwistAroundTheStrokeAxis() {
    let brush = drive(Self.desc, lineAlongX(count: 6))
    // Radius 0.425 of the size, rotating at 0.1 rotations per radian of radius: 360 * 0.1 / (0.425 * size * 0.1 m).
    let degreesPerMeter: Float = 0.1 / (0.425 * 1 * 0.1) * 360
    let ks = knots(at: Vec3(5, 0, 0), distance: 5, pressuredSize: 1)
    for (i, child) in brush.children.enumerated() {
      let offsetChild = child as! ParentBrush.PbChildWithOffset
      XCTAssertEqual(offsetChild.twist, degreesPerMeter, accuracy: 1e-2)
      XCTAssertEqual(offsetChild.frameKnot, -1)
      let angle = (Double(i) * 72 + Double(degreesPerMeter) * 0.5) * Double.pi / 180  // 0.5 m travelled
      let expected = Vec3(5 + Float(0.425 * cos(angle)), Float(0.425 * sin(angle)), 0)
      assertEqual(offsetChild.calculateChildXf(ks).translation, expected, accuracy: 2e-3, "parent \(i)")
    }
  }

  func testFineStrandsCounterRotateAtTheirOwnRadius() {
    let brush = drive(Self.desc, lineAlongX(count: 6))
    let parent = parentChildren(brush)[0]
    let ks = knots(at: Vec3(5, 0, 0), distance: 5, pressuredSize: 1)
    // Radius 0.075 of the size at -0.01 rotations per radian: negative twist.
    let degreesPerMeter: Float = -0.01 / (0.075 * 1 * 0.1) * 360
    for (i, child) in parent.children.enumerated() {
      let c = child as! ParentBrush.PbChildWithOffset
      XCTAssertEqual(c.twist, degreesPerMeter, accuracy: 1e-2)
      let angle = (Double(i) * 120 + Double(degreesPerMeter) * 0.5) * Double.pi / 180
      let expected = Vec3(5 + Float(0.075 * cos(angle)), Float(0.075 * sin(angle)), 0)
      assertEqual(c.calculateChildXf(ks).translation, expected, accuracy: 2e-3, "strand \(i)")
    }
  }

  func testRegenerationIsOneIcingPartWithTheThreeCaneColours() throws {
    let g = try XCTUnwrap(try regenerate(Self.desc, lineAlongX()))
    XCTAssertEqual(g.brush.name, "Icing")
    XCTAssertTrue(g.extraParts.isEmpty)
    XCTAssertEqual(Set(g.geometry.colors), [SIMD4(255, 30, 30, 255), SIMD4(230, 200, 200, 255), SIMD4(20, 180, 20, 255)])
    // Rope: every vertex stays within the gross radius plus the fine radius plus the strand's own radius.
    let size: Float = 1
    let reach = g.geometry.vertices.map { simd_length(Vec2($0.y, $0.z)) }.max()!
    XCTAssertLessThan(reach, (0.425 + 0.075) * size + 0.25 * size + 1e-3)
    XCTAssertGreaterThan(reach, 0.35 * size)
  }
}

// MARK: - HolidayTree

final class HolidayTreeTests: XCTestCase {
  static let desc = descriptor("HolidayTree")

  func testTrunkBranchesFrondsAndDecorations() throws {
    guard case .holidayTree(let cfg) = Self.desc.geometryConfig else { return XCTFail() }
    XCTAssertEqual(cfg.decoTwist, 1800)
    XCTAssertEqual(cfg.decoOffset, Vec3(0.1, 0, 0))
    let brush = drive(Self.desc, lineAlongX())
    // The trunk, then up to 12 branches (each this brush one level down).
    XCTAssertTrue(brush.children[0] is ParentBrush.PbChildIdentityXf)
    XCTAssertEqual(brush.children[0].brush.desc.guid, cfg.trunkBrush)
    let branches = parentChildren(brush)
    XCTAssertEqual(branches.count, 12)
    XCTAssertEqual(brush.children.count, 13)
    XCTAssertTrue(branches.allSatisfy { $0.recursionLevel == 1 })
    // Each branch has its own branch-brush child and two fronds with a decoration each.
    let branch = branches[0]
    XCTAssertEqual(branch.children[0].brush.desc.guid, cfg.branchBrush)
    let fronds = branch.children.dropFirst().filter { $0.brush.desc.guid == cfg.frondBrush }
    let decos = branch.children.dropFirst().filter { $0.brush.desc.guid == cfg.decoBrush }
    XCTAssertEqual(fronds.count, 2)
    XCTAssertEqual(decos.count, 2)
  }

  func testBranchOffsetsAreSeededAndShrink() throws {
    let brush = drive(Self.desc, lineAlongX(), seed: 1234)
    let rng = StatelessRng(seed: 1234)
    // Child 1 is the first branch (salt = number of children so far = 1); growth (13 - salt) / 12; scale 0.7.
    for salt in 1 ... 12 {
      let c = brush.children[salt] as! ParentBrush.PbChildWithOffset
      let growth = Float(13 - salt) / 12
      XCTAssertEqual(c.offset.scale, 0.7 * growth, accuracy: 1e-5, "branch \(salt) scale")
      let expected = Quat.angleAxis(degrees: rng.inRange(Int32(salt), 0, 360), axis: .unityForward)
        * Quat.angleAxis(degrees: 120, axis: .unityRight)
      XCTAssertEqual(abs(simd_dot(c.offset.rotation.vector, expected.vector)), 1, accuracy: 1e-5, "branch \(salt) rotation")
      XCTAssertGreaterThanOrEqual(c.frameKnot, 0, "branches hang off a knot of the trunk, not the tip")
    }
  }

  func testThePartsSplitIntoTheTrunkBrushAndTheDecorationBrushWithTheirColours() throws {
    guard case .holidayTree(let cfg) = Self.desc.geometryConfig else { return XCTFail() }
    let g = try XCTUnwrap(try regenerate(Self.desc, lineAlongX()))
    XCTAssertEqual(g.parts.count, 2)
    XCTAssertEqual(g.brush.guid, cfg.trunkBrush)
    XCTAssertEqual(g.brush.name, "Icing")
    XCTAssertEqual(g.extraParts.count, 1)
    XCTAssertEqual(g.extraParts[0].brush.guid, cfg.decoBrush)
    XCTAssertEqual(g.extraParts[0].brush.name, "LightWire")
    for part in g.parts {
      XCTAssertGreaterThan(part.geometry.numVerts, 0)
      XCTAssertTrue(part.geometry.verifySizes())
      XCTAssertTrue(part.geometry.tris.allSatisfy { $0 >= 0 && Int($0) < part.geometry.numVerts })
    }
    // Icing: trunk, branch and frond colours (Color -> Color32, truncating); LightWire: Color.white.
    func c32(_ c: SIMD4<Float>) -> SIMD4<UInt8> { unityColor32(c) }
    XCTAssertEqual(Set(g.geometry.colors), [c32(cfg.trunkColor), c32(cfg.branchColor), c32(cfg.frondColor)])
    XCTAssertEqual(Set(g.extraParts[0].geometry.colors), [SIMD4(255, 255, 255, 255)])
  }

  func testPartsMatchTheLeafBrushesAndTheMergedFallback() throws {
    let brush = drive(Self.desc, lineAlongX())
    let parts = brush.finalizeParts()
    XCTAssertEqual(parts.map(\.brush.name), ["Icing", "LightWire"])
    let byBrush = Dictionary(grouping: leaves(brush), by: { $0.desc.name })
    for p in parts {
      XCTAssertEqual(p.geometry.numVerts, byBrush[p.brush.name]!.reduce(0) { $0 + $1.numUsedVerts() }, p.brush.name)
    }
    // `finalizeBatchedBrush` (for callers that draw one material per stroke) never loses the first part.
    XCTAssertGreaterThanOrEqual(brush.finalizeBatchedBrush().numVerts, parts[0].geometry.numVerts)
    XCTAssertEqual(brush.currentParts.map(\.brush.name), ["Icing", "LightWire"])
  }

  func testSameSeedSameTreeDifferentSeedDifferentBranches() throws {
    let a = try XCTUnwrap(try regenerate(Self.desc, lineAlongX(), seed: 1))
    let b = try XCTUnwrap(try regenerate(Self.desc, lineAlongX(), seed: 1))
    let c = try XCTUnwrap(try regenerate(Self.desc, lineAlongX(), seed: 2))
    XCTAssertEqual(a.parts, b.parts)
    XCTAssertNotEqual(a.geometry.vertices, c.geometry.vertices, "branch rotation comes from the stroke seed")
  }
}

// MARK: - Config decoding used by the family

final class ParentBrushConfigTests: XCTestCase {
  func testEveryParentDescriptorDecodesAllItsBrushReferences() {
    for name in ["Braid3", "Snowflake", "CandyCane", "HolidayTree"] {
      let d = descriptor(name)
      XCTAssertTrue(d.geometryConfig.isParentBrush, name)
      switch d.geometryConfig {
      case .plait(let c): XCTAssertNotNil(c.baseBrush.flatMap { catalog.descriptor(for: $0) }, name)
      case .snowflake(let c): XCTAssertNotNil(c.baseBrush.flatMap { catalog.descriptor(for: $0) }, name)
      case .candyCane(let c): XCTAssertTrue(c.caneBrushes.allSatisfy { catalog.descriptor(for: $0) != nil }, name)
      case .holidayTree(let c):
        for g in [c.trunkBrush, c.branchBrush, c.frondBrush, c.decoBrush] {
          XCTAssertNotNil(g.flatMap { catalog.descriptor(for: $0) }, name)
        }
      default: XCTFail("\(name) is not a parent brush")
      }
    }
  }

  func testSquareAndOtherNonParentConfigsAreNotParents() {
    for name in ["SquarePaper", "Slice", "ThickGeometry", "3D Printing Brush", "Icing"] {
      XCTAssertFalse(descriptor(name).geometryConfig.isParentBrush, name)
    }
  }
}
