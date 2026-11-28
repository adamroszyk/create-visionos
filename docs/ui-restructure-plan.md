# UI restructure: one job per surface (2026-10-12)

The Studio window held everything (status, brushes, paint, canvas, scene, zoom, immersion, help) in one scroll, and
most of it was also on the hand palette. Now each surface has one job.

| Surface | When | What |
|---|---|---|
| **Main window, tabs** (`StudioView`) | Before painting | **Home** (`Studio/HomeView.swift`): Start/Keep painting, New canvas, Open a sketch, recent sketches, the three gestures. **Sketchbook** (the old Sketchbook window, now a tab). **Settings** (`Studio/SettingsView.swift`). |
| **Session bar** (`Studio/SessionBar.swift`) | While painting | The same window shrinks to a strip (`.windowResizability(.contentSize)`): Done, undo/redo, one status line, save state, and buttons that fold open a **Tools** panel (the palette's controls as a window, the backup while the palette is unverified), the **Sketchbook** or **Settings**. |
| **Hand palette** | While painting | All painting controls. Brush pages are now sections: **Recent** (strokes painted, newest first; starter set before you paint), then **Paint, Light, Particles, 3D Shapes** (`BrushKit.BrushCategory`, derived from geometry and blend), then **Experimental** when that setting is on. The Tools page is 4 x 3 and gained zoom (Smaller, Bigger, Reset). |
| **Settings** | Rarely | Painting hand, taper, experimental brushes, palette on/always up, immersion, sounds, help. Pinch trigger, "Painting on", foveation and the status counters are in a closed **Developer** group. |

Removed: the separate Sketchbook `Window` scene (the palette's Sketches button opens the tab, or the panel while
painting), the Help card (moved into Settings), `-PlumeScrollTo` (now `-PlumeTab home|sketchbook|settings` and
`-PlumePanel tools|sketchbook|settings`).

## Verified

- PlumeUI 123 tests (5 new: section paging, page titles, zoom tiles), BrushKit (2 new category tests), PlumeRender 461.
- App unit tests in the simulator: only the pre-existing `EditableSketchTests` clock failure.
- Simulator: Home tab with the side tab bar; Enter shrinks the window to the session bar; palette shows the Recent page.
- `plume-render --palette` renders of the Recent page and the new Tools page.

## Not verified (headset only)

- How the window resize animates on device, whether the bar's place feels right, the Tools panel as a fallback.
- Recent-page behaviour over a real session.

## Also in this change: glow halo depth (RPL-08)

On the headset the Light brush showed rectangular smudges along the stroke. Over passthrough the compositor shows only
pixels with a depth; the bloom halo had none outside the quads that drew the stroke, so the glow was cut along each
quad. `Frame/GlowHaloPass.swift` min-reduces the glow-distance target into a 7-level pyramid and `fs_glow_depth`
(`glowDepthMode` 2) gives every halo pixel the nearest stroke's depth. `GlowHaloDepthTests` and the updated
`OffscreenAlphaTests` check that no pixel with alpha lacks a depth. Needs a look on the headset.
