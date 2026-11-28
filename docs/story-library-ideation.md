# Story library: what people will make with "draw a stroke, a world grows"

*2026-10-19. Ideation only: nothing here is built or scheduled. Builds on `docs/release/v1-plan.md` (15 themes, a
64-theme backlog), `docs/castle-brushes.md` and `../INSPIRATIONS-IDEAS-FOR-NEXT-VERSION/` (Living-Room Kingdoms,
Magic Leap Create). Paths below are under `Packages/PlumeCore/Sources/` unless they start with `docs/`.*

The backlog in v1-plan is organised by **theme** (what a page of the palette is about). This doc is organised by
**story** (what a person sitting in their living room is trying to do), and asks which **pieces**, and which
**procedural techniques**, those stories need. The finding: the stories people tell are about things that *travel*
(a serpent, a train, a whale, a caravan, a comet) far more than things that *stand*, and the kit has only a handful of
travelling pieces today. The dragon is the template for most of them.

## 1. Techniques

### 1.1 The dragon technique: "Spine Sweep"

**Name it Spine Sweep (SS):** the stroke *is* the creature's spine. Resample and smooth it, put a coordinate frame on
every sample, sweep a cross-section whose radius follows a body profile along it, and hang every other part (head,
legs, wings, spines) on the frame at a fixed *fraction* of the body's length. Because the whole piece is rebuilt from the
knots on every new control point, the creature stretches and re-proportions live under the hand.

How the dragon does it (`StrokeKit/Castle/CastleBuilder+Dragon.swift`):

| Step | Code | What it does, and why it feels alive |
|---|---|---|
| Spine | `spine(spacing:)` :12-33, called with `0.45 * u` at :36 | Resamples the raw 3D stroke (not the ground-plane path walls use) every 0.45 modules, then three passes of a [1, 2, 1] filter (:28-31). Walls straighten a wobbly hand with RDP (`CastlePath.straightened`, `CastlePath.swift`:60); the dragon *keeps* the wobble, smoothed, so a shaky hand reads as a sinuous body. |
| Scale from length | :38-42 | Body radius `R = clamp(0.085 * length, 0.75u, 3u)`. A longer stroke is a bigger dragon, not just a longer one. |
| Body profile | `profile(t)` :47-52 | Radius against normalised arc length `t`: thin tail (0.16) rising with smoothstep to full at the shoulders (0.55-0.74), narrowing to 0.6 at the neck. Proportions stay right at any length. |
| Frames | :54-69 | Per sample: tangent from the neighbours (:59), side = `up x tangent` (:60), sign kept continuous with the previous side so loops don't flip (:62), back forced to face up (:63-64). This is what makes it "respond to rotation": climb and the body pitches up, turn and it yaws, dive and the head points down. |
| Sweep | `ring` :70-76, faces :77-93 | 7-sided rings, slightly flattened (0.85), belly colour on the downward faces (:86), per-face tint from `stable`. Stops at the vertex budget (:92). |
| Anchored parts | `frame(at:)` :106-108 | Nearest frame to a fraction of the length. Tail spade at t = 0 (:95-99), back spines every other ring between 0.08 and 0.9 (:101-105), legs at 0.48 and 0.7 (:110-123), wings at 0.66 (:125-143), head boxes in the last frame (:145-168). |
| Live rebuild | `CastleBrush.controlPointsChanged`, `CastleBrush.swift`:56-71 | Rebuilds the whole mesh from knot positions every change; the geometry is a pure function of points, seed, size and colour, so reload equals live. |

What it does **not** do yet (each is a cheap upgrade, see section 4):
- **Wrist roll is ignored.** Only knot *positions* reach the builder (`CastleBrush.swift`:64). The saved
  `ControlPoint` carries orientation, pressure and a timestamp (`TiltFormat/StrokeRecord.swift`:15-19), but the
  builder only ever sees `startOrientation` (for facing). The "twist" people see is the path's 3D direction, not the hand's roll.
- **No banking.** Frames come from world up, so a hard turn doesn't lean the body into it (a roller coaster must).
- **Vertical degeneracy.** Where the tangent is near vertical, `up x tangent` vanishes and the side falls back to the
  previous one (:61): fine for a dragon, wrong for a coaster loop (needs rotation-minimising frames).
- **Legs hang in world down** (:114-115), wings are fixed at 0.66 with no fold: a diving dragon has legs pointing at
  the floor rather than tucked.

The same technique is already used, privately, in three more places, which proves it generalises:
- `dinoFrames` / `dinoTube` (`Kits/CastleBuilder+Dino.swift`:86, :106): the dragon's frames and sweep factored into
  helpers with a radius per point, a skin (belly, back stripes, spots) and caps; `fileprivate` today.
- **Graft (GR)**, the Long Neck (`dinoSauropod`, Dino :258-295): a fixed body, and the *drawn* stroke is translated
  onto its shoulders as the neck (:281, `drawn.map { $0 - path.first + shoulder }`). The stroke becomes one limb.
- **Lead and Trail (LT)**, the Submarine (`reefSubmarine`, Reef :534): the object sits at the end of the stroke,
  heading along its last stretch, and the rest of the stroke is its wake (bubbles). Pterodactyls (Dino :397) and
  jellyfish (Reef :458) place items along the same smoothed spine.

### 1.2 Six more techniques in the kit (and one it could use more)

| Code | Technique | Where it lives today | What it's good for |
|---|---|---|---|
| **CH** | **Convoy**: rigid units laid nose-to-tail along the curve, front at the end of the stroke, each unit's position and heading from its two ends on the path. | `westTrain`, `Kits/CastleBuilder+West.swift`:374-417 (`point(along:at:)`, `CastleBuilder+Structures.swift`:193); track from `westTrack` :294 | Anything that follows a leader: trains, parades, caravans, ducklings, coaster cars. Feels like the dragon (the line bends with your stroke) at a fraction of the vertex cost. |
| **RP** / **SW** | **Repeat along path with variation**; its 3D cousin **Swarm** spreads items in a tube round the spine, densest mid-stroke. | `stationsAlong`, `CastleBuilder+Countryside.swift`:11 (seeded sideways jitter); `CastlePath.stations` :99; `stable(kind, index)` keeps item *i* the same as the stroke grows (`CastleBuilder.swift`:106). Swarm: `reefFishSchool`, `Kits/CastleBuilder+Reef.swift`:272. | Rows (knights, trees, lamps, fences), footprints, flocks, fireflies. |
| **RB** | **Ribbon / channel**: a cross-section (water, banks, kerbs) swept along the *ground* path with per-point headings and seeded width noise. | `river`, `CastleBuilder+Land.swift`:108; `headings` :11, `smoothNoise` :16; `road`, `cityStreet`, `candyChocolateRiver` | Rivers, roads, lava, corridors, racetracks. |
| **ST** | **Rise and stack**: the stroke's height picks how many tiers / scoops / floors; optional sway curve up the stem. | `upright(minimum:)`, `CastleBuilder+Landmarks.swift`:35; `roundTower`, `CastleBuilder.swift`:171; `candyIceCreamTower`, Candy :607; `reefKelp` sway, Reef :219 | Towers, cakes, beanstalks, tornado funnels, geysers. |
| **LF** | **Loop fill**: a closed loop is straightened, ear-clipped and filled, with items scattered inside. | `isClosed`, `CastlePath.swift`:85; `island`, `CastleBuilder+Countryside.swift`:203, `triangulate` :158, point-in-polygon :190; `field`, Land :217; `winterRink`, Winter :491 | Islands, ponds, meadows, forests, orbits, clouds. |
| **SP** | **Span**: two ends define the piece, the middle is computed (towers at fractions of the length, cables, arches down to the ground). | `bridge`, `CastleBuilder+Structures.swift`:11; `cityBridge`, City :722 (towers at 24% and 76%, parabolic cable); `gatehouse`; `fairyPortal` | Bridges, rainbows, garlands, arches, aqueducts. Today neither end knows what it is attached to. |
| **BR** | **Branching**, used once: recursive limbs with seeded fan-out. | `reefBranch`, Reef :197 | Vines' tendrils, great trees, lightning, river deltas. |

Two cross-cutting tools every technique already gets: **lift** (a level piece grows taller where the hand rose,
`CastleMesh.stretchUp`, `CastleMesh.swift`:247, opted out by `KitRegistry.rigid`, `KitRegistry.swift`:83) and
**glow** (`CastleMesh.emissiveAlpha`, `CastleMesh.swift`:220, for windows, lanterns, crystals).

## 2. Stories

87 stories in nine audiences. **Bold** pieces are new; plain ones already ship. The code after a new piece is its
technique (section 1). Delight (1-5) rates the "it stretched and reacted to my stroke" feeling specifically, not how
nice the result looks: 5 means the shape of the stroke *is* the shape of the thing (a serpent, a coaster), 1 means
the stroke only says where to put it.

Totals: 21 stories rate 5 and 9 need nothing new. The techniques the new pieces need, by how many stories need
them: Spine Sweep 21, Convoy 19, Lead and Trail 17, Span 14, Loop fill 13, Repeat 10, Swarm 6, Rise and stack 5,
Ribbon 4, Branching 3, Graft 1.

### A. Kids and family (bedtime stories, play)

| # | Story | Pieces | Delight |
|---|---|---|---|
| A1 | A grandparent draws a river across the rug, then a dragon flies along it to the keep where the princess waits. | River, Dragon, Keep, Tower | 5 |
| A2 | "The lonely sea serpent": a child draws loops over a lake and a serpent arcs in and out of the water. | Lake, **Sea Serpent** (SS) | 5 |
| A3 | "Choo-choo to Grandma's": a parent draws a looping track round the coffee table and a wooden train with animal wagons follows every bend. | **Toy Train** (CH), Village, Trees | 5 |
| A4 | Jack and the Beanstalk: one wiggly upward stroke and a beanstalk twists up to a cloud with a castle on it. | **Vine** (SS+BR), **Cloud** (LF), Keep, Tower | 5 |
| A5 | Make Way for Ducklings: a curvy line across a pond, the mother duck leads and the ducklings follow each bend. | Lake, **Animal Parade** (CH) | 4 |
| A6 | The Very Hungry Caterpillar: segments follow a wiggle across the leaves; a flick at the end releases butterflies. | **Caterpillar** (SS), **Butterflies** (SW), Trees | 4 |
| A7 | Kite day: a sweep across the sky puts a kite at the end and its tail bows along the curve over a field. | **Kite** (LT), Field, Trees | 4 |
| A8 | Noah's ark: animals two by two in a line up to the ship, a rainbow over it afterwards. | **Animal Parade** (CH), Pirate Ship, **Rainbow** (SP) | 4 |
| A9 | Snakes and ladders, for real: snakes slither down the drawn paths, ladders go up. | **Snake** (SS), Ladder, Field | 3 |
| A10 | After the storm: a cloud, then a two-ended arc becomes a rainbow touching down on two hills. | **Cloud** (LF), **Rainbow** (SP), **Hills** (LF) | 4 |
| A11 | Whale song: draw a breach arc over the lake; the whale leaps exactly along it, spray where it re-enters. | Lake, **Whale** (SS+LT) | 5 |
| A12 | "Who made these tracks?": a path of footprints across the table ends at a T. rex. | **Footprints** (RP), T. Rex, Ferns | 3 |
| A13 | The fairy lantern walk: a winding path, fireflies drifting along it to a glowing portal. | Stepping Stones, **Fireflies** (SW), Portal, Toadstools | 4 |

### B. Teachers and education

| # | Story | Pieces | Delight |
|---|---|---|---|
| B1 | Lewis and Clark: the teacher draws the route; canoes follow the river, a camp at each bend. | River, **Boats** (CH), Tents | 4 |
| B2 | The Silk Road: a route across the dunes, a camel caravan follows it to a market. | Dunes, **Caravan** (CH), Market | 4 |
| B3 | The water cycle: rain cloud over a mountain, a waterfall, a river to the lake. | **Cloud** (LF), **Mountains** (RP+ST), **Waterfall** (RB), River, Lake | 4 |
| B4 | The Great Wall: a wall that rides up and down a line of hills (lift already raises walls). | Wall, Tower, **Hills** (LF) | 3 |
| B5 | Bird migration: a big arc across the room-sized map and a V of geese flies it. | **Bird Flock** (SW), Island | 4 |
| B6 | DNA: draw a slow upward twist; the double helix follows it with base pairs as rungs. | **DNA Helix** (SS) | 5 |
| B7 | Weather: a tornado's track drawn across a town, the funnel at the end of the stroke. | **Tornado** (LT+ST), Village, Field | 4 |
| B8 | The solar system: loops become orbits with planets; a comet streaks in on a long ellipse. | **Orbit** (LF), **Comet** (LT) | 4 |
| B9 | Ancient Egypt: the Nile, pyramids, feluccas sailing the river. | Nile, Pyramid, Felucca, Palms | 3 |
| B10 | The transcontinental railroad meeting in the middle. | Railroad, Steam Train, Mesa, Main Street | 4 |
| B11 | Volcanoes: lava flows down the drawn channel to the sea. | Volcano, **Lava Flow** (RB), Lake | 4 |
| B12 | Ocean food chain: kelp, a school of fish, a shark weaving through, a whale below. | Kelp, Fish School, **Big Fish** (SS), **Whale** (SS+LT) | 4 |
| B13 | Rome: an aqueduct carries water from the hills to the city. | **Aqueduct** (SP), **Hills** (LF), Road, Temple | 3 |
| B14 | Evolution: a branching tree of life, animals on the tips. | **Great Tree** (BR), **Animal Parade** (CH) | 3 |

### C. Tabletop RPG game masters

| # | Story | Pieces | Delight |
|---|---|---|---|
| C1 | The road the party travels, the ambush at the bridge. | Road, Bridge, River, Trees, Knights | 3 |
| C2 | The kraken rises: each tentacle is its own stroke out of the water round the ship. | Pirate Ship, **Kraken** (GR) | 5 |
| C3 | The purple worm: one arc out of the ground and back in, a crater at each end. | **Sand Worm** (SS) | 5 |
| C4 | The dragon circles the lair before the party's eyes. | Dragon, Cliff, Treasure, Keep | 5 |
| C5 | The rope bridge over the chasm sags exactly as the GM drew it. | Cliff, **Rope Bridge** (SP) | 5 |
| C6 | The dungeon: draw the corridor and walls, torches and doors appear along it. | **Dungeon Corridor** (RB) | 3 |
| C7 | The siege of the city. | Rampart, Catapult, Cavalry, Knights, Tents | 3 |
| C8 | The Underdark river: boats under a tunnel of rock. | River, **Boats** (CH), **Tunnel** (SP) | 3 |
| C9 | Wyvern riders patrol the border along the GM's stroke. | **Dragon Variants** (SS), Wall | 4 |
| C10 | The wizard's spell: a glowing trail that ends at the target. | **Wisp Trail** (LT), Wizard Tower | 4 |
| C11 | Wilderness encounter map: a loop becomes a forest with a clearing. | **Forest** (LF), Road | 3 |

### D. Writers and worldbuilders

| # | Story | Pieces | Delight |
|---|---|---|---|
| D1 | A continent: a loop, a mountain spine, rivers to the sea, towns on the banks. | Island, **Mountains** (RP+ST), River, Village | 4 |
| D2 | Trade routes between three cities, caravans on each. | Road, **Caravan** (CH), Market | 4 |
| D3 | A war on the map: armies along front lines. | Cavalry, Knights, Palisade, Tents | 3 |
| D4 | Floating sky islands chained together. | Island, **Rope Bridge** (SP) | 4 |
| D5 | Leviathans: the migration of the great sea beasts round the world. | **Sea Serpent** (SS), **Whale** (SS+LT) | 5 |
| D6 | A dragon lineage: one of each kind side by side. | Dragon, **Lunar Dragon** (SS), **Dragon Variants** (SS) | 5 |
| D7 | The magic system: ley lines of light between stone circles. | Stone Circle, **Wisp Trail** (LT) | 4 |

### E. Hobbyists

| # | Story | Pieces | Delight |
|---|---|---|---|
| E1 | A model railroader roughs out a layout: a loop round the village, a tunnel through the hill. | **Toy Train** (CH), Railroad, **Tunnel** (SP), **Hills** (LF), Village | 5 |
| E2 | A gardener plans beds, borders and a path. | **Meadow** (LF), **Fence & Hedge** (RP), Stepping Stones | 3 |
| E3 | An architecture sketch of a street. | Skyscraper, Brownstones, Street, Park | 2 |
| E4 | A coaster fan draws a 3D loop; the track banks, supports drop to the floor, the cars ride it. | **Roller Coaster** (SS+CH+SP) | 5 |
| E5 | A marble-run maker draws a spiral down from the shelf. | **Chute** (SS) | 5 |
| E6 | An aquarium keeper's dream tank. | Coral, Kelp, Fish School, **Big Fish** (SS), Anemones | 3 |
| E7 | A hiker plans a summit day: switchbacks up the mountain, walkers on the trail. | **Mountains** (RP+ST), Road, **Walkers** (CH) | 4 |
| E8 | A skater designs a park of ramps and bowls. | **Chute** (SS) | 3 |
| E9 | A sailor sets a regatta course round the buoys. | Lake, **Boats** (CH) | 3 |

### F. Holidays and celebrations

| # | Story | Pieces | Delight |
|---|---|---|---|
| F1 | Lunar New Year: a weaving stroke and the dragon dances it, on poles over its dancers. | **Lunar Dragon** (SS) | 5 |
| F2 | Christmas Eve: Santa's sleigh and eight reindeer follow the stroke over the rooftops. | **Reindeer Team** (CH), Log Cabin, Snowy Pines | 5 |
| F3 | A birthday: a cake as tall as the stroke, streamers curling round it. | **Birthday Cake** (ST), **Ribbon** (SS) | 4 |
| F4 | Fourth of July: upward strokes become rockets that burst where you let go. | **Firework** (LT) | 4 |
| F5 | Halloween: a ghost's trail round the haunted house, bats overhead. | **Wisp Trail** (LT), **Bird Flock** (SW), Keep | 4 |
| F6 | Easter: the bunny's hops leave eggs at every landing. | **Footprints** (RP), **Meadow** (LF) | 3 |
| F7 | A wedding garden: a flower arch and strings of lights between the trees. | **Flower Arch** (SP), **Garland** (SP), Glow Flowers | 4 |
| F8 | Christmas: tree, garlands between the lamps. | Christmas Tree, **Garland** (SP), Candy Lamps | 3 |
| F9 | Lantern festival: lanterns drift up along the stroke into the sky. | **Fireflies** (SW) | 4 |
| F10 | Day of the Dead: a marigold path to the altar, papel picado overhead. | **Fence & Hedge** (RP), **Garland** (SP) | 3 |
| F11 | A parade down Main Street: floats, a marching band, balloons. | Street, **Parade** (CH), **Balloons** (LT) | 4 |

### G. Calm, therapy and meditation

| # | Story | Pieces | Delight |
|---|---|---|---|
| G1 | A koi follows your slow stroke round the pond, again and again. | Koi Pond, **Big Fish** (SS) | 4 |
| G2 | Breath vine: one slow upward stroke per breath, leaves unfurl along it. | **Vine** (SS+BR) | 4 |
| G3 | Letting go: paper boats drift down a calm river and away. | River, **Boats** (CH) | 4 |
| G4 | Whale lullaby: one slow arc, one slow whale. | **Whale** (SS+LT) | 5 |
| G5 | Star map: connect the stars, a shooting star across them. | **Comet** (LT) | 3 |
| G6 | A garden of worries: each loop fills with flowers. | **Meadow** (LF) | 3 |
| G7 | Fireflies at dusk along a lazy line. | **Fireflies** (SW), Trees | 4 |

### H. Social and sharing

| # | Story | Pieces | Delight |
|---|---|---|---|
| H1 | An anniversary: a heart-shaped loop fills with roses. | **Meadow** (LF) | 3 |
| H2 | Birthday surprise: a dragon flies past towing a banner with the name on it. | Dragon, **Banner Plane** (LT) | 5 |
| H3 | A message in the sky: a biplane skywrites along the stroke. | **Banner Plane** (LT) | 5 |
| H4 | Two friends over SharePlay each draw a road from their side; they meet at a bridge. | Road, Bridge | 3 |
| H5 | A get-well card: a bunch of balloons whose strings follow the stroke. | **Balloons** (LT) | 4 |
| H6 | A proposal under a rainbow and fairy lights. | **Rainbow** (SP), **Garland** (SP) | 4 |
| H7 | A kid's gift: the whole family as a parade of animals. | **Animal Parade** (CH) | 4 |

### I. Professionals

| # | Story | Pieces | Delight |
|---|---|---|---|
| I1 | Previs: a director draws a camera move; a camera rides it with frustum ticks. | **Camera Path** (LT) | 3 |
| I2 | Set and stage design: seating, banners, rigging lights. | **Seating** (RP), Banner, **Garland** (SP) | 2 |
| I3 | Event planning: tables round the dance floor in a loop. | **Seating** (RP) | 2 |
| I4 | Landscape architecture: hedges, beds, a path, trees. | **Fence & Hedge** (RP), **Meadow** (LF), Trees, Stepping Stones | 3 |
| I5 | Theme-park concept: a coaster, a log flume, food trucks. | **Roller Coaster** (SS+CH+SP), **Chute** (SS), Food Truck | 5 |
| I6 | Urban planning: a tram line down a new street. | Street, **Toy Train** (CH, tram skin), Cars | 3 |
| I7 | Level blockout: cliffs, a road, a dungeon run. | Cliff, Road, **Dungeon Corridor** (RB) | 3 |
| I8 | A coach draws plays; the players run the routes. | **Walkers** (CH) | 3 |

## 3. New pieces, prioritised

52 distinct new pieces appear in the stories. Ranked by stories unlocked x delight, divided by cost, and favouring
pieces whose shape *is* the stroke. "Stories" counts the stories in section 2 that use the piece. Effort: **S** is a
day or two, mostly reuse; **M** needs a new shared helper or capability (section 4).

Most of the list is **skins over five builders**. Build the builder once and each skin is a table of proportions,
parts and colours, the way `KitPieceSpec` tables already work:
- **Sweep** (SS): Sea Serpent, Snake, Whale, Lunar Dragon, Big Fish, Dragon Variants, Caterpillar, Sand Worm, Vine,
  Chute, Roller Coaster track, DNA Helix, Ribbon.
- **Convoy** (CH): Toy Train, Animal Parade, Caravan, Reindeer Team, Boats, Walkers, Parade, coaster cars.
- **Trail** (LT): Kite, Comet, Wisp Trail, Banner Plane, Balloons, Firework, Tornado, Camera Path.
- **Sag span** (SP, keeps the drawn curve): Rope Bridge, Garland, Rainbow, Flower Arch, Aqueduct, Tunnel.
- **Loop scatter** (LF): Meadow, Forest, Cloud, Hills, Orbit.

### First wave (top 10)

| # | Piece | Tech | Stories | Effort | Build notes |
|---|---|---|---|---|---|
| 1 | **Sea Serpent** (+ a ground **Snake** mode) | SS | 3 | S | The dragon's `spine`, frames and sweep with no wings or legs; a longer, even profile; a fin crest instead of spines. Water mode drops the rings below the water height (the stroke's `minY`, or a lake under it) and rings each crossing with foam, so an up-and-down stroke reads as humps breaking the surface. Snake mode: flattened rings, lying on the surface, the head lifting off the last 10%. |
| 2 | **Whale** | SS+LT | 4 | S | A short, fat profile (the radius clamp at 0.12 of the length), flukes flat across the side vector at t = 0, a spout and splash ring where the stroke crosses the water. A breach arc drawn over the lake is the whole gesture. |
| 3 | **Toy Train** | CH | 3 | S | `westTrain` and `westTrack` almost unchanged, with a wooden-toy skin (round wheels, painted wagons, animals peeking out) and a tram skin for planners. The cheapest high-delight piece in the list. |
| 4 | **Animal Parade** | CH | 4 (10 with its Caravan, Reindeer Team, Walkers and Parade skins) | S-M | The Convoy builder made generic: a leader at the end of the stroke and followers spaced by their own lengths. Reuses `westHorse`, `winterReindeer`, `winterPenguin`, `triceratops`; adds a duck and an elephant (trunk holding the tail in front). |
| 5 | **Lunar Dragon** | SS | 2 | S | Dragon spine without wings, a longer even profile, a scalloped mane, whiskers and a pearl ahead of the head; poles down to a dancer every N frames. The New Year video moment. |
| 6 | **Vine** (Beanstalk) | SS+BR | 2 | S | A thin `dinoTube` along the smoothed spine, leaves at `stable` stations alternating sides, tendrils from `reefBranch`. Drawn upward it is a beanstalk; along a wall it climbs. |
| 7 | **Boats** | CH | 4 | S | Canoes, paper boats, sailboats, rowing boats from `pirateHull` (Pirate :89) at a smaller scale, convoyed along the stroke with a V wake each. Pairs with River, Lake and Nile. |
| 8 | **Rope Bridge** | SP | 2 | S | Planks along the *raw 3D* stroke (the existing Bridge straightens it and drops arches to the ground), so the sag is exactly as drawn; rope rails and posts at both ends. The first two-ended piece that keeps the hand's curve. |
| 9 | **Roller Coaster** | SS+CH+SP | 2 (plus the Chute skins: 5) | M | Rails swept with **banked, rotation-minimising** frames (section 4.1), cross-ties every half module, a support from each Nth frame down to the surface under it, a convoy of cars. The poster child for "draw in your room". |
| 10 | **Garland** | SP | 5 | S | Bunting, fairy lights (emissive), papel picado or flower swags hung along the drawn sag, between two posts or two existing pieces. Broadest reach of any span piece; cheap. |

**Why these ten.** Eight of the ten are travelling or sagging pieces whose shape is the stroke, so they deliver the
dragon feeling the owner likes, and most are skins on two builders (Sweep and Convoy) that the code already contains
in private form: `dinoFrames`/`dinoTube` and `westTrain`. Together they complete 18 stories (27 with the 9 that need
nothing new) and appear in 30, and they reach all nine audiences. Three are video moments (Sea Serpent breaking the
water, the whale breach, the Lunar Dragon dance). Only the coaster needs a new capability (banking), and that same
capability also improves the dragon.

### Second wave (11-25)

| # | Piece | Tech | Stories | Effort | Notes |
|---|---|---|---|---|---|
| 11 | **Rainbow** | SP | 3 | S | Seven bands swept along the stroke, each band offset across the side vector; ends sink into a cloud or a hill. |
| 12 | **Big Fish** (shark, koi, dolphin) | SS | 3 | S | A short sweep with fins at fixed fractions; koi for the existing Koi Pond. |
| 13 | **Chute** (marble run, slide, log flume, half-pipe) | SS | 3 | S after #9 | A U-section swept on the coaster's frames, legs to the surface. |
| 14 | **Fireflies** (and sky lanterns) | SW | 3 | S | `reefFishSchool` spread with emissive orbs; lanterns rise along an upward stroke. |
| 15 | **Wisp Trail** (spell, ghost, ley line) | LT | 3 | S | A glowing ribbon tapering towards the start, a bright head at the end. |
| 16 | **Banner Plane** (skywriting) | LT | 2 | S | A biplane at the end, a towed banner or a smoke tube along the stroke behind it. Delight 5 in both stories. |
| 17 | **Caravan** | CH | 2 | S after #4 | Camels and wagons as Convoy skins. |
| 18 | **Reindeer Team** | CH | 1 | S after #4 | Eight reindeer and a sleigh in one convoy (today's Reindeer Sled places one sled per station). |
| 19 | **Dragon Variants** (wyvern, griffin, phoenix) | SS | 2 | S | Parts tables on the dragon builder: feather wings, two legs, flame tail (emissive). |
| 20 | **Kite** | LT | 1 | S | A diamond kite at the end of the stroke, its tail of bows along the rest. |
| 21 | **Comet** | LT | 2 | S | Emissive head, tapering tail from the swept profile. |
| 22 | **Bird Flock** (geese, gulls, bats) | SW | 2 | S | Swarm in a V or a loose cloud along the stroke. |
| 23 | **Balloons** | LT | 2 | S | A bunch at the end of the stroke, strings following its curve down to a hand or a post. |
| 24 | **Cloud** | LF | 3 | S | Loop filled with overlapping `ball`s; optional rain streaks to the surface. |
| 25 | **Meadow** (flowers, roses, wheat) | LF | 5 | S | `field`'s loop fill with scattered flowers; low delight, broad reach. |

### Third wave (26-38)

| # | Piece | Tech | Stories | Effort | Notes |
|---|---|---|---|---|---|
| 26 | **Hills** | LF | 4 | M | Needs the Terrain brush (Kingdoms proposal #2): a heightfield inside a loop. |
| 27 | **Mountains** | RP+ST | 3 | S | Peaks along a ridge, height from the hand's lift (`stretchUp`), snow caps. |
| 28 | **Fence & Hedge** (picket, hedge, marigold border) | RP | 3 | S | Like `palisade` and `candyCaneFence`. |
| 29 | **Tunnel** | SP | 2 | S | A portal mouth at each end of the stroke, a rock hump between. |
| 30 | **Walkers** (hikers, runners, a school group) | CH | 2 | S after #4 | People skins of Convoy (the Knights figure kit). |
| 31 | **Footprints** (and bunny hops with eggs) | RP | 2 | S | Alternating prints along the path; a piece at the end. |
| 32 | **Kraken** | GR | 1 | M | Each tentacle is its own stroke, grafted onto one body (needs 4.4). Delight 5. |
| 33 | **Sand Worm** | SS | 1 | S | Segmented sweep with a crater ring where the stroke crosses the surface. Delight 5. |
| 34 | **Caterpillar** | SS | 1 | S | Ball segments along the spine, legs on each. |
| 35 | **DNA Helix** | SS | 1 | S (M with roll) | Two strands offset round the spine; the twist rate from wrist roll (4.2) makes it a 5. |
| 36 | **Firework** | LT | 1 | S | A trail up to the release point and a radial burst there. |
| 37 | **Tornado** | LT+ST | 1 | S | Funnel at the end of a ground track, debris along it. |
| 38 | **Waterfall** | RB | 1 | M | River run over an edge into a mist pool; the signature of the Kingdoms "waterfall demo". |

**Later** (one story each, or low delight): Lava Flow, Dungeon Corridor, Parade, Ribbon, Birthday Cake, Orbit,
Great Tree, Lightning, Flower Arch, Aqueduct, Butterflies, Seating, Camera Path, Forest.

## 4. Kit-system capabilities these need

Ordered by how many pieces they unlock. None of them breaks the rule that a stroke's geometry is a pure function of
its saved control points, seed, size and colour.

1. **A shared Sweep helper with banking and rotation-minimising frames.** Promote the dragon's frames and
   `dinoFrames`/`dinoTube` (Dino :86, :106, `fileprivate` today) into one `CastleBuilder+Sweep.swift`: spine, frames,
   a profile curve, `frame(at:)` anchors and a parts table. Add (a) a **rotation-minimising (parallel transport)**
   frame option for strokes that go vertical or loop, where `up x tangent` degenerates (Dragon :60-61); (b) **banking**
   from signed curvature (roll the frame into turns), which coasters need and which would also make the dragon lean.
   Unlocks the 13 Sweep pieces.
2. **Pass the whole control point to the builder, not just its position.** `CastleBrush.controlPointsChanged` maps
   knots to positions (`CastleBrush.swift`:64) though each saved `ControlPoint` has orientation, pressure and
   `timestampMs` (`TiltFormat/StrokeRecord.swift`:15-19). Give `CastlePath` parallel `rolls`, `pressures` and `times`.
   Then: **wrist roll** twists a DNA helix, banks a dragon, rolls a ribbon; **pressure** (pinch, or the Muse stylus)
   sets girth (a fat-bellied serpent where you pressed); **speed** from timestamps sets gait (a fast stroke is a
   galloping parade, wings spread; a slow one a crawl). All saved already, so reload stays exact. Old strokes have
   default values: no change.
3. **A Convoy helper.** Generalise `westTrain`'s loop (West :392-402) into `convoy(units:gap:)` returning a
   centre and heading per unit, with the leader at the end of the stroke. Unlocks 8 pieces and the coaster's cars.
4. **Two-ended and attached pieces.** A Rope Bridge, Garland or Rainbow should land its ends *on* the cliff, tower
   or tree it was drawn between, and a Kraken's tentacles should grow from one body. Needs the Kingdoms proposal's
   context (#4 there): a piece may read strokes committed **before** it, so reload rebuilds the same scene.
   Simplest first step: snap an end to the nearest earlier stroke's anchor points within a module.
5. **Rig hints for the Play layer** (v1-plan idea 3). Castle geometry pads its texcoords with zeros
   (`CastleBrush.swift`:69). Write each vertex's normalised arc length `t` and its side (-1 ... 1) into that UV, and a
   vertex shader can slither a serpent, flap the dragon's wings (vertices past the wing root, by side), wave a
   garland or roll a convoy along its own track, with no rebuild and nothing saved. One data change makes every Sweep
   and Convoy piece animatable.
6. **Water awareness.** Sea Serpent, Whale, Boats and Waterfall want the water height under them: a Lake or River
   earlier in the scene, else the stroke's own lowest point. Same context as 4.
7. **A sample gesture per new gesture shape.** `KitGesture` (`BrushKit/CastlePiece.swift`:129) has run, point, up,
   ramp, loop and air. Serpents and coasters want an **arc** (up and down again, so the ghost preview shows a
   breach) and spans want a **sag**. These only change previews, icons and hints (`CastleGhost`).
8. **Budget and level of detail.** A 9-sided coaster rail with supports, or a 40-unit parade, approaches the
   60,000-vertex cap (`CastleMesh.swift`:26) faster than a dragon. Sweep pieces should drop ring sides with length,
   and Convoy units should switch to a simpler mesh past the first ten. Still unmeasured on the headset.
