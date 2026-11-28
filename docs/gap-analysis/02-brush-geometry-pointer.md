# Gap analysis 02: brush geometry, the pointer, and brush parameters (size, pressure, opacity, symmetry)

Analyst area: **BRG**. Written 2026-10-09 against upstream Tilt Brush at c5fb867 and the Plume working tree of the same day.

Conventions in this file:

- Upstream paths are relative to `TiltBrush/Assets/Scripts/` unless they start with `Assets/`. Plume paths are relative to the Plume repo root, with these abbreviations in the Plume-status column: `StrokeKit/`, `BrushKit/`, `TiltFormat/`, `PlumeInput/`, `PlumeUI/`, `SketchModel/`, `PlumeMath/` are under `Packages/PlumeCore/Sources/`; `Brushes/X.swift` means `Packages/PlumeCore/Sources/StrokeKit/Brushes/X.swift`; `StrokeController.swift`, `CursorMesh.swift`, `PaintSettings.swift` are in `Packages/PlumeRender/Sources/PlumeRender/Paint/`; `SketchLoader.swift` and `GPUBatchStore.swift` are in `.../PlumeRender/Geometry/`; `Shaders/Brush.metal` is in `.../PlumeRender/Shaders/`; `AppModel.swift`, `StudioView.swift`, `PaintDocument.swift` are in `App/Plume/` and `RenderSession.swift` in `App/Plume/Rendering/`; `InputFrame.swift` and `GestureDetectors.swift` are in `PlumeInput/`.
- `swift test` and `xcodebuild` were not run. The only code that was run is the offscreen CLI (`plume-render --paint`), built with a private scratch path (see Appendix A.3).
- The report has the five sections the briefing asks for, followed by Appendices A to D, which hold the four area-specific deliverables the lead asked for (seed complaint, symmetry and parameter tables, per-class comparison, evidence).

---

## 1. Upstream scope

### 1.1 What the slice contains

| Group | Files (lines) | Role |
|---|---|---|
| Pointer | `PointerScript.cs` (985), `PointerManager.cs` (996), `Tools/FreePaintTool.cs` (137), `BrushController.cs` (75), `BrushColorController.cs` (66), `GUI/PointerAngleSlider.cs` | One pointer = one brush hand: current brush, size, colour, pressure, preview line, audio, tint. The manager owns the pool of pointers, the line state machine, symmetry and straight edge. |
| Parametric strokes | `ParametricStrokeCreator.cs` (381), `StraightEdgeGuideScript.cs` (199), `CircleGesture.cs` (92) | Straight line, circle and sphere strokes that replace the hand path. |
| Symmetry | `Widgets/SymmetryWidget.cs` (377), `Util/PlaneExtensions.cs` | Mirror plane and 4-way symmetry widget, `ReflectPoseKeepHandedness`. |
| Stroke data | `Stroke.cs` (371), `StrokeData.cs` (50), `RdpStrokeSimplifier.cs` (159), `QualityControls.cs` (415), `AppQualitySettingLevels.cs` | Stroke record, recreate/reparent, simplification. |
| Brush classes | `Brushes/*.cs`: 31 files, 10,749 lines (`BaseBrushScript` 641, `GeometryBrush` 584, `GeometryPool` 1257, `QuadStripBrush` 814 + 3 UV subclasses, `FlatGeometryBrush` 474, `TubeBrush` 834, `SprayBrush` 301, `MidpointPlusLifetimeSprayBrush` 256, `GeniusParticlesBrush` 405, `HullBrush` 532, `ConcaveHullBrush` 424, `MasterBrush` 128, `BrushDescriptor` 388, plus 12 experimental or non-stroke classes) | Geometry generation. |
| Data | `Assets/Resources/Brushes/**` (85 descriptors), `Assets/Resources/X/Brushes/**` (51 experimental descriptors), `Assets/Manifest.asset`, `Assets/Manifest_Experimental.asset`, `Assets/Prefabs/Pointer_Main.prefab`, `Assets/Prefabs/Pointer_Aux.prefab`, `Assets/Scenes/Main.unity` (serialized constants) | What is user-visible, in which order, with which constants. |

The same slice in Plume is `Packages/PlumeCore/Sources/StrokeKit/**` (5,308 lines), `Packages/PlumeCore/Sources/BrushKit/**`, `Packages/PlumeRender/Sources/PlumeRender/Paint/**` (`StrokeController`, `CursorMesh`, `PaintSettings`), and `App/Plume/{AppModel,StudioView}.swift`.

### 1.2 Units and size semantics (needed by every row below)

- 1 unit = 10 cm (`App.cs:42-43`: `METERS_TO_UNITS = 10`, `UNITS_TO_METERS = 0.1`). Room space equals Unity global space (`Coords.cs:27-30`, `:82-83`).
- Brush size is the stroke **diameter** in pointer (room) units. `BaseBrushScript.cs:111-138`: `POINTER_TO_LOCAL = m_LastSpawnXf.scale`; canvas size = `brushSize * brushScale` (`StrokeData.cs:20-23`). `GetTransformForLine` sets the pointer scale to 1 and divides by the canvas pose, so `brushScale = 1 / canvasScale` (`PointerScript.cs:335-340`).
- Per-brush range is `BrushDescriptor.m_BrushSizeRange` (`BrushDescriptor.cs:107-110`). Examples (units, so Marker 0.05 to 3 is 0.5 cm to 30 cm): Marker 0.05 to 3, Light 0.05 to 0.2, Smoke 1 to 2, Electricity 0.02 to 0.05, Embers 0.025 to 0.075 (from `Assets/Resources/Brushes/Basic/*/*.asset`).
- The user-facing size value is `BrushSize01`. It is a **square-root lerp**: `size = lerp(sqrt(min), sqrt(max), t)^2`, `t = invLerp(sqrt(min), sqrt(max), sqrt(size))` (`PointerScript.cs:108-143`; `DevOptions.cs:61` makes `BrushLerp.Default` = `SqrtRadius`). `BrushSizeAbsolute` clamps to the range (`:153-156`). Awake defaults are size 1, range 1 to 2 (`:201-203`), replaced on the first `SetBrush`.
- The pointer remembers the size as a canvas-space value, `m_LastUsedBrushSize_CS = BrushSizeAbsolute / canvasScale` (`:265-267`, `:718`), and re-applies it whenever the active canvas or its pose changes (`:218-237`) and when the brush changes (`:631-650`).

### 1.3 Pointer visuals (`Pointer_Main.prefab`, `PointerScript.cs`)

- Pointer prefab children: a `Mesh` child using `pointer.fbx` at scale 0.5 (import scale 0.1) with `Materials/Pointer.mat` (emissive, outline shader `Shaders/Pointer.shader`); a `BrushSizeIndicator` child using `Models/BrushRadius.obj` (a thin ring or disc, radius about 0.51 at import scale 1, so diameter is about the brush size) with `Materials/BrushSizeIndicator.mat`; a point `PreviewLight` (intensity 8, range 10, `m_PreviewLightScalar` 30); three audio sources. The auxiliary pointer (`Pointer_Aux.prefab`) has the mesh and ring and a preview line, but no light and no audio (`Pointer_Aux.prefab:49-59`).
- `_SetBrushSizeAbsolute` scales the ring: `localScale = initialScale * size` (`PointerScript.cs:656-663`), so ring diameter tracks brush size.
- `SetColor` tints the pointer mesh, the ring, the controllers and the HMD with `colour * (1 + glow)` where glow = 8 for brushes whose material has `_EmissionGain > 0.25`, else 0 (`:41-42`, `:605-629`; `InputManager.cs:841-854`). It also sets the global shader colour `_BrushColor` (`:602`). The preview light is enabled only for glowing brushes (`:616-629`).
- Preview line (the stroke you see trailing the pointer while idle) is enabled on the prefab: `m_PreviewLineEnabled 1`, `m_PreviewLineControlPointLife 0.2 s`, `m_PreviewLineIdealLength 1` (room units). Rules (`PointerScript.cs:343-431`, `:536-582`):
  - It is created only after `m_AllowPreviewLineTimer` (0.25 s, set by `SetPreviewLineDelayTimer` and whenever `AllowPreviewLine` toggles) has elapsed and drawing is not active.
  - It is a real brush instance (`BaseBrushScript.Create`) put in `SetPreviewMode`: pressure size minimum becomes `m_PreviewPressureSizeMin` (0.001 default), no strip breaks (`QuadStripBrush.cs:704`, `TubeBrush.cs:169`), no pressure smoothing in `QuadStripBrush` (`QuadStripBrush.cs:632`; `GeometryBrush` still smooths), initial knot pressure 0 (`GeometryBrush.cs:395-401`).
  - Brushes with `AlwaysRebuildPreviewBrush() == true` (all `GeometryBrush` and `QuadStripBrush` by default) are rebuilt every frame from a FIFO of the last 0.2 s of pointer poses: points older than 0.2 s are dropped (keeping at least 2), the brush is reset, and the points are replayed with a pressure of `segmentScale01 * lengthScale01` (`lengthScale01 = min(1, pathLength / 1.0)`, `segmentScale01 = min(1, i / max(1, count - 3))`), which makes a tapering tail.
  - `SprayBrush` and `GeniusParticlesBrush` return false: each frame they `DecayBrush()` (drop knots whose timer exceeded `kPreviewDuration = 0.2 s`) and feed the single current pose at pressure 1.
  - Changing brush calls `DisablePreviewLine` (`:642`); colour or size changes re-sync it (`:584-592`).
- Pointer rendering is requested or suppressed by tool and app state (`PointerManager.cs:421-429`, `:453-460`, `:475-477`; `FreePaintTool.ShouldShowPointer`, `:33-35`); it is hidden on controller loss.
- Brush audio (`PointerScript.cs:269-313`, `:493-504`, `:920-958`): up to 3 looping layers per brush (69 of the 85 shipped descriptors define 2 or 3 layers, all with `m_BrushAudioMaxVolume` 0.45 to 1). Speed in units per second sets volume: `clamp01((v - 0.5) / (10 * m_VolumeVelocityRangeMultiplier - 0.5))`; pitch is `1 + clamp01((v - 10) / 20) * m_BrushAudioMaxPitchShift` (range from the prefab, x 10, y 30; descriptor default shift 0.05). Volume ramps at `m_BrushVolumeUpSpeed` / `DownSpeed` (default 4 per second). Layer start fractions are 0, 1/3, 1/2, 2/3, 5/6 (`:291-313`). The descriptor's `m_BrushAudioBasePitch` is ignored: the base pitch is set to 1 (`:934`). No descriptor sets `m_ButtonAudio` (0 of 85), so `BrushController.cs:40-44` never plays a brush-specific click.

### 1.4 `PointerManager`: pool, state machine, symmetry, straight edge

- `m_MaxPointers = 10` in `Main.unity:1130`. Slot map (`PointerManager.cs:112-124`): 0 brush pointer, 1 mirror partner, 1 to 3 four-way partners, 2 to N playback. `NumUserPointers = 2` (`:203`). Active count: None 1, SinglePlane 2, FourAroundY 4, DebugMultiple 3 (`:572-606`).
- Line state machine (`:68-77`, `:724-794`): `WaitingForInput` to `RecordingInput` when `EnableLine(true)` (and enough free pointers), back on release; `ProcessingStraightEdge` when a proxy-brush straight edge ended. While recording, any active pointer's `ShouldCurrentLineEnd()` ends all lines and starts new ones at the current pointer pose (`:748-757`). After `EatLineEnabledInput()`, `EnableLine` discards enable requests until it has seen 2 frames of `EnableLine(false)` (`:288-304`).
- `FinalizeLine` (`:968-994`): per pointer, discard if `controlPoints.Count <= 1` or the brush says so (`PointerScript.cs:873-875`); the first kept pointer is the group start, later ones get `StrokeFlags.IsGroupContinue` and must have the same head timestamp. The `isContinue` parameter of `FinalizeLine` and `InitiateLine` is unused: vertex-limit continuations are **not** flagged `IsGroupContinue` upstream.
- Per-frame recording (`PointerScript.cs:437-505`): `xf_LS` from the pointer; `bQuadCreated = UpdatePosition_LS(xf_LS, m_CurrentPressure)`; `SetControlPoint(xf_LS, isKeeper: bQuadCreated)`. `SetControlPoint` (`:680-700`) **overwrites the last control point when the previous one was not a keeper**, so the head position is always stored, and cp0 is added at `InitiateLine` (`PointerManager.cs:952`). Timestamp is `CurrentSketchTime * 1000` (absolute sketch time, `:685`).
- Symmetry (`:615-704`): see Appendix B.1 for the table and the formulas.
- Straight edge:
  - Constants: `STRAIGHTEDGE_PRESSURE = 1`, `STRAIGHTEDGE_DRAWIN_FRAMES = 16` (`:28-29`); gesture constants from `Main.unity:1141-1145` (min circle 1, begin 0.25, close loop 0.2, step 0.2, max angle 80); guide `m_MinDisplayLength 0.04`, `m_SnapDisabledDelay 0.2` (`Main.unity:9195-9196`); proxy brush is Marker (`Main.unity:1135-1136` resolves to `Marker.asset`).
  - Behaviour: with straight edge on, `InitiateLine` creates a `LineCreator(flat: true)`, `CircleCreator` or `SphereCreator` per pointer (`:930-947`); each frame `UpdateLineFromObject` asks the creator for 31 control points (n = 30), resets the brush to cp0 with `ResetBrushForPreview`, and feeds them until `IsOutOfVerts` (`PointerScript.cs:440-470`). `LineCreator` converges the final orientation so the ribbon stays perpendicular to the axis (`ParametricStrokeCreator.cs:161-227`); `CircleCreator` picks a stable tangent and sweeps 360 degrees in 30 steps (`:232-379`); `SphereCreator` has a 0.3 minimum brush size and `loops = radius * pi / size`, `points = max(loops * 20, 2)` rounded up to even (`:78-146`).
  - Snap (pad click): snaps the target to the 0, 45 or 90 degree cones about Y (`StraightEdgeGuideScript.cs:106-131`). Meter text `F2` metres (`:135-176`).
  - Brushes with `NeedsStraightEdgeProxy()` (Spray family `SprayBrush.cs:140-142`, GeniusParticles `:236-238`) draw the proxy (Marker) while dragging, are discarded on release and redrawn over 16 frames at pressure 1 (`PointerManager.cs:762-775`, `:840-903`).
  - Circle gesture while straight edge is on cycles Line, Circle, Sphere (`CheckGestures`, `:796-824`).

### 1.5 Shared brush logic (`BaseBrushScript.cs`, `GeometryBrush.cs`)

- Pressure helpers: `PressuredSize = baseSize_PS * POINTER_TO_LOCAL * lerp(pressureSizeMin(preview ? m_PreviewPressureSizeMin : m_PressureSizeRange.x), 1, p)` (`BaseBrushScript.cs:320-323`, `BrushDescriptor.cs:325-327`); `PressuredRandomSize` multiplies by `1 + rng.In01(salt) * sizeVariance` (`:326-329`); `PressuredOpacity = clamp01(m_Opacity * lerp(range.x, range.y, p))` (`:333-337`).
- Pressure smoothing: exponential in distance, window 0.20 m x 10 x `POINTER_TO_LOCAL` (0.1 m under M11 compatibility); `k = 0.1^(dist / window)` (`GeometryBrush.cs:95-96`, `:575-582`). QuadStrip has its own copy (`QuadStripBrush.cs:631-642`).
- Knots: control point plus smoothed position (0.25, 0.5, 0.25 kernel unless `bSmoothPositions` is false: Spray and GeniusParticles) and smoothed pressure (`GeometryBrush.cs:384-436`). A knot is kept when the distance to the previous knot exceeds `GetSpawnInterval(smoothedPressure)`; keeping a knot duplicates it so every knot except the last is a keeper.
- Vertex limits: hard limit `0xfffe` indices (`GeometryBrush.cs:250-255`); soft limit `m_SoftVertexLimit = 9000` ends the stroke while drawing (`:159`, `:257-259`); QuadStrip uses a fixed 1000-quad scratch strip (`MasterBrush.cs:32`, 500 solids when backfaces are on, `QuadStripBrush.cs:776-779`); Hull ends on knot or input-vertex limits from `PlatformConfig` (PC 6000 knots / 2500 inputs, mobile 900 / 400; `Assets/PlatformConfigPC.asset:15-16`).
- Surface frame: `ComputeSurfaceFrameNew(preferredRight, move, ori)` (`BaseBrushScript.cs:365-383`): `right1 = cross(pointerForward, move)`, `right2 = cross(pointerUp, move) * abs(dot(pointerForward, move))`, both flipped toward the preferred right; normal = `cross(move, right)`. A ribbon therefore faces the **pointer's forward axis**.
- Determinism: every stroke has a random `int` seed from `BaseBrushScript.InitBrush` (`:223`); all randomness uses `StatelessRng` with salts so regeneration from control points reproduces the geometry.

### 1.6 The brush classes and the brushes that use them

Brush names below are those of the 48 brushes in the shipping GUI list (`Assets/Manifest.asset:15-63`, order: OilPaint, Ink, ThickPaint, WetPaint, Marker, TaperedMarker, DoubleTaperedMarker, Highlighter, Flat, TaperedFlat, DoubleTaperedFlat, SoftHighlighter, Light, Fire, Embers, Smoke, Snow, Rainbow, Stars, VelvetInk, Waveform, Splatter, DuctTape, Paper, CoarseBristles, WigglyGraphite, Electricity, Streamers, Hypercolor, Bubbles, NeonPulse, CelVinyl, HyperGrid, LightWire, ChromaticWave, Dots, Petal, Icing, Toon, Wire, Spikes, Lofted, Disco, Comet, ShinyHull, MatteHull, UnlitHull, DiamondHull).

| Class | Shipping brushes | Spawn interval / key constants | Notes a porter needs |
|---|---|---|---|
| `QuadStripBrush` + `StretchUV` / `DistanceUV` / `UnitizedUV` | StretchUV: Ink, OilPaint, WetPaint, TaperedMarker, TaperedFlat, SoftHighlighter, Light, Fire, VelvetInk, Waveform, Hypercolor, CelVinyl. DistanceUV: Marker, ThickPaint, Highlighter, Flat, DuctTape, Paper, WigglyGraphite, Rainbow, Streamers. Unitized: Wireframe (experimental) | `0.0015 m * 10 * scale + size * 0.2`; minimum move `5e-4 m`; fade distance 0.025 m (DistanceUV) | Stateful, incremental; strip breaks on reversal; width shrinks on tight turns; single-sided strips are welded on finalize (`QuadStripBrush.cs:225-408`); Hypercolor stores width in `uv0.z`. |
| `FlatGeometryBrush` | DoubleTaperedFlat, DoubleTaperedMarker, Electricity (+ TaperedMarker_Flat, compat) | `0.002 m * 10 * scale + size * 0.2`; min move `5e-4 m` | Shipping brushes set `m_M11Compatibility` true (simple vertices); non-M11 path uses a (0.3, 0.4, 0.3) kernel and width clipping; trims strokes with fewer than 6 knots after a break (`:127-138`); `uv1` carries the half-width offset for Electricity and Pinched brushes. |
| `TubeBrush` | Wire, Toon, Disco, Icing, LightWire, ChromaticWave, NeonPulse, Comet, Lofted, Petal, Spikes | `solidMinLengthMeters (0.002) * scale * 10 + size * 0.2`; break angle `atan(len / size) * breakAngleMultiplier` | Cross-section: 8 points for most; Lofted 4 hard-edged (square), Petal 5 hard-edged, Spikes 3 hard-edged. Shape modifiers: Comet (`sin(1.5t + 1.55)`), Lofted `DoubleSidedTaper`, Petal (displacement `t^3 * 1.5 * size * pressure`), Spikes `Taper` (1.1 * (1 - t)). Radius is stored in `uv0.z` for all of them. |
| `SprayBrush` | CoarseBristles, Splatter, DotMarker (compat) | `size / sprayRateMultiplier` | At most 500 quads per knot; salts 12 quads per knot x 10 per quad; positions not smoothed; needs straight-edge proxy. |
| `MidpointPlusLifetimeSprayBrush` | HyperGrid (+ DanceFloor, WaveformParticles experimental) | same as Spray; salts 5 per knot | Single-sided; `uv1` = (corner offset, birth time); birth time from `App.SketchTimeToLevelLoadTime`. |
| `GeniusParticlesBrush` | Bubbles, Dots, Embers, Smoke, Snow, Stars | `0.0025 m * 10 * scale / particleRate`, particle size scale `particleSpeed / sizeMin` | Quads are CPU-rotated but the **shader billboards them** from the centre in `normal` and the spawn origin in `uv1`; one extra "hanging" particle follows the pointer and is removed on finalize; a single click gets pressure at least 0.8; needs straight-edge proxy. |
| `HullBrush` | ShinyHull, MatteHull, UnlitHull, DiamondHull | `solidMinLengthMeters * scale * 10` | Rebuilds a convex hull of all knot points on every change (MIConvexHull); `KnotConversion.DirectedSphere` (9 points per knot); faceted; layout carries `uv0.z = baseSize_PS`. |
| `ConcaveHullBrush` | ConcaveHull (experimental) | n/a | Hull per window of `m_KnotsInHull` knots. |
| `ParentBrush` family | Plait, CandyCane, HolidayTree, Snowflake (all experimental) | n/a | A brush that owns child brush instances following transformed copies of the stroke. |
| `SliceBrush`, `ThickGeometryBrush`, `SquareBrush`, `TetraBrush`, `PrintableBrush`, `Square3DPrintBrush`, `BubbleWandBrush` | experimental only (`Manifest_Experimental.asset`) | n/a | Alternative cross-sections (quad slice, diamond, square, tetrahedron) and printing / bubble variants. |
| `BlocksBrushScript`, `EnvironmentBrushScript`, `PbrBrushScript` | non-stroke descriptors | n/a | No geometry; they only provide a vertex layout for imported models. |

### 1.7 Brush descriptor and catalog behaviour

- Fields (`BrushDescriptor.cs`): identity and supersede chain `:49-77`; GUI `:79-87`; audio `:89-98`; material and atlas `:100-105`; size and pressure `:107-117`; colour limits `m_ColorLuminanceMin`, `m_ColorSaturationMax` `:119-124`; particle `:126-130`; spray `m_SprayRateMultiplier`, `m_RotationVariance`, `m_PositionVariance`, `m_SizeRatio` `:132-137`; M11 `:139-140`; tube `:142-148`; backfaces `:150-154`; simplification `:164-170`.
- The GUI brush list is the **Manifest** brushes minus hidden compat brushes in dictionary insertion order (`BrushCatalog.cs:107-157`, `:172-190`); experimental builds append `Manifest_Experimental` (`App.cs:1851-1860`). The list is 48 brushes in the order above. Compat-only brushes (DotMarker, Plasma, Taffy, FlatDeprecated, LeavesSingleSided, TaperedMarker_Flat, three Blocks, two Environment, two Pbr) are in `CompatibilityBrushes` (`Assets/Manifest.asset:77+`) and are `m_HiddenInGui`.
- UI strings are `m_Description` ("Pinched Marker", "Dr. Wigglez", "Neon Pulse", ...), not the durable name (`GUI/BrushTypeButton.cs:81-84`).
- Default brush is **Light** (`Main.unity:9329` resolves to `Light.asset`), default size01 0.5, default colour (0.2, 0.2, 0.902) (`Main.unity:9817`); both reset on a new sketch (`App.cs:836`, `:1035`; `SketchControlsScript.cs:2978-2983`).
- On a brush change the colour luminance is clamped to `m_ColorLuminanceMin` (0.04 for 20 of the 48 GUI brushes; `BrushColorController.cs:19-64`, `Util/ColorPickerUtils.cs:553-572`); `m_ColorSaturationMax` (0.98 for Hypercolor, Highlighter, LightWire, VelvetInk, Waveform, ChromaticWave, NeonPulse) limits the colour picker (`GUI/ColorPicker.cs:98-99`).

### 1.8 Stroke simplification and quality

- `RdpStrokeSimplifier` (`:21-159`): Ramer-Douglas-Peucker on control point positions with `sqrMaxError = (brushScale * level * 0.001)^2`; protects head and tail points (`m_HeadMinPoints`, `m_HeadPointStep`, `m_TailMinPoints`, `m_TailPointStep`), reversal points, and every `m_MiddlePointStep`-th point; skipped when `m_SupportsSimplification` is false.
- Levels (`QualityControls.cs:83-95`, `AppQualitySettingLevels.cs:45-49`, `Assets/QualityLevels.asset:25-28`): level 0 on PC; user strokes capped at 10 (mobile 2); loading cap 150 (mobile 50). Auto-simplify on load when the quality-weighted control point count exceeds `m_TargetMaxControlPoints = 500000`: `level = 2^(10 * (0.9 - reduction))` (`QualityControls.cs:382-412`, `RdpStrokeSimplifier.cs:45-48`).
- Applied on load in `PointerScript.UpdateLineFromStroke` (`:519-530`) and, for user strokes, by recreating the stroke after drawing (`:821-828`).

### 1.9 `Stroke.cs`

Value type plus runtime state: `Type` (`NotCreated`, `BrushStroke`, `BatchedBrushStroke`), canvas, batch subset, `m_ControlPointsToDrop` (simplifier), copy-for-save-thread (`:23-130`). `Recreate(leftTransform, canvas)` regenerates geometry through a transient pointer (`:226-252`), after `LeftTransformControlPoints` has transformed positions, orientations and `m_BrushScale *= leftTransform.scale` (`:273-285`, `:328-370`). `Uncreate` removes the batch subset (`:190-213`).

---

## 2. Gap table

Status words: Done, Partial, Stub, Missing, Wrong. Priorities and efforts as in the briefing. "Done" rows are kept so the per-class state is countable; their last column says what remains.

### 2.1 Brush state, picker, size

| ID | Feature / behaviour | Upstream (path:line) | Plume status | What is missing or wrong | Pri | Effort |
|---|---|---|---|---|---|---|
| BRG-01 | Brush selection fans out to every pointer and runs the `OnBrushChange` side effects | `PointerScript.cs:631-650`, `PointerManager.cs:544-548`, `BrushController.cs:38-56`, `GUI/BrushTypeButton.cs:107-109` | Partial: `App/Plume/AppModel.swift:126-132` writes `PaintSettings`; read per frame and latched at stroke start `Packages/PlumeRender/Sources/PlumeRender/Paint/StrokeController.swift:93,168-174` | Only brush, colour and size reach the stroke. No size clamp (BRG-04), no colour clamp (BRG-12), no preview-line reset (BRG-09), no audio reset (BRG-11), no glow tint (BRG-08), no return to the default tool. | P0 | S |
| BRG-02 | Per-brush size range from the descriptor | `PointerScript.cs:633,153-156`, `BrushDescriptor.cs:107-110` | Done: `Packages/PlumeCore/Sources/BrushKit/BrushDescriptor.swift:236-237`, `AppModel.swift:128` (ranges present for all 85 descriptors in `brushes.json`) | Nothing for stroke brushes. | P0 | - |
| BRG-03 | Size normalisation is a square-root lerp (`BrushSize01`) | `PointerScript.cs:108-143`, `DevOptions.cs:61` | Wrong: `AppModel.swift:128` and `StudioView.swift:108-111` use a linear lerp (the Plume spec asks for sqrt: `docs/specs/input-ui-tools-spec.md:1163`) | Marker: 5 cm sits at slider 0.15 (linear) instead of 0.32 (sqrt); mid slider is 15 cm instead of 9.6 cm. The thin end, where most painting happens, is squeezed into the first sixth of the travel. The error matters less for narrow-range brushes (Light, Electricity, Embers). | P0 | S |
| BRG-04 | Size carries across brush changes in absolute units, clamped to the new range; first time 0.5 | `PointerScript.cs:631-650`, `:265-267` | Wrong: normalised `sizeT` is kept (`AppModel.swift:95,128`, `StudioView.swift:40-42`) so the width jumps by the ratio of the ranges | Marker at 0.935 becomes Light at 0.095 (10x thinner) on a brush switch; upstream would give 0.2 (clamped) and remember 0.2 on the way back. Spec says upstream behaviour (`input-ui-tools-spec.md:1159`). | P1 | S |
| BRG-05 | Size is kept in canvas space and rescaled when the canvas scale changes | `PointerScript.cs:100,218-237,265-267,718` | Missing: absent (searched: `lastUsedBrushSize`, `canvas.*scale` in `App/`, `PaintSettings.swift`, `StrokeController.swift`) | Needed once two-hand world scale exists; today only matters when painting over a loaded sketch (`brushScale = 1/fit`, `StrokeController.swift:241-253`). | P1 | S |
| BRG-06 | In-hand size adjustment (pad or stick scroll, haptic ticks, ratio shown on the controller, blocked while drawing) | `Tools/FreePaintTool.cs:109-127`, `SketchControlsScript.cs:1109-1144`, `Assets/Scenes/Main.unity:11942-11945` (`m_AdjustSizeScalar` 1.5, haptic interval 0.2, up 0.08, down 0.06), `:27247` (`m_AdjustToolSizeScalar` 0.5), `Input/ControllerGeometry.cs:572-598` | Partial: SwiftUI `Slider` in the Studio window only (`StudioView.swift:108-111`); `InputFrame.scaleDelta` exists but nothing reads it (`Packages/PlumeCore/Sources/PlumeInput/InputFrame.swift:109-110`); `HandPose.middlePinchDistance` and a detector exist (`GestureDetectors.swift:43`) | No spatial size control, no detent ticks or sound, no numeric or ring readout, no size change without leaving the painting hand's task. Spec: palette slider and middle-pinch drag (`input-ui-tools-spec.md:1162-1164`). | P0 | M |
| BRG-07 | Brush size ring: a ring whose diameter is the brush size, shown on the pointer | `PointerScript.cs:652-663`, `Assets/Prefabs/Pointer_Main.prefab` (`m_BrushSizeIndicator`), `Assets/Models/BrushRadius.obj` | Wrong: a lit sphere of radius `clamp(size * 0.05 m, 4 mm, 30 mm)` (`StrokeController.swift:155-161`, `Paint/CursorMesh.swift:11-46`) | The cursor tracks size only for sizes 0.08 to 0.6 units. Measured: renders at size 1.5 and 3.0 have an identical cursor (same lit-pixel count, 581, and bounding box) while the strokes are 15 cm and 30 cm wide. For Smoke (1 to 2), Electricity, Embers the cursor never changes with the slider. It is a sphere, never a ring or disc matching a flat ribbon. Spec wants a ring (`input-ui-tools-spec.md:1118`, `:1479`). | P0 | S |
| BRG-08 | Pointer model with emissive colour tint (x (1 + 8) for glowing brushes) and outline | `Assets/Prefabs/Pointer_Main.prefab`, `PointerScript.cs:41-42,605-629`, `Assets/Shaders/Pointer.shader` | Stub: generic sphere in the brush colour (`CursorMesh.swift:11-46`); grey when painting is off (`StrokeController.swift:160`) | No pointer mesh, outline or glow tint; same shape for all 51 brushes; no distinction between glowing and matte brushes. | P1 | S |
| BRG-09 | Preview line: the actual brush draws a tapering 0.2 s trail behind the idle pointer | `PointerScript.cs:343-431,536-582`, `Assets/Prefabs/Pointer_Main.prefab` (`m_PreviewLineEnabled` 1, life 0.2, ideal length 1), `Brushes/SprayBrush.cs:97-128`, `Brushes/GeniusParticlesBrush.cs:124-175` | Missing: absent (searched `previewLine`, `BrushMode.preview`, `decayBrush`, `resetBrushForPreview` in `Packages/PlumeRender`, `App`). StrokeKit already has the preview-mode hooks (`StrokeKit/BaseBrush.swift:31-33`, `Brushes/SprayBrush.swift:120-146`, `Brushes/GeniusParticlesBrush.swift:127-175`) but nothing drives them | This is how Tilt Brush shows what a brush looks like before you paint, and the feedback the user expects after changing brush. Needs a live preview brush, a 0.2 s pose FIFO, the 0.25 s delay, and rendering with the real brush material (which also needs the shader work in the renderer analysis). | P0 | M |
| BRG-10 | Pointer preview light for glowing brushes | `PointerScript.cs:46-47,584-592,616-629`, `Pointer_Main.prefab` (light intensity 8, range 10, scalar 30) | Missing: absent (searched `light`, `emission` in `Paint/`, `Shaders/Brush.metal` has only a fixed key light) | Glowing brushes (Light, Fire, Stars, ...) do not illuminate their surroundings; needs a lighting model. | P2 | M |
| BRG-11 | Brush audio: 2 to 3 looping layers per brush, speed to volume and pitch | `PointerScript.cs:55-57,269-313,493-504,920-958`; descriptors carry `m_BrushAudioLayers` (69 of 85) | Missing: absent (searched `audio`, `AVAudio`, `AudioClip` in `Packages`, `App`); descriptor audio fields are not even imported (`BrushDescriptor.swift:166-226` has only `audioReactive`) | No brush sound. Importer must carry clip paths, `m_BrushAudioMaxVolume`, `m_BrushVolumeUp/DownSpeed`, `m_VolumeVelocityRangeMultiplier`, `m_BrushAudioMaxPitchShift`. | P1 | M |
| BRG-12 | Colour is clamped to the brush's `m_ColorLuminanceMin` on brush change and on repaint; saturation limit drives the picker | `BrushColorController.cs:19-64`, `Util/ColorPickerUtils.cs:553-572`, `GUI/ColorPicker.cs:98-99`, `Commands/RepaintStrokeCommand.cs:38` | Missing: absent (searched `colorLuminanceMin`, `clampLuminance`; fields are imported at `BrushDescriptor.swift:202-203` but unused; `HSLColor` is ported in `StrokeKit/Brushes/HSLColor.swift`) | 20 of the 48 GUI brushes (Light, Fire, Stars, Waveform, ...; 22 of Plume's 51) must never be painted darker than luminance 0.04; without the clamp a black stroke of an additive brush is invisible. | P1 | S |
| BRG-13 | Defaults: Light brush, size01 0.5, colour (0.2, 0.2, 0.9); reset on new sketch | `Assets/Scenes/Main.unity:9329,9817`, `App.cs:836,1035`, `SketchControlsScript.cs:2978-2983` | Wrong: Marker, `sizeT` 0.3, red swatch (`AppModel.swift:94-95,109-111`); "New blank canvas" does not reset brush, size or colour (`AppModel.swift:136-141`) | Different first impression; whether Light is wanted as the default is a product question (Q2). | P1 | S |
| BRG-14 | Store and restore brush, size and colour across app states | `PointerManager.cs:432-447`, `App.cs:1154,1236` | Missing: absent (searched `storeBrushInfo`) | Needed when tools or views temporarily change the brush. | P2 | S |
| BRG-15 | Picker membership and order: the 48 manifest brushes in manifest order, paged | `BrushCatalog.cs:107-157`, `Assets/Manifest.asset:15-63`, `GUI/BrushGrid.cs:198-241` | Wrong: 51 brushes, alphabetical (`AppModel.swift:103-108`, `BrushKit/BrushCatalog.swift:22-27,56`) | Adds DotMarker, Plasma and Taffy (compat-only upstream); order is alphabetical, not Tilt Brush's curated order (OilPaint, Ink, ThickPaint, WetPaint, Marker, ...). `shipping` means "in `exportManifest.json`", not "in the GUI list". | P0 | S |
| BRG-16 | Picker labels are `m_Description` ("Pinched Marker", "Dr. Wigglez", "Neon Pulse") | `GUI/BrushTypeButton.cs:81-84`, `Assets/Resources/Brushes/**/*.asset` | Wrong: the durable `name` is shown (`StudioView.swift:104`: `Text(b.name)`); `description` is imported (`BrushDescriptor.swift:175`) | Users see "DoubleTaperedMarker", "WigglyGraphite", "NeonPulse". | P0 | S |
| BRG-17 | Brush icons in the picker | `GUI/BrushTypeButton.cs:63-93` (`m_ButtonTexture`) | Missing: absent (searched `icon` in `App/`); 78 icon PNGs (one per imported brush directory) already at `Resources/Brushes/<name>-<guid>/icon.png` | Text-only menu, 51 entries. | P0 | S |
| BRG-18 | Pointer rendering rules: shown only when the active tool wants it, hidden on tracking loss, during UI, world grab and loading | `PointerManager.cs:421-429,453-460,475-477`, `Tools/FreePaintTool.cs:33-35`, `SketchControlsScript.cs:881,1885-1886,2123-2124` | Partial: cursor drawn whenever the painting hand is tracked (`StrokeController.swift:155-162`), hidden only when untracked | Cursor stays during gaze-pinch UI use, in the lap, and during any future palette or grab interaction. | P1 | S |

### 2.2 Pressure and opacity

| ID | Feature / behaviour | Upstream (path:line) | Plume status | What is missing or wrong | Pri | Effort |
|---|---|---|---|---|---|---|
| BRG-19 | Pressure source: trigger ratio each frame (Steam activation range, Oculus raw); painting starts at trigger > 0 | `Tools/FreePaintTool.cs:54-70`, `PointerManager.cs:182-188`, `Input/SteamControllerInfo.cs:91-96`, `Input/OculusControllerInfo.cs:56-58` | Missing: pressure fixed at 1 (`StrokeController.swift:192,194-195`); `InputFrame.pressure` is never read (`InputFrame.swift:99-100`) | All brushes with `pressureSizeRange.x < 1` (Ink 0.2, Highlighter 0, TaperedMarker 0, Light 0.15, ...) or `pressureOpacityRange.x < 1` (Light 0.5, Streamers 0.4, WigglyGraphite 0.01) never vary. Spec offers a speed mode (`input-ui-tools-spec.md:496-505`). | P1 | S |
| BRG-20 | Pressure to size (`pressureSizeRange`, preview minimum) and to opacity | `Brushes/BaseBrushScript.cs:320-337`, `BrushDescriptor.cs:325-327` | Done: `StrokeKit/BaseBrush.swift:127-144` | Only exercised with synthetic pressure in tests (`AllBrushesTests.swift:21-41`). | P0 | - |
| BRG-21 | Pressure smoothing, initial knot pressure 0 (non-M11, non-preview) | `Brushes/GeometryBrush.cs:395-401,575-582`, `Brushes/QuadStripBrush.cs:631-642` | Done: `StrokeKit/GeometryBrush.swift:133-137,258-265`, `Brushes/QuadStripBrush.swift:447-455` | None. | P1 | - |

### 2.3 Stroke recording and the pointer pose

| ID | Feature / behaviour | Upstream (path:line) | Plume status | What is missing or wrong | Pri | Effort |
|---|---|---|---|---|---|---|
| BRG-22 | Keeper rule: the head control point is stored every frame and overwritten until it becomes a keeper | `PointerScript.cs:472-475,680-700`, `PointerManager.cs:952` | Wrong: control points are appended only when the brush spawned geometry (`StrokeController.swift:190-199`) | The last, partial segment is in the committed geometry (`finalizeBatchedBrush` includes the leading quad) but not in the saved control points, so a reload differs from what was drawn by up to one spawn interval per stroke (about 2 cm for Marker at 0.935). Plume's own spec has the correct rule (`input-ui-tools-spec.md:545-578`). | P1 | S |
| BRG-23 | Control point timestamps are absolute sketch time in ms | `PointerScript.cs:685`, `Brushes/GeometryBrush.cs:393` | Wrong: stroke-relative, starting at 0 for every stroke (`StrokeController.swift:194-195`: `ctx.time - a.startTime`) while the brush uses a different clock (`:176`) | Every saved stroke starts at t = 0. Tilt Brush sorts the memory list by head timestamp on load (`SketchMemoryScript.cs:772-778`) and plays strokes back by head and tail time (`Playback/ScenePlaybackByTime.cs:80-133`); the `IsGroupContinue` head-timestamp invariant also depends on it (`PointerManager.cs:984-988`). | P1 | S |
| BRG-24 | Discard rule: 1 or fewer control points, or the brush discards | `PointerScript.cs:873-875` | Partial: brush rule only (`StrokeController.swift:205`) | Follows from BRG-22; tap behaviour differs. | P2 | S |
| BRG-25 | Split a stroke at vertex limits and continue | `PointerManager.cs:748-757`, `Brushes/GeometryBrush.cs:250-259`, `Brushes/MasterBrush.cs:32` | Partial: `StrokeController.swift:143-147` (continues at the last spawn pose, and flags the continuation `.isGroupContinue`, `:213`) | Upstream restarts at the current pointer pose and does not flag continuations (flag only for symmetric siblings, `PointerManager.cs:981-987`). Plume's spec says the same as upstream for flags (`input-ui-tools-spec.md:584`); the code deviates. | P1 | S |
| BRG-26 | Random per-stroke seed stored with the stroke | `Brushes/BaseBrushScript.cs:223`, `PointerScript.cs:808` | Done: `StrokeController.swift:173,212` | None. | P0 | - |
| BRG-27 | Stroke brush scale = 1 / canvas scale, stored | `PointerScript.cs:335-340`, `StrokeData.cs:20-23` | Done: `StrokeController.swift:241-253`, `:211` | None. | P0 | - |
| BRG-28 | Eat the trigger after UI interaction until released | `PointerManager.cs:288-304`, `Tools/FreePaintTool.cs:55-58` | Partial: pinch begun while the hand is low or out of front is suppressed until release (`StrokeController.swift:122-140,228-238`) | No general "eat" hook for palette or gaze-pinch UI claims (`InputFrame.activationClaimedByUI` exists, `InputFrame.swift:125-127`, unused). | P1 | S |
| BRG-29 | Pointer orientation: 25 degree attach angle plus the 180 degree Y flip so flat ribbons face the user | `Tools/FreePaintTool.cs:50,97-107`, `PointerManager.cs:84,449-451`, `InputManager.cs:883-905` | Missing: absent (searched `pointerAngle`, `OrientationAdjust`, `180` in `StrokeController`, `HandBrushEstimator`; `canvasPose` only conjugates the raw hand frame, `StrokeController.swift:241-253`) | Ribbon normal is the finger direction (away from the user) instead of toward the user; changes lighting, UV mirroring and single-sided facing once textures and backface culling land. Spec section 2.3 describes the fix. | P1 | S |
| BRG-30 | User-adjustable pointer angle (0 to 90 degrees) | `GUI/PointerAngleSlider.cs:20-28`, `PointerManager.cs:240-251` | Missing: absent (searched `pointerAngle` in code) | Needed only for non-hand devices and tuning (spec: `pointerAngleHands`). | P1 | S |
| BRG-31 | Pointer pool: N active pointers updated every frame, with the main pointer driving mirrors | `PointerManager.cs:81,100,112-124,370-430,550-570` | Missing: a single `StrokeController` with one `active` stroke (`StrokeController.swift:34-258`) | Prerequisite for symmetry; the single-stroke controller must become a pointer set. | P1 | M |

### 2.4 Symmetry (details in Appendix B.1)

| ID | Feature / behaviour | Upstream (path:line) | Plume status | What is missing or wrong | Pri | Effort |
|---|---|---|---|---|---|---|
| BRG-32 | Mirror (SinglePlane): second pointer at `plane.ReflectPoseKeepHandedness(pose)` | `PointerManager.cs:572-606,619-653,655-704`, `Util/PlaneExtensions.cs:20-80` | Missing: absent (searched `symmetr`, `mirror`, `reflect` in `Packages`, `App`); only the palette vocabulary exists (`PlumeUI/PaletteAction.swift:17-21,38-39`) | No mirrored painting at all. | P1 | M |
| BRG-33 | Four-around-Y symmetry (4 pointers, 360 x child / 4 degrees about the widget's Y) | `PointerManager.cs:633-643,674-692` | Missing: absent (same search) | `MirrorMode.fourAroundY` is declared and unused. | P1 | S |
| BRG-34 | Symmetry widget: grabbable, snapping (15 degree steps, 67.5 degree XZ snap, sticky 25), home, bring to user, guide beams, sound | `Widgets/SymmetryWidget.cs:30-377`, `PointerManager.cs:608-614`, `Assets/Scenes/Main.unity:10435-10526` (default position (0, 15, 0)) | Missing: absent | Depends on the widget grab framework (another analyst). | P1 | L |
| BRG-35 | Mirror pose persisted in the sketch and restored on load (mode is not persisted) | `Save/SaveLoadScript.cs:627-629`, `Save/SketchSnapshot.cs:98` | Partial: `Mirror.Transform` round-trips (`Packages/PlumeCore/Sources/TiltFormat/SketchMetadata.swift:341,403,485`) but nothing consumes or produces it | Sketches saved by Plume cannot carry the widget pose. | P1 | S |
| BRG-36 | Symmetric strokes: first pointer starts the group; siblings carry `IsGroupContinue` with identical head timestamps; one undo | `PointerManager.cs:968-994`, `Commands/BrushStrokeCommand.cs:102-114` | Partial: flag and merge exist in the model (`SketchModel/Commands.swift:163-197`), no producer | None until BRG-31/32. | P1 | S |
| BRG-37 | Mirror pointers copy brush, colour, size, pressure (`CopyInternals`); each has its own seed | `PointerScript.cs:239-248`, `Assets/Prefabs/Pointer_Aux.prefab:49-59` | Missing: absent | Each mirrored spray or particle stroke gets an independent random seed upstream. | P1 | S |
| BRG-38 | Mirror depth boost on stencils (0.001) | `PointerManager.cs:663-672`, `Main.unity:1140` | Missing: absent | Stencils are another analyst's area. | P2 | S |

### 2.5 Straight edge and parametric strokes

| ID | Feature / behaviour | Upstream (path:line) | Plume status | What is missing or wrong | Pri | Effort |
|---|---|---|---|---|---|---|
| BRG-39 | Straight-edge mode and `LineCreator` (31 control points, flat) | `SketchControlsScript.cs:3633-3640`, `PointerManager.cs:916-947`, `ParametricStrokeCreator.cs:149-228` | Missing: absent (searched `straightEdge`, `LineCreator`, `ParametricStroke`); only `ToolKind.straightEdge` enum value (`PaletteAction.swift:14`) | No straight lines. | P1 | M |
| BRG-40 | `CircleCreator` (31 points, stable tangent) | `ParametricStrokeCreator.cs:232-379` | Missing: absent | | P1 | S |
| BRG-41 | `SphereCreator` (min size 0.3, loops formula) and brush-size override during the stroke | `ParametricStrokeCreator.cs:78-146`, `PointerScript.cs:704-724,856-860` | Missing: absent | | P2 | S |
| BRG-42 | Circle gesture cycles Line, Circle, Sphere | `CircleGesture.cs:19-91`, `PointerManager.cs:796-824`, `Main.unity:1141-1145` | Missing: absent | Spec replaces it with palette shape buttons for bare hands (`input-ui-tools-spec.md:624`). | P1 | S |
| BRG-43 | Snap to 0, 45, 90 degree cones (pad click, 0.2 s hold-over) | `StraightEdgeGuideScript.cs:55-66,106-131`, `PointerManager.cs:371-376` | Missing: absent | | P1 | S |
| BRG-44 | Length meter | `StraightEdgeGuideScript.cs:135-176`, `Main.unity:9195` | Missing: absent | | P2 | S |
| BRG-45 | Proxy brush (Marker) while dragging, redraw with the real brush over 16 frames at pressure 1, for Spray and GeniusParticles | `PointerManager.cs:28-29,139,762-775,840-903`, `Brushes/SprayBrush.cs:140-142`, `Brushes/GeniusParticlesBrush.cs:236-238`, `Main.unity:1135` | Missing: only the flag (`StrokeKit/BaseBrush.swift:113`, `SprayBrush.swift:116`, `GeniusParticlesBrush.swift:123`) | Particle and spray brushes cannot be drawn straight. | P1 | M |
| BRG-46 | Hull simplification is off while straight edge is on | `Brushes/HullBrush.cs:366-369` | Partial: flag exists (`Brushes/HullBrush.swift:81,267`) and is never set | Only matters with `simplifyMode` != 0, which no shipping brush uses (all 0). | P2 | S |
| BRG-47 | Stencil magnetise and lift (pointer pose snapped to a stencil; lift grows with movement) | `Tools/FreePaintTool.cs:103-107`, `PointerScript.cs:477-488`, `PointerManager.cs:778-783,892-895` | Missing: absent | Hook points only; stencils belong to the widget analyst. | P1 | S |

### 2.6 Simplification and quality

| ID | Feature / behaviour | Upstream (path:line) | Plume status | What is missing or wrong | Pri | Effort |
|---|---|---|---|---|---|---|
| BRG-48 | RDP stroke simplifier with head, tail, reversal and middle protection | `RdpStrokeSimplifier.cs:21-159`, `PointerScript.cs:519-530` | Missing: only an unused `simplifierDrop` parameter (`StrokeKit/StrokeGeneration.swift:73-91`) | Needed for large sketches on device (renderer spec rungs). | P2 | M |
| BRG-49 | Quality levels, auto-simplify at 500k weighted control points, user stroke cap, settings UI | `QualityControls.cs:83-95,382-412`, `AppQualitySettingLevels.cs:45-49` | Missing: absent | | P2 | S |
| BRG-50 | Simplify a just-drawn stroke by recreating it | `PointerScript.cs:821-828` | Missing: absent | Level is 0 on PC, so rarely active. | P2 | S |

### 2.7 Brush classes (geometry)

| ID | Feature / behaviour | Upstream (path:line) | Plume status | What is missing or wrong | Pri | Effort |
|---|---|---|---|---|---|---|
| BRG-51 | `BaseBrushScript`: frame, pressure helpers, hashing, tangent-space helpers | `Brushes/BaseBrushScript.cs:58-640` | Done: `StrokeKit/BaseBrush.swift:42-320` | `Create` (prefab instantiate), `SetPreviewProperties`, `HideBrush`, `CloneAsUndoObject`, `DebugGetGeometry`, `FinalizeSolitaryBrush` are intentionally absent (no scene graph, batching only). | P0 | - |
| BRG-52 | `GeometryBrush`: knots, smoothing, spawn rule, helpers | `Brushes/GeometryBrush.cs:20-584` | Done: `StrokeKit/GeometryBrush.swift:14-277` | None found. | P0 | - |
| BRG-53 | `QuadStripBrush` base (leading quad, fuse, breaks, shrink, weld) | `Brushes/QuadStripBrush.cs:45-813` | Done: `Brushes/QuadStripBrush.swift:48-620` | None found. Goldens are self-generated (BRG-80). | P0 | - |
| BRG-54 | `QuadStripBrushStretchUV` (12 shipping brushes) | `Brushes/QuadStripBrushStretchUV.cs:20-220` | Done: `Brushes/QuadStripBrushStretchUV.swift:1-181` | None found. | P0 | - |
| BRG-55 | `QuadStripBrushDistanceUV` (9 shipping brushes) | `Brushes/QuadStripBrushDistanceUV.cs:20-174` | Done: `Brushes/QuadStripBrushDistanceUV.swift:1-165` | None found. | P0 | - |
| BRG-56 | `QuadStripUnitizedUVBrush` (Wireframe, experimental) | `Brushes/QuadStripUnitizedUVBrush.cs:18-54` | Done: `Brushes/QuadStripUnitizedUVBrush.swift:1-51` | Not in the picker (experimental). | P2 | - |
| BRG-57 | `FlatGeometryBrush` | `Brushes/FlatGeometryBrush.cs:20-474` | Done: `Brushes/FlatGeometryBrush.swift:23-451` | `onChangedTangents` copies every UV each pass (`:428`), O(n) per frame on long strokes (performance only). | P0 | - |
| BRG-58 | `TubeBrush` and all five shape modifiers | `Brushes/TubeBrush.cs:23-834` | Done: `Brushes/TubeBrush.swift:29-702` | None found; modifiers verified visually (Appendix A.3, Spikes, Lofted, Petal, Comet). | P0 | - |
| BRG-59 | `SprayBrush` | `Brushes/SprayBrush.cs:21-301` | Done: `Brushes/SprayBrush.swift:49-314` | Preview decay (`decayBrush`) is implemented but never called (BRG-09). | P0 | - |
| BRG-60 | `MidpointPlusLifetimeSprayBrush` | `Brushes/MidpointPlusLifetimeSprayBrush.cs:19-256` | Done: `Brushes/MidpointPlusLifetimeSprayBrush.swift:1-254` | Birth-time uniform needs the renderer. | P1 | - |
| BRG-61 | `GeniusParticlesBrush` (CPU side) | `Brushes/GeniusParticlesBrush.cs:24-405` | Done: `Brushes/GeniusParticlesBrush.swift:1-392` (adds `uv1.w` = corner index on purpose, header lines 10-18) | Geometry is right; the shader that billboards the quad from centre, origin, roll and birth time does not exist (`Shaders/Brush.metal:43-71`: the vertex stage uses the CPU corner position and ignores centre, origin, roll and birth time). This is why "sprites" look like tiny randomly rotated squares (Appendix A.3, Stars, Bubbles, Snow). | P0 | - |
| BRG-62 | `HullBrush` | `Brushes/HullBrush.cs:33-530` | Done: `Brushes/HullBrush.swift:1-408` with a new Quickhull (`Brushes/ConvexHull3.swift:1-301`) instead of MIConvexHull | Hull surface should match; triangulation of coplanar regions, face order and degeneracy handling may differ (own header lines 22-24). No Unity reference to check against. | P1 | - |
| BRG-63 | `ConcaveHullBrush` (experimental) | `Brushes/ConcaveHullBrush.cs:14-424` | Done: `Brushes/ConcaveHullBrush.swift:1-301` | Experimental. | P2 | - |
| BRG-64 | `MasterBrush` (1000-quad scratch strip) | `Brushes/MasterBrush.cs:32-128` | Done: `Brushes/MasterBrush.swift:1-45` | Fresh instance per stroke instead of a pool (same output). | P0 | - |
| BRG-65 | `GeometryPool` (vertex layouts, pooling, mesh copy, batching) | `Brushes/GeometryPool.cs:1-1257` | Partial: struct-of-arrays pool (`StrokeKit/GeometryPool.swift:1-141`), packing in `VertexPacking.swift`, batching in `PlumeRender/Geometry/GPUBatchStore.swift` | Different design by intent; layout semantics (`XyIsUvZIsDistance`, `Position`, vertex ids) are covered by the five GPU families. | P1 | S |
| BRG-66 | `SliceBrush` (experimental) | `Brushes/SliceBrush.cs:1-234` | Missing: absent (searched `Slice` in `StrokeKit`) | Experimental only. | P2 | S |
| BRG-67 | `ThickGeometryBrush` (diamond cross-section) | `Brushes/ThickGeometryBrush.cs:1-431` | Missing: absent | | P2 | S |
| BRG-68 | `SquareBrush` | `Brushes/SquareBrush.cs:1-266` | Missing: absent | | P2 | S |
| BRG-69 | `TetraBrush` | `Brushes/TetraBrush.cs:1-329` | Missing: absent | | P2 | M |
| BRG-70 | `PrintableBrush` and `Square3DPrintBrush` | `Brushes/PrintableBrush.cs:1-296`, `Brushes/Square3DPrintBrush.cs:1-589` | Missing: `3D Printing Brush` is in the catalog but marked unsupported (`GeometryConfig.unsupported`, `BrushDescriptor.swift:94-95,141`) | | P2 | M |
| BRG-71 | `ParentBrush` family: Plait, CandyCane, HolidayTree, Snowflake | `Brushes/ParentBrush.cs:1-439`, `PlaitBrush.cs:1-112`, `CandyCane.cs:1-69`, `HolidayTree.cs:1-93`, `SnowflakeBrush.cs:1-90` | Missing: absent | Needs child-brush tree and multi-batch strokes; experimental only. | P2 | L |
| BRG-72 | `BubbleWandBrush` | `Brushes/BubbleWandBrush.cs:1-141` | Missing: absent | Animated, non-batched tube variant. | P2 | M |

### 2.8 Catalog, descriptor data, stroke utilities

| ID | Feature / behaviour | Upstream (path:line) | Plume status | What is missing or wrong | Pri | Effort |
|---|---|---|---|---|---|---|
| BRG-73 | Experimental brush set (51 descriptors under `Resources/X/Brushes`, `Manifest_Experimental.asset` lists 53) | `Assets/Manifest_Experimental.asset:15-68`, `App.cs:1851-1860` | Missing: the importer walks only `Assets/Resources/Brushes` (`Tools/import_upstream.py:199`; 0 of 51 `X` descriptors in `brushes.json`) | Sketches that use them (Gouache, Rain, Wind, Charcoal, ...) cannot be shown. Needs the missing classes and shaders. | P2 | L |
| BRG-74 | Descriptor fields not imported: audio layers and parameters, `m_ButtonTexture`, `m_ButtonAudio`, `m_DescriptionExtra` | `BrushDescriptor.cs:79-98` | Partial: `BrushDescriptor.swift:166-226` (icons exist as files but are not referenced by the descriptor) | Prerequisite for BRG-11 and BRG-17. | P1 | M |
| BRG-75 | Supersede chain: silent upgrade on load, downgrade on save | `BrushCatalog.cs:123-146`, `Brushes/BrushDescriptor.cs:70-77` | Done: `BrushKit/BrushCatalog.swift:58-78` | None. | P0 | - |
| BRG-76 | Unknown brush GUID on load: the stroke is ignored | `PointerScript.cs:877-882` | Partial: stroke skipped and counted (`StrokeGeneration.swift:77-80`, `PlumeRender/Geometry/SketchLoader.swift:65-68`) | No user-visible warning; skipped strokes are dropped on save. | P2 | S |
| BRG-77 | Recreate a stroke from its control points after a transform (scale updates `brushScale`) | `Stroke.cs:226-285,328-370` | Partial: `StrokeGenerator.regenerate` exists (`StrokeGeneration.swift:74-96`); no transform-and-recreate path | Selection and canvas moves (other analysts) need it. | P1 | S |
| BRG-78 | Undo animation clone of a stroke | `Brushes/BaseBrushScript.cs:174-183`, `Brushes/GeometryBrush.cs:379-382`, `UndoMeshAnimScript.cs` | Missing: undo only flips visibility (`App/Plume/PaintDocument.swift:47-48`, `Rendering/RenderSession.swift:95-97`) | No dissolve or shrink animation or sound. | P2 | M |
| BRG-79 | Stroke cost weights (`GetStrokeCost`) for the complexity meter | `Brushes/BaseBrushScript.cs:83-87` | Missing: absent | Dependency of the tilt-meter analysis. | P1 | S |
| BRG-80 | Ground-truth regression of generated geometry against Unity | n/a (Plume-side test debt) | Partial: all StrokeKit goldens are self-generated (`Tests/StrokeKitTests/QuadStripTests.swift:162-164`, `FlatTubeTests.swift:312`, `SprayParticleTests.swift:122`) | "Line-by-line" fidelity is unverified against real Unity meshes. | P1 | M |

---

## 3. Not applicable on visionOS or out of scope

| Item | Upstream | Reason |
|---|---|---|
| Controller pad and stick materials, trigger model animation, `ShowBrushSizer` pad ratio, haptic detents | `Input/ControllerGeometry.cs:480-740`, `Tools/FreePaintTool.cs:115-126` | There are no controller models on a hands-first device. The need (size feedback, ticks) is covered by BRG-06 and BRG-07. PS VR2 or Muse haptics are an input-analyst topic. |
| SteamVR trigger activation range, Oculus axis, Vive pad | `Input/SteamControllerInfo.cs:91-96`, `OculusControllerInfo.cs:56-58` | Device-specific. The pressure behaviour needed on visionOS is BRG-19. |
| Controller and HMD tinting | `PointerScript.cs:605-614`, `InputManager.cs:841-854` | No controller or HMD mesh; the hand cursor tint is BRG-08. |
| Monoscopic mode pointer lift and `SketchSurfaceTool` | `PointerManager.cs:149-155,391-419`, `Tools/SketchSurfaceTool.cs` | Flat-screen mode does not exist on visionOS. |
| Mobile branches (`IsMobileHardware` shape cycle, mobile hull limits, mobile quality levels) | `PointerManager.cs:807-811`, `Assets/PlatformConfigMobile.asset`, `Assets/QualityLevels Mobile.asset` | Plume uses the PC values (already in `HullBrush.Limits.pc`, `HullBrush.swift:56`). |
| `DebugMultiple` symmetry mode | `PointerManager.cs:40,578,645-649,694-703`, `SketchControlsScript.cs:1205-1212` | Developer-only, reachable only through an experimental keyboard shortcut. |
| `DevOptions.BrushLerp` alternatives (`Radius`, `Area`, `ScaleInvariant`) | `PointerScript.cs:32-39,108-127` | Development experiments; default (`SqrtRadius`) is BRG-03. |
| Logitech pen attach-angle zeroing | `InputManager.cs:884-888` | Muse handling belongs to the input spec (angle 0 for Muse). |
| Playback pointers (`GetTransientPointer`, slots 2 to N) and `SetAudioClipForPlayback` | `PointerManager.cs:112-124,255-264`, `PointerScript.cs:960-974` | Timeline playback is another analyst's area. Plume only needs the stroke recreate path (BRG-77). |
| `Blocks`, `Environment` and `Pbr` pseudo-brushes | `Brushes/BlocksBrushScript.cs`, `EnvironmentBrushScript.cs`, `PbrBrushScript.cs` | Layout providers for imported Poly and Blocks models; Poly is shut down. Plume marks them `unsupported`. |
| Audio capture and audio-reactive recording hooks on the pointer | `AudioCaptureManager.cs:130-135`, `AudioManager.cs:40` | Video and visualiser features of another area. |
| `SteamVR_LaserPointer` and `PointingLineScript` (laser to UI panels) | `ThirdParty/SteamVR/Extras/*`, `PointingLineScript.cs:14-132` | UI pointing, not brush pointing; belongs to the UI analyst. |

---

## 4. Implementation notes

### 4.1 Exact values a porter needs

- **Size mapping**: `size = (lerp(sqrt(min), sqrt(max), t))^2`, `t = invLerp(sqrt(min), sqrt(max), sqrt(size))`, clamp to `[min, max]` (`PointerScript.cs:129-156`). Examples (units): Marker 0.05 to 3: t = 0.5 gives 0.956 (9.6 cm); Light 0.05 to 0.2: t = 0.5 gives 0.1125 (1.1 cm). Brush switch: `size = clamp(canvasScale * lastUsedSize_CS, min_new, max_new)`, or t = 0.5 the first time.
- **Ring**: diameter = brush size in pointer units (about `1.02 * size` with the upstream mesh), in the plane perpendicular to the pointer forward axis, scaled by the canvas scale to canvas units. Pointer mesh is 0.5 of a mesh imported at 0.1. For hands a ring or a disc around the pinch point is the equivalent; the sphere cursor in `CursorMesh.swift` can stay as the "tip" marker.
- **Preview line**: FIFO of poses with birth times, life 0.2 s, minimum 2 points, ideal length 1 unit, delay 0.25 s after the last interaction, pressure per replayed segment `min(1, i / max(1, n - 3)) * min(1, length / 1.0)`; use `BrushMode.preview` (already supported by every ported class) and `decayBrush` for Spray and GeniusParticles (`PointerScript.cs:400-431`).
- **Pressure**: first knot is pressure 0 unless M11 or preview, so a pressure source must be non-zero from the first sample for strokes not to taper in unintentionally; `kPressureSmoothWindowMeters_PS = 0.20` smooths over 20 cm of travel scaled by brush scale; painting starts when pressure > 0 (`FreePaintTool.cs:67`).
- **Keeper rule fix** (BRG-22): after `updatePositionLS` call `setControlPoint(xf, isKeeper: spawned)` with append-or-overwrite semantics, and store the head control point at `endActive`. Use the brush's sketch-time clock, in milliseconds since the sketch began, for `timestampMs` (BRG-23). With the head stored, the upstream discard rule `controlPoints.count <= 1` (`PointerScript.cs:873-875`) applies unchanged.
- **Symmetry**: `ReflectPoseKeepHandedness(xf) = plane.ToTrTransform() * xf * kReflectX` where `ToTrTransform = TRS(2 * d * n, angleAxis(180, n), -1)` and `kReflectX` is the reflection about the X = 0 plane (`PlaneExtensions.cs:20-80`). The two negative scales cancel, so the result has the same scale as `xf` and brushes need no change. The mirror plane is `Plane(widget.right, widget.position)` (`SymmetryWidget.cs:59-63`). Four-way: `aboutY^child = widget * R_y(360 * child / N) * widget^-1` (`PointerManager.cs:633-643`). Mirrored strokes are ordinary strokes in the file: pointer 0's stroke is the group head, the others set `IsGroupContinue` and share the head timestamp; each pointer builds its own brush with its own random seed (`BaseBrushScript.cs:223`).
- **Straight edge**: creators run every frame; the brush is reset with `ResetBrushForPreview(cp0)` and re-fed all control points (`PointerScript.cs:454-469`); stop feeding when `isOutOfVerts`; snap before symmetry, lift after (`:443-453`); the proxy brush is Marker and the redraw feeds `max(count / 16, 2)` control points per frame (`PointerManager.cs:876-903`).
- **Picker data**: replace `isUserVisible` by "in `Manifest.asset` `Brushes`", keep its order, show `description`, show `icon.png`. The importer (`Tools/import_upstream.py`) should record `guiOrder`, `inGuiList` and the audio fields; today `shipping` means "present in `Support/exportManifest.json`" (`Tools/import_upstream.py:196`, `BrushDescriptor.swift:181`).
- **Colour clamp**: reuse `HSLColor` (`StrokeKit/Brushes/HSLColor.swift`); skip the clamp when any channel exceeds 1 (`ColorPickerUtils.cs:555-558`).
- **Audio**: three `AVAudioPlayerNode` loops per brush with `LayerVolume(i, total) = clamp01((total - start_i) / (1 - start_i) * maxVolume)`, starts 0, 1/3, 1/2, 2/3, 5/6 (`PointerScript.cs:291-313`); speed range 0.5 to `10 * multiplier` units per second; pitch range 10 to 30 units per second.

### 4.2 Gotchas

- The Tilt Brush pointer's forward axis points **back toward the user** (180 degree Y flip, `FreePaintTool.cs:50,101`) and is pitched 25 degrees; ribbons, the quad-strip `vPreferredRight` and tangent handedness depend on it. Port `PointerSynthesis` (spec section 2.3) before adding textures, or UVs will come out mirrored relative to upstream strokes.
- `PointerManager` is a singleton that brushes read (`HullBrush.cs:367` reads `StraightEdgeModeEnabled`); in Swift inject the flag (`HullBrush.straightEdgeModeEnabled` already exists).
- `FinalizeLine(isContinue:)` ignores its parameter; do not flag vertex-limit continuations with `IsGroupContinue` in the file (Plume's spec adds an undo group instead, DEV-1).
- Preview brushes are sensitive to `previewMode`: pressure minimum, no breaks, no smoothing. A preview brush must be built with `mode: .preview`; `BrushFactory.make` already accepts it.
- `QuadStripBrush` single-sided strips are welded at finalize and the live geometry is the unwelded strip (`currentGeometry`); do not reuse live vertex indices after finalize.
- StrokeKit goldens are self-generated. Before relying on bit-exact fidelity, dump a handful of strokes from a Unity build (Hull, Spray, Tube modifiers first).

### 4.3 Plume files that would change

- `Packages/PlumeRender/Sources/PlumeRender/Paint/StrokeController.swift` becomes a pointer set (BRG-31): keeper rule, timestamps, pressure, orientation, preview, symmetry, straight edge.
- New in PlumeCore (or `PlumeTools`): `Pointer`, `PointerManager`, `SymmetryState`, `ParametricStrokeCreator`, `StraightEdgeGuide`, `CircleGesture`, `RdpStrokeSimplifier`, `PlaneReflection` (alongside `PlumeMath/TrTransform.swift`).
- `Paint/CursorMesh.swift`: ring or disc plus tip marker; `Paint/PaintSettings.swift`: add pressure source, symmetry, straight edge, pointer angle.
- `App/Plume/AppModel.swift`, `StudioView.swift`: size mapping, defaults, picker order, labels, icons, ornament parity.
- `Tools/import_upstream.py`, `BrushKit/BrushDescriptor.swift`, `BrushCatalog.swift`: GUI list, order, audio, icons.

---

## 5. Open questions for the product owner

1. **What does "brush shape" mean to you**: the shape of the cursor you hold, the cross-section and texture of the stroke, or the size range? Appendix A.5 lists every meaning; the answer decides whether BRG-07/09 (feedback) or the renderer's textures come first.
2. **Default brush**: keep Marker at 30 percent, or follow Tilt Brush (Light, size01 0.5, blue)? (BRG-13)
3. **Size behaviour**: follow upstream (square-root slider, absolute size carried between brushes, canvas-space memory), or keep a per-brush normalised slider? (BRG-03/04)
4. **Pressure for bare hands**: constant, speed-based thinning, or pinch tightness? The spec says constant by default. (BRG-19)
5. **Picker list**: show exactly the 48 Tilt Brush brushes in Tilt Brush order, or also the three compat brushes (DotMarker, Plasma, Taffy) and later experimental brushes? (BRG-15/73)
6. **Mirror priority**: the Plume spec treats single-plane mirror as P0; this report rates it P1 because Tilt Brush users do not need it in the first five minutes. Which is right? (BRG-32)
7. **Straight edge with hands**: palette buttons only, or also the circle gesture? (BRG-42)
8. **Brush audio**: wanted at launch? It needs the audio assets imported and spatial audio on device. (BRG-11)
9. **Continuation strokes**: keep Plume's undo grouping for vertex-limit splits (and its `isGroupContinue` flag on the continuation), or match Tilt Brush (separate strokes, flag only on symmetry siblings)? (BRG-25)
10. **Stroke width at default**: Marker at 0.3 is a 9 cm ribbon, which is large for hand painting; is a smaller default or a size readout wanted?

---

## Appendix A. Seed complaint: "Changing brush shape doesn't work"

### A.1 Upstream, end to end

**Pick a different brush**

1. `BrushTypeButton.OnButtonPressed` calls `BrushController.SetActiveBrush(m_Brush)` (`GUI/BrushTypeButton.cs:107-109`).
2. `BrushController.SetActiveBrush` (`BrushController.cs:38-56`): `PointerManager.SetBrushForAllPointers` (`:39`); plays the descriptor's `m_ButtonAudio` if set (`:40-44`; none is, so only the generic button click plays, `BrushTypeButton.cs:88-89`); stores the active brush; unless the tool is Repaint or Rebrush, `SketchSurfacePanel.EnableDefaultTool()` (`:47-51`, picking a brush leaves eraser or selection and returns to painting); fires `BrushChanged` (the grid highlights the button, `GUI/BrushGrid.cs:245`).
3. `PointerManager.SetBrushForAllPointers` calls `PointerScript.SetBrush` on every active pointer (`PointerManager.cs:544-548`).
4. `PointerScript.SetBrush` (`:631-650`), when the brush differs: take the brush's size range; re-apply the last used size (`canvasScale * lastUsedSize_CS`, clamped to the new range) or set size01 0.5 the first time; `MarkBrushSizeUsed`; **destroy the preview line** (it is recreated 0.25 s later with the new brush); recompute the glow flag and preview light from the material's `_EmissionGain`; retint pointer mesh, ring, controllers and HMD; fire `OnBrushChange`; then `ResetAudio()` loads the new brush's audio layers and parameters.
5. `OnBrushChange` listeners: `BrushColorController` clamps the colour luminance and pushes it back to all pointers (`BrushColorController.cs:50-64`); `PanelFlair` swaps the swatch material for bloom brushes (`GUI/PanelFlair.cs:92-98`).
6. What the user sees and hears within about a quarter of a second: the size ring changes diameter if the clamped size changed; the pointer glows (or stops glowing); the preview line reappears drawn by the new brush with its real texture and shader; new looping audio fades in with movement; the colour picker's allowed region changes.

**Change size**

1. The brush hand's pad or stick: `SketchControlsScript.UpdateBaseInput` (`:1109-1144`) runs only while Scale is active, Activate is not held, the world is not grabbed and no gaze UI has focus. It sends `m_AdjustToolSizeScalar (0.5) * scroll` to `FreePaintTool.UpdateSize` (`:109-127`), which calls `AdjustAllPointersBrushSize01(m_AdjustSizeScalar (1.5) * amount)` (`PointerManager.cs:538-542`) and `MarkAllBrushSizeUsed`.
2. `PointerScript.BrushSize01` set: clamp to [0, 1] in sqrt space, then `_SetBrushSizeAbsolute` scales the ring, re-syncs the preview line size and sets the preview light range to `size * 30` (`:132-143`, `:656-663`, `:584-592`).
3. Feedback: haptic tick each 0.2 of size01 (up 0.08, down 0.06) on touchpad controllers (`FreePaintTool.cs:115-126`); the pad displays the ratio (`ControllerGeometry.ShowBrushSizer`, `:572-598`).
4. The size is latched into the stroke when it starts (`PointerScript.CreateNewLine`, `:704-724`).

**Change pressure**

`FreePaintTool.UpdateTool` sets `PointerManager.PointerPressure = triggerRatio` every frame (`:51-70`); painting is active while the trigger is above 0. `UpdateLineFromObject` passes it to `UpdatePosition_LS` and stores it in the control point (`PointerScript.cs:472-475`, `:680-700`). The brush smooths it (`GeometryBrush.cs:575-582`) and applies `pressureSizeRange` and `pressureOpacityRange` (`BaseBrushScript.cs:320-337`), so the ribbon thins and fades with trigger depth. The preview line uses its own synthetic pressure ramp (Section 1.3).

### A.2 Plume, end to end (code trace)

1. `StudioView.swift:103-106` shows a `Picker` of `b.name` for `model.brushes`; `:108-111` shows a linear `Slider` on `model.sizeT`.
2. `.onChange(of: model.selectedBrush)` and `.onChange(of: model.sizeT)` call `AppModel.applyPaintSettings()` (`StudioView.swift:40-42`).
3. `applyPaintSettings` (`AppModel.swift:126-132`) builds `PaintSettings(brush: b.guid, color:, size: b.sizeMin + sizeT * (b.sizeMax - b.sizeMin))` and assigns it to `session.paintSettings.value` (a lock-protected box shared with the stroke controller, `PaintSettings.swift:32-42`, `RenderSession.swift:46-49,122`).
4. Each render frame `StrokeController.updateLiveStrokes` reads the box (`StrokeController.swift:93`). On a pinch begin, `begin` resolves the descriptor (`:170`), makes the brush with `BrushFactory.make(desc, ..., sizePS: s.size, seed:, mode: .interactive)` (`:174`; `StrokeGeneration.swift:27-45` switches on `desc.geometryConfig`) and latches size and brush for that stroke.
5. The cursor is rebuilt every frame from `s.size` and `s.color` (`StrokeController.swift:155-161`).

The path is wired correctly: a different brush gives a different class, and a different size gives a different geometry. The offscreen run below shows both. What the user sees is the problem.

### A.3 Experiments

Method (no source changes; scratch path of my own):

```
cd Packages/PlumeRender
swift build --scratch-path /private/tmp/claude-501/brg-scratch --product plume-render
/private/tmp/claude-501/brg-scratch/out/Products/Debug/plume-render --paint out.png --brush <Name> --size <n>
```

(`swift build` of the product instead of `swift run`, with the same scratch path.) The synthetic hand draws one circle of radius 15 cm through the real `StrokeController` and engine. PNGs are in the session scratchpad, `.../scratchpad/brg/` (ephemeral; regenerate with the command above). Contact sheets: `sheet_defaults.png` (20 brushes at the size the Studio slider gives at its default `sizeT` 0.3) and `sheet_same_size.png` (12 brushes at 0.4).

**Size, Marker (range 0.05 to 3):**

| Size | Control points | Vertices | Observation |
|---|---|---|---|
| 0.05 | 126 | 252 | thin ring (0.5 cm) |
| 0.4 | 64 | 128 | ring, 4 cm |
| 1.5 | 26 | 54 | fat disc-like ribbon (15 cm), faceted outer edge |
| 3.0 | 14 | 30 | 30 cm ribbon fills the whole circle |

Strokes respond to size, strongly. The **cursor sphere at 1.5 and 3.0 is identical** (581 lit pixels, same bounding box), at 0.4 it is larger, at 0.05 it is a few pixels. This matches the clamp at `StrokeController.swift:158`.

**Brush, same size 0.4 (`sheet_same_size.png`):**

| Group | Brushes | Result |
|---|---|---|
| Identical tubes | Toon, Wire, Disco, Icing, ChromaticWave (601 or 592 vertices, same 8-sided tube) | Indistinguishable apart from brightness (additive brushes get alpha from brightness). |
| Identical flat ribbons | Ink, Paper, Fire (128 vertices each) | Indistinguishable solid ribbons. |
| Different geometry | Spikes (390, triangular taper), Lofted (512, square, double taper), Petal (640, pentagon with displacement), Comet (592, tapering tail) | Visibly different silhouettes: the shape modifiers work. |

**Brush at the default slider position (`sheet_defaults.png`, size = min + 0.3 * (max - min)):**

| Brush | Size (units) | Control points | Vertices | Look |
|---|---|---|---|---|
| Marker | 0.935 | 42 | 86 | 9 cm solid ribbon |
| Flat | 0.9 | 42 | 86 | same as Marker |
| Fire | 0.67 | 58 | 118 | same ribbon, brighter |
| Streamers | 0.67 | 58 | 118 | same ribbon, brighter |
| Ink, Hypercolor | 0.335, 0.37 | 64 | 130 | same ribbon |
| Light, Highlighter | 0.095, 0.167 | 126 | 252 | thin ring |
| Electricity | 0.029 | 126 | 252 | hairline ring |
| Toon, Wire | 0.164, 0.317 | 126, 69 | 1150, 637 | lit tube |
| ShinyHull, DiamondHull | 0.3 | 126 | 2076 | one solid disc (the hull of a flat circle), identical outlines |
| Smoke | 1.3 | 119 | 76 | 19 large translucent squares |
| Stars, Bubbles, Snow, Dots | 0.0975, 0.11, 0.09, 0.52 | 125, 124, 125, 123 | 452, 228, 528, 152 | tiny randomly rotated squares (no billboarding, no sprite texture) |
| Splatter, CoarseBristles | 0.22, 0.67 | 122, 26 | 488, 100 | ragged ribbon |

### A.4 Root causes (ranked) with evidence

1. **Brushes do not look different.** All 51 picker brushes depend on textures (every descriptor has a `material.textures` entry in `brushes.json`) and 36 distinct upstream shaders, but Plume has one vertex-colour shader (`Shaders/Brush.metal:1-98`; `docs/device-testing.md:12` says so). In Tilt Brush most of a brush's visible shape (ink tips, bristle edges, paper grain, glow falloff) is the alpha mask; geometry alone gives a flat ribbon. 23 of the 51 brushes (13 StretchUV and 10 DistanceUV) are flat ribbons of one geometry; 11 are tubes, 7 of them the same plain 8-sided tube. The sheet shows Ink, Paper, Fire, Marker, Flat, Streamers as one object. Switching among them appears to "do nothing". This is the renderer analysts' area; here it is the dominant reason.
2. **The cursor ignores the brush and (mostly) the size.** `CursorMesh.sphere` is used for every brush; its radius is clamped to 4 to 30 mm (`StrokeController.swift:158`), so it follows the slider only between sizes 0.08 and 0.6. Median brush: 50 percent of the slider travel; Smoke, Electricity, Embers: 0 percent. Marker at its default is a 9.4 cm ribbon with a 6 cm sphere (clamped) that looks like a different, smaller brush. Upstream draws a ring of diameter equal to size plus a real-brush preview line (BRG-07/09), and users read both.
3. **No preview line** (BRG-09). The upstream feedback that "this brush now looks like X" does not exist.
4. **Size mapping is linear and jumps on brush change** (BRG-03/04): changing brush rescales the width by the ratio of ranges (Marker to Light is 10x thinner), the thin end of the slider is cramped, and there is no numeric or visual readout. The user sees "the size changed" when they only changed the brush, and a slider that is hard to land on a useful value.
5. **Control surface**: size and brush changes exist only in a SwiftUI window (`StudioView.swift`), reached by gaze-pinch while the same pinch also paints (`StrokeController.swift:228-238` guards only by hand height). Not verified on device. Picker shows 51 durable names without icons, alphabetically (BRG-15/16/17).
6. **Not a cause** (checked): the settings box is shared and read every frame; `BrushFactory.make` dispatches by `desc.geometryConfig`; `resolveForLoad` does not alter a visible brush (the picker excludes superseded brushes); brush changes during a stroke take effect at the next stroke, as upstream.

### A.5 Every meaning of "brush shape" and what Plume does

| Meaning | Upstream | Plume today |
|---|---|---|
| Cursor or pointer shape | Pointer cone mesh plus a size ring plus colour/glow tint (`Pointer_Main.prefab`) | Same grey/colour sphere for every brush, radius clamped 4 to 30 mm (`CursorMesh.swift`, `StrokeController.swift:155-161`) |
| Live preview of the brush | Preview line drawn by the real brush (`PointerScript.cs:343-431`) | None |
| Stroke cross-section | Per class: flat ribbon, 8-gon tube, square/triangle/pentagon tubes with taper, petal, comet; hull blobs; scattered quads (Section 1.6) | Geometry correct and visible for tubes with modifiers; ribbons identical without textures |
| Stroke texture / alpha mask | Brush material and shader | Missing (single shader) |
| Size range semantics | Per-brush `m_BrushSizeRange`, sqrt slider, absolute size carried across brushes (Section 1.2) | Per-brush range, linear slider, normalised carry (BRG-03/04) |
| Pressure response | Trigger depth changes width and opacity per brush | Constant 1 (BRG-19) |
| Straight-edge shape (Line, Circle, Sphere) | `StraightEdgeGuideScript.Shape`, circle gesture | Absent (BRG-39 to 45) |
| Symmetry "shape" (mirror plane, 4-way) | Appendix B.1 | Absent |
| Pointer angle (how the brush is held) | 25 degrees plus 180 degree flip, user slider | Absent (BRG-29/30) |

---

## Appendix B. Symmetry modes and brush parameters

### B.1 Symmetry and mirror modes

| Mode | Upstream behaviour | Pointers | Transform for pointer `child` | Plume status |
|---|---|---|---|---|
| `None` | Default; widget hidden | 1 (`PointerManager.cs:574`) | identity | Done (single pointer, `StrokeController.swift:34-258`) |
| `SinglePlane` ("Mirror", `GlobalCommands.SymmetryPlane`, toggle with console message "Mirror Enabled") | Mirror plane through the widget; widget default at (0, 15, 0) with identity rotation, plane normal = widget X; when no widget is used (non-VR) it is pinned to the origin with identity rotation (`PointerManager.cs:378-389`) | 2 (`:575`) | `plane.ReflectPoseKeepHandedness(xfMain)` (`:630`) | Missing (BRG-32) |
| `FourAroundY` ("Symmetry", `GlobalCommands.SymmetryFour`, plus a haptic tick) | Rotations about the widget's Y axis by `360 * child / 4`; non-VR widget pinned to the sketch surface panel | 4 (`:576`) | `aboutY * xfMain` with `aboutY = widget * R_y(angle) * widget^-1` (`:633-643`, `:674-692`) | Missing (BRG-33) |
| `DebugMultiple` | 3 pointers offset by `(2, 0, 2) * child`; only via an experimental key | 3 (`:578`) | `T(offset * child) * xfMain` (`:645-649`) | Not applicable (Section 3) |
| Summon mirror (`GlobalCommands.SummonMirror`) | Brings the widget in front of the brush controller (`BringToUser`: 1.25 units along head-to-controller plus 2 up) | n/a | `SymmetryWidget.cs:351-366` | Missing (BRG-34) |
| Reset to home | Snaps the widget back to its scene-space home | n/a | `SymmetryWidget.cs:342-349` | Missing (BRG-34) |
| Widget interaction | Grab to move, spin freely (`m_AngVelDampThreshold` 600), auto-level top toward room up (speed 0.2), snap to 15 degree steps with a 1 degree sticky pad, snap to the XZ plane at 67.5 degrees with sticky 25, guide beams 3 m (30 units) long, mirror sound on show | n/a | `SymmetryWidget.cs:121-290`, `Main.unity:10481-10526` | Missing (BRG-34) |
| Persistence | Widget pose (`Mirror.Transform`) saved in metadata; mode not saved | n/a | `SaveLoadScript.cs:627-629`, `SketchSnapshot.cs:98` | Partial (BRG-35) |

### B.2 Parameters upstream exposes to the user

| Parameter | How the user changes it upstream | Range, default, constants | Plume status |
|---|---|---|---|
| Brush | Brush panel buttons (paged grid, descriptions and icons; audio-reactive and experimental badges) | 48 brushes; default Light | Partial: menu of 51 durable names (BRG-15/16/17) |
| Size | Pad or stick scroll on the brush hand; dropper sets exact size | per-brush range, sqrt scale, default 0.5, scalars 0.5 x 1.5, haptic step 0.2 | Partial: window slider, linear (BRG-03/06) |
| Pressure | Trigger depth | 0 to 1, starts at > 0; Steam activation range | Missing (BRG-19) |
| Pressure to size | Per-brush `m_PressureSizeRange.x` (0 to 1; 0.1 default) | e.g. Ink 0.2, Marker 0.1, Highlighter 0, Flat 1 | Done in brushes, untriggered |
| Pressure to opacity | Per-brush `m_PressureOpacityRange` | Light 0.5 to 1, Streamers 0.4 to 1, WigglyGraphite 0.01 to 1, others 1 | Done in brushes, untriggered |
| Colour | Colour picker; clamped per brush (luminance min 0.04, saturation max 0.98 for some) | default (0.2, 0.2, 0.9) | Partial: 9 swatches plus system picker, no clamp (BRG-12) |
| Opacity | Not user-exposed: `m_Opacity` constant per brush (1 for every stroke brush) | 1 | Done (descriptor) |
| Size variance, spray rate, rotation and position variance, particle rate and speed | Not user-exposed; per-brush constants | e.g. Splatter variance 0.5, rate 3 | Done (descriptor, ported classes) |
| Symmetry mode | Tools panel toggles (Mirror, Symmetry), keyboard shortcut in experimental builds | None, SinglePlane, FourAroundY | Missing (B.1) |
| Mirror widget pose | Grab, snap, home, summon | see B.1 | Missing |
| Straight edge | Tools toggle; shape by circle gesture (Experimental panel: shape buttons); snap by pad click; meter toggle | Line, Circle, Sphere | Missing (BRG-39 to 45) |
| Pointer angle | Settings slider | 0 to 90, default 25 (zero for the Logitech pen) | Missing (BRG-30) |
| Stroke simplification | Settings: quality level, auto-simplify toggle, simplification slider | level 0 on PC; user cap 10; loading cap 150; target 500k control points | Missing (BRG-48/49) |
| Audio-reactive mode | Global visualiser toggle (22 of 51 Plume picker brushes are audio reactive) | on or off | Other analyst |
| Brush audio | Per-brush loops; global audio volume and mute | 69 of 85 descriptors | Missing (BRG-11) |
| Size indicator and preview line | Always on while painting is allowed; suppressed during UI, intro, grabs | | Missing (BRG-07/09) |
| Painting hand | Swap controllers | | Partial: segmented control (`StudioView.swift:132-136`) |

---

## Appendix C. Per-geometry-class comparison

"Fidelity" is by reading both sources side by side; no Unity output was available to diff (BRG-80).

| Upstream class | Plume port | Fidelity notes | Missing features |
|---|---|---|---|
| `BaseBrushScript` | `StrokeKit/BaseBrush.swift` | Same pressure, opacity, size, hash, frame and tangent helpers. Seed is passed in rather than drawn at init (`BaseBrush.swift:64-79`). `sketchTime` closure replaces `App.CurrentSketchTime`. | `Create`, `SetPreviewProperties`, `HideBrush`, `CloneAsUndoObject`, `DebugGetGeometry`, `FinalizeSolitaryBrush`, undo clone (BRG-78). |
| `GeometryBrush` | `StrokeKit/GeometryBrush.swift` | Knot struct, smoothing kernel, spawn rule, double-sided helpers, vertex limits (9000 soft, `0xfffe` hard) identical. `ushort` index fields widened to `Int`. | `FinalizeSolitaryBrush`, `DebugGetGeometry`. |
| `QuadStripBrush` | `Brushes/QuadStripBrush.swift` | Leading-quad logic, `FuseQuads` with slerped normals, break and shrink rules, `GetNumUsedVerts` edge cases and the single-sided weld match (Unity `Vector3 ==` semantics reproduced, `unityVector3Equals`). | None known. |
| `QuadStripBrushStretchUV` | `Brushes/QuadStripBrushStretchUV.swift` | Lazy UV request union, stale quad lengths reproduced on purpose, Hypercolor width in `uv0.z`. | None known. |
| `QuadStripBrushDistanceUV` | `Brushes/QuadStripBrushDistanceUV.swift` | Distance fade (alpha ramp 0.025 m), lazy tangent flush, `-6` early-out offset quirk reproduced. | None known. |
| `QuadStripUnitizedUVBrush` | `Brushes/QuadStripUnitizedUVBrush.swift` | Same. | Experimental; not in picker. |
| `FlatGeometryBrush` | `Brushes/FlatGeometryBrush.swift` | M11 and non-M11 paths, (0.3, 0.4, 0.3) kernel, trim of short strokes after a break, `uv1` offset. | `FinalizeSolitaryBrush`. Per-pass UV snapshot (`:428`) is O(n) per frame. |
| `TubeBrush` | `Brushes/TubeBrush.swift` | All five modifiers, caps, hard and soft edges, `LoftedProfile` including the 0.185 fudge, radius in `uv0.z`, "ring overwrite" and cap-aspect-0 quirks documented. Tube parameters come from the descriptor (`GeometryConfig.Tube`). | None known. `TubeBrush(bCanBatch:)` constructor variant (used by `BubbleWandBrush`) not needed yet. |
| `SprayBrush` | `Brushes/SprayBrush.swift` | Salts, `(int)` and `(ushort)` conversion semantics, 500 quads per knot, preview decay. | Decay needs a driver (BRG-09); proxy redraw (BRG-45). |
| `MidpointPlusLifetimeSprayBrush` | `Brushes/MidpointPlusLifetimeSprayBrush.swift` | Same structure; birth time through `BirthTimeClock`. | Renderer must consume `uv1.w`. |
| `GeniusParticlesBrush` | `Brushes/GeniusParticlesBrush.swift` | Particle spacing along arc length, hanging particle and finalize removal, single-click pressure 0.8, salts, atlas selection. One deliberate extension: `uv1.w` carries the corner index because Metal lacks a vertex id per quad (header lines 10-18). | Billboard shader (renderer); decay driver; proxy redraw. |
| `HullBrush` | `Brushes/HullBrush.swift` + `ConvexHull3.swift` | Same knot conversions, track-interior optimisation, faceted and smooth geometry, platform limits. Hull algorithm replaced (own Quickhull). | Exact MIConvexHull degeneracy behaviour; simplify modes are nondeterministic upstream and unused by shipping brushes. |
| `ConcaveHullBrush` | `Brushes/ConcaveHullBrush.swift` | Ported. | Experimental. |
| `MasterBrush` | `Brushes/MasterBrush.swift` | 1000-quad scratch strip. | Pooling (not needed). |
| `GeometryPool` | `StrokeKit/GeometryPool.swift` | Struct of arrays. | Pool allocation, `CopyToMesh`, batching (renderer's `GPUBatchStore`). |
| `Slice`, `ThickGeometry`, `Square`, `Tetra`, `Printable`, `Square3DPrint`, `BubbleWand` | none | n/a | All missing (BRG-66 to 72); experimental only. |
| `ParentBrush`, `PlaitBrush`, `CandyCane`, `HolidayTree`, `SnowflakeBrush` | none | n/a | Missing (BRG-71). |
| `BlocksBrushScript`, `EnvironmentBrushScript`, `PbrBrushScript` | `GeometryConfig.unsupported` | n/a | By design (Section 3). |

---

## Appendix D. Evidence and verification notes

- Offscreen renders and the contact sheets were produced with the CLI described in A.3; counts of vertices and control points are the CLI's own output.
- Facts about brush counts and ranges come from `Packages/PlumeCore/Sources/BrushKit/Resources/brushes.json` (85 descriptors; 51 pass `isUserVisible`), `Assets/Manifest.asset` (48 GUI brushes), `Assets/Manifest_Experimental.asset` (53), and the descriptor assets under `Assets/Resources/Brushes` and `Assets/Resources/X/Brushes`.
- Not verified: anything on the headset (gaze-pinch conflicts, additive visibility in passthrough), anything requiring a Unity build (bit-exact geometry, audio levels), and the exact default pose of the symmetry widget in scene space (read from `Main.unity:10435-10450` as a local position (0, 15, 0), parent not traced).
- Time-boxed checks of the geometry ports compared each Plume file with its C# counterpart line by line for `BaseBrush`, `GeometryBrush`, `QuadStripBrush` (+ Stretch, Distance, Unitized), `FlatGeometryBrush`, `TubeBrush` and `SprayBrush`; `GeniusParticlesBrush`, `MidpointPlusLifetimeSprayBrush` and `HullBrush` were compared for structure, constants and documented quirks, not every line; `ConcaveHullBrush` only by header.
