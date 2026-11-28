// Copyright 2026 100visionapps. Portions derived from Tilt Brush, Copyright 2020 Google LLC.
// Licensed under the Apache License, Version 2.0. See LICENSE and NOTICE.
//
// Port of Assets/Scripts/Brushes/ParentBrush.cs: an experimental brush which does not have any
// geometry itself; instead, it has child brushes which may either create geometry, or be
// ParentBrushes themselves(!). PlaitBrush, SnowflakeBrush, CandyCane and HolidayTree derive
// from it (see the files of the same names).
//
// Differences from the original, all forced by the platform:
//  - Children are made with `BrushFactory.make` (the original instantiates a prefab through
//    `BaseBrushScript.Create`), and their descriptors are looked up in the bundled catalog by the
//    brush GUIDs the importer stores in the descriptor params.
//  - The original gives every child `RandomSeed = MathUtils.RandomInt()`; here the seed is derived
//    from the parent's seed and the child's index, so a saved stroke regenerates identically.
//  - The original keeps one mesh per child; `finalizeParts` / `currentParts` hand the pieces
//    to the renderer grouped by child brush (material), merging pieces that share one.

import Foundation
import simd
import PlumeMath
import BrushKit

/// The catalog `ParentBrush` resolves child brush GUIDs in. The bundled catalog, loaded on first use.
enum ChildBrushCatalog {
  static let shared: BrushCatalog? = try? BrushCatalog.bundled()
}

/// Converts a Unity `Color32` to `Color` the way Unity does (each channel / 255f).
@inline(__always) func unityColor(_ c: SIMD4<UInt8>) -> SIMD4<Float> {
  SIMD4(Float(c.x) / 255, Float(c.y) / 255, Float(c.z) / 255, Float(c.w) / 255)
}

/// Unity's Mathf transcendentals evaluate in double precision and round to float.
enum ParentMathf {
  @inline(__always) static func sin(_ f: Float) -> Float { Float(Foundation.sin(Double(f))) }
  @inline(__always) static func cos(_ f: Float) -> Float { Float(Foundation.cos(Double(f))) }
}

open class ParentBrush: BaseBrush {
  /// Enumerates the coordinate frames associated with knots that are useful for attachments.
  enum AttachFrame {
    /// The pose of the input device (or Pointer) when the knot was placed.
    case pointer

    /// Assumes the Knots describe a line. Forward is aligned to the tangent; right and up are
    /// normal and binormal. Parallel transport is used to determine how right and up change
    /// from knot to knot, so this framing is all bend, no twist.
    case lineTangent
    /// Assumes the Knots describe a ribbon. Currently unused (and unimplemented) in the original.
    case ribbonTangent
  }

  /// Analagous to GeometryBrush's knots, but less info is needed. A class, as in the original:
  /// `UpdatePositionImpl` mutates the last knot in place.
  final class PbKnot {
    /// Pose of the pointer, in Canvas space.
    var pointer: TrTransform
    /// Just a quat because T and S are assumed to be the same as `pointer`.
    var tangentFrame: Quat?
    /// Total distance from knot 0.
    var distance: Float = 0
    /// Stroke BaseSize, modulated by pressure.
    var pressuredSize: Float = 0

    init(pointer: TrTransform, pressuredSize: Float) {
      self.pointer = pointer
      self.pressuredSize = pressuredSize
    }

    var canvasFromTool: TrTransform { .TR(pointer.translation, pointer.rotation) }

    /// The original throws InvalidOperationException ("Frame not defined on this knot") when there is no tangent
    /// frame yet; that never happens for the knots the shipped brushes attach to, and falling back to the pointer
    /// frame keeps a stray pose from taking the app down.
    var canvasFromTangent: TrTransform {
      guard let q = tangentFrame else { return canvasFromTool }
      return .TR(pointer.translation, q)
    }

    func frame(_ frame: AttachFrame) -> TrTransform {
      switch frame {
      case .pointer: return canvasFromTool
      case .lineTangent: return canvasFromTangent
      case .ribbonTangent: preconditionFailure("ribbonTangent is not implemented")
      }
    }

    func clone() -> PbKnot {
      let k = PbKnot(pointer: pointer, pressuredSize: pressuredSize)
      k.tangentFrame = tangentFrame
      k.distance = distance
      return k
    }
  }

  // MARK: PbChild classes

  /// This is the main abstraction that determines the movement/behavior of child brushes.
  class PbChild {
    var brush: BaseBrush!

    /// Returns a pointer position for the child brush.
    final func calculateChildXfFixedScale(_ parentKnots: [PbKnot]) -> TrTransform {
      // Brushes interpret .scale to mean "size of the person/pointer drawing me".
      // They also assume that .scale is identical for all knots in the stroke, since
      // users can't draw and scale themselves at the same time.
      // Thus, for now, keep enforcing that assumption.
      let ret = calculateChildXf(parentKnots)
      return TrTransform.TRS(ret.translation, ret.rotation, parentKnots[0].pointer.scale)
    }

    /// Subclasses should return a canvas-space position and orientation for the child pointer.
    /// The parent pointer's position can be inferred from the transform of the most-recent knot.
    /// At the moment, .scale on the return value is ignored.
    func calculateChildXf(_ parentKnots: [PbKnot]) -> TrTransform {
      preconditionFailure("subclass must implement calculateChildXf")
    }
  }

  /// The simplest possible implementation -- doesn't modify pointer transform at all.
  final class PbChildIdentityXf: PbChild {
    override func calculateChildXf(_ parentKnots: [PbKnot]) -> TrTransform {
      parentKnots[parentKnots.count - 1].pointer
    }
  }

  /// A PbChild that need some sort of knot-based reference frame.
  class PbChildWithKnotBasedFrame: PbChild {
    let frameKnot: Int
    let frame: AttachFrame

    /// If frameKnot is < 0, it is relative to a knot at the current end of the stroke.
    init(frameKnot: Int, frame: AttachFrame) {
      self.frameKnot = frameKnot
      self.frame = frame
    }

    /// Returns the attach point for this child, as a knot. See also `getAttachTransform`.
    final func getAttachKnot(_ parentKnots: [PbKnot]) -> PbKnot {
      let knotIndex = (frameKnot >= 0) ? frameKnot : parentKnots.count + frameKnot
      return parentKnots[knotIndex]
    }

    /// Returns the attach point for this child, as a TrTransform.
    final func getAttachTransform(_ parentKnots: [PbKnot]) -> TrTransform {
      getAttachKnot(parentKnots).frame(frame)
    }
  }

  /// Applies a transform, specified relative to a knot's tangent or pointer frame.
  ///
  /// The knot may be specified relative to the start of the stroke for things like tree
  /// branches, or relative to the current end of the stroke for things like spirals.
  ///
  /// There is an optional distance-based twist about frame-forward.
  final class PbChildWithOffset: PbChildWithKnotBasedFrame {
    var offset: TrTransform
    var twist: Float
    var pressureAffectsOffset: Bool

    /// Pass:
    ///   frameKnot - the index of a knot; negative to index from the end.
    ///   offset - specified relative to the knot+frame, as a %age of brush size.
    ///   twist - in degrees-per-meter; rotates based on distance from initial knot
    ///   pressureAffectsOffset - true if the offset should be modulated by pressure, too.
    ///     For example, the rungs of a double-helix should be closer to the parent
    ///     when pressure makes the brush smaller; but maybe a tickertape should remain
    ///     constant-size and pressure only affects the stuff written on the tape.
    init(_ frameKnot: Int, _ frame: AttachFrame, _ offset: TrTransform, _ twist: Float,
         pressureAffectsOffset: Bool = true) {
      self.offset = offset
      self.twist = twist
      self.pressureAffectsOffset = pressureAffectsOffset
      super.init(frameKnot: frameKnot, frame: frame)
    }

    override func calculateChildXf(_ parentKnots: [PbKnot]) -> TrTransform {
      let actionInCanvasSpace: TrTransform
      do {
        let knot = getAttachKnot(parentKnots)
        let rotationDegrees = knot.distance * TBUnits.unitsToMeters * twist
        var offset = self.offset

        // It's cleaner to tack a TrTransform.S(size) onto the action, but that
        // would modify .scale, which is currently interpreted as "pointer size"
        // (affecting control point density) and which is also assumed by most
        // brushes to be constant.
        if pressureAffectsOffset {
          offset.translation *= knot.pressuredSize
        } else {
          offset.translation *= brush.baseSizeLS
        }

        let action = TrTransform.R(.angleAxis(degrees: rotationDegrees, axis: .unityForward)) * offset
        actionInCanvasSpace = action.transformed(by: knot.frame(frame))
      }

      let cur = parentKnots[parentKnots.count - 1]
      return actionInCanvasSpace * cur.pointer
    }
  }

  // MARK: Instance api

  static let kSolidAspectRatio: Float = 0.2

  var knots: [PbKnot] = []
  var children: [PbChild] = []
  var recursionLevel = 0

  // MARK: ParentBrush stuff

  public init(desc: BrushDescriptor, xf: TrTransform, color: SIMD4<Float>, sizePS: Float, seed: Int32,
              mode: BrushMode) {
    super.init(desc: desc, canBatch: false, xf: xf, color: color, sizePS: sizePS, seed: seed, mode: mode)
    // ParentBrush.InitBrush
    commonInit(xf)
  }

  /// Finishes initializing the passed PbChild, and adds to children array.
  /// - Parameters:
  ///   - color: a Unity `Color` (floats); the child stores it as a `Color32`.
  func initializeAndAddChild(_ child: PbChild, _ childDesc: BrushDescriptor?, _ color: SIMD4<Float>,
                             relativeSize: Float = 1) {
    assert(child.brush == nil)
    guard let childDesc else { return }
    let childXf = child.calculateChildXfFixedScale(knots)
    // BaseBrushScript.Create(transform.parent, childXf, desc, color, m_BaseSize_PS * relativeSize)
    guard let brush = BrushFactory.make(childDesc, xf: childXf, color: color, sizePS: baseSizePS * relativeSize,
                                        seed: childSeed(), mode: .interactive) else { return }
    brush.sketchTime = { [unowned self] in self.sketchTime() }
    if let pb = brush as? ParentBrush {
      pb.recursionLevel = recursionLevel + 1
    }

    child.brush = brush
    children.append(child)
  }

  /// Deterministic stand-in for `MathUtils.RandomInt()`: a seed from this brush's seed and the
  /// number of children made so far.
  private func childSeed() -> Int32 {
    let salt = Int32(truncatingIfNeeded: 0x0C41D + recursionLevel &* 7919 &+ children.count)
    let u = Double(rng.in01(salt)) * 4294967296.0
    return Int32(bitPattern: UInt32(u))
  }

  private func maybeCreateChildren() {
    // Wait until we have a tangent frame
    if knots[1].tangentFrame == nil { return }
    // Wait until we have non-zero size, because creating children with size 0 is terrible.
    // The preview line is evil and changes our size between control points.
    if baseSizePS == 0 { return }

    maybeCreateChildrenImpl()
  }

  /// Looks through children to find ones that are attached to a knot.
  /// Returns the distance to the most recent knot with a child.
  /// If there are no such children, returns distance to the start of stroke.
  func distanceSinceLastKnotBasedChild() -> Float {
    let cur = knots[knots.count - 1]
    var minDistance = cur.distance
    for case let child as PbChildWithOffset in children {
      let distanceFromChildToTip = cur.distance - child.getAttachKnot(knots).distance
      minDistance = min(minDistance, distanceFromChildToTip)
    }
    return minDistance
  }

  /// Subclasses should fill this in.
  /// Callee can assume the size is valid and at least one tangent frame exists.
  func maybeCreateChildrenImpl() {
    preconditionFailure("subclass must implement maybeCreateChildrenImpl")
  }

  // MARK: BaseBrush api

  public override func updatePositionImpl(pos translation: Vec3, ori rotation: Quat, pressure: Float) -> Bool {
    let parentXf = TrTransform.TR(translation, rotation)

    // Update m_knots
    do {
      assert(knots.count > 1, "There should always be at least 2 knots")
      let cur = knots[knots.count - 1]
      let prev = knots[knots.count - 2]
      let move = parentXf.translation - prev.pointer.translation

      cur.pointer = parentXf
      let moveLen = move.magnitude
      cur.tangentFrame = (moveLen > 1e-5)
        ? BrushMath.computeMinimalRotationFrame(tangent: move / moveLen, previousFrame: prev.tangentFrame,
                                                bootstrap: cur.pointer.rotation)
        : prev.tangentFrame
      cur.distance = prev.distance + moveLen
      cur.pressuredSize = pressuredSize(pressure)
    }

    maybeCreateChildren()

    var createdControlPoint = false
    for child in children {
      let childXf = child.calculateChildXfFixedScale(knots)
      if child.brush.updatePositionLS(childXf, pressure: pressure) {
        // Need to save off any control point which is applicable to any of our children.
        // This does mean that if we have a giant tree of children, we might be saving
        // off every control point.
        createdControlPoint = true
      }
    }

    if createdControlPoint {
      knots.append(knots[knots.count - 1].clone())
    }

    return createdControlPoint
  }

  func commonInit(_ localPointerXf: TrTransform) {
    for _ in 0 ..< 2 {
      knots.append(PbKnot(pointer: localPointerXf, pressuredSize: pressuredSize(1)))
    }
  }

  public override func resetBrushForPreview(_ localPointerXf: TrTransform) {
    super.resetBrushForPreview(localPointerXf)
    knots.removeAll()
    children.removeAll()
    commonInit(localPointerXf)
  }

  public override func alwaysRebuildPreviewBrush() -> Bool { true }

  public override var vertexLayout: VertexLayout {
    var l = VertexLayout()
    l.useColors = false
    l.useNormals = false
    l.useTangents = false
    l.texcoord0 = TexcoordInfo(size: 2, semantic: .xyIsUv)
    l.texcoord1 = TexcoordInfo(size: 0, semantic: .unspecified)
    return l
  }

  public override func applyChangesToVisuals() {
    for child in children {
      child.brush.applyChangesToVisuals()
    }
  }

  public override func numUsedVerts() -> Int {
    // TODO (original): can this be zero? I seem to remember bad things happening
    // with brushes that return 0, should check.
    var count = 1
    for child in children {
      count += child.brush.numUsedVerts()
    }
    return count
  }

  public override func spawnInterval(pressure01: Float) -> Float {
    pressuredSize(pressure01) * Self.kSolidAspectRatio
  }

  // MARK: Output

  /// Groups child pieces by descriptor in order of first use, merging the pieces of one descriptor
  /// into one pool (their layouts are the same). Pieces without vertices are dropped.
  private static func grouped(_ pieces: [GeometryPart]) -> [GeometryPart] {
    var out: [GeometryPart] = []
    var indexOfBrush: [UUID: Int] = [:]
    for piece in pieces where piece.geometry.numVerts > 0 {
      if let i = indexOfBrush[piece.brush.guid] {
        out[i].geometry.append(piece.geometry)
      } else {
        indexOfBrush[piece.brush.guid] = out.count
        out.append(piece)
      }
    }
    return out
  }

  public override var currentParts: [GeometryPart] {
    Self.grouped(children.flatMap { $0.brush.currentParts })
  }

  public override var currentGeometry: GeometryPool? { Self.merged(currentParts) }

  public override func finalizeParts() -> [GeometryPart] {
    Self.grouped(children.flatMap { $0.brush.finalizeParts() })
  }

  /// The original throws NotImplementedException here (a ParentBrush is a solitary brush, one mesh
  /// per child). Callers that cannot draw several materials get the first piece's geometry plus
  /// every other piece with the same vertex layout, all drawn with the first piece's material.
  public override func finalizeBatchedBrush() -> GeometryPool {
    Self.merged(finalizeParts()) ?? GeometryPool(layout: vertexLayout)
  }

  private static func merged(_ parts: [GeometryPart]) -> GeometryPool? {
    guard var pool = parts.first?.geometry else { return nil }
    for part in parts.dropFirst() where part.geometry.layout == pool.layout {
      pool.append(part.geometry)
    }
    return pool
  }
}
