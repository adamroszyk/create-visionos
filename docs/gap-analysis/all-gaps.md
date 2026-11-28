# Every gap, grouped by workstream

Generated from the per-area reports (see `README.md`). One row per feature or behaviour; `Done` rows are kept so you can see what already matches upstream. Full detail (upstream `path:line`, notes) is in the report named in each row's ID prefix; `all-gaps.csv` has the same data in machine-readable form.

## T1: Brush identity: textures, shaders, lighting, glow

What a brush *looks* like: per-brush shaders and textures ("sprites"), lighting, bloom, particles, animation, plus the cursor, size ring and preview line that tell you which brush you hold.

### T1 / P0 (29)

| ID | Feature | Status | What is missing or wrong | Effort |
|---|---|---|---|---|
| BRR-01 | Per-brush shader and material binding (a table descriptor -> shader function + material constants, one pipeline per shader, per-brush uniform block) | Done (was Stub; wave 1) | All 48 brushes run the single fs_brush (Shaders/Brush.metal:78-98). _Cutoff, _Shininess, _SpecColor, _Color, _EmissionGain, _Scroll*, _ScrollRate, _SpreadRate, _TintColor never reach the GPU. Prerequisite for every other BRR row. | M |
| BRR-02 | Load brush textures: bundle, decode non-sRGB, generate mips, lazy per-brush residency | Done (was Missing; wave 1) | No brush texture exists on the GPU. This is the direct cause of the seed complaint (section 4.1). | M |
| BRR-03 | Bind textures and a sampler in the brush pass | Done (was Missing; wave 1) | Fragment functions cannot sample. | S |
| BRR-04 | Pass uv0 (and tangent) to the fragment stage | Done (was Missing; wave 1) | Even a correct texture would have no coordinates. Particle family has uv0 at +36 (u, v, roll, birth). | S |
| BRR-05 | Alpha-mask cutout for the 14 AlphaMask picker brushes (discard at _Cutoff per brush; depth write on; output alpha 1) | Done (was Wrong; wave 1) | Ink, Marker (the app's default, App/Plume/AppModel.swift:109), OilPaint, ThickPaint, WetPaint, TaperedMarker, TaperedFlat, Splatter, DuctTape, Paper, CoarseBristles, WigglyGraphite, Hypercolor, CelVinyl render as solid full-quad ribbons: no bristle edges, no ink texture, Splatter/CoarseBristles are opaque squares. 29 % of the picker. | S |
| BRR-06 | Unlit brushes must not be lit | Done (was Wrong; wave 1) | Marker, TaperedMarker, Wire, UnlitHull, CelVinyl and DoubleTaperedMarker are darkened by up to 45 % depending on how the ribbon faces the light. | S |
| BRR-14 | Particle billboarding: rebuild a camera-facing quad from center, corner, vid & 3, rotation, half-size length(corner - center)/sqrt(2) | Done (was Missing; wave 2) | Bubbles, Embers, Smoke, Snow, Stars, Dots draw as randomly tilted flat squares that do not face the viewer (render evidence, section 4.1). | M |
| BRR-15 | Particle fragment stage: sprite sampling + per-brush maths (Bubbles rgb tint + untinted alpha highlight, Embers/Snow 2*color*tint*tex, Stars 800*pow(sin)^20, Dots rgb += rgb*a*300, Smoke/Snow SrcAlpha) | Done (was Missing; wave 2) | The sprites (soft puffs, snowflakes, 4 star shapes, bubbles with a white glint, round embers) are never drawn; each particle is a solid colour square. | M |
| BRR-33 | Import of brush textures and icons from upstream (75 textures, 78 icons, attribution) | Done | Nothing missing that the shaders need (all unfound texture guids are unsampled or orphan slots, 1.4). Height maps are copied unconverted (BRR-09). | S |
| BRR-34 | Brush icons visible in the brush chooser (128 px PNG per brush; atlas not required) | Done (was Missing; wave 1) | The user sees brush names but never a brush icon (a second reading of "brush sprites aren't visible"). | S |
| RPL-01 | Half-float HDR scene target; brush output may exceed 1.0; cleared every frame | Partial | The rgba16Float target and the clear exist, but nothing ever writes a value above 1: PR/Shaders/Brush.metal:82-95 outputs the raw vertex colour. See RPL-02. | S |
| RPL-02 | Emissive colour boost bloomColor(): cmin = 0.05*length(rgb) floor, pow(c, 2.2), rgb *= 2*exp(gain*10) (180x at gain 0.45) | Done (was Missing; wave 2) | Without it Light, Fire, NeonPulse and the other glow brushes are plain gamma vertex colour with a maximum of 1.0. Worked example in section 4.5: a Light stroke (0.3, 0.8, 1.0) becomes (12.7, 110.2, 180.0) upstream and clips to white except in the faintest fringe. Shader side is BRR-19. | S |
| RPL-03 | Sonic Ether Natural Bloom, low-quality chain as shipped (4 octaves, divisors 4,3,3,3, 5-tap linear blur, lerp 0.05127) | Done (was Missing; wave 2) | Whole feature. Exact constants and passes in section 4.3. Spec task RND-20 (2 d). | M |
| RPL-06 | Output stage: hard clip, no tonemap, gamma values written to an 8-bit backbuffer | Done | saturate then exact sRGB EOTF, sRGB to Display P3 matrix, manual OETF for non-sRGB drawables. Matches upstream clipping and ADR 0006. Verified by reading, and by rendering (section 4.5). | - |
| RPL-07 | Mixed-immersion composite policy: additive glow must carry alpha and depth or it vanishes over passthrough | Partial (was Partial; wave 2) | Implemented: alpha = max(h.a, min(0.6*luma(c), 0.85)), glow depth from the min-blended glow target. Not implemented or not read: glowCoreThreshold (:352), glowDepthMode (:355) and envOpacity (:356) are written but Composite.metal never reads them; dimSurroundings, fog policy; SPK-02 device matrix never run, so 0.6 / 0.85 are untested defaults. | M |
| RPL-09 | Anti-aliasing: MSAA 1/2/4 (PC L0-L2 = 1, L3 = 4, Quest = 2), FXAA on L1+, alpha-to-coverage for Standard cutouts | Missing | ADR 0006 and spec 4.4 promise 4x memoryless MSAA with depth and tile resolve, but none of it exists. Thin strokes alias and shimmer under foveation. Spec RND-17. Upstream desktop actually shipped MSAA 1 + FXAA, so MSAA 4x is an upgrade, not parity. | M |
| RPL-10 | Cut-out pass: AlphaTest queue, alphatest:_Cutoff, A2C on mobile; 29 of the 73 shipping descriptors are alphaMask (about 14 distinct picker brushes plus superseded versions, BRR-05) | Partial (was Wrong; wave 1) | Every cut-out brush (Marker, Ink, OilPaint, Paper, ThickPaint, Hypercolor, Splatter, WetPaint, Taffy, DuctTape, DotMarker, CelVinyl, TaperedFlat, ...) draws as a solid ribbon. Needs a cutout bucket (test + write, discard at 1 sample, A2C with MSAA), mip-sharpened alpha (a' = (a*(1+mip*_MipScale) - cutoff)/max(2*fwidth(a),1e-4) + 0.5, spec 7.4) and textures (BRR-02..05, BRR-40). | M |
| RPL-14 | Reverse-Z depth: opaque writes depth, additive and blended test only; resolved depth goes to the compositor | Done | Matches spec 4.4. Overlay depth contract (RPL-34) still missing. | - |
| RPL-31 | Batching (and the per-brush binding it enables, BRR-01): one pool per brush, 16-bit-index meshes with a soft 15,999-vertex limit, one renderer and instantiated material per batch | Done (was Partial; wave 1) | Much better draw count, but the arena key has no brush or material identity, and one PLMaterialUniforms block is bound per blend preset (PR/Core/RenderEngine.swift:387-397), so textured or per-brush-parameter shaders cannot be bound. Arena key must gain a material slot (brush guid) once 01a lands. | M |
| RPL-34 | Overlay render bucket for in-scene UI: opaque UI with depth write and A2C, tracking-area attachment, rounded-rect SDF | Missing | The renderer has no overlay bucket, no UI vertex layout, no hover attachment. Spec RND-18, RND-19. | L |
| RPL-35 | UI shader family: panels, buttons, atlas buttons, text (GpuText, ThreeDeeText), icons, progress bars, popups (Assets/Shaders holds 121 non-brush shaders, most of them UI or tool visuals; Assets/Materials holds 264 materials, mostly UI) | Missing | Cross-reference GUF-17 and PAN. Only the shader and material side is listed here. | L |
| RPL-36 | Colour-picker shaders (HSV, HSL, log-V variants) | Missing | See PAN. Needs the global pair and ColorSpace.cginc ports (Assets/Shaders/Include/ColorSpace.cginc:17-153). | M |
| RPL-45 | Stereo structure: layered target with vertex amplification, 3-frame uniform ring, own render thread | Done | Layered, dedicated and amplified paths are implemented; device verification is still pending per docs/CONTEXT.md (status section). | - |
| RPL-46 | Immersion modes: mixed and full render paths | Done | A live style change swaps the composite policy at once (App/Plume/AppModel.swift:158-161 then PR/Core/RenderEngine.swift:227-228); the cross-fade (RND-25/26) is not built and whether the layer survives a live change is still a VERIFY (spec 5.2). | - |
| BRG-07 | Brush size ring: a ring whose diameter is the brush size, shown on the pointer | Done (was Wrong; wave 2) | The cursor tracks size only for sizes 0.08 to 0.6 units. Measured: renders at size 1.5 and 3.0 have an identical cursor (same lit-pixel count, 581, and bounding box) while the strokes are 15 cm and 30 cm wide. For Smoke (1 to 2), Electricity, Embers the cursor never changes with the slider. It is a sphere, never a ring or disc matching a flat ribbon. Spec wants a ring (input-ui-tools-spec.md:1118, :1479). | S |
| BRG-09 | Preview line: the actual brush draws a tapering 0.2 s trail behind the idle pointer | Done (was Missing; wave 2) | This is how Tilt Brush shows what a brush looks like before you paint, and the feedback the user expects after changing brush. Needs a live preview brush, a 0.2 s pose FIFO, the 0.25 s delay, and rendering with the real brush material (which also needs the shader work in the renderer analysis). | M |
| ENV-01 | Scene lights reach brush shading: two directional lights (main per-pixel with hard shadows when the preset enables them, secondary per-vertex), HDR colour = colour × intensity, scene-space rotation, parented to the environment so they follow the scene pose | Partial (was Stub; wave 3) | A LightRig that writes the preset's lights (colour × intensity, rotation composed with the scene pose, to TB-room space) into PLFrameUniforms.light0/1 every frame; the per-brush shading itself belongs to the shader analysts | M |
| ENV-02 | Flat ambient colour from the preset (and custom lights) | Partial (was Stub; wave 3) | Wire preset/custom ambient into ambientColor; fade with environment transitions | S |
| ENV-03 | Lighting when no environment is shown: Plume's passthrough preset (fixed key and fill) and the useEnvironmentLightingInPassthrough option | Done (was Missing; wave 3) | Design and ship the preset (Standard's two lights are a sound start, see §4), setting, and blend with environment lighting by immersion mode | S |

### T1 / P1 (52)

| ID | Feature | Status | What is missing or wrong | Effort |
|---|---|---|---|---|
| BRR-07 | Lambert lighting for the Diffuse family (N.L x scene light 0, SH light 1, ambient) | Done (was Stub; wave 3) | Flat, TaperedFlat, DoubleTaperedFlat, Splatter, CoarseBristles, MatteHull, Spikes, Lofted look plausible but do not match Unity (half-Lambert versus clamped N.L, no second light). | M |
| BRR-08 | StandardSpecular emulation (Disney diffuse, GGX, Smith, Schlick, sqrt for gamma space, _Shininess as smoothness, _SpecColor, 2 lights + ambient + reflection probe) | Done (was Missing; wave 3) | Ink, OilPaint, ThickPaint, WetPaint, DuctTape, Paper, Icing, ShinyHull, Hypercolor, WigglyGraphite, Petal, Disco, LightWire show no specular. Paint brushes lose their glossy "wet" look (WetPaint shininess 0.85). | M |
| BRR-09 | Normal map shading from the shipped height PNGs (offline height-to-normal with per-texture heightScale + Sobel, or PerturbNormal derivatives with per-brush dispAmount) | Done (was Missing; wave 3) | 8 picker brushes (OilPaint, Ink, ThickPaint, WetPaint, DuctTape, Paper, Hypercolor, Icing) have no surface relief. If someone feeds BumpMap.png straight into UnpackNormal, it will shade wrongly because the maps are height fields. | M |
| BRR-10 | Double-sided shading: flip the normal on back faces | Done (was Missing; wave 3) | Back faces of DS ribbons are lit as if front-facing, so a ribbon seen from behind shades incorrectly. Petal's inside AO missing. | S |
| BRR-11 | Back-face culling for Cull Back shaders (SS variants, Icing, Spikes, Lofted, Disco, LightWire, Toon main pass) | Done (was Missing; wave 3) | Tube brushes with open/uncapped ends (Lofted 4-sided hard-edged, Spikes) show their interior and z-fight; SS variants double-shade. | S |
| BRR-12 | Additive blend factors per shader: SrcAlpha One for Highlighter, SoftHighlighter, VelvetInk, Smoke, Snow versus One One for the other 15; rgb * a in the fragment | Done (was Wrong; wave 1) | Highlighter/SoftHighlighter/VelvetInk add full-strength colour instead of alpha-weighted, so they look much brighter than upstream and ignore pressure opacity; Smoke/Snow likewise. | S |
| BRR-13 | Unity _Time clock available to shaders | Done | Not used by any shader yet. Float precision after hours (renderer-spec R10). | S |
| BRR-16 | Particle spread from birth origin (1 - exp(-_SpreadRate * age)), preview shrink with negative birth time | Done (was Missing; wave 2) | Particles pop at final position instead of fanning out; brush preview does not shrink. | S |
| BRR-17 | Particle drift, jitter, float-up, twinkle (per-brush _ScrollRate, _ScrollDistance, _ScrollJitter*, _SparkleRate) | Done (was Missing; wave 3) | Embers rise, Snow falls and fades (alpha = pow(1-abs(2(t-.5)),3)), Stars twinkle, Bubbles wobble, Smoke curls: all static. | M |
| BRR-18 | Noise library: snoise 2D/3D/4D, curlX/Y/Z | Done (was Missing; wave 3) | Needed by Smoke, Bubbles and Electricity (curl), ; spec TBNoise.h (SHD-10) not started. | S |
| BRR-19 | bloomColor gain curve (max(rgb, 0.05*len), pow 2.2, x 2*exp(10*gain)) and HDR emissive output for Light, Fire, Waveform, ChromaticWave, NeonPulse, LightWire bulbs, Electricity (D3D path) | Done (was Missing; wave 2) | The signature glow of Light, Fire, Rainbow, Electricity needs both this curve and the bloom pass (01b). | S |
| BRR-20 | Width pinch from the uv1 offset in the vertex shader | Done (was Wrong; wave 3) | DoubleTaperedMarker and DoubleTaperedFlat render full-width (no pointed ends); Electricity renders as a plain band. | S |
| BRR-21 | Electricity: 3 passes of curl-noise vertex displacement with width envelope; fragment colour * procedural^2 | Done (was Missing; wave 3) | Electricity is a flat red band (render evidence). | M |
| BRR-22 | Toon: inverted-hull outline pass, screen-space clamp _OutlineMax 0.005, colour brightened by 0.2*normal.y | Done (was Missing; wave 3) | Toon is a flat lit tube with no outline. | M |
| BRR-23 | Bespoke lit shaders: Disco (vertex wave, derivative facet normals, fake emissive), LightWire (bulbs, colour chase, HDR bulbs), Petal (gradient + inside AO) | Done (was Missing; wave 3) | Three picker brushes look like plain tubes/ribbons. | M |
| BRR-24 | Hypercolor: texture-red-driven RGB sine shimmer with _Time.z, normal map, spec | Done (was Missing; wave 3) | Renders as a solid ribbon in the stroke colour. | S |
| BRR-25 | WigglyGraphite: 6-frame flip-book at 12 fps (ceil(fmod(_Time.y*12, 6))) | Done (was Missing; wave 3) | Solid ribbon, no pencil texture, no wiggle. | S |
| BRR-26 | Procedural / scrolling HDR ribbons: Rainbow, ChromaticWave, Waveform, NeonPulse, Streamers, Fire (scrolling displaced sprite), Comet (3x scrolling noise + gradient.png colour ramp) | Done (was Missing; wave 3) | Each is a flat additive band (render evidence for Fire). 7 picker brushes. | M |
| BRR-30 | Sampler state and import settings recorded: wrap Repeat/Clamp per texture, filter, aniso, mip, mipMapsPreserveCoverage, convertToNormalMap + heightScale, size caps, _MainTex_ST tiling | Partial (was Missing; wave 1) | Planned SamplerCache default (repeat/trilinear/aniso 4) would wrongly repeat 17 clamp textures (edge bleed on stretched strokes). | S |
| BRR-31 | Texture packaging and budget: ASTC asset catalog, TextureLibrary LRU (64 MB brush pool), non-sRGB view | Missing | Without ASTC, 75 textures cost about 3x the memory and decode time of the spec's 48 MB estimate. | M |
| BRR-32 | Atlas row selection (4 V rows; 2x2 for particles/spray) | Done | Texture sampling still absent (BRR-02..04), so the UVs are produced but unused. | S |
| BRR-38 | Selection tint variants (SELECTION_ON, FRAG_MOBILESELECT, particle GetSelectionColor()*tex.r) | Missing | Dependency for the selection tool report; every ported fragment needs a selection branch. | S |
| BRR-40 | Alpha-to-coverage with edge-sharpened alpha for cutouts when MSAA is on (and _MipScale) | Missing | Upstream _MipScale is undeclared so it is effectively 0 (1.1); the spec default is wrong. | M |
| RPL-04 | Bloom amount follows immersion mode and backdrop brightness | Partial (was Missing; wave 2) | Needs a per-mode scalar in the composite uniforms and the transitioner (RND-23, RND-26). | S |
| RPL-05 | Bloom that survives foveation (physical versus screen-space octave grid, 2x2 first downsample to cut shimmer) | Partial (was Missing; wave 2) | RND-24 and SPK-03 are unrun. The upstream first octave is a 1-tap bilinear (.shader:392-401), which shimmers; the port should default to the 2x2 option. | M |
| RPL-08 | Glow halo depth (nearest-core distance spread by a min-pyramid) so faint bloom far from a core is not clamped to alpha 0 by the compositor | Missing | Without halos the outer bloom gets no depth and is dropped by the invariant. Moot until bloom exists. | M |
| RPL-11 | Blend-state coverage per brush: One One (about 21 shaders), SrcAlpha One (Smoke, VelvetInk, AdditiveCutout, Snow, SoftHighlighter, AdditiveScrolling), One SrcAlpha (BlocksGlass, BlocksGem), DstColor Zero (Multiplicative), BlendOp Max (mobile Rainbow, Bloom) | Partial (was Partial; wave 1) | All additive brushes use One One. Smoke, Snow, SoftHighlighter, VelvetInk, Highlighter get the wrong RGB weighting (should be SrcAlpha One; BRR-12 has the per-shader detail). No multiplicative preset. Upstream additive RGB uses Add and A uses Min (BlendOp Add, Min) for the exponent-alpha trick; Plume correctly leaves alpha alone instead. | S |
| RPL-12 | Face culling per brush (Cull Back for single-sided Standard, Diffuse, Hypercolor, WigglyGraphite; Cull Off for the rest) | Done (was Wrong; wave 3) | Single-sided brushes show their back faces. Needs the winding decision (RND-22, ADR 0003 versus spec 1.3) first. Overlaps BRG and BRR-11. | S |
| RPL-15 | Stencil use: selection mask (Ref 1, ZTest Always), UI unmask (Ref 0, queue AlphaTest+30), stencil guide widgets, portal render context | Missing | Prerequisite for RPL-17 (outline mask), RPL-38 (guides) and RPL-47 (portal). | S |
| RPL-16 | Selection tint: selected strokes live on SelectionCanvas with keyword SELECTION_ON, colour mix 0.5 with a per-eye hue-cycling colour (S 0.5, V 1, speed 0.5 Hz, right eye +0.2) | Missing | Spec RND-33 and 7.6; shader side BRR-38. Needs a selection canvas (second set of arenas or a per-stroke flag), params.y = 0.5 and the per-eye colour. Additive brushes apply the same macro after encodeHdr (HDR value halved, unit-range colour added: Bloom.shader:78-79). | S |
| RPL-17 | Selection and grab outline post effect (stencil mask, 1024 to 512 downsample, 7-tap blur, composite) with two variants (widget and stroke) | Missing | Spec RND-34 (needs RND-33, RND-24). Constants in section 4.4. Order matters: upstream runs the effect before bloom, the spec runs it after (gotcha in 4.4). | M |
| RPL-18 | Highlight registry and tool globals: RegisterMesh/UnregisterMesh every frame, HighlightForGrab, _GrabHighlightActiveColor, _GrabHighlightIntensity (1.0 / 0.5), _NoGrabHighlightIntensity (1 / 0), _BrushColor | Missing | Needs a renderer API (highlight(strokeKeys, widgetMeshes)) and the four globals. Widget side is WDG/TIN. | S |
| RPL-19 | GPU picking for eraser, selection and recolour: orthographic camera of radius r, 64x64 point RT, Intersection.shader writes batch id + triangle id, 16x16 downsample, async readback one frame later | Missing | The CPU-versus-GPU choice is an open question (section 5). If ported: per-stroke ids in a vertex attribute or [[primitive_id]] lookup, a tiny offscreen pass, and an asynchronous readback. Blocks eraser, selection, recolour (TIN, WDG). | L |
| RPL-20 | Per-frame frame-uniform plumbing: time, scene matrices, lights, ambient, fog, reflection, audio, gaze | Partial | Written: time (Unity _Time layout: Done), xf_CS/xf_I_CS (identity), light0Dir/Color, ambientColor (hard-coded constants). 11 of 17 slots are never written: beatOutput, beatOutputAccum, audioVolume, peakBandLevels, fogColor, fogParams, light1Dir, light1Color, reflection, gazeOrigin, lod. Only light0Dir is read by any shader (Brush.metal:89). | M |
| RPL-21 | Per-view and composite uniform plumbing | Partial | Unwritten: centerEyeUpTbRoom, selectionColor, reserved. centerEyePosTbRoom is set to the per-eye position (:365), but spec 7.1 wants the centre eye for particle billboarding. depthParams.x/.y (near, far in metres) are written as 0 (:370). PLCompositeUniforms: bloomWeights, bloomIntensity, glowCoreThreshold, glowDepthMode, envOpacity, outlineColor are never read by Composite.metal. | S |
| RPL-22 | Scene pose uniforms xf_CS / xf_I_CS (user moves, rotates and scales the world) | Stub | Becomes visible once world grab and scale exist: particle sizes, grid spacing and guide grid density depend on scene scale. | S |
| RPL-23 | Lights reach brush shading: two directional lights, HDR colour, flat ambient, reflection cube, hard shadow from light 0 | Partial (was Stub; wave 3) | The fake light is fixed in sketch space (does not rotate with the world), has no second light, no SH, no reflection, no user control. Full list in ENV-01..05, BRR-07/08 and spec 7.2 (TBLighting.h, SHD-03/04). | M |
| RPL-25 | Sky pass and full-immersion clear: gradient sky (LinearGradient) or HDR cubemap (Skybox), tint, exposure, rotation | Missing | See ENV-06, ENV-07, ENV-24. Renderer work: a Background bucket at reverse-Z depth epsilon (spec 4.4 bucket 4), clear alpha 1 in full mode, envOpacity cross-fade (RND-26), ENV-02. | M |
| RPL-29 | Shader permutation model: keywords SELECTION_ON, AUDIO_REACTIVE, HDR_EMULATED, HDR_SIMPLE, ODS_RENDER, SELECTION_EDGING, sub-shader LOD 150/200/201/400 chosen by Shader.globalMaximumLOD | Partial | No constants for lit, fog, audio, selection, cutout; the LOD ladder has no equivalent. Design decision for RND-09 (BrushPipelineFactory). | M |
| RPL-30 | Pipeline warm-up so first use of a brush never hitches (spawns every (shader, keywords) pair, 10 per frame) | Missing | A PSO compile on the render thread stalls the frame the first time a family/blend pair is drawn. Needs async warm-up plus MTLBinaryArchive. | S |
| RPL-32 | Per-batch bounds and frustum culling; bounds padded by m_BoundsPadding so vertex displacement is not culled | Missing | Arenas hold up to millions of vertices, so culling needs fixed-size chunks (or mesh-shader / indirect culling). Spec RND-27. | M |
| RPL-33 | Erase, undo and reclaim: disable by zeroing indices, truncate the tail, destroy empty batches, drop CPU copies after 60 frames | Partial | Erase and long sessions leak GPU memory; no compaction or epoch reclamation (RND-16, RND-27). | M |
| RPL-37 | Controller, pointer, teleport and line visuals (Pointer, PointerPulse, PointerScreenSpace, LaserPointerLine, TeleporterLine, TeleporterFeet, ControllerXRay, ControllerSwapEffect, ControllerActivationEffect, TransformLine, GripPulse, ...) | Partial | Hands replace controllers, so only pointer, brush-size preview and laser/ray visuals matter. | M |
| RPL-38 | Stencil guide widgets (cube, sphere, capsule grid with scene-scale-dependent density, back and front passes, _WidgetsDormant) | Missing | See WDG and spec RND-36. Needs xf_CS (RPL-22) and the two globals. | M |
| RPL-40 | Quality levels and governor: PC 4 levels, Quest 7 levels with FPS/GPU triggers and a 2 s bloom fade | Missing | See ENV-57. Spec PRF-02, ladder 8.5. Plume's lever is layerRenderer.renderQuality, MSAA rung, bloom rung, particle density. | M |
| RPL-41 | Complexity ("tilt") meter weights and memory budget | Missing | Spec PRF-03. Upstream weights range 1.0 to 8.5 per control point. | S |
| RPL-43 | GPU timing, signposts and in-app HUD | Missing | Spec PRF-01. Needed before any budget claim can be checked. | S |
| RPL-44 | Foveated rendering (rate maps) | Done | Default on, with a Studio toggle. Composite reads physical texels ([[position]] semantics is VERIFY in spec 4.7). | - |
| RPL-48 | Hands and surroundings in the immersive scene: upperLimbVisibility(.visible), optional preferredSurroundingsEffect(.systemDark) | Missing | Default hand visibility in .full is unverified (VERIFY in spec 5.3). Painting with tracked hands needs the user to see them. | S |
| RPL-50 | Offscreen tooling can show alpha (the thing the mixed policy decides) | Done (was Wrong; wave 1) | Cannot visually check coverage or compositing policy offline. Needs a premultiplied-alpha PNG option and a checkerboard backdrop in the CLI. | S |
| RPL-51 | Particle billboard orientation uses the eye camera (per-eye unity_CameraToWorld) | Missing | Shader side is BRR-14 and BRG; flagged here because the uniform contract is mine (RPL-21). Upstream is per eye in multi-pass; the spec chose the centre eye for stereo consistency. | S |
| BRG-08 | Pointer model with emissive colour tint (x (1 + 8) for glowing brushes) and outline | Partial (was Stub; wave 2) | No pointer mesh, outline or glow tint; same shape for all 51 brushes; no distinction between glowing and matte brushes. | S |

### T1 / P2 (17)

| ID | Feature | Status | What is missing or wrong | Effort |
|---|---|---|---|---|
| BRR-27 | HyperGrid: canvas-space position quantisation by lifetime (family C uv1.xyz size, .w birth) | Done (was Missing; wave 3) |  | S |
| BRR-28 | DiamondHull thin-film interference (Fresnel thinFilmReflectance, rim, needs normals + view direction) | Done (was Missing; wave 3) | Renders as flat additive solid. | M |
| BRR-29 | Hull brush materials (ShinyHull Standard spec 0.743, MatteHull Lambert, UnlitHull unlit) with faceted normals | Done (was Stub; wave 3) | ShinyHull has no highlight, UnlitHull is lit (BRR-06). | S |
| BRR-35 | Icon extras: audio-reactive overlay, active border, bloom swatch material for m_UseBloomSwatchOnColorPicker (9 picker brushes) | Missing | Colour-picker swatch of a bloom brush should show an HDR glow swatch. | S |
| BRR-36 | Hide compat-only brushes from the picker (DotMarker, Plasma, Taffy) | Done (was Wrong; wave 1) |  | S |
| BRR-37 | Audio-reactive branches in 20 brush shaders (AUDIO_REACTIVE, _BeatOutput*, _WaveFormTex, _FFTTex) | Done (was Stub; wave 3) | Nothing reacts to audio; also ChromaticWave reads _BeatOutputAccum.b even with audio off (ChromaticWave.shader:70). | L |
| BRR-39 | Fog in lit/unlit brush fragments (UNITY_APPLY_FOG) | Done (was Missing; wave 3) |  | S |
| BRR-41 | Bounds padding for GPU-displaced brushes so culling does not drop animated geometry (Embers 0.63 m, Snow 0.31 m; bounds.Expand(pad * 2 * METERS_TO_UNITS)) | Missing | Matters as soon as vertex animation (BRR-17, 21) or any frustum/occlusion culling exists. | S |
| RPL-13 | Transparent sorting: Unity sorts transparent renderers back to front by batch bounds centre; additive is order-free; ZWrite Off | Partial | Additive is commutative, so fine. The single shipping alphaBlend descriptor (a Poly PBR template) and any future SrcAlpha OneMinusSrcAlpha content would need per-chunk depth sorting. Low impact today. | S |
| RPL-24 | Fog applied to Toon, CelVinyl, DoubleTaperedMarker, Unlit, StandardSingleSided, StandardDoubleSided and environment meshes; Exponential, density divided by scene scale | Missing | See ENV-04 and BRR-39. Needs TBFog.h (SHD-01) and the policy for mixed immersion (.off default). | S |
| RPL-26 | Environment additive bucket: AmbientGrid, dust bokeh, star and snow particles, ground-plane/chaperone overlay | Missing | See ENV-10, ENV-11. Draw after sky, no glow depth. The ground overlay (ZTest Always, queue Overlay) is probably unwanted in passthrough. | M |
| RPL-27 | Hard shadow map from light 0 (Unity "High Performance Desktop": shadows Hard, resolution High, distance 30, 1 cascade) | Missing | Casters are strokes and environment meshes. Optional quality tier. | L |
| RPL-28 | Audio-reactive globals: _WaveFormTex (512x1 RGBA: raw, 0.7-lerp "weird", 150 Hz low-pass, 2 kHz high-pass, all *0.5+0.5), _FFTTex (256x1), _BeatOutput, _BeatOutputAccum (x0.02), _AudioVolume, _PeakBandLevels, keyword AUDIO_REACTIVE | Missing | See ENV-36 and spec SHD-09. 34 brush shaders compile an AUDIO_REACTIVE variant (28 of them branch on it); BRR-37. Upstream quirk: val4 copies val3 (VisualizerManager.cs:372-373), so _AudioVolume.w equals .z. | M |
| RPL-39 | Swatch and icon shaders (SwatchBloom, SwatchAdditive, UnlitHDRColorButton, StandardforIcons, AudioReactiveBrushIcon) | Missing | See PAN-10 and BRR-35. | S |
| RPL-42 | Load-time stroke simplification (RDP) and auto level | Missing | No task ID owns the RDP port (spec only mentions it in 8.3 and R12). See ENV-58, research 01 (docs/research/01-brushes-geometry.md:419-422). | M |
| RPL-47 | Progressive (Portal) immersion | Missing | Spec RND-31/32. Platform feature, not Tilt Brush parity. | L |
| RPL-49 | Capture path: thumbnail camera, snapshot flash, TiltShift and Kino Vignette post effects, watermark blit | Partial | See SAV and WDG. TiltShift defaults _BlurAmount 5, _Center 1.1, _StepSize 0.0002, _Steps 16. | S |

## T2: In-scene UI system (the hand-anchored menu)

The Metal UI render pass, icon atlas, tracking areas and spatial events, hand placement of the palette, event-to-action routing, popups, and the rule that a UI pinch never paints.

### T2 / P0 (28)

| ID | Feature | Status | What is missing or wrong | Effort |
|---|---|---|---|---|
| GUF-01 | Panels placed on the non-dominant hand every frame: ring axis from a per-controller attach point, panels at radius 0.85 u, face outward, angle 120° apart | Stub | The computed pose is never applied to anything; no render; design differs (single billboard palette instead of a ring), which is a deliberate decision (CONTEXT D8) | M |
| GUF-02 | Attach frame derived from the carrying hand (controller: authored MainAxisAttachPoint; hands: wrist/knuckles) | Stub | Not fed from HandPose; chirality sign convention not verified on device (VERIFY) | S |
| GUF-03 | Per-frame driver: UI update runs every frame before input and tools | Missing | The PaletteSystem and a second live-source slot (RenderEngine.swift:82,232) | M |
| GUF-04 | Summon and dismiss: visible whenever the wand is tracked, hidden by grip/world-grab, tool request, loading; 125 ms scale in/out | Stub | Not running; the show pose (palm sideways, thumb up) is hard to discover; fist/world-grab inputs not produced by the app | S |
| GUF-07 | Switching content on the carrier (tabs / pages) | Stub | No state owner, no PaletteAction for tab or page, no animation | S |
| GUF-10 | Handedness: wand side pref, controller-swap gesture (40 mm, 130°/150°, 10 u/s²), roles swap, layouts follow | Partial | Paint-hand picker works; palette carrier and mirrored layout not connected to it; no swap gesture (hands have no equivalent, UI picker suffices) | S |
| GUF-12 | Pointing at UI: ray from the brush hand, flat panel collider, angle and reach gates, nearest-widget occlusion, sticky 6 u | Stub | No source feeds any of them; no controller aim path; no hover state outside the detector | M |
| GUF-13 | Per-component hit test in the panel plane; first match takes focus; hold-focus and steal-focus; off-click guard | Stub | No equivalent of manager-level active object or hold-focus for sliders with gaze-pinch beyond GazePinchHandler capture | S |
| GUF-15 | UI reticle at the hit point | Missing | Contact ring and hover marker | S |
| GUF-16 | Pointing at UI suppresses painting: brush hidden, pointer off, tool input eaten, panels cannot activate while trigger held | Missing | Arbitration window, UI claims, poke-zone eat (input-ui-tools-spec.md 1.6, INP-10) | M |
| GUF-17 | UI render pass: opaque UI with depth write, rounded-rect SDF, atlas quads, no bloom | Missing | Entire pass, pipelines, instance buffers, depth contract (renderer-spec 4.8 items 1 and 3) | L |
| GUF-18 | Tracking areas: per-control registration, hover effect, ID written to the attachment, ID-to-control mapping | Missing | Layer configuration, per-drawable registration, shader output, generation bump on layout change | M |
| GUF-19 | Spatial events (onSpatialEvent) to the render thread, gaze-pinch capture, pinch never paints when the ID is non-zero | Missing | Producer, SPSC ring, consumer; device-only verification (SPK-04) | M |
| GUF-20 | Icon art: 209 UI icons plus runtime atlas; brush icons | Partial | ui.* glyph set (undo, redo, tabs, tools, mirror, recenter, view modes) and an atlas builder (UIX-06) | M |
| GUF-22 | Panel visual language: opaque black body, baked outline border (0.01 u basic / 0.02 u advanced), emissive border tint, button shaders (75 % dim, inverted active, cutout), unavailable tint 0.4 | Missing | Design tokens, SDF equivalents, active/inactive/unavailable colour rules | M |
| GUF-23 | Button behaviours: hover pop 2 mm and x1.1, press 5 mm, fire on press-down, unavailable state | Stub | No visuals; decide press-down versus release per control (see section 4) | S |
| GUF-24 | Toggle buttons: _Activated look, state polled from the model, on-text and on-icon swaps | Stub | Binding to model state; look | S |
| GUF-25 | Command dispatch (GlobalCommands, about 100 values) with availability and active queries | Stub | No dispatcher; no isActive/isAvailable model; most upstream commands have no Plume analogue yet | M |
| GUF-30 | Sliders: nob at hit point, clamped, availability tint, stepped/power/undoable variants, tooltip on the nob | Stub | Size detents with ticks (spec 4.1), nob visuals, unavailable state | S |
| GUF-31 | Page navigation: brush grid slide at 8 pages/s, pad-swipe paging, nav buttons, prev/next, page-flip scale animation | Partial (was Wrong; wave 1) | Page change action, animation, swipe accumulation (threshold 0.4, BasePanel.cs:166,1075-1095) | S |
| GUF-47 | SwiftUI mirror of every palette action, VoiceOver labels, ornament | Partial | No ornament, no PaletteAction routing, immersion and brush choices not synchronised from the palette, not usable while the window is out of reach | M |
| GUF-48 | State sync both ways (PaletteActionRing main to render, PaletteMirror render to main) | Missing | Only main to render exists (PaintSettings.swift:32-42) and commits back (RenderSession.swift:18-20) | M |
| PAN-65 | UI icon set for panels (Resources/Icons, 422 files at 128 px) | Missing | Import and atlas; check licensing note | S |
| PAN-68 | Toggle and unavailable visuals (white frame + inverted icon; 0.4 tint) shared by every button | Missing | Part of the overlay shader | S |
| PAN-71 | Pointing model for panel controls (ray, poke, gaze-pinch with tracking-area IDs) wired to a rendered palette | Partial | UIX-04/05 render and registrar missing | L |
| PNL-26 | System actions always reachable while painting (the Admin panel: Sketchbook, Save, Clear, Settings/More, Share, mode toggle, memory warning) | Stub | The only way to save, start a new sketch or open the Sketchbook while in the space would be to leave it and use the Studio window (which does not have those either). Needs palette buttons plus Studio ornaments with the same actions (spec 1.8 parity rule) | M |
| PNL-90 | Popup/confirm framework: scale-in 0.1 s, open sound, click-away/gaze dismissal, replace in place, confirm/decline | Missing | SwiftUI .confirmationDialog/.alert in windows plus a small in-scene confirm for use while painting (spec 1.9 AlertCenter) | M |
| PNL-91 | The confirmations first-use flows need: Clear Sketch?, Load Sketch? (unsaved changes), Delete Sketch?, Save your sketch?, Load Complex Sketch? | Missing | Currently the destructive actions run immediately (StudioView.swift:154, AppModel.swift:136-156) | S |

### T2 / P1 (22)

| ID | Feature | Status | What is missing or wrong | Effort |
|---|---|---|---|---|
| GUF-05 | Discoverability hints on the carrier (menu hint, swipe hint, point-at-panels hint) | Missing | Pose hint / ghost outline / first-run prompt | M |
| GUF-08 | Alt-mode panels (Sketchbook, Settings, Camera, BrushLab, MemoryWarning) replace the ring; swipe to dismiss | Missing | In-scene or window flows; owned jointly with sketchbook analyst | M |
| GUF-09 | Admin panel: compact cluster (save, settings/more, share, advanced toggle, memory warning) whose buttons spring open on hover | Missing | Compact always-present cluster; Plume's bottom bar (undo, size, redo) is a partial analogue (PaletteLayout.swift:129-134) | M |
| GUF-11 | Grip/world-grab hides the carrier panels | Stub | App never produces gripOrWorldGrab; no world-grab state machine | S |
| GUF-14 | Panel becomes "active" under the pointer: border/icon tint 0.353 to white, x1.1 scale, 0.25 s grace, sound, title flip | Missing | Hover visuals for the palette body; the spec has per-control hover only (input-ui-tools-spec.md 4.7) | S |
| GUF-21 | Text: Oswald/Roboto TextMesh/TMP labels, tooltips, panel titles | Missing | Pre-rasterised labels in the atlas (spec 4.6), localisation | M |
| GUF-26 | Long-press button (0.3 s) and long-press-release button | Missing | Hold detection, popup spawn; spec has only hold-repeat | S |
| GUF-27 | Hold-repeat for undo/redo (0.5 s, 0.15 s) | Stub | No repeat generator in PokeDetector/GazePinchHandler; spec says 0.12 s | S |
| GUF-29 | Nav, mode, tool, panel, confirmation, save-and-X buttons | Missing | Only needed as the panels that use them are built | M |
| GUF-32 | Popup system: map from command to popup, scale-in 0.1 s, ghost collider, click-away and 0.2 s rule, eat input, delayed-command confirm | Missing | In-scene confirm/options flows (delete, clear, new sketch, exit); or map to SwiftUI alerts | M |
| GUF-33 | Tooltips: 3 types x 1-3 lines, shown on hover immediately, 83 ms grow, unavailable grey | Missing | Whole feature; icon-only palette needs it | S |
| GUF-35 | Panel registry: 34 PanelTypes, PanelMap per mode/SDK, instance per basic/advanced | Missing | Only needed if more in-scene panels are built | M |
| GUF-38 | Detach / pin the palette in the world as a fallback | Stub | Pinned pose (0.45 m ahead, 0.25 m below eye, 20° tilt), grab to move, persistence | M |
| GUF-41 | On-hand indicators of size and colour (pad ring, button emission, pointer preview) | Partial | No size dial near the carrier hand; no readout on the palette (size slider has no live preview) | S |
| GUF-43 | Pin cushion (radial quick menu), sectors, haptics, sounds | Missing | Radial menu model and rendering; middle-pinch trigger (INP-26) | M |
| GUF-44 | Controller console: clock, log, notification light, shown on wrist-turn | Missing | Notifications for save, memory, errors | M |
| GUF-45 | Audio set for UI (hover, click, disabled, panel activate, popup, slider step, flip, attach/move, mode switch, pin cushion) | Missing | Audio service, spatialised one-shots, assets (Apache-2.0 per docs/legal-and-licensing.md:17) | M |
| GUF-49 | Hand depth and occlusion for poke: upperLimbVisibility, depth-writing UI, contact ring | Missing | Content modifiers on the CompositorLayer, device checks | S |
| GUF-51 | Gating of UI by app state (loading, intro, memory exceeded, tool hides panels) | Missing | Tool and app-state hooks | S |
| GUF-52 | Selection tray and contextual option bars that appear with tools | Missing | Selection analyst owns content | M |
| GUF-53 | Palette Test Mode harness and PlumeLab simulated hands | Missing | Device acceptance tooling | M |
| GUF-54 | Docs say palette and painting are not done; code has painting but no palette | Done (was Wrong; wave 1) | Update status text so testers know what to expect | S |

### T2 / P2 (10)

| ID | Feature | Status | What is missing or wrong | Effort |
|---|---|---|---|---|
| GUF-06 | Ring rotation: touchpad swipe with inertia, stick snap of 120° with jiggle, 20° haptic detents, flip sound | Missing | Replaced by tabs for hands (GUF-07); controllers (PS VR2 stick paging, UIX-31) not built | M |
| GUF-28 | Multistate (carousel) button | Missing | Rotating-side control | S |
| GUF-34 | Panel title text and flair swatch | Missing | Optional; the cursor already shows brush colour (GUF-41) | S |
| GUF-36 | Basic/advanced mode, reveal spin, particles, sound, persisted | Missing | Product decision (section 5) | M |
| GUF-37 | Floating panels: grab with highlight mesh and tint (red when it cannot dock), detach, throw to dismiss, depenetration, intro spin | Missing | Plume plans only a pinned palette (GUF-38) | L |
| GUF-39 | Pane snapping, scooting, gap closing, pane visuals, attach/move sounds and haptics | Missing | Only relevant if floating panels return | L |
| GUF-40 | Layout persistence and reset | Missing |  | S |
| GUF-42 | Pad/stick/button glyph swaps per state on physical controllers | Missing | Not possible on bare hands; for PS VR2 / Muse use on-screen contextual hints (INP-22/23) | M |
| GUF-46 | Haptics for UI sites | Missing | Only on accessories (INP-25); hands have none | M |
| GUF-50 | Controller aim-ray UI (laser, own hover, trigger click) for PS VR2 and Muse | Missing | Accessory input source, ray visuals | M |

## T3: Panel content: colour picker, brush book, tools, size

The spatial colour picker, custom palette, brush book (pages, icons, order, names), tools panel, undo/redo buttons, size mapping and defaults.

### T3 / P0 (27)

| ID | Feature | Status | What is missing or wrong | Effort |
|---|---|---|---|---|
| BRG-03 | Size normalisation is a square-root lerp (BrushSize01) | Done (was Wrong; wave 1) | Marker: 5 cm sits at slider 0.15 (linear) instead of 0.32 (sqrt); mid slider is 15 cm instead of 9.6 cm. The thin end, where most painting happens, is squeezed into the first sixth of the travel. The error matters less for narrow-range brushes (Light, Electricity, Embers). | S |
| BRG-06 | In-hand size adjustment (pad or stick scroll, haptic ticks, ratio shown on the controller, blocked while drawing) | Partial | No spatial size control, no detent ticks or sound, no numeric or ring readout, no size change without leaving the painting hand's task. Spec: palette slider and middle-pinch drag (input-ui-tools-spec.md:1162-1164). | M |
| BRG-15 | Picker membership and order: the 48 manifest brushes in manifest order, paged | Done (was Wrong; wave 1) | Adds DotMarker, Plasma and Taffy (compat-only upstream); order is alphabetical, not Tilt Brush's curated order (OilPaint, Ink, ThickPaint, WetPaint, Marker, ...). shipping means "in exportManifest.json", not "in the GUI list". | S |
| BRG-16 | Picker labels are m_Description ("Pinched Marker", "Dr. Wigglez", "Neon Pulse") | Done (was Wrong; wave 1) | Users see "DoubleTaperedMarker", "WigglyGraphite", "NeonPulse". | S |
| BRG-17 | Brush icons in the picker | Done (was Missing; wave 1) | Text-only menu, 51 entries. | S |
| PAN-01 | Spatial 3D colour volume: tilted (about 20 deg) cylinder/cube frame, slice plane that slides in depth, 3D marker at the colour | Missing | No in-scene picker, no volume, no slice, no marker, no frame meshes | L |
| PAN-02 | Slice shaders (HS-L disc, SV-H square) with black backing pass and panel-tint multiply | Missing | Plume has only Brush.metal and Composite.metal; no UI shaders | M |
| PAN-03 | Colour maths: ColorToRawValue, RawValueToColor, planar and slider constraints, ramps, HSL/HSV | Missing | Port the two shipping modes (plus tests); expose HSLColor | S |
| PAN-04 | Value slider: vertical, live 128-sample ramp, black backing, 3D handle | Missing | No ramp, no HS-L lightness slider, no handle, no render | M |
| PAN-05 | Colour-pick input: panel-perpendicular reticle ray, tilted-plane hit to (x,y), capture rules (slider falls back to panel collider, selector does not), ColorFinalized, tool reset | Partial | Add tilted-plane control kind, polar clamp, depth/slider coupling, finalize event | M |
| PAN-08 | Chosen colour reaches the brush: pointers recoloured, new stroke uses it, live stroke keeps its colour | Done | (gamma-space handling matches; see PAN-47 for clamping of UIColor bridge) | - |
| PAN-11 | Custom palette: 7 user slots, empty at start, "+" slot stores current colour, tap recalls, compaction | Wrong | Users cannot save colours; list is not user data | M |
| PAN-30 | Brush book panel: 4 x 3 icon grid of 3D buttons | Partial (was Missing; wave 1) | No in-scene brush UI | L |
| PAN-31 | Brush list = Manifest.Brushes order, 48 entries, hidden compat excluded | Done (was Wrong; wave 1) | Import manifest order and hiddenInGui; regenerate brushes.json | S |
| PAN-32 | Brush display names (m_Description): "Pinched Marker", "Dr. Wigglez", "Diamond", ... | Done (was Wrong; wave 1) | Use description ?? name | S |
| PAN-33 | Brush icons (buttonimage, 128 px, atlas) | Done (was Partial; wave 1) | Build atlas, draw on buttons | M |
| PAN-34 | Selected-brush indication (white frame, inverted icon) and refresh on dropper/brush change | Done (was Missing; wave 1) | Selected state shader and logic | S |
| PAN-36 | Paging: 4 pages of 12, opens on page 2, prev/next visibility, swipe/stick input | Partial (was Stub; wave 1) | No page action, no start page, no swipe | S |
| PAN-38 | Brush selection semantics: pointers, custom button audio, tool reset, BrushChanged events | Partial (was Partial; wave 1) | No tool reset, no events for other panels | S |
| PAN-39 | Size mapping BrushSize01 (square-root of radius), absolute size carried across brushes, default 0.5 | Done (was Wrong; wave 1) | Sizes differ by brush and curve | S |
| PAN-40 | Brush size control: pad scroll (0.5 x 1.5), haptic ticks; no panel widget upstream | Partial (was Partial; wave 1) | No spatial size gesture; no detent feedback | M |
| PAN-41 | Size indicator on the pointer (sphere scaled by size, tinted) | Partial | No glow; grey when painting is off | S |
| PAN-50 | Basic Tools panel in the scene (3 x 3 grid, 8 buttons) | Missing | No spatial quick-access panel | L |
| PAN-51 | Undo button: greyed when empty, one step per press | Partial | Not in scene; no unavailable tint | S |
| PAN-52 | Redo button | Partial | Not in scene | S |
| PAN-55 | Eraser tool (toggle, sized orb, erases strokes it touches, hot/cold look, spin, crumple sound, haptic) | Missing | Needs intersection query, delete command, tool visuals | M |
| PAN-60 | Tool state machine: default tool, toggle on/off, reset to default on colour/brush pick, hide on panel use, tool-changed refresh | Missing | Foundation for every tool | M |

### T3 / P1 (30)

| ID | Feature | Status | What is missing or wrong | Effort |
|---|---|---|---|---|
| BRG-04 | Size carries across brush changes in absolute units, clamped to the new range; first time 0.5 | Done (was Wrong; wave 1) | Marker at 0.935 becomes Light at 0.095 (10x thinner) on a brush switch; upstream would give 0.2 (clamped) and remember 0.2 on the way back. Spec says upstream behaviour (input-ui-tools-spec.md:1159). | S |
| BRG-05 | Size is kept in canvas space and rescaled when the canvas scale changes | Missing | Needed once two-hand world scale exists; today only matters when painting over a loaded sketch (brushScale = 1/fit, StrokeController.swift:241-253). | S |
| PAN-06 | Default mode HS-L polar; second mode SV-H; mode toggle prism button; persisted ColorMode | Wrong | Default and toggle differ from upstream; no persistence | S |
| PAN-07 | Brush colour limits (m_ColorLuminanceMin, m_ColorSaturationMax) in picker and on brush change; luminance-only clamp in the controller | Done (was Missing; wave 1) | e.g. Light, Fire, Highlighter (0.04 / 0.98) can pick colours upstream forbids | S |
| PAN-09 | Colour tints pointer, size indicator, preview light, both controllers, HMD; glow boost for emissive brushes | Partial | Cursor goes grey when painting is off (upstream keeps colour); no emissive glow; no hand/wrist tint | S |
| PAN-10 | Panel flair: always-visible colour swatch beside the Color panel; bloom swatch for emissive brushes | Missing | No swatch next to the picker | S |
| PAN-12 | Palette trash that appears under the hovered filled slot; delete shifts the rest left | Missing | No delete | S |
| PAN-13 | Palette persisted in the sketch (Palette.Entries), restored on load, cleared on New Sketch | Partial | Wire palette to document load/save/new | S |
| PAN-14 | Palette semantics in Plume's docs ("8 recent colours auto-pushed on stroke commit", "12-entry default palette") | Wrong | Spec invents behaviour and cites a non-existent upstream source (VERIFY V12) | S |
| PAN-15 | Startup/New-Sketch defaults: brush Light, colour (0.2, 0.2, 0.902), palette cleared, straightedge off | Done (was Wrong; wave 1) | Different defaults, no reset semantics | S |
| PAN-16 | Dropper tool: brush + colour + size from the touched stroke, or pixel colour from a reference image; radius 0.1, offset 0.22 | Missing | Needs stroke intersection query and tool state | M |
| PAN-17 | Dropper visuals and audio (cone + sphere on the hand, description billboard, enter speed 16, two sounds) | Missing | No visuals, no sounds | S |
| PAN-19 | Panel-focus dimming (1.0 gaze-active, 0.353 inactive) and reticle snapped on the tilted slice | Missing | No focus or hover affordance | S |
| PAN-21 | Colour value bridge from system ColorPicker: gamma-space sRGB without clamping | Partial | VERIFY on device that wide-gamut picks do not produce out-of-range channels | S |
| PAN-35 | Hover preview cube: extruding pill with brush name and swaying icon; button face blanks | Missing | Needs pill mesh, label atlas, animation | M |
| PAN-42 | Pre-stroke preview line of the real brush at the pointer tip | Missing | Plume shows a plain sphere | M |
| PAN-44 | Button hover and press animation (z -0.02, scale 1.1, collider grow 0.2; press +0.05/0.02) and toggle/unavailable looks | Missing | No in-scene buttons | S |
| PAN-53 | Undo/redo hold-to-repeat (0.5 s then 0.15 s) and gating (not painting, not grabbing, panels visible) | Missing | Needs repeat timer and gating | S |
| PAN-54 | Undo/redo sounds (3 clips each; index bug skips the third) | Missing | No audio engine at all | S |
| PAN-56 | Straightedge toggle (guide line/shape) | Missing | No straight-edge mode | M |
| PAN-57 | Mirror: toggle, long-press options (Summon Mirror), mirror widget and symmetry pointers | Missing | No mirror painting | L |
| PAN-58 | Re-Color tool (RepaintTool with recolor) | Missing | Needs intersection + recolor command | M |
| PAN-59 | Selection tool and Selection tray (group, flip, select all, invert) | Missing | No selection | L |
| PAN-61 | Beginner (ToolsBasic) vs Advanced (ToolsAdvanced + Extra) panel sets and mode toggle | Missing | Plume has one palette; decide whether to keep two sets | M |
| PAN-62 | Guides panel: Cube, Sphere, Capsule, Ellipsoid stencils, Toggle Guides, Drafting Lines | Missing | Needs stencil widgets (other analyst) | L |
| PAN-63 | Extra panel hub (Environment, Lights, Backdrop, Guides, Poly Library, Camera Paths) | Missing | Button shell only is in scope; targets owned by others | S |
| PAN-66 | Hover description labels (pill with text, pops from the control; panel flair text) | Missing | Needs label atlas and pill mesh | M |
| PAN-67 | UI audio: hover, select (+20 dB), disabled; spatialised at the control | Missing | No audio engine | M |
| PAN-69 | Undo/redo availability gating beyond stack emptiness | Partial | No "not while painting, grabbing or in toss animation" conditions | S |
| PAN-70 | Studio window as accessible mirror of the palette (spec 4.8, parity test) | Partial | Parity test needs the in-scene palette first | M |

### T3 / P2 (5)

| ID | Feature | Status | What is missing or wrong | Effort |
|---|---|---|---|---|
| PAN-18 | LDR/HDR colour popups for sky, fog and light colours, with their own ColorController | Missing | Environment and Lights colour editing not possible; depends on other analysts' panels | M |
| PAN-20 | Palette colours feed disco-light colours | Missing | Trivial side effect, only matters with Lights panel | S |
| PAN-37 | Page-flip fold animation (90 deg about Y, 8 pages/s, edge give) and 0.1 s haptic | Missing | Cosmetic; haptic only for accessories | S |
| PAN-43 | Audio-reactive: badge on brush buttons, Audio Reactor button and "Looking for audio..." popup | Missing | Needs an audio source on visionOS (microphone) | M |
| PAN-64 | Tools-panel buttons owned by other areas: Environment (popup), Cameras (MultiCamTool) | Missing | Presence of the buttons; behaviour belongs to environments and camera analysts | S |

## T4: Painting tools and input

Pointer orientation, pressure sources, pinch behaviour, eraser, mirror/symmetry, straight edge, stencils, selection, widget grabbing, two-hand world grab, tool state machine.

### T4 / P0 (35)

| ID | Feature | Status | What is missing or wrong | Effort |
|---|---|---|---|---|
| BRG-01 | Brush selection fans out to every pointer and runs the OnBrushChange side effects | Partial (was Partial; wave 1) | Only brush, colour and size reach the stroke. No size clamp (BRG-04), no colour clamp (BRG-12), no preview-line reset (BRG-09), no audio reset (BRG-11), no glow tint (BRG-08), no return to the default tool. | S |
| BRG-02 | Per-brush size range from the descriptor | Done | Nothing for stroke brushes. | - |
| BRG-20 | Pressure to size (pressureSizeRange, preview minimum) and to opacity | Done | Only exercised with synthetic pressure in tests (AllBrushesTests.swift:21-41). | - |
| BRG-26 | Random per-stroke seed stored with the stroke | Done | None. | - |
| BRG-27 | Stroke brush scale = 1 / canvas scale, stored | Done | None. | - |
| BRG-51 | BaseBrushScript: frame, pressure helpers, hashing, tangent-space helpers | Done | Create (prefab instantiate), SetPreviewProperties, HideBrush, CloneAsUndoObject, DebugGetGeometry, FinalizeSolitaryBrush are intentionally absent (no scene graph, batching only). | - |
| BRG-52 | GeometryBrush: knots, smoothing, spawn rule, helpers | Done | None found. | - |
| BRG-53 | QuadStripBrush base (leading quad, fuse, breaks, shrink, weld) | Done | None found. Goldens are self-generated (BRG-80). | - |
| BRG-54 | QuadStripBrushStretchUV (12 shipping brushes) | Done | None found. | - |
| BRG-55 | QuadStripBrushDistanceUV (9 shipping brushes) | Done | None found. | - |
| BRG-57 | FlatGeometryBrush | Done | onChangedTangents copies every UV each pass (:428), O(n) per frame on long strokes (performance only). | - |
| BRG-58 | TubeBrush and all five shape modifiers | Done | None found; modifiers verified visually (Appendix A.3, Spikes, Lofted, Petal, Comet). | - |
| BRG-59 | SprayBrush | Done | Preview decay (decayBrush) is implemented but never called (BRG-09). | - |
| BRG-61 | GeniusParticlesBrush (CPU side) | Done | Geometry is right; the shader that billboards the quad from centre, origin, roll and birth time does not exist (Shaders/Brush.metal:43-71: the vertex stage uses the CPU corner position and ignores centre, origin, roll and birth time). This is why "sprites" look like tiny randomly rotated squares (Appendix A.3, Stars, Bubbles, Snow). | - |
| BRG-64 | MasterBrush (1000-quad scratch strip) | Done | Fresh instance per stroke instead of a pool (same output). | - |
| BRG-75 | Supersede chain: silent upgrade on load, downgrade on save | Done | None. | - |
| TIN-01 | Free-paint start and end on the dominant pinch | Partial | Works for one hand and one tool. Missing: tool gating (hidden, eaten), UI claim, the 2-frame eat after UI/grab/reset, draw-disallowed, discard when one control point, per-press undo group beyond vertex-limit splits | S |
| TIN-02 | Pinch detection: thresholds, hysteresis, debounce, per-user hand size | Done (was Partial; wave 1) | Works with hysteresis and a 0.1 s dropout grace. Two competing threshold sets (18/32 mm versus 15/30 mm); no engage delay; absolute millimetres with no hand-size scaling; values are untuned starting points (GestureDetectors.swift:4-6); not exposed in Settings | S |
| TIN-04 | UI pinch never paints (ADR 0007): onSpatialEvent, tracking-area claim, arbitration window | Missing | No spatial-event producer, no consumer, no claims; InputFrame.activationClaimedByUI is unused. A pinch aimed at the Studio window is expected to both click it and paint (system behaviour, unverified on device) | M |
| TIN-06 | Pointer orientation: 25 degree pointer angle and 180 degree yaw flip | Done (was Wrong; wave 1) | Raw hand rotation is used. Per the spec's own analysis (2.3), flat and ribbon brushes take their surface normal from the pointer forward, so the normal points away from the user instead of toward them and is not pitched 25 degrees toward the eyes. Hidden today because everything is drawn double-sided (docs/device-testing.md), visible once backface culling and lighting exist. Spec 2.3 and INP-12 describe the fix, not implemented | S |
| TIN-16 | Stroke split at the vertex limit, continuation flags, one undo | Done | Works. Continuation starts without pre-roll (fine) | - |
| TIN-17 | Pointer pose to canvas pose and brush scale (POINTER_TO_LOCAL) | Done | Rotation is conjugated through the reflection and scale is 0.1 / s so a stroke's size in the room equals its brush size; no tests of the maths beyond the painting tests | - |
| TIN-19 | Tool abstraction: ToolType, enable/update/late hooks, eat-input on enable, exit-to-default, hide, capability flags | Missing | Painting is hard-wired into StrokeController; the only mode is paintingEnabled (AppModel.swift:97, StudioView.swift:101). Spec 7.1 defines Tool/ToolSystem, nothing built | M |
| TIN-22 | Input pipeline: InputFrame produced per render frame, profile selection, router | Stub | InputFrame, InputProfile, UIEvent, RolePose have no producer and no consumer in app or renderer (searched outside PlumeInput and tests); StrokeController reads HandSource directly | M |
| TIN-23 | Input claims and eat semantics | Missing | No arbitration between paint, world grab, widget grab, UI, scale input | M |
| TIN-26 | Stroke-intersection service (GPU in upstream; spec: CPU BVH) | Missing | Shared by eraser, select, dropper, repaint, pin; needs batch-subset bounds, resumable time-sliced sphere queries and a raycast. Spec 7.2 / TLS-09, TLS-10 | L |
| TIN-27 | Eraser | Missing | Whole tool: orb, hot state, sweep merge into one undo, hit sound and haptic, enable-eats-input. Note: spec 7.3 gives radius 0.1-0.8 dm; upstream prefab is 0.1-0.3 units (default 0.2). Decide before building | M |
| TIN-36 | Undo / redo rules: gating, hold-repeat 0.5 s then 0.15 s, in-scene access | Partial | Stack works (256 deep, merge rules). Buttons exist only in the Studio window; no gating while painting or grabbing; no hold-repeat; no gesture or palette in scene, so an immersed user cannot undo without opening the window | S |
| TIN-37 | Single-plane mirror | Missing | Second pointer through a reflection plane with positive scale, identical head timestamps, IsGroupContinue on siblings; spec 3.6 P0 plane through canvas origin | M |
| TIN-41 | Two-hand world grab, scale and yaw-only rotate | Stub | Maths and clamps are a faithful port. Nothing calls WorldGrabController; the engine places the sketch once (RenderEngine.swift:256-286) and has no command to change the pose; scale semantic (Plume engine folds 0.1 and the fit scale into one matrix) must be split into TB scene scale and units; no interlocks (hide tool, eat activate, block while stroking) | M |
| TIN-42 | Grip gestures: fist, two-hand-pinch fallback | Stub | Fist detector (curl 0.75 on, 0.55 off, 60 ms) and curl calibration exist; no consumer; thresholds never tested on device; no two-hand-pinch fallback | S |
| WDG-32 | Single-plane mirror: second pointer via ReflectPoseKeepHandedness, brush state copied | Missing | Multi-pointer StrokeController, reflection helper, kReflectX | M |
| WDG-33 | Symmetric stroke bookkeeping: copies flagged IsGroupContinue, identical head timestamps, undo as one | Partial | Controller must emit N strokes per press with equal start time | S |
| WDG-34 | Mirror toggle action and palette button | Stub | Wire to the paint settings and the pointer | S |
| WDG-35 | Mirror plane indicator (fixed plane at the sketch centre for P0) | Missing | Overlay plane or beams while mirror is on | S |

### T4 / P1 (97)

| ID | Feature | Status | What is missing or wrong | Effort |
|---|---|---|---|---|
| BRG-11 | Brush audio: 2 to 3 looping layers per brush, speed to volume and pitch | Missing | No brush sound. Importer must carry clip paths, m_BrushAudioMaxVolume, m_BrushVolumeUp/DownSpeed, m_VolumeVelocityRangeMultiplier, m_BrushAudioMaxPitchShift. | M |
| BRG-12 | Colour is clamped to the brush's m_ColorLuminanceMin on brush change and on repaint; saturation limit drives the picker | Missing | 20 of the 48 GUI brushes (Light, Fire, Stars, Waveform, ...; 22 of Plume's 51) must never be painted darker than luminance 0.04; without the clamp a black stroke of an additive brush is invisible. | S |
| BRG-13 | Defaults: Light brush, size01 0.5, colour (0.2, 0.2, 0.9); reset on new sketch | Done (was Wrong; wave 1) | Different first impression; whether Light is wanted as the default is a product question (Q2). | S |
| BRG-18 | Pointer rendering rules: shown only when the active tool wants it, hidden on tracking loss, during UI, world grab and loading | Partial | Cursor stays during gaze-pinch UI use, in the lap, and during any future palette or grab interaction. | S |
| BRG-19 | Pressure source: trigger ratio each frame (Steam activation range, Oculus raw); painting starts at trigger > 0 | Partial (was Missing; wave 1) | All brushes with pressureSizeRange.x < 1 (Ink 0.2, Highlighter 0, TaperedMarker 0, Light 0.15, ...) or pressureOpacityRange.x < 1 (Light 0.5, Streamers 0.4, WigglyGraphite 0.01) never vary. Spec offers a speed mode (input-ui-tools-spec.md:496-505). | S |
| BRG-21 | Pressure smoothing, initial knot pressure 0 (non-M11, non-preview) | Done | None. | - |
| BRG-22 | Keeper rule: the head control point is stored every frame and overwritten until it becomes a keeper | Done (was Wrong; wave 1) | The last, partial segment is in the committed geometry (finalizeBatchedBrush includes the leading quad) but not in the saved control points, so a reload differs from what was drawn by up to one spawn interval per stroke (about 2 cm for Marker at 0.935). Plume's own spec has the correct rule (input-ui-tools-spec.md:545-578). | S |
| BRG-23 | Control point timestamps are absolute sketch time in ms | Done (was Wrong; wave 1) | Every saved stroke starts at t = 0. Tilt Brush sorts the memory list by head timestamp on load (SketchMemoryScript.cs:772-778) and plays strokes back by head and tail time (Playback/ScenePlaybackByTime.cs:80-133); the IsGroupContinue head-timestamp invariant also depends on it (PointerManager.cs:984-988). | S |
| BRG-25 | Split a stroke at vertex limits and continue | Done (was Partial; wave 1) | Upstream restarts at the current pointer pose and does not flag continuations (flag only for symmetric siblings, PointerManager.cs:981-987). Plume's spec says the same as upstream for flags (input-ui-tools-spec.md:584); the code deviates. | S |
| BRG-28 | Eat the trigger after UI interaction until released | Partial | No general "eat" hook for palette or gaze-pinch UI claims (InputFrame.activationClaimedByUI exists, InputFrame.swift:125-127, unused). | S |
| BRG-29 | Pointer orientation: 25 degree attach angle plus the 180 degree Y flip so flat ribbons face the user | Done (was Missing; wave 1) | Ribbon normal is the finger direction (away from the user) instead of toward the user; changes lighting, UV mirroring and single-sided facing once textures and backface culling land. Spec section 2.3 describes the fix. | S |
| BRG-30 | User-adjustable pointer angle (0 to 90 degrees) | Partial (was Missing; wave 1) | Needed only for non-hand devices and tuning (spec: pointerAngleHands). | S |
| BRG-31 | Pointer pool: N active pointers updated every frame, with the main pointer driving mirrors | Missing | Prerequisite for symmetry; the single-stroke controller must become a pointer set. | M |
| BRG-32 | Mirror (SinglePlane): second pointer at plane.ReflectPoseKeepHandedness(pose) | Missing | No mirrored painting at all. | M |
| BRG-33 | Four-around-Y symmetry (4 pointers, 360 x child / 4 degrees about the widget's Y) | Missing | MirrorMode.fourAroundY is declared and unused. | S |
| BRG-34 | Symmetry widget: grabbable, snapping (15 degree steps, 67.5 degree XZ snap, sticky 25), home, bring to user, guide beams, sound | Missing | Depends on the widget grab framework (another analyst). | L |
| BRG-35 | Mirror pose persisted in the sketch and restored on load (mode is not persisted) | Partial | Sketches saved by Plume cannot carry the widget pose. | S |
| BRG-36 | Symmetric strokes: first pointer starts the group; siblings carry IsGroupContinue with identical head timestamps; one undo | Partial | None until BRG-31/32. | S |
| BRG-37 | Mirror pointers copy brush, colour, size, pressure (CopyInternals); each has its own seed | Missing | Each mirrored spray or particle stroke gets an independent random seed upstream. | S |
| BRG-39 | Straight-edge mode and LineCreator (31 control points, flat) | Missing | No straight lines. | M |
| BRG-40 | CircleCreator (31 points, stable tangent) | Missing |  | S |
| BRG-42 | Circle gesture cycles Line, Circle, Sphere | Missing | Spec replaces it with palette shape buttons for bare hands (input-ui-tools-spec.md:624). | S |
| BRG-43 | Snap to 0, 45, 90 degree cones (pad click, 0.2 s hold-over) | Missing |  | S |
| BRG-45 | Proxy brush (Marker) while dragging, redraw with the real brush over 16 frames at pressure 1, for Spray and GeniusParticles | Missing | Particle and spray brushes cannot be drawn straight. | M |
| BRG-47 | Stencil magnetise and lift (pointer pose snapped to a stencil; lift grows with movement) | Missing | Hook points only; stencils belong to the widget analyst. | S |
| BRG-60 | MidpointPlusLifetimeSprayBrush | Done | Birth-time uniform needs the renderer. | - |
| BRG-62 | HullBrush | Done | Hull surface should match; triangulation of coplanar regions, face order and degeneracy handling may differ (own header lines 22-24). No Unity reference to check against. | - |
| BRG-65 | GeometryPool (vertex layouts, pooling, mesh copy, batching) | Partial | Different design by intent; layout semantics (XyIsUvZIsDistance, Position, vertex ids) are covered by the five GPU families. | S |
| BRG-74 | Descriptor fields not imported: audio layers and parameters, m_ButtonTexture, m_ButtonAudio, m_DescriptionExtra | Partial | Prerequisite for BRG-11 and BRG-17. | M |
| BRG-77 | Recreate a stroke from its control points after a transform (scale updates brushScale) | Partial | Selection and canvas moves (other analysts) need it. | S |
| BRG-79 | Stroke cost weights (GetStrokeCost) for the complexity meter | Missing | Dependency of the tilt-meter analysis. | S |
| BRG-80 | Ground-truth regression of generated geometry against Unity | Partial | "Line-by-line" fidelity is unverified against real Unity meshes. | M |
| TIN-03 | Tracking-loss cancel and re-engage guard | Partial | Stroke ends after 0.1 s and is kept. No "eat activate until release": a still-pinched hand re-engages when tracking returns and starts a stroke. No amber/red cursor feedback | S |
| TIN-05 | Raised-hand guard (Plume-only workaround for TIN-04) | Partial | Pure geometry: rejects legitimate painting below chest or beyond 0.95 m and still lets a raised-hand UI pinch paint. Should be replaced by claims once TIN-04 exists | S |
| TIN-07 | User-set pointer angle 0-90 degrees (persisted, disabled with a pen) | Partial (was Missing; wave 1) | No setting, no persistence, no per-profile default (hands need a measured value, SPK-01) | S |
| TIN-08 | Stroke pre-roll so the stroke starts where the pinch began | Partial (was Stub; wave 1) | History and preRoll exist and are unused; stroke starts at the detection frame, so closing fingers drag a hook into the first segment | S |
| TIN-09 | Hand tip pose and filtering | Done | Estimator, One Euro presets and hand adapter work and are tested (PlumeInputTests.swift:98). brushTipAccessory preset unused. Device tuning (SPK-01) not done, so jitter and lag are unverified | S |
| TIN-10 | Pressure plumbing: trigger, tip force, side force to per-control-point pressure | Partial (was Stub; wave 1) | Brush maths already consume pressure (BaseBrush.swift:127-141, GeometryBrush.swift:41,260) but the controller passes 1 and stores 1. InputFrame.pressure is never set. Needs an input source (Muse, Sense) | M |
| TIN-12 | Brush size model: square-root radius lerp, size kept in canvas units across brushes, first brush at 0.5 | Done (was Wrong; wave 1) | Linear sizeT between sizeMin and sizeMax; the slider feels different from Tilt Brush; switching brush keeps the slider fraction, not the canvas size; default 0.3 not 0.5 | S |
| TIN-13 | Brush-size gesture with detents and haptics (stick or pad X; hands: middle-pinch drag) | Missing | No in-scene size control; InputFrame.scaleDelta unused; no detent feedback; no equivalent of EatToolScaleInput (SketchControlsScript.cs:572,1126-1128) to stop incidental thumb or finger movement resizing | S |
| TIN-14 | Brush cursor, size indicator and idle brush preview line | Partial | Opaque sphere clamped to 4-30 mm, not the true brush footprint; no preview line of the real brush (brush side is ready: .preview mode, resetBrushForPreview, decayBrush, alwaysRebuildPreviewBrush in BaseBrush.swift:50,77,106-112); no size ring; no preview light | M |
| TIN-15 | Control-point timestamps: sketch time, not stroke-relative | Done (was Wrong; wave 1) | Stores milliseconds since the stroke started; upstream stores CurrentSketchTime x 1000, which timeline playback, the IsGroupContinue identical-head-time invariant and mixed loaded-plus-painted sketches rely on. Needs a sketch clock (spec 3.8) | S |
| TIN-20 | Quick tool-switch hierarchy: default-tool toggle button | Missing | One-tap return to the brush; no tool set to return from yet | S |
| TIN-21 | Pin-cushion quick menu (hold, rotate, release) | Missing | Hold on dominant middle-pinch or button, direction picks tool, release commits | M |
| TIN-24 | Record and replay of input, simulator input source | Partial | Only a closure-driven ScriptedHandSource for tests and the CLI; no recorder, no replay, no pointer-as-pinch, so the simulator (no hands) cannot paint at all; ADR 0007 names ReplayInputSource, absent (searched) | M |
| TIN-25 | Handedness: roles, persistence, swap gesture, auto-handedness from held chirality | Partial | Studio picker only; not persisted (no @AppStorage for it); no in-scene swap; no reading of AccessoryAnchor.heldChirality | S |
| TIN-28 | Recolor, Rebrush and Repaint tools | Missing | No tool, no geometry regeneration for edited strokes, no tint-by-colour orb | M |
| TIN-29 | Dropper | Missing | Near pick (stroke or reference image), exit to default, brush then size then colour order; remote pick via selectionRay is a Plume extension | M |
| TIN-30 | Selection tool and selection-canvas model | Missing | No selection state in SketchModel, no SelectCommand, no selection widget, no deselect mode, no double-tap-ends | L |
| TIN-31 | Selection operations: select all, delete, duplicate | Missing | No DuplicateSelectionCommand, no selection set to operate on | M |
| TIN-33 | Selection widget grab: move, rotate, scale a selection | Missing | Needs the widget grab framework (TIN-45) | L |
| TIN-35 | Straight edge: Line, Circle, Sphere, snap cones, shape-cycle gesture, proxy-brush draw-in, length meter | Missing | Whole feature, including the 16-frame draw-in, pressure fixed at 1, snap to 0/45/90 degree cones, 0.1 s snap hold-over. Brush-side hook needsStraightEdgeProxy is already ported (BaseBrush.swift:113, Spray and GeniusParticles return true) | M |
| TIN-38 | Four-around-Y symmetry, movable mirror widget, summon mirror | Missing | Needs widgets (TIN-45) and TIN-37 | M |
| TIN-39 | Stencils and magnetization (cube, sphere, capsule, ellipsoid; attract 0.5, hysteresis 0.1, lift) | Missing | Whole feature; strong fit for jittery hand input | L |
| TIN-40 | Tool audio cues (eraser loop, modify-stroke sounds, pin cushion hover, grab loop) | Missing | Spatial audio engine and event ring in spec 4.7; none built | M |
| TIN-43 | World reset / recenter with fade and ResetDone lock | Missing | Fade at 8/s, state that blocks grabbing until grips change; Plume has no pose to reset | S |
| TIN-44 | World-grab feedback: ground grid, scale readout ("animal ruler"), grab line, loop audio | Missing | Needs renderer (grid in scene space, label) and audio | M |
| TIN-45 | Widget grab framework: nearest widget by activation score, haptic in/out, one-hand follow in controller space, drift | Missing | Foundation for selection, stencils, mirror widget, images | L |
| TIN-47 | Two-hand widget scale: uniform or axis-locked, size-range clamp with haptic at limits | Missing | Axis-resize variants of MathUtils (TwoPointObjectTransformationAxisResize, ...NonUniformScale) not ported | M |
| TIN-48 | Toss to dismiss, hold history, angular velocity | Missing | Hold history 0.1 s, velocity from pose pairs, 3 m/s threshold, pivot clamp 0.33 m | M |
| TIN-52 | Logitech Muse input (tip pressure, secondary force, primary button, aim pose, haptics) | Missing | No source, no pose, no pressure curve, no pen-specific rules (pointer angle 0, no swap, strip Y scroll) | L |
| TIN-53 | PS VR2 Sense input (analog trigger, grips, stick, face buttons, aim and grip poses) | Missing | No source or mapping table; spec INP-23 | L |
| TIN-54 | Haptics service and per-event feedback table | Missing | Needs accessory source first; hands get audio only | M |
| TIN-57 | Save-icon tool (thumbnail camera) | Missing | Needs offscreen render (the plume-render CLI path exists) and a sketchbook | M |
| WDG-01 | Widget model and registry: per-type lists, batch ids for picking, destroy-all on new sketch | Missing | Widget, WidgetID, Layer membership, a WidgetManager equivalent in SketchModel and the render snapshot | M |
| WDG-02 | Lifecycle: Showing, Visible, Tossed, Hiding, Invisible; 0.2 s show; intro spin and outro shrink | Missing | State machine, easing, per-widget spawn and hide animation | M |
| WDG-03 | Grab target selection: activation scores, 70 degree gaze cone, selected/stencil/panel exclusions, GPU pick for models | Missing | Per-type scoring, near-hand and far-gaze candidate lists, tracking-area budget (TrackingAreaID.swift:12, surface exists, no instances) | M |
| WDG-04 | One-hand grab and move (controller-relative base pose, merged MoveWidgetCommand) | Missing | Fist or pinch-hold grab on hands, Muse and controllers; base-pose capture | M |
| WDG-05 | Two-hand grab: uniform move, rotate, scale with size-range clamps and limit haptics | Partial | Widget-side caller, GetWidgetSizeRange clamps, pivot-hand choice, haptic buzz at limits | S |
| WDG-06 | Two-hand axis-locked scale (AxisResize variant; NonUniformScale variant) | Missing | Port both variants (+TwoPointObjectTransformationNoScale), axis lock at grab start | M |
| WDG-08 | Toss to delete (3 m/s with 0.33 m lever, 0.25 s fly, undoable) | Missing | Detector, Tossed state, HideWidgetCommand, restore on undo | S |
| WDG-09 | Rotation snap (90 degree grid, 65 degree sticky, ghost, 0.2 s hold-over) | Missing | Snap input mapping on hands (non-dominant pinch), ghost render | S |
| WDG-11 | Pin and unpin: pinned flag, pin visual (5 states), wobble and haptic on blocked grab, PinTool, merge rules | Partial | Pin state in the widget model, pin animation, pin command, tool or gesture | M |
| WDG-12 | Widget undo commands: Create, Move (merge until final), Hide, Pin, StencilsVisible, SymmetryWidgetVisible, Group | Partial | Widget command set, merge rules, dispose of hidden widgets | M |
| WDG-13 | Hover and activation visuals: tint grey 0.323 vs active, highlight mask, dormancy while painting | Missing | visionOS: tracking-area hover effects plus a dormant flag set on stroke start | M |
| WDG-15 | Widget groups: GroupId per widget, group grab through the selection widget, renumbering on save | Partial | Widget-group maps and selection integration (selection analyst) | M |
| WDG-16 | Duplicate (per-type Clone, selection duplicate) | Missing | Clone semantics (no intro anim, copy size, extents, tint, canvas keywords) | M |
| WDG-17 | Canvas membership and selection-canvas reparenting with size compensation | Missing | Depends on layer and selection model | S |
| WDG-18 | Size ranges and negative (flipped) size for media | Missing | RecordAndSetSize clamp and flip; negative-determinant draw (winding) | S |
| WDG-19 | Spawn from a button: spawn pose, end pose lerp(spawn, brush, 0.8), intro animation | Missing | Spawn pose for palette, ornament and importers | S |
| WDG-21 | GuideIndex data: types, scale-0 transform, extents, pinned, group; hashed 8.x names; schema-0 pin upgrade | Done | No test pushes the 40 real sample GuideIndexes through Sketch.makeDocument; entries are not re-sorted on save | S |
| WDG-22 | Stencil spawn: button creates a widget at 80 percent toward the brush hand, 20 cm wide in room space | Stub | Spawn command, scale compensation, shape picker | S |
| WDG-23 | Stencil rendering: grid shader, two passes, scale-dependent density, depth fade | Missing | Overlay pass, MSL port, per-shape UV grids, tint states, selection tint | M |
| WDG-24 | Magnetization: nearest-surface pick, 5 cm range, 0.1 hysteresis, painting lock | Missing | Pointer hook before stroke sampling (canvas-space), LookRotation(normal) | M |
| WDG-25 | Surface lift (Kahan sum, undo reverses) | Missing | AdjustLift, per-stroke line length on the command, merge sum | S |
| WDG-26 | Cube: hard-edge face lock, stay-inside-edges, sticky face | Missing | Port FindClosestPointWithStrokeInFace and friends | M |
| WDG-27 | Sphere closest point and grab score | Missing | Trivial port | S |
| WDG-28 | Capsule: height normalisation to 2, extents invariants, closest point | Missing | Port NormalizeHeight and closest point | M |
| WDG-29 | Ellipsoid: Newton closest point (MIT), min aspect 0.2, six-axis inference | Missing | Port the 273-line solver with tests; note renderer-spec.md:1477 omits Ellipsoid | M |
| WDG-30 | Stencil axis inference and axis-locked scaling with undoable CustomDimension | Missing | Depends on WDG-06 | M |
| WDG-31 | Stencil visibility toggle, basic-mode gating, GuideToggleVisiblityOnly flag | Stub | Visibility state, undoable toggle, grab exclusion | S |
| WDG-36 | Four-around-Y symmetry | Missing | Three extra pointers, widget-relative rotations | S |
| WDG-37 | Mirror widget: grab, self-levelling to upright, free spin, home reset | Missing | Whole widget plus constants in section 1.4 | M |
| WDG-38 | Mirror snap (15 degree yaw, 67.5 degree horizontal flip, 25 degree hysteresis) | Missing | Port GetSnappedTransform | S |
| WDG-39 | Summon mirror and reset to home | Missing | Summon near the brush hand (+12.5 cm away, +20 cm up), keep rotation | S |
| WDG-40 | Mirror.Transform persistence in room space; always written upstream | Partial | Room-to-canvas conversion on load and save; write a default | S |
| WDG-41 | Symmetry mode undo and quirk (undo of "four-way off" turns single plane on) | Missing | Decide whether to keep the quirk | S |

### T4 / P2 (37)

| ID | Feature | Status | What is missing or wrong | Effort |
|---|---|---|---|---|
| BRG-10 | Pointer preview light for glowing brushes | Missing | Glowing brushes (Light, Fire, Stars, ...) do not illuminate their surroundings; needs a lighting model. | M |
| BRG-14 | Store and restore brush, size and colour across app states | Missing | Needed when tools or views temporarily change the brush. | S |
| BRG-24 | Discard rule: 1 or fewer control points, or the brush discards | Done (was Partial; wave 1) | Follows from BRG-22; tap behaviour differs. | S |
| BRG-38 | Mirror depth boost on stencils (0.001) | Missing | Stencils are another analyst's area. | S |
| BRG-41 | SphereCreator (min size 0.3, loops formula) and brush-size override during the stroke | Missing |  | S |
| BRG-44 | Length meter | Missing |  | S |
| BRG-46 | Hull simplification is off while straight edge is on | Partial | Only matters with simplifyMode != 0, which no shipping brush uses (all 0). | S |
| BRG-48 | RDP stroke simplifier with head, tail, reversal and middle protection | Missing | Needed for large sketches on device (renderer spec rungs). | M |
| BRG-49 | Quality levels, auto-simplify at 500k weighted control points, user stroke cap, settings UI | Missing |  | S |
| BRG-50 | Simplify a just-drawn stroke by recreating it | Missing | Level is 0 on PC, so rarely active. | S |
| BRG-56 | QuadStripUnitizedUVBrush (Wireframe, experimental) | Done | Not in the picker (experimental). | - |
| BRG-63 | ConcaveHullBrush (experimental) | Done | Experimental. | - |
| BRG-66 | SliceBrush (experimental) | Missing | Experimental only. | S |
| BRG-67 | ThickGeometryBrush (diamond cross-section) | Missing |  | S |
| BRG-68 | SquareBrush | Missing |  | S |
| BRG-69 | TetraBrush | Missing |  | M |
| BRG-70 | PrintableBrush and Square3DPrintBrush | Missing |  | M |
| BRG-71 | ParentBrush family: Plait, CandyCane, HolidayTree, Snowflake | Missing | Needs child-brush tree and multi-batch strokes; experimental only. | L |
| BRG-72 | BubbleWandBrush | Missing | Animated, non-batched tube variant. | M |
| BRG-73 | Experimental brush set (51 descriptors under Resources/X/Brushes, Manifest_Experimental.asset lists 53) | Missing | Sketches that use them (Gouache, Rain, Wind, Charcoal, ...) cannot be shown. Needs the missing classes and shaders. | L |
| BRG-76 | Unknown brush GUID on load: the stroke is ignored | Partial | No user-visible warning; skipped strokes are dropped on save. | S |
| BRG-78 | Undo animation clone of a stroke | Missing | No dissolve or shrink animation or sound. | M |
| TIN-11 | Hand pressure alternatives (speed to pressure) | Missing | Optional; spec formula 1 - 0.6 x smoothstep(0.15, 1.2, speed) | S |
| TIN-18 | Draw disallowed at the complexity limit (haptic, sound) | Missing | Strokes are never refused; no limit logic (belongs with memory-limit work) | S |
| TIN-32 | Selection operations: invert, flip, group and ungroup, save selection as model | Missing | No commands; group-grab behaviour (:384-423) also absent | M |
| TIN-34 | Pin tool | Missing | Pins widgets so they cannot be grabbed; Plume's own pin is a room anchor (spec 7.4), different feature | S |
| TIN-46 | Scene bounds and scale unlock | Partial | No fence (DEV-5 drops it on purpose) and no UnlockScale flag | S |
| TIN-49 | Widget pin and unpin by trigger while grabbing; 90 degree rotation snap with context click | Missing |  | S |
| TIN-50 | One-hand world translate (Plume addition) | Missing | Spec 8.1 P1 extra: single fist translates only | S |
| TIN-51 | Teleport | Missing | Parabola, bounds, fade at 4/s, scene-pose clamp; only meaningful in .full (spec 7.5) | M |
| TIN-55 | Controller button hints and tool-specific controller visuals | Missing | Bare hands have no buttons; only relevant for Muse and Sense (and the onboarding analyst) | M |
| TIN-56 | MultiCam tool: snapshot, auto-gif, time-gif, video | Missing | Capture rig and encoders; visionOS has system capture | L |
| TIN-58 | Camera-path tool and recording | Missing | Knot widgets, path, recording | L |
| WDG-07 | Release velocity, drift decay and hold history | Missing | 0.1 s pose history, 0.1 s decay, inherit thresholds, clamps; off for stencils and mirror | S |
| WDG-10 | Home snap: seat the widget flat on the scene origin, hint line | Missing | Home marker, hint line, bottom-face rule; radius 1 u (mirror 0.2 u), hint 3 u | S |
| WDG-14 | Widget sounds and haptics (show/hide, pin enter/wobble/unpin, mirror show, toss, grab enter and exit ticks) | Missing | Audio events and haptics (depends on the audio analyst) | S |
| WDG-20 | Complexity budgets: tilt-meter cost, model vertex scalar 0.2, image scalar 0.0075 | Missing | Decide whether Plume enforces any budget | S |

## T5: Persistence and sketch lifecycle

Save, autosave, lifecycle flush, editable loaded sketches, sketchbook, thumbnails, delete, open-in, dirty tracking, undo commands.

### T5 / P0 (44)

| ID | Feature | Status | What is missing or wrong | Effort |
|---|---|---|---|---|
| PNL-01 | Sketchbook browser: local sketches as a thumbnail grid, name hover, 6 icons first page then 9 per page, page buttons | Stub | A 160 pt text list of 36 bundled upstream test fixtures (AppModel.swift:21-30, project.yml:60-66), name sorted, no thumbnails, no user sketches, no paging or counts, no empty state. Fixtures must not ship as content (docs/legal-and-licensing.md) | M |
| PNL-02 | User sketch store: enumerate *.tilt (zip and directory form) in a Sketches folder, header-validate, skip bogus files | Missing | No Documents/Sketches directory, no SketchLibrary, no header probe, no directory-form support at the app level (PlumeCore TiltFile.init(contentsOf:) handles both, TiltFile.swift:66-77) | M |
| PNL-03 | Thumbnail display: read thumbnail.png, async 3 per frame, loading and "unknown" placeholders, only visible page loaded (others dropped) | Missing | Needs an async thumbnail loader plus cache (spec 4.5/4.6 plans a byte-range probe and a 64-entry NSCache) | S |
| PNL-04 | Newest-first order by last-write time; live updates when files appear or disappear; back to page 0 if the top sketch changes | Missing | Sort key, folder watcher (DispatchSource) and re-scan on foreground (spec 4.6) | S |
| PNL-05 | Thumbnail capture on save: frame the last 50 strokes from the head, 256x256, PNG (autosave uses a placeholder) | Stub | Needs a "render one mono frame from this pose" request on the live engine (spec 4.5) and the framing algorithm | M |
| PNL-06 | Explicit Save of a new sketch: next free Untitled_N, thumbnail, atomic write; first save of a sketch uses the Save-Icon tool so the user frames the thumbnail | Missing | No Save button, no AppModel.save, no naming rule, no "current file" concept in AppModel/PaintDocument. This is the single largest missing user capability: painted work cannot be kept | M |
| PNL-07 | Save vs Save New: overwrite the opened sketch, "Save New" for a copy, read-only (embedded) sources never overwritten | Missing | Needs the current-file model and a Save/Save As choice (spec 4.2 plans checkpoint saves) | S |
| PNL-08 | Atomic write with disk-space check; cancel conflicting transfers; error surfaced to the user | Partial | No free-space check, no coordination, no error UI | S |
| PNL-10 | Autosave: 3 s after the last change (re-armed per stroke), rolling 5 files Autosave_<timestamp>.tilt, placeholder thumbnail, stops after an error with a message | Missing | Scheduler, ring, error policy (spec 4.4 specifies it) | M |
| PNL-12 | Open a sketch: confirm unsaved changes, close the sketchbook, reset pose, apply environment, lights, palette, guides, widgets, mirror, camera paths | Partial | Only strokes are applied; no unsaved-changes check, environment/lights/palette/guides/media/mirror ignored, no pose reset (the renderer re-places the sketch 1.3 m in front, RenderSession.swift:90), "Lacking a capability" style error missing | M |
| PNL-13 | Unsaved-change tracking (IsMemoryDirty, SketchHasChanges) gating New, Load, Save and Exit | Missing |  | S |
| PNL-15 | New / Clear sketch: only when there is something to clear, confirm "Clear Sketch?", clears widgets/selection/mirror/pose/file name, restores environment with a fade, trash sound, 0.1 s haptic | Partial | Clears with no confirmation, no sound, no dirty check (data loss), does not reset mirror/environment/lights, does not detach the "current file" (none exists) | S |
| PNL-16 | Delete a sketch: per-icon menu, confirm "Delete Sketch?", permanent delete (file or directory), watcher update | Missing | Upstream deletes permanently; Plume's spec 4.1 plans "Recently Deleted" with 30-day retention (better, and a change to note) | S |
| PNL-17 | Open .tilt from outside the app (command line, Files, "Open in", share) | Partial | No onOpenURL/fileImporter ([A-FILES]); a .tilt opened from Files would be ignored (no handler). UIFileSharingEnabled is on but there is no Documents content | M |
| WDG-77 | Auto thumbnail on save (256x256 PNG) | Partial | Render and attach the PNG when saving (cross-area: save/load) | S |
| SAV-01 | .tilt zip container: tilT header, stored zip, entry order thumbnail/sketch/metadata | Done | Nothing. The hi-res duplicate thumbnail.png is deliberately not written; reading takes the first duplicate (TiltFile.swift:85) | - |
| SAV-04 | Safe write: free-space check (500 MB), atomic replace, off-main write | Partial | No fsync, no free-space check, no NSFileCoordinator, no serial queue or request coalescing, nothing calls it from a background task (SPEC 4.3, SKB-04) | S |
| SAV-05 | data.sketch v5 codec incl. extension masks, 36-byte CP fast path, unknown-extension skip | Done | Nothing. Verified: 35 PerfTest data.sketch byte-identical (TiltFormatTests.swift:39-45); through Sketch only Flat.tilt is asserted (SketchModelTests.swift:160-173) | - |
| SAV-07 | Seed backfill for files without Seed | Done | Nothing | - |
| SAV-08 | metadata.json lossless model, schema upgrades 0 to 1 to 2, legacy Models/Images/Set/ThumbnailCameraTransform | Done | Writes SchemaVersion 3 (SketchMetadata.swift:329,479) where TB writes 2 (SketchMetadata.cs:604); harmless for TB (it only tests < 1, < 2) but not checked against Open Brush. ApplicationName is overwritten with "Plume" (SketchMetadata.swift:493) | - |
| SAV-09 | Brush supersede: upgrade on load, downgrade to oldest look-identical ancestor on save | Done | Nothing | - |
| SAV-10 | IsGroupContinue repair when a lead stroke is erased | Done | Nothing | - |
| SAV-20 | Save to disk: Save (overwrite), Save New, disabled when clean | Missing | Whole save pipeline: snapshot on main actor, encode off main, markSaved(token), result toast. A painted sketch is lost when the space closes | M |
| SAV-21 | User data layout: Sketches/, Sketches/Autosave/, Exports/, Snapshots/, Media Library/{Models,Images,Videos} | Missing | SPEC 4.1 layout and SketchLibrary (SKB-01) | S |
| SAV-22 | Sketch naming: Untitled_N (lowest unused, per-session counter), Tiltasaurus_<prompt>, MD5 suffix for imported copies, HumanName strips extension and suffix | Missing | SPEC picks "Untitled n" with " 2", " 3" collisions; decide on MD5 suffix for imports (SAV-46) | S |
| SAV-23 | Autosave: 3 s debounce (also while painting), time-sliced snapshot, worker-thread write, Autosave_{yyyy-MM-dd_HH-mm-ss}.tilt, ring of 5, disable on first error, off on Quest | Missing | SPEC 4.2/4.4, SKB-06. Plume's Sketch is value-typed so the snapshot is cheap (copy-on-write); upstream disabled autosave on Quest (the comment suggests tuning the interval or the 250 us slice instead, PlatformConfig.cs:49-51), so measure on device (APP-27) | M |
| SAV-25 | Checkpoint saves on lifecycle events (space closing, app background, Crown press, memory warning, open other, New) | Missing | visionOS ends the immersive space at any time; without a checkpoint the stroke data is discarded (SPEC 1.6, 4.2; APP-05, APP-10) | S |
| SAV-26 | Dirty tracking: per-command NeedsSave, baseline depth, "world moved" counts for Save | Partial | App never calls them; no soft-dirty (scene pose, palette, immersion mode: SPEC 3.4) | S |
| SAV-27 | Do not silently discard: "save changes?" before Load/New; New only enabled when there are changes | Missing | Prompt (Save, Don't Save, Cancel) or auto-checkpoint first | S |
| SAV-28 | New sketch reset: clear stack, groups, widgets, symmetry, lights/environment, thumbnail camera, last filename, rotate autosave file | Partial (was Partial; wave 2) | No reset of environment, lights, mirror, stencils, palette, scene pose, file association, autosave target | S |
| SAV-29 | Load a sketch into the editable model (strokes undoable, erasable, repaintable, savable); clears undo and redo | Done (was Wrong; wave 2) | Loaded strokes are not in PaintDocument.sketch, so they cannot be undone, erased, saved or exported. LoadedSketch.strokes also drops skipped strokes (SketchLoader.swift:56-67), so record-index to render-key mapping is lost; PackedStroke.key = 0 means "assign on append" (PackedStroke.swift:27) and the app never learns the keys | M |
| SAV-32 | Control-point timestamps from the sketch clock; duplicates re-stamped to "now" | Done (was Wrong; wave 2) | After painting over a loaded sketch the strokes are appended with head timestamps lower than their predecessors; TB logs "Bad timing data detected" and re-sorts them on load (SketchWriter.cs:252-263), changing order and undo grouping. Needs SketchClock (base = max loaded timestamp + 1; SPEC 2.7, MDL-05) | S |
| SAV-40 | Thumbnail capture on save: 256x256 opaque PNG; camera at last pose, else head position looking at centre of the last 50 strokes' end points; bounding-box variant | Missing | SPEC 4.5 wants 512x512, framing 20 degrees above horizontal, FOV 60 and calls it "a port of SketchControlsScript.cs:3391-3476"; the C# does not do that (see section 4, item 12). Mixed-immersion background must be opaque | M |
| SAV-43 | Sketchbook "My Sketches": enumerate Sketches/*.tilt (zip or directory) with valid header, newest first by mtime, file watcher, async 128px icons (3 per frame), authors | Missing | SPEC 4.6/SKB-08/09: byte-range probe + index + grid window. Needs a way to show many thumbnails in a SwiftUI window (and later in-scene) | M |
| SAV-44 | Delete sketch (confirm popup, hard delete, watcher notified) | Missing | SPEC uses "Recently Deleted" with 30-day retention (better than upstream's hard delete) | S |
| SAV-60 | Undo engine: command tree, merge cascade, RecordCommand vs PerformAndRecordCommand, discardIfNotMerged, ClearRedo, Dispose | Done | Nothing in the engine. Spec 3.3 wants 200 commands / 192 MB; current cap is count only | - |
| SAV-61 | Undo/redo behaviour: ignored while stroking, grabbing, tossing; hold to repeat (0.5 s, then 0.15 s); sound at the command position | Partial | No lock while painting, no repeat, no sound, no keyboard shortcut or UndoManager bridge (SPEC 3.6), palette Undo is not rendered (PlumeUI is logic only) | S |
| SAV-62 | BrushStrokeCommand | Partial | No stencil lift (AdjustLift), merge ignores "same stencil" (comment :184), no tilt-meter or audio hooks. Mirror followers only flow if the symmetry tool sets continuation (PaintDocument.swift:42) | S |
| SAV-63 | Erase: end-of-frame batch of DeleteStrokeCommand under one parent | Partial | No caller: no eraser tool (searched App/Plume for DeleteStrokesCommand) | S |
| ENV-49 | Startup sequence: catalogs, shader warm-up gate, default brush/colour/environment, fade from black (3 s), first-run or intro branch | Partial | SpaceLifecycle loading phase, fade, first-run branch | M |
| ENV-50 | App state machine for sketch operations (Loading, QuickLoad, MemoryExceeded, Reset) | Stub | Space phases and operation states from spec §1.6; dead upstream states (Saving, Uploading) need not be ported | M |
| ENV-51 | Immersive-space lifecycle: Crown/paused/invalidated, end the live stroke, flush save, resync after resume | Stub | SpaceLifecycle reducer and wiring (spec APP-05) | M |
| ENV-52 | Background flush and crash restore: scenePhase handler, autosave, restore marker, "abnormal termination" notice | Missing | App-level flush (spec APP-10, §4.4); files analyst owns the autosave ring | M |
| ENV-66 | Opening a .tilt from outside the app (Files, Share, "Open in") | Stub | Document handling that routes to load (files analyst owns the loader) | S |

### T5 / P1 (23)

| ID | Feature | Status | What is missing or wrong | Effort |
|---|---|---|---|---|
| PNL-09 | Save feedback: info card "Added to Sketchbook!" (new) or "Saved!" (+ save sound); "Failed to save sketch" error | Missing | Toast + sound (spec 1.9 AlertCenter, 1.11) | S |
| PNL-11 | Crash recovery: marker file, next launch copies newest autosave into the sketchbook and shows "Abnormal program termination detected!..." | Missing | Marker + restore prompt (spec 4.4 plans a Restore/Discard alert, which is better than upstream's silent copy) | S |
| PNL-14 | Load playback: strokes redraw themselves (distance mode, speed 54, or timestamps), hold to quick-load, "Sketch Loaded!" card, loaded sound, haptic pulse | Missing | Playback scheduler in the renderer; PRD FR-APP-06 lists it P1 | L |
| SAV-06 | Stroke list ordered by head timestamp; unsorted files are re-sorted with a warning | Partial | No stable sort on import, no time-ordered insertion for new strokes (SPEC MDL-05 SketchClock) | S |
| SAV-11 | Groups: SketchGroupTag, GroupManager.NewUnusedGroup/GetGroupFromId, consecutive renumbering on save | Partial | No allocator for new groups, no group semantics (select whole group, ungroup). TB renumbers to 1..N, Plume keeps the original ids (deliberate, so widget GroupIds stay linked) | S |
| SAV-12 | Metadata for non-stroke content: ModelIndex, ImageIndex, Videos, GuideIndex, Mirror, Palette, Lights, Environment, CameraPaths (collect on save, apply on load) | Partial | The save-time merge (MetadataUtils.Get*: group by file/type, sort by translation, pin states) and load-time consumers belong to the stencil, media, palette and camera-path owners (SPEC MDL-17, MDL-20) | M |
| SAV-24 | Crash restore: marker file Sketches/Autosave/AutosaveRestore, newest autosave copied to a new Untitled_N, hint | Missing | Upstream ships this disabled (m_AutosaveRestoreEnabled: 0). On visionOS the system can end the space or kill the app, so enabling it is worthwhile (SPEC 4.4) | M |
| SAV-30 | Persist and restore the scene pose (SceneTransformInRoomSpace) and the user's world-grab result | Wrong | Needs pose commit + placement rule (file pose vs room pin via ARKit WorldAnchor, SPEC APP-25) | M |
| SAV-31 | Load applies EnvironmentPreset (+custom environment and lights), Palette, Mirror, GuideIndex, ModelIndex, ImageIndex, Videos, CameraPaths | Missing | The hook list: which field applies when, in which order (environment first, then pose, strokes, widgets). Owners are the environments, stencils, media, symmetry and camera-path areas | L |
| SAV-33 | Read-only sketches (embedded Credits, Drive, Poly): Save becomes Save New | Missing | Needed for any bundled showcase (SPEC SKB-15) | S |
| SAV-42 | Autosave placeholder thumbnail but valid thumbnail camera | Missing | Static PNG in the bundle | S |
| SAV-45 | Save as new / duplicate; rename | Missing | Rename and duplicate are not upstream features; PRD FR-FIL-01 adds them | S |
| SAV-46 | Open from outside the app: Files/Share/"Open in", /load?path, --sketch list, tiltbrush://remix/; outside files copied into Sketches/ with MD5 suffix | Stub | SPEC 4.7/SKB-10: import copy, security scope, directory form, Inbox cleanup | M |
| SAV-47 | Load limits: MemoryWarningVertCount (PC unlimited, Quest 1,000,000), memory-exceeded state, "this could be bad" popup, Duplicate blocked over the limit | Missing | SPEC 4.9 budgets (3 M / 10 M vertices) are untested on device | M |
| SAV-48 | Auto-simplify on load when the weighted control-point count exceeds the quality target | Missing | Performance area owns the simplifier; load must call it before regeneration | M |
| SAV-50 | Load playback: strokes draw themselves in at 54 units/s = 5.4 m/s pointer-space distance, per-frame cap 40 m (Quest 4 m); hull brushes play per stroke | Missing | Progressive append of whole PackedStrokes is easy; per-control-point animation needs incremental updatePositionLS from the StrokeKit brushes (they exist for live painting) | M |
| SAV-51 | Quick load: hold the trigger to skip to the end | Missing | A pinch-hold gesture; no black fade in passthrough (use the glow or an opacity ramp) | S |
| SAV-64 | Repaint (recolour/rebrush) with ClampLuminance(colorLuminanceMin) and geometry rebuild | Partial | No luminance clamp, no tool, and the renderer cannot swap a stroke (SAV-70) | M |
| SAV-65 | Selection family: Select (grab-group merge rules, deselect bakes the transform), Invert, DeleteSelection, DuplicateSelection (stamp merge), Flip, GroupStrokesAndWidgets | Missing | Selection model and renderer-side regroup are required; Flip needs pose reflection (ReflectPoseKeepHandedness) not a similarity transform, then regeneration | L |
| SAV-66 | Widget commands: Create (spawn animation, tilt-meter cost), Hide (toss/delete), Move (final-flag merge rules, custom dimension), Pin | Missing | Depends on stencil, image, model and video widgets (other areas); the merge rules are the part to port verbatim | M |
| SAV-67 | StencilsVisibleCommand, SymmetryWidgetVisibleCommand | Missing | Trivial once the features exist (SPEC MirrorVisibleCommand) | S |
| SAV-68 | Environment commands: SwitchEnvironment (merge keeps first "previous", no-op detection, restores custom environment and lights), ModifyLight/Fog/Skybox (coalesce until final), UnlockSkybox | Partial | No merge (TB: m_NextEnvironment = command.m_NextEnvironment), no custom environment/lights restore, never issued by the app; the four Modify/Unlock commands are Missing | M |
| SAV-70 | Renderer sync for model edits: purged strokes freed on dispose, modified strokes replaced | Missing | GPU memory of redo-discarded and trimmed strokes is never released; Repaint, Transform and Flip cannot render | M |

### T5 / P2 (7)

| ID | Feature | Status | What is missing or wrong | Effort |
|---|---|---|---|---|
| SAV-02 | Directory-form .tilt read, main.json fallback | Done | Nothing | - |
| SAV-03 | Directory-form write and _part/_previous swap; PreferredTiltFormat Zip/Directory/Inherit | Missing | Needed only if directory-form sketches copied in through Files should stay directory form (SPEC 4.3 "Inherit") | S |
| SAV-13 | Refuse files whose RequiredCapabilities are unknown | Missing | Reading stays lenient (Plume can show files TB would refuse); never write the key (already true) | S |
| SAV-34 | Authors and application stamp in metadata (Authors from user config, ApplicationName/Version, SourceId) | Partial | No author setting; SourceId stays raw | S |
| SAV-41 | Persist ThumbnailCameraTransformInRoomSpace; Save Icon tool lets the user aim the thumbnail camera | Missing | Tool is P2 (SPEC 4.5); at least write the pose actually used | M |
| SAV-52 | Timestamp playback and scrubbing (ScenePlaybackByTimeLayered) | Missing | Unreachable in the shipping upstream (m_DefaultSketchPlaybackMode = Distance). Only if the product wants a timeline; requires correct timestamps (SAV-32) | M |
| SAV-69 | Camera-path commands (BaseKnot, CreatePathKnot, RemovePathKnot, MovePositionKnot, ModifyPositionKnot, MoveConstrainedKnot, ModifySpeedKnot, ModifyFovKnot) | Missing | Only with the camera-path feature (P2) | L |

## T6: Environments, audio, onboarding, settings

Scene lighting rig, sky and environments, the audio engine and all sounds, haptics, onboarding flow, settings, accessibility.

### T6 / P0 (14)

| ID | Feature | Status | What is missing or wrong | Effort |
|---|---|---|---|---|
| PNL-39 | Handedness: dominant hand, persisted | Partial | Not persisted (resets each launch), only changes the painting hand | S |
| PNL-40 | Persist user preferences across launches | Partial | Brush, colour, size, hand, immersion, sound, advanced mode all reset ([A-PREFS]) | S |
| ENV-26 | Audio engine: 16-voice one-shot pool, 8 named loops, spatial blend and gain per call, global enable that stops loops and resets pointer audio, user disable flag | Missing | AudioDirector (spec §1.11, AUD-01), pool, loops, mute semantics | M |
| ENV-27 | Audio asset import: 231 clips (118 MB WAV; 193 referenced = 67 MB) to AAC/CAF with a sound-ID manifest; skip the 38 unreferenced | Missing | Importer + manifest + loop-point check (the clips are loops); budget ≤ 25 MB (spec §1.10) | M |
| ENV-28 | Brush audio: up to 3 looping layers per brush, tip-speed-driven volume and pitch with up/down easing, per-brush parameters (Appendix A), mirrored pointers silent | Missing | Extend BrushKit and the importer (spec AUD-02), implement the layer curve (spec AUD-03); note the 3-source limit, pitch range (10, 30), base pitch forced to 1 | M |
| ENV-29 | UI and feedback sound map: about 40 events with levels and rate limits (table in 1.2.2) | Missing | Sound IDs, spatialisation at palette or tool position, rate limits; start with select, hover, undo/redo, grab, save, palette (spec AUD-04); bare hands have no haptics so these carry the feedback | M |
| ENV-30 | World-grab one-shot and scale-speed loop | Missing | Spec AUD-05 uses abs(d ln(scale)/dt)·k·0.2; upstream uses clamp(lerp(…)/3, 0, 0.5) with absolute scale speed (see §4) | S |
| ENV-34 | Audio settings: sound effects on/off and volume, brush sounds on/off | Missing | Settings and mute rule | S |
| ENV-41 | First-run gate: persistent "has played before" flag, session-cached first-run state, reset flags | Missing | Preferences with onboardingCompletedVersion, debug reset launch argument | S |
| ENV-42 | Intro tutorial state machine with gates and early-out (paint 1 cm, settle 1 s, interact) | Missing | Three in-scene steps (pinch to paint, palette, two fists) with gates modelled on upstream thresholds; sparkle and sound cues | M |
| ENV-43 | Welcome surface and permission flow: Welcome card, start button, authorisation, denied card | Partial | Welcome card, explicit authorisation step, Open Settings action | S |
| ENV-56 | Settings and user configuration: handedness, palette side, pressure mode, grip mode, default immersion, sound, saving, help; upstream UserConfig JSON | Partial | Preferences store, Settings window (spec APP-03, APP-12), live immersion change | M |
| ENV-62 | About, acknowledgements and credits (credits is an embedded sketch), FAQ, release notes, ToS, privacy | Missing | Apache NOTICE screen is P0; the rest is P2 | S |
| ENV-63 | Accessibility: every in-scene action reachable from SwiftUI with VoiceOver labels, Dynamic Type, Reduce Motion | Partial | Ornament parity (spec §1.8, APP-08), labels, Dynamic Type, Reduce Motion rules (spec §7.3, NFR-07) | M |

### T6 / P1 (79)

| ID | Feature | Status | What is missing or wrong | Effort |
|---|---|---|---|---|
| PNL-18 | Sketch info: human name without MD5 suffix, authors, description on hover; corrupt-metadata warning "Try re-saving" | Missing | Name rules and error message; SketchMetadata.authors already parsed | S |
| PNL-19 | Showcase tab with featured sketches | Missing | Poly is gone, so this needs a bundled, licensed collection (content brief: "commissioned or licensed only", docs/00-content-brief.md:58). Upstream's 11 Support/Sketches/Promoted are fixtures only | M |
| PNL-20 | Empty and error states: no sketches yet, no showcase, contacting server, out of date, no connection | Missing | A local "no sketches yet, paint something" empty state is P0/S; the cloud ones are N/A | S |
| PNL-21 | Complexity badge on heavy sketches and "Load Complex Sketch?" / "Load Anyway" gates (warning/max triangle limits) | Missing | Local sketches are never gated upstream (DiskSceneFileInfo.cs:130); Plume spec 4.9 defines Soft/Hard budgets from os_proc_available_memory, which is the right design for a headset | M |
| PNL-22 | Tilt meter gauge (5 tiers, "Tilt Meter Full xN") and memory warning/exceeded flow: panel set swaps, "Cancel Action"/"Understood", duplicate blocked, Admin warning button | Missing | No cost model, no meter, no limit. Needed before large sketches crash the app | M |
| PNL-23 | Intro and first-run flow: FadeFromBlack 3 s, FirstRunIntro/Intro states, intro sketchbook with "New Sketch" | Missing | The upstream intro sketch and logo are out of scope (docs/00-content-brief.md:90); a Plume welcome is planned (spec 7.2) | M |
| PNL-24 | "Save your sketch?" exit/leave prompt (Save and Proceed / Cancel) | Missing | Needed once save exists | S |
| PNL-30 | Settings container: slider and toggle panel with Close button | Stub | No Settings window (spec 7.1 specifies one) | M |
| PNL-31 | Brush Tip Angle (0-90 deg, default 25, persisted, disabled with a stylus) | Missing | The setting tilts the brush pointer relative to the controller. Plume's HandBrushEstimator derives the tip orientation from the index finger chain (HandBrushEstimator.swift:5) with no user angle, so decide whether a hand-painting equivalent is wanted | S |
| PNL-32 | Visual Quality levels (bloom, HDR, FXAA, MSAA, LOD, control-point budget) | Missing | Map to Plume render options (glow/bloom, MSAA, render scale, foveation) once the renderer has them | M |
| PNL-34 | Autosimplification on load ("Simplify on Load", default on) with per-quality control-point budget | Missing | Same dependency as PNL-33; important for headset memory | M |
| PNL-36 | Help: Help Center and Release Notes links, "Remove headset to view" card | Missing | A SwiftUI Help window with Link/openURL is trivial; content must be Plume's own | S |
| PNL-37 | About / third-party notices (the NOTICE text) | Missing | Settings > Acknowledgements | S |
| PNL-41 | Advanced / Beginner mode switching which panels exist | Missing | Plume palette has showP1Tools (PaletteLayout.swift:67) but no persisted user mode | M |
| PNL-42 | Reset panels | Missing |  | S |
| PNL-43 | View-only mode (hide panels, pointer, sketch surface and decor) | Missing |  | S |
| PNL-44 | Sound enable/disable and volume (DisableAudio flag, AudioManager.Enabled) | Missing | Settings > Sound (spec 7.1) | S |
| PNL-45 | Privacy strings consistent with features | Done (was Wrong; wave 1) | App Review risk and an unnecessary prompt | S |
| PNL-50 | Environment picker popup: 12 presets, 3x3 or 3x2 + pages, opens on the current preset, highlight | Missing | No picker, no preset icons (upstream icons are asset textures), no visibility flag (Hot, NoLights, Example are not in the shipping manifest). Visible in Beginner mode upstream | M |
| PNL-51 | Selecting an environment is an undoable command, merges while browsing, resets custom lights/backdrop | Partial | Does not reset custom lights/backdrop; nothing renders it ([A-ENV]) | S |
| PNL-52 | Environment transition: fade to black at 2/s then fade in; lerp sky, fog, ambient, reflection and every light; _SceneFadeAmount | Missing | Renderer work (other analyst) plus a fade; ImmersionMode already has .environment | L |
| PNL-53 | Backdrop panel: fog colour, fog density (0-0.04), sky gradient colours A/B, unlock custom sky, gradient orientation sphere; undoable; saved as Environment | Missing | Panel/window, three commands (ModifyFog/ModifySkybox/UnlockSkybox), renderer fog and gradient sky. Spec 1.3 plans an "Environment editor" window (P1) | M |
| PNL-54 | Lights panel: two draggable directional gizmos on a preview sphere, fill/main/secondary colours via HDR/LDR picker, undoable, saved as Lights, auto-dim reflection | Missing | Needs lit brushes in the renderer before it means anything; the gizmo drag maths (dead radius 0.025, damp radius 0.2, exponent 2) are in LightGizmo.cs:31-33 | L |
| PNL-60 | Camera panel: FOV (10-140, 80), video smoothing, post-effects toggle, watermark toggle, snapshot viewfinder | Missing | PRD FR-FIL-09 plans in-app snapshot (P1) | M |
| PNL-61 | Snapshot: trigger takes a UI-free render at the configured size, saves to Snapshots/, flash, shutter sound | Stub | No capture request from the live engine, no UI, no Photos save (NSPhotoLibraryAddUsageDescription not declared) | M |
| PNL-70 | Reference panel shell: 3 tabs, 9 items per page, pager, refresh spinner, no-data popup | Missing | Spec 1.3 plans a "Media" window (P1) | M |
| PNL-71 | Reference images: catalog, icons, lazy load, limits, place as undoable ImageWidget, saved in ImageIndex | Missing | Image widget is the widget analyst's; the import UI and size limits are here | M |
| PNL-72 | Add media: pick files (Photos or Files) instead of dropping into a folder | Missing | PhotosPicker and fileImporter | S |
| PNL-73 | Media library folder layout and seeds | Missing | Spec 4.1 lays it out | S |
| PNL-80 | Export: "Exporting..." overlay, Exports/<name>/<format>/ folders (json, fbx, usd, glb), progress, "Success!" | Missing | USDZ and GLB writers (spec 5.1-5.3); FBX/USD are SDK-gated upstream | L |
| PNL-81 | Export availability (only with visible content) | Missing |  | S |
| PNL-82 | System share of a sketch or snapshot | Missing | Not parity; the native route (ShareLink/fileExporter) replaces upload. Included because the Admin "Share" button has no equivalent | S |
| PNL-92 | Info cards (floating toasts at the hand: intro, hold 10 s, fall; pushed away by hand and face) | Missing | In-scene toast anchored near the wrist or gaze; spec 1.9 plans toasts via RenderRequestQueue | M |
| PNL-93 | Error reporting: "ERROR: msg" card + console + detail; errors queued until UI exists | Partial | No alert center, no in-scene surface, nothing visible while painting | M |
| PNL-95 | Hover descriptions (1-3 line pill on every control) | Missing | .help() in windows; in-scene labels per UI spec 4.8 | S |
| PNL-96 | Button feedback: hover z -0.02 and scale 1.1, press +0.05, unavailable tint 0.4 | Missing | Belongs to the Metal UI toolkit work | M |
| PNL-97 | UI audio cues (hover, select, disabled, panel flip, popup, slider, save, loaded, trash, undo/redo...) | Missing | AudioDirector per spec 1.11; content brief says sound design replaces haptics, P0 minimal | M |
| PNL-100 | Compositor loading overlay: fade to black, caption by type, progress logo, pause rendering, "Success!" | Missing | In-scene fade plus progress when the space is open; window progress otherwise | M |
| PNL-101 | Startup sequence: shader warm-up with faked-monotonic progress bar, FadeFromBlack | Missing | Metal pipeline compilation at space open is the equivalent (renderer analyst) | M |
| PNL-102 | Full-screen fade to black for world reset, intro and teleport | Missing | Compositor-level fade pass (spec: recenter with fade, FR-WLD-02 P0) | M |
| PNL-110 | First-run intro tutorial state machine with hand hints and a hint line to the panel | Missing | PRD FR-APP-02 plans a 3-step onboarding (P0 there); upstream's version is controller-specific | M |
| ENV-04 | Fog: exponential only, per-preset colour and density, density ÷ scene scale refreshed every frame; slider range 0 to 0.04 | Stub | CPU side: write fog uniforms with density ÷ scale; shader side: fog in brush and environment shaders | S |
| ENV-05 | Reflection: preset cubemap and intensity feed Standard-family specular; light edits scale intensity with a log fall-off (0.25) | Missing | Import the four distinct reflection sources (one EXR, three PNG panoramas), prefilter (spec ENV-08), per-preset intensity, the UpdateReflectionIntensity rule | M |
| ENV-06 | Gradient sky (LinearGradient: colour A to B along a direction that follows the scene and the user handle) | Missing | Sky pass with two colours and a direction in scene space | S |
| ENV-07 | Cubemap sky (Custom/Skybox: cube × tint × exposure, quaternion rotation) from 4 panoramas Unity converts to cubemaps (generateCubemap: 2, max 2048 per face) | Missing | Importer converts nightsky, milkyway_PNG (12000×6000), snowysky, gradientblue to ASTC cubes (or samples equirect directly); tint, exposure, rotation | M |
| ENV-08 | Environment geometry and materials: 11 prefabs over 6 base meshes, baked light as detail albedo ×2, concrete/wood/snow/moon textures | Missing | .plumemesh export, loader, environment shaders (spec ENV-06, ENV-07), asset budget (203 MB source) | L |
| ENV-09 | High/low LOD switch by head position inside the bounds radius | Missing | Per-object LOD tag, bounds test with teleportBoundsHalfWidth (already in the JSON) | S |
| ENV-10 | AmbientGrid (White, Blue): two grids blended by scene scale, snapped to a 10-unit grid, near/far fade | Missing | Port the script and the additive shader | S |
| ENV-11 | Environment particles: dust bokeh (all but the empty presets), snow ×2, star fields ×6 | Missing | Stateless GPU particles from the extracted module values in 1.1.4 (spec ENV-09) | M |
| ENV-13 | Environment transition: fade to black over 0.5 s, swap assets, fade in over 0.5 s; skip-fade and instant-switch rules; same-environment no-op | Missing | Transition state machine driving lights, ambient, fog, reflection, sky and envOpacity | M |
| ENV-14 | Environment follows scene pose and scale; fog density ÷ scale; bounds in metres × 10 | Missing | Compose environment transform with the scene pose; assert prefab roots are identity (SceneSettings.cs:556) | S |
| ENV-15 | Environment catalog: 12 selectable presets in manifest order, default Standard, Hot/NoLights/Example not loadable, unknown GUID warns and keeps the current environment | Partial | Mark which presets are user-visible (12), keep the other three loadable for old files, define the unknown-GUID behaviour | S |
| ENV-16 | Preset fields the importer drops: reverb zone, widget home, controller X-ray height, icon | Partial | Extend the importer and EnvironmentPreset (reverb preset id, widget home, icon path); X-ray height can stay dropped | S |
| ENV-17 | Environment icons for the picker (14 preset icons, 3 named after the preset) | Missing | Copy to the asset catalog | S |
| ENV-18 | Environment picker and undoable switch with merge, custom lights/backdrop captured and restored on undo | Stub | UI (a World tab or section on the palette, which has none today, plus the ornament grid), wire to the model, capture and restore custom lights/backdrop like upstream | M |
| ENV-19 | Apply the sketch's environment on load and write it on save: EnvironmentPreset, Lights, Environment; default environment on New Sketch and Reset | Partial | Resolve the GUID, start the transition without the "MR flash" (spec ENV-04), reset to Standard on new sketch | S |
| ENV-20 | Edit the lights: Fill / Main / Secondary lights with HDR picker (log-V, main max 8, secondary max 1), draggable gizmos, undoable ModifyLightCommand, reflection update | Partial | Editor UI (spec APP-23), commands, HDR picker mode, change detection against the preset | M |
| ENV-21 | Edit the backdrop: sky colours A/B, fog colour and density, gradient orientation handle, unlock skybox | Partial | Editor UI, three commands with merge rules, EnvironmentChanged detection | M |
| ENV-24 | Full-immersion backdrop: environment clear colour and sky, not a constant | Stub | Use the preset's sky and clear colour once ENV-06/07 exist; until then at least Standard's clear colour (0.16, 0.16, 0.20) | S |
| ENV-31 | Tool loops and one-shots (eraser, selection, pin, recolor) with fade in/out; selection highlight loop | Missing | Port with the tools | S |
| ENV-32 | Spatialised sources: HRTF, log roll-off 1 to 10 units, Doppler, listener on the head | Missing | Environment node, listener pose from the device anchor, measure on device (spec AUD-07) | M |
| ENV-33 | Session and lifecycle: ambient session, interruption and route changes, mute while capturing | Missing | AVAudioSession category .ambient, restart on configuration change | S |
| ENV-39 | Haptics core: single-pulse and pulse-train API, rate limiting, glow companion | Missing | HapticsRouter over GCController/stylus haptics for Muse and PS VR2 only (hands have none; VERIFY device support, spec FR-INP-02/03) | M |
| ENV-40 | Haptic event map: about 52 call sites (grab, detents, tool ticks, panels, load complete, tutorials) | Missing | Port the durations and patterns with each feature | S |
| ENV-44 | Hint visuals adapted to hands: hint objects that grow and shrink and face-away fade, animated arrow line to the target, controller-model animations | Missing | New hand-specific hint assets (the controller models are not usable); arrow line port is straightforward | M |
| ENV-45 | Tutorials panel: 16 paged tips with animated demos | Missing | Help window with tip pages for hand input; copy and animation are new work | M |
| ENV-46 | Contextual promos: framework (one at a time, idle/active/hide lifecycle, persisted completion counts, pause rules) and 9 promo classes | Missing | Framework M; each promo S, tied to its tool (brush size, share, floating panel, selection, duplicate, save icon, advanced panels) | L |
| ENV-53 | Reset / new sketch: default brush, colour, mirror off, straight edge off, default environment, audio-reactive off, custom palette cleared, panels reset | Partial | Extend as the features appear | S |
| ENV-54 | Sketch load experience: animated playback with quick-load, progress overlay, "Sketch Loaded!" cue and haptic | Missing | Load phase with progress (spec SpacePhase.loading), optional playback (renderer-side animation is another analyst's) | M |
| ENV-55 | Fade primitives: fade to colour or scene, used for start, recenter and environment switch | Missing | Renderer fade parameter and API; honour Reduce Motion (cuts) | S |
| ENV-57 | Quality ladder and governor: 4 levels (bloom, HDR, FXAA, MSAA, LOD cap, anisotropy, stroke simplification, target control points 100 k / 500 k / 2.5 M / 10 M) and the mobile dynamic controller | Missing | QualityGovernor and the per-level table | M |
| ENV-58 | Load-time auto-simplification: estimate stroke weight, reduce control points to a target with RDP | Missing | Port RdpStrokeSimplifier and the weights; overlaps the files/complexity analyst | M |
| ENV-59 | Platform limits object: hull vertex and knot caps (2500/6000 PC), memory-warning vertex count, quick-load distance per frame (40), snapshot size cap (16000), export switches | Missing | A PlatformLimits for visionOS (spec §4.9 budgets, APP-27) | S |
| ENV-60 | In-scene notifications (info cards, error cards, controller console line) | Missing | Toast surface and AlertCenter | M |
| ENV-64 | Localization: none upstream (English strings in prefabs and code) | Missing | String catalogs and lint (spec §7.4, APP-16) | S |
| ENV-65 | Privacy and metadata hygiene: privacy manifest, only the usage strings the shipped features need, export compliance key | Done (was Wrong; wave 1) | Remove or gate the microphone string, add the manifest (spec APP-17) | S |
| ENV-68 | Immersion control (Plume-specific, no upstream equivalent since upstream is always VR): passthrough, portal and environment modes, live switching with a cross-fade, Crown amount, recenter, per-sketch mode | Partial | Live switch with watchdog and close-and-reopen fallback, portal mode, per-sketch persistence and precedence rules, recenter; the composite side belongs to the renderer analysts | L |
| ENV-69 | Environment preset data needed for rendering: fog, clear, ambient, sky colours and exposure, lights, reflection intensity, bounds, prefab name | Done | nothing for the data itself; see ENV-15, ENV-16 for what it omits | S |
| ENV-70 | .tilt environment metadata round trip: EnvironmentPreset GUID (default Standard), Lights, Environment (gradient, fog, reflection, Open Brush Skybox) | Done | none at the format level; applying it is ENV-19 | S |

### T6 / P2 (34)

| ID | Feature | Status | What is missing or wrong | Effort |
|---|---|---|---|---|
| PNL-25 | Cloud sync tab (Drive): mirrored read-only sketches, backup toggles, download-on-open with progress, read-only notice | Missing | iCloud Drive is the platform equivalent (spec 4.8, PRD says P1; priority here P2 by the briefing's "online" rule) | L |
| PNL-33 | Stroke Simplification slider (8 detents) with Update/Cancel and repaint progress overlay | Missing | RDP simplifier is not ported (absent: searched rdp and simplif in App/ and PlumeCore/Sources: only the optional drop-mask parameter StrokeGeneration.swift:73-90) | M |
| PNL-35 | Distance Indicator toggle for the straightedge | Missing | Straightedge itself is missing | S |
| PNL-38 | Version text and hidden Credits sketch | Missing | Version only; the embedded Credits sketch is out of scope | S |
| PNL-55 | Light-gizmo hover hint, Disco mode easter egg | Missing | Polish | S |
| PNL-62 | AutoGif / TimeGif / Video capture styles (disabled in the shipped configs; Video needs ffmpeg) | Missing | Not available in the upstream default build either; AVAssetWriter replaces ffmpeg | L |
| PNL-63 | Camera paths: knots, select (9), delete, show/hide, preview, record | Missing | Record is commented out upstream (README.md:281-286) | L |
| PNL-64 | Save-icon tool: user frames the thumbnail | Missing | Auto-framing covers P0; this is user control | M |
| PNL-65 | Teleport tool: parabola, bounds, fade to black | Missing | On visionOS the user walks; the equivalents are recenter and canvas grab (other analyst). Only meaningful for very large sketches in full immersion | M |
| PNL-74 | Reference videos: tab, widget with play/pause, skip 10 s, scrubber, volume | Missing | AVPlayer texture into the renderer | L |
| PNL-75 | Local 3D models: tab, rotating preview icons, spawn ModelWidget | Missing | USDZ/ModelIO loader (spec 5.7, P2) | L |
| PNL-76 | Online model gallery (Poly) | Missing | Poly is gone; Icosa Gallery is the planned replacement (spec 6.3, P2) | L |
| PNL-83 | Upload popup state machine (Sketchfab), progress ring on the Share button | Missing | Sketchfab is out of scope in the content brief (docs/00-content-brief.md:89); keep only as a P2 note | L |
| PNL-94 | Output window line stack and controller console | Missing | Folded into the toast system; the wrist console (clock, log) is a P2 nicety | S |
| PNL-98 | Controller haptics at UI events | Missing | Hands: spatial audio instead (UI spec 4.7); Muse/PS VR2 CoreHaptics is P1 in the input spec | S |
| PNL-99 | Page-flip and panel transition animations (24/s) | Missing | Reduce-Motion alternative needed | S |
| PNL-111 | Tips 'N Tricks panel (16 looping tips) | Missing | Help window page with short clips | M |
| PNL-112 | Promo system (11 contextual nudges, completed once) | Missing |  | M |
| PNL-120 | Frame timing/profile displays | Partial | Dropped-frame bar and frame-time histogram; MetricKit/Instruments cover most | S |
| PNL-121 | Tiltasaurus draw-the-word game | Missing | Game content and popup | S |
| PNL-122 | Audio-visualisation popup and listening state | Missing | Tied to P2 audio-reactive brushes (FR-PNT-13); needs mic permission flow | M |
| ENV-12 | Space extras: Moon sphere with 4096×2048 colour and normal maps, emissive Sun, three flare quads placed by VRFlare | Missing | Mesh, two large textures (32 MB source), emissive shader, flare placement | S |
| ENV-22 | Disco mode easter egg (random light rotation and colour keyframes, beat jump) | Missing | Optional; trivial once lights are editable | S |
| ENV-23 | Environment reverb: six GvrAudioRoom shoebox rooms, one per preset | Missing | Map to AVAudioEnvironmentNode reverb parameters or a preset; only meaningful in .full | M |
| ENV-25 | Per-environment widget home (snap position for media widgets) | Missing | Only needed with reference images and models (P1 to P2) | S |
| ENV-35 | Intro and first-run music, transition and "magic controller" cues, volume 0 on load | Missing | One-shot startup sound (7.7 s mono) and sketch-loaded cue; do not port the unreferenced 37 MB music files | S |
| ENV-36 | Audio-reactive pipeline: capture, 512-sample FFT, 10 bands, 4 envelope followers, textures and vectors (1.2.4), AUDIO_REACTIVE keyword gating | Stub | Write the DSP spec, then AudioTextures plus FFT (Accelerate vDSP), the 4 followers, quirks listed in 1.2.4 | L |
| ENV-37 | Audio capture source and normalisation: system loopback replaced on visionOS; gain normalisation (decay 2.5 s, max ×5), attach/detach thresholds, status text | Missing | Microphone tap (or in-app music tap) with permission flow; keep the automatic gain; no system-audio capture on visionOS (VERIFY) | M |
| ENV-38 | Audio-reactive toggle UX: panel button and pop-up with status, badge on audio-reactive brushes, reset on new sketch | Missing | Toggle in Studio and palette, permission prompt only on opt-in (PRD FR-PNT-13) | S |
| ENV-47 | Intro sketch shown during first run and on start: baked 48-batch prefab (68.9 MB; 25-batch 21.8 MB simple), dissolve parameter, 5 s fade-in and 1.5 s fade-out; source Support/Sketches/Intro/Intro_Sketch_Full.tilt (8.3 MB) | Missing | Author a new intro sketch; dissolve is colour × (1 - _IntroDissolve) in 17 intro shaders | M |
| ENV-48 | Light-gizmo hint and quick-load hint | Missing | With the lights editor | S |
| ENV-61 | Tiltasaurus prompt generator: 255 prompts (Concept 84, Noun 158, Place 13), pop-up, Tiltasaurus_<word> filenames | Missing | The JSON is portable as is; SwiftUI window | S |
| ENV-67 | Debug HUD and profiling hooks (fps, frame time, profile modes) | Partial | Frame-time HUD and signposts | S |
| ENV-71 | Foveation: render-quality control that replaces Quest fixed-foveation and GPU level | Done | n/a; the quality governor is ENV-57 | S |

## T7: Media, camera, export and online

Reference images/models/video, camera tools, export formats, sharing, plus later-phase features.

### T7 / P1 (29)

| ID | Feature | Status | What is missing or wrong | Effort |
|---|---|---|---|---|
| WDG-42 | Stencil versus mirror z-fight nudge (0.001 u) | Missing | Apply in the symmetric pointer | S |
| WDG-43 | Straight-edge guide: Line, Circle, Sphere; 0 / 45 / 90 degree snap; length meter | Missing | Whole feature | M |
| WDG-44 | ImageIndex data (incl. legacy Images, tint and pin arrays) | Done | No fixture exercises a real ImageIndex | S |
| WDG-45 | Reference image import: Photos or Files picker, jpg/jpeg/png (add HEIC), library, caches, platform limits | Stub | SwiftUI importer, sandbox copy, catalog (the file-name key must stay stable), downsizing | M |
| WDG-46 | Image widget rendering: aspect quad, alpha cutout 0.5, legacy 0.75 tint, backface | Missing | Textured-quad pass with a texture binding (the renderer has none: briefing) | M |
| WDG-47 | Image placement: size normalisation, size range, collider bloat, home z-fight offset | Missing | Port formulas | S |
| WDG-49 | Dropper reads image pixels | Missing | Depends on the dropper (tools analyst) | S |
| WDG-51 | ModelIndex data (FilePath, AssetId, InSet upgrade, legacy Transforms, RawTransforms) | Done | No real-file fixture; legacy bounds-centred maths absent (WDG-54) | S |
| WDG-52 | Model importers: glTF/GLB (own parser), OBJ/MTL, USD(Z), FBX | Missing | ModelIO covers OBJ and USD (VERIFY); glTF needs a custom importer; FBX is not available on Apple platforms | L |
| WDG-53 | Model rendering: lit PBR or Lambert materials, textures, emissive, alpha, negative scale | Missing | New mesh pipeline with textures and lighting | L |
| WDG-54 | Model widget logic: 0.25 m start size, size range, pivot semantics, legacy conversion, container bloat, snap rule | Missing | Port the formulas in section 1.5 | M |
| WDG-55 | Model catalog: library folder, recursive scan, watcher, missing-model placeholders re-resolved later | Missing | Library location in the sandbox, scan, path semantics | M |
| WDG-58 | Reference library UI: images and models tabs (and videos), paging, "add assets" | Missing | Media window | M |
| WDG-71 | Snapshot render: virtual camera at any pose and FOV, offscreen, 1920x1080 default, supersampling 2 | Partial | Capture request queue (app-model-persistence-spec.md:233), UI-free pass, MSAA or SSAA | M |
| WDG-72 | Handheld camera tool: viewfinder on the brush hand, FOV 80 in [10, 140], portrait auto-align with 10 degree hysteresis | Missing | Tool with a viewfinder quad and a live preview; or a simpler "snap from here" action | M |
| WDG-73 | Snapshot output: unused <sketch>_NN.png, disk-space check, shutter sound, saved toast | Missing | Save to Photos (VERIFY permission) or Files; toast | S |
| WDG-78 | Thumbnail camera pose: reuse the last pose, else head position looking at the last 50 strokes; bounding-box variant | Partial | Compute the pose (head-based best guess) and convert to room space | S |
| WDG-80 | Head and gaze accessors | Partial | Gaze ray and a Head accessor shared by widgets, pins and the cone test | S |
| WDG-83 | Notification cards and console lines (Error, ReportFileSaved) | Missing | Toast and alert model used by every feature above | M |
| SAV-80 | Export flow: Exports/<Name>/<fmt>/, progress, info card, README | Missing | SPEC 5.1/EXP-06: format sheet, progress with cancel, fileExporter or ShareLink, Quick Look | M |
| SAV-81 | Export collector: active strokes whose brush allows export, group then brush split, 65,534-vertex batches, dm to m, basis change, winding flip, widget payloads | Missing | SPEC EXP-02. BrushDescriptor has no allowExport field (BrushKit/BrushDescriptor.swift); harmless, all 85 upstream assets are m_AllowExport: 1 | M |
| SAV-82 | GLB (glTF 2.0) export | Missing | SPEC EXP-05 (3 d). Upstream conventions are in 1.9; several differ from the spec text (section 4, items 9-11) | M |
| SAV-83 | USD / USDZ export + Quick Look | Missing | Upstream USD = meshes and BasisCurves with per-knot time and pressure (ExportUsd.cs:289-340); Plume plan = USDZ with UsdPreviewSurface (SPEC 5.2, EXP-03/04) | M |
| SAV-88 | Share the .tilt itself (Share sheet, AirDrop, Files) | Missing | SPEC 5.4/EXP-07; fix the UTType MIME (Info.plist:94-96 has application/octet-stream; upstream application/vnd.google-tiltbrush.tilt, TiltFile.cs:43) | S |
| SAV-89 | Preview an exported USDZ in Quick Look | Missing | PreviewApplication.open behaviour while a CompositorServices space is open is unverified (SPEC V24) | S |
| SAV-93 | Cloud sketch storage and sync (upstream: Google Drive) | Missing | Replace with iCloud Drive (SPEC 4.8, SKB-12/13): needs the iCloud entitlement and NSFileCoordinator writes | L |
| SAV-95 | Snapshot to PNG (<Sketch>_NN.png), max dimension 4096 (Quest) / 16000 (PC) | Missing | UI-free offscreen render exists (OffscreenViewProvider.writePNG); Photos needs add-only permission and NSPhotoLibraryAddUsageDescription (absent from Info.plist). Camera tool UX belongs to the cameras area | M |
| SAV-100 | Bundled sample sketches | Partial | Promoted and Intro are artists' work and cannot ship (docs/legal-and-licensing.md:19). The fixtures are bundled in all configurations; SPEC SKB-03 wants the loader compiled out of Release | M |
| SAV-101 | Showcase set in the sketchbook (Curated tab) and its offline fallback | Missing | The JSON points at dead Poly URLs. Needs original or licensed showcase sketches shipped read-only (SPEC SKB-15, on-demand pack) | M |

### T7 / P2 (35)

| ID | Feature | Status | What is missing or wrong | Effort |
|---|---|---|---|---|
| WDG-48 | Missing-image placeholder keeps name and aspect | Missing | Placeholder visual | S |
| WDG-50 | Legacy tint flag (TintStates) | Missing | Apply 0.75 multiply for tinted entries | S |
| WDG-56 | Model picking: box collider plus GPU per-mesh intersection (radius 0.3) | Missing | Box test first; per-mesh pick optional | M |
| WDG-57 | Video widget, catalog, controls, state restore (Videos data kept raw) | Missing | AVPlayer to Metal texture, controls window, dummy for missing files | L |
| WDG-59 | Default media (Andy, Tiltasaurus, logo, animated logo) | Missing | Bundle assets; Andy and Tiltasaurus are OBJ (do not load upstream without FBX SDK) | S |
| WDG-60 | CameraPaths data: typed knot lists (PathKnots, RotationKnots, SpeedKnots, FovKnots) | Partial | CameraPathMetadata structs and room-to-canvas conversion (WDG-69) | S |
| WDG-61 | Path maths: Hermite positions, 30-sample segments, PathT, arc-length steps, projection, MoveAlongPath | Missing | Port | M |
| WDG-62 | Rotation, speed and FOV interpolation (quaternion-component Hermite, polarity fix, loops) | Missing | Port; speed Lerp(0.05, 100, v/20), FOV Lerp(10, 140, v/5) | M |
| WDG-63 | Knot edit bookkeeping: insert, remove, orphan rules, loop detection | Missing | Port with a test table | M |
| WDG-64 | Camera path tool (5 modes, extension preview, loop snap) | Missing | Tool plus spatial hit-testing | M |
| WDG-65 | Path widget interaction: per-knot grab (3 cm), tangent, speed, FOV handles; snaps; preview override | Missing | Knot picking (tracking-area budget: pages of <= 32 knots per spec), handles | L |
| WDG-66 | Preview and playback: FollowingPath, scrub bar, loop end | Missing | A ghost camera or a preview window (not head motion) | M |
| WDG-67 | Path visuals: 30-point line per segment, knot meshes, active and inactive tint, labels | Missing | Line and knot rendering | M |
| WDG-68 | Path commands, selection and delete (hide) UI | Missing | Undo set and a SwiftUI window | M |
| WDG-69 | Space conversion: knots are room-space in the file | Missing | canvasFromKnot = (roomFromScene * sceneFromCanvas)^-1 * roomFromKnot, inverse on save | S |
| WDG-70 | Record a path to video | Missing | Needs WDG-76 | L |
| WDG-74 | Auto GIF (20 frames, 0.05 s, 600 px, 10 cm arc about 0.6 m) | Missing | Frame loop on the offscreen provider plus an ImageIO GIF writer. Disabled upstream | M |
| WDG-75 | Time GIF (hold up to 5 s at 10 fps, 600 px) | Missing | Same, plus hold gesture and trash. Disabled upstream | M |
| WDG-76 | Video capture (30 fps, audio, min 1 s, preview, share) | Missing | AVAssetWriter from the offscreen provider. Disabled upstream | L |
| WDG-79 | Manual save-icon camera tool and hi-res or GIF save icons (off by default) | Missing | Research 04 says drop the manual tool | M |
| WDG-81 | Full-screen fade used by world reset, teleport and load | Missing | A composite-pass alpha; per-immersion behaviour | S |
| WDG-82 | Ground-plane grid fade-in while grabbing the world | Missing | Overlay (navigation analyst owns the trigger) | S |
| WDG-84 | Camera preferences (FOV, smoothing, post effects, watermark) | Missing | Preferences keys | S |
| WDG-85 | Drop cam: spectator camera modes | Missing | No display to target; recommend drop (research/04-interaction-ui.md:150) | L |
| SAV-84 | OBJ, STL, VRML | Missing | Experimental upstream. STL (z-up, cm) and OBJ are cheap and useful for printing | S |
| SAV-85 | Per-vertex stroke timestamps in export (_TB_TIMESTAMP) | Missing | Needs real timestamps (SAV-32) | S |
| SAV-86 | Reference image and model export (image quads with PBR transparent material, models only if exportable, empties otherwise) | Missing | Depends on media widgets | M |
| SAV-87 | Particle and billboard brush export | Missing | Upstream writes the raw particle vertices with offsets in NORMAL renamed _TB_UNITY_NORMAL; the spec's baked crossed quads are Plume's own design | M |
| SAV-90 | Cloud upload flow and states | Missing | Replace with Share sheet and (optionally) Icosa upload | M |
| SAV-91 | Sketchfab upload (OAuth2, self-contained glTF 2 .gltf + textures + sketch.tilt zipped) | Missing | Still a live service but needs OAuth credentials; a GLB exported with embedded textures and shared through ShareLink covers the use case without a client secret | M |
| SAV-92 | Icosa Gallery browse, download, publish (Poly's successor) | Missing | Public REST API; UGC rules (App Review 1.2) | L |
| SAV-94 | SharePlay co-painting | Missing | SPEC SPK-05, SHR-01..06; spatial Personas are unavailable with CompositorServices (SPEC 6.1) | L |
| SAV-96 | Animated GIF (AutoGif 350x350 orbit, TimeGif 500x500 5 s at 10 fps) with custom palette quantizer and dither | Missing | ImageIO CGImageDestination writes GIFs natively; HEVC is the better format on visionOS | M |
| SAV-102 | Intro sketch and tutorial sketch, Credits and "Ashley's" embedded sketches | Missing | Credits become Acknowledgements (APP-12); intro belongs to onboarding | S |
| SAV-103 | Default media seeding and MediaLibraryReadme.txt | Missing | Media library is a media-area item; list for completeness | S |

