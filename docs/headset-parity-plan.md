# Headset parity plan: closing the gap with Tilt Brush in the headset

Written 2026-10-12. It compares what Tilt Brush looks and feels like from inside the headset with what Plume does today. The reference is the Quest Tilt Brush review "Oculus Quest - Tilt Brush - Gameplay and Review" (YouTube `wwXAXDGm2kg`, 360 Life, 6:43). The in-headset footage sits at roughly 0:54-1:30, 1:42-2:42, 3:15-3:51, 4:03-4:45 and 5:33-5:51. The Plume side comes from an inventory of the code on the same day.

The **renderer and brushes are not the gap**. All 48 standard brushes have been ported with real shaders, animation and bloom. The gap is the **experience of using it in the headset**: the palette, the tools, moving around, feedback and content. Also, **nothing has been verified on a Vision Pro yet**, so every item below assumes Phase 0 happens first.

---

## 1. What the video shows (the reference experience)

| # | What you see in the headset | Timestamp |
|---|---|---|
| R1 | **The palette is always on the off hand.** It is a wireframe/line-art panel with a big floating **page title** beside it ("Brushes", "Color Picker", "Tools"). The other pages sit behind it as a 3-sided prism, and switching pages *rotates* it. | 1:21, 1:42, 2:00, 3:21 |
| R2 | **Brush page:** a 4×3 grid of white line-art icons with ‹ › page arrows. **Hover shows a name tag** beside the icon ("Waveform", "Neon Pulse", "Chromatic Wave", "Dots"). The selected icon is highlighted. | 1:42, 3:21, 3:24 |
| R3 | **Pointer ray:** a dashed line from the brush-hand tip to the palette while it is aimed at the palette. | 3:24, 3:27 |
| R4 | **Two colour-picker modes:** an SV square with a hue strip, *or* a hue/saturation **wheel** with a brightness slider, switched by a small button. A **floating swatch chip** next to the panel shows the current colour live. **Recent-colour dots** sit along the bottom edge. | 1:48-1:52, 3:27 |
| R5 | **The brush hand is tinted with the current ink colour** (the controller outline turns yellow when yellow is picked). A **ring cursor** at the tip is sized to the brush. | 3:15-3:27, 5:42 |
| R6 | **Tools page:** eraser, straight edge, mirror, teleport (footprints), undo, redo, plus page arrows. | 2:00, 2:21 |
| R7 | **Teleport:** a parabolic arc from the hand to a **footprint marker** on the floor, with a blink to the new spot. | 2:00, 2:27-2:42 |
| R8 | **Mirror:** a grabbable widget (a square handle, crosshair plane lines and a "Mirror" label) that can be moved and rotated. Strokes are duplicated live across the plane. | 2:03-2:12 |
| R9 | **Two-handed world scale and rotate:** a **bar joins the two hands**, with a **scale silhouette** above it that shrinks person → dog → squirrel as you scale. An arrow shows the direction. | 2:15, 2:18 |
| R10 | **Showcase sketches.** The palette opens on a gallery of other people's sketches with a "Create new" tile (narration 4:06-4:19). The footage shows a floating island, a forest with fire, and a cactus in a pot with a snail, viewed at large scale. | 2:21-2:42, 4:03-4:27 |
| R11 | **Environments carry the mood:** Space (moon, Milky Way, nebula), Snowman (fog, snow), and a dark gradient. | 1:54-2:18, 3:15 |
| R12 | **Effect brushes look spectacular:** stars and smoke particles, fire, neon, and rainbow strokes with strong glow. This is the "wow" moment in almost every shot. | 0:54-1:30, 4:09, 5:33-5:51 |
| R13 | **Comfort and sharing:** "you can do this sitting down", plus "upload your creations straight to Google Drive" (save and share out). | 2:50, 2:32 |

## 2. How Plume compares today

| Ref | Plume today | Gap |
|---|---|---|
| R1 | A glass wrist palette **only appears when the off hand is raised palm-sideways**. It has 3 flat tabs (Brushes, Color, Tools), no floating title and no rotate animation. | **Large** for feel. |
| R2 | A 4×2 brush grid (3×2 with large targets) and page chevrons. No hover name tag. | Medium. |
| R3 | No pointer ray. Fingertip hover glow only. | Medium. |
| R4 | One mode (SV square + hue strip). The "recent" swatches are a **fixed list of 9 that never updates** (bug). No live swatch chip, no wheel mode, no eyedropper. | Medium. |
| R5 | A size ring and preview line at the tip. **The hand or cursor is not tinted** with the ink colour. | Small but high value. |
| R6 | Eraser and Mirror buttons exist but are **inert**. Straight edge and teleport are absent. Undo/redo work. | **Large; blocks release.** |
| R7 | No teleport. | Large in Full immersion. Passthrough doesn't need it. |
| R8 | No mirror. | **Large; blocks release.** |
| R9 | Two-fist grab works (move, yaw, scale), but **with no on-screen feedback**: no bar and no scale indicator. | Medium. |
| R10 | No showcase sketches are bundled (Icosa CC-BY candidates downloaded, picks pending). The Sketchbook is a separate SwiftUI window, not part of the in-scene palette. | **Large** for first impression. |
| R11 | All 12 environments are present, but they can **only be changed in the Studio window**. The palette's Environment button is inert. | Medium. |
| R12 | Shaders and bloom are ported, but **bloom may be invisible over passthrough** (RPL-08) and there is no MSAA. Audio-reactive brushes run on a synthetic 120 bpm feed. | Medium to large, and needs a headset check. |
| R13 | The .tilt file can be shared; **no glb/usdz export** and no snapshot. | Medium. |
| (thumbstick) | Brush size only changes through the palette slider. **No in-hand size gesture.** | Medium. |
| (haptics) | None. Sound cues only. | Platform limit unless controllers are used (see Phase 6). |

---

## 3. The plan

Effort: **S** ≤ 2 days, **M** 3-7 days, **L** 1-3 weeks (one engineer, sessions included).

### Phase 0: Get it on a headset (prerequisite, S-M)
Every feel number in `docs/polish.md` is a guess, and pinch arbitration is unverified.
1. Run the 13-item `docs/device-testing.md` checklist on a Vision Pro. Record a screen capture of each item so it can be compared side by side with the video above.
2. Check specifically:
   - pinch-to-paint latency and false-paint rate under `.systemConfirmed`
   - whether the palette summon gesture is reliable
   - bloom visibility over passthrough (decides how urgent RPL-08 is)
   - 90 fps with effect brushes
3. Fix the one failing simulator test and the stale docs (`CONTEXT.md`, `gap-analysis/README.md`, `device-testing.md`).

**Exit:** a short video of Plume in the headset doing the same things as the reference clip.

### Phase 1: Tools that block release (L total)
These are P0 in the PRD and the App Store checklist, and they are visible in every Tilt Brush tutorial.

1. **Eraser (M).**
   - Wire up the inert palette button as a tool mode.
   - Hit-test the brush tip against stroke bounding volumes, then segment distance.
   - Call the existing erase-by-key API in `PaintDocument.swift` and make it undoable.
   - Visuals: a red-tinted sphere cursor, and strokes highlight under the tip before deletion.
2. **Mirror (M-L).**
   - Single plane, with live duplication of strokes during drawing, reflected in StrokeKit.
   - A widget matching R8: a square handle, crosshair lines and a "Mirror" label. Grab it by pinching on the handle to move and rotate it.
   - Stored in the .tilt (upstream `SymmetryPose`). Start with a vertical plane in front of the user by default.
3. **Straight edge (M).**
   - Toggle on the palette. While pinched, draw a straight line from the start point to the tip, and commit on release.
   - Use the `straightEdgeModeEnabled` brush flag to exclude brushes that don't support it.
4. **Recent colours, done properly (S).**
   - Replace the fixed `Swatches.all` with a true most-recently-used list of 8 (FR-PNT-04).
   - Push a colour when a stroke is committed with it, not on every hue drag. Persist it.
5. **Recenter (S).** Wire up the inert palette Recenter button so it uses the Studio's "Place in front of me".

### Phase 2: Palette feel, the Tilt Brush identity (L)
This is what makes it *feel* like Tilt Brush instead of a settings panel on your wrist.

1. **A palette you can always reach (M).**
   - Add a "Palette: Always shown / Raise to show" setting, defaulting to *Always shown* once Phase 0 confirms it doesn't get in the way.
   - Always-shown mode keeps the palette floating above the off-hand wrist whenever the hand is tracked, at reduced opacity when not hovered.
   - Also offer **"Pin palette in space"**, which uses the existing Detach action. Tilt Brush lets you drop the panel and work two-handed.
2. **Panel prism and page titles (M).**
   - Swap the flat tabs for a 3-sided prism (Brushes / Color / Tools) that rotates about the vertical axis on a sideways pinch-drag. The drag already exists; only the transition animation is missing.
   - Draw a big floating page title beside the active face (R1).
   - Keep the tab buttons as a secondary affordance for accessibility.
3. **Hover name tags (S).** Show a label chip next to the hovered brush icon or tool cell (R2). Do this on every cell, including tools: it is the main way new users learn the icons.
4. **Pointer ray (S).** When the brush hand is within about 40 cm of the palette and aimed at it, draw a dashed ray from the fingertip to the hover point (R3). Hide it while painting.
5. **Ink-tinted hand cursor (S).**
   - Tint the tip ring, plus a soft glow on the brush fingertip, with the current colour (R5). It should change the moment a colour is picked.
   - This is the cheapest high-value item on the list.
6. **Brush grid to 4×3 (S).** Twelve per page, as in the reference: 4 pages for the 48 brushes instead of 6. Large-target mode stays 3×2.
7. **Colour picker modes and swatch chip (M).**
   - Add the hue/saturation wheel with a brightness slider as a second mode, with a mode-toggle button.
   - Add a floating current-colour chip beside the panel that updates live as you drag (R4).
   - **Eyedropper (S)** as a cell on the Tools page: pinch on a stroke to take its colour.
8. **Visual style decision (S, design).** Tilt Brush's line-art wireframe panel is iconic. Ours is glass. Option: keep the glass but add a thin bright outline and line-art icons. Either way, mock it and decide in the headset before coding.

### Phase 3: Moving around (M-L)
1. **World-grab feedback (S-M).**
   - While two-fist grabbing, draw a bar between the hands and a scale glyph above it (R9).
   - Use a size-comparison silhouette (person → cat → mouse, or the scale percentage) so users understand they are shrinking or growing the sketch. Show "100%" with a snap when passing 1:1.
2. **Teleport, Full immersion only (M).**
   - Off-hand pinch-and-hold aims an arc. A footprint marker shows on the floor, and releasing does a quick fade-blink move (R7). Snap-rotate 30° on a sideways flick.
   - In passthrough you walk, so the button hides there.
   - This also solves the "full immersion fades about 1.5 m from the start" limit: you teleport the scene instead of walking out of the boundary.
3. **Seated mode (S).** A setting that raises the floor and the scene origin so everything is reachable sitting down (R13). It can share the "Place in front of me" logic.
4. **Save the view pose (S).** Persist zoom and scene pose in the sketch (a known gap).

### Phase 4: First impression and content (M-L)
1. **Showcase sketches (M).**
   - Finish the pending Icosa CC-BY picks: 6-10 sketches with attribution, chosen for brush variety, especially effect brushes (R10/R12).
   - Bundle them in Release, and show them **in the palette** as a "Gallery" page or as the first view, with a "New sketch" tile, as the reference does.
   - Loading one should play the sketch draw-in animation from the finish pass.
2. **Environments on the palette (S-M).** Wire up the inert Environment button as a page of 12 thumbnails (R11), with a crossfade between skies.
3. **Effect brushes that land over passthrough (M-L).**
   - Halo depth for bloom (RPL-08), so neon, fire and light glow in mixed reality, not only in Full.
   - MSAA or alpha-to-coverage for the cutout brushes.
   - Check it in the headset against 5:33-5:51 of the reference.
4. **Real audio reactivity (M).** Microphone, or an app music player, driving the audio-reactive brushes. Keep the synthetic feed as a fallback.
5. **Onboarding update (S).** Extend the 3-step tour with "Pick a brush" (showing name tags) and "Try the mirror". Open a showcase sketch on first launch.

### Phase 5: Share it out (M)
1. **USDZ export (M)**, the natural format for Vision Pro: Quick Look, Messages, AR on iPhone. Strokes become meshes, with emissive approximations for glowing brushes.
2. **glb export (M)**, for parity with Tilt Brush and Icosa.
3. **Snapshot (S-M):** a camera tool that captures what the user sees, or uses the system capture flow, and saves to Photos.
4. Then the "upload" equivalent: Share Sheet to Files, Drive or AirDrop for the exports above.

### Phase 6: Controllers (strategic, L)
Hands-only input will never replace the trigger, thumbstick and haptics. visionOS supports PS VR2 Sense controllers and spatial accessories, and `Info.plist` already declares `GCSupportedGameControllers`. A controller profile would close several gaps at once:
- trigger pressure → stroke width and opacity
- thumbstick → brush size and panel rotation (exactly Tilt Brush's scheme)
- grip → world grab
- haptic ticks on palette hover and stroke start

Hands stay the default. Controllers become the "pro" mode.

Also consider an **in-hand size gesture for hands**: off-hand pinch plus vertical drag, or a thumb slide along the index finger on the brush hand. Prototype both in the headset and keep whichever has fewer false triggers.

### Later (parity, not core to the headset feel)
- Selection, grab, duplicate
- Repaint/recolour (the command already exists)
- Layers UI
- Guides and stencils
- Reference images and models
- Lights tool
- Per-brush stroke audio loops
- Ornament parity (ADR 0008)
- A settings page

These are tracked in `docs/gap-analysis/all-gaps.md`.

---

## 4. Suggested order and milestones

| Milestone | Contents | Why here |
|---|---|---|
| **M0: Proven on device** | Phase 0 | Nothing else can be tuned without it. |
| **M1: Release-complete tools** | Phase 1 (eraser, mirror, straight edge, recents, recenter) + Phase 2.5 (tinted cursor) + 2.3 (name tags) | Unblocks App Store review, and covers the items people look for first. |
| **M2: "Feels like Tilt Brush"** | The rest of Phase 2 + Phase 3.1 (grab feedback) + Phase 4.2 (environments on the palette) | The identity pass. Record a side-by-side with the reference video. |
| **M3: Wow on first launch** | Phase 4.1, 4.3, 4.5 + Phase 3.2-3.3 | Showcase sketches, glow over passthrough, teleport, seated mode. |
| **M4: Share and pro input** | Phase 5 + Phase 6 | Export, and the controller profile. |

**Acceptance test for every milestone:** someone who has used Tilt Brush picks up the headset without being told anything and can:
- pick a named brush and a colour
- draw a mirrored stroke
- erase it
- scale the scene
- switch environments
- open a showcase sketch

all within 3 minutes.

## 5. Open questions for the product owner
1. Should the palette be always shown or raise-to-show by default? (Decide in the headset during Phase 0.)
2. Keep the glass style or move toward Tilt Brush's line-art panel?
3. Is teleport wanted at all, given that passthrough is the default mode?
4. Should PS VR2 controller support go on the roadmap now (it shapes the size and pressure design), or after launch?
5. Final showcase sketch picks (6-10) from the 22 downloaded Icosa candidates.
