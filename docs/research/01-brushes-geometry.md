# 01 — Brush & stroke geometry pipeline (Tilt Brush → Swift/visionOS)

Scope: how pointer motion becomes control points, how control points become meshes, how meshes are batched, and how to port that faithfully to Swift + Metal on visionOS 26. Shaders, file format, interaction/UI and platform are covered by other reports and appear here only where they constrain geometry.

All citations are `path:line` relative to the sparse clone root (`SRC` = `.../scratchpad/tb-src`). Items marked **VERIFY** are inferences or API details I could not confirm from available sources.

---

## 0. Key findings (TL;DR)

1. **There are 85 brush descriptors in `Assets/Resources/Brushes`**: 52 shipping and user-visible, 15 hidden compat versions, 11 that are probably experimental, and 7 that are not strokes (Blocks/Pbr/Environment materials). About 55 more experimental descriptors live in `Assets/Resources/X/Brushes`, but their `.asset` files are **not in the sparse clone**; only their shaders are (§2.4).
2. **The sparse clone has no `.prefab`, `.mat`, `.meta` or `Manifest.asset` blobs.** It is a blobless partial clone (`.git/config`: `partialclonefilter=blob:none`). That means the link *descriptor → prefab → C# geometry class + serialized parameters* had to be **inferred** from prefab GUID clustering, shader vertex inputs and code comments. The inference is solid for most classes, but one decision drives the MVP and must be checked in the full clone first (§1.2):
   - **Most likely (my primary hypothesis):** the two biggest groups (Ink, Light, Fire, OilPaint, Tapered* …, and Flat, Paper, Marker, Highlighter, Rainbow …) are **`QuadStripBrush`** subclasses (StretchUV and DistanceUV). `FlatGeometryBrush` is then used only by Pinched Flat, Pinched Marker and Electricity (through its M11 path), plus experiments.
   - If that is wrong, those groups are `FlatGeometryBrush` (Stretch and Distance). The MVP's core algorithm changes either way, so **verify before writing code**.
3. **Class coverage of the 52 shipping brushes** (under the primary hypothesis): QuadStrip 23, Tube 11 (7 generic + Comet, Petal, Spikes, Lofted), GeniusParticles 6, Spray 4, Hull 4, FlatGeometry 3, MidpointPlusLifetimeSpray 1.
4. **Determinism model.** A `.tilt` file stores control points plus a per-stroke `int` seed (`SketchWriter.cs:181-200`). All randomness goes through a stateless hash RNG (`StatelessRng.cs:93-135`). Salts are knot indices or vertex indices, so **vertex counts must match exactly** for textures and atlas choices to match. Tilt Brush regenerates every stroke from control points on load. **The reference to match is Tilt Brush's load-time regeneration, not the original interactive mesh.**
5. **Exactness hazards:**
   - Unity math semantics (clamped `Lerp`, `normalized` epsilon, native `LookRotation`, `FromToRotation`, `Slerp`).
   - A collinearity bug in `ComputeMinimalRotationFrame` that must be reproduced (`MathUtils.cs:847`).
   - A legacy seed backfill that depends on .NET/Unity `GetHashCode` (`SketchWriter.cs:321-331`).
   - Brushes that the descriptor's `m_LooksIdentical` silently upgrades on load (`SaveLoadScript.cs:497-506`).
   - Quirks such as the tube shape-modifier ring overwrite (§4.3).
6. **Port design** (CompositorServices + Metal):
   - Geometry layer: pure Swift + simd. It generates in Unity space (left-handed, 1 unit = 10 cm), and the handedness/units conversion happens only in the model matrix.
   - Vertex structs: five interleaved families (§6.5).
   - Batches: per-brush pools of large shared-storage `MTLBuffer`s, append-only tails. Undo and erase work through CPU-side "draw runs", so they never write to the GPU. Freed regions are reclaimed after 3 frames (epoch fences) and compacted in the background. The live stroke streams through a 3-deep ring.

---

## 1. Sources, gaps and how to close them

### 1.1 What the sparse clone contains
- All `.cs`, `.shader`, `.cginc` files, and the 85 brush `.asset` files under `Assets/Resources/Brushes/**`.
- Missing:
  - Prefabs: `Assets/Resources/BrushPrefabs/**`, plus a few per-brush prefabs inside brush folders.
  - Materials (`.mat`), `.meta` files, and `Assets/Manifest.asset` / `Manifest_Experimental.asset`.
  - `X/Brushes/*.asset`.
- `git ls-tree` still lists their names, because tree objects are present.
- Reading those blobs would have meant either a lazy fetch into the read-only SRC repo or a new download. I did neither.

### 1.2 Verification recipe (run against the full clone, about 5 minutes)
```bash
# 1) Map prefab GUID -> prefab path
grep -rl "guid: 486c6801b0558714fa4a188e0747d682" --include=*.meta Assets/Resources | head
# repeat for: 9a80aaa9630c74a4ab9a56b39c91417a 02c4483733486ec489655bc38e0aa393 73ce5c63e307d8d409ecd9cc7049457f
#             2ffa35b837af95841a599f0f0ddcf38a cf7dd996c4883ef4ea7674b04e5f00ae d64b7a73ce0b30941b03e7d9fbb8367e
# 2) Identify the script class: the MonoBehaviour's serialized field names give it away
grep -E "m_uvStyle|m_bOffsetInTexcoord1|m_StoreWidthInTexcoord0Z|m_PointsInClosedCircle|m_EndCaps|m_HardEdges|m_ShapeModifier|m_CapAspect|m_TaperScalar|m_BreakAngleMultiplier|m_KnotConversion|m_Faceted|m_TrackInterior|m_Simplification_PS|m_SimplifyMode|m_KnotsInHull" \
     Assets/Resources/BrushPrefabs/**/*.prefab Assets/Resources/Brushes/**/*.prefab
#    QuadStripBrushStretchUV has only m_StoreWidthInTexcoord0Z; DistanceUV/Unitized have no extra fields;
#    FlatGeometryBrush has m_uvStyle + m_bOffsetInTexcoord1; TubeBrush has m_PointsInClosedCircle...
# 3) Material -> shader:  grep "m_Shader" Assets/Resources/Brushes/**/*.mat  (then map shader guid via .shader.meta)
# 4) Visible vs compat vs experimental: read Assets/Manifest.asset (Brushes / CompatibilityBrushes) and Manifest_Experimental.asset
```
Also dump these into the port's generated `BrushCatalog.json`: every serialized prefab parameter (Tube, Hull, ConcaveHull, Flat), and the full `m_Supersedes` GUIDs (resolved via `.asset.meta`).

### 1.3 Prefab GUID → geometry class (inferred)

| Prefab GUID (from descriptors) | # descriptors | Inferred prefab | Class + parameters | Confidence | Evidence |
|---|---|---|---|---|---|
| `486c6801…` | 19 | `BrushPrefabs/Line.prefab` | `QuadStripBrushStretchUV` (no width) | **Medium** | See below* |
| `9a80aaa9…` | 16 | `BrushPrefabs/Line/DistanceUV.prefab` | `QuadStripBrushDistanceUV` | **Medium** | See below* |
| `cf7dd996…` | 2 (Hypercolor) | `BrushPrefabs/LineWithWidth.prefab` | `QuadStripBrushStretchUV`, `m_StoreWidthInTexcoord0Z=true` | High | Comment "Currently used only by hypercolor" (`QuadStripBrushStretchUV.cs:31`); shader reads `texcoord.z` as width (`HypercolorDoubleSided.shader:72`) |
| `2ffa35b8…` | 1 (Wireframe) | `BrushPrefabs/Line/UnitizedUV.prefab` | `QuadStripUnitizedUVBrush` | Medium | Shader draws edges from per-quad 0..1 UVs (`Wireframe.shader:68-71`) |
| `da721436…` | 3 (Pinched Flat, Pinched Marker, Electricity) | `BrushPrefabs/Geom/MidpointPlusOffset.prefab` | `FlatGeometryBrush`, `m_uvStyle=Stretch`, `m_bOffsetInTexcoord1=true`; all 3 have `m_M11Compatibility=1` | High | Shaders read `float3 texcoord1` and collapse `vertex -= texcoord1*k` with `sin(u·π)` envelope (`DiffuseNoTextureDoubleSided.shader:62-65`, `Electricity.shader:80-83`) |
| `73ce5c63…` | 1 (TaperedMarker_Flat, hidden) | `Geom/FlatStretch.prefab`? | `FlatGeometryBrush` Stretch, non-M11? | Low | `m_DescriptionExtra: Geometry` |
| `02c44837…` | 10 | `Geom/TubeDistanceUV.prefab` | `TubeBrush` (default params: 8 points, caps, soft edges, Distance UV, no modifier) | High class / **params VERIFY** | Tube shaders read `texcoord.z` radius (`Toon.shader:55`) |
| `24685173…` | Comet | `Basic/Comet/TubeBrush_Comet.prefab` | `TubeBrush`, `ShapeModifier.Comet` | High | Name + `TubeBrush.cs:626-628` |
| `dfb379db…` | Petal | `Basic/Petal/Tube_Petal.prefab` | `TubeBrush`, `ShapeModifier.Petal` | High | |
| `5bbbb9af…` | Lofted | `Basic/Lofted/Lofted.prefab` | `TubeBrush`, `ShapeModifier.DoubleSidedTaper` | High | "Jeremy's Lofted Brush" (`TubeBrush.cs:616`) |
| `d64b7a73…` | Spikes | `Basic/Spikes/Tube_Spikes.prefab` | `TubeBrush` (hard edges / taper? **VERIFY**) | Medium | |
| `4a3d323f…` | 7 | `Geom/Spray.prefab` | `SprayBrush` | High | Atlas = 4 on CoarseBristles/Leaves/Splatter; no serialized fields |
| `8f13dc3d…` | 3 | `Geom/MiddpointPlusLifetimeGeomSpray.prefab` | `MidpointPlusLifetimeSprayBrush` | High | Shaders read `texcoord1.xyz` offset, `.w` birth time (`HyperGrid.shader:77-78`) |
| `24aca64a…` | 6 | `Particles/GeniusParticle.prefab` | `GeniusParticlesBrush` | High | `Particles.cginc` (center in NORMAL, `SV_VertexID`) |
| `10bb8f13…` | 4 hulls | `Basic/MatteHull/HullPrefab.prefab` | `HullBrush` (params **VERIFY**) | High class | |
| `560c14af…` | ConcaveHull | `Basic/ConcaveHull/ConcaveHullPrefab.prefab` | `ConcaveHullBrush` (params **VERIFY**) | High | |
| `a4e64d46…` | 3D Printing | `Basic/Square3DPrintBrush/Square3DPrintBrush.prefab` | `Square3DPrintBrush` | High | |
| `c285351e…`, `5e98a203…`, `0603a98c…`, `cab98a9e…` | 7 | Blocks/Pbr/Environment "FakeBrush" prefabs | `BlocksBrushScript` / `PbrBrushScript` / `EnvironmentBrushScript` (vertex layout only) | High | `BlocksBrushScript.cs:21-35` etc. |

\* **Why `486c68`/`9a80aa` are probably QuadStrip and not `FlatGeometryBrush`.** None of these points is conclusive alone:
- (a) `X/Brushes` contains `InkGeometry`, `MarkerGeometry`, `PaperGeometry`, `OilPaintGeometry`, `DuctTapeGeometry`, `TaperedMarkerGeometry`, `WetPaintGeometry` and `FlatGeometry` (git tree). These read as "FlatGeometryBrush versions" of shipping brushes, which only makes sense if the shipping versions were *not* FlatGeometry.
- (b) The M11 flag pattern. Every pre-M16 shipping FlatGeometry or Tube brush where the M11 path matters has `m_M11Compatibility=1` (Pinched Flat/Marker, Electricity, Wire, Toon, Disco, ChromaticWave, NeonPulse). But Ink, Flat, Light, Fire and the rest are 0.0-era brushes with `M11=0`. For FlatGeometryBrush that flag radically changes output (`FlatGeometryBrush.cs:176,195,264,309`), so these brushes would have changed look silently.
- (c) `m_BackfaceHueShift` (WetPaint 0.25, WigglyGraphite 0.5) is read **only** by `QuadStripBrush.cs:460-470`.
- (d) Two comments: the weld is "a perf optimisation that suffices for all shipping QuadStripBrushes" (`QuadStripBrush.cs:365-367`), and there is a "known nondeterminism for QuadStripBrushStretchUV" that forced UV checks off in the sanity checker (`SketchMemoryScript.cs:832-835`).
- (e) That leaves exactly four "Line" prefabs for the four QuadStrip-using groups, while `Geom/FlatDistance` and `Geom/FlatStretch` serve the X experiments.

Stretch vs Distance assignment:
- The tapered brushes (TaperedFlat, TaperedMarker, TaperedHighlighter) are in `486c68`. Their taper must come from a texture stretched with u∈[0,1], so that group is Stretch.
- `9a80aa` holds tiling/scrolling brushes with non-unit `m_TileRate` (Paper 0.15, DuctTape 0.6, Marker 0.15), so that group is Distance.

---

## 2. Brush inventory

### 2.1 Descriptor fields that matter for geometry (`BrushDescriptor.cs:49-170`)

| Field | Used by | Meaning |
|---|---|---|
| `m_Guid` | everything | Stroke→brush key in `.tilt` |
| `m_BrushPrefab` | `BaseBrushScript.Create` (`BaseBrushScript.cs:65-80`) | Selects geometry class plus serialized params |
| `m_Supersedes`, `m_LooksIdentical` | load/save (`SaveLoadScript.cs:497-506`, `SketchSnapshot.cs:157-169`) | Upgrade on load / downgrade on save chain |
| `m_BrushSizeRange` | UI | Absolute size range, pointer-space units (1 u = 10 cm) |
| `m_PressureSizeRange.x` | `PressuredSize` (`BaseBrushScript.cs:320-323`) | Size multiplier at pressure 0 (`.y` unused) |
| `m_Opacity`, `m_PressureOpacityRange` | `PressuredOpacity` (`BaseBrushScript.cs:333-337`) | Vertex alpha |
| `m_TextureAtlasV`, `m_TileRate` | Flat/QuadStrip/Tube UVs | Atlas rows; u per width (Distance) or per circumference (Tube) |
| `m_SizeVariance`, `m_Particle*`, `m_RandomizeAlpha`, `m_SprayRateMultiplier`, `m_RotationVariance`, `m_PositionVariance`, `m_SizeRatio` | Spray/Particles | |
| `m_M11Compatibility` | GeometryBrush family | Legacy behaviour switch |
| `m_SolidMinLengthMeters_PS` | Tube, Hull spawn interval | 0.002 in all 85 descriptors |
| `m_TubeStoreRadiusInTexcoord0Z` | Tube | uv0 becomes float3 with z = radius |
| `m_RenderBackfaces` | Flat/Spray/QuadStrip/Hull | **Duplicates geometry** for the back side (old "SingleSided" descriptors) |
| `m_BackIsInvisible` | Flat/QuadStrip/Thick | Preferred-right choice; 0 in all 85 |
| `m_BackfaceHueShift` | QuadStrip only | Back-quad colour hue shift |
| `m_BoundsPadding` | Batch bounds | Embers 0.63, Snow 0.31 |
| `m_PlayBackAtStrokeGranularity` | playback | Hulls: regenerate once per stroke |
| `m_BlendMode` (0 opaque, 1 cutout, 2 additive, 3 alpha), `m_EmissiveFactor` | export / shader agent | |
| `m_SupportsSimplification`, `m_Head/Tail/MiddlePointStep…` | `RdpStrokeSimplifier` | |
| `m_Nondeterministic` | sanity checker only | Particles, Spray, WaveformParticles |

### 2.2 Full inventory (85 descriptors)

Notes on the columns:
- **Geometry class** uses the inferred mapping from §1.3.
- **Material / shader**: the `.mat` file is identified from its folder (the GUID-to-file link is unresolvable). "shared/unresolved" means one of `Brushes/Shared/Shaders/*` or another non-co-located shader; the shader agent should confirm via the full clone.
- **Status**:
  - "experimental?" means `m_CreationVersion` is empty and the brush matches Open Brush's experimental list.
  - "hidden compat" links are inferred from naming. Only WetPaint→WetPaintSingleSided and WigglyGraphite→WigglyGraphiteSingleSided are confirmed, because their `m_Supersedes` asset GUID equals the old brush GUID.
- **Flags**:
  - AR = `m_AudioReactive`
  - nondet = `m_Nondeterministic`
  - M11 = `m_M11Compatibility`
  - RenderBackfaces = duplicated back geometry
  - radius→uv0.z = `m_TubeStoreRadiusInTexcoord0Z`

| UI name | Asset (m_Name) | Brush GUID | Folder | Geometry class (prefab) [confidence] | Material / co-located shader | Blend | Size range (PS units) | Pressure size min | Flags | Created | Status |
|---|---|---|---|---|---|---|---|---|---|---|---|
| Cel Vinyl | CelVinyl | `700f3aa8-9a7c-2384-8b8a-ea028905dd8c` | Basic | QuadStripBrushStretchUV (Line.prefab?) [M] | CelVinyl.mat / CelVinyl | cutout | 0.1–1.5 | 0.5 |  | 16.0 | shipping |
| Felt | Felt | `693339f7-6fe1-4edd-9123-9d06f8dadaee` | Basic | QuadStripBrushStretchUV (Line.prefab?) [M] | Felt.mat / shared/unresolved | cutout | 0.25–1.5 | 0.2 | RenderBackfaces | — | experimental? |
| Fire | Fire | `cb92b597-94ca-4255-b017-0e3f42f12f9e` | Basic | QuadStripBrushStretchUV (Line.prefab?) [M] | Fire.mat / Fire | additive | 0.1–2 | 0.5 | AR emissive 10 | 0.0 | shipping |
| Ink | Ink | `f5c336cf-5108-4b40-ade9-c687504385ab` | Basic | QuadStripBrushStretchUV (Line.prefab?) [M] | InkDoubleSided.mat / shared/unresolved | cutout | 0.05–1 | 0.2 |  | 15.0 | shipping |
| Ink | InkSingleSided | `c0012095-3ffd-4040-8ee1-fc180d346eaa` | Basic | QuadStripBrushStretchUV (Line.prefab?) [M] | InkSingleSided.mat / shared/unresolved | cutout | 0.05–1 | 0.2 | RenderBackfaces | 0.0 | hidden compat → Ink (LooksIdentical: upgraded on load) [link inferred] |
| Light | Light | `2241cd32-8ba2-48a5-9ee7-2caef7e9ed62` | Basic | QuadStripBrushStretchUV (Line.prefab?) [M] | Light.mat / shared/unresolved | additive | 0.05–0.2 | 0.15 | AR emissive 10 | 0.0 | shipping |
| Oil Paint | OilPaint | `f72ec0e7-a844-4e38-82e3-140c44772699` | Basic | QuadStripBrushStretchUV (Line.prefab?) [M] | OilPaintDoubleSided.mat / shared/unresolved | cutout | 0.05–1.5 | 0.2 |  | 15.0 | shipping |
| Oil Paint | OilPaintSingleSided | `c515dad7-4393-4681-81ad-162ef052241b` | Basic | QuadStripBrushStretchUV (Line.prefab?) [M] | OilPaintSingleSided.mat / shared/unresolved | cutout | 0.05–1.5 | 0.2 | RenderBackfaces | 0.0 | hidden compat → OilPaint (LooksIdentical: upgraded on load) [link inferred] |
| Soft Highlighter | SoftHighlighter | `accb32f5-4509-454f-93f8-1df3fd31df1b` | Basic | QuadStripBrushStretchUV (Line.prefab?) [M] | SoftHighlighter.mat / SoftHighlighter | additive | 0.025–2 | 0 | AR | 0.0 | shipping |
| Taffy | Taffy | `0077f88c-d93a-42f3-b59b-b31c50cdb414` | Basic | QuadStripBrushStretchUV (Line.prefab?) [M] | Taffy.mat / shared/unresolved | cutout | 0.2–1 | 0.2 |  | 0.0 | shipping |
| Tapered Flat | TaperedFlat | `b468c1fb-f254-41ed-8ec9-57030bc5660c` | Basic | QuadStripBrushStretchUV (Line.prefab?) [M] | TaperedFlatDoubleSided.mat / shared/unresolved | cutout | 0.025–3 | 1 |  | 15.0 | shipping |
| Tapered Flat | TaperedFlatSingleSided | `c8ccb53d-ae13-45ef-8afb-b730d81394eb` | Basic | QuadStripBrushStretchUV (Line.prefab?) [M] | TaperedFlatSingleSided.mat / shared/unresolved | cutout | 0.025–3 | 1 | RenderBackfaces | 0.0 | hidden compat → TaperedFlat (LooksIdentical: upgraded on load) [link inferred] |
| Tapered Highlighter | TaperedHighlighter | `4aefba78-7e5e-4e66-8b1b-93c617b1c1a0` | Basic | QuadStripBrushStretchUV (Line.prefab?) [M] | TaperedHighlighter.mat / shared/unresolved | additive | 0.025–1 | 0 |  | — | experimental? |
| Tapered Marker | TaperedMarker | `d90c6ad8-af0f-4b54-b422-e0f92abe1b3c` | Basic | QuadStripBrushStretchUV (Line.prefab?) [M] | TaperedMarker.mat / shared/unresolved | cutout | 0.025–1 | 0 |  | 0.0 | shipping |
| Velvet Ink | VelvetInk | `d229d335-c334-495a-a801-660ac8a87360` | Basic | QuadStripBrushStretchUV (Line.prefab?) [M] | VelvetInk.mat / VelvetInk | additive | 0.025–0.4 | 0.15 | AR | 0.0 | shipping |
| Waveform | Waveform | `10201aa3-ebc2-42d8-84b7-2e63f6eeb8ab` | Basic | QuadStripBrushStretchUV (Line.prefab?) [M] | Waveform.mat / Waveform | additive | 0.2–1 | 1 | AR emissive 10 | 0.0 | shipping |
| Waveform FFT | WaveformFFT | `d120944d-772f-4062-99c6-46a6f219eeaf` | Basic | QuadStripBrushStretchUV (Line.prefab?) [M] | WaveformFFT.mat / WaveformFFT | additive | 0.2–1 | 1 | AR emissive 10 | — | experimental? |
| Wet Paint | WetPaint | `b67c0e81-ce6d-40a8-aeb0-ef036b081aa3` | Basic | QuadStripBrushStretchUV (Line.prefab?) [M] | WetPaintDoubleSided.mat / shared/unresolved | cutout | 0.01–1.25 | 0.1 |  | 16.0 | shipping |
| Wet Paint | WetPaintSingleSided | `dea67637-cd1a-27e4-c9b1-52f4bbcb84e5` | Basic | QuadStripBrushStretchUV (Line.prefab?) [M] | WetPaintSingleSided.mat / shared/unresolved | cutout | 0.01–1.25 | 0.1 | RenderBackfaces | 16.0 | hidden compat → WetPaint (LooksIdentical: upgraded on load) |
| Hypercolor | Hypercolor | `dce872c2-7b49-4684-b59b-c45387949c5c` | Basic | QuadStripBrushStretchUV · width in uv0.z (LineWithWidth.prefab) [H] | HypercolorDoubleSided.mat / HypercolorDoubleSided | cutout | 0.1–1 | 0.2 | AR | 15.0 | shipping |
| Hypercolor | HypercolorSingleSided | `e8ef32b1-baa8-460a-9c2c-9cf8506794f5` | Basic | QuadStripBrushStretchUV · width in uv0.z (LineWithWidth.prefab) [H] | HypercolorSingleSided.mat / HypercolorSingleSided | cutout | 0.1–1 | 0.2 | AR RenderBackfaces | 0.0 | hidden compat → Hypercolor (LooksIdentical: upgraded on load) [link inferred] |
| Duct Tape | DuctTape | `d0262945-853c-4481-9cbd-88586bed93cb` | Basic | QuadStripBrushDistanceUV (Line/DistanceUV.prefab?) [M] | DuctTapeDoubleSided.mat / shared/unresolved | cutout | 0.05–1.25 | 1 |  | 15.0 | shipping |
| Duct Tape | DuctTapeSingleSided | `3ca16e2f-bdcd-4da2-8631-dcef342f40f1` | Basic | QuadStripBrushDistanceUV (Line/DistanceUV.prefab?) [M] | DuctTapeSingleSided.mat / shared/unresolved | cutout | 0.05–1.25 | 1 | RenderBackfaces | 0.0 | hidden compat → DuctTape (LooksIdentical: upgraded on load) [link inferred] |
| Flat | Flat | `2d35bcf0-e4d8-452c-97b1-3311be063130` | Basic | QuadStripBrushDistanceUV (Line/DistanceUV.prefab?) [M] | FlatDoubleSided.mat / shared/unresolved | opaque | 0.025–3 | 1 |  | 15.0 | shipping |
| Flat | FlatDeprecated | `55303bc4-c749-4a72-98d9-d23e68e76e18` | Basic | QuadStripBrushDistanceUV (Line/DistanceUV.prefab?) [M] | FlatDeprecated.mat / shared/unresolved | opaque | 0.05–3 | 1 | RenderBackfaces | 0.0 | hidden compat → FlatSingleSided (rendered as itself) [link inferred] |
| Flat | FlatSingleSided | `280c0a7a-aad8-416c-a7d2-df63d129ca70` | Basic | QuadStripBrushDistanceUV (Line/DistanceUV.prefab?) [M] | FlatSingleSided.mat / shared/unresolved | opaque | 0.025–3 | 1 | RenderBackfaces | 0.0 | hidden compat → Flat (LooksIdentical: upgraded on load) [link inferred] |
| Highlighter | Highlighter | `cf019139-d41c-4eb0-a1d0-5cf54b0a42f3` | Basic | QuadStripBrushDistanceUV (Line/DistanceUV.prefab?) [M] | AdditiveCutout.mat / AdditiveCutout | additive | 0.025–0.5 | 0 |  | 0.0 | shipping |
| Marker | Marker | `429ed64a-4e97-4466-84d3-145a861ef684` | Basic | QuadStripBrushDistanceUV (Line/DistanceUV.prefab?) [M] | Marker.mat / shared/unresolved | cutout | 0.05–3 | 0.1 |  | 0.0 | shipping |
| Paper | Paper | `f1114e2e-eb8d-4fde-915a-6e653b54e9f5` | Basic | QuadStripBrushDistanceUV (Line/DistanceUV.prefab?) [M] | PaperDoubleSided.mat / shared/unresolved | cutout | 0.05–1.5 | 0.2 |  | 15.0 | shipping |
| Paper | PaperSingleSided | `759f1ebd-20cd-4720-8d41-234e0da63716` | Basic | QuadStripBrushDistanceUV (Line/DistanceUV.prefab?) [M] | PaperSingleSided.mat / shared/unresolved | cutout | 0.05–1.5 | 0.2 | RenderBackfaces | 0.0 | hidden compat → Paper (LooksIdentical: upgraded on load) [link inferred] |
| Plasma | Plasma | `c33714d1-b2f9-412e-bd50-1884c9d46336` | Basic | QuadStripBrushDistanceUV (Line/DistanceUV.prefab?) [M] | Plasma.mat / Plasma | additive | 0.5–1 | 1 | AR emissive 10 | 0.0 | shipping |
| Rainbow | Rainbow | `ad1ad437-76e2-450d-a23a-e17f8310b960` | Basic | QuadStripBrushDistanceUV (Line/DistanceUV.prefab?) [M] | Rainbow.mat / Rainbow | additive | 0.1–1 | 0.1 | AR | 0.0 | shipping |
| Streamers | Streamers | `44bb800a-fbc3-4592-8426-94ecb05ddec3` | Basic | QuadStripBrushDistanceUV (Line/DistanceUV.prefab?) [M] | Streamers.mat / Streamers | additive | 0.1–2 | 1 | AR | 0.0 | shipping |
| Thick Paint | ThickPaint | `75b32cf0-fdd6-4d89-a64b-e2a00b247b0f` | Basic | QuadStripBrushDistanceUV (Line/DistanceUV.prefab?) [M] | ThickPaintDoubleSided.mat / shared/unresolved | cutout | 0.05–1.5 | 0.2 |  | 15.0 | shipping |
| Thick Paint | ThickPaintSingleSided | `fdf0326a-c0d1-4fed-b101-9db0ff6d071f` | Basic | QuadStripBrushDistanceUV (Line/DistanceUV.prefab?) [M] | ThickPaintSingleSided.mat / shared/unresolved | cutout | 0.05–1.5 | 0.2 | RenderBackfaces | 0.0 | hidden compat → ThickPaint (LooksIdentical: upgraded on load) [link inferred] |
| Dr. Wigglez | WigglyGraphite | `5347acf0-a8e2-47b6-8346-30c70719d763` | Basic | QuadStripBrushDistanceUV (Line/DistanceUV.prefab?) [M] | WigglyGraphiteDoubleSided.mat / WigglyGraphiteDoubleSided | cutout | 0.05–1.5 | 0.1 | AR | 16.0 | shipping |
| Dr. Wigglez | WigglyGraphiteSingleSided | `e814fef1-97fd-7194-4a2f-50c2bb918be2` | Basic | QuadStripBrushDistanceUV (Line/DistanceUV.prefab?) [M] | WigglyGraphiteSingleSided.mat / WigglyGraphiteSingleSided | cutout | 0.05–1.5 | 0.1 | RenderBackfaces | 16.0 | hidden compat → WigglyGraphite (LooksIdentical: upgraded on load) |
| Wireframe | Wireframe | `2c1a6a63-6552-4d23-86d7-58f6fba8581b` | Basic | QuadStripUnitizedUVBrush (Line/UnitizedUV.prefab) [M] | Wireframe.mat / Wireframe | cutout | 0.05–2 | 0 | AR | — | experimental? |
| Pinched Flat | DoubleTaperedFlat | `0d3889f3-3ede-470c-8af4-f44813306126` | Basic | FlatGeometryBrush · Stretch UV + offset→uv1, M11 path (MidpointPlusOffset.prefab) [H] | DiffuseNoTextureDoubleSided.mat / DiffuseNoTextureDoubleSided | opaque | 0.025–3 | 0.1 | M11 | 0.0 | shipping |
| Pinched Marker | DoubleTaperedMarker | `0d3889f3-3ede-470c-8af4-de4813306126` | Basic | FlatGeometryBrush · Stretch UV + offset→uv1, M11 path (MidpointPlusOffset.prefab) [H] | DoubleTaperedMarker.mat / DoubleTaperedMarker | opaque | 0.025–2 | 0.1 | M11 | 0.0 | shipping |
| Electricity | Electricity | `f6e85de3-6dcc-4e7f-87fd-cee8c3d25d51` | Basic | FlatGeometryBrush · Stretch UV + offset→uv1, M11 path (MidpointPlusOffset.prefab) [H] | Electricity.mat / Electricity | additive | 0.02–0.05 | 0.1 | AR M11 emissive 10 | 0.0 | shipping |
| Tapered Marker | TaperedMarker_Flat | `1a26b8c0-8a07-4f8a-9fac-d2ef36e0cad0` | Basic | FlatGeometryBrush · Stretch, non-M11? (FlatStretch.prefab?) [L] | TaperedMarkerFlat.mat / shared/unresolved | cutout | 0.025–1 | 0 |  | 0.0 | hidden compat → TaperedMarker (rendered as itself) [link inferred] |
| Chromatic Wave | ChromaticWave | `0f0ff7b2-a677-45eb-a7d6-0cd7206f4816` | Basic | TubeBrush · generic (TubeDistanceUV.prefab?) [H class / M params] | ChromaticWave.mat / ChromaticWave | additive | 0.1–0.3 | 0.1 | AR M11 radius→uv0.z | 0.0 | shipping |
| Disco | Disco | `4391aaaa-df73-4396-9e33-31e4e4930b27` | Basic | TubeBrush · generic (TubeDistanceUV.prefab?) [H class / M params] | Disco.mat / Disco | opaque | 0.02–0.5 | 0.5 | AR M11 radius→uv0.z | 0.0 | shipping |
| Faceted Tube | FacetedTube | `4391ffaa-df73-4396-9e33-31e4e4930b27` | Basic | TubeBrush · generic (TubeDistanceUV.prefab?) [H class / M params] | FacetedTube.mat / shared/unresolved | opaque | 0.02–0.5 | 0.5 | radius→uv0.z | — | experimental? |
| Icing | Icing | `2f212815-f4d3-c1a4-681a-feeaf9c6dc37` | Basic | TubeBrush · generic (TubeDistanceUV.prefab?) [H class / M params] | Icing.mat / shared/unresolved | opaque | 0.025–0.5 | 0.1 | radius→uv0.z | 16.0 | shipping |
| Light Wire | LightWire | `4391aaaa-df81-4396-9e33-31e4e4930b27` | Basic | TubeBrush · generic (TubeDistanceUV.prefab?) [H class / M params] | LightWire.mat / LightWire | opaque | 0.02–0.1 | 1 | AR radius→uv0.z | 0.0 | shipping |
| Neon Pulse | NeonPulse | `b2ffef01-eaaa-4ab5-aa64-95a2c4f5dbc6` | Basic | TubeBrush · generic (TubeDistanceUV.prefab?) [H class / M params] | NeonPulse.mat / NeonPulse | additive | 0.025–0.15 | 0.2 | AR M11 radius→uv0.z emissive 10 | 0.0 | shipping |
| Toon | Toon | `4391385a-df73-4396-9e33-31e4e4930b27` | Basic | TubeBrush · generic (TubeDistanceUV.prefab?) [H class / M params] | Toon.mat / Toon | opaque | 0.02–0.5 | 0.1 | AR M11 radius→uv0.z | 0.0 | shipping |
| Tube Toon Inverted | TubeToonInverted | `9871385a-df73-4396-9e33-31e4e4930b27` | Basic | TubeBrush · generic (TubeDistanceUV.prefab?) [H class / M params] | TubeToonInverted.mat / TubeToonInverted | opaque | 0.02–0.5 | 0.1 | radius→uv0.z | — | experimental? |
| Waveform Tube | WaveformTube | `0f5820df-cb6b-4a6c-960e-56e4c8000eda` | Basic | TubeBrush · generic (TubeDistanceUV.prefab?) [H class / M params] | WaveformTube.mat / WaveformTube | opaque | 0.1–0.3 | 1 | AR radius→uv0.z | — | experimental? |
| Wire | Wire | `4391385a-cf83-4396-9e33-31e4e4930b27` | Basic | TubeBrush · generic (TubeDistanceUV.prefab?) [H class / M params] | Wire.mat / shared/unresolved | opaque | 0.025–1 | 0.1 | M11 radius→uv0.z | 0.0 | shipping |
| Comet | Comet | `1caa6d7d-f015-3f54-3a4b-8b5354d39f81` | Basic | TubeBrush · Comet modifier (Comet/TubeBrush_Comet.prefab) [H] | Comet.mat / Comet | additive | 0.1–1.5 | 0.4 | AR radius→uv0.z emissive 0.5 | 16.0 | shipping |
| Lofted | Lofted | `d381e0f5-3def-4a0d-8853-31e9200bcbda` | Basic | TubeBrush · DoubleSidedTaper (Lofted/Lofted.prefab) [H] | Lofted.mat / shared/unresolved | opaque | 0.02–0.5 | 0 | radius→uv0.z | 16.0 | shipping |
| Petal | Petal | `e0abbc80-0f80-e854-4970-8924a0863dcc` | Basic | TubeBrush · Petal modifier (Petal/Tube_Petal.prefab) [H] | Petal.mat / Petal | opaque | 0.1–1 | 1 | radius→uv0.z | 16.0 | shipping |
| Spikes | Spikes | `cf7f0059-7aeb-53a4-2b67-c83d863a9ffa` | Basic | TubeBrush · (params VERIFY) (Spikes/Tube_Spikes.prefab) [M] | Spikes.mat / shared/unresolved | opaque | 0.05–2 | 0.5 | radius→uv0.z | 16.0 | shipping |
| Coarse Bristles | CoarseBristles | `1161af82-50cf-47db-9706-0c3576d43c43` | Basic | SprayBrush (Spray.prefab) [H] | CoarseBristlesDoubleSided.mat / shared/unresolved | cutout | 0.1–2 | 0.5 | nondet | 15.0 | shipping |
| Coarse Bristles | CoarseBristlesSingleSided | `79168f10-6961-464a-8be1-57ed364c5600` | Basic | SprayBrush (Spray.prefab) [H] | CoarseBristlesSingleSided.mat / shared/unresolved | cutout | 0.1–2 | 0.5 | nondet RenderBackfaces | 0.0 | hidden compat → CoarseBristles (LooksIdentical: upgraded on load) [link inferred] |
| Dot Marker | DotMarker | `d1d991f2-e7a0-4cf1-b328-f57e915e6260` | Basic | SprayBrush (Spray.prefab) [H] | DotMarker.mat / shared/unresolved | cutout | 0.05–2 | 1 | nondet | 0.0 | shipping |
| Leaves | Leaves | `4a76a27a-44d8-4bfe-9a8c-713749a499b0` | Basic | SprayBrush (Spray.prefab) [H] | LeavesDoubleSided.mat / shared/unresolved | cutout | 0.7–1.5 | 0.5 | nondet | 15.0 | shipping |
| Leaves | LeavesSingleSided | `ea19de07-d0c0-4484-9198-18489a3c1487` | Basic | SprayBrush (Spray.prefab) [H] | LeavesSingleSided.mat / shared/unresolved | cutout | 0.7–1.5 | 0.5 | nondet RenderBackfaces | 0.0 | hidden compat → Leaves (LooksIdentical: upgraded on load) [link inferred] |
| Splatter | Splatter | `8dc4a70c-d558-4efd-a5ed-d4e860f40dc3` | Basic | SprayBrush (Spray.prefab) [H] | SplatterDoubleSided.mat / shared/unresolved | cutout | 0.1–0.5 | 0.2 | nondet | 15.0 | shipping |
| Splatter | SplatterSingleSided | `7a1c8107-50c5-4b70-9a39-421576d6617e` | Basic | SprayBrush (Spray.prefab) [H] | SplatterSingleSided.mat / shared/unresolved | cutout | 0.1–0.5 | 0.2 | nondet RenderBackfaces | 0.0 | hidden compat → Splatter (LooksIdentical: upgraded on load) [link inferred] |
| Dance Floor | DanceFloor | `6a1cf9f9-032c-45ec-311e-a6680bee32e9` | Basic | MidpointPlusLifetimeSprayBrush (MiddpointPlusLifetimeGeomSpray.prefab) [H] | DanceFloor.mat / DanceFloor | opaque | 0.2–0.2 | 1 | AR | — | experimental? |
| Hyper Grid | HyperGrid | `6a1cf9f9-032c-45ec-9b6e-a6680bee32e9` | Basic | MidpointPlusLifetimeSprayBrush (MiddpointPlusLifetimeGeomSpray.prefab) [H] | HyperGrid.mat / HyperGrid | additive | 0.1–0.2 | 1 | AR | 0.0 | shipping |
| Waveform Particles | WaveformParticles | `6a1cf9f9-032c-45ec-9b6e-a6680bee30f7` | Basic | MidpointPlusLifetimeSprayBrush (MiddpointPlusLifetimeGeomSpray.prefab) [H] | WaveformParticles.mat / WaveformParticles | additive | 0.1–0.1 | 0.1 | AR nondet | — | experimental? |
| Bubbles | Bubbles | `89d104cd-d012-426b-b5b3-bbaee63ac43c` | Basic | GeniusParticlesBrush (GeniusParticle.prefab) [H] | Bubbles.mat / Bubbles | additive | 0.075–0.15 | 0 | nondet | 10.0 | shipping |
| Dots | Dots | `6a1cf9f9-032c-45ec-9b1d-a6680bee30f7` | Basic | GeniusParticlesBrush (GeniusParticle.prefab) [H] | Dots.mat / Dots | additive | 0.4–0.8 | 0 | AR nondet | 10.0 | shipping |
| Embers | Embers | `02ffb866-7fb2-4d15-b761-1012cefb1360` | Basic | GeniusParticlesBrush (GeniusParticle.prefab) [H] | Embers.mat / Embers | additive | 0.025–0.075 | 0 | AR nondet | 10.0 | shipping |
| Smoke | Smoke | `70d79cca-b159-4f35-990c-f02193947fe8` | Basic | GeniusParticlesBrush (GeniusParticle.prefab) [H] | Smoke.mat / Smoke | additive | 1–2 | 0.2 | nondet | 10.0 | shipping |
| Snow | Snow | `d902ed8b-d0d1-476c-a8de-878a79e3a34c` | Basic | GeniusParticlesBrush (GeniusParticle.prefab) [H] | Snow.mat / Snow | additive | 0.025–0.15 | 0 | AR nondet | 10.0 | shipping |
| Stars | Stars | `0eb4db27-3f82-408d-b5a1-19ebd7d5b711` | Basic | GeniusParticlesBrush (GeniusParticle.prefab) [H] | Stars.mat / Stars | additive | 0.075–0.15 | 0.2 | AR nondet emissive 10 | 10.0 | shipping |
| Diamond | DiamondHull | `c8313697-2563-47fc-832e-290f4c04b901` | Basic | HullBrush (MatteHull/HullPrefab.prefab) [H] | DiamondHull.mat / DiamondHull | additive | 0.005–1 | 0.1 | M11 playback@stroke | 16.0 | shipping |
| Matte Hull | MatteHull | `79348357-432d-4746-8e29-0e25c112e3aa` | Basic | HullBrush (MatteHull/HullPrefab.prefab) [H] | MatteHull.mat / shared/unresolved | opaque | 0.005–1 | 0.1 | M11 playback@stroke | 16.0 | shipping |
| Shiny Hull | ShinyHull | `faaa4d44-fcfb-4177-96be-753ac0421ba3` | Basic | HullBrush (MatteHull/HullPrefab.prefab) [H] | ShinyHull.mat / shared/unresolved | opaque | 0.005–1 | 0.1 | M11 playback@stroke | 16.0 | shipping |
| Unlit Hull | UnlitHull | `a8fea537-da7c-4d4b-817f-24f074725d6d` | Basic | HullBrush (MatteHull/HullPrefab.prefab) [H] | UnlitHull.mat / shared/unresolved | opaque | 0.005–1 | 0.1 | M11 playback@stroke | 16.0 | shipping |
| Concave Hull | ConcaveHull | `7ae1f880-a517-44a0-99f9-1cab654498c6` | Basic | ConcaveHullBrush (ConcaveHull/ConcaveHullPrefab.prefab) [H] | MatteHull.mat (same GUID as MatteHull) / shared/unresolved | opaque | 0.005–1 | 0.1 | M11 playback@stroke | — | experimental? |
| 3D Printing Brush | Square3DPrintBrush | `d3f3b18a-da03-f694-b838-28ba8e749a98` | Basic | Square3DPrintBrush (Square3DPrintBrush.prefab) [H] | Square3DPrintBrush.mat / shared/unresolved | opaque | 0.05–1 | 0.9 | M11 radius→uv0.z | — | experimental? |
| BlocksGem | BlocksGem | `232998f8-d357-47a2-993a-53415df9be10` | Blocks | BlocksBrushScript (layout only) (BlocksFakeBrush.prefab) [H] | BlocksGem.mat / BlocksGem | additive | 0–0 | 0 |  | 14.0 | non-stroke (import/export material) |
| BlocksGlass | BlocksGlass | `3d813d82-5839-4450-8ddc-8e889ecd96c7` | Blocks | BlocksBrushScript (layout only) (BlocksFakeBrush.prefab) [H] | BlocksGlass.mat / BlocksGlass | additive | 0–0 | 0 |  | 14.0 | non-stroke (import/export material) |
| BlocksPaper | BlocksPaper | `0e87b49c-6546-3a34-3a44-8a556d7d6c3e` | Blocks | BlocksBrushScript (layout only) (BlocksFakeBrush.prefab) [H] | BlocksPaper.mat / BlocksPaper | opaque | 0–0 | 0 |  | 14.0 | non-stroke (import/export material) |
| EnvironmentDiffuse | EnvironmentDiffuse | `0ad58bbd-42bc-484e-ad9a-b61036ff4ce7` | Poly | EnvironmentBrushScript (1 UV set) (EnvironmentFakeBrush.prefab) [H] | EnvironmentSingleSided.mat / shared/unresolved | opaque | 0–0 | 0 |  | 16.0 | non-stroke (import/export material) |
| EnvironmentDiffuseLightMap | EnvironmentDiffuseLightMap | `d01d9d6c-9a61-4aba-8146-5891fafb013b` | Poly | EnvironmentBrushScript (2 UV sets) (EnvironmentLightmapFakeBrush.prefab) [H] | EnvironmentSingleSided.mat / shared/unresolved | opaque | 0–0 | 0 |  | 16.0 | non-stroke (import/export material) |
| PbrTemplate | PbrTemplate | `f86a096c-2f4f-4f9d-ae19-81b99f2944e0` | Poly | PbrBrushScript (layout only) (PbrFakeBrush.prefab) [H] | (shared .mat) / shared/unresolved | opaque | 0–0 | 0 |  | 15.0 | non-stroke (import/export material) |
| PbrTransparentTemplate | PbrTransparentTemplate | `19826f62-42ac-4a9e-8b77-4231fbd0cfbf` | Poly | PbrBrushScript (layout only) (PbrFakeBrush.prefab) [H] | (shared .mat) / shared/unresolved | alpha | 0–0 | 0 |  | 15.0 | non-stroke (import/export material) |

Other per-brush values that the geometry code reads:

**Spray**

| Brush | SprayRateMultiplier | RotationVariance | PositionVariance | SizeVariance | AtlasV |
|---|---|---|---|---|---|
| CoarseBristles | 2 | 5 | 0.05 | 0.3 | 4 |
| Leaves | 2 | 20 | 0.15 | 0.3 | 4 |
| Splatter | 3 | 180 | 0.05 | 0.5 | 4 |
| DotMarker | 3 | 0 | 0 | 0 | 1 |

**MidpointPlusLifetimeSpray**

| Brush | SprayRateMultiplier |
|---|---|
| WaveformParticles | 4 |
| HyperGrid, DanceFloor | 1 |

**Particles**

| Brush | ParticleRate | ParticleSpeed | InitialRotationRange | RandomizeAlpha | AtlasV |
|---|---|---|---|---|---|
| Smoke | 0.05 | 0.1 | 360 | no | 4 |
| Stars | 0.3 | 0.65 | 0 | yes | 4 |
| Embers | 0.35 | 0 | 0 | yes | 1 |
| Snow | 0.35 | 1 | 0 | yes | 1 |
| Bubbles | 0.15 | 0.65 | 0 | yes | 1 |
| Dots | 0.1 | 0 | 0 | yes | 1 |

**Back-face hue shift:** WetPaint 0.25, WigglyGraphite 0.5. It is a QuadStrip-only feature and is visible only when `RenderBackfaces` is set, i.e. on the compat "SingleSided" versions.

### 2.3 Hidden, compat and upgrade rules
- **Hidden in GUI:** brushes listed only in `CompatibilityBrushes`, and implicit ancestors reached through `m_Supersedes` (`BrushCatalog.cs:123-145, 181-188`).
- **Load:** each GUID is replaced by the end of its "superseded-by, looksIdentical" chain (`SaveLoadScript.cs:497-506`). **Save:** the reverse (`SketchSnapshot.cs:157-169`).
  - Consequence: most files store the *old* GUIDs. If the inferred links hold, Flat strokes are saved as `280c0a7a…` (FlatSingleSided) and Ink as `c0012095…`; those are also the GUIDs in the legacy Toolkit list (`Assets/Editor/ToolkitUtils.cs:47-88`).
  - The port must keep those GUIDs in its catalog and upgrade on load exactly like Tilt Brush.
  - The new versions are **single-geometry plus cull-off shader**. The old ones duplicate back geometry (`m_RenderBackfaces=1`), and **that duplication changes vertex indices and therefore random salts.** Since Tilt Brush always renders the upgraded brush, render the upgraded one too.
- **Not upgraded** (`m_LooksIdentical=0`, rendered as themselves): FlatDeprecated and TaperedMarker_Flat.
  - FlatDeprecated keeps `RenderBackfaces=1`, so it needs NS=2 and 12-vertex quads in QuadStrip.
- **`m_Nondeterministic` brushes** (particles, spray, WaveformParticles) are only skipped by the editor sanity checker (`SketchMemoryScript.cs:910-915`). They are still seeded deterministically.

### 2.4 Experimental brushes not in the sparse clone (`Assets/Resources/X/Brushes`, names from git tree)
BubbleWand, CandyCane, Charcoal, Digital, DoubleFlat, Drafting, DryBrush, DuctTapeGeometry, Fairy, Feather, Fire 2, FlatGeometry, Gouache (+SingleSided), Guts, HolidayTree, InkGeometry, KeijiroTube, Lacewing, LeakyPen, LitWire, LoftedHueShift, MarbledRainbow, MarkerGeometry, Muscle, MylarTube, OilPaintGeometry, PaperGeometry, Plait, Race, Rain, RisingBubbles, SingleSided, Slice, SmoothHull, Snowflake, Space, Sparks, SquarePaper, TaperedHueShift, TaperedMarkerGeometry, TaperedWire, Test/{Leaves2, ThickGeometry, TubeAdditive, TubeDiffuse, TubeUnlit}, WatercolorPaper, WatercolorPaperGeometry, WetPaintGeometry, Wind.

Most reuse Flat/Tube/Hull/Particle classes, which the X-folder prefab names show (`Tube_Rain`, `Tube_Sparks`, `Tube_Tapered`, `HullPrefabSmooth`, `LoftedHueShift.prefab`). A few use classes the port can drop: ParentBrush (Plait, CandyCane, HolidayTree, Snowflake), Slice, Thick, Square, BubbleWand. Their GUIDs must come from the full clone. Open Brush sketches may contain them.

---

## 3. Control-point pipeline

### 3.1 Spaces and units
- **Units:** `App.METERS_TO_UNITS = 10`, so 1 unit = 10 cm (`App.cs:42-43`).
- **Brushes work in two spaces** (`BaseBrushScript.cs:15-50`):
  - **Local** = canvas space. Everything is generated here.
  - **Pointer** = room space (suffix `_PS`). It only scales densities and thresholds.
- `POINTER_TO_LOCAL = m_LastSpawnXf.scale` (`BaseBrushScript.cs:120-127`), which is the stroke's `m_BrushScale` (`StrokeData.cs:25-28`), assumed constant for the stroke.
  - Every metric constant is written as `meters_PS * METERS_TO_UNITS * POINTER_TO_LOCAL`.
  - This makes generation invariant to the canvas scale at draw time: drawing while the user is "big" yields sparser geometry.
- **Brush size** `m_BrushSize` is stored in pointer units. Local size = `brushSize * brushScale` (`Stroke.cs:107-111`).
- **Recommendation:** keep the port's geometry layer in these exact units and in Unity's left-handed axes (§6.6).

### 3.2 `ControlPoint`
`PointerManager.cs:43-56`, `[StructLayout(Sequential, Pack=1)]`, 36 bytes:

| Field | Type | Meaning |
|---|---|---|
| `m_Pos` | Vector3 | Canvas space |
| `m_Orient` | Quaternion xyzw | Pointer pose in canvas space, with forward = brush direction |
| `m_Pressure` | float 0..1 | |
| `m_TimestampMs` | uint | Sketch time |

- File I/O uses an extension mask (Pressure, Timestamp) with a raw memcpy fast path (`SketchWriter.cs:186-221, 371-418`). Missing pressure defaults to 1 (`SketchWriter.cs:395`).
- Per-stroke data: brush GUID index, `Color`, `m_BrushSize`, plus extensions Flags, Scale (`m_BrushScale`, default 1), Group and Seed (`SketchWriter.cs:176-200`).

### 3.3 Sampling, "keepers", spacing
- **Rate:** once per rendered frame for every active pointer. The path is `PointerManager.Update → PointerScript.UpdatePointer → UpdateLineFromObject` (`PointerManager.cs:414-418`, `PointerScript.cs:400-475`).
- **Each frame:**
  - The brush receives `UpdatePosition_LS(xf, pressure)`, which first checks `IsOutOfVerts()` (`BaseBrushScript.cs:187-196`).
  - It returns *keep* when it committed a new knot or solid.
  - `SetControlPoint(xf, isKeeper)` appends a new CP only if the previous one was a keeper; otherwise it overwrites the last CP (`PointerScript.cs:680-700`).
- **Result:** the stored CP list is `[cp0 (initial pose, keeper), keeper₁ … keeperₙ, live tail]`. **Spacing is controlled by the brush's spawn interval, not by frame rate.** The only frame-rate effect is overshoot of up to one frame of motion past the threshold.
- **First CP:** `cp0` is the pose at `CreateNewLine` (`PointerManager.cs:928-953`). The first `UpdatePosition` happens on the next frame.

Spawn interval (local units). Notation: `P2L = POINTER_TO_LOCAL`; `size(p) = brushSize·P2L·lerp(pressureSizeMin, 1, p)` with clamped lerp (`BaseBrushScript.cs:320-323`).

| Class | Keep when | Interval | Cite |
|---|---|---|---|
| QuadStrip | `move ≥ interval` and `move ≥ 0.005·P2L` | `0.015·P2L + 0.2·size(p̃)` | `QuadStripBrush.cs:49-51, 99-102, 667-675` |
| FlatGeometry | `|pos − knot[n−1]| > interval` | `0.02·P2L + 0.2·size(p̃)` | `FlatGeometryBrush.cs:39-42, 80-83`; `GeometryBrush.cs:423-424` |
| Tube | same test | `m_SolidMinLengthMeters_PS(0.002)·10·P2L + 0.2·size(p̃)` | `TubeBrush.cs:114-117` |
| Spray, LifetimeSpray | same test | `size(p̃)/m_SprayRateMultiplier` | `SprayBrush.cs:71-73` |
| GeniusParticles | **total pointer path length since stroke start** > interval (never reset, so after the first interval *every* sample is kept) | `0.025·P2L / m_ParticleRate` | `GeniusParticlesBrush.cs:25, 87-93, 105, 157-170` |
| Hull, ConcaveHull | same test as Flat | `0.002·10·P2L` | `HullBrush.cs:149-151` |

`p̃` = smoothed pressure (§3.4).

### 3.4 Pressure
- **Source:**
  - Analog trigger ratio (`FreePaintTool.cs:69`).
  - Constant 1 for the sketch-surface tool (`SketchSurfaceTool.cs:54`) and for straightedge (`PointerManager.cs:28, 859`).
- **GeometryBrush smoothing** (`GeometryBrush.cs:575-582`):
  - `k = 0.1^(d / w)`, where `d` = distance between consecutive knot positions (local) and `w = 0.2 m (0.1 if M11)·10·P2L`.
  - `p̃ₙ = k·p̃ₙ₋₁ + (1−k)·pₙ`.
  - Knot 0's pressure is retroactively set from the first updates: `0` if M11 or preview, else the current pressure (`GeometryBrush.cs:395-401`).
  - SprayBrush and GeniusParticlesBrush pass `bSmoothPositions=false`, which uses raw pressure (`GeometryBrush.cs:410-414`; `SprayBrush.cs:51-55`; `GeniusParticlesBrush.cs:61-65`). MidpointPlusLifetime, Slice, Hull and Tube keep the default `true`.
- **QuadStrip smoothing** (`QuadStripBrush.cs:631-642`): the same exponential, using the distance from the last *spawn* position in meters and window `0.2·P2L`.
- **Mapping:**
  - Width: `size(p̃)` (`BaseBrushScript.cs:320-323`).
  - Alpha: `clamp01(m_Opacity·lerp(range.x, range.y, p̃))` (`BaseBrushScript.cs:333-337`).
  - Random size (spray, particles): `size·(1 + rng.In01(salt)·m_SizeVariance)` (`BaseBrushScript.cs:326-329`).
  - `Mathf.Lerp` clamps t, so the port must clamp too.

### 3.5 Position smoothing
- **GeometryBrush:**
  - `knot[n−1].smoothedPos = (p[n−2] + 2·p[n−1] + p[n]) / 4`, computed when knot *n* arrives. The newest knot uses its raw position (`GeometryBrush.cs:402-409`).
  - **Only Tube** uses `smoothedPos` for geometry. Flat/Hull/Spray use `point.m_Pos`.
  - FlatGeometry non-M11 does its own `0.3/0.4/0.3` vertex smoothing (§4.2).
- **QuadStrip:**
  - Mid-quad averaging and edge fusing (§4.1).
  - Non-keeper frames slerp the facing direction (`QuadStripBrush.cs:688-692`).

### 3.6 Orientation → frames
- **Ribbon frame** `ComputeSurfaceFrameNew(prefRight, nMove, ori)` (`BaseBrushScript.cs:365-383`):
  - `right = normalize( flip(prefRight, F×nMove) + flip(prefRight, U×nMove)·|F·nMove| )`
  - `normal = nMove × right`
  - F and U are the pointer's forward and up axes.
  - The ribbon faces the pointing direction. When dragging along the pointer axis, it falls back to pointer up.
  - It always returns a left-handed basis.
  - `prefRight` is the previous knot's right vector, used to avoid flips. All descriptors have `m_BackIsInvisible = 0`.
- **Tube frame:** `MathUtils.ComputeMinimalRotationFrame(tangent, prevFrame?, ori)` (`MathUtils.cs:838-857`).
  - With a previous frame, it is parallel transport: `FromToRotation(prevFwd, tangent) * prev`.
  - The bootstrap is `LookRotation(tangent, ori·up)`, falling back to `ori·right` when `Dot(up, tangent) < 0.01`.
  - **This check is buggy** (it is not `|dot| > 0.99`), but it decides the starting twist of every tube, so **replicate it verbatim.**
- **Slice:** a private parallel-transport variant (`SliceBrush.cs:80-85`).
- **ParentBrush:** `MathUtils` version.
- **The pointer pose itself** is the controller's attach transform. It includes the user-tunable "pointer angle" (default 25°, `PointerManager.cs:84, 449-451`). On visionOS the "brush tip frame" that we synthesize from hands or accessories directly determines how flat brushes face (interaction agent).

### 3.7 Stroke length limits / splitting
These rules apply only while drawing interactively. Replay never splits.

| Class | Stroke ends when | Cite |
|---|---|---|
| GeometryBrush | `NumVerts > 9000` (soft) or would exceed index `0xfffe` (hard) | `GeometryBrush.cs:159, 250-259` |
| QuadStrip | 1000 quads (`MasterBrush.kActiveStrokeQuads`) | `MasterBrush.cs:32`, `QuadStripBrush.cs:776-779` |
| Hull | `PlatformConfig.HullBrushMaxKnots` / `MaxVertInputs` | `HullBrush.cs:128-140` |

The pointer manager then calls `FinalizeLine(isContinue) + InitiateLine(isContinue)`, so a long gesture becomes several strokes in the file (`PointerManager.cs:747-757`). **The port must apply the same limits when authoring**, or Tilt Brush and Open Brush would truncate the strokes on load: `UpdatePosition_LS` refuses input once `IsOutOfVerts()` is true.

### 3.8 Straightedge and symmetry hooks
- **Straightedge** (`PointerManager.cs:909-953`, `PointerScript.cs:440-470`, `ParametricStrokeCreator.cs`):
  - A `ParametricStrokeCreator` produces the CPs every frame:
    - Line: 31 points, positions lerped, rotations slerped (`:216`).
    - Circle: 31 points (`:339`).
    - Sphere: `max(loops·20, 2)` points (`:109-114`).
  - Each frame the brush is reset (`ResetBrushForPreview`) and re-fed all CPs. Pressure is 1.
  - The stored CPs are the creator's points, not keepers.
  - Brushes with `NeedsStraightEdgeProxy()` (GeniusParticles, Spray) are drawn with a proxy brush. Their real CPs are then replayed over 16 frames (`PointerManager.cs:840-903`).
- **Symmetry:** each mirror is a separate pointer whose pose is `ReflectPoseKeepHandedness` (plane mode) or a rotation about the widget's Y axis (4-way) (`PointerManager.cs:619-704`).
  - Each produces an independent stroke. Strokes after the first carry `IsGroupContinue` (`PointerManager.cs:968-994`).
  - Because handedness is kept, the frame math is unchanged.
  - **Symmetry needs no geometry support.** Mirrored strokes are ordinary strokes in the file.

### 3.9 Replay and determinism
Load path for a single stroke (`PointerScript.cs:729-772, 877-906, 519-530`; `Playback/StrokePlayback.cs:71-123`):
1. Resolve the brush (with the LooksIdentical upgrade).
2. `Create(canvas, TRS(cp0.pos, cp0.orient, brushScale), desc, color, brushSize)`, then `SetIsLoading()` and `RandomSeed = stroke.m_Seed`.
3. Feed **every** CP, *including cp0 again*, skipping only simplifier-dropped CPs, with `UpdatePosition_LS(TRS(cp.pos, cp.orient, brushScale), cp.pressure)`.
4. `ApplyChangesToVisuals()` runs the geometry pass, then `FinalizeBatchedBrush()`.
   - Quick-load and `m_PlayBackAtStrokeGranularity` brushes do this once per stroke (`ScenePlaybackByDistance.cs:34`).
   - Animated playback calls it every frame, which only matters for QuadStripStretchUV's stale-length quirk (§4.1).

Determinism ingredients:
- **Seed:**
  - Interactive strokes get `MathUtils.RandomInt()` (`BaseBrushScript.cs:223`) and save it (`PointerScript.cs:808`, `SketchWriter.cs:181, 198-199`).
  - The `StrokeData.cs:31-33` comment saying the seed is "not serialized" is **stale**.
- **Legacy seed backfill** for files without the Seed extension (`SketchWriter.cs:321-331`):
  - `seed = (((i*397) ^ guid.GetHashCode())*397 ^ color.GetHashCode())*397 ^ brushSize.GetHashCode()`, where `i` is the stroke index in the file.
  - It needs Mono/.NET Framework `Guid.GetHashCode` (`_a ^ ((_b<<16)|(ushort)_c) ^ ((_f<<24)|_k)`), Unity `Color.GetHashCode` via `Vector4` (`x ^ y<<2 ^ z>>2 ^ w>>1`) and .NET Framework `float.GetHashCode` (0 for ±0, otherwise raw bits). **VERIFY** all three against Unity 2018.4 Mono.
- **RNG:** `StatelessRng(seed).In01(salt) = min(float(lowbias32(uint(seed ^ salt))) · 2⁻³², 1−2⁻²⁴)` (`StatelessRng.cs:93-135`).
  - `InRange`, `InIntRange`, `OnUnitCircle`, `InUnitCircle`, `OnUnitSphere`, `InUnitSphere` and `Rotation` consume fixed salt offsets (`:138-189`).
  - It is stateless and order-independent, so it is trivially portable.
- **Salts** are knot or vertex indices:

| Use | Salt | Cite |
|---|---|---|
| Flat/Tube/Thick UV start and atlas row | `knot.iVert − 1` | `FlatGeometryBrush.cs:385, 427`; `TubeBrush.cs:236` |
| QuadStripStretch | `iSegmentBack·6` | `QuadStripBrushStretchUV.cs:119` |
| QuadStripDistance | `iSolid0·Stride` | `QuadStripBrushDistanceUV.cs:60` |
| Spray | `10·(knot·12 + quad%12)` | `SprayBrush.cs:60-69` |
| LifetimeSpray | `10·(knot·5 + quad)` | `MidpointPlusLifetimeSprayBrush.cs:132` |
| Particles | `16·(knot·16 + i)` | `GeniusParticlesBrush.cs:73-78` |

  → **Exact vertex and knot counts are required** to reproduce texture offsets, atlas cells, spray and particle scatter. Shape is robust to small drifts; texture "randomness" is not.
- **Timestamps:**
  - Not used for geometry, except particle and lifetime-spray birth time.
  - These come from `CurrentSketchTime` at generation time, not from the file (`GeometryBrush.cs:393`; `GeniusParticlesBrush.cs:365-372`; `MidpointPlusLifetimeSprayBrush.cs:159-161`).
  - `App.Config.m_ForceDeterministicBirthTimeForExport` forces 0.
- **Simplifier:**
  - `RdpStrokeSimplifier` may drop CPs on load according to the quality level (auto-adjusted by sketch weight, `QualityControls.cs:384-411`; levels in `AppQualitySettingLevels.cs:45-49`).
  - Head, tail, middle and reversal points are protected per descriptor (`RdpStrokeSimplifier.cs:33-100`).
  - On desktop quality the level is 0. **Port: level 0 for fidelity.** Keep the simplifier as an optional LOD tool.
- **Unity math semantics to reproduce:**
  - `Vector3.normalized` returns 0 when magnitude ≤ 1e-5.
  - `Mathf.Lerp`, `Vector3.Lerp` and `InverseLerp` clamp t.
  - `Vector3.Angle`, `Quaternion.Angle` (dot > 1−1e-6 → 0), `Quaternion.LookRotation`, `FromToRotation`, `Slerp` and `Vector3.Slerp` are native in Unity: implement them and golden-test.
  - `Mathf.Pow`, `Sin`, `Atan` are float casts of `System.Math` doubles.
  - `Color`→`Color32` truncates with `(byte)(clamp01(c)·255)` in Unity 2018 (**VERIFY**).
  - Small numeric differences change shape imperceptibly. They matter only when they flip a discrete decision (keep/no-keep, break, `dot<0`); the golden tests in §6.12 catch these.

---

## 4. Geometry classes

### 4.0 Shared GeometryBrush machinery (`GeometryBrush.cs`)
- **Knot** (`:22-93`): `point` (CP), `smoothedPos`, `smoothedPressure`, `length`, `qFrame`, `nRight`, `nSurface`, `iTri`, `iVert (ushort)`, `nTri`, `nVert (ushort)`, `startsGeometry`, `endsGeometry`.
  - `HasGeometry ⇔ nVert>0`. Knot 0 never has geometry.
  - Contiguity invariants are documented at `:48-67`.
- **Init** (`:302-323`): two identical knots at the start pose with pressure 1.
  - `UpdatePositionImpl` mutates the **last** knot (`:384-436`).
  - On keep it appends a duplicate as the new live knot, with `iVert/iTri` at the end and `nVert=0`.
- **Generation** is deferred to `ApplyChangesToVisuals` → `ControlPointsChanged(m_FirstChangedControlPoint)` (`:359-377`).
  - Each class regenerates from the first changed knot, backing up one or two knots.
  - `ResizeGeometry()` sets array sizes to exactly the last knot's `iVert+nVert` and `iTri+nTri` (`:540-546`).
  - **The result is a pure function of the knot list.** Incremental and one-shot generation agree, which is why Tilt Brush can regenerate on load.
- **Double-sided helper:**
  - `NS` = 1 or 2.
  - `SetVert` writes the back vertex at `i+1` with `−n` and the same colour (`:463-476`).
  - `SetTri` writes the back triangle reversed (`:446-458`).
  - `SetTangent` orthogonalizes against the normal; the back copy gets `w = −w` (`:526-536`).
  - `SetDoubleSided(desc)` toggles from `m_RenderBackfaces` (`:286-300`).
- **Mesh update while drawing:** the entire `GeometryPool` is copied into the stroke's own dynamic `Mesh` every frame (`:374-376`; `GeometryPool.CopyToMesh` `:715-743`). Generation is incremental, upload is a full rewrite (≤ 9k verts).

### 4.1 QuadStripBrush family (`QuadStripBrush.cs`, `*StretchUV.cs`, `*DistanceUV.cs`, `QuadStripUnitizedUVBrush.cs`)
This is the core of roughly 23 shipping brushes under the primary hypothesis. It is **stateful and incremental**, not knot-list based.

**Storage**
- A pooled `MasterBrush` with 6000 preallocated vertices (1000 quads), each quad stored as **6 unshared verts**. The index array is the identity (`MasterBrush.cs:32, 80-113`).
- Quad vertex order (`QuadStripBrush.cs:26-30, 558-565`):
  ```
  0 = c−f−r (back-left)    1 = c+f−r (front-left)    2 = c−f+r (back-right)
  3 = c−f+r                4 = c+f−r                 5 = c+f+r (front-right)
  tris (0,1,2) (3,4,5)
  ```
- With backfaces (Stride 12), each quad Q is followed by its mirror P. Back vertex mapping is `0 2 1 3 5 4` with negated normals (`:569-589`, `BaseBrushScript.cs:444-452`).

**State**
`m_LastSpawnXf` (base), `m_LastFacing`, `m_LastQuadCenter/Forward/Right/Normal`, `m_LastSegmentLengthSolids`, `m_LastSpawnPressure`, `m_LastSizeShrink`, `m_LeadingQuadIndex`, `m_InitialQuadIndex` (segment start), `m_LeadingSegmentInitialQuadIndex?`.

**`UpdatePositionImpl(pos, ori, p)`** (`:655-774`). It *must not* change significant state unless a quad is generated.
1. `p̃ = GetSmoothedPressure(p, pos)`; `interval = 0.015·P2L + 0.2·size(p̃)`.
2. `v = pos − lastSpawnPos`, `move = |v|`. If `move < 0.005·P2L`, return false. Else `facing = v/move`, `gen = move ≥ interval`.
3. `ComputeSurfaceFrameNew(prefRight = lastQuadRight.normalized, facing, ori)` gives `right`, `normal`.
4. If not `gen`: `facing = Vector3.Slerp(lastFacing, facing, move/interval)`.
5. `w = size(p̃) − lastSizeShrink`; `center = (pos + lastSpawnPos)/2`; `fwd = facing·move/2`; `rgt = right·w/2`.
6. **Break and shrink**, only when strip breaks are allowed (`DevOptions.AllowStripBreak` = true) and not in preview, and when the segment already has ≥ 1 solid:
   - If `dot(lastQuadFwd, center − lastSpawnPos) ≤ 0`, it is a **break**: `UpdateUVsForSegment(initial, leading)` and `initial = leading`.
   - Else if `dot(lastQuadFwd, center ± rgt − lastQuadCenter)` have different signs, it is a **self-intersection shrink**. The quad's near edge is clamped to the last quad's endpoints:
     - `rgt` is rebuilt from the endpoint; `w = 2|rgt|`; `sizeShrink += oldW − w`.
     - `fwd = normalize(rgt × (prefFwd × rgt))·|center − lastQuadCenter|/2`.
   - Else if `gen`: `sizeShrink −= min(sizeShrink, move)`, i.e. the shrink recovers with distance.
7. **`AppendLeadingQuad`** (`:420-554`):
   - Place the quad at `leading`; all 6 normals = `normal`.
   - Colours: trailing verts (0, 2, 3) take the previous quad's leading colour; leading verts (1, 4, 5) take `color` with `a = opacity·255`.
   - The back copy gets a hue-shifted colour if `m_BackfaceHueShift ≠ 0`.
   - `leading += quadsPerSolid`.
   - **Smoothing of earlier quads:**
     - If the segment is 1 solid long but the strip is longer, reposition the previous quad from the `m_Last*` state and fuse or squash it.
     - If the segment is 2 long, fuse mid and front.
     - Otherwise set the **mid quad = average of back and front quads** (all 6 verts), then `FuseQuads(back, mid)` and `FuseQuads(mid, front)`.
     - `FuseQuads` averages the shared edge positions and slerp-averages normals when `gen`; otherwise it snaps the front onto the back (`:595-627`).
     - Then `UpdateUVsForQuad(mid)`.
8. `UpdateUVs(min(prevInitial, earliestChanged), leading, w)` (subclass).
9. If `gen`: commit the `m_Last*` state and return true. Else roll back `leading` and `initial`. The leading quad stays drawn and is overwritten next call.

**`GetNumUsedVerts`** (`:104-132`) decides how much of the strip survives finalization:
- The uncommitted leading quad is included only if it is attached to a segment longer than one solid.
- Lone one-solid segments are dropped.
- `ShouldDiscard` ⇔ 0 verts.

**UV subclasses**
- **StretchUV** (`QuadStripBrushStretchUV.cs`):
  - Per-quad length `QuadLength = mean(|v0−v1|, |v3−v5|)` is cached in `m_QuadLengths`. It is updated only for quads in `[iQuad0, iQuad1)` passed to `UpdateUVs` (`:56-69, 200-208`).
  - Segment UV requests are unioned lazily and flushed at `ApplyChangesToVisuals` or finalize (`:71-81, 105-198`). The flush:
    - Picks a row `iAtlas = (int)(In01(iSegmentBack·6)·atlasV)`. **Different formula from the others**, which use `·3331 % atlasV`.
    - Sets `u` = cumulative length / segment length.
    - Writes UVs `(xs,y0) (xe,y0) (xs,y1) (xs,y1) (xe,y0) (xe,y1)` for verts 0..5.
    - Calls `ComputeTangentSpaceForQuads` (`BaseBrushScript.cs:483-548`).
    - With `m_StoreWidthInTexcoord0Z`, sets `uv.z = |v0 − v2|` (trailing width) for all 6 verts. This is Hypercolor's shader input.
    - Mirrors UVs and tangents for backfaces (`w` negated, `BaseBrushScript.cs:434-442`).
  - **Known nondeterminism** (`SketchMemoryScript.cs:832-835`): cached lengths can be stale after fusing. The port should replay with Tilt Brush's load cadence (all CPs, one flush) and replicate the cache-update ranges exactly.
- **DistanceUV** (`QuadStripBrushDistanceUV.cs:45-121`):
  - UVs are recomputed for the last 3 solids of the segment.
  - At segment start: `u0 = In01(iSolid0·Stride)`, row `(int)(u0·3331) % atlasV`.
  - Then `u += tileRate·SolidLength/size`.
  - **Vertex alpha is overwritten with a distance fade:** alpha is 0 at the segment start and at the live tip, ramping linearly over `0.025 m·P2L`. The pressure opacity written by `AppendLeadingQuad` is ignored.
  - Tangents are lazily recomputed for the segment.
- **UnitizedUV** (`QuadStripUnitizedUVBrush.cs:18-49`): every quad gets `(0,1) (1,1) (0,0) (0,0) (1,1) (1,0)`, plus tangents.

**Finalize**
- **Batched** (`QuadStripBrush.cs:225-256`): if single-sided, `WeldSingleSidedQuadStrip` (`:261-408`) rewrites the strip in place into **FlatGeometry topology**:
  - 4 verts for the first quad of each connected run: BR←2, BL←0, FR←5, FL←1.
  - +2 verts (FL←1, FR←5) for each continuing quad. Continuation is detected by **exact position equality** of `v[2]` with the previous FR.
  - Tris `(BR,BL,FL) (BR,FL,FR)`.
  - This drops about one third of the vertices.
- **Double-sided** strips (FlatDeprecated) stay 6 or 12 vertices per quad.
- **Solitary** (non-batched) strokes copy subsets of the arrays (`:202-223`).

### 4.2 FlatGeometryBrush (`FlatGeometryBrush.cs`)
**Layout** (`:66-78`)

| Attribute | Content |
|---|---|
| position | |
| normal | `nSurface` |
| colour | rgba8, alpha = pressured opacity |
| tangent | w = ±1 |
| uv0 | `float2` |
| uv1 | `float3` **offset = ±halfRight** (only when `m_bOffsetInTexcoord1`; Semantic.Vector) |

**Topology per knot:** 4 verts per solid, BR=0, BL=1, FR=2, FL=3, 2 tris `(BR,BL,FL) (BR,FL,FR)`. A mid-strip knot backs up 2·NS verts, so BR/BL alias the previous FR/FL (`:21-24, 204-222, 247-248`). Each new knot therefore adds 2·NS verts and 2·NS tris.

**`ControlPointsChanged(i0)`** (`:85-122`)
1. **FrameKnots** (`:153-227`), starting from `i0−1` if that knot has geometry:
   - `length = |pos − prevPos|`.
   - Break if `length < 0.005·P2L`.
   - Tangent:
     - **M11:** `vMove/len`.
     - **Non-M11:** `normalize(next.pos − prev.pos)` when a next knot exists. Also break on reversal, `dot(vMove, next − cur) < 0`.
   - `ComputeSurfaceFrameNew(prev.nRight, tangent, ori)`.
   - **M11 only:** also break if `angle(vPrevMove, vMove) > atan(len/size)·2` (degrees).
   - Break knots get `nVert = nTri = 0`.
2. **MakeVertsAndNormals** (`:229-352`), backing up to two knots with geometry:
   - **Segment start:** BR/BL at `prev.pos ± cur.nRight·size(prev.p̃)/2`, alpha from `prev.p̃`. With offset, uv1 = ±halfRight.
   - **M11:** FR/FL at `cur.pos ± cur.nRight·size(cur.p̃)/2`. Done.
   - **Non-M11:**
     - Pass 1 builds a `m_sizes[]` array. The size is clipped so the strip cannot self-intersect: it is limited to the distance to the previous edge endpoint on the inside of the turn. It may grow by at most the move length.
     - Pass 2 places FL/FR at `0.3·Pprev + 0.4·Pcur + 0.3·Pnext` (positions) with half-right blended the same way. It uses the raw half-right when the next knot has no geometry; at the last knot, next = cur.
     - uv1 always stores the *unblended* `halfRightCur`.
3. **UVs:**
   - **Stretch** (`:354-407`): per segment, `u = cumulative length / segment length`; row from `In01(firstKnot.iVert − 1)` using `(int)(r·3331) % atlasV`. The whole segment is rewritten each pass.
   - **Distance** (`:409-447`): `u0 = In01(iVert − 1)` at the segment start; `u1 = u0 + tileRate·len/size(p̃)`. It uses the unclipped size.
4. **Tangents** (`:449-472`): `ComputeST` on the two triangles. BL takes S₁, BR takes S₁+S₂, FL takes S₁+S₂, FR takes S₂. `SetTangent` orthogonalizes them.
5. **Finalize** (non-M11 only): if the last segment after a break has fewer than 6 knots, drop it (`TrimShortStrokeAfterBreak`, `:127-148`).

### 4.3 TubeBrush (`TubeBrush.cs`)
**Serialized parameters, all VERIFY per prefab** (`:31-46`): `m_CapAspect = .8`, `m_PointsInClosedCircle = 8`, `m_EndCaps = true`, `m_HardEdges = false`, `m_uvStyle = Distance`, `m_ShapeModifier = None`, `m_TaperScalar = 1`, `m_PetalDisplacementAmt = .5`, `m_PetalDisplacementExp = 3`, `m_BreakAngleMultiplier = 2`.

**Vertex counts** (`:88-99`)
- Ring: `points+1` (soft edges, a seam duplicate) or `2·points` (hard edges).
- Cap: `points` (all at the tip position).
- Upper bound per knot is 24.

**Layout** (`:760-770`): position; normal; colour = the stroke `Color32` (no pressure opacity, `:786-815`); tangent = stroke forward `fwd` (w = 1) for rings, the circular tangent for caps; uv0 float2, or float3 with z = radius when `m_TubeStoreRadiusInTexcoord0Z`. Cap tips get z = 0.

**FrameKnots** (`:147-199`), using `smoothedPos`:
- Break if `len < 0.005·P2L`.
- Else `qFrame = ComputeMinimalRotationFrame(tangent, prev.Frame, ori)`.
- Break if `Quaternion.Angle(prev.qFrame, cur.qFrame) > atan(len/size(p̃))·Rad2Deg·m_BreakAngleMultiplier`. This check is skipped in preview.
- `right = q·x`, `up = q·y`.

**MakeGeometry** (`:203-383`), with `fwd = q·z`:
- **Segment start:**
  - `u0 = In01(iVert − 1)`; row `(int)(u0·3331) % atlasV`.
  - Start cap: tip at `prev.smoothedPos − fwd·r_prev·capAspect`, with `uRate = −tileRate/(2π r_prev)`.
  - Back ring at `prev.smoothedPos` with radius `size(prev.p̃)/2`.
- **Otherwise:** share the previous front ring (`iVert −= ringVerts`) and read `u0, v0, v1` back from it.
- **Front ring** at `cur.smoothedPos`, radius `size(cur.p̃)/2`, `u1 = u0 + len·tileRate/(2π r)`.
- **End cap** if this knot is the last or the next knot has no geometry.
- **Soft ring:** `θ = 2π·i/points` (the last vertex reuses θ = 0); `off = −cosθ·up − sinθ·rt`; `pos = c + r·off`; `n = off`; `uv = (u, lerp(v0, v1, i/points))` (`:696-713`).
- **Hard ring:** 2 verts per point with half-angle face normals (`:717-758`).
- **Triangles, soft:**
  - Start cap `(cap+i, BC+i, BC+i+1)`.
  - Body `(BC+i, FC+i, BC+i+1)` and `(BC+i+1, FC+i, FC+i+1)`.
  - End cap `(cap+i, FC+i+1, FC+i)`.
  - Hard edges use the `j = 2i+1` pattern (`:319-378`).

**Stretch UV** (`:388-440`): `u = knotIndexInSegment / knotsInSegment`, applied to *all* of that knot's verts, shared ring included.

**Shape modifiers** (`:534-645`), rewritten for the whole segment on every pass:
- `pos = offset + cur.smoothedPos + r_cur·dir·curve`, where `dir` is the stored per-vertex radial direction (`m_Displacements`). Cap verts are skipped.
- Curves, with `t` = normalized cumulative length:

| Modifier | curve | Notes |
|---|---|---|
| Sin | `|sin(πt)|` | |
| Comet | `sin(1.5t + 1.55)` | |
| Taper | `m_TaperScalar·(1−t)` | |
| Petal | `|sin(πt)|` | plus `offset = normal·t^exp·amt·P2L·baseSize·p̃` |
| DoubleSidedTaper | `LoftedProfile` (`:442-530`) | 5-knot head/tail ramps, interpolated by partial progress toward the next knot, attenuated below 10 knots |

- **Quirk to replicate:** each knot's vertex range includes the *shared back ring*, so knot *k* overwrites ring *k−1* with its own centre and curve. Final rings are shifted one knot forward, and the last two rings coincide.

### 4.4 SprayBrush and MidpointPlusLifetimeSprayBrush
- **Spray** (`SprayBrush.cs`): double-sided per `m_RenderBackfaces`, no smoothing.
  - **FrameKnots** (`:144-172`): if `len ≥ interval`, `nQuads = min(floor(len/interval), allowed)`, where `allowed = min(500, (0xffff − usedVerts)/(4·NS))`. The frame comes from `ComputeSurfaceFrameNew(0, dir, ori)`.
  - **Quad i** (`:191-232`), using salt `s`:
    - centre = `prev.pos + i·interval·dir`.
    - Rotate `right` and `facing` about `nSurface` by `InRange(s+1, ±rotVar)` degrees.
    - `size = PressuredRandomSize(p̃, s+0)`.
    - centre `+= size·posVar·InUnitSphere(s+2)` (consumes salts s+2..s+4).
    - Corners `±facing·size·ratio.x/2 ± right·size·ratio.y/2`.
    - Alpha = `InRange(s+5, 0, 1)` if `m_RandomizeAlpha`.
  - **UVs** (`:238-271`): 2×2 atlas cell from `InIntRange(s+6, 0, 4)` when `atlasV > 1`; else the unit quad.
  - **Tangent** = FL−BL (`:273-290`).
- **MidpointPlusLifetime** (`MidpointPlusLifetimeSprayBrush.cs`):
  - Same algorithm, single-sided.
  - Salt `10·(knot·5 + i)`, with no modulo.
  - **uv1 = float4(corner − centre, birth time)** (`:159-182`). The shader animates growth and decay.

### 4.5 GeniusParticlesBrush (`GeniusParticlesBrush.cs`)
**Layout** (`:109-122`)

| Attribute | Content |
|---|---|
| position | CPU corner of a randomly rotated quad |
| **normal** | **particle centre (Semantic.Position)** |
| uv0 | float4 `(u, v, roll rad, birth time)` |
| uv1 | float3 knot-interpolated origin |
| colour | |
| tangents | none |
| vertex IDs | required |

The shader re-billboards from centre plus `SV_VertexID % 4` (`Particles.cginc:24-64, 84-100`).

**Geometry**
- Particles are evenly spaced by **arc length** along the raw knot polyline.
- `TotalParticlesAtKnot(k) = floor(L_k/interval) + 1`, and knot *k* owns the difference. The last knot gets +1 "hanging" particle at the pointer (`:184-234, 280-284`).
- **Per particle** (`:336-403`), with salt `s`:
  - `size = PressuredRandomSize(p̃, s)`.
  - centre = `pos + OnUnitSphere(s+2)·size·(ParticleSpeed / BrushSizeRange.x)`.
  - Quad basis from `Rotation(s+4)`; corners `±up·size/2 ± right·size/2`.
  - Roll = `InRange(s+7, ±InitialRotationRange/2)` in degrees, converted to radians.
  - Atlas cell from `InIntRange(s+8, 0, 4)`.
  - Alpha = `In01(s+1)` if `m_RandomizeAlpha`, else pressured.
- **Finalize** (`:286-314`): remove the hanging particle. If the result is a single particle, regenerate it at `knot0` with pressure ≥ 0.8.
- **Preview:** decays knots over time instead of rebuilding (`:124-152`).

### 4.6 HullBrush and ConcaveHullBrush
- **Hull** (`HullBrush.cs`): the whole stroke is **one convex hull, recomputed from scratch** on every pass (`:299-400`) with MIConvexHull. Tolerance is `1e-6 m·10·P2L`. Geometry is attached to knot 1.
  - **Knot → points** (`:213-297`):
    - **Point:** the knot position.
    - **Tetrahedron:** ±`baseSize/√3`.
    - **DirectedSphere:** a tip point plus 2 rings × 4 points at 45° steps around the motion direction, with radius `size(raw p)/2`.
  - **Output:**
    - Faceted (per-face verts, face normal), or smooth (shared verts, angle-weighted normals) (`:435-485`).
    - uv0 = `(0, 0, m_BaseSize_PS)`; no tangents.
  - **Optimizations:**
    - Optional interior tracking.
    - Optional simplification "at end" or "interactive", which abuses the hull tolerance and is non-manifold and nondeterministic per the comment at `:96-99`.
  - **Parameters VERIFY:** `m_Faceted`, `m_KnotConversion`, `m_TrackInterior`, `m_Simplification_PS`, `m_SimplifyMode`.
- **ConcaveHull** (`ConcaveHullBrush.cs`): per knot, the convex hull of the last `m_KnotsInHull` knots' point sets (`:266-306`).
  - Conversions: Rapidograph / QuillPen / Tetra / Octa / Cube.
  - Smooth mode emits **both windings** (`:382-383`).
  - Initial knot pressure is forced to 0 (`:121-129`).

### 4.7 Other classes

| Class | Brushes | Notes / port decision |
|---|---|---|
| `SliceBrush` | X Slice | A cross-section quad per knot with uv0.w = metres along the stroke. **Drop.** |
| `ThickGeometryBrush` | X ThickGeometry (`Experimental/ThickDistance`, `ThickStretch`) | Diamond cross-section, 12 verts per solid. **Drop.** |
| `SquareBrush` | X SquarePaper | **Drop.** |
| `TetraBrush` | X | **Drop.** |
| `PrintableBrush` | (no prefab seen) | **Drop.** |
| `Square3DPrintBrush` | experimental "3D Printing" | **Drop.** |
| `BubbleWandBrush` | X | Uses `Time.time` in UVs, so nondeterministic. **Drop.** |
| `ParentBrush` → Plait, CandyCane, HolidayTree, Snowflake | X | Child brushes, not batchable; `FinalizeBatchedBrush` throws (`ParentBrush.cs:239, 434-436`). **Drop.** |
| Blocks / Pbr / Environment | — | Vertex-layout providers for imported models and export only. Not strokes. |

### 4.8 How each class's mesh grows while drawing

| Class | Per-frame regeneration | Upload |
|---|---|---|
| QuadStrip | Leading quad plus up to 3 trailing quads; Stretch UV rewrites the whole segment, lazily | Whole 6000-vert arrays every frame (`QuadStripBrush.cs:644-653`) |
| FlatGeometry | From knot i0−2; Stretch UV rewrites the whole segment | Whole pool copied to Mesh |
| Tube | From knot i0−1; shape modifiers and Stretch UV rewrite the whole segment | Whole pool |
| Spray / particles | Last knot only (append-like) | Whole pool |
| Hull | Everything (full hull) | Whole pool |

---

## 5. Batching in Tilt Brush (`Assets/Scripts/Batching/*`)
- **Hierarchy:** `BatchManager` per canvas (main, selection, …) → `BatchPool` per **brush GUID** → `List<Batch>`. Each Batch is a GameObject with one Unity `Mesh`, a 16-bit index buffer and its own material instance carrying `_BatchID` for GPU picking (`BatchManager.cs:76-125`, `Batch.cs:53-81`).
- **Limits:** `MAX_VERTS_SOFT = 15999`, `HARD = 0xfffe`. An empty batch accepts anything up to the hard limit (`Batch.cs:25-26, 192-194`).
- **Adding a finished stroke:**
  - `FinalizeBatchedBrush` → `CreateSubset` appends the stroke's verts and indices (rebased) to the **last** batch of the pool if it fits, otherwise to a new batch (`BatchManager.cs:108-166`, `Batch.cs:318-409`).
  - A `BatchSubset` holds `{startVert, vertLength, iTriIndex, nTriIndex, bounds, active, triangleBackup}` (`BatchSubset.cs:18-38`).
  - The mesh is updated in `LateUpdate` or `OnWillRenderObject` with a full `CopyToMesh` when vertices are dirty, or just `SetTriangles` when only topology is dirty (`Batch.cs:256-299`).
- **Undo / erase / delete selection: `DisableSubset`** backs up the subset's indices and **zeroes them** (degenerate triangles). `EnableSubset` restores them. Only the topology is re-uploaded (`Batch.cs:477-519`).
  - Callers: `BrushStrokeCommand.cs:49-87`, `DeleteStrokeCommand.cs:45-74`, `DeleteSelectionCommand.cs:50-86`.
- **Destroy:** happens when a command is disposed, e.g. the redo stack is cleared (`BrushStrokeCommand.OnDispose → Stroke.DestroyStroke → Uncreate`).
  - `RemoveSubset` disables the subset and, **only if it is the last subset**, truncates vertex and index arrays back to the previous subset.
  - Otherwise the hole stays: there is no compaction ("swiss-cheese", `Stroke.cs:199-201`).
  - Empty non-last batches are destroyed by `TrimBatches` (`Batch.cs:438-475`, `BatchPool.cs:43-57`).
- **Selection:** `SetParentKeepWorldPosition` copies the subset into the selection canvas's BatchManager.
  - Transforms are applied semantic-aware via `GeometryPool.ApplyTransform` (`GeometryPool.cs:1040-1131`):
    - positions as points;
    - normals and tangents by rotation;
    - `Vector` uv as vectors;
    - `XyIsUvZIsDistance` z scaled.
  - The old subset is removed, and the CPs are left-transformed with `m_BrushScale *= scale` (`Stroke.cs:273-285, 328-370`; `SelectionManager.cs:516, 539`). **No regeneration.**
- **Memory:** after 60 idle frames a batch drops its CPU copy and reloads it from the Mesh on demand (`BatchPool.cs:67-91`, `GeometryPool.cs:519-600`).
- **Memory warning** at `PlatformConfig.MemoryWarningVertCount` total verts (`SketchMemoryScript.cs:167-196`). The value lives in a platform asset (VERIFY).

---

## 6. Swift / visionOS port design (CompositorServices + Metal)

### 6.1 Module split
| Module | Imports | Contents |
|---|---|---|
| `TiltGeometry` | Swift, `simd`, Foundation (`UUID`) only. **No Metal, no RealityKit.** Unit-testable on macOS. | Data model, Unity-math shim, `StatelessRng`, brush catalog, builders, mesh SoA, vertex packing, simplifier, batch *allocator logic* (CPU-only bookkeeping) |
| `TiltRender` | Metal, CompositorServices (optionally Satin for scaffolding) | `MTLBuffer` arenas, per-frame snapshots, encoders, pipelines (shader agent) |
| `TiltApp` | SwiftUI, ARKit | Input, sketch store, UI |

### 6.2 Core types (`TiltGeometry`)
```swift
public enum TBUnits { public static let metersToUnits: Float = 10, unitsToMeters: Float = 0.1 }

/// Mirrors PointerManager.ControlPoint (36 bytes in file). Canvas space, Unity left-handed axes.
public struct ControlPoint: Hashable, Sendable {
  public var position: SIMD3<Float>
  public var orientation: simd_quatf      // stored xyzw; never re-handed in this layer
  public var pressure: Float               // default 1 if absent
  public var timestampMs: UInt32
}

/// Mirrors TrTransform as used by brushes: translation + rotation + uniform scale (pointer→local).
public struct Pose: Sendable { public var t: SIMD3<Float>; public var r: simd_quatf; public var s: Float }

public struct StrokeRecord: Sendable {              // StrokeData
  public var brushGuid: UUID
  public var color: SIMD4<Float>                   // Unity Color as stored
  public var brushSize: Float                       // pointer units
  public var brushScale: Float                      // pointer→canvas
  public var seed: Int32                            // file or legacy backfill (§3.9)
  public var flags: UInt32                          // IsGroupContinue = 1<<1
  public var groupID: UInt32?
  public var controlPoints: [ControlPoint]
  public var dropMask: [Bool]? = nil                // simplifier (nil = keep all)
}

public enum UVStyle: Sendable { case distance, stretch }
public enum GeometryConfig: Sendable, Codable {
  case quadStrip(QuadStripUV)                       // .stretch(storeWidthInZ: Bool) | .distance | .unitized
  case flat(uv: UVStyle, offsetInTexcoord1: Bool)
  case tube(TubeConfig)                             // points, endCaps, hardEdges, capAspect, uv, modifier, taper, petal…, breakAngleMultiplier
  case spray, lifetimeSpray, geniusParticles
  case hull(HullConfig), concaveHull(ConcaveHullConfig)
  case unsupported(className: String)
}

public struct BrushDescriptor: Sendable, Codable {  // generated from .asset + prefab YAML at build time
  public let guid: UUID, durableName: String, assetName: String
  public let geometry: GeometryConfig
  public let materialKey: String                    // consumed by TiltRender/shader layer
  public let sizeRange: ClosedRange<Float>, pressureSizeMin: Float, previewPressureSizeMin: Float
  public let opacity: Float, pressureOpacityRange: SIMD2<Float>
  public let textureAtlasV: Int, tileRate: Float
  public let sizeVariance, particleSpeed, particleRate, particleInitialRotationRange: Float
  public let randomizeAlpha: Bool
  public let sprayRateMultiplier, rotationVariance, positionVariance: Float, sizeRatio: SIMD2<Float>
  public let m11Compatibility: Bool, solidMinLengthMeters_PS: Float, tubeStoreRadiusInTexcoord0Z: Bool
  public let renderBackfaces: Bool, backIsInvisible: Bool, backfaceHueShift: Float, boundsPadding: Float
  public let playBackAtStrokeGranularity: Bool, blendMode: UInt8, emissiveFactor: Float
  public let supportsSimplification: Bool, simplify: SimplifySettings
  public let supersedes: UUID?, looksIdentical: Bool, audioReactive: Bool, nondeterministic: Bool
  public let brushSizeRangeX: Float                 // particles: ParticleSpeed / sizeRange.x
}

public final class BrushCatalog: Sendable {
  public func descriptor(for guid: UUID) -> BrushDescriptor?
  public func resolveForLoad(_ guid: UUID) -> UUID   // follow supersededBy while looksIdentical
  public func resolveForSave(_ guid: UUID) -> UUID   // follow supersedes while looksIdentical
}
```

### 6.3 Exactness kit
- `UnityMath`:
  - `normalized(_:)` with 1e-5 cutoff; `angleDeg(_:_:)`; `quatAngleDeg`; `lookRotation(_:_:)`; `fromToRotation`; `slerp` (clamped); `vectorSlerp`; `angleAxis`; clamped `lerp` and `inverseLerp`; `mul(q, v)`.
  - All implemented in **Float**, with transcendental functions in Double then cast.
  - Unity-native functions are re-derived; golden tests compare them against values dumped from Unity (§6.12).
- `StatelessRng`: bit-exact port (`lowbias32`, float conversion, all helpers with the same salt offsets).
- `LegacySeed.backfill(index:guid:color:size:)`: .NET/Unity hash emulation (**VERIFY**).
- `ComputeSurfaceFrameNew`, `ComputeMinimalRotationFrame` (including the `dot < .01` quirk), `ComputeST`, `ComputeTangentSpaceForQuads`, `HashFloat01`.

### 6.4 Builder protocol
The design keeps C#-shaped SoA storage, so algorithms port line by line; packing to interleaved structs happens once at upload.
```swift
public struct VertexLayout: Sendable { var uv0Size, uv1Size: Int; var normals, colors, tangents: Bool; var family: VertexFamily }
public struct StrokeMesh: Sendable {                 // ≈ GeometryPool
  public var positions: [SIMD3<Float>] = [], normals: [SIMD3<Float>] = []
  public var colors: [SIMD4<UInt8>] = [], tangents: [SIMD4<Float>] = []
  public var uv0: [SIMD4<Float>] = [], uv1: [SIMD4<Float>] = []   // unused lanes = 0
  public var indices: [UInt32] = []
  public var layout: VertexLayout
}

public enum BuildMode: Sendable { case interactive, loading, preview }

public protocol StrokeBuilder: AnyObject {           // one per live/regenerating stroke; not Sendable
  init(descriptor: BrushDescriptor, color: SIMD4<Float>, baseSize_PS: Float,
       start: Pose, seed: Int32, mode: BuildMode)
  /// BaseBrushScript.UpdatePosition_LS (includes IsOutOfVerts guard). Returns "keep".
  func updatePosition(_ pose: Pose, pressure: Float, sketchTimeMs: UInt32) -> Bool
  /// ApplyChangesToVisuals: runs ControlPointsChanged. Returns first dirty vertex (nil = none).
  func applyChanges() -> Int?
  var mesh: StrokeMesh { get }                      // live view (QuadStrip: up to GetNumUsedVerts)
  var isOutOfVerts: Bool { get }
  var shouldCurrentLineEnd: Bool { get }            // 9000 verts / 1000 quads / hull limits
  var shouldDiscard: Bool { get }
  func finalizeForBatch() -> StrokeMesh             // trim-after-break, particle hang removal, QuadStrip weld, hull simplify
}
// Implementations: QuadStripStretchUVBuilder, QuadStripDistanceUVBuilder, QuadStripUnitizedBuilder,
// FlatGeometryBuilder, TubeBuilder, SprayBuilder (lifetime variant flag), GeniusParticlesBuilder,
// HullBuilder (+ Quickhull), ConcaveHullBuilder. Factory: makeBuilder(for:...) switches on GeometryConfig.

/// Load-time regeneration — mirrors PointerScript.RecreateLineFromMemory exactly.
public func regenerate(_ s: StrokeRecord, catalog: BrushCatalog) -> StrokeMesh? {
  guard let d = catalog.descriptor(for: catalog.resolveForLoad(s.brushGuid)), let cp0 = s.controlPoints.first else { return nil }
  let b = makeBuilder(for: d, color: s.color, baseSize_PS: s.brushSize,
                      start: Pose(t: cp0.position, r: cp0.orientation, s: s.brushScale), seed: s.seed, mode: .loading)
  for (i, cp) in s.controlPoints.enumerated() where !(s.dropMask?[i] ?? false) {   // cp0 is fed again, like TB
    _ = b.updatePosition(Pose(t: cp.position, r: cp.orientation, s: s.brushScale), pressure: cp.pressure, sketchTimeMs: 0)
  }
  _ = b.applyChanges()
  return b.shouldDiscard ? nil : b.finalizeForBatch()
}
```

### 6.5 Interleaved vertex structs (one per family)
All fields are packed with 4-byte alignment, so the same struct works with `MTLVertexDescriptor` / `[[stage_in]]` and with programmable vertex pulling (`device const T*`). In Swift use `@frozen` structs of `Float` fields (`SIMD3<Float>` has a 16-byte stride and would break packing). Assert `MemoryLayout<T>.stride` and `.offset(of:)` in unit tests. Mirror them in MSL with `static_assert(sizeof(...))` (**VERIFY** MSL `static_assert`/`offsetof` support).

```swift
@frozen public struct PF3 { public var x, y, z: Float }        // MSL packed_float3
@frozen public struct PF4 { public var x, y, z, w: Float }     // MSL packed_float4
```

```metal
// Family A — QuadStrip (welded or not), FlatGeometry (no offset), Tube, Spray. stride 56
struct TBStrokeVertex {
  packed_float3 position;   //  0  canvas units, Unity LH axes
  packed_float3 normal;     // 12
  packed_float4 tangent;    // 24  xyz + w handedness (±1; back copies −1)
  packed_float3 uv0;        // 40  xy = uv; z = tube radius (m_TubeStoreRadiusInTexcoord0Z) | Hypercolor width | 0
  uchar4        color;      // 52  RGBA8 (alpha = opacity / DistanceUV fade / random)
};
// Family B — FlatGeometry with m_bOffsetInTexcoord1 (Pinched Flat/Marker, Electricity). stride 68
struct TBStrokeOffsetVertex {
  TBStrokeVertex base;      //  0
  packed_float3  offset;    // 56  uv1 = ±halfRight (vector; scales with transforms)
};
// Family C — MidpointPlusLifetimeSpray (HyperGrid, DanceFloor, WaveformParticles). stride 72
struct TBLifetimeQuadVertex {
  TBStrokeVertex base;      //  0  (uv0.z = 0)
  packed_float4  uv1;       // 56  xyz = corner − centre (vector), w = birth time (s since level load)
};
// Family D — GeniusParticles. stride 60
struct TBParticleVertex {
  packed_float3 position;   //  0  CPU corner (Unity POSITION)
  packed_float3 center;     // 12  quad centre incl. random offset (Unity NORMAL, a *position*)
  packed_float3 origin;     // 24  knot-interpolated spawn point (Unity TEXCOORD1, a *position*)
  packed_float4 uv0;        // 36  u, v, roll (rad), birth time (negative = preview)
  uchar4        color;      // 52
  uint          corner;     // 56  0..3 in build order (BR,BL,FR,FL) == Unity SV_VertexID % 4
};
// Family E — HullBrush / ConcaveHullBrush. stride 40
struct TBHullVertex {
  packed_float3 position;   //  0
  packed_float3 normal;     // 12
  packed_float3 uv0;        // 24  (0, 0, m_BaseSize_PS) — zero for ConcaveHull
  uchar4        color;      // 36
};
```
- **Explicit `corner`:** in Metal, `[[vertex_id]]` with a non-zero `baseVertex` and batch-global indices is not a reliable "within-particle" index (**VERIFY**), so the corner is stored explicitly.
- **Optional compact variant later:** half-precision normal and tangent bring Family A down to 44 bytes (about 20% less memory). Validate it visually first.

### 6.6 Coordinate conversion (render-time only)
- Geometry, control points and quaternions stay in Unity left-handed decimetres. `TiltGeometry` never converts.
- The world/model matrix is `M = canvasPose_RH · S(0.1) · diag(1, 1, −1)` (z flip).
  - Because `det(M) < 0`:
    - flip front-face winding (`setFrontFacing(.counterClockwise)`; confirm the sign with a test triangle, **VERIFY**);
    - use the inverse-transpose for normals;
    - negate `tangent.w` in the shader.
  - Most brushes are cull-off. Single-sided cases (Disco, LightWire, the Toon passes, hulls) catch winding mistakes.
- Particle billboarding and the `offset` / `uv1` vectors transform as vectors through M.
- The selection "move" uses the same semantics table as `GeometryPool.ApplyTransform`, or a per-canvas transform until the selection is baked.

### 6.7 GPU storage: batches, subsets, removal
```swift
final class GPUBatch {                         // TiltRender; one of many per (canvas, brush GUID)
  let family: VertexFamily
  let vertexBuffer: MTLBuffer                  // .storageModeShared, capacity e.g. 256K verts (tune, VERIFY)
  let indexBuffer: MTLBuffer                   // UInt32, batch-global indices
  var vertexCount = 0, indexCount = 0          // published tail
  var subsets: [SubsetRecord]                  // sorted by vertexStart
  var runs: [Range<UInt32>]                    // coalesced index ranges of ACTIVE subsets
  var deadVertices = 0
}
struct SubsetRecord { let stroke: StrokeID; let verts: Range<Int>; let indices: Range<Int>; var active: Bool; let bounds: AABB }
struct BatchDraw { let vb, ib: MTLBuffer; let runs: [Range<UInt32>]; let material: MaterialKey; let bounds: AABB }
struct FrameSnapshot { let epoch: UInt64; let draws: [BatchDraw]; let live: [LiveStrokeDraw] }
```
- **Append** (finished stroke):
  - Pack the `StrokeMesh` into family structs and `memcpy` into the batch tail. Indices are rebased by `vertexCount`.
  - The tail region is never referenced by an in-flight frame, so the write is safe immediately. Publish via the next snapshot.
  - Start a new batch when capacity is exceeded.
  - Keep **file order** within a pool, as Tilt Brush does.
- **Undo, erase, hide-for-selection** (`DisableSubset`): flip `active` and rebuild `runs`. **No GPU write.** Redo is the reverse.
- **Destroy:** mark the subset dead. Tail truncation and region reuse are **deferred until `completedEpoch ≥ epoch + 3`**: a command-buffer completion handler advances `completedEpoch`, and a semaphore limits frames in flight to 3. This is the "triple-buffering" guarantee without triplicating buffers.
- **Compaction:**
  - Trigger when `deadVertices > 30%` of a batch (tune).
  - A background task allocates fresh buffers, copies the active ranges contiguously and rebases indices. The swap happens at a frame boundary, and the old buffers are released after 3 epochs.
  - Bounded cost: about 14 MB memcpy per 256K-vertex batch.
- **Culling:** per-batch AABB (union of subsets, padded by `m_BoundsPadding·2·10`), tested against both eyes' frusta.
- **Draws:** one `drawIndexedPrimitives` per run per batch. That is typically 1–3 runs, about 30–60 draws for a 3M-vertex sketch, versus Tilt Brush's ~190 batches of 16K.
- **Selection:** copy subsets into the selection canvas's pools, applying transforms by semantic (§5), and deactivate the originals; or render the selection canvas with its own model matrix and bake on deselect.

### 6.8 Live stroke streaming
- **Builders:** each active pointer (symmetry allows up to 4) has a `StrokeBuilder` on the render-loop thread.
- **Each frame:**
  1. Sample the predicted pointer pose.
  2. `updatePosition` (and record the CP via the keeper rule).
  3. `applyChanges()`.
  4. Pack the **whole** live mesh (≤ 9000 verts × 56 B ≈ 0.5 MB, or 6000 for QuadStrip) into `liveRing[frameIndex % 3]`.
- A full copy is simpler than tracking dirty ranges across 3 ring buffers, and costs well under 0.1 ms. Ring buffers are sized for the hard limit (65,534 verts) per family.
- **On finalize:**
  - `finalizeForBatch()` → append to the batch.
  - Hand the `StrokeRecord` (CPs, seed, brush size, scale, colour) to `SketchStore`.
- **Hover preview stroke** (decaying tail, `PointerScript.cs:342-398`): same path with `mode: .preview`.

### 6.9 Threading
- **Render thread** (CompositorServices frame loop):
  - Owns live builders, the batch allocator's publish step and encoding. Builders are non-`Sendable` and confined to that thread.
  - Snapshots are immutable value types, so encoding needs no locks.
- **`SketchStore` actor:** authoritative stroke list, undo/redo commands, save and load.
- **Load / recolor / rebrush:**
  - `withTaskGroup` over stroke chunks (~256 strokes per task). Each task returns packed bytes per stroke. Strokes are independent: each has its own seed, and salts are stroke-local.
  - A single consumer appends to batches **in file order**, through a `Mutex`-guarded queue drained on the render thread with a per-frame budget, for progressive display.
  - Hull strokes, with O(n log n) Quickhull, go into their own tasks.
- **Swift 6 strict concurrency:** `TiltGeometry` value types are `Sendable`; builders are per-task.

### 6.10 Performance budget (estimates, **VERIFY with Instruments**)
- **Memory:** about 56 B per vertex plus about 1.5 UInt32 indices per vertex, so roughly 62 B/vertex. 1M verts ≈ 62 MB; 5M ≈ 310 MB.
  - Shared storage on Apple-silicon unified memory means **no separate CPU copy**. Tilt Brush keeps one and evicts it after 60 frames; we don't need to.
  - Large sketches may need the increased-memory-limit entitlement (**VERIFY** visionOS limits).
- **CPU:**
  - Live stroke < 0.3 ms per frame.
  - Load target ≥ 5M verts/s per P-core for QuadStrip, Flat and Tube, so a 2M-vertex sketch takes ~0.1–0.2 s on 4 cores. Hull strokes are dominated by hull time.
- **GPU:**
  - 90 Hz stereo with layered rendering and vertex amplification (**VERIFY** CompositorServices layered layout plus `setVertexAmplificationCount`).
  - Vertex cost is minor up to ~3–5M verts. **Additive overdraw** (particles, Light, Smoke) and per-pixel noise in shaders dominate; that is the shader agent's area.
  - For extreme sketches, reuse Tilt Brush's own LOD: run the RDP simplifier with a level chosen from the "tilt meter" weights (`QualityControls.cs:384-411`; `BaseBrushScript.GetStrokeCost` `:83-87`), plus distance-based batch culling.

### 6.11 Optional RealityKit path (viewer only)
- One `LowLevelMesh` per GPUBatch.
- Its vertex layout is the family struct as a single interleaved buffer with attribute offsets: semantics position, normal, tangent, uv0, color, uv1.
- `LowLevelMesh.Part` ranges correspond to `runs`.
- Updates go through `withUnsafeMutableBytes(bufferIndex:)` or the GPU-side `replace(bufferIndex:using:)` (**VERIFY** API names on visionOS 26).
- Materials are limited to ShaderGraph (no CustomMaterial on visionOS, **VERIFY**), so audio-reactive and particle shaders would not be faithful. This path is a fallback only.

### 6.12 Testing strategy (the main acceptance gate)
1. **Golden meshes.**
   - A Unity editor script in an Open Brush or Tilt Brush checkout loads a corpus of `.tilt` files and, per stroke, dumps:
     - the resolved descriptor;
     - the knot count;
     - `StrokeMesh` arrays (positions, normals, uv0, uv1, colours, tangents, indices) from `FinalizeBatchedBrush` via `RecreateLineFromMemory`.
   - Use `SketchMemoryScript.SanityCheckGeometryGeneration` (`:901-982`) as a template.
   - Swift tests on macOS compare: exact vertex and index counts and topology; positions within 1e-4 units; UVs within 1e-4 (QuadStripStretch flagged).
2. **Unit tests** for `UnityMath` against Unity-dumped samples, especially `LookRotation`, `FromToRotation`, `Slerp` and `Angle` at degenerate inputs.
3. **Seed and RNG** bit-exact tests; legacy seed backfill tests against Unity-computed values.
4. **Corpus:** one stroke per brush × {straight, tight curl, reversal, pressure ramp, scaled canvas (`brushScale ≠ 1`), mirrored}, plus a few large real sketches.

---

## 7. Port tiers

| Tier | Classes | Shipping brushes covered | Notes |
|---|---|---|---|
| **0 — infrastructure** | ControlPoint/StrokeRecord, catalog (with LooksIdentical upgrade + compat GUIDs), UnityMath, StatelessRng, legacy seed, GPU batches | — | Blocks everything |
| **1 — MVP** | **QuadStripBrush** (StretchUV, DistanceUV, width variant, weld, NS=2 for FlatDeprecated), **TubeBrush** generic (soft edges, caps, Distance UV, radius in uv0.z), **FlatGeometryBrush M11 path** with offset | 23 + 7 + 3 = **33 / 52 (63%)**, including all of the most-used brushes: Ink, Flat, Marker, Paper, Light, Highlighter, OilPaint, Wire, Toon, Hypercolor | If §1.2 shows `486c68`/`9a80aa` are FlatGeometry, swap QuadStrip for **FlatGeometry non-M11** (both UV styles + trim) as the MVP core |
| **1b — cheap adds** | SprayBrush + MidpointPlusLifetime (same code) | +5 → 38 (73%) | Simple; needs exact salts |
| **2** | GeniusParticles; Tube shape modifiers (Comet, Petal, Lofted, Spikes) and hard edges | +10 → 48 (92%) | Particles depend on shader billboarding (shader agent); modifiers need the ring-overwrite quirk |
| **3 — hard** | HullBrush (+ Swift Quickhull, faceted/smooth, interior tracking, simplification), QuadStripUnitized, FlatGeometry non-M11 (TaperedMarker_Flat, X *Geometry), ConcaveHull | +4 → 52 (100%) + compat/experimental | Hull exactness depends on MIConvexHull behaviour with coplanar points and simplification; the triangulation can differ while the hull surface stays the same |
| **Drop** | ParentBrush family, Slice, Thick, Square, Tetra, Printable, Square3DPrint, BubbleWand; Blocks/Pbr/Environment fake brushes (model import path) | 0 shipping | Map unknown GUIDs to a fallback brush and log |

---

## 8. Risks and VERIFY list (ordered)

1. **Class mapping for the two big prefab groups** (§1.3). This decides the MVP core. Resolve with the full clone *before* coding.
2. **Prefab parameters unknown in the sparse clone:** Tube params (points, caps, hard edges, modifier, break multiplier), Hull and ConcaveHull params, Flat `m_uvStyle`. Generate the catalog from the full clone's YAML.
3. **Bit-level determinism.** Unity native math, float rounding and discrete thresholds can flip keep/break decisions. Vertex-index salts then shift every later texture or scatter choice in that stroke. Mitigate with golden tests.
4. **Legacy seed backfill** relies on Mono 2018 `Guid`, `Color` and `float` `GetHashCode` semantics (**VERIFY**). Only files saved before the Seed extension are affected.
5. **QuadStrip complexity:** stateful smoothing, fusing, shrink, stale `m_QuadLengths`, `GetNumUsedVerts` trimming, and weld based on exact-equality checks. It is the largest piece of MVP logic and must be ported line by line.
6. **Hull brushes:** a Quickhull port has to match MIConvexHull's degeneracy handling and tolerance. "Simplify" modes are explicitly nondeterministic. Per-pass full recompute is O(n²) while drawing.
7. **Handedness and winding conversion** (§6.6). It is easy to get wrong for single-sided brushes and tangent-space normal maps.
8. **Particles:** shader re-billboarding (vertex-ID corner) and birth-time animation. Store the corner explicitly; birth times are "now" at load.
9. **Input fidelity on visionOS** (interaction agent):
   - Hands have no analog pressure; spatial accessories (PS VR2 Sense trigger, Logitech Muse tip) may provide it on visionOS 26 (**VERIFY**).
   - The pointer frame must emulate Tilt Brush's controller tip, including the 25° angle, or flat brushes will face oddly.
   - The hand-tracking update rate affects keeper overshoot (**VERIFY** rate and prediction APIs).
10. **Perf on very large sketches:** additive overdraw and thermal limits. Plan RDP-based LOD.
11. **Experimental and Open Brush GUIDs** not catalogued: about 55 X descriptors plus Open Brush additions. Use a fallback and log.
12. **Units:** BrushSizeRange values are pointer units of 10 cm (e.g. Flat max 3 = 30 cm). Keep `TBUnits` everywhere, convert only at render, and never mix in RealityKit meters inside `TiltGeometry`.
