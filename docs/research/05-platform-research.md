# 05 — Apple platform capabilities and prior art for a native Tilt Brush rewrite on visionOS

Research date: 2026-10-09. Target: visionOS 26. Renderer decision (from the user, relayed by the coordinator): **CompositorServices + Metal**. Because of that decision, CompositorServices comes first below and RealityKit second.

**Legend.** **[F]** means a fact confirmed in the cited source. **[I]** means my inference or recommendation, which is not stated by the source. **[S]** means a secondary or third-party source, such as press, forum users or blogs. Every claim carries a URL. Apple documentation pages were read from their `.md` endpoints, so the availability metadata quoted here is Apple's own.

**Version context.** visionOS 26 shipped on 2025-09-15 ([S] https://www.uploadvr.com/visionos-26-out-now-apple-vision-pro/). visionOS 27 was announced at WWDC26 in June 2026 ([F] https://developer.apple.com/videos/play/wwdc2026/287/), and Xcode 27 (visionOS 27 SDK) is listed on Apple's Xcode support page ([F] https://developer.apple.com/support/xcode/). Several useful APIs exist **only in visionOS 27**, and they are flagged where they appear.

---

## 0. Executive summary (facts that most affect architecture)

1. **Additive blending and bloom.**
   - CompositorServices gives you full Metal, so any blend state and any post-process pass is yours to write. The compositor imposes three constraints:
     - colors must be **premultiplied alpha**,
     - depth must be **reverse-Z**,
     - in mixed immersion (passthrough), a pixel shows **only if alpha > 0 and depth is valid** ([F] WWDC24 10092).
   - **[I]** Classic "alpha = 0, rgb added" additive strokes would therefore vanish over passthrough. Glow brushes must write a non-zero alpha and depth.
   - **[I]** Bloom has to run on the **foveated (rasterization-rate-mapped) textures**, or on an intermediate target, so it needs rate-map-aware sampling.
   - RealityKit on visionOS has **no post-process hook**. `PostProcessEffect` is iOS/macOS/tvOS 26 only, and visionOS is absent even in the 2026 docs. Its only blend modes are `.add` and `.alpha`.
2. **Accessory tracking (visionOS 26).**
   - PS VR2 Sense controllers and Logitech Muse are discovered via **GameController** (`GCController` / `GCStylus`, product categories `GCProductCategorySpatialController` / `GCProductCategorySpatialStylus`).
   - They are tracked via **ARKit `AccessoryTrackingProvider`**, which has `predictAnchor(for:at:)`, and that works in a CompositorServices render loop. They can also be tracked via **RealityKit `AnchorEntity(.accessory…)`** with `SpatialTrackingSession(.accessory)`.
   - `AccessoryAnchor` exposes the 6DoF transform, velocity, angular velocity, `heldChirality` and tracking state.
   - Muse exposes **analog tip pressure** (`.stylusTip`), **analog force on the secondary button** and haptics (`CHHapticEngine`).
   - Requirements: `NSAccessoryTrackingUsageDescription` and `GCSupportedGameControllers` = `SpatialGamepad`.
   - **The simulator does not support accessory tracking.**
3. **Toolchain.**
   - The user's Mac is a **MacBookPro14,3 (2017, Intel i7-7700HQ) on macOS 13.7**. Its last supported macOS is Ventura, and Apple states that **visionOS development requires an Apple silicon Mac**. Upgrading macOS on this machine is not an option; **new hardware is required**.
   - Minimums:
     - Xcode 16.0 (visionOS 2 SDK) needs macOS 14.5+.
     - Xcode 26.0–26.3 (visionOS 26–26.2 SDK) needs macOS 15.6+.
     - Xcode 26.4+ needs macOS 26.2+.
     - Xcode 27 needs macOS 26.6+.
   - App Store uploads have required Xcode 26 / visionOS 26 SDK since 2026-04-28.
4. **Unity path vs native.**
   - Open Brush (main branch) moved to **Unity 6000.6 + URP 17.6 in Sept 2026** (verified in the repo), but it has **no visionOS port or issue**.
   - Unity's visionOS fully-immersive and MR modes **require Unity Pro/Enterprise/Industry**. Pro is listed at $2,310/yr.
   - Unity's Metal mode requires **HDR disabled for passthrough** and lists known stability, frame-rate and bloom-with-foveation issues.
   - **[I]** A Unity port is the fastest route to feature parity (brushes, .tilt I/O and Icosa already work). Native wins on passthrough quality, Apple-API depth (hover effects, accessories, SharePlay, Personas only via RealityKit), app size, licensing cost and long-term control.

---

## 1. CompositorServices on visionOS 26 (the chosen renderer)

### 1.1 What changed per release

| Feature | Since | Source |
|---|---|---|
| `CompositorLayer`, `LayerRenderer`, `onSpatialEvent`, foveation via `MTLRasterizationRateMap`, layouts `dedicated/shared/layered`, `minimumFrameRepeatCount` | visionOS 1 | [F] https://developer.apple.com/videos/play/wwdc2023/10089/ ; https://developer.apple.com/documentation/compositorservices/layerrenderer.md |
| **Mixed immersion (passthrough)** with Metal, `upperLimbVisibility`, scene-aware projection `drawable.computeProjection(normalizedDeviceCoordinatesConvention:viewIndex:)`, **trackable anchor prediction** (`frameTiming.trackableAnchorTime`) | visionOS 2 | [F] https://developer.apple.com/videos/play/wwdc2024/10092/ ; sample (visionOS 2.0+, Xcode 16+) https://developer.apple.com/documentation/compositorservices/interacting-with-virtual-content-blended-with-passthrough.md |
| **`frame.queryDrawables()`** (array of 1–2 drawables; 2nd has `target == .capture` during Reality Composer Pro high-quality capture), replaces `queryDrawable()` | visionOS 26 | [F] https://developer.apple.com/videos/play/wwdc2025/294/ ; https://developer.apple.com/documentation/compositorservices/drawing-fully-immersive-content-using-metal.md |
| **Hover effects via tracking areas** (`trackingAreasFormat`, `drawable.addTrackingArea(identifier:)`, `trackingArea.addHoverEffect(.automatic)`, `renderValue`, spatial events carry `trackingAreaIdentifier`) | visionOS 26 | [F] https://developer.apple.com/videos/play/wwdc2025/294/ ; sample (visionOS 26+) https://developer.apple.com/documentation/compositorservices/rendering_hover_effects_in_metal_immersive_apps.md |
| **Dynamic render quality** (`configuration.maxRenderQuality`, `layerRenderer.renderQuality`; requires foveation) | visionOS 26 | [F] WWDC25 294 (above) |
| **Progressive immersion** for Metal (layered layout + system portal stencil via `drawable.addRenderContext`) | visionOS 26 | [F] WWDC25 294 ; https://developer.apple.com/documentation/compositorservices/controlling-metal-rendering-immersion-level |
| Metal 4 support (`configuration.supportsMTL4`, `layerRenderer.commandQueue: MTL4CommandQueue`); Xcode template offers Metal 4 or Metal 3 | visionOS 26 | [F] https://developer.apple.com/documentation/compositorservices/layerrenderer/configuration-swift.struct.md ; WWDC25 294 |
| **macOS spatial rendering**: `RemoteImmersiveSpace` scene on macOS 26 streams Metal to Vision Pro (`.full`/`.progressive` only); ARKit `WorldTrackingProvider` on macOS via `ARKitSession(device: remoteDeviceIdentifier)` | macOS 26 / visionOS 26 | [F] WWDC25 294 ; `CompositorLayer` availability "macOS 26.0" https://developer.apple.com/documentation/compositorservices/compositorlayer.md |
| `CompositorContent` protocol (SwiftUI): `onImmersionChange`, `onWorldRecenter`, `upperLimbVisibility`, `persistentSystemOverlays`, `preferredSurroundingsEffect`, `contentCaptureProtected` | visionOS 26 | [F] https://developer.apple.com/documentation/swiftui/compositorcontent.md |
| **`LowLevelRenderer` / `LowLevelRenderContextStandalone`** (RealityKit renderer that encodes into *your* command buffer; supports stereo and rasterization rate maps, so it can feed a CompositorServices drawable; user Metal surface shaders) | **visionOS 27 only** | [F] https://developer.apple.com/documentation/realitykit/lowlevelrenderer.md ; Apple engineer reply June 2026 https://developer.apple.com/forums/thread/831767 |

**Doc discrepancy.** The general article still says the system configures a `CompositorLayer` space as fully immersive and ignores style modifiers. That statement predates visionOS 2's `.mixed` support and visionOS 26's `.progressive` support, and the WWDC24/25 sessions and samples supersede it.
- [F] https://developer.apple.com/documentation/compositorservices/drawing-fully-immersive-content-using-metal.md
- [F] WWDC24 10092 and WWDC25 294

### 1.2 Render loop, timing and frame rate
- **[F]** The frame sequence is `queryNextFrame` → `predictTiming` → `startUpdate`/`endUpdate` → `LayerRenderer.Clock().wait(until: optimalInputTime)` → `startSubmission` → `queryDrawables` → set the device anchor per drawable → `encodePresent(commandBuffer:)` → commit → `endSubmission`. Run the loop on a dedicated thread, never the main thread. Apple shows a `TaskExecutor`-based render executor. https://developer.apple.com/documentation/compositorservices/drawing-fully-immersive-content-using-metal.md
- **Frame rate:**
  - **[F]** Apple's article says to "render up to 90 frames a second". The render-pipeline article says the display refresh is "usually 90Hz on the Apple Vision Pro, but it can be higher under certain environmental conditions", and that apps should match it. Long stalls get the app terminated. https://developer.apple.com/documentation/visionos/understanding-the-visionos-render-pipeline.md
  - **[F]** The M5 Vision Pro (Oct 2025) can raise refresh to **120Hz**, mainly for passthrough motion blur and Mac Virtual Display. The previous model topped out at 100Hz. https://www.apple.com/sg/newsroom/2025/10/apple-vision-pro-upgraded-with-the-powerful-m5-chip/ (via search excerpt) ; [S] https://roadtovr.com/apple-vision-pro-m5-chip-october-22-launch/
  - **[F]** `LayerRenderer.Configuration` has **no frame-rate property**. The only pacing control is `LayerRenderer.minimumFrameRepeatCount`; a value of 1 shows each frame for two refresh cycles, which gives roughly 45 fps at 90Hz. https://developer.apple.com/documentation/compositorservices/layerrenderer/minimumframerepeatcount.md
  - **[I]** You cannot request 100 or 120Hz. The system picks the rate, so the engine must always pace from `predictTiming()` and never assume 90Hz.
- **[F]** "Query a new foveation map and pose prediction for each frame immediately before you use it to encode GPU work." https://developer.apple.com/documentation/visionos/understanding-the-visionos-render-pipeline.md

### 1.3 Foveation, layouts, vertex amplification
- **[F]** Configure inside `CompositorLayerConfiguration.makeConfiguration(capabilities:configuration:)`: `configuration.isFoveationEnabled = capabilities.supportsFoveation`, and choose `.layered` if it is in `capabilities.supportedLayouts(options: [.foveationEnabled])`, otherwise `.dedicated`. Apply the rate map with `passDescriptor.rasterizationRateMap = drawable.rasterizationRateMaps[i]`. HDR is possible via `colorFormat = .rgba16Float`. All colors are in the P3 color space. https://developer.apple.com/documentation/compositorservices/drawing-fully-immersive-content-using-metal.md
- **[F]** Layouts: layered is one texture with 2 slices, the optimal choice for single-pass stereo with foveation. Dedicated is 2 textures. Shared is 1 texture with 2 viewports and is the easiest to port but has no foveation. https://developer.apple.com/videos/play/wwdc2023/10089/
- **[F]** Other configuration knobs: `generateFlippedRasterizationRateMaps`, `defaultDepthRange`, `colorUsage`/`depthUsage`, `drawableRenderContextStencilFormat`, `drawableRenderContextRasterSampleCount`, `maxRenderQuality`, `trackingAreasFormat`/`trackingAreasUsage`, `supportsMTL4`. https://developer.apple.com/documentation/compositorservices/layerrenderer/configuration-swift.struct.md
- **[F]** Vertex amplification: check `device.supportsVertexAmplificationCount(2)`, set `pipelineDescriptor.maxVertexAmplificationCount = 2`, then call `encoder.setVertexAmplificationCount(2, viewMappings:)` with `renderTargetArrayIndexOffset` 0/1 for layered textures. In the shader, use `[[amplification_id]]`. https://developer.apple.com/documentation/metal/improving-rendering-performance-with-vertex-amplification.md
- **[F]** Dynamic render quality: higher quality improves text and UI but costs memory and power. Keep `maxRenderQuality` as low as your content allows. https://developer.apple.com/videos/play/wwdc2025/294/
- **[F]** Thin, high-contrast geometry shimmers under foveation, so thicken it. https://developer.apple.com/videos/play/wwdc2024/10104/ **[I]** This matters directly for thin Tilt Brush strokes such as the Wire and Hypercolor edges.
- **Post-processing and bloom under foveation:**
  - **[F]** Metal's VRR model renders into a smaller "physical" image that you later stretch to a full-rate image. https://developer.apple.com/documentation/metal/rendering-at-different-rasterization-rates.md
  - **[I]** On visionOS the compositor consumes the rate-mapped textures directly. A screen-space bloom therefore has to work in physical space with rate-map-aware sampling. The alternative is to render the scene to your own intermediate targets and composite into the drawable.
  - **[S]** Unity hit exactly this bug: bloom was not applied with foveation on. https://issuetracker.unity3d.com/issues/avp-bloom-is-not-applied-when-foveated-rendering-is-enabled-on-visionos

### 1.4 Compositing rules that constrain brush shaders (mixed immersion)
- **[F]** WWDC24 10092 (https://developer.apple.com/videos/play/wwdc2024/10092/):
  - "The color pipeline on visionOS uses the pre-multiplied alpha color convention."
  - "Renderer content for a given pixel will show up on a display, if it has an alpha channel larger than 0 and a valid perspective depth value." Pass zero depth for zero-alpha pixels.
  - Depth is **reverse-Z**, cleared to 0.
  - Mixed immersion clears color to all zeros; full immersion clears to (0,0,0,1).
  - The projection-view matrix is `projection * inverse(originFromDevice * deviceFromView)`.
  - Mixed immersion requires `computeProjection(...)` because it is scene-aware.
- **[I] Consequences for Tilt Brush brushes:**
  1. Additive brushes (Light, Fire, Neon Pulse, Hypercolor, Stars and others) work as-is in **full immersion**, because the opaque environment gives every pixel alpha 1.
  2. In **mixed immersion**, any pixel covered only by additive strokes must carry alpha > 0 and a depth value. One option is to accumulate additive color into an HDR buffer and resolve to the drawable with alpha derived from luminance and depth from the nearest stroke. Without this, glow brushes disappear over passthrough.
  3. Transparent and additive strokes typically don't write depth. You still have to supply a plausible depth for reprojection (the system adjusts frames using depth) to avoid parallax swim.
- **[F]** The system reprojects frames using the device anchor you set on the drawable. Omitting `cp_drawable_set_device_anchor` disables the adjustment. https://developer.apple.com/documentation/compositorservices/drawing-fully-immersive-content-using-metal.md

### 1.5 Input inside a Metal immersive space
- **[F]** `layerRenderer.onSpatialEvent = { SpatialEventCollection in … }`
  - It is delivered on the **main thread**, so you must synchronize with the render thread.
  - Events carry phase, selection ray and manipulator pose.
  - The alternative is raw ARKit hand tracking.
  - Sources: https://developer.apple.com/documentation/compositorservices/drawing-fully-immersive-content-using-metal.md ; https://developer.apple.com/videos/play/wwdc2023/10089/
- **[F]** Hover effects in Metal (visionOS 26) are privacy-preserving. The app writes a per-draw tracking-area render value to color attachment 1 (`uint16_t [[color(1)]]`), and the system does gaze hit-testing and draws the highlight out of process.
  - Limits: `r8Uint` gives up to 255 areas per frame, and a 16-bit format gives up to 65,534.
  - With MSAA you need a custom tile resolve, because integer buffers can't be averaged.
  - A tap arrives as a spatial event with `trackingAreaIdentifier`.
  - Sources: https://developer.apple.com/documentation/compositorservices/rendering_hover_effects_in_metal_immersive_apps.md ; https://developer.apple.com/videos/play/wwdc2025/294/
- **[F] Known issues** from the visionOS 26 release notes (https://developer.apple.com/documentation/visionos-release-notes/visionos-26-release-notes.md):
  - Hover effects might not work on tracking areas with the **shared** layout (155811050).
  - Partially-occluded objects are harder to target than RealityKit colliders (149224443).
  - The simulator now supports tracking areas (fixed, 152101959).
- **[S]** One unanswered forum report (Jan 2026) says the PS VR2 trigger does not fire the hover-effect spatial event in Apple's Metal sample, whereas a hand pinch does. https://developer.apple.com/forums/thread/811727

### 1.6 Coexistence with SwiftUI windows and RealityKit
- **[F] SwiftUI windows: yes, as separate windows.** An Apple engineer (Oct 2024) said: "You *can* use SwiftUI and Compositor Services in the same application as long as your SwiftUI content is in a separate window". Attachments cannot place SwiftUI inside a Compositor scene. https://developer.apple.com/forums/thread/766237
  - Apple's own hover sample declares a `WindowGroup` plus an `ImmersiveSpace` with a `CompositorLayer`. https://developer.apple.com/documentation/compositorservices/rendering_hover_effects_in_metal_immersive_apps.md
- **[F] RealityKit in the same immersive space: no.** "RealityKit content is not compatible with Compositor Services in the same immersive scene." https://developer.apple.com/forums/thread/766237
  - A `CompositorLayer` and a `RealityView` cannot be combined in one `ImmersiveSpace`. The suggested workaround is `ImageRenderer` to rasterize SwiftUI into textures, with your own gestures (Apple engineer, June 2024). https://developer.apple.com/forums/thread/757664
- **[S] Volumes alongside: probably yes.** A developer states they can show a RealityKit volume simultaneously with Metal immersive content. Apple did not contradict this, but it is not confirmed by Apple. https://developer.apple.com/forums/thread/757664
- **[F] Spatial Personas are not available** while displaying content with Compositor Services (Apple engineer, Sept 2025). https://developer.apple.com/forums/thread/791591
  - **[I]** Co-located users see each other through passthrough anyway. Remote collaborators would need a non-Metal or RealityKit mode.
- **[I] Architecture implication:**
  - The palette, brush picker and file browser can be SwiftUI windows, or ornaments on them, while painting happens in the Metal space.
  - Anything that must sit *on the controller in 3D* (Tilt Brush's wand panels) has to be drawn by the engine itself: rasterize SwiftUI via `ImageRenderer`, or use custom Metal UI with tracking-area hover.
  - visionOS 27 `LowLevelRenderer` could later let RealityKit materials render into the Metal pass.

### 1.7 Pose prediction for the frame's presentation time
- **[F]** Device pose: `worldTracking.queryDeviceAnchor(atTimestamp: presentationTime)` with `presentationTime = drawable.frameTiming.presentationTime`, converted via `LayerRenderer.Clock.Instant.epoch.duration(to:).timeInterval`. https://developer.apple.com/videos/play/wwdc2024/10092/
- **[F]** Hands: `handTracking.handAnchors(at: trackableAnchorTime)`, where `trackableAnchorTime` is new in visionOS 2. "Because this is a low-latency prediction, it may come at the expense of some accuracy." Use `anchorUpdates` for smoother but later data. https://developer.apple.com/videos/play/wwdc2024/10100/ ; API: https://developer.apple.com/documentation/arkit/handtrackingprovider.md
- **[F]** Accessories: `AccessoryTrackingProvider.predictAnchor(for: AccessoryAnchor, at: TimeInterval) -> AccessoryAnchor?`. `latestAnchors` returns "the latest accessory anchors updated with the most recent inertial data". https://developer.apple.com/documentation/arkit/accessorytrackingprovider.md
  - **[I]** Inside the CompositorServices loop, take `latestAnchors` and call `predictAnchor(for:at:)` at `trackableAnchorTime` (or `presentationTime` for the brush tip, then validate on device). Use the unpredicted stream for stroke *geometry* to avoid overshoot. WWDC25 notes that predicted mode can overshoot on jerky motion. https://developer.apple.com/videos/play/wwdc2025/289/
- **[F] visionOS 26 release-note fixes** (https://developer.apple.com/documentation/visionos-release-notes/visionos-26-release-notes.md):
  - `handAnchors(at:)` was inaccurate for timestamps too far in the past or future (153125027).
  - Hand-joint `isTracked` now returns false more readily, though a plausible transform is still given (152100522).
  - **Hand tracking is intended to stop for the hand holding a controller** (151882645).

### 1.8 Simulator support (for the test plan)
- **[F]** CompositorServices renders in the visionOS simulator, with two limits stated by Apple: "in the xrOS simulator, foveation is not available", and "In some devices like the simulator, where the Compositor only renders one view, layered won't be available." https://developer.apple.com/videos/play/wwdc2023/10089/
  - Apple says to validate options with `capabilities` because "Configuration options that are available on a device might not be available in Simulator". https://developer.apple.com/documentation/compositorservices/drawing-fully-immersive-content-using-metal.md
- **[F]** visionOS 26 fixed simulator rendering of the Progressive style (151925874) and of hover effects and tracking areas (152101959). https://developer.apple.com/documentation/visionos-release-notes/visionos-26-release-notes.md
- **[F]** **Hand tracking is not available in the simulator.** Apple's drawing sample says "drawing features aren't available in the visionOS simulator" because it uses ARKit hand tracking. https://developer.apple.com/documentation/realitykit/creating-a-spatial-drawing-app-with-realitykit.md
- **[F]** **Accessory tracking is not available in the simulator.** "Simulator doesn't support accessory tracking." https://developer.apple.com/documentation/arkit/tracking-accessories-in-volumetric-windows.md
- **[S]** `WorldTrackingProvider.isSupported` is true in the simulator, while hand, plane, image and scene reconstruction are false. This is from an older forum report. https://developer.apple.com/forums/thread/740577 ; https://developer.apple.com/forums/thread/736102
- **[I] Test-plan implications:**
  - The simulator can cover the render loop, shaders (single view, unfoveated), `onSpatialEvent` pinch input (simulated with the Mac pointer) and hover tracking areas.
  - Everything involving hands, Muse, PS VR2, stereo or layered layout, foveation and performance needs a device.
  - Plan an input abstraction with a **recorded and replayed input source**, so stroke-generation code can be tested headless or in the simulator.

### 1.9 macOS-rendered immersive spaces
- **[F]** `RemoteImmersiveSpace` (macOS 26) streams a Mac's Metal rendering to Vision Pro. It supports full and progressive styles, keyboard, mouse and gamepad input, and pinch via `onSpatialEvent`. ARKit world tracking runs on macOS against the remote device. https://developer.apple.com/videos/play/wwdc2025/294/
- **[F] Known issues:**
  - Visual artifacts at high depth disparity.
  - Progressive style crashes on macOS (use Full).
  - Stalls in Travel Mode.
  - Source: https://developer.apple.com/documentation/visionos-release-notes/visionos-26-release-notes.md
- **[I]** This could be a useful developer or preview mode if the engine is cross-compiled for macOS. It is not needed for v1. It requires an Apple silicon Mac on macOS 26.

---

## 2. RealityKit on visionOS 26 (for windows and volumes, the gallery viewer, or a fallback renderer)

### 2.1 LowLevelMesh
- **[F] Availability:** visionOS 2.0+ (iOS 18, macOS 15, tvOS 26). The class is `@MainActor`. You update data "using Swift for CPU processing, or Metal Compute Shaders for GPU processing". `MeshResource(from:)` keeps a reference and reflects changes at render time. https://developer.apple.com/documentation/realitykit/lowlevelmesh.md
- **[F] CPU API:** `withUnsafeMutableBytes(bufferIndex:)`, `withUnsafeMutableIndices`, `replaceUnsafeMutableBytes`, `replaceUnsafeMutableIndices`. **GPU API:** `replace(bufferIndex:using: MTLCommandBuffer) -> MTLBuffer`, `replaceIndices(using:)`, `read(bufferIndex:using:)`. RealityKit uses the new data when the command buffer completes. Same URL.
- **[F] Limits and patterns** from WWDC24 10104 (https://developer.apple.com/videos/play/wwdc2024/10104/):
  - Up to **4 vertex buffers**.
  - Up to **8 UV channels**.
  - Any `MTLVertexFormat` (including half and packed) and any Metal primitive topology.
  - `parts` carry index ranges, a `materialIndex` and **bounds**, which you must maintain for culling.
  - Capacity (`vertexCapacity`/`indexCapacity`) is fixed at creation.
  - Apple's drawing app uses an **interleaved layout so appends never move existing data**, and a **compute-shader particle (sparkle) brush updated every frame**.
- **[I]** Growing strokes need a chunked allocator, such as fixed-capacity meshes per N strokes, because a `LowLevelMesh` cannot grow in place.
- **[F]** `MeshInstancesComponent` (visionOS 26) draws one mesh many times per entity via `LowLevelInstanceData`. Per-instance custom data through `LowLevelBuffer` to `CustomMaterial` is stated only for iOS, iPadOS, macOS and tvOS. https://developer.apple.com/videos/play/wwdc2025/287/

### 2.2 LowLevelTexture
- **[F]** visionOS 2.0+. You write it via `replace(using: MTLCommandBuffer) -> MTLTexture` from a compute kernel, and it is applied when the command buffer completes. Compressed formats are supported. https://developer.apple.com/documentation/realitykit/lowleveltexture.md
- **[F] visionOS 27 adds `LowLevelDeviceResource`** for app-owned textures. On visionOS these must come from `MTLSharedTextureHandle` or `IOSurface`, because the renderer runs out of process. https://developer.apple.com/documentation/realitykit/lowleveldeviceresource.md

### 2.3 Materials and shading
- **[F] `CustomMaterial` (Metal surface shaders and geometry modifiers) is NOT available on visionOS.** Its availability lists only iOS, iPadOS, Mac Catalyst, macOS and tvOS. https://developer.apple.com/documentation/realitykit/custommaterial.md
  - **[F]** `ShaderGraphMaterial` (Reality Composer Pro or MaterialX) is the custom-shading route on visionOS (visionOS 1.0+). https://developer.apple.com/documentation/realitykit/shadergraphmaterial.md
- **[F] Custom vertex attributes from LowLevelMesh are readable in Shader Graph.** All attributes (color, position, normal, tangent, bitangent, uv0–uv7) are accessible via the `Geometric Property` node (Apple engineer, July 2024). https://developer.apple.com/forums/thread/759449
  - Apple's drawing app passes `curveDistance` in **UV1** and material properties in **UV3**. https://developer.apple.com/videos/play/wwdc2024/10104/
- **[F] Geometry modifier node:**
  - Inputs: `Model Position Offset`, `Color`, `Normal`, `Bitangent`, `Uv0`–`Uv7`, plus user attributes (Half4 ×4, Half2 ×2).
  - Connect it to the material's `Custom Geometry Modifier` output.
  - Available since visionOS 1.0.
  - https://developer.apple.com/documentation/shadergraph/realitykit/geometry-modifier-(realitykit).md
- **[F] Time:** the Shader Graph `Time (float)` node outputs the current time in seconds (visionOS 1.0+). https://developer.apple.com/documentation/shadergraph/application/time-(float).md (via search excerpt)
- **[F] Per-frame uniforms:** `setParameter(name:value:)` and `setParameter(handle:value:)` with `parameterHandle(name:)`. https://developer.apple.com/documentation/realitykit/shadergraphmaterial.md
  - Apple's guidance is to reuse one material and animate parameters via `MaterialParameters`/`ParameterSet` rather than generating new materials. https://developer.apple.com/documentation/visionos/reducing-the-rendering-cost-of-realitykit-content-on-visionos.md
  - **[S]** An Apple engineer said parameter animation via EntityAction isn't supported and suggested ECS systems instead. https://developer.apple.com/forums/thread/773726 (search excerpt)
- **[F] Blend modes:** `MaterialParameterTypes.BlendMode` has only `.add` ("adding the material's color to the background color, ignoring alpha") and `.alpha` (visionOS 2.0+). https://developer.apple.com/documentation/realitykit/materialparametertypes/blendmode.md
  - Usage: `var d = UnlitMaterial.Program.Descriptor(); d.blendMode = .add; UnlitMaterial(program: await UnlitMaterial.Program(descriptor: d))`. https://developer.apple.com/videos/play/wwdc2024/10104/
  - For Shader Graph additive, set Opacity 0 and "Has Premultiplied Alpha" true on `UnlitSurface` (Apple engineer, Aug 2024). https://developer.apple.com/forums/thread/761241
- **[F]** `OpacityComponent` (visionOS 1.0+) multiplies opacity down the entity hierarchy. https://developer.apple.com/documentation/realitykit/opacitycomponent.md
  - Transparent unlit materials must now set `blending` explicitly. This was an intentional visionOS 2-era change. [S] https://developer.apple.com/forums/thread/764018 (search excerpt)
- **[F] No post-processing or bloom on visionOS.**
  - `RealityView` `customPostProcessing` / `PostProcessEffect` are "supported on iOS, iPadOS, macOS, and tvOS". https://developer.apple.com/videos/play/wwdc2025/287/
  - The `PostProcessEffect` docs list iOS, iPadOS, Mac Catalyst, macOS and tvOS 26 only, with no visionOS, as of the 2026 docs. https://developer.apple.com/documentation/realitykit/postprocesseffect.md
  - The visionOS 27 sessions list no post-process hook. https://developer.apple.com/videos/play/wwdc2026/287/
  - **[I]** "Bloom" in RealityKit must be faked with additive halo geometry or billboards.

### 2.4 Performance guidance for big dynamic meshes
- **[F]** Apple's numeric guidance: "use less than 250 draw calls in the Shared Space (or 500 in a Full Space); 250k vertices and 250k triangles in the Shared Space (or 500k in a Full Space)". https://developer.apple.com/documentation/visionos/reducing-the-rendering-cost-of-realitykit-content-on-visionos.md
  - Combine mesh parts that share a material, but not parts that are far apart, because a partially visible part renders entirely.
  - Minimize per-frame entity creation and destruction.
  - PBR is expensive for large or transparent content; prefer unlit.
  - Profile with RealityKit Trace.
- **[S]** Apple engineer, paraphrased in a search excerpt: these numbers are not hard limits, and games often exceed them. https://developer.apple.com/forums/thread/788063
- **[I]** A Tilt Brush sketch routinely reaches millions of vertices. In RealityKit that would require aggressive batching per brush/material and LOD. CompositorServices avoids the render-server CPU cost: "Metal apps in a Full Space … bypass the render server". https://developer.apple.com/documentation/visionos/understanding-the-visionos-render-pipeline.md

---

## 3. Input

### 3.1 Hand tracking
- **[F]** In visionOS 2, `HandTrackingProvider` delivers "at display rate", and `handAnchors(at:)` adds prediction. RealityKit hand `AnchorEntity` offers `continuous` vs `predicted` tracking modes. https://developer.apple.com/videos/play/wwdc2024/10100/
- **[F]** visionOS 26: hand tracking is "up to three times faster" with no code changes. https://developer.apple.com/videos/play/wwdc2025/317/
- **[S]** Hand tracking was 30Hz at launch. visionOS 2 allowed opting into up to 90Hz, and in visionOS 26 "the underlying hand tracking algorithm actually samples the sensors at 90Hz". https://www.uploadvr.com/visionos-26-out-now-apple-vision-pro/
- **[F] RealityKit hand anchors (visionOS 2):**
  - `SpatialTrackingSession` with `.hand` authorizes reading `AnchorEntity.transform`.
  - Without authorization, entities still render anchored, but the transform does not update.
  - The session must be retained.
  - Source: https://developer.apple.com/videos/play/wwdc2024/10104/
- **[S]** Hand tracking is supported only while an immersive space is open. https://developer.apple.com/forums/thread/733625 (search excerpt)

### 3.2 Tracked spatial accessories (visionOS 26)
- **Frameworks [F]** (https://developer.apple.com/videos/play/wwdc2025/289/):
  - **Discovery and buttons: GameController.** Use `GCController` with `productCategory == GCProductCategorySpatialController` (PS VR2 Sense), or `GCStylus` with `GCProductCategorySpatialStylus` (Muse). Notifications are `GCControllerDidConnect`, `GCStylusDidConnect` and the matching disconnect notifications.
  - **Pose: ARKit.** Use `Accessory` built from the `GCDevice`, `AccessoryTrackingProvider(accessories:)` and `AccessoryAnchor`. **Or RealityKit:** use `AnchoringComponent.AccessoryAnchoringSource(device:)`, `source.locationName(named: "aim")`, and `AnchorEntity(.accessory(from:location:), trackingMode: .predicted)` plus `SpatialTrackingSession(tracking: [.accessory])`. `ARKitAnchorComponent` exposes the underlying `AccessoryAnchor`.
- **[F] `AccessoryAnchor` data:**
  - `originFromAnchorTransform`, `velocity` (m/s), `angularVelocity` (rad/s).
  - `heldChirality`.
  - `isTracked` and `trackingState`.
  - `coordinateSpace(for: LocationName, correction:)`.
  - Availability is visionOS 26.0+.
  - https://developer.apple.com/documentation/arkit/accessoryanchor.md
  - ARKit "supports high-frequency tracking of an accessory's position and orientation". https://developer.apple.com/documentation/arkit/tracking-accessories-in-volumetric-windows.md
- **[F] Anchor locations:** PS VR2 Sense has `aim`, `grip` and `grip surface`. Muse has `aim` only. https://developer.apple.com/videos/play/wwdc2025/289/
  - A release note says that for `GCStylus` the aim point uses the string **"tip"** in place of "aim" (listed under Resolved Issues, 152335557). Test both. https://developer.apple.com/documentation/visionos-release-notes/visionos-26-release-notes.md
- **[F] Muse input and haptics** (https://developer.apple.com/documentation/gamecontroller/gcstylus.md, visionOS 26.0+):
  - A spatial stylus has a pressure-sensitive tip and two buttons.
  - Primary button (`GCInputStylusPrimaryButton`, front, "frequently used to grab").
  - Secondary button (`GCInputStylusSecondaryButton`, middle, "can measure pressure/force levels … intended for in-air drawing").
  - Tip (`GCInputStylusTip`).
  - Read them via `stylus.input` (`GCDevicePhysicalInput`) with `inputStateQueueDepth` and `nextInputState()`, using `buttons[.stylusTip]?.pressedInput.value` (normalized analog) and `.isPressed`.
  - Haptics: `stylus.haptics?.createEngine(withLocality: .default)` returns a `CHHapticEngine` with a single locality.
- **[F] PS VR2 Sense:**
  - 6DoF, capacitive finger touch, vibration, buttons, stick and trigger. https://www.apple.com/newsroom/2025/06/visionos-26-introduces-powerful-new-spatial-experiences-for-apple-vision-pro/
  - **[S]** "precision haptics … are not supported … nor are their unique resistive triggers". https://www.uploadvr.com/visionos-26-out-now-apple-vision-pro/
- **[F] Setup:**
  - Info.plist needs `NSAccessoryTrackingUsageDescription` and `GCSupportedGameControllers` with type `SpatialGamepad`.
  - Enable the "Spatial Gamepad" capability.
  - Check `AccessoryTrackingProvider.isSupported`.
  - Authorization arrives via `ARKitSession` events (`.accessoryTracking`).
  - Only the focused, authorized app gets tracking.
  - It works in both the Shared Space and a Full Space.
  - Sources: https://developer.apple.com/documentation/arkit/tracking-accessories-in-volumetric-windows.md ; https://developer.apple.com/videos/play/wwdc2025/289/
- **[F] Known issues** (https://developer.apple.com/documentation/visionos-release-notes/visionos-26-release-notes.md):
  - Accessory anchor *removal* isn't signalled on disconnect (155822320); use the GC disconnect notifications instead.
  - Not supported in Travel Mode.
  - **[S]** A developer (fall 2026) reports Muse connecting as a `GCStylus` but `.accessory` tracking always reported unavailable. An Apple engineer replied with a reference snippet; the thread was unresolved. https://developer.apple.com/forums/thread/847223
- **[F] Availability and price:**
  - Muse: $129.95, shipping from 2025-10-22. [S] https://www.businesswire.com/news/home/20251014668616/en/Logitech-Muse-the-Digital-Pencil-for-Apple-Vision-Pro-Launches-October-22nd
  - PS VR2 Sense pair with charging station: $250 at Apple from 2025-11-11. [S] https://roadtovr.com/apple-reveals-pricing-release-date-for-logitech-stylus-psvr-2-controllers-for-vision-pro/
- **[F] visionOS 27** adds third-party "spatial accessories" (IR LEDs plus IMU, tracked at up to 90 Hz) with DFRobot and MikroE reference hardware. https://developer.apple.com/videos/play/wwdc2026/287/ ; https://developer.apple.com/wwdc25/guides/visionos/ (this URL served the visionOS 27 guide when fetched)

---

## 4. Persistence and sharing
- **[F] `WorldAnchor`** (visionOS 1+): "ARKit persists world anchor UUIDs and transforms across multiple runs of your app." https://developer.apple.com/documentation/arkit/worldanchor.md
  - Anchors can become "not tracked" during orientation-only tracking and recover afterwards. https://developer.apple.com/videos/play/wwdc2024/10100/
- **[F] Shared world anchors** (visionOS 26) (https://developer.apple.com/videos/play/wwdc2025/318/):
  - Created with `WorldAnchor(originFromAnchorTransform:sharedWithNearbyParticipants: true)`.
  - Check `WorldTrackingProvider.worldAnchorSharingAvailability` first.
  - They arrive on peers via `anchorUpdates` with the **same ID on every device**.
  - They exist only during an active SharePlay session with *nearby* participants and **do not persist**.
  - They can also be used with custom networking in business apps.
- **[F] Nearby SharePlay** (visionOS 26) (same session):
  - Any SharePlay app works with nearby people.
  - Use `systemCoordinator.configuration.supportsGroupImmersiveSpace = true` and `Participant.isNearbyWithLocalParticipant`.
  - Remote FaceTime participants appear as spatial Personas.
  - Immersive apps trigger the share menu via `activate()`.
- **[F]** Spatial Personas are out of beta in visionOS 26. https://developer.apple.com/videos/play/wwdc2025/317/
  - They are **not available with Compositor Services** (see 1.6).
- **[F] `SharedCoordinateSpaceProvider`** (ARKit, visionOS 26) establishes a shared coordinate space. Using it outside FaceTime requires the entitlement `com.apple.developer.arkit.shared-coordinate-space.allow`, an enterprise API. https://developer.apple.com/documentation/arkit/sharedcoordinatespaceprovider.md
- **[F]** visionOS 26 window and scene persistence ("reappearing in the same place even after restart"). https://developer.apple.com/videos/play/wwdc2025/317/
- **[I]** Co-located multi-user painting can work as follows:
  - SharePlay `GroupSession` plus `GroupSessionMessenger` for stroke deltas.
  - One shared `WorldAnchor` as the canvas origin.
  - Each device renders with CompositorServices.
  - **[I, unverified]** Whether `supportsGroupImmersiveSpace` works with a `CompositorLayer` space is not documented. Prototype it early.

---

## 5. Export (USDZ, Quick Look)
- **[F] `Entity.write(to:)`** (visionOS 2+) writes a **`.reality`** file, not USDZ. https://developer.apple.com/documentation/realitykit/entity/write(to:).md
  - An Apple engineer (Apr 2025) said "there's no supported way to create a usd file with the APIs currently available". https://developer.apple.com/forums/thread/780797
  - **[S]** One report says `write(to:)` failed on visionOS 26 beta 1–2. https://developer.apple.com/forums/thread/757590 (search excerpt)
- **[F] ModelIO** `MDLAsset.export(to:)` (visionOS 1+) infers the format from the extension. Use `canExportFileExtension(_:)` to test. https://developer.apple.com/documentation/modelio/mdlasset/export(to:).md
  - **[I, unverified]** I found no source confirming that `usdz` export returns true on visionOS. Test `MDLAsset.canExportFileExtension("usdz")`, `"usdc"` and `"usda"` on device.
- **[F] SceneKit** `SCNScene.write(to:…)` is available on visionOS 1.0–26.0 and is deprecated. Its docs mention only `.scn` and macOS-only `.dae`. https://developer.apple.com/documentation/scenekit/scnscene/write(to:options:delegate:progresshandler:).md
- **[F] visionOS 27 adds USDKit** (`USDStage`, `USDPrim`, `USDLayer`, `stage.exportPackage(to:options:)` producing USDZ with optional mesh and texture compression, plus `USDStageComponent` for RealityKit). It is **27.0+ only**. https://developer.apple.com/documentation/usdkit.md ; https://developer.apple.com/videos/play/wwdc2026/285/
  - Apple also publishes **SwiftUsd** (OpenUSD for Swift, Apache-2.0, via SPM with C++ interop). Its README does not state platform support. https://github.com/apple/SwiftUsd
- **[F] USDZ format:** an uncompressed zip, each file 64-byte aligned, with the first file being a USD layer. Allowed: usda/usdc/usd, png/jpeg/exr/avif, m4a/mp3/wav. https://openusd.org/release/spec_usdz.html
  - **[I]** For visionOS 26, the lowest-risk path is to write **USDA text yourself** (meshes with displayColor or primvars, UsdPreviewSurface or unlit materials) and package it with a tiny zip writer that honours 64-byte alignment. Move to USDKit when the deployment target reaches 27. glTF export (Tilt Brush already has an exporter) is a sensible parallel path for Icosa.
- **[F] Quick Look:** `PreviewApplication.open(urls:selectedURL:)` (visionOS 2+) launches system Quick Look from the app. https://developer.apple.com/documentation/quicklook/previewapplication.md
  - visionOS 26 Quick Look supports manipulation, persistence and SharePlay hand-off of 3D models. https://developer.apple.com/videos/play/wwdc2025/317/

---

## 6. Audio (audio-reactive brushes)
- **[F]** `AVAudioNode.installTap(onBus:bufferSize:format:block:)` is available on visionOS 1.0+. The example taps `engine.inputNode` (the microphone). https://developer.apple.com/documentation/avfaudio/avaudionode/installtap(onbus:buffersize:format:block:).md
  - **[I]** Tapping `mainMixerNode` gives FFT of the **app's own** playback, for example music files the user imports. Mic taps need `NSMicrophoneUsageDescription`.
- **[F]** ReplayKit on visionOS exposes `RPSampleBufferType.audioApp` ("audio that originates from the app") and `.audioMic` only. https://developer.apple.com/documentation/replaykit/rpsamplebuffertype.md
  - **[S]** Broadcast-extension audio on Vision Pro reports `getMXSessionProperty unsupported` errors. https://developer.apple.com/forums/thread/750473 (search excerpt)
  - System-audio taps (Core Audio taps, ScreenCaptureKit) are macOS APIs. https://developer.apple.com/forums/thread/832345 (search excerpt)
- **[S]** Tilt Brush and Open Brush audio reactivity used **CSCore** (WASAPI loopback, Windows). https://docs.openbrush.app/user-guide/open-brush-unity-sdk
- **Conclusion [I]:** Capturing other apps' audio (Music, Spotify) is **not possible** on visionOS through any API found, consistent with sandboxing; I found no Apple statement saying so explicitly. Viable sources:
  - (a) audio the app plays itself, via `AVAudioEngine` or `AVAudioPlayerNode` with a mixer tap;
  - (b) the microphone, which picks up room audio including the headset speakers.

  Note that MusicKit / `ApplicationMusicPlayer` do not expose PCM buffers. That is an [I] from general knowledge and should be verified.

---

## 7. Toolchain

| Xcode | macOS required | visionOS SDK | Source |
|---|---|---|---|
| 15.2 (user's current) | Ventura 13.5 – Sonoma 14.x | visionOS 1 | [F] https://developer.apple.com/support/xcode/ |
| 16.0 / 16.1 / 16.2 | Sonoma **14.5** – Sequoia 15.x | visionOS 2 / 2.1 / 2.2 | same |
| 16.3 / 16.4 | Sequoia 15.2 / 15.3+ | visionOS 2.4 / 2.5 | same |
| 26.0 – 26.3 | Sequoia **15.6** – Tahoe 26.x | visionOS 26 – 26.2 | same |
| 26.4.1 – 26.6 | Tahoe **26.2**+ | visionOS 26.4 – 26.5 | same |
| 27 | Tahoe **26.6**+ | visionOS 27 | same |

- **[F]** "Developing for visionOS requires a Mac with Apple silicon." https://developer.apple.com/support/xcode/
- **[F]** Since 2026-04-28, App Store Connect uploads must be built with Xcode 26+ using the visionOS 26 SDK. https://developer.apple.com/news/upcoming-requirements/
- **[F] User's machine:** `MacBookPro14,3`, Intel Core i7-7700HQ, macOS 13.7 (22H123), Xcode 15.2 (checked locally with `sysctl` and `sw_vers` on 2026-10-09). The 2017 MacBook Pro's last macOS is Ventura; Sonoma starts at 2018 MacBook Pros. https://support.apple.com/en-hk/105113 ; [S] https://everymac.com/mac-answers/macos-14-sonoma-faq/macos-sonoma-macos-14-compatbility-list-system-requirements.html
  - Tahoe's only Intel MacBook Pros are the 16-inch 2019 and the 13-inch 2020 (four ports). [S] https://www.macrumors.com/2025/06/13/will-my-mac-run-macos-tahoe/
  - macOS 27 drops Intel entirely. [S] https://9to5mac.com/2026/05/18/macos-27-will-drop-support-for-these-four-mac-models/
- **What the user needs [I, from the facts above]:**
  - **An Apple silicon Mac.** With the visionOS 26 target and current Xcode 26.6 on macOS Tahoe 26.2+, prefer the latest macOS 26.x so Xcode 27 (macOS 26.6+) also works.
  - The minimum combination that can still upload to the App Store is Xcode 26.0–26.3 on macOS Sequoia 15.6+. Xcode 16 (visionOS 2 SDK) is no longer accepted for uploads.
  - For Metal and CompositorServices debugging with an 8K stereo pipeline, an M-series machine with 16 GB or more is a sensible floor [I]. M4 or M5 Pro machines with 24–36 GB are recommended if they also run Instruments and the simulator.
  - A Vision Pro device is mandatory for hands, accessories, foveation and performance testing (see 1.8).

---

## 8. Prior art

### 8.1 Open Brush (Icosa Foundation)
- **[F] Repository state** (checked via GitHub API, 2026-10-09):
  - `icosa-foundation/open-brush`, Apache-2.0, about 1,135 stars, not archived, pushed 2026-10-09.
  - Latest stable release **2.32.0 (2026-09-01)**; pre-releases 2.32.25–2.32.29 published 2026-09-24/26.
  - `ProjectSettings/ProjectVersion.txt` says **Unity 6000.6.0f1**. `Packages/manifest.json` includes `com.unity.render-pipelines.universal` 17.6.0, OpenXR 1.18, Android XR OpenXR and Zapbox. `GraphicsSettings` has a custom (URP) pipeline asset.
  - The Unity 6/URP integration merged in Sept 2026 (PR #1069 "Unity 6 Kitchen Sink", merged 2026-09-07). PR #1169 "Build and publish non-XR Apple viewer apps" merged 2026-09-22 and adds macOS App Store viewer builds.
  - https://github.com/icosa-foundation/open-brush ; https://github.com/icosa-foundation/open-brush/pull/1069 ; https://github.com/icosa-foundation/open-brush/pull/1169
  - The README still mentions Unity 2022.3.34f1, so it is stale.
- **[F] Platforms:** Quest, PC VR (Steam/Rift/Viveport/OpenXR), Pico, itch.io (README). **iOS via Zapbox** (an iPhone in a headset) has been on the App Store since April 2024. https://apps.apple.com/us/app/open-brush-for-zapbox/id6449972076 ; [S] https://mixed-news.com/en/zapbox-iphone-ar-headset-now-works-with-openbrush/
  - 2.10 (May 2025) added multiplayer and Logitech MX Ink support. [S] https://www.cgchannel.com/2025/05/open-brush-2-10-adds-multiplayer-vr-painting/
- **[F] visionOS:**
  - **No visionOS port, branch, or issue exists.** GitHub issue searches for "visionos" and "vision pro" return 0. The only code hits are Unity ProjectSettings and OpenXR settings files. Branches include only `attic/ios-*` and `attic/macos-26-test`.
  - The project tweeted interest in June 2023. https://twitter.com/openbrushapp/status/1665826011647180800
- **[F] Icosa Gallery API** (OpenAPI 3.1 at https://api.icosa.gallery/v1/openapi.json, server `https://api.icosa.gallery`):
  - Public `GET /v1/assets` with filters including `format` (`TILT`, `GLTF2`, `OBJ`, `FBX`, `VOX`, `BLOCKS`…), `license` (CC-BY variants, CC0, `REMIXABLE`), `category`, `curated`, `keywords`, `orderBy`, `triangleCountMax`, `authorName` and paging.
  - `GET /v1/assets/{asset}` returns `formats[]` with a `root` resource, `resources[]` and `zip_archive_url`.
  - Auth is a JWT bearer obtained via **device-code login** (`POST /v1/login/device_login?device_code=`).
  - Upload is `POST /v1/users/me/assets` (multipart `files[]`, `remixIds`, `triangleCount`). Collections and likes are also available.
  - **[I]** This is directly usable from Swift for browsing and downloading `.tilt` files and for publishing, using a device code entered on icosa.gallery from a SwiftUI window.

### 8.2 Unity on visionOS as an alternative path (porting Open Brush)
- **[F] Modes:**
  - **Windowed** works with any license.
  - **Mixed Reality** (PolySpatial, RealityKit) and **Fully Immersive / Metal (CompositorServices)** are "only available to Unity Pro, Unity Enterprise, and Unity Industry users".
  - Sources: https://docs.unity3d.com/6000.5/Documentation/Manual/visionOS.html ; https://github.com/needle-mirror/com.unity.polyspatial.visionos
- **[F] Pro pricing:** "$210.00 per month" or "from $2,310.00 /yr"; "Build and publish for … Apple Vision Pro" is listed under Pro. https://unity.com/products
- **[F] Metal mode details:**
  - URP is recommended (foveation is URP-only).
  - Passthrough needs Mixed immersion plus camera alpha 0, and "You will need to **disable HDR** on your Universal Render Pipeline Asset to get pass-through to work."
  - Depth must be non-zero per pixel.
  - Source: https://docs.unity3d.com/Packages/com.unity.polyspatial.visionos@2.3/manual/MetalApps.html
  - Progressive immersion is unsupported in Unity Metal mode. [S, search excerpt] https://docs.unity3d.com/Packages/com.unity.polyspatial.visionos@2.1/manual/MetalApps.html
  - Release notes list crashes on AR session reset and background issues. [S] https://discussions.unity.com/t/visionos-release-notes-1-3-13-and-2-4-3/1688296
  - User reports describe 90 Hz dropping to 45 Hz on Unity 6.2 URP. [S] https://discussions.unity.com/t/unstable-fps-70-45-hz-stabilizes-at-45-hz-in-unity-6-2-with-visionos-metal-compositor-services/1685744
  - Bloom with foveation was broken until the 6000.0.42f1 / 6000.1.0b10 fixes. [S] https://issuetracker.unity3d.com/issues/avp-bloom-is-not-applied-when-foveated-rendering-is-enabled-on-visionos
- **[F]** Unity added PS VR2 Sense spatial-accessory support. https://developer.apple.com/wwdc25/guides/visionos/ (served visionOS 27 guide) ; https://developer.apple.com/videos/play/wwdc2026/287/
- **[F]** PolySpatial (RealityKit mode) supports a ShaderGraph subset and **no ShaderLab**. [S, search excerpt] https://docs.unity3d.com/Packages/com.unity.polyspatial.visionos@2.0/manual/Requirements.html
  - **[I]** Open Brush's large hand-written shader library rules out RealityKit/PolySpatial mode. **Metal mode is the only realistic Unity route.**
- **Pros and cons [I]:**

| | Unity Metal-mode port of Open Brush | Native Swift + CompositorServices rewrite |
|---|---|---|
| Time to feature parity | **Fast**: about 90 brushes, `.tilt` I/O, glTF/FBX export, Icosa, multiplayer, tools all exist | Slow: every brush, tool, file format and panel must be rebuilt |
| Licensing | Unity Pro ≈ $2,310/yr per seat; Apache-2.0 code is fine | Apple SDK only |
| Passthrough / glow quality | HDR must be disabled for passthrough, which conflicts with HDR bloom and additive glow; known 45 Hz locks | Full control of HDR intermediate plus custom alpha/depth resolve; tune for foveation |
| Platform features | XR Interaction Toolkit hands, PS VR2 via plugin; Muse `GCStylus` pressure and haptics, hover tracking areas, SharePlay and shared anchors need native plugins or bridging | First-class: `GCStylus` pressure and haptics, `AccessoryTrackingProvider.predictAnchor`, tracking-area hover, SharePlay, `WorldAnchor`, SwiftUI windows, Quick Look |
| Input model | Open Brush is built around OpenXR controllers; visionOS uses Unity's own `com.unity.xr.visionos` provider, not OpenXR, so the input layer needs rework (version compatibility of PolySpatial 3.0.3-pre with Unity 6000.6 unverified) | Designed for hands, Muse and PS VR2 from day 1 |
| App size / startup | Large Unity runtime | Small |
| Upstream | Can merge Open Brush improvements, but must track a fast-moving Unity 6 / URP migration | Independent; must reimplement format changes |
| Risk | Unity visionOS maturity; Unity licensing changes | Engineering scope |

  Bottom line [I]: if the goal is "Tilt Brush on Vision Pro as soon as possible", a Unity Metal-mode fork of Open Brush is the shortest path. If the goal is "the best painting app on Vision Pro" (Muse-first, passthrough-first, SharePlay), native is justified. The `.tilt` format, brush GUIDs and shader semantics from Open Brush remain the compatibility spec either way.

### 8.3 Existing visionOS painting and drawing apps (competitors)
Most coverage is from 2024–2025. Treat the current state as unverified.
- **Crayon (Crayon3D):**
  - A free pinch-to-paint spatial drawing app.
  - It was named a top spatial drawing app (with AirDraw) by artnet. [S] https://news.artnet.com/art-world/apple-vision-pro-creative-apps-artist-tools-2612231
  - It was among Apple's launch partners for Muse, with an update expected 2025-11-07. [S] https://9to5mac.com/2025/10/24/heres-what-the-first-spatial-stylus-for-apple-vision-pro-can-and-cant-yet-do ; App Store https://apps.apple.com/app/id6496858418
  - [I] Strength: simplicity and a free price. Weakness: limited brush and material depth compared with Tilt Brush.
- **Spatial Analogue (Spatial Inc.):**
  - Collaborative 3D design review, not an art tool.
  - **Analogue 26 added Muse annotation layers.**
  - Free on the App Store.
  - [S] https://www.prnewswire.com/news-releases/spatial-launches-analogue-26-with-logitech-muse-support-for-apple-vision-pro-and-analogue-portal-26-for-iphone-302596192.html ; https://apps.apple.com/us/app/spatial-analogue/id6670452929
- **Sketch Pro (Drawing Desk):**
  - Mostly a 2D app. v2.0 (Sept 2025) uses an iPad with Apple Pencil as the input surface for Vision Pro, and it is a Muse partner.
  - [S] https://apps.apple.com/sg/app/sketch-pro-draw-create-art/id1663200797
- **doppl (Interaptix):** a Muse launch partner. [S] https://www.businesswire.com/news/home/20251014668616/en/Logitech-Muse-the-Digital-Pencil-for-Apple-Vision-Pro-Launches-October-22nd
- **Hand-only 3D painters:**
  - VisionPainter ($17.99, gesture painting plus export). [S] https://apps.apple.com/us/app/visionpainter/id6505053450
  - AirDraw (free). [S] https://mixed-news.com/en/free-mixed-reality-app-airdraw-for-apple-vision-pro-lets-you-draw-in-the-air/
  - Spatial Drawing ($0.99, lists Muse integration). [S] https://apps.apple.com/app/spatial-drawing/id6478590515
  - Spatialis. [S] https://apps.apple.com/us/app/spatialis/id6758575588
- **Gravity Sketch:** a native visionOS release is **unconfirmed**. A 2026 listicle lists it for AVP, but no App Store listing was found. [S] https://www.reality-atlas.com/blog/best-apple-vision-pro-apps ; https://mixed-news.com/en/gravity-sketch-update-apple-vision-pro-version/
- **Muse ecosystem quality:**
  - heise found few supported apps, some ignoring haptics or treating the pen as a finger, and hand and pen control sometimes conflicting ("feels like beta"). [S] https://heise.de/-11096957
  - Freeform and Notes had no Muse support at launch. [S] 9to5Mac (above)
- **[I] Gap Tilt Brush can own:** a deep, high-quality *artistic* brush library (animated, audio-reactive and glow brushes), Muse pressure plus haptics as first-class input, `.tilt` and Icosa compatibility (a library of existing artworks), and co-located SharePlay painting. No current visionOS app appears to combine these.

---

## 9. Architecture implications (all [I], derived from the facts above)
1. **Renderer: CompositorServices, layered layout, foveation on, Metal 3 first** (Metal 4 optional). Pace frames from `predictTiming`. Use `minimumFrameRepeatCount` only as an emergency fallback.
2. **Brush rendering pipeline:**
   - Render opaque and alpha strokes, then additive strokes into an **HDR intermediate (rgba16Float)** in physical (rate-mapped) space.
   - Run bloom there with rate-map-aware sampling.
   - Resolve into the drawable with **premultiplied color, alpha > 0 wherever there is visible glow, and reverse-Z depth everywhere color exists**.
   - Support both `.mixed` and `.full` from day 1; also `.progressive`, which needs a stencil render context.
3. **Hover and selection:** use tracking areas (r16Uint if more than 255 interactive items) for in-scene panels and buttons. SwiftUI windows hold complex UI (brush catalog, file browser, Icosa login).
4. **Input layer:**
   - One `InputSource` protocol with three implementations: hands (`handAnchors(at:)`), Muse (`GCStylus` with pressure, plus `AccessoryTrackingProvider.predictAnchor`) and PS VR2 (`GCController`).
   - Also `onSpatialEvent` for pinch and gaze, and a **replay source** for simulator and CI tests.
   - Expect hand tracking to stop for the hand holding a controller.
5. **Geometry:** CPU stroke tessellation into ring-buffered `MTLBuffer` chunks per brush. GPU compute for particle brushes.
6. **Persistence:** `.tilt` load and save, a `WorldAnchor` for room-anchored sketches, and USDZ via hand-written USDA plus a zip packer on visionOS 26 (USDKit when targeting 27). Use glTF for Icosa upload.
7. **Sharing:** SharePlay with nearby participants plus a shared `WorldAnchor` origin. Spatial Personas won't render in the Metal space. Prototype `supportsGroupImmersiveSpace` with a `CompositorLayer` early.
8. **Audio-reactive:** app-played audio (imported files) or the mic only.

## 10. Open questions to verify on device or with prototypes
- Does `predictAnchor(for:at:)` at `trackableAnchorTime` give acceptable tip latency for Muse strokes? Compare it against continuous updates.
- What do the Muse tip pressure range and curve feel like, and does the secondary-button force channel work concurrently with tip pressure?
- Does `supportsGroupImmersiveSpace` (SharePlay) work with a `CompositorLayer` immersive space?
- Does `MDLAsset.canExportFileExtension("usdz")` return true on visionOS 26?
- What is the actual refresh rate during a CompositorServices session on the M5 (90/96/100/120)?
- Which `capabilities.supportedLayouts` does the visionOS 26 simulator report?
