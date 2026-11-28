# Procedural stroke brushes (nature, Craft, Structures, Architecture, Rails & Rides)

153 Plume-only brushes that grow geometry along the stroke. Unlike the kit pieces (Castle and the themes), they take
the **ink colour** as their main colour, get thicker with **pressure**, and turn with the **wrist roll** (ribbon,
feather, fern frond, tentacle suckers). They fill nine palette pages: **Garden, Forest, Sea, Wildlife, Earth & Sky**
(the nature pages, `CraftKind.Family`, until 2026-10-22 one "Nature" page), **Craft**, and (fifth wave)
**Structures, Architecture, Rails & Rides**.

| Page | Brushes (fourth wave, 2026-10-22, in bold) |
|---|---|
| Garden | **Climbing Roses** (velvet blooms, buds, hips, thorny cane, dew on glossy leaves), **Lavender** (felted clumps, whorled floret spikes), **Wildflowers** (poppies, daisies, cornflowers, buttercups in grass), **Morning Glory** (twining vine, translucent trumpets with a pale star, heart leaves, tendrils), Grass, Blossom, Wisteria, Garland, Sunflowers, Cactus |
| Forest | **Pine Bough** (needle bundles, cones, resin beads, pale new growth), **Autumn Leaves** (maple, oak, birch tumbling, each its own ramp), **Moss** (velvet cushions, star-moss, wet capsules), **Oak Branch** (ridged bark, lobed translucent leaves, acorns), Ivy, Fern, Mushrooms |
| Sea | **Seashells** (whelks with nacre, turrets, scallops, glossy cowries), **Anemones** (glossy columns, translucent tentacles, some glowing tips), **Jellyfish** (translucent glowing bells, oral arms, trailing tentacles), **Starfish** (velvet arms with tubercles, urchins, wet pebbles), Coral, Kelp |
| Wildlife | **Jewel Beetles** (iridescent elytra, some flying), **Dragonflies** (iridescent bodies, veined translucent wings), **Snails** (banded spiral shells, wet bodies, slime trail), **Peacock Feathers** (fan of feathers, iridescent eyes), Feather, Butterflies |
| Earth & Sky | **River Pebbles** (eight stone tones, veins and quartz stripes, half wet, moss spots), Crystals, Cloud, Icicles |
| Craft | Rope, Chain, Pearls, Satin Ribbon, Helix, Spring, Neon Tube, Lightning, Fairy Lights, Barbed Wire, Tentacle, Bamboo, Braid, Zipper, Dragon Spine, Beads, Sparkles, Paper Lanterns, Wisp, Stained Glass |

## Fifth wave (2026-10-23): 100 more
The top 100 of a 200-idea list, built in ten batch files, `StrokeKit/Craft/CraftBuilder+<Batch>.swift` (each with
its demo strokes in `PlumeRender/.../CraftDemo+<Batch>.swift`, private helpers prefixed per batch):

| Batch file | Page | Brushes |
|---|---|---|
| Rides | Rails & Rides | Railway Track, Roller Coaster, Toy Train, Monorail, Marble Run, Water Slide, Suspension Bridge, Truss Bridge, Rope Bridge, Boardwalk |
| Walls | Structures | Brick Wall, Dry Stone Wall, Battlements, Great Wall, Sandcastle, Hedge Maze, Brick Tunnel (walk-through), Roman Aqueduct, Stone Arch Bridge, Basalt Columns |
| Made | Structures | Picket Fence, Wrought-Iron Railing, Street Lamps, Industrial Pipes, Domino Run, Staircase, Building Bricks, Voxel Blocks, Mosaic Border, Treehouse Walkway |
| Architecture | Architecture | Colonnade, Gothic Tracery, Torii Gates, Pagoda Eaves, Greenhouse, Pergola, Canal Houses, Skyline, Lattice Tower, Stone Lanterns |
| Woodland | Forest | Weeping Willow, Spider Web, Bramble, Shelf Fungus, Roots, Ginkgo, Maple Keys, Glowing Fungi, Bonsai Pine, Spanish Moss |
| Flowers | Garden | Dandelion Clocks, Water Lilies, Venus Flytraps, Passionflower, Tulips, Hydrangea, Bluebells, Succulents, Pumpkin Vine |
| Ocean | Sea | Fish School, Curling Wave, Bubbles, Koi, Manta Rays, Glowing Plankton, Seahorses, Sea Turtles, Shipwreck, Nautilus |
| Sky | Earth & Sky | Aurora, Lava Flow, Meteor Shower, Geodes, Snowflakes, Sunbeams, Canyon Strata, Travertine Terraces, Frost Ferns, Rainbow, Hoodoos |
| Critters | Wildlife (+ Craft) | Starling Murmuration, Fireflies, Honeycomb, Hummingbirds, Penguin March, Snake Scales, Bird Nests, Candles, Pixel Trail |
| Toys | Craft | Fireworks, Clockwork Gears, Circuit Traces, Origami Cranes, Disco Balls, Pinwheels, Paper Planes, Sushi Conveyor, Chocolate Drip, Cable Knit, Piano Keys |

- **Structures** stand in world up along the flattened stroke (the stroke is the base line, or the deck/track);
  pressure sets height where it means something (brick wall, dry stone, basalt, skyline, canyon). They assemble
  behind the tip (bricks drop in course by course, posts before rails). Supports of rides drop to the lowest stroke
  point within a few sizes (chunk-stable), not to the real floor.
- **Vehicles** (coaster cars, toy train, monorail, slide rider) sit at the tip (`includesEnd`), so they ride along
  while drawing. Everything is static: "moving" things are frozen poses.
- **Budget:** keep a kind under ~60k vertices on the 30-unit test stroke; above ~64k the live stroke and its reload
  stop matching (found by several batches; kinds were thinned to fit, 9k-60k now).
- Glow keeps a vertex colour's hue only; dim a glowing part by lowering its glow, not its colour.
- Rough edges reported: blocks are straight between stations, so tight curves gap/overlap (walls, fences, dominoes);
  flat sheets (aurora, sunbeams, wave) thin out seen edge-on; glass is opaque (marble run, greenhouse); the
  murmuration reads faint in dark scenes; cable knit reads as a two-ply twist.
- Contact sheets: `docs/brush-sheet/craft-wave5-{a,b}.png` (colour), `craft-wave5-icons.png` (palette glyphs).

Contact sheets: `docs/brush-sheet/craft-{garden,forest,sea,wildlife,earth}.png`, `docs/brush-sheet/craft-craft.png`
(`craft-nature.png` is the older single Nature page).

## Materials (skins)
Every vertex carries a second material in texcoord0.z (`CraftSkin`, `CraftFinish(skin:amount:)`): the kind in the
whole part, its amount in the fraction. `fs_craft` layers it over the lit colour:
- **translucent** (1): lights behind a leaf, petal, wing or bell shine through in a deeper tint.
- **velvet** (2): a soft rim of light at grazing angles (moss, rose petals, clouds, butterfly scales).
- **iridescent** (3): thin-film colour that turns with the view (beetles, nacre, peacock eyes; pearls a little).
- **wet** (4): darker, richer body under a clear coat with a tight white highlight (dew, pebbles, snails).
One primitive keeps one skin (only the amount varies across it), or the interpolated code would pass through other
kinds. The older nature brushes got skins too (translucent leaves and petals, velvet cloud/coral/feather, wet kelp
floats). Colour variety: `CraftBuilder.vary` (per-element hue/saturation/value drift) and `scheme` (a mix of hues
round the ink, natural fallback colours for grey ink).

## How it works
- **Data:** `BrushKit/CraftKind.swift` (kinds, names, size and pressure ranges, palette family). Descriptors are
  synthesized in `CraftCatalog` (GUID = uuid5 of `plume.craft.<kind>` in the Castle namespace; **never rename a
  kind's raw value**). Geometry class `PlumeCraft`, `GeometryConfig.craft(CraftKind)`, categories from `CraftKind.Family.category` (`.garden`, `.forest`, `.sea`, `.wildlife`, `.earth`, `.craft`).
- **Geometry:** `StrokeKit/Craft/`. `CraftBrush` builds the stroke from its knots (positions, roll, pressure),
  seed, size and colour only, so reload == live (see Chunks for what is rebuilt each frame). `CraftPath` resamples the knots into a Catmull-Rom spine with parallel-transported
  frames, the hand's roll and pressure. `CraftMesh` has smooth tubes, lathes, spheres, parametric sheets (leaves,
  petals, vanes) and facets; triangles are oriented by their vertex normals. Elements are seeded by their index
  along the stroke, so what is already drawn does not jump while the stroke grows; elements near the tip start
  small and grow in.
- **Look:** shader `Plume/Craft` (`Shaders/Craft.metal`, `fs_craft`): Lambert + sky fill, per-vertex gloss
  (texcoord0.x: matte → satin → metal with tinted highlights and a sky reflection) and glow (texcoord0.y: the hue,
  slightly above 1 so it blooms without washing to white).
- **Chunks (cost):** a stroke is built in chunks of 4 brush sizes of arc length; a chunk more than 7 sizes behind
  the tip whose knots have settled is frozen and reused (`CraftBrush.frozen`), so a frame costs about the tail, not
  the whole stroke. Builders anchor every element at an arc length and emit it only in its chunk (`stations`,
  `inWindow`, `includesEnd`); tube rings come from global data (`strandTube`), so chunks meet ring for ring.
  Feather, Ribbon and Tentacle (`CraftKind.isWhole`) are shaped by their whole length and rebuild whole, with half
  the vertex cap. Measured on an M4 Max, release: 0.2-1.6 ms per frame at the end of a 3 m stroke (Tentacle 3 ms
  before its lower cap); before chunking it grew with length (Blossom 4.5 ms at 2 m).
- **Budget:** a stroke ends at 36k vertices (18k for the whole kinds) and the next continues from there.
- **Sound:** `CraftBrush.beats` (one per `CraftKind.beatSpacing` sizes) plays the kit growth cues in the kind's
  material (`CraftKind.sound`: leaves, metal, glass, cloth, magic...) through `StrokeController.soundGrowth`.
- **Tools:** `plume-render --craft out.tilt [--kind NAME] [--white]`, `--craft --list`; icons with
  `python3 -I Tools/castle_icons.py --craft --bin <plume-render>` → `Resources/Brushes/Craft/<kind>.png`.
- **Tests:** `CraftBrushTests` (catalog/GUIDs, solid outward geometry for every kind, glow, live == reload,
  a 3 m stroke that freezes chunks and still equals its reload, stability while growing, beats, seed and size).

## Not verified
- Nothing has been seen on the headset: feel of sizes, rebuild cost per frame on device (unmeasured),
  how the glow reads in passthrough.
- Growth sounds were not heard on the headset; the Mac preview is `docs/audio/craft-sounds.wav` (`plume-render
  --sounds out.wav --craft`, every kind for 1.5 s, left to right).
- Hover preview: the Tilt Brush trail (the brush drawn along the last 0.2 s of pointer motion); a pointer at rest
  shows nothing, as for every other brush. No kit-style ghost.
- Fourth wave known rough edges: a whelk seen straight into the mouth reads as a pink tube; turret shells are a
  little polygonal from the apex; jellyfish frills are jagged and the bells only look see-through lit from behind;
  beetle/dragonfly wings are opaque sheets (no blending), a flying beetle shows its dark belly under lifted elytra.
  Dense kinds were thinned to fit the 36k stroke limit (lavender, pine, moss, oak, shells, anemones, jellyfish, peacock).
- Ideas for the next wave: stitched seam, candy-stripe rope, cobweb (needs two-ended spans), rain streaks,
  autumn leaves, seashells, gears/clockwork chain, origami cranes.
