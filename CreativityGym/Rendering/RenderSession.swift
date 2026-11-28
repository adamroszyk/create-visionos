// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// App-lifetime owner of the RenderEngine (renderer-spec 2.5 `RenderSession`). The
// CompositorLayer closure only creates a CompositorViewProvider and starts the render thread, so
// the engine, its GPU batches and pipelines survive the immersive space closing and reopening.
// Each time the space opens it also starts ARKit (hands + head pose, with the permission prompt)
// and installs the pinch-to-paint stroke controller.

import BrushKit
import CompositorServices
import Foundation
import PlumeMath
import PlumeRender
import PlumeUI
import TiltFormat

private let log = PlumeLogger("session")

/// Bridges strokes finished on the render thread to the main actor.
nonisolated final class StrokeSink: @unchecked Sendable {
  var handler: (@Sendable (StrokeCommit) -> Void)?
  /// The eraser or dropper touched the painting (render thread).
  var probeHandler: (@Sendable (ToolProbe) -> Void)?
}

/// A `.tilt` read once: the file-level document (for the editable model) and the renderer geometry
/// generated from that same document.
nonisolated struct OpenedSketch: Sendable {
  var document: TiltDocument
  var loaded: LoadedSketch

  /// Reads and regenerates `url`. Heavy: call off the main actor.
  static func read(url: URL, catalog: BrushCatalog) throws -> OpenedSketch {
    let document = try TiltDocument(contentsOf: url)
    return OpenedSketch(document: document, loaded: try SketchLoader.load(document: document, catalog: catalog))
  }
}

/// The sketch time the next stroke starts at, which outlives any one `StrokeController` (a controller is
/// created every time the immersive space opens). It is the sketch time one millisecond past the last
/// stroke of the document: loaded or painted. Written from the main actor (load, new canvas) and from the
/// render thread (a stroke commits).
nonisolated final class SketchClockState: @unchecked Sendable {
  private let lock = NSLock()
  private var _offsetMs: UInt32 = 0
  private var _nextPaintKey: UInt64 = 1

  var offsetMs: UInt32 { lock.lock(); defer { lock.unlock() }; return _offsetMs }
  /// Render key for the next painted stroke; never reused while the document and engine batches live.
  var nextPaintKey: UInt64 { lock.lock(); defer { lock.unlock() }; return _nextPaintKey }

  func set(_ ms: UInt32) { lock.lock(); _offsetMs = ms; lock.unlock() }

  /// The document was replaced (new canvas or a loaded sketch): painted keys start over.
  func resetKeys() { lock.lock(); _nextPaintKey = 1; lock.unlock() }

  /// A stroke ended: the clock never falls behind its last timestamp.
  func note(_ commit: StrokeCommit) {
    lock.lock()
    _nextPaintKey = max(_nextPaintKey, commit.key + 1)
    if let tail = commit.record.controlPoints.map(\.timestampMs).max() {
      _offsetMs = max(_offsetMs, tail == .max ? tail : tail + 1)
    }
    lock.unlock()
  }
}

final class RenderSession {
  let catalog: BrushCatalog
  let paintSettings: PaintSettingsBox
  let strokeSink = StrokeSink()
  /// Sketch time for the next stroke; applied to every new controller (see `makeController`).
  let sketchClock = SketchClockState()

  private(set) var engine: RenderEngine?
  private(set) var renderDevice: RenderDevice?
  private(set) var tracking: ARKitTracking?
  private(set) var controller: StrokeController?
  /// A Logitech Muse, when one is connected: the brush instead of the fingertip (MuseStylus, StylusSource).
  private(set) var stylus: MuseStylus?
  /// The hand palette's shared state (set by the app model) and the palette of the open space (RenderSession+Palette.swift).
  var paletteHost: PaletteHost?
  /// Set once per space open, before the render thread starts; the render thread reads it (scripted demo hands).
  nonisolated(unsafe) var handPalette: HandPalette?
  /// Interface sounds (RenderSession+Finish.swift); created the first time the space opens, kept for the session.
  var soundEngine: SoundEngine?
  /// The "Sound effects" setting; applied to the engine whenever it exists.
  var soundEnabled = true { didSet { soundEngine?.isEnabled = soundEnabled } }
  /// A sketch that is opened draws itself in (`RenderCommand.revealSketch`); off for Reduce Motion and in tests.
  var revealOnOpen = true
  /// The brushes to compile ahead of use, in order (the brush in hand, the palette's first page, the rest), and the
  /// brush that was last asked for urgently (RenderSession+Finish.swift).
  var prewarmOrder: [UUID] = []
  var warmedBrush: UUID?

  private enum Content {
    case blank
    case sketch(LoadedSketch)
  }
  private var content = Content.blank
  private(set) var contentName = "Blank canvas"

  /// The Tilt Brush environment the sketch lives in (sky, stage, props, lights). Kept here so a new engine
  /// (the space was closed and reopened) gets it again; nil shows none.
  private(set) var environmentSelection: EnvironmentSelection?

  /// The sketch's infinite-zoom nest (RenderSession+Zoom.swift). Kept here, not only in the engine, so a document that
  /// is opened while the space is closed, or an engine that is created later, still gets it.
  var zoomNest: NestSpec?
  /// The user made, replaced or removed the nest in the space (main actor).
  var onNestChange: ((NestSpec?) -> Void)?
  /// While painting together (SharePlay/PaintTogether.swift), the one canvas placement every participant uses, so the
  /// strokes line up in the shared space; it replaces the per-person placements below. Nil otherwise.
  var sharedPlacement: SketchPlacement?
  /// Reference images (ReferenceImages/): the list the engine draws, kept for an engine created later, and the grab
  /// that places, moves and scales them by hand.
  var referenceImageSpecs: [ReferenceImageSpec] = []
  let referenceGrab = ReferenceImageGrab()

  /// Anchors the scene's room on the floor in front of the user (facing them), so an environment's props
  /// (the Dress Form) stand `distance` metres ahead. Moves the strokes with it. Needs the space to be open.
  func placeSceneInFrontOfUser(distance: Float = 1.2) {
    engine?.inbox.post(.setPlacement(sharedPlacement ?? .roomInFrontOfUser(propDistance: distance)))
    onRecenter?()
  }
  /// The painting was recentred (it leaves its room pin, Room/AppModel+Room.swift).
  var onRecenter: (() -> Void)?

  /// Shows an environment (nil removes it). Takes effect at once when the engine runs, else when it starts.
  func setEnvironment(_ selection: EnvironmentSelection?) {
    environmentSelection = selection
    engine?.inbox.post(.setEnvironment(selection))
  }

  var immersion: ImmersionMode = .mixed {
    didSet { engine?.inbox.post(.setImmersion(immersion)) }
  }

  /// Called on the main actor when the painting space starts or ends rendering.
  var onSpaceStateChange: ((AppModel.SpaceState) -> Void)?

  init(catalog: BrushCatalog, initialSettings: PaintSettings) {
    self.catalog = catalog
    self.paintSettings = PaintSettingsBox(initialSettings)
  }

  // MARK: Status for the UI

  var paintStatus: PaintStatus { controller?.status ?? PaintStatus() }
  var trackingSummary: String { tracking?.status.summary ?? "space not open" }
  var trackingDenied: Bool {
    guard let s = tracking?.status else { return false }
    return s.hands.contains("DENIED") || s.world.contains("DENIED")
  }

  // MARK: Content

  /// A blank canvas anchored at the room origin: strokes are exactly the size you paint them. A new
  /// canvas starts the sketch clock over.
  func showBlankCanvas() {
    content = .blank
    contentName = "Blank canvas"
    sketchClock.set(0)
    sketchClock.resetKeys()
    controller?.resetSketchClock()
    postContent()
  }

  /// Reads a sketch off the main actor: the document is loaded once and the same document is
  /// regenerated into render geometry. Changes no session state; hand the result to `show`.
  func read(url: URL) async throws -> OpenedSketch {
    let catalog = catalog
    return try await Task.detached(priority: .userInitiated) {
      try OpenedSketch.read(url: url, catalog: catalog)
    }.value
  }

  /// Shows a sketch read with `read` (if the space is open) and continues the sketch clock after its last
  /// timestamp, so strokes painted over it sort after it.
  func show(_ opened: OpenedSketch, name: String) {
    let loaded = opened.loaded
    content = .sketch(loaded)
    contentName = name
    sketchClock.set(loaded.nextTimestampMs)
    sketchClock.resetKeys()
    controller?.setSketchClock(offsetMs: loaded.nextTimestampMs)
    let s = loaded.stats
    log.info("loaded \(contentName): \(s.strokesGenerated)/\(s.strokeRecords) strokes, \(s.vertexCount) verts, \(s.seconds)s skipped=\(s.skippedReasons.description) lastTimestamp=\(loaded.maxTimestampMs)ms")
    postContent()
  }

  private func postContent() {
    guard let engine else { return }
    switch content {
    case .blank:
      engine.inbox.post(.resetSketch(boundsMin: .zero, boundsMax: .zero))
      engine.inbox.post(.zoom(.setNest(zoomNest)))
      engine.inbox.post(.setSketchClockOffset(milliseconds: 0))
      engine.inbox.post(.setPlacement(sharedPlacement ?? .worldOrigin))
    case .sketch(let s):
      engine.inbox.post(.resetSketch(boundsMin: s.boundsMin, boundsMax: s.boundsMax))
      engine.inbox.post(.zoom(.setNest(zoomNest)))
      engine.inbox.post(.setSketchClockOffset(milliseconds: s.nextTimestampMs == .max ? 0 : s.nextTimestampMs))
      engine.inbox.post(.setPlacement(sharedPlacement ?? .frontOfUser(distance: 1.3, maxSize: 1.2, yawDegrees: 0)))
      engine.inbox.post(.appendStrokes(s.strokes))
      if shouldRevealOnOpen { engine.inbox.post(.revealSketch(duration: nil)) }
    }
  }

  func setStrokesVisible(_ keys: [UInt64], _ visible: Bool) {
    engine?.inbox.post(.setStrokesVisible(keys, visible))
  }

  // MARK: Rendering

  /// A pinch-to-paint controller for `hands`: finished strokes go to `strokeSink` and advance the sketch
  /// clock, and the controller's clock continues from the document's last timestamp instead of 0 (a
  /// controller is created each time the space opens, the document outlives it).
  func makeController(hands: HandSource) -> StrokeController {
    let controller = StrokeController(catalog: catalog, hands: hands, settings: paintSettings,
                                      firstKey: sketchClock.nextPaintKey)
    let sink = strokeSink
    let clock = sketchClock
    controller.onStrokeCommitted = { commit in
      clock.note(commit)
      sink.handler?(commit)
    }
    controller.onToolProbe = { probe in sink.probeHandler?(probe) }
    controller.setSketchClock(offsetMs: clock.offsetMs)
    controller.sound = ensureSoundEngine()
    attachPalette(to: controller)
    controller.referenceGrab = referenceGrab
    self.controller = controller
    return controller
  }

  /// Called from the CompositorLayer closure when the immersive space appears.
  @MainActor
  func startRendering(_ layerRenderer: LayerRenderer) {
    var createdEngine = false
    do {
      if renderDevice == nil || renderDevice?.device.registryID != layerRenderer.device.registryID {
        // Brush textures ship in the app bundle's Brushes folder (project.yml).
        let textures = Bundle.main.resourceURL?.appendingPathComponent("Brushes", isDirectory: true)
        let rd = try RenderDevice(device: layerRenderer.device, textureRoot: textures)
        renderDevice = rd
        var settings = RenderSettings()
        settings.immersion = immersion
        settings.fullImmersionDepth = UserDefaults.standard.object(forKey: RenderDefaults.fullDepthKey) as? Bool ?? true
        settings.roomOcclusion = RoomDefaults.occlusionEnabled
        engine = RenderEngine(renderDevice: rd, settings: settings, catalog: catalog)
        createdEngine = true
      }
    } catch {
      log.error("could not create the render engine: \(String(describing: error))")
      return
    }
    guard let engine else { return }
    engine.inbox.post(.setImmersion(immersion))
    installZoomCallbacks(on: engine)
    engine.prewarm(brushes: prewarmOrder)

    // Hands and head pose (asks for the hand-tracking permission the first time), then painting.
    let tracking = ARKitTracking()
    self.tracking = tracking
    let controller = makeController(hands: DemoHands.make(tracking: tracking, session: self) ?? tracking)
    let stylus = self.stylus ?? MuseStylus()
    self.stylus = stylus
    stylus.start()
    controller.stylus = stylus
    // Castle strokes land on real tables and floors.
    controller.surfaces = { [tracking] in tracking.supportSurfaces }
    // Surface paint lands on tables, floors, walls and the room mesh.
    controller.room = { [tracking] in tracking.roomGeometry }
    engine.inbox.post(.setRoomOcclusion(RoomDefaults.occlusionEnabled))
    engine.inbox.post(.setLiveStrokeSource(controller))
    attachPaletteInput(to: layerRenderer, controller: controller, engine: engine)
    // The engine keeps its batches (and everything painted) while the space is closed, and content
    // changes made meanwhile were already posted to it. Re-posting would wipe painted strokes from view.
    if createdEngine {
      postContent()
      engine.inbox.post(.setEnvironment(environmentSelection))
      engine.inbox.post(.setReferenceImages(referenceImageSpecs))
    }

    let provider = CompositorViewProvider(layerRenderer: layerRenderer, tracking: tracking)
    soundEngine?.play(SoundCue(.enter))
    onSpaceStateChange?(.open)
    engine.startThread(provider: provider) { [weak self] in
      Task { @MainActor in
        self?.stylus?.stop()
        self?.onSpaceStateChange?(.closed)
      }
    }
  }
}
