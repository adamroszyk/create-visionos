# 02 — Shaders, materials and rendering (Tilt Brush to visionOS 26)

Scope: brush shaders, materials, global rendering (lighting, fog, sky, HDR and bloom, MSAA, color space, render order), audio-reactive inputs, selection rendering, and how all of it maps onto **CompositorServices + Metal** (primary, per the user's decision) and **RealityKit** (secondary, a shared-space viewer only).

`SRC` = `scratchpad/tb-src` (googlevr/tilt-brush @ `c5fb867`, 2021-01-04). All `path:line` citations are relative to SRC unless they are marked as GitHub.

---

## 0. Executive summary

- **Renderer:** CompositorServices + Metal for immersive painting (full, mixed and progressive immersion). It is the only path that renders **100 %** of the brush set faithfully: all 70 shipping brush descriptors and all 81 in the tree, including bloom, multi-pass and vertex-animated brushes. RealityKit is optional, for a shared-space volume viewer. There it renders about **59 %** of shipping descriptors well, about **37 %** approximately (no bloom, simplified animation) and about **4 %** poorly. Thumbnails do not need RealityKit; the Metal renderer can draw them offscreen.
- **The shader set is smaller than it looks.** There are 53 brush shaders and 81 descriptors, but 35 of the 70 shipping descriptors use one of 7 shared shaders (Standard×2 = 16, Diffuse×2 = 7, DiffuseOpaque×2 = 6, Unlit = 6).
- **Blending is easy:** 0 brushes use classic `SrcAlpha OneMinusSrcAlpha`. Every transparent brush is additive: `One One` or `SrcAlpha One`. The only exceptions are Blocks Glass and Gem with `One SrcAlpha`, which is effectively additive too (VERIFY). Transparent draws therefore **need no sorting**.
- **Bloom is essential:** 16 of 70 shipping brushes (23 %) emit HDR values far above 1.0 (up to about 180× from `bloomColor`, and 800× for Stars) and rely on Sonic Ether bloom plus a hard clip for their look. Bloom is a must-have post pass in Metal. It is feasible at 90–100 Hz on M2 when done per eye at reduced resolution in foveated (physical) space.
- **Biggest risks:**
  1. Bloom combined with foveation (rasterization-rate maps) and mixed-immersion compositing (premultiplied P3 alpha, glow over a bright passthrough).
  2. The compositor needs depth for reprojection and hand segmentation, but additive strokes write no depth.
  3. Tilt Brush renders in Unity **Gamma** color space, so blending and lighting happen in gamma. The port must reproduce that and then convert at the end.
  4. Audio reactivity has no system-audio loopback on visionOS.
  5. Units and time bases: decimeter constants in shaders, and a float `_Time` precision drift that also affects particle birth times.

---

## 1. Sources, method and caveats

- I read all 55 `.shader` files under `Assets/Resources/Brushes`, all of `Assets/Shaders/Include/*.cginc`, `Assets/ThirdParty/Shaders/Noise.cginc`, the rendering and audio scripts, the selection shaders and the Sonic Ether bloom.
- **Brush-to-material-to-shader mapping.** The `.mat` files and `Assets/Manifest*.asset` are not in the sparse clone, so:
  - Brushes whose shader sits in the brush's own folder are mapped with certainty.
  - For the 35 shipping brushes (and a few experimental ones) that use shared shaders, I inferred the shader from the material parameter set in `Support/exportManifest.json`, which I read from GitHub master (Shininess, Cutoff, Color, SpecColor, MainTex, BumpMap and so on) plus the descriptor's `m_BlendMode` (`Assets/Scripts/Export/IExportableMaterial.cs:21`: `None, AlphaMask, AdditiveBlend, AlphaBlend`) and `m_RenderBackfaces`.
  - These rows are marked *(inf)*. Confirm them against the `.mat` files once the full clone at `~/Documents/iOS and VisionOS Projects/TiltBrush` finishes; it was still receiving its pack at the time of writing.
- **`Support/GlTFShaders` is not in the sparse checkout** (partial clone, `blob:none`). I listed its tree from git metadata and read representative files read-only from `raw.githubusercontent.com` (see §9).
- **Side effect to be aware of:** an early `git ls-tree -l` on SRC made git lazily fetch a few blob packs into `tb-src/.git/objects/pack` (promisor packs timestamped 12:34). The working tree and refs are unchanged. Nothing else was written to SRC.

---

## 2. Shader taxonomy

### 2.1 Shared includes and conventions (what every port needs)

| Include | Provides | Port note |
|---|---|---|
| `Assets/Shaders/Include/Brush.cginc` | `xf_CS` / `xf_I_CS` canvas↔scene matrices (`:18-20`); `bloomColor()` (`:26-37`): sRGB→`pow 2.2`, minimum-channel floor so colors clip to white, ×`2·exp(10·gain)`; animated selection color (`:41-43`); audio globals `_WaveFormTex`, `_FFTTex`, `_BeatOutput`, `_BeatOutputAccum`, `_AudioVolume`, `_PeakBandLevels` (`:50-55`); `musicReactiveColor/Animation` (`:72-90`); color-space helpers, with TB vertex colors in **sRGB** (`:134-151`); `kDecimetersToWorldUnits = 1` (`:155`) | Port to one `TBBrush.h` MSL header. Keep decimeter semantics (see §3.10). |
| `Hdr.cginc` | `encodeHdr`/`decodeHdr` RGBA8 "RGBE-in-alpha" emulation (`:39-78`, `:102-123`, `HDR_SCALE 16`), clamp to 30001 (`:120`) | **Drop.** Render to `rgba16Float`; `encodeHdr` becomes identity. On PC with an HDR target Unity also ran with `HDR_EMULATED` off (`Assets/Scripts/Rendering/RenderWrapper.cs:326-330`). Keep the clamp to [0, 30001]. |
| `Particles.cginc` | Particle vertex struct (`:47-54`: `SV_VertexID`; POSITION = corner; NORMAL = **center position**; TEXCOORD0 = uv, rotation, birth time; TEXCOORD1 = origin). `OrientParticle` (`:111-123`) and `OrientParticle_WS` (`:128-142`) build camera-facing quads from the vertex id. Preview shrink (`:146-156`). Exponential spread from origin (`:178-184`). | Needs `[[vertex_id]]`, per-view or center-eye camera data, and a time base consistent with birth times. |
| `MobileSelection.cginc` | Per-eye selection color via `unity_StereoEyeIndex` (`:24-27`); `AddSelectColor` 50 % mix (`:30-37`) | Index by `[[amplification_id]]`. |
| `Ods.cginc` | Omni-directional stereo capture warps (`PrepForOds`) | Drop. |
| `ThirdParty/Shaders/Noise.cginc` | Ashima simplex noise (MIT) and `curlX/Y/Z` (`:290+`). Each curl component is 4× `snoise3D`, i.e. 12× 2D simplex. | Direct MSL port. This is the heaviest vertex code (Electricity, Smoke, Bubbles, WaveformParticles). |

Multi-compile keywords used by brushes: `AUDIO_REACTIVE`, `HDR_EMULATED|HDR_SIMPLE`, `ODS_RENDER|ODS_RENDER_CM`, `SELECTION_ON`, `HIGHLIGHT_ON`, plus `multi_compile_fog` and `multi_compile_particles`. In Metal:
- `AUDIO_REACTIVE`, `SELECTION_ON` and `HIGHLIGHT_ON` become **function constants**, which give pipeline variants.
- HDR and ODS are dropped.
- Fog becomes a function constant, so mixed immersion can disable it.

### 2.2 Shader → brushes → technique table

Abbreviations:
- **Q** (Unity queue): G = Geometry 2000, AT = AlphaTest 2450, T = Transparent 3000.
- **Cull:** B = back, F = front, O = off.
- **ZW**: depth write.
- *(exp)*: experimental brush, which has no GLSL export.

Lit shaders are Unity surface shaders, which run forward base and add passes, get fog automatically, and cast and receive shadows when `addshadow` is set.

| # | Shader (file:line of key state) | Brushes (descriptors) | Technique | Blend / ZW / Cull / Q | Features needed | Port |
|---|---|---|---|---|---|---|
| 1 | `Shared/Shaders/StandardDoubleSided.shader` (`:29-35`, surf `:60-69`) | OilPaint, Ink, ThickPaint, WetPaint, DuctTape, Paper, Leaves *(inf)* | Lit **StandardSpecular** (Unity PBR, spec/gloss) + normal map + alpha cutout; VFACE flips normal (`:66`) | none / on / O / AT | MainTex, BumpMap, Shininess, SpecColor, Cutoff; tangents; front_facing; shadows (`addshadow`); fog; reflection cubemap. Mobile path uses alpha-to-coverage (`:83`, `:149-150`). | M (once the lighting lib exists) |
| 2 | `Shared/Shaders/StandardSingleSided.shader` (`:29-35`) | OilPaint/Ink/ThickPaint/WetPaint/DuctTape/Paper/Leaves **SingleSided**, Icing, ShinyHull *(inf)*, Felt *(exp, inf)* | Same, back-face cull | none / on / B / AT | As above | M |
| 3 | `Shared/Shaders/DiffuseDoubleSided.shader` (`:23-28`, discard `:68-70`, VFACE `:72`) | CoarseBristles, Splatter, TaperedFlat *(inf)* | Lit **Lambert** + texture cutout | none / on / O / AT | MainTex, Color, Cutoff, front_facing, shadows, fog | T |
| 4 | `Shared/Shaders/DiffuseSingleSided.shader` (`:23-28`) | CoarseBristlesSS, SplatterSS, TaperedFlatSS, TaperedMarker_Flat *(inf)* | Lambert cutout | none / on / B / AT | as 3 | T |
| 5 | `Shared/Shaders/DiffuseOpaqueDoubleSided.shader` (`:23-26`) | Flat *(inf)* | Lambert opaque, vertex color only | none / on / O / G | front_facing, shadows, fog | T |
| 6 | `Shared/Shaders/DiffuseOpaqueSingleSided.shader` (`:22-25`) | FlatSS, FlatDeprecated, Lofted, Spikes, MatteHull *(inf)*; ConcaveHull *(exp)*, which shares MatteHull's material GUID (`Basic/ConcaveHull/ConcaveHull.asset:39` = `Basic/MatteHull/MatteHull.asset:39`); Square3DPrint *(exp, inf)* | Lambert opaque | none / on / B / G | shadows, fog | T |
| 7 | `Shared/Shaders/Unlit.shader` (`:24`, discard `:74-76`) | Marker, TaperedMarker, DotMarker, Taffy, UnlitHull, Wire *(inf)* | **Unlit** cutout | none / on / O / AT | MainTex, Cutoff, fog (`:65`, `:72`) | T |
| 8 | `Basic/CelVinyl/CelVinyl.shader` (`:24-27`, `:77-79`) | CelVinyl | Unlit cutout | none / on / O / AT | fog | T |
| 9 | `Basic/DoubleTaperedFlat/DiffuseNoTextureDoubleSided.shader` (`:21-25`, taper `:63-65`) | DoubleTaperedFlat | Lambert opaque + **VS taper** from `texcoord1` offset | none / on / O / G | uv1.xyz offset, sin envelope | T |
| 10 | `Basic/DoubleTaperedMarker/DoubleTaperedMarker.shader` (`:20`, `:66-68`) | DoubleTaperedMarker | Unlit opaque + VS taper | none / on / O / G | uv1 offset, fog | T |
| 11 | `Basic/Petal/Petal.shader` (`:22-27`, `:54`) | Petal | StandardSpecular opaque, back-face fake AO | none / on / O / G | front_facing, shadows | T |
| 12 | `Blocks/BlocksPaper/BlocksPaper.shader` (`:23-27`) | BlocksBasic | StandardSpecular opaque vertex color | none / on / B / G | lighting lib | T |
| 13 | `Basic/Hypercolor/HypercolorDoubleSided.shader` (`:25-31`; color cycle `:87-101`; audio VS `:74-81`) | Hypercolor | StandardSpecular cutout, **time-animated color**, audio vertex wave and emission | none / on / O / AT | `_Time.z`, `_BeatOutput(Accum)`, `_WaveFormTex`, `xf_I_CS`, uv0.z width, tangent | M |
| 14 | `HypercolorSingleSided.shader` | HypercolorSS | same, back cull | B / AT | same | M |
| 15 | `Basic/WigglyGraphite/WigglyGraphiteDoubleSided.shader` (`:22-27`, flipbook `:68-72`) | WigglyGraphite | StandardSpecular cutout, **flipbook UV animation** (`_Time.y×12`) | none / on / O / AT | time, audio | M |
| 16 | `WigglyGraphiteSingleSided.shader` | WigglyGraphiteSS | same | B / AT | time | M |
| 17 | `Basic/Disco/Disco.shader` (`:27`, VS `:54-69`, `:81-87`) | Disco | StandardSpecular opaque, **VS sinusoidal displacement** along normal × radius, **ddx/ddy faceted normal**, ×200 emissive hot-spot | none / on / B / G | `_Time.z`, audio, uv0.z radius, derivatives | M |
| 18 | `Basic/LightWire/LightWire.shader` (`:24-27`, inflate `:53-57`, lights `:79-99`) | LightWire | StandardSpecular opaque with **bloomColor emissive "bulbs"** chasing over time | none / on / B / G | time, audio, uv0.z radius, HDR emission | M |
| 19 | `Basic/Toon/Toon.shader` (`:49-100`, passes `:133-151`) | Toon | **2-pass**: unlit color (cull B) + **inverted-hull outline** (cull F) inflated in clip space, clamped to `_OutlineMax` NDC | none / on / B then F / G | clip-space math, audio FFT bulge, fog | M |
| 20 | `Basic/TubeToonInverted/TubeToonInverted.shader` (`:43-69`, `:85-101`) | TubeToonInverted *(exp)* | 2-pass inverted hull, black core and colored rim | B then F / G | `xf_I_CS` | M |
| 21 | `Basic/DanceFloor/DanceFloor.shader` (`:22-27`, `:86-91`) | DanceFloor *(exp)* | Unlit **opaque** (ZWrite On; blend commented out), **VS position quantization**, time and audio | none / on / O / G | uv1.w birth time | M |
| 22 | `Shared/Shaders/Special/Faceted.shader` (`:62`) | FacetedTube *(exp)* | Unlit, color = ddx/ddy world normal | none / on / B / G | derivatives | T |
| 23 | `Basic/Highlighter/AdditiveCutout.shader` (`:23-26`, `:73`) | Highlighter, TaperedHighlighter *(exp, inf)* | **Additive** `SrcAlpha One`, alpha thresholded to 0/1 | add / off / O / T | ColorMask RGB | T |
| 24 | `Basic/SoftHighlighter/SoftHighlighter.shader` (`:22-25`, `:64-71`) | SoftHighlighter | Additive `SrcAlpha One` | add / off / O / T | audio VS (`musicReactiveAnimation`) | T |
| 25 | `Basic/VelvetInk/VelvetInk.shader` (`:22-25`, `:64-71`) | VelvetInk | Additive `SrcAlpha One` | add / off / O / T | audio VS | T |
| 26 | `Basic/Wireframe/Wireframe.shader` (`:21`, `:66-75`) | Wireframe *(exp)* | Additive `One One`, procedural edge mask | add / off / O / T | audio waveform | T |
| 27 | `Shared/Shaders/Bloom.shader` (`:23`, `:64-68`, PC `:89`, mobile `:102`) | **Light** | **Additive HDR** `One One` + `bloomColor(EmissionGain .45)` | add / off / O / T | audio VS, HDR | M |
| 28 | `Basic/Fire/Fire.shader` (`:26-29`, `:86`, `:103-119`) | Fire | Additive HDR, **dual UV scroll with alpha displacement** | add / off / O / T | `_Time.x`, waveform texture, HDR | M |
| 29 | `Basic/Plasma/Plasma.shader` (`:31-32`, `:111-145`) | Plasma | Additive HDR, 3 procedural scrolling lines + 3 texture taps | add / off / O / T | `_Time.y`, waveform | M |
| 30 | `Basic/Rainbow/Rainbow.shader` (`:23`, `:71-102`, `:183-207`) | Rainbow | Additive HDR, fully procedural bands | add / off / O / T | `_Time.z`, FFT, beat | M |
| 31 | `Basic/Streamers/Streamers.shader` (`:26-27`, `:94-133`) | Streamers | Additive HDR, per-row hashed scrolling streaks | add / off / O / T | `_Time.y/.z`, beat | M |
| 32 | `Basic/Comet/Comet.shader` (`:25-26`, `:74-78`, `:86-113`) | Comet | Additive HDR, 3-channel scroll + gradient lookup (`_AlphaMask`) | add / off / O / T | uv0.z, time, audio VS | M |
| 33 | `Basic/ChromaticWave/ChromaticWave.shader` (`:22-23`, `:79`, `:85-87`) | ChromaticWave | Additive HDR, procedural RGB sine lines | add / off / O / T | `_Time.w`; reads `_BeatOutputAccum` even when audio is off (`:79`) | M |
| 34 | `Basic/Waveform/Waveform.shader` (`:23-24`, `:83-92`) | Waveform | Additive HDR, procedural line | add / off / O / T | `_Time.w`, waveform | M |
| 35 | `Basic/WaveformFFT/WaveformFFT.shader` (`:79-85`) | WaveformFFT *(exp)* | Additive HDR | add / off / O / T | FFT | M |
| 36 | `Basic/WaveformTube/WaveformTube.shader` (`:73-78`) | WaveformTube *(exp)* | Additive HDR; always samples the waveform | add / off / O / T | audio | M |
| 37 | `Basic/Electricity/Electricity.shader` (curl `:55-72`, VS `:75-121`, blend `:169-174`, **3 passes** `:177-212`) | Electricity | Additive HDR, **3 passes** each with **curl-noise VS displacement** at different frequencies, ribbon rebuilt from `texcoord1` offset | add / off / O / T | `_Time.w`, uv1 offset, curl noise, audio | **H** |
| 38 | `Basic/HyperGrid/HyperGrid.shader` (`:23-24`, `:69-91`) | HyperGrid | Additive HDR, **VS quantization in canvas space** (`xf_I_CS`, then `xf_CS`) | add / off / O / T | uv1.w birth time, beat | M |
| 39 | `Basic/WaveformParticles/WaveformParticles.shader` (`:72-95`) | WaveformParticles *(exp)* | Additive HDR, curl-noise drift over lifetime | add / off / O / T | uv1 offset + birth time | H |
| 40 | `Basic/Bubbles/Bubbles.shader` (`:26-28`, `:64-105`) | Bubbles | **Particle billboard** (VS), spread, jitter and curl drift; additive `One One`, RGB only | add / off / O / T | vertex_id, center in NORMAL, uv0.zw, uv1 origin, `_WorldSpaceRootCameraPosition`, `xf_CS` | **H** (particle family) |
| 41 | `Basic/Embers/Embers.shader` (`:28-29`, `:74-155`) | Embers | Particle billboard, float-up, sparkle ×200/×50, HDR | add / off / O / T | FFT, beat, `xf_CS`, HDR | H |
| 42 | `Basic/Smoke/Smoke.shader` (`:24`, `:91-104`) | Smoke | Particle billboard, curl drift, `SrcAlpha One` | add / off / O / T | time | H |
| 43 | `Basic/Snow/Snow.shader` (`:28`, `:78-97`) | Snow | Particle billboard, scroll and jitter, `SrcAlpha One` | add / off / O / T | time, audio | H |
| 44 | `Basic/Stars/Stars.shader` (`:24-25`, `:72-81`) | Stars | Particle billboard, **800×** sparkle pulse, HDR | add / off / O / T | time, beat | H |
| 45 | `Basic/Dots/Dots.shader` (`:27-28`, `:80-87`) | Dots | Particle billboard, FFT displacement, `EmissionGain 300` | add / off / O / T | FFT, beat | H |
| 46 | `Basic/WaveformPulse/NeonPulse.shader` (`:23-28`, `:68-87`) | NeonPulse | **Lit additive**: StandardSpecular surface with `Blend One One`, emission = bloomColor × scrolling neon × rim | add / off / O / T | time, audio, rim(viewDir) | M |
| 47 | `Basic/DiamondHull/DiamondHull.shader` (`:21-28`, `:70-121`, `:157-169`) | DiamondHull | **Lit additive** StandardSpecular + thin-film interference "diffraction" | add / off / O / T | `_Time.x`, camera position, viewDir | M |
| 48 | `Blocks/BlocksGlass/BlocksGlass.shader` (`:32-37`, `:64-73`) | BlocksGlass | Lit, `Blend One SrcAlpha`, rim emission | One,SrcAlpha / off / O / T | front_facing | M |
| 49 | `Blocks/BlocksGem/BlocksGem.shader` (`:39-44`, voronoi `:71-112`, `:151-166`) | BlocksGem | Lit `One SrcAlpha`, **per-pixel 3D voronoi** + derivative normal perturbation + reflection color ramp | One,SrcAlpha / off / B / T | ddx/ddy, local position | M |
| 50 | `Shared/Shaders/Additive.shader` | none found *(inf)* | Additive `One One` | | | T |
| 51 | `Shared/Shaders/Multiplicative.shader` (`:23`, `:71`) | none found *(inf)* | `DstColor Zero` | | | T |
| 52 | `Shared/Shaders/Special/AdditiveScrolling.shader` (`:28`, `:73-88`) | none found *(inf)* | Additive VS scroll | | | M |
| 53 | `Shared/Shaders/StandardWireframe.shader` | none found *(inf)* | Debug | | | M |
| — | `Special/Intersection*.shader` | not a brush; used by the GPU intersection tool (geometry shader) | | | | n/a |

### 2.3 Category counts

Shipping set = the 70 descriptors that have glTF exports. All = 81 descriptors (78 Basic + 3 Blocks).

| Category | Shipping (70) | All (81) | Brushes (shipping) |
|---|---|---|---|
| A. Lit Lambert opaque | 7 (10 %) | 9 | Flat×2, FlatDeprecated, Lofted, MatteHull, Spikes, DoubleTaperedFlat |
| B. Lit Lambert cutout | 7 (10 %) | 7 | CoarseBristles×2, Splatter×2, TaperedFlat×2, TaperedMarker_Flat |
| C. Lit StandardSpecular (bump, cutout) | 16 (23 %) | 17 | OilPaint, Ink, ThickPaint, WetPaint, DuctTape, Paper, Leaves (×2 each), Icing, ShinyHull |
| D. Unlit opaque/cutout | 8 (11 %) | 9 | Marker, TaperedMarker, DotMarker, Taffy, UnlitHull, Wire, CelVinyl, DoubleTaperedMarker |
| E. Custom lit (some animated) | 8 (11 %) | 8 | Hypercolor×2, WigglyGraphite×2, Disco, LightWire, Petal, BlocksBasic |
| F. Multi-pass inverted-hull outline | 1 | 2 | Toon |
| G. Additive LDR | 3 (4 %) | 5 | Highlighter, SoftHighlighter, VelvetInk |
| H. Additive HDR emissive ribbons/tubes | 10 (14 %) | 13 | Light, Fire, Plasma, Rainbow, Streamers, Comet, ChromaticWave, Waveform, Electricity, HyperGrid |
| I. Lit additive | 4 (6 %) | 4 | NeonPulse, DiamondHull, BlocksGlass, BlocksGem |
| J. VS-billboarded particles | 6 (9 %) | 6 | Bubbles, Embers, Smoke, Snow, Stars, Dots |
| K. Unlit animated opaque | 0 | 1 | DanceFloor |

Cross-cutting features across the 70 shipping descriptors:
- Opaque or cutout: 47 (67 %). Additive: 23 (33 %).
- Lit: 42 (60 %): Lambert 14, StandardSpecular-family 28.
- `_Time`-animated: **22 (31 %)**.
- Audio-reactive (`m_AudioReactive=1` and the shader reads audio globals): **23 (33 %)**.
- HDR above 1 and bloom-dependent: **16 (23 %)**. These are category H, plus Stars, Embers, Dots, NeonPulse, LightWire and Disco.
- VS deformation:
  - Dynamic: 9 (Electricity, 6 particles, HyperGrid, Disco).
  - Static: 4 (LightWire inflate, DoubleTaperedFlat and DoubleTaperedMarker taper, Toon outline).
- Multi-pass: 2 (Electricity ×3, Toon ×2).
- Screen-space derivatives: 2 (Disco, BlocksGem).
- `front_facing`-dependent: about 20.
- Classic alpha blending: **0**.

### 2.4 Global uniforms and textures read by brush shaders

| Global | Source | Used by |
|---|---|---|
| `_Time` = (t/20, t, 2t, 3t), with t = time since level load (float) | Unity | 22 shipping brushes (see table). Particle birth times are stored in the same base (`Assets/Scripts/Brushes/GeniusParticlesBrush.cs:367-371`). |
| `_WaveFormTex` 512×1 RGBA8: r raw, g smoothed, b low-pass, a high-pass | `Assets/Scripts/VisualizerManager.cs:21-24`, `:148`, `:308-313` | Fire, Plasma, ChromaticWave, Waveform, Electricity, Hypercolor, Disco, WaveformTube, Wireframe, DanceFloor |
| `_FFTTex` 256×1 RGBA8: r FFT, g FFT×power curve, b peak, a normalized band levels | `VisualizerManager.cs:26-29`, `:151`, `:317-327` | Rainbow, Dots, Embers, Toon, WaveformFFT |
| `_BeatOutput`, `_BeatOutputAccum` (×0.02), `_AudioVolume`, `_PeakBandLevels` (float4 each; 4 Reaktion channels) | `VisualizerManager.cs:31-34`, `:347-352`, `:359-362` | most audio brushes; also `Brush.cginc:72-90` |
| `xf_CS`, `xf_I_CS` (scene pose and its inverse) | `Assets/Scripts/SketchControlsScript.cs:864-865` | particle displacement, HyperGrid, Hypercolor (audio), TubeToonInverted |
| `_WorldSpaceRootCameraPosition` (gaze origin) | `SketchControlsScript.cs:1074` | Bubbles, AdditiveScrolling |
| `_GeniusParticlePreviewLifetime` | `GeniusParticlesBrush.cs:102` | particles (preview shrink) |
| `_LeftEyeSelectionColor`, `_RightEyeSelectionColor` (hue-cycling, stereo-offset) | `Assets/Scripts/Rendering/Selection/SelectionEffect.cs:99-106` | `SELECTION_ON` variants |
| `_SceneFadeAmount` | `Assets/Scripts/SceneSettings.cs:319`, `:439` | environment and UI shaders during environment transitions |
| Unity lighting: `_WorldSpaceLightPos0`, `_LightColor0`, SH, reflection cube, shadow map, fog params, `unity_StereoEyeIndex`, camera matrices | Unity | lit and particle brushes |

---

## 3. Global rendering features (as built in Unity)

### 3.1 Color space

- **The project is in Gamma color space** (`ProjectSettings/ProjectSettings.asset:50` `m_ActiveColorSpace: 0`).
  - Vertex colors are sRGB and used as-is (`Brush.cginc:134-138`).
  - Textures are not linearized.
  - Lighting and **blending happen on gamma-encoded values**.
  - The Toolkit build swaps in `TBT_LINEAR_TARGET` (`Assets/Editor/ToolkitUtils.cs:126-130`), proof that a linear port changes the look.
- **Port:** keep the whole scene pass in "gamma space": sample textures as `unorm` (not `_srgb`), with vertex colors raw. Convert gamma to linear only in the final composite (§4.2).
- Stereo path was multi-pass (`ProjectSettings.asset:49` `m_StereoRenderingPath: 0`), so view-dependent effects such as particle orientation were computed per eye.

### 3.2 Lighting

- Exactly **2 directional scene lights plus ambient** (`Assets/Scripts/SceneScript.cs:152-167`; `Assets/Scripts/GUI/LightsPanel.cs:21-26`):
  - Light 0 "Shadow" is a pixel light with **hard shadows** (`SceneScript.cs:164-165`).
  - Light 1 "NoShadow" is `ForceVertex` (`:166-167`). In Unity forward rendering this means per-vertex/SH contribution, which is why the GLSL port evaluates light 1 with an SH approximation.
  - Lights are parented to the environment transform (`:155-157`), so they rotate with the scene pose.
- Per environment (`Assets/Scripts/Environment.cs:24-47`, applied at `SceneSettings.cs:340-358` and `:485-506`): color×intensity, rotation, type, range, spot angle, shadows on/off.
  - Ambient = `RenderSettings.ambientSkyColor/ambientLight`, a flat color (`Environment.cs:89`; `Assets/Scripts/LightsControlScript.cs:121-131`, user-editable).
  - Specular IBL = a custom **reflection cubemap** × intensity (`Environment.cs:95-96`). Intensity auto-dims when both lights are dark (`SceneSettings.cs:273-289`).
- Lighting models in use:
  - Lambert (Diffuse family).
  - Unity 5.5 **StandardSpecular** (all Standard, Hypercolor, WigglyGraphite, Disco, LightWire, Petal, NeonPulse, DiamondHull, Blocks).
  - Unlit.
  - `Support/GlTFShaders/include/SurfaceShader.glsl` (GitHub) already re-implements StandardSpecular without GI (Disney diffuse, GGX, Smith, Schlick) plus `ShShader` and `LambertShader`. Use it as the MSL reference.

### 3.3 Fog

- **Exponential only** (`Environment.cs:57-66`).
- Density is divided by scene scale (`SceneSettings.cs:155-161`), so fog stays consistent as the user scales the sketch.
- Fog applies to surface shaders automatically and to `Unlit`, `CelVinyl`, `DoubleTaperedMarker`, `Toon` and the Standard mobile path via `UNITY_APPLY_FOG`.
- **Additive shaders are not fogged.** Their `Fog { Color(0,0,0,0) }` is a legacy fixed-function state that Unity 5+ ignores for vertex/fragment programs (VERIFY), and the GLSL Fire port also has no fog.
- Reference formula (GitHub `include/Fog.glsl`): `f = clamp(exp2(-(density/ln2)·z), 0, 1)`; `color = mix(fogColor, color, f)`, with z = clip-space z.

### 3.4 Background

- The sky is either a cubemap skybox (`Assets/Shaders/Skybox.shader`, with `_Tint`, `_Exposure` and rotation) or a **two-color gradient sky** (`Assets/Shaders/LinearGradient.shader`: `lerp(_ColorA, _ColorB, (dot(dir, _GradientDirection)+1)/2)`; set at `SceneSettings.cs:129-142`, `:360-381`), plus a camera clear color (`:481`).
- Environment prefabs (geometry such as Standard, NightSky, Space, Pedestal, Snowman and so on, under `Assets/Resources/EnvironmentPrefabs/`) use the EnvironmentDiffuse and EnvironmentDiffuseLightMap shaders (these exist in the glTF set).
- Environment transitions fade through black (`SceneSettings.cs:300-319`).

### 3.5 HDR and bloom: core to the look

- The desktop render path (`Assets/Scripts/Rendering/RenderWrapper.cs:197-342`):
  1. Renders the camera into an offscreen **`DefaultHDR` (half float) + MSAA** target (`:292-305`; format from `Assets/Scripts/QualityControls.cs:102-107`).
  2. Clears to black (`:336-337`).
  3. Blits through post effects.
- Bloom = **Sonic Ether Natural Bloom** (`Assets/ThirdParty/Sonic Ether/Natural Bloom/Scripts/SENaturalBloomAndDirtyLens.cs`):
  1. Clamp pass.
  2. **8 octaves** (`:119-121`), starting at ½ resolution and halving each time (`:107-110`).
  3. Each octave: a 4-tap downsample plus separable 8-tap blurs (1 iteration for octave 0, 2 for the rest).
  4. Composite (`.../Shaders/SENaturalBloomAndDirtyLens.shader:123-312`): `color = lerp(color, Σw·bloom_i, _BloomIntensity)`, then lens dirt, then a depth-fog bloom term (`:283-285`).
- **There is no tone mapping.** The result goes to an 8-bit backbuffer and hard-clips at 1.0. `bloomColor` (`Brush.cginc:26-37`) deliberately floors the minimum channel so over-bright saturated colors clip to **white cores with colored halos**. This is the signature Tilt Brush look.
- Without bloom, about 23 % of shipping brushes look flat or clipped.
- Quality tiers (`Assets/Scripts/AppQualitySettingLevels.cs:24-52`): `BloomMode None|Fast|Full|Mobile`, HDR, FXAA, MSAA, max LOD, viewport and eye-texture scale, and a `FixedFoveationLevel` used on Quest.
- **Mobile (Quest) bloom** (`Assets/Scripts/Rendering/MobileBloom.cs:21-27`) is a precedent for visionOS:
  1. Bloom only a central screen region.
  2. Compute full bloom for one eye per frame, alternating eyes, and reuse last frame's reprojected bloom for the other eye (`:160-176`).
  3. **Fade bloom on bright gradient backgrounds** (`:183-192`). This is directly relevant to passthrough (§4.4).
  - It uses `HDR_SIMPLE` 8-bit encoding (`:180-181`).
  - The mobile `Bloom` and `Rainbow` subshaders switch RGB BlendOp to `Max` (`Bloom.shader:99-108`, `Rainbow.shader:196-207`).

### 3.6 Anti-aliasing

- MSAA on the HDR target (`RenderWrapper.cs:270-305`), with optional SSAA (`:60-102`) and optional FXAA (`QualityControls.cs:361-365`; `Assets/ThirdParty/jintiao_FXAA`).
- Mobile Standard shaders use **alpha-to-coverage** with mip-aware alpha sharpening (`StandardDoubleSided.shader:83`, `:149-150`).
- Port recommendation: 4× MSAA (memoryless on Apple TBDR) plus alpha-to-coverage for cutouts (Leaves, Ink, OilPaint and others). Skip FXAA.

### 3.7 Render order and blending

- Unity queue order: Background (sky), then Geometry (opaque brushes), then AlphaTest (cutouts), then Transparent (additive brushes, sorted back to front per renderer). Tilt Brush batches strokes per material, so sorting is coarse anyway.
- Transparent blend states found:
  - `One One` (+ `BlendOp Add, Min` for the alpha channel, which only mattered for the RGBA8 exponent encoding).
  - `SrcAlpha One` with `ColorMask RGB`.
  - `One SrcAlpha` (Blocks).
  - `DstColor Zero` (unused).
- **All brush transparents are commutative**, so there is no order dependence. Blocks Glass and Gem are lit surface shaders without `alpha` or `keepalpha`, so they output alpha = 1 and `One SrcAlpha` reduces to `One One` (VERIFY on a capture).
- All transparents use ZWrite Off with the default LEqual depth test. Cull is mostly Off for transparents.

### 3.8 Selection and highlight rendering

Two systems:

1. **Shader-variant tint.**
   - `SELECTION_ON`: strokes on the selection canvas mix 50 % toward a per-eye, hue-cycling color (`MobileSelection.cginc:24-37`; colors set per frame with a stereo hue offset in `SelectionEffect.cs:99-106`).
   - Additive brushes replace the color with selection color × texture.
   - `HIGHLIGHT_ON` is used for widgets.
   - `GetAnimatedSelectionColor` pulses with `_Time` (`Brush.cginc:41-43`).
2. **Desktop outline post-effect.**
   - Selected meshes are drawn into **stencil ref 1** (`Assets/Shaders/GrabHighlightMask.shader:26-35`: ZTest Always, ColorMask 0).
   - Stencil is converted to a mask texture (`Assets/Scripts/Rendering/Selection/StencilToMask.shader:24-29`; `RenderWrapper.cs:402-407`).
   - Then downsample, vertical and horizontal blur, and composite an outline where the blurred mask exceeds `_OutlineWidth` outside the stencil (`SelectionEffect.cs:245-283`; `SelectionPostEffect.shader`).

Port: (1) becomes a function constant per brush pipeline with the per-eye color indexed by `amplification_id`. (2) becomes a per-eye stencil (or selection-ID) pass plus a small blur and composite in the post chain. Run it at ¼ resolution.

### 3.9 Audio reactivity (inputs only; DSP is outside rendering scope)

- Sources:
  - Windows **WASAPI loopback** of system audio (`Assets/Scripts/SystemAudioMonitor.cs:287`).
  - Microphone through `AudioSource.GetOutputData` (`Assets/Scripts/VisualizerScript.cs:106`, `:178`).
- Processing: 512-pt FFT, band levels and 4 Reaktion beat detectors (`VisualizerManager.cs:277-362`). The `AUDIO_REACTIVE` keyword is global (`:249-254`).
- visionOS has no system-audio loopback from other apps. Possible inputs are the mic (`AVAudioEngine.inputNode`, needs a permission prompt) or an in-app music player tap. Apple Music PCM is not accessible (VERIFY).
- The shader side is unchanged: two 1-row textures plus four float4s per frame.

### 3.10 Units, transforms and time

- Shader constants assume **decimeters** in canvas or scene space (`Brush.cginc:153-155`; GitHub `include/Fog.glsl` multiplies density by 10). Particle displacements are applied through `xf_CS` (scene) (`Embers.shader:134-139`).
- The port must keep a "TB scene space" where 1 unit = 1 dm, or rescale every constant; the first option is recommended.
- Unity is left-handed with clockwise front faces. Converting to right-handed by flipping one axis **flips winding**, so set Metal `frontFacingWinding` to match. Verify with a single-sided brush such as FlatSingleSided, and check VFACE sign.
- `_Time` is float seconds since level load. Use a session-relative clock and keep birth times in the same base. After a few hours, float32 precision drift shows as jitter in fast effects such as `_Time.w×20` in ChromaticWave. Consider wrapping per shader (e.g. `fmod(t, 2π·k)`) where the function is periodic.

---

## 4. Primary path: CompositorServices + Metal

### 4.1 HLSL to MSL port notes, by category

Shared conventions for all brushes:
- `float4x4 mul(M, v)` becomes `M * v` (same column-vector convention in MSL).
- `tex2D` becomes `t.sample(s, uv)`; `tex2Dlod(…,0)` becomes `t.sample(s, uv, level(0))`. This matters in vertex shaders: Electricity, Embers, Dots, Disco and Toon sample audio textures in the VS.
- `fmod` keeps its sign semantics (MSL `fmod` = C fmod; HLSL `fmod` is the same). `frac` becomes `fract`; `saturate` exists in MSL; `lerp` becomes `mix`.
- `ddx`/`ddy` become `dfdx`/`dfdy`. Note that `cross(ddy, ddx)` order assumes D3D's y-down raster, so check the sign.
- `VFACE` becomes `bool [[front_facing]]`; `SV_VertexID` becomes `[[vertex_id]]` (relative to `baseVertex`; see the particle note).
- `discard` becomes `discard_fragment()`. Call it at the end, after derivative-dependent work, as the GLSL Hypercolor port does.
- Uniforms are organized in four argument buffers:
  - `FrameUniforms` (buffer 0): `time` float4 (t/20, t, 2t, 3t); `beat`, `beatAccum`, `audioVolume`, `peakBands` float4; `xf_CS`, `xf_I_CS`; fog color and density (pre-divided by scene scale); light[2] direction (in TB scene space) and color; ambient; reflection intensity; scene fade; gaze origin; particle preview lifetime.
  - `ViewUniforms[2]` (buffer 1, indexed by `[[amplification_id]]`): view, projection, viewProjection, eye world position, **center-eye position and up** for billboards, selection color per eye.
  - `DrawUniforms` (buffer 2): model = canvas to world (and its inverse), normal matrix.
  - `MaterialUniforms` (buffer 3): `_Color`, `_SpecColor`, `_Shininess`, `_Cutoff`, `_EmissionGain`, `_TintColor`, scroll, jitter and spread params, `_OutlineMax` and so on. Values come per brush from `exportManifest.json` floatParams/colorParams.
- Textures: material `MainTex`, `BumpMap`, `AlphaMask`, `SecondaryTex`; global `waveformTex` (512×1) and `fftTex` (256×1) as `rgba16Float`, `envCube` (prefiltered mips), `shadowMap`.
- Variants: function constants `AUDIO`, `SELECTION`, `HIGHLIGHT`, `FOG`, `DOUBLE_SIDED`, `CUTOUT`, `ALPHA_TO_COVERAGE`. Precompile all of them, because Tilt Brush has a `ShaderWarmup.cs` for the same reason.

Vertex layouts. Use one superset `MTLVertexDescriptor` per geometry family. Semantics come from the brush classes; the geometry agent owns the buffers.

| Family | Attributes | Source |
|---|---|---|
| Quad strip, flat, spray | pos, normal, tangent(xyzw), color (RGBA8 **sRGB**), uv0.xy (some uv0.z = width) | `Assets/Scripts/Brushes/QuadStripBrush.cs:179-188`, `SprayBrush.cs:86-95` |
| Flat with offset (Electricity, DoubleTapered*) | + uv1.xyz = midpoint→edge offset (transforms as a vector) | `FlatGeometryBrush.cs:66-78` |
| Tube | pos, normal, tangent, color, uv0.xy (+ z = radius when `m_TubeStoreRadiusInTexcoord0Z`) | `TubeBrush.cs:760-770` |
| Hull | pos, normal, color, uv0.xyz (z = distance) | `HullBrush.cs:487-495` |
| Midpoint + lifetime (HyperGrid, DanceFloor, WaveformParticles) | + uv1.xyz offset, **uv1.w = birth time** | `MidpointPlusLifetimeSprayBrush.cs:57-68` |
| Particles | pos = quad corner, **normal = center position** (do not normalize; transform as a point), color.a = random seed, uv0 = (u, v, rotation, birthTime), uv1.xyz = origin | `GeniusParticlesBrush.cs:109-117` |

Per-category notes:

- **A, B: Lambert (opaque or cutout).**
  - `albedo = tex·_Color·vcol` in gamma space.
  - Lighting: `N·L0·C0·shadow + SH(light1) + ambient`.
  - Double-sided: `N = front_facing ? N : -N`.
  - Cutout: `discard` if `a < _Cutoff`, or alpha-to-coverage with MSAA.
  - Pipeline: no blend, depth write on, `.lessEqual` (or `.greaterEqual` with reverse-Z), cull back/none.
  - Draw in the opaque bucket before cutouts.
- **C, E: StandardSpecular.**
  - Port the GLSL `SurfaceShaderSpecularGloss` (GitHub `include/SurfaceShader.glsl`) for light 0, `ShShaderWithSpec` for light 1, plus ambient. Add an IBL specular term from the environment reflection cubemap × `reflectionIntensity`, which Unity's StandardSpecular includes and the GLSL omits.
  - Normal mapping: either precomputed tangents (desktop Unity path) or derivative-based `PerturbNormal` (GitHub `include/NormalMap.glsl`). Tangents are cheaper per pixel.
  - Watch the GLSL "fudge" factors, e.g. Hypercolor `colorMultiplier = 0.5`. Calibrate against Unity captures, not the GLSL.
  - Animated variants:
    - Hypercolor: sine color cycle from `time.z`; audio VS wave along `cross(tangent, normal)`.
    - WigglyGraphite: flipbook `ceil(fmod(t·12, 6))`.
    - Disco: VS displacement and `dfdx`/`dfdy` facet normals.
    - LightWire: VS inflate and emissive bulbs, which output HDR.
- **D: Unlit.** Trivial, with fog. `DoubleTaperedMarker` and `DiffuseNoTextureDoubleSided` taper in the VS: `pos -= uv1·(1 - sin(π·u))`. Better to bake the taper into geometry generation, as the source comments say (`DoubleTaperedMarker.shader:62`).
- **F: Toon.** Two draws with the same vertex buffer:
  1. Color pass, cull back, fragColor.
  2. Outline pass, cull **front**, `vertEdge`: inflate along the normal by `radius·0.4`, then clamp the clip-space XY displacement to `_OutlineMax` in NDC and multiply by `w`. Push z (`Toon.shader:66-91`). Do the clamp math per view, because projection differs per eye; that is fine in the amplified VS.
  - Opaque bucket.
- **G, H: Additive.**
  - Metal blend for `One One`: `rgb: one, one, add`.
  - For `SrcAlpha One`: `rgb: sourceAlpha, one`, and `writeMask = .rgb` where Unity had `ColorMask RGB`.
  - **Alpha channel:** set alpha blend factors `(zero, one)` so additive strokes leave alpha untouched. This makes them composite as pure light over passthrough (§4.4).
  - Depth test on, depth write off, cull none. No sorting; batch by pipeline state.
  - The `bloomColor` vertex math is unchanged.
  - Electricity is 3 draws with different `mod` parameters. Each runs 2 curl-noise evaluations (72× 2D simplex) per vertex per eye, so budget vertex cost on dense strokes. Consider LOD or reduced octaves when far away.
- **I: Lit additive** (NeonPulse, DiamondHull, Blocks).
  - Lit BRDF output (specular + emission) with additive blend. Unity also runs forward-add passes for extra pixel lights; Tilt Brush has only one pixel light, so a single pass is enough.
  - Blocks: `rgb: one, sourceAlpha` with alpha = 1, which is equivalent to additive (VERIFY).
- **J: Particles.**
  - Corner index = `vid & 3` (`Particles.cginc:111-123`). This requires each particle's 4 vertices to be **4-aligned within the draw**. If batches are merged, keep 4-alignment or add an explicit corner attribute, as the GLSL did with `a_texcoord1.w`.
  - Orientation: Unity multi-pass oriented each eye's quad toward that eye. With vertex amplification, use the **center-eye** position and up vector from `ViewUniforms` for both eyes. That gives identical geometry in both eyes and avoids stereo rivalry. It is a tiny, intentional deviation.
  - Spread: `lerp(origin, center, 1 - exp(-rate·age))`. Displacement uses `time` and seeds from color alpha.
  - Preview mode encodes a negative birth time (`Particles.cginc:146-156`).
- **Depth for the compositor:** opaque and cutout write depth. Additive does not (see risk R2).

### 4.2 Frame pipeline (CompositorServices layer)

```
ImmersiveSpace { CompositorLayer(configuration: TBLayerConfig) { renderLoop($0) } }
  .immersionStyle(selection: $style, in: .mixed, .progressive, .full)
  .preferredSurroundingsEffect(.systemDark)   // optional dimming in mixed mode (VERIFY for CompositorLayer)

makeConfiguration(capabilities, &cfg):
  cfg.layout = .layered                // required for progressive immersion; enables 1-pass stereo
  cfg.isFoveationEnabled = capabilities.supportsFoveation
  cfg.colorFormat = .rgba16Float       // or .bgra8Unorm_srgb; check capabilities.supportedColorFormats (VERIFY)
  cfg.depthFormat = .depth32Float
  cfg.drawableRenderContextStencilFormat = .stencil8   // progressive immersion portal mask (visionOS 26)
  cfg.drawableRenderContextRasterSampleCount = 1       // final composite is single-sample
  cfg.maxRenderQuality = ...           // visionOS 26 dynamic quality (VERIFY semantics)
```

Per frame (Apple's `LayerRenderer` state machine):
1. `frame = layerRenderer.queryNextFrame()`, then `frame.startUpdate()`. Upload `FrameUniforms`, audio textures and new stroke geometry. Then `frame.endUpdate()`.
2. Wait until the optimal input time, call `frame.startSubmission()`, then `drawable = frame.queryDrawable()`. Get the `deviceAnchor` via ARKit `WorldTrackingProvider.queryDeviceAnchor(atTimestamp: presentationTime)`.
3. Build per-view matrices: `view_i = (deviceAnchor.originFromAnchorTransform · drawable.views[i].transform)⁻¹` and `proj_i = drawable.computeProjection(convention: .rightUpBack, viewIndex: i)`. The latter returns a **reverse-Z** style projection matched to `drawable.depthRange` (VERIFY).
4. **Shadow pass** (optional, quality tier): one directional shadow map for light 0, fitted to sketch bounds, 2048², hard PCF. It is shared by both eyes. Cache it and re-render only when strokes, light or scene pose change. Animated casters (Disco, Hypercolor audio) can be excluded.
5. **Scene pass:** one render pass with
   - render target array length 2 (layered),
   - `rasterizationRateMap = drawable.rasterizationRateMaps[0]`,
   - 4× MSAA **memoryless** color (`rgba16Float`) and depth,
   - color resolved to an HDR texture-array (2 slices, physical/foveated size),
   - depth resolved (`.max` with reverse-Z, i.e. nearest) into `drawable.depthTextures[0]`.

   Vertex amplification count 2 (`setVertexAmplificationCount(2, viewMappings: …)`), with `[[amplification_id]]` selecting the view and `[[render_target_array_index]]`. Draw order:

   | Bucket | Contents | State |
   |---|---|---|
   | (a) Opaque | Lambert/Standard opaque, unlit opaque, Toon (both passes), Disco, LightWire, Petal, BlocksBasic | |
   | (b) Cutout | discard or alpha-to-coverage | |
   | (c) Background | Sky cube or gradient, **full immersion only**. In mixed immersion clear color = (0,0,0,0) and no sky. | Depth-tested at the far plane. |
   | (d) Transparent | All additive brushes, any order, grouped by pipeline. | Depth test on, depth write off. |
   | (e) Overlays | Selection stencil/ID writes, UI, controllers, pointer. | |

6. **Post** (per slice; compute or fragment; in **physical (foveated) space**):
   1. Bright prefilter, optionally with a soft knee. Unity used no threshold, only an energy-weighted lerp, so keep a "classic" mode.
   2. 5–6-level downsample/upsample chain (dual-filter or 13-tap/tent), starting at ½ or ¼ resolution.
   3. Composite: `c = lerp(scene, Σ w_i·bloom_i, k)` (SE semantics), then hard clip, matching Unity.
   4. Then fog-bloom (skip), selection outline composite, gamma to linear (sRGB EOTF), linear sRGB to linear Display P3 matrix (VERIFY that the drawable expects P3), and premultiply.
   5. Write `drawable.colorTextures[0]` through a fullscreen draw. In **progressive** immersion, do this inside the encoder that has the `drawable.addRenderContext(commandBuffer:)` portal stencil mask: `drawMaskOnStencilAttachment`, then `endEncoding(commandEncoder:)` (Apple, "Controlling Metal rendering immersion level"). VERIFY that a fullscreen composite in that encoder is acceptable, since the doc shows scene geometry there.
7. `drawable.encodePresent(commandBuffer:)`, commit, then `frame.endSubmission()`.

**Foveation and post:** the HDR target is in physical coordinates. Blurring there gives a larger screen-space blur radius in the periphery. That is acceptable for bloom and even desirable. For exact screen-space effects, the selection outline must stay visually constant, so decode coordinates with the rate map (`MTLRasterizationRateMap` parameter buffer and `rasterization_rate_map_decoder` in MSL; VERIFY on visionOS).

**Satin:** another agent is evaluating it. Requirements on any engine:
- layered render targets plus vertex amplification;
- per-pass `rasterizationRateMap`;
- custom blend and alpha factors per material;
- function-constant variants;
- an explicit post chain with access to the resolved HDR array;
- depth resolve into the drawable's depth texture.

If Satin lacks one of these, plan thin custom passes around it.

### 4.3 Performance at 90/100/120 Hz

- Frame budgets: 90 Hz = 11.1 ms, 100 Hz = 10.0 ms, M5 at 120 Hz = 8.3 ms. M5 Vision Pro renders about 10 % more pixels via a larger foveal region and supports up to 120 Hz.
- The compositor also uses the GPU. Plan **≤ 7 ms GPU at 90–100 Hz on M2** for the app.

Estimated GPU cost on M2 (to be profiled; estimates only):

| Pass | M2 estimate (both eyes) | Notes |
|---|---|---|
| Scene opaque + cutout | 2–4 ms | Scales with sketch triangles. Vertex amplification avoids double submission, but the VS still runs per view for view-dependent outputs (VERIFY). Foveation cuts fragment work substantially. |
| Additive transparents | 0.5–3 ms | **Overdraw risk**: stacked Light/Fire strokes and dense particle clouds. Mitigate with foveation, half-res particle option, LOD. |
| Shadow map | 0.5–1.5 ms when re-rendered | Cached most frames. |
| Bloom (6 levels from ½ res, physical space) | 0.6–1.2 ms | Halve by starting at ¼ res. MobileBloom's alternate-eye trick is a fallback but causes temporal artifacts; avoid on visionOS. |
| Composite + color conversion | 0.2–0.4 ms | |
| Curl-noise VS (Electricity, Smoke, Bubbles) | 0.1–1 ms | Spikes with many such strokes. |

- **M5:** roughly 1.3–1.5× GPU headroom (VERIFY), with full bloom at 120 Hz plausible.
- Use visionOS 26 `maxRenderQuality` for dynamic resolution under load (VERIFY), plus the TB-style stroke simplification tiers (`QualityControls.cs:83-95`).

### 4.4 Passthrough (mixed immersion) compositing

- visionOS composites the layer with **premultiplied alpha in Display P3** (WWDC24 10092 per session summaries; VERIFY in transcript). In mixed mode, clear to alpha 0.
- Opaque and cutout strokes write alpha 1 and hide passthrough.
- Additive strokes add RGB and leave alpha 0 (alpha factors `zero, one`). The result is `out = glow + 1·passthrough`: **light added to the real room**. This is physically plausible and how additive brushes should behave.
- Bloom halos are likewise added light, with alpha 0.
- **Problem: contrast.** Tilt Brush additive brushes were designed for dark skies. Over a lit room they wash out, and the HDR hard-clip makes cores white. Mitigations:
  1. `preferredSurroundingsEffect(.systemDark)` to dim passthrough (VERIFY with CompositorLayer).
  2. An optional "glow occlusion" mode: write `alpha = k·luminance(src)` for additive strokes using alpha blend factors `(one, one)`, saturating. The compositor then dims passthrough under glows, giving `glow + (1 - a)·passthrough`.
  3. **Reduce bloom intensity in mixed mode**, which is MobileBloom's background-brightness curve precedent (`MobileBloom.cs:183-192`). Drive it from an ambient estimate, e.g. ARKit environment light estimation probes (VERIFY availability and latency), or a user slider.
  4. Keep bloom **on** but lower: about 0.5× intensity, with a tighter radius.
- **Fog in mixed mode:** fading to fog color reads as a colored veil. Instead fade toward transparent (`rgb·f, a·f`), or disable fog. Environments and skybox are not drawn; lights default to the "Standard" environment or to estimated real-world light direction (VERIFY).
- **Depth:** the compositor uses depth for reprojection and for **hand/arm segmentation**. Clearing depth to exactly 0 produced jagged segmentation edges in community reports; the workaround is a tiny non-zero clear with `greater` compare.
  - Additive strokes write no depth, so hands may not occlude glows correctly and glows reproject as "at infinity".
  - Optional mitigation: a depth-only pass for additive stroke cores (alpha > threshold, `discard` otherwise) after transparents. Weigh this against the visual cost. VERIFY behavior on device.

---

## 5. RealityKit (secondary: shared-space viewer or volume)

CompositorServices only works inside an `ImmersiveSpace`, so a viewer in the shared space (a window or volume next to other apps) must be RealityKit.

- **Geometry:** `LowLevelMesh` (visionOS 2+) with custom vertex layouts. ShaderGraph reads uv0/uv1, vertex color, normal and tangent (VERIFY how many UV sets and custom attributes it exposes).
- **Materials:**
  - Lambert, Standard and Unlit cutouts map to `PhysicallyBasedMaterial`, `UnlitMaterial` (with `opacityThreshold`) or ShaderGraph. For a closer TB look, compute TB's 2-light model manually in a ShaderGraph `UnlitSurface`, with light directions and colors as parameters.
  - Additive is possible: `UnlitMaterial.Program.Descriptor.blendMode = .add` (Apple engineer, forum 761241), or in RCP ShaderGraph an `UnlitSurface` with Opacity 0 and "Has Premultiplied Alpha".
  - `CustomMaterial` (Metal surface shaders and geometry modifiers in code) is **not available on visionOS**; its availability is iOS, macOS and tvOS only. Vertex animation must go through **ShaderGraph geometry-modifier** outputs.
- **Animation and audio:** time comes from a ShaderGraph Time node; audio needs per-frame material parameter updates or a `LowLevelTexture` (VERIFY cost per material instance).
- **No custom post-processing on visionOS RealityKit** (VERIFY for visionOS 26), so no bloom.
  - HDR brushes lose their glow. Fake it with clamped and saturated cores plus optional precomputed **halo geometry** (soft camera-facing quads or tubes, additive) around HDR strokes.
  - Multi-pass Toon becomes a second entity with front-face culling and a geometry modifier (VERIFY cull control in ShaderGraph).
  - Particles become ShaderGraph billboards.
- **Thumbnails:** no RealityKit needed. Render offscreen with the Metal renderer at a fixed camera.

---

## 6. Feasibility summary per path (70 shipping descriptors)

| Category (count) | CompositorServices + Metal | RealityKit viewer |
|---|---|---|
| A Lambert opaque (7) | Faithful | Good |
| B Lambert cutout (7) | Faithful | Good |
| C StandardSpecular (16) | Faithful (once the lighting lib exists) | Good (lighting approximated, or manual in ShaderGraph) |
| D Unlit (8) | Faithful | Good |
| G Additive LDR (3) | Faithful | Good (`.add`) |
| E Custom lit/animated (8) | Faithful | Approximate (ShaderGraph time and geometry modifier; Disco facet normals need derivatives, VERIFY) |
| F Toon (1) | Faithful | Approximate (2-entity hull) |
| H Additive HDR (10) | Faithful (needs bloom) | 9 approximate (no bloom), Electricity poor |
| I Lit additive (4) | Faithful | Blocks approximate; NeonPulse and DiamondHull poor |
| J Particles (6) | Faithful (center-eye billboards) | Approximate |
| **Total** | **70/70 = 100 %** | **Good 41 (59 %), approximate 26 (37 %), poor 3 (4 %)** |

Note on mixed immersion: all brushes render correctly, but the **perceived** look of the 23 additive brushes changes over a bright passthrough (§4.4). That is a design issue, not a technical one.

---

## 7. Renderer architecture recommendation

**Use CompositorServices + Metal as the single brush renderer for painting and immersive viewing** (full, progressive and mixed). Optionally add a **RealityKit volume viewer** later, reusing the same mesh buffers through `LowLevelMesh`.

Reasons:
1. **Only Metal covers the taxonomy.** One third of shipping brushes are additive, and a quarter depend on HDR bloom, which RealityKit on visionOS cannot do.
2. **No sorting complexity.** Blending is commutative, so Metal's main transparency risk disappears.
3. **Shared vertex formats.** Brush geometry is generated on the CPU per stroke in a handful of vertex layouts, which map 1:1 to `MTLVertexDescriptor`s and to `LowLevelMesh` for the optional viewer.
4. **Stereo, foveation and progressive immersion are first-class in CompositorServices 26**: layered layout, rate maps, portal render context and dynamic render quality.
5. **One shader library feeds everything:** immersive rendering, offscreen thumbnails, video or snapshot export, and Mac-hosted rendering. CompositorServices is available on macOS 26 per the drawable docs.

Trade-offs to accept:
- **UI must be built inside the immersive scene.** SwiftUI windows can coexist alongside an ImmersiveSpace, but in-scene panels attached to controllers or hands must be drawn by the Metal renderer. The interaction/UI agent owns this.
- **Hover effects:** use visionOS 26 `trackingAreasTextures` and `addTrackingArea` for gaze-hover on Metal UI.

---

## 8. Effort estimate (shader and rendering work only; one experienced Metal engineer)

Shared infrastructure:

| Item | Person-days |
|---|---|
| MSL brush header (Brush/Particles/Noise/ColorSpace ports, uniform structs, function constants) | 3–4 |
| TB lighting library (StandardSpecular emulation, Lambert, SH light 1, ambient, env-cube IBL) | 4–6 |
| Fog, sky and gradient, scene fade | 1–2 |
| Shadow map for light 0 (optional tier) | 3–5 |
| Layered stereo + amplification + foveation + MSAA/A2C + depth resolve + reverse-Z | 5–8 (excluding engine core) |
| Bloom + composite + gamma→linear→P3 + premultiply + mixed-mode alpha policy | 5–8 |
| Selection: variant tint + stencil outline post | 3–5 |
| Audio textures and uniform upload (DSP excluded) | 1–2 |
| Visual-parity harness (Unity capture vs Metal capture; per-brush test sketches in `Support/Sketches/PerfTest/*.tilt` exist for most brushes) | 5–10 |

Per shader (53 brush shaders):

| Tier | Shaders | Days |
|---|---|---|
| **Trivial** (≤ 0.5 d each), 17 | Unlit, CelVinyl, DiffuseOpaque×2, Diffuse×2, DiffuseNoTextureDoubleSided, DoubleTaperedMarker, AdditiveCutout, SoftHighlighter, VelvetInk, Additive, Multiplicative, Faceted, Wireframe, Petal, BlocksPaper | about 6–8 |
| **Medium** (1–2 d each), 28 | Standard×2, Bloom(Light), Fire, Plasma, Rainbow, Streamers, Comet, ChromaticWave, Waveform, WaveformFFT, WaveformTube, HyperGrid, DanceFloor, Hypercolor×2, WigglyGraphite×2, Disco, LightWire, Toon, TubeToonInverted, NeonPulse, DiamondHull, BlocksGlass, BlocksGem, AdditiveScrolling, StandardWireframe | about 35–45 |
| **Hard** (3–5 d each), 8 | Electricity (3 curl passes, offset ribbon); the particle family (Bubbles, Embers, Smoke, Snow, Stars, Dots: shared billboard, spread, time-base and alignment infrastructure first, then about 1 d each); WaveformParticles | about 15–22 |

**Total: about 95–135 person-days** (about 5–6 months for one engineer, or about 3 months for two) to full parity, including the post chain and the parity harness. A **first playable** with categories A–D and G (41 of 70 shipping descriptors, all static), no bloom and no shadows takes about **3–4 weeks**.

---

## 9. How complete is `Support/GlTFShaders` as a translation reference?

- **Coverage:** 75 vertex/fragment pairs in `Generators/` = 70 brush GUIDs + 4 environment/PBR templates + 1 duplicate (`WetPaintDoubleSided`). Plus 9 includes (`Fog`, `FragAdditive`, `FragDiffuse`, `FragStandard`, `FragUnlit`, `NormalMap`, `Particles`, `SurfaceShader`, `VertDefault`), `third_party/voronoi.glsl` and a README.
  - **All 70 shipping descriptors are present.** The 11 missing are all experimental: ConcaveHull, DanceFloor, FacetedTube, Felt, Square3DPrint, TaperedHighlighter, TubeToonInverted, WaveformFFT, WaveformTube, WaveformParticles, Wireframe.
  - Generation is via `Support/bin/gltf_export_shaders.py:18-29` and `Support/exportManifest.json`. The manifest is the **best single source of per-brush material params** (blend mode, cull, Cutoff, Shininess, EmissionGain, scroll rates, textures).
- **Fidelity:** WebGL1 / GLSL ES 1.0 for three.js / Poly. They are **simplified previews, not ports**:
  - **No audio reactivity anywhere.**
  - **Particles are static billboards.** No spread, drift or time; vertex id is passed as `a_texcoord1.w`; it uses an in-shader `mat4 inverse` that the code comments flag as unshippable. Seen in `include/Particles.glsl` and `Bubbles-…-vertex.glsl`.
  - **Electricity is 1 pass with sin/cos wobble** instead of 3 curl-noise passes (`Electricity-…-vertex.glsl`).
  - **Toon has no outline pass** (`Toon-…-fragment.glsl`).
  - HDR additive brushes reproduce `bloomColor` but there is **no bloom**.
  - Several "fudge" factors exist, e.g. Hypercolor `colorMultiplier = 0.5`.
  - Normal mapping is derivative-based, with no tangents.
- **Still very useful for:**
  - The **lighting library** (`SurfaceShader.glsl`: a Unity 5.5 StandardSpecular emulation, plus `ShShaderWithSpec` for the vertex light and the ambient formula).
  - The **fog formula** (`Fog.glsl`).
  - Uniform naming and light-matrix conventions (`VertDefault.glsl`: `u_SceneLight_0/1_matrix`, `u_ambient_light_color`).
  - Per-brush constant values baked in (e.g. Fire `_Scroll1 = 20`).
  - Static Lambert, Standard and Unlit brushes, which translate almost line by line.
- **Verdict:** use the **HLSL as ground truth**, the **GLSL for the lighting and fog math**, and `exportManifest.json` for parameters. About 41 of the 70 GLSL pairs (categories A–D, G) are close to faithful. The rest need the HLSL.

---

## 10. Risks and VERIFY list

| # | Risk / unknown | Impact | Mitigation |
|---|---|---|---|
| R1 | Bloom under foveation, per eye, at 90–120 Hz | Look and perf | Physical-space bloom, ¼-res start, quality tiers. Profile early: build a bloom spike in week 1. |
| R2 | Compositor depth needs: reprojection and hand segmentation with depth-less additive strokes; reverse-Z clear value | Glows swim or misocclude hands | Optional depth-only pass for additive cores. **VERIFY on device.** |
| R3 | Gamma-space look vs a linear, P3, premultiplied compositor | Colors and additive mixing differ from Tilt Brush | Scene in gamma space on `rgba16Float`; convert only in composite. **VERIFY drawable color space and format** via `capabilities`. |
| R4 | Mixed immersion washes out additive brushes | Brand look | `.systemDark` surroundings (VERIFY for CompositorLayer); glow-occlusion alpha; bloom attenuation. |
| R5 | Audio input on visionOS (no loopback) | 23 brushes lose their reactive mode (they still animate on `_Time`) | Mic and in-app player taps. **VERIFY** MusicKit PCM access (likely none). |
| R6 | Brush→shader mapping for about 35 shared-shader brushes is inferred | Wrong shader on a few brushes | Confirm from `.mat` files once the full clone completes. |
| R7 | Decimeter constants and winding flip on axis conversion | Animations 10× off; inside-out single-sided brushes | Keep a TB scene space (dm), and test FlatSingleSided and Toon. |
| R8 | Particle 4-vertex alignment under batching; float time precision | Broken particles; jitter after long sessions | Corner attribute or alignment; session-relative time with periodic wrap. |
| R9 | Progressive-immersion portal render context combined with a post chain | Edge artifacts | **VERIFY** that a fullscreen composite in the render-context encoder is supported. |
| R10 | `One SrcAlpha` (Blocks) assumed equivalent to additive | Minor look difference | Capture compare. |

Also VERIFY:
- `UnlitMaterial.Program.Descriptor.blendMode` availability version.
- ShaderGraph derivative and cull nodes.
- `LowLevelMesh` attribute limits.
- `maxRenderQuality` semantics.
- The M5 GPU uplift factor.
- Whether Unity ignores the legacy `Fog{}` and `AlphaTest` states in programmable passes (assumed yes).

### Web sources consulted
- [CompositorServices LayerRenderer.Drawable](https://developer.apple.com/documentation/compositorservices/layerrenderer/drawable.md)
- [LayerRenderer.Configuration](https://developer.apple.com/documentation/compositorservices/layerrenderer/configuration-swift.struct.md)
- [Controlling Metal rendering immersion level](https://developer.apple.com/documentation/compositorservices/controlling-metal-rendering-immersion-level.md)
- [WWDC24 10092 Render Metal with passthrough](https://developer.apple.com/videos/play/wwdc2024/10092/) and [notes](https://wwdcnotes.com/documentation/wwdc24-10092-render-metal-with-passthrough-in-visionos/)
- [Forum: transparent immersive space](https://developer.apple.com/forums/thread/772906)
- [Forum: RealityKit glow / additive](https://developer.apple.com/forums/thread/761241)
- [Forum: RealityKit blend modes](https://developer.apple.com/forums/thread/798470)
- [RealityKit CustomMaterial (availability)](https://developer.apple.com/documentation/realitykit/custommaterial.md)
- [9to5Mac M5 Vision Pro review](https://9to5mac.com/2025/10/21/apple-vision-pro-m5-review/)
- [Road to VR M5 Vision Pro](https://www.roadtovr.com/?p=125278)
- GitHub raw (read-only): `googlevr/tilt-brush/master/Support/exportManifest.json`, `Support/GlTFShaders/{README, include/VertDefault.glsl, include/Fog.glsl, include/Particles.glsl, include/SurfaceShader.glsl, Generators/Electricity-…-vertex.glsl, Bubbles-…-vertex.glsl, Toon-…-fragment.glsl, Fire-…-fragment.glsl, Hypercolor-…-fragment.glsl}`
