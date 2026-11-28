# 06: Satin (Swift + Metal 3D framework) as the renderer base for Plume

Scope: whether Satin should power Plume, the visionOS 26 rewrite of Tilt Brush. Plume renders with CompositorServices and Metal in an `ImmersiveSpace` and needs both full and mixed (passthrough) immersion. The toolchain is Xcode 26 on an M4.

How this was checked: I made shallow clones (LFS skipped) of both upstreams into
`scratchpad/satin/fabric` (Fabric-Project/Satin @ `ea4cd137`) and `scratchpad/satin/hirez`
(Hi-Rez/Satin @ `a91c469f`). For Fabric I later deepened the history to 656 commits so I could trace regressions. I read the code statically and didn't run any Satin build scripts. I couldn't compile it locally because this Mac has Xcode 15.2 / Swift 5.9 on macOS 13.7 x86_64, and Satin needs swift-tools 6.0. I added GitHub metadata from `gh`, build results from Swift Package Index, and Apple's docs.
All `file:line` references are to the Fabric clone (`ea4cd13`) unless they're prefixed `hirez/`.

---

## TL;DR

**Recommendation: (c). Don't take Satin as a dependency. Borrow its patterns, plus a few MIT `.metal` snippets.**

1. **The visionOS path doesn't compile on Satin's maintained line today.** That holds for `main` and for the only 2.0 tag. I found at least three hard compile errors, all in `#if os(visionOS)` files. CI builds only macOS, so it never sees them.
2. **The visionOS integration is behind Apple's current API.** It builds the projection from `view.tangents`, which was deprecated in visionOS 2.0, and it uses the single-drawable `queryDrawable()`. It has no progressive immersion, no render quality control, no hover/tracking areas and no capture drawable.
3. **The renderer is built for small scenes, not thousands of stroke batches.**
   - Each `Mesh` allocates a 192 KiB vertex-uniform ring when layered stereo is on.
   - Every frame it walks and updates the whole scene graph.
   - Transparency is sorted only by `renderOrder`.
   - Order-independent transparency (OIT), multiple render targets (MRT) and screen-space post effects are disabled or 2D-only under layered stereo.
4. **Dynamic geometry reallocates or fully re-copies the buffer on every change.** The maintainer's own issue #46 says dynamic geometry has no lifetime policy.
5. **Bus factor is about 1, and the API churns heavily.** The library is in Swift 5 language mode with minimal concurrency checking. All shaders compile at runtime from source, synchronously, on first use.

What to borrow, with file references, is listed in §6. That section also has a pinned spike line, in case someone wants to try Satin for a throwaway prototype, and a full skeleton of our own CompositorServices loop.

---

## 1. Status

| Item | Finding | Evidence |
|---|---|---|
| Canonical repo | **github.com/Fabric-Project/Satin**. It's a GitHub fork of Hi-Rez/Satin and the maintained line. `github.com/rezaali/Satin` does not exist ("Repository not found"). | `gh api repos/Fabric-Project/Satin` gives `fork: true, parent: Hi-Rez/Satin`. README.md "Credits" says Satin is now maintained by the Fabric Project, led by Anton Marini. |
| Original repo | **Hi-Rez/Satin is archived (read-only).** Last push 2025-04-15, HEAD `a91c469f517cef1946d5ed4dd9771df4843a30ef`, 849 stars, 78 forks. | `gh api repos/Hi-Rez/Satin` gives `archived: true`; https://swiftpackageindex.com/Hi-Rez/Satin |
| License | MIT, "Copyright (c) 2025 Hi-Rez" | `LICENSE` |
| Latest release / tag (Fabric) | One release, **"Satin 2.0 - Beta 1 (v 20.0.0)"**: tag `20.0.0-Beta-1`, commit `980d6cc1e585e2000210755d1c50044903c97b69`, published 2026-06-08. Nothing is tagged after it. `main` has moved about 40 commits since. | `gh api repos/Fabric-Project/Satin/releases`, `git ls-remote --tags` |
| Latest tag (Hi-Rez) | `13.0.0` (2023-05-10), which predates visionOS support. visionOS arrived later, untagged, in commit `9f80f4a` "added support for visionOS" (Jan 2024). | `gh api repos/Hi-Rez/Satin/commits/13.0.0` |
| Latest commit (Fabric main) | `ea4cd13`, 2026-10-08, Anton Marini, merge of PR #52 (SF Symbols text) | `git log -1` |
| Activity | Active: 99 stars, 11 forks, 10 open issues, last push 2026-10-09. The last 80 commits are almost all `vade` (Anton Marini). Occasional outside PRs come from tobyspark, dreness, mnmly and JustinMeans. | `gh api …/contributors`: rezaali 872, vade 278, wtholliday 44, syedhali 22, everyone else ≤5 |
| Primary consumer | **Fabric**, Anton Marini's node-based creative-coding app for macOS. Recent work targets its needs: the iterator node (#46), `MetalView` teardown (PRs #49 and #50), `CAMetalDisplayLink` (#1). | issue and PR list (`gh issue list -R Fabric-Project/Satin --state all`) |
| Swift tools | `// swift-tools-version: 6.0`, but **`swiftLanguageModes: [.v5]`**, C++17 | `Package.swift:1, :50-51` |
| Min platforms | macOS 15, iOS 18, **visionOS 2** (Hi-Rez: macOS 14, iOS 17, visionOS 2) | `Package.swift:7`; `hirez/Package.swift:7` |
| SPM products | `Satin` (Satin + SatinCore), `SatinCore`, `Satin Dynamic` (`type: .dynamic`) | `Package.swift:8-23` |
| Targets | `SatinCore`: C headers plus about 6,055 lines of C++ in `.mm` files (`<vector>`, `<iostream>`, no Obj-C classes), with a module map. `Satin`: about 39,000 lines of Swift plus resources `.copy("Pipelines")` (169 `.metal` files) and `.copy("Textures")`. | `Package.swift:25-38`; `Sources/SatinCore/include/SatinCore.modulemap` |
| Dependencies | No external packages. It uses Apple frameworks: Metal, Combine, ModelIO, SwiftUI, ARKit and CompositorServices. | `Package.swift:24` |
| CI | GitHub Actions on `macos-14` with Xcode 16.2 runs `swift build` and `swift test`. **That's macOS only, so no visionOS or iOS slice is ever compiled.** | `.github/workflows/build.yml` |
| Xcode projects | `SUPPORTED_PLATFORMS` includes `xros xrsimulator`. `SWIFT_VERSION = 5.0` and **`SWIFT_STRICT_CONCURRENCY = minimal`**. | `Satin.xcodeproj/project.pbxproj`, `Example/Example.xcodeproj/project.pbxproj` |
| Docs | README, CHANGELOG.md (the 2.0 migration notes) and the Example app. There's no DocC or API reference. | repo root |
| Package index | Fabric-Project/Satin isn't on Swift Package Index (404). SPI shows Hi-Rez `main` @ `a91c46` **building successfully for visionOS** (Swift 6.4 / Xcode 27.0, 2026-09-19). Hi-Rez `13.0.0` fails there. | https://swiftpackageindex.com/Hi-Rez/Satin/builds, https://swiftpackageindex.com/builds/26776F6E-3FF8-4355-90FD-4B035CC3DBEE |

---

## 2. visionOS support

### 2.1 What exists

- **`SpatialRenderer`** (`Sources/Satin/Views/SpatialRenderer.swift`) owns the `LayerRenderer`, an `ARKitSession` with a `WorldTrackingProvider`, a render thread and the frame loop. It was called `MetalLayerRenderer` before 2.0 (CHANGELOG "Renderers" table).
- **`SatinImmersiveSpace`** (`Sources/Satin/Views/SatinImmersiveSpace.swift:14-37`) is a SwiftUI `Scene` that wraps `ImmersiveSpace` and `CompositorLayer(configuration: renderer)`. It offers **only `.mixed` and `.full`** (`:35`).
- **Stereo:** the default is layered layout with vertex amplification on device, and dedicated layout in the simulator (`:42-46`). `Context.vertexAmplificationCount` is 2 when the layout is `.layered` (`:52-60`). The pipeline sets `maxVertexAmplificationCount` (`Shaders/Utilities/ShaderBlending.swift:76-79`). The encoder calls `setVertexAmplificationCount(_:viewMappings:)` (`Core/RenderEncoder.swift:1250`). All built-in shaders index `vertexUniforms[amp_id]` through `[[amplification_id]]` (`Pipelines/Common/VertexShader.metal:1-17`). A `LAYERED` shader define is injected (`Core/Context.swift:76-78`). Dedicated layout falls back to one render pass per eye (`SpatialRenderer.swift:181-218`).
- **Foveation:** foveation is enabled when the capability is present (`:112-125`). Rasterization rate maps are attached per view in dedicated layout (`:202-208`) and as `rasterizationRateMaps.first` in layered layout (`:240`).
- **MSAA:** memoryless `type2DMultisampleArray` color and depth targets, resolved into the drawable (`:295-379`). The examples run with `sampleCount 1`.
- **Examples:** `Example/Example/Renderers/Vision/Immersive3DRenderer.swift` (mixed, clear color `.zero`), `ImmersivePostRenderer.swift` (full, scene rendered to texture then a layered post pass) and `ImmersiveSuperShapesRenderer.swift`. They're registered in `Example/Example/ExampleApp.swift:23-27`.

### 2.2 Per-eye view and projection from `LayerRenderer.Drawable` (verbatim API shapes)

```swift
// SpatialRenderer.swift:23-46
open class SpatialRenderer: Renderer, CompositorLayerConfiguration {
    public internal(set) var layerRenderer: LayerRenderer!
    public internal(set) var arSession = ARKitSession()
    public internal(set) var worldTracking = WorldTrackingProvider()
    open var arSessionDataProviders: [any DataProvider] { [worldTracking] }
    open override var colorPixelFormat: MTLPixelFormat { .bgra8Unorm_srgb }
    open override var depthPixelFormat: MTLPixelFormat { .depth32Float }
    open var isFoveationEnabled: Bool { true }
    open var layerLayout: LayerRenderer.Layout { .layered }   // .dedicated in simulator

// Overridable hooks (:126-142)
    open func drawView(view: Int, frame: LayerRenderer.Frame,
                       renderPassDescriptor: MTLRenderPassDescriptor, commandBuffer: MTLCommandBuffer,
                       camera: PerspectiveCamera, viewport: MTLViewport) {}              // dedicated: once per eye
    open func draw(frame: LayerRenderer.Frame,
                   renderPassDescriptor: MTLRenderPassDescriptor, commandBuffer: MTLCommandBuffer,
                   cameras: [PerspectiveCamera], viewports: [MTLViewport],
                   viewMappings: [MTLVertexAmplificationViewMapping]) {}                 // layered: once, both eyes
    open func preDraw(frame: LayerRenderer.Frame)
        -> (drawable: LayerRenderer.Drawable, commandBuffer: MTLCommandBuffer, cameras: [PerspectiveCamera])?
    open func postDraw(frame: LayerRenderer.Frame, drawable: LayerRenderer.Drawable, commandBuffer: MTLCommandBuffer)
    open func renderFrame() throws
```

```swift
// SpatialRenderer.swift:149-161, preDraw: single drawable, pose at presentation time
guard let drawable = frame.queryDrawable() else { return nil }
...
let time = LayerRenderer.Clock.Instant.epoch.duration(to: drawable.frameTiming.presentationTime).timeInterval
let deviceAnchor = worldTracking.queryDeviceAnchor(atTimestamp: time)
drawable.deviceAnchor = deviceAnchor

// SpatialRenderer.swift:243-254, layered view mappings
viewports.append(view.textureMap.viewport)
viewMappings.append(MTLVertexAmplificationViewMapping(
    viewportArrayIndexOffset: UInt32(index),
    renderTargetArrayIndexOffset: UInt32(view.textureMap.sliceIndex)))

// SpatialRenderer.swift:382-421, a NEW PerspectiveCamera per eye per frame
let camera = PerspectiveCamera()                       // :392, no longer compiles (see 2.3)
camera.viewMatrix = (deviceAnchor * view.transform).inverse
camera.updateViewMatrix = false
camera.projectionMatrix = .init(ProjectiveTransform3D(
    leftTangent: Double(view.tangents[0]), rightTangent: Double(view.tangents[1]),
    topTangent: Double(view.tangents[2]), bottomTangent: Double(view.tangents[3]),
    nearZ: Double(drawable.depthRange.y), farZ: Double(drawable.depthRange.x),
    reverseZ: true))                                   // :411-419
camera.updateProjectionMatrix = false
```

Reverse-Z is used consistently: `clearDepth: 0` (`RenderEncoder.swift:384`) and `depthCompareFunction = .greaterEqual` (`Core/Material.swift:191`).

### 2.3 visionOS does not compile on Fabric `main` (or on `20.0.0-Beta-1`)

I found these by reading the code and confirmed them against the history. I couldn't compile locally (see the top).

| # | Location | Problem | Since |
|---|---|---|---|
| 1 | `Views/SpatialRenderer.swift:392` | `PerspectiveCamera()`. No zero-argument initializer exists. `Camera.init(context:label:)` (`Core/Camera.swift:95`) and `Object.init(context:…)` (`Core/Object.swift:436`) now require a `Context`. | Commit `7850e02` "Ton of strictness updates for context setting", **2026-04-17**. Before it, `Object.init(context: Context? = nil)` existed (`git show 7850e02~1:Sources/Satin/Core/Object.swift:437`). The `20.0.0-Beta-1` tree has the same call (`git show 980d6cc:…SpatialRenderer.swift:382`). |
| 2 | `Views/SpatialRenderer.swift:50` | `public weak var errorDelegate: SatinErrorDelegate?`. **That type is defined nowhere.** It was renamed to `ErrorRenderDelegate` (`Views/ViewRendererDelegate.swift:15`, used in `ViewRenderer.swift:25`), but the visionOS-only file was missed. | Commits `31f5ccd` and `8513cfc`, 2026-07-26 |
| 3 | `Views/SatinImmersiveSpace.swift:29` | `renderer.setup()` is called without `try` inside the `CompositorLayer` closure, but `Renderer.setup()` is now `throws` (`Views/Renderer.swift:141`). | `31f5ccd`, 2026-07-26 |

This has happened before: PR #27 "Fix visionOS Build" (Dec 2025) came from an outside contributor. The root cause is that CI is macOS-only (`.github/workflows/build.yml`). The upstream visionOS build last known to work is the **archived** Hi-Rez `main` @ `a91c469f`, per SPI's build matrix.

### 2.4 Gaps against the visionOS 26 CompositorServices surface

| visionOS 26 feature | Satin | Notes |
|---|---|---|
| `drawable.computeProjection(convention:viewIndex:)` | **No.** It uses `view.tangents`, which is **deprecated since visionOS 2.0** (`SpatialRenderer.swift:412-415`). | The compiler warning tells you to use the compute-projection API instead (https://developer.apple.com/forums/thread/788500). On visionOS 26.2 the runtime logs "BUG IN CLIENT: For mixed reality experiences please use cp_drawable_compute_projection API" (https://developer.apple.com/forums/thread/812588). **That hits us directly because we ship mixed immersion.** |
| `frame.queryDrawables()` (1 or 2 drawables, with `.builtIn` / `.capture` targets) | **No.** Uses `queryDrawable()` (`:149`) | Without it, Reality Composer Pro's high-quality capture drawable never gets rendered (WWDC25 session 294 https://developer.apple.com/videos/play/wwdc2025/294/; https://developer.apple.com/documentation/compositorservices/layerrenderer/frame) |
| `.progressive` immersion (layered only; `drawableRenderContextStencilFormat`, `drawable.addRenderContext`, `drawMaskOnStencilAttachment`, `endEncoding`) | **No.** `SatinImmersiveSpace` hard-codes `.mixed, .full` (`:35`) | WWDC25-294 |
| `configuration.maxRenderQuality` / `layerRenderer.renderQuality` | No | WWDC25-294 |
| Tracking areas and hover effects (`trackingAreasFormat`, `drawable.addTrackingArea`) | No | WWDC25-294 |
| `RemoteImmersiveSpace` (Mac → Vision Pro) | No | WWDC25-294 |
| Robustness | `fatalError("Failed to initialize ARSession")` (`:72`). The render thread is a raw `Thread` started from inside a `Task` (`:77-85`). Two `PerspectiveCamera` objects, each with Combine publishers, are allocated every frame (`:382-404`). | |
| Layered stereo plus 2.0 features | **Alpha OIT is disabled when `vertexAmplificationCount > 1`** (`RenderEncoder.swift:414-416`). G-buffer (MRT) textures are created as plain 2D, never arrays (`RenderEncoder.swift:2799-2812`, normals; the same for PBR, velocity and others). So `forwardPlus` and `deferredGeometry`, and with them SSAO, SSGI, motion blur and depth of field, **don't work with layered rendering**. Only plain `.forward` is usable on device. | |

---

## 3. Core architecture

### 3.1 Object model (it is inspired by three.js)

- **`Renderer`** (`Views/Renderer.swift:11`) owns the loop, the in-flight semaphore (3 frames, `Constants/Constants.swift:12`) and the MSAA, depth and stencil textures. Its subclasses are `ViewRenderer` (MTKView-like, `CAMetalDisplayLink`) and `SpatialRenderer` (CompositorServices).
- **`RenderEncoder`** (`Core/RenderEncoder.swift:13`, about 2,900 lines) walks the scene graph, orders passes (shadows, then opaque, then alpha OIT, then classic transparent) and encodes into a caller-supplied `MTLRenderPassDescriptor` and `MTLCommandBuffer`. It was called `Renderer` before 2.0.
  ```swift
  public func draw(renderPassDescriptor: MTLRenderPassDescriptor, commandBuffer: MTLCommandBuffer,
                   scene: Object, cameras: [Camera], viewports: [MTLViewport],
                   viewMappings: [MTLVertexAmplificationViewMapping] = [])            // :538
  public func draw(..., scene: Object, camera: Camera, viewport: MTLViewport? = nil)   // :524
  public func draw(..., cameras: [Camera], viewports: [MTLViewport], viewMappings: …, renderTarget: MTLTexture) // :493, render-to-texture
  ```
- **`Context`** (`Core/Context.swift:11-72`) is a struct holding the device, pixel formats, sample count, `vertexAmplificationCount`, `renderingMode`, `activeOutputs` and `alphaOitEnabled`. **Every `Context.init` creates a new `MTLCommandQueue`** (`:57`). Pipelines and per-object uniform buffers are keyed by `context.id`.
- **`Object`** is the scene-graph node: transform, children, about 12 Combine `PassthroughSubject`s per instance (`Core/Object.swift:19-429`) and `Codable`.
- **`Renderable: Object`** (`Core/Renderable.swift:12`) adds `renderOrder`, `renderLayer`, `cullMode`, `material`, a `preDraw: ((MTLRenderCommandEncoder) -> Void)?` hook (`:87`) and abstract `isDrawable` and `draw` methods.
- **`Mesh: Renderable`** (`Core/Mesh.swift:17`) pairs a `Geometry` and a `Material` and supports submeshes. Related types: **`InstancedMesh`** (`Objects/InstancedMesh.swift:17`, per-instance `modelMatrix` and `normalMatrix` buffer) and **`TessellationMesh`**.
- **`Geometry`** (`Core/Geometry.swift:24`) has vertex attributes, an `ElementBuffer`, a BVH, bounds, and `open` `bind`, `draw` and `generateVertexDescriptor` methods. About 30 generators ship with it (Box, Sphere, Tube, Line, Text, Slug text and more).
- **`Material`** (`Core/Material.swift`) holds a `Shader`, a `ParameterGroup` of uniforms, `blending`, depth state and an `onBind: ((MTLRenderCommandEncoder) -> Void)?` hook (`:214`). It can also bind arbitrary extra buffers and textures: `set(_ buffer: MTLBuffer?, index: VertexBufferIndex)` (`:622`). **`SourceMaterial`** loads `Shaders.metal` from a `pipelineURL` and can live-reload it.

### 3.2 Shader system: runtime compilation from `.metal` source

- `.metal` files ship as package resources (`Package.swift:37`) and are read from `Bundle.module` (`Utilities/Paths.swift:11-17`).
- `#include "…"` is resolved **by a Swift regex preprocessor that inlines the file text** (`Utilities/MetalFileCompiler.swift:170-189`). It falls back to Satin's own `Satin/`, `Chunks/`, `Library/` and `Includes/` folders and to host-supplied `shaderIncludeRootURLs` (`Paths.swift:26-31`, added in PR #51, 2026-08).
- Generated code is spliced in at marker comments (`// inject defines`, `// inject vertex`, `// inject instancing args`, …), in `Shaders/Utilities/ShaderSourceInjections.swift`. The `Vertex` struct itself is **generated from the geometry's `MTLVertexDescriptor`** (`:56-88`).
- Compilation is `device.makeLibrary(source:options:)` (`Shaders/Utilities/ShaderLibraryCache.swift:60`), then `makeRenderPipelineState(descriptor:options:[.bindingInfo, .bufferTypeInfo], reflection:)` (`ShaderPipelineCache.swift:108`). Results are cached per configuration.
- **It's synchronous and lazy.** `Shader.getPipeline` calls `setupPipeline` the first time a material and context pair is drawn (`Core/Shader.swift:523-575`). That means a compile can happen on the render thread in the middle of a frame. Satin never uses `MTLBinaryArchive` (I grepped for it).
- A precompiled path exists. If no `pipelineURL` is set, it uses `libraryURL` (`makeLibrary(URL:)`) or `device.makeDefaultLibrary()` (`ShaderLibraryCache.swift:62-66`). You then lose the source-parsed uniform `ParameterGroup` and the injected vertex struct.
- **On device:** `makeLibrary(source:)` is public API, available since visionOS 1.0 (https://developer.apple.com/documentation/metal/mtldevice/makelibrary(source:options:)). Compiling **bundled** source therefore works and is generally App Store-compatible. Guideline 2.5.2 is aimed at downloaded code that changes app features. Apple's own guidance is to ship precompiled binaries for performance (https://developer.apple.com/documentation/metal/shader-libraries). I found no Apple statement that specifically addresses Metal runtime compilation, so that point is my inference.

### 3.3 Vertex layouts, blending, sorting, instancing, post

- **Custom vertex layouts.** Attributes are keyed by `VertexAttributeIndex` (Position, Normal, Texcoord, Tangent, Bitangent, Color, … `Custom0`–`Custom11`, at `Constants/Pipelines/VertexConstants.swift:53-80`). Each binds to its own `VertexBufferIndex` (`:11-41`), or several can share one `InterleavedBuffer`. The default `Vertex` is position, normal, uv (`Pipelines/Satin/Vertex.metal`).
- **Blending.** `Blending` = `disabled`, `alpha`, `additive`, `subtract`, `custom` (`Constants/Blending.swift:11-17`). `additive` is `src·srcA + dst·1` for both RGB and **alpha** (`ShaderBlending.swift:95-101`). `alpha` is non-premultiplied, with a `srcA·srcA` alpha term. **Neither preset suits passthrough compositing.** In mixed immersion, additive glow should leave destination alpha untouched, and alpha brushes should be premultiplied. `.custom` can express both.
- **Transparency ordering.** Sorting is by **`renderOrder: Int` only**: no distance or depth sort and no frustum culling (`Renderer/RenderList.swift:16`; `RenderEncoder.swift:832-834`). Bucket order is fixed: opaque, then alpha OIT, then classic transparent (CHANGELOG "Alpha Order-Independent Transparency"). OIT is off under layered stereo (§2.4).
- **Instancing.** `InstancedMesh(context:label:geometry:material:count:)` (`Objects/InstancedMesh.swift:74`) uses a per-instance matrix buffer. The `ARDrawingRenderer` example uses it to draw strokes as 20,000 instanced spheres (`Example/Example/Renderers/AR/ARDrawingRenderer.swift:29`).
- **Post-processing.** `PostProcessEncoder` (`PostProcessing/PostProcessEncoder.swift`) is a full-screen quad driven by a `Material`. It has layered overloads that take `viewports` and `viewMappings` (`:112-124`) and amplifies via `PostProcessRenderEncoder.swift:240-250`.
  - Built-in post effects: SSAO, SSGI, motion blur and bokeh depth of field. **All are 2D and none are layered** (§2.4).
  - Tonemapping functions: ACES, Filmic, Lottes, Reinhard (two variants), Uchimura, Uncharted2 and Unreal, in `Pipelines/Library/Tonemapping/*.metal`.
  - **Bloom isn't in the library.** It exists only as an example class (`Example/Example/Utilities/Generators/BloomGenerator.swift`, a 2D compute down/upsample).

---

## 4. Dynamic geometry (strokes being drawn)

- **The default path reallocates on every change.** Changing a `BufferAttribute` or `InterleavedBuffer` marks it `needsUpdate`, and the next `getBuffer` call runs `device.makeBuffer(bytes:length:)`. That's a fresh `MTLBuffer` plus a full copy (`Geometry/Utilities/InterleavedBuffer.swift:67-76`, `BufferAttribute.swift:133-144`).
- **The versioned path copies everything every update.** With `setMinimumEncodesPerFrame(n>1)`, one ring `MTLBuffer` per vertex stream is sized `align256(length) × n × maxBuffersInFlight`. It's reallocated whenever the data outgrows it, and every update `memcpy`s the **entire** dataset into the next slot (`Core/Geometry.swift:582-628`; index buffer `:630-674`).
- There's no append-only API, no partial-range update and no capacity-growth policy.
- **Changing geometry also rebuilds the BVH.** Any change sets `updateBounds` and `updateBVH` (`Geometry.swift:104-112`). For triangle meshes `computeBounds()` **builds a full BVH** (`:510-512`, `:141-150`). `Mesh.computeBounds()` uses it too (`Core/Mesh.swift:360-374`), so any bounds or world-bounds query or raycast after an edit costs O(n log n).
- **The maintainer agrees.** Issue #46 (open, 2026-06-20) lists the lack of a lifetime policy for dynamic geometry among Satin's root buffering problems: https://github.com/Fabric-Project/Satin/issues/46.
- **Can we supply our own MTLBuffers? Partly, and it's awkward.**
  - `Material.set(_:index:)` (`Material.swift:622`) binds extra buffers.
  - `Material.onBind` and `Renderable.preDraw` give raw access to the encoder.
  - `Geometry.bind(renderEncoderState:shadow:)`, `draw(renderEncoderState:instanceCount:indexBufferOffset:vertexStart:)` and `generateVertexDescriptor()` are all `open` (`Geometry.swift:184, :219, :432`).
  - However, `Mesh.isDrawable` requires `!geometry.vertexBuffers.isEmpty` (`Mesh.swift:50-54`), and `vertexBuffers` is `public private(set)` (`Geometry.swift:102`). A truly external buffer source therefore means subclassing `Mesh` or `Renderable` and overriding `isDrawable` and `draw`. At that point we've written our own batch renderer inside Satin's object model and still pay its per-object overhead (§5).
- **Threading constraints.** The scene graph has no synchronization. `Object`, `Geometry` and `Material` are non-`Sendable` classes and must be mutated only on the render thread. Only the shader and pipeline caches are guarded, and unsynchronized reads there were only fixed in PR #48 (2026-07-13). The examples themselves mutate scene objects from a `Task` while the render thread reads them (`Example/…/Vision/Immersive3DRenderer.swift:66-73`).

---

## 5. Risks

| Risk | Severity | Evidence |
|---|---|---|
| **visionOS broken on the maintained line, and CI doesn't build it** | High | §2.3. `.github/workflows/build.yml` |
| **Per-object memory under layered stereo** | High for thousands of batches | `Renderable.ensureVertexUniformBuffer` gives every `Mesh` a `VertexUniformBuffer` with `encodesPerFrame = maxSubPassesPerFrame = 32` (`Renderable.swift:141-163`, `Constants.swift:16`). Its length is `alignedSize × (3 × 32) × amplificationCount` (`Buffers/VertexUniformBuffer.swift:54`). `VertexUniforms` is 800 B, aligned to 1,024 B (I measured this with clang against the header in `SatinCore/include/Types.h:105-121`). So each mesh costs **192 KiB layered, 96 KiB dedicated**: about 192 MiB for 1,000 stroke batches and about 960 MiB for 5,000. (Hi-Rez's version was 4.5 KiB per mesh; the factor of 32 is a Fabric 2.0 addition for point-light shadow sub-passes.) |
| **Per-frame CPU cost is O(scene)** | Medium–High | Every frame it: <br>• recursively traverses the scene and calls `update()` on every object; <br>• does `as? Light`, `as? Renderable` and `as? IBLEnvironment` casts; <br>• runs per-material `update()` and per-renderable, per-eye uniform writes, including a 4×4 `inverse` (`RenderEncoder.swift:2062-2200`, `VertexUniformBuffer.swift:108-146`); <br>• re-sorts and re-filters the render lists for every pass (`RenderList.swift:16`, `RenderEncoder.swift:976-982`). <br>There's no culling. The maintainer's issue #20 is about cutting this traversal. `Object.add` does a linear `firstIndex` check (`Object.swift:541`), so adding N children is O(N²). |
| **API churn** | High | In the last six months: `Renderer`→`RenderEncoder`, `PostProcessor`→`PostProcessEncoder`, `MetalLayerRenderer`→`SpatialRenderer`; a context is now mandatory in every initializer; `setup()`, `update()` and `draw()` now throw (CHANGELOG.md; commits `7850e02`, `31f5ccd`). The only 2.0 tag is "Beta 1", and `main` is ~40 commits past it. |
| **Bus factor** | High | Essentially one active maintainer (vade), whose priority is the macOS Fabric app. Hi-Rez upstream is archived. |
| **Docs** | Medium | Only a README, CHANGELOG and the example app; no API reference. |
| **Swift 6 / Xcode 26** | Medium | The package builds in Swift 5 mode (`Package.swift:50`) with `SWIFT_STRICT_CONCURRENCY = minimal`. It has 43 `nonisolated(unsafe)` globals, non-`Sendable` scene classes, and a `Thread { self.renderLoop() }` that captures a non-`Sendable` self (`SpatialRenderer.swift:79`). <br>Xcode 26 will build it as a dependency, but a Swift 6 app module needs `@preconcurrency import Satin` and strict confinement to the render thread. <br>Issue #26: a Swift 6 project on Xcode 26.1.1 failed with C++ narrowing errors in `SatinCore/Generators.mm` when pointing at the old Hi-Rez URL; it built against the Fabric fork. |
| **Runtime shader compilation** | Medium | It's App Store-compatible when the sources are bundled (§3.2). But the compile is synchronous on first draw, so expect hitches when a new brush first appears. There are no binary archives, and errors are only `print`ed (`Shader.swift:568-573`). Never download shader source: guideline 2.5.2. |
| **Mixed-immersion correctness** | Medium | It uses deprecated tangents (the "BUG IN CLIENT" log), and its blend presets aren't premultiplied (§2.4, §3.3). |

---

## 6. Recommendation: **(c) Don't use Satin; borrow its patterns**

**Why not (a), Satin as the full engine:**
- Its visionOS path doesn't compile and is behind Apple's current API.
- Its per-object memory and per-frame traversal costs are the wrong shape for Tilt Brush's thousands of canvas-space batches.
- Its transparency ordering and its OIT, MRT and post-processing features don't work under layered stereo.
- Its dynamic-geometry model is reallocate-or-full-copy.

**Why not (b), selected parts:**
- The useful pieces (post-process encoders, materials, the shader library) are welded to `Context`, `RenderEncoder`, `Mesh` and `Material` and to runtime source compilation. You can't import its post chain without importing the whole object model.
- The math and camera helpers duplicate what PlumeMath already has (Unity-convention `TrTransform`).
- `SatinCore` (C++ BVH and triangulator) is the only cleanly separable product, and Plume doesn't need it.
- Taking a 39,000-line dependency for a handful of `.metal` functions is a poor trade.

### 6.1 What to borrow (MIT, with attribution in NOTICE)

| Borrow | From | Why |
|---|---|---|
| Frame-loop ordering: `queryNextFrame` → `startUpdate`/`endUpdate` → `predictTiming` + `wait(optimalInputTime)` → drawable → `startSubmission` → encode → `encodePresent` → `commit` → `endSubmission` | `SpatialRenderer.swift:275-293, :144-173, :267-273` | Correct order and pose-at-presentation-time |
| Layered vs dedicated branching, view mappings from `textureMap.sliceIndex`, a rate map per layout | `SpatialRenderer.swift:181-264` | |
| Memoryless MSAA array targets resolved into drawable textures | `SpatialRenderer.swift:295-379` | If we turn on MSAA |
| `[[amplification_id]]` indexing a per-eye uniform array, plus `maxVertexAmplificationCount` on the pipeline | `Pipelines/Common/VertexShader.metal:1-17`; `ShaderBlending.swift:76-79` | |
| Layered full-screen post pass (amplified quad, `renderTargetArrayLength = viewCount`) | `Example/…/Vision/ImmersivePostRenderer.swift:107-155`; `PostProcessRenderEncoder.swift:240-250` | Template for an optional bloom and tonemap pass |
| A blend-preset table, rewritten for premultiplied output | `ShaderBlending.swift:82-120` | |
| Shader snippets: `Library/Tonemapping/*.metal`, `Oklab.metal`, `Noise{2,3,4}D.metal` (Ashima Arts, MIT, header kept), `Easing`, `Map`, `Random` | `Sources/Satin/Pipelines/Library/` | Check each file's header for third-party provenance before vendoring. They compile into **our** `default.metallib` offline. |
| A versioned ring-buffer idea, made append-only | `Geometry.swift:582-628` | |

### 6.2 Package.swift

**Production: no Satin dependency.**

**Throwaway spike only** (for example, a Satin debug overlay to compare visuals). Pin by exact revision; there's no usable tag:

```swift
// Option 1: archived upstream, last commit SPI builds for visionOS (Swift 6.4 / Xcode 27.0, 2026-09-19).
// The API predates 2.0: `Renderer` (not RenderEncoder), no `context:` in Mesh/Camera inits, MetalLayerRenderer.
.package(url: "https://github.com/Hi-Rez/Satin.git", revision: "a91c469f517cef1946d5ed4dd9771df4843a30ef"),

// Option 2: maintained line. ea4cd13 does NOT compile for visionOS as-is (§2.3), so fork it, apply the
// 3 fixes below, and pin to *your* fork's commit:
// .package(url: "https://github.com/<our-org>/Satin.git", revision: "<sha of ea4cd137 + visionOS fix>"),
//   SpatialRenderer.swift:50   SatinErrorDelegate          -> ErrorRenderDelegate
//   SpatialRenderer.swift:392  PerspectiveCamera()         -> PerspectiveCamera(context: ctx)  (thread ctx into updateCameras)
//   SatinImmersiveSpace.swift:29 renderer.setup()          -> do { try renderer.setup() } catch { … }
//   and switch getCameraInfo to drawable.computeProjection(convention: .rightUpBack, viewIndex:)
```

### 6.3 Skeleton: our CompositorServices loop rendering our own passes to both eyes

This targets visionOS 26 / Xcode 26. Our code owns the frame loop, the stroke batches and the pipelines. The Satin-derived patterns are marked.

```swift
import ARKit
import CompositorServices
import Metal
import SwiftUI

// MARK: - Scene

@main
struct PlumeApp: App {
    @State private var style: ImmersionStyle = .mixed
    var body: some Scene {
        WindowGroup { ControlPanel() }
        ImmersiveSpace(id: "Canvas") {
            CompositorLayer(configuration: PlumeLayerConfiguration()) { @MainActor layerRenderer in
                PlumeRenderLoop.start(layerRenderer)            // spawns a dedicated render thread
            }
        }
        .immersionStyle(selection: $style, in: .mixed, .full) // add .progressive once 6.3.1 is wired
    }
}

struct PlumeLayerConfiguration: CompositorLayerConfiguration {
    func makeConfiguration(capabilities: LayerRenderer.Capabilities,
                           configuration: inout LayerRenderer.Configuration) {
        configuration.colorFormat = .bgra8Unorm_srgb            // or .rgba16Float for HDR glow and bloom
        configuration.depthFormat = .depth32Float
        let foveation = capabilities.supportsFoveation
        configuration.isFoveationEnabled = foveation
        let layouts = capabilities.supportedLayouts(options: foveation ? [.foveationEnabled] : [])
        configuration.layout = layouts.contains(.layered) ? .layered : .dedicated   // simulator → dedicated
        if foveation { configuration.maxRenderQuality = .init(0.8) }            // visionOS 26 dynamic quality
    }
}

// MARK: - Render loop (all Metal state is confined to this thread)

final class PlumeRenderLoop: @unchecked Sendable {
    static func start(_ layerRenderer: LayerRenderer) {
        let loop = PlumeRenderLoop(layerRenderer)
        let thread = Thread { loop.run() }
        thread.name = "Plume Render"
        thread.qualityOfService = .userInteractive
        thread.start()
    }

    private let layerRenderer: LayerRenderer
    private let device: MTLDevice
    private let queue: MTLCommandQueue
    private let arSession = ARKitSession()
    private let world = WorldTrackingProvider()
    private let inFlight = DispatchSemaphore(value: 3)
    private let frameUniforms: FrameUniformRing   // ours: [eye0, eye1] viewProj + canvas matrix, 3-deep ring
    private let strokes: StrokeBatchRenderer      // ours: PSOs from default.metallib (function constants), prebuilt async
    private let post: LayeredPostChain?           // ours, optional: bloom + tonemap (pattern from ImmersivePostRenderer)

    private init(_ lr: LayerRenderer) {
        layerRenderer = lr
        device = lr.device
        queue = device.makeCommandQueue()!
        frameUniforms = FrameUniformRing(device: device)
        strokes = StrokeBatchRenderer(device: device, configuration: lr.configuration)
        post = nil
        Task { [arSession, world] in try? await arSession.run([world]) }        // no fatalError
    }

    private func run() {
        while true {
            switch layerRenderer.state {
            case .invalidated: return
            case .paused: layerRenderer.waitUntilRunning()
            default: autoreleasepool { renderFrame() }
            }
        }
    }

    private func renderFrame() {
        guard let frame = layerRenderer.queryNextFrame() else { return }

        frame.startUpdate()
        strokes.applyPendingEdits()          // drain a lock-free queue fed by the model and input thread
        frame.endUpdate()

        guard let timing = frame.predictTiming() else { return }
        LayerRenderer.Clock().wait(until: timing.optimalInputTime)

        let drawables = frame.queryDrawables()          // visionOS 26: .builtIn, plus .capture while recording
        guard !drawables.isEmpty else { return }

        inFlight.wait()
        frame.startSubmission()
        for (n, drawable) in drawables.enumerated() {
            let cmd = queue.makeCommandBuffer()!
            if n == drawables.count - 1 { cmd.addCompletedHandler { [inFlight] _ in inFlight.signal() } }

            let t = LayerRenderer.Clock.Instant.epoch
                .duration(to: drawable.frameTiming.presentationTime).timeInterval   // see extension below
            let anchor = world.queryDeviceAnchor(atTimestamp: t)
            drawable.deviceAnchor = anchor
            let originFromDevice = anchor?.originFromAnchorTransform ?? matrix_identity_float4x4

            let eyes: [Eye] = drawable.views.indices.map { i in
                let v = drawable.views[i]
                return Eye(view: (originFromDevice * v.transform).inverse,
                           proj: drawable.computeProjection(convention: .rightUpBack, viewIndex: i), // NOT tangents
                           viewport: v.textureMap.viewport,
                           slice: v.textureMap.sliceIndex)
            }
            encode(drawable: drawable, eyes: eyes, cmd: cmd)
            drawable.encodePresent(commandBuffer: cmd)
            cmd.commit()
        }
        frame.endSubmission()
    }

    private func encode(drawable d: LayerRenderer.Drawable, eyes: [Eye], cmd: MTLCommandBuffer) {
        let layered = layerRenderer.configuration.layout == .layered
        let passCount = layered ? 1 : eyes.count                 // pattern: SpatialRenderer.swift:181-264
        let slot = frameUniforms.write(eyes: eyes, canvas: strokes.canvasFromScene) // one write per frame, not per batch

        for p in 0..<passCount {
            let rp = MTLRenderPassDescriptor()
            rp.colorAttachments[0].texture = d.colorTextures[p]
            rp.colorAttachments[0].loadAction = .clear
            rp.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0) // passthrough shows in .mixed
            rp.colorAttachments[0].storeAction = .store
            rp.depthAttachment.texture = d.depthTextures[p]
            rp.depthAttachment.loadAction = .clear
            rp.depthAttachment.clearDepth = 0                    // reverse-Z
            rp.depthAttachment.storeAction = .store              // the compositor uses depth
            if layerRenderer.configuration.isFoveationEnabled,
               d.rasterizationRateMaps.indices.contains(layered ? 0 : p) {
                rp.rasterizationRateMap = d.rasterizationRateMaps[layered ? 0 : p]
            }
            if layered { rp.renderTargetArrayLength = d.views.count }

            guard let enc = cmd.makeRenderCommandEncoder(descriptor: rp) else { continue }
            let passEyes = layered ? eyes : [eyes[p]]
            enc.setViewports(passEyes.map(\.viewport))
            if layered {
                var maps = passEyes.indices.map {
                    MTLVertexAmplificationViewMapping(viewportArrayIndexOffset: UInt32($0),
                                                      renderTargetArrayIndexOffset: UInt32(passEyes[$0].slice))
                }
                enc.setVertexAmplificationCount(passEyes.count, viewMappings: &maps)
            }
            frameUniforms.bind(enc, slot: slot, eyeOffset: layered ? 0 : p)   // shader: fu.eye[amp_id]

            strokes.encodeOpaque(enc)        // one draw per batch: shared growable vertex/index MTLBuffers,
                                             // drawIndexedPrimitives(range) per batch, no per-batch uniforms
            strokes.encodeAdditive(enc)      // blend rgb one/one, alpha zero/one: glow doesn't darken passthrough
            strokes.encodeAlphaSorted(enc)   // premultiplied (one, 1-srcA), batches sorted back-to-front per frame
            strokes.encodeLiveStroke(enc)    // the stroke being drawn: small triple-buffered tail, rewritten per frame
            enc.endEncoding()
        }
        post?.encode(cmd: cmd, drawable: d, eyes: eyes)   // optional: layered post pass (ImmersivePostRenderer pattern)
    }
}

struct Eye { var view: simd_float4x4; var proj: simd_float4x4; var viewport: MTLViewport; var slice: Int }

extension LayerRenderer.Clock.Instant.Duration {         // same extension point as SpatialRenderer.swift:16-21
    var timeInterval: TimeInterval {
        let c = components
        return TimeInterval(c.seconds) + TimeInterval(c.attoseconds) * 1e-18
    }
}
```

Matching Metal vertex stage. This is the Satin pattern, but compiled offline into `default.metallib`:

```metal
struct EyeUniforms   { float4x4 viewProj; float4x4 view; };
struct FrameUniforms { EyeUniforms eye[2]; float4x4 sceneFromCanvas; float time; };

vertex VOut strokeVertex(StrokeVertex in [[stage_in]],
                         ushort amp [[amplification_id]],                     // 0 in dedicated layout
                         constant FrameUniforms& fu [[buffer(1)]]) {
    VOut o;
    float4 world = fu.sceneFromCanvas * float4(in.position, 1.0);             // Tilt Brush batches live in canvas space
    o.position = fu.eye[amp].viewProj * world;
    o.color = in.color; o.uv = in.uv;
    return o;
}
```

Notes on the skeleton:
- **Stroke batches.** Use one growable `MTLBuffer` pair per brush and material bucket. Append into the tail, and grow by doubling into a new buffer. While older frames are in flight, the GPU only reads `[0, committedCount)`, so appending past that point is safe with no copy.
- **The live stroke.** Its last few control points are re-tessellated every frame, so it lives in a small triple-buffered scratch buffer and moves into its batch when the stroke ends.
- **No per-batch matrices.** Batches need no per-object uniforms, which avoids Satin's 192 KiB per object.
- **Pipelines.** Build them from offline-compiled functions with function constants, creating them at launch with the async `makeRenderPipelineState(descriptor:completionHandler:)`. Optionally harvest them into a `MTLBinaryArchive`. This avoids the first-draw hitches that Satin's runtime compile causes.

#### 6.3.1 Progressive immersion (visionOS 26, layered only), to add later

In `makeConfiguration`, when `layout == .layered`:
- set `configuration.drawableRenderContextStencilFormat` to a format listed in `capabilities.drawableRenderContextSupportedStencilFormats`;
- set `drawableRenderContextRasterSampleCount = 1`.

Per drawable:
1. `let ctx = drawable.addRenderContext(commandBuffer: cmd)`.
2. Attach a stencil texture of that format to the pass. `renderTargetArrayLength` must equal the view count.
3. Call `ctx.drawMaskOnStencilAttachment(commandEncoder: enc, value: 200)` and `enc.setStencilReferenceValue(200)`.
4. Draw with a stencil test of `.equal`.
5. Finish with `ctx.endEncoding(commandEncoder: enc)` **instead of** `enc.endEncoding()`.

Sources: WWDC25-294 and https://developer.apple.com/documentation/compositorservices/layerrenderer/drawable/rendercontext/drawmaskonstencilattachment(commandencoder:value:). Verify on device.

#### 6.3.2 For the spike only: drawing a Satin scene from our loop (Fabric 2.0 API, patched fork)

```swift
// Created once on the render thread. Never allocate cameras per frame (Satin itself does: SpatialRenderer.swift:392).
let satinCtx = Context(device: device, sampleCount: 1, colorPixelFormat: .bgra8Unorm_srgb,
                       depthPixelFormat: .depth32Float, vertexAmplificationCount: layered ? 2 : 1)
let satinEncoder = RenderEncoder(context: satinCtx, clearColor: .zero,
                                 colorLoadAction: .load, depthLoadAction: .load)   // composite over our strokes
let satinCams = (0..<2).map { _ in PerspectiveCamera(context: satinCtx) }
let overlay = Object(context: satinCtx, label: "Overlay", [/* Mesh(context: satinCtx, geometry:…, material:…) */])

// Per frame, in a SEPARATE pass after our encoder ends (same rp textures):
for (i, e) in passEyes.enumerated() {
    satinCams[i].viewMatrix = e.view;       satinCams[i].updateViewMatrix = false
    satinCams[i].projectionMatrix = e.proj; satinCams[i].updateProjectionMatrix = false
}
satinEncoder.draw(renderPassDescriptor: rp, commandBuffer: cmd, scene: overlay,
                  cameras: Array(satinCams.prefix(passEyes.count)),
                  viewports: passEyes.map(\.viewport), viewMappings: maps)        // RenderEncoder.swift:538
```

---

## Sources

- https://github.com/Fabric-Project/Satin (clone @ `ea4cd137609eaf3128a858f7072656385dd0367d`), plus releases, issues #20, #26, #38 and #46, and PRs #27, #48 and #51
- https://github.com/Hi-Rez/Satin (archived; clone @ `a91c469f517cef1946d5ed4dd9771df4843a30ef`)
- https://swiftpackageindex.com/Hi-Rez/Satin/builds and https://swiftpackageindex.com/builds/26776F6E-3FF8-4355-90FD-4B035CC3DBEE
- https://developer.apple.com/videos/play/wwdc2025/294/ (What's new in Metal rendering for immersive apps)
- https://developer.apple.com/documentation/compositorservices/layerrenderer/frame and https://developer.apple.com/documentation/compositorservices/layerrenderer/drawable
- https://developer.apple.com/forums/thread/788500 (`tangents` deprecated, use `computeProjection`) and https://developer.apple.com/forums/thread/812588 (mixed-reality client-bug log)
- https://developer.apple.com/documentation/metal/shader-libraries and the `makeLibrary(source:options:)` reference
