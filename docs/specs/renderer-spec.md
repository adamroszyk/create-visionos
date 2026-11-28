# Renderer implementation spec: `PlumeRender` + CompositorServices integration

| | |
|---|---|
| Status | Draft v1, 2026-10-09 |
| Scope | The `Packages/PlumeRender` Swift package (Metal renderer, macOS + visionOS), the app's CompositorServices integration (`App/Plume/Rendering/`), and the PlumeLab golden-image harness (`App/PlumeLab/`). |
| Settled inputs | `docs/CONTEXT.md` D1–D10 (especially D2 renderer, D3 axis convention, D4 no Satin, D6 gamma/HDR/composite policy, D8 UI split, D10 toolchain), ADR 0003. |
| Research inputs | `research/02-shaders-rendering.md` (main), `05-platform-research.md` §1–2, `06-satin.md` §6, `01-brushes-geometry.md` §5–6. |
| Code inputs | `PlumeCore/Sources/StrokeKit/GeometryPool.swift`, `BrushKit/BrushDescriptor.swift`, `BrushKit/Resources/brushes.json` (85 descriptors, real Unity materials), `environments.json` (15 presets), `PlumeMath/AxisConvention.swift`, `project.yml`. |
| Upstream | `../TiltBrush` @ `c5fb867` (shaders, `.cginc`, `Support/GlTFShaders`, Sonic Ether bloom, `Config.cs`). |
| Task IDs | `RND-xx` core, `SHD-xx` shaders, `ENV-xx` environments/sky/lighting/content, `PRF-xx` performance, `SPK-02`/`SPK-03` spikes. Additional renderer spikes are `RND` tasks titled "Spike:" so they cannot collide with other specs' `SPK` numbers. |

`VERIFY(...)` marks an Apple API detail or behaviour that must be confirmed on Xcode 26 or on device. Every VERIFY is listed in §11.3 with the task that resolves it.

---

## 0. Summary of decisions in this spec

1. **One renderer, three hosts.** `PlumeRender` renders through a `ViewProvider` abstraction:
   - `CompositorViewProvider` on visionOS (layered + vertex amplification + foveation on device; dedicated or shared in the simulator);
   - `MTKViewProvider` for PlumeLab on macOS;
   - `OffscreenViewProvider` for golden images, thumbnails and tests (mono or stereo, optionally with a synthetic rasterization rate map).
2. **Shading happens in "TB room space"**: Unity left-handed axes, decimetres, exactly the space Unity called "world". `xf_CS`, light directions, eye positions and particle maths all live there, so HLSL ports line by line. The only reflection (`S = diag(1,1,-1)`) and the dm→m scale sit in the per-eye `clipFromTbRoom` matrix (§1).
3. **Vertex pulling with 4 stroke vertex families** (`stroke` 56 B, `strokeUV1` 72 B, `particle` 60 B, `hull` 40 B) plus `env` (44 B) for environment meshes. The family is a function constant, so one MSL function serves every family.
4. **GPU batch store** with append-only arenas per (canvas, material), index runs for undo/hide (no GPU writes), epoch-based reclamation (3 frames in flight) and background compaction. No per-stroke uniforms.
5. **Frame graph**: upload → (shadow, optional) → (selection mask) → **scene pass** (4× MSAA memoryless, reverse-Z, rate-mapped, amplified; tile resolve of integer tracking IDs and glow distance) → **bloom** (Sonic Ether "low quality" chain, ported exactly) → **composite** into the drawable (hard clip, gamma→linear, sRGB→P3, premultiply, mixed-immersion glow policy, depth) → present.
6. **Bloom parameters are taken from the shipped Tilt Brush prefab**, not guessed: `lowQuality = 1`, 4 octaves from ¼ res, each next octave ÷3, 1-tap bilinear downsample + 9-tap Gaussian (2 iterations after octave 0), composite `lerp(c, 0.3401·(0.5b0+0.6b1+0.6b2+0.45b3), e^0.05−1)`, then clip (§4.6).
7. **Immersion modes are first-class** (§5): MR (`.mixed`, default), VR (`.full`, Tilt Brush environment), Portal (`.progressive`). MR↔VR is a *seamless* cross-fade performed while the style is `.mixed`: fade the sky in to full opacity, then switch the style; the reverse for VR→MR. A close-and-reopen fallback preserves all state.
8. **All Tilt Brush environment content renders** (§6): environment meshes with lightmap UV2 through ported `EnvironmentDiffuse` / `EnvironmentDiffuseLightMap`, gradient and cubemap skies, reflection-cube IBL, `AmbientGrid`, and environment particles (AmbientDust and the others), using stateless GPU particles. Textures come from asset-catalog texture sets and cube texture sets (ASTC + mipmaps) under a fixed budget.
9. **Wrist palette contract** (§4.8): it draws in the MSAA scene pass with true reverse-Z depth (so `upperLimbVisibility` hand compositing is correct) and writes per-control tracking-area render values into a color attachment. A tile kernel resolves those values into `drawable.trackingAreasTextures` with a max filter.
10. **Corrections to the research** found while generating the brush table from the real materials:
    - ChromaticWave uses shader `Brush/Visualizer/RainbowTube`.
    - FlatDeprecated uses `DiffuseSingleSided`, not `DiffuseOpaqueSingleSided`.
    - MatteHull and ConcaveHull use `DiffuseDoubleSided`.
    - Icing uses `StandardSingleSided`.
    - Wire and UnlitHull use `Special/Unlit`.
    - WaveformTube and Wireframe are additive in the shader despite the `blendMode` in `brushes.json`. The pipeline follows the shader.
    - ADR 0003's claim that `S` flips winding is challenged in §1.3. This needs a one-line decision, made by test RND-22.

---

## 1. Spaces, units and the matrix chain

### 1.1 Spaces the renderer uses

| Space | Handedness / units | Used for | Notes |
|---|---|---|---|
| canvas | Unity LH, dm | Vertex data (`GeometryPool` output, packed as-is) | One per layer canvas (Open Brush layers), plus the selection canvas |
| TB scene | Unity LH, dm | `xf_CS` target (Unity `App.Scene`) | Scene pose = user navigation (grab/scale) |
| **TB room** | Unity LH, dm | **All shading** (Unity "world") | `tbRoomFromCanvas` = Unity `unity_ObjectToWorld` |
| world | visionOS RH, m | ARKit / CompositorServices; UI (palette) geometry | Origin = ARKit world origin |
| view / clip | RH, m; reverse-Z | Per-eye camera | From `drawable.views[i]` + `computeProjection` |

### 1.2 Matrix chain (built once per frame on the CPU, `simd_float4x4`)

```
worldFromTbRoom   = worldFromRoomAnchor · S · Scale(0.1)          // S = AxisConvention.unityToRealityKit
tbRoomFromScene   = scenePose.toMatrix()                          // Unity TrTransform (LH), = Tilt Brush xf_CS
tbRoomFromCanvas  = tbRoomFromScene · sceneFromCanvas[c]          // per canvas (layer), Unity "ObjectToWorld"
viewFromWorld[i]  = (originFromDevice · drawable.views[i].transform)⁻¹
clipFromWorld[i]  = drawable.computeProjection(convention: .rightUpBack, viewIndex: i) · viewFromWorld[i]
clipFromTbRoom[i] = clipFromWorld[i] · worldFromTbRoom            // the ONLY place S and 0.1 enter shading
```

- `worldFromRoomAnchor` is the pose of the sketch's room origin. It is a `WorldAnchor` owned by the app, so the painting stays put in the room (05 §4).
- Shaders compute `posTbRoom = tbRoomFromCanvas · posCanvas` and `clip = clipFromTbRoom[amp] · posTbRoom`.
- Normals: `nTbRoom = normalize((tbRoomFromCanvas · float4(n,0)).xyz)`. Canvas transforms are rotation + uniform scale (TrTransform), so no inverse-transpose is needed.
- Tangent `w` is used unchanged: all tangent-frame maths stays in LH TB room space, as in Unity.
- `ViewUniforms` also carries `eyePosTbRoom`, `centerEyePosTbRoom`, `centerEyeUpTbRoom` and `eyeForwardTbRoom`, all from `inverse(worldFromTbRoom)`.

### 1.3 Winding: ADR 0003 versus physics (decide in RND-22)

ADR 0003 says `S` mirrors winding, so pipelines must invert Unity's front face. That holds only if canvas coordinates were *reinterpreted* in RH space. Here, `S` is part of the transform to the same physical point, so the image the eye sees is physically identical to Unity's.

Worked example:
- In Unity, the camera at the origin looks down +Z. The triangle (0,1,5), (1,−1,5), (−1,−1,5) appears top → bottom-right → bottom-left, which is clockwise on screen, so it is a front face.
- Through `S` the same points are (0,1,−5), (1,−1,−5), (−1,−1,−5), seen by a camera looking down −Z. That is the same on-screen order, so it is still clockwise.

**Spec decision:**
- `BrushPipelineFactory.frontFacing(for:)` returns `.clockwise`, which is Unity's convention and Metal's default.
- `[[front_facing]]` replaces `VFACE > 0`, and `cross(dfdy(p), dfdx(p))` keeps the HLSL operand order.
- RND-22 renders FlatSingleSided (`280c0a7a`), Toon and Disco from the front and from behind. If the test contradicts this, flip the one function and amend ADR 0003; do not patch shaders individually.

---

## 2. Module and file plan

### 2.1 Package layout

```
Packages/PlumeRender/
├── Package.swift
├── Sources/
│   ├── PlumeShaderTypes/                      C target: structs shared by Swift and MSL
│   │   ├── include/PlumeShaderTypes.h         all GPU structs, binding indices, function-constant indices, static_asserts
│   │   └── PlumeShaderTypes.c                 empty TU (SwiftPM needs one source file)
│   └── PlumeRender/
│       ├── Core/
│       │   ├── RenderEngine.swift             owns device-level state; per-frame orchestration; inbox drain
│       │   ├── RenderLoop.swift               dedicated render thread; frame pacing; in-flight semaphore (3)
│       │   ├── RenderCommand.swift            Sendable inbox commands (model → render thread), Mutex-guarded queue
│       │   ├── RenderSettings.swift           quality, MSAA, bloom, policy, debug toggles (Codable, persisted)
│       │   ├── RenderDevice.swift             MTLDevice/queue/library loading (metallib or runtime-source fallback)
│       │   ├── FrameUniformsRing.swift        3-deep ring for Frame/View/Canvas uniforms; GPU timestamps
│       │   └── Epoch.swift                    frame epochs, completed-epoch tracking, deferred-release queue
│       ├── View/
│       │   ├── ViewProvider.swift             protocol + RenderTarget/RenderView/ViewLayout value types
│       │   ├── CompositorViewProvider.swift   #if os(visionOS): LayerRenderer frame state machine, drawables, poses, tracking areas, portal
│       │   ├── MTKViewProvider.swift          #if os(macOS): MTKView + orbit camera, optional stereo/side-by-side + synthetic rate map
│       │   └── OffscreenViewProvider.swift    textures you own; fixed cameras; readback to CGImage/PNG
│       ├── Pipelines/
│       │   ├── BrushPipelineFactory.swift     MTLFunctionConstantValues, blend presets, cull/winding, depth-stencil, async build, cache, binary archive
│       │   ├── BrushMaterialTable.swift       BrushDescriptor → MaterialSlot (uniforms + textures + PipelineKey per pass)
│       │   ├── ShaderCatalog.swift            Unity shader name → MSL function names, passes, family rules (the §3 mapping as data)
│       │   ├── RenderTargetLayout.swift       attachment formats/sample count/amplification: the key half of every PSO
│       │   └── PipelineArchive.swift          MTLBinaryArchive harvest/load (Caches dir), warm-up queue
│       ├── Geometry/
│       │   ├── VertexFamilies.swift           GeometryPool → packed family structs (the "VertexFamilies.swift" GeometryPool.swift refers to)
│       │   ├── GPUBatchStore.swift            arenas, subsets, runs, visibility, destroy, epoch reclamation
│       │   ├── ArenaCompactor.swift           background compaction + atomic swap at frame boundary
│       │   ├── LiveStrokeRing.swift           per-pointer, per-frame-slot buffers for strokes being drawn
│       │   └── Culling.swift                  stereo frustum vs arena/subset AABBs; distance LOD hooks
│       ├── Frame/
│       │   ├── FrameGraph.swift               ordered passes per mode; transient resource pool keyed by drawable size
│       │   ├── ScenePass.swift                buckets: opaque → cutout → env → sky → additive → env particles → overlay; tile resolve
│       │   ├── TileResolve.swift              imageblock resolve: tracking IDs (max), glow distance (min)
│       │   ├── BloomPass.swift                SE low-quality chain; physical or screen-space (rate-map aware) mode
│       │   ├── CompositePass.swift            drawable pass: bloom combine, clip, outline, EOTF, P3, premultiply, glow policy, depth, portal mask
│       │   ├── CompositePolicy.swift          per-mode policy values + interpolation for transitions
│       │   ├── SelectionOutlinePass.swift     ½-res mask of selected subsets, separable blur, outline inputs
│       │   └── ShadowPass.swift               optional light-0 shadow map (quality tier, M5)
│       ├── Environment/
│       │   ├── ImmersionTransitioner.swift    render-side mode state, cross-fade, policy blend (app's @MainActor ImmersionController drives it)
│       │   ├── LightRig.swift                 environment lights / passthrough preset → TB room space uniforms
│       │   ├── SkyRenderer.swift              gradient sky, cubemap skybox (rotation, tint, exposure), scene fade
│       │   ├── EnvironmentLibrary.swift       preset → meshes, textures, cubes, particles (lazy, cached)
│       │   ├── EnvironmentMeshStore.swift     .plumemesh loader into env-family buffers, submesh materials
│       │   ├── EnvironmentParticles.swift     stateless GPU particle systems from imported ParticleSystem params
│       │   └── IBLPrefilter.swift             GGX prefilter of reflection cubes into mips (compute), SH ambient (optional)
│       ├── Textures/
│       │   ├── TextureLibrary.swift           asset-catalog sets (MTKTextureLoader name:), KTX1 cubes, PNG fallback, LRU budget
│       │   └── SamplerCache.swift             wrap/filter/aniso per imported texture settings
│       ├── Audio/AudioTextures.swift          512×1 waveform, 256×1 FFT ring textures + beat uniforms
│       ├── UI/OverlayRenderer.swift           palette/pointer/cursor quads, SDF atlas, tracking-area render values
│       ├── Diagnostics/
│       │   ├── RenderSignposts.swift          OSSignposter intervals, GPU counter sampling per pass
│       │   ├── QualityGovernor.swift          dynamic quality ladder (§8.5)
│       │   └── ComplexityMeter.swift          Tilt-meter-style sketch cost
│       └── Shaders/                           .metal (compiled into default.metallib)
│           ├── TBBrush.h                      port of Brush.cginc (+ColorSpace, MobileSelection)
│           ├── TBParticles.h                  port of Particles.cginc
│           ├── TBNoise.h                      port of ThirdParty/Shaders/Noise.cginc (Ashima simplex, curl)
│           ├── TBLighting.h                   StandardSpecular emulation, Lambert, SH light 1, ambient, IBL
│           ├── TBFog.h                        exponential fog, mixed-mode fog-to-transparent
│           ├── TBVertexFetch.h                vertex pulling per family → BrushVertex
│           ├── TBCommon.h                     varyings, output structs (color, glowDist, trackingID), FC declarations
│           ├── UnlitBrush.metal  DiffuseBrush.metal  StandardBrush.metal  Emissive.metal
│           ├── Particles.metal  Hypercolor.metal  Disco.metal  LightWire.metal  Toon.metal
│           ├── Electricity.metal  HyperGrid.metal  NeonPulse.metal  DiamondHull.metal
│           ├── DanceFloor.metal  Faceted.metal  Wireframe.metal  Model.metal   (wave 8–9)
│           ├── Fallback.metal                 vs/fs_fallback: vertex color, used for any unported shader
│           ├── Environment.metal              env diffuse (+lightmap), black no-fog, AmbientGrid, emissive textured
│           ├── EnvParticles.metal             dust bokeh + additive particle systems
│           ├── Sky.metal                      gradient + cubemap sky
│           ├── Bloom.metal                    clamp/prefilter, downsample, 9-tap blur (compute)
│           ├── Composite.metal                fullscreen composite + mask/blur helpers
│           ├── TileResolve.metal              imageblock resolve kernels
│           ├── Selection.metal                mask, blur, outline
│           ├── IBL.metal                      cube prefilter
│           └── Overlay.metal                  UI/pointer shaders writing tracking IDs
└── Tests/PlumeRenderTests/
    ├── LayoutTests.swift                      MemoryLayout size/offset == header (every struct)
    ├── VertexFamilyTests.swift                packing round-trips per family from GeometryPool fixtures
    ├── BatchStoreTests.swift                  append/hide/destroy/reclaim/compact invariants (no GPU needed beyond buffers)
    ├── MaterialTableTests.swift               every brushes.json entry resolves to a pipeline key; params fall back correctly
    ├── PipelineBuildTests.swift               every PipelineKey compiles for each RenderTargetLayout (macOS GPU)
    ├── CompositeMathTests.swift               EOTF/P3/premultiply/glow policy against CPU reference
    └── OffscreenSmokeTests.swift              renders OneStroke.tilt offscreen; non-empty, no NaN
App/Plume/Rendering/
├── ImmersiveCanvasScene.swift                 ImmersiveSpace + CompositorLayer + immersionStyle binding + CompositorContent modifiers
├── PaintLayerConfiguration.swift              CompositorLayerConfiguration: formats, layout, foveation, tracking areas, stencil, quality (name per app-model spec)
├── RenderSession.swift                        app-lifetime owner of RenderEngine (survives space close/reopen)
├── ARKitPoseSource.swift                      WorldTrackingProvider device anchors; world-anchor for room origin
App/PlumeLab/
├── PlumeLabApp.swift, LabViewController.swift MTKView host, orbit camera, brush gallery, stereo/foveation emulation toggles
├── GoldenRunner.swift                         CLI front-end: `--render-goldens`, `--export-cameras` (renders via OffscreenViewProvider)
└── (golden harness QA-07 and `imagediff` QA-06 are owned by the QA spec)
```

### 2.2 `Package.swift`

```swift
// swift-tools-version:6.0
import PackageDescription
let package = Package(
  name: "PlumeRender",
  platforms: [.macOS("15.0"), .visionOS("26.0")],
  products: [.library(name: "PlumeRender", targets: ["PlumeRender"])],
  dependencies: [.package(path: "../PlumeCore")],
  targets: [
    .target(name: "PlumeShaderTypes"),
    .target(name: "PlumeRender",
            dependencies: ["PlumeShaderTypes",
                           .product(name: "PlumeMath", package: "PlumeCore"),
                           .product(name: "BrushKit", package: "PlumeCore"),
                           .product(name: "StrokeKit", package: "PlumeCore"),
                           .product(name: "TiltFormat", package: "PlumeCore")],
            resources: [.process("Shaders")],   // Xcode compiles .metal → default.metallib in Bundle.module
            swiftSettings: [.swiftLanguageMode(.v6)]),
    .testTarget(name: "PlumeRenderTests", dependencies: ["PlumeRender"]),
  ])
```

- `.metal` files include the shared header by relative path: `#include "../../PlumeShaderTypes/include/PlumeShaderTypes.h"`. `VERIFY(SwiftPM metal include resolution + default.metallib in Bundle.module under Xcode 26)`.
- **Command-line `swift test` does not compile Metal.** `RenderDevice.makeLibrary()` therefore tries `device.makeDefaultLibrary(bundle: .module)` first. If that fails, it concatenates the bundled `.metal` sources, inlines the headers, and calls `makeLibrary(source:options:)`.
  - This fallback is for development and tests only. Release builds assert that the metallib loaded.
  - CI runs the PlumeRender tests through `xcodebuild test -scheme PlumeRender -destination 'platform=macOS'`.

### 2.3 Shared header `PlumeShaderTypes.h` (byte offsets are normative)

```c
#pragma once
#ifdef __METAL_VERSION__
  #include <metal_stdlib>
  typedef metal::packed_float2 pl_packed_float2;  typedef metal::packed_float3 pl_packed_float3;
  typedef metal::packed_float4 pl_packed_float4;  typedef uchar4 pl_uchar4;
  typedef metal::float4 pl_float4;                typedef metal::float4x4 pl_float4x4;
  typedef uint pl_uint;
  #define PL_STATIC_ASSERT(c) static_assert(c, #c)
#else
  #include <simd/simd.h>
  #include <stdint.h>
  typedef struct { float x, y; } pl_packed_float2;      typedef struct { float x, y, z; } pl_packed_float3;
  typedef struct { float x, y, z, w; } pl_packed_float4; typedef struct { uint8_t r, g, b, a; } pl_uchar4;
  typedef simd_float4 pl_float4;                         typedef simd_float4x4 pl_float4x4;
  typedef uint32_t pl_uint;
  #define PL_STATIC_ASSERT(c) _Static_assert(c, #c)
#endif
```

`static_assert` with `sizeof` is valid MSL (C++14-based). `offsetof` in MSL is `VERIFY(MSL offsetof)`, so offsets are asserted on the C side (`#ifndef __METAL_VERSION__` block using `<stddef.h>`) and again in Swift `LayoutTests` with `MemoryLayout<T>.offset(of:)`.

**Vertex families** (vertex pulling: `device const PLStrokeVertex* v [[buffer(0)]]`; all 4-byte aligned):

| Struct | Offset: field | Size | Used by |
|---|---|---|---|
| `PLStrokeVertex` | 0 `packed_float3 position` (canvas, dm) · 12 `packed_float3 normal` · 24 `packed_float4 tangent` (w = handedness) · 40 `packed_float3 uv0` (z = width/radius/0) · 52 `uchar4 color` (sRGB-as-data RGBA8) | **56** | QuadStrip*, Flat (no offset), Tube, Spray |
| `PLStrokeUV1Vertex` | 0 `PLStrokeVertex base` · 56 `packed_float4 uv1` (xyz = vector offset, w = birth time or 0) | **72** | Flat with `m_bOffsetInTexcoord1` (DoubleTapered*, Electricity), MidpointPlusLifetimeSpray (HyperGrid, DanceFloor, WaveformParticles) |
| `PLParticleVertex` | 0 `packed_float3 corner` · 12 `packed_float3 center` (a *position*) · 24 `packed_float3 origin` (a *position*) · 36 `packed_float4 uv0` (u, v, rotation, birthTime; negative = preview) · 52 `uchar4 color` (a = seed) · 56 `uint corner` (0..3, low 2 bits) | **60** | GeniusParticles |
| `PLHullVertex` | 0 `packed_float3 position` · 12 `packed_float3 normal` · 24 `packed_float3 uv0` · 36 `uchar4 color` | **40** | Hull, ConcaveHull |
| `PLEnvVertex` | 0 `packed_float3 position` · 12 `packed_float3 normal` · 24 `packed_float2 uv0` · 32 `packed_float2 uv1` (lightmap) · 40 `uchar4 color` | **44** | Environment meshes |

The two "strokeUV1" layouts share one struct. That costs 4 B per vertex on 3 brushes and saves a whole family. Indices are always `uint32`, batch-global and rebased at append; `baseVertex` is always 0.

**Uniform blocks** (`constant`, natural 16-byte alignment, identical in C via simd types):

```c
typedef struct {            // buffer(1), one per frame                                   size 368
  pl_float4 time;           //   0  (t/20, t, 2t, 3t), t = seconds since sketch load (Unity _Time)
  pl_float4 beatOutput;     //  16  Reaktion 4-channel beat
  pl_float4 beatOutputAccum;//  32  (×0.02 as in VisualizerManager)
  pl_float4 audioVolume;    //  48
  pl_float4 peakBandLevels; //  64
  pl_float4x4 xf_CS;        //  80  tbRoomFromScene
  pl_float4x4 xf_I_CS;      // 144  sceneFromTbRoom
  pl_float4 fogColor;       // 208  rgb gamma
  pl_float4 fogParams;      // 224  x density per TB unit (already ÷ scene scale), y mode (0 off,1 color,2 to-transparent), z envFade, w sceneFade
  pl_float4 light0Dir;      // 240  TB room, unit vector surface→light (VERIFY sign, RND-22)
  pl_float4 light0Color;    // 256  rgb = color·intensity (gamma), w = shadow strength
  pl_float4 light1Dir;      // 272
  pl_float4 light1Color;    // 288
  pl_float4 ambientColor;   // 304
  pl_float4 reflection;     // 320  x intensity, y mip count, z/w 0
  pl_float4 gazeOrigin;     // 336  _WorldSpaceRootCameraPosition (TB room); w = _GeniusParticlePreviewLifetime
  pl_float4 lod;            // 352  x particle density 0..1, y audio active, z immersion amount, w reserved
} PLFrameUniforms;          PL_STATIC_ASSERT(sizeof(PLFrameUniforms) == 368);

typedef struct {            // buffer(2), array[2] indexed by [[amplification_id]] (+ pass eye offset)  size 240
  pl_float4x4 clipFromTbRoom;      //   0
  pl_float4x4 clipFromWorld;       //  64  UI / pointers (world-space geometry)
  pl_float4 eyePosTbRoom;          // 128
  pl_float4 centerEyePosTbRoom;    // 144  particle billboards: both eyes face the centre eye (02 §4.1 J)
  pl_float4 centerEyeUpTbRoom;     // 160
  pl_float4 eyeForwardTbRoom;      // 176  fog depth
  pl_float4 selectionColor;        // 192  per-eye hue-cycled color (SelectionEffect.cs:99-106)
  pl_float4 depthParams;           // 208  x near m, y far m, z P[2][2], w P[3][2] (view depth −z_view → reverse-Z)
  pl_float4 viewport;              // 224  physical texels x, y, w, h
} PLViewUniforms;           PL_STATIC_ASSERT(sizeof(PLViewUniforms) == 240);

typedef struct {            // buffer(3), per canvas (layer / selection / env)            size 208
  pl_float4x4 tbRoomFromCanvas;    //   0  unity_ObjectToWorld
  pl_float4x4 canvasFromTbRoom;    //  64  unity_WorldToObject
  pl_float4x4 normalTbRoomFromCanvas; // 128 rotation part (uniform scale)
  pl_float4 params;                // 192  x canvas scale, y selectionMix (0 | 0.5), z highlightMix, w layer opacity
} PLCanvasUniforms;         PL_STATIC_ASSERT(sizeof(PLCanvasUniforms) == 208);

typedef struct {            // buffer(4), one per MaterialSlot, in one shared buffer       size 176
  pl_float4 color;          //   0 _Color
  pl_float4 specColor;      //  16 _SpecColor
  pl_float4 tintColor;      //  32 _TintColor
  pl_float4 scrollDistance; //  48 _ScrollDistance
  pl_float4 waveformIntensity; // 64 _WaveformIntensity
  float shininess;          //  80
  float cutoff;             //  84
  float emissionGain;       //  88
  float scroll1;            //  92
  float scroll2;            //  96
  float emissionScroll1;    // 100
  float emissionScroll2;    // 104
  float displacementIntensity; // 108
  float scrollRate;         // 112
  float scrollJitterIntensity; // 116
  float scrollJitterFrequency; // 120
  float spreadRate;         // 124
  float sparkleRate;        // 128
  float speed;              // 132
  float waveformFreq;       // 136
  float baseGain;           // 140
  float outlineMax;         // 144
  float mipScale;           // 148  A2C sharpening (_MipScale, mobile Standard path)
  pl_uint beatChannel;      // 152  0..3 (SoftHighlighter z=2, VelvetInk w=3)
  pl_uint flags;            // 156
  pl_float4 mainTexelSize;  // 160  (1/w, 1/h, w, h)
} PLMaterialUniforms;       PL_STATIC_ASSERT(sizeof(PLMaterialUniforms) == 176);

typedef struct {            // fragment buffer(1) in the composite pass                   size 96
  pl_float4 bloomWeights;   //   0 (0.5, 0.6, 0.6, 0.45) · 0.3401
  float bloomIntensity;     //  16 (e^0.05 − 1) · mode scale
  float glowAlphaGain;      //  20
  float glowAlphaMax;       //  24
  float glowCoreThreshold;  //  28 luma above which glow pixels get depth
  pl_uint glowAlphaMode;    //  32 0 none, 1 epsilon, 2 luminance
  pl_uint glowDepthMode;    //  36 0 none, 1 cores, 2 cores+halos
  pl_uint immersionMode;    //  40 0 mixed, 1 full, 2 progressive
  float envOpacity;         //  44 cross-fade (sky/env alpha)
  pl_float4 projZ[2];       //  48 per eye (P22, P32, near, far)
  pl_float4 outlineColor;   //  80
} PLCompositeUniforms;      PL_STATIC_ASSERT(sizeof(PLCompositeUniforms) == 96);

typedef struct { pl_uint trackingValue; float opacity; float sdfSoftness; float pad; } PLOverlayDraw; // 16
```

**Buffer-offset rule.** Every uniform block bound by offset (ring slots, per-eye `PLViewUniforms` in dedicated layout, `PLCanvasUniforms`, `PLMaterialUniforms` slots) uses a **256-byte stride**. The simulator's Metal device requires constant-buffer offsets aligned to 256 B (QA spec F4); on device the padding is harmless.

**Binding table** (`enum PLBinding` in the header):

| Index | Vertex stage | Fragment stage |
|---|---|---|
| buffer 0 | vertices (family struct array) | — |
| buffer 1 | `PLFrameUniforms` | `PLFrameUniforms` |
| buffer 2 | `PLViewUniforms[2]` | `PLViewUniforms[2]` |
| buffer 3 | `PLCanvasUniforms` | `PLCanvasUniforms` |
| buffer 4 | `PLMaterialUniforms` | `PLMaterialUniforms` |
| buffer 5 | per-draw (`PLOverlayDraw`, pass index) | per-draw |
| texture 0–2 | — | MainTex, BumpMap, AlphaMask/SecondaryTex |
| texture 3–4 | waveform 512×1, FFT 256×1 | same (VS reads audio in Electricity, Embers, Dots, Disco, Toon) |
| texture 5 | — | reflection cube (prefiltered) |
| texture 6–7 | — | shadow map; lightmap (env) |
| sampler 0–2 | linear-clamp (audio) | material sampler, linear-clamp, cube trilinear |

**Function constants** (`[[function_constant(n)]]`; set by `BrushPipelineFactory`):

| # | Name | Type | Meaning | Table abbrev. |
|---|---|---|---|---|
| 0 | `FC_FAMILY` | ushort | 0 stroke, 1 strokeUV1, 2 particle, 3 hull, 4 env | Family column |
| 1 | `FC_DOUBLE_SIDED` | bool | flip normal with `[[front_facing]]` (VFACE) | `DS` |
| 2 | `FC_CUTOUT` | bool | alpha test against `_Cutoff` | `CUT` |
| 3 | `FC_ALPHA_TO_COVERAGE` | bool | with MSAA: output sharpened coverage alpha instead of `discard` | (factory) |
| 4 | `FC_HAS_MAIN_TEX` | bool | sample MainTex (else white) | `TEX` |
| 5 | `FC_HAS_BUMP` | bool | tangent-space normal map | `BUMP` |
| 6 | `FC_AUDIO` | bool | `AUDIO_REACTIVE` code paths | `AUD` |
| 7 | `FC_FOG` | bool | the Unity shader participated in fog | `FOG` |
| 8 | `FC_PASS` | ushort | multi-pass index (Toon 0/1, Electricity 0/1/2) | `PASS=` |
| 9 | `FC_TRACKING_OUT` | bool | layout has a tracking attachment; opaque writes 0, overlay writes its value | (layout) |
| 10 | `FC_GLOW_OUT` | bool | additive writes glow view depth −z_view in m (min-blend) | (layout) |
| 11 | `FC_LIGHTMAP` | bool | env: multiply by 2·lightmap(uv1) | (env) |
| 12 | `FC_SHADOWS` | bool | receives light-0 shadow map | (M5) |
| 13 | `FC_MANUAL_OETF` | bool | composite encodes sRGB/P3 transfer itself (non-`_srgb` drawable, e.g. simulator) | (composite) |

Selection tint is **not** a function constant. It is a per-draw coherent branch on `PLCanvasUniforms.params.y`, which halves the pipeline count.

### 2.4 Swift API sketches

```swift
// MARK: View abstraction ------------------------------------------------------------
public enum ViewLayout: Sendable, Equatable { case layered(views: Int), dedicated(views: Int), shared(views: Int), mono }
public struct RenderView: Sendable {
  public var viewFromWorld: simd_float4x4, projection: simd_float4x4   // projection is reverse-Z
  public var viewport: MTLViewport, sliceIndex: Int, textureIndex: Int
}
public struct RenderTarget {                                // one drawable (or offscreen frame)
  public let color: [MTLTexture], depth: [MTLTexture], trackingAreas: [MTLTexture]
  public let rateMaps: [MTLRasterizationRateMap]           // empty when foveation is off
  public let views: [RenderView], layout: ViewLayout
  public let presentationTime: TimeInterval, isCapture: Bool
  public let portal: PortalMask?                            // progressive only (wraps RenderContext)
  public let addTrackingArea: ((UInt64) -> UInt16)?         // returns render value
  public let encodePresent: (MTLCommandBuffer) -> Void
}
public protocol ViewProvider: AnyObject {
  var configuration: ViewConfiguration { get }             // formats, sample counts, layout, foveation, tracking format
  func nextFrame() -> ProvidedFrame?                        // nil = invalidated, stop loop
}
public protocol ProvidedFrame: AnyObject {
  var timing: FrameTiming { get }                           // optimalInputTime, presentationTime, trackableAnchorTime
  func beginUpdate(); func endUpdate()
  func waitUntilOptimalInput()
  func beginSubmission() -> [RenderTarget]                  // CS: startSubmission + queryDrawables + device anchor
  func endSubmission()
}
#if os(visionOS)
public final class CompositorViewProvider: ViewProvider {   // import CompositorServices, ARKit
  public init(layerRenderer: LayerRenderer,
              deviceAnchor: @escaping @Sendable (TimeInterval) -> DeviceAnchor?,
              trackingAreaFormat: MTLPixelFormat?)
  public var onImmersionStateChange: ((ImmersionState) -> Void)?
}
#endif
public final class OffscreenViewProvider: ViewProvider {
  public init(device: MTLDevice, size: SIMD2<Int>, stereo: Bool, syntheticFoveation: FoveationEmulation?)
  public func setCameras(_ cams: [CameraPose])              // TB room or world space, FOV
  public func readback(slice: Int) -> CGImage
}

// MARK: Engine -----------------------------------------------------------------------
public final class RenderEngine: @unchecked Sendable {      // all mutation on the render thread
  public init(device: MTLDevice, catalog: BrushCatalog, environments: [EnvironmentPreset],
              textures: TextureSource, settings: RenderSettings) throws
  public let inbox: RenderInbox                             // Mutex<[RenderCommand]>; any thread
  public var liveStrokeSource: LiveStrokeSource?            // called after waitUntilOptimalInput
  public func run(on provider: ViewProvider, isCancelled: @escaping @Sendable () -> Bool)
  public func renderOnce(on provider: ViewProvider)         // tests, goldens, thumbnails
}
public enum RenderCommand: Sendable {
  case resetSketch(SketchRenderInfo)                        // canvases, environment, scene pose, lights
  case appendStrokes([PackedStroke])                        // file order preserved
  case setVisibility([StrokeKey], Bool)                     // undo/redo/hide
  case destroy([StrokeKey])
  case setCanvasPose(CanvasID, TrTransform), setScenePose(TrTransform), setRoomAnchor(simd_float4x4)
  case setSelection(Set<StrokeKey>, canvasPose: TrTransform?), bakeSelection(TrTransform)
  case setEnvironment(UUID, transition: Duration), setLights(LightRigValues)
  case setImmersion(ImmersionRequest), setPolicy(CompositePolicy), setQuality(QualityOverride?)
  case audioFrame(AudioFrame)
}
public protocol LiveStrokeSource: AnyObject {               // owned by the app's stroke controller, render-thread confined
  func updateLiveStrokes(trackableAnchorTime: TimeInterval) -> [LiveStrokeMesh]  // ≤ 4 (symmetry)
}

// MARK: Pipelines --------------------------------------------------------------------
public struct PipelineKey: Hashable, Sendable {
  var vertexFunction: String, fragmentFunction: String
  var family: VertexFamily, constants: BrushConstants       // DS/CUT/TEX/BUMP/AUD/FOG/PASS
  var blend: BlendPreset, cull: MTLCullMode, depthWrite: Bool, bucket: DrawBucket
}
public enum BlendPreset: Sendable { case opaque, addOne, addSrcAlpha, oneSrcAlpha, premultipliedAlpha }
final class BrushPipelineFactory {
  init(device: MTLDevice, library: MTLLibrary, archive: PipelineArchive?)
  static func frontFacing(for key: PipelineKey) -> MTLWinding          // §1.3, single source of truth
  func pipeline(_ key: PipelineKey, layout: RenderTargetLayout) -> MTLRenderPipelineState?   // nil while compiling → fallback PSO
  func depthState(_ key: PipelineKey, portal: PortalStencil) -> MTLDepthStencilState
  func warm(_ keys: some Sequence<PipelineKey>, layout: RenderTargetLayout, priority: TaskPriority)
}
struct RenderTargetLayout: Hashable {
  var sampleCount: Int                                       // 4 device, 1 simulator fallback
  var color0: MTLPixelFormat = .rgba16Float                  // HDR scene
  var glow: MTLPixelFormat?                                  // .r16Float when composite policy needs glow depth
  var tracking: MTLPixelFormat?                              // .r8Uint / .r16Uint when hover is configured
  var depthStencil: MTLPixelFormat = .depth32Float_stencil8
  var amplification: Int                                     // 2 layered/shared, 1 dedicated/mono
}
struct MaterialSlot: Sendable { let index: UInt32; let passes: [PipelineKey]; let textures: BrushTextures; let uniforms: PLMaterialUniforms }
final class BrushMaterialTable {
  init(catalog: BrushCatalog, shaders: ShaderCatalog, textures: TextureLibrary)
  func slot(for guid: UUID) -> MaterialSlot                  // resolves supersede chain; unknown → fallback slot
  // Param resolution order: material.floats/colors → export.floatParams/vectorParams/colorParams → shader Properties default.
}

// MARK: Batches ----------------------------------------------------------------------
public struct StrokeKey: Hashable, Sendable { public let raw: UInt64 }
public struct PackedStroke: Sendable {
  public let key: StrokeKey, canvas: CanvasID, brush: UUID, family: VertexFamily
  public let vertices: [UInt8]   // family structs, tightly packed
  public let indices: [UInt32]   // local (0-based)
  public let boundsCanvas: AABB, vertexCount: Int
}
final class GPUBatchStore {
  struct Policy { var initialVertices = 65_536; var maxVerticesPerArena = 1 << 20; var indexToVertexRatio = 6
                  var compactDeadFraction = 0.30; var compactMaxRuns = 8 }
  init(device: MTLDevice, policy: Policy = .init())
  func append(_ s: PackedStroke, material: MaterialSlot) throws   // memcpy into the tail; never touches published ranges
  func setVisible(_ keys: [StrokeKey], _ visible: Bool)           // flips subset state, rebuilds runs: no GPU write
  func destroy(_ keys: [StrokeKey], epoch: UInt64)                // dead; space reclaimed when completedEpoch ≥ epoch
  func reclaim(completedEpoch: UInt64)                            // tail truncation, release retired buffers
  func scheduleCompaction(epoch: UInt64) -> CompactionJob?        // background; swap via `adopt`
  func adopt(_ result: CompactionResult, epoch: UInt64)
  func snapshot(cull: StereoFrustum, lod: LODState) -> BatchSnapshot   // immutable, value type
}
struct IndexRun { var firstIndex: UInt32; var count: UInt32 }
struct ArenaDraw { let vertexBuffer: MTLBuffer; let indexBuffer: MTLBuffer; let runs: ArraySlice<IndexRun>
                   let material: MaterialSlot; let canvas: CanvasID; let bucket: DrawBucket }
final class LiveStrokeRing {
  init(device: MTLDevice, pointers: Int = 4, slots: Int = 3, initialVertices: Int = 16_384)  // grows per slot on demand
  func write(_ m: LiveStrokeMesh, pointer: Int, slot: Int) -> ArenaDraw
}

// MARK: Passes -----------------------------------------------------------------------
protocol FramePass { var label: StaticString { get }; func encode(_ f: inout FrameContext, _ cmd: MTLCommandBuffer) }
final class FrameGraph { func build(for mode: ImmersionState, settings: RenderSettings) -> [FramePass]
                         func transient(_ d: TransientDesc) -> MTLTexture }   // pooled by drawable size/format
final class BloomPass: FramePass {
  struct Settings: Sendable, Equatable {
    var intensity: Float = expm1(0.05)    // SE: exp(bloomIntensity) − 1, bloomIntensity = 0.05 (VrSystem.prefab)
    var octaves = 4, octaveDivisor = 3, firstDivisor = 4
    var weights = SIMD4<Float>(0.5, 0.6, 0.6, 0.45), normalization: Float = 0.3401
    var space: BloomSpace = .physical     // .screen = rate-map-aware (SPK-03 decides default)
    var octave0DegreesPerTexel: Float = 0.29   // screen mode: Vive-era ¼-res texel angle; VERIFY vs captures
  }
}
struct CompositePolicy: Sendable, Equatable {
  enum GlowAlpha: Sendable, Equatable { case none, epsilon(Float), luminance(gain: Float, max: Float) }
  enum GlowDepth: Sendable, Equatable { case none, cores(lumaThreshold: Float), coresAndHalos(lumaThreshold: Float) }
  var glowAlpha: GlowAlpha, glowDepth: GlowDepth, bloomScale: Float, fog: FogPolicy, dimSurroundings: Bool
  static let vr: Self; static let mrDefault: Self         // values in §5.3; mrDefault fixed by SPK-02
  func blended(to other: Self, t: Float) -> Self          // used during transitions
}
```

### 2.5 Threading and ownership

| Context | Owns | Talks to the renderer via |
|---|---|---|
| Main actor (SwiftUI, `onSpatialEvent`, `onImmersionChange`) | AppModel, SketchModel commands | `engine.inbox.post(...)`; immersion state through an atomic in `CompositorViewProvider` |
| Load tasks (`withTaskGroup`, ~256 strokes per task) | `StrokeGenerator.regenerate` + `VertexFamilies.pack` | `.appendStrokes` in file order (a single consumer reorders by sequence number) |
| **Render thread** (`Thread`, QoS `.userInteractive`, never the main actor) | `RenderEngine`, `GPUBatchStore`, factories, live builders through `LiveStrokeSource` | drains `inbox` at `beginUpdate`, with a per-frame append budget of 1.5 ms |
| Compaction task (utility QoS) | copies of arena data | `CompactionResult` posted back; adopted at a frame boundary |
| GPU completion handlers | — | `Epoch.markCompleted(epoch)` (atomic) |

`RenderSession` (app) owns the `RenderEngine` for the app's lifetime. A `CompositorLayer` closure only creates a `CompositorViewProvider` and calls `engine.run(on:)`. This is what makes the close-and-reopen fallback (§5.4) cheap: batches, textures and pipelines survive.

---

## 3. Brush → pipeline mapping (all 85 descriptors in `brushes.json`)

This table was generated by a throwaway script, run with `python3 -I` and not committed. It joins `brushes.json` (`material.shader`, `material.shaderFile`, textures, `material.floats/colors`, geometry class and params, flags) with the **desktop SubShader** of each referenced upstream `.shader`: Queue, Blend, Cull, ZWrite, surface lighting model, alpha test, multi-pass, and feature use (`_Time`, audio globals, VFACE, derivatives, curl, `xf_CS`, fog). The params column is the shader's `Properties` intersected with the material values. `ShaderCatalog.swift` encodes the same mapping as data, and `MaterialTableTests` asserts that every row resolves.

**Legend.**
- **Brush flags.** `S` shipping, `X` experimental, `P` Poly or environment template. `↑` means this descriptor supersedes an older GUID: the double-sided "looksIdentical" upgrade of the single-sided compat version.
- **Unity shader.** The `Brush/` prefix is dropped, and `Sp/`, `Vis/` and `Pt/` stand for `Special/`, `Visualizer/` and `Particle/`.
- **Family.** See §2.3.
- **Blend presets.**

  | Preset | RGB factors | Alpha factors |
  |---|---|---|
  | `opaque` | none | alpha written as coverage, 1 |
  | `addOne` | one, one, add | zero, one |
  | `addSrcA` | srcAlpha, one | zero, one |
  | `oneSrcA` | one, srcAlpha | zero, one |
  | `premulAlpha` | one, 1−srcA | one, 1−srcA |

  - Unity's `BlendOp Add, Min` and `ColorMask RGB` existed only for the RGBA8 HDR encoding. They are dropped, because additive strokes never touch destination alpha (the mixed-immersion policy in §4.7 owns alpha).
- **ZW** is depth write. Depth testing is always on: reverse-Z, `greaterEqual`.
- **Bucket** is the scene-pass draw order (§4.4).
- **FCs** are function constants (§2.3).
  - `(CUT→off)`: the Unity shader alpha-tests, but this brush has no MainTex and its vertex alpha can never fall below `_Cutoff`, so the factory demotes it to opaque to keep hidden-surface removal.
  - `FC_ALPHA_TO_COVERAGE` is added by the factory to every `CUT` pipeline when the sample count is greater than 1.
- **Textures** come from `material.textures` (the Icon is UI only).

**Unlit family (wave 1)**: 8 descriptors

| GUID | Brush | Unity shader | MSL vertex / fragment | Family | Blend | Cull | ZW | Bucket | FCs | Textures | Params (material.floats/colors) |
|---|---|---|---|---|---|---|---|---|---|---|---|
| `700f3aa8-9a7c-2384-8b8a-ea028905dd8c` | CelVinyl S | Sp/CelVinyl | `vs_unlit` / `fs_celvinyl` | stroke | opaque | Off | on | cutout | CUT TEX FOG | MainTex | Color=(1,1,1,1), Cutoff=0.554 |
| `0d3889f3-3ede-470c-8af4-de4813306126` | DoubleTaperedMarker S | Sp/DoubleTaperedMarker | `vs_double_tapered` / `fs_unlit` | strokeUV1 | opaque | Off | on | opaque | FOG | — | — |
| `d1d991f2-e7a0-4cf1-b328-f57e915e6260` | DotMarker S | Sp/Unlit | `vs_unlit` / `fs_unlit` | stroke | opaque | Off | on | cutout | CUT TEX FOG | MainTex | Cutoff=0.5 |
| `429ed64a-4e97-4466-84d3-145a861ef684` | Marker S | Sp/Unlit | `vs_unlit` / `fs_unlit` | stroke | opaque | Off | on | cutout | CUT TEX FOG | MainTex | Cutoff=0.067 |
| `0077f88c-d93a-42f3-b59b-b31c50cdb414` | Taffy S | Sp/Unlit | `vs_unlit` / `fs_unlit` | stroke | opaque | Off | on | cutout | CUT TEX FOG | MainTex | Cutoff=0.5 |
| `d90c6ad8-af0f-4b54-b422-e0f92abe1b3c` | TaperedMarker S↑ | Sp/Unlit | `vs_unlit` / `fs_unlit` | stroke | opaque | Off | on | cutout | CUT TEX FOG | MainTex | Cutoff=0.067 |
| `a8fea537-da7c-4d4b-817f-24f074725d6d` | UnlitHull S | Sp/Unlit | `vs_unlit` / `fs_unlit` | hull | opaque | Off | on | opaque | (CUT→off) FOG | — | Cutoff=0.5 |
| `4391385a-cf83-4396-9e33-31e4e4930b27` | Wire S | Sp/Unlit | `vs_unlit` / `fs_unlit` | stroke | opaque | Off | on | opaque | (CUT→off) FOG | — | Cutoff=0.067 |

**Lambert family (wave 2)**: 17 descriptors

| GUID | Brush | Unity shader | MSL vertex / fragment | Family | Blend | Cull | ZW | Bucket | FCs | Textures | Params (material.floats/colors) |
|---|---|---|---|---|---|---|---|---|---|---|---|
| `1161af82-50cf-47db-9706-0c3576d43c43` | CoarseBristles S↑ | DiffuseDoubleSided | `vs_diffuse` / `fs_diffuse` | stroke | opaque | Off | on | cutout | DS CUT TEX FOG | MainTex | Color=(1,1,1,1), Cutoff=0.25 |
| `7ae1f880-a517-44a0-99f9-1cab654498c6` | ConcaveHull X | DiffuseDoubleSided | `vs_diffuse` / `fs_diffuse` | hull | opaque | Off | on | opaque | DS (CUT→off) FOG | — | Color=(1,1,1,1), Cutoff=0.5 |
| `79348357-432d-4746-8e29-0e25c112e3aa` | MatteHull S | DiffuseDoubleSided | `vs_diffuse` / `fs_diffuse` | hull | opaque | Off | on | opaque | DS (CUT→off) FOG | — | Color=(1,1,1,1), Cutoff=0.5 |
| `8dc4a70c-d558-4efd-a5ed-d4e860f40dc3` | Splatter S↑ | DiffuseDoubleSided | `vs_diffuse` / `fs_diffuse` | stroke | opaque | Off | on | cutout | DS CUT TEX FOG | MainTex | Color=(1,1,1,1), Cutoff=0.2 |
| `b468c1fb-f254-41ed-8ec9-57030bc5660c` | TaperedFlat S↑ | DiffuseDoubleSided | `vs_diffuse` / `fs_diffuse` | stroke | opaque | Off | on | cutout | DS CUT TEX FOG | MainTex | Color=(1,1,1,1), Cutoff=0.067 |
| `2d35bcf0-e4d8-452c-97b1-3311be063130` | Flat S↑ | DiffuseOpaqueDoubleSided | `vs_diffuse` / `fs_diffuse` | stroke | opaque | Off | on | opaque | DS FOG | — | Color=(1,1,1,1) |
| `0ad58bbd-42bc-484e-ad9a-b61036ff4ce7` | EnvironmentDiffuse P | DiffuseOpaqueSingleSided | `vs_diffuse` / `fs_diffuse` | model | opaque | Back | on | opaque | FOG | — | Color=(1,1,1,1) |
| `d01d9d6c-9a61-4aba-8146-5891fafb013b` | EnvironmentDiffuseLightMap P | DiffuseOpaqueSingleSided | `vs_diffuse` / `fs_diffuse` | model | opaque | Back | on | opaque | FOG | — | Color=(1,1,1,1) |
| `280c0a7a-aad8-416c-a7d2-df63d129ca70` | Flat S↑ | DiffuseOpaqueSingleSided | `vs_diffuse` / `fs_diffuse` | stroke | opaque | Back | on | opaque | FOG | — | Color=(1,1,1,1) |
| `d381e0f5-3def-4a0d-8853-31e9200bcbda` | Lofted S | DiffuseOpaqueSingleSided | `vs_diffuse` / `fs_diffuse` | stroke | opaque | Back | on | opaque | FOG | — | Color=(1,1,1,1) |
| `cf7f0059-7aeb-53a4-2b67-c83d863a9ffa` | Spikes S | DiffuseOpaqueSingleSided | `vs_diffuse` / `fs_diffuse` | stroke | opaque | Back | on | opaque | FOG | — | Color=(1,1,1,1) |
| `79168f10-6961-464a-8be1-57ed364c5600` | CoarseBristles S | DiffuseSingleSided | `vs_diffuse` / `fs_diffuse` | stroke | opaque | Back | on | cutout | CUT TEX FOG | MainTex | Color=(1,1,1,1), Cutoff=0.25 |
| `55303bc4-c749-4a72-98d9-d23e68e76e18` | FlatDeprecated S | DiffuseSingleSided | `vs_diffuse` / `fs_diffuse` | stroke | opaque | Back | on | opaque | (CUT→off) FOG | — | Color=(1,1,1,1), Cutoff=0.5 |
| `7a1c8107-50c5-4b70-9a39-421576d6617e` | Splatter S | DiffuseSingleSided | `vs_diffuse` / `fs_diffuse` | stroke | opaque | Back | on | cutout | CUT TEX FOG | MainTex | Color=(1,1,1,1), Cutoff=0.2 |
| `c8ccb53d-ae13-45ef-8afb-b730d81394eb` | TaperedFlat S | DiffuseSingleSided | `vs_diffuse` / `fs_diffuse` | stroke | opaque | Back | on | cutout | CUT TEX FOG | MainTex | Color=(1,1,1,1), Cutoff=0.067 |
| `1a26b8c0-8a07-4f8a-9fac-d2ef36e0cad0` | TaperedMarker_Flat S | DiffuseSingleSided | `vs_diffuse` / `fs_diffuse` | stroke | opaque | Back | on | cutout | CUT TEX FOG | MainTex | Color=(1,1,1,1), Cutoff=0.5 |
| `0d3889f3-3ede-470c-8af4-f44813306126` | DoubleTaperedFlat S | Sp/DiffuseNoTextureDoubleSided | `vs_double_tapered` / `fs_diffuse` | strokeUV1 | opaque | Off | on | opaque | DS FOG | — | Color=(1,1,1,1) |

**StandardSpecular family (wave 3)**: 20 descriptors

| GUID | Brush | Unity shader | MSL vertex / fragment | Family | Blend | Cull | ZW | Bucket | FCs | Textures | Params (material.floats/colors) |
|---|---|---|---|---|---|---|---|---|---|---|---|
| `e0abbc80-0f80-e854-4970-8924a0863dcc` | Petal S | Sp/Petal | `vs_standard` / `fs_petal` | stroke | opaque | Off | on | opaque | DS FOG | — | SpecColor=(0,0,0,0), Shininess=0.01 |
| `5347acf0-a8e2-47b6-8346-30c70719d763` | WigglyGraphite S↑ | Sp/WigglyGraphiteDoubleSided | `vs_standard` / `fs_wiggly_graphite` | stroke | opaque | Off | on | cutout | DS CUT TEX AUD FOG | MainTex | Cutoff=0.5 |
| `e814fef1-97fd-7194-4a2f-50c2bb918be2` | WigglyGraphite S | Sp/WigglyGraphiteSingleSided | `vs_standard` / `fs_wiggly_graphite` | stroke | opaque | Back | on | cutout | CUT TEX FOG | MainTex | Cutoff=0.5 |
| `d0262945-853c-4481-9cbd-88586bed93cb` | DuctTape S↑ | StandardDoubleSided | `vs_standard` / `fs_standard` | stroke | opaque | Off | on | cutout | DS CUT TEX BUMP FOG | BumpMap MainTex | Color=(0.705882,0.705882,0.705882,1), SpecColor=(0.537255,0.537255,0.537255,1), Shininess=0.414, Cutoff=0.2 |
| `f5c336cf-5108-4b40-ade9-c687504385ab` | Ink S↑ | StandardDoubleSided | `vs_standard` / `fs_standard` | stroke | opaque | Off | on | cutout | DS CUT TEX BUMP FOG | BumpMap MainTex | Color=(1,1,1,1), SpecColor=(0.235294,0.235294,0.235294,1), Shininess=0.4, Cutoff=0.5 |
| `4a76a27a-44d8-4bfe-9a8c-713749a499b0` | Leaves X↑ | StandardDoubleSided | `vs_standard` / `fs_standard` | stroke | opaque | Off | on | cutout | DS CUT TEX BUMP FOG | BumpMap MainTex | Color=(1,1,1,1), SpecColor=(0,0,0,0), Shininess=0.395, Cutoff=0.5 |
| `f72ec0e7-a844-4e38-82e3-140c44772699` | OilPaint S↑ | StandardDoubleSided | `vs_standard` / `fs_standard` | stroke | opaque | Off | on | cutout | DS CUT TEX BUMP FOG | BumpMap MainTex | Color=(1,1,1,1), SpecColor=(0.235294,0.235294,0.235294,1), Shininess=0.4, Cutoff=0.5 |
| `f1114e2e-eb8d-4fde-915a-6e653b54e9f5` | Paper S↑ | StandardDoubleSided | `vs_standard` / `fs_standard` | stroke | opaque | Off | on | cutout | DS CUT TEX BUMP FOG | BumpMap MainTex | Color=(1,1,1,1), SpecColor=(0.141176,0.141176,0.141176,1), Shininess=0.145, Cutoff=0.16 |
| `faaa4d44-fcfb-4177-96be-753ac0421ba3` | ShinyHull S | StandardDoubleSided | `vs_standard` / `fs_standard` | hull | opaque | Off | on | opaque | DS (CUT→off) FOG | — | Color=(1,1,1,1), SpecColor=(0.198529,0.198529,0.198529,0), Shininess=0.743, Cutoff=0.5 |
| `75b32cf0-fdd6-4d89-a64b-e2a00b247b0f` | ThickPaint S↑ | StandardDoubleSided | `vs_standard` / `fs_standard` | stroke | opaque | Off | on | cutout | DS CUT TEX BUMP FOG | BumpMap MainTex | Color=(1,1,1,1), SpecColor=(0.235294,0.235294,0.235294,1), Shininess=0.4, Cutoff=0.5 |
| `b67c0e81-ce6d-40a8-aeb0-ef036b081aa3` | WetPaint S↑ | StandardDoubleSided | `vs_standard` / `fs_standard` | stroke | opaque | Off | on | cutout | DS CUT TEX BUMP FOG | BumpMap MainTex | Color=(1,1,1,1), SpecColor=(0.139706,0.139706,0.139706,0), Shininess=0.85, Cutoff=0.3 |
| `3ca16e2f-bdcd-4da2-8631-dcef342f40f1` | DuctTape S | StandardSingleSided | `vs_standard` / `fs_standard` | stroke | opaque | Back | on | cutout | CUT TEX BUMP FOG | BumpMap MainTex | Color=(0.705882,0.705882,0.705882,1), SpecColor=(0.537255,0.537255,0.537255,1), Shininess=0.414, Cutoff=0.2 |
| `693339f7-6fe1-4edd-9123-9d06f8dadaee` | Felt X | StandardSingleSided | `vs_standard` / `fs_standard` | stroke | opaque | Back | on | cutout | CUT TEX BUMP FOG | BumpMap MainTex | Color=(1,1,1,1), SpecColor=(0.235294,0.235294,0.235294,1), Shininess=0.4, Cutoff=0.5 |
| `2f212815-f4d3-c1a4-681a-feeaf9c6dc37` | Icing S | StandardSingleSided | `vs_standard` / `fs_standard` | stroke | opaque | Back | on | opaque | (CUT→off) BUMP FOG | BumpMap | Color=(1,1,1,1), SpecColor=(0,0,0,0), Shininess=0.15, Cutoff=0.5 |
| `c0012095-3ffd-4040-8ee1-fc180d346eaa` | Ink S | StandardSingleSided | `vs_standard` / `fs_standard` | stroke | opaque | Back | on | cutout | CUT TEX BUMP FOG | BumpMap MainTex | Color=(1,1,1,1), SpecColor=(0.235294,0.235294,0.235294,1), Shininess=0.4, Cutoff=0.5 |
| `ea19de07-d0c0-4484-9198-18489a3c1487` | Leaves S | StandardSingleSided | `vs_standard` / `fs_standard` | stroke | opaque | Back | on | cutout | CUT TEX BUMP FOG | BumpMap MainTex | Color=(1,1,1,1), SpecColor=(0,0,0,0), Shininess=0.395, Cutoff=0.5 |
| `c515dad7-4393-4681-81ad-162ef052241b` | OilPaint S | StandardSingleSided | `vs_standard` / `fs_standard` | stroke | opaque | Back | on | cutout | CUT TEX BUMP FOG | BumpMap MainTex | Color=(1,1,1,1), SpecColor=(0.235294,0.235294,0.235294,1), Shininess=0.4, Cutoff=0.5 |
| `759f1ebd-20cd-4720-8d41-234e0da63716` | Paper S | StandardSingleSided | `vs_standard` / `fs_standard` | stroke | opaque | Back | on | cutout | CUT TEX BUMP FOG | BumpMap MainTex | Color=(1,1,1,1), SpecColor=(0.141176,0.141176,0.141176,1), Shininess=0.145, Cutoff=0.16 |
| `fdf0326a-c0d1-4fed-b101-9db0ff6d071f` | ThickPaint S | StandardSingleSided | `vs_standard` / `fs_standard` | stroke | opaque | Back | on | cutout | CUT TEX BUMP FOG | BumpMap MainTex | Color=(1,1,1,1), SpecColor=(0.235294,0.235294,0.235294,1), Shininess=0.4, Cutoff=0.5 |
| `dea67637-cd1a-27e4-c9b1-52f4bbcb84e5` | WetPaint S | StandardSingleSided | `vs_standard` / `fs_standard` | stroke | opaque | Back | on | cutout | CUT TEX BUMP FOG | BumpMap MainTex | Color=(1,1,1,1), SpecColor=(0.139706,0.139706,0.139706,0), Shininess=0.85, Cutoff=0.3 |

**Simple additive (wave 4)**: 5 descriptors

| GUID | Brush | Unity shader | MSL vertex / fragment | Family | Blend | Cull | ZW | Bucket | FCs | Textures | Params (material.floats/colors) |
|---|---|---|---|---|---|---|---|---|---|---|---|
| `4aefba78-7e5e-4e66-8b1b-93c617b1c1a0` | TaperedHighlighter X | Additive | `vs_ribbon` / `fs_additive` | stroke | addOne | Off | off | add | TEX | MainTex | — |
| `2241cd32-8ba2-48a5-9ee7-2caef7e9ed62` | Light S | Bloom | `vs_ribbon` / `fs_bloom` | stroke | addOne | Off | off | add | TEX AUD | MainTex | EmissionGain=0.45 |
| `cf019139-d41c-4eb0-a1d0-5cf54b0a42f3` | Highlighter S | Sp/AdditiveCutout | `vs_ribbon` / `fs_additive_cutout` | stroke | addSrcA | Off | off | add | TEX | MainTex | Cutoff=0.12 |
| `accb32f5-4509-454f-93f8-1df3fd31df1b` | SoftHighlighter S | Sp/SoftHighlighter | `vs_soft_additive` / `fs_soft_additive` | stroke | addSrcA | Off | off | add | TEX AUD | MainTex | — |
| `d229d335-c334-495a-a801-660ac8a87360` | VelvetInk S | Sp/VelvetInk | `vs_soft_additive` / `fs_soft_additive` | stroke | addSrcA | Off | off | add | TEX AUD | MainTex | — |

**Emissive HDR ribbons (wave 5, WaveformFFT/Tube wave 8)**: 9 descriptors

| GUID | Brush | Unity shader | MSL vertex / fragment | Family | Blend | Cull | ZW | Bucket | FCs | Textures | Params (material.floats/colors) |
|---|---|---|---|---|---|---|---|---|---|---|---|
| `1caa6d7d-f015-3f54-3a4b-8b5354d39f81` | Comet S | Sp/Comet | `vs_comet` / `fs_comet` | stroke | addOne | Off | off | add | TEX AUD | AlphaMask MainTex | Speed=1, EmissionGain=0.5 |
| `cb92b597-94ca-4255-b017-0e3f42f12f9e` | Fire S | Sp/Fire | `vs_ribbon` / `fs_fire` | stroke | addOne | Off | off | add | TEX AUD | MainTex | Scroll1=20, Scroll2=0, DisplacementIntensity=0.1, EmissionGain=0.5 |
| `c33714d1-b2f9-412e-bd50-1884c9d46336` | Plasma S | Sp/Plasma | `vs_ribbon` / `fs_plasma` | stroke | addOne | Off | off | add | TEX AUD | MainTex | Scroll1=20, Scroll2=50, EmissionScroll1=15, EmissionScroll2=-10, DisplacementIntensity=0.2, EmissionGain=0.5 |
| `ad1ad437-76e2-450d-a23a-e17f8310b960` | Rainbow S | Sp/Rainbow | `vs_ribbon` / `fs_rainbow` | stroke | addOne | Off | off | add | AUD | — | EmissionGain=0.65 |
| `44bb800a-fbc3-4592-8426-94ecb05ddec3` | Streamers S | Sp/Streamers | `vs_ribbon` / `fs_streamers` | stroke | addOne | Off | off | add | TEX AUD | MainTex | Scroll1=1, Scroll2=3, DisplacementIntensity=0.02, EmissionGain=0.4 |
| `0f0ff7b2-a677-45eb-a7d6-0cd7206f4816` | ChromaticWave S | Vis/RainbowTube | `vs_ribbon` / `fs_chromatic_wave` | stroke | addOne | Off | off | add | AUD | — | EmissionGain=0.45 |
| `10201aa3-ebc2-42d8-84b7-2e63f6eeb8ab` | Waveform S | Vis/Waveform | `vs_ribbon` / `fs_waveform` | stroke | addOne | Off | off | add | TEX AUD | MainTex | EmissionGain=0.517857 |
| `d120944d-772f-4062-99c6-46a6f219eeaf` | WaveformFFT X | Vis/WaveformFFT | `vs_ribbon` / `fs_waveform_fft` | stroke | addOne | Off | off | add | TEX AUD | MainTex | EmissionGain=0.517857 |
| `0f5820df-cb6b-4a6c-960e-56e4c8000eda` | WaveformTube X | Vis/WaveformTube | `vs_ribbon` / `fs_waveform_tube` | stroke | addOne | Off | off | add | TEX AUD | MainTex | EmissionGain=0.517857 |

**Particles (wave 6)**: 6 descriptors

| GUID | Brush | Unity shader | MSL vertex / fragment | Family | Blend | Cull | ZW | Bucket | FCs | Textures | Params (material.floats/colors) |
|---|---|---|---|---|---|---|---|---|---|---|---|
| `89d104cd-d012-426b-b5b3-bbaee63ac43c` | Bubbles S | Pt/Bubbles | `vs_particle_bubbles` / `fs_particle_rgb` | particle | addOne | Off | off | add | TEX | MainTex | ScrollRate=0.5, ScrollJitterIntensity=0.02, ScrollJitterFrequency=0.2 |
| `02ffb866-7fb2-4d15-b761-1012cefb1360` | Embers S | Pt/Embers | `vs_particle_embers` / `fs_particle_embers` | particle | addOne | Off | off | add | TEX AUD | MainTex | TintColor=(1,1,1,1), ScrollRate=0.6, ScrollDistance=(2,6,0,1), ScrollJitterIntensity=0.3, ScrollJitterFrequency=5 |
| `70d79cca-b159-4f35-990c-f02193947fe8` | Smoke S | Pt/Smoke | `vs_particle_smoke` / `fs_particle_tint` | particle | addSrcA | Off | off | add | TEX | MainTex | TintColor=(1,1,1,1), ScrollRate=0.75 |
| `d902ed8b-d0d1-476c-a8de-878a79e3a34c` | Snow S | Pt/Snow | `vs_particle_snow` / `fs_particle_tint` | particle | addSrcA | Off | off | add | TEX AUD | MainTex | TintColor=(1,1,1,1), ScrollRate=0.2, ScrollDistance=(0,-3,0,1), ScrollJitterIntensity=0.1, ScrollJitterFrequency=12 |
| `0eb4db27-3f82-408d-b5a1-19ebd7d5b711` | Stars S | Pt/Stars | `vs_particle_stars` / `fs_particle_stars` | particle | addOne | Off | off | add | TEX AUD | MainTex | SparkleRate=5.3 |
| `6a1cf9f9-032c-45ec-9b1d-a6680bee30f7` | Dots S | Vis/Dots | `vs_particle_dots` / `fs_particle_dots` | particle | addOne | Off | off | add | TEX AUD | MainTex | TintColor=(1,1,1,1), WaveformFreq=0.1, WaveformIntensity=(0,15,0,0), BaseGain=0.4, EmissionGain=300 |

**Specials (wave 7)**: 9 descriptors

| GUID | Brush | Unity shader | MSL vertex / fragment | Family | Blend | Cull | ZW | Bucket | FCs | Textures | Params (material.floats/colors) |
|---|---|---|---|---|---|---|---|---|---|---|---|
| `4391aaaa-df73-4396-9e33-31e4e4930b27` | Disco S | Disco | `vs_disco` / `fs_disco` | stroke | opaque | Back | on | opaque | AUD FOG | — | Color=(0,0,0,1), SpecColor=(0.514706,0.514706,0.514706,0), Shininess=0.65 |
| `c8313697-2563-47fc-832e-290f4c04b901` | DiamondHull S | Sp/DiamondHull | `vs_diamond_hull` / `fs_diamond_hull` | hull | addOne | Off | off | add | TEX | MainTex | — |
| `f6e85de3-6dcc-4e7f-87fd-cee8c3d25d51` | Electricity S | Sp/Electricity | `vs_electricity` / `fs_electricity` | strokeUV1 | addOne | Off | off | add | AUD PASS=0,1,2 | — | DisplacementIntensity=2, EmissionGain=0.2 |
| `6a1cf9f9-032c-45ec-9b6e-a6680bee32e9` | HyperGrid S | Sp/HyperGrid | `vs_hypergrid` / `fs_hypergrid` | strokeUV1 | addOne | Off | off | add | TEX AUD | MainTex | TintColor=(1,1,1,1) |
| `dce872c2-7b49-4684-b59b-c45387949c5c` | Hypercolor S↑ | Sp/HypercolorDoubleSided | `vs_hypercolor` / `fs_hypercolor` | stroke | opaque | Off | on | cutout | DS CUT TEX BUMP AUD FOG | BumpMap MainTex | Color=(1,1,1,1), SpecColor=(0.27451,0.27451,0.27451,1), Shininess=0.5, Cutoff=0.5 |
| `e8ef32b1-baa8-460a-9c2c-9cf8506794f5` | Hypercolor S | Sp/HypercolorSingleSided | `vs_hypercolor` / `fs_hypercolor` | stroke | opaque | Back | on | cutout | CUT TEX BUMP AUD FOG | BumpMap MainTex | Color=(1,1,1,1), SpecColor=(0.27451,0.27451,0.27451,1), Shininess=0.5, Cutoff=0.5 |
| `4391aaaa-df81-4396-9e33-31e4e4930b27` | LightWire S | Sp/LightWire | `vs_lightwire` / `fs_lightwire` | stroke | opaque | Back | on | opaque | TEX AUD FOG | MainTex | Color=(1,1,1,1), SpecColor=(0.345588,0.345588,0.345588,0), Shininess=0.81 |
| `4391385a-df73-4396-9e33-31e4e4930b27` | Toon S | Sp/Toon | `vs_toon`, `vs_toon_edge` / `fs_toon`, `fs_toon_edge` | stroke | opaque | Back/Front | on | opaque | AUD FOG PASS=0,1 | — | — |
| `b2ffef01-eaaa-4ab5-aa64-95a2c4f5dbc6` | NeonPulse S | Vis/WaveformPulse | `vs_neon_pulse` / `fs_neon_pulse` | stroke | addOne | Off | off | add | TEX AUD | MainTex | EmissionGain=0.5 |

**Experimental (wave 8)**: 5 descriptors

| GUID | Brush | Unity shader | MSL vertex / fragment | Family | Blend | Cull | ZW | Bucket | FCs | Textures | Params (material.floats/colors) |
|---|---|---|---|---|---|---|---|---|---|---|---|
| `6a1cf9f9-032c-45ec-311e-a6680bee32e9` | DanceFloor X | Sp/DanceFloor | `vs_dancefloor` / `fs_dancefloor` | strokeUV1 | opaque | Off | on | opaque | TEX AUD | MainTex | TintColor=(1,1,1,1) |
| `4391ffaa-df73-4396-9e33-31e4e4930b27` | FacetedTube X | Sp/Faceted | `vs_faceted` / `fs_faceted` | stroke | opaque | Back | on | opaque | — | — | — |
| `9871385a-df73-4396-9e33-31e4e4930b27` | TubeToonInverted X | Sp/TubeToonInverted | `vs_toon_inv`, `vs_toon_inv_edge` / `fs_toon_inv`, `fs_toon_inv_edge` | stroke | opaque | Back/Front | on | opaque | PASS=0,1 | — | — |
| `2c1a6a63-6552-4d23-86d7-58f6fba8581b` | Wireframe X | Sp/Wireframe | `vs_wireframe` / `fs_wireframe` | stroke | addOne | Off | off | add | AUD | — | — |
| `6a1cf9f9-032c-45ec-9b6e-a6680bee30f7` | WaveformParticles X | Vis/WaveformParticles | `vs_waveform_particles` / `fs_waveform_particles` | strokeUV1 | addOne | Off | off | add | TEX AUD | MainTex | TintColor=(1,1,1,1) |

**Model-import materials (wave 9, P2)**: 5 descriptors

| GUID | Brush | Unity shader | MSL vertex / fragment | Family | Blend | Cull | ZW | Bucket | FCs | Textures | Params (material.floats/colors) |
|---|---|---|---|---|---|---|---|---|---|---|---|
| `0e87b49c-6546-3a34-3a44-8a556d7d6c3e` | BlocksBasic S | Blocks/Basic | `vs_model` / `fs_blocks_basic` | model | opaque | Back | on | opaque | FOG | — | Color=(1,1,1,1), Shininess=0.2, SpecColor=(0.196078,0.196078,0.196078,1) |
| `232998f8-d357-47a2-993a-53415df9be10` | BlocksGem S | Blocks/BlocksGem | `vs_model` / `fs_blocks_gem` | model | oneSrcA | Back | on | add | — | — | Color=(1,1,1,1), Shininess=0.9, RimIntensity=0.5, RimPower=2, Frequency=2, Jitter=1 |
| `3d813d82-5839-4450-8ddc-8e889ecd96c7` | BlocksGlass S | Blocks/BlocksGlass | `vs_model` / `fs_blocks_glass` | model | oneSrcA | Off | on | add | — | — | Color=(1,1,1,1), Shininess=0.8, RimIntensity=0.7, RimPower=4 |
| `19826f62-42ac-4a9e-8b77-4231fbd0cfbf` | PbrTransparentTemplate P | Poly/PbrBlendDoubleSided | `vs_model` / `fs_pbr` | model | premulAlpha | Off | off | alpha | — | — | BaseColorFactor=(1,1,1,1), MetallicFactor=1, RoughnessFactor=1 |
| `f86a096c-2f4f-4f9d-ae19-81b99f2944e0` | PbrTemplate P | Poly/PbrOpaqueDoubleSided | `vs_model` / `fs_pbr` | model | opaque | Off | on | opaque | DS FOG | — | BaseColorFactor=(1,1,1,1), MetallicFactor=1, RoughnessFactor=1 |

**Dropped**: 1 descriptor

| GUID | Brush | Unity shader | MSL vertex / fragment | Family | Blend | Cull | ZW | Bucket | FCs | Textures | Params (material.floats/colors) |
|---|---|---|---|---|---|---|---|---|---|---|---|
| `d3f3b18a-da03-f694-b838-28ba8e749a98` | 3D Printing Brush X | FlatLit | `-` / `-` | — | alpha | Back | on | — | — | — | Smoothness=1, Metallic=0 |

### 3.1 Notes on the mapping

- **Shared shaders collapse to few MSL pairs.**
  - 85 descriptors map to 44 vertex/fragment pairs, built from 27 vertex and 41 fragment entries. For example, `vs_ribbon` alone serves 11 fragment functions.
  - Pipeline states are cached per `PipelineKey × RenderTargetLayout`.
  - Expect about 110 PSOs for the full stroke set on device: 70 descriptors, plus audio variants, plus extra passes for Toon and Electricity. Add about 40 for environments, sky, post and UI.
- **Parameter resolution order:**
  1. `material.floats/colors` (the real `.mat`);
  2. `export.floatParams/vectorParams/colorParams` (`exportManifest.json`);
  3. the shader `Properties` default.

  Toon is an example: `OutlineMax` is absent from `material.floats` and comes from `export.floatParams` (0.005). `VERIFY(import_upstream.py emits shader Properties defaults)`, otherwise hard-code them in `ShaderCatalog`.
- **Supersede chain.** `BrushMaterialTable.slot(for:)` first calls `BrushCatalog.resolveForLoad`, so compat GUIDs render with their upgraded material. The single-sided compat descriptors still have their own rows, because files that reference them must render *exactly* as saved when `looksIdentical` is false.
- **Unknown or unported GUIDs** (Open Brush additions, the 55 `X/` experimental brushes not in the catalog, Square3DPrint) render with `vs_fallback`/`fs_fallback`: unlit vertex colour, opaque, cull off. A log line names the GUID once. Strokes never disappear.
- **The model-import materials** (Blocks, Poly PBR, Environment*) appear in `brushes.json` because `exportManifest.json` lists them. Only their *environment* use is rendered in 1.0, via `Environment.metal` (§6). Imported Blocks/Poly models are P2.
- **Texture sampler state** (wrap, filter, aniso) is not yet in `brushes.json`.
  - Upstream `.png.meta` files mix repeat (10), clamp (17) and default (92), and 34 textures set `mipMapsPreserveCoverage`.
  - `VERIFY(content importer emits per-texture wrapU/V, filterMode, aniso and mipMapsPreserveCoverage)`.
  - Until it does, `SamplerCache` uses repeat, trilinear and aniso 4. Cutout brushes use the A2C mip sharpening term (`_MipScale`, default 0.25, `VERIFY(mobile material value)`) in place of coverage-preserving mips.
- **`EnvironmentDiffuse` and `EnvironmentDiffuseLightMap`** (Lambert group, family `model`) show the material their descriptors declare (`DiffuseOpaqueSingleSided`). Environment meshes actually render with `vs_env` / `fs_env_diffuse` (`FC_LIGHTMAP`), ported from the glTF generators (§6, §7.2). Those descriptors are only consulted for material constants.
- **Wave numbers in the group titles** match the port order in §7.7, with one exception. WigglyGraphite is listed with the StandardSpecular family because it shares `vs_standard`, but its fragment port (flipbook animation) is scheduled in wave 7.

---

## 4. Frame pipeline

### 4.1 Layer configuration (`App/Plume/Rendering/PaintLayerConfiguration.swift`)

```swift
struct PaintLayerConfiguration: CompositorLayerConfiguration {
  let settings: RenderSettings
  func makeConfiguration(capabilities: LayerRenderer.Capabilities,
                         configuration: inout LayerRenderer.Configuration) {
    let fov = capabilities.supportsFoveation                                   // false in the simulator
    configuration.isFoveationEnabled = fov
    let layouts = capabilities.supportedLayouts(options: fov ? [.foveationEnabled] : [])
    configuration.layout = layouts.contains(.layered) ? .layered
                         : layouts.contains(.dedicated) ? .dedicated : .shared // simulator: one view, no layered
    configuration.colorFormat = capabilities.supportedColorFormats.contains(.bgra8Unorm_srgb)
                              ? .bgra8Unorm_srgb : .rgba16Float               // VERIFY(P3 interpretation, SPK-02); sim: see note
    configuration.depthFormat = .depth32Float
    configuration.colorUsage = [.renderTarget, .shaderRead]
    configuration.depthUsage = [.renderTarget, .shaderRead]
    if configuration.layout == .layered,                                       // progressive needs layered
       let s = capabilities.drawableRenderContextSupportedStencilFormats.first {
      configuration.drawableRenderContextStencilFormat = s
      configuration.drawableRenderContextRasterSampleCount = 1                 // composite pass is single-sample
    }
    if settings.hoverEnabled, let f = capabilities.supportedTrackingAreasFormats
         .first(where: { $0 == .r8Uint }) ?? capabilities.supportedTrackingAreasFormats.first {
      configuration.trackingAreasFormat = f
      configuration.trackingAreasUsage = settings.msaa > 1 ? [.shaderWrite, .shaderRead]   // tile-resolved
                                                           : [.renderTarget, .shaderRead]
    }
    if fov { configuration.maxRenderQuality = settings.maxRenderQuality ?? capabilities.defaultRenderQuality }
  }
}
```

- The configuration is identical for all three immersion styles, so switching styles never needs a new configuration (§5). The app-model spec requires the same: `.layered` plus the stencil render context from the start.
- **Simulator.** Its Metal device cannot write sRGB textures (QA spec F4). When the chosen drawable format is not an `_srgb` format, the composite pipeline sets `FC_MANUAL_OETF` and encodes the sRGB/P3 transfer curve in the shader. `VERIFY(setting drawableRenderContextStencilFormat is harmless in .mixed/.full)`.

### 4.2 Per-frame sequence (render thread)

| Step | Work | API (CompositorServices) | Budget |
|---|---|---|---|
| 1 | Get frame; handle `.paused` (wait) and `.invalidated` (exit loop, keep engine) | `layerRenderer.queryNextFrame()`, `layerRenderer.state`, `waitUntilRunning()` | — |
| 2 | Timing | `frame.predictTiming()` → `optimalInputTime`, `presentationTime`, `trackableAnchorTime` | — |
| 3 | **Update** (latency-insensitive): drain inbox (stroke appends ≤ 1.5 ms), reclaim epochs, adopt compaction, audio texture upload, `ImmersionTransitioner.advance(dt)`, `FrameUniforms` | `frame.startUpdate()` … `frame.endUpdate()` | ≤ 2.0 ms CPU |
| 4 | Wait for optimal input | `LayerRenderer.Clock().wait(until: timing.optimalInputTime)` | — |
| 5 | **Live strokes**: `liveStrokeSource.updateLiveStrokes(trackableAnchorTime:)` (hands via `handAnchors(at:)`, accessories via `predictAnchor(for:at:)`, both in PlumeInput adapters). Pack into `LiveStrokeRing[slot]` | — | ≤ 0.5 ms |
| 6 | Throttle | `inFlight.wait()` (3) | — |
| 7 | Drawables | `frame.startSubmission()`; `frame.queryDrawables()` (1 drawable, plus a `.capture` target during Reality Composer Pro capture) | — |
| 8 | Per drawable: pose at **its** presentation time | `worldTracking.queryDeviceAnchor(atTimestamp: t)`; `drawable.deviceAnchor = anchor`; `t` from `drawable.frameTiming.presentationTime` | — |
| 9 | Per drawable: views | `viewFromWorld = (originFromDevice · views[i].transform)⁻¹`; `drawable.computeProjection(convention: .rightUpBack, viewIndex: i)` (never `tangents`, which is deprecated and logs "BUG IN CLIENT" in mixed) | — |
| 10 | Per drawable: snapshot + cull (both eyes), tracking areas, encode passes (§4.4–4.7) | `drawable.addTrackingArea(identifier:)`, `area.addHoverEffect(.automatic)` | encode ≤ 1.0 ms |
| 11 | Present + commit | `drawable.encodePresent(commandBuffer:)`; completion handler marks epoch and signals the semaphore | — |
| 12 | End | `frame.endSubmission()` | — |

- The `.capture` drawable reuses the frame's snapshot and uniforms but gets its own transient targets, sized to its textures. It registers no tracking areas.
- The loop ordering, layered/dedicated branching, memoryless MSAA array targets and the amplified fullscreen post quad follow Satin's `SpatialRenderer` patterns (06 §6.1). Attribution is MIT, in `NOTICE`. There is no Satin dependency (D4).
- `minimumFrameRepeatCount` is only the last rung of the quality ladder (§8.5). Pacing always comes from `predictTiming()`, because the refresh rate can be 90, 96, 100 or 120 Hz.

### 4.3 Layered vs dedicated vs shared

| Layout | Where | Scene pass | Rate map | Amplification |
|---|---|---|---|---|
| `.layered` | Device (default) | 1 pass, `renderTargetArrayLength = 2` | `rasterizationRateMaps[0]` (2 layers) | `setVertexAmplificationCount(2, viewMappings: [(vp 0, slice 0), (vp 1, slice 1)])`; shaders index `views[amp_id]` |
| `.dedicated` | Simulator (1 view); device fallback | 1 pass per view; `PLViewUniforms` bound at an offset of `eye·256` (ring stride padded to 256 B) | `rasterizationRateMaps[i]` | none (count 1) |
| `.shared` | Simulator if dedicated is not offered | 1 pass, 2 viewports in one texture | none (shared has no foveation) | 2, using `viewportArrayIndexOffset` |

Pipelines set `maxVertexAmplificationCount = 2` in every layout (`device.supportsVertexAmplificationCount(2)`); in dedicated layout they run with count 1.

### 4.4 Render targets and the scene pass

Transient targets are pooled by `FrameGraph` per drawable size. W×H is the size of `drawable.colorTextures[0]` (physical, foveated). Log it at startup; `VERIFY(device drawable size, expected ≈1.9k² per eye)`.

| Target | Format | Samples | Storage | Producer → consumer | Memory (2 × 1920×1824) |
|---|---|---|---|---|---|
| `sceneColorMS` | rgba16Float | 4 | memoryless | scene → MSAA resolve into `hdr` | 0 |
| `glowMS` | r16Float (view-axis depth −z_view, m) | 4 | memoryless | additive pipelines (min blend) → tile resolve (min) into `glowDist` | 0 |
| `trackingMS` | r8Uint | 4 | memoryless | opaque writes 0, overlay writes its render value → tile resolve (max) into `drawable.trackingAreasTextures` | 0 |
| `depthStencilMS` | depth32Float_stencil8 | 4 | memoryless | depth resolve (`.max` = nearest with reverse-Z) **directly into `drawable.depthTextures`** | 0 |
| `hdr` | rgba16Float array[2] | 1 | private | bloom and composite input | 56 MB |
| `glowDist` | r16Float array[2] | 1 | private | composite glow depth | 14 MB |
| bloom pyramid | rgba16Float, ¼ then ÷3 ×3 | 1 | private | bloom → composite | ≈ 4 MB |
| `selectionMask` + blur | r8Unorm, ½ res | 1 | private | selection → composite (M4) | ≈ 3.5 MB |
| `shadowMap` (optional, M5) | depth32Float 2048² | 1 | private | shadow → scene | 16 MB |

- `glowMS` and `trackingMS` exist only when the `RenderTargetLayout` has them: glow when the policy needs glow depth, tracking when hover is configured.
- **Simulator / no-tile-shader fallback:** if a probe at startup fails to create a memoryless MSAA texture or a tile pipeline, the layout uses `sampleCount = 1`. This is always the case in the simulator, whose Metal device is about Apple family 2: private-only depth, stencil and MSAA, and no tile shaders (QA spec F4). The overlay then writes tracking IDs straight into `drawable.trackingAreasTextures` as color attachment 1, and glow depth goes to `glowDist` (color attachment 2) directly.

**Scene pass setup.**
- Clear values: color = mode clear (§5.3); glow = 65504 (none); tracking = 0; depth = **0.0** (reverse-Z); stencil = 0.
- `rasterizationRateMap` comes from the drawable.
- Depth compare is `.greaterEqual`. Depth writes follow the bucket.

**Bucket order:**

| # | Bucket | Contents | Depth | Blend | Notes |
|---|---|---|---|---|---|
| 1 | opaque | Geometry-queue strokes (incl. both Toon passes, Disco, LightWire, Petal, `CUT→off` brushes), live opaque strokes | test + write | none | Writes tracking 0 |
| 2 | cutout | `CUT` strokes, A2C with mip sharpening (§7.4) | test + write | none, A2C | `discard` only when samples = 1 |
| 3 | env opaque | Environment meshes (VR / portal inside) | test + write | premulAlpha with `envOpacity` during fades | Stencil = portal (progressive) |
| 4 | sky | Gradient or cubemap at reverse-Z depth ε = 1e-7 | `greaterEqual`, write | premulAlpha with `envOpacity` | Gives every sky pixel valid non-zero depth (VR). `VERIFY(compositor accepts ε depth as valid)` |
| 5 | additive | All additive strokes in any order (commutative), grouped by PSO, then live additive strokes | test, no write | addOne / addSrcA / oneSrcA; alpha untouched | Writes glow distance (min) |
| 6 | env additive | AmbientGrid, environment particles (dust, stars, flares, snow) | test, no write | addOne | Not written to glow (no glow depth for dust) |
| 7 | overlay | Wrist palette, pointers, brush cursor, guides (stencil widgets) | test + write | none / A2C | Writes tracking render values (§4.8) |
| 8 | tile resolve | `dispatchThreadsPerTile`: IDs (max over samples) → drawable tracking texture; glow (min) → `glowDist` | — | — | Apple hover sample pattern, with `[[render_target_array_index]]` |

- **MSAA.** 4× is the default; the ladder can drop to 2× (§8.5). Pipelines are keyed by sample count. Unity desktop used `alphatest` + MSAA; we use alpha-to-coverage for cutouts, which is better under foveation shimmer.
- **Reverse-Z.** Take `computeProjection` as given. `depthRange` = (far, near) in meters. Never build projections from tangents.

### 4.5 Foveation

- The scene renders with the drawable's rate map. `hdr` and `glowDist` are therefore in **physical** layout, the same layout the compositor expects.
- Thin, high-contrast strokes shimmer under foveation (WWDC24 10104). Cutouts use A2C, and the ladder never disables MSAA below 2×.
- PlumeLab can emulate foveation: `OffscreenViewProvider(syntheticFoveation:)` builds an `MTLRasterizationRateMap` with a central fovea (`device.supportsRasterizationRateMap(layerCount: 2)` on Apple-silicon Macs). Most foveation bugs (bloom, outline, composite coordinates) can then be reproduced on the M4.

### 4.6 HDR target and bloom

The scene stays in **gamma space** throughout (D6). `hdr` holds gamma-encoded RGB (values up to ~800× for Stars) and opaque coverage in alpha.

**Port of the shipped Sonic Ether settings** (`VrSystem.prefab:509-520`: `bloomIntensity 0.05`, `lowQuality 1`; `SENaturalBloomAndDirtyLens.cs:86-191`):

| Step | Unity (LQ) | Plume kernel (`Bloom.metal`, compute, per slice) |
|---|---|---|
| Clamp | pass 5, clamp to [0, 1e8] | `bloom_prefilter`: clamp to [0, 65000], NaN/Inf → 0 (half-float safety) |
| Octave 0 | 1-tap bilinear downsample to **¼ res** (`fragDownsample` returns after the first tap), then 1 × (V + H) blur | `bloom_downsample` (parity: 1 tap; default: 2×2 bilinear taps to cut temporal aliasing, chosen in SPK-03) + `bloom_blur_v/h` |
| Octaves 1–3 | Previous octave downsampled to size ÷ **3**, 2 × (V + H) blur | Same |
| Blur kernel | 5 linear taps: offsets 0, ±1.38461, ±3.23076; weights 0.22702, 0.31624, 0.07087 | Identical, in texel units of the octave |
| Composite | `bloom = 0.3401·(0.5 b0 + 0.6 b1 + 0.6 b2 + 0.45 b3)` (`_Bloom4` defaults to black); `c = lerp(c, bloom, e^0.05 − 1 ≈ 0.05127)` | `fs_composite`: identical, × mode `bloomScale` (§5.3) |
| Clip | 8-bit backbuffer | `saturate` before the EOTF |

**Two bloom spaces** (`BloomPass.Settings.space`, decided by SPK-03):
- `.physical` (M2 default): the pyramid is built from the physical `hdr` texels. It is cheap and simple. Peripheral halos grow when foveation lowers peripheral density, and dynamic foveation follows the eyes, so halos may visibly "breathe" (the Unity foveated-bloom bug class).
- `.screen` (rate-map aware): octave 0 is a uniform screen-space grid sized by angle (`octave0DegreesPerTexel = 0.29°`, the Vive-era ¼-res texel; `VERIFY vs Unity captures`). Each texel maps to physical space with `rasterization_rate_map_decoder::map_screen_to_physical_coordinates(screen, layer)` and samples `hdr` bilinearly. The composite maps each physical texel back with `map_physical_to_screen_coordinates` to sample the pyramid. The rate-map parameter buffer comes from `rateMap.copyParameterData(buffer:offset:)` and is sized by `parameterBufferSizeAndAlign`. `VERIFY(exact MSL decoder names + layered rate-map layer indexing)`.

### 4.7 Final composite (drawable pass)

**Pass setup.**
- color0 = `drawable.colorTextures[i]` (`.dontCare` load, `.store`).
- depth = `drawable.depthTextures[i]` (`.load`: it already holds the resolved scene depth).
- stencil = a render-context stencil texture (progressive only).
- Same rate map, `renderTargetArrayLength = 2`, amplification 2 with a fullscreen triangle.
- `VERIFY([[position]] is physical with a rate map attached)`. If not, read `hdr` through the decoder; SPK-03 checks with a checkerboard.

**Draws, in order:**
1. *(progressive only)* `ctx = drawable.addRenderContext(commandBuffer:)`, then `ctx.drawMaskOnStencilAttachment(commandEncoder:value: 0x80)`.
2. `fs_composite` (stencil `notEqual 0x80` → MR policy; `equal 0x80` → VR policy; one draw each in progressive, a single draw otherwise):
   ```
   h      = hdr.read(physical, slice)                 // gamma rgb, a = opaque coverage
   b      = Σ w_k · bloom_k(uv)                        // 4 octaves
   c      = saturate(mix(h.rgb, b, bloomIntensity·bloomScale))   // SE lerp, then hard clip
   c      = applySelectionOutline(c, mask)             // M4
   lin    = srgbEOTF(c)                                // exact piecewise sRGB EOTF
   p3     = M_sRGB→P3 · lin                            // [[0.8225,0.1774,0],[0.0332,0.9669,0],[0.0171,0.0724,0.9108]]
   a      = (mode == VR) ? 1 : max(h.a, glowCoverage(c, glowDist))   // §4.7 policy
   out    = float4(p3, a)                              // rgb is already premultiplied (black background)
   ```
   The `bgra8Unorm_srgb` drawable applies the sRGB OETF on store, which is also the Display P3 transfer curve.
3. `fs_glow_depth` (MR / portal outside only): color write mask none, depth `greater` + write. Where `glowCoverage > 0` it outputs `[[depth(greater)]] z = (P22·(−d) + P32)/d` from `glowDist` d; elsewhere it calls `discard_fragment()`.
4. *(progressive)* `ctx.endEncoding(commandEncoder:)` instead of `encoder.endEncoding()`.

**Mixed-immersion composite policy** (ADR 0006, D6; `CompositePolicy`).
- Invariant: **in MR, alpha > 0 exactly where a valid depth is written.**
- The compositor shows a pixel only if alpha > 0 *and* depth is valid (WWDC24 10092). An alpha without depth would still vanish, and a depth without alpha would punch holes in hand segmentation.

| Option | Values | Effect | Default (pending SPK-02) |
|---|---|---|---|
| `glowAlpha` | `.none` (debug), `.epsilon(e)`, `.luminance(gain, max)` | `a = max(coverage, f(luma(c)))`. With premultiplied compositing `out = c + (1−a)·passthrough`. Epsilon keeps glows "pure light"; luminance darkens the room under glows for contrast | `.luminance(gain: 0.6, max: 0.85)` |
| `glowDepth` | `.none`, `.cores(t)`, `.coresAndHalos(t)` | Cores take depth from `glowDist` where luma(c) > t. Halos take the nearest core's distance from a min-pyramid built alongside bloom (r16F, min filter). Without halos, faint bloom far from a core gets no depth and is clamped to alpha 0 by the invariant | `.coresAndHalos(t: 0.02)` |
| `bloomScale` | 0…1 | Multiplies `bloomIntensity`. Precedent: MobileBloom fades bloom over bright backgrounds (`MobileBloom.cs:183-192`) | 0.5 in MR, 1.0 in VR |
| `fog` | `.off`, `.toTransparent` | `.toTransparent` multiplies rgb **and** alpha by the fog factor, so distant strokes fade into the room instead of a coloured veil | `.off` |
| `dimSurroundings` | Bool | `.preferredSurroundingsEffect(.systemDark)` on the CompositorContent (`VERIFY` works for CompositorLayer) | user toggle, off |

`CompositePolicy.blended(to:t:)` interpolates every numeric field during transitions; enums switch at t = 0.5.

### 4.8 Wrist palette and tracking-area contract (hand menu on the headset)

Per D8 the palette sits on the non-dominant wrist. The renderer guarantees the following.

1. **Depth.** Palette geometry is opaque UI (alpha 1, A2C for rounded and SDF edges). It renders in the **overlay bucket of the MSAA scene pass** with the same reverse-Z projection (`clipFromWorld[amp]`), depth test `greaterEqual` and depth write on.
   - Forbidden: no depth bias, no `[[depth(any)]]` writes, no "always on top".
   - The resolved drawable depth is then the palette's true surface depth. With `.upperLimbVisibility(.visible)` the compositor puts the user's real fingertip in front of the palette when it is physically in front, and behind it when it is behind. `VERIFY(on device: poke from front and wrist-behind cases)`.
2. **Tracking areas.**
   - Each frame, for each drawable (not `.capture`), and for each visible interactive control: `let area = drawable.addTrackingArea(identifier: .init(controlID))`, then `area.addHoverEffect(.automatic)`, then `renderValue = area.renderValue.rawValue`. That value goes into the overlay draw's `PLOverlayDraw.trackingValue`.
   - `controlID` is a stable `UInt64` (panel, control), so the main-thread `onSpatialEvent` handler can map `event.trackingAreaIdentifier` back to the control.
   - A pinch that carries an identifier never starts a stroke.
3. **Attachment writes.** The overlay fragment writes `ushort trackingID [[color(1)]] = renderValue` (the attachment index the input/UI spec also uses). Every opaque or cutout pipeline writes 0 to color(1), so a stroke in front of the palette correctly blocks hover. Additive pipelines leave color(1) masked and write glow depth to color(2).
4. **MSAA integer resolve.** Metal does not resolve integer attachments.
   - At the end of the scene pass, `tile_resolve_ids` (imageblock kernel, `dispatchThreadsPerTile`) takes the **max** over samples and writes `texture2d_array<ushort, access::write>` = `drawable.trackingAreasTextures[0]` at `[[render_target_array_index]]`. This is Apple's `block_resolve` pattern.
   - The same kernel resolves glow distance with **min**.
   - The configuration sets `trackingAreasUsage = [.shaderWrite, .shaderRead]` when MSAA > 1.
5. **Budget.** `r8Uint` allows ≤ 255 areas per frame. The allocation (≤ 151: palette ≤ 48, radial 7, widgets ≤ 64, gizmo handles ≤ 32) and the registrar's 250 cap are owned by the input/UI spec. The renderer provides per-instance render values in the overlay instance data and supports `r16Uint` as a configuration switch.
6. **Known limits.**
   - Hover may not work with the `.shared` layout (release note 155811050).
   - The PS VR2 trigger does not fire tracking-area events (forum, 26.3), so controller UI uses our own aim ray.
   - The simulator supports tracking areas since 26.0 (152101959).


### 4.9 Pass sequence per immersion style

| Step | `.mixed` (MR) | `.full` (VR) | `.progressive` (Portal) |
|---|---|---|---|
| Configuration | same layer configuration (§4.1) | same | same; requires `.layered` + render-context stencil format |
| Pose / views | §4.2 steps 8–9 | same | same |
| Portal mask | — | — | Mask pre-pass into our stencil array, or the render context in the scene pass (RND-31) |
| Scene clear | (0,0,0,0) | env clear colour, a = 1 | (0,0,0,0) |
| Scene buckets | opaque, cutout, additive (+glow distance), overlay | opaque, cutout, **env meshes, sky (ε depth)**, additive, **env particles/grid**, overlay | as VR, with env/sky/particles stencil-tested to the portal; additive writes glow distance |
| Tile resolve | IDs + glow | IDs | IDs + glow |
| Bloom | `bloomScale` 0.5 | 1.0 | 1.0 inside / 0.5 outside (per-pixel select in composite) |
| Composite | MR policy: `a = max(coverage, glowCoverage)`; glow-depth draw | `a = 1`; glow-depth draw for every additive pixel, then a backdrop depth fill (depth 0.001, compare `greater`) | Render-context mask, then VR formula inside and MR policy + glow depth outside; `ctx.endEncoding` |
| Fog | policy (`.off` / `.toTransparent`) | env fog | env fog inside, policy outside |
| Lights | passthrough preset (or sketch lights) | env lights | env lights when amount > 0.5 |

---

## 5. Immersion modes and live switching

### 5.1 Modes

| User-facing | SwiftUI style | Content | Default |
|---|---|---|---|
| **MR**: "Passthrough" (`ImmersionMode.passthrough`) | `.mixed` | Strokes over passthrough; no sky or environment | ✔ (`Preferences.defaultImmersion`) |
| **VR**: "Environment" (`.environment`) | `.full` | Strokes inside the sketch's Tilt Brush environment: sky, meshes, lights, fog, dust | |
| **Portal**: "Blend" (`.blended`) | `.progressive(0.2...1.0, initialAmount: 0.6)` | VR content inside the system portal (Digital Crown sets the amount); MR outside | if the RND-31 spike allows |

```swift
// App/Plume/Rendering/ImmersiveCanvasScene.swift
ImmersiveSpace(id: "Canvas") {
  CanvasLayer(session: app.renderSession)                     // : CompositorContent, wraps CompositorLayer
    .onImmersionChange(initial: true) { _, new in app.renderSession.immersionChanged(new) }
    .upperLimbVisibility(.visible)                             // hands always composited (painting needs them)
    .preferredSurroundingsEffect(app.dimRoom ? .systemDark : nil)
    .onWorldRecenter { app.renderSession.recentered() }
}
.immersionStyle(selection: $app.immersionStyle, in: .mixed, .progressive, .full)
```

`ImmersionChangeContext` delivers the current style and, in progressive, the amount (`VERIFY(field names: immersionStyle, amount)`). `RenderSession` forwards it to the render thread through an atomic `ImmersionState { style, amount }`. The renderer reacts to the *confirmed* state, not to the request.

**Ownership.** The app-model spec (§1.7) owns `ImmersionMode`, the `@MainActor ImmersionController` (requests, watchdog, persistence) and the scene wiring. This spec owns what the renderer does for each mode and during transitions (`ImmersionTransitioner`). The renderer receives `SessionSnapshot.immersion` changes as `.setImmersion`.

### 5.2 Live switching: a seamless cross-fade

- Apple's documentation says the bound selection may change while the space is open, among the declared styles.
- Whether a `CompositorLayer` keeps its `LayerRenderer` across the change, and whether the system adds its own transition, is **`VERIFY(live immersionStyle change with CompositorLayer)`**. That is task RND-25 (Spike).

The cross-fade exploits one fact: in `.mixed`, a frame whose every pixel has alpha 1 looks exactly like `.full`.

**MR → VR**
1. Request. `EnvironmentLibrary` makes the sketch's environment resident (async; the ornament shows progress). The style stays `.mixed`.
2. Fade over `T = 0.6 s` (setting), with `envOpacity` running 0 → 1.
   - Sky and environment meshes draw with premultiplied alpha = `envOpacity`.
   - Lights, ambient, reflection, fog density, `bloomScale` and `CompositePolicy` are blended from the MR values to the VR values.
3. At `envOpacity = 1` (every pixel opaque), set `immersionStyle = .full`. Nothing changes visually.
4. On `onImmersionChange(.full)` the state becomes VR steady. MR-only work (glow alpha) stops; the glow-depth draw continues and the backdrop depth fill starts.

**VR → MR**
1. Set `immersionStyle = .mixed` *first*. The frame is still fully opaque, so nothing changes visually.
2. On `onImmersionChange(.mixed)`, fade `envOpacity` 1 → 0 and blend everything to the MR values.
3. At 0, stop drawing the environment. Its GPU memory is evicted after 30 s unused (texture budget, §6.5).

**Environment change inside VR** fades through black, as Tilt Brush does (`SceneSettings.cs:300-319`): `fogParams.w` (sceneFade) goes 1 → 0, assets swap, then 0 → 1.

### 5.3 Mode-dependent pipeline state

| State | MR (`.mixed`) | VR (`.full`) | Portal inside (`.progressive`, stencil = mask) | Portal outside |
|---|---|---|---|---|
| Clear color | (0,0,0,0) | env `clearColor`, a = 1 | (0,0,0,0); the sky fills the portal | (0,0,0,0) |
| Sky (gradient/cubemap) | off (`envOpacity` 0) | on | on, stencil-tested | off |
| Env meshes, AmbientGrid, env particles | off | on | on, stencil-tested | off |
| Fog | `CompositePolicy.fog` (`.off` default) | env exponential fog, density ÷ scene scale | env fog | off |
| Light 0/1 + ambient | **Passthrough preset** (ENV-01), or env lights when `useEnvironmentLightingInPassthrough` is on | env lights (`environments.json`), rotated with the scene pose | env lights | same uniforms as inside (one light rig per frame; blend by amount) |
| Reflection IBL | Neutral `threelight_reflection` × 0.3 | env reflection cube × intensity | env | — |
| `bloomScale` | 0.5 | 1.0 | 1.0 | 0.5 |
| Glow composite | `CompositePolicy.mrDefault` | none (a = 1) | none | `mrDefault` |
| Depth to compositor | opaque + glow cores/halos | everything: opaque, additive glow depth, backdrop at depth 0.001 (sky at ε once it exists). The compositor clips depth 0, so a pixel without depth does not show even at alpha 1 (found on device 2026-10-10: additive brushes vanished in `.full`) | everything inside | opaque + glow |
| Upper limbs | `.visible` | `.visible` (`VERIFY` behaviour in `.full`) | `.visible` | `.visible` |
| Surroundings effect | optional `.systemDark` | n/a | n/a | optional |
| Env particle (dust) | off | on | on | off |

When `amount` changes in progressive, only the compositor's mask changes. The light rig uses VR lights once `amount > 0.5`, cross-fading over 0.3 s, so a small portal does not relight the room-side strokes abruptly.

### 5.4 Fallback: close and reopen with state preserved

This path is used if RND-25 shows that a live style change invalidates the layer, flashes, or is refused. The app-model `ImmersionController` triggers it: its watchdog fires when `onImmersionChange` has not confirmed the new style within 1.0 s. The renderer performs the following steps.
1. Fade over 0.3 s: VR to black (sceneFade), MR to transparent (stroke layer opacity, `PLCanvasUniforms.params.w`).
2. `await dismissImmersiveSpace()`. The render thread sees `.invalidated` and returns. `RenderEngine` (batches, pipelines, textures, environment) stays alive in `RenderSession`. If the system purged GPU resources, batches are rebuilt from the app-model `GeometryCache` without regenerating strokes.
3. Set `app.immersionStyle` to the target, then `await openImmersiveSpace(id: "Canvas")`. The selection binding is read when the space opens.
4. The new `CompositorLayer` creates a new `CompositorViewProvider`, and `engine.run(on:)` resumes. Only transient targets are rebuilt; the first frame is ready in under 50 ms.
5. The room origin is re-acquired from the persisted `WorldAnchor`, so the sketch reappears in place. Fade in.

Expected visible gap: 0.5–1.5 s (`VERIFY`). Input is suspended during the gap, and a live stroke is finalized before step 1.

### 5.5 Progressive (portal) rendering

- **Composite.** The system mask is drawn in the composite encoder, the documented case. The composite then uses the VR formula inside and the MR policy outside (§4.7).
- **Scene.** The sky and environment must also be clipped to the portal in the MSAA scene pass.
  - **Preferred:** use the render context directly in the scene encoder, if `drawableRenderContextRasterSampleCount` may be 4 and the context accepts non-drawable attachments. `VERIFY` in RND-31 (Spike).
  - **Fallback:** a 1-sample *mask pre-pass*.
    - Encode an encoder on our own `stencil8` array texture: render context, `drawMaskOnStencilAttachment(value: 0x80)`, `endEncoding`.
    - At the start of the scene pass, a fullscreen draw samples that stencil as a texture (`x32_stencil8`/`stencil8` view) and runs `discard_fragment()` where the value ≠ 0x80, with stencil op `replace 0x80`.
    - Sky and environment pipelines then test `stencil == 0x80`. Strokes ignore the stencil.
- If neither works, Portal ships later (P2) and the mode menu hides it. MR and VR are unaffected.

### 5.6 Per-sketch remembered mode

- **Persistence is owned by the app-model spec (§1.7, §4.10).** The mode and Crown amount (`ImmersionState`) are stored per sketch under the private `Plume` metadata key (`Plume.Immersion`). The app-model spec also defines the precedence on open:
  1. the per-sketch value;
  2. the environment for Tilt Brush and Open Brush files when the user prefers that;
  3. `Preferences.defaultImmersion`.
- The key is safe for Tilt Brush and Open Brush:
  - Tilt Brush deserializes `metadata.json` with a default `JsonSerializer` (`SaveLoadScript.cs:198`), whose `MissingMemberHandling` is `Ignore`, so unknown keys are skipped.
  - TiltFormat keeps unknown keys losslessly (`JSONValue`).
  - Re-saving in Open Brush drops the key, which is acceptable.
- **The renderer side** (ENV-04):
  - apply the restored `ImmersionState` before the first frame, so a VR sketch opens without an MR flash. `EnvironmentLibrary` starts loading at `.resetSketch`.
  - honour `useEnvironmentLightingInPassthrough` (app preference) by choosing env lights instead of the passthrough preset in MR.

---

## 6. Environments and Tilt Brush content rendering

A separate content agent imports the assets. The renderer consumes them under the contracts below. If an asset is missing, the renderer degrades rather than failing: gradient sky, no meshes, no dust.

### 6.1 Inventory (from `environments.json` and upstream prefabs)

| Preset | Sky | Reflection cube | Prefab content | Upstream materials → our shader |
|---|---|---|---|---|
| Standard | clear/gradient | threelight × 0.3 | Standard.fbx, GroundDisk, GroundUnderside, DustMotes | TiltBrush/Standard (Specular setup) → `fs_env_diffuse(_lightmap)`; BlackDoubleSided (TextureNoFogNoCull) → `fs_env_black`; DustMotes → `fs_env_dust` |
| DressForm, Pedestal, NightSky | gradient or `nightsky` | threelight / milkyway | Stage meshes + ground + dust | same |
| Snowman | `snowysky` | threelight | snowman.fbx, HemiSphere, 2 particle systems (snow) | env diffuse + `fs_env_particle_add` |
| Space | `milkyway_PNG` (12000×6000 latlong) | milkyway | Moon, 6 particle systems (stars, 3 sun flares), Sun (SE Emissive Textured) | env diffuse, `fs_env_particle_add`, `fs_env_emissive` |
| Blue / White | gradient | threelight | AmbientGrid (crossfield.fbx) | `fs_ambient_grid` (additive, near/far fade) |
| Black / Example / Illustrative / PinkLemonade / Pistachio | colour or gradient | various | AmbientDust(Dim) | `fs_env_dust` |
| Hot / NoLights | colour / nightsky | — | none | — |

- The user requires the glTF-export environment shaders: `EnvironmentDiffuse` and `EnvironmentDiffuseLightMap` (`Support/GlTFShaders/Generators/EnvironmentDiffuse*-v1.0-*.glsl`). They are ported faithfully (§7.2).
  - In-app Unity used "TiltBrush/Standard (Specular setup)" with baked lighting, so environment parity goldens use looser thresholds (§9.1).
  - An `fs_env_standard` upgrade is P2.

### 6.2 Environment meshes (`.plumemesh`, produced by the content agent)

The renderer's minimum contract (the content spec owns the full format):

| Field | Type | Notes |
|---|---|---|
| Header | `"PLMS"`, version u32, submesh count, bounds | little-endian |
| Vertices | `PLEnvVertex[]` (44 B: position, normal, uv0, **uv1 = lightmap UV2**, color) | already in TB room-space convention (Unity LH, dm), placed by prefab transforms |
| Indices | u32 | |
| Submesh | index range, material record | |
| Material record | `kind` ∈ {diffuse, diffuseLightmap, blackNoFog, ambientGrid, emissiveTextured}, `baseColorTex`, `lightmapTex`, `baseColorFactor`, `uvAdjust` (scale.xy, offset.zw = glTF `u_UvAdjust`), cull, alphaMode | texture names refer to asset-catalog entries |

`EnvironmentMeshStore` loads each mesh into one private `MTLBuffer` per environment (blit from a shared staging buffer) and draws it with `tbRoomFromEnv = tbRoomFromScene`. Environments move with the scene pose, as in Tilt Brush.

### 6.3 Sky, reflection and IBL

| Item | Source | Runtime representation | Shader |
|---|---|---|---|
| Gradient sky | `skybox.colorA/colorB`, gradient direction (scene space) | uniforms | `fs_sky_gradient`: `lerp(A, B, (dot(dir, g)+1)/2)` (LinearGradient.shader) |
| Cubemap skybox | `skybox.cubemap` latlong → content agent → **cube texture set** (ASTC 6×6, ≤ 2048² per face, mipmaps) | `MTLTexture` cube | `fs_sky_cube`: `texCUBE(rot·dir)·tint·exposure` (Skybox.shader, `_SkyboxRotation` quaternion) |
| Reflection cube | `reflection.cubemap` (EXR/PNG) → **KTX (v1) rgba16Float**, 256² per face, mips GGX-prefiltered offline; or an unfiltered cube that `IBLPrefilter` filters at load (compute, ≈ 2 ms once) | cube with mips | `TBLighting.h::iblSpecular(N, V, perceptualRoughness)`: mip = r·(1.7 − 0.7r)·6 (Unity `UNITY_SPECCUBE_LOD_STEPS`) |
| Ambient | `ambientColor` (flat colour, `RenderSettings.ambientLight`) | uniform | `albedo · ambient` |

The sky is drawn as an inside-out cube in the sky bucket, at depth ε. It rotates with the scene pose (Tilt Brush parents the environment to the scene).

### 6.4 Environment particles (AmbientDust and others)

- Upstream these are Unity `ParticleSystem`s: AmbientDust, AmbientDustDim, DressForm, NightSky, Pedestal and Standard have 1 each (DustMotes), Snowman has 2, Space has 6.
- The content agent exports each system's module parameters as JSON: max particles, emission rate, start lifetime/speed/size/colour (constants or random ranges), shape (box/sphere + size), simulation space, velocity and noise, colour and size over lifetime (baked to 64-texel LUTs), texture sheet, material.
- **Stateless GPU particles.** No simulation state. Particle `i` in cycle `k = floor((t + φ_i)/life)` derives spawn position, velocity and size from `hash(i, k, seed)`, age = `t + φ_i − k·life`, and position = spawn + v·age (+ curl noise if the module uses noise).
  - `vs_env_particle` expands camera-facing quads from `instance_id`/`vertex_id`, facing the centre eye as brush particles do.
  - Deterministic, zero CPU, trivially paused.
- Shaders:
  - `fs_env_dust`: port of ParticleDustBokeh. It blends two half-atlas taps by `bokeh = (viewDepth − near)/_BokehDistance`, then ×2, then `TintColor`. Additive.
  - `fs_env_particle_add`: Unity legacy `Particles/Additive` for stars, flares and snow.
- Count budget: ≤ 20 k particles per environment, quality-ladder scaled by `lod.x`.

### 6.5 Texture loading and budget (`TextureLibrary`)

| Asset class | Container | Loader | Pixel format | Notes |
|---|---|---|---|---|
| Brush MainTex/BumpMap/AlphaMask/SecondaryTex | Asset-catalog **Texture Set** per texture, "Interpretation: **Data**" (no sRGB decode), mipmaps "All", compression ASTC 4×4 | `MTKTextureLoader.newTexture(name:scaleFactor:bundle:options:)` with `.textureStorageMode: .private`, `.textureUsage: .shaderRead` | `astc_4x4_ldr` | **Gamma rule:** must not be an `_srgb` format. If the catalog yields `_srgb`, make a non-sRGB view (`makeTextureView(pixelFormat:)`). `VERIFY(asset-catalog Data interpretation → ldr ASTC)` |
| Skybox cubes | Asset-catalog **Cube Texture Set**, ASTC 6×6, mipmaps | `newTexture(name:...)` | `astc_6x6_ldr` (cube) | Data interpretation (the sky is gamma-space too) |
| Reflection cubes | KTX v1 rgba16Float with mips (HDR) | `MTKTextureLoader.newTexture(URL:)` (`VERIFY(KTX1 cube + mip support)`); else raw `.plumecube` read by us | `rgba16Float` | ≤ 256² per face |
| Env mesh base/lightmap | Texture Sets, ASTC 6×6 (lightmap ASTC 4×4) | name | ldr | Lightmap ×2 decode as in the GLSL |
| UI icons, palette sprites, SDF font | Texture Set atlas, RGBA8 or ASTC 4×4 (icons), R8 SDF | name | | Crisp UI; mips on |
| Audio | generated | — | rgba16Float 512×1 / 256×1 | 3-deep ring |
| PlumeLab / tests fallback | PNG under `Resources/Brushes/<name-guid>/` | `MTKTextureLoader(URL:)` with `.SRGB: false`, `.generateMipmaps: true` | rgba8Unorm | Used when the catalog entry is absent (macOS dev, CLI tests) |

- KTX2 is not supported by `MTKTextureLoader`. We avoid it rather than writing a Basis/zstd decoder.
- Resident budget (`TextureLibrary.Budget`, LRU by last-used frame, evicting only textures unused for at least 3 epochs):

| Pool | Budget | Basis |
|---|---|---|
| Brush textures | 64 MB | The full brush set is ≈ 48 MB as ASTC 4×4 with mips (75 textures; 26 at 1024²). Loaded lazily per brush in the sketch or picker |
| Environment (sky + reflection + meshes + lightmaps) | 48 MB | One environment resident, plus one during cross-fade (peak 96 MB, then evict) |
| UI atlases | 16 MB | |
| Render targets (§4.4) | ≈ 75 MB | +16 MB with the shadow map |

---

## 7. Shader port plan

### 7.1 Header ports

| MSL header | Ported from | Contents | Notes |
|---|---|---|---|
| `TBBrush.h` | `Brush.cginc`, `ColorSpace.cginc`, `MobileSelection.cginc` | `bloomColor(color, gain)` (exact: min-channel floor `0.05·length`, `pow(·,2.2)`, `×2·exp(10·gain)`); `GetAnimatedSelectionColor`; `randomizeByColor`, `randomNormal`, `musicReactiveColor`, `musicReactiveAnimation(WorldSpace)` (TB room space); `TbVertToSrgb` = identity, `SrgbToLinear` approximations (Toolkit only, unused); HSV/HSL helpers; `AddSelectColor` with the per-eye colour from `views[amp].selectionColor` | `unity_StereoEyeIndex` → `amp_id`. `kDecimetersToWorldUnits = 1` (we shade in dm) |
| `TBParticles.h` | `Particles.cginc` | `_RotatedQuadCorner`, `OrientParticle_WS` using **centre eye** pos/up, `_ParticleUnpackTime` (negative = preview shrink with `gazeOrigin.w`), `GetParticleHalfSize`, `SpreadProgress`, `SpreadParticle` | Corner from `PLParticleVertex.corner & 3`, not `vertex_id` |
| `TBNoise.h` | `ThirdParty/Shaders/Noise.cginc` (Ashima, MIT, header kept) | `snoise` 2D/3D/4D, `curlX/Y/Z` | Heaviest VS code; `half` variants behind the LOD rung |
| `TBFog.h` | `Fog.glsl` + Unity | `f = saturate(exp2(−(density/ln2)·z))`, z = view depth in TB units (`dot(p − eye, fwd)`); mode 1 `mix(fogColor, c, f)`; mode 2 `c·f, a·f` | Additive shaders are not fogged (02 §3.3) |
| `TBVertexFetch.h` | — | `BrushVertex fetch(uint vid)` switching on `FC_FAMILY`; unpack `uchar4` → `float4/255` (gamma data) | |
| `TBCommon.h` | — | `struct FragOut { float4 color [[color(0)]]; ushort id [[color(1), function_constant(FC_TRACKING_OUT)]]; half glow [[color(2), function_constant(FC_GLOW_OUT)]]; }` and varyings | |

`tex2Dlod(…,0)` becomes `sample(s, uv, level(0))` in vertex shaders, `ddx/ddy` become `dfdx/dfdy`, `frac` becomes `fract`, `lerp` becomes `mix`, `fmod` stays C semantics, and `discard` becomes `discard_fragment()` (after derivative work).

### 7.2 Lighting library (`TBLighting.h`)

| Function | Source | Used by |
|---|---|---|
| `surfaceSpecularGloss(N, L, V, lightColor, albedo, specColor, gloss)` | GlTF `SurfaceShader.glsl` (Unity 5.5 StandardSpecular emulation: Disney diffuse, GGX D, Smith-joint V, Schlick F, `sqrt` specular for **gamma-space** rendering) | Standard family, Hypercolor, WigglyGraphite, Disco, LightWire, Petal, NeonPulse, DiamondHull, env (spec 0) |
| `shShaderWithSpec(N, L, lightColor, diffuse, specColor)` | `SurfaceShader.glsl` (light 1 is `ForceVertex` → SH; diffuse × `(1 − gray(spec))²`) | All lit |
| `lambert(N, L, lightColor, diffuse)` | `SurfaceShader.glsl` | Diffuse family (light 0), plus `shShader` for light 1 |
| `ambient(albedo)` | `albedo · ambientColor` | All lit |
| `iblSpecular(N, V, specColor, gloss)` | Unity StandardSpecular GI (missing from the GLSL): `F_schlick(specColor, NdotV) · cube.sample(R, level(mip(1−gloss))) · reflection.x` | Standard family (desktop look), DiamondHull |
| `shadow0(posTbRoom)` | hard PCF 2×2 on the light-0 map (`FC_SHADOWS`) | M5 tier |
| Environment variants | `EnvironmentDiffuse(LightMap)` fragment GLSL: `computeLighting(N, albedo)` (spec 0, gloss 0) × `2·lightmap(uv1)`, `ApplyFog`, `alpha = mask` | `fs_env_diffuse` (`FC_LIGHTMAP`) |

- Light directions are in TB room space, transformed by `xf_CS` from scene space. Lights are parented to the environment (`SceneScript.cs:152-167`).
- Calibrate against Unity captures, not the GLSL "fudge" factors (e.g. Hypercolor `colorMultiplier = 0.5`).

### 7.3 Fog

The fog density is divided by scene scale on the CPU (`SceneSettings.cs:155-161`), so fog stays consistent as the user scales the sketch. `FC_FOG` is true only for shaders that fogged in Unity (the table's `FOG`). The fog mode comes from `FrameUniforms.fogParams.y`, per the immersion mode (§5.3).

### 7.4 Gamma-space rule (D6), stated once

1. Vertex colours are used raw (`uchar4/255`), since Tilt Brush vertex colours are sRGB-encoded values.
2. Textures are sampled from non-sRGB formats (`astc_*_ldr`, `rgba8Unorm`). The hardware never linearizes.
3. Lighting, blending, fog and bloom all operate on these gamma values in `rgba16Float`.
4. The conversion to linear happens **once**, in `fs_composite` (exact sRGB EOTF), followed by sRGB→P3 and premultiply.
5. Alpha-to-coverage sharpening uses the mobile Standard formula `a' = (a·(1 + mip·_MipScale) − cutoff)/max(2·fwidth(a), 1e-4) + 0.5`.

### 7.5 Audio uniform textures

`AudioTextures` owns a 3-deep ring of `_WaveFormTex` (512×1, rgba16Float: raw, smoothed, low-pass, high-pass) and `_FFTTex` (256×1: FFT, FFT×curve, peak, band levels), plus four float4s in `FrameUniforms`. Sources (mic or in-app player tap) and DSP belong to the audio spec. The renderer contract:
- `.audioFrame` at ≤ 90 Hz.
- With audio off, the `FC_AUDIO = false` pipelines are used, and `beatOutputAccum` stays at its last value (0 at start). ChromaticWave reads it unconditionally (02 §2.2 #33).
- Toggling audio swaps the pipeline set. Both sets are warmed for the sketch's brushes.

### 7.6 Selection tint and outline

- **Tint.** Selected strokes draw from the selection canvas with `params.y = 0.5`. Opaque shaders compute `c = mix(c, views[amp].selectionColor, 0.5)` (`AddSelectColor`). Additive shaders compute `selectionColor · tex`. Per-eye colours hue-cycle with a stereo offset (`SelectionEffect.cs:99-106`).
- **Outline.** `SelectionOutlinePass` draws selected subsets into a ½-res r8 mask (depth test off, as `GrabHighlightMask.shader`), blurs it separably, and the composite draws the outline where `blur > _OutlineWidth` and `mask == 0` (`SelectionPostEffect.shader`). It uses screen-space mapping through the rate-map decoder so outline width stays constant under foveation.

### 7.7 Port order (most brushes unlocked per day first)

Counts are shipping stroke descriptors out of 66, excluding the 3 Blocks materials.

| Wave | Shaders | New shipping descriptors | Cumulative | Prereqs | Milestone |
|---|---|---|---|---|---|
| 0 | `vs/fs_fallback` (vertex colour) | all render, approximately | — | RND-09 | M1 |
| 1 | Unlit, CelVinyl, DoubleTaperedMarker | 8 | 8 (12 %) | SHD-01, fog | M1 |
| 2 | Diffuse×4 + DiffuseNoTexture | 14 | 22 (33 %) | Lambert + SH light 1 | M2 |
| 3 | Standard×2, Petal (WigglyGraphite moves to wave 7) | 16 | 38 (58 %) | Lighting lib, normal maps, A2C | M2 |
| 4 | Bloom (Light), AdditiveCutout, SoftHighlighter/VelvetInk | 4 | 42 (64 %) | Bloom v1 | M2 |
| 5 | Fire, Plasma, Rainbow, Streamers, Comet, ChromaticWave, Waveform | 7 | 49 (74 %) | `vs_ribbon`, audio textures | M3 |
| 6 | Particle core + Bubbles, Smoke, Snow, Embers, Stars, Dots | 6 | 55 (83 %) | TBNoise, TBParticles | M3 |
| 7 | Hypercolor×2, WigglyGraphite×2, Toon, Disco, LightWire, Electricity, HyperGrid, NeonPulse, DiamondHull | 11 | 66 (100 %) | Derivatives, multi-pass, curl | M4 |
| 8 | Experimental: DanceFloor, Faceted, TubeToonInverted, Wireframe, WaveformParticles, WaveformFFT, WaveformTube | 0 (old sketches only) | — | — | M5 |
| 9 | Blocks / Poly PBR materials | model import | — | — | P2 |

---

## 8. Performance budget and instrumentation

### 8.1 GPU budget per pass (app GPU time per frame, both eyes)

- The compositor shares the GPU. The app ceiling is **7.0 ms at 90 Hz** on M2 (02 §4.3).
- At 120 Hz on M5 the frame is 8.33 ms and the app ceiling is **5.5 ms**.
- The M5 column assumes a 1.35× GPU uplift and about 10 % more pixels (`VERIFY`). PRF-04/05 replace the estimates with measurements.

| Pass | M2 @ 90 Hz | M5 @ 90 Hz | M5 @ 120 Hz | Scales with |
|---|---|---|---|---|
| Selection mask (only while selecting) | 0.20 | 0.15 | 0.15 | selected verts |
| Scene: opaque + cutout strokes | 2.60 | 1.90 | 1.60 | verts (VS ×2 views), covered px |
| Scene: env meshes + sky (VR) | 0.40 | 0.30 | 0.25 | env, px |
| Scene: additive strokes | 1.40 | 1.00 | 0.90 | **overdraw**, curl-VS verts |
| Scene: env particles + overlay + tile resolve | 0.30 | 0.25 | 0.20 | particles, tiles |
| Bloom (4 octaves) | 0.80 | 0.55 | 0.50 | ¼-res px (physical) or angular grid (screen) |
| Composite (+ glow depth, portal mask) | 0.40 | 0.30 | 0.30 | drawable px |
| Shadow map (tier, amortized; off on M2) | 0.00 | 0.30 | 0.00 | casters |
| **Target total** | **6.10** | **4.75** | **3.90** | |
| **Ceiling** (governor steps down above 92 %) | 7.00 | 7.00 | 5.50 | |

**Render-thread CPU budget:**

| Stage | Budget |
|---|---|
| Update (inbox ≤ 1.5 ms) | ≤ 2.0 ms |
| Live strokes | ≤ 0.5 ms |
| Encode per drawable | ≤ 1.0 ms |
| **Total** | **≤ 4.0 ms** |

Loading throughput target: ≥ 5 M verts/s across P-cores.

### 8.2 Draw-call budget

| Item | Typical | Ceiling | Lever |
|---|---|---|---|
| Visible arenas × runs (strokes) | ≤ 200 | 450 | Compaction keeps runs ≤ 8 per arena; arenas capped at 1 M verts |
| Multi-pass extras (Toon ×2, Electricity ×3) | ≤ 30 | 60 | — |
| Environment submeshes + sky + particles | ≤ 30 | 40 | — |
| Overlay (palette, pointers, guides) | ≤ 40 | 60 | Atlas batching |
| Post dispatches and draws | ≈ 15 | 20 | — |
| **Total per drawable** (one amplified pass) | **≤ 300** | **600** | |

Tilt Brush needed about 190 batches of 16 K verts per pass *per eye*. Here, one amplified pass serves both eyes.

### 8.3 Vertex-memory budget and complexity meter

**Bytes per vertex** (vertex plus amortized indices):

| Brush shape | Bytes / vertex | Indices / vertex |
|---|---|---|
| Quad strip | ≈ 62 | ≈ 1.5 |
| Tube | ≈ 80 | ≈ 6 |
| Particles | 60 + 6 | — |
| Hull | 40 + ≈ 12 | — |

**Budget:**
- Stroke geometry ≤ **384 MB**, about 5 M verts.
- Textures ≤ 128 MB (§6.5).
- Render targets ≈ 75 MB.
- Total renderer GPU memory ≤ **≈ 600 MB**.
- `VERIFY(app memory limit on Vision Pro: os_proc_available_memory(), increased-memory-limit entitlement)`.

**`ComplexityMeter`** (Tilt Brush "tilt meter", `QualityControls.cs:384-411`, `GetStrokeCost`):
- cost = Σ verts × family weight. Weights: stroke 1.0, strokeUV1 1.2, particle 2.0 (overdraw), hull 1.0. Curl-noise brushes are ×3.

| Level | Meter | Effect |
|---|---|---|
| Green | < 30 % | — |
| Yellow | 30–60 % | The governor may engage |
| Orange | 60–100 % | RDP level 1 for `supportsSimplification` brushes on load; particle density 0.75 |
| Red | > 100 % (≥ 5 M verts) | Warning in the ornament; new strokes allowed up to the 6 M hard cap, then blocked with a message (never silently dropped) |

### 8.4 Instrumentation

**Signposts.** `RenderSignposts` uses `OSSignposter(subsystem: "com.100visionapps.plume", category: "Render")`.
- Intervals: `Frame`, `Update`, `InboxDrain`, `LiveStroke`, `Encode`, `Compaction`, `PipelineCompile`, `TextureLoad`, `EnvLoad`, `ModeTransition`.
- Events: `QualityRung`, `MissedFrame` (presentation index gap), `ArenaGrow`.

**GPU timing.**
- Each command buffer is labelled `Frame n / drawable k`, with `pushDebugGroup` per pass and per bucket.
- `MTLCounterSampleBuffer` timestamps at stage boundaries (`device.supportsCounterSampling(.atStageBoundary)`) give per-pass GPU ms. Fallback: `gpuStartTime/gpuEndTime`.
- Results feed the governor and the HUD (PlumeLab window; on device, a debug ornament).

**Instruments templates:**
- **Metal System Trace**: per-pass GPU timeline, shader timeline, encoder overlap.
- **Game Performance**: frame pacing, hitches, thermal state.
- **Time Profiler**: render-thread CPU, load tasks.
- **Allocations + VM Tracker**: IOAccelerator / IOSurface regions for GPU memory.
- **RealityKit Trace**: system compositor and render-server frame lanes on visionOS. `VERIFY` it shows CompositorServices apps.

**Automated perf tests.** PlumeLab XCTests use `XCTOSSignpostMetric(subsystem:category:name:)` on `Frame` and `XCTMemoryMetric`, rendering each PerfTest fixture 300 frames offscreen. Baselines are per Mac model.

**Field data.** MetricKit (`MXSignpostMetric` for `Frame`, hitch and memory metrics) in TestFlight builds.

### 8.5 Dynamic quality ladder (`QualityGovernor`)

**Inputs:**
- GPU-time EMA (α = 0.1);
- missed presentations;
- `ProcessInfo.thermalState`;
- the complexity level.

**Hysteresis:**
- Step down when the EMA exceeds 92 % of the ceiling for 20 frames, or on ≥ 2 misses in 60 frames.
- Step up when the EMA stays below 70 % for 300 frames.
- Thermal `.serious` forces ≥ Q2; `.critical` forces Q4.

| Rung | `layerRenderer.renderQuality` | MSAA | Bloom | Particle density (brush + env) | RDP simplifier | Other |
|---|---|---|---|---|---|---|
| Q0 | `maxRenderQuality` | 4× | 4 oct. from ¼, 2×2 downsample | 1.0 | 0 | shadows (if tier on) |
| Q1 | −0.1 | 4× | 4 oct., 1-tap | 0.85 | 0 | shadows off |
| Q2 | −0.2 | 4× | 3 oct. from ⅛ | 0.70 | level 1 (background regenerate + swap) | half-precision curl noise |
| Q3 | min | 2× | 3 oct. from ⅛ | 0.50 | level 2 | env particles 50 % |
| Q4 (emergency) | min | 2× | 2 oct. | 0.35 | level 2 | `minimumFrameRepeatCount = 1` (45 fps) |

- `renderQuality` changes are `VERIFY(runtime-settable ≤ maxRenderQuality; requires foveation)`.
- Particle LOD is deterministic: a particle is kept iff `hash(seed, particleIndex) < density`. Dropped quads collapse in the vertex shader.
- MSAA changes swap to pre-warmed 2× pipelines. Each rung's PSOs are warmed at sketch load.

---

## 9. Test strategy

### 9.1 Golden images (PlumeLab / `xcodebuild` on the M4)

**Ownership.**
- The QA spec owns the harness (`GoldenImageTests.swift`, QA-07), the `imagediff` tool (QA-06), the storage layout (`Packages/PlumeRender/Tests/GoldenImages/<gpuClass>/`, `ParityReferences/unity/`), `GOLDEN_MODE`, and the regression thresholds:
  - fail if more than 0.2 % of pixels have ΔE2000 > 5, or the mean ΔE exceeds 0.8;
  - alpha is compared separately (|Δα| > 8/255 on more than 0.2 % of pixels fails).
- Those rules are not restated here. This spec defines what the renderer must provide, and the renderer-specific variants.

| Aspect | Renderer contract |
|---|---|
| API | `OffscreenViewProvider` (the QA spec's "OffscreenRenderer") + `RenderEngine.renderOnce(on:)`; the same code path as device rendering except the view provider |
| Determinism | `RenderSettings.deterministic`: time frozen at the QA value (`t = 1.0 s`), loaded particle birth times = 0, silent audio textures (all 0.5 waveform / 0 FFT), no governor, no culling hysteresis, fixed environment "Standard" lights, fog and clear colour, no environment meshes or dust for brush sets. Repeated renders on one GPU must be **bit-identical** |
| Cameras | QA's front / three-quarter / back cameras fitted to regenerated bounds (`Tests/cameras.json`). Plus renderer camera **C0** = `ThumbnailCameraTransformInRoomSpace` at 256², compared with the Unity thumbnail embedded in every `.tilt` (tier-0, report-only, mean ΔE ≤ 6). C0's FOV is the save-icon camera FOV, `VERIFY(m_LandscapeFov in the SaveIconTool prefab)`. `--export-cameras` writes TB room-space (LH, dm) poses for the Unity capture script |
| Renderer variants | `stereo` (2 fixtures; slice 0 must match mono); `foveated` (Light, Stars, Fire, Ink with the synthetic rate map; also renders with the fovea moved, for RND-24); `mr` (premultiplied RGBA over transparent: the glow policy, QA image set 1); `full` with environments (QA sets 2 and 4); `RND-GOLD-03` winding (= RND-22) |
| Parity targets for shader ports | Review-only, per the QA process. Targets: static brushes mean ΔE ≤ 3; animated, particle and audio brushes ≤ 5; environments ≤ 6. A port is "accepted" when graphics and design sign off the parity review |

### 9.2 Obtaining Unity reference captures

| Option | How | Fidelity | Cost |
|---|---|---|---|
| **A. Unity Editor script (preferred)** | Open the upstream project (`../TiltBrush`, Unity **2018.4.11f1**) or an Open Brush release still on the built-in pipeline (before the Unity 6/URP merge of Sept 2026; `VERIFY` which tag) on a PC or Mac editor in Monoscopic SDK mode. Add a throwaway `PlumeGoldenCapture.cs` editor script, kept outside the Plume repo. It reads `cameras.json` and, per fixture: loads via `SaveLoadScript`, hides panels and pointers, applies the Standard environment without prefab meshes, waits until t = 5 s then sets `Time.timeScale = 0`, renders the camera through `RenderWrapper` + SE bloom into a 512² RT at the given FOV, and writes PNG | Exact desktop look, our cameras | ≈ 1.5 d once; reruns are minutes |
| B. Open Brush offline render | `OpenBrush.exe Fixture.tilt --renderCameraPath <path> --outputPath <dir>` (monoscopic offline renderer, `Config.cs:466`), with camera-path files matching our cameras | Exact, but the camera-path format must be authored | `VERIFY` the flag still exists and the path format |
| C. Open Brush HTTP API | Load the sketch, move the spectator camera, save a snapshot via `localhost:40074` commands | Close (spectator camera post stack) | `VERIFY` command names |
| **D. Bootstrap without a PC** | Use the 256² Unity thumbnails embedded in every fixture (camera C0, tier-0 thresholds). An art reviewer then compares C1–C3 renders against Open Brush footage, and approved renders become the regression goldens | Approximate | Immediate; replace with A when available |

### 9.3 Unit tests (`PlumeRenderTests`, `xcodebuild test` on macOS)

- Layout tests: every struct's size and offsets, Swift vs header.
- Vertex-family packing per brush family.
- Batch-store property tests: random append, hide, show, destroy and compact sequences must keep:
  - runs = the coalesced active subsets;
  - no published range ever rewritten;
  - reclamation only after `epoch + 3`.
- Material table: all 85 GUIDs resolve; parameter fallback order; `CUT→off` demotion matches §3.
- Every `PipelineKey` compiles for each `RenderTargetLayout`.
- Composite math: EOTF, P3 matrix, premultiply, `glowCoverage` invariant.
- Bloom kernels vs a CPU reference on a synthetic impulse (energy and weights).
- Offscreen smoke test (OneStroke): non-empty, no NaN or Inf (GPU reduction).
- Immersion state machine: transition timelines, policy blend endpoints.

### 9.4 Simulator paths (visionOS 26 simulator on the M4)

| Works | Doesn't / differs |
|---|---|
| CompositorLayer render loop, `.mixed` / `.full` / `.progressive` styles (progressive rendering fixed in 26, 151925874) | **No foveation** (`supportsFoveation == false`): rate-map code is exercised only via PlumeLab emulation |
| Single view; `.dedicated` (or `.shared`) layout; dedicated per-eye pass code | **No layered layout**, so no amplification path; that is device only |
| Behaviour of all passes on the 1-sample fallback layout | Simulator Metal ≈ Apple family 2 (QA spec F4): no memoryless (private-only depth/stencil/MSAA), no 2× MSAA, **no sRGB writes** (`FC_MANUAL_OETF`), 256-B constant-buffer offsets, ≤ 14 constant buffers of ≤ 64 KB. Never use it for pixels or performance |
| `onSpatialEvent` pinch via pointer; **tracking areas and hover** (fixed in 26, 152101959) | **No hand tracking, no accessories**: use PlumeInput record/replay `InputFrame`s for live-stroke tests |
| World tracking (device anchor), passthrough stand-in environment | Tile shaders unavailable, so the 1-sample fallback layout is used |
| Immersion live-switch flow (functional) | Performance, thermal, real passthrough colour and contrast, hand/limb compositing |

### 9.5 Device-only paths (Vision Pro M2; M5 when available)

- Layered + amplification + foveation.
- MSAA tile resolve into `trackingAreasTextures`.
- Real gaze hover, and fingertip vs palette depth with `upperLimbVisibility`.
- The glow policy over real passthrough (SPK-02); bloom breathing under dynamic foveation (SPK-03).
- Live style switching and fallback timing (RND-25); the progressive portal mask (RND-31).
- Hands, Muse and PS VR2 painting latency (live strokes at `trackableAnchorTime`).
- 90/96/100/120 Hz pacing, quality governor and thermal soak (PRF-04/05).
- `.capture` drawables (Reality Composer Pro capture).

### 9.6 GPU frame-capture checklists (Xcode "Capture GPU Workload" on device)

| Pass | Check |
|---|---|
| Frame | Expected pass order (§4.4–4.7); no unexpected blits; 1 command buffer per drawable; `.capture` drawable separate |
| Scene | Rate map attached; `renderTargetArrayLength = 2`; amplification 2 with view mappings (0→0, 1→1); MSAA attachments **memoryless** with `.dontCare` or resolve, never `.store`; depth clear 0, compare `greaterEqual`, resolve `.max` into the drawable depth; bucket order; front-facing winding per §1.3; function constants per §3 on 5 sampled PSOs |
| Shaders | Shader debugger on 1 pixel each of opaque, cutout (A2C), additive: gamma values, no NaN; VS cost for Electricity / Smoke (curl) in the performance view |
| Tile resolve | Tracking texture holds the expected render values on palette controls and 0 elsewhere; glow distance min-resolved |
| Bloom | Octave sizes (¼, ÷3); clamp to 65000; energy plausible (no blow-ups) |
| Composite | Drawable format; alpha 1 in VR; MR alpha/depth invariant (inspect depth: glow cores non-zero, transparent pixels 0); premultiplied output |
| Memory | Resource list within the §6.5 / §8.3 budgets; no per-frame allocations (heap and transient pool reuse) |

---

## 10. Task breakdown

**Estimates.** Ideal engineer-days.

**Dependencies.**
- "ext:" marks work owned by other specs:
  - StrokeKit family ports (GEO);
  - SketchModel commands;
  - PlumeInput adapters;
  - the content importer (CNT), for asset catalogs, `.plumemesh` and particle JSON.
- Spikes produce a decision note in `docs/specs/notes/` and update this spec.

| ID | Title | Est. | Depends on | MS | Acceptance criteria | Test path |
|---|---|---|---|---|---|---|
| RND-01 | PlumeRender package skeleton, metallib loading + runtime-source fallback | 1 | — | M0 | Builds for macOS and visionOS sim with Xcode 26 on the M4; `RenderDevice` loads `default.metallib` from `Bundle.module`; CLI `swift build` uses the source fallback | unit, visionOS-sim |
| RND-02 | `PlumeShaderTypes.h` + `LayoutTests` | 1 | RND-01 | M0 | All §2.3 structs with `PL_STATIC_ASSERT`; Swift size and offset tests pass | unit |
| RND-03 | `ViewProvider` protocol + `OffscreenViewProvider` (mono/stereo, readback) | 1.5 | RND-01 | M0 | Amplified triangle into a 2-slice array on the Mac; PNG readback matches the expected image | unit, PlumeLab-mac |
| RND-04 | `RenderLoop` + `RenderEngine` skeleton (thread, inbox, uniform ring, epochs, semaphore 3) | 1.5 | RND-03 | M0 | 1,000 offscreen frames with flat memory; epochs complete in order; inbox thread-safety test | unit |
| RND-05 | App CompositorServices integration: `ImmersiveCanvasScene`, `PaintLayerConfiguration`, `CompositorViewProvider` (frame state machine, `queryDrawables`, `encodePresent`), test triangle | 2 | RND-04 | M0 | Simulator: space opens in `.mixed` and `.full`, triangle visible, capabilities logged, no "BUG IN CLIENT" | visionOS-sim |
| RND-06 | Poses and views: `ARKitPoseSource`, `computeProjection`, dedicated/shared/layered encode paths | 1.5 | RND-05 | M0 | Simulator: world-fixed triangle stays put as the camera moves; layered path compiles (verified on device in RND-12) | visionOS-sim |
| RND-07 | PlumeLab shell: `MTKViewProvider`, orbit camera, open `.tilt`, stereo + synthetic-foveation toggles | 1.5 | RND-04 | M0 | PlumeLab runs on the M4; toggles change the render | PlumeLab-mac |
| RND-08 | `VertexFamilies` packers (GeometryPool → stroke / strokeUV1 / particle / hull) | 1.5 | RND-02, ext: StrokeKit | M1 | Per-family round-trip tests incl. particle corner and uv1 semantics; byte layout = header | unit |
| RND-09 | `BrushPipelineFactory`, `ShaderCatalog`, `BrushMaterialTable`, fallback PSO | 2.5 | RND-02 | M1 | All 85 GUIDs resolve (unknown → fallback); param fallback test (Toon `OutlineMax` = 0.005); wave 0–1 PSOs compile for device and simulator layouts | unit |
| RND-10 | `GPUBatchStore` v1: append-only arenas, growth, subsets, single run, per-canvas uniforms, snapshot | 2 | RND-08 | M1 | 100 k strokes appended in file order; growth never rewrites published ranges (validation layer clean) | unit |
| RND-11 | Sketch load path (TaskGroup regenerate → pack → ordered, budgeted append) + matrix chain §1.2 | 1.5 | RND-10, ext: StrokeKit, TiltFormat | M1 | `Simple.tilt` loads progressively; placement matches metadata scene pose and scale | PlumeLab-mac |
| RND-12 | Scene pass v1: single-sample HDR, reverse-Z depth into drawable, rate map, layered + amplification, buckets | 2 | RND-06, RND-09, RND-10 | M1 | **Device:** correct stereo, foveation on, no validation errors; simulator dedicated path works | device, visionOS-sim |
| RND-13 | Composite v1: clip → EOTF → P3 → premultiply; MR alpha = coverage; VR clear | 1 | RND-12 | M1 | `CompositeMathTests` ≤ 1/255 vs CPU; device: opaque strokes over passthrough with correct colours | unit, device |
| SHD-01 | MSL header ports: `TBBrush.h`, `TBCommon.h`, `TBVertexFetch.h`, `TBFog.h` | 1.5 | RND-02 | M1 | Compiles; `bloomColor` and selection helpers match a CPU reference in a GPU unit test | unit |
| SHD-02 | Unlit family + fallback (`vs/fs_unlit`, `fs_celvinyl`, `vs_double_tapered`) | 1 | SHD-01, RND-09 | M1 | Marker, Wire, Taffy, DotMarker, CelVinyl, DoubleTaperedMarker render; first goldens recorded | PlumeLab-mac |
| RND-14 | `TextureLibrary` v1 (PNG fallback + catalog name path, non-sRGB rule, `SamplerCache`) | 1.5 | RND-09 | M2 | Textures sampled as gamma data (test: 50 % grey PNG reads 0.5); missing texture → white + log | unit, PlumeLab-mac |
| RND-15 | `LiveStrokeRing` + `LiveStrokeSource` hook after `waitUntilOptimalInput` | 1.5 | RND-10 | M2 | 9,000-vert live stroke ≤ 0.5 ms CPU; no flicker on finalize; 4 symmetric pointers | unit, visionOS-sim (replay), device |
| RND-16 | Batch store v2: visibility via runs (undo/redo), destroy, epoch reclamation, tail truncation | 2 | RND-10 | M2 | Property tests (§9.3); undo/redo issues zero GPU writes; memory reclaimed only after epoch + 3 | unit |
| RND-17 | 4× MSAA memoryless + A2C + depth resolve `.max` + tile-resolve kernel (with 1-sample fallback layout) | 2 | RND-12 | M2 | Device: AA edges, correct drawable depth; capture shows memoryless MS attachments; simulator uses the fallback | device, visionOS-sim |
| RND-18 | Tracking-area attachment + wrist-palette contract (§4.8) | 2 | RND-17 | M2 | Device: system hover on palette controls; pinch delivers the identifier; a stroke in front blocks hover; fingertip occludes the palette when in front | device, visionOS-sim |
| RND-19 | `OverlayRenderer`: palette, pointer, brush-cursor primitives, SDF atlas, A2C edges | 2 | RND-14, RND-18 | M2 | Palette mock renders crisp at 30 cm; pointers for hand, Muse and PS VR2 (positions from PlumeInput) | PlumeLab-mac, device |
| SHD-03 | Lambert family + light-rig uniforms + SH light 1 | 1 | SHD-01 | M2 | Flat, Splatter, TaperedFlat, Bristles, MatteHull goldens approved; tier-0 vs thumbnails passes | PlumeLab-mac |
| SHD-04 | Lighting library `TBLighting.h` (StandardSpecular emulation, SH, ambient, IBL hook with neutral cube) | 2 | SHD-01 | M2 | BRDF functions match a CPU port of `SurfaceShader.glsl` to 1e-4 | unit |
| SHD-05 | Standard family + Petal: tangent normal maps, `[[front_facing]]`, A2C sharpening | 1.5 | SHD-04, RND-17 | M2 | Ink, OilPaint, Paper, ThickPaint, DuctTape, WetPaint, Icing, ShinyHull, Leaves goldens approved; Ink tier-0 passes | PlumeLab-mac |
| SHD-06 | Simple additive + `vs_ribbon` (Light, Highlighter, SoftHighlighter/VelvetInk, Additive) | 1 | SHD-01 | M2 | Additive leaves destination alpha untouched (test); Highlighter cutoff matches | unit, PlumeLab-mac |
| RND-20 | Bloom v1 (physical space, exact SE low-quality chain) | 2 | RND-12 | M2 | Impulse test matches the weights; Light.tilt tier-0 passes; ≤ 0.9 ms on M2 device | unit, PlumeLab-mac, device |
| ENV-01 | `LightRig` + passthrough lighting preset (P0 content) | 1 | SHD-03 | M2 | Lights rotate with scene pose; preset signed off by design in MR on device | PlumeLab-mac, device |
| PRF-01 | Signposts, GPU pass timers, HUD | 1 | RND-04 | M2 | Per-pass ms visible in PlumeLab and the device debug ornament; Instruments shows the intervals | PlumeLab-mac, device |
| RND-21 | Renderer side of golden tests: deterministic frame (time freeze, silent audio), camera fitting and export, C0 thumbnail suite, stereo/foveation/MR variants, `OffscreenViewProvider` API used by QA-07 | 1.5 | RND-07, RND-11, ext: QA-06, QA-07 | M2 | QA-07 renders all 36 fixtures through this API in < 3 min on the M4; repeated renders are bit-identical on one GPU | PlumeLab-mac |
| RND-22 | Winding and handedness golden (ADR 0003 "RND-GOLD-03"): FlatSingleSided, Toon, Disco front/back; light-0 direction sign | 0.5 | RND-21, SHD-03 | M2 | Single-sided strokes visible from the front only; decision recorded; ADR 0003 amended if needed | PlumeLab-mac |
| SPK-02 | **Spike: passthrough composite of additive glow** | 2 | RND-13, RND-20 | M3 | Device matrix over `glowAlpha` × `glowDepth` × `bloomScale` × dim on Light, Fire, Stars, NeonPulse over bright, dim and window backgrounds; verifies the alpha⇔depth invariant, ε-depth acceptance, drawable format and P3; decision memo sets `mrDefault` | device |
| SPK-03 | **Spike: bloom under foveation** | 2 | RND-20 | M3 | Physical vs screen-space bloom on device: halo breathing (video), 1-tap vs 2×2 shimmer, `[[position]]` semantics with a rate map, decoder API names, M2 timings; decision memo sets the default | device, PlumeLab-mac (emulation) |
| RND-23 | Composite policy implementation (glow alpha, glow depth cores + halos min-pyramid, `bloomScale`, fog modes) | 2 | SPK-02 | M3 | MR goldens (premultiplied PNG) pass; device: glows visible over passthrough, hands segment correctly around glow cores | unit, PlumeLab-mac, device |
| RND-24 | Bloom v2 (chosen space; angular octave sizing; 2×2 downsample option) | 2 | SPK-03 | M3 | Foveated-emulation goldens stable when the fovea moves (ΔE p99 ≤ 3 between fovea positions) | PlumeLab-mac, device |
| RND-25 | **Spike: live `immersionStyle` switching with CompositorLayer** | 1 | RND-05 | M3 | Note answering: does the `LayerRenderer` survive the change? Does `onImmersionChange` fire? Any system transition? Is the alpha-1 `.mixed` frame identical to `.full`? | device, visionOS-sim |
| RND-26 | `ImmersionTransitioner`: MR↔VR cross-fade (§5.2), renderer side of the fallback reopen (§5.4), `RenderSession` lifetime | 2.5 | RND-25, RND-23, ENV-03, ext: APP-18 | M3 | MR→VR→MR 10× without a visible pop (video review); fallback path keeps the sketch in place with gap ≤ 1.5 s; no GPU memory growth | device, visionOS-sim |
| ENV-02 | Sky: gradient + cubemap skybox, rotation, tint, exposure, scene fade, depth ε | 1.5 | RND-12 | M3 | Gradient-sky environments match tier-0 thumbnails' background; sky depth valid in VR | PlumeLab-mac, device |
| ENV-03 | Mode-dependent state tables (§5.3): clear, fog, lights, bloom, policy blending | 1 | ENV-01, ENV-02 | M3 | Unit test of the blended values at t = 0, 0.5, 1; PlumeLab mode toggle | unit, PlumeLab-mac |
| ENV-04 | Apply restored `ImmersionState` before the first frame; passthrough vs env lighting preference (§5.6) | 0.5 | RND-26, ext: APP-18 | M3 | A VR sketch opens directly in VR with no MR flash; the lighting preference switches the rig | unit, device |
| ENV-05 | `TextureLibrary` v2: asset-catalog texture and cube sets (ASTC + mips), KTX1 HDR cubes, LRU budgets | 2 | RND-14, ext: CNT catalogs | M3 | Brush textures load as non-sRGB ASTC; budget eviction test; cold load of a 20-brush sketch ≤ 150 ms | unit, device |
| SHD-07 | Emissive ribbons A: Fire, Plasma, Streamers, Comet | 2 | SHD-06, SHD-09 | M3 | Goldens at t = 5 s approved; audio on/off variants compile | PlumeLab-mac |
| SHD-08 | Emissive ribbons B: Rainbow, ChromaticWave, Waveform | 1.5 | SHD-06, SHD-09 | M3 | Same; ChromaticWave uses `beatOutputAccum` without audio | PlumeLab-mac |
| SHD-09 | `AudioTextures` + audio function-constant pipelines + warm-up | 1 | RND-09 | M3 | Synthetic sine input animates the Waveform brush; toggling audio causes no hitch (pre-warmed) | unit, PlumeLab-mac |
| SHD-10 | `TBNoise.h` + `TBParticles.h` (centre-eye billboards, spread, preview shrink) | 2 | SHD-01 | M3 | Noise matches a CPU Ashima port to 1e-5; billboards identical in both eyes (stereo golden) | unit, PlumeLab-mac |
| SHD-11 | Particles A: Bubbles, Smoke, Snow | 1.5 | SHD-10 | M3 | Goldens approved (animated thresholds) | PlumeLab-mac |
| SHD-12 | Particles B: Embers, Stars, Dots | 1.5 | SHD-10, SHD-09 | M3 | Goldens approved; Stars 800× sparkle does not produce NaN in bloom | PlumeLab-mac |
| RND-27 | Arena compaction + stereo frustum culling | 2 | RND-16 | M3 | Erasing 50 % of strokes compacts in the background with no frame > 11 ms; culled draws ≤ visible set | unit, PlumeLab-mac |
| RND-28 | Pipeline warm-up + `MTLBinaryArchive` | 1.5 | RND-09 | M3 | Second launch: no PSO compile signposts during the first 300 frames | device |
| RND-29 | Offscreen thumbnail for save (`thumbnail.png` 256², thumbnail camera) | 1 | RND-03, RND-20 | M3 | Saved `.tilt` shows a thumbnail in Plume and in Open Brush's sketchbook | unit, device |
| RND-30 | Unity reference bootstrap for QA-31: `PlumeGoldenCapture.cs` recipe (§9.2 A), cameras JSON, tier-0 C0 comparisons | 1.5 | RND-21, ext: QA-31 | M3 | All 35 PerfTest C0 comparisons within tier-0 thresholds; recipe doc ready for a PC run | PlumeLab-mac |
| PRF-02 | `QualityGovernor` (ladder §8.5) | 2 | PRF-01 | M3 | Synthetic GPU load steps down and back up with hysteresis; rung changes signposted | unit, device |
| PRF-03 | `ComplexityMeter` + vertex-memory budget enforcement | 1 | RND-16 | M3 | Meter levels match §8.3 on fixtures; hard cap shows a message and never drops strokes | unit |
| PRF-04 | Device perf pass on PerfTest fixtures (M2 hardware): fill the measured column of §8.1 | 1.5 | PRF-02 | M3 | P95 sketch at 90 Hz with app GPU ≤ 7 ms; report committed | device |
| ENV-06 | `.plumemesh` loader + `EnvironmentMeshStore` | 2 | ENV-05, ext: CNT meshes | M4 | All 15 presets' meshes load; bounds and placement match Unity screenshots | unit, PlumeLab-mac |
| ENV-07 | Port `EnvironmentDiffuse` / `EnvironmentDiffuseLightMap` + black no-fog + `AmbientGrid` + emissive textured | 1.5 | ENV-06, SHD-04 | M4 | Environment goldens within env-parity thresholds | PlumeLab-mac |
| ENV-08 | Reflection-cube IBL + `IBLPrefilter` | 2 | ENV-05, SHD-04 | M4 | Prefiltered mips match a CPU GGX reference; ShinyHull/Ink highlights show the environment | unit, PlumeLab-mac |
| ENV-09 | Environment particles (stateless GPU; dust bokeh, additive stars/flares/snow) | 2.5 | ENV-06 | M4 | AmbientDust/Space/Snowman visually signed off vs Unity video; ≤ 0.15 ms on M2 | PlumeLab-mac, device |
| ENV-10 | Environment switching (fade through black) + custom lights from metadata `Lights` | 1 | ENV-07 | M4 | Switching 15 environments leaks no memory; custom lights round-trip | unit, device |
| RND-31 | **Spike: progressive portal mask with intermediate MSAA targets** (§5.5) | 1.5 | RND-26 | M4 | Note: render context in the scene encoder vs mask pre-pass; sample-count constraint; edge quality | device |
| RND-32 | Progressive immersion implementation (portal stencil in scene + composite split) | 2 | RND-31 | M4 | Digital Crown portal: sky and environment only inside; strokes MR-composited outside; no edge artifacts | device, visionOS-sim |
| RND-33 | Selection tint (canvas override, per-eye hue colours) | 1 | RND-16 | M4 | Selected strokes tint at 50 %, additive replaced by selection colour × texture | PlumeLab-mac |
| RND-34 | Selection outline pass (½-res mask, blur, screen-space composite) | 2 | RND-33, RND-24 | M4 | Outline width constant under foveation emulation; ≤ 0.2 ms M2 | PlumeLab-mac, device |
| RND-35 | Selection transform bake (append transformed copy by `VertexSemantic`, retire original) | 1.5 | RND-33 | M4 | Baked geometry equals `GeometryPool` transform semantics (unit vs CPU); no flicker | unit |
| RND-36 | Stencil widgets and guides rendering (port of `StencilSurface.shader`), tracking areas for widgets | 1.5 | RND-19 | M4 | Plane, cube, sphere and capsule guides render with depth and hover | PlumeLab-mac, device |
| RND-37 | Offscreen capture API for export/share (high-res snapshot, turntable frames) | 1.5 | RND-29 | M4 | 4K snapshot and 120-frame turntable without stalls; matches goldens | unit, PlumeLab-mac |
| SHD-13 | Hypercolor + WigglyGraphite | 1.5 | SHD-05, SHD-09 | M4 | Goldens (animated thresholds) | PlumeLab-mac |
| SHD-14 | Toon (2-pass inverted hull, per-view NDC clamp) | 1 | SHD-02 | M4 | Outline thickness identical in both eyes (stereo golden) | PlumeLab-mac |
| SHD-15 | Disco + LightWire (VS displacement, derivative facets, HDR bulbs) | 2 | SHD-05, SHD-09 | M4 | Goldens; facet normal sign matches Unity (RND-22 conventions) | PlumeLab-mac |
| SHD-16 | Electricity (3-pass curl noise, uv1 ribbon) | 2 | SHD-10 | M4 | Goldens; VS cost ≤ budget on the Electricity fixture | PlumeLab-mac, device |
| SHD-17 | HyperGrid, NeonPulse, DiamondHull | 2.5 | SHD-04, SHD-09 | M4 | Goldens; HyperGrid quantizes in canvas space via `xf_I_CS` | PlumeLab-mac |
| PRF-05 | M5-hardware pass at 90/120 Hz + 30-min thermal soak | 1.5 | PRF-04 | M4 | ≤ 5.5 ms at 120 Hz on the P95 sketch or a documented rung; no thermal throttle to Q3 in 30 min | device |
| SHD-18 | Experimental A: DanceFloor, Faceted, Wireframe | 1.5 | SHD-02 | M5 | Old sketches with these GUIDs render like Unity (goldens from Unity A only) | PlumeLab-mac |
| SHD-19 | Experimental B: TubeToonInverted, WaveformParticles, WaveformFFT, WaveformTube | 2 | SHD-10, SHD-14 | M5 | Same | PlumeLab-mac |
| RND-38 | Shadow map for light 0 (quality tier; cached, re-render on change) | 3 | SHD-04 | M5 | Hard shadows match Unity captures; ≤ 0.3 ms amortized on M5; off on M2 by default | PlumeLab-mac, device |
| RND-39 | Comfort and accessibility: Reduce Motion freezes shader time and particle drift; flash limiting for HDR pulses | 0.5 | SHD-12 | M5 | With Reduce Motion on, animated brushes are static; toggle without hitch | device |
| PRF-06 | Release certification: perf, memory and thermal on PerfTest + 3 large sketches; Instruments baselines archived | 1.5 | PRF-05 | M5 | All budgets met or waived in writing | device |

**Count and effort per milestone** (renderer only):

| Milestone | Tasks | Ideal days | Exit gate |
|---|---|---|---|
| M0 Bootstrap | 7 | 10.0 | Simulator shows a triangle in the immersive space; PlumeLab runs |
| M1 First Light | 8 | 13.0 | A `.tilt` (Simple/Marker/Flat) renders on device in stereo, foveated, over passthrough |
| M2 First Stroke | 15 | 22.5 | Paint with hands using wave 1–4 brushes; palette hover works; undo/redo; save thumbnail placeholder |
| M3 MVP Alpha | 23 | 36.5 | P0: MR glow policy, bloom final, ribbons, particles, VR/MR switching with gradient sky, budgets and governor |
| M4 Beta | 18 | 30.5 | Environments, progressive, selection, guides, wave-7 brushes, M5 perf |
| M5 1.0 | 5 | 8.5 | Experimental brushes, shadows tier, comfort, certification |
| **Total** | **76** | **121.0** | ≈ 6 engineer-months of ideal days; ≈ 3.5 months with two engineers (one on core/post, one on shaders) |

**Cross-spec hooks.** Sibling specs refer to renderer work generically. These are the concrete task IDs:

| Sibling reference | Renderer task(s) |
|---|---|
| "RND frame loop" (input/UI, app-model) | RND-04, RND-05, RND-06 |
| "RND live stroke" (input/UI) | RND-15 (`LiveStrokeSource`, called after `waitUntilOptimalInput`) |
| "RND offscreen" (app-model thumbnails, QA-07 goldens) | RND-03, RND-21, RND-29, RND-37 |
| "RND progressive/layered" (app-model APP-18) | RND-12 (layered), RND-25/RND-26 (switching), RND-31/RND-32 (progressive) |
| Palette hover, tracking areas, hand depth (input/UI UIX-05, UIX-11, INP-19) | RND-17, RND-18, RND-19 |
| "RND model pipeline" (app-model, P2 imports) | wave 9 (`Model.metal`), post-1.0 |
| `RND-GOLD-03` (ADR 0003, QA set 5) | RND-22 |

---

## 11. Risks and open questions

### 11.1 Risks

| # | Risk | Impact | Mitigation | Resolved by |
|---|---|---|---|---|
| R1 | Additive glows vanish or look washed out over passthrough: alpha = 0 or invalid depth, bright rooms | The signature look is lost in the default (MR) mode | Composite policy (§4.7) with the alpha⇔depth invariant; `bloomScale`; dim-room option | **SPK-02** |
| R2 | Bloom under dynamic foveation "breathes", or 1-tap downsampling shimmers; GPU cost on M2 | Visual instability, budget overrun | Screen-space rate-map-aware mode; 2×2 downsample; angular sizing; governor rungs | **SPK-03** |
| R3 | A live `immersionStyle` change with CompositorLayer invalidates the layer or adds a system transition | MR↔VR is not seamless | §5.2 alpha-1 trick; §5.4 close-and-reopen fallback with the engine kept alive | RND-25 |
| R4 | The progressive portal mask cannot target our MSAA intermediates | No Portal mode | Mask pre-pass + stencil replicate; else ship Portal in P2 | RND-31 |
| R5 | Winding: ADR 0003 (flip) vs §1.3 (no flip) | Single-sided brushes inside-out | One function, `frontFacing(for:)`; golden test | RND-22 |
| R6 | Drawable `bgra8Unorm_srgb` not interpreted as Display P3, or format unsupported | Colour shifts | Probe `supportedColorFormats`; `rgba16Float` fallback; colour-chart test | SPK-02 |
| R7 | The simulator lacks memoryless storage, tile shaders and sRGB writes (confirmed, QA spec F4) | Simulator path diverges from device | 1-sample fallback layout (§4.4), `FC_MANUAL_OETF`; pixels and performance are judged on the Mac GPU and the device only | RND-17 |
| R8 | `r16Float` min-blend precision for glow distance; blendability | Glow depth z-fighting with hands | r32Float fallback (+14 MB) | RND-23 |
| R9 | SwiftPM Metal compile and include paths in packages | Build friction | Relative includes; source-compile fallback; worst case, move `.metal` into an Xcode framework target via XcodeGen | RND-01 |
| R10 | Float32 `_Time` precision after many hours (e.g. ChromaticWave `_Time.w×20`) | Jitter in long sessions | Session clock reset on sketch load; periodic functions wrapped (`fmod(t, 2πk)`) where safe; never rebase particle birth times (the sign encodes preview) | SHD-07/08 |
| R11 | Curl-noise VS and additive overdraw on dense sketches | Frame drops | Governor; particle LOD; half-precision noise; complexity meter | PRF-04/05 |
| R12 | App memory limit too low for 5 M-vertex sketches | Crashes on large files | Budgets §8.3, increased-memory-limit entitlement, RDP on load | PRF-03, PRF-06 |
| R13 | Asset-catalog textures decode as sRGB, or ASTC "Data" interpretation is unavailable | Gamma rule broken, everything too dark | Non-sRGB texture views; PNG fallback | ENV-05 |
| R14 | Content pipeline lacks lightmap textures, or particle export is incomplete | Flat-looking environments, missing dust | `FC_LIGHTMAP` off; particle JSON schema agreed early with the content agent | ENV-06/09 |
| R15 | StrokeKit family ports late | M1 slips | Fallback shader renders any family as soon as geometry exists; start with QuadStrip fixtures | ext (GEO) |
| R16 | Hand/limb compositing vs palette and glow depth in `.full` | Hands hidden behind UI | `.upperLimbVisibility(.visible)`; true depth contract (§4.8); device test | RND-18, RND-23 |

### 11.2 Open questions

1. **ARKit environment probes in MR.** Should MR lighting use ARKit environment probes (`EnvironmentLightEstimationProvider`, cube textures of the real room) for IBL and light direction instead of the fixed passthrough preset? This is P2. `VERIFY` availability and latency with a CompositorServices app.
2. **Glow look in MR.** Should MR expose the glow policy as a user setting ("Glow: light / contrast"), or as a single tuned default? Decide from the SPK-02 results with design.
3. **Selection outline vs mask.** With the per-draw selection tint, is the post-process outline still needed on visionOS (cost about 0.2 ms), or is the tint enough? Decide in M4 UX review.
4. **Metal 4.** Is Metal 4 (`supportsMTL4`) worth adopting post-1.0 for argument tables and residency sets? Not before 1.0.
5. **Environment shader for parity.** Should environments use `fs_env_standard` (Unity "TiltBrush/Standard (Specular setup)" + baked lighting) instead of the GLSL-export Environment shaders? The latter is what the user asked for; revisit after the ENV-07 goldens.

### 11.3 VERIFY index

| VERIFY | Where | Task |
|---|---|---|
| SwiftPM Metal include resolution; `default.metallib` in `Bundle.module` (Xcode 26) | §2.2 | RND-01 |
| MSL `offsetof` support | §2.3 | RND-02 |
| `drawableRenderContextStencilFormat` harmless in `.mixed`/`.full` | §4.1 | RND-25 |
| `bgra8Unorm_srgb` drawable = Display P3, supported | §4.1, §4.7 | SPK-02 |
| Device drawable size (physical, per eye) | §4.4 | RND-12 |
| Compositor accepts ε reverse-Z depth for the sky as valid | §4.4 | SPK-02 |
| `[[position]]` physical with a rate map in the composite pass | §4.7 | SPK-03 |
| MSL `rasterization_rate_map_decoder` method names, layered layer indexing; `copyParameterData`/`parameterBufferSizeAndAlign` | §4.6 | SPK-03 |
| `octave0DegreesPerTexel = 0.29°` vs Unity captures | §4.6 | RND-24 |
| `preferredSurroundingsEffect(.systemDark)` effective for CompositorContent | §4.7, §5.1 | SPK-02 |
| Live `immersionStyle(selection:)` change with CompositorLayer; `ImmersionChangeContext` field names | §5.1–5.2 | RND-25 |
| Close/reopen gap duration | §5.4 | RND-26 |
| Render context with MSAA / non-drawable attachments | §5.5 | RND-31 |
| `upperLimbVisibility(.visible)` behaviour in `.full`; fingertip vs palette depth | §4.8, §5.3 | RND-18 |
| Asset-catalog "Data" interpretation → `astc_*_ldr`; KTX1 cube + mips via `MTKTextureLoader` | §6.5 | ENV-05 |
| Importer emits sampler settings, `mipMapsPreserveCoverage`, shader `Properties` defaults; `_MipScale` value | §3.1 | RND-14, RND-09 |
| Lightmap textures available from the content pipeline | §6.2, R14 | ENV-06 |
| Thumbnail camera FOV (`m_LandscapeFov`) | §9.1 | RND-30 |
| Open Brush built-in-pipeline tag; `--renderCameraPath` and HTTP API commands | §9.2 | RND-30 |
| Light-direction sign convention (surface→light) | §2.3 | RND-22 |
| `layerRenderer.renderQuality` runtime-settable ≤ max | §8.5 | PRF-02 |
| M5 GPU uplift; app memory limit | §8.1, §8.3 | PRF-05, PRF-03 |
| RealityKit Trace shows CompositorServices frame lanes | §8.4 | PRF-01 |
