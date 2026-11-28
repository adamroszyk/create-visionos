# The finish pass (2026-10-11)

Seven details that move Plume from "works" to "feels made". Each one is small on its own and the point is that they add up: the palette
has weight, every touch answers with a sound, strokes start and end like brushwork, a saved painting wakes up instead of popping in, no
brush ever stalls, and the window looks like it belongs to the same product. Everything is on by default and has a switch where a person
could reasonably want it off.

**What is verified and what is not.** The maths, the state machines, the renderer paths and the audio graph are covered by tests that
run on the Mac (counts at the bottom). **Nothing here has been seen, heard or felt on a headset.** The numbers that decide how it feels
(spring stiffness, taper lengths, every sound's pitch and level) are by-eye and by-ear guesses, all gathered in one place per piece and
listed below, to be tuned after the first headset session (`docs/device-testing.md`, item 13).

| # | Detail | Where | Off switch |
|---|---|---|---|
| 1 | A palette that moves | `PlumeUI/PaletteMotion.swift`, `PaletteLayer.swift` | Reduce Motion |
| 2 | Glass finish and a colour-reactive accent | `PaletteSurface.swift`, `PaletteAccent` | none (look) |
| 3 | Spatial sound design | `PlumeUI/SoundCue.swift`, `CueSynth.swift`, `PlumeRender/Audio/SoundEngine.swift` | Studio > Paint > Sound effects |
| 4 | Ink taper | `PlumeInput/StrokeTaper.swift`, `StrokeController.swift` | Studio > Paint > Taper stroke ends |
| 5 | A sketch that draws itself in | `PlumeRender/Core/SketchReveal.swift`, `RenderEngine` | Reduce Motion |
| 6 | No stall on a brush's first stroke | `PlumeRender/Pipelines/BrushPrewarm.swift` | none (invisible) |
| 7 | A Studio window with a point of view | `App/Plume/Style/PlumeStyle.swift`, `StudioView.swift` | none (look) |

## 1. A palette that moves

The palette logic says what is true each frame (hovered, pressed, visible); a panel that snaps between those states reads as a debug
overlay. `PaletteMotion` (pure, deterministic, stepped once per frame with the frame time) turns it into smooth values:

- **The panel** is a spring: it rises 16 mm and grows from 88 % to full size over about a quarter of a second, a spring with 8 % overshoot (for an
  instant the panel is 1 % larger than at rest), and sinks away critically damped (no rebound) when it hides. `presenceFrequency 3.4 Hz`, `presenceDamping 0.62`, `awayScale 0.88`,
  `awayLift 16 mm`.
- **Hover glow** eases in over about 45 ms and out over 140 ms (`hoverIn`, `hoverOut`) and grows a millimetre out of the control.
- **Press** is a firm spring (6.5 Hz, damping 0.5): the control sinks 0.5 mm and the highlight overshoots on release, so a click leaves a
  brief afterglow instead of vanishing.
- **Reduce Motion** (the system setting, read by the app and sent to the palette in `PaletteModelState.reduceMotion`): no spring, no
  easing; the panel keeps its size and hover and press switch at once. The alpha fade `PaletteSystem` already applies stays.

Tested (`PaletteMotionTests`): settles at 30 to 240 fps, overshoot between 0 and 3 %, monotone rise and fall, glows dropped when finished,
another tab or page clears stale ids, a 30 s stall cannot fling a spring. `plume-render --palette out.png --motion 0.1` draws the
frame 0.1 s after the palette showed, with the same model.

## 2. Glass finish and a colour-reactive accent

The panel texture (rasterized from SwiftUI) was a flat dark card. It is now dark glass: a vertical falloff, a soft lamp-light at the top
and a rim that catches the light along the upper edge. And the highlight of a pressed control is no longer always blue: it takes the
**brush colour** (`PaletteAccent`: hue of the paint, saturation 0.45 to 0.85, value 1, capped at luminance 0.75 so the white icon on top
stays readable; greys and blacks keep the default blue). The Studio window uses the same accent for its tint and the wordmark gradient, so
the colour you hold is the colour of everything you touch. The accent cross-fades (150 ms) when the colour changes.

## 3. Spatial sound design

A bare-hand interface has nothing to push back, so it answers with sound. Every cue is synthesized (no audio files to license, ship or
keep in sync) from a few decaying sine partials in a glass-bell ratio (1, 2.76, 5.4) or a band-passed breath of noise, with a short attack
and a fade to exact silence. All pitches are one D major pentatonic scale, so any two cues together or in a row are consonant:

| Event | Sound |
|---|---|
| Palette shows / hides | a soft rising chord (D5 A5 D6) / a short falling pair |
| Fingertip finds a control | a very quiet high tick (throttled: a sweep over four controls ticks once) |
| Pinch lands | a low "thock" with a 4 ms click |
| Choose a brush | a bell on the note for **that brush** (its picker position modulo nine) |
| Choose a colour | a marimba-ish note from its **hue**: dragging along the hue strip plays a scale |
| Size slider | a tick at each of 16 detents, rising in pitch with the size |
| Page / tab | a band-passed swish sweeping up for next and down for previous / a short bell |
| Undo / redo | two falling / two rising notes |
| Save | three rising notes |
| Brush touches down / lifts off | a soft tap at the fingertip / a softer one |
| The space opens | a slow four-note swell |

Playback (`SoundEngine`): mono buffers on eight player voices into an `AVAudioEnvironmentNode` (HRTF), positioned where the control is
and heard from the head pose the renderer already tracks. All cues are rendered into a cache on a background queue when the engine starts,
so none is synthesized at the moment a finger touches a button. The audio session is `.ambient` (mixes with other audio, follows the
silent switch). It never raises: no audio route, an engine stopped by a route change, or the setting off just means silence.

Tested (`CueSynthTests`, `SoundCueDetectorTests`, `SoundEngineTests`): every cue is finite, between 0.05 and 0.30 peak, starts and ends in
silence with no DC offset and no click-sized jump, is deterministic, plays the note it should (Goertzel), sweeps the way it says;
the detector fires each cue once per event and throttles repeats; and a real `AVAudioEngine` rendering offline on the Mac produces
audible output that is louder in the left ear for a source on the left (and the right for the right, and follows the listener turning).
**What no test can say is whether it sounds good.** Levels are in `CueSynth.samples(for:)` (`peak:`), the throttles in
`PaletteCueDetector.minimumGap`. To judge them without a headset, play `docs/audio/ui-sounds-tour.wav` (14 seconds, stereo, best with
headphones: the palette is on your left and the brush on your right) or render a new one with `plume-render --sounds out.wav [--gain G]`,
which runs the real synthesis and spatializer offline. The tour peaks at 0.29 of full scale (-11 dBFS); palette cues measure about 1.3 to
1.5 times louder in the left ear and the brush taps 1.25 times louder in the right, as placed.

## 4. Ink taper

Strokes drawn with a pinch started and stopped at full width, which reads as a machine. With `StrokeTaper.soft` the first 1.4 cm of hand
travel ramps the pressure from 45 % to full (live, as you draw) and, when the pinch lets go, the last 2 cm ramps it down to 30 % (the
finished stroke is regenerated from its control points, exactly the way a saved sketch reloads, so what you see is what is saved).
Distances are hand travel, so it feels the same at any zoom. A tap shorter than 2 cm is a dab and keeps full pressure, so stippling still
leaves full dots; on a short stroke the ramps shrink so they never overlap by more than a little. The hand's own pressure (speed mode) is
kept underneath. Spray and particle brushes are only tapered at the start (their geometry is time-stamped live; regenerating would change
it). The pieces of a stroke split at the vertex limit taper only at the outer ends.

Tested (`StrokeTaperTests`, `InkTaperTests`): the ramps, the dab rule, short strokes, split pieces; a scripted hand paints and the
committed geometry equals the geometry regenerated from the saved control points, vertex for vertex, for a tapered stroke and a dab.

## 5. A sketch that draws itself in

A sketch is stored in the order it was painted, and the engine already streams its strokes in file order. A reveal paces that stream by
time (`SketchReveal`: 0.7 s plus 10 ms per stroke, at most 2.2 s, slow-fast-slow) and starts its clock when the painting is placed in the
room, so none of it plays while the headset is still finding the floor. It runs when a sketch is opened or restored, not when you come
back to a painting that is already there, never with Reduce Motion, and never in scripted runs (so simulator screenshots show the whole
painting). Nothing is toggled hidden: the strokes simply are not added yet, so undo state is untouched.

Tested (`SketchRevealMathTests`, `SketchRevealEngineTests`): the pacing maths, and the engine going from an empty room through
intermediate counts to the full sketch, reset cancelling it, no reveal meaning an immediate stream.

## 6. No stall on a brush's first stroke

A brush's shaders compile into pipeline states, and its textures decode from disk, the first time it is drawn. On the render thread that is
a dropped frame (or ten) at the exact moment of the first pinch with that brush. `BrushPrewarmer` builds them ahead of time on a utility
queue: the brush in hand first (urgently, whenever it changes), then the palette's first page, then the rest of the list. The pipelines
depend on the output's formats, which only the first rendered frame knows, so the work starts then.

Tested (`BrushPrewarmTests`): after a warm-up, drawing a stroke in each of eight brushes builds no new pipeline; asking again costs nothing;
a warm lookup is at least 20 times quicker than compiling; every pass of ten brushes across geometry families builds; and the whole
catalog warms up without an error. **How big the stall really is, honestly:** the 136 brushes share their shaders, so there are 66 distinct
pipelines, and on an M4 Max with Metal's shader cache already warm all 66 build in 214 ms (3.2 ms each), a visible but small hitch per
brush. A headset's very first launch has no shader cache and a slower GPU, so the real number there is unknown and probably several times
that; this moves all of it off the render thread, whatever it is.

## 7. A Studio window with a point of view

One `GroupBoxStyle` (`PlumeCardStyle`) applied at the window's root restyles every section, including the ones other files define: a
quiet small-caps title over generous space on a faint rounded surface with a lit rim. Around it: the wordmark in a gradient of the brush
colour, a tint that follows the paint, a **Saved** chip in the header that reflects the autosave (and bounces once when a save lands), a
primary Enter button that shows progress while the space opens, a status line that says what is happening in a sentence ("Pinch to
paint", "Painting...") with two chips for the hands instead of a block of footnotes, swatches that lift under the gaze and glow when
chosen, numbers that roll when they change, and the pinch-trigger setting tucked under Advanced. Reduce Motion turns the animations off.

## What was run

| Where | What | Result |
|---|---|---|
| Mac, PlumeCore | `PlumeUITests` + `PlumeInputTests` (motion, cues, synth, taper maths) | all green |
| Mac, PlumeRender | the whole suite, including the new offline-audio, taper, draw-in and warm-up tests | 455 tests, 0 failures, 5 skipped (as before) |
| visionOS simulator | the app's `PlumeTests` (94 tests, 7 of them new) | 1 failure, the existing `EditableSketchTests.testTheClockSurvivesTheSpaceReopeningAndANewController` (paint-trigger default), unrelated |
| visionOS simulator | the app running: the Studio window, the Paint and Scene cards, the first-launch tour with the Saved chip | `docs/polish-shots/studio-*.png` |
| Mac GPU | the palette at rest, mid-rise (0.06 s), and pressed with a red and a green brush | `docs/polish-shots/palette-*.png` |
| Mac | the sound tour rendered through the real engine, measured for level and left/right balance | `docs/audio/ui-sounds-tour.wav` |

Not run: anything on a headset; the simulator has no hand tracking, no real audio route to judge and no way to feel a spring, so the
palette's motion, the sounds' character, the taper's look in the room and the draw-in's timing remain to be judged there.

## Tuning knobs, in one list

| What | Where |
|---|---|
| Palette spring, easing, accent | `PaletteMotion` static constants, `PaletteAccent` |
| Every sound's pitch, decay and level | `CueSynth.samples(for:)` (`peak:`), `scale` |
| How often a sound may repeat | `PaletteCueDetector.minimumGap` |
| Taper lengths and strengths, the dab size | `StrokeTaper.soft`, `dabLength` |
| Draw-in length | `SketchReveal.duration(forStrokes:)` |
| Which brushes compile first | `RenderSession.warmBrushes(selected:picker:)` |

## Not done, on purpose

- **A continuous sound while you paint** (a breath that follows hand speed): the right sound for it cannot be chosen without hearing it.
  The two taps at touch-down and lift-off are in; the sustained layer is the next thing to add once the first cues are judged by ear.
- **Undo that dissolves** instead of popping: needs per-stroke alpha in the batched renderer, which touches all 136 brush shaders.
- **The app icon:** unchanged (it needs the owner's sign-off, `docs/release/asc-checklist.md`).
