# ADR 0013: Zoom as a canvas matrix, and infinite zoom by nesting the picture in itself

- Status: Accepted
- Date: 2026-10-11

## Context
Tilt Brush has a clamped "world scale" (two-grip grab, 0.1x to 10x) and nothing else. Plume wants painters to zoom into their
painting and keep painting at the new size, and to make "infinite zoom" pictures (the Droste effect): a picture that contains a
smaller copy of itself, which contains a smaller copy, and so on, so that zooming in never ends.

Constraints from the code: every brush shader already transforms positions through `PLCanvasUniforms.tbRoomFromCanvas`
(`brushToTb`) and reads the scene scale from `PLFrameUniforms.xf_CS`; both were identity. The environment (sky, stage, props)
is drawn with `clipFromTbRoom` and must not scale with the painting. Strokes are float32 control points in canvas decimetres
(the `.tilt` format), so a stroke painted at 1/10000 scale would quantize.

## Decision
- **The view is a canvas -> room similarity** (`PlumeMath.Sim3`, double precision, `ZoomView.view`). It is applied through the
  canvas uniform and `xf_CS`, not the placement, so the environment stays put and only the painting scales. The painting hand,
  the cursor ring and the brush scale see the zoomed canvas (`LiveFrameContext` carries canvas-from-world including the zoom), so
  a stroke is always as big in the room as its brush size says, and is stored at the scale you see it.
- **Free zoom** (no nest) is limited to 0.05x to 1000x: beyond that float32 stroke geometry loses its shape.
- **A nest is a contraction `N` of the canvas onto itself** (`NestSpec`, ratio 0.02 to 0.8, any rotation and offset). Level `i`
  of the picture is drawn through `view * N^i` (i > 0 inside, i < 0 the picture is a detail of a bigger copy). The same vertex and
  index buffers are drawn once per visible level with its own frame and canvas uniform block: no extra GPU memory.
- **"Nest here"** sets `N = view^-1`: what you have zoomed into becomes the whole picture. The view then returns to identity,
  which shows the same image plus the nesting.
- **Renumbering keeps numbers small.** `{N^i}` is a group, so `view * N^m` shows the same picture as `view` with the levels
  renumbered. The view is wrapped that way whenever no stroke is being drawn, keeping its scale within one level of 1. Zooming
  is then unbounded with no precision loss, and strokes are always stored at canonical scale in the one canvas, so a stroke
  painted at any depth shows in every copy. Auto zoom flows along `N^t` (shared fixed point, real power `t`), so one level is a
  seamless loop, with the rotation of `N` giving a spiral.
- **Level selection** (`NestLevels.select`): inner levels until the content sphere is under 0.75 px, up to 3 outer levels, a
  frustum test per eye, at most 28 levels and 8 million vertices per frame (the largest-looking levels win).
- **Two fists** (`PlumeInput.TwoFistGrab`) move, turn (about the vertical only) and scale the painting using Tilt Brush's
  `TwoPointObjectTransformation` port. Painting, the palette and the cursor are off while both fists are closed. A fist is the
  least-curled of the four fingers above the `HysteresisConfig.fist` thresholds, so a pinch (extended index) never counts.
- **The Scale tool** (2026-10-23, `PlumeInput.PinchWorldGrab`, palette Tools tab and the session bar) replaces the palette's
  Smaller/Bigger steps: pinch with both hands and spread or squeeze to scale the painting about the hands (carrying and
  turning it about the vertical too, the same `TwoPointObjectTransformation` as the fists); one pinching hand carries it. The
  painting hand joins only with a pinch the palette and windows did not claim, and a hand joining or leaving re-anchors the
  hold so nothing jumps. Reset stays on the palette; the fists still work with any tool.
- **Persistence:** the nest is stored in the Plume-private metadata key (`PlumeExtras.ZoomNest`), which Tilt Brush and Open Brush
  ignore, so a nested sketch opens there as the plain picture. The view (zoom, position) is not saved.

## Consequences
- Brushes that read `xf_CS`/`xf_I_CS` (toon outline width, particle drift) follow the zoom as they would under a Tilt Brush
  scene scale. Brushes that read `tbRoomFromCanvas` are covered by the particle half-size rule already in the shaders.
- The fist thresholds are untuned (docs/device-testing.md, "Zoom, nest and saving"); the Studio window has buttons for everything.
- Painting while auto zoom runs is allowed: renumbering waits until the stroke ends.
- Not done: nested copies cannot differ from the original (they are the same strokes by construction), a zoom has no undo, and
  the zoom factor is not shown while scaling.
