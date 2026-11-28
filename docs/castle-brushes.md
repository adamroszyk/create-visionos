# Castle brushes

Plume's own brush family (not from Tilt Brush): 30 procedural "kitbash" pieces. Each one reads the stroke as a
gesture and builds a whole low-poly structure from it, live, as you draw.

| Brush | Gesture | Builds |
|---|---|---|
| Wall | along the ground | crenellated curtain wall, piers at corners and ends |
| Brick Wall | along the ground | staggered courses of individually shaded bricks |
| Rampart | along the ground (end near the start to close a ring) | wall with round towers at ends and corners |
| Tower | upwards | round tower as tall as the stroke, cone roof or battlements, flag |
| Spire | upwards | slim tower with a needle roof |
| Keep | upwards | square keep, door, windows, corbelled corner turrets |
| Gatehouse | across the gate | arched gate with portcullis between two towers |
| Bridge | along the deck | deck on arches down to the ground, lamps at the ends |
| Stairs | bottom to top | solid flight with side walls and a landing |
| Ladder | foot to top | rails and rungs |
| Roof | along the ridge | gabled roof of overlapping tiles |
| Village | along the street | row of cottages: varied widths, heights, roofs, timbers, chimneys |
| Knights | along the ground | a file of toy knights, shields and tabards in the ink |
| Banner | upwards | pole with a waving swallowtail flag or a hanging banner |
| Island | a loop | floating island: grass top in the ink, dirt band, faceted rock cone |
| Trees | along the ground | round, pine and cypress trees |
| Windmill | upwards | tapering mill as tall as the stroke, gallery, thatched cap, lattice sails |
| Chapel | upwards | bell tower as tall as the stroke, nave with buttresses, apse, spire and cross |
| Well | tap, or along the ground | stone well with winch, bucket and a little roof (one every 6 modules) |
| Tents | along the ground | striped round pavilions with valances and pennants |
| Market | along the street | stalls with striped awnings, crates of produce, barrels and sacks |
| Palisade | along the ground | sharpened logs bound by two rails |
| Road | along the ground | cobbles in staggered rows between kerbs, on a dirt bed |
| River | along the ground | water in the ink between grassy banks; ripples, stones, reeds, lily pads |
| Cart | along the ground | carts heading the way you drew, covered wagon or sacks |
| Catapult | along the ground | trebuchets throwing out to the right, counterweight in the ink |
| Cavalry | along the ground | mounted knights riding the way you drew, caparisons in the ink |
| Dragon | tail to head, in the air | body follows the stroke, wings, legs, spines, horns |
| Cliff | along the ground | ridge of faceted rock with grassy tops, bushes and boulders |
| Field | a loop | ploughed soil with rows of wheat, cabbages or corn; sometimes a scarecrow |

The ink paints the main surface (stone, bricks, tiles, cloth, grass, leaves). Trim is a darker shade of it; windows,
wood, steel, gold and roofs come from a fixed palette. The stroke's seed picks roof and flag colours and the per-house
and per-knight variety. The brush size is the module: a wall is about 3.2 modules tall, a knight about 2.

## How it works
- Data: `Packages/PlumeCore/Sources/BrushKit/Resources/plume_brushes.json` (hand-written, separate from the imported
  `brushes.json`). Geometry class `PlumeCastle`, param `piece` (`CastlePiece` raw value). GUIDs are uuid5 of
  `plume.castle.<piece>` and must never change. Material: `Brush/DiffuseOpaqueSingleSided` (vertex colour, Lambert).
- `BrushCatalog.bundled()` merges both files. `pickerBrushes` stays the 48 Tilt Brush brushes; `plumeBrushes` and
  `appBrushes(experimental:)` add the family; `tiltBrushes` is the imported set. `BrushCategory.castle` gives the palette
  its own Castle pages.
- Geometry: `Packages/PlumeCore/Sources/StrokeKit/Castle/`. `CastleBrush` rebuilds the whole piece from the knot
  positions on every change, so geometry stays a pure function of control points + seed + size + colour (reload =
  live; `CastleBrushTests`). `CastlePath` resamples and straightens the hand path (RDP) and detects closed loops.
  `CastleMesh` is the flat-shaded mesh kit. Pieces live in `CastleBuilder+*.swift`. The hover preview is empty.
- Budget: 60 000 vertices per stroke (a piece stops growing there). Rebuild cost on an M4 Max (release): about
  1-2.5 ms for a 17 m wall, village or roof at the cap, under 0.5 ms for typical strokes. Not yet measured on the headset.

## Landing on real surfaces
Inspired by Magic Leap Create (`../INSPIRATIONS-IDEAS-FOR-NEXT-VERSION/magic-leap-create.md`): pieces stand on your
real table or floor.
- `ARKitTracking.supportSurfaces`: every horizontal plane facing up (floor, tables, seats; not ceilings) as a
  `PlumeInput.SupportSurface` rectangle. `SurfaceSnap` picks the highest one whose rectangle holds the fingertip
  (6 cm slack at the edges) and that is at most 15 cm below it (or 6 cm above: hands sink into tables).
- `CastlePiece.grounding`: **level** pieces (walls, rampart, gatehouse, village, knights, trees) are drawn entirely at
  the surface height, or level at the start height when there is no surface. **Foot** pieces (tower, spire, keep,
  banner, stairs, ladder) only land their first point. **Free** pieces (bridge, roof, island) stay in the air.
- The snap happens in `StrokeController` before the pose becomes a control point, so the saved stroke reloads on the
  table exactly as drawn.
- While hovering with a Castle brush over a surface in reach, a flat ring lies on it under the fingertip, joined by a
  dashed line: where the piece will stand. A landing plays a thud instead of the usual stroke-begin click.

## Ghost preview
While hovering with a Castle brush (not pinching), a see-through copy of the piece stands at the fingertip at its real
size: a few modules of wall across your view, a minimum-height tower, one house, one knight (`CastleGhost`: a sample
gesture per piece, built with `CastleBrush.build`, alpha 0.45, drawn with the lit premultiplied fallback material).
It stands where the stroke would (on the surface in reach), and uses the seed the next stroke will get
(`StrokeController.nextSeed`), so its roofs and flags are the ones you will draw.

## Shadows on real surfaces
Every opaque brush stroke (Castle pieces and Tilt Brush brushes alike) casts a soft shadow on the real floor and
tables plane detection found (`Frame/ShadowPass.swift`, `Shaders/Shadow.metal`; `RenderSettings.shadows`).
- A 2048 x 2048 depth map from a light above, leaning 0.6 of the way towards the scene light's direction, fitted
  around the surfaces within 4 m of the head and 2.5 m above them. Fallback and blended materials (cursor, ghost,
  glow) do not cast.
- The surfaces are drawn in the scene pass after the opaque strokes as invisible rectangles that output premultiplied
  black where shadowed: a sharper shadow (1 cm penumbra) plus a soft 4 cm contact darkening around every base. Over
  passthrough the real table darkens; they fade out over the last 4 cm of a detected plane. Lit pixels exit after
  five taps.
- Not yet: strokes shadowing each other (self-shadowing needs every brush shader to read the map), GPU cost on the
  headset unmeasured. Mac check: `plume-render sketch.tilt out.png --tabletop --mixed --alpha`.

## Sounds
Each piece knocks once per element as it grows (`CastleBrush.beats`, from the stroke's length or rise divided by
`CastlePiece.beatSpacing`): stone for walls, towers and bridges, a clack for bricks, wood for ladders and houses, a
ceramic clink for tiles, a clank-and-step for knights, a rustle for trees, a flap for banners, a rumble for islands.
The four notes cycle a pentatonic arpeggio, so a growing wall plays a little tune. At most one every 70 ms.
Synthesized in `CueSynth` like the interface sounds. Listen on the Mac: `docs/audio/castle-sounds.wav`
(`plume-render --sounds out.wav --castle`).

## Headset checklist (not yet done)
- Hover a Castle brush a hand's width over a table: the footprint ring should lie on the table top.
- Draw a wall a few cm above the table: it stands on the table, level, with stone knocks as it grows.
- Draw a tower upwards from the table: its base on the table. A bridge across: stays at hand height.
- Rebuild cost while drawing long walls, villages and roofs (frame time in the Studio status).

## Tools
- `plume-render --paint out.png --brush CastleWall --table 1.24` draws onto a pretend table (`--hover` shows the
  footprint).
- `plume-render --castle out.tilt [--piece NAME] [--white]` writes a demo diorama (or one piece) as a real sketch;
  render it with `plume-render out.tilt out.png --yaw 200` or `plume-render --diorama out.tilt out.png --pitch 30`.
- `python3 -I Tools/castle_icons.py --bin <plume-render>` regenerates the 16 icons (white glyph on black, like Tilt
  Brush's) into `Resources/Brushes/Castle*/icon.png`.

## Compatibility
Tilt Brush and Open Brush do not know these GUIDs, so castle strokes will most likely be missing there (not checked).

## Polish log

- 2026-10-14: added 14 pieces (Windmill to Field above; 30 in all, 4 palette pages). New mesh parts in
  `CastleMesh+Round.swift` (cylinders around any axis, wheels, balls); a `water` growth sound for the river.
- 2026-10-14: road cobbles darker with one warm stone in four (they read as bleached white); island grass top is one
  even colour with meadow patches and flower clusters (per-face shading on ear-clipped slivers showed as rays). The
  `--castle` demo floats 8 units up so the scene floor no longer cuts through the island, and now includes the road,
  tents, cavalry, well, windmill, cliff and a dragon.
- 2026-10-14: cavalry: the horse's body no longer pokes above its caparison; a saddle; the rider's legs sit outside
  the cloth with boots; a slimmer tail.
- 2026-10-14: dragon is chunkier (body radius 8.5% of its length, a thicker tail and a larger head). Single-piece
  `--castle --piece` demos lift pieces drawn in the air (bridge, roof, island, dragon) clear of the scene floor.
  Icons refreshed for the dragon, cavalry, road and island. Shadows checked with `--tabletop --mixed --alpha`: they
  land under every piece but are faint from straight above; strength left at 0.5 until seen on the headset.
- 2026-10-14: wall and rampart runs get a projecting string course at 72% height and ashlar stones set proud of
  both faces in two bands clear of the arrow slits (`wallDressing`), so long runs no longer read as flat slabs.
- 2026-10-14: trees: a fourth kind, the oak (forked trunk, a cluster of leaf balls), and undergrowth at some trunks
  (a bush, or a pair of red mushrooms). Trees icon refreshed.
- 2026-10-14: windmill sails in a warm canvas colour, each sail a different shade (they were a flat cold grey).
