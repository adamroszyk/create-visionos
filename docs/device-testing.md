# Testing Plume on a Vision Pro

State as of 2026-10-10: **pinch-to-paint on a blank canvas, textured brushes with glow, and viewing/painting over sample sketches.**
It is still an early build; `docs/gap-analysis/README.md` lists everything missing compared with Tilt Brush.

## What you will see
1. The **Studio** window (SwiftUI): Enter/Leave pinned at the top; live status; the **brush picker** (a 4 x 3 icon grid in Tilt Brush's
   order, 4 pages, opens on page 2 with Light selected), size slider (cm readout), colour swatches and system colour picker,
   painting hand, undo/redo, a canvas section (new blank canvas, or a sample sketch to paint over), immersion
   (Passthrough or Full) and a foveation toggle.
2. **Enter** asks for the **hand tracking** and **world sensing** permissions the first time. Both are needed: without world sensing
   the system shows no frame (no head pose), and without hand tracking you cannot paint.
3. In the space, hold your painting hand (right by default) up in front of you. You see a **size ring** (its diameter is the real
   brush width) and a **preview line**: the brush's own look as a short tapering trail. **Pinch thumb and index finger to paint;
   release to end the stroke.** Undo/redo are Studio buttons.
4. Brushes draw with their own textures: cutout brushes (Marker, Ink, OilPaint, Paper...) have ragged edges, particle brushes (Smoke,
   Snow, Bubbles, Embers, Stars, Dots) are sprites, and Light and the other glow brushes bloom (white-hot core, coloured halo).

Not done yet (see the gap analysis): the hand-anchored palette and spatial colour picker, the animated ribbon brushes (Fire, Streamers,
Comet...), real lighting and relief, eraser, mirror, selection, world grab, saving/loading/sketchbook, export, environments, audio,
onboarding.

## Install and run
Signing uses your Apple Development team through `Config/Local.xcconfig` (gitignored; `DEVELOPMENT_TEAM = ...`).

```bash
xcrun devicectl list devices
```

```bash
make run-device DEVICE_ID=<the Vision Pro's UDID>
```

`run-device` builds, installs, launches with the console attached and streams the app's log lines (`[session]`, `[layer]`,
`[render]`, `[compositor]`, `[tracking]`, `[paint]`). Developer Mode must be on, and the headset must be worn for frames to render
(the layer stays paused otherwise).

Launch arguments (after `--`): `-PlumeSketch <name>`, `-PlumeBrush <durable or display name>`, `-PlumeImmersion mixed|full`,
`-PlumeAutoEnter YES`, `-PlumeFoveation NO`, `-PlumeFullDepth NO` (turns the full-immersion depth fix off, to compare; see below).

## What to check on the headset
These cannot be verified without a worn headset; the Mac renderer and the simulator already work.
1. **A frame appears at all** (status: "head: tracking · hands: tracking"). A red status line means a permission was denied:
   Settings > Privacy & Security > Hand Tracking (and World Sensing) > Plume.
2. **Painting feel:** the ring follows your hand, a pinch draws, release ends the stroke. Thresholds are 1.8 cm engage / 3.2 cm
   release (`HysteresisConfig.pinch` in `PlumeInput`; `PaintSettings` can override). Report if it is too sticky or too eager.
3. **The "raised hand" guard** (only with *A stroke starts when: Hand tracking only*): a pinch only starts a stroke when the pinch point
   is in front of you and above chest height. The default, *System pinch*, replaces it: see "Hand palette and UI pinches" below.
4. **Brush look:** switch brushes and sizes (the preview line and ring should change clearly). Try Marker, Ink, Light, Smoke, Snow.
5. **Full immersion shows every brush (check this first):** paint with Light, then with Marker, in Full. Both must show, and the
   backdrop is the dark blue-black clear colour, not the system's pure black. The compositor clips pixels at depth 0 (the far
   plane), and the 20 additive brushes write no geometry depth, so in Full they used to vanish and only the opaque brush cursor
   near your hand showed. The fix gives additive pixels their glow depth and the empty backdrop a far depth (renderer-spec
   4.7/5.3, `FullImmersionDepthTests`). If Light is still missing, relaunch with `-PlumeFullDepth NO` to confirm the two builds
   differ, and report what you see in each.
6. **Glow over passthrough (important):** in Passthrough, Light's white core should be visible, but its **halo is probably invisible**
   (halo pixels get alpha but no valid depth, so the compositor drops them; fix is task RPL-08). In Full immersion the whole halo shows.
   Report what you actually see; this decides how to build RPL-08.
7. **Performance:** bloom and textures add GPU work. Open the *NeonPulseDense* sample (1,072 strokes) and paint over it; report
   smoothness. A brush's texture loads on first use, so the very first stroke with a new brush may hitch once.
8. **Foveation** is on by default. If the image looks wrong, turn "Foveated rendering" off, leave and re-enter.
9. **Paint over a sample sketch**, then Undo: the strokes you painted undo; the sketch's own strokes cannot be erased yet (no eraser).
10. **Scenes** (Studio window, "Scene"; details in `docs/environments.md`). Not yet verified on a headset, so please look at:
    - Choose **Dress Form**, Enter in *Passthrough*. A dress form, seated on its metal stand, should stand on your real floor about
      half a metre ahead of where you entered, facing you, in even neutral light with a soft shadow on the floor; nothing else of the
      scene (no sky, no stage). Tap **Place in front of me** to move the room 1.2 m ahead of where you now look. Paint around it and
      walk around: the strokes and the form stay together. Try **Snowman** and **Space** too (a snowman, and the Moon floating at head height).
    - If a prop floats at head height or sinks below the floor, or the shadow is missing, the floor height or depth is wrong: send the
      log lines `floor found at world y = ...` (plane detection found the floor) or their absence (the renderer then estimates it
      from your eye height).
    - Enter in *Full*: dusk sky, a stage with the form on it, mountains on the horizon, faint dust motes, fog. Check Snowman (snow falling
      past you, white hills) and Space (the Milky Way, stars around you, the moon). Switch scenes with the picker: the scene should fade
      through black (0.5 s each way) and the strokes should relight. If any scene's sky is missing (black or flat), the compositor is
      dropping it: tell us which.
11. **First-run tour** (`docs/release/asc-checklist.md`): delete the app (or launch with `-PlumeResetOnboarding YES`), open it, and check:
    - The Welcome card shows glowing ribbons; **Start painting** shows what the permissions are for, then enters the space and the system
      permission prompts follow. **Skip** and **Skip tutorial** work at every point.
    - Step 1 completes itself on your first pinch-stroke, step 2 when you raise the other hand (the palette opens), step 3 when you pick a
      scene; each shows a green "done" banner before moving on. **Help > Replay the tutorial** shows it again.
    - If hand tracking is denied the card says so and **Open Settings** opens the app's settings.

12. **Zoom, nest and saving** (new; none of it has been seen on a headset yet):
    - **Fists:** make a fist with each hand in front of you. The Studio status should say "Holding the painting with both fists." Spread the
      fists apart: the painting grows about the point between your hands. Move them: it follows. Open both hands to let go. The
      environment (the Dress Form, the sky) must not move or scale. Painting must stay off while both fists are closed, and a normal
      pinch must never read as a fist. If the fists never register or fire by accident, tell us what your hands were doing:
      the thresholds are `HysteresisConfig.fist` (curl 0.75 engage, 0.55 release) and `HandPose.fistCurl`.
    - **Buttons:** Studio > Zoom. Zoom in twice, paint a small detail, zoom out: the detail is small, and strokes painted while zoomed
      in are as thick in the room as the brush size says.
    - **Nest:** zoom in until a spot fills your view, tap **Nest here**. The picture now contains copies of itself. Turn on **Auto zoom**
      and watch for a seamless loop with no jump when a level passes. Paint while it runs: the stroke should show in every copy.
      Report frame rate with 8+ levels in Full and in Passthrough.
    - **Saving:** paint, wait 5 seconds, quit the app from the app switcher, reopen: the painting is back (Studio > Canvas > My sketches
      lists it, and Files > On My Apple Vision Pro > Plume > Sketches has the `.tilt`). A nested picture comes back nested. In Files, tap a
      `.tilt` (from Tilt Brush or Open Brush, copied to the headset) and choose Plume: it opens as a copy.
    - **Help > Copy diagnostics**, then paste somewhere: the report should read cleanly and contain nothing you painted.

13. **Finish pass** (new; none of it has been felt or heard on a headset yet; `docs/polish.md` explains each piece and its tuning knobs):
    - **Palette motion:** raise your other hand. The panel should rise a hair and settle (a spring, about a quarter of a second), not blink
      on. Point at controls: the glow eases in and out, a pinch sinks the control and it springs back lit for a moment. The highlight colour
      follows the brush colour (pick red: red highlight; pick white or black: the usual blue). With Reduce Motion on (Settings >
      Accessibility > Motion) none of the spring or easing should happen: the panel just fades.
    - **Sounds:** with the volume up, raising the palette, moving over controls, pinching, choosing a brush or colour and undoing should each
      sound, from where the control is (turn your head: the sound stays at the palette). Every brush has its own note; sliding along the
      colour hue strip plays a scale. **Tell us whether anything is too loud, too frequent or annoying**: the levels are guesses
      made without hearing them (`CueSynth.swift`, the `peak:` of each cue). Studio > Paint > Sound effects turns all of it off.
    - **Stroke taper:** paint a long line with Marker or Ink: it should start thin, swell within about a centimetre and thin out as you
      let go. Tap once with the brush: a full-size dot, not a thin one. Studio > Paint > Taper stroke ends turns it off. Spray and
      particle brushes (Smoke, Snow, Stars) are not tapered at the tail.
    - **Draw-in:** open a saved sketch (Studio > Sketchbook, or quit and reopen the app with a painting in it): the painting should
      draw itself in over one to two seconds, in the order it was painted, once it is in front of you. With Reduce Motion it appears at once.
    - **No stall on the first stroke:** switch to a brush you have never used (Fire, Electricity, a textured one) and paint at once. The first
      stroke should start without a hitch. If it does hitch, note which brush; the compile list is in `RenderSession+Finish.swift`.
    - **Studio window:** the cards, the wordmark colour and the Enter button follow your brush colour; the small "Saved" chip in the header
      shows the autosave; Studio > Paint > Advanced holds the pinch-trigger setting.

14. **Logitech Muse stylus** (new 2026-10-13; `Tracking/MuseStylus.swift`, `Paint/StylusSource.swift`; unit-tested on the Mac with a
    scripted pen, never run with a real one). Pair the Muse in Settings, then open the space:
    - The first time, a permission prompt for accessory tracking appears. The Xcode console (`stylus` log) says "tracking stylus ...".
    - The ring moves to the **pen tip** (not your fingertip). If it sits at the grip or points the wrong way, the "aim" location
      assumption is wrong: note where it is.
    - **Press the tip on a table** and draw: a stroke, thicker the harder you press. **Squeeze the middle button** and draw in the air:
      the same, the squeeze is the pressure. A pen resting on the table must not paint (engage force 0.06).
    - You feel a short **tap** in the pen when a stroke starts and a lighter one when it ends.
    - While the pen is tracked a **pinch does not paint**; put the pen down (or let it lose tracking) and pinching paints again.
    - The palette still opens on your other hand. The two-fist grab is off while the pen is tracked (by design).
    - If the pen paints nothing at all, the Game Controller opt-in may not reach the immersive space (visionOS 26.2+ routes the Muse
      to SwiftUI by default): report it.
    - **Settings > Stylus** (`App/Plume/Stylus/`; also in the session bar's Settings panel while painting): with no pen it shows
      "No stylus" and the pairing steps; with the Muse on it shows its name and "Connected · tracks while you paint" (in the
      space: "tracked" / "not in view"). The **Pressure** bar moves as you press the tip or squeeze the middle button.
      **Calibrate pressure…**: a light hold, then a firm hold (3 s each, counted only while pressed), a tap between steps; after
      it the light press reads low but above zero and the firm press reads 100%. **Tip offset** moves the painting point along the
      pen (set it if strokes start away from the tip). **Test haptics** taps the pen. **Paint with the stylus** off: pinching
      paints even with the pen in hand. Settings persist across launches (`PlumeStylusCalibration` in UserDefaults).

## If something is wrong
- Logs: `make run-device` (above). The first render line reports layout, views, drawable size, formats, rate maps, whether a head
  pose was available and how many materials loaded.
- Simulator: the same app runs in the visionOS simulator (`Plume Vision Pro`); it has no hand tracking, so only the UI, canvas,
  brushes on sample sketches, and rendering can be checked there.
- Mac: `make render SKETCH=... OUT=out.png ARGS="--stereo --mixed"` renders a `.tilt` offscreen with the same engine;
  `swift run plume-render --paint out.png --brush Light [--hover] [--no-bloom]` runs a synthetic hand through the real stroke
  controller (add `--hover` to see the size ring and preview line).

## Known gaps and decisions
- **Full immersion fades to passthrough when you walk away.** This is the visionOS safety boundary, not a Plume bug: in a Full
  space the system fades the experience out about 1.5 m (some reports say about 1 m) from where your head was when the space
  opened, and walking back or recentring restores it. An app cannot turn it off (Apple Developer Forums thread 813585). Passthrough
  (mixed) has no boundary, so use it to walk around a painting. Recentre or re-enter to move the origin.
- **Portal (progressive) immersion is not offered**: CompositorServices aborts if a space supports it and frames are presented without
  the portal render-context mask (renderer-spec 4.7/5.5).
- **Everything is drawn double-sided and single-sample** (no MSAA, cutouts use discard, so edges alias). Lighting is a placeholder
  half-Lambert for lit brushes; no specular or relief yet.
- **Saving is basic:** the sketch autosaves to Documents/Sketches (3 s after the last change, on leaving the app) and reopens at
  launch. The **Sketchbook** window (Studio "Sketchbook" button, or the grid button on the palette's Tools tab) lists them as 3D dioramas with open, save a copy, rename, share and delete (30 days in Recently Deleted): headset checklist in `docs/sketchbook.md`. The view (zoom, position) is not saved.

## Gallery and spatial letters (features 11 and 12, 2026-10-19)
Built and unit-tested on the Mac (`swift test` in PlumeCore: IcosaClient on fixture JSON, credit and letter metadata,
replay schedule; PlumeRender `SketchRevealTimedTests`); the app compiles for the visionOS simulator. Nothing below has been
seen on a headset or run in the simulator yet.

**Gallery (Sketchbook > Gallery)**
1. Before opening the Gallery tab, watch the network (Settings > Privacy > App Privacy Report, or a proxy): Plume makes no
   request at launch, in Home, My Sketches or Samples.
2. Open the tab: a grid of Icosa thumbnails loads (most liked first). Search "dragon", change the order, scroll to "Show more".
3. Select a sketch: title, artist, licence link and "On Icosa Gallery" open in Safari. "Report" opens the sketch's Icosa page;
   confirm there is a way to report from there (if not, the link target must change before review).
4. "Hide artist": every card by that artist disappears and stays hidden after relaunch; the menu's "Show hidden artists again"
   brings them back. Toggle "Hide brands and franchises" and search "pokemon" or "star wars" to see it work.
5. "Save to My Sketches": the sketch appears in My Sketches; its detail shows the credit line, the source and licence links.
   Duplicate it: the copy shows the same credit. Copy a Sample to My Sketches: the copy shows the sample's credit too.
6. "Open to paint over": it opens in the painting space; paint a stroke; the autosaved file in My Sketches shows the credit.
7. Airplane mode, then open the tab: an offline message and "Try again" appear, nothing crashes. A big sketch (over 64 MB)
   is refused with a message.

**Letters**
1. In My Sketches (or Samples) choose a sketch, "Send as letter…", type a message and a name, "Make letter", "Send…": the
   share sheet offers Messages, AirDrop and Mail, and the attachment is named `<sketch>.plumeletter`.
2. On a second Vision Pro (or the same one, from Files or Messages), open the letter: Plume opens (cold launch and while
   running), the painting space opens by itself, the card above the main window shows "A letter from <name>" and the message.
3. The painting draws itself in stroke by stroke in the order it was painted, between 8 and 30 s; long pauses in the original
   do not stall it. Particles and animated brushes look right while it plays.
4. "Replay" plays it again from the start. "Keep" adds it to My Sketches and turns into "Kept"; painting afterwards saves into
   that copy. Close the card with the X.
5. Open a `.plumeletter` in another Tilt-compatible path (Files "Open in" Plume as a plain file) and an older Plume build: it
   still opens as a sketch. Reduce Motion on: the replay still plays (it is the content of the letter).
6. Not built yet: placing the letter on the nearest table (needs workstream A's surfaces), a "Send as letter" entry in the
   palette's Save menu, and an immersion transition of its own.

## Reference images (feature 13, 2026-10-19)
Built: `PlumeRender/UI/ReferenceImageLayer.swift` (canvas-space quads after the composite, depth-tested, not bloomed),
`Paint/ReferenceImageGrab.swift` (place, hold, two-hand scale), `TiltFormat/ReferenceImageFiles.swift` (image files in the
`.tilt` zip at `Media Library/Images/<name>` plus `ImageIndex`), the Studio's Tools panel > "Reference images"
(`App/Plume/ReferenceImages`). Verified on the Mac only (PlumeRender `ReferenceImageRenderTests`, core
`ReferenceImageFilesTests` and `SketchReferenceImageTests`); the app compiles for the visionOS simulator. Nothing below has
been seen on a headset.

1. Studio > Tools > Reference images > "Add from Photos": pick a normal photo. With the space open it appears about 0.8 m in
   front of you at eye height, 40 cm tall, upright, not mirrored, facing you. Add one with the space closed, then open it: it
   appears in front of you then.
2. Pick a spatial photo (taken on Vision Pro or iPhone 15 Pro and later): the note "Spatial photo: showing the left image"
   shows and the image is sharp, not a side-by-side pair.
3. "Add from Files": a PNG with transparency keeps its transparent parts; a HEIC and a JPEG import.
4. Hover the fingertip near the image: a light blue frame appears. Pinch on it (within about 6 cm): it follows the hand and
   turns with it; no stroke is painted. Release: it stays. Judge the feel: lag, jitter, the grab distance.
5. While holding it, pinch with the other hand and spread the hands: it grows; bring them together: it shrinks (5 cm to 6 m).
   Check that this second pinch does not also press a palette button.
6. The opacity slider fades it live; paint a stroke behind and in front of it: the stroke in front hides it, the one behind
   shows through at low opacity. Check sharpness at 0.5 m and 2 m (mipmapped, 2048 px longest side).
7. Pin it: a pinch on it now paints instead of moving it. Unpin. "Bring in front of me", "Flip" and "Delete" work.
8. Two fists move and zoom the painting: the image moves and scales with the strokes. Nest and auto zoom: the image stays at
   the top level only (it is not drawn per nest level).
9. Mixed immersion: the image shows over passthrough with its opacity; Full immersion: it shows over the environment.
10. Autosave, quit, relaunch: the image comes back where it was, with its opacity and pin. Open the `.tilt` in Files (unzip a
   copy from byte 16): `Media Library/Images/<name>.jpg` and `metadata.json` `ImageIndex` are there. Open it in Open Brush
   with the file copied into its Media Library/Images folder: the image appears in the same place.
11. Not built: toss to delete, the dropper sampling the image, undo for image changes, a palette button (the Studio has it),
   sharing images over Paint Together.

## Room: occlusion, Pin to room, Surface paint (features 1, 2, 3, 2026-10-19)
Built: `PlumeRender/Frame/RoomOcclusionPass.swift` + `Shaders/RoomOcclusion.metal` (ADR 0014), `Tracking/RoomTracking.swift`
(scene reconstruction meshes, walls, WorldAnchors), `Core/PlacementProbe.swift`, `Paint/StrokeController+Surface.swift`,
PlumeInput `RoomGeometry` and `SurfaceProjection`, StudioKit `PlacementBook` (`placements.json` in Application Support/Plume),
`App/Plume/Room`. Verified on the Mac only (`RoomOcclusionTests`, `SurfacePaintTests`, `SurfaceProjectionTests`,
`PlacementBookTests`); the app compiles for the visionOS simulator. The simulator has no scene reconstruction or world anchors,
so none of this does anything there. Nothing below has been seen on a headset.

1. First launch: the world-sensing prompt now also covers the room mesh. With it allowed, Help > Copy diagnostics / the log
   shows `ARKit session running with 4 provider(s)` (world, hands, planes, scene reconstruction).
2. Occlusion: mixed immersion, paint a long stroke that passes behind a sofa, a door frame or round a corner. The part behind the
   real object disappears and passthrough shows the object. Check: the edge quality (reconstruction is coarse), lag when you
   move the object or your head, thin objects (chair legs) that do not occlude, and whether pixels where only the mesh is
   (alpha 0, depth written) show any shimmer, halo or reprojection artefact. Settings > Room > "Hide paint behind real objects"
   off: everything shows again at once. Launch with `-PlumeRoomOcclusion NO` to compare. Full immersion: no occlusion.
3. Occlusion push-back: paint flat on a table with Surface on (step 6); none of it may disappear into the table. If some does,
   `RoomOcclusionPass.defaultPushBack` (2 cm) is too small; if paint hides too late behind objects, too large.
4. Pin to room: open a saved sketch (or paint until it saves), session bar > pin button (pin icon). It turns filled. Leave the
   space, re-enter: the painting comes back at the same place within about 2 cm. Quit the app, relaunch, open the sketch: same.
   Measure the offset against a real reference point.
5. Pin, then move the painting with two fists and let go: it re-pins at the new place (re-enter to check). Recenter (palette
   or Environments "Place in front of me"): the pin is removed (the button goes back to outline).
6. Surface: session bar > Surface (layers icon) or Tools > Paint > Surface. Hold the fingertip within 4 cm of a table: a ring
   lies on the table under it with a dashed line to the fingertip. Pinch and draw: the stroke lies 2 mm above the table, ribbon
   brushes (Marker, Ink, Flat) lie flat on it, and pushing the hand into the table keeps it on top. Lift more than 10 cm: the
   rest of the stroke is free. Repeat on a wall (planes need a moment to be detected) and on a cushion or bowl (room mesh).
   Judge the 4 cm reach and the 10 cm hold for feel. Castle brushes ignore Surface and land as before.
7. Pin in one room, open the sketch in another room: the Settings > Room footer says "Pinned somewhere else" after about 2 s
   and the painting opens in front of you. Back in the first room it returns to its pin. Sketchbook: the saved sketch's card
   shows a small pin while its anchor is tracked in this room.
8. Not built: the palette button for Pin and Surface (the Tools page has no free slot; window twins only), re-pinning after a
   zoom change (only a grab re-pins), pins following a sketch rename, shared anchors for Paint Together.

## Select, move, duplicate, delete and layers (features 5 and 6, 2026-10-19)
Code: SketchModel `EditCommands.swift`, `SketchLayers.swift`, `StrokeSelection.swift` (and `TransformStrokesCommand`),
PlumeInput `SelectionGrab`, PlumeRender `Core/SelectionRuntime.swift`, `Paint/StrokeController+Select.swift`,
`Geometry/SketchLoader+Regenerate.swift`, `brushSelectionTint` in `Shaders/PlumeBrushCommon.h`, `App/Plume/Editing`
(ADR 0015). Verified on the Mac only (`EditingTests`, `SelectionGrabTests`, `PaletteEditingLayoutTests`,
`SelectionRenderTests`, `SelectProbeTests`); the app and its tests compile for the visionOS simulator (app tests not run).
Nothing below has been seen on a headset.

1. Palette > Tools: a fourth row (Select, Duplicate, Delete, Select All); the panel is taller (140 x 204 mm). Check that the
   bottom row is still easy to reach and the panel does not clip against the wrist or hide the hand.
2. Select: pinch and drag through two or three strokes. Each one the fingertip passes (within the ring) gets a light blue
   tint and a box appears around the selection. Judge accuracy: thin strokes, strokes behind others, fast drags.
3. Pinch on empty space (away from any stroke and outside the box): the selection clears.
4. Grab: pinch inside the box and move/turn the hand: the selection follows rigidly; let go: it stays there, one Undo puts
   it back, Redo moves it again. While the other hand also pinches, spreading the hands scales it (Tilt Brush two-hand
   scale). Judge the feel: lag, jitter, whether rotation about the fingertip feels natural, and whether a pinch meant as a
   grab sometimes starts a new path-select instead (box margin is 1 cm or the ring radius).
5. After letting go, the strokes must not flicker or jump (the new geometry replaces the old within a frame or two). Watch
   for a blank frame on a large selection (hundreds of strokes).
6. Duplicate: copies appear in place and become the selection; grab them away. Delete: the selection is erased (Undo
   restores it). Select All picks every visible, unlocked stroke and switches to the Select tool.
7. Studio session bar > Tools: the tool picker has Select; Select All / Duplicate / Delete buttons and the count work the
   same as the palette.
8. Layers: session bar > Layers (stacked squares). Add a layer (it becomes active, highlighted); paint: the stroke is on
   it. Hide it (eye): its strokes vanish; the eraser and Select ignore them. Lock another layer: its strokes show but cannot
   be erased or selected. Rename (long-press > Rename), Merge Down, Delete (choose Move Strokes to Main Layer or Delete
   Strokes Too; Undo restores either), drag to reorder in Edit mode (the main layer stays at the bottom).
9. Palette > Scene: the bottom row shows the active layer's name with an eye; the chevrons step through layers, the middle
   button shows/hides the active layer.
10. Save, leave, reopen the sketch (and open it in Open Brush if available): layer names, order and visibility are kept;
    lock and the active layer come back in Plume. A sketch from Open Brush with layer transforms opens with its strokes in
    place (the transforms are baked into the points, ADR 0015).
11. Known gaps: SharePlay (Paint Together) does not share moves, duplicates or layer changes; a moved stroke's old GPU range
    is not reclaimed until compaction (RND-27); selected strokes cast no floor shadow while selected; the selection box has
    no handles.

## See-through smudge fix (2026-10-19)
Seen in the 12:12 recording of 2026-10-19 (about 33-40 s): with the hand palette up and a Castle/Kit brush selected, a huge see-through ghost castle with staircase edges filled the view, and the cursor rings looked pixelated.
- **Cause:** the Castle preview (`appendCastleGhost`) followed the drawing hand right up to the eyes while it reached for the palette. See-through blends (premultiplied, alpha blend) wrote no depth and no glow distance, so in mixed immersion `fs_glow_depth` could only guess their depth from the coarse halo pyramid, and the compositor dropped the pixels it couldn't place.
- **Fix:** see-through blends now write their glow distance (`BlendPreset.writesGlowDistance`, min blend) and `fs_glow_depth` gives their pixels that exact depth. The preview hides while the fingertip hovers the palette, the palette holds the pinch, or the tip is within 25 cm of a visible palette (`StrokeController.handIsAtPalette`). The regression test is `SeeThroughDepthTests`.
- **Check on the headset:**
  - [ ] Select a Castle piece, raise the palette and reach for it: no preview near the palette, no ghost.
  - [ ] Cursor rings and soft or see-through brushes have clean edges over passthrough.
  - [ ] Light/Neon halos still look as before.
