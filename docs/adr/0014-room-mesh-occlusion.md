# ADR 0014: Real objects hide paint, through the room mesh in the drawable's depth

- Status: Accepted (Mac GPU verified; headset look unverified)
- Date: 2026-10-19

## Context
Over passthrough (mixed immersion) paint drew on top of everything: a stroke behind a sofa or through a wall still showed.
Feature 1 of `docs/room-and-sharing-plan.md` asks that real objects hide paint behind them. The only real geometry the renderer
drew were the horizontal plane rectangles used as shadow receivers (ADR 0006 composite policy, `Frame/ShadowPass.swift`).
CompositorServices offers no automatic occlusion for a Metal layer: whatever colour and depth the app writes is what is shown.
ARKit's `SceneReconstructionProvider` gives the room as `MeshAnchor`s (triangles in shared Metal buffers, a world transform per
anchor), with the world-sensing permission, on the headset only.

## Decision
- **Depth-only occluders in the scene pass.** `RoomOcclusionPass` draws every mesh anchor right after the scene pass clears depth
  and before the environment and the strokes: no fragment function, colour write masks empty, reverse-Z `.greaterEqual`, depth
  write on. Strokes behind the mesh fail the depth test, so their pixels keep the mixed clear colour (alpha 0) and passthrough
  shows the real object. Strokes in front draw unchanged. Pipelines are keyed by amplification, view count and depth format,
  like the shadow receivers.
- **Mixed immersion only.** In full immersion the room is not visible, so nothing occludes.
- **Pushed back 2 cm along the eye ray** (vertex shader). Reconstruction sits a few centimetres proud of real surfaces; without
  the push, paint drawn onto a table (feature 3) would vanish into it. The value is a guess to tune on the headset.
- **Sendable copies, cached per anchor.** `RoomTracking` copies each anchor's positions and triangle indices out of ARKit's
  buffers into a `RoomMesh` value (PlumeInput) with a version number. `CompositorViewProvider` hands the snapshot to every
  `RenderTarget`; the pass keeps one GPU vertex and index buffer per anchor id and rebuilds it only when the version changes.
- **Switchable.** `RenderSettings.roomOcclusion` (default on), `RenderCommand.setRoomOcclusion`, Settings > Room "Hide paint
  behind real objects" and the launch argument `-PlumeRoomOcclusion NO` for A/B comparisons.

## Alternatives considered
- **Write mesh depth only where paint would be hidden** (stencil first, then strokes). Keeps the drawable's depth at 0 where only
  the room is, which may matter to the compositor, at the cost of a second pass over the strokes. Kept in reserve if the headset
  shows artefacts (see Consequences).
- **Occlusion in the composite** (compare stroke depth against a separate room-depth texture). Same result with an extra
  depth target per eye and more bandwidth; no benefit while the scene pass can do it with the drawable's own depth.
- **RealityKit occlusion material.** Not available to a CompositorServices Metal layer (ADR 0002).

## Consequences
- The drawable's depth now holds the room mesh where nothing is painted, with colour alpha 0. Whether the compositor reprojects
  or clips those pixels differently is **headset-only** (docs/device-testing.md, "Room"); if it shows artefacts, the stencil
  variant above is the fallback.
- Mesh latency and edge quality follow ARKit's reconstruction (coarse, a few centimetres); thin objects (chair legs) may not
  occlude. Unverified until seen on a headset.
- Bloom halos of strokes behind an object can still leak around its edge (the halo depth comes from the glow target, ADR 0006).
- Tests: `RoomOcclusionTests` (offscreen, an injected box mesh hides a stroke behind it and leaves one in front alone; off and
  full immersion do nothing; per-anchor buffer cache).
