// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// App-level observable state (docs/specs/app-model-persistence-spec.md section 1). M2-lite:
// paint with a pinch on a blank canvas (or over a loaded sketch), choose brush, colour and size,
// undo and redo, and choose an immersion style.

import BrushKit
import Observation
import PlumeInput
import PlumeRender
import PlumeUI
import StrokeKit
import SwiftUI
import UIKit

/// Who made a shipped sample and under what license: one entry of `Samples/samples.json`. CC BY requires showing
/// the title, the artist, the source and the license with the work.
struct SampleCredit: Codable, Hashable {
  let file: String
  /// The name shown on the card (the gallery title, tidied).
  let name: String
  /// The title as published, kept for the credit.
  let title: String
  let artist: String
  /// "CC BY 3.0" or "CC BY 4.0".
  let license: String
  let licenseURL: URL
  /// The sketch's Icosa Gallery page.
  let source: URL
  let assetID: String
  let retrieved: String
  let sha256: String

  /// "“Ronin” by Joshua, CC BY 3.0".
  var line: String { String(localized: "“\(title)” by \(artist), \(license)") }

  /// The credits shipped in `Samples/samples.json`, in the order the samples are shown; empty when it is missing.
  static func bundled(in bundle: Bundle = .main) -> [SampleCredit] {
    guard let url = bundle.url(forResource: "samples", withExtension: "json", subdirectory: "Samples"),
          let data = try? Data(contentsOf: url) else { return [] }
    return (try? JSONDecoder().decode([SampleCredit].self, from: data)) ?? []
  }
}

/// A .tilt shipped inside the app bundle: a licensed sample (`Samples/`, with its credit) or, in Debug builds only, a
/// development fixture (the Tilt Brush PerfTest sketches in `TiltBrush/`).
struct BundledSketch: Identifiable, Hashable {
  let id: String
  let name: String
  let url: URL
  /// The artist and license of a sample; nil for a development fixture.
  var credit: SampleCredit? = nil

  /// The samples in `samples.json` order, then the fixtures by name.
  static func discover(in bundle: Bundle = .main) -> [BundledSketch] {
    var samples: [BundledSketch] = []
    if let root = bundle.resourceURL?.appendingPathComponent("Samples") {
      for credit in SampleCredit.bundled(in: bundle) {
        let url = root.appendingPathComponent(credit.file)
        guard FileManager.default.fileExists(atPath: url.path) else { continue }
        samples.append(BundledSketch(id: url.path, name: credit.name, url: url, credit: credit))
      }
    }
    guard let root = bundle.resourceURL?.appendingPathComponent("TiltBrush"),
          let e = FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil) else { return samples }
    var fixtures: [BundledSketch] = []
    for case let url as URL in e where url.pathExtension == "tilt" {
      let name = url.deletingPathExtension().lastPathComponent
      fixtures.append(BundledSketch(id: url.path, name: name, url: url))
    }
    return samples + fixtures.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
  }

  /// The Scene Starters in `Starters/starters.json` order: finished worlds made of Plume's procedural pieces, to
  /// open on your table and build onto.
  static func discoverStarters(in bundle: Bundle = .main) -> [BundledSketch] {
    struct Entry: Decodable { let file: String; let name: String }
    guard let root = bundle.resourceURL?.appendingPathComponent("Starters"),
          let data = try? Data(contentsOf: root.appendingPathComponent("starters.json")),
          let list = try? JSONDecoder().decode([Entry].self, from: data) else { return [] }
    return list.compactMap { e in
      let url = root.appendingPathComponent(e.file)
      return FileManager.default.fileExists(atPath: url.path) ? BundledSketch(id: url.path, name: e.name, url: url) : nil
    }
  }
}

enum ImmersionChoice: String, CaseIterable, Identifiable {
  // `.progressive` (Portal) joins once the render-context path exists (see PlumeApp.swift).
  case mixed, full
  var id: String { rawValue }

  var title: String {
    switch self {
    case .mixed: String(localized: "Passthrough")
    case .full: String(localized: "Full")
    }
  }

  var style: any ImmersionStyle {
    switch self {
    case .mixed: MixedImmersionStyle.mixed
    case .full: FullImmersionStyle.full
    }
  }

  var mode: ImmersionMode {
    switch self {
    case .mixed: .mixed
    case .full: .full
    }
  }
}

/// Quick colour choices (gamma-space sRGB, as Tilt Brush stores colours).
enum Swatches {
  static let all: [SIMD4<Float>] = [
    SIMD4(1.00, 1.00, 1.00, 1), SIMD4(1.00, 0.25, 0.25, 1), SIMD4(1.00, 0.60, 0.15, 1),
    SIMD4(1.00, 0.90, 0.20, 1), SIMD4(0.30, 0.90, 0.35, 1), SIMD4(0.20, 0.85, 1.00, 1),
    SIMD4(0.25, 0.40, 1.00, 1), SIMD4(0.65, 0.35, 1.00, 1), SIMD4(1.00, 0.45, 0.85, 1),
  ]
}

/// UserDefaults keys of the app's own settings (the renderer's are in `RenderDefaults`).
enum AppDefaults {
  /// The Studio "Experimental brushes" toggle: the picker lists `Manifest_Experimental` after the standard 48 brushes
  /// (`App.GetMergedManifest`). Also settable with the launch argument `-PlumeExperimentalBrushes YES`.
  static let experimentalBrushesKey = "PlumeExperimentalBrushes"
  /// The Studio "Palette always up" toggle (on by default). Launch argument `-PlumePaletteAlwaysShown NO`.
  static let paletteAlwaysShownKey = "PlumePaletteAlwaysShown"
}

@Observable
final class AppModel {
  static let immersiveSpaceID = "paint"

  enum SpaceState { case closed, inTransition, open }

  enum LoadState: Equatable {
    case idle
    case loading(String)
    case loaded(name: String, strokes: Int, vertices: Int, seconds: Double, skipped: Int)
    case failed(String)
  }

  var spaceState: SpaceState = .closed
  var loadState: LoadState = .idle
  var sketches: [BundledSketch] = BundledSketch.discover()
  /// The Scene Starters (Sketchbook > Starters).
  var starters: [BundledSketch] = BundledSketch.discoverStarters()
  /// nil = the blank canvas.
  var selectedSketchID: String?
  var immersion: ImmersionChoice = .mixed
  /// Observed by the scene so the style is applied when the space opens.
  var immersionStyle: any ImmersionStyle = MixedImmersionStyle.mixed

  // Painting. Choices only change through the methods below, so the Tilt Brush rules (size carried across
  // brushes, colour limits, defaults) hold for every caller.
  let catalog: BrushCatalog
  /// The brush picker list: the 48 Tilt Brush brushes in Tilt Brush order (`Manifest.asset`), compat brushes excluded;
  /// with "Experimental brushes" on, the standard list followed by `Manifest_Experimental` (99 brushes).
  private(set) var brushes: [BrushDescriptor]
  /// The "Experimental brushes" setting (persisted in `defaults`).
  private(set) var experimentalBrushes: Bool
  /// Paging state of the 4 x 3 brush grid.
  var picker: BrushPicker
  private(set) var selectedBrush: UUID
  /// Gamma-space RGBA the brush paints with (after the brush's colour limits).
  private(set) var color: SIMD4<Float>
  /// `BrushSize01` state: absolute size, the active range and the size remembered across brush changes.
  private(set) var brushSize: BrushSizeState
  var dominant: PlumeInput.Chirality = .right
  var paintingEnabled = true
  /// What a pinch does with the painting hand: paint, erase or pick a colour (palette Tools page).
  private(set) var tool: ToolKind = .paint
  /// Drawing aids that stay on until turned off: straight lines, and the mirror.
  private(set) var straightEdge = false
  private(set) var mirror = false
  /// Bumped each time the mirror turns on, so its widget appears in front of you.
  private var mirrorPlacement = 0
  /// Surface paint (feature 3): strokes started near a real surface are drawn onto it (Room/AppModel+Room.swift).
  var surfacePaint = false
  /// Room occlusion and Pin to room (Room/RoomModel.swift).
  @ObservationIgnored lazy var room = RoomModel(model: self, persist: autosave != nil)
  /// Colours used for strokes, newest first (the palette's Color page). This session only; it starts from the quick
  /// colours.
  private(set) var recentColors: [SIMD4<Float>] = Swatches.all
  /// The palette stays up whenever the off hand is raised in front of you (Tilt Brush); off, it shows only for the
  /// palm-sideways pose.
  var paletteAlwaysShown = true {
    didSet {
      defaults.set(paletteAlwaysShown, forKey: AppDefaults.paletteAlwaysShownKey)
      publishPalette()
    }
  }
  /// The palette's ticks and chimes and the brush's touch-down tap (AppModel+Finish.swift). On by default.
  var soundEffects = true
  /// Strokes ease in and flick out instead of starting and stopping at full width (`StrokeTaper.soft`). On by default.
  var strokeTaper = true

  let document: PaintDocument
  let session: RenderSession
  /// The scene (Tilt Brush environment) the sketch lives in: Dress Form, Pedestal, Standard, ... (Environments.swift).
  let environments: EnvironmentController
  /// The first-run tour (Onboarding/OnboardingFlow.swift).
  let onboarding: OnboardingFlow
  /// Saving the sketch as you paint and reopening it at launch (Persistence/). Nil in automated runs and unit tests.
  let autosave: AutosaveController?
  /// The hand palette: state in, user actions out, panel texture (Palette/).
  let paletteHost = PaletteHost()
  /// Painting together over SharePlay (SharePlay/PaintTogether.swift).
  @ObservationIgnored lazy var paintTogether = PaintTogether(model: self)
  /// The Select tool's selection (Editing/SelectionController.swift).
  @ObservationIgnored lazy var selection = SelectionController(document: document)
  /// The stylus as Settings shows it: connection, live press, calibration (Settings > Stylus).
  @ObservationIgnored lazy var stylusCenter = StylusCenter(model: self)
  /// Photos to trace (ReferenceImages/): kept in the sketch's ImageIndex and drawn in the space.
  @ObservationIgnored lazy var referenceImages = ReferenceImageController(model: self)
  /// What starts a stroke: the hand pinch confirmed by the system (default; a pinch on a window or system control then
  /// never paints) or the hand pinch alone (`PinchArbiter`). Launch argument `-PlumePaintTrigger system|hand`.
  var paintTrigger: PinchArbiter.Trigger = .systemConfirmed
  /// The in-scene palette on the non-dominant wrist. Launch argument `-PlumePalette NO`.
  var paletteEnabled = true
  /// The main window's tab before you paint, and the panel open under the session bar while you paint
  /// (Studio/AppModel+Studio.swift).
  var studioTab: StudioTab = .home
  var sessionPanel: SessionPanel?
  /// Reads the Studio window's pinch events (`noteWindowPinches`).
  let windowPinches = PinchSignalTracker()
  /// Identifies the latest canvas request (a sketch to open, or a new canvas) so a slower, older load
  /// that finishes late cannot replace what the user asked for since.
  private var canvasRequest = 0
  let defaults: UserDefaults

  init(defaults: UserDefaults = .standard, store: SketchStore? = AppModel.defaultStore()) {
    self.defaults = defaults
    if defaults.object(forKey: AppDefaults.paletteAlwaysShownKey) != nil {
      paletteAlwaysShown = defaults.bool(forKey: AppDefaults.paletteAlwaysShownKey)
    }
    let catalog = (try? BrushCatalog.bundled()) ?? BrushCatalog(brushes: [])
    self.catalog = catalog
    document = PaintDocument(catalog: catalog)
    let experimental = defaults.bool(forKey: AppDefaults.experimentalBrushesKey)
    experimentalBrushes = experimental
    let list = catalog.appBrushes(experimental: experimental)
    brushes = list
    // Startup state is the "new sketch" state (App.cs:836): Light, size01 0.5, the default colour.
    let first = list.first { $0.guid == BrushDefaults.brushGuid } ?? list.first
    var size = BrushSizeState()
    if let first {
      size.setBrush(range: first.sizeRange)
      size.setSize01AndMarkUsed(BrushDefaults.size01)
    }
    let guid = first?.guid ?? UUID()
    let startColor = first.map { $0.colorLimits.apply(to: BrushDefaults.color) } ?? BrushDefaults.color
    brushSize = size
    selectedBrush = guid
    color = startColor
    picker = BrushPicker(catalog: catalog, experimental: experimental, plume: true, selected: first?.guid)
    let initial = PaintSettings(brush: guid, color: startColor, size: size.sizeAbsolute)
    session = RenderSession(catalog: catalog, initialSettings: initial)
    environments = EnvironmentController(document: document, session: session)
    // Automated runs (auto-enter, a named sketch, -PlumeSkipOnboarding) never show the tour and save nothing;
    // -PlumeResetOnboarding YES forgets that it was completed.
    let args = UserDefaults.standard
    onboarding = OnboardingFlow(
      store: defaults,
      automation: args.bool(forKey: "PlumeSkipOnboarding") || args.bool(forKey: "PlumeAutoEnter") || args.string(forKey: "PlumeSketch") != nil,
      reset: args.bool(forKey: "PlumeResetOnboarding"))

    autosave = store.map { AutosaveController(store: $0, defaults: defaults) }
    session.onSpaceStateChange = { [weak self] state in
      self?.spaceState = state
      if state == .closed { self?.autosave?.flush() }
      // A sketch opened before the engine existed: its hidden layers and the selection reach the new engine now.
      if state == .open { self?.document.applyLayerVisibility(); self?.selection.republish() }
    }
    session.strokeSink.handler = { [weak self] commit in
      Task { @MainActor in
        self?.document.committed(commit)
        if !commit.continuesPreviousStroke {
          self?.noteColorUsed(commit.record.color)
          self?.noteBrushUsed(commit.brushGuid)
        }
      }
    }
    session.strokeSink.probeHandler = { [weak self] probe in
      Task { @MainActor in self?.handle(probe) }
    }
    document.onVisibilityChange = { [weak session] keys, visible in session?.setStrokesVisible(keys, visible) }
    wirePalette()
    wireAutosave()
    wireFinish()
    wireWidget()
    wireEditing()
    referenceImages.wire()
    wireRoom()
  }

  var brush: BrushDescriptor? { brushes.first { $0.guid == selectedBrush } }

  /// The active brush's colour limits (`BrushColorController.m_BrushLuminanceMin` / `m_BrushSaturationMax`).
  var colorLimits: BrushColorLimits { brush?.colorLimits ?? .none }

  /// `BrushSize01` of the active brush, in [0, 1]. Setting it remembers the size (`MarkAllBrushSizeUsed`).
  var size01: Double {
    get { Double(brushSize.size01) }
    set {
      brushSize.setSize01AndMarkUsed(Float(newValue))
      applyPaintSettings()
    }
  }

  /// Brush diameter in pointer-space units (1 unit = 10 cm).
  var sizeAbsolute: Float { brushSize.sizeAbsolute }

  /// Chooses a brush (`PointerScript.SetBrush`, then `BrushColorController.OnMainPointerBrushChange`): the
  /// absolute size is carried over and clamped to the new brush's range, and the colour is re-clamped to the
  /// new brush's luminance limit. Selecting the active brush changes nothing.
  func selectBrush(_ guid: UUID) {
    guard guid != selectedBrush, let b = brushes.first(where: { $0.guid == guid }), isPaintable(b) else { return }
    adopt(b)
  }

  private func adopt(_ b: BrushDescriptor) {
    selectedBrush = b.guid
    brushSize.setBrush(range: b.sizeRange)
    color = b.colorLimits.colorAfterBrushChange(color)
    applyPaintSettings()
  }

  /// Whether StrokeKit can generate geometry for the brush. A brush whose geometry cannot be generated (an unknown
  /// class, or a material-only entry) is shown dimmed as "coming soon" and `selectBrush` ignores it, so no stroke
  /// ever paints nothing silently. All 99 brushes of the experimental list are paintable today.
  func isPaintable(_ brush: BrushDescriptor) -> Bool {
    brush.geometryConfig.vertexFamily != nil && BrushFactory.maker(for: brush.geometryConfig) != nil
  }

  /// The "Experimental brushes" toggle: switches the picker between the 48 Tilt Brush brushes and the experimental-mode
  /// list. The page of the active brush stays shown; when the active brush is not in the new list (an experimental
  /// brush with the toggle turned off) the default brush (Light) takes over, with the usual size and colour rules.
  /// `persist: false` is for launch arguments, which must not change the saved setting.
  func setExperimentalBrushes(_ on: Bool, persist: Bool = true) {
    if persist { defaults.set(on, forKey: AppDefaults.experimentalBrushesKey) }
    guard on != experimentalBrushes else { return }
    experimentalBrushes = on
    brushes = catalog.appBrushes(experimental: on)
    if !brushes.contains(where: { $0.guid == selectedBrush }),
       let fallback = brushes.first(where: { $0.guid == BrushDefaults.brushGuid }) ?? brushes.first {
      adopt(fallback)
    }
    picker.setExperimental(on, catalog: catalog, selected: selectedBrush)
    publishPalette()
  }

  /// A colour chosen by the user (swatch or colour picker): constrained by the brush's limits like the Tilt
  /// Brush picker (saturation to the rim, lightness above the floor), then clamped by the brush controller.
  func setColor(_ chosen: SIMD4<Float>) {
    color = colorLimits.constrainPicked(chosen)
    applyPaintSettings()
  }

  /// Light, size01 0.5, colour (0.2, 0.2, 0.902), brush page 2: `BrushController.SetBrushToDefault` +
  /// `SketchControlsScript.OnBrushSetToDefault` + `BrushColor.SetColorToDefault` (`App.cs:1031-1050`).
  func resetPaintDefaults() {
    guard let d = brushes.first(where: { $0.guid == BrushDefaults.brushGuid }) ?? brushes.first else { return }
    if d.guid != selectedBrush {
      selectedBrush = d.guid
      brushSize.setBrush(range: d.sizeRange)
    }
    brushSize.setSize01AndMarkUsed(BrushDefaults.size01)
    color = d.colorLimits.apply(to: BrushDefaults.color)
    picker.resetToDefaultPage()
    applyPaintSettings()
  }

  /// Pushes the current paint choices to the render thread. `size` is the absolute pointer-space size.
  func applyPaintSettings() {
    guard brush != nil else { return }
    var s = PaintSettings(brush: selectedBrush, color: color, size: brushSize.sizeAbsolute)
    s.dominant = dominant
    s.paintingEnabled = paintingEnabled
    s.paintTrigger = paintTrigger
    s.taper = strokeTaper ? .soft : .off
    s.tool = tool
    s.straightEdge = straightEdge
    s.mirror = mirror
    s.mirrorPlacement = mirrorPlacement
    s.surfacePaint = surfacePaint
    session.paintSettings.value = s
    if session.warmedBrush != selectedBrush {
      session.warmBrushes(selected: selectedBrush, picker: brushes.filter(isPaintable).map(\.guid))
    }
    publishPalette()
  }

  // MARK: Canvas

  /// A new sketch: empty canvas, no strokes in the model, the sketch clock back at 0 and the default
  /// brush, size and colour (`App.cs:1031-1050`). Cancels a sketch that is still loading.
  func newCanvas() {
    autosave?.flush()   // the sketch being left keeps its file
    canvasRequest += 1
    selectedSketchID = nil
    loadState = .idle
    document.reset()
    session.zoomNest = nil
    environments.reset()
    resetPaintDefaults()
    session.showBlankCanvas()
    autosave?.documentReplaced(url: nil)
    room.documentChanged()
  }

  /// Opens a sample sketch for editing in the background (see `open(url:name:)`). The returned task
  /// finishes when the sketch is loaded, has failed or has been superseded.
  @discardableResult
  func select(_ sketch: BundledSketch) -> Task<Void, Never> {
    let previous = selectedSketchID
    selectedSketchID = sketch.id
    let request = beginRequest(loading: sketch.name)
    return Task {
      if await finishOpen(url: sketch.url, name: sketch.name, request: request) == .failed { selectedSketchID = previous }
    }
  }

  enum OpenOutcome { case loaded, failed, superseded }

  /// Opens a `.tilt` as the current sketch (`SaveLoadScript.LoadAdvanced`): the file is read once off the
  /// main actor, its strokes become the editable document (undo and redo start empty) and the same
  /// document's geometry goes to the renderer, with the sketch clock continuing after its last stroke.
  /// A failure leaves the current sketch untouched and shows in `loadState`. A newer `open` or
  /// `newCanvas` that started meanwhile wins: this one then changes nothing.
  @discardableResult
  func open(url: URL, name: String) async -> OpenOutcome {
    await finishOpen(url: url, name: name, request: beginRequest(loading: name))
  }

  private func beginRequest(loading name: String) -> Int {
    canvasRequest += 1
    loadState = .loading(name)
    return canvasRequest
  }

  private func finishOpen(url: URL, name: String, request: Int) async -> OpenOutcome {
    do {
      let opened = try await session.read(url: url)
      guard request == canvasRequest else { return .superseded }
      autosave?.flush()   // the sketch being replaced keeps its file
      document.load(document: opened.document, keys: opened.loaded.keys)
      session.zoomNest = document.sketch.nest
      session.show(opened, name: name)
      document.applyLayerVisibility()
      environments.adopt()
      autosave?.documentReplaced(url: autosave.flatMap { $0.store.contains(url) ? url : nil })
      room.documentChanged()
      let stats = opened.loaded.stats
      loadState = .loaded(name: name, strokes: stats.strokesGenerated, vertices: stats.vertexCount,
                          seconds: stats.seconds, skipped: stats.strokesSkipped)
      return .loaded
    } catch {
      guard request == canvasRequest else { return .superseded }
      loadState = .failed("\(name): \(error)")
      return .failed
    }
  }

  func setImmersion(_ choice: ImmersionChoice) {
    immersion = choice
    immersionStyle = choice.style
    session.immersion = choice.mode
    publishPalette()
  }

  // MARK: Tools

  /// The tool in the painting hand (Tilt Brush's tool on the brush controller): paint, eraser or dropper.
  func setTool(_ new: ToolKind) {
    guard new == .paint || new == .erase || new == .dropper || new == .select || new == .scale else { return }
    tool = new
    applyPaintSettings()
  }

  /// Straight edge on or off. Turning it on takes the brush back in hand: a straight line is painted.
  func setStraightEdge(_ on: Bool) {
    straightEdge = on
    if on { tool = .paint }
    applyPaintSettings()
  }

  /// Mirror on or off. Each time it turns on, the mirror widget appears in front of you.
  func setMirror(_ on: Bool) {
    guard on != mirror else { return }
    mirror = on
    if on { mirrorPlacement += 1 }
    applyPaintSettings()
  }

  /// A colour a stroke was painted with goes to the front of the recent colours (no duplicates, nine kept).
  func noteColorUsed(_ c: SIMD4<Float>) {
    func same(_ a: SIMD4<Float>, _ b: SIMD4<Float>) -> Bool {
      abs(a.x - b.x) < 0.004 && abs(a.y - b.y) < 0.004 && abs(a.z - b.z) < 0.004
    }
    let opaque = SIMD4(c.x, c.y, c.z, 1)
    var list = recentColors.filter { !same($0, opaque) }
    list.insert(opaque, at: 0)
    recentColors = Array(list.prefix(Swatches.all.count))
    publishPalette()
  }

  /// The eraser or dropper touched the painting. The eraser erases what it touches (one undo step per touch); the
  /// dropper takes the colour of the stroke it touched and puts the brush back in hand, as Tilt Brush's does.
  func handle(_ probe: ToolProbe) {
    switch probe.tool {
    case .erase:
      document.erase(at: probe.center, radius: probe.radius)
    case .select:
      selection.handle(probe)
    case .dropper:
      if let c = document.color(at: probe.center, radius: probe.radius) { setColor(c) }
      setTool(.paint)
    default:
      break
    }
  }
}

// MARK: - SwiftUI colour bridge

extension SIMD4 where Scalar == Float {
  var swiftUIColor: Color {
    Color(.sRGB, red: Double(x), green: Double(y), blue: Double(z), opacity: 1)
  }

  init(_ color: Color) {
    var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
    UIColor(color).getRed(&r, green: &g, blue: &b, alpha: &a)
    self.init(Float(r), Float(g), Float(b), 1)
  }
}
