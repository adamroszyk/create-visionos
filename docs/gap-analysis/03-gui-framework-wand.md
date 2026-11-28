# Gap analysis 03: GUI framework and the hand-anchored "wand" panel system (prefix `GUF`)

Scope: how UI exists in space and attaches to the hands. Panel *contents* (brush grid, colour picker, sketchbook, lights, camera and so on) belong to other analysts; where a panel is only an instance of the framework it appears here as a row in the inventory.

Conventions:
- Upstream paths are relative to `TiltBrush/` (pinned at c5fb867), Plume paths to `plume-visionos/`. A bare `Main.unity:NNNN` means `Assets/Scenes/Main.unity`.
- One Unity unit (u) is 10 cm. Millimetres are given in brackets where it helps. Upstream scene/prefab values were read from the YAML, not from the C# defaults.
- Plume status words: **Done** (implemented and reachable in the app), **Partial** (reachable but incomplete), **Stub** (code exists in PlumeCore and is unit-tested on the Mac, but nothing in `App/Plume` or `PlumeRender` calls it, so the user-visible behaviour does not exist), **Missing**, **Wrong** (implemented incorrectly). No row is Done: the only thing in this area that works on a headset today is hand-pose acquisition, which has no upstream counterpart.
- Everything about Plume was checked by reading the working tree on 2026-10-09. Nothing was built or run. Anything that needs a headset is marked VERIFY.

---

## 1. Upstream scope

### 1.1 What the slice contains

| Area | Files | Role |
|---|---|---|
| Panel framework | `Assets/Scripts/GUI/BasePanel.cs` (1,379 lines), `PanelManager.cs` (2,108), `ModalPanel.cs`, `Widgets/PanelWidget.cs` | A panel is a prefab with a mesh, a flat `MeshCollider` for pointing, a box `Collider`, a `UIComponentManager` and a `PanelWidget` (grabbing, detaching). `PanelManager` owns the registry, the wand ring, modes and layout persistence. |
| Component framework | `UIComponent.cs`, `UIComponentManager.cs`, `UIComponentDescription.cs`, `BaseButton.cs`, `BaseSlider.cs`, `PopUpWindow.cs`, `PagingPopUpWindow.cs`, `PanelFlair.cs`, `AdvancedPanelDiskLayout.cs`, `PinCushion*.cs` | Focus and press state machine per component, tooltip ("description") objects, popups, quick menu. 105 scripts in `GUI/` (15,515 lines). |
| Pointing and arbitration | `SketchControlsScript.cs` (4,416 lines; UI parts at 1068-1163, 2479-2793, 2985-3057), `InputManager.cs` (957) | Picks the active panel with the brush-hand ray, drives `BasePanel.UpdatePanel`, hides the brush while pointing at UI. |
| The wand | `Input/ControllerGeometry.cs` (995), `BaseControllerBehavior.cs`, `ControllerBehaviorWand.cs`, `ControllerBehaviorBrush.cs`, `ControllerConsoleScript.cs`, `ControllerMaterialCatalog.cs`, 14 geometry prefabs in `Assets/Prefabs/VrSystems/ControllerGeometries`, `HintObjectScript.cs` | Per-controller attach points, on-controller button/pad indicators, hint arrows, console. |
| Visual language | `Assets/Prefabs/Panels` (30 prefabs + `ReferencePanel/` 14), `PopUps` (42), `UIComponents` (22), `ButtonDescription*.prefab`, `Assets/Shaders/Panel*.shader`, `OutlineMesh.shader`, `BakedMeshOutline.cs`, `Assets/Fonts` (Oswald, Roboto, Roboto Mono), `Assets/Resources/Icons` (209 PNG), `Resources/AtlasCatalog.png` | Meshes, materials, icons, fonts. |
| Audio | `Assets/Audio/UI` (29 clips), `AudioManager.cs:351-575` | UI sound set. |

### 1.2 How the upstream wand ("hand") menu works

This is the answer to the seed complaint "Hand anchored menu doesn't work": the mechanism being copied.

#### 1.2.1 It is a ring of flat panels around the main axis of the non-dominant controller

- Two logical controllers: `Wand` (non-dominant, carries the panels) and `Brush` (dominant, paints and points at UI) (`InputManager.cs:42-47`). Default: wand on the left. `WandOnRight` is a player pref and can be changed by the controller-swap gesture (`InputManager.cs:30,307-344`, `SketchControlsScript.cs:1146-1163`).
- Each controller model prefab authors a transform `MainAxisAttachPoint` (`ControllerGeometry.cs:29,126`). Rift/Quest: local (0, 0.9, 0.8) u relative to the geometry root with Euler (-45°, 0°, -30° left / +30° right) (`RiftLeftControllerGeometry.prefab`, `QuestLeftControllerGeometry.prefab`; the controller object under the scaled rig has scale 0.1, so geometry numbers are in scene units). Knuckles/Cosmos: (0, 0, 0.144) u, Euler (-13°, 0°, ∓30°). WMR: (∓0.715, 0.433, 1.356) u inside a rotated container. Vive, Logitech pen and the empty geometry: (0, 0, 0.6) in their own local space and no rotation. Values read from `m_LocalPosition` / `m_LocalEulerAnglesHint` of the `MainAxisAttachPoint` transform in each prefab.
- The ring axis is `MainAxisAttachPoint.forward`. Every frame, `PanelManager.LockPanelsToController` (`PanelManager.cs:1442-1485`, called through `UpdatePanels` `:950-967` at `SketchControlsScript.cs:893,979,991,1007,1015,1022`) places every *fixed* panel with `SetPanelXfFromWand` (`PanelManager.cs:1487-1500`):

```
W      = Wand.Geometry.MainAxisAttachPoint
theta  = originAngle + panel.m_WandAttachAngle + advancedRevealSpin + originOffset     (degrees)
R      = AngleAxis(theta, W.forward)
pos    = W.position + R * ( W.up * (radius + panel.m_WandAttachRadiusAdjust) + W.forward * panel.m_WandAttachYOffset )
rot    = R * W.rotation * Euler(90, 0, 0)
```

  With `Euler(90,0,0)` the panel's local +Y lies along the wand axis and its local +Z points at the axis, so its visible face (Unity quads show their -Z side; `BasePanel.cs:676,718` use `-m_Mesh.transform.forward` as the reticle forward) looks outward. At theta = 0 a panel sits on the attach point's +up side, face outward, its up axis running along the controller axis (for a held controller this is the tray-like "on top of the controller" pose). Rotating `originAngle` swings the next panel round to face the user.
- `radius` = `m_WandRadius` = **0.85 u (85 mm)**; the admin panel uses `m_AdminPanelWandRadius` = 0.6 u and ignores the reveal spin (`Main.unity:27655-27656`, `PanelManager.cs:1483-1484`).
- Fixed panels are a *ring of three "panes"* 120° apart (`PanelManager.cs:418-421`, `WandPane.angleOffset = i * 120`). Initial `originAngle` = `m_WandPanelsDefaultOriginAngle` = 120° (`Main.unity:27661`, `PanelManager.cs:414`).
- Panel size: mesh collider 1.9 x 1.9 u (190 mm), box collider 2.4 x 2.4 x 0.5 u, reticle bounds 1.65-2.05 u (`ColorPickerPanel.prefab` MeshCollider/Collider, `m_ReticleBounds`). Buttons are 0.35 u (35 mm).

Default fixed layout (`m_WandAttachAngle`, `m_WandAttachYOffset`, `m_WandAttachHalfHeight`, `m_BeginFixed`, `m_CanBeDetachedFromWand` in `Assets/Prefabs/Panels/*.prefab`):

| Panel (PanelType) | Mode | Angle | Y offset | Half height | Detachable |
|---|---|---|---|---|---|
| Color picker (`Color`, 1) | basic + advanced | 0 | 0 | 1.0 | yes |
| Brushes (`Brush`, 2) | both | 120 | 0 | 1.0 | yes |
| Tools (`ToolsBasic`, 6) | basic | 240 | 0 | 1.0 | yes |
| Advanced tools (`ToolsAdvanced`, 24) | advanced | 240 | 0.75 | 0.8 | yes |
| Extra "More..." (27) | advanced | 240 | -0.6 | 0.6 | yes |
| Experimental (7) | advanced, experimental builds | 240 | 2.5 | 0.8 | yes |
| Admin (26) | both | 0 | -2.0 | 0.8 | **no** |
| Testing (21) | never created in the panel map | 0 | -3.2 | 1.9 | yes |
| Guides, Backdrop, Lights, Camera path, Poly, Reference, Labs, Tutorials | advanced, not fixed at start (spawned as floating panels by buttons; Tutorials cannot be fixed) | 0/120/240 | 0 or 0.75 | 0.6-1.3 | yes |
| Sketchbook (11), Settings (14), Camera (20), Memory warning (9) | alt-mode panels, never on the ring; placed by `SetAltPanelXfFromWand` | n/a | n/a | 0-1.3 | no |

Which panels exist per SDK mode and basic/advanced mode is the `m_PanelMap` array in `Main.unity` (PanelManager component, ending at line 27650): 31 prefab entries (flags `m_ModeVr`, `m_ModeQuest`, `m_ModeMono`, `m_Basic`, `m_Advanced`) indexed by the 34-value `PanelType` enum (`BasePanel.cs:63-99`; the `SketchSurface` and `AudioReactor` slots are empty). `PanelManager.Init` instantiates one basic and/or one advanced instance of each (`PanelManager.cs:363-408,454-527`). Basic mode shows Color, Brushes, Tools and Admin; advanced adds the rest.

#### 1.2.2 Summoning and dismissing: there is no gesture, panels are simply there

- Panels are visible whenever the wand is tracked and nothing hides them. `UpdateGazeObjectsAnimationState` (`SketchControlsScript.cs:1094-1107`): `PanelManager.SetVisible(m_PanelsVisibilityRequested)` if `InputManager.Wand.IsTrackedObjectValid && !ActiveTool.HidePanels() && !App.IsLoading()`, otherwise `SetVisible(false)`.
- The request flag `m_PanelsVisibilityRequested` is turned off by: wand grip pressed (world grab) `SketchControlsScript.cs:2116-2118`, app load/reset (`App.cs:1068,1253`); turned on after load, new sketch, intro (`App.cs:1108,1146,1421`, `TutorialManager.cs:176,223`). Independently, `UpdateGazeObjectsAnimationState` hides the panels while the active tool returns `HidePanels()` (`CameraPathTool.cs:429`, `SaveIconTool.cs:347`).
- Enter/exit is a scale animation: `m_MasterScale` moves by `m_TransitionSpeed` (8 per second, 125 ms) and `RefreshPanelsForAnimations` sets each panel's scale and activates/deactivates its GameObject (`PanelManager.cs:1547-1578,1715-1739,1779-1796`; `Main.unity:27657`).
- Discoverability is handled by `HintObjectScript` hint objects on the controller models (menu-panel hint, swipe hint, point-at-panels hint: `ControllerBehaviorWand.cs:33-35,57-59`, `ControllerBehaviorBrush.cs:17-27`, `HintObjectScript.cs`), driven by the tutorial and promo systems.

#### 1.2.3 Rotating the ring

`UpdateWandOrientationControls` (`PanelManager.cs:763-812`, called from `SketchControlsScript.cs:1111-1113`) reads wand pad/stick X (`WandRotation` command = pad touch or thumbstick touch, `ControllerInfo.cs:149-150`):
- **Touchpad (Vive, WMR pad) swipe** (`:905-931`): while touching, `originAngle -= delta * 200` (`m_WandPanelsRotationScalar`); the average of the last three deltas on release becomes a velocity of `-avg * 7500` degrees/s that decays by `max(1 - 10*dt, 0)` per frame and is applied by `LockPanelsToController` (`:1445-1451`). A haptic tick (0.05 s) fires every 20° of origin angle (`:933-948`).
- **Thumbstick (Rift, Quest, Knuckles, Cosmos)** `UpdateSnapRotate` (`:814-903`): before the threshold the ring follows the stick (`-x * 200 * 0.25` degrees offset). When |x| > `WandRotateJoystickPercent` 0.7 (`VrControllers.cs:37`) it snaps one pane (120°) at speed 10/s with compensation for the pre-roll, then a jiggle phase (`sin(t*60) * 2° * falloff`, decay 6/s), then a 0.1 s rest. Panel-flip sound at snap start.
- Rotation is allowed only when panels are visible and in `Standard` mode.

#### 1.2.4 Alternate "modes" replace the ring

`PanelMode` = Standard, Sketchbook, Settings, MemoryWarning, Camera, BrushLab plus the six "x to y" transition states (`PanelManager.cs:149-171`). `ToggleMode` (`:1632-1681`) cross-fades scales (`AnimateScaleToMode` `:1852-1861`, speed 8) and records the angle that faces the head (`ComputeWandPanelSketchbookOriginAngleFromHead` `:1703-1713`). The big panel is placed by `SetAltPanelXfFromWand` (`:1502-1516`) at offset (up 0.4 u, forward -0.3 u), rotation Euler(90,0,0), plus a "tease" rotation while the user swipes to dismiss (swipe sum > 0.5 closes, tease 30°, `Main.unity:27658-27660`). Memory warning cannot be swiped away.

#### 1.2.5 Pulling panels off the wand, snapping them back (advanced mode only)

- Advanced mode (`PanelManager.ToggleAdvancedPanels` `:649-731`, player pref `AdvancedMode`) enables the second set of panels, a 360° reveal spin at 1080°/s (`Main.unity:27664`), particle reveal, a sound (`AudioManager.cs:566-575`) and panel grabbing: `PanelWidget.GetActivationScore` returns -1 unless advanced mode is on and, for fixed panels, the panel faces within 70° of the gaze (`PanelWidget.cs:125-139`).
- A grabbed panel detaches (`BasePanel.WidgetSiblingBeginInteraction` `:967-978`), shows the pane visual (`WandPane.prefab`, red when there is no room) and snaps to the nearest pane with `AttachHeldPanelToWand` (`PanelManager.cs:1018-1237`): snap distance 0.8 u, sticky +25 % once attached, pane half-width 0.5 u, vertical range -3..3 plus offset 1.8 u, snap step 0.1 u with hysteresis, other panels "scoot" up or down to make room (`MovePanePanelsUpToFit` `:1239-1280`, `...DownToFit` `:1282-1322`, `ClosePanePanelGaps` `:1325-1419`), attach sound `WoodSnap`, move sound `WoodPip` (min 0.05 s apart), haptics 0.1 s on the brush hand when attach state flips and 0.04 s on the wand 0.1 s later (`:1230-1236`). Floating panels use `PanelWidget` (show 0.25 s, grab distance 1.4 u, collision radius 1.0-1.1 u, spin-in 360°, toss to dismiss) and a depenetration spring (`BasePanel.cs:1289-1340`, `PanelManager.cs:1961-1993`).
- Layout of advanced panels persists in PlayerPrefs `AdvancedLayout` (`AdvancedPanelDiskLayout.cs`), reset by `ResetAllPanels` (`PanelManager.cs:987-1008`).

#### 1.2.6 Constants table (PanelManager and SketchControls, from `Main.unity`)

| Value | Setting | Source |
|---|---|---|
| Ring radius / admin radius | 0.85 / 0.6 u | `Main.unity:27655-27656` |
| Panel enter/exit speed | 8 per s | `:27657` |
| Rotation feedback interval / scalar / velocity scalar / decay / snap rest | 20° / 200 / 7500 / 10 / 0.1 s | `:27650-27654` |
| Alt-mode offset, rotation, swipe threshold, tease | (0, -0.3, 0.4), (90,0,0), 0.5, 30° | `:27658-27663` |
| Default origin angle | 120° | `:27661` |
| Snap distance, radius adjust while held, snap step, sticky | 0.8 u, 0.25 u, 0.1 u, 25 % | `:27667-27670` |
| Pane height offset, half width, Y max/min, visual radius, max facing angle, haptic delay | 1.8, 0.5, 3/-3, 0.75, 70°, 0.1 s | `:27671-27677` |
| Highlight inactive / active colour | (0.353, 0.353, 0.353) / white | `:27684-27685` |
| Border base / outline colour | white / black | `:27686-27687` |
| Pointing: max angle ray vs panel forward / panel facing user / panel within view / reach / sticky reach / deactivate delay | 85° / 80° / 40° / 4 u (40 cm) / 6 u / 0.25 s | `Main.unity:27222-27236`, `SketchControlsScript.cs:2535-2542,2579` |
| Undo/redo hold: delay, repeat | 0.5 s, 0.15 s | `Main.unity:27260-27261` |

### 1.3 How items are targeted and activated

#### 1.3.1 Which panel is "active": `RefreshCurrentGazeObject` (`SketchControlsScript.cs:2479-2707`)

Each frame, with 6-DoF controllers:
1. The pointing ray is `m_GazeControllerRay`: origin and forward of the *brush* controller's `PointerAttachPoint` (`:1068-1092`; invalid pose parks the ray at 9,999,999). A second "active panel" ray starts 0.5 u further back (`:1088-1090`).
2. Panels are considered only if input state is Standard, the trigger (`Activate`) is not held, no widget is grabbed, the world is not being grabbed, the quick menu is closed (`bGazeAllowed` `:2483-2488`). A panel that is already active may stay active while the trigger is held (`:2501`).
3. A panel is a candidate if it is active in the hierarchy and available; a panel that is not already active must also lie within `m_GazeMaxAngleFromFacing` (40°) of the head's forward direction (`bRequireVisibilityCheck`, `:2516,2531`); its forward axis must be within 85° of the ray direction and within 80° of the head-to-panel vector (`:2535-2538`).
4. The ray is cast against `RaycastAgainstMeshCollider` (`BasePanel.cs:358-390`: ghost popup collider, popup collider, custom component colliders, then the flat 0.02 u thick mesh collider) up to 4 u (`:2541-2542`). A hit with `point.sqrMagnitude <= 0.1` is discarded, as is a hit further than the nearest grabbable widget (`:2546-2552`).
5. If nothing was hit but a panel was active, it is re-tested with the extended ray at 6 u (`:2571-2593`), which gives pointing some stickiness.
6. The nearest controller hit wins; otherwise the previous panel if still gazed at; the head-gaze path only exists for non-controller modes (`:2596-2637`).
7. A 0.25 s countdown (`m_GazePanelDectivationDelay`) keeps the panel active after the ray leaves (`:2647-2660`).
8. On change: the previous panel gets `PanelGazeActive(false)`, the new one `PanelGazeActive(true)`; the brush pointer line is disabled, the active tool is hidden (`RequestHideActiveTool(true)`), tool input is eaten on leaving (`:2672-2705`). While a panel is active `UpdateActiveGazeObject` also calls `RequestPointerRendering(false)` (`:2769`).

#### 1.3.2 Per-panel update: `BasePanel.UpdatePanel` (`BasePanel.cs:1098-1176`)

- `m_InputValid = GetCommand(Activate)` (brush trigger, `InputManager.cs:593-594`, `ControllerInfo.cs:145-146`) unless `m_EatInput` (set when a popup closes or opens, so the same press is not reused, `:1101-1104,1242`).
- The **component selection ray is not the pointing ray.** It is a perpendicular re-cast: `Ray(reticlePos - transform.forward, transform.forward)` where `reticlePos` is the UI reticle placed at the panel hit point (`:1106-1108`; reticle placed by `GetReticleTransformFromPosDir` `:673-696`). Components are therefore hit-tested in the panel plane, independent of the pointing angle.
- If a popup is open it has priority; clicking away (or pointing at it for more than `m_PopUpGazeDuration` = 0.2 s and then away) closes it (`:1110-1128,1154-1157`).
- Otherwise `UIComponentManager.UpdateUIComponents(ray, inputValid, panelCollider)` runs (`:1162`), then the flair text is set from the active component's description (`:1170-1174`).
- `UpdateState` (`:739-787`) plays the panel activate/deactivate sound (`AudioManager.cs:370-380`, min 0.25 s apart), calls `UpdateVisuals` on components only while the panel is active, and closes popups and resets components when it deactivates.
- `UpdateGazeBehavior` (`:876-911`): `m_GazeActivePercent` moves at `m_GazeActivateSpeed` 8 per s (6 on the admin panel); colour lerps from inactive grey 0.353 to white (`GetGazeColor` `:913-928`, popups pull it back down), the panel scales up by `m_GazeHighlightScaleMultiplier` 1.1, and all components get `SetColor`. The tilt-toward-pointer (`m_MaxGazeRotation` 20°) is zeroed for wand panels by `InitPanels(true)` (`PanelManager.cs:593-597`).

#### 1.3.3 `UIComponent.UpdateStateWithInput` and focus rules (`UIComponent.cs:223-269`, `UIComponentManager.cs:155-181`)

```
for each registered component, in registration order:
  if (nobody has focus || I have focus || I steal focus):
      if the perpendicular ray hits my collider (100 u max):
          first frame -> GainFocus() ; later -> HasFocus(hit)
          if input valid: first frame -> ButtonPressed(hit) ; later -> ButtonHeld(hit)
          else if I was pressed -> ButtonReleased()
          return true  (I become the manager's active object)
      else (ray left me):
          if I was pressed:
              if input still valid and m_HoldFocus and ray still on the panel collider -> ButtonHeld(hit on panel) ; return true
              else -> (ButtonReleased() if m_HoldFocus) ; m_HadButtonPress = false
          else if I had focus -> LostFocus()
  returns false otherwise -> manager calls ResetState()
after the loop: if input is valid and nothing was hit, the manager itself becomes "active"
  (prevents off-click-and-drag from starting a press)
if the trigger is up, the active object is reset.
```

- `m_HoldFocus` (default true) lets sliders keep following the ray while it leaves the control but stays on the panel; `m_StealFocus` is used by long-press-release buttons (`UIComponent.cs:55-63`, `BaseButton.cs:123-124`).
- **Buttons fire on press-down**: `BaseButton.ButtonPressed` runs `OnButtonPressed()` immediately (`BaseButton.cs:283-306`). Only `LongPressButton` and the long-press-release buttons act on release.

#### 1.3.4 Button behaviour (`BaseButton.cs`)

| State | Visual | Audio | Other |
|---|---|---|---|
| Untouched | icon at 75 % brightness (`PanelButton*.shader`), tinted by panel colour | none | |
| Hover (`GainFocus` `:320-336`) | z -0.02 u (2 mm toward viewer), scale x1.1, box collider grown by 0.2 u (`m_ZAdjustHover`, `m_HoverScale`, `m_HoverBoxColliderGrow`, `:34-37,354-372`) | `ItemHover` (`hover_button_subtle_1`, volume 0.5, `AudioManager.cs:351-355`; not replayed if already pressed) | tooltip shown |
| Pressed (`:283-306`) | z +0.05 u (5 mm into the panel; 0.02 on some prefabs) | `ItemSelect` (`button_click_ver1`, +20 dB gain, `:361-364`) | command executes now |
| Unavailable (`SetButtonAvailable(false)`) | tint x0.4 (`UIComponent.kUnavailableTintAmount` `:22`), no pop, grey tooltip | `DisabledItemSelect` (`NoButton_6`) | no command |
| Toggle active (`SetButtonActivated`) | shader `_Activated`: icon colours inverted (0.5 - c) inside a 0.425 inner frame with a white border and the mesh lifted 0.2 object-space units (`PanelButton.shader`, atlas variant `PanelButton_AtlasActive.shader`) | none | state polled from `IsCommandActive` in `UpdateVisuals` (`OptionButton.cs:64-107`) |
| Long press (`LongPressButton.cs`) | pressed pose | tap fires on release; hold > 0.3 s opens a popup | |

There is **no haptic on hover or press** in `BaseButton`; haptics exist only at the sites listed in 1.6.

#### 1.3.5 Sliders (`BaseSlider.cs`)

On press and hold the nob is moved to the hit point, clamped to +/-0.5 * mesh width, `value = x / width + 0.5` (`:86-114`); `UpdateValue` is virtual. Variants: stepped with a sound per step (`QualitySlider.cs`), power-curved property slider (`FloatPropertySlider.cs`), undoable command stream with a final command on release (`FogDensitySlider.cs`), enum-stepped (`CameraModeSlider.cs`), 0-90° (`PointerAngleSlider.cs`), video seek (`VideoPositionSlider.cs`). The slider tooltip is parented to the nob (`:48-52`).

#### 1.3.6 Popups (`PopUpWindow.cs`, `BasePanel.cs:1191-1281`)

A panel maps a `GlobalCommands` value to a popup prefab (`m_PanelPopUpMap`). `CreatePopUp` instantiates it at the panel mesh, offset along the panel normal by `m_PopUpForwardOffset` (-0.25 u = 25 mm toward viewer), parents it to the mesh, eats the current press (unless it is a long-press popup) and caches the command. If a popup already existed it is closed and a *ghost collider* of the old one stays until the ray leaves it, so a replace does not drop input. Popups scale in/out in `m_TransitionDuration` = 0.1 s (X and Y only), play `subpanel_open_ver1` on open, can be persistent, block undo/redo, and resolve through `ResolveDelayedButtonCommand(confirm, keepOpen)`. Auto-placed button rows (`m_AutoPlaceButtons`: confirm, decline, ok prefabs, width 0.5 u), paging variants (`PagingPopUpWindow.cs`: page flip scale animation 24/s) and 42 popup prefabs exist.

#### 1.3.7 Descriptions ("tooltips") (`UIComponent.cs:40-45,88-115,175-194,283-312`, `UIComponentDescription.cs`, `Config.cs:67-71,282-318`)

Types Button, Slider, PreviewCube x 1-3 lines, instantiated per component. Shown immediately on `GainFocus` (no dwell), hidden on `ResetState`. The object's Z scale animates 0 to `m_DescriptionZScale` at `m_DescriptionActivateSpeed` 12/s (83 ms); XY scale is `m_DefaultScale` 0.4235 divided by the parent's lossy scale; background width = measured text width (`TextMeasureScript`); unavailable components get a grey (0.353) description. Panel titles ("Brushes", "Tools") are `PanelDescription` texts that spring-flip open (-90° to 0°, K 4, damping 0.2, alpha = min((distance/90)^2, 1)) when the panel becomes active (`BasePanel.cs:34-47,796-874`), and a `PanelFlair` shows the current brush colour as a swatch beside the colour panel (`PanelFlair.cs:65-84`).

### 1.4 Visual language

- **Panel body:** opaque black single-sided mesh (`BlackSingleSided.mat` -> `TextureNoFog`). **Border:** `OutlineMesh.shader` (opaque, emissive = `_Color` x baked vertex colour); `BakedMeshOutline.Bake` duplicates the mesh, pushes it out along the normals, flips winding and bakes a base and an outline vertex colour. Basic-mode panels get a black border with a 0.01 u white outline, advanced-mode panels a white border with a 0.02 u black outline (the code reads `m_BorderMeshAdvWidth` for basic panels, so the field names are inverted: `BasePanel.cs:547-560`, `BakedMeshOutline.cs`). Border colour is driven by gaze percent, inactive grey 0.353 to white.
- **Buttons:** unit quads with `PanelButton` / `PanelButtonCutout` / `PanelButton_Atlas` shaders, queue AlphaTest+20, output `saturate(rgb * 0.75 * tint * a)` through `encodeHdr`. 209 icon PNGs plus a runtime icon atlas (`IconTextureAtlas.cs`, `Resources/AtlasCatalog.png`).
- **Text:** Unity `TextMesh` and TextMeshPro with Oswald and Roboto fonts; `GpuTextRender` for numeric readouts.
- **Reticle:** a 0.1 u (1 cm) quad with `UIReticle.mat` at the panel hit point, visible while the ray is on the panel and hidden as soon as it leaves, even though the panel stays active for the 0.25 s grace (`SketchControlsScript.cs:2647-2660,2785`, `Main.unity:27237-27239`).
- Transparent `Panel.shader` (blend SrcAlpha, ZWrite off) is used only for auxiliary quads; the main panel surfaces are opaque, which suits mixed immersion (alpha > 0 with valid depth).

### 1.5 Component inventory and Plume status

Plume's whole UI is `PaletteLayout.build` (`Packages/PlumeCore/Sources/PlumeUI/PaletteLayout.swift:98`): a flat list of `UIControl` (kinds: button, toggle, slider, colour field, tab, background; `:33-42`). The SwiftUI Studio window is separate (`App/Plume/StudioView.swift`).

| Family | Upstream types (path) | Plume status |
|---|---|---|
| Base | `UIComponent` (`UIComponent.cs:21`), `UIComponentManager` (`:24`), `UIComponentDescription` (`:19`) | Stub: `UIControl` + `hitTest` (`PaletteLayout.swift:43-56,87-95`); no focus/press component state beyond `PokeDetector` |
| Panels | `BasePanel`, `ModalPanel`, `AdminPanel`, `SketchSurfacePanel`, `LightsPanel`, `PolyPanel`, `ReferencePanel`, `SketchbookPanel` (+`SketchesPanel`), `TutorialPanel`, `TestingPanel`, `CameraPathButtons`, `BrushGrid`, `ColorPicker` | Missing: one palette with 3 tabs (`PaletteTab` `:31`); no panel registry |
| Buttons (general) | `BaseButton`, `ActionButton`, `OptionButton` (command + popup + toggle + availability), `ToolButton`, `PanelButton`, `NavButton`, `ModeButton`, `ConfirmationButton`, `SaveAndConfirmButton`, `SaveAndOptionButton`, `UploadOptionButton`, `PropertyToggleButton`, `LongPressButton`, `LongPressToolButton`, `MultistateButton` | Stub: `.button`/`.toggle` kinds and `PaletteAction`; no state binding, no long-press, no multistate |
| Buttons (content) | `BrushTypeButton`, `CustomColorButton`, `ColorSpaceToggle`, `LightButton`, `LightingButton`, `MusicButton`, `AudioVizButton`, `BackdropButton`, `StencilButton`, `StencilsVisibilityButton`, `CameraPathToolModeButton`, `CameraPathsVisibilityButton`, `SelectCameraPathButton`, `GalleryButton`, `InspectSketchButton`, `LoadSketchButton`, `NewSketchButton`, `SketchbookButton`, `ReferenceButton`, `LoadReferenceImageButton`, `LocalModelButton`, `ModelButton`, `PolyModelButton`, `PolySetButton`, `ProfilePopUpButton`, `TiltasaurusButton`, `UnlockSkyboxButton`, `TestingButton` | Missing (content owners: brushes/colour/sketchbook/lights/camera analysts); brush buttons exist only as layout cells with `icon: "brush.<guid>"` (`PaletteLayout.swift:156-163`) |
| Sliders | `BaseSlider`, `CommonValueSlider`, `FloatPropertySlider`, `FogDensitySlider`, `QualitySlider`, `PointerAngleSlider`, `CameraModeSlider`, `VideoPositionSlider`, `StrokeSimplificationSlider`, `ColorPickerSlider` | Stub: `.slider(horizontal:)` + value events (`PaletteInteraction.swift:121-140`); size slider and hue slider in the layout |
| Colour widgets | `ColorPicker`, `ColorPickerSelector`, `ColorPickerSlider`, `CustomColorPalette`, `CustomColorPaletteStorage`, `ColorPickerPopUpWindow` | Stub (SV field `.colorField` + hue slider in layout, not reachable); colour analyst owns the content |
| Popups | `PopUpWindow`, `PagingPopUpWindow`, `OptionsPopUpWindow`, `MenuPopUpWindow`, `ColorPickerPopUpWindow`, `LightingPopUpWindow`, `MusicPopUpWindow`, `AudioVizPopUpWindow`, `TiltasaurusPopUpWindow`, `ExitTiltBrushPopUpWindow`, `DeleteCameraPathPopUpWindow`, `DownloadPopupWindow`, `DrivePopUpWindow`, `ProfilePopUpWindow`, `Sharing/UploadPopUpWindow` | Missing |
| Hover/feedback objects | `UIComponentDescription`, `PanelFlair`, `HintObjectScript`, `ControllerConsoleScript`, `PinCushion` + `PinCushionItem`, `SelectionTray`, `SnapshotPreview`, `LightGizmo`, `SkyboxControl`, `MemoryWarningMessage`, `FrameCountDisplay`, `CameraPathPreviewScreen`, `TiltBrushWatermark`, `GpuTextRender`, `BillboardPanel` | Missing |
| Grabbing | `PanelWidget`, `GrabWidget` (activation score `GrabWidget.cs:1312-1336`) | Missing |
| Prefabs | 30 panel prefabs (+14 reference-panel prefabs), 42 popup prefabs, 22 UI-component prefabs, 6 widget prefabs | Missing |

### 1.6 Exact interaction behaviours a faithful rebuild needs

| Behaviour | Upstream value | Source |
|---|---|---|
| Panel becomes active | ray hit within 85°/80°/40° gates, reach 40 cm, 6 u sticky; 0.25 s grace; brush hidden meanwhile | `SketchControlsScript.cs:2479-2707`, `Main.unity:27222-27236` |
| Panel activate / deactivate sound | `hover_panel_subtle_1` / `_2`, gain +5 dB, minimum 0.25 s between plays | `AudioManager.cs:370-380`, `Main.unity:9421-9429` |
| Panel highlight | border/icon tint 0.353 grey to white at 8/s, scale x1.1, title flips open with a spring | `BasePanel.cs:876-928` |
| Button hover | pop 2 mm toward viewer, x1.1, collider +0.2 u, hover sound (vol 0.5), tooltip | `BaseButton.cs:320-336` |
| Button press | push 5 mm into panel, command fires on press-down, click sound +20 dB | `BaseButton.cs:283-306` |
| Disabled press | `NoButton_6` sound, tint x0.4 | `BaseButton.cs:301-303` |
| Toggle | inverted icon + white frame, lifted; polled state | `PanelButton.shader`, `OptionButton.cs:64-107` |
| Hold (long press) | 0.3 s, then popup; tap on release otherwise | `LongPressButton.cs:20-87` |
| Undo/redo repeat | 0.5 s delay, 0.15 s interval; blocked while a popup says so | `Main.unity:27260-27261`, `PopUpWindow.cs:92` |
| Slider drag | nob follows hit point clamped to the track; focus held while the ray stays on the panel; stepped sliders play `SubPanel_Slider` (vol 0.8) per step | `BaseSlider.cs:86-114`, `QualitySlider.cs`, `AudioManager.cs:453-455` |
| Page flip | brush grid slides at 8 pages/s (`Assets/Prefabs/UIComponents/BrushGrid.prefab:227`), swiping the brush-hand pad while pointing at the grid pages (accumulated swipe threshold 0.4, `BasePanel.cs:166,1075-1095`) with a 0.25 s swipe sleep and a 0.1 s haptic on the brush hand when the page index rounds over; modal panels and paging popups flip at 24/s (icon scale X to 0 and back) | `BrushGrid.cs:257-285`, `ModalPanel.cs:124-173` |
| Popup open/close | 0.1 s scale on XY, `subpanel_open_ver1`, click-away or 0.2 s pointed-then-away closes | `PopUpWindow.cs:259-296`, `BasePanel.cs:1110-1128` |
| Wand ring rotation | see 1.2.3; sound `wand_rotation_swipe_1`; haptic 0.05 s per 20° (pad only) | `PanelManager.cs:814-948` |
| Pane attach / move | `WoodSnap` / `WoodPip`; haptics 0.1 s (brush) and 0.04 s (wand) | `PanelManager.cs:1128-1135,1230-1236` |
| Advanced/basic switch | spin 360° at 1080°/s, `mode_switch_4_adv/beg` (+12 dB), reveal particles | `PanelManager.cs:649-731`, `AudioManager.cs:566-575` |
| Pin cushion (radial) | hold app button (`Button03`), advanced mode only; opens at `PinCushionSpawn`, 16/s scale, 0.15 s delay; the selection ball follows controller offset projected on the plane; sectors: Re-Color 35-90°, Dropper 90-145°, Eraser 145-240°, Model Pin 240-300°, Selection 300-395°, centre disc = default Brush tool; open/close/hover sounds at vol 0.3 and haptic 0.05 s on item change | `PinCushion.cs`, `PinCushion.prefab:362-554`, `SketchControlsScript.cs:1031-1066`, `AudioManager.cs:549-562` |
| Pad pop-up | thumbstick/pad anchor rises (`m_PadPopUpAmount`) and scales when touched; haptic on leaving and arriving at rest | `ControllerGeometry.cs:288-328` |
| Controller swap | tips of both controllers within 40 mm, forwards opposed > 130°, velocities opposed > 150°, acceleration > 10 u/s², reset when > 160 mm apart; swap sound and effect | `InputManager.cs:36-40,695-728` |
| Console | on the brush controller, opens when the user turns it toward the face (gaze angle > 115°), 8 lines of log, clock, autosave icon, 5 s notification light with 1 Hz buzz | `ControllerConsoleScript.cs`, `Main.unity:10401-10415` |

Haptic sites (all on controllers; hands have none): ring detent, pane attach/move, brush-grid page, pad pop, pin-cushion item, light gizmo hover (`LightGizmo.cs:116,123`), yes/cancel toggles, console notification, tools (`EraserTool.cs:66`, `RepaintTool.cs:54`, `SelectionTool.cs:73`, `FreePaintTool.cs:120-123`). Haptic duration is scaled per controller (`VrControllers.cs:29-30`, `SteamControllerInfo.cs:318-324`).

### 1.7 On-controller indicators (brush size, colour, tool icon)

`ControllerGeometry` swaps materials on the physical pad/stick/button meshes per state (`ControllerGeometry.cs:494-994`, `ControllerMaterialCatalog.cs`; `SketchControlsScript.AssignControllerMaterials` `:2985-3057` picks by priority: tutorial, world grab, grabbed widget, hovered panel, defaults, tool). Examples: brush-size ring on the pad driven by `_Ratio` (`ShowBrushSizer` `:572-598`, `BrushSizePad.shader`), panel-rotate arrows on the wand pad (`ShowRotatePanels`), undo/redo glyphs on the wand buttons (`ShowUndoRedo`), pin-cushion icon, yes/cancel, trash, snap lock, camera. Button and thumbstick emission follows the brush colour (`UpdateButtonColor` `:397-434`). Brush size itself is changed with the brush hand's pad or stick while not pointing at a panel (`SketchControlsScript.cs:1116-1139`, scalar `m_AdjustToolSizeScalar` 0.5, `Main.unity:27247`).

---

## 2. Gap table

### 2.1 Audit: why the hand-anchored menu "doesn't work" in Plume

Short answer: it does not exist as a running feature. `PlumeUI` contains tested *logic* for a wrist palette (anchoring, latch, visibility, poke and gaze-pinch handling, tracking-area ID encoding, layout), but nothing renders it and nothing in the app calls it. The only menu a user can touch is the SwiftUI Studio window, which is not spatial and not hand-anchored. `PaintSettings.swift:16` and `StudioView.swift:6` both say the palette is future work.

End-to-end chain, from hand to action:

| # | Link | Needed | State | Evidence |
|---|---|---|---|---|
| 1 | Hand poses | both hands at the frame's anchor time | **Done** | `PlumeRender/Tracking/ARKitTracking.swift:103-131`; only caller is the stroke controller (`Paint/StrokeController.swift:95`) |
| 2 | Palette pose, latch, visibility | call `PaletteController.update(hand:head:interaction:time:)` each frame on the render thread | **Stub** | defined `PlumeUI/PalettePlacement.swift:163-335`, 21 tests in `Tests/PlumeUITests/PaletteTests.swift`, **zero callers** in `App/` and `PlumeRender/Sources` (only `PaintDemo.swift:10` imports PlumeUI, for `HandFixtures`) |
| 3 | Content model | an owner of `PaletteLayoutInput` (tab, page, brush list, swatches, handedness) that rebuilds the layout and tracks selection | **Missing** | only the pure builder `PaletteLayout.swift:98`; absent (searched: PaletteModel, PaletteSystem, UISystem) |
| 4 | Drawing | a UI pass (SDF quads, atlas, depth) | **Missing** | `Core/RenderEngine.swift:399-481` draws stored strokes and live meshes only; shaders are `Brush.metal` and `Composite.metal`; no `OverlayRenderer`/`Overlay.metal` (planned: renderer-spec 4.8, 2.1 line 144, task RND-19) |
| 5 | Icons and labels | `ui.*` art, label atlas | **Missing** | brush icons exist (`Resources/Brushes/*/icon.png`); nothing for `ui.undo`, `ui.tab.*` etc. (`PaletteLayout.swift:122-134`); absent (searched: AtlasBuilder, UIAtlas) |
| 6 | Tracking areas | `trackingAreasFormat` on the layer, `addTrackingArea` per drawable per control, shader writes the render value | **Missing** | `App/Plume/Rendering/PaintLayerConfiguration.swift:20-36` sets layout and foveation only; `View/CompositorViewProvider.swift:54-77` builds targets without areas; only the ID encoding exists (`PlumeUI/TrackingAreaID.swift:11-51`) |
| 7 | Spatial events | `LayerRenderer.onSpatialEvent` to a ring to `GazePinchHandler` | **Missing** (handler is a Stub) | absent (searched: onSpatialEvent, SpatialEvent, selectionRay, inputDevicePose) across `App/` and `PlumeRender/`; handler at `PaletteInteraction.swift:170-225` |
| 8 | Poke | feed `PokeDetector.update(fingertip:panel:layout:interactive:time:)` with the dominant index tip and the displayed palette pose | **Stub** | `PaletteInteraction.swift:49-165`; tests `PaletteTests.swift:219-266`; the index tip is already available in `HandPose` |
| 9 | Event to action | map `.click(controlID)` / `.value(controlID, v)` to `PaletteAction`, and tab/page changes to layout inputs | **Missing** | tabs, sliders and the colour field carry `action == nil` (`PaletteLayout.swift:122-134,141-169`); `PaletteAction` has no tab or page case (`PaletteAction.swift:30-48`); page chevrons emit `.stepSize(0)` (`PaletteLayout.swift:167-168`) |
| 10 | Apply action | change brush/colour/size, undo/redo, immersion on the app model and render thread | **Missing** | `PaletteAction` is not referenced in `App/`; the only sink is `AppModel.applyPaintSettings` (`AppModel.swift:126-132`) fed by SwiftUI; render-to-main goes only through `StrokeSink` (`RenderSession.swift:18-20,124`) |
| 11 | Paint arbitration | a UI-claimed pinch must never paint | **Missing** | `StrokeController.swift:115-139` begins a stroke on every dominant pinch that passes `isRaisedInFront` (`:228-238`); `InputClaims`, `UIEvent` handling and the arbitration window are absent (types only in `PlumeInput/InputFrame.swift:52-130`) |
| 12 | Handedness | carrier hand = opposite of the painting hand; layout mirrored | **Partial** | `PaintSettings.dominant` (`PaintSettings.swift:17`) and the Studio picker (`StudioView.swift:132-136`) switch the paint hand only; layout flag `leftHanded` (`PaletteLayout.swift:65,106`) and `PaletteAnchor.ulnarSide` (`PalettePlacement.swift:53`) are not connected to it |
| 13 | SwiftUI mirror | shared action vocabulary, state both ways, ornament | **Partial** | Studio window has brush menu, size slider, 9 swatches + `ColorPicker`, undo/redo, hand picker, immersion picker (`StudioView.swift:97-148,183-197`); no ornament (absent: `.ornament`), not driven by `PaletteAction`, no state flows back from a palette |
| 14 | Feedback | sounds, haptics | **Missing** | absent (searched: AVAudio, CHHaptic, GCController, haptic) |
| 15 | Hand occlusion for poking | `.upperLimbVisibility(.visible)` | **Missing** | `App/Plume/PlumeApp.swift:11-29` sets no limb visibility or system-overlay options |

Two further traps found while reading:
- **Hidden-by-default pose.** The Plume show rule requires the carrying wrist raised (head - 0.60 m), within 55° of the gaze, palm-up dot < 0.55 and |palm . to-head| < 0.85, i.e. palm sideways and thumb up (`PalettePlacement.swift:188-199`, spec 5.3). A user who raises the hand palm-toward-face (the natural "show me a menu" pose) is told to hide it. There is no hint of this (upstream has hint objects). Expect "I raised my hand and nothing appeared" even after the rest is built.
- **One live-source slot.** `RenderEngine.liveSource` is a single optional (`RenderEngine.swift:82,232-233`) already occupied by `StrokeController` (`RenderSession.swift:126`). A palette driver cannot be installed beside it without generalising the slot.

#### What is missing, in the order it must be built, for a hand-anchored menu to appear and be usable

Path A, poke-only (needs no tracking areas; the quickest to test on device):
1. **`PaletteSystem` on the render thread** (new, `PlumeRender/UI/`): owns `PaletteController`, `PaletteLayoutInput`, `PokeDetector`; per frame reads `ARKitTracking.poses(at:)` and the head pose; carrier hand = `dominant.opposite`; produces `PaletteFrame` and events. (~2 days)
2. **Draw it.** Either a stop-gap (coloured quads through the existing live-mesh path, converting world metres to canvas space with `LiveFrameContext.tbRoomFromWorld`, no icons or text) or the real `OverlayRenderer` (SDF quads, atlas, depth write; renderer-spec 4.8, RND-19). (stop-gap ~2 days, real ~6.5 days with atlas)
3. **Action ring and model:** `PaletteAction` dispatcher on the main actor (`AppModel`), `PaletteMirror` back to the Studio window; add `selectTab`/`setBrushPage` actions and fix the chevrons. (~2 days)
4. **Arbitration:** palette hover zone and captured presses claim the dominant hand, so a poke or pinch near the palette never starts a stroke; also suppress the brush cursor while engaged. (~1.5 days)
5. **Handedness wiring and a visible pose hint** (one-time toast or ghost outline). (~1 day)

Path B, gaze-pinch (needed for far-away or accessibility use): tracking-area configuration and per-control registration (UIX-05), `onSpatialEvent` to `SpatialEventRing` (INP-07), feed `GazePinchHandler`; device only. (~3-4 days after A2)

Path C, fallback while A and B are built: a **pinned palette** placed 0.45 m in front of the head (`PaletteAttachment.pinned` exists in the enum and a detach button in the layout, but no pinned placement code: `PaletteAction.swift:23-27`, `PaletteLayout.swift:126`) plus the SwiftUI mirror as the accessible path.

### 2.2 Gap table

Effort: S under a day, M a few days, L a week or more. 54 rows: 35 Missing, 13 Stub, 4 Partial, 2 Wrong; 22 P0, 22 P1, 10 P2. "Stub" rows are the PlumeUI logic that exists but is not wired (definition at the top).

| ID | Feature / behaviour | Upstream (path:line) | Plume status | What is missing or wrong | Pri | Effort |
|---|---|---|---|---|---|---|
| GUF-01 | Panels placed on the non-dominant hand every frame: ring axis from a per-controller attach point, panels at radius 0.85 u, face outward, angle 120° apart | `PanelManager.cs:1442-1500`, `ControllerGeometry.cs:29`, `Main.unity:27655` | Stub (`PlumeUI/PalettePlacement.swift:50-122`: billboard palette 70 mm off the thumb side, filtered) | The computed pose is never applied to anything; no render; design differs (single billboard palette instead of a ring), which is a deliberate decision (CONTEXT D8) | P0 | M |
| GUF-02 | Attach frame derived from the carrying hand (controller: authored `MainAxisAttachPoint`; hands: wrist/knuckles) | `ControllerGeometry.cs:29,126`, `QuestLeftControllerGeometry.prefab` | Stub (`PalettePlacement.swift:24-45` `PaletteHandFrame`) | Not fed from `HandPose`; chirality sign convention not verified on device (VERIFY) | P0 | S |
| GUF-03 | Per-frame driver: UI update runs every frame before input and tools | `SketchControlsScript.cs:893,979,1007,1015,1022` | Missing (absent: callers of `PaletteController`, searched App/ and PlumeRender/) | The `PaletteSystem` and a second live-source slot (`RenderEngine.swift:82,232`) | P0 | M |
| GUF-04 | Summon and dismiss: visible whenever the wand is tracked, hidden by grip/world-grab, tool request, loading; 125 ms scale in/out | `SketchControlsScript.cs:1094-1107,2116-2118`, `PanelManager.cs:1547-1578,1741-1796` | Stub (`PalettePlacement.swift:188-199,238-274`: show conditions, 120 ms dwell, 160 ms fade) | Not running; the show pose (palm sideways, thumb up) is hard to discover; fist/world-grab inputs not produced by the app | P0 | S |
| GUF-05 | Discoverability hints on the carrier (menu hint, swipe hint, point-at-panels hint) | `ControllerBehaviorWand.cs:33-35,57-59`, `ControllerBehaviorBrush.cs:17-27`, `HintObjectScript.cs` | Missing (absent: searched hint, tutorial) | Pose hint / ghost outline / first-run prompt | P1 | M |
| GUF-06 | Ring rotation: touchpad swipe with inertia, stick snap of 120° with jiggle, 20° haptic detents, flip sound | `PanelManager.cs:814-948,1442-1451` | Missing | Replaced by tabs for hands (GUF-07); controllers (PS VR2 stick paging, UIX-31) not built | P2 | M |
| GUF-07 | Switching content on the carrier (tabs / pages) | `PanelManager.cs:1590-1739`, `ModalPanel.cs:68-173` | Stub (`PaletteLayout.swift:31,141-169` tab and page layout) | No state owner, no `PaletteAction` for tab or page, no animation | P0 | S |
| GUF-08 | Alt-mode panels (Sketchbook, Settings, Camera, BrushLab, MemoryWarning) replace the ring; swipe to dismiss | `PanelManager.cs:149-171,763-812,1502-1516,1632-1681` | Missing (SwiftUI windows planned, CONTEXT D8; `PaletteAction.openSketchbook/showStudio/save` are enum cases only, `PaletteAction.swift:46`) | In-scene or window flows; owned jointly with sketchbook analyst | P1 | M |
| GUF-09 | Admin panel: compact cluster (save, settings/more, share, advanced toggle, memory warning) whose buttons spring open on hover | `AdminPanel.cs:27-190`, `AdminPanel.prefab` (angle 0, y -2, radius 0.6, not detachable) | Missing | Compact always-present cluster; Plume's bottom bar (undo, size, redo) is a partial analogue (`PaletteLayout.swift:129-134`) | P1 | M |
| GUF-10 | Handedness: wand side pref, controller-swap gesture (40 mm, 130°/150°, 10 u/s²), roles swap, layouts follow | `InputManager.cs:30,307-344,695-728`, `SketchControlsScript.cs:1146-1163` | Partial (`PaintSettings.swift:17`, `StudioView.swift:132-136`, `PaletteLayout.swift:65,106`, test `PaletteTests.swift:146,298`) | Paint-hand picker works; palette carrier and mirrored layout not connected to it; no swap gesture (hands have no equivalent, UI picker suffices) | P0 | S |
| GUF-11 | Grip/world-grab hides the carrier panels | `SketchControlsScript.cs:2116-2118` | Stub (`PalettePlacement.swift:141-143,198` flag; `PlumeInput/GestureDetectors.swift:109-124` fist detector; `TwoHandTransform.swift`) | App never produces `gripOrWorldGrab`; no world-grab state machine | P1 | S |
| GUF-12 | Pointing at UI: ray from the brush hand, flat panel collider, angle and reach gates, nearest-widget occlusion, sticky 6 u | `SketchControlsScript.cs:1068-1092,2479-2640`, `Main.unity:27222-27236` | Stub (poke: `PaletteInteraction.swift:49-165`; gaze-pinch: `:170-225`; aim ray: `PaletteHit.ray` `:30-39`) | No source feeds any of them; no controller aim path; no hover state outside the detector | P0 | M |
| GUF-13 | Per-component hit test in the panel plane; first match takes focus; hold-focus and steal-focus; off-click guard | `BasePanel.cs:1106-1108,1162`, `UIComponent.cs:223-269`, `UIComponentManager.cs:155-181` | Stub (`PaletteLayout.swift:87-95` nearest-centre hit test; capture in `PokeDetector` `.pressed(id)`) | No equivalent of manager-level active object or hold-focus for sliders with gaze-pinch beyond `GazePinchHandler` capture | P0 | S |
| GUF-14 | Panel becomes "active" under the pointer: border/icon tint 0.353 to white, x1.1 scale, 0.25 s grace, sound, title flip | `BasePanel.cs:739-787,876-928`, `SketchControlsScript.cs:2647-2660`, `AudioManager.cs:370-380` | Missing | Hover visuals for the palette body; the spec has per-control hover only (`input-ui-tools-spec.md` 4.7) | P1 | S |
| GUF-15 | UI reticle at the hit point | `SketchControlsScript.cs:686-689,2773-2786`, `UIReticle.mat` | Missing (spec: contact ring, `input-ui-tools-spec.md` 5.4) | Contact ring and hover marker | P0 | S |
| GUF-16 | Pointing at UI suppresses painting: brush hidden, pointer off, tool input eaten, panels cannot activate while trigger held | `SketchControlsScript.cs:2483-2488,2680-2702,2769` | Missing (absent: InputClaims; `StrokeController.swift:115-139` paints on any pinch) | Arbitration window, UI claims, poke-zone eat (`input-ui-tools-spec.md` 1.6, INP-10) | P0 | M |
| GUF-17 | UI render pass: opaque UI with depth write, rounded-rect SDF, atlas quads, no bloom | `Assets/Shaders/OutlineMesh.shader`, `PanelButton.shader`, `PanelButton_Atlas.shader`, `BasePanel.cs:547-560` | Missing (absent: OverlayRenderer, Overlay.metal; `RenderEngine.swift:399-481`) | Entire pass, pipelines, instance buffers, depth contract (renderer-spec 4.8 items 1 and 3) | P0 | L |
| GUF-18 | Tracking areas: per-control registration, hover effect, ID written to the attachment, ID-to-control mapping | n/a upstream (visionOS mechanism); spec `input-ui-tools-spec.md` 4.5, `renderer-spec.md` 4.8 | Missing (encoding only: `TrackingAreaID.swift:11-51`) | Layer configuration, per-drawable registration, shader output, generation bump on layout change | P0 | M |
| GUF-19 | Spatial events (`onSpatialEvent`) to the render thread, gaze-pinch capture, pinch never paints when the ID is non-zero | n/a upstream; spec 1.5.4, 4.5 | Missing (handler Stub `PaletteInteraction.swift:170-225`; `InputFrame.UIEvent` type `InputFrame.swift:52-85`) | Producer, SPSC ring, consumer; device-only verification (SPK-04) | P0 | M |
| GUF-20 | Icon art: 209 UI icons plus runtime atlas; brush icons | `Assets/Resources/Icons`, `AtlasCatalog.png`, `IconTextureAtlas.cs` | Partial (brush icons imported: `Resources/Brushes/*/icon.png`; no UI icons) | `ui.*` glyph set (undo, redo, tabs, tools, mirror, recenter, view modes) and an atlas builder (UIX-06) | P0 | M |
| GUF-21 | Text: Oswald/Roboto TextMesh/TMP labels, tooltips, panel titles | `Assets/Fonts`, `UIComponentDescription.cs:36-68`, `GpuTextRender.cs` | Missing | Pre-rasterised labels in the atlas (spec 4.6), localisation | P1 | M |
| GUF-22 | Panel visual language: opaque black body, baked outline border (0.01 u basic / 0.02 u advanced), emissive border tint, button shaders (75 % dim, inverted active, cutout), unavailable tint 0.4 | `BasePanel.cs:547-560`, `BakedMeshOutline.cs`, `PanelButton.shader`, `OutlineMesh.shader`, `UIComponent.cs:22` | Missing | Design tokens, SDF equivalents, active/inactive/unavailable colour rules | P0 | M |
| GUF-23 | Button behaviours: hover pop 2 mm and x1.1, press 5 mm, fire on press-down, unavailable state | `BaseButton.cs:34-37,283-372` | Stub (hover/press/click events and debounce in `PaletteInteraction.swift:111-153`; fires on release by design, spec 4.1) | No visuals; decide press-down versus release per control (see section 4) | P0 | S |
| GUF-24 | Toggle buttons: `_Activated` look, state polled from the model, on-text and on-icon swaps | `BaseButton.cs:203-232`, `OptionButton.cs:64-107`, `PanelButton_AtlasActive.shader` | Stub (`UIControlKind.toggle` `PaletteLayout.swift:35`; mirror and view toggles) | Binding to model state; look | P0 | S |
| GUF-25 | Command dispatch (`GlobalCommands`, about 100 values) with availability and active queries | `SketchControlsScript.cs:39-141,4140-4300`, `OptionButton.cs` | Stub (`PaletteAction` 25 cases `PaletteAction.swift:30-48`; parity test `PaletteTests.swift:186`) | No dispatcher; no `isActive`/`isAvailable` model; most upstream commands have no Plume analogue yet | P0 | M |
| GUF-26 | Long-press button (0.3 s) and long-press-release button | `LongPressButton.cs:20-87`, `BaseButton.cs:285-289,311-313` | Missing | Hold detection, popup spawn; spec has only hold-repeat | P1 | S |
| GUF-27 | Hold-repeat for undo/redo (0.5 s, 0.15 s) | `Main.unity:27260-27261`, `SketchControlsScript.cs:299-300` | Stub (`UIControl.repeats` flag `PaletteLayout.swift:53,132-133`) | No repeat generator in `PokeDetector`/`GazePinchHandler`; spec says 0.12 s | P1 | S |
| GUF-28 | Multistate (carousel) button | `MultistateButton.cs:20-228` | Missing | Rotating-side control | P2 | S |
| GUF-29 | Nav, mode, tool, panel, confirmation, save-and-X buttons | `NavButton.cs`, `ModeButton.cs`, `ToolButton.cs`, `PanelButton.cs`, `ConfirmationButton.cs`, `SaveAnd*Button.cs` | Missing (content-specific) | Only needed as the panels that use them are built | P1 | M |
| GUF-30 | Sliders: nob at hit point, clamped, availability tint, stepped/power/undoable variants, tooltip on the nob | `BaseSlider.cs:30-118`, variants in 1.3.5 | Stub (`UIControlKind.slider` and value events `PaletteInteraction.swift:121-140`; size and hue sliders in layout) | Size detents with ticks (spec 4.1), nob visuals, unavailable state | P0 | S |
| GUF-31 | Page navigation: brush grid slide at 8 pages/s, pad-swipe paging, nav buttons, prev/next, page-flip scale animation | `BrushGrid.cs:257-285`, `ModalPanel.cs:20-199`, `PagingPopUpWindow.cs` | Wrong (chevrons emit `.stepSize(0)`: `PaletteLayout.swift:167-168`; no page action or page state) | Page change action, animation, swipe accumulation (threshold 0.4, `BasePanel.cs:166,1075-1095`) | P0 | S |
| GUF-32 | Popup system: map from command to popup, scale-in 0.1 s, ghost collider, click-away and 0.2 s rule, eat input, delayed-command confirm | `PopUpWindow.cs:94-327`, `BasePanel.cs:1191-1281,1110-1128` | Missing | In-scene confirm/options flows (delete, clear, new sketch, exit); or map to SwiftUI alerts | P1 | M |
| GUF-33 | Tooltips: 3 types x 1-3 lines, shown on hover immediately, 83 ms grow, unavailable grey | `UIComponent.cs:88-115,283-312`, `UIComponentDescription.cs`, `Config.cs:282-318` | Missing (spec UIX-22: 300 ms poke-hover dwell, never on gaze alone) | Whole feature; icon-only palette needs it | P1 | S |
| GUF-34 | Panel title text and flair swatch | `BasePanel.cs:796-874`, `PanelFlair.cs:65-84` | Missing | Optional; the cursor already shows brush colour (GUF-41) | P2 | S |
| GUF-35 | Panel registry: 34 `PanelType`s, `PanelMap` per mode/SDK, instance per basic/advanced | `BasePanel.cs:63-99`, `PanelManager.cs:21-57,363-527`, `Main.unity` PanelMap | Missing (one palette) | Only needed if more in-scene panels are built | P1 | M |
| GUF-36 | Basic/advanced mode, reveal spin, particles, sound, persisted | `PanelManager.cs:649-731`, `AudioManager.cs:566-575` | Missing (deliberate drop: `docs/research/04-interaction-ui.md:171`) | Product decision (section 5) | P2 | M |
| GUF-37 | Floating panels: grab with highlight mesh and tint (red when it cannot dock), detach, throw to dismiss, depenetration, intro spin | `PanelWidget.cs`, `BasePanel.cs:930-1013,1289-1340`, `PanelManager.cs:1961-1993` | Missing | Plume plans only a pinned palette (GUF-38) | P2 | L |
| GUF-38 | Detach / pin the palette in the world as a fallback | n/a upstream; spec 5.6 | Stub (`PaletteAttachment.pinned` `PaletteAction.swift:23-27`; detach button `PaletteLayout.swift:126`; no pinned placement) | Pinned pose (0.45 m ahead, 0.25 m below eye, 20° tilt), grab to move, persistence | P1 | M |
| GUF-39 | Pane snapping, scooting, gap closing, pane visuals, attach/move sounds and haptics | `PanelManager.cs:982-1419,1421-1430`, `WandPane.prefab` | Missing | Only relevant if floating panels return | P2 | L |
| GUF-40 | Layout persistence and reset | `AdvancedPanelDiskLayout.cs`, `PanelManager.cs:987-1008` | Missing | | P2 | S |
| GUF-41 | On-hand indicators of size and colour (pad ring, button emission, pointer preview) | `ControllerGeometry.cs:397-434,572-598`, `PanelFlair.cs` | Partial (cursor sphere uses brush colour and size: `StrokeController.swift:155-162`) | No size dial near the carrier hand; no readout on the palette (size slider has no live preview) | P1 | S |
| GUF-42 | Pad/stick/button glyph swaps per state on physical controllers | `ControllerGeometry.cs:494-994`, `ControllerMaterialCatalog.cs`, `SketchControlsScript.cs:2985-3057` | Missing | Not possible on bare hands; for PS VR2 / Muse use on-screen contextual hints (INP-22/23) | P2 | M |
| GUF-43 | Pin cushion (radial quick menu), sectors, haptics, sounds | `PinCushion.cs`, `PinCushionItem.cs`, `PinCushion.prefab:362-554`, `SketchControlsScript.cs:1031-1066` | Missing (planned: UIX-32; `TrackingAreaID.Surface.radial` `:12`) | Radial menu model and rendering; middle-pinch trigger (INP-26) | P1 | M |
| GUF-44 | Controller console: clock, log, notification light, shown on wrist-turn | `ControllerConsoleScript.cs`, `Main.unity:10401-10415` | Missing (planned: toasts, UIX-24) | Notifications for save, memory, errors | P1 | M |
| GUF-45 | Audio set for UI (hover, click, disabled, panel activate, popup, slider step, flip, attach/move, mode switch, pin cushion) | `AudioManager.cs:351-575`, `Main.unity:9415-9517`, `Assets/Audio/UI` (29 clips) | Missing (absent: AVAudio*; spec UIX-20) | Audio service, spatialised one-shots, assets (Apache-2.0 per `docs/legal-and-licensing.md:17`) | P1 | M |
| GUF-46 | Haptics for UI sites | list in 1.6 | Missing (absent: CHHaptic, GCController) | Only on accessories (INP-25); hands have none | P2 | M |
| GUF-47 | SwiftUI mirror of every palette action, VoiceOver labels, ornament | spec 4.8 | Partial (Studio window `StudioView.swift:97-148,183-197`) | No ornament, no `PaletteAction` routing, immersion and brush choices not synchronised from the palette, not usable while the window is out of reach | P0 | M |
| GUF-48 | State sync both ways (`PaletteActionRing` main to render, `PaletteMirror` render to main) | spec 1.3, 4.8 | Missing | Only main to render exists (`PaintSettings.swift:32-42`) and commits back (`RenderSession.swift:18-20`) | P0 | M |
| GUF-49 | Hand depth and occlusion for poke: `upperLimbVisibility`, depth-writing UI, contact ring | spec 5.4 | Missing (absent: upperLimbVisibility, persistentSystemOverlays in `PlumeApp.swift`) | Content modifiers on the CompositorLayer, device checks | P1 | S |
| GUF-50 | Controller aim-ray UI (laser, own hover, trigger click) for PS VR2 and Muse | `SketchControlsScript.cs:1068-1092`, `ControllerGeometry.cs` guide line | Missing (spec UIX-30) | Accessory input source, ray visuals | P2 | M |
| GUF-51 | Gating of UI by app state (loading, intro, memory exceeded, tool hides panels) | `SketchControlsScript.cs:1094-1107`, `BaseTool.cs:211`, `App.cs:1068,1253` | Missing | Tool and app-state hooks | P1 | S |
| GUF-52 | Selection tray and contextual option bars that appear with tools | `SelectionTray.cs`, `SnapshotPreview.cs` | Missing | Selection analyst owns content | P1 | M |
| GUF-53 | Palette Test Mode harness and PlumeLab simulated hands | spec 5.8, UIX-14, UIX-15; `project.yml:131-134` | Missing | Device acceptance tooling | P1 | M |
| GUF-54 | Docs say palette and painting are not done; code has painting but no palette | `docs/CONTEXT.md:63-69`, `docs/device-testing.md:3` | Wrong (stale docs) | Update status text so testers know what to expect | P1 | S |

---

## 3. Not applicable on visionOS / out of scope

| Item | Reason |
|---|---|
| 14 controller geometry prefabs (Rift, Quest, Vive, Knuckles, Cosmos, WMR, Gvr Basil, Logitech pen) and their authored attach points | Plume uses hands, PS VR2 Sense and Muse; the ring axis is replaced by the wrist frame. Re-author only the equivalent for Sense grips (UIX-31). |
| SteamVR / Oculus input plumbing (`SteamControllerInfo.cs`, `OculusControllerInfo.cs`, `GvrControllerInfo.cs`, `VrControllers.cs` ranges) | Replaced by ARKit hands, GameController and spatial events (ADR 0007). |
| Pad/stick material swapping (`ControllerGeometry.cs:494-994`) | Bare hands have no pads; kept as GUF-42 only as on-screen hints. |
| Pad touch locator, grip pop-out meshes, controller XRay, controller tint | Physical controller visuals. |
| Mobile panel variants (`*_Mobile.prefab`, `m_ModeQuest`, `m_ModeGvr`, mobile mipmap bias) | Quest and Daydream builds. |
| Monoscopic / keyboard-mouse panel paths (`SketchSurfacePanel` mouse reticle, `PanelSweetSpotScript`, `BillboardPanel`, head-lock panel positioning `SketchControlsScript.cs:2709-2771`) | Desktop mode is not a Plume target. |
| Poly panel, `PolyModelButton`, `PolySetButton`, `ViewPoly*` commands | Google Poly shut down. |
| Google Drive popups and sync (`DrivePopUpWindow`, `DriveSyncProgress`, `GoogleDriveSync*` commands) | Google Drive; Plume uses Files/iCloud. |
| Accounts, profile, upload popups (`ProfilePopUpWindow`, `UploadPopUpWindow`, `LoginToGenericCloud`, `SignOutConfirm`) | Google/Sketchfab sign-in and upload; sharing analyst decides replacements. |
| Testing panel, demo mode, `ToggleProfiling`, `DoAutoProfile`, IRC/YouTube/Twitch chat windows, Labs overlay | Developer and promotional tooling; `Testing` panel is not even in the panel map. |
| ODS / offline-render UI paths, `TiltBrushWatermark` | Video/ODS export, covered elsewhere. |
| Tilt Brush branding assets (logos, `TiltBrushLogo*.png`) | Naming constraint (`docs/CONTEXT.md:9`). |

---

## 4. Implementation notes

### 4.1 Units and numbers to carry over

| Upstream | Value | In Plume (metres) |
|---|---|---|
| Ring radius | 0.85 u | 0.085 m (only if a ring is built for PS VR2 grips) |
| Panel surface | 1.9 x 1.9 u | 190 mm; Plume palette is 140 x 176 mm (`PaletteLayout.swift:99-105`) |
| Button | 0.35 u | 35 mm; Plume target 28 mm, large 40 mm (`PaletteTuning.swift:50,71-77`). Upstream grid is 4 x 3 with prev/next at the corner (`BrushesPanel.prefab`); Plume 4 x 2 + chevron row (roadmap deviation UIX-D1, `PaletteLayout.swift:143-144`) |
| Hover pop / press push | 0.02 u / 0.05 u | 2 mm toward viewer / 5 mm into panel; spec 4.7 says press depth 0 to 2 mm |
| Pointing reach | 4 u (6 u sticky) | 0.4 m (0.6 m) from the brush hand's attach point; Plume `rayMaxDistance` 3.0 m (`PaletteTuning.swift:66`) for far gaze/aim |
| Popup offset | -0.25 u | 25 mm toward viewer |
| Colours | inactive 0.353 grey, active white, unavailable x0.4, icon x0.75 | specify as sRGB, converted by the composite policy |

### 4.2 Gotchas

- **Press-down versus release.** Upstream fires on press-down (`BaseButton.cs:283-306`); Plume's poke/gaze-pinch fire on release (`PaletteInteraction.swift:147-150`, `:209-217`) to avoid accidental activations. Keep release for buttons; keep continuous `value` events for sliders and the colour field (as implemented).
- **Hover cannot come from gaze.** The app cannot see where the user looks; hover sound and tooltips can only follow poke hover or an aim ray. The system draws the gaze hover highlight for tracking areas (spec 4.5). Upstream's "panel active under pointer" logic therefore only maps to poke and controller aim.
- **Tab/page state is not a `PaletteAction`.** Add actions (or a separate `PaletteUIState` reducer) so that clicks on `.tab` and chevrons change `PaletteLayoutInput`; fix `PaletteLayout.swift:167-168`; bump `TrackingAreaID.generation` on each change (`TrackingAreaID.swift:5-7,18-20`).
- **UI must not depend on sketch placement.** `RenderEngine.encode` returns an empty frame until `resolvePlacement` succeeds (`RenderEngine.swift:316-320`) and `StrokeController` ignores input until `ctx.placed`; the palette lives in world space and should render and respond even while a sketch is still waiting for a head pose.
- **Single-thread hands.** `handAnchors(at:)` must be called from one thread (spec 1.1); `ARKitTracking.poses(at:)` is called from the render thread by `StrokeController`. Put the palette driver on the same thread and share one `HandPoses` per frame rather than querying twice.
- **Depth.** Upstream's panel bodies and borders are opaque (`BlackSingleSided.mat`, `OutlineMesh.shader`); only auxiliary quads use the transparent `Panel.shader` (ZWrite off). In mixed immersion a pixel needs alpha > 0 and valid depth, so Plume's palette must write depth (renderer-spec 4.8 item 1).
- **Quirk worth not porting:** `MovePanePanelsUpToFit` limits to `2 * m_WandPaneMaxY + offset` while `ClosePanePanelGaps` uses `m_WandPaneMaxY + offset` (`PanelManager.cs:1261` versus `:1333`).
- **Admin panel and others do not rotate with the ring** (`ignoreReveal`, origin angle 0, `PanelManager.cs:1483-1484`); anything that must always be reachable (save, settings, advanced toggle) lives there. The Plume equivalent is the always-visible bottom bar of the palette.
- **Stale status docs.** Several docs still say "no painting" (see GUF-54).

### 4.3 visionOS opportunities and constraints (for implementation planning)

All API names below follow the specs and Apple's "Rendering hover effects in Metal immersive apps" sample as cited in `input-ui-tools-spec.md` 4.5; I did not verify them against the SDK (VERIFY tags remain in spec 11.4).
- **Tracking areas** (visionOS 26, CompositorServices): set `trackingAreasFormat` (`.r8Uint`, 255 areas) and usage on the layer configuration; per drawable and per interactive control call `addTrackingArea(identifier:)`, optionally `addHoverEffect(.automatic)`, and write the area's render value into the tracking attachment from the UI pass. The compositor draws gaze hover and delivers taps with the area identifier. Limits recorded in the specs: hover may fail with the shared layout, PS VR2 trigger does not generate area events, simulator supports areas since 26.0. A background area per panel keeps pinches in gaps from painting (spec 4.5 rule 3).
- **Spatial events** arrive on the main thread through `LayerRenderer.onSpatialEvent` and need a lock-free hand-off (spec 1.1, INP-03/07). Only `selectionRay` at pinch start and the device pose are available; there is no continuous gaze ray.
- **No RealityKit attachments in a Metal space.** An `ImmersiveSpace` hosts either a `CompositorLayer` or a `RealityView`; SwiftUI cannot be placed in the CompositorLayer scene. Therefore the hand menu must be drawn in Metal (ADR 0008), while anything text- or list-heavy appears as SwiftUI windows or window ornaments beside the user. Windows and ornaments cannot follow a hand. A RealityView-based space with view attachments could host an interactive SwiftUI menu on a hand-tracked entity, but it would force the brush renderer into RealityKit, which ADR 0002 rejects.
- **SwiftUI windows alongside the space** work (Plume's Studio window). In `.full` immersion the window remains but sits in the dark environment; the ornament mirror is the accessibility route (VoiceOver cannot see Metal controls).
- **Hands:** hand tracking runs only while the immersive space is open and needs authorisation (`ARKitTracking.swift:44-84`). System gestures (palm-up Home, wrist-flip Control Center) are why the palette hides in those poses (spec 5.3). `.upperLimbVisibility(.visible)` is needed for depth-correct poking.
- **Haptics:** none for bare hands. Accessories (PS VR2 Sense, Muse) via CoreHaptics (INP-25); audio replaces haptics for hands (spec 4.7).
- **Audio:** one-shot spatial sounds from `AVAudioEngine`/environment node with the listener at the device pose; keep UI sound latency under 30 ms (spec UIX-20, VERIFY).

Opportunities the platform gives that the original did not have:
- Direct touch: a fingertip poke with a contact ring is more discoverable than "point and pull a trigger", and needs no tracking areas.
- Free gaze hover: tracking areas make the system draw a gaze hover highlight without exposing where the user looks, so Plume gets the upstream "panel lights up when targeted" feel for far interaction with no eye-tracking permission.
- The carrying hand has fingers: its pinch or a poke-swipe can page or switch tabs (replacing the ring swipe) while the palette stays latched in place.
- The ornament mirror gives VoiceOver and Switch Control access that the original never had.

### 4.4 Plume files that would change

| File | Change |
|---|---|
| `Packages/PlumeCore/Sources/PlumeUI/PaletteAction.swift` | Add tab, page, hold-repeat and detach/attach actions; remove the `.stepSize(0)` placeholder use |
| `Packages/PlumeCore/Sources/PlumeUI/PaletteLayout.swift` | Real chevron actions; tooltips text; large-target and handedness inputs from settings; pinned layout |
| `Packages/PlumeCore/Sources/PlumeUI/` (new `PaletteState.swift`) | Reducer owning `PaletteLayoutInput`, selection, toggle state, events to actions |
| `Packages/PlumeCore/Sources/PlumeInput/InputFrame.swift` and new `InputClaims.swift`, `InputRouter.swift` | UI claims, eat semantics, arbitration (spec 1.6) |
| `Packages/PlumeRender/Sources/PlumeRender/Core/RenderEngine.swift` | Several live sources or a `UISystem` slot, UI pass encode, uniform ring sizing, tracking-area attachment |
| `Packages/PlumeRender/Sources/PlumeRender/UI/` (new `OverlayRenderer.swift`, `PaletteSystem.swift`, `UIAtlas.swift`) and `Shaders/Overlay.metal`, `PlumeShaderTypes.h` (`PLOverlayDraw`) | The UI pass and driver |
| `Packages/PlumeRender/Sources/PlumeRender/View/CompositorViewProvider.swift`, `App/Plume/Rendering/PaintLayerConfiguration.swift` | Tracking-area format/usage, per-drawable areas |
| `Packages/PlumeRender/Sources/PlumeRender/Paint/StrokeController.swift` | Respect UI claims; hide cursor while the palette is engaged |
| `App/Plume/PlumeApp.swift` | `onSpatialEvent`, limb visibility, system-overlay options |
| `App/Plume/AppModel.swift`, `RenderSession.swift`, `StudioView.swift` | Action ring and mirror, ornament, use `PaletteAction` |
| `App/Plume/` (new `AtlasBuilder.swift`, `AudioService.swift`, `HapticsService.swift`) | Atlas rasterisation, UI sounds, accessory haptics |
| `docs/CONTEXT.md`, `docs/device-testing.md` | Status |

---

## 5. Open questions for the product owner

1. **Always visible or gesture-gated?** Tilt Brush shows the wand panels whenever the wand is tracked. Plume's spec hides the palette unless the hand is palm-sideways and raised. Should the palette also be summonable with a simple, discoverable pose (for example any raised non-dominant hand, palm toward face, dwell 0.5 s), accepting the Home/Control Center collision risk?
2. **Ship order.** Is a pinned (world-fixed) palette plus the SwiftUI mirror acceptable as the first working menu while the wrist palette is tuned on device (SPK-06)?
3. **Advanced mode and floating panels.** Research 04 drops them. Do you want any of them back (floating Lights, Reference, Backdrop panels you can place in the room)?
4. **Press-down or release?** Upstream buttons fire on press; the spec fires on release. Confirm release for buttons and press for undo/redo hold-repeat.
5. **Palette size and layout.** Tilt Brush panels are 190 mm with 35 mm buttons and a 4 x 3 brush grid; Plume is 140 x 176 mm with 28 mm targets and 4 x 2. Keep Plume's size, or match the original?
6. **Which panels are in-scene versus SwiftUI?** Sketchbook, settings, lights, camera, reference, backdrop: window, ornament, or Metal panel?
7. **Tooltips:** immediate on hover as upstream, or the spec's 300 ms poke-hover dwell?
8. **Audio:** reuse the Tilt Brush UI clips (Apache-2.0) or commission new ones? Is click and hover audio mandatory for v1 given there is no haptic feedback on bare hands?
9. **Controllers in v1?** PS VR2 Sense and Muse support (aim-ray UI, ring-style stick paging, haptics) are P2/M4 in the spec; confirm they stay out of the first release.
10. **Panel title and flair animation, panel scale-in, and the hover "pop"** are cosmetic in Tilt Brush but define its feel. Keep them (S each), or flat and quiet?
11. **Console and notifications:** is a wrist-turn status display wanted, or only toasts near the palette?
