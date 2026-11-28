// Copyright 2026 100visionapps. Portions derived from Tilt Brush, Copyright 2020 Google LLC.
// Licensed under the Apache License, Version 2.0. See LICENSE and NOTICE.
//
// Undo/redo: port of Assets/Scripts/Commands/BaseCommand.cs and the operation stack in
// SketchMemoryScript.cs (PerformAndRecordCommand / RecordCommand / ClearRedo), with two
// additions Tilt Brush lacked: a depth cap and dispose reasons (so trimmed history can
// free deleted strokes).
//
// Commands hold IDs and before/after values, never render objects. Undoing a stroke is a
// flag flip; the renderer reacts to Sketch change notifications.

import Foundation
import PlumeMath
import TiltFormat

public enum DisposeReason: Sendable {
  /// The command will never be redone (redo stack cleared): free strokes it created.
  case redoDiscarded
  /// The command will never be undone (history trimmed): free strokes it deleted.
  case historyTrimmed
}

open class SketchCommand {
  public private(set) var children: [SketchCommand] = []

  /// Creates the command, optionally as a child of `parent`. Must not mutate the sketch.
  public init(parent: SketchCommand? = nil) {
    parent?.children.append(self)
  }

  /// True if the command changes saved state; true if any child does.
  open var needsSave: Bool { children.contains { $0.needsSave } }
  /// True if the command (after merging) does nothing.
  open var isNoop: Bool { false }
  /// Short name for the undo menu ("Stroke", "Erase", ...).
  open var actionName: String { children.first?.actionName ?? "Edit" }

  public final func redo(_ s: Sketch) {
    onRedo(s)
    for c in children { c.redo(s) }
  }

  public final func undo(_ s: Sketch) {
    for c in children.reversed() { c.undo(s) }
    onUndo(s)
  }

  public final func dispose(_ s: Sketch, _ reason: DisposeReason) {
    for c in children.reversed() { c.dispose(s, reason) }
    onDispose(s, reason)
  }

  /// Absorbs `other`; returns true on success. The base implementation swallows no-ops.
  /// This command is redone before `other` and undone after it.
  open func merge(_ other: SketchCommand) -> Bool { other.isNoop }

  public final func adopt(_ child: SketchCommand) { children.append(child) }

  open func onRedo(_ s: Sketch) {}
  open func onUndo(_ s: Sketch) {}
  open func onDispose(_ s: Sketch, _ reason: DisposeReason) {}
}

/// The undo and redo stacks.
public final class UndoStack {
  public private(set) var done: [SketchCommand] = []
  public private(set) var undone: [SketchCommand] = []
  /// Maximum number of undo steps kept (Tilt Brush is unbounded).
  public var maxDepth: Int
  private var savedTop: ObjectIdentifier?
  private var savedDepth = 0
  public var onChange: (() -> Void)?

  public init(maxDepth: Int = 256) { self.maxDepth = maxDepth }

  public var canUndo: Bool { !done.isEmpty }
  public var canRedo: Bool { !undone.isEmpty }
  public var undoActionName: String? { done.last?.actionName }
  public var redoActionName: String? { undone.last?.actionName }

  /// SketchMemoryScript.PerformAndRecordCommand: clear redo, merge into the top of the
  /// stack (cascading downwards), execute only the new command, push the survivor.
  /// With `execute: false` this is RecordCommand (the effect already happened, e.g. a
  /// live stroke that was drawn interactively).
  public func perform(_ command: SketchCommand, on sketch: Sketch, execute: Bool = true,
                      discardIfNotMerged: Bool = false) {
    var discard = discardIfNotMerged
    let delta = command
    var survivor = command
    clearRedo(sketch)
    while let top = done.last {
      if !top.merge(survivor) { break }
      done.removeLast()
      discard = false
      survivor = top
    }
    if discard {
      command.dispose(sketch, .redoDiscarded)
      return
    }
    if execute { delta.redo(sketch) }
    done.append(survivor)
    trim(sketch)
    onChange?()
  }

  public func undo(_ sketch: Sketch) {
    guard let c = done.popLast() else { return }
    c.undo(sketch)
    undone.append(c)
    onChange?()
  }

  public func redo(_ sketch: Sketch) {
    guard let c = undone.popLast() else { return }
    c.redo(sketch)
    done.append(c)
    onChange?()
  }

  public func clearRedo(_ sketch: Sketch) {
    for c in undone { c.dispose(sketch, .redoDiscarded) }
    undone.removeAll()
  }

  /// Clears everything (new or loaded sketch).
  public func reset(_ sketch: Sketch) {
    clearRedo(sketch)
    for c in done.reversed() { c.dispose(sketch, .historyTrimmed) }
    done.removeAll()
    markSaved()
    onChange?()
  }

  private func trim(_ sketch: Sketch) {
    while done.count > maxDepth {
      done.removeFirst().dispose(sketch, .historyTrimmed)
      savedDepth -= 1
    }
  }

  // MARK: Dirty tracking

  public func markSaved() {
    savedTop = done.last.map(ObjectIdentifier.init)
    savedDepth = done.count
  }

  /// True if saveable state changed since the last `markSaved`.
  public var hasUnsavedChanges: Bool {
    let top = done.last.map(ObjectIdentifier.init)
    if top == savedTop && done.count == savedDepth { return false }
    // Any command above the saved point (or any undone below it) that needs saving.
    if done.count > savedDepth {
      return done[max(savedDepth, 0)...].contains { $0.needsSave }
    }
    return true
  }
}

// MARK: - Concrete commands (P0)

/// A new stroke (BrushStrokeCommand). Followers flagged IsGroupContinue (mirror strokes,
/// straight-edge segments) merge into the lead so one undo removes the whole group.
public final class BrushStrokeCommand: SketchCommand {
  public let stroke: StrokeID

  public init(stroke: StrokeID, parent: SketchCommand? = nil) {
    self.stroke = stroke
    super.init(parent: parent)
  }

  public override var needsSave: Bool { true }
  public override var actionName: String { "Stroke" }

  public override func onRedo(_ s: Sketch) { s.setActive([stroke], true) }
  public override func onUndo(_ s: Sketch) { s.setActive([stroke], false) }

  public override func onDispose(_ s: Sketch, _ reason: DisposeReason) {
    // Never redone again -> the stroke is gone for good.
    if reason == .redoDiscarded { s.remove([stroke]) }
  }

  // Stencil lift (Tilt Brush m_Widget) is handled by the stencil tool (P1).
  public override func merge(_ other: SketchCommand) -> Bool {
    if super.merge(other) { return true }
    // Only the sketch knows the flags; commands carry a back-reference via the closure below.
    if let o = other as? BrushStrokeCommand, o.isGroupContinue {
      adopt(o)
      return true
    }
    return false
  }

  /// Set by the creator from the stroke's flags (avoids a sketch lookup inside merge).
  public var isGroupContinue = false
}

/// Erase/delete strokes (DeleteStrokeCommand, batched per gesture like Tilt Brush's eraser).
public final class DeleteStrokesCommand: SketchCommand {
  public private(set) var strokes: [StrokeID]

  public init(strokes: [StrokeID], parent: SketchCommand? = nil) {
    self.strokes = strokes
    super.init(parent: parent)
  }

  public override var needsSave: Bool { true }
  public override var actionName: String { "Erase" }

  public override func onRedo(_ s: Sketch) { s.setActive(strokes, false) }
  public override func onUndo(_ s: Sketch) { s.setActive(strokes, true) }

  public override func onDispose(_ s: Sketch, _ reason: DisposeReason) {
    // Never undone again -> deleted strokes can be freed.
    if reason == .historyTrimmed { s.remove(strokes) }
  }

  /// Consecutive erase batches within one eraser gesture merge (see EraserTool).
  public var gestureID: UInt64 = 0
  public override func merge(_ other: SketchCommand) -> Bool {
    if super.merge(other) { return true }
    if let o = other as? DeleteStrokesCommand, o.gestureID != 0, o.gestureID == gestureID {
      adopt(o)
      return true
    }
    return false
  }
}

/// Recolor / rebrush (RepaintStrokeCommand). Geometry must be regenerated by observers.
public final class RepaintStrokeCommand: SketchCommand {
  public let stroke: StrokeID
  let oldColor: SIMD4<Float>, newColor: SIMD4<Float>
  let oldBrush: UUID?, newBrush: UUID?

  public init(stroke: StrokeID, oldColor: SIMD4<Float>, newColor: SIMD4<Float>,
              oldBrush: UUID?, newBrush: UUID?, parent: SketchCommand? = nil) {
    self.stroke = stroke
    self.oldColor = oldColor
    self.newColor = newColor
    self.oldBrush = oldBrush
    self.newBrush = newBrush
    super.init(parent: parent)
  }

  public override var needsSave: Bool { true }
  public override var actionName: String { "Repaint" }

  public override func onRedo(_ s: Sketch) {
    s.update(stroke) { $0.record.color = newColor; $0.brushGuid = newBrush }
  }

  public override func onUndo(_ s: Sketch) {
    s.update(stroke) { $0.record.color = oldColor; $0.brushGuid = oldBrush }
  }
}

/// Transform strokes (move/rotate/scale a selection), baking into control points like
/// Stroke.SetParentKeepWorldPosition (control points left-multiplied, brushScale *= scale).
public final class TransformStrokesCommand: SketchCommand {
  public let strokes: [StrokeID]
  /// The whole move (canvas space); grows as commands of the same gesture merge in.
  public private(set) var transform: TrTransform
  /// Commands of one grab gesture (same non-zero ID, same strokes) merge into one undo step.
  public var gestureID: UInt64 = 0

  public init(strokes: [StrokeID], transform: TrTransform, gestureID: UInt64 = 0, parent: SketchCommand? = nil) {
    self.strokes = strokes
    self.transform = transform
    self.gestureID = gestureID
    super.init(parent: parent)
  }

  public override var needsSave: Bool { true }
  public override var isNoop: Bool { strokes.isEmpty || transform.isApproximately(.identity, tolerance: 1e-7) }
  public override var actionName: String { "Move" }

  public override func onRedo(_ s: Sketch) { apply(transform, s) }
  public override func onUndo(_ s: Sketch) { apply(transform.inverse, s) }

  /// A later step of the same gesture composes onto this one (it is applied after: `other * self`).
  public override func merge(_ other: SketchCommand) -> Bool {
    if super.merge(other) { return true }
    guard let o = other as? TransformStrokesCommand, o.gestureID != 0, o.gestureID == gestureID,
          o.strokes == strokes else { return false }
    transform = o.transform * transform
    return true
  }

  private func apply(_ xf: TrTransform, _ s: Sketch) {
    for id in strokes {
      s.update(id) { Sketch.transform(&$0, by: xf) }
    }
  }
}

/// Change environment / immersion mode (SwitchEnvironmentCommand, merged while browsing).
public final class SwitchEnvironmentCommand: SketchCommand {
  let oldEnv: UUID, newEnv: UUID
  let oldMode: ImmersionMode, newMode: ImmersionMode

  public init(oldEnvironment: UUID, newEnvironment: UUID, oldMode: ImmersionMode, newMode: ImmersionMode,
              parent: SketchCommand? = nil) {
    oldEnv = oldEnvironment
    newEnv = newEnvironment
    self.oldMode = oldMode
    self.newMode = newMode
    super.init(parent: parent)
  }

  public override var needsSave: Bool { oldEnv != newEnv || oldMode != newMode }
  public override var isNoop: Bool { !needsSave }
  public override var actionName: String { "Environment" }

  public override func onRedo(_ s: Sketch) {
    s.metadata.environmentPreset = newEnv
    s.immersionMode = newMode
    s.notifySceneChanged()
  }

  public override func onUndo(_ s: Sketch) {
    s.metadata.environmentPreset = oldEnv
    s.immersionMode = oldMode
    s.notifySceneChanged()
  }
}
