# 07: Sample sketches. Where to find ones we may legally bundle

Status (2026-10-13): **57 samples are bundled** in `Resources/Samples/` (61 MB, see "Bundled" and "Round 2" at the end), in Release builds too. Counsel has not cleared them. Not legal advice.

## Bottom line

- **Do not bundle the upstream `Support/Sketches/Promoted` set.** They are artists' work, the files carry **no author metadata**, and the repo's Apache-2.0 grant is for code. This matches `docs/legal-and-licensing.md` and `docs/00-content-brief.md` (fixtures only).
- **The best source is Icosa Gallery** (the community successor to Google Poly). Its public API tags every asset with a license and exposes the original `.tilt` file. Counts at query time, all with a `.tilt` format: **63,390** assets, of which **56,876 are CC-BY 3.0** (11,592 flagged "curated"), **25 are CC-BY 4.0**, **5 are CC0**.
- **CC-BY 3.0 allows commercial use with attribution**, which fits "licensed" content, but it needs a credits entry per sketch and a rights check on each pick (see "Risks").
- Below are ~37 CC-BY picks with original subject matter and headset-friendly size, an 8-piece fashion set under CC-BY 4.0 that may pair with the DressForm scene, and three Apache-2.0 demo sketches from open-source repos whose authorship still needs checking.
- **The upstream `Intro` sketches are out too:** a Plume render of `Intro_Sketch_Simple.tilt` shows the Tilt Brush hexagon logo and "Powered by Tilt Brush" drawn as strokes, which `docs/legal-and-licensing.md` forbids us to ship.

## Sources, ranked by how safe they are to bundle

| Source | License | Files | Verdict |
|---|---|---|---|
| Demo sketches in open-source repos (below) | Apache-2.0 repo | 3 `.tilt` | Most promising, but I have not opened these files, so authorship is unverified. Check `metadata.json` for each. |
| `Support/Sketches/Intro/*` in the upstream repo | Apache-2.0 repo; embedded `Authors: ["Monica"]` | 2 `.tilt` (3.1 MB, 8.3 MB) | **No.** `Intro_Sketch_Simple` draws the Tilt Brush logo (see render check). `Intro_Sketch_Full` not rendered; assume the same. |
| Icosa Gallery, CC-BY 4.0 | Per asset, attribution | 25 | Good, but small and uncurated. The IFA Paris "Look" series is the standout. |
| Icosa Gallery, CC-BY 3.0 (restored Poly archive) | Per asset, attribution | ~56.9k | Largest pool. About one in five (11,592) carries the Poly-era "curated" flag. Needs per-asset rights check. |
| Icosa Gallery, CC0 | Public domain | 5 | All uncurated; four are 520k-3.3M triangles. Only `Cube` is light and it is a red cube. Not useful. |
| `Support/Sketches/Promoted/*` | Artists' work, no author metadata | 11 | **Fixtures only.** |
| Spatial Canvas Vault (Gumroad, $40+) | Not stated | 199 | Skip: no license terms found. |
| Sketchfab Tilt Brush exports | Per model | glTF, not `.tilt` | Not directly usable; Plume reads `.tilt`. |

### Apache-2.0 demo sketches in open-source repos (unverified)

| File | Repo | Size | Notes |
|---|---|---|---|
| `dist/formats/tilt/all_brushes.tilt` | icosa-foundation/gallery-viewer | 180 KB | A sketch using every brush: a natural "brush tour" sample. |
| `Resources/Fixtures/brush_cafe_experimental.tilt` | icosa-foundation/godot-tilt-loader | 1.5 MB | Experimental brushes demo. |
| `Assets/Resources/EmbeddedSketches/NoodlesCabin.tilt` | icosa-foundation/open-brush | 12.7 MB (stored unpacked) | Large; check headset budget first. May carry Open Brush branding. |

Also exists but is not a sample: `tests/data/sketch1.tilt` (53 KB) in google tilt-brush-toolkit, a parser test file.

## Icosa Gallery shortlist (CC-BY 3.0, curated, original subject matter)

Selection rules: license exactly CC-BY 3.0 (no ND), flagged curated, 15k-450k triangles, ranked by likes, then picked by eye from thumbnails for variety. Triangle counts are the gallery's glTF conversion, a proxy for load, not Plume's stroke count.

### Characters and creatures

| Title | Artist | Asset | Tris | Year |
|---|---|---|---:|---|
| [Ronin](https://icosa.gallery/view/bpVSWyGiKAv) | Joshua | `bpVSWyGiKAv` | 44k | 2018 |
| [Tiger](https://icosa.gallery/view/0RVilJ_ibqY) | Hamish McCartan | `0RVilJ_ibqY` | 75k | 2018 |
| [Colorful Man](https://icosa.gallery/view/2s0cpvWShgk) | Lisa Padilla | `2s0cpvWShgk` | 109k | 2018 |
| [Human Lights](https://icosa.gallery/view/2eG5PsV3x_c) | Matt H | `2eG5PsV3x_c` | 20k | 2018 |
| [first try](https://icosa.gallery/view/euojaPgAlG_) | the Qtt | `euojaPgAlG_` | 52k | 2020 |
| [Sea Dragons](https://icosa.gallery/view/cd0RjfD2nAY) | Isaac Hilman | `cd0RjfD2nAY` | 356k | 2020 |
| [shark](https://icosa.gallery/view/fdTvOpJyrdw) | Юрий Худов | `fdTvOpJyrdw` | 135k | 2020 |
| [Great Gray Dragon](https://icosa.gallery/view/0gKTA4R2yq9) | Nicolas Ångnell | `0gKTA4R2yq9` | 278k | 2018 |
| [Precious](https://icosa.gallery/view/9F-o49E0vdY) | 3Donimus | `9F-o49E0vdY` | 166k | 2018 |
| [Gazer](https://icosa.gallery/view/3mb0ie2Kbb0) | Justin Larson | `3mb0ie2Kbb0` | 225k | 2018 |
| [Fender my Snake-friend](https://icosa.gallery/view/1G4K1cwjuv9) | Jan Inge Andersen (Jia) | `1G4K1cwjuv9` | 46k | 2018 |

### Light worlds (best for the animated additive brushes)

| Title | Artist | Asset | Tris | Year |
|---|---|---|---:|---|
| [Prism City -  by Sutu](https://icosa.gallery/view/cUNHGy6kETz) | Sutu | `cUNHGy6kETz` | 148k | 2017 |
| [Electric City](https://icosa.gallery/view/c6nRJahBCOf) | Máté Varga | `c6nRJahBCOf` | 95k | 2018 |
| [Dreamland](https://icosa.gallery/view/6ReKpiLtbx7) | Detlef Heußen (Grader) | `6ReKpiLtbx7` | 299k | 2020 |
| [The Entrance](https://icosa.gallery/view/bx_Dr4bgbhU) | Miguelangelo Rosario | `bx_Dr4bgbhU` | 223k | 2019 |
| [Infinity](https://icosa.gallery/view/bFEBoO1qg3k) | Krzysztof Gryzka | `bFEBoO1qg3k` | 92k | 2018 |
| [Dark Portal](https://icosa.gallery/view/adUskeBRSNX) | Emma Bittman | `adUskeBRSNX` | 71k | 2018 |
| [Dance Floor 01 TheWaveVR](https://icosa.gallery/view/92dcwgzudE_) | lovedoll | `92dcwgzudE_` | 65k | 2018 |
| [Sphere Dasboard 3](https://icosa.gallery/view/3wWm3bj-oi9) | Anzca | `3wWm3bj-oi9` | 96k | 2018 |
| [NUSPLORG2 | HEXRX](https://icosa.gallery/view/9Vdl6JZ01Hq) | Simon W | `9Vdl6JZ01Hq` | 175k | 2018 |
| [NUSPLORG6 | Hannibal's Secret](https://icosa.gallery/view/5NVkoBL1iRr) | Simon W | `5NVkoBL1iRr` | 263k | 2018 |
| [SPLENE | I Swear](https://icosa.gallery/view/b2p9EI2DF9T) | Simon W | `b2p9EI2DF9T` | 198k | 2019 |
| [SPLOBJ | Jane Travolta](https://icosa.gallery/view/b1n0Onp0-M0) | Simon W | `b1n0Onp0-M0` | 276k | 2019 |
| [spincolor](https://icosa.gallery/view/4E8tqkfzvBR) | Ryan C | `4E8tqkfzvBR` | 333k | 2020 |

### Scenes and objects

| Title | Artist | Asset | Tris | Year |
|---|---|---|---:|---|
| [The Earth Mage](https://icosa.gallery/view/eKfMAiyDxxW) | Kayla Koorts | `eKfMAiyDxxW` | 243k | 2020 |
| [X-ray Binary](https://icosa.gallery/view/dHc-jxM7lfy) | Jens Stücker | `dHc-jxM7lfy` | 444k | 2020 |
| [Man on the moon](https://icosa.gallery/view/dRZqLHNYRpy) | Landon Strempel | `dRZqLHNYRpy` | 69k | 2020 |
| [Halloween](https://icosa.gallery/view/4qrzoAcc0bp) | Sferovery Art | `4qrzoAcc0bp` | 40k | 2019 |
| [crystals](https://icosa.gallery/view/3h-seVNx_0p) | Andrea Zvinakis | `3h-seVNx_0p` | 211k | 2017 |
| [submarine](https://icosa.gallery/view/cjykqWH7FPc) | Sferovery Art | `cjykqWH7FPc` | 235k | 2020 |
| [f18 jet](https://icosa.gallery/view/0dUMpp1Aa0C) | felix stief | `0dUMpp1Aa0C` | 19k | 2018 |
| [Auto Aubundance](https://icosa.gallery/view/aXFCUvibNxv) | Emma Bittman | `aXFCUvibNxv` | 310k | 2017 |
| [Isaac](https://icosa.gallery/view/7SnBIShNx_4) | Meredith Lear | `7SnBIShNx_4` | 328k | 2018 |
| [Dragon innards](https://icosa.gallery/view/c10Gpq1YdGC) | Bartosz Cichonski | `c10Gpq1YdGC` | 119k | 2018 |
| [Having a giggle](https://icosa.gallery/view/8egyxeVZh6x) | Izzy Parkinson | `8egyxeVZh6x` | 98k | 2017 |
| [Elizaveta Belaya / City](https://icosa.gallery/view/7yXZK60D3vA) | VR Day Minsk | `7yXZK60D3vA` | 40k | 2017 |
| [New Year 2100 Paris](https://icosa.gallery/view/5njF6Zuc7vD) | yaelm | `5njF6Zuc7vD` | 130k | 2018 |

## Fashion set for the DressForm scene (CC-BY 4.0, IFA Paris, June 2026)

Eight "Look" sketches by IFA Paris (Looks 33, 34, 69-74), all CC-BY 4.0. IFA Paris has four other TILT uploads that we cannot use: three are CC BY-ND (`pink dress`, `demo`, `cute dress`) and one is an older CC-BY 3.0 (`dresssssss`, 6.5k triangles, not viewed). From the thumbnails they read as fashion looks, some garment-like and some more scene-like; whether they sit well on the DressForm mannequin (see `docs/environments.md`) needs a look in Plume. 

| Title | Artist | Asset | Tris | Year |
|---|---|---|---:|---|
| [Look 33](https://icosa.gallery/view/kCoQvffHqto) | IFA Paris | `kCoQvffHqto` | 149k | 2026 |
| [Look 34](https://icosa.gallery/view/Cos5bKpBcik) | IFA Paris | `Cos5bKpBcik` | 362k | 2026 |
| [Look 69](https://icosa.gallery/view/54_TXvVBtwI) | IFA Paris | `54_TXvVBtwI` | 84k | 2026 |
| [Look 70](https://icosa.gallery/view/LIwcHWlYidw) | IFA Paris | `LIwcHWlYidw` | 54k | 2026 |
| [Look 71](https://icosa.gallery/view/MlHbuwxS-H0) | IFA Paris | `MlHbuwxS-H0` | 36k | 2026 |
| [Look 72](https://icosa.gallery/view/BO_DV03lf9w) | IFA Paris | `BO_DV03lf9w` | 23k | 2026 |
| [Look 74](https://icosa.gallery/view/jVJuhqRcdSc) | IFA Paris | `jVJuhqRcdSc` | 23k | 2026 |
| [look 73](https://icosa.gallery/view/WJZOYCTNbzw) | IFA Paris | `WJZOYCTNbzw` | 45k | 2026 |

## Other CC-BY 4.0 (Open Brush era, uncurated)

| Title | Artist | Asset | Tris | Year |
|---|---|---|---:|---|
| [Midori_Amano](https://icosa.gallery/view/0jRM4FiOxMk) | Kouji MATSUDA | `0jRM4FiOxMk` | 390k | 2026 |
| [[ Portrait ]](https://icosa.gallery/view/U788l7iQReQ) | Kouji MATSUDA | `U788l7iQReQ` | 199k | 2026 |
| [kitami2026](https://icosa.gallery/view/sYa51MuRNXc) | Nuo | `sYa51MuRNXc` | 305k | 2026 |
| [sezione_tronco](https://icosa.gallery/view/vV0okU8KXrg) | VisoreUno | `vV0okU8KXrg` | 214k | 2026 |
| [The steamy waterfall](https://icosa.gallery/view/cfb3yY5z0G4) | Therainybelfairian | `cfb3yY5z0G4` | 103k | 2026 |

## Excluded on purpose

Fan art of third-party characters cannot be cleared by the uploader's CC license, so none of these should ship: Venom, Gundam Wing Zero, MS Gundam EX-S, Evangelion Unit 01 vs Sachiel, Unidade Evangelion 01, Xenomorph and Alien, Iron Man, Thanos x Iron Man, Ru Joker Target 2, Thor vs Hulk (and Loki), Dark Star Thresh (League of Legends), Mech Warrior Robot. **Upstream Intro sketches** draw the Tilt Brush logo. Also skipped: any CC BY-ND item and anything over ~450k triangles. I left out the many generic mech sketches (TILTMECH, VJMECHA, Battle Mech and others) for variety, not because of a problem; they are probably fine.

## Risks and requirements for bundling

1. **Attribution is mandatory.** For each sketch show title, artist, source link and license in Settings → Acknowledgements, and keep a per-sketch manifest (asset ID, URL, license and version, retrieval date, SHA-256).
2. **A CC license from the uploader is only as good as their rights.** Poly-era CC-BY was applied by default at upload. Spot-check each pick for logos, characters and licensed music/images.
3. **Provenance.** The Poly archive was restored by volunteers. Counsel should confirm they are comfortable relying on Icosa's license metadata.
4. **Courtesy outreach.** Not required by CC-BY, but emailing the top 10-15 artists before an App Store launch is cheap insurance and gives you marketing quotes.
5. **Technical fit is unverified.** Plume has not parsed any of these. 2017-2020 sketches may contain model/image widgets, camera paths or brushes we skip. Parse and render each pick before choosing.
6. **Size.** Typical picks are 0.3-2 MB each, so 15-20 sketches add roughly 15-25 MB. Release builds already exclude PerfTest fixtures; samples would need their own resource folder.

## Fetching (recipe, for when downloads are approved)

- List: `GET https://api.icosa.gallery/v1/assets?format=TILT&license=CREATIVE_COMMONS_BY&curated=true&orderBy=-LIKES&pageSize=100` (other filters: `authorName`, `tag`, `keywords`, `triangleCountMax`). OpenAPI at `/v1/openapi.json`.
- Each asset has two `TILT` entries in `formats`. **Prefer the one with role `POLYGONE_TILT_FORMAT`** (Icosa's own Backblaze mirror, CORS-enabled). The `TILT_FORMAT` entry points at the Wayback Machine, which is slower and **returns 404 if you send a `Range` header**; plain GET works.
- A `.tilt` is a 16-byte header (`tilT`) followed by a zip with `data.sketch`, `metadata.json` and `thumbnail.png`.
- Be gentle with the public API and the Wayback Machine: a few dozen files, one at a time.
- A thumbnail contact sheet of the candidates is in `docs/research/07-sample-sketch-sheet.html` (hotlinks Icosa's thumbnails, so open it in a browser with network access).


## Downloaded candidates (2026-10-11)

22 files, 50.4 MB, in `build/sample-candidates/<assetId>/sketch.tilt` (gitignored). `manifest.json` there records each file's license, source URL, SHA-256 and retrieval date. `contact-sheet.png` and `renders/` hold Plume `--diorama` renders (900x900, automatic framing and scene). All 22 are valid `.tilt` containers and **all load in Plume with no errors or skipped strokes**.

| Sketch | Artist | License | Size | Strokes | Plume render |
|---|---|---|---:|---:|---|
| [Ronin](https://icosa.gallery/view/bpVSWyGiKAv) | Joshua | CC-BY 3.0 | 1.0 MB | 1982 | Looks right |
| [Colorful Man](https://icosa.gallery/view/2s0cpvWShgk) | Lisa Padilla | CC-BY 3.0 | 2.3 MB | 2674 | Looks right |
| [Human Lights](https://icosa.gallery/view/2eG5PsV3x_c) | Matt H | CC-BY 3.0 | 5.3 MB | 1226 | Looks right |
| [Sea Dragons](https://icosa.gallery/view/cd0RjfD2nAY) | Isaac Hilman | CC-BY 3.0 | 1.2 MB | 851 | Loads, but small/dark or unlike its Poly thumbnail; undiagnosed |
| [shark](https://icosa.gallery/view/fdTvOpJyrdw) | Юрий Худов | CC-BY 3.0 | 2.4 MB | 1099 | Loads, but small/dark or unlike its Poly thumbnail; undiagnosed |
| [Precious](https://icosa.gallery/view/9F-o49E0vdY) | 3Donimus | CC-BY 3.0 | 3.1 MB | 1567 | Loads, but small/dark or unlike its Poly thumbnail; undiagnosed |
| [Great Gray Dragon](https://icosa.gallery/view/0gKTA4R2yq9) | Nicolas Ångnell | CC-BY 3.0 | 4.5 MB | 9768 | Loads, but small/dark or unlike its Poly thumbnail; undiagnosed |
| [Prism City -  by Sutu](https://icosa.gallery/view/cUNHGy6kETz) | Sutu | CC-BY 3.0 | 2.9 MB | 2510 | Looks right |
| [Electric City](https://icosa.gallery/view/c6nRJahBCOf) | Máté Varga | CC-BY 3.0 | 1.7 MB | 1388 | Loads, but small/dark or unlike its Poly thumbnail; undiagnosed |
| [Dreamland](https://icosa.gallery/view/6ReKpiLtbx7) | Detlef Heußen (Grader) | CC-BY 3.0 | 6.0 MB | 1679 | Loads, but small/dark or unlike its Poly thumbnail; undiagnosed |
| [The Entrance](https://icosa.gallery/view/bx_Dr4bgbhU) | Miguelangelo Rosario | CC-BY 3.0 | 1.2 MB | 455 | Looks right |
| [Infinity](https://icosa.gallery/view/bFEBoO1qg3k) | Krzysztof Gryzka | CC-BY 3.0 | 1.9 MB | 748 | Looks right |
| [Dark Portal](https://icosa.gallery/view/adUskeBRSNX) | Emma Bittman | CC-BY 3.0 | 1.4 MB | 1413 | Loads, but small/dark or unlike its Poly thumbnail; undiagnosed |
| [Dance Floor 01 TheWaveVR](https://icosa.gallery/view/92dcwgzudE_) | lovedoll | CC-BY 3.0 | 0.4 MB | 230 | Looks right |
| [The Earth Mage](https://icosa.gallery/view/eKfMAiyDxxW) | Kayla Koorts | CC-BY 3.0 | 2.7 MB | 2344 | Loads, but small/dark or unlike its Poly thumbnail; undiagnosed |
| [X-ray Binary](https://icosa.gallery/view/dHc-jxM7lfy) | Jens Stücker | CC-BY 3.0 | 1.6 MB | 2990 | Looks right |
| [Starry Night](https://icosa.gallery/view/0BimQtO7_a9) | Stephanie Law | CC-BY 3.0 | 2.1 MB | 2607 | Looks right |
| [Midori_Amano](https://icosa.gallery/view/0jRM4FiOxMk) | Kouji MATSUDA | CC-BY 4.0 | 5.0 MB | 1731 | Loads, but small/dark or unlike its Poly thumbnail; undiagnosed |
| [Look 70](https://icosa.gallery/view/LIwcHWlYidw) | IFA Paris | CC-BY 4.0 | 0.5 MB | 628 | Looks right; auto-selected the DressForm scene |
| all_brushes | Icosa Foundation (repo fixture) | Apache-2.0 repo | 0.2 MB | 48 | Loads, but small/dark or unlike its Poly thumbnail; undiagnosed |
| brush_cafe_experimental | Icosa Foundation (repo fixture) | Apache-2.0 repo | 1.5 MB | 557 | Loads, but small/dark or unlike its Poly thumbnail; undiagnosed |
| [Tiger](https://icosa.gallery/view/0RVilJ_ibqY) | Hamish McCartan | CC-BY 3.0 | 1.5 MB | 2781 | Loads, but small/dark or unlike its Poly thumbnail; undiagnosed |

Reading the renders: ten look right. The rest load fully but look small, dark or different from the original Poly thumbnail at default diorama framing. I have not checked whether that is framing, missing original-environment lighting (see `docs/environments.md`), or a brush gap. Check those with a normal render before choosing them.

Note on the two repo fixtures: `all_brushes` embeds author "Tiltasaurus" and `brush_cafe_experimental` has no author, so their authorship is still unverified. Several Poly files embed placeholder authors ("Tiltasaurus", "Enter Name Here"); use the gallery's artist name for credits, not the file's.

## Suggested next steps

1. ~~Download a shortlist~~ done (22 files).
2. ~~Render each in Plume~~ done; diagnose the muted ones with a normal (non-diorama) render.
3. ~~Pick 8-12 final samples~~ done: 11 (below).
4. ~~Add a manifest, the Acknowledgements entries and a resource folder~~ done. Still open: counsel review, courtesy emails to the artists, and a headset look at each.

## Bundled (2026-10-13)

`Resources/Samples/` holds 11 `.tilt` files (21 MB), unchanged from the download (SHA-256 checked by `SampleCreditTests`), and `samples.json`: one entry per file with display name, published title, artist, license and its URL, gallery page, asset ID, retrieval date and SHA-256. The app reads that file (`SampleCredit` / `BundledSketch.discover` in `App/Plume/AppModel.swift`). The samples come first in the Sketchbook's Samples tab, in manifest order. Each card shows the artist, and the detail pane links the gallery page and the license. Settings → Acknowledgements → "Sample sketches" lists every credit. The PerfTest fixtures still follow them in Debug builds only.

| Shown as | Published title | Artist | License |
|---|---|---|---|
| Ronin | Ronin | Joshua | CC BY 3.0 |
| Colorful Man | Colorful Man | Lisa Padilla | CC BY 3.0 |
| Human Lights | Human Lights | Matt H | CC BY 3.0 |
| Prism City | Prism City -  by Sutu | Sutu | CC BY 3.0 |
| The Entrance | The Entrance | Miguelangelo Rosario | CC BY 3.0 |
| Infinity | Infinity | Krzysztof Gryzka | CC BY 3.0 |
| Dance Floor | Dance Floor 01 TheWaveVR | lovedoll | CC BY 3.0 |
| X-ray Binary | X-ray Binary | Jens Stücker | CC BY 3.0 |
| Starry Night | Starry Night | Stephanie Law | CC BY 3.0 |
| Look 70 | Look 70 | IFA Paris | CC BY 4.0 |
| Shark | shark | Юрий Худов | CC BY 3.0 |

These are the ten renders that looked right, plus Shark, which looks right on a closer look (a breaching shark against a blue wave). Tiger was left out: it renders brown and seen from behind. The other muted candidates are still undiagnosed. "Dance Floor 01 TheWaveVR" names a former VR company. Its render shows no logo, but counsel should see the title. A copy added to My Sketches does not carry the credit.


## Round 2: 46 more (2026-10-13), 57 in total

The user asked for a portfolio of 50+. Method:
1. **Pool:** the top 800 curated plus the top 300 uncurated CC BY TILT assets by likes (887 unique).
2. **Filter:** 12k-450k triangles, a keyword screen for brands, characters and fan art (82 dropped), and no repeats of round 1. That left 521.
3. **Screen by eye:** the thumbnails of the top 240. 88 original-looking pieces passed, plus the seven other IFA Paris looks.
4. **Download and render:** 95 files (142 MB, all valid). Every one renders in Plume (`plume-render --diorama`).
5. **Keep:** the 46 that read well as dioramas.

Left out after rendering:
- subject tiny inside a big empty scene, or too dark;
- bloom blown out (Rose Cave, spaced out);
- too heavy: 5-15 MB or more than 500k vertices (Scenic Overlook, Crystal Odyssey, Yes - Fragile, Chinese Mountain skybox, Hover Bike, submarine);
- five of the seven new Looks, which render small or dark.

Also dropped on rights grounds:
- "TLITMECH_2547", which looks like a copy of Google's TiltMech (in the Promoted set);
- South Park, League of Legends splash art, the Star Wars Royal Guard, Doronjo, Lum, a VTuber, "banksy", Dark Souls, The Wave VR sketches;
- anything with a store or company sign.

"Van Gogh's Starry Night" is an artist's 3D take on a public-domain painting.

All files, renders, the pool and the screen lists are in `build/sample-candidates/round2/`. A sheet of all 57 bundled renders is `build/sample-candidates/portfolio.png`.

| Shown as | Published title | Artist | License | Asset |
|---|---|---|---|---|
| Robot | Robot | Zhen Chen | CC BY 3.0 | `8aFviXhoCd_` |
| First Try | first try | the Qtt | CC BY 3.0 | `euojaPgAlG_` |
| Halloween | Halloween | Sferovery Art | CC BY 3.0 | `4qrzoAcc0bp` |
| Crystals | crystals | Andrea Zvinakis | CC BY 3.0 | `3h-seVNx_0p` |
| Gazer | Gazer | Justin Larson | CC BY 3.0 | `3mb0ie2Kbb0` |
| Fender the Snake | Fender my Snake-friend | Jan Inge Andersen (Jia) | CC BY 3.0 | `1G4K1cwjuv9` |
| The Beast | The Beast | Joshua Goertz | CC BY 3.0 | `8IAhroL9pfQ` |
| Mandala | Mandala Tater remix | Ru | CC BY 3.0 | `1e8sODlU2qS` |
| Playtime | Playtime | Michael Pretz | CC BY 3.0 | `7k97HkdefMO` |
| Sacred Vine Garden | ddoge sacred vine-yl garden | Robert S | CC BY 3.0 | `9KyuXWDzUQQ` |
| Feather Face | Feather Face | Némo Thomas | CC BY 3.0 | `bwd4UK54Wpu` |
| Tentacle Orb | SPLOBJ / Tentacle Orb | Simon W | CC BY 3.0 | `fKA327N7oFI` |
| Karasu | karasu | 池本 | CC BY 3.0 | `9pu-xN_uNXJ` |
| Heartsong | Heartsong - no brushstrokes | Etche Elkwood | CC BY 3.0 | `84XXfDyNG9V` |
| King of the Jungle | King of the Jungle | Lisa Padilla | CC BY 3.0 | `0Bvdf1H6zHC` |
| Montmartre | monmartre in paris | Mengdi Zheng | CC BY 3.0 | `35LBaOb2iQ6` |
| The Midnight Market | The Midnight Market | Kayla Koorts | CC BY 3.0 | `bNTxRoQdjZ_` |
| Van Gogh's Starry Night | De sterrennacht , van Gogh | Jan Inge Andersen (Jia) | CC BY 3.0 | `4LzhHKoMxSG` |
| Gingerbread House | Gingerbread House | sirkitree | CC BY 3.0 | `fKicHmAd1fs` |
| Crystal Bear | Crystal Bear | Tetto Green | CC BY 3.0 | `78PivGU9yEZ` |
| Orange Cat | adam cat' | Allison McElroy | CC BY 3.0 | `cfkmYuicrKx` |
| Botanical Wonders | Botanical Wonders | Matt Panfil | CC BY 3.0 | `71flGFMoUt4` |
| Tulips | Tulips | Olga Nabatova | CC BY 3.0 | `abuKF8DHJPf` |
| Campaigner | Campaigner by Hannah Mosley | Visioning Lab | CC BY 3.0 | `62sGTxSjPlz` |
| Mountain Top | Mountain Top | Sir Pig | CC BY 3.0 | `crYoPy0Q4pd` |
| Snow Globe | snow globe | EndGame Productions | CC BY 3.0 | `b5QobRXLgfO` |
| Giraffe | Giraffe | Lisa Padilla | CC BY 3.0 | `9z11jWjenPz` |
| Floating City | Floating City | Michael Pretz | CC BY 3.0 | `avmpVJ2MdAk` |
| Young Clown | Young Clown | Michael Pretz | CC BY 3.0 | `fMnpvMLbJ_p` |
| Stained Glass Deer | Reactive sg deer | Bill Baran (Sirkut) | CC BY 3.0 | `efrSsUrEnUm` |
| Fireworks Over Fountain | Fireworks Over Fountain | Garrett Kreller | CC BY 3.0 | `fKz2qHYiWA1` |
| The Island | The Island | Yoav Amitai | CC BY 3.0 | `0-fOLokAfe6` |
| Camping | Camping | jenna Kim | CC BY 3.0 | `0-htwb7QpKJ` |
| Faerie Well | Faerie Well | Autumn Nicole | CC BY 3.0 | `0-PVdbrpFFi` |
| Fairy Prom Dress | Fairy prom dress | Mark Williams | CC BY 3.0 | `00RjBzcYWQt` |
| On the Rooftop | On the Rooftop | Riley Mahr | CC BY 3.0 | `01sgbON2aZY` |
| For Sale | For Sale | Miguelangelo Rosario | CC BY 3.0 | `02UKhXWQWEY` |
| Magical Portal | Magical portal | Xqua Xqua | CC BY 3.0 | `03iLZr32P8s` |
| Spiral Symbol | Spiral Symbol | Magikalife | CC BY 3.0 | `047iCU-TAa1` |
| Stairway to Space | Stairway to Space | Zebo | CC BY 3.0 | `04nMSwXR3cp` |
| Mushroom | Mushrooom VR | David Setiabudi | CC BY 3.0 | `04wT--grNIg` |
| Painting | Painting | _Hemoner 有 | CC BY 3.0 | `05zcpaQPCDb` |
| Summoning a Dragon | Summoning a dragon | Terra Nephthys | CC BY 3.0 | `06g7-tZY59D` |
| Space Fishies | Space fishies | Ali Smith | CC BY 3.0 | `06Nqw5HnzKn` |
| Look 33 | Look 33 | IFA Paris | CC BY 4.0 | `kCoQvffHqto` |
| Look 73 | look 73 | IFA Paris | CC BY 4.0 | `WJZOYCTNbzw` |
