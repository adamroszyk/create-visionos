# Room, editing and sharing plan (2026-10-19)

Eight features the owner picked on 2026-10-19. Each has a slice that can ship and a list of what only a headset can verify. The code facts behind each slice come from a survey of the tree done the same day.

Rules for all workstreams (several sessions edit this tree at once):
- Make targeted `Edit`s, re-read a file right before editing it, and put new code in new files or extensions. Never rewrite a shared file whole.
- Use your own derived-data and SwiftPM scratch paths under the scratchpad.
- No third-party dependencies. Change a `docs/CONTEXT.md` decision only with an ADR.
- Hands, ARKit providers, WorldAnchor and the compositor are **device-only**. Say so in status notes.

---

## Workstream A: the room (features 1, 2, 3)

### A1. Real occlusion (feature 1)
Today the only real-world geometry drawn is the horizontal plane rectangles used as shadow receivers (`Frame/ShadowPass.swift`). Nothing reads a room mesh.
1. **ARKit.** Add a `SceneReconstructionProvider` to `ARKitTracking.swift`, gated on world sensing like plane detection. Keep a locked snapshot of `MeshAnchor` geometry (positions and indices copied out of the anchor's `GeometrySource` into a Sendable struct). Expose it like `supportSurfaces` and copy it onto `RenderTarget` in `CompositorViewProvider.makeTarget`. Also add vertical planes (walls) as `SupportSurface`-like oriented rectangles; A3 needs them.
2. **Renderer.** Add a new `Frame/RoomOcclusionPass.swift`. It is a depth-only pipeline (no colour writes, `.greaterEqual`, depth write on) keyed by amplification, viewCount and depthFormat, copying the ShadowPass receiver pattern. It runs in the scene pass right after the depth clear and before `environment.encode`, in **mixed immersion only**. Mesh buffers are cached per anchor id and rebuilt on update.
3. **Setting.** `RenderSettings.roomOcclusion` (default on in mixed) plus the launch argument `-PlumeRoomOcclusion NO` for A/B testing. Add a Settings toggle "Hide paint behind real objects".
4. **Tests.** Use `OffscreenViewProvider` with an injected pretend box mesh: a stroke behind the box must leave colour alpha 0 where the box covers it, and a stroke in front must not.
5. **Headset only:** whether compositor depth from mesh pixels with alpha 0 causes passthrough artefacts; mesh latency; edge quality.

### A2. Sketches stay in your room (feature 2)
`WorldAnchor` is unused. Placement is resolved once per open (`RenderEngine.resolvePlacement`, `SketchPlacement`). The spec (app-model-persistence §placements, APP-25) already says anchor IDs live in a device-local `placements.json` keyed by document, never in the `.tilt`.
1. **Pure core.** Add a `PlacementBook` value type in StudioKit: document key → `{anchorID, anchorFromScene (TrTransform), savedAt}`, with JSON Codable load/save, pruning, and tests.
2. **ARKit.** `WorldTrackingProvider` already runs. Add `addAnchor` / `removeAnchor` and an `anchorUpdates` stream of tracked anchors (with `isTracked` and transform) to `ARKitTracking`.
3. **App.** Add "Pin to room" (a palette Tools item and the Studio session bar). It creates a `WorldAnchor` at the current `worldFromTbRoom`, stores it in `PlacementBook` under the sketch's library file name, and re-pins after a grab ends. On open, if the book has an entry and the anchor is tracked, post `.fixed(worldFromAnchor * anchorFromScene)` instead of `.frontOfUser`. If the anchor is not tracked within about 2 s, fall back to the current behaviour. Recenter un-pins.
4. **Sketchbook.** Show a "Pinned in this room" badge for sketches whose anchor is currently tracked.
5. **Headset only:** anchor persistence across launches and rooms, and the 2 cm accuracy.

### A3. Paint onto real surfaces (feature 3)
Only Castle brushes ground today: a vertical point-in-rectangle test against horizontal planes (`SurfaceSnap`).
1. **Pure core.** Add `SurfaceProjection` in PlumeInput. Given a tip position, oriented rectangles (horizontal and vertical) and optional mesh triangles, it returns the nearest surface point within a reach (default 4 cm) plus its normal. It needs hysteresis so a stroke stays on the surface it started on. Unit-test it.
2. **StrokeController.** Add a "Surface" toggle (`PaintSettings.surfacePaint`). While it is on, `feed` projects the tip onto the surface and lifts it 2 mm along the normal, and the brush orientation faces along the normal so ribbons lie flat. A ring cursor shows on the surface when one is in reach.
3. **Palette.** Add a Tools toggle "Surface" and a Studio toggle.
4. **Headset only:** feel and reach tuning.

---

## Workstream B: editing (features 5, 6)

### B1. Select, move, duplicate, delete (feature 5)
Already there:
- `ToolKind.select`
- `PaletteAction.deleteSelection` / `duplicateSelection` / `selectAll`
- `TransformStrokesCommand` (unused)
- `PLCanvasUniforms.params.y` = selectionMix (unread)
- `GizmoMesh`

Missing:
- Nothing observes `.strokesModified`.
- `StrokeHitIndex` never invalidates.
- There is no per-stroke transform.
- `ToolProbe` has no end event or pose.

1. **Model.** Add `DuplicateStrokesCommand` (inserts copies with new ids; undo deactivates them), add `StrokeHitIndex.invalidate(_:)`, and make `TransformStrokesCommand` merge per gesture. Test all of it in `swift test`.
2. **Document.** `PaintDocument.observe` handles `.strokesModified`: it regenerates the geometry, appends it under a new render key, hides the old key, remaps it, and invalidates the hit index. Generation runs off the main actor, as in `PaintTogether.queueGeometry`.
3. **Renderer.** Use plan option B: `DrawItem` gets an optional extra canvas block (`tbRoomFromCanvas × selectionXf`, `params.y` = selection mix), and the brush shaders get a selection tint read from `params.y` (`PlumeBrushCommon.h`). Add a `RenderCommand.setSelection(keys, transform)`. Selected arena ranges are drawn a second time with that block, and their normal draw is skipped.
4. **Input.** The Select tool works like this:
   - Pinch-drag through strokes to add them to the selection, using hits along the path.
   - Pinch on empty space clears the selection.
   - With a selection, a one-hand pinch-and-drag inside the selection bounds moves and rotates it with the hand.
   - A two-hand pinch scales it (reuse `TwoHandTransform`).
   - Release commits a `TransformStrokesCommand`.
   - A GizmoMesh bounding box plus a tint marks the selection.
   - `ToolProbe` gains `phase` (began, moved, ended) and a canvas-space pose.
5. **Palette.** Add a fourth Tools row with Select, Duplicate, Delete and Select All. The panel height must grow to fit. `AppModel.setTool` accepts `.select`, and the SessionBar picker gets Select.
6. **Headset only:** grab feel and selection accuracy.

### B2. Layers (feature 6)
The model and the .tilt round-trip already support Open Brush layers (`SketchLayer`, `LayerInfo`, the stroke `layer` extension). The renderer ignores visibility and layer transforms.
1. **Model.** Add these commands: add, rename, delete (strokes move to layer 0, or are deleted when the user chooses), `setVisible`, set active layer, move strokes to a layer, merge down. Lock is a Plume extra stored in `PlumeExtras.lockedLayers` because Open Brush has no lock. Persist the active layer index in extras. New strokes get the active layer.
2. **Render.** Visibility is `setStrokesVisible` over the layer's keys, combined with stroke `isActive`. Hidden or locked layers are excluded from hit tests (erase, dropper, select). Layer transforms on load are baked into control points (rare in practice; record it in an ADR note).
3. **UI.** Add a Layers sheet in the Studio window (list with eye, lock, rename, add, delete, drag reorder), plus a palette Scene-tab mini control (active layer, next/previous, show/hide).
4. **Tests.** Round-trip an Open Brush layered sketch: visibility survives the save, the active layer is honoured, and erasing on a hidden layer is a no-op.

---

## Workstream C: content and sharing (features 11, 12)

### C1. Icosa Gallery inside the app (feature 11)
There is no network code today. The API recipe is in `docs/research/07-sample-sketch-sources.md`, and the design is in app-model-persistence spec §6.3.
1. **Pure core.** Add `IcosaClient` in StudioKit, written against an injected `HTTPFetching` protocol so it can be tested without a network. It has:
   - `list(query, pageToken, orderBy)` for curated CC-BY / CC0 TILT assets;
   - `asset(id)`;
   - `tiltURL` selection, preferring `POLYGONE_TILT_FORMAT` and never sending a `Range` header;
   - a thumbnail URL;
   - `download → validated .tilt` (checks the 16-byte `tilT` header and the zip; size cap 64 MB).

   Write the model types and fixture-JSON tests.
2. **App.** Add a "Gallery" Sketchbook tab. The network is touched only when that tab opens (default ATS). It has a search field, a grid of remote thumbnails, and a detail view with title, artist, licence, link and "Open" / "Save to My Sketches". A download imports a copy through `library.importCopy` and writes the credit (`AssetId`, plus `SourceId`, `Authors` and licence in `PlumeExtras.credit`). The credit shows in the detail view and survives duplication; this also fixes the existing "duplicate drops credit" bug.
3. **UGC safeguards** (App Review guideline 1.2): curated-only, a "Report" link to Icosa, a local hide-this-author list, and a scheme for hiding brand or IP content from the samples work.
4. **Privacy.** Update `PrivacyInfo.xcprivacy` (no data collected, network only for browsing), the privacy policy draft, and `docs/release` notes. The App Privacy label stays "no data collected".

### C2. Spatial letters (feature 12)
There is no server, by design. A letter is a normal `.tilt` with `PlumeExtras.letter = {from, message, createdAt, replay: "timestamps"}`. It is shared through `ShareLink` (Messages, AirDrop, Mail) with the `.plumeletter` file extension, declared as a new exported UTType that conforms to the Tilt type so older paths still open it.
1. **Replay.** Make a time-based mode for `SketchReveal`: order by the first control-point `timestampMs`, compress gaps longer than 1.5 s, and scale to a target length of 8–30 s. It is driven by the sketch clock, so particles stay in sync. Unit-test the schedule math in core.
2. **Send.** "Send as letter…" in the Sketchbook detail and the palette Save menu. A small sheet takes a short message and an optional "from" name, then writes a temp `.plumeletter` and shares it.
3. **Receive.** `onOpenURL` with a letter opens the immersive space. It places the letter in front of the user (or on the nearest table), shows the "from" and message card, and plays the timed replay with Replay and Keep buttons. Keep imports it into My Sketches.
4. **Headset only:** opening from Messages and the immersion transition.

---

## Workstream D: trace from a photo (feature 13)
There is no PhotosPicker. TLS-27 and FR-FIL-08 cover reference images, and `ImageIndex` / `TiltImage` already round-trip in metadata. `PaletteLayer` is the textured-quad precedent.
1. **Renderer.** Add `UI/ReferenceImageLayer.swift`: textured quads in canvas space (they move with grab and zoom) with opacity, a premultiplied blend and a depth test. They are not bloomed, and they draw after the composite like the palette. Add a `RenderCommand.setReferenceImages([ReferenceImageSpec{id, texture source, canvas transform, aspect, opacity}])`.
2. **App.** In the palette and Studio, "Add reference image" opens a PhotosPicker or the Files importer. For spatial photos (HEIC with stereo), the left image is used. The image is placed 0.8 m in front of the user, facing them. Grab it with a pinch on the image to move and rotate it, scale it with two hands, and set opacity with a slider in the Studio. Pin and unpin it, and delete it.
3. **Save.** Write the image files into the `.tilt` zip and use `metadata.ImageIndex` for the transforms, Open Brush compatible. Round-trip test in core.
4. **Headset only:** grab feel and sharpness.

---

## Order and status
All four workstreams can run in parallel. Their shared touchpoints are `RenderEngine.swift` (A1 scene pass, B1 draw items, D after-composite layer), `AppModel` / `AppModel+Palette.swift`, `PaletteLayout.swift` (A2 and A3 toggles, B1 row) and `project.yml` (C1 and C2 UTTypes).

| Feature | Status |
|---|---|
| 1 Occlusion | built: RoomOcclusionPass (ADR 0014), Settings toggle, `-PlumeRoomOcclusion NO`; Mac GPU tests green, app compiles; headset look/latency unverified (device-only) |
| 2 Pin to room | built: PlacementBook (`placements.json`), WorldAnchor add/remove/updates, session bar + Settings pin, re-pin after grab, Recenter un-pins, Sketchbook badge; core tests green, app compiles; anchors device-only, no palette slot |
| 3 Surface paint | built: SurfaceProjection (planes, walls, room mesh, hysteresis), `PaintSettings.surfacePaint`, flat brush, ring cursor, session bar + Tools + Settings toggles; Mac tests green; feel/reach device-only, no palette slot |
| 5 Selection | built 2026-10-19 (ADR 0015): Duplicate/merged-Move commands, hit-index invalidation, regenerate-on-modify, selection draw (extra canvas block + `brushSelectionTint`, box), Select tool probes (path-select, one-hand grab, two-hand scale, commit on release), palette 4th Tools row, SessionBar picker; core + Mac GPU tests green, app compiles; grab feel and selection accuracy device-only |
| 6 Layers | built 2026-10-19: layer commands (add, rename, delete/move-or-erase, show, lock, active, move strokes, merge down, reorder), lock/active in `PlumeExtras`, layer transforms baked on load, hidden/locked layers out of hit tests, Layers sheet (session bar) + palette Scene-tab layer row; layered round-trip tests green, app compiles; unverified on a headset |
| 11 Icosa Gallery | built 2026-10-19, not seen on a headset or in the simulator: StudioKit `IcosaClient` / `GallerySafety` / `SketchCredit` (fixture-JSON tests green), Sketchbook > Gallery tab (`App/Plume/Gallery`), credit kept in the file so duplicates and paintings over samples keep it; app compiles. Checklist in `device-testing.md` |
| 12 Spatial letters | built 2026-10-19, unverified on device (Messages hand-off, immersion, replay feel): `SketchLetter` + `ReplaySchedule` in StudioKit (tested), `RenderCommand.revealSketchTimed` (tested), `.plumeletter` exported type, send sheet in the Sketchbook, receive card + Replay/Keep (`App/Plume/Letters`). Not built: table placement, palette Save-menu entry |
| 13 Reference images | built, Mac-verified (render + save/load tests, app compiles for the simulator); grab, scale, sharpness and Photos import are headset-only and unverified (`device-testing.md`) |
