# Plume: Product Requirements Document (PRD)

| | |
|---|---|
| Status | Draft v0.2, 2026-10-09 |
| Owner | Product, 100visionapps |
| Inputs | [Content brief](00-content-brief.md) · [Interaction research](research/04-interaction-ui.md) · [Platform research](research/05-platform-research.md) |
| Downstream | [TDD](02-tdd.md) · [Roadmap](03-roadmap.md) · [Test plan](04-test-plan.md) |

Priority key:
- **P0:** MVP (Milestone M3, "MVP Alpha")
- **P1:** 1.0 (M4 Beta → M5 Release)
- **P2:** post-1.0

---

## 1. Problem and opportunity

Vision Pro owners have no deep, artist-grade 3D painting app. Tilt Brush is the reference for VR painting and has been open source (Apache-2.0) since 2021, but it runs only on Quest and PC (via Open Brush). Thousands of `.tilt` artworks exist.

Plume brings that experience to Vision Pro, designed around what the platform does best:
- painting in your real room through high-quality passthrough;
- pressure-sensitive Logitech Muse input;
- system-grade hand tracking;
- SwiftUI windows for everything that is not painting.

## 2. Goals and non-goals

### Goals
- **G1. Delight in 60 seconds.** Launch, pinch, paint glowing strokes in your room with no tutorial wall.
- **G2. Tilt Brush–grade brushes.** Faithful look and behavior of the shipping brush set: glow, animation, particles. Old sketches look the same.
- **G3. Compatibility.** Open and save `.tilt` files that Tilt Brush and Open Brush can open, without losing data.
- **G4. Native and comfortable.** 90 fps, low input latency, ergonomic hand use, accessible fallbacks.
- **G5. A pro path.** Muse and PS VR2 support, selection, stencils, mirror, straight edge, export to USDZ and glTF.

### Non-goals (1.0)
- Multi-user remote collaboration with spatial Personas. Not possible with CompositorServices; only nearby SharePlay is in P2.
- Google Poly, Drive, YouTube or Sketchfab integrations from the original.
- Desktop/2D "mono" modes, camera paths, video recording (P2), and in-app capture beyond snapshots.
- An iPhone or iPad version. A possible later viewer only.
- Reusing the Tilt Brush trademark or logo.

## 3. Personas

| Persona | Needs | Primary profile |
|---|---|---|
| **Maya, the new Vision Pro owner** | Wow in a minute, no learning curve, easy save and show | Bare hands, passthrough |
| **Jon, the VR artist** with years of Tilt Brush and Open Brush work | Brushes behave identically, files open, pro tools, precise input | Muse stylus or PS VR2, full immersion |
| **Priya, the designer or educator** | Quick spatial sketches, export to USDZ for Keynote and Reality Composer Pro | Hands, then Muse |

## 4. User journeys (P0)

1. **First launch.**
   1. The Studio window appears with "Start Painting".
   2. The immersive space opens in passthrough. A three-step onboarding shows how to pinch to paint, how to raise the other hand for the palette, and how to make two fists to move the sketch.
   3. The first stroke happens within 30 s.
2. **Paint.**
   1. Pick a brush and color on the wrist palette, pinch with the dominant hand to paint, and change size with the slider.
   2. Undo or redo, toggle mirror, use the eraser.
   3. Grab the world with two fists to move, turn or scale it.
3. **Save and return.**
   1. Autosave runs continuously.
   2. The Sketchbook window shows thumbnails. Open, duplicate, rename and delete are available there.
   3. Reopening a sketch restores it.
4. **Open an existing `.tilt`.** From Files or Share, the sketch opens in the immersive space with the correct brushes. Strokes play back as it loads (P1).

## 5. Functional requirements

Each requirement has an ID, a priority and acceptance criteria (AC). Test paths are in the [test plan](04-test-plan.md).

### 5.1 Painting core

| ID | P | Requirement | Acceptance criteria |
|---|---|---|---|
| FR-PNT-01 | P0 | Paint strokes with a dominant-hand pinch in the immersive space | A stroke starts within 1 frame of the system pinch; brush-tip lag ≤ 25 ms at 1 m/s (instrumented); no stroke starts when the pinch lands on UI |
| FR-PNT-02 | P0 | Stroke geometry matches Tilt Brush for the supported brushes | Golden-mesh tests pass (QA spec); visual parity against reference renders within threshold |
| FR-PNT-03 | P0 | Brush size control, with pressure from speed (hands, optional) or device pressure (Muse/PS VR2) | Size range follows each brush descriptor; hands default to constant pressure |
| FR-PNT-04 | P0 | Color picker (SV-H field and hue slider) plus recent swatches | 8 recent colors persist per user; colors survive save and load exactly |
| FR-PNT-05 | P0 | Brush picker with the curated MVP set; full set in P1 | MVP set = all brushes of the families ported by M3 (see roadmap); icons from the catalog |
| FR-PNT-06 | P0 | Undo/redo (palette and ornament), with hold to repeat | Unlimited within the memory budget, capped at 256 steps; undo of a stroke is instant (≤ 1 frame) |
| FR-PNT-07 | P0 | Eraser tool (sphere at the brush tip) | Erases touched strokes; undoable; feedback through sound and a visual tick |
| FR-PNT-08 | P0 | Single-plane mirror (symmetry) at the sketch center | Mirrored strokes are saved as normal strokes flagged `IsGroupContinue`; undo removes both |
| FR-PNT-09 | P0 | Strokes split automatically at Tilt Brush vertex limits | Long gestures produce multiple strokes; files load in Open Brush without truncation |
| FR-PNT-10 | P1 | Straight edge: line, circle, sphere, with snap | Port of `ParametricStrokeCreator`; snap with the other-hand pinch or a controller button |
| FR-PNT-11 | P1 | Four-way symmetry; a movable mirror widget; summon mirror | |
| FR-PNT-12 | P1 | Stencils (cube, sphere, capsule, ellipsoid) with magnetization | The brush snaps to the stencil surface within its magnet range |
| FR-PNT-13 | P2 | Audio-reactive brushes using the mic or app-played music | Brushes animate on beat; the mic permission prompt appears only on opt-in |

### 5.2 World and space

| ID | P | Requirement | AC |
|---|---|---|---|
| FR-WLD-01 | P0 | Two-fist world grab: move, yaw-only rotate, scale 0.1×–10× | Port of `TwoPointObjectTransformation`; a ground grid fades in; a scale readout is shown |
| FR-WLD-02 | P0 | Recenter (reset world transform) with a fade | Available from the palette and the ornament |
| FR-WLD-03 | P0 | Passthrough (`.mixed`) by default | Glow brushes stay visible over passthrough (composite policy, ADR 0006) |
| FR-WLD-04 | P1 | Environments (15 Tilt Brush presets) in `.progressive` and `.full` immersion | Sky gradient or cubemap, fog and lights match the preset; the Digital Crown controls progressive immersion |
| FR-WLD-05 | P1 | Pin the sketch to the room (WorldAnchor) | The sketch reappears in the same place after relaunch in the same room |
| FR-WLD-06 | P2 | Paint on real surfaces (plane detection as a stencil) | |

### 5.3 Input devices

| ID | P | Requirement | AC |
|---|---|---|---|
| FR-INP-01 | P0 | Bare hands: pinch paint, gaze+pinch and poke for UI, fists to grab | Works for left- and right-handed users (setting); tracking loss ends strokes cleanly |
| FR-INP-02 | P1 | Logitech Muse: tip and side-button pressure, haptics, buttons | Pressure maps to brush size and opacity curves; haptic ticks on detents |
| FR-INP-03 | P1 | PS VR2 Sense: the original Tilt Brush mapping (trigger paint, grip grab, stick size, face buttons undo/redo) | UI through our aim ray; haptics on events |
| FR-INP-04 | P0 | Handedness and grip-mode settings (fist or two-hand pinch) | Persisted |

### 5.4 Files and sketchbook

| ID | P | Requirement | AC |
|---|---|---|---|
| FR-FIL-01 | P0 | Sketchbook window: grid of thumbnails; new, open, duplicate, rename, delete | Lists 500 sketches with smooth scrolling (thumbnail byte-range reads) |
| FR-FIL-02 | P0 | Autosave; save on background; atomic writes | No data loss on force-quit after the autosave interval (≤ 10 s after the last change) |
| FR-FIL-03 | P0 | Open `.tilt` from Files, Share and "Open in" | Tilt Brush and Open Brush sample corpus loads; unknown brushes render as a fallback and round-trip unchanged |
| FR-FIL-04 | P0 | Save in a format Tilt Brush and Open Brush can open | Interop check each release (QA spec) |
| FR-FIL-05 | P0 | Complexity meter and load-time memory warning | Warn above the budget; never crash from an OOM on load |
| FR-FIL-06 | P1 | iCloud Drive sketchbook sync | Conflicts are resolved with a keep-both prompt |
| FR-FIL-07 | P1 | Export USDZ (Quick Look) and GLB | USDZ opens in Quick Look on visionOS and iOS; GLB opens in Blender and three.js |
| FR-FIL-08 | P1 | Reference images via the Photos picker or Files, placed in the scene | Grab, scale and toss to delete; saved in `ImageIndex` |
| FR-FIL-09 | P1 | In-app snapshot (UI-free render) to Photos | |
| FR-FIL-10 | P2 | Icosa Gallery browse, download and publish | |

### 5.5 Editing (P1)

| ID | P | Requirement |
|---|---|---|
| FR-EDT-01 | P1 | Selection tool; grab, move, scale or rotate the selection; duplicate; delete; toss to delete |
| FR-EDT-02 | P1 | Recolor, rebrush, repaint |
| FR-EDT-03 | P1 | Dropper (near, and remote via `selectionRay`) |
| FR-EDT-04 | P2 | Layers (Open Brush compatible); group and ungroup |

### 5.6 App, UX and accessibility

| ID | P | Requirement | AC |
|---|---|---|---|
| FR-APP-01 | P0 | Studio window plus ornament mirroring every palette action | All P0 actions reachable without hand tracking (VoiceOver, Dwell) |
| FR-APP-02 | P0 | Three-step onboarding, skippable, re-openable from Help | |
| FR-APP-03 | P0 | Settings: handedness, palette side, pressure mode, grip mode, glow-over-passthrough intensity | |
| FR-APP-04 | P0 | Acknowledgements (Apache NOTICE) | |
| FR-APP-05 | P1 | View-only mode (hide UI) | |
| FR-APP-06 | P1 | Playback on load (strokes animate in) | |
| FR-APP-07 | P2 | Nearby SharePlay co-painting | Two co-located devices see each other's strokes within 150 ms |

## 6. Non-functional requirements

| ID | Category | Requirement |
|---|---|---|
| NFR-01 | Performance | 90 fps sustained (or the system refresh rate) while painting in a 1M-vertex sketch on M2 Vision Pro; app GPU time ≤ 7 ms per frame |
| NFR-02 | Latency | Brush tip within 25 ms of motion (prediction at the presentation time) |
| NFR-03 | Load time | 200k-vertex sketch in < 1.5 s to first full frame; progressive display for larger ones |
| NFR-04 | Memory | Stay under the visionOS app memory limit (VERIFY) with a 3M-vertex sketch; complexity meter warns at 80 % |
| NFR-05 | Reliability | Crash-free sessions ≥ 99.5 %; atomic saves; corrupt files never crash the app (fuzz tests) |
| NFR-06 | Privacy | No data collection; hand, world and accessory data never leave the device; no third-party SDKs |
| NFR-07 | Accessibility | All P0 actions are available via SwiftUI with VoiceOver labels; Dynamic Type in windows; reduce-motion respected (no fades, shorter grids) |
| NFR-08 | Compatibility | Loads every `.tilt` from Tilt Brush 7.0+ and current Open Brush; saves files that Open Brush 2.x opens without warnings |
| NFR-09 | Comfort | No forced locomotion; recenter always available; respects system safety boundaries |
| NFR-10 | Localization | English at launch; all strings localizable (String Catalogs) |
| NFR-11 | Size | App ≤ 150 MB (brush textures about 20 MB, environments TBD) |

## 7. Release scope by milestone

| Milestone | Theme | User-visible scope |
|---|---|---|
| **M0 Bootstrap** | The project builds on the M4 | App shell opens in the simulator; PlumeLab renders a test triangle |
| **M1 First Light** | See a sketch | Open a bundled `.tilt` and see it in passthrough on device (static brushes) |
| **M2 First Stroke** | Paint | Hand painting with about 10 brushes; undo; save and load; palette v0 |
| **M3 MVP Alpha** | All P0 | Every P0 FR; about 33 or more brushes including glow and bloom; TestFlight internal |
| **M4 Beta** | P1 | Muse and PS VR2, selection, stencils, straight edge, environments, export, iCloud; TestFlight external |
| **M5 1.0** | Polish and ship | Perf, accessibility and localization pass; App Store submission |

## 8. Dependencies
- Apple-silicon Mac (M4) with Xcode 26.x; an Apple Vision Pro (M2 or M5) for development; a Logitech Muse and PS VR2 Sense controllers (M4 milestone).
- The upstream Tilt Brush checkout (`../TiltBrush`) for asset import and C# reference.
- Optional: a Windows PC running Open Brush or Unity to generate golden meshes and reference renders (QA spec).

## 9. Risks (product)

| Risk | Mitigation |
|---|---|
| Bare-hand painting feels imprecise | SPK-01 in week 1, One-Euro tuning, stencils, Muse support early in P1 |
| Glow brushes look washed out over passthrough | Composite policy plus `.systemDark` surroundings, user intensity slider, nudge to environments |
| Scope (full Tilt Brush parity is large) | Tiered brush families; P0 is a strict list; port, don't redesign |
| Trademark or App Review issues | No "Tilt Brush" in name or keywords; legal review (Q1) |

## 10. Open questions

| # | Question | Owner | Needed by |
|---|---|---|---|
| Q1 | Final product name and trademark clearance | Product + Legal | M3 |
| Q2 | Business model: paid, freemium (brush packs), or free | Product | M4 |
| Q3 | Bundle commissioned showcase sketches? Budget? | Product | M4 |
| Q4 | Default glow composite parameters over passthrough (from SPK-02) | Graphics | M2 |
| Q5 | Should P1 include Open Brush-only brushes (GUIDs not in the Tilt Brush catalog)? | Product + Graphics | M4 |
| Q6 | Icosa Gallery integration and its terms | Product | Post-1.0 |
