# Gap analysis briefing: Plume versus upstream Tilt Brush

Purpose: produce an exhaustive, evidence-based list of everything Plume (our native visionOS rewrite) is
missing, has only partly built, or has built wrongly, compared with Google's open-source Tilt Brush.
This file is the shared brief for every analyst. Read it fully before starting.

## Repositories (note: the paths contain spaces, always quote them)

| | Path |
|---|---|
| **Upstream Tilt Brush** (Unity 2018, C#), pinned at commit c5fb867 | `../TiltBrush` |
| **Plume** (Swift, Metal, visionOS) | `<local checkout>` |

Upstream code is mostly under `Assets/Scripts` (about 100k lines of C#), with brush assets in
`Assets/Resources/Brushes`, shaders in `Assets/Shaders`, panel prefabs in `Assets/Prefabs`, environments in
`Assets/Environments`, audio in `Assets/Audio` and `Assets/Resources/*Audio`, sample sketches in `Support/Sketches`.
Controller bindings are the `*.json` files at the upstream root (`actions.json`, `bindings_*.json`).

## What Plume has today (verify against the code; do not trust this summary blindly)

Docs worth reading first: `docs/CONTEXT.md`, `docs/device-testing.md`, `docs/specs/*.md` (renderer, input/UI/tools,
app model/persistence, QA), `docs/06-brush-catalog.md`, `docs/research/*`.

- **PlumeCore** (`Packages/PlumeCore`, pure Swift, well tested): Unity-compatible math, `.tilt` read/write
  (lossless round trip), brush catalog (85 brush descriptors with shader name, blend mode, texture paths),
  `StrokeKit` (line-by-line ports of the geometry brush classes: QuadStrip x3, Flat, Tube, Spray, LifetimeSpray,
  GeniusParticles, Hull, ConcaveHull), `SketchModel` (strokes, undo stack, a few commands), `PlumeInput` (hand pose
  model, pinch detector, One-Euro filter, two-hand transform math), `PlumeUI` (palette layout/placement/interaction
  **logic only: nothing renders it**).
- **PlumeRender** (`Packages/PlumeRender`): Metal engine for visionOS (CompositorServices) and offscreen Mac.
  **One** brush shader: it pulls vertices and outputs the vertex colour (`Shaders/Brush.metal`), no textures, no
  lighting. A composite pass (`Shaders/Composite.metal`) with sRGB to Display P3 and a mixed-immersion glow policy.
  No bloom, no particle billboarding, no animation, no sky or environments, no MSAA, no in-scene UI rendering.
  Pinch-to-paint `StrokeController`, a sphere brush cursor, ARKit hand and head tracking, live stroke rendering,
  undo/redo visibility.
- **App** (`App/Plume`): a SwiftUI **Studio window** (not spatial) with a brush menu, size slider, nine colour
  swatches plus the system ColorPicker, undo/redo, painting-hand toggle, sample-sketch list, Passthrough/Full
  immersion. No wrist palette, no spatial menus, no save/load UI, no export.
- Everything is drawn double-sided; Portal (progressive) immersion is not offered.

## The user's complaints that triggered this analysis (use them as seeds, but go far beyond them)

1. "Changing brush shape doesn't work."
2. "Hand anchored menu doesn't work."
3. "Brush sprites aren't visible."
4. "Color picker is much simplified and isn't spatial."
5. "etc.": expect many more.

## What to produce

Write **one report** to `docs/gap-analysis/<your file name>.md` (inside the Plume repo) with exactly these sections:

1. **Upstream scope**: what the upstream slice contains, with `path:line` references. Describe real behaviour
   (read the code, prefabs and assets, not just file names). Include constants, thresholds and state machines that
   a re-implementer would need.
2. **Gap table**, one row per feature or behaviour, columns:
   `ID | Feature / behaviour | Upstream (path:line) | Plume status | What is missing or wrong | Pri | Effort`
   - `ID`: your area prefix plus a number, e.g. `BRG-07`.
   - `Plume status`: exactly one of **Done**, **Partial**, **Stub**, **Missing**, **Wrong** (implemented incorrectly),
     with a `path:line` for Plume code or the words `absent (searched: ...)`.
   - `Pri`: **P0** = a Tilt Brush user expects it in the first five minutes of painting; **P1** = rest of the core
     product's parity; **P2** = secondary, online or platform-specific features.
   - `Effort`: **S** (under a day), **M** (a few days), **L** (a week or more), in engineer-days for someone who
     knows the codebase.
3. **Not applicable on visionOS / out of scope**, each with the reason (for example SteamVR bindings, Oculus
   entitlements, Google Poly (shut down), Google Drive upload). Do not pad the main table with these.
4. **Implementation notes**: gotchas and exact values a porter needs, and which Plume files would change.
5. **Open questions** for the product owner.

Finish by replying with a summary of at most 25 lines: the report path, counts by status and by priority, the ten
most important gaps, and anything surprising. Do **not** paste the whole report into your reply.

## Rules

- Be exhaustive and factual. Every claim about upstream needs a `path:line`; every claim about Plume needs a
  `path:line` or an explicit "absent (searched: ...)". Never guess. If you could not verify something, say so.
- Read the source and the assets (prefabs and `.mat` files are YAML text; shaders are text). Open files, do not
  infer from names.
- Stay inside your area; another analyst covers the neighbouring areas. Where areas touch, note the dependency
  and move on.
- Read-only everywhere except your own report file. **Do not edit source, do not run git commands that change
  state, do not commit.**
- Avoid `swift build`, `swift test` and `xcodebuild` (parallel builds collide). The two rendering analysts may run
  `swift run --scratch-path <a directory of your own under /private/tmp/claude-501/> plume-render ...` from
  `Packages/PlumeRender` to look at what Plume actually renders.
- Use `Grep`, `Glob` and `Read` for searching, not `cat`/`grep` in Bash, unless a task needs counting.
