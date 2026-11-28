# 04 · Interaction, tools, widgets and UI

Scope: what users can do in Tilt Brush, how they do it, and how that maps to Apple Vision Pro on visionOS 26.

**Rendering constraint (decided by the user):** painting happens in an `ImmersiveSpace` that hosts a **CompositorServices `CompositorLayer` rendered with Metal**. That rules out RealityKit inside the painting scene, so none of `InputTargetComponent`, `CollisionComponent`, `HoverEffectComponent`, `ViewAttachmentComponent` or `AnchorEntity(.hand/.accessory)` is available there. Every in-scene interaction (hit-testing, hand-attached palette, gizmos) is ours to build. SwiftUI windows can still sit beside the immersive space.

Source root (read-only), abbreviated `SRC`: `.../scratchpad/tb-src/Assets/Scripts/`. Citations below are relative to that folder as `path:line`.

Unverified platform details are marked **VERIFY**.

---

## 0. TL;DR

* **The original model maps almost one-to-one onto "dominant hand plus non-dominant hand".** Tilt Brush is built around a *Brush* controller (trigger paints, stick sets size, ray clicks UI) and a *Wand* controller (wears the panel ring, swipe rotates it, pad does undo/redo). Both grips together move, rotate (yaw only) and scale the world. Keep this mental model.
* **Recommended input design: "hands first, accessory-enhanced", behind one logical command layer.**
  * We re-create the original `SketchCommands` abstraction (`InputManager.cs:52-88`) as a per-frame `InputFrame`, fed by four sources:
    * ARKit `HandTrackingProvider` (predicted joints)
    * CompositorLayer `onSpatialEvent` (system gaze+pinch, with `selectionRay`, `inputDevicePose` and the visionOS 26 `trackingAreaIdentifier`)
    * `GCController` / `GCStylus` buttons and analog values
    * ARKit `AccessoryTrackingProvider` poses
  * With hands only:
    * Dominant pinch paints.
    * A Metal-rendered palette floats beside the non-dominant wrist, replacing the wand panel ring.
    * You can look at it and pinch (system hover highlight comes from tracking areas), or poke it directly with a fingertip.
    * Two closed hands ("fists" act as the grip button) move, rotate and scale the world.
  * With a Logitech Muse, you get real pressure and haptics.
  * With PS VR2 Sense controllers, you get the original Touch layout almost verbatim. Hand tracking is off in that mode, so UI uses our own aim-ray.
* **UI split:**
  * *In-scene Metal UI*, kept deliberately tiny: the hand palette (brushes, color, size, core tools, undo/redo), the quick radial menu, the brush cursor and the widget gizmos.
  * *SwiftUI windows and ornaments*: Sketchbook, Settings, Media import, Environment/Lighting, Export/Share, Help. These are list- and text-heavy, need system pickers, and get accessibility for free.
* **Gaze is never available to the app.** We get the gaze ray only at pinch-begin (`selectionRay`), plus system-drawn hover on our tracking areas. Head pose, hand joints and accessory poses are available, so design around those.
* **MVP:** hands-only painting in passthrough with:
  * a curated brush set, color, size, eraser, undo/redo
  * a single-plane mirror
  * two-hand world grab and reset
  * Save/Load/New in a SwiftUI Sketchbook window, with autosave and thumbnails
  * a complexity meter and onboarding

  P1 adds Muse/PSVR2, selection, straight edge, stencils, reference images, environments in progressive/full immersion, room anchoring and export. See §5.

---

## 1. Feature inventory

Priority key:
* **P0** = MVP
* **P1** = first major update
* **P2** = later
* **Drop** = not ported (obsolete service, debug-only, or superseded by visionOS)

Enum sources:
* tools: `Tools/BaseTool.cs:20-46` (`ToolType`)
* panels: `GUI/BasePanel.cs:64-99` (`PanelType`)
* global commands: `SketchControlsScript.cs:39-141` (`GlobalCommands`, dispatched in `IssueGlobalCommand` at `SketchControlsScript.cs:3501`)

Many commands are wired to buttons only through prefabs, which are not in the clone. Their handler `case`s are still in the dispatcher.

### 1.1 Core painting

| Feature | What it does | Source | Prio | Reason |
|---|---|---|---|---|
| Free paint tool (default tool) | Paints at the brush-controller attach point. Pressure = analog trigger ratio. Stencils can magnetize the pointer. | `Tools/FreePaintTool.cs:51-70` (pressure `:68`), `:89-98` | **P0** | The product. With bare hands, pressure becomes constant or speed-derived (see §3). |
| Brush size | Brush-hand thumbstick/touchpad X adjusts size, with haptic detents every 10%. | `SketchControlsScript.cs:1109-1144`, `InputManager.cs:605,777`, `Tools/FreePaintTool.cs:105-125` | **P0** | Essential. Hands: palette slider, plus an optional size gesture (P1). |
| Undo / Redo | Wand pad left/right (X/Y on Touch). Holding repeats. Blocked while painting. | `SketchControlsScript.cs:1340-1360,1391-1407`, `Input/ControllerInfo.cs:166-168,190-192` | **P0** | Essential. Becomes palette buttons, plus controller buttons. |
| Eraser | A sphere at the brush tip deletes strokes it touches (async GPU intersection), with a haptic tick per hit. | `Tools/EraserTool.cs:65-91`, `Tools/BaseStrokeIntersectionTool.cs` | **P0** | Essential editing. |
| Default-tool toggle | App button (B/Y) returns to the paint tool. | `SketchControlsScript.cs:1299-1306` | **P0** | Becomes the palette's "brush" button. One-tap back to painting is core UX. |
| Pointer angle | User-set angle of the brush relative to the controller. | `PointerManager.cs:449`, `GUI/PointerAngleSlider.cs` | P1 | Matters for controllers and stylus. With hands, use a sensible fixed offset. |
| Straight edge | Draws a line between stroke start and end. A circle gesture cycles Line → Circle → Sphere. Pad click while drawing snaps to 0/45/90°. Optional length meter. | `PointerManager.cs:370-375,796-822`, `StraightEdgeGuideScript.cs:25-30,48-63,106`, `SketchControlsScript.cs:3633,3799` | P1 | Loved by users. Needs a "snap" modifier, which with hands means a non-dominant pinch. |
| Auto-simplification / stroke-simplification slider | Reduces control points to save memory. | `SketchControlsScript.cs:3685`, `GUI/StrokeSimplificationSlider.cs` | P1 (internal) | Keep the algorithm (perf). Hide the UI. |
| Drafting visibility | Global visible / transparent / hidden mode for the "drafting" brush (guide lines). | `SketchControlsScript.cs:149-153,3562-3575,4319` | P2 | Niche pro feature. |
| Sketch playback on load | Strokes animate in on load. | `Playback/*`, `SketchControlsScript.cs:3478` | P1 | Delightful, cheap once the renderer streams strokes. |
| Sketch-surface tool, 3DoF viewing, mono tools (BrushNColor / ColorSelection / BrushSelection / BaseSelection) | Desktop/2-DoF modes: draw on a plane with a mouse. | `Tools/SketchSurfaceTool.cs`, `Tools/BaseSelectionTool.cs:20` ("monoscopic mode only") | **Drop** | Not applicable to Vision Pro. |

### 1.2 Color

| Feature | What it does | Source | Prio | Reason |
|---|---|---|---|---|
| Color picker | 2D field plus slider. Five modes: HS-L polar, SV-H rect, SL-H triangle, HL-S polar, HS-logV polar. | `Util/ColorPickerUtils.cs:39-48`, `GUI/ColorPicker*.cs` | **P0** (one mode) | Ship one mode (SV-H rect is easiest to hit with a finger) on the palette. Other modes P2. |
| Recent / custom color swatches | Recent-colors strip. | `GUI/CustomColorPalette.cs`, `GUI/CustomColorPaletteStorage.cs` | **P0** | Cheap, high value with imprecise hand input. |
| Dropper | Samples brush *and* color from a stroke, or color from a reference image. | `Tools/DropperTool.cs:129-190` | P1 | Useful. Gaze+pinch on a far stroke with `selectionRay` makes a nice "remote dropper". |
| Color-space toggle | Cycles picker modes. | `GUI/ColorSpaceToggle.cs` | P2 | |

### 1.3 Brush picker

| Feature | What it does | Source | Prio | Reason |
|---|---|---|---|---|
| Brush panel (paged grid) | Paged grid of brush icons. Stick or swipe pages, with a haptic per page. | `GUI/BrushGrid.cs:281`, `GUI/BrushTypeButton.cs`, `BrushCatalog.cs` | **P0** | Becomes the palette's "Brushes" tab. The brush subset depends on the geometry/shader reports. |
| Experimental brushes / Brush Lab | Extra brushes and a lab panel (experimental builds). | `SketchControlsScript.cs:3990`, `PanelType.BrushLab/BrushExperimental` | **Drop** (P2 maybe) | Experimental-only. |
| Audio-reactive brushes ("Music", AudioVisualization) | FFT of system audio drives shader uniforms. | `VisualizerManager.cs:20-76`, `SketchControlsScript.cs:3655,3930` | P2 | visionOS cannot capture other apps' audio (**VERIFY**). Mic or in-app music only. |

### 1.4 Environment and lighting

| Feature | What it does | Source | Prio | Reason |
|---|---|---|---|---|
| Environment presets | Skybox, env geometry and lights per preset. Undoable. | `EnvironmentCatalog.cs`, `Environment.cs`, `Commands/SwitchEnvironmentCommand.cs` | P1 | Only meaningful in progressive or full immersion. MVP default is passthrough. |
| Backdrop: sky colors A/B, fog color and density, custom skybox | | `GUI/BackdropButton.cs:22-26`, `GUI/FogDensitySlider.cs`, `GUI/SkyboxControl.cs`, `GUI/UnlockSkyboxButton.cs` | P1 | SwiftUI window with live preview. |
| Lights panel | Two directional lights plus ambient, with gizmos you drag. Undoable. | `GUI/LightsPanel.cs:21-26,416`, `GUI/LightGizmo.cs`, `LightsControlScript.cs` | P1 | Strokes need lights even in passthrough. Ship a fixed preset in P0 and the editor in P1. |
| Disco mode | Animated random light colors. | `LightsControlScript.cs:49-66`, `SketchControlsScript.cs:3824` | P2 / Drop | Easter egg. |
| HDR / LDR lighting | Legacy toggles. | `GlobalCommands.LightingHdr/Ldr` | **Drop** | |

### 1.5 Selection and transform

| Feature | What it does | Source | Prio | Reason |
|---|---|---|---|---|
| Selection tool | Orb at the brush tip toggles select/deselect (pad click). Double-tap ends selection. Selected strokes move to the selection canvas. | `Tools/SelectionTool.cs:19-110`, `Tools/ToggleStrokeModificationTool.cs:33-34,226-232`, `SelectionManager.cs` | P1 | Core "advanced" editing. |
| Grab selection | Grip inside the selection bounds moves/rotates/scales it, like any widget. | `Widgets/SelectionWidget.cs`, `SelectionManager.cs:384-423` | P1 | |
| Duplicate | Hold pad/A while touching or grabbing the selection. | `Tools/SelectionTool.cs:89-98`, `SketchControlsScript.cs:3900-3913`, `ClipboardManager.cs:42` | P1 | Becomes a palette button plus a "pinch with the other hand while holding". |
| Toss to delete | Release a widget or selection faster than 3 m/s and it is hidden (undoable). | `SketchControlsScript.cs:316-320`, `Widgets/GrabWidget.cs:442-458,683-695` | P1 | Physical and delightful. Works with hand velocity. |
| Select all / invert / flip (mirror) selection, group/ungroup | | `SketchControlsScript.cs:3976-3989,3931`, `SelectionManager.cs:635-707` | P1 (select all, delete) / P2 (rest) | |
| Recolor / Rebrush / Repaint tools | Orb repaints touched strokes with the current color and/or brush. | `Tools/RepaintTool.cs:20-21,111-121` | P1 | Cheap once intersection exists. |
| Pin tool / pin widgets | Pinned widgets can't be grabbed accidentally. Trigger while grabbing toggles. | `Tools/PinTool.cs`, `SketchControlsScript.cs:1623,1734-1760`, `WidgetPinScript.cs` | P2 | Fewer widgets in MVP, so less need. |
| Layers / canvas-grab mode | Experimental multi-canvas: move one canvas instead of the scene. | `SketchControlsScript.cs:647-659,1180-1192`, `SceneScript.cs` (`m_LayerCanvases`) | P2 | Users want layers. Note it is experimental-only in this codebase. |
| Save selection as model | | `SketchControlsScript.cs:3365,3935` | P2 | |
| Sketch-origin tool | Sets the reset spawn point. | `Tools/SketchOriginTool.cs:19-40`, `SketchControlsScript.cs:3661` | **Drop** | Replaced by room anchoring (§4). |

### 1.6 Guides / stencils

| Feature | What it does | Source | Prio | Reason |
|---|---|---|---|---|
| Stencils: Cube, Sphere, Capsule, Ellipsoid | The enum also lists Plane, Cone, Cylinder, InteriorDome and Pyramid, but only these 4 are implemented. Grabbable, axis-locked non-uniform scaling. The brush magnetizes onto the surface. | `WidgetManager.cs:25-35,681-777,829`, `Widgets/*Stencil.cs`, `SketchControlsScript.cs:1776-1810` | P1 | Strong feature for hand painting: snapping compensates for jitter. |
| Toggle guides visible / disabled | | `SketchControlsScript.cs:3796`, `Commands/StencilsVisibleCommand.cs` | P1 | |
| **New:** real-world surfaces as stencils | Paint onto a detected table or wall using ARKit plane detection / scene reconstruction. | (new) | P2 | Mixed-reality native and compelling, but needs extra providers. |

### 1.7 Mirror / symmetry

| Feature | What it does | Source | Prio | Reason |
|---|---|---|---|---|
| Single-plane mirror | A second pointer reflected across a grabbable plane widget. | `PointerManager.cs:36-41,572-606,619-653,655-695`, `Widgets/SymmetryWidget.cs` | **P0** | Signature feature, cheap. P0 is a fixed plane at the sketch center. A movable widget is P1. |
| Four-around-Y | Four pointers rotated about the widget's Y axis. | `PointerManager.cs:635-645,666-684` | P1 | |
| Summon mirror | Brings the mirror widget to the user. | `SketchControlsScript.cs:3976`, `PointerManager.cs:612` | P1 | |
| DebugMultiple | Debug-only offset copies. | `PointerManager.cs:40,686-694` | **Drop** | |

### 1.8 Media import

| Feature | What it does | Source | Prio | Reason |
|---|---|---|---|---|
| Reference images | Image widgets from the user's Media folder. Grab, scale, toss. Dropper can sample them. | `Widgets/ImageWidget.cs`, `ReferenceImageCatalog.cs`, `ReferencePanelImageTab.cs` | P1 | Use SwiftUI `PhotosPicker` / `fileImporter` in a window, then place the image in the scene. |
| 3D models (OBJ/FBX, Poly) | Model widgets. | `Widgets/ModelWidget.cs`, `FbxReader.cs`, `ReferencePanelModelTab.cs` | P2 | USDZ/glTF via ModelIO. Poly is gone. |
| Video | Video widgets. | `Widgets/VideoWidget.cs`, `ReferencePanelVideoTab.cs` | P2 | |
| Poly panel (browse Google Poly) | | `GUI/PolyPanel.cs`, `SketchControlsScript.cs:3938-3955` | **Drop** | Service shut down. |

### 1.9 Camera / capture

| Feature | What it does | Source | Prio | Reason |
|---|---|---|---|---|
| Multi-cam: Snapshot, AutoGif, TimeGif, Video | Handheld virtual camera on the brush hand. | `MultiCamCaptureRig.cs:20-26`, `Tools/MultiCamTool.cs:37-62` | Snapshot P1, GIF/Video P2 | visionOS already has system capture (top button, recording). In-app snapshots matter for clean, UI-free renders. |
| Auto thumbnail / save-icon framing | Best-guess camera for the sketch thumbnail. A manual tool exists too. | `SketchControlsScript.cs:3391-3476`, `Tools/SaveIconTool.cs` | **P0** (auto) / Drop (manual tool) | Sketchbook needs thumbnails. |
| Camera paths | Knots for position, rotation, speed and FOV. Record and preview. | `Tools/CameraPathTool.cs:20-27`, `Widgets/CameraPath*.cs`, `SketchControlsScript.cs:4113-4131` | P2 | Pro feature, large UI surface. |
| DropCam (spectator camera) | Desktop-mirror camera: Stationary, SlowFollow, Wobble, Circular. | `Widgets/DropCamWidget.cs:29-36`, `SketchControlsScript.cs:3675` | **Drop** | Use visionOS mirroring/AirPlay. Possibly P2 via a Mac companion. |
| Watermark, post-effects toggles | | `SketchControlsScript.cs:3995-3999` | **Drop** | |

### 1.10 Files, sharing, cloud

| Feature | What it does | Source | Prio | Reason |
|---|---|---|---|---|
| Save / Save new / Load / New / Delete | Plus memory and complexity confirmations on load. | `SketchControlsScript.cs:3506-3546,3576-3612,3815-3821,4001-4064,4180` | **P0** | SwiftUI Sketchbook window with autosave. |
| Sketchbook sets: User, Curated, Liked, Drive | | `Save/SketchCatalog.cs:19-24`, `GUI/SketchbookPanel.cs` | User P0, bundled showcase P1, Liked/Drive **Drop** | Use iCloud Drive via Files instead of Google Drive sync. |
| Export (JSON, FBX, USD, OBJ, STL, VRML) | | `Export/Export.cs:120-175` | P1 | The file-format agent owns formats. UI is `fileExporter` / ShareLink. |
| Upload to Poly / Sketchfab, login, Google Drive sync | | `Sharing/VrAssetService.cs:34-38`, `SketchControlsScript.cs:3828-3899` | Poly/Drive **Drop**, Sketchfab P2 | |
| **New:** SharePlay co-painting | | (stub `Multiplayer.cs`) | P2+ | |

### 1.11 Labs, experimental, social

| Feature | Source | Prio | Reason |
|---|---|---|---|
| Tiltasaurus (Pictionary-style prompt game) | `Tiltasaurus.cs`, `GUI/TiltasaurusPopUpWindow.cs` | P2 | Fun with SharePlay. |
| IRC / YouTube / Twitch chat widgets | `SketchControlsScript.cs:3723-3744`, `BaseChatScript.cs` | **Drop** | |
| View-only (hide all UI) | `SketchControlsScript.cs:3665-3671` | P1 | Trivial. Great for showing work. |
| Teleport (parabola, bounds) | `Tools/TeleportTool.cs:20-60,103-110` | P2 (full immersion only) | In mixed reality you walk, and world-grab covers the rest. |
| Advanced-mode toggle, floating panels, reset panels | `SketchControlsScript.cs:3915-3929,3657`, `GUI/PanelManager.cs:649-731` | **Drop** (as such) | One mode only. Advanced functions move to windows and tabs. |
| Pin cushion (quick tool radial on the brush hand) | `GUI/PinCushion.cs:52-90`, `SketchControlsScript.cs:1031-1066` | P1 | Becomes the hand "quick menu". |
| Profiling, auto-profile, Testing panel, demo mode, export-listed/render-path batch modes | `SketchControlsScript.cs:3956-3970`, `GUI/TestingPanel.cs`, `DemoManager.cs` | **Drop** | Use Instruments and debug menus. |
| Timeline scrub commands | `InputManager.cs:68-71` | **Drop** | |

### 1.12 Settings and app

| Feature | Source | Prio | Reason |
|---|---|---|---|
| Settings panel: quality, simplification, pointer angle, about, credits, FAQ, ToS, privacy, release notes | `PanelType.AppSettings`, `SketchControlsScript.cs:3688-3793,4080-4099` | P1 (P0: handedness only) | SwiftUI Settings window. |
| Intro tutorial and contextual promos | `Tutorials/TutorialManager.cs:19-50`, `Tutorials/PromoManager.cs` | **P0** (hands-specific 3-step onboarding), P1 hints | Gestures must be taught. |
| Controller swap ("bump" gesture) | `InputManager.cs:36-40,695-740`, `SketchControlsScript.cs:1146-1163` | **P0** as a handedness setting plus auto-detect | Use `AccessoryAnchor` held chirality for accessories. |
| Complexity meter / memory warning / memory exceeded | `TiltMeterScript.cs`, `SketchControlsScript.cs:4065-4079`, `PanelType.MemoryWarning` | **P0** | Vertex budget on Vision Pro is real. |
| Accounts, ToS gates, Quest sideloading, show sketch folder, quit | `SketchControlsScript.cs:3754-3771,4100-4109,3280` | **Drop** | Use system Files and system app lifecycle. |

---

## 2. The original interaction model

### 2.1 Roles

* There are two logical controllers, **Brush** (dominant) and **Wand** (non-dominant), set by `InputManager.ControllerName`.
* `InputManager.GetCommand*` scopes each logical command to one role (`InputManager.cs:584-688`).
* `ControllerInfo` maps commands to abstract `VrInput`s (`Input/ControllerInfo.cs:143-208`; enum in `Input/VrInput.cs`).
* Each SDK maps `VrInput` to hardware. For Oculus Touch see `Input/OculusControllerInfo.cs:60-97`:
  * `Button04`/`Button01`/`Button06` → A/X
  * `Button02`/`Button03`/`Button05` → B/Y
  * Grip → HandTrigger
* **Swapping hands:** knock the controllers together. `HasSwapGestureCompleted` checks distance < 4 cm, opposed forward vectors > 130°, opposed velocity > 150°, and acceleration (`InputManager.cs:36-40,695-740`). Swap is disabled when a Logitech pen is present.
* `DetectLogitechVrPen.cs:26-71` force-assigns the pen to the Brush role. That precedent applies directly to the Logitech Muse.
* `OculusHandTrackingManager.cs` is misnamed: it only updates *controller* poses before cull (`:30-65`). **The original has no hand-tracking input at all.**

### 2.2 Mapping (Touch / Vive)

| Logical command | Hand | Physical (Touch) | Source |
|---|---|---|---|
| Activate: paint, use tool, click UI | Brush | Trigger (analog → pressure) | `ControllerInfo.cs:145-146,177-178`, `FreePaintTool.cs:55-68` |
| Scale: brush/tool size | Brush | Thumbstick touch + X | `ControllerInfo.cs:153-154`, `InputManager.cs:605` |
| WandRotation: rotate panel ring | Wand | Thumbstick touch + X | `ControllerInfo.cs:149-150`, `PanelManager.cs:763-812` |
| Undo / Redo (hold repeats) | Wand | X / Y (pad left/right on Vive) | `ControllerInfo.cs:166-168,190-192`, `SketchControlsScript.cs:1340-1360` |
| ToggleDefaultTool (tap) / ShowPinCushion (hold) | Brush | B / Y (app button) | `ControllerInfo.cs:162-163,196`, `SketchControlsScript.cs:1031-1066,1299-1306` |
| MenuContextClick: straightedge snap, widget rotation snap | Brush (or the grabbing hand) | A / X (pad click) | `PointerManager.cs:370-373`, `GrabWidget.cs:953-959` |
| ToggleSelection / DuplicateSelection (hold) | Brush | A / X | `ControllerInfo.cs:204-206`, `SelectionTool.cs:89-104` |
| WorldTransformReset (while gripping) | Either | A / X | `ControllerInfo.cs:198`, `SketchControlsScript.cs:2259-2271` |
| Grip: grab widget, or world with both | Either | Grip | `SketchControlsScript.cs:1480-1583,2089-2134` |
| PinWidget (while grabbing) | Grabbing hand | Trigger | `ControllerInfo.cs:200-201`, `SketchControlsScript.cs:1623,1734` |
| Teleport (teleport tool) | Brush | Trigger | `ControllerInfo.cs:194-195` |

### 2.3 Panels: the wand ring

* Fixed panels sit on **three panes 120° apart around the wand's main axis** (`PanelManager.cs:418-421`).
* Placement is in `SetPanelXfFromWand`: radius, per-panel attach angle and Y offset, rotated about `wand.forward` (`PanelManager.cs:1487-1500`). It runs every frame from `LockPanelsToController` (`:1442-1485`).
* **Rotation:**
  * Touchpads use swipe with inertia and decay (`UpdateSwipeRotate` `:905-934`, velocity in `LockPanelsToController`).
  * Thumbsticks use 120° snaps with a "jiggle" settle (`UpdateSnapRotate` `:814-903`).
  * There are haptic detents every 20° on touchpads (`:936-948`).
* **Alt modes:** Sketchbook, Settings, Camera, BrushLab and MemoryWarning replace the ring with a large panel on the wand. A big swipe dismisses it (`:763-812`, `SetAltPanelXfFromWand` `:1502-1516`).
* **Pointing:**
  * The brush-controller ray (`m_GazeControllerRay` from the brush attach point, `SketchControlsScript.cs:1068-1092`) is cast against panels, combined with a head-view check.
  * While a panel is "active", painting is suppressed, the pointer is hidden, and the trigger clicks buttons (`RefreshCurrentGazeObject` `:2479-2700`, `UpdateActiveGazeObject` `:2709-2786`).
  * Holding the wand grip hides panels (`:2116-2118`).
* **Advanced mode:**
  * Adds more panels.
  * Lets panels be pulled off the wand to float, with attach/detach haptics (`PanelManager.cs:649-731,1225-1235`).
  * Enables the pin cushion (`SketchControlsScript.cs:1056-1066`).
  * Turning it off strips stencils, camera paths and symmetry (`:3915-3929`).

### 2.4 Two-handed world grab

* **Both grips are required.** The world moves only when `nGrabs == 2` (`SketchControlsScript.cs:2107-2134`). A single grip in empty space does nothing in this version except show grab visuals.
* **Math:**
  * `MathUtils.TwoPointObjectTransformation` takes the previous and current grip transforms of both hands and the old scene pose.
  * It uses `rotationAxisConstraint: Vector3.up`, so **yaw only** (`:2163-2186`).
  * The scale delta is clamped to the world range **0.1×–10×**, or 0.001×–100× with the `UnlockScale` flag (`:295-296,517-524`).
  * `SceneScript.Pose` additionally forces upright, clamps scale to 1e-4…1e4 (`SceneScript.cs:59-80`) and pushes the room back inside the scene's hard radial bounds (`MakeValidScenePose`, `SketchControlsScript.cs:2371-2393`).
* **Feedback:**
  * A cyan ground grid fades in during a two-hand transform (`:2214-2223`).
  * A world-grab audio loop tracks scale speed (`:2177-2183`).
  * Grab line visuals per state (`Input/ControllerGrabVisuals.cs:20-27`).
* **Reset:** press A/X (pad) while gripping. The screen fades to black, the pose snaps to identity (or the saved transform) and fades back (`:2259-2271`, `UpdateWorldTransformReset` `:2058-2087`).
* **Skybox:** rotates with the scene (`:2273-2280`).
* **Brush shaders:** they get `xf_CS` / `xf_I_CS` (scene pose) as globals every frame (`:860-866`).

### 2.5 Widgets (images, models, stencils, mirror, selection, camera, lights)

* **Proximity grab:**
  * Each frame, the nearest candidates per hand are found (`WidgetManager.RefreshNearestWidgetLists` `WidgetManager.cs:995`), refined by GPU intersection alternating brush and wand frames (`SketchControlsScript.cs:1458-1469`).
  * Entering or leaving grab range gives a haptic tick (`GrabState.SetHadBestGrabAndTriggerHaptics` `:373-390`).
* **Two-hand grab:** scales uniformly, or along an inferred locked axis for stencils (`:1767-1857`). It buzzes at the size limits (`:1846-1849`).
* **Snapping:** pad held while grabbing snaps rotation to 90° increments (`GrabWidget.cs:953-967`).
* **Toss:** release velocity ≥ 3 m/s hides the widget (`GrabWidget.cs:442-458`).
* **Groups:** grouped items grab together via the selection widget (`SketchControlsScript.cs:1521-1526,1555-1560`).

### 2.6 Haptics in the original

Haptics are short buzzes (`InputManager.cs:812-830`) on:
* widget range enter/exit
* brush-size detents (`FreePaintTool.cs:110-124`)
* panel-ring detents (`PanelManager.cs:944`)
* panel attach/detach (`:979,1234`)
* brush-page flip (`GUI/BrushGrid.cs:281`)
* eraser/repaint hits (`EraserTool.cs:66`, `RepaintTool.cs:54`)
* select/deselect and pin toggles (`SelectionTool.cs:73`, `PinTool.cs:90`)
* symmetry toggle (`SketchControlsScript.cs:3630`)
* size limits during two-hand scale
* pinning (`:1736-1739`)

Haptics are a *confirmation channel* everywhere. With bare hands they must be replaced by spatial audio plus visual ticks.

---

## 3. Mapping to Vision Pro input (CompositorServices + Metal)

### 3.1 What input we actually get in a CompositorLayer immersive space

1. **ARKit `HandTrackingProvider`** (Full Space only):
   * full joint skeleton per hand, chirality, tracked state
   * `handAnchors(at:)` returns predicted anchors for a target time (visionOS 2+). **VERIFY** the exact signature and rate on 26. Apple says hands are tracked "even faster" in visionOS 26 (WWDC25-289).
   * This is the only continuous source for a bare-hand brush pose.
2. **ARKit `WorldTrackingProvider`:**
   * `queryDeviceAnchor(atTimestamp:)` gives head pose (needed for rendering anyway)
   * `WorldAnchor` for persistence
   * **Head direction is available; eye gaze is not.**
3. **`onSpatialEvent` on the `LayerRenderer`** (set in the `CompositorLayer` closure, WWDC23-10089). Each `SpatialEventCollection.Event` carries:
   * `kind`, `phase`, `chirality` (**VERIFY**)
   * `selectionRay`: gaze ray at pinch start, visionOS 1+
   * `inputDevicePose`: pinch pose updated through the drag (**VERIFY** for layer events)
   * **visionOS 26:** `trackingAreaIdentifier`, the tracking area under gaze at pinch, or `nil`

   Known issues reported by developers:
   * `location` is reported as (0,0) for layer events.
   * Event rate dropped from about 90 to 22 Hz after background/foreground cycles.
   * A 26.0 release note mentions wrong `location` after hover effects are disabled.
4. **Tracking areas and system hover (visionOS 26, WWDC25-294):**

   ```swift
   let area = drawable.addTrackingArea(identifier: id)
   area.addHoverEffect(.automatic)
   ```

   * Write `area.renderValue` into color attachment 1.
   * Set `configuration.trackingAreasFormat = .r8Uint`. Apple says that allows ≤ 255 concurrent areas. The sample shader uses `uint16_t`, so a 16-bit format may exist (**VERIFY** `supportedTrackingAreasFormats`).
   * MSAA requires a custom tile "mode" resolve.
   * **The system draws the gaze highlight out-of-process. The app never learns where the user looks.**
   * Not supported in the Simulator.
5. **GameController:**
   * `GCController` with `productCategory == GCProductCategorySpatialController` (PS VR2 Sense), and `GCStylus` (Logitech Muse), observed via `GCControllerDidConnect` / `GCStylusDidConnect`.
   * Haptics via `device.haptics?.createEngine(withLocality:)` (CoreHaptics).
   * Requires the "Spatial Gamepad" capability (`GCSupportedGameControllers` / SpatialGamepad, **VERIFY** key names) and an accessory-tracking usage string.
6. **ARKit `AccessoryTrackingProvider`** with `Accessory` built from the GC device:
   * `AccessoryAnchor` has held chirality, tracking state, and named locations.
   * PS VR2 locations: `aim`, `grip`, `grip surface`. Muse: `aim` only.
   * `.predicted` mode for low latency (can overshoot) or `.continuous` mode for accuracy.
   * Re-run the session when accessories connect or disconnect, since they may connect after `run()`.

Platform facts that shape the design:
* **When PS VR2 controllers are active, hand tracking is turned off** and the controllers take over system navigation (AppleInsider, **VERIFY** inside a Full Space that runs `HandTrackingProvider`).
* PS VR2 advanced haptics and adaptive triggers are **not** supported.
* Muse has a pressure-sensitive tip, a force-sensing side button for in-air variation, and haptics.
* A forum report on 26.3 says **the PS VR2 trigger does not fire the spatial event on CompositorServices tracking areas, while a hand pinch does.** Controller UI must therefore use our own aim-ray hit-testing.

### 3.2 (a) Bare hands

**Painting trigger.** There are two candidate sources, so prototype both in week 1:
* **System pinch:** `onSpatialEvent` `.active` with `trackingAreaIdentifier == nil`.
  * Robust, system-tuned pinch detection, consistent with the rest of visionOS.
  * Gives us one source of truth that separates "this pinch is a UI click" (tracking area hit) from "this pinch paints".
  * Risk: which pinches are delivered to a layer, and how fast.
* **Custom pinch:**
  * Thumb-tip to index-tip distance with hysteresis (e.g. close < 1.5 cm, open > 3 cm, tuned), requiring both joints tracked.
  * Needed anyway for secondary gestures the system does not report (middle-finger pinch, fist).

Recommendation:
* Use the system pinch as the paint trigger when it proves reliable, and fall back to custom detection.
* Always take the *pose* from predicted `HandAnchor`s sampled at the frame's presentation time:
  * position = pinch midpoint plus a small forward offset
  * orientation from the index-finger chain
* Keep a ~100 ms pose history so the stroke starts where the pinch began. The original already keeps 0.1 s of control-point history (`SketchControlsScript.cs:173`).

**Latency and smoothing:**
* Render with `frame.predictTiming()` and `optimalInputTime`, and sample hand anchors at the predicted display time.
* Apply a One-Euro filter on the brush tip, tuned per brush. Ribbon brushes need orientation smoothing too.
* Prediction overshoot on fast flicks is visible on thin brushes. Clamp extrapolation.

**Occlusion and dropouts:**
* Hands leave the camera field of view when low at the hip or far to the side. Fingertips are occluded when the palm faces away or the hands cross.
* Rules:
  * Dropout < ~100 ms: interpolate.
  * Longer: end the stroke cleanly, never bridging a gap.
  * Show a "lost tracking" tint on the cursor.
* The palette is poked from the front, so the dominant fingertip stays visible.

**No pressure:**
* Default to constant pressure.
* Optional "speed → pressure" mode.
* Pinch-aperture pressure is unreliable. Avoid it except as an experiment.

**Brush size:**
* Palette slider (P0).
* P1 gesture: middle-finger pinch on the dominant hand, then drag up/down. Show a ring preview and a detent tick sound every 10%, mirroring `FreePaintTool.cs:110-124`.

**Grip without a grip button:**
* Use a **closed hand (fist: middle, ring and little fingers curled)** as "grip". This keeps pinch free for paint and UI, and the two never conflict.
* Fallback setting: "two-hand pinch" (both hands pinch within 200 ms, not over UI) for users whose fists track poorly.
* **VERIFY** curled-finger tracking reliability on device.

**System gesture conflicts:**
* Since visionOS 2, looking at an upturned palm shows the Home affordance, and flipping the hand shows Control Center.
* Do **not** summon our palette with a palm-up pose. Anchor it beside the wrist with the hand in a relaxed, palm-sideways pose.
* Consider `.persistentSystemOverlays(.hidden)` in the Full Space (**VERIFY** that it suppresses the hand Home affordance).

**Fatigue:** allow painting with hands low but still in view, and offer world-scale-down instead of reaching.

**Feedback instead of haptics:**
* Spatial audio clicks for detents, grab and release, and UI presses.
* Cursor ring color and brightness changes.
* Small particle "ticks" on eraser hits.

### 3.3 (b) PS VR2 Sense controllers and Logitech Muse

**PS VR2 Sense ≈ Oculus Touch.** Port the original mapping almost verbatim. Button names and aliases are **VERIFY**: Apple says each controller has a thumbstick and 7 buttons, 6 usable by apps, with capacitive touch on 5.

| Logical | Dominant controller | Non-dominant controller |
|---|---|---|
| Activate + pressure | R2/L2 trigger analog value | (pin while grabbing) |
| Grip | R1/L1 | R1/L1 |
| Size / page | Stick X (size) | Stick X: palette tab paging (snap, like `UpdateSnapRotate`) |
| Undo / Redo | n/a | Face button 1 / 2 (hold repeats) |
| Default tool (tap) / quick menu (hold) | Face button 2 | n/a |
| Context click: snap, select toggle, duplicate, world reset while gripping | Face button 1 or stick click | Same while gripping |
| UI pointing | **Our own ray from the `aim` location**, hit-tested against palette and widgets; trigger clicks | Palette rides on the `grip` location, like the wand ring |

* Hand tracking is off in this mode, so there is no fist grip and no poke. That is fine, because this *is* the original design.
* Haptics: CoreHaptics on `GCController.haptics`, transient taps for every original buzz site (§2.6).

**Logitech Muse:**
* Dominant-hand only, `aim` = tip. The `DetectLogitechVrPen` precedent forces the pen to the Brush role. Here we read `AccessoryAnchor` held chirality instead.
* Pressure:
  * On a physical surface: the tip force.
  * In the air: the force-sensing side button as an analog "trigger" → `PointerPressure`.
* Other buttons: quick menu / undo (**VERIFY** button set and `GCStylus` input element names).
* Haptics: `GCStylus.haptics` (CoreHaptics) for detents and confirmations.
* The non-dominant hand stays a tracked bare hand with the palette, poke, gaze+pinch, and fist as grip. **VERIFY** that hand tracking stays on with a stylus connected. Two-hand world grab becomes "stylus side button + other hand's fist", or a fist with the free hand plus a stylus button.
* This is likely the best painting experience on the platform, so make it a P1 headline.

### 3.4 (c) UI surfaces: SwiftUI windows and ornaments vs in-scene Metal UI

**What is impossible in the painting scene:**
* `ViewAttachmentComponent`
* hand-anchored SwiftUI
* RealityKit hover and collision

Windows are world-placed by the user or system and cannot follow a hand. **VERIFY** what visionOS 26 window placement and "snap to surface" APIs allow for a utility window near the user, and how windows depth-composite against our Metal content in a Full Space.

| Surface | Lives in | Why |
|---|---|---|
| **Hand palette** (Brushes / Color / Tools tabs, size slider, undo/redo, brush-home button) | **Metal, beside the non-dominant wrist** (or the PS VR2 grip) | Must track the hand at display rate. Used constantly while painting. Successor to the wand ring. |
| Quick radial menu (pin-cushion successor) | Metal, at the dominant hand | Hold-and-release flow. |
| Brush cursor, size preview, eraser/selection orbs | Metal | Per-frame. |
| Gizmos: mirror plane, stencils, selection bounds, straight-edge guide and meter, light gizmos, widget handles | Metal | Spatial objects. |
| Toasts ("Mirror on", "Saved") | Metal near the hand, or a SwiftUI window | Original used `ControllerConsoleScript` / info cards. |
| **Main "Studio" window and ornament** (save, new, tool, mirror, undo/redo, view-only, open Sketchbook) | SwiftUI window plus bottom ornament | Fallback for every in-scene action. Accessibility (VoiceOver, Switch Control, Dwell) works here and never in Metal UI. |
| Sketchbook (grid, open, rename, delete, duplicate) | SwiftUI window | Lists, text, thumbnails, system share. |
| Settings, Help/onboarding, About/licenses | SwiftUI windows | |
| Media import (images, later models) | SwiftUI (`PhotosPicker`, `fileImporter`), then the item appears in the scene | System pickers only exist in SwiftUI. |
| Environment / backdrop / lights editor | SwiftUI window with live preview (P1). Light gizmos stay in-scene. | Many sliders, color wells. |
| Export / Share | SwiftUI `fileExporter` / `ShareLink` | |

**Cost of our own immersive UI toolkit.** Minimum viable kit:
* textured quads with rounded-rect SDF
* SF Symbols and labels rasterized to an atlas (`ImageRenderer` → `CGImage` → `MTLTexture`, or CoreText; MSDF text later)
* a tiny declarative layout (fixed grids, rows, tabs)
* components: button, toggle, slider, 2D color field, paged grid
* hit-testing: ray-vs-plane for gaze-pinch, `selectionRay` and controller aim; sphere-vs-plane for fingertip poke, with a press depth and release hysteresis
* a tracking-area render-value pass with an MSAA tile resolve
* a focus/press state machine
* audio feedback

Estimate (unverified): **~4–6 engineer-weeks** for a polished P0 palette and radial, plus ongoing cost per new control. Mitigations:
1. Keep the in-scene set tiny. Anything list- or text-heavy goes to SwiftUI.
2. Author icons and labels in SwiftUI and rasterize them, so we never build a text-layout engine.
3. Budget tracking areas: one area per palette *control* plus one per grabbable widget. The color field and sliders are one area each, with a continuous value from the hit point. Stay well under 255.
4. Every palette action also lives in the SwiftUI Studio ornament, so accessibility does not depend on the Metal UI.

**Gaze limitation, and the concrete rules that follow:**
* The original activated panels by pointing and in-view checks, and showed hover descriptions (`SketchControlsScript.cs:2479-2700`). We cannot drive anything from gaze. Instead:
  * **Hover visuals:** system hover via tracking areas (automatic). For poke, use our own "finger near" highlight, since we know fingertip positions.
  * **Tooltips:** no gaze tooltips. Show the label on poke-hover (fingertip within ~3 cm) or on press-and-hold.
  * **Continuous controls (color field, sliders):** hit point from `selectionRay` at pinch-begin, then deltas from `inputDevicePose`. Or drag directly with a fingertip.
  * **Remote picking** (dropper, select a far widget): `selectionRay` at pinch-begin, raycast by us against widgets and strokes. Strokes use our CPU BVH or GPU intersection; strokes are not tracking areas because there are too many.
  * **"Which panel is in front":** use head pose from `DeviceAnchor`, which is allowed.
* **Pinch disambiguation rule:**
  * A pinch whose spatial event carries a `trackingAreaIdentifier` is a **UI or widget** action and never starts a stroke.
  * Any other dominant pinch paints.
  * This is the visionOS equivalent of the original "pointing at a panel suppresses painting".

### 3.5 Recommended design: one logical layer, three device profiles

```
HandSource (ARKit hands, predicted) ┐
SpatialEventSource (onSpatialEvent) ├─► InputRouter ─► InputFrame { brushPose, wandPose,
ControllerSource (GCController +    │                   activate, pressure, grip[2], scaleDelta,
   AccessoryAnchor aim/grip)        │                   undo, redo, quickMenu, context,
StylusSource (GCStylus + Anchor)    ┘                   uiRays[], uiEvents(trackingAreaID) }
                                                 ─► UISystem (palette, radial, gizmos) first,
                                                    then ToolSystem (port of BaseTool API),
                                                    then WorldGrab / WidgetGrab (port of UpdateGrab*)
```

* `InputFrame` deliberately mirrors `InputManager.SketchCommands` (`InputManager.cs:52-88`), so tool logic ports one-to-one.
* The **active profile** is chosen by connected devices and held chirality:
  * Hands
  * Muse + hand
  * PS VR2 pair
* The router enforces the original "eat input" semantics, which avoid accidental double actions: `EatGrabInput`, `EatToolsInput` and friends (`SketchControlsScript.cs:566-573`).

**Hands-only mapping (P0 unless noted):**

| Action | Gesture |
|---|---|
| Paint / use tool | Dominant index pinch, not on a tracking area |
| Click palette / UI / widget | Look at it and pinch (system hover), **or** poke it with a fingertip |
| Brush size | Palette slider. P1: dominant middle-pinch + vertical drag. |
| Undo / Redo | Palette buttons, hold to repeat. P1: radial menu entries. |
| Back to brush | Palette brush button (the old `ToggleDefaultTool`) |
| Move/rotate/scale world | Both hands closed (fist) → two-point transform, yaw only, ground grid. Fallback setting: two-hand pinch. |
| Reset world | Palette "Recenter sketch" button, with a fade. P1: both fists held still for 1 s. |
| Grab widget (near) | Fist inside the widget. Two fists to scale (axis-lock for stencils). Throw to delete (P1). |
| Grab widget (far) | Gaze+pinch on the widget's tracking area, then drag with `inputDevicePose` (P1) |
| Palette visibility | Visible while the non-dominant hand is raised, facing roughly toward the head (not palm-up). Hidden when that hand makes a fist (mirrors wand-grip-hides-panels) or drops. Palette tabs replace ring rotation. |
| Quick menu (P1) | Dominant middle-pinch and hold → radial at the hand, move, release |
| Straight-edge snap, widget rotation snap (P1) | While painting or grabbing, pinch with the *other* hand |

---

## 4. World manipulation, scene graph and mixed reality

### 4.1 Two-hand grab on visionOS

* **Port the math, not the UI.** Port `MathUtils.TwoPointObjectTransformation` with the yaw-only constraint and the scale clamp (`SketchControlsScript.cs:2160-2186`, `295-296`, `517-524`).
* **Grab points per profile:**
  * Hands: palm centers when fists close (stable joints), not fingertips.
  * PS VR2: the `grip` location.
  * Muse + hand: stylus `aim` + palm.
* Low-pass the grab points. Scale jitter is the most visible artifact with hands.
* Add hysteresis on fist detection (~150 ms) so a momentary dropout doesn't release the world.
* **Keep:** the ground-grid fade (`:2214-2223`), the grab audio loop, and the scale readout ("1.0×") near the midpoint between the hands.
* **New (P1): one-hand world translate** with a single fist in empty space. The original required two grips. One-hand translate is expected on visionOS and cheap.
* **Drop** the room-in-fence constraint (`MakeValidScenePose`). Keep the scale clamps and the upright guarantee from `SceneScript.Pose` (`SceneScript.cs:59-80`).

### 4.2 Scene transform → our Metal scene graph

There is no `Entity` hierarchy in the painting scene. Use explicit `TrTransform`-style nodes: translation, rotation, **uniform** scale.

```
Room / ImmersiveSpace origin (floor under user at space open)
└─ [optional] WorldAnchor  (room pin, §4.4)
   └─ ScenePose  (T, yaw-only R, uniform S) ← world grab writes here   (SceneScript.Pose)
      ├─ Environment geometry; skybox rotated by ScenePose.rotation  (:2273-2280)
      ├─ MainCanvas.LocalPose ─ strokes (canvas space), widgets (images, stencils, mirror)
      ├─ SelectionCanvas.LocalPose ─ selected strokes/widgets while grabbed
      └─ Layer canvases (P2)                                            (CanvasScript.cs:74-103)
Room-space: brush cursor, gizmo handles in use, toasts
Hand-space: palette (non-dominant wrist), radial (dominant hand)
```

* Per draw: `M = room_from_scene · scene_from_canvas · canvas_from_object`. Per eye: the drawable's view and projection with the device anchor.
* Keep `xf_CS` / `xf_I_CS` as per-frame uniforms so ported brush shaders keep working (`SketchControlsScript.cs:860-866`).
* Units: Tilt Brush works in decimeters internally (`App.METERS_TO_UNITS`). The geometry and file-format agents own the conversion, but the input layer should hand tools poses in *canvas* units.
* If we later ship a RealityKit **viewer** (a shared-space volume for browsing), the same tree maps directly:
  * `AnchorEntity(.world)` / WorldAnchor → `sceneRoot` Entity (Transform with uniform scale) → canvas Entity → stroke `ModelEntity`s.

### 4.3 Passthrough by default; environments as opt-in immersion

* **Default `.mixed` immersion.**
  * Metal can render with passthrough since visionOS 2 (**VERIFY** the CompositorLayer mixed configuration and how upper-limb visibility composites hands over our content).
  * Strokes are lit by a fixed light preset in P0.
* **`.progressive`** (Metal support new in visionOS 26):
  * Needs the `.layered` layout, a stencil attachment, and `drawableRenderContext.drawMaskOnStencilAttachment`.
  * Lets the Digital Crown dial in a Tilt Brush environment around the sketch.
* **`.full`:** the classic environment experience. Teleport (P2) only makes sense here.
* Environments switch through a SwiftUI picker. Switching immersion style is a space-level change, which may need closing and reopening the space (**VERIFY** `immersionStyle(selection:)` live switching with a CompositorLayer).

### 4.4 Anchoring sketches to the room

* **Persist placement with `WorldAnchor`:**
  1. On "Pin to room" (P1, opt-in), create a `WorldAnchor` at the scene origin and add it to `WorldTrackingProvider`.
  2. Store `anchorID` and `anchorFromScene` in the sketch's metadata sidecar (coordinate with the file-format agent; do not break `.tilt` compatibility).
  3. On load, if the anchor reappears in `anchorUpdates` / `allAnchors`, set `room_from_scene = room_from_anchor · anchorFromScene`. Otherwise use the default placement.
* **Default placement (unpinned):**
  * The ImmersiveSpace origin is at the floor below the user, which matches Tilt Brush's floor-origin canvas (`Coords.cs:21-24`).
  * Put the sketch center about 1 m in front of the user's head yaw, floor-aligned.
* **World grab while pinned** edits `anchorFromScene`. Re-anchor on release (cheap) to limit drift.
* **Recentering:** a long press on the Digital Crown re-origins the space. Recompute the default placement unless the sketch is pinned (**VERIFY** the notification path in a Full Space).
* **P2:** shared world anchors for SharePlay co-painting (**VERIFY** visionOS 26 API).

---

## 5. MVP scope and roadmap

### P0: MVP, "paint in your room with your hands"

1. **Space and rendering:** Mixed-immersion CompositorLayer space. A SwiftUI Studio window plus ornament launches and controls it.
2. **Painting:**
   * Hands-only pinch painting with a predicted hand pose, smoothing, ~100 ms pre-roll, and a clean stroke end on tracking loss.
   * Pinch disambiguation via tracking areas.
3. **Hand palette (Metal):**
   * Brushes tab: a curated subset from the geometry/shader reports.
   * Color tab: SV-H field, hue slider, recent swatches.
   * Size slider.
   * Tools: Paint, Eraser, Mirror on/off, Undo, Redo, Recenter.
   * Interaction: gaze+pinch with system hover, and fingertip poke.
4. **World:** two-fist world grab (move, yaw, scale 0.1–10×) with ground-grid and audio feedback, plus Recenter with a fade.
5. **Mirror:** single-plane mirror at the sketch center.
6. **Files:**
   * Sketchbook window: New, Save (autosave), Open, Delete, auto-thumbnails.
   * Open `.tilt` from Files.
   * Memory and complexity meter with a load-time warning.
7. **Settings:** handedness, palette side, pressure mode (constant / speed), grip mode (fist / two-hand pinch).
8. **Onboarding:** three steps (pinch to paint, palette, two-fist grab), modeled on `IntroTutorialState` (`Tutorials/TutorialManager.cs:39-50`).
9. **Architecture:** the `InputRouter` / `InputFrame` abstraction is in place, so accessories drop in later.

### P1: "the real Tilt Brush toolset"

* **Logitech Muse:** pressure, haptics, buttons. **PS VR2 Sense:** full original mapping, aim-ray UI, haptics.
* Selection tool, grab selection, duplicate, delete, toss-to-delete, recolor/rebrush, dropper (including remote dropper via `selectionRay`).
* Straight edge (line/circle/sphere) with other-hand snap.
* Stencils (cube, sphere, capsule, ellipsoid), magnetization, guide visibility toggle.
* Four-way symmetry, movable mirror widget, summon mirror.
* Reference images via PhotosPicker / Files.
* Quick radial menu, size gesture, one-hand world translate.
* Environments, backdrop and lights editor; progressive and full immersion.
* Pin to room (WorldAnchor).
* Export (glTF/USDZ first) and share. In-app snapshot. View-only. Playback-on-load. Bundled showcase sketches.

### P2: "pro and social"

* Camera paths and video/GIF capture.
* 3D model and video import.
* Layers, pin tool, group/ungroup, invert/flip selection, save selection as model.
* Real-surface stencils (plane detection / scene mesh).
* SharePlay co-painting with shared anchors. Tiltasaurus.
* Audio-reactive brushes.
* Teleport in full immersion.
* Sketchfab upload.
* Drafting visibility, extra color-picker modes.

### Drop

Poly / Google Drive / accounts, chat widgets, DropCam, debug, profiling and testing panels, demo mode, mono/desktop tools, advanced/basic modes and floating panels, sketch-origin tool, HDR/LDR toggles, watermark and post-effects toggles, Quest sideloading.

---

## 6. Risks and open questions

1. **Bare-hand stroke quality.** Jitter, latency, dropouts and no pressure could make painting feel worse than on Quest controllers.
   * Mitigation: prediction, One-Euro filtering, pre-roll, stencils.
   * Make Muse support an early P1 headline.
   * Build a **week-1 device spike** comparing system-pinch and custom-pinch triggers.
2. **`onSpatialEvent` semantics in a CompositorLayer.** Unknowns: which pinches are delivered, `location` = 0, `inputDevicePose` availability, event-rate drop after backgrounding, chirality.
   * Mitigation: spike plus Feedback reports. Our own hand-tracking path is the fallback for everything except tracking-area hits.
3. **In-scene UI toolkit cost and accessibility.**
   * Mitigation: tiny palette, SwiftUI for everything else, every action duplicated in the Studio ornament.
4. **Gesture conflicts:**
   * the system palm-up Home and Control Center gestures
   * paint vs UI pinch
   * fist detection reliability

   Mitigation: palette pose not palm-up, the tracking-area rule, and a grip-mode setting.
5. **Two input worlds.** PS VR2 disables hand tracking, and its trigger does not fire spatial events on tracking areas (26.3 report).
   * Mitigation: the aim-ray UI path, and every command reachable from controller buttons.
6. **Tooling.**
   * Tracking areas and hover, accessory tracking and hand tracking do not work in the Simulator, so this is device-only work.
   * Per prior notes, the local Mac (Darwin 22 / macOS 13) is too old to build for visionOS 26. A newer Mac is required.
7. **Frame pacing couples to input latency.**
   * Mitigation: honor `optimalInputTime` and keep CPU stroke generation off the critical path. Coordinate with the renderer report.

**VERIFY list (consolidated):**
* `handAnchors(at:)` signature and rate on 26
* `SpatialEventCollection.Event.chirality` and `inputDevicePose` for layer events, and which pinch kinds reach a CompositorLayer
* `supportedTrackingAreasFormats` (r8 vs r16, 255-area cap)
* PS VR2 button names and aliases in GameController, and whether hand tracking is off inside our Full Space
* `GCStylus` input element names (tip force, side-button force) and hand tracking while the stylus is connected
* Info.plist keys for spatial gamepad and stylus
* CompositorLayer `.mixed` configuration and upper-limb compositing
* live immersion-style switching
* `.persistentSystemOverlays(.hidden)` effect on the hand Home affordance
* window placement near the user in a Full Space, and window-vs-Metal depth compositing
* recentering events
* shared world anchors in 26
* audio capture limits for audio-reactive brushes

### External sources consulted

* Apple, WWDC25-289 "Explore spatial accessory input on visionOS": https://developer.apple.com/videos/play/wwdc2025/289/
* Apple, WWDC25-294 "What's new in Metal rendering for immersive apps" (tracking areas, hover, progressive, render quality): https://developer.apple.com/videos/play/wwdc2025/294/
* Apple docs, `SpatialEventCollection.Event.trackingAreaIdentifier` (visionOS 26): https://developer.apple.com/documentation/swiftui/spatialeventcollection/event/trackingareaidentifier
* Apple docs, `SpatialEventCollection.Event.selectionRay`: https://developer.apple.com/documentation/swiftui/spatialeventcollection/event/selectionray
* Apple sample, "Tracking accessories in volumetric windows": https://developer.apple.com/documentation/arkit/tracking-accessories-in-volumetric-windows
* Apple Developer Forums: PS VR2 button quirks https://developer.apple.com/forums/thread/804722 · Hover effects with Compositor Services and PS VR2 https://developer.apple.com/forums/thread/811727 · Metal gesture locations https://developer.apple.com/forums/thread/756179
* AppleInsider, how PS VR2 Sense controllers work on Vision Pro: https://appleinsider.com/articles/25/06/12/how-psvr2-sense-controllers-work-on-apple-vision-pro
* 9to5Mac, what Logitech Muse can and can't do: https://9to5mac.com/2025/10/24/heres-what-the-first-spatial-stylus-for-apple-vision-pro-can-and-cant-yet-do
* UploadVR, visionOS 26 announcement: https://www.uploadvr.com/visionos-26-announced-apple-vision-pro-wwdc25/
