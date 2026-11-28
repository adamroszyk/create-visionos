# Plume versus Tilt Brush: gap analysis

Generated 2026-10-10 from nine independent analyses of the upstream repo (`googlevr/tilt-brush` at `c5fb867`, cloned to `../TiltBrush`) against this repo. Every claim in the area reports cites upstream `path:line` and Plume `path:line`.

**654 features compared. 113 now match upstream (67 of them fixed since the analysis); 541 do not**: 396 missing, 107 partial, 34 stubs (logic exists, nothing uses it), 4 implemented incorrectly. By priority: **177 P0** (expected in the first five minutes), 332 P1, 145 P2. Rough effort to close everything that is open: P0 about 260 engineer-days, all priorities about 1286 (weights S=0.5, M=3, L=8 days; an order of magnitude, not a plan).

Files: [`all-gaps.md`](all-gaps.md) (every row, grouped by workstream), [`all-gaps.csv`](all-gaps.csv) (same, for tracking), and one report per area:

- [Brush materials & sprites](01a-brush-materials-sprites.md)
- [Rendering pipeline & post-fx](01b-rendering-pipeline-postfx.md)
- [Brush geometry & pointer](02-brush-geometry-pointer.md)
- [GUI framework & hand menu](03-gui-framework-wand.md)
- [Colour picker, brushes & tools panels](04-panels-color-brush-tools.md)
- [Other panels, sketchbook & settings](05-panels-system-media-settings.md)
- [Tools, input & controls](06-tools-input-controls.md)
- [Widgets, stencils, mirror, media & camera](07-widgets-guides-media-camera.md)
- [Save, load, export & share](08-save-load-export-share.md)
- [Environments, audio, onboarding & platform](09-environments-audio-tutorials-platform.md)

## 1. By area

| Area | Rows | P0 | P1 | P2 | Missing | Partial | Stub | Wrong | Done |
|---|---|---|---|---|---|---|---|---|---|
| [Brush materials & sprites](01a-brush-materials-sprites.md) | 41 | 10 | 23 | 8 | 5 | 1 | 0 | 0 | 35 |
| [Rendering pipeline & post-fx](01b-rendering-pipeline-postfx.md) | 51 | 14 | 28 | 9 | 26 | 14 | 1 | 0 | 10 |
| [Brush geometry & pointer](02-brush-geometry-pointer.md) | 80 | 23 | 35 | 22 | 32 | 15 | 0 | 0 | 33 |
| [GUI framework & hand menu](03-gui-framework-wand.md) | 54 | 22 | 22 | 10 | 35 | 5 | 13 | 0 | 1 |
| [Colour picker, brushes & tools panels](04-panels-color-brush-tools.md) | 58 | 25 | 28 | 5 | 33 | 14 | 0 | 3 | 8 |
| [Other panels, sketchbook & settings](05-panels-system-media-settings.md) | 84 | 19 | 44 | 21 | 69 | 9 | 5 | 0 | 1 |
| [Tools, input & controls](06-tools-input-controls.md) | 58 | 15 | 32 | 11 | 37 | 11 | 3 | 0 | 7 |
| [Widgets, stencils, mirror, media & camera](07-widgets-guides-media-camera.md) | 85 | 5 | 52 | 28 | 67 | 11 | 4 | 0 | 3 |
| [Save, load, export & share](08-save-load-export-share.md) | 72 | 24 | 30 | 18 | 47 | 13 | 1 | 1 | 10 |
| [Environments, audio, onboarding & platform](09-environments-audio-tutorials-platform.md) | 71 | 20 | 38 | 13 | 45 | 14 | 7 | 0 | 5 |

### Fixed since the analysis

Implementation work so far closed **67** rows and partly closed **22** (see [`progress.json`](progress.json): wave 1 = brush materials and textures, picker, size model, stroke recording; wave 2 = size ring and preview, particles, HDR glow, bloom, editable loaded sketches; wave 3 = every brush shader: Standard/Diffuse lighting, normal maps, ribbons, audio visualizers, Toon and the other bespoke shaders, the 51 experimental brushes and their geometry). Fixed rows are marked in the tables below as `Done (was Missing; wave N)`. Everything marked fixed is verified on the Mac GPU and the simulator, **not yet on the headset**.

| Wave | Rows closed | Rows partly closed |
|---|---|---|
| 1 | 36 | 14 |
| 2 | 10 | 5 |
| 3 | 21 | 3 |

## 2. Your complaints, and what is behind each

### "Changing brush shape doesn't work"
**Status after waves 1 and 2: largely addressed (Mac and simulator; not yet on the headset).** Brushes now draw with their own materials, the cursor is a real size ring plus the brush's own preview line, size follows upstream's square-root model, and the picker is an icon grid in manifest order. Still open: the ribbon animation brushes (Fire, Streamers, Comet and others), real lighting, and the spatial brush book.**

The setting itself is wired correctly: painting offscreen shows that both brush and size change the geometry (Marker at sizes 0.05 to 3.0 gives strokes from 0.5 cm to 30 cm wide; Spikes, Lofted, Petal and Comet have visibly different cross-sections; report 02, appendix A). What you see is a **feedback and rendering** problem:
1. One flat vertex-colour shader draws all 51 brushes, so Ink, Paper, Fire, Marker and Flat look like the same solid ribbon, and Toon, Wire, Disco and Icing like the same tube (T1).
2. The cursor is one sphere for every brush, clamped to 4 to 30 mm, so it looks the same at size 1.5 and 3.0 (15 cm versus 30 cm strokes). Upstream shows a ring whose diameter is the brush size (BRG-07, BRG-08).
3. There is no preview line, which is upstream's real "this is the brush" feedback: the brush draws a tapering 0.2 s trail behind the idle pointer (BRG-09).
4. The size slider is linear where upstream is a square-root curve, and size jumps by the ratio of the ranges when you change brush (Marker 0.935 to Light 0.095). Upstream has no size slider at all: size changes by scrolling the controller pad (BRG-03, BRG-04, PAN-39, PAN-40).
5. The picker is an alphabetical text menu of 51 durable names. Upstream is a 4 x 3 icon grid of 48 brushes in a fixed order with display names such as "Pinched Marker" (BRG-15 to 17, PAN-30 to 36).

### "Hand anchored menu doesn't work"
**Status after waves 1 and 2: unchanged, not started.** Only the paging logic in `PlumeUI` was completed; nothing is rendered or wired. This is the next big workstream (T2).**

It does not exist yet, rather than being broken. `PlumeUI` contains tested logic (palette layout, poke detection, gaze-pinch handling) but nothing in the app or renderer calls it: no UI render pass, no icons, no tracking areas or spatial events, nothing that turns a tap into an action, no placement of the palette on the hand. The only menu is the SwiftUI Studio window. Report 03 section 2.1 lists the 15 links in the chain from hand to action with the file for each, and three ways to build it (poke only about 11 days; gaze-pinch; or a pinned palette mirrored in SwiftUI first). Upstream facts that differ from our spec: there is **no summon gesture** (wand panels are visible whenever the controller is tracked) and buttons **fire on press-down**, not on release. See GUF-01 to GUF-48 and T2.

### "Brush sprites aren't visible"
**Status after waves 1 and 2: largely addressed.** Textures, cutouts, unlit/lit flags and blend factors are in (18 brushes look right), and the six particle brushes are billboarded sprites (about 24 of the 48 picker brushes). Still open: the animated ribbon brushes, relief and specular lighting, and the bespoke shaders (Toon, Disco, LightWire, Petal, Hypercolor and others).**

Confirmed in code and in six offscreen renders (report 01a, section 4.1). In order of impact:
1. **Nothing loads or binds a texture.** `Brush.metal` has no sampler and no UV varying, `RenderEngine` binds no texture, and the catalog's texture paths are never read (BRR-01 to 04). Every stroke texture, particle sprite, alpha mask and normal map is ignored.
2. **Cutout brushes draw as solid ribbons.** `PackedStroke.swift` maps the alpha-mask blend mode to opaque, so the 14 cutout brushes (Ink, Marker, OilPaint, ThickPaint, Paper and others) show as full quads. Marker is our default brush (BRR-05).
3. **Particles are not billboarded and have no sprite.** Smoke and Bubbles render as random opaque tilted squares (BRR-14 to 16; six brushes).
4. **Unlit brushes are lit** by the placeholder half-Lambert, and additive blending is always `One One` while five brushes need `SrcAlpha One` (BRR-06, BRR-12).
5. **Fire and Electricity render identically to Light**: a flat coloured ring (BRR-20, 21).
6. **The 78 brush icons are imported but never shown**: the picker is text-only (BRR-34).

Two surprises for the port: all 18 imported `BumpMap.png` files are grey *height* maps that Unity converts to normals at import (our spec assumed ready-made normal maps), and the open-source repo contains 151 hand-written GLSL brush shaders (`Support/GlTFShaders/Generators/`), the easiest source to port to Metal.

### "Colour picker is much simplified and isn't spatial"
**Status after waves 1 and 2: mostly unchanged.** Brush colour limits and the upstream defaults are now applied; the spatial picker, custom palette and in-scene panels are not started (T2 and T3).**

Correct. Upstream's picker is a 3D volume (a cylinder or cube tilted about 20 degrees) with a shader-drawn slice plane that slides through it in depth, a 3D marker, and a vertical gradient slider with a 3D handle. It opens in an HS-L disc, with SV-H as the other mode. It also has a 7-slot custom palette that is empty at the start, has a "+" slot and a trash that follows the hovered slot, and is saved inside each `.tilt` file. Brush colour limits (luminance minimum 0.04 for 20 brushes, saturation maximum 0.98 for 7) are decoded by Plume but never applied, so Light can be set to black. Plume has the system `ColorPicker` plus nine swatches in a flat window. See PAN-01 to PAN-15 (report 04) and T3.

### The "etc."
The largest other gaps, in the order the analysts rank them:
- **Nothing is saved.** (Unchanged; but loaded sketches are now part of the editable model.) No save, autosave, thumbnails or sketchbook, and a Digital Crown press discards the painting. A loaded sketch is display-only (cannot be undone, erased or saved) (SAV-20 to 29, PNL-01 to 17, ENV-49 to 52).
- **A UI pinch can leave a stroke.** The "a UI pinch never paints" rule (ADR 0007) is not implemented; only a lap heuristic guards it (TIN-04, GUF-16).
- **Missing core tools:** eraser (needs a stroke-intersection service), mirror, straight edge, stencils, selection, two-hand world grab (the maths is ported but nothing calls it), and a tool state machine (TIN-19 to 45, WDG-21 to 41).
- **Input correctness:** pressure is hard-coded to 1; upstream's 25 degree pointer angle and 180 degree flip are absent; control-point timestamps are stroke-relative so strokes drawn over a sketch save out of order (TIN-06, BRG-19, BRG-22/23, SAV-32).
- **Glow looks flat.** (Addressed on the Mac: HDR boost and bloom are in. In passthrough the halo is probably invisible until halo depth, RPL-08, lands and is checked on the headset.) The composite stage is correct, but there is no HDR emissive boost, no bloom, no anti-aliasing and no texture falloff, so additive strokes are hard-edged uniform quads instead of white-hot cores with coloured halos (RPL-02, RPL-03, RPL-09, report 01b section 4.5).
- **No scene lighting or environments:** lights are hard-coded, nothing reads the 15 environment presets, the sky is a dark void (ENV-01 to 25).
- **No audio, no haptics, no onboarding, no settings screen** (ENV-26 to 43, 56).

## 3. Workstreams

Every row is assigned to one workstream (nearest fit; some rows span two). Effort uses the same rough weights.

| | Workstream | Open rows | P0 open | Rough effort (P0 / all, days) |
|---|---|---|---|---|
| T1 | **Brush identity: textures, shaders, lighting, glow**: What a brush *looks* like: per-brush shaders and textures ("sprites"), lighting, bloom, particles, animation, plus the cursor, size ring and preview line that tell you which brush you hold. | 50 | 9 | 32 / 118 |
| T2 | **In-scene UI system (the hand-anchored menu)**: The Metal UI render pass, icon atlas, tracking areas and spatial events, hand placement of the palette, event-to-action routing, popups, and the rule that a UI pinch never paints. | 59 | 28 | 62 / 137 |
| T3 | **Panel content: colour picker, brush book, tools, size**: The spatial colour picker, custom palette, brush book (pages, icons, order, names), tools panel, undo/redo buttons, size mapping and defaults. | 49 | 17 | 51 / 117 |
| T4 | **Painting tools and input**: Pointer orientation, pressure sources, pinch behaviour, eraser, mirror/symmetry, straight edge, stencils, selection, widget grabbing, two-hand world grab, tool state machine. | 135 | 16 | 36 / 298 |
| T5 | **Persistence and sketch lifecycle**: Save, autosave, lifecycle flush, editable loaded sketches, sketchbook, thumbnails, delete, open-in, dirty tracking, undo commands. | 64 | 35 | 55 / 132 |
| T6 | **Environments, audio, onboarding, settings**: Scene lighting rig, sky and environments, the audio engine and all sounds, haptics, onboarding flow, settings, accessibility. | 122 | 14 | 24 / 298 |
| T7 | **Media, camera, export and online**: Reference images/models/video, camera tools, export formats, sharing, plus later-phase features. | 62 | 0 | 0 / 186 |

## 4. Suggested build order

**Progress:** steps 0 and 1 are done for the brush shaders (waves 1 to 3, see `progress.json`): every one of the 136 catalog brushes has its real shader, animation and audio branch. Still open from step 1: a real reflection probe and light-0 shadows, halo depth for bloom in passthrough (RPL-08), MSAA (RPL-09) and a microphone audio feed. Persistence (step 2) and the in-scene UI (step 3) have not started.

The workstreams depend on each other; this order front-loads what a user notices and what protects their work.

0. **Fix what is implemented wrong (days, mostly size S).** Square-root size mapping and in-hand size control; default brush Light and colour (0.2, 0.2, 0.902); the picker's 48 brushes in manifest order with display names; control-point recording and sketch-clock timestamps; the 25 degree pointer angle and 180 degree flip; one set of pinch thresholds; apply brush colour limits; the page chevrons' placeholder action; make loaded sketches editable. (See section 5.)
1. **T1, brush identity.** Report 01a's wave plan beats our spec's lighting-first order. **Wave 0 (about 5 to 7 days):** a per-brush material table, a texture loader and sampler cache, a UV varying, and one generic textured fragment (texture times vertex colour, discard at the cutoff, unlit or lit flag, correct blend). That alone makes **18 of the 48 picker brushes** look right, including Marker, Ink, OilPaint, Paper and Wire. Then particle billboards (Smoke, Bubbles, Embers, Snow, Stars, Dots), then noise and animation with bloom (Fire, Streamers, Comet, Rainbow, Waveform, NeonPulse), offset pinch (Electricity, HyperGrid, tapered brushes), real lighting and relief (ShinyHull, Icing), and the bespoke shaders (Toon, Disco, LightWire, Petal, Hypercolor, DiamondHull). The analyst estimates 32 to 39 engineer-days for waves 0 to 5. Alongside it, the glow pipeline (report 01b): an HDR emissive boost (upstream turns a Light colour (0.3, 0.8, 1.0) into about (12.7, 110.2, 180.0)), the ported bloom chain, and real anti-aliasing (the scene pass is single-sample although ADR 0006 says 4x MSAA). Add scene lighting (ENV-01 to 03), and the cursor ring and preview line.
2. **T5, persistence (minimal slice) in parallel with 1.** Autosave and lifecycle flush, Save/Save New, editable loaded sketches, thumbnails, then the sketchbook. Do this before users invest time in the app.
3. **T2 then T3, the in-scene UI.** Start with the UI render pass, icon atlas and a pinned palette mirrored in SwiftUI (report 03 path C) so every action is reachable; then hand placement, tracking areas and the pinch-never-paints rule; then the content: brush book, spatial colour picker, tools panel, size gesture.
4. **T4, tools.** Tool abstraction and input claims, eraser (stroke intersection), mirror, straight edge, two-hand world grab, selection, pressure sources (Muse, PS VR2).
5. **T6, atmosphere and polish.** Audio engine and sound map, haptics, environments (sky, meshes, particles), onboarding, settings, accessibility parity.
6. **T7 and the P1/P2 remainder.** Stencils, reference images, camera, USDZ/GLB export, sharing.


## 5. Implemented incorrectly (status Wrong)

These exist but behave differently from upstream. They are the cheapest wins (many are size S) and the most misleading, so they come first.

| ID | Feature | What is wrong | Effort |
|---|---|---|---|
| PAN-11 (P0) | Custom palette: 7 user slots, empty at start, "+" slot stores current colour, tap recalls, compaction | Users cannot save colours; list is not user data | M |
| PAN-06 (P1) | Default mode HS-L polar; second mode SV-H; mode toggle prism button; persisted ColorMode | Default and toggle differ from upstream; no persistence | S |
| PAN-14 (P1) | Palette semantics in Plume's docs ("8 recent colours auto-pushed on stroke commit", "12-entry default palette") | Spec invents behaviour and cites a non-existent upstream source (VERIFY V12) | S |
| SAV-30 (P1) | Persist and restore the scene pose (SceneTransformInRoomSpace) and the user's world-grab result | Needs pose commit + placement rule (file pose vs room pin via ARKit WorldAnchor, SPEC APP-25) | M |

## 6. Corrections to our own specs and docs

The analyses found places where our specs, ADRs or code comments disagree with what upstream actually does (each is cited with `path:line` in the named report):

- **Brush UI (04, 02).** The specs invent "8 recent colours" and a "12-entry default palette"; upstream has neither (a 7-slot user palette, empty at the start). Upstream has no brush-size widget; size is pad scroll only. The page-flip sound is not at `BrushGrid.cs:281` (that line is a haptic). Upstream does not flag vertex-limit continuations `IsGroupContinue`; Plume does, contrary to its spec. Three picker brushes (DotMarker, Plasma, Taffy) are hidden compat brushes upstream, because Plume's "shipping" flag means membership of the export manifest.
- **Wand UI (03).** No summon gesture upstream; buttons fire on press-down (our spec fires on release); panel bodies are opaque; the border-width field names are inverted in the upstream code.
- **Input (06).** Upstream has **no bare-hand tracking at all**: every hand gesture in Plume is a new design. Only two grips move the world upstream (one-hand move is a Plume addition). The upstream eraser is 0.1 to 0.3 units, our spec says 0.1 to 0.8. Two different pinch threshold sets exist in Plume (15/30 mm in `PlumeInput`, 18/32 mm in `PaintSettings`). `HandBrushEstimator.preRoll` is never called.
- **Widgets (07).** Summon places the mirror near the brush hand (+12.5 cm, +20 cm up), not 1 m in front of the head; there is no Plane stencil (there is an Ellipsoid); stencils spawn 80 percent toward the brush hand. Mirror and camera-path data are stored in room space, stencils/images/models in canvas space. `OutputWindowScript` is the info-card system, not a spectator view.
- **Persistence (08).** Upstream autosave restore ships **off**; there is no rename, no sketch folders, and the undo stack is unbounded. glTF export: `COLOR_0` is raw sRGB, textures are not embedded, there is no `KHR_materials_unlit`, and attribute names are `TEXCOORD_n` / `_TB_*` (the linear colours our spec plans would be mis-read by the Tilt Brush Toolkit). The spec's description of thumbnail framing does not match the C#. Our spec's private metadata key is "Plume" but the code writes "PlumeExtras".
- **Environments and audio (09).** Upstream's picker has **12** environments, not 15 (Hot, NoLights and Example cannot load); Blue's sky is a cubemap; brushes have at most 3 audio layers (not 5) and `m_ButtonAudio` is null on all 136 brushes; the world-grab loop formula in our spec is wrong; `Info.plist` still declares the microphone string although the spec says to remove it; 38 of 231 audio clips are unreferenced upstream.
- **Brush materials (01a).** The renderer spec orders the shader waves by lighting family, which postpones texture sampling and cutouts; a generic textured-cutout fragment first is much cheaper. `_MipScale` is never declared or set upstream, so the spec's default of 0.25 is wrong (the effective value is 0). The importer records no Unity `.meta` texture settings (sRGB, wrap, height-to-normal conversion). Waveform, NeonPulse and LightWire assign a texture they never sample.
- **Rendering (01b).** ADR 0006 specifies 4x MSAA but the scene pass is single-sample. Upstream runs the selection effect *before* bloom while our spec runs it after, which changes whether selected glow strokes bloom. No spec task owns the `RdpStrokeSimplifier` port. The offscreen PNG readback drops alpha (`noneSkipLast`), so mixed-immersion alpha cannot be inspected from the CLI. Several upstream shader globals have no consumer (`_GlobalNoiseTexture`, `_PatternSpeed`, and others).
- **Repository.** `docs/02-tdd.md`, `03-roadmap.md` and `04-test-plan.md` are named by other docs but do not exist. `Plume.entitlements` is empty (no iCloud, app groups or SharePlay). The 36 dev fixtures are bundled in every build configuration.


## 7. All P0 gaps (what a Tilt Brush user expects within five minutes)

`Done` rows omitted. Full list including P1 and P2: [`all-gaps.md`](all-gaps.md).

### T1: Brush identity: textures, shaders, lighting, glow (9)

| ID | Feature | Status | What is missing or wrong | Effort |
|---|---|---|---|---|
| RPL-01 | Half-float HDR scene target; brush output may exceed 1.0; cleared every frame | Partial | The rgba16Float target and the clear exist, but nothing ever writes a value above 1: PR/Shaders/Brush.metal:82-95 outputs the raw vertex colour. See RPL-02. | S |
| RPL-07 | Mixed-immersion composite policy: additive glow must carry alpha and depth or it vanishes over passthrough | Partial (was Partial; wave 2) | Implemented: alpha = max(h.a, min(0.6*luma(c), 0.85)), glow depth from the min-blended glow target. Not implemented or not read: glowCoreThreshold (:352), glowDepthMode (:355) and envOpacity (:356) are written but Composite.metal never reads them; dimSurroundings, fog policy; SPK-02 device matrix never run, so 0.6 / 0.85 are untested defaults. | M |
| RPL-09 | Anti-aliasing: MSAA 1/2/4 (PC L0-L2 = 1, L3 = 4, Quest = 2), FXAA on L1+, alpha-to-coverage for Standard cutouts | Missing | ADR 0006 and spec 4.4 promise 4x memoryless MSAA with depth and tile resolve, but none of it exists. Thin strokes alias and shimmer under foveation. Spec RND-17. Upstream desktop actually shipped MSAA 1 + FXAA, so MSAA 4x is an upgrade, not parity. | M |
| RPL-10 | Cut-out pass: AlphaTest queue, alphatest:_Cutoff, A2C on mobile; 29 of the 73 shipping descriptors are alphaMask (about 14 distinct picker brushes plus superseded versions, BRR-05) | Partial (was Wrong; wave 1) | Every cut-out brush (Marker, Ink, OilPaint, Paper, ThickPaint, Hypercolor, Splatter, WetPaint, Taffy, DuctTape, DotMarker, CelVinyl, TaperedFlat, ...) draws as a solid ribbon. Needs a cutout bucket (test + write, discard at 1 sample, A2C with MSAA), mip-sharpened alpha (a' = (a*(1+mip*_MipScale) - cutoff)/max(2*fwidth(a),1e-4) + 0.5, spec 7.4) and textures (BRR-02..05, BRR-40). | M |
| RPL-34 | Overlay render bucket for in-scene UI: opaque UI with depth write and A2C, tracking-area attachment, rounded-rect SDF | Missing | The renderer has no overlay bucket, no UI vertex layout, no hover attachment. Spec RND-18, RND-19. | L |
| RPL-35 | UI shader family: panels, buttons, atlas buttons, text (GpuText, ThreeDeeText), icons, progress bars, popups (Assets/Shaders holds 121 non-brush shaders, most of them UI or tool visuals; Assets/Materials holds 264 materials, mostly UI) | Missing | Cross-reference GUF-17 and PAN. Only the shader and material side is listed here. | L |
| RPL-36 | Colour-picker shaders (HSV, HSL, log-V variants) | Missing | See PAN. Needs the global pair and ColorSpace.cginc ports (Assets/Shaders/Include/ColorSpace.cginc:17-153). | M |
| ENV-01 | Scene lights reach brush shading: two directional lights (main per-pixel with hard shadows when the preset enables them, secondary per-vertex), HDR colour = colour × intensity, scene-space rotation, parented to the environment so they follow the scene pose | Partial (was Stub; wave 3) | A LightRig that writes the preset's lights (colour × intensity, rotation composed with the scene pose, to TB-room space) into PLFrameUniforms.light0/1 every frame; the per-brush shading itself belongs to the shader analysts | M |
| ENV-02 | Flat ambient colour from the preset (and custom lights) | Partial (was Stub; wave 3) | Wire preset/custom ambient into ambientColor; fade with environment transitions | S |

### T2: In-scene UI system (the hand-anchored menu) (28)

| ID | Feature | Status | What is missing or wrong | Effort |
|---|---|---|---|---|
| GUF-01 | Panels placed on the non-dominant hand every frame: ring axis from a per-controller attach point, panels at radius 0.85 u, face outward, angle 120° apart | Stub | The computed pose is never applied to anything; no render; design differs (single billboard palette instead of a ring), which is a deliberate decision (CONTEXT D8) | M |
| GUF-02 | Attach frame derived from the carrying hand (controller: authored MainAxisAttachPoint; hands: wrist/knuckles) | Stub | Not fed from HandPose; chirality sign convention not verified on device (VERIFY) | S |
| GUF-03 | Per-frame driver: UI update runs every frame before input and tools | Missing | The PaletteSystem and a second live-source slot (RenderEngine.swift:82,232) | M |
| GUF-04 | Summon and dismiss: visible whenever the wand is tracked, hidden by grip/world-grab, tool request, loading; 125 ms scale in/out | Stub | Not running; the show pose (palm sideways, thumb up) is hard to discover; fist/world-grab inputs not produced by the app | S |
| GUF-07 | Switching content on the carrier (tabs / pages) | Stub | No state owner, no PaletteAction for tab or page, no animation | S |
| GUF-10 | Handedness: wand side pref, controller-swap gesture (40 mm, 130°/150°, 10 u/s²), roles swap, layouts follow | Partial | Paint-hand picker works; palette carrier and mirrored layout not connected to it; no swap gesture (hands have no equivalent, UI picker suffices) | S |
| GUF-12 | Pointing at UI: ray from the brush hand, flat panel collider, angle and reach gates, nearest-widget occlusion, sticky 6 u | Stub | No source feeds any of them; no controller aim path; no hover state outside the detector | M |
| GUF-13 | Per-component hit test in the panel plane; first match takes focus; hold-focus and steal-focus; off-click guard | Stub | No equivalent of manager-level active object or hold-focus for sliders with gaze-pinch beyond GazePinchHandler capture | S |
| GUF-15 | UI reticle at the hit point | Missing | Contact ring and hover marker | S |
| GUF-16 | Pointing at UI suppresses painting: brush hidden, pointer off, tool input eaten, panels cannot activate while trigger held | Missing | Arbitration window, UI claims, poke-zone eat (input-ui-tools-spec.md 1.6, INP-10) | M |
| GUF-17 | UI render pass: opaque UI with depth write, rounded-rect SDF, atlas quads, no bloom | Missing | Entire pass, pipelines, instance buffers, depth contract (renderer-spec 4.8 items 1 and 3) | L |
| GUF-18 | Tracking areas: per-control registration, hover effect, ID written to the attachment, ID-to-control mapping | Missing | Layer configuration, per-drawable registration, shader output, generation bump on layout change | M |
| GUF-19 | Spatial events (onSpatialEvent) to the render thread, gaze-pinch capture, pinch never paints when the ID is non-zero | Missing | Producer, SPSC ring, consumer; device-only verification (SPK-04) | M |
| GUF-20 | Icon art: 209 UI icons plus runtime atlas; brush icons | Partial | ui.* glyph set (undo, redo, tabs, tools, mirror, recenter, view modes) and an atlas builder (UIX-06) | M |
| GUF-22 | Panel visual language: opaque black body, baked outline border (0.01 u basic / 0.02 u advanced), emissive border tint, button shaders (75 % dim, inverted active, cutout), unavailable tint 0.4 | Missing | Design tokens, SDF equivalents, active/inactive/unavailable colour rules | M |
| GUF-23 | Button behaviours: hover pop 2 mm and x1.1, press 5 mm, fire on press-down, unavailable state | Stub | No visuals; decide press-down versus release per control (see section 4) | S |
| GUF-24 | Toggle buttons: _Activated look, state polled from the model, on-text and on-icon swaps | Stub | Binding to model state; look | S |
| GUF-25 | Command dispatch (GlobalCommands, about 100 values) with availability and active queries | Stub | No dispatcher; no isActive/isAvailable model; most upstream commands have no Plume analogue yet | M |
| GUF-30 | Sliders: nob at hit point, clamped, availability tint, stepped/power/undoable variants, tooltip on the nob | Stub | Size detents with ticks (spec 4.1), nob visuals, unavailable state | S |
| GUF-31 | Page navigation: brush grid slide at 8 pages/s, pad-swipe paging, nav buttons, prev/next, page-flip scale animation | Partial (was Wrong; wave 1) | Page change action, animation, swipe accumulation (threshold 0.4, BasePanel.cs:166,1075-1095) | S |
| GUF-47 | SwiftUI mirror of every palette action, VoiceOver labels, ornament | Partial | No ornament, no PaletteAction routing, immersion and brush choices not synchronised from the palette, not usable while the window is out of reach | M |
| GUF-48 | State sync both ways (PaletteActionRing main to render, PaletteMirror render to main) | Missing | Only main to render exists (PaintSettings.swift:32-42) and commits back (RenderSession.swift:18-20) | M |
| PAN-65 | UI icon set for panels (Resources/Icons, 422 files at 128 px) | Missing | Import and atlas; check licensing note | S |
| PAN-68 | Toggle and unavailable visuals (white frame + inverted icon; 0.4 tint) shared by every button | Missing | Part of the overlay shader | S |
| PAN-71 | Pointing model for panel controls (ray, poke, gaze-pinch with tracking-area IDs) wired to a rendered palette | Partial | UIX-04/05 render and registrar missing | L |
| PNL-26 | System actions always reachable while painting (the Admin panel: Sketchbook, Save, Clear, Settings/More, Share, mode toggle, memory warning) | Stub | The only way to save, start a new sketch or open the Sketchbook while in the space would be to leave it and use the Studio window (which does not have those either). Needs palette buttons plus Studio ornaments with the same actions (spec 1.8 parity rule) | M |
| PNL-90 | Popup/confirm framework: scale-in 0.1 s, open sound, click-away/gaze dismissal, replace in place, confirm/decline | Missing | SwiftUI .confirmationDialog/.alert in windows plus a small in-scene confirm for use while painting (spec 1.9 AlertCenter) | M |
| PNL-91 | The confirmations first-use flows need: Clear Sketch?, Load Sketch? (unsaved changes), Delete Sketch?, Save your sketch?, Load Complex Sketch? | Missing | Currently the destructive actions run immediately (StudioView.swift:154, AppModel.swift:136-156) | S |

### T3: Panel content: colour picker, brush book, tools, size (17)

| ID | Feature | Status | What is missing or wrong | Effort |
|---|---|---|---|---|
| BRG-06 | In-hand size adjustment (pad or stick scroll, haptic ticks, ratio shown on the controller, blocked while drawing) | Partial | No spatial size control, no detent ticks or sound, no numeric or ring readout, no size change without leaving the painting hand's task. Spec: palette slider and middle-pinch drag (input-ui-tools-spec.md:1162-1164). | M |
| PAN-01 | Spatial 3D colour volume: tilted (about 20 deg) cylinder/cube frame, slice plane that slides in depth, 3D marker at the colour | Missing | No in-scene picker, no volume, no slice, no marker, no frame meshes | L |
| PAN-02 | Slice shaders (HS-L disc, SV-H square) with black backing pass and panel-tint multiply | Missing | Plume has only Brush.metal and Composite.metal; no UI shaders | M |
| PAN-03 | Colour maths: ColorToRawValue, RawValueToColor, planar and slider constraints, ramps, HSL/HSV | Missing | Port the two shipping modes (plus tests); expose HSLColor | S |
| PAN-04 | Value slider: vertical, live 128-sample ramp, black backing, 3D handle | Missing | No ramp, no HS-L lightness slider, no handle, no render | M |
| PAN-05 | Colour-pick input: panel-perpendicular reticle ray, tilted-plane hit to (x,y), capture rules (slider falls back to panel collider, selector does not), ColorFinalized, tool reset | Partial | Add tilted-plane control kind, polar clamp, depth/slider coupling, finalize event | M |
| PAN-11 | Custom palette: 7 user slots, empty at start, "+" slot stores current colour, tap recalls, compaction | Wrong | Users cannot save colours; list is not user data | M |
| PAN-30 | Brush book panel: 4 x 3 icon grid of 3D buttons | Partial (was Missing; wave 1) | No in-scene brush UI | L |
| PAN-36 | Paging: 4 pages of 12, opens on page 2, prev/next visibility, swipe/stick input | Partial (was Stub; wave 1) | No page action, no start page, no swipe | S |
| PAN-38 | Brush selection semantics: pointers, custom button audio, tool reset, BrushChanged events | Partial (was Partial; wave 1) | No tool reset, no events for other panels | S |
| PAN-40 | Brush size control: pad scroll (0.5 x 1.5), haptic ticks; no panel widget upstream | Partial (was Partial; wave 1) | No spatial size gesture; no detent feedback | M |
| PAN-41 | Size indicator on the pointer (sphere scaled by size, tinted) | Partial | No glow; grey when painting is off | S |
| PAN-50 | Basic Tools panel in the scene (3 x 3 grid, 8 buttons) | Missing | No spatial quick-access panel | L |
| PAN-51 | Undo button: greyed when empty, one step per press | Partial | Not in scene; no unavailable tint | S |
| PAN-52 | Redo button | Partial | Not in scene | S |
| PAN-55 | Eraser tool (toggle, sized orb, erases strokes it touches, hot/cold look, spin, crumple sound, haptic) | Missing | Needs intersection query, delete command, tool visuals | M |
| PAN-60 | Tool state machine: default tool, toggle on/off, reset to default on colour/brush pick, hide on panel use, tool-changed refresh | Missing | Foundation for every tool | M |

### T4: Painting tools and input (16)

| ID | Feature | Status | What is missing or wrong | Effort |
|---|---|---|---|---|
| BRG-01 | Brush selection fans out to every pointer and runs the OnBrushChange side effects | Partial (was Partial; wave 1) | Only brush, colour and size reach the stroke. No size clamp (BRG-04), no colour clamp (BRG-12), no preview-line reset (BRG-09), no audio reset (BRG-11), no glow tint (BRG-08), no return to the default tool. | S |
| TIN-01 | Free-paint start and end on the dominant pinch | Partial | Works for one hand and one tool. Missing: tool gating (hidden, eaten), UI claim, the 2-frame eat after UI/grab/reset, draw-disallowed, discard when one control point, per-press undo group beyond vertex-limit splits | S |
| TIN-04 | UI pinch never paints (ADR 0007): onSpatialEvent, tracking-area claim, arbitration window | Missing | No spatial-event producer, no consumer, no claims; InputFrame.activationClaimedByUI is unused. A pinch aimed at the Studio window is expected to both click it and paint (system behaviour, unverified on device) | M |
| TIN-19 | Tool abstraction: ToolType, enable/update/late hooks, eat-input on enable, exit-to-default, hide, capability flags | Missing | Painting is hard-wired into StrokeController; the only mode is paintingEnabled (AppModel.swift:97, StudioView.swift:101). Spec 7.1 defines Tool/ToolSystem, nothing built | M |
| TIN-22 | Input pipeline: InputFrame produced per render frame, profile selection, router | Stub | InputFrame, InputProfile, UIEvent, RolePose have no producer and no consumer in app or renderer (searched outside PlumeInput and tests); StrokeController reads HandSource directly | M |
| TIN-23 | Input claims and eat semantics | Missing | No arbitration between paint, world grab, widget grab, UI, scale input | M |
| TIN-26 | Stroke-intersection service (GPU in upstream; spec: CPU BVH) | Missing | Shared by eraser, select, dropper, repaint, pin; needs batch-subset bounds, resumable time-sliced sphere queries and a raycast. Spec 7.2 / TLS-09, TLS-10 | L |
| TIN-27 | Eraser | Missing | Whole tool: orb, hot state, sweep merge into one undo, hit sound and haptic, enable-eats-input. Note: spec 7.3 gives radius 0.1-0.8 dm; upstream prefab is 0.1-0.3 units (default 0.2). Decide before building | M |
| TIN-36 | Undo / redo rules: gating, hold-repeat 0.5 s then 0.15 s, in-scene access | Partial | Stack works (256 deep, merge rules). Buttons exist only in the Studio window; no gating while painting or grabbing; no hold-repeat; no gesture or palette in scene, so an immersed user cannot undo without opening the window | S |
| TIN-37 | Single-plane mirror | Missing | Second pointer through a reflection plane with positive scale, identical head timestamps, IsGroupContinue on siblings; spec 3.6 P0 plane through canvas origin | M |
| TIN-41 | Two-hand world grab, scale and yaw-only rotate | Stub | Maths and clamps are a faithful port. Nothing calls WorldGrabController; the engine places the sketch once (RenderEngine.swift:256-286) and has no command to change the pose; scale semantic (Plume engine folds 0.1 and the fit scale into one matrix) must be split into TB scene scale and units; no interlocks (hide tool, eat activate, block while stroking) | M |
| TIN-42 | Grip gestures: fist, two-hand-pinch fallback | Stub | Fist detector (curl 0.75 on, 0.55 off, 60 ms) and curl calibration exist; no consumer; thresholds never tested on device; no two-hand-pinch fallback | S |
| WDG-32 | Single-plane mirror: second pointer via ReflectPoseKeepHandedness, brush state copied | Missing | Multi-pointer StrokeController, reflection helper, kReflectX | M |
| WDG-33 | Symmetric stroke bookkeeping: copies flagged IsGroupContinue, identical head timestamps, undo as one | Partial | Controller must emit N strokes per press with equal start time | S |
| WDG-34 | Mirror toggle action and palette button | Stub | Wire to the paint settings and the pointer | S |
| WDG-35 | Mirror plane indicator (fixed plane at the sketch centre for P0) | Missing | Overlay plane or beams while mirror is on | S |

### T5: Persistence and sketch lifecycle (35)

| ID | Feature | Status | What is missing or wrong | Effort |
|---|---|---|---|---|
| PNL-01 | Sketchbook browser: local sketches as a thumbnail grid, name hover, 6 icons first page then 9 per page, page buttons | Stub | A 160 pt text list of 36 bundled upstream test fixtures (AppModel.swift:21-30, project.yml:60-66), name sorted, no thumbnails, no user sketches, no paging or counts, no empty state. Fixtures must not ship as content (docs/legal-and-licensing.md) | M |
| PNL-02 | User sketch store: enumerate *.tilt (zip and directory form) in a Sketches folder, header-validate, skip bogus files | Missing | No Documents/Sketches directory, no SketchLibrary, no header probe, no directory-form support at the app level (PlumeCore TiltFile.init(contentsOf:) handles both, TiltFile.swift:66-77) | M |
| PNL-03 | Thumbnail display: read thumbnail.png, async 3 per frame, loading and "unknown" placeholders, only visible page loaded (others dropped) | Missing | Needs an async thumbnail loader plus cache (spec 4.5/4.6 plans a byte-range probe and a 64-entry NSCache) | S |
| PNL-04 | Newest-first order by last-write time; live updates when files appear or disappear; back to page 0 if the top sketch changes | Missing | Sort key, folder watcher (DispatchSource) and re-scan on foreground (spec 4.6) | S |
| PNL-05 | Thumbnail capture on save: frame the last 50 strokes from the head, 256x256, PNG (autosave uses a placeholder) | Stub | Needs a "render one mono frame from this pose" request on the live engine (spec 4.5) and the framing algorithm | M |
| PNL-06 | Explicit Save of a new sketch: next free Untitled_N, thumbnail, atomic write; first save of a sketch uses the Save-Icon tool so the user frames the thumbnail | Missing | No Save button, no AppModel.save, no naming rule, no "current file" concept in AppModel/PaintDocument. This is the single largest missing user capability: painted work cannot be kept | M |
| PNL-07 | Save vs Save New: overwrite the opened sketch, "Save New" for a copy, read-only (embedded) sources never overwritten | Missing | Needs the current-file model and a Save/Save As choice (spec 4.2 plans checkpoint saves) | S |
| PNL-08 | Atomic write with disk-space check; cancel conflicting transfers; error surfaced to the user | Partial | No free-space check, no coordination, no error UI | S |
| PNL-10 | Autosave: 3 s after the last change (re-armed per stroke), rolling 5 files Autosave_<timestamp>.tilt, placeholder thumbnail, stops after an error with a message | Missing | Scheduler, ring, error policy (spec 4.4 specifies it) | M |
| PNL-12 | Open a sketch: confirm unsaved changes, close the sketchbook, reset pose, apply environment, lights, palette, guides, widgets, mirror, camera paths | Partial | Only strokes are applied; no unsaved-changes check, environment/lights/palette/guides/media/mirror ignored, no pose reset (the renderer re-places the sketch 1.3 m in front, RenderSession.swift:90), "Lacking a capability" style error missing | M |
| PNL-13 | Unsaved-change tracking (IsMemoryDirty, SketchHasChanges) gating New, Load, Save and Exit | Missing |  | S |
| PNL-15 | New / Clear sketch: only when there is something to clear, confirm "Clear Sketch?", clears widgets/selection/mirror/pose/file name, restores environment with a fade, trash sound, 0.1 s haptic | Partial | Clears with no confirmation, no sound, no dirty check (data loss), does not reset mirror/environment/lights, does not detach the "current file" (none exists) | S |
| PNL-16 | Delete a sketch: per-icon menu, confirm "Delete Sketch?", permanent delete (file or directory), watcher update | Missing | Upstream deletes permanently; Plume's spec 4.1 plans "Recently Deleted" with 30-day retention (better, and a change to note) | S |
| PNL-17 | Open .tilt from outside the app (command line, Files, "Open in", share) | Partial | No onOpenURL/fileImporter ([A-FILES]); a .tilt opened from Files would be ignored (no handler). UIFileSharingEnabled is on but there is no Documents content | M |
| WDG-77 | Auto thumbnail on save (256x256 PNG) | Partial | Render and attach the PNG when saving (cross-area: save/load) | S |
| SAV-04 | Safe write: free-space check (500 MB), atomic replace, off-main write | Partial | No fsync, no free-space check, no NSFileCoordinator, no serial queue or request coalescing, nothing calls it from a background task (SPEC 4.3, SKB-04) | S |
| SAV-20 | Save to disk: Save (overwrite), Save New, disabled when clean | Missing | Whole save pipeline: snapshot on main actor, encode off main, markSaved(token), result toast. A painted sketch is lost when the space closes | M |
| SAV-21 | User data layout: Sketches/, Sketches/Autosave/, Exports/, Snapshots/, Media Library/{Models,Images,Videos} | Missing | SPEC 4.1 layout and SketchLibrary (SKB-01) | S |
| SAV-22 | Sketch naming: Untitled_N (lowest unused, per-session counter), Tiltasaurus_<prompt>, MD5 suffix for imported copies, HumanName strips extension and suffix | Missing | SPEC picks "Untitled n" with " 2", " 3" collisions; decide on MD5 suffix for imports (SAV-46) | S |
| SAV-23 | Autosave: 3 s debounce (also while painting), time-sliced snapshot, worker-thread write, Autosave_{yyyy-MM-dd_HH-mm-ss}.tilt, ring of 5, disable on first error, off on Quest | Missing | SPEC 4.2/4.4, SKB-06. Plume's Sketch is value-typed so the snapshot is cheap (copy-on-write); upstream disabled autosave on Quest (the comment suggests tuning the interval or the 250 us slice instead, PlatformConfig.cs:49-51), so measure on device (APP-27) | M |
| SAV-25 | Checkpoint saves on lifecycle events (space closing, app background, Crown press, memory warning, open other, New) | Missing | visionOS ends the immersive space at any time; without a checkpoint the stroke data is discarded (SPEC 1.6, 4.2; APP-05, APP-10) | S |
| SAV-26 | Dirty tracking: per-command NeedsSave, baseline depth, "world moved" counts for Save | Partial | App never calls them; no soft-dirty (scene pose, palette, immersion mode: SPEC 3.4) | S |
| SAV-27 | Do not silently discard: "save changes?" before Load/New; New only enabled when there are changes | Missing | Prompt (Save, Don't Save, Cancel) or auto-checkpoint first | S |
| SAV-28 | New sketch reset: clear stack, groups, widgets, symmetry, lights/environment, thumbnail camera, last filename, rotate autosave file | Partial (was Partial; wave 2) | No reset of environment, lights, mirror, stencils, palette, scene pose, file association, autosave target | S |
| SAV-40 | Thumbnail capture on save: 256x256 opaque PNG; camera at last pose, else head position looking at centre of the last 50 strokes' end points; bounding-box variant | Missing | SPEC 4.5 wants 512x512, framing 20 degrees above horizontal, FOV 60 and calls it "a port of SketchControlsScript.cs:3391-3476"; the C# does not do that (see section 4, item 12). Mixed-immersion background must be opaque | M |
| SAV-43 | Sketchbook "My Sketches": enumerate Sketches/*.tilt (zip or directory) with valid header, newest first by mtime, file watcher, async 128px icons (3 per frame), authors | Missing | SPEC 4.6/SKB-08/09: byte-range probe + index + grid window. Needs a way to show many thumbnails in a SwiftUI window (and later in-scene) | M |
| SAV-44 | Delete sketch (confirm popup, hard delete, watcher notified) | Missing | SPEC uses "Recently Deleted" with 30-day retention (better than upstream's hard delete) | S |
| SAV-61 | Undo/redo behaviour: ignored while stroking, grabbing, tossing; hold to repeat (0.5 s, then 0.15 s); sound at the command position | Partial | No lock while painting, no repeat, no sound, no keyboard shortcut or UndoManager bridge (SPEC 3.6), palette Undo is not rendered (PlumeUI is logic only) | S |
| SAV-62 | BrushStrokeCommand | Partial | No stencil lift (AdjustLift), merge ignores "same stencil" (comment :184), no tilt-meter or audio hooks. Mirror followers only flow if the symmetry tool sets continuation (PaintDocument.swift:42) | S |
| SAV-63 | Erase: end-of-frame batch of DeleteStrokeCommand under one parent | Partial | No caller: no eraser tool (searched App/Plume for DeleteStrokesCommand) | S |
| ENV-49 | Startup sequence: catalogs, shader warm-up gate, default brush/colour/environment, fade from black (3 s), first-run or intro branch | Partial | SpaceLifecycle loading phase, fade, first-run branch | M |
| ENV-50 | App state machine for sketch operations (Loading, QuickLoad, MemoryExceeded, Reset) | Stub | Space phases and operation states from spec §1.6; dead upstream states (Saving, Uploading) need not be ported | M |
| ENV-51 | Immersive-space lifecycle: Crown/paused/invalidated, end the live stroke, flush save, resync after resume | Stub | SpaceLifecycle reducer and wiring (spec APP-05) | M |
| ENV-52 | Background flush and crash restore: scenePhase handler, autosave, restore marker, "abnormal termination" notice | Missing | App-level flush (spec APP-10, §4.4); files analyst owns the autosave ring | M |
| ENV-66 | Opening a .tilt from outside the app (Files, Share, "Open in") | Stub | Document handling that routes to load (files analyst owns the loader) | S |

### T6: Environments, audio, onboarding, settings (14)

| ID | Feature | Status | What is missing or wrong | Effort |
|---|---|---|---|---|
| PNL-39 | Handedness: dominant hand, persisted | Partial | Not persisted (resets each launch), only changes the painting hand | S |
| PNL-40 | Persist user preferences across launches | Partial | Brush, colour, size, hand, immersion, sound, advanced mode all reset ([A-PREFS]) | S |
| ENV-26 | Audio engine: 16-voice one-shot pool, 8 named loops, spatial blend and gain per call, global enable that stops loops and resets pointer audio, user disable flag | Missing | AudioDirector (spec §1.11, AUD-01), pool, loops, mute semantics | M |
| ENV-27 | Audio asset import: 231 clips (118 MB WAV; 193 referenced = 67 MB) to AAC/CAF with a sound-ID manifest; skip the 38 unreferenced | Missing | Importer + manifest + loop-point check (the clips are loops); budget ≤ 25 MB (spec §1.10) | M |
| ENV-28 | Brush audio: up to 3 looping layers per brush, tip-speed-driven volume and pitch with up/down easing, per-brush parameters (Appendix A), mirrored pointers silent | Missing | Extend BrushKit and the importer (spec AUD-02), implement the layer curve (spec AUD-03); note the 3-source limit, pitch range (10, 30), base pitch forced to 1 | M |
| ENV-29 | UI and feedback sound map: about 40 events with levels and rate limits (table in 1.2.2) | Missing | Sound IDs, spatialisation at palette or tool position, rate limits; start with select, hover, undo/redo, grab, save, palette (spec AUD-04); bare hands have no haptics so these carry the feedback | M |
| ENV-30 | World-grab one-shot and scale-speed loop | Missing | Spec AUD-05 uses abs(d ln(scale)/dt)·k·0.2; upstream uses clamp(lerp(…)/3, 0, 0.5) with absolute scale speed (see §4) | S |
| ENV-34 | Audio settings: sound effects on/off and volume, brush sounds on/off | Missing | Settings and mute rule | S |
| ENV-41 | First-run gate: persistent "has played before" flag, session-cached first-run state, reset flags | Missing | Preferences with onboardingCompletedVersion, debug reset launch argument | S |
| ENV-42 | Intro tutorial state machine with gates and early-out (paint 1 cm, settle 1 s, interact) | Missing | Three in-scene steps (pinch to paint, palette, two fists) with gates modelled on upstream thresholds; sparkle and sound cues | M |
| ENV-43 | Welcome surface and permission flow: Welcome card, start button, authorisation, denied card | Partial | Welcome card, explicit authorisation step, Open Settings action | S |
| ENV-56 | Settings and user configuration: handedness, palette side, pressure mode, grip mode, default immersion, sound, saving, help; upstream UserConfig JSON | Partial | Preferences store, Settings window (spec APP-03, APP-12), live immersion change | M |
| ENV-62 | About, acknowledgements and credits (credits is an embedded sketch), FAQ, release notes, ToS, privacy | Missing | Apache NOTICE screen is P0; the rest is P2 | S |
| ENV-63 | Accessibility: every in-scene action reachable from SwiftUI with VoiceOver labels, Dynamic Type, Reduce Motion | Partial | Ornament parity (spec §1.8, APP-08), labels, Dynamic Type, Reduce Motion rules (spec §7.3, NFR-07) | M |

