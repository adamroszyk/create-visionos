# Spec: app shell, scene model, undo, persistence, import/export and sharing

| | |
|---|---|
| Status | Draft v1, 2026-10-09 |
| Scope | App shell (SwiftUI scenes, state, lifecycle, immersion modes, content loading, audio), `SketchModel` (PlumeCore), commands and undo, the Sketchbook and persistence, import/export, sharing |
| Not in scope | Renderer internals (renderer spec, `RND-*`), input sources and the in-scene Metal palette toolkit (input/UI spec, `INP-*`/`UI-*`), brush geometry ports (brush spec), the content import itself (content agent, `ContentKit`) |
| Inputs | [CONTEXT](../CONTEXT.md) D1–D10, [research/03](../research/03-fileformat-data.md), [research/04](../research/04-interaction-ui.md), [research/05](../research/05-platform-research.md) §1.6, §4, §5, ADRs 0002–0010, upstream `TiltBrush/Assets/Scripts` |
| Task prefixes | `APP` shell/windows/content, `AUD` audio, `MDL` model and undo, `SKB` Sketchbook and persistence, `EXP` import/export, `SHR` sharing, spike `SPK-05` |

`VERIFY(...)` marks an Apple API detail or behaviour that must be confirmed on Xcode 26 or on device. Every VERIFY is listed with its owning task in §10.3.

---

## 0. Summary and conventions

**Decisions this spec makes**
1. **Module placement.** `SketchModel` (PlumeCore) holds the scene model, commands and undo. It is `@MainActor`, has no Observation dependency, and builds on macOS 13. Two new PlumeCore targets are added (APP-02):
   - `StudioKit`: pure Foundation logic that would otherwise sit untestable in the app target. It contains the lifecycle reducer, autosave policy, Sketchbook layout, probe and index, atomic writer, iCloud conflict logic and the SharePlay codecs.
   - `SketchExport`: the USDA/USDZ/GLB writers.

   `@Observable` wrappers live only in the app target. PlumeCore stays on macOS 13 (D10), and Observation needs macOS 14.
2. **Threading.**
   - `SketchModel` and the undo stack are mutated on the main actor only.
   - The render thread never reads the model. It receives ordered `SketchChangeBatch` values through a lock-protected mailbox, plus "latest value" snapshots.
   - The render thread talks back through an `AsyncStream<EditIntent>`.
3. **Live strokes** are built on the render thread and then committed to the model already applied. This is Tilt Brush's `RecordCommand`. The renderer keeps the geometry it already has.
4. **Sketch files save themselves.** The sketch file is written on lifecycle checkpoints and after 60 s of idle dirtiness. A Tilt Brush-style autosave ring in `Sketches/Autosave` is kept for crash recovery.
5. **Immersion is first-class.** `ImmersionMode` covers passthrough (`.mixed`), blended (`.progressive`) and environment/VR (`.full`). It switches live, with a state-preserving close-and-reopen fallback. The mode persists per sketch in a private `Plume` metadata key and as a user default (§1.7).
6. **Every in-scene palette action is a `PaletteAction` case.** Each case is mirrored in the SwiftUI ornament, and a unit test enforces this. Settings offers a **pinned palette** (world-placed) as an alternative to the wrist palette (§1.8).
7. **All Tilt Brush content ships.** That covers 85 brushes, 15 environments, 231 sounds, UI icons and palettes. `ContentStore` loads it from the bundle, asset catalogs and on-demand asset packs. The audio system ports `AudioManager` and the per-brush audio layers from `PointerScript` (§1.10, §1.11).

**Space naming (extends CONTEXT conventions)**
- `canvas*`: Unity left-handed, decimetres, as stored in control points.
- `scene*`: scene space (user navigation).
- `tbRoom*`: **Tilt Brush room space** as stored in `.tilt` files (`SceneTransformInRoomSpace`, camera knots, thumbnail camera). It is Unity left-handed, in decimetres, with its origin on the floor.
- `room*` / `world*`: visionOS right-handed metres.

Only the renderer and input adapters map `tbRoom` to `world`. PlumeCore never does.

---

## 1. App architecture

### 1.1 Module map

| Code | Lives in | Notes |
|---|---|---|
| Value types, `SketchModel`, commands, `UndoStack`, document conversion | PlumeCore `SketchModel` | Swift 5 mode, strict-concurrency warnings, `@MainActor` classes, XCTest on macOS |
| Lifecycle reducer, autosave scheduler, Sketchbook layout, probe, index, `SketchIO`, iCloud logic, SharePlay protocol, Icosa models | PlumeCore `StudioKit` (new) | Foundation only. File coordination APIs exist on macOS 13. |
| USDA, USDZ, GLB writers, export collector | PlumeCore `SketchExport` (new) | Depends on StrokeKit, BrushKit, SketchModel, MiniZip |
| Content manifests: environments, sounds, icons, palettes | PlumeCore `ContentKit` (content agent) | This spec consumes it |
| `@Observable` state, SwiftUI scenes, `RenderHost`, `ContentStore`, `AudioDirector`, ARKit and GroupActivities glue | App target `App/Plume` | Swift 6, default MainActor isolation |
| GPU caches, offscreen renderer, ModelIO model loader | PlumeRender | Renderer spec. This spec only states the contracts. |

### 1.2 SwiftUI scene graph

```swift
import SwiftUI
import CompositorServices

enum SceneID {
  static let studio = "studio", sketchbook = "sketchbook", settings = "settings", help = "help"
  static let environment = "environment", media = "media", gallery = "gallery"   // P1, P1, P2
  static let paint = "paint"
}

@main
struct PlumeApp: App {
  @State private var app = AppModel.makeLive()
  @Environment(\.scenePhase) private var appPhase          // aggregate phase of all scenes

  var body: some Scene {
    WindowGroup(id: SceneID.studio) {                       // primary scene: Home + painting controls
      StudioWindow()
        .environment(app)
        .onOpenURL { url in Task { await app.handleOpenURL(url) } }
        .presentsAlerts(app.alerts)
        .captureWindowActions(into: app.router)             // stores openWindow/openImmersiveSpace (VERIFY V6)
    }
    .defaultSize(width: 880, height: 600)
    .windowResizability(.contentSize)

    Window("Sketchbook", id: SceneID.sketchbook) { SketchbookWindow().environment(app) }
      .defaultSize(width: 1100, height: 760)
      .defaultWindowPlacement { _, ctx in Placement.beside(SceneID.studio, .trailing, ctx) }
      .restorationBehavior(.disabled)                       // VERIFY(V4)
    Window("Settings", id: SceneID.settings) { SettingsWindow().environment(app) }
      .defaultWindowPlacement { _, ctx in Placement.utility(ctx) }
    Window("Help", id: SceneID.help) { HelpWindow().environment(app) }
      .defaultWindowPlacement { _, ctx in Placement.utility(ctx) }
    Window("Environment", id: SceneID.environment) { EnvironmentEditor().environment(app) }   // P1
      .defaultWindowPlacement { _, ctx in Placement.beside(SceneID.studio, .leading, ctx) }
    Window("Media", id: SceneID.media) { MediaLibraryWindow().environment(app) }               // P1
      .defaultWindowPlacement { _, ctx in Placement.beside(SceneID.studio, .trailing, ctx) }
    Window("Icosa Gallery", id: SceneID.gallery) { GalleryWindow().environment(app) }         // P2

    ImmersiveSpace(id: SceneID.paint) { PaintSpace(app: app) }
      .immersionStyle(selection: $app.immersionStyle, in: .mixed, .progressive, .full)

    // Scene-level onChange: flush saves when every scene is in the background (§1.6).
    .onChange(of: appPhase) { _, phase in app.appPhaseChanged(phase) }
  }
}

struct PaintSpace: CompositorContent {                      // CompositorContent: visionOS 26
  let app: AppModel
  var body: some CompositorContent {
    CompositorLayer(configuration: PaintLayerConfiguration()) { layerRenderer in
      app.renderHost.start(layerRenderer)                    // returns at once; loop runs on the render executor (VERIFY V1)
    }
    .onImmersionChange(initial: true) { old, new in app.immersion.systemChanged(from: old, to: new) }
    .onWorldRecenter { _ in app.worldRecentered() }          // Digital Crown long-press (VERIFY V2)
    .upperLimbVisibility(.visible)
    .persistentSystemOverlays(app.preferences.hideSystemOverlays ? .hidden : .automatic)
    .onDisappear { app.lifecycle.send(.spaceDisappeared) }
  }
}
```

Notes:
- `Window` is available on visionOS 26.0 and later (checked in Apple's docs). Using `Window` for the singleton panels means `openWindow(id:)` brings an existing window to the front instead of creating a second one.
- `defaultWindowPlacement` is ignored for the first window. Later windows are placed relative to Studio with `.leading`, `.trailing` or `.utilityPanel` (VERIFY V5).
- `PaintLayerConfiguration` is owned by the renderer spec. It **must request the `.layered` layout and the stencil render context from the start**, so that switching between `.mixed`, `.progressive` and `.full` never needs a new layer (§1.7).
- Only one immersive space can be open at a time; `openImmersiveSpace` returns an error otherwise. The app also cannot dismiss its last open scene. Rule: when the user exits painting from the palette and no window is visible, `WindowRouter` first opens Studio and only then calls `dismissImmersiveSpace`.

### 1.3 Windows and ornaments

| Scene | Type | P | Placement | Contents |
|---|---|---|---|---|
| Studio (Home) | `WindowGroup` (primary) | P0 | system (first window) | **Home** when not painting: New, Continue, recent sketches strip, Sketchbook, Welcome card. **Painting** mode: compact status (name, saved state, complexity meter, immersion mode) plus ornaments. |
| Studio bottom ornament | `.ornament(attachmentAnchor: .scene(.bottom))` | P0 | attached | Tools (paint, erase; P1: select, dropper, straight edge, repaint), brush menu, color (system `ColorPicker` plus palette swatches), size slider, mirror, undo, redo |
| Studio trailing ornament | `.ornament(attachmentAnchor: .scene(.trailing))` | P0 | attached | Immersion mode (Passthrough, Blend, Environment), environment menu, recenter, view-only, palette (wrist or pinned), save, Sketchbook, exit |
| Sketchbook | `Window` | P0 | trailing of Studio | Grid, sections (Sketches, Recently Deleted; P1 Showcase, iCloud), open, rename, duplicate, delete, share |
| Settings | `Window` | P0 | utility | §7.1 |
| Help | `Window` | P0 (gesture page) / P1 (full) | utility | Gesture reference, keyboard shortcuts, replay tutorial, acknowledgements link |
| Environment editor | `Window` | P1 | leading of Studio | Presets grid plus backdrop, fog and light editors with live preview |
| Media | `Window` | P1 | trailing | Media Library browser; `PhotosPicker` and `fileImporter` entry points |
| Icosa Gallery | `Window` | P2 | trailing | Browse, download, sign in, upload |
| Paint space | `ImmersiveSpace` + `CompositorLayer` | P0 | n/a | Strokes, environments, in-scene palette (UI spec) |

### 1.4 App state model (Observation)

```swift
@MainActor @Observable
final class AppModel {
  let preferences: Preferences
  let sketchStore: SketchStore
  let alerts = AlertCenter()
  let router = WindowRouter()               // captured OpenWindowAction / OpenImmersiveSpaceAction / DismissImmersiveSpaceAction
  let lifecycle: LifecycleDriver            // wraps StudioKit.SpaceLifecycle, executes effects
  let immersion: ImmersionController        // §1.7
  let content: ContentStore                 // §1.10 (actor; this is a handle)
  let audio: AudioDirector                  // §1.11
  let renderHost: RenderHost                // owns the RenderBridge for the open space
  private(set) var session: StudioSession?  // the open sketch; nil on Home with nothing loaded
  var immersionStyle: any ImmersionStyle = .mixed   // bound to the ImmersiveSpace scene

  func newSketch() async
  func open(_ ref: SketchRef, options: OpenOptions = .default) async      // preflight → load → enter painting
  func enterPainting() async                                              // opens the space for `session`
  func exitPainting() async
  func handleOpenURL(_ url: URL) async                                    // §4.7
  func appPhaseChanged(_ phase: ScenePhase)                               // §1.6
  func worldRecentered()
}

@MainActor @Observable
final class StudioSession {
  let documentID: UUID                       // Plume.DocumentId (§4.10)
  private(set) var file: SketchFileRef?      // nil until first save
  let model: SketchModel                     // PlumeCore; not observable. The session mirrors summaries.
  let undo: UndoStack
  var paint: PaintSettings                   // brush GUID, color, size, tool, mirror mode, pressure mode
  var immersion: ImmersionState              // mode + progressive amount for this sketch
  private(set) var status: SessionStatus     // strokeCount, canUndo/canRedo, undoName, isDirty, complexity
  private(set) var saveState: SaveState      // .idle, .saving, .failed(AppError)
  private(set) var activeInteractions: Set<InteractionKind>   // stroke, grab, erase... (undo lock)

  func run(intents: AsyncStream<EditIntent>) async             // the only consumer of render intents
  func perform(_ action: PaletteAction)                         // shared by palette (via intents) and ornament
  func save(_ kind: SaveKind) async                             // .explicit, .checkpoint(reason), .saveAsNew
}

@MainActor @Observable
final class SketchStore {                    // Sketchbook UI model; StudioKit does the work
  private(set) var items: [SketchItem]       // from SketchbookIndex
  var sort: SketchSort = .modifiedDescending
  var location: StorageLocation              // .onDevice / .iCloud (P1)
  func refresh() async
  func create() -> SketchRef
  func rename(_ item: SketchItem, to name: String) async throws
  func duplicate(_ item: SketchItem) async throws
  func delete(_ items: [SketchItem]) async throws      // move to Recently Deleted
  func restore(_ item: SketchItem) async throws
  func purgeRecentlyDeleted(olderThan: Duration) async
}

@MainActor @Observable
final class Preferences {                    // UserDefaults-backed; each property's didSet writes its key
  var handedness: Handedness = .right
  var paletteAttachment: PaletteAttachment = .wrist          // .wrist / .pinned (§1.8)
  var pinnedPaletteFollow: PinnedFollow = .lazyFollow        // .fixed / .lazyFollow
  var pressureMode: PressureMode = .constant
  var gripMode: GripMode = .fist
  var defaultImmersion: ImmersionMode = .passthrough
  var rememberImmersionPerSketch = true
  var openTiltBrushSketchesInEnvironment = true
  var switchToEnvironmentOnPick = true
  var useEnvironmentLightingInPassthrough = false
  var saveAutomatically = true
  var autosaveRingCount = 5
  var storage: StorageLocation = .onDevice                   // P1
  var syncMediaLibrary = false                               // P1
  var soundEffects = true, brushSounds = true, effectsVolume = 0.8
  var showComplexityMeter = true
  var hideSystemOverlays = false
  var recentColors: [RGBA8] = []                             // max 12
  var onboardingCompletedVersion = 0
  var exportDefaults = ExportOptions()
  func snapshot() -> PreferencesSnapshot                     // Sendable copy for the render thread and audio
}
```

### 1.5 Ownership and threading

| State | Isolation | Writers | Readers |
|---|---|---|---|
| `AppModel`, `StudioSession`, `SketchStore`, `Preferences`, `AlertCenter` | MainActor (`@Observable`) | UI, intents | SwiftUI |
| `SketchModel`, `UndoStack`, all `SketchCommand`s | MainActor (PlumeCore) | commands only | session, converters |
| `SketchChangeMailbox` | lock (`NSLock`), `@unchecked Sendable` | `SketchModel` (main) | render thread `drain()` (never blocks) |
| `LatestValue<SessionSnapshot>` | lock | session (main) | render thread, once per frame |
| `RenderRequestQueue` (thumbnail capture, spawn pose, fades) | lock + `CheckedContinuation` | main | render thread |
| `EditIntent` stream | `AsyncStream.Continuation` (thread-safe `yield`) | render thread | `StudioSession.run` (main) |
| Render scene, GPU caches, live brush builders, tool state machines | render executor (dedicated thread) | render thread | render thread |
| Stroke regeneration | `GeometryWorkers` (task group; builders confined per task, D9) | renderer, exporter | renderer, exporter |
| File IO | `SketchIO` actor (StudioKit). Serial per URL; coordinated IO off main. | session, store | same |
| Sketchbook index | `SketchbookIndexer` actor | store | store |
| Content | `ContentStore` actor | n/a | renderer, audio, UI |
| Audio graph | `AudioDirector`: `AVAudioEngine` on an audio control queue, params via a lock-free box | render thread (tip and head poses), main (events) | audio queue |

```
 SwiftUI (main) ──PaletteAction──► StudioSession ──perform──► UndoStack ──► SketchModel
      ▲                               ▲    │                                  │ batches
      │ status                        │    └─SessionSnapshot (latest)──┐      ▼
      │                       EditIntent stream              SketchChangeMailbox
      │                               │                                 │   │
      └────────── alerts ─────── render thread (CompositorLayer loop) ◄─┘───┘
                                      │ tip pose, speed, head pose
                                      ▼
                               AudioDirector (audio queue)
```

```swift
public struct SessionSnapshot: Sendable {
  public var documentGeneration: UInt32
  public var paint: PaintSettings
  public var preferences: PreferencesSnapshot
  public var scene: SceneState                    // environment, lights, mirror, guides visibility
  public var immersion: ImmersionState
  public var interactionPolicy: InteractionPolicy // painting enabled? (complexity hard limit, view-only, loading)
  public var clock: SketchClock
}

public enum EditIntent: Sendable {
  case interactionBegan(InteractionKind, gesture: GestureID)
  case interactionEnded(InteractionKind, gesture: GestureID)
  case commitLiveStrokes(LiveStrokeCommit)                          // §2.7
  case erase([StrokeID], gesture: GestureID, final: Bool)
  case repaint([StrokeID], RepaintMode, gesture: GestureID, final: Bool)          // P1
  case select(SelectRequest), moveWidget(MoveRequest), tossWidget(WidgetID)       // P1
  case palette(PaletteAction)                                       // §1.8
  case scenePoseCommitted(tbRoomFromScene: TrTransform)             // world-grab release
  case renderer(RendererStatus)       // started, firstFrame, documentProgress(Double), documentReady,
                                      // paused, resumed, invalidated, loopExited, vertexCount(Int), gpuBytes(Int)
}
```

Every intent carries the `documentGeneration` it was produced under. The session drops stale intents, and rejects stale live strokes with `.liveStrokesRejected(tokens)` so the renderer frees their geometry.

### 1.6 Immersive-space lifecycle

Sources of truth, in priority order:
1. `LayerRenderer.state` (`.paused`, `.running`, `.invalidated`), reported by the render loop as `RendererStatus`.
2. The `openImmersiveSpace` result.
3. The space's `onDisappear`.
4. **Not** `scenePhase` of the space. Forum reports show it is unreliable for immersive dismissal and conflates visibility with focus (VERIFY V7).

`scenePhase` is used only at the **app level** (the aggregate) to flush saves.

```swift
public enum SpacePhase: Equatable, Sendable {
  case closed
  case opening(target: ImmersionMode)
  case loading(progress: Double)          // space visible; pipelines warming and document geometry streaming in
  case painting
  case paused                             // Home View, system alert, Control Center: LayerRenderer.state == .paused
  case switchingImmersion(to: ImmersionMode)   // fallback path only (§1.7)
  case closing(CloseReason)               // .user, .system, .switchFallback
}
public struct SpaceLifecycle: Sendable {             // StudioKit; pure reducer, unit-tested on the Mac
  public private(set) var phase: SpacePhase = .closed
  public mutating func handle(_ e: SpaceEvent) -> [SpaceEffect]
}
```

| From | Event | To | Effects |
|---|---|---|---|
| closed | `openRequested(mode)` | opening | `callOpenSpace(style)` |
| opening | `openResult(.opened)` | loading | `startTracking`, `startAudio` |
| opening | `openResult(.userCancelled / .error)` | closed | `alert(.spaceFailed)` (error only) |
| loading | `renderer(.documentReady)` | painting | `playCue(.sketchLoaded)` |
| painting | `loadRequested(doc)` | loading | `checkpointSave`, `fadeOut`, `beginLoad` |
| painting, loading | `renderer(.paused)` | paused | `endLiveInteractions`, `flushAutosave` |
| paused | `renderer(.resumed)` | painting (or loading) | `resyncSnapshot` (counters the event-rate drop after background, research/04 §3.1) |
| painting, paused, loading | `closeRequested(.user)` | closing(.user) | `checkpointSave`, `ensureWindowVisible`, `callDismissSpace` |
| any open phase | `renderer(.invalidated)` or `spaceDisappeared` | closing(.system) | `checkpointSave` (no dismiss call) |
| painting | `immersionFallback(mode)` | switchingImmersion | `fadeOut`, `checkpointSave(soft)`, `callDismissSpace` |
| switchingImmersion | `renderer(.loopExited)` | opening(mode) | `callOpenSpace(style)` (state kept in `StudioSession`) |
| closing | `renderer(.loopExited)` + save finished | closed | `stopTracking`, `stopAudio`, `releaseGPU` |
| opening | `spaceDisappeared` | closed | none |

Background and foreground handling:
- **App `scenePhase` becomes `.background`** (every scene backgrounded):
  1. End live interactions.
  2. Write the autosave ring.
  3. If dirty and `saveAutomatically` is on, write the document file.
  4. All of this runs inside an expiring background activity (`UIApplication.beginBackgroundTask`; VERIFY V8 for the time allowed on visionOS).
- **`.active` again:** refresh the Sketchbook index, and re-validate the iCloud status of the open file (§4.8).
- **Crown press while painting:** the space is paused or removed by the system. This arrives as `.paused` or `.invalidated` (VERIFY V7) and is handled by the table above. The stroke in progress is ended cleanly, never dropped.

### 1.7 Immersion modes: MR ↔ VR ↔ progressive

```swift
public enum ImmersionMode: String, Codable, CaseIterable, Sendable {
  case passthrough      // "Passthrough" (MR)         → .mixed
  case blended          // "Blend" (portal, Crown)     → .progressive
  case environment      // "Environment" (VR)          → .full
}
public struct ImmersionState: Codable, Equatable, Sendable {
  public var mode: ImmersionMode
  public var progressiveAmount: Double = 0.6     // last Crown amount in .blended
}

@MainActor @Observable
final class ImmersionController {
  private(set) var requested: ImmersionMode      // what the user asked for
  private(set) var effective: ImmersionMode?     // what onImmersionChange reported (nil = closed)
  func request(_ mode: ImmersionMode, source: ChangeSource)   // .ornament, .palette, .environmentPick, .sketchOpen
  func systemChanged(from: ImmersionChangeContext, to: ImmersionChangeContext)
}

extension ImmersionMode {
  @MainActor var style: any ImmersionStyle {
    switch self {
    case .passthrough: .mixed
    case .blended:     .progressive(0.2...1.0, initialAmount: 0.6)   // VERIFY(V9 signature, Crown range)
    case .environment: .full
    }
  }
}
```

**Switch flow**
1. The user taps the segmented control in the trailing ornament, or the mode buttons on the palette's World tab (`PaletteAction.setImmersion`). Either calls `request(mode)`.
2. If the space is closed, the mode is stored and used at the next open.
3. If the space is open: set `app.immersionStyle = mode.style`. The `immersionStyle(selection:in:)` docs say the binding "can change … even after you present the immersive space" (checked). Whether a `CompositorLayer` space picks up the change without recreating its layer is **VERIFY V3**.
   - The renderer reads the effective mode from `SessionSnapshot.immersion` each frame and picks the composite policy (ADR 0006): mixed clears to 0 and uses the glow alpha policy; full draws an opaque environment; progressive uses the system portal stencil.
4. **Watchdog.** If `onImmersionChange` has not reported the new style within 1.0 s, or the renderer reports a configuration mismatch (for example no stencil context), run the **close-and-reopen fallback**:
   1. The renderer fades to black.
   2. The session saves soft state (scene pose, placement, paint settings and undo stay in memory).
   3. Dismiss the space, then open it again with the new style.
   4. The renderer rebuilds GPU buffers from the CPU `GeometryCache`, so there is no regeneration.
   5. Fade in.

   The undo stack, selection and live tool state survive. A stroke in progress is ended first.
5. Switching mode is **not** undoable. It marks the session soft-dirty, so the mode is saved with the sketch (§4.10).

**Mode on open (precedence)**
1. If `rememberImmersionPerSketch` is on, use the sketch's `Plume.Immersion`.
2. Otherwise, for a Tilt Brush or Open Brush file without the key, use `.environment` when `openTiltBrushSketchesInEnvironment` is on and its `EnvironmentPreset` resolves to a catalog environment. These sketches were made inside environments.
3. Otherwise use `Preferences.defaultImmersion` (initially `.passthrough`).

**Environment picker** (P0): the 15 Tilt Brush presets from `EnvironmentCatalog` plus `ContentKit` thumbnails.
- **Surfaces:**
  - an ornament menu (grid with names and thumbnails);
  - a palette **World** tab (thumbnail atlas, UI spec);
  - a Studio painting-mode section;
  - (P1) the full Environment editor window for backdrop, fog and lights.
- **Picking a preset** performs `SwitchEnvironmentCommand` (undoable, saved in `EnvironmentPreset`).
- **In passthrough with `switchToEnvironmentOnPick` on**, picking also requests `.environment`, and a toast offers "Back to passthrough".
- **If the preset's asset pack is not on device** (§1.10):
  - the command still applies;
  - the renderer shows the preset's sky gradient and fog;
  - the menu shows download progress;
  - the meshes and cubemap appear when ready.
- **In passthrough**, strokes use the fixed passthrough lighting preset from the content brief, unless `useEnvironmentLightingInPassthrough` is on.

**Digital Crown and system-initiated changes**
- **`.blended`:** turning the Crown changes the portal amount. `onImmersionChange` reports it (`ImmersionChangeContext`; property names VERIFY V9). It is stored in `ImmersionState.progressiveAmount` and debounced into soft-dirty. Reaching the minimum does not switch the mode; the user does that explicitly.
- **Crown long-press (recenter):**
  - `onWorldRecenter` re-places an unpinned sketch at the default placement (research/04 §4.4);
  - a room-pinned sketch (APP-25) is left alone;
  - the recenter sound plays.
- **Crown press (Home):** this is a lifecycle event (§1.6), not an immersion change.
- **System change of style** (for example the system falling back to a different style): update `effective`, reflect it in the UI, and do not retry. Only explicit user requests are persisted.
- **System environments in passthrough mode:** whether a `.mixed` space can coexist with a system Environment (`immersiveEnvironmentBehavior`, visionOS 26) is **VERIFY V10**. It is a P1 option ("Paint inside Mount Hood").

### 1.8 Palette actions, ornament parity, pinned palette

The in-scene Metal palette (UI spec) and the SwiftUI ornament issue the **same** `PaletteAction` values. The palette sends them through `EditIntent.palette`; the ornament calls `StudioSession.perform` directly.

```swift
public enum PaletteAction: Sendable, Hashable {
  case setTool(ToolKind)                 // paint, erase; P1: select, dropper, straightEdge, repaint, stencil(StencilType)
  case selectBrush(UUID), setColor(RGBA8), pickSwatch(Int), saveCustomColor(RGBA8)
  case setSize(Float), stepSize(Int)
  case undo, redo
  case toggleMirror, setMirrorMode(MirrorMode)                 // P1: fourAroundY, summon
  case recenter, toggleViewOnly
  case setImmersion(ImmersionMode), pickEnvironment(UUID)
  case setPaletteAttachment(PaletteAttachment), resetPinnedPalette
  case save, openSketchbook, showStudio, exitPainting
  case importImage, toggleGuides, deleteSelection, duplicateSelection, selectAll   // P1
  public static var parityCases: [PaletteActionKind] { PaletteActionKind.allCases }
}
```

**Parity rule (APP-08 test)**
- `OrnamentRegistry.controls(for:)` must return a control for every `PaletteActionKind`. A unit test enumerates `allCases`.
- Each control carries an accessibility label, an input label, and a keyboard shortcut where one exists.
- This is the D8 accessibility path, and the fallback if the hand palette fails on the headset.

**Pinned palette** (`Preferences.paletteAttachment == .pinned`, Settings → Palette)
- The palette is drawn as a world-placed panel instead of riding the non-dominant wrist. It is useful when wrist tracking is unreliable, for seated or one-handed use, and with PS VR2.
- **Placement:** it spawns 45 cm in front of the user, 25 cm toward the non-dominant side, at chest height, facing the head. It can be grabbed by its handle, which emits a `.palettePinned(pose)` intent.
- **`lazyFollow`:** the panel re-yaws toward the user when it drifts more than 60° out of view, as in the visionOS window "follow" idiom. **`fixed`:** it stays where it was put.
- **Persistence:** the pose is stored relative to the head-yaw frame at pin time (`Preferences.pinnedPalettePose`), so it reappears in the same body-relative place in every session. "Reset palette position" restores the default.
- **Interaction:** gaze+pinch on tracking areas, poke, and the controller aim ray all work exactly as on the wrist palette. Hiding on fist does not apply.
- **On-device acceptance (APP-22):** the hand palette must pass the device checklist in §9.3. The pinned mode and the ornament are the fallbacks, not substitutes.

### 1.9 Error handling and alerts

```swift
enum AppError: Error, Identifiable {
  case loadFailed(SketchRef, TiltError)          // corrupt, unsupported version, missing entry
  case sketchTooLarge(SketchRef, Complexity)     // §4.9 (soft = confirm, hard = refuse)
  case saveFailed(SketchRef, SaveFailure)        // disk full, permission, coordination timeout
  case autosaveDisabled(underlying: Error)       // Tilt Brush disables autosave after an error; we retry once, then disable
  case spaceFailed(OpenImmersiveSpaceAction.Result)
  case authorizationDenied(Set<TrackingAuthorization>)
  case immersionSwitchFailed(ImmersionMode)
  case importFailed(ImportSource, Error), exportFailed(ExportFormat, Error)
  case iCloudUnavailable, iCloudConflict(SketchRef)
  case contentUnavailable(ContentID, Error)      // asset pack download failed
  case sharePlay(SharePlayFailure), icosa(IcosaFailure)
  var id: String { … }
  var presentation: AlertPresentation { … }      // localized title, message, actions, .blocking / .toast
}
```

**Presentation rules (`AlertCenter`)**
- Alerts queue FIFO, with one blocking alert at a time. It is presented by the frontmost of Studio, Sketchbook or Settings using `.alert(item:)`.
- **No window open while painting:**
  - `.toast` errors go to the in-scene toast through `RenderRequestQueue`;
  - `.blocking` errors open Studio first (`WindowRouter`), then present.
- PlumeCore and StudioKit throw typed, code-only errors. Only the app maps them to localized strings (APP-11).
- Logging uses `os.Logger` with subsystem `com.100visionapps.plume` and categories `lifecycle`, `io`, `undo`, `content`, `audio`, `export`, `share`.
- There is no telemetry (§7.5).

### 1.10 Content loading and caching (ContentKit)

The content agent imports all Tilt Brush content into `Resources/` and a `ContentKit` target with manifests:
- environments: meshes, cubemaps, lights, fog;
- sounds: about 231 clips with categories and default gains from `AudioManager`;
- UI icons;
- brush icons;
- palettes.

The app side:

```swift
actor ContentStore {
  enum Location: Sendable { case bundle, assetCatalog(String), assetPack(String) }
  func environment(_ guid: UUID) async throws -> EnvironmentAssets      // resolves, downloads if needed, pins
  func availability(_ guid: UUID) -> ContentAvailability                // .local, .downloadable(bytes), .downloading(Double)
  func prefetchEnvironments(_ policy: PrefetchPolicy) async             // after onboarding, on Wi-Fi
  func soundURL(_ id: SoundID) -> URL                                   // AudioDirector decodes and caches buffers
  func brushIcon(_ guid: UUID) -> CGImage?                              // for the palette atlas and SwiftUI
  nonisolated var defaultPalette: [RGBA8] { get }                       // ContentKit default palette
}
```

| Content | Packaging | Loaded by | Cache |
|---|---|---|---|
| Brush textures (`Resources/Brushes`) | bundle folder (current `project.yml`) | renderer, lazily per brush on first use (`MTKTextureLoader`, **unorm, not sRGB**, ADR 0006) | GPU, session lifetime |
| Brush icons and UI icons | asset catalog (`Assets.xcassets`, app thinning) | SwiftUI `Image`; palette atlas via `UIImage(named:)` → `CGImage` | palette atlas rebuilt on locale or appearance change |
| Default palette and swatches | `ContentKit` JSON | `ContentStore.defaultPalette` | memory |
| Sounds | bundle. Loops are gapless CAF (ALAC or LPCM); one-shots are AAC. | `AudioDirector` | decoded `AVAudioPCMBuffer` LRU (16 MB) |
| Environments: Standard plus three "essential" presets | bundle | renderer via `EnvironmentAssets` | GPU LRU of 2 environments (current and previous, for undo of a switch) |
| Other 11 environments | **on-demand asset packs** (Managed Background Assets, `AssetPackManager`, visionOS 26.0+; Apple-hosted packs need a `StoreDownloaderExtension`). Legacy ODR (`NSBundleResourceRequest`) is the fallback. VERIFY V11 | `ContentStore.environment(_:)` | disk (system-managed); GPU LRU |
| Showcase sketches (P1) | asset pack `showcase` | Sketchbook Showcase section | read-only |

**Default color palette**
- The palette swatch row shows `ContentStore.defaultPalette` (12 entries, imported by the content agent from the upstream color picker defaults; values owned by `ContentKit`, VERIFY V12 for the upstream source).
- The initial brush color is entry 0.
- **Recent colors** are a per-user preference (max 12).
- **Custom saved colors** are per sketch, and are written to `Palette.Entries` with alpha forced to 255 (TB `CustomColorPaletteStorage`, 7 slots, which we extend to 12).

**App-size budget** (measured from the App Thinning Size Report in CI, APP-26; numbers are targets until the content import lands, VERIFY V13):

| Component | Budget (thinned, compressed) |
|---|---|
| Executable and Swift runtime parts | ≤ 25 MB |
| Brush textures and icons (85 brushes) | ≤ 40 MB |
| UI icons, palettes, fonts | ≤ 5 MB |
| Sounds (231 clips, mono) | ≤ 25 MB |
| Bundled environments (Standard + 3) | ≤ 40 MB |
| **Initial install** | **≤ 150 MB** |
| Each on-demand environment pack | ≤ 40 MB |
| All packs installed | ≤ 500 MB |

The CI gate fails the build when the thinned size exceeds the budget by more than 10 %.

### 1.11 Audio system (port of `AudioManager` and the `PointerScript` brush audio)

**Graph** (`AudioDirector`):

```
AVAudioEngine
├─ per pointer (main pointer; mirrored pointers optional, off by default):
│    PlayerNode × ≤5 layers (looping, mono) → MixerNode(mono) → AVAudioUnitVarispeed (pitch) ─┐
├─ one-shot pool: 16 × PlayerNode (mono) ─────────────────────────────────────────────────────┤
├─ loops: world-grab, selection-highlight (P1) ───────────────────────────────────────────────┤
│                                                   AVAudioEnvironmentNode (HRTF) ◄────────────┘
└─ music (first-run intro, non-spatial) ──────────► mainMixer ◄── environment node
```

- **Spatialization:** each source's `position` is in world metres (right-handed, matching AVAudio's coordinates). The listener pose is set from the render thread's device anchor at frame rate. Whether visionOS applies its own head-tracked rendering to app audio (and so double-spatializes it) is **VERIFY V14**. If it does, use `renderingAlgorithm = .auto` and a fixed listener.
- **Session:** `AVAudioSession` category `.ambient`, so the user's music keeps playing. The engine is restarted on interruption and configuration-change notifications. The mic is not used until the P2 audio-reactive brushes.
- **Threading:**
  - The render thread writes `AudioFrame { tipWorld, tipSpeedRoomUnitsPerSec, isPainting, headPose }` into a lock-free latest-value box every frame.
  - A 60 Hz `DispatchSourceTimer` on the audio queue applies the easing and sets node parameters.
  - Main-actor events (undo, save, palette sounds) enqueue one-shots.

**Brush audio**, a line-by-line port of `PointerScript.cs` (`Update` around line 270, `LayerVolume` around line 290, `UpdateLineFromObject` around line 495, `ResetAudio` around line 920). The BrushDescriptor fields must be added to BrushKit by AUD-02, coordinating with the content agent:

| Field (`BrushDescriptor.cs:89-98`) | Use |
|---|---|
| `m_BrushAudioLayers` (≤ 5 clips) | one looping player per layer, started silent on brush change (`ResetAudio`) |
| `m_BrushAudioBasePitch` (reset to 1), `m_BrushAudioMaxPitchShift` (0.05) | `pitch = base + pitchRatio · maxShift` (applied as the varispeed `rate`) |
| `m_BrushAudioMaxVolume` | scales every layer |
| `m_BrushVolumeUpSpeed` / `m_BrushVolumeDownSpeed` (4, 4) | per-second clamp on the total-volume and pitch steps |
| `m_VolumeVelocityRangeMultiplier` (1) | `volumeVelocityRange = (0.5, 10 · multiplier)` in room units per second (decimetres per second) |
| `m_ButtonAudio` | played when the brush is picked on the palette |

```swift
// Per audio tick (dt). speed = tip speed in TB room units per second.
let desired = isPainting ? clamp01((speed - 0.5) / (10 * velMul - 0.5)) : 0
total += clamp(desired - total, -downSpeed * dt, upSpeed * dt)
let begin: [Float] = [0, 1.0/3, 0.5, 2.0/3, 5.0/6]
for i in layers.indices {                                  // LayerVolume()
  let b = begin[min(i, 4)]
  layers[i].volume = clamp01((total - b) / (1 - b) * maxVolume)
}
pitchDesired = basePitch + clamp01((speed - pitchRange.x) / (pitchRange.y - pitchRange.x)) * maxPitchShift
```

`pitchRange` (`m_BrushAudioPitchVelocityRange`) is a serialized pointer field. Import its value from the pointer prefab (VERIFY V12). Sources are positioned at the brush tip. When a stroke ends, `desired` goes to 0, and players stop once `total < 0.001`.

**UI and feedback sounds.** Sound IDs come from `ContentKit` with `AudioManager` default volumes. These sounds replace haptics for bare hands (research/04 §2.6). Events:
- palette: tab flip, item select, disabled select, slider tick;
- poke-hover (gaze hover is not observable);
- undo, redo;
- show/hide widget, duplicate, toss (trash);
- dropper pick, selection toggle;
- snapshot, sketch loaded, save complete;
- radial open/close/hover;
- transform reset (recenter);
- intro transition.

One-shots are spatialized at the palette or tool position. SwiftUI windows use system sounds only.

**World-grab loop.**
- `WorldGrabbed` plays when a two-hand grab begins, at most once per `m_InitWorldGrabMinTriggerTime`.
- The loop runs at the midpoint between the hands. Its volume is `clamp01(|d ln(scale)/dt| · k) · 0.2` (`m_WorldGrabLoopMaxVolume`), smoothed at `m_WorldGrabLoopSmoothSpeed` (50).
- It stops on release.

**Settings:**
- Sound effects on/off and volume.
- Brush sounds on/off.
- Muting follows the Tilt Brush `AudioManager.Enabled` rule: stop all loops and reset pointer audio.

---
## 2. SketchModel (PlumeCore `SketchModel` target)

### 2.1 Files

```
Sources/SketchModel/
  Identifiers.swift        StrokeID, WidgetID, GroupID, LayerID, GestureID, LiveStrokeToken
  Stroke.swift             Stroke, StrokeTable (dense storage), StrokeOrigin
  Layer.swift, Widget.swift, SceneState.swift, Selection.swift
  SketchModel.swift        the @MainActor class, queries, internal mutators
  SketchChange.swift       SketchChange, SketchChangeBatch, SketchChangeMailbox
  SketchClock.swift        sketch time (ms), Sendable
  Conversion/DocumentImporter.swift   TiltDocument → SketchModelState (pure, off-main)
  Conversion/DocumentExporter.swift   SketchSaveSnapshot → TiltDocument (pure, off-main)
  Undo/SketchCommand.swift, Undo/UndoStack.swift
  Commands/*.swift          one file per command (§3.5)
```

### 2.2 Types

```swift
public struct StrokeID: Hashable, Comparable, Sendable { public let raw: UInt32 }   // dense, never reused in a session
public struct WidgetID: Hashable, Sendable { public let raw: UInt32
  public static let mirror = WidgetID(raw: 1) }                                       // the symmetry widget is a singleton
public struct GroupID: Hashable, Sendable { public let raw: UInt32                    // == file group id (no remap, §2.5)
  public static let none = GroupID(raw: 0) }
public struct LayerID: Hashable, Sendable { public let raw: UInt32                    // stable runtime id; file index computed at save
  public static let main = LayerID(raw: 0) }

public enum StrokeOrigin: Sendable, Equatable { case file, local, remote(participant: UUID) }

public struct Stroke: Sendable, Equatable {
  /// File-level data. `record.brushIndex`, `record.group` and `record.layer` are STALE at runtime;
  /// only the converters read or write them (invariant I4).
  public internal(set) var record: StrokeRecord
  public internal(set) var brush: UUID?            // catalog.resolveForLoad(file GUID); nil = index out of range
  public internal(set) var layer: LayerID
  public internal(set) var group: GroupID
  public internal(set) var isActive: Bool          // false = erased or undone; kept for undo and playback
  public internal(set) var revision: UInt32        // bumped whenever geometry must be regenerated
  public internal(set) var origin: StrokeOrigin
  public var headTimestampMs: UInt32 { record.headTimestampMs }
  public var isGroupContinue: Bool { record.flags.contains(.isGroupContinue) }
  /// Any record edit must go through this; it clears sourceStrokeMask so masks are recomputed on save.
  mutating func editRecord(_ f: (inout StrokeRecord) -> Void) { f(&record); record.sourceStrokeMask = nil; revision &+= 1 }
}

public struct StrokeTable: Sendable {                // dense: index == StrokeID.raw - 1; purged slots are nil
  public subscript(id: StrokeID) -> Stroke? { get }
  public var count: Int { get }                      // live slots (active + inactive)
}

public struct Layer: Sendable, Equatable, Identifiable {
  public let id: LayerID
  public var info: LayerInfo                         // TiltFormat: name, visible, transform (scene_from_layerCanvas), raw keys
}

public struct Widget: Sendable, Equatable, Identifiable {
  public let id: WidgetID
  public var kind: Kind
  public var poseInCanvas: TrTransform               // canvas-local; scale = signed size (images, models, videos)
  public var layer: LayerID
  public var group: GroupID
  public var isPinned: Bool
  public var isActive: Bool                          // false = hidden, tossed, deleted or undone
  public var source: SourceRef?                      // (metadata array, entry index, instance index) for raw re-merge
  public enum Kind: Sendable, Equatable {
    case image(ImageRef)          // fileName, filePath, aspectRatio, tint, (OB) twoSided, opacity, extrusion in raw
    case model(ModelRef)          // .file(relativePath) or .assetId(String); (OB) subtree
    case video(VideoRef)          // P2; raw round-trip until then
    case guide(StencilType, extents: Vec3)
    case mirror                   // WidgetID.mirror only; pose = Mirror.Transform
    case light(PunctualLightRef)  // OB LightIndex, P2
    case cameraPath(CameraPath)   // P2; knots stored in CANVAS space (§2.5)
  }
}

public struct SceneState: Sendable, Equatable {
  public var tbRoomFromScene: TrTransform            // SceneTransformInRoomSpace
  public var sceneFromCanvas: TrTransform            // CanvasTransformInSceneSpace (preserved, not applied)
  public var thumbnailCameraInTbRoom: TrTransform
  public var environment: EnvironmentState           // preset GUID + CustomEnvironment?
  public var lights: CustomLights?
  public var customPalette: [SIMD4<UInt8>]?          // Palette.Entries
  public var mirrorVisible: Bool                     // runtime toggle (MirrorVisibleCommand)
  public var guidesVisible: Bool
  public var info: DocumentInfo                      // authors, sourceId, assetId, app name and version
  public var plume: PlumePrivate                     // DocumentId, Immersion (§4.10)
}

public struct Selection: Sendable, Equatable {
  public var strokes: Set<StrokeID> = []
  public var widgets: Set<WidgetID> = []
  public var transform: TrTransform = .identity      // canvas-space delta applied at render; baked on deselect
}
```

### 2.3 SketchModel API

```swift
@MainActor
public final class SketchModel {
  public let catalog: BrushCatalog
  public private(set) var documentGeneration: UInt32
  public private(set) var strokes: StrokeTable
  public private(set) var timeOrder: [StrokeID]          // head-timestamp order, inactive strokes included
  public private(set) var layers: [Layer]                // layers[0].id == .main
  public private(set) var widgets: [WidgetID: Widget]
  public private(set) var scene: SceneState
  public private(set) var selection: Selection
  public private(set) var rawMetadata: SketchMetadata    // loaded metadata: unknown keys, OB arrays we don't model
  public private(set) var revision: UInt64
  public private(set) var clock: SketchClock

  public init(catalog: BrushCatalog)                                     // empty sketch
  public func load(_ state: SketchModelState)                            // replace all; generation += 1; emits .reset

  // Queries
  public var activeStrokeCount: Int { get }
  public func groupMembers(_ g: GroupID) -> (strokes: [StrokeID], widgets: [WidgetID])
  public func estimatedBytes(_ id: StrokeID) -> Int                      // 36·nCP + StrokeKit vertex estimate · 48

  // Subscriptions
  public func changes(bufferingPolicy: AsyncStream<SketchChangeBatch>.Continuation.BufferingPolicy = .unbounded)
    -> AsyncStream<SketchChangeBatch>
  public func attach(_ mailbox: SketchChangeMailbox)                     // the renderer; at most one per space

  // Snapshots (cheap: copy-on-write)
  public func makeSaveSnapshot() -> SketchSaveSnapshot                   // selection baked on the fly (§2.5)
  public func makeRenderSnapshot() -> SketchRenderSnapshot

  // Live strokes (render thread → main)
  public func ingestLiveStrokes(_ commit: LiveStrokeCommit) throws -> [StrokeID]   // §2.7

  // Internal mutators, used only by commands and the importer. Each appends to `pending`.
  func setActive(_ ids: [StrokeID], _ active: Bool)
  func purge(_ ids: [StrokeID])
  func updateStrokes(_ edits: [(StrokeID, (inout Stroke) -> Void)])
  func upsertWidgets(_ ws: [Widget]); func purgeWidgets(_ ids: [WidgetID])
  func setScene(_ f: (inout SceneState) -> Void); func setSelection(_ s: Selection)
  func setLayers(_ ls: [Layer]); func setStrokeLayer(_ ids: [StrokeID], _ layer: LayerID)
  func flushChanges()                                    // called once per UndoStack operation → one batch
}
```

### 2.4 Import: `TiltDocument` → model state (`DocumentImporter`, pure, runs in `SketchIO`)

1. **Brushes.** For each stroke, `fileGuid = metadata.brushIndex[record.brushIndex]`. Out of range gives `nil` (TB treats this as `Guid.Empty`).
   - `brush = catalog.resolveForLoad(fileGuid)`, following the supersede chain while `looksIdentical`, as BrushKit does.
   - Unknown GUIDs stay as they are. The renderer draws a placeholder, and the GUID round-trips.
2. **Layers** (OB):
   - `Layers[0]` maps to `.main`; others get LayerIDs 1…n in file order.
   - With no `Layers` key, there is just `.main`.
   - A stroke whose layer index has no entry gets a layer created on demand, named "Layer *n*" (OB `GetOrCreateLayer`).
   - A layer `Transform.scale == 0` becomes 1, which `LayerInfo` already does.
3. **Groups.** `GroupID(raw: record.group)` as-is. `nextGroupID = 1 + max` over strokes and all widget `GroupId(s)`, including raw OB arrays.
4. **Time order.** Use file order. If head timestamps are not non-decreasing, sort stably and raise a warning flag ("Bad timing data", `SketchWriter.cs:252-262`). Followers keep their position after their lead. Zero-length strokes are dropped with a warning (`SketchMemoryScript.cs:361-364`).
5. **Widgets:**
   - `ImageIndex` / `ModelIndex` / `GuideIndex` produce one `Widget` per instance (parallel arrays), with a `SourceRef` back to the entry's raw JSON.
   - `Mirror.Transform` becomes the mirror widget.
   - P0/P1 leave `Videos`, `CameraPaths`, `LightIndex`, `TextWidgets`, `SoundClips`, `Portals` and `GaussianCaptures` raw-only in `rawMetadata`.
6. **Scene state:** the transforms, environment, lights, palette, info, and the `Plume` private key (§4.10).
7. **Clock.** `SketchClock(baseMs: maxTimestamp + 1)`, so new strokes always sort last (MDL-05).
8. **Camera paths.** When typed (P2, MDL-20), each knot becomes `canvasFromKnot = (tbRoomFromScene_loaded · sceneFromMainCanvas)⁻¹ · tbRoomFromKnot`. That way paths move with the sketch.

### 2.5 Export: model → `TiltDocument` (`DocumentExporter`, pure)

Input is a `SketchSaveSnapshot` (Sendable), taken on main. It contains `strokes`, `timeOrder`, `layers`, `widgets`, `scene`, `selection` and `rawMetadata`, plus `catalog`.

1. **Selection bake.** Selected strokes and widgets get `selection.transform` applied to control points (`brushScale *= scale`) and to widget poses. The model is not changed. TB instead asserts that nothing is selected while saving (`SaveLoadScript.cs:352`).
2. **IsGroupContinue normalization.** This is an exact port of `SketchWriter.EnumerateAdjustedSnapshots` (`SketchWriter.cs:118-143`). It walks `timeOrder` over all strokes, active or not:

   ```swift
   var reset = false
   for id in timeOrder { let s = strokes[id]!
     var flags = s.record.flags
     if reset { flags.remove(.isGroupContinue); reset = false }
     if s.isActive { emit(s, flags) } else { reset = !flags.contains(.isGroupContinue) }
   }
   ```

   | Input (x = inactive, C = continue) | Output |
   |---|---|
   | `0 · 1C · 2C` | `0 · 1C · 2C` |
   | `0x · 1C · 2C` | `1 · 2C` |
   | `0 · 1Cx · 2C` | `0 · 2C` |
   | `0 · 1Cx · 2Cx` | `0` |
   | `0x · 1Cx · 2C` | `2` |
3. **Brush index table.** Built in order of first use. Each GUID is `catalog.resolveForSave(brush)`, which downgrades to the oldest `looksIdentical` predecessor (`SketchSnapshot.cs:157-169`). `nil` writes the original text if known, else the zero GUID.
4. **Layer index compaction.** File index = position in `layers`. Layers are only removed by the P2 `DeleteLayerCommand`, which deactivates their strokes first, so indices are always contiguous.
   - `Layers` is written when the source had a `Layers` key or `layers.count > 1`.
   - Raw OB entries with `LayerId(s)` are remapped through the same old→new map. Entries on deleted layers are dropped (MDL-19).
5. **Group IDs are not remapped.** This deviates from TB's `GroupIdMapping`. Group IDs are already stable `UInt32`s here, and remapping would break links to raw OB widgets whose `GroupId` we don't model. TB and OB accept any non-zero id (`GroupManager.GetGroupFromId`).
6. **Masks.** Per-stroke policy (MDL-12):
   - a stroke with `sourceStrokeMask != nil` (unedited since load) keeps its source masks, so unedited files re-save byte-identically;
   - other strokes use `.standard(includeLayers: true)`.
7. **Widgets** are re-merged into their source entries through `SourceRef`, so entry order and raw keys are preserved. New widgets append entries. Inactive widgets are omitted. Missing-media widgets are kept (§5.8). Image arrays are always full length (`TiltImage.json` pads them).
8. **Room-space values:**
   - `ThumbnailCameraTransformInRoomSpace` and `SceneTransformInRoomSpace` come from `scene`.
   - Raw `CameraPaths` knots (P0/P1, not typed) are re-expressed as `tbRoomFromKnot' = tbRoomFromScene_now · (tbRoomFromScene_loaded)⁻¹ · tbRoomFromKnot`. A world grab therefore does not detach paths from the sketch.
   - Typed paths (P2) use `tbRoomFromScene_now · sceneFromMainCanvas · canvasFromKnot`.
9. **Metadata.** `SketchMetadata.encoded(...)` follows the §1.8 checklist: `SchemaVersion` 3, no `RequiredCapabilities`, lowercase GUIDs, `ApplicationName` "Plume", plus the `Plume` private key.

### 2.6 Change notifications

```swift
public enum SketchChange: Sendable {
  case reset(SketchRenderSnapshot)                                   // load, new, mailbox overflow
  case strokesAdded([(StrokeID, Stroke)], live: [LiveStrokeToken]?)  // live: adopt existing geometry
  case strokesActivated([StrokeID]), strokesDeactivated([StrokeID])
  case strokesUpdated([(StrokeID, Stroke)])                          // recolor, rebrush, bake → regenerate
  case strokesPurged([StrokeID])                                     // free CPU and GPU memory
  case strokesMovedToLayer([StrokeID], LayerID)                      // P2
  case layersChanged([Layer])                                        // visibility, pose, name, order
  case widgetsUpserted([Widget]), widgetsPurged([WidgetID])
  case selectionChanged(Selection)
  case sceneChanged(SceneState)                                      // environment, lights, mirror, guides, scene pose
  case liveStrokesRejected([LiveStrokeToken])
}
public struct SketchChangeBatch: Sendable { public let generation: UInt32; public let revision: UInt64; public let changes: [SketchChange] }

public final class SketchChangeMailbox: @unchecked Sendable {      // NSLock; PlumeCore stays macOS 13
  public init(overflowLimit: Int = 4096)
  func post(_ b: SketchChangeBatch)       // main. On overflow the model replaces the queue with one .reset batch.
  public func drain() -> [SketchChangeBatch]     // render thread; non-blocking; FIFO
  public var isOverflowing: Bool { get }
}
```

- Each UndoStack operation (perform, undo, redo, trim) and each non-command mutation produces **exactly one** batch, with `revision += 1`.
- `AsyncStream` subscribers (session status, autosave scheduler, SharePlay) receive the same batches in the same order as the mailbox.
- Continuous values that change at frame rate are **not** model changes. These are a world grab in progress, a widget being dragged, the brush tip and the live stroke. The render thread owns them until release.

### 2.7 Live strokes and the sketch clock

```swift
public struct SketchClock: Sendable {                 // ms since sketch start, continuing after loaded strokes
  public let baseMs: UInt32; public let originUptime: TimeInterval
  public func nowMs(uptime: TimeInterval) -> UInt32   // render thread stamps control points with this
}
public struct LiveStrokeCommit: Sendable {
  public var generation: UInt32
  public var records: [StrokeRecord]                  // lead first, then IsGroupContinue followers (mirror copies)
  public var tokens: [LiveStrokeToken]                // one per record
  public var brush: UUID, layer: LayerID, stencil: WidgetID?
}
```

Commit path (MDL-08):
1. On main, check `commit.generation == documentGeneration`. If it doesn't match, emit `.liveStrokesRejected`.
2. Allocate StrokeIDs and insert the strokes into `timeOrder` by head timestamp (upper bound, so it is stable).
3. Emit `.strokesAdded(..., live: tokens)`.
4. `undo.perform(BrushStrokeCommand(lead), mode: .alreadyApplied)`, then the same for each follower. The merge rule absorbs the followers (§3.5).

The renderer rebinds token → StrokeID. If it no longer has the token, it regenerates from the `Stroke` value (D9 determinism).

### 2.8 Invariants (checked by `SketchModel.validate()` in DEBUG and by the MDL-13 property tests)

- **I1** Every `StrokeID` in `timeOrder` exists in `strokes`, and vice versa. No duplicates.
- **I2** `timeOrder` is non-decreasing by `headTimestampMs`. Every IsGroupContinue stroke directly follows its lead or another follower with the same head timestamp.
- **I3** Every stroke's `layer` exists in `layers`, and `layers[0].id == .main`.
- **I4** Runtime code never reads `record.brushIndex`, `record.group` or `record.layer`. Only the converters touch them.
- **I5** `selection` contains only active strokes and widgets, and whole groups. If any member of a group is selected, all active members are.
- **I6** Commands hold IDs and before/after values only, never render objects. Every command is a no-op for IDs that have been purged.
- **I7** Purged strokes are referenced by no command on either stack.
- **I8** `SketchModel` is mutated only inside an `UndoStack` operation, `load`, `ingestLiveStrokes`, or an explicit non-undoable setter (`commitScenePose`, `setImmersion`, `setCustomPalette`), and each of these flushes one batch.
- **I9** `documentGeneration` strictly increases with each `load`.
- **I10** Saving an unedited loaded sketch yields a byte-identical `data.sketch` and JSON-equivalent metadata, apart from the `Plume` key and `ApplicationName`/`ApplicationVersion`.

---

## 3. Commands and undo

### 3.1 Core types (port of `BaseCommand.cs` and `SketchMemoryScript.PerformAndRecordCommand`)

```swift
@MainActor
open class SketchCommand {
  public enum DisposeReason: Sendable {
    case redoDiscarded     // was on the redo stack and will never be redone → free what only redo needs
    case historyTrimmed    // fell off the bottom → will never be undone → free what only undo needs
    case notMerged         // discardIfNotMerged and nothing absorbed it; it was never executed
    case documentClosed    // the model is being replaced; release references only
  }
  public let name: CommandName                       // localization key ("undo.paint", "undo.erase", …)
  public private(set) var children: [SketchCommand] = []
  fileprivate(set) var stamp: UInt64 = 0             // set by UndoStack on push and on each successful merge
  public init(_ name: CommandName, parent: SketchCommand? = nil) { self.name = name; parent?.adopt(self) }  // no side effects
  open var needsSave: Bool { children.contains { $0.needsSave } }
  open var isNoop: Bool { false }
  /// Strokes this command could re-activate by undo or redo; the stack uses them for memory accounting.
  open var resurrectableStrokes: [StrokeID] { children.flatMap(\.resurrectableStrokes) }
  public final func redo(_ m: SketchModel) { onRedo(m); for c in children { c.redo(m) } }
  public final func undo(_ m: SketchModel) { for c in children.reversed() { c.undo(m) }; onUndo(m) }
  open func merge(_ other: SketchCommand) -> Bool { other.isNoop }       // base: swallow no-ops
  public final func adopt(_ child: SketchCommand) { children.append(child) }
  public final func dispose(_ m: SketchModel, _ r: DisposeReason) {
    for c in children.reversed() { c.dispose(m, r) }; onDispose(m, r)
  }
  open func onRedo(_ m: SketchModel) {}
  open func onUndo(_ m: SketchModel) {}
  open func onDispose(_ m: SketchModel, _ r: DisposeReason) {}
}

@MainActor
public final class UndoStack {
  public struct Budget: Sendable { public var maxDepth = 200; public var maxRetainedBytes = 192 << 20 }  // VERIFY V15
  public enum Mode: Sendable { case execute, alreadyApplied }        // alreadyApplied == TB RecordCommand
  public struct Token: Equatable, Sendable { let top: ObjectIdentifier?; let stamp: UInt64 }

  public private(set) var done: [SketchCommand] = []
  public private(set) var undone: [SketchCommand] = []
  public var budget: Budget
  public var isLocked: @MainActor () -> Bool = { false }            // true while a stroke, grab or erase is in progress
  private let model: SketchModel
  private var counter: UInt64 = 0
  private var savedToken: Token?

  @discardableResult
  public func perform(_ cmd: SketchCommand, mode: Mode = .execute, discardIfNotMerged: Bool = false) -> Bool {
    clearRedo()
    var survivor = cmd, merged = false
    while let top = done.last, top.merge(survivor) {                 // cascade downward
      done.removeLast(); survivor = top; merged = true
    }
    if discardIfNotMerged && !merged { cmd.dispose(model, .notMerged); model.flushChanges(); return false }
    if mode == .execute { cmd.redo(model) }                          // only the delta runs
    counter += 1; survivor.stamp = counter
    done.append(survivor)
    enforceBudget()
    model.flushChanges()
    return merged
  }
  public func undo() { guard !isLocked(), let c = done.popLast() else { return }
                       c.undo(model); undone.append(c); model.flushChanges() }
  public func redo() { guard !isLocked(), let c = undone.popLast() else { return }
                       c.redo(model); done.append(c); enforceBudget(); model.flushChanges() }
  public var canUndo: Bool { !done.isEmpty && !isLocked() }
  public var undoName: CommandName? { done.last?.name }
  public var token: Token { Token(top: done.last.map(ObjectIdentifier.init), stamp: done.last?.stamp ?? 0) }
  public func markSaved(_ t: Token) { savedToken = t }               // t is captured when the save snapshot is taken
  public var isDirty: Bool { token != savedToken }
  public func trim(toFraction f: Double)                              // memory warning: shrink budget usage to f
  public func reset()                                                 // document closed: dispose(.documentClosed) all
  private func clearRedo() { for c in undone.reversed() { c.dispose(model, .redoDiscarded) }; undone.removeAll() }
  private func enforceBudget() {
    while done.count > 1, done.count > budget.maxDepth || retainedBytes() > budget.maxRetainedBytes {
      done.removeFirst().dispose(model, .historyTrimmed)
    }
  }
  /// Σ estimatedBytes of inactive strokes referenced by any command on either stack.
  private func retainedBytes() -> Int
}
```

### 3.2 Merge cascade semantics

- `perform` asks the top command to absorb the new one. If it does, the **merged top** becomes the candidate and the next command down is asked to absorb it, and so on (`SketchMemoryScript.cs:289-306`).
- Only the new command's own `redo` runs (the "delta"). Absorbed commands keep their already-executed state.
- `merge` must not mutate the model. It only re-parents (`adopt`) or updates the survivor's end values, as `MoveWidgetCommand` does.
- **Worked example (P1).** The user grabs a group, moves it, tosses it, and it is deleted:
  1. `SelectCommand(grabbingGroup)` is pushed.
  2. `MoveWidgetCommand(selection, final: false)` merges into it as a child.
  3. `MoveWidgetCommand(final: true)` merges into the Move, which is now the Select's child (Move absorbs a same-widget move). The Select absorbs nothing new itself, because the cascade only asks the top.
  4. On toss, `DeleteSelectionCommand` arrives. The top Select (`isGrabbingGroup`) absorbs it as a child.

  Result: **one** undo step restores both position and existence.
- **`discardIfNotMerged`** is for commands that are only meaningful as a merge:
  - the zero-delta `MoveWidgetCommand(final: true)` "finish marker" sent on release when the render thread already pushed the last non-final move;
  - `SelectCommand(isEndGrabbingGroup)`.

  If nothing absorbs them, they are disposed with `.notMerged` and never executed.
- **Locked stack.** While `isLocked()` is true (a stroke is being painted, a grab is active, or an eraser gesture is running), undo and redo are ignored and the palette and ornament buttons are disabled. This matches TB "blocked while painting" (`SketchControlsScript.cs:1340-1360`).

### 3.3 Depth cap, memory budget, dispose reasons

| Reason | Who receives it | Typical `onDispose` |
|---|---|---|
| `.redoDiscarded` | everything on the redo stack when a new command is performed | `BrushStrokeCommand`: `purge(strokes)`. `CreateWidgetCommand`: `purgeWidgets`. `DuplicateSelectionCommand`: purge clones. |
| `.historyTrimmed` | the bottom of `done` when over budget | `EraseCommand` / `DeleteSelectionCommand` / `HideWidgetCommand`: purge the hidden items. `RepaintStrokesCommand`: drop the "before" records. |
| `.notMerged` | a `discardIfNotMerged` command that found no host | nothing (never executed) |
| `.documentClosed` | everything on both stacks at load/new/close | release references only |

- **Budget.** At most 200 commands, and at most 192 MB of *retained* bytes (strokes that are inactive but resurrectable). Tune on device in APP-27 (VERIFY V15). The top command is never trimmed.
- **Memory warning** (`UIApplication.didReceiveMemoryWarningNotification`):
  1. `undo.trim(toFraction: 0.5)`;
  2. the renderer evicts GPU geometry of inactive strokes. Reactivating them regenerates deterministically (D9), so correctness is unaffected; only undo latency rises.
- **Toast.** The first trim in a session shows a toast: "Older undo steps were cleared to save memory."

### 3.4 Dirty tracking

- `isDirty = undo.token != savedToken || model.softDirty`.
- The token is captured **with** the save snapshot. Edits made while an asynchronous write is in flight therefore keep the document dirty.
- Undoing back to the saved command returns to clean. Every merge restamps the survivor, so a merge into the saved top makes the document dirty again.
- Commands with `needsSave == false` (selection, visibility toggles) also move the token, which gives a spurious "dirty". That is accepted: the cost is one extra save. TB is approximate in the same way (`IsMemoryDirty`).
- **Soft-dirty (`model.softDirty`)** is set by non-undoable changes:
  - world-grab pose commits;
  - immersion mode or amount;
  - custom palette edits;
  - room-pin edits.

  Soft-dirty changes are written at the next checkpoint save, but on their own never trigger the 60 s idle save.

### 3.5 Command inventory and merge rules

| Command (TB source) | P | Effect (redo / undo) | needsSave | Merge rule | Dispose |
|---|---|---|---|---|---|
| `BrushStrokeCommand` (`BrushStrokeCommand.cs`) | P0 | activate / deactivate stroke; stencil lift ± length (P1) | yes | Absorbs a following `BrushStrokeCommand` whose stroke has IsGroupContinue **and** the same stencil (`:102-114`). Mirrored and four-way copies become one step. | redoDiscarded, notMerged → purge |
| `EraseCommand` (TB: per-frame `BaseCommand` + `DeleteStrokeCommand` children) | P0 | deactivate / activate strokes | yes | **Deviation:** a non-final Erase absorbs the next Erase with the same `GestureID` and takes its `final`. One undo per eraser gesture, not per frame. | historyTrimmed → purge |
| `MirrorVisibleCommand` (`SymmetryWidgetVisibleCommand`) | P0 | toggle `mirrorVisible` | no | none | n/a |
| `SwitchEnvironmentCommand` | **P0** (environments are first-class, §1.7) | set preset (+ clear custom env and lights) / restore previous preset, custom env and lights | when anything changed (`:33-40`) | Merges into an immediately preceding Switch (keeps the original "previous"). Becomes `isNoop` when the result equals the start, and the base merge then swallows it. | n/a |
| `SelectCommand` (`SelectCommand.cs:185-229`) | P1 | move IDs into or out of `selection` (deselect bakes the transform) | only a deselect with a non-identity transform | `final` blocks merging. While `isGrabbingGroup` it absorbs Move, DeleteSelection and other grabbing-group Selects (`isEndGrabbingGroup` finalizes). A deselect absorbs `GroupStrokesAndWidgets` (then final) and `DeleteStroke`/Erase. A same-direction non-initial Select is absorbed. | n/a |
| `MoveWidgetCommand` (`MoveWidgetCommand.cs:114-177`) | P1 | set widget, selection or mirror pose (+ custom dimension) | yes | If not final: absorbs a same-widget Move (end values, `final`); absorbs Hide (then final); absorbs Pin (final if pinning); absorbs DeleteSelection when the type is selection (then final). Any failed merge sets `final`. | n/a |
| `HideWidgetCommand` | P1 | `isActive = false` / true (toss, delete) | yes | none (absorbed by Move) | historyTrimmed → purge widget |
| `DeleteSelectionCommand` | P1 | deactivate selected strokes and widgets | yes | none (absorbed by Select or Move) | historyTrimmed → purge |
| `DuplicateSelectionCommand` | P1 | create clones (new group IDs, timestamps = now) / deactivate clones | yes | "Stamp" mode absorbs subsequent Moves of the selection (`:157-176`) | redoDiscarded → purge clones |
| `RepaintStrokesCommand` (TB `RepaintStrokeCommand` batch) | P1 | swap color and/or brush (`editRecord`) / restore | yes | Like Erase: gesture merge | historyTrimmed → drop before-records |
| `CreateWidgetCommand` (images, stencils) | P1 | activate / deactivate new widget | yes | none | redoDiscarded → purge widget |
| `StencilsVisibleCommand` | P1 | toggle `guidesVisible` | no | none | n/a |
| `ModifyLightCommand` / `ModifyFogCommand` / `ModifySkyboxCommand` | P1 | set light, fog or sky values / restore | yes | Coalesce until `final` (slider drag = one step) | n/a |
| `PinWidgetCommand`, `GroupStrokesAndWidgetsCommand`, `FlipSelectionCommand`, `InvertSelectionCommand` | P2 | as TB | as TB | Unpin absorbs a following move, hide or re-pin (`PinWidgetCommand.cs:52-78`); others none | n/a |
| Layer commands: add, delete, rename, visibility, reorder, move-to-layer | P2 | layer list and stroke layer assignment | yes (visibility: no) | none | delete: historyTrimmed → purge layer strokes |
| Camera-path knot commands (`CreatePathKnot`, `Move/Modify*Knot`, `RemovePathKnot`) | P2 | as TB | yes | Coalesce until `final`; knot edits merge into their `CreatePathKnot` | as TB |

**Not commands**, matching TB:
- world-grab pose (soft-dirty);
- immersion mode;
- New, Open and Load (they reset the stack);
- palette swatch edits (soft-dirty);
- tool, brush, color and size selection (session state).

### 3.6 UndoManager bridge and keyboard

- `UndoStack` owns the history. The system `UndoManager` is only a **proxy**, because its grouping cannot express top-merge cascades.
- `UndoManagerBridge` (app target) observes `status` after every batch. It calls `undoManager.removeAllActions(withTarget: bridge)`, then registers a single undo action named `undoName` (if `canUndo`) that calls `session.perform(.undo)`. Redo is registered from inside the undo handler, in the standard pattern.
- Text fields (Rename) keep their own undo actions on the same manager, and `removeAllActions(withTarget:)` leaves them untouched.
- **Keyboard** (Bluetooth keyboard):
  - `CommandGroup(replacing: .undoRedo)` with ⌘Z and ⇧⌘Z;
  - `.keyboardShortcut` on the ornament buttons, also ⌘S (Save), ⌘N (New), ⌘O (Sketchbook), Esc (exit view-only).

  Availability of `commands` on visionOS 26 is **VERIFY V16**. The ornament shortcuts are the fallback.

---
## 4. Persistence

### 4.1 Folder layout (mirrors Tilt Brush `App.cs:1779-1801` and Open Brush)

```
<container>/Documents/                    UIFileSharingEnabled: visible in Files as "On My Apple Vision Pro › Plume"
  Sketches/
    Untitled 1.tilt, My Garden.tilt, …    zip form (or directory form, kept as found)
    Autosave/Autosave_2026-10-09_14-03-22.tilt   ring of 5, one file per editing session (TB pattern)
    Recently Deleted/                     30-day retention, then purged
  Media Library/
    Images/  Models/  Videos/             referenced by name or relative path from .tilt metadata
    README.txt                            (TB Config.m_MediaLibraryReadme equivalent)
  Exports/                                USDZ / GLB output (P1)
  Snapshots/                              in-app snapshots (P1)
<container>/Library/Application Support/Plume/
  autosave-restore.json                   crash marker: {autosaveFile, originalPath?, documentId}
  placements.json                         room pins per DocumentId (APP-25)
  bookmarks.plist                         security-scoped bookmarks for linked external files (P1)
<container>/Library/Caches/Plume/
  sketchbook-index-v1.json                rebuildable
  media-thumbs/                           downsampled image and model icons (TB ImageCache)
<iCloud.com.100visionapps.plume>/Documents/   (P1; when Storage = iCloud)
  Sketches/…  Media Library/… (only if syncMediaLibrary)
```

- `Autosave/` always stays local. It is never moved to iCloud.
- `SketchLibrary` (StudioKit) creates the layout at first launch and writes `README.txt`.
- It owns the naming rules:
  - "Untitled *n*" (localized base name);
  - collisions append " 2", " 3", …;
  - names are sanitized (no `/`, `:` or leading dots) and limited to 120 characters.

### 4.2 Document model

- **A new sketch** gets a `DocumentId` and **no file** until it has at least one active stroke or widget. That avoids empty "Untitled" clutter.
- **Explicit Save** writes the file.
- **Checkpoint saves** run when `isDirty` and `saveAutomatically` are both true. They are triggered by:
  - closing the space;
  - app background;
  - opening another sketch;
  - New;
  - 60 s of idle dirtiness (no interaction in progress).
- **"Save as new"** (TB SaveNew) duplicates with a new `DocumentId` and name.
- **With `saveAutomatically` off** (TB behaviour), checkpoints become a prompt: Save, Don't Save, Cancel. The autosave ring still protects the work.

| Trigger | Autosave ring | Document file |
|---|---|---|
| 3 s after the last `needsSave` batch, no interaction in progress (TB `m_AutosaveTriggerSeconds = 3`) | write | none |
| 60 s idle while dirty | none | write (if `saveAutomatically`) |
| Explicit Save (⌘S, palette, ornament) | none | write |
| Space closing, app background, open other, New | write | write (if `saveAutomatically`, else prompt) |
| `LayerRenderer` paused | write | none |
| Memory warning | write | none |

### 4.3 Atomic save (`SketchIO.write`, StudioKit)

1. **Main actor:**
   - `snapshot = model.makeSaveSnapshot()`, with `token = undo.token`;
   - request a thumbnail (§4.5) with a 1.5 s timeout. On timeout, reuse the previous `thumbnail.png` bytes.
2. **`SketchIO`** (one serial queue per URL; a newer request supersedes a queued one):
   1. `DocumentExporter.makeDocument(snapshot)` produces `TiltDocument`, then `encoded()`. Sketches over 64 MB use the streaming writer (research/03 §6.3).
   2. Check free space with `volumeAvailableCapacityForImportantUsageKey`. Require 2 × size + 16 MB, otherwise throw `.diskFull`.
   3. `NSFileCoordinator(writingItemAt: url, options: .forReplacing)` for every write under `Documents` and iCloud. Files can touch them concurrently.
   4. Write `.<name>.<uuid>.part` in the same directory, then `FileHandle.synchronize()`.
   5. **Zip form:** `FileManager.replaceItemAt(url, withItemAt: tmp)` (atomic on APFS, keeps file identity for iCloud).

      **Directory form:** the TB `AtomicWriter` protocol: write `name.tilt_part/`, rename the existing to `name.tilt_previous`, rename `_part` to the final name, delete `_previous` (`TiltFile.cs:56-224`). On launch, `SketchLibrary` repairs any leftover `_part`/`_previous` pair, preferring `_previous` if the final name is missing.
   6. On any failure, remove the temp file. The previous file is untouched.
3. **Main actor:** `undo.markSaved(token)` and `model.softDirty = false` (only if no new soft change arrived after the snapshot). Index entry refresh. Cue `saveComplete` (§1.11).

### 4.4 Autosave ring and crash restore

- **Ring.** At session start (load or new), delete the oldest files so that at most `autosaveRingCount - 1` remain (TB `NewAutosaveFile`). Then target `Autosave_<start date>.tilt`, which every autosave of this session overwrites.
- **Autosave thumbnails.** The last real thumbnail, else a static placeholder PNG from ContentKit (TB `m_AutosaveThumbnail`).
- **Restore marker.**
  - `autosave-restore.json` is written after the first successful autosave of a dirty session.
  - It is deleted after a clean document save or a clean close.
  - At launch, if it exists, show an alert: "Plume closed before your sketch was saved. Restore it?" with **Restore** and **Discard**.
  - Restore opens the autosave as a document bound to `originalPath`. Its first Save asks "Replace '<name>'" or "Save as new".
- **Failure.** An autosave error retries once after 10 s. A second failure disables autosave for the session and raises `AppError.autosaveDisabled` (TB behaviour, `SaveLoadScript.cs:736-741`).

### 4.5 Thumbnails

- **Size.** 512 × 512 PNG, RGB, opaque. TB wrote 256 × 256 (verified on all 36 fixtures). TB and OB load any PNG size (VERIFY V17 in OB's sketchbook). The Sketchbook shows it at about 280 pt.
- **Camera.** Use `scene.thumbnailCameraInTbRoom` if the user set one (P2 save-icon tool). Otherwise frame automatically, a port of `SketchControlsScript.cs:3391-3476`:
  - fit the bounding sphere of active strokes;
  - look from the user's last head yaw, 20° above horizontal;
  - field of view 60°.

  The pose used is written back to `ThumbnailCameraTransformInRoomSpace`.
- **Rendering paths:**
  - **Space open:** `RenderRequestQueue.captureThumbnail(camera:size:)`. The render thread runs one extra mono, non-foveated pass after a frame, with the full composite and an opaque background. In passthrough mode the background is a neutral studio gradient; otherwise it is the environment.
  - **Space closed** (Sketchbook rename, import, save after restore): `OffscreenRenderer` (PlumeRender, the PlumeLab golden-image path) regenerates geometry into its own buffers on a background task.
- **Encoding.** ImageIO PNG encoding is off main.

### 4.6 Sketchbook index and byte-range probe

```swift
public struct SketchIndexEntry: Codable, Sendable, Identifiable {
  public var id: String                    // path relative to Sketches/
  public var documentId: UUID?
  public var displayName: String
  public var form: TiltForm                // .zip / .directory
  public var size: Int64; public var modified: Date; public var created: Date
  public var thumbnail: ByteRange?         // offset and length of the stored thumbnail.png data (zip form)
  public var strokeCount: Int?; public var appName: String?; public var authors: [String]
  public var immersion: ImmersionMode?; public var environment: UUID?
  public var cloud: CloudStatus            // .local, .current, .notDownloaded, .downloading(Double), .conflict
  public var probeError: String?
}
```

**`SketchProbe.probe(url)`** reads at most four ranges with `FileHandle` (pread-style). It never memory-maps, because maps of coordinated or iCloud files can fault if the file shrinks.
1. Read `[0, min(size, 64 KiB))`. That covers the `tilT` header (16 bytes) and the first local header. TB writes `thumbnail.png` first, so its data starts at byte 59 and is usually fully inside this read. Otherwise read its exact range.
2. Read the tail `[size − 65 557, size)`. Locate the EOCD, apply the prefix delta (ADR 0005), and parse the central directory.
3. Read the `metadata.json` local header plus data, capped at 4 MB. Parse `Authors`, `ApplicationName`, `EnvironmentPreset` and `Plume`.
4. Read the `data.sketch` header: 20 bytes plus `extraHeaderSize` plus 4. This gives `numStrokes`.

Validate the thumbnail CRC only. The directory form reads the three files directly.

**`SketchbookIndexer`** (actor):
- loads `sketchbook-index-v1.json`;
- lists `Sketches/` and re-probes only entries whose (size, mtime, inode) changed;
- watches the folder with `DispatchSource.makeFileSystemObjectSource` while the Sketchbook window is visible;
- re-scans on app foreground;
- publishes diffs to `SketchStore`.

Decoded thumbnails live in an `NSCache` of 64 entries.

### 4.7 Opening `.tilt` from Files, Share and "Open in"; security scope; directory form

- **Entry points:**
  - `onOpenURL` (Files tap with `LSSupportsOpeningDocumentsInPlace = YES` gives the original URL; "Copy to Plume" gives a file in `Documents/Inbox`);
  - `fileImporter(allowedContentTypes: [.tiltSketch, .folder])`;
  - drag and drop onto the Sketchbook window (P1).
- **P0 behaviour: import a copy.**
  1. `url.startAccessingSecurityScopedResource()`.
  2. Read under coordination.
  3. Validate with `TiltDocument` header checks.
  4. Copy into `Sketches/` with a unique name.
  5. `stopAccessing…`.
  6. Delete the `Inbox` copy if there was one.
  7. Open the copy.
- **Directory-form imports** (`.folder` selection) are valid when `metadata.json` (or `main.json`), `data.sketch` and `thumbnail.png` exist (`TiltFile.cs:299-305`). They are converted to the zip form on import.
- **Directory-form sketches already inside `Sketches/`** (copied in via Files) are listed and saved back in directory form ("Inherit", `TiltFile.cs:70-101`).
- **P1, edit in place** (SKB-14). When the URL is outside our container, a sheet offers "Edit original" or "Import a copy", and the choice can be remembered.
  - "Edit original" keeps the security-scoped access open for the session.
  - It saves through coordinated writes.
  - It stores `url.bookmarkData()` in `bookmarks.plist`, so Recents and crash restore can reopen it. On visionOS the bookmark implicitly carries the security scope (VERIFY V18).
  - A stale bookmark is refreshed. A failed resolution removes the Recents entry and shows "The original file is no longer available."

### 4.8 iCloud (P1)

- **Container:** `iCloud.com.100visionapps.plume`.
- **Storage switch.** Settings → Storage: "On this Apple Vision Pro" or "iCloud Drive". It is available only when `FileManager.default.ubiquityIdentityToken != nil`. `url(forUbiquityContainerIdentifier:)` is called off main and cached.
- **Listing:**
  - `NSMetadataQuery` with `NSMetadataQueryUbiquitousDocumentsScope` and the predicate `%K LIKE '*.tilt'` on `NSMetadataItemFSNameKey`;
  - updates feed `SketchbookIndexer`;
  - not-downloaded items show a placeholder plus a cloud badge, and are probed after download.
- **Download:** `startDownloadingUbiquitousItem(at:)` on open, with progress from `NSMetadataUbiquitousItemPercentDownloadedKey`. Opening waits, and can be cancelled.
- **Migration:**
  - "Move to iCloud" calls `setUbiquitous(true, itemAt:destinationURL:)` per file, coordinated, off main.
  - Moving back does the reverse.
  - The Media Library moves only if `syncMediaLibrary` is on.
- **Conflicts:**
  - `NSMetadataUbiquitousItemHasUnresolvedConflictsKey` gives a Sketchbook badge.
  - Opening, or tapping the badge, presents the resolution sheet. It shows both thumbnails, modification dates and `NSFileVersion.localizedNameOfSavingComputer`. Options:
    - **Keep this one**: mark the others resolved.
    - **Keep the other**: `version.replaceItem(at:)`.
    - **Keep both**: copy the other version's URL to "<name> (from <device>).tilt".

    Then `NSFileVersion.removeOtherVersionsOfItem(at:)` and set `isResolved = true` on each conflict version.
  - The open document registers an `NSFilePresenter`:
    - `presentedItemDidGain(_:)` with a conflict shows a banner, and resolution runs after the next save;
    - `presentedItemDidChange` while not dirty offers "Reload" (keeping the undo stack is impossible, so it says so);
    - while dirty, our next save creates a conflict that is resolved by the sheet.
- **Rule:** all ubiquitous IO goes through `NSFileCoordinator` inside `SketchIO`, never on main.

### 4.9 Load limits and the warning UX

**Pre-flight** (`SketchIO`, after the binary decode and before geometry):
- `estVertices = Σ_brush StrokeKit.estimatedVertexCount(desc, cpCount)`;
- `estBytes = estVertices · 48 + Σ cp · 36`;
- available memory from `os_proc_available_memory()` (VERIFY V19).

**Budgets** (TB mobile warned at 1 M vertices, `PlatformConfigMobile.asset`; Vision Pro budgets set in APP-27, VERIFY V15):

| Level | Condition (initial values) | UX |
|---|---|---|
| OK | `estVertices ≤ 3 M` and `estBytes ≤ 35 %` of available memory | open |
| Soft | `≤ 10 M` and `≤ 60 %` | Alert: "This sketch is very large (about 4.2 million points). It may take a while to open and painting may feel slower." **Open** / **Cancel** |
| Hard | above Soft | Alert: "This sketch is too large to open on Apple Vision Pro." **Open simplified** (RDP simplifier drop mask with stronger tolerance; opens view-only, Save disabled to protect the original) / **Cancel** |

**In session** (TB `TiltMeterScript`):
- The complexity meter is the active vertex count divided by the soft budget, shown in Studio and on the palette.
- At 80 % the meter turns orange.
- At 100 %, show a one-time toast plus an alert ("Your sketch is getting large…"; TB `MemoryWarning` accept flow).
- At the hard limit, `InteractionPolicy.paintingEnabled = false`: new strokes refuse to start and the palette explains why.

**Decode safety:** `SketchBinary` bounds checks (existing) and a fuzz suite (research/03 §7).

### 4.10 Plume-private data in `.tilt`

- **The key.** A single top-level metadata key that TB and OB ignore (Newtonsoft skips unknown members; VERIFY V20 for OB):

  ```json
  "Plume": { "FormatRevision": 1, "DocumentId": "6f1c…", "Immersion": { "Mode": "environment", "Amount": 0.6 } }
  ```

  `SketchMetadata` already preserves unknown keys. MDL-03 writes this one explicitly.
- **If OB re-saves the file without the key** (OB keeps no unknown keys), we assign a new `DocumentId` on the next load. Placement pins keyed by the old ID are then orphaned, and are pruned after 90 days.
- **Device-local data is never put in the file**, because it is wrong on other devices and in iCloud copies. This covers WorldAnchor IDs, `anchorFromScene` and the pinned-palette pose. It lives in `placements.json` keyed by `DocumentId`.
- **Optional (P2):** embedded media as extra zip entries `plume/media/Images/<name>` (§5.8). TB, OB and the toolkit open only named entries (VERIFY V20).

---

## 5. Import and export

### 5.1 Export pipeline (`SketchExport`, runs in `ExportService`, which wraps the module)

1. Input: a `SketchSaveSnapshot` with the selection baked, plus `ExportOptions`:
   - format;
   - `recenter: Bool = true`;
   - `colorFidelity: .exact | .compact`;
   - `includeReferenceImages`;
   - `includeHiddenLayers = false`.
2. **Collector.** Regenerate the geometry of active strokes on visible layers in parallel. This uses `GeometryWorkers` and `StrokeGenerator.regenerate`. Brush builders are confined per task (D9).
3. **Bucket key** `(layer, group, brushGuid, colorKey)`. `colorKey` is the stroke's `Color32` in the sRGB/gamma space it is stored in.
   - For `.compact`, or when the number of distinct `(brush, color)` pairs exceeds 256, quantize colors per brush with median cut in linear space, down to 16 per brush.
   - GLB does not need the split (it uses `COLOR_0`), but buckets by brush the same way.
4. **Particle and billboard brushes** (the GeniusParticles family; vertex shaders expand them in TB):
   - bake each particle into two crossed, camera-independent quads, sized from texcoord data;
   - skip with a warning if a family has no bake rule yet;
   - the export summary lists skipped brushes.
5. **Units and axes:**
   - `p_m = 0.1 · A · (sceneFromLayer · p_canvas)`, where `A = diag(1, 1, −1)` for USD (as for visionOS, ADR 0003) and `diag(−1, 1, 1)` for glTF (TB `AxisConvention.gltf2`);
   - normals use `A · n`;
   - because `det A = −1`, every triangle's index order is reversed;
   - `recenter` translates so that the bounding-box centre in X/Z is 0 and min Y is 0, so it sits on the floor in Quick Look.
6. **Colors:** stroke colors are gamma floats and are converted to linear for every exported color. The look differs from the gamma-space renderer by design (ADR 0006).

### 5.2 USDZ writer (`USDAWriter` + `USDZPackager`)

Prim layout:

```
#usda 1.0
( defaultPrim = "Sketch"  metersPerUnit = 1  upAxis = "Y"
  customLayerData = { string creator = "Plume 1.0"  string tiltBrush:environmentPreset = "ab080599-…" } )

def Xform "Sketch" ( kind = "component"  assetInfo = { string name = "My Garden" } )
{
  def Scope "Materials" {
    def Material "Ink_c0e7" {                         # brush name + 4-hex color key
      token outputs:surface.connect = </Sketch/Materials/Ink_c0e7/Surface.outputs:surface>
      def Shader "Surface" { uniform token info:id = "UsdPreviewSurface"
        color3f inputs:diffuseColor.connect = </Sketch/Materials/Ink_c0e7/Tex.outputs:rgb>
        float inputs:opacity.connect = </Sketch/Materials/Ink_c0e7/Tex.outputs:a>
        float inputs:opacityThreshold = 0.5   float inputs:roughness = 0.7   float inputs:metallic = 0
        token outputs:surface }
      def Shader "Tex" { uniform token info:id = "UsdUVTexture"
        asset inputs:file = @textures/Ink_c0012095.png@
        float4 inputs:scale = (r, g, b, 1)            # linear stroke color tints the texture (VERIFY V21)
        float2 inputs:st.connect = </Sketch/Materials/Ink_c0e7/St.outputs:result>
        token inputs:wrapS = "repeat"  token inputs:wrapT = "repeat"
        float3 outputs:rgb  float outputs:a }
      def Shader "St" { uniform token info:id = "UsdPrimvarReader_float2"
        string inputs:varname = "st"  float2 outputs:result } } }
  def Xform "Layer_0" { matrix4d xformOp:transform = …  uniform token[] xformOpOrder = ["xformOp:transform"]
    def Xform "Group_0" {                             # 0 = ungrouped
      def Mesh "Ink_c0e7_0" ( prepend apiSchemas = ["MaterialBindingAPI"] ) {
        uniform bool doubleSided = 1   uniform token orientation = "rightHanded"
        uniform token subdivisionScheme = "none"
        point3f[] points  normal3f[] normals (interpolation = "vertex")
        texCoord2f[] primvars:st (interpolation = "vertex")
        color3f[] primvars:displayColor (interpolation = "vertex")    # for DCC tools; Quick Look ignores it
        int[] faceVertexCounts  int[] faceVertexIndices  float3[] extent
        rel material:binding = </Sketch/Materials/Ink_c0e7> } } }
  def Xform "ReferenceImages" { … textured quads, P1 option }
}
```

**Material degradation per blend mode.** Counts are from `brushes.json`: 17 opaque, 29 alphaMask, 23 additive among shipping brushes, and 1 alphaBlend in total.

| BrushKit `blendMode` | USDZ portable tier | GLB | Expected loss |
|---|---|---|---|
| `opaque` | `diffuseColor` = MainTex × color (`inputs:scale`), or a constant color if there is no MainTex; `roughness = 1 − _Shininess`; `metallic = 0`; `doubleSided = renderBackfaces` | `pbrMetallicRoughness` with `baseColorTexture`; `COLOR_0` multiplies; `OPAQUE`; `doubleSided = !enableCull` | normal maps dropped in the portable tier (P2: `normal` input) |
| `alphaMask` | as opaque + `opacity` = tex.a, `opacityThreshold = _Cutoff` (default 0.5; VERIFY V21) | `MASK` + `alphaCutoff` | none |
| `alphaBlend` | `opacity` = tex.a × descriptor opacity | `BLEND` | sort order |
| `additive` | `diffuseColor = 0`; `emissiveColor` = tex.rgb × color × `emissiveFactor`; `opacity` = luminance(tex.rgb) clamped to [0.05, 1] | `KHR_materials_unlit` + `BLEND`, `baseColor` = tex × `COLOR_0` (TB precedent) | additive becomes alpha blend, so halos are darker and there is no bloom |
| Animated or audio-reactive | t = 0 frame | t = 0 | motion |
| Particles | baked crossed quads (§5.1) | same | view-dependent look |
| Unknown GUID | neutral grey 0.5, opaque; `customData = { string tiltBrush:guid }` | grey material + `extras.TB_BrushGuid` | appearance |
| OB per-point colors | ignored (stroke color) | applied to `COLOR_0` | portable tier loses them |

**Limits:**
- meshes are split at 1 M vertices (VERIFY V22 for RealityKit limits);
- floats are printed with `%.6g`;
- above 2 M exported vertices, warn "USDZ will be large; GLB recommended."

**Packager** (`USDZPackager`):
- MiniZip `ZipWriter(alignment: 64)` with no prefix. EXP-01 pads the local-header extra field (`0xA11E` tag) so each entry's data offset is a multiple of 64.
- The first entry is `sketch.usda`, then `textures/*.png`, which are the brush PNG bytes as shipped.
- Stored entries only; no Zip64. That caps the archive at 4 GB, which is enforced.

### 5.3 GLB writer (`GLBWriter`)

- **Layout:**
  - `asset { version "2.0", generator "Plume <ver> (based on Tilt Brush)" }`;
  - `scenes[0].nodes = [Sketch]`;
  - Sketch → layer nodes (matrix = layer pose in glTF space) → group nodes `group_<id>` (TB: one node per group) → one mesh per brush, with primitives split at 4 M vertices.
- **Indices** are `UNSIGNED_INT`. The JSON and BIN chunks are 4-byte aligned. `POSITION` accessors carry `min`/`max`.
- **Attributes:**
  - `POSITION`, `NORMAL`;
  - `COLOR_0` as `UNSIGNED_BYTE` normalized `VEC4`, linear;
  - `TEXCOORD_0` as `VEC2`;
  - TB's full `uv0` (`VEC3`/`VEC4`) as the custom attribute `_TB_UV0`, and `uv1` as `_TB_UV1`, so Tilt Brush Toolkit and Icosa shaders can recover them (VERIFY V23 against the Icosa viewer).
- **Materials** (one per brush):
  - `name "brush_<Name>"`;
  - `extensions { "GOOGLE_tilt_brush_material": { "guid": "<lowercase guid>" } }`, plus `"KHR_materials_unlit": {}` for additive and unlit brushes;
  - `alphaMode` and `alphaCutoff` from the table;
  - `extensionsUsed` lists both extensions, and `extensionsRequired` is empty.
- **Textures** are embedded PNG via `bufferView`, with samplers set to repeat and linear-mipmap.
- **Scene `extras`** (TB `ExportGlTF.cs:168-189`): `TB_EnvironmentGuid`, `TB_SkyColorA`, `TB_SkyColorB`, `TB_FogColor`, `TB_FogDensity`.

### 5.4 `.tilt` share

- `ShareLink(item: SketchFile(url))`, where `SketchFile: Transferable` uses `FileRepresentation(exportedContentType: .tiltSketch)`.
- The Sketchbook context menu and Studio have **Share…** (AirDrop, Files, Mail).
- If the sketch is dirty, a checkpoint save runs first.
- The share sheet notes "Images and models in your Media Library are not included." The P2 self-contained option is in §5.8.

### 5.5 Quick Look

- After a USDZ export, **Preview** calls `PreviewApplication.open(urls: [usdzURL], selectedURL: usdzURL)` (visionOS 2+, checked) and keeps the returned `PreviewSession`.
- Behaviour while our Full Space is open is **VERIFY V24**. If Quick Look is hidden or refuses, Studio offers "Exit painting to preview".

### 5.6 Reference images (P1)

- **Sources:** `PhotosPicker` (out of process, so no photo-library permission) and `fileImporter([.png, .jpeg, .heic])`, from the Media window or the palette (`PaletteAction.importImage` opens Media).
- **Ingest:**
  - write into `Media Library/Images/`, keeping the original file name from Files, or using "Photo <date>.jpg" from Photos;
  - de-duplicate by SHA-256;
  - **HEIC is transcoded to JPEG (quality 0.9)** with a one-time note that Open Brush on Quest cannot read HEIC.
- **Place:**
  1. `RenderRequestQueue.spawnPose()` returns a canvas pose 0.6 m in front of the head, at eye height, facing the user.
  2. The longest side is 0.5 m.
  3. `CreateWidgetCommand(.image)` adds it, saved as `ImageIndex` with `FileName` and `FilePath` (the OB relative path).
- **Display:** ImageIO decodes and downsamples to 2048 px max (`CGImageSourceCreateThumbnailAtIndex`), then the renderer uploads a texture. Icons are cached in `Caches/media-thumbs`.

### 5.7 Models (P2)

- **Import:** USDZ, USD and OBJ through `fileImporter`. Copy into `Media Library/Models/<name>/<file>` (TB layout, `Model.cs:57-70`).
- **Loading:** `ModelAssetLoader` (PlumeRender) uses `MDLAsset(url:vertexDescriptor:bufferAllocator: MTKMeshBufferAllocator)` and `loadTextures()`, then the renderer's simple lit model pipeline.
- **Size:** on spawn, normalize to a 0.5 m largest dimension. USD `metersPerUnit` handling is VERIFY V25.
- **Save:** `ModelIndex` with `FilePath` and `RawTransforms` (never `Transforms`).
- **glTF/GLB import** is a later task with our own reader (EXP-13), since there are no third-party dependencies (ADR 0010). FBX stays unsupported.

### 5.8 Missing media

- A widget whose file cannot be resolved (`FilePath` first, then `FileName`, `ImageWidget.cs:175-203`) is kept as a placeholder:
  - images: an aspect-correct grey card with an icon and the file name;
  - models: a wireframe box at the widget transform;
  - the widget remains selectable and movable, and all its metadata round-trips (TB `ModelCatalog.MissingModels`).
- Studio shows a banner: "3 media files are missing — **Locate…**". `fileImporter` copies the picked file into the Media Library under the expected name and relinks every widget that references it.
- **P2 self-contained share:** "Share with media" adds `plume/media/...` entries to a copy of the `.tilt`. On import, Plume extracts them into the Media Library if they are missing.

---
## 6. Sharing (P2)

### 6.1 Constraint: no spatial Personas with CompositorServices

An Apple engineer stated in September 2025 that spatial Personas are not available while CompositorServices content is shown (research/05 §1.6). The consequences:
- Co-painting is designed for **nearby** participants only. They see each other through passthrough.
- A participant with `Participant.isNearbyWithLocalParticipant == false` gets "Join from the same room to paint together". Their device can still view a copy that is not aligned (P2+, optional).
- Remote FaceTime co-painting would need the RealityKit viewer (D2, P2+). It is out of scope.

### 6.2 Nearby SharePlay co-painting

- **Activity:** `PaintTogetherActivity: GroupActivity`, activated from the trailing ornament. In the immersive space the share menu comes up via `activate()` (research/05 §4).
  - Before joining, set `systemCoordinator.configuration.supportsGroupImmersiveSpace = true`.
  - Whether this flag works with a `CompositorLayer` space is the subject of **SPK-05** (VERIFY V31).
- **Shared origin:**
  1. The host creates `WorldAnchor(originFromAnchorTransform: worldFromSceneOrigin, sharedWithNearbyParticipants: true)`, after checking `worldAnchorSharingAvailability`.
  2. Peers receive the anchor with the same ID in `anchorUpdates`.
  3. The host sends `anchorFromScene` in `anchorShared`.
  4. Every device renders with `worldFromScene = worldFromAnchor · anchorFromScene`.

  Shared anchors last only for the session; they are not persisted.
- **Transport:**
  - `GroupSessionMessenger` with reliable delivery for state, and an unreliable messenger (`deliveryMode: .unreliable`) for live point previews;
  - `GroupSessionJournal` for the initial `.tilt` snapshot;
  - size limits and delivery modes are measured in SPK-05.

| Message | Delivery | Payload | Rule |
|---|---|---|---|
| `hello` | reliable | protocol version, build, capabilities | Incompatible major version: refuse with an alert |
| `anchorShared` | reliable | anchor UUID, `anchorFromScene` (metres, RH) | from the host; re-sent on re-anchor |
| `snapshotOffer` | reliable + journal | attachment ID, revision, stroke count | late joiners load it as a new document generation |
| `strokeBegan` / `strokePoints` | unreliable | live ID, brush, color, size; ≤ 64 control points per message | preview only; may drop |
| `strokeCommitted` | reliable | `GlobalStrokeID(participant, seq)`, single-stroke `data.sketch` bytes, brush GUID, follower records | authoritative; the receiver re-stamps timestamps onto its own sketch clock (I2) |
| `strokesActivation` | reliable | `[(GlobalStrokeID, active, lamport)]` | erase, undo and redo of strokes; last writer wins per stroke by (lamport, participant) |
| `sceneUpdate` | reliable | environment preset, lights | last writer wins |
| `bye` | reliable | none | host re-election: lowest participant ID |

- **Undo:** each participant's `UndoStack` contains only its own commands.
  - Remote operations are applied as non-undoable model edits, with `origin = .remote`.
  - Local commands tolerate strokes changed remotely (invariant I6).
  - Undoing my erase of a peer's stroke sends `strokesActivation(active: true)` with a newer Lamport clock.
- **Codecs** live in StudioKit (`SharePlayProtocol`). They reuse `SketchBinary` single-stroke encoding and are unit-tested on the Mac.
- **Saving:** each participant can save the shared sketch locally, and it contains all strokes.

### 6.3 Icosa Gallery (public API, `https://api.icosa.gallery`, research/05 §8.1)

- **Browse:**
  - `GET /v1/assets?format=TILT&curated=true&orderBy=…&pageToken=…`, with keyword search;
  - detail via `GET /v1/assets/{asset}`;
  - download the `TILT` format root, import as a copy, and set `AssetId`/`SourceId` in the metadata.
- **Sign in** with the device code:
  1. The user opens icosa.gallery on another device and gets a code.
  2. They enter it in the Gallery window.
  3. `POST /v1/login/device_login?device_code=…` returns a JWT, which is stored in the Keychain (`kSecAttrAccessibleAfterFirstUnlock`).
  4. Expiry re-prompts.
- **Upload:** `POST /v1/users/me/assets`, multipart `files[]` = `.tilt` + GLB (§5.3) + `thumbnail.png`, plus `remixIds` (from `SourceId`) and `triangleCount`. License choice uses the API's license enum (VERIFY V26 for the update endpoint).
- **UGC safeguards** (App Review Guideline 1.2):
  - curated-only browsing by default;
  - per-asset **Report** (links to the Icosa report page);
  - a local block list by author;
  - a content filter toggle.
- **Network use** only happens after the user opens the Gallery. HTTPS uses default ATS.

---

## 7. Settings, onboarding, accessibility, localization, privacy, App Store

### 7.1 Settings window

| Section | Items | P |
|---|---|---|
| Hands and input | Handedness (right/left), grip mode (fist / two-hand pinch), pressure (constant / speed) | P0 |
| **Palette** | **Attachment: on wrist / pinned in space**, pinned behaviour (stay / follow me), reset pinned position, palette size (S/M/L) | P0 |
| Immersion | Default mode (Passthrough / Blend / Environment), remember per sketch, open Tilt Brush sketches in their environment, switch to Environment when picking one, use environment lighting in passthrough, hide system overlays while painting | P0 |
| Sound | Sound effects + volume, brush sounds | P0 |
| Saving | Save automatically, number of autosaves (3–10), storage (device / iCloud, P1), sync Media Library (P1) | P0 / P1 |
| Export | Default format, recenter, color fidelity | P1 |
| Help and about | Replay tutorial, gestures, acknowledgements (`NOTICE`, = `APP-ACK-01` in legal doc), privacy policy, version | P0 |

### 7.2 Onboarding

- **First launch:** Studio shows a Welcome card (no gate): "Paint with light in your room", with **Start painting** and **Open a sketch**.
- **Start painting:**
  1. Request authorization for hand tracking and world sensing (`ARKitSession.requestAuthorization`; VERIFY V27 for prompt timing inside a space).
  2. Open the space in `.passthrough`.
  3. The in-scene three-step tutorial runs (UI spec): pinch to paint, the palette, two-fist grab.
- **Completion** sets `onboardingCompletedVersion = 1`. Bumping the version re-shows changed steps only.
- **Authorization denied:** an explanatory card with **Open Settings**. If a PS VR2 or Muse is connected, painting still works.
- **Intro music:** TB first-run music (AUD-08, P1) plays at low volume during the Welcome card, unless sound effects are off.

### 7.3 Accessibility

- **Ornament parity** (§1.8): every in-scene action is reachable with VoiceOver, Switch Control, Dwell and Pointer Control. Each control has an `accessibilityLabel`, `accessibilityInputLabels` (voice), and a value for sliders.
- **Sketchbook items:**
  - label "<name>, edited <relative date>, <n> strokes", plus "in iCloud", "missing media" or "conflict" where they apply;
  - actions Open, Rename, Duplicate, Share, Delete as `accessibilityActions`.
- **Announcements** via `AccessibilityNotification.Announcement`: Saved, Undo <name>, mode changes, load progress milestones.
- **Dynamic Type** in all windows, with no truncation at AX5 in Settings and the Sketchbook (grid becomes a list).
- **Reduce Motion:**
  - no playback-on-load animation;
  - fades become cuts;
  - the pinned palette uses `fixed` follow;
  - the world-grab grid fade is shortened (renderer).
- **Color:** the system `ColorPicker` in the ornament is the accessible alternative to the Metal SV-H field. Swatch names (from `ContentKit`) are spoken.
- **Left-handed** mirrors every hand role, and the palette defaults to the right wrist.

### 7.4 Localization

- **String Catalogs:** `Localizable.xcstrings`, and `InfoPlist.xcstrings` for usage descriptions. Use `String(localized:)` and `LocalizedStringResource` everywhere. PlumeCore and StudioKit contain no UI strings.
- **Brush display names** use the key `brush.<guid>.name`, with the English Tilt Brush name as the fallback. Artists know them, so translation is optional per locale.
- **Palette labels** are rasterized from localized SwiftUI views (ADR 0008), and the atlas is rebuilt on locale change.
- **Languages:** English at M3. Launch locales are a product decision (open question Q6).
- **CI** runs a pseudo-localization (double-length, accented) XCUITest pass.

### 7.5 Privacy

- **No data collection, no analytics, no third-party SDKs.**
- Hand, world and accessory data never leave the device and are never written to disk. WorldAnchors are system-managed. Sketches contain only control points the user created.
- **Network** is used only for iCloud (the user's container) and, in P2, the Icosa Gallery after explicit sign-in.
- **Privacy manifest (`PrivacyInfo.xcprivacy`):**
  - `NSPrivacyTracking = false`;
  - no collected data types for P0/P1;
  - accessed APIs: UserDefaults `CA92.1`, file timestamp `C617.1` (and `3B52.1` for files the user picks), disk space `E174.1` (pre-save check), system boot time `35F9.1` (`SketchClock` uses `systemUptime`).
- **Icosa upload (P2)** may require declaring "Other User Content" in the App Store label (open question Q7).

### 7.6 Info.plist, capabilities, entitlements, document types

| Item | Value | When |
|---|---|---|
| `NSHandsTrackingUsageDescription`, `NSWorldSensingUsageDescription`, `NSAccessoryTrackingUsageDescription` | present in `project.yml` | P0 |
| `NSMicrophoneUsageDescription` | **remove until audio-reactive brushes ship** (P2) | now |
| `NSPhotoLibraryAddUsageDescription` | "Save snapshots of your sketches to Photos." | P1 (EXP-10) |
| `GCSupportsControllerUserInteraction`, `GCSupportedGameControllers` (`SpatialGamepad`) | present (VERIFY V28 key names) | P1 |
| `LSSupportsOpeningDocumentsInPlace`, `UIFileSharingEnabled` | YES | P0 |
| `CFBundleDocumentTypes` | Tilt Sketch, role Editor, rank Default | P0 |
| `UTImportedTypeDeclarations` | `.tilt`, conforms to `public.data` and `public.content` (never `public.zip-archive`); **MIME → `application/vnd.google-tiltbrush.tilt`** (`TiltFile.mimeType`; the current value is octet-stream). Identifier: keep `com.100visionapps.plume.tilt` but resolve at runtime with `UTType(filenameExtension: "tilt")` (VERIFY V29). | P0 |
| `ITSAppUsesNonExemptEncryption` | NO | P0 |
| `NSUbiquitousContainers` | `{iCloud.com.100visionapps.plume: {NSUbiquitousContainerIsDocumentScopePublic: YES, NSUbiquitousContainerName: Plume, NSUbiquitousContainerSupportedFolderLevels: Any}}` (VERIFY V30) | P1 |
| Entitlements, iCloud | `com.apple.developer.icloud-container-identifiers`, `com.apple.developer.icloud-services = [CloudDocuments]`, `com.apple.developer.ubiquity-container-identifiers` | P1 |
| Entitlement, Group Activities | `com.apple.developer.group-session` | P2 |
| Entitlement, memory | `com.apple.developer.kernel.increased-memory-limit` if available on visionOS (VERIFY V19) | P0 |
| App extension | `StoreDownloaderExtension` target for Apple-hosted asset packs (VERIFY V11) | P1 |
| Not used | `com.apple.developer.arkit.shared-coordinate-space.allow` (enterprise only) | n/a |

**App Store metadata:**
- category Graphics & Design (`LSApplicationCategoryType`, already set);
- age rating 4+, or 12+ once the Icosa UGC ships;
- privacy label "Data Not Collected";
- screenshots and preview per the content brief §7;
- descriptive Tilt Brush wording only (legal doc);
- review notes explaining hand-tracking use and that a sample sketch is in the Showcase.

---

## 8. Task breakdown

Estimates are ideal engineer-days. "RND", "INP"/"UI" and "CNT" name external dependencies owned by the renderer, input/UI and content specs. Test paths: **mac** = `swift test` in PlumeCore; **sim** = visionOS simulator (PlumeTests/PlumeUITests); **dev** = device.

| ID | Title | Est | Depends on | MS | Acceptance criteria | Test path |
|---|---|---|---|---|---|---|
| APP-01 | App target skeleton: `PlumeApp`, `SceneID`, Studio, `paint` ImmersiveSpace + CompositorLayer stub loop (clear color) | 1.5 | none | M0 | Builds with Xcode 26 on M4, Swift 6, no warnings; sim: Enter opens the space, Exit closes it | sim |
| APP-02 | PlumeCore targets `StudioKit`, `SketchExport` (Package.swift, `project.yml` products, scheme test targets) | 0.5 | none | M0 | `swift test` green on macOS 13 and M4; app links both | mac |
| APP-03 | `AppModel`, `Preferences` (UserDefaults), `AlertCenter`, `WindowRouter`, loggers | 1.5 | APP-01 | M0 | Prefs persist across relaunch; alert queue presents FIFO | sim |
| APP-04 | Render bridge: mailbox hookup, `LatestValue<SessionSnapshot>`, `RenderRequestQueue`, `EditIntent` stream, generation checks | 2 | MDL-04, APP-03, RND loop | M1 | Ordered drain on the render thread; stale intents dropped (fake renderer test); TSan clean | mac + sim |
| APP-05 | Lifecycle: `SpaceLifecycle` reducer (StudioKit) + wiring (open/dismiss results, `LayerRenderer.state`, `onDisappear`, last-scene exit rule) | 2 | APP-01, APP-04 | M1 | Every row of the §1.6 table unit-tested; sim open→paint→exit; device Crown press ends in `.closed` with a save | mac + sim + dev |
| APP-06 | Studio window v0: Home (New, Continue, recents), Enter/Exit, load progress | 1 | APP-05, SKB-02 | M1 | A fixture opens and renders in the space on device | sim + dev |
| APP-07 | `StudioSession`: intent loop, `PaintSettings`, interaction lock, status mirror | 2 | MDL-06, APP-04 | M2 | Undo ignored mid-stroke; status updates ≤ 1 frame after a batch | sim |
| APP-08 | Studio ornaments v1 + `PaletteAction` registry + **parity unit test** | 2 | APP-07 | M2 | Every `PaletteActionKind` has an ornament control with an accessibility label (test enumerates `allCases`) | mac + sim |
| APP-09 | Hand and world authorization flow, denied and unsupported states | 1 | APP-05 | M2 | Denied → card + Open Settings; granted → painting | dev |
| APP-10 | Background/foreground: app `scenePhase` flush, pause handling, tracking pause/resume, resync | 1 | APP-05, SKB-05 | M3 | Crown mid-stroke: stroke ends, file saved, reopen identical | dev |
| APP-11 | `AppError` catalog, presentation rules, in-scene toast bridge | 1 | APP-03, APP-04 | M3 | Each case localized; injected failures show the correct UI | mac + sim |
| APP-12 | Settings window (§7.1 P0 rows) + acknowledgements (`NOTICE`) (= `APP-ACK-01`) | 1.5 | APP-03 | M3 | All P0 settings persist and take effect; XCUITest | sim |
| APP-13 | Onboarding: Welcome card, tutorial gating, replay | 1 | APP-12, APP-09 | M3 | First launch shows Welcome; completion persisted | sim |
| APP-14 | Help window (gestures, shortcuts) | 0.5 | APP-01 | M3 | Opens from Studio and Settings | sim |
| APP-15 | Accessibility pass (§7.3) | 1.5 | APP-08, SKB-09 | M3 | Accessibility Inspector clean; VoiceOver walk-through on device | sim + dev |
| APP-16 | Localization infrastructure: catalogs, pseudo-locale scheme, brush name table, lint for hard-coded strings | 1 | APP-12 | M3 | Pseudo-loc run has no truncation in Studio, Sketchbook, Settings | sim |
| APP-17 | Info.plist/entitlement/privacy manifest updates (§7.5, §7.6 P0 rows) | 0.5 | APP-01 | M3 | Archive validates; privacy report generated | dev |
| APP-18 | `ImmersionMode` + `ImmersionController` + scene wiring; live switch, watchdog, close-and-reopen fallback with `GeometryCache` | 2 | APP-05, RND progressive/layered | M3 | All 6 transitions keep document, undo and selection; fallback measured < 2 s for a 1 M-vertex sketch | sim + dev |
| APP-19 | Mode-switch UI (ornament segment, palette intents), Crown amount and recenter handling, per-sketch persistence + precedence | 1.5 | APP-18, SKB-16 | M3 | Mode restored on reopen; TB file with an environment opens in Environment; amount persists | sim + dev |
| APP-20 | Environment picker (ornament grid, palette World-tab data, Studio section), switch-to-VR rule, download states | 1.5 | MDL-18, APP-21 | M3 | Pick → undoable switch; a pack-backed environment shows progress then appears | sim + dev |
| APP-21 | `ContentStore`: bundle and asset-catalog resolution, environment pinning and LRU, default palette, brush and UI icons | 2 | CNT ContentKit | M3 | All 15 environments and 85 icons resolve; default palette applied to new sketches | mac (manifest) + sim |
| APP-22 | Pinned palette state and settings + **palette on-device acceptance** (§9.3 D-PAL) | 1 | APP-12, UI palette | M3 | D-PAL checklist passes on device for wrist and pinned, hands and controllers | dev |
| APP-23 | Environment editor window (backdrop, fog, lights) | 2.5 | MDL-21, APP-20 | M4 | Edits undoable, live, saved, and reloaded in OB | sim + dev |
| APP-24 | Window placement, ornament polish, view-only mode, restoration rules | 1 | APP-08 | M4 | Secondary windows open beside Studio; Settings and Sketchbook don't auto-restore | sim |
| APP-25 | Pin to room: WorldAnchor create/restore, `placements.json`, re-anchor on grab release, recenter interplay | 2.5 | APP-05, SKB-16 | M4 | Pinned sketch reappears within 2 cm after relaunch; unpinned uses default placement | dev |
| APP-26 | On-demand environment asset packs (Managed Background Assets, ODR fallback) + app-size CI gate | 2 | APP-21, CNT | M4 | Thinned initial install ≤ 150 MB; an uninstalled pack downloads on pick | dev |
| APP-27 | Device performance and memory soak: budgets for §3.3 and §4.9 | 2 | MDL-07, SKB-11 | M4 | Budgets recorded; 60-minute session without memory growth | dev |
| APP-28 | Release hardening: metadata, privacy label, screenshots, entitlement audit, final-name wiring | 1 | M4 complete | M5 | Submission checklist signed off | dev |
| AUD-01 | `AudioDirector`: session (`.ambient`), engine, environment node, listener from head pose, interruptions | 1.5 | APP-04 | M3 | Sound follows head turn; survives interruption and route change | dev |
| AUD-02 | Brush audio fields in BrushKit (`BrushAudio`) + import script fields (with content agent) | 1 | CNT | M3 | All brushes with layers carry clips and parameters; test against upstream values | mac |
| AUD-03 | Brush loop layers: speed-driven volume and pitch, easing, spatialized at the tip (§1.11 port) | 2 | AUD-01, AUD-02 | M3 | Unit test of the layer-volume curve vs C# values; device: audible ramp with speed | mac + dev |
| AUD-04 | UI one-shots pool + sound map for palette, undo/redo, widgets, save, load | 1 | AUD-01, APP-08 | M3 | Every mapped event plays once; pool never starves (16 voices) | sim + dev |
| AUD-05 | World-grab one-shot + loop (scale-speed volume), recenter sound | 0.5 | AUD-01, INP world grab | M3 | Loop starts and stops with the grab; volume tracks scale speed | dev |
| AUD-06 | Audio settings (effects, brush sounds, volume), mute semantics | 0.5 | AUD-03, APP-12 | M3 | Mute stops all loops immediately | sim |
| AUD-07 | Device tuning: spatialization check (VERIFY V14), latency, CPU budget (< 3 % of a core) | 1 | AUD-03 | M4 | Measured report; no double spatialization | dev |
| AUD-08 | First-run intro music and sketch-loaded cue | 0.5 | AUD-01, APP-13 | M4 | Plays once, respects settings | sim |
| MDL-01 | IDs, `Stroke`, `StrokeTable`, `Layer`, `Widget`, `SceneState`, `Selection` | 2 | none | M1 | Sendable; `StrokeTable` alloc/purge/iterate tests | mac |
| MDL-02 | `DocumentImporter` (§2.4) | 2.5 | MDL-01 | M1 | All 36 fixtures import; counts match the TiltFormat decode; unknown GUIDs kept | mac |
| MDL-03 | `DocumentExporter` (§2.5), incl. IsGroupContinue table, selection bake, raw camera knots, `Plume` key | 2.5 | MDL-02, MDL-12 | M2 | Unedited fixtures: byte-identical `data.sketch`; 5 normalization cases pass; JSON-equivalent metadata | mac |
| MDL-04 | `SketchModel` class, mutators, batching, mailbox (overflow → reset), `AsyncStream` fan-out | 2 | MDL-01 | M1 | One batch per operation; mailbox order equals stream order | mac |
| MDL-05 | `SketchClock` + time-ordered insertion | 1 | MDL-04 | M2 | New strokes sort last; followers stay adjacent (I2) | mac |
| MDL-06 | `SketchCommand` + `UndoStack` (cascade, `discardIfNotMerged`, dispose, token) | 2 | MDL-04 | M2 | Spy-command tests for cascade and every dispose reason; undo-to-saved is clean | mac |
| MDL-07 | Undo budget: depth, retained bytes, trimming, memory-warning trim | 1.5 | MDL-06 | M3 | Budget never exceeded after any operation; purges emit `.strokesPurged` | mac |
| MDL-08 | `BrushStrokeCommand` + live commit (`ingestLiveStrokes`, followers merge, generation reject) | 1.5 | MDL-05, MDL-06 | M2 | Mirror pair = 1 undo; commit after document switch rejected | mac |
| MDL-09 | `EraseCommand` gesture merge | 1 | MDL-08 | M3 | One undo per eraser gesture | mac |
| MDL-10 | `MirrorVisibleCommand`, scene-pose commit, soft-dirty | 0.5 | MDL-06 | M3 | Soft-dirty saved at checkpoint, never alone at 60 s | mac |
| MDL-11 | `UndoManager` bridge + keyboard commands | 1 | MDL-06, APP-07 | M3 | ⌘Z/⇧⌘Z work with a keyboard in sim; menu names correct | sim |
| MDL-12 | TiltFormat per-stroke mask policy (preserve unedited, standard+layer otherwise) | 0.5 | none | M2 | Mixed edited/unedited round-trip test | mac |
| MDL-13 | Property and fuzz tests: random command sequences, invariants I1–I10, save/load equality | 2 | MDL-03, MDL-09 | M3 | 10 k seeded steps, zero failures | mac |
| MDL-18 | `SwitchEnvironmentCommand` (+ no-op detection, merge) | 1 | MDL-06 | M3 | Switch A→B→A merges to a no-op; saved in `EnvironmentPreset` | mac |
| MDL-14 | Selection model + `SelectCommand` + deselect bake + save-time bake | 2.5 | MDL-06 | M4 | TB merge rules covered; save with a selection equals save after deselect | mac |
| MDL-15 | `MoveWidgetCommand`, `HideWidgetCommand`, `DeleteSelectionCommand` | 2 | MDL-14 | M4 | Hand-change grab = 1 undo; toss-delete = 1 undo | mac |
| MDL-16 | `DuplicateSelectionCommand` (stamp) + `RepaintStrokesCommand` | 2 | MDL-15 | M4 | Stamp + moves = 1 undo; repaint gesture = 1 undo | mac |
| MDL-17 | Widget ↔ metadata re-merge (images, guides) + `CreateWidgetCommand` + `StencilsVisibleCommand` | 2 | MDL-02 | M4 | Image and guide fixtures round-trip with raw keys; redo-discard purges | mac |
| MDL-21 | `ModifyLight/Fog/SkyboxCommand` coalescing | 1 | MDL-18 | M4 | Slider drag = 1 undo | mac |
| MDL-19 | Layers (P2): commands, compaction, raw `LayerId` remap | 3 | MDL-14 | M5 | OB layer fixtures round-trip; deleted-layer save opens correctly in OB | mac + manual OB |
| MDL-20 | Typed camera paths (P2) in canvas space | 1.5 | MDL-03 | M5 | Knots round-trip to 1e-4 after a world grab | mac |
| SKB-01 | `SketchLibrary`: layout, README, naming, `_part`/`_previous` repair | 1 | APP-02 | M1 | Temp-dir tests for layout, collisions, repair | mac |
| SKB-02 | `SketchIO` load: off-main decode + import, progress, cancel | 1.5 | MDL-02, SKB-01 | M1 | `NeonPulseDense` loads off main; no main-thread hitch > 16 ms | mac + sim |
| SKB-03 | DEBUG fixture loader + UI-test launch arguments | 0.5 | SKB-02 | M1 | Compiled out of Release (checked by a build-setting test) | sim |
| SKB-04 | Atomic writer: zip and directory form, fsync, `replaceItemAt`, disk check, coordination, coalescing | 1.5 | MDL-03 | M2 | Kill-between-steps tests leave a valid file; directory form inherits | mac |
| SKB-05 | Save orchestration: Save, Save as new, checkpoints, 60 s idle, dirty UI, prompt mode | 1 | SKB-04, APP-07 | M2 | Every §4.2 trigger fires; nothing written when clean | sim |
| SKB-06 | Autosave ring + crash marker + restore prompt + failure disable | 1.5 | SKB-04 | M3 | 3 s debounce; 5-file ring; restore after a simulated crash | mac + sim |
| SKB-07 | Thumbnails: auto framing, render-thread capture, offscreen fallback, timeout reuse | 2 | SKB-05, RND offscreen | M3 | 512² thumbnail ≤ 300 ms on device; timeout keeps the previous one | sim + dev |
| SKB-08 | `SketchProbe` + `SketchbookIndexer` + cache + folder watching | 2 | SKB-01 | M3 | ≤ 4 reads per file; probe equals full decode for all fixtures; 200 sketches listed < 300 ms | mac |
| SKB-09 | Sketchbook window: grid, sort, open, rename, duplicate, delete → Recently Deleted, restore | 2.5 | SKB-08 | M3 | XCUITest flows (§9.2) pass | sim |
| SKB-10 | Open from Files/Share/"Open in": `onOpenURL`, `fileImporter` (+ folder form), security scope, Inbox | 1.5 | SKB-02, SKB-01 | M3 | Device: Files tap imports and opens; directory form imported | sim + dev |
| SKB-11 | Load limits: pre-flight estimate, soft/hard UX, complexity meter, hard-limit policy | 2 | SKB-02, MDL-07 | M3 | Synthetic 5 M-vertex sketch warns; 12 M refuses or opens simplified | mac + dev |
| SKB-16 | `Plume` private key (DocumentId, Immersion) + `placements.json` store | 0.5 | MDL-03 | M3 | Key round-trips; OB-stripped file gets a new ID | mac |
| SKB-12 | iCloud storage: container, `NSMetadataQuery`, download, migration, coordinated IO | 3 | SKB-09 | M4 | A sketch made on device appears in iCloud Drive on a Mac and back | dev |
| SKB-13 | iCloud conflicts: `NSFileVersion` sheet + `NSFilePresenter` | 2 | SKB-12 | M4 | Forced conflict resolves per choice with no data loss | dev |
| SKB-14 | Edit in place with security-scoped bookmarks + Recents | 1.5 | SKB-10 | M4 | Reopen via bookmark after relaunch; stale bookmark handled | dev |
| SKB-15 | Showcase section (asset pack, read-only, duplicate to edit) | 1 | SKB-09, APP-26 | M4 | Showcase items can't be overwritten | sim |
| EXP-01 | MiniZip 64-byte alignment (= ADR 0005 `EXP-USDZ-01`) | 0.5 | none | M4 | Every data offset % 64 == 0; `.tilt` output unchanged | mac |
| EXP-02 | Export collector: parallel regeneration, buckets, quantization, particle bake, axes, units, recenter | 2.5 | MDL-03, StrokeKit families | M4 | Deterministic buckets; bounding box in metres; winding test | mac |
| EXP-03 | USDA writer: prims, materials per blend mode, extents | 3 | EXP-02 | M4 | Golden USDA for `OneStroke.tilt`; `usdchecker` clean where available | mac |
| EXP-04 | USDZ packager + Quick Look validation (visionOS and iPhone) | 1.5 | EXP-01, EXP-03 | M4 | All PerfTest exports open in Quick Look; look checklist recorded | mac + dev |
| EXP-05 | GLB writer (TB conventions, `KHR_materials_unlit`, custom attributes, embedded textures) | 3 | EXP-02 | M4 | Khronos validator 0 errors; opens in Blender | mac |
| EXP-06 | Export UI: options, progress/cancel, `fileExporter`/ShareLink, Exports folder, Quick Look | 1.5 | EXP-04, EXP-05 | M4 | XCUITest export flow; Quick Look opens on device | sim + dev |
| EXP-07 | `.tilt` share (Transferable) + UTType/MIME fix | 0.5 | SKB-05 | M4 | AirDrop to a Mac produces a file OB opens | dev |
| EXP-08 | Reference images: PhotosPicker/fileImporter, Media Library ingest, HEIC→JPEG, spawn pose, widget | 2 | MDL-17, APP-04 | M4 | Image placed, saved, reloaded; OB desktop shows it | mac + dev |
| EXP-09 | Missing-media placeholders + Locate/relink | 1.5 | EXP-08 | M4 | Missing image metadata survives save; relink fixes all references | mac + sim |
| EXP-10 | In-app snapshot → Snapshots folder / Photos (add-only) | 1 | SKB-07 | M4 | PNG saved; permission prompt only for Photos | dev |
| EXP-11 | Model import (USDZ/OBJ via ModelIO), `ModelIndex`, placeholders (P2) | 3 | MDL-17, RND model pipeline | M5 | USDZ and OBJ render; missing model round-trips | mac + dev |
| EXP-12 | Self-contained `.tilt` with embedded media (P2) | 1.5 | EXP-09 | M5 | Extract on import; OB ignores the entries (manual) | mac + manual |
| EXP-13 | Own glTF/GLB model reader (P2) | 3 | EXP-11 | M5 | Khronos sample models (basic set) load | mac |
| SPK-05 | **Spike:** SharePlay with a CompositorLayer space: `supportsGroupImmersiveSpace`, shared WorldAnchor in a Metal app, messenger throughput/latency, journal limits | 2 | APP-05 | M4 | Written go/no-go with measured alignment (cm), latency (ms) and size limits | dev (2 devices) |
| SHR-01 | `PaintTogetherActivity`, session lifecycle, SystemCoordinator config, activation UI | 2 | SPK-05 | M5 | Two nearby devices join from the ornament | dev |
| SHR-02 | Shared WorldAnchor origin + alignment UX | 2 | SHR-01, APP-25 | M5 | Strokes coincide within the SPK-05 tolerance | dev |
| SHR-03 | Protocol and codecs (StudioKit) + versioning | 2 | MDL-08 | M5 | Round-trip and fuzz tests for every message | mac |
| SHR-04 | Initial sync via `GroupSessionJournal` | 1.5 | SHR-03, SHR-01 | M5 | A late joiner gets the full sketch | dev |
| SHR-05 | Live stroke streaming + commit + remote rendering hooks | 2.5 | SHR-03, SHR-01 | M5 | Peer preview latency within the SPK-05 target; commits identical on both | dev |
| SHR-06 | Remote activation (LWW), ownership, per-participant undo | 2 | SHR-05 | M5 | Concurrent erase and undo converge (mac simulation + device) | mac + dev |
| SHR-07 | Icosa browse/search/download | 2.5 | SKB-10 | M5 | Curated TILT assets import and open | sim |
| SHR-08 | Icosa device-code sign-in + Keychain | 1 | SHR-07 | M5 | Token stored; expiry re-prompts | sim |
| SHR-09 | Icosa upload (`.tilt` + GLB + thumbnail, license, remix) | 2 | SHR-08, EXP-05 | M5 | Uploaded asset visible on icosa.gallery | dev |
| SHR-10 | UGC safeguards + non-nearby participant UX | 1 | SHR-07, SHR-01 | M5 | Report and block work; remote joiner sees an explanation | sim |

**Count per milestone (97 tasks, 153.5 ideal days):**

| Milestone | Tasks | Ideal days | IDs |
|---|---|---|---|
| M0 | 3 | 3.5 | APP-01–03 |
| M1 | 9 | 14.5 | APP-04–06, MDL-01/02/04, SKB-01–03 |
| M2 | 10 | 15 | APP-07–09, MDL-03/05/06/08/12, SKB-04/05 |
| M3 | 32 | 41.5 | APP-10–22, AUD-01–06, MDL-07/09/10/11/13/18, SKB-06–11/16 |
| M4 | 27 | 47.5 | APP-23–27, AUD-07/08, MDL-14–17/21, SKB-12–15, EXP-01–10, SPK-05 |
| M5 | 16 | 31.5 | APP-28, MDL-19/20, EXP-11–13, SHR-01–10 |

MDL-18 and SKB-16 sit in M3, not M4, because environments and per-sketch immersion are now P0.

---
## 9. Test plan

### 9.1 Unit tests on the Mac (`swift test` in `Packages/PlumeCore`; fixtures via `#filePath`)

| Target | Tests |
|---|---|
| `SketchModelTests` | **Import/export round trip** over all 36 fixtures: model → document gives byte-identical `data.sketch` (I10) and JSON-equivalent metadata. Brush upgrade and downgrade pairs from the catalog supersede chain. Unknown GUID preserved. Layers created on demand. Group IDs preserved, and new IDs above the maximum of strokes and raw widgets. The 5-case IsGroupContinue table (§2.5). Raw camera-knot re-expression after a scene-pose change. Selection bake equals deselect-then-save. `Plume` key round-trip. |
| | **Undo:** spy commands record redo/undo/dispose calls. Cascade (A absorbs B, then C absorbs A). `discardIfNotMerged` → `.notMerged` without execution. Redo cleared → `.redoDiscarded`. Trim → `.historyTrimmed`. Depth and byte budgets. Lock blocks undo. Token clean after undo-to-saved. Merge restamps. |
| | **Commands:** for each P0/P1 command, redo then undo restores model equality, `needsSave` is as in the table, merge rules from §3.5 (including TB edge cases: a failed Move merge sets final; Select grabbing-group end finalizes), and disposal purges. |
| | **Change stream:** expected `SketchChange` per command; one batch per operation; mailbox FIFO equals `AsyncStream` order; overflow → `.reset`. |
| | **Property test (MDL-13):** a seeded `StatelessRng` drives 10 k random steps (stroke, erase, select, move, environment, undo, redo, save/load). Check I1–I9 after every step; save → load → compare active content. |
| `StudioKitTests` | `SpaceLifecycle`: every row of the §1.6 table plus illegal events (ignored, logged). Autosave scheduler on a virtual clock (3 s debounce, 60 s idle, interaction suppression). `SketchLibrary` naming and `_part`/`_previous` repair. **Atomic writer crash tests** (inject a failure after each step; the old file must stay valid and parse). `SketchProbe` equals the full decode on every fixture, and reads ≤ 4 ranges (counting file handle). Index invalidation. Conflict-resolution decision logic with fake `NSFileVersion` adapters. SharePlay codec round-trip, version negotiation, fuzz. Icosa JSON decoding fixtures. |
| `SketchExportTests` | Golden USDA for `OneStroke.tilt` (deterministic float formatting). USDZ: first entry is `.usda`, every data offset % 64 == 0, stored only. GLB: header and chunk alignment, accessor min/max, `extensionsUsed`, `GOOGLE_tilt_brush_material` GUIDs. Per-color split counts and quantization bound. Winding vs normals after reflection. Bounding box in metres; recenter puts min Y at 0. Optional on dev Macs: `usdchecker` and the Khronos glTF validator when installed. |
| `BrushKitTests` (AUD-02) | Audio fields decode; layer-volume curve against C# reference values. |
| `TiltFormatTests` (MDL-12) | Mixed preserve/standard mask policy. |

### 9.2 XCUITest flows (visionOS simulator)

Launch arguments, DEBUG only (SKB-03):
- `-PlumeUITestReset` clears the container;
- `-PlumeUITestSeedSketches <n>` copies fixtures into `Sketches/`;
- `-PlumeUITestReplay <name>` uses the D7 record/replay input source to paint scripted strokes;
- `-PlumeUITestOpenURL <path>` simulates `onOpenURL`;
- `-PlumeUITestCrashMarker` plants an autosave and a restore marker.

| Flow | Steps | Asserts |
|---|---|---|
| Launch → Welcome | reset; launch | Welcome card; Start painting and Open a sketch present |
| Enter and exit painting | New → space opens (Studio status "Painting") → Exit | status "Not painting"; no alert |
| Paint, undo, save | replay 3 strokes → Undo → Redo → Save | stroke-count label 3 → 2 → 3; Sketchbook shows the item with a thumbnail |
| Sketchbook open/rename/duplicate/delete/restore | seed 5 → open item 2 → rename "Garden" → duplicate → delete → Recently Deleted → restore | grid contents and names at each step; VoiceOver labels present |
| Open from Files | `-PlumeUITestOpenURL` with a fixture | imported copy opens; original untouched |
| Large-sketch warning | seed a synthetic 5 M-vertex sketch → open | soft alert; Cancel keeps Home |
| Crash restore | `-PlumeUITestCrashMarker` | restore prompt; Restore opens the sketch, marked dirty |
| Settings | toggle handedness, palette pinned, default immersion, sounds → relaunch | values persisted |
| Immersion switch | painting → Environment → Blend → Passthrough via ornament | status reflects each mode; stroke count unchanged (simulator supports progressive since visionOS 26, research/05 §1.8) |
| Environment pick | painting (Passthrough) → pick "Space" | mode becomes Environment; Undo restores the previous environment |
| Ornament parity | iterate the registry's accessibility identifiers | each control exists and is enabled when applicable |
| Export (P1) | export USDZ and GLB | files exist in `Exports/`; share sheet appears |
| Pseudo-localization | run Studio, Sketchbook, Settings in the pseudo locale | no truncated labels (snapshot attachment) |

### 9.3 Device checks (manual checklist per milestone; results go in `docs/test-reports/`)

- **M1:**
  - Load OneStroke and the 5 largest PerfTest fixtures; record time to first frame, time to `documentReady` and peak memory.
  - Visual check against PlumeLab.
- **M2:**
  - Paint 20 strokes with hands, undo/redo during and after strokes (blocked mid-stroke), save, relaunch, reopen.
  - Thumbnail present.
- **Lifecycle (M3):**
  - Crown press mid-stroke, Crown long-press (recenter), Control Center, closing the Studio window while painting.
  - Exit from the palette with no window open (Studio must reopen first).
  - Background for 5 minutes.

  In each case: no lost strokes, file saved, state restored.
- **Immersion (M3):**
  - All 6 mode transitions on a 1 M-vertex sketch: live or fallback, timing, undo and selection intact.
  - Progressive Crown range and amount persisted.
  - TB sketch with an environment opens in Environment.
  - Asset-pack environment download states (M4).
- **D-PAL palette (M3, APP-22):**
  1. Wrist palette appears ≤ 150 ms after raising the non-dominant hand and hides on fist.
  2. Every control works by gaze+pinch **and** by poke.
  3. Left-handed mirror.
  4. Pinned mode: placement, grab-move, lazy follow, reset, persistence across sessions.
  5. With PS VR2 (aim ray) and Muse + hand (P1).
  6. No accidental strokes from UI pinches (tracking-area rule).
  7. Every action is also reachable from the ornament with VoiceOver on.
- **Audio (M3/M4):**
  - brush layers ramp with speed and sit at the tip;
  - world-grab loop;
  - UI sounds;
  - no double spatialization (V14);
  - audio CPU < 3 %.
- **Memory (M4, APP-27):**
  - synthetic 3 M, 10 M and 12 M-vertex sketches;
  - 200-step undo history with large erases;
  - memory-warning simulation;
  - 60-minute soak.
- **iCloud (M4):** device ↔ Mac Files round-trip, forced conflict (offline edits on both), download-on-open.
- **Interop (each release):**
  - our saved files open in Open Brush desktop, Quest and TB 24;
  - OB layer, image and per-point-color fixtures open in Plume and round-trip;
  - USDZ in Quick Look on visionOS and iPhone;
  - GLB in Blender and the Icosa viewer.
- **SharePlay (SPK-05, M5):** two nearby devices, alignment error, latency, late join.

---

## 10. Risks, open questions, VERIFY register

### 10.1 Risks (ranked)

| # | Risk | Impact | Mitigation |
|---|---|---|---|
| R1 | **Immersive lifecycle and live immersion switching with a CompositorLayer** behave differently from the docs: `scenePhase` unreliable, last-scene dismissal blocked, live style change needing a new layer (V3, V7) | Lost strokes or lost session state on Crown press, switch or close | `LayerRenderer.state` as the source of truth; checkpoint saves on every exit path plus the autosave ring; layered + stencil configuration from the start; state-preserving close-and-reopen fallback with `GeometryCache`; device lifecycle checklist from M1 |
| R2 | **Main ↔ render-thread consistency and device memory** for large sketches: live-stroke adoption, stale generations, undo retention, 10 M-vertex files | Ghost strokes, crashes, jetsam | Generation-tagged intents and changes; deterministic regeneration fallback (D9); retained-byte undo budget with `historyTrimmed` purge; GPU eviction of inactive strokes; pre-flight limits; property tests (MDL-13); APP-27 soak |
| R3 | **The hand palette is unreliable on the headset** (tracking, system gesture conflicts, PS VR2 disabling hands) | Core actions unreachable | Enforced ornament parity (APP-08 test), pinned palette mode, D-PAL device checklist as an M3 exit criterion |
| R4 | **USDZ fidelity and size**: no vertex color in Quick Look, additive brushes degraded, huge USDA text | Poor "opens in Quick Look on iPhone" proof point | Per-color split + quantization, `inputs:scale` tinting (V21), size warning and GLB alternative, USDKit when the target moves to 27 |
| R5 | SharePlay with CompositorServices is unproven, and Personas are unavailable | P2 co-painting slips | SPK-05 go/no-go before SHR work; nearby-only scope |
| R6 | iCloud coordination deadlocks and conflict UX | Data loss or hangs | All coordinated IO off main in `SketchIO`; presenter-driven conflict sheet; P1 gate behind on-device tests |
| R7 | App size and asset packs (Managed Background Assets is new in visionOS 26) | Install size over budget or environments missing | Bundle 4 environments; CI size gate; ODR fallback (V11) |
| R8 | Open Brush drift: unknown keys stripped (`Plume` lost), layer and raw-widget semantics | Lost Plume settings; broken OB widgets after our edits | Raw preservation, no group remap, `LayerId` remap only on our own layer deletes, interop checklist each release |
| R9 | Audio double spatialization or CPU cost | Disorienting audio, frame drops | AUD-07 measurement; fallback to non-head-tracked listener; voice caps |
| R10 | Icosa UGC and privacy review | Review rejection | Curated default, report and block, privacy label decision (Q7) |

### 10.2 Open questions

- **Q1** Save to the sketch file automatically by default (this spec), or keep TB's explicit Save with only the autosave ring?
- **Q2** Thumbnail size 512² (this spec) or TB's 256² for maximum compatibility?
- **Q3** Accept the deviation of not remapping group IDs (§2.5 step 5)?
- **Q4** Erase and repaint undo per gesture (this spec) or per frame (TB)?
- **Q5** Open TB/OB sketches in Environment mode by default (`openTiltBrushSketchesInEnvironment = true`)?
- **Q6** Which launch locales beyond English?
- **Q7** Icosa upload: App Store privacy label category, and whether to gate behind a 12+ rating.
- **Q8** Final UTType identifier for `.tilt`: our imported `com.100visionapps.plume.tilt`, or a community identifier shared with Open Brush?
- **Q9** Should single-layer TB files gain an OB `Layers` key on save? This spec says no.
- **Q10** Where do Recently Deleted items live for iCloud storage: the iCloud folder (synced) or local only?

### 10.3 VERIFY register

| ID | What to verify | Owner task |
|---|---|---|
| V1 | `CompositorLayer` render-closure isolation on visionOS 26 and starting the loop on a `TaskExecutor` | APP-01 |
| V2 | `onWorldRecenter(action:)` parameter type and delivery in a Metal space | APP-19 |
| V3 | Changing `immersionStyle(selection:)` while a CompositorLayer space is open (no layer re-creation; layered + stencil configuration valid for all three styles) | APP-18 |
| V4 | `restorationBehavior` / `defaultLaunchBehavior` availability on visionOS 26 | APP-24 |
| V5 | `WindowPlacement.Position.utilityPanel`, `.leading`, `.trailing` on visionOS 26 | APP-24 |
| V6 | Calling a stored `OpenWindowAction` when no window is open; fallback `UIApplication.requestSceneSessionActivation` | APP-05 |
| V7 | Order of `LayerRenderer.state` changes vs. `onDisappear` on Crown press, Home and Control Center; immersive `scenePhase` reliability | APP-05 |
| V8 | Background execution time (`beginBackgroundTask`) on visionOS | APP-10 |
| V9 | `.progressive(_:initialAmount:)` signature; `ImmersionChangeContext` amount property | APP-19 |
| V10 | `immersiveEnvironmentBehavior` coexistence of a `.mixed` Metal space with system Environments | APP-19 |
| V11 | Managed Background Assets (`AssetPackManager`, `StoreDownloaderExtension`) on visionOS 26 and TestFlight; ODR fallback status | APP-26 |
| V12 | Upstream source values: default palette, pointer `m_BrushAudioPitchVelocityRange`, `AudioManager` gains | APP-21, AUD-02 |
| V13 | Real thinned sizes after the content import | APP-26 |
| V14 | `AVAudioEnvironmentNode` listener vs. system head-tracked spatial audio on visionOS | AUD-07 |
| V15 | Undo budget (200 / 192 MB) and load budgets (3 M / 10 M vertices) on device | APP-27 |
| V16 | `commands` / `CommandGroup(replacing: .undoRedo)` and keyboard shortcuts on visionOS 26 | MDL-11 |
| V17 | Open Brush sketchbook rendering of 512² thumbnails | SKB-07 |
| V18 | Bookmark creation and implicit security scope on visionOS | SKB-14 |
| V19 | `os_proc_available_memory()` and the increased-memory-limit entitlement on visionOS | SKB-11 |
| V20 | Open Brush ignores the `Plume` metadata key and extra zip entries | SKB-16, EXP-12 |
| V21 | Quick Look / RealityKit support for `UsdUVTexture inputs:scale`, `opacityThreshold`, `string inputs:varname` | EXP-04 |
| V22 | RealityKit per-mesh vertex limits in USDZ | EXP-04 |
| V23 | Icosa viewer handling of `_TB_UV0`/`_TB_UV1` and `TEXCOORD_0` | EXP-05 |
| V24 | `PreviewApplication.open` while our Full Space is open | EXP-06 |
| V25 | ModelIO import of USD `metersPerUnit` | EXP-11 |
| V26 | Icosa license/update endpoint for uploads | SHR-09 |
| V27 | ARKit authorization prompt timing when providers start inside an immersive space | APP-09 |
| V28 | Info.plist keys for spatial gamepad and stylus | APP-17 |
| V29 | System or other-app UTType declarations for `.tilt`; `LSHandlerRank` behaviour | EXP-07 |
| V30 | `NSUbiquitousContainers` visibility in Files on visionOS; `NSMetadataQuery` behaviour | SKB-12 |
| V31 | `supportsGroupImmersiveSpace` with CompositorLayer; shared WorldAnchor delivery in a Metal app; `GroupSessionMessenger` unreliable delivery and size limits; `GroupSessionJournal` limits | SPK-05 |
