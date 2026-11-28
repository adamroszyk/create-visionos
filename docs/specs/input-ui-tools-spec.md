# Plume: input, in-scene UI and painting tools (implementation spec)

| | |
|---|---|
| Status | Draft v0.1, 2026-10-09 |
| Scope | Input sources and routing, the Metal palette and UI toolkit, palette robustness on device, immersion-mode switching (input/UI side), painting tools, world manipulation |
| Settled inputs | [CONTEXT](../CONTEXT.md) D1–D10, ADR 0003 (canvas space), ADR 0007 (InputFrame), ADR 0008 (Metal palette + SwiftUI) |
| Research | [04 interaction/UI](../research/04-interaction-ui.md), [05 platform](../research/05-platform-research.md) §1.5, §1.7, §1.8, §3, §4 |
| Requirements | [PRD](../01-prd.md) FR-PNT-*, FR-WLD-*, FR-INP-*, FR-EDT-*, FR-APP-*, NFR-02, NFR-07 |
| Upstream | `../TiltBrush/Assets/Scripts/` (cited as `File.cs:line`) |

## 0. Conventions used in this spec

- **Spaces** follow CONTEXT: `world*` = visionOS right-handed, meters (ARKit, CompositorServices). `canvas*` = Unity left-handed, Tilt Brush units (1 unit = 1 dm). `scene*` = canvas convention, parent of canvases. Tilt Brush's own "room/pointer space" (`_RS`, `_PS`) is called **pointer space** here (left-handed, dm) to avoid clashing with Plume's `room`/`world`.
- **Module rule.** Every module is single-space: PlumeInput and PlumeUI are world-space, PlumeTools is canvas-space. Conversion happens only in PlumeRender's `SceneGraph` (`CanvasMapping`) and in the app's input adapters, as CONTEXT requires.
- **VERIFY(...)** marks an Apple API detail or behaviour that must be confirmed on Xcode 26 or a device. Each one maps to a spike or task in §9.
- **DEV-n** marks a deliberate deviation from Tilt Brush semantics (listed in §11.3).
- Priorities: **P0** = MVP (M3), **P1** = M4 Beta, **P2** = post-1.0.

---

## 1. Architecture

### 1.1 Threads and actors

| Context | Owns | Talks to the render thread via |
|---|---|---|
| **Main actor** | SwiftUI scenes, `CompositorLayer` setup, `LayerRenderer.onSpatialEvent` callback (delivered on main, research 05 §1.5), GameController connect/disconnect notifications, Studio window + ornament, `ImmersionController`, atlas rasterization (`ImageRenderer` is main-actor) | Lock-free SPSC rings: `SpatialEventRing`, `PaletteActionRing`, `DeviceChangeRing`; atomic swap of immutable `UIAtlas` |
| **ARKit (system threads)** | `ARKitSession` running `WorldTrackingProvider`, `HandTrackingProvider`, `AccessoryTrackingProvider` | Nothing pushed. The render thread *pulls* `queryDeviceAnchor`, `handAnchors(at:)`, `latestAnchors` / `predictAnchor(for:at:)`. `handAnchors(at:)` is documented as not thread-safe, so the render thread is its only caller. |
| **GameController** | `GCStylus` / `GCController` objects | After discovery the render thread becomes the **exclusive** user of each device's `GCDevicePhysicalInput` (documented as callable from any single thread) and polls `nextInputState()` and `inputState(forSpatialAccessoryAnchorTimestamp:)`. Fallback if a value is only available through `GCPhysicalInputProfile` (PS VR2 analog trigger, research note): `valueChangedHandler` on a private serial `gcQueue` writes an `AnalogLatch` (seqlock). VERIFY(PS VR2 analog trigger through `GCControllerLiveInput`). |
| **Render thread** (one per open immersive space, never main) | `InputRouter`, `UISystem`, `ToolSystem` (+ `PointerManager`, live `BaseBrush`es), `WorldGrab`, `SketchDocument` (model + undo stack), renderer | Publishes `PaletteMirror` snapshots to main at ≤ 10 Hz and `AudioEvent`s to the audio engine through SPSC rings |
| **Audio** | `AVAudioEngine` + `AVAudioEnvironmentNode` | Drains `AudioEventRing` on its render callback timer (§4.7) |

### 1.2 Per-frame timeline (render thread)

1. `frame = layerRenderer.queryNextFrame()`; `frame.startUpdate()`.
2. **Non-latency work:** drain `PaletteActionRing` (ornament commands), `DeviceChangeRing`, settings changes; apply deferred model work (batch rebuilds after undo, BVH refits); `frame.endUpdate()`.
3. `timing = frame.predictTiming()`; `LayerRenderer.Clock().wait(until: timing.optimalInputTime)`.
4. `frame.startSubmission()`; `drawables = frame.queryDrawables()`.
5. `tAnchor = drawables[0].frameTiming.trackableAnchorTime`, `tPresent = drawables[0].frameTiming.presentationTime`, both converted with `LayerRenderer.Clock.Instant.epoch.duration(to:).timeInterval` (WWDC24-10092 pattern; VERIFY(exact property path on 26)).
6. **Input stage** (§1.5.6): sources sample at `tAnchor`, head pose at `tPresent`; `InputRouter.route` → `InputFrame`; then `UISystem.update` → `ToolSystem.update` (canvas-space `ToolFrame`) → `WorldGrab.update`. All claims are resolved in this order.
7. Encode: strokes, live stroke(s), UI pass with tracking areas per drawable (§4.5), present, `frame.endSubmission()`.

Latency-critical input is sampled after `optimalInputTime` (step 6). Only the live stroke is generated on this path; anything heavy is deferred to step 2 of the next frame.

### 1.3 Data flow

```
 MAIN ACTOR                                   GC devices (polled)      ARKit (pulled)
 ┌────────────────────────────────────────┐   ┌──────────────────┐     ┌───────────────────────────┐
 │ LayerRenderer.onSpatialEvent           │   │ GCStylus.input   │     │ WorldTrackingProvider     │
 │  └ SpatialEventProducer ──► Spatial-   │   │ GCController.input│    │ HandTrackingProvider      │
 │      Event → SpatialEventSample  Event-│   │ (+ gcQueue latch  │    │ AccessoryTrackingProvider │
 │                                  Ring ─┼─┐ │  fallback)        │    └─────┬───────┬────────┬────┘
 │ GC connect/disconnect ─► DeviceChange-─┼─┤ └────────┬─────────┘          │       │        │
 │ Studio ornament ───────► PaletteAction-┼─┤          │ poll                │query  │handAn- │predict-
 │ ImmersionController ◄── onImmersionChange│          │                     │Device │chors   │Anchor
 └────────────────────────────────────────┘ │ SPSC     │                     │Anchor │(at:)   │(for:at:)
 ┌──────────────────────────── RENDER THREAD ▼──────────▼─────────────────────▼───────▼────────▼──────┐
 │  SpatialEventSource   AccessoryInputSource   HandInputSource      head pose @ tPresent            │
 │          └──────────────────┬──────────────────────┘                                              │
 │                    RawInput @ tAnchor ──────────────────────────► InputRecorder (raw level, opt.)  │
 │                             ▼                                                                      │
 │   ReplayInputSource ──► InputRouter  (profile, gesture detectors, UI arbitration, eat/claims)      │
 │     (replaces route)        ▼                                                                      │
 │                     InputFrame (world, RH, m) ──────────────────► InputRecorder (frame level)      │
 │                             ▼                                                                      │
 │   UISystem: palette, radial, gizmo hits ─ claims UI presses ─► PaletteActions ─► ToolSystem/model  │
 │                             ▼                                                                      │
 │   CanvasMapping ─► ToolFrame (canvas, LH, dm) ─► ToolSystem ─► PointerManager ─► live BaseBrush    │
 │                                                       └─► SketchCommand ─► SketchDocument (undo)   │
 │                             ▼                                                                      │
 │   WorldGrab (world) ─► worldFromScene ─► SceneGraph ─► Renderer (+ UI pass + tracking areas)       │
 │                                                                                                    │
 │   ──► AudioEventRing ─► audio engine      ──► PaletteMirror snapshot (10 Hz) ─► main / ornament    │
 └────────────────────────────────────────────────────────────────────────────────────────────────────┘
```

### 1.4 Module placement and changes to existing code

| Module | Space | New or changed content |
|---|---|---|
| **PlumeInput** (exists, PlumeCore) | world | `InputFrame` v2, `RawInput`, `SpatialEventSample`, `AccessorySample`, `InputSource` protocol, `InputRouter`, `InputClaims`, `InputClock`, `InputSettings`, `InputTuning`, `ReplayInputSource`, `InputRecorder`, `WorldGrab` state machine |
| **PlumeUI** (new PlumeCore target; deps PlumeMath, PlumeInput) | world | UI node tree, layout, hit-testing, interaction state machine, palette model, **palette anchoring/latch/visibility state machines** (§5), radial menu model, `HandFixtures` test helpers |
| **PlumeTools** (new PlumeCore target; deps PlumeMath, PlumeInput (enums only), BrushKit, StrokeKit, SketchModel, TiltFormat) | canvas | `ToolFrame`, `Tool` protocol, `ToolSystem`, `Pointer` / `PointerManager` ports, symmetry, straight edge (`ParametricStrokeCreator` ports), stencil math, `StrokeBVH`, all tools |
| **PlumeRender** | both (the bridge) | `SceneGraph` + `CanvasMapping`, `ToolFrameBuilder`, UI render pass, tracking-area registration, atlas upload, ground grid, rendered hands (§6) |
| **App/Plume** | both | Device sources, `SPSCRing`, `AtlasBuilder` (SwiftUI `ImageRenderer`), audio service, Studio window + ornament, `ImmersionController`, haptics service |
| **PlumeLab** (macOS) | both | `SimulatedHandsSource` (mouse/keyboard → `HandPose`) to drive the real palette and tools (§5.7) |

Changes to existing PlumeInput files:

| File | Change |
|---|---|
| `InputFrame.swift` | Add the fields in §1.5.1; make `InputFrame`, `RolePose`, `UIRay`, `UIEvent` `Codable`; normalize `trackingAreaID == 0` to `nil`; replace `activationClaimedByUI` with `InputClaims` (keep as a deprecated shim for one release). Add `ImmersionMode`. |
| `HandPose.swift` | `Codable`. Add `palmNormal` (sign-corrected by chirality), `handForward` (wrist→middle knuckle), `lateral` (little→index knuckle), optional `indexTipDirection`. `curl` thresholds move to `InputTuning`. |
| `GestureDetectors.swift` | Add `engagedAt` (time the engage threshold was first crossed, used for pre-roll); add `PhaseTracker` for externally driven phases (system pinch, buttons) with the same dropout-grace semantics; add `forceCancel()`. Keep the fist-suppressed-while-pinching rule. |
| `HandBrushEstimator.swift` | History becomes a fixed ring (≥ 24 samples) storing raw and filtered poses; add `pose(at:)` (lerp/slerp), `preRoll(from:to:)`; clamp predicted displacement (≤ 2 cm per frame vs the previous sample); per-profile filter presets from `InputTuning`. |
| `OneEuroFilter.swift` | `reset(to:)`; presets loaded from `InputTuning` (defaults unchanged). |
| `TwoHandTransform.swift` | Math unchanged. `WorldGrabController` is wrapped by the `WorldGrab` state machine (§8); keep it as the inner math helper. |
| `PlumeMath/TrTransform.swift` | Add `Codable` (`[tx,ty,tz, qx,qy,qz,qw, s]` array encoding). |

### 1.5 API sketches

#### 1.5.1 Value types (PlumeInput)

```swift
public enum ImmersionMode: String, Sendable, Codable { case mixed, progressive, full }

public struct RawInput: Sendable, Codable {
  public var time: Double                 // trackable-anchor time, InputClock seconds (mach-absolute based)
  public var presentationTime: Double
  public var head: TrTransform?           // world_from_device at presentationTime
  public var left: HandPose?, right: HandPose?
  public var spatialEvents: [SpatialEventSample] = []
  public var spatialEventOverflow = false // ring overflowed since last frame → router cancels all
  public var accessories: [AccessorySample] = []
}

public struct SpatialEventSample: Sendable, Codable, Equatable {
  public enum Kind: UInt8, Sendable, Codable { case indirectPinch, directPinch, pointer, touch, pencil }
  public enum Phase: UInt8, Sendable, Codable { case active, ended, cancelled }
  public var seq: UInt32                  // stable for the event's lifetime (mapped from Event.ID on main)
  public var kind: Kind
  public var phase: Phase
  public var chirality: Chirality?        // VERIFY(populated for layer events) SPK-04
  public var timestamp: Double            // InputClock seconds; VERIFY(time base) SPK-04
  public var trackingArea: UInt64         // Identifier.rawValue; 0 = no area (Apple sample checks id != 0)
  public var rayOrigin: Vec3?, rayDirection: Vec3?   // selectionRay, world meters; VERIFY(space) SPK-04
  public var devicePose: TrTransform?     // inputDevicePose.pose3D; VERIFY(available for layer events)
  public var location3D: Vec3?
}

public struct AccessorySample: Sendable, Codable {
  public enum Kind: UInt8, Sendable, Codable { case muse, psvr2, other }
  public var id: UUID
  public var kind: Kind
  public var held: Chirality?             // AccessoryAnchor.heldChirality
  public var isTracked: Bool
  public var aim: TrTransform?            // world; Muse "aim" or "tip" (release note 152335557)
  public var grip: TrTransform?           // PS VR2 only
  public var velocity: Vec3               // anchor-local m/s (as ARKit reports)
  public var buttons: AccessoryButtons    // pressed bits + analog values aligned to `time`
  public var edges: [ButtonEdge]          // press/release edges drained since last frame
}
```

`InputFrame` v2 keeps every existing field and adds:

```swift
extension InputFrame {   // stored properties, shown as an extension for brevity
  var frameIndex: UInt64
  var presentationTime: Double
  var immersion: ImmersionMode
  var head: RolePose                       // device anchor at presentation time
  var activateSource: ActivateSource       // .systemPinch(seq) .customPinch .stylusTip .stylusAir .trigger .simPointer
  var activateEngagedAt: Double?           // start of the physical gesture, for pre-roll (§3.2)
  var selectionRay: UIRay?                 // gaze ray of the activating pinch (remote dropper, §7)
  var wandActivate: GesturePhase           // non-dominant pinch not on UI: snap / context (P1)
  var brushAltActivate: GesturePhase       // dominant middle pinch: size gesture, radial (P1)
  var brushAimRay: UIRay?                  // controllers / Muse aim; nil for hands
  var brushVelocity: Vec3                  // world m/s (speed→pressure, toss)
  var leftHand: HandPose?, rightHand: HandPose?   // for palette, poke, rendered hands
  var pokeTip: Vec3?                       // dominant index tip, nil if untracked
  var trackingLost: Set<ControllerRole>    // role pose untracked beyond grace this frame
}
```

#### 1.5.2 Source protocol

```swift
/// Render-thread confined. `sample` must not block, allocate per call in steady state, or take locks.
public protocol InputSource: AnyObject {
  var name: String { get }
  func sample(at time: Double, into raw: inout RawInput)
}
```

#### 1.5.3 HandInputSource (app target)

```swift
final class HandInputSource: InputSource {
  let name = "hands"
  private let provider: HandTrackingProvider       // run by TrackingService's ARKitSession
  init(provider: HandTrackingProvider) { self.provider = provider }

  func sample(at t: Double, into raw: inout RawInput) {
    guard provider.state == .running else { return }
    // final func handAnchors(at timestamp: TimeInterval) -> (leftHand: HandAnchor?, rightHand: HandAnchor?)
    let (l, r) = provider.handAnchors(at: t)        // only caller: this thread
    raw.left = l.map(HandPose.init(anchor:))
    raw.right = r.map(HandPose.init(anchor:))
  }
}

extension HandPose {
  /// joints[j] = (originFromAnchorTransform * skeleton.joint(name).anchorFromJointTransform).translation
  /// trackedJoints = joints with isTracked; isTracked = anchor.isTracked;
  /// wristOrientation from the wrist joint transform. ARKit names map 1:1 to `HandJoint`
  /// (.indexFingerTip → .indexTip, ...). Joints flagged untracked keep their plausible
  /// transform in `joints` (release note 152100522) but are excluded by the subscript.
  init(anchor: HandAnchor) { /* ... */ }
}
```

#### 1.5.4 SpatialEventSource (app target): main thread → render thread, lock-free

```swift
import Synchronization

/// Single-producer single-consumer ring. Elements are POD (no class references).
final class SPSCRing<Element>: @unchecked Sendable {
  private let mask: Int
  private let slots: UnsafeMutablePointer<Element>
  private let head = Atomic<Int>(0)      // written by producer only
  private let tail = Atomic<Int>(0)      // written by consumer only
  let dropped = Atomic<Int>(0)

  init(capacityPowerOfTwo: Int, zero: Element) { /* allocate + initialize */ }

  @discardableResult func push(_ e: Element) -> Bool {          // producer thread only
    let h = head.load(ordering: .relaxed)
    guard h - tail.load(ordering: .acquiring) <= mask else { dropped.add(1, ordering: .relaxed); return false }
    slots[h & mask] = e
    head.store(h + 1, ordering: .releasing)
    return true
  }

  func drain(_ body: (Element) -> Void) {                        // consumer thread only
    let t = tail.load(ordering: .relaxed), h = head.load(ordering: .acquiring)
    for i in t ..< h { body(slots[i & mask]) }
    tail.store(h, ordering: .releasing)
  }
}

@MainActor final class SpatialEventProducer {
  let ring = SPSCRing<SpatialEventSample>(capacityPowerOfTwo: 256, zero: .zero)
  private var seqByID: [SpatialEventCollection.Event.ID: UInt32] = [:]
  private var nextSeq: UInt32 = 1

  func attach(to renderer: LayerRenderer) {
    renderer.onSpatialEvent = { [weak self] events in self?.handle(events) }   // main thread
  }
  private func handle(_ events: SpatialEventCollection) {
    for e in events {
      let seq = seqByID[e.id] ?? { defer { nextSeq &+= 1 }; seqByID[e.id] = nextSeq; return nextSeq }()
      ring.push(SpatialEventSample(e, seq: seq, clock: InputClock.shared))
      if e.phase != .active { seqByID[e.id] = nil }
    }
  }
}

final class SpatialEventSource: InputSource {      // consumer half, render thread
  let name = "spatialEvents"
  private let ring: SPSCRing<SpatialEventSample>
  private var lastDropped = 0
  func sample(at t: Double, into raw: inout RawInput) {
    ring.drain { raw.spatialEvents.append($0) }    // order preserved; router coalesces .active per seq
    let d = ring.dropped.load(ordering: .relaxed)
    raw.spatialEventOverflow = d != lastDropped; lastDropped = d
  }
}
```

Rules: `.active` updates for the same `seq` within one frame are coalesced to the last pose, but a `began` (first sighting) and an `ended`/`cancelled` are never dropped. On overflow (render thread stalled, e.g. backgrounded), the router cancels every open spatial interaction. Capacity 256 covers ~3 s of events.

#### 1.5.5 AccessoryInputSource (Muse and PS VR2, app target)

```swift
final class AccessoryInputSource: InputSource {
  let name = "accessories"
  private let provider: AccessoryTrackingProvider       // init(accessories:), updateAccessories(_:) async throws
  private var devices: [UUID: TrackedDevice] = [:]      // render-thread owned after hand-off
  private let changes: SPSCRing<DeviceChange>           // from main: added(Accessory, GCDevice) / removed(UUID)

  /// Main actor: observe GCStylus.styli + DidConnect/DidDisconnect and GCController with
  /// productCategory == GCProductCategorySpatialController; build `try await Accessory(device:)`;
  /// call `provider.updateAccessories(all)`; push DeviceChange. Disconnect comes from GC
  /// notifications because anchor removal is not signalled (release note 155822320).
  @MainActor func start() async { /* ... */ }

  func sample(at t: Double, into raw: inout RawInput) {
    changes.drain(apply)                                 // set input.inputStateQueueDepth = 32 on add
    for anchor in provider.latestAnchors {
      guard let a = provider.predictAnchor(for: anchor, at: t), let dev = devices[a.accessory.id] else { continue }
      var edges: [ButtonEdge] = []
      while let s = dev.input.nextInputState() { edges += dev.mapper.edges(s) }      // button edges, never lost
      let aligned = dev.input.inputState(forSpatialAccessoryAnchorTimestamp: t)     // analog values at pose time
      raw.accessories.append(AccessorySample(
        id: a.accessory.id, kind: dev.kind, held: a.heldChirality.map(Chirality.init), isTracked: a.isTracked,
        aim: pose(a, dev.aimLocation),              // .aim, or "tip" for GCStylus; probe both at connect
        grip: dev.kind == .psvr2 ? pose(a, .grip) : nil,
        velocity: a.velocity, buttons: dev.mapper.values(aligned), edges: edges))
    }
  }

  /// world_from_location = a.coordinateSpace(for:correction:).ancestorFromSpaceTransformFloat()
  /// VERIFY(correction .none vs rendered for painting vs cursor; ancestor == world origin) INP-21
  private func pose(_ a: AccessoryAnchor, _ loc: Accessory.LocationName) -> TrTransform? { /* ... */ }
}
```

Device mappers: `MuseMapper` reads `.stylusTip`, `.stylusPrimaryButton`, `.stylusSecondaryButton` (`pressedInput.value`, `.isPressed`; names confirmed in the `GCStylus` docs). `PSVR2Mapper` is built from an on-device enumeration of element aliases (INP-23); trigger and grip analog, stick axes, face buttons, stick clicks. VERIFY(PS VR2 element names; trigger analog via live input vs `GCPhysicalInputProfile`). Haptics: `device.haptics?.createEngine(withLocality: .default)` → `CHHapticEngine` owned by `HapticsService` (INP-25).

#### 1.5.6 InputRouter and the input stage

```swift
public final class InputRouter {                        // PlumeInput, render-thread confined
  public var settings: InputSettings                     // handedness, gripMode (.fist/.twoHandPinch),
                                                         // pressureMode (.constant/.speed), paintTrigger
                                                         // (.systemPinch/.customPinch, from SPK-01), palette side
  public var tuning: InputTuning                         // thresholds, filters, windows (JSON, INP-16)
  public private(set) var profile: InputProfile = .hands
  public private(set) var claims = InputClaims()

  public init(settings: InputSettings, tuning: InputTuning)
  public func route(_ raw: RawInput) -> InputFrame       // profile selection + mapping + detectors
  public func preRoll(from t0: Double, to t1: Double) -> [TimedPose]   // world, brush role
  public func eat(_ c: InputChannel)                     // TB Eat*Input
  public func commit(_ claims: InputClaims, frame: InputFrame)          // end of input stage
  public func resetForImmersionChange()                  // §6.1 transition protocol
}

// App/Plume/Engine/InputStage.swift
func runInputStage(drawable: LayerRenderer.Drawable) {
  let tAnchor = clock.seconds(drawable.frameTiming.trackableAnchorTime)
  let tPresent = clock.seconds(drawable.frameTiming.presentationTime)
  var raw = RawInput(time: tAnchor, presentationTime: tPresent)
  raw.head = world.deviceAnchor(at: tPresent)            // also set on every drawable
  for s in liveSources { s.sample(at: tAnchor, into: &raw) }
  rawRecorder?.append(raw)
  let input = replay?.nextFrame(at: tAnchor) ?? router.route(raw)
  frameRecorder?.append(input)
  var claims = router.claims
  ui.update(input, claims: &claims)                       // UI first: claims presses it captures
  tools.update(toolFrameBuilder.make(input, claims: claims, router: router), claims: &claims)
  worldGrab.update(input, claims: &claims, scene: &sceneGraph)
  router.commit(claims, frame: input)
}
```

**Profile selection** (evaluated each frame, switched only when no activate/grip is down, with a 500 ms debounce):
1. A connected PS VR2 controller has `heldChirality != nil` → `.controllers`. Hand tracking is expected to stop for a hand holding a controller (release note 151882645).
2. Else a connected Muse is held → `.stylusAndHand`; dominant = the stylus's held chirality (precedent `DetectLogitechVrPen.cs:26-71` forcing the pen to the Brush role).
3. Else `.hands`; dominant from Settings (FR-INP-04).

**Mapping per profile** (logical names follow `InputManager.SketchCommands`, `InputManager.cs:52-88`):

| Logical command | Hands | Muse + hand | PS VR2 Sense |
|---|---|---|---|
| Activate | Dominant index pinch (system or custom, SPK-01), not UI-claimed (§1.6) | Tip pressed (surface) or secondary-button force > 0.06 (air), hysteresis 0.06/0.03 | Dominant trigger > 0.05 (TB uses > 0, `FreePaintTool.cs:68`) |
| Pressure | 1.0, or speed curve (§2.4) | `curve(max(tip, secondary))`, γ = 0.7 (tune) | Trigger value |
| Grip, brush role | Dominant fist (or pinch in two-hand-pinch mode) | Primary button ("frequently used to grab", GCStylus docs) | Dominant grip button |
| Grip, wand role | Non-dominant fist | Non-dominant fist | Non-dominant grip button |
| Scale (size) | Palette slider; P1 dominant middle-pinch + vertical drag | Palette slider | Dominant stick X |
| Undo / Redo | Palette buttons (hold repeats) | Palette buttons | Non-dominant face buttons 1 / 2 (hold repeats) |
| ToggleDefaultTool (tap) / quick menu (hold) | Palette Paint button / P1 middle-pinch hold → radial | Palette / P1 radial on primary double-tap | Dominant face 2 tap / hold |
| ContextClick (snap, select toggle, reset while gripping) | Non-dominant pinch not on UI (`wandActivate`) | Primary button while painting | Dominant face 1 or stick click |
| UI click | Gaze+pinch (tracking areas) or poke | Gaze+pinch or poke with the free hand | Our aim ray + trigger (§5.5) |
| Brush pose | `HandBrushEstimator` tip | `aim`/"tip" location | `aim` location + 3 cm forward |
| Grip pose | Palm center, wrist rotation, One-Euro `grabPoint` | Stylus aim (brush), palm (wand) | `grip` location |
| Palette anchor | Non-dominant wrist (§5.1) | Non-dominant wrist | Non-dominant `grip` location |

### 1.6 "Eat input" semantics and UI arbitration

`InputClaims` carries per-channel ownership for the duration of a press, and "eaten" channels that nobody sees until released. Channels: `activate`, `grip(role)`, `scale`, `undo`, `redo`, `toggleDefaultTool`, `contextClick`, `wandActivate`, `altActivate`.

```swift
public struct InputClaims: Sendable {
  public mutating func claim(_ c: InputChannel, by: InputConsumer)   // .ui .tool .worldGrab .widgetGrab
  public func isFree(_ c: InputChannel, for: InputConsumer) -> Bool
  public mutating func eat(_ c: InputChannel)
  mutating func endFrame(_ f: InputFrame)   // drop claims and eats whose channel is no longer down
}
```

| Tilt Brush | Plume | Set when | Cleared when |
|---|---|---|---|
| `BaseTool.EatInput` (`BaseTool.cs`, `StrokeModificationTool.EnableTool`) | `eat(.activate)` | Tool switched while activate is held | Activate released |
| `PointerManager.EatLineEnabledInput` | `eat(.activate)` | World grab begins; reset requested; tracking-loss cancel; immersion switch | Activate released |
| `EatGazeObjectInput` (`SketchControlsScript.cs:566-571`) | `claim(.activate, by: .ui)` | UI captured a press (tracking area, poke, aim ray) | Activate released |
| `EatGrabInput` (`:573`) | `eat(.grip(.brush))`, `eat(.grip(.wand))` | After a world reset (`:2259-2271`) | Grip released |
| `EatToolScaleInput` (`:572`, `PointerManager.cs` end of RecordingInput) | `eat(.scale)` | Painting ended with size input still held | Scale input released |
| (new) UI arbitration window | `pendingActivate` | Custom-pinch activate began with no spatial event for it yet | Event arrives, or 2 frames elapse |

**The pinch rule** (ADR 0007), made race-free:
1. A spatial event with `trackingArea != 0` is UI. Its pinch claims `activate` (or `wandActivate`) for the press and never paints.
2. When the paint trigger is the system pinch, the tracking-area ID arrives in the same event, so there is no race.
3. When the paint trigger is the **custom pinch** (hand anchors), the router holds the activate in `pendingActivate` for up to `uiArbitrationFrames` (default 2, set by SPK-04 from the measured event lag). If a UI-claimed event for the same chirality arrives inside the window, the activate is discarded. Otherwise the stroke starts, and pre-roll (§3.2) back-fills the window, so no geometry is lost.
4. Poke zone: while the dominant fingertip is within 60 mm in front of the palette plane and inside the palette bounds + 20 mm, `activate` is eaten.
5. Two-hand-pinch grip mode: a dominant pinch followed by a non-dominant pinch within 200 ms converts to a world grab, and the provisional stroke is discarded unrecorded (precedent: straight-edge proxy discard, `PointerManager.cs:806-810`).

---

## 2. Coordinate handling

### 2.1 Spaces and the transform chain

```
world (RH, m) ──worldFromScene (yaw-only, uniform scale = TB scene scale, written by WorldGrab)──► scene RH (m)
scene RH (m) ──K = S · 0.1, S = diag(1,1,-1)──► scene LH (dm)          (fixed change of basis, det = -0.001)
scene LH (dm) ──sceneFromCanvas (TB CanvasScript.LocalPose; identity for main canvas)──► canvas LH (dm)

world_from_canvas = worldFromScene · S · 0.1 · sceneFromCanvas        (matrix form, renderer)
canvas_from_world = sceneFromCanvas⁻¹ · 10 · S · worldFromScene⁻¹
```

Tilt Brush's `SceneScript.Pose` (LH, dm) relates to Plume's `worldFromScene` by conjugation with K: translation `t → 0.1·S·t`, rotation `q → (−x, −y, z, w)`, scale unchanged. A saved `.tilt` scene transform therefore loads without any float round-trip through a reflection (ADR 0003).

### 2.2 CanvasMapping (PlumeRender/SceneGraph)

```swift
public struct CanvasMapping: Sendable, Equatable {
  public var worldFromScene: TrTransform        // RH, meters; yaw-only; scale = TB scene scale (0.1...10)
  public var sceneFromCanvas: TrTransform       // LH, TB units; .identity for the main canvas

  /// TB Coords.CanvasPose.scale (room-from-canvas scale, dimensionless).
  public var canvasScale: Float { worldFromScene.scale * sceneFromCanvas.scale }
  /// TB stroke.m_BrushScale for strokes drawn now (POINTER_TO_LOCAL).
  public var brushScale: Float { 1 / canvasScale }

  public func canvasPoint(fromWorld p: Vec3) -> Vec3 {
    let sceneRH = worldFromScene.inverse.multiplyPoint(p)                              // RH, scene meters
    let sceneLH = AxisConvention.pointRealityKitToUnity(sceneRH) * TBUnits.metersToUnits
    return sceneFromCanvas.inverse.multiplyPoint(sceneLH)
  }

  /// `p` is a world pose with scale 1 (a device or pointer pose). The result's scale is
  /// brushScale, exactly like TB's GetTransformForLine (PointerScript.cs:335-340), which sets
  /// xf_RS.scale = 1 and returns InvMul(roomFromLine, xf_RS).
  public func canvasPose(fromWorld p: TrTransform) -> TrTransform {
    precondition(abs(p.scale - 1) < 1e-4)
    let sceneRH = TrTransform.invMul(worldFromScene, p)                                // scale 1/sceneScale
    let sceneLH = TrTransform(
      translation: AxisConvention.pointRealityKitToUnity(sceneRH.translation) * TBUnits.metersToUnits,
      rotation: AxisConvention.rotationRealityKitToUnity(sceneRH.rotation),             // S·R·S
      scale: sceneRH.scale)
    return TrTransform.invMul(sceneFromCanvas, sceneLH)
  }

  public func worldPose(fromCanvas c: TrTransform) -> TrTransform { /* exact inverse of the above */ }

  public func canvasDirection(fromWorld v: Vec3) -> Vec3 {
    let r = worldFromScene.rotation.trueInverse.rotate(v)
    return sceneFromCanvas.rotation.trueInverse.rotate(AxisConvention.pointRealityKitToUnity(r))
  }

  /// Renderer matrix: world_from_canvas = worldFromScene · S · 0.1 · sceneFromCanvas.
  public var worldFromCanvasMatrix: simd_float4x4 {
    worldFromScene.matrix * AxisConvention.unityToRealityKit
      * simd_float4x4(diagonal: Vec4(0.1, 0.1, 0.1, 1)) * sceneFromCanvas.matrix
  }
}
```

Why conjugation is the right rotation map: a visionOS pose whose −Z is "forward" becomes, under `S·R·S`, a Unity pose whose +Z is the same physical forward, with +Y (up) and +X (right) preserved. So ARKit's "−Z forward" device frames turn into Unity's "+Z forward" frames with no extra flips.

Invariants (unit tests, INP-04): world→canvas→world round trip < 1e-5 m; `canvasPose(...).scale == brushScale`; a world point 1 m in front of a head at yaw 0 with `worldFromScene = identity` maps to canvas `(0, y·10, +10)`; a canvas +Y direction stays world +Y for any yaw-only scene pose (used by straight-edge snap and stencils).

`ToolFrameBuilder` (PlumeRender) converts every world-space field of `InputFrame` that tools need (brush pose, pre-roll, selection ray, grip poses, head position) with the **active canvas** mapping and passes `canvasScale`. Tools never see world values.

### 2.3 Brush pointer synthesis

The device frame is converted to canvas first. Then Tilt Brush's two pointer adjustments are applied in canvas (Unity) convention, in PlumeTools:

```swift
public struct PointerSynthesis: Sendable {
  /// PointerManager.m_DefaultPointerAngle = 25 (PointerManager.cs:84), applied as the attach
  /// anchor's local X rotation (InputManager.SetControllersAttachAngle, InputManager.cs:883-896).
  public var pointerAngleDegrees: Float
  /// deviceCanvas: device frame in canvas space; +Z = pointing direction, +Y = back of hand / top.
  public func pointerPose(deviceCanvas d: TrTransform) -> TrTransform {
    let attach = d.rotation * Quat.euler(pointerAngleDegrees, 0, 0)
    let rot = attach * Quat.euler(0, 180, 0)        // FreePaintTool.sm_OrientationAdjust (FreePaintTool.cs:50,90-98)
    return TrTransform(translation: d.translation, rotation: rot, scale: d.scale)
  }
}
```

| Profile | Device frame (world, before conversion) | Tip offset (world) | Pointer angle default |
|---|---|---|---|
| Hands | `HandBrushEstimator.rawTip`: position = pinch midpoint + 1.5 cm along knuckle→pinch; −Z = knuckle→pinch direction; +Y = back of hand; One-Euro `brushTipHands` | built into the estimator | 25°, then corrected per SPK-01 (`pointerAngleHands`) |
| Muse | `aim`/"tip" location (OpenXR-style aim: −Z along the barrel, VERIFY INP-21) | 0 (the tip is the brush) | **0°** (TB zeroes the angle for the Logitech pen, `InputManager.cs:884-888`) |
| PS VR2 | `aim` location | 3 cm along −Z | 25° (tune on device, INP-23) |
| Simulator pointer | `selectionRay` origin + 0.5 m along the ray (scroll changes depth); orientation looks along the ray, +Y = world up | none | 25° |

**Why the angle matters for flat ribbons.** Flat and quad-strip brushes build their surface frame from the pointer orientation and the motion direction (`BaseBrush.computeSurfaceFrameNew`): with pointer forward F and motion M ⟂ F, `right = F × M` and `normal = M × right = F`. The ribbon therefore faces the pointer's forward axis.
- The 180° Y flip makes pointer forward point *back toward the user*, so ribbons face the viewer.
- The +25° pitch tilts that back-pointing axis upward: hand-local forward becomes `(0, sin 25°, −cos 25°)`, so the ribbon normal points from the hand toward the eyes, which sit above the hand.
- With the angle wrong, flat brushes (Ink, Flat, Highlighter, Hypercolor's ribbon) look edge-on or foreshortened, and lighting and backface choices on single-sided brushes are off.
- For bare hands, the knuckle→pinch axis already droops 20–40° below the true pointing direction when the wrist is relaxed. SPK-01 measures the median angle between the ribbon normal and the hand→eye direction during natural painting and sets `pointerAngleHands` so it is ≤ 20°.

Stencil override (P1): while magnetized, position is the surface point and `rotation = Quat.lookRotation(normal)` with no flip (`WidgetManager.cs:699-703`), so ribbons lie flat on the stencil.

Unit test (INP-12): a hand at world (0, 1.2, −0.4) pointing along world −Z with back of hand up, head at (0, 1.6, 0), stroke moving +X with a FlatGeometryBrush. Assert that the generated quad normal, mapped to world, satisfies `dot(n, normalize(head − tip)) > 0` and is pitched `25° ± 0.5°` above the horizontal backward direction.

### 2.4 Pressure

| Source | Pressure |
|---|---|
| Hands, constant (default) | 1.0 |
| Hands, speed mode | `p = 1 − 0.6 · smoothstep(0.15, 1.2, |v| m/s)` (fast strokes thin, like ink); tuned in SPK-01 |
| Muse | `pow(max(tip, secondary), 0.7)`, with secondary used only in air |
| PS VR2 | trigger value (TB `GetTriggerRatio`) |

Brushes apply `pressureSizeMin` and `pressureOpacity` themselves (`BaseBrush.pressuredSize/Opacity`).

---

## 3. Stroke lifecycle

Ports `PointerScript` (one pointer) and `PointerManager` (the set of pointers plus the line state machine) into PlumeTools as `Pointer` and `PointerManager`. Both are non-Sendable classes confined to the render thread (they own live `BaseBrush`es).

### 3.1 State machine (`PointerManager.UpdateLine`, `PointerManager.cs:698-790`)

```
                activate began (not claimed, not eaten, tool allows drawing)
 WaitingForInput ─────────────────────────────────────────────────────────► RecordingInput
       ▲                                                                       │  each frame: every active
       │ activate ended / cancelled: FinalizeLine()                             │  pointer UpdateLineFromObject;
       ├───────────────────────────────────────────────────────────────────────┤  any ShouldCurrentLineEnd →
       │                                                                       │  FinalizeLine(continue) +
       │ ProcessingStraightEdge done (16-frame draw-in) ◄── activate ended ─────┘  InitiateLine(continue)
       │                                                   while proxy brush active
```

### 3.2 Begin with pre-roll

The system pinch is reported 1–3 frames after the fingers touch, and the custom detector fires before the touch. Plume starts the stroke from pose history (DEV-3; Tilt Brush has no pre-roll):

```swift
func initiateLine(preRoll: [TimedPose], isContinue: Bool) {   // canvas poses, oldest first, last = now
  for p in activePointers {                                    // main + symmetry pointers (§3.6)
    let poses = preRoll.map { symmetry.transform(for: p.childIndex, main: synthesis.pointerPose(deviceCanvas: $0.pose)) }
    p.createNewLine(canvas: activeCanvas, xf: poses[0], creator: makeCreator(for: p, at: poses[0]))
    p.setControlPoint(poses[0], isKeeper: true, timestampMs: sketchClock.ms(preRoll[0].time))  // PointerManager.cs:952
    for i in 1 ..< poses.count { p.updateLine(poses[i], timestampMs: sketchClock.ms(preRoll[i].time)) }
  }
}
```

- Window: `[activateEngagedAt − preRollLead, now]`. Defaults: system pinch `preRollLead = 33 ms`; custom pinch 0 ms, plus the arbitration window of §1.6 is included automatically because `activateEngagedAt` predates it. Final values come from SPK-01. A hook at the stroke start (closing fingers drag the pinch midpoint) is the failure mode SPK-01 watches for.
- All pointers share `preRoll[0].time`, so their head timestamps are identical. That is the `IsGroupContinue` invariant (`SketchMemoryScript.cs:46-55`, asserted in `PointerManager.cs:987`).
- Brush and pointer state are copied at begin: brush descriptor, color (gamma floats), `brushSize` (pointer units), `brushScale = mapping.brushScale`, and a fresh random `Int32` seed per stroke (TB picks one in `BaseBrushScript.Create`).

### 3.3 Per frame: `updatePositionLS` and the keeper rule

Port of `PointerScript.UpdateLineFromObject` (`PointerScript.cs:437-500`) and `SetControlPoint` (`:680-700`):

```swift
final class Pointer {
  private(set) var controlPoints: [ControlPoint] = []
  private var lastControlPointIsKeeper = false
  var currentLine: BaseBrush?, creator: ParametricStrokeCreator?, pressure: Float = 1

  /// If the most recent CP is a keeper, append; otherwise overwrite it. The new CP's keeper
  /// flag = "the brush generated permanent geometry for this pose".
  func setControlPoint(_ xfLS: TrTransform, isKeeper: Bool, timestampMs: UInt32) {
    let cp = ControlPoint(position: xfLS.translation, orientation: xfLS.rotation,
                          pressure: pressure, timestampMs: timestampMs)
    if controlPoints.isEmpty || lastControlPointIsKeeper { controlPoints.append(cp) }
    else { controlPoints[controlPoints.count - 1] = cp }
    lastControlPointIsKeeper = isKeeper
  }

  func updateLine(_ xfLS: TrTransform, timestampMs: UInt32) {
    guard let line = currentLine else { return }
    if let creator { regenerateParametric(line, creator, xfLS); return }       // §3.7
    let quadCreated = line.updatePositionLS(xfLS, pressure: pressure)          // false when isOutOfVerts()
    setControlPoint(xfLS, isKeeper: quadCreated, timestampMs: timestampMs)
    if isMain, let stencil = activeStencil {                                   // P1, PointerScript.cs:477-486
      stencil.adjustLift(movementCS); lineLengthCS += movementCS
    }
    line.applyChangesToVisuals()                                               // live geometry → renderer
  }
}
```

The interactive path does **not** feed cp0 twice; the load path does (`StrokeGenerator.regenerate`). This matches Tilt Brush. The committed geometry is the live geometry (`finalizeBatchedBrush`), as in `PointerScript.DetachLine`. A debug-only check (`PLUME_VERIFY_REGEN=1`) regenerates each committed stroke from its CPs and logs vertex-count divergence.

### 3.4 End, discard and line splitting

- **End** (activate `.ended`): `FinalizeLine()` (`PointerManager.cs:972-994`). For each active pointer: discard if `controlPoints.count <= 1 || line.shouldDiscard()` (`PointerScript.ShouldDiscardCurrentLine`). Otherwise build a `NewStroke` (§3.8). The first kept pointer is the group start; the others get `StrokeFlags.isGroupContinue`.
- **Split at vertex limits** (`PointerManager.cs:722-731`): in `RecordingInput`, if *any* active pointer's `line.shouldCurrentLineEnd()` (default `isOutOfVerts()`) is true and straight edge is off, call `FinalizeLine(isContinue: true)` and then `InitiateLine(isContinue: true)` at the current poses, with no pre-roll. All pointers split together, which keeps symmetric siblings' timestamps identical. FR-PNT-09.
- **Undo grouping**: every stroke produced by one activate press (symmetry siblings and split continuations) goes into one undo group (DEV-1; Tilt Brush merges only `IsGroupContinue` siblings, `BrushStrokeCommand.cs:102-114`). The file flags stay exactly Tilt Brush's: only symmetry siblings carry `isGroupContinue`.
- **Draw disallowed** (complexity hard limit, FR-FIL-05): `WaitingForInput` refuses to start, plays the "disallowed" sound and shows a toast (port of `OnDrawDisallowed`, `PointerManager.cs:688-691`).

### 3.5 Tracking-loss cancel

- Hands: `HysteresisDetector` keeps a pinch alive through gaps up to `dropoutGrace = 0.1 s`. During a gap, no updates are fed (the stroke holds). When tracking resumes within grace, the next pose is fed normally, and the brush's spawn interval bridges the gap with a straight segment (the "interpolate" rule of research 04 §3.2).
- Beyond grace the phase becomes `.cancelled`. The router sets `trackingLost`, the tool calls `FinalizeLine()` (it **keeps** what was drawn; the discard rules still apply), and `activate` is eaten until released, so no stroke restarts mid-air when tracking returns.
- Accessories: `isTracked == false` for > 100 ms has the same effect.
- Space dismissed, app backgrounded or immersion switched while painting: same, via `PointerManager.finalizeAll(reason:)`.
- Visual: the cursor ring turns amber while in grace and red on cancel (UIX-24).

### 3.6 Symmetry

Port of `GetSymmetryTransformFor` / `UpdateSymmetryPointerTransforms` (`PointerManager.cs:614-686`). Computed in canvas space, which is equivalent to Tilt Brush's room-space computation because `canvas_from_world` is a similarity transform and the fake reflection is applied in pointer-local space.

```swift
enum SymmetryMode { case none, singlePlane, fourAroundY }    // DebugMultiple dropped
struct SymmetryState { var mode: SymmetryMode; var widgetCanvas: TrTransform }   // P0: identity

func transform(for child: Int, main xf: TrTransform) -> TrTransform {
  switch mode {
  case .singlePlane:   // Plane.ReflectPoseKeepHandedness: plane.ToTrTransform() * xf * kReflectX
    return reflection(planeNormal: widgetCanvas.right, through: widgetCanvas.translation) * xf * Self.kReflectX
  case .fourAroundY:   // aboutY^child, aboutY = widget * R_y(90° * child) * widget⁻¹
    return (widgetCanvas * .R(degrees: 90 * Float(child), axis: .unityUp) * widgetCanvas.inverse) * xf
  case .none: return xf
  }
}
```

- `reflection(...)` is `TRS(2·d·n, Quat(n, 0), −1)`. The reflection's −1 scale and `kReflectX`'s −1 cancel, so the result has positive scale and preserves handedness, which brush geometry relies on (`PlaneExtensions.cs:33-62`). `TrTransform` must support the transient negative scale exactly like Unity's: add a unit test that `reflect * xf * kReflectX` has scale `+xf.scale`.
- **P0 mirror:** a single plane through the canvas origin with normal canvas +X. For a new sketch the canvas origin is under the user's head (§8.4), so the plane splits left and right as the user faces the sketch. A faint non-interactive plane indicator is drawn while mirror is on. P1 adds the grabbable widget, 4-way mode and "summon mirror" (`BringToUser`).
- Pointer counts: none = 1, single plane = 2, four-around-Y = 4 (`PointerManager.cs:572-579`). Symmetric pointers copy brush, color, size and pressure from the main pointer (`CopyInternals`).

### 3.7 Straight edge (P1)

Port `ParametricStrokeCreator.cs` (`LineCreator(flat: true)`, `CircleCreator`, `SphereCreator`) and `StraightEdgeGuideScript.cs` line by line.
- On begin, the guide stores the origin; each pointer gets a creator built from its own canvas pose (`PointerManager.cs:930-951`).
- Each frame, `UpdateLineFromObject` regenerates all CPs from `creator.getPoints(xfLS)`, calls `resetBrushForPreview(cp0)`, and feeds them until `isOutOfVerts` truncates (`PointerScript.cs:440-470`).
- **Snap:** while `contextClick` is held, the target snaps to the 0/45/90° cones about +Y (`ApplySnap`, `StraightEdgeGuideScript.cs:106`). Computed in canvas space, which is valid because scene rotation is yaw-only (§2.2 invariant). `SnapEnabled` keeps Tilt Brush's 0.1 s hold-over (`m_SnapDisabledDelay`).
- **Shapes:** the circle gesture cycles Line → Circle → Sphere (`CheckGestures`, `PointerManager.cs:792-822`). Plume adds palette shape buttons, because circle gestures are unreliable with bare hands.
- **Proxy brushes:** brushes whose `needsStraightEdgeProxy()` is true draw with the proxy brush, then on release are discarded and redrawn over `STRAIGHTEDGE_DRAWIN_FRAMES = 16` frames at pressure 1 (`PointerManager.cs:806-879`).
- **Length meter** (`UpdateMeter`) is drawn as an atlas label.
- Inputs: activate as in FreePaint. Snap = non-dominant pinch (hands), primary button (Muse), face button 1 (PS VR2).

### 3.8 Hand-off to SketchModel

The SketchModel spec owns the command set. This spec needs the following contract (names are binding for both specs):

```swift
public struct NewStroke: Sendable {
  public var record: StrokeRecord        // color, brushSize (pointer units), brushScale, flags, seed, CPs
  public var brushGuid: UUID             // SketchModel resolves brushIndex at save time
  public var geometry: GeometryPool      // brush.finalizeBatchedBrush()
  public var canvas: CanvasID
  public var stencil: WidgetID?          // lift bookkeeping (BrushStrokeCommand m_Widget / m_LineLength_CS)
  public var lineLengthCS: Float
}

public enum SketchCommand: Sendable {
  case addStrokes([NewStroke])
  case deleteStrokes([StrokeID])                                   // eraser, delete selection
  case repaintStrokes([StrokeID], color: SIMD4<Float>?, brush: UUID?)
  case moveStrokes([StrokeID], to: CanvasID)                        // selection in/out
  case transformCanvas(CanvasID, from: TrTransform, to: TrTransform)
  case duplicateSelection
  case setSymmetry(SymmetryMode, widget: TrTransform)               // P1 (P0 toggle is not undoable)
  case widget(WidgetCommand)                                        // add/transform/hide(toss)/pin
}

public protocol SketchCommandSink {          // SketchDocument, render thread
  func beginGroup(_ g: UndoGroupID)          // one per activate press (DEV-1)
  func perform(_ c: SketchCommand)           // applies synchronously; GPU batches updated this frame
  func endGroup(_ g: UndoGroupID)
  var canUndo: Bool { get }; var canRedo: Bool { get }
  func undo(); func redo()                   // ≤ 1 frame (FR-PNT-06); stack capped at 256 groups
}
```

- On commit, `SketchDocument` inserts the stroke's batch subset into the `StrokeBVH` (§7.2), updates the complexity meter, and pushes the color to the recent-swatch list.
- Redo is cleared on any new command, as in `SketchMemoryScript.ClearRedo`.
- The sketch clock (`CurrentSketchTime`) belongs to SketchModel. `ControlPoint.timestampMs = UInt32(sketchTime * 1000)`.

---

## 4. The Metal UI toolkit

Scope is deliberately tiny (ADR 0008): the hand palette, the radial quick menu (P1), cursors and orbs, toasts, gizmo handles. Everything list- or text-heavy is SwiftUI.

### 4.1 Components

| Component | Behaviour | Value source | Tracking areas |
|---|---|---|---|
| `Button` | Click on release inside (poke) or on `.ended` (gaze-pinch, aim). Optional hold-repeat (undo/redo: 0.5 s delay, 0.12 s repeat; TB's values live in prefabs, these are ours) | — | 1 |
| `Toggle` | Button with on/off state and a distinct on-sound | model state | 1 |
| `Slider` | Horizontal or vertical. Optional detents (size: every 10%, `FreePaintTool.cs:105-124`) with a tick sound; drag captures until release | poke position along the axis; gaze-pinch: `selectionRay` hit at began, then `devicePose` deltas × gain 1.5 | 1 |
| `ColorField2D` | SV square (x = saturation, y = value) | same as slider, in 2D | 1 |
| `PagedGrid` | N×M cells of `Button`s, page dots, ‹ › chevrons; poke-swipe ≥ 30 mm horizontally flips a page | page index | 1 per visible cell + 2 chevrons |
| `TabBar` | 3 tabs (Brushes, Color, Tools); remembers the last tab | tab index | 1 per tab |
| `RadialMenu` (P1) | 6 slots around the dominant hand; open on hold, select by moving the hand ≥ 4 cm toward a slot, commit on release (pin-cushion successor, `GUI/PinCushion.cs:52-90`) | direction from the open point | 1 per slot (for gaze-pinch use) |
| `Label`, `Icon`, `Panel` | Static | atlas entries | Panel background: 1 (see §4.5) |

### 4.2 Layout model

A retained tree of `UINode` values (PlumeUI, pure Swift): `Panel`, `Row`, `Column`, `Grid(cols, rows)`, `Spacer`, leaf components. Layout runs only when content or settings change (tab switch, page change, accessibility mode, handedness). It produces flat `UIDrawItem`s in **panel-local millimeters** (origin at the panel center, +X right and +Y up as the user sees it, normal toward the viewer). Per frame, the panel's world pose (§5) places the items. There is no text layout engine: labels are pre-rasterized atlas images with known pixel and mm sizes.

### 4.3 Hit-testing

All tests run in panel-local coordinates: transform the ray or point by `panelWorld⁻¹`.

- **Ray–plane** (gaze `selectionRay`, controller aim): `t = −o.z / d.z` (d.z < 0 toward the panel); reject if `t ≤ 0` or `t > 3 m`; the hit `(x, y)` is tested against item rects expanded by the hit margin (2 mm; 0 between adjacent items, so the closest center wins).
  - For gaze-pinch the **tracking-area ID decides which control** was hit. The ray only supplies the continuous value (slider, color field), and validates: if the ray misses the control by > 15 mm because the palette moved between the gaze sample and our frame, the ID still wins.
- **Sphere–plane poke**: fingertip center `c` (index tip joint), radius `r` = 8 mm. Signed distance `d = c.z` (positive in front). Penetration `p = r − d`. Hover, press and release thresholds are in §5.5. The pressed control is captured at press time; lateral movement afterwards changes the value (sliders) or cancels (buttons, if > 8 mm outside the control).

### 4.4 Interaction state machine (per interaction source)

```
 idle ──hover enter──► hovered ──press (poke p ≥ press, gaze began on area, aim trigger)──► pressed(captured control)
   ▲                     │                                                                    │
   │◄──hover exit────────┘                 click on: poke release inside / gaze .ended / aim trigger up
   │◄───────────────────────────────────── cancel on: gaze .cancelled, push-through, tracking loss > 100 ms,
                                                       palette hidden, page changed, release outside (buttons)
```

Sources are independent: `poke(dominant)`, `gazePinch(seq)`, `aim(dominant controller)`. A control already captured by one source ignores the others until released. A captured interaction claims `activate` (or `wandActivate` for a non-dominant gaze-pinch) in `InputClaims` (§1.6).

### 4.5 Tracking areas and render values

API (visionOS 26, confirmed in Apple's "Rendering hover effects in Metal immersive apps" sample):
- `configuration.trackingAreasFormat = .r8Uint`.
- `trackingAreasUsage = [.renderTarget, .shaderRead]`, or `[.shaderWrite, .shaderRead]` with MSAA plus a tile resolve that takes the max index.
- Per drawable, per frame: `let area = drawable.addTrackingArea(identifier: .init(id)); area.addHoverEffect(.automatic)`. The fragment shader writes `area.renderValue.rawValue` to `[[color(1)]]`.
- Taps arrive as spatial events with `trackingAreaIdentifier`, whose `rawValue == 0` means no area.

Plume rules:
1. **Only the UI pass binds the tracking-area texture.** It runs after the brush composite (D6) with depth test against scene depth, so strokes in front of a control occlude it without writing the attachment. Glow strokes that don't write depth don't occlude: the control stays targetable.
2. **Identifier encoding** (`UInt64`, never 0): bits 56–63 surface (1 palette, 2 radial, 3 widget, 4 gizmo, 5 toast-action); bits 40–55 instance; bits 8–39 control index; bits 0–7 **generation**. The generation increments whenever a control's meaning changes (page flip, tab switch, layout rebuild), so a late `.ended` for an old ID never clicks the new occupant. IDs are stable across frames otherwise. A debug assertion checks uniqueness per frame.
3. **A background area per panel.** The palette body (and radial disc) registers its own area, so a pinch landing in a gap between buttons is still UI-claimed and never paints. It has no action and no hover effect (VERIFY(addTrackingArea without addHoverEffect still reports the identifier) SPK-04).
4. **Budget.** `r8Uint` allows 255 areas per frame. Allocation: palette ≤ 48 (background 1, tabs 3, undo/redo 2, size 1, page grid 12 + chevrons 2, color field 1, hue 1, swatches 8, tools ≤ 12, view toggle 3); radial 7; widgets ≤ 64; gizmo handles ≤ 32. Total ≤ 151. The registrar refuses areas beyond 250 (lowest priority first: gizmo handles, then off-focus widgets) and logs. A move to `r16Uint` is a configuration switch if P2 needs more (VERIFY(supported formats on device), research 05 §1.5).
5. **Shared layout:** hover may fail with the shared layout (release note 155811050). Plume uses layered on device; the simulator reports its own capabilities (research 05 §1.8).
6. Strokes are never tracking areas. Remote picking of strokes uses the BVH (§7.2).

### 4.6 Rendering, text and icons

- **Draw:** instanced rounded-rect SDF quads (corner radius, border, fill, glow) plus textured quads from the atlas. Per-instance data: panel-local rect, z offset (press depth), colors, atlas UV, `renderValue`.
- **Pass placement:** the UI pass runs after the D6 composite, into the drawable color (linear P3, premultiplied), so the palette never blooms. It writes reverse-Z depth (§5.4) and the tracking-area attachment. In progressive mode, see §6.3.
- **Atlas** (`AtlasBuilder`, app target, main actor):
  - SwiftUI views (SF Symbols, `Text` with `.semibold`) are rendered with `ImageRenderer(content:)`, `scale = 2`, to `cgImage`. Brush icons come from `Resources/Brushes/*.png`.
  - Shelf-packed into 2048² pages, uploaded as `rgba8Unorm_srgb` with a generated mip chain (foveation shimmer on thin high-contrast content, research 05 §1.3).
  - Rebuilt on locale or accessibility-mode change. An immutable `UIAtlas` (Sendable) is swapped to the render thread atomically. Entries carry `mmSize` so layout never depends on pixels.
- **Resolution:** a 28 mm icon at 0.45 m spans ≈ 3.6°. Rasterize icons at 128 px and labels at a 36 px cap height.

### 4.7 Animation and feedback (spatial audio replaces haptics)

- **Springs** (critically damped; response 80 ms, 160 ms for panel show/hide):
  - hover glow 0→1;
  - press depth 0→2 mm (the visual quad sinks; the hit plane does not);
  - toggle knob;
  - page slide (120 ms).
- **Reduce Motion:** cross-fades only; no scale, slide or pop.
- **Audio service:**
  - `AVAudioEngine` with an `AVAudioEnvironmentNode`. The listener pose is updated from the device anchor at ≥ 30 Hz.
  - One-shot players are pre-loaded, with sources positioned at the event location.
  - Render-thread events go through `AudioEventRing`, coalesced to ≤ 1 per kind per 30 ms. VERIFY(event→sound latency < 30 ms on device) UIX-20.
- **Sound set**, mapped to Tilt Brush's haptic sites (research 04 §2.6):

| Event | Sound | TB site |
|---|---|---|
| UI press / release | soft click / lighter click | panel buttons |
| Toggle on / off | rising / falling two-note | `SketchControlsScript.cs:3630` (symmetry) |
| Slider detent (10%) | tick | `FreePaintTool.cs:110-124` |
| Brush page flip | swish | `BrushGrid.cs:281` |
| Eraser / repaint hit | crumple tick (≤ 1 per 60 ms) + particle tick | `EraserTool.cs:66`, `RepaintTool.cs:54` |
| Select / deselect | chime up / down | `SelectionTool.cs:73` |
| World grab start / loop / release; scale clamp bump | grab, loop with volume ∝ \|d scale/dt\|, release; bump | `SketchControlsScript.cs:2177-2183`, `:1846` |
| Reset | whoosh | `PlayTransformResetSound` |
| Draw disallowed | dull buzz | `OnDrawDisallowed` |

- With accessories connected, the same events also fire CoreHaptics transients on the relevant device (INP-25).

### 4.8 Accessibility mirroring (Studio ornament)

- **Shared action vocabulary.** Every palette action is a `PaletteAction` value (`selectBrush(UUID)`, `setColor`, `setSize01`, `setTool`, `toggleMirror`, `undo`, `redo`, `recenter`, `setImmersion`, `detachPalette`, …), shared by the Metal palette and SwiftUI.
- **Ornament.** A bottom ornament on the Studio window offers:
  - Brush (sheet with a grid)
  - Color (SwiftUI `ColorPicker` + recent swatches)
  - Size slider
  - Paint/Eraser picker
  - Mirror toggle
  - Undo, Redo, Recenter
  - View picker (MR / Portal / VR)
  - Palette (Detach, Reset)
- **Ornament → render thread.** Ornament actions are posted to `PaletteActionRing` and applied at step 2 of the next frame.
- **Render thread → ornament.** The render thread publishes `PaletteMirror` (brush, color, size01, tool, mirror, canUndo, canRedo, immersion, palette state) to an `@Observable` main-actor model at ≤ 10 Hz, and immediately on change.
- **Labels and acceptance.** Labels and hints come from the String Catalog entries used for the palette tooltips. Acceptance (FR-APP-01, NFR-07): all P0 palette actions are reachable with VoiceOver and with hand tracking unavailable.

### 4.9 Palette wireframes

Default size 140 × 176 mm, 28 mm targets, 4 mm gaps, 8 mm margins. The view is from the user; the dominant hand is on the right (mirrored for left-handed users, §5.6).

```
 Brushes tab                           Color tab                              Tools tab
┌────────────────────────────────────┐ ┌────────────────────────────────────┐ ┌────────────────────────────────────┐
│ [Brushes] [ Color ] [ Tools ]   (⇱)│ │ [Brushes] [ Color ] [ Tools ]   (⇱)│ │ [Brushes] [ Color ] [ Tools ]   (⇱)│
├────────────────────────────────────┤ ├────────────────────────────────────┤ ├────────────────────────────────────┤
│ ┌─────┐ ┌─────┐ ┌─────┐ ┌─────┐    │ │ ┌────────────────────────┐ ┌───┐   │ │ ┌──────┐ ┌──────┐ ┌──────┐         │
│ │Ink  │ │Thick│ │Light│ │Fire │    │ │ │ S →                    │ │ H │   │ │ │Paint │ │Eraser│ │Mirror│         │
│ └─────┘ └─────┘ └─────┘ └─────┘    │ │ │ ↑ V     SV field       │ │ u │   │ │ └──────┘ └──────┘ └──────┘         │
│ ┌─────┐ ┌─────┐ ┌─────┐ ┌─────┐    │ │ │         92 × 92 mm     │ │ e │   │ │ ┌──────┐ ┌──────────────────┐      │
│ │Smoke│ │Stars│ │Flat │ │Tube │    │ │ │            ◎           │ │   │   │ │ │Re-   │ │View  MR│Portal│VR│      │
│ └─────┘ └─────┘ └─────┘ └─────┘    │ │ │                        │ │ ▬ │   │ │ │center│ └──────────────────┘      │
│ ┌─────┐ ┌─────┐ ┌─────┐ ┌─────┐    │ │ └────────────────────────┘ └───┘   │ │ └──────┘                           │
│ │Neon │ │Wire │ │Hilit│ │Snow │    │ │ ● ● ● ● ● ● ● ●  recent swatches   │ │ P1: Select Straight Stencil        │
│ └─────┘ └─────┘ └─────┘ └─────┘    │ │                                    │ │     Dropper Repaint Images Pin     │
│        ‹    • ○ ○    ›             │ │                                    │ │                                    │
├────────────────────────────────────┤ ├────────────────────────────────────┤ ├────────────────────────────────────┤
│ [↶ Undo]  ○────●──────── size  [↷] │ │ [↶ Undo]  ○────●──────── size  [↷] │ │ [↶ Undo]  ○────●──────── size  [↷] │
└────────────────────────────────────┘ └────────────────────────────────────┘ └────────────────────────────────────┘
 (⇱) = detach/pin palette (§5.6). The bottom bar is on every tab. The size slider shows a live brush-size dot.

 Placement (top view, left hand = non-dominant)        Radial quick menu (P1), around the dominant hand
                    head ●                                         [Undo]
                       ╱ │ gaze ~0.45 m                     [Paint]         [Redo]
         palette ▭ ◄──╱  │                                         ( ● ) hand
          ↑ 70 mm on the thumb side,                       [Eraser]        [Mirror]
          30 mm toward the head                                  [Straight]
     wrist ●━━━━ hand (palm sideways, thumb up)          hold middle-pinch → move ≥ 4 cm → release
```

---

## 5. Palette robustness on device

The palette is the most-used UI and the most fragile: it rides on a tracked hand that also gestures. Everything below lives in **PlumeUI** as pure Swift (§5.7) and is tunable through `InputTuning` (INP-16). Numbers are defaults that SPK-06 confirms.

### 5.1 Anchoring and filtering

Inputs, from the non-dominant `HandPose` (world):
- W = wrist
- M = middle knuckle
- I = index knuckle
- L = little knuckle
- H = head position
- `along = normalize(M − W)`
- `lateral = normalize(I − L)` (toward the thumb)
- `palmNormal` = `cross(along, lateral)`, sign-corrected by chirality so it points out of the palm

The target pose is recomputed each frame:
1. Anchor point `A = W + lateral·100 mm + normalize(H − W)·40 mm + along·80 mm + worldUp·70 mm`. Palette side = ulnar flips `lateral`. (First cut was 70 / 30 / −10 / 0 mm; headset testing showed the panel overlapping the hand, so the real hand's outline flickered against it. `PaletteClearanceTests` keeps ≥ 20 mm between the panel and every joint as seen from the head.)
2. Orientation: panel normal `n = normalize(H − A)` (faces the head). `up = normalize(worldUp·0.7 + along·0.3)`, orthogonalized against `n`. Billboarding to the head keeps the panel readable regardless of wrist roll.
3. **Filtering:**
   - Position: One-Euro (`minCutoff 0.8 Hz, beta 2.0`).
   - Rotation: exponential slerp `q = slerp(q, q_target, 1 − exp(−dt/τ))`, τ = 80 ms.
   - Then a **dead zone**: the displayed pose only moves when the filtered pose differs by > 3 mm or > 1.5°. In that case it moves the whole way to the filtered pose, but at most 15 mm per frame.
4. Controllers profile: `A` = non-dominant `grip` location with fixed offsets and no billboard (it rides like the wand ring, `PanelManager.cs:1487-1500`); filtering is the same, with no dead zone.

### 5.2 Latch (freeze during interaction)

A pinch with either hand, or a poke, moves the carrying wrist by 5–15 mm. A palette that follows makes the target jump under the finger or gaze. While the user interacts, the displayed pose is therefore **latched in world space**.

| Event | Rule |
|---|---|
| Engage | Any of: dominant fingertip in the hover zone of the palette (d ≤ 30 mm, inside bounds + 10 mm); a gaze-pinch captured on any palette area (including the background); a non-dominant pinch begins while the palette is visible; aim ray hovering the palette (controllers). Engaging freezes the *displayed* pose; the filter keeps tracking the target underneath. |
| While latched | Displayed pose constant (0 mm motion). The palette stays visible even if visibility conditions flicker (§5.3), for up to 1.0 s of hand-tracking loss. |
| Release | All interactions ended + 250 ms quiet time; **or** the target pose departs from the latched pose by > 80 mm or > 30° (the user is deliberately moving the hand); **or** the hand is untracked > 1.0 s (then hide). |
| Re-follow | After release, the displayed pose eases to the live filtered pose over 150 ms, with **≤ 5 mm displacement per frame**. If the gap is > 80 mm, it cross-fades (alpha out at the old pose, in at the new) over 150 ms instead of sliding. |

Acceptance (SPK-06, UIX-08 tests): 0.0 mm displayed motion while latched; ≤ 5 mm per frame during engage and release transitions.

### 5.3 Visibility state machine

```
 hidden ──all show conditions true for 120 ms──► showing (160 ms fade/scale in) ──► visible
   ▲                                                                                  │
   └── hiding (160 ms fade out) ◄── any hide condition true for 250 ms (and not latched)┘
```

Show conditions (hands profile; all required):
1. Non-dominant hand tracked, with W, M, I, L joints tracked.
2. Raised: `W.y > H.y − 0.60 m`.
3. In front: angle between `normalize(W − H)` and head forward < 55°.
4. **Not palm-up:** `dot(palmNormal, worldUp) < 0.55`.
5. **Not palm or back facing the eyes:** `|dot(palmNormal, normalize(H − W))| < 0.85`. This keeps the hand palm-sideways (thumb up). Palm-up/palm-toward-eyes summons the system Home affordance and flipping the hand summons Control Center, so both poses hide our palette.
6. No grip on that hand (fist hides the palette, like the TB wand grip, `SketchControlsScript.cs:2116-2118`), and no world grab in progress.
7. Not in View-only mode (P1).

Hide conditions are the negations, with hysteresis margins: raised −0.65 m, front angle 65°, palm-up 0.65, facing 0.9.

Tracking loss:
- If the hand is untracked, keep showing the last pose; fade to 50% after 150 ms; hide at 300 ms (1.0 s if latched).
- **Re-acquisition:** show conditions must hold for 120 ms. The palette then appears **at the new pose** (cross-fade, never a slide from the stale pose).

System gesture mitigation (VERIFY on device, SPK-06):
1. Conditions 4–5 avoid the palm-up Home and hand-flip Control Center poses.
2. The palette is offset 70 mm from the hand, so gaze rests on the palette, not on the palm.
3. Evaluate `.persistentSystemOverlays(.hidden)` on the CompositorContent; VERIFY(whether it suppresses the hand Home affordance in a Full Space).
4. SPK-06 compares anchor variant A (radial/thumb side, default) with variant B (above the dorsal forearm) for accidental Home/Control Center triggers.

### 5.4 Depth, occlusion and hands

- **Depth.** The palette writes **reverse-Z depth** for every pixel it covers. The body uses alpha ≥ 0.85 (premultiplied), satisfying the mixed-immersion rule that a pixel shows only with alpha > 0 and valid depth (research 05 §1.4). The system reprojects with that depth, so the palette does not swim.
- **Hands.** Upper limbs: set `.upperLimbVisibility(.visible)` on the CompositorContent in every immersion mode. The system composites real hands and arms against our depth.
- **Decision: the palette is not visible through the hand.**
  - A dominant finger in front of the palette is shown over it; any part of the finger behind the palette plane is hidden by the palette.
  - This matches visionOS windows and makes poking legible.
  - Exception: while a poke is pressed, a **contact ring** (6 mm, accent color) and the pressed control's highlight are drawn at the fingertip's projection on the panel. They carry palette depth, so they show only where the finger is behind the plane or beside it.
- **Occluded fingertip.** Poke requires `indexTip` tracked. If the tip becomes untracked during a press, the press is held for 100 ms; after that it is cancelled (no click). Hover also requires tracking. Release note 152100522 says joints report untracked more readily, so the tracked flag is used with this grace period, not raw.
- **Layout.** The carrying hand never overlaps the palette from the head's viewpoint; the 70 mm lateral offset is chosen for that, and SPK-06 verifies it. In VR, if system hands are not visible, rendered hands follow the same depth rules (§6.2).

### 5.5 Interaction parameters

Design viewing distance for the palette: **0.45 m**.

The visionOS minimum target is 60 pt ≈ 44 mm at 1 m ≈ **2.5°**, using ≈ 1360 pt/m. That is about **20 mm at 0.45 m**. VERIFY(HIG figure and pt/m ratio).

| Parameter | Default | Large-target mode |
|---|---|---|
| Target size | 28 mm square (3.6° at 0.45 m, ≈ 85 pt-equivalent) | 40 mm (5.1°, ≈ 120 pt-eq) |
| Gap | 4 mm | 6 mm |
| Fingertip sphere radius `r` | 8 mm | 8 mm |
| Hover zone | 0 < d ≤ 30 mm, inside rect + 4 mm | same |
| Press | penetration `p ≥ 6 mm` **and** the fingertip was in front (`d > r`) within the last 250 ms **and** lateral speed < 0.5 m/s | same |
| Release | `p ≤ 2 mm` (4 mm hysteresis) | same |
| Push-through cancel | `p > 25 mm` | same |
| Debounce | same control: 150 ms (toggles 250 ms) after a click; any control: previous press released ≥ 80 ms | same |
| Cancel on slide-off (buttons) | > 8 mm outside the captured rect | > 12 mm |
| Gaze-pinch | Captured on began by area ID; button click on `.ended` (not `.cancelled`); continuous controls use the ray hit at began, then `devicePose` deltas × 1.5 | same |
| Controller aim | Ray from `aim`, max 3 m; our own hover highlight (the PS VR2 trigger does not fire tracking-area events, forum 811727); trigger engage 0.5 / release 0.35; click on release | same |

- **UI pinches never paint.** Five guards: area ID ≠ 0; the palette background area; the poke-zone eat; UI capture claims; and the arbitration window (§1.6).
- **Test Mode check.** Palette Test Mode counts a "false stroke" whenever a stroke begins within 300 ms of a UI-claimed began event of the same hand. The acceptance target is 0.

### 5.6 Fallbacks

1. **Detach / pin palette** (⇱ button, ornament, or Settings default).
   - The palette leaves the wrist and is placed 0.45 m in front of the head, 0.25 m below eye level, tilted 20° toward the user, and stays world-fixed.
   - It is moved by grabbing its title bar (fist near, or gaze-pinch + drag via `devicePose`). Re-attach with ⇱ again.
   - This is the fallback when wrist tracking is poor, and the default when hand tracking is unavailable for the non-dominant hand.
2. **SwiftUI ornament mirror** (§4.8): every action is available without the in-scene palette.
3. **Left-handed mode** (handedness setting, FR-INP-04).
   - Roles swap: the palette rides on the right wrist.
   - Layout mirrors horizontally: the tab bar keeps reading order, but grid columns, the hue slider and Undo/Redo swap sides, so the most-used controls face the dominant hand.
   - Detectors and estimator chirality swap. The mirror plane does not change.
4. **Large-target mode** (Settings > Accessibility).
   - 40 mm targets and a 3 × 2 brush grid per page.
   - Palette scale 1.35×, so the palette grows rather than shrinking the targets.
   - Labels are always shown, not only as tooltips.
5. **Controllers:** the palette mounts on the off-hand grip and is paged with the off-hand stick, with snap paging like `PanelManager.UpdateSnapRotate` (`:814-903`).

### 5.7 Testability

- **Pure-Swift module (PlumeUI):**
  - layout;
  - hit-testing;
  - the interaction, anchoring, latch and visibility state machines;
  - the poke detector.

  None of it imports Metal, ARKit or SwiftUI. `swift test` runs it on the Mac.
- **`HandFixtures`** (test support in PlumeUI) builds a canonical 27-joint skeleton from a wrist pose plus per-finger curl and pinch values, and generates timed sequences at 90 Hz:

| Fixture | Content | Asserts |
|---|---|---|
| `raise(from:to:)` | wrist from hip to chest over 0.5 s, palm sideways | visible after the 120 ms dwell; never visible before conditions hold |
| `lower()` | reverse | hidden 250 ms after the hide condition, plus 160 ms fade |
| `palmUp()` | rotate the palm normal to +Y over 0.4 s | hidden; no flicker (≤ 1 transition) |
| `flipToBack()` | back of hand toward the eyes | hidden |
| `occlusion(gap:)` | `isTracked = false` for 0.2 s and 0.6 s | stays at 0.2 s (faded), hides at 0.6 s, re-appears at the new pose without sliding |
| `fastMotion(speed: 1.5)` | wrist swing at 1.5 m/s | ≤ 15 mm/frame displayed motion; no latch engaged |
| `pinchJitter()` | non-dominant pinch moves the wrist 12 mm | latched: 0 mm displayed motion |
| `pokeSequence(target:)` | dominant tip approach → press → release, ±3 mm noise | click on the intended control; none on neighbors; debounce respected |
| `swipeThrough()` | fast lateral pass through the plane | no press |

- **Recorded fixtures.** SPK-06 records `RawInput` sessions (`Packages/PlumeCore/Fixtures/input/palette-*.jsonl`). They run through the same tests as golden metrics: show latency, false-show count and latch motion.
- **Simulator:** `ReplayInputSource` drives the full app (palette + tools) with recorded `InputFrame`s, including hands, so the palette renders and reacts in the visionOS simulator. Tracking areas render in the simulator (fixed in visionOS 26, 152101959), so gaze-pinch on palette controls is testable with the pointer.
- **PlumeLab** (macOS) `SimulatedHandsSource`:

| Input | Effect |
|---|---|
| Mouse move | Dominant index tip in a plane at the current depth |
| Scroll | Depth (poke in/out) |
| Left button | Dominant pinch |
| ⌥-click | Gaze-pinch on the control under the cursor (our ray hit stands in for the tracking-area ID) |
| Space | Toggle non-dominant hand raised/lowered |
| Q / E | Roll the non-dominant hand (to test palm-up) |
| W / A / S / D, R / F | Move the non-dominant wrist |
| G | Fist, non-dominant hand |
| ⇧G | Both fists (world grab) |
| T | Toggle tracking loss |
| L | Toggle handedness |

  It produces `HandPose`s via `HandFixtures.canonical`, then runs the real `InputRouter`, `UISystem`, `ToolSystem` and UI pass, so palette work proceeds without a headset.

### 5.8 SPK-06 "palette on device" (M2)

- **Goal:** prove the palette meets §5.9 on device before M3 builds the full palette on it.
- **Method:**
  - Use Palette Test Mode (UIX-15): a random target is highlighted, and the harness logs attempts, hits, misses, false strokes, latency, and per-frame displayed-pose deltas to JSON.
  - 3 testers (one left-handed), seated and standing, in two lighting conditions.
  - Compare anchor variants A and B (§5.3) and 28 vs 32 mm targets.
  - Record `RawInput` fixtures.
- **Outputs:** tuned `InputTuning` palette block; anchor variant decision; recorded fixtures; Feedback reports for any OS issues.
- **Exit:** the §5.9 criteria pass with defaults; otherwise the detach mode becomes the default and the gap is filed as a risk.

### 5.9 Palette device acceptance criteria (summary; full script DT-P in §10)

| # | Criterion | Target |
|---|---|---|
| P1 | Poke success on 28 mm targets, 50 attempts per tester | ≥ 95% hit the intended control; ≤ 1 wrong-control activation |
| P2 | Gaze-pinch success, 40 attempts | ≥ 95% |
| P3 | False strokes from UI pinches (incl. background gaps), 50 pinches | **0** |
| P4 | Latch | 0 mm displayed motion while latched; ≤ 5 mm per frame at engage and release |
| P5 | Jitter at rest (not latched), 5 s | ≤ 2 mm RMS displayed position |
| P6 | Show latency (raise → fully visible) | ≤ 300 ms in 90% of 20 raises |
| P7 | Palm-up / flip | Palette hidden in 20/20; system Home or Control Center appear ≤ 2/20 while operating the palette |
| P8 | Tracking loss and re-acquisition | Reappears ≤ 300 ms after the hand re-enters view, at the correct pose, no slide |
| P9 | Large-target mode, 40 mm | Same as P1 and P2 |
| P10 | Left-handed mode | P1–P4 pass |

---

## 6. Immersion modes: MR ↔ portal ↔ VR

Rendering of environments is owned by the renderer spec; this section covers the input and UI side.

### 6.1 Switching

- **Scene declaration:** `ImmersiveSpace(id:) { PlumeCompositorContent() }.immersionStyle(selection: $style, in: .mixed, .progressive, .full)`. Apple's progressive-immersion article shows runtime switching between allowed styles through the selection binding.
  - VERIFY(switching .mixed ↔ .full ↔ .progressive keeps the same `LayerRenderer` vs re-creates the layer) INP-20.
  - Progressive requires the layered layout and a stencil render context (D2).
- **Owner:** `ImmersionController` (`@MainActor @Observable`) holds `style`.
- **Entry points:**
  - **Palette:** Tools tab "View" segmented toggle `MR | Portal | VR`. The Portal segment is hidden until P1, or if VERIFY in UIX-33 fails.
  - **Ornament:** a Picker.
  - **System:** the Digital Crown changes the progressive amount, reported through `onImmersionChange`. The controller mirrors it.
- **State preserved across a switch:**
  - sketch, undo stack, selection;
  - tool, brush, color, size, symmetry;
  - scene pose (same world origin; VERIFY(origin unchanged across style change));
  - palette tab, page and detach state;
  - settings.

  This state lives in `PaintSession`, which outlives any `LayerRenderer`. If the layer is re-created, the new render loop re-attaches to the same session.
- **Transition protocol:**
  1. The toggle press is a UI claim.
  2. `PointerManager.finalizeAll(.immersionChange)` keeps any active stroke.
  3. `WorldGrab.cancel()`; UI captures are cancelled.
  4. `router.resetForImmersionChange()` resets the detectors and eats activate until release.
  5. Palette visibility restarts its dwell, so it re-appears where the hand is.
  6. The persisted preference is updated (per app; the environment choice is per sketch, from the `.tilt` environment preset).

### 6.2 Input and visual differences in VR (`.full`)

| Topic | Mixed (MR) | Full (VR) |
|---|---|---|
| Real hands | Passthrough, composited by depth with `.upperLimbVisibility(.visible)` | `.upperLimbVisibility(.visible)` should still cut the real hands through the environment. VERIFY(INP-19) |
| Rendered hands (fallback / option) | Off | Setting "Hands in VR: System, Drawn, Both". **Drawn:** joint spheres (4 mm) and bone capsules (3 mm) from the presentation-time `HandPose`, soft rim glow, 60% alpha, depth-writing, no tracking-area value, fade out on tracking loss; dominant index tip highlighted. Default = Drawn if VERIFY shows hands are not visible in `.full`, else System. |
| Accessories | Real devices are visible in passthrough | Draw `Accessory.usdzFile` models (ModelIO → Metal) at the aim/grip pose (P1, with INP-21); fallback is a simple capsule |
| Palette theme | Glass over passthrough (dark tint, 85% alpha) | Same panel; luminance-adaptive tint against the environment's average sky luminance (renderer supplies it) |
| Ground grid during world grab | Over the real floor | Over the environment floor; always shown during grab |
| Teleport (P2) | Disabled | Enabled |
| Gestures, tracking areas, hover | Identical | Identical |
| Safety | — | System boundary; no app logic |

### 6.3 Progressive (portal)

- **Portal amount:** the Crown controls it; we never fight it.
- **Palette, cursor and live-stroke UI** must render even where the portal shows passthrough. The UI pass therefore runs without the portal stencil test. VERIFY(content drawn outside the portal mask stays visible after `drawableRenderContext.endEncoding(commandEncoder:)`) UIX-33. If it does not, Portal is hidden from the toggle and listed as a known limitation (risk R8).
- **Tools:** strokes painted outside the portal are still created and stored; whether they are visible follows the renderer's portal policy.

---

## 7. Tools

### 7.1 Tool API (port of `BaseTool.cs`)

```swift
public enum ToolKind: String, Sendable, Codable {
  case freePaint, eraser, selection, repaint, recolor, rebrush, dropper, cameraPath, teleport
}

public protocol Tool: AnyObject {                         // PlumeTools, render-thread confined
  var kind: ToolKind { get }
  func enable(_ on: Bool, ctx: ToolContext)               // EnableTool; StrokeModification tools eat activate on enable
  func update(_ f: ToolFrame, ctx: ToolContext, claims: inout InputClaims)   // UpdateTool
  func lateUpdate(_ f: ToolFrame, ctx: ToolContext)       // LateUpdateTool (pointer positioning)
  var showsPointer: Bool { get }                          // ShouldShowPointer
  var allowsWorldTransformation: Bool { get }             // AllowWorldTransformation
  var allowsWidgetManipulation: Bool { get }
  var canAdjustSize: Bool { get }
  func adjustSize(by delta01: Float, ctx: ToolContext)    // UpdateSize (detent sound every 10%)
  var size01: Float { get }
  var exitRequested: Bool { get }                         // m_RequestExit → ToolSystem returns to freePaint
}

public struct ToolFrame: Sendable {                       // canvas space only (built by ToolFrameBuilder)
  public var time: Double, sketchTimeMs: UInt32
  public var canvasScale: Float                           // Coords.CanvasPose.scale
  public var devicePose: TrTransform?                     // canvas, scale = brushScale; nil = untracked
  public var activate: GesturePhase, pressure: Float, activateClaimed: Bool
  public var preRoll: [TimedPose]                         // filled on activate .began
  public var contextClick: GesturePhase, wandActivate: GesturePhase, scaleDelta: Float
  public var selectionRay: (origin: Vec3, dir: Vec3)?     // canvas; remote dropper and selection
  public var headPosition: Vec3                           // canvas; meter labels, summon
  public var trackingLost: Bool
}
```

`ToolSystem` holds the active tool, switches on `PaletteAction.setTool` (eating activate if held), returns to `freePaint` on `exitRequested` (dropper) or on `toggleDefaultTool`, and hides the tool while the brush hand grips the world (`SketchControlsScript.cs:2109-2113`).

### 7.2 Stroke intersection: `StrokeBVH` (CPU, replaces Tilt Brush's GPU intersection, DEV-2)

Tilt Brush time-slices a CPU scan of batch subsets (`BaseStrokeIntersectionTool.cs:252-440`, budget `m_TimeSliceInMS = 1`) or uses GPU intersection. Plume uses a two-level CPU BVH per canvas.

- **Top level:** binned-SAH BVH (8 bins, leaves ≤ 4) over **batch-subset AABBs** in canvas space. One leaf entry per stroke subset `(StrokeID, batch, vertexRange, indexRange, aabb)`.
  - Built off-thread after load, then swapped in.
  - Incremental insert on commit (choose the sibling with the least area growth, refit ancestors); remove on delete/undo.
  - Full rebuild when removals exceed 20% or SAH cost grows 2×.
- **Bottom level:** for subsets with > 256 triangles, a lazily built per-subset triangle BVH, cached and evicted LRU at 32 MB.
- **Geometry access:** batch vertex and index buffers are `storageModeShared` `MTLBuffer`s on unified memory, so the BVH reads positions in place without copying. They are mutated only on the render thread, so there are no races.
- **Narrowphase:**
  - Exact sphere–triangle (closest point on triangle, Ericson §5.1.5) instead of Tilt Brush's approximate walk (DEV-2).
  - For shader-expanded families (spray, particles, `GeniusParticles`, lifetime spray), use a **capsule chain** over the stroke's control points with radius `0.5 · brushSize · brushScale · max(pressure)`, because their vertex positions do not represent the visible surface.
- **Queries:**
  - `querySphere(center:radius:budget:visit:)` is resumable across frames with a 1 ms budget, like Tilt Brush.
  - `raycast(origin:dir:maxT:) -> (StrokeID, t)?` (dropper, remote selection).
  - Both skip inactive subsets and accept a canvas filter (main, selection).
- **Perf targets** (TLS-09): build 1M-vertex sketch < 150 ms off-thread; sphere query p95 < 0.3 ms; raycast p95 < 0.5 ms on device.

### 7.3 P0 tools

**FreePaint** (default tool). Source: `Tools/FreePaintTool.cs`, `PointerManager.cs`, `PointerScript.cs`.
- **Behaviour:**
  - Positions the pointer from `devicePose` through `PointerSynthesis` (§2.3), with stencil magnetization in P1.
  - `paintingActive = !eaten && !hidden && activate.isDown && !claimed` (`FreePaintTool.cs:54-70`) → `PointerManager.enableLine` → lifecycle §3.
  - Shows the brush-size ring and a preview line when idle (TB preview line, P1).
  - `adjustSize` moves `size01` of all pointers, with a detent sound every 10%.
- **Inputs:**
  - Hands: dominant pinch; size via the palette (P1: middle-pinch drag).
  - Muse: tip or secondary force; size via the palette.
  - PS VR2: trigger; size via the dominant stick X.

**Eraser.** Source: `Tools/EraserTool.cs`, `StrokeModificationTool.cs`, `BaseStrokeIntersectionTool.cs`.
- **Behaviour:**
  - An orb at the tool attach point. Radius in pointer units 0.1–0.8 dm (1–8 cm physical), default 0.3; the size slider sets it while the eraser is active.
  - Query radius in canvas = `radius_PS / canvasScale`.
  - While hot (activate held, not eaten), `StrokeBVH.querySphere` on the main and selection canvases (TB also intersects the selection canvas layer). Each hit → `deleteStrokes([id])` in the press's undo group (DEV-1).
  - Feedback: hit tick (rate-limited), orb spin-up while hot (`EraserTool.cs:30-45`).
  - Enabling the eraser eats activate (`StrokeModificationTool.EnableTool`).
- **Inputs:** same activate per profile as FreePaint.

**Mirror (single plane).** Source: `PointerManager.cs:36-41,572-653`.
- **Behaviour:** the Tools-tab toggle sets `SymmetryMode.singlePlane` with the fixed plane of §3.6. Not undoable in P0, because there is no widget. Toggle sound on/off.
- **Inputs:** palette, ornament, quick menu (P1).

**Undo / Redo.** Source: `SketchControlsScript.cs:1340-1407`.
- **Behaviour:**
  - Palette buttons with hold-to-repeat.
  - `canUndo` additionally requires: activate not held, no world grab by the wand hand (redo: brush hand), no toss animation (`CanUndo/CanRedo`).
  - Each step is one undo group; stroke undo lands within ≤ 1 frame.
- **Inputs:** palette and ornament for all profiles; PS VR2 non-dominant face buttons 1 / 2.

**Recenter.** Source: `SketchControlsScript.cs:2049-2087`.
- **Behaviour:** `WorldGrab.requestReset()` (§8.3). Disabled while painting.
- **Inputs:** palette, ornament; PS VR2 context click while gripping; P1 two-fist hold 1 s.

**Color picker (SV-H).** Source: `Util/ColorPickerUtils.cs`, `GUI/ColorPicker*.cs`.
- **Behaviour:**
  - SV field plus vertical hue slider. HSV is computed on **gamma-space** RGB, as Tilt Brush stores colors (`StrokeRecord.color`).
  - Applies to all pointers (`PointerColor`); a live stroke keeps its color.
  - Recent swatches: 8, most-recent-first, de-duplicated (ΔE < 1 in sRGB 8-bit), pushed on stroke commit, persisted (FR-PNT-04).
- **Inputs:** palette (poke or gaze-pinch drag), ornament `ColorPicker`.

**Brush picker.** Source: `GUI/BrushGrid.cs`, `PointerScript.SetBrush` (`:631-650`).
- **Behaviour:**
  - Paged 4 × 3 grid (3 × 2 in large-target mode) of the curated catalog: descriptors whose geometry family is ported (`BrushFactory.maker != nil`).
  - On select: `SetBrushForAllPointers`. If a canvas size was used before, `brushSize = clamp(canvasScale · lastUsedSize_CS)`, otherwise `size01 = 0.5`.
- **Inputs:** palette, ornament sheet; PS VR2 off-hand stick pages.

**Size.** Source: `PointerScript.BrushSize01` (`:132-143`).
- **Behaviour:** `size01 = invLerp(√min, √max, √size)` (TB default `BrushLerp.SqrtRadius`), range from `BrushDescriptor.sizeMin/sizeMax` in pointer units. Detent sound or haptic every 0.1.
- **Inputs:** palette slider; PS VR2 stick X (`m_AdjustSizeScalar`); P1 middle-pinch drag (10 cm vertical = full range).

### 7.4 P1 tools

**Widget grab framework** (shared by selection, stencils, mirror, images). Source: `SketchControlsScript.UpdateGrab_Widget` (`:1480-1760`), `Widgets/GrabWidget.cs`, `WidgetManager.RefreshNearestWidgetLists`.
- **Behaviour:**
  - Per hand, the nearest widget by activation score; fist (or grip) inside → grab.
  - Two hands on one widget → scale; stencils infer a locked axis (`:1767-1857`).
  - Context click snaps rotation to 90° (`GrabWidget.cs:953-967`).
  - 0.1 s hold history (`kControlPointHistoryMaxTime`) for toss.
  - Far grab: gaze-pinch on the widget's tracking area, then drag by `devicePose` deltas.
- **Inputs:** hands fist or far pinch; Muse primary button (brush hand) or fist; PS VR2 grip.

**Selection.** Source: `Tools/SelectionTool.cs`, `ToggleStrokeModificationTool.cs`, `SelectionManager.cs`.
- **Behaviour:**
  - Orb sweep toggles strokes into or out of the selection canvas (`moveStrokes(to: .selection)`). The select/deselect mode toggles with context click; a double-tap of activate within 0.4 s ends the selection.
  - The selection is grabbable via the framework; Delete and Select-all are on the palette.
- **Inputs:**
  - Hands: pinch sweeps; non-dominant pinch toggles mode.
  - Muse: tip/secondary sweeps; primary toggles mode.
  - PS VR2: trigger; face button 1.

**Duplicate.** Source: `SelectionTool.cs:89-98`, `ClipboardManager.cs`.
- **Behaviour:** hold context click ≥ 0.15 s while intersecting the selection → `duplicateSelection`. Palette button.
- **Inputs:** hands: non-dominant pinch while the dominant fist holds the selection; Muse: primary hold; PS VR2: face 1 hold.

**Toss to delete.** Source: `GrabWidget.cs:442-458`, `SketchControlsScript.cs:316-320`.
- **Behaviour:** on release, if `|v + ω × r| ≥ 3 m/s` with `|r| ≤ 0.33 m`, play the toss animation and hide (undoable `widget(.hide)` / `deleteStrokes`).
- **Inputs:** all profiles: release a grab.

**Repaint / Recolor / Rebrush.** Source: `Tools/RepaintTool.cs`.
- **Behaviour:** an eraser-like orb; hits → `repaintStrokes(ids, color: recolor ? c : nil, brush: rebrush ? b : nil)`; one undo group per press.
- **Inputs:** as Eraser.

**Dropper.** Source: `Tools/DropperTool.cs:120-195`.
- **Behaviour:**
  - **Near:** the orb touching a stroke (`querySphere`) or a reference image (pixel sample) previews brush, size and color; activate picks.
  - **Remote:** if nothing is near and the activating pinch carries a `selectionRay`, `StrokeBVH.raycast` picks the nearest stroke.
  - Pick sets brush, then size (`SizeInRoomSpace`), then color, and exits to FreePaint.
- **Inputs:** hands: pinch (near) or gaze-pinch at a far stroke; Muse: tip near, aim ray far; PS VR2: trigger near, aim ray far.

**Straight edge.** Source: §3.7.
- **Behaviour:** palette toggle plus shape buttons; meter toggle.
- **Inputs:** activate; snap per profile (§3.7).

**Stencils** (cube, sphere, capsule, ellipsoid). Source: `WidgetManager.cs:681-777`, `Widgets/*Stencil.cs`, `StencilWidget.AdjustLift` (`:235`).
- **Magnetization:** when not painting, choose the best stencil with `score = 1 − dist/attractDist` (`attractDist` 0.5 pointer units = 5 cm) and attach hysteresis 0.1. When painting, snap to the active stencil's closest surface point with `rot = lookRotation(normal)`, and Kahan-summed lift (`m_PointerLiftSlope · distance_CS`). Closest-point functions are ported per shape.
- **Other behaviour:** guide-visibility toggle (undoable `StencilsVisibleCommand`); axis-locked two-hand scale.
- **Inputs:** placement from the palette (spawns 0.5 m in front); grab per the framework.

**4-way symmetry, movable mirror, summon.** Source: `PointerManager.cs:635-684,606-613`.
- **Behaviour:** `fourAroundY` (§3.6). The mirror widget is grabbable; Summon places it 1 m in front of the head, facing the user (`BringToUser`). Mode changes are undoable (`SymmetryWidgetVisibleCommand`).
- **Inputs:** palette, ornament.

**Reference images.** Source: `Widgets/ImageWidget.cs`, `ReferenceImageCatalog.cs`.
- **Behaviour:**
  - Imported via the SwiftUI `PhotosPicker` / `fileImporter` window, then placed 0.6 m in front of the head.
  - Grab, scale and toss via the framework; the dropper samples it; saved through metadata `ImageIndex` (file-format spec).
- **Inputs:** framework.

**Pin to room** (WorldAnchor). Source: new (research 04 §4.4).
- **Behaviour:**
  - Create a `WorldAnchor` at the scene origin and store `{anchorID, anchorFromScene}` in the sidecar.
  - On load, wait ≤ 2 s for the anchor in `anchorUpdates`; else use default placement plus a toast.
  - World grab edits `anchorFromScene`; re-anchor on release, debounced 1 s.
  - Unpin removes the anchor.
- **Inputs:** palette Tools (P1), ornament.

### 7.5 P2 tools (post-1.0)

| Tool | Source | Behaviour summary | Inputs |
|---|---|---|---|
| Camera paths | `Tools/CameraPathTool.cs:20-27`, `Widgets/CameraPath*.cs` | Place and drag position/rotation/speed/FOV knots; record from the brush pose; preview; knot list in a SwiftUI window; knots are widgets (tracking-area budget: pages of ≤ 32 knots) | Activate places; framework grabs; aim/gaze-pinch for far knots |
| Layers | `SceneScript.cs` (`m_LayerCanvases`), Open Brush layer extension (`StrokeExtension.layer`) | One canvas per layer, each with its own `sceneFromCanvas`; tools target the active canvas (`ToolFrameBuilder` uses its mapping); layer panel in SwiftUI; P2 canvas-grab mode moves one layer (`SketchControlsScript.cs:647-659`) | Palette/ornament layer picker |
| Teleport | `Tools/TeleportTool.cs:20-60,103-110` | `.full` immersion only; parabolic arc from the brush aim; release teleports by translating `worldFromScene` by the negative displacement with the reset fade; bounds from the environment | Hands: pinch-hold aim; Muse: tip; PS VR2: trigger |

---

## 8. World manipulation

Port of `SketchControlsScript.UpdateGrab_World` (`:2089-2287`) with `TwoHandTransform` (already ported). This is world-space logic in PlumeInput (`WorldGrab`). It writes `worldFromScene` (or `anchorFromScene` when pinned).

### 8.1 State machine

```
            both grips down ∧ allowed                   either grip up
   idle ───────────────────────────────► grabbing ───────────────────────► releasing (150 ms grace)
    ▲  ▲                                   │  ▲                                │       │
    │  │                                   │  └──── grip back within 150 ms ───┘       │ grace elapsed
    │  └───────────────────────────────────┼──────────────────────────────────────────┘
    │                    reset requested   ▼
    │   grips changed ◄─ resetDone ◄─ fadeIn ◄─ snap pose ◄─ fadeOut ◄─ resetting
```

- **Allowed** = active tool `allowsWorldTransformation` ∧ no active stroke (`!IsMainPointerCreatingStroke`) ∧ not loading ∧ state ≠ `resetDone` (TB `GrabWorldState.ResetDone` blocks grabbing until the grips change).
- **Grips:**
  - Hands: fist detectors (engage curl 0.75 / release 0.55, engage delay 60 ms, dropout grace 150 ms).
  - Two-hand-pinch mode: both non-UI pinches within 200 ms.
  - Muse + hand: primary button + non-dominant fist.
  - PS VR2: grip buttons.
- **Grab points:**
  - Palm centers (hands), filtered with One-Euro `grabPoint`, rotation from the wrist; stylus aim; PS VR2 `grip` location.
  - On entering `grabbing` (and on resuming from `releasing`), the previous poses are initialized to the current ones, so there is never a jump.
- **Update:** `TwoHandTransform.twoPointObjectTransformation(l0,r0,l1,r1,obj0, deltaScaleMin: 0.1/s, deltaScaleMax: 10/s, rotationAxisConstraint: .unityUp)`.
  - Yaw only, so upright is guaranteed.
  - Scene scale clamped to 0.1×–10× (`m_WorldTransformMinScale/MaxScale`, `SketchControlsScript.cs:295-296`).
  - A clamp bump sound fires at the limit.
  - Tilt Brush's room-fence push-back (`MakeValidScenePose`) is dropped (DEV-5).
- **Side effects while grabbing:**
  - eat activate;
  - hide the tool and pointer;
  - hide the palette (wand grip);
  - widgets not dormant (`:2232-2236`).
- **P1 one-hand translate:** a single fist in empty space (not on a widget) translates only, with no rotation or scale. A second fist upgrades to the two-hand grab with re-initialized prev poses.

### 8.2 Feedback

- **Ground grid:**
  - Fades in when both grips are active, out otherwise. Color (0, 1, 1, 0.2), fade speed 8 /s (`m_GrabWorldGridColor`, `m_GrabWorldFadeSpeed`, `:2214-2223`).
  - It is drawn in **scene space at scene y = 0**: a 1 m grid, 10 m radius, distance-faded. It moves, turns and scales with the grab, which makes the world motion legible.
  - Reduce Motion: no fade, shorter radius (5 m).
- **Scale readout:** "1.0×" label (2 decimals below 1×) at the midpoint between the grip points, billboarded, visible during the grab.
- **Audio:** grab sound at the midpoint, a loop whose volume follows the smoothed |d scale/dt| (`:2177-2183`), a release sound, and the clamp bump.

### 8.3 Reset (recenter) with fade

- **Triggers:**
  - palette or ornament Recenter;
  - PS VR2 context click while gripping (`:2259-2271`);
  - P1: both fists held still for 1 s (< 1 cm, < 3°);
  - `onWorldRecenter` (Digital Crown long press): recompute placement unless pinned.
- **Sequence (`UpdateWorldTransformReset`, `:2058-2087`):**
  1. Eat activate, eat both grips, eat scale.
  2. Fade out over 125 ms (fade speed 8 /s).
  3. Snap `worldFromScene = ScenePlacement.resetPose(head:)` (§8.4).
  4. Fade in over 125 ms.
  5. Enter `resetDone`.
- **How the fade works per mode:**
  - `.full`: fade to black.
  - `.mixed` and `.progressive`: fade the **sketch's** alpha through the renderer's `sceneFade` uniform. Darkening passthrough is not appropriate (DEV-4).
  - Reduce Motion: instant snap, no fade.

### 8.4 Default placement

`ScenePlacement` lives in PlumeRender, next to `CanvasMapping`.
- **User origin** = the floor point under the head (world y = 0, the ImmersiveSpace floor origin) with the head's yaw. VERIFY(floor origin in `.mixed` CompositorLayer spaces) TLS-16.
- **New sketch:** `worldFromScene = userOrigin`. This is Tilt Brush's identity scene pose relative to the user, and it puts the canvas origin (and the P0 mirror plane) under the user.
- **Loaded sketch:** `worldFromScene = userOrigin · K·sceneTransformTB·K⁻¹`, using the `.tilt` metadata scene transform (`InitialSketchTransform`).
- **Pinned sketch:** `room_from_anchor · anchorFromScene`.

---

## 9. Task breakdown

Estimates are ideal engineer-days. "ext:" marks a dependency on another spec's work (renderer RND, SketchModel SKM, StrokeKit families GEO, PlumeLab LAB).

Test paths:
- **mac** = `swift test` on any Mac;
- **sim** = visionOS simulator with replay or pointer-as-pinch;
- **dev** = Vision Pro;
- **lab** = PlumeLab on macOS.

### 9.1 Spikes

| ID | Title | Est. | Depends on | MS | Acceptance criteria | Test path |
|---|---|---|---|---|---|---|
| SPK-04 | `onSpatialEvent` semantics in a CompositorLayer | 2 | INP-07 | M1 | Written report answering: which kinds (indirect/direct pinch, pointer, pencil) arrive with and without a tracking-area hit; `trackingArea` 0 vs nil; `chirality`, `devicePose`, `selectionRay` availability and coordinate space; timestamp base and lag vs hand-anchor pinch (sets `uiArbitrationFrames`); event rate before and after background/foreground; behaviour with PS VR2 trigger and Muse tip; background area without hover still reports its ID | dev + sim |
| SPK-01 | Bare-hand stroke quality and pinch source | 3 | INP-05, INP-06, INP-07, INP-08 | M1 | Decision record: paint trigger (system vs custom pinch) with measured begin latency, false-begin and missed-begin rates (≥ 200 pinches); tuned pinch/fist thresholds and One-Euro presets; tip jitter at rest ≤ 1.5 mm RMS and tip lag at 1 m/s ≤ 25 ms (NFR-02) or a documented gap; pre-roll windows without start hooks; `pointerAngleHands`; recorded fixtures checked in | dev |
| SPK-06 | Palette on device | 3 | UIX-07, UIX-08, UIX-09, UIX-10, UIX-11, UIX-12, UIX-15 | M2 | §5.8 executed; §5.9 P1–P8 pass with defaults or tuned values, or the detach default is adopted and a risk filed; anchor variant chosen; palette fixtures recorded | dev |

### 9.2 Input (INP)

| ID | Title | Est. | Depends on | MS | Acceptance criteria | Test path |
|---|---|---|---|---|---|---|
| INP-01 | `InputFrame` v2 and Codable value types (`TrTransform`, `HandPose`, `RawInput`, `SpatialEventSample`, `AccessorySample`) | 1.5 | — | M0 | Fields of §1.5.1; JSON round-trip equality tests; existing PlumeInput tests still pass | mac |
| INP-02 | `InputClock` (mach seconds ↔ `LayerRenderer.Clock` ↔ event timestamps) | 0.5 | INP-01 | M0 | Conversions unit-tested; event-timestamp base marked VERIFY and confirmed in SPK-04 | mac |
| INP-03 | `SPSCRing` with `Synchronization.Atomic`, overflow counter | 1 | — | M0 | Producer/consumer stress test (1M items, 2 threads) loses nothing below capacity, counts drops above it; no locks | sim |
| INP-04 | `CanvasMapping` (PlumeRender/SceneGraph) | 1.5 | INP-01 | M0 | §2.2 invariants tested: round trip < 1e-5 m, pose scale = brushScale, +Y preserved under yaw, matrix equals composed transforms | mac |
| INP-05 | `ReplayInputSource` + `InputRecorder` (JSONL v1, frame and raw levels, realtime and stepped modes) | 2 | INP-01 | M0 | Record → replay reproduces identical `InputFrame` sequences; header versioning; 60 s file loads < 200 ms | mac + sim |
| INP-06 | `HandInputSource` (ARKit joints → `HandPose`) | 1.5 | INP-01, ext: RND frame loop | M1 | Joint mapping verified against the ARKit skeleton overlay on device; `handAnchors(at:)` called only on the render thread | dev |
| INP-07 | `SpatialEventSource` (producer + consumer, ID mapping, coalescing, overflow cancel) | 1.5 | INP-03 | M1 | Began/ended never lost under 10× event bursts; overflow cancels open interactions; simulator pointer events arrive | sim + dev |
| INP-08 | Render-thread input stage (`trackableAnchorTime`, head pose, stage order, debug HUD) | 2 | INP-06, INP-07, ext: RND | M1 | HUD shows profile, phases, claims and source timestamps; input sampled after `optimalInputTime`; order UI → tools → world grab | dev |
| INP-09 | `InputRouter`, hands profile (paint trigger per SPK-01, fist, middle pinch, poke-zone eat, pressure modes) | 2.5 | SPK-01, INP-08 | M2 | Replay fixtures: correct activate/grip phases; zero activates during UI-claimed fixtures; two-hand-pinch mode discards the provisional stroke | mac |
| INP-10 | `InputClaims` and eat semantics (§1.6), UI arbitration window | 1.5 | INP-09 | M2 | Table §1.6 cases unit-tested one by one; custom-pinch + late UI event never yields a stroke | mac |
| INP-11 | `HandBrushEstimator` v2 (ring history, `pose(at:)`, pre-roll, prediction clamp) | 1.5 | SPK-01 | M2 | Interpolation tests; pre-roll returns the exact window; clamp limits a synthetic 10 cm spike to 2 cm | mac |
| INP-12 | Brush pointer synthesis (pointer angle, 180° flip, per-profile offsets) | 1 | INP-04, INP-11 | M2 | §2.3 ribbon-facing test passes; Muse angle 0 | mac |
| INP-13 | Simulator pointer-as-pinch brush source | 1 | INP-07, SPK-04 | M2 | In the simulator a mouse drag paints a stroke at 0.5 m along the ray; scroll changes depth | sim |
| INP-14 | Dropout grace and tracking-loss cancel (hands) | 1 | INP-09 | M2 | Fixture with 80 ms gap keeps one stroke; 300 ms gap ends it and eats activate until release | mac + dev |
| INP-15 | Handedness (role swap) and grip-mode settings; profile debounce | 1 | INP-09 | M3 | Left-handed fixtures mirror right-handed results; settings persist; no profile switch mid-press | mac + dev |
| INP-16 | `InputTuning.json` + Settings > Advanced | 1 | INP-09 | M3 | Every threshold in §1.6, §5 and SPK-01 outputs is data-driven; live edit applies next frame | sim |
| INP-17 | Speed → pressure mode | 0.5 | INP-09 | M3 | Curve unit-tested; setting toggles | mac |
| INP-18 | Latency instrumentation (signposts, tip-lag estimator) | 1 | INP-08 | M3 | Instruments shows input-stage spans; tip-lag estimate logged per session | dev |
| INP-19 | VR hands: `upperLimbVisibility` config and rendered-hands fallback | 2 | INP-06, UIX-28, ext: RND | M3 | VERIFY result recorded for `.full`; drawn hands track at presentation time, depth-correct, setting System/Drawn/Both | dev + lab |
| INP-20 | Immersion-switch input continuity | 1 | INP-08, TLS-03 | M3 | Switching mid-stroke keeps the stroke, eats activate, cancels grabs and captures; works whether or not the layer renderer is re-created (VERIFY recorded) | sim + dev |
| INP-21 | `AccessoryInputSource` (discovery, `Accessory(device:)`, `updateAccessories`, `predictAnchor`, aim/"tip"/grip poses, disconnects) | 2.5 | INP-08 | M4 | Muse and PS VR2 poses at the anchor time; hot-plug works; disconnect within 1 frame of the GC notification; correction mode VERIFY resolved | dev |
| INP-22 | Muse mapping (tip/secondary pressure, primary = grip, aligned input state) | 2 | INP-21 | M4 | Pressure curve recorded; air and surface strokes; no lost button edges at queue depth 32 | dev |
| INP-23 | PS VR2 mapping (element enumeration, table, analog trigger, sticks, hold-repeat) | 2.5 | INP-21 | M4 | Element-name table checked in; trigger analog works (live input or latch fallback); full §1.5.6 column works | dev |
| INP-24 | Profile selection and auto-handedness from held chirality | 1 | INP-21 | M4 | Picking up / putting down a device switches profile only between presses; Muse in the left hand makes left dominant | mac + dev |
| INP-25 | Haptics service (CoreHaptics per accessory, §4.7 sites) | 1 | INP-22, INP-23 | M4 | Every §4.7 event fires a transient on the right device | dev |
| INP-26 | Middle-pinch size gesture (P1) | 1 | INP-09, TLS-13 | M4 | 10 cm vertical drag spans the size range; ring preview and detent ticks; no conflict with paint pinch | mac + dev |
| INP-27 | Background/foreground and provider recovery | 1 | INP-08 | M5 | After 10 background cycles, event rate and hand tracking recover (forum report of 90 → 22 Hz checked) | dev |

### 9.3 In-scene UI (UIX)

| ID | Title | Est. | Depends on | MS | Acceptance criteria | Test path |
|---|---|---|---|---|---|---|
| UIX-01 | PlumeUI target: node tree, layout, palette model | 2 | INP-01 | M2 | Layout snapshot tests (mm rects) for all tabs, both handedness, large mode | mac |
| UIX-02 | Hit-testing (ray-plane, sphere-plane, capture) | 1 | UIX-01 | M2 | Edge, margin and miss cases tested | mac |
| UIX-03 | Interaction state machine (§4.4) | 2 | UIX-02, INP-10 | M2 | All transitions unit-tested per source; captured control ignores other sources | mac |
| UIX-04 | UI render pass (SDF quads, atlas, after composite, reverse-Z depth, render values) | 2.5 | ext: RND | M2 | Palette renders in sim and lab; depth-tested against strokes; no bloom on UI | sim + lab |
| UIX-05 | Tracking-area registrar (ID encoding with generation, background areas, budget, MSAA resolve hook) | 1.5 | UIX-04 | M2 | Unique-ID assertion; budget cap logs; gaze-pinch in sim returns the right ID; stale-generation `.ended` ignored | sim + dev |
| UIX-06 | `AtlasBuilder` (`ImageRenderer`, brush PNGs, mips, mm sizes) | 2 | UIX-04 | M2 | Atlas for all P0 glyphs < 2 pages; rebuild on locale change | sim |
| UIX-07 | Palette anchoring and filtering (§5.1) | 1.5 | UIX-01, INP-09 | M2 | `fastMotion` and rest fixtures meet the §5.9 jitter and per-frame limits | mac |
| UIX-08 | Palette latch (§5.2) | 1.5 | UIX-07 | M2 | `pinchJitter`: 0 mm displayed motion; engage/release ≤ 5 mm/frame; 80 mm release rule | mac |
| UIX-09 | Palette visibility state machine (§5.3) | 1.5 | UIX-07 | M2 | `raise`, `lower`, `palmUp`, `flipToBack`, `occlusion` fixtures pass | mac |
| UIX-10 | Poke detector (§5.5: depth, hysteresis, approach, debounce, push-through) | 1.5 | UIX-03 | M2 | `pokeSequence` and `swipeThrough` fixtures pass, including ±3 mm noise | mac + dev |
| UIX-11 | Depth/occlusion: palette depth, contact ring, occluded-fingertip rule | 1 | UIX-04 | M2 | On device, the finger in front of the palette occludes it; ring visible when pressed; untracked tip cancels after 100 ms | dev |
| UIX-12 | Palette v0 content (≈ 10 brushes, undo/redo, size slider, Paint/Eraser stubs) | 1.5 | UIX-03, UIX-04, UIX-05, UIX-06, TLS-13 | M2 | M2 demo: change brush and size, undo/redo via poke and gaze-pinch | sim + dev |
| UIX-13 | `HandFixtures` synthetic sequences (§5.7) | 1.5 | INP-01 | M2 | All §5.7 fixtures generated at 90 Hz; skeleton passes `HandPose` sanity checks (palm length, curl) | mac |
| UIX-14 | PlumeLab `SimulatedHandsSource` (mouse/keyboard) | 2 | UIX-13, ext: LAB | M2 | Every §5.7 key binding works; palette and painting usable in PlumeLab | lab |
| UIX-15 | Palette Test Mode harness + JSON metrics | 1.5 | UIX-12 | M2 | Logs attempts, hits, wrong hits, false strokes, latencies, per-frame pose deltas; report viewer script | dev |
| UIX-16 | Slider and `ColorField2D` (continuous values, detents) | 2 | UIX-03 | M3 | Poke drag and gaze-pinch drag both set values within ±2% of the target | mac + dev |
| UIX-17 | `TabBar` + `PagedGrid` brush picker | 2 | UIX-16 | M3 | Paging by chevrons, dots and poke-swipe; generation bump on page change | mac + sim |
| UIX-18 | Color tab (SV-H, hue, 8 recent swatches) | 1.5 | UIX-16, TLS-13 | M3 | FR-PNT-04 AC; colors round-trip through save exactly | mac + sim |
| UIX-19 | Tools tab (Paint, Eraser, Mirror, Recenter, View, undo/redo hold-repeat) | 1 | UIX-17 | M3 | All P0 tool actions reachable; hold-repeat timing 0.5 s / 0.12 s | sim + dev |
| UIX-20 | Spatial audio feedback service | 2 | INP-08 | M3 | All §4.7 sounds; listener follows the head; event→sound < 30 ms (VERIFY) | dev |
| UIX-21 | Animation and Reduce Motion | 1 | UIX-04 | M3 | Springs per §4.7; Reduce Motion removes scale and slide | sim |
| UIX-22 | Tooltips (poke-hover 300 ms, press-and-hold) | 0.5 | UIX-10 | M3 | Label appears without a click; never on gaze alone | dev |
| UIX-23 | Studio ornament mirror, `PaletteMirror` bridge, VoiceOver labels | 2 | UIX-19 | M3 | FR-APP-01: every P0 action via VoiceOver with hand tracking off; state mirrors within 100 ms | sim + dev |
| UIX-24 | Cursor visuals, toasts, lost-tracking tint, eraser orb, mirror plane indicator | 1.5 | UIX-04 | M3 | Visual checklist in DT-01/DT-07/DT-08 | dev |
| UIX-25 | Ground grid and scale readout | 1 | TLS-14 | M3 | Grid in scene space follows the grab; readout accurate to 0.01× | sim + dev |
| UIX-26 | Detach/pin palette mode | 1 | UIX-08 | M3 | ⇱ detaches to the §5.6 pose; title-bar grab moves it; re-attach; persisted default | sim + dev |
| UIX-27 | Large-target mode and left-handed mirrored layout | 1 | UIX-17, INP-15 | M3 | 40 mm targets and 3 × 2 grid; mirrored layout snapshot tests | mac + dev |
| UIX-28 | Immersion toggle (palette + ornament), `onImmersionChange` sync, state preservation | 1.5 | UIX-19, UIX-23, ext: RND | M3 | MR ↔ VR from both entry points; every §6.1 preserved item verified after switch | sim + dev |
| UIX-29 | Palette tuning pass (sizes, offsets, thresholds from SPK-06) | 1 | SPK-06, UIX-17 | M3 | §5.9 re-run on the full palette passes | dev |
| UIX-30 | Aim-ray UI for controllers (laser, own hover, trigger click) | 1.5 | INP-23 | M4 | ≥ 95% aim-click success on 28 mm targets at 0.45 m; no stroke while aiming at UI | dev |
| UIX-31 | Controller palette mount on grip + stick paging | 1 | UIX-30 | M4 | Palette rides the off-hand grip; snap paging with jiggle settle | dev |
| UIX-32 | Radial quick menu | 2 | UIX-03, INP-26 | M4 | Open on hold, select by direction ≥ 4 cm, commit on release; gaze-pinch on slots works | mac + dev |
| UIX-33 | Progressive (portal) UI behaviour | 1 | UIX-28 | M4 | VERIFY outcome recorded; Portal segment enabled only if UI stays visible outside the portal | dev |
| UIX-34 | In-scene UI localization and accessibility audit | 1 | UIX-23 | M5 | Pseudo-locale and RTL atlas pass; NFR-07 checklist signed off | sim |

### 9.4 Tools (TLS)

| ID | Title | Est. | Depends on | MS | Acceptance criteria | Test path |
|---|---|---|---|---|---|---|
| TLS-16 | Default scene placement (`ScenePlacement`, user origin, loaded scene transform) | 1 | INP-04 | M1 | A loaded `.tilt` appears where TB would place it relative to the user; unit tests for K conjugation | mac + dev |
| TLS-01 | PlumeTools target: `Tool`, `ToolSystem`, `ToolFrame`, `ToolContext`, `ToolFrameBuilder` | 1.5 | INP-01, INP-04 | M2 | Tool switching, exit-to-default and eat-on-enable unit-tested | mac |
| TLS-02 | `Pointer` port (create, keeper rule, update, detach, discard) | 2.5 | TLS-01, ext: GEO families | M2 | Keeper-rule tests: CP count equals keepers + 1; out-of-verts stops appends | mac |
| TLS-03 | `PointerManager` state machine and pre-roll begin | 2 | TLS-02, INP-11 | M2 | Replay fixture produces deterministic `StrokeRecord`s (snapshot); pre-roll CPs precede the begin time | mac |
| TLS-04 | FreePaint tool and live-stroke upload | 1.5 | TLS-03, ext: RND live stroke | M2 | M2 demo: paint with hands on device; replay paints in sim | sim + dev |
| TLS-05 | SketchModel hand-off (`NewStroke`, undo groups, sketch clock) | 1.5 | TLS-03, ext: SKM commands | M2 | Committed strokes save and reload (Open Brush opens them); one press = one undo group | mac |
| TLS-06 | Undo/redo rules and hold-repeat | 1 | TLS-05 | M2 | `canUndo` rules tested; undo ≤ 1 frame on device (signpost) | mac + dev |
| TLS-07 | Tracking-loss cancel in the lifecycle | 0.5 | TLS-03, INP-14 | M2 | Gap fixture: stroke kept, no restart until release | mac |
| TLS-13 | Brush, color and size plumbing (`SetBrushForAllPointers`, sqrt-lerp size, last-used canvas size) | 1 | TLS-02 | M2 | Size01 mapping matches TB formulas; brush switch keeps canvas size | mac |
| TLS-08 | Line split at vertex limits | 1 | TLS-03 | M3 | 60 s replay produces multiple strokes, no gaps > 1 segment, all in one undo group; Open Brush loads them (FR-PNT-09) | mac |
| TLS-09 | `StrokeBVH` (two-level, incremental, resumable queries, raycast) | 3 | TLS-05 | M3 | Correctness vs brute force on fixtures; §7.2 perf targets on device | mac + dev |
| TLS-10 | Narrowphase (exact sphere–triangle, capsule fallback, shared-buffer reads) | 1.5 | TLS-09 | M3 | Particle and spray strokes erasable; no false hits beyond radius + 1 mm | mac |
| TLS-11 | Eraser tool | 1.5 | TLS-10 | M3 | FR-PNT-07 AC; one undo restores a whole sweep | sim + dev |
| TLS-12 | Single-plane mirror (P0) with `IsGroupContinue` | 1.5 | TLS-03 | M3 | Mirrored strokes keep handedness (positive scale); identical head timestamps; flags saved; undo removes both (FR-PNT-08) | mac + dev |
| TLS-14 | `WorldGrab` state machine (§8.1) | 2 | INP-10 | M3 | Replay fixtures: no jump on begin/resume; clamps 0.1–10; yaw only; eat semantics | mac + dev |
| TLS-15 | Recenter and reset fade, `onWorldRecenter` | 1 | TLS-14, TLS-16 | M3 | Fade 125 + 125 ms; `resetDone` blocks grab until grips change; Reduce Motion snaps | sim + dev |
| TLS-17 | Draw disallowed at the complexity limit | 0.5 | TLS-03 | M3 | No stroke starts above the hard limit; sound and toast | mac |
| TLS-18 | Replay regression suite (golden `StrokeRecord` snapshots from recorded sessions) | 2 | INP-05, TLS-04 | M3 | CI runs ≥ 6 replays (§10.2) on mac and sim; diffs fail the build | mac + sim |
| TLS-19 | Widget grab framework | 3 | TLS-14 | M4 | Near and far grab, two-hand scale, axis lock, rotation snap, hold history | mac + dev |
| TLS-20 | Selection tool + `SelectionManager` | 3 | TLS-10, TLS-19 | M4 | Sweep select/deselect, double-tap end, grab selection, select all, delete | mac + dev |
| TLS-21 | Duplicate and toss-to-delete | 1.5 | TLS-20 | M4 | Duplicate gesture per profile; toss ≥ 3 m/s hides; undoable | mac + dev |
| TLS-22 | Repaint / Recolor / Rebrush | 1 | TLS-10 | M4 | Hits recolor and rebrush per mode; one undo per press | mac + dev |
| TLS-23 | Dropper (near + remote via `selectionRay`, image sampling) | 1.5 | TLS-10, TLS-27 | M4 | Remote pick of a stroke 3 m away; brush, size, color applied; exits to FreePaint | dev |
| TLS-24 | Straight edge (creators, guide, snap, gesture, proxy draw-in, meter) | 3 | TLS-03 | M4 | Golden CP tests vs C# formulas; snap cones; 16-frame draw-in | mac + dev |
| TLS-25 | Stencils and magnetization | 3 | TLS-19 | M4 | Closest-point tests per shape; hysteresis; lift accumulates (Kahan) | mac + dev |
| TLS-26 | 4-way symmetry, mirror widget, summon | 1.5 | TLS-12, TLS-19 | M4 | 4 pointers with identical timestamps; widget grab; undoable mode change | mac + dev |
| TLS-27 | Reference images | 2 | TLS-19 | M4 | Import, place, grab, scale, toss, save/load via `ImageIndex` | sim + dev |
| TLS-28 | Pin to room (WorldAnchor) | 2 | TLS-16 | M4 | Relaunch in the same room restores placement (FR-WLD-05); missing anchor → default + toast | dev |
| TLS-29 | One-hand world translate + pointer-angle setting | 1 | TLS-14, INP-12 | M4 | Single fist translates only; upgrade to two-hand without jump; angle slider 0–60° | mac + dev |
| TLS-30 | Tools performance pass | 1 | TLS-11 | M5 | Eraser and dropper hold 90 fps in a 1M-vertex sketch (NFR-01) | dev |
| TLS-31 | Camera paths (P2, first slice) | 3 | TLS-19 | post-1.0 | Knots place, edit, preview | dev |
| TLS-32 | Layers (P2) | 3 | ext: SKM layers | post-1.0 | Open Brush layer files round-trip; tools target the active layer | mac + dev |
| TLS-33 | Teleport (P2, full immersion) | 2 | TLS-15 | post-1.0 | Arc, bounds, fade; disabled outside `.full` | dev |

### 9.5 Totals per milestone

| Milestone | Tasks | Ideal days |
|---|---|---|
| M0 Bootstrap | 5 (INP-01–05) | 6.5 |
| M1 First Light | 6 (INP-06–08, SPK-01, SPK-04, TLS-16) | 11 |
| M2 First Stroke | 30 (INP-09–14, UIX-01–15, TLS-01–07, TLS-13, SPK-06) | 47.5 |
| M3 MVP Alpha | 29 (INP-15–20, UIX-16–29, TLS-08–12, TLS-14, TLS-15, TLS-17, TLS-18) | 39.5 |
| M4 Beta | 21 (INP-21–26, UIX-30–33, TLS-19–29) | 38 |
| M5 1.0 | 3 (INP-27, UIX-34, TLS-30) | 3 |
| Post-1.0 (P2) | 3 (TLS-31–33) | 8 |
| **Total** | **97** | **153.5** |

---

## 10. Test scripts

### 10.1 Device test scripts (Vision Pro)

Run on a debug build with the input HUD (INP-08) available. Unless stated otherwise:
- `.mixed` immersion;
- right-handed;
- hands profile;
- seated, then standing;
- normal room lighting.

"Stroke log" means the debug overlay listing committed strokes (CP count, flags, group).

| ID | Interaction | Steps | Expected result |
|---|---|---|---|
| DT-01 | Pinch to paint, pre-roll | 1. Open a new sketch. 2. Lower the left hand. 3. With the right hand, pinch and draw a 30 cm horizontal line at chest height, then release. 4. Repeat 10 times at different speeds. | A stroke appears within 1 frame of the pinch and starts where the fingers met (no hook, no missing first 1–2 cm). The ribbon faces you. Each release ends the stroke. 10 strokes in the log, CP counts > 2. |
| DT-02 | UI pinch never paints | 1. Raise the left hand to show the palette. 2. Look at each palette control and pinch with the right hand (20 pinches). 3. Look at gaps between buttons and pinch (10). 4. Look at a button, pinch and drag 20 cm away, release. | Controls activate on release; gaps do nothing. **No stroke is created** (log unchanged). Drag-away cancels the button. |
| DT-03 | Poke | 1. Show the palette. 2. Poke each button on the Brushes tab with the right index finger. 3. Poke and slide 2 cm off a button before withdrawing. 4. Poke the size slider and drag. | Each poke selects the intended brush with a click sound and press animation. Slide-off cancels. The slider follows the finger with detent ticks every 10%. |
| DT-04 | Palette show/hide | 1. Raise the left hand, palm sideways. 2. Lower it to the hip. 3. Raise it palm-up. 4. Flip it, back toward the eyes. 5. Make a fist while raised. 6. Hide the hand behind your back for 1 s, then bring it back. | 1: appears within 300 ms. 2: fades out. 3–5: palette hidden. 6: reappears at the new position without sliding. |
| DT-05 | Brush picker | 1. Brushes tab, page through with chevrons and a poke-swipe. 2. Pick 5 brushes and paint one stroke each. | Pages change with a swish. Each stroke uses the picked brush. Size is kept across brush switches. |
| DT-06 | Color picker | 1. Color tab. 2. Drag the SV field by poke, then by gaze-pinch drag. 3. Change hue. 4. Paint 3 strokes in 3 colors. 5. Tap a recent swatch. | The field responds to both inputs. Strokes have the chosen colors. 3 new swatches appear most-recent-first; tapping one restores it. |
| DT-07 | Size | 1. Set the size slider to min, then max. 2. Paint at each. 3. Observe the cursor ring. | The cursor ring shows the size live. Strokes match the ring. Detent ticks are heard. |
| DT-08 | Undo/redo | 1. Paint 5 strokes. 2. Poke Undo 5 times. 3. Hold Redo for 2 s. 4. Paint, then try Undo while still pinching. | Each undo removes one stroke within a frame. Redo holds repeat after 0.5 s and restores all. Undo is ignored while painting. |
| DT-09 | Eraser | 1. Paint 6 overlapping strokes, including a particle brush (Stars). 2. Select Eraser. 3. Pinch and sweep through 3 strokes. 4. Undo once. | The orb shows at the brush tip. Touched strokes vanish with ticks, including the particle stroke. One undo restores all 3 (one press = one group). |
| DT-10 | Mirror | 1. Toggle Mirror on (a plane indicator appears). 2. Paint a curve to your left. 3. Undo. 4. Save and reopen. | A mirrored stroke appears on the right with the same handedness of ribbon twist. Undo removes both. After reopening, both strokes exist; the log shows `isGroupContinue` on the second. |
| DT-11 | Two-fist world grab | 1. Paint a few strokes. 2. Make two fists and move them together. 3. Rotate them around each other. 4. Spread them apart, then together to the limits. 5. Release one fist briefly (< 150 ms) and close it again. | The sketch follows the hands. Rotation is yaw only. A cyan grid and a scale readout appear. Scale stops at 0.10× and 10.0× with a bump sound. The brief release causes no jump. The palette and cursor hide during the grab. |
| DT-12 | Recenter | 1. Grab the world, move it away and scale it. 2. Poke Recenter. 3. Immediately keep both fists closed. | The sketch fades out and in at its default placement (125 + 125 ms). World grab does not resume until the fists reopen and close again. |
| DT-13 | Tracking loss mid-stroke | 1. Start a stroke and sweep the hand quickly out of view to the side for ~0.5 s while pinching. 2. Bring it back still pinching. 3. Release. 4. Repeat with a brief (< 0.1 s) occlusion by the other hand. | 1–3: the stroke ends where tracking was lost (amber then red cursor), and **no new stroke starts** until you release and pinch again. 4: one continuous stroke. |
| DT-14 | Long stroke split | 1. Choose a dense brush (Fire). 2. Paint one continuous scribble for 60 s. | Several strokes in the log, visually continuous; one Undo removes the whole scribble. The saved file opens in Open Brush. |
| DT-15 | Left-handed | 1. Settings: left-handed. 2. Repeat DT-01, DT-03, DT-04 with hands swapped. | The palette is on the right wrist with mirrored layout. All expectations hold. |
| DT-16 | Ornament and VoiceOver | 1. Turn on VoiceOver. 2. Using only the Studio ornament, change brush, color and size, toggle mirror, undo, redo, recenter, switch MR/VR. 3. Turn VoiceOver off; change the brush on the palette and watch the ornament. | Every action works with spoken labels. The ornament reflects palette changes within 100 ms. |
| DT-17 | Save and interop | 1. Paint 10 strokes with 3 brushes, mirror on for 2. 2. Save. 3. Open the file in Open Brush 2.x on PC. | Loads without warnings, same strokes and colors (FR-FIL-04). |
| DT-18 | Immersion toggle (M3) | 1. Paint 3 strokes in MR. 2. Tools tab → VR. 3. Check hands, palette, tool, brush, color, undo. 4. Start a stroke with the right hand and, while still pinching, look at the ornament's View picker and pinch with the left hand to choose MR. | Step 4 keeps the in-progress stroke (finalized, not lost). In VR the hands are visible (system or drawn per setting). All state is preserved. Undo still removes the last strokes. No stroke is created by the toggle pinch. |

**DT-P Palette acceptance script** (SPK-06 at M2; repeated at M3 on the full palette, UIX-29). Uses Palette Test Mode (UIX-15), which logs every metric. Three testers (one left-handed); each run takes about 15 min.

| Step | Procedure | Pass criterion (from §5.9) |
|---|---|---|
| P-1 | Test Mode highlights a random 28 mm target 50 times; poke it each time. | ≥ 48/50 correct hits; ≤ 1 wrong-control activation |
| P-2 | 40 random targets; look and pinch with the right hand. | ≥ 38/40 |
| P-3 | 50 pinches on controls and gaps, mixing left- and right-hand pinches. | **0** false strokes logged |
| P-4 | Poke and gaze-pinch 20 times each while deliberately pinching with the left (palette) hand in between. | Logged displayed motion while latched = 0.0 mm; max per-frame delta at engage/release ≤ 5 mm |
| P-5 | Hold the palette still and look at it for 5 s, 3 times. | Displayed position jitter ≤ 2 mm RMS |
| P-6 | Raise the hand from the hip 20 times. | Fully visible ≤ 300 ms in ≥ 18/20 |
| P-7 | Turn the hand palm-up 10 times and flip the back of the hand toward the eyes 10 times; then operate the palette for 2 min. | Palette hidden 20/20; system Home or Control Center appears ≤ 2 times during the operating period |
| P-8 | Hide the hand behind the back for 1 s and return it, 10 times. | Reappears ≤ 300 ms, at the new pose, no slide |
| P-9 | Repeat P-1 and P-2 in large-target mode. | Same thresholds |
| P-10 | Left-handed tester repeats P-1 to P-4. | Same thresholds |

### 10.2 Simulator and CI test paths

There are no hands, accessories or foveation in the simulator (research 05 §1.8). Tracking areas and `onSpatialEvent` pointer events work. Three paths cover the gap.

**Replay (CI, every PR).** Each replay runs in two modes:
- `swift test` on the Mac, against PlumeInput, PlumeUI and PlumeTools only, in stepped mode;
- an app-hosted XCTest in the visionOS simulator, which renders, in realtime mode.

Fixtures in `Packages/PlumeCore/Fixtures/input/` start as `HandFixtures` syntheses at M0/M2 and are replaced by device recordings from SPK-01 and SPK-06.

| ID | Fixture | Asserts |
|---|---|---|
| ST-01 | `paint-basic.jsonl` | Stroke count, CP counts and head timestamps match the golden snapshot (TLS-18) |
| ST-02 | `ui-pinch-palette.jsonl` (gaze-pinch events with area IDs plus custom-pinch phases arriving 1 frame early) | Zero strokes; correct palette actions applied |
| ST-03 | `paint-mirror.jsonl` | Two strokes per press, positive scale, identical head timestamps, `isGroupContinue` on the second |
| ST-04 | `paint-long-split.jsonl` | Split count > 1, one undo group |
| ST-05 | `tracking-gap-80ms.jsonl`, `tracking-gap-300ms.jsonl` | One stroke vs ended stroke + eaten activate |
| ST-06 | `world-grab-two-fist.jsonl` | Final `worldFromScene` within 1 mm and 0.1° of golden; clamps hit; no first-frame jump |
| ST-07 | `eraser-sweep.jsonl` | The expected stroke IDs are deleted in one group |
| ST-08 | `palette-*.jsonl` (raise, lower, palm-up, occlusion, fast motion, pinch jitter, poke) | §5.7 assertions |
| ST-09 | `immersion-switch.jsonl` | State preserved; stroke finalized; activate eaten |

**Pointer-as-pinch (manual smoke, simulator, each milestone build).**
1. Click a palette control: it activates with hover from the tracking area, and no stroke appears.
2. Drag in empty space: a stroke is painted 0.5 m along the ray (INP-13).
3. Scroll and drag: the depth changes.
4. Click Undo and Redo, then Recenter: the fade runs.
5. Switch MR ↔ VR from the ornament: state is preserved.
6. Run a replay from the debug menu while the pointer is idle: playback is deterministic.

**PlumeLab (macOS, manual and screenshot tests).** Use the `SimulatedHandsSource` bindings of §5.7:
- palette show and hide with Space and Q/E;
- poke with the mouse plus scroll depth;
- world grab with ⇧G;
- left-handed toggle with L.

Golden screenshots of the palette per tab, handedness and large mode run in CI on the Mac.

---

## 11. Risks, open questions, deviations, VERIFY list

### 11.1 Risks

| # | Risk | Impact | Tied to | Mitigation |
|---|---|---|---|---|
| R1 | Bare-hand strokes jitter or lag; no pressure | Core experience feels worse than controllers | SPK-01 | Prediction at anchor time, One-Euro presets, pre-roll, stencils (P1), speed→pressure; Muse in M4 |
| R2 | `onSpatialEvent` in a CompositorLayer does not deliver non-area pinches, lags, or loses rate after backgrounding | The paint trigger and the UI rule break | SPK-04, INP-27 | Custom pinch from hand anchors as the paint trigger plus the arbitration window (§1.6); the system event is then only needed for tracking-area hits |
| R3 | The wrist palette is unstable on device (jitter, jumps when pinching, flicker) | Users cannot hit controls | SPK-06, UIX-07–10 | Filtering + dead zone, world latch, hysteresis; detach mode as default if §5.9 fails; ornament mirror |
| R4 | System palm-up Home / hand-flip Control Center fire while using the palette | Interruptions | SPK-06, VERIFY `persistentSystemOverlays` | Palm-sideways show rule, 70 mm offset, anchor variant B, detach mode |
| R5 | Custom-pinch arbitration delays stroke start or still races | Visible lag or false strokes | SPK-04, INP-10 | Window sized from measured lag; pre-roll back-fills; false-stroke counter in Test Mode and ST-02 |
| R6 | PS VR2 element names and analog trigger differ; its trigger does not fire tracking-area events | Controllers profile incomplete | INP-23, UIX-30 | On-device enumeration table; physical-profile latch fallback; our aim-ray UI |
| R7 | Accessory pose space or correction semantics unclear; Muse "aim" vs "tip"; reports of accessory tracking unavailable (forum 847223) | Muse painting offset or missing | INP-21 | Probe both location names; compare corrections; file a Feedback report; if tracking is unavailable, fall back to the hands profile and show a notice |
| R8 | Progressive portal masks our UI outside the portal | Palette disappears in Portal mode | UIX-33 | Hide the Portal segment; MR and VR still ship |
| R9 | Changing immersion style re-creates the `LayerRenderer` | State loss or stalls on switch | INP-20, UIX-28 | `PaintSession` outlives the layer; transition protocol §6.1 |
| R10 | Real hands not visible in `.full` | Users lose their hands in VR | INP-19 | Drawn hands (default if VERIFY fails) |
| R11 | CPU BVH memory or query cost in multi-million-vertex sketches | Eraser and dropper stutter | TLS-09, TLS-30 | Shared buffers (no copies), LRU bottom level, time-sliced queries |
| R12 | Tracking-area budget (`r8Uint`, 255) exhausted by widgets and P2 knots | Hover missing on some items | UIX-05 | Registrar priorities and cap; `r16Uint` if VERIFY allows |
| R13 | Simulator cannot exercise hands or accessories | Late discovery of input bugs | INP-05, UIX-14 | Replay CI, PlumeLab simulated hands, early device spikes (M1, M2) |
| R14 | Ribbon orientation wrong for hands (pointer angle) | Flat brushes look edge-on | SPK-01, INP-12 | Measured `pointerAngleHands`; P1 user setting |

### 11.2 Open questions

| # | Question | Resolved by |
|---|---|---|
| Q1 | Default paint trigger: system pinch or custom pinch? | SPK-01 + SPK-04 (M1) |
| Q2 | `pointerAngleHands` default and pre-roll windows | SPK-01 |
| Q3 | Palette anchor variant A (thumb side) or B (dorsal forearm); 28 or 32 mm targets | SPK-06 (M2) |
| Q4 | Eraser and selection orb position for hands: at the pinch point or ahead of the index (TB `m_PointerForwardOffset`) | UIX-29 tuning (M3) |
| Q5 | Default "Hands in VR" setting | INP-19 (M3) |
| Q6 | Muse in-air pressure: secondary force only, or max(tip, secondary) | INP-22 (M4) |
| Q7 | Should the P0 mirror toggle be undoable (TB records `SymmetryWidgetVisibleCommand`)? | Product, before M3 |

### 11.3 Deliberate deviations from Tilt Brush

- **DEV-1** One activate press is one undo group: symmetry siblings, split continuations, eraser and repaint sweeps. Tilt Brush groups only `IsGroupContinue` siblings. The file flags are unchanged.
- **DEV-2** CPU two-level BVH with exact sphere–triangle tests, plus a capsule fallback for particles, instead of GPU intersection and the approximate CPU walk.
- **DEV-3** Stroke pre-roll from hand-pose history; Tilt Brush has none.
- **DEV-4** The world-reset fade dims the sketch, not the world, in mixed and progressive immersion.
- **DEV-5** No room-fence clamp (`MakeValidScenePose`); the scale clamps and yaw-only grab are kept.

### 11.4 VERIFY list (each mapped to a task)

| VERIFY | Task |
|---|---|
| `drawable.frameTiming.trackableAnchorTime` property path on visionOS 26 | INP-08 |
| Spatial event: `chirality`, `inputDevicePose`, `selectionRay` space, timestamp base, kinds delivered, ID 0 semantics, rate after backgrounding | SPK-04, INP-27 |
| A tracking area without `addHoverEffect` still reports its identifier | SPK-04 |
| `trackingAreasFormat` supported formats (`r16Uint`) | UIX-05 |
| `persistentSystemOverlays(.hidden)` suppresses the hand Home affordance | SPK-06 |
| `upperLimbVisibility(.visible)` behaviour in `.mixed`, `.progressive`, `.full`; hands composite by our depth | UIX-11, INP-19 |
| Immersion-style switching keeps the `LayerRenderer` and world origin | INP-20, UIX-28 |
| UI outside the progressive portal stays visible | UIX-33 |
| ImmersiveSpace floor origin in `.mixed` CompositorLayer spaces | TLS-16 |
| `AccessoryAnchor.coordinateSpace(for:correction:)` usage and correction choice; Muse location "aim" vs "tip"; aim axis convention | INP-21 |
| `GCDevicePhysicalInput.inputState(forSpatialAccessoryAnchorTimestamp:)` time base | INP-22 |
| PS VR2 element aliases; trigger analog through live input | INP-23 |
| visionOS 60 pt minimum target and the ≈ 1360 pt/m ratio | UIX-29 |
| Audio event → sound latency < 30 ms | UIX-20 |
