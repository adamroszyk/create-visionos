# ADR 0012: Pinch arbitration, and the hand palette drawn from SwiftUI by Metal

- Status: Accepted
- Date: 2026-10-10

## Context
The pinch that paints is also the pinch people use to click: a Studio window button, a system control, the in-scene palette. ARKit
hand tracking sees every pinch, so a click on UI also started a stroke (first the "hand raised in front of you" guard was the only
defence). ADR 0007 settled the rule "a pinch on UI never paints" but assumed all UI was our Metal palette with tracking areas; a
SwiftUI window gives the layer no event at all. ADR 0008 settled a Metal palette on the wrist; the hand-attached menu was never
built.

## Decision
- **Arbiter** (`PlumeUI.PinchArbiter`, pure Swift, in the stroke controller): decides per dominant-hand pinch whether it paints.
  - Default trigger `.systemConfirmed`: the hand pinch (which engages before the fingers touch) is *pending* until the
    CompositorLayer's `onSpatialEvent` reports a pinch for that hand. The system sends a pinch to the layer only when it is not
    routed to a window or system UI, so a layer pinch is positive evidence the pinch was meant for the canvas. No layer pinch
    within 250 ms: blocked. The stroke then starts from pose history (the estimator keeps 0.35 s), so the wait loses no geometry.
  - `.handTracking` (a Studio switch and `-PlumePaintTrigger hand`): the stroke starts at once as before; evidence that the pinch
    was UI arriving within 0.3 s discards the stroke unrecorded. Keeps the old raised-hand guard.
  - Evidence in both: a pinch the palette claims, a layer pinch with a tracking-area id, a Studio-window pinch
    (`SpatialEventGesture` on the window root). Evidence is consumed by the press it vetoed.
  - Events are stamped with the render frame time they are drained at: no two clocks are compared.
- **Palette** (`PlumeUI.PaletteSystem`, per frame on the render thread): rides on the non-dominant wrist (the existing
  `PaletteController`), operated by the dominant hand: point and pinch (hover within 6 cm of the panel, pinch confirms, release
  clicks, sideways drag swipes page and tab), poke, and gaze pinch (the layer event's `selectionRay` hit-tested on the panel,
  standing in for a tracking-area id). A fingertip in the zone claims the pinch (`claimsPinch`), which the arbiter reads at the
  frame the pinch begins.
- **Drawing:** the panel is SwiftUI (SF Symbols, native text, the brush icons) rendered once with `ImageRenderer` into a mipmapped
  texture whenever its content changes; the renderer's palette pass (`Palette.metal`) draws it as world-space quads after the
  composite with depth, and draws everything that moves per frame itself (hover and press highlights, slider knob, the colour
  field and hue strip, the fingertip ring). The SwiftUI view lives in PlumeRender so the Mac CLI can render it
  (`plume-render --palette`).
- Every palette action is a `PaletteAction`; the app applies them with the same `AppModel` methods the Studio window uses.

## Deviations from the specs
- No tracking areas yet (spec 4.5): the palette has no system hover highlight for gaze; hover is the fingertip's.
- The Tools tab's Eraser, Mirror, Recenter, view toggles and Detach exist but are inert and dimmed (`unavailable`).
- Brush grid is 4 x 2 (roadmap deviation UIX-D1); the Studio brush picker keeps its 4 x 3 grid and its own page.

## Consequences
- With the default trigger a stroke starts up to a few frames late; this is measured on the headset (`confirm lag` in the Studio
  status) and tuned through `PinchArbiter.Config`.
- If the layer does not deliver pinch events on the headset, painting needs the *Hand tracking only* switch until that is
  understood: the failure is visible in the status line, not silent.
