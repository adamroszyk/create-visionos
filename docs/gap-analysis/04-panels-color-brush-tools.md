# 04. Painting panels: colour picker, brushes, tools, main panel (gap analysis, ID prefix `PAN`)

Analyst scope: the colour picker panel, the brushes panel (brush book), the tools panels, and the quick-access
controls (undo/redo, brush size, mirror, straightedge). Upstream is Tilt Brush at commit c5fb867
(`../TiltBrush`). Plume is `<local checkout>`.

Conventions in this report:
- Upstream paths are relative to `Assets/`. `GUI/x.cs` means `Assets/Scripts/GUI/x.cs`; `Prefabs/...`, `Shaders/...`,
  `Scenes/...`, `Resources/...`, `Materials/...` are under `Assets/`. Other script paths are under `Assets/Scripts/`.
- Prefab and scene facts were read with a throw-away YAML parser (prefab hierarchy, transforms, serialized fields),
  so values such as positions and scales are the serialized ones. Line numbers for prefabs are `m_Name:` lines.
- **1 Unity unit = 10 cm** (`App.cs:42-43`, `METERS_TO_UNITS = 10`). Panels are about 19 cm square.
- Panel-local axes: +X right, +Y up, +Z into the panel; the user looks at the panel from -Z
  (`BasePanel.cs:673-680`: the reticle faces `-m_Mesh.transform.forward`).
- Nothing in Plume renders any in-scene UI. `Packages/PlumeCore/Sources/PlumeUI` is logic only and no app or renderer
  code calls it (searched `PlumeUI|PaletteLayout|PokeDetector` in `App/`, `Packages/PlumeRender/Sources`: only
  `PaintDemo.swift:10` imports it, for `HandFixtures`).

---

## 1. Upstream scope

### 1.1 Which panels and classes are in this slice

Wand panel registry: `Scenes/Main.unity:27370-27690` (`PanelManager.m_PanelMap`, indexed by `BasePanel.PanelType`,
`GUI/BasePanel.cs:64-99`). Flags below are for the PC-VR build (`ModeVr`); `Basic`/`Advanced` say in which mode the
panel is spawned.

| PanelType | Prefab | Basic | Advanced | Notes |
|---|---|---|---|---|
| Color (1) | `Prefabs/Panels/ColorPickerPanel.prefab` | yes | yes | Core panel. Reusable pieces: `Prefabs/UIComponents/ColorPickerForPanels.prefab`, `ColorPickerForPopups.prefab`, `CustomColorPalette.prefab`. |
| Brush (2) | `Prefabs/Panels/BrushesPanel.prefab` | yes | yes | Core panel. `BrushesPanel_experimental.prefab` (type BrushExperimental, experimental builds only), `BrushesPanel_Mobile.prefab` (Quest/GVR). |
| ToolsBasic (6) | `Prefabs/Panels/ToolsPanel.prefab` | yes | no | The beginner "quick access" panel: tools plus undo/redo. |
| ToolsAdvanced (24) | `Prefabs/Panels/AdvancedToolsPanel.prefab` | no | yes | Plus `Prefabs/UIComponents/SelectionTray.prefab`. |
| ExtraPanel (27) | `Prefabs/Panels/ExtraPanel.prefab` | no | yes | "More...": hub of panel-launch buttons. |
| GuideTools (18) | `Prefabs/Panels/GuideToolsPanel.prefab` | no | yes | Opened from the Extra panel. Stencils and drafting lines. |
| AdminPanel (26) | `Prefabs/Panels/AdminPanel.prefab` | yes | yes (always) | The hub (sketchbook, save, share, settings, mode toggle). Owned by the panel-system and other-panels analysts; catalogued in 1.6 only. |

`PanelManager.IsPanelCore` (`GUI/PanelManager.cs:351-356`) lists Color, Brush*, ToolsBasic/Advanced, Experimental, Extra as
core panels. Not applicable here: the `_Mobile` variants, Experimental (7), Labs (10), BrushLab (33).

Classes (all under `Assets/Scripts`): `GUI/ColorPicker.cs`, `ColorPickerSelector.cs`, `ColorPickerSlider.cs`,
`ColorSpaceToggle.cs`, `MultistateButton.cs`, `CustomColorPalette.cs`, `CustomColorButton.cs`,
`CustomColorPaletteStorage.cs`, `ColorPickerPopUpWindow.cs`, `PanelFlair.cs`, `Util/ColorPickerUtils.cs`,
`ColorController.cs`, `BrushColorController.cs`, `GUI/BrushGrid.cs`, `BrushTypeButton.cs`, `NavButton.cs`,
`PreviewCubeScript.cs`, `BrushCatalog.cs`, `BrushController.cs`, `Brushes/BrushDescriptor.cs`, `PointerManager.cs`,
`PointerScript.cs`, `GUI/ToolButton.cs`, `OptionButton.cs`, `LongPressButton.cs`, `PanelButton.cs`,
`SelectionTray.cs`, `GUI/BaseButton.cs`, `UIComponent.cs`, `UIComponentManager.cs`, `UIComponentDescription.cs`,
`GUI/SketchSurfacePanel.cs` (tool state), `Tools/*.cs`, `AudioManager.cs`, `SketchControlsScript.cs` (global commands).

### 1.2 Interaction plumbing every control shares

How a click reaches a control (this is what a spatial port replaces):

1. The brush hand's attach point gives a world ray, `m_GazeControllerRay` (`SketchControlsScript.cs:1075-1090`).
2. The panel under the ray is the active gaze object. `UpdateActiveGazeObject` (`SketchControlsScript.cs:2709-2790`) calls
   `BasePanel.UpdatePanel` and places the UI reticle at the ray's hit (`GetReticleTransformFromPosDir`,
   `GUI/BasePanel.cs:673-698`; `SetUIReticleTransform` `SketchControlsScript.cs:686`). Components may override the reticle
   position and orientation (`CalculateReticleCollision`, used by the colour picker, 1.3.3).
3. `BasePanel.UpdatePanel` (`GUI/BasePanel.cs:1098-1165`) builds `m_ReticleSelectionRay = Ray(reticlePos - panel.forward, panel.forward)`:
   **a ray perpendicular to the panel through the reticle**, not the pointing ray. `m_InputValid` is the brush
   trigger (`InputManager.SketchCommands.Activate`).
4. `UIComponentManager.UpdateUIComponents` (`GUI/UIComponentManager.cs`, method of that name) resets the captured object
   when the trigger is up, then calls `UIComponent.UpdateStateWithInput` (`GUI/UIComponent.cs:223-262`) on each
   control. That is a focus state machine: `GainFocus` / `HasFocus` / `LostFocus`, and `ButtonPressed` (first frame
   of trigger) / `ButtonHeld` / `ButtonReleased`. A control that was pressed keeps the hold even if the ray leaves it
   (`m_HoldFocus`, default true) and falls back to the parent collider. `m_StealFocus` is for long-press buttons.
5. Every control is a thin `BoxCollider` (buttons `1 x 1 x 0.01..0.1` in their own local scale, which is 0.35 for panel
   buttons). `BasePanel.DoesRayHitCollider` (`GUI/BasePanel.cs:1348-1363`) rejects hits when the ray points away from the
   collider (>90 deg) and otherwise raycasts 100 units.

Shared button behaviour (`GUI/BaseButton.cs`):
- States Unavailable / Untouched / Hover / Held / Pressed (`:24-30`).
- Hover (`GainFocus`, `:320-337`): z offset `m_ZAdjustHover = -0.02` (towards the user), scale `m_HoverScale` (1.1 for panel
  buttons, 1.35 for palette swatches, 1.3 for trash), box collider grown by `m_HoverBoxColliderGrow = 0.2` (hysteresis),
  hover sound, description label starts opening.
- Press (`ButtonPressed`, `:283-318`): z offset `m_ZAdjustClick` (+0.05 default, +0.02 on Tools/Undo/Redo/Eraser, +0.04 on swatches),
  `OnButtonPressed()`, click sound unless `m_ButtonHasPressedAudio` is false, or the disabled sound if unavailable.
- Toggle buttons poll their state every `UpdateVisuals` and call `SetButtonActivated` (`ToolButton.cs:33-43`,
  `OptionButton.cs:64-98`, `PanelButton.cs`).
- Unavailable buttons are tinted by `kUnavailableTintAmount = 0.4` (`GUI/UIComponent.cs:22`, `BaseButton.cs:243-252`).
- All icons are multiplied by the **panel tint**: white (1.0) while the panel is gaze-active, 0.353 grey while not
  (`BasePanel.cs:913-927`, colours `Scenes/Main.unity:27684-27685`). So every control dims when the user is not
  pointing at its panel.
- Icon rendering (`GUI/IconTextureAtlas.cs:15-110`): icons are packed into a 2048 px atlas of 128 px cells; four
  materials (base/active x focus/no-focus). Normal look: icon at 0.75 brightness x tint
  (`Shaders/PanelButton.shader`: `c.rgb *= .75`). **Activated look**: a white frame and the icon colour-inverted
  (`c.rgb = .5 - c.rgb`) inside it; frame width `_BorderPercent = 0.115` of half a cell
  (`Shaders/PanelButton_AtlasActive.shader`, `Scenes/Main.unity:27325`). The non-atlas shader additionally pushes the
  mesh 0.2 towards the user (`PanelButton.shader`, `if (_Activated) v.vertex.xyz += float3(0,0,-.2)`).
- Hover descriptions (`GUI/UIComponent.cs:57-170`, `UIComponentDescription.cs:36-83`, `Config.cs:282-318`): a pill label
  (button, slider, or "preview cube" type; 1 to 3 lines) pops out of the hovered control; `m_DescriptionActivateSpeed`
  12 per second (8 on brush buttons); the label background is scaled to the text width. The hovered control's description is
  also copied into the panel's flair text (`GUI/BasePanel.cs:1169-1174`).

### 1.3 The colour picker (seed complaint: "much simplified and isn't spatial")

#### 1.3.1 What upstream has: one-paragraph summary

The colour picker is a **3D object attached to the Color wand panel**: a flattened wire-frame cylinder (default) or
cube holding a **colour slice plane** drawn by a shader, tilted about 20 degrees off the panel, with a **3D arrow
marker** floating on the slice at the current colour, a **vertical value slider** with a live gradient and its own 3D
handle on the right, a **prism-style mode toggle** (circle vs square) below it, a **row of seven user colour slots with a
"+" slot and a trash that follows the hovered slot** under the volume, and a **colour swatch "flair"** that floats beside
the panel. The slice moves along the volume's axis as the slider moves, so the picker reads as a slice through a
colour solid. Colours are picked by aiming the brush hand at the slice or slider and holding the trigger.

#### 1.3.2 Geometry and layout (`Prefabs/Panels/ColorPickerPanel.prefab`)

Panel-local units (1 = 10 cm). `Mesh` is the panel body; everything below is under `Mesh/ColorPickerForPanels` unless noted.

| Node (prefab line) | Local position | Local scale | Rotation | Mesh / material / collider | Role |
|---|---|---|---|---|---|
| `ColorPickerPanel` root (`:140`) | n/a | 1 | n/a | `Collider` BoxCollider 2.4 x 2.4 x 0.5; `MeshCollider` BoxCollider 1.9 x 1.9 x 0.02 | `BasePanel` PanelType Color (1); `m_ReticleBounds` (1.65, 1.7); description "Color Picker" at (1.25, 1.2); flair prefab `ColorSwatch` at offset (1.25, 0.25) |
| `ColorPickerForPanels` (`:2328`) | (0,0,0) | 1 | none | BoxCollider 1.6 x 1.3 x 0.01 at (0, 0.15, 0) | `ColorPicker` component; this is the "parent collider" used as drag fallback |
| `ColorPickerCube` (`:716`) | (-0.179, 0.170, -0.014) | (0.55, 0.30, 0.55) | about Rx(-72 deg) | `Models/cubecorners.fbx` with `OutlineMesh.mat` + `BakedMeshOutline`; renderer **disabled** in the prefab, enabled for non-cylindrical modes (`ColorPicker.cs:239-247`) | Corner-bracket frame of the square (SV-H) volume; parent of the selector and marker |
| `ColorPickerCylinder` (`:1693`) | (-0.173, 0.165, -0.017) | (0.6, 0.6, 0.3) | about Rx(-162 deg); mesh axis is local Z, so the axis points the same way as the cube's Y | `Models/cylindercorners.fbx`, outline | Frame for the polar (HS-L) volume; enabled for cylindrical modes (the default) |
| `ColorPickerSelector` (`:610`) | cube-local (0, y(v), 0), where y = 2v-1 | (2, 2, 2) in cube space | about Rx(+92 deg) relative to the cube, **net about +20 deg tilt vs the panel** | Unity Quad, `Materials/Color.mat` (shader swapped per mode), BoxCollider 1 x 1 x 0.035 | The slice plane. `m_FixedSelectorPlane = 0`: it **slides along the cube's local Y** by the slider value |
| `CurrentColor` (`:2238`), child of cube | cube-local (2x-1, 2v-1, 2y-1) from the raw value | (0.092, 0.078, 0.096) | n/a | `Models/pointer_open.fbx` + `OutlineMesh.mat` | 3D marker at the current colour (`ColorPickerSelector.cs:40-54`) |
| `ColorPickerSlider` (`:1008`) | (0.646, 0.146, 0.05) | (0.2, 1.094, 1.279) | none | Quad, `Color.mat`, BoxCollider 1 x 1 x 0.025; texture is a 1 x 128 RGBAFloat ramp (`ColorPickerSlider.cs:45-54`) | Vertical value slider |
| `ColorPickerSlider/CurrentValue` (`:2147`) | local (0.01, value-0.5, 0) | (0.25, 0.046, 0.039), rotated 180 deg about Y | n/a | `Models/pointer_open2.fbx` + outline | Slider handle (3D arrow) |
| `ColorPickerSlider/BG` | (0, 0, 0.015) | 1 | none | `BlackSingleSided.mat` | Black backing behind the ramp |
| `ColorspaceToggle` (`:371`) | (0.645, -0.648, 0.05) | 0.2 | none | `PanelButton_Large_Normalized.fbx`, BoxCollider | `ColorSpaceToggle` (a `MultistateButton`) |
| `CustomColorPalette` (`:1599`) | (-0.238, -0.642, 0.05) | 1 | none | BoxCollider 1.125 x 0.275 x 0.01 at (0, -0.06, -0.05) | Palette manager |
| `Palette1..7` (`:810-1906`) | x = -0.486, -0.324, -0.161, 0, 0.161, 0.324, 0.486 | 0.1125 | none | Quad, `ColorPalette.mat` (`TextureNoFogCutoutTint.shader`, `_Tint`), BoxCollider 1 x 1 x 0.01 | The seven slots |
| `Trash` (`:2027`) | (0.486, -0.118, -0.001), moved under the hovered slot | 0.1125 (hover x1.3) | none | `PanelButtonCutout.mat`, BoxCollider 1 x 1 x 0.1 | Delete one slot |

Slice travel (computed from the prefab quaternions): the cube's local Y axis in panel space is about (0, 0.31, -0.95)
and the cube's Y scale is 0.3, so the slice travels about **+/-0.285 units (2.9 cm) in depth and +/-0.093 units
(0.9 cm) vertically**. Slider value 1 (white, for the HS-L mode) appears to bring the slice towards the user (derived from the quaternions, not checked in the editor).
Disc extent: 2 x 0.55 = 1.1 units wide (11 cm); slider 1.09 units tall (10.9 cm); palette row 1.1 units wide.

The popup version (`PopUpWindow_ColorPickerLdr/Hdr.prefab`, `ColorPickerForPopups.prefab`) is the flat variant:
`m_FixedSelectorPlane = 1`, selector scale (2, 2, 2.67), slider at (0.642, 0.147, -0.025), the same palette row. It
exists for the Lights and Backdrop panels (`GUI/BackdropButton.cs:54-73`, `GUI/LightsPanel.cs:429`), with a separate
`ColorController` (LDR or HDR) found by walking up the `UIComponentManager` chain (`ColorPicker.cs:36-52`).

#### 1.3.3 How a colour is chosen spatially (input to hue / saturation / value)

`ColorPicker.UpdateColorSelectorAndSlider` (`GUI/ColorPicker.cs:87-166`), run every frame the panel is active:

1. If the trigger is up, release the captured object and, if something was captured, fire `ColorFinalized`
   (`:89-91`, `:214-223`). `ColorFinalized` is how the sky/fog pickers record one undo step per drag.
2. Brush limits: `luminanceMin` and `saturationMax` from `BrushColorController` (`:96-100`), 0 and 1 for other controllers.
3. **Slider first** (`:107-143`), only if nothing or the slider is captured. The slider value is
   `clamp01(slider.InverseTransformPoint(hit).y + 0.5)` (`ColorPickerSlider.cs:60-62`). While the trigger is held and the
   perpendicular ray hits the slider, `value = ApplySliderConstraint(mode, v, lumMin, satMax)`, the selector's raw
   z is replaced, the colour is recomputed from the **unchanged x, y of the plane**, the plane slides, and the
   slider ramp regenerates. If the ray leaves the slider while still held, hits are taken against the **parent panel
   collider** (so the thumb can be dragged off the slider and still clamp at the ends) (`:115-117`).
4. **Selector second** (`:145-165`). The hit is mapped to selector-local `(x + 0.5, y + 0.5)` in [0,1]^2 keeping the
   current z (`ColorPickerSelector.cs:99-104`). Then `ApplyPlanarConstraint` (clamp radius to `saturationMax` or 1,
   clamp V/L above the brush minimum, keep inside the triangle), `RawValueToColor`, and only on success the marker moves,
   `SetCurrentColorSilently` is called and `ColorPicked` fires. Note **there is no parent-collider fallback for
   the selector**: dragging off the quad stops updates (the capture holds, the colour stays).
5. Because the hit uses the panel-perpendicular ray against the **tilted** selector collider, the (x,y) mapping has a
   foreshortening of about cos(20 deg) in the plane's vertical direction, and moving the slider moves the plane's
   collider in depth so the same panel-space point maps to different plane coordinates.
6. Each successful pick also calls `SketchSurfacePanel.VerifyValidToolWithColorUpdate()` (`:139`, `:160`;
   `GUI/SketchSurfacePanel.cs:213-218`): any active tool except Repaint and Recolor is dropped back to the default
   (free-paint) tool.
7. The reticle (3D marker the user sees) is placed **on the selector or slider hit point, facing out of that surface**
   (`CalculateReticleCollision`, `:168-201`; whichever of selector or slider is nearer along the ray wins).

Value semantics by mode (`Util/ColorPickerUtils.cs`):

| Mode (enum `:39-48`) | Shipping? | Plane x, y | Slider z | Shader | Toggle icon |
|---|---|---|---|---|---|
| `HS_L_Polar` (0, default `CustomColorPaletteStorage.cs:62`) | yes | disc: x,y in [0,1]^2 centred (0.5,0.5); hue = atan2(y,x) with 0 deg = +X = red; saturation = radius (disc edge = 1) | HSL lightness, 0 black to 1 white (so the fully saturated ring is at 0.5) | `ColorPicker_hs_l.shader` | `colortoggle_hs_l.png` |
| `SV_H_Rect` (1) | yes | x = saturation, y = HSV value | hue in [0, 1-1e-4], 6-segment hue06 ramp | `ColorPicker_sv_h.shader` | `colortoggle_sv_h.png` |
| `SL_H_Triangle` (2) | experimental (`Scenes/Main.unity:9846-9852`) | x = chroma (<= sqrt3 * min(L, 1-L)), y = lightness | hue | `ColorPicker_sl_h.shader` | `colortoggle_sl_h.png` |
| `HL_S_Polar` (3) | experimental | hue = angle, radius = 1-L | 1 - saturation | `ColorPicker_hl_s.shader` | `colortoggle_hl_s.png` |
| `HS_LogV_Polar` (4) | experimental, HDR only (lights) | hue = angle, radius = saturation | log2 value between -3 and `_LogVMax` (8 for the main light, 1 for the secondary) | `ColorPicker_hs_logv.shader` | `colortoggle_hs_logv.png` |

`ModeIsValid` (`:421-439`) returns false for HDR and (outside experimental builds) experimental modes, so a normal build
cycles **only HS_L and SV_H**; `ColorSpaceToggle.RefreshOptions` hides the toggle if fewer than 2 modes are valid
(`GUI/ColorSpaceToggle.cs:34-58`).

Constraint maths (a porter needs these exactly):
- `ApplySliderConstraint` (`:349-367`): SV-H and SL-H: `clamp(z, 0, 1-1e-4)` (avoids double-covering red);
  HS-L: `max(z, luminanceMin)`; HL-S: `max(z, 1 - saturationMax)`.
- `ApplyPlanarConstraint` (`:372-419`): SV-H: `x = min(satMax, x)`, `vMin = 2*lumMin/(2 - x)`, `y = clamp(y, vMin, 1)`;
  polar modes: `flat = (xy - 0.5)*2`, if `|flat| > maxRadius` scale to `maxRadius` where maxRadius = `satMax` for HS-L,
  `1 - lumMin` for HL-S, 1 for HS-LogV. So **a click outside the disc projects to the rim**, it is not ignored.
- `RawValueToColor` (`:219-243`) fails only for HS-L radius > 1 + 1e-5 (never after the planar constraint).
- `ColorToRawValue` (`:142-213`), the inverse used when the colour is set from elsewhere (dropper, swatch): HS-L uses
  `HSLColor` (hue 0..6, `HUE_MAX = 6`), HS-L plane = `(cos, sin) * s / 2 + 0.5`.
- `ClampLuminance` (`:553-566`): lifts HSL lightness to the brush minimum, skips HDR colours.

#### 1.3.4 Sliders, handles, previews

- **Slice plane shader** (`Shaders/ColorPicker_hs_l.shader`, `_sv_h`): two passes. Pass 1 draws a **black copy pushed
  back** (`v.vertex.z += v.vertex.z + 0.05`, clipped to the disc for polar modes) to create a black backing and outline.
  Pass 2 paints the colour: HS-L: `rang = xy_to_polar(uv)` (radius, angle in turns), `clip(1 - rang.x)`,
  `base_rgb = hue33_to_base_rgb(rang.y * 6)`, `rgb = sl_to_rgb(base_rgb, rang.x, _Slider01)`; SV-H:
  `rgb = sv_to_rgb(hue06_to_base_rgb(_Slider01 * 6), uv.x, uv.y)`; both times `_Color` (the panel tint 1.0 / 0.353).
  Helpers in `Shaders/Include/ColorSpace.cginc:15-70`. Output goes through `encodeHdr` (`Include/Hdr.cginc`).
- **Slider ramp**: 128 samples (`ColorPickerSlider.cs:47-48`): hue ramp for SV-H/SL-H (static), lightness ramp for HS-L
  at the current hue and saturation (`MakeLightnessRamp` `ColorPickerUtils.cs:479`), regenerated on every colour
  change (`OnColorChanged` `ColorPickerSlider.cs:87-91`). The slider therefore previews the colours you would get.
- **Slider handle** `CurrentValue`: 3D arrow mesh at `y = value - 0.5` of the slider (`ColorPickerSlider.cs:34-39`).
- **Marker** `CurrentColor`: 3D arrow mesh at the colour's 3D position in the volume (`ColorPickerSelector.cs:46-48`).
- **Frame**: cube or cylinder corner brackets (`ColorPickerSelectorBorderCube/Cylinder`, tinted with the panel tint,
  `ColorPicker.cs:66-76`).
- The panel highlight mesh is tinted by the same panel colour (`ColorPickerSelector.SetTintColor` `:106-109`).

#### 1.3.5 Swatches ("history") and trash

There is **no automatic recent-colour history**. There are **seven user slots, empty at start**
(`GUI/CustomColorPaletteStorage.cs:29,60-63`; `Scenes/Main.unity:9867` `m_NumColors: 7`; a sketch with no palette clears them,
`SetColorsFromPalette(null)` `:139-158`). The first free slot shows a "+" (`colorpaletteadd.png`, state `ReadyForAdd`);
pressing it stores the current colour (clamped to LDR if the controller is HDR, `GUI/CustomColorButton.cs:105-112`).
A filled slot shows `colorpalette.png` tinted with the colour (`_Tint`, `:67-83`); pressing it sets the current colour and
fires `CustomColorPalette.ColorPicked` (`:99-104`). Hovering a filled slot moves the **trash** button under it
(`CustomColorPalette.PlaceTrash` `:70-78`, offset (0,-0.1,0)); leaving hides it (`:61-68`); pressing trash clears that
slot and the remaining colours shift left (`RefreshStoredColors` `CustomColorPaletteStorage.cs:157-185`). Every stored colour
also feeds disco-mode light colours (`CustomColorPaletteStorage.cs:97`, `LightsControlScript.cs:145-148`).

#### 1.3.6 Mode toggle

`ColorSpaceToggle` (`GUI/ColorSpaceToggle.cs`, `MultistateButton.cs:163-205`): a button with N faces arranged as a regular
N-gon prism (distance `1/(2*tan(pi/N))` button widths); pressing advances to the next valid mode, rotating the prism
about Y at `degreesRemaining * dt * 14.3` per frame (`m_RotationSpeedMultiplier`), then hides the other faces. The chosen mode is
persisted in PlayerPrefs `ColorMode` (`CustomColorPaletteStorage.cs:45-54,64-71`) and applied to every picker via
`ModeChanged`.

#### 1.3.7 The dropper

`DropperTool` (`Tools/DropperTool.cs:19-270`), toggled from the Advanced Tools panel (`Button_Dropper`,
`AdvancedToolsPanel.prefab:1392`, `ToolType 13`). A small cone and sphere ride on the brush hand `m_PointerForwardOffset = 0.22`
units (2.2 cm) in front of the tool attach point, with a selection radius `m_DropperBrushSelectRadius = 0.1` units
(`Scenes/Main.unity:17702,17711`). Behaviour:
- First it checks reference images (`WidgetManager.GetNearestImage`, depth 0.1, `:136-171`): the sphere takes the
  **pixel colour** under the tip.
- Otherwise it scans strokes through the stroke-intersection base class (GPU intersector or time-sliced CPU scan,
  `Tools/BaseStrokeIntersectionTool.cs`) and `HandleIntersection` (`:226-231`) records the stroke's colour, brush and size
  and shows a billboard with the brush's name (or a colour swatch for images). Enter/exit animation speed 16 per second.
- On trigger-down (`:174-198`): `SetBrushForAllPointers(brush)` **before** the colour (so luminance clamping uses the
  new brush), `ExplicitlySetAllPointersBrushSize(stroke.SizeInRoomSpace)`, then
  `PanelManager.SetCurrentColorOnAllColorPickers` (which is simply `App.BrushColor.CurrentColor = col`,
  `GUI/PanelManager.cs:2104-2106`), the pick sound, `TriggerStrokeSelected` (the brush grid refreshes its selection,
  not its page) and the tool exits.
- Sounds: intersection enter `Audio/ToolsAndWidgets/color_brush_overlap__march16.wav`, pick
  `color_picked_D_June_20.wav` with +17 dB (`Scenes/Main.unity`, `AudioManager.cs:445-451`).
- The monoscopic-only `ColorSelectionTool`, `BrushSelectionTool`, `BrushNColorTool` do the same without the sphere.

#### 1.3.8 How the colour reaches the brush and the wand

`ColorController.CurrentColor` (`ColorController.cs:31-39`) stores the colour and fires `CurrentColorSet(mode, raw)` which
repositions the marker, slider and plane of every picker (`ColorPicker.OnCurrentColorSet` `:259-263`). The brush version
(`BrushColorController.cs:23-48`) clamps lightness with `ClampLuminance(value, brush.m_ColorLuminanceMin)` (note:
**only luminance is clamped here**; saturation max is enforced only by the picker constraint), then sets
`PointerManager.PointerColor`, which calls `PointerScript.SetColor` on every active pointer (including mirror
pointers) (`PointerManager.cs:173-180`, `PointerScript.cs:598-603`). `SetColor`:
- recolours the preview line, the pointer mesh, the **brush size indicator** (sphere scaled by the brush size), the preview light;
- sets the shader global `_BrushColor`;
- calls `InputManager.TintControllersAndHMD(colour, baseIntensity, glow)` (`PointerScript.cs:605-614`,
  `InputManager.cs:841-854`): both controller models glow in the brush colour, the HMD emission colour and the
  grab-highlight colour take it, and emissive brushes (those whose material has `_EmissionGain > 0.25`,
  `PointerScript.cs:616-629`) get a glow boost.
`SetCurrentColorSilently` (`ColorController.cs:44-46`) is what picking uses so the picker does not feed back on itself.
On a brush change (`BrushColorController.OnMainPointerBrushChange` `:50-63`) the limits are updated and the colour is
re-assigned if it violates them. The live stroke keeps the colour it started with (stroke records carry their own colour).

The "flair": `PanelFlair` (`GUI/PanelFlair.cs:65-99`, prefab `Prefabs/ColorSwatch.prefab`) is an always-visible half-unit
quad beside the Color panel at (1.25, 0.25) x panel bounds, showing the current brush colour, and it switches to a
**bloom swatch material** (`Materials/BloomSwatch.mat`, `Shaders/SwatchBloom.shader`) for brushes with
`m_UseBloomSwatchOnColorPicker` (nine GUI brushes: Light, Fire, Embers, Rainbow, Waveform, Electricity, Neon Pulse, Chromatic Wave, Comet; the hidden Plasma also carries it).

Defaults: at start and on New Sketch the brush is reset to **Light** (`Scenes/Main.unity:9329`) and the colour to
(0.2, 0.2, 0.9019608) (`Scenes/Main.unity:9817`, `App.cs:836-837`, `:1040-1046`); New Sketch also clears the palette (`App.cs:1046`).

#### 1.3.9 Feedback: sound, haptics, visual

- Sound: no sound while dragging on the slice or slider. Slots use the generic button hover and click sounds
  (1.7). Panel activation and deactivation sounds come from the panel system (`AudioManager.ActivatePanel`).
- Haptics: none for colour picking (searched `TriggerHaptics` in `GUI/`: only `BrushGrid.cs:281`).
- Visual: the 3D marker and slider handle move; the slice plane slides in depth; the slider ramp redraws; the reticle sits on the
  slice; slot hover scale 1.35 and trash appears; the flair swatch changes; the whole picker is dimmed to 0.353 when the panel is not pointed at.

#### 1.3.10 What Plume has today (colour)

- `App/Plume/StudioView.swift:113-130`: a SwiftUI row of **nine hard-coded swatches** (`AppModel.swift:61-67`) and the **system
  `ColorPicker`** (`supportsOpacity: false`). A swatch tap sets `model.color`; the selected swatch gets a white ring.
- `AppModel.swift:94` default colour red (1, 0.25, 0.25); the colour is a `SIMD4<Float>` in gamma-space sRGB
  (correct space; `AppModel.swift:60,172-176` bridges from `Color` through `UIColor.getRed` with no clamping, VERIFY on device for wide-gamut picks).
- `StudioView.swift:41` pushes colour changes to the render thread through `PaintSettingsBox`
  (`PaintSettings.swift`); `StrokeController.swift:174-177` starts the stroke with that colour; the cursor sphere uses it
  (`StrokeController.swift:160`, `CursorMesh.swift`).
- `PlumeUI/PaletteLayout.swift:170-197` has a planned **flat** colour tab: a square SV field, a vertical hue slider and 6 swatches
  (default `swatches: Int = 6`, `:64`; Studio shows nine; the spec says 8 recent). It is geometry for tests only.
- `PlumeUI/PaletteInteraction.swift` (`PokeDetector :49-168`, `GazePinchHandler :170-225`) already produces `.value(controlID, Vec2 0...1)`
  events for `.colorField` and `.slider` controls in axis-aligned panel-local rectangles. Nothing consumes them.
- `TiltFormat/SketchMetadata.swift:343,405,487` reads and writes `Palette.Entries` losslessly, but the app never uses the palette.
- `StrokeKit/Brushes/HSLColor.swift` is an **internal** HSL port (no HSV, no `Hue01`, no `FromHSV`), used only for backface hue shift.

#### 1.3.11 Every difference, colour picker (upstream versus Plume)

1. Not in the scene: Plume's picker is a control in the flat Studio window, not part of the painting space; there is no spatial colour UI at all.
2. No 3D colour volume (cylinder/cube frame, slice plane, depth travel, 20-degree tilt, 3D marker, 3D slider handle).
3. The default HS-L polar mode (hue by angle, saturation by radius, lightness by slider) is absent. Plume's research and spec choose SV-H
   as the single mode (`docs/research/04-interaction-ui.md:79`, `docs/specs/input-ui-tools-spec.md:1149-1153`, `docs/01-prd.md:78`).
4. No slider with a live gradient preview; the system picker has its own.
5. No mode toggle (prism button) and no persisted mode.
6. No brush-dependent clamps: `colorLuminanceMin` and `colorSaturationMax` are decoded (`BrushDescriptor.swift:202-203`) and never read
   (searched `colorLuminanceMin|colorSaturationMax` in `App/` and `Packages/PlumeRender/Sources`). The Light brush (min 0.04) can be set black.
7. Swatches: nine fixed colours versus seven user-defined slots that start empty, with "+" to add and trash to delete.
8. The spec's auto-pushed "8 recent colours" and "12-entry default palette" (`app-model-persistence-spec.md:505`, `input-ui-tools-spec.md:663,1153`)
   do **not exist upstream** (palette is manual, empty at start; `VERIFY V12` has no upstream source).
9. The palette is not stored in the sketch, not restored on load, not cleared on new sketch (format support exists, app support does not).
10. A colour pick does not drop the active tool to the default tool (there are no tools).
11. No dropper (brush, colour and size from a stroke; image pixel colour).
12. No panel-focus dimming and no hover/reticle affordance on the picker.
13. No flair swatch beside the panel, no bloom swatch for emissive brushes.
14. No controller/hand tint and no emissive glow of the brush cursor; cursor is grey when painting is off (`StrokeController.swift:160`), upstream keeps the brush colour.
15. No UI audio or haptics at all (searched `AVAudio|CoreHaptics|haptic` in `App/` and `Packages/*/Sources`: no matches).
16. No HDR/LDR picker for sky, fog and light colours (Backdrop and Lights panels).
17. Defaults differ: red + Marker versus blue (0.2, 0.2, 0.902) + Light; New Canvas does not reset colour or brush (`AppModel.swift:136-141`).
18. Input: no pointing model for the colour controls (polar mapping, tilted-plane hit, ray-perpendicular reticle, capture and fallback rules).

### 1.4 The brushes panel

#### 1.4.1 Layout and behaviour (`Prefabs/Panels/BrushesPanel.prefab`)

- Panel type Brush (2). Collider 2.4 x 2.4 x 0.5, mesh collider 1.9 x 1.9 x 0.02, `m_ParticleBounds` 1.8 (`:146`).
- `BrushGrid` (`:617`, `GUI/BrushGrid.cs`) owns **12 `BrushTypeButton`s** (`Brush_Button0..11`, `:1317-3788`): **4 columns x 3 rows**
  of 0.35-unit buttons (3.5 cm) at x = -0.647, -0.214, 0.214, 0.647 and y = 0.629, 0.211, -0.219 (z = 0.05), mesh
  `PanelButton_Large_Normalized.fbx`, `PanelButton.mat` (atlas material at runtime), collider 1 x 1 x 0.025. Grid collider 1.8 x 1.8 x 0.01.
- Under the grid: `PrevPage` (-0.616, -0.637) icon `backwardarrow.png` and `NextPage` (0.634, -0.637) icon `forwardarrow.png`, both 0.3 scale
  `NavButton`s (`GUI/NavButton.cs`); prev is active only if page > 0.01, next if page < last - 0.01 (`BrushGrid.cs:RefreshNavigationButtons`);
  between them the **Audio Reactor** button (`Button_AudioReactor` `:17`, (0.009, -0.643), `audioreactor.png`).
- **Order and membership**: `BrushCatalog.BeginReload` (`BrushCatalog.cs:103-160`) fills the GUI list from `m_GuidToBrush.Values`, which
  were inserted in `Assets/Manifest.asset` `Brushes` order, skipping `m_HiddenInGui` brushes (anything only in `CompatibilityBrushes`, or superseded:
  `:123-135`, `:171-190`). Result: **48 brushes, 4 pages of 12** (`BrushGrid.CountPages` `:197-208`).

| Page | Brushes (display name `m_Description`, in grid order) |
|---|---|
| 1 | Oil Paint, Ink, Thick Paint, Wet Paint, Marker, Tapered Marker, Pinched Marker, Highlighter, Flat, Tapered Flat, Pinched Flat, Soft Highlighter |
| 2 (opens here) | Light (default brush), Fire, Embers, Smoke, Snow, Rainbow, Stars, Velvet Ink, Waveform, Splatter, Duct Tape, Paper |
| 3 | Coarse Bristles, Dr. Wigglez, Electricity, Streamers, Hypercolor, Bubbles, Neon Pulse, Cel Vinyl, Hyper Grid, Light Wire, Chromatic Wave, Dots |
| 4 | Petal, Icing, Toon, Wire, Spikes, Lofted, Disco, Comet, Shiny Hull, Matte Hull, Unlit Hull, Diamond |

  Hidden in the GUI (only in `CompatibilityBrushes`): Leaves (single sided), Dot Marker, Plasma, Taffy, Flat (deprecated), Tapered Marker (flat),
  Blocks Gem / Glass / Basic, Pbr and Environment templates. The panel starts on **page 2** (`BrushGrid.cs:71-73`, `OnBrushSetToDefault :233-239`)
  because the default brush Light is the first item of that page.
- Icons: each descriptor's `m_ButtonTexture` (`Resources/Brushes/<group>/<brush>/buttonimage.png|jpg`, packed into the
  128 px atlas; a brush without one falls back to the default brush icon, `BrushTypeButton.cs:63-93`).
- **Selected brush**: `BrushGrid.RefreshButtonSelection` (`:215-226`) calls `SetButtonSelected(brush == active)`, giving the activated look (white frame,
  inverted icon, 1.2). It is refreshed on brush change, brush default, and stroke selection by the dropper (`:233-248`). It does not change page.
- **Hover preview ("preview cube")**: while a brush button has focus its description is a `PreviewCube_Pill` (`Prefabs/PreviewCube_Pill.prefab`):
  a rounded pill (left, centre and right pieces; background `BlackSingleSided`, border `WhiteSingleSided`; centre stretched to the text width) that
  **extrudes out of the button towards the user** (z scale animates 0 to 1 at 8 per second, `UIComponent.UpdateVisuals`) with the brush name in a 64 pt `TextMesh`, and a
  `SampleQuad` (0.95 scale) showing the brush icon **swaying** by Euler `(cos(2t)*20, cos(t)*45, 0)` degrees (`PreviewCubeScript.cs:33-48`,
  speeds (2,1,0), amounts (20,45,0) in the prefab). While the preview is open the button's own face shows `blank.png`
  (`BrushTypeButton.cs:95-106`), and the audio-reactive / experimental badges slide forward (`:151-172`).
- **Badges**: a small audio-reactive icon at the bottom-left of a button when `brush.m_AudioReactive` and visuals are requested
  (`BrushTypeButton.cs:91-92`); an experimental icon (experimental builds only).
- **Paging** (`BrushGrid.cs`): float `m_PageIndex` follows `m_RequestedPageIndex` at `m_PageFlipSpeed = 8` pages per second
  (`BrushesPanel.prefab`, `BrushGrid` fields); the 12 buttons behave like a belt: they translate by `-(buttonSize + spacing) * 4`
  and the ones past the half-way threshold **fold 90 degrees about Y** and move 0.2 back (`RefreshButtonPositions :287-330`), re-assigning
  brush icons as they cross (`RefreshButtonProperties :331-377`). Inputs: nav buttons (`ReceiveMessage` NextPage/PrevPage `:142-148`),
  touchpad swipe (`AccumulateSwipe :379-398`, threshold 0.4, scroll ratio 0.9, edge "give" exponent 0.25, scale 1.5, max 0.5),
  thumbstick (flip, then sleep 0.25 s). A page change triggers a **0.1 s haptic** (`:281`) and no sound.
- **Selecting**: `BrushTypeButton.OnButtonPressed` (`:107-109`) calls `BrushController.SetActiveBrush` (`BrushController.cs:38-56`):
  `PointerManager.SetBrushForAllPointers`, plays `m_ButtonAudio` if the brush has one (none of the 48 does, so the standard
  click plays, `BrushTypeButton.cs:89`), **resets the active tool to the default tool unless it is Repaint or Rebrush**, and fires `BrushChanged`.
- **Size carry-over** (`PointerScript.SetBrush :631-650`): the new brush's size range replaces the old; if a size was used before it is
  re-applied as `canvasScale * lastUsedSize_CS` (clamped to the new range), otherwise `BrushSize01 = 0.5`.
- **Persistence**: the active brush is not persisted across sessions (reset to Light on start and New Sketch); the last-used size lives for the session only.

#### 1.4.2 Brush size (not on a panel upstream)

Brush size has **no panel control**. It is changed by scrolling the brush hand's touchpad/thumbstick while not painting
(`SketchControlsScript.cs:1115-1135`: `UpdateToolSize(m_AdjustToolSizeScalar (0.5) * scrollAmount)`;
`Tools/FreePaintTool.cs:109-131`: scaled by `m_AdjustSizeScalar` (1.5), `PointerManager.AdjustAllPointersBrushSize01`, haptic tick every 0.2 of range, 0.08 s going up
and 0.06 s going down, `Scenes/Main.unity:11942,1203-1205`). The mapping is `BrushSize01` (`PointerScript.cs:107-143`): with the default
`BrushLerp.SqrtRadius`, `t -> (lerp(sqrt(min), sqrt(max), t))^2` over the brush's `m_BrushSizeRange`. The indicator is a sphere at the pointer tip scaled by
the size (`PointerScript.cs:652-662`), tinted with the colour. On the controller itself a "brush sizer" pad graphic shows the value
(`FreePaintTool.cs:79-95`, `ShowBrushSizer`).

#### 1.4.3 What Plume has today (brushes)

- `StudioView.swift:103-106`: a SwiftUI `Picker` in `.menu` style over `model.brushes`, labelled with `b.name` (the durable name).
- `AppModel.swift:105-108`: `catalog.userVisible` filtered to brushes with a ported vertex family, **sorted alphabetically**. `userVisible` is
  `shipping && !superseded && isStroke && !experimental` (`BrushCatalog.swift:21-27`) where `shipping` is "present in `Support/exportManifest.json`"
  (`Tools/import_upstream.py:196,255-256`), not "in `Manifest.asset`". Result: **51 brushes**: the upstream 48 plus Dot Marker, Plasma and Taffy (hidden upstream).
- `AppModel.swift:109-112`: initial brush Marker; `selectedBrush` change calls `applyPaintSettings` (`StudioView.swift:40`).
- Size: `StudioView.swift:108-111` slider `sizeT` 0...1 (default 0.3), `AppModel.swift:128` `size = sizeMin + t * (sizeMax - sizeMin)` (**linear**, not square-root; `t` is
  kept when the brush changes instead of the absolute size).
- 128 px brush icons are imported (`Resources/Brushes/*/icon.png`, 78 files, bundled by `project.yml:55-58`) but no UI shows them.
- `PlumeUI/PaletteLayout.swift:142-169`: planned paged grid, **4 x 2** (3 x 2 large) with a chevron row; both chevrons carry the placeholder action
  `.stepSize(0)` (`:167-168`) so paging has no action; it is geometry only.
- `description` (display name, e.g. "Dr. Wigglez") is decoded (`BrushDescriptor.swift:176`) but unused by any UI.

#### 1.4.4 Every difference, brushes

1. No in-scene brush panel, no 3D buttons, no icons shown; a text menu with durable names ("DoubleTaperedMarker" instead of "Pinched Marker", "WigglyGraphite" instead of "Dr. Wigglez", "NeonPulse", "DiamondHull" instead of "Diamond").
2. Alphabetical order, 51 entries (3 extra hidden compat brushes) versus manifest order, 48 entries, 4 pages of 12.
3. No pages, no page-flip fold animation, no start-on-page-2 behaviour, no nav buttons.
4. No selected-brush highlight; no hover preview cube (name pill, swaying icon); no hover/press button animation; no hover/click sounds.
5. No audio-reactive badge and no Audio Reactor button/popup.
6. Brush size: linear mapping instead of square-root, normalised value kept instead of absolute size carried over, default 0.3 versus 0.5.
7. No tool reset when a brush is chosen (no tools).
8. Brush-dependent colour clamps not applied on brush change (1.3.11 item 6).
9. No brush-hand pre-stroke preview line (a short preview of the real brush in the current colour at the tip, `PointerScript.cs:395-420,552-590`, `SketchControlsScript.cs:955,2065-2152`); Plume shows a plain sphere (`CursorMesh.swift`) that is grey when painting is off.
10. No pad-style size adjustment gesture; only the Studio slider.
11. Default brush Marker versus Light.

### 1.5 The tools and quick-access panels

#### 1.5.1 Basic Tools panel (`Prefabs/Panels/ToolsPanel.prefab`)

Panel type ToolsBasic (6); 3 x 3 grid of 0.35 buttons (`PanelButton_Large_Normalized.fbx`), z = 0.05; Collider 1.9 x 2 x 0.5, mesh collider 1.4 x 1.5 x 0.02;
pop-up map: command LightingLdr to `PopUpWindow_Lighting`, MorePanels to `PopUpWindow_Panels` (`:140`). This is the "quick access" panel: tools plus undo/redo.

| Prefab line | Control | Local pos | Class | Icon | Action |
|---|---|---|---|---|---|
| `:756` | Eraser | (-0.422, 0.422) | `ToolButton` (toggle) | `eraser.png` | enable/disable `EraserTool` (type 11) |
| `:1379` | Straightedge | (0, 0.422) | `OptionButton` (toggle) | `straightedge.png` | `GlobalCommands.StraightEdge` toggles `PointerManager.StraightEdgeModeEnabled` |
| `:626` | Environment | (0.422, 0.422) | `OptionButton` + popup | `environment.png` | `LightingLdr`: opens the environment popup |
| `:877` | Cameras | (-0.422, 0) | `ToolButton` (toggle) | `screenshot.png` | `MultiCamTool` (type 16) |
| `:998` | Teleport | (0, 0) | `ToolButton` (toggle) | `teleport.png` | `TeleportTool` (type 17) |
| `:1249` | Mirror | (0.422, 0) | `OptionButton` (toggle) | `mirror_noborder.png` | `SymmetryPlane`: toggles the single-plane mirror (`SketchControlsScript.cs:3614-3622`) |
| `:328` | Undo | (-0.212, -0.422) | `OptionButton`, `m_AllowUnavailable` | `undo.png` | `Undo` (`SketchMemoryScript.StepBack`), greyed when the stack is empty (`SketchControlsScript.cs:4226`) |
| `:1119` | Redo | (0.212, -0.422) | same | `redo.png` | `Redo` |

Undo and redo buttons have `m_ButtonHasPressedAudio = 0`: the sound comes from the command (`BrushStrokeCommand.cs:42,73` -> `AudioManager.PlayUndoSound/PlayRedoSound`, `Audio/Undo_1..3.wav`, `Redo_1..3.wav`; the
random index is `Random.Range(0, Length-1)`, an integer range that excludes the last clip, so clip 3 is never played). The panel buttons fire **once per press**; hold-to-repeat
exists only for the controller commands (`SketchControlsScript.cs:1340-1357,1391-1413`: first repeat after 0.5 s, then every 0.15 s, `Scenes/Main.unity:27260-27261`;
gated by: not painting, not grabbing the world, trigger up, panels visible, no blocking popup).

#### 1.5.2 Advanced Tools panel (`Prefabs/Panels/AdvancedToolsPanel.prefab`)

Panel type ToolsAdvanced (24). Same 3 x 3 grid (`:615`). Pop-up map: SymmetryPlane to `PopupWindow_MirrorOptions`, SelectAll to `PopupWindow_SelectionOptions`.

| Prefab line | Control | Local pos | Class | Icon | Action |
|---|---|---|---|---|---|
| `:1513` | Eraser | (-0.422, 0.422) | `ToolButton` | `eraser.png` | `EraserTool` (11) |
| `:1392` | Dropper | (0, 0.422) | `ToolButton` | `dropper.png` | `DropperTool` (13), 1.3.7 |
| `:109` | Re-Color | (0.422, 0.422) | `ToolButton` | `fill.png` | `RecolorTool` (19, `RepaintTool` with `m_Recolor`): paints existing strokes with the current colour |
| `:1140` | Cameras | (-0.422, 0) | `ToolButton` | `screenshot.png` | `MultiCamTool` (16) |
| `:230` | Teleport | (0, 0) | `ToolButton` | `teleport.png` | `TeleportTool` (17) |
| `:763` | Selection | (0.422, 0) | `ToolButton` | `selection_basic.png` | `SelectionTool` (21); shows the **Selection tray** |
| `:1261` | Mirror | (-0.211, -0.422) | `LongPressButton` (0.3 s) | `symmetry.png` | tap toggles mirror; long press opens `PopupWindow_MirrorOptions` (Mirror, **Summon Mirror**) |
| `:486` | Straightedge | (0.211, -0.422) | `OptionButton` | `straightedge.png` | `StraightEdge` |
| `:967` | More Tools | (0.424, -0.92) | `OptionButton`, **inactive** | none (quad) | `AdvancedTools` popup |

`Prefabs/UIComponents/SelectionTray.prefab` (instance in the panel at (0.75, -0.518, 0.05), slides in with the selection tool,
`GUI/SelectionTray.cs`): Group/Ungroup (`link_border.png` / `unlink_border.png`, `ToggleGroupStrokesAndWidgets`), Flip Selection
(`flipselection_outline.png`), Select All (`selectall.png`), Invert Selection (`selection_invert.png`).

#### 1.5.3 Extra panel and Guides panel

- `ExtraPanel.prefab` (type 27, advanced only; `:398`): six 0.35 buttons at x = -0.422, 0, 0.422 and y = +/-0.222: Environment (`environment.png`, popup), Lights (`lights.png`,
  opens the Lights panel), Backdrop (`backdrop.png`, Environment panel type), Guides (`guides.png`, opens the Guides panel), Poly Library
  (`poly_creations.png`), Camera Paths (`camerapath.png`). They are `PanelButton` toggles (`GUI/PanelButton.cs`): open/dismiss another panel.
- `GuideToolsPanel.prefab` (type 18; `:55`): Sphere, Cube, Capsule, Ellipsoid guides (`guide_sphere/cube/capsule/ellipsoid.png`, `StencilButton`), Toggle
  Guides (`visibility_on.png` / `visibility_off.png`, `StencilsDisabled`), and a hidden Drafting Lines button (`toggle_drafting.png`, `DraftingVisibility`).

#### 1.5.4 Tool state machine

`SketchSurfacePanel` (`GUI/SketchSurfacePanel.cs`): `m_Tools` are the `BaseTool` children (`:75-86`); the default tool is `FreePaintTool` in VR
(`DefaultToolType :55-60`). `ToolButton.OnButtonPressed` (`GUI/ToolButton.cs:45-55`): if the tool is active, disable it (back to default), else
`RequestHideActiveTool(true)` then `EnableSpecificTool` (`:171-186`), and `TriggerToolChanged` so every toggle button refreshes. Choosing a colour or a brush returns
to the default tool (except Repaint/Recolor/Rebrush), 1.3.3 item 6 and 1.4.1. `EnsureUserHasBasicToolEnabled` (`:220-235`) drops advanced-only tools when
switching to beginner mode. Tool size (eraser radius etc.) uses the same pad scroll as brush size (`StrokeModificationTool.cs:209-240`).

#### 1.5.5 What Plume has today (tools and main panel)

- `StudioView.swift:101,138-145`: a "Painting on" toggle (a Plume-only control), Undo and Redo buttons (disabled via `PaintDocument.canUndo/canRedo`, `PaintDocument.swift:15-16,59-60`), a painting-hand segmented control (Plume-only), a stroke counter.
- `PlumeUI/PaletteAction.swift:11-14` defines `ToolKind` (`paint, erase, select, dropper, straightEdge, repaint, stencil`) and `MirrorMode`; `PaletteLayout.swift:199-228` plans a Tools tab (Paint, Eraser, Mirror toggle, Recenter, optional Select/Straight edge, three immersion toggles). **No tool exists behind these enums** (searched `eraser|erase|dropper|straightedge|mirror|symmetry|recolor|repaint|stencil` in `App/`, `Packages/PlumeRender/Sources`, `Packages/PlumeCore/Sources/SketchModel`, `PlumeInput`: only the `PlumeUI` enums and layout).
- No beginner/advanced mode, no panel hub, no UI audio.

#### 1.5.6 Every difference, tools and main panel

1. No in-scene tools panel; Studio window only.
2. No eraser, dropper, re-colour, selection (+ tray), straightedge, mirror (+ summon), guides (cube/sphere/capsule/ellipsoid, drafting) tools.
3. No tool state machine (default tool, toggle, reset on colour or brush pick, hide on panel use); only a `paintingEnabled` bool (`AppModel.swift:97`).
4. Undo/redo: model and disabled-state exist; no in-scene buttons, no unavailable tint, no undo/redo sounds, no hold-repeat on a hand command, no "not while painting or grabbing" gating.
5. No beginner/advanced panel sets, no Extra panel hub, no "More Tools" popup.
6. Environment, Cameras and Teleport buttons: no equivalents (Teleport is not applicable, Section 3).
7. Brush size: slider in Studio instead of the pad gesture; no haptic ticks.
8. UI icon set (`Resources/Icons`, 422 files at 128 px) is not imported; only brush icons are.

### 1.6 Catalogue of every control (icon, action, Plume status)

Positions are panel-local units (1 = 10 cm) from the prefab. "Plume" is the status of the control's function, not just its widget.

**Color panel (`ColorPickerPanel.prefab`)**

| Control | Pos | Icon | Upstream action | Plume status |
|---|---|---|---|---|
| Colour slice (selector) | cube-local, tilted | shader | pick (x,y) of colour, constrained by brush limits | Missing (system `ColorPicker`, `StudioView.swift:125`) |
| Value slider | (0.646, 0.146, 0.05) | ramp texture | slice depth / lightness or hue | Missing |
| Slider handle `CurrentValue` | on slider | `pointer_open2.fbx` | show value | Missing |
| Colour marker `CurrentColor` | in volume | `pointer_open.fbx` | show colour | Missing |
| Frame (cube or cylinder) | (-0.18, 0.17) | `cubecorners` / `cylindercorners` fbx | frame, mode-dependent | Missing |
| Colour-space toggle | (0.645, -0.648) | `colortoggle_hs_l.png`, `colortoggle_sv_h.png` | next mode, persisted | Missing |
| Palette slot 1..7 | y = -0.642 | `colorpaletteadd.png` (empty "+"), `colorpalette.png` (tinted) | store or recall colour | Wrong (nine fixed swatches `AppModel.swift:61-67`) |
| Trash | follows hovered slot | `declinetransparent_small.png` | clear slot | Missing |
| Flair swatch | (1.25, 0.25) x bounds | `ColorSwatch` / bloom | show brush colour | Missing |

**Brushes panel (`BrushesPanel.prefab`)**

| Control | Pos | Icon | Upstream action | Plume status |
|---|---|---|---|---|
| Brush button x 12 (`Brush_Button0..11`) | 4 x 3 grid, 0.35 | brush `buttonimage` + `blank.png` while previewing | select brush (`SetActiveBrush`) | Partial (menu `Picker`, `StudioView.swift:103`) |
| PrevPage / NextPage | (-0.616, -0.637) / (0.634, -0.637) | `backwardarrow.png` / `forwardarrow.png` | page flip | Stub (`PaletteLayout.swift:167-168`) |
| Audio Reactor | (0.009, -0.643) | `audioreactor.png` | request audio-reactive mode, popup "Looking for audio..." | Missing |
| Audio-reactive badge | button bottom-left | `audioreactivebrush.png` | indicates brush reacts | Missing |
| Preview cube | extrudes from hovered button | `PreviewCube_Pill` | name + swaying icon | Missing |

**Basic Tools panel (`ToolsPanel.prefab`)** and **Advanced Tools panel** (1.5.1 and 1.5.2 tables): Eraser (Missing), Straightedge (Missing), Environment (Missing; popup owned by environments analyst),
Cameras (Missing; camera analyst), Teleport (not applicable), Mirror (Missing), Undo (Partial), Redo (Partial), Dropper (Missing), Re-Color (Missing), Selection (Missing), Selection tray: Group,
Flip, Select All, Invert (Missing), Mirror options popup: Mirror + Summon Mirror (Missing), More Tools (inactive upstream).

**Extra panel / Guides panel**: Environment, Lights, Backdrop, Guides, Poly Library, Camera Paths; Sphere, Cube, Capsule, Ellipsoid, Toggle Guides, Drafting (all Missing; panel buttons for Lights, Backdrop, Poly, Camera Paths are owned by other analysts).

**Admin panel (`AdminPanel.prefab`, for completeness; owned by others)**: Sketchbook (`brush_preview.png`, `Sketchbook`), Save Sketch (`savenoborder.png`, `SaveGallery` / `SaveOptions` popup), memory warning (`warning.png`), Upload/Share
(`UploadToGenericCloud`), Settings (`settings.png`, `ToggleSettings`), More Options (`more_solid.png`, `MorePanels` popup), Profile (`anonymous.png`), Advanced Mode (`medal.png`) / Beginner Mode (`beginneruser.png`) toggle
(`AdvancedPanelsToggle`), Clear Sketch (`Trash_Standard.png`, `NewSketch` popup). Plume has none of these in-scene.

**Plume-only controls with no upstream equivalent**: "Painting on" toggle, painting-hand picker (`StudioView.swift:101,132-136`), stroke counter, immersion picker.

### 1.7 Sounds, haptics, persistence (this slice)

Sounds (`AudioManager.cs`, clips from `Scenes/Main.unity` AudioManager):
- hover (`ItemHover` `:351`): `Audio/UI/hover_button_subtle_1_June_18.wav`, volume 0.5, played at the button's position when it gains focus and is not pressed.
- select (`ItemSelect` `:361`): `Audio/UI/button_click_ver1_march9.wav`, +20 dB gain, at the button position (not played by undo/redo, mirror and brush buttons with custom audio).
- disabled (`DisabledItemSelect` `:366`): `Audio/UI/NoButton_6.wav`.
- undo / redo: `Audio/Undo_1..3.wav`, `Redo_1..3.wav` from the command (`BrushStrokeCommand.cs`, `DeleteStrokeCommand.cs`).
- dropper intersection / pick: see 1.3.7. Teleport: `Audio/TeleportWoosh.wav`.
- `PanelFlip` (`Audio/UI/wand_rotation_swipe_1_june_18.wav`) is played when wand panels rotate (`GUI/PanelManager.cs:831`), **not** on brush page flips (Plume's spec attributes a "swish" to `BrushGrid.cs:281`; that line is a haptic).
Haptics: brush page change 0.1 s; brush-size ticks 0.08/0.06 s every 0.2 of range; tool hits 0.05 s (eraser, repaint). None for hover or colour picking.
Persistence: picker mode (PlayerPrefs `ColorMode`), palette (inside each `.tilt`, `Palette.Entries`, `SketchSnapshot.cs:100`, `SaveLoadScript.cs:617`; cleared on New Sketch); advanced-panel layouts (PlayerPrefs `AdvancedLayout`,
`GUI/AdvancedPanelDiskLayout.cs`); **not** persisted: active brush, colour, size.

---

## 2. Gap table

Status: Done, Partial, Stub, Missing, Wrong. Pri: P0 (first five minutes), P1 (core parity), P2 (secondary). Effort: S under a day, M a few days, L a week or more. "n/a" effort means nothing to build.

| ID | Feature / behaviour | Upstream (path:line) | Plume status | What is missing or wrong | Pri | Effort |
|---|---|---|---|---|---|---|
| PAN-01 | Spatial 3D colour volume: tilted (about 20 deg) cylinder/cube frame, slice plane that slides in depth, 3D marker at the colour | `Prefabs/Panels/ColorPickerPanel.prefab:716,1693,610,2238`; `GUI/ColorPickerSelector.cs:40-54`; `GUI/ColorPicker.cs:235-257` | **Missing**: absent (searched: `colorField, ColorPicker, hue, polar, cylinder` in `App/`, `PlumeRender/Sources`; only system `ColorPicker` `StudioView.swift:125-128` and flat `.colorField` `PaletteLayout.swift:177`) | No in-scene picker, no volume, no slice, no marker, no frame meshes | P0 | L |
| PAN-02 | Slice shaders (HS-L disc, SV-H square) with black backing pass and panel-tint multiply | `Shaders/ColorPicker_hs_l.shader`, `ColorPicker_sv_h.shader`, `Include/ColorSpace.cginc:15-70` | **Missing**: absent (searched `hue33, sl_to_rgb, xy_to_polar, sv_to_rgb` in `*.metal`, `*.swift`) | Plume has only `Brush.metal` and `Composite.metal`; no UI shaders | P0 | M |
| PAN-03 | Colour maths: `ColorToRawValue`, `RawValueToColor`, planar and slider constraints, ramps, HSL/HSV | `Util/ColorPickerUtils.cs:142-243,284-419,467-566`; `HSLColor.cs` | **Missing**: only an internal HSL port `StrokeKit/Brushes/HSLColor.swift:10-100` (no HSV, no Hue01, not public) | Port the two shipping modes (plus tests); expose `HSLColor` | P0 | S |
| PAN-04 | Value slider: vertical, live 128-sample ramp, black backing, 3D handle | `GUI/ColorPickerSlider.cs:34-99`; prefab `:1008,2147` | **Missing**: planned `.slider(horizontal:false)` "Hue" in `PaletteLayout.swift:179` is layout only | No ramp, no HS-L lightness slider, no handle, no render | P0 | M |
| PAN-05 | Colour-pick input: panel-perpendicular reticle ray, tilted-plane hit to (x,y), capture rules (slider falls back to panel collider, selector does not), `ColorFinalized`, tool reset | `GUI/ColorPicker.cs:87-166,214-223`; `ColorPickerSelector.cs:99-104`; `GUI/BasePanel.cs:1098-1118`; `GUI/SketchSurfacePanel.cs:213-218` | **Partial**: `PokeDetector`/`GazePinchHandler` emit `.value` for rect `.colorField`/`.slider` (`PaletteInteraction.swift:49-225`); unwired, no polar or tilted-plane mapping | Add tilted-plane control kind, polar clamp, depth/slider coupling, finalize event | P0 | M |
| PAN-06 | Default mode HS-L polar; second mode SV-H; mode toggle prism button; persisted `ColorMode` | `GUI/CustomColorPaletteStorage.cs:45-71`; `Util/ColorPickerUtils.cs:421-456`; `GUI/ColorSpaceToggle.cs:34-73`; `GUI/MultistateButton.cs:163-205`; `Scenes/Main.unity:9831-9866` | **Wrong**: docs choose SV-H as the only mode (`input-ui-tools-spec.md:1149-1153`, `research/04-interaction-ui.md:79`); no code | Default and toggle differ from upstream; no persistence | P1 | S |
| PAN-07 | Brush colour limits (`m_ColorLuminanceMin`, `m_ColorSaturationMax`) in picker and on brush change; luminance-only clamp in the controller | `BrushColorController.cs:23-63`; `ColorPickerUtils.cs:349-419,553-566`; `Brushes/BrushDescriptor.cs:123-124` | **Missing**: fields decoded `BrushDescriptor.swift:202-203`, never read (searched `colorLuminanceMin, colorSaturationMax` in `App/`, `PlumeRender/Sources`) | e.g. Light, Fire, Highlighter (0.04 / 0.98) can pick colours upstream forbids | P1 | S |
| PAN-08 | Chosen colour reaches the brush: pointers recoloured, new stroke uses it, live stroke keeps its colour | `BrushColorController.cs:23-40`; `PointerManager.cs:173-180`; `PointerScript.cs:598-603` | **Done**: `AppModel.swift:126-132`, `StudioView.swift:41`, `StrokeController.swift:174-177` | (gamma-space handling matches; see PAN-47 for clamping of `UIColor` bridge) | P0 | n/a |
| PAN-09 | Colour tints pointer, size indicator, preview light, both controllers, HMD; glow boost for emissive brushes | `PointerScript.cs:598-629`; `InputManager.cs:841-854` | **Partial**: cursor sphere in brush colour `CursorMesh.swift`, `StrokeController.swift:160` | Cursor goes grey when painting is off (upstream keeps colour); no emissive glow; no hand/wrist tint | P1 | S |
| PAN-10 | Panel flair: always-visible colour swatch beside the Color panel; bloom swatch for emissive brushes | `GUI/PanelFlair.cs:65-99`; `Prefabs/ColorSwatch.prefab`; `BrushDescriptor.m_UseBloomSwatchOnColorPicker` | **Missing**: absent (searched `flair` in `App`, `Packages`); flag decoded `BrushDescriptor.swift:217` only | No swatch next to the picker | P1 | S |
| PAN-11 | Custom palette: 7 user slots, empty at start, "+" slot stores current colour, tap recalls, compaction | `GUI/CustomColorPalette.cs:83-103`; `CustomColorButton.cs:99-117`; `CustomColorPaletteStorage.cs:29,60-63,89-185` | **Wrong**: nine hard-coded swatches `AppModel.swift:61-67`, `StudioView.swift:113-123`; no add | Users cannot save colours; list is not user data | P0 | M |
| PAN-12 | Palette trash that appears under the hovered filled slot; delete shifts the rest left | `CustomColorPalette.cs:61-81`; `CustomColorButton.cs:91-103`; `CustomColorPaletteStorage.cs:157-185` | **Missing**: absent (searched `trash, clearColor` in `App`, `PlumeUI`) | No delete | P1 | S |
| PAN-13 | Palette persisted in the sketch (`Palette.Entries`), restored on load, cleared on New Sketch | `Save/SaveLoadScript.cs:617`; `Save/SketchSnapshot.cs:100`; `App.cs:1046`; `Save/SketchMetadata.cs:465-480` | **Partial**: format layer reads and writes it (`TiltFormat/SketchMetadata.swift:343,405,487`); the app never does | Wire palette to document load/save/new | P1 | S |
| PAN-14 | Palette semantics in Plume's docs ("8 recent colours auto-pushed on stroke commit", "12-entry default palette") | upstream has neither: `CustomColorPaletteStorage.cs:60-63`, `Palette` in `SketchMetadata.cs:465` | **Wrong** (docs only, no code): `app-model-persistence-spec.md:505`, `input-ui-tools-spec.md:663,1153`, `01-prd.md:78` | Spec invents behaviour and cites a non-existent upstream source (VERIFY V12) | P1 | S |
| PAN-15 | Startup/New-Sketch defaults: brush Light, colour (0.2, 0.2, 0.902), palette cleared, straightedge off | `App.cs:836-837,1031-1050`; `Scenes/Main.unity:9329,9817` | **Wrong**: Marker + red `AppModel.swift:94,109-112`; `newCanvas()` does not reset (`:136-141`) | Different defaults, no reset semantics | P1 | S |
| PAN-16 | Dropper tool: brush + colour + size from the touched stroke, or pixel colour from a reference image; radius 0.1, offset 0.22 | `Tools/DropperTool.cs:19-270`; `Scenes/Main.unity:17697-17714`; `GUI/PanelManager.cs:2104-2106` | **Missing**: enum only `ToolKind.dropper` `PaletteAction.swift:13` | Needs stroke intersection query and tool state | P1 | M |
| PAN-17 | Dropper visuals and audio (cone + sphere on the hand, description billboard, enter speed 16, two sounds) | `Tools/DropperTool.cs:62-120,248-269`; `AudioManager.cs:445-451` | **Missing**: absent | No visuals, no sounds | P1 | S |
| PAN-18 | LDR/HDR colour popups for sky, fog and light colours, with their own `ColorController` | `Prefabs/PopUps/PopUpWindow_ColorPicker{Ldr,Hdr}.prefab`; `ColorPickerUtils.cs:85-136`; `GUI/BackdropButton.cs:54-73`; `GUI/LightsPanel.cs:429` | **Missing**: absent | Environment and Lights colour editing not possible; depends on other analysts' panels | P2 | M |
| PAN-19 | Panel-focus dimming (1.0 gaze-active, 0.353 inactive) and reticle snapped on the tilted slice | `GUI/ColorPicker.cs:66-76,168-201`; `GUI/BasePanel.cs:913-927`; `Scenes/Main.unity:27684-27685` | **Missing**: absent | No focus or hover affordance | P1 | S |
| PAN-20 | Palette colours feed disco-light colours | `CustomColorPaletteStorage.cs:97,148`; `LightsControlScript.cs:145-148` | **Missing**: absent | Trivial side effect, only matters with Lights panel | P2 | S |
| PAN-21 | Colour value bridge from system `ColorPicker`: gamma-space sRGB without clamping | `Color` stays in Unity gamma space | **Partial**: `AppModel.swift:172-176` uses `UIColor.getRed` (extended sRGB) with no clamp to 0...1 | VERIFY on device that wide-gamut picks do not produce out-of-range channels | P1 | S |
| PAN-30 | Brush book panel: 4 x 3 icon grid of 3D buttons | `Prefabs/Panels/BrushesPanel.prefab:617,1317-3788`; `GUI/BrushGrid.cs:54` | **Missing**: SwiftUI `Picker(.menu)` `StudioView.swift:103-106`; planned grid 4 x 2 unrendered `PaletteLayout.swift:142-169` | No in-scene brush UI | P0 | L |
| PAN-31 | Brush list = `Manifest.Brushes` order, 48 entries, hidden compat excluded | `BrushCatalog.cs:103-160`, `Assets/Manifest.asset` | **Wrong**: alphabetical, 51 entries incl. Dot Marker, Plasma, Taffy `AppModel.swift:105-108`; `shipping` = exportManifest `Tools/import_upstream.py:196,255-256`; `BrushCatalog.swift:21-27` | Import manifest order and `hiddenInGui`; regenerate `brushes.json` | P0 | S |
| PAN-32 | Brush display names (`m_Description`): "Pinched Marker", "Dr. Wigglez", "Diamond", ... | `GUI/BrushTypeButton.cs:63-93` | **Wrong**: shows durable name `b.name` `StudioView.swift:104`; `description` decoded `BrushDescriptor.swift:176` unused | Use `description ?? name` | P0 | S |
| PAN-33 | Brush icons (`buttonimage`, 128 px, atlas) | `GUI/IconTextureAtlas.cs:15-110`; `BrushTypeButton.cs:63-93` | **Partial**: icons imported (`Resources/Brushes/*/icon.png`, 78 files, `project.yml:55-58`) but displayed nowhere | Build atlas, draw on buttons | P0 | M |
| PAN-34 | Selected-brush indication (white frame, inverted icon) and refresh on dropper/brush change | `Shaders/PanelButton_AtlasActive.shader`; `BrushTypeButton.cs:116-136`; `BrushGrid.cs:215-248` | **Missing**: absent | Selected state shader and logic | P0 | S |
| PAN-35 | Hover preview cube: extruding pill with brush name and swaying icon; button face blanks | `BrushTypeButton.cs:95-106,151-172`; `PreviewCubeScript.cs:33-60`; `Prefabs/PreviewCube_Pill.prefab` | **Missing**: absent | Needs pill mesh, label atlas, animation | P1 | M |
| PAN-36 | Paging: 4 pages of 12, opens on page 2, prev/next visibility, swipe/stick input | `BrushGrid.cs:71-73,197-239,331-377,379-455`; `GUI/NavButton.cs` | **Stub**: chevrons exist in layout with placeholder `.stepSize(0)` `PaletteLayout.swift:167-168`; 4 x 2 grid | No page action, no start page, no swipe | P0 | S |
| PAN-37 | Page-flip fold animation (90 deg about Y, 8 pages/s, edge give) and 0.1 s haptic | `BrushGrid.cs:239-330`; `BrushesPanel.prefab` (BrushGrid fields) | **Missing**: absent | Cosmetic; haptic only for accessories | P2 | S |
| PAN-38 | Brush selection semantics: pointers, custom button audio, tool reset, `BrushChanged` events | `BrushController.cs:38-56`; `PointerScript.cs:631-650` | **Partial**: `selectedBrush` -> `applyPaintSettings` `AppModel.swift:40,126-132` | No tool reset, no events for other panels | P0 | S |
| PAN-39 | Size mapping `BrushSize01` (square-root of radius), absolute size carried across brushes, default 0.5 | `PointerScript.cs:107-143,265-267,631-646` | **Wrong**: linear `AppModel.swift:128`, normalised value kept, default 0.3 (`:95`) | Sizes differ by brush and curve | P0 | S |
| PAN-40 | Brush size control: pad scroll (0.5 x 1.5), haptic ticks; no panel widget upstream | `SketchControlsScript.cs:1115-1135`; `Tools/FreePaintTool.cs:109-131`; `Scenes/Main.unity:27247,11942` | **Partial**: Studio `Slider` `StudioView.swift:108-111`; planned bottom-bar slider `PaletteLayout.swift:134` unrendered | No spatial size gesture; no detent feedback | P0 | M |
| PAN-41 | Size indicator on the pointer (sphere scaled by size, tinted) | `PointerScript.cs:652-662,605-614` | **Partial**: sphere `StrokeController.swift:155-161` (radius clamped 4 to 30 mm) | No glow; grey when painting is off | P0 | S |
| PAN-42 | Pre-stroke preview line of the real brush at the pointer tip | `PointerScript.cs:395-420,552-590`; `SketchControlsScript.cs:955,2065-2152` | **Missing**: absent (searched `preview` in `PlumeRender/Paint`) | Plume shows a plain sphere | P1 | M |
| PAN-43 | Audio-reactive: badge on brush buttons, Audio Reactor button and "Looking for audio..." popup | `GUI/AudioVizButton.cs`; `GUI/AudioVizPopUpWindow.cs`; `BrushTypeButton.cs:91-92` | **Missing**: absent | Needs an audio source on visionOS (microphone) | P2 | M |
| PAN-44 | Button hover and press animation (z -0.02, scale 1.1, collider grow 0.2; press +0.05/0.02) and toggle/unavailable looks | `GUI/BaseButton.cs:283-375`; `Shaders/PanelButton.shader`; `UIComponent.cs:22` | **Missing**: absent | No in-scene buttons | P1 | S |
| PAN-50 | Basic Tools panel in the scene (3 x 3 grid, 8 buttons) | `Prefabs/Panels/ToolsPanel.prefab:140-1379` | **Missing**: SwiftUI only; planned Tools tab unrendered `PaletteLayout.swift:199-228` | No spatial quick-access panel | P0 | L |
| PAN-51 | Undo button: greyed when empty, one step per press | `ToolsPanel.prefab:328`; `GUI/OptionButton.cs:64-107`; `SketchControlsScript.cs:3649,4226` | **Partial**: SwiftUI button, disabled by `canUndo` `StudioView.swift:139-141`, `PaintDocument.swift:15,59` | Not in scene; no unavailable tint | P0 | S |
| PAN-52 | Redo button | `ToolsPanel.prefab:1119`; `SketchControlsScript.cs:3652,4227` | **Partial**: `StudioView.swift:141-142`, `PaintDocument.swift:16,60` | Not in scene | P0 | S |
| PAN-53 | Undo/redo hold-to-repeat (0.5 s then 0.15 s) and gating (not painting, not grabbing, panels visible) | `SketchControlsScript.cs:1340-1357,1391-1413`; `Scenes/Main.unity:27260-27261` | **Missing**: spec only (`input-ui-tools-spec.md:1140-1142`, 0.5/0.12); `repeats: true` flag `PaletteLayout.swift:132-133` has no executor | Needs repeat timer and gating | P1 | S |
| PAN-54 | Undo/redo sounds (3 clips each; index bug skips the third) | `AudioManager.cs:461-468`; `Commands/BrushStrokeCommand.cs:42,73`; `Commands/DeleteStrokeCommand.cs:36,62` | **Missing**: absent (searched `AVAudio, AudioPlayback` in `App`, `Packages/*/Sources`) | No audio engine at all | P1 | S |
| PAN-55 | Eraser tool (toggle, sized orb, erases strokes it touches, hot/cold look, spin, crumple sound, haptic) | `Tools/EraserTool.cs:19-70`; `Tools/StrokeModificationTool.cs:19-250`; `ToolsPanel.prefab:756` | **Missing**: enum only `ToolKind.erase` `PaletteAction.swift:12` | Needs intersection query, delete command, tool visuals | P0 | M |
| PAN-56 | Straightedge toggle (guide line/shape) | `ToolsPanel.prefab:1379`; `SketchControlsScript.cs:3633-3640`; `PointerManager.cs` (StraightEdge*) | **Missing**: enum only `ToolKind.straightEdge` | No straight-edge mode | P1 | M |
| PAN-57 | Mirror: toggle, long-press options (Summon Mirror), mirror widget and symmetry pointers | `AdvancedToolsPanel.prefab:1261`; `GUI/LongPressButton.cs:27-87`; `Prefabs/PopUps/PopupWindow_MirrorOptions.prefab`; `SketchControlsScript.cs:3614-3622`; `PointerManager.cs` (`SetSymmetryMode`) | **Missing**: action only `PaletteAction.toggleMirror`; no symmetry code | No mirror painting | P1 | L |
| PAN-58 | Re-Color tool (`RepaintTool` with recolor) | `AdvancedToolsPanel.prefab:109`; `Tools/RepaintTool.cs:19-70` | **Missing**: enum only `ToolKind.repaint` | Needs intersection + recolor command | P1 | M |
| PAN-59 | Selection tool and Selection tray (group, flip, select all, invert) | `AdvancedToolsPanel.prefab:763`; `Prefabs/UIComponents/SelectionTray.prefab`; `Tools/SelectionTool.cs:24`; `GUI/SelectionTray.cs` | **Missing**: enum only `ToolKind.select` | No selection | P1 | L |
| PAN-60 | Tool state machine: default tool, toggle on/off, reset to default on colour/brush pick, hide on panel use, tool-changed refresh | `GUI/SketchSurfacePanel.cs:55-60,171-218`; `GUI/ToolButton.cs:33-55`; `BrushController.cs:45-48` | **Missing**: `ToolKind` enum only; `paintingEnabled` bool `AppModel.swift:97` | Foundation for every tool | P0 | M |
| PAN-61 | Beginner (ToolsBasic) vs Advanced (ToolsAdvanced + Extra) panel sets and mode toggle | `GUI/PanelManager.cs:351-356`; `Scenes/Main.unity:27370-27690`; `Prefabs/Panels/AdminPanel.prefab` (Advanced/Beginner toggle); `GUI/SketchSurfacePanel.cs:220-235` | **Missing**: absent (searched `advanced, beginner` in `App`, `PlumeUI`) | Plume has one palette; decide whether to keep two sets | P1 | M |
| PAN-62 | Guides panel: Cube, Sphere, Capsule, Ellipsoid stencils, Toggle Guides, Drafting Lines | `Prefabs/Panels/GuideToolsPanel.prefab:55-1111` | **Missing**: enums only (`ToolKind.stencil`, `PaletteAction.toggleGuides`) | Needs stencil widgets (other analyst) | P1 | L |
| PAN-63 | Extra panel hub (Environment, Lights, Backdrop, Guides, Poly Library, Camera Paths) | `Prefabs/Panels/ExtraPanel.prefab:398-1410`; `GUI/PanelButton.cs` | **Missing**: absent | Button shell only is in scope; targets owned by others | P1 | S |
| PAN-64 | Tools-panel buttons owned by other areas: Environment (popup), Cameras (`MultiCamTool`) | `ToolsPanel.prefab:626,877` | **Missing**: absent | Presence of the buttons; behaviour belongs to environments and camera analysts | P2 | S |
| PAN-65 | UI icon set for panels (`Resources/Icons`, 422 files at 128 px) | `Resources/Icons/*.png` | **Missing**: absent (searched `Resources/`: only `Brushes/` and `THIRD_PARTY_ASSETS.md`) | Import and atlas; check licensing note | P0 | S |
| PAN-66 | Hover description labels (pill with text, pops from the control; panel flair text) | `GUI/UIComponent.cs:57-170`; `UIComponentDescription.cs:36-83`; `Config.cs:282-318`; `BasePanel.cs:1169-1174` | **Missing**: spec only (UIX-22 `input-ui-tools-spec.md` tooltips) | Needs label atlas and pill mesh | P1 | M |
| PAN-67 | UI audio: hover, select (+20 dB), disabled; spatialised at the control | `AudioManager.cs:351-368`; `Scenes/Main.unity` AudioManager | **Missing**: absent (searched `AVAudio, CoreHaptics, haptic`: no matches in `App`, `Packages/*/Sources`) | No audio engine | P1 | M |
| PAN-68 | Toggle and unavailable visuals (white frame + inverted icon; 0.4 tint) shared by every button | `Shaders/PanelButton*.shader`; `GUI/UIComponent.cs:22`; `BaseButton.cs:217-252` | **Missing**: absent | Part of the overlay shader | P0 | S |
| PAN-69 | Undo/redo availability gating beyond stack emptiness | `SketchControlsScript.cs:1391-1407` | **Partial**: `canUndo/canRedo` from `UndoStack` (`PaintDocument.swift:15-16,59-60`) | No "not while painting, grabbing or in toss animation" conditions | P1 | S |
| PAN-70 | Studio window as accessible mirror of the palette (spec 4.8, parity test) | `docs/specs/input-ui-tools-spec.md` 4.8 | **Partial**: brush, colour, size, undo/redo, hand, immersion (`StudioView.swift:97-197`); no `.ornament`, no tools, no mirror | Parity test needs the in-scene palette first | P1 | M |
| PAN-71 | Pointing model for panel controls (ray, poke, gaze-pinch with tracking-area IDs) wired to a rendered palette | `GUI/BasePanel.cs:1098-1165`; `GUI/UIComponent.cs:223-262` | **Partial**: logic in `PlumeUI/PaletteInteraction.swift:49-225`, `TrackingAreaID.swift`; no renderer, nothing calls it | UIX-04/05 render and registrar missing | P0 | L |

### 2.1 Counts

58 rows (counted from the table above by script).

| By status | Count | | By priority | Count | | By effort | Count |
|---|---|---|---|---|---|---|---|
| Missing | 36 | | P0 | 25 | | S | 31 |
| Partial | 13 | | P1 | 28 | | M | 19 |
| Wrong | 7 | | P2 | 5 | | L | 7 |
| Stub | 1 | | | | | n/a (Done) | 1 |
| Done | 1 | | | | | | |

P0 effort total if built in dependency order: the shared UI render layer and pointing model (PAN-71, PAN-65, PAN-68), then colour maths and the picker (PAN-03, PAN-02, PAN-04, PAN-01, PAN-05, PAN-11), then the brush book (PAN-31, PAN-32, PAN-33, PAN-34, PAN-36, PAN-30, PAN-38, PAN-39, PAN-40), then tools (PAN-60, PAN-55, PAN-50, PAN-51, PAN-52). Rough order of magnitude for the P0 set: 10 to 14 engineer-weeks with the shared UI pass counted once (the four L items are PAN-71, PAN-01, PAN-30, PAN-50 and they share most of their cost); this is an estimate, not a plan.

---

## 3. Not applicable on visionOS / out of scope

| Item | Upstream | Reason |
|---|---|---|
| Teleport tool and button | `Tools/TeleportTool.cs`, `ToolsPanel.prefab:998`, `AdvancedToolsPanel.prefab:230`, `Audio/TeleportWoosh.wav` | The user is physically in the room; moving the canvas is world grab and scale (input analyst). Drop the button. |
| Touchpad/thumbstick brush paging and swipe-give | `BrushGrid.cs:99-160,379-432`, `ControllerMaterialCatalog` brush-page pad shader, Logitech pen checks | Controller pad hardware. The function (paging) is kept in PAN-36 with hand input. |
| Controller haptics for hover, size ticks, page flip | `BrushGrid.cs:281`, `FreePaintTool.cs:113-127` | Bare hands have no haptics; only PS VR2/Muse accessories (spec INP-25). Replace by spatial audio. |
| Brush-pad "sizer" and "brush page" graphics drawn on the controller | `Tools/FreePaintTool.cs:79-95`, `Input/ControllerGeometry.cs` | Controller-model specific. |
| Mobile panel variants (`*_Mobile.prefab`) and Quest/GVR panel map flags | `Scenes/Main.unity:27370-27690` | Other platforms. |
| Experimental-only UI: `BrushesPanel_experimental`, `ExperimentalPanel` (Double Mirror, Re-Brush, Save Model, profiling), `LabsPanel` (Twitch, YouTube, Tiltasaurus, Pin tool, spectator camera) | prefabs, `BrushTypeButton.cs:93-96` | Experimental builds only. |
| Picker modes `SL_H_Triangle`, `HL_S_Polar`, `HS_LogV_Polar` (HDR) in the main picker | `ColorPickerUtils.cs:39-48`, `Scenes/Main.unity:9846-9866` | Marked experimental upstream; HDR is only used by the lights pop-up (PAN-18). Optional later. |
| Monoscopic colour/brush selection tools | `Tools/ColorSelectionTool.cs`, `BrushSelectionTool.cs`, `BrushNColorTool.cs` | Mono/gaze mode only. |
| Per-brush custom button sound `m_ButtonAudio` | `BrushController.cs:40-44` | Null for all 48 shipped brushes. |
| Poly / Blocks brushes (BlocksGem/Glass/Basic, Pbr and Environment templates) in the brush list | `BrushCatalog.cs` compat list | Hidden compat brushes; Google Poly is shut down. |
| Admin panel items: Google Drive / cloud upload, profile and account, release notes, FAQ | `Prefabs/Panels/AdminPanel.prefab` | Online services (other analysts). |
| Tutorial prompts that point at the "+" slot (`Tutorial_AddColor`) | `Prefabs/Tutorials/Tutorial_AddColor.prefab` | Tutorial system (other analyst). |

---

## 4. Implementation notes

### 4.1 Gotchas and exact values a porter needs

Colour:
- HSL and HSV are computed on **gamma-space** colour; Unity `Color` throughout. `HSLColor.HUE_MAX = 6`; `Hue01 = h/6`; `HueDegrees = h*60`. Picker output is not tone-mapped upstream (`encodeHdr`); Plume must draw the picker **after the composite** and apply sRGB to Display P3 so a picked colour looks like the stroke it paints.
- Raw value layout: `x, y` = plane in [0,1]^2 (centre 0.5), `z` = slider in [0,1]. HS-L: `hue = atan2(2(y-0.5), 2(x-0.5))` (0 deg = +X = red, counter-clockwise), `s = radius`, `l = z`. SV-H: `s = x`, `v = y`, `h = z*6` (z clamped to `[0, 1-1e-4]`).
- `ApplyPlanarConstraint` projects out-of-disc points onto the rim (it never rejects); `RawValueToColor` can only fail for radius > 1 + 1e-5.
- `BrushColorController.CurrentColor` clamps **luminance only** (`ClampLuminance`, skipped for HDR); saturation max is enforced only by the picker's constraint, so an old out-of-range colour survives a brush change unless its lightness is too low (`BrushColorController.cs:50-63`).
- Luminance minimum is 0.04 for 20 of the 48 brushes (Highlighter, Soft Highlighter, Light, Fire, Embers, Smoke, Snow, Rainbow, Stars, Velvet Ink, Waveform, Electricity, Streamers, Hypercolor, Bubbles, Hyper Grid, Light Wire, Chromatic Wave, Dots, Comet); saturation maximum is 0.98 for seven (Highlighter, Velvet Ink, Waveform, Hypercolor, Neon Pulse, Light Wire, Chromatic Wave). Values were read from the descriptor assets; `brushes.json` already carries `colorLuminanceMin`/`colorSaturationMax`.
- Palette: 7 slots, valid flags, **compaction on every refresh** (`RefreshStoredColors`), the "+" slot is the slot at index `count`, saved as `Palette.Entries` (alpha forced to 255, `SketchMetadata.cs:465-478`, only the prefix up to the last valid slot, `GetPaletteForSaving :116-137`). Load with null clears all slots. New Sketch clears them.
- The picker mode (`ColorMode`) applies to all pickers (`ModeChanged`); the toggle is hidden when only one mode is valid.
- A pick calls `VerifyValidToolWithColorUpdate` (drops to default tool except Repaint/Recolor).

Brushes:
- GUI order is `Manifest.asset` `Brushes` order (48 entries; indices 0 to 47 as in 1.4.1); compat-only brushes are `m_HiddenInGui`. `Tools/import_upstream.py` currently derives "shipping" from `Support/exportManifest.json`, which also contains Dot Marker, Plasma and Taffy. Emit a `guiOrder` (index in `Manifest.Brushes`, or null) and use it.
- Page 2 (index 1) is the opening page; `Light` is the default brush and the default for New Sketch.
- Size: `BrushSize01 = invLerp(sqrt(min), sqrt(max), sqrt(size))`; set: `size = lerp(sqrt(min), sqrt(max), t)^2`. When changing brush, re-apply the **absolute** last size (canvas-space, so divide by canvas scale) clamped to the new range; the first brush uses `t = 0.5`.
- Icons are 128 px; the shipped brush icons are `buttonimage.png` (`WetPaint` is `.jpg`).
- Selected look is a white frame (11.5% of half a cell) with the icon inverted around 0.5, not a ring or glow.
- `AudioManager.ItemSelect` uses `Random.Range(0, Length-1)` on an int range, so with N clips only the first N-1 are played; with one clip index 0 always. Undo/redo clip 3 never plays upstream; a port should use all three (decide).
- Spec correction: the brush page flip has a haptic only (`BrushGrid.cs:281`); the "swish" belongs to wand-panel rotation (`PanelManager.cs:831`).

Tools:
- Tool ids: `BaseTool.ToolType` (`Tools/BaseTool.cs:20-46`): FreePaint 10, Eraser 11, Screenshot 12, Dropper 13, MultiCam 16, Teleport 17, Repaint 18, Recolor 19, Rebrush 20, SelectionTool 21, Pin 22.
- The Tools panel buttons are 0.35 units on a 0.422 grid pitch (3.5 cm buttons, 4.2 cm pitch) on a 19 cm panel; Plume's palette targets are 28 mm with 4 mm gaps (`PaletteTuning.swift:50-51`), a deliberate shrink.
- Undo/redo panel buttons fire once per press; repeats are for the controller command only.
- `Button_Undo`/`Redo` are `m_AllowUnavailable`, i.e. they poll `IsCommandAvailable` each `UpdateVisuals`.
- Panel scale reference: upstream panel 19 cm square, buttons 3.5 cm, brush grid 4 x 3; Plume wrist palette default 140 x 176 mm with 28 mm targets. A full-size upstream-style colour panel (11 cm disc + 11 cm slider + palette row) will not fit the wrist palette; see 4.2.

### 4.2 visionOS design notes (what a faithful spatial version needs)

Shared UI render layer (UIX-04, `input-ui-tools-spec.md` section 9.3), prerequisite for everything below:
- A Metal overlay pass **after composite** (no bloom, depth-tested with reverse-Z) that draws: rounded button quads from an atlas (icons 128 px, normal 0.75 brightness x focus tint; activated variant with white frame and inverted icon), hover z-lift and scale, press depth, unavailable tint (0.4), panel-focus tint (1.0 / 0.353), pill labels. Existing pieces: `PaletteLayout` (control rects in mm), `PaletteTuning`, `TrackingAreaID` (surface `.palette`). Missing pieces: the pass, atlas builder (UIX-06), pill mesh, text.
- Hit testing and capture already exist for axis-aligned rect controls (`PokeDetector` hover zone 30 mm, press penetration 6 mm, push-through cancel 25 mm; `GazePinchHandler` with `gazeDeltaGain` 1.5). Add a **plane-aware control** (arbitrary plane pose, size, polar clamp) for the colour slice and a depth-coupled slider.

Colour picker (PAN-01 to PAN-07, PAN-19):
- Geometry: reproduce the upstream hierarchy in the panel-local frame: cylinder/cube corner frame (bake `cylindercorners.fbx` and `cubecorners.fbx` to vertex arrays in `Tools/import_upstream.py`), a slice quad that translates along the frame axis (0, 0.31, -0.95) by `+/-0.3` units x raw z, the 3D marker and handle meshes (`pointer_open.fbx`, `pointer_open2.fbx`, drawn with an inverted-hull outline like `BakedMeshOutline`), the slider quad with the black backing, the seven-slot row and the trash.
- Shaders (new `ColorPicker.metal`): port `xy_to_polar`, `hue33_to_base_rgb`, `hue06_to_base_rgb`, `sl_to_rgb`, `sv_to_rgb` and the two-pass black backing; compute the slider ramp analytically in the fragment shader (upstream rewrites a 1 x 128 texture; a shader function of the raw value is cheaper and avoids uploads).
- Input mapping: a poke should hit the **slice plane**, not the panel plane: intersect the fingertip's path with the tilted slice (the upstream reticle ray is perpendicular to the panel, so the faithful equivalent is `intersect(ray(fingertip, -panelNormal), slicePlane)`; "closest point on plane" is the natural direct-touch variant). Slider: same with the slider quad; capture with the fall-back rules of 1.3.3. Gaze-pinch: register the slice quad and the slider as tracking areas (bump `TrackingAreaID.generation` when the mode toggles); at `began` take the ray hit on the slice, then apply device-pose deltas x gain; clamp radius to `saturationMax` exactly as `ApplyPlanarConstraint`.
- Spatial affordances that upstream gets from the 3D scene and Plume must draw: reticle (contact ring) on the tilted plane facing out of it, marker moving in 3D as the slice slides, slider ramp, hover scale on slots, trash under the hovered slot, flair swatch beside the panel with the bloom variant for the nine GUI brushes flagged `useBloomSwatchOnColorPicker`.
- Placement: the full picker is about 19 cm square upstream. Either give colour its own panel that can sit beside the wrist palette (recommended; matches upstream where Color, Brush and Tools are separate wand panels) or shrink to about 100 mm and keep 28 mm slots. Keep the system `ColorPicker` in the Studio ornament as the accessible fallback (spec 4.8).
- Optional Plume-native extension (not upstream): let the fingertip inside the volume set all three channels (angle/radius from plane position, lightness from depth), keeping the slider and plane as the reference behaviour.

Brushes (PAN-30 to PAN-44):
- A paged grid of 12 raised 3D buttons using the atlas icons; selected state per 1.4.1; hover brings up a **preview pill** that extrudes toward the user with the display name and a swaying icon (`(cos(2t)*20, cos(t)*45, 0)` degrees); selection plays the select click. Order and names from `Manifest.asset` plus `m_Description` (import additions).
- Paging with chevrons and poke-swipe (UIX-17 already plans both) rather than pad swipe; the fold animation is cosmetic and cheap (rotate off-screen columns about Y by up to 90 degrees and move 0.2 units back while sliding at 8 pages/s).
- Plume-native possibility: render a canned wiggle stroke with the real brush (BrushKit + StrokeKit already generate geometry) inside the preview pill instead of the static icon.
- Brush size: add a spatial gesture or slider on the palette (spec plans a bottom-bar slider and a P1 middle-pinch drag, 10 cm = full range) with the square-root curve and detent ticks every 0.2 as audio; show the size indicator sphere at the pinch point.

Tools and main panel (PAN-50 to PAN-64):
- 3 x 3 button grid; toggle buttons use the activated look; tool buttons bind to a real tool state machine (`SketchSurfacePanel` equivalent in SketchModel/App: default tool, `EnableSpecificTool`, `TriggerToolChanged`, reset on colour and brush pick).
- Tool visuals live on the **dominant hand** (eraser orb, dropper cone and billboard, selection orb), offset ahead of the fingertip like `m_PointerForwardOffset` (0.22 units for the dropper); they need the stroke-intersection query (`StrokeBVH` in the spec) that Plume does not have yet.
- Undo and redo: availability tint, hold-to-repeat on the hand command (0.5 s, then 0.15 s), `CanUndo` gating, and spatialised undo/redo clips.
- Mirror needs symmetry pointers plus a mirror-plane widget and a long-press options popup (Summon Mirror).
- Do not port Teleport (Section 3).

### 4.3 Plume files that would change

- `Packages/PlumeCore/Sources/PlumeUI/PaletteLayout.swift` (colour tab becomes slice + slider + 7-slot palette; real brush paging; tools tab), `PaletteInteraction.swift` (plane-aware control, polar clamp, finalize), `PaletteAction.swift` (colour mode, palette add/remove, page actions; fix `.stepSize(0)` placeholders).
- New `Packages/PlumeCore/Sources/...` colour module (port of `ColorPickerUtils`, `ColorController`, `CustomColorPaletteStorage`) and tests; make `StrokeKit/Brushes/HSLColor.swift` public (or move it to PlumeMath) and add HSV and `Hue01`.
- `Packages/PlumeCore/Sources/BrushKit` + `Tools/import_upstream.py`: GUI order and `hiddenInGui` from `Manifest.asset`, panel icon import (`Resources/Icons`), baked frame meshes; `BrushCatalog.swift:21-27` visibility rule.
- `Packages/PlumeRender`: new UI pass and `ColorPicker.metal`, atlas, `PaintSettings.swift` (colour limits, size curve inputs), `StrokeController.swift` (cursor colour when disabled, preview line).
- `App/Plume/AppModel.swift` (colour controller with brush limits, defaults, size mapping, palette storage, tool state), `StudioView.swift` (bind ornament to the same model; keep the system `ColorPicker` as fallback), new sound service.
- `App/Plume/PaintDocument.swift` (palette in document; undo gating).

---

## 5. Open questions for the product owner

1. Colour panel: should it be a **separate panel** like upstream (about 19 cm, beside the wrist palette) or a tab on the 140 x 176 mm wrist palette (spec 4.9)? A faithful 3D volume needs roughly 100 to 190 mm.
2. Default picker mode: upstream opens in the HS-L disc (hue by angle, lightness on the slider) and offers SV-H as the second mode. Plume's docs make SV-H the only mode "because it is easiest to hit". Which should ship as default, and do we want the toggle?
3. Palette: upstream is a manual seven-slot, per-sketch, initially empty palette. The spec adds "8 recent colours" and a "12-entry default palette". Keep upstream semantics, the spec's, or both?
4. Brush list: use upstream's 48 in manifest order (hiding Dot Marker, Plasma, Taffy and the four-page layout), or keep all 51 and sort differently?
5. Do we reuse Google's panel icons (`Resources/Icons`, Apache-2.0) as-is, or redraw them (the Plume brand cannot use Tilt Brush marks, `docs/legal-and-licensing.md`)?
6. Brush size: panel slider only, or also a pinch-drag gesture? Should the square-root curve and the "carry the absolute size across brushes" rule be kept exactly?
7. Beginner versus Advanced panel sets: keep two sets (Basic Tools vs Advanced Tools + Extra) or a single palette with a tools tab?
8. Preview: static brush icons with the swaying quad (upstream) or a live 3D stroke preview in the hover pill?
9. Do we want the Plume-native "reach into the colour volume" 3D picking in addition to the upstream slice + slider?
10. Sound assets: use the upstream UI and undo/redo clips (licence check in `THIRD_PARTY_ASSETS.md`) or new ones?
11. Is Teleport dropped entirely, and is Mirror/Straightedge needed before first release (they are P1 here)?
12. Should the undo clip index bug be reproduced or fixed (all three clips)?
