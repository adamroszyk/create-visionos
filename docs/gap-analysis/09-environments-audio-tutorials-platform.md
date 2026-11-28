# Gap analysis 09: environments, lighting, audio, haptics, tutorials, lifecycle, configuration and platform

| | |
|---|---|
| Area | Environments, scene lighting, audio and haptics, audio visualizer, tutorials/onboarding, app lifecycle, configuration, platform features |
| ID prefix | `ENV-nn`. These are **gap IDs**. Renderer-spec task IDs (`ENV-01`..`ENV-10`, `AUD-01`..`AUD-08`, `APP-nn`) are always written as "spec ENV-02" and so on, so the two numbering schemes do not collide. |
| Upstream | `../TiltBrush`, commit c5fb867. Paths in `Upstream` columns are relative to `Assets/` unless they start with `Support/`, `ProjectSettings/` or are a root file. |
| Plume | `<local checkout>` (paths relative to the repo root). |
| Method | Read the C#, the prefabs, scene, `.asset`, `.mat` and `.meta` YAML. Parsed the 15 environment assets, 11 environment prefabs, 136 brush descriptors and `Main.unity` with throw-away scripts. Cross-checked Plume's `environments.json` against the upstream assets field by field (15 presets, about 40 fields each, **0 mismatches**; see 1.1.5). Read-only everywhere except this file. |
| Units | Upstream room and scene space are **decimetres** (`VrSdk.cs:471,476` multiplies tracking metres by `App.METERS_TO_UNITS = 10`, `App.cs:42`). Distances, speeds and thresholds quoted from upstream code are in those units unless a metre is stated. |

---

## 1. Upstream scope

### 1.1 Environments and scene lighting

#### 1.1.1 Data model

`Environment` is a `ScriptableObject` (`Scripts/Environment.cs:21-145`):

- `m_Guid`, `m_Description`, `m_IconTexture` (picker icon).
- `m_RenderSettings` (`RenderSettingsLite`, `:51-79`): fog enabled/colour/density (+ start/end distance that are **ignored**: the fog mode is hard-wired to `Exponential`, `:57-66`), clear colour, ambient colour, skybox exposure, skybox tint, `m_EnvironmentPrefab` (a `Resources/` path string, deliberately not a reference so assets load lazily), `m_EnvironmentReverbZonePrefab`, skybox cubemap, reflection cubemap, reflection intensity.
- `m_Lights`: a list. Each light has colour, intensity, position, rotation, type, range, spot angle, shadows. `Light.Color` returns `m_Color * m_Intensity` with alpha 1, so lights are **HDR** (`:34-46`; Blue's main light is (1.55, 1.41, 1.77)).
- `m_TeleportBoundsHalfWidth` (metres), `m_ControllerXRayHeight`, `m_WidgetHome`, `m_SkyboxColorA/B` (the gradient sky colours).

`EnvironmentCatalog` (`Scripts/EnvironmentCatalog.cs:21-90`) builds a GUID dictionary from `Manifest.asset` plus `m_DefaultEnvironment` (`BeginReload`, `:45-62`). `Manifest.asset` lists **12** environments; the default (`Main.unity:9371`, GUID `5effa9d9…`) is Standard. `Hot`, `NoLights` and `Example` exist as assets but are in no manifest (`Example` only in `Manifest_Experimental.asset`), so `GetEnvironment(guid)` returns null for them and loading a sketch that names one logs "Unknown preset" and keeps the current environment (`Scripts/Save/SaveLoadScript.cs:552-565`).

#### 1.1.2 Runtime: `SceneSettings` state machine

`Scripts/SceneSettings.cs`. `m_TransitionSpeed = 2` (`Scenes/Main.unity:9385`), so each phase takes 0.5 s (`m_TransitionValue += speed * dt`, `:295-296,420-421`).

1. **Request** (`SetDesiredPreset`, `:597-637`): ignored when the target equals the desired one and nothing was modified, unless `forceTransition`. Records `skipFade`, `keepSceneTransform`, `hasCustomLights`. Resets the sky colours to the preset's A/B and the gradient skew, unless a custom backdrop is being loaded.
2. **FadingToBlack** (`Update_FadingToBlack`, `:291-324`): lerps clear colour, ambient, fog colour, reflection intensity, skybox tint, both gradient colours and every light's colour, range and spot angle toward black or zero. `Shader.SetGlobalFloat("_SceneFadeAmount", 1 - t)` (`:319`).
3. **Swap at black** (`Transition_FadingBlackToFadingScene`, `:326-408`):
   - fog enabled/mode/density (`FogDensity` setter divides by `App.Scene.Pose.scale`, `:155-162`), start/end distance;
   - `CreateEnvironment` (`:547-586`): destroys the old room geometry and reverb zone, `Resources.Load`s the new prefab as a child of `App.m_EnvironmentTransform` (a child of the scene root, so the environment **moves, rotates and scales with the scene pose**), instantiates the reverb prefab unparented, builds the low/high LOD lists from `GeometryTags`;
   - `RenderSettings.customReflection = cubemap`;
   - skybox: cubemap material (`_Tint` black, `_Exposure`, `_Tex`) if the preset has a cubemap, otherwise an instance of the gradient material with `_GradientDirection = up` (`:361-385`);
   - bounds, X-ray height, widget home; the scene pose resets to identity unless `keepSceneTransform` (`:392-403`).
4. **FadingToScene** (`:410-459`): the reverse lerp. Fog colour, reflection intensity and gradient colours go to the target (custom values when a custom backdrop is loading).
5. **Per frame** (`:461-519`): while transitioning, writes camera clear colour, `ambientSkyColor`, fog, reflection intensity, `defaultReflectionMode = Custom`, and each scene light (type, local position and rotation, colour, range, spot angle, hard shadows only when the preset flag is set). When idle it just refreshes fog density for the current scene scale (`:513-516`).
6. **LOD** (`UpdateEnvironment`, `:521-545`): if the head is inside `TeleportBoundsHalfWidth` (metres × 10) and above the floor, the **high-LOD** objects are on (the dust particles) and the **low-LOD** ones off (the ground disk that caps the world); the reverse outside.

The switch is an undoable `SwitchEnvironmentCommand` (`Scripts/Commands/SwitchEnvironmentCommand.cs:16-70`). It captures the previous custom backdrop and custom lights, merges consecutive switches, and its undo restores them. The default environment is applied at the end of `LoadingBrushesAndLighting` (`Scripts/App.cs:843`) and on Reset (`:1096`).

**User edits** (all undoable, all saved in `.tilt` metadata):
- Lights panel (`Scripts/GUI/LightsPanel.cs:28-440`): "Fill Light" (ambient), "Main Light", "Secondary Light"; colour via an HDR picker (log-V range, main light max 8, secondary max 1: `Scripts/Util/ColorPickerUtils.cs:69-73,125-136`), direction via a draggable gizmo; `ModifyLightCommand`; the metadata key is `Lights` (`LightsControlScript.CustomLights`, `Scripts/LightsControlScript.cs:103-136`). After a colour edit, `UpdateReflectionIntensity` runs (`:273-289`): if both lights' HSV value is below 0.25 (`m_ReflectionIntensityFallOff`, `Main.unity:9387`), reflection intensity = `ln(1 + max(v1, v2) / 0.25) × presetIntensity`, else the preset value.
- Backdrop (`Scripts/GUI/BackdropButton.cs`, `SkyboxControl.cs`, `FogDensitySlider.cs`): sky colours A/B and fog colour via colour pickers, fog density slider (0..0.04, `FogDensitySlider.cs:21`), a sphere handle that rotates the gradient (`GradientOrientation`), and "unlock skybox" (`UnlockSkyboxCommand`: turn a cubemap sky into its editable gradient). Commands: `ModifySkyboxCommand`, `ModifyFogCommand`, `UnlockSkyboxCommand`. Metadata key `Environment` (`SceneSettings.CustomEnvironment`, `:671-683`).
- `LightsChanged` compares light colours, ambient and light forward vectors (epsilon `1e-4`, `LightsControlScript.cs:22,72-96`) against the preset; `EnvironmentChanged` does the same for sky colours, fog and reflection (`SceneSettings.cs:201-213`). Only changed state is written to the file.
- **Disco mode** (`LightsControlScript.cs:36-70,150-208`): an easter egg that drifts both lights' rotation and the three light colours (palette `m_Colors`) between random keyframes; when audio-reactive mode is on and `_BeatOutput.z` exceeds `m_BeatThreshold`, it jumps to the next keyframe (jump speed 4, drift speed 1, 0.5 s between jumps).

#### 1.1.3 How scene lighting reaches the brush and environment shaders

All lighting is computed at draw time by Unity's built-in forward renderer. Strokes carry only vertex colour; nothing is baked, so a sketch relights when the environment changes.

| Input | Source | Mechanism |
|---|---|---|
| Light 0 "Shadow" | `SceneScript.cs:150-172` creates two `Light` objects under the environment transform; light 0 is `ForcePixel` with hard shadows (when the preset says so) | Unity main directional light; 84 `#pragma surface` shaders (Lambert, Standard, StandardSpecular, Unlit) |
| Light 1 "NoShadow" | same, `ForceVertex` | per-vertex / SH light, no shadow. `QualitySettings.pixelLightCount = 0` in every level (`ProjectSettings/QualitySettings.asset`), so only the forced light is per-pixel |
| Ambient | `RenderSettings.ambientSkyColor`; `AmbientMode = Flat` (3) | `Scenes/Main.unity:27`; `SceneSettings.cs:485` |
| Reflection | `RenderSettings.customReflection`, `reflectionIntensity`, `defaultReflectionMode = Custom` | Standard and StandardSpecular surface shaders sample `unity_SpecCube0`; the scene default is `sea_reflection.jpeg` (`Main.unity:39`) until a preset overrides it |
| Fog | `RenderSettings.fog*`, exponential, density ÷ scene scale | shaders without `nofog` get Unity's fog; additive brushes mostly opt out |
| Sky | `RenderSettings.skybox` (`Custom/Skybox` or `Custom/LinearGradient`) and camera clear colour | background pass |
| Scene fade | global `_SceneFadeAmount` | referenced by one shader only (`Shaders/Unlit-TextureCutoutNoCull.shader`); most of the darkening is the light/ambient/fog lerp |
| Shadows | quality level | level 2 (PC default, `QualityControls.cs:136-145`) = hard shadows to 30 units; levels 0-1 none; level 3 soft, 4 cascades (`ProjectSettings/QualitySettings.asset`) |

Tilt Brush has no light probes and no lightmaps on brush geometry. Environment meshes get their baked light from a detail-albedo texture (`_DETAIL_MULX2`, `*_LightBake_PNG.png`, 2048²), not from Unity lightmaps (`PrefabLightmapData.cs` exists but no prefab references it).

**What Plume does today.** The uniform block already has slots for fog, lights 0/1, ambient, reflection and the four audio vectors (`Packages/PlumeRender/Sources/PlumeShaderTypes/include/PlumeShaderTypes.h:115-131`), but `RenderEngine.swift:342-344` writes only a constant white light 0 along (0.35, 0.8, -0.45) and a constant 0.25 grey ambient. `Brush.metal:85-90` applies a half-Lambert placeholder (`mix(0.55, 1, n·l·0.5+0.5)`) to lit materials. Nothing reads `environments.json` at render time.

#### 1.1.4 Environment inventory (deliverable 1)

**Table A: render settings per preset.** All values from the `.asset` files; colours are gamma sRGB, three significant channels; lights are HDR (colour × intensity); `Fog d` is the exponential density in 1/decimetre.

| Preset (GUID prefix) | In `Manifest.asset` | Sky | Clear | Ambient | Fog colour, d | Reflection cube × intensity | Light 0 "Shadow" / Light 1 | Bounds ½-width (m) | Reverb |
|---|---|---|---|---|---|---|---|---|---|
| Standard (`ab080599`, default, first) | yes | gradient A (0.27, 0.27, 0.32) to B (0.04, 0.04, 0.09) | (0.16, 0.16, 0.20) | 0.39 grey | (0.16, 0.16, 0.21), 0.0025 | threelight_reflection.exr × 0.3 | (0.78, 0.82, 0.99) / (0.43, 0.42, 0.35) | 80 | CarpetedHallway |
| NightSky (`c504347a`) | yes | cubemap `nightsky.png` 4000×2000, exposure 1 (gradient A (0.08, 0.05, 0.18) to B 0 when unlocked) | black | (0.30, 0.30, 0.60) | (0.02, 0.01, 0.04), 0.006 | milkyway_reflection.png × 3 | (1.02, 0.76, 0.93) / black | 80 | Mountains |
| Space (`96cf6f36`) | yes | cubemap `milkyway_PNG.png` 12000×6000 (21 MB), exposure 1 | black | (0.23, 0.21, 0.36) | black, 0 | milkyway_reflection.png × 3 | (1.16, 0.87, 0.87) / black | 20 | Arena |
| DressForm (`e2e72b76`) | yes | gradient A (0.34, 0.35, 0.45) to B (0.09, 0.11, 0.18) | (0.22, 0.23, 0.32) | (0.41, 0.35, 0.60) | (0.17, 0.18, 0.24), 0.007 | threelight × 0.3 | (1.12, 0.92, 0.78) / (0.36, 0.35, 0.29) | 80 | LivingRoom |
| Pedestal (`ab080511-e465`) | yes | as DressForm | as DressForm | as DressForm | as DressForm | threelight × 1 | as DressForm | 80 | LivingRoom |
| Snowman (`ab080511-e565`) | yes | cubemap `snowysky.png` 2048×1024, exposure 0.95, tint (0.76, 0.82, 1.0) | (0.65, 0.70, 0.87) | 0.73 grey | (0.65, 0.73, 0.87), 0.005 | threelight × 0.3 | (0.24, 0.23, 0.35) / (0.41, 0.50, 0.66) | 80 | PaddedCell |
| PinkLemonade (`36e65e4f`) | yes | gradient A (1.0, 0.88, 0.66) to B (0.86, 0.29, 0.36) | (0.83, 0.37, 0.34) | (1.0, 0.90, 0.85) | (1.0, 0.55, 0.93), 0.025 | gradientblue.png × 0 | black / (0.50, 0.28, 0.32) | 80 | Room |
| Pistachio (`a9bc2bc8`) | yes | gradient A (1.0, 0.52, 0.35) to B (0.46, 0.78, 0.55) | (0.96, 0.67, 0.51) | (0.61, 0.84, 0.75) | (0.28, 0.57, 0.46), 0.015 | gradientblue.png × 0.3 | (0.21, 0.24, 0.17) / (0.98, 0.51, 0.44) | 50 | Room |
| Illustrative (`e65cde1a`) | yes | gradient A 0.76 to B 0.62 grey | 0.70 grey | white | white, 0.0125 | none × 0 | black / black | 100 | Room |
| Black (`580b4529`) | yes | gradient black | black | 0.39 grey | (0.02, 0.02, 0.02), 0 | threelight × 0.3 | as Standard | 100 | Room |
| White (`9b89b0a4`) | yes | gradient 0.78 grey | 0.78 grey | 0.39 grey | white, 0 | threelight × 0.4 | as Standard | 100 | Room |
| Blue (`0ca88298`) | yes | **cubemap** `gradientblue.png` 2048×1024, exposure 1.46, tint (0.46, 0.53, 0.70); gradient A (0.18, 0.24, 0.41) to B (0.36, 0.39, 0.60) when unlocked | (0.27, 0.31, 0.47) | (0.20, 0.29, 0.37) | (0.63, 0.71, 0.89), 0.005 | threelight × 0.8 | (1.55, 1.41, 1.77) / (0.27, 0.27, 0.22) | 100 | Room |
| Hot (`a2c32b35`) | **no** | gradient black (the black gradient sky covers the orange clear colour) | (1.0, 0.39, 0.20) | 0.50 grey | (0.89, 0.51, 0.28), 0 | none × 1 | **no lights** | 1000 | Room |
| NoLights (`c92c9792`) | **no** | cubemap `nightsky.png` | black | black | black, 0 | nightsky.png × 1 | black / black | 1000 | Room |
| Example (`69123d08`) | **no** (`Manifest_Experimental` only) | cubemap `milkyway.psd` 12000×6000 (64 MB), tint black | black | black | fog disabled | milkyway_reflection.png × 2 | (1.38, 0.72, 0.22) / (0, 0.21, 0.49) | 5 | Room |

Notes: skybox exposure and tint apply **only to cubemap skies** (the gradient shader has no `_Tint`, `Shaders/LinearGradient.shader:14-20`). Standard is the only preset that new sketches start in. The picker (`Scripts/GUI/LightingPopUpWindow.cs:17-70`) pages through the catalog in manifest order: Standard, NightSky, Space, DressForm, Pedestal, Snowman, PinkLemonade, Pistachio, Illustrative, Black, White, Blue.

Light direction check values (Unity directional light, forward = rotation × +Z; surface-to-light is the negation): Standard main (0, -0.866, +0.5), secondary (0, -0.643, -0.766); DressForm/Pedestal main (0.43, -0.766, 0.478), secondary (-0.56, -0.643, -0.522); NightSky main (0, -0.906, 0.423); Space main (0.557, -0.5, 0.663); Snowman main (-0.368, -0.848, 0.381), secondary (0.461, -0.643, -0.612).

**Table B: content per environment prefab** (`Resources/EnvironmentPrefabs/*.prefab`; positions in scene decimetres).

| Prefab | Used by | Geometry | Materials and shaders | Particles | Notes |
|---|---|---|---|---|---|
| `Standard.prefab` | Standard | `Geo_StandardStage` (Standard.fbx sub-mesh `#4300016`, y -0.25, scale 3×0.05×3), `Geo_FloorBackground` (y -0.5), `Geo_FloorForeground` (y -0.25), `Geo_Spikes` (scale y 0.5), `GroundDisk` (low LOD), `GroundUnderside` | stage uses `Standard_Mobile_StageBeveled.mat` (MobileDiffuse shader, lightmap + normal); floor foreground = `OffWhiteConcrete.png` 2048² × `Standard_LightBake_PNG.png` 2048² detail ×2; background and spikes near black; `TiltBrushStandardSpecular.shader` (UnityODS) elsewhere | `DustMotes` ×1, high LOD only | Standard.fbx is 279 KB and the same base mesh as NightSky, DressForm and Pedestal |
| `NightSky.prefab` | NightSky | same layout (NightSky.fbx) | `NightSky_*` (colours 0.02-0.12, own light bake) | `DustMotes` ×1 | stage mesh from Standard.fbx |
| `DressForm.prefab` | DressForm | floor from DressFormEnvironment.fbx; `DressFormModel` (0, 0, 5) scale 0.108: `Geo_Form` (DressForm.fbx, `stockman_woman_b.jpg` 2048²) and `Geo_Metal` (`Base.mat`); `Geo_Spikes` (Pedestal env mesh, y-scale 0.4); `Geo_PropStage` (Standard.fbx `#4300018`) | StandardSpecular family | `DustMotes` (speed 0.05, colour 0.49) | model file 262 KB |
| `Pedestal.prefab` | Pedestal | floor from PedestalEnvironment.fbx; `Pedestal` mesh (Pedestal.fbx 146 KB) at (0, 0.217, 5) scale (23.4, 23.4, 18.2); `Geo_PropStage` | `concrete_tinycracks.mat` etc. | `DustMotes` | preset `m_WidgetHome` = (0, 9.675, 5), the pedestal top |
| `Snowman.prefab` | Snowman | `Geo_Ground`, `Geo_Snowman` (snowman.fbx, **10.2 MB**, scale 0.07, z 5), `Geo_GroundBackfaces` (`GrayBackfaces.mat`), `HemiSphere` (**inactive**, `TransformModeDome.mat`) | `snow.mat`, `snowman.mat` (StandardSpecular + `Snowman_LightBake_PNG` detail ×2 + normal map) | `Snow` (25/s, prewarm) + `SnowFiller` (100/s): max 10 000, lifetime 30 s, start speed 2, gravity 1, size 0.15-0.3, force curves on x/z, size curve 0 to 0.975 to 0 | particle material uses a built-in particle shader with `SnowParticle.png` 512² |
| `Space.prefab` | Space | `Moon` (built-in sphere, scale 3.64, at (0, 13, 5)); `Sun_HighLOD` (sphere scale 40 at (-649, 412, -576)) with `VRFlare` and 3 `Flare` quads | `Moon.mat` (MoonColor.png + MoonNormal.png, both 4096×2048, 15 and 17 MB), `Sun.mat` (Sonic Ether `SEEmissiveTextured`, emission (0.54, 0.55, 1.0)), `SunFlare/1/2.mat` (`BasicsAtlas.png` 1024², tints (1, 0.6, 0.96), (0.17, 0.09, 0), (0.10, 0.06, 0.07)) | `StarParticles1-6`: sphere shapes radius 60/90/120/180/360/750, lifetime 50 s, sizes 0.25-0.5, 0.5-1, 1, 2, 4, 5-8, rates 1/s (10/s for #6), `StarParticles.png` 256² | `VRFlare` positions flares at `head - depth*dir - cross*dot*scale` with (depth, cross) = (0.2, 0.005), (0.8, 22.66), (0.93, 24.17) (`Scripts/VRFlare.cs:25-48`, `Space.prefab:23942-23951`) |
| `AmbientGrid.prefab` / `AmbientGrid_Blue.prefab` | White / Blue | two `crossfield.fbx` grids (`AmbientGridBig`, `AmbientGridSmall` at 0.5×) + an empty `AmbientGridAudio` | `AmbientGrid.mat`: additive `AmbientGrid.shader`, near fade 10 to 20, far fade 50 to 30 | none | `AmbientGrid.cs:25-60`: scale-driven power-of-two blend, snapped to 10-unit grid cells around the camera; base colour 0.0235 (Blue 0.0157) |
| `AmbientDust.prefab` / `AmbientDustDim.prefab` | Black / Illustrative, PinkLemonade, Pistachio, Example | one particle system | `DustMotes.mat`: `ParticleDustBokeh.shader` (two-half-atlas bokeh blend, `_BokehDistance` 20, additive, tint 0.30), `DustMote.png` | 15/s, lifetime 15 s, box (60, 60, 45) at y 15, size 0.2 (Dim 0.15), colour 0.42 (Dim 0.29), prewarm, size-over-lifetime 0, 1 at 9 %, 1 at 90 %, 0 | |
| (empty string) | Hot, NoLights | none | none | none | `Resources.Load("EnvironmentPrefabs/")` returns null |
| `Intro.prefab` | **nobody** (no asset or script references GUID `bb37dfef…`) | Standard layout + "TiltBrush" and "ByGoogle" logo quads + a cube of `ScreenshotBackboard` planes | | | dead asset; do not port |

Unreferenced environment assets (do not ship): `Environments/Space/MirrorBall.obj`, `Environments/Space/Materials/DiscoMoon.mat`, `Resources/Cubemaps/gradient.jpg`, `overhead_reflection.exr`, `threewindow_reflection.exr`, and `sea_reflection.jpeg` except as the scene default reflection.

Source sizes (decimal MB, `.meta` excluded): `Environments/` 203 MB (Standard 125 MB, mostly four 24-28 MB PSDs for the stage textures plus a 7 MB light-bake PSD; Space 34 MB; Snowman 21 MB; the other three 6-9 MB each); `Resources/Cubemaps/` 105 MB of which `milkyway.psd` is 64 MB and used only by the experimental Example preset.

#### 1.1.5 Plume's data and renderer status

- `Packages/PlumeCore/Sources/BrushKit/Resources/environments.json` lists 15 presets: Black, Blue, DressForm, Example, Hot, Illustrative, NightSky, NoLights, Pedestal, PinkLemonade, Pistachio, Snowman, Space, Standard, White (generated by `Tools/import_upstream.py:329-389`, decoded by `EnvironmentPreset`, `BrushCatalog.swift:84-136`, `EnvironmentCatalog.bundled()`, `:138-145`).
- It carries guid, description, fog (enabled, colour, density), clear and ambient colours, skybox (exposure, tint, source cubemap path, gradient A/B), prefab name, reflection (intensity, source path), lights (colour, intensity, rotation, type, shadows) and bounds. My field-by-field comparison with the assets found no differences.
- It **drops**: reverb zone prefab, `m_WidgetHome` (Pedestal's is non-zero), `m_ControllerXRayHeight`, icon texture, fog start/end (harmless), light position/range/spot angle (harmless for directional lights). The cubemap fields are source-file paths only; nothing was converted or copied (`Resources/` contains only `Brushes`, `project.yml:59` is a TODO).
- **Nothing renders yet.** `Packages/PlumeRender` has no sky, fog, environment mesh, particle, reflection or ground code. The only environment-like items are `RenderSettings.fullClearColor = (0.03, 0.03, 0.06)` (`RenderSettings.swift:28`, used at `RenderEngine.swift:422`) and `cu.envOpacity = 1` (`RenderEngine.swift:356`). In `.full` immersion the user sees a flat dark blue void, not Standard's sky and stage (`docs/device-testing.md` says the same).
- The app never loads `EnvironmentCatalog`; `AppModel` has no environment state (`AppModel.swift:60-110`). `PaletteAction.pickEnvironment` exists as an action (`Packages/PlumeCore/Sources/PlumeUI/PaletteAction.swift:43`), but the palette layout has only the tabs brushes, color and tools (`PaletteLayout.swift:31`) with Passthrough/Portal/Environment mode toggles on the tools tab (`:213-227`); no control emits `pickEnvironment` and the spec's "World tab" does not exist; nothing renders the palette anyway, and a model-level `SwitchEnvironmentCommand` exists (`Packages/PlumeCore/Sources/SketchModel/Commands.swift:294-323`) but nothing calls it, and it does not capture custom lights or backdrop the way upstream's does.
- `.tilt` metadata for `EnvironmentPreset`, `Lights` and `Environment` round-trips losslessly (`TiltFormat/SketchMetadata.swift:216-293,328-331,364,409,466,489`), but nothing applies it.

**How switching environments affects brush lighting** (what a port must reproduce): switching changes, together, the two directional lights (HDR colour, direction in scene space, which one casts shadows), the flat ambient, the reflection cube and its intensity, the fog colour and density, and the sky/clear colour. The change fades through black over 0.5 + 0.5 s, so strokes darken and relight; because strokes store only vertex colour, **every** stroke relights, and because the lights are parented to the scene they rotate with a world grab. A custom `Lights` or `Environment` block in the file overrides the preset values on load and is cleared by switching preset (undo restores it). Editing a light colour re-derives reflection intensity with the log fall-off above. In Plume's passthrough mode there is no environment, so a fixed key/fill preset replaces all of this (renderer-spec §5.3).

### 1.2 Audio

#### 1.2.1 Structure

- **`AudioManager`** (`Scripts/AudioManager.cs:29-639`), configured in `Scenes/Main.unity:9396-9535`. A pool of **16** one-shot voices (round-robin, no stealing, `:199-207,617-631`), **8** named loops (`StartLoop` refuses a duplicate name, falls back to stealing the next slot, `:236-269`), one non-spatial music source (`:223-224`). Sources are `GvrAudioSource` (Google VR audio, HRTF on, log roll-off, min 1 / max 10 units, Doppler 1, spatial blend 1: `Prefabs/AudioOneShot.prefab`, `AudioLoop.prefab`), with a per-call `gainDb` (0 to 24) on top of volume.
- `AudioManager.Enabled` = internal flag **and** not `UserConfig.Flags.DisableAudio` (`:37-48`); setting it false stops all loops and resets pointer audio. It is switched off while system-audio capture is active, to avoid a feedback loop (`AudioCaptureManager.cs:114-136`).
- **Reverb zones**: one of 6 `GvrAudioRoom` prefabs per environment (`Resources/EnvironmentAudio/ReverbZone_*.prefab`, shoebox room with wall materials, reflectivity, reverb gain/brightness/time). Values: Room (walls 6/6, floor/ceiling/front/back 7, reflectivity 0.547, gain -7.4 dB, brightness 0.487, time 0.25, size 50³); CarpetedHallway (7/7, floor 6, ceiling 15, 15/15, all reverb 0, 50³); LivingRoom (7/7, 6/6, 7/7, 1.145, -9 dB, -0.46, 0.33, 50³); PaddedCell (all 7, 0, -15.5, -0.403, 0.83, 100³); Mountains (all 6, 0.547, -15.8, -0.831, 1.48, 1000³); Arena (18/18, 12/12, 18/18, 0.789, -15.7, -0.56, 2.85, 10000×10000×1000). Material ids are `GvrAudioRoom.SurfaceMaterial` (e.g. 6 CurtainHeavy, 7 FiberglassInsulation, 15 PlasterRough, 18 PolishedConcreteOrTile).
- **Brush audio** lives on the pointer, not in `AudioManager` (see 1.2.3).
- **Haptics** are in `InputManager` (see 1.2.5).

#### 1.2.2 Audio inventory (deliverable 2)

231 WAV clips, **118 MB** of source audio (none compressed in the repo); 193 are referenced by something, 38 are not.

| Class | Clips | Source size | Format | Trigger | Plume |
|---|---|---|---|---|---|
| Brush loop layers (`Resources/BrushAudio/`) | 126 | 58.6 MB (438 s total, longest 9.1 s) | 83 mono 16-bit, 26 stereo 16-bit, 17 stereo 24-bit, all 44.1 kHz | looped per brush while a stroke is active: 73 of the 136 descriptors have audio (44 with 3 layers, 29 with 2, 63 none: Blocks, Poly, most experimental); volume and pitch follow tip speed | none |
| AudioManager one-shots, loops and music | 54 distinct | 6.2 MB | mostly mono 44.1/48 kHz | UI, undo/redo, widgets, grab, save/load, intro (table below) | none |
| Tool sounds (`EraserTool`, `SelectionTool`, `PinTool`, tool-attached `GvrAudioSource` loops) | 9 distinct (`Erase_OneShot_C/D`, `SelectOneShot`/`_B`, `Erase_Active`, `wand_erase_loop`, `wand_selection_loop`, `pin_tool_loop_2_lower_freq`, `recolor_loop_3_base`) | 1.3 MB | mono | tool active (fade in, fade out) | none |
| Notification and tutorial extras | 4 more (`Sparkle_OneShot`, `ting`, `notification_fall_1`, `pencilwriteloop` = `Pointer_Main`'s sketch-playback loop; `metalclick` is also an AudioManager clip) | 1.1 MB | mono | info cards, intro stroke milestone | none |
| Unreferenced, do not port | 38: `Music/TiltBrush_Intro.wav` (4.5 MB, 16.9 s, 24-bit) and `TiltBrush_IntroMode.wav` (32.6 MB, 184.6 s), 9 `Resources/X/BrushAudio` clips (12.6 MB), 27 loose clips (`Panel_*`, `Brush_Gain/Lose_Focus`, `Wand_Gain/Lose_Focus`, `SaveIcon_*`, `SnapShot_Fall_*`, `Select_Active`, `Trash_Sketch`, `WorldGrab`, `WhooshText`, `drawer*`, `OculusTouchFeedbackRumble`) | 38 | about 50 MB | | never | n/a |
| Ambient environment audio | **none**: `AmbientGridAudio` is an empty object; the six reverb prefabs are the only environment audio | | | | none |
| Music | `AudioManager.m_GameMusic` = 2 entries ("Temp 1", "Temp 2") whose clip GUIDs resolve to **no file** in the repo (dangling); the music buttons are inert | | | | none |

The three `Random.Range(0, n - 1)` picks (integer overload, exclusive upper bound) mean **`Undo_3`, `Redo_3` and `thwong3` never play** and `m_ItemSelectSounds` (one clip) always picks index 0 (`AudioManager.cs:362,462,467,534`). `m_ButtonAudio` is unset on all 136 brush descriptors (`Resources/**/*.asset`), so the "brush picked" sound never plays (`BrushController.cs:40-44`).

**AudioManager sound events** (volume / gain in dB, trigger sites found with `grep`; the last row lists API methods that have no caller in this checkout).

| Event | Clip | Level | Trigger |
|---|---|---|---|
| Item hover | `hover_button_subtle_1_June_18` | vol 0.5 | `GUI/BaseButton.cs:325`, `LongPressButton.cs:79` |
| Item select / disabled | `button_click_ver1_march9` / `NoButton_6` | +20 dB / 1.0 | `BaseButton.cs:299,302` |
| Panel gaze activate / deactivate | `hover_panel_subtle_1/2_June_18` | vol 1, +5 dB, min 0.25 s apart | `GUI/BasePanel.cs:743,746` |
| Panel flip (rotate wand panels) | `wand_rotation_swipe_1_june_18` | 1, +5 dB | `PanelManager.cs:831` |
| Pop-up opens | `subpanel_open_ver1_march9` | +20 dB | `GUI/PopUpWindow.cs:154` |
| Pane attach / move | `WoodSnap` / `WoodPip` (move min 0.05 s apart) | 1.0 | `PanelManager.cs:1232,1131` |
| World grab start, loop | `select_object__march16` (+6 dB, min 0.2 s); loop `scale_tool_loop_layer_1` | loop volume = clamp(smoothed abs(Δscale)/dt ÷ 3, 0, **0.5**), smoothing `lerp(50·dt)` | `SketchControlsScript.cs:2150-2251`, `Main.unity:9450` |
| Widget show / hide | `object_panel_spawn_4_june_19` / `throw_panel_ver1_march9` | +12 dB, min 0.1 s | `Widgets/GrabWidget.cs:653-689`, `CameraPath.cs` |
| Undo / redo | `Undo_1..3` / `Redo_1..3` (see the bug above) | 1.0 | `Commands/BrushStrokeCommand.cs:42,73`, `DeleteStrokeCommand.cs:36,62` |
| Sketch loaded, saved, grouped | `ding_filtered_june_4_2` | +8 dB (grouped: 0.5) | `App.cs:1143`, `Save/SaveLoadScript.cs:437`, `SelectionManager.cs:704` |
| Trash (new sketch), soft trash | `erase_sketch_6`, `Trash_Soft` | 1.0 | `SketchControlsScript.cs:3611`, `Tools/MultiCamTool.cs:530` |
| Duplicate / stamp | `stamp_model__march16` | +10 dB | `ClipboardManager.cs:57` |
| Mirror toggle | `mirror_button_A` then `mirror_button_B` twice, 0.4 s apart, at 120° and 240° offsets and half and quarter distance | 0.5, 0.1, 0.03 | `Widgets/SymmetryWidget.cs:373`, `AudioManager.cs:508-523` |
| Teleport | `TeleportWoosh` | 0.5 | `Tools/TeleportTool.cs:372` |
| Screenshot | `Take_Snapshot` | 0.3 | `Tools/MultiCamTool.cs:1522,1662,1752` |
| Dropper overlap / pick | `color_brush_overlap__march16` / `color_picked_D_June_20` | 1.0 / +17 dB | `Tools/DropperTool.cs:263,162,184` |
| Slider tick | `SubPanel_Slider` | 0.8 | `GUI/QualitySlider.cs:70`, `StrokeSimplificationSlider.cs:109`, camera tool |
| Pin enter / wobble / unpin | `whip` / `thwong1..3` / `pop` | 1.0 | `WidgetPinScript.cs:246,278,287` |
| Selection toggle | `SelectionToggle_Up` / `_Down` | 0.25 | `Tools/SelectionTool.cs:72`, `PinTool.cs:89` |
| Quick-tool radial open / close / hover | `freq_used_toolbox_popup/close/hover_style_A` | 0.3, spatial blend 0.5 | `GUI/PinCushion.cs:73,88,219`, `SketchControlsScript.cs:1307` |
| Transform reset | `reset_scale_style_A` | 0.15, non-spatial, 2 units above head | `SketchControlsScript.cs:2271` |
| Advanced-mode switch | `mode_switch_4_adv/beg_TADA…` | +12 dB | `PanelManager.cs:681` |
| Controller swap | `metalclick` | 1.0 | `SketchControlsScript.cs:1159` |
| Hint animate | `hints_popup_style_A` | min 0.25 s | `ControllerBehaviorBrush.cs:20`, `ControllerBehaviorWand.cs:47`, `TutorialManager.cs:265`, promos |
| Memory exceeded / upload cancelled | `fail_cancel_upload_6` | 1.0 | `App.cs:1269`, `SketchControlsScript.cs:3904` |
| Intro: startup sound, "magic controller", transition | `startup_sound__march16` (7.7 s mono), `magic_controller__march16` (+10 dB), `load_sketch__march16` (+12 dB) | music vol 0 on load | `App.cs:909,1219,1225,1231`, `GUI/NewSketchButton.cs:37` |
| Selection highlight loop | `selected_object_glow_loop__april30` | vol 0.18, fades down 0.2/s | `SelectionManager.cs:457,461` |
| Upload loops and "upload complete" | `uploading_loop_april30`, `upload_loop_taking_forever_2`, `upload_success_3` | | `Sharing/VrAssetService.cs` (Poly, n/a) |
| `PlayIntroReveal`, `StartLoop` direct, `m_CountdownSound` | | | no callers |

Tool loops (`Tools/StrokeModificationTool.cs:35-152`): per tool `m_AudioVolumeMax` and `m_AudioAttackSpeed`; fade in at attack speed, fade out at half the ratio rate so the volume reaches zero before `Stop()` (avoids a click).

#### 1.2.3 Brush audio (the `PointerScript` port target)

`Scripts/PointerScript.cs:269-312,492-505,920-958`; descriptor fields `Scripts/Brushes/BrushDescriptor.cs:89-98`; `Prefabs/Pointer_Main.prefab:284-288`.

- `Pointer_Main` has **3** looping `GvrAudioSource`s (spatial, volume 0, play-on-awake, Doppler 0, min 0.75 / max 15). `Pointer_Aux` (mirror copies) has **none**, so mirrored strokes are silent.
- `ResetAudio` (on brush change): clip i = `m_BrushAudioLayers[i]` or null; total volume 0; **base pitch is forced to 1** (`:934`; the descriptor's `m_BrushAudioBasePitch`, e.g. 1.1-1.2 on Embers, Highlighter, Splatter, VelvetInk, is never read); `maxPitchShift`, `maxVolume`, up and down speed from the descriptor; volume velocity range `(0.5, 10 × m_VolumeVelocityRangeMultiplier)`.
- While painting: `speed = |Δtip| / dt` (decimetres per second). `volumeDesired = clamp01((speed - 0.5) / (10·mult - 0.5))`. `pitchDesired = 1 + clamp01((speed - 10) / (30 - 10)) · maxPitchShift` (pitch range **(10, 30)** from the pointer prefab; this resolves spec VERIFY V12).
- `Update`: `total += clamp(desired - total, -downSpeed·dt, upSpeed·dt)`; pitch eased by the same clamp; per layer `volume_i = clamp01((total - begin_i) / (1 - begin_i) · maxVolume)` with `begin = [0, 1/3, 1/2, 2/3, 5/6]` (only the first 3 exist in the prefab).
- Descriptor value ranges over the 62 distinct audio descriptors: `maxVolume` 0.45-1, up speed 0.5-4, down speed 0.9-4, velocity multiplier 1-2.8, max pitch shift -0.09 to 0.1. The full table is Appendix A.
- `SetAudioClipForPlayback` uses `pencilwriteloop` (4.2 s) with up/down speed 4 when a sketch is replayed (`:960-972`).

#### 1.2.4 Audio-reactive pipeline (what the 28 `AUDIO_REACTIVE` brushes consume)

Sources (`Scripts/AudioCaptureManager.cs`, `SystemAudioMonitor.cs`, `AppAudioMonitor.cs`, `VisualizerScript.cs`):
- **System** (desktop): WASAPI loopback through CSCore. It probes every active render device, attaches when the summed |sample| exceeds `m_AttachToDeviceDataThreshold` (10 in `Main.unity:14522`; check at `SystemAudioMonitor.cs:272`), drops after 15 s of silence (`m_AbandonDeviceTimeoutDuration`), and renormalises so that quiet input still reacts: running peak decays by `0.1^(dt / 2.5 s)` (`:492-495`), gain `min(1/peak, 5)` (`:421-432`; fields `:86-93`, scene values 2.5 s and 5).
- **App** (Android): `AudioListener.GetOutputData`, the app's own output (`AppAudioMonitor.cs:21-27`).
- **File/mic** (`VisualizerScript`): plays files from `Documents/Tilt Brush/Music`, else the microphone; effectively unused (`AudioCaptureManager.Awake` picks System or App only, `:62-68`).
- Toggled by `App.ToggleAudioReactiveBrushesRequest` (`App.cs:398-411`): starts capture, `VisualizerManager.EnableVisuals`, sets the global `AUDIO_REACTIVE` shader keyword only once audio is actually being captured (`VisualizerManager.cs:249-261`). Panels show a status line ("Finding audio sources…", "Listening to Mic'", device name; `AudioVizPopUpWindow.cs`). `StartReset` turns the mode off (`App.cs:1038-1040`).

DSP (`Scripts/VisualizerManager.cs:276-398`; scene values `Main.unity:16837+`): 512 samples per call; FFT (CSCore, 512); 10 octave bands at 31.5, 63, 125, 250, 500, 1k, 2k, 4k, 8k, 16 kHz (bandwidth 2^½), band peak decay **0.999**, normalised-level lerp **0.95**, FFT peak decay **0.8**, FFT scale 2, power curve `(i/512)^0.5 × 20`, waveform lerp 0.7, low-pass 150 Hz, high-pass 2 kHz. Outputs, all global shader values:

| Global | Content |
|---|---|
| `_WaveFormTex` 512×1 | r raw·0.5+0.5, g smoothed, b low-pass, a high-pass |
| `_FFTTex` 256×1 | x mirrored about 128; r FFT×2, g FFT×curve, b peak×curve, a normalised band level (band = i·10/256) |
| `_BeatOutput` | 4 `Reaktor` envelopes: main (sensitivity 1, decay 0.7, dynamic range 1, lower bound -20 dB, falldown 3.5), alt (0.5, 0.4, custom curve, falldown 2), "low-pass" (1, 0.6), "high-pass" (1, 0.8, lower bound -15) |
| `_BeatOutputAccum` | running sum of each envelope × 0.02 (monotonic phase for scrolling) |
| `_AudioVolume` | `clamp01((60 + dB) / 60)` per Reaktor, from RMS `20·log10(rms/0.7071)` |
| `_PeakBandLevels` | peak levels of the first four bands |

Quirks to port or fix: `val4` is computed from `val3` (`:373`); all four Reaktors receive the **same unfiltered** samples (the low/high-pass names are cosmetic, `:331-342`); the four vectors are uploaded **before** being recomputed, so they lag one call (the textures do not, `:347-361`). Reaktor math: `ThirdParty/Reaktion/Reaktor/Reaktor.cs:101-140` and `Injector/SystemAudioInjector.cs`.

Brush consumption (all from `Resources/Brushes/Basic/*/*.shader`): Waveform, ChromaticWave, Plasma, Electricity, Fire, Hypercolor×2, Wireframe, WaveformTube read `_WaveFormTex`; WaveformFFT, Embers, Dots, Toon, Rainbow read `_FFTTex`; most of these plus LightWire, Streamers, Stars, HyperGrid, Disco, NeonPulse, WaveformParticles, SoftHighlighter, VelvetInk, Snow, WigglyGraphite, Comet also read `_BeatOutput`, `_BeatOutputAccum` or `_PeakBandLevels`. `_AudioVolume` is declared in `Shaders/Include/Brush.cginc:50-55` but no brush shader samples it (only the UI visualiser shaders do). The unlit non-audio fallback in each shader animates from `_Time`, so these brushes still move without audio.

#### 1.2.5 Haptics

`InputManager.TriggerHaptics(controller, seconds[, minInterval])` and `TriggerHapticsPulse(controller, count, interval, seconds)` (`Scripts/InputManager.cs:812-835`); pulses are driven from `ControllerInfo.Update` (`Input/ControllerInfo.cs:115-130`); `BuzzAndGlow` combines a pulse train with a glow effect (`Input/BaseControllerBehavior.cs:209-224`, defaults 1.0 s × 5 pulses on tutorial controllers). **52 call sites** outside the input classes, in these families: grab start (`SketchControlsScript.cs:373-386`, duration from the widget or 0.03 s), world grab and reset, panel hover and flip (0.04-0.1 s), brush size detents (`FreePaintTool.cs:110-125`, `StrokeModificationTool.cs:221-223`, interval and up/down durations per tool), eraser/repaint/selection/pin ticks (0.05 s), light gizmo hover (0.02-0.03 s), pin cushion (0.05), brush grid (0.1), widget pin (3 pulses 0.10 / 0.07), clipboard (3 × 0.15 / 0.07), tutorials and promos (4 × 0.15 / 0.1), sketch loaded (4 × 0.15 / 0.1, `App.cs:953-956`), quick-load press (0.05, 0.1). The platform drivers are `OculusControllerInfo`, `SteamControllerInfo`, `GvrControllerInfo` (all irrelevant on visionOS); amplitude and duration scales come from the controller style.

### 1.3 Tutorials and onboarding (deliverable 3)

#### 1.3.1 Upstream flow, step by step

State machine: `IntroTutorialState` (`Scripts/Tutorials/TutorialManager.cs:39-50`), driven each frame from `AppState.Standard` (`App.cs:994`). Values from `Main.unity:9593-9595`: paint register distance **0.1** (about 1 cm), point-hint delay **1 s**, swipe advance **0.3**.

| # | App / tutorial state | Gate to advance | Feedback and visuals | Source |
|---|---|---|---|---|
| 0 | `LoadingBrushesAndLighting`: reload brush and environment catalogs, create the intro sketch, wait for shader warm-up | catalogs loaded and warm-up object inactive | black; then default brush/colour, `AudioManager.Enabled = true`, default environment applied | `App.cs:831-877` |
| 1 | `FadeFromBlack` | 3 s countdown (`m_FadeFromBlackDuration`), held while the platform blocks focus | `ViewpointScript.FadeToScene(1/3)` | `App.cs:878-895,1214-1217`, `Main.unity:9275` |
| 2 | first run: `FirstRunIntro` (else `Intro`, row 8b) | intro sketch fade-in finished (5 s, dissolve 1 to 0, smoothstep) | startup sound plays; paint surface hidden; `IntroState = ActivateBrush` | `App.cs:896-903,1218-1223,1442-1485` |
| 3 | `ActivateBrush` | immediate | brush controller's tutorial hint shown, `BuzzAndGlow` (5 pulses over 1 s), hint sound; wand shown in its inactive "tutorial" material | `TutorialManager.cs:117-121,259-268`, `Tutorials/ControllerTutorialScript.cs:70-84` |
| 4 | `WaitForBrushStrokeStart` | main pointer starts a stroke | | `:123-127` |
| 5 | `WaitForBrushStrokeEnd` | stroke path length ≥ 0.1 units, then the stroke ends | at 0.1: `Sparkle_OneShot` plays and the brush hint hides | `:129-159` |
| 6 | `SwipeToUnlockPanels` then `WaitForSwipe` | summed wand scroll ≥ 0.3 | wand hint shown with a "rotate panels" icon | `:161-173` |
| 7 | `ActivatePanels` then `DelayForPointToPanelHint` then `WaitForPanelInteract` | after 1 s show the hint; skip straight to Done if the user already touched the UI; Done when the user interacts with a panel | panels fade in; arrow line from brush to nearest fixed panel (`HintArrowLineScript`: arrows every 0.5 units, speed 2, scale-in distance 0.5); brush haptics 4 × 0.15 / 0.1; "point at panels" hint object | `:175-219` |
| 8 | Done: `HasPlayedBefore = 1`, request the brush-size promo; after the tutorial the intro sketch fades out (1.5 s) and floating panels revive | | | `:204-219`, `App.cs:979-986` |
| 8b | returning user: `Intro` | intro fade-in finished | `BuzzAndGlow(1, 7, 0.1)` on both controllers, `magic_controller` sound, intro sketchbook panels (`PanelManager.ShowIntroSketchbookPanels`), request the "interact with intro panel" promo; painting disabled until New Sketch or Load (`IntroSketchbookMode`) | `App.cs:904-917,1354-1358`, `GUI/PanelManager.cs:536-540,1580-1589` |

Skip rule: any intro completion sets "has played before"; "if the user chooses to skip the intro, assume they've done the tutorial before" (`App.cs:1423-1424`). The flag is the PlayerPref `Has played before` (`App.cs:76,493`); `Testing.FirstRun` and `Testing.ResetPromos` clear it (`App.cs:509-519`, `PromoManager.cs:136-140`).

After onboarding, upstream teaches through two other systems:

- **Tutorials panel** (`GUI/TutorialPanel.cs:20-135`, `TutorialManager.cs:19-37`): 16 tips, paged with arrows, "n of 16": NextTip, UndoRedo, WorldTransform, WorldTransformReset, Grip, ScaleModel, PinModel, SnapModel, SnapLine, DrawOnGuides, ColorPalette, SwapControllers, Duplicate, PinCushion, ControllerConsole, TossToDismiss. Each tip is a prefab (`Prefabs/Tutorials/Tutorial_*.prefab`) with a 3D-text caption (for example "Use Both Grips on Objects to Scale", "Press and Hold to Change Tools") and an animation script (`TutorialTapScript`, `TutorialScaleScript`, `TutorialTossScript`, `TutorialQuickToolScript`, `TutorialDuplicateScript`, `TutorialSnapScript`, `TutorialHighlightScript`, `TutorialPointScript`) that animates controller models for Vive, Rift, WMR, Quest and Knuckles (`TutorialControllerSwitcherScript`). Tip transition speed 8/s.
- **Promos** (`PromoManager.cs:55-209`, `BasePromo.cs`): 11 `PromoType`s (9 factories at `:114-122`; `TriggerToPin` and `TriggerToUnpin` classes exist but are not registered). At most one runs at a time; each has `OnIdle` (decide whether it is ready), `OnActive` (decide whether to hide or complete), and persists a completion count under `Promo_<name>` (`:171-189`). Promos pause while the user paints, uses UI, grabs or swaps controllers (`:88-99`). They are: BrushSize (shown after 250 units of painting, cancelled by a 1.0 swipe, completed by a 0.3 swipe), ShareSketch, FloatingPanel (grab, then toss, with panel border highlight), Selection (switch to deselect mode), Duplicate, InteractIntroPanel, SaveIcon, Deselection, AdvancedPanels (2 s delay, 4 s read-dismiss timer). Visual helpers: `HintObjectScript` (scale in/out at 6/s, shrinks when the hint faces away, `m_ActiveMinShowAngle = 70°`), `HintArrowLineScript`, a button highlight mesh, panel promo borders.
- `LightGizmoHint` (hover a light gizmo for 3 s, `TutorialManager.cs:270-312`) and the quick-load hint (`:241-248`).
- Controller console (`Input/ControllerConsoleScript.cs`): a text readout behind the brush controller used for hints and audio-capture status.

#### 1.3.2 Plume plan versus today

| Item | Plan (`docs/01-prd.md` §4 and FR-APP-02; `docs/specs/app-model-persistence-spec.md` §7.2, APP-13; `docs/00-content-brief.md` §6) | Today |
|---|---|---|
| Entry | Studio window shows a Welcome card ("Paint with light in your room") with **Start painting** and **Open a sketch**, no gate | `StudioView.swift:48-66`: title and an **Enter** button; one status line "Tap Enter, then pinch your thumb and index finger to paint." (`:72`) |
| Authorisation | request hand tracking and world sensing before opening the space; denied card with Open Settings | ARKit prompt appears when tracking starts (`ARKitTracking.swift:53`); a red text line on denial (`StudioView.swift:85-88`) |
| Steps | 3 in-scene steps: pinch to paint, raise the other hand for the palette, two fists to move the sketch | none |
| Skippable and replay | skippable; re-openable from Help; `onboardingCompletedVersion = 1`, bumping the version re-shows changed steps | none; no preferences store (only `PlumeFoveation` is in `UserDefaults`) |
| Intro music | upstream first-run music at low volume (AUD-08, P1) | none |
| Gaps in the plan | the in-scene tutorial is referred to as "(UI spec)" but `docs/specs/input-ui-tools-spec.md` has no tutorial section: per-step gates, copy, animation, timings and failure handling are unspecified; no contextual hints after onboarding beyond "P1 hints" in `docs/research/04-interaction-ui.md:181` | |

Mapping: upstream steps 3-6 correspond to Plume step 1; steps 6-7 correspond to Plume step 2 (the swipe-to-unlock gesture has no hand-palette equivalent, the palette appears when the hand is raised); Plume's step 3 (two fists) **has no upstream counterpart in the intro**: world grab is taught only by tips 3 to 5 (WorldTransform, WorldTransformReset, Grip). Thresholds that carry over: first-stroke gate of about 1 cm of path, sparkle cue, 1 s settle delay, early-out when the user already did the thing, persist on completion or on skip.

### 1.4 Lifecycle, settings and platform behaviours (deliverable 4)

`N/A` means not applicable on visionOS (reason in section 3). Gap IDs refer to the table in section 2.

| Behaviour | Upstream | Plume status | visionOS note |
|---|---|---|---|
| 14-value `AppState` machine (Error, LoadingBrushesAndLighting, FadeFromBlack, FirstRunIntro, Intro, Loading, QuickLoad, Standard, MemoryExceeded, Saving, Reset, Uploading, AutoProfiling, OfflineRendering) | `App.cs:89-104,752-1018,1181-1300`. `Saving` and `Uploading` are never set (`Uploading` has a handler, `App.cs:972`) | Stub: `AppModel.SpaceState` closed/inTransition/open only (`AppModel.swift:73`); spec `SpaceLifecycle` unbuilt (ENV-50, ENV-51) | replace with the spec's `SpacePhase` |
| Startup: catalogs, shader warm-up, default brush/colour, default environment, fade from black | `App.cs:831-895` | Partial: brush catalog loaded synchronously in `AppModel.init` (`:102-110`); no warm-up, no environment, no fade (ENV-49) | |
| First run versus returning user | `App.cs:493-519,889-917` | Missing (ENV-41, ENV-42) | |
| Autosave, crash restore marker, "Abnormal program termination" card | `App.cs:287,357-378,619-630,1276-1281` | Missing (ENV-52) | spec §4.4; owned by the files analyst |
| `OnApplicationQuit` flush | `App.cs:1827-1833` | Missing | no quit on visionOS; flush on `scenePhase == .background` instead (ENV-52) |
| App focus blocked (Oculus health-and-safety, system menu): updates paused | `App.cs:881,989`, `SystemAudioMonitor.cs:157` | Partial: render loop handles `.paused`/`.invalidated` (`RenderEngine.swift:127-140`); the app does not end live interactions or save (ENV-51) | map to `LayerRenderer.state` |
| Loading sketches with animated playback, hold-to-quick-load, load overlay and progress | `App.cs:918-971,1118-1168,1371-1416` | Missing: `RenderSession.load` is async and instant (`RenderSession.swift:70-78`) (ENV-54) | PRD FR-APP-06 is P1 |
| Reset / new sketch resets brush, colour, mirror, straight edge, environment, panels, audio-reactive mode, custom palette | `App.cs:1027-1116` | Partial: `newCanvas()` clears document and canvas only (`AppModel.swift:136-141`) (ENV-53) | |
| Fade primitives: full-screen fade to colour or scene, ground-plane grid fade | `ViewpointScript.cs:40-60,159-199` | Missing (`envOpacity` fixed at 1, `RenderEngine.swift:356`) (ENV-55) | |
| Loading overlay (logo ring + text; 6 overlay types; 1 s transition) | `OverlayManager.cs:25-37,232-345`, `Main.unity:5948` | Missing (ENV-54, ENV-55) | compositor overlays are Oculus/SteamVR; use an in-scene or window progress |
| User paths: `Documents/Tilt Brush/{Sketches, Snapshots, Exports, Media Library, Autosave}` | `App.cs:1607-1825` | Missing | spec §4.1; files analyst |
| `Tilt Brush.cfg` user config (JSON) | `UserConfig.cs`, `App.cs:1510-1556` | Missing: replaced by a Settings window and `Preferences` (ENV-56) | |
| Command-line arguments (ODS, export, camera path, config overrides) | `Config.cs:364-492` | Partial: Plume has its own launch arguments `-PlumeSketch`, `-PlumeImmersion`, `-PlumeAutoEnter`, `-PlumeBrush`, `-PlumeFoveation` (`StudioView.swift:241-259`) | the rest N/A |
| Quality levels (4 PC levels), dynamic quality, per-level stroke simplification and target control points | `QualityControls.cs`, `QualityLevels.asset` | Missing (ENV-57, ENV-58) | |
| Foveation / GPU level / HMD frame rate | `QualityControls.cs:343-344`, `App.cs:593-596` | Done for foveation (toggle, `PaintLayerConfiguration.swift:23-26`); the rest N/A | system-managed |
| Platform limits (`PlatformConfig`) | `PlatformConfig.cs`, `PlatformConfigPC.asset` | Missing (ENV-59) | |
| Info cards and console text for notices and errors | `OutputWindowScript.cs:99-130,273-300` | Missing (ENV-60) | spec toasts (UIX-24) |
| About, credits (embedded sketch), FAQ, release notes, ToS, privacy | `SketchControlsScript.cs:3688-3793` | Missing (ENV-62) | |
| Tiltasaurus prompt generator | `Tiltasaurus.cs`, `tiltasaurus.json` | Missing (ENV-61) | |
| Accessibility, localization, comfort | none upstream (no localisation, no vignette or snap-turn; `Kino.Vignette` is a capture post-effect only, `Rendering/PostEffectsToggle.cs:34`) | Partial / Missing (ENV-63, ENV-64) | PRD NFR-07, NFR-09, NFR-10 |
| Debug HUD, profiler, auto-profiler | `Debug/*`, `AutoProfiler.cs`, `FrameTimingGUI.cs` | Partial: stats line in the Studio window (`StudioView.swift:68-70`) (ENV-67) | use Instruments |
| HTTP `/load` server (port 40074), `tiltbrush://remix/` protocol, Poly/Drive/Sketchfab identities, YouTube/Twitch chat | `App.cs:81-82,153-161`, `YouTubeLiveChat.cs` | N/A | |
| Oculus entitlement check | `Entitlement/OculusAuth.cs` | N/A | |
| Demo / kiosk mode | `DemoManager.cs` | N/A (optional) | |
| Opening a `.tilt` from outside (CLI, HTTP, protocol) | `App.cs:1303-1342` | Stub: `CFBundleDocumentTypes` declared (`Info.plist`), no `onOpenURL` or document handler anywhere in `App/` (searched `onOpenURL`, `handlesExternalEvents`, `fileImporter`) (ENV-66) | |

---

## 2. Gap table

`Pri`: P0 = expected within the first five minutes of painting; P1 = rest of the core product; P2 = secondary. `Effort`: S under a day, M a few days, L a week or more.

### 2.1 Environments and scene lighting

| ID | Feature / behaviour | Upstream (path:line) | Plume status | What is missing or wrong | Pri | Effort |
|---|---|---|---|---|---|---|
| ENV-01 | Scene lights reach brush shading: two directional lights (main per-pixel with hard shadows when the preset enables them, secondary per-vertex), HDR colour = colour × intensity, scene-space rotation, parented to the environment so they follow the scene pose | `Scripts/SceneScript.cs:150-172`; `Scripts/Environment.cs:24-47`; `Scripts/SceneSettings.cs:491-507` | **Stub** (`RenderEngine.swift:342-343` constants; light 1 never written; `Brush.metal:85-90` half-Lambert; `BrushCatalog.swift:115-120` `hdrColor` unused) | A `LightRig` that writes the preset's lights (colour × intensity, rotation composed with the scene pose, to TB-room space) into `PLFrameUniforms.light0/1` every frame; the per-brush shading itself belongs to the shader analysts | P0 | M |
| ENV-02 | Flat ambient colour from the preset (and custom lights) | `Scenes/Main.unity:27`; `SceneSettings.cs:485,413-415`; `LightsControlScript.cs:123-124` | **Stub** (`RenderEngine.swift:344` constant 0.25 grey; preset `ambientColor` unused) | Wire preset/custom ambient into `ambientColor`; fade with environment transitions | P0 | S |
| ENV-03 | Lighting when no environment is shown: Plume's passthrough preset (fixed key and fill) and the `useEnvironmentLightingInPassthrough` option | none upstream (spec: `docs/specs/renderer-spec.md` §5.3; `docs/00-content-brief.md` §6) | **Missing** (absent; searched `Packages/PlumeRender` for "preset", "LightRig"; the constants at `RenderEngine.swift:342-344` are the de-facto preset) | Design and ship the preset (Standard's two lights are a sound start, see §4), setting, and blend with environment lighting by immersion mode | P0 | S |
| ENV-04 | Fog: exponential only, per-preset colour and density, density ÷ scene scale refreshed every frame; slider range 0 to 0.04 | `Scripts/Environment.cs:57-66`; `SceneSettings.cs:146-162,513-516`; `Scripts/GUI/FogDensitySlider.cs:21` | **Stub** (`fogColor`/`fogParams` in `PlumeShaderTypes.h:122-123`, never written or read; no fog in `Brush.metal`) | CPU side: write fog uniforms with density ÷ scale; shader side: fog in brush and environment shaders | P1 | S |
| ENV-05 | Reflection: preset cubemap and intensity feed Standard-family specular; light edits scale intensity with a log fall-off (0.25) | `SceneSettings.cs:273-289,359-360`; `Environment.cs:76-78`; `Main.unity:9387` | **Missing** (`reflection` slot `PlumeShaderTypes.h:129` unused; no cube loader; sources not imported) | Import the four distinct reflection sources (one EXR, three PNG panoramas), prefilter (spec ENV-08), per-preset intensity, the `UpdateReflectionIntensity` rule | P1 | M |
| ENV-06 | Gradient sky (`LinearGradient`: colour A to B along a direction that follows the scene and the user handle) | `Shaders/LinearGradient.shader:14-60`; `SceneSettings.cs:164-191,659-669` | **Missing** (no sky pass; `colorA/colorB` unused) | Sky pass with two colours and a direction in scene space | P1 | S |
| ENV-07 | Cubemap sky (`Custom/Skybox`: cube × tint × exposure, quaternion rotation) from 4 panoramas Unity converts to cubemaps (`generateCubemap: 2`, max 2048 per face) | `Shaders/Skybox.shader:14-70`; `Environment.cs:68-78`; `Resources/Cubemaps/*.png.meta` | **Missing** (JSON stores only the source PNG path; nothing imported; `Resources/` has only `Brushes`) | Importer converts nightsky, milkyway_PNG (12000×6000), snowysky, gradientblue to ASTC cubes (or samples equirect directly); tint, exposure, rotation | P1 | M |
| ENV-08 | Environment geometry and materials: 11 prefabs over 6 base meshes, baked light as detail albedo ×2, concrete/wood/snow/moon textures | `Resources/EnvironmentPrefabs/*.prefab`; `Environments/**` | **Missing** (absent: nothing in `PlumeRender` loads environment meshes; `project.yml:59` TODO) | `.plumemesh` export, loader, environment shaders (spec ENV-06, ENV-07), asset budget (203 MB source) | P1 | L |
| ENV-09 | High/low LOD switch by head position inside the bounds radius | `SceneSettings.cs:521-545,566-572`; `Scripts/GeometryTags.cs:21-27` | **Missing** | Per-object LOD tag, bounds test with `teleportBoundsHalfWidth` (already in the JSON) | P1 | S |
| ENV-10 | AmbientGrid (White, Blue): two grids blended by scene scale, snapped to a 10-unit grid, near/far fade | `Scripts/AmbientGrid.cs:25-60`; `Shaders/AmbientGrid.shader:14-90`; `Environments/Materials/AmbientGrid.mat` | **Missing** | Port the script and the additive shader | P1 | S |
| ENV-11 | Environment particles: dust bokeh (all but the empty presets), snow ×2, star fields ×6 | `Resources/EnvironmentPrefabs/*.prefab`; `Shaders/ParticleDustBokeh.shader:14-80`; `Environments/Materials/DustMotes.mat` | **Missing** | Stateless GPU particles from the extracted module values in 1.1.4 (spec ENV-09) | P1 | M |
| ENV-12 | Space extras: Moon sphere with 4096×2048 colour and normal maps, emissive Sun, three flare quads placed by `VRFlare` | `Scripts/VRFlare.cs:25-48`; `Space.prefab:23942-23951`; `Environments/Space/Materials/*.mat` | **Missing** | Mesh, two large textures (32 MB source), emissive shader, flare placement | P2 | S |
| ENV-13 | Environment transition: fade to black over 0.5 s, swap assets, fade in over 0.5 s; skip-fade and instant-switch rules; same-environment no-op | `SceneSettings.cs:291-459,597-637`; `Main.unity:9385` | **Missing** (spec: renderer §5.2, spec ENV-10, RND-26) | Transition state machine driving lights, ambient, fog, reflection, sky and `envOpacity` | P1 | M |
| ENV-14 | Environment follows scene pose and scale; fog density ÷ scale; bounds in metres × 10 | `SceneSettings.cs:116-122,159`; `App.cs:225` | **Missing** (no environment objects) | Compose environment transform with the scene pose; assert prefab roots are identity (`SceneSettings.cs:556`) | P1 | S |
| ENV-15 | Environment catalog: 12 selectable presets in manifest order, default Standard, `Hot`/`NoLights`/`Example` not loadable, unknown GUID warns and keeps the current environment | `EnvironmentCatalog.cs:45-62`; `Manifest.asset`; `Save/SaveLoadScript.cs:552-565` | **Partial** (`BrushCatalog.swift:138-145` loads all 15; verified field-equal; no shipping flag or order; no unknown-GUID path) | Mark which presets are user-visible (12), keep the other three loadable for old files, define the unknown-GUID behaviour | P1 | S |
| ENV-16 | Preset fields the importer drops: reverb zone, widget home, controller X-ray height, icon | `Environment.cs:71-75,122,127-129`; `Resources/Environments/Pedestal/Pedestal.asset` (`m_WidgetHome` (0, 9.675, 5)) | **Partial** (`Tools/import_upstream.py:369-388`) | Extend the importer and `EnvironmentPreset` (reverb preset id, widget home, icon path); X-ray height can stay dropped | P1 | S |
| ENV-17 | Environment icons for the picker (14 preset icons, 3 named after the preset) | `Resources/Environments/*/icon.png`; `Scripts/GUI/LightingButton.cs:36-40` | **Missing** (absent: not imported) | Copy to the asset catalog | P1 | S |
| ENV-18 | Environment picker and undoable switch with merge, custom lights/backdrop captured and restored on undo | `Scripts/GUI/LightingPopUpWindow.cs:17-70`; `LightingButton.cs:44-48`; `Commands/SwitchEnvironmentCommand.cs:16-70` | **Stub** (`PaletteAction.pickEnvironment` and `SwitchEnvironmentCommand`, `Commands.swift:294-323`, are logic only: `PaintDocument` owns a `Sketch` and `UndoStack`, `App/Plume/PaintDocument.swift:19-23`, but nothing performs the command and the renderer never reads `metadata.environmentPreset`; the command ignores the `lights` and `environment` metadata) | UI (a World tab or section on the palette, which has none today, plus the ornament grid), wire to the model, capture and restore custom lights/backdrop like upstream | P1 | M |
| ENV-19 | Apply the sketch's environment on load and write it on save: `EnvironmentPreset`, `Lights`, `Environment`; default environment on New Sketch and Reset | `SaveLoadScript.cs:550-565`; `App.cs:843,1096`; `SceneSettings.cs:252-271` | **Partial** (round-trip Done at `SketchMetadata.swift:216-293,328-331,364,409,466,489`; nothing applies it) | Resolve the GUID, start the transition without the "MR flash" (spec ENV-04), reset to Standard on new sketch | P1 | S |
| ENV-20 | Edit the lights: Fill / Main / Secondary lights with HDR picker (log-V, main max 8, secondary max 1), draggable gizmos, undoable `ModifyLightCommand`, reflection update | `Scripts/GUI/LightsPanel.cs:28-440`; `Scripts/Commands/ModifyLightCommand.cs`; `Scripts/Util/ColorPickerUtils.cs:69-73,125-136`; `LightsControlScript.cs:72-136` | **Partial** (metadata model only, `SketchMetadata.swift:216-250`; no apply, edit or command) | Editor UI (spec APP-23), commands, HDR picker mode, change detection against the preset | P1 | M |
| ENV-21 | Edit the backdrop: sky colours A/B, fog colour and density, gradient orientation handle, unlock skybox | `Scripts/GUI/BackdropButton.cs:20-130`; `SkyboxControl.cs:19-130`; `FogDensitySlider.cs`; `Commands/ModifySkyboxCommand.cs`, `ModifyFogCommand.cs`, `UnlockSkyboxCommand.cs` | **Partial** (metadata only, `SketchMetadata.swift:255-293`; searched `ModifyFog`, `ModifySkybox`, `UnlockSkybox`: none) | Editor UI, three commands with merge rules, `EnvironmentChanged` detection | P1 | M |
| ENV-22 | Disco mode easter egg (random light rotation and colour keyframes, beat jump) | `LightsControlScript.cs:36-70,150-208` | **Missing** | Optional; trivial once lights are editable | P2 | S |
| ENV-23 | Environment reverb: six `GvrAudioRoom` shoebox rooms, one per preset | `Resources/EnvironmentAudio/*.prefab`; `SceneSettings.cs:559-562` | **Missing** (no audio) | Map to `AVAudioEnvironmentNode` reverb parameters or a preset; only meaningful in `.full` | P2 | M |
| ENV-24 | Full-immersion backdrop: environment clear colour and sky, not a constant | `SceneSettings.cs:481,361-385` | **Stub** (`RenderSettings.swift:28` and `RenderEngine.swift:422`: constant (0.03, 0.03, 0.06); `docs/device-testing.md`: "a dark void") | Use the preset's sky and clear colour once ENV-06/07 exist; until then at least Standard's clear colour (0.16, 0.16, 0.20) | P1 | S |
| ENV-25 | Per-environment widget home (snap position for media widgets) | `Scripts/WidgetManager.cs:613-616`; `Pedestal.asset` | **Missing** | Only needed with reference images and models (P1 to P2) | P2 | S |

### 2.2 Audio and haptics

| ID | Feature / behaviour | Upstream (path:line) | Plume status | What is missing or wrong | Pri | Effort |
|---|---|---|---|---|---|---|
| ENV-26 | Audio engine: 16-voice one-shot pool, 8 named loops, spatial blend and gain per call, global enable that stops loops and resets pointer audio, user disable flag | `Scripts/AudioManager.cs:37-51,192-301,617-639` | **Missing** (absent: no `AVFoundation`, `AVFAudio`, `PHASE` or `AudioToolbox` import anywhere in `App/` or `Packages/`; `Info.plist` has no audio keys besides the microphone string) | `AudioDirector` (spec §1.11, AUD-01), pool, loops, mute semantics | P0 | M |
| ENV-27 | Audio asset import: 231 clips (118 MB WAV; 193 referenced = 67 MB) to AAC/CAF with a sound-ID manifest; skip the 38 unreferenced | `Assets/Audio/**`, `Resources/BrushAudio/**` | **Missing** (`Resources/` has only `Brushes`; `Tools/import_upstream.py` has no audio step) | Importer + manifest + loop-point check (the clips are loops); budget ≤ 25 MB (spec §1.10) | P0 | M |
| ENV-28 | Brush audio: up to 3 looping layers per brush, tip-speed-driven volume and pitch with up/down easing, per-brush parameters (Appendix A), mirrored pointers silent | `Scripts/PointerScript.cs:269-312,492-505,920-958`; `Brushes/BrushDescriptor.cs:89-98`; `Prefabs/Pointer_Main.prefab:284-288` | **Missing** (`BrushDescriptor.swift:194` has only the `audioReactive` flag; `import_upstream.py:273` does not read `m_BrushAudio*`) | Extend BrushKit and the importer (spec AUD-02), implement the layer curve (spec AUD-03); note the 3-source limit, pitch range (10, 30), base pitch forced to 1 | P0 | M |
| ENV-29 | UI and feedback sound map: about 40 events with levels and rate limits (table in 1.2.2) | `AudioManager.cs:351-574` and call sites | **Missing** | Sound IDs, spatialisation at palette or tool position, rate limits; start with select, hover, undo/redo, grab, save, palette (spec AUD-04); bare hands have no haptics so these carry the feedback | P0 | M |
| ENV-30 | World-grab one-shot and scale-speed loop | `Scripts/SketchControlsScript.cs:2150-2185,2236-2251`; `AudioManager.cs:383-397`; `Main.unity:9450` | **Missing** | Spec AUD-05 uses `abs(d ln(scale)/dt)·k·0.2`; upstream uses `clamp(lerp(…)/3, 0, 0.5)` with absolute scale speed (see §4) | P0 | S |
| ENV-31 | Tool loops and one-shots (eraser, selection, pin, recolor) with fade in/out; selection highlight loop | `Tools/StrokeModificationTool.cs:35-152`; `AudioManager.cs:303-321` | **Missing** (the tools do not exist either) | Port with the tools | P1 | S |
| ENV-32 | Spatialised sources: HRTF, log roll-off 1 to 10 units, Doppler, listener on the head | `Prefabs/AudioOneShot.prefab`, `AudioLoop.prefab`, `ThirdParty/GoogleVR/Scripts/Audio/*` | **Missing** (plan: `AVAudioEnvironmentNode`, spec §1.11, risk V14 double spatialisation) | Environment node, listener pose from the device anchor, measure on device (spec AUD-07) | P1 | M |
| ENV-33 | Session and lifecycle: ambient session, interruption and route changes, mute while capturing | `AudioCaptureManager.cs:114-136`; `AudioManager.cs:37-48` | **Missing** | `AVAudioSession` category `.ambient`, restart on configuration change | P1 | S |
| ENV-34 | Audio settings: sound effects on/off and volume, brush sounds on/off | `Scripts/UserConfig.cs:31` (`DisableAudio`); `AudioManager.cs:37-48` | **Missing** (spec §7.1 "Sound" section, AUD-06) | Settings and mute rule | P0 | S |
| ENV-35 | Intro and first-run music, transition and "magic controller" cues, volume 0 on load | `App.cs:909,1218-1232`; `AudioManager.cs:576-615`; `GUI/NewSketchButton.cs:37` | **Missing** (spec AUD-08, P1) | One-shot startup sound (7.7 s mono) and sketch-loaded cue; do not port the unreferenced 37 MB music files | P2 | S |
| ENV-36 | Audio-reactive pipeline: capture, 512-sample FFT, 10 bands, 4 envelope followers, textures and vectors (1.2.4), `AUDIO_REACTIVE` keyword gating | `Scripts/VisualizerManager.cs:276-398`; `ThirdParty/Reaktion/Reaktor/Reaktor.cs:101-140`; `ThirdParty/Reaktion/Injector/SystemAudioInjector.cs` | **Stub** (uniform slots exist, `PlumeShaderTypes.h:115-118`, none filled: `RenderEngine.swift:338-344`; microphone usage string `Info.plist:59`; **no DSP spec**: renderer-spec §7.5 defers to an "audio spec" that does not exist, and app-model §1.11 covers output only) | Write the DSP spec, then `AudioTextures` plus FFT (Accelerate `vDSP`), the 4 followers, quirks listed in 1.2.4 | P2 | L |
| ENV-37 | Audio capture source and normalisation: system loopback replaced on visionOS; gain normalisation (decay 2.5 s, max ×5), attach/detach thresholds, status text | `Scripts/SystemAudioMonitor.cs:86-93,272,421-432,492-495`; `AudioCaptureManager.cs`; `GUI/AudioVizPopUpWindow.cs` | **Missing** | Microphone tap (or in-app music tap) with permission flow; keep the automatic gain; no system-audio capture on visionOS (VERIFY) | P2 | M |
| ENV-38 | Audio-reactive toggle UX: panel button and pop-up with status, badge on audio-reactive brushes, reset on new sketch | `App.cs:398-411,1038-1040`; `GUI/AudioVizButton.cs`; `GUI/BrushTypeButton.cs:22-49` | **Missing** (catalog flag only: 28 brushes have `audioReactive: true` in `brushes.json`) | Toggle in Studio and palette, permission prompt only on opt-in (PRD FR-PNT-13) | P2 | S |
| ENV-39 | Haptics core: single-pulse and pulse-train API, rate limiting, glow companion | `Scripts/InputManager.cs:812-835`; `Input/ControllerInfo.cs:115-130`; `Input/BaseControllerBehavior.cs:209-224` | **Missing** (absent: searched `haptic`, `GCHaptics`, `CoreHaptics` in `App/`, `Packages/`) | `HapticsRouter` over `GCController`/stylus haptics for Muse and PS VR2 only (hands have none; VERIFY device support, spec FR-INP-02/03) | P1 | M |
| ENV-40 | Haptic event map: about 52 call sites (grab, detents, tool ticks, panels, load complete, tutorials) | listed in 1.2.5 | **Missing** | Port the durations and patterns with each feature | P1 | S |

### 2.3 Tutorials and onboarding

| ID | Feature / behaviour | Upstream (path:line) | Plume status | What is missing or wrong | Pri | Effort |
|---|---|---|---|---|---|---|
| ENV-41 | First-run gate: persistent "has played before" flag, session-cached first-run state, reset flags | `App.cs:76,342,493-519,1423-1424` | **Missing** (spec `onboardingCompletedVersion`, app-model §7.2; code: only `PlumeFoveation` in `UserDefaults`, `PaintLayerConfiguration.swift:23`) | `Preferences` with `onboardingCompletedVersion`, debug reset launch argument | P0 | S |
| ENV-42 | Intro tutorial state machine with gates and early-out (paint 1 cm, settle 1 s, interact) | `Tutorials/TutorialManager.cs:39-50,115-227`; `Main.unity:9593-9595` | **Missing** (`StudioView.swift:72` text only) | Three in-scene steps (pinch to paint, palette, two fists) with gates modelled on upstream thresholds; sparkle and sound cues | P0 | M |
| ENV-43 | Welcome surface and permission flow: Welcome card, start button, authorisation, denied card | Plume-only (spec §7.2, APP-09, APP-13) | **Partial** (prompt on tracking start `ARKitTracking.swift:53`; denied text `StudioView.swift:85-88`; no card, no gate) | Welcome card, explicit authorisation step, Open Settings action | P0 | S |
| ENV-44 | Hint visuals adapted to hands: hint objects that grow and shrink and face-away fade, animated arrow line to the target, controller-model animations | `Tutorials/HintObjectScript.cs`; `HintArrowLineScript.cs`; `ControllerTutorialScript.cs`; `TutorialControllerSwitcherScript.cs` | **Missing** | New hand-specific hint assets (the controller models are not usable); arrow line port is straightforward | P1 | M |
| ENV-45 | Tutorials panel: 16 paged tips with animated demos | `GUI/TutorialPanel.cs:20-135`; `TutorialManager.cs:19-37`; `Prefabs/Tutorials/Tutorial_*.prefab` | **Missing** (spec APP-14 Help window, "replay tutorial" in settings) | Help window with tip pages for hand input; copy and animation are new work | P1 | M |
| ENV-46 | Contextual promos: framework (one at a time, idle/active/hide lifecycle, persisted completion counts, pause rules) and 9 promo classes | `Tutorials/PromoManager.cs:55-209`; `BasePromo.cs`; `*Promo.cs` | **Missing** (PRD lists "P1 hints" only) | Framework M; each promo S, tied to its tool (brush size, share, floating panel, selection, duplicate, save icon, advanced panels) | P1 | L |
| ENV-47 | Intro sketch shown during first run and on start: baked 48-batch prefab (68.9 MB; 25-batch 21.8 MB simple), dissolve parameter, 5 s fade-in and 1.5 s fade-out; source `Support/Sketches/Intro/Intro_Sketch_Full.tilt` (8.3 MB) | `App.cs:232-236,451-472,1442-1485`; `Prefabs/Intro/*.prefab`; `Materials/IntroMaterials/Shaders/*` | **Missing** (and cannot be reused: it is the "powered by Tilt Brush" sketch, and `docs/legal-and-licensing.md:26` forbids the logo) | Author a new intro sketch; dissolve is `colour × (1 - _IntroDissolve)` in 17 intro shaders | P2 | M |
| ENV-48 | Light-gizmo hint and quick-load hint | `TutorialManager.cs:241-248,270-312` | **Missing** | With the lights editor | P2 | S |

### 2.4 Lifecycle, configuration and platform

| ID | Feature / behaviour | Upstream (path:line) | Plume status | What is missing or wrong | Pri | Effort |
|---|---|---|---|---|---|---|
| ENV-49 | Startup sequence: catalogs, shader warm-up gate, default brush/colour/environment, fade from black (3 s), first-run or intro branch | `App.cs:831-917`; `Main.unity:9275` | **Partial** (catalog loaded in `AppModel.init`, `AppModel.swift:102-110`; no warm-up, environment, fade or branch; PSO warm-up is spec RND-28) | `SpaceLifecycle` loading phase, fade, first-run branch | P0 | M |
| ENV-50 | App state machine for sketch operations (Loading, QuickLoad, MemoryExceeded, Reset) | `App.cs:89-104,918-1018,1181-1300` | **Stub** (`AppModel.SpaceState` only, `AppModel.swift:73`) | Space phases and operation states from spec §1.6; dead upstream states (`Saving`, `Uploading`) need not be ported | P0 | M |
| ENV-51 | Immersive-space lifecycle: Crown/paused/invalidated, end the live stroke, flush save, resync after resume | spec §1.6; upstream focus gating `App.cs:881,989` | **Stub** (`RenderEngine.swift:127-140` waits on `.paused`; `RenderSession.swift:130-134` reports `.closed` on exit; the app does nothing else) | `SpaceLifecycle` reducer and wiring (spec APP-05) | P0 | M |
| ENV-52 | Background flush and crash restore: `scenePhase` handler, autosave, restore marker, "abnormal termination" notice | `App.cs:287,357-378,619-630,1276-1281,1827-1833` | **Missing** (absent: searched `scenePhase` in `App/` and `Packages/`) | App-level flush (spec APP-10, §4.4); files analyst owns the autosave ring | P0 | M |
| ENV-53 | Reset / new sketch: default brush, colour, mirror off, straight edge off, default environment, audio-reactive off, custom palette cleared, panels reset | `App.cs:1027-1116` | **Partial** (`AppModel.newCanvas()` clears document and canvas, `AppModel.swift:136-141`) | Extend as the features appear | P1 | S |
| ENV-54 | Sketch load experience: animated playback with quick-load, progress overlay, "Sketch Loaded!" cue and haptic | `App.cs:918-971,1118-1168,1371-1416`; `OverlayManager.cs:25-37` | **Missing** (`RenderSession.load` is async and instant, `RenderSession.swift:70-78`; PRD FR-APP-06 is P1) | Load phase with progress (spec `SpacePhase.loading`), optional playback (renderer-side animation is another analyst's) | P1 | M |
| ENV-55 | Fade primitives: fade to colour or scene, used for start, recenter and environment switch | `Scripts/ViewpointScript.cs:40-60,159-199`; `SketchControlsScript.cs:2055-2075` | **Missing** (`cu.envOpacity` constant 1, `RenderEngine.swift:356`) | Renderer fade parameter and API; honour Reduce Motion (cuts) | P1 | S |
| ENV-56 | Settings and user configuration: handedness, palette side, pressure mode, grip mode, default immersion, sound, saving, help; upstream `UserConfig` JSON | `Scripts/UserConfig.cs:24-469`; `App.cs:1510-1556`; spec §7.1 | **Partial** (painting-hand picker, immersion picker and foveation toggle in Studio, `StudioView.swift:132-136,187-195`; only foveation persists; no settings window; the immersion picker is disabled while the space is open, `:191`) | `Preferences` store, Settings window (spec APP-03, APP-12), live immersion change | P0 | M |
| ENV-57 | Quality ladder and governor: 4 levels (bloom, HDR, FXAA, MSAA, LOD cap, anisotropy, stroke simplification, target control points 100 k / 500 k / 2.5 M / 10 M) and the mobile dynamic controller | `Scripts/QualityControls.cs:136-345`; `QualityLevels.asset` | **Missing** (only foveation, `PaintLayerConfiguration.swift:23-26`; spec PRF-02) | `QualityGovernor` and the per-level table | P1 | M |
| ENV-58 | Load-time auto-simplification: estimate stroke weight, reduce control points to a target with RDP | `QualityControls.cs:384-414`; `Scripts/AppQualitySettingLevels.cs`; `QualityLevels.asset` (28 brush weights, max level 150) | **Missing** (`StrokeGeneration.swift:73-90` has a `simplifierDrop` hook; no simplifier; searched `Rdp`) | Port `RdpStrokeSimplifier` and the weights; overlaps the files/complexity analyst | P1 | M |
| ENV-59 | Platform limits object: hull vertex and knot caps (2500/6000 PC), memory-warning vertex count, quick-load distance per frame (40), snapshot size cap (16000), export switches | `Scripts/PlatformConfig.cs:19-95`; `PlatformConfigPC.asset` | **Missing** | A `PlatformLimits` for visionOS (spec §4.9 budgets, APP-27) | P1 | S |
| ENV-60 | In-scene notifications (info cards, error cards, controller console line) | `Scripts/OutputWindowScript.cs:99-130,273-300`; `InfoCardAnimation.cs`; `Input/ControllerConsoleScript.cs` | **Missing** (spec toasts UIX-24; `AppError` plan §1.9) | Toast surface and `AlertCenter` | P1 | M |
| ENV-61 | Tiltasaurus prompt generator: 255 prompts (Concept 84, Noun 158, Place 13), pop-up, `Tiltasaurus_<word>` filenames | `Scripts/Tiltasaurus.cs:51-135`; `GUI/TiltasaurusPopUpWindow.cs:30-120`; `Save/SaveLoadScript.cs:258-275`; `tiltasaurus.json` | **Missing** (mentioned only in `docs/research/04-interaction-ui.md` and `docs/specs/qa-tooling-release-spec.md`) | The JSON is portable as is; SwiftUI window | P2 | S |
| ENV-62 | About, acknowledgements and credits (credits is an embedded sketch), FAQ, release notes, ToS, privacy | `Scripts/SketchControlsScript.cs:3688-3793`; `Resources/EmbeddedSketches/Credits.tilt` | **Missing** (spec APP-12 acknowledgements) | Apache `NOTICE` screen is P0; the rest is P2 | P0 | S |
| ENV-63 | Accessibility: every in-scene action reachable from SwiftUI with VoiceOver labels, Dynamic Type, Reduce Motion | none upstream | **Partial** (palette logic carries `accessibilityLabel` per control, `Packages/PlumeCore/Tests/PlumeUITests/PaletteTests.swift:203-212`, but nothing renders; `StudioView` uses stock SwiftUI controls with no explicit labels or inputs; no ornament; searched `accessibility` in `App/`: none) | Ornament parity (spec §1.8, APP-08), labels, Dynamic Type, Reduce Motion rules (spec §7.3, NFR-07) | P0 | M |
| ENV-64 | Localization: none upstream (English strings in prefabs and code) | none | **Missing** (no `.xcstrings`; literals in `StudioView.swift`) | String catalogs and lint (spec §7.4, APP-16) | P1 | S |
| ENV-65 | Privacy and metadata hygiene: privacy manifest, only the usage strings the shipped features need, export compliance key | spec §7.5-7.6 | **Wrong** (`Info.plist:59` and `project.yml:92` declare `NSMicrophoneUsageDescription` although spec §7.6 says to remove it until audio-reactive brushes ship; no `PrivacyInfo.xcprivacy` found; entitlements empty) | Remove or gate the microphone string, add the manifest (spec APP-17) | P1 | S |
| ENV-66 | Opening a `.tilt` from outside the app (Files, Share, "Open in") | `App.cs:1303-1342` | **Stub** (`CFBundleDocumentTypes` in `Info.plist`; no handler: searched `onOpenURL`, `handlesExternalEvents`, `fileImporter`) | Document handling that routes to load (files analyst owns the loader) | P0 | S |
| ENV-67 | Debug HUD and profiling hooks (fps, frame time, profile modes) | `Scripts/Debug/ProfilingManager.cs`, `ProfileDisplay.cs`; `FrameTimingGUI.cs` | **Partial** (stats line `StudioView.swift:68-70`; signposts and HUD are spec PRF-01) | Frame-time HUD and signposts | P2 | S |
| ENV-68 | Immersion control (Plume-specific, no upstream equivalent since upstream is always VR): passthrough, portal and environment modes, live switching with a cross-fade, Crown amount, recenter, per-sketch mode | none upstream (spec: app-model §1.7, APP-18, APP-19; renderer §5, RND-25, RND-26, RND-31, RND-32) | **Partial** (`.mixed` and `.full` styles declared, `PlumeApp.swift:17-23`; picker applies only before entering, disabled while the space is open, `StudioView.swift:187-195`; progressive deliberately left out, `PlumeApp.swift:25-27`; no cross-fade, no Crown handling; `ImmersionMode` exists twice with different cases, `Sketch.swift:68-75` and `RenderSettings.swift:7-9`) | Live switch with watchdog and close-and-reopen fallback, portal mode, per-sketch persistence and precedence rules, recenter; the composite side belongs to the renderer analysts | P1 | L |
| ENV-69 | Environment preset data needed for rendering: fog, clear, ambient, sky colours and exposure, lights, reflection intensity, bounds, prefab name | `Scripts/Environment.cs:21-145`; `Resources/Environments/*/*.asset` | **Done** (`environments.json` generated by `Tools/import_upstream.py:329-389`, decoded at `BrushCatalog.swift:84-136`; my 15-preset field-by-field comparison found 0 mismatches; `Packages/PlumeCore/Tests/BrushKitTests/BrushKitTests.swift:46-49` loads it) | nothing for the data itself; see ENV-15, ENV-16 for what it omits | P1 | S |
| ENV-70 | `.tilt` environment metadata round trip: `EnvironmentPreset` GUID (default Standard), `Lights`, `Environment` (gradient, fog, reflection, Open Brush `Skybox`) | `Scripts/Save/SaveLoadScript.cs:550-565`; `LightsControlScript.cs:103-136`; `SceneSettings.cs:671-683` | **Done** (`TiltFormat/SketchMetadata.swift:216-293,328-331,364,409,466,489`, lossless; `SketchModel/Sketch.swift:262` adds the private `Plume.ImmersionMode` key) | none at the format level; applying it is ENV-19 | P1 | S |
| ENV-71 | Foveation: render-quality control that replaces Quest fixed-foveation and GPU level | `Scripts/QualityControls.cs:343-344` | **Done** (`PaintLayerConfiguration.swift:23-26` honours a Studio toggle and `-PlumeFoveation`) | n/a; the quality governor is ENV-57 | P2 | S |

---

## 3. Not applicable on visionOS / out of scope

| Item | Upstream | Reason |
|---|---|---|
| Oculus entitlement check | `Entitlement/OculusAuth.cs` | Oculus Platform SDK |
| Oculus health-and-safety "focus blocked" hold and OVR/SteamVR compositor overlay and fade (`FadeToCompositor`, `PauseRendering`, `OverlayManager.RunInCompositor*` plumbing) | `App.cs:881`, `OverlayManager.cs:232-345`, `VrSdk.cs:863-869` | visionOS has system lifecycle and no compositor overlay API; replace with in-scene fades and window progress (ENV-54, ENV-55) |
| Windows system-audio loopback (WASAPI, CSCore) and device probing | `SystemAudioMonitor.cs:150-440`, `Assets/ThirdParty/CSCore` | no other-app audio capture on visionOS (research/04 row); only the gain normalisation survives (ENV-37) |
| Android in-app audio tap path | `AppAudioMonitor.cs`, `AudioCaptureManager.cs:62-68` | replaced by a tap on Plume's own audio engine if wanted |
| Google VR audio (`GvrAudioSource`, `GvrAudioRoom`, listener) | `Assets/ThirdParty/GoogleVR` | replaced by `AVAudioEngine` environment node (spec §1.11) |
| Unity `AudioMixer` groups (Master, Mute) | `Assets/Audio/AudioMixer.mixer` | no equivalent needed |
| In-app music player ("Temp 1/2") | `AudioManager.cs:67,591-615`, `GUI/MusicButton.cs` | the clips are missing from the repo; the buttons are inert upstream |
| Unreferenced audio, `Intro.prefab` environment, `MirrorBall.obj`, `DiscoMoon.mat`, 3 unused cubemaps | listed in 1.2.2 and 1.1.4 | dead assets |
| Controller models, controller-specific tutorial animations (Vive, Rift, WMR, Quest, Knuckles), controller X-ray visuals, `ControllerConsoleScript` | `TutorialControllerSwitcherScript.cs`, `BaseControllerBehavior.cs:128-134` | hands and the system composite hands; hint visuals must be redesigned (ENV-44) |
| Teleport bounds and chaperone (room extents, ground-plane overlay for room bounds, `DynamicBounds`) | `SceneSettings.cs:116-122`, `ViewpointScript.cs:67-73`, `DynamicBounds.cs` | no teleport in mixed reality; `teleportBoundsHalfWidth` is kept only as the LOD radius (ENV-09) |
| Fixed foveation level and GPU clock level, HMD frame-rate query, mobile dynamic quality | `QualityControls.cs:343-344`, `AppQualitySettingLevels.cs` mobile fields | the system owns them; Plume's foveation toggle is done |
| Quest `PlatformConfigMobile`, `SpoofMobileHardware`, Android file moves and `/sdcard` paths, APK support-file copy | `PlatformConfigMobile.asset`, `Debug/SpoofMobileHardware.cs`, `App.cs:1657-1678,1931-1985` | other platforms |
| Command-line ODS, offline camera-path render, `--export`, batch mode, `FakeCommandLineArgsInEditor` | `Config.cs:364-492`, `App.cs:632-666` | out of scope (Plume has the `plume-render` CLI and launch arguments) |
| HTTP `/load` server, `tiltbrush://remix/` handler | `App.cs:81-82,540-578,1344-1348` | replaced by Files, Share and "Open in" (ENV-66) |
| Poly, Google Drive, Sketchfab identities and sync, YouTube Live and Twitch chat widgets | `App.cs:153-161,242-244`, `YouTubeLiveChat.cs`, `TwitchChat.cs` | shut down or non-goals (PRD §2) |
| Demo / kiosk mode and demo GUI | `DemoManager.cs`, `DemoManagerGui.cs` | not a visionOS use case (optional later) |
| Profiling and QA harness: `ProfilingManager`, `AutoProfiler`, `Statistics`, `TestingPanel`, `ProfileAnalyzer` | `Debug/*`, `GUI/TestingPanel.cs` | Instruments, XCTest and the Plume QA spec replace them |
| Intro sketchbook mode (painting disabled until New Sketch) | `App.cs:1020-1025,1354-1358` | replaced by the Welcome card and Studio window |
| `AppState.Saving`, `AppState.Uploading` | `App.cs:99,972` | never set upstream |
| Steam bindings, `steam_appid.txt`, `Secrets.asset` API keys | repo root, `Assets/Secrets.asset` | other platforms and credentials |

---

## 4. Implementation notes

### 4.1 Lighting and environment

- **Light directions.** Unity directional lights shine along `rotation × +Z`. Use the negation for Plume's "surface to light" uniform. Check values are in 1.1.4 (Standard main light (0, -0.866, 0.5), 60° elevation). They are expressed in scene space and the lights are children of the environment, so multiply by the scene pose (spec §7.2 already says so).
- **HDR.** Light colour × intensity can exceed 1 (Blue main (1.55, 1.41, 1.77)); keep `rgba16Float` all the way to the light uniform. The editor's HDR range is log2 V from -3 up to log2(8 + 2^-3) for the main light and log2(1 + 2^-3) for the secondary (`ColorPickerUtils.cs:69-73,121-136`).
- **Ambient** is flat (AmbientMode 3). No spherical harmonics.
- **Reflection intensity rule**: `if max(v0, v1) < 0.25: intensity = ln(1 + max(v0, v1) / 0.25) × presetIntensity`, else `presetIntensity`, where `v` is the HSV value of each light's HDR colour (`SceneSettings.cs:273-289`). It runs only after the user edits a light, not on preset switch.
- **Fog**: Unity exponential fog is `factor = e^(-density × z)` with z the eye-space depth in scene units; density is divided by the scene scale on the CPU. `m_FogStartDistance/EndDistance` are meaningless (mode is fixed). `Fog enabled` is true for all but Example, and density 0 means no fog (Black, White, Hot, NoLights, Space).
- **Skybox**: cubemap tint and exposure matter only for cubemap skies; gradient skies use colours A/B only (`LinearGradient.shader` has no tint). A preset with both (Blue, NightSky) starts in cubemap mode; the gradient appears after "unlock skybox". `InGradient` is true when the preset has no cubemap (`SceneSettings.cs:619-620`). A cubemap sky rotates with the scene (`_SkyboxRotation` is set from the scene rotation every frame, `SketchControlsScript.cs:2275-2281`); the gradient direction follows the scene pose too (`SkyboxControl.cs:31-36`).
- **Source panoramas** are 2:1 images (4000×2000, 12000×6000, 2048×1024); the `.meta` files set `generateCubemap: 2` and `textureShape: 2` (a cube), which I read as Unity's cylindrical/panorama-to-cubemap option, at up to 2048 per face (I could not run the Unity importer, so check one converted face against the Editor before relying on the projection). `milkyway_PNG.png` is 21 MB; downsample at import.
- **Reflection sources** are one 2048×1024 equirect EXR (`threelight_reflection.exr`, 105 KB, used by 7 of the 15 presets) and three PNG panoramas (`milkyway_reflection.png` 4000×2000, `gradientblue.png`, `nightsky.png`). Unity imports the EXR at 256 per face (`generateCubemap: 6`, `maxTextureSize: 256`) and the PNGs as cylindrical panoramas (`generateCubemap: 2`).
- **Environment prefab units** are scene decimetres (Pedestal top 9.675 = 96.75 cm; dust emitters at y 15 = 1.5 m; the stage is a 3×0.05×3 scaled slab at y -0.25; floor background y -0.5, foreground -0.25). Prefab roots must be identity (`SceneSettings.cs:556`). `TeleportBoundsHalfWidth` is metres.
- **Shared meshes**: Standard, NightSky, DressForm and Pedestal environment FBXs are all 278,624 bytes (the same mesh, different materials); DressForm's spikes and prop stage borrow Pedestal and Standard sub-meshes by index (`#4300010`, `#4300018`); the Standard prefab's stage uses a *mobile* material.
- **Baked light**: `*_LightBake_PNG.png` 2048² is a *detail albedo* with `_DETAIL_MULX2`, i.e. multiply by 2 (matches renderer-spec `2·lightmap(uv1)`). Do not use Unity lightmap code paths.
- **Dust particle values** (all presets): box (60, 60, 45) centred y 15, 15/s, lifetime 15 s, max 1000, start speed 0 (DressForm 0.05), size 0.1 (Standard, NightSky, DressForm, Pedestal), 0.2 (AmbientDust) or 0.15 (Dim), colour 0.35 / 0.49 (DressForm) / 0.42 / 0.29, size curve 0, 1 at 9 %, 1 at 90 %, 0, prewarm, renderer max size 0.5, bokeh distance 20, additive, tint 0.30. Dust is **high-LOD only**.
- **Preset order** in the picker is the manifest order in 1.1.4. Spec says "15 presets"; the product set is 12.

### 4.2 Audio

- **Random picks**: reproduce intent, not the bug: pick any of the 3 undo/redo clips; upstream's exclusive upper bound meant only 2 played.
- **Brush audio**: only 3 `AudioSource`s exist on `Pointer_Main`, so layer begins are `[0, 1/3, 1/2]`; the spec's 5-entry table is harmless but only 3 layers can occur. Descriptor `m_BrushAudioBasePitch` is ignored upstream (forced 1). `m_ButtonAudio` is null everywhere, so drop that spec row. Pitch is `AudioSource.pitch` (playback rate), so `AVAudioUnitVarispeed.rate` is the match. Mirrored pointers are silent upstream; spec says the same (off by default).
- **World-grab loop**: upstream drives volume from `|Δscale|/Δt` (scale per second, unitless), smoothed by `lerp(prev, now, 50·dt)` (clamped to 1), divided by `m_WorldGrabLoopAttenuation = 3`, clamped to `m_WorldGrabLoopMaxVolume = 0.5` (scene value; the C# default 0.2 is overridden at `Main.unity:9450`). Spec §1.11 says `clamp01(|d ln(scale)/dt|·k)·0.2`; update it. The loop starts at volume 0 on the controllers' midpoint.
- **Gain**: `gainDb` is a decibel boost (0 to 24 allowed, typical +5 to +20 for UI) applied on top of volume; model it as an `AVAudioUnitEQ` global gain or pre-scale the asset. Many UI clips are quiet and rely on +12 to +20 dB.
- **Rate limits** worth keeping: panel activate 0.25 s, widget show/hide 0.1 s, world grab 0.2 s, hint 0.25 s, pane move 0.05 s.
- **Audio-reactive**: the DSP constants and quirks are in 1.2.4. FFT size 512 at the capture sample rate; band index → frequency uses `f / sampleRate × 2 × 512`. The `_BeatOutputAccum` ×0.02 scaling is already assumed by the spec. Keep `AUDIO_REACTIVE` as a function constant and warm both variants (spec §7.5). The 38 unreferenced clips and `Music/` (37 MB) must not enter the bundle; the 126 brush clips are 58.6 MB as WAV, so plan AAC at about 64-96 kbps mono for the 83 mono clips and stereo to mono for the rest (budget: spec §1.10, 25 MB).
- **Microphone**: Plume's spec says the microphone string should be removed until audio-reactive brushes ship (§7.6), but `Info.plist:59` still has it (ENV-65).

### 4.3 Tutorials and lifecycle

- **Thresholds in decimetres**: paint gate 0.1 (1 cm), brush-size promo shows after 250 units (25 m) of painting. Swipe 0.3 and promo swipe 0.3/1.0 are input-scroll units, not distances.
- **Early-out matters**: the point-at-panel hint is skipped if the user already used the UI (`TutorialManager.cs:181-191`); promos pause during any interaction (`PromoManager.cs:88-99`). Copy that restraint.
- **Timers**: fade from black 3 s; intro sketch fade-in 5 s and fade-out 1.5 s (mobile 3 s and 2 s); environment fade 0.5 s each way; info-card and tip transitions use speed factors of 6 to 8 per second.
- **App-state timing detail worth matching**: `LoadingBrushesAndLighting` finishes only when brush and environment catalogs are loaded **and** the shader warm-up object is inactive (`App.cs:832-834`); Plume's equivalent is the PSO warm-up (spec RND-28) plus environment residency.
- **`ImmersionMode` naming**: PlumeCore has `ImmersionMode {passthrough, blended, environment}` (`Sketch.swift:68-75`) and PlumeRender has `ImmersionMode {mixed, full, progressive}` (`RenderSettings.swift:7-9`). They map one to one, but the shared name will bite in code that imports both.
- **Config mapping** (upstream `UserConfig` to Plume): `Flags.DisableAudio` to sound toggle; `DisableAutosave` to "save automatically"; `UnlockScale` to a scale-limit option (hard bounds radius 250 m, ×10 when set); `ShowDangerousBrushes` to the experimental-brush decision (PRD Q5); `Snapshot*`, `Fov`, `PostEffectsOnCapture`, `ShowWatermark` to snapshot settings; `User.Author` to the `Authors` metadata; `ShowHeadset`, `ShowControllers`, `Video`, `Demo`, `Export.Fbx*`, `Sharing`, `YouTube`, `Profiling`, `Testing` have no visionOS meaning.
- **PlatformConfig PC values** to seed `PlatformLimits`: hull inputs 2500, hull knots 6000, quick-load 40 units per frame, snapshot cap 16000, memory-warning count unlimited on PC (Mobile: 400 / 900 / 4 / 4096 / 1,000,000).
- **Quality level 2** is the PC default (`QualityControls.cs:136-145`): bloom Full, HDR, FXAA, MSAA 1 in the asset (the `m_msaaLevel` field at `Main.unity:9353` is 1), target 2.5 M control points, hard shadows to 30 units.

### 4.4 Plume files that would change

- `Tools/import_upstream.py`: environment fields (reverb, widget home, icon), cubemap and icon conversion, audio manifest and clip conversion, brush audio parameters (`m_BrushAudio*`), `tiltasaurus.json` copy.
- `Packages/PlumeCore/Sources/BrushKit/BrushCatalog.swift` and `BrushDescriptor.swift`: `EnvironmentPreset` extensions (shipping flag, order), `BrushAudio` fields.
- `Packages/PlumeCore/Sources/SketchModel/Commands.swift`: capture and restore custom lights and backdrop in `SwitchEnvironmentCommand`; add `ModifyLight`, `ModifyFog`, `ModifySkybox`, `UnlockSkybox`.
- `Packages/PlumeRender/Sources/PlumeRender`: new `Environment/` (LightRig, sky, meshes, particles, transitions) and `Audio/AudioTextures`; `Core/RenderEngine.swift:338-356,422`; `Core/RenderSettings.swift:28`; `Shaders/Brush.metal:85-90`.
- `App/Plume`: `AppModel.swift` (preferences, lifecycle, onboarding state, environment), new Settings, Welcome and Help scenes, `PlumeApp.swift` scene wiring, new `Audio/` and `Haptics/` folders, `Info.plist` and `project.yml` (microphone string, privacy manifest, resources).
- New PlumeCore module for DSP-free pure logic: `SpaceLifecycle`, tutorial gating, brush-audio curve (testable on the Mac).

---

## 5. Open questions

1. **Which environments ship?** Upstream's picker has 12; `environments.json` and the PRD say 15. `Hot`, `NoLights` and `Example` were never user-selectable. Keep all 15 loadable for old files, but show 12?
2. **Environments in passthrough.** Environment meshes (stage, pedestal, dress form) only make sense in `.full` or `.progressive`. Should any prop (pedestal, dress form) be offered as a placed object in passthrough?
3. **Brush audio budget.** 126 clips at 58.6 MB of WAV against a 25 MB sound budget. Ship all (AAC mono) or a curated set (for example one layer for hull and tube families)?
4. **Audio-reactive on visionOS.** Microphone only, or also an in-app music player? Should the microphone permission string stay in `Info.plist` now (it contradicts spec §7.6)? Is "audio-reactive" a P2 opt-in (PRD FR-PNT-13) or should the 28 brushes at least animate with a synthetic beat when audio is off?
5. **Haptics.** Hands have none. Confirm Muse and PS VR2 haptics are the only target, and that sound substitutes everywhere else (the spec says so).
6. **Onboarding.** Step 3 (two fists) is new relative to upstream. Is onboarding mandatory on first launch or purely skippable? Who writes copy and animation (content brief says Design plus Eng)? Do we want contextual promos (P1 "hints") and a Tips window, or only the Help window?
7. **Intro sketch and music.** Upstream's intro sketch is the "powered by Tilt Brush" sketch and cannot be reused (logo); commission a new one? Reuse the startup sound (Apache-2.0)?
8. **Tiltasaurus, Disco mode and Credits.** Keep any of these as playful extras, or drop? Credits upstream is a painted sketch.
9. **Comfort.** Upstream has no vignette, snap turn or comfort setting; its only comfort device is the fade on world reset and the grid on two-hand grab. Is anything extra wanted beyond "recenter always available" (NFR-09)?
10. **Launch locales and accessibility bar.** English only at M3 (spec); which VoiceOver and Dynamic Type level is the release gate?
11. **Open-in-environment default.** When a Tilt Brush sketch names an environment, do we open in `.full` by default (spec §1.7 says yes when the preference is on)?

---

## Appendix A: brush audio parameters (62 distinct descriptors with audio, from `Resources/**/*.asset`)

Columns: layer count, clip stems (`Resources/BrushAudio/<stem>.wav`), `m_BrushAudioBasePitch` (**ignored upstream**, forced to 1), `m_BrushAudioMaxPitchShift`, `m_BrushAudioMaxVolume`, `m_BrushVolumeUpSpeed`, `m_BrushVolumeDownSpeed`, `m_VolumeVelocityRangeMultiplier`, audio-reactive flag. Single-sided and double-sided variants share values. `(X)` marks experimental descriptors.

| Brush | Layers | Clips | Base pitch | Max pitch shift | Max volume | Up speed | Down speed | Velocity mult | Audio reactive |
|---|---|---|---|---|---|---|---|---|---|
| 3D Printing Brush | 2 | wire_0, wire_1 | 1 | 0.03 | 0.45 | 0.7 | 1.8 | 2 |  |
| Bubbles | 3 | bubbles_0, bubbles_1, bubbles_2 | 1 | 0.05 | 0.9 | 0.9 | 0.7 | 2 |  |
| CelVinyl | 2 | celvinyl_0, celvinyl_1 | 1 | 0.03 | 0.5 | 1 | 2 | 2 |  |
| ChromaticWave | 3 | chromaticwave_0, chromaticwave_1, chromaticwave_2 | 1 | 0 | 0.95 | 0.8 | 1.2 | 2 | yes |
| CoarseBristles | 2 | coarsebristles_0, coarsebristles_1 | 1 | -0.09 | 0.6 | 0.7 | 2 | 1 |  |
| Comet | 3 | comet_0, comet_1, comet_2 | 1 | -0.09 | 1 | 0.9 | 1.6 | 1.8 | yes |
| ConcaveHull | 3 | mattehull_0, mattehull_1, mattehull_2 | 1 | 0 | 1 | 1.7 | 1.5 | 1.5 |  |
| DanceFloor | 3 | hypergrid_0, hypergrid_1, hypergrid_2 | 1 | 0 | 1 | 4 | 4 | 1 | yes |
| DiamondHull | 3 | diamondhull_0, diamondhull_1, diamondhull_2 | 1 | 0 | 0.95 | 1.4 | 1.2 | 2 |  |
| Disco | 3 | disco_0, disco_1, disco_2 | 1 | 0.01 | 1 | 1 | 2 | 2 | yes |
| DotMarker | 3 | dots_0, dots_1, dots_2 | 1 | 0 | 1 | 4 | 4 | 1 |  |
| Dots | 3 | dots_0, dots_1, dots_2 | 1 | 0 | 1 | 0.85 | 1.5 | 1.5 | yes |
| DoubleTaperedFlat | 2 | doubletaperedflat_0, doubletaperedflat_1 | 1 | 0.03 | 0.9 | 0.9 | 3 | 2 |  |
| DoubleTaperedMarker | 2 | doubletaperedmarker_0, doubletaperedmarker_1 | 1 | 0.04 | 0.8 | 0.7 | 3 | 2 |  |
| DuctTape | 2 | ducttape_0, ducttape_1 | 1 | 0.05 | 0.85 | 0.9 | 2 | 2 |  |
| Electricity | 3 | electricity_0, electricity_1, electricity_2 | 1 | 0 | 1 | 0.9 | 1.5 | 1.5 | yes |
| Embers | 3 | embers_0, embers_1, embers_2 | 1.1 | -0.03 | 0.8 | 2 | 1.4 | 2 | yes |
| FacetedTube | 2 | flat_0, flat_1 | 1 | 0 | 1 | 4 | 4 | 1 |  |
| Felt | 2 | marker_0, marker_1 | 1 | 0 | 1 | 4 | 4 | 1 |  |
| Fire | 3 | fire_0, fire_1, fire_2 | 1 | 0.05 | 0.9 | 0.6 | 1.5 | 2 | yes |
| Fire2 (X) | 3 | fire_0, fire_1, fire_2 | 1 | 0.05 | 0.9 | 0.6 | 0.9 | 2 | yes |
| Flat | 2 | flat_0, flat_1 | 1 | 0.04 | 0.7 | 0.8 | 3 | 2 |  |
| FlatDeprecated | 2 | flat_0, flat_1 | 1 | 0.04 | 0.7 | 0.8 | 1.5 | 2 |  |
| Guts (X) | 3 | wetpaint_0, wetpaint_1, wetpaint_2 | 1 | -0.07 | 0.8 | 0.5 | 1.5 | 2.4 |  |
| Highlighter | 3 | highlighter_0, highlighter_1, highlighter_2 | 1.2 | 0.03 | 0.8 | 0.5 | 3 | 2 |  |
| Hypercolor | 3 | hypercolor_0, hypercolor_1, hypercolor_2 | 1 | 0 | 0.95 | 0.85 | 1.8 | 1.5 | yes |
| HyperGrid | 3 | hypergrid_0, hypergrid_1, hypergrid_2 | 1 | 0 | 1 | 0.9 | 1.7 | 1.7 | yes |
| Icing | 2 | icing_0, icing_1 | 1 | 0.06 | 0.7 | 1 | 3 | 2 |  |
| Ink | 2 | ink_0, ink_1 | 1 | 0.05 | 0.8 | 0.5 | 2 | 2 |  |
| Light | 3 | light_0, light_1, light_2 | 1 | 0 | 1 | 0.5 | 1.6 | 1 | yes |
| LightWire | 3 | lightwire_0, lightwire_1, lightwire_2 | 1 | 0 | 1 | 0.9 | 1.6 | 1.2 | yes |
| Lofted | 2 | lofted_0, lofted_1 | 1 | 0.02 | 0.7 | 1 | 3 | 2 |  |
| Marker | 2 | marker_0, marker_1 | 1 | 0.05 | 0.9 | 0.5 | 2 | 2 |  |
| MatteHull | 3 | mattehull_0, mattehull_1, mattehull_2 | 1 | 0 | 1 | 1.7 | 1.5 | 1.5 |  |
| Muscle (X) | 3 | wetpaint_0, wetpaint_1, wetpaint_2 | 1 | -0.07 | 0.8 | 0.5 | 1.5 | 2.4 |  |
| NeonPulse | 3 | neonpulse_0, neonpulse_1, neonpulse_2 | 1 | 0 | 1 | 1.4 | 1.2 | 1.7 | yes |
| OilPaint | 2 | oilpaint_0, oilpaint_1 | 1 | 0.03 | 1 | 0.5 | 1.4 | 2.5 |  |
| Paper | 3 | paper_0, paper_1, paper_2 | 1 | 0.04 | 0.85 | 1 | 3 | 2 |  |
| Petal | 2 | petal_0, petal_1 | 1 | 0 | 1 | 1.2 | 1.4 | 1.7 |  |
| Rainbow | 3 | rainbow_0, rainbow_1, rainbow_2 | 1 | 0.0025 | 0.95 | 0.6 | 1.5 | 2 | yes |
| ShinyHull | 3 | shinyhull_0, shinyhull_1, shinyhull_2 | 1 | 0 | 1 | 1.2 | 1.5 | 1.5 |  |
| Smoke | 3 | smoke_0, smoke_1, smoke_2 | 1 | 0.05 | 1 | 0.5 | 1.4 | 2.5 |  |
| SmoothHull (X) | 3 | shinyhull_0, shinyhull_1, shinyhull_2 | 1 | 0 | 1 | 1.2 | 1.2 | 1.5 |  |
| Snow | 3 | snow_0, snow_1, snow_2 | 1 | 0 | 0.9 | 0.7 | 1 | 2 | yes |
| SoftHighlighter | 2 | softhighlighter_0, softhighlighter_1 | 1 | 0.1 | 0.75 | 1 | 2 | 2 | yes |
| Spikes | 2 | spikes_0, spikes_1 | 1 | 0.03 | 0.7 | 0.9 | 2 | 1.5 |  |
| Splatter | 3 | splatter_0, splatter_1, splatter_2 | 1.2 | -0.05 | 0.9 | 0.8 | 1.5 | 2 |  |
| Stars | 3 | stars_0, stars_1, stars_2 | 1 | 0 | 0.8 | 0.9 | 1 | 1.7 | yes |
| Streamers | 3 | streamers_0, streamers_1, streamers_2 | 1 | 0 | 1 | 1 | 1.2 | 2 | yes |
| TaperedFlat | 2 | taperedflat_1, taperedflat_0 | 1 | 0.03 | 0.8 | 0.7 | 1.8 | 2.4 |  |
| TaperedHighlighter | 3 | highlighter_0, highlighter_1, highlighter_2 | 1 | 0 | 1 | 4 | 4 | 1 |  |
| TaperedMarker | 2 | taperedmarker_0, taperedmarker_1 | 1 | 0.02 | 0.8 | 0.6 | 2 | 2 |  |
| TaperedMarker_Flat | 2 | taperedmarker_0, taperedmarker_1 | 1 | 0.02 | 0.8 | 0.6 | 2 | 2 |  |
| ThickPaint | 3 | thickpaint_0, thickpaint_1, thickpaint_2 | 1 | -0.07 | 0.9 | 0.85 | 1.8 | 2.8 |  |
| Toon | 2 | toon_0, toon_1 | 1 | 0.04 | 0.65 | 2 | 4 | 1.5 | yes |
| UnlitHull | 3 | unlithull_0, unlithull_1, unlithull_2 | 1 | 0 | 1 | 1.3 | 1.4 | 1 |  |
| VelvetInk | 3 | velvetink_0, velvetink_1, velvetink_2 | 1.2 | 0.03 | 1 | 0.9 | 2 | 2 | yes |
| Waveform | 3 | waveform_0, waveform_1, waveform_2 | 1 | 0 | 1 | 1.2 | 1.8 | 1.5 | yes |
| WetPaint | 3 | wetpaint_0, wetpaint_1, wetpaint_2 | 1 | -0.07 | 0.8 | 0.5 | 1.9 | 2.4 |  |
| WigglyGraphite (double-sided) | 3 | wigglygraphite_0, wigglygraphite_1, wigglygraphite_2 | 1 | 0 | 0.85 | 0.8 | 2 | 2 | yes |
| WigglyGraphite (single-sided) | 3 | wigglygraphite_0, wigglygraphite_1, wigglygraphite_2 | 1 | 0 | 0.85 | 0.8 | 2 | 2 |  |
| Wire | 2 | wire_0, wire_1 | 1 | 0.03 | 0.45 | 0.7 | 1.8 | 2 |  |

Brushes without audio layers (63 descriptors): Leaves, Plasma, Taffy, TubeToonInverted, Wireframe, WaveformFFT, WaveformParticles, WaveformTube, the three Blocks and four Poly/Environment materials, and most experimental brushes.
