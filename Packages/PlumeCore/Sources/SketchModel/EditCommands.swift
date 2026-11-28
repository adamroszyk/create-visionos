// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// Selection editing (room-and-sharing plan B1): duplicate. Move/rotate/scale is `TransformStrokesCommand`
// (Commands.swift), delete is `DeleteStrokesCommand`. Like Tilt Brush's `DuplicateSelectionCommand`, the copies are
// new strokes after every existing one; undo hides them, redo shows them again, and once the redo is discarded they
// are removed for good.

import Foundation
import PlumeMath
import TiltFormat

public final class DuplicateStrokesCommand: SketchCommand {
  public let sources: [StrokeID]
  /// Applied to the copies (canvas space), e.g. a small offset so they do not sit exactly on the originals.
  public let offset: TrTransform
  /// The copies, in the order of `sources` (empty until the first redo).
  public private(set) var copies: [StrokeID] = []
  /// Layer for the copies; nil keeps each source's layer.
  public let layer: Int?

  public init(strokes: [StrokeID], offset: TrTransform = .identity, layer: Int? = nil, parent: SketchCommand? = nil) {
    self.sources = strokes
    self.offset = offset
    self.layer = layer
    super.init(parent: parent)
  }

  public override var needsSave: Bool { true }
  public override var isNoop: Bool { sources.isEmpty }
  public override var actionName: String { "Duplicate" }

  public override func onRedo(_ s: Sketch) {
    if !copies.isEmpty {
      s.setActive(copies, true)
      return
    }
    for id in sources {
      guard let src = s[id], src.isActive else { continue }
      var st = src
      if !offset.isApproximately(.identity, tolerance: 1e-7) { Sketch.transform(&st, by: offset) }
      var r = st.record
      // A copy starts its own undo group and belongs to no Tilt Brush group.
      r.flags.remove(.isGroupContinue)
      r.group = GroupID.none.raw
      if let layer { r.layer = UInt32(layer) }
      r.sourceStrokeMask = nil
      copies.append(s.insert(r, brushGuid: src.brushGuid))
    }
  }

  public override func onUndo(_ s: Sketch) { s.setActive(copies, false) }

  public override func onDispose(_ s: Sketch, _ reason: DisposeReason) {
    if reason == .redoDiscarded { s.remove(copies) }
  }
}
