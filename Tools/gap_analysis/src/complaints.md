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
