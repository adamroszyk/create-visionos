// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// The hand palette, one frame at a time (input-ui-tools-spec section 4 and 5): it rides on the non-dominant wrist,
// shows when that hand is raised palm-sideways, and is operated by the dominant hand three ways:
//   - point and pinch: the index fingertip hovers a control (it highlights), a pinch confirms it, the release
//     clicks it; a sideways drag of the held pinch swipes to the next page or tab;
//   - poke: the fingertip pushes into a control;
//   - gaze: look at a control and pinch (the system's gaze pinch reaches the layer with a `selectionRay`; the ray
//     hit stands in for a tracking-area identifier until tracking areas are rendered).
// It also answers the one question the stroke controller asks: "does this pinch belong to the palette?"
// (`claimsPinch`), which is how a pinch that only wants to confirm a control never starts a stroke.
//
// Pure Swift, confined to the render thread; the app sends the model state in (`setModel`) and takes `actions`
// out. Everything here runs on the Mac with `HandFixtures`.

import Foundation
import simd
import PlumeInput
import PlumeMath

public struct PaletteFrameInput {
  public var time: Double
  public var head: HeadPose?
  /// The hand that carries the palette (the non-dominant one), nil when untracked.
  public var carrier: HandPose?
  /// The dominant hand, which operates it.
  public var pointer: HandPose?
  /// The dominant hand's pinch (the same detector that paints).
  public var pinch: GesturePhase
  /// This frame's layer and window signals, stamped.
  public var signals: [UISignal]

  public init(time: Double, head: HeadPose?, carrier: HandPose?, pointer: HandPose?, pinch: GesturePhase,
              signals: [UISignal] = []) {
    self.time = time
    self.head = head
    self.carrier = carrier
    self.pointer = pointer
    self.pinch = pinch
    self.signals = signals
  }
}

public struct PaletteFrameOutput {
  /// A pinch that begins now belongs to the palette (or one it owns is still held).
  public var claimsPinch = false
  public var scene: PaletteScene?
  /// What the app should do, in order.
  public var actions: [PaletteAction] = []
  /// The input signals, with `claimedByUI` set on the layer pinches that landed on the palette.
  public var signals: [UISignal] = []

  public init(claimsPinch: Bool = false, scene: PaletteScene? = nil, actions: [PaletteAction] = [],
              signals: [UISignal] = []) {
    self.claimsPinch = claimsPinch
    self.scene = scene
    self.actions = actions
    self.signals = signals
  }
}

public struct PaletteSystem: Sendable {
  public private(set) var tuning: PaletteTuning
  public private(set) var model = PaletteModelState()
  public private(set) var layoutInput = PaletteLayoutInput()
  public private(set) var layout: PaletteLayout
  /// Changes whenever the panel texture has to be drawn again.
  public private(set) var surfaceRevision = 0
  public private(set) var controller: PaletteController
  public private(set) var phase: PaletteVisibilityPhase = .hidden

  private var poke: PokeDetector
  private var pointer: PinchPointer
  private var gaze: GazePinchHandler
  private var carrierGesture = HandGestureState()
  private var tipFilter = OneEuroFilter<SIMD3<Float>>(OneEuroParameters(minCutoff: 6.0, beta: 40, derivativeCutoff: 1.0))
  private var interaction = PaletteInteractionState()

  private enum GazeMode { case none, active, shadowed }
  private var gazeMode = GazeMode.none
  /// Where the panel was over the last moments, for gaze pinches (see `gazeLatencyWindow`).
  private var poseHistory: [(time: Double, pose: TrTransform)] = []
  /// What the latest gaze pinch hit, for the logs: how far outside the panel's controls the ray landed, and which
  /// recent panel pose explained it best. `sequence` counts the reports.
  public struct GazeReport: Sendable, Equatable {
    public var sequence = 0
    /// Seconds ago the panel pose that best explains the ray was current (0 = this frame).
    public var poseAge: Double = 0
    /// Panel-local hit (m) and the control it picked (nil: panel body or beside it).
    public var local = Vec2(0, 0)
    public var control: Int?
    /// Distance from the hit to the nearest enabled control (m); 0 when it landed on one.
    public var outside: Float = 0
    public var claimed = false
  }
  public private(set) var lastGaze = GazeReport()

  private var hoverControl: Int?
  private var pressed: Int?
  private var pressedSince: Double?
  private var repeatCount = 0

  /// Values the user is dragging, shown until the model catches up (a round trip through the main actor).
  private var sizeOverride: (value: Float, until: Double)?
  private var hsvOverride: (value: SIMD3<Float>, until: Double)?
  private var draggingSize = false
  private var draggingColor = false
  private var lastSentSize: Float?
  private var lastSelectedFromPalette: UUID?
  private let overrideHold = 0.4

  public init(tuning: PaletteTuning = PaletteTuning()) {
    self.tuning = tuning
    controller = PaletteController(tuning: tuning)
    poke = PokeDetector(tuning: tuning)
    pointer = PinchPointer(tuning: tuning)
    gaze = GazePinchHandler(tuning: tuning)
    layout = PaletteLayout.build(PaletteLayoutInput(), tuning: tuning)
    rebuildLayout()
  }

  // MARK: Model

  /// Takes the app's state. Rebuilds the layout and bumps `surfaceRevision` when something visible changed.
  public mutating func setModel(_ new: PaletteModelState) {
    let old = model
    model = new
    var input = layoutInput
    input.brushes = new.brushes.map { ($0.guid, $0.name) }
    input.brushSections = new.brushSections
    input.swatches = new.swatches.count
    input.leftHanded = new.leftHanded
    input.largeTargets = new.largeTargets
    input.unavailable = new.unavailable
    input.environments = new.environments.map { ($0.guid, $0.name) }
    input.immersive = new.immersive
    input.layer = new.layer
    // Follow a brush chosen elsewhere (the Studio window), but not the one this palette just chose itself:
    // the page the user turned to since must stay.
    if new.selectedBrush != old.selectedBrush, let g = new.selectedBrush, g != lastSelectedFromPalette {
      input.showBrush(g)
    }
    input.brushPage = input.clampedBrushPage
    input.scenePage = input.clampedScenePage
    let visibleChange = input != layoutInput
      || new.selectedBrush != old.selectedBrush || new.color != old.color || new.swatches != old.swatches
      || new.canUndo != old.canUndo || new.canRedo != old.canRedo || new.paintingEnabled != old.paintingEnabled
      || new.tool != old.tool || new.straightEdge != old.straightEdge || new.mirror != old.mirror
      || new.selectedEnvironment != old.selectedEnvironment
    layoutInput = input
    if input != layoutInputBuilt { rebuildLayout() } else if visibleChange { surfaceRevision += 1 }
  }

  private var layoutInputBuilt = PaletteLayoutInput()

  private mutating func rebuildLayout() {
    layout = PaletteLayout.build(layoutInput, tuning: layoutInput.largeTargets ? .largeTargets : tuning)
    layoutInputBuilt = layoutInput
    surfaceRevision += 1
  }

  public var surfaceSpec: PaletteSurfaceSpec {
    var names: [UUID: String] = [:]
    for b in model.brushes { names[b.guid] = b.name }
    var spec = PaletteSurfaceSpec(revision: surfaceRevision, layout: layout, tab: layoutInput.tab,
                                  brushPage: layoutInput.clampedBrushPage, selectedBrush: model.selectedBrush, color: model.color,
                                  swatches: model.swatches, canUndo: model.canUndo, canRedo: model.canRedo,
                                  paintingEnabled: model.paintingEnabled, brushNames: names)
    spec.tool = model.tool
    spec.straightEdge = model.straightEdge
    spec.mirror = model.mirror
    spec.immersive = model.immersive
    spec.selectedEnvironment = model.selectedEnvironment
    spec.scenePage = layoutInput.clampedScenePage
    let info = layoutInput.brushPageInfo(layoutInput.clampedBrushPage)
    spec.brushSectionTitle = info.title
    spec.brushSectionPage = info.index
    spec.brushSectionPages = info.count
    return spec
  }

  public var tab: PaletteTab { layoutInput.tab }

  /// Shows a tab and brush page directly (tests, the offscreen demo, restoring the last tab); the hands do the same
  /// with clicks and swipes.
  public mutating func show(tab: PaletteTab, brushPage: Int = 0) {
    layoutInput.tab = tab
    layoutInput.brushPage = min(max(brushPage, 0), max(layoutInput.brushPageCount - 1, 0))
    rebuildLayout()
  }

  /// The palette hand dropped out, or the space closed: forget presses and latches.
  public mutating func reset() {
    controller = PaletteController(tuning: tuning)
    poke.reset()
    pointer.reset()
    gaze = GazePinchHandler(tuning: tuning)
    gazeMode = .none
    carrierGesture = HandGestureState()
    tipFilter.reset()
    interaction = PaletteInteractionState()
    hoverControl = nil
    poseHistory.removeAll()
    pressed = nil
    pressedSince = nil
    repeatCount = 0
    draggingSize = false
    draggingColor = false
    phase = .hidden
  }

  // MARK: Frame

  public mutating func update(_ input: PaletteFrameInput) -> PaletteFrameOutput {
    let t = input.time
    var out = PaletteFrameOutput()
    out.signals = input.signals
    var actions: [PaletteAction] = []

    // Switched off: no palette, no claims, every pinch is the painter's.
    guard model.enabled else {
      if phase != .hidden || pressed != nil { reset() }
      return out
    }

    // The hand that carries the palette: its pinch and fist freeze or hide it.
    let carrier = input.carrier?.isTracked == true ? input.carrier : nil
    carrierGesture.update(carrier, time: t)
    interaction.carryingHandPinching = carrierGesture.pinch.phase.isDown
    interaction.gripOrWorldGrab = carrierGesture.fist.phase.isDown
    let head = input.head ?? HeadPose(position: .zero, forward: Vec3(0, 0, -1))
    controller.alwaysShown = model.alwaysShown
    let frame = controller.update(hand: input.head == nil ? nil : carrier, head: head, interaction: interaction, time: t)
    phase = frame.phase
    let panel = frame.pose
    let interactive = frame.interactive && panel != nil
    if let panel, interactive {
      poseHistory.append((t, panel))
      poseHistory.removeAll { t - $0.time > tuning.gazeLatencyWindow + 0.1 }
    } else {
      poseHistory.removeAll()
    }

    // The dominant fingertip (index) and pinch point (thumb + index), world space.
    var tip: Vec3?
    var pinchPoint: Vec3?
    if let hand = input.pointer, hand.isTracked, let index = hand[.indexTip] {
      tip = tipFilter.filter(index, time: t)
      if let thumb = hand[.thumbTip] { pinchPoint = (thumb + index) * 0.5 }
    } else {
      tipFilter.reset()
    }

    var events: [PaletteEvent] = []

    // Gaze pinches (layer signals with a ray).
    events += processGaze(&out.signals, panel: panel, interactive: interactive, time: t)

    // Point and pinch.
    let pokePressed = { if case .pressed = poke.state { return true } else { return false } }()
    events += pointer.update(cursor: tip, pinchPoint: pinchPoint, pinch: input.pinch, panel: panel, layout: layout,
                             interactive: interactive, enabled: !pokePressed && gazeMode == .none, time: t)

    // Poke. A held pinch (ours or a gaze pinch) owns the press instead.
    if pointer.holding || pointer.captured != nil || gazeMode != .none {
      events += poke.update(fingertip: nil, panel: panel, layout: layout, interactive: false, time: t)
    } else {
      events += poke.update(fingertip: tip, panel: panel, layout: layout, interactive: interactive, time: t)
    }

    for e in events { handle(e, time: t, actions: &actions) }

    // A continuous control released: the drag is over (a click clears `pressed` itself).
    let pokeHolds = { if case .pressed = poke.state { return true } else { return false } }()
    if pressed != nil && pointer.captured == nil && !pokeHolds && gaze.capturedControl == nil {
      pressed = nil
      pressedSince = nil
      repeatCount = 0
    }
    if pressed == nil {
      if draggingSize { draggingSize = false; sizeOverride = sizeOverride.map { ($0.value, t + overrideHold) } }
      if draggingColor { draggingColor = false; hsvOverride = hsvOverride.map { ($0.value, t + overrideHold) } }
    }
    if !interactive { hoverControl = nil }

    // Hold to repeat (Undo, Redo).
    if let id = pressed, let c = layout.control(id), c.repeats, c.isEnabled, let since = pressedSince {
      let held = t - since
      if held >= tuning.repeatDelay, let action = c.action {
        let due = Int((held - tuning.repeatDelay) / tuning.repeatInterval) + 1
        while repeatCount < due { repeatCount += 1; actions.append(action) }
      }
    }

    // What the latch needs to know next frame.
    var near = false
    var cursor: PaletteScene.Cursor?
    if let tip, let panel {
      let c = PaletteHit.local(tip, panel: panel)
      let xy = Vec2(c.x, c.y)
      near = c.z > 0 && c.z <= tuning.latchHoverDistance
        && layout.bounds.contains(xy, margin: tuning.latchHoverMargin)
      if interactive, c.z > -0.04, c.z < 0.15, layout.bounds.contains(xy, margin: 0.03) {
        cursor = PaletteScene.Cursor(local: xy, depth: c.z, pressing: pressed != nil)
      }
    }
    interaction.fingertipNear = near
    interaction.gazeCaptured = gaze.capturedControl != nil || gazeMode != .none
    interaction.pokePressed = pokeHolds

    out.claimsPinch = interactive && (pointer.zoneRecent || pointer.holding || pokeHolds || gazeMode != .none)
    out.actions = actions

    if let panel, frame.alpha > 0.001 {
      let dragSize = sizeOverride.flatMap { t < $0.until || draggingSize ? $0.value : nil }
      let dragHSV = hsvOverride.flatMap { t < $0.until || draggingColor ? $0.value : nil }
      out.scene = PaletteScene(pose: panel, alpha: frame.alpha, layout: layout, surfaceRevision: surfaceRevision,
                               tab: layoutInput.tab, hover: interactive ? hoverControl : nil, pressed: pressed,
                               sizeKnob: dragSize ?? model.size01,
                               hsv: dragHSV ?? PaletteColor.hsv(fromRGB: SIMD3(model.color.x, model.color.y, model.color.z)),
                               cursor: cursor, interactive: interactive)
    }
    return out
  }

  // MARK: Gaze

  private mutating func processGaze(_ signals: inout [UISignal], panel: TrTransform?, interactive: Bool,
                                    time t: Double) -> [PaletteEvent] {
    var out: [PaletteEvent] = []
    for i in signals.indices where signals[i].source == .layer {
      let s = signals[i]
      switch s.phase {
      case .began:
        guard interactive, let panel, let ray = s.ray, let aim = gazeAim(ray, current: panel, time: t) else { continue }
        signals[i].claimedByUI = true
        var report = GazeReport(sequence: lastGaze.sequence + 1, poseAge: aim.age, local: aim.hit, control: nil,
                                outside: aim.outside, claimed: true)
        if pointer.holding || pointer.captured != nil || { if case .pressed = poke.state { return true } else { return false } }() {
          gazeMode = .shadowed      // the same pinch is already operating the palette another way
          lastGaze = report
          continue
        }
        gazeMode = .active
        let control = layout.hitTest(aim.hit, margin: tuning.gazeControlMargin)
        report.control = control.flatMap { $0.kind == .background ? nil : $0.id }
        lastGaze = report
        out += gaze.handle(phase: .began, controlID: control?.id, rayHit: aim.hit, devicePose: s.devicePosition,
                           panel: aim.pose, layout: layout)
      case .active:
        guard gazeMode != .none else { continue }
        signals[i].claimedByUI = true
        if gazeMode == .active {
          out += gaze.handle(phase: .active, controlID: nil, rayHit: nil, devicePose: s.devicePosition,
                             panel: panel, layout: layout)
        }
      case .ended, .cancelled:
        guard gazeMode != .none else { continue }
        signals[i].claimedByUI = true
        if gazeMode == .active {
          out += gaze.handle(phase: s.phase == .ended ? .ended : .cancelled, controlID: nil, rayHit: nil,
                             devicePose: nil, panel: panel, layout: layout)
        }
        gazeMode = .none
      }
    }
    return out
  }

  /// Where a gaze ray lands on the panel. The event reaches the app a moment after the pinch, and the hand that carries
  /// the panel has moved since, so the ray is tried against the panel as it is now and as it was over the last
  /// `gazeLatencyWindow`; the pose that puts the ray on (or nearest to) a control explains the user's intent best.
  /// nil when no pose puts it on the panel (plus margin).
  private func gazeAim(_ ray: UIRay, current: TrTransform, time t: Double)
    -> (hit: Vec2, pose: TrTransform, age: Double, outside: Float)? {
    var candidates: [(pose: TrTransform, age: Double)] = [(current, 0)]
    var lastAge = 0.0
    for entry in poseHistory.reversed() where t - entry.time > 0 && t - entry.time <= tuning.gazeLatencyWindow {
      if t - entry.time - lastAge >= 0.03 { candidates.append((entry.pose, t - entry.time)); lastAge = t - entry.time }
    }
    var best: (hit: Vec2, pose: TrTransform, age: Double, outside: Float)?
    var bestScore: Float?
    for c in candidates {
      guard let hit = PaletteHit.ray(origin: ray.origin, direction: ray.direction, panel: c.pose, maxDistance: tuning.rayMaxDistance),
            layout.bounds.contains(hit, margin: tuning.gazeMargin) else { continue }
      let live = layout.controls.filter { $0.kind != .background && $0.isEnabled }
      let outside = live.map { $0.rect.distanceOutside(hit) }.min() ?? 0
      // People aim at the middle of a control: the pose that puts the ray nearest a centre explains the pinch best.
      // Equal within 2 mm (nothing moved) keeps the earlier candidate, the current pose.
      let score = live.map { simd_distance($0.rect.center, hit) }.min() ?? outside
      if bestScore == nil || score < bestScore! - 0.002 { best = (hit, c.pose, c.age, outside); bestScore = score }
    }
    return best
  }

  // MARK: Events

  private mutating func handle(_ event: PaletteEvent, time t: Double, actions: inout [PaletteAction]) {
    switch event {
    case .hover(let id):
      hoverControl = id
    case .press(let id):
      pressed = id
      pressedSince = t
      repeatCount = 0
      if let c = layout.control(id) {
        if case .slider(let horizontal) = c.kind { if horizontal { draggingSize = true } else { draggingColor = true } }
        if c.kind == .colorField { draggingColor = true }
      }
    case .click(let id):
      let wasRepeating = repeatCount > 0
      pressed = nil
      pressedSince = nil
      repeatCount = 0
      guard !wasRepeating, let c = layout.control(id), c.isEnabled else { return }
      if case .tab(let tab) = c.kind { setTab(tab) } else if let a = c.action { apply(a, actions: &actions) }
    case .value(let id, let v):
      guard let c = layout.control(id), c.isEnabled else { return }
      value(c, v, time: t, actions: &actions)
    case .cancel(let id):
      if pressed == id { pressed = nil; pressedSince = nil; repeatCount = 0 }
    case .swipe(let direction):
      swipe(direction)
    }
  }

  private mutating func apply(_ action: PaletteAction, actions: inout [PaletteAction]) {
    switch action {
    case .page(let direction):
      layoutInput.apply(.page(direction))
      rebuildLayout()
    case .selectBrush(let guid):
      lastSelectedFromPalette = guid
      actions.append(action)
    default:
      actions.append(action)
    }
  }

  private mutating func setTab(_ tab: PaletteTab) {
    guard tab != layoutInput.tab else { return }
    layoutInput.tab = tab
    rebuildLayout()
  }

  /// A sideways swipe turns the page of a paged tab (Brushes, Scene), and past the last or first page moves to the
  /// next or previous tab.
  private mutating func swipe(_ direction: PageDirection) {
    if layoutInput.tab == .brushes || layoutInput.tab == .scene {
      let before = (layoutInput.clampedBrushPage, layoutInput.clampedScenePage)
      layoutInput.apply(.page(direction))
      if (layoutInput.clampedBrushPage, layoutInput.clampedScenePage) != before { rebuildLayout(); return }
    }
    let tabs = PaletteTab.allCases
    guard let i = tabs.firstIndex(of: layoutInput.tab) else { return }
    let next = min(max(i + direction.step, 0), tabs.count - 1)
    if next != i { setTab(tabs[next]) }
  }

  private mutating func value(_ c: UIControl, _ v: Vec2, time t: Double, actions: inout [PaletteAction]) {
    switch c.kind {
    case .slider(let horizontal):
      if horizontal {
        // `v.x` spans the whole control; the knob travels over the track inset by its radius, so the knob
        // stays under the finger: map through the same range the renderer draws it over.
        let x = c.rect.center.x - c.rect.size.x / 2 + v.x * c.rect.size.x
        let travel = PaletteVisuals.sliderTravel(c.rect)
        let size01 = travel.upperBound > travel.lowerBound
          ? Mathf.clamp01((x - travel.lowerBound) / (travel.upperBound - travel.lowerBound)) : v.x
        sizeOverride = (size01, t + overrideHold)
        if lastSentSize.map({ abs($0 - size01) > 0.002 }) ?? true {
          lastSentSize = size01
          actions.append(.setSize01(size01))
        }
      } else {
        var hsv = hsvOverride?.value ?? PaletteColor.hsv(fromRGB: SIMD3(model.color.x, model.color.y, model.color.z))
        hsv.x = min(max(1 - v.y, 0), 0.9999)
        setHSV(hsv, time: t, actions: &actions)
      }
    case .colorField:
      var hsv = hsvOverride?.value ?? PaletteColor.hsv(fromRGB: SIMD3(model.color.x, model.color.y, model.color.z))
      hsv.y = v.x
      hsv.z = v.y
      setHSV(hsv, time: t, actions: &actions)
    default:
      break
    }
  }

  private mutating func setHSV(_ hsv: SIMD3<Float>, time t: Double, actions: inout [PaletteAction]) {
    hsvOverride = (hsv, t + overrideHold)
    actions.append(.setColor(PaletteColor.rgba8(PaletteColor.rgb(fromHSV: hsv))))
  }
}
