# Brush shader porting guide

How a Tilt Brush brush shader becomes a Plume brush shader. Read this with `docs/gap-analysis/01a-brush-materials-sprites.md`
(per-brush facts, gotchas in 4.5) and the upstream source at `../TiltBrush`.

Plume renders brushes in `Packages/PlumeRender`. Every brush is drawn with the **programs** its Unity shader name maps to in
`ShaderCatalog`. The generic path (`vs_brush` / `fs_brush`) handles vertex colour, texture, cut-out and the simplest additive
brushes. Everything else is one or more **per-shader entry points** in a `.metal` file plus a catalog entry.

## 1. Pieces

| Piece | Where | What it does |
|---|---|---|
| Shared Metal header | `Sources/PlumeRender/Shaders/PlumeBrushCommon.h` | vertex pulling for all five vertex families (`brushPullVertex`), the varyings (`BrushVaryingEx`), `brushMakeVarying`, `brushOut`, `bloomColor`, noise + curl, music helpers, `tbLambertLight`, fog, `matF`/`matC`. Read it first: its header comment has the entry-point templates. |
| Shader types | `Sources/PlumeShaderTypes/include/PlumeShaderTypes.h` | Structs and binding indices shared by Swift and MSL. **Do not edit** (shared; ask for a change in your report). |
| Shader files | `Sources/PlumeRender/Shaders/<Group>.metal` | Your `vs_<name>` / `fs_<name>` entry points. |
| Catalog entries | `Sources/PlumeRender/Pipelines/ShaderCatalog+<Group>.swift` | `Entry(blend:flags:samplesMain:placeholder:passes:floatParams:colorParams:extraTextures:)` per Unity shader name (`Brush/Special/Fire`). A group entry replaces a base entry of the same name. |
| Material table | `Pipelines/BrushMaterialTable.swift` | Resolves descriptor + entry into the uniform block, passes and textures. Do not edit. |
| Engine | `Core/RenderEngine.swift` | Binds everything below for every brush draw. Do not edit. |

### What the engine binds for every brush draw
- Buffers (vertex **and** fragment): `PLBindFrame` (`PLFrameUniforms`), `PLBindView` (`PLViewUniforms[2]`, index with the eye you carry in the varying), `PLBindCanvas`, `PLBindMaterial` (`PLMaterialUniforms`), vertices at `PLBindVertices` (vertex only), `PLBindDraw` (vertex only).
- Fragment textures: `PLTexMain` (`_MainTex`, 1x1 white if the brush has none), `PLTexBump` (`_BumpMap`, 1x1 flat normal if none), `PLTexMask` (`_AlphaMask`), `PLTexExtra0..2` (the entry's `extraTextures`, in order), `PLTexWaveform` and `PLTexFFT` (the audio analysis, section 5). Samplers `PLSamplerMain/Bump/Mask/Extra0..2/Audio`. Main, extras and the audio textures are also bound to the vertex stage (`vertex texture(PLTexMain)` etc.) so vertex shaders can sample them (use `sample(..., level(0))`).
- Colour attachment 0 (HDR, gamma space) and, for additive blends, attachment 1 (glow distance) written by `brushOut`.

### Per-material parameters
- Named fields of `PLMaterialUniforms` are filled for every brush from the Unity material: `color`, `specColor`, `tintColor`, `scrollDistance`, `waveformIntensity`, `shininess`, `cutoff`, `emissionGain`, `scroll1/2`, `emissionScroll1/2`, `displacementIntensity`, `scrollRate`, `scrollJitterIntensity/Frequency`, `spreadRate`, `sparkleRate`, `speed`, `waveformFreq`, `baseGain`, `outlineMax` (see `BrushMaterialTable.makeSlot`). Use them when your shader's property is one of these.
- Anything else: declare it in the entry, `floatParams: [FloatParam("Amp", 0.5), ...]` (up to 16) and `colorParams: [ColorParam("EmissionColor", SIMD4(...)), ...]` (up to 4), the name without the underscore and the **shader's own default** (`Properties { _Amp ("Amp", Float) = 0.5 }`). Read them with `matF(mat, i)` / `matC(mat, i)` in declaration order. The value is the Unity material's, else the exportManifest value, else your default.
- Flags: `entry.flags` (`PLMat*`). `PLMatShaderFlag0..3` are yours to define per shader. The generic flags only steer `fs_brush`; a custom fragment ignores them.

### Passes, blend and culling
`passes: [ProgramPass(vertex:fragment:cull:blend:)]`, in draw order. Upstream `Pass` blocks that are real passes of the desktop SubShader become entries (Toon: fill then outline). SubShaders for LOD 150/200 (mobile) are **not** ported. `blend` (default: the entry's): `.opaque`, `.cutout`, `.premultipliedAlpha`, `.additive` (`One One`), `.additiveSrcAlpha` (`SrcAlpha One`), `.alphaBlend`, `.oneSrcAlpha`, `.multiply`. The entry's blend also picks the draw bucket (opaque, cut-out, blended, additive) and whether depth is written (opaque and cut-out write; the rest only test).

**Culling:** `cull: .back` is Unity's `Cull Back` (verified by `ShaderProgramTests.testCullBackHidesTrianglesThatAreCounterClockwiseOnScreen`: a triangle that is counter-clockwise on screen is a back face; Plume keeps Unity's winding). `.front` is `Cull Front` (inverted-hull outlines). The default is `.none` (double-sided): set `.back` only where the upstream shader says `Cull Back`. For `Cull Off` surface shaders that shade both sides, flip the normal on back faces (`[[front_facing]]`; `DiffuseDoubleSided.shader:64`, `StandardDoubleSided.shader:67`).

## 2. Unity to Metal

| Unity | Plume |
|---|---|
| `fixed`, `half` | `float` |
| `frac`, `lerp`, `saturate`, `fmod` | `fract`, `mix`, `saturate`, `fmod` (same sign rule as HLSL) |
| `mul(M, v)` | `M * v` (column-major; `float4x4`) |
| `tex2D(_MainTex, uv)` | `mainTex.sample(mainSampler, in.uv)`. `in.uv` has **v flipped** (Metal rows run down). For maths on Unity's v (`texcoord.y - 0.5`) use `in.uv0.y`. |
| `tex2Dlod` | `.sample(s, uv, level(0))` |
| `_Time` | `frame.time` (`x = t/20, y = t, z = 2t, w = 3t`; t = sketch seconds) |
| `_BeatOutput`, `_BeatOutputAccum`, `_AudioVolume`, `_PeakBandLevels` | `frame.beatOutput`, `.beatOutputAccum`, `.audioVolume`, `.peakBandLevels` |
| `_WaveFormTex`, `_FFTTex` | `PLTexWaveform`, `PLTexFFT` with `PLSamplerAudio` (repeat, linear) |
| `#ifdef AUDIO_REACTIVE` | `if (tbAudioReactive(frame))` (runtime, uniform branch) |
| `unity_ObjectToWorld`, `_Object2World` | `canvas.tbRoomFromCanvas` (`brushToTb`); "world" is TB room, decimetres |
| `UnityObjectToClipPos(v)` | `views[eye].clipFromTbRoom * float4(posTb, 1)` |
| `_WorldSpaceCameraPos`, view dir | `views[eye].eyePosTbRoom.xyz` (TB room, same space as `posTb`) |
| `_WorldSpaceLightPos0`, `unity_LightColor`, ambient | `frame.light0Dir/Color`, `light1Dir/Color`, `ambientColor` (`tbLambertLight`) |
| `UNITY_APPLY_FOG` | `tbApplyFog` (fog is off unless the environment has it) |
| `SrgbToNative`, `TbVertToNative`, `encodeHdr`, `FRAG_MOBILESELECT` | identity: the scene is gamma space, no HDR emulation, no selection tint |
| `_MainTex_ST` | not used by any brush |
| `centroid` interpolation | ignore |
| `discard` / `clip` | `discard_fragment()` |
| `SV_VertexID & 3` | the particle family stores `corner` |
| `kDecimetersToWorldUnits` | 1 |

- **Vertex colour** arrives as 0..1 gamma RGBA (`BrushVertex.color`); alpha is meaningful (pressure, or a random seed for particles).
- **Decimetres:** canvas and TB room space are decimetres; `viewDepth` (clip w) is metres.
- **HDR:** the scene target is `rgba16Float`; `bloomColor` output is meant to exceed 1 (clip it with `min(rgb, float3(kHdrMax))`). The composite does bloom and the hard clip.
- **Additive fragments** (`.additive` / `.additiveSrcAlpha`): finish with `if (brushAddsNothing(rgb)) discard_fragment();` and `return brushOut(color, in.viewDepth)`, so empty texels do not claim glow depth over passthrough. `One One` shaders upstream return `float4(rgb * a, 1)`-style values: copy what the upstream fragment returns, then apply the blend you declared.
- Vertex stage `[[amplification_id]]` and the eye index: copy the template from the header (`brushEye(dp, amp)`), never index `views[0]` directly.
- A vertex function used with the genius-particle family (`PLFamilyParticle`) must be `vs_particle`-style (see `Particles.metal`); stroke-family shaders use `brushPullVertex`.

## 3. Geometry families (what the CPU gives you)
`QuadStrip*`, `Flat`, `Tube`, `Spray` -> `PLFamilyStroke` (position, normal, tangent, uv0.xyz where z = width/radius for some brushes, colour). `Flat` with `m_bOffsetInTexcoord1` -> `PLFamilyStrokeOffset` (`uv1.xyz` = offset direction). `MidpointPlusLifetimeSpray` -> `PLFamilyLifetimeQuad` (`uv1.xyz` = corner - centre, `uv1.w` = birth time). `GeniusParticles` -> `PLFamilyParticle`. `Hull`/`ConcaveHull` -> `PLFamilyHull`. `BrushVertex` hides the layouts. Check `docs/06-brush-catalog.md` for which class a brush uses and `Sources/StrokeKit/Brushes/*.swift` for what it writes into each attribute.

## 4. Textures
`MainTex`, `BumpMap`, `AlphaMask` have fixed slots; any other Unity texture name goes in `extraTextures` (e.g. `["SecondaryTex", "SpecTex"]`). Textures are sampled raw (gamma data, never `_srgb`); alpha is straight. The importer records no Unity import settings, so `TextureImportTable` carries them: the shipped `BumpMap.png` of the Standard-shader brushes are grey height maps that Unity converted to normal maps on import, and `TextureLibrary` converts them at load (`normalMaps`); Guts, Muscle and SquarePaper ship authored RGB normals; Hypercolor, Lacewing and MarbledRainbow stay raw height maps (their shaders run a Sobel filter themselves, `unconvertedHeightMaps`). A brush without a bump map gets a flat normal (0.5, 0.5, 1). Sampler wrap/filter come from `TextureImportTable`.

## 5. Audio and time
Tilt Brush animates many brushes with music (`AUDIO_REACTIVE`). Plume feeds the same globals from `SyntheticAudioFeed` (a deterministic 120 bpm groove; see `Audio/AudioFeed.swift`), on by default, so these brushes pulse out of the box; `RenderSettings.audio = .off` gives the plain look and a real microphone/app-audio feed can replace the synthetic one later without touching shaders. Port the audio branch of every shader that has one (many shaders only declare the `AUDIO_REACTIVE` pragma and have no audio code: port what the source does). Which detector (`beatOutput` x, y, z, w) a brush reads is per shader; the `audio` group stores it in `PLMatShaderFlag0/1` (0..3 = x..w) of the entry. The accumulators (`beatOutputAccum`) grow by about one unit per second per detector. The clock is `RenderSettings.timeOverride` for tests (freezes `frame.time` and the groove).

## 6. How to test a shader (all required)
1. `scripts/check-metal.sh [File.metal]`: compiles each file alone with the real compiler (catches a missing include or a helper that only exists in another file).
2. A test file of your own in `Tests/PlumeRenderTests/` (do **not** edit `RenderTestSupport.swift`; put helpers in your file). Render through the real engine with `RenderTestSupport.render([...quad...], textureRoot: RenderTestSupport.brushTextures, catalog:) { $0.timeOverride = t; $0.audio = .off }` and read `RenderTestSupport.hdrPixels`. Assert what defines the look (colour, alpha pattern, pulse over time, difference between two frozen times, difference between `.off` and `.synthetic` for audio-reactive shaders, a vertex displacement moving geometry). A test must fail without your change.
3. `ShaderProgramTests` (entry points exist, every pipeline of every family builds) must stay green: run `swift test --filter ShaderProgramTests`.
4. Look at it: `swift run --scratch-path <yours> plume-render --paint out.png --brush <Name> --color r,g,b --time 0.7 [--no-audio]` draws a ring with the real stroke geometry (view the PNG with the Read tool); `plume-render <fixture.tilt> out.png --time 1.0` renders one of the sample sketches (`Packages/PlumeCore/Fixtures/TiltBrush/PerfTest/<Brush>.tilt`). Compare two `--time` values for animated brushes. Describe what you saw in the report.
5. `swift test` for the whole package at the end (other agents' transient failures are not yours: wait and retry).

## 7. Naming and ownership
- Entry points: `vs_<shader>` / `fs_<shader>` (lowercase shader name). Helpers: `static inline` with the same prefix (`fire`, `toon`, ...), because the development fallback compiles every `.metal` file as one translation unit.
- Edit only your group's files (`Shaders/<Group>.metal`, `ShaderCatalog+<Group>.swift`, your tests). Shared files (`PlumeBrushCommon.h`, `PlumeShaderTypes.h`, `Brush.metal`, `RenderEngine.swift`, `PipelineCache.swift`, `BrushMaterialTable.swift`, `ShaderCatalog.swift`, `RenderTestSupport.swift`, `AudioFeed.swift`) belong to the coordinator: describe the change you need in your report. Other Claude sessions also edit parts of this tree (`Composite.metal`, `Environment.metal`, palette/UI code, the app): never touch files you do not own, and if a file you did not touch changes under you, leave it.
- Port line by line where the shader is non-trivial; keep the Tilt Brush attribution header and name the upstream file; comment only non-obvious quirks (value ranges, upstream bugs you kept).
