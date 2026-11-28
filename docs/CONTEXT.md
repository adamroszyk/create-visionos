# Plume: engineering context (read this first)

This is a one-page baseline for anyone, human or agent, working on Plume. Decisions here are settled. Changing one needs a new ADR in `docs/adr/`.

## What Plume is
- A native **Apple Vision Pro** 3D painting app.
- A rewrite of Google's open-source **Tilt Brush** (Unity 2018, C#, Apache-2.0). The upstream reference clone is at `../TiltBrush`.
- It reads and writes `.tilt` files compatible with Tilt Brush and Open Brush.
- Codename "Plume"; the product name is still to be decided. We must not use "Tilt Brush" as a name (see `legal-and-licensing.md`).

## Settled decisions
| # | Decision | Where |
|---|---|---|
| D1 | Native Swift rewrite, not a Unity/PolySpatial port of Open Brush | ADR 0001 |
| D2 | Renderer: **CompositorServices + Metal** in an `ImmersiveSpace`, supporting `.mixed` (default), `.progressive` and `.full` immersion. RealityKit may only be used for an optional shared-space viewer (P2). | ADR 0002 |
| D3 | Canvas space keeps **Unity conventions**: left-handed, +Z forward, 1 unit = 10 cm. A single reflection `S = diag(1,1,-1)` at the canvas root converts to visionOS. | ADR 0003 |
| D4 | **No Satin dependency.** We borrow its MIT patterns: frame loop, layered/amplified stereo, post pass. | ADR 0004 |
| D5 | Own minimal ZIP codec (`MiniZip`). `.tilt` zip offsets are relative to byte 16. | ADR 0005 |
| D6 | The brush scene renders in **gamma space** into an `rgba16Float` HDR target, then bloom, then hard clip, then gamma→linear (P3), then premultiply in a final composite. Mixed immersion uses a **composite policy**: additive glow must carry alpha > 0 and valid depth, otherwise it vanishes over passthrough (to be verified in spike SPK-02). | ADR 0006 |
| D7 | **Input** is one logical `InputFrame` (mirrors Tilt Brush `SketchCommands`), fed by: ARKit hands (`handAnchors(at:)`), `onSpatialEvent` (gaze+pinch with `trackingAreaIdentifier`), GameController (PS VR2 Sense, Logitech Muse `GCStylus`) plus ARKit `AccessoryTrackingProvider`, and a record/replay source for the simulator and CI. | ADR 0007 |
| D8 | **UI split:** a small Metal-rendered palette on the non-dominant wrist (visionOS 26 tracking areas give system hover), plus SwiftUI windows and ornaments for everything list- or text-heavy. Every palette action is mirrored in the SwiftUI ornament for accessibility. | ADR 0008 |
| D9 | Geometry is regenerated from control points exactly as Tilt Brush does on load (`StrokeGenerator.regenerate`). The C# brush classes are ported line by line; the bit-exact `StatelessRng` is the determinism contract. | ADR 0009 |
| D10 | Targets: **visionOS 26.0** deployment, built with **Xcode 26.x on an Apple-silicon Mac** (macOS 15.6+, or 26.2+ for Xcode 26.4+). PlumeCore keeps swift-tools 5.9 so it also builds and tests on older hosts. | ADR 0010 |

## Repository layout
```
Plume/
├── project.yml                  XcodeGen spec (app, tests, PlumeLab)
├── Packages/
│   ├── PlumeCore/               pure Swift; builds and tests on any macOS (swift test)
│   │   ├── PlumeMath            Unity-compatible math, TrTransform, StatelessRng, AxisConvention
│   │   ├── MiniZip              zip read (stored+deflate, prefix-tolerant) / write (stored)
│   │   ├── TiltFormat           .tilt container, metadata.json (lossless), data.sketch codec
│   │   ├── BrushKit             brush catalog + environments (generated JSON) + supersede chain
│   │   ├── StrokeKit            GeometryPool, BaseBrush, GeometryBrush, per-family brush ports
│   │   ├── SketchModel          scene model, commands/undo (to be written)
│   │   ├── StudioKit            the Sketchbook on disk: SketchLibrary, SketchIO (atomic save), SketchNaming; TiltFormat also has TiltProbe
│   │   └── PlumeInput           InputFrame, gesture detectors, One-Euro, two-hand transform
│   └── PlumeRender/             Metal renderer (macOS + visionOS): engine, view providers, shaders, `plume-render` CLI
├── App/
│   ├── Plume/                   visionOS app (SwiftUI shell, CompositorLayer, ARKit, UI)
│   ├── PlumeTests/
│   └── PlumeLab/                macOS dev harness (not built yet; `plume-render` CLI covers offscreen renders)
├── Config/                      Base.xcconfig (committed) + Local.xcconfig (gitignored: DEVELOPMENT_TEAM)
├── Resources/Brushes/           brush textures + icons (imported, Apache-2.0)
├── Tools/import_upstream.py     regenerates brushes.json / environments.json / textures
└── docs/                        brief, PRD, TDD, roadmap, test plan, specs, ADRs, research
```

## Conventions
- **Spaces.** Variables say which space they are in: `canvas*` (Unity LH, dm), `scene*`, `room*` / `world*` (visionOS RH, meters).
  - Composed transforms are named `xFromY`.
  - Never mix spaces inside PlumeCore. Conversion happens in PlumeRender and in the app's input adapters only.
- **Ported files** keep the Tilt Brush attribution header and name the C# source file. Port line by line; comment only non-obvious quirks.
- **Concurrency.**
  - Brush builders are non-Sendable classes, confined to one thread or task.
  - Model values are Sendable structs.
  - The render loop runs on a dedicated thread, never the main actor.
  - The app target uses Swift 6 with default MainActor isolation.
- **Tests.** Every PlumeCore change ships with XCTest coverage runnable via `swift test` from `Packages/PlumeCore`.
  - Fixtures live in `Packages/PlumeCore/Fixtures/` and are found via `#filePath`.
- **VERIFY tags.** `VERIFY(...)` marks an Apple API detail or behaviour that must be confirmed on Xcode 26 or on a device. Each one maps to a task in the roadmap.

## Status (2026-10-10)
- **PlumeCore, done and tested on macOS** (`swift test`, all 8 bundles green): PlumeMath, MiniZip, TiltFormat (all 36 sample sketches, byte-identical `data.sketch` re-save), BrushKit (136 brushes, 15 environments, now with Tilt Brush's picker order and display names, the square-root size model and brush colour limits), PlumeInput (hands, pinch, pointer synthesis, pressure source), PlumeUI (palette logic incl. paging, the hand palette system and the pinch arbiter, ADR 0012), SketchModel, StrokeKit brush ports.
- **Working on the simulator and the Mac GPU (headset verification pending):**
  - `PlumeRender` (~410 tests): engine, offscreen and CompositorServices providers; per-brush material table, texture loader and sampler cache; textured/cutout/unlit brush fragment; particle billboards and sprites; HDR emissive boost and the ported bloom chain; scene + composite passes with the mixed-immersion glow policy; stroke visibility (undo/redo); live strokes; size ring and brush preview line; ARKit hand + head tracking; `plume-render` CLI.
  - **Environments** (`docs/environments.md`): all 12 Tilt Brush scenes are selectable in the Studio window and render on the Mac GPU and in the simulator: sky (gradient or panorama), baked stage and props, dust, snow, stars, fog and the preset's lights in Full immersion, and the Dress Form / Pedestal / Snowman / Moon props alone over passthrough with neutral light and a floor shadow (`Tools/import_content.py`, `PlumeRender/Environment`, `Environment.metal`, `EnvironmentTests`). White and Blue lack their (nearly invisible) grid; sun flares are missing.
  - **Onboarding and release prep** (`docs/release/`): a first-run tour (Welcome, permission primer, three steps that detect what you do, replay from Help), the Acknowledgements screen, and a scripted path to TestFlight (`make archive`, `make release-check`, `scripts/release-preflight.py`). The public App Store submission is blocked by missing product features, chiefly saving (`docs/release/asc-checklist.md`).
  - **Sketchbook and dioramas** (`docs/sketchbook.md`): a Sketchbook window (Studio "Sketchbook" button, the palette's Tools tab) with your saved sketches, the samples and Recently Deleted as picture cards; selecting one shows a live 3D diorama (the sketch in miniature in its own scene, drag to turn, pinch to zoom) drawn by a second `RenderEngine` (`PlumeRender/Diorama`) into a Metal layer, with open, save now, save a copy, rename, duplicate, share, delete (30 days), restore and open from Files. File handling is `StudioKit` (`SketchLibrary`, `SketchIO`, `TiltProbe`); autosave itself is `App/Plume/Persistence`. `plume-render --diorama` renders one on the Mac. Not seen on a headset yet.
  - `App/Plume` (31 app tests): Studio window (icon brush picker, size, colours, undo/redo, handedness, canvas, immersion), pinch-to-paint on a blank canvas or over an editable loaded sketch, sketch clock, permission requests.
- **Brush shaders: all 136 catalog brushes have a ported (non-placeholder) shader entry**, animation and audio included (`docs/shader-porting-guide.md` is the contract; `ShaderCoverageTests` is the gate; `docs/brush-sheet/` has a contact sheet of every brush on a beat and between beats, made with `Tools/brush_sheet.py`). Each brush draws through the passes its Unity shader names in `ShaderCatalog` (`ShaderCatalog+<Group>.swift` next to `Shaders/<Group>.metal`, shared helpers in `Shaders/PlumeBrushCommon.h`): real Standard/StandardSpecular lighting with normal maps converted from the shipped height PNGs, Lambert, Toon's outline pass, width-pinched markers, additive flow ribbons (Fire, Streamers, Rainbow, Plasma, Electricity, ...), the Waveform/NeonPulse/ChromaticWave visualizers and the audio branches of Light and the particle brushes. Audio-reactive brushes pulse because `RenderSettings.audio` defaults to `SyntheticAudioFeed` (a deterministic 120 bpm groove feeding `_BeatOutput`, `_WaveFormTex`, `_FFTTex`); `.off` gives the plain look; a microphone or app-audio feed can replace it through `AudioFeed`. `RenderSettings.timeOverride` and `plume-render --time/--no-audio` freeze the animation for tests and screenshots. Known approximations: no reflection probe (an ambient-derived sky gradient stands in), no shadows from light 0, no MSAA (cut-outs use `discard`), upstream quirks kept (Digital needs `GridFix`, Race reads the unscaled uv).
- **Brush catalog = 136 brushes** (the 85 `Resources/Brushes` descriptors plus the 51 experimental presets under `Assets/Resources/X/Brushes`, imported by `Tools/import_upstream.py`; see `docs/06-brush-catalog.md`). The Studio "Experimental brushes" toggle (saved in UserDefaults `PlumeExperimentalBrushes`, launch argument `-PlumeExperimentalBrushes YES`) switches the picker from the 48 standard brushes to those followed by `Manifest_Experimental` (99 brushes, marked "Exp"). Every listed brush has a StrokeKit geometry port (SquarePaper, ThickGeometry, Braid3, Snowflake, the 3D Printing Brush and the composite CandyCane and HolidayTree were ported last); the picker still dims and disables a brush whose geometry cannot be generated ("Coming soon"), which no brush needs today. 12 `X` descriptors (Slice, TubeUnlit, the single-sided Gouache, ...) are in no upstream manifest: catalogued, so `.tilt` files resolve them, but in neither picker.
- **Not done:** everything in `docs/gap-analysis/README.md` that is still open: the palette's tracking areas (system hover), detach/pin, left-handed polish, eraser, mirror, selection, world grab, saving, sketchbook, export, environment light and backdrop editing, audio, onboarding, halo depth for bloom in passthrough, MSAA, PlumeLab. `docs/02-tdd.md`, `03-roadmap.md` and `04-test-plan.md` are referenced by other docs but are not in the repo.

- **Zoom, nest and saving (2026-10-11, ADR 0013):** the painting zooms through a canvas matrix (the environment stays put); a nest draws the same buffers once per visible level, so a picture can contain itself and zoom forever (Studio > Zoom: zoom, Nest here, Auto zoom; two fists move/scale the painting). `plume-render --nest K --zoom-loop N` and `scripts/zoom-loop.sh` render seamless loop videos on the Mac. Autosave to `Documents/Sketches`, reopen at launch, open `.tilt` from Files (`App/Plume/Persistence`). Help > Copy diagnostics. Unit-tested and rendered on the Mac and in the simulator; the fists, the frame rate with many levels and Files hand-off are unverified on a headset (`device-testing.md` item 12).

- **The finish pass (2026-10-11, `docs/polish.md`):** a palette that springs open and eases its highlights (accent = the brush colour, glass finish; `PlumeUI/PaletteMotion.swift`), synthesized spatial interface sounds (`PlumeUI/CueSynth.swift`, `PlumeRender/Audio/SoundEngine.swift`, a D major pentatonic note per brush and per hue), ink taper on strokes (`PlumeInput/StrokeTaper.swift`, tail regenerated at release, on by default in the app), a saved sketch that draws itself in (`SketchReveal`), a background warm-up of every brush's pipelines and textures (`BrushPrewarmer`), and a restyled Studio window (`App/Plume/Style`). Tested on the Mac; none of it has been seen, heard or felt on a headset, and every number that decides the feel is a by-eye or by-ear guess listed in `docs/polish.md`.

## Deviations from the specs (so far)
- PlumeRender builds in Swift 5 language mode (spec: v6): Metal objects are not Sendable and the render thread owns them.
- GPU vertex families follow StrokeKit's `VertexPacker` (5 families), not the spec's merged 72-byte family. `PLViewUniforms` is padded to 256 bytes.
- Device builds use Xcode 27 (ADR 0011).
- `PlumeUITests` removed (QA spec F1: no XCUITest on visionOS) and `PlumeLab` deferred in `project.yml`.
