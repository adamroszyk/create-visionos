# Sketchbook and dioramas

The **Sketchbook** is the window where you open, save, share and delete sketches. Every sketch in it, yours or a sample,
is shown as a **diorama**: the sketch in miniature, standing in its own scene, that you can turn and zoom before you open it.

Open it from the Studio window (Canvas, "Sketchbook"), from the **Tools** tab of the hand palette (the grid button), or
launch with `-PlumeOpenSketchbook YES`.

## What you can do

| Action | Where | Notes |
|---|---|---|
| See a sketch as a 3D diorama | select a card | drag to turn it, pinch to zoom, double-tap to reset; it turns slowly on its own |
| Open a sketch to paint | card, "Open" | the sketch you were painting is written first |
| Save now | header "Save now", palette Save button | sketches also save by themselves 3 s after each change (`AutosaveController`) |
| Save a copy | detail pane, on the open sketch | a second file with the latest changes; you keep painting the original |
| Duplicate, rename | detail pane | renaming the open sketch keeps autosave writing to the new name |
| Share | detail pane, share sheet | sends the `.tilt` file itself |
| Delete | detail pane | moves to **Recently Deleted** for 30 days (restore, or delete for good); never an instant erase |
| Open from Files | header, file picker; also "Open in Plume" from Files | the file is copied into My Sketches; the original is never changed |
| New sketch | header | the sketch you leave keeps its file |
| Samples | "Samples" tab (only when samples are bundled) | open to paint over, or "Add to My Sketches" |

Sketches are plain `.tilt` files in `Documents/Sketches` (visible in the Files app under "On My Apple Vision Pro > Plume").
They open in Tilt Brush and Open Brush too. Deleted ones sit in `Documents/Sketches/Recently Deleted`.

## How it fits together

```
App/Plume/Sketchbook/
  SketchbookView.swift     the window: gallery of cards, detail pane, actions
  SketchbookModel.swift    selection, tabs, every action; asks AutosaveController to write and tells it about renames/deletes
  DioramaView.swift        DioramaController (camera, loading) + DioramaMetalView (CAMetalLayer) + gestures
  DioramaStills.swift      card pictures: rendered one at a time in the background, cached in Caches/Plume/dioramas
Packages/PlumeRender/Sources/PlumeRender/Diorama/
  DioramaCamera.swift      DioramaFraming (sketch bounds -> miniature) and DioramaCamera (orbit), pure math
  DioramaRenderer.swift    owns a RenderEngine; live frames into any texture, or finished stills / PNGs
Packages/PlumeCore/Sources/StudioKit/   SketchLibrary (list, import, duplicate, rename, Recently Deleted), SketchIO (atomic write), SketchNaming
Packages/PlumeCore/Sources/TiltFormat/TiltProbe.swift   thumbnail, stroke count and scene of a .tilt without decoding its strokes
```

- **The diorama is the real renderer.** `DioramaRenderer` is a second `RenderEngine` (its own batches and pipelines), so
  every brush, shader, bloom and animation looks as it does when you paint, and previewing never touches the sketch you
  are painting. The sketch is scaled so its bounding sphere is 0.5 m and its centre is the world origin; the scene's room
  (stage, props, sky, lights, fog) lives in the same canvas space, so the whole scene shrinks with it.
- **Live view**: a `CAMetalLayer` in the window, one frame in flight, drawn on a dedicated queue at up to 60 Hz. The
  display link stops when the view leaves the window, and the engine is released when the Sketchbook closes.
- **Cards** are stills of the same renderer at 640 x 480, made one at a time on a utility queue and cached by file name,
  size and modification date (`DioramaStills.version` invalidates them when the look changes). The picture stored inside
  the file stands in until the still is ready, and for sketches over 48 MB.
- **Pinches**: the Sketchbook window reports its pinches to `PinchArbiter` like the Studio window, so choosing a card
  never also paints a stroke (ADR 0012).

## Try it without a headset

```bash
# a diorama of a sketch on the Mac GPU (the same code the Sketchbook runs); --turntable N writes N pictures around it
cd Packages/PlumeRender
swift run plume-render --diorama ../PlumeCore/Fixtures/TiltBrush/PerfTest/Light.tilt /tmp/diorama.png --yaw 40 --size 800x600
swift run plume-render --diorama sketch.tilt /tmp/turn.png --turntable 8 --scene NightSky
```

Tests: `StudioKitTests` (23, `swift test`), `DioramaTests` in `PlumeRenderTests` (framing math and Mac-GPU renders),
`SketchbookModelTests` (simulator).

## Headset checklist (not verified on a headset yet)

- [ ] Open the Sketchbook from the Studio window and from the palette's grid button; the window opens beside the Studio window.
- [ ] A card's picture appears (stored thumbnail first, then the diorama), cards for the samples fill in one by one.
- [ ] Selecting a card shows the live diorama; drag turns it, pinch zooms, it spins when left alone, the picture is not black or flipped.
- [ ] A pinch on the Sketchbook window in the immersive space does not start a stroke.
- [ ] Save now, Save a copy, Rename, Delete and Restore behave; the Files app shows the same sketches.
- [ ] The live view keeps 60 fps while the painting space is open (the second engine shares the GPU).

## Not done yet

- The thumbnail stored inside a saved `.tilt` is not refreshed (Plume's own Sketchbook does not need it; the Files preview and
  Tilt Brush's sketchbook show none for new sketches). `DioramaRenderer.pngData` already makes the 512 x 512 sRGB PNG for it.
- A volumetric window or an in-room miniature (true stereo depth) instead of a window viewport.
- Samples: release builds ship none (the Tilt Brush fixtures are development-only, `docs/legal-and-licensing.md`), so the
  Samples tab is hidden there until licensed samples are bundled (`docs/research/07-sample-sketch-sources.md`).
- Drag and drop of `.tilt` files onto the window; iCloud; the sketchbook index for very large libraries.
