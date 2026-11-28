# Gap analysis 07: Widgets, guides, stencils, reference media, models, camera and viewpoint

ID prefix `WDG`. Upstream pinned at c5fb867 (open-source Tilt Brush, Unity 2018). Plume at 9cd7479 plus the working tree.
Upstream paths are relative to `TiltBrush/Assets/Scripts` unless they start with `Assets/`, `Support/` or `ProjectSettings/`.
Plume paths are relative to the `plume-visionos` repo root. Read-only analysis; nothing outside this file was changed.

Units: `App.METERS_TO_UNITS = 10` (`App.cs:42`), so one Tilt Brush unit is 10 cm. "CS" means canvas space, "RS" room space, "SS" scene space.

## 0. Headline findings

1. **Plume has no widget code at all.** There is no widget model, no grab framework, no stencil, no mirror, no media, no camera tool.
   Searched `Widget|widget|Stencil|Mirror|Symmetry|Camera|Snapshot` in `App/` and `Packages/*/Sources`. Hits are limited to: the palette action
   vocabulary (`PlumeUI/PaletteAction.swift:14-48`, a Mirror toggle in `PaletteLayout.swift:205-209`, logic only, nothing consumes it), a
   `TrackingAreaID.Surface.widget` enum value, an offscreen renderer, metadata types, and `TwoHandTransform`.
2. **The app discards all of this data when a sketch is opened, and cannot save.** `SketchLoader.load` reads only `doc.sketch.strokes`
   (`PlumeRender/Geometry/SketchLoader.swift:16-60`). `AppModel.select` never builds a `Sketch(document:)` and nothing calls
   `makeDocument` or writes a `.tilt` (grep over `App/` and `Packages/*/Sources`; the only callers are tests). The "lossless round trip" in section 1.8 is a PlumeCore
   library property today, not an app property. The loader also ignores `SceneTransformInRoomSpace` (`RenderSession.swift:83-96` uses a fixed front-of-user placement).
3. **Real sketches depend on guides and the mirror.** In the 48 `.tilt` files under `Support/Sketches`: 48 carry `Mirror`, 40 carry `GuideIndex`
   (51 stencil states: 43 Cube, 6 Sphere, 2 Capsule; 16 pinned). 34 of the 35 `PerfTest` sketches (all but `Simple`), 4 of 11 `Promoted` and both `Intro` sketches have a stencil that Tilt Brush shows and Plume does not.
   None carry `ModelIndex`, `ImageIndex`, non-empty `Videos` or non-empty `CameraPaths`, so those paths have no fixture anywhere.
4. **The open-source Tilt Brush parity target is smaller than the code suggests.** Video, Auto GIF and Time GIF are not enabled
   (`Assets/PlatformConfigPC.asset:34` serializes one multicam style, which is `Snapshot` (an interpretation of the Unity enum-array encoding, VERIFY in the editor); README:299 and 343-346 say to add the others), GIF encoding was removed
   (`Gif Creation/GifEncodeTask.cs:139-158`), camera-path recording is commented out (`CameraPathCaptureRig.cs:91-108`; README:281-286), video needs an ffmpeg binary that is not in the repo
   (README:288-300; `Rendering/VideoRecorder.cs:27,356-360`), and FBX/OBJ import is compiled out unless `FBX_SUPPORTED` is defined
   (`FbxReader.cs:15`, `Model.cs:402-408`, `Support/fbx/README.md:18`; `ProjectSettings/ProjectSettings.asset:679` does not define it). Notably `.obj` goes through the FBX SDK path
   (`Model.cs:569-570`), so the two bundled default models (`Andy.obj`, `Tiltasaurus.obj`, `Assets/Scenes/Main.unity:9774-9780`) do not load in a stock OSS build.
5. **There is no selfie feature, and `OutputWindowScript.cs` is not a spectator output.** (No `selfie` appears in `Assets` `.cs`, `.unity` or `.prefab` files.) `OutputWindowScript` is the floating text-line and info-card notification system (`OutputWindowScript.cs:20-130,145-165`).
   The spectator-style camera is `DropCamWidget` (its `Camera` renders to `m_TargetDisplay: 0`, `Assets/Scenes/Main.unity:31409`). `SceneSurgery.cs` is an editor-only window (`#if UNITY_EDITOR`, `SceneSurgery.cs:20-27`).
6. **Two different coordinate spaces are used in `.tilt` widget data.** Stencils, images, models and videos are canvas-local. `Mirror.Transform` is the mirror widget's
   room-space (global) transform. Camera-path knots are room-space too. Evidence in section 1.8.
7. **No text, light, sound-clip or portal widgets exist at this commit.** `TextWidgets`, `LightIndex`, `SoundClips`, `Portals` are Open Brush additions (Plume keeps them raw: `SketchMetadata.swift:7-9`).
   Layers are also Open Brush: upstream has only dev-only `Test_AddLayer` (`SceneScript.cs:170-218`).
8. **Several statements in Plume's specs disagree with upstream** (details in section 4.12), notably `BringToUser` (`input-ui-tools-spec.md:1215`) and a "Plane" guide in `renderer-spec.md:1477`.

## 1. Upstream scope

### 1.1 The widget framework (`GrabWidget` and `WidgetManager`)

Every grabbable thing is a `GrabWidget` (`Widgets/GrabWidget.cs`, 1,608 lines). Class tree and sizes:

| Class | File | Lines | Role |
|---|---|---|---|
| `GrabWidget` | `Widgets/GrabWidget.cs:23` | 1608 | State machine, velocity/toss, snapping, pin, intro animation, size API |
| `MediaWidget` | `Widgets/MediaWidget.cs:20` | 107 | Signed uniform size, container bloat, dormancy visuals |
| `Media2dWidget` | `Widgets/Media2dWidget.cs:20` | 217 | Quad + background + "missing" placeholder, collider bloat |
| `ImageWidget`, `VideoWidget` | `ImageWidget.cs:22`, `VideoWidget.cs:20` | 206, 176 | Reference image, reference video |
| `ModelWidget` | `Widgets/ModelWidget.cs:22` | 528 | Imported 3D model |
| `StencilWidget` (abstract) | `Widgets/StencilWidget.cs:22` | 389 | Guide base; `CubeStencil` 489, `SphereStencil` 102, `CapsuleStencil` 316, `EllipsoidStencil` 293 |
| `SymmetryWidget` | `Widgets/SymmetryWidget.cs:30` | 377 | The mirror |
| `CameraPathWidget` (+ 4 knot classes, `CameraPath`, `CameraPathTinter`) | `Widgets/CameraPathWidget.cs:20` | 638 + 1562 + ~650 | Camera-path container |
| `CameraPathPreviewWidget` | `Widgets/CameraPathPreviewWidget.cs:20` | 183 | The grabbable "camera" that travels along a path |
| `DropCamWidget` | `Widgets/DropCamWidget.cs:36` | 327 | Spectator camera (desktop display) |
| `SelectionWidget` | `Widgets/SelectionWidget.cs:20` | 273 | Box that makes a stroke selection grabbable (selection analyst owns it) |
| `PanelWidget`, `PlanarWidget` | `PanelWidget.cs:20`, `PlanarWidget.cs:14` | 185, 151 | Floating UI panels; `PlanarWidget` is used only by the YouTube/Twitch chat windows |
| `GrabWidgetHome`, `WidgetPinScript` | `GrabWidgetHome.cs:20`, `WidgetPinScript.cs:21` | 112, 293 | Snap-home marker; pin visual |
| `StencilRaycastHint` | `Widgets/StencilRaycastHint.cs:19` | 23 | Data-only component (`m_RaycastHint`); referenced nowhere (searched `.cs`, `.prefab`, `.unity`) |

**State machine** (`GrabWidget.cs:24-30,727-765`): `Showing` (timer 0 to `m_ShowDuration`, 0.2 s in every prefab) then `Visible` (velocities integrate), `Tossed` (velocity kept, timer `m_TossDuration` = 0.25 s, then `Show(false)`), `Hiding`
(timer falls to 0, then a `HideWidgetCommand` is recorded if `m_RecordMovements`, else `Hide()`), `Invisible`. Spawning plays an intro animation (`InitIntroAnim` `:1365-1402`,
`UpdateIntroAnim` `:1418-1449`): position lerps from the spawn pose to the target, rotation slerps, plus a spin about local Z of `softT * m_IntroAnimSpinAmount` (360 degrees in every widget prefab and the mirror; 0 for the drop camera) with
`softT = 1 - cos(pi/2 * (1 - t))`. Widgets created from a panel button spawn at the button and end at `Lerp(spawn, brushController, 0.8)` with the controller's rotation (`Commands/CreateWidgetCommand.cs:20,43-50`).

**Candidate selection** (`WidgetManager.cs:995-1071`, `SketchControlsScript.cs:1480-1560,1936-2024`). Each frame, per controller (brush or wand): skip if the controller is more than `m_GazeMaxAngleFromFacing` = 70 degrees
off the gaze direction (`Main.unity:27723`); for each active widget skip disabled ones, hidden stencils, already-selected widgets, and (while deselecting) anything but panels; take `GetActivationScore(controllerPos)`; keep scores >= 0.
Scores: box-collider widgets return -1 outside the box and `mean(1 - |p_i|/half_i)` inside (`GrabWidget.cs:1312-1336`); stencils multiply by `(1 - size/maxSize)^2` so a small stencil inside a large one wins
(`SphereStencil.cs:46-53`, `CubeStencil.cs:239-245`, `CapsuleStencil.cs:222-261`, `EllipsoidStencil.cs:145-152`); images and videos by `1 - |size|/maxSize` (`Media2dWidget.cs:201-216`); models use a collider-local variant
(`ModelWidget.cs:243-257`) and additionally a GPU intersection pass (radius 0.3, at most 8 hits, results valid for 5 frames: `Main.unity:27267`, `SketchControlsScript.cs:1936-2024`). The best score wins. Grabbing needs the
controller grip, is blocked while the Activate (paint) input is held, and a widget in a group expands to the whole group through the selection widget (`SketchControlsScript.cs:1522-1527,1556-1561`, `SelectionManager.cs:383-402`).
Entering a widget triggers a haptic tick of `HapticDuration` (0.025 s default), leaving 0.03 s (`SketchControlsScript.cs:373-390`).

**One-hand grab** (`SketchControlsScript.cs:1585-1690`, `2031-2038`; `GrabWidget.cs:953-997`): at grab start `base = controller^-1 * widget`; every frame `widget = controller * base` goes through `RecordAndSetPosRot`,
which records a `MoveWidgetCommand` (merged until `final`). Pinned widgets do not move; with a pinned widget a second grip grabs the world instead (`:1683-1688`). `PinWidget` pins or unpins the held widget
(`:1620-1640`).
**Two-hand grab** (`:1693-1880`): needs `m_AllowTwoHandGrab` (1 on stencils, media; 0 on the mirror and camera path). Uniform: `MathUtils.TwoPointObjectTransformation` with `deltaScale` clamped to
`size range / extents`, pivoting on the hand that started inside the widget (`:1807-1860`), haptic buzz of 0.05 s at either size limit. Axis-locked (stencils): the axis is inferred once at grab start and kept
(`GetInferredManipulationAxis`); `App.Config.m_AxisManipulationIsResize` is 1 (`Main.unity:3253`), so `MathUtils.TwoPointObjectTransformationAxisResize` is used (edges follow the hands; shrinkage clamped so an edge never passes a hand).
**Release** (`:1585-1620`): the last 0.1 s of controller poses (`kControlPointHistoryMaxTime`, `:173,2401-2470`) give linear and angular velocity, passed to `SetVelocities` (`GrabWidget.cs:523-585`).

**Velocity, drift and toss** (all tunables `GrabWidget.cs:47-62`): decay time constants 0.1 s for both linear and angular velocity (exponential, `exp(-dt/0.1)`); zero below 0.001 squared units; inherit only if linear speed > 0.8 u/s or
angular speed > 25 deg/s; clamp drift distance to 1 unit and 30 degrees (`maxVel = maxDist / decayTime`); stencils, the mirror and the camera path set `m_DisableDrift` (no drift); images, videos and models drift. **Toss to delete**: `IsHideToss` (`:442-459`) returns true if the widget allows it
(`m_AllowHideWithToss`: stencils, models, images, videos; not the mirror, not the camera path), is not pinned, and `|v_linear + omega x r| >= m_TossThresholdMeters` = 3 m/s where `r` is the centre-of-mass offset from the release pivot,
length-clamped to `m_TossMaxPivotDistMeters` = 0.33 m (`SketchControlsScript.cs:316-320`, `Main.unity:27269-27270`). A tossed widget flies for 0.25 s, then hides; undo restores it (`HideWidgetCommand.cs:51-67`).

**Rotation snap** (`:202-211,611-624,1027-1068,1113-1153`): holding the context-click (`MenuContextClick`) while grabbing (not pinned) enables snapping, with a 0.2 s hold-over (`m_SnapDisabledDelay`).
The valid rotations are all `Euler(roll, yaw, pitch)` with each angle in {-180, -90, 0, 90, 180} (125 entries, 24 distinct), expressed relative to the scene. The nearest by `|dot|` wins; a change of nearest only commits if the
held rotation is more than `m_ValidSnapRotationStickyAngle` (65 degrees on stencils, models, images; 0 on the mirror) away from the previously chosen snap. While snapping, the widget sits at the snapped pose and a translucent "snap ghost"
(`m_SnapGhostMaterial`) shows the raw hand pose (`:989-992`). Translation re-pivots about the grab point so the grab spot stays put (`:1048-1051`).
**Home snap** (`GrabWidgetHome.cs`, `GrabWidget.cs:1084-1153`): while snapping, if the widget's lowest face is within `m_SnapHomeDistance` of the scene-origin "home" (1 unit = 10 cm; 3 units = hint-line range; the mirror's own home uses 0.2) it is
placed flat on home (`Main.unity:2147-2150,27025-27028`). The hint line is drawn when inside hint range but outside snap range (`WidgetManager.cs:660-679`). Camera paths and off-centre models cannot snap home (`CanSnapToHome`).

**Pinning** (`GrabWidget.cs:1159-1220`, `WidgetPinScript.cs`, `Tools/PinTool.cs`, `Commands/PinWidgetCommand.cs`): `AllowPinning` is true for stencils, models, images, videos (`m_AllowPinning`; `App.Config.m_AllowWidgetPinning` is 1,
`Main.unity:3258`). A pinned widget ignores grabs (the pin wobbles and the controller pulses: 3 pulses, 0.10 s apart, 0.07 s long). The pin object has five states `None, Entering, Wobbling, Pinned, Removing`; prefab values:
spawn offset (8, 8, 0), scale range 0.05 to 10, enter speed 150, penetration 0.75 (models 0.25, images 0), wobble 1 s at 10 degrees and speed 500, display 0.25 s, unpin pop 15, spin 200 deg/s, fall 1 s with drag 0.999 and gravity -65
(`Assets/Prefabs/WidgetPin.prefab:48-60`). `PinTool` is a toggle tool (an orb that pins or unpins what it touches). `PinStates` are saved. Pin lists are rebuilt on every widget change (`WidgetManager.cs:867-907`).

**Dormancy**: `WidgetsDormant` is set true when a stroke starts (`PointerManager.cs:837`, `App.cs:1156`) and cleared when a media widget is created (`MediaWidget.cs:33`), a widget is grabbed (`SketchControlsScript.cs:1908`), the world is grabbed (`:2255`) or the pin tool opens (`PinTool.cs:51`). Dormant widgets keep working but
lose tint, highlight and haptics (`GrabWidget.cs:1227-1235`, shader global `_WidgetsDormant`).

**Undo** (`Assets/Scripts/Commands/`): `CreateWidgetCommand` (undo hides, redo restores via `RestoreFromToss`), `MoveWidgetCommand` (types Guide, Media, Symmetry, Selection; merges consecutive moves of one widget until `final`,
absorbs a following Hide, Pin or selection Delete as children: `MoveWidgetCommand.cs:114-178`), `HideWidgetCommand` (undo restores pose and size), `PinWidgetCommand` (merge rules in its comment, `PinWidgetCommand.cs:40-51`),
`StencilsVisibleCommand`, `SymmetryWidgetVisibleCommand`, `GroupStrokesAndWidgetsCommand`. `Create`, `Move` and `Hide` return `NeedsSave = true`; `Pin`, `StencilsVisible` and `SymmetryWidgetVisible` do not override it (so a pin change alone does not mark the sketch dirty, although `PinStates` are saved).

**Registry** (`WidgetManager.cs:127-134,909-973`): one list per concrete type (model, stencil, image, video, camera path, other), pin and unpin lists, a batch-id map for GPU picking, and vertex budgets (`m_ModelVertCountScalar` 0.2
at `Main.unity:27725`, `ImageWidget` scalar 0.0075 at `Assets/Prefabs/ImageWidget.prefab:89`; each model mesh or image costs one unit of "tilt meter").

### 1.2 Widget inventory (deliverable 1)

Plume columns: R = rendering status, I = interaction status, F = `.tilt` data in PlumeCore. All R and I cells are **Missing** unless stated, because no widget exists in `App/` or `Packages/PlumeRender`.

| Widget | What it does | Interactions | Serialization (`metadata.json`) | Plume R / I / F |
|---|---|---|---|---|
| **ModelWidget** (`ModelWidget.cs`) | Instance of an imported mesh from the Media Library or a Poly asset id; many instances share one `Model` | Grab, two-hand scale, pin, toss, snap, duplicate, group; picked by GPU intersection; initial size so the longest side is 0.25 m (`kInitialSizeMeters_RS`, `:22,199`); size range `[0.025, 5000] / maxExtent` (`ModelWidget.prefab:73-74`) | `ModelIndex[]`: `{FilePath or AssetId, InSet, PinStates[], Transforms[] (legacy, bounds-centred), RawTransforms[] (pivot-based), GroupIds[]}`, canvas-local, `scale` = signed uniform multiplier of the original mesh. Entries sorted by `"FilePath:"/"AssetId:"+key`, instances by `dot(translation, (65536,256,1))` (`MetadataUtils.cs:43-45,68-111`). Missing models are kept and re-saved (`ModelCatalog.cs:37,53-75,113-121`) | R Missing / I Missing / F Done (`SketchMetadata.swift:61-102,376-387,483`; no test with a real `ModelIndex`) |
| **ImageWidget** (`ImageWidget.cs`) | Textured quad of a reference image; alpha-cutout 0.5 shader `Custom/ReferenceImage`; optional legacy 0.75 tint | Grab, scale (negative = flip), pin, toss, snap, duplicate, group; dropper samples pixels (`WidgetManager.cs:975-993`, `ImageWidget.cs:165-173`); size range `[0.05, 2000]` (`ImageWidget.prefab:74-75`) | `ImageIndex[]`: `{FileName, AspectRatio, PinStates[], TintStates[], Transforms[], GroupIds[]}`, canvas-local, `scale` = signed size (`MetadataUtils.cs:158-195`) | R Missing / I Missing / F Done (`SketchMetadata.swift:105-146,388-402,484`) |
| **VideoWidget** (`VideoWidget.cs`) | Textured quad driven by a looping `VideoPlayer`; state restored on load | Same as image plus play/pause, volume, scrub slider (`GUI/VideoPositionSlider.cs`, `VideoButton.cs`) | `Videos[]`: `{FilePath (relative to Media Library/Videos), AspectRatio, Pinned, Transform, Paused, Time, Volume, GroupId}` (`MetadataUtils.cs:113-132`) | R Missing / I Missing / F raw only (kept as an untyped JSON tree; `Videos` defaults to `[]`: `SketchMetadata.swift:491`) |
| **CubeStencil** (`CubeStencil.cs`) | Box guide; hard-edged surface magnet; strokes stay inside the face | Grab, two-hand uniform or axis-locked scale (X, Y, Z), pin, toss, snap, duplicate; paint magnetization | `GuideIndex[]` entry `Type:"Cube"`, `States[{Transform (scale 0), Extents (full edge lengths), Pinned, GroupId}]`, canvas-local (`StencilWidget.cs:63-81`) | R Missing / I Missing / F Done (`SketchMetadata.swift:149-214`) |
| **SphereStencil** | Sphere guide | Uniform scale only | `Type:"Sphere"`, `Extents = (d, d, d)` | same |
| **CapsuleStencil** | Capsule guide (cylinder plus two caps) | Scale along Y (height) or XZ (radius), inferred from the second hand | `Type:"Capsule"`, `Extents = (2r, h, 2r)`, requires `x == z`, `y >= x` (`CapsuleStencil.cs:35-53`) | same |
| **EllipsoidStencil** | Ellipsoid guide; non-uniform axis scaling | Axis X, Y, Z or plane XY, XZ, YZ from the hand offset | `Type:"Ellipsoid"`, `Extents` full axes | same |
| Stencil enum entries `Plane, Cone, Cylinder, InteriorDome, Pyramid` | Names reserved in the file format; **no prefab or class exists** (`WidgetManager.cs:25-35`, stencil map has four entries at `Main.unity:27726-27738`) | none | accepted on read as written | F Done (enum present: `SketchMetadata.swift:149-151`) |
| **SymmetryWidget** (`SymmetryWidget.cs`) | The mirror: a reflection plane (single mode) or rotation axis (four-way mode) with guide beams, title and hint text | Grab (one hand, no pin, no toss, no drift), snap (yaw quantized to 15 degrees, or tilt-snap to a horizontal plane), self-levels to upright, spin, summon, reset to home | `Mirror: {Transform}`, written on every save even when symmetry is off; **room-space** (see 1.8) | R Missing / I Missing (palette action exists, `PaletteAction.swift:38-39`, unconsumed) / F Done (`SketchMetadata.swift:341,403,485`) |
| **CameraPathWidget** (`CameraPathWidget.cs`) | Container of position, rotation, speed and FOV knots plus 30-point Hermite segments | No whole-widget grab; per-knot grab (radius 0.3 = 3 cm), tangent handles, vertical speed and FOV handles | `CameraPaths[]`: `{PathKnots[{Xf, TangentMagnitude}], RotationKnots[{Xf, PathTValue}], SpeedKnots[{Xf, PathTValue, Speed}], FovKnots[{Xf, PathTValue, Fov}]}`, **room-space** (`SketchMetadata.cs:490-540`; the doc comment at `:166-206` is stale) | R Missing / I Missing / F raw only (`CameraPaths` defaults to `[]`: `SketchMetadata.swift:492`) |
| **CameraPathPreviewWidget** | Grabbable camera that rides a path (preview, record) | Grab projects onto the path; override while a rotation or FOV knot is held | not saved | Missing |
| **DropCamWidget** | Spectator camera shown on the desktop display; modes Head Camera (slow follow), Stationary, Figure 8, Circular | Grab, snap (level yaw, vertical offset only) | not saved | Missing (research 04 says Drop: `docs/research/04-interaction-ui.md:150`) |
| **SelectionWidget** | Box around the current selection | Grab, scale, toss deletes the selection, duplicate | not saved (the selection bakes into strokes and widget poses) | owned by the selection analyst |
| **PanelWidget** | Floating UI panels as widgets | Grab (advanced mode only), toss to dismiss | not saved | replaced by Plume's palette and SwiftUI windows |
| Placeholders (`Media2dWidget.SetMissing`, `ModelCatalog.AddMissingModel`) | Show "Missing Image" or keep unresolved model data so a re-save is lossless | none | the same entries | Missing (data is kept raw, which already gives the lossless behaviour) |
| **Not in this commit** | Text, light, sound-clip, portal widgets | n/a | n/a | n/a |

### 1.3 Stencils: behaviour needed to port (deliverable 2a)

**Shapes and constants** (prefabs in `Assets/Prefabs/Stencils/`, stencil map `Main.unity:27726-27738`; sizes are in canvas units):

| | Cube | Sphere | Capsule | Ellipsoid |
|---|---|---|---|---|
| `Extents` meaning | `size * aspect`, full edge lengths | `(size, size, size)` = diameter | `(size*2r, size*h, size*2r)`, `h = 2` fixed after `NormalizeHeight` | `size * aspect`, full axes |
| Spawn size | prefab root scale 2 (`StencilCube.prefab:184`) | 2 | 2 | aspect `(1, 0.7073, 0.7073)` (`EllipsoidStencil.cs:32,95`) |
| Size range | 0.1 to 200 | 0.1 to 200 | 0.05 to 200 | 0.1 to 200 (min aspect 0.2: `:50`) |
| Lift slope `m_PointerLiftSlope` | 0.000175 | 0.0002 | 0.0002 | 0.0002 |
| Closest point | clamp + hard-edge face lock (below) | `center + normalize(p-c) * abs(size) * 0.5 * canvasScale`; normal = `p-c` (`SphereStencil.cs:38-44`) | project onto the cylinder axis; caps beyond `halfY = (h - 2r)/2`; zero-normal fallbacks `(0,0,1)` and `(0, sign(y), 0)` (`CapsuleStencil.cs:263-292`) | Newton iteration, `MathEllipsoidAnton.ClosestPointEllipsoid` (30 iterations, stereographic parametrization, MIT, 273 lines: `Assets/ThirdParty/GraphicsAnton/MathEllipsoidAnton.cs:33-55`); normal `normalize(closest / halfExtent^2)` (`EllipsoidStencil.cs:117-143`) |
| Rotation snap sticky angle | 65 | 65 | 65 | 65 |
| Material | `StencilSurfaceCube.mat` | `...Sphere.mat` | `...Capsule.mat` | reuses `...Sphere.mat` (`StencilEllipsoid.prefab:175-176`) |

All four have `m_AllowSnapping`, `m_AllowPinning`, `m_AllowHideWithToss`, `m_DisableDrift`, `m_RecordMovements`, `m_AllowTwoHandGrab` set to 1, `m_GrabDistance` 0.2, `m_CollisionRadius` 1.2.
A new stencil's size is `prefabScale / canvasScale` (`StencilWidget.cs:104-119`), so it always spawns **2 units (20 cm) wide in room space** regardless of the scene zoom.

**Magnetization** (`WidgetManager.cs:681-773`, called from `FreePaintTool.cs:96-107` every frame for the brush pointer). All distances are in **room (global) space**, not canvas space:

1. Return if stencils are hidden (`StencilsDisabled`), unless the user flag `GuideToggleVisiblityOnly` is set.
2. **If a stroke is being drawn** (`PointerManager.IsLineEnabled()`): if there is no `ActiveStencil` do nothing; else `pos = closestSurfacePoint(activeStencil, pos)`, `rot = LookRotation(surfaceNormal)`, `SetInUse(true)`.
3. **Otherwise**: remember `prev = ActiveStencil`, `activeStencil = null`. For up to 16 stencils (`m_StencilBucketSize`): `SetInUse(false)`; skip when `|collider.bounds.center - pos|^2 > attract^2 + bounds.extents.sqrMagnitude`; compute the closest surface point;
   `score = 1 - |closest - pos| / attract` with `attract = m_StencilAttractDist` = 0.5 unit = **5 cm** (`Main.unity:27739`); the best score above 0 wins; remember the previous stencil's score.
4. Hysteresis: if the previous stencil was in range and a different one won, keep the previous one when `prevScore + 0.1 (m_StencilAttachHysteresis) > bestScore`.
5. If a stencil is active: `SetInUse(true)`, `pos = surface point`, `rot = LookRotation(normal)` with no flip, so ribbons lie flat on the surface. When the active stencil changes the pointer preview line is disabled.

`SetInUse(true)` tints the stencil white, `false` dims it to grey 0.323 (`StencilWidget.cs:214-222`).

**Cube face lock** (`CubeStencil.cs:203-465`; prefab has `m_HardEdges = 1`, `m_StayInsideEdges = 1`, `m_PreviewClampPreference = 1.1`, `m_StickyFaceHalfWidthBloat = 0.075`; `cornerSnapDist` at `:29` is declared and unused):
- While not painting, `SetInUse(false)` clears `m_LastQueriedFace` each frame (copying it to `m_StickyFace`), so the face is re-chosen every frame by `FindClosestPointOnBoxSurfaceHardEdges`: bloat the two half-widths perpendicular to the sticky face by 0.075, clamp
  the point to the box, then force the axis with the smallest `halfWidth - |p|` to its face (the "push out by the shortest route" rule, `:389-432`). The chosen face becomes `m_LastQueriedFace` (`NormalToFaceMap`, `:135-153`).
- While painting, nothing resets the face, so the stroke stays on that face. With `m_StayInsideEdges`, `FindClosestPointWithStrokeInFace` (`:247-352`) keeps the brush inside the face: `maxStrokeSize = aspect * 0.725 * size * canvasScale * halfWidth`
  (`maxUnitBrushSize`, `:30`); if the brush (`MainPointer.BrushSizeAbsolute`) is larger than that on either face axis nothing is clamped; otherwise `insideBorder = halfWidth - brushSize/2 * (1/aspect) / (size * canvasScale)` and the point is clamped to it.
  At corners the axis to clamp is chosen by comparing `|a| - border_a` with `|b| - border_b * 1.1` (the preference factor multiplies the border term, as written upstream) in preview mode (straight-edge on), and is remembered in `m_ClampedFace` while drawing.

**Surface lift** (`StencilWidget.cs:232-249`): painting on a stencil grows its `Extents` by `m_PointerLiftSlope * distance * (1,1,1)` per move, with Kahan compensation, so layered strokes build outward. `distance` is the pointer movement in canvas units
(`PointerScript.cs:479-487`, main pointer only and only when no straight-edge creator is active) and the brush adds 1 per straight-edge replay frame (`PointerManager.cs:778-781,892-895`). `BrushStrokeCommand` stores the line length and reapplies or removes the lift on redo and undo
(`BrushStrokeCommand.cs:20-28,60-98`), merging lengths of group-continue strokes. The grown extents are saved, so lift is part of the data.

**Manipulation axis inference** (`GetInferredManipulationAxis`, evaluated when the second hand grips): if the second hand is inside the widget, uniform scale. Cube: the largest component of `|primary - secondary|` in object space gives X, Y or Z
(`CubeStencil.cs:91-105`). Capsule: `|secondary_OS.y| > bodyHeight/height` gives Y, else XZ with the hand-to-hand vector flattened about the capsule up axis (`CapsuleStencil.cs:81-92,129-139`). Ellipsoid: max dot of `|delta|`
with `X, Y, Z, XY, XZ, YZ` normalized directions (`EllipsoidStencil.cs:156-176`). Sphere: never. Scaling applies `deltaScale` to the axis (`RecordAndApplyScaleToAxis`, undoable through `MoveWidgetCommand.CustomDimension`: cube and ellipsoid store
the aspect, capsule `(r, h, r)`).

**Visibility and gating**: `StencilsDisabled` hides all stencil meshes but keeps their colliders; stencils cannot then be grabbed (`WidgetManager.cs:530-546,1048-1050`). Switching to basic panels forces it on and sets symmetry to none
(`SketchControlsScript.cs:3915-3925`). `StencilsVisibleCommand` makes the toggle undoable. Pinned stencils live on a separate physics layer so the pin tool can find them (`StencilWidget.cs:364-387`).

**Rendering** (`Assets/Shaders/StencilSurface.shader`, materials `Assets/Materials/StencilSurface{Cube,Sphere,Capsule}.mat`): procedural grid drawn in two alpha-blended passes, back faces first with `createStencilGrid(size x2, width x0.5, uv-width x0.25)`, then front faces
with `(1, 1, 0.5)`. Material values: `_GridSize` 0.2, `_GridWidth` 0.01, `_UVGridWidth` cube 0.05, capsule 0.2, sphere 0.025; `_Color` (0.169, 0.169, 0.169, a 0.491); `_BackColor` (0.684, 0.699, 1.0, a 0.61). The grid is multiplied by 1, 2, 4, 8, 16 as
the scene scale falls below 5, 1, 0.5, 0.25, so line density follows zoom. Interior lines fade with depth (`smoothstep(0.95, 0.985, z/w)`). Vertices are pushed back by `0.0025 * w` unless the user is manipulating a stencil, and `_WidgetsDormant` raises alpha to
at least 0.5. Selection and highlight keywords recolour the grid. `_LocalScale` is fed each time the size changes (`StencilWidget.cs:294-309`).

### 1.4 Mirror and symmetry: behaviour needed to port (deliverable 2b)

**Modes** (`PointerManager.cs:36-41,572-606`): `None`, `SinglePlane` (2 pointers), `FourAroundY` (4), `DebugMultiple` (3, keyboard F2 only: `SketchControlsScript.cs:1206-1212`). `m_MaxPointers` is 10 in the scene (`Main.unity:1130`). The mode is **not saved**; only the widget pose is.
`NewSketch` resets the widget to home (`SketchControlsScript.cs:4190`); `App.cs:1102,1257` clear the mode on new and load. `SymmetryPlane`/`SymmetryFour` global commands toggle (`:3614-3631`); basic mode forces none (`:3923-3925`); `SummonMirror` is enabled only for `SinglePlane`
(`:4274-4275`).

**Single plane** (`PointerManager.cs:655-672`, `PlaneExtensions.cs:20-69`): plane `= Plane(widget.right, widget.position)` in room space (`SymmetryWidget.cs:59-63`). The mirrored pointer pose is
`plane.ToTrTransform() * mainPose * kReflectX`, where `ToTrTransform = TRS(2*distance*normal, AngleAxis(180, normal), -1)` and `kReflectX` is the reflection across the X plane. The extra `kReflectX` makes the result a proper rotation (no negative scale), chosen
because brush geometry is symmetric in object-space X. Colour, size, brush and pressure are copied (`CopyInternals`, `:601`). If any stencil is active the mirrored pointer is pushed forward by `m_SymmetryPointerStencilBoost` = 0.001 unit
(`:663-670`, `Main.unity:1140`) to avoid z-fighting with the main stroke on an orthogonal plane stencil.
**Four around Y** (`:674-691`): `angle = 360 / 4`; `aboutY = widget * R_y(angle) * widget^-1` (rotation about the widget's own Y axis through its position); pointer `i` uses `aboutY` stacked `i` times applied to the main pose.
**Strokes**: on finalize, the first pointer's stroke is the lead, every other active pointer's stroke gets `IsGroupContinue` and must have an identical head timestamp (`PointerManager.cs:968-994`). Undo therefore removes all copies together
(`BrushStrokeCommand.Merge`, `BrushStrokeCommand.cs:102-114`). Brushes that need the plane themselves (Snowflake) read it from the widget (`Brushes/SnowflakeBrush.cs:41`).

**Widget behaviour** (`SymmetryWidget.cs`; scene values `Main.unity:10455-10525`): grab distance 0.5, one-hand only, no pin, no toss, no drift, records `MoveWidgetCommand`. Default pose: 15 units (1.5 m) above the canvas origin with identity rotation at app start (`Main.unity:10443`), i.e. the plane x = 0
(`m_Home` is fixed to that scene-space pose at Awake: `:88-90`). Releasing inside the home snap radius (0.2 unit) calls `ResetToHome` (`:320-349`).
- **Guide beams** (`SetMode`, `:95-112`): SinglePlane shows Up, Down, Front, Back, hides Left and Right and hides the left-right mesh; FourAroundY shows Left, Right, Front, Back and the left-right mesh. Beam length is `3 m * 10 * showRatio`.
- **Self-levelling** (`OnUpdate`, `:121-149`, only when not held, not spinning, no snap drift): rotate about the plane normal so widget up approaches room up: `angle = signed angle(up_OS, desiredUp_OS about right)`; apply `angle * 0.2` per frame when
  `stability > 0.1` and `|angle| > 0.05` degrees. Frame-rate dependent (no `dt`).
- **Free spin** (`:165-194`): when the angular speed exceeds `m_AngVelDampThreshold` = 600 deg/s the widget keeps spinning; it rotates about the normal toward the nearest arm alignment at most 100 deg/s with a 0.75 s decay.
- **Snap** (`GetSnappedTransform`, `:229-289`, context click held): if the plane's horizontal tilt (`roll`) exceeds `m_SnapAngleXZPlane` = 67.5 degrees (42.5 if it was already above; `m_SnapXZPlaneStickyAmount` = 25) the plane snaps horizontal (normal vertical);
  otherwise yaw is quantized to 15 degrees (`m_SnapQuantizeAmount`) with a 1 degree sticky pad (`m_SnapStickyAngle`).
- **Summon** (`BringToUser`, `:351-366`): position `= brushController + normalize(brushController - head) * 1.25 + up * 2` (units, i.e. 12.5 cm and 20 cm), rotation unchanged, recorded as a final `MoveWidgetCommand`.
- Showing plays the mirror sound (`:368-375`); `SymmetryWidgetVisibleCommand` is the undoable toggle. **Quirk**: its undo flips between `None` and `SinglePlane` only (`SymmetryWidgetVisibleCommand.cs:26-43`), so undoing "turn four-way off" turns single-plane on.

**Straight-edge guide** (`StraightEdgeGuideScript.cs`, shapes Line, Circle, Sphere) is a neighbouring guide owned by the tools analyst. Values: snap 0.1 s hold-over (`:21`), `ApplySnap` snaps the drag vector to the 0, 45 and 90 degree cones about +Y with 22.5 degree decision
thresholds (`:108-130`), meter shows `floor(m * 100)/100` metres above 0.01 m (`:135-177`).

### 1.5 Reference images, videos and models

**Libraries** (`App.cs:1706-1793`): `<UserPath>/Media Library/{Models,Images,Videos}` plus `Snapshots`, `Videos`, `VRVideos` siblings (`:1815-1825`). A readme is written, default content is seeded once
(models `Andy` and `Tiltasaurus` as `.obj/.mtl/.jpg`, image `TiltBrushLogo.png`, video `animated-logo.mp4`: `Main.unity:9774-9780,9747-9748,9956-9957`), and a file watcher marks the catalog dirty on any change
(`ModelCatalog.cs:83-90`, `ReferenceImageCatalog.cs:69-75`, `VideoCatalog.cs:50-56`). Widgets reference files by path **relative to the library**; images by bare **file name** only (`ImageIndex.FileName`).

**Images.** Only `.jpg .jpeg .png` (`ReferenceImageCatalog.cs:296-301`). Each image has an icon texture of at most 256 px (`MAX_ICON_TEX_DIMENSION`, `:27`) and a lazily acquired full-size texture (ref-counted: `ReferenceImage.cs:103-125`); loading is budgeted to
1 texture creation per frame and 4 loads per frame (8 in the compositor) (`:22-26`). Decoded textures are cached on disk (`Images/Cache/<file>/{Signature,Icon,Image,AspectRatio}.bin`: `ImageCache.cs:20-40`). Platform limits are unlimited on PC and
10 MiB / 4096 px / resize to 1024 on mobile (`PlatformConfigPC.asset:17-19`, `PlatformConfigMobile.asset:17-19`). Widget: a quad scaled `(aspect, 1)`; initial `m_Size` is chosen so the longer side is constant:
`landscape: 2/aspect/canvasScale, portrait: 2*aspect/canvasScale`, clamped to `[0.05, 2000]` (`ImageWidget.cs:135-144`, `Media2dWidget.cs:84`, prefab `m_StartScale` 2). Collider: mesh size plus `m_ColliderBloat` 0.1 and a z `m_ContainerBloat` 0.4
(`ImageWidget.prefab:72,80`). Shader `Custom/ReferenceImage` (`Assets/Shaders/ReferenceImage.shader:14-90`): UV rescaled by aspect, `c = tex * _Color`, `discard` if `a < _Cutoff (0.5)`, multiply rgb by 0.75 when `_LegacyReferenceImageTint > 0`
(images saved with `TintStates` true, a pre-M15 bug kept for fidelity), optional grayscale. A missing file shows a "Missing Image" placeholder with a question mark and keeps its aspect and name (`Media2dWidget.cs:182-199`). Images are free of z-fighting at home snap via a random 0.0001 to 0.0011 offset when facing straight up or down (`:91,105-111`).
The dropper samples a point: `GetNearestImage` takes the image whose quad contains the point (|x|, |y| <= 0.5 in quad space, |z| <= maxDepth/|size|) with the smallest |z|, then `GetPixelBilinear` (`WidgetManager.cs:975-993`, `ImageWidget.cs:165-173`).

**Videos.** Extensions `.mp4 .mkv .mov .txt` (a `.txt` holds a URL) (`Main.unity:9959-9963`). `ReferenceVideo` owns a `VideoPlayer` (API-only render, looping, `skipOnDrop`, direct audio muted per track until a controller sets volume)
and hands out ref-counted `Controller`s; the player stops when the last controller is disposed (`ReferenceVideo.cs:31-135,186-252`). Thumbnails are 128 px on the long side after frame 1 (`:273-306`). Widget size normalised like images from `m_StartScale` 0.1.
State saved and restored: `Paused`, `Time` (applied only when paused), `Volume` (`VideoWidget.cs:116-146`). A missing file becomes a 160x90 dummy plus a console line.

**Models.** The catalog scans `.obj .fbx .gltf2 .gltf .glb` recursively (`ModelCatalog.cs:194-230`; `.usda/.usdc/.usd` only in experimental mode). Loaders:
- **glTF/GLB**: `Assets/ThirdParty/TiltBrushToolkit/Scripts/Gltf/` (3,729 lines: GLB parser, glTF 1 and 2 schemas, metallic-roughness plus `KHR_materials_pbrSpecularGlossiness` plus `GOOGLE_tilt_brush_material`),
  options `rescalingMode = CONVERT, scaleFactor = 10 (METERS_TO_UNITS), recenter = false` (`Model.cs:118-130`); Poly assets add `axisConventionOverride = kGltfAccordingToPoly`.
- **OBJ/FBX**: `FbxReader` over the Autodesk FBX SDK (`FbxReader.cs`, 602 lines): per-vertex normals and UVs only (other mappings produce a warning), Lambert materials (`diffuse*factor`, `emissive*factor`, `alpha = 1 - transparentColor.r * factor`, normal map),
  NURBS/subdivision ignored, at most 65,534 vertices per mesh, `.obj` assumed metres, FBX uses the scene unit, then times 10, zero normals recomputed by Unity (`:19-290`).
- Every loader must yield a hierarchy in which each mesh has a box collider; their union is `m_MeshBounds` and the colliders are then destroyed (`Model.cs:545-600`). Async builds are rate-limited to 1 ms of mesh work per frame (`:116,306`).

**Sizing and pivots** (`ModelWidget.cs`): initial size `= 0.25 m * 10 / maxExtent` with `maxExtent = 2 * max(bounds.extents)`, divided by canvas scale (`:22,190-203`); size range `[0.025, 5000] / maxExtent`
(`:340-352`); collider = `m_MeshBounds` plus a bloat per axis `max(0, 0.1 - ratio_i) / 0.1 * m_MaxBloat (4) / sceneScale` where `ratio_i = extents_i / maxExtent` (`:213-221`, prefab `:75-76`); snap to home only if
the bounds centre is the origin (`:524-526`). `RawTransforms` (schema >= M13) hold the pivot of the original file and the signed multiplier of the original mesh size. Legacy `Transforms` are bounds-centred and normalised: size
`= scale * (0.25 / 2 / maxHalfExtent) * 10`, then `position -= rotation * bounds.center * size` (`:359-371,462-480`). Negative size mirrors the model.

**Load order** (`SaveLoadScript.cs:603-642`, `WidgetManager.cs:1112-1162`): guides and mirror are created synchronously; models, images and videos are created in a coroutine behind a "LoadMedia" overlay with no intro animation
(`m_LoadingFromSketch`); each gets `GroupManager.GetGroupFromId(id)`. Unresolved models are stored for later re-resolution and re-saved verbatim.

### 1.6 Camera paths

**Constants**: 30 sample points per segment (`kNumSegmentPoints`, `CameraPath.cs:117`), epsilon 1e-4 (`:118`); prefab `m_KnotSegmentRadius` 0.25 (pick radius to the path, 2.5 cm), `m_EndRadius` 0.5, `m_DefaultSpeed` 2, `m_DefaultFov` 80,
`m_KnotSnapDistanceToEnd` 0.1 (`CameraPathWidget.prefab:67-71`); knot `m_GrabRadius` 0.3; position `m_TangentScalar` 4 (`CameraPathPositionKnot.prefab:346-358`); speed `kMinSpeed` 0.05, `m_MaxSpeed` 100, `m_SpeedMaxVisualLength` 20
(`CameraPathSpeedKnot.cs:26,40-42`, prefab `:245-246`); fov range 10 to 140, `m_FovMaxVisualLength` 5 (`CameraPathFovKnot.cs:38-40`, prefab `:170-171`).

**Model** (`CameraPath.cs`): sorted lists of position, rotation, speed and FOV knots. `PathT` is a float whose integer part is the position segment and whose fraction is the Hermite parameter, clamped to `[0, n-1-0.0001]` (`:53-96`).
Position knots define cubic Hermite segments with tangent `knot.forward * 4 * tangentMagnitude * canvasScale` (`CameraPathPositionKnot.cs:37-42`; `CalculateHermite` `:1165-1198`; `GetPosition` `:1114-1128`). A path loops when the head and tail knots coincide
within 1e-4, have equal tangent magnitude and "close" rotation (forward vectors within 1e-4: `LightsControlScript.cs:94-96`) (`:242-257`). `RefreshSegment` samples each segment at 30 points, storing per-step start, end and canvas-space length;
arc length, `GetSegmentDistanceToT`, `GetPathTFromDistance` and `MoveAlongPath` use those steps (`:679-707,1041-1106,1418-1470`); `MoveAlongPath` wraps to the start and reports `rolled` even for non-looping paths.
- **Rotation** (`:1200-1286`): no rotation knots means "look along the path" using only the first two position knots (`LookRotation(P1-P0, up)`); one knot means that rotation; two or more: cubic Hermite on the four quaternion components with Catmull-Rom tangents `0.5*(next-prev)`,
  parameter `t = arcDistance(t1, pathT) / arcDistance(t1, t2)`, result normalized. Adjacent knots keep `dot >= 0` by negating (`RefreshRotationKnotPolarities`, `:371-380`); loops re-condition just in time (`:1268-1272`).
- **Speed and FOV** (`:1288-1404`): identical Hermite scheme on scalars; defaults when there are no knots. `CameraSpeed = Lerp(0.05, 100, value/20)`, `CameraFov = Lerp(10, 140, value/5)`; playback speed is floored at 0.05
  (`CameraPathPreviewWidget.cs:46-64`). Speed is in canvas units per second.
- **Edit bookkeeping**: inserting or removing a position knot recomputes the `PathT` of every constrained knot to preserve its distance ratio within the affected segments (`:772-898`); removing the head or tail orphans knots in the end segment, which are removed
  with it (`GetKnotsOrphanedByKnotRemoval`, `:534-571`); removing the only position knot deletes (hides) the whole path (`CameraPathWidget.cs:481-515`).
- **Projection** (`ProjectPositionOnToPath`, `:942-991`): per sampled step, project the point, reject beyond `m_SegmentRadius` or outside [0, 1], keep the closest; used to constrain knot drags and the preview widget, with an accumulated error term so a drag
  can wander outside the 2.5 cm tube without losing the knot (`CameraPathWidget.cs:107-208`). `MaybeSnapPathTToEnd` sticks to either end within 0.1 canvas units of arc length (`:1018-1039`).

**Tool** (`Tools/CameraPathTool.cs`): modes Add Position, Add Rotation, Add Speed, Add FOV, Remove, Recording (`:20-27`). The tool follows the path if within the pick radius; near an end (0.5) it previews an extension segment and near the opposite end while extending it switches to loop
(`:267-340`); a click places a knot, and holding input continues to edit it (tangent length and direction, rotation from the controller, speed or FOV from controller height) (`:96-250`). Rotation and FOV knots, while held with Activate pressed,
hide themselves and show the preview camera at that `PathT` (`CameraPathWidget.cs:445-452`). A path can be grabbed knot by knot: position knots have three controls (knot, forward and back tangent handles), speed and FOV knots a vertical handle; snap (context click)
levels rotation knots to the horizon and flattens a tangent (`CameraPathWidget.cs:107-210`). Position-knot ends snap onto the other end within 0.1 (`:124-135`).
**Playback**: `WidgetManager.FollowingPath` (toggle command `ToggleCameraPathPreview`, `SketchControlsScript.cs:4116`) lets `CameraPathPreviewWidget` advance `PathT` by `max(speed, 0.05) * dt`, place the preview camera, set the capture rig FOV and stop a recording when it rolls over
(`CameraPathPreviewWidget.cs:46-90`). `SetCompletionAlongPath` maps the scrub fraction to `fraction * (knots-1)` (a parametric, not arc-length, mapping) while `GetCompletionAlongPath` reports arc-length, so the scrub bar is not linear (`:160-173`).
**Commands**: `CreatePathKnot`, `MovePositionKnot`, `ModifyPositionKnot` (tangent), `MoveConstrainedKnot`, `ModifySpeedKnot`, `ModifyFovKnot`, `RemovePathKnot` (with orphan children), plus Create and Hide for the path (a deleted path is only hidden).
**UI**: visibility, preview, select path (N buttons plus "add"), delete (a confirmation popup highlights the whole path), record, tool-mode buttons; `CameraPathsVisible` is forced off in basic mode (`GUI/CameraPath*.cs`, `SketchControlsScript.cs:3919-3921,4113-4131`).

### 1.7 Capture, camera and viewpoint features (deliverable 3)

| Feature | Upstream behaviour | Enabled in the OSS build? | Plume status | visionOS mapping and verdict |
|---|---|---|---|---|
| **Snapshot** (`MultiCamTool.cs:1510-1587`, `ScreenshotManager.cs`) | Handheld camera on the brush hand; PNG, default 1920x1080 (config override), supersampling 2 (1 if larger than default), min 1 s between shots, file `<sketch>_NN.png` in `Snapshots/` (`GetSaveName`, `:1079-1130`), shutter sound, "Snapshot Saved!" card, max dimension 16000 | Yes (the one enabled style) | Missing. Building blocks exist: `OffscreenViewProvider` (headPose, FOV, IPD 63 mm, mono or stereo, `readback`, `writePNG`: `PlumeRender/View/OffscreenViewProvider.swift:31-33,146-167`) | **Maps to Photos.** Render a virtual camera offscreen, write PNG/HEIC through `PHPhotoLibrary` (needs `NSPhotoLibraryAddUsageDescription`; VERIFY on device) or Files. System screenshot is user-initiated only. |
| **Auto GIF** (`MultiCamTool.cs:1684-1760`) | 20 frames at 0.05 s, 600x600, camera moves in a 10 cm horizontal arc about a 0.6 m focal point (other presets are experimental-only); symmetric, so half the frames are rendered | No (style not enabled; encoder removed) | Missing | **Maps to ImageIO** (`CGImageDestination` GIF; same stack Plume already uses for PNG) or MP4/animated HEIC. P2. |
| **Time GIF** (`:1616-1670`) | Hold the trigger up to 5 s, 10 fps, 600x600, palette per frame, trash gesture | No | Missing | Same as Auto GIF; hold-to-record needs a gesture. P2. |
| **Video** (`:1371-1430`, `VideoRecorder.cs`, `VideoRecorderUtils.cs`) | ffmpeg pipe, 30 fps, SSAA 2, loopback audio (WASAPI), min 1 s, saves a camera-path `.usda`, preview loops 3 times, YouTube share | No (needs ffmpeg binary) | Missing | **Maps to AVAssetWriter** fed from the offscreen provider (offline, fixed frame rate, no real-time pressure). App audio only (VERIFY: other apps' audio is not capturable, `docs/research/05-platform-research.md:315-325`). Optional MV-HEVC spatial video (VERIFY API). P2. |
| **Offline HQ re-render** (`VideoRecorderUtils.cs:213-235`, `OdsDriver.cs`) | `.bat` that re-renders a recorded camera path at higher quality, ODS stereo 360 | Partly (batch path string removed) | Missing | Irrelevant on-device; an offline render loop in the app subsumes it. Out of scope. |
| **Camera-path record** (`CameraPathCaptureRig.cs:91-108`) | Plays the path while recording video | No (commented out) | Missing | Needs Video first. P2. |
| **Save icon: user camera** (`Tools/SaveIconTool.cs`) | Tool that places the thumbnail camera, 256x256 PNG (`SaveLoadScript.cs:125-126,214-217`; hi-res 1920x1080 off: `Main.unity:27304`; 5 gif frames `:27310`) | Yes | Missing (manual tool is "Drop" in research 04, `:149`) | Optional. |
| **Save icon: auto** (`SketchControlsScript.cs:3396-3476`, `SaveLoadScript.cs:154-165`) | Reuse `LastThumbnail_SS`, else best guess: camera at the user's head looking at the centre of the last 50 strokes' end points (`Main.unity:27268`); bounding-box variant backs up `(maxExtent/2) * tan(halfFov) * 1.375` | Yes | Missing; `ThumbnailCameraTransformInRoomSpace` is parsed and written (default identity: `SketchMetadata.swift:335,475`) | **Maps to the offscreen provider** (`renderer-spec.md:1462`, RND-29). |
| **Drop cam** (`DropCamWidget.cs`) | Spectator camera on the desktop display (`m_TargetDisplay: 0`); modes Head Camera (SmoothDamp 0.25 s), Stationary, Figure 8 (speed 0.5, scale 1), Circular (radius 15 = 1.5 m, 0.01 rev/s) | Yes | Missing | **No app-level equivalent.** The system mirrors the user's view (AirPlay, Mac Virtual Display); a custom second camera cannot be targeted at a display. Possible only as an in-app window. Research 04 says Drop. |
| **Screen mirroring toggle** (`ViewpointScript.cs:187-190`) | Asks the VR SDK to mirror the HMD to the monitor | Yes | n/a | System feature. Out of scope. |
| **Viewpoint** (`ViewpointScript.cs`) | `Head` and `Gaze` accessors; full-screen colour fade (`FadeToColor`, `FadeToScene`) used by world reset, teleport and load; ground-plane grid fade used while grabbing the world (colour 0.30 grey, speed 8) | Yes | Partial: ARKit device anchor exists (`PlumeRender/Tracking/ARKitTracking.swift:29,97`); no gaze ray, fade or grid | Head pose: `WorldTrackingProvider` (Done). Fade: a composite-pass alpha (full immersion). Grid: an overlay in the paint scene. |
| **User head mesh** (`UserHeadScript.cs`, `ViewpointScript.cs:38,89`) | Shows a head model when a camera is active | Yes | n/a | Single-user: not needed. |
| **Notification cards and console** (`OutputWindowScript.cs`) | Spring-animated text lines and info cards at the controller; `Error` and `ReportFileSaved` helpers used by every feature | Yes | Missing | **Maps to toasts and SwiftUI alerts** (palette toast model is planned in `input-ui-tools-spec.md`). Needed to report snapshot and import results. |
| **Camera config** (`CameraConfig.cs`) | FOV 80 in [10, 140], smoothing 0.98 in [0.8, 1.0), post effects and watermark preferences | Yes | Missing | Preferences. |
| **Mono camera control** (`MonoCameraControlScript.cs`), `SceneSurgery.cs` | Mouse look; editor-only stroke surgery | Dev only | n/a | Out of scope. |

### 1.8 Serialization and round trip (deliverable 4)

**Coordinate spaces in the file** (evidence from the code and from the sample sketches):

| Data | Space | Evidence |
|---|---|---|
| `GuideIndex.States[].Transform`, `Extents` | canvas-local; `Transform.scale` always 0 | `StencilWidget.cs:63-70` (`localPosition`, `localRotation`, scale 0), stencil is parented to the canvas (`:283-285`) |
| `ModelIndex[].RawTransforms`, `ImageIndex[].Transforms`, `Videos[].Transform` | canvas-local; `scale` is the signed widget size | `ModelWidget.cs:334-338`, `Media2dWidget.cs:50-54` (`FromLocalTransform`) |
| `Mirror.Transform` | **room space** (the widget's global transform: its Unity parent is an identity node; `NonScaleChild` keeps the canvas-relative copy and is refreshed by `OnPosRotChanged` on load) | `SymmetryWidget.cs:328-340`, `Main.unity:10443,10539`; in `PerfTest/Marker.tilt` the mirror x and z equal `SceneTransformInRoomSpace` x and z and its y offset is 15 units times the scene scale 0.208 |
| `CameraPaths[].*.Xf` | **room space** (`TrTransform.FromTransform`, global) | `CameraPathPositionKnot.cs:149-154`, `CameraPathWidget.cs:525-560` (knots are placed by world `position` and re-parented) |
| `ThumbnailCameraTransformInRoomSpace`, `SceneTransformInRoomSpace` | room space | `SketchSnapshot.cs:93,103` |

**Save order and canonicalization** (`MetadataUtils.cs:61-195`): entries are sorted (models by key, guides by type name, images by file name), instances by `dot(translation, (65536, 256, 1))`; group IDs are renumbered consecutively with
`GroupIdMapping` shared with strokes (`GroupManager.cs:106-121`); unresolved models are appended. `ModelIndex`, `ImageIndex`, `GuideIndex` are written as null when empty, `Videos` and `CameraPaths` as arrays, `Mirror` always.
Schema upgrades on read (`MetadataUtils.cs:213-318`): `Set` to `InSet`, schema 0 to 1 (guides pinned; images pinned, tinted, ungrouped; local models pinned, Poly models not), schema 1 to 2 (`InSet` to an identity `RawTransform`), `Models` (v7.0) and `Images` (v7.5b) to the index forms.
`TrTransform` with non-finite members are dropped on read (`MetadataUtils.cs:30-41`).

**What Plume does with each key** (PlumeCore only; "App" is what the shipped app does today, which is nothing for all of them, see headline 2):

| Key | Plume read | Plume write | Lossless in PlumeCore? | Notes |
|---|---|---|---|---|
| unknown keys (e.g. `TextWidgets`, `LightIndex`, `SoundClips`) | kept in the raw tree | written back in original order with original number text | Yes, byte-level for the untouched subtree | `JSONValue.swift:12-16`, test `TiltFormatTests.swift:113-142` |
| `ModelIndex` (+ legacy `Models`, `Set`) | typed `TiltModel` incl. legacy `Transforms`, `RawTransforms`, `PinStates`, `GroupIds`, `LayerIds`; `raw` keeps unknown members | rewritten from typed fields when non-empty; legacy `Models`/`Set` removed | Semantically yes; floats re-printed as shortest `Float` text, so not byte-identical | `SketchMetadata.swift:61-102,376-387,418-458,483`; no fixture with a real `ModelIndex` |
| `ImageIndex` (+ legacy `Images`) | typed `TiltImage` | arrays padded to the transform count (Tilt Brush indexes them unchecked) | Semantically yes | `:105-146,388-402,484`; `TiltFormatTests.swift:144-170` covers the 7.5b upgrade only |
| `GuideIndex` | typed `TiltGuide`; hashed 8.x names mapped; unknown type becomes Cube (as upstream) | transform scale forced to 0, `Extents`, `Pinned`, `GroupId`, optional `LayerId` | Semantically yes | `:149-214`; 40 of 48 sample sketches carry one but no test pushes them through `Sketch.makeDocument` |
| `Mirror` | typed `TrTransform?` (room space) | written only when non-nil; upstream writes it always | Yes | `:341,403,485`; asserted in `testWholeDocumentRoundTrip` (`TiltFormatTests.swift:74`) |
| `Videos` | raw only | `[]` added if absent | Yes (raw) | `:491` |
| `CameraPaths` | raw only | `[]` added if absent | Yes (raw) | `:492`; no typed `CameraPathMetadata` |
| `ThumbnailCameraTransformInRoomSpace` | typed; legacy `ThumbnailCameraTransform` accepted | always written, identity if never set | Yes | `:367-371,475-476` |
| `SceneTransformInRoomSpace`, `CanvasTransformInSceneSpace` | typed | written only when not identity (same as upstream `ShouldSerialize`) | Yes | `:372-373,477-478` |
| `SourceId`, `AssetId`, `AudioPreset` | raw | untouched | Yes | Poly leftovers |
| `SchemaVersion` | int | `max(file, 3)` (upstream writes 2) | n/a | `:329,479` |
| `RequiredCapabilities` | dropped on write by design | n/a | No (intended) | `:474` |
| `thumbnail.png` | `TiltDocument.thumbnail` bytes | rewritten as is | Yes | `TiltFile.swift` |

Summary: **PlumeCore round-trips every widget-related key semantically, and `Videos`/`CameraPaths`/unknown keys byte-for-byte; it renders and edits none of them.** The shipped app neither loads nor saves any of it.

### 1.9 Groups, layers, scene-level extras

`GroupManager`/`SketchGroupTag` are opaque ids (0 = none) allocated per `GroupStrokesAndWidgetsCommand`; widgets and strokes share them (`GroupManager.cs:20-121`, `GroupStrokesAndWidgetsCommand.cs:20-71`). Selecting any member of a group selects the group, and
grabbing a grouped widget moves the group through the selection widget. Plume keeps stroke group ids as-is on save instead of renumbering (`Sketch.swift:201-205`), which is compatible because widget `GroupId(s)` stay in the raw metadata.
There are no user-facing layers at this commit (`SceneScript.cs:170-218` is dev-only). `SceneSurgery` is an editor tool (`:20-27`). `App.Config.m_EnableReferenceModelExport` is 1 (`Main.unity:3264`) so exportable model widgets are included in exports (`WidgetManager.cs:504-528`); the export analyst owns that.

## 2. Gap table

Legend for `absent (searched: ...)`: every key means a case-insensitive grep over `App/` and `Packages/*/Sources` (`*.swift`, `*.metal`, `*.yml`) returning no functional hit.
**W** = `widget`; **ST** = `stencil|magnet|AdjustLift`; **SY** = `symmetr|mirror|reflect` (hits are only the palette vocabulary and unrelated reflection fields); **MD** = `ModelIO|MDLAsset|gltf|glb|usdz|MDLMesh` (hit: axis conventions only);
**IM** = `PhotosPicker|fileImporter|PHPicker|ReferenceImage`; **VD** = `AVPlayer|AVAsset|VideoMaterial`; **CP** = `CameraPath|Hermite|SaveIcon`; **CAP** = `snapshot|screenshot|PHPhoto|PHAsset` (hit: unrelated comments only).
No row is **Wrong**: nothing in Plume's code contradicts upstream in this slice (spec discrepancies are listed in section 4.12).

Counts (85 rows): Done 3, Partial 11, Stub 4, Missing 67, Wrong 0. Priority: P0 5, P1 52, P2 28. Effort: S 40, M 38, L 7. The three Done rows are all metadata round-trip (WDG-21, WDG-44, WDG-51).

| ID | Feature / behaviour | Upstream (path:line) | Plume status | What is missing or wrong | Pri | Effort |
|---|---|---|---|---|---|---|
| **Widget framework** | | | | | | |
| WDG-01 | Widget model and registry: per-type lists, batch ids for picking, destroy-all on new sketch | `WidgetManager.cs:127-134,164-245,909-973,1085-1105` | Missing: absent (searched: W). A `Widget` struct is only planned in `app-model-persistence-spec.md:652-668` | `Widget`, `WidgetID`, `Layer` membership, a `WidgetManager` equivalent in SketchModel and the render snapshot | P1 | M |
| WDG-02 | Lifecycle: Showing, Visible, Tossed, Hiding, Invisible; 0.2 s show; intro spin and outro shrink | `GrabWidget.cs:24-30,64,643-667,727-765,1365-1449` | Missing: absent (searched: W) | State machine, easing, per-widget spawn and hide animation | P1 | M |
| WDG-03 | Grab target selection: activation scores, 70 degree gaze cone, selected/stencil/panel exclusions, GPU pick for models | `WidgetManager.cs:995-1071`; `SketchControlsScript.cs:1480-1560,1936-2024`; `GrabWidget.cs:1312-1336` | Missing: absent (searched: W) | Per-type scoring, near-hand and far-gaze candidate lists, tracking-area budget (`TrackingAreaID.swift:12`, surface exists, no instances) | P1 | M |
| WDG-04 | One-hand grab and move (controller-relative base pose, merged `MoveWidgetCommand`) | `SketchControlsScript.cs:1585-1690,2031-2038`; `GrabWidget.cs:953-997` | Missing: absent (searched: W) | Fist or pinch-hold grab on hands, Muse and controllers; base-pose capture | P1 | M |
| WDG-05 | Two-hand grab: uniform move, rotate, scale with size-range clamps and limit haptics | `SketchControlsScript.cs:1767-1880` | Partial: `TwoHandTransform.twoPointObjectTransformation` Done (`PlumeInput/TwoHandTransform.swift:23-62`), used only by `WorldGrabController` (`:63-94`) | Widget-side caller, `GetWidgetSizeRange` clamps, pivot-hand choice, haptic buzz at limits | P1 | S |
| WDG-06 | Two-hand axis-locked scale (`AxisResize` variant; `NonUniformScale` variant) | `Util/MathUtils.cs:250-520`; `SketchControlsScript.cs:1782-1805`; `Main.unity:3253` | Missing: absent (searched: AxisResize, NonUniformScale in `PlumeInput`) | Port both variants (+`TwoPointObjectTransformationNoScale`), axis lock at grab start | P1 | M |
| WDG-07 | Release velocity, drift decay and hold history | `GrabWidget.cs:47-62,523-585,857-930`; `SketchControlsScript.cs:173,2401-2470` | Missing: absent (searched: W) | 0.1 s pose history, 0.1 s decay, inherit thresholds, clamps; off for stencils and mirror | P2 | S |
| WDG-08 | Toss to delete (3 m/s with 0.33 m lever, 0.25 s fly, undoable) | `GrabWidget.cs:442-459,683-692,739-745`; `SketchControlsScript.cs:316-320` | Missing: absent (searched: W; spec only: `input-ui-tools-spec.md:1190-1193`) | Detector, Tossed state, `HideWidgetCommand`, restore on undo | P1 | S |
| WDG-09 | Rotation snap (90 degree grid, 65 degree sticky, ghost, 0.2 s hold-over) | `GrabWidget.cs:202-211,611-624,1027-1081,1113-1153` | Missing: absent (searched: W) | Snap input mapping on hands (non-dominant pinch), ghost render | P1 | S |
| WDG-10 | Home snap: seat the widget flat on the scene origin, hint line | `GrabWidgetHome.cs:20-110`; `WidgetManager.cs:612-679`; `GrabWidget.cs:1084-1153` | Missing: absent (searched: W) | Home marker, hint line, bottom-face rule; radius 1 u (mirror 0.2 u), hint 3 u | P2 | S |
| WDG-11 | Pin and unpin: pinned flag, pin visual (5 states), wobble and haptic on blocked grab, `PinTool`, merge rules | `GrabWidget.cs:1159-1220`; `WidgetPinScript.cs:21-293`; `Tools/PinTool.cs`; `PinWidgetCommand.cs:40-79`; `WidgetPin.prefab:48-60` | Partial: pin flags round-trip in `TiltModel`, `TiltImage`, `TiltGuide.State` (`SketchMetadata.swift:66,111,169`); no behaviour | Pin state in the widget model, pin animation, pin command, tool or gesture | P1 | M |
| WDG-12 | Widget undo commands: Create, Move (merge until final), Hide, Pin, StencilsVisible, SymmetryWidgetVisible, Group | `CreateWidgetCommand.cs:20-101`; `MoveWidgetCommand.cs:19-178`; `HideWidgetCommand.cs`; `PinWidgetCommand.cs`; `StencilsVisibleCommand.cs`; `SymmetryWidgetVisibleCommand.cs`; `GroupStrokesAndWidgetsCommand.cs` | Partial: `SketchCommand`/`UndoStack` Done with merge, dispose reasons and dirty tracking (`SketchModel/Commands.swift:23-159`); only stroke, erase, repaint, transform and environment commands exist (`:163-322`) | Widget command set, merge rules, dispose of hidden widgets | P1 | M |
| WDG-13 | Hover and activation visuals: tint grey 0.323 vs active, highlight mask, dormancy while painting | `GrabWidget.cs:45,1227-1278`; `WidgetManager.cs:617-624`; `PointerManager.cs:837` | Missing: absent (searched: W) | visionOS: tracking-area hover effects plus a dormant flag set on stroke start | P1 | M |
| WDG-14 | Widget sounds and haptics (show/hide, pin enter/wobble/unpin, mirror show, toss, grab enter and exit ticks) | `GrabWidget.cs:643-692`; `WidgetPinScript.cs:237-295`; `AudioManager.cs:407,508,525`; `SketchControlsScript.cs:373-390` | Missing: absent (searched: W) | Audio events and haptics (depends on the audio analyst) | P2 | S |
| WDG-15 | Widget groups: `GroupId` per widget, group grab through the selection widget, renumbering on save | `GrabWidget.cs:187-196`; `GroupManager.cs:20-121`; `SelectionManager.cs:231-308,383-402`; `SketchControlsScript.cs:1522-1527` | Partial: group ids round-trip (`SketchMetadata.swift:71,115,171`); strokes keep group ids on save (`Sketch.swift:201-209`); no widget grouping | Widget-group maps and selection integration (selection analyst) | P1 | M |
| WDG-16 | Duplicate (per-type `Clone`, selection duplicate) | `GrabWidget.cs:669-675`; `StencilWidget.cs:137-161`; `ImageWidget.cs:56-82`; `ModelWidget.cs:120-151`; `VideoWidget.cs:148-165` | Missing: absent (searched: W) | Clone semantics (no intro anim, copy size, extents, tint, canvas keywords) | P1 | M |
| WDG-17 | Canvas membership and selection-canvas reparenting with size compensation | `GrabWidget.cs:461-501`; `SelectionWidget.cs` | Missing: absent (searched: W) | Depends on layer and selection model | P1 | S |
| WDG-18 | Size ranges and negative (flipped) size for media | `GrabWidget.cs:932-948,1543`; `MediaWidget.cs:29-76` | Missing: absent (searched: W) | `RecordAndSetSize` clamp and flip; negative-determinant draw (winding) | P1 | S |
| WDG-19 | Spawn from a button: spawn pose, end pose `lerp(spawn, brush, 0.8)`, intro animation | `CreateWidgetCommand.cs:20-101` | Missing: absent (searched: W) | Spawn pose for palette, ornament and importers | P1 | S |
| WDG-20 | Complexity budgets: tilt-meter cost, model vertex scalar 0.2, image scalar 0.0075 | `WidgetManager.cs:149-157,206-224`; `ModelWidget.cs:79-86`; `Main.unity:27725`; `ImageWidget.prefab:89` | Missing: absent (searched: W) | Decide whether Plume enforces any budget | P2 | S |
| **Stencils** | | | | | | |
| WDG-21 | `GuideIndex` data: types, scale-0 transform, extents, pinned, group; hashed 8.x names; schema-0 pin upgrade | `SketchMetadata.cs:406-452`; `MetadataUtils.cs:134-156,252-300` | Done: `SketchMetadata.swift:149-214,433-448`; tests `TiltFormatTests.swift:144-170` | No test pushes the 40 real sample `GuideIndex`es through `Sketch.makeDocument`; entries are not re-sorted on save | P1 | S |
| WDG-22 | Stencil spawn: button creates a widget at 80 percent toward the brush hand, 20 cm wide in room space | `GUI/StencilButton.cs:20-30`; `StencilWidget.cs:104-119`; prefabs `localScale 2` | Stub: `ToolKind.stencil` vocabulary only (`PlumeUI/PaletteAction.swift:14`) | Spawn command, scale compensation, shape picker | P1 | S |
| WDG-23 | Stencil rendering: grid shader, two passes, scale-dependent density, depth fade | `Shaders/StencilSurface.shader:14-230`; `Materials/StencilSurface*.mat` | Missing: absent (searched: ST). Planned as RND-36 (`renderer-spec.md:1477`) | Overlay pass, MSL port, per-shape UV grids, tint states, selection tint | P1 | M |
| WDG-24 | Magnetization: nearest-surface pick, 5 cm range, 0.1 hysteresis, painting lock | `WidgetManager.cs:681-773`; `FreePaintTool.cs:97-107` | Missing: absent (searched: ST). Spec: `input-ui-tools-spec.md:1209-1212` | Pointer hook before stroke sampling (canvas-space), `LookRotation(normal)` | P1 | M |
| WDG-25 | Surface lift (Kahan sum, undo reverses) | `StencilWidget.cs:232-249`; `PointerScript.cs:479-487`; `BrushStrokeCommand.cs:20-98`; `PointerManager.cs:778-781,892-895` | Missing: absent (searched: ST); only a comment at `SketchModel/Commands.swift:184` | `AdjustLift`, per-stroke line length on the command, merge sum | P1 | S |
| WDG-26 | Cube: hard-edge face lock, stay-inside-edges, sticky face | `CubeStencil.cs:203-465` | Missing: absent (searched: ST) | Port `FindClosestPointWithStrokeInFace` and friends | P1 | M |
| WDG-27 | Sphere closest point and grab score | `SphereStencil.cs:38-53` | Missing: absent (searched: ST) | Trivial port | P1 | S |
| WDG-28 | Capsule: height normalisation to 2, extents invariants, closest point | `CapsuleStencil.cs:35-53,156-220,263-292` | Missing: absent (searched: ST) | Port `NormalizeHeight` and closest point | P1 | M |
| WDG-29 | Ellipsoid: Newton closest point (MIT), min aspect 0.2, six-axis inference | `EllipsoidStencil.cs:32-260`; `MathEllipsoidAnton.cs:28-273` | Missing: absent (searched: ST, Ellipsoid) | Port the 273-line solver with tests; note `renderer-spec.md:1477` omits Ellipsoid | P1 | M |
| WDG-30 | Stencil axis inference and axis-locked scaling with undoable `CustomDimension` | `StencilWidget.cs:178-188`; `CubeStencil.cs:91-133`; `CapsuleStencil.cs:81-149`; `EllipsoidStencil.cs:156-260` | Missing: absent (searched: ST) | Depends on WDG-06 | P1 | M |
| WDG-31 | Stencil visibility toggle, basic-mode gating, `GuideToggleVisiblityOnly` flag | `WidgetManager.cs:530-546,1048-1050`; `SketchControlsScript.cs:3796,3919`; `StencilsVisibleCommand.cs` | Stub: `PaletteAction.toggleGuides` (`PaletteAction.swift:48`) unconsumed | Visibility state, undoable toggle, grab exclusion | P1 | S |
| **Symmetry and mirror** | | | | | | |
| WDG-32 | Single-plane mirror: second pointer via `ReflectPoseKeepHandedness`, brush state copied | `PointerManager.cs:572-606,619-653,655-672`; `PlaneExtensions.cs:20-69` | Missing: absent (searched: SY). Spec: `input-ui-tools-spec.md:595-616` | Multi-pointer `StrokeController`, reflection helper, `kReflectX` | P0 | M |
| WDG-33 | Symmetric stroke bookkeeping: copies flagged `IsGroupContinue`, identical head timestamps, undo as one | `PointerManager.cs:968-994`; `BrushStrokeCommand.cs:102-114` | Partial: flag and merge exist (`TiltFormat/StrokeRecord.swift:68`, `SketchModel/Commands.swift:185-196`, `App/Plume/PaintDocument.swift:42`); no producer | Controller must emit N strokes per press with equal start time | P0 | S |
| WDG-34 | Mirror toggle action and palette button | `SketchControlsScript.cs:3614-3622` | Stub: `PaletteAction.toggleMirror` and a Tools-tab toggle (`PaletteLayout.swift:205-209`); no consumer in `App/` | Wire to the paint settings and the pointer | P0 | S |
| WDG-35 | Mirror plane indicator (fixed plane at the sketch centre for P0) | `SymmetryWidget.cs:95-112,201-226` | Missing: absent (searched: SY) | Overlay plane or beams while mirror is on | P0 | S |
| WDG-36 | Four-around-Y symmetry | `PointerManager.cs:674-691,633-643` | Missing: absent (searched: SY) | Three extra pointers, widget-relative rotations | P1 | S |
| WDG-37 | Mirror widget: grab, self-levelling to upright, free spin, home reset | `SymmetryWidget.cs:121-227,320-349`; `Main.unity:10455-10525` | Missing: absent (searched: SY, W) | Whole widget plus constants in section 1.4 | P1 | M |
| WDG-38 | Mirror snap (15 degree yaw, 67.5 degree horizontal flip, 25 degree hysteresis) | `SymmetryWidget.cs:229-289` | Missing: absent (searched: SY) | Port `GetSnappedTransform` | P1 | S |
| WDG-39 | Summon mirror and reset to home | `SymmetryWidget.cs:342-366`; `SketchControlsScript.cs:3976,4190,4274` | Missing: absent (searched: SY). Spec text differs from upstream (4.12) | Summon near the brush hand (+12.5 cm away, +20 cm up), keep rotation | P1 | S |
| WDG-40 | `Mirror.Transform` persistence in room space; always written upstream | `SymmetryWidget.cs:328-340`; `SketchSnapshot.cs:98` | Partial: typed and preserved (`SketchMetadata.swift:341,403,485`) but never converted to canvas space; written only if non-nil | Room-to-canvas conversion on load and save; write a default | P1 | S |
| WDG-41 | Symmetry mode undo and quirk (undo of "four-way off" turns single plane on) | `SymmetryWidgetVisibleCommand.cs:26-43` | Missing: absent (searched: SY) | Decide whether to keep the quirk | P1 | S |
| WDG-42 | Stencil versus mirror z-fight nudge (0.001 u) | `PointerManager.cs:663-670` | Missing: absent (searched: SY, ST) | Apply in the symmetric pointer | P1 | S |
| WDG-43 | Straight-edge guide: Line, Circle, Sphere; 0 / 45 / 90 degree snap; length meter | `StraightEdgeGuideScript.cs:19-199`; `ParametricStrokeCreator.cs` | Missing: absent (searched: `StraightEdge`, `ParametricStroke`); vocabulary only (`PaletteAction.swift:14`). Owned by the tools analyst | Whole feature | P1 | M |
| **Reference images, models, video** | | | | | | |
| WDG-44 | `ImageIndex` data (incl. legacy `Images`, tint and pin arrays) | `SketchMetadata.cs:545-585`; `MetadataUtils.cs:158-195,252-300` | Done: `SketchMetadata.swift:105-146,388-402,484` | No fixture exercises a real `ImageIndex` | P1 | S |
| WDG-45 | Reference image import: Photos or Files picker, jpg/jpeg/png (add HEIC), library, caches, platform limits | `ReferenceImageCatalog.cs:22-27,296-301`; `ReferenceImage.cs:103-415`; `ImageCache.cs`; `App.cs:1743-1761` | Stub: `PaletteAction.importImage` (`PaletteAction.swift:48`); absent (searched: IM) | SwiftUI importer, sandbox copy, catalog (the file-name key must stay stable), downsizing | P1 | M |
| WDG-46 | Image widget rendering: aspect quad, alpha cutout 0.5, legacy 0.75 tint, backface | `ImageWidget.cs`; `Media2dWidget.cs:124-160`; `Shaders/ReferenceImage.shader:14-90` | Missing: absent (searched: W, IM) | Textured-quad pass with a texture binding (the renderer has none: briefing) | P1 | M |
| WDG-47 | Image placement: size normalisation, size range, collider bloat, home z-fight offset | `ImageWidget.cs:135-144`; `Media2dWidget.cs:84-111`; `ImageWidget.prefab:72-80` | Missing: absent (searched: W) | Port formulas | P1 | S |
| WDG-48 | Missing-image placeholder keeps name and aspect | `Media2dWidget.cs:182-199` | Missing: absent (searched: W). Raw data is kept, so re-save is lossless | Placeholder visual | P2 | S |
| WDG-49 | Dropper reads image pixels | `WidgetManager.cs:975-993`; `ImageWidget.cs:165-173` | Missing: absent (searched: W) | Depends on the dropper (tools analyst) | P1 | S |
| WDG-50 | Legacy tint flag (`TintStates`) | `ImageWidget.cs:42-48`; `ReferenceImage.shader` | Missing (data kept): `SketchMetadata.swift:112` | Apply 0.75 multiply for tinted entries | P2 | S |
| WDG-51 | `ModelIndex` data (FilePath, AssetId, InSet upgrade, legacy `Transforms`, `RawTransforms`) | `SketchMetadata.cs:335-404`; `MetadataUtils.cs:68-111,213-318` | Done: `SketchMetadata.swift:61-102,376-387,418-458` | No real-file fixture; legacy bounds-centred maths absent (WDG-54) | P1 | S |
| WDG-52 | Model importers: glTF/GLB (own parser), OBJ/MTL, USD(Z), FBX | `Model.cs:118-130,402-600`; `ThirdParty/TiltBrushToolkit/.../Gltf` (3,729 lines); `FbxReader.cs` | Missing: absent (searched: MD); axis conventions exist (`PlumeMath/AxisConvention.swift:34-37`) | ModelIO covers OBJ and USD (VERIFY); glTF needs a custom importer; FBX is not available on Apple platforms | P1 | L |
| WDG-53 | Model rendering: lit PBR or Lambert materials, textures, emissive, alpha, negative scale | `Export/ImportMaterialCollector.cs`; `ThirdParty/TiltBrushToolkit/Scripts/Gltf/GltfMaterialConverter.cs:1-533`; `FbxReader.cs:CreateMaterial` | Missing: absent (searched: W, MD). Renderer has one vertex-colour brush shader | New mesh pipeline with textures and lighting | P1 | L |
| WDG-54 | Model widget logic: 0.25 m start size, size range, pivot semantics, legacy conversion, container bloat, snap rule | `ModelWidget.cs:22,190-230,340-371,462-480,524-526` | Missing: absent (searched: W) | Port the formulas in section 1.5 | P1 | M |
| WDG-55 | Model catalog: library folder, recursive scan, watcher, missing-model placeholders re-resolved later | `ModelCatalog.cs:53-242` | Missing: absent (searched: MD, IM). Missing entries are kept in `ModelIndex` raw | Library location in the sandbox, scan, path semantics | P1 | M |
| WDG-56 | Model picking: box collider plus GPU per-mesh intersection (radius 0.3) | `ModelWidget.cs:243-257,516-526`; `SketchControlsScript.cs:1936-2024` | Missing: absent (searched: W) | Box test first; per-mesh pick optional | P2 | M |
| WDG-57 | Video widget, catalog, controls, state restore (`Videos` data kept raw) | `VideoWidget.cs`; `ReferenceVideo.cs`; `VideoCatalog.cs`; `VideoPositionSlider.cs`; `MetadataUtils.cs:113-132` | Missing: absent (searched: VD); `Videos` kept raw (`SketchMetadata.swift:491`) | `AVPlayer` to Metal texture, controls window, dummy for missing files | P2 | L |
| WDG-58 | Reference library UI: images and models tabs (and videos), paging, "add assets" | `GUI/ReferencePanel.cs:14-205`; `ReferencePanelModelTab.cs`; `LocalModelButton.cs`; `LoadReferenceImageButton.cs` | Missing: absent (searched: IM). Planned as a SwiftUI `Window` (`app-model-persistence-spec.md:138`) | Media window | P1 | M |
| WDG-59 | Default media (Andy, Tiltasaurus, logo, animated logo) | `App.cs:1718-1777`; `Main.unity:9747,9774-9780,9956` | Missing: absent (searched: IM, MD) | Bundle assets; Andy and Tiltasaurus are OBJ (do not load upstream without FBX SDK) | P2 | S |
| **Camera paths** | | | | | | |
| WDG-60 | `CameraPaths` data: typed knot lists (`PathKnots`, `RotationKnots`, `SpeedKnots`, `FovKnots`) | `SketchMetadata.cs:490-540`; `CameraPathWidget.cs:517-523` | Partial: preserved byte-for-byte as raw JSON and defaulted to `[]` (`SketchMetadata.swift:492`); no typed model | `CameraPathMetadata` structs and room-to-canvas conversion (WDG-69) | P2 | S |
| WDG-61 | Path maths: Hermite positions, 30-sample segments, `PathT`, arc-length steps, projection, `MoveAlongPath` | `CameraPath.cs:53-1470` | Missing: absent (searched: CP) | Port | P2 | M |
| WDG-62 | Rotation, speed and FOV interpolation (quaternion-component Hermite, polarity fix, loops) | `CameraPath.cs:371-380,1200-1404`; `CameraPath*Knot.cs` | Missing: absent (searched: CP) | Port; speed `Lerp(0.05, 100, v/20)`, FOV `Lerp(10, 140, v/5)` | P2 | M |
| WDG-63 | Knot edit bookkeeping: insert, remove, orphan rules, loop detection | `CameraPath.cs:242-257,390-407,534-571,772-898` | Missing: absent (searched: CP) | Port with a test table | P2 | M |
| WDG-64 | Camera path tool (5 modes, extension preview, loop snap) | `Tools/CameraPathTool.cs:20-442` | Missing: absent (searched: CP); `ToolKind` has no case | Tool plus spatial hit-testing | P2 | M |
| WDG-65 | Path widget interaction: per-knot grab (3 cm), tangent, speed, FOV handles; snaps; preview override | `CameraPathWidget.cs:107-445`; `CameraPath*Knot.cs` | Missing: absent (searched: CP, W) | Knot picking (tracking-area budget: pages of <= 32 knots per spec), handles | P2 | L |
| WDG-66 | Preview and playback: `FollowingPath`, scrub bar, loop end | `CameraPathPreviewWidget.cs:46-173`; `SketchControlsScript.cs:4116` | Missing: absent (searched: CP) | A ghost camera or a preview window (not head motion) | P2 | M |
| WDG-67 | Path visuals: 30-point line per segment, knot meshes, active and inactive tint, labels | `CameraPath.cs:259-272`; `CameraPathTinter.cs`; `CameraPath*Knot.cs` | Missing: absent (searched: CP) | Line and knot rendering | P2 | M |
| WDG-68 | Path commands, selection and delete (hide) UI | `Commands/*Knot*.cs`; `GUI/CameraPathButtons.cs`; `DeleteCameraPathPopUpWindow.cs`; `SelectCameraPathButton.cs` | Missing: absent (searched: CP) | Undo set and a SwiftUI window | P2 | M |
| WDG-69 | Space conversion: knots are room-space in the file | `CameraPathWidget.cs:525-560`; `app-model-persistence-spec.md:758` | Missing: absent (searched: CP) | `canvasFromKnot = (roomFromScene * sceneFromCanvas)^-1 * roomFromKnot`, inverse on save | P2 | S |
| WDG-70 | Record a path to video | `CameraPathCaptureRig.cs:91-108` (commented out upstream) | Missing: absent (searched: CP, VD) | Needs WDG-76 | P2 | L |
| **Capture and viewpoint** | | | | | | |
| WDG-71 | Snapshot render: virtual camera at any pose and FOV, offscreen, 1920x1080 default, supersampling 2 | `MultiCamTool.cs:1510-1587`; `ScreenshotManager.cs:372-420` | Partial: `OffscreenViewProvider` renders mono or stereo with `headPose`, `fovDegrees`, `readback`, `writePNG` (`PlumeRender/View/OffscreenViewProvider.swift:31-33,146-167`); no app path, no supersampling | Capture request queue (`app-model-persistence-spec.md:233`), UI-free pass, MSAA or SSAA | P1 | M |
| WDG-72 | Handheld camera tool: viewfinder on the brush hand, FOV 80 in [10, 140], portrait auto-align with 10 degree hysteresis | `MultiCamTool.cs:556-610`; `ScreenshotManager.cs:255-310`; `CameraConfig.cs:44-66` | Missing: absent (searched: CAP, W) | Tool with a viewfinder quad and a live preview; or a simpler "snap from here" action | P1 | M |
| WDG-73 | Snapshot output: unused `<sketch>_NN.png`, disk-space check, shutter sound, saved toast | `MultiCamTool.cs:1079-1130,1557-1575` | Missing: absent (searched: CAP) | Save to Photos (VERIFY permission) or Files; toast | P1 | S |
| WDG-74 | Auto GIF (20 frames, 0.05 s, 600 px, 10 cm arc about 0.6 m) | `MultiCamTool.cs:1684-1760,1811-1875`; `Main.unity:10616-10640` | Missing: absent (searched: CAP) | Frame loop on the offscreen provider plus an ImageIO GIF writer. Disabled upstream | P2 | M |
| WDG-75 | Time GIF (hold up to 5 s at 10 fps, 600 px) | `MultiCamTool.cs:1616-1670`; `Main.unity:10641-10644` | Missing: absent (searched: CAP) | Same, plus hold gesture and trash. Disabled upstream | P2 | M |
| WDG-76 | Video capture (30 fps, audio, min 1 s, preview, share) | `MultiCamTool.cs:1371-1430`; `VideoRecorder.cs`; `VideoRecorderUtils.cs` | Missing: absent (searched: VD, CAP) | `AVAssetWriter` from the offscreen provider. Disabled upstream | P2 | L |
| WDG-77 | Auto thumbnail on save (256x256 PNG) | `SaveLoadScript.cs:125-126,214-217`; `SketchSnapshot.cs:115-155`; `SketchControlsScript.cs:3396-3476` | Partial: offscreen renderer exists; `Sketch.thumbnail` bytes are carried through (`Sketch.swift:97,178,264`); RND-29 not done (`renderer-spec.md:1462`) | Render and attach the PNG when saving (cross-area: save/load) | P0 | S |
| WDG-78 | Thumbnail camera pose: reuse the last pose, else head position looking at the last 50 strokes; bounding-box variant | `SaveLoadScript.cs:152-165`; `SketchControlsScript.cs:3412-3446,3448-3476`; `Main.unity:27268` | Partial: pose typed and written (`SketchMetadata.swift:335,475`), default identity | Compute the pose (head-based best guess) and convert to room space | P1 | S |
| WDG-79 | Manual save-icon camera tool and hi-res or GIF save icons (off by default) | `Tools/SaveIconTool.cs`; `SaveIconCaptureScript.cs:42-57`; `Main.unity:27304,27310` | Missing: absent (searched: CP) | Research 04 says drop the manual tool | P2 | M |
| WDG-80 | Head and gaze accessors | `ViewpointScript.cs:21-35,179-181` | Partial: device anchor query (`ARKitTracking.swift:97`) | `Gaze` ray and a `Head` accessor shared by widgets, pins and the cone test | P1 | S |
| WDG-81 | Full-screen fade used by world reset, teleport and load | `ViewpointScript.cs:121-160,193-207` | Missing: absent (searched: `Fade`) | A composite-pass alpha; per-immersion behaviour | P2 | S |
| WDG-82 | Ground-plane grid fade-in while grabbing the world | `ViewpointScript.cs:209-240` (`FadeGroundPlaneOut` at `:234`); `SketchControlsScript.cs:2218-2220` | Missing: absent (searched: `Grid`, `ground`) | Overlay (navigation analyst owns the trigger) | P2 | S |
| WDG-83 | Notification cards and console lines (`Error`, `ReportFileSaved`) | `OutputWindowScript.cs:20-406` | Missing: absent (searched: `Toast`, `InfoCard`) | Toast and alert model used by every feature above | P1 | M |
| WDG-84 | Camera preferences (FOV, smoothing, post effects, watermark) | `CameraConfig.cs:20-119` | Missing: absent (searched: CAP) | Preferences keys | P2 | S |
| WDG-85 | Drop cam: spectator camera modes | `DropCamWidget.cs:29-327`; `Main.unity:13555-13560,31409` | Missing: absent (searched: `DropCam`, `spectator`) | No display to target; recommend drop (`research/04-interaction-ui.md:150`) | P2 | L |

## 3. Not applicable on visionOS or out of scope

| Item (upstream) | Reason |
|---|---|
| Poly assets: `AssetId` models, `PolyAssetCatalog`, `ModelWidget.OnPacCatalogChanged`, `PolyModelButton` (`ModelWidget.cs:136-146,490-520`) | Google Poly is shut down. Entries must still round-trip (they do: `TiltModel.assetId`, `SketchMetadata.swift:79`). |
| FBX SDK import and export (`FbxReader.cs`, `FBX_SUPPORTED`, `Export/ExportFbx.cs`) | Autodesk's SDK is not an Apple-platform dependency and OSS Tilt Brush does not ship it either (`Support/fbx/README.md`). OBJ should go through ModelIO instead. |
| Stencil enum values `Plane`, `Cone`, `Cylinder`, `InteriorDome`, `Pyramid` | Names are reserved in the format only. No prefab or class exists upstream (`WidgetManager.cs:25-35`, four-entry map `Main.unity:27726-27738`). Plume keeps the enum for lossless reads. A plane-detection stencil (PRD FR-WLD-06) would be new work, not a port. |
| `DebugMultiple` symmetry mode and the F2 cycle | Developer tooling (`PointerManager.cs:40,694-702`, `SketchControlsScript.cs:1206-1212`). |
| YouTube sharing from the video camera (`MultiCamTool.cs:733-735,1887-1906`, `OAuth2Identity`) | Google service. |
| Google Drive sync of snapshots (`MultiCamTool.cs:1573`) | Replaced by iCloud and Files in Plume's persistence design. |
| ffmpeg pipe (`Rendering/FfmpegPipe.cs`), WASAPI loopback audio (`AudioCaptureManager`) | Windows tooling; replaced by `AVAssetWriter` and app-only audio. |
| Offline high-quality re-render (`CreateOfflineRenderBatchFile`, `renderVideo.cmd`), USD camera-path serializer, ODS stereo-360 (`OdsDriver.cs`, `App.cs:813`) | PC command-line pipeline. An in-app offline render loop covers the use case. |
| Drop cam spectator and screen mirroring toggle (`DropCamWidget.cs`, `ViewpointScript.cs:187-190`) | No app-controlled second display on visionOS. The system mirrors the user view. `research/04-interaction-ui.md:150` already says drop. |
| `UserHeadScript`, `DropCamHeadMesh`, `m_UserHeadMesh` | Single-user headset; nobody else sees the head. |
| Controller geometry hints (`TogglePadSnapHint`, `ShowMulticamSwipe`, `PreviewKnotHint`, Steam, Oculus, WMR controller models) | Replaced by Plume's input profiles and palette. |
| `PanelWidget`, `PlanarWidget`, YouTube and Twitch chat windows | Floating UI panels are replaced by the wrist palette and SwiftUI windows (`PlanarWidget` has no other users). |
| `SelectionWidget` | Owned by the selection analyst; widget hooks it needs are listed in WDG-15 to WDG-17. |
| `SceneSurgery.cs`, `MonoCameraControlScript.cs` | Editor and desktop-mouse tooling. |
| "Add assets" opening the OS folder (`ReferencePanel.cs:117-125`) | Replaced by system pickers. |
| User-facing layers | Not in Tilt Brush at this commit (`SceneScript.cs:170-218` is dev-only). Plume already carries Open Brush layers (`Sketch.swift:54-64`). |
| Text, light, sound-clip and portal widgets | Not in this upstream commit. |
| Mobile-only capture path (`EnableMulticamPreview == false`: viewfinder flash, forced FOV) | Quest-specific (`MultiCamCaptureRig.cs:106-125,192-210`, `ScreenshotManager.cs:168-200`). |
| `HasExportableContent` / `HasNonExportableContent` cloud gating | Sketchfab and Poly upload rules (`WidgetManager.cs:504-528`); the export analyst owns exports. |
| Tutorial-only stencil material (`StencilSurfaceSphereTutorial.mat`) | Tutorial content. |

## 4. Implementation notes

### 4.1 Spaces and conversions

Plume canvas space is Unity left-handed, decimetres (`PlumeMath/AxisConvention.swift`, ADR 0003). With `roomFromCanvas = SceneTransformInRoomSpace * CanvasTransformInSceneSpace` (a `TrTransform` product; the second is identity unless an experimental file sets it):

| Data | Stored as | Load into Plume | Save back |
|---|---|---|---|
| Guides, models, images, videos | canvas-local TrTransform (guides: scale 0 plus `Extents`) | use as is | as is; guides scale 0 |
| `Mirror.Transform` | room space | `canvasFromRoom * xf` | `roomFromCanvas * xf`, scale 1 (the widget has unit scale; `Marker.tilt` stores `1.0`) |
| `CameraPaths[].*.Xf` | room space | `canvasFromRoom * xf` | inverse; set scale 1 (knot scale is not read back: `CameraPathWidget.cs:540-560`) |
| `ThumbnailCameraTransformInRoomSpace` | room space | keep | recompute from the capture pose |

The file's room space is not the visionOS world: `RenderSession.postContent` places a sketch in front of the user. Room-space data therefore always goes **room to canvas using the file's scene transform, then canvas to world with the same placement as strokes**. `SketchLoader` must stop ignoring `SceneTransformInRoomSpace` for this conversion (it can keep its placement policy).

### 4.2 Constants cheat sheet (units are Tilt Brush units unless noted; 10 units = 1 m)

| Area | Values |
|---|---|
| Lifecycle | show 0.2 s; toss 0.25 s; intro spin 360 degrees (drop camera 0); spawn lerp 0.8 toward the brush |
| Velocity | decay time 0.1 s (linear and angular); zero below 0.001 squared; inherit above 0.8 u/s or 25 deg/s; clamp drift 1 u and 30 degrees; hold history 0.1 s |
| Toss | 3 m/s; lever clamp 0.33 m |
| Selection | gaze cone 70 degrees; GPU pick radius 0.3, 8 hits, 5 frames; stencil score factor `(1 - size/200)^2`; media score factor `1 - abs(size)/max` |
| Snap | hold-over 0.2 s; 90 degree grid; sticky 65 degrees (mirror 0); home 1 u, hint 3 u (mirror home 0.2 u) |
| Stencils | attract 0.5 u (5 cm, room space); hysteresis 0.1 (score units); candidate cap 16; spawn width 2 u (room space); size 0.1 to 200 (capsule 0.05); lift 0.000175 (cube) or 0.0002; cube `0.725`, bloat `0.075`, clamp preference `1.1`; ellipsoid min aspect 0.2, initial `(1, 0.7073, 0.7073)`, 30 Newton iterations |
| Stencil shader | grid 0.2, width 0.01, uv width 0.05 / 0.2 / 0.025 (cube / capsule / sphere); density x1, 2, 4, 8, 16 below scene scale 5, 1, 0.5, 0.25; depth bias 0.0025 w; alpha 0.65 |
| Mirror | beams 3 m; self-level 0.2 per frame, stability 0.1, 0.05 degrees; spin threshold 600 deg/s, rate cap 100 deg/s, decay 0.75 s; snap 15 degrees, pad 1 degree, flip 67.5 degrees with 25 degree hysteresis; summon 1.25 u away and 2 u up; nudge 0.001 u |
| Images and video | size 0.05 to 2000, start 2 (video 0.1), collider bloat 0.1, z bloat 0.4, cutout 0.5, legacy tint 0.75, icon 256 px (video thumb 128) |
| Models | start 0.25 m longest side; size `[0.025, 5000] / maxExtent`; min container ratio 0.1, max bloat 4; glTF scale factor 10, no recentre; mesh build 1 ms per frame |
| Camera path | 30 samples per segment; pick radius 0.25; end radius 0.5; knot grab 0.3; snap to end 0.1; tangent scalar 4; speed default 2, floor 0.05, `Lerp(0.05, 100, v/20)`; FOV default 80, `Lerp(10, 140, v/5)`; loop epsilon 1e-4 |
| Capture | snapshot 1920x1080, SSAA 2, 1 s between shots, max 16000 px; gif 600 px, 20 frames, 0.05 s, 10 cm arc about 0.6 m; time gif 5 s, 10 fps; video 30 fps, SSAA 2, min 1 s; camera FOV 80 in [10, 140], smoothing 0.98; thumbnail 256x256, best guess from the last 50 strokes, backup factor 1.375 |
| Drop cam | slow-follow smoothing 0.25 s; figure-8 speed 0.5 scale 1; circle radius 15 u, 0.01 rev/s |

### 4.3 Where Plume code would change

- `Packages/PlumeCore/Sources/SketchModel`: add the planned `Widget` model (`app-model-persistence-spec.md:652-668`) and widget commands next to `Commands.swift:163-322`; extend `Sketch.init(document:)` to build widgets and `makeDocument` to rewrite `ModelIndex/ImageIndex/GuideIndex/Mirror/CameraPaths/Videos` from them (keep `raw` for unknown keys, as `TiltModel` does).
- `Packages/PlumeCore/Sources/TiltFormat/SketchMetadata.swift`: add typed `TiltVideo` and `CameraPathMetadata`; always write `Mirror`; keep upstream's sort rules if byte-stable output matters.
- New `PlumeTools` target (named in `input-ui-tools-spec.md:85`): stencil closest points and the ellipsoid solver, magnetization, symmetry, widget grab, camera-path maths.
- `PlumeInput/TwoHandTransform.swift`: add the no-scale, non-uniform and axis-resize variants (`MathUtils.cs:250-522`).
- `PlumeMath`: plane reflection helpers, quaternion negate, Hermite.
- `PlumeRender`: overlay passes for the stencil grid, textured quads (needs a texture binding), model meshes (needs lighting and textures), polylines and knot meshes; a capture request queue on top of `OffscreenViewProvider`.
- `App/Plume`: a Media window (`PhotosPicker`, `fileImporter`), capture UI and Photos save, load and save wiring in `AppModel` and `RenderSession` (today `AppModel.select` only calls `SketchLoader`), `NSPhotoLibraryAddUsageDescription` in the Info.plist.

### 4.4 Widget framework

- Upstream integrates velocity with per-frame `exp(-dt/tau)`, so it is frame-rate independent; the mirror's self-levelling and spin are not (`SymmetryWidget.cs:138-149` has no `dt`). Pick a `dt` form tuned at 90 Hz when porting.
- A grab produces one merged `MoveWidgetCommand` per gesture; do not allocate one command per frame.
- Pinned widgets: no move, no snap, no toss, no two-hand (a second grip starts a world grab instead: `SketchControlsScript.cs:1683-1688`). The mirror, camera path and selection cannot be pinned.
- Tracking-area budget: the spec reserves 64 widget areas (`input-ui-tools-spec.md:722`); camera-path knots alone can exceed that (spec says pages of 32).
- Models need per-mesh GPU picking upstream; a box test against `m_MeshBounds + bloat` is the natural first cut.

### 4.5 Stencils

- Magnetization runs before the stroke is created, in canvas space: the 5 cm attract range is a **room** distance, so use `0.5 / sceneScale` canvas units; the sphere radius `|size| * 0.5 * canvasScale` becomes `|size| * 0.5` in canvas space.
- `LookRotation(normal)` returns identity for a zero normal: guard the sphere centre, capsule axis and ellipsoid centre.
- The cube face lock persists only while a stroke is active; `SetInUse(false)` runs on every frame that no stroke is being drawn, copying the last face to the "sticky" face (`CubeStencil.cs:183-189`).
- `Extents` setters renormalise: cube and ellipsoid keep `max(aspect) == 1` and put the maximum in `m_Size`; the capsule forces `height == 2` and rescales radius and size. The saved `Extents` must pass through these setters when a file is loaded (`StencilWidget.SaveState`, `:71-81`).
- `AdjustLift` can push the size outside `[min, max]` on purpose (`:262-270`); do not clamp.
- Stencil `Transform.scale` in the file is always 0 (`SketchMetadata.cs:96-112`, `StencilWidget.cs:63-70`); never write a non-zero value.
- Upstream numeric tests worth reusing as vectors: ellipsoid closest points (`Assets/Editor/Tests/TestMathUtils.cs:456-510`), two-point transforms (`:265-455`).

### 4.6 Symmetry

- Work in canvas space. The reflection of the pointer pose is `ToTrTransform(plane) * pose * kReflectX` with `ToTrTransform(plane) = TRS(2 (n.p) n, AngleAxis(180, n), -1)` and `kReflectX = ToTrTransform(plane x = 0)` (so `kReflectX = TRS(0, AngleAxis(180, X), -1)`); the result has positive determinant. `PlumeMath.TrTransform` multiplies and inverts negative scales correctly (`TrTransform.swift:43-60`), but `TrTransform.lerp` asserts positive scale (`:41`): never interpolate these.
- The default plane is the scene's x = 0 (widget 15 units above the canvas origin with identity rotation at app start); P0 in the spec is the same plane at the canvas origin.
- Each press yields N strokes, the first a normal stroke and the rest `IsGroupContinue` with an identical head timestamp (assert it, as upstream does at `PointerManager.cs:987-988`).
- Straight-edge strokes build each pointer's creator from that pointer's own start pose (`PointerManager.cs:925-950`).
- Brushes that read the plane themselves: Snowflake (`Brushes/SnowflakeBrush.cs:41`).

### 4.7 Reference media and models

- A Photos picker returns data, not a stable path. Copy the image into a Plume-owned `Media Library/Images` and record that bare **file name** in `ImageIndex.FileName` (upstream keys on file name only, so two files with the same name in different folders collide; Open Brush adds `FilePath`, which Plume already keeps: `SketchMetadata.swift:109`). Convert HEIC to PNG or JPEG on import because Tilt Brush and Open Brush read only `.png/.jpg/.jpeg`.
- Models: store `FilePath` relative to `Media Library/Models` with forward slashes (Plume normalises backslashes on read and writes forward slashes: `SketchMetadata.swift:78,90`). Keep unresolved models in the metadata so a save is lossless (upstream re-resolves them when the library changes: `ModelCatalog.cs:154-170`).
- glTF 2.0 is read in Tilt Brush's convention (`AxisConvention.gltf2`, right = -X: `AxisConvention.swift:36`), OBJ assumed in metres, FBX in the scene unit, then times 10. Negative widget size means a mirrored model; the draw path must flip winding.
- Video: AVFoundation cannot play `.mkv`; `.txt` files hold a URL. Videos need a placeholder (160x90) when the file is missing.

### 4.8 Camera paths

- Everything is in canvas units; speed is canvas units per second, tangents scale with canvas scale, picking radii are room distances (convert).
- Hazards when porting (all `CameraPath.cs` unless noted): `PathT` clamps to `n - 1 - 0.0001` (`:73-75`); `MoveAlongPath` wraps even for non-looping paths and only the caller decides to stop (`:1456-1461`); with no rotation knots the camera looks along only the first segment (`:1205-1211`); quaternion Hermite is on raw components, not geodesic (`:1274-1285`); the scrub bar maps a parametric fraction in and an arc-length fraction out (`CameraPathPreviewWidget.cs:160-173`).
- visionOS comfort: moving the user's viewpoint along a path invites vection. Preview with a ghost camera or a preview window rather than moving the head (see open question 6).

### 4.9 Capture

- Capture cameras use culling masks (`Assets/Scenes/Main.unity` camera blocks at lines 212, 539, 1570, 4887, 5611): snapshot, gif and video cameras exclude stencils (`StencilObject`, `PinnedStencilObject`), panels, user tools, grab widgets, UI, hard bounds and the selection canvas layer; the **save-icon camera excludes only `StencilObject`** (so pinned stencils and the selection canvas show in thumbnails, line 30637); the drop camera excludes only `NoSpectator` (line 31376). Decide per feature which overlays appear; the default for a "clean render" is none.
- Quality: capture cameras have HDR and a bloom component; PNG output is 8-bit (`ScreenshotManager.SaveToMemory` asserts ARGB32: `ScreenshotManager.cs:403-420`; HDR/bloom wiring `:174-195,313-318`). Plume's offscreen provider reads back 8-bit Display P3 (`OffscreenViewProvider.swift:145-167`); it has no bloom or MSAA yet (briefing), so snapshots will differ from the headset view until the renderer analyst's work lands.
- The shipped build offers one style (Snapshot); GIF and video require extra integration upstream, so they are enhancements, not parity.

### 4.10 visionOS mapping and the items to VERIFY

| Need | Plan | VERIFY |
|---|---|---|
| Save snapshots | Offscreen render to a texture, encode PNG or HEIC, add to Photos | add-only `PHPhotoLibrary` access from an immersive-space app; Info.plist key |
| Pick images | SwiftUI `PhotosPicker` and `fileImporter` in a window | flow while an immersive space is open |
| Models | ModelIO for OBJ and USD(Z); custom glTF reader; no FBX | which ModelIO extensions load on visionOS (`MDLAsset.canImportFileExtension`) |
| Video widgets | `AVPlayer` with `AVPlayerItemVideoOutput` into a `CVMetalTextureCache` texture | zero-copy path in a `CompositorLayer` renderer |
| GIF | ImageIO (`CGImageDestination`, GIF), the same framework Plume already uses for PNG (`OffscreenViewProvider.swift:161-168`) | none |
| Video file | `AVAssetWriter` fed by the offscreen provider at a fixed rate | HEVC and (optional) MV-HEVC spatial video settings |
| Spatial photo | Render two eyes (the provider supports `stereo: true`, IPD 0.063 m) and write a stereo HEIC | stereo-group metadata keys and Photos acceptance |
| System capture | Screenshot and screen recording are user-initiated only; no spectator camera API | `ReplayKit` behaviour in immersive spaces (`research/05-platform-research.md:319` only lists audio buffer types) |

### 4.11 Tests and fixtures

- Upstream samples contain `Mirror` (48) and `GuideIndex` (40) but **no** `ModelIndex`, `ImageIndex`, `Videos` or `CameraPaths`. Plume already bundles the 35 `PerfTest` files plus `OneStroke` (`Packages/PlumeCore/Fixtures/TiltBrush`): 35 carry a `Mirror` and 34 a `GuideIndex`, so they are the ready-made guide and mirror fixtures. Add synthetic fixtures (hand-written JSON following `SketchMetadata.cs:335-540`) including a legacy `Transforms` model, an image with `TintStates`, a video with `Paused/Time/Volume` and a two-knot path with every knot type.
- Push all 40 real `GuideIndex` files through `Sketch(document:)` then `makeDocument` and compare the parsed JSON subtree.
- Port the upstream numeric tests listed above and `TestPlaneExtensions.cs` (reflection invariants) as Swift tests; add golden values for stencil closest points and path positions at fixed `PathT`.

### 4.12 Discrepancies between Plume's specs and upstream

1. `input-ui-tools-spec.md:1215` says Summon places the mirror 1 m in front of the head facing the user. Upstream places it at the brush controller plus 12.5 cm away from the head and 20 cm up, keeping the mirror's rotation (`SymmetryWidget.cs:351-366`, `Main.unity:10525-10526`).
2. `renderer-spec.md:1477` (RND-36) lists "Plane, cube, sphere and capsule guides". Upstream has no Plane stencil; it has an Ellipsoid, rendered with the sphere material and non-uniform scale (`StencilEllipsoid.prefab:175-176`).
3. `input-ui-tools-spec.md:1212` says stencils spawn 0.5 m in front. Upstream spawns them at 80 percent of the way from the panel button to the brush hand, 20 cm wide in room space (`CreateWidgetCommand.cs:43-50`, `StencilWidget.cs:104-119`). A design choice, not an error, but it is not the upstream behaviour.
4. `input-ui-tools-spec.md:1168-1175` describes grab, two-hand scale and rotation snap but not home snap, pinning, dormancy or the velocity and drift rules; sections 1.1 and 4.2 supply them.

## 5. Open questions for the product owner

1. **Gating.** Upstream hides mirror, stencils, camera paths and floating panels behind "Advanced" panels and forces them off in basic mode (`SketchControlsScript.cs:3915-3925`). The PRD makes the single-plane mirror P0 (FR-PNT-08). Keep a basic/advanced split, or expose mirror from the first session?
2. **Display-only guides.** 40 of 48 sample sketches carry stencils. Is it acceptable at the first milestone to render and preserve guides without making them grabbable (WDG-23 without WDG-03 to WDG-08)?
3. **Model formats.** Ship glTF/GLB (custom importer, about 3.7k lines upstream) and USDZ/OBJ via ModelIO, or USDZ and OBJ only? FBX is out of reach on Apple platforms.
4. **Where media lives.** App sandbox `Media Library` mirroring Tilt Brush's folders, or Files and iCloud? This decides the `FilePath` and `FileName` strings written into sketches and their portability to Open Brush.
5. **Videos.** The PRD defers video widgets to P2, but sketches with `Videos` need placeholders. Is a placeholder plus raw round-trip enough for 1.0?
6. **Camera-path playback target.** Moving the headset view along a path is uncomfortable. Preview in a ghost camera or floating window only, and export video offline?
7. **Snapshots.** Photos or Files? Clean render only, or optionally with guides? Add a Plume watermark option (upstream has `CameraConfig.Watermark`)? Spatial (stereo) photos as a Plume-only extra?
8. **GIF and video.** Upstream's open-source build does not enable them. Build them anyway (ImageIO GIF, `AVAssetWriter`), or leave out of 1.0?
9. **Thumbnails.** Automatic best-guess framing only (head pose looking at the last 50 strokes), or also a manual framing control? Include pinned stencils as upstream's save-icon camera does?
10. **Mirror pose semantics.** Accept the room-space `Mirror.Transform` convention and convert on load and save (section 4.1), or define a Plume-private canvas-space key alongside it?
11. **Undo quirks.** Keep upstream's symmetry-mode undo quirk (WDG-41) and the "pin does not mark dirty" behaviour (`PinWidgetCommand`), or fix them?
12. **Dormancy and drift.** Port the widget drift and dormancy polish (WDG-07, WDG-13) or ship plain direct manipulation first?

