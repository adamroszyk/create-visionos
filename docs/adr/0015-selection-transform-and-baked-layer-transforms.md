# ADR 0015: Selections move through a second canvas block; layer transforms are baked on load

- Status: Accepted
- Date: 2026-10-19

## Context
Feature 5 (select, move, duplicate, delete) and feature 6 (layers) of `docs/room-and-sharing-plan.md` need strokes to move
after they are drawn. The GPU arenas (`GPUBatchStore`) are append-only and only hide index ranges; every brush shader already
transforms positions through `PLCanvasUniforms.tbRoomFromCanvas` and reads the scene scale from `PLFrameUniforms.xf_CS`
(ADR 0013), and `PLCanvasUniforms.params.y` was reserved as a selection mix that no shader read.

Open Brush layers carry a canvas transform each (`metadata.Layers[].Transform`). Nearly every sketch leaves them at the
identity, and Plume's renderer has one canvas matrix per nest level, not one per layer.

## Decision
- **While a selection moves, nothing is regenerated.** The selected strokes' index ranges are skipped by the normal draw and
  drawn a second time through an extra frame + canvas uniform block per nest level (`SelectionRuntime`), whose matrices are
  the level's times the selection's live transform and whose `params.y` is the selection mix. The brush vertex stages tint by
  it (`brushSelectionTint`, one uniform branch; 0 everywhere else). A GizmoMesh box marks the selection.
- **Release commits a `TransformStrokesCommand`** (control points left-multiplied, brush scale multiplied, as Tilt Brush's
  `SetParentKeepWorldPosition`). Its `.strokesModified` makes the document regenerate those strokes off the main actor, append
  the result under new render keys (`SketchLoader.regeneratedKeyBase`, `1 << 56`) and hide the old keys. The renderer keeps the
  old drawing at the committed transform until the new geometry has been posted. Undo and redo regenerate the same way.
- **Layer transforms are baked into the control points on load** (`Sketch.bakeLayerTransforms`): a point on layer `i` moves by
  `L0^-1 * Li` and every layer then carries layer 0's transform. Saving writes those identity-relative transforms back, so a
  sketch that had layer transforms re-saves with its points moved instead (it looks the same in Open Brush).
- **Layer visibility is a stroke visibility** (`setStrokesVisible` over the layer's keys, combined with the stroke's
  `isActive`); hidden or locked layers are excluded from every hit test. The lock and the active layer are Plume extras in
  `PlumeExtras.LockedLayers` / `ActiveLayer` (compacted indices), because Open Brush has neither.

## Consequences
- Moving a large selection costs one extra draw per selected arena per level and no CPU geometry work until release.
- A moved stroke's arena range is never reclaimed (RND-27 compaction will).
- Regenerated geometry goes only to an engine that exists. The engine outlives a closed space, so this matters only for
  edits made before the space is first opened (none of the editing UI is reachable then). Hidden layers and the selection
  are re-sent whenever the space opens.
- Layer transforms do not survive a Plume round trip as transforms, only as moved points.
