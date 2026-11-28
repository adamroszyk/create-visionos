# Gap analysis 06: Tools, input and the interaction controller (prefix `TIN`)

| | |
|---|---|
| Area | Everything the user does with hands, a stylus or controllers, apart from UI panels: tools, `SketchControlsScript`, the input abstraction, selection, bindings |
| Upstream | Google Tilt Brush pinned at c5fb867, at `../TiltBrush`. Paths below are relative to `Assets/Scripts/` unless they start with `Assets/` or name a root file (`actions.json`, `bindings_*.json`, `binding_*.json`) |
| Plume | `<local checkout>`. Paths are relative to that root |
| Method | Read the C# source, the binding JSON, and the serialized values inside `Assets/Scenes/Main.unity` and `Assets/Prefabs/**` (YAML text). No device was available, so nothing here about Vision Pro, Muse or PS VR2 behaviour is verified on hardware |
| Not verified | Muse and PS VR2 facts come from `docs/research/05-platform-research.md` section 3.2, which cites Apple pages and press; I did not open those sources. Where I say "per research/05" it is that document's claim |
| Dependencies | Panels, the wand panel ring, gaze panels, popups and the controller console belong to the UI analyst. Widgets (`GrabWidget`, stencils, images) belong to the widgets analyst. Brush geometry and undo commands belong to the brush and model analysts. I note the touch points and move on |

## 1. Upstream scope

### 1.0 Where Plume stands (summary)

Plume has exactly one interaction: dominant-hand index/thumb pinch paints with the selected brush, colour and size
(`Packages/PlumeRender/Sources/PlumeRender/Paint/StrokeController.swift`). Everything else in this area is either
logic that exists in `PlumeCore` but is called by nothing (`InputFrame`, `HandGestureState` with the fist and
middle-pinch detectors, `WorldGrabController`, `HandBrushEstimator.preRoll`) or absent.

- **No tool concept.** There is no `Tool`, no eraser, no selection, no dropper, no repaint, no straight edge, no mirror, no stencils, no teleport, no camera tools. `PaletteAction.swift:10-13` declares a `ToolKind` enum (paint, erase, select, ...) that nothing implements.
- **No in-scene control of anything.** Undo, redo, brush, colour and size are only reachable in the SwiftUI Studio window (`App/Plume/StudioView.swift:97-148`).
- **The world cannot be moved, rotated or scaled.** `TwoHandTransform.swift` is a tested, faithful port of `MathUtils.TwoPointObjectTransformation`, but nothing calls it and the engine has no command to change the scene pose after placement (`Packages/PlumeRender/Sources/PlumeRender/Core/RenderEngine.swift:23-38,256-286`).
- **The pointer orientation is not Tilt Brush's.** Upstream rotates the pointer by the 25 degree pointer angle and a 180 degree yaw flip; Plume feeds the raw hand rotation (TIN-06).
- **Pressure is a constant 1** (`StrokeController.swift:192,194`), the brush-size mapping is linear where upstream is square-root (`App/Plume/AppModel.swift:128`), and control-point timestamps are relative to the stroke start where upstream stores sketch time (`StrokeController.swift:194-195`).
- **A pinch that clicks the Studio window can also paint, and (system behaviour, unverified on device) a painting pinch can click the window.** ADR 0007's "a UI pinch never paints" rule is not implemented: no `onSpatialEvent`, no `TrackingAreaID` consumer. The only protection is a geometric "hand raised in front" heuristic (`StrokeController.swift:228-238`).
- **Upstream has no bare-hand support at all.** `Input/OculusHandTrackingManager.cs` tracks controllers only. Every hand gesture in Plume (pinch, fist, two-fist grab, middle-pinch) is a new design, so "parity" for hands means "the same functions", not "the same gestures".

### 1.1 File map

| File | Lines | Role |
|---|---|---|
| `SketchControlsScript.cs` | 4,416 | Central controller: per-frame order, undo/redo, tool-size input, widget grab, world grab and reset, gaze panels, mono input states, `IssueGlobalCommand` |
| `InputManager.cs` | 957 | `SketchCommands` enum, command-to-device routing, controller swap gesture, haptics API, pointer attach angle, mono keyboard map |
| `Input/ControllerInfo.cs` | 373 | Abstract per-controller class: which `VrInput` each `SketchCommand` means, hold timers |
| `Input/OculusControllerInfo.cs`, `SteamControllerInfo.cs`, `GvrControllerInfo.cs`, `NonVrControllerInfo.cs` | 248, 327, 233, 72 | Per-SDK implementations of the abstract class |
| `Input/VrControllers.cs`, `VrSdk.cs` | 132, 1,019 | Activation ranges, haptic scales, stick-versus-pad rules, controller prefab selection, DoF |
| `Input/DetectLogitechVrPen.cs` | 91 | Detects the Logitech VR Ink by the OpenVR property string `logitech_stylus` |
| `Input/ControllerGeometry.cs`, `ControllerGrabVisuals.cs`, `ControllerConsoleScript.cs`, `ControllerMaterialCatalog.cs`, `AnimateOculusTouchSteam.cs` | 995, 365, 387, 197, 72 | Controller meshes, button hint visuals, grab-line and "animal ruler" visuals, wrist console. UI/visual, noted only |
| `Tools/*.cs` | 20 tool and base-class files, about 6,400 lines | The tools (section 1.4) |
| `GUI/SketchSurfacePanel.cs` | 410 | Owns the tool array, tool switching, `CheckForToolSelection` |
| `GUI/PinCushion.cs`, `PinCushionItem.cs` | 242 | Hold-to-open radial tool chooser |
| `SelectionManager.cs`, `ClipboardManager.cs` | 784, 63 | Selection state, group grab, duplicate, invert, flip, group |
| `PointerManager.cs` (996), `PointerScript.cs` (985) | | Stroke line state machine, symmetry, straight edge, pressure, brush size (touch point with the brush analyst) |
| `StraightEdgeGuideScript.cs`, `CircleGesture.cs`, `ParametricStrokeCreator.cs` | 199, 92, 381 | Straight-edge guide, snap, shape-cycling gesture, Line/Circle/Sphere creators |
| `WidgetManager.cs` (1,226) | | `MagnetizeToStencils` (`:681-773`), widget lists used by grab |
| Root JSON: `actions.json`, `bindings_oculus_touch.json`, `bindings_vive_controller.json`, `bindings_knuckles.json`, `bindings_holographic_controller.json`, `bindings_vive_cosmos_controller.json`, `binding_logitech_stylus.json`, `binding_rift.json`, `binding_vive.json`, `binding_vive_pro.json`, `binding_holographic_hmd.json`, `binding_vive_tracker_camera.json`, `steam_controller_bindings.vdf` | | SteamVR input actions and per-device default bindings (section 1.6) |

### 1.2 Per-frame control flow (`SketchControlsScript.UpdateControls`, `:873-976`)

1. Clear `m_UpdatedToolThisFrame` (`:875`). Bail out while SteamVR is still identifying the controllers (`:878-883`).
2. Mouse delta (`:886-888`).
3. `UpdateGazeObjectsAnimationState` (`:890`, `:1094-1107`): wand panels are visible only if the wand is tracked, the active tool does not return `HidePanels()`, and the app is not loading.
4. `UpdateCurrentGazeRay` (`:891`, `:1068-1092`): head ray, and in 6-DoF a controller ray from the brush controller attach point (`m_GazeControllerRay`) plus a copy pulled back 0.5 units (`m_GazeControllerRayActivePanel`) so a panel that already has focus is easier to keep.
5. `PanelManager.UpdatePanels` (`:893`).
6. `UpdateBaseInput` (`:899`, `:1109-1144`): wand panel rotation (`PanelManager.UpdateWandOrientationControls`, `GUI/PanelManager.cs:763-812`), **tool-size input**, controller-swap check.
7. `UpdatePinCushionVisibility` (`:901`, `:1031-1054`).
8. If the main pointer is not busy drawing a straight-edge proxy (`!IsMainPointerProcessingLine()`, `:904`):
   1. `UpdateGrab` (`:907`): widget grab then world grab (section 1.5).
   2. `RefreshCurrentGazeObject` (`:910`): which panel the brush controller is pointing at.
   3. If no widget is held and the brush hand is not grabbing the world (`:913-917`):
      - pointing at a panel (and the world is not being grabbed): `UpdateActiveGazeObject`, plus `UpdateStandardInput` so undo/redo work while pointing at a panel (`:918-923`);
      - otherwise: run the current input state (`Standard`, or one of the mono-only states), keep the pointer on the sketch surface if the tool wants it (`:943-950`), set `AllowDrawing` from the state (`:952`), **`UpdateCurrentTool`** (`:953`), allow the pointer preview line only for the paint tools and only when no pin cushion, straight-edge proxy or controller swap is active (`:955-960`).
9. `UpdateWorldTransformReset` (`:971`).
10. `PointerManager.UpdateLine` (`:974`): the stroke state machine reads whatever the tools decided this frame.

Variants for other app states: `UpdateControlsForLoading` (`:989`, tools allowed only if `AvailableDuringLoading()`), `UpdateControlsForReset` (`:1003`), `UpdateControlsForUploading` (`:1012`), `UpdateControlsForMemoryExceeded` (`:1019`), `UpdateControlsPostIntro` (`:978`).

`LateUpdateTool` runs after controller poses are applied: `SketchSurfacePanel.OnNewPoses` (`GUI/SketchSurfacePanel.cs:339-343`) calls it only on frames where `UpdateTool` ran. FreePaint re-positions the pointer there (`Tools/FreePaintTool.cs:72-77`) to avoid one frame of controller lag.

### 1.3 Tool framework

- **Base class** `Tools/BaseTool.cs:19-227`. `ToolType` enum (`:20-46`): SketchSurface, Selection, ColorPicker, BrushPicker, BrushAndColorPicker, SketchOrigin, AutoGif, CanvasTool, TransformTool, StampTool, FreePaintTool, EraserTool, ScreenshotTool, DropperTool, SaveIconTool, ThreeDofViewingTool, MultiCamTool, TeleportTool, RepaintTool, RecolorTool, RebrushTool, SelectionTool, PinTool, EmptyTool, CameraPathTool.
  - Hooks: `EnableTool` (`:105-122`), `UpdateTool` (`:128-137`: clears `m_EatInput` when Activate is released; Esc sets `m_RequestExit`), `LateUpdateTool` (`:126`), `UpdateSize` (`:150`), `HideTool` (`:93`), `ShouldShowPointer` (`:71`).
  - Capability flags the controller consults: `AllowsWidgetManipulation` (`:187`), `CanAdjustSize` (`:192`), `InputBlocked` (`:197`, disables gaze and widget interaction), `AllowWorldTransformation` (`:201`), `AvailableDuringLoading` (`:206`), `HidePanels` (`:211`), `BlockPinCushion` (`:216`), `AllowDefaultToolToggle` (`:221`, default: no stroke in progress), `ButtonHoldDuration` (`:53`, default 1.0 s).
- **Switching** `GUI/SketchSurfacePanel.cs:171-198`: `EnableSpecificTool` disables the old tool, enables the new, fires `ToolChanged`; `EnableDefaultTool` goes to FreePaint in 6-DoF (`:55-60`, `SketchControlsScript.cs:781-788`). A tool that sets `m_RequestExit` is replaced by the default tool and the default tool eats input (`:320-335`).
- **Who activates a tool:** `ToolButton`/`LongPressToolButton` on panels (`GUI/ToolButton.cs:53`), the pin cushion (`GUI/PinCushion.cs:133-137`), the brush-hand app button in basic mode (`SketchControlsScript.cs:1299-1308`), `SelectionManager` (forces SelectionTool whenever strokes or widgets are selected, including by undo or redo, `SelectionManager.cs:529,576`), `SelectAll` (`SketchControlsScript.cs:3982-3985`), camera paths (`CameraPathCaptureRig.cs:100,130`).
- **Pad swipe tool cycling is disabled in 6-DoF.** `CheckForToolSelection` returns immediately when in free-paint mode (`SketchSurfacePanel.cs:252`); it only works for the mono sketch-surface mode.
- **Which tools are reachable from UI** (scan of every `ToolButton` in `Assets/Prefabs/**`): `ToolsPanel` (the basic panel): Eraser, MultiCam, Teleport. `AdvancedToolsPanel`: Recolor, Teleport, Selection, MultiCam, Dropper, Eraser. `LabsPanel`: Pin, MultiCam. `ExperimentalPanel`: Rebrush. **`RepaintTool` (type 18, recolour plus rebrush) has no panel button.** The basic `ToolsPanel` also holds Undo, Redo, Mirror (`SymmetryPlane`) and Straight Edge buttons (decoded from the `m_Command` indices in the prefab against the `GlobalCommands` enum at `SketchControlsScript.cs:39-141`; two further indices decoded to unrelated commands and are ignored). So Eraser, Undo/Redo, Mirror and Straight Edge are on the screen a new user sees.
- **Stroke-intersection tools** share `Tools/BaseStrokeIntersectionTool.cs`: a sphere at the tool attach point is tested against every stroke subset in the active canvas. GPU intersection is on in the shipped scene (`Config.cs:237`, `Assets/Scenes/Main.unity` `m_GpuIntersectionEnabled: 1`): a request is issued, the result arrives frames later and is consumed over several frames (`BaseStrokeIntersectionTool.cs:157-249`), with a CPU triangle walk (time-sliced to `m_TimeSliceInMS`, 0.5 ms in the prefab) as the fallback (`:252-440`). After a hit the tool resets or stops the time slice according to `IntersectionResetBehavior` (`:22-26,131-143`).

### 1.4 Tool inventory (deliverable 1)

Serialized values are read from `Assets/Scenes/Main.unity`. Units are Tilt Brush units (1 unit = 10 cm, `App.cs:42`). "Hot" means the tool is acting this frame.

| Tool (ToolType, class) | How it is activated | What it does, step by step | Key constants | Plume status |
|---|---|---|---|---|
| **FreePaint** (10, `Tools/FreePaintTool.cs`) | Default tool in 6-DoF. Returned to by the app button (basic mode), by any tool's `m_RequestExit`, and by pin cushion centre | 1. While `m_EatInput`, wait for trigger ratio 0 (`:54-59`). 2. Esc requests exit (`:60-63`). 3. Position the pointer at the controller attach point, rotated by `Euler(0,180,0)` (`:50,97-107`), after stencil magnetization. 4. `paintingActive = !eat && !hidden && triggerRatio > 0`; `PointerManager.EnableLine` (`:67-68`). 5. `PointerPressure = triggerRatio` (`:69`). 6. Thumbstick/pad changes brush size (`:109-127`). | Size scalar 1.5 (`m_AdjustSizeScalar`), size-haptic interval 0.2 (up 0.08 s, down 0.06 s) | **Partial**: pinch paints (`StrokeController.swift:122-139`); no pressure, no orientation adjust, no stencils, no eat/hide/claim rules |
| **Eraser** (11, `EraserTool.cs` on `StrokeModificationTool.cs`) | `ToolButton` on basic panel, pin cushion sector 145-240 degrees, advanced panel | 1. On enable: eat input, reset detection (`StrokeModificationTool.cs:78-89`). 2. Orb sits at attach point + forward 0.05 and spins up while hot (`EraserTool.cs:34-63`). 3. Hot = `!eat && !hidden && Activate` (`StrokeModificationTool.cs:51-56`). 4. Each frame while hot: sphere-vs-stroke detection on the active canvas and the selection canvas (`:182-207`, `:120-122`). 5. Each hit stroke: `MemorizeDeleteSelection` (undoable), random hit sound at most every 0.1 s, 0.05 s haptic (`EraserTool.cs:65-86`). 6. Widgets are never erased (`:69-71`). 7. Size: thumbstick clamps size01 +/- amount, haptic detents (`:209-225`). While hot the tool blocks widget grabbing (`:249-251`). | Size range 0.1-0.3 (default 0.2 = 2 cm), forward offset 0.05, max spin 500, accel 40000, decay 2500, audio attack 4, volume max 1, hit-sound min gap 0.1 s, time slice 0.5 ms | **Missing** |
| **Recolor** (19, `RepaintTool.cs`, recolor=1, rebrush=0) | Advanced panel button | Same orb mechanics as the eraser; each hit stroke is repainted with the current pointer colour if different (`RepaintTool.cs:111-124`); orb tinted with the pointer colour (`:40-44`) | Size 0.05-0.3, forward 0.05, max spin 700 | **Missing** (`RepaintStrokeCommand` exists, `Packages/PlumeCore/Sources/SketchModel/Commands.swift:232-257`, no tool, no geometry regeneration on edit) |
| **Rebrush** (20, same class, recolor=0, rebrush=1) | `ExperimentalPanel` only | As Recolor but swaps the brush | Size 0.1-0.3, offset 0, no spin | **Missing** |
| **Repaint** (18, same class, both flags) | No panel button | As above, both colour and brush | Size 0.1-0.3, offset 0 | **Missing** |
| **Dropper** (13, `DropperTool.cs`) | Advanced panel, pin cushion sector 90-145 degrees | 1. Enter: eat input; dropper cone follows attach point + forward 0.22 (`:219-224`). 2. First test the nearest reference image under the tip (collision depth 0.1): pixel colour, preview; Activate down copies colour and exits (`:138-170`). 3. Otherwise sphere test (radius 0.1) against strokes; `HandleIntersection` records the stroke's colour, size, brush and shows its description (`:226-230`). 4. Activate down: set brush for all pointers, then explicit size (`SizeInRoomSpace`), then colour, play pick sound, exit to FreePaint (`:173-194`). | Select radius 0.1, enter speed 16, image collision depth 0.1 | **Missing** |
| **Selection** (21, `SelectionTool.cs` on `ToggleStrokeModificationTool.cs`) | Advanced panel, pin cushion sector 300-395 degrees, automatically on undo of a selection | 1. Orb at attach + forward 0.1 sweeps strokes **and widgets** into the selection canvas while hot (`SelectionTool.cs:140-208`); each toggle is one `SelectCommand`. 2. Pad click (`ToggleSelection`) while not hot, only if there is a selection or deselect mode is on, toggles select/deselect mode with a 0.2 s shrink-swap animation (`:105-116`, `ToggleStrokeModificationTool.cs:117-141`). 3. Double-tap of the trigger within 0.4 s ends the selection (`:223-240`). 4. Pad hold >= 0.15 s while the brush touches the selection widget runs Duplicate (`:89-98`). 5. Leaving the tool ends the selection (`:40-55`). 6. Deselect mode hides the main canvas so only selected strokes are visible (`SelectionManager.cs:178-196`). | Size 0.1-0.38, forward 0.1, duplicate hold 0.15, double-tap 0.4, spin 700 | **Missing** |
| **Pin** (22, `PinTool.cs`) | Labs panel, pin cushion sector 240-300 degrees ("Model Pin") | Orb pins or unpins widgets it touches (`PinWidgetCommand`); pad click toggles pin/unpin mode; auto-flips mode when nothing is left to pin (`:72-85`); highlights candidates (`:115-117`) | Size 0.1-0.5, forward 0.1, spin 500, no double-tap | **Missing** |
| **Teleport** (17, `TeleportTool.cs`) | Basic, advanced and mobile tool panels | 1. Aim parabola from the brush attach point (speed 5, gravity -1, 30 points, max Y 0.7, 25% damping) (`:203-280`). 2. Valid only if the aim is below the max Y and the angle change is under 60 degrees (`:258-264`). 3. Show bounds mesh and a place icon after a 0.2 s delay (`Update :381-417`). 4. Trigger down (`Teleport` command, `:367-374`) starts a black fade (speed 4); at full black the scene pose is translated by the negative displacement and clamped (`:336-356`). 5. Blocked while grabbing the world or showing the pin cushion (`:109-119`). | Fade speed 4, bounds enter delay 0.2, enter speed 8 | **Missing** (spec: P2, `.full` immersion only) |
| **MultiCam** (16, `MultiCamTool.cs`, 1,908 lines) | Basic, advanced and labs panels, `CameraOptions` command | Camera on the brush hand with four styles (`MultiCamCaptureRig.cs:20-26`): Snapshot (1920x1080), AutoGif (350x350 orbiting frames), TimeGif (500x500, 5 s, 10 fps), Video. Swipe on the pad to change style (`:864-908`); Activate captures (`:653-703`); video states Ready/Capturing/Processing/ReadyToShare/Previewing with pad-hold for share (confirm/cancel), TimeGif pad-hold trashes (`:708-760`) | See file | **Missing** (P2) |
| **SaveIcon** (14, `SaveIconTool.cs`) | `SaveGallery` global command | Positions a camera rig on the brush hand to frame the sketch thumbnail; Activate renders the save-icon texture at 2x supersampling, issues the `SaveNew` global command and exits; menu context click cancels (`:214-236`) | `m_superSampling` 2 | **Missing** |
| **CameraPath** (24, `CameraPathTool.cs`) | Camera path panel buttons | Place/extend/remove position, rotation, speed and FOV knots on a path widget; knots snap to the path; holding input after placing adjusts the knot with the controller (`:96-265`); menu click cancels path recording (`:101-104`) | | **Missing** (P2) |
| **EmptyTool** (23, plain `BaseTool`) | `AppState.MemoryExceeded` (`App.cs:1268`) | Does nothing; stops painting while the memory-exceeded warning is up | | **Missing** (belongs with the complexity-limit work, TIN-18) |
| **SketchOrigin** (5, `SketchOriginTool.cs`) | `SketchOrigin` command | Move the sketch origin used by reset; Activate exits | | N/A (replaced by room anchoring, section 3) |
| **SketchSurface, ColorPicker, BrushPicker, BrushAndColorPicker** (0, 2, 3, 4) | Mono/2-DoF only | Draw on a plane with the mouse; pick colour/brush by hovering | | N/A (section 3) |

The scene instantiates 18 tool components (scan of every `BaseTool` subclass in `Assets/Scenes/Main.unity`): FreePaint, Eraser, Recolor, Repaint, Rebrush, Dropper, Selection, Pin, Teleport, MultiCam, SaveIcon, CameraPath, SketchOrigin, EmptyTool and the four mono tools. `ToolType` also lists AutoGif, CanvasTool, TransformTool, StampTool, ScreenshotTool and ThreeDofViewingTool, but no component of those types exists, so they are dead enum values and not features.

### 1.5 Gesture and mode state-machine map (deliverable 2)

#### 1.5.1 Frame order

```
UpdateControls (SketchControlsScript.cs:873)
  UpdateBaseInput:  wand-panel rotate | tool size (Scale cmd) | controller swap gesture
  UpdatePinCushion: hold brush app button -> radial chooser (advanced mode, 6-DoF)
  if !MainPointerProcessingLine:
     UpdateGrab ------------- widget grab state machine (None -> OneHand -> TwoHands)
        |                      if no widget held and tutorial inactive: UpdateGrab_World
     RefreshCurrentGazeObject  panel under the brush ray (UI)
     if no widget held and brush hand not grabbing world:
        panel focused? -> UpdateActiveGazeObject (+ UpdateStandardInput: undo/redo)
        else           -> input state (Standard | mono-only states) -> tool.UpdateTool
  UpdateWorldTransformReset -- fade state machine
  PointerManager.UpdateLine -- stroke state machine consumes EnableLine / pressure
```

#### 1.5.2 State machines

**Widget grab** (`m_GrabWidgetState`, `SketchControlsScript.cs:215-219`, driven by `UpdateGrab` `:1421-1478`):

```
None --(hand grip pressed, near a valid widget, not painting, not eaten)--> OneHand      [UpdateGrab_NoneToOne :1859]
OneHand --(grip released or app stops allowing grabbing)--> None                          [UpdateGrab_ToNone :1915; velocities from 0.1 s hold history :1594-1600]
OneHand --(other hand grips; widget allows two-hand grab; not pinned)--> TwoHands          [:1656-1681]
OneHand --(widget pinned and other hand grips)--> None, world grab takes over             [:1682-1687]
TwoHands --(wand grip released)--> OneHand(brush) if started inside or still near, else None + eat brush grip   [:1702-1717]
TwoHands --(brush grip released)--> OneHand(wand) if started inside or near, else None + eat wand grip          [:1718-1728]
TwoHands --(both held)--> scale/move widget [:1767-1857], trigger down = pin/unpin [:1732-1756]
```

Candidate widgets near each controller are refreshed in a three-frame cycle `RequestIntersections -> ReadBrush -> ReadWand` (`:1456-1467`, `:1505-1543`). A GPU result older than 5 frames is dropped (`:1984`). Entering/leaving a widget's grab range pulses haptics (`:373-390`).

**World grab and reset** (`m_GrabWorldState` `:221-225`, `m_WorldTransformResetState` `:227-232`, `UpdateGrab_World` `:2089-2284`):

```
allowed = tool.AllowWorldTransformation && state != ResetDone && (!creating stroke || loading) && app allows grabbing
wandGrab  = allowed && !eat(wand) && wand grip
brushGrab = allowed && !eat(brush) && brush grip && no panel focused

Normal --(both grabs, 2 frames: first frame primes, later frames move)--> two-hand transform  [:2133-2192]
   first frame: EnableLine(false), no preview line, hide pointer, start grab loop audio       [:2150-2156]
   later:       TwoPointObjectTransformation(prev, now, scene pose, yaw-only, scale clamp 0.1..10 / old scale)  [:2170-2175]
   exactly ONE grip: nothing moves (only tool/pointer hiding and panels hide)                 [:2116-2126, move only if nGrabs == 2 at :2134]
Normal --(pad click on a gripping hand while scene != identity)--> ResettingTransform          [:2260-2272]
   eat both grips, eat tool-scale input, request reset, play sound
Reset: Default --Requested--> FadingToBlack (fade speed 8/s) --at full black: scene pose := identity/saved--> FadingToScene --> Default   [:2058-2087]
ResettingTransform --(FadingToScene reached)--> ResetDone (if a grip is still held) or Normal; ResetDone blocks grabbing until the grip state changes   [:2193-2212,2110-2113]
```

Scene bounds: `MakeValidScenePose` clamps scale to `[WorldTransformMinScale, WorldTransformMaxScale]` (0.1 to 10, `:295-296,517-525`; x0.01 and x10 with the `UnlockScale` user flag) and pushes the scene so the room stays inside a radial fence (`:2290-2392`). `GrabbedPose` switches between scene pose and (experimental) canvas pose (`:662-673`).

**Stroke line** (`PointerManager.LineCreationState`, `PointerManager.cs:68-77,724-794`):

```
WaitingForInput --(EnableLine && pointers free)--> RecordingInput              [Transition_WaitingForInput_RecordingInput :826; WidgetsDormant = true]
RecordingInput  --(any pointer ShouldCurrentLineEnd && !straight edge)--> FinalizeLine(continue); InitiateLine(continue)   [:749-757]
RecordingInput  --(EnableLine false)--> WaitingForInput (FinalizeLine)         [:870-874]
RecordingInput  --(EnableLine false && straight-edge proxy brush)--> ProcessingStraightEdge: discard proxy, redraw all CPs over 16 frames at pressure 1   [:764-775,840-868,876-903]
EnableLine itself is gated by m_EatLineEnabledInputFrames (2): discard enable until two disabled frames have been seen   [:288-304]
```

**Pin cushion** (`GUI/PinCushion.cs`): `Hidden -> HiddenToShowing -> Showing -> ShowingToHidden -> Hidden`. Opens when the brush app button is held and `CanUsePinCushion` (6-DoF, advanced mode, no Activate, no grip, no widget, no UI, tool allows) (`SketchControlsScript.cs:1031-1066`). It appears at the brush controller's `PinCushionSpawn`; the controller's rotation moves a selection dot projected on the menu plane (`PinCushion.cs:145-205`); the sector under the dot at release enables that tool (`:128-139`). Sectors from `Assets/Prefabs/PinCushion.prefab`: Re-Color 35-90, Dropper 90-145, Eraser 145-240, Model Pin 240-300, Selection 300-395 degrees, centre = Brush. Show delay 0.15 s, transition speed 16.

**Tool exit:** a tool sets `m_RequestExit` (Dropper after a pick, mono pickers, SketchOrigin, SaveIcon cancel) and `UpdateCurrentTool` swaps in the default tool and calls `EatInput` on it (`SketchSurfacePanel.cs:320-335`).

**Mono/keyboard input states** (`InputState`, `:155-166`, config table `:726-749`, `SwitchState` `:3069-3134`): Standard, Pan (middle mouse), Rotation (Left Ctrl; Alt-activate or Ctrl+roll for roll-only), HeadLock (Left Shift), ControllerLock, PushPull (right mouse), BrushSize, Save, Load. Drawing is allowed in Standard, Pan, HeadLock, ControllerLock and PushPull (`:734-738`). Entire family is N/A on Vision Pro.

#### 1.5.3 Gesture and mode table with Plume status

| Gesture / mode | Upstream input and gating | Upstream refs | Plume status (gap rows) |
|---|---|---|---|
| Paint | Brush trigger ratio > 0; not eaten, not hidden by grab or panel focus, 2-frame eat after UI or world grab | `FreePaintTool.cs:51-70`, `PointerManager.cs:288-304,724-794` | **Partial** (TIN-01) |
| Brush size | Brush thumbstick or pad touch (`Scale`); only while Activate is up, brush not grabbing the world, no panel focus, not eaten; per-frame delta, not time-scaled | `SketchControlsScript.cs:1116-1140`, `InputManager.cs:760-779` | **Missing** (TIN-13); slider only in Studio |
| Undo / redo | Wand button; held 0.5 s then repeats every 0.15 s; allowed only if panels visible, UI not blocking, wand not grabbing world (undo) / brush not grabbing world (redo), Activate up, no group-toss animation | `:1340-1358,1391-1417`, `:299-300` | **Partial** (TIN-36); buttons in Studio only |
| Default-tool toggle | Brush app button down, basic mode only, not already on default, tool allows, no panel focus | `:1299-1308` | **Missing** (TIN-20) |
| Pin cushion | Hold brush app button in advanced mode | `:1031-1066`, `PinCushion.cs` | **Missing** (TIN-21) |
| Straight-edge snap | Brush pad click held while recording a line (also needs `ShouldRespondToPadInput`) | `PointerManager.cs:370-376`, `StraightEdgeGuideScript.cs:55-66,106-131` | **Missing** (TIN-35) |
| Straight-edge shape cycle | Draw a closed circle gesture while drawing; Line -> Circle -> Sphere | `PointerManager.cs:796-824`, `CircleGesture.cs`; constants in `Main.unity`: min circle 1, begin 0.25, close loop 0.2, step 0.2, max angle 80 | **Missing** (TIN-35) |
| Select / deselect toggle | Brush pad click while not hot | `SelectionTool.cs:105-116` | **Missing** (TIN-30) |
| Duplicate | Pad hold 0.15 s on the grabbing hand (or the brush hand touching the selection widget) | `SketchControlsScript.cs:1635-1647`, `SelectionTool.cs:89-98` | **Missing** (TIN-31) |
| Widget grab, move, rotate | Grip near widget | `:1480-1689` | **Missing** (TIN-45) |
| Two-hand widget scale | Second grip on same widget; uniform or axis-locked | `:1767-1857` | **Missing** (TIN-47) |
| Toss | Release a widget at >= 3 m/s (angular term clamped to 0.33 m) | `:316-320`, `GrabWidget.cs:442-458` | **Missing** (TIN-48) |
| Pin while holding | Trigger down on the holding hand | `:1620-1633` | **Missing** (TIN-49) |
| Two-hand world grab | Both grips with no widget | `:2133-2192` | **Stub** (TIN-41, TIN-42) |
| World reset | Pad click while a hand grips the world | `:2260-2272` | **Missing** (TIN-43) |
| Teleport | Teleport tool, trigger down | `TeleportTool.cs:367-374` | **Missing** (TIN-51) |
| Controller swap | Controllers within 4 cm, forward vectors > 130 degrees apart, velocities > 150 degrees apart, acceleration > 10 units/s^2; re-arms when > 16 cm apart; blocked while painting, grabbing, a tutorial, or a Logitech pen | `InputManager.cs:36-40,695-728`, `SketchControlsScript.cs:1146-1163` | **Partial** (TIN-25; Studio picker only) |
| Wand panel rotate | Wand stick X snap (threshold `WandRotateJoystickPercent` 0.7 or 0.25) or pad swipe | `GUI/PanelManager.cs:763-870`, `VrControllers.cs:37,85` | UI analyst |
| Panel focus | Brush ray hits a panel mesh collider within 4 units; head within 40 degrees; 0.25 s hold-over | `:2479-2707` | UI analyst |
| Camera style swipe / capture | Pad swipe, trigger | `MultiCamTool.cs:644-913` | **Missing** (TIN-56) |
| Mouse/keyboard modes | Pan, Rotate, HeadLock, ControllerLock, PushPull, keyboard shortcuts | `:2795-2964`, `InputManager.cs:160-213` | N/A (section 3) |

### 1.6 Per-device input map (deliverable 3)

#### 1.6.1 What each input does upstream, per device

`SketchCommands` (`InputManager.cs:52-88`) are routed to a hand: Activate, Undo and Redo, ToggleDefaultTool, MenuContextClick and the like are routed in `InputManager.GetCommand*` (`:584-693`) and mapped to hardware by `ControllerInfo` (`ControllerInfo.cs:143-209`). Logical buttons (`Input/VrInput.cs:19-38`):

| Logical input | Meaning |
|---|---|
| Button01 | Undo (wand), Confirm (hold) |
| Button02 | Redo (wand), Cancel (hold) |
| Button03 | Default-tool toggle (tap) and pin cushion (hold), brush hand |
| Button04 | Full-pad click: context click (straight-edge snap, toggle select, camera trash/share hold, camera-path cancel), duplicate hold, world reset (on a gripping hand) |
| Button05, Button06 | Pad up/down quadrants (experimental timeline, `Reset`) |
| Trigger | Activate, teleport, pin-while-holding |
| Grip | Widget and world grab |
| Thumbstick / Touchpad touch | Brush size (brush hand), wand panel rotate (wand hand), camera style swipe |

| Command | Oculus Touch (Rift, Quest) | Vive wand | Knuckles | WMR | Vive Cosmos | Logitech VR Ink |
|---|---|---|---|---|---|---|
| Paint (brush hand) | Index trigger, raw axis (`OculusControllerInfo.cs:56-58`) | Trigger, mapped through range 0.15-0.8 (`SteamControllerInfo.cs:91-96`) | Trigger, same | Trigger, same | Trigger, same | **Tip pressure or primary-button force**, both bound to the trigger action, range 0-1 so the value is linear (`binding_logitech_stylus.json`; `VrControllers.cs:116-122`) |
| Brush size (brush hand) | Thumbstick X, value times 0.025 per frame (`VrSdk.cs:484-494`) | Pad swipe X delta times 0.5 (`SteamControllerInfo.cs:127-159`) | Thumbstick X | Thumbstick X (dead zone 0.1, `:48,231-237`) or pad swipe | Thumbstick X | Touch strip, **Y axis** (`VrControllers.cs:108-114`) |
| Undo (wand, Button01) | X (`OVRInput.Button.One`, `:76-79`) | Pad-left click | A (secondary button) | Pad-left click | X/A | `a` button (secondary), or a strip click at the low-Y end (`SteamControllerInfo.cs:251-255` reads pad Y for the pen) |
| Redo (wand, Button02) | Y (`Button.Two`, `:81-85`) | Pad-right click | B (primary button) | Pad-right click, or app menu (bound to primary) | Y/B | `b` button (primary), or a strip click at the high-Y end |
| Default tool / pin cushion (brush, Button03) | B/Y | Menu button | B | Menu button | B/Y | Menu or `b` |
| Context click (Button04) | A/X | Pad click | A | Pad click | Stick click or A/X | Strip click or `a` |
| Grip | Hand trigger above 0.9 (`VrSdk` serialized `m_AnalogGripBinaryThreshold_Rift`, `Main.unity`) | Grip button | Grip force, click on above 0.4, off below 0.25 (`bindings_knuckles.json`) | Grip | Paddle/grip | Grip touch or click |
| Wand panel rotate | Stick X snap, threshold 0.7 (Rift) or 0.25 (Quest) | Pad swipe | Stick X, 0.25 | Stick X snap, 0.7 | Stick X, 0.25 | Strip |
| Haptics | `OVRInput.SetControllerVibration(1, 0.12, ...)` for duration times scale (`OculusControllerInfo.cs:194-198`) | SteamVR haptic action, amplitude scale 0.25 | 0.25 | 1.0 | 0.25 | via SteamVR |
| Pointer angle | User setting 0-90, default 25 | same | same | same | same | **forced to 0** (`InputManager.cs:883-889`) |

Other device facts:
- Trigger boolean versus ratio: `Activate` as a boolean is `GetVrInput(Trigger)` (`ControllerInfo.cs:146`) but `FreePaintTool` paints on `GetTriggerRatio() > 0` (`FreePaintTool.cs:54,67`). On Vive-style bindings that means 0.15 raw; on Touch it is whatever OVR reports above zero.
- Every Steam-bound device also reads `RI_PadClick` for Button01/02/04 and `RI_PrimaryButton`/`RI_SecondaryButton` (`SteamControllerInfo.cs:246-302`), so the table above holds for OVR and SteamVR alike.
- Hold timers (`ControllerInfo.cs:218-285`): `Confirm`/`Cancel` on Button01/02, `Share`/`Trash`/`DuplicateSelection` on Button04, threshold from the active tool's `ButtonHoldDuration` (default 1.0 s; SelectionTool 0.15 s).
- Haptic API: `TriggerHaptics(name, seconds[, minGap])`, `TriggerHapticsPulse(name, count, interval, seconds)` (`InputManager.cs:812-831`); sites include size detents (`FreePaintTool.cs:118-125`), eraser hit (`EraserTool.cs:66`), selection toggle, pin, duplicate pulse (3 x 0.15 s gap, 0.07 s long, `ClipboardManager.cs:56`), widget grab in/out (`SketchControlsScript.cs:379-388`), scale-limit buzz (`:1846-1849`), pin cushion hover (`PinCushion.cs:218`), draw disallowed (`PointerManager.cs:706-709`).
- Daydream (`GvrControllerInfo.cs`): single controller, click-on-pad mapping; out of scope.
- Keyboard and mouse (2-DoF): `InputManager.cs:160-213` and `:593-693`. Activate = left mouse; AltActivate = right mouse (push/pull); Tab (`Scale`) with mouse X resizes; Left Shift = head lock; Left Ctrl = rotate pivot; middle mouse = pan; Space = reset surface; Z / X = undo / redo; CapsLock = straight edge; Esc = abort tool; Left/Right arrow = previous/next tool (experimental); mouse wheel = tool selection and sensitivity.

#### 1.6.2 Activation ranges and dead zones

`Assets/Prefabs/VrSystems/**` (`VrControllers` component): trigger range 0.15-0.8, grip range 0.15-0.8 (Knuckles and Cosmos 0.25-0.8), touchpad range -0.8 to 0.8, Logitech pen range 0-1, wand-rotate stick percent 0.7 or 0.25, haptics duration scale 1 (0.02 for Steam Rift and Quest), amplitude scale 1, 0.25, 0.12 (Oculus), 0.04 (Steam Rift/Quest). Stick dead zones `0.075` (`SteamControllerInfo.cs:49`) and `0.1` for WMR (`:48`).

#### 1.6.3 Translation to hands, Logitech Muse and PS VR2 Sense

The roles stay: **brush** = dominant hand, **wand** = other hand. Plume's `InputFrame` already mirrors the command set (`Packages/PlumeCore/Sources/PlumeInput/InputFrame.swift:88-130`), so each row below is "fill this field from this source". Muse and Sense element names are per research/05 and the spec, not verified.

| Upstream command | Bare hands | Logitech Muse (`GCStylus` + `AccessoryTrackingProvider`) | PS VR2 Sense (`GCController`, spatial) | Plume status |
|---|---|---|---|---|
| Paint (Activate + pressure) | Dominant index pinch; pressure 1, or speed-derived (spec 2.4) | Tip pressure and secondary-button force, `pow(max(tip, secondary), 0.7)` (spec 2.4); pointer angle 0 | Trigger analog value; pointer angle 25 | Pinch only; no pressure, no angle (TIN-01, 06, 10) |
| Brush size | Palette slider; P1 middle-pinch vertical drag (10 cm = full range) | Palette; no stick | Dominant stick X (`scaleDelta`) | Studio slider only (TIN-13) |
| Undo / redo | Palette buttons with hold-repeat | Palette | Non-dominant face buttons 1 and 2 (spec 7.3) | Studio buttons only (TIN-36) |
| Default tool, quick menu | Palette "Brush", radial on dominant middle-pinch hold | Primary button hold | Face button hold | Missing (TIN-20, 21) |
| Context click (snap, toggle select, duplicate, world reset) | Non-dominant pinch | Primary button (front) | Face button 1 / stick click | Missing |
| Grip (widget and world grab) | Fist (curl 0.75 on, 0.55 off, 60 ms debounce) or two-hand-pinch fallback | Primary button ("often used to grab") or the other hand's fist | Grip button | `fist` detector exists, unwired (TIN-42) |
| Two-hand world grab | Both fists, palm centres, yaw only, scale 0.1-10 | Primary button + other hand's fist | Both grips | Stub (TIN-41) |
| World reset | Palette Recenter; both fists held still 1 s | Palette | Context click while gripping | Missing (TIN-43) |
| Teleport | Pinch-hold aim, `.full` only | Tip | Trigger | Missing (TIN-51) |
| Haptics | None (audio instead) | `CHHapticEngine` single locality | Basic only per research/05 (precision haptics unsupported) | Missing (TIN-54) |
| Panel paging | Poke/gaze-pinch | | Off-hand stick | UI analyst |

### 1.7 Brush-hold semantics (deliverable 4)

#### 1.7.1 Upstream: how the trigger becomes a stroke

1. **Start.** `FreePaintTool.UpdateTool` calls `PointerManager.EnableLine(true)` when the trigger ratio is above 0 and the tool is not eating input and not hidden (`FreePaintTool.cs:67-68`). `EnableLine` discards the request while `m_EatLineEnabledInputFrames > 0` and requires two frames with the trigger up to clear it (`PointerManager.cs:288-304`); UI interaction, world grab, widget grab and resets all call `EatLineEnabledInput` (`SketchControlsScript.cs:566-571,1909,2256`). `UpdateLine` then moves WaitingForInput to RecordingInput, calls `InitiateLine` and sets `WidgetsDormant` (`:826-838,909-954`). The first control point is stored as a keeper (`:952`).
2. **Trigger ratio mapping.** Oculus: raw axis (`OculusControllerInfo.cs:56-58`). SteamVR: `clamp01(inverseLerp(0.15, 0.8, axis))`, so no stroke below 15% pull and full pressure at 80% (`SteamControllerInfo.cs:91-96`, `VrControllers.cs:33`). Logitech pen: range 0-1, i.e. linear from the first non-zero pressure (`VrControllers.cs:36,116-122`).
3. **Per frame.** The ratio is copied to every pointer (`PointerManager.PointerPressure`, `:182-188`; `FreePaintTool.cs:69`). `PointerScript.UpdateLineFromObject` converts the pointer pose to line space (scale forced to 1, `:335-340`) and calls `UpdatePosition_LS(xf, pressure)` (`:472`). If the brush generated a quad, the pose becomes a new control point with the pressure and the sketch time in milliseconds; otherwise the last control point is overwritten (`SetControlPoint`, `:680-700`).
4. **Pressure to size and opacity.** The brush smooths pressure by distance: `k = 0.1^(distance / window)`, `window = 0.20 m x 10 x POINTER_TO_LOCAL` (`Brushes/GeometryBrush.cs:96,575-582`). `PressuredSize = baseSize x lerp(descriptor.PressureSizeMin, 1, p)` and `PressuredOpacity = clamp01(descriptor.opacity x lerp(range.x, range.y, p))` (`Brushes/BaseBrushScript.cs:320-337`). Preview mode uses `m_PreviewPressureSizeMin = 0.001` (`Brushes/BrushDescriptor.cs:117,325-326`).
5. **Size.** `BrushSize01` is linear in the **square root** of the radius for the default `BrushLerp` (`PointerScript.cs:108-143`; `DevOptions.cs:61`). Switching brush keeps the last-used size in canvas units (`:631-640`, `MarkBrushSizeUsed :265-267`), or 0.5 for the first brush. The brush-size gesture adds `m_AdjustToolSizeScalar (0.5) x GetAdjustedBrushScrollAmount()` to the tool, which for FreePaint multiplies by 1.5 and adds to size01 each **frame** (not per second): about 0.019 per frame at full thumbstick (`SketchControlsScript.cs:1133-1135`, `FreePaintTool.cs:109-112`, `VrSdk.cs:484-486`).
6. **Orientation.** The pointer anchor **and the tool anchor** (eraser orb, selection orb, dropper) are pitched by the user angle (default 25 degrees, 0 for the pen, saved as `Pointer_Angle2`); the pointer is then rotated 180 degrees about Y (`InputManager.cs:883-907`, `PointerManager.cs:84,449-451`, `FreePaintTool.cs:50,101`). Flat brushes use that pointer forward as the ribbon normal.
7. **Idle preview.** While no stroke is active (and not until 0.25 s after a mode change) the pointer shows a live preview line of the real brush trailing the hand: control points live 0.2 s, ideal length 1 (`PointerScript.cs:343-425,536-590`; `Assets/Prefabs/Pointer_Main.prefab` `m_PreviewLineControlPointLife` 0.2, `m_PreviewLineIdealLength` 1), plus a preview light scaled 30 for glowing brushes (`m_PreviewLightScalar`).
8. **End.** Trigger to 0 leads to `FinalizeLine`: discard if `controlPoints <= 1 || ShouldDiscard()` (`PointerScript.cs:873-875`); symmetric siblings after the first get `IsGroupContinue` (`PointerManager.cs:968-994`). Ending a stroke eats the tool-scale input so releasing a thumb off the pad does not resize (`:786`). Hitting the vertex limit finalizes and restarts a continuation stroke (`:749-757`).

#### 1.7.2 Plume bare hands: what happens today

| Aspect | Plume | Evidence |
|---|---|---|
| Trigger | Thumb-index distance; engage below 18 mm, release above 32 mm; no debounce; tracking dropout grace 0.1 s | `PaintSettings.swift:21-22`; `StrokeController.swift:115,119`; `GestureDetectors.swift:33-39,72-77` |
| Second set of numbers | The shared default is 15 mm engage, 30 mm release; the stroke controller overrides it | `GestureDetectors.swift:41` versus `PaintSettings.swift:21-22` |
| Hand sample time | `trackableAnchorTime` after `optimalInputTime` | `RenderEngine.swift:173-175`, `CompositorViewProvider.swift:86,97-99`, `ARKitTracking.swift:103-107` |
| Tip pose | Pinch midpoint pushed 15 mm along knuckle-to-pinch; basis `-Z` forward, `+Y` back of hand; One Euro filter (`minCutoff 1.7`, `beta 10`) | `HandBrushEstimator.swift:14-16,32-63`, `OneEuroFilter.swift:28` |
| Pre-roll | 0.12 s history is kept and `preRoll(seconds:now:)` exists, but `StrokeController` never calls it, so a stroke starts at the filtered tip of the frame the pinch is detected | `HandBrushEstimator.swift:18,61,66-68`; `StrokeController.swift:122-129,168-184` |
| Lap guard | A pinch begins a stroke only if the pinch point is within 0.95 m of the head, more than 0.10 m ahead of it horizontally, and not more than 0.55 m below it; otherwise the whole pinch is suppressed until release | `StrokeController.swift:228-238,123-129,140`; test `PaintingTests.swift:141` |
| Pressure | Constant 1 (control points store 1) | `StrokeController.swift:192,194` |
| Orientation | Hand tip rotation conjugated into canvas space; no pointer angle, no 180 degree flip | `StrokeController.swift:241-253` |
| Size | `sizeMin + sizeT x (sizeMax - sizeMin)`, linear; `sizeT` kept when changing brush | `AppModel.swift:95,128` |
| Start of the stroke | Brush created at the tip, control point 0 fed through `updatePositionLS` with `force: true` (like `StrokeGenerator.regenerate`, unlike the interactive upstream path) | `StrokeController.swift:181-183,190-199` |
| Control-point time | Milliseconds since the stroke started | `StrokeController.swift:194-195` |
| Tracking loss | After 0.1 s the detector reports `.cancelled`, the stroke ends and is kept; there is no "eat until release", so a hand that is still pinched when tracking returns starts a new stroke at once | `GestureDetectors.swift:72-77`; `StrokeController.swift:134-136` |
| Vertex limit | Finalize and continue in a new stroke flagged `isGroupContinue`; undo stack merges them | `StrokeController.swift:143-147,213`; `PaintDocument.swift:38-45`; `Commands.swift:185-193` |
| Cursor | Opaque sphere in the brush colour at the tip, radius `size x 0.05` m clamped to 4-30 mm; grey when painting is off | `StrokeController.swift:155-162`, `CursorMesh.swift:13-46` |
| Dominant hand only | The other hand never paints | `StrokeController.swift:99`; test `PaintingTests.swift:128` |

### 1.8 SelectionManager: what selection can do (`SelectionManager.cs`)

- Selection is a **canvas swap**: selected strokes and widgets are re-parented into `App.Scene.SelectionCanvas` with their world position kept (`:509-530`, `:554-577`); deselect re-parents back. The selection widget (a grabbable bounding box) is rebuilt from the selection canvas bounds plus widget bounds (`:425-465`), and its size range is the tightest of the selected widgets' ranges.
- **Select / deselect** by sweeping the Selection tool orb (strokes and widgets), `SelectCommand` per sweep; **select all** and **invert** build commands from `GetAllUnselectedActiveStrokes` and unpinned widgets (`:635-648`, `:670-684`); **end selection** pushes a deselect command (`:467-481`), which saving also does first (`SketchControlsScript.cs:3519`).
- **Move, rotate, scale** by grabbing the selection widget like any widget; `SelectionTransform` is the selection canvas pose relative to the active canvas (`:209-216`); `SelectionWasTransformed` ends the selection when a new sweep starts (`SelectionTool.cs:169-171`).
- **Delete** (`DeleteSelectionCommand`, `:484-492`), also by tossing the selection (`SelectionManager.cs:405-423`, `GrabWidget` toss).
- **Duplicate** (`ClipboardManager.DuplicateSelection`, `ClipboardManager.cs:42-60`): copies the selection with an offset `m_DuplicateOffset` (0.1, 1, 0.1, `Main.unity`) divided by scene scale times 0.5 (`:28,47`) unless the user is holding the selection, haptic pulse (`:56`), sound (`:57`), `DuplicateSelectionCommand`. Refused if the copy would exceed the memory limit (`SketchControlsScript.cs:3900-3913`).
- **Flip** (mirror) across a plane through the selection widget, facing the head (`:650-668`); **Group / Ungroup** (`:688-705`, toggles on `SelectionIsInOneGroup`); **Group grab**: grabbing any widget in a group temporarily selects the whole group and restores the previous selection and tool afterwards (`:384-423`, `SketchControlsScript.cs:1522-1526`); **Save selection as model** (`SaveModel`, `:3365`).
- Strokes in a group are tracked per group tag (`m_GroupToStrokes`, `:33-46`).
- Plume has `TransformStrokesCommand`, `DeleteStrokesCommand` and `RepaintStrokeCommand` in the model (`Commands.swift:200-291`) and a `group` id on strokes (`Sketch.swift:45-48`) but no selection state, no selection canvas, no duplicate, flip, invert or group commands.

### 1.9 Things upstream does not have (so they are not gaps)

- **No bare-hand tracking** (`Input/OculusHandTrackingManager.cs` is a controller pose updater).
- **No flight or fly-through tool.** World motion is two-hand grab or teleport.
- **No one-hand world move.** Only two grips move the world (`SketchControlsScript.cs:2134`).
- **No stylus tilt input.** Pen orientation is the controller orientation; there is no separate tilt or azimuth channel. Pressure is the only analog brush input.
- **No comfort options** (no vignette, snap-turn or speed settings; `grep` for comfort/vignette found only the camera post-effects toggle, `Rendering/PostEffectsToggle.cs:34`). The only comfort-like behaviour is the fixed black fade at 4/s on teleport and 8/s on world reset.
- **No left-handed setting.** Handedness is `WandOnRight` in PlayerPrefs plus the swap gesture (`InputManager.cs:30,307-344`).
- **No per-hand input remapping UI.**

---

## 2. Gap table

Status words: Done, Partial, Stub, Missing, Wrong. Effort is engineer-days for someone who knows the code. Plume paths are from the repo root.

| ID | Feature / behaviour | Upstream (path:line) | Plume status | What is missing or wrong | Pri | Effort |
|---|---|---|---|---|---|---|
| TIN-01 | Free-paint start and end on the dominant pinch | `Tools/FreePaintTool.cs:51-70`; `PointerManager.cs:288-304,724-794` | **Partial** `StrokeController.swift:122-139,201-221` | Works for one hand and one tool. Missing: tool gating (hidden, eaten), UI claim, the 2-frame eat after UI/grab/reset, draw-disallowed, discard when one control point, per-press undo group beyond vertex-limit splits | P0 | S |
| TIN-02 | Pinch detection: thresholds, hysteresis, debounce, per-user hand size | n/a upstream (trigger); closest: trigger range `VrControllers.cs:33`, `SteamControllerInfo.cs:273-276` | **Partial** `PaintSettings.swift:21-22`, `GestureDetectors.swift:33-39,41` | Works with hysteresis and a 0.1 s dropout grace. Two competing threshold sets (18/32 mm versus 15/30 mm); no engage delay; absolute millimetres with no hand-size scaling; values are untuned starting points (`GestureDetectors.swift:4-6`); not exposed in Settings | P0 | S |
| TIN-03 | Tracking-loss cancel and re-engage guard | `PointerManager.cs:422-428` (pointers hide on controller loss); `SketchControlsScript.cs:1097-1100` | **Partial** `GestureDetectors.swift:72-77`; `StrokeController.swift:134-136` | Stroke ends after 0.1 s and is kept. No "eat activate until release": a still-pinched hand re-engages when tracking returns and starts a stroke. No amber/red cursor feedback | P1 | S |
| TIN-04 | UI pinch never paints (ADR 0007): `onSpatialEvent`, tracking-area claim, arbitration window | upstream analogue: `SketchControlsScript.cs:566-571,2640-2644`; `InputManager.cs:593-594` | **Missing** absent (searched: onSpatialEvent, SpatialEvent, trackingAreaIdentifier outside `PlumeUI/TrackingAreaID.swift` and `PlumeInput/InputFrame.swift`) | No spatial-event producer, no consumer, no claims; `InputFrame.activationClaimedByUI` is unused. A pinch aimed at the Studio window is expected to both click it and paint (system behaviour, unverified on device) | P0 | M |
| TIN-05 | Raised-hand guard (Plume-only workaround for TIN-04) | none | **Partial** `StrokeController.swift:228-238` | Pure geometry: rejects legitimate painting below chest or beyond 0.95 m and still lets a raised-hand UI pinch paint. Should be replaced by claims once TIN-04 exists | P1 | S |
| TIN-06 | Pointer orientation: 25 degree pointer angle and 180 degree yaw flip | `Tools/FreePaintTool.cs:50,101`; `PointerManager.cs:84,449-451`; `InputManager.cs:883-907` | **Wrong** `StrokeController.swift:241-253` | Raw hand rotation is used. Per the spec's own analysis (2.3), flat and ribbon brushes take their surface normal from the pointer forward, so the normal points away from the user instead of toward them and is not pitched 25 degrees toward the eyes. Hidden today because everything is drawn double-sided (`docs/device-testing.md`), visible once backface culling and lighting exist. Spec 2.3 and INP-12 describe the fix, not implemented | P0 | S |
| TIN-07 | User-set pointer angle 0-90 degrees (persisted, disabled with a pen) | `GUI/PointerAngleSlider.cs:21-29`; `PointerManager.cs:240-246` | **Missing** absent (searched: pointerAngle) | No setting, no persistence, no per-profile default (hands need a measured value, SPK-01) | P1 | S |
| TIN-08 | Stroke pre-roll so the stroke starts where the pinch began | none upstream (Plume spec DEV-3) | **Stub** `HandBrushEstimator.swift:18,66-68` | History and `preRoll` exist and are unused; stroke starts at the detection frame, so closing fingers drag a hook into the first segment | P1 | S |
| TIN-09 | Hand tip pose and filtering | n/a upstream (controller attach point) | **Done** `HandBrushEstimator.swift:32-63`, `OneEuroFilter.swift:11-30`, `ARKitTracking.swift:103-131` | Estimator, One Euro presets and hand adapter work and are tested (`PlumeInputTests.swift:98`). `brushTipAccessory` preset unused. Device tuning (SPK-01) not done, so jitter and lag are unverified | P1 | S |
| TIN-10 | Pressure plumbing: trigger, tip force, side force to per-control-point pressure | `Tools/FreePaintTool.cs:69`; `PointerScript.cs:594-596,684`; `Brushes/BaseBrushScript.cs:320-337`; `Brushes/GeometryBrush.cs:575-582` | **Stub** `StrokeController.swift:192,194`; `InputFrame.swift:100` | Brush maths already consume pressure (`BaseBrush.swift:127-141`, `GeometryBrush.swift:41,260`) but the controller passes 1 and stores 1. `InputFrame.pressure` is never set. Needs an input source (Muse, Sense) | P1 | M |
| TIN-11 | Hand pressure alternatives (speed to pressure) | none upstream (spec 2.4) | **Missing** absent (searched: speed pressure) | Optional; spec formula `1 - 0.6 x smoothstep(0.15, 1.2, speed)` | P2 | S |
| TIN-12 | Brush size model: square-root radius lerp, size kept in canvas units across brushes, first brush at 0.5 | `PointerScript.cs:108-143,265-267,631-650`; `DevOptions.cs:61` | **Wrong** `App/Plume/AppModel.swift:95,113,128` | Linear `sizeT` between `sizeMin` and `sizeMax`; the slider feels different from Tilt Brush; switching brush keeps the slider fraction, not the canvas size; default 0.3 not 0.5 | P1 | S |
| TIN-13 | Brush-size gesture with detents and haptics (stick or pad X; hands: middle-pinch drag) | `SketchControlsScript.cs:1116-1140`; `Tools/FreePaintTool.cs:109-127`; `InputManager.cs:760-779` | **Missing** `StudioView.swift:108-111` (slider only); middle-pinch detector unwired `GestureDetectors.swift:43,109-123` | No in-scene size control; `InputFrame.scaleDelta` unused; no detent feedback; no equivalent of `EatToolScaleInput` (`SketchControlsScript.cs:572,1126-1128`) to stop incidental thumb or finger movement resizing | P1 | S |
| TIN-14 | Brush cursor, size indicator and idle brush preview line | `PointerScript.cs:343-425,536-592,652-654` | **Partial** `StrokeController.swift:155-162`, `CursorMesh.swift:13-46` | Opaque sphere clamped to 4-30 mm, not the true brush footprint; no preview line of the real brush (brush side is ready: `.preview` mode, `resetBrushForPreview`, `decayBrush`, `alwaysRebuildPreviewBrush` in `BaseBrush.swift:50,77,106-112`); no size ring; no preview light | P1 | M |
| TIN-15 | Control-point timestamps: sketch time, not stroke-relative | `PointerScript.cs:685`; `PointerManager.cs:55,987` (group invariant) | **Wrong** `StrokeController.swift:194-195` | Stores milliseconds since the stroke started; upstream stores `CurrentSketchTime x 1000`, which timeline playback, the `IsGroupContinue` identical-head-time invariant and mixed loaded-plus-painted sketches rely on. Needs a sketch clock (spec 3.8) | P1 | S |
| TIN-16 | Stroke split at the vertex limit, continuation flags, one undo | `PointerManager.cs:749-757,972-994`; `Commands/BrushStrokeCommand.cs` | **Done** `StrokeController.swift:143-147,213`; `PaintDocument.swift:38-45`; `Commands.swift:185-193` | Works. Continuation starts without pre-roll (fine) | P0 | |
| TIN-17 | Pointer pose to canvas pose and brush scale (POINTER_TO_LOCAL) | `PointerScript.cs:335-340` | **Done** `StrokeController.swift:241-253` | Rotation is conjugated through the reflection and scale is `0.1 / s` so a stroke's size in the room equals its brush size; no tests of the maths beyond the painting tests | P0 | |
| TIN-18 | Draw disallowed at the complexity limit (haptic, sound) | `PointerManager.cs:688-691,706-709` | **Missing** absent (searched: disallowed) | Strokes are never refused; no limit logic (belongs with memory-limit work) | P2 | S |
| TIN-19 | Tool abstraction: ToolType, enable/update/late hooks, eat-input on enable, exit-to-default, hide, capability flags | `Tools/BaseTool.cs:19-227`; `GUI/SketchSurfacePanel.cs:171-198,320-335` | **Missing** absent (searched: protocol Tool, ToolSystem); `PaletteAction.swift:10-13` only an enum | Painting is hard-wired into `StrokeController`; the only mode is `paintingEnabled` (`AppModel.swift:97`, `StudioView.swift:101`). Spec 7.1 defines `Tool`/`ToolSystem`, nothing built | P0 | M |
| TIN-20 | Quick tool-switch hierarchy: default-tool toggle button | `SketchControlsScript.cs:1299-1308` | **Missing** absent | One-tap return to the brush; no tool set to return from yet | P1 | S |
| TIN-21 | Pin-cushion quick menu (hold, rotate, release) | `GUI/PinCushion.cs:52-205`; `SketchControlsScript.cs:1031-1066`; sectors `Assets/Prefabs/PinCushion.prefab` | **Missing** absent (spec UIX-32 radial planned) | Hold on dominant middle-pinch or button, direction picks tool, release commits | P1 | M |
| TIN-22 | Input pipeline: `InputFrame` produced per render frame, profile selection, router | n/a upstream (`InputManager`) | **Stub** `InputFrame.swift:13-130` (type only) | `InputFrame`, `InputProfile`, `UIEvent`, `RolePose` have no producer and no consumer in app or renderer (searched outside PlumeInput and tests); `StrokeController` reads `HandSource` directly | P0 | M |
| TIN-23 | Input claims and eat semantics | `SketchControlsScript.cs:566-573,1126-1128,2097-2101`; `Tools/BaseTool.cs:128-132`; `PointerManager.cs:288-304` | **Missing** absent (searched: InputClaims, eat) | No arbitration between paint, world grab, widget grab, UI, scale input | P0 | M |
| TIN-24 | Record and replay of input, simulator input source | n/a upstream | **Partial** `Packages/PlumeRender/Sources/PlumeRender/Paint/HandSource.swift:24-28` | Only a closure-driven `ScriptedHandSource` for tests and the CLI; no recorder, no replay, no pointer-as-pinch, so the simulator (no hands) cannot paint at all; ADR 0007 names `ReplayInputSource`, absent (searched) | P1 | M |
| TIN-25 | Handedness: roles, persistence, swap gesture, auto-handedness from held chirality | `InputManager.cs:30,36-40,307-344,695-728`; `SketchControlsScript.cs:1146-1163` | **Partial** `AppModel.swift:96`, `StudioView.swift:132-136`, `StrokeController.swift:99,109-114` | Studio picker only; not persisted (no `@AppStorage` for it); no in-scene swap; no reading of `AccessoryAnchor.heldChirality` | P1 | S |
| TIN-26 | Stroke-intersection service (GPU in upstream; spec: CPU BVH) | `Tools/BaseStrokeIntersectionTool.cs:157-440`; `Config.cs:237` | **Missing** absent (searched: StrokeBVH, intersect) | Shared by eraser, select, dropper, repaint, pin; needs batch-subset bounds, resumable time-sliced sphere queries and a raycast. Spec 7.2 / TLS-09, TLS-10 | P0 | L |
| TIN-27 | Eraser | `Tools/EraserTool.cs:19-100`; `Tools/StrokeModificationTool.cs:51-250`; values in `Assets/Scenes/Main.unity` | **Missing** absent; `DeleteStrokesCommand` exists `Commands.swift:200-229`, `setStrokesVisible` exists `RenderEngine.swift:23-38` | Whole tool: orb, hot state, sweep merge into one undo, hit sound and haptic, enable-eats-input. Note: spec 7.3 gives radius 0.1-0.8 dm; upstream prefab is 0.1-0.3 units (default 0.2). Decide before building | P0 | M |
| TIN-28 | Recolor, Rebrush and Repaint tools | `Tools/RepaintTool.cs:19-124`; values in `Main.unity` | **Missing** absent; `RepaintStrokeCommand` exists `Commands.swift:232-257` | No tool, no geometry regeneration for edited strokes, no tint-by-colour orb | P1 | M |
| TIN-29 | Dropper | `Tools/DropperTool.cs:129-230` | **Missing** absent | Near pick (stroke or reference image), exit to default, brush then size then colour order; remote pick via `selectionRay` is a Plume extension | P1 | M |
| TIN-30 | Selection tool and selection-canvas model | `Tools/SelectionTool.cs:19-243`; `Tools/ToggleStrokeModificationTool.cs:22-284`; `SelectionManager.cs:178-216,425-481,509-577` | **Missing** absent (`ToolKind.select` is an enum case only) | No selection state in `SketchModel`, no `SelectCommand`, no selection widget, no deselect mode, no double-tap-ends | P1 | L |
| TIN-31 | Selection operations: select all, delete, duplicate | `SelectionManager.cs:484-492,670-684`; `ClipboardManager.cs:42-60`; `SketchControlsScript.cs:3900-3913,3982-3985` | **Missing** absent (`DeleteStrokesCommand`, `TransformStrokesCommand` exist) | No `DuplicateSelectionCommand`, no selection set to operate on | P1 | M |
| TIN-32 | Selection operations: invert, flip, group and ungroup, save selection as model | `SelectionManager.cs:635-668,688-705`; `SketchControlsScript.cs:3365,3979-3989,3931` | **Missing** absent | No commands; group-grab behaviour (`:384-423`) also absent | P2 | M |
| TIN-33 | Selection widget grab: move, rotate, scale a selection | `SelectionManager.cs:384-423`; `SketchControlsScript.cs:1585-1764` | **Missing** absent | Needs the widget grab framework (TIN-45) | P1 | L |
| TIN-34 | Pin tool | `Tools/PinTool.cs:23-153` | **Missing** absent | Pins widgets so they cannot be grabbed; Plume's own pin is a room anchor (spec 7.4), different feature | P2 | S |
| TIN-35 | Straight edge: Line, Circle, Sphere, snap cones, shape-cycle gesture, proxy-brush draw-in, length meter | `PointerManager.cs:370-376,796-824,840-903,909-954`; `StraightEdgeGuideScript.cs:25-131`; `ParametricStrokeCreator.cs:34-381`; `CircleGesture.cs` | **Missing** absent (searched: straightEdge logic); `ToolKind.straightEdge` enum only `PaletteAction.swift:12` | Whole feature, including the 16-frame draw-in, pressure fixed at 1, snap to 0/45/90 degree cones, 0.1 s snap hold-over. Brush-side hook `needsStraightEdgeProxy` is already ported (`BaseBrush.swift:113`, Spray and GeniusParticles return true) | P1 | M |
| TIN-36 | Undo / redo rules: gating, hold-repeat 0.5 s then 0.15 s, in-scene access | `SketchControlsScript.cs:1340-1358,1391-1417,299-300`; `Input/ControllerInfo.cs:166-168,190-192` | **Partial** `PaintDocument.swift:47-48,58-62`; `StudioView.swift:139-142` | Stack works (256 deep, merge rules). Buttons exist only in the Studio window; no gating while painting or grabbing; no hold-repeat; no gesture or palette in scene, so an immersed user cannot undo without opening the window | P0 | S |
| TIN-37 | Single-plane mirror | `PointerManager.cs:36-41,572-695`; `SketchControlsScript.cs:3614-3622`; on the basic `ToolsPanel` | **Missing** absent (searched: symmetry, mirror in app and StrokeController) | Second pointer through a reflection plane with positive scale, identical head timestamps, `IsGroupContinue` on siblings; spec 3.6 P0 plane through canvas origin | P0 | M |
| TIN-38 | Four-around-Y symmetry, movable mirror widget, summon mirror | `PointerManager.cs:635-684`; `SketchControlsScript.cs:3623-3632,3976-3978` | **Missing** absent | Needs widgets (TIN-45) and TIN-37 | P1 | M |
| TIN-39 | Stencils and magnetization (cube, sphere, capsule, ellipsoid; attract 0.5, hysteresis 0.1, lift) | `WidgetManager.cs:681-773`; `PointerScript.cs:477-488`; `Main.unity` `m_StencilAttractDist` 0.5 | **Missing** absent | Whole feature; strong fit for jittery hand input | P1 | L |
| TIN-40 | Tool audio cues (eraser loop, modify-stroke sounds, pin cushion hover, grab loop) | `Tools/StrokeModificationTool.cs:35-159,240-247`; `SketchControlsScript.cs:2156,2176-2184` | **Missing** absent (audio is another analyst's area) | Spatial audio engine and event ring in spec 4.7; none built | P1 | M |
| TIN-41 | Two-hand world grab, scale and yaw-only rotate | `SketchControlsScript.cs:2089-2192`; `Util/MathUtils.cs:180-241` | **Stub** `TwoHandTransform.swift:23-94`; tests `PlumeInputTests.swift:108-139` | Maths and clamps are a faithful port. Nothing calls `WorldGrabController`; the engine places the sketch once (`RenderEngine.swift:256-286`) and has no command to change the pose; scale semantic (Plume engine folds 0.1 and the fit scale into one matrix) must be split into TB scene scale and units; no interlocks (hide tool, eat activate, block while stroking) | P0 | M |
| TIN-42 | Grip gestures: fist, two-hand-pinch fallback | `ControllerInfo.cs:308-310`; `Input/OculusControllerInfo.cs:166-169` (grip thresholds) | **Stub** `GestureDetectors.swift:45,109-123`, `HandPose.swift:77-86` | Fist detector (curl 0.75 on, 0.55 off, 60 ms) and curl calibration exist; no consumer; thresholds never tested on device; no two-hand-pinch fallback | P0 | S |
| TIN-43 | World reset / recenter with fade and `ResetDone` lock | `SketchControlsScript.cs:2048-2087,2193-2212,2260-2272,3179-3196` | **Missing** absent | Fade at 8/s, state that blocks grabbing until grips change; Plume has no pose to reset | P1 | S |
| TIN-44 | World-grab feedback: ground grid, scale readout ("animal ruler"), grab line, loop audio | `SketchControlsScript.cs:2176-2184,2214-2258`; `Input/ControllerGrabVisuals.cs:19-365` | **Missing** absent | Needs renderer (grid in scene space, label) and audio | P1 | M |
| TIN-45 | Widget grab framework: nearest widget by activation score, haptic in/out, one-hand follow in controller space, drift | `SketchControlsScript.cs:1421-1689,1859-1934,1936-2038` | **Missing** absent | Foundation for selection, stencils, mirror widget, images | P1 | L |
| TIN-46 | Scene bounds and scale unlock | `SketchControlsScript.cs:517-525,2290-2392` | **Partial** `TwoHandTransform.swift:63-94` (scale clamp only) | No fence (DEV-5 drops it on purpose) and no `UnlockScale` flag | P2 | S |
| TIN-47 | Two-hand widget scale: uniform or axis-locked, size-range clamp with haptic at limits | `SketchControlsScript.cs:1767-1857` | **Missing** absent | Axis-resize variants of `MathUtils` (`TwoPointObjectTransformationAxisResize`, `...NonUniformScale`) not ported | P1 | M |
| TIN-48 | Toss to dismiss, hold history, angular velocity | `SketchControlsScript.cs:173,316-320,2394-2472`; `Widgets/GrabWidget.cs:442-458,683-695` | **Missing** absent | Hold history 0.1 s, velocity from pose pairs, 3 m/s threshold, pivot clamp 0.33 m | P1 | M |
| TIN-49 | Widget pin and unpin by trigger while grabbing; 90 degree rotation snap with context click | `SketchControlsScript.cs:1620-1633,1732-1756`; `Widgets/GrabWidget.cs:610-616,953-967` | **Missing** absent | | P2 | S |
| TIN-50 | One-hand world translate (Plume addition) | none (only two grips move the world, `SketchControlsScript.cs:2134`) | **Missing** absent | Spec 8.1 P1 extra: single fist translates only | P2 | S |
| TIN-51 | Teleport | `Tools/TeleportTool.cs:19-593` | **Missing** absent | Parabola, bounds, fade at 4/s, scene-pose clamp; only meaningful in `.full` (spec 7.5) | P2 | M |
| TIN-52 | Logitech Muse input (tip pressure, secondary force, primary button, aim pose, haptics) | `binding_logitech_stylus.json`; `Input/DetectLogitechVrPen.cs:52-89`; `VrControllers.cs:103-122`; `InputManager.cs:883-889` | **Missing** absent (searched: GCStylus, AccessoryTrackingProvider, Accessory); `App/Plume/Plume.entitlements` is empty; `App/Plume/Info.plist:38-57` only declares the usage strings and the SpatialGamepad profile | No source, no pose, no pressure curve, no pen-specific rules (pointer angle 0, no swap, strip Y scroll) | P1 | L |
| TIN-53 | PS VR2 Sense input (analog trigger, grips, stick, face buttons, aim and grip poses) | `bindings_oculus_touch.json` (closest device), `Input/OculusControllerInfo.cs:56-198` | **Missing** absent (searched: GCController, GameController in Swift code; only `App/Plume/Info.plist:38-49` declares the profile) | No source or mapping table; spec INP-23 | P1 | L |
| TIN-54 | Haptics service and per-event feedback table | `InputManager.cs:812-831`; `Input/ControllerInfo.cs:82-130`; sites in 1.6.1 | **Missing** absent (searched: CHHaptic, haptic) | Needs accessory source first; hands get audio only | P1 | M |
| TIN-55 | Controller button hints and tool-specific controller visuals | `Input/ControllerGeometry.cs`; `Tools/*.cs` `AssignControllerMaterials`; `Tutorials/ControllerTutorialScript.cs` | **Missing** absent | Bare hands have no buttons; only relevant for Muse and Sense (and the onboarding analyst) | P2 | M |
| TIN-56 | MultiCam tool: snapshot, auto-gif, time-gif, video | `Tools/MultiCamTool.cs:36-913`; `MultiCamCaptureRig.cs:20-26` | **Missing** absent | Capture rig and encoders; visionOS has system capture | P2 | L |
| TIN-57 | Save-icon tool (thumbnail camera) | `Tools/SaveIconTool.cs:154-343`; `SketchControlsScript.cs:3391-3476` | **Missing** absent | Needs offscreen render (the `plume-render` CLI path exists) and a sketchbook | P1 | M |
| TIN-58 | Camera-path tool and recording | `Tools/CameraPathTool.cs:96-441` | **Missing** absent | Knot widgets, path, recording | P2 | L |

---

## 3. Not applicable on visionOS, or out of scope

| Item | Upstream | Reason |
|---|---|---|
| SteamVR action manifest and every `bindings_*.json` / `binding_*.json`, `steam_controller_bindings.vdf` | root files; `Input/SteamControllerInfo.cs` | SteamVR-only; the mapping intent is captured in 1.6, the files are not reusable |
| Oculus entitlement and `OVRInput` paths, `OculusPreCullHook`, `OculusHandTrackingManager` | `Input/OculusControllerInfo.cs`, `OculusPreCullHook.cs`, `OculusHandTrackingManager.cs` | Platform SDK; the latter is a controller pose updater, not hand tracking |
| Controller style detection and prefab swapping (`SetControllerStyle`, `IsInitializingSteamVr`, `DetectLogitechVrPen` OpenVR property check) | `VrSdk.cs:480-617`; `Input/DetectLogitechVrPen.cs` | Replaced by `GCStylus`/`GCController` product categories |
| Daydream/GVR controller | `Input/GvrControllerInfo.cs` | Platform shut down |
| Mono sketch-surface mode and its tools: `SketchSurfaceTool`, `ColorSelectionTool`, `BrushSelectionTool`, `BrushNColorTool`, `BaseSelectionTool`, ThreeDofViewingTool | `Tools/SketchSurfaceTool.cs`, `BaseSelectionTool.cs` etc.; `SketchControlsScript.cs:2795-2964` | "Monoscopic mode only" comments; there is no 2-DoF mouse mode on Vision Pro |
| Keyboard map and mouse modes (Pan, Rotate, HeadLock, ControllerLock, PushPull, Save, Load) | `InputManager.cs:160-222`; `SketchControlsScript.cs:155-166,3069-3134` | Desktop only. A pointer-as-pinch source for the simulator is a separate dev tool (TIN-24) |
| Debug and experimental key blocks (head-offset recall, profiling toggles, light mode toggles, canvas cycling) | `SketchControlsScript.cs:1168-1283,4335-4416` | Developer-only |
| Sketch origin tool | `Tools/SketchOriginTool.cs` | Replaced by room anchoring and the recentre action |
| Scene radial fence (`MakeValidScenePose` room bounds) | `SketchControlsScript.cs:2290-2392` | The headset's boundary is system-level; deliberate DEV-5. Scale clamps are kept |
| Demo mode key map, Tiltasaurus, IRC and YouTube chat widgets, Google Drive and Poly commands in `GlobalCommands` | `InputManager.cs:217-222`; `SketchControlsScript.cs:39-141` | Not input; other analysts' areas or shut-down services |
| Controller console on the wrist | `Input/ControllerConsoleScript.cs` | Replaced by toasts and the ornament (UI analyst) |
| External camera for mixed-reality capture | `externalcamera.cfg`, `binding_vive_tracker_camera.json` | Tracker-based MR capture; not applicable |
| Wand pad swipe to cycle tools | `GUI/SketchSurfacePanel.cs:250-318` | Disabled in 6-DoF upstream (`:252`) |
| Flight/fly tool | none | Upstream has none |

---

## 4. Implementation notes

### 4.1 Which Plume files change

| Area | Files |
|---|---|
| Tool system | New `PlumeTools` target (spec 1.4) with `Tool`, `ToolSystem`, `Pointer`, `PointerManager` ports; `Paint/StrokeController.swift` shrinks to the free-paint tool plus a live-stroke adapter |
| Input pipeline | `Packages/PlumeCore/Sources/PlumeInput/InputFrame.swift` (v2 per spec 1.5.1), new `InputRouter`, `InputClaims`, `ReplayInputSource`, `SpatialEventSource` in the app target; `App/Plume/Rendering/RenderSession.swift` (installs sources next to `ARKitTracking`), `App/Plume/PlumeApp.swift` and `PaintLayerConfiguration.swift` (`onSpatialEvent` on the `LayerRenderer`) |
| World grab | `RenderEngine.swift` (new command `setScenePose`; split `worldFromTbRoom` into TB scene scale, unit factor and fit scale), `TwoHandTransform.swift` (wrapped by a state machine, spec 8.1), `GestureDetectors.swift` (fist consumer) |
| Pressure and orientation | `StrokeController.swift` (pointer synthesis, pressure, timestamps), `HandBrushEstimator.swift` (pre-roll ring) |
| Size model | `App/Plume/AppModel.swift` (square-root size01), `PaintSettings.swift` |
| Eraser and friends | `PlumeRender` batch store (subset bounds and buffer access for BVH), `SketchModel/Commands.swift` (SelectCommand, DuplicateSelectionCommand, FlipSelectionCommand, GroupStrokesCommand), `Sketch.swift` (selection canvas, sketch clock) |
| Accessories | `ARKitTracking.swift` (add `AccessoryTrackingProvider`), new `AccessoryInputSource` (GameController plus ARKit), `Plume.entitlements` / `project.yml` (spatial gamepad capability per research/05, unverified) |

### 4.2 Exact values a porter needs

| Value | Number | Source |
|---|---|---|
| Unit | 1 unit = 10 cm | `App.cs:42` |
| Default pointer angle | 25 degrees (0-90 slider; 0 forced for the pen) | `PointerManager.cs:84`; `GUI/PointerAngleSlider.cs:26`; `InputManager.cs:883-889` |
| Pointer rotation | `attachRotation x Euler(0,180,0)` | `FreePaintTool.cs:50,101` |
| Trigger range | 0.15 to 0.8 (Logitech 0 to 1) | `VrControllers.cs:33,36` |
| Grip range | 0.15 to 0.8 (Knuckles and Cosmos 0.25 to 0.8); Rift analog-to-binary 0.9 | prefabs; `Main.unity` |
| Stick size scale | x 0.025, per frame, times 0.5 times tool scalar 1.5 | `VrSdk.cs:484-486`; `SketchControlsScript.cs:1133-1135`; `FreePaintTool` prefab |
| Size haptic detent | every 0.2 of size01 (up 0.08 s, down 0.06 s) | `Main.unity` FreePaint, Eraser |
| Undo/redo hold | 0.5 s before repeat, then every 0.15 s | `SketchControlsScript.cs:299-300`; `Main.unity` |
| World scale clamp | 0.1 to 10 (x0.01 and x10 with `UnlockScale`) | `SketchControlsScript.cs:295-296,517-525` |
| World grab fade | speed 8 per second; grid colour set in prefab | `:306-307`; `Main.unity` |
| Toss | 3 m/s, pivot distance clamp 0.33 m, history 0.1 s | `:173,316-320` |
| Duplicate hold | 0.15 s; offset (0.1, 1, 0.1) / scene scale x 0.5 | `Tools/SelectionTool.cs:25`; `ClipboardManager.cs:28,47` |
| Double-tap | 0.4 s (selection); 0.25 s mono tap window | `ToggleStrokeModificationTool.cs:34`; `Main.unity` |
| Widget grab candidate cycle | 3 frames; stale GPU result 5 frames; GPU radius 0.3 | `:1456-1467,1984`; `Main.unity` |
| Stencil attract | 0.5 units, hysteresis 0.1, bucket 16 | `WidgetManager.cs:110-111,123`; `Main.unity` |
| Straight-edge | pressure 1; 16 draw-in frames; snap hold-over 0.1 s; circle gesture min size 1, begin 0.25, close 0.2, step 0.2, max angle 80 | `PointerManager.cs:28-29`; `StraightEdgeGuideScript.cs:21`; `Main.unity` |
| Snap cones | angle from +Y below 22.5 degrees snaps to 0, above 67.5 to 90, otherwise 45 | `StraightEdgeGuideScript.cs:108-131` |
| Pressure smoothing | `0.1^(distance / (0.2 m x 10 x scale))` | `GeometryBrush.cs:96,575-581` |
| Controller swap | 4 cm close, 130 degrees facing, 150 degrees velocity, 10 units/s^2, re-arm at 16 cm | `InputManager.cs:36-40` |
| Eat line input | 2 frames | `PointerManager.cs:288-304` |
| Pin cushion | show delay 0.15 s, transition 16, sectors in 1.5.2 | prefab |
| Eraser size | 0.1-0.3 units, forward 0.05, GPU time slice 0.5 ms | `Main.unity` |
| Selection size | 0.1-0.38, forward 0.1 | `Main.unity` |
| Dropper | offset 0.22, radius 0.1 | `Main.unity` |
| Teleport | speed 5, gravity -1, max Y 0.7, damping 0.25, fade 4 per second | `Main.unity` |

### 4.3 Pointer synthesis and spaces

- Upstream applies the pointer angle in controller space and then flips 180 degrees about Y, so pointer `+Z` points back toward the user. Plume's tip frame is `-Z` forward, `+Y` back of hand, converted with a conjugation by the reflection (`StrokeController.swift:241-253`), which yields `+Z` forward in canvas space. To reproduce upstream, apply the angle then the flip in canvas space (spec 2.3's `PointerSynthesis.pointerPose` does exactly this); for hands the 25 degrees is only a starting point because knuckle-to-pinch already droops (spec 2.3, SPK-01).
- World grab: upstream clamps the delta scale with `WorldTransformMinScale / xfOld.scale` (`:2160-2161`) where `xfOld.scale` is the scene scale. Plume's `WorldGrabController` copies this (`TwoHandTransform.swift:84-88`) but the engine matrix mixes in `0.1` and the sketch fit scale; the controller must receive the TB scene scale only. Yaw-only uses `Vector3.up` (`:2174`), identical in both handedness conventions.
- Upstream offsets each grab point by the controller's grip attach point with `x = 0` (`:2143-2147`) so the grab pivot sits on the grip; Plume uses palm centres, which is the equivalent.
- Control-point timestamps must be sketch time (TIN-15); the load path in `StrokeGenerator.regenerate` is unaffected.

### 4.4 Pinch-to-paint versus gaze+pinch UI selection on visionOS (deliverable 5)

These are implementation notes derived from `docs/adr/0007-unified-input-frame.md`, `docs/specs/input-ui-tools-spec.md` 1.6, and the code. Anything about system behaviour is from research/04 and 05 and is **unverified on device** (spikes SPK-01 and SPK-04 are not done).

1. **Two independent pinch detectors run at once.** The system detects the pinch, finds the gaze target and delivers an indirect event to whatever is under gaze (a SwiftUI window, or a CompositorServices tracking area if an `onSpatialEvent` handler is registered). Plume's own detector reads the hand joints (`StrokeController.swift:119`) and never sees or consumes the system event. A pinch looking at the Studio window therefore clicks the window and, if the hand is raised, also paints; a pinch to paint while the eyes rest on a window control clicks the control. There is no API to cancel a system pinch, so the app must (a) keep windows out of the painting field (dismiss, or dock to the non-dominant side), (b) arbitrate on its own side.
2. **ADR 0007's rule needs the event.** "A pinch whose spatial event carries a `trackingAreaIdentifier` is UI and never paints" (`InputFrame.swift:81-84` implements `isUIClaimed`) requires registering `onSpatialEvent` on the `LayerRenderer`. Nothing in `PlumeApp.swift`, `PaintLayerConfiguration.swift` or `RenderSession.swift` does. The event arrives on the main actor; the render thread consumes it through a ring (spec 1.5.4), so a UI claim reaches the paint decision one or more frames after the custom pinch fires.
3. **Arbitration window and pre-roll are one design.** Because the custom detector fires first, the spec holds an activate in `pendingActivate` for `uiArbitrationFrames` (default 2) and back-fills the start from pose history if no UI event arrives (spec 1.6 item 3, 3.2). Plume starts geometry immediately at the began frame (`StrokeController.swift:123-126`) so there is nothing to retract; either delay the start by the window, or start provisionally and discard without a commit (upstream has a precedent for discarding a provisional stroke: `PointerManager.cs:764-775`). The discard path already exists: `shouldDiscard`/numVerts checks at `StrokeController.swift:205-209`, and `endActive` returning without a commit.
4. **System pinch as the paint trigger is the alternative.** If SPK-04 shows `onSpatialEvent` delivers non-area pinches reliably, using `.active` events with `trackingAreaIdentifier == nil` as the trigger removes the race entirely (research/04 section 3.2) but loses the custom detector's thresholds and gives no middle-pinch or fist.
5. **Non-dominant hand.** The spec assigns the non-dominant pinch to context click (straight-edge snap, selection toggle, duplicate) and to the two-hand-pinch grab fallback (within 200 ms). A gaze+pinch UI click with the non-dominant hand during a stroke would also look like a snap. Use the claim: a non-dominant pinch whose spatial event carries a tracking area is UI and must not be read as a context click.
6. **The palette and the pinch share a hand.** Pinching on a wrist palette control with the dominant hand must not start a stroke: the spec's poke-zone eat (spec 1.6 item 4: fingertip within 60 mm in front of the palette plane and inside its bounds plus 20 mm) and the tracking-area claim cover gaze+pinch and poke respectively. The lap guard does neither.
7. **Gaze is never exposed.** `selectionRay` exists only at pinch begin (research/04 line 32), so "looking at a control" cannot be tested before the pinch. The decision is made at the began frame, with a window.
8. **Hand tracking and system gestures.** Palm-up Home and hand-flip Control Center gestures can fire near a wrist palette (spec risk R4, unverified). The pinch detector's curl and palm-normal data (`HandPose.swift:49-86`) is the input for the palm-up and facing rules the palette placement logic already encodes (`PalettePlacement.swift:198`).
9. **Background and focus.** Strokes must end when the immersive space closes or the app is backgrounded (spec 3.5); today the `placed` flag is the only guard (`StrokeController.swift:105-108`).

### 4.5 Other gotchas

- Upstream tool-size changes are **per frame, not per second** (`SketchControlsScript.cs:1133-1135`); at 90 Hz and full stick it is about 1.7 size01 per second, at 72 Hz about 1.35. A port should scale by `dt` and pick a fixed rate (decide one; this changes feel by device).
- `UpdateCommandHold` clears `LastHeldInput` when it fires (`ControllerInfo.cs:276-280`) and the callers guard on `LastHeldInput != null` before asking again (`SketchControlsScript.cs:1636-1646`, `SelectionTool.cs:90-99`), so one press yields one duplicate. A port that drops the guard would repeat the duplicate every `ButtonHoldDuration` while the input stays down.
- Undo/redo upstream require `m_PanelManager.GazePanelsAreVisible()` (`:1394,1403`): with the wand panels hidden (for example while a tool hides panels) the buttons do nothing. For hands this condition should become "palette visible or ornament reachable".
- Redo is blocked by the brush hand grabbing the world and undo by the wand hand (`:1395,1404`), and both by Activate held (`:1396,1405`) and by the group-toss animation (`:1397,1406`).
- `EatToolScaleInput` is called after every stroke end (`PointerManager.cs:786`), after duplicate (`SketchControlsScript.cs:3912`), after toggling selection (`SelectionTool.cs:115`) and after reset (`:2268`); it keeps the thumb's incidental movement from resizing the brush.
- Intersection tools return `AllowsWidgetManipulation == !IsHot` (`StrokeModificationTool.cs:249-251`): while erasing you cannot grab widgets.
- Stale GPU intersection: a hit can reference a stroke already moved or deleted; guard on `subset.m_ParentBatch == null` (`BaseStrokeIntersectionTool.cs:216-229`). A CPU BVH has no such latency, but the same guard is still needed for grouped strokes moved by an earlier hit in the same frame.
- `Recolor` skips strokes already the target colour and reports "no repaint" (`RepaintTool.cs:111-116`); undo grouping per press is Plume's DEV-1, not upstream.
- Tool prefab values live in `Main.unity`, not in the C# defaults (for example `m_TimeSliceInMS` default 1.0 in code, 0.5 in the scene; `m_PointerForwardOffset` differs per tool).
- Tests that exist for this area: `PlumeInputTests` (filters, detectors, estimator, two-hand maths), `PaintingTests` (scripted pinch, commit equals regenerated geometry, undo, dominant hand, lap, disabled, cursor, additive brush), `PaletteTests` (palette logic only). There are no tests for pressure, orientation, timestamps, claims, tools or world grab.

---

## 5. Open questions for the product owner

1. **Eraser size.** Spec 7.3 says 0.1-0.8 dm; the upstream prefab is 0.1-0.3 units with default 0.2 (1-3 cm). Which range does the eraser (and selection orb 0.1-0.38) get with imprecise hands?
2. **Paint trigger.** System pinch or custom pinch (spec Q1)? It decides whether `onSpatialEvent` is mandatory, whether pre-roll is needed, and how a pinch on the Studio window is told apart.
3. **Studio window during painting.** Should the window auto-dismiss, dock out of the painting field, or stay? It currently competes with the paint pinch for gaze.
4. **Hands and pressure.** Constant, speed-derived (spec formula), or both selectable? Tilt Brush users expect pressure-sensitive strokes with controllers; hands cannot supply it.
5. **Pointer angle for hands.** 25 degrees (upstream) or the SPK-01 measured value; and should the 0-90 slider ship?
6. **Mirror.** Undoable or not (spec Q7, upstream records `SymmetryWidgetVisibleCommand`)? Is a fixed plane through the canvas origin acceptable for v1, given upstream's plane is a grabbable widget?
7. **Undo and redo in scene.** Palette buttons only, or also hand gestures (for example a non-dominant two-finger tap or swipe)? Upstream has dedicated wand buttons.
8. **One-hand world move.** Upstream has none; the spec adds it as P1. Keep it? Does it risk conflicting with fist-as-widget-grab?
9. **Accessory priority.** Is Muse (stylus-grade control and pressure) or PS VR2 Sense first? Both are P1 here; Muse gives pressure and precision, Sense gives full button parity with Tilt Brush.
10. **Sense face-button mapping.** The spec uses non-dominant face buttons 1 and 2 for undo and redo; confirm which physical buttons, and whether the stick click should be the context click.
11. **Teleport.** Is it needed at all outside `.full` immersion, since users can walk? Spec 7.5 keeps it P2.
12. **Handedness persistence and swap.** Persist the dominant hand? Support an in-scene swap gesture for two Sense controllers (upstream disables it for the pen)?
13. **Timestamps.** Confirm the sketch clock (absolute sketch time in ms) for control points before more strokes are saved with stroke-relative values.
14. **Camera and thumbnail tools.** Is a MultiCam equivalent wanted, or is the system screenshot and a share sheet enough? A save-icon (thumbnail) flow is still needed by the sketchbook.
